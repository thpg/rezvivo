unit Osm3dFenceContacts;

{$mode objfpc}{$H+}

{ OSM sometimes traces a yard along a house wall, or a barrier along
  either face of a pedestrian subway parapet. Resolve only contacts
  proved by the tile's original geometry, before projection and scaling.
  No edits to the shared model, ground queries or collision data. }
interface

uses CastleVectors, Osm3dTileX3D, Osm3dGeomMesh, Osm3dRoadsideFixtures;

type
  TFenceContacts = class
  private type
    TSpan = record
      Id:Int64;
      X,Z,NX,NZ,Width,Low,High:Single;
      Rim:Boolean;
    end;
    TLink = record
      Span,Next:Integer;
    end;
  private
    Heads:array[0..16383] of Integer;
    Links:array of TLink;
    Walls:array of TSpan;
    NLinks,NWalls:Integer;
    procedure Index(const S:TSpan);
    function Covered(const F:TSpan; Head:Integer):Boolean;
    function PortalDuplicate(const F,A:TSpan):Boolean;
    function ResolveRim(const F:TSpan; Head:Integer; out Plane:TVector3; out Omit:Boolean):Boolean;
  public
    constructor Create(Model:TTileModel; Buildings:Boolean);
    procedure Resolve(const V:TMeshVertexArray; const Idx:TMeshIndexArray;
      Target:TMesh; ScaleX:Single; Open:Boolean; var Hidden:TTriangleMask);
  end;

implementation

uses Math, Osm3dSceneMaterials, Osm3dGroundComposite, Osm3dArchitecture, Osm3dSubwayGraph;

const
  Cell=20;
  Contact=0.018;

function Bucket(X,Z:Integer):Integer;inline;
begin
  Result:=(X and 127)+((Z and 127) shl 7);
end;

{ A solid building or a fence needs a full quad with a common diagonal.
  On the ground mesh the index optimizer can interleave the triangles
  of a parapet. Inspect its faces separately, then require a matching
  opposite face at the same opening before moving any stone. }
function Upright(const V:TMeshVertexArray; const Idx:TMeshIndexArray;
  K:Integer; out S:TFenceContacts.TSpan;
  RimFace:Boolean=False; Building:Boolean=False):Boolean;
var I,J,M,Last:Integer; A,B,P,N:TVector3; DX,DZ,W,L,H,ALow,AHigh,BLow,BHigh:Single;
begin
  Result:=False;
  if RimFace then Last:=2 else begin
    if (K+5>=Length(Idx)) or (Idx[K]<>Idx[K+3]) or
       ((Idx[K+2]<>Idx[K+4]) and (Idx[K+1]<>Idx[K+5])) then Exit;
    Last:=5;
  end;
  J:=Idx[K];
  N:=V[J].Normal;
  if Abs(N.Y)>0.01 then Exit;
  A:=V[J].Position;
  S.Id:=V[J].OsmId;
  ALow:=A.Y;AHigh:=A.Y;BLow:=A.Y;BHigh:=A.Y;M:=0;
  B:=A;
  for I:=1 to Last do begin
    J:=Idx[K+I];
    if (V[J].OsmId<>S.Id) or (TVector3.DotProduct(N,V[J].Normal)<0.999) then Exit;
    P:=V[J].Position;
    if Sqr(P.X-A.X)+Sqr(P.Z-A.Z)<0.000001 then begin
      ALow:=Min(ALow,P.Y);AHigh:=Max(AHigh,P.Y);
      if Abs(P.Y-A.Y)>0.04 then M:=M or 1;
    end else if M<2 then begin
      B:=P;BLow:=P.Y;BHigh:=P.Y;M:=M or 2;
    end else begin
      if Sqr(P.X-B.X)+Sqr(P.Z-B.Z)>0.000001 then Exit;
      BLow:=Min(BLow,P.Y);BHigh:=Max(BHigh,P.Y);
      if Abs(P.Y-B.Y)>0.04 then M:=M or 4;
    end;
  end;
  if RimFace then begin
    if not (M in [3,6]) then Exit;
  end else if M<>7 then Exit;
  { A sloping wall is opaque only within the height interval common to
    both ends. Test the entire height range of the railing against it. }
  if Building then begin
    L:=Max(ALow,BLow);H:=Min(AHigh,BHigh);
    if L>=H then Exit;
  end else begin
    L:=Min(ALow,BLow);H:=Max(AHigh,BHigh);
  end;
  DX:=B.X-A.X;DZ:=B.Z-A.Z;
  W:=Sqrt(DX*DX+DZ*DZ);
  if (W<0.10) or (W>300) then Exit;
  S.X:=(A.X+B.X)*0.5;S.Z:=(A.Z+B.Z)*0.5;
  S.NX:=-DZ/W;S.NZ:=DX/W;
  if S.NX*N.X+S.NZ*N.Z<0 then begin S.NX:=-S.NX;S.NZ:=-S.NZ end;
  S.Width:=W;S.Low:=L;S.High:=H;
  Result:=True;
end;

procedure TFenceContacts.Index(const S:TSpan);
var DX,DZ:Single; X,Z,H:Integer;
begin
  if NWalls=Length(Walls) then SetLength(Walls,Max(256,NWalls*2));
  Walls[NWalls]:=S;
  DX:=Abs(S.NZ)*S.Width*0.5+0.20;
  DZ:=Abs(S.NX)*S.Width*0.5+0.20;
  for X:=Floor((S.X-DX)/Cell) to Floor((S.X+DX)/Cell) do
    for Z:=Floor((S.Z-DZ)/Cell) to Floor((S.Z+DZ)/Cell) do begin
      H:=Bucket(X,Z);
      if NLinks=Length(Links) then SetLength(Links,Max(256,NLinks*2));
      Links[NLinks].Span:=NWalls;
      Links[NLinks].Next:=Heads[H];
      Heads[H]:=NLinks;
      Inc(NLinks);
    end;
  Inc(NWalls);
end;

constructor TFenceContacts.Create(Model:TTileModel; Buildings:Boolean);
var I,K,A:Integer; R:TTileMeshRec; V:TMeshVertexArray; Idx:TMeshIndexArray;
    S:TSpan; NeedOpen,NeedStone,Ground:Boolean;
begin
  inherited Create;
  FillChar(Heads,SizeOf(Heads),$ff);
  NeedOpen:=False;NeedStone:=False;
  for I:=0 to Model.MeshCount-1 do
    case Model.Meshes[I].Material of
      smkFence1,smkFence2:NeedOpen:=Buildings;
      smkFence5:NeedStone:=True;
    end;
  if not (NeedOpen or NeedStone) then Exit;
  for I:=0 to Model.MeshCount-1 do begin
    R:=Model.Meshes[I];
    if (R.Mesh=nil) or (R.Mesh.TriangleCount=0) then Continue;
    Ground:=Length(R.MatIds)=R.Mesh.VertexCount;
    if Ground then begin
      if not NeedStone then Continue;
    end else if not NeedOpen or (R.Material<smkBuildingWall0) or
      (R.Material>smkBuildingWall9) then Continue;
    V:=R.Mesh.Vertices;Idx:=R.Mesh.Indices;
    K:=0;
    while K+2<Length(Idx) do begin
      A:=Idx[K];
      if (not Ground or (R.MatIds[A]=GROUND_MAT_PAVEMENT)) and
         (Abs(V[A].Normal.Y)<0.01) and
         (Ground or not IsArchitectureUV(V[A].UV)) and
         Upright(V,Idx,K,S,Ground,not Ground) then begin
        S.Rim:=Ground;
        Index(S);
        if not Ground then Inc(K,3);
      end;
      Inc(K,3);
    end;
  end;
end;

{ Openwork is redundant only when the complete panel is on a solid wall.
  Foundations often form a separate tier. Grow the vertical interval over
  contiguous tiers, never through an opening. }
function TFenceContacts.Covered(const F:TSpan; Head:Integer):Boolean;
var I:Integer; DX,DZ,Top,Before:Single;
begin
  Top:=F.Low;
  repeat
    Before:=Top;
    I:=Head;
    while I>=0 do begin
      with Walls[Links[I].Span] do
        if not Rim and (Low<Top+0.006) and (High>Top) and (Width>=F.Width-0.01) then begin
          DX:=F.X-X;DZ:=F.Z-Z;
          if (Abs(NX*F.NX+NZ*F.NZ)>0.999) and
             (Abs(NX*DX+NZ*DZ)+0.5*F.Width*Abs(NX*F.NZ-NZ*F.NX)<Contact) and
             (Abs(NX*DZ-NZ*DX)+F.Width*0.5<=Width*0.5+0.006) then begin
            Top:=High;
            if Top>=F.High-0.006 then Exit(True);
          end;
        end;
      I:=Links[I].Next;
    end;
  until Top<=Before;
  Result:=False;
end;

{ The subway builder closes each stair opening with a two-piece lintel.
  A short OSM retaining wall across that same entrance can extend down
  through the opening, or grow a second wall above the cap. Require the
  actual split lintel AND deep returns at both ends before omitting it.
  Search at each joint individually as they can span several hash cells. }
function TFenceContacts.PortalDuplicate(const F,A:TSpan):Boolean;
var I,Link:Integer; DX,DZ,CX,CZ,R:Single; B:^TSpan;
  function ReturnAt(X,Z:Single):Boolean;
  var J:Integer; S:^TSpan; U,V:Single;
  begin
    J:=Heads[Bucket(Floor(X/Cell),Floor(Z/Cell))];
    while J>=0 do begin
      S:=@Walls[Links[J].Span];J:=Links[J].Next;
      if not S^.Rim or (S^.Id<>A.Id) or
         (Abs(S^.NX*A.NX+S^.NZ*A.NZ)>0.12) or
         (S^.Low>A.Low-PassageCeiling+0.12) or (S^.High<A.Low) then Continue;
      U:=X-S^.X;V:=Z-S^.Z;
      if (Abs(U*S^.NX+V*S^.NZ)<Contact) and
         (Abs(Abs(U*S^.NZ-V*S^.NX)-S^.Width*0.5)<Contact) then Exit(True);
    end;
    Result:=False;
  end;
begin
  Result:=False;
  if A.Width<0.6 then Exit;
  { A mapped panel can end at the portal centre, or span the entire
    opening including a short wing on each side. }
  { Adjacent lintel halves may not share the centre's bucket. }
  for I:=-1 to 1 do if I<>0 then begin
    CX:=A.X+I*A.NZ*A.Width*0.5;
    CZ:=A.Z-I*A.NX*A.Width*0.5;
    R:=Abs((F.X-CX)*A.NZ-(F.Z-CZ)*A.NX);
    if (R+0.5*F.Width>2.12*A.Width) or (R+0.5*F.Width<0.72*A.Width) or
       ((R>0.08) and (Abs(R-0.5*F.Width)>0.08)) then Continue;
    Link:=Heads[Bucket(Floor(CX/Cell),Floor(CZ/Cell))];
    while Link>=0 do begin
      B:=@Walls[Links[Link].Span];Link:=Links[Link].Next;
      if not B^.Rim or (B^.Id<>A.Id) or
         (B^.NX*A.NX+B^.NZ*A.NZ<0.9998) or
         (Abs(B^.Width-A.Width)>0.02) or
         (Abs(B^.Low-A.Low)>0.02) or (Abs(B^.High-A.High)>0.02) then Continue;
      DX:=I*A.NZ*A.Width; DZ:=-I*A.NX*A.Width;
      if (Sqr(B^.X-A.X-DX)+Sqr(B^.Z-A.Z-DZ)<Sqr(Contact)) and
         ReturnAt(CX-DX,CZ-DZ) and ReturnAt(CX+DX,CZ+DZ) then Exit(True);
    end;
  end;
end;

{ For a stone boundary exactly on one face of a stair opening, find the
  opposite, outward-facing side of the same parapet. Seat the thin OSM
  surface inside that measured thickness. Keep everything projecting above
  it. A nearby building, solitary wall or crossing barrier never qualifies. }
function TFenceContacts.ResolveRim(const F:TSpan; Head:Integer; out Plane:TVector3; out Omit:Boolean):Boolean;
var I,J:Integer; D,T,W,Offset,Spread:Single; A,B:^TSpan;
begin
  Omit:=False;
  I:=Head;
  while I>=0 do begin
    A:=@Walls[Links[I].Span];I:=Links[I].Next;
    if not A^.Rim or (A^.Id=0) or (F.High<A^.Low) or (F.Low>A^.High) or
       (F.Width>4.25*A^.Width) then Continue;
    D:=(F.X-A^.X)*A^.NX+(F.Z-A^.Z)*A^.NZ;
    T:=(F.Z-A^.Z)*A^.NX-(F.X-A^.X)*A^.NZ;
    Spread:=0.5*F.Width*Abs(F.NZ*A^.NX-F.NX*A^.NZ);
    if (Abs(F.NX*A^.NX+F.NZ*A^.NZ)<0.999) or
       (D+Spread>Contact) or (D-Spread< -0.22-Contact) or
       (Abs(T)>(F.Width+A^.Width)*0.5-0.05) then Continue;
    J:=Head;
    while J>=0 do begin
      B:=@Walls[Links[J].Span];J:=Links[J].Next;
      if not B^.Rim or (B^.Id<>A^.Id) or (A^.NX*B^.NX+A^.NZ*B^.NZ> -0.9998)
         or (B^.Low>=A^.High) or (A^.Low>=B^.High) then Continue;
      W:=(A^.X-B^.X)*A^.NX+(A^.Z-B^.Z)*A^.NZ;
      if (W<0.08) or (W>0.22) or
         (Abs((A^.X-B^.X)*A^.NZ-(A^.Z-B^.Z)*A^.NX)>0.025) or
         (Abs(A^.Width-B^.Width)>0.03) then Continue;
      if (D-Spread< -W-Contact) then Continue;
      if (Abs(W-ParapetWidth)<0.01) and (Spread<Contact) and
         (Abs(A^.Low-B^.Low)<0.02) and (Abs(A^.High-B^.High)<0.02) and
         (PortalDuplicate(F,A^) or PortalDuplicate(F,B^)) then begin
        Omit:=True;
        Exit(True);
      end;
      if Abs(D)+Spread>Contact then Continue;
      { Record the centre plane. Apply it separately to both ends of a
        panel, including a slightly oblique survey line. }
      Offset:=A^.X*A^.NX+A^.Z*A^.NZ-0.5*W;
      Plane:=Vector3(A^.NX,Offset,A^.NZ);
      Exit(True);
    end;
  end;
  Result:=False;
end;

procedure TFenceContacts.Resolve(const V:TMeshVertexArray; const Idx:TMeshIndexArray;
  Target:TMesh; ScaleX:Single; Open:Boolean; var Hidden:TTriangleMask);
var K,H,I,J:Integer; F:TSpan; Plane,P:TVector3; D:Single; Omit:Boolean; Moved:array of Boolean;
begin
  if NWalls=0 then Exit;
  Moved:=nil;
  K:=0;
  while K+5<Length(Idx) do begin
    if not Upright(V,Idx,K,F) then begin Inc(K,3);Continue end;
    H:=Heads[Bucket(Floor(F.X/Cell),Floor(F.Z/Cell))];
    if Open then Omit:=Covered(F,H)
    else if not ResolveRim(F,H,Plane,Omit) then begin Inc(K,6);Continue end;
    if Omit then begin
      if Length(Hidden)=0 then SetLength(Hidden,Length(Idx) div 3);
      Hidden[K div 3]:=True;Hidden[K div 3+1]:=True;
    end else if not Open then begin
      if Length(Moved)=0 then SetLength(Moved,Length(V));
      for J:=K to K+5 do begin
        I:=Idx[J];
        if Moved[I] then Continue;
        P:=V[I].Position;
        D:=Plane.Y-Plane.X*P.X-Plane.Z*P.Z;
        Target.SetVertexPosition(I,Target.VertexAt[I].Position+
          Vector3(ScaleX*D*Plane.X,0,D*Plane.Z));
        Moved[I]:=True;
      end;
    end;
    Inc(K,6);
  end;
end;
end.

unit Osm3dBuildingCanopies;
{$mode objfpc}{$H+}

{ OSM building=roof. The outline, including holes, is the actual roof.
  Place the frame inside it, without filling the open area underneath or
  putting posts across a mapped lane. All geometry belongs to the building
  mesh already being generated in this shard. }
interface

uses CastleVectors,Osm3dOsmData,Osm3dGeomMesh,Osm3dOsmIndex,
  Osm3dGeomTerrain,Osm3dGeoMath,
  Osm3dArchitecture,Osm3dArchitectureVoids;

function CanopyDepth(Fuel:Boolean):Single;inline;
function DefaultCanopyHeight(Fuel:Boolean;Area,Clearance:Single):Single;
procedure EmitCanopy(const Way:TOSMWay;Base,Ground,Eave:Single;
  const Outline:array of TVector3;const Voids:TArchitectureVoidRings;
  const Center,LongAxis:TVector2;Span,Depth:Single;
  Roof:TMesh;FirstTriangle:Integer;Walls:TMesh;Roads:TOsmRoadIndex;
  out Casters:TArchCasters;Sampler:TTerrainSampler=nil;Projection:TLocalProjection=nil);

implementation

uses Math;

function CanopyDepth(Fuel:Boolean):Single;inline;
begin
  if Fuel then Result:=0.72 else Result:=0.27
end;

function DefaultCanopyHeight(Fuel:Boolean;Area,Clearance:Single):Single;
begin
  if Clearance>0 then Result:=Clearance+CanopyDepth(Fuel)
  else if Fuel then Result:=5.85
  else if Area<55 then Result:=3.35
  else Result:=4.55
end;

procedure EmitCanopy(const Way:TOSMWay;Base,Ground,Eave:Single;
  const Outline:array of TVector3;const Voids:TArchitectureVoidRings;
  const Center,LongAxis:TVector2;Span,Depth:Single;
  Roof:TMesh;FirstTriangle:Integer;Walls:TMesh;Roads:TOsmRoadIndex;
  out Casters:TArchCasters;Sampler:TTerrainSampler=nil;Projection:TLocalProjection=nil);
const
  Accent:array[0..3] of Cardinal=($DC9324,$238580,$20639B,$BC4337);
  { A regular grid first. Try the sides of each bay if the surface under
    it is a road. Avoid an independent random displacement of every post. }
  OffU:array[0..8] of ShortInt=(0,0,0,1,-1,1,-1,1,-1);
  OffV:array[0..8] of ShortInt=(0,1,-1,0,0,1,1,-1,-1);
var
  U,V,Up,Origin,Post:TVector3;
  NX,NZ,I,J,K,Count:Integer;
  Soffit,Thick,SX,SZ,W,D,Width,Foot,Arm:Single;
  Fuel,WithPump:Boolean;
  Paint:Cardinal;

  procedure Quad(const A,B,C,D0,N:TVector3;Color:Cardinal);
  var F:Integer;UV:TVector2;
  begin
    UV:=ArchitectureUV(Color,0.65,0.16);
    F:=Walls.AddVertex(A,N,UV);
    Walls.AddVertex(B,N,UV);Walls.AddVertex(C,N,UV);Walls.AddVertex(D0,N,UV);
    Walls.AddQuad(F,F+1,F+2,F+3)
  end;

  procedure Fascia(const Ring:array of TVector3;Inner:Boolean);
  var P,Q:Integer;A,B,Normal:TVector3;Shoelace:Double;Flip:Boolean;
    procedure Band(Lo,Hi:Single;Color:Cardinal);
    begin
      Quad(A+Up*Lo,B+Up*Lo,B+Up*Hi,A+Up*Hi,Normal,Color)
    end;
  begin
    Q:=High(Ring);Shoelace:=0;
    for P:=0 to High(Ring) do begin
      Shoelace+=Double(Ring[Q].X)*Ring[P].Z-Double(Ring[P].X)*Ring[Q].Z;Q:=P
    end;
    Flip:=(Shoelace>0) xor Inner;
    for P:=0 to High(Ring) do begin
      if Flip then begin A:=Ring[P];B:=Ring[Q] end
      else begin A:=Ring[Q];B:=Ring[P] end;
      Q:=P;A.Y:=0;B.Y:=0;
      if (B-A).LengthSqr<0.0001 then Continue;
      Normal:=TVector3.CrossProduct(B-A,Up).Normalize;
      if Fuel then begin
        Band(Soffit,Soffit+0.12*Thick,$40484B);
        Band(Soffit+0.12*Thick,Soffit+0.35*Thick,Paint);
        Band(Soffit+0.35*Thick,Eave,$D1D1CB)
      end else Band(Soffit,Eave,$737B7C)
    end
  end;

  procedure Underside;
  var T,N,F:Integer;P:array[0..2] of TVector3;UV:TVector2;Winding:Single;
  begin
    UV:=ArchitectureUV($A3A6A1,0.78,0.06);
    { Reuse the clipped roof tessellation so a courtyard stays open. }
    for T:=FirstTriangle to Roof.TriangleCount-1 do begin
      for N:=0 to 2 do begin
        P[N]:=Roof.VertexAt[Roof.Indices[3*T+N]].Position;P[N].Y:=Soffit
      end;
      Winding:=TVector3.CrossProduct(P[1]-P[0],P[2]-P[0]).Y;
      if Abs(Winding)<1e-6 then Continue;
      F:=Walls.VertexCount;
      for N:=0 to 2 do Walls.AddVertex(P[N],-Up,UV);
      if Winding<0 then Walls.AddTriangle(F,F+1,F+2)
      else Walls.AddTriangle(F,F+2,F+1)
    end
  end;

  procedure MakeCorners(const C:TVector3;A,B:Single;out P:array of TVector3);
  begin
    P[0]:=C-U*A+V*B;P[1]:=C+U*A+V*B;P[2]:=C+U*A-V*B;P[3]:=C-U*A-V*B
  end;

  procedure Box(const C:TVector3;A,B,Lo,Hi:Single;Color:Cardinal;Top,Bottom:Boolean);
  var P:array[0..3] of TVector3;H:TVector3;N,Q:Integer;
  begin
    if Hi<=Lo then Exit;
    MakeCorners(C+Up*Lo,A,B,P);H:=Up*(Hi-Lo);
    for N:=0 to 3 do begin
      Q:=(N+1) mod 4;
      Quad(P[N],P[Q],P[Q]+H,P[N]+H,TVector3.CrossProduct(P[Q]-P[N],Up).Normalize,Color)
    end;
    if Top then Quad(P[0]+H,P[1]+H,P[2]+H,P[3]+H,Up,Color);
    if Bottom then Quad(P[3],P[2],P[1],P[0],-Up,Color)
  end;

  function Fits(A,B:Single):Boolean;
  var R2:Double;N:Integer;
  begin
    Result:=False;
    if (Roads<>nil) and Roads.BlocksParking(Post.X,Post.Z,U.X,U.Z,A,B,True) then Exit;
    R2:=Sqr(Hypot(A,B)+0.06);
    if not ClearOfRing(Post,R2,Outline,True) then Exit;
    for N:=0 to High(Voids) do
      if not ClearOfRing(Post,R2,Voids[N],False) then Exit;
    for N:=0 to Count-1 do
      if (Post-(Casters[N].Corners[0]+Casters[N].Corners[2])*0.5).LengthSqr<
        Sqr(IfThen(Fuel,3.8,1.35)) then Exit;
    Result:=True
  end;

  procedure Frame;
  var Pump,T:TVector3;Edge,Pedestal,Bottom:Single;Sign,Corner:Integer;
      Block:array[0..3] of TVector3;
  begin
    if WithPump then begin W:=1.52;D:=0.58 end
    else begin W:=Foot;D:=Foot end;
    { Ground is the highest point of the entire roof footprint. Only
      the common eave needs it. Seat each island on its own small pad. }
    Pedestal:=Ground;Bottom:=Base;
    if (Sampler<>nil) and (Projection<>nil) then begin
      MakeCorners(Post,W,D,Block);
      Pedestal:=Sampler.SampleAtXZ(Projection,Post.X,Post.Z);
      Bottom:=Pedestal;
      for Corner:=0 to 3 do begin
        T:=Block[Corner];T.Y:=Sampler.SampleAtXZ(Projection,T.X,T.Z);
        Pedestal:=Max(Pedestal,T.Y);Bottom:=Min(Bottom,T.Y)
      end;
      Bottom:=Min(Base,Bottom-0.65)
    end;
    if Pedestal>=Soffit-0.65 then Exit;
    if WithPump then begin
      Box(Post,W,D,Bottom,Pedestal+0.14,$928F88,True,False);
      Pump:=Post+U*0.68;
      Box(Pump,0.34,0.27,Pedestal+0.14,Pedestal+1.11,Paint,False,False);
      Box(Pump,0.34,0.27,Pedestal+1.11,Pedestal+1.67,$343E41,False,False);
      Box(Pump,0.34,0.27,Pedestal+1.67,Pedestal+1.85,$D5D4CA,True,False);
      for Sign:=-1 to 1 do if Sign<>0 then begin
        Box(Pump+V*(0.28*Sign),0.22,0.015,Pedestal+1.31,Pedestal+1.52,$8EABAE,True,True);
        Box(Post+U*(1.31*Sign),0.065,0.065,Pedestal+0.14,Pedestal+0.87,$D89B32,True,False)
      end
    end;
    if WithPump then Edge:=Pedestal+0.14 else Edge:=Bottom;
    Box(Post,Foot,Foot,Edge,Pedestal+0.38,$7C807E,True,False);
    Box(Post,Width,Width,Pedestal+0.38,Soffit-0.18,$C4C8C5,False,False);
    Arm:=Min(0.30*SZ,1.65);
    while (Arm>Foot) and not Fits(Foot,Arm) do Arm*=0.66;
    Box(Post,Foot,Max(Foot,Arm),Soffit-0.18,Soffit,$616868,False,True);
    with Casters[Count] do begin
      MakeCorners(Post,W,D,Corners);
      BaseY:=Bottom;MaxY:=Soffit;BlocksGround:=True
    end;
    Inc(Count)
  end;

begin
  Casters:=nil;
  if (Way=nil) or (Walls=nil) or (Roof=nil) or (Length(Outline)<3) or
     (FirstTriangle>=Roof.TriangleCount) or (FirstTriangle<0) or (Eave-Ground<1.6) or
     (LongAxis.LengthSqr<0.95) then Exit;
  Fuel:=Way.Tags.GetLower('amenity')='fuel';
  Thick:=Min(CanopyDepth(Fuel),(Eave-Ground)*0.18);
  Soffit:=Eave-Thick;Up:=Vector3(0,1,0);
  Paint:=Accent[Cardinal(Way.Id xor (Way.Id shr 16)) and 3];
  Fascia(Outline,False);
  for K:=0 to High(Voids) do Fascia(Voids[K],True);
  Underside;
  if (Span<1.5) or (Depth<0.9) or (Span>450) or (Depth>160) or
     (Soffit-Ground>18) or (Length(Outline)>768) then Exit;
  U:=Vector3(LongAxis.X,0,LongAxis.Y).Normalize;V:=Vector3(-U.Z,0,U.X);
  Origin:=Vector3(Center.X,0,Center.Y);
  NX:=EnsureRange(Ceil(Span/10.5),2,36);
  NZ:=EnsureRange(Ceil(Depth/11.0),1,6);
  if (Depth>5.5) and not Fuel then NZ:=Max(NZ,2);
  SX:=Span/NX;SZ:=Depth/NZ;
  if Fuel then Width:=0.205 else Width:=EnsureRange(Span*0.008,0.067,0.17);
  Foot:=Width+0.079;
  Count:=0;SetLength(Casters,NX*NZ);
  for I:=0 to NX-1 do for J:=0 to NZ-1 do
    for K:=0 to High(OffU) do begin
      Post:=Origin+U*((I+0.5-0.5*NX+OffU[K]*0.29)*SX)+
        V*((J+0.5-0.5*NZ+OffV[K]*0.34)*SZ);
      if not Fits(Foot,Foot) then Continue;
      WithPump:=Fuel and (Soffit-Ground>=3) and Fits(1.52,0.58);
      Frame;Break
    end;
  SetLength(Casters,Count)
end;
end.

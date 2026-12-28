unit Osm3dQuayEdges;
{$mode objfpc}{$H+}
{ A paved quay and the water share a plan contour, but not a height.
  Build the lower lip and retaining faces from the carved contour. }
interface

uses Osm3dGroundComposite, Osm3dWaterLevel;

function BuildQuayEdges(C:TGroundCompositeMesh;Levels:TWaterLevelField):Integer;

implementation

uses Math, CastleVectors;

function BuildQuayEdges(C:TGroundCompositeMesh;Levels:TWaterLevelField):Integer;
type
  TSite=record
    Y:Single;
    Base,First:Integer;
  end;
  TShoreEdge=record
    A,B,D,Next,WaterFace:Integer;
    Dry,Repeated:Boolean;
  end;
var
  Sites:array of TSite;
  Edges:array of TShoreEdge;
  Link:array of Integer;
  I,J,K,F,SiteCount,EdgeCount,PoolStart:Integer;
  A,B,D:Integer;Wet:Boolean;Height,Weight,Top,Strength:Single;P:TVector3;
  Walls:TGroundCompositeMesh;

  procedure Touch(FromV,ToV,OtherV:Integer);inline;
  var N,M,L,Slot:Integer;
  begin
    N:=Link[FromV];M:=Link[ToV];
    if (N<=0) and (M<=0) then Exit;
    if (N<=0) or ((M>0) and (M<N)) then begin
      L:=FromV;FromV:=ToV;ToV:=L;N:=M
    end;
    Slot:=Sites[N].First;
    while (Slot>0) and (Edges[Slot].B<>ToV) do Slot:=Edges[Slot].Next;
    if Slot=0 then begin
      Inc(EdgeCount);
      if EdgeCount>=Length(Edges) then SetLength(Edges,EdgeCount*2+32);
      Slot:=EdgeCount;
      Edges[Slot].A:=FromV;Edges[Slot].B:=ToV;
      Edges[Slot].Next:=Sites[N].First;Sites[N].First:=Slot
    end;
    if not Wet then Edges[Slot].Dry:=True
    else begin
      if Edges[Slot].WaterFace>0 then Edges[Slot].Repeated:=True;
      Edges[Slot].WaterFace:=F+1;Edges[Slot].D:=OtherV
    end
  end;

  procedure Retain(const E:TShoreEdge);
  var PA,PB,PC,Normal:TVector3;DX,DZ,L:Single;
      UpA,UpB,LowA,LowB:Integer;TileKey:Int64;Reverse:Boolean;
    function Facing(const V:TVector3;Height:Single):Integer;
    var U:Single;
    begin
      if Abs(DX)>Abs(DZ) then U:=V.X else U:=V.Z;
      Result:=Walls.AddCompVert(Walls.Pool.Add(V,Normal),Vector2(U*0.1,Height*0.1),0,GROUND_MAT_PAVEMENT)
    end;
    procedure Triangle(X,Y,Z:Integer);
    begin
      if Reverse then Walls.AppendTriangle(X,Z,Y,TileKey)
      else Walls.AppendTriangle(X,Y,Z,TileKey);
      Inc(Result)
    end;
  begin
    if not E.Dry or E.Repeated or (E.WaterFace<=0) then Exit;
    PA:=C.Pool.PositionOf(E.A);PB:=C.Pool.PositionOf(E.B);
    PC:=C.Pool.PositionOf(E.D);
    DX:=PB.X-PA.X;DZ:=PB.Z-PA.Z;
    L:=Sqrt(Sqr(DX)+Sqr(DZ));
    if L<0.001 then Exit;
    Reverse:=(PC.X-PA.X)*DZ-(PC.Z-PA.Z)*DX<0;
    if Reverse then L:=-L;
    Normal:=Vector3(DZ/L,0,-DX/L);
    TileKey:=C.TriTileKeyOf(E.WaterFace-1);
    { Preserve water-relative height for the wet line, including a
      sloping river and the triangular end where the two levels meet. }
    UpA:=Facing(PA,PA.Y-Sites[Link[E.A]].Y);
    if Link[E.B]>0 then UpB:=Facing(PB,PB.Y-Sites[Link[E.B]].Y)
    else UpB:=Facing(PB,0);
    PA.Y:=Sites[Link[E.A]].Y;LowA:=Facing(PA,0);
    if Link[E.B]>0 then begin
      PB.Y:=Sites[Link[E.B]].Y;LowB:=Facing(PB,0);
      Triangle(UpA,UpB,LowB)
    end else LowB:=UpB;
    Triangle(UpA,LowB,LowA)
  end;

begin
  Result:=0;
  if (C=nil) or (Levels=nil) or Levels.Empty then Exit;
  SiteCount:=0;EdgeCount:=0;Link:=nil;Sites:=nil;Edges:=nil;
  { Consider raised paving and mapped retaining walls. Do not square
    off beaches, sculpted banks, or blend areas of protected streams. }
  for I:=0 to C.VertexCount-1 do if C.MatIdOf(I)=GROUND_MAT_WATER then begin
    if Length(Link)=0 then SetLength(Link,C.Pool.Count);
    J:=C.Verts[I].PoolIdx;
    if Link[J]<>0 then Continue;
    Link[J]:=-1
  end;
  if Length(Link)=0 then Exit;
  for I:=0 to C.VertexCount-1 do begin
    J:=C.Verts[I].PoolIdx;
    if Link[J]<>-1 then Continue;
    P:=C.Pool.PositionOf(J);
    if not (C.MatIdOf(I) in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_RAILWAY,
      GROUND_MAT_PAVEMENT..GROUND_MAT_COBBLESTONE]) and
      not Levels.QuayAt(P.X,P.Z,Top,Strength) then Continue;
    if not Levels.TargetAt(P.X,P.Z,Height,Weight) or (Weight<0.97) then Continue;
    if P.Y<Height+0.06 then begin
      { Under-resolved DEM samples can put the dry edge below its own
        river. Never draw the river down to the submerged pavement. }
      if (P.Y<Height) and Levels.QuayAt(P.X,P.Z,Top,Strength) then begin
        P.Y:=Height;C.Pool.SetPosition(J,P)
      end;
      Continue
    end;
    Inc(SiteCount);
    if SiteCount>=Length(Sites) then SetLength(Sites,SiteCount*2+16);
    Link[J]:=SiteCount;Sites[SiteCount].Y:=Height;
    Sites[SiteCount].Base:=J
  end;
  if SiteCount=0 then Exit;
  { Index edges incident to a moving vertex, using the original pool
    ids. UV seams do not count as a shoreline. A tile cut has no solid
    neighbour and must not acquire a transverse wall. }
  for F:=0 to C.TriangleCount-1 do begin
    K:=F*3;
    A:=C.Verts[C.Indices[K]].PoolIdx;B:=C.Verts[C.Indices[K+1]].PoolIdx;
    D:=C.Verts[C.Indices[K+2]].PoolIdx;
    if (Link[A]<=0) and (Link[B]<=0) and (Link[D]<=0) then Continue;
    Wet:=C.MatIdOf(C.Indices[K])=GROUND_MAT_WATER;
    Touch(A,B,D);Touch(B,D,A);Touch(D,A,B)
  end;
  { A separate pool keeps hard normals distinct at the waterline and
    avoids rebuilding the large ground hash for a few new vertices. }
  Walls:=TGroundCompositeMesh.Create('quay',0.999);
  try
    PoolStart:=C.Pool.Count;
    for I:=1 to SiteCount do begin
      P:=C.Pool.PositionOf(Sites[I].Base);P.Y:=Sites[I].Y;
      Sites[I].Base:=PoolStart+Walls.Pool.Add(P,Vector3(0,1,0))
    end;
    for I:=1 to EdgeCount do Retain(Edges[I]);
    if Walls.VertexCount=0 then C.Pool.AbsorbRaw(Walls.Pool)
    else C.AppendRawComposite(Walls);
    for I:=0 to C.VertexCount-1 do if C.MatIdOf(I)=GROUND_MAT_WATER then begin
      J:=Link[C.Verts[I].PoolIdx];
      if J>0 then C.Verts[I].PoolIdx:=Sites[J].Base
    end;
    if Result>0 then C.TrimArrays
  finally
    Walls.Free
  end
end;
end.

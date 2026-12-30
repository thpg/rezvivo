unit Osm3dRoadNormals;
{$mode objfpc}{$H+}

{ At a ramp cut the surface one metre to the side can be the street
  above the tunnel. A terrain gradient at a road vertex would then tilt
  the illumination towards the retaining wall. Build the road normals
  from the actual levelled faces, before computing the remaining terrain. }
interface

uses Osm3dGroundComposite;

type TRoadNormalFlags=array of Boolean;

procedure BuildRoadNormals(G:TGroundCompositeMesh;out Ready:TRoadNormalFlags);

implementation

uses CastleVectors;

procedure BuildRoadNormals(G:TGroundCompositeMesh;out Ready:TRoadNormalFlags);
const
  Asphalt=[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE];
var
  T,A,B,C,J:Integer;
  P,N:TVector3;
  procedure Add(K:Integer);inline;
  begin
    if Ready[K] then G.Pool.SetNormal(K,G.Pool.NormalOf(K)+N)
    else begin G.Pool.SetNormal(K,N);Ready[K]:=True end;
  end;
begin
  Ready:=nil;
  if G=nil then Exit;
  SetLength(Ready,G.Pool.Count);
  { Accumulate by control point across UV seams. Use horizontal area:
    a thin triangle at a cutting can have a large vertical extent but
    covers very little of the road when viewed in plan. }
  for T:=0 to G.TriangleCount-1 do begin
    J:=3*T;
    A:=G.Indices[J];
    if not (G.MaterialIds[A] in Asphalt) then Continue;
    B:=G.Indices[J+1];C:=G.Indices[J+2];
    if not ((G.MaterialIds[B] in Asphalt) and (G.MaterialIds[C] in Asphalt)) then Continue;
    A:=G.Verts[A].PoolIdx;B:=G.Verts[B].PoolIdx;C:=G.Verts[C].PoolIdx;
    P:=G.Pool.PositionOf(A);
    N:=TVector3.CrossProduct(G.Pool.PositionOf(B)-P,G.Pool.PositionOf(C)-P);
    if N.Y<0 then N:=-N;
    { Reject collapsed faces and vertical skirts. Untouched vertices
      keep the usual terrain sampling path. }
    if (N.Y<1e-7) or (Sqr(N.Y)*4<Sqr(N.X)+Sqr(N.Z)) then Continue;
    N:=N*(N.Y/N.Length);
    Add(A);Add(B);Add(C);
  end;
  for J:=0 to High(Ready) do if Ready[J] then
    G.Pool.SetNormal(J,G.Pool.NormalOf(J).Normalize);
end;

end.

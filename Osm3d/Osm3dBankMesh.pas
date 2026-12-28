unit Osm3dBankMesh;
{$mode objfpc}{$H+}

{ Additional samples for the sloping ground outside a deep cutting or
  high embankment. The decision for a side uses only its two endpoints,
  so it also holds across atlas seams, owners and triangle tile keys.
  Use the elevation of the two ends and evaluate a new sample only
  when needed, before generating normals or packaging the tile. }
interface

uses Osm3dGroundComposite;

type TBankTest=function(Context:Pointer; X,Z,L2:Single;var Elevation:Single):Boolean;

function RefineBankMesh(M:TGroundCompositeMesh; Test:TBankTest; Context:Pointer):Integer;

implementation

uses CastleVectors,Osm3dGeomMesh,Osm3dGenerationProgress,Osm3dRoadCurbs;

function RefineBankMesh(M:TGroundCompositeMesh;Test:TBankTest;Context:Pointer):Integer;
const MaxDepth=3;
var I,NT:Integer;Key:Int64;
    Paved:array of Boolean;
  function OnRoad(V:Integer):Boolean;inline;
  var P:Integer;
  begin
    P:=M.Verts[V].PoolIdx;
    Result:=(P<Length(Paved)) and Paved[P]
  end;

  function Midpoint(A,B:Integer):Integer;
  var V:TMeshVertex;P,Q:TVector3;L2:Single;
  begin
    Result:=-1;
    P:=M.PositionOf(A);Q:=M.PositionOf(B);
    L2:=Sqr(Q.X-P.X)+Sqr(Q.Z-P.Z);
    if L2<=Sqr(1.7) then Exit;
    { Both endpoints belong to the graded pavement. Do not sample the
      unowned bank (or even the water) through the road. Look up the
      welded endpoints on BOTH faces, including the grass side of a
      shared road edge, so neither triangle develops a T junction. }
    if OnRoad(A) and OnRoad(B) then Exit;
    V.Position:=(P+Q)*0.5;
    if not Test(Context,V.Position.X,V.Position.Z,L2,V.Position.Y) then Exit;
    V.Normal:=M.NormalOf(A)+M.NormalOf(B);
    if V.Normal.LengthSqr<1e-8 then V.Normal:=Vector3(0,1,0)
    else V.Normal:=V.Normal.Normalize;
    V.UV:=(M.UVOf(A)+M.UVOf(B))*0.5;
    V.OsmId:=M.OsmIdOf(A);
    Result:=M.AppendVertex(V,M.MatIdOf(A))
  end;

  procedure Divide(T,A,B,C,Depth:Integer);
  var AB,BC,CA:Integer;
    procedure Pair(P,Q,R,PQ:Integer);
    begin
      Divide(T,P,PQ,R,Depth);Divide(-1,PQ,Q,R,Depth)
    end;
    procedure Triple(P,Q,R,PQ,QR:Integer);
    begin
      Divide(T,PQ,Q,QR,Depth);
      if (M.PositionOf(P)-M.PositionOf(QR)).LengthSqr <
         (M.PositionOf(PQ)-M.PositionOf(R)).LengthSqr then begin
        Divide(-1,P,PQ,QR,Depth);Divide(-1,P,QR,R,Depth)
      end else begin
        Divide(-1,P,PQ,R,Depth);Divide(-1,PQ,QR,R,Depth)
      end
    end;
  begin
    if Depth>0 then begin
      AB:=Midpoint(A,B);BC:=Midpoint(B,C);CA:=Midpoint(C,A);Dec(Depth);
      case Ord(AB>=0)+2*Ord(BC>=0)+4*Ord(CA>=0) of
        0:;
        1:begin Pair(A,B,C,AB);Exit end;
        2:begin Pair(B,C,A,BC);Exit end;
        4:begin Pair(C,A,B,CA);Exit end;
        3:begin Triple(A,B,C,AB,BC);Exit end;
        6:begin Triple(B,C,A,BC,CA);Exit end;
        5:begin Triple(C,A,B,CA,AB);Exit end;
        7:begin
          Divide(T,A,AB,CA,Depth);Divide(-1,B,BC,AB,Depth);
          Divide(-1,C,CA,BC,Depth);Divide(-1,AB,BC,CA,Depth);Exit
        end
      end
    end;
    if T<0 then M.AppendTriangle(A,B,C,Key)
    else if (A<>M.Indices[3*T]) or (B<>M.Indices[3*T+1]) or (C<>M.Indices[3*T+2]) then
      M.SetTriangle(T,A,B,C)
  end;

begin
  if (M=nil) or (not Assigned(Test)) then Exit(0);
  SetLength(Paved,M.Pool.Count);
  for I:=0 to M.VertexCount-1 do
    if (M.MatIdOf(I) in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_DIRT]) or
       (M.OsmIdOf(I)=ROAD_LANDING_OWNER) then
      Paved[M.Verts[I].PoolIdx]:=True;
  NT:=M.TriangleCount;
  for I:=0 to NT-1 do begin
    if I and 65535=0 then CheckGenerationCancelled;
    Key:=M.TriTileKeyOf(I);
    Divide(I,M.Indices[3*I],M.Indices[3*I+1],M.Indices[3*I+2],MaxDepth)
  end;
  Result:=M.TriangleCount-NT
end;
end.

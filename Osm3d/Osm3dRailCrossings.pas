unit Osm3dRailCrossings;
{$mode objfpc}{$H+}
{ The ballasted bed has low priority against a street. Only the two
  steel heads continue through paving. They share the street's surface
  and edge vertices and never create a second wheel contact. }
interface

uses Osm3dGeomMesh, Osm3dGeomRoads, Osm3dCarveGround;

procedure CaptureRailHeads(Mesh:TMesh;const Roads:TRoadCenterlineSegArray;
  var Bag:TLatRingBag);

implementation

uses Math, Generics.Collections, Osm3dGeoMath, Osm3dGenerationProgress;
const
  Cell=32;

type
  TCorner=record X,Z,U:Double end;
  TPoly=array[0..5] of TCorner;

function Clip(const Src:TPoly;N:Integer;Limit,Sign:Double;out Dst:TPoly):Integer;
var J:Integer;A,B:TCorner;S,T,F:Double;
begin
  Result:=0;if N<3 then Exit;
  A:=Src[N-1];S:=(A.U-Limit)*Sign;
  for J:=0 to N-1 do begin
    B:=Src[J];T:=(B.U-Limit)*Sign;
    if ((S<0) and (T>0)) or ((S>0) and (T<0)) then begin
      F:=S/(S-T);
      Dst[Result].X:=A.X+(B.X-A.X)*F;Dst[Result].Z:=A.Z+(B.Z-A.Z)*F;
      Dst[Result].U:=Limit;Inc(Result)
    end;
    if T>=0 then begin Dst[Result]:=B;Inc(Result) end;
    A:=B;S:=T
  end
end;

procedure CaptureRailHeads(Mesh:TMesh;const Roads:TRoadCenterlineSegArray;
  var Bag:TLatRingBag);
var Cells:specialize TDictionary<Int64,Boolean>;
    I,K,N:Integer;A,B,C:TPoly;Ring:array[0..5]of TScatterPoint;
    V:TMeshVertex;LoX,LoZ,HiX,HiZ,R:Double;
  function CellRange(X0,Z0,X1,Z1:Double;Mark:Boolean):Boolean;
  var X,Z:Integer;Key:Int64;
  begin
    Result:=False;
    if (X1-X0>32768) or (Z1-Z0>32768) then Exit;
    for Z:=Floor(Z0/Cell) to Floor(Z1/Cell) do
      for X:=Floor(X0/Cell) to Floor(X1/Cell) do begin
        Key:=(Int64(X) shl 32) or Cardinal(Z);
        if Mark then Cells.AddOrSetValue(Key,True)
        else if Cells.ContainsKey(Key) then Exit(True)
      end
  end;
  procedure Rail(UMin,UMax:Double);
  var J:Integer;
  begin
    N:=Clip(A,3,UMin,1,B);N:=Clip(B,N,UMax,-1,C);if N<3 then Exit;
    for J:=0 to N-1 do begin Ring[J].X:=C[J].X;Ring[J].Z:=C[J].Z end;
    BagAddRingWorld(Bag,Slice(Ring,N),True)
  end;
begin
  Bag:=Default(TLatRingBag);
  if (Mesh=nil) or (Mesh.TriangleCount=0) or (Length(Roads)=0) then Exit;
  Cells:=specialize TDictionary<Int64,Boolean>.Create;
  try
    for I:=0 to High(Roads) do with Roads[I] do begin
      if IsBridge or (Width<0.5) then Continue;
      R:=Width*0.5+1;
      CellRange(Min(X0,X1)-R,Min(Z0,Z1)-R,Max(X0,X1)+R,Max(Z0,Z1)+R,True)
    end;
    for I:=0 to Mesh.TriangleCount-1 do begin
      if (I and 1023)=0 then CheckGenerationCancelled;
      for K:=0 to 2 do begin
        V:=Mesh.VertexAt[Mesh.IndexAt[3*I+K]];
        A[K].X:=V.Position.X;A[K].Z:=V.Position.Z;A[K].U:=V.UV.X
      end;
      LoX:=Min(A[0].X,Min(A[1].X,A[2].X));HiX:=Max(A[0].X,Max(A[1].X,A[2].X));
      LoZ:=Min(A[0].Z,Min(A[1].Z,A[2].Z));HiZ:=Max(A[0].Z,Max(A[1].Z,A[2].Z));
      if not CellRange(LoX,LoZ,HiX,HiZ,False) then Continue;
      Rail(RAIL_U_MIN,RAIL_U_MAX);Rail(1-RAIL_U_MAX,1-RAIL_U_MIN)
    end
  finally Cells.Free end
end;
end.

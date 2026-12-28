program DogRouteTests;

{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, Osm3dTileX3D, Osm3dVergeObjects,
  Osm3dGeomPOI, Osm3dGeomMesh, Osm3dSceneMaterials, GameDogRoute, GameDogBehavior;

var Checks: Integer; MinGap,MaxStep: Single;

procedure Check(OK: Boolean; const Msg: String);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg);
end;

procedure CheckFence;
var M:TTileModel;Panel:TMesh;Index:TVergeObjectIndex;R:TDogVicinity;
    K:Integer;Gap,X:Single;
  procedure Wall(X0,X1:Single);
  var V:Integer;
  begin
    V:=Panel.AddVertex(Vector3(X0,0,0));
    Panel.AddVertex(Vector3(X1,0.2,0));
    Panel.AddVertex(Vector3(X1,1.4,0));
    Panel.AddVertex(Vector3(X0,1.2,0));
    Panel.AddQuad(V,V+1,V+2,V+3);
  end;
begin
  M:=TTileModel.Create;
  try
    Panel:=TMesh.Create('gate');
    Wall(-9,-1);Wall(1,9);
    M.AddMesh('gate',smkFence5,Panel);
    Index:=BuildVergeObjects(M,35,26,0.75,4);
  finally M.Free end;
  Check(Length(Index.Discs)=40,'upright quad indexed more or less than once');
  R:=Default(TDogVicinity);R.Objects:=Index.Discs;
  for K:=-60 to 60 do begin
    X:=35+K*0.1;
    if Abs(K)>8 then
      Check(not DogRouteClear(R,Vector3(X,4,25),Vector3(X,4,27),Gap),'gap inside fence panel');
  end;
  Check(DogRouteClear(R,Vector3(35,4,25),Vector3(35,4,27),Gap),'open gate filled');
  Check(DogRouteClear(R,Vector3(33,0,25),Vector3(33,0,27),Gap),'other height blocked');
  Writeln('PASS sloped fence, tile transform, open gate and different levels');
end;

procedure CheckIndex;
var
  M: TTileModel;
  T: TTileTreeRec;
  P: TTilePOIRec;
  I,J,N,K: Integer;
  Index: TVergeObjectIndex;
  Hits: TVergeDiscs;
  At: TVector3;
begin
  M:=TTileModel.Create;
  try
    Index:=BuildVergeObjects(M,123,456,0.87);
    N:=0;
    CollectVergeObjects(Index,Vector3(123,1,456),200,Hits,N);
    Check(N=0,'empty map');
    T:=Default(TTileTreeRec);
    T.X:=-6; T.Y:=3; T.Z:=4; T.Scale:=14;
    M.AddTree(T);
    T.IsShrub:=True; T.X:=16; T.Scale:=2;
    M.AddTree(T);
    P:=Default(TTilePOIRec);
    P.Kind:=pkxLampRoad;
    P.Position:=Vector3(43,2,-13);
    M.AddPOI(P.Kind,P.Position);
    P.Kind:=pkxBench;
    P.Position:=Vector3(18,3,-14);
    M.AddPOI(P.Kind,P.Position);
    SetLength(M.Vehicles,1);
    M.Vehicles[0].Position:=Vector3(4,3,-21);
    M.Vehicles[0].Yaw:=Pi*0.49;
    Index:=BuildVergeObjects(M,123,456,0.87);
  finally M.Free end;
  Check(Length(Index.Discs)>7,'missing props');
  N:=0;
  CollectVergeObjects(Index,Vector3(117.78,3,460),0.05,Hits,N);
  Check((N=1) and (Hits[0].W>0.11) and (Abs(Hits[0].X-117.78)<0.001),'tile/world scale');
  N:=0;
  CollectVergeObjects(Index,Vector3(128.3,3,435),0.08,Hits,N);
  Check(N>0,'parked vehicle not covered');
  for I:=-9 to 8 do for J:=-7 to 8 do begin
    At:=Vector3(I*7.0+123,0,J*7.0+456);
    K:=0;
    for N:=0 to High(Index.Discs) do with Index.Discs[N] do
      if Sqr(X-At.X)+Sqr(Z-At.Z)<=Sqr(5.62+W) then Inc(K);
    N:=0;
    CollectVergeObjects(Index,At,5.62,Hits,N);
    Check(N=K,'grid disagrees with all-object query');
  end;
end;

procedure CheckRun(Foot,Radius,Delta: Single; Side: Integer);
var
  Region: TDogVicinity;
  A,B,Right,Forward: TVector3;
  M,Prev,Gap,Nominal: Single;
  Trail: TDogTrail;
  I: Integer;
begin
  Right:=Vector3(Side,0,0);
  Forward:=Vector3(0,0,1);
  Region:=Default(TDogVicinity);
  SetLength(Region.Objects,1);
  Nominal:=DogRunIn(Foot);
  Region.Objects[0]:=Vector4((Nominal+Delta)*Side,2,Foot,Radius);
  Trail:=Default(TDogTrail);
  Prev:=0;
  for I:=0 to 31 do begin
    A:=Vector3(0,2,I*StationStep);
    M:=DogRunMargin(Region,A,Forward,Right,I*StationStep);
    B:=A+Right*M;
    Check(M>=0.72-1e-5,'detour into carriageway');
    if I>0 then begin
      A:=Trail.Points[I-1];
      Check(DogRouteClear(Region,A,B,Gap),'approach touched trunk');
      MinGap:=Min(MinGap,Gap);
      Check(DogRouteClear(Region,A+Right*0.52,B+Right*0.52,Gap),'no clearance for group');
      MaxStep:=Max(MaxStep,Abs(Prev-M));
    end;
    Check(AddDogStation(Trail,B),'detour too sharp');
    Prev:=M;
  end;
  Check(Abs(M-0.72)<1e-4,'did not return to verge');
end;

procedure CheckCorridor;
var R: TDogVicinity; A,B,F,Right: TVector3; Gap,Width: Single;
begin
  F:=Vector3(0,0,1);
  Right:=Vector3(-1,0,0);
  A:=Vector3(-0.74,2,0);
  B:=A+F*1.2;
  R:=Default(TDogVicinity);
  SetLength(R.Objects,1);
  R.Objects[0]:=Vector4(-0.74,2,0.60,0.087);
  Check(not DogRouteClear(R,A,B,Gap),'post between stations');
  Width:=HandlerClearance(R,Vector3(0,2,-1),F,Right,0.94);
  Check((Width>0) and (Width<0.33),'did not file in before post');
  Check(HandlerClearance(R,Vector3(0,2,3),F,Right,0.94)>0.92,'still avoiding passed post');
  R.Objects[0].Y:=6;
  Check(DogRouteClear(R,A,B,Gap),'post on bridge');
  Check(HandlerClearance(R,Vector3(0,2,0),F,Right,0.94)>0.92,'shifted under bridge');
end;

var Side,I: Integer;
begin
  MinGap:=100;
  CheckIndex;
  CheckFence;
  CheckCorridor;
  for Side:=-1 to 1 do if Side<>0 then for I:=0 to 29 do begin
    CheckRun(3.2+I*0.83,0.48,-0.36,Side);
    CheckRun(3.2+I*0.83,0.16,0,Side);
    CheckRun(3.2+I*0.83,0.32,0.29,Side);
  end;
  Writeln('PASS verge routes ',Checks,' checks, minimum clearance ',MinGap:0:3,
    ' m, maximum side step ',MaxStep:0:3,' m');
end.

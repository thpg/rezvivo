program RoadsideLightingTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dOsmData, Osm3dGeomMesh,
  Osm3dGroundComposite, Osm3dGroundSurfaceQuery, Osm3dGeomPOI, Osm3dGeomRoads,
  Osm3dGeomVegetation, Osm3dVehicleData, Osm3dRoadsideLighting;
var
  Projection:TLocalProjection;
  C:TGroundCompositeMesh;
  Q:TGroundSurfaceQuery;
  D:TOSMDataset;
  Checks:Integer;
  Fixtures:TPOIInstanceArray;
  Forest:TForestBuildResult;
  Cars:TTileVehicles;
  Roads:TRoadCenterlineSegArray;
procedure Check(Ok:Boolean;const Msg:string);
begin
  Inc(Checks);
  if not Ok then raise Exception.Create(Msg);
end;

function Node(Id:Int64;X,Z:Double):TOSMNode;
begin
  Result:=TOSMNode.Create(Id,Projection.Unproject(X,Z));
  D.AddNode(Result);
end;

function Quad(Id:Int64;X0,Z0,X1,Z1:Double;const Key,Value:string;
  Backwards:Boolean=False):TOSMWay;
var I:Integer;
begin
  Result:=TOSMWay.Create(Id);
  D.AddWay(Result);
  if Key<>'' then Result.Tags.Add(Key,Value);
  Node(Id*10,X0,Z0); Node(Id*10+1,X1,Z0);
  Node(Id*10+2,X1,Z1); Node(Id*10+3,X0,Z1);
  SetLength(Result.NodeRefs,5);
  for I:=0 to 4 do
    if Backwards then Result.NodeRefs[I]:=Id*10+(6-I) mod 4
    else Result.NodeRefs[I]:=Id*10+I mod 4;
end;


procedure Surface(Material:Integer; Slope:Single=0.07);
var V:TMeshVertex;
  procedure Corner(X,Z:Single);
  begin
    V.Position:=Vector3(X,100+X*Slope,Z);
    C.AppendVertex(V,Material);
  end;
begin
  FreeAndNil(Q);
  FreeAndNil(C);
  C:=TGroundCompositeMesh.Create;
  V:=Default(TMeshVertex); V.Normal:=Vector3(0,1,0);
  Corner(-60,-100); Corner(280,-100); Corner(280,100); Corner(-60,100);
  C.AppendTriangle(0,2,1); C.AppendTriangle(0,3,2);
  C.TrimArrays;
  Q:=TGroundSurfaceQuery.Create(C);
end;

function Street(const Kind,Lit:string; Reverse:Boolean=False; Divisions:Integer=20):TOSMWay;
var I:Integer;
begin
  FreeAndNil(D);
  D:=TOSMDataset.Create;
  Fixtures:=nil; Forest:=Default(TForestBuildResult); Cars:=nil; Roads:=nil;
  Result:=TOSMWay.Create(100);
  D.AddWay(Result);
  Result.Tags.Add('highway',Kind);
  if Lit<>'' then Result.Tags.Add('lit',Lit);
  SetLength(Result.NodeRefs,Divisions+1);
  for I:=0 to Divisions do begin
    Node(I+1,200.0*I/Divisions,0);
    if Reverse then Result.NodeRefs[Divisions-I]:=I+1 else Result.NodeRefs[I]:=I+1;
  end;
end;

procedure Generate;
begin
  AppendLitWayLamps(D,Projection,Q,Roads,Cars,Forest,Fixtures);
end;

procedure Absent(const Why:string);
begin
  Generate;
  Check(Length(Fixtures)=0,Why);
end;

procedure Limits;
var W:TOSMWay;
  procedure Blocked(const K,V:string);
  begin
    Street('residential','yes').Tags.Add(K,V);
    Absent(K+'='+V);
  end;
begin
  Street('residential',''); Absent('unknown');
  Street('primary','no'); Absent('unlit');
  Street('living_street','limited'); Absent('limited');
  Street('construction','yes'); Absent('unsupported class');
  Blocked('access','private'); Blocked('access','no'); Blocked('layer','-1');
  Blocked('tunnel','yes'); Blocked('bridge','yes'); Blocked('service','driveway');
  Blocked('covered','yes'); Blocked('junction','roundabout'); Blocked('area','yes');
  Blocked('embankment','yes'); Blocked('indoor','yes');
  W:=Street('residential','yes'); W.NodeRefs[8]:=999; Absent('incomplete');
  W:=Street('residential','yes'); W.NodeRefs[20]:=W.NodeRefs[0]; Absent('closed');
  Street('residential','yes');
  Surface(GROUND_MAT_WATER); Absent('water');
  Surface(GROUND_MAT_ASPHALT); Absent('asphalt');
  Surface(GROUND_MAT_ROAD_MINOR); Absent('crossing');
  Surface(GROUND_MAT_PITCH_FOOT); Absent('soccer field');
  Surface(GROUND_MAT_TERRAIN,1.3); Absent('steep bank');
  Surface(GROUND_MAT_TERRAIN);
end;

procedure ExpectSame(const A:TPOIInstanceArray);
var I:Integer;
begin
  Check(Length(A)=Length(Fixtures),'same pole count');
  for I:=0 to High(A) do begin
    Check((A[I].Position-Fixtures[I].Position).Length<0.015,'stable station');
    Check(Abs(Cos(A[I].Rotation)-Cos(Fixtures[I].Rotation))<0.001,'faces road');
    Check(A[I].Height=Fixtures[I].Height,'consistent height');
  end;
end;

procedure Layout;
var A:TPOIInstanceArray; I,J:Integer; P:TVector3; Z:Single;
begin
  Street('residential','yes'); Generate;
  A:=Copy(Fixtures);
  Check((Length(A)>=5) and (Length(A)<=7),'arc length across short segments');
  for I:=0 to High(A) do begin
    P:=A[I].Position;
    Check(A[I].Kind=pkxLampRoad,'road fixture');
    Check((P.X>7) and (P.X<193),'no junction endpoints');
    Check((Abs(P.Z)>3) and (Abs(P.Z)<9),'roadside');
    Check(Abs(P.Y-(100+P.X*0.07))<0.001,'sits on graded terrain');
    Check(Cos(A[I].Rotation)*P.Z<0,'arm to centre');
    Check((A[I].Height>=7.2) and (A[I].Height<=8.5),'road height');
    for J:=0 to I-1 do Check((P-A[J].Position).Length>21,'separation');
  end;
  Generate; ExpectSame(A);
  Street('residential','yes',True); Generate; ExpectSame(A);
  Street('residential','yes',False,1); Generate; ExpectSame(A);
  Street('footway','24/7'); Generate;
  Check(Length(Fixtures)>Length(A),'closer path lights');
  for I:=0 to High(Fixtures) do begin
    Check(Fixtures[I].Kind=pkxLampPark,'park fixture');
    Check(Fixtures[I].Height<=4.51,'pedestrian height');
  end;
  Street('residential','yes');
  SetLength(Fixtures,1); Fixtures[0]:=A[2]; Fixtures[0].Kind:=pkxLampCurved;
  Generate;
  Check((Fixtures[0].Kind=pkxLampCurved) and
    ((Fixtures[0].Position-A[2].Position).Length<0.001),'mapped fixture retained');
  for I:=1 to High(Fixtures) do Check((Fixtures[I].Position-A[2].Position).Length>32,'mapped spacing');
  Street('residential','yes');
  P:=A[0].Position; Z:=Sign(P.Z);
  Quad(501,-8,Min(1*Z,27*Z),210,Max(1*Z,27*Z),'building','house');
  Generate;
  Check(Length(Fixtures)=Length(A),'unobstructed side available');
  for I:=0 to High(Fixtures) do Check(Fixtures[I].Position.Z*Z<0,'opposite side');
  Street('residential','yes');
  Quad(501,-8,-27,210,27,'amenity','school');
  Absent('school compound');
  Street('residential','yes');
  SetLength(Roads,1); Roads[0].X0:=-10; Roads[0].X1:=210; Roads[0].Width:=24;
  Absent('actual widened road');
  Street('residential','yes');
  SetLength(Forest.Trees,Length(A)); SetLength(Cars,Length(A));
  for I:=0 to High(A) do begin
    P:=A[I].Position;
    Forest.Trees[I].X:=P.X; Forest.Trees[I].Z:=P.Z;
    Cars[I].Position:=Vector3(P.X,P.Y,-P.Z);
  end;
  Absent('trees and parked cars');
  Street('tertiary','yes',False,1); Generate;
  A:=Copy(Fixtures);
  Check(Length(A)>=5,'initial urban lights');
  Street('tertiary','yes',False,1);
  SetLength(Forest.Trees,Length(A)); SetLength(Cars,Length(A));
  for I:=0 to High(A) do begin
    P:=A[I].Position;
    Forest.Trees[I].X:=P.X; Forest.Trees[I].Z:=P.Z;
    Cars[I].Position:=Vector3(P.X,P.Y,-P.Z)
  end;
  Generate;
  Check(Length(Fixtures)>=4,'no alternate positions on long lit street');
  for I:=0 to High(Fixtures) do for J:=0 to High(A) do
    Check(Abs(Fixtures[I].Position.X-A[J].Position.X)>2.7,'alternate overlaps original obstacle');
end;

procedure WalkEdge;
var A:TPOIInstanceArray; V:TMeshVertex; I:Integer; P:TVector3;
  procedure AddVertex(X,Z:Single);
  begin
    V.Position:=Vector3(X,100.04,Z);
    C.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
  end;
  procedure Sidewalk(Reverse:Boolean);
  var W:TOSMWay;
  begin
    W:=Street('footway','yes',Reverse);
    W.Tags.Add('footway','sidewalk');
    W.Tags.Add('width','2.2');
  end;
begin
  Surface(GROUND_MAT_GRASS,0);
  Sidewalk(False);Generate;
  A:=Copy(Fixtures);
  Check(Length(A)>5,'lamps lost along unexpanded sidewalk');
  for I:=0 to High(A) do
    Check(Abs(A[I].Position.Z)<2.64,'unnecessary offset');
  { Change only the finished material, keeping original path and width. }
  V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
  AddVertex(-10,-2.61);AddVertex(210,-2.61);AddVertex(210,2.61);AddVertex(-10,2.61);
  C.AppendTriangle(4,6,5);C.AppendTriangle(4,7,6);
  Check(not Q.NearMaterial(Vector3(0,100,0),0.62,GROUND_MAT_ROAD_FOOTWAY),'stale unindexed edge');
  Q.IncludeAppended;
  Check(Q.NearMaterial(Vector3(0,100,0),0,GROUND_MAT_ROAD_FOOTWAY),'disk inside triangle');
  Check(Q.NearMaterial(Vector3(50,100,-3.22),0.62,GROUND_MAT_ROAD_FOOTWAY),'near an edge');
  Check(not Q.NearMaterial(Vector3(50,100,-3.24),0.62,GROUND_MAT_ROAD_FOOTWAY),'edge too far');
  Check(Q.NearMaterial(Vector3(-10.40,100,3.01),0.62,GROUND_MAT_ROAD_FOOTWAY),'corner within radius');
  Check(not Q.NearMaterial(Vector3(-10.45,100,3.06),0.62,GROUND_MAT_ROAD_FOOTWAY),'square instead of disk');
  Check(not Q.NearMaterial(Vector3(0,103,0),0.62,GROUND_MAT_ROAD_FOOTWAY),'other deck');
  Sidewalk(False);Generate;
  Check(Length(Fixtures)=Length(A),'lamps lost on expanded sidewalk');
  for I:=0 to High(Fixtures) do begin
    P:=Fixtures[I].Position;
    Check(Abs(P.Z)>3.23,'pole on widened walk');
    Check(Abs(P.Z)<4.30,'pole too far from path');
    Check(Abs(P.X-A[I].Position.X)<0.02,'station moved');
    Check(Abs(P.Y-100)<0.001,'pole base at wrong height');
  end;
  A:=Copy(Fixtures);
  Sidewalk(True);Generate;ExpectSame(A);
  Sidewalk(False);
  Quad(501,-8,-24,208,-4,'building','house');
  Quad(502,-8,4,208,24,'building','house');
  Absent('pole in facade after widening');
end;

begin
  Projection:=TLocalProjection.Create(TLatLon.Make(55.76,37.42));
  try
    Surface(GROUND_MAT_GRASS);
    Limits;
    Layout;
    WalkEdge;
    WriteLn('RoadsideLightingTests PASS ',Checks,' checks');
  finally Q.Free; C.Free; D.Free; Projection.Free end;
end.

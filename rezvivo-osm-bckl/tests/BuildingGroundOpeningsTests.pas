program BuildingGroundOpeningsTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeomUtils,
  Osm3dGroundOpenings, Osm3dGeomBuildings, Osm3dBuildingObstacleIndex,
  Osm3dGeomBuilder, Osm3dGeomMesh, Osm3dCarveGround, Osm3dCarveLattice,
  Osm3dHeightmap, Osm3dGeomTerrain, Osm3dTileX3D, Osm3dTileBinary,
  Osm3dGroundComposite, Osm3dRenderGrass, Osm3dGroundSurfaceQuery,
  Osm3dGeoTileGrid, Osm3dOsmData, Osm3dChunk, Osm3dStudioSettings,
  Osm3dSceneAssembler, Osm3dGeomVegetation, Osm3dVehicleData,
  Osm3dOsmIndex, Osm3dBuildingPassages, Osm3dArchitectureVoids;
var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
function Rect(X0,Z0,X1,Z1:Single):TBuildingGroundOpening;
begin
  SetLength(Result,4);Result[0]:=Vector3(X0,0,Z0);Result[1]:=Vector3(X1,0,Z0);
  Result[2]:=Vector3(X1,0,Z1);Result[3]:=Vector3(X0,0,Z1);
end;
function Area(const P:array of TVector3):Double;
var I:Integer;
begin Result:=0;for I:=0 to High(P) do Result:=Result+Double(P[I].X)*P[(I+1) mod Length(P)].Z-Double(P[I].Z)*P[(I+1) mod Length(P)].X;Result:=Abs(Result)*0.5 end;
function Areas(const Pieces:TBuildingGroundOpenings):Double;
var I:Integer;
begin Result:=0;for I:=0 to High(Pieces) do Result:=Result+Area(Pieces[I]) end;
function Contains(const Pieces:TBuildingGroundOpenings;X,Z:Single):Boolean;
begin Result:=InBuildingGroundOpening(Vector3(X,0,Z),Pieces) end;
function MeshContains(M:TMesh;X,Z:Single):Boolean;
var I:Integer;Tri:array[0..2] of TVector3;J:Integer;
begin
  for I:=0 to M.TriangleCount-1 do begin
    for J:=0 to 2 do Tri[J]:=M.Vertices[M.Indices[I*3+J]].Position;
    if TPolygonTriangulator.PointInPolygonXZ(Vector3(X,0,Z),Tri) then Exit(True);
  end;Result:=False;
end;
procedure TestCuts;
var FP,OldFP:TBuildingGroundOpening;H,P:TBuildingGroundOpenings;I,J:Integer;V:TVector3;
begin
  FP:=Rect(0,0,10,10);OldFP:=Copy(FP);H:=nil;
  P:=SubtractBuildingGroundOpenings(FP,H);Check((Length(P)=1) and (Area(P[0])=100),'ordinary footprint unchanged');
  SetLength(H,1);H[0]:=Rect(4,-0.8,6,10.8);
  P:=SubtractBuildingGroundOpenings(FP,H);
  Check((Length(P)=2) and (Abs(Areas(P)-80)<0.0001),'through passage gives two solid sides');
  for I:=0 to 19 do Check(not Contains(P,5,I*0.5),'passage centre open');
  Check(Contains(P,2,5) and Contains(P,8,5),'jambs remain solid');
  for I:=0 to 3 do Check(TVector3.Equals(FP[I],OldFP[I]),'caller footprint untouched');
  V:=H[0][0];H[0][0]:=H[0][3];H[0][3]:=V;V:=H[0][1];H[0][1]:=H[0][2];H[0][2]:=V;
  P:=SubtractBuildingGroundOpenings(FP,H);Check(Abs(Areas(P)-80)<0.0001,'clockwise opening accepted');
  H[0]:=Rect(4,-0.8,6,3);P:=SubtractBuildingGroundOpenings(FP,H);
  Check(Abs(Areas(P)-94)<0.0001,'niche removes only authored depth');
  Check(not Contains(P,5,2) and Contains(P,5,4),'niche back stays solid');
  H[0]:=Rect(-1,-1,11,11);P:=SubtractBuildingGroundOpenings(FP,H);Check(Length(P)=0,'fully removed footprint');
  H[0]:=Rect(20,20,30,30);P:=SubtractBuildingGroundOpenings(FP,H);Check(Abs(Areas(P)-100)<0.0001,'non-overlapping cut no-op');
  SetLength(H,2);H[0]:=Rect(4,-1,6,11);H[1]:=Rect(-1,4,11,6);P:=SubtractBuildingGroundOpenings(FP,H);
  Check(Abs(Areas(P)-64)<0.0001,'overlapping passages not double subtracted');
  SetLength(FP,6);FP[0]:=Vector3(0,0,0);FP[1]:=Vector3(10,0,0);FP[2]:=Vector3(10,0,4);
  FP[3]:=Vector3(4,0,4);FP[4]:=Vector3(4,0,10);FP[5]:=Vector3(0,0,10);
  SetLength(H,1);H[0]:=Rect(1,-1,3,11);P:=SubtractBuildingGroundOpenings(FP,H);
  Check(Abs(Areas(P)-44)<0.0001,'concave footprint preserves disconnected solid domains');
  Check(not Contains(P,2,8) and not Contains(P,8,8) and Contains(P,8,2),'concave outside not filled');
  { Arbitrary rotation, translation and large local world coordinates. }
  for I:=0 to High(FP) do begin V:=FP[I];FP[I]:=Vector3(V.X*0.8-V.Z*0.6+10000,0,V.X*0.6+V.Z*0.8-10000) end;
  for I:=0 to High(H) do for J:=0 to High(H[I]) do begin V:=H[I][J];H[I][J]:=Vector3(V.X*0.8-V.Z*0.6+10000,0,V.X*0.6+V.Z*0.8-10000) end;
  P:=SubtractBuildingGroundOpenings(FP,H);Check(Abs(Areas(P)-44)<0.03,'rotated translated precision');
end;
procedure TestIntegration;
var C:TBuildingShadowCasters;Obs,Shifted:TBuildingObstacleArray;Idx:TBuildingObstacleIndex;
  B,T,X,Z:Single;M:TMesh;Bag:TLatRingBag;I,J:Integer;P:TBuildingGroundOpening;
  A,V,W,N:TVector3;
begin
  SetLength(C,2);C[0]:=Default(TBuildingShadowCaster);C[0].Footprint:=Rect(0,0,10,10);
  C[0].BaseY:=2;C[0].MaxY:=12;SetLength(C[0].GroundOpenings,1);C[0].GroundOpenings[0]:=Rect(4,-0.8,6,10.8);
  C[1]:=Default(TBuildingShadowCaster);C[1].Footprint:=Rect(20,0,30,10);C[1].BaseY:=3;C[1].MaxY:=4;
  Obs:=CastersToObstacles(C);Check(Length(Obs)=3,'two passage obstacles and one ordinary building');
  Idx:=TBuildingObstacleIndex.Create;
  try
    Idx.AddObstacles(Obs,7);Check(not Idx.TryQuery(5,5,B,T),'runtime index allows passage');
    Check(Idx.TryQuery(2,5,B,T) and (B=2) and (T=12),'runtime jamb height envelope preserved');
    X:=5;Z:=5;Check(not Idx.TryPushOutXZ(X,Z,B,T,0.2),'route clearance keeps centreline');
    Check(Idx.TryQuery(25,5,B,T),'ordinary building stays blocked');
    X:=Obs[0].MinX;Z:=Obs[0].Footprint[0].X;
    Shifted:=OffsetObstaclesXZ(Obs,100,-100,2);Idx.Clear;Idx.AddObstacles(Shifted,8);
    Check(not Idx.TryQuery(110,-95,B,T) and Idx.TryQuery(104,-95,B,T),'mount offset and longitude scale keep opening');
    Check((Obs[0].MinX=X) and (Obs[0].Footprint[0].X=Z),'offset did not mutate source');
  finally Idx.Free end;
  SetLength(C,1);M:=BuildBuildingBasesMesh(C,4);
  try
    Check(not MeshContains(M,5,-0.5) and not MeshContains(M,5,10.5),'expanded pavement leaves both entrances clear');
    Check(not MeshContains(M,5,5) and MeshContains(M,2,-0.5),'expanded pavement cuts only opening');
    for I:=0 to M.TriangleCount-1 do begin
      A:=M.Vertices[M.Indices[I*3]].Position;V:=M.Vertices[M.Indices[I*3+1]].Position;W:=M.Vertices[M.Indices[I*3+2]].Position;
      N:=TVector3.CrossProduct(V-A,W-A);Check(N.Y>0.00001,'base triangles face upward');
    end;
  finally M.Free end;
  Bag:=Default(TLatRingBag);M:=BuildBuildingBasesMesh(C,4,@Bag);
  try
    Check(M.TriangleCount=0,'int-first avoids throwaway mesh');Check(Bag.N>=2,'int-first has cut solid rings');
    for I:=0 to Bag.N-1 do begin
      SetLength(P,Length(Bag.Rings[I]));
      for J:=0 to High(P) do P[J]:=Vector3(LatToWorld(Bag.Rings[I][J].X),0,LatToWorld(Bag.Rings[I][J].Z));
      Check(not TPolygonTriangulator.PointInPolygonXZ(Vector3(5,0,-0.5),P),'int-first entrance clear');
      Check(not TPolygonTriangulator.PointInPolygonXZ(Vector3(5,0,5),P),'int-first tunnel clear');
    end;
  finally M.Free end;
end;
procedure TestCacheRoundtrip;
var C:TBuildingShadowCasters;Model,Loaded:TTileModel;Stream:TMemoryStream;
  Path:string;
  procedure Verify;
  var Idx:TBuildingObstacleIndex;B,T:Single;I,J:Integer;
  begin
    Check(Length(Loaded.BuildingObstacles)=Length(Model.BuildingObstacles),'cache keeps every split solid piece');
    for I:=0 to High(Model.BuildingObstacles) do begin
      Check(Length(Loaded.BuildingObstacles[I].Footprint)=Length(Model.BuildingObstacles[I].Footprint),'cache keeps polygon vertex count');
      for J:=0 to High(Model.BuildingObstacles[I].Footprint) do
        Check(TVector3.Equals(Loaded.BuildingObstacles[I].Footprint[J],Model.BuildingObstacles[I].Footprint[J],0.001),'cache keeps solid geometry');
    end;
    Idx:=TBuildingObstacleIndex.Create;
    try Idx.AddObstacles(Loaded.BuildingObstacles,1);
      Check(not Idx.TryQuery(5,5,B,T) and Idx.TryQuery(2,5,B,T),'cached passage remains traversable');
    finally Idx.Free end;
  end;
begin
  SetLength(C,1);C[0]:=Default(TBuildingShadowCaster);C[0].Footprint:=Rect(0,0,10,10);
  C[0].BaseY:=0;C[0].MaxY:=12;SetLength(C[0].GroundOpenings,1);C[0].GroundOpenings[0]:=Rect(4,-0.8,6,10.8);
  Model:=TTileModel.Create;Stream:=TMemoryStream.Create;
  try
    Model.BuildingObstacles:=CastersToObstacles(C);Model.Origin:=TLatLon.Make(55,37);
    TTileX3D.SaveStream(Stream,Model);Stream.Position:=0;Loaded:=TTileX3D.LoadStream(Stream);
    try Verify finally Loaded.Free end;
    Path:=IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+'passages-cache.o3db';
    TTileBinary.SaveFile(Path,Model);Loaded:=TTileBinary.LoadFile(Path,[tblBuildings]);
    try Verify finally Loaded.Free end;
  finally Stream.Free;Model.Free end;
end;
procedure TestObstacleCoverage;
var Box:TLatLonBox;HM:THeightmap;Proj:TLocalProjection;Sampler:TTerrainSampler;
  C:TBuildingShadowCasters;Mask,Ordinary:TBytes;IX,IZ,I,InsideCount,SolidCount:Integer;X,Z:Single;P:TVector3;
  { Terrain stays continuous. The obstacle index still distinguishes an
    open passage from covered ground and overlapping solid buildings. }
  function OccupiedNodes:TBytes;
  var Idx:TBuildingObstacleIndex;BX,BZ:Integer;PX,PZ,Lo,Hi:Single;
  begin
    Result:=nil;SetLength(Result,Sampler.GridX*Sampler.GridZ);
    Idx:=TBuildingObstacleIndex.Create;
    try
      Idx.AddObstacles(CastersToObstacles(C),1);
      for BZ:=0 to Sampler.GridZ-1 do for BX:=0 to Sampler.GridX-1 do
        if Sampler.NodePositionXZ(BX,BZ,PX,PZ) and Idx.TryQuery(PX,PZ,Lo,Hi) then
          Result[BZ*Sampler.GridX+BX]:=1;
    finally Idx.Free end;
  end;
begin
  Box.MinLat:=54.9995;Box.MaxLat:=55.0005;Box.MinLon:=36.999;Box.MaxLon:=37.001;
  Proj:=TLocalProjection.Create(TLatLon.Make(55,37),55);HM:=THeightmap.Create(256,256,Box);
  try
    Sampler:=TTerrainSampler.Create(HM,Proj,1,17);Sampler.PrecomputeNodePositions(Proj);
    try
      SetLength(C,1);C[0]:=Default(TBuildingShadowCaster);C[0].Footprint:=Rect(-20,-20,20,20);
      C[0].MaxY:=12;Ordinary:=OccupiedNodes;
      SetLength(C[0].GroundOpenings,1);C[0].GroundOpenings[0]:=Rect(-3,-21,3,21);
      Mask:=OccupiedNodes;InsideCount:=0;SolidCount:=0;
      for IZ:=0 to Sampler.GridZ-1 do for IX:=0 to Sampler.GridX-1 do begin
        Check(Sampler.NodePositionXZ(IX,IZ,X,Z),'terrain node available');P:=Vector3(X,0,Z);I:=IZ*Sampler.GridX+IX;
        if (Abs(X)<2.5) and (Abs(Z)<19) then begin Inc(InsideCount);Check((Ordinary[I]=1) and (Mask[I]=0),'passage remains traversable') end;
        if (Abs(X)>4) and (Abs(X)<19) and (Abs(Z)<19) then begin Inc(SolidCount);Check(Mask[I]=1,'solid building still blocks movement') end;
      end;
      Check((InsideCount>10) and (SolidCount>10),'test actually covered opening and solid terrain');
      SetLength(C,2);C[1]:=Default(TBuildingShadowCaster);C[1].Footprint:=Rect(-20,-20,20,20);
      C[1].MaxY:=12;Mask:=OccupiedNodes;Check(Length(Mask)=Length(Ordinary),'overlap mask size');
      for I:=0 to High(Mask) do Check(Mask[I]=Ordinary[I],'solid overlapping building keeps ownership');
    finally Sampler.Free end;
  finally HM.Free;Proj.Free end;
end;
procedure TestThroughWindows;
var P:TArchitecturePassages;M:TMesh;I:Integer;A,B,C,Normal:TVector3;
    V,U,W:TMeshVertex;Covered,Above,Side:Boolean;
begin
  M:=TMesh.Create('wall');
  try
    A:=Vector3(-15,0,0);B:=Vector3(15,0,0);Normal:=Vector3(0,0,1);
    SetLength(P,1);
    P[0].SourceWay:=101;P[0].Through:=True;
    P[0].A:=Vector3(0,0,0);P[0].B:=Vector3(0,0,-12);
    P[0].Width:=4;P[0].Height:=3.6;
    Check(not EmitThroughWall(P,M,A+Normal,B+Normal,Normal,Normal,18,10,6,0),
      'parallel wall outside opening untouched');
    Check(EmitThroughWall(P,M,A,B,Normal,Normal,18,10,6,0),'wall matched to passage');
    Covered:=False;Above:=False;Side:=False;
    for I:=0 to M.TriangleCount-1 do begin
      V:=M.VertexAt[M.IndexAt[3*I]];
      U:=M.VertexAt[M.IndexAt[3*I+1]];
      W:=M.VertexAt[M.IndexAt[3*I+2]];
      C:=(V.Position+U.Position+W.Position)*(1/3);
      if Abs(C.X)>3 then begin
        Check(Max(V.UV.Y,Max(U.UV.Y,W.UV.Y))>0,'complete neighbouring bays kept');Side:=True
      end else if C.Y<6 then begin
        Check((V.UV.Y=0) and (U.UV.Y=0) and (W.UV.Y=0),'no partial window at jamb');
        Covered:=True
      end else begin
        Check(Min(V.UV.Y,Min(U.UV.Y,W.UV.Y))>=2,'upper floor alignment');Above:=True
      end
    end;
    Check(Covered and Side and Above,'head and flanking bays retained')
  finally M.Free end
end;
procedure TestContinuousTerrain(ThroughDrive:Boolean=False);
var Grid:TGeoTileGrid;Id:TGeoTileId;Box:TLatLonBox;HM:THeightmap;
  DS:TOSMDataset;Proj:TLocalProjection;Chunk:TOsm3dChunkData;
  Builder:TGeometryBuilder;Settings:TStudioSettings;Scene:TSceneInput;
  Trees:TForestBuildResult;Query:TGroundSurfaceQuery;Hit:TSurfaceHit;
  X,Z,I,K:Integer;
  procedure House(N:Integer;Left,Right:Single);
  var Way:TOSMWay;
  begin
    DS.AddNode(TOSMNode.Create(N,Proj.Unproject(Left,-30)));
    DS.AddNode(TOSMNode.Create(N+1,Proj.Unproject(Right,-30)));
    DS.AddNode(TOSMNode.Create(N+2,Proj.Unproject(Right,30)));
    DS.AddNode(TOSMNode.Create(N+3,Proj.Unproject(Left,30)));
    Way:=TOSMWay.Create(100+N);Way.NodeRefs:=[N,N+1,N+2,N+3,N];
    Way.Tags.Add('building','apartments');DS.AddWay(Way);
  end;
  procedure Drive;
  var W,Building:TOSMWay;RoadIndex:TOsmRoadIndex;Ring:array[0..3]of TVector3;
      J:Integer;
    function AddRoad(Id,A,B:Int64):TOSMWay;
    begin
      Result:=TOSMWay.Create(Id);Result.NodeRefs:=[A,B];
      Result.Tags.Add('highway','service');DS.AddWay(Result)
    end;
  begin
    House(1,-22,-8);House(5,8,22);
    DS.AddNode(TOSMNode.Create(10,Proj.Unproject(-45,0)));
    DS.AddNode(TOSMNode.Create(11,Proj.Unproject(-22,0)));
    DS.AddNode(TOSMNode.Create(12,Proj.Unproject(-8,0)));
    DS.AddNode(TOSMNode.Create(13,Proj.Unproject(5,0)));
    Building:=DS.FindWay(101);
    Building.NodeRefs:=[1,2,12,3,4,11,1];
    Building.Tags.Add('building:levels','5');
    AddRoad(200,10,11);
    W:=AddRoad(201,11,12);W.Tags.Add('tunnel','yes');W.Tags.Add('layer','-1');
    AddRoad(202,12,13);
    for J:=0 to 3 do Ring[J]:=NodePlanePos(DS,DS.FindNode(J+1),Proj);
    RoadIndex:=TOsmRoadIndex.Build(DS,Proj);
    try
      Check(Length(MappedBuildingPassages(Building,RoadIndex,DS,Proj,Ring,nil))=1,
        'two wall nodes and surface service roads at both ends');
      Building.NodeRefs:=[1,2,3,4,11,1];
      Check(Length(MappedBuildingPassages(Building,RoadIndex,DS,Proj,Ring,nil))=0,
        'one touching wall alone cannot create a through-drive');
      Building.NodeRefs:=[1,2,12,3,4,11,1];
      W.Tags.Add('location','underground');
      Check(Length(MappedBuildingPassages(Building,RoadIndex,DS,Proj,Ring,nil))=0,
        'explicit underground road takes priority');
      W.Tags.Clear;
      W.Tags.Add('highway','service');W.Tags.Add('tunnel','yes');W.Tags.Add('layer','-1')
    finally RoadIndex.Free end
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);Id:=Grid.TileAt(TLatLon.Make(55.75,37.6));Box:=Grid.TileBox(Id);
  Proj:=TLocalProjection.Create(Box.Center);Chunk:=TOsm3dChunkData.Create;
  Builder:=nil;Query:=nil;Scene:=Default(TSceneInput);
  try
    HM:=THeightmap.Create(256,256,Box);Chunk.SetHeightmap(HM);
    DS:=TOSMDataset.Create;Chunk.SetDataset(DS);
    Chunk.Origin:=Box.Center;Chunk.Box:=Box;Chunk.SessionOrigin:=Box.Center;
    for Z:=0 to 255 do for X:=0 to 255 do HM[X,Z]:=20;
    { Slits narrower than a terrain cell can leave all four corners
      inside a pair of houses while the area between them is visible. }
    if ThroughDrive then Drive
    else begin House(1,-60,2.1);House(5,2.6,60) end;
    Settings:=TStudioSettings.Defaults;
    Settings.HeightmapZoom:=15;Settings.TerrainGridStepMeters:=2;Settings.TerrainSubdiv:=1;
    Settings.GenerateBuildings:=True;Settings.GenerateTrees:=False;Settings.GenerateFences:=False;
    Settings.GeneratePOI:=False;Settings.GenerateLabels:=False;Settings.GeneratePlates:=False;
    Settings.GenerateLanduse:=False;Settings.GenerateFarTerrain:=False;Settings.GenerateGroundShadows:=False;
    Settings.GenerateWaterways:=False;Settings.UseGroundComposition:=True;
    Builder:=TGeometryBuilder.Create(Chunk,Settings,nil);
    Check(Builder.Build(Scene,Trees),'two-building tile generation');
    Check(Length(Scene.BuildingShadowCasters)>=2,'both houses present');
    Check(Scene.GroundComposite<>nil,'continuous composite present');
    Query:=TGroundSurfaceQuery.Create(Scene.GroundComposite);
    if ThroughDrive then begin
      K:=0;
      for I:=0 to High(Scene.BuildingShadowCasters) do
        if Length(Scene.BuildingShadowCasters[I].PassageWays)>0 then begin
          Check(Length(Scene.BuildingShadowCasters[I].GroundOpenings)=1,'driveway through both walls');
          Inc(K)
        end;
      Check(K=1,'only one facade opened');
      K:=0;
      for I:=0 to High(Scene.RoadSegments) do with Scene.RoadSegments[I] do if WayId=201 then begin
        Check(not IsBridge and (Traffic.Layer=0) and ((Traffic.Flags and TRAFFIC_TUNNEL)=0),
          'through-drive belongs to the surface road network');
        Check(((Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0) and
          (Abs(Traffic.Y0-20)<0.02) and (Abs(Traffic.Y1-20)<0.02),'at-grade traffic profile');
        Inc(K)
      end;
      Check(K>0,'through-drive retained in traffic graph');
      for X:=-40 to 4 do
        Check(Query.Sample(X,0,Hit) and (Abs(Hit.Position.Y-20)<0.02) and
          (Hit.MaterialId in [12,24..27]),'connected paving through building, no approach trench');
      Exit
    end;
    for Z:=-25 to 25 do begin
      Check(Query.Sample(2.35,Z+0.13,Hit),'visible ground in slit between houses');
      Check(Abs(Hit.Position.Y-20)<0.02,'ground in slit matches surrounding terrain');
      { The identical tile also renders with the buildings layer hidden. }
      for X:=-55 to 55 do begin
        Check(Query.Sample(X+0.05,Z+0.13,Hit),'no missing cells with buildings hidden');
        Check(Abs(Hit.Position.Y-20)<0.02,'ground inside a building at terrain level');
      end;
    end;
  finally
    Query.Free;
    Scene.Terrain.Free;Scene.FarTerrain.Free;Scene.WaterRivers.Free;
    Scene.RoadMajor.Free;Scene.RoadSecondary.Free;Scene.RoadMinor.Free;Scene.RoadService.Free;
    Scene.RoadFootway.Free;Scene.RoadCycleway.Free;Scene.RoadRailway.Free;Scene.RoadDirtPath.Free;Scene.RoadSandPath.Free;
    for I:=0 to High(Scene.BuildingWalls) do begin Scene.BuildingWalls[I].Free;Scene.BuildingRoofs[I].Free end;
    for I:=Low(Scene.Fences) to High(Scene.Fences) do Scene.Fences[I].Free;
    Scene.Plates.Free;Scene.RoadFurniture.Free;Scene.Landuse.FreeAll;Scene.POI.Free;Scene.LabelsRoot.Free;
    Scene.GroundComposite.Free;Scene.GroundAtlas.Free;Scene.RoadDistField.Free;
    Builder.Free;Chunk.Free;Proj.Free;Grid.Free;
  end;
end;
procedure TestPassagePaving;
const RoadMaterials:array[0..8] of Integer=(GROUND_MAT_ROAD_MAJOR,GROUND_MAT_ROAD_SECOND,
  GROUND_MAT_ROAD_MINOR,GROUND_MAT_ROAD_SERVICE,GROUND_MAT_ROAD_FOOTWAY,
  GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_RAILWAY,GROUND_MAT_ROAD_DIRT,GROUND_MAT_ROAD_SAND);
var Casters:TBuildingShadowCasters;Bag,One,RoadBag,GrassBag:TLatRingBag;
  I,J:Integer;P:TBuildingGroundOpening;Points:TScatterPointArray;
  Box:TLatLonBox;HM:THeightmap;Proj:TLocalProjection;Grid:TTerrainGrid;
  Layers:TIntCaptureLayerArray;Meshes:TCarvedMatMeshArray;Stats:TCarveGroundStats;
  procedure RectBag(out B:TLatRingBag;X0,Z0,X1,Z1:Single);
  var N:Integer;R:TBuildingGroundOpening;
  begin
    B:=Default(TLatRingBag);R:=Rect(X0,Z0,X1,Z1);SetLength(Points,4);
    for N:=0 to 3 do begin Points[N].X:=R[N].X;Points[N].Z:=R[N].Z end;
    BagAddRingWorld(B,Points,True);
  end;
  procedure ExpectMaterial(X,Z:Single;Wanted:Integer;const Msg:string);
  var N,Found:Integer;
  begin
    Found:=0;
    for N:=0 to High(Meshes) do if MeshContains(Meshes[N].Mesh,X,Z) then begin
      Inc(Found);Check(Meshes[N].MatId=Wanted,Msg+' material');
    end;
    Check(Found=1,Msg+' exactly one ground surface');
  end;
begin
  SetLength(Casters,3);
  BuildBuildingPassagePaving(Casters,Bag);Check(Bag.N=0,'ordinary buildings add no paving rings');
  SetLength(Casters[0].GroundOpenings,1);Casters[0].GroundOpenings[0]:=Rect(4,-0.8,6,10.8);
  BuildBuildingPassagePaving(Casters,One);Check(One.N=1,'ground opening becomes a paving ring');
  Check((Abs(LatToWorld(One.Rings[0][0].X)-(4-BUILDING_PASSAGE_PAVING_MARGIN_M))<0.016)
    and (Abs(LatToWorld(One.Rings[0][0].Z)-(-0.8-BUILDING_PASSAGE_PAVING_MARGIN_M))<0.016),
    'paving-only margin extends below jamb within one carve lattice step');
  Check(Casters[0].GroundOpenings[0][0].X=4,'paving margin does not change geometry or obstacle opening');
  Casters[1]:=Casters[0]; { exactly as decoration extra casters share their owner's cuts }
  Casters[2]:=Casters[0];SetLength(Casters[2].GroundOpenings,1);P:=Rect(4,-0.8,6,10.8);
  for I:=0 to 3 do P[I]:=Casters[0].GroundOpenings[0][(6-I) mod 4];
  for I:=0 to 3 do P[I].Y:=100;
  Casters[2].GroundOpenings[0]:=P;
  BuildBuildingPassagePaving(Casters,Bag);Check(Bag.N=1,'copied reversed rotated rings deduplicated');
  for I:=0 to High(One.Rings[0]) do
    Check(LatSame(One.Rings[0][I],Bag.Rings[0][I]),'canonical original ring kept without source height');
  SetLength(Casters[2].GroundOpenings,2);Casters[2].GroundOpenings[1]:=Rect(8,1,10,3);
  BuildBuildingPassagePaving(Casters,Bag);Check(Bag.N=2,'independent niche paving retained');
  Check(GrassMatDensity(GROUND_MAT_PAVEMENT)=0,'actual grass renderer excludes passage paving');
  Check(GrassMatDensity(GROUND_MAT_MANIC_GRASS)>0,'control lawn has grass');
  Check(GROUND_MATERIALS[GROUND_MAT_MANIC_GRASS].ZIndex<BUILDING_PASSAGE_PAVING_ZINDEX,
    'passage paving replaces lawn');
  for I:=0 to GROUND_MAT_COUNT-1 do if GrassMatDensity(I)>0 then
    Check(GROUND_MATERIALS[I].ZIndex<=BUILDING_PASSAGE_PAVING_ZINDEX,
      'later passage layer covers every existing grass-bearing material');
  for I:=0 to High(RoadMaterials) do
    Check(GROUND_MATERIALS[RoadMaterials[I]].ZIndex>BUILDING_PASSAGE_PAVING_ZINDEX,
      'every mapped road retains priority');
  { Exercise the actual integer ground carve. Paving is an ordinary material
    replacement in the shared surface, not a second plane above grass. }
  RectBag(RoadBag,4.7,-2,5.3,12);RectBag(GrassBag,-20,-20,20,20);
  SetLength(Layers,3);
  LayerFromBag(Layers[0],RoadBag,GROUND_MAT_ROAD_FOOTWAY,GROUND_MATERIALS[GROUND_MAT_ROAD_FOOTWAY].ZIndex,iumPlanar,0.25);
  LayerFromBag(Layers[1],Bag,GROUND_MAT_PAVEMENT,BUILDING_PASSAGE_PAVING_ZINDEX,iumPlanar,0.1);
  { The production stable sort puts the later passage before forest floor
    at equal priority. Exercise that boundary, while railway stays above. }
  Check(GROUND_MATERIALS[GROUND_MAT_FOREST_FLOOR].ZIndex=BUILDING_PASSAGE_PAVING_ZINDEX,
    'forest-floor tie regression really exercises equal priority');
  LayerFromBag(Layers[2],GrassBag,GROUND_MAT_FOREST_FLOOR,GROUND_MATERIALS[GROUND_MAT_FOREST_FLOOR].ZIndex,iumPlanar,0.1);
  Box.MinLat:=54.9995;Box.MaxLat:=55.0005;Box.MinLon:=36.999;Box.MaxLon:=37.001;
  Proj:=TLocalProjection.Create(TLatLon.Make(55,37),55);HM:=THeightmap.Create(256,256,Box);Meshes:=nil;
  try
    Grid:=TerrainGridOf(HM,Proj,1,17);
    CarveGroundInt(Grid,Proj,Layers,GROUND_MAT_TERRAIN,0.1,256,Meshes,Stats,1);
    Check(Stats.Fail='','paving ground carve succeeds');Check(Length(Meshes)>0,'paving ground carve emitted geometry');
    ExpectMaterial(5,5,GROUND_MAT_ROAD_FOOTWAY,'mapped footway preserved');
    ExpectMaterial(4.3,5,GROUND_MAT_PAVEMENT,'unmapped tunnel ground paved');
    ExpectMaterial(3.99,5,GROUND_MAT_PAVEMENT,'left quantized jamb margin excludes grass');
    ExpectMaterial(6.01,5,GROUND_MAT_PAVEMENT,'right quantized jamb margin excludes grass');
    ExpectMaterial(3.94,5,GROUND_MAT_FOREST_FLOOR,'paving margin remains bounded beneath jamb');
    ExpectMaterial(9,2,GROUND_MAT_PAVEMENT,'unmapped niche ground paved');
    ExpectMaterial(2,5,GROUND_MAT_FOREST_FLOOR,'outside forest floor retained');
    for I:=0 to High(Meshes) do if Meshes[I].MatId=GROUND_MAT_PAVEMENT then
      for J:=0 to Meshes[I].Mesh.VertexCount-1 do
        Check(Meshes[I].Mesh.Vertices[J].Position.Y=0,'paving has no floor lift before common terrain drape');
  finally for I:=0 to High(Meshes) do Meshes[I].Mesh.Free;HM.Free;Proj.Free end;
end;
begin
  try TestCuts;TestIntegration;TestCacheRoundtrip;TestObstacleCoverage;TestThroughWindows;TestContinuousTerrain;TestContinuousTerrain(True);TestPassagePaving;Writeln('{"status":"PASS","checks":',Checks,'}')
  except on E:Exception do begin Writeln(E.ClassName,': ',E.Message);Halt(1) end end;
end.

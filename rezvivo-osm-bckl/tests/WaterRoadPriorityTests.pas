program WaterRoadPriorityTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeoTileGrid,
  Osm3dHeightmap, Osm3dOsmData, Osm3dWaterLevel, Osm3dGeomTerrain,
  Osm3dGeomSurface, Osm3dGeomBridges, Osm3dGeomMesh, Osm3dFitHeightLayer,
  Osm3dChunk, Osm3dGeomBuilder, Osm3dStudioSettings, Osm3dSceneAssembler,
  Osm3dGeomVegetation, Osm3dGroundComposite, Osm3dGeomFences, Osm3dQuayEdges;

procedure Check(Ok:Boolean;const Msg:string);
begin if not Ok then raise Exception.Create(Msg) end;
procedure Near(A,B:Double;const Msg:string);
begin Check(Abs(A-B)<0.03,Format('%s: %.4f expected %.4f',[Msg,A,B])) end;

procedure RiverDeck(const Kind:string;Custom:Boolean);
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    Id:TGeoTileId;Box:TLatLonBox;Way:TOSMWay;L:TWaterLevelField;I,J:Integer;
    H,Last:Single;
  procedure AddNode(N:Int64;X,Z:Single);
  begin DS.AddNode(TOSMNode.Create(N,Proj.Unproject(X,Z))) end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);Id:=Grid.TileAt(TLatLon.Make(55.75,37.6));
  Box:=Grid.TileBox(Id);Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;L:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=20;
    AddNode(1,-27,0);AddNode(2,27,0);AddNode(3,0,-180);AddNode(4,0,180);
    AddNode(5,35,-180);AddNode(6,35,180);
    Way:=TOSMWay.Create(10);Way.NodeRefs:=[1,2];Way.Tags.Add('highway','secondary');
    Way.Tags.Add('bridge','yes');
    if Custom then Way.Tags.Add('rezvivo:bridge_details','{}');
    DS.AddWay(Way);
    Way:=TOSMWay.Create(11);Way.NodeRefs:=[3,4];Way.Tags.Add('waterway',Kind);
    Way.Tags.Add('width','16');DS.AddWay(Way);
    Way:=TOSMWay.Create(12);Way.NodeRefs:=[5,6];Way.Tags.Add('waterway','canal');
    Way.Tags.Add('width','6');DS.AddWay(Way);
    Way:=TOSMWay.Create(13);Way.Tags.Add('man_made','bridge');Way.Tags.Add('surface','paved');DS.AddWay(Way);
    Check(TLanduseBuilder.ClassifyTags(Way.Tags)=lkNone,'structure outline paved over channel');
    L:=TWaterLevelField.Create(HM,DS,Proj,15,nil,True);
    H:=L.Apply(0,0,20);
    if Custom or (Kind='stream') then Near(H,20,'unaltered stream or custom bridge')
    else Near(H,17.6,'river center clearance');
    Near(L.Apply(35,0,20),20,'unconnected canal lowered');
    Last:=H;
    for I:=1 to 155 do begin
      H:=L.Apply(0,I,20);
      Check((H>=Last-0.01) and (H<Last+0.07),'river profile discontinuity');Last:=H
    end;
    Near(H,20,'river recovery')
  finally L.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end
end;

procedure TestCrossing(const WaterKind,RoadTag,WaterTag:string;NodeFord,Protect:Boolean);
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
  Id:TGeoTileId;Box:TLatLonBox;Road,Water:TOSMWay;Levels:TWaterLevelField;
  Mask:TBridgeSpanMask;Sampler:TTerrainSampler;Terrain,WaterMesh:TMesh;
  Fit:TFitHeightLayer;Pts:TFitLayerPointArray;
  X,Z,I,Checked:Integer;P:TVector3;Expected,Last,Value:Single;
  Protected,Underground:Boolean;
  procedure AddNode(N:Int64;NX,NZ:Single);
  begin DS.AddNode(TOSMNode.Create(N,Proj.Unproject(NX,NZ))) end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Id:=Grid.TileAt(TLatLon.Make(55.75,37.6));Box:=Grid.TileBox(Id);
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;
  Levels:=nil;Sampler:=nil;Terrain:=nil;Fit:=nil;WaterMesh:=nil;
  try
    for Z:=0 to 255 do for X:=0 to 255 do HM[X,Z]:=20;
    AddNode(1,-120,0);AddNode(2,0,0);AddNode(3,120,0);
    AddNode(4,0,-120);AddNode(5,0,120);
    Road:=TOSMWay.Create(10);Road.NodeRefs:=[1,2,3];
    Road.Tags.Add('highway','trunk');Road.Tags.Add('width','12');
    if RoadTag<>'' then Road.Tags.Add(RoadTag,'yes');
    if NodeFord then DS.FindNode(2).Tags.Add('ford','yes');
    DS.AddWay(Road);
    Water:=TOSMWay.Create(11);Water.NodeRefs:=[4,2,5];
    Water.Tags.Add('waterway',WaterKind);Water.Tags.Add('width','3');
    if WaterTag<>'' then Water.Tags.Add('tunnel',WaterTag);
    DS.AddWay(Water);
    Levels:=TWaterLevelField.Create(HM,DS,Proj,15,nil,Protect);
    Mask:=TBridgeBuilder.CollectSpanMask(DS,Proj);
    Underground:=(WaterTag='culvert');
    Protected:=Protect and (RoadTag='') and not NodeFord and (WaterKind<>'river');
    if Protected or Underground then Expected:=100 else Expected:=20;
    Near(Levels.Apply(0,0,100),Expected,'crossing water priority');
    if Underground then begin
      Check(Length(Mask)=0,'culvert must not erase FIT road height');
      WaterMesh:=TWaterBuilder.BuildAll(DS,HM,Proj,nil,nil);
      Check(WaterMesh.TriangleCount=0,'buried culvert must not appear on surface');
    end else begin
      Near(Levels.Apply(0,30,100),20,'stream preserved outside road');
      if RoadTag<>'tunnel' then
        Check(BridgeMaskContains(Mask,0,0,Levels)<>Protected,'FIT mask road priority');
    end;
    if Protected and not Underground then begin
      Near(Levels.Apply(0,5.99,100),100,'explicit road width, entire pavement');
      Last:=100;
      for I:=0 to 120 do begin
        Value:=Levels.Apply(0,I*0.1,100);
        Check(Value<=Last+0.001,'bank blend must be monotone');
        Check(Abs(Value-Last)<3.1,'bank blend continuity');Last:=Value;
      end;
      Near(Last,20,'stream resumes beyond shoulder');
      Fit:=TFitHeightLayer.Create;SetLength(Pts,49);
      for I:=0 to High(Pts) do begin Pts[I].X:=-120+I*5;Pts[I].Z:=0;Pts[I].AltCal:=100;Pts[I].Deck:=False end;
      Fit.SetData(Pts,Proj.Origin,'water-road-regression');
      Sampler:=TTerrainSampler.Create(HM,Proj,2,15,1,Fit,Mask,Levels);
      Near(Sampler.SampleAtXZ(Proj,0,0),100,'FIT + sampler crossing');
      Near(Sampler.SampleAtXZCubic(Proj,0,0),100,'FIT + normal sampler crossing');
      Terrain:=TTerrainBuilder.Build(HM,Proj,2,15,1,Fit,Mask,nil,Levels);
      Checked:=0;
      for I:=0 to Terrain.VertexCount-1 do begin
        P:=Terrain.Vertices[I].Position;
        if (Abs(P.X)<3) and (Abs(P.Z)<5.9) then begin
          Near(P.Y,100,'FIT + generated terrain crossing');Inc(Checked);
        end;
      end;
      Check(Checked>0,'terrain crossing vertices tested');
      Writeln('  terrain crossing vertices=',Checked);
    end;
    Writeln('PASS ',WaterKind,' road=',RoadTag,' water=',WaterTag,
      ' node_ford=',NodeFord,' roads=',Protect);
  finally WaterMesh.Free;Terrain.Free;Sampler.Free;Fit.Free;Levels.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end;
end;

procedure TestQuay(Levels:TWaterLevelField;RiseB:Single;Reverse,Paved:Boolean);
var C:TGroundCompositeMesh;A,B,W0,W1,E,L,R,T,Added,I:Integer;
    Mat:TGroundMaterialId;VA,VB,VC,Normal:TVector3;
  function At(X,Y,Z:Single;M:TGroundMaterialId):Integer;
  begin
    Result:=C.AddCompVert(C.Pool.Add(Vector3(X,Y,Z),Vector3(0,1,0)),
      Vector2(X/10,Z/10),Int64(981),M)
  end;
begin
  C:=TGroundCompositeMesh.Create;
  try
    if Paved then Mat:=GROUND_MAT_ROAD_FOOTWAY else Mat:=GROUND_MAT_GRASS;
    A:=At(-3,24,30,Mat);B:=At(3,20+RiseB,30,Mat);
    E:=At(0,24,33,Mat);
    C.AppendTriangle(B,A,E,17);
    W0:=At(-3,24,30,GROUND_MAT_WATER);W1:=At(3,20+RiseB,30,GROUND_MAT_WATER);
    L:=At(-3,20,19,GROUND_MAT_WATER);R:=At(3,20,19,GROUND_MAT_WATER);
    if Reverse then C.AppendTriangle(W1,W0,L,29) else C.AppendTriangle(W0,W1,L,29);
    C.AppendTriangle(L,W1,R,29);
    Added:=BuildQuayEdges(C,Levels);
    Near(C.PositionOf(A).Y,24,'original dry lip');
    Near(C.PositionOf(B).Y,20+RiseB,'dry lip at opposite end');
    if not Paved then begin
      Check(Added=0,'natural bank has no retaining wall');
      Near(C.PositionOf(W0).Y,24,'natural bank preserved');Exit
    end;
    Near(C.PositionOf(W0).Y,20,'water below the quay');
    Near(C.PositionOf(W1).Y,20,'level water for the whole width');
    Check(Added=1+Ord(RiseB>0),'wall along shared boundary only');
    Check(C.OsmIdOf(W0)=981,'water source survives a hard normal split');
    for T:=3 to C.TriangleCount-1 do begin
      Check(C.TriTileKeyOf(T)=29,'retaining face follows the water tile');
      I:=C.Indices[3*T];VA:=C.PositionOf(I);VB:=C.PositionOf(C.Indices[3*T+1]);
      VC:=C.PositionOf(C.Indices[3*T+2]);Normal:=C.NormalOf(I);
      Near(C.UVOf(I).Y*10,VA.Y-20,'wet line uses water datum');
      Near(C.UVOf(C.Indices[3*T+1]).Y*10,VB.Y-20,'wet line is continuous');
      Check((Normal.Z< -0.999) and ((VB.X-VA.X)*(VC.Y-VA.Y)-(VB.Y-VA.Y)*(VC.X-VA.X)<0),
        'both winding and hard normals point to the water')
    end;
    Check(BuildQuayEdges(C,Levels)=0,'no duplicate quay geometry')
  finally C.Free end
end;

procedure TestLake;
var Grid:TGeoTileGrid;Id:TGeoTileId;Box:TLatLonBox;HM:THeightmap;
  DS:TOSMDataset;Proj:TLocalProjection;Way:TOSMWay;Levels:TWaterLevelField;
  I,J:Integer;Sampler:TTerrainSampler;
  procedure CheckWall(const Kind,Height:string;X0,Z0,X1,Z1,Expected:Single);
  var Wall:TOSMWay;Mesh:TMesh;Params:TFenceParams;OK:Boolean;Gates,Idx:Integer;
      LowY,HighY:Single;
  begin
    Wall:=TOSMWay.Create(14);Mesh:=TMesh.Create;
    try
      Wall.NodeRefs:=[7,8];Wall.Tags.Add('barrier',Kind);
      if Height<>'' then Wall.Tags.Add('height',Height);
      DS.FindNode(7).Position:=Proj.Unproject(X0,Z0);
      DS.FindNode(8).Position:=Proj.Unproject(X1,Z1);
      Params:=TFenceBuilder.ParseFenceParams(Wall.Tags,Wall.Id,OK);
      Check(OK,'stone wall accepted');
      Check(TFenceBuilder.AppendWayFence(Wall,DS,HM,Proj,Params,Sampler,
            Mesh,nil,nil,Gates)>0,'shoreline wall geometry');
      LowY:=1e6;HighY:=-1e6;
      for Idx:=0 to Mesh.VertexCount-1 do begin
        LowY:=Min(LowY,Mesh.VertexAt[Idx].Position.Y);
        HighY:=Max(HighY,Mesh.VertexAt[Idx].Position.Y);
      end;
      Near(LowY,20,'wall base');
      Near(HighY-LowY,Expected,'exposed height of '+Kind);
    finally Mesh.Free;Wall.Free end;
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);Id:=Grid.TileAt(TLatLon.Make(55.75,37.6));Box:=Grid.TileBox(Id);
  Proj:=TLocalProjection.Create(Box.Center);HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;
  Levels:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=20;
    DS.AddNode(TOSMNode.Create(1,Proj.Unproject(-100,0)));DS.AddNode(TOSMNode.Create(2,Proj.Unproject(100,0)));
    Way:=TOSMWay.Create(10);Way.NodeRefs:=[1,2];Way.Tags.Add('highway','trunk');DS.AddWay(Way);
    DS.AddNode(TOSMNode.Create(3,Proj.Unproject(-30,-30)));DS.AddNode(TOSMNode.Create(4,Proj.Unproject(30,-30)));
    DS.AddNode(TOSMNode.Create(5,Proj.Unproject(30,30)));DS.AddNode(TOSMNode.Create(6,Proj.Unproject(-30,30)));
    Way:=TOSMWay.Create(11);Way.NodeRefs:=[3,4,5,6,3];Way.Tags.Add('natural','water');Way.Tags.Add('water','lake');DS.AddWay(Way);
    Levels:=TWaterLevelField.Create(HM,DS,Proj,15);
    Near(Levels.Apply(0,0,100),20,'lake keeps its level');
    TestQuay(Levels,4,False,True);
    TestQuay(Levels,2,True,True);
    TestQuay(Levels,0,False,True);
    TestQuay(Levels,4,True,False);
    Writeln('PASS lake level and shared quay edges');
    DS.AddNode(TOSMNode.Create(7,Proj.Unproject(0,0)));
    DS.AddNode(TOSMNode.Create(8,Proj.Unproject(0,0)));
    Sampler:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,Levels);
    try
      CheckWall('retaining_wall','',-24,30,24,30,1);
      CheckWall('retaining_wall','',24,30,-24,30,1);
      CheckWall('retaining_wall','2.3',-24,30,24,30,2.3);
      CheckWall('retaining_wall','',-24,50,24,50,1.5);
      CheckWall('retaining_wall','',0,8,0,52,1.5);
      CheckWall('wall','',-24,30,24,30,2.0);
    finally Sampler.Free end;
    Writeln('PASS bank parapet, orientation, measured and inland wall heights');
    FreeAndNil(Levels);
    DS.FindNode(7).Position:=Proj.Unproject(-12,30);
    DS.FindNode(8).Position:=Proj.Unproject(12,30);
    DS.AddNode(TOSMNode.Create(9,Proj.Unproject(0,30.18)));
    DS.AddNode(TOSMNode.Create(10,Proj.Unproject(0,-30)));
    DS.FindWay(11).NodeRefs:=[3,10,4,5,8,9,7,6,3];
    Way:=TOSMWay.Create(12);Way.NodeRefs:=[7,6];Way.Tags.Add('barrier','retaining_wall');DS.AddWay(Way);
    Way:=TOSMWay.Create(13);Way.NodeRefs:=[8,5];Way.Tags.Add('man_made','quay');DS.AddWay(Way);
    Levels:=TWaterLevelField.Create(HM,DS,Proj,15);
    Near(Levels.Apply(-18,30.06,23),23,'dry behind retaining wall');
    Near(Levels.Apply(18,30.06,23),23,'reversed quay');
    Near(Levels.Apply(-18,29,23),20,'wet side of wall');
    Near(Levels.Apply(-18,30.06,18),20,'low bank does not pull water below its level');
    Near(Levels.Apply(0,30.22,23),20,'unbridged gap left open');
    FreeAndNil(Levels);
    Way:=TOSMWay.Create(14);Way.NodeRefs:=[9,10];Way.Tags.Add('bridge','yes');
    Way.Tags.Add('highway','secondary');DS.AddWay(Way);
    Levels:=TWaterLevelField.Create(HM,DS,Proj,15);
    Near(Levels.Apply(0,30.22,23),23,'gap under a road deck follows water edge');
    Near(Levels.Apply(0,29,23),20,'wet side still flat under deck');
    Near(Levels.Apply(0,-30.05,23),20,'opposite natural shore unchanged');
    Writeln('PASS retained bank at interrupted walls and open shores');
  finally Levels.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end;
end;

procedure TestComposite(UseFit:Boolean);
var Grid:TGeoTileGrid;Id:TGeoTileId;Box:TLatLonBox;HM:THeightmap;
  DS:TOSMDataset;Proj:TLocalProjection;Way:TOSMWay;Chunk:TOsm3dChunkData;
  Builder:TGeometryBuilder;Settings:TStudioSettings;Scene:TSceneInput;
  Trees:TForestBuildResult;Fit:TFitHeightLayer;Pts:TFitLayerPointArray;
  X,Z,I,Checked,WaterChecked:Integer;P:TVector3;Expected:Single;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);Id:=Grid.TileAt(TLatLon.Make(55.75,37.6));Box:=Grid.TileBox(Id);
  Proj:=TLocalProjection.Create(Box.Center);Chunk:=TOsm3dChunkData.Create;
  Builder:=nil;Fit:=nil;Scene:=Default(TSceneInput);
  try
    HM:=THeightmap.Create(256,256,Box);Chunk.SetHeightmap(HM);
    DS:=TOSMDataset.Create;Chunk.SetDataset(DS);
    Chunk.Origin:=Box.Center;Chunk.Box:=Box;Chunk.SessionOrigin:=Box.Center;
    for Z:=0 to 255 do for X:=0 to 255 do HM[X,Z]:=20;
    DS.AddNode(TOSMNode.Create(1,Proj.Unproject(-120,0)));DS.AddNode(TOSMNode.Create(2,Proj.Unproject(120,0)));
    DS.AddNode(TOSMNode.Create(3,Proj.Unproject(0,-120)));DS.AddNode(TOSMNode.Create(4,Proj.Unproject(0,120)));
    Way:=TOSMWay.Create(10);Way.NodeRefs:=[1,2];Way.Tags.Add('highway','trunk');Way.Tags.Add('width','12');DS.AddWay(Way);
    Way:=TOSMWay.Create(11);Way.NodeRefs:=[3,4];Way.Tags.Add('waterway','stream');Way.Tags.Add('width','3');DS.AddWay(Way);
    Settings:=TStudioSettings.Defaults;
    Settings.HeightmapZoom:=15;Settings.TerrainGridStepMeters:=2;Settings.TerrainSubdiv:=1;
    Settings.GenerateBuildings:=False;Settings.GenerateTrees:=False;Settings.GenerateFences:=False;
    Settings.GeneratePOI:=False;Settings.GenerateLabels:=False;Settings.GeneratePlates:=False;
    Settings.GenerateLanduse:=False;Settings.GenerateFarTerrain:=False;Settings.GenerateGroundShadows:=False;
    Settings.GenerateRoads:=True;Settings.GenerateWaterways:=True;Settings.UseGroundComposition:=True;
    Expected:=20;
    if UseFit then begin
      Fit:=TFitHeightLayer.Create;SetLength(Pts,49);
      for I:=0 to High(Pts) do begin Pts[I].X:=-120+I*5;Pts[I].Z:=0;Pts[I].AltCal:=100;Pts[I].Deck:=False end;
      Fit.SetData(Pts,Proj.Origin,'water-road-composite');Expected:=100;
    end;
    Builder:=TGeometryBuilder.Create(Chunk,Settings,nil);Builder.FitLayer:=Fit;
    Check(Builder.Build(Scene,Trees),'full geometry build');
    Check(Scene.GroundComposite<>nil,'ground composite exists');
    Checked:=0;WaterChecked:=0;
    for I:=0 to Scene.GroundComposite.VertexCount-1 do begin
      P:=Scene.GroundComposite.PositionOf(I);
      if (Abs(P.X)<10) and (Abs(P.Z)<5.9) then begin
        Check(Scene.GroundComposite.MatIdOf(I)<>GROUND_MAT_WATER,'water must not paint over road');
        if Scene.GroundComposite.MatIdOf(I)=GROUND_MAT_ROAD_MAJOR then begin
          Check(Abs(P.Y-Expected)<0.2,Format('finished road height %.4f expected %.4f',[P.Y,Expected]));Inc(Checked);
        end;
      end;
      if (Scene.GroundComposite.MatIdOf(I)=GROUND_MAT_WATER) and
         (Abs(P.Z)>30) and (Abs(P.Z)<100) then begin Near(P.Y,20,'water beyond road');Inc(WaterChecked) end;
    end;
    Check(Checked>0,'finished road crossing checked');Check(WaterChecked>0,'water outside crossing checked');
    Writeln('PASS full composite FIT=',UseFit,' road vertices=',Checked,' water vertices=',WaterChecked);
  finally
    Scene.Terrain.Free;Scene.FarTerrain.Free;Scene.WaterRivers.Free;
    Scene.RoadMajor.Free;Scene.RoadSecondary.Free;Scene.RoadMinor.Free;Scene.RoadService.Free;
    Scene.RoadFootway.Free;Scene.RoadCycleway.Free;Scene.RoadRailway.Free;Scene.RoadDirtPath.Free;Scene.RoadSandPath.Free;
    for I:=0 to High(Scene.BuildingWalls) do begin Scene.BuildingWalls[I].Free;Scene.BuildingRoofs[I].Free end;
    for I:=Low(Scene.Fences) to High(Scene.Fences) do Scene.Fences[I].Free;
    Scene.Plates.Free;Scene.RoadFurniture.Free;Scene.Landuse.FreeAll;Scene.POI.Free;Scene.LabelsRoot.Free;
    Scene.GroundComposite.Free;Scene.GroundAtlas.Free;Scene.RoadDistField.Free;
    Builder.Free;Fit.Free;Chunk.Free;Proj.Free;Grid.Free;
  end;
end;

begin
  RiverDeck('river',False);RiverDeck('canal',False);RiverDeck('stream',False);RiverDeck('river',True);
  TestCrossing('stream','','',False,True);
  TestCrossing('ditch','','',False,True);
  TestCrossing('drain','','no',False,True);
  TestCrossing('stream','bridge','',False,True);
  TestCrossing('stream','tunnel','',False,True);
  TestCrossing('stream','ford','',False,True);
  TestCrossing('stream','','',True,True);
  TestCrossing('stream','','culvert',False,True);
  TestCrossing('stream','','',False,False);
  TestCrossing('river','','',False,True);
  TestLake;
  TestComposite(False);
  TestComposite(True);
end.

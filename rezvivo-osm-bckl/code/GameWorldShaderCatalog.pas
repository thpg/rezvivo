unit GameWorldShaderCatalog;
{$mode objfpc}{$H+}

interface

uses Classes, CastleScene, CastleViewport, X3DNodes, Osm3dSceneAssembler, Osm3dTileX3D,
  GameRiderShaderWarmup;

type
  { A small catalogue of material schemas, assembled by the production tile
    builder. Never mounted in the visible world, never updated or simulated.
    One representative per material family replaces warming every future tile. }
  TWorldShaderCatalog=class
  private
    FCache:TCachedAssemblyResources;
    FAssembly:TAssembledScenes;
    FModel:TTileModel;
    FScenes:array of TCastleScene;
    FWarmup:TRiderShaderWarmup;
    FIndex:Integer;
    FBuilt,FWithAtlas:Boolean;
    FCacheDir:string;
    procedure ConfigureReceiver(Node:TX3DNode);
    procedure Build;
    procedure ContextClose(Sender:TObject);
  public
    constructor Create(const AtlasCacheDir:string);
    destructor Destroy;override;
    function Step(Viewport:TCastleViewport):Boolean;
    function SampleCount:Integer;
    property PreparedCount:Integer read FIndex;
    function Ready:Boolean;
  end;

implementation

uses SysUtils, CastleVectors, CastleApplicationProperties, Osm3dRiderShadow,
  Osm3dGeomMesh, Osm3dGeoMath, Osm3dGeoTileGrid, Osm3dStudioSettings,
  Osm3dSceneMaterials, Osm3dGroundComposite, Osm3dGeomBuildings, Osm3dGeomPOI,
  Osm3dGlslLib, Osm3dRoadSurface, Osm3dTilePreview, Osm3dGeomRoads,
  Osm3dEffectUtils, Osm3dVehicleData, Osm3dWorldVisibility, CastleImages,
  GameGlobeMap, GameGlobeMath, GameGlobePatch, GameWorkoutGates, BikePedalCatamaran;

procedure AddRideMapSamples(const Root:TX3DRootNode);
var Tile:TGlobeTile; View:TGlobeProjection; Image:TRGBImage; I:Integer;
begin
  { On a phone the ride panel can stay closed until after the library is
    sealed. The globe under the vector overlay uses its own CGE programs.
    Exercise the real vertex-colour mesh with and without a map texture,
    independent of network access, tile cache contents and panel layout. }
  View.Setup(TLatLon.Make(0,0),1,256,256);
  for I:=0 to 1 do begin
    Tile:=TGlobeTile.Create;
    try
      Tile.Tile:=TTileXY.Make(3+I,3,3);
      Tile.Patch:=TGlobePatch.CreatePatch(Tile.Tile);
      Tile.Patch.Position(View);
      if I=1 then begin
        Image:=TRGBImage.Create(2,2);
        Image.Clear(Vector4Byte(255,255,255,255));
        Tile.SetImage(Image);
        Tile.Patch.UseTexture(Tile.Texture,Tile.Tile);
      end;
      Tile.Patch.Exists:=True;
      Root.AddChildren(Tile.Patch.Node);
      { The catalogue root now owns the nodes. Release only the temporary
        tile's pins, before the root is loaded into its own scene. }
    finally Tile.Free end;
  end;
end;

function Quad(const Name:string;X,Z,Y:Single;Vertical:Boolean):TMesh;
var N:TVector3;A,B,C,D:Integer;
begin
  Result:=TMesh.Create(Name);
  if Vertical then begin
    N:=Vector3(0,0,1);
    A:=Result.AddVertex(Vector3(X,Y,Z),N,Vector2(0,0));
    B:=Result.AddVertex(Vector3(X+4,Y,Z),N,Vector2(1,0));
    C:=Result.AddVertex(Vector3(X+4,Y+3,Z),N,Vector2(1,1));
    D:=Result.AddVertex(Vector3(X,Y+3,Z),N,Vector2(0,1));
  end else begin
    N:=Vector3(0,1,0);
    A:=Result.AddVertex(Vector3(X,Y,Z),N,Vector2(0,0));
    B:=Result.AddVertex(Vector3(X,Y,Z+4),N,Vector2(0,1));
    C:=Result.AddVertex(Vector3(X+4,Y,Z+4),N,Vector2(1,1));
    D:=Result.AddVertex(Vector3(X+4,Y,Z),N,Vector2(1,0));
  end;
  Result.AddQuad(A,B,C,D);
end;

constructor TWorldShaderCatalog.Create(const AtlasCacheDir:string);
begin
  inherited Create;FCacheDir:=AtlasCacheDir;
  FWarmup:=TRiderShaderWarmup.Create;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;

destructor TWorldShaderCatalog.Destroy;
var S:TCastleScene;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  FWarmup.Free;
  for S in FScenes do S.Free;
  FAssembly.Free;FModel.Free;FCache.Free;
  inherited;
end;

procedure TWorldShaderCatalog.ContextClose(Sender:TObject);
begin FIndex:=0 end;

procedure TWorldShaderCatalog.ConfigureReceiver(Node:TX3DNode);
begin
  TRiderShadowGroundEffect(Node).SetCatalogVariant(FWithAtlas);
end;

procedure TWorldShaderCatalog.Build;
var Grid:TGeoTileGrid;Origin:TLatLon;Models:TTileModelArray;
  Trees:TTileTreeRecArray;K:TSceneMaterialKind;Poi:TPOIKindExt;
  Mesh,Part:TMesh;Ids:TTileMatIdArray;Scales:TTileWaterScaleArray;
  I,J,At:Integer;P:TWallParams;R:TTileRoadSeg;
  Preview:TTilePreviewData;Root:TX3DRootNode;Shape:TShapeNode;App:TAppearanceNode;
  Face:TIndexedFaceSetNode;Coord:TCoordinateNode;Mat:TMaterialNode;Norm:TNormalNode;
begin
  FModel:=TTileModel.Create;
  Origin:=Default(TLatLon);
  Grid:=TGeoTileGrid.Create(13,GEO_TILE_EDGE_PX,0);
  try
    FModel.TileId:=Grid.TileAt(Origin);
    FModel.Origin:=Grid.TileCenter(FModel.TileId);
    FModel.Box:=Grid.TileBox(FModel.TileId);
  finally Grid.Free end;
  Origin:=FModel.Origin;
  { Every material ID uses the same ground program; include the optional
    water-scale and road coordinate streams used by real cached tiles. }
  Mesh:=TMesh.Create('shader_catalog_ground');
  for I:=0 to GROUND_MAT_COUNT-1 do begin
    At:=Mesh.VertexCount;
    Part:=Quad('ground_material',I mod 8*5,I div 8*5,0,False);
    try Mesh.AppendMesh(Part) finally Part.Free end;
    SetLength(Ids,Mesh.VertexCount);SetLength(Scales,Mesh.VertexCount);
    for J:=At to Mesh.VertexCount-1 do begin Ids[J]:=I;Scales[J]:=0.08 end;
  end;
  FModel.AddCompositeMesh(Mesh.Name,smkSurface,Mesh,Ids);
  FModel.SetWaterScale(0,Scales);
  { Dry tiles omit both the water coordinate stream and its origin effect.
    Include that production schema as well, rather than specializing per tile. }
  Mesh:=Quad('shader_catalog_dry_ground',0,45,0,False);
  SetLength(Ids,Mesh.VertexCount);
  for I:=0 to High(Ids)do Ids[I]:=0;
  FModel.AddCompositeMesh(Mesh.Name,smkSurface,Mesh,Ids);
  for K:=Low(TSceneMaterialKind) to High(TSceneMaterialKind)do begin
    I:=Ord(K);
    if (K>=smkBuildingWall0)and(K<=smkBuildingWall9)then begin
      Mesh:=TMesh.Create('catalog_wall_'+IntToStr(I));
      { Real facade details are deliberately suppressed for anonymous meshes. }
      Mesh.CurrentOsmId:=-910000-I;
      P:=Default(TWallParams);P.Levels:=2;P.LevelHeightM:=3;
      P.EaveY:=6;P.TargetWindowWM:=3;
      SetLength(P.Footprint,4);
      P.Footprint[0]:=Vector3(I*5,0,0);P.Footprint[1]:=Vector3(I*5,0,4);
      P.Footprint[2]:=Vector3(I*5+4,0,4);P.Footprint[3]:=Vector3(I*5+4,0,0);
      TWallsBuilder.BuildWalls(P,Mesh);
    end else Mesh:=Quad('catalog_'+IntToStr(I),I mod 8*5,I div 8*5,0,
      (K>=smkFence0)and(K<=smkFence5)or(K=smkPlate)or(K=smkTunnelWall));
    FModel.AddMesh(Mesh.Name,K,Mesh);
  end;
  R:=Default(TTileRoadSeg);R.X0:=0;R.Z0:=0;R.X1:=0;R.Z1:=8;
  R.Width:=6;R.WayId:=-900001;
  R.Surface.ForwardLanes:=1;R.Surface.BackwardLanes:=1;
  R.Surface.UVMax:=1;R.Surface.UVScale:=ROAD_UV_SCALE_Y_ASPHALT;
  R.Surface.Marked:=1;R.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;R.Surface.Condition:=3;
  FModel.AddRoadSeg(R);
  for Poi:=Succ(Low(TPOIKindExt))to High(TPOIKindExt)do
    FModel.AddPOI(Poi,Vector3(Ord(Poi)*3,0,40));
  SetLength(FModel.Manholes,1);FModel.Manholes[0].Normal:=Vector3(0,1,0);
  FModel.Manholes[0].Position:=Vector3(0,0,1);
  { Every authored car family, with the exact static group-uniform layout.
    Later arrivals only change parameters; even a parking-free start prepares
    these colour and depth programs before the library is sealed. }
  SetLength(FModel.Vehicles,VEHICLE_MODEL_COUNT);
  for I:=0 to High(FModel.Vehicles)do begin
    FModel.Vehicles[I].ModelId:=I;
    FModel.Vehicles[I].ColorId:=I mod VEHICLE_COLOR_COUNT;
    FModel.Vehicles[I].Position:=Vector3(I*5,0,50);
  end;
  SetLength(Models,1);Models[0]:=FModel;
  FCache:=TCachedAssemblyResources.Create;FCache.AtlasCacheDir:=FCacheDir;
  FAssembly:=TSceneAssembler.AssembleCachedTiles(Models,Origin,13,
    DEFAULT_SUN_RAY_DIR,Trees,[],nil,FCache);
  SetLength(FScenes,Length(FAssembly.Tiles)+2);
  for I:=0 to High(FAssembly.Tiles)do begin
    FScenes[I]:=TCastleScene.Create(nil);
    ApplyWorldVisibility(FAssembly.Tiles[I].Root,True);
    FAssembly.Tiles[I].Root.EnumerateNodes(TRiderShadowGroundEffect,@ConfigureReceiver,False);
    FScenes[I].Load(FAssembly.Tiles[I].Root,False);
    FScenes[I].Collides:=False;
  end;
  { Explicit far preview: drawing only the near branch of a native LOD does
    not exercise this program, even if PrepareResources loaded its arrays. }
  Preview:=TTilePreviewData.Create;Root:=TX3DRootNode.Create;
  try
    Preview.Grid:=2;Preview.TexPx:=1;Preview.HalfX:=2;Preview.HalfZ:=2;
    SetLength(Preview.Heights,4);SetLength(Preview.Tex,3);
    Preview.Tex[0]:=96;Preview.Tex[1]:=134;Preview.Tex[2]:=66;
    Root.AddChildren(PreviewGroup(Preview,1));
    FScenes[High(FScenes)-1]:=TCastleScene.Create(nil);
    FScenes[High(FScenes)-1].Load(Root,True);Root:=nil;
  finally Root.Free;Preview.Free end;
  { CGE primitive helpers (physics debug spheres/boxes) use a plain physical
    material. Tile materials all add effects, so none represents this base
    family. Prepare it now as well, for an optional debug toggle in the ride. }
  Root:=TX3DRootNode.Create;
  try
    Shape:=TShapeNode.Create;Shape.Geometry:=TSphereNode.Create;
    App:=TAppearanceNode.Create;App.Material:=TPhysicalMaterialNode.Create;
    Shape.Appearance:=App;Root.AddChildren(Shape);
    { FIT point overlays are the other native helper family: double-sided
      unlit indexed faces, no atlas/effects. Coordinates and colour vary
      with the route; its program must already exist for the public toggle. }
    Shape:=TShapeNode.Create;Face:=TIndexedFaceSetNode.Create;
    Coord:=TCoordinateNode.Create;
    Coord.SetPoint([Vector3(2,0,0),Vector3(3,0,0),Vector3(3,1,0),Vector3(2,1,0)]);
    Face.Coord:=Coord;Face.Solid:=False;Face.SetCoordIndex([0,1,2,3,-1]);
    Shape.Geometry:=Face;App:=TAppearanceNode.Create;
    App.Material:=TUnlitMaterialNode.Create;
    Shape.Appearance:=App;Root.AddChildren(Shape);
    AddRideMapSamples(Root);
    AddWorkoutGateSample(Root);
    AddCatamaranShaderSample(Root);
    { Streaming placeholders and the far-ground ring use the same production
      distance-blend effect, outside the cached tile material table. The
      visible colour pass alone does not prepare its native depth variant
      visited by camera resource look-ahead. Include explicit and generated
      normals, matching the ring and temporary loading surface respectively. }
    for I:=0 to 1 do begin
      Shape:=TShapeNode.Create;Shape.X3DName:='catalog_ground_blend_'+IntToStr(I);
      Face:=TIndexedFaceSetNode.Create;Coord:=TCoordinateNode.Create;
      Coord.SetPoint([Vector3(4+I*2,0,0),Vector3(4+I*2,0,1),
        Vector3(5+I*2,0,1),Vector3(5+I*2,0,0)]);
      Face.Coord:=Coord;Face.Solid:=False;Face.SetCoordIndex([0,1,2,3,-1]);
      if I=1 then begin
        Norm:=TNormalNode.Create;
        Norm.SetVector([Vector3(0,1,0),Vector3(0,1,0),Vector3(0,1,0),Vector3(0,1,0)]);
        Face.Normal:=Norm;Face.NormalPerVertex:=True;
      end else Face.CreaseAngle:=Pi;
      Shape.Geometry:=Face;App:=TAppearanceNode.Create;Mat:=TMaterialNode.Create;
      Mat.DiffuseColor:=Vector3(0,0,0);Mat.EmissiveColor:=Vector3(0.35,0.50,0.28);
      Mat.AmbientIntensity:=0;App.Material:=Mat;
      ChainEffectApp(App,BuildGroundBlendEffect(0.35,0.50,0.28,0.5,0.6,0.7,100,300,TVector3.Zero));
      Shape.Appearance:=App;Root.AddChildren(Shape);
    end;
    FScenes[High(FScenes)]:=TCastleScene.Create(nil);
    FScenes[High(FScenes)].Load(Root,True);Root:=nil;
  finally Root.Free end;
  FBuilt:=True;
end;

function TWorldShaderCatalog.SampleCount:Integer;
begin Result:=Length(FScenes)+Length(FAssembly.Tiles) end;

function TWorldShaderCatalog.Ready:Boolean;
begin Result:=FBuilt and (FIndex>=SampleCount) end;

function TWorldShaderCatalog.Step(Viewport:TCastleViewport):Boolean;
var S:TCastleScene;I:Integer;
begin
  if not FBuilt then begin Build;Exit(False)end;
  if not Ready then begin
    { A streamed tile can first enter view with or without the shadow atlas.
      Warm both receiver layouts, independent of start position or a switch
      to screen shadows. Only replay actual tile samples, never the helpers.
      On context recreation FIndex returns to zero and the order repeats. }
    if FWithAtlas<>(FIndex>=Length(FScenes)) then begin
      FWithAtlas:=FIndex>=Length(FScenes);
      for I:=0 to High(FAssembly.Tiles) do begin
        S:=FScenes[I];
        S.BeginChangesSchedule;
        try
          S.RootNode.EnumerateNodes(TRiderShadowGroundEffect,@ConfigureReceiver,False);
          S.ScheduleChangedAll;
        finally S.EndChangesSchedule end;
      end;
    end;
    S:=FScenes[FIndex mod Length(FScenes)];
    if FWarmup.Step(Viewport,S,S,nil)then Inc(FIndex);
  end;
  Result:=Ready;
  if Result then FWarmup.Finish;
end;

end.

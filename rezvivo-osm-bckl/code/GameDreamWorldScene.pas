unit GameDreamWorldScene;
{$mode objfpc}{$H+}
interface
uses Classes,CastleScene,CastleViewport,CastleTransform,fpjson,X3DNodes,Osm3dDreamWorld,GameCoastalWater,
  Osm3dRenderGrass,Osm3dProceduralVegetation,GameRiderShaderWarmup;
type
  { Same material and vegetation renderers as Real World; local baked data. }
  TDreamWorldVisual = class
  private
    FScene,FCasterScene:TCastleScene;
    FParent:TCastleTransform;
    FCancel:TThread;
    FGLReady,FChunkPrimed:Boolean;
    FChunks,FCasterChunks,FChunkParents,FChunkRoots,FTextureBindings,FChunkTextures:TList;
    FSurfaceRoot,FStaticCasterRoot:TX3DRootNode;
    FMaxDrawMs:QWord;
    FMaxDrawChunk:string;
    FUploaded,FGLStage,FSkyStep,FTextureStep:Integer;
    FWater:TDreamWaterShader;
    FSky:TCastleBackground;
    FHorizon:TEffectNode;
    FCoastal:Boolean;
    FProcedural:TOsmProceduralVegetation;
    FGrass:TGrassRenderer;
    FModelFiles,FModelInstances,FSerial:Integer;
    FTimings:TJSONObject;
    FShaderWarmup:TRiderShaderWarmup;
    FShaderStage:Integer;
    procedure ShaderContextClose(Sender:TObject);
    procedure CheckCancelled;
    procedure PreloadTexture(Node:TX3DNode);
    procedure CollectChunkTexture(Node:TX3DNode);
    procedure QueueChunks(Root:TX3DRootNode;Parent:TCastleScene);
    procedure PrepareModelShape(Node:TX3DNode);
  public
    constructor Create;
    procedure Build(World:TDreamWorld;Cancel:TThread);
    procedure AttachTo(Parent:TCastleTransform;Preview:Boolean);
    procedure Detach;
    procedure PrepareGL(Viewport:TCastleViewport);
    procedure InvalidatePrograms;
    function WarmPrograms(Viewport:TCastleViewport):Boolean;
    procedure RecordRender(Ms:QWord);
    function Ready:Boolean;
    function CoastalSky:TCastleBackground;
    destructor Destroy;override;
    procedure Update(Seconds:Single);
    procedure AppendShadowCasters(List:TCastleTransformList);
    procedure AppendReflectionSurfaces(List:TCastleTransformList);
    procedure RefreshRenderVisibility;
    function Diagnostics:TJSONObject;
    property RenderRoot:TCastleScene read FScene;
    property RenderRevision:Integer read FUploaded;
  end;
  { The loader hands over its prepared visual. Preview -> ride moves the same
    scene (including GPU resources), never reparses GLB or rebuilds the ground. }
  TDreamVisualTask = class(TDreamWorldTask)
  private
    FVisual:TDreamWorldVisual;
    FBuildingWorld:TDreamWorld;
  protected
    function LoadWorld:TDreamWorld;override;
  public
    constructor Create(const FileName:string);
    destructor Destroy;override;
    function TakeVisual:TDreamWorldVisual;
  end;
implementation
uses Osm3dWaterShader,GameCoastalRoad,GameTimberDeck,GameDreamCameraScene,Osm3dSceneLighting,Osm3dFixedLights,SceneDaylight,CastleEffectSharing,CastleApplicationProperties,SysUtils,Math,Generics.Collections,CastleVectors,CastleRenderOptions,CastleURIUtils,CastleImages,X3DLoad,X3DFields,CastleInternalRenderer,
  Osm3dTileX3D,Osm3dSceneAssembler,Osm3dRiderShadow,Osm3dRtxFoliage,Osm3dGeomMesh,
  Osm3dGroundComposite,Osm3dRoadSurfaceBinding,Osm3dGeomVegetation,Osm3dStudioSettings,Osm3dImageCodecLock,GameCoastalSky,
  Osm3dBuildingComposite,Osm3dFenceComposite,Osm3dWorldVisibility;

var NextVisualSerial:Integer;
type
  TThreadAccess=class(TThread);
  TTextureBinding=class
    Node:TImageTextureNode;
    Image:TCastleImage;
    Url:string;
    destructor Destroy;override;
  end;
destructor TTextureBinding.Destroy;
begin Image.Free;inherited;end;
procedure TDreamWorldVisual.CheckCancelled;
begin
  if (FCancel<>nil) and TThreadAccess(FCancel).Terminated then
    raise EAbort.Create('World loading cancelled');
end;
procedure TDreamWorldVisual.PreloadTexture(Node:TX3DNode);
var Tex:TImageTextureNode;Img:TCastleImage;Url:string;Binding:TTextureBinding;
begin
  CheckCancelled;Tex:=TImageTextureNode(Node);
  if Tex.IsTextureLoaded or (Tex.FdUrl.Count=0) then Exit;
  { Detached nodes only. Decode locally rather than entering CGE's global,
    unsynchronised X3D image cache from the worker. Keep URL for GPU dedup. }
  Url:=Tex.PathFromBaseUrl(Tex.FdUrl.Items[0]);
  EnterImageCodec;
  try Img:=LoadImage(Url);finally LeaveImageCodec;end;
  if Tex.FlipVertically then Img.FlipVertical;
  if Tex.Scene<>nil then begin
    { Sky already has a private CGE scene. Decode on CPU, publish its node
      fields on main to avoid invoking scene/GL notifications in this worker. }
    Binding:=TTextureBinding.Create;Binding.Node:=Tex;Binding.Image:=Img;Binding.Url:=Url;FTextureBindings.Add(Binding);
  end else Tex.LoadFromImage(Img,True,Url);
end;
procedure TDreamWorldVisual.CollectChunkTexture(Node:TX3DNode);
begin
  if ((Node is TImageTextureNode)or(Node is TPixelTextureNode))and
    (FChunkTextures.IndexOf(Node)<0)then FChunkTextures.Add(Node);
end;
constructor TDreamVisualTask.Create(const FileName:string);
begin
  inherited Create(FileName);FVisual:=TDreamWorldVisual.Create;
end;
function TDreamVisualTask.LoadWorld:TDreamWorld;
begin
  FBuildingWorld:=inherited LoadWorld;
  { Failed/cancelled CGE objects must also be destroyed on main. Even a
    never-rendered Scene destructor closes GL resources/state. Keep ownership
    in the job until the UI reaps it; never use a throwing constructor here. }
  FVisual.Build(FBuildingWorld,Self);
  Result:=FBuildingWorld;FBuildingWorld:=nil;
end;
destructor TDreamVisualTask.Destroy;
begin
  JoinWithoutEvents;FreeAndNil(FVisual);FreeAndNil(FBuildingWorld);inherited;
end;
function TDreamVisualTask.TakeVisual:TDreamWorldVisual;
begin
  if not Done then Exit(nil);Result:=FVisual;FVisual:=nil;
end;

{$I GameDreamStone.glsl.inc}
{$I GameDreamTimber.glsl.inc}
const DREAM_COAST_FS:AnsiString={$I GameDreamCoast.glsl.inc};

function CoastFinish(const Name:string):Integer;
begin
  if Pos('cape_pine_bark',Name)>0 then Exit(1);
  if (Pos('cape_pine_needles',Name)>0) or (Pos('cape_pine_spray',Name)>0) or
     (Pos('cape_thicket',Name)>0) then Exit(2);
  if (Pos('cape_rock',Name)>0) or (Pos('cape_wall',Name)>0) or
    (Pos('cape_cliff',Name)=1) then Exit(3);
  if (Pos('lighthouse_enamel',Name)>0) or (Pos('lighthouse_iron',Name)>0) then Exit(4);
  Result:=0;
end;

procedure AttachShadow(App:TAppearanceNode;const Material:TDreamMaterial;const SurfaceName:string;
  Finish:TDreamStone=dsPlain);
var Shadow:TRiderShadowGroundEffect;P,Panel:TEffectPartNode;Rock:TImageTextureNode;
    Functions,ApplyStone,CoastFunctions,CanopyNormal:AnsiString;CoastKind:Integer;
begin
  CoastKind:=CoastFinish(SurfaceName);
  if Pos('cape_cliff',SurfaceName)=1 then Finish:=dsStrata
  else if CoastKind=3 then Finish:=dsDressed;
  Shadow:=TRiderShadowGroundEffect.Create;Shadow.Language:=slGLSL;
  App.FdEffects.Add(Shadow);
  Shadow.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  AttachSceneLighting(Shadow,False,True);
  Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'dream_receives_snow',
    Ord((TPhysicalMaterialNode(App.Material).Transparency<0.01) and
        (TPhysicalMaterialNode(App.Material).EmissiveColor.LengthSqr<0.001) and
        (SurfaceName<>'road_lights') and (Pos('lighthouse_lamp',SurfaceName)=0) and (Pos('fresnel',SurfaceName)=0))));
  Shadow.AddCustomField(TSFVec3f.Create(Shadow,True,'dream_base',Material.Color));
  Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'dream_metal',Material.Metallic));
  Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'dream_rough',Material.Roughness));
  Functions:='';ApplyStone:='';Panel:=nil;
  if Finish<>dsPlain then begin
    Rock:=TImageTextureNode.Create;
    Rock.SetUrl(['castle-data:/Osm3d/resources/textures/surfaces/rock_diffuse.png']);
    Shadow.AddCustomField(TSFNode.Create(Shadow,True,'dream_rock',[TAbstractTexture2DNode],Rock));
    if Finish=dsParapet then begin
      Panel:=TEffectPartNode.Create;Panel.ShaderType:=stVertex;
      Panel.Contents:=DREAM_STONE_VS;
      Functions:='#define DREAM_PANEL'+#10;
    end else Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'dream_beds',
      Ord(Finish=dsStrata)-Ord(Pos('cape_rock',SurfaceName)>0)));
    Functions:=Functions+DREAM_STONE_FS;
    ApplyStone:=' color.rgb*=dreamStone(gc_riderPosition,dream_normal);'+#10;
  end;
  if (Finish=dsPlain) and (Pos('pier_deck_',SurfaceName)=1) then begin
    Panel:=TEffectPartNode.Create;Panel.ShaderType:=stVertex;
    Panel.Contents:=DREAM_TIMBER_VS;
    Functions:=DREAM_TIMBER_FS;
    ApplyStone:=' timberFinish(color.rgb);'+#10;
  end;
  CoastFunctions:='';CanopyNormal:='';
  { The two faces of a needle cluster share a single volume normal.
    Undo the back-face flip before lighting, including the snow mask. }
  if (CoastKind=2) and (Pos('_spray',SurfaceName)>0) then
    CanopyNormal:=' if(dream_normal.y<0.){n=-n;dream_normal=-dream_normal;}'+#10;
  if CoastKind>0 then begin
    BindAnimeMaterial(Shadow,'rz_anime');
    Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'cape_kind',CoastKind));
    CoastFunctions:=DREAM_COAST_FS;
    ApplyStone:=ApplyStone+' capeFinish(color.rgb,gc_riderPosition,dream_normal);'+#10;
  end;
  P:=TEffectPartNode.Create;P.ShaderType:=stFragment;
  { Compare atlas depth at each sample on the projected receiving plane.
    When direct light fades the sky component must stay visible. }
  P.Contents:='#define GC_SURFACE_RECEIVER'+#10+
    'vec3 dream_normal;'+#10+'#define GC_RECEIVER_NORMAL dream_normal'+#10+
    RIDER_SHADOW_GLSL+#10+Functions+
    'vec4 position_eye_to_world_space(vec4 p);'+#10+
    'vec3 direction_eye_to_world_space(vec3 d);'+#10+
    'uniform vec3 dream_base; uniform float dream_metal, dream_rough;'+#10+
    '#ifndef RZ_SURFACE_UNIFORM'+#10+'#define RZ_SURFACE_UNIFORM'+#10+'uniform vec4 rz_surface;'+#10+'#endif'+#10+
    'uniform float dream_receives_snow; float dream_snow=0.;'+#10+
    'vec3 dream_view, dream_albedo;'+#10+CoastFunctions+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal) {'+#10+ApplyStone+
    ' if(rz_surface.w>0. && dream_receives_snow>.5){'+#10+
    '   dream_snow=rz_surface.w*smoothstep(.31,.80,normalize(direction_eye_to_world_space(normal)).y);'+#10+
    '   color.rgb=mix(color.rgb,vec3(.75,.82,.88),dream_snow); }'+#10+
    ' dream_albedo=color.rgb;'+#10+'}'+#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n) {'+#10+
    ' dream_normal=normalize(direction_eye_to_world_space(n));'+#10+CanopyNormal+
    ' dream_view=normalize(direction_eye_to_world_space(-p.xyz));'+#10+
    ' gc_riderPosition=position_eye_to_world_space(p).xyz;'+#10+
    ' gc_riderRelativePosition=position_eye_to_world_space(vec4(p.xyz,0.0)).xyz;'+#10+'}'+#10+
    { Analytical outdoor environment: diffuse sky/ground irradiance plus a
      broad reflection for metals. PBR ignores light AmbientIntensity; extra
      directional lights alone leave directions and metal reflections black.
      Evaluated in world space, independent of camera rotation and still
      attenuated by the shared shadow receiver in fragment_modify. }
    'void PLUG_material_metallic_roughness(inout float metallic,inout float rough){'+#10+
    ' metallic*=1.-dream_snow; rough=mix(rough,.94,dream_snow); }'+#10+
    'void PLUG_material_occlusion(inout vec4 color) {'+#10+
    ' vec3 sky=vec3(0.20,0.24,0.30), ground=vec3(0.095,0.085,0.065);'+#10+
    ' vec3 diffuse=mix(ground,sky,dream_normal.y*0.5+0.5);'+#10+
    ' vec3 reflected=reflect(-dream_view,dream_normal);'+#10+
    ' float h=mix(smoothstep(-0.3,0.6,reflected.y),0.5,dream_rough*dream_rough);'+#10+
    ' vec3 environment=mix(ground,sky,h);'+#10+
    ' float metal=dream_metal*(1.-dream_snow);'+#10+
    ' color.rgb+=dream_albedo*diffuse*(1.0-metal)'+#10+
    '   +mix(vec3(0.04),dream_albedo,metal)*environment;'+#10+'}';
  if (Pos('lighthouse_lamp',SurfaceName)>0) or (Pos('fresnel',SurfaceName)>0) then begin
    { The light room has a continuous lens behind mullions. A facade
      occupancy grid would split its glow into unrelated window cells. }
    BindDaylight(Shadow);
    P.Contents:=P.Contents+#10+'uniform vec4 rz_daylight;'+#10+
      SCREEN_EMISSION_GLSL+'uniform bool castle_ScreenEmission;'+#10+
      'void PLUG_fragment_end(inout vec4 c){'+#10+
      ' float facing=abs(dot(dream_normal,dream_view));'+#10+
      ' float rim=smoothstep(.12,.95,facing);'+#10+
      ' float glow=rz_daylight.z*(.67+.33*rim);'+#10+
      ' vec3 sky=mix(vec3(.10,.18,.23),vec3(.55,.74,.85),1.-rim);'+#10+
      ' c.rgb=mix(mix(c.rgb,sky,.36),vec3(1.,.844,.472)+vec3(.06,.14,.42)*rim,glow);'+#10+
      ' if(castle_ScreenEmission)c.a=rzPackLight(glow);'+#10+
      '}';
  end else if (Pos('window',SurfaceName)>0) or (Pos('glass_',SurfaceName)=1) then begin
    BindDaylight(Shadow);
    Shadow.AddCustomField(TSFFloat.Create(Shadow,True,'dream_glass_wall',Ord(Pos('glass_',SurfaceName)=1)));
    P.Contents:=P.Contents+#10+'uniform vec4 rz_daylight;'+#10+
SCREEN_EMISSION_GLSL+'uniform float dream_glass_wall; uniform bool castle_ScreenEmission;'+#10+
'float dreamRoomHash(vec2 p){'+#10+
'    vec3 h=fract(p.xyx*vec3(.1031,.1030,.0973));'+#10+
'    h+=dot(h,h.yzx+33.33);'+#10+
'    return fract((h.x+h.y)*h.z);'+#10+
'}'+#10+
'void PLUG_fragment_end(inout vec4 c){'+#10+
'    if(rz_daylight.z<.001 || (dream_glass_wall>.5 && abs(dream_normal.y)>.60))return;'+#10+
'    vec3 p=gc_riderPosition;'+#10+
'    bool side=abs(dream_normal.x)>abs(dream_normal.z);'+#10+
'    vec2 grid=vec2((side?p.z:p.x)/2.8,p.y/3.15);'+#10+
'    vec2 uv=fract(grid),border=min(uv,1.-uv);'+#10+
'    float frame=smoothstep(.025,.09,min(border.x,border.y));'+#10+
'    float wall=floor((side?p.x:p.z)*.47);'+#10+
'    vec2 id=floor(grid)+vec2(wall,wall*.7);'+#10+
'    float occupant=dreamRoomHash(id),floorLife=dreamRoomHash(vec2(wall,floor(grid.y)));'+#10+
'    float occupied=smoothstep(1.05-(.19+.26*floorLife)*rz_daylight.z,1.08-(.19+.26*floorLife)*rz_daylight.z,occupant);'+#10+
'    float blind=dreamRoomHash(id+17.);'+#10+
'    float falloff=.62+.32*(1.-length((uv-vec2(.3+.4*blind,.72))*vec2(.78,1.1)));'+#10+
'    float curtain=mix(1.,.61,smoothstep(blind*.42+.12,blind*.42+.18,uv.x)*(1.-step(.54,blind)));'+#10+
'    float distant=smoothstep(.14,.65,max(fwidth(grid.x),fwidth(grid.y)));'+#10+
'    float power=mix(frame*occupied*falloff*curtain*(.70+.30*dreamRoomHash(id+8.)),.21,distant);'+#10+
'    power=mix(.92,power,dream_glass_wall);'+#10+
'    vec3 lamp=mix(vec3(1.,.62,.34),vec3(.97,.90,.74),dreamRoomHash(id+3.8));'+#10+
'    float emission=rz_daylight.z*power;'+#10+
'    c.rgb=mix(c.rgb,lamp,emission);'+#10+
'    if(castle_ScreenEmission)c.a=rzPackLight(emission);'+#10+
'}';
  end;
  if Panel<>nil then Shadow.SetParts([Panel,P]) else Shadow.SetParts([P]);
  Shadow.SetGroundFragment(P);
end;

function GrassCopy(Source:TMesh;const Offset:TVector3):TMesh;
var I:Integer;V:TMeshVertexArray;Idx:TMeshIndexArray;P:TMeshVertex;
begin
  Result:=TMesh.Create('dream_grass');V:=Source.Vertices;Idx:=Source.Indices;
  for I:=0 to High(V)do begin P:=V[I];P.Position:=P.Position+Offset;Result.AddVertex(P);end;
  for I:=0 to Source.TriangleCount-1 do Result.AddTriangle(Idx[I*3],Idx[I*3+1],Idx[I*3+2]);
end;

procedure AttachRoadLights(Shape:TShapeNode;Mesh:TMesh);
var I,Count:Integer;Points:TFixedLampPoints;P,Last:TVector3;
begin
  { Baked strips repeat vertices at face seams. One source per short
    section also illuminates the road between consecutive segments. }
  Count:=0;Last:=Vector3(1e8,1e8,1e8);
  for I:=0 to Mesh.VertexCount-1 do begin
    P:=Mesh.VertexAt[I].Position;
    if (P-Last).LengthSqr<36 then Continue;
    AppendFixedLamp(Points,Count,P,4.8);Last:=P;
  end;
  SetLength(Points,Count);RegisterFixedLamps(Shape,Points);
  BindLampEmission(Shape,Vector3(1,0.84,0.64));
end;

procedure TDreamWorldVisual.PrepareModelShape(Node:TX3DNode);
var App:TAppearanceNode;Mat:TPhysicalMaterialNode;M:TDreamMaterial;SurfaceName:String;
begin
  if not(Node is TShapeNode)then Exit;
  if not(TShapeNode(Node).Appearance is TAppearanceNode)then Exit;
  App:=TAppearanceNode(TShapeNode(Node).Appearance);
  if not(App.Material is TPhysicalMaterialNode)then Exit;
  Mat:=TPhysicalMaterialNode(App.Material);M:=Default(TDreamMaterial);
  M.Color:=Mat.BaseColor;M.Roughness:=Mat.Roughness;M.Metallic:=Mat.Metallic;
  { Transparent lantern panes receive light but should not make an opaque
    silhouette. Opaque imported meshes join the same caster contract as tiles. }
  if App.ShadowCaster and (Mat.Transparency < 0.5) then
    MarkWorldShadowCaster(TShapeNode(Node));
  SurfaceName:=LowerCase(App.X3DName+Mat.X3DName);
  if App.ShadowCaster and (Mat.Transparency<0.5) then TagSpray(TShapeNode(Node),SurfaceName);
  if (Pos('cape_pine_',SurfaceName)>0) or (Pos('cape_thicket',SurfaceName)>0) then
    MarkWorldFoliage(TShapeNode(Node),False)
  else if Pos('cape_wildflowers',SurfaceName)>0 then
    MarkWorldFoliage(TShapeNode(Node),True);
  AttachShadow(App,M,SurfaceName);
end;

procedure TDreamWorldVisual.QueueChunks(Root:TX3DRootNode;Parent:TCastleScene);
var I:Integer;Group,Wrapper:TTransformNode;Node:TAbstractChildNode;ChunkRoot:TX3DRootNode;
  procedure MountNode(Source:TAbstractGroupingNode;Child:TAbstractChildNode;const Offset:TVector3);
  begin
    CheckCancelled;ChunkRoot:=TX3DRootNode.Create;
    Wrapper:=TTransformNode.Create;Wrapper.Translation:=Offset;ChunkRoot.AddChildren(Wrapper);
    Child.KeepExistingBegin;
    Source.RemoveChildren(Child);Wrapper.AddChildren(Child);Child.KeepExistingEnd;
    if (Child is TTransformNode) and (Child.X3DName='DreamModelInstances') and
       not TDreamCameraScene(FScene).IndexModelGroup(TTransformNode(Child),FCancel) then
      ChunkRoot.MetadataBoolean['rezvivo.pickModel']:=True;
    FChunks.Add(nil);FChunkRoots.Add(ChunkRoot);FChunkParents.Add(Parent);ChunkRoot.X3DName:=Child.X3DName;
  end;
begin
  for I:=Root.FdChildren.Count-1 downto 0 do begin
    if not(Root.FdChildren[I] is TTransformNode)then Continue;
    Group:=TTransformNode(Root.FdChildren[I]);
    if Group.X3DName='DreamModelInstances' then MountNode(Root,Group,TVector3.Zero)
    else while Group.FdChildren.Count>0 do begin
      Node:=TAbstractChildNode(Group.FdChildren[0]);MountNode(Group,Node,Group.Translation);
    end;
  end;
end;

constructor TDreamWorldVisual.Create;
begin
  inherited Create;Inc(NextVisualSerial);FSerial:=NextVisualSerial;
  FShaderWarmup:=TRiderShaderWarmup.Create;
  ApplicationProperties.OnGLContextCloseObject.Add(@ShaderContextClose);
  FChunks:=TList.Create;FCasterChunks:=TList.Create;FChunkParents:=TList.Create;
  FChunkRoots:=TList.Create;FTextureBindings:=TList.Create;FChunkTextures:=TList.Create;FTimings:=TJSONObject.Create;
  FScene:=TDreamCameraScene.Create(nil);FScene.Exists:=False;FWater:=TDreamWaterShader.Create;
  FHorizon:=CreateCapeHorizon;
  FSky:=CreateCoastalSky(nil,FHorizon);
  FGrass:=TGrassRenderer.Create(nil);FScene.Add(FGrass);FGrass.Exists:=False;
  FCasterScene:=TCastleScene.Create(nil);FCasterScene.Exists:=False;FCasterScene.ProcessEvents:=True;
  FCasterScene.Collides:=False;FScene.Add(FCasterScene);
  FProcedural:=TOsmProceduralVegetation.Create(nil);FScene.Add(FProcedural);FProcedural.Exists:=False;
  FScene.Collides:=False;FScene.Pickable:=True;FScene.CastGlobalLights:=True;FScene.ProcessEvents:=True;
  { Same settings as Real World tiles: only the shared atlas casts shadows. }
  FScene.CastShadows:=False;FScene.ReceiveShadowVolumes:=False;
  FCasterScene.CastShadows:=False;FCasterScene.ReceiveShadowVolumes:=False;
end;

procedure TDreamWorldVisual.Build(World:TDreamWorld;Cancel:TThread);
var Root,CasterRoot:TX3DRootNode;Group,CastGroup:TTransformNode;Shape:TShapeNode;App:TAppearanceNode;
  Mat:TPhysicalMaterialNode;R:TTileMeshRec;M:TDreamMaterial;I,J,K:Integer;
  E:TEffectNode;P:TEffectPartNode;A:TFloatVertexAttributeNode;Values:TTimberCoordinates;
  Builder,CastBuilder,BuildingBuilder,FenceBuilder:TGroundCompositeBuilder;Grass:TMesh;
  SampleComposite:TGroundCompositeMesh;
  GrassMats:array of Integer;Tr:TTileTreeRec;
  FirstGroundTri:array of Integer;
  GroundCount:array[Boolean] of Integer;
  GrassRules:TGrassSourceRules;
  ModelRoots:specialize TDictionary<string,TX3DRootNode>;ModelRoot:TX3DRootNode;
  ModelGroups:specialize TDictionary<string,TTransformNode>;ModelGroup:TTransformNode;
  Instance:TTileModelInstance;Placement:TTransformNode;FileName:string;
  Tick:QWord;ProceduralTrees:TTileTreeRecArray;
  OceanHeight:Single;HasOcean:Boolean;
  Margin:TDuneMargin;
  GroundFragment:AnsiString;
  function SeaLevel(out Level:Single):Boolean;
  var Tile,Surface:Integer;Part:TTileMeshRec;
  begin
    Level:=0;
    for Tile:=0 to High(World.Tiles) do
      for Surface:=0 to World.Tiles[Tile].Model.MeshCount-1 do begin
        if not World.Tiles[Tile].SurfaceMaterials[Surface].Water then Continue;
        Part:=World.Tiles[Tile].Model.Meshes[Surface];
        if (Part.Name<>'ocean') or (Part.Mesh.VertexCount=0) then Continue;
        Level:=Part.Mesh.VertexAt[0].Position.Y+World.Tiles[Tile].Offset.Y;
        Exit(True);
      end;
    Result:=False;
  end;
  function BuildingMesh(const Name:string):Boolean;
  begin
    { The baked worlds name architecture separately from roads, cliffs and
      piers. Imported buildings receive the same tag below. }
    Result:=(Pos('fortress_',Name)=1)or(Pos('ruins_',Name)=1)or
      (Pos('arches_',Name)=1)or(Name='arch_keystones')or
      (Name='houses')or(Name='foundations')or(Name='model_foundations')or
      (Name='roofs')or(Name='windows')or(Name='timber')or
      (Pos('observatory',Name)=1)or(Pos('lighthouse_',Name)=1)or
      (Name='podiums')or(Name='glass_teal')or(Name='glass_blue')or
      (Name='roof_terraces')or(Pos('facade_',Name)=1)or(Name='antennas')or
      ((World.Id='castle-island')and((Name='stone_dark')or(Name='stone_light')));
  end;
  procedure Mark(const Name:string);
  begin FTimings.Add(Name,GetTickCount64-Tick);Tick:=GetTickCount64;end;
  procedure MatchVergeTextureScales(Comp:TGroundCompositeMesh;Effect:TX3DNode;const Origin:TVector3);
  var Scales:TMFFloat;Checked:set of Byte;Indices:TMeshIndexArray;
    T,A,B,M:Integer;P,Q,D:TVector3;UV,DU,Phase:TVector2;Scale:Single;
  begin
    { Authored planar UVs can have a different repeat from streamed ground.
      Read it once so the shoulder samples the same stones as the adjacent mesh. }
    Scales:=TMFFloat(Effect.Field('u_ground_uv_scale',False));
    if Scales=nil then Exit;
    Checked:=[];Indices:=Comp.Indices;
    for T:=0 to Comp.TriangleCount-1 do begin
      A:=Indices[3*T];M:=Comp.MatIdOf(A);
      if not (M in [3..7,11,21,22]) or (M in Checked) then Continue;
      B:=Indices[3*T+1];UV:=Comp.UVOf(A);DU:=Comp.UVOf(B)-UV;
      if DU.LengthSqr<0.000001 then Continue;
      P:=Comp.PositionOf(A)+Origin;Q:=Comp.PositionOf(B)+Origin;D:=Q-P;
      Scale:=(D.X*DU.X+D.Z*DU.Y)/DU.LengthSqr;
      if (Scale<0.1) or (Scale>100) then Continue;
      if (Abs(D.X-Scale*DU.X)+Abs(D.Z-Scale*DU.Y))>0.003 then Continue;
      Phase:=Vector2(P.X,P.Z)/Scale-UV;
      if (Abs(Phase.X-Round(Phase.X))+Abs(Phase.Y-Round(Phase.Y)))>0.005 then Continue;
      Scales.Items[M]:=Scale;Include(Checked,M);
    end;
  end;
  { Ground material blending cannot remove the second, instanced grass
    layer. Reduce its growth on the same interpolated sand boundary. The
    verge field carries *either* distance or slope per triangle. Preserve
    road distances and use the slope mask on steep banks too. }
  procedure DuneCanopy(var Source:TPreparedGrassSource;const Bands:TBeachDistances;
    const Idx:TMeshIndexArray;Start:Integer);
  var N,Keep:Integer;
    function Grow(Up,D:Single):Single;inline;
    begin
      if Up< -1.0 then Result:=Max(Up,-2.0-Max(-0.05,D-1.11))
      else Result:=Min(Up,0.16+0.34*D)
    end;
  begin
    Keep:=0;
    for N:=0 to High(Source.Triangles) do begin
      with Source.Triangles[N] do begin
        UpA:=Grow(UpA,Bands[Idx[Start+3*N]]);
        UpB:=Grow(UpB,Bands[Idx[Start+3*N+1]]);
        UpC:=Grow(UpC,Bands[Idx[Start+3*N+2]]);
        if (UpA>=0.0) and (Max(UpA,Max(UpB,UpC))<=0.44) then Continue;
      end;
      if Keep<>N then Source.Triangles[Keep]:=Source.Triangles[N];
      Inc(Keep)
    end;
    SetLength(Source.Triangles,Keep)
  end;
  procedure AddGround(B:TGroundCompositeBuilder;Parent:TTransformNode;Casts:Boolean);
  var Comp:TGroundCompositeMesh;S:TShapeNode;Effect:TEffectNode;Part:TEffectPartNode;N:Integer;
      Prepared:TPreparedRoadSurface;Source:TPreparedGrassSource;Dist:TVergeDistances;
      SubMesh:TTileMeshRec;Desc:TDreamMaterial;L,Kind,Start:Integer;
      CompositeIndices,MeshIndices:TMeshIndexArray;
      Bands:TBeachDistances;Seams:Integer;VS,FS:AnsiString;Dunes:Boolean;
      DistanceAttribute:TFloatVertexAttributeNode;
  begin
    Comp:=B.Finalize;
    try
      if Comp.TriangleCount=0 then Exit;
      VS:=GROUND_COMPOSITE_VS;FS:=GroundFragment;Seams:=0;
      Dunes:=False;
      if Margin<>nil then begin
        Seams:=BeachDistances(Comp,Bands);
        Dunes:=Margin.FillTerrain(Comp,World.Tiles[I].Offset,Bands);
      end;
      if Length(Bands)>0 then begin
        VS:='attribute float beachDist; varying float vBeachDist;'+#10+VS;
        FS:='varying float vBeachDist;'+#10+FS;
        if Dunes then begin
          VS:='#define GC_DUNE'+#10+VS;
          FS:='#define GC_DUNE'+#10+FS;
        end;
      end;
      if Seams>0 then begin
        VS:='#define GC_BEACH_ROAD'+#10+VS;
        FS:='#define GC_BEACH_ROAD'+#10+FS;
        Mark('beach_road_'+IntToStr(I)+'_'+IntToStr(Ord(Casts))+'_ms');
        FTimings.Add('beach_joins_'+IntToStr(I)+'_'+IntToStr(Ord(Casts)),Seams);
      end;
      S:=TGroundCompositeShape.CreateShapeTiled(Comp,World.GroundAtlas,World.Sun,
        nil,nil,nil,nil,nil,VS,FS,True,True);
      if Length(Bands)>0 then begin
        DistanceAttribute:=TFloatVertexAttributeNode.Create;
        DistanceAttribute.NameField:='beachDist';DistanceAttribute.NumComponents:=1;
        DistanceAttribute.SetValue(Bands);
        TIndexedFaceSetNode(S.Geometry).FdAttrib.Add(DistanceAttribute)
      end;
      MatchVergeTextureScales(Comp,TAppearanceNode(S.Appearance).FdEffects[0],World.Tiles[I].Offset);
      Parent.AddChildren(S);
      if Casts then S.X3DName:='DreamGroundCaster' else S.X3DName:='DreamGround';
      if Casts then MarkWorldShadowCaster(S);
      TAppearanceNode(S.Appearance).ShadowCaster:=Casts;
      { Page priorities use world space; CGE geometry remains tile-local. }
      for N:=0 to Comp.Pool.Count-1 do
        Comp.Pool.SetPosition(N,Comp.Pool.PositionOf(N)+World.Tiles[I].Offset);
      Prepared:=PrepareRoadSurface(Comp,World.Tiles[I].Model,World.Tiles[I].Offset,TVector3.Zero,1,World.RoadCondition);
      try
        Prepared.Attach(TIndexedFaceSetNode(S.Geometry));
        { Builder.Append preserves triangle order through its vertex weld.
          Transfer the exact distance field back to each authored grass
          species. No world-space proximity search or second grass mesh. }
        CompositeIndices:=Comp.Indices;
        for L:=0 to High(FirstGroundTri) do begin
          if FirstGroundTri[L]<0 then Continue;
          SubMesh:=World.Tiles[I].Model.Meshes[L];Desc:=World.Tiles[I].SurfaceMaterials[L];
          if (Desc.CastShadow<>Casts) or (SubMesh.Mesh.TriangleCount=0) then Continue;
          if Desc.GrassKind>=0 then Kind:=GROUND_MAT_COUNT+Desc.GrassKind else Kind:=Desc.GrassMaterial;
          Dist:=nil;
          if Length(Prepared.Verges)>0 then begin
            Start:=FirstGroundTri[L]*3;MeshIndices:=SubMesh.Mesh.Indices;
            SetLength(Dist,SubMesh.Mesh.VertexCount);
            for N:=0 to SubMesh.Mesh.TriangleCount*3-1 do
              Dist[MeshIndices[N]]:=Prepared.Verges[CompositeIndices[Start+N]];
          end;
          Source:=PrepareGrassTileSource(SubMesh.Mesh,[],World.Tiles[I].Offset.X,
            World.Tiles[I].Offset.Z,1,GrassRules,Kind,Dist);
          { Single-material sources preserve the order of the input faces. }
          if Dunes and (Length(Source.Triangles)=SubMesh.Mesh.TriangleCount) then
            DuneCanopy(Source,Bands,CompositeIndices,FirstGroundTri[L]*3);
          if World.Tiles[I].Offset.Y<>0 then begin
            for N:=0 to High(Source.Triangles) do with Source.Triangles[N] do begin
              A.Y+=World.Tiles[I].Offset.Y;B.Y+=World.Tiles[I].Offset.Y;C.Y+=World.Tiles[I].Offset.Y;
            end;
            if Length(Source.Triangles)>0 then
              Source.Bounds:=Source.Bounds.Translate(Vector3(0,World.Tiles[I].Offset.Y,0));
          end;
          FGrass.AdoptSource(Source,World.Tiles[I].Offset.X+L*0.01,World.Tiles[I].Offset.Z);
        end;
      finally Prepared.Free end;
      Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
      Part:=TEffectPartNode.Create;Part.ShaderType:=stVertex;Part.Contents:='// Dream ground local origin';Effect.SetParts([Part]);
      Effect.AddCustomField(TSFVec3f.Create(Effect,True,'gc_ground_origin',World.Tiles[I].Offset));
      if HasOcean then Effect.AddCustomField(TSFFloat.Create(Effect,True,'gc_tide',OceanHeight));
      ShareEffectProgram(Effect);
      TAppearanceNode(S.Appearance).FdEffects.Add(Effect);
    finally Comp.Free;end;
  end;
begin
  Tick:=GetTickCount64;FCancel:=Cancel;Margin:=nil;
  Root:=TX3DRootNode.Create;CasterRoot:=TX3DRootNode.Create;
  ModelRoots:=specialize TDictionary<string,TX3DRootNode>.Create;
  ModelGroups:=specialize TDictionary<string,TTransformNode>.Create;
  try
    CheckCancelled;
    FGrass.SunRayDirection:=-World.Sun;
    FProcedural.SunRayDirection:=-World.Sun;
    GrassRules:=CaptureGrassSourceRules;
    Mark('vegetation_setup_ms');
    TDreamCameraScene(FScene).BuildCameraSurface(World,Cancel);
    Mark('camera_surface_ms');
    HasOcean:=SeaLevel(OceanHeight);
    if HasOcean and World.Coastal then begin
      Margin:=TDuneMargin.Create;
      for I:=0 to High(World.Tiles) do
        for J:=0 to World.Tiles[I].Model.MeshCount-1 do
          if World.Tiles[I].SurfaceMaterials[J].GroundMaterial=GROUND_MAT_SAND then begin
            CheckCancelled;
            Margin.IncludeSand(World.Tiles[I].Model.Meshes[J].Mesh,World.Tiles[I].Offset);
          end;
    end;
    GroundFragment:=GROUND_COMPOSITE_FS;
    if HasOcean then GroundFragment:='#define GC_COASTAL_SAND'+#10+
      'uniform float gc_tide;'+#10+GroundFragment;
    for I:=0 to High(World.Tiles)do begin
      CheckCancelled;
      Group:=TTransformNode.Create;Group.Translation:=World.Tiles[I].Offset;Root.AddChildren(Group);
      CastGroup:=TTransformNode.Create;CastGroup.Translation:=World.Tiles[I].Offset;CasterRoot.AddChildren(CastGroup);
      for J:=0 to High(World.Tiles[I].Model.ModelInstances)do begin
        CheckCancelled;Instance:=World.Tiles[I].Model.ModelInstances[J];FileName:=World.ModelFile(I,J);
        Placement:=TTransformNode.Create;Placement.Translation:=Instance.Position+World.Tiles[I].Offset;
        Placement.Rotation:=Instance.Rotation;Placement.Scale:=Instance.Scale;
        if not ModelRoots.TryGetValue(FileName,ModelRoot)then begin
          ModelGroup:=TTransformNode.Create;ModelGroup.X3DName:='DreamModelInstances';
          CasterRoot.AddChildren(ModelGroup);ModelGroups.Add(FileName,ModelGroup);
          ModelRoot:=LoadNode(FilenameToURISafe(FileName));
          Placement.AddChildren(ModelRoot);ModelRoots.Add(FileName,ModelRoot);Inc(FModelFiles);
          ModelRoot.EnumerateNodes(TShapeNode,@PrepareModelShape,False);
          if (Pos('chalet',FileName)>0)or(Pos('watchtower',FileName)>0)or
             (Pos('lighthouse.glb',FileName)>0)or(Pos('pavilion',FileName)>0) then
            MarkWorldBuilding(ModelRoot);
        end else begin Placement.AddChildren(ModelRoot);ModelGroup:=ModelGroups[FileName];end;
        ModelGroup.AddChildren(Placement);Inc(FModelInstances);
      end;
      Mark('models_'+IntToStr(I)+'_ms');
      Builder:=TGroundCompositeBuilder.Create;CastBuilder:=TGroundCompositeBuilder.Create;
      BuildingBuilder:=TGroundCompositeBuilder.Create;FenceBuilder:=TGroundCompositeBuilder.Create;
      try
        SetLength(FirstGroundTri,World.Tiles[I].Model.MeshCount);
        GroundCount[False]:=0;GroundCount[True]:=0;
        for J:=0 to World.Tiles[I].Model.MeshCount-1 do begin
          FirstGroundTri[J]:=-1;
          CheckCancelled;R:=World.Tiles[I].Model.Meshes[J];M:=World.Tiles[I].SurfaceMaterials[J];
          if ((M.GrassMaterial>=0)or(M.GrassKind>=0)) and (M.GroundMaterial<0) then begin
            Grass:=GrassCopy(R.Mesh,World.Tiles[I].Offset);
            SetLength(GrassMats,Grass.TriangleCount);
            for K:=0 to High(GrassMats)do
              if M.GrassKind>=0 then GrassMats[K]:=GROUND_MAT_COUNT+M.GrassKind
              else GrassMats[K]:=M.GrassMaterial;
            FGrass.EnqueueTile(Grass,GrassMats,World.Tiles[I].Offset.X+J*0.01,World.Tiles[I].Offset.Z);
          end;
          if M.BuildingMaterial>=0 then begin BuildingBuilder.Append(R.Mesh,M.BuildingMaterial);Continue;end;
          if M.FenceMaterial>=0 then begin FenceBuilder.Append(R.Mesh,M.FenceMaterial);Continue;end;
          if M.GroundMaterial>=0 then begin
            if (M.GrassMaterial>=0)or(M.GrassKind>=0) then FirstGroundTri[J]:=GroundCount[M.CastShadow];
            Inc(GroundCount[M.CastShadow],R.Mesh.TriangleCount);
            if M.CastShadow then CastBuilder.Append(R.Mesh,M.GroundMaterial)
            else Builder.Append(R.Mesh,M.GroundMaterial);
            Continue;
          end;
          Shape:=TShapeNode.Create;
          if BuildingMesh(R.Name) then MarkWorldBuilding(Shape);
          if M.CastShadow then begin
            Shape.X3DName:='DreamCaster_'+R.Name;CastGroup.AddChildren(Shape);
          end else begin Shape.X3DName:='DreamSurface_'+R.Name;Group.AddChildren(Shape);end;
          Shape.Geometry:=TMeshToX3D.CreateGeometry(R.Mesh,R.Solid);
          Mat:=TPhysicalMaterialNode.Create;Mat.BaseColor:=M.Color;
          Mat.Roughness:=M.Roughness;Mat.Metallic:=M.Metallic;
          App:=TAppearanceNode.Create;App.Material:=Mat;App.ShadowCaster:=M.CastShadow;
          Shape.Appearance:=App;
          if R.Name='road_lights' then AttachRoadLights(Shape,R.Mesh);
          if M.Water then begin
            if World.Coastal and HasOcean and (R.Name='ocean') then
              FWater.ApplyOcean(Shape,World,I,OceanHeight,Cancel)
            else FWater.ApplyToShape(Shape);
            SetLength(Values,R.Mesh.VertexCount);
            SetLength(R.MatIds,R.Mesh.VertexCount);SetLength(R.WaterScale,R.Mesh.VertexCount);
            for K:=0 to High(Values)do begin
              Values[K]:=20;R.MatIds[K]:=20;
              if M.WaterScale>=0 then R.WaterScale[K]:=M.WaterScale
              else if R.Name='ocean'then R.WaterScale[K]:=1 else R.WaterScale[K]:=0.015;
            end;
            A:=TFloatVertexAttributeNode.Create;A.NameField:='materialId';A.NumComponents:=1;A.SetValue(Values);
            TIndexedFaceSetNode(Shape.Geometry).FdAttrib.Add(A);
            AttachWaterScale(Shape,R,R.Mesh.VertexCount,World.Tiles[I].Offset.X,World.Tiles[I].Offset.Z,1);
            E:=TEffectNode.Create;E.Language:=slGLSL;
            P:=TEffectPartNode.Create;P.ShaderType:=stFragment;P.Contents:='// Dream World sunlight';E.SetParts([P]);
            E.AddCustomField(TSFVec3f.Create(E,True,'gc_SunDirToward',World.Sun));
            BindSolarDirection(E,TSFVec3f(E.Field('gc_SunDirToward')));ShareEffectProgram(E);App.FdEffects.Add(E);
          end else begin
            if (M.Stone=dsPlain) and (Pos('pier_deck_',LowerCase(R.Name))=1) then begin
              BuildTimberCoordinates(R.Mesh,Values);
              A:=TFloatVertexAttributeNode.Create;A.NameField:='dreamPlank';
              A.NumComponents:=4;A.SetValue(Values);
              TIndexedFaceSetNode(Shape.Geometry).FdAttrib.Add(A);
            end else if M.Stone=dsParapet then begin
              SetLength(Values,R.Mesh.VertexCount*2);
              for K:=0 to R.Mesh.VertexCount-1 do begin
                Values[K*2]:=R.Mesh.VertexAt[K].UV.X;
                Values[K*2+1]:=R.Mesh.VertexAt[K].UV.Y;
              end;
              A:=TFloatVertexAttributeNode.Create;A.NameField:='dreamPanel';
              A.NumComponents:=2;A.SetValue(Values);
              TIndexedFaceSetNode(Shape.Geometry).FdAttrib.Add(A);
            end;
            AttachShadow(App,M,LowerCase(R.Name),M.Stone);
          end;
        end;
        AddGround(Builder,Group,False);
        AddGround(CastBuilder,CastGroup,True);
        SampleComposite:=BuildingBuilder.Finalize;
        try
          if SampleComposite.TriangleCount>0 then begin
            Shape:=BuildBuildingCompositeShape(SampleComposite,World.BuildingAtlas,World.Sun);
            CastGroup.AddChildren(Shape);MarkWorldShadowCaster(Shape);
          end;
        finally SampleComposite.Free;end;
        SampleComposite:=FenceBuilder.Finalize;
        try
          if SampleComposite.TriangleCount>0 then begin
            Shape:=BuildFenceCompositeShape(SampleComposite,World.FenceAtlas,World.Sun);
            CastGroup.AddChildren(Shape);MarkWorldShadowCaster(Shape);
          end;
        finally SampleComposite.Free;end;
      finally FenceBuilder.Free;BuildingBuilder.Free;CastBuilder.Free;Builder.Free;end;
      Mark('geometry_'+IntToStr(I)+'_ms');
      SetLength(ProceduralTrees,World.Tiles[I].Model.TreeCount);
      for J:=0 to World.Tiles[I].Model.TreeCount-1 do begin
        Tr:=World.Tiles[I].Model.Trees[J];
        Tr.X:=Tr.X+World.Tiles[I].Offset.X;Tr.Y:=Tr.Y+World.Tiles[I].Offset.Y;Tr.Z:=Tr.Z+World.Tiles[I].Offset.Z;
        ProceduralTrees[J]:=Tr;
      end;
      FProcedural.AddTile(ProceduralTrees,World.Tiles[I].Offset.X,World.Tiles[I].Offset.Z,nil);
    end;
    Mark('vegetation_ms');
    AddSceneLights(Root,-World.Sun,False);
    FCoastal:=World.Coastal;
    EnableCapeHorizon(FHorizon,World.Id='lighthouse-island');
    if FCoastal then FSky.InternalBackgroundRenderer.InternalRootNode.EnumerateNodes(TImageTextureNode,@PreloadTexture,False);
    Root.EnumerateNodes(TImageTextureNode,@PreloadTexture,False);
    CasterRoot.EnumerateNodes(TImageTextureNode,@PreloadTexture,False);
    Mark('texture_decode_ms');CheckCancelled;
    { Establish the atlas before ground shaders are first compiled. }
    QueueChunks(CasterRoot,FCasterScene);QueueChunks(Root,FScene);
    FSurfaceRoot:=Root;Root:=nil;
    FStaticCasterRoot:=CasterRoot;CasterRoot:=nil;Mark('scene_load_ms');FCancel:=nil;
  finally Margin.Free;ModelGroups.Free;ModelRoots.Free;CasterRoot.Free;Root.Free;end;
end;

destructor TDreamWorldVisual.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ShaderContextClose);
  FShaderWarmup.Free;
  Detach;
  if FScene<>nil then begin
    if FGrass<>nil then FScene.Remove(FGrass);
    if FProcedural<>nil then FScene.Remove(FProcedural);
    if FCasterScene<>nil then FScene.Remove(FCasterScene);
  end;
  if FChunks<>nil then for I:=FChunks.Count-1 downto 0 do TObject(FChunks[I]).Free;
  if FChunkRoots<>nil then for I:=0 to FChunkRoots.Count-1 do TObject(FChunkRoots[I]).Free;
  if FTextureBindings<>nil then for I:=0 to FTextureBindings.Count-1 do TObject(FTextureBindings[I]).Free;
  FChunkTextures.Free;FTextureBindings.Free;FSurfaceRoot.Free;FStaticCasterRoot.Free;FChunkRoots.Free;
  FChunkParents.Free;FCasterChunks.Free;FChunks.Free;FGrass.Free;FProcedural.Free;FCasterScene.Free;
  FreeAndNil(FScene);FreeAndNil(FSky);
  if FWater<>nil then begin FWater.Clear;FWater.Free;end;
  FTimings.Free;inherited;
end;
procedure TDreamWorldVisual.Detach;
begin
  if FParent<>nil then FParent.Remove(FScene);FParent:=nil;
end;
procedure TDreamWorldVisual.AttachTo(Parent:TCastleTransform;Preview:Boolean);
begin
  Detach;FParent:=Parent;FParent.Add(FScene);FScene.Exists:=True;FCasterScene.Exists:=True;
end;
function TDreamWorldVisual.CoastalSky:TCastleBackground;
begin if FCoastal and(FGLStage>1)then Result:=FSky else Result:=nil;end;
function TDreamWorldVisual.Ready:Boolean;
begin Result:=FGLReady;end;
procedure TDreamWorldVisual.ShaderContextClose(Sender:TObject);
begin InvalidatePrograms end;
procedure TDreamWorldVisual.InvalidatePrograms;
begin FShaderStage:=0;FShaderWarmup.Finish end;
function TDreamWorldVisual.WarmPrograms(Viewport:TCastleViewport):Boolean;
var Root:TCastleScene;
begin
  Result:=False;if not FGLReady then Exit;
  if FShaderStage=0 then begin
    FProcedural.PreparePrograms;FGrass.PreparePrograms;Inc(FShaderStage);Exit;
  end;
  if FShaderStage>=3 then Exit(True);
  if FShaderStage=1 then Root:=FScene else Root:=FCasterScene;
  if FShaderWarmup.Step(Viewport,Root,Root,nil)then Inc(FShaderStage);
  Result:=FShaderStage>=3;
  if Result then FShaderWarmup.Finish;
end;
procedure TDreamWorldVisual.PrepareGL(Viewport:TCastleViewport);
var Tick:QWord;I:Integer;Binding:TTextureBinding;Chunk:TCastleScene;ChunkRoot:TX3DRootNode;
begin
  if FGLReady then Exit;Tick:=GetTickCount64;
  { Called once per rendered frame, not Update: a newly visible chunk must
    actually render before the next one can be published. GL stays on main. }
  case FGLStage of
    0:begin
      FScene.Load(FSurfaceRoot,True);FSurfaceRoot:=nil;
      FCasterScene.Load(FStaticCasterRoot,True);FStaticCasterRoot:=nil;
      for I:=0 to FTextureBindings.Count-1 do begin
        Binding:=TTextureBinding(FTextureBindings[I]);Binding.Node.LoadFromImage(Binding.Image,True,Binding.Url);Binding.Image:=nil;Binding.Free;
      end;
      FTextureBindings.Clear;
    end;
    1:begin
      if FCoastal and not FSky.InternalBackgroundRenderer.PrepareTexturesStep(FSkyStep)then Exit;
    end;
    2:begin
      if FUploaded<FChunks.Count then begin
        Chunk:=TCastleScene(FChunks[FUploaded]);
        if Chunk=nil then begin
          Chunk:=TCastleScene.Create(nil);FChunks[FUploaded]:=Chunk;Chunk.Exists:=False;
          Chunk.Collides:=False;Chunk.CastShadows:=False;Chunk.ReceiveShadowVolumes:=False;
          ChunkRoot:=TX3DRootNode(FChunkRoots[FUploaded]);FChunkRoots[FUploaded]:=nil;
          { All indexed meshes are tested on the parent. Only unsupported
            imported shapes need a separate CGE collision tree. }
          Chunk.Pickable:=ChunkRoot.MetadataBoolean['rezvivo.pickModel'];
          Chunk.PreciseCollisions:=Chunk.Pickable;
          Chunk.Load(ChunkRoot,True);
          if WorldGeometryHidden then ApplyMountedVisibility(Chunk);
          FChunkTextures.Clear;FTextureStep:=0;
          Chunk.RootNode.EnumerateNodes(TAbstractTextureNode,@CollectChunkTexture,False);
          { Not mounted yet. Allow the main-thread atlas registry to bind the
            final shader variant before texture preparation on the next frame. }
          Chunk.Exists:=True;FChunkPrimed:=False;Exit;
        end;
        if FTextureStep<FChunkTextures.Count then begin
          { Use CGE's existing texture cache, one image per frame. Scene
            preparation below reuses these resources; nodes own their lifetime. }
          TTextureResources.Prepare(Chunk.RenderOptions,TAbstractTextureNode(FChunkTextures[FTextureStep]));
          Inc(FTextureStep);Exit;
        end;
        if not FChunkPrimed then begin
          Viewport.PrepareResources(Chunk,[]);FChunkPrimed:=True;Exit;
        end;
        TCastleScene(FChunkParents[FUploaded]).Add(Chunk);
        if FChunkParents[FUploaded]=Pointer(FCasterScene) then FCasterChunks.Add(Chunk);
        Chunk.Exists:=True;Inc(FUploaded);Exit;
      end;
      FProcedural.Exists:=True;
    end;
    3:FProcedural.PreparePrograms;
    4:begin FGrass.PreparePrograms;FGrass.Exists:=True end;
    5:FGLReady:=True;
  end;
  FTimings.Add('gl_step_'+IntToStr(FGLStage)+'_ms',GetTickCount64-Tick);
  Inc(FGLStage);
end;
procedure TDreamWorldVisual.RecordRender(Ms:QWord);
begin
  if Ms<=FMaxDrawMs then Exit;FMaxDrawMs:=Ms;
  FMaxDrawChunk:='stage '+IntToStr(FGLStage)+' chunk '+IntToStr(FUploaded);
  if FUploaded>0 then FMaxDrawChunk:=FMaxDrawChunk+' '+TCastleScene(FChunks[FUploaded-1]).RootNode.X3DName;
end;
procedure TDreamWorldVisual.Update(Seconds:Single);
begin FWater.Tick(Seconds);end;
procedure TDreamWorldVisual.RefreshRenderVisibility;
var I:Integer;Chunk:TCastleScene;
begin
  for I:=0 to FChunks.Count-1 do begin
    Chunk:=TCastleScene(FChunks[I]);
    if Chunk<>nil then ApplyMountedVisibility(Chunk);
  end;
end;
procedure TDreamWorldVisual.AppendShadowCasters(List:TCastleTransformList);
var I:Integer;
begin
  for I:=0 to FCasterChunks.Count-1 do
    if TCastleScene(FCasterChunks[I]).Exists then List.Add(TCastleScene(FCasterChunks[I]));
  if FProcedural.Exists then List.Add(FProcedural);
end;
procedure TDreamWorldVisual.AppendReflectionSurfaces(List:TCastleTransformList);
var I:Integer;Chunk:TCastleScene;
begin
  for I:=0 to FChunks.Count-1 do begin
    Chunk:=TCastleScene(FChunks[I]);
    if (Chunk<>nil) and Chunk.Exists and (List.IndexOf(Chunk)<0) then List.Add(Chunk);
  end;
end;
function TDreamWorldVisual.Diagnostics:TJSONObject;
begin Result:=TJSONObject.Create(['visual_id',FSerial,'grass',FGrass.DiagString,'trees',FProcedural.Diagnostics,
  'model_files',FModelFiles,'model_instances',FModelInstances,'chunks',FChunks.Count,'uploaded',FUploaded,'ready',Ready,'max_draw_ms',Int64(FMaxDrawMs),'max_draw_chunk',FMaxDrawChunk]);Result.Add('load_timings',FTimings.Clone);end;
end.

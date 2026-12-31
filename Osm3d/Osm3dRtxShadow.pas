unit Osm3dRtxShadow;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}
interface
uses CastleShaderPreparation, Classes, SysUtils, Dynlibs, Generics.Collections, CastleVectors, CastleBoxes,
  CastleTriangles, CastleShapes, CastleTransform, TreeRenderer, TreeModel, Osm3dTreeShadows,
  fpjson, X3DNodes, Osm3dRtxFence, Osm3dRtxFoliage, Osm3dRtxGroundBatch{$ifndef OpenGLES}, CastleTimeUtils, Osm3dRtxDynamic, Osm3dGpuTimer, Osm3dRtxParked{$endif};
const
  RTX_SCREEN_MAX_RAY_DISTANCE = 1000000;
type
  TRtxCard = TRtxMaskPlane;
  TRtxSolarTree = record
    Center:TVector3;
    Width,Height,Phase:Single;
    RootY:Single; { Physical foot in the same local space as Center. }
    Layer:array[0..3] of Integer;
  end;
  TRtxZone = packed record Origin,DU,DV,Ray:TVector4; end;
  TRtxZones = array[0..3] of TRtxZone;
  TRtxSurface=TRtxMeshSurface;
  TRtxReflectionCamera=packed record
    InverseProjection,InverseView:TMatrix4;
    Sun,Horizon,Zenith,DepthRange:TVector4;
  end;
  TRtxDrawReflectors=procedure(const Params:TRenderParams) of object;
  TRtxReflectionPreflight=function(const Params:TRenderParams):Boolean of object;
  TRtxStats = packed record
    SceneID,Triangles,Cards,Bytes,Frames,Builds:QWord;
    TraceMS,BuildMS:Double;
  end;
  TRtxProjection = record
    Layer:Integer;
    Origin,U,V:TVector3;
    Used:QWord;
  end;
  TRtxMeshIdentity = record
    Revision,Token:QWord;
    Transform:TMatrix4;
    Origin:TVector3;
  end;
  TRtxShapeFilter = function(const Shape:TShape):Boolean of object;
  { Optional ray-query backend. Static world snapshots are collected in bounded
    steps; screen mode adds posed riders on the GPU. The atlas mode can use
    raster fallback while warming up; the exclusive screen mode cannot. }
  TRtxShadow = class(TTreeShadowSink)
  private
    FLibrary:TLibHandle;
    FContext:Pointer;
    FInitialized,FStandaloneRaster:Boolean;
    FScreenProgramsPrepared,FReflectionProgramPrepared:Boolean;
    FStandaloneAlpha:Cardinal;
    FCreate:function(Shader:PWideChar;Size,AlphaSize,Layers:Cardinal):Pointer;cdecl;
    FDestroy:procedure(Context:Pointer);cdecl;
    FErrorText:function:PChar;cdecl;
    FDeviceName:function(Context:Pointer):PChar;cdecl;
    FAlphaTexture,FOutputTexture:function(Context:Pointer):Cardinal;cdecl;
    FImageWrite:function(Context:Pointer;Image:Cardinal):LongInt;cdecl;
    FSceneBegin:function(Context:Pointer;ReuseStatic:LongInt):LongInt;cdecl;
    FMeshBegin:function(Context:Pointer;Capacity,UVCapacity,GroundCapacity:Cardinal):LongInt;cdecl;
    FMeshBeginIdentity:function(Context:Pointer;Capacity,UVCapacity,GroundCapacity:Cardinal;Identity:QWord):LongInt;cdecl;
    FTryMeshBegin:function(Context:Pointer;Capacity,UVCapacity,GroundCapacity:Cardinal;Identity:QWord):LongInt;cdecl;
    FMeshReuse:function(Context:Pointer;Identity:QWord):LongInt;cdecl;
    FMeshEnd:function(Context:Pointer):LongInt;cdecl;
    FParkedModel:function(Context:Pointer;Model,Capacity:Cardinal):LongInt;cdecl;
    FParkedPlace:function(Context:Pointer;Model:Cardinal;Matrix,Tone:Pointer):LongInt;cdecl;
    {$ifndef OpenGLES}
    FParkedVisibility:procedure(Context:Pointer;Distance:Single);cdecl;
    FScreenParkedDistance:Single;
    FWorldVisibility:procedure(Context:Pointer;Mask:Cardinal);cdecl;
    FBeginBuildingRange:function(Context:Pointer):LongInt;cdecl;
    FBuildingPart:Boolean;
    FScreenWorldMask:Cardinal;
    FBuiltParkedHidden:Boolean;
    FParkedTile:TRtxParkedTile;
    FParkedPaint:Boolean;
    {$endif}
    FSceneChunk:function(Context:Pointer;Vertices:Pointer;Triangles:Cardinal;Surfaces:Pointer):LongInt;cdecl;
    FSceneCommit:function(Context:Pointer;Cards:Pointer;Count:Cardinal;ID:QWord):LongInt;cdecl;
    FCacheStat:function(Context:Pointer;Field:Cardinal):QWord;cdecl;
    FReflectionSize:function(Context:Pointer;Shader:PWideChar;W,H:Cardinal):LongInt;cdecl;
    FReflectionTexture:function(Context:Pointer;Index:LongInt):Cardinal;cdecl;
    FReflect:function(Context:Pointer;Camera:Pointer;Scene:QWord):LongInt;cdecl;
    FReflectionMS:function(Context:Pointer):Double;cdecl;
    FScreenSize:function(Context:Pointer;Shader:PWideChar;W,H:Cardinal):LongInt;cdecl;
    FScreenTexture:function(Context:Pointer;Index:LongInt):Cardinal;cdecl;
    FScreenReuseTexture:function(Context:Pointer):Cardinal;cdecl;
    FScreenTrace:function(Context:Pointer;Camera:Pointer;Scene:QWord):LongInt;cdecl;
    FScreenMS:function(Context:Pointer):Double;cdecl;
    FScreenBytes:function(Context:Pointer):QWord;cdecl;
    FDynamicBuffer:function(Context:Pointer;Triangles:Cardinal):Cardinal;cdecl;
    FDynamicBufferIndexed:function(Context:Pointer;Triangles,Vertices:Cardinal;Topology:QWord;
      out IndexBuffer,IndicesDirty:Cardinal):Cardinal;cdecl;
    FDynamicActors:function(Context,Actors:Pointer;Count:Cardinal):LongInt;cdecl;
    FDynamicActorRevisions:function(Context,Revisions:Pointer;Count:Cardinal):LongInt;cdecl;
    FDynamicStat:function(Context:Pointer;Field:Cardinal):QWord;cdecl;
    FStageMS:function(Context:Pointer;Stage:Cardinal):Double;cdecl;
    FDiagnostic:function(Context:Pointer;Field:Cardinal):QWord;cdecl;
    FDynamicCasters:TCastleTransformList;
    {$ifndef OpenGLES}FDynamicMeshes:TRtxDynamicMeshes;{$endif}
    {$ifndef OpenGLES}
    FStageTimers:array[0..3]of TAsyncGpuTimer;
    FStageGpuMS:array[0..3]of Double;
    FStageDiagnostics:Boolean;
    {$endif}
    FScreenComposite:Cardinal;
    FScreenStrengthUniform:Integer;
    FEmissionComposite:array[Boolean] of Cardinal;
    FEmissionStrength:array[Boolean] of Integer;
    FEmissionFrames,FMultisampleEmissionFrames:QWord;
    FScreenStrength:Single;
    FScreenFilter:Integer;
    FScreenCamera:TRtxReflectionCamera;
    FScreenReuseActive:Boolean;
    FScreenRevision,FScreenLastScene:QWord;
    FScreenLastSun:TVector3;
    FScreenLastFilter:Integer;
    FScreenLastSunRadius:Single;
    FScreenLastRayCount:Integer;
    FReflectionRanges:TVector3;
    FTrace:function(Context:Pointer;Zones:Pointer;SceneID:QWord):LongInt;cdecl;
    FReadStats:function(Context:Pointer;Stats:Pointer):LongInt;cdecl;
    FFrameWaits:function(Context:Pointer):QWord;cdecl;
    FGroundTriangles:function(Context:Pointer):Cardinal;cdecl;
    FSlots:specialize TDictionary<string,TRtxProjection>;
    FMeshIdentities:specialize TDictionary<QWord,TRtxMeshIdentity>;
    FMeshIdentitySerial,FCurrentMeshIdentity:QWord;
    FEarlyMeshReuse,FFixedLodSnapshots:Boolean;
    FActiveLayers,FBuildLayers:array[0..1023]of Boolean;
    { Per-collection shortcuts for the 3 maturity bands and 4 azimuths.
      Zero denotes an unseen projection. Layer zero is valid. }
    FTreeLayer:array[TTreeSpecies,0..11] of Word;
    FBuildSeason:Single;
    FVertices:array of TVector3;
    FSurfaces:array of TRtxSurface;
    FGroundColors:array of TVector4;
    FReuseStatic,FMeshOpen,FMeshReserving:Boolean;
    FReservedFaces,FReservedUV,FReservedGround:Cardinal;
    FCollectedTriangles,FPeakCollectionBytes:QWord;
    FSurfaceColor:TVector3;
    FShapeIFS:TIndexedFaceSetNode;
    FGroundShape:Boolean;
    FCompositeIndex:Integer;
    FCompositeOwner:Pointer;
    FBldUV,FBldMat,FBldInfo:TFloatVertexAttributeNode;
    FFacadeTrim:Boolean;
    FBuildingAtlas,FBuildBuildingAtlas:TAbstractTextureNode;
    FBuildingGrid:TVector2;
    FUploadedAtlas,FRgbaCopyProgram:Cardinal;
    FReflectionFBO:Cardinal;
    FReflectionWidth,FReflectionHeight:Integer;
    FReflections:Boolean;
    { Scope of the snapshot being collected, or of the most recent one.
      The switch for tracing and receiver draws stays independent. }
    FBuildReflections:Boolean;
    FReflectionExpansions:QWord;
    FReflectionPreflight:TRtxReflectionPreflight;
    FScreenShadows,FSolarCards,FPrewarming:Boolean;
    FReflectionOnly,FReflectionSubmitted,FReflectionDeclined:Boolean;
    FReflectionIdleUpdates:QWord;
    {$ifndef OpenGLES}
    FCollectionPaused:Boolean;
    FPausedUpdates:QWord;
    {$endif}
    FScreenFBO:Cardinal;
    FScreenError:string;
    FScreenFrames:QWord;
    FScreenWidth,FScreenHeight:Integer;
    FReflectionError:string;
    FReflectionFrames,FTraceFallbacks,FReflectionDrops:QWord;
    FDebugReflections:Boolean;
    FDebugReceivers,FDebugHits,FDebugHorizontalReceivers,FDebugHorizontalHits:Integer;
    FDebugTracedReflections,FDebugCachedReflections:Integer;
    FCards,FFenceCards:TRtxMaskPlanes;
    FFenceCount,FFenceSource,FFenceSkipped:Integer;
    FSprayCount,FSpraySkipped,FActiveSprays,FActiveSpraySkipped:Integer;
    FSprayMasks:TSprayMasks;
    FSprayDirty:Boolean;
    FActiveFences,FActiveSkipped:Integer;
    FFenceRevision:QWord;
    FFenceOrigin:TVector3;
    FFenceValid,FFenceMasksReady:Boolean;
    FSolarTrees:array of TRtxSolarTree;
    FSolarCount,FSolarCursor:Integer;
    FCachedTreeKey,FBuildTreeKey:QWord;
    FRelight,FHaveSolarTrees,FTraceCollections:Boolean;
    FRelightCount,FLastLightChange:QWord;
    FRequestedSun:TVector3;
    FSolarRight:TVector3;
    FSolarAngle:Single;
    FVertexCount,FCardCount,FSource,FShape,FCell,FEntry,FAtlasSize:Integer;
    FBuildOrigin,FActiveOrigin,FLastFocus,FActiveFocus,FSun,FActiveSun,FSide,FUp:TVector3;
    FPrefetchOffset:TVector3;
    FRevision,FBuildID,FSubmittedID:QWord;
    FCollectionSerial,FIncompleteRestarts:QWord;
    FRasterRevision,FGeometryRevision,FRasterChanges,FGeometryChanges:QWord;
    FActiveRevision:QWord;
    FActiveSceneID:QWord;
    FObservedTrees,FBuildTrees,FActiveTrees:QWord;
    FDeferredTrees,FActiveDeferredTrees:Integer;
    FBuildNear:Integer;
    FCollecting,FWaiting,FFailed,FActive:Boolean;
    FOwnCpuPoseConsumer:Boolean;
    FError,FDevice:string;
    FStats:TRtxStats;
    FTransform:TMatrix4;
    FHalfExtent:Single;
    {$ifndef OpenGLES}
    FSliceStart:TTimerResult;
    FSliceSeconds:Double;
    FBuildingYields,FGroundYields:QWord;
    {$endif}
    FBakesThisStep,FBakedTrees,FReusedProjections:Integer;
    FFramebuffer,FVAO,FDepthProgram,FCopyProgram:Cardinal;
    FRasterComparison,FBuiltRasterComparison:Boolean;
    FCardVAO,FCardBuffer,FCardProgram:Cardinal;
    FRasterCards:Integer;
    FLastZones:TRtxZones;
    {$ifndef OpenGLES}
    procedure BeginStage(Index:Integer);
    procedure EndStage(Index:Integer);
    procedure Initialize(Size:Integer);
    procedure OrientSolarTree(Index:Integer);
    procedure PreparePrograms;
    procedure Release;
    procedure Fail(const Msg:string);
    procedure AddTriangle(Shape:TObject;const Triangle,Normal:TTriangle3;
      const TexCoord:TTriangle4;const Face:TFaceIndex);
    procedure AddFurnitureTriangle(Shape:TObject;const Triangle,Normal:TTriangle3;
      const TexCoord:TTriangle4;const Face:TFaceIndex);
    procedure RequireChunk;
    procedure FlushChunk;
    function PrepareParkedModels:Boolean;
    procedure PlaceParkedModels(const SceneMatrix:TMatrix4);
    function FilterParkedPlacements:Boolean;
    function FilterWorldLayers:Boolean;
    function VisibleWorldMask:Cardinal;
    function ParkedVisibilityDistance:Single;
    procedure PublishBuildingAtlas;
    function CollectComposite(const FurnitureUV:TTextureCoordinateNode):Boolean;
    procedure CopyLOD(const Layer:Integer;Texture:Cardinal;Source:Integer;
      Seasonal,Fruit:Boolean;Leaf,FruitAmount:Single);
    procedure AppendCard(const P:TRtxProjection;const Position:TVector3;Phase:Single);
    procedure UploadCards;
    procedure UploadFenceMasks;
    function AllocateLayer:Integer;
    function AlphaTexture:Cardinal;
    procedure SetCpuPoseConsumer(Needed:Boolean);
    {$endif}
    procedure SetReflections(Value:Boolean);
    procedure SetScreenShadows(Value:Boolean);
    function GetScreenReady:Boolean;
    function GetReflectionsReady:Boolean;
    function ScreenSunRadius:Single;
    function ScreenRayCount:Integer;
  public
    constructor Create;
    destructor Destroy;override;
    function TryIdleReflectionFrame(Screen:Boolean;Size:Integer):Boolean;
    procedure Prepare(const Casters:TCastleTransformList;Revision:QWord;
      const Focus,Sun:TVector3;Size:Integer;HalfExtent:Single;Accept:TRtxShapeFilter);
    function Intersects(const Box:TBox3D):Boolean;override;
    function AddTree(const Instance:TreeModel.TTreeInstance;const Profile:TTreeParams;
      const Position:TVector3;Shared:TTreeRenderer):Boolean;override;
    function TimeAvailable:Boolean;override;
    procedure DeferTrees(Count:Integer);override;
    function Trace(const Zones:TRtxZones):Boolean;
    procedure CopyDepth;
    procedure DrawCachedRaster(Zone:Integer);
    procedure Snapshot(const J:TJSONObject);
    procedure DiagnosticDepth(const J:TJSONObject);
    function ScreenImage(Index:Integer):Cardinal;
    { Last reflection capture, for explicit diagnostics only. No readback or
      state changes: 0 normal/mask, 1 surface depth, 2 reflected radiance. }
    function ReflectionImage(Index:Integer):Cardinal;
    procedure RenderReflections(const Params:TRenderParams;Draw:TRtxDrawReflectors);
    procedure RenderScreenShadows(const Params:TRenderParams;Draw:TRtxDrawReflectors);
    procedure CompositeScreenShadows;
    {$ifndef OpenGLES}
    function PreferSharedPoseRanges(Previous:Boolean):Boolean;
    {$endif}
    procedure SuspendCasters;
    procedure SetDynamicCasters(const Casters:TCastleTransformList);
    { The active screen pass traces toward ToSun; its caster volume extends
      in the opposite direction. False means that callers must not cull. }
    function TryGetScreenCasterRay(out ToSun:TVector3;
      out MaxRayDistance,ConeTangent:Single):Boolean;
    property ScreenStrength:Single read FScreenStrength write FScreenStrength;
    property ScreenFilter:Integer read FScreenFilter write FScreenFilter;
    property Origin:TVector3 read FActiveOrigin;
    property Ready:Boolean read FActive;
    property Failed:Boolean read FFailed;
    property FailureReason:string read FError;
    property ScreenFrames:QWord read FScreenFrames;
    property ReflectionOnly:Boolean read FReflectionOnly write FReflectionOnly;
    property ReflectionSubmitted:Boolean read FReflectionSubmitted;
    property RasterComparison:Boolean read FRasterComparison write FRasterComparison;
    property Reflections:Boolean read FReflections write SetReflections;
    property ReflectionsReady:Boolean read GetReflectionsReady;
    property ReflectionPreflight:TRtxReflectionPreflight read FReflectionPreflight write FReflectionPreflight;
    property Prewarming:Boolean read FPrewarming write FPrewarming;
    property ScreenShadows:Boolean read FScreenShadows write SetScreenShadows;
    property ScreenReady:Boolean read GetScreenReady;
    property ScreenReuseActive:Boolean read FScreenReuseActive write FScreenReuseActive;
    property ScreenRevision:QWord read FScreenRevision;
    property DynamicCasters:TCastleTransformList read FDynamicCasters;
    { Camera-depth ranges: live far, refreshed slab near/far. X=0 disables. }
    property ReflectionRanges:TVector3 read FReflectionRanges write FReflectionRanges;
    property DebugReflections:Boolean read FDebugReflections write FDebugReflections;
    property PrefetchOffset:TVector3 read FPrefetchOffset write FPrefetchOffset;
  end;
implementation

{$ifdef OpenGLES}
{$I Osm3dRtxUnavailable.inc}
{$else}
uses Math, Osm3dFencePatterns, SceneDaylight, Osm3dSceneLighting, Osm3dWorldVisibility, {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif}, CastleLog, CastleScene, CastleSceneCore,
  CastleUriUtils, TreeMath, TreeLOD, TreeSeason,
  Osm3dRoadFurniture, Osm3dManholeData, Osm3dStudioSettings, Osm3dRenderInstanced, Osm3dRtxMaterials, Osm3dVehicleMaterial,
  CastleRenderContext, CastleRectangles, CastleRenderOptions, X3DFields,
  CastleInternalRenderer, CastleRendererInternalShader, Osm3dSceneMaterials, Osm3dGroundComposite, Osm3dRtxScreenState,
  Osm3dRawGLScope, Osm3dArchitecture, Osm3dFacadeBake;
const
  ALPHA_SIZE=256;
  ALPHA_LAYERS=1024;
  FIRST_SPRAY_LAYER=ALPHA_LAYERS-RtxFenceLayers-RtxSprayLayers;
  GL_FRAMEBUFFER_SRGB_RTX=$8DB9;
  CARD_COVERAGE_GLSL = 'float threshold(vec2 uv,float phase){vec2 p=floor(uv*256.)+phase*vec2(971.,613.);return max(.003,fract(sin(dot(p,vec2(12.9898,78.233)))*43758.5453));}';
type
  { Share the world's CGE/raw-GL ownership; only RTX-specific state is extra. }
  TGLState = record
    Core:TOsmRawGLScope;
    ScreenEmission:Boolean;
    TextureArray:GLint;
    ClearColor:array[0..3]of GLfloat;
    DepthRange:array[0..1]of GLdouble;
    SRGB:GLBoolean;
  end;
procedure SaveGL(out S:TGLState;TextureCount:Integer=1);
begin
  S.Core.Capture(TextureCount);
  glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY,@S.TextureArray);
  glGetFloatv(GL_COLOR_CLEAR_VALUE,@S.ClearColor[0]);glGetDoublev(GL_DEPTH_RANGE,@S.DepthRange[0]);
  S.SRGB:=glIsEnabled(GL_FRAMEBUFFER_SRGB_RTX);
  S.ScreenEmission:=RenderContext.ScreenEmissionTarget;
  RenderContext.ScreenEmissionTarget:=False; { Reflection normals and masks use their own alpha. }
end;
procedure RestoreGL(var S:TGLState);
begin
  RenderContext.ScreenEmissionTarget:=S.ScreenEmission;
  S.Core.Restore;
  glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D_ARRAY,S.TextureArray);glActiveTexture(S.Core.Active);
  glDepthRange(S.DepthRange[0],S.DepthRange[1]);
  glClearColor(S.ClearColor[0],S.ClearColor[1],S.ClearColor[2],S.ClearColor[3]);
  if S.SRGB=GL_TRUE then glEnable(GL_FRAMEBUFFER_SRGB_RTX) else glDisable(GL_FRAMEBUFFER_SRGB_RTX);
end;
function ProgramFor(const Fragment:string;const Vertex:string='#version 330'#10'out vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);uv=p;gl_Position=vec4(p*2.-1.,0,1);}'):Cardinal;
var V,F:Cardinal;OK,L:GLint;P:PChar;Log:string;
  function Shader(Kind:GLenum;const Source:string):Cardinal;
  begin
    Result:=glCreateShader(Kind);P:=PChar(Source);glShaderSource(Result,1,@P,nil);ShaderCompilationRequested('Osm3dRtxShadow');glCompileShader(Result);glGetShaderiv(Result,GL_COMPILE_STATUS,@OK);
    if OK=0 then begin glGetShaderiv(Result,GL_INFO_LOG_LENGTH,@L);SetLength(Log,Max(1,L));glGetShaderInfoLog(Result,L,nil,PChar(Log));glDeleteShader(Result);raise Exception.Create(Log);end;
  end;
begin
  V:=Shader(GL_VERTEX_SHADER,Vertex);F:=0;Result:=0;
  try
    F:=Shader(GL_FRAGMENT_SHADER,Fragment);Result:=glCreateProgram();glAttachShader(Result,V);glAttachShader(Result,F);ShaderLinkRequested('Osm3dRtxShadow');glLinkProgram(Result);
    glGetProgramiv(Result,GL_LINK_STATUS,@OK);if OK=0 then begin glDeleteProgram(Result);Result:=0;raise Exception.Create('RTX copy shader link failed');end;
  finally glDeleteShader(V);if F<>0 then glDeleteShader(F);end;
end;
function TRtxShadow.PreferSharedPoseRanges(Previous:Boolean):Boolean;
const
  { Roughly ten to twelve detailed riders. Count posed mesh ranges from
    the last collection, irrespective of how we drew them. Counting casters
    would include off-camera bikes, parked cars and rigid props. A small
    batch costs more to export than to draw directly. Keep separate water
    marks so a single LOD or one rider at the frustum edge cannot toggle
    both paths repeatedly. No extra scene traversal or GPU readback. }
  LeaveBatch=216;
  EnterBatch=288;
begin
  if Previous then Result:=FDynamicMeshes.InstancePosed>=LeaveBatch
  else Result:=FDynamicMeshes.InstancePosed>=EnterBatch;
end;

constructor TRtxShadow.Create;
var I:Integer;
begin
  inherited;FSlots:=specialize TDictionary<string,TRtxProjection>.Create;
  FMeshIdentities:=specialize TDictionary<QWord,TRtxMeshIdentity>.Create;
  FTraceCollections:=GetEnvironmentVariable('REZVIVO_TRACE_COLLECTION')='1';
  FEarlyMeshReuse:=GetEnvironmentVariable('REZVIVO_RTX_EARLY_MESH_REUSE')<>'0';
  FFixedLodSnapshots:=GetEnvironmentVariable('REZVIVO_RTX_FIXED_LOD_SNAPSHOT')<>'0';
  FStageDiagnostics:=GetEnvironmentVariable('REZVIVO_RENDER_DIAGNOSTICS')='1';
  if FStageDiagnostics then for I:=0 to High(FStageTimers) do FStageTimers[I]:=TAsyncGpuTimer.Create;
  FDynamicCasters:=TCastleTransformList.Create(False);FDynamicMeshes:=TRtxDynamicMeshes.Create;FScreenStrength:=1;FScreenFilter:=16;
end;
procedure TRtxShadow.SuspendCasters;
begin
  { Keep the static acceleration structure and the compiled pipelines. The
    actors are borrowed and may have left the scene before the next Prepare. }
  FDynamicCasters.Clear;
  FReflectionSubmitted:=False;FReflectionDeclined:=False;
  SetCpuPoseConsumer(False);
end;
procedure TRtxShadow.SetDynamicCasters(const Casters:TCastleTransformList);
var I:Integer;
begin
  FDynamicCasters.Clear;
  if Casters<>nil then for I:=0 to Casters.Count-1 do FDynamicCasters.Add(Casters[I]);
end;
procedure TRtxShadow.SetReflections(Value:Boolean);
begin
  if FReflections=Value then Exit;
  FReflections:=Value;FReflectionError:='';FReflectionDeclined:=False;
end;
procedure TRtxShadow.SetCpuPoseConsumer(Needed:Boolean);
begin
  if FOwnCpuPoseConsumer=Needed then Exit;
  if Needed then Inc(CpuAnimationPoseConsumers)else Dec(CpuAnimationPoseConsumers);
  FOwnCpuPoseConsumer:=Needed;
end;
procedure TRtxShadow.SetScreenShadows(Value:Boolean);
begin
  if FScreenShadows=Value then Exit;
  { The legacy ray-to-depth image is only a 1x1 placeholder in screen mode.
    Recreate on an explicit backend switch, never during ordinary frames. }
  if FInitialized then Release;
  FScreenShadows:=Value;FScreenError:='';FFailed:=False;FError:='';
  SetCpuPoseConsumer(Value and not FRasterComparison and not FReflectionOnly);
  ClearRtxScreenShadow;
end;
function TRtxShadow.GetScreenReady:Boolean;
begin Result:=FScreenShadows and FActive and not FFailed and not FStandaloneRaster and (FScreenError='');end;
function TRtxShadow.GetReflectionsReady:Boolean;
begin Result:=FReflections and FActive and not FFailed and not FStandaloneRaster and (FReflectionError='');end;
function TRtxShadow.ScreenSunRadius:Single;
begin
  if RtxScreenSunRadiusOverride>=0 then Exit(RtxScreenSunRadiusOverride);
  { Keep the soft preset near the apparent solar half-angle. A wider
    cone erases the gaps between branches and noise dominates the penumbra
    with two rays. Hard and intermediate options remain distinct. }
  case FScreenFilter of
    1: Result:=0;
    4: Result:=0.165;
  else
    Result:=0.265;
  end;
end;
function TRtxShadow.ScreenRayCount:Integer;
begin
  if ScreenSunRadius<=0 then Exit(1);
  if RtxScreenSamplesOverride>0 then Exit(EnsureRange(RtxScreenSamplesOverride,2,8));
  Result:=2; { Neighbouring disk samples are reconstructed spatially. }
end;
destructor TRtxShadow.Destroy;
var I:Integer;
begin
  SetCpuPoseConsumer(False);
  Release;for I:=0 to High(FStageTimers) do FStageTimers[I].Free;
  FDynamicMeshes.Free;FDynamicCasters.Free;FSlots.Free;FMeshIdentities.Free;inherited;end;
procedure TRtxShadow.BeginStage(Index:Integer);
var NS:QWord;
begin
  if not FStageDiagnostics then Exit;
  while FStageTimers[Index].ReadSample(NS) do FStageGpuMS[Index]:=NS/1000000;
  FStageTimers[Index].BeginSample;
end;
procedure TRtxShadow.EndStage(Index:Integer);
begin if FStageDiagnostics then FStageTimers[Index].EndSample;end;
procedure TRtxShadow.Fail(const Msg:string);
begin
  Release;
  FError:=Msg;FFailed:=True;FActive:=False;FCollecting:=False;FWaiting:=False;
  { A failed backend no longer consumes CPU poses. Keeping its registration
    alive forced every distant actor back through the CPU evaluator even
    though no RTX depth/mesh pass could use the result. }
  SetCpuPoseConsumer(False);
  FVertices:=nil;FCards:=nil;
  if FScreenShadows then WritelnLog('RTX','Screen shadows unavailable: '+Msg)
  else WritelnLog('RTX','Falling back to raster shadows: '+Msg);
end;
procedure TRtxShadow.Initialize(Size:Integer);
var Version:function:Cardinal;cdecl;Shader:UnicodeString;OldTexture:GLint;I:Integer;C:TVector3;
  function Proc(const Name:string):Pointer;
  begin Result:=GetProcedureAddress(FLibrary,Name);if Result=nil then raise Exception.Create('Missing RTX entry point '+Name);end;
begin
  SetLength(FGroundColors,GROUND_MAT_COUNT);
  for I:=0 to High(FGroundColors) do begin
    C:=GROUND_MATERIALS[I].FallbackColor;
    FGroundColors[I]:=Vector4(Power(C.X,2.2),Power(C.Y,2.2),Power(C.Z,2.2),0);
  end;
  FStandaloneRaster:=FRasterComparison;FBuiltRasterComparison:=FRasterComparison;
  if not FStandaloneRaster then begin
  FLibrary:=LoadLibrary(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+'rezvivo_rtx.dll');
  if FLibrary=NilHandle then raise Exception.Create('Optional rezvivo_rtx.dll is not installed');
  Pointer(Version):=Proc('rzrt_version');if Version()<>11 then raise Exception.Create('Incompatible RTX bridge');
  FSolarCards:=GetEnvironmentVariable('REZVIVO_CACHED_TREE_LIGHT')<>'0';
  Pointer(FFrameWaits):=Proc('rzrt_frame_waits');Pointer(FGroundTriangles):=Proc('rzrt_ground_triangles');
  Pointer(FCreate):=Proc('rzrt_create');Pointer(FDestroy):=Proc('rzrt_destroy');Pointer(FErrorText):=Proc('rzrt_error');Pointer(FDeviceName):=Proc('rzrt_device');
  Pointer(FAlphaTexture):=Proc('rzrt_alpha');Pointer(FOutputTexture):=Proc('rzrt_output');Pointer(FTrace):=Proc('rzrt_trace');Pointer(FReadStats):=Proc('rzrt_stats');
  Pointer(FImageWrite):=Proc('rzrt_image_write');
  Pointer(FSceneBegin):=Proc('rzrt_scene_begin');Pointer(FSceneChunk):=Proc('rzrt_scene_chunk');
  Pointer(FMeshBegin):=Proc('rzrt_mesh_begin');Pointer(FMeshEnd):=Proc('rzrt_mesh_end');
  Pointer(FMeshBeginIdentity):=Proc('rzrt_mesh_begin_identity');Pointer(FMeshReuse):=Proc('rzrt_mesh_reuse');
  Pointer(FTryMeshBegin):=GetProcedureAddress(FLibrary,'rzrt_try_mesh_begin');
  { The extension is additive to ABI 11. Older optional bridges still render
    the original tile geometry, including every parked vehicle. }
  if GetEnvironmentVariable('REZVIVO_RTX_PARKED_INSTANCES')<>'0' then begin
    Pointer(FParkedModel):=GetProcedureAddress(FLibrary,'rzrt_parked_model');
    Pointer(FParkedPlace):=GetProcedureAddress(FLibrary,'rzrt_parked_place');
    Pointer(FParkedVisibility):=GetProcedureAddress(FLibrary,'rzrt_parked_visibility');
  end;
  Pointer(FWorldVisibility):=GetProcedureAddress(FLibrary,'rzrt_world_visibility');
  Pointer(FBeginBuildingRange):=GetProcedureAddress(FLibrary,'rzrt_begin_building_range');
  Pointer(FSceneCommit):=Proc('rzrt_scene_commit');Pointer(FCacheStat):=Proc('rzrt_cache_stat');
  Pointer(FReflectionSize):=Proc('rzrt_reflection_size');
  Pointer(FReflectionTexture):=Proc('rzrt_reflection_texture');Pointer(FReflect):=Proc('rzrt_reflect');Pointer(FReflectionMS):=Proc('rzrt_reflection_ms');
  Pointer(FScreenSize):=Proc('rzrt_screen_size');Pointer(FScreenTexture):=Proc('rzrt_screen_texture');
  Pointer(FScreenReuseTexture):=Proc('rzrt_screen_reuse_texture');
  Pointer(FScreenTrace):=Proc('rzrt_screen_trace');Pointer(FScreenMS):=Proc('rzrt_screen_ms');Pointer(FScreenBytes):=Proc('rzrt_screen_bytes');
  Pointer(FDynamicBuffer):=Proc('rzrt_dynamic_buffer');Pointer(FDynamicStat):=Proc('rzrt_dynamic_stat');
  Pointer(FDynamicBufferIndexed):=Proc('rzrt_dynamic_buffer_indexed');
  Pointer(FDynamicActors):=Proc('rzrt_dynamic_actors');
  Pointer(FDynamicActorRevisions):=Proc('rzrt_dynamic_actor_revisions');
  Pointer(FStageMS):=Proc('rzrt_stage_ms');Pointer(FDiagnostic):=Proc('rzrt_diagnostic');
  Shader:=UTF8Decode(UriToFilenameSafe('castle-data:/shaders/rtx/shadow.spv'));
  ShaderPipelineCreationRequested('RTX shadow pipeline',1);
  FContext:=FCreate(PWideChar(Shader),Size,ALPHA_SIZE,ALPHA_LAYERS);
  if FContext=nil then raise Exception.Create(string(FErrorText()));
  if Assigned(FParkedVisibility) then FParkedVisibility(FContext,ParkedVisibilityDistance);
  FDevice:=string(FDeviceName(FContext));
  end else begin
    { The silhouette cache is useful without ray-tracing hardware, too. This
      path neither loads the Vulkan DLL nor builds an acceleration structure. }
    glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY,@OldTexture);
    try
      glGenTextures(1,@FStandaloneAlpha);glBindTexture(GL_TEXTURE_2D_ARRAY,FStandaloneAlpha);
      glTexImage3D(GL_TEXTURE_2D_ARRAY,0,GL_R8,ALPHA_SIZE,ALPHA_SIZE,ALPHA_LAYERS,0,GL_RED,GL_UNSIGNED_BYTE,nil);
      glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_MIN_FILTER,GL_NEAREST);glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
      glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
      if glGetError()<>GL_NO_ERROR then raise Exception.Create('Cannot allocate the tree projection cache');
    finally glBindTexture(GL_TEXTURE_2D_ARRAY,OldTexture);end;
    FDevice:='OpenGL (cached silhouettes)';
  end;
  FAtlasSize:=Size;FInitialized:=True;
  glGenFramebuffers(1,@FFramebuffer);glGenVertexArrays(1,@FVAO);
  FDepthProgram:=ProgramFor('#version 330'#10'uniform sampler2D source;void main(){gl_FragDepth=texelFetch(source,ivec2(gl_FragCoord.xy),0).r;}');
  FCopyProgram:=ProgramFor('#version 330'#10'in vec2 uv;out vec4 color;uniform sampler2DArray source;uniform int layer,seasonal,fruit,coverage;uniform float leaf,fruitAmount;'#10+
    { Reconstruct the gaps that disappear when a LOD averages several trees.
      This runs once per cached projection, before sun filtering. The field
      is attached to each projection, independent of frame and viewer.
      Subtracting the four neighbouring values reduces regional density
      drift. Keep bare wood, legacy layers and non-RTX copies intact. }
    'float randomCell(vec2 cell){vec3 a=fract(vec3(cell.xyx)*vec3(.1031,.1030,.0973));'+
    ' a+=dot(a,a.yzx+33.33);return fract((a.x+a.y)*a.z);}'+
    'float cz(vec2 k){vec2 x=vec2(1,0),y=vec2(0,1);'+
    ' return .5+randomCell(k)-.25*(randomCell(k-x)+randomCell(k+x)+randomCell(k-y)+randomCell(k+y));}'+
    'float groupField(vec2 p){vec2 k=floor(p),f=fract(p);f=f*f*(3.-2.*f);'+
    ' return mix(mix(cz(k),cz(k+vec2(1,0)),f.x),mix(cz(k+vec2(0,1)),cz(k+1.),f.x),f.y);}'+
    'float gaps(float a){if(a<=.0 || a>=1.)return a;'+
    ' vec2 st=uv*vec2(42.,28.)+vec2(17.,29.)*float(layer);'+
    ' float t=groupField(st)+.4*(groupField(st*2.31)-.5);'+
    ' float rank=smoothstep(.07,.93,t);'+
    ' float p=smoothstep(max(0.,rank-.121),min(1.,rank+.121),a);'+
    ' return mix(a,p,.83*smoothstep(0.,.24,a));}'+
    'void main(){float a=texture(source,vec3(uv,layer)).a;float c=(coverage!=0?a:smoothstep(.04,.44,a))*leaf;'+
    'if(seasonal!=0){float w=coverage!=0?a:smoothstep(.008,.22,a);float l=texture(source,vec3(uv,layer+12)).a; l=(coverage!=0?gaps(l):smoothstep(.04,.44,l))*leaf;c=l+w*(1.-l);'+
    'if(fruit!=0){float f=texture(source,vec3(uv,layer+24)).a*fruitAmount;c=f+c*(1.-f);}}color=vec4(c);}');
  PreparePrograms;
  WritelnLog('Shadow cache','Backend: '+FDevice);
end;
function TRtxShadow.AlphaTexture:Cardinal;
begin
  if FStandaloneRaster then Result:=FStandaloneAlpha else Result:=FAlphaTexture(FContext);
end;
procedure TRtxShadow.Release;
begin
  ClearRtxScreenShadow;
  Inc(FScreenRevision);FScreenLastScene:=0;FScreenReuseActive:=False;
  if FScreenComposite<>0 then glDeleteProgram(FScreenComposite);FScreenComposite:=0;
  if FEmissionComposite[False]<>0 then glDeleteProgram(FEmissionComposite[False]);
  if FEmissionComposite[True]<>0 then glDeleteProgram(FEmissionComposite[True]);
  FEmissionComposite[False]:=0; FEmissionComposite[True]:=0; FEmissionFrames:=0; FMultisampleEmissionFrames:=0;
  FreeAndNil(FDynamicMeshes);FDynamicMeshes:=TRtxDynamicMeshes.Create;
  if FScreenFBO<>0 then glDeleteFramebuffers(1,@FScreenFBO);FScreenFBO:=0;
  FScreenError:='';FScreenWidth:=0;FScreenHeight:=0;
  SetRtxMaterialPass(False,0,Vector4(0,0,1,1));
  if FReflectionFBO<>0 then glDeleteFramebuffers(1,@FReflectionFBO);FReflectionFBO:=0;
  FReflectionWidth:=0;FReflectionHeight:=0;
  FReflectionError:='';FSurfaces:=nil;
  FActiveFences:=0;FActiveSkipped:=0;
  FActiveSprays:=0;FActiveSpraySkipped:=0;FSprayMasks:=Default(TSprayMasks);FSprayDirty:=False;
  FFenceCards:=nil;FFenceCount:=0;FFenceValid:=False;FFenceMasksReady:=False;
  FSolarTrees:=nil;FSolarCount:=0;FHaveSolarTrees:=False;FRelight:=False;
  if FBuildingAtlas<>nil then FBuildingAtlas.KeepExistingEnd;FBuildingAtlas:=nil;FUploadedAtlas:=0;
  if FBuildBuildingAtlas<>nil then FBuildBuildingAtlas.KeepExistingEnd;FBuildBuildingAtlas:=nil;
  if FRgbaCopyProgram<>0 then glDeleteProgram(FRgbaCopyProgram);FRgbaCopyProgram:=0;
  if FCardVAO<>0 then glDeleteVertexArrays(1,@FCardVAO);FCardVAO:=0;
  if FCardBuffer<>0 then glDeleteBuffers(1,@FCardBuffer);FCardBuffer:=0;
  if FCardProgram<>0 then glDeleteProgram(FCardProgram);FCardProgram:=0;
  if FFramebuffer<>0 then glDeleteFramebuffers(1,@FFramebuffer);FFramebuffer:=0;
  if FVAO<>0 then glDeleteVertexArrays(1,@FVAO);FVAO:=0;
  if FDepthProgram<>0 then glDeleteProgram(FDepthProgram);FDepthProgram:=0;
  if FCopyProgram<>0 then glDeleteProgram(FCopyProgram);FCopyProgram:=0;
  if FStandaloneAlpha<>0 then glDeleteTextures(1,@FStandaloneAlpha);FStandaloneAlpha:=0;
  if (FContext<>nil) and Assigned(FDestroy) then FDestroy(FContext);FContext:=nil;
  FScreenProgramsPrepared:=False;FReflectionProgramPrepared:=False;
  if FLibrary<>NilHandle then UnloadLibrary(FLibrary);FLibrary:=NilHandle;
  FBuildReflections:=False;
  FSlots.Clear;FVertices:=nil;FCards:=nil;FReflectionDeclined:=False;FCollectionPaused:=False;FActive:=False;FCollecting:=False;FWaiting:=False;
  Pointer(FWorldVisibility):=nil;Pointer(FBeginBuildingRange):=nil;FBuildingPart:=False;
  FreeAndNil(FParkedTile);Pointer(FParkedModel):=nil;Pointer(FParkedPlace):=nil;Pointer(FParkedVisibility):=nil;
  FMeshIdentities.Clear;FCurrentMeshIdentity:=0;FMeshReserving:=False;
  FillChar(FActiveLayers,SizeOf(FActiveLayers),0);FillChar(FBuildLayers,SizeOf(FBuildLayers),0);
  FStats:=Default(TRtxStats);FSubmittedID:=0;FRevision:=0;
  FDeferredTrees:=0;FActiveDeferredTrees:=0;
  FInitialized:=False;
end;
function TRtxShadow.Intersects(const Box:TBox3D):Boolean;
var I:Integer;P:TVector3;MinX,MaxX,MinY,MaxY,X,Y,H:Single;
begin
  Result:=False;if Box.IsEmpty then Exit;
  if FScreenShadows then Exit(True); { all loaded terrain, including off-screen occluders }
  MinX:=1e30;MaxX:=-1e30;MinY:=1e30;MaxY:=-1e30;
  for I:=0 to 7 do begin
    P:=Vector3(Box.Data[I and 1].X,Box.Data[(I shr 1) and 1].Y,Box.Data[(I shr 2) and 1].Z)-FLastFocus;
    X:=TVector3.DotProduct(P,FSide);Y:=TVector3.DotProduct(P,FUp);
    MinX:=Min(MinX,X);MaxX:=Max(MaxX,X);MinY:=Min(MinY,Y);MaxY:=Max(MaxY,Y);
  end;
  H:=FHalfExtent;if FBuildReflections or FScreenShadows then H:=Max(H,600);
  Result:=(MaxX>=-H-48) and (MinX<=H+48) and (MaxY>=-H-48) and (MinY<=H+48);
end;
procedure TRtxShadow.PublishBuildingAtlas;
begin
  if FBuildBuildingAtlas=nil then Exit; { all meshes reused the active atlas }
  if FBuildingAtlas<>nil then FBuildingAtlas.KeepExistingEnd;
  FBuildingAtlas:=FBuildBuildingAtlas;FBuildBuildingAtlas:=nil;
  { Even the same node may now refer to changed image content. Publish the
    texture with the immutable scene that contains its matching UV layout. }
  FUploadedAtlas:=0;
end;
procedure TRtxShadow.FlushChunk;
begin
  if FVertexCount=0 then Exit;
  if FSceneChunk(FContext,Pointer(FVertices),FVertexCount div 3,Pointer(FSurfaces))=0 then
    raise Exception.Create(string(FErrorText()));
  Inc(FCollectedTriangles,FVertexCount div 3);FVertexCount:=0;
end;
{ The screen snapshot includes contact receivers even if ShadowCaster
  is false. Goal nets use a cutout in the camera pass. Skip only their
  supporting planes, leaving frame, signs and posts in the ray geometry. }
procedure TRtxShadow.AddFurnitureTriangle(Shape:TObject;const Triangle,Normal:TTriangle3;
  const TexCoord:TTriangle4;const Face:TFaceIndex);
begin
  if RoadFurnitureOpaque(TexCoord.Data[0].X) then
    AddTriangle(Shape,Triangle,Normal,TexCoord,Face);
end;

procedure TRtxShadow.RequireChunk;
{ The native bridge hashes and packs one chunk synchronously. A full 64K
  chunk can exceed the snapshot's entire CPU budget before TimeAvailable
  gets control again. Keep the native mesh and its geometry continuous. }
const ChunkTriangles=8192;
begin
  if FVertexCount=ChunkTriangles*3 then FlushChunk;
  if Length(FVertices)=0 then begin
    SetLength(FVertices,ChunkTriangles*3);SetLength(FSurfaces,ChunkTriangles);
    FPeakCollectionBytes:=QWord(ChunkTriangles)*(3*SizeOf(TVector3)+SizeOf(TRtxSurface));
  end;
end;

procedure TRtxShadow.AddTriangle(Shape:TObject;const Triangle,Normal:TTriangle3;const TexCoord:TTriangle4;const Face:TFaceIndex);
var I,J,Index,Coord,MatID,Matched:Integer;InfoY:Single;N,C:TVector3;S:TRtxSurface;UV:array[0..2]of TVector4;
  P:array[0..2]of TVector3;
begin
  if not Triangle.IsValid then Exit;
  { The static ray mesh survives all camera LODs. A thin decorative
    sheet in front of a solid facade would shade its own distant texture
    whenever the reconstructed depth interval missed the sheet. Use
    the permanent backing for rays, keeping real bays and ribs intact. }
  if FFacadeTrim and (FBldUV<>nil) and (FBldMat<>nil) and (Face.IndexBegin>=0) and
    (Face.IndexBegin<FShapeIFS.FdCoordIndex.Count) then begin
    Coord:=FShapeIFS.FdCoordIndex.Items[Face.IndexBegin];
    if (Coord>=0) and (Coord<FBldMat.FdValue.Count) and
       (Coord<FBldUV.FdValue.Count div 2) and
       IsFacadeOverlay(FBldMat.FdValue.Items[Coord],Vector2(FBldUV.FdValue.Items[Coord*2],
         FBldUV.FdValue.Items[Coord*2+1])) then Exit;
  end;
  MatID:=0;
  if FGroundShape and (FBldMat<>nil) and (Face.IndexBegin>=0) and
    (Face.IndexBegin<FShapeIFS.FdCoordIndex.Count) then begin
    Coord:=FShapeIFS.FdCoordIndex.Items[Face.IndexBegin];
    if (Coord>=0) and (Coord<FBldMat.FdValue.Count) then MatID:=Round(FBldMat.FdValue.Items[Coord]);
    if MatID=GROUND_MAT_WATER then Exit;
  end;
  for I:=0 to 2 do P[I]:=FTransform.MultPoint(Triangle.Data[I]);
  if FGroundShape and not FScreenShadows then begin
    C:=FLastFocus-FBuildOrigin;
    if (Min(P[0].X,Min(P[1].X,P[2].X))>C.X+620) or
       (Max(P[0].X,Max(P[1].X,P[2].X))<C.X-620) or
       (Min(P[0].Z,Min(P[1].Z,P[2].Z))>C.Z+620) or
       (Max(P[0].Z,Max(P[1].Z,P[2].Z))<C.Z-620) then Exit;
  end;
  RequireChunk;
  Index:=FVertexCount div 3;
  for I:=0 to 2 do begin FVertices[FVertexCount]:=P[I];Inc(FVertexCount);end;
  N:=TVector3.CrossProduct(FVertices[FVertexCount-2]-FVertices[FVertexCount-3],FVertices[FVertexCount-1]-FVertices[FVertexCount-3]).Normalize;
  S:=Default(TRtxSurface);S.Normal:=Vector4(N.X,N.Y,N.Z,0);
  S.Color:=Vector4(FSurfaceColor.X,FSurfaceColor.Y,FSurfaceColor.Z,Ord(FParkedPaint));
  if FGroundShape then begin
    S.Normal.W:=-1-MatID;
    S.Color:=FGroundColors[EnsureRange(MatID,0,GROUND_MAT_COUNT-1)];
    FSurfaces[Index]:=S;Exit;
  end;
  if (FBldUV<>nil) and (FBldMat<>nil) and (Face.IndexBegin>=0) and
    (Face.IndexEnd<=FShapeIFS.FdCoordIndex.Count) and (Face.IndexEnd-Face.IndexBegin=3) and
    (FShapeIFS.Coord is TCoordinateNode) then begin
    { Every corner of an architectural triangle carries the same RGB24
      and surface bits. Interpolating these as atlas UVs destroys panes
      and turns the last few float mantissa bits into visible stripes.
      A plain linear surface also avoids three UV records and a texture
      fetch on a reflection hit. Ordinary atlas walls still need UVs. }
    Coord:=FShapeIFS.FdCoordIndex.Items[Face.IndexBegin];
    if (Coord>=0) and (Coord<FBldUV.FdValue.Count div 2) and
       ArchitectureAlbedo(Vector2(FBldUV.FdValue.Items[Coord*2],
         FBldUV.FdValue.Items[Coord*2+1]),C) then begin
      S.Color:=Vector4(C.X,C.Y,C.Z,0);
      if (Coord<FBldMat.FdValue.Count) and (FBldMat.FdValue.Items[Coord]<0) then
        S.Color.W:=FacadeShadowTag(FBldMat.FdValue.Items[Coord],
          Vector2(FBldUV.FdValue.Items[Coord*2],FBldUV.FdValue.Items[Coord*2+1]),FFacadeTrim);
      FSurfaces[Index]:=S;
      Exit;
    end;
    Matched:=0;FillChar(UV,SizeOf(UV),0);
    for I:=0 to 2 do begin
      Coord:=FShapeIFS.FdCoordIndex.Items[Face.IndexBegin+I];
      if (Coord<0) or (Coord>=TCoordinateNode(FShapeIFS.Coord).FdPoint.Count) or
        (Coord*2+1>=FBldUV.FdValue.Count) or (Coord>=FBldMat.FdValue.Count) then Continue;
      { Match source positions: triangulation may reverse polygon winding. }
      if FShapeIFS.Coord is TCoordinateNode then
        for J:=0 to 2 do
          if TVector3.Equals(TCoordinateNode(FShapeIFS.Coord).FdPoint.Items[Coord],Triangle.Data[J]) then begin
            UV[J]:=Vector4(FBldUV.FdValue.Items[Coord*2],FBldUV.FdValue.Items[Coord*2+1],FBuildingGrid.X,FBuildingGrid.Y);
            Matched:=Matched or (1 shl J);Break;
          end;
    end;
    if Matched=7 then begin
    Coord:=FShapeIFS.FdCoordIndex.Items[Face.IndexBegin];MatID:=Round(FBldMat.FdValue.Items[Coord]);
    C:=BuildingBaseColor(MatID);S.Normal.W:=MatID+1;
    S.Color:=Vector4(C.X,C.Y,C.Z,Ord(MatID>=12));
    S.UV0:=UV[0];S.UV1:=UV[1];S.UV2:=UV[2];
    { Keep the existing SurfaceUV ABI. The native bridge owns UV1.Z
      (photo tint). Pack the flat seeds used by building_material.vs into
      unused grid copies. Authored balconies use a mask instead of height. }
    S.UV1.W:=-1;
    if (FBldInfo<>nil) and (Coord>=0) and (Coord<FBldInfo.FdValue.Count div 4) then begin
      Coord:=Coord*4;
      S.UV1.W:=FBldInfo.FdValue.Items[Coord+3];
      S.UV2.Z:=FBldInfo.FdValue.Items[Coord+2];
      InfoY:=FBldInfo.FdValue.Items[Coord+1];
      if S.UV1.W < -1.5 then begin
        S.UV2.W:=S.UV1.W;
        S.UV1.W:=393216+(Trunc(InfoY) and 511);
      end else
        S.UV2.W:=Floor((FBldInfo.FdValue.Items[Coord]+InfoY)*100+0.5)*0.01;
    end;
    end;
  end;
  FSurfaces[Index]:=S;
end;
function TRtxShadow.CollectComposite(const FurnitureUV:TTextureCoordinateNode):Boolean;
var Start,I,Coord,UntilDeadlineCheck:Integer;T,N:TTriangle3;UV:TTriangle4;Face:TFaceIndex;
    Src:TRtxGroundSource;Points:TCoordinateNode;
begin
  { Sealed tile composites all store A,B,C,-1 faces. Resume by index
    rather than allocating and triangulating a complete shape in one
    frame. An intervening visibility change can skip the previous shape. }
  if FCompositeOwner<>Pointer(FShapeIFS) then begin
    FCompositeOwner:=Pointer(FShapeIFS);
    FCompositeIndex:=0;
  end;
  if FGroundShape and FScreenShadows then begin
    Points:=TCoordinateNode(FShapeIFS.Coord);
    Src:=Default(TRtxGroundSource);
    Src.Positions:=TGroundPositions(Points.FdPoint.Items.L);
    Src.PointCount:=Points.FdPoint.Count;
    Src.Indices:=PInteger(FShapeIFS.FdCoordIndex.Items.L);
    Src.IndexCount:=FShapeIFS.FdCoordIndex.Count;
    if FBldMat<>nil then begin
      Src.Materials:=PSingle(FBldMat.FdValue.Items.L);
      Src.MaterialCount:=FBldMat.FdValue.Count
    end;
    while FCompositeIndex<Src.IndexCount do begin
      if not TimeAvailable then begin Inc(FGroundYields);Exit(False) end;
      RequireChunk;
      AppendRtxGround(Src,FTransform,FGroundColors,FCompositeIndex,FVertexCount,
        FVertices,FSurfaces,512)
    end;
    FCompositeIndex:=0;Exit(True)
  end;
  Result:=False;N:=Default(TTriangle3);UV:=Default(TTriangle4);
  UntilDeadlineCheck:=0;
  while FCompositeIndex<FShapeIFS.FdCoordIndex.Count do begin
    if UntilDeadlineCheck=0 then begin
      if not TimeAvailable then Break;
      UntilDeadlineCheck:=32;
    end;
    Dec(UntilDeadlineCheck);
    Start:=FCompositeIndex;
    while (FCompositeIndex<FShapeIFS.FdCoordIndex.Count) and
      (FShapeIFS.FdCoordIndex.Items[FCompositeIndex]>=0) do Inc(FCompositeIndex);
    if FCompositeIndex-Start=3 then begin
      for I:=0 to 2 do begin
        Coord:=FShapeIFS.FdCoordIndex.Items[Start+I];
        T.Data[I]:=TCoordinateNode(FShapeIFS.Coord).FdPoint.Items[Coord];
      end;
      Face:=Default(TFaceIndex);Face.IndexBegin:=Start;Face.IndexEnd:=FCompositeIndex;
      { The furniture shader marks decals and net cutouts in U.
        The atlas has a single texture coordinate per position. }
      if (FurnitureUV=nil) or
         RoadFurnitureOpaque(FurnitureUV.FdPoint.Items[FShapeIFS.FdCoordIndex.Items[Start]].X) then
        AddTriangle(nil,T,N,UV,Face);
    end;
    Inc(FCompositeIndex);
  end;
  Result:=FCompositeIndex>=FShapeIFS.FdCoordIndex.Count;
  if Result then FCompositeIndex:=0
  else if FGroundShape then Inc(FGroundYields) else Inc(FBuildingYields);
end;
function TRtxShadow.PrepareParkedModels:Boolean;
var Car:TRtxParkedCar;S:TShape;Lookup:LongInt;
begin
  Result:=False;
  while FParkedTile.NextModel<Length(FParkedTile.Prototype) do begin
    Car:=FParkedTile.Prototype[FParkedTile.NextModel];
    if Car=nil then begin Inc(FParkedTile.NextModel);Continue end;
    if not TimeAvailable then Exit;
    if not FParkedTile.ModelOpen then begin
      Lookup:=FParkedModel(FContext,Car.Model,Car.Triangles);
      if Lookup<0 then raise Exception.Create(string(FErrorText()));
      if Lookup>0 then begin Inc(FParkedTile.NextModel);Continue end;
      FParkedTile.ModelOpen:=True;FParkedTile.NextPart:=0;
    end;
    while FParkedTile.NextPart<Car.Parts.Count do begin
      if not TimeAvailable then Exit;
      S:=Car.Parts[FParkedTile.NextPart];
      FTransform:=Car.PartMatrix(S);FGroundShape:=False;FBldUV:=nil;FBldMat:=nil;FBldInfo:=nil;FShapeIFS:=nil;
      FSurfaceColor:=Vector3(0.48,0.46,0.43);
      if S.State.MaterialInfo<>nil then FSurfaceColor:=S.State.MaterialInfo.MainColor;
      FParkedPaint:=S.State.Appearance.MetadataBoolean['rezvivo.vehiclePaint'];
      try S.LocalTriangulate(@AddTriangle,False) finally FParkedPaint:=False end;
      Inc(FParkedTile.NextPart);
    end;
    FlushChunk;
    if FMeshEnd(FContext)=0 then raise Exception.Create(string(FErrorText()));
    FParkedTile.ModelOpen:=False;Inc(FParkedTile.NextModel);
  end;
  Result:=True;
end;

function TRtxShadow.FilterParkedPlacements:Boolean;
begin
  Result:=FScreenShadows and FFixedLodSnapshots and Assigned(FParkedVisibility) and
    Assigned(FParkedPlace) and Assigned(FParkedModel) and not FRasterComparison;
end;

function TRtxShadow.FilterWorldLayers:Boolean;
begin
  Result:=FilterParkedPlacements and Assigned(FWorldVisibility) and Assigned(FBeginBuildingRange);
end;

function TRtxShadow.VisibleWorldMask:Cardinal;
begin
  if not FilterWorldLayers then Exit(0);
  { Tree cards keep their own season, opacity and membership. Their bit
    also distinguishes an empty city from a legacy bridge (mask zero). }
  Result:=64;
  if WorldLayerVisible(wrlGround) then Result:=Result or 2;
  if WorldLayerVisible(wrlBuildings) then Result:=Result or 16;
  if WorldLayerVisible(wrlOther) then Result:=Result or 32;
  if WorldLayerVisible(wrlTrees) then Result:=Result or 128;
end;

function TRtxShadow.ParkedVisibilityDistance:Single;
begin
  if not FilterParkedPlacements then Exit(0);
  if not WorldLayerVisible(wrlVehicles) then Exit(-1);
  Result:=WorldLayerRenderDistance(wrlVehicles);
end;

procedure TRtxShadow.PlaceParkedModels(const SceneMatrix:TMatrix4);
var Car:TRtxParkedCar;Local,M:TMatrix4;Transform:array[0..2,0..3] of Single;
  R,C:Integer;V:Double;Tone:TVector4;
begin
  for Car in FParkedTile.Cars do if Car.Complete then begin
    Local:=Car.PlacementMatrix;M:=SceneMatrix*Local;
    for R:=0 to 2 do begin
      V:=Double(SceneMatrix.Data[3,R])-FBuildOrigin.Data[R];
      for C:=0 to 2 do begin
        Transform[R,C]:=M.Data[C,R];
        V:=V+Double(SceneMatrix.Data[C,R])*Local.Data[3,C];
      end;
      Transform[R,3]:=V;
    end;
    Tone:=VehicleTone(Car.Color);
    if FParkedPlace(FContext,Car.Model,@Transform,@Tone)=0 then raise Exception.Create(string(FErrorText()));
  end;
end;

function TRtxShadow.TimeAvailable:Boolean;
begin
  Result:=(FBakesThisStep<2) and (TimerSeconds(Timer,FSliceStart)<FSliceSeconds);
end;
function TRtxShadow.TryIdleReflectionFrame(Screen:Boolean;Size:Integer):Boolean;
begin
  { A negative result applies to one frame only. At night a partial
    replacement can wait at its current cursor. Keep polling submitted
    work until the backend publishes it, even when no receiver is visible.
    Daylight shadows, mode changes and the first snapshot never pause. }
  Result:=FReflectionDeclined and FReflectionOnly and GetReflectionsReady
    and FInitialized and not FWaiting
    and (FScreenShadows=Screen) and (Screen or (FAtlasSize=Size));
  FReflectionDeclined:=False;
  if Result then begin
    FReflectionSubmitted:=False;
    FCollectionPaused:=FCollecting;
    if FCollectionPaused then Inc(FPausedUpdates);
    Inc(FReflectionIdleUpdates);
  end;
end;

procedure TRtxShadow.Prepare(const Casters:TCastleTransformList;Revision:QWord;
  const Focus,Sun:TVector3;Size:Integer;HalfExtent:Single;Accept:TRtxShapeFilter);
var Scene:TCastleScene;Shapes:TShapeList;Shape:TShape;Box:TBox3D;I,K:Integer;
    M:TMatrix4;UpHint:TVector3;NativeReady:Boolean;
    TreeRevision,TreeKey,RasterKey,GeometryKey:QWord;RefreshTrees,Rebase,SunChanged,ExpandForReflections,RestartPaused:Boolean;SnapshotFocus,Lead:TVector3;
    FurnitureUV:TTextureCoordinateNode;
    Furniture,Streamed:Boolean;
    MeshIdentity:TRtxMeshIdentity;ReuseResult:LongInt;TransformWord:Cardinal;InputRevision:QWord;ContextAtlasSize:Integer;
    Attr:TFloatVertexAttributeNode;E:TEffectNode;App:TAppearanceNode;Field:TX3DField;TexNode:TX3DNode;
  function SceneSnapshotRevision(const S:TCastleScene):QWord;
  begin
    { An atlas BVH is sliced over many frames as well. A raster LOD switch
      or view light update used to restart it from shape zero. Use the same
      immutable LOD list and its own revision in both ray backends. }
    if FFixedLodSnapshots then Result:=S.InternalRayGeometryRevision
    else Result:=S.InternalSnapshotRevision;
    { Fixed screen queries change a mask, never the source geometry. }
    if FilterWorldLayers then Result:=Result xor (QWord(1) shl 61)
    else Result:=Result xor (WorldLayerRevision shl 42);
    { Older and non-instanced paths still bake the layer into the mesh. }
    if not FilterParkedPlacements and not WorldLayerVisible(wrlVehicles) then
      Result:=Result xor (QWord(1) shl 63);
  end;
  function IncludeInTile(const S:TShape):Boolean;
  begin
    Result:=(S.Node=nil) or S.Node.Visible or
      (FilterWorldLayers and HiddenByWorldLayer(S.Node));
  end;
  function RebasedTransform(const World,Local:TMatrix4):TMatrix4;
  var Row,Col:Integer;V:Double;
  begin
    Result:=World*Local;
    { Rebase before converting the large translation to Single. }
    for Row:=0 to 2 do begin
      V:=Double(World.Data[3,Row])-FBuildOrigin.Data[Row];
      for Col:=0 to 2 do V:=V+Double(World.Data[Col,Row])*Local.Data[3,Col];
      Result.Data[3,Row]:=V;
    end;
  end;
  function FixedMask(const S:TShape):Boolean;inline;
  begin
    Result:=(S.Node<>nil) and ((S.Node.X3DName=OpenFenceShape) or (SprayLayer(S.Node)>=0))
  end;
  procedure CollectFencePanels;
  var N,Start:Integer;S:TShape;World:TMatrix4;
  begin
    { Collect separately from the opaque cache. Even on a mesh identity
      hit we still need the panel UVs for the alpha-tested instances. }
    World:=Scene.WorldTransform;
    for N:=0 to Shapes.Count-1 do begin
      S:=Shapes[N];
      if not FixedMask(S) or not IncludeInTile(S) or
         not Intersects(S.BoundingBox.Transform(World)) then Continue;
      if (S.Node.X3DName=OpenFenceShape) and (S.Geometry is TIndexedFaceSetNode) then
        AppendFencePanels(TIndexedFaceSetNode(S.Geometry),RebasedTransform(World,S.State.Transform),
          ALPHA_LAYERS-RtxFenceLayers,FFenceCards,FFenceCount,FFenceSkipped)
      else if S.Node is TShapeNode then begin
        Start:=FFenceCount;
        AppendSprays(TShapeNode(S.Node),RebasedTransform(World,S.State.Transform),
          FIRST_SPRAY_LAYER,ALPHA_SIZE,FSprayMasks,FFenceCards,FFenceCount,FSpraySkipped);
        Inc(FSprayCount,FFenceCount-Start);
        if FFenceCount>Start then FSprayDirty:=True
      end;
    end;
    FFenceSource:=FSource
  end;
  function InCurrentPart(const S:TShape):Boolean;
  begin
    Result:=IncludeInTile(S);
    if Result and FilterWorldLayers then
      Result:=FBuildingPart=((S.Node<>nil) and (WorldShapeLayer(S.Node)=wrlBuildings));
  end;
  procedure MeasureTileMesh;
  var N,A:Integer;Count,UVCount,GroundCount,Triangles:QWord;S:TShape;IFS:TIndexedFaceSetNode;
  begin
    Count:=0;UVCount:=0;GroundCount:=0;
    for N:=0 to Shapes.Count-1 do begin
      S:=Shapes[N];
      if not IncludeInTile(S) or FixedMask(S) then Continue;
      if (FParkedTile<>nil) and FParkedTile.Contains(S) then Continue;
      if not FScreenShadows and not Accept(S) and not (FBuildReflections and IsRtxGround(S)) then Continue;
      if not Intersects(S.BoundingBox.Transform(Scene.WorldTransform)) then Continue;
      { This is a capacity reservation, not the number of submitted
        rays. Only tagged triangle lists have a constant four-index stride. }
      if (S.Geometry is TIndexedFaceSetNode) and
         (S.Geometry.MetadataBoolean['castle.staticMeshWorker'] or
          S.Geometry.MetadataBoolean['castle.stagedGroundUpload']) then
        Triangles:=TIndexedFaceSetNode(S.Geometry).FdCoordIndex.Count div 4
      else Triangles:=S.TrianglesCount;
      Inc(Count,Triangles);
      if IsRtxGround(S) then Inc(GroundCount,Triangles);
      if S.Geometry is TIndexedFaceSetNode then begin
        IFS:=TIndexedFaceSetNode(S.Geometry);
        for A:=0 to IFS.FdAttrib.Count-1 do
          if (IFS.FdAttrib[A] is TFloatVertexAttributeNode) and
            (TFloatVertexAttributeNode(IFS.FdAttrib[A]).NameField='bldUV') then begin
            Inc(UVCount,Triangles);Break;
          end;
      end;
    end;
    if (Count>=High(Cardinal) div 3) or (UVCount>Count) then raise Exception.Create('RTX tile geometry exceeds device addressing');
    FReservedFaces:=Count;
    FReservedUV:=UVCount;
    FReservedGround:=GroundCount;
  end;

  function BeginTileMesh:Boolean;
  var Status:LongInt;
  begin
    { Save the reservation, not pointers into a previous shape list.
      A superseded snapshot clears both the bridge and this cursor. }
    if not FMeshReserving then MeasureTileMesh;
    if Assigned(FTryMeshBegin) and (FReservedFaces>=131072) and FScreenShadows and
      FFixedLodSnapshots and FActive then begin
      Status:=FTryMeshBegin(FContext,FReservedFaces,FReservedUV,FReservedGround,FCurrentMeshIdentity);
      if Status<0 then raise Exception.Create(string(FErrorText()));
      FMeshReserving:=Status=0;
      if FMeshReserving then Exit(False);
    end else if FMeshBeginIdentity(FContext,FReservedFaces,FReservedUV,
        FReservedGround,FCurrentMeshIdentity)=0 then
      raise Exception.Create(string(FErrorText()));
    FMeshReserving:=False;
    Result:=True;
    if FParkedTile<>nil then PlaceParkedModels(Scene.WorldTransform);
    FMeshOpen:=True;
  end;
  procedure PruneMeshIdentities;
  var Keys:array of QWord;Key:QWord;N:Integer;Found:Boolean;
  begin
    Keys:=FMeshIdentities.Keys.ToArray;
    for Key in Keys do begin
      Found:=False;
      for N:=0 to Casters.Count-1 do if (Casters[N] is TCastleScene) and
        (TCastleScene(Casters[N]).InternalSnapshotIdentity=Key) then begin Found:=True;Break;end;
      if not Found then FMeshIdentities.Remove(Key);
    end;
  end;
  procedure TraceCollectionReasons;
  var N,K:Integer;S:TCastleScene;World:TMatrix4;Bits:Cardinal;
      MatrixBits,IdentityText:String;Identity:TRtxMeshIdentity;
  begin
    { Explicit diagnosis only. Never format strings or traverse extra scene
      state in the normal frame path. A camera-driven collection can also come
      from membership/transform changes without a CGE geometry notification. }
    WritelnLog('RTX snapshot',Format(
      'collection serial=%d input_revision=%d mixed_revision=%d previous_revision=%d active_revision=%d '+
      'trees=%d active_trees=%d refresh_trees=%d sun_changed=%d extent=%f previous_extent=%f '+
      'rebase=%d raster_changed=%d active=%d collecting=%d casters=%d early_reuse=%d '+
      'focus=(%f,%f,%f) active_origin=(%f,%f,%f)',
      [FCollectionSerial+1,InputRevision,Revision,FRevision,FActiveRevision,
       TreeRevision,FActiveTrees,Ord(RefreshTrees),Ord(SunChanged),HalfExtent,FHalfExtent,
       Ord(Rebase),Ord(FRasterComparison<>FBuiltRasterComparison),Ord(FActive),
       Ord(FCollecting),Casters.Count,Ord(FEarlyMeshReuse),SnapshotFocus.X,
       SnapshotFocus.Y,SnapshotFocus.Z,FActiveOrigin.X,FActiveOrigin.Y,FActiveOrigin.Z]));
    for N:=0 to Casters.Count-1 do
      if Casters[N] is TCastleScene then begin
        S:=TCastleScene(Casters[N]);World:=S.WorldTransform;MatrixBits:='';
        for K:=0 to 15 do begin
          Move(World.Data[K div 4,K mod 4],Bits,SizeOf(Bits));
          if K>0 then MatrixBits:=MatrixBits+',';
          MatrixBits:=MatrixBits+IntToHex(Bits,8);
        end;
        if FMeshIdentities.TryGetValue(S.InternalSnapshotIdentity,Identity) then
          IdentityText:=Format('token=%d saved_revision=%d transform_equal=%d origin_equal=%d',
            [Identity.Token,Identity.Revision,
             Ord(CompareMem(@Identity.Transform,@World,SizeOf(World))),
             Ord(CompareMem(@Identity.Origin,@FActiveOrigin,SizeOf(FActiveOrigin)))])
        else IdentityText:='unseen';
        WritelnLog('RTX snapshot',Format(
          'caster index=%d class=%s scene=%s identity=%d revision=%d raster_revision=%d exists=%d matrix=[%s] mesh_key=[%s]',
          [N,S.ClassName,S.Name,S.InternalSnapshotIdentity,SceneSnapshotRevision(S),S.InternalSnapshotRevision,
           Ord(S.ExistsInRoot),MatrixBits,IdentityText]));
      end else
        WritelnLog('RTX snapshot',Format('caster index=%d class=%s pointer=%s exists=%d',
          [N,Casters[N].ClassName,IntToHex(PtrUInt(Casters[N]),SizeOf(Pointer)*2),
           Ord(Casters[N].ExistsInRoot)]));
  end;
begin
  FReflectionSubmitted:=False;
  InputRevision:=Revision;
  if FFailed then begin
    if FRasterComparison=FBuiltRasterComparison then Exit;
    FFailed:=False;FError:='';
  end;
  SetCpuPoseConsumer(FScreenShadows and not FRasterComparison and not FReflectionOnly);
  try
    { Sun direction is snapshot data, not a shader/context variant. Rebuild
      projections below while retaining the active snapshot and all programs. }
    ContextAtlasSize:=Size;
    if FScreenShadows and not FRasterComparison then ContextAtlasSize:=1;
    if FInitialized and ((ContextAtlasSize<>FAtlasSize) or (FStandaloneRaster<>FRasterComparison)) then Release;
    if not FInitialized then Initialize(ContextAtlasSize);
    FReflectionDeclined:=False;
    Lead:=FPrefetchOffset;
    if Lead.Length>16 then Lead:=Lead.Normalize*16;
    SnapshotFocus:=Focus+Lead;
    { Reflection materials travel with the same snapshot. Toggling their use
      must not invalidate a ready shadow BVH or briefly change shadow mode. }
    TreeRevision:=0;TreeKey:=Revision xor QWord(Ord(RenderTreesActive));
    RasterKey:=0;GeometryKey:=0;
    for I:=0 to Casters.Count-1 do begin
      { Snapshot cursors must not survive an unordered caster-list change. }
      Revision:=(Revision xor QWord(PtrUInt(Casters[I])))*16777619;
      if Casters[I] is TCastleScene then begin
        Revision:=(Revision xor TCastleScene(Casters[I]).InternalSnapshotIdentity)*16777619;
        Revision:=(Revision xor SceneSnapshotRevision(TCastleScene(Casters[I])))*16777619;
        if FStageDiagnostics then begin
          RasterKey:=(RasterKey xor TCastleScene(Casters[I]).InternalSnapshotRevision)*16777619;
          GeometryKey:=(GeometryKey xor TCastleScene(Casters[I]).InternalRayGeometryRevision)*16777619;
        end;
        M:=Casters[I].WorldTransform;
        for K:=0 to 15 do begin
          Move(M.Data[K div 4,K mod 4],TransformWord,SizeOf(TransformWord));
          Revision:=(Revision xor TransformWord)*16777619;
        end;
        Revision:=(Revision xor QWord(Ord(Casters[I].ExistsInRoot)))*16777619;
      end;
      if (FReflections or FScreenShadows) and (Casters[I] is TTreeShadowSource) then
      begin
        TreeRevision:=TreeRevision+TTreeShadowSource(Casters[I]).ShadowAtlasRevision;
        TreeKey:=(TreeKey xor QWord(PtrUInt(Casters[I])))*16777619;
        TreeKey:=(TreeKey xor TTreeShadowSource(Casters[I]).ShadowAtlasRevision)*16777619;
        M:=Casters[I].WorldTransform;
        for K:=0 to 15 do begin
          Move(M.Data[K div 4,K mod 4],TransformWord,SizeOf(TransformWord));
          TreeKey:=(TreeKey xor TransformWord)*16777619;
        end;
      end;
    end;
    Revision:=Revision xor (QWord(Ord(FScreenShadows)) shl 62);
    if FStageDiagnostics then begin
      if FRasterRevision<>RasterKey then Inc(FRasterChanges);
      if FGeometryRevision<>GeometryKey then Inc(FGeometryChanges);
      FRasterRevision:=RasterKey;FGeometryRevision:=GeometryKey;
    end;
    FObservedTrees:=TreeRevision;
    SunChanged:=(FSun-Sun.Normalize).Length>0.005;
    if (not FScreenShadows or FSolarCards) and (FActive or FCollecting) and
       not FRasterComparison then begin
      { A daylight crossfade produces a different direction on every frame.
        Finish the current collection and reorient the geometry once the light
        settles. A real tile, focus or coverage change still takes effect now. }
      if (FRequestedSun-Sun.Normalize).LengthSqr>1.e-10 then begin
        FRequestedSun:=Sun.Normalize;FLastLightChange:=GetTickCount64;
      end;
      if DaylightTransitionActive or (GetTickCount64-FLastLightChange<100) then SunChanged:=False;
    end;
    if not FStandaloneRaster then
      if FReadStats(FContext,@FStats)=0 then raise Exception.Create(string(FErrorText()));
    if FWaiting and (FStats.SceneID=FSubmittedID) then begin
      FActiveOrigin:=FBuildOrigin;FActiveFocus:=FLastFocus;FActiveRevision:=FRevision;FActiveSceneID:=FSubmittedID;FActive:=True;FWaiting:=False;
      FActiveSun:=FSun;
      PublishBuildingAtlas;
      FActiveTrees:=FBuildTrees;
      FActiveDeferredTrees:=FDeferredTrees;
      FActiveLayers:=FBuildLayers;
      FActiveFences:=FFenceCount-FSprayCount;FActiveSkipped:=FFenceSkipped;
      FActiveSprays:=FSprayCount;FActiveSpraySkipped:=FSpraySkipped;
      FVertices:=nil;FCards:=nil;FSurfaces:=nil;
      { Retire one submission. Let the next opaque pass decide if another
        snapshot is needed instead of chaining builds behind the camera. }
      if FReflectionOnly then Exit;
    end;
    if FWaiting then Exit;
    { The in-flight snapshot coalesces atlas uploads naturally. Publish ready
      casters without waiting for the whole atlas stream to become idle. }
    { An atlas with reflection geometry is a valid shadow atlas too. Keep
      that superset on disable, including during a sliced collection. Drop
      the extra geometry on the next independently required rebuild. A
      narrow atlas needs one expansion when reflections are requested. }
    ExpandForReflections:=not FScreenShadows and FReflections and not FBuildReflections;
    RefreshTrees:=(FScreenShadows or FReflections) and FActive and
      not FCollecting and (TreeRevision<>FActiveTrees);
    { Keep hashes stable while streaming nearby tiles, but retain sub-millimetre
      local coordinates on long rides instead of keeping the first origin forever. }
    Rebase:=FScreenShadows and FActive and ((SnapshotFocus-FActiveOrigin).Length>4096);
    { Always revalidate a suspended cursor against the full scene revision,
      transforms and coverage below. Tree sources change independently
      of scene revision. A partly processed parking batch has non-owning
      shape pointers, so reconstruct it before touching any captured part. }
    RestartPaused:=FCollectionPaused and FCollecting and
      ((FParkedTile<>nil) or (TreeKey<>FBuildTreeKey) or
       (Abs(WorldTreeShadowTarget-FBuildSeason)>0.001));
    FCollectionPaused:=False;
    { Receiver extents grow with an aerial view. Keep a padded snapshot when
      the view contracts, and do not restart collection on sub-texel size
      changes. Previously exact size inequality could starve an adaptive map. }
    if RestartPaused or (FBuiltParkedHidden<>(ParkedVisibilityDistance<0)) or
      ExpandForReflections or RefreshTrees or SunChanged or (Revision<>FRevision) or (HalfExtent>FHalfExtent) or (FRasterComparison<>FBuiltRasterComparison) or
      (Rebase and not FCollecting) or
      (not FScreenShadows and not FCollecting and ((SnapshotFocus-FLastFocus).Length>32)) or
      (not FScreenShadows and FCollecting and ((Focus-FLastFocus).Length>FHalfExtent*0.5+32)) or
      (not FActive and not FCollecting) then begin
      if LogChanges or FTraceCollections then TraceCollectionReasons;
      { The immutable active snapshot stays usable while collecting its
        replacement. Changing a tile must not switch every material to sky. }
      FReuseStatic:=FScreenShadows and FActive and (Revision=FActiveRevision) and not Rebase and
        not FRasterComparison and FFenceValid and (FFenceRevision=Revision) and
        CompareMem(@FFenceOrigin,@FActiveOrigin,SizeOf(TVector3));
      FFenceSource:=-1;
      if not FReuseStatic then begin
        FFenceValid:=False;FFenceCount:=0;FFenceSkipped:=0;
        FSprayCount:=0;FSpraySkipped:=0;FSprayMasks:=Default(TSprayMasks);FSprayDirty:=False
      end;
      { Tree instances depend on their own sources, atlases and the snapshot
        origin. Live changes to an unrelated scene may still require normal
        mesh lookups while all tree positions and masks remain reusable. }
      FBuildTreeKey:=TreeKey;
      FRelight:=FSolarCards and FScreenShadows and not FRasterComparison and
        FActive and FHaveSolarTrees and not Rebase and (TreeKey=FCachedTreeKey);
      if FRelight then begin Inc(FRelightCount);FSolarCursor:=0 end
      else begin FHaveSolarTrees:=False;FSolarCount:=0 end;
      if FCollecting then Inc(FIncompleteRestarts);
      if ExpandForReflections and (FActive or FCollecting) then Inc(FReflectionExpansions);
      FBuildReflections:=FReflections;
      FCollecting:=True;FRevision:=Revision;FLastFocus:=SnapshotFocus;
      if FBuildBuildingAtlas<>nil then FBuildBuildingAtlas.KeepExistingEnd;
      FBuildBuildingAtlas:=nil;
      FHalfExtent:=Ceil(HalfExtent/64)*64+32;
      FBuiltRasterComparison:=FRasterComparison;
      Inc(FCollectionSerial);FBuildNear:=0;
      FillChar(FBuildLayers,SizeOf(FBuildLayers),0);
      { Geometry collection is sliced across frames. Capture the target once
        so even rapid clicks cannot mix different foliage in the same BVH. }
      FBuildTrees:=TreeRevision;
      FBuildSeason:=WorldTreeShadowTarget;
      FillChar(FTreeLayer,SizeOf(FTreeLayer),0);
      FDeferredTrees:=0;
      if FScreenShadows and FActive and not Rebase then FBuildOrigin:=FActiveOrigin
      else FBuildOrigin:=Vector3(Floor(SnapshotFocus.X/64)*64,Floor(SnapshotFocus.Y/64)*64,Floor(SnapshotFocus.Z/64)*64);
      FSun:=Sun.Normalize;UpHint:=Vector3(0,1,0);if Abs(FSun.Y)>0.99 then UpHint:=Vector3(0,0,1);
      FSide:=TVector3.CrossProduct(FSun,UpHint).Normalize;FUp:=TVector3.CrossProduct(FSide,FSun);
      FVertexCount:=0;FCardCount:=0;FSource:=0;FShape:=0;FCell:=0;FEntry:=0;FCompositeIndex:=0;
      FCollectedTriangles:=0;FMeshOpen:=False;FBuildingPart:=False;FMeshReserving:=False;
      FreeAndNil(FParkedTile);
      { A full toggle changes only the placements in the TLAS. Keep the
        surface buffers, model BLAS and static tile identities alive. }
      FBuiltParkedHidden:=ParkedVisibilityDistance<0;
      if Assigned(FWorldVisibility) then FWorldVisibility(FContext,VisibleWorldMask);
      if Assigned(FParkedVisibility) then FParkedVisibility(FContext,ParkedVisibilityDistance);
      if not FStandaloneRaster then
        if FSceneBegin(FContext,Ord(FReuseStatic))=0 then raise Exception.Create(string(FErrorText()));
      FSolarRight:=Vector3(-FSun.Z,0,FSun.X).Normalize;
      FSolarAngle:=ArcTan2(-FSun.X,-FSun.Z)/(2*Pi);
      if FRelight then begin
        if FReuseStatic then FSource:=Casters.Count;
        FBuildLayers:=FActiveLayers;
        FDeferredTrees:=FActiveDeferredTrees;
        SetLength(FCards,FSolarCount);
      end else PruneMeshIdentities;
    end;
    if not FCollecting then Exit;
    { Use the high-resolution clock for sub-frame work. GetTickCount64
      can advance by several frame budgets in a single tick on Windows. }
    FSliceStart:=Timer;FBakesThisStep:=0;
    { The loading view has far fewer update calls per second than play.
      Use the prewarm interval to fill the first scene without waiting for
      a worker or consuming an interactive frame's time budget. }
    if FPrewarming and FScreenShadows and not FActive then FSliceSeconds:=0.022
    else if FActive then FSliceSeconds:=0.003 else FSliceSeconds:=0.005;
    if FRelight then begin
      while FSolarCursor<FSolarCount do begin
        OrientSolarTree(FSolarCursor);Inc(FSolarCursor);
        if (FSolarCursor mod 256=0) and not TimeAvailable then Exit;
      end;
      FCardCount:=FSolarCount;
    end;
    while (FSource<Casters.Count) and TimeAvailable do begin
      if Casters[FSource] is TCastleScene then begin
        if FRasterComparison or FReuseStatic then begin Inc(FSource);FShape:=0;FBuildingPart:=False;Continue;end;
        Scene:=TCastleScene(Casters[FSource]);
        { Scene.WorldBoundingBox follows the active raster LOD, which may be
          an empty far placeholder while the fixed snapshot still has LOD0
          geometry. In fixed mode only per-shape bounds may reject it. }
        if not Scene.ExistsInRoot or
          (not FFixedLodSnapshots and
           not Intersects(Scene.WorldBoundingBox)) then begin Inc(FSource);FShape:=0;FBuildingPart:=False;Continue;end;
        if FFixedLodSnapshots then
          Shapes:=Scene.Shapes.TraverseFixedLodList(True,False)
        else Shapes:=Scene.Shapes.TraverseList(True,True,False);
        if FFenceSource<>FSource then CollectFencePanels;
        if not FMeshOpen and not FMeshReserving and (FParkedTile=nil) then begin
          FCurrentMeshIdentity:=0;
          if FScreenShadows and FEarlyMeshReuse then begin
            M:=Scene.WorldTransform;
            if not FMeshIdentities.TryGetValue(Scene.InternalSnapshotIdentity,MeshIdentity) or
              (MeshIdentity.Revision<>SceneSnapshotRevision(Scene)) or
              not CompareMem(@MeshIdentity.Transform,@M,SizeOf(M)) or
              not CompareMem(@MeshIdentity.Origin,@FBuildOrigin,SizeOf(FBuildOrigin)) then begin
              Inc(FMeshIdentitySerial);MeshIdentity.Token:=FMeshIdentitySerial;
              MeshIdentity.Revision:=SceneSnapshotRevision(Scene);MeshIdentity.Transform:=M;MeshIdentity.Origin:=FBuildOrigin;
              FMeshIdentities.AddOrSetValue(Scene.InternalSnapshotIdentity,MeshIdentity);
            end;
            FCurrentMeshIdentity:=MeshIdentity.Token;
            ReuseResult:=FMeshReuse(FContext,FCurrentMeshIdentity);
            if ReuseResult<0 then raise Exception.Create(string(FErrorText()));
            if ReuseResult>0 then begin Inc(FSource);FShape:=0;Continue;end;
          end;
        end;
        if not FMeshOpen then begin
          { A fixed screen snapshot includes every loaded caster. Other
            passes have per-part acceptance/clipping and keep that exact path. }
          if FScreenShadows and FFixedLodSnapshots and Assigned(FParkedModel) and Assigned(FParkedPlace) then begin
            if FParkedTile=nil then FParkedTile:=TRtxParkedTile.Create(Shapes,FilterParkedPlacements);
            if not PrepareParkedModels then Break;
          end;
          if not BeginTileMesh then Break;
        end;
        while (FShape<Shapes.Count) and TimeAvailable do begin
          Shape:=Shapes[FShape];Inc(FShape);
          { CGE's shape-tree visibility accounts for invisible parents;
            Shape.visible itself is checked separately by its renderer. }
          if not InCurrentPart(Shape) then Continue;
          if FixedMask(Shape) then Continue;
          if (FParkedTile<>nil) and FParkedTile.Contains(Shape) then Continue;
          { The screen pass also collects non-casters (terrain for contacts).
            Do not turn standalone ocean surfaces into opaque ray blockers:
            depth reconstruction roundoff then shadows alternating scanlines
            against the same plane. Mixed terrain filters water in AddTriangle. }
          if IsRtxWaterOnly(Shape) then Continue;
          { A masked utility cover sits 8 mm above its continuous receiver.
            Treating the quad as another opaque ground surface projects a dark
            rectangle through the transparent border of the texture. }
          if (Shape.Node<>nil) and (Shape.Node.X3DName=MANHOLE_SHAPE_NAME) then Continue;
          FGroundShape:=IsRtxGround(Shape);
          if not FScreenShadows and not Accept(Shape) and not (FBuildReflections and FGroundShape) then Continue;
          Box:=Shape.BoundingBox.Transform(Scene.WorldTransform);if not Intersects(Box) then Continue;
          FTransform:=RebasedTransform(Scene.WorldTransform,Shape.State.Transform);
          FSurfaceColor:=Vector3(0.48,0.46,0.43);
          if Shape.State.MaterialInfo<>nil then FSurfaceColor:=Shape.State.MaterialInfo.MainColor;
          FBldUV:=nil;FBldMat:=nil;FBldInfo:=nil;FShapeIFS:=nil;
          FFacadeTrim:=(Shape.Node<>nil) and (Shape.Node.X3DName=FacadeTrimShape);
          if Shape.Geometry is TIndexedFaceSetNode then begin
            FShapeIFS:=TIndexedFaceSetNode(Shape.Geometry);
            for I:=0 to FShapeIFS.FdAttrib.Count-1 do
              if FShapeIFS.FdAttrib[I] is TFloatVertexAttributeNode then begin
                Attr:=TFloatVertexAttributeNode(FShapeIFS.FdAttrib[I]);
                if Attr.NameField='bldUV' then FBldUV:=Attr;
                if Attr.NameField='bldInfo' then FBldInfo:=Attr;
                if Attr.NameField='materialId' then FBldMat:=Attr;
              end;
          end;
          if (FBldUV<>nil) and (Shape.Node.Appearance is TAppearanceNode) then begin
            App:=TAppearanceNode(Shape.Node.Appearance);
            for I:=0 to App.FdEffects.Count-1 do if App.FdEffects[I] is TEffectNode then begin
              E:=TEffectNode(App.FdEffects[I]);Field:=E.Field('u_bld_atlas');
              if Field is TSFNode then begin
                TexNode:=TSFNode(Field).Value;
                if (FBuildBuildingAtlas=nil) and (TexNode is TAbstractTextureNode) then begin
                  FBuildBuildingAtlas:=TAbstractTextureNode(TexNode);FBuildBuildingAtlas.KeepExistingBegin;
                end;
                FBuildingGrid:=Vector2(4,4);
                Field:=E.Field('u_bld_grid_cols');if Field is TSFInt32 then FBuildingGrid.X:=TSFInt32(Field).Value;
                Field:=E.Field('u_bld_grid_rows');if Field is TSFInt32 then FBuildingGrid.Y:=TSFInt32(Field).Value;
              end;
            end;
          end;
          Furniture:=(Shape.Node<>nil) and (Shape.Node.X3DName=ROAD_FURNITURE_SHAPE);
          FurnitureUV:=nil;
          Streamed:=(FShapeIFS<>nil) and (FShapeIFS.Coord is TCoordinateNode) and
            (FGroundShape or FShapeIFS.MetadataBoolean['castle.staticMeshWorker'] or
             ((FBldUV<>nil) and (FBldMat<>nil) and (Shape.Node<>nil) and
              (Shape.Node.X3DName='AtlasBuildingComposite')));
          if Streamed and Furniture then begin
            Streamed:=(FShapeIFS.TexCoord is TTextureCoordinateNode) and
              (FShapeIFS.FdTexCoordIndex.Count=0) and
              (TTextureCoordinateNode(FShapeIFS.TexCoord).FdPoint.Count=
               TCoordinateNode(FShapeIFS.Coord).FdPoint.Count);
            if Streamed then FurnitureUV:=TTextureCoordinateNode(FShapeIFS.TexCoord);
          end;
          if Streamed then begin
            if not CollectComposite(FurnitureUV) then begin Dec(FShape);Break;end;
          end else if Furniture then Shape.LocalTriangulate(@AddFurnitureTriangle,False)
          else Shape.LocalTriangulate(@AddTriangle,False);
        end;
        if FShape<Shapes.Count then Break;
        { Upload small batches but build one tile, not overlapping material
          groups. No whole-city CPU snapshot or duplicated upload array. }
        FlushChunk;
        { A single acceleration structure covers the tile. The opaque
          range before this boundary contains street objects. The suffix
          contains buildings. Ground and parked cars have their own ranges. }
        if FilterWorldLayers and not FBuildingPart then begin
          if FBeginBuildingRange(FContext)=0 then raise Exception.Create(string(FErrorText()));
          FBuildingPart:=True;FShape:=0;Continue;
        end;
        if FMeshEnd(FContext)=0 then raise Exception.Create(string(FErrorText()));
        FBuildingPart:=False;FMeshOpen:=False;FreeAndNil(FParkedTile);
      end else if (Casters[FSource] is TTreeShadowSource) and RenderTreesActive and not FRelight and (FBuildReflections or FScreenShadows) then begin
        NativeReady:=TTreeShadowSource(Casters[FSource]).CollectRtxTrees(Self,FCell,FEntry);
        if not NativeReady then Break;
      end;
      Inc(FSource);FShape:=0;FCell:=0;FEntry:=0;
    end;
    if FSource<Casters.Count then Exit;
    if FRasterComparison then UploadCards
    else begin
      if FCardVAO<>0 then glDeleteVertexArrays(1,@FCardVAO);FCardVAO:=0;
      if FCardBuffer<>0 then glDeleteBuffers(1,@FCardBuffer);FCardBuffer:=0;
    end;
    Inc(FBuildID);FSubmittedID:=FBuildID;
    if FStandaloneRaster then begin
      FActiveOrigin:=FBuildOrigin;FActiveFocus:=FLastFocus;FActiveRevision:=FRevision;FActive:=True;FCollecting:=False;
      FActiveSun:=FSun;
      PublishBuildingAtlas;
      FActiveTrees:=FBuildTrees;
      FActiveDeferredTrees:=FDeferredTrees;
      FActiveLayers:=FBuildLayers;
      FActiveFences:=FFenceCount-FSprayCount;FActiveSkipped:=FFenceSkipped;
      FActiveSprays:=FSprayCount;FActiveSpraySkipped:=FSpraySkipped;
      FStats.SceneID:=FBuildID;FStats.Triangles:=FVertexCount div 3;FStats.Cards:=FCardCount;
      FStats.Bytes:=Int64(ALPHA_SIZE)*ALPHA_SIZE*ALPHA_LAYERS+Int64(FVertexCount)*SizeOf(TVector3)+Int64(FCardCount)*SizeOf(TRtxCard);
      Inc(FStats.Builds);FVertices:=nil;FCards:=nil;Exit;
    end;
    FlushChunk;
    { Keep the stationary tail out of the tree relighting cursor. }
    if FFenceCount>0 then begin
      UploadFenceMasks;
      if Length(FCards)<FCardCount+FFenceCount then SetLength(FCards,FCardCount+FFenceCount);
      Move(FFenceCards[0],FCards[FCardCount],FFenceCount*SizeOf(TRtxCard));
    end;
    FFenceValid:=not FRasterComparison;FFenceRevision:=FRevision;FFenceOrigin:=FBuildOrigin;
    if FSceneCommit(FContext,Pointer(FCards),FCardCount+FFenceCount,FSubmittedID)=0 then
      raise Exception.Create(string(FErrorText()));
    FCachedTreeKey:=FBuildTreeKey;
    FHaveSolarTrees:=FSolarCards and FScreenShadows and not FRasterComparison;
    FCollecting:=False;FWaiting:=True;FRelight:=False;
  except
    on E:EShaderPreparationRequired do raise;
    on E:Exception do Fail(E.Message);
  end;
end;
procedure TRtxShadow.UploadFenceMasks;
var S:TGLState;I:Integer;Alpha:array of Byte;OldBuffer,RowLength,SkipPixels,SkipRows:GLint;
begin
  if (FFenceMasksReady and not FSprayDirty) or FStandaloneRaster then Exit;
  if FImageWrite(FContext,0)=0 then raise Exception.Create(string(FErrorText()));
  SaveGL(S);
  glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING,@OldBuffer);
  glGetIntegerv(GL_UNPACK_ROW_LENGTH,@RowLength);
  glGetIntegerv(GL_UNPACK_SKIP_PIXELS,@SkipPixels);
  glGetIntegerv(GL_UNPACK_SKIP_ROWS,@SkipRows);
  try
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,0);
    glPixelStorei(GL_UNPACK_ROW_LENGTH,0);glPixelStorei(GL_UNPACK_SKIP_PIXELS,0);glPixelStorei(GL_UNPACK_SKIP_ROWS,0);
    glBindTexture(GL_TEXTURE_2D_ARRAY,AlphaTexture);
    if FSprayDirty then begin
      for I:=0 to RtxSprayLayers-1 do if Length(FSprayMasks[I])=ALPHA_SIZE*ALPHA_SIZE then
        glTexSubImage3D(GL_TEXTURE_2D_ARRAY,0,0,0,FIRST_SPRAY_LAYER+I,
          ALPHA_SIZE,ALPHA_SIZE,1,GL_RED,GL_UNSIGNED_BYTE,@FSprayMasks[I][0]);
      FSprayDirty:=False
    end;
    if FFenceMasksReady then Exit;
    SetLength(Alpha,ALPHA_SIZE*ALPHA_SIZE);
    for I:=0 to RtxFenceLayers-1 do begin
      if not ReadFenceMask(I,ALPHA_SIZE,Alpha) then begin
        FillChar(Alpha[0],Length(Alpha),0);
        WriteLnLog('RTX','Missing fence mask '+IntToStr(I));
      end;
      glTexSubImage3D(GL_TEXTURE_2D_ARRAY,0,0,0,ALPHA_LAYERS-RtxFenceLayers+I,
        ALPHA_SIZE,ALPHA_SIZE,1,GL_RED,GL_UNSIGNED_BYTE,@Alpha[0]);
    end;
    FFenceMasksReady:=True
  finally
    glPixelStorei(GL_UNPACK_ROW_LENGTH,RowLength);glPixelStorei(GL_UNPACK_SKIP_PIXELS,SkipPixels);glPixelStorei(GL_UNPACK_SKIP_ROWS,SkipRows);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,OldBuffer);
    RestoreGL(S)
  end
end;
function TRtxShadow.AllocateLayer:Integer;
var Pair:specialize TPair<string,TRtxProjection>;Key:string;Oldest:QWord;
begin
  if FSlots.Count<FIRST_SPRAY_LAYER then Exit(FSlots.Count);
  Key:='';Oldest:=High(QWord);Result:=-1;
  for Pair in FSlots do
    if not FActiveLayers[Pair.Value.Layer] and not FBuildLayers[Pair.Value.Layer] and (Pair.Value.Used<Oldest) then begin
      Key:=Pair.Key;Oldest:=Pair.Value.Used;Result:=Pair.Value.Layer;
    end;
  if Result<0 then Exit;
  FSlots.Remove(Key);
end;
procedure TRtxShadow.CopyLOD(const Layer:Integer;Texture:Cardinal;Source:Integer;Seasonal,Fruit:Boolean;Leaf,FruitAmount:Single);
var S:TGLState;
begin
  if not FStandaloneRaster and (FImageWrite(FContext,0)=0) then raise Exception.Create(string(FErrorText()));
  SaveGL(S);
  try
    glBindFramebuffer(GL_FRAMEBUFFER,FFramebuffer);glFramebufferTextureLayer(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,AlphaTexture,0,Layer);
    glDrawBuffer(GL_COLOR_ATTACHMENT0);glReadBuffer(GL_COLOR_ATTACHMENT0);
    if glCheckFramebufferStatus(GL_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then raise Exception.Create('RTX LOD framebuffer is incomplete');
    glViewport(0,0,ALPHA_SIZE,ALPHA_SIZE);glDisable(GL_SCISSOR_TEST);glDisable(GL_FRAMEBUFFER_SRGB_RTX);glDisable(GL_DEPTH_TEST);glDisable(GL_CULL_FACE);glDisable(GL_BLEND);
    glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);glUseProgram(FCopyProgram);glBindVertexArray(FVAO);glBindTexture(GL_TEXTURE_2D_ARRAY,Texture);
    glUniform1i(glGetUniformLocation(FCopyProgram,'source'),0);glUniform1i(glGetUniformLocation(FCopyProgram,'layer'),Source);
    glUniform1i(glGetUniformLocation(FCopyProgram,'seasonal'),Ord(Seasonal));glUniform1i(glGetUniformLocation(FCopyProgram,'fruit'),Ord(Fruit));
    glUniform1i(glGetUniformLocation(FCopyProgram,'coverage'),Ord(FScreenShadows));
    glUniform1f(glGetUniformLocation(FCopyProgram,'leaf'),Leaf);glUniform1f(glGetUniformLocation(FCopyProgram,'fruitAmount'),FruitAmount);
    glDrawArrays(GL_TRIANGLES,0,3);Inc(FBakesThisStep);
  finally RestoreGL(S);end;
end;
procedure TRtxShadow.OrientSolarTree(Index:Integer);
var T:^TRtxSolarTree;C:^TRtxCard;U,O:TVector3;A:Single;View:Integer;
begin
  T:=@FSolarTrees[Index];C:=@FCards[Index];
  A:=FSolarAngle+T^.Phase;A:=A-Floor(A);View:=Floor(A*4+0.5) mod 4;
  U:=FSolarRight*T^.Width;O:=T^.Center-U*0.5;
  C^.Origin:=Vector4(O.X,O.Y,O.Z,T^.Layer[View]);
  C^.U:=Vector4(U.X,U.Y,U.Z,0);C^.V:=Vector4(0,T^.Height,0,0);
  C^.Spare:=Vector4(T^.Phase,T^.RootY,0,0);
end;
procedure TRtxShadow.AppendCard(const P:TRtxProjection;const Position:TVector3;Phase:Single);
var C:TRtxCard;O:TVector3;
begin
  FBuildLayers[P.Layer]:=True;
  O:=Position-FBuildOrigin+P.Origin;
  C:=Default(TRtxCard);C.Origin:=Vector4(O.X,O.Y,O.Z,P.Layer);C.U:=Vector4(P.U.X,P.U.Y,P.U.Z,0);C.V:=Vector4(P.V.X,P.V.Y,P.V.Z,0);C.Spare.X:=Phase;
  C.Spare.Y:=Position.Y-FBuildOrigin.Y;
  if FCardCount>=Length(FCards) then SetLength(FCards,Max(1024,Length(FCards)*2));
  FCards[FCardCount]:=C;Inc(FCardCount);
end;
function TRtxShadow.AddTree(const Instance:TreeModel.TTreeInstance;const Profile:TTreeParams;
  const Position:TVector3;Shared:TTreeRenderer):Boolean;
var Key:string;P:TRtxProjection;Age,View,Source:Integer;
    Phase,Angle:Single;
    Actual:TTreeParams;Frames:TLODFrames;Texture:Cardinal;Seasonal,Fruit:Boolean;
    State:TTreeSeasonState;Right:TVector3;
    Layers:array[0..3] of Integer;FirstView,LastView,J:Integer;Solar:Boolean;
begin
  Result:=False;if not TimeAvailable then Exit;
  Actual:=ResolveTreeParams(Instance,Profile);Phase:=HashUnit(Actual.Seed,10);
  { Reflection and screen-ray cards share the species/age atlas. The screen
    path preserves mean coverage instead of thresholding an averaged crown. }
  if (Shared=nil) or not Shared.ShadowLOD(Profile,Texture,Frames,Seasonal,Fruit) then Exit;
  if Actual.Maturity<0.55 then Age:=0 else if Actual.Maturity<1.8 then Age:=1 else Age:=2;
  Solar:=FScreenShadows and FSolarCards and not FRasterComparison;
  if Solar then begin FirstView:=0;LastView:=3 end else begin
    Angle:=ArcTan2(-FSun.X,-FSun.Z)/(2*Pi)+Phase;
    Angle:=Angle-Floor(Angle);View:=Floor(Angle*4+0.5) mod 4;
    FirstView:=View;LastView:=View;
  end;
  for J:=FirstView to LastView do begin
    Source:=Age*4+J;
    if FTreeLayer[Profile.Species,Source]<>0 then begin
      Inc(FReusedProjections);
      P.Layer:=FTreeLayer[Profile.Species,Source]-1;
      Layers[J]:=P.Layer;
      Continue;
    end;
    Key:='F'+IntToStr(Ord(Profile.Species))+'/'+IntToStr(Source)+'/'+
      IntToStr(Round(FBuildSeason*12))+'/'+IntToStr(Ord(FScreenShadows));
    if not FSlots.TryGetValue(Key,P) then begin
      if not TimeAvailable then Exit;
      P:=Default(TRtxProjection);P.Layer:=AllocateLayer;
      if P.Layer<0 then Exit(True);
      State:=EvaluateTreeSeason(Profile.Species,Profile.LeafColor,FBuildSeason);
      CopyLOD(P.Layer,Texture,Source,Seasonal,Fruit,State.LeafAmount,TreeFruitAmount(Profile.Species,FBuildSeason));
    end else Inc(FReusedProjections);
    P.Used:=FCollectionSerial;FSlots.AddOrSetValue(Key,P);
    Layers[J]:=P.Layer;FBuildLayers[P.Layer]:=True;
    FTreeLayer[Profile.Species,Source]:=P.Layer+1;
  end;
  if Solar then begin
    if FSolarCount=Length(FSolarTrees) then SetLength(FSolarTrees,Max(1024,FSolarCount*2));
    if FCardCount=Length(FCards) then SetLength(FCards,Max(1024,FCardCount*2));
    with FSolarTrees[FSolarCount] do begin
      { The atlas can have a substantial transparent border under the
        trunk. The contact plane must remain stable when its framing or
        orientation changes. Keep the existing 64-byte GPU card layout. }
      RootY:=Position.Y-FBuildOrigin.Y;
      Center:=Position-FBuildOrigin+Vector3(0,Actual.Height*Frames[Age].Y,0);
      Width:=Actual.Height*Frames[Age].X;
      Height:=Actual.Height*(Frames[Age].Z-Frames[Age].Y);
      Layer:=Layers;
    end;
    FSolarTrees[FSolarCount].Phase:=Phase;
    OrientSolarTree(FSolarCount);Inc(FSolarCount);Inc(FCardCount);
    Exit(True);
  end;
  Right:=Vector3(-FSun.Z,0,FSun.X).Normalize;
  P.U:=Right*(Actual.Height*Frames[Age].X);P.V:=Vector3(0,Actual.Height*(Frames[Age].Z-Frames[Age].Y),0);
  P.Origin:=P.U*(-0.5)+Vector3(0,Actual.Height*Frames[Age].Y,0);
  AppendCard(P,Position,Phase);Result:=True;
end;
function TRtxShadow.Trace(const Zones:TRtxZones):Boolean;
var R:LongInt;
begin
  Result:=False;if not FActive or FFailed then Exit;
  FLastZones:=Zones;if FRasterComparison then begin Inc(FStats.Frames);Exit(True);end;
  R:=FTrace(FContext,@Zones[0],FActiveSceneID);
  if R=0 then Inc(FTraceFallbacks);
  if R<0 then Fail(string(FErrorText())) else Result:=R=1;
end;
procedure TRtxShadow.PreparePrograms;
const Project='uniform vec3 origin,du,dv,ray;uniform float rayLength;vec4 projected(vec3 p){p-=origin;return vec4(2.*dot(p,du)/dot(du,du)-1.,2.*dot(p,dv)/dot(dv,dv)-1.,2.*dot(p,ray)/rayLength-1.,1.);}';
var S:TGLState;Shader:UnicodeString;
  procedure PrepareEmissionComposite(Multisample:Boolean);
  var Header,ReadReceiver:string; Id:Cardinal;
  begin
    if Multisample then begin
      if not GL_VERSION_4_0 then Exit;
      Header:='#version 400'#10'uniform sampler2DMS receiver;'#10;
      ReadReceiver:='texelFetch(receiver,ivec2(gl_FragCoord.xy),gl_SampleID)';
    end else begin
      Header:='#version 330'#10'uniform sampler2D receiver;'#10;
      ReadReceiver:='texelFetch(receiver,ivec2(gl_FragCoord.xy),0)';
    end;
    Id:=ProgramFor(Header+SCREEN_EMISSION_GLSL+
      'in vec2 uv;out vec4 color;uniform sampler2D coverage;uniform float strength;'#10+
      'void main(){float s=clamp(texture(coverage,uv).r*strength,0.,1.);'#10+
      '  vec4 surface='+ReadReceiver+';'#10+
      '  color=vec4(surface.rgb*mix(vec3(1.),vec3(.42,.45,.55),s*rzReadShade(surface.a)),surface.a);}'#10);
    glUseProgram(Id);
    glUniform1i(glGetUniformLocation(Id,'coverage'),0);
    glUniform1i(glGetUniformLocation(Id,'receiver'),1);
    FEmissionStrength[Multisample]:=glGetUniformLocation(Id,'strength');
    FEmissionComposite[Multisample]:=Id;
  end;
begin
  SaveGL(S);
  try
    { The version-11 bridge retains pipelines on target resize. Prepare the
      selected screen mode and reflections even before any reflector appears.
      Do not require R8 storage support in the legacy atlas-only mode. Tiny
      staging targets need no real camera; the actual pass resizes images and
      attaches its own FBO. Switching shadow modes reinitializes during loading. }
    if FContext<>nil then begin
      if FScreenShadows and not FScreenProgramsPrepared then begin
        Shader:=UTF8Decode(UriToFilenameSafe('castle-data:/shaders/rtx/screen_shadow.spv'));
        ShaderPipelineCreationRequested('RTX screen soft/hard/filter pipelines',3);
        if FScreenSize(FContext,PWideChar(Shader),1,1)=0 then
          raise Exception.Create(string(FErrorText()));
        FScreenProgramsPrepared:=True;
      end;
      if not FReflectionProgramPrepared then begin
        Shader:=UTF8Decode(UriToFilenameSafe('castle-data:/shaders/rtx/reflection.spv'));
        ShaderPipelineCreationRequested('RTX reflection pipeline',1);
        if FReflectionSize(FContext,PWideChar(Shader),1,1)=0 then
          raise Exception.Create(string(FErrorText()));
        FReflectionProgramPrepared:=True;
      end;
    end;
    if FCardProgram=0 then FCardProgram:=ProgramFor('#version 330'#10'in vec2 uv;flat in vec2 info;uniform sampler2DArray mask;'+CARD_COVERAGE_GLSL+
      'void main(){if(texture(mask,vec3(uv,info.x)).r<threshold(uv,info.y))discard;}',
      '#version 330'#10'layout(location=0)in vec4 base;layout(location=1)in vec4 edgeU;layout(location=2)in vec4 edgeV;layout(location=3)in vec4 spare;out vec2 uv;flat out vec2 info;'+Project+
      'const vec2 corner[6]=vec2[6](vec2(0,0),vec2(1,0),vec2(1,1),vec2(0,0),vec2(1,1),vec2(0,1));void main(){uv=corner[gl_VertexID];info=vec2(base.w,spare.x);gl_Position=projected(base.xyz+uv.x*edgeU.xyz+uv.y*edgeV.xyz);}');
    if FScreenComposite=0 then begin
      FScreenComposite:=ProgramFor('#version 330'#10+
      'in vec2 uv;out vec4 color;uniform sampler2D coverage;uniform float strength;'#10+
      'void main(){float s=texture(coverage,uv).r*strength;'#10+
      'color=vec4(mix(vec3(1.),vec3(.42,.45,.55),clamp(s,0.,1.)),1.);}'#10);
      glUseProgram(FScreenComposite);
      glUniform1i(glGetUniformLocation(FScreenComposite,'coverage'),0);
      FScreenStrengthUniform:=glGetUniformLocation(FScreenComposite,'strength');
      { Compile both supported colour targets during the same shader warm-up.
        The shadow pass must only attenuate daylight. A lit tunnel, a window
        or a lamp receives no extra sun shadow on the emitted fraction. }
      if (GL_VERSION_4_5 or GL_ARB_texture_barrier) and Assigned(glTextureBarrier) then begin
        PrepareEmissionComposite(False);
        PrepareEmissionComposite(True);
      end;
    end;
        if FRgbaCopyProgram=0 then FRgbaCopyProgram:=ProgramFor('#version 330'#10'in vec2 uv;out vec4 color;uniform sampler2D source;void main(){color=texture(source,uv);}');
    if not FStandaloneRaster then FDynamicMeshes.PreparePrograms;
  finally RestoreGL(S) end;
end;
procedure TRtxShadow.UploadCards;
var S:TGLState;OldBuffer:GLint;I:Integer;
begin
  SaveGL(S);glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);
  try
    PreparePrograms;
    if FCardVAO=0 then glGenVertexArrays(1,@FCardVAO);
    if FCardBuffer=0 then glGenBuffers(1,@FCardBuffer);
    glBindVertexArray(FCardVAO);glBindBuffer(GL_ARRAY_BUFFER,FCardBuffer);glBufferData(GL_ARRAY_BUFFER,FCardCount*SizeOf(TRtxCard),Pointer(FCards),GL_STATIC_DRAW);
    for I:=0 to 3 do begin glEnableVertexAttribArray(I);glVertexAttribPointer(I,4,GL_FLOAT,GL_FALSE,SizeOf(TRtxCard),Pointer(PtrUInt(I*16)));glVertexAttribDivisor(I,1);end;
    FRasterCards:=FCardCount;
  finally glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);RestoreGL(S);end;
end;
procedure TRtxShadow.DrawCachedRaster(Zone:Integer);
var S:TGLState;Z:TRtxZone;
  procedure Uniforms(ProgramID:Cardinal);
  begin
    glUseProgram(ProgramID);glUniform3fv(glGetUniformLocation(ProgramID,'origin'),1,@Z.Origin.X);
    glUniform3fv(glGetUniformLocation(ProgramID,'du'),1,@Z.DU.X);glUniform3fv(glGetUniformLocation(ProgramID,'dv'),1,@Z.DV.X);
    glUniform3fv(glGetUniformLocation(ProgramID,'ray'),1,@Z.Ray.X);glUniform1f(glGetUniformLocation(ProgramID,'rayLength'),Z.Ray.W);
  end;
begin
  SaveGL(S);Z:=FLastZones[Zone];
  try
    glEnable(GL_DEPTH_TEST);glDepthFunc(GL_LESS);glDepthMask(GL_TRUE);glDepthRange(0,1);
    glDisable(GL_BLEND);glDisable(GL_CULL_FACE);glColorMask(GL_FALSE,GL_FALSE,GL_FALSE,GL_FALSE);
    Uniforms(FCardProgram);glBindVertexArray(FCardVAO);glBindTexture(GL_TEXTURE_2D_ARRAY,AlphaTexture);glUniform1i(glGetUniformLocation(FCardProgram,'mask'),0);
    glDrawArraysInstanced(GL_TRIANGLES,0,6,FRasterCards);
  finally RestoreGL(S);end;
end;
procedure TRtxShadow.CopyDepth;
var S:TGLState;
begin
  SaveGL(S);
  try
    glUseProgram(FDepthProgram);glBindVertexArray(FVAO);glBindTexture(GL_TEXTURE_2D,FOutputTexture(FContext));
    glUniform1i(glGetUniformLocation(FDepthProgram,'source'),0);glEnable(GL_DEPTH_TEST);glDepthFunc(GL_ALWAYS);glDepthMask(GL_TRUE);glDepthRange(0,1);
    glDisable(GL_CULL_FACE);glDisable(GL_BLEND);glColorMask(GL_FALSE,GL_FALSE,GL_FALSE,GL_FALSE);glDrawArrays(GL_TRIANGLES,0,3);
  finally RestoreGL(S);end;
end;
procedure TRtxShadow.Snapshot(const J:TJSONObject);
var I:Integer;Memory:TJSONArray;Entry:TJSONObject;
begin
  J.Add('active',FActive and not FFailed);J.Add('failed',FFailed);J.Add('error',FError);J.Add('device',FDevice);
  J.Add('cpu_pose_consumer',FOwnCpuPoseConsumer);
  J.Add('collection_paused',FCollectionPaused and FCollecting);
  J.Add('reflection_paused_updates',FPausedUpdates);
  J.Add('collecting',FCollecting and not FCollectionPaused);J.Add('waiting_bvh',FWaiting);J.Add('sources_done',FSource);
  J.Add('active_scene',Int64(FActiveSceneID));J.Add('submitted_scene',Int64(FSubmittedID));
  J.Add('active_trees',Int64(FActiveTrees));J.Add('observed_trees',Int64(FObservedTrees));
  J.Add('pending_trees',FActiveDeferredTrees);J.Add('collecting_pending_trees',FDeferredTrees);
  J.Add('triangles',FStats.Triangles);J.Add('tree_cards',Int64(FStats.Cards)-FActiveFences-FActiveSprays);J.Add('gpu_bytes',FStats.Bytes);
  J.Add('collection_triangles',Int64(FCollectedTriangles+FVertexCount div 3));
  J.Add('collection_peak_bytes',Int64(FPeakCollectionBytes));J.Add('reusing_static',FReuseStatic);
  J.Add('fixed_lod_snapshot',FFixedLodSnapshots);
  J.Add('atlas_expansions',Int64(FReflectionExpansions));
  J.Add('reflection_scope',FScreenShadows or FBuildReflections);
  J.Add('building_yields',Int64(FBuildingYields));J.Add('ground_yields',Int64(FGroundYields));
  J.Add('collection_serial',Int64(FCollectionSerial));J.Add('incomplete_restarts',Int64(FIncompleteRestarts));
  if FStageDiagnostics then begin
    J.Add('raster_revision_changes',Int64(FRasterChanges));J.Add('geometry_revision_changes',Int64(FGeometryChanges));
  end;
  J.Add('trace_ms',FStats.TraceMS);J.Add('build_elapsed_ms',FStats.BuildMS);J.Add('frames',FStats.Frames);J.Add('builds',FStats.Builds);
  J.Add('silhouettes',FSlots.Count);J.Add('individual_tree_bakes',FBakedTrees);J.Add('projection_reuses',FReusedProjections);
  J.Add('cached_raster',FRasterComparison);
  J.Add('vulkan_loaded',FContext<>nil);
  J.Add('vulkan_programs_prepared',(FContext<>nil) and
    (not FScreenShadows or FScreenProgramsPrepared) and FReflectionProgramPrepared);
  J.Add('trace_fallbacks',FTraceFallbacks);J.Add('reflections',FReflections);
  J.Add('reflection_submitted',FReflectionSubmitted);
  J.Add('reflection_idle_updates',FReflectionIdleUpdates);
  J.Add('reflection_frames',FReflectionFrames);J.Add('reflection_error',FReflectionError);
  J.Add('reflection_receiver_pixels',FDebugReceivers);J.Add('reflection_hit_pixels',FDebugHits);
  J.Add('reflection_horizontal_pixels',FDebugHorizontalReceivers);J.Add('reflection_horizontal_hits',FDebugHorizontalHits);
  J.Add('reflection_traced_pixels',FDebugTracedReflections);J.Add('reflection_cached_pixels',FDebugCachedReflections);
  J.Add('reflection_drops',FReflectionDrops);
  J.Add('tree_relights',FRelightCount);
  J.Add('foliage_panels',FActiveSprays);J.Add('foliage_skipped',FActiveSpraySkipped);
  J.Add('fence_panels',FActiveFences);J.Add('fence_skipped',FActiveSkipped);
  J.Add('cached_tree_count',FSolarCount);
  J.Add('active_origin',TJSONArray.Create([FActiveOrigin.X,FActiveOrigin.Y,FActiveOrigin.Z]));
  J.Add('shadow_emission_frames',Int64(FEmissionFrames));
  J.Add('shadow_multisample_emission_frames',Int64(FMultisampleEmissionFrames));
  J.Add('screen_space',FScreenShadows);J.Add('screen_ready',ScreenReady);
  J.Add('screen_frames',FScreenFrames);J.Add('screen_error',FScreenError);
  J.Add('screen_width',FScreenWidth);J.Add('screen_height',FScreenHeight);
  J.Add('screen_cache_reuse',FScreenReuseActive);
  J.Add('reflection_ranges',TJSONArray.Create([FReflectionRanges.X,FReflectionRanges.Y,FReflectionRanges.Z]));
  J.Add('screen_unified',FScreenShadows);J.Add('screen_receiver_limit_m',0);
  J.Add('depth_capture_gpu_ms',FStageGpuMS[0]);J.Add('dynamic_gather_gpu_ms',FStageGpuMS[1]);
  if FReflectionSubmitted then J.Add('reflection_capture_gpu_ms',FStageGpuMS[2])
  else J.Add('reflection_capture_gpu_ms',0);
  J.Add('shadow_composite_gpu_ms',FStageGpuMS[3]);
  J.Add('screen_sun_radius_deg',ScreenSunRadius);J.Add('screen_rays',ScreenRayCount);
  if FDynamicMeshes<>nil then begin
    J.Add('dynamic_posed_shapes',FDynamicMeshes.Posed);
    J.Add('dynamic_instance_shapes',FDynamicMeshes.InstanceShapes);
    J.Add('dynamic_instance_posed_shapes',FDynamicMeshes.InstancePosed);
    J.Add('dynamic_skipped_shapes',FDynamicMeshes.Skipped);
    J.Add('dynamic_filtered_shapes',FDynamicMeshes.Filtered);
    J.Add('dynamic_unique_vertices',FDynamicMeshes.VertexCount);
    J.Add('dynamic_indexed',FDynamicMeshes.IndexedEnabled);
    J.Add('dynamic_local_actors',FDynamicMeshes.LocalActorsEnabled);
    J.Add('dynamic_collected_actor_groups',FDynamicMeshes.ActorCount);
    if FDynamicMeshes.LocalActorsEnabled then
      J.Add('dynamic_actor_count',FDynamicMeshes.ActorCount)
    else J.Add('dynamic_actor_count',0);
    J.Add('dynamic_rigid_actor_count',FDynamicMeshes.RigidActorCount);
  end;
  if FContext<>nil then begin
    J.Add('static_chunks',FCacheStat(FContext,0));J.Add('mesh_builds',FCacheStat(FContext,1));
    J.Add('mesh_cache_hits',FCacheStat(FContext,2));J.Add('static_reuses',FCacheStat(FContext,3));
    J.Add('uploaded_triangles',FCacheStat(FContext,4));J.Add('build_peak_bytes',FCacheStat(FContext,5));
    J.Add('compacted_blas',FCacheStat(FContext,6));J.Add('compaction_saved_bytes',FCacheStat(FContext,7));
    J.Add('early_mesh_reuses',FCacheStat(FContext,8));
    J.Add('parked_instances',FCacheStat(FContext,9));
    J.Add('world_layer_mask',VisibleWorldMask);
    J.Add('parked_view_filter',FilterParkedPlacements);
    J.Add('parked_view_distance',ParkedVisibilityDistance);
    J.Add('parked_model_triangles',FCacheStat(FContext,10));
    J.Add('parked_placed_triangles',FCacheStat(FContext,11));
    J.Add('dynamic_shared_pose_shapes',FDynamicMeshes.SharedPoseShapes);
    if FReflectionSubmitted then J.Add('reflection_ms',FReflectionMS(FContext))
    else J.Add('reflection_ms',0);
    J.Add('gpu_slot_waits',FFrameWaits(FContext));
    J.Add('ground_triangles',FGroundTriangles(FContext));
    J.Add('screen_ms',FScreenMS(FContext));J.Add('screen_bytes',FScreenBytes(FContext));
    J.Add('dynamic_triangles',FDynamicStat(FContext,0));J.Add('dynamic_builds',FDynamicStat(FContext,1));
    J.Add('dynamic_refits',FDynamicStat(FContext,2));J.Add('dynamic_bytes',FDynamicStat(FContext,3));
    J.Add('dynamic_top_builds',FDynamicStat(FContext,4));J.Add('dynamic_top_refits',FDynamicStat(FContext,5));
    J.Add('detailed_timing',FDiagnostic(FContext,0)<>0);
    J.Add('dynamic_blas_ms',FStageMS(FContext,0));J.Add('dynamic_tlas_ms',FStageMS(FContext,1));
    if FReflectionOnly then begin
      J.Add('shadow_ray_ms',0);J.Add('shadow_filter_ms',0);
    end else begin
      J.Add('shadow_ray_ms',FStageMS(FContext,2));J.Add('shadow_filter_ms',FStageMS(FContext,3));
    end;
    J.Add('interop_submit_cpu_ms',FStageMS(FContext,4));
    J.Add('material_upload_bytes',FDiagnostic(FContext,1));J.Add('geometry_hashed_bytes',FDiagnostic(FContext,2));
    J.Add('descriptor_writes',FDiagnostic(FContext,3));J.Add('descriptor_skipped',FDiagnostic(FContext,4));
    J.Add('interop_images',FDiagnostic(FContext,5));
    J.Add('interop_inherited_gl_errors',FDiagnostic(FContext,7));
    J.Add('interop_last_inherited_gl_error',FDiagnostic(FContext,8));
    Memory:=TJSONArray.Create;J.Add('vulkan_buffer_heaps',Memory);
    for I:=0 to Integer(FDiagnostic(FContext,6))-1 do begin
      Entry:=TJSONObject.Create;Memory.Add(Entry);Entry.Add('memory_type',I);
      Entry.Add('bytes',FDiagnostic(FContext,32+I));Entry.Add('flags',FDiagnostic(FContext,64+I));
      Entry.Add('heap',FDiagnostic(FContext,96+I));
    end;
  end;
end;
procedure TRtxShadow.DiagnosticDepth(const J:TJSONObject);
var S:TGLState;Pixels:array of Cardinal;I:Integer;Hash:Cardinal;Z:TJSONArray;
  Depth:array of Single;Mask:array of Byte;P:TVector4;X,Y,Visible,FarVisible,FarShadow,Pack:Integer;
  Distance,MaxDistance:Single;Partial,Levels:Integer;Seen:array[0..255]of Boolean;
  Reuse:array of TVector2;Reused,Occluded:Integer;
  DepthHash,CoverageHash:QWord;DepthBits:Cardinal;DepthNonFinite:Integer;
  { Diagnostic fingerprints only. Word-wise FNV arithmetic wraps by design. }
  {$PUSH}{$Q-}
  procedure MixDepthHash(var Value:QWord;const Word:Cardinal);inline;
  begin Value:=(Value xor QWord(Word))*QWord(1099511628211);end;
  {$POP}
begin
  if (FContext=nil) or not FActive or FRasterComparison then Exit;
  if FScreenShadows then begin
    if (FScreenWidth=0) or (FScreenHeight=0) then Exit;
    { Explicit MCP diagnostic only, never part of ordinary frames. }
    SetLength(Depth,FScreenWidth*FScreenHeight);SetLength(Mask,Length(Depth));
    SetLength(Reuse,Length(Depth));Reused:=0;Occluded:=0;
    SaveGL(S);glGetIntegerv(GL_PACK_ALIGNMENT,@Pack);
    try
      glPixelStorei(GL_PACK_ALIGNMENT,1);glBindTexture(GL_TEXTURE_2D,FScreenTexture(FContext,0));
      glGetTexImage(GL_TEXTURE_2D,0,GL_DEPTH_COMPONENT,GL_FLOAT,Pointer(Depth));
      glBindTexture(GL_TEXTURE_2D,FScreenTexture(FContext,1));glGetTexImage(GL_TEXTURE_2D,0,GL_RED,GL_UNSIGNED_BYTE,Pointer(Mask));
      glBindTexture(GL_TEXTURE_2D,FScreenReuseTexture(FContext));glGetTexImage(GL_TEXTURE_2D,0,GL_RG,GL_FLOAT,Pointer(Reuse));
    finally glPixelStorei(GL_PACK_ALIGNMENT,Pack);RestoreGL(S);end;
    Visible:=0;FarVisible:=0;FarShadow:=0;MaxDistance:=0;Hash:=0;Partial:=0;Levels:=0;FillChar(Seen,SizeOf(Seen),0);
    DepthHash:=QWord($CBF29CE484222325);CoverageHash:=DepthHash;DepthNonFinite:=0;
    MixDepthHash(DepthHash,Cardinal(FScreenWidth));MixDepthHash(DepthHash,Cardinal(FScreenHeight));
    MixDepthHash(CoverageHash,Cardinal(FScreenWidth));MixDepthHash(CoverageHash,Cardinal(FScreenHeight));
    for I:=0 to High(Depth) do begin
      Hash:=((Hash shl 5) or (Hash shr 27)) xor Mask[I];
      if not Seen[Mask[I]] then begin Seen[Mask[I]]:=True;Inc(Levels);end;
      if (Mask[I]>16) and (Mask[I]<239) then Inc(Partial);
      { Reuse the existing D32F readback, including exact float bits and raster
        position. No extra GPU synchronization or ordinary-frame work. }
      Move(Depth[I],DepthBits,SizeOf(DepthBits));MixDepthHash(DepthHash,DepthBits);
      if (DepthBits and $7F800000)=$7F800000 then begin
        Inc(DepthNonFinite);MixDepthHash(CoverageHash,0);Continue;
      end;
      MixDepthHash(CoverageHash,Ord(Depth[I]<1));
      if Depth[I]>=1 then Continue;
      if FScreenReuseActive and (Reuse[I].X>=0) then begin
        if Reuse[I].Y=Depth[I] then Inc(Reused) else Inc(Occluded);
      end;
      Inc(Visible);X:=I mod FScreenWidth;Y:=I div FScreenWidth;
      P:=FScreenCamera.InverseProjection*Vector4((X+0.5)/FScreenWidth*2-1,(Y+0.5)/FScreenHeight*2-1,Depth[I]-1,1);
      if Abs(P.W)<1e-12 then Continue;
      Distance:=Sqrt(Sqr(P.X)+Sqr(P.Y)+Sqr(P.Z))/Abs(P.W);MaxDistance:=Max(MaxDistance,Distance);
      if Distance>500 then begin Inc(FarVisible);if Mask[I]>16 then Inc(FarShadow);end;
    end;
    J.Add('screen_mask_hash',IntToHex(Hash,8));J.Add('screen_visible_pixels',Visible);
    J.Add('screen_depth_hash',IntToHex(DepthHash,16));
    J.Add('screen_depth_coverage_hash',IntToHex(CoverageHash,16));
    J.Add('screen_depth_nonfinite_count',DepthNonFinite);
    J.Add('screen_partial_pixels',Partial);J.Add('screen_coverage_levels',Levels);
    J.Add('screen_far_pixels',FarVisible);J.Add('screen_far_shadow_pixels',FarShadow);
    J.Add('screen_reused_pixels',Reused);J.Add('screen_traced_pixels',Visible-Reused);
    J.Add('screen_live_over_cache_pixels',Occluded);
    J.Add('screen_max_receiver_m',MaxDistance);Exit;
  end;
  SetLength(Pixels,FAtlasSize*FAtlasSize);
  SaveGL(S);
  try
    glBindTexture(GL_TEXTURE_2D,FOutputTexture(FContext));
    glGetTexImage(GL_TEXTURE_2D,0,GL_RED,GL_FLOAT,Pointer(Pixels));
  finally RestoreGL(S);end;
  Hash:=0;
  for I:=0 to High(Pixels) do Hash:=((Hash shl 5) or (Hash shr 27)) xor Pixels[I];
  J.Add('depth_hash',IntToHex(Hash,8));
  Z:=TJSONArray.Create;
  for I:=0 to 3 do begin
    Z.Add(TJSONArray.Create([FLastZones[I].Origin.X,FLastZones[I].Origin.Y,FLastZones[I].Origin.Z,
      FLastZones[I].DU.X,FLastZones[I].DU.Y,FLastZones[I].DU.Z,
      FLastZones[I].DV.X,FLastZones[I].DV.Y,FLastZones[I].DV.Z,
      FLastZones[I].Ray.X,FLastZones[I].Ray.Y,FLastZones[I].Ray.Z,FLastZones[I].Ray.W]));
  end;
  J.Add('zones',Z);
end;
function TRtxShadow.ScreenImage(Index:Integer):Cardinal;
begin
  Result:=0;
  if (FContext=nil) or not ScreenReady or (FScreenWidth=0) then Exit;
  if Index=2 then Result:=FScreenReuseTexture(FContext)
  else if (Index>=0)and(Index<=1) then Result:=FScreenTexture(FContext,Index);
end;

procedure TRtxShadow.RenderScreenShadows(const Params:TRenderParams;Draw:TRtxDrawReflectors);
var S:TGLState;OldView:TRectangle;OldRange:TDepthRange;OldProjection:TMatrix4;
  C:TRtxReflectionCamera;W,H,I:Integer;Shader:UnicodeString;Tex,DynamicTarget,IndexTarget,IndicesDirty:Cardinal;
  Camera,Focus:TVector3;Radius:Single;InverseProjection:TMatrix4Double;
begin
  ClearRtxScreenShadow;
  FScreenReuseActive:=False;
  if FReflectionOnly or not ScreenReady then Exit;
  if (FScreenWorldMask<>VisibleWorldMask)or(FScreenParkedDistance<>ParkedVisibilityDistance)or
    (FScreenLastScene<>FActiveSceneID)or((FScreenLastSun-FActiveSun).Length>0.000001)or
    (FScreenLastFilter<>FScreenFilter)or(FScreenLastSunRadius<>ScreenSunRadius)or(FScreenLastRayCount<>ScreenRayCount) then begin
    Inc(FScreenRevision);FScreenLastScene:=FActiveSceneID;FScreenLastSun:=FActiveSun;FScreenLastFilter:=FScreenFilter;
    FScreenWorldMask:=VisibleWorldMask;FScreenParkedDistance:=ParkedVisibilityDistance;
    FScreenLastSunRadius:=ScreenSunRadius;FScreenLastRayCount:=ScreenRayCount;
  end;
  SaveGL(S);OldView:=RenderContext.Viewport;OldRange:=RenderContext.DepthRange;
  OldProjection:=RenderContext.ProjectionMatrix;Tex:=0;
  Radius:=0;Params.RenderingCamera.InverseMatrixNeeded;
  Camera:=Params.RenderingCamera.InverseMatrix.MultPoint(TVector3.Zero);
  try
    try
      W:=Max(1,OldView.Width);H:=Max(1,OldView.Height);
      if (FScreenFBO=0)or(FScreenWidth<>W)or(FScreenHeight<>H) then begin
        Shader:=UTF8Decode(UriToFilenameSafe('castle-data:/shaders/rtx/screen_shadow.spv'));
        if FScreenSize(FContext,PWideChar(Shader),W,H)=0 then raise Exception.Create(string(FErrorText()));
        if FScreenFBO=0 then glGenFramebuffers(1,@FScreenFBO);
        glBindFramebuffer(GL_FRAMEBUFFER,FScreenFBO);
        glFramebufferTexture2D(GL_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,FScreenTexture(FContext,0),0);
        glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,FScreenReuseTexture(FContext),0);
        glDrawBuffer(GL_COLOR_ATTACHMENT0);glReadBuffer(GL_NONE);
        if glCheckFramebufferStatus(GL_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then raise Exception.Create('Screen shadow depth framebuffer incomplete');
        FScreenWidth:=W;FScreenHeight:=H;
      end else glBindFramebuffer(GL_FRAMEBUFFER,FScreenFBO);
      RenderContext.Viewport:=Rectangle(0,0,W,H);RenderContext.DepthRange:=drFar;
      RenderContext.DepthBufferUpdate:=True;RenderContext.DepthTest:=True;
      glEnable(GL_DEPTH_TEST);glDepthMask(GL_TRUE);glDepthFunc(GL_LEQUAL);
      glDisable(GL_SCISSOR_TEST);glDisable(GL_BLEND);
      glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);glClearColor(-1,1,0,0);
      glClearDepth(1);glClear(GL_DEPTH_BUFFER_BIT or GL_COLOR_BUFFER_BIT);
      glColorMask(GL_FALSE,GL_FALSE,GL_FALSE,GL_FALSE);
      { Same camera, alpha tests and posed vertices as the colour pass. A light
        camera's depth-only pass omits non-casting ground and is unsuitable. }
      RtxScreenCapturing:=True;
      BeginStage(0);
      try Draw(Params);finally RtxScreenCapturing:=False;EndStage(0);end;
      BeginStage(1);
      try
      FDynamicMeshes.Collect(FDynamicCasters,FActiveOrigin,Params);
      if FDynamicMeshes.IndexedEnabled then
        DynamicTarget:=FDynamicBufferIndexed(FContext,FDynamicMeshes.Triangles,FDynamicMeshes.VertexCount,
          FDynamicMeshes.TopologyVersion,IndexTarget,IndicesDirty)
      else DynamicTarget:=FDynamicBuffer(FContext,FDynamicMeshes.Triangles);
      if (FDynamicMeshes.Triangles>0) and (DynamicTarget=0) then raise Exception.Create(string(FErrorText()));
      if FDynamicMeshes.IndexedEnabled then
        FDynamicMeshes.UploadIndexed(DynamicTarget,IndexTarget,IndicesDirty<>0)
      else FDynamicMeshes.Upload(DynamicTarget);
      if FDynamicMeshes.LocalActorsEnabled and (FDynamicMeshes.Triangles>0) then begin
        if FDynamicActors(FContext,FDynamicMeshes.ActorsPointer,FDynamicMeshes.ActorCount)=0 then
          raise Exception.Create(string(FErrorText()));
        if FDynamicActorRevisions(FContext,FDynamicMeshes.ActorRevisionsPointer,FDynamicMeshes.ActorCount)=0 then
          raise Exception.Create(string(FErrorText()));
      end;
      finally EndStage(1);end;
      if not Matrix4Double(OldProjection).TryInverse(InverseProjection) then raise Exception.Create('Screen shadow projection is singular');
      { Reconstruct using (windowDepth - 1). Fold drFar into the inverse in
        Double; subtracting near-equal terms per pixel loses distant depth. }
      for I:=0 to 3 do begin
        InverseProjection.Data[3,I]:=InverseProjection.Data[3,I]+InverseProjection.Data[2,I];
        InverseProjection.Data[2,I]:=InverseProjection.Data[2,I]*(2.0/0.9);
      end;
      C.InverseProjection:=Matrix4(InverseProjection);
      Params.RenderingCamera.InverseMatrixNeeded;C.InverseView:=Params.RenderingCamera.InverseMatrix;
      for I:=0 to 2 do C.InverseView.Data[3,I]:=Double(C.InverseView.Data[3,I])-FActiveOrigin.Data[I];
      Focus:=FActiveFocus-FActiveOrigin;
      C.Sun:=Vector4(-FActiveSun.X,-FActiveSun.Y,-FActiveSun.Z,0);C.Horizon:=Vector4(Focus.X,Focus.Y,Focus.Z,0);
      C.Zenith:=Vector4(Tan(DegToRad(ScreenSunRadius)),RTX_SCREEN_MAX_RAY_DISTANCE,ScreenRayCount,0);
      C.DepthRange:=Vector4(0.1,0.9,Ord(RtxScreenReceiverBounds),Ord(FScreenReuseActive));
      if Assigned(FWorldVisibility) then FWorldVisibility(FContext,FScreenWorldMask);
      if Assigned(FParkedVisibility) then FParkedVisibility(FContext,FScreenParkedDistance);
      FScreenCamera:=C;
      I:=FScreenTrace(FContext,@C,FActiveSceneID);
      if I<>1 then raise Exception.Create('Screen shadow trace unavailable: '+string(FErrorText()));
      Tex:=FScreenTexture(FContext,1);Inc(FScreenFrames);
    except
      on E:EShaderPreparationRequired do raise;
      on E:Exception do begin
      Fail(E.Message);FScreenError:=E.Message;WritelnWarning('RTX screen shadows',E.Message);
    end;end;
  finally
    RtxScreenCapturing:=False;
    RenderContext.Viewport:=OldView;RenderContext.DepthRange:=OldRange;RenderContext.ProjectionMatrix:=OldProjection;
    RestoreGL(S);
    RtxScreenTexture:=Tex;RtxScreenView:=Vector4(OldView.Left,OldView.Bottom,OldView.Width,OldView.Height);
    Focus:=FActiveFocus-Camera;RtxScreenFocus:=Vector4(Focus.X,Focus.Y,Focus.Z,Radius);
  end;
end;
procedure TRtxShadow.CompositeScreenShadows;
var
  S:TGLState;
  Multisample:Boolean;
  Receiver,Kind,Samples,OldMS:GLint;
begin
  if (RtxScreenTexture=0) or not ScreenReady then Exit;
  BeginStage(3);
  SaveGL(S,2);
  Receiver:=0; Multisample:=False; OldMS:=0;
  try
    PreparePrograms;
    if FVAO=0 then glGenVertexArrays(1,@FVAO);
    glBindVertexArray(FVAO);
    glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,RtxScreenTexture);
    glDisable(GL_DEPTH_TEST);glDepthMask(GL_FALSE);glDisable(GL_CULL_FACE);
    if S.ScreenEmission and (S.Core.DrawFbo<>0) and (FEmissionComposite[False]<>0) then begin
      glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,
        GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE,@Kind);
      if Kind=GL_TEXTURE then begin
        glGetIntegerv(GL_SAMPLES,@Samples);
        Multisample:=Samples>0;
        if FEmissionComposite[Multisample]<>0 then
          glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,
            GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME,@Receiver);
      end;
    end;
    if Receiver<>0 then begin
      { ARB_texture_barrier: one oversized triangle, exactly one fetch from
        the destination texel (same sample with MSAA) and one write. Never
        filter this attachment or read neighbours. No colour copy or extra pass. }
      glActiveTexture(GL_TEXTURE1);
      if Multisample then begin
        glGetIntegerv(GL_TEXTURE_BINDING_2D_MULTISAMPLE,@OldMS);
        glBindTexture(GL_TEXTURE_2D_MULTISAMPLE,Receiver);
      end else glBindTexture(GL_TEXTURE_2D,Receiver);
      glUseProgram(FEmissionComposite[Multisample]);
      glUniform1f(FEmissionStrength[Multisample],FScreenStrength);
      glDisable(GL_BLEND);
      glTextureBarrier();
      Inc(FEmissionFrames);
      if Multisample then Inc(FMultisampleEmissionFrames);
    end else begin
      glUseProgram(FScreenComposite);
      glUniform1f(FScreenStrengthUniform,FScreenStrength);
      glEnable(GL_BLEND);glBlendEquationSeparate(GL_FUNC_ADD,GL_FUNC_ADD);
      glBlendFuncSeparate(GL_ZERO,GL_SRC_COLOR,GL_ZERO,GL_ONE);
    end;
    glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_FALSE);
    glDrawArrays(GL_TRIANGLES,0,3);
  finally
    if Multisample and (Receiver<>0) then begin
      glActiveTexture(GL_TEXTURE1);
      glBindTexture(GL_TEXTURE_2D_MULTISAMPLE,OldMS);
    end;
    RestoreGL(S);
    EndStage(3);
  end;
end;
procedure TRtxShadow.RenderReflections(const Params:TRenderParams;Draw:TRtxDrawReflectors);
var S:TGLState;OldView:TRectangle;OldRange:TDepthRange;C:TRtxReflectionCamera;
  W,H,I:Integer;Shader:UnicodeString;Tex:Cardinal;R:LongInt;OldProjection:TMatrix4;
  ConfigureTarget:Boolean;
  DebugPixels:array of TVector4;DebugHorizontal:array of Boolean;
  DebugDepth:array of Single;Eye:TVector4;Distance:Single;
begin
  FReflectionSubmitted:=False;FReflectionDeclined:=False;
  if not GetReflectionsReady then begin
    SetRtxMaterialPass(False,0,Vector4(0,0,1,1));Exit;
  end;
  if Assigned(FReflectionPreflight) and not FReflectionPreflight(Params) then begin
    FReflectionDeclined:=FReflectionOnly;
    SetRtxMaterialPass(False,0,Vector4(0,0,1,1));Exit;
  end;
  SaveGL(S);OldView:=RenderContext.Viewport;OldRange:=RenderContext.DepthRange;OldProjection:=RenderContext.ProjectionMatrix;
  Tex:=0;
  try
    try
      W:=Max(1,OldView.Width div 2);H:=Max(1,OldView.Height div 2);
      ConfigureTarget:=(FReflectionFBO=0)or(FReflectionWidth<>W)or(FReflectionHeight<>H);
      if ConfigureTarget then begin
        Shader:=UTF8Decode(UriToFilenameSafe('castle-data:/shaders/rtx/reflection.spv'));
        if FReflectionSize(FContext,PWideChar(Shader),W,H)=0 then raise Exception.Create(string(FErrorText()));
        { A GL name may be recycled after resize; the newly allocated atlas
          still needs uploading even if it happens to have the old name. }
        FUploadedAtlas:=0;
      end;
      if FReflectionFBO=0 then glGenFramebuffers(1,@FReflectionFBO);
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FReflectionFBO);
      if (FUploadedAtlas<>FReflectionTexture(FContext,3)) and (FBuildingAtlas<>nil) then begin
        if FImageWrite(FContext,1)=0 then raise Exception.Create(string(FErrorText()));
        ConfigureTarget:=True;
        PreparePrograms;
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,0,0);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,FReflectionTexture(FContext,3),0);
        glViewport(0,0,1024,1024);glDisable(GL_DEPTH_TEST);glDisable(GL_SCISSOR_TEST);glDisable(GL_BLEND);glDisable(GL_CULL_FACE);glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
        if TTextureResources.Bind(FBuildingAtlas,0) then begin
          glUseProgram(FRgbaCopyProgram);glBindVertexArray(FVAO);glUniform1i(glGetUniformLocation(FRgbaCopyProgram,'source'),0);glDrawArrays(GL_TRIANGLES,0,3);
          FUploadedAtlas:=FReflectionTexture(FContext,3);
        end;
        RestoreGL(S);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FReflectionFBO);
      end;
      if ConfigureTarget then begin
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,FReflectionTexture(FContext,0),0);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,FReflectionTexture(FContext,1),0);
        if glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then raise Exception.Create('Reflection framebuffer incomplete');
        FReflectionWidth:=W;FReflectionHeight:=H;
      end;
      RenderContext.Viewport:=Rectangle(0,0,W,H);RenderContext.DepthRange:=drFar;
      RenderContext.DepthBufferUpdate:=True;RenderContext.DepthTest:=True;
      { The atlas upload above uses raw GL. Reassert the depth state even when
        CGE's cache already believes it is enabled. }
      glEnable(GL_DEPTH_TEST);glDepthMask(GL_TRUE);glDepthFunc(GL_LEQUAL);
      glDisable(GL_SCISSOR_TEST);glDisable(GL_BLEND);glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);glClearColor(0,0,0,0);glClearDepth(1);glClear(GL_COLOR_BUFFER_BIT or GL_DEPTH_BUFFER_BIT);
      SetRtxMaterialPass(True,0,Vector4(0,0,W,H));BeginStage(2);
      try Draw(Params);finally EndStage(2);end;
      if not OldProjection.TryInverse(C.InverseProjection) then raise Exception.Create('Reflection camera projection is singular');
      Params.RenderingCamera.InverseMatrixNeeded;C.InverseView:=Params.RenderingCamera.InverseMatrix;
      for I:=0 to 2 do C.InverseView.Data[3,I]:=Double(C.InverseView.Data[3,I])-FActiveOrigin.Data[I];
      C.Sun:=Vector4(-FActiveSun.X,-FActiveSun.Y,-FActiveSun.Z,0);C.Horizon:=Vector4(0.52,0.68,0.82,0);C.Zenith:=Vector4(0.15,0.3,-DaylightPalette.Z,0);C.DepthRange:=Vector4(0.1,0.9,0,0);
      C.Horizon.W:=FReflectionRanges.X;C.Zenith.W:=FReflectionRanges.Y;C.Sun.W:=FReflectionRanges.Z;
      C.DepthRange.W:=Ord(FReflectionRanges.X>0);
      if Assigned(FWorldVisibility) then FWorldVisibility(FContext,VisibleWorldMask);
      if Assigned(FParkedVisibility) then FParkedVisibility(FContext,ParkedVisibilityDistance);
      R:=FReflect(FContext,@C,FActiveSceneID);
      if R<0 then raise Exception.Create(string(FErrorText()));
      if R=1 then begin Tex:=FReflectionTexture(FContext,2);FReflectionSubmitted:=True;Inc(FReflectionFrames);end
      else Inc(FReflectionDrops);
      if FDebugReflections and (Tex<>0) then begin
        FDebugReflections:=False;SetLength(DebugPixels,W*H);SetLength(DebugHorizontal,W*H);
        FDebugReceivers:=0;FDebugHits:=0;FDebugHorizontalReceivers:=0;FDebugHorizontalHits:=0;
        FDebugTracedReflections:=0;FDebugCachedReflections:=0;SetLength(DebugDepth,W*H);
        glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,FReflectionTexture(FContext,1));
        glGetTexImage(GL_TEXTURE_2D,0,GL_DEPTH_COMPONENT,GL_FLOAT,Pointer(DebugDepth));
        glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,FReflectionTexture(FContext,0));
        glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,Pointer(DebugPixels));
        for I:=0 to High(DebugPixels) do begin
          DebugHorizontal[I]:=(DebugPixels[I].W>0.005)and(DebugPixels[I].Y>0.98);
          if (DebugPixels[I].W>0.005)and(DebugDepth[I]<0.9999999) then begin
            Inc(FDebugReceivers);
            Eye:=C.InverseProjection*Vector4(((I mod W)+0.5)/W*2-1,((I div W)+0.5)/H*2-1,
              ((DebugDepth[I]-0.1)/0.9)*2-1,1);
            Distance:=-Eye.Z/Eye.W;
            if (DebugPixels[I].W<1.5)and(FReflectionRanges.X>0)and(Distance>FReflectionRanges.X)and
              ((Distance<FReflectionRanges.Y)or(Distance>FReflectionRanges.Z))then Inc(FDebugCachedReflections)
            else Inc(FDebugTracedReflections);
          end;
          if DebugHorizontal[I]then Inc(FDebugHorizontalReceivers);
        end;
        glBindTexture(GL_TEXTURE_2D,Tex);glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,Pointer(DebugPixels));
        for I:=0 to High(DebugPixels) do if DebugPixels[I].W>0.005 then begin
          Inc(FDebugHits);if DebugHorizontal[I]then Inc(FDebugHorizontalHits);
        end;
      end;
    except
      on E:EShaderPreparationRequired do raise;
      on E:Exception do begin FReflectionError:=E.Message;WritelnWarning('RTX reflections',E.Message);end;
    end;
  finally
    RenderContext.Viewport:=OldView;RenderContext.DepthRange:=OldRange;RenderContext.ProjectionMatrix:=OldProjection;
    RestoreGL(S);
    SetRtxMaterialPass(False,Tex,Vector4(OldView.Left,OldView.Bottom,OldView.Width,OldView.Height));
  end;
end;
{$endif}
function TRtxShadow.ReflectionImage(Index:Integer):Cardinal;
begin
  Result:=0;
  {$ifndef OpenGLES}
  if (FContext<>nil)and ReflectionsReady and(FReflectionWidth>0)and
    Assigned(FReflectionTexture)and(Index>=0)and(Index<=2)then
    Result:=FReflectionTexture(FContext,Index);
  {$endif}
end;
function TRtxShadow.TryGetScreenCasterRay(out ToSun:TVector3;
  out MaxRayDistance,ConeTangent:Single):Boolean;
begin
  ToSun:=TVector3.Zero;MaxRayDistance:=0;ConeTangent:=0;
  {$ifdef OpenGLES}
  Result:=False;
  {$else}
  Result:=GetScreenReady and (FActiveSun.Length>0.000001);
  if Result then begin
    ToSun:=-FActiveSun;
    MaxRayDistance:=RTX_SCREEN_MAX_RAY_DISTANCE;
    ConeTangent:=Tan(DegToRad(ScreenSunRadius));
    Result:=(ConeTangent>=0) and not IsInfinite(ConeTangent);
  end;
  {$endif}
end;
procedure TRtxShadow.DeferTrees(Count:Integer);
begin Inc(FDeferredTrees,Count);end;
end.

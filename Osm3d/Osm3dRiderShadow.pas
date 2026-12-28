unit Osm3dRiderShadow;
{$ifdef ANDROID}{$define OpenGLES}{$endif}

{$mode objfpc}{$H+}

interface

uses Osm3dShadowPolicy, Generics.Collections, X3DNodes, X3DFields, CastleVectors, CastleTransform, CastleViewport, CastleRenderOptions, CastleShapes, Osm3dShadowProbe, Osm3dRtxShadow, Osm3dShadowLayout, Osm3dForestShadowCache, Osm3dMotionPrefetch, Osm3dTemporalShadow, Osm3dGpuTimer, Osm3dShadowSchedule, fpjson;

type
  TRiderShadowMatrices = array[0..3] of TMatrix4;
  TProjectedShadowBounds = record
    Caster: TCastleTransform;
    MinX, MaxX, MinY, MaxY, MinD, MaxD: Single;
  end;

  { Additional viewports share the depth atlas, but use their own receiver
    coordinates. Restore the previous binding for subsequent UI viewports. }
  TRiderShadowViewport = class(TCastleViewport)
  protected
    procedure RenderWithoutScreenEffects; override;
  end;

  { Raw OpenGL receivers borrow the same atlas and shader as CGE ground.
    Uniform locations are cached once per program; no extra shadow image. }
  TGroundShadowGLBinding = class
  private
    FSampler,FStrength,FAtlas,FWorldShadows,FTexel,FBias,FFilter: LongInt;
    FScreenActive:LongInt;
    FZones: array[0..3] of LongInt;
  public
    constructor Create(const ProgramHandle: Cardinal);
    procedure Bind(const TextureUnit: Cardinal);
  end;

  { One physical depth image owned by the ride, independent of any bike. }
  TRiderShadowAtlas = class
  private
    FMap: TGeneratedShadowMapNode;
    FLight: TDirectionalLightNode;
    FOptions: TCastleRenderOptions;
    FCasters, FSelected, FWorldCasters: TCastleTransformList;
    FWorldSet: specialize TDictionary<TCastleTransform,Boolean>;
    FWorldMembership: array of TCastleTransform;
    FBounds: array of TProjectedShadowBounds;
    FProbe: TShadowGroundProbe;
    FProbePoint, FProbeClip: TVector3;
    FProbeEnabled: Boolean;
    FRenderingZone, FProbeZone: Integer;
    FFocus: TVector3;
    FWorldSelected, FRidersSelected: TCastleTransformList;
    FWorldShadows: Boolean;
    FWorldShapeCount: Integer;
    FViewport: TCastleViewport;
    FZoneCasterCount: array[0..3] of Integer;
    FVisibleCasterCount: Integer;
    FSubmitMilliseconds: Double;
    FMeasureStages:Boolean;
    FStageCpuMS:array[0..8]of Double;
    FRenderSerial, FCaptures, FCacheDraws: QWord;
    FAtlasSize, FTileSize, FFilter: Integer;
    FZoneHalfExtent: array[0..3] of Single;
    FWorldDistance: Single;
    FAvatarReceiver: Boolean;
    FLayout: TShadowReceiverLayout;
    FMotion:TMotionPrefetch;
    FForwardExtension:Single;
    FRtx:TRtxShadow;
    FFrameRendered,FReflectionOnly,FReuseReflectionScene,FPrewarming:Boolean;
    FRasterPasses:Integer;
    FScreenFramesAtStart:QWord;
    FForest:TForestShadowCache;
    FTemporal:TTemporalWorldShadow;
    FPartitionCasters:TCastleTransformList;
    FBlendedCasters:array of TCastleRenderOptions;
    FMembershipRevision:QWord;
    FShadowTimer:TAsyncGpuTimer;
    FShadowGpuMS,FShadowGpuSumMS:Double;
    FShadowGpuSamples:QWord;
    FTreeCasters,FTreesSelected:TCastleTransformList;
    FShadowMinDepth,FShadowMaxDepth:Single;
    FRtxRequested,FFrameRtx,FRtxRasterComparison,FRtxReflections,FRtxScreenShadows,FFrameScreen:Boolean;
    FRtxRevision:QWord;
    function ScreenSubmitted:Boolean;
    function FrameMode:TShadowMode;
    function GetFrameBackend:TRtxShadow;
    procedure RenderSelected(const Camera: TRenderingCamera);
    procedure RenderWorldDepth(const Camera:TRenderingCamera;Casters:TCastleTransformList);
    procedure RenderPartition(const Camera: TRenderingCamera);
    procedure RenderStatic(const Camera: TRenderingCamera);
    procedure ContextClose(Sender: TObject);
    function AcceptShadowShape(const Shape: TShape): Boolean;
  public
    const
      AtlasSize = 2048;
      TileSize = AtlasSize div 2;
      ZoneHalfExtent: array[0..3] of Single = (4, 10, 40, 160);
    constructor Create;
    destructor Destroy; override;
    procedure Configure(const ASize, AFilter, ADistance: Integer);
    procedure PreparePrograms;
    { Borrowed caster lists are valid for one frame, even across suspend/resume. }
    procedure BeginFrame(const Plan:TShadowPlan; SunDown:Boolean=False; Prewarming:Boolean=False);
    property ReflectionOnly:Boolean read FReflectionOnly;
    property ReuseReflectionScene:Boolean read FReuseReflectionScene;
    function PreparationStatus:TShadowStatus;
    procedure Suspend;
    procedure Render(const Viewport: TCastleViewport;
      const Focus, SunDirection: TVector3; const Strength: Single);
    procedure SetGroundProbe(const Point: TVector3; const Enabled: Boolean;
      const ResetOnDisable: Boolean = True);
    function GroundCoverage(const Point: TVector3): Single;
    function TryGroundCoverage(const Point: TVector3; out Value: Single): Boolean;
    function DebugInfo: String;
    procedure RtxSnapshot(const J:TJSONObject);
    function TryGetScreenCasterRay(out ToSun:TVector3;
      out MaxRayDistance,ConeTangent:Single):Boolean;
    property RtxRequested:Boolean read FRtxRequested write FRtxRequested;
    property RtxBackend:TRtxShadow read GetFrameBackend;
    property RtxRevision:QWord read FRtxRevision write FRtxRevision;
    property RtxRasterComparison:Boolean read FRtxRasterComparison write FRtxRasterComparison;
    property RtxReflections:Boolean read FRtxReflections write FRtxReflections;
    property RtxScreenShadows:Boolean read FRtxScreenShadows write FRtxScreenShadows;
    property Casters: TCastleTransformList read FCasters;
    property WorldCasters: TCastleTransformList read FWorldCasters;
    property WorldShadows: Boolean read FWorldShadows write FWorldShadows;
    { Render's Focus is the avatar ground point (or a ground-height reference
      in Studio). Camera position/direction come from the actual viewport. }
    property AvatarReceiver: Boolean read FAvatarReceiver write FAvatarReceiver;
  end;

  { One session-wide binding, shared by all streamed ground appearances.
    Instances unregister themselves when their owning atlas/cache is released. }
  TRiderShadowGroundEffect = class(TEffectNode)
  private
    FNext: TRiderShadowGroundEffect;
    FMap: TSFNode;
    FProxy: TShaderTextureNode;
    FScreenActive:TSFFloat;
    FMatrix: TSFMatrix4f;
    FMatrices: array[0..3] of TSFMatrix4f;
    FAtlas, FWorldShadowsUniform: TSFFloat;
    FBias: TSFVec4f;
    FReceiverCamera: TSFVec3f;
    FTexel, FStrength, FFilter: TSFFloat;
    FFragment: TEffectPartNode;
    FSource: String;
    FEnabled: Boolean;
    FAtlasSource, FCatalogOnly: Boolean;
    procedure UnregisterReceiver;
    procedure SelectSource(const HasMap, UseAtlas: Boolean);
    procedure Sync(const AllowBindingChanges: Boolean = True);
  public
    constructor Create(const AX3DName: String = ''; const ABaseUrl: String = ''); override;
    destructor Destroy; override;
    procedure SetGroundFragment(const Part: TEffectPartNode);
    { Only for the offline material catalogue. Call first before Scene.Load. }
    procedure SetCatalogVariant(const WithAtlas: Boolean);
  end;

{ Call on the render/main thread, after moving/posing the rider.
  Clear before destroying its light. No readback or static-mask rebuild. }
procedure SetGroundRiderShadow(const Map: TGeneratedShadowMapNode;
  const WorldToClip: TMatrix4; const Strength: Single; const AtlasMode: Boolean = False; const WorldShadows: Boolean = False);
{ Keep the compiled sampler binding while the rider's depth pass is disabled. }
procedure HideGroundRiderShadow;
procedure ClearGroundRiderShadow;
procedure SetGroundRiderShadowCamera(const Position: TVector3);
procedure SyncScreenShadowReceivers;
{ Explicit frame-capture diagnostics only; no readback or normal-frame cost. }
procedure GroundShadowDiagnosticSnapshot(const Dest:TJSONObject);
procedure MarkWorldShadowCaster(const Shape: TShapeNode);
function IsWorldShadowCaster(const Shape: TX3DNode): Boolean;

{ Rebase the projector in Double once per zone, before converting its
  translation to GPU Single. Per-fragment world-coordinate subtraction loses
  the millimetres needed by the nearest 1024-texel shadow zone. }
function RelativeShadowMatrix(const WorldToClip:TMatrix4; const Camera:TVector3):TMatrix4;

{ Shared shader implementation for receivers outside CGE's effect pipeline. }
function GroundRiderShadowGLSL: String;


const
  RIDER_SHADOW_GLSL =
    'uniform float gc_screen_active;' + #10 +
    '#ifdef GC_RIDER_SHADOW' + #10 +
    '#ifdef GC_RIDER_ATLAS' + #10 +
    'uniform sampler2D gc_rider_map;' + #10 +
    '#else' + #10 +
    'uniform sampler2DShadow gc_rider_map;' + #10 +
    '#endif' + #10 +
    'uniform mat4 gc_rider_world_to_clip;' + #10 +
    'uniform mat4 gc_rider_zone0, gc_rider_zone1, gc_rider_zone2, gc_rider_zone3;' + #10 +
    'uniform float gc_rider_atlas;' + #10 +
    'uniform float gc_rider_world_shadows;' + #10 +
    'uniform float gc_rider_texel;' + #10 +
    'uniform float gc_rider_strength;' + #10 +
    'uniform float gc_rider_filter;' + #10 +
    'uniform vec4 gc_rider_bias;' + #10 +
    'vec3 gc_zonePosition(int zone, vec3 world) {' + #10 +
    '  vec4 w = vec4(world, 1.0);' + #10 +
    '  vec4 p;' + #10 +
    '  if (zone == 0) p = gc_rider_zone0 * w;' + #10 +
    '  else if (zone == 1) p = gc_rider_zone1 * w;' + #10 +
    '  else if (zone == 2) p = gc_rider_zone2 * w;' + #10 +
    '  else p = gc_rider_zone3 * w;' + #10 +
    '  return p.xyz / p.w * 0.5 + 0.5;' + #10 +
    '}' + #10 +
    '#ifdef GC_SURFACE_RECEIVER' + #10 +
    'vec3 gc_shadowDx, gc_shadowDy;' + #10 +
    'vec3 gc_zoneDelta(int zone, vec3 delta) {' + #10 +
    '  vec4 w = vec4(delta,0.0);' + #10 +
    '  if (zone == 0) return (gc_rider_zone0*w).xyz*0.5;' + #10 +
    '  if (zone == 1) return (gc_rider_zone1*w).xyz*0.5;' + #10 +
    '  if (zone == 2) return (gc_rider_zone2*w).xyz*0.5;' + #10 +
    '  return (gc_rider_zone3*w).xyz*0.5;' + #10 +
    '}' + #10 +
    '#endif' + #10 +
    'float gc_zoneShadow(int zone, vec3 p) {' + #10 +
    '#ifdef GC_RIDER_ATLAS' + #10 +
    '  int size = textureSize(gc_rider_map, 0).x;' + #10 +
    '  int tile = size / 2;' + #10 +
    '  ivec2 lo = ivec2(zone % 2, zone / 2) * tile;' + #10 +
    '  ivec2 hi = lo + ivec2(tile - 1);' + #10 +
    '  vec2 at = vec2(lo) + p.xy * float(tile) - 0.5;' + #10 +
    '  vec2 plane = vec2(0.0);' + #10 +
    '#ifdef GC_SURFACE_RECEIVER' + #10 +
    '  vec3 px = gc_zoneDelta(zone,gc_shadowDx), py = gc_zoneDelta(zone,gc_shadowDy);' + #10 +
    '  float det = px.x*py.y-px.y*py.x;' + #10 +
    '  if (abs(det)>1e-12)' + #10 +
    '    plane = clamp(vec2(px.z*py.y-py.z*px.y, py.z*px.x-px.z*py.x)/det, vec2(-16.0),vec2(16.0));' + #10 +
    '#endif' + #10 +
    '  if (gc_rider_filter < 1.5) {' + #10 +
    '    ivec2 q = clamp(ivec2(floor(at+0.5)), lo, hi);' + #10 +
    '    float d = texelFetch(gc_rider_map, q, 0).r;' + #10 +
    '    float ref = p.z + dot(plane,(vec2(q-lo)+0.5)/float(tile)-p.xy);' + #10 +
    '    return ref-gc_rider_bias[zone] > d ? 1.0 : 0.0;' + #10 +
    '  }' + #10 +
    '  int taps = gc_rider_filter < 4.5 ? 2 : 4;' + #10 +
    '  ivec2 first = ivec2(floor(at)) - ivec2(taps / 2 - 1);' + #10 +
    '  vec2 f = fract(at);' + #10 +
    '  float shadow = 0.0;' + #10 +
    '  for (int y = 0; y < taps; ++y)' + #10 +
    '    for (int x = 0; x < taps; ++x) {' + #10 +
    '      ivec2 q = clamp(first + ivec2(x,y), lo, hi);' + #10 +
    '      float d = texelFetch(gc_rider_map, q, 0).r;' + #10 +
    '      float ref = p.z + dot(plane,(vec2(q-lo)+0.5)/float(tile)-p.xy);' + #10 +
    '      float wx = x == 0 ? 1.0-f.x : (x == taps-1 ? f.x : 1.0);' + #10 +
    '      float wy = y == 0 ? 1.0-f.y : (y == taps-1 ? f.y : 1.0);' + #10 +
    '      if (ref-gc_rider_bias[zone] > d) shadow += wx*wy;' + #10 +
    '    }' + #10 +
    '  return shadow / float((taps-1)*(taps-1));' + #10 +
    '#else' + #10 +
    '  vec2 origin = vec2(float(zone - (zone / 2) * 2), float(zone / 2)) * 0.5;' + #10 +
    '  vec2 uv = origin + p.xy * 0.5;' + #10 +
    '  vec2 lo = origin + vec2(gc_rider_texel * 0.5);' + #10 +
    '  vec2 hi = origin + vec2(0.5 - gc_rider_texel * 0.5);' + #10 +
    '  float visibility = 0.0;' + #10 +
    '  for (int y = -1; y <= 1; ++y)' + #10 +
    '    for (int x = -1; x <= 1; ++x)' + #10 +
    '      visibility += texture(gc_rider_map, vec3(clamp(uv + vec2(float(x), float(y)) * gc_rider_texel, lo, hi), p.z - gc_rider_bias[zone]));' + #10 +
    '  return 1.0 - visibility / 9.0;' + #10 +
    '#endif' + #10 +
    '}' + #10 +
    'bool gc_insideZone(vec3 p) {' + #10 +
    '  return all(greaterThan(p, vec3(0.0))) && all(lessThan(p, vec3(1.0)));' + #10 +
    '}' + #10 +
    '#endif' + #10 +
    'vec3 gc_riderRelativePosition;' + #10 +
    'float gc_staticShadowWeight() {' + #10 +
    '  if (gc_screen_active >= 1.0) return 0.0;' + #10 +
    '#ifdef GC_RIDER_SHADOW' + #10 +
    '  if (gc_rider_world_shadows > 0.5 && gc_rider_atlas > 0.5 && gc_rider_strength > 0.0) {' + #10 +
    '    float remaining = 1.0;' + #10 +
    '    for (int zone = 0; zone < 4; ++zone) {' + #10 +
    '      vec3 p = gc_zonePosition(zone, gc_riderRelativePosition);' + #10 +
    '      if (!gc_insideZone(p)) continue;' + #10 +
    '      float edge = max(abs(p.x * 2.0 - 1.0), abs(p.y * 2.0 - 1.0));' + #10 +
    '      remaining *= (zone == 3) ? smoothstep(0.90, 0.99, edge) : smoothstep(0.85, 0.98, edge);' + #10 +
    '      if (remaining < 0.001) return 0.0;' + #10 +
    '    }' + #10 +
    '    return remaining;' + #10 +
    '  }' + #10 +
    '#endif' + #10 +
    '  return 1.0;' + #10 +
    '}' + #10 +
    'vec3 gc_riderPosition;' + #10 +
    'float gc_staticCoverage = 0.0;' + #10 +
    'float gc_sampleRiderShadow() {' + #10 +
    '#ifdef GC_RIDER_SHADOW' + #10 +
    '#ifdef GC_SURFACE_RECEIVER' + #10 +
    '  // Derivatives precede per-pixel cascade selection and early returns.' + #10 +
    '  gc_shadowDx = dFdx(gc_riderRelativePosition);' + #10 +
    '  gc_shadowDy = dFdy(gc_riderRelativePosition);' + #10 +
    '#endif' + #10 +
    '  if (gc_rider_strength <= 0.0) return 0.0;' + #10 +
    '#ifdef GC_RIDER_ATLAS' + #10 +
    '  if (gc_rider_atlas > 0.5) {' + #10 +
    '    float shadow = 0.0, remaining = 1.0;' + #10 +
    '    for (int zone = 0; zone < 4; ++zone) {' + #10 +
    '      vec3 p = gc_zonePosition(zone, gc_riderRelativePosition);' + #10 +
    '      if (!gc_insideZone(p)) continue;' + #10 +
    '      float edge = max(abs(p.x * 2.0 - 1.0), abs(p.y * 2.0 - 1.0));' + #10 +
    '      float fade = (zone == 3) ? smoothstep(0.90, 0.99, edge) : smoothstep(0.85, 0.98, edge);' + #10 +
    '      shadow += remaining * (1.0 - fade) * gc_zoneShadow(zone, p);' + #10 +
    '      remaining *= fade;' + #10 +
    '      if (remaining < 0.001) break;' + #10 +
    '    }' + #10 +
    '    return shadow * gc_rider_strength;' + #10 +
    '  }' + #10 +
    '  return 0.0;' + #10 +
    '#else' + #10 +
    '  vec4 q = gc_rider_world_to_clip * vec4(gc_riderPosition, 1.0);' + #10 +
    '  if (q.w <= 0.0) return 0.0;' + #10 +
    '  vec3 p = q.xyz / q.w * 0.5 + 0.5;' + #10 +
    '  if (!gc_insideZone(p)) return 0.0;' + #10 +
    '  float visibility = 0.0;' + #10 +
    '  for (int y = -1; y <= 1; ++y)' + #10 +
    '    for (int x = -1; x <= 1; ++x)' + #10 +
    '      visibility += texture(gc_rider_map, vec3(p.xy + vec2(float(x), float(y)) * gc_rider_texel, p.z - 0.00015));' + #10 +
    '  return (1.0 - visibility / 9.0) * gc_rider_strength;' + #10 +
    '#endif' + #10 +
    '#else' + #10 +
    '  return 0.0;' + #10 +
    '#endif' + #10 +
    '}' + #10 +
    'void gc_setStaticShadow(float coverage) {' + #10 +
    '  gc_staticCoverage = max(gc_staticCoverage, coverage);' + #10 +
    '}' + #10 +
    'float gc_shadowCoverage() {' + #10 +
    '  if (gc_screen_active >= 1.0) return 0.0;' + #10 +
    '  float dynamicShadow = gc_sampleRiderShadow();' + #10 +
    '#if defined(GC_RECEIVER_NORMAL) && defined(GC_RIDER_SHADOW) && defined(GC_RIDER_ATLAS)' + #10 +
    '  if (gc_rider_atlas>0.5 && gc_rider_world_shadows>0.5) {' + #10 +
    '    vec3 towardLight = -vec3(gc_rider_zone0[0].z,gc_rider_zone0[1].z,gc_rider_zone0[2].z);' + #10 +
    '    float cosine = dot(GC_RECEIVER_NORMAL,towardLight)/max(1e-8,length(towardLight));' + #10 +
    '    vec3 surface = cross(gc_shadowDx,gc_shadowDy);' + #10 +
    '    float facing = dot(surface,towardLight)/max(1e-20,length(surface)*length(towardLight));' + #10 +
    '    float diffuse = .16+.84*smoothstep(-.06,.28,cosine);' + #10 +
    '    dynamicShadow *= min(diffuse,.045+.955*smoothstep(.008,.142,facing));' + #10 +
    '  }' + #10 +
    '#endif' + #10 +
    '  float s = max(gc_staticCoverage, dynamicShadow);' + #10 +
    '#ifdef GC_RIDER_SHADOW' + #10 +
    '  if (gc_rider_world_shadows > 0.5 && gc_rider_atlas > 0.5)' + #10 +
    '    s = gc_staticCoverage * gc_staticShadowWeight() + dynamicShadow;' + #10 +
    '#endif' + #10 +
    '  return clamp(s, 0.0, 1.0) * (1.0-gc_screen_active);' + #10 +
    '}' + #10 +
    'void PLUG_fragment_modify(inout vec4 fragment_color) {' + #10 +
    '  float s = gc_shadowCoverage();' + #10 +
    '  if (s <= 0.001) return;' + #10 +
    '  vec3 base = fragment_color.rgb;' + #10 +
    '  float l = dot(base, vec3(0.2126, 0.7152, 0.0722));' + #10 +
    '  vec3 cool = mix(base, vec3(l) * vec3(0.82, 0.88, 1.04), 0.55);' + #10 +
    '  fragment_color.rgb = mix(base, cool * vec3(0.42, 0.45, 0.55), s);' + #10 +
    '}' + #10;

implementation

uses Classes, CastleLog, CastleEffectSharing, Osm3dWind, SysUtils, Math, CastleBoxes, CastleRectangles, CastleTimeUtils, CastleApplicationProperties,
  CastleScene, CastleSceneCore, CastleInternalRenderer, {$ifdef OpenGLES}CastleGLES, RenderGLES{$else}CastleGL{$endif}, Osm3dRenderInstanced, Osm3dStudioSettings,
  CastleRendererInternalShader, CastleRendererInternalTextureEnv, Osm3dTreeShadows, Osm3dRtxScreenState,
  Osm3dRtxMaterials, SceneDaylight;

type
  { Each ground scene owns its own X3D node. Only the GPU resource is borrowed. }
  TRiderShadowTextureNode = class(TShaderTextureNode);
  TRiderShadowTextureResource = class(TSingleTextureResource)
  protected
    class function IsClassForTextureNode(ANode: TAbstractTextureNode): Boolean; override;
    procedure PrepareCore(const RenderOptions: TCastleRenderOptions); override;
    procedure UnprepareCore; override;
  public
    function Bind(const TextureUnit: Cardinal): Boolean; override;
    function Enable(const TextureUnit: Cardinal; Shader: TShader;
      const Env: TTextureEnv): Boolean; override;
  end;

var
  Effects: TRiderShadowGroundEffect = nil;
  CurrentMap: TGeneratedShadowMapNode = nil;
  CurrentMatrix: TMatrix4;
  CurrentMatrices: TRiderShadowMatrices;
  CurrentWorldMatrices: TRiderShadowMatrices;
  CurrentReceiverCamera: TVector3;
  CurrentBias: TVector4;
  CurrentAtlas: Boolean = False;
  CurrentWorldShadows: Boolean = False;
  CurrentStrength: Single = 0;
  CurrentFilter: Integer = 16;
  RegistryLock: TRTLCriticalSection;

function RelativeShadowMatrix(const WorldToClip:TMatrix4; const Camera:TVector3):TMatrix4;
var R:Integer;
begin
  Result:=WorldToClip;
  for R:=0 to 3 do
    Result.Data[3,R]:=Double(WorldToClip.Data[0,R])*Camera.X+
      Double(WorldToClip.Data[1,R])*Camera.Y+
      Double(WorldToClip.Data[2,R])*Camera.Z+Double(WorldToClip.Data[3,R]);
end;

function GroundRiderShadowGLSL: String;
begin
  Result := '#define GRASS_SHADOW' + #10 + '#define GC_RIDER_SHADOW' + #10 +
    '#define GC_RIDER_ATLAS' + #10 + RIDER_SHADOW_GLSL;
end;

constructor TGroundShadowGLBinding.Create(const ProgramHandle: Cardinal);
var Zone: Integer;
begin
  inherited Create;
  FSampler := glGetUniformLocation(ProgramHandle, 'gc_rider_map');
  FStrength := glGetUniformLocation(ProgramHandle, 'gc_rider_strength');
  FAtlas := glGetUniformLocation(ProgramHandle, 'gc_rider_atlas');
  FWorldShadows := glGetUniformLocation(ProgramHandle, 'gc_rider_world_shadows');
  FTexel := glGetUniformLocation(ProgramHandle, 'gc_rider_texel');
  FBias := glGetUniformLocation(ProgramHandle, 'gc_rider_bias');
  FFilter := glGetUniformLocation(ProgramHandle, 'gc_rider_filter');
  FScreenActive:=glGetUniformLocation(ProgramHandle,'gc_screen_active');
  for Zone := 0 to 3 do
    FZones[Zone] := glGetUniformLocation(ProgramHandle, PChar('gc_rider_zone'+IntToStr(Zone)));
end;

{ Both raw GL and CGE receivers must suppress the static solar fallback
  when the sun sets, even if the dynamic atlas has already been suspended. }
function GroundShadowSuppression:Single;
begin
  if RtxScreenExclusive then Exit(1);
  Result:=1-SunShadowWeight;
end;

procedure TGroundShadowGLBinding.Bind(const TextureUnit: Cardinal);
var Zone: Integer;
begin
  { Called on the render thread with the receiving program already active.
    Always clear strength: hide/unload must not leave a previous frame's
    shadow active, and a missing map must not alias the grass atlas on unit 0. }
  glUniform1i(FSampler, TextureUnit);
  glUniform1f(FStrength, 0);
  glUniform1f(FScreenActive,GroundShadowSuppression);
  if (CurrentMap = nil) or not CurrentAtlas or (CurrentStrength <= 0) then Exit;
  if not TTextureResources.Bind(CurrentMap, TextureUnit) then Exit;
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_COMPARE_MODE, GL_NONE);
  glUniform1f(FAtlas, 1);
  glUniform1f(FWorldShadows, Ord(CurrentWorldShadows));
  glUniform1f(FTexel, 1.0/CurrentMap.Size);
  glUniform4fv(FBias, 1, @CurrentBias);
  for Zone := 0 to 3 do glUniformMatrix4fv(FZones[Zone], 1, GL_FALSE, @CurrentMatrices[Zone]);
  glUniform1f(FStrength, CurrentStrength);
  glUniform1f(FFilter, CurrentFilter);
end;


class function TRiderShadowTextureResource.IsClassForTextureNode(ANode: TAbstractTextureNode): Boolean;
begin Result := ANode is TRiderShadowTextureNode end;

procedure TRiderShadowTextureResource.PrepareCore(const RenderOptions: TCastleRenderOptions);
begin
  { The original map belongs to the bike rig and is generated there.
    No framebuffer or duplicate depth image is allocated by a proxy. }
  if CurrentMap <> nil then TTextureResources.Prepare(RenderOptions, CurrentMap);
end;

procedure TRiderShadowTextureResource.UnprepareCore;
begin
  { Borrowed resource: only the bike rig releases it. }
end;

function TRiderShadowTextureResource.Bind(const TextureUnit: Cardinal): Boolean;
begin
  Result := TTextureResources.Bind(CurrentMap, TextureUnit);
  { This atlas is sampled only by our ground effect. Raw depth permits the
    shared PCF coverage for all casters; legacy bike maps keep hardware
    comparison for their native CGE receivers. No second texture is made. }
  if Result and CurrentAtlas then
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_COMPARE_MODE, GL_NONE);
end;

function TRiderShadowTextureResource.Enable(const TextureUnit: Cardinal;
  Shader: TShader; const Env: TTextureEnv): Boolean;
begin Result := Bind(TextureUnit) end;

constructor TRiderShadowGroundEffect.Create(const AX3DName, ABaseUrl: String);
var I: Integer;
begin
  inherited;
  UniformMissing := umIgnore; { optional uniforms are optimized out while disconnected }
  FMap := TSFNode.Create(Self, True, 'gc_rider_map', [TShaderTextureNode], nil);
  AddCustomField(FMap);
  FProxy := TRiderShadowTextureNode.Create;
  FProxy.KeepExistingBegin;
  FScreenActive:=TSFFloat.Create(Self,True,'gc_screen_active',0);AddCustomField(FScreenActive);
  FMatrix := TSFMatrix4f.Create(Self, True, 'gc_rider_world_to_clip', TMatrix4.Identity);
  AddCustomField(FMatrix);
  for I := 0 to 3 do
  begin
    FMatrices[I] := TSFMatrix4f.Create(Self, True, 'gc_rider_zone' + IntToStr(I), TMatrix4.Identity);
    AddCustomField(FMatrices[I]);
  end;
  FAtlas := TSFFloat.Create(Self, True, 'gc_rider_atlas', 0);
  AddCustomField(FAtlas);
  FWorldShadowsUniform := TSFFloat.Create(Self, True, 'gc_rider_world_shadows', 0);
  AddCustomField(FWorldShadowsUniform);
  FBias := TSFVec4f.Create(Self, True, 'gc_rider_bias', Vector4(0, 0, 0, 0));
  AddCustomField(FBias);
  FReceiverCamera := TSFVec3f.Create(Self, True, 'gc_rider_camera', TVector3.Zero);
  AddCustomField(FReceiverCamera);
  FTexel := TSFFloat.Create(Self, True, 'gc_rider_texel', 1.0 / 1024.0);
  AddCustomField(FTexel);
  FStrength := TSFFloat.Create(Self, True, 'gc_rider_strength', 0);
  AddCustomField(FStrength);
  FFilter := TSFFloat.Create(Self, True, 'gc_rider_filter', 16);
  AddCustomField(FFilter);
  EnterCriticalSection(RegistryLock);
  try
    FNext := Effects;
    Effects := Self;
  finally LeaveCriticalSection(RegistryLock) end;
end;

procedure TRiderShadowGroundEffect.UnregisterReceiver;
var E: TRiderShadowGroundEffect;
begin
  { Caller holds RegistryLock. }
  if FCatalogOnly then Exit;
  if Effects = Self then Effects := FNext else
  begin
    E := Effects;
    while (E <> nil) and (E.FNext <> Self) do E := E.FNext;
    if E <> nil then E.FNext := FNext;
  end;
  FNext := nil;
end;

destructor TRiderShadowGroundEffect.Destroy;
var Proxy: TShaderTextureNode;
begin
  EnterCriticalSection(RegistryLock);
  try
  UnregisterReceiver;
  Proxy := FProxy;
  { Keep the proxy alive while inherited releases its optional field owner.
    An effect that was never activated never attached that owner at all. }
  inherited;
  Proxy.KeepExistingEnd;
  Proxy.FreeIfUnused;
  finally LeaveCriticalSection(RegistryLock) end;
end;

procedure TRiderShadowGroundEffect.SetGroundFragment(const Part: TEffectPartNode);
begin
  { This runs on the assembly worker. Publish source only; the main
    thread connects textures after Scene.Load has finished. }
  EnterCriticalSection(RegistryLock);
  try
    FFragment := Part;
    FSource := Part.Contents;
  finally LeaveCriticalSection(RegistryLock) end;
end;

procedure TRiderShadowGroundEffect.Sync(const AllowBindingChanges: Boolean);
var HasMap: Boolean; M: TMatrix4; I: Integer;ScreenActive:Single;
begin
  HasMap := CurrentMap <> nil;
  if AllowBindingChanges then
  begin
    if HasMap then
    begin
      if FMap.Value <> FProxy then FMap.Send(FProxy);
    end else begin
      if FMap.Value <> nil then FMap.Send(nil);
    end;
  end;
  ScreenActive:=GroundShadowSuppression;
  if FScreenActive.Value<>ScreenActive then FScreenActive.Send(ScreenActive);
  if HasMap then
  begin
    M := FMatrix.Value;
    if not CompareMem(@M, @CurrentMatrix, SizeOf(M)) then FMatrix.Send(CurrentMatrix);
    if FTexel.Value <> 1.0 / CurrentMap.Size then FTexel.Send(1.0 / CurrentMap.Size);
    if FStrength.Value <> CurrentStrength then FStrength.Send(CurrentStrength);
    if FFilter.Value <> CurrentFilter then FFilter.Send(CurrentFilter);
    if FAtlas.Value <> Ord(CurrentAtlas) then FAtlas.Send(Ord(CurrentAtlas));
    if FWorldShadowsUniform.Value <> Ord(CurrentWorldShadows) then
      FWorldShadowsUniform.Send(Ord(CurrentWorldShadows));
    if CurrentAtlas then
    begin
      { These uniforms form one coordinate system with the matrices below.
        Relative equality permits centimetres/metres of stale camera offset
        at large world coordinates, while the matrices change every frame. }
      if not TVector3.PerfectlyEquals(FReceiverCamera.Value, CurrentReceiverCamera) then
        FReceiverCamera.Send(CurrentReceiverCamera);
      for I := 0 to 3 do
      begin
        M := FMatrices[I].Value;
        if not CompareMem(@M, @CurrentMatrices[I], SizeOf(M)) then FMatrices[I].Send(CurrentMatrices[I]);
      end;
      { Bias is normalized depth and commonly smaller than SameValue's
        minimum epsilon. Approximate equality can leave all four biases zero. }
      if not TVector4.PerfectlyEquals(FBias.Value, CurrentBias) then FBias.Send(CurrentBias);
    end;
  end;
  { Omit the sampler entirely when disconnected: a null shadow sampler
    must not alias an ordinary atlas sampler on texture unit zero. }
  if AllowBindingChanges then SelectSource(HasMap, CurrentAtlas);
end;

procedure TRiderShadowGroundEffect.SetCatalogVariant(const WithAtlas: Boolean);
begin
  { These samples must not follow the live camera while the driver finishes
    a link. Atlas mode uses an ordinary sampler2D, strength stays zero and
    the offscreen sample never needs to borrow a live shadow texture. }
  if not FCatalogOnly then
  begin
    Assert(Scene = nil);
    EnterCriticalSection(RegistryLock);
    try
      UnregisterReceiver;
      FCatalogOnly := True;
    finally LeaveCriticalSection(RegistryLock) end;
  end;
  SelectSource(WithAtlas, WithAtlas);
end;

procedure TRiderShadowGroundEffect.SelectSource(const HasMap, UseAtlas: Boolean);
begin
  if (FFragment <> nil) and ((FEnabled <> HasMap) or
     (HasMap and (FAtlasSource <> UseAtlas))) then
  begin
    FEnabled := HasMap;
    FAtlasSource := UseAtlas;
    if HasMap and UseAtlas then
      FFragment.Contents := '#define GC_RIDER_SHADOW' + #10 + '#define GC_RIDER_ATLAS' + #10 + FSource
    else if HasMap then FFragment.Contents := '#define GC_RIDER_SHADOW' + #10 + FSource
    else FFragment.Contents := FSource;
    { The three shadow modes are finite program families. Never reuse the
      identity of the old code after replacing its source. }
    ShareEffectProgram(Self);
  end;
end;

{ Caller holds RegistryLock. Source/sampler changes may rebuild a scene, so
  those must finish before its first shadow or normal PrepareResources. }
procedure SyncGroundRiderShadowEffects(const AllowBindingChanges: Boolean);
var
  E: TRiderShadowGroundEffect;
  Scene: TCastleSceneCore;
  ChangedScenes: TList;
  I: Integer;
  HasMap: Boolean;
begin
  ChangedScenes := nil;
  HasMap := CurrentMap <> nil;
  try
    E := Effects;
    while E <> nil do
    begin
      if (E.FMap.Value <> nil) or
         ((E.Scene is TCastleSceneCore) and TCastleSceneCore(E.Scene).Exists) then
      begin
        { Adding the sampler or changing the effect source can rebuild the
          scene. Collect these structural notifications for a newly mounted
          tile and process them once after all its receivers are connected. }
        if AllowBindingChanges and (E.Scene is TCastleSceneCore) and
          (((E.FMap.Value <> nil) <> HasMap) or
           ((E.FFragment <> nil) and ((E.FEnabled <> HasMap) or
            (HasMap and (E.FAtlasSource <> CurrentAtlas))))) then
        begin
          Scene := TCastleSceneCore(E.Scene);
          if ChangedScenes = nil then ChangedScenes := TList.Create;
          if ChangedScenes.IndexOf(Scene) < 0 then
          begin
            ChangedScenes.Add(Scene);
            Scene.BeginChangesSchedule;
          end;
        end;
        E.Sync(AllowBindingChanges);
      end;
      E := E.FNext;
    end;
  finally
    if ChangedScenes <> nil then
    begin
      for I := ChangedScenes.Count - 1 downto 0 do
        TCastleSceneCore(ChangedScenes[I]).EndChangesSchedule;
      ChangedScenes.Free;
    end;
  end;
end;

procedure SyncScreenShadowReceivers;
begin
  EnterCriticalSection(RegistryLock);
  try SyncGroundRiderShadowEffects(False);
  finally LeaveCriticalSection(RegistryLock);end;
end;

procedure SetGroundRiderShadow(const Map: TGeneratedShadowMapNode;
  const WorldToClip: TMatrix4; const Strength: Single; const AtlasMode: Boolean; const WorldShadows: Boolean);
var OldMap: TGeneratedShadowMapNode;
begin
  EnterCriticalSection(RegistryLock);
  try
  OldMap := CurrentMap;
  CurrentAtlas := AtlasMode and (Map <> nil);
  CurrentWorldShadows := CurrentAtlas and WorldShadows;
  if (Map <> OldMap) and (Map <> nil) then Map.KeepExistingBegin;
  CurrentMap := Map;
  CurrentMatrix := WorldToClip;
  CurrentStrength := Strength;
  { Exists becomes true on the main thread only after background mounting
    completes. Do not touch a graph while Scene.Load is traversing it. }
  SyncGroundRiderShadowEffects(True);
  if (Map <> OldMap) and (OldMap <> nil) then OldMap.KeepExistingEnd;
  finally LeaveCriticalSection(RegistryLock) end;
end;

procedure HideGroundRiderShadow;
begin
  if CurrentStrength = 0 then Exit;
  SetGroundRiderShadow(CurrentMap, CurrentMatrix, 0, CurrentAtlas, CurrentWorldShadows);
end;

procedure ClearGroundRiderShadow;
begin
  if CurrentMap = nil then Exit;
  SetGroundRiderShadow(nil, TMatrix4.Identity, 0);
end;

procedure SetGroundRiderShadowCamera(const Position: TVector3);
var Zone: Integer; E: TRiderShadowGroundEffect;
begin
  EnterCriticalSection(RegistryLock);
  try
    CurrentReceiverCamera := Position;
    for Zone := 0 to 3 do
      CurrentMatrices[Zone] := RelativeShadowMatrix(CurrentWorldMatrices[Zone], Position);
    E := Effects;
    while E <> nil do
    begin
      if (E.Scene is TCastleSceneCore) and TCastleSceneCore(E.Scene).Exists then E.Sync;
      E := E.FNext;
    end;
  finally LeaveCriticalSection(RegistryLock) end;
end;

procedure GroundShadowDiagnosticSnapshot(const Dest:TJSONObject);
var E:TRiderShadowGroundEffect;CameraError,BiasError:Single;I,Count:Integer;
begin
  CameraError:=0;BiasError:=0;Count:=0;
  EnterCriticalSection(RegistryLock);
  try
    E:=Effects;
    while E<>nil do begin
      if (E.Scene is TCastleSceneCore) and TCastleSceneCore(E.Scene).Exists then begin
        Inc(Count);
        CameraError:=Max(CameraError,(E.FReceiverCamera.Value-CurrentReceiverCamera).Length);
        for I:=0 to 3 do
          BiasError:=Max(BiasError,Abs(E.FBias.Value.Data[I]-CurrentBias.Data[I]));
      end;
      E:=E.FNext;
    end;
    Dest.Add('camera',TJSONArray.Create([CurrentReceiverCamera.X,CurrentReceiverCamera.Y,CurrentReceiverCamera.Z]));
    Dest.Add('bias',TJSONArray.Create([CurrentBias.X,CurrentBias.Y,CurrentBias.Z,CurrentBias.W]));
    Dest.Add('receiver_count',Count);
    Dest.Add('max_camera_error_m',CameraError);Dest.Add('max_bias_error',BiasError);
  finally LeaveCriticalSection(RegistryLock);end;
end;

procedure TRiderShadowViewport.RenderWithoutScreenEffects;
var Previous, P, D, U: TVector3;ScreenTexture:Cardinal;ScreenView,ScreenFocus:TVector4;
    PreviousReflection:TRtxMaterialPass;
begin
  { A menu preview has another camera and screen rectangle. It must never
    sample the ride's reflection image, including when no shadow atlas exists. }
  PreviousReflection:=RtxMaterialPass;
  SetRtxMaterialPass(False,0,Vector4(0,0,1,1));
  try
  if (Camera = nil) or (CurrentMap = nil) then
  begin inherited; Exit end;
  Previous := CurrentReceiverCamera;
  ScreenTexture:=RtxScreenTexture;ScreenView:=RtxScreenView;ScreenFocus:=RtxScreenFocus;
  ClearRtxScreenShadow;
  Camera.GetWorldView(P, D, U);
  SetGroundRiderShadowCamera(P);
  try inherited;
  finally
    RtxScreenTexture:=ScreenTexture;RtxScreenView:=ScreenView;RtxScreenFocus:=ScreenFocus;
    SetGroundRiderShadowCamera(Previous);
  end;
  finally
    SetRtxMaterialPass(PreviousReflection.Capture,PreviousReflection.Texture,PreviousReflection.View);
  end;
end;

procedure MarkWorldShadowCaster(const Shape: TShapeNode);
begin
  if (Shape <> nil) and not IsWorldShadowCaster(Shape) then
    Shape.X3DName := 'WorldCaster_' + Shape.X3DName;
end;

function IsWorldShadowCaster(const Shape: TX3DNode): Boolean;
begin
  Result := (Shape <> nil) and
    ((Pos('AtlasBuilding', Shape.X3DName) = 1) or
     (Pos('DreamCaster_', Shape.X3DName) = 1) or
     (Pos('WorldCaster_', Shape.X3DName) = 1));
end;

procedure TRiderShadowAtlas.BeginFrame(const Plan:TShadowPlan; SunDown,Prewarming:Boolean);
begin
  FPrewarming:=Prewarming;
  FReflectionOnly:=SunDown and Plan.Reflections;
  if Plan.Mode=shOff then begin
    Suspend;
    Exit;
  end;
  Configure(Plan.Size,Plan.Filter,Plan.Distance);
  FCasters.Clear;
  FWorldCasters.Clear;
  FWorldShadows:=Plan.World;
  FRtxRequested:=Plan.Mode in [shCachedTrees,shRayAtlas,shRayScreen];
  FRtxRasterComparison:=Plan.Mode=shCachedTrees;
  FRtxScreenShadows:=Plan.Mode=shRayScreen;
  FRtxReflections:=Plan.Reflections;
  FReuseReflectionScene:=FReflectionOnly and FWorldShadows and (FRtx<>nil)
    and (FRtxScreenShadows or (Plan.Mode=shRayAtlas))
    and FRtx.TryIdleReflectionFrame(FRtxScreenShadows,FAtlasSize);
end;

function TRiderShadowAtlas.FrameMode:TShadowMode;
begin
  { The studio can still set the individual switches. }
  if not FFrameRendered then Exit(shOff);
  if not FWorldShadows or not FRtxRequested then Exit(shRaster);
  if FRtxScreenShadows then Exit(shRayScreen);
  if FRtxRasterComparison then Exit(shCachedTrees);
  Result:=shRayAtlas;
end;

function TRiderShadowAtlas.ScreenSubmitted:Boolean;
begin
  Result:=FFrameScreen and (FRtx<>nil) and (FRtx.ScreenFrames<>FScreenFramesAtStart);
end;

function TRiderShadowAtlas.PreparationStatus:TShadowStatus;
begin
  if FFrameRendered and FReflectionOnly then begin
    if (FRtx<>nil) and FRtx.Failed then Exit(ssFailed);
    if (FRtx<>nil) and FRtx.Ready then Exit(ssReady);
    Exit(ssPreparing);
  end;
  Result:=ShadowStatus(FrameMode,FRasterPasses=4,FForest.Ready or (FTreeCasters.Count=0),
    (FRtx<>nil) and FRtx.Ready,(FRtx<>nil) and FRtx.Failed,ScreenSubmitted);
end;

function TRiderShadowAtlas.GetFrameBackend:TRtxShadow;
begin
  { A resident backend is not a request for a screen pass. In particular,
    rider-only cascades must never trace the previous world's caster list. }
  if FFrameRendered and FWorldShadows then Result:=FRtx else Result:=nil;
end;

procedure TRiderShadowAtlas.Suspend;
begin
  FReflectionOnly:=False;FReuseReflectionScene:=False;
  if not FFrameRendered then begin
    { Keep the prepared raster sampler and effect variant on newly mounted
      tiles even while the atlas is idle. Publishing strength zero connects
      receivers before their first colour pass without rendering the atlas.
      The screen path has explicitly released FMap. Connecting it to a
      newly arrived tile here would allocate a dormant raster atlas on
      the second dark frame after a manual reflection switch. }
    if not (FRtxScreenShadows and FRtxRequested and FWorldShadows) and
       (CurrentMap<>nil) and (CurrentMap=FMap) then
      SetGroundRiderShadow(CurrentMap,CurrentMatrix,0,CurrentAtlas,CurrentWorldShadows);
    Exit;
  end;
  FFrameRendered:=False;
  FRasterPasses:=0;
  FFrameRtx:=False;FFrameScreen:=False;
  if FRtx<>nil then begin
    { There is no BeginFrame while both the sun and reflections are
      disabled. Do not retain the last active frame's receiver request.
      The backend and acceleration structure stay allocated. }
    FRtx.Reflections:=False;
    FRtx.SuspendCasters;
  end;
  FCasters.Clear;FWorldCasters.Clear;
  HideGroundRiderShadow;
  ClearRtxScreenShadow;
end;

procedure TRiderShadowAtlas.PreparePrograms;
begin
  { The query may first become eligible long after the initial camera view. }
  FProbe.PrepareProgram;
end;

constructor TRiderShadowAtlas.Create;
begin
  inherited Create;
  FMeasureStages:=GetEnvironmentVariable('REZVIVO_RENDER_DIAGNOSTICS')='1';
  Configure(AtlasSize, 16, 160);
  FProbe := TShadowGroundProbe.Create;
  FForest:=TForestShadowCache.Create;
  FTemporal:=TTemporalWorldShadow.Create;
  FPartitionCasters:=TCastleTransformList.Create(False);
  FShadowTimer:=TAsyncGpuTimer.Create;
  FTreeCasters:=TCastleTransformList.Create(False);
  FTreesSelected:=TCastleTransformList.Create(False);
  FWorldSelected := TCastleTransformList.Create(False);
  FRidersSelected := TCastleTransformList.Create(False);
  FCasters := TCastleTransformList.Create(False);
  FSelected := TCastleTransformList.Create(False);
  FWorldCasters := TCastleTransformList.Create(False);
  FWorldSet:=specialize TDictionary<TCastleTransform,Boolean>.Create;
  FOptions := TCastleRenderOptions.Create(nil);
  FLight := TDirectionalLightNode.Create;
  FLight.KeepExistingBegin;
  FMap := TGeneratedShadowMapNode.Create;
  FMap.KeepExistingBegin;
  FMap.X3DName := 'SharedRiderShadowAtlas';
  FMap.Size := AtlasSize;
  FMap.Light := FLight; { weak link: retain light separately }
  FMap.FdScale.Value := 1;
  FMap.FdBias.Value := 1;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;

procedure TRiderShadowAtlas.Configure(const ASize, AFilter, ADistance: Integer);
begin
  { Only change CPU configuration here. GL resources are resized in Render,
    with the context current, without exposing a freed sampler to receivers. }
  if (ASize = 512) or (ASize = 1024) or (ASize = 2048) or (ASize = 4096) then
    FAtlasSize := ASize else FAtlasSize := AtlasSize;
  FTileSize := FAtlasSize div 2;
  if AFilter in [1, 4, 16] then FFilter := AFilter else FFilter := 16;
  FZoneHalfExtent[0] := 4;
  FZoneHalfExtent[1] := 10;
  FZoneHalfExtent[2] := EnsureRange(ADistance, 60, 160) * 0.25;
  FZoneHalfExtent[3] := EnsureRange(ADistance, 60, 160);
  FWorldDistance := FZoneHalfExtent[3];
end;

procedure TRiderShadowAtlas.ContextClose(Sender: TObject);
begin
  FFrameRendered:=False;FFrameRtx:=False;FFrameScreen:=False;FRasterPasses:=0;
  FreeAndNil(FRtx);
  FForest.ContextClose;
  FTemporal.ContextClose;
  FProbe.ContextClose;
  { Release before the engine renderer cache. Recreated lazily next Render. }
  TTextureResources.Unprepare(FMap);
end;

destructor TRiderShadowAtlas.Destroy;
begin
  FreeAndNil(FRtx);
  FForest.Free;FTreeCasters.Free;FTreesSelected.Free;
  FTemporal.Free;FPartitionCasters.Free;FShadowTimer.Free;
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  if CurrentMap = FMap then ClearGroundRiderShadow;
  TTextureResources.Unprepare(FMap);
  FMap.KeepExistingEnd;
  FMap.FreeIfUnused;
  FLight.KeepExistingEnd;
  FLight.FreeIfUnused;
  FProbe.Free;
  FWorldSelected.Free;
  FRidersSelected.Free;
  FOptions.Free;
  FWorldSet.Free;
  FWorldCasters.Free;
  FSelected.Free;
  FCasters.Free;
  inherited;
end;

function TRiderShadowAtlas.AcceptShadowShape(const Shape: TShape): Boolean;
begin
  { Rider scenes are untouched. Tile scenes contain many categories: only
    the building shapes marked during assembly belong in this depth pass. }
  Result := True;
  if (Shape.ParentScene <> nil) and
     FWorldSet.ContainsKey(TCastleTransform(Shape.ParentScene)) then
  begin
    Result := IsWorldShadowCaster(Shape.Node);
    if Result and (ShadowCapturePartitions>1) then
      Result:=ShadowPartitionAccept(PtrUInt(Shape.Node) shr 4);
    if Result then Inc(FWorldShapeCount);
  end;
end;

procedure TRiderShadowAtlas.SetGroundProbe(const Point: TVector3; const Enabled: Boolean;
  const ResetOnDisable: Boolean);
begin
  FProbePoint := Point;
  FProbeEnabled := Enabled;
  if not Enabled and ResetOnDisable then FProbe.Reset;
end;

function TRiderShadowAtlas.GroundCoverage(const Point: TVector3): Single;
begin
  Result := FProbe.Coverage(Point);
end;

function TRiderShadowAtlas.TryGroundCoverage(const Point: TVector3; out Value: Single): Boolean;
begin
  Result := not FFrameScreen and FProbeEnabled and FWorldShadows and FProbe.TryCoverage(Point, Value);
end;

{ CGE omits its transparent pass while writing an atlas. Include
  the masked fences in the single depth pass. Keep the colour pass
  blended, so distant subpixel wires still have fractional coverage.
  AcceptShadowShape continues to exclude glass, water and billboards. }
procedure TRiderShadowAtlas.RenderWorldDepth(const Camera:TRenderingCamera;
  Casters:TCastleTransformList);
var I,N:Integer;Options:TCastleRenderOptions;
begin
  N:=0;
  if Length(FBlendedCasters)<Casters.Count then SetLength(FBlendedCasters,Casters.Count);
  try
    for I:=0 to Casters.Count-1 do if Casters[I] is TCastleScene then begin
      Options:=TCastleScene(Casters[I]).RenderOptions;
      if Options.Blending then begin
        FBlendedCasters[N]:=Options;Inc(N);
        Options.Blending:=False
      end
    end;
    FViewport.InternalRenderShadowCasters(Camera,Casters,@AcceptShadowShape)
  finally
    for I:=0 to N-1 do begin
      FBlendedCasters[I].Blending:=True;
      FBlendedCasters[I]:=nil
    end
  end
end;

procedure TRiderShadowAtlas.RenderPartition(const Camera:TRenderingCamera);
var I:Integer;
begin
  FPartitionCasters.Clear;
  for I:=0 to FWorldCasters.Count-1 do
    if (not (FFrameRtx or FTemporal.SeparateStatic) or (FWorldCasters[I] is TTreeShadowSource)) and
      not ((FRenderingZone=3) and FRtxRequested and FForest.Ready and
      (FWorldCasters[I] is TTreeShadowSource)) then
      FPartitionCasters.Add(FWorldCasters[I]);
  { This capture contains the entire guarded footprint. Do not reuse the
    live cascade's inner-hole culling: the camera may move before reuse. }
  RenderWorldDepth(Camera,FPartitionCasters);
end;

procedure TRiderShadowAtlas.RenderStatic(const Camera:TRenderingCamera);
var I:Integer;
begin
  FPartitionCasters.Clear;
  for I:=0 to FWorldCasters.Count-1 do
    if not (FWorldCasters[I] is TTreeShadowSource) then FPartitionCasters.Add(FWorldCasters[I]);
  RenderWorldDepth(Camera,FPartitionCasters);
end;

procedure TRiderShadowAtlas.RenderSelected(const Camera: TRenderingCamera);
var I:Integer;Caster:TCastleTransform;UseForest:Boolean;Started:TTimerResult;
begin
  FWorldSelected.Clear;FRidersSelected.Clear;FTreesSelected.Clear;
  UseForest:=FWorldShadows and FRtxRequested and FForest.Ready and (FRenderingZone=3);
  for I:=0 to FSelected.Count-1 do begin
    Caster:=FSelected[I];
    if not FWorldSet.ContainsKey(Caster) then FRidersSelected.Add(Caster)
    else if Caster is TTreeShadowSource then FTreesSelected.Add(Caster)
    else FWorldSelected.Add(Caster);
  end;
  { RTX supplies static buildings only. Vegetation stays on the same path
    before/after BVH readiness, so warming a cache cannot freeze nearby leaves. }
  if FMeasureStages then Started:=Timer;
  if FTemporal.Ready(FRenderingZone) or FTemporal.StaticReady(FRenderingZone) then begin
    if FFrameRtx then FRtx.CopyDepth else begin
      FWorldSelected.Clear;
      FViewport.InternalRenderShadowCasters(Camera,FWorldSelected,nil);
    end;
    FTemporal.Draw(FRenderingZone,FLayout.Zones[FRenderingZone].X,
      FLayout.Zones[FRenderingZone].Y,FZoneHalfExtent[FRenderingZone],
      FShadowMinDepth,FShadowMaxDepth);
  end else if FFrameRtx then FRtx.CopyDepth
  else RenderWorldDepth(Camera,FWorldSelected);
  if FMeasureStages then begin
    FStageCpuMS[5]:=FStageCpuMS[5]+TimerSeconds(Timer,Started)*1000;Started:=Timer;
  end;
  if UseForest then
    FForest.Draw(FLayout.Zones[FRenderingZone].X,FLayout.Zones[FRenderingZone].Y,
      FZoneHalfExtent[FRenderingZone],FShadowMinDepth,FShadowMaxDepth)
  else if not FTemporal.Ready(FRenderingZone) and (FTreesSelected.Count>0) then
    FViewport.InternalRenderShadowCasters(Camera,FTreesSelected,nil,False);
  if FMeasureStages then FStageCpuMS[6]:=FStageCpuMS[6]+TimerSeconds(Timer,Started)*1000;
  if FWorldShadows and FProbeEnabled and (FRenderingZone=FProbeZone) and
    FProbe.SampleDue(FProbePoint) then
    FProbe.Submit(FProbePoint,FProbeClip,FTileSize,2*FZoneHalfExtent[FRenderingZone]/FTileSize);
  if FMeasureStages then Started:=Timer;
  if FRidersSelected.Count>0 then
    FViewport.InternalRenderShadowCasters(Camera,FRidersSelected,nil,False);
  if FMeasureStages then FStageCpuMS[7]:=FStageCpuMS[7]+TimerSeconds(Timer,Started)*1000;
end;

procedure TRiderShadowAtlas.Render(const Viewport: TCastleViewport;
  const Focus, SunDirection: TVector3; const Strength: Single);
var
  Box: TBox3D;
  D, Side, Up, UpHint, P, Q, Eye, CameraPosition, CameraDirection, CameraUp: TVector3;
  Angles: TVector2;
  I, J, Zone, N, Partitions,MapSize,RenderTileSize: Integer;
  X, Y, Z, CenterX, CenterY, Step, H, Inner: Single;
  MinDepth, MaxDepth, DepthSpan: Single;
  PreviousX, PreviousY: Single;
  Matrices: TRiderShadowMatrices;
  Bias: TVector4;
  Resource: TGeneratedShadowMapResource;
  StartTime: TTimerResult;
  StartCaptures, StartDraws: QWord;
  RayZones:TRtxZones;
  RayOrigin,RayU,RayV:TVector3;
  RayMatrix:TMatrix4;
  RayEnd,RayRow:TVector3;
  MembershipChanged: Boolean;
  ForestRevision:QWord;
  GpuNs:QWord;
  MotionPosition,ShadowAhead:TVector3;
  StageStarted:TTimerResult;
begin
  FillChar(FStageCpuMS,SizeOf(FStageCpuMS),0);
  FWorldShapeCount := 0;
  FFrameRendered:=True;
  FFrameRtx:=False;
  FRasterPasses:=0;
  if FRtx<>nil then FScreenFramesAtStart:=FRtx.ScreenFrames else FScreenFramesAtStart:=0;
  if not FWorldShadows and (FRtx<>nil) then FRtx.SuspendCasters;
  ClearRtxScreenShadow;FFrameScreen:=False;
  { Callers refill the list every frame, but the resident world usually
    stays the same. Compare borrowed pointers without dereferencing them;
    rebuild membership only when the list changes. }
  MembershipChanged := Length(FWorldMembership) <> FWorldCasters.Count;
  if not MembershipChanged then
    for I := 0 to FWorldCasters.Count - 1 do
      if FWorldMembership[I] <> FWorldCasters[I] then
      begin MembershipChanged := True; Break end;
  if MembershipChanged then
  begin
    Inc(FMembershipRevision);
    FWorldSet.Clear;
    SetLength(FWorldMembership, FWorldCasters.Count);
    for I := 0 to FWorldCasters.Count - 1 do
    begin
      FWorldMembership[I] := FWorldCasters[I];
      FWorldSet.AddOrSetValue(FWorldCasters[I], True);
    end;
  end;
  if (FRtxScreenShadows or FReflectionOnly) and FRtxRequested and FWorldShadows then begin
    { A dark frame can still need the static scene for reflections. Keep
      the selected backend and its resources ready for daybreak. Do not
      render solar cascades or capture posed casters for a zero-weight sun. }
    HideGroundRiderShadow;
    FProbe.Reset;
    if FRtxScreenShadows then begin
      TTextureResources.Unprepare(FMap);
      FForest.ContextClose;FTemporal.ContextClose;
    end;
    FFrameRtx:=False;FFrameScreen:=FRtxScreenShadows and not FReflectionOnly;
    FillChar(FZoneCasterCount,SizeOf(FZoneCasterCount),0);
    FVisibleCasterCount:=0;FSubmitMilliseconds:=0;FShadowGpuMS:=0;
    if (Viewport=nil) or (Viewport.Camera=nil) or (SunDirection.Length<1e-6) then begin
      Suspend;
      Exit;
    end;
    if FRtx=nil then FRtx:=TRtxShadow.Create;
    FRtx.Prewarming:=FPrewarming;
    FRtx.ReflectionOnly:=FReflectionOnly;
    FRtx.ScreenShadows:=FRtxScreenShadows;FRtx.Reflections:=FRtxReflections;
    FRtx.ScreenStrength:=SunShadowWeight;
    FRtx.PrefetchOffset:=TVector3.Zero;
    FRtx.ScreenFilter:=FFilter;
    FRtx.SetDynamicCasters(FCasters);
    Viewport.Camera.GetWorldView(CameraPosition,CameraDirection,CameraUp);
    WindObserveCamera(CameraPosition,PtrUInt(Viewport.Camera));
    { Screen rays cover the visible surfaces. Static collection already covers
      at least 600 m. Keep the raster cascade distance out of its invalidation key. }
    if not FReuseReflectionScene then
      FRtx.Prepare(FWorldCasters,FRtxRevision,CameraPosition,SunDirection,FAtlasSize,160,@AcceptShadowShape);
    Exit;
  end;
  if FWorldShadows then
    for I := 0 to FWorldCasters.Count - 1 do FCasters.Add(FWorldCasters[I]);
  FillChar(FZoneCasterCount, SizeOf(FZoneCasterCount), 0);
  if (Viewport = nil) or (Viewport.Camera = nil) or (SunDirection.Length < 1e-6) or (Strength <= 0) then
  begin
    Suspend;
    Exit;
  end;
  StartTime := Timer;
  if FMeasureStages then StageStarted:=StartTime;
  if TemporalShadowMeasure then begin
    while FShadowTimer.ReadSample(GpuNs) do begin
      FShadowGpuMS:=GpuNs/1000000;
      FShadowGpuSumMS:=FShadowGpuSumMS+FShadowGpuMS;Inc(FShadowGpuSamples);
    end;
    FShadowTimer.BeginSample;
  end;
  StartCaptures := CachedMeshCaptures;
  StartDraws := CachedMeshDraws;
  Viewport.Camera.GetWorldView(CameraPosition,CameraDirection,CameraUp);
  WindObserveCamera(CameraPosition,PtrUInt(Viewport.Camera));
  MotionPosition:=CameraPosition;
  if FAvatarReceiver then MotionPosition:=Focus;
  FMotion.Observe(MotionPosition,CameraDirection,GetTickCount64,PtrUInt(Viewport.Camera));
  ShadowAhead:=FMotion.Offset(1.5,16);
  FForwardExtension:=ShadowForwardExtension(FMotion,CameraDirection,FWorldDistance,
    Max(0,CameraPosition.Y-Focus.Y),FTileSize);
  { Use the engine's aspect/FOV conversion, including a just-resized viewport;
    the cached effective FOV still describes the previous render at this point. }
  Angles:=TViewpointNode.InternalFieldOfView(Viewport.Camera.Perspective.FieldOfView,
    Viewport.Camera.Perspective.FieldOfViewAxis,
    Max(1,Viewport.EffectiveWidthForChildren),Max(1,Viewport.EffectiveHeightForChildren));
  BuildShadowReceiverLayout(CameraPosition,CameraDirection,Vector3(Angles.X,Angles.Y,0),
    Focus,SunDirection,FAvatarReceiver,FWorldDistance,FTileSize,FLayout,FForwardExtension);
  { One identical light basis for fitting, caster culling and both renderers.
    Even another normalization can lose centimetres at distant OSM origins. }
  D:=FLayout.Direction; Side:=FLayout.Side; Up:=FLayout.Up;
  UpHint:=Vector3(0,1,0);
  if Abs(D.Y)>0.99 then UpHint:=Vector3(0,0,1);
  for Zone:=0 to 3 do FZoneHalfExtent[Zone]:=FLayout.Zones[Zone].HalfExtent;
  FFocus := Focus;
  FProbeZone := -1;
  MinDepth := FLayout.MinDepth;
  MaxDepth := FLayout.MaxDepth;
  if Length(FBounds) < FCasters.Count then
    SetLength(FBounds, Max(FCasters.Count, Length(FBounds) * 2));
  N := 0;
  for I := 0 to FCasters.Count - 1 do
    if FCasters[I].ExistsInRoot and FCasters[I].HasWorldTransform then
    begin
      Box := FCasters[I].WorldBoundingBox;
      if Box.IsEmpty then Continue;
      FBounds[N].Caster := FCasters[I];
      FBounds[N].MinX := 1e30; FBounds[N].MinY := 1e30; FBounds[N].MinD := 1e30;
      FBounds[N].MaxX := -1e30; FBounds[N].MaxY := -1e30; FBounds[N].MaxD := -1e30;
      for J := 0 to 7 do
      begin
        P := Vector3(Box.Data[J and 1].X, Box.Data[(J shr 1) and 1].Y,
          Box.Data[(J shr 2) and 1].Z);
        X := TVector3.DotProduct(Side, P);
        Y := TVector3.DotProduct(Up, P);
        Z := TVector3.DotProduct(D, P);
        FBounds[N].MinX := Min(FBounds[N].MinX, X); FBounds[N].MaxX := Max(FBounds[N].MaxX, X);
        FBounds[N].MinY := Min(FBounds[N].MinY, Y); FBounds[N].MaxY := Max(FBounds[N].MaxY, Y);
        FBounds[N].MinD := Min(FBounds[N].MinD, Z); FBounds[N].MaxD := Max(FBounds[N].MaxD, Z);
      end;
      { Cull by projected footprint, not by distance: a distant rider can
        still cast into the receiving region at low sun. }
      if (FBounds[N].MaxX < FLayout.MinX - 1) or (FBounds[N].MinX > FLayout.MaxX + 1) or
         (FBounds[N].MaxY < FLayout.MinY - 1) or (FBounds[N].MinY > FLayout.MaxY + 1) then Continue;
      MinDepth := Min(MinDepth, FBounds[N].MinD - 1);
      MaxDepth := Max(MaxDepth, FBounds[N].MaxD + 1);
      Inc(N);
    end;
  FVisibleCasterCount := N;
  DepthSpan := MaxDepth - MinDepth;
  FLight.Direction := D;
  FLight.Up := UpHint;
  FLight.FdProjectionNear.Value := 0.1;
  FLight.FdProjectionFar.Value := DepthSpan;
  MapSize:=FAtlasSize;
  if FMap.Size <> MapSize then
  begin
    FProbe.ContextClose;
    TTextureResources.Unprepare(FMap);
    FMap.Size := MapSize;
  end;
  if FMeasureStages then begin FStageCpuMS[0]:=TimerSeconds(Timer,StageStarted)*1000;StageStarted:=Timer end;
  TTextureResources.Prepare(FOptions, FMap);
  Resource := TGeneratedShadowMapResource(TTextureResources.Get(FMap));
  if FMeasureStages then begin FStageCpuMS[1]:=TimerSeconds(Timer,StageStarted)*1000;StageStarted:=Timer end;
  RenderTileSize:=FMap.Size div 2;
  { A newly mounted tile has not connected its receiver effect yet. Do this
    before shadow collection prepares ALL scene shapes (including ground).
    EffectPart.Contents changes call ChangedAll and discard native VBOs.
    Identity (first frame) or previous matrices remain valid until all zones
    below have been rendered;
    shadow depth shaders do not sample their own receiver map. }
  CurrentFilter := FFilter;
  if FWorldShadows then
    SetGroundRiderShadow(FMap, CurrentMatrix, 1, True, True)
  else
    SetGroundRiderShadow(FMap, CurrentMatrix, Strength, True, False);
  if FMeasureStages then begin FStageCpuMS[2]:=TimerSeconds(Timer,StageStarted)*1000;StageStarted:=Timer end;
  FViewport := Viewport;
  PreviousX := 0; PreviousY := 0;
  Viewport.Camera.GetWorldView(CameraPosition,CameraDirection,CameraUp);
  FFrameRtx:=False;
  { Rider-only raster is a temporary world mask. SuspendCasters already
    released the CPU pose request. Keep static GPU data for reactivation. }
  if FWorldShadows and (not FRtxRequested or FRtxRasterComparison) then FreeAndNil(FRtx)
  else if FWorldShadows then begin
    { The static world uses the cache/BVH. Probe it before appending dynamic
      riders to the same depth map, exactly like the ordinary raster path. }
    if FRtx=nil then FRtx:=TRtxShadow.Create;
    FRtx.Prewarming:=FPrewarming;
    FRtx.ReflectionOnly:=False;
    FRtx.RasterComparison:=FRtxRasterComparison;
    FRtx.Reflections:=FRtxReflections;
    FRtx.ScreenShadows:=FRtxScreenShadows;
    FRtx.PrefetchOffset:=ShadowAhead;
    FRtx.Prepare(FWorldCasters,FRtxRevision,FLayout.CacheFocus,D,FAtlasSize,FLayout.CacheHalfExtent,@AcceptShadowShape);
    FFrameScreen:=FRtx.ScreenReady;
    if FRtx.Ready and not FFrameScreen then begin
      for Zone:=0 to 3 do begin
        H:=FZoneHalfExtent[Zone];Step:=2*H/FTileSize;
        CenterX:=FLayout.Zones[Zone].X;CenterY:=FLayout.Zones[Zone].Y;
        Eye:=Side*CenterX+Up*CenterY+D*MinDepth;
        { Use exactly the receiver's projector, rebased in Double. Building
          coordinates can be hundreds of kilometres from the route origin.
          Constructing another light origin in Single loses centimetres and
          makes the depth test on a facade alternate between lit and shaded. }
        FLight.FdProjectionLocation.Value:=Eye;
        FLight.FdProjectionRectangle.Value:=Vector4(-H,-H,H,H);
        RayMatrix:=RelativeShadowMatrix(FLight.GetProjectorMatrix,FRtx.Origin);
        { Analytic orthographic inverse. The generic inverse rejects the very
          small determinant of the outer zone as singular. Never leave a zone
          uninitialized: it still has to write every depth texel. }
        RayOrigin:=TVector3.Zero;
        for J:=0 to 2 do begin
          RayRow:=Vector3(RayMatrix.Data[0,J],RayMatrix.Data[1,J],RayMatrix.Data[2,J]);
          RayRow:=RayRow/TVector3.DotProduct(RayRow,RayRow);
          RayOrigin:=RayOrigin-RayRow*(1+RayMatrix.Data[3,J]);
          case J of 0:RayU:=RayRow*2;1:RayV:=RayRow*2;2:RayEnd:=RayRow*2;end;
        end;
        RayZones[Zone].Origin:=Vector4(RayOrigin.X,RayOrigin.Y,RayOrigin.Z,0);
        RayZones[Zone].DU:=Vector4(RayU.X,RayU.Y,RayU.Z,0);RayZones[Zone].DV:=Vector4(RayV.X,RayV.Y,RayV.Z,0);
        RayZones[Zone].Ray:=Vector4(RayEnd.Normalize.X,RayEnd.Normalize.Y,RayEnd.Normalize.Z,RayEnd.Length);
      end;
      FFrameRtx:=FRtx.Trace(RayZones);
    end;
  end;
  FShadowMinDepth:=MinDepth;FShadowMaxDepth:=MaxDepth;
  if FFrameScreen and FForest.Ready then FForest.ContextClose;
  Partitions:=TemporalShadowPartitions;
  { RTX supplies buildings directly; only vegetation is bucketed then.
    Include backend readiness in invalidation, so an old raster building
    silhouette can never survive a transition to hardware tracing. }
  if not FWorldShadows or FFrameScreen then Partitions:=0;
  ForestRevision:=FRtxRevision;
  for I:=0 to FWorldCasters.Count-1 do
    if FWorldCasters[I] is TTreeShadowSource then
      ForestRevision:=ForestRevision xor TTreeShadowSource(FWorldCasters[I]).ShadowCacheRevision;
  FTemporal.BeginFrame(Partitions,FTileSize,TemporalShadowLiveNear,
    TemporalShadowStatic and not (FFrameRtx or FFrameScreen),
    (FMembershipRevision shl 32) xor FRtxRevision xor
    (QWord(Ord(RenderTreesActive)) shl 63) xor (QWord(Ord(FRtxRequested)) shl 62) xor
    (QWord(Ord(FFrameRtx)) shl 61),ForestRevision,D);
  BeginVegetationShadowPass(CameraPosition);
  try
    if FRtxRequested and FWorldShadows and not FFrameScreen then begin
      FTreeCasters.Clear;ForestRevision:=FRtxRevision;
      for I:=0 to FWorldCasters.Count-1 do
        if FWorldCasters[I] is TTreeShadowSource then begin
          FTreeCasters.Add(FWorldCasters[I]);
          ForestRevision:=(ForestRevision xor QWord(PtrUInt(FWorldCasters[I])))*16777619;
          ForestRevision:=ForestRevision xor TTreeShadowSource(FWorldCasters[I]).ShadowCacheRevision;
        end;
      FForest.PrefetchOffset:=ShadowAhead;
      FForest.Prepare(Viewport,FTreeCasters,ForestRevision,D,Side,Up,
        FLayout.Zones[3].X,FLayout.Zones[3].Y,FZoneHalfExtent[3],
        MinDepth,MaxDepth,FTileSize);
    end;
    if FMeasureStages then begin FStageCpuMS[3]:=TimerSeconds(Timer,StageStarted)*1000;StageStarted:=Timer end;
    for Zone := 0 to 3 do
    begin
      FRenderingZone := Zone;
      H := FZoneHalfExtent[Zone];
      Step := 2 * H / FTileSize;
      CenterX := FLayout.Zones[Zone].X;
      CenterY := FLayout.Zones[Zone].Y;
      FTemporal.PrepareStatic(Zone,@RenderStatic,Side,Up,CenterX,CenterY,H,MinDepth,MaxDepth);
      if not (FFrameRtx and (Zone=3) and FForest.Ready) then
        FTemporal.PrepareZone(Zone,@RenderPartition,Side,Up,CenterX,CenterY,H,MinDepth,MaxDepth)
      else FTemporal.SkipZone(Zone);
      Q := Side * CenterX + Up * CenterY;
      Eye := Q + D * MinDepth;
      FLight.FdProjectionLocation.Value := Eye;
      FLight.FdProjectionRectangle.Value := Vector4(-H, -H, H, H);
      Matrices[Zone] := FLight.GetProjectorMatrix;
      { Raster model-view and BVH transforms round at different stages.
        Include their Single-coordinate error bound, especially hundreds of
        kilometres from the route origin; texel bias alone was sub-millimetre. }
      Bias.Data[Zone] := (Min(0.03, Step * 0.25) +
        2*1.1920929e-7*Max(Abs(Eye.X),Max(Abs(Eye.Y),Abs(Eye.Z)))) / DepthSpan;
      { The front wheel can be outside the camera's finest zone. Sample
        the first containing tile, before adding riders to its world depth. }
      if FProbeEnabled and (FProbeZone < 0) then
      begin
        FProbeClip := RelativeShadowMatrix(Matrices[Zone], FProbePoint).MultPoint(TVector3.Zero);
        FProbeClip.Z := FProbeClip.Z - 2 * Bias.Data[Zone];
        if (Abs(FProbeClip.X) < Min(0.98, 1 - 0.18 / H)) and
           (Abs(FProbeClip.Y) < Min(0.98, 1 - 0.18 / H)) and
           (Abs(FProbeClip.Z) < 1) then FProbeZone := Zone;
      end;
      FSelected.Clear;
      for I := 0 to N - 1 do
      begin
        if (FBounds[I].MaxX < CenterX - H - Step * 2) or
           (FBounds[I].MinX > CenterX + H + Step * 2) or
           (FBounds[I].MaxY < CenterY - H - Step * 2) or
           (FBounds[I].MinY > CenterY + H + Step * 2) then Continue;
        if Zone > 0 then
        begin
          { The finer zone supplies this interior. Leave a band wider than
            the shader blend and PCF footprint on both sides of the seam. }
          Inner := FZoneHalfExtent[Zone - 1] * 0.80 - Step * 2;
          if (FBounds[I].MinX > PreviousX - Inner) and
             (FBounds[I].MaxX < PreviousX + Inner) and
             (FBounds[I].MinY > PreviousY - Inner) and
             (FBounds[I].MaxY < PreviousY + Inner) then Continue;
        end;
        FSelected.Add(FBounds[I].Caster);
      end;
      FZoneCasterCount[Zone] := FSelected.Count;
      { Clear even an empty tile, otherwise old silhouettes survive motion. }
      Resource.UpdateRegion(@RenderSelected, FLight,
        (Zone and 1) * RenderTileSize, (Zone shr 1) * RenderTileSize, RenderTileSize, RenderTileSize);
      Inc(FRasterPasses);
      PreviousX := CenterX; PreviousY := CenterY;
    end;
  finally
    EndVegetationShadowPass;
    FViewport := nil;
    FSelected.Clear;
  end;
  if FMeasureStages then begin FStageCpuMS[4]:=TimerSeconds(Timer,StageStarted)*1000;StageStarted:=Timer end;
  if FFrameScreen or (FProbeEnabled and (FProbeZone < 0)) then FProbe.Reset;
  Viewport.Camera.GetWorldView(CameraPosition,CameraDirection,CameraUp);
  CurrentWorldMatrices := Matrices;
  CurrentReceiverCamera := CameraPosition;
  for Zone:=0 to 3 do
    CurrentMatrices[Zone]:=RelativeShadowMatrix(Matrices[Zone],CameraPosition);
  CurrentBias := Bias;
  CurrentMatrix := Matrices[0];
  { Publish the completed image coordinates without graph/source changes:
    the normal pass must reuse the geometry prepared by the shadow pass. }
  EnterCriticalSection(RegistryLock);
  try SyncGroundRiderShadowEffects(False);
  finally LeaveCriticalSection(RegistryLock) end;
  if FMeasureStages then begin
    FStageCpuMS[8]:=TimerSeconds(Timer,StageStarted)*1000;
    if TimerSeconds(Timer,StartTime)>0.2 then
      WritelnLog('Shadow stages',Format('bounds=%.1f texture=%.1f receivers=%.1f prepare=%.1f zones=%.1f world=%.1f actors=%.1f finish=%.1f',
        [FStageCpuMS[0],FStageCpuMS[1],FStageCpuMS[2],FStageCpuMS[3],FStageCpuMS[4],FStageCpuMS[6],FStageCpuMS[7],FStageCpuMS[8]]));
  end;
  FSubmitMilliseconds := TimerSeconds(Timer, StartTime) * 1000;
  if TemporalShadowMeasure then FShadowTimer.EndSample;
  Inc(FRenderSerial);
  FCaptures := CachedMeshCaptures - StartCaptures;
  FCacheDraws := CachedMeshDraws - StartDraws;
end;

function TRiderShadowAtlas.TryGetScreenCasterRay(out ToSun:TVector3;
  out MaxRayDistance,ConeTangent:Single):Boolean;
begin
  ToSun:=TVector3.Zero;MaxRayDistance:=0;ConeTangent:=0;
  Result:=FRtxRequested and FRtxScreenShadows and FWorldShadows and not FReflectionOnly and (FRtx<>nil);
  if Result then Result:=FRtx.TryGetScreenCasterRay(ToSun,MaxRayDistance,ConeTangent);
end;
procedure TRiderShadowAtlas.RtxSnapshot(const J:TJSONObject);
const StageNames:array[0..8]of string=('setup_bounds','map_prepare','receiver_prepare',
  'backend_cache','zones_total','world_render','trees_render','actors_render','publish');
var Zones:TJSONArray; Row,Temporal,Stages:TJSONObject; I:Integer;
begin
  J.Add('enabled',FRtxRequested);
  J.Add('screen_world_pass',FFrameScreen);
  J.Add('reflection_only',FFrameRendered and FReflectionOnly);
  if not FFrameRendered or FFrameScreen or FReflectionOnly then J.Add('raster_depth_bytes',0)
  else J.Add('raster_depth_bytes',Int64(FMap.Size)*FMap.Size*4);
  J.Add('raster_passes',FRasterPasses);
  J.Add('preparation_status',ShadowStatusNames[PreparationStatus]);
  J.Add('screen_submitted',ScreenSubmitted);
  J.Add('used_this_frame',FFrameRendered and FWorldShadows and (FFrameRtx or ScreenSubmitted or
    ((FRtx<>nil) and FRtx.ReflectionSubmitted) or
    ((FRasterPasses=4) and FRtxRequested and FRtxRasterComparison and FForest.Ready)));
  if FRtx<>nil then FRtx.Snapshot(J) else begin
    J.Add('active',FRtxRequested and FRtxRasterComparison and FForest.Ready);
    J.Add('failed',False);J.Add('trace_fallbacks',0);
    J.Add('cached_raster',FRtxRequested and FRtxRasterComparison);
    J.Add('individual_tree_bakes',0);J.Add('tree_cards',0);
  end;
  FForest.Snapshot(J);
  Temporal:=TJSONObject.Create;FTemporal.Snapshot(Temporal);
  Temporal.Add('requested_partitions',TemporalShadowPartitions);
  Temporal.Add('trees_only',FFrameRtx);
  Temporal.Add('gpu_last_ms',FShadowGpuMS);
  Temporal.Add('gpu_sum_ms',FShadowGpuSumMS);
  Temporal.Add('gpu_samples',Int64(FShadowGpuSamples));
  Temporal.Add('cpu_submit_ms',FSubmitMilliseconds);
  Temporal.Add('cpu_stages_enabled',FMeasureStages);
  Stages:=TJSONObject.Create;Temporal.Add('cpu_stages_ms',Stages);
  for I:=0 to High(FStageCpuMS)do Stages.Add(StageNames[I],FStageCpuMS[I]);
  J.Add('temporal',Temporal);
  J.Add('avatar_receiver',FAvatarReceiver);
  J.Add('view_distance',FLayout.ViewDistance);
  J.Add('forward_extension',FForwardExtension);J.Add('motion_mps',FMotion.Speed);
  J.Add('atlas_size',FAtlasSize);
  J.Add('probe_zone',FProbeZone);
  Zones:=TJSONArray.Create;
  for I:=0 to 3 do begin
    Row:=TJSONObject.Create;
    Row.Add('focus',TJSONArray.Create([FLayout.Zones[I].Focus.X,FLayout.Zones[I].Focus.Y,FLayout.Zones[I].Focus.Z]));
    Row.Add('half_extent',FZoneHalfExtent[I]);
    Row.Add('view_depth',FLayout.Zones[I].ViewDepth);
    Row.Add('casters',FZoneCasterCount[I]);
    Zones.Add(Row);
  end;
  J.Add('receivers',Zones);
end;

function TRiderShadowAtlas.DebugInfo: String;
begin
  Result := Format('size=%d tiles=%d filter=%d extent=%.0f,%.0f,%.0f,%.0f visible=%d casters=%d,%d,%d,%d submit_ms=%.3f frames=%d captures=%d cached_draws=%d world=%d world_sources=%d world_shapes=%d probe=%.3f focus=%.3f,%.3f,%.3f probe_zone=%d',
    [FAtlasSize, FTileSize, FFilter, FZoneHalfExtent[0], FZoneHalfExtent[1], FZoneHalfExtent[2], FZoneHalfExtent[3], FVisibleCasterCount, FZoneCasterCount[0], FZoneCasterCount[1],
     FZoneCasterCount[2], FZoneCasterCount[3], FSubmitMilliseconds,
    FRenderSerial, FCaptures, FCacheDraws, Ord(FWorldShadows), FWorldCasters.Count, FWorldShapeCount, FProbe.Coverage(FProbePoint), FFocus.X, FFocus.Y, FFocus.Z, FProbeZone])+Format(' rtx=%d avatar_receiver=%d view_distance=%.1f',[Ord(FFrameRtx),Ord(FAvatarReceiver),FLayout.ViewDistance]);
end;

initialization
  InitCriticalSection(RegistryLock);
  CurrentMatrix := TMatrix4.Identity;
  CurrentWorldMatrices[0] := TMatrix4.Identity;
  CurrentWorldMatrices[1] := TMatrix4.Identity;
  CurrentWorldMatrices[2] := TMatrix4.Identity;
  CurrentWorldMatrices[3] := TMatrix4.Identity;
  CurrentMatrices := CurrentWorldMatrices;
  TTextureResource.RegisterClass(TRiderShadowTextureResource);
{ Views may be freed after this unit finalizes. Keep the registry lock
  alive until process teardown so their effect destructors can unregister. }
end.

{ GameScreenFX — screen-space post-processing, each effect individually
  switchable:

    Pass 1  (outdoor lighting) — aerial perspective or distance fog, edge
                                resolve, local lights and horizontal bloom
    Pass 2  (Anime)          — painted sky, material ramps, inked contours
    Pass 3  (bloom V + tone)  — vertical bloom half; ACES filmic tone map
    Pass 4  (Kuwahara)        — painterly smoothing that keeps edges
                                (oil-paint look); OFF by default, expensive
    Pass 5  (stylize)         — color posterization + procedural hatching in
                                the shadows (comic/hand-drawn look); OFF by
                                default
    Pass 6  (Trip)           — ride-driven palette, sky and wheel trail
    Pass 7  (optical softness) — distant and lens-edge blur. One pass;
                                keeps the central rider area and UI sharp.

  Individual switches: FogEnabled, BloomEnabled, ToneEnabled,
  PosterizeEnabled, KuwaharaEnabled, HatchEnabled, TripEnabled, SofteningLevel — plus
  the master Enabled.
  On outdoor rides the first pass also handles perspective through clear
  air. The optional fog replaces it. At dusk and night the same pass applies
  the time of day and local lighting even with optional effects disabled.
  Each other pass only runs when one of its effects is enabled.

  All seven nodes stay attached to the viewport. CGE prepares even disabled
  screen effects on its first BeforeRender during loading and retains their
  programs across Enabled changes. Disabled passes do not render or request
  a depth buffer; no shader compilation is needed when an effect is toggled.

  FOG works off the DEPTH buffer, so it covers EVERYTHING that writes depth —
  including the raw-GL instanced vegetation that never receives TCastleFog.
  Keep Viewport.Fog = nil while it is on (double fog otherwise). Sky is
  detected by the exact clear depth (1), never by an arbitrary depth epsilon
  or a fraction of the far plane, which may be infinite.
  FogClearZone (0 = off) keeps a fully clear sphere around the camera: the
  fog distance is measured from its BOUNDARY, not from the eye, so the
  near scene stays crisp and the falloff still starts from zero there.

  All tunables are shader uniforms exposed as properties — adjustable at
  runtime without shader rebuilds. Vignette and grain intentionally NOT
  included.

  Usage (see gameviewplay):
    FScreenFX := TScreenFX.Create(MainViewport);   // after the viewport exists
    FScreenFX.KuwaharaEnabled := True;             // toggle one effect
    FScreenFX.Enabled := False;                    // master off
    FreeAndNil(FScreenFX);                         // in Stop }
unit GameScreenFX;

{$mode objfpc}{$H+}

interface

uses
  GameRideStyle, GameAnime, GameTrip, GameWheelContacts, GameVehicleShadows, GameLocalLightShadows, GameStreetLighting, GameStreetLightGrid, Osm3dFixedLights,SceneDaylight, Classes, SysUtils, fpjson,
  CastleViewport, CastleVectors, CastleProjection, X3DNodes, X3DFields, CastleRenderOptions;

type
  TSFFloatArray = array of TSFFloat;

  TScreenFX = class
  private
    FViewport: TCastleViewport;
    FDaylight, FViewSun:TSFVec4f;
    FOutdoor:Boolean;
    FWheelContacts:TWheelContacts;
    FVehicleShadows:TVehicleShadows;
    FCarPose:TMFVec4f;
    FCarData:TVehicleShadowData;
    FWheelCenters,FWheelAxes:TSFMatrix4f;
    FTowardSun:TVector3;
    FLocalShadows:TLocalLightShadows;
    FBeamOrigins,FBeamDirections,FInverseProjection:TSFMatrix4f;
    FBotOrigins,FBotDirections:array[0..1] of TSFMatrix4f;
    FBotCount:TSFFloat;
    FNeedDaylight,FMeasureReceivers:Boolean;
    FStreet:TStreetLighting;
    FFixedGroups,FFixedBases:array[0..2] of TSFMatrix4f;
    FFixedPoints:TFixedLampSelection;
    FFixedCount:TSFFloat;
    FFixedIntensity:TSFMatrix4f;
    FFixedFaults:array[0..MaxRideFixedLights-1] of Cardinal;
    FProbeLampLimit:Integer;
    FBloomH, FBloomV, FKuwahara, FStylize, FSoftening: TScreenEffectNode;
    FTripPass: TScreenEffectNode;
    FTrip: TTripEffect;
    FVisualStyle: TRideVisualStyle;
    FAnimePass: TScreenEffectNode;
    FAnime: TAnimeEffect;
    FIslandSky, FCapeOcean: Boolean;
    FSeaHaze: TSFFloat;
    FKeepMaterial: TSFFloat;
    FTripCamera: PtrUInt;
    FSofteningLevel: Integer;
    FUniSoftStrength, FUniSoftRadius, FUniDepthNear, FUniDepthFar,
      FUniDepthOrtho: TSFFloat;
    FPreviousProjection: TProjectionEvent;
    FPreviousScreenEmission: Boolean;
    { uniform handles (threshold/strength live in both bloom passes) }
    FUniThresholdH, FUniThresholdV: TSFFloat;
    FUniStrengthH, FUniStrengthV: TSFFloat;
    FUniExposure, FUniToneMix: TSFFloat;
    { fog uniforms — live only in bloom pass 1 (the depth-reading pass) }
    FUniFogColor: TSFVec3f;
    FUniFogRange, FUniFogNear, FUniFogFar, FUniFogClear: TSFFloat;
    { stylize uniforms }
    FUniPosterLevels, FUniHatchStrength: TSFFloat;
    FEnabled: Boolean;
    { individual effect switches }
    FFogEnabled, FBloomEnabled, FToneEnabled: Boolean;
    FPosterEnabled, FKuwaharaEnabled, FHatchEnabled: Boolean;
    FBloomThreshold, FBloomStrength, FToneExposure, FToneMix: Single;
    FFogColor: TVector3;
    FFogRange, FFogDepthNear, FFogDepthFar, FFogClearZone: Single;
    FPosterLevels, FHatchStrength: Single;
    procedure ProjectionChanged(var Projection: TProjection);
    procedure SetSofteningLevel(const Value: Integer);
    function MakeEffect(const FragmentCode: String;
      const UniNames: array of String; const UniValues: array of Single;
      out UniFields: TSFFloatArray;
      const ANeedsDepth: Boolean;
      out ShaderNode: TComposedShaderNode): TScreenEffectNode;
    { Push effective uniform values (a disabled effect sends its "off"
      sentinel) and enable/disable whole passes whose effects are all off. }
    procedure ApplyState;
    procedure SetEnabled(const V: Boolean);
    procedure SetFogEnabled(const V: Boolean);
    procedure SetBloomEnabled(const V: Boolean);
    procedure SetToneEnabled(const V: Boolean);
    procedure SetPosterizeEnabled(const V: Boolean);
    procedure SetKuwaharaEnabled(const V: Boolean);
    procedure SetHatchEnabled(const V: Boolean);
    procedure SetVisualStyle(const Value: TRideVisualStyle);
    function GetTripEnabled: Boolean;
    procedure SetTripEnabled(const V: Boolean);
    procedure SetBloomThreshold(const V: Single);
    procedure SetBloomStrength(const V: Single);
    procedure SetToneExposure(const V: Single);
    procedure SetToneMix(const V: Single);
    procedure SetFogColor(const V: TVector3);
    procedure SetFogRange(const V: Single);
    procedure SetFogClearZone(const V: Single);
    procedure SetFogDepthNear(const V: Single);
    procedure SetFogDepthFar(const V: Single);
    procedure SetPosterizeLevels(const V: Single);
    procedure SetHatchStrength(const V: Single);
  public
    constructor Create(AViewport: TCastleViewport);
    destructor Destroy; override;

    { Master switch for all passes (default True). }
    property LocalShadows:TLocalLightShadows read FLocalShadows;
    property ProbeLampLimit:Integer read FProbeLampLimit write FProbeLampLimit;
    property WheelContacts:TWheelContacts read FWheelContacts write FWheelContacts;
    property VehicleShadows:TVehicleShadows read FVehicleShadows write FVehicleShadows;
    property Enabled: Boolean read FEnabled write SetEnabled;
    { 0 off, 1 subtle, 2 stronger. No change to colour/exposure or to the UI. }
    property SofteningLevel: Integer read FSofteningLevel write SetSofteningLevel;
    procedure BeginLocalShadows(AEnabled,World:Boolean;const Beams:TRideBeams;
      const Bots:TBotHeadlights;BotCount:Integer);
    { Called for the ride viewport only. The direction is towards the visible
      sun, not the artificial key light left in the sky during the night. }
    procedure SetWorldSun(const Toward:TVector3; Outdoor:Boolean; IslandSky:Boolean=False; CapeOcean:Boolean=False);
    procedure UpdateDaylight(const Beams:TRideBeams;const Bots:TBotHeadlights;BotCount:Integer;
      WorldShadows:Boolean=True;MeasureReceivers:Boolean=False);
    function RideLightingDiagnostics:TJSONObject;
    function ActivePassCount: Integer;
    { ── individual effect switches ── }
    property FogEnabled: Boolean read FFogEnabled write SetFogEnabled;             { default True }
    property BloomEnabled: Boolean read FBloomEnabled write SetBloomEnabled;       { default False }
    property ToneEnabled: Boolean read FToneEnabled write SetToneEnabled;          { default False }
    property PosterizeEnabled: Boolean read FPosterEnabled write SetPosterizeEnabled; { default False }
    property KuwaharaEnabled: Boolean read FKuwaharaEnabled write SetKuwaharaEnabled; { default False; expensive (~36 taps) }
    property VisualStyle: TRideVisualStyle read FVisualStyle write SetVisualStyle;
    property TripEnabled: Boolean read GetTripEnabled write SetTripEnabled;
    function AnimeRunning: Boolean;
    property Trip: TTripEffect read FTrip;
    function TripRunning: Boolean;
    procedure AdvanceTrip(const Input: TTripInput; RideDt, UiDt: Single);
    property HatchEnabled: Boolean read FHatchEnabled write SetHatchEnabled;       { default False }

    { Brightness where glow starts to pick up (soft smoothstep knee).
      Default 0.62 — LDR frames need a fairly low knee. }
    property BloomThreshold: Single read FBloomThreshold write SetBloomThreshold;
    { Overall glow intensity added to the frame. Default 0.55. }
    property BloomStrength: Single read FBloomStrength write SetBloomStrength;
    { Pre-tonemap exposure. >1 compensates the ACES curve darkening mids on
      an LDR input. Default 1.15. }
    property ToneExposure: Single read FToneExposure write SetToneExposure;
    { Blend between the untouched frame (0) and the tonemapped one (1).
      Default 0.8 — keeps a bit of the original punch. }
    property ToneMix: Single read FToneMix write SetToneMix;

    { ── depth-based fog (covers raw-GL vegetation too) ── }
    { Distance (m) where ~98% of the scene color is gone. Default 900.
      Keep Viewport.Fog = nil while the fog is on! }
    property FogRange: Single read FFogRange write SetFogRange;
    { Радиус чистой зоны вокруг камеры, м: ближе него тумана нет вообще, а
      дальше дальность отсчитывается ОТ ЕГО ГРАНИЦЫ — на границе эффективное
      расстояние 0, ровно как у камеры при FogClearZone=0, поэтому спад
      начинается с нуля и стыка/ступеньки не возникает. FogRange при этом
      меряется от границы, а не от глаза: полное гашение — на
      FogClearZone + FogRange. Default 0 — прежнее поведение (туман от самой
      камеры). }
    property FogClearZone: Single read FFogClearZone write SetFogClearZone;
    { Fog color — match the horizon/sky color, the sky itself is not fogged.
      Default (0.75, 0.80, 0.88), a pale blue-gray. }
    property FogColor: TVector3 read FFogColor write SetFogColor;
    { Camera near/far used to turn depth-buffer values into meters.
      Updated from the effective viewport projection before each render;
      far=0 is CGE's infinite far plane. }
    property FogDepthNear: Single read FFogDepthNear write SetFogDepthNear;
    property FogDepthFar: Single read FFogDepthFar write SetFogDepthFar;

    { ── stylization ── }
    { Color quantization steps per channel (comic/poster look). Default 6. }
    property PosterizeLevels: Single read FPosterLevels write SetPosterizeLevels;
    { How dark the procedural pencil strokes in the shadows are, 0..1.
      Default 0.5. }
    property HatchStrength: Single read FHatchStrength write SetHatchStrength;
  end;

implementation

uses ActorScreenMaterial, Math, Osm3dSunSky, Osm3dSceneLighting, Osm3dTripGarden;

const
  { A normalized gather, with a fixed footprint per resolution and mode. Its
    blend changes continuously, so camera motion cannot cause tap-radius steps.
    Lens softness depends on screen position, independently of scene depth;
    protect an oval around the rider, not the whole foreground plane.
    Reject closer samples to prevent sharp foreground silhouettes bleeding
    into the background. No history buffer, autofocus jumps or temporal noise. }
  SofteningFrag: String =
    'uniform float soft_strength, soft_radius;' + LineEnding +
    'uniform float depth_near, depth_far, depth_ortho;' + LineEnding +
    'float fx_depth(ivec2 p) {' + LineEnding +
    '  float d = screen_get_depth_fast(p);' + LineEnding +
    '  if (depth_ortho > 0.5) return mix(depth_near, depth_far, d);' + LineEnding +
    '  if (depth_far <= 0.0) return depth_near / max(1.0-d, 1e-7);' + LineEnding +
    '  return depth_near / max(1.0-d*(1.0-depth_near/depth_far), 1e-7);' + LineEnding +
    '}' + LineEnding +
    'void fx_tap(ivec2 p, ivec2 offset, float kernel, float z,' + LineEnding +
    '            inout vec3 sum, inout float weight) {' + LineEnding +
    '  ivec2 q = clamp(p+offset, ivec2(0), ivec2(screen_width-1, screen_height-1));' + LineEnding +
    '  float dz = fx_depth(q);' + LineEnding +
    '  float w = kernel * smoothstep(z-max(1.0,z*0.12), z-max(0.2,z*0.025), dz);' + LineEnding +
    '  sum += screen_get_color(q).rgb*w; weight += w;' + LineEnding +
    '}' + LineEnding +
    'void main(void) {' + LineEnding +
    '  ivec2 p = screen_position();' + LineEnding +
    '  vec4 base = screen_get_color(p);' + LineEnding +
    '  float z = fx_depth(p);' + LineEnding +
    '  vec2 uv = (vec2(p)+0.5)/vec2(screen_width,screen_height);' + LineEnding +
    '  float edge = length((uv-vec2(0.5,0.45))*vec2(2.0,1.5));' + LineEnding +
    '  float distant = smoothstep(24.0,160.0,z);' + LineEnding +
    '  float peripheral = smoothstep(0.52,0.98,edge);' + LineEnding +
    '  float blend = soft_strength*max(0.75*distant,peripheral);' + LineEnding +
    '  if (blend < 0.002) { gl_FragColor=base; return; }' + LineEnding +
    '  int r = int(max(1.0,floor(float(screen_height)*soft_radius/900.0+0.5)));' + LineEnding +
    '  vec3 sum=base.rgb*4.0; float weight=4.0;' + LineEnding +
    '  fx_tap(p,ivec2(r,0),2.0,z,sum,weight); fx_tap(p,ivec2(-r,0),2.0,z,sum,weight);' + LineEnding +
    '  fx_tap(p,ivec2(0,r),2.0,z,sum,weight); fx_tap(p,ivec2(0,-r),2.0,z,sum,weight);' + LineEnding +
    '  fx_tap(p,ivec2(r,r),1.0,z,sum,weight); fx_tap(p,ivec2(-r,r),1.0,z,sum,weight);' + LineEnding +
    '  fx_tap(p,ivec2(r,-r),1.0,z,sum,weight); fx_tap(p,ivec2(-r,-r),1.0,z,sum,weight);' + LineEnding +
    '  fx_tap(p,ivec2(2*r,0),0.5,z,sum,weight); fx_tap(p,ivec2(-2*r,0),0.5,z,sum,weight);' + LineEnding +
    '  fx_tap(p,ivec2(0,2*r),0.5,z,sum,weight); fx_tap(p,ivec2(0,-2*r),0.5,z,sum,weight);' + LineEnding +
    '  gl_FragColor=vec4(mix(base.rgb,sum/weight,blend),base.a);' + LineEnding +
    '}';
  { ── Pass 1: depth fog + horizontal bloom ──
    Fog: reconstruct linear eye distance from the depth buffer ONCE (for the
    center pixel) and mix toward fog_color (exp2 falloff). The glow gathered
    from neighbours is multiplied by the SAME transmittance — a bright object
    deep in the fog then blooms as dimly as it looks; neighbouring taps sit at
    nearly the same distance, so the approximation is invisible and it saves
    8 depth fetches per pixel.
    Only the exact clear-depth value is sky: a raw-depth epsilon wrongly
    classifies distant geometry because perspective depth is nonlinear. }
  BloomFragH: String =
    SKY_AIR_GLSL+
'uniform vec4 fx_daylight,fx_view_sun;'+#10+
'uniform float fx_keep_material,fx_cape_ocean;'+#10+
'uniform mat4 fx_beam_origins,fx_beam_dirs,fx_inverse_projection;'+#10+
'uniform mat4 fx_bot_origins0,fx_bot_dirs0,fx_bot_origins1,fx_bot_dirs1;'+#10+
'uniform float fx_bot_count;'+#10+
'uniform mat4 fx_fixed0,fx_fixed1,fx_fixed2,fx_fixed_intensity;'+#10+
'uniform float fx_fixed_count;'+#10+
'uniform mat4 fx_wheel_centers,fx_wheel_axes;'+#10+
'// Distances in view-space metres. The two support points follow the slope.'+#10+
'float fx_wheel_occlusion(vec3 p){'+#10+
'  float shade=0.;'+#10+
'  for(int i=0;i<4;i++){'+#10+
'    vec4 c=fx_wheel_centers[i];if(c.w<=0.)break;'+#10+
'    vec3 d=p-c.xyz;float d2=dot(d,d);if(d2>1.72)continue;'+#10+
'    vec4 axis=fx_wheel_axes[i];float along=abs(dot(d,axis.xyz));'+#10+
'    float side2=max(0.,d2-along*along),offset=along-axis.w;'+#10+
'    float nearRubber=.65*exp2(-side2*810.-offset*offset*138.);'+#10+
'    float penumbra=.21*exp2(-side2*133.-offset*offset*23.);'+#10+
'    float between=.065*exp2(-side2*49.-along*along*4.);'+#10+
'    shade=max(shade,c.w*(nearRubber+penumbra+between));'+#10+
'  }'+#10+
'  return min(.77,shade);'+#10+
'}'+#10+
    {$I GameLocalLightShadows.glsl.inc} +
    {$I GameContactShade.glsl.inc} +
    {$I GameVehicleShadows.glsl.inc} +
    SCREEN_EMISSION_GLSL+#10+ROAD_SCREEN_GLSL + {$I GameStreetLighting.glsl.inc} +
'// Sample a fixed patch on the visible surface. Narrow the baseline at' + #10 +
'// distance. Reject far neighbours before reconstructing the tangent so a' + #10 +
'// whisker, a sleeve or the skyline cannot pull a normal across its contour.' + #10 +
'vec3 fx_actor_delta(ivec2 p,ivec2 step_px,vec3 e){' + #10 +
'  ivec2 size=ivec2(screen_width,screen_height);' + #10 +
'  ivec2 q=clamp(p+step_px,ivec2(0),size-ivec2(1));' + #10 +
'  float d=screen_get_depth_fast(q);' + #10 +
'  vec2 uv=(vec2(q)+.5)/vec2(size);' + #10 +
'  vec4 v=fx_inverse_projection*vec4(uv*2.-1.,fx_world_ndc(d),1.);' + #10 +
'  return v.xyz/max(v.w,1.e-7)-e;' + #10 +
'}' + #10 +
'vec3 fx_actor_tangent(vec3 a,vec3 b,float scale){' + #10 +
'  vec2 w=1.-smoothstep(vec2(1.7*scale),vec2(4.0*scale),abs(vec2(a.z,b.z)));' + #10 +
'  return (a*w.x-b*w.y)/max(.002,scale);' + #10 +
'}' + #10 +
'vec3 fx_actor_normal(ivec2 p,vec3 e,vec3 fallback){' + #10 +
'  float basis=fx_inverse_projection[1][1];' + #10 +
'  float px=max(1.e-5,abs(basis)*2.*max(-e.z,.01)/float(screen_height));' + #10 +
'  int k=int(clamp(floor(.022/px+.5),1.,21.));' + #10 +
'  float s=px*float(k);' + #10 +
'  ivec2 d=ivec2(k,0);' + #10 +
'  vec3 dx=fx_actor_tangent(fx_actor_delta(p,d,e),fx_actor_delta(p,-d,e),s);' + #10 +
'  vec3 dy=fx_actor_tangent(fx_actor_delta(p,d.yx,e),fx_actor_delta(p,-d.yx,e),s);' + #10 +
'  vec3 n=cross(dx,dy);' + #10 +
'  float q=dot(n,n);' + #10 +
'  if(q<.04)return fallback;' + #10 +
'  n*=inversesqrt(q);' + #10 +
'  return dot(n,-e)<0.?-n:n;' + #10 +
'}' + #10 +
'vec3 fx_headlight(vec3 eye,vec3 n,vec4 source,vec3 forward,vec3 up,float spread){'+#10+
'    if(source.w<=0.)return vec3(0.);'+#10+
'    vec3 q=eye-source.xyz;'+#10+
'    float z=dot(q,forward);'+#10+
'    if(z<.35 || z>37.)return vec3(0.);'+#10+
'    vec3 right=normalize(cross(forward,up));'+#10+
'    float width=.28+z*spread;'+#10+
'    float x=dot(q,right)/width, y=dot(q,normalize(cross(right,forward)));'+#10+
'    float side=exp(-1.85*x*x);'+#10+
'    float dip=1.-smoothstep(-.025*z,.022*z+.04,y);'+#10+
'    float ground=smoothstep(-.64*z-.25,-.18*z,y);'+#10+
'    float range=(1.-smoothstep(19.,37.,z))*smoothstep(.35,2.2,z);'+#10+
'    float energy=source.w*range*dip*ground*side/(1.+.0018*z*z);'+#10+
'    return vec3(1.,.89,.69)*energy*fx_visibility(eye,n,source.xyz,energy,.048,1.21,vec4(0.),up,true,false);'+#10+
'}'+#10+
    'uniform float bloom_threshold;' + LineEnding +
    'uniform float bloom_strength;' + LineEnding +
    'uniform vec3  fog_color;' + LineEnding +
    'uniform float fog_range;   /* <= 0 disables the fog */' + LineEnding +
    'uniform float fog_clear;   /* clear sphere radius around the eye, m */' + LineEnding +
    'uniform float fog_near;' + LineEnding +
    'uniform float fog_far;' + LineEnding +
    'float fx_lum(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }' + LineEnding +
'// The material tag is discrete. A resolved 235/255 water sample and'+#10+
'// foreground coverage may otherwise look like a different material.'+#10+
'// Accumulate the water contribution during the existing colour resolve.'+#10+
'vec4 fx_surface(ivec2 p,out vec4 sea){'+#10+
'    sea=vec4(0.);'+#10+
'#ifdef MULTI_SAMPLING'+#10+
'    if(fx_cape_ocean>.5){'+#10+
'#if defined(MULTI_SAMPLING_16)'+#10+
'        const int n=16;'+#10+
'#elif defined(MULTI_SAMPLING_8)'+#10+
'        const int n=8;'+#10+
'#elif defined(MULTI_SAMPLING_4)'+#10+
'        const int n=4;'+#10+
'#else'+#10+
'        const int n=2;'+#10+
'#endif'+#10+
'        vec4 total=vec4(0.);'+#10+
'        for(int i=0;i<n;i++){'+#10+
'            vec4 tap=texelFetch(screen,p,i);'+#10+
'            total+=tap;'+#10+
'            if(abs(tap.a-235./255.)<.44/255.)sea+=vec4(tap.rgb,1.);'+#10+
'        }'+#10+
'        sea/=float(n);'+#10+
'        return total/float(n);'+#10+
'    }'+#10+
'#endif'+#10+
'    vec4 tap=screen_get_color(p);'+#10+
'    if(fx_cape_ocean>.5 && abs(tap.a-235./255.)<.44/255.)sea=vec4(tap.rgb,1.);'+#10+
'    return tap;'+#10+
'}'+#10+
'vec3 fx_shelf(vec3 color,float mild){'+#10+
'    float shelf=smoothstep(.22,.735,dot(color,vec3(.27,.64,.09)));'+#10+
'    return mix(color,color*vec3(.527,.747,.854)+vec3(.009,.051,.041),'+#10+
'            mild*shelf*(1.-smoothstep(.59,.87,color.r)));'+#10+
'}'+#10+
'#ifndef MULTI_SAMPLING'+#10+
'// Resolve high-frequency detail in the existing lighting pass. Use the'+#10+
'// gradient of a small neighbourhood to keep silhouettes and smooth ramps.'+#10+
'vec3 fx_resolve(ivec2 p,vec4 center){'+#10+
'    ivec2 last=ivec2(screen_width-1,screen_height-1);'+#10+
'    ivec2 l=max(p-ivec2(1),ivec2(0)),r=min(p+ivec2(1),last);'+#10+
'    vec4 a=screen_get_color(ivec2(l.x,p.y)),b=screen_get_color(ivec2(r.x,p.y));'+#10+
'    vec4 c=screen_get_color(ivec2(p.x,l.y)),d=screen_get_color(ivec2(p.x,r.y));'+#10+
'    vec4 slope=vec4(fx_lum(a.rgb),fx_lum(b.rgb),fx_lum(c.rgb),fx_lum(d.rgb))-fx_lum(center.rgb);'+#10+
'    vec4 dl=abs(slope);'+#10+
'    float high=max(max(dl.x,dl.y),max(dl.z,dl.w));'+#10+
'    if(high<.022)return center.rgb;'+#10+
'    float support=dot(dl,vec4(1.))/high;'+#10+
'    vec4 nw=screen_get_color(l),se=screen_get_color(r);'+#10+
'    vec4 sw=screen_get_color(ivec2(l.x,r.y)),ne=screen_get_color(ivec2(r.x,l.y));'+#10+
'    vec4 diag=vec4(fx_lum(nw.rgb),fx_lum(ne.rgb),fx_lum(sw.rgb),fx_lum(se.rgb))-fx_lum(center.rgb);'+#10+
'    vec2 g=abs(slope.xz-slope.yw+.5*vec2(diag.x-diag.y+diag.z-diag.w,diag.x+diag.y-diag.z-diag.w));'+#10+
'    float isotropic=1.-smoothstep(.85,1.94,max(g.x,g.y)/high);'+#10+
'    float scatter=dot(abs(diag),vec4(.25))/high;'+#10+
'    float multi=smoothstep(.82,2.1,support+.88*scatter);'+#10+
'    float weight=(.325+.343*isotropic)*multi*smoothstep(.022,.114,high);'+#10+
'    // Lamp masks and window emission occupy the surface alpha channel.'+#10+
'    if(fx_daylight.y+fx_daylight.x>.0001){'+#10+
'        float direct=min(min(a.a,b.a),min(c.a,d.a));'+#10+
'        float corner=min(min(nw.a,ne.a),min(sw.a,se.a));'+#10+
'        weight*=rzReadShade(min(center.a,min(direct,corner)));'+#10+
'    }'+#10+
'    vec3 mean=((a.rgb+b.rgb+c.rgb+d.rgb)*2.+nw.rgb+ne.rgb+sw.rgb+se.rgb)/12.;'+#10+
'    return mix(center.rgb,mean,weight);'+#10+
'}'+#10+
'#endif'+#10+
    'vec3 fx_bright(ivec2 p)' + LineEnding +
    '{' + LineEnding +
    '  vec3 c = screen_get_color(p).rgb;' + LineEnding +
    '  /* soft knee: from threshold up to threshold+0.3; a hard step flickers */' + LineEnding +
    '  return c * smoothstep(bloom_threshold, bloom_threshold + 0.3, fx_lum(c));' + LineEnding +
    '}' + LineEnding +
    'void main (void)' + LineEnding +
    '{' + LineEnding +
    '  ivec2 p = screen_position();' + LineEnding +
    '  vec4 sea;vec4 surface=fx_surface(p,sea);' + LineEnding +
    '  vec3 col = surface.rgb;' + LineEnding +
'#ifndef MULTI_SAMPLING'+#10+
'    if(fx_view_sun.w>.5)col=fx_resolve(p,surface);'+#10+
'#endif'+#10+
'    float depth=screen_get_depth_fast(p);'+#10+
    '  float f = 1.0;  /* fog transmittance of THIS pixel: 1 = clear */' + LineEnding +
    '  if (fog_range > 0.0) {' + LineEnding +
    '    float raw_depth = depth;' + LineEnding +
    '    float inv_far = fog_far > 0.0 ? fog_near/fog_far : 0.0;' + LineEnding +
    '    float dist = fog_near / max(1.0-raw_depth*(1.0-inv_far),1e-7);' + LineEnding +
    '    if (raw_depth < 1.0) { /* clear-depth sky; no arbitrary distance cutoff */' + LineEnding +
    '      /* clear zone: measure from its boundary, not from the eye. At the' + LineEnding +
    '         boundary d = 0 — same start as at the camera, so no step. */' + LineEnding +
    '      float d = max(dist - fog_clear, 0.0);' + LineEnding +
    '      float k = d * 2.0 / fog_range;' + LineEnding +
    '      f = exp(-k * k);            /* ~2% scene left at fog_clear+fog_range */' + LineEnding +
    '      col = mix(fog_color, col, f);' + LineEnding +
    '    }' + LineEnding +
    '  }' + LineEnding +
'    bool daylight=fx_daylight.x+fx_daylight.y>.0001;'+#10+
'    bool aerial=fx_view_sun.w>.5 && fog_range<=0.;'+#10+
'    bool contacts=fx_view_sun.w>.5 && fx_wheel_centers[0].w>0.;'+#10+
'    bool feet=fx_view_sun.w>.5 && fx_contact_span.y>.5;'+#10+
'    bool motors=fx_view_sun.w>.5 && fx_car_pose[0].w>0.;'+#10+
'    if(daylight || aerial || contacts || motors || feet){'+#10+
'      vec3 original=col;'+#10+
'      bool sky=depth>=1.;'+#10+
'      vec4 h=fx_inverse_projection*vec4(screenf_01_position*2.-1.,sky?0.:fx_world_ndc(depth),1.);'+#10+
'      vec3 eye=h.xyz/max(h.w,1.e-7),up=vec3(fx_beam_dirs[0].w,fx_beam_dirs[1].w,fx_beam_dirs[2].w);'+#10+
    // Painted details and the two overlapping neck surfaces share this
    // tag. Keep local light and cast shadows, skip only the crease filter.
'      bool portrait=abs(surface.a-'+PortraitSurfaceTag+'/255.)<.44/255.;'+#10+
'      bool softSurface=!sky && (portrait || abs(surface.a-'+ActorSurfaceTag+'/255.)<.44/255.);'+#10+
'      if(fx_view_sun.w>.5 && !sky && -eye.z<78. && eye.z<0. && !portrait){'+#10+
'        float recess=fx_contact_shade(p,depth,-eye.z,softSurface);'+#10+
'        col*=1.-vec3(1.,.968,.934)*recess*f;'+#10+
'      }'+#10+
'      if(daylight){'+#10+
'        vec3 normal=cross(dFdx(eye),dFdy(eye));normal*=inversesqrt(max(dot(normal,normal),1.e-15));'+#10+
'        if(dot(normal,-eye)<0.)normal=-normal;'+#10+
'        if(softSurface && fx_daylight.z>.001 && -eye.z<22.)normal=fx_actor_normal(p,eye,normal);'+#10+
'        float pavement=-1.,roadFlux=0.;vec3 roadAdd=vec3(0.);'+#10+
'        bool roadReceiver=false;'+#10+
'        if(!sky && fx_daylight.z>.001 && dot(normal,up)>.62){'+#10+
'          float tag=rzReadRoad(surface.a);roadReceiver=tag>=0.;'+#10+
'          if(dot(eye,up)<.06)pavement=tag;'+#10+
'        }'+#10+
'        if(depth<1.){'+#10+
'          col*=mix(vec3(1.),vec3(1.03,.81,.70),fx_daylight.x);'+#10+
'          float y=dot(col,vec3(.2126,.7152,.0722));'+#10+
'          vec3 moonlit=mix(vec3(y),col,.65)*vec3(.185,.222,.318);'+#10+
'          col=mix(col,moonlit,fx_daylight.y);'+#10+
'          // Preserve the actual reflected light through the night transform.'+#10+
'          // It already includes the lamp hue, Fresnel and ripple filtering.'+#10+
'          if(fx_daylight.y>.70 && abs(surface.a-235./255.)<.44/255.){'+#10+
'            float light=smoothstep(.70,1.,fx_daylight.y)*smoothstep(.15,.55,original.r);'+#10+
'            light*=smoothstep(-.032,.094,original.r-original.b);'+#10+
'            col=mix(col,original,.82*light);'+#10+
'          }'+#10+
'          // Opaque materials supply emission coverage before the fog and daylight pass.'+#10+
'          if(!softSurface && pavement<0. && !rzReceiverTag(surface.a))col=mix(original,col,rzReadShade(surface.a));'+#10+
'          if(fx_beam_origins[0].w+fx_beam_origins[1].w+fx_beam_origins[2].w+fx_beam_origins[3].w+fx_bot_count>0.){'+#10+
'            vec3 lighting=vec3(0.);'+#10+
'            for(int i=0;i<4;i++)lighting+=fx_headlight(eye,normal,fx_beam_origins[i],fx_beam_dirs[i].xyz,up,i==0?.20:.27);'+#10+
'            if(fx_bot_count>.5)for(int i=0;i<4;i++){'+#10+
'              if(float(i)<fx_bot_count)lighting+=fx_headlight(eye,normal,fx_bot_origins0[i],fx_bot_dirs0[i].xyz,up,.20);'+#10+
'              if(float(i+4)<fx_bot_count)lighting+=fx_headlight(eye,normal,fx_bot_origins1[i],fx_bot_dirs1[i].xyz,up,.20);'+#10+
'            }'+#10+
'            lighting=min(lighting,vec3(1.35));'+#10+
'            if(roadReceiver){roadAdd=(original*.82+vec3(.171,.164,.149))*lighting;roadFlux=lighting.r;}'+#10+
'            else col+=(softSurface?original*1.12+vec3(.045):original*.76+vec3(.23,.22,.19))*lighting;'+#10+
'          }'+#10+
'        }'+#10+
'        if((fx_fixed_count>.5 || fx_grid_view[3].w>0.) && fx_daylight.z>.001){'+#10+
'          vec3 ray=normalize(eye);'+#10+
'          vec3 spill=sky?vec3(0.):fx_street_spill(eye,ray,normal,up,pavement);float glow=0.,dimming=0.;'+#10+
'          for(int k=0;k<4;k++){'+#10+
'            if(float(k)<fx_fixed_count)spill+=fixedLamp(eye,ray,normal,up,pavement,fx_fixed0[k],fx_foot0[k],fx_fixed_intensity[0][k],sky,glow,dimming);'+#10+
'            if(float(k+4)<fx_fixed_count)spill+=fixedLamp(eye,ray,normal,up,pavement,fx_fixed1[k],fx_foot1[k],fx_fixed_intensity[1][k],sky,glow,dimming);'+#10+
'            if(float(k+8)<fx_fixed_count)spill+=fixedLamp(eye,ray,normal,up,pavement,fx_fixed2[k],fx_foot2[k],fx_fixed_intensity[2][k],sky,glow,dimming);'+#10+
'          }'+#10+
'          col*=1.-dimming*fx_daylight.z;'+#10+
'          // Preserve the diffuse calibration on non-road surfaces. The asphalt'+#10+
'          // response uses a stronger contribution from the surface colour.'+#10+
'          vec3 bounce=softSurface?original*1.22+vec3(.050,.046,.040):original*.64+vec3(.32,.29,.25);'+#10+
'          spill=min(spill,vec3(1.85))*fx_daylight.z;'+#10+
'          if(roadReceiver){roadAdd+=(original*.83+vec3(.177,.163,.147))*spill;roadFlux+=spill.r;}'+#10+
'          else col+=bounce*spill;'+#10+
'          vec3 lamp=mix(vec3(1.,.77,.46),vec3(1.,.985,.92),smoothstep(.55,1.,glow));'+#10+
'          col=mix(col,max(col,lamp),min(glow,1.)*fx_daylight.z);'+#10+
'        }'+#10+
'        // Compress incident light, not painted albedo. A white stripe and'+#10+
'        // adjacent asphalt keep their contrast under overlapping beams.'+#10+
'        if(roadReceiver){'+#10+
'          float hot=max(roadFlux-.53,0.);'+#10+
'          col+=roadAdd*(1.-hot*hot/(max(roadFlux,.01)*(.83+hot)));'+#10+
'        }'+#10+
'      }'+#10+
'      if(feet && !sky && dot(eye,eye)<324.) col*=1.-fx_ground_contact(eye,up);'+#10+
'      if(contacts && !sky && dot(eye,eye)<289.) col*=1.-fx_wheel_occlusion(eye);'+#10+
'      if(motors && !sky && dot(eye,eye)<10000.) col*=1.-vec3(1.,.945,.854)*fxCarShade(eye,fx_view_sun.xyz,col);'+#10+
'      // All depth writers, including raw GL foliage and the streaming ring,'+#10+
'      // use the same path length. The explicit custom fog replaces clear air.'+#10+
'      if(aerial && !sky){'+#10+
'        float dist=length(eye);'+#10+
'        // Density falls as a sight line rises out of the valley.'+#10+
'        // Horizontal silhouettes and custom fog retain their old range.'+#10+
'        float rise=clamp(dot(eye,up)-36.,0.,1800.);'+#10+
'        float path=dist/(1.+.00135*rise);'+#10+
'        // The near field stays clear. A shallow aerosol layer separates'+#10+
'        // the first tree line and distant districts without a fog wall.'+#10+
'        float k=max(0.,path-22.)*.00029;'+#10+
'        k+=.073*(1.-exp(-.0052*max(0.,path-14.)))*(1.-fx_daylight.y*.58);'+#10+
'        float air=1.-exp(-k*(1.04+.48*k));'+#10+
'        air=mix(air,1.,smoothstep(4600.,8000.,path));'+#10+
'        vec3 horizon=rzHorizon(dot(eye,fx_view_sun.xyz)/max(dist,.001),fx_daylight);'+#10+
'        vec3 scatter=horizon*mix(vec3(.83,.90,.99),vec3(1.),air);'+#10+
'        // Open water reflects the coast beneath the horizon. Keep its'+#10+
'        // blue shelf distinct from sky haze even under a grazing view.'+#10+
'        if(sea.a>0.){'+#10+
'          float mild=(1.-fx_daylight.y)*(1.-.85*fx_daylight.x);'+#10+
'          if(sea.a==1.)col=fx_shelf(col,mild);'+#10+
'          else col+=fx_shelf(sea.rgb/sea.a,mild)*sea.a-sea.rgb;'+#10+
'          scatter=mix(scatter,horizon*vec3(.505,.715,.803),.85*mild*sea.a);'+#10+
'        }'+#10+
'        col=mix(col,scatter,air);'+#10+
'      }'+#10+
'    }'+#10+
    '  float k0 = 0.227; float k1 = 0.194; float k2 = 0.121; float k3 = 0.054; float k4 = 0.016;' + LineEnding +
    '  vec3 glow = vec3(0.0);' + LineEnding +
    '  if (bloom_strength > 0.0) {  /* uniform branch = free; skips 9 taps when bloom is off */' + LineEnding +
    '    glow  = fx_bright(p) * k0;' + LineEnding +
    '    glow += (fx_bright(p + ivec2( 2, 0)) + fx_bright(p + ivec2(-2, 0))) * k1;' + LineEnding +
    '    glow += (fx_bright(p + ivec2( 4, 0)) + fx_bright(p + ivec2(-4, 0))) * k2;' + LineEnding +
    '    glow += (fx_bright(p + ivec2( 6, 0)) + fx_bright(p + ivec2(-6, 0))) * k3;' + LineEnding +
    '    glow += (fx_bright(p + ivec2( 8, 0)) + fx_bright(p + ivec2(-8, 0))) * k4;' + LineEnding +
    '  }' + LineEnding +
    '  gl_FragColor = vec4(col + glow * f * bloom_strength * 0.5, fx_keep_material>.5 ? surface.a : 1.0);' + LineEnding +
    '}';

  { ── Pass 3: vertical bloom + filmic tone map ──
    Same blur kernel with vertical offsets, then the ACES approximation
    (Narkowicz 2015) blended by tone_mix — merged into one pass to save a
    third full-screen draw. }
  BloomFragV: String =
    'uniform float bloom_threshold;' + LineEnding +
    'uniform float bloom_strength;' + LineEnding +
    'uniform float tone_exposure;' + LineEnding +
    'uniform float tone_mix;' + LineEnding +
    'float fx_lum(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }' + LineEnding +
    'vec3 fx_bright(ivec2 p)' + LineEnding +
    '{' + LineEnding +
    '  vec3 c = screen_get_color(p).rgb;' + LineEnding +
    '  return c * smoothstep(bloom_threshold, bloom_threshold + 0.3, fx_lum(c));' + LineEnding +
    '}' + LineEnding +
    'vec3 fx_aces(vec3 x)' + LineEnding +
    '{' + LineEnding +
    '  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);' + LineEnding +
    '}' + LineEnding +
    'void main (void)' + LineEnding +
    '{' + LineEnding +
    '  ivec2 p = screen_position();' + LineEnding +
    '  vec4 base = screen_get_color(p);' + LineEnding +
    '  float k0 = 0.227; float k1 = 0.194; float k2 = 0.121; float k3 = 0.054; float k4 = 0.016;' + LineEnding +
    '  vec3 glow = vec3(0.0);' + LineEnding +
    '  if (bloom_strength > 0.0) {' + LineEnding +
    '    glow  = fx_bright(p) * k0;' + LineEnding +
    '    glow += (fx_bright(p + ivec2(0,  2)) + fx_bright(p + ivec2(0, -2))) * k1;' + LineEnding +
    '    glow += (fx_bright(p + ivec2(0,  4)) + fx_bright(p + ivec2(0, -4))) * k2;' + LineEnding +
    '    glow += (fx_bright(p + ivec2(0,  6)) + fx_bright(p + ivec2(0, -6))) * k3;' + LineEnding +
    '    glow += (fx_bright(p + ivec2(0,  8)) + fx_bright(p + ivec2(0, -8))) * k4;' + LineEnding +
    '  }' + LineEnding +
    '  vec3 col = base.rgb + glow * bloom_strength * 0.5;' + LineEnding +
    '  if (tone_mix > 0.0) {' + LineEnding +
    '    vec3 mapped = fx_aces(col * tone_exposure);' + LineEnding +
    '    col = mix(col, mapped, tone_mix);' + LineEnding +
    '  }' + LineEnding +
    '  gl_FragColor = vec4(col, 1.0);' + LineEnding +
    '}';

  { ── Pass 4: Kuwahara ── painterly edge-preserving smoothing (oil-paint
    look). Classic 4-window variant, radius 2: for each of the four 3x3
    windows around the pixel compute mean color and luminance variance, keep
    the mean of the calmest window — flat areas get averaged, edges stay
    crisp. 36 taps: expensive, that is why it lives in its OWN pass that is
    fully disabled unless requested. }
  KuwaharaFrag: String =
    'vec4 fx_win(ivec2 p, ivec2 o)' + LineEnding +
    '{' + LineEnding +
    '  vec3 m = vec3(0.0); float m2 = 0.0;' + LineEnding +
    '  for (int i = 0; i < 3; i++)' + LineEnding +
    '    for (int j = 0; j < 3; j++) {' + LineEnding +
    '      vec3 c = screen_get_color(p + o + ivec2(i, j)).rgb;' + LineEnding +
    '      float l = dot(c, vec3(0.2126, 0.7152, 0.0722));' + LineEnding +
    '      m += c; m2 += l * l;' + LineEnding +
    '    }' + LineEnding +
    '  m /= 9.0; m2 /= 9.0;' + LineEnding +
    '  float lm = dot(m, vec3(0.2126, 0.7152, 0.0722));' + LineEnding +
    '  return vec4(m, m2 - lm * lm);   /* rgb = mean, w = variance */' + LineEnding +
    '}' + LineEnding +
    'void main (void)' + LineEnding +
    '{' + LineEnding +
    '  ivec2 p = screen_position();' + LineEnding +
    '  vec4 best = fx_win(p, ivec2(-2, -2));' + LineEnding +
    '  vec4 w;' + LineEnding +
    '  w = fx_win(p, ivec2( 0, -2)); if (w.w < best.w) best = w;' + LineEnding +
    '  w = fx_win(p, ivec2(-2,  0)); if (w.w < best.w) best = w;' + LineEnding +
    '  w = fx_win(p, ivec2( 0,  0)); if (w.w < best.w) best = w;' + LineEnding +
    '  gl_FragColor = vec4(best.rgb, 1.0);' + LineEnding +
    '}';

  { ── Pass 5: stylize ── posterization (color quantization, comic look) and
    procedural hatching: diagonal pencil strokes fade in in the shadows, the
    second, crossing direction in the deep shadows. Both gated by uniforms;
    the pass node itself is disabled when neither is on. }
  StylizeFrag: String =
    'uniform float poster_levels;   /* <= 1 disables */' + LineEnding +
    'uniform float hatch_strength;  /* <= 0 disables */' + LineEnding +
    'void main (void)' + LineEnding +
    '{' + LineEnding +
    '  ivec2 p = screen_position();' + LineEnding +
    '  vec3 col = screen_get_color(p).rgb;' + LineEnding +
    '  if (poster_levels > 1.0)' + LineEnding +
    '    col = floor(col * poster_levels + 0.5) / poster_levels;' + LineEnding +
    '  if (hatch_strength > 0.0) {' + LineEnding +
    '    float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));' + LineEnding +
    '    vec2 pc = vec2(p);' + LineEnding +
    '    /* stroke = dark half of a diagonal stripe pattern, period 7 px */' + LineEnding +
    '    float l1 = step(0.5, fract((pc.x + pc.y) / 7.0));' + LineEnding +
    '    float l2 = step(0.5, fract((pc.x - pc.y) / 7.0));' + LineEnding +
    '    float ink = 1.0;' + LineEnding +
    '    /* strokes fade in from lum 0.55 down to 0.35 (no hard border) */' + LineEnding +
    '    float w1 = (1.0 - smoothstep(0.35, 0.55, lum)) * hatch_strength;' + LineEnding +
    '    ink = min(ink, mix(1.0, l1, w1));' + LineEnding +
    '    float w2 = (1.0 - smoothstep(0.10, 0.30, lum)) * hatch_strength;' + LineEnding +
    '    ink = min(ink, mix(1.0, l2, w2));' + LineEnding +
    '    col *= ink;' + LineEnding +
    '  }' + LineEnding +
    '  gl_FragColor = vec4(col, 1.0);' + LineEnding +
    '}';

function TScreenFX.MakeEffect(const FragmentCode: String;
  const UniNames: array of String; const UniValues: array of Single;
  out UniFields: TSFFloatArray;
  const ANeedsDepth: Boolean;
  out ShaderNode: TComposedShaderNode): TScreenEffectNode;
var
  Part: TShaderPartNode;
  I: Integer;
  F: TSFFloat;
begin
  Part := TShaderPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := FragmentCode;

  ShaderNode := TComposedShaderNode.Create;
  ShaderNode.SetParts([Part]);

  { Custom SFFloat fields on the ComposedShader become GLSL uniforms with the
    same names; keeping the field refs lets us Send() new values at runtime. }
  SetLength(UniFields, Length(UniNames));
  for I := 0 to High(UniNames) do
  begin
    F := TSFFloat.Create(ShaderNode, true, UniNames[I], UniValues[I]);
    ShaderNode.AddCustomField(F);
    UniFields[I] := F;
  end;

  Result := TScreenEffectNode.Create;
  Result.SetShaders([ShaderNode]);
  Result.NeedsDepth := ANeedsDepth;   { enables screen_get_depth() in GLSL }
  Result.Enabled := FEnabled;
end;

constructor TScreenFX.Create(AViewport: TCastleViewport);
var I,ShadowRows:Integer;
  U: TSFFloatArray;
  Sh: TComposedShaderNode;
begin
  inherited Create;
  FProbeLampLimit:=MaxRideFixedLights;
  FViewport := AViewport;
  if Assigned(FViewport) then FPreviousScreenEmission := FViewport.ScreenEffectEmission;
  FEnabled := True;
  { individual defaults: ТОЛЬКО туман. Остальное — выключено.
    Причина: Enabled — ОБЩИЙ выключатель пассов, и включение тумана
    (единственный эффект, которым сейчас управляют извне — поле дальности
    в студии и общий с игрой файл, см. Osm3dStudioSettings.LoadFogSettings)
    тянуло за собой блум и тонмаппинг с их дефолтами. Кому нужен блум/тон —
    ставит свой switch явно (в игре это делают FX-кнопки панели).
    ApplyState сам погасит целые пассы, у которых все эффекты off:
    pass 2 (bloom V + tone) при таких дефолтах не стоит НИЧЕГО. }
  FFogEnabled := True;
  FBloomEnabled := False;
  FToneEnabled := False;
  FPosterEnabled := False;
  FKuwaharaEnabled := False;
  FHatchEnabled := False;

  { defaults tuned for an LDR frame — see property comments }
  FBloomThreshold := 0.45;
  FBloomStrength  := 0.55;
  FToneExposure   := 1.15;
  FToneMix        := 0.8;
  FPosterLevels   := 6;
  FHatchStrength  := 0.5;

  { fog defaults; near/far picked up from the camera below when explicit }
  FFogRange     := 900;
  FFogClearZone := 0;      { 0 = туман от самой камеры, как было }
  FFogColor     := Vector3(0.75, 0.80, 0.88);
  FFogDepthNear := 0.1;
  FFogDepthFar  := 5000;
  if Assigned(FViewport) and Assigned(FViewport.Camera) then
  begin
    if FViewport.Camera.ProjectionNear > 0 then
      FFogDepthNear := FViewport.Camera.ProjectionNear;
    if FViewport.Camera.ProjectionFar > 0 then
      FFogDepthFar := FViewport.Camera.ProjectionFar;
  end;

  ShadowRows:=LocalShadowRows;
  FBloomH := MakeEffect(LocalShadowDefines(ShadowRows)+BloomFragH,
    ['bloom_threshold', 'bloom_strength', 'fog_range', 'fog_clear',
     'fog_near', 'fog_far', 'fx_keep_material'],
    [FBloomThreshold, FBloomStrength, FFogRange, FFogClearZone,
     FFogDepthNear, FFogDepthFar, 0],
    U, true { needs depth for the fog }, Sh);
  FUniThresholdH := U[0];
  FUniStrengthH  := U[1];
  FUniFogRange   := U[2];
  FUniFogClear   := U[3];
  FUniFogNear    := U[4];
  FUniFogFar     := U[5];
  FKeepMaterial  := U[6];
  FSeaHaze:=TSFFloat.Create(Sh,True,'fx_cape_ocean',0);Sh.AddCustomField(FSeaHaze);
  { the one non-float uniform — the fog color }
  FUniFogColor := TSFVec3f.Create(Sh, true, 'fog_color', FFogColor);
  Sh.AddCustomField(FUniFogColor);
  FLocalShadows:=TLocalLightShadows.Create(Sh,ShadowRows);
  FStreet:=TStreetLighting.Create(Sh);
  FCarPose:=TMFVec4f.Create(Sh,True,'fx_car_pose',FCarData);Sh.AddCustomField(FCarPose);
  FWheelCenters:=TSFMatrix4f.Create(Sh,True,'fx_wheel_centers',TMatrix4.Zero);Sh.AddCustomField(FWheelCenters);
  FWheelAxes:=TSFMatrix4f.Create(Sh,True,'fx_wheel_axes',TMatrix4.Zero);Sh.AddCustomField(FWheelAxes);
  FViewSun:=TSFVec4f.Create(Sh,True,'fx_view_sun',Vector4(0,0,0,0));Sh.AddCustomField(FViewSun);
  FDaylight:=TSFVec4f.Create(Sh,True,'fx_daylight',Vector4(0,0,0,0));Sh.AddCustomField(FDaylight);
  FBeamOrigins:=TSFMatrix4f.Create(Sh,True,'fx_beam_origins',TMatrix4.Zero);Sh.AddCustomField(FBeamOrigins);
  FBeamDirections:=TSFMatrix4f.Create(Sh,True,'fx_beam_dirs',TMatrix4.Zero);Sh.AddCustomField(FBeamDirections);
  FBotCount:=TSFFloat.Create(Sh,True,'fx_bot_count',0);Sh.AddCustomField(FBotCount);
  for I:=0 to High(FBotOrigins) do begin
    FBotOrigins[I]:=TSFMatrix4f.Create(Sh,True,'fx_bot_origins'+IntToStr(I),TMatrix4.Zero);
    FBotDirections[I]:=TSFMatrix4f.Create(Sh,True,'fx_bot_dirs'+IntToStr(I),TMatrix4.Zero);
    Sh.AddCustomField(FBotOrigins[I]);Sh.AddCustomField(FBotDirections[I]);
  end;
  FInverseProjection:=TSFMatrix4f.Create(Sh,True,'fx_inverse_projection',TMatrix4.Identity);Sh.AddCustomField(FInverseProjection);
  FFixedIntensity:=TSFMatrix4f.Create(Sh,True,'fx_fixed_intensity',TMatrix4.Zero);Sh.AddCustomField(FFixedIntensity);
  FFixedCount:=TSFFloat.Create(Sh,True,'fx_fixed_count',0);Sh.AddCustomField(FFixedCount);
  for I:=0 to High(FFixedGroups) do begin
    FFixedGroups[I]:=TSFMatrix4f.Create(Sh,True,'fx_fixed'+IntToStr(I),TMatrix4.Zero);
    Sh.AddCustomField(FFixedGroups[I]);
    FFixedBases[I]:=TSFMatrix4f.Create(Sh,True,'fx_foot'+IntToStr(I),TMatrix4.Zero);
    Sh.AddCustomField(FFixedBases[I]);
  end;

  { Read the material code in alpha immediately after lighting. This pass
    ends with opaque colour, so optional downstream filters stay independent. }
  FAnimePass:=MakeEffect(AnimeFragment,[],[],U,true,Sh);
  FAnime:=TAnimeEffect.Create(Sh);

  FBloomV := MakeEffect(BloomFragV,
    ['bloom_threshold', 'bloom_strength', 'tone_exposure', 'tone_mix'],
    [FBloomThreshold, FBloomStrength, FToneExposure, FToneMix], U, false, Sh);
  FUniThresholdV := U[0];
  FUniStrengthV  := U[1];
  FUniExposure   := U[2];
  FUniToneMix    := U[3];

  FKuwahara := MakeEffect(KuwaharaFrag, [], [], U, false, Sh);

  FStylize := MakeEffect(StylizeFrag,
    ['poster_levels', 'hatch_strength'],
    [0, 0], U, false, Sh);
  FUniPosterLevels  := U[0];
  FUniHatchStrength := U[1];

  { Keep the additional work entirely out of the normal lighting shader.
    Always prepare this node before sealing the ride shader library. }
  FTripPass := MakeEffect(TripFragment, [], [], U, true, Sh);
  FTrip := TTripEffect.Create(Sh);

  FSoftening := MakeEffect(SofteningFrag,
    ['soft_strength','soft_radius','depth_near','depth_far','depth_ortho'],
    [0,1,FFogDepthNear,FFogDepthFar,0], U, true, Sh);
  FUniSoftStrength:=U[0]; FUniSoftRadius:=U[1];
  FUniDepthNear:=U[2]; FUniDepthFar:=U[3]; FUniDepthOrtho:=U[4];

  { Chain order: fog+blur, blur+tonemap, then the stylization on the final
    colors — paint first (Kuwahara), quantize and hatch the painted image. }
  if Assigned(FViewport) then
  begin
    FViewport.AddScreenEffect(FBloomH);
    FViewport.AddScreenEffect(FAnimePass);
    FViewport.AddScreenEffect(FBloomV);
    FViewport.AddScreenEffect(FKuwahara);
    FViewport.AddScreenEffect(FStylize);
    FViewport.AddScreenEffect(FTripPass);
    FViewport.AddScreenEffect(FSoftening);
    FPreviousProjection:=FViewport.OnProjection;
    FViewport.OnProjection:=@ProjectionChanged;
  end;

  ApplyState;
end;

destructor TScreenFX.Destroy;
begin
  CloseTripGarden(FTripCamera);
  FreeAndNil(FTrip);
  FreeAndNil(FAnime);
  FreeAndNil(FStreet);
  FreeAndNil(FLocalShadows);
  { RemoveScreenEffect drops the viewport's reference; the nodes are
    refcounted X3D nodes and get freed with that last reference — do NOT
    free them manually here. }
  if Assigned(FViewport) then
  begin
    if TMethod(FViewport.OnProjection).Data=Pointer(Self) then
      FViewport.OnProjection:=FPreviousProjection;
    FViewport.ScreenEffectEmission := FPreviousScreenEmission;
    FViewport.RemoveScreenEffect(FBloomH);
    FViewport.RemoveScreenEffect(FAnimePass);
    FViewport.RemoveScreenEffect(FBloomV);
    FViewport.RemoveScreenEffect(FKuwahara);
    FViewport.RemoveScreenEffect(FStylize);
    FViewport.RemoveScreenEffect(FTripPass);
    FViewport.RemoveScreenEffect(FSoftening);
  end;
  FBloomH := nil; FAnimePass:=nil; FBloomV := nil; FKuwahara := nil; FStylize := nil; FTripPass := nil; FSoftening:=nil;
  inherited Destroy;
end;

procedure TScreenFX.ApplyState;

  function Pick(const Cond: Boolean; const OnV, OffV: Single): Single;
  begin
    if Cond then Result := OnV else Result := OffV;
  end;

begin
  { effective uniforms: a disabled effect sends its "off" sentinel, so
    effects sharing a pass switch independently }
  if Assigned(FUniFogRange) then
    FUniFogRange.Send(Pick(FEnabled and FFogEnabled, FFogRange, 0));
  if Assigned(FUniStrengthH) then
    FUniStrengthH.Send(Pick(FEnabled and FBloomEnabled, FBloomStrength, 0));
  if Assigned(FUniStrengthV) then
    FUniStrengthV.Send(Pick(FEnabled and FBloomEnabled, FBloomStrength, 0));
  if Assigned(FUniToneMix) then
    FUniToneMix.Send(Pick(FToneEnabled, FToneMix, 0));
  if Assigned(FUniPosterLevels) then
    FUniPosterLevels.Send(Pick(FPosterEnabled, FPosterLevels, 0));
  if Assigned(FUniHatchStrength) then
    FUniHatchStrength.Send(Pick(FHatchEnabled, FHatchStrength, 0));

  if Assigned(FViewSun) and (FViewSun.Value.W<>Ord(FEnabled and FOutdoor)) then
    FViewSun.Send(Vector4(FViewSun.Value.X,FViewSun.Value.Y,FViewSun.Value.Z,Ord(FEnabled and FOutdoor)));
  if Assigned(FAnimePass) then FAnimePass.Enabled:=FEnabled and (FVisualStyle=rvsAnime);
  if Assigned(FKeepMaterial) and (FKeepMaterial.Value<>Ord(AnimeRunning)) then
    FKeepMaterial.Send(Ord(AnimeRunning));
  { The outdoor contact filter also reads opaque material tags in
    natural daylight. Keep the same colour target across style changes. }
  if Assigned(FViewport) then
    FViewport.ScreenEffectEmission := FPreviousScreenEmission or FNeedDaylight or FMeasureReceivers or AnimeRunning or
      (FEnabled and FOutdoor);
  if Assigned(FSeaHaze) and (FSeaHaze.Value<>Ord(FCapeOcean)) then
    FSeaHaze.Send(Ord(FCapeOcean));
  { a pass with every effect off is disabled entirely — costs nothing }
  if Assigned(FBloomH) then
    FBloomH.Enabled := FNeedDaylight or FMeasureReceivers or (FEnabled and (FOutdoor or FFogEnabled or FBloomEnabled));
  if Assigned(FBloomV) then
    FBloomV.Enabled := FEnabled and (FBloomEnabled or FToneEnabled);
  if Assigned(FKuwahara) then
    FKuwahara.Enabled := FEnabled and FKuwaharaEnabled;
  if Assigned(FStylize) then
    FStylize.Enabled := FEnabled and (FPosterEnabled or FHatchEnabled);
  if Assigned(FTripPass) then
    FTripPass.Enabled := FEnabled and not AnimeRunning and (TripEnabled or (FTrip.Motion.Strength > 0));
  if (FTripCamera<>0) and not TripRunning then
  begin
    CloseTripGarden(FTripCamera);
    FTripCamera:=0;
  end;
  if Assigned(FSoftening) then
  begin
    { Keep the hand-painted outlines crisp around the periphery, while
      retaining both optional depth-of-field settings. }
    if FSofteningLevel=2 then
    begin
      FUniSoftStrength.Send(Pick(AnimeRunning,0.44,0.98));
      FUniSoftRadius.Send(Pick(AnimeRunning,1.75,3.0));
    end else if AnimeRunning or TripRunning then begin
      FUniSoftStrength.Send(Pick(AnimeRunning,0.25,0.90));
      FUniSoftRadius.Send(Pick(AnimeRunning,1.0,2.0));
    end else begin
      { Mild optical softness should retain fine detail as a building
        crosses the edge of the frame. Reserve the wide kernel for High. }
      FUniSoftStrength.Send(0.52);
      FUniSoftRadius.Send(1.05);
    end;
    FSoftening.Enabled:=FEnabled and (FSofteningLevel>0);
  end;
end;

procedure TScreenFX.ProjectionChanged(var Projection: TProjection);
var Ortho: Single;
begin
  if Assigned(FPreviousProjection) then FPreviousProjection(Projection);
  { Auto near/far may differ from Camera.ProjectionNear/Far (zero means auto).
    Use the exact projection being rendered, including an infinite far plane. }
  if FUniDepthNear.Value<>Projection.ProjectionNear then
    FUniDepthNear.Send(Projection.ProjectionNear);
  if FUniDepthFar.Value<>Projection.ProjectionFar then
    FUniDepthFar.Send(Projection.ProjectionFar);
  Ortho:=Ord(Projection.ProjectionType=ptOrthographic);
  if FUniDepthOrtho.Value<>Ortho then FUniDepthOrtho.Send(Ortho);
  if FFogDepthNear<>Projection.ProjectionNear then SetFogDepthNear(Projection.ProjectionNear);
  if FFogDepthFar<>Projection.ProjectionFar then SetFogDepthFar(Projection.ProjectionFar);
end;

procedure TScreenFX.SetSofteningLevel(const Value: Integer);
begin
  if FSofteningLevel=EnsureRange(Value,0,2) then Exit;
  FSofteningLevel:=EnsureRange(Value,0,2);
  ApplyState;
end;

procedure TScreenFX.SetWorldSun(const Toward:TVector3; Outdoor,IslandSky,CapeOcean:Boolean);
begin
  FIslandSky:=IslandSky;
  FTowardSun:=Toward;
  if (Outdoor=FOutdoor) and (CapeOcean=FCapeOcean) then Exit;
  FOutdoor:=Outdoor;FCapeOcean:=CapeOcean;
  ApplyState;
end;

procedure TScreenFX.UpdateDaylight(const Beams:TRideBeams;const Bots:TBotHeadlights;BotCount:Integer;
  WorldShadows,MeasureReceivers:Boolean);
var Palette:TVector4;Active:Boolean;I:Integer;Origins,Directions,InverseP,M:TMatrix4;
    P,D,Up:TVector3;PackedLights,PackedBases,Intensity:TMatrix4;
    V:TVector4;J,Count:Integer;NowTick:QWord;Bases:TFixedLampSelection;
    VehicleData:TVehicleShadowData;Query:TBeamQuery;
begin
  Palette:=DaylightPalette;
  if (FDaylight.Value-Palette).LengthSqr>0.0000000001 then FDaylight.Send(Palette);
  Active:=Palette.X+Palette.Y>0.0001;
  if (Active<>FNeedDaylight) or (MeasureReceivers<>FMeasureReceivers) then begin
    FNeedDaylight:=Active;FMeasureReceivers:=MeasureReceivers;ApplyState;
  end;
  if FViewport.Camera=nil then Exit;
  if Active or (FOutdoor and FEnabled) or TripRunning or AnimeRunning then begin
    M:=FViewport.Camera.Matrix;
    if not FViewport.Camera.ProjectionMatrix.TryInverse(InverseP) then Exit;
    if not TMatrix4.PerfectlyEquals(FInverseProjection.Value,InverseP) then
      FInverseProjection.Send(InverseP);
    if AnimeRunning then
      FAnime.Publish(M,InverseP,FViewport.Camera.WorldTranslation,FTowardSun,Palette,
        Vector3(Ord(FIslandSky),WorldSnowCover,WorldSeasonPhase));
    if TripRunning then
    begin
      FTrip.Publish(M,InverseP,FViewport.Camera.WorldTranslation,Palette.Y);
      FTripCamera:=PtrUInt(FViewport.Camera);
      TripGardenFrame.Camera:=FTripCamera;
      TripGardenFrame.Strength:=FTrip.Motion.Strength;
      TripGardenFrame.Motion:=FTrip.Motion.GardenMotion(Palette.Y);
      TripGardenFrame.Rider:=Vector4(FTrip.Motion.Contact.X,FTrip.Motion.Contact.Y,
        FTrip.Motion.Contact.Z,Ord(FTrip.Motion.TrailLength>0));
    end;
    if FOutdoor and FEnabled then begin
      D:=M.MultDirection(FTowardSun);
      V:=Vector4(D.X,D.Y,D.Z,1);
      if not TVector4.PerfectlyEquals(FViewSun.Value,V) then FViewSun.Send(V);
      if (FVehicleShadows.Count>0)or(FCarData[0].W>0)then begin
        FVehicleShadows.Pack(M,VehicleData);
        if not CompareMem(@VehicleData,@FCarData,SizeOf(VehicleData))then begin
          FCarData:=VehicleData;
          FCarPose.Send(FCarData);
        end;
      end;
      FWheelContacts.Pack(M,Origins,Directions);
      if not TMatrix4.PerfectlyEquals(FWheelCenters.Value,Origins) then FWheelCenters.Send(Origins);
      if not TMatrix4.PerfectlyEquals(FWheelAxes.Value,Directions) then FWheelAxes.Send(Directions);
    end;
  end;
  if not Active or ((Palette.Z<=0.001)and(VehicleHeadlightPower<=0.001)) then begin
    if not TMatrix4.PerfectlyEquals(FBeamOrigins.Value,TMatrix4.Zero)then FBeamOrigins.Send(TMatrix4.Zero);
    { The air pass needs world up even in daylight with all lamps off. }
    if FOutdoor and FEnabled then begin
      Directions:=TMatrix4.Zero;
      Up:=M.MultDirection(Vector3(0,1,0));
      Directions.Data[0,3]:=Up.X;Directions.Data[1,3]:=Up.Y;Directions.Data[2,3]:=Up.Z;
      if not TMatrix4.PerfectlyEquals(FBeamDirections.Value,Directions) then FBeamDirections.Send(Directions);
    end;
    if FBotCount.Value<>0 then FBotCount.Send(0);
    if FFixedCount.Value<>0 then FFixedCount.Send(0);
    Exit;
  end;
  Origins:=TMatrix4.Zero;Directions:=TMatrix4.Zero;
  for I:=0 to High(Beams) do if Beams[I].Power>0 then begin
    P:=M.MultPoint(Beams[I].Origin);D:=M.MultDirection(Beams[I].Direction).Normalize;
    Origins.Columns[I]:=Vector4(P.X,P.Y,P.Z,Beams[I].Power);
    Directions.Columns[I]:=Vector4(D.X,D.Y,D.Z,0);
  end;
  Up:=M.MultDirection(Vector3(0,1,0));
  Directions.Data[0,3]:=Up.X;Directions.Data[1,3]:=Up.Y;Directions.Data[2,3]:=Up.Z;
  if not TMatrix4.PerfectlyEquals(FBeamOrigins.Value,Origins) then FBeamOrigins.Send(Origins);
  if not TMatrix4.PerfectlyEquals(FBeamDirections.Value,Directions) then FBeamDirections.Send(Directions);
  if FBotCount.Value<>BotCount then FBotCount.Send(BotCount);
  for I:=0 to High(FBotOrigins) do begin
    if I*4>=BotCount then Break;
    Origins:=TMatrix4.Zero;Directions:=TMatrix4.Zero;
    for J:=0 to 3 do begin
      Count:=I*4+J;if Count>=BotCount then Break;
      P:=M.MultPoint(Bots[Count].Origin);D:=M.MultDirection(Bots[Count].Direction).Normalize;
      Origins.Columns[J]:=Vector4(P.X,P.Y,P.Z,Bots[Count].Power);
      Directions.Columns[J]:=Vector4(D.X,D.Y,D.Z,0);
    end;
    if not TMatrix4.PerfectlyEquals(FBotOrigins[I].Value,Origins)then FBotOrigins[I].Send(Origins);
    if not TMatrix4.PerfectlyEquals(FBotDirections[I].Value,Directions)then FBotDirections[I].Send(Directions);
  end;
  if Palette.Z<=0.001 then begin
    if FFixedCount.Value<>0 then FFixedCount.Send(0);
    Exit;
  end;
  NowTick:=GetTickCount64;
  Query:=Default(TBeamQuery);
  if WorldShadows then begin
    Query.Beams:=Beams;
    Query.BotCount:=EnsureRange(BotCount,0,Length(Bots));
    for I:=0 to Query.BotCount-1 do Query.Bots[I]:=Bots[I];
  end;
  if FStreet.Update(FViewport.Items,FViewport.Camera.WorldTranslation,
      FViewport.Camera.WorldDirection,M,NowTick,FProbeLampLimit=MaxRideFixedLights,
      Query,FFixedPoints,Bases) then
    for I:=0 to High(FFixedPoints) do FFixedFaults[I]:=FixedLampFault(FFixedPoints[I]);
  Count:=0;Intensity:=TMatrix4.Zero;
  for I:=0 to High(FFixedGroups) do begin
    PackedLights:=TMatrix4.Zero;PackedBases:=TMatrix4.Zero;
    for J:=0 to 3 do begin
      if I*4+J>=FProbeLampLimit then Break;
      V:=FFixedPoints[I*4+J];if V.W=0 then Break;
      Intensity.Data[I,J]:=FixedLampBrightness(FFixedFaults[I*4+J],NowTick);
      P:=M.MultPoint(Vector3(V.X,V.Y,V.Z));PackedLights.Columns[J]:=Vector4(P.X,P.Y,P.Z,V.W);Inc(Count);
      V:=Bases[I*4+J];
      if V.W<>0 then begin
        P:=M.MultPoint(Vector3(V.X,V.Y,V.Z));PackedBases.Columns[J]:=Vector4(P.X,P.Y,P.Z,V.W);
      end;
    end;
    if not TMatrix4.PerfectlyEquals(FFixedGroups[I].Value,PackedLights) then FFixedGroups[I].Send(PackedLights);
    if not TMatrix4.PerfectlyEquals(FFixedBases[I].Value,PackedBases) then FFixedBases[I].Send(PackedBases);
  end;
  if not TMatrix4.PerfectlyEquals(FFixedIntensity.Value,Intensity) then FFixedIntensity.Send(Intensity);
  if FFixedCount.Value<>Count then FFixedCount.Send(Count);
end;

procedure TScreenFX.BeginLocalShadows(AEnabled,World:Boolean;const Beams:TRideBeams;
  const Bots:TBotHeadlights;BotCount:Integer);
begin
  if AEnabled and (FViewport.Camera<>nil) and FNeedDaylight then
    FLocalShadows.BeginFrame(True,World,FViewport.Camera.Matrix,FViewport.Camera.ProjectionMatrix,
      FFixedPoints,Round(FFixedCount.Value),Beams,Bots,BotCount,FStreet.Occluders)
  else
    FLocalShadows.BeginFrame(False,False,TMatrix4.Identity,TMatrix4.Identity,
      FFixedPoints,0,Beams,Bots,0);
  if FOutdoor and (FViewport.Camera<>nil) then
    FLocalShadows.Ground.Start(PtrUInt(FViewport.Camera),FViewport.Camera.WorldTranslation,
      FViewport.Camera.Matrix,AEnabled and FEnabled);
end;

function TScreenFX.RideLightingDiagnostics:TJSONObject;
var I,J:Integer;Kind:string;Rows:TJSONArray;V,W:TVector4;P,D:TVector3;InverseView:TMatrix4;
begin
  Result:=TJSONObject.Create(['hour',DaylightHour,'lamp_power',DaylightPalette.Z]);
  Result.Add('aerial',FOutdoor and FEnabled and not FFogEnabled);
  Result.Add('wheel_contacts',FWheelContacts.Count);
  Result.Add('person_contacts',FLocalShadows.GroundCount);
  Result.Add('vehicle_shadows',FVehicleShadows.Count);
  Result.Add('vehicle_lamp_power',VehicleHeadlightPower);
  Result.Add('local_shadows',FLocalShadows.Enabled);
  Result.Add('local_shadow_depth',FLocalShadows.World);
  Result.Add('local_shadow_poses',FLocalShadows.RiderCount);
  Result.Add('local_shadow_people',FLocalShadows.PersonCount);
  Result.Add('local_shadow_walls',FLocalShadows.WallCount);
  Result.Add('sun_shadow_weight',SunShadowWeight);
  if DaylightPalette.Z>0.001 then Result.Add('fixed_draw_count',Round(FFixedCount.Value))else Result.Add('fixed_draw_count',0);
  Result.Add('street_lamps',FStreet.Count);
  Result.Add('street_grid',Int64(FStreet.Serial));
  Result.Add('street_pending',FStreet.Pending);
  Rows:=TJSONArray.Create;Result.Add('fixed_lamps',Rows);
  if DaylightPalette.Z>0 then for I:=0 to High(FFixedPoints) do begin
    V:=FFixedPoints[I];if V.W=0 then Break;
    Rows.Add(TJSONObject.Create(['x',V.X,'y',V.Y,'z',V.Z,'range',Abs(V.W),'porch',V.W<0,
      'faulty',FFixedFaults[I]<>0,'intensity',FFixedIntensity.Value.Data[I div 4,I mod 4]]));
  end;
  Rows:=TJSONArray.Create;Result.Add('beams',Rows);
  if (VehicleHeadlightPower<=0.001)and(DaylightPalette.Z<=0.001) or (FViewport.Camera=nil) then Exit;
  if not FViewport.Camera.Matrix.TryInverse(InverseView) then Exit;
  for I:=0 to High(TRideBeams)+Round(FBotCount.Value) do begin
    if I<Length(TRideBeams)then begin
      V:=FBeamOrigins.Value.Columns[I];W:=FBeamDirections.Value.Columns[I];
      if I=0 then Kind:='player' else Kind:='vehicle';
    end else begin
      J:=I-Length(TRideBeams);Kind:='bot';
      V:=FBotOrigins[J div 4].Value.Columns[J mod 4];W:=FBotDirections[J div 4].Value.Columns[J mod 4];
    end;
    if V.W<=0 then Continue;
    P:=InverseView.MultPoint(Vector3(V.X,V.Y,V.Z));
    D:=InverseView.MultDirection(Vector3(W.X,W.Y,W.Z));
    Rows.Add(TJSONObject.Create(['slot',I,'kind',Kind,'power',V.W,'x',P.X,'y',P.Y,'z',P.Z,
      'dx',D.X,'dy',D.Y,'dz',D.Z]));
  end;
end;

function TScreenFX.ActivePassCount: Integer;
begin
  Result:=Ord(FBloomH.Enabled)+Ord(FBloomV.Enabled)+Ord(FKuwahara.Enabled)+
    Ord(FStylize.Enabled)+Ord(FTripPass.Enabled)+Ord(FAnimePass.Enabled)+Ord(FSoftening.Enabled);
end;

procedure TScreenFX.SetVisualStyle(const Value: TRideVisualStyle);
begin
  if FVisualStyle=Value then Exit;
  { Finish the old trail immediately when going into a different style.
    Fantasy -> Natural still uses the normal timed fade. }
  if Value=rvsAnime then FTrip.Motion:=Default(TTripMotion);
  FVisualStyle:=Value;
  ApplyState;
end;

function TScreenFX.AnimeRunning: Boolean;
begin Result:=Assigned(FAnimePass) and FAnimePass.Enabled end;

function TScreenFX.GetTripEnabled: Boolean;
begin Result:=FVisualStyle=rvsFantasy end;

procedure TScreenFX.SetTripEnabled(const V: Boolean);
begin
  if V then VisualStyle:=rvsFantasy
  else if TripEnabled then VisualStyle:=rvsNatural;
end;

function TScreenFX.TripRunning: Boolean;
begin
  Result := FTripPass.Enabled;
end;

procedure TScreenFX.AdvanceTrip(const Input: TTripInput; RideDt, UiDt: Single);
begin
  if not TripRunning then Exit;
  FTrip.Motion.Advance(Input, RideDt, UiDt, TripEnabled);
  if not TripEnabled and (FTrip.Motion.Strength = 0) then ApplyState;
end;

procedure TScreenFX.SetEnabled(const V: Boolean);
begin
  if FEnabled = V then Exit;
  FEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetFogEnabled(const V: Boolean);
begin
  if FFogEnabled = V then Exit;
  FFogEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetBloomEnabled(const V: Boolean);
begin
  if FBloomEnabled = V then Exit;
  FBloomEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetToneEnabled(const V: Boolean);
begin
  if FToneEnabled = V then Exit;
  FToneEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetPosterizeEnabled(const V: Boolean);
begin
  if FPosterEnabled = V then Exit;
  FPosterEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetKuwaharaEnabled(const V: Boolean);
begin
  if FKuwaharaEnabled = V then Exit;
  FKuwaharaEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetHatchEnabled(const V: Boolean);
begin
  if FHatchEnabled = V then Exit;
  FHatchEnabled := V;
  ApplyState;
end;

procedure TScreenFX.SetBloomThreshold(const V: Single);
begin
  FBloomThreshold := V;
  if Assigned(FUniThresholdH) then FUniThresholdH.Send(V);
  if Assigned(FUniThresholdV) then FUniThresholdV.Send(V);
end;

procedure TScreenFX.SetBloomStrength(const V: Single);
begin
  FBloomStrength := V;
  ApplyState;   { effective value depends on BloomEnabled }
end;

procedure TScreenFX.SetToneExposure(const V: Single);
begin
  FToneExposure := V;
  if Assigned(FUniExposure) then FUniExposure.Send(V);
end;

procedure TScreenFX.SetToneMix(const V: Single);
begin
  FToneMix := V;
  ApplyState;   { effective value depends on ToneEnabled }
end;

procedure TScreenFX.SetFogColor(const V: TVector3);
begin
  FFogColor := V;
  if Assigned(FUniFogColor) then FUniFogColor.Send(V);
end;

procedure TScreenFX.SetFogRange(const V: Single);
begin
  FFogRange := V;
  ApplyState;   { effective value depends on FogEnabled }
end;

procedure TScreenFX.SetFogClearZone(const V: Single);
begin
  FFogClearZone := V;
  if FFogClearZone < 0 then FFogClearZone := 0;
  { Не через ApplyState: чистая зона не участвует в гейтах вкл/выкл
    (её «off»-значение = 0 совпадает с рабочим), шлём напрямую — как
    fog_color / fog_near / fog_far. }
  if Assigned(FUniFogClear) then FUniFogClear.Send(FFogClearZone);
end;

procedure TScreenFX.SetFogDepthNear(const V: Single);
begin
  FFogDepthNear := V;
  if Assigned(FUniFogNear) then FUniFogNear.Send(V);
end;

procedure TScreenFX.SetFogDepthFar(const V: Single);
begin
  FFogDepthFar := V;
  if Assigned(FUniFogFar) then FUniFogFar.Send(V);
end;

procedure TScreenFX.SetPosterizeLevels(const V: Single);
begin
  FPosterLevels := V;
  ApplyState;
end;

procedure TScreenFX.SetHatchStrength(const V: Single);
begin
  FHatchStrength := V;
  ApplyState;
end;

end.

unit Osm3dImpostorCache;
{$ifdef ANDROID}{$define OpenGLES}{$endif}

{$mode objfpc}{$H+}

{ Optional, viewport-local RGB-D cache. Only WorldRoot is captured. Other
  transforms (riders, bots, UI) always use the ordinary CGE render path.
  Cached depth slabs are reprojected every frame, not pasted onto the screen.
  No world geometry, collision indices, or streaming state is modified. }
interface

uses Osm3dSceneViewport, CastleShaderPreparation, Classes, SysUtils, Math, fpjson, Generics.Collections, CastleVectors, CastleBoxes, CastleViewport, CastleFrustum,
  CastleTransform, CastleRectangles, {$ifdef OpenGLES}CastleGLES, RenderGLES{$else}CastleGL{$endif}, CastleInternalShapesRenderer, CastleSceneInternalShape,
  CastleTimeUtils, CastleRenderOptions, Osm3dGpuTimer, GameFrameStatistics, Osm3dRtxShadow, CastleShapes, Osm3dReflectionCandidates, Osm3dReflectionVisibility, Osm3dFrameDepthReuse;

type
  TImpostorLayer = record
    Fbo, Color, Depth: GLuint;
    Shadow,ShadowFbo:GLuint;
    Width, Height: Integer;
    Valid: Boolean;
    ShadowValid:Boolean;
    Captured: TTimerResult;
    Projection, InverseProjection, View, InverseView: TMatrix4;
    SourceProjection:TMatrix4;
    Position, Direction, Up: TVector3;
    Captures: QWord;
    TranslationInvalidations, RotationInvalidations, PeriodCaptures: QWord;
    VerticalInvalidations: QWord;
  end;

  TOsmImpostorViewport = class(TOsmSceneViewport)
  private
    FEnabled, FFailed, FContextHooked: Boolean;
    FWorld: TCastleTransform;
    FParkedScenes: TCastleTransformList;
    FHiddenParking,FNativeParking:specialize TDictionary<Int64,Byte>;
    FParkingClassified,FParkingChanged:Boolean;
    FParkingEye,FParkingDirection:TVector3;
    FParkedPasses, FParkedRejectedShapes: QWord;
    FUseActorDepth:Boolean;
    FActorDepthSeconds,FActorColorSeconds:Double;
    FDepthGridProgram,FDepthGridFbo,FDepthGridTexture:GLuint;
    FGridWidth,FGridHeight:Integer;
    FDepthGrid:array of Single;
    FGridViewProjection,FGridScene,FGridClip:TMatrix4;
    FParkedMainView,FParkedSceneTransform,FParkedLocalView:TMatrix4;
    FParkedNearLimit:Single;
    FParkedLocalViewValid:Boolean;
    FGridSceneValid, FGridReady:Boolean;
    FPendingGrid:TRenderParams;
    FTrafficFrustum:TFrustum;
    FTrafficTransform:TMatrix4;
    FTrafficRejected:QWord;
    FGridRejectedGroups:QWord;
    FExtraReflectionRoot:TCastleTransform;
    FReflectionActors,FReflectionPending:TCastleTransformList;
    FCollectReflectionActors:TNotifyEvent;
    FActorCollections,FActorRangeCull,FActorRangePass:QWord;
    FReflectionCandidates:TOsmReflectionCandidates;
    FReceiverVisibility:TOsmReflectionVisibility;
    FLayers: array[0..4] of TImpostorLayer;
    FHistory:array[0..1]of TImpostorLayer;
    FHistoryCurrent,FHistoryRead:Integer;
    FHistoryUsable:Boolean;
    FHistoryStep:Single;
    FPresentProgram,FReuseTexture:GLuint;
    FHistoryReuse:array[0..1]of Boolean;
    FPresentReuse,FPresentReuseValid,FEdgeClip,FEdgeMinDepth:GLint;
    FReuseRevision:QWord;
    FHistoryFrames:QWord;
    FCollector, FFiltered: TShapesCollector;
    FRenderer: TShapesRenderer;
    FCaptureCamera: TRenderingCamera;
    FProgram, FVAO: GLuint;
    FUniforms: array[0..16] of GLint;
    FStaticEyeFast,FRotationEyeFast,FSlabReject:Boolean;
    FStaticEyeLayers,FRotationEyeLayers:QWord;
    FShadowProgram:GLuint;
    FShadowOverscan,FShadowToScreen:GLint;
    FRtxCache:Boolean;
    FShadowRevision:QWord;
    FShadowCapture:Integer;
    FShadowBakes:QWord;
    FWidth, FHeight: Integer;
    FNearSamples:Integer;
    FNearFbo,FNearColor,FNearDepth:GLuint;
    FBaseProjection: TMatrix4;
    FFrames, FFallbacks: QWord;
    FFrameCacheUsed: Boolean;
    FFreshDepth:TOsmFrameDepthReuse;
    FFreshDepthReady,FUseFreshDepth,FUseReflectionPreflight:Boolean;
    FForceDepthRedraw:Boolean;
    FDepthReuseFrames: QWord;
    FLightingMode: Integer;
    FNear, FMiddle, FFar: Single;
    FDetail: Single;
    FDetailLayer: Boolean;
    FPeriods: array[1..4] of Single;
    FResolution: Single;
    FOverscanX, FOverscanY: Single;
    FLastError: string;
    FMeasuring, FHaveLast: Boolean;
    FMeasureStart, FMeasureLast: TTimerResult;
    FFrameSamples, FSubmitSamples, FGPUSamples: TFrameSamples;
    FGPUTimer: TAsyncGpuTimer;
    FStageTimers:array[0..15]of TAsyncGpuTimer;
    FStageSamples:array[0..15]of TFrameSamples;
    FResetOcclusionFrames:Integer;
    FWorldRevision: QWord;
    FProbeActive: Boolean;
    FProbeStart: TTimerResult;
    FProbeDuration, FProbeYaw: Single;
    FProbePosition, FProbeVelocity, FProbeDirection, FProbeUp: TVector3;
    FStabilityRemaining:Integer;
    FStabilityRect:TRectangle;
    FStabilitySamples:TJSONArray;
    FStabilityPrevious:array of Byte;
    FStabilityFrames:TMemoryStream;
    FStabilityPath:string;
    FStabilityDepth:Boolean;
    function FirstCachedLayer:Integer;
    function LiveDistance:Single;
    procedure SampleStability;
    procedure SetEnabled(Value: Boolean);
    procedure SetWorld(Value: TCastleTransform);
    procedure SetExtraReflectionRoot(Value:TCastleTransform);
    procedure ContextClose(Sender: TObject);
    procedure ReleaseTargets;
    procedure EnsureResources(W,H:Integer);
    procedure CaptureLayer(Index:Integer; const Params:TRenderParams;
      const BaseProjection:TMatrix4);
    procedure Composite(const Current:TRenderingCamera; const AProjection:TMatrix4;WriteReuse:Boolean);
    procedure PresentHistory(ReusePass:Boolean=False);
    procedure ConfigureReuseTarget(Enabled:Boolean);
    procedure BakeShadow(const Params:TRenderParams);
    procedure LayerRange(Index:Integer;const P:TMatrix4;out N,F:Single);
    procedure DrawCachedWorld(const Params:TRenderParams;UpdateLayers:Boolean=True;HistoryOnly:Boolean=False);
    procedure DrawWorld(const Params:TRenderParams);
    function ParkedShape(const Shape:TShape):Boolean;
    function BeyondMultisampledLayer(const Group:TStaticOcclusionGroup;const SceneTransform:TMatrix4):Boolean;
    function SlabShape(const Shape:TShape):Boolean;
    function LiveParkedGroup(const Group:TStaticOcclusionGroup):Boolean;
    procedure SampleViewportPass(const Index: Integer; const Starting: Boolean);
    procedure ResetParking;
    function SlabGroup(const Group:TStaticOcclusionGroup;const SceneTransform:TMatrix4):Boolean;
    function ParkedGroup(const Group:TStaticOcclusionGroup;const SceneTransform:TMatrix4):Boolean;
    function GridVisible(const Box:TBox3D;const SceneTransform:TMatrix4;Classify:Boolean;out AnyCovered:Boolean):Boolean;
    function TrafficShapeVisible(Shape:TShape):Boolean;
    procedure DrawLiveWorld(const Params:TRenderParams);
    procedure ReadWorldDepthGrid(const Params:TRenderParams);
    procedure PrepareFrameDepth;
    procedure DrawParked(const Params:TRenderParams);
    procedure DrawTransforms(const Params:TRenderParams;One:TCastleTransform;
      Many:TCastleTransformList=nil);
    function ReflectionShape(const Shape:TShape):Boolean;
    function HasReflectionCandidates(const Params:TRenderParams):Boolean;
    procedure DrawReflectors(const Params:TRenderParams);
  protected
    function BeginScreenFrame(const Params:TRenderParams;out Started:TTimerResult):Boolean;override;
    function PrepareLighting(const Params:TRenderParams;UseCache:Boolean):Boolean;override;
    procedure DrawWorldColour(const Params:TRenderParams;UseCache:Boolean);override;
    procedure DrawScreenDepth(const Params:TRenderParams);override;
    procedure SaveWorldShadows(const Params:TRenderParams);override;
    procedure DrawScreenForeground(const Params:TRenderParams);override;
    procedure EndScreenFrame(const Started:TTimerResult);override;
    procedure Notification(AComponent:TComponent;Operation:TOperation); override;
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
    procedure Invalidate;
    { Current camera after Update/resize, without changing OpenGL state. }
    function TryCurrentFrustum(out Value:TFrustum):Boolean;
    procedure PreparePrograms;
    procedure WorldRevision(Value:QWord);
    procedure Configure(NearM,MiddleM,FarM,Hz1,Hz2,Hz3,Resolution:Single);
    procedure ConfigureOptions(const Args:TJSONObject);
    procedure Snapshot(Dest:TJSONObject);
    procedure Measure(Start:Boolean;Dest:TJSONObject);
    procedure ProbeCamera(const Args,Dest:TJSONObject);
    procedure AdvanceProbeCamera;
    procedure ProbeStability(const Args,Dest:TJSONObject);
    property WorldRoot:TCastleTransform read FWorld write SetWorld;
    { Borrowed live actors: receivers in the reflection pass, never included
      in cached world colour/depth or owned/reparented by this viewport. }
    property ExtraReflectionRoot:TCastleTransform read FExtraReflectionRoot write SetExtraReflectionRoot;
    { Update a borrowed receiver set without graph mutations, ownership or
      notification churn for actors that remain in the scene. }
    { Called synchronously on the render thread, after the visible-area
      check. The ride owns both the provider and this child viewport. }
    property OnCollectReflectionActors:TNotifyEvent read FCollectReflectionActors write FCollectReflectionActors;
    procedure BeginReflectionActors;
    function ReflectionActorInRange(Root:TCastleTransform;Radius:Single):Boolean;
    procedure AddReflectionActor(Actor:TCastleTransform);
    procedure EndReflectionActors;
    { Keep the prepared vertex layout during live visibility switches. }
  published
    property ImpostorCache:Boolean read FEnabled write SetEnabled default False;
  end;

implementation

uses CastleRenderContext, CastleApplicationProperties, CastleProjection, CastleComponentSerialize, CastleScene,
  CastleLog, CastleRendererInternalShader, Osm3dRtxMaterials, Osm3dRiderShadow, Osm3dRtxScreenState,
  CastleGLUtils, RiderScreenLighting, Osm3dRawGLScope,
  CastleInternalOcclusionCulling, CastleInternalSpatialIndexStream,
  CastleInternalResourceWarmup, CastleInstanceDeformation, Osm3dStreamingMap, Osm3dWorldVisibility;

const
  BaseOverscan=1.16;
  GridBlock=16;
  LayerScale:array[0..4]of Single=(1.0,1.0,1.0,0.8,0.6);
  VS = '#version 330 core'#10+
    'out vec2 uv; void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);'+
    'uv=p;gl_Position=vec4(p*2.0-1.0,0.0,1.0);}';
  FS = '#version 330 core'#10+
    'in vec2 uv;layout(location=0)out vec4 color;layout(location=1)out vec2 reuseSurface;float reuseShadow;'+
    'uniform sampler2D color0,depth0,color1,depth1,color2,depth2,color3,depth3,color4,depth4;'+
    'uniform sampler2D shadow1,shadow2,shadow3,shadow4;uniform bool writeReuse;uniform ivec4 shadowValid;'+
    'uniform sampler2D historyColor,historyDepth;uniform bool historyValid;'+
    'uniform float historyStep;uniform vec4 layerEdges,historyMaxAge;uniform mat4 currentToHistoryClip;'+
    'uniform mat4 invCurrentProjection,currentProjection;'+
    'uniform mat4 cacheProjection[6],invCacheProjection[6],toCache[6],fromCache[6];'+
    'uniform float nearSafeDepth;uniform bool detailLayer;uniform ivec4 noParallax;uniform bool slabReject;'+
    'vec3 unproject(vec2 p,float d,int n){vec4 q=invCacheProjection[n]*vec4(p*2.0-1.0,((d-0.1)/0.9)*2.0-1.0,1.0);return q.xyz/q.w;}'+
    { Recognize a clip-plane edge by continuing the depth gradient from its
      covered side. Never extend an ordinary silhouette into the background. }
    'bool clipEdge(sampler2D tex,ivec2 i,ivec2 step){ivec2 sz=textureSize(tex,0);'+
    'if(any(lessThan(i-step,ivec2(0)))||any(greaterThanEqual(i-step,sz))||'+
    'any(lessThan(i+step,ivec2(0)))||any(greaterThanEqual(i+step,sz)))return false;'+
    'float d=texelFetch(tex,i,0).r,b=texelFetch(tex,i-step,0).r;'+
    'if(d>=.9999999||b>=.9999999||texelFetch(tex,i+step,0).r<.9999999)return false;'+
    'float next=2.*d-b;return next<=.1||next>=1.;}'+
    'float depthSample(sampler2D tex,inout vec2 p,out bool silhouette){silhouette=false;'+
    'float d=texture(tex,p).r;if(d<.9999999)return d;'+
    'ivec2 sz=textureSize(tex,0),i=clamp(ivec2(p*vec2(sz)),ivec2(0),sz-1);'+
    'const ivec2 steps[4]=ivec2[4](ivec2(1,0),ivec2(-1,0),ivec2(0,1),ivec2(0,-1));'+
    'for(int k=0;k<4;k++){ivec2 j=i-steps[k];if(clipEdge(tex,j,steps[k])){'+
    'p=(vec2(j)+.5)/vec2(sz);return texelFetch(tex,j,0).r;}}'+
    { Colour uses a bilinear footprint. At a silhouette its nearest depth
      texel may already be sky while the same footprint still contains an
      opaque branch or roof. Keep the fractional coverage at the original UV.
      A neighbouring surface outside this footprint must never fill sky. }
    'vec2 delta=p*vec2(sz)-(vec2(i)+.5),w=abs(delta);ivec2 off=ivec2(sign(delta));'+
    'float weight=0.;for(int k=1;k<=3;k++){ivec2 corner=ivec2(k&1,k>>1);'+
    'float a=(corner.x==1?w.x:1.-w.x)*(corner.y==1?w.y:1.-w.y);if(a<=max(weight,.0039))continue;'+
    'float v=texelFetch(tex,clamp(i+corner*off,ivec2(0),sz-1),0).r;'+
    'if(v<.9999999){weight=a;d=v;silhouette=true;}}return d;}'+
    'vec4 layerColor(sampler2D imageTex,sampler2D depthTex,vec2 p){vec4 c=texture(imageTex,p);'+
    'if(c.a>.001&&c.a<.999){ivec2 i=ivec2(p*vec2(textureSize(depthTex,0)));'+
    'if(clipEdge(depthTex,i,ivec2(1,0))||clipEdge(depthTex,i,ivec2(-1,0))||'+
    'clipEdge(depthTex,i,ivec2(0,1))||clipEdge(depthTex,i,ivec2(0,-1)))c/=c.a;}return c;}'+
    { Nearest depth is correct only at the stored texel centre. Reusing it at
      a subpixel UV makes flat roads into steps; RTX then self-shadows them.
      Fit a local depth plane, choosing the closer neighbour on each axis so
      silhouettes are not blended with the background. Intersect the current
      ray with that plane: both colour and RTX receive the same surface. }
    'vec3 surfacePoint(sampler2D tex,vec2 p,float d,int n,vec3 origin,vec3 dir){'+
    'ivec2 sz=textureSize(tex,0),i=ivec2(p*vec2(sz));'+
    'if(any(lessThan(i,ivec2(1)))||any(greaterThanEqual(i,sz-1)))return unproject(p,d,n);'+
    'vec2 centre=(vec2(i)+.5)/vec2(sz);'+
    'float l=d-texelFetch(tex,i-ivec2(1,0),0).r,r=texelFetch(tex,i+ivec2(1,0),0).r-d;'+
    'float b=d-texelFetch(tex,i-ivec2(0,1),0).r,t=texelFetch(tex,i+ivec2(0,1),0).r-d;'+
    'vec2 g=vec2(abs(l)<abs(r)?l:r,abs(b)<abs(t)?b:t)*vec2(sz)/.9;'+
    'float z=(d-.1)*2.0/.9-1.0;vec4 plane=vec4(-g,1.0,-z+dot(g,centre*2.0-1.0));'+
    'vec4 o=cacheProjection[n]*vec4(origin,1),v=cacheProjection[n]*vec4(dir,0);'+
    'float den=dot(plane,v);if(abs(den)>1e-8){float hit=-dot(plane,o)/den;'+
    'vec3 point=origin+dir*hit;vec4 q=cacheProjection[n]*vec4(point,1);'+
    'vec2 delta=abs((q.xy/q.w*0.5+0.5-p)*vec2(sz));'+
    'if(hit>0.0&&q.w>0.0&&max(delta.x,delta.y)<32.)return point;}'+
    'return origin+dir*((unproject(p,d,n).z-origin.z)/dir.z);}'+
    { History is only the unshadowed world, before live actors and UI. Negative
      alpha in this private RGBA16F target records how long a filled hole has
      survived. Presentation restores opaque coverage; repeated filling
      cannot keep an obsolete object forever or apply RTX shadows twice. }
    'bool historyCovered(vec2 p){'+
    'if(any(lessThan(p,vec2(0)))||any(greaterThan(p,vec2(1))))return false;'+
    { A conservative footprint keeps old roof/leaf silhouettes out of the sky. }
    'ivec2 size=textureSize(historyDepth,0),base=ivec2(floor(p*vec2(size)-.5));'+
    'for(int y=0;y<2;y++)for(int x=0;x<2;x++)'+
    'if(texelFetch(historyDepth,clamp(base+ivec2(x,y),ivec2(0),size-1),0).r>=.9999999)return false;'+
    'return true;}'+
    'bool historySample(vec2 p,out vec4 old){'+
    'ivec2 i=clamp(ivec2(p*vec2(textureSize(historyColor,0))),ivec2(0),textureSize(historyColor,0)-1);'+
    'old=texelFetch(historyColor,i,0);return old.a<0.||old.a>=.999;}'+
    'bool historyAge(vec4 old,float z,out float age){age=max(0.,-old.a)+historyStep;'+
    'float maxAge=z<layerEdges.y?historyMaxAge.x:(z<layerEdges.z?historyMaxAge.y:'+
    '(z<layerEdges.w?historyMaxAge.z:historyMaxAge.w));return age<=maxAge;}'+
    { Primary repair: find the previous world surface along the CURRENT ray.
      Slot 5 shares the slab unprojection / local-plane code, but uses the
      full previous world image, so internal slab clipping cannot erase it. }
    'bool reprojectHistory(out vec4 old,out float depth,out float age){'+
    'vec4 r=invCurrentProjection*vec4(uv*2.-1.,0,1);vec3 ray=r.xyz/r.w;'+
    'vec3 dir=(toCache[5]*vec4(ray,0)).xyz,origin=toCache[5][3].xyz;'+
    'vec4 q=cacheProjection[5]*vec4(dir,0);if(q.w<=0.)return false;'+
    'vec2 p=q.xy/q.w*0.5+0.5;vec3 point=vec3(0);'+
    'for(int k=0;k<4;k++){'+
    'if(any(lessThan(p,vec2(0)))||any(greaterThan(p,vec2(1))))return false;'+
    'float d=texture(historyDepth,p).r;if(d>=.9999999)return false;'+
    'point=surfacePoint(historyDepth,p,d,5,origin,dir);'+
    'q=cacheProjection[5]*vec4(point,1);if(q.w<=0.)return false;'+
    'vec2 next=q.xy/q.w*0.5+0.5,delta=abs(next-p)*vec2(textureSize(historyDepth,0));p=next;'+
    'if(max(delta.x,delta.y)<.1)break;}'+
    'if(!historyCovered(p)||!historySample(p,old))return false;'+
    'float d=texture(historyDepth,p).r;'+
    'vec4 now=currentProjection*fromCache[5]*vec4(unproject(p,d,5),1);'+
    'if(now.w<=0.)return false;'+
    'vec2 error=abs(now.xy/now.w*0.5+0.5-uv)*vec2(textureSize(historyDepth,0));'+
    'if(max(error.x,error.y)>1.25)return false;'+
    'point=(fromCache[5]*vec4(surfacePoint(historyDepth,p,d,5,origin,dir),1)).xyz;'+
    'now=currentProjection*vec4(point,1);if(now.w<=0.)return false;'+
    'depth=.1+.9*(now.z/now.w*0.5+0.5);'+
    'return depth>=.1&&depth<.9999999&&historyAge(old,-point.z,age);}'+
    { Secondary repair only: retain the same screen pixel when the old
      surface cannot be reprojected. Do not replace the live sky with it. }
    'bool holdHistory(out vec4 old,out float d,out float age){'+
    'd=texture(historyDepth,uv).r;if(d>=.9999999||!historySample(uv,old))return false;'+
    'vec4 point=invCurrentProjection*vec4(uv*2.-1.,(d-.1)*2./.9-1.,1);'+
    'vec4 check=currentToHistoryClip*point;if(check.w<=0.)return false;'+
    'return historyCovered(check.xy/check.w*0.5+0.5)&&historyAge(old,-point.z/point.w,age);}'+
    'void fillHistory(inout float best,inout vec4 result){'+
    'if(!historyValid||result.a>.999)return;'+
    'vec4 old;float d,age;'+
    'if(!reprojectHistory(old,d,age)&&!holdHistory(old,d,age))return;'+
    'result+=vec4(old.rgb,1)*(1.-result.a);result.a=-max(.001,age);'+
    'if(best>=1.){best=d;reuseShadow=-1.;}}'+
    'bool layer(sampler2D imageTex,sampler2D depthTex,sampler2D shadowTex,int n,vec3 ray,float opaqueDepth,inout float best,inout vec4 result){'+
    'vec3 dir=(toCache[n]*vec4(ray,0.0)).xyz;vec3 origin=toCache[n][3].xyz;'+
    { Start on the slab, not at infinity. A translated ray's direction alone
      may sample the cleared side of a clip edge and never find the surface.
      Intersect the local depth plane during iteration, not only afterwards:
      constant-depth iteration converges poorly on grazing terrain. }
    'if(dir.z>=-1e-7)return false;'+
    'float entry=unproject(vec2(.5),.1,n).z,exitZ=unproject(vec2(.5),.999999,n).z;'+
    { An opaque sample can reject a slab only if its actual ray/slab entry
      lies strictly behind the sample. Overlapping slabs keep depth order. }
    'if(slabReject&&opaqueDepth<1.){vec4 occ=invCurrentProjection*vec4(uv*2.-1.,(opaqueDepth-.1)*2./.9-1.,1);'+
    'vec3 cached=(toCache[n]*vec4(occ.xyz/occ.w,1)).xyz;'+
    'if(cached.z>entry+max(1e-4,abs(entry)*1e-6))return false;}'+
    'vec4 q=cacheProjection[n]*vec4(origin+dir*max(0.,(entry-origin.z)/dir.z),1);'+
    'if(q.w<=0.)return false;vec2 p=q.xy/q.w*0.5+0.5;'+
    'if(noParallax[n-1]!=0){q=cacheProjection[n]*vec4(dir,0);p=q.xy/q.w*0.5+0.5;}else{'+
    'bool edge;if(depthSample(depthTex,p,edge)>=.9999999){'+
    'q=cacheProjection[n]*vec4(origin+dir*((exitZ-origin.z)/dir.z),1);p=q.xy/q.w*0.5+0.5;}'+
    'for(int i=0;i<4;i++){'+
    'if(any(lessThan(p,vec2(0)))||any(greaterThan(p,vec2(1))))return false;'+
    'float d=depthSample(depthTex,p,edge);if(d>=.9999999)return false;'+
    'vec3 point=edge?origin+dir*((unproject(p,d,n).z-origin.z)/dir.z):surfacePoint(depthTex,p,d,n,origin,dir);'+
    'q=cacheProjection[n]*vec4(point,1);'+
    'if(q.w<=0.)return false;vec2 next=q.xy/q.w*0.5+0.5;'+
    'vec2 change=abs(next-p)*vec2(textureSize(depthTex,0));p=next;'+
    'if(max(change.x,change.y)<.1)break;}}'+
    'if(any(lessThan(p,vec2(0)))||any(greaterThan(p,vec2(1))))return false;'+
    'bool edge;float d=depthSample(depthTex,p,edge);if(d>=0.9999999)return false;'+
    'vec4 now=currentProjection*fromCache[n]*vec4(unproject(p,d,n),1.0);'+
    'if(now.w<=0.0)return false;float nd=0.1+0.9*(now.z/now.w*0.5+0.5);'+
    'if(nd<0.1)return false;'+
    'vec2 error=abs(now.xy/now.w*0.5+0.5-uv)*vec2(textureSize(imageTex,0));'+
    'if(max(error.x,error.y)>2.5)return false;'+
    'vec3 hit=edge?origin+dir*((unproject(p,d,n).z-origin.z)/dir.z):surfacePoint(depthTex,p,d,n,origin,dir);'+
    'now=currentProjection*fromCache[n]*vec4(hit,1.0);'+
    'if(now.w<=0.0)return false;nd=.1+.9*(now.z/now.w*0.5+0.5);if(nd<.1)return false;'+
    { Adjacent slabs overlap. Filtering their clipped edge gives fractional
      coverage, which must be filled by the other slab, not by the sky. }
    { Resolve colour, depth and cached shadow ownership together. Repeating
      this ray/plane search in the RTX depth pass used to do the same work
      twice and could disagree with a colour hole filled from history. }
    'vec4 c=layerColor(imageTex,depthTex,p);if(c.a<=0.)return false;'+
    'if(writeReuse&&nd<best){vec2 s=vec2(0);if(shadowValid[n-1]!=0&&!edge)s=texture(shadowTex,p).rg;'+
    'reuseShadow=s.g>.999?s.r:-1.;}'+
    'if(nd<best)result=c+result*(1.-c.a);else result+=c*(1.-result.a);'+
    'best=min(best,nd);return true;}'+
    'void main(){reuseShadow=-1.;float best=1.0;vec4 result=vec4(0);float nearDepth=1.0;vec4 nearColor=vec4(0);float d=texture(depth0,uv).r;'+
    'if(d<0.9999999){vec3 p=unproject(uv,d,0);vec4 q=currentProjection*vec4(p,1.0);'+
    'nearDepth=0.1+0.9*(q.z/q.w*0.5+0.5);nearColor=texture(color0,uv);'+
    // Most pixels in the riding view need no reprojection or far texture reads.
    // Keep the overlap seam depth-tested; only skip at a safely closer depth.
    'if(-p.z<nearSafeDepth&&nearColor.a>.999){color=nearColor;reuseSurface=vec2(-1.,nearDepth);gl_FragDepth=nearDepth;return;}}'+
    'vec4 r=invCurrentProjection*vec4(uv*2.0-1.0,0.0,1.0);vec3 ray=r.xyz/r.w;'+
    'float opaqueDepth=nearColor.a>.999?nearDepth:1.;'+
    'layer(color4,depth4,shadow4,4,ray,opaqueDepth,best,result);'+
    'layer(color3,depth3,shadow3,3,ray,opaqueDepth,best,result);'+
    'layer(color2,depth2,shadow2,2,ray,opaqueDepth,best,result);'+
    'if(detailLayer)layer(color1,depth1,shadow1,1,ray,opaqueDepth,best,result);'+
    'if(nearDepth<=best&&nearDepth<1.0){reuseShadow=-1.;result=nearColor+result*(1.0-nearColor.a);best=nearDepth;}'+
    'else if(nearDepth<1.)result+=nearColor*(1.-result.a);'+
    'fillHistory(best,result);'+
    'if(best>=1.0)discard;color=result;gl_FragDepth=best;reuseSurface=vec2(reuseShadow,best);}';
  ShadowFS = '#version 330 core'#10+
    'in vec2 uv;out vec2 saved;uniform sampler2D layerDepth,screenDepth,screenShadow,screenReuse;'+
    'uniform mat4 toScreen;uniform vec2 overscan;'+
    'void main(){saved=vec2(0);float d=texture(layerDepth,uv).r;if(d>=.9999999)return;'+
    'vec2 p=(uv-.5)*overscan+.5;vec2 sz=vec2(textureSize(screenDepth,0));'+
    'if(any(lessThan(p,vec2(0)))||any(greaterThan(p,vec2(1))))return;'+
    'vec4 q=toScreen*vec4(uv*2.-1.,(d-.1)*2./.9-1.,1.);'+
    'float expected=.1+.9*(q.z/q.w*0.5+0.5);'+
    // Slab and screen share the same eye. Permit subpixel slope, but never
    // copy coverage from live actors or across a large depth discontinuity.
    'vec2 scale=vec2(textureSize(layerDepth,0))/sz;'+
    'float tolerance=min(2e-6,abs(dFdx(expected))*scale.x+abs(dFdy(expected))*scale.y+1.2e-7);'+
    'vec2 t=p*sz-.5,f=fract(t);ivec2 base=ivec2(floor(t));float sum=0.,weights=0.;'+
    'for(int y=0;y<2;y++)for(int x=0;x<2;x++){ivec2 i=clamp(base+ivec2(x,y),ivec2(0),ivec2(sz)-1);'+
    'float z=texelFetch(screenDepth,i,0).r,worldZ=texelFetch(screenReuse,i,0).g;'+
    'if(z>=1.||z!=worldZ||abs(z-expected)>tolerance)continue;'+
    'float w=(x==0?1.-f.x:f.x)*(y==0?1.-f.y:f.y);'+
    'sum+=texelFetch(screenShadow,i,0).r*w;weights+=w;}'+
    'if(weights>.01)saved=vec2(sum/weights,1);}';
  PresentFS = '#version 330 core'#10+
    'in vec2 uv;out vec4 color;uniform sampler2D worldColor,worldDepth,worldReuse;uniform bool reusePass,worldReuseValid;'+
    'uniform sampler2D previousDepth;uniform mat4 edgeClip;uniform float edgeMinDepth;'+
    { A newly exposed far sample can appear for just one frame through a
      subpixel gap in branches. Estimate coverage from this frame only, and
      only when opposite neighbours enclose it and the previous camera saw
      an occluder here. A persistent opening resolves at full brightness. }
    'vec3 resolveOpening(vec3 rgb,float d){if(d<=edgeMinDepth)return rgb;'+
    'vec4 old=edgeClip*vec4(uv*2.-1.,(d-.1)*2./.9-1.,1.);if(old.w<=0.)return rgb;'+
    'vec3 ndc=old.xyz/old.w;if(any(greaterThanEqual(abs(ndc.xy),vec2(1))))return rgb;'+
    'float z=.1+.9*(ndc.z*.5+.5);if(texture(previousDepth,ndc.xy*.5+.5).r>=z-max(5e-7,(1.-z)*.06))return rgb;'+
    'ivec2 sz=textureSize(worldDepth,0),i=ivec2(uv*vec2(sz));'+
    'if(any(lessThan(i,ivec2(1)))||any(greaterThanEqual(i,sz-1)))return rgb;'+
    'float limit=d-max(5e-7,(1.-d)*.06);vec3 sum=vec3(0);float pairs=0.;'+
    'for(int k=0;k<2;k++){ivec2 a=ivec2(1-k,k);'+
    'if(max(texelFetch(worldDepth,i-a,0).r,texelFetch(worldDepth,i+a,0).r)>=limit)continue;'+
    'vec4 l=texelFetch(worldColor,i-a,0),r=texelFetch(worldColor,i+a,0);'+
    'if(l.a<.999||r.a<.999)continue;sum+=(l.rgb+r.rgb)*.5;pairs+=1.;}'+
    'if(pairs>0.)return mix(rgb,sum/pairs,pairs==2.?.75:.5);return rgb;}'+
    'void main(){float d=texture(worldDepth,uv).r;if(d>=.9999999)discard;'+
    'if(reusePass){vec2 s=texture(worldReuse,uv).rg;color=vec4(worldReuseValid&&s.g==d?s.r:-1.,d,0,1);}'+
    'else {color=texture(worldColor,uv);if(color.a<0.)color.a=1.;else if(color.a>=.999)color.rgb=resolveOpening(color.rgb,d);}gl_FragDepth=d;}';
  DepthGridFS = '#version 330 core'#10+
    'uniform sampler2D worldDepth;out float farthest;void main(){'+
    'ivec2 base=ivec2(gl_FragCoord.xy)*16, size=textureSize(worldDepth,0);farthest=0.;'+
    'for(int y=0;y<16;++y)for(int x=0;x<16;++x){ivec2 p=min(base+ivec2(x,y),size-1);'+
    'farthest=max(farthest,texelFetch(worldDepth,p,0).r);}}';

function CompileShader(Kind:GLenum;const Source:AnsiString):GLuint;
var P:PAnsiChar;Ok:GLint;Msg:array[0..4095]of AnsiChar;
begin
  Result:=glCreateShader(Kind);P:=PAnsiChar(Source);
  glShaderSource(Result,1,@P,nil);ShaderCompilationRequested('Osm3dImpostorCache');glCompileShader(Result);
  glGetShaderiv(Result,GL_COMPILE_STATUS,@Ok);
  if Ok=0 then begin
    glGetShaderInfoLog(Result,SizeOf(Msg),nil,@Msg[0]);
    glDeleteShader(Result);raise Exception.Create('Impostor shader: '+string(Msg));
  end;
end;

constructor TOsmImpostorViewport.Create(AOwner:TComponent);
var I:Integer;
begin
  inherited;
  FReflectionCandidates:=TOsmReflectionCandidates.Create(Self);
  FReceiverVisibility:=TOsmReflectionVisibility.Create;
  FFreshDepth:=TOsmFrameDepthReuse.Create;
  FUseFreshDepth:=GetEnvironmentVariable('REZVIVO_LEGACY_WORLD_DEPTH')<>'1';
  {$ifndef OpenGLES}
  FUseActorDepth:=GetEnvironmentVariable('REZVIVO_ACTOR_DEPTH')<>'0';
  {$endif}
  FUseReflectionPreflight:=GetEnvironmentVariable('REZVIVO_LEGACY_REFLECTOR_PREFLIGHT')<>'1';
  FStaticEyeFast:=GetEnvironmentVariable('REZVIVO_LEGACY_STATIC_REPROJECT')<>'1';
  FRotationEyeFast:=GetEnvironmentVariable('REZVIVO_LEGACY_ROTATION_REPROJECT')<>'1';
  FSlabReject:=GetEnvironmentVariable('REZVIVO_LEGACY_SLAB_REJECT')<>'1';
  FNear:=240;FMiddle:=900;FFar:=2700;
  FDetail:=50;FDetailLayer:=True;
  FPeriods[1]:=1/20;FPeriods[2]:=0.1;FPeriods[3]:=1/3;FPeriods[4]:=1;FResolution:=1.5;
  FOverscanX:=BaseOverscan;FOverscanY:=BaseOverscan;
  FLightingMode:=-1;
  FRtxCache:=True;FShadowCapture:=-1;
  FCollector:=TShapesCollector.Create(True);
  FParkedScenes:=TCastleTransformList.Create(False);
  FHiddenParking:=specialize TDictionary<Int64,Byte>.Create;
  FNativeParking:=specialize TDictionary<Int64,Byte>.Create;
  FReflectionActors:=TCastleTransformList.Create(False);
  FReflectionPending:=TCastleTransformList.Create(False);
  FFiltered:=TShapesCollector.Create(False);
  FRenderer:=TShapesRenderer.Create;
  FRenderer.BlendingSort:=sort3D;FRenderer.OcclusionSort:=sort3D;
  FCaptureCamera:=TRenderingCamera.Create;
  FFrameSamples:=TFrameSamples.Create;FSubmitSamples:=TFrameSamples.Create;
  FGPUSamples:=TFrameSamples.Create;FGPUTimer:=TAsyncGpuTimer.Create;
  for I:=0 to High(FStageTimers) do begin
    FStageTimers[I]:=TAsyncGpuTimer.Create;FStageSamples[I]:=TFrameSamples.Create;
  end;
end;

destructor TOsmImpostorViewport.Destroy;
var I:Integer;
begin
  SetWorld(nil);
  SetExtraReflectionRoot(nil);
  BeginReflectionActors;EndReflectionActors;
  FreeAndNil(FReflectionActors);FreeAndNil(FReflectionPending);
  if FContextHooked then ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  ContextClose(nil);
  FReceiverVisibility.Free;
  FFreshDepth.Free;
  FGPUTimer.Free;FGPUSamples.Free;FSubmitSamples.Free;FFrameSamples.Free;
  for I:=0 to High(FStageTimers) do begin FStageTimers[I].Free;FStageSamples[I].Free end;
  FCaptureCamera.Free;FFiltered.Free;FCollector.Free;FRenderer.Free;
  FParkedScenes.Free;
  FHiddenParking.Free;
  FNativeParking.Free;
  FStabilitySamples.Free;
  FStabilityFrames.Free;
  inherited;
end;

procedure TOsmImpostorViewport.SetWorld(Value:TCastleTransform);
begin
  if FWorld=Value then Exit;
  if (FWorld<>nil)and(FWorld<>FExtraReflectionRoot)and
     (FReflectionActors.IndexOf(FWorld)<0) then FWorld.RemoveFreeNotification(Self);
  FWorld:=Value;
  ResetParking;
  FReflectionCandidates.Clear;
  FReceiverVisibility.Reset;
  if (FWorld<>nil)and(FWorld<>FExtraReflectionRoot) then FWorld.FreeNotification(Self);
  Invalidate;
end;

procedure TOsmImpostorViewport.SetExtraReflectionRoot(Value:TCastleTransform);
begin
  if FExtraReflectionRoot=Value then Exit;
  if (FExtraReflectionRoot<>nil)and(FExtraReflectionRoot<>FWorld)and
     (FReflectionActors.IndexOf(FExtraReflectionRoot)<0) then FExtraReflectionRoot.RemoveFreeNotification(Self);
  FExtraReflectionRoot:=Value;
  if (FExtraReflectionRoot<>nil)and(FExtraReflectionRoot<>FWorld) then FExtraReflectionRoot.FreeNotification(Self);
end;

procedure TOsmImpostorViewport.BeginReflectionActors;
begin FReflectionPending.Clear end;

function TOsmImpostorViewport.ReflectionActorInRange(Root:TCastleTransform;Radius:Single):Boolean;
begin
  Result:=not FReceiverVisibility.Enabled or not Root.HasWorldTransform or
    ((Root.WorldTranslation-FReceiverVisibility.Eye).LengthSqr<=Sqr(Radius));
  if Result then Inc(FActorRangePass) else Inc(FActorRangeCull);
end;

procedure TOsmImpostorViewport.AddReflectionActor(Actor:TCastleTransform);
begin
  if (Actor<>nil)and(Actor<>FWorld)and(Actor<>FExtraReflectionRoot)and
     (FReflectionPending.IndexOf(Actor)<0) then FReflectionPending.Add(Actor);
end;

procedure TOsmImpostorViewport.EndReflectionActors;
var I:Integer;Actor:TCastleTransform;Same:Boolean;
begin
  Same:=FReflectionActors.Count=FReflectionPending.Count;
  if Same then for I:=0 to FReflectionActors.Count-1 do
    if FReflectionActors[I]<>FReflectionPending[I] then begin Same:=False;Break end;
  if Same then Exit;
  for I:=0 to FReflectionActors.Count-1 do begin
    Actor:=FReflectionActors[I];
    if (FReflectionPending.IndexOf(Actor)<0)and(Actor<>FWorld)and
       (Actor<>FExtraReflectionRoot) then Actor.RemoveFreeNotification(Self);
  end;
  for I:=0 to FReflectionPending.Count-1 do
    if FReflectionActors.IndexOf(FReflectionPending[I])<0 then
      FReflectionPending[I].FreeNotification(Self);
  FReflectionActors.Clear;
  for I:=0 to FReflectionPending.Count-1 do FReflectionActors.Add(FReflectionPending[I]);
end;

procedure TOsmImpostorViewport.Notification(AComponent:TComponent;Operation:TOperation);
begin
  inherited;
  if (Operation=opRemove) and (AComponent=FWorld) then begin FWorld:=nil;Invalidate end;
  if (Operation=opRemove) and (AComponent=FExtraReflectionRoot) then FExtraReflectionRoot:=nil;
  if (Operation=opRemove)and(AComponent is TCastleTransform) then begin
    if FReflectionActors<>nil then FReflectionActors.Remove(TCastleTransform(AComponent));
    if FReflectionPending<>nil then FReflectionPending.Remove(TCastleTransform(AComponent));
  end;
end;

procedure TOsmImpostorViewport.SetEnabled(Value:Boolean);
begin
  if FEnabled=Value then Exit;
  FEnabled:=Value;FFailed:=False;FLastError:='';Invalidate;
  if not Value then FResetOcclusionFrames:=2;
end;

procedure TOsmImpostorViewport.Invalidate;
var I:Integer;
begin
  FFrameCacheUsed:=False;
  for I:=0 to High(FLayers) do begin FLayers[I].Valid:=False;FLayers[I].ShadowValid:=False end;
  for I:=0 to High(FHistory) do FHistory[I].Valid:=False;
  FHistoryUsable:=False;
end;

procedure TOsmImpostorViewport.WorldRevision(Value:QWord);
begin
  if Value=FWorldRevision then Exit;
  FWorldRevision:=Value;
  ResetParking;
  Invalidate;
end;

procedure TOsmImpostorViewport.Configure(NearM,MiddleM,FarM,Hz1,Hz2,Hz3,Resolution:Single);
begin
  FNear:=EnsureRange(NearM,80,2000);
  FMiddle:=Max(FNear*1.5,EnsureRange(MiddleM,120,6000));
  FFar:=Max(FMiddle*1.5,EnsureRange(FarM,180,20000));
  FDetail:=Min(FDetail,FNear/1.5);
  FPeriods[2]:=1/EnsureRange(Hz1,1,120);
  FPeriods[1]:=Min(FPeriods[1],FPeriods[2]);
  FPeriods[3]:=Max(FPeriods[2],1/EnsureRange(Hz2,0.5,120));
  FPeriods[4]:=Max(FPeriods[3],1/EnsureRange(Hz3,0.25,120));
  FResolution:=EnsureRange(Resolution,0.5,1.5);Invalidate;FWidth:=0;
end;

function TOsmImpostorViewport.FirstCachedLayer:Integer;
begin if FDetailLayer then Result:=1 else Result:=2 end;

function TOsmImpostorViewport.LiveDistance:Single;
begin if FDetailLayer then Result:=FDetail else Result:=FNear end;

procedure TOsmImpostorViewport.ConfigureOptions(const Args:TJSONObject);
begin
  FForceDepthRedraw:=Args.Get('force_depth_redraw',FForceDepthRedraw);
  {$ifndef OpenGLES}
  FUseActorDepth:=Args.Get('actor_depth',FUseActorDepth);
  {$endif}
  if (Args.Find('near_m')<>nil)or(Args.Find('middle_m')<>nil)or
     (Args.Find('far_m')<>nil)or(Args.Find('hz1')<>nil)or
     (Args.Find('hz2')<>nil)or(Args.Find('hz3')<>nil)or
     (Args.Find('resolution')<>nil)or(Args.Find('detail_layer')<>nil)or
     (Args.Find('detail_m')<>nil)or(Args.Find('detail_hz')<>nil)or
     (Args.Find('overscan_x')<>nil)or(Args.Find('overscan_y')<>nil)then begin
    Configure(Args.Get('near_m',FNear),Args.Get('middle_m',FMiddle),
      Args.Get('far_m',FFar),Args.Get('hz1',1/FPeriods[2]),
      Args.Get('hz2',1/FPeriods[3]),Args.Get('hz3',1/FPeriods[4]),
      Args.Get('resolution',FResolution));
    FDetailLayer:=Args.Get('detail_layer',FDetailLayer);
    FDetail:=EnsureRange(Args.Get('detail_m',FDetail),20,FNear/1.5);
    FPeriods[1]:=Min(FPeriods[2],1/EnsureRange(Args.Get('detail_hz',1/FPeriods[1]),1,120));
    FOverscanX:=EnsureRange(Args.Get('overscan_x',FOverscanX),1,1.75);
    FOverscanY:=EnsureRange(Args.Get('overscan_y',FOverscanY),1,1.5);
  end;
  if Args.Get('invalidate',False)then Invalidate;
  if Args.Find('rtx_cache')<>nil then begin
    if FRtxCache<>Args.Get('rtx_cache',True) then Invalidate;
    FRtxCache:=Args.Get('rtx_cache',True);
  end;
end;

procedure TOsmImpostorViewport.ContextClose(Sender:TObject);
begin
  { Full context shutdown owns renderer objects as well as raw GL resources.
    A target resize must not free a CGE VAO/program captured by an outer scope. }
  if FRenderer<>nil then FRenderer.GLContextClose;
  FFreshDepth.ContextClose;
  FReceiverVisibility.ContextClose;
  ReleaseTargets;
  if FDepthGridProgram<>0 then glDeleteProgram(FDepthGridProgram);
  FDepthGridProgram:=0;
  if FPresentProgram<>0 then glDeleteProgram(FPresentProgram);
  FPresentProgram:=0;
  if FProgram<>0 then glDeleteProgram(FProgram);
  if FVAO<>0 then glDeleteVertexArrays(1,@FVAO);
  if FShadowProgram<>0 then glDeleteProgram(FShadowProgram);
  FShadowProgram:=0;FProgram:=0;FVAO:=0;
end;

procedure TOsmImpostorViewport.ReleaseTargets;
var I:Integer;
begin
  { One cleanup for the size-dependent targets. Programs, VAO, occlusion and
    batching resources remain valid across resize and cache on/off changes. }
  FFreshDepthReady:=False;FFrameCacheUsed:=False;FShadowCapture:=-1;
  if FDepthGridFbo<>0 then glDeleteFramebuffers(1,@FDepthGridFbo);
  if FDepthGridTexture<>0 then glDeleteTextures(1,@FDepthGridTexture);
  FDepthGridFbo:=0;FDepthGridTexture:=0;FDepthGrid:=nil;FGridReady:=False;
  if FNearFbo<>0 then glDeleteFramebuffers(1,@FNearFbo);
  if FNearColor<>0 then glDeleteRenderbuffers(1,@FNearColor);
  if FNearDepth<>0 then glDeleteRenderbuffers(1,@FNearDepth);
  FNearFbo:=0;FNearColor:=0;FNearDepth:=0;FNearSamples:=0;
  for I:=0 to High(FLayers) do with FLayers[I] do begin
    if Fbo<>0 then glDeleteFramebuffers(1,@Fbo);
    if Color<>0 then glDeleteTextures(1,@Color);
    if Depth<>0 then glDeleteTextures(1,@Depth);
    if Shadow<>0 then glDeleteTextures(1,@Shadow);
    if ShadowFbo<>0 then glDeleteFramebuffers(1,@ShadowFbo);
    Fbo:=0;Color:=0;Depth:=0;Shadow:=0;ShadowFbo:=0;ShadowValid:=False;Valid:=False;Width:=0;Height:=0;
  end;
  for I:=0 to High(FHistory) do with FHistory[I] do begin
    if Fbo<>0 then glDeleteFramebuffers(1,@Fbo);
    if Color<>0 then glDeleteTextures(1,@Color);
    if Depth<>0 then glDeleteTextures(1,@Depth);
    Fbo:=0;Color:=0;Depth:=0;Valid:=False;Width:=0;Height:=0;
  end;
  FHistoryCurrent:=0;FHistoryRead:=0;FHistoryUsable:=False;
  if FReuseTexture<>0 then glDeleteTextures(1,@FReuseTexture);
  FReuseTexture:=0;
  FHistoryReuse[0]:=False;FHistoryReuse[1]:=False;
  FWidth:=0;FHeight:=0;
end;

procedure TOsmImpostorViewport.PreparePrograms;
{$ifndef OpenGLES}
const Names:array[0..16]of PAnsiChar=('invCurrentProjection',
  'cacheProjection[0]','invCacheProjection[0]','toCache[0]','fromCache[0]',
  'currentProjection','nearSafeDepth','detailLayer','writeReuse','shadowValid',
  'historyValid','historyStep','layerEdges','historyMaxAge','currentToHistoryClip','noParallax','slabReject');
  TextureNames:array[0..15]of PAnsiChar=('color0','depth0','color1','depth1',
    'color2','depth2','color3','depth3','color4','depth4','shadow1','shadow2','shadow3','shadow4',
    'historyColor','historyDepth');
var I:Integer;Vertex,Fragment:GLuint;Ok:GLint;State:TOsmRawGLScope;
{$endif}
begin
  {$ifndef OpenGLES}
  if not FContextHooked then begin
    ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);FContextHooked:=True;
  end;
  if FUseFreshDepth then FFreshDepth.PrepareProgram;
  if FUseReflectionPreflight then FReceiverVisibility.PreparePrograms;
  if FUseActorDepth and FUseFreshDepth and (FRtx<>nil) then
    FRenderer.Renderer.PrepareCameraDepth;
  if not FEnabled then Exit;
  State.Capture(16);
  try
  if FProgram=0 then begin
  try
  Vertex:=CompileShader(GL_VERTEX_SHADER,VS);
  try
    Fragment:=CompileShader(GL_FRAGMENT_SHADER,FS);
    try
      FProgram:=glCreateProgram();glAttachShader(FProgram,Vertex);glAttachShader(FProgram,Fragment);
      ShaderLinkRequested('Osm3dImpostorCache');glLinkProgram(FProgram);glGetProgramiv(FProgram,GL_LINK_STATUS,@Ok);
      if Ok=0 then raise Exception.Create('Cannot link impostor reproject shader');
    finally glDeleteShader(Fragment) end;
    Fragment:=CompileShader(GL_FRAGMENT_SHADER,DepthGridFS);
    try
      FDepthGridProgram:=glCreateProgram();
      glAttachShader(FDepthGridProgram,Vertex);glAttachShader(FDepthGridProgram,Fragment);
      ShaderLinkRequested('Osm3dImpostorCache.DepthGrid');glLinkProgram(FDepthGridProgram);
      glGetProgramiv(FDepthGridProgram,GL_LINK_STATUS,@Ok);
      if Ok=0 then raise Exception.Create('Cannot link parked visibility depth shader');
      glUseProgram(FDepthGridProgram);
      glUniform1i(glGetUniformLocation(FDepthGridProgram,'worldDepth'),0);
    finally glDeleteShader(Fragment) end;
    Fragment:=CompileShader(GL_FRAGMENT_SHADER,PresentFS);
    try
      FPresentProgram:=glCreateProgram();glAttachShader(FPresentProgram,Vertex);glAttachShader(FPresentProgram,Fragment);
      ShaderLinkRequested('Osm3dImpostorCache');glLinkProgram(FPresentProgram);glGetProgramiv(FPresentProgram,GL_LINK_STATUS,@Ok);
      if Ok=0 then raise Exception.Create('Cannot link world history presentation shader');
      glUseProgram(FPresentProgram);
      glUniform1i(glGetUniformLocation(FPresentProgram,'worldColor'),0);
      glUniform1i(glGetUniformLocation(FPresentProgram,'worldDepth'),1);
      glUniform1i(glGetUniformLocation(FPresentProgram,'worldReuse'),2);
      glUniform1i(glGetUniformLocation(FPresentProgram,'previousDepth'),3);
      FEdgeClip:=glGetUniformLocation(FPresentProgram,'edgeClip');
      FEdgeMinDepth:=glGetUniformLocation(FPresentProgram,'edgeMinDepth');
      FPresentReuse:=glGetUniformLocation(FPresentProgram,'reusePass');
      FPresentReuseValid:=glGetUniformLocation(FPresentProgram,'worldReuseValid');
    finally glDeleteShader(Fragment) end;
  finally glDeleteShader(Vertex) end;
  for I:=0 to High(Names)do FUniforms[I]:=glGetUniformLocation(FProgram,Names[I]);
  glUseProgram(FProgram);
  for I:=0 to High(TextureNames)do
    glUniform1i(glGetUniformLocation(FProgram,TextureNames[I]),I);
  glGenVertexArrays(1,@FVAO);
  except
    { Do not keep a partly linked program set after a failed first creation. }
    if FProgram<>0 then glDeleteProgram(FProgram);
    if FPresentProgram<>0 then glDeleteProgram(FPresentProgram);
    if FDepthGridProgram<>0 then glDeleteProgram(FDepthGridProgram);
    FDepthGridProgram:=0;
    if FVAO<>0 then glDeleteVertexArrays(1,@FVAO);
    FProgram:=0;FPresentProgram:=0;FVAO:=0;
    raise;
  end;
  end;
    if FShadowProgram=0 then begin
      Vertex:=CompileShader(GL_VERTEX_SHADER,VS);
      try
        Fragment:=CompileShader(GL_FRAGMENT_SHADER,ShadowFS);
        try
          FShadowProgram:=glCreateProgram();glAttachShader(FShadowProgram,Vertex);glAttachShader(FShadowProgram,Fragment);
          ShaderLinkRequested('Osm3dImpostorCache');glLinkProgram(FShadowProgram);glGetProgramiv(FShadowProgram,GL_LINK_STATUS,@Ok);
          if Ok=0 then raise Exception.Create('Cannot link cached RTX visibility shader');
          glUseProgram(FShadowProgram);
          glUniform1i(glGetUniformLocation(FShadowProgram,'layerDepth'),0);
          glUniform1i(glGetUniformLocation(FShadowProgram,'screenDepth'),1);
          glUniform1i(glGetUniformLocation(FShadowProgram,'screenShadow'),2);
          glUniform1i(glGetUniformLocation(FShadowProgram,'screenReuse'),3);
          FShadowOverscan:=glGetUniformLocation(FShadowProgram,'overscan');
          FShadowToScreen:=glGetUniformLocation(FShadowProgram,'toScreen');
        finally glDeleteShader(Fragment)end;
      finally glDeleteShader(Vertex)end;
    end;
  finally State.Restore end;
  {$endif}
end;

procedure TOsmImpostorViewport.EnsureResources(W,H:Integer);
var I,Samples:Integer;OldRenderbuffer,MaxSamples:GLint;S:Single;
  procedure AllocateTarget(var Target:TImpostorLayer;Format:GLint);
  begin
    with Target do begin
      glGenTextures(1,@Color);glBindTexture(GL_TEXTURE_2D,Color);
      glTexImage2D(GL_TEXTURE_2D,0,Format,Width,Height,0,GL_RGBA,GL_FLOAT,nil);
      if Format=GL_RGBA16F then begin
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
      end else begin
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
      end;
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
      glGenTextures(1,@Depth);glBindTexture(GL_TEXTURE_2D,Depth);
      glTexImage2D(GL_TEXTURE_2D,0,GL_DEPTH_COMPONENT32F,Width,Height,0,GL_DEPTH_COMPONENT,GL_FLOAT,nil);
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
      glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
      glGenFramebuffers(1,@Fbo);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,Fbo);
      glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,Color,0);
      glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_TEXTURE_2D,Depth,0);
      if glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then
        raise Exception.Create('Incomplete impostor framebuffer');
    end;
  end;
begin
  Samples:=Max(1,GLFeatures.CurrentMultiSampling);
  glGetIntegerv(GL_MAX_SAMPLES,@MaxSamples);Samples:=Min(Samples,Max(1,MaxSamples));
  if (FWidth=W)and(FHeight=H)and(FProgram<>0)and(FNearSamples=Samples)then Exit;
  if not Assigned(glGenFramebuffers)or not Assigned(glGenVertexArrays)then
    raise Exception.Create('OpenGL 3.3 required');
  if not FContextHooked then begin
    ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);FContextHooked:=True;
  end;
  ReleaseTargets;
  PreparePrograms;
  for I:=0 to High(FLayers) do with FLayers[I] do begin
    if (I=1)and not FDetailLayer then Continue;
    S:=LayerScale[I];if I>0 then S:=S*FResolution;
    Width:=Max(64,Round(W*S));Height:=Max(64,Round(H*S));
    { Keep the same pixel density in the visible frame when adding side margins. }
    if I>0 then begin
      Width:=Max(64,Round(W*S*FOverscanX/BaseOverscan));
      Height:=Max(64,Round(H*S*FOverscanY/BaseOverscan));
    end;
    AllocateTarget(FLayers[I],GL_RGBA8);
  end;
  for I:=0 to High(FHistory) do begin
    FHistory[I].Width:=W;FHistory[I].Height:=H;
    AllocateTarget(FHistory[I],GL_RGBA16F);
  end;
  FNearSamples:=Samples;
  if Samples>1 then begin
    { The near layer is redrawn every frame at native resolution. Preserve
      the user's MSAA instead of silently turning it off for all scenery. }
    glGetIntegerv(GL_RENDERBUFFER_BINDING,@OldRenderbuffer);
    try
      glGenFramebuffers(1,@FNearFbo);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FNearFbo);
      glGenRenderbuffers(1,@FNearColor);glBindRenderbuffer(GL_RENDERBUFFER,FNearColor);
      glRenderbufferStorageMultisample(GL_RENDERBUFFER,Samples,GL_RGBA8,W,H);
      glFramebufferRenderbuffer(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_RENDERBUFFER,FNearColor);
      glGenRenderbuffers(1,@FNearDepth);glBindRenderbuffer(GL_RENDERBUFFER,FNearDepth);
      glRenderbufferStorageMultisample(GL_RENDERBUFFER,Samples,GL_DEPTH_COMPONENT32F,W,H);
      glFramebufferRenderbuffer(GL_DRAW_FRAMEBUFFER,GL_DEPTH_ATTACHMENT,GL_RENDERBUFFER,FNearDepth);
      if glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then
        raise Exception.Create('Incomplete multisampled near framebuffer');
    finally glBindRenderbuffer(GL_RENDERBUFFER,OldRenderbuffer) end;
  end;
  FWidth:=W;FHeight:=H;
end;

procedure TOsmImpostorViewport.DrawWorld(const Params:TRenderParams);
begin DrawTransforms(Params,FWorld) end;

function TOsmImpostorViewport.ParkedShape(const Shape:TShape):Boolean;
var Scene:TCastleScene;Group:TStaticOcclusionGroup;
begin
  { Keep complete vehicles crossing the live MSAA range in the original
    multisample pass, including their glass and wheels. }
  Result:=False;
  if not (Shape.ParentScene is TCastleScene) then Exit;
  Scene:=TCastleScene(Shape.ParentScene);
  Group:=Scene.InternalStaticOcclusionGroup(TGLShape(Shape));
  if (Group<>nil) and (Group.Category='parked_vehicle') and Scene.HasWorldTransform then
    Result:=LiveParkedGroup(Group) and BeyondMultisampledLayer(Group,Scene.WorldTransform);
end;

function TOsmImpostorViewport.BeyondMultisampledLayer(const Group:TStaticOcclusionGroup;
  const SceneTransform:TMatrix4):Boolean;
var Axis:Integer;ClosestZ:Single;
begin
  if FNearSamples<=1 then Exit(True);
  if not FParkedLocalViewValid or
     not CompareMem(@SceneTransform,@FParkedSceneTransform,SizeOf(TMatrix4)) then begin
    FParkedSceneTransform:=SceneTransform;
    FParkedLocalView:=FParkedMainView*SceneTransform;
    FParkedLocalViewValid:=True;
  end;
  ClosestZ:=FParkedLocalView.Data[3,2];
  for Axis:=0 to 2 do
    ClosestZ:=ClosestZ+FParkedLocalView.Data[Axis,2]*
      Group.Box.Data[Ord(FParkedLocalView.Data[Axis,2]>0)].Data[Axis];
  Result:=-ClosestZ>FParkedNearLimit;
end;

function TOsmImpostorViewport.SlabShape(const Shape:TShape):Boolean;
begin
  Result:=not ParkedShape(Shape);
end;

function TOsmImpostorViewport.LiveParkedGroup(const Group:TStaticOcclusionGroup):Boolean;
begin
  if not FParkingClassified then Exit(True);
  if FHiddenParking.Count=0 then Exit(False);
  if Group.IsCluster then Exit(FHiddenParking.ContainsKey(Group.Identity));
  { When the visible terrain is hiding parking, cars found only in the
    overscan margin also stay in the current-camera pass. An open car park
    with no occluders retains the ordinary cached draw for every car. }
  Result:=not FNativeParking.ContainsKey(Group.Identity);
end;

procedure TOsmImpostorViewport.ResetParking;
begin
  FParkingClassified:=False;FParkingChanged:=False;
  FHiddenParking.Clear;FNativeParking.Clear;
end;

function TOsmImpostorViewport.SlabGroup(const Group:TStaticOcclusionGroup;const SceneTransform:TMatrix4):Boolean;
begin
  Result:=(Group.Category<>'parked_vehicle') or not LiveParkedGroup(Group) or
    not BeyondMultisampledLayer(Group,SceneTransform);
end;

procedure TOsmImpostorViewport.ReadWorldDepthGrid(const Params:TRenderParams);
{$ifndef OpenGLES}
var PackBuffer,PackAlignment,RowLength,SkipPixels,SkipRows,SwapBytes:GLint;ValidRead:Boolean;
{$endif}
begin
  FGridReady:=False;
  {$ifndef OpenGLES}
  if not OcclusionCulling or (FDepthGridProgram=0) then Exit;
  FGridWidth:=(FWidth+GridBlock-1) div GridBlock;
  FGridHeight:=(FHeight+GridBlock-1) div GridBlock;
  glActiveTexture(GL_TEXTURE0);
  if FDepthGridFbo=0 then begin
    SetLength(FDepthGrid,FGridWidth*FGridHeight);
    glGenTextures(1,@FDepthGridTexture);glBindTexture(GL_TEXTURE_2D,FDepthGridTexture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_R32F,FGridWidth,FGridHeight,0,GL_RED,GL_FLOAT,nil);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glGenFramebuffers(1,@FDepthGridFbo);
    glBindFramebuffer(GL_FRAMEBUFFER,FDepthGridFbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,FDepthGridTexture,0);
    if glCheckFramebufferStatus(GL_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then
      raise Exception.Create('Incomplete parked visibility framebuffer');
  end else glBindFramebuffer(GL_FRAMEBUFFER,FDepthGridFbo);
  glViewport(0,0,FGridWidth,FGridHeight);
  glDisable(GL_DEPTH_TEST);glDisable(GL_BLEND);glDisable(GL_SCISSOR_TEST);glDisable(GL_CULL_FACE);
  glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
  glBindTexture(GL_TEXTURE_2D,FHistory[FHistoryCurrent].Depth);
  glUseProgram(FDepthGridProgram);glBindVertexArray(FVAO);glDrawArrays(GL_TRIANGLES,0,3);
  glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING,@PackBuffer);
  glGetIntegerv(GL_PACK_ALIGNMENT,@PackAlignment);glGetIntegerv(GL_PACK_ROW_LENGTH,@RowLength);
  glGetIntegerv(GL_PACK_SKIP_ROWS,@SkipRows);glGetIntegerv(GL_PACK_SKIP_PIXELS,@SkipPixels);
  glGetIntegerv(GL_PACK_SWAP_BYTES,@SwapBytes);glPixelStorei(GL_PACK_SWAP_BYTES,0);
  glBindBuffer(GL_PIXEL_PACK_BUFFER,0);glPixelStorei(GL_PACK_ALIGNMENT,4);
  glPixelStorei(GL_PACK_ROW_LENGTH,0);glPixelStorei(GL_PACK_SKIP_ROWS,0);glPixelStorei(GL_PACK_SKIP_PIXELS,0);
  glReadPixels(0,0,FGridWidth,FGridHeight,GL_RED,GL_FLOAT,@FDepthGrid[0]);
  ValidRead:=glGetError()=GL_NO_ERROR;
  glBindBuffer(GL_PIXEL_PACK_BUFFER,PackBuffer);glPixelStorei(GL_PACK_ALIGNMENT,PackAlignment);
  glPixelStorei(GL_PACK_ROW_LENGTH,RowLength);glPixelStorei(GL_PACK_SKIP_ROWS,SkipRows);
  glPixelStorei(GL_PACK_SKIP_PIXELS,SkipPixels);
  glPixelStorei(GL_PACK_SWAP_BYTES,SwapBytes);
  if not ValidRead then Exit;
  FGridViewProjection:=Params.RenderingCamera.Projection*Params.RenderingCamera.Matrix;
  FGridSceneValid:=False;FGridReady:=True;
  {$endif}
end;

function TOsmImpostorViewport.GridVisible(const Box:TBox3D;const SceneTransform:TMatrix4;
  Classify:Boolean;out AnyCovered:Boolean):Boolean;
var I,X,Y,X0,Y0,X1,Y1:Integer;P:TVector4;NdcLeft,NdcRight,NdcBottom,NdcTop,Nearest:Single;
  State:TOsmRawGLScope;AllCovered:Boolean;
begin
  Result:=True;AnyCovered:=False;
  if Box.IsEmpty then Exit;
  if FPendingGrid<>nil then begin
    State.Capture(1);
    try ReadWorldDepthGrid(FPendingGrid) finally FPendingGrid:=nil;State.Restore end;
  end;
  if not FGridReady then Exit;
  if not FGridSceneValid or not CompareMem(@FGridScene,@SceneTransform,SizeOf(TMatrix4)) then begin
    FGridScene:=SceneTransform;FGridClip:=FGridViewProjection*SceneTransform;FGridSceneValid:=True;
  end;
  NdcLeft:=1;NdcRight:=-1;NdcBottom:=1;NdcTop:=-1;Nearest:=1;
  for I:=0 to 7 do begin
    P:=FGridClip*Vector4(Box.Data[I and 1].X,
      Box.Data[(I shr 1) and 1].Y,Box.Data[(I shr 2) and 1].Z,1);
    if (P.W<=0) or (P.Z<=-P.W) then Exit;
    P:=P*(1/P.W);
    NdcLeft:=Min(NdcLeft,P.X);NdcRight:=Max(NdcRight,P.X);NdcBottom:=Min(NdcBottom,P.Y);NdcTop:=Max(NdcTop,P.Y);
    Nearest:=Min(Nearest,P.Z);
  end;
  { Include the complete projected box plus a pixel on every edge. A single
    background sample or an uncertain depth leaves the group visible. }
  X0:=EnsureRange(Floor(((Max(-1,NdcLeft)*0.5+0.5)*FWidth-1)/GridBlock),0,FGridWidth-1);
  X1:=EnsureRange(Floor(((Min(1,NdcRight)*0.5+0.5)*FWidth+1)/GridBlock),0,FGridWidth-1);
  Y0:=EnsureRange(Floor(((Max(-1,NdcBottom)*0.5+0.5)*FHeight-1)/GridBlock),0,FGridHeight-1);
  Y1:=EnsureRange(Floor(((Min(1,NdcTop)*0.5+0.5)*FHeight+1)/GridBlock),0,FGridHeight-1);
  Nearest:=0.1+0.9*(Nearest*0.5+0.5)-0.000002;
  AnyCovered:=False;AllCovered:=True;
  for Y:=Y0 to Y1 do
    for X:=X0 to X1 do begin
      if FDepthGrid[Y*FGridWidth+X]>=Nearest then begin
        AllCovered:=False;
        if not Classify then Exit;
      end else AnyCovered:=True;
    end;
  Result:=not AllCovered;
end;

function TOsmImpostorViewport.ParkedGroup(const Group:TStaticOcclusionGroup;const SceneTransform:TMatrix4):Boolean;
var AnyCovered:Boolean;
begin
  if Group.Category<>'parked_vehicle' then Exit(True);
  if FParkingClassified and not Group.IsCluster and not LiveParkedGroup(Group) then Exit(False);
  Result:=GridVisible(Group.Box,SceneTransform,not FParkingClassified,AnyCovered);
  { This choice affects only which pass draws a car. Fully visible parking
    keeps its normal slab refresh rate. A car assigned to the live pass is
    tested against fresh depth on every frame, even after it comes into view. }
  if not FParkingClassified then begin
    if not Result or (AnyCovered and not Group.IsCluster) then
      FHiddenParking.AddOrSetValue(Group.Identity,0)
    else if not Group.IsCluster then FNativeParking.AddOrSetValue(Group.Identity,0);
  end;
  if not Result then Inc(FGridRejectedGroups);
  if Result and not Group.IsCluster then
    Result:=BeyondMultisampledLayer(Group,SceneTransform);
end;

function TOsmImpostorViewport.TrafficShapeVisible(Shape:TShape):Boolean;
var Box:TBox3D;AnyCovered:Boolean;
begin
  Box:=Shape.BoundingBox;
  Result:=FTrafficFrustum.Box3DCollisionPossibleSimple(Box);
  if Result then begin
    Result:=GridVisible(Box,FTrafficTransform,False,AnyCovered);
    if not Result then Inc(FTrafficRejected);
  end;
end;

procedure TOsmImpostorViewport.DrawLiveWorld(const Params:TRenderParams);
var Traffic:TCastleScene;OldVisible:Boolean;
begin
  Traffic:=nil;
  if (OcclusionCulling or FGridReady) and (FExtraReflectionRoot is TCastleScene) then begin
    Traffic:=TCastleScene(FExtraReflectionRoot);
    if not Traffic.Visible or not Traffic.HasWorldTransform or not Traffic.ShapeFrustumCulling or
       (Traffic.DistanceCulling>0) or Assigned(Traffic.InternalVisibilityTest) then Traffic:=nil;
  end;
  if Traffic<>nil then begin
    FTrafficTransform:=Traffic.WorldTransform;
    FTrafficFrustum:=Params.RenderingCamera.Frustum.TransformByInverse(FTrafficTransform);
    if not FGridReady then FPendingGrid:=Params;
    Traffic.InternalVisibilityTest:=@TrafficShapeVisible;
  end;
  OldVisible:=FWorld.Visible;FWorld.Visible:=False;
  try RenderBaseScene(Params)
  finally
    FWorld.Visible:=OldVisible;
    if Traffic<>nil then Traffic.InternalVisibilityTest:=nil;
    FPendingGrid:=nil;
  end;
end;

procedure TOsmImpostorViewport.DrawParked(const Params:TRenderParams);
var SavedSelfOnly:Boolean;Rejected:QWord;
begin
  SavedSelfOnly:=Params.InternalRenderSelfOnly;
  Params.InternalRenderSelfOnly:=True;
  FCollector.ShapeFilter:=@ParkedShape;
  FCollector.WholeObjectFilter:=@ParkedGroup;
  FCollector.WholeObjectCategory:='parked_vehicle';
  FCollector.WholeObjectHandlesShapeFilter:=True;
  FGridReady:=False;
  if OcclusionCulling then FPendingGrid:=Params;
  Rejected:=OcclusionGroupRejectedShapes;
  try
    FRenderer.OcclusionCulling:=OcclusionCulling;
    DrawTransforms(Params,nil,FParkedScenes);
    if not FParkingClassified then FParkingChanged:=True;
    Inc(FParkedPasses);
    Inc(FParkedRejectedShapes,OcclusionGroupRejectedShapes-Rejected);
  finally
    FCollector.ShapeFilter:=nil;
    FCollector.WholeObjectFilter:=nil;
    FCollector.WholeObjectCategory:='';
    FCollector.WholeObjectHandlesShapeFilter:=False;
    FPendingGrid:=nil;
    Params.InternalRenderSelfOnly:=SavedSelfOnly;
  end;
end;

procedure TOsmImpostorViewport.DrawTransforms(const Params:TRenderParams;
  One:TCastleTransform;Many:TCastleTransformList);
var SavedCollector,SavedRenderer:TObject;SavedTransform:PTransformation;
    SavedFrustum:PFrustum;SavedVolumes:Boolean;T:TTransformation;Frustum:TFrustum;
    Pass:TRenderOnePassParams;I,Count:Integer;Node:TCastleTransform;Collector:TShapesCollector;
    ActorStart:TTimerResult;
begin
  if Many=FScreenRiders then ActorStart:=Timer;
  SavedCollector:=Params.Collector;SavedRenderer:=Params.RendererToPrepareShapes;
  SavedTransform:=Params.Transformation;SavedFrustum:=Params.Frustum;
  SavedVolumes:=Params.UsingShadowVolumes;
  try
    Collector:=FCollector;
    if Many=FScreenRiders then Collector:=FRiderCollector;
    Params.UsingShadowVolumes:=False;
    if (Collector<>FRiderCollector) or not FRidersCollected then begin
      Collector.Clear;Params.Collector:=Collector;Params.RendererToPrepareShapes:=FRenderer.Renderer;
      Count:=1;if Many<>nil then Count:=Many.Count;
      for I:=0 to Count-1 do begin
        Node:=One;if Many<>nil then Node:=Many[I];
        if (Node=nil) or not Node.ExistsInRoot or not Node.HasWorldTransform then Continue;
        T.Init;if Node.Parent<>nil then T.MultiplyMatrix(Node.Parent.WorldTransform);
        Frustum:=Params.RenderingCamera.Frustum.TransformByInverse(T.Transform);
        Params.Transformation:=@T;Params.Frustum:=@Frustum;
        Node.Render(Params);
      end;
      if Collector=FRiderCollector then FRidersCollected:=True;
    end;
    { Renderers read collected world transforms. Params must describe the
      caller's view equally on the first and the reused traversal. }
    Params.Collector:=Collector;
    Params.RendererToPrepareShapes:=FRenderer.Renderer;
    Params.Transformation:=SavedTransform;Params.Frustum:=SavedFrustum;
    Pass.Init;Pass.UsingBlending:=False;
    FFiltered.Clear;FFiltered.AddFiltered(Collector,[False],[False,True]);
    {$ifndef OpenGLES}
    if FUseActorDepth and (Collector=FRiderCollector) and RtxScreenCapturing then begin
      FRenderer.Renderer.CameraDepthOnly:=True;
      try
        FRenderer.Render(FFiltered,Params,Pass);
      finally
        FRenderer.Renderer.CameraDepthOnly:=False;
      end;
    end else
    {$endif}
      FRenderer.Render(FFiltered,Params,Pass);
    { Reflection capture stores a surface normal and its own depth. Blending
      glass into the body normal creates invalid rays and uses the depth of
      the body behind it. The ordinary colour pass retains authoring alpha. }
    Pass.UsingBlending:=not RtxReflectionCaptureActive;
    if RtxReflectionCaptureActive then begin
      RenderContext.BlendingDisable;RenderContext.DepthBufferUpdate:=True;
      glDisable(GL_BLEND);glDepthMask(GL_TRUE);
    end;
    FFiltered.Clear;FFiltered.AddFiltered(Collector,[True],[False,True]);
    { The depth target already contains the world's depth. Blended world
      surfaces do not write it. Submit them once with live rider colour,
      retaining their common back-to-front order with gates and markers. }
    if (Many=FScreenRiders) and not RtxScreenCapturing then
      FFiltered.AddFiltered(FDeferredBlending,[True],[False,True]);
    FRenderer.Render(FFiltered,Params,Pass);
    { CPU submission time including collection. One pair of timers per
      pass, independent of fine profiling and without a GPU fence. }
    if Many=FScreenRiders then
      if RtxScreenCapturing then FActorDepthSeconds:=FActorDepthSeconds+TimerSeconds(Timer,ActorStart)
      else FActorColorSeconds:=FActorColorSeconds+TimerSeconds(Timer,ActorStart);
  finally
    Params.Collector:=SavedCollector;Params.RendererToPrepareShapes:=SavedRenderer;
    Params.Transformation:=SavedTransform;Params.Frustum:=SavedFrustum;
    Params.UsingShadowVolumes:=SavedVolumes;
  end;
end;

function TOsmImpostorViewport.ReflectionShape(const Shape:TShape):Boolean;
begin Result:=IsRtxReflector(Shape);end;
function TOsmImpostorViewport.HasReflectionCandidates(const Params:TRenderParams):Boolean;
var I:Integer;
  function VisibleActor(Actor:TCastleTransform):Boolean;
  var B:TBox3D;
  begin
    Result:=False;
    if (Actor=nil)or(Actor=FWorld)then Exit;
    if not Actor.ExistsInRoot or not Actor.Visible then Exit;
    if not Actor.HasWorldTransform then Exit(True);
    B:=Actor.WorldBoundingBox;
    Result:=B.IsEmpty or Params.RenderingCamera.Frustum.Box3DCollisionPossibleSimple(B);
  end;
begin
  { Opaque colour already contains *all* potential receivers, including
    bicycles that are not on the previous capture list. Only enumerate
    actors if this frame may actually use them. A cold fallback has to
    collect first, as its coarse test uses the current actor bounds. }
  if FUseReflectionPreflight and FReceiverVisibility.Enabled then
    if not FReceiverVisibility.ShouldTrace then Exit(False);
  if Assigned(FCollectReflectionActors) then begin
    FCollectReflectionActors(Self);
    Inc(FActorCollections);
  end;
  if not FUseReflectionPreflight or FReceiverVisibility.Enabled then Exit(True);
  Result:=FReflectionCandidates.HasCandidates(FWorld,Params.RenderingCamera.Frustum);
  if Result then Exit;
  { Moving models change their shape transforms every frame. Their root is
    explicitly registered as a receiver: use current aggregate bounds instead
    of rebuilding the static world's per-shape material candidate cache. }
  if VisibleActor(FExtraReflectionRoot) then Exit(True);
  for I:=0 to FReflectionActors.Count-1 do
    if VisibleActor(FReflectionActors[I])then Exit(True);
end;
procedure TOsmImpostorViewport.DrawReflectors(const Params:TRenderParams);
begin
  if FMeasuring then FStageTimers[8].BeginSample;
  FCollector.ShapeFilter:=@ReflectionShape;
  FRenderer.OcclusionCulling:=False;
  try
    if FWorld<>nil then DrawWorld(Params);
    if (FExtraReflectionRoot<>nil)and(FExtraReflectionRoot<>FWorld) then
      DrawTransforms(Params,FExtraReflectionRoot);
    if FReflectionActors.Count>0 then DrawTransforms(Params,nil,FReflectionActors);
  finally FCollector.ShapeFilter:=nil;
    if FMeasuring then FStageTimers[8].EndSample;end;
end;

function TOsmImpostorViewport.TryCurrentFrustum(out Value:TFrustum):Boolean;
var P:TProjection;Rect:TRectangle;
begin
  Value:=Default(TFrustum);Rect:=RenderRect.Round;
  Result:=(Camera<>nil)and(Rect.Width>0)and(Rect.Height>0);
  if not Result then Exit;
  P:=CalculateProjection;
  {$ifdef FPC}{$warnings off}
  if Assigned(OnProjection)then OnProjection(P);
  {$warnings on}{$endif}
  P.PerspectiveAnglesRad.Y:=P.PerspectiveAnglesRad.Y*InternalDistortFieldOfViewY;
  Value.Init(P.Matrix(InternalDistortViewAspect*Rect.Width/Rect.Height),Camera.Matrix);
end;

procedure TOsmImpostorViewport.LayerRange(Index:Integer;const P:TMatrix4;out N,F:Single);
begin
  case Index of
    0:begin N:=Max(0.01,P.Data[3,2]/(P.Data[2,2]-1));F:=LiveDistance*1.05 end;
    1:begin N:=FDetail*0.95;F:=FNear*1.05 end;
    2:begin N:=FNear*0.95;F:=FMiddle*1.05 end;
    3:begin N:=FMiddle*0.95;F:=FFar*1.05 end;
    else begin N:=FFar*0.95;F:=1000000 end;
  end;
end;

procedure TOsmImpostorViewport.CaptureLayer(Index:Integer;const Params:TRenderParams;
  const BaseProjection:TMatrix4);
var P:TMatrix4;N,F,ScaleX,ScaleY:Single;SavedCamera:TRenderingCamera;SavedRtxView:TVector4;SavedScreenEmission:Boolean;
begin
  SavedScreenEmission:=RenderContext.ScreenEmissionTarget;
  P:=BaseProjection;LayerRange(Index,P,N,F);
  FLayers[Index].ShadowValid:=False;
  P.Data[2,2]:=-(F+N)/(F-N);P.Data[3,2]:=-2*F*N/(F-N);
  if Index>0 then begin P.Data[0,0]:=P.Data[0,0]/FOverscanX;P.Data[1,1]:=P.Data[1,1]/FOverscanY end;
  SavedCamera:=Params.RenderingCamera;
  FCaptureCamera.Assign(SavedCamera);FCaptureCamera.Projection:=P;
  { CGE Assign intentionally does not copy Camera/View. Both are required by
    distance-dependent materials, raw vegetation, and cache validity checks. }
  FCaptureCamera.View:=SavedCamera.View;FCaptureCamera.Camera:=SavedCamera.Camera;
  FCaptureCamera.Frustum.Init(P,FCaptureCamera.Matrix);
  Params.RenderingCamera:=FCaptureCamera;
  SavedRtxView:=RtxMaterialViewport;
  if FMeasuring then FStageTimers[Index].BeginSample;
  try
    RenderContext.ScreenEmissionTarget:=False; { Cached layers use alpha for ordinary coverage. }
    if (Index=0) and (FNearFbo<>0) then glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FNearFbo)
    else glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FLayers[Index].Fbo);
    RenderContext.Viewport:=Rectangle(0,0,FLayers[Index].Width,FLayers[Index].Height);
    { Captures use another resolution and overscan, but the same camera eye.
      Sample the reflection of the matching ray, not the same framebuffer pixel. }
    ScaleX:=1;ScaleY:=1;
    if Index>0 then begin ScaleX:=FOverscanX;ScaleY:=FOverscanY end;
    SetRtxMaterialViewport(Vector4(FLayers[Index].Width*(1-1/ScaleX)*0.5,
      FLayers[Index].Height*(1-1/ScaleY)*0.5,FLayers[Index].Width/ScaleX,FLayers[Index].Height/ScaleY));
    RenderContext.ProjectionMatrix:=P;RenderContext.DepthRange:=drFar;
    RenderContext.DepthBufferUpdate:=True;
    glClearColor(0,0,0,0);glClearDepth(1);glClear(GL_COLOR_BUFFER_BIT or GL_DEPTH_BUFFER_BIT);
    FRenderer.OcclusionCulling:=(Index=0) and OcclusionCulling;
    if FParkedScenes.Count>0 then begin
      FCollector.ShapeFilter:=@SlabShape;FCollector.WholeObjectFilter:=@SlabGroup;
      FCollector.WholeObjectHandlesShapeFilter:=True;
    end;
    try DrawWorld(Params) finally
      FCollector.ShapeFilter:=nil;FCollector.WholeObjectFilter:=nil;
      FCollector.WholeObjectHandlesShapeFilter:=False;
    end;
    if (Index=0) and (FNearFbo<>0) then begin
      glBindFramebuffer(GL_READ_FRAMEBUFFER,FNearFbo);
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FLayers[0].Fbo);
      glBlitFramebuffer(0,0,FWidth,FHeight,0,0,FWidth,FHeight,
        GL_COLOR_BUFFER_BIT or GL_DEPTH_BUFFER_BIT,GL_NEAREST);
    end;
    with FLayers[Index]do begin
      SourceProjection:=BaseProjection;
      Projection:=P;if not P.TryInverse(InverseProjection) then raise Exception.Create('Singular projection');
      View:=FCaptureCamera.Matrix;
      FCaptureCamera.InverseMatrixNeeded;InverseView:=FCaptureCamera.InverseMatrix;
      Position:=FCaptureCamera.View.Translation;Direction:=FCaptureCamera.View.Direction;Up:=FCaptureCamera.View.Up;
      Captured:=Timer;Valid:=True;Inc(Captures);
    end;
  finally
    RenderContext.ScreenEmissionTarget:=SavedScreenEmission;
    if FMeasuring then FStageTimers[Index].EndSample;
    Params.RenderingCamera:=SavedCamera;
    SetRtxMaterialViewport(SavedRtxView);
  end;
end;

procedure TOsmImpostorViewport.Composite(const Current:TRenderingCamera;
  const AProjection:TMatrix4;WriteReuse:Boolean);
var InvP,HistoryClip:TMatrix4;
    Projections,InverseProjections,ToCache,FromCache:array[0..5]of TMatrix4;
    I,J:Integer;NoParallax:array[0..3]of GLint;SameEye,SameView:Boolean;
begin
  FillChar(NoParallax,SizeOf(NoParallax),0);
  if FMeasuring then FStageTimers[5].BeginSample;
  AProjection.TryInverse(InvP);Current.InverseMatrixNeeded;
  for I:=0 to High(FLayers) do begin
    Projections[I]:=FLayers[I].Projection;
    InverseProjections[I]:=FLayers[I].InverseProjection;
    ToCache[I]:=FLayers[I].View*Current.InverseMatrix;
    FromCache[I]:=Current.Matrix*FLayers[I].InverseView;
    SameEye:=TVector3.PerfectlyEquals(FLayers[I].Position,Current.View.Translation);
    SameView:=SameEye and TVector3.PerfectlyEquals(FLayers[I].Direction,Current.View.Direction) and
      TVector3.PerfectlyEquals(FLayers[I].Up,Current.View.Up);
    { Exactly equal eyes have no translational parallax. Explicit zero avoids
      cancellation from multiplying large world translations. This correction
      is shared by generic and specialized A/B paths, including depth/reuse. }
    if SameEye then for J:=0 to 2 do begin ToCache[I].Data[3,J]:=0;FromCache[I].Data[3,J]:=0 end;
    if (I>0) and CompareMem(@FLayers[I].SourceProjection,@AProjection,SizeOf(TMatrix4)) then begin
      if SameView and FStaticEyeFast then begin NoParallax[I-1]:=1;Inc(FStaticEyeLayers) end
      else if SameEye and not SameView and FRotationEyeFast then begin NoParallax[I-1]:=2;Inc(FRotationEyeLayers) end;
    end;
    glActiveTexture(GL_TEXTURE0+I*2);glBindTexture(GL_TEXTURE_2D,FLayers[I].Color);
    glActiveTexture(GL_TEXTURE0+I*2+1);glBindTexture(GL_TEXTURE_2D,FLayers[I].Depth);
  end;
  if WriteReuse then for I:=1 to High(FLayers) do begin
    glActiveTexture(GL_TEXTURE0+9+I);glBindTexture(GL_TEXTURE_2D,FLayers[I].Shadow);
  end;
  with FHistory[FHistoryRead] do begin
    Projections[5]:=Projection;InverseProjections[5]:=InverseProjection;
    ToCache[5]:=View*Current.InverseMatrix;
    FromCache[5]:=Current.Matrix*InverseView;
    glActiveTexture(GL_TEXTURE14);glBindTexture(GL_TEXTURE_2D,Color);
    glActiveTexture(GL_TEXTURE15);glBindTexture(GL_TEXTURE_2D,Depth);
  end;
  glUniformMatrix4fv(FUniforms[0],1,GL_FALSE,@InvP.Data[0,0]);
  glUniformMatrix4fv(FUniforms[1],Length(Projections),GL_FALSE,@Projections[0].Data[0,0]);
  glUniformMatrix4fv(FUniforms[2],Length(Projections),GL_FALSE,@InverseProjections[0].Data[0,0]);
  glUniformMatrix4fv(FUniforms[3],Length(Projections),GL_FALSE,@ToCache[0].Data[0,0]);
  glUniformMatrix4fv(FUniforms[4],Length(Projections),GL_FALSE,@FromCache[0].Data[0,0]);
  glUniformMatrix4fv(FUniforms[5],1,GL_FALSE,@AProjection.Data[0,0]);
  glUniform1f(FUniforms[6],LiveDistance*0.9);
  glUniform1i(FUniforms[7],Ord(FDetailLayer));
  glUniform1i(FUniforms[8],Ord(WriteReuse));
  glUniform4i(FUniforms[9],Ord(FLayers[1].ShadowValid),Ord(FLayers[2].ShadowValid),
    Ord(FLayers[3].ShadowValid),Ord(FLayers[4].ShadowValid));
  glUniform1i(FUniforms[10],Ord(FHistoryUsable));
  glUniform1f(FUniforms[11],FHistoryStep);
  glUniform4f(FUniforms[12],LiveDistance,FNear,FMiddle,FFar);
  { Far layers refresh less often: keep their missing pixels through two
    refresh opportunities, rather than exposing sky again after one frame. }
  glUniform4f(FUniforms[13],Max(0.35,2*FPeriods[FirstCachedLayer]+0.2),
    Max(0.35,2*FPeriods[2]+0.2),Max(0.35,2*FPeriods[3]+0.2),Max(0.35,2*FPeriods[4]+0.2));
  with FHistory[FHistoryRead] do
    HistoryClip:=Projection*(View*Current.InverseMatrix);
  glUniformMatrix4fv(FUniforms[14],1,GL_FALSE,@HistoryClip.Data[0,0]);
  glUniform4iv(FUniforms[15],1,@NoParallax[0]);glUniform1i(FUniforms[16],Ord(FSlabReject));
  glDrawArrays(GL_TRIANGLES,0,3);
  if FMeasuring then FStageTimers[5].EndSample;
end;

procedure TOsmImpostorViewport.ConfigureReuseTarget(Enabled:Boolean);
const Buffers:array[0..1]of GLenum=(GL_COLOR_ATTACHMENT0,GL_COLOR_ATTACHMENT1);
var I:Integer;
begin
  { Keep the depth of the surface that owned the shadow. Live parked geometry
    can replace this surface after composition. }
  if Enabled and(FReuseTexture=0) then begin
    glActiveTexture(GL_TEXTURE0);
    glGenTextures(1,@FReuseTexture);glBindTexture(GL_TEXTURE_2D,FReuseTexture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RG32F,FWidth,FHeight,0,GL_RG,GL_FLOAT,nil);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
    for I:=0 to High(FHistory) do begin
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FHistory[I].Fbo);
      glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT1,GL_TEXTURE_2D,FReuseTexture,0);
      if glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then
        raise Exception.Create('Incomplete world history/reuse framebuffer');
    end;
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FHistory[FHistoryCurrent].Fbo);
  end;
  if FHistoryReuse[FHistoryCurrent]=Enabled then Exit;
  if Enabled then glDrawBuffers(Length(Buffers),@Buffers[0])
  else glDrawBuffer(GL_COLOR_ATTACHMENT0);
  FHistoryReuse[FHistoryCurrent]:=Enabled;
end;

procedure TOsmImpostorViewport.PresentHistory(ReusePass:Boolean);
var Clip:TMatrix4;Boundary:TVector4;
begin
  glUseProgram(FPresentProgram);glBindVertexArray(FVAO);
  glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,FHistory[FHistoryCurrent].Color);
  glActiveTexture(GL_TEXTURE1);glBindTexture(GL_TEXTURE_2D,FHistory[FHistoryCurrent].Depth);
  if ReusePass then begin
    glActiveTexture(GL_TEXTURE2);glBindTexture(GL_TEXTURE_2D,FReuseTexture);
    { Scene/sun revision may change inside RenderScreenShadows, after colour
      was resolved. Keep its exact depth but trace every receiver this frame. }
    glUniform1i(FPresentReuseValid,Ord(FReuseRevision=FRtx.ScreenRevision));
  end else if FHistoryUsable then begin
    with FHistory[FHistoryCurrent] do begin
      Clip:=FHistory[FHistoryRead].Projection*(FHistory[FHistoryRead].View*InverseView)*InverseProjection;
      Boundary:=Projection*Vector4(0,0,-LiveDistance,1);
    end;
    glUniformMatrix4fv(FEdgeClip,1,GL_FALSE,@Clip.Data[0,0]);
    glUniform1f(FEdgeMinDepth,0.1+0.9*(Boundary.Z/Boundary.W*0.5+0.5));
    glActiveTexture(GL_TEXTURE3);glBindTexture(GL_TEXTURE_2D,FHistory[FHistoryRead].Depth);
  end else glUniform1f(FEdgeMinDepth,1);
  glUniform1i(FPresentReuse,Ord(ReusePass));
  if FMeasuring then FStageTimers[5].BeginSample;
  glDrawArrays(GL_TRIANGLES,0,3);
  if FMeasuring then FStageTimers[5].EndSample;
end;

procedure TOsmImpostorViewport.BakeShadow(const Params:TRenderParams);
var State:TOsmRawGLScope;ToScreen:TMatrix4;
begin
  if not FRtxCache or not FFrameCacheUsed or (FShadowCapture<1)or(FRtx=nil)or
    not FRtx.ScreenReuseActive or (RtxScreenTexture=0) then Exit;
  State.Capture(4);
  try
    PreparePrograms;
    with FLayers[FShadowCapture] do begin
      if Shadow=0 then begin
        glGenTextures(1,@Shadow);glBindTexture(GL_TEXTURE_2D,Shadow);
        glTexImage2D(GL_TEXTURE_2D,0,GL_RG16F,Width,Height,0,GL_RG,GL_FLOAT,nil);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
      end;
      if ShadowFbo=0 then begin
        glGenFramebuffers(1,@ShadowFbo);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,ShadowFbo);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,Shadow,0);
        if glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER)<>GL_FRAMEBUFFER_COMPLETE then
          raise Exception.Create('Incomplete cached RTX visibility framebuffer');
      end else glBindFramebuffer(GL_DRAW_FRAMEBUFFER,ShadowFbo);
      glViewport(0,0,Width,Height);
      glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,Depth);
      ToScreen:=Params.RenderingCamera.Projection*InverseProjection;
    end;
    glActiveTexture(GL_TEXTURE1);glBindTexture(GL_TEXTURE_2D,FRtx.ScreenImage(0));
    glActiveTexture(GL_TEXTURE2);glBindTexture(GL_TEXTURE_2D,RtxScreenTexture);
    glActiveTexture(GL_TEXTURE3);glBindTexture(GL_TEXTURE_2D,FRtx.ScreenImage(2));
    glUseProgram(FShadowProgram);glBindVertexArray(FVAO);
    glUniform2f(FShadowOverscan,FOverscanX,FOverscanY);
    glUniformMatrix4fv(FShadowToScreen,1,GL_FALSE,@ToScreen.Data[0,0]);
    glDisable(GL_DEPTH_TEST);glDisable(GL_CULL_FACE);glDisable(GL_BLEND);glDisable(GL_SCISSOR_TEST);
    glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);glDrawArrays(GL_TRIANGLES,0,3);
    FLayers[FShadowCapture].ShadowValid:=True;Inc(FShadowBakes);
  finally
    State.Restore;
  end;
end;

procedure TOsmImpostorViewport.DrawCachedWorld(const Params:TRenderParams;UpdateLayers,HistoryOnly:Boolean);
var State:TOsmRawGLScope;OldFbo:GLint;
    OldView:TRectangle;OldProjection:TMatrix4;OldRange:TDepthRange;
    I,Best,TextureCount:Integer;W,H:Integer;Age,Score,BestScore:Double;NearM,FarM:Single;
    Ready,ReusePass,WriteReuse:Boolean;Now:TTimerResult;P,D,U:TVector3;

begin
  OldView:=RenderContext.Viewport;OldProjection:=RenderContext.ProjectionMatrix;
  OldRange:=RenderContext.DepthRange;
  W:=OldView.Width;H:=OldView.Height;
  if (W<1)or(H<1)or(Abs(OldProjection.Data[2,3]+1)>0.001)then begin
    if UpdateLayers and(FRtx<>nil)then FRtx.RenderReflections(Params,@DrawReflectors);
    if UpdateLayers then PrepareFrameDepth;
    RenderBaseScene(Params);Exit
  end;
  if UpdateLayers then TextureCount:=16 else TextureCount:=3;
  if UpdateLayers then begin
    FParkedMainView:=Params.RenderingCamera.Matrix;FParkedNearLimit:=LiveDistance*1.05;
    FParkedLocalViewValid:=False;
  end;
  State.Capture(TextureCount);OldFbo:=State.DrawFbo;
  ReusePass:=not UpdateLayers and FRtxCache and (FRtx<>nil) and FRtx.ScreenReady;
  try
    if UpdateLayers then begin
    EnsureResources(W,H);
    { Only the projection's stable X/Y terms are checked: near/far may follow scene bounds. }
    if (Abs(FBaseProjection.Data[0,0]-OldProjection.Data[0,0])>0.0001)or
       (Abs(FBaseProjection.Data[1,1]-OldProjection.Data[1,1])>0.0001)then Invalidate;
    FBaseProjection:=OldProjection;
    P:=Params.RenderingCamera.View.Translation;D:=Params.RenderingCamera.View.Direction;U:=Params.RenderingCamera.View.Up;
    FHistoryRead:=FHistoryCurrent;
    with FHistory[FHistoryRead] do begin
      FHistoryStep:=Max(0,TimerSeconds(Timer,Captured));
      FHistoryUsable:=Valid and(FHistoryStep<0.35)and
        ((P-Position).Length<5)and(TVector3.DotProduct(D,Direction)>0.98)and
        (TVector3.DotProduct(U,Up)>0.98);
    end;
    Now:=Timer;Best:=-1;BestScore:=0;
    for I:=FirstCachedLayer to High(FLayers) do begin
      case I of 1:NearM:=FDetail;2:NearM:=FNear;3:NearM:=FMiddle;else NearM:=FFar end;
      if FLayers[I].Valid then begin
        { Depth cannot reveal geometry hidden behind a tree in the old image.
          Limit altitude parallax to one display pixel, instead of waiting for
          a period or the old 1.2%-of-distance threshold (many screen pixels).
          Fast vertical flights use a fresh slab / live fallback. }
        if Abs(P.Y-FLayers[I].Position.Y)*H*Abs(OldProjection.Data[1,1])>
          2*NearM then begin
          FLayers[I].Valid:=False;Inc(FLayers[I].VerticalInvalidations);
        end else if (P-FLayers[I].Position).Length>NearM*0.012 then begin
          FLayers[I].Valid:=False;Inc(FLayers[I].TranslationInvalidations);
        end else if (TVector3.DotProduct(D,FLayers[I].Direction)<0.998)or
          (TVector3.DotProduct(U,FLayers[I].Up)<0.998)then begin
          FLayers[I].Valid:=False;Inc(FLayers[I].RotationInvalidations);
        end;
      end;
      if not FLayers[I].Valid then Score:=1000-I
      else begin Age:=TimerSeconds(Now,FLayers[I].Captured);Score:=Age/FPeriods[I] end;
      if Score>Max(1,BestScore)then begin Best:=I;BestScore:=Score end;
    end;
    { Reflections are already in cached colour. Trace the live range and the
      selected update only. During warmup/fallback the full world is live. }
    Ready:=True;for I:=FirstCachedLayer to High(FLayers) do
      if (I<>Best)and not FLayers[I].Valid then Ready:=False;
    if FRtx<>nil then begin
      FRtx.ReflectionRanges:=TVector3.Zero;
      if FRtxCache and Ready then begin
        NearM:=1000001;FarM:=0;
        if Best>=0 then LayerRange(Best,OldProjection,NearM,FarM);
        FRtx.ReflectionRanges:=Vector3(LiveDistance*1.05,NearM,FarM);
      end;
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER,OldFbo);
      FRtx.RenderReflections(Params,@DrawReflectors);
    end;
    glDisable(GL_SCISSOR_TEST);
    { At most one expensive far update per frame, including initial warmup. }
    if Best>=0 then begin
      if FLayers[Best].Valid then Inc(FLayers[Best].PeriodCaptures);
      CaptureLayer(Best,Params,OldProjection);
    end;
    Ready:=True;for I:=FirstCachedLayer to High(FLayers) do Ready:=Ready and FLayers[I].Valid;
    if Ready then begin CaptureLayer(0,Params,OldProjection);FShadowCapture:=Best end;
    end else begin
      { Copy the resolved world depth and shadow ownership from this frame.
        There is no second layer search, and colour/depth cannot diverge. }
      Ready:=FFrameCacheUsed;
      glDisable(GL_SCISSOR_TEST);
    end;
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER,OldFbo);
    RenderContext.Viewport:=OldView;RenderContext.ProjectionMatrix:=OldProjection;
    RenderContext.DepthRange:=OldRange;
    if State.Scissor<>GL_FALSE then glEnable(GL_SCISSOR_TEST);
    if Ready then begin
      if UpdateLayers then FFrameCacheUsed:=True else Inc(FDepthReuseFrames);
      glUseProgram(FProgram);glBindVertexArray(FVAO);
      { Resolved MSAA edges contain premultiplied coverage. Composite them
        over the live sky instead of introducing a black outline. }
      glEnable(GL_BLEND);glBlendEquationSeparate(GL_FUNC_ADD,GL_FUNC_ADD);
      glBlendFuncSeparate(GL_ONE,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
      if ReusePass then begin
        glDisable(GL_BLEND);glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
        FRtx.ScreenReuseActive:=True;
      end;
      glDisable(GL_CULL_FACE);glEnable(GL_DEPTH_TEST);
      glDepthFunc(GL_LEQUAL);glDepthMask(GL_TRUE);
      if UpdateLayers then begin
        { Keep only world colour/depth. Never copy the main framebuffer: it
          includes riders, sky, panels and possibly already-applied shadows. }
        FHistoryCurrent:=1-FHistoryRead;
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FHistory[FHistoryCurrent].Fbo);
        WriteReuse:=FRtxCache and(FRtx<>nil)and FRtx.ScreenReady;
        ConfigureReuseTarget(WriteReuse);
        glViewport(0,0,W,H);glDisable(GL_SCISSOR_TEST);glDisable(GL_BLEND);
        glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
        glClearColor(0,0,0,0);glClearDepth(1);glClear(GL_COLOR_BUFFER_BIT or GL_DEPTH_BUFFER_BIT);
        Composite(Params.RenderingCamera,OldProjection,WriteReuse);
        if FRtx<>nil then FReuseRevision:=FRtx.ScreenRevision;
        if FParkedScenes.Count>0 then begin
          { Parking sees the complete, current world depth. A hill or a building
            in a different slab can now hide the entire car before submission. }
          State.Restore;
          glBindFramebuffer(GL_DRAW_FRAMEBUFFER,FHistory[FHistoryCurrent].Fbo);
          ConfigureReuseTarget(False);
          RenderContext.Viewport:=Rectangle(0,0,W,H);
          RenderContext.DepthRange:=drFar;
          RenderContext.DepthTest:=True;
          RenderContext.DepthBufferUpdate:=True;
          glDisable(GL_SCISSOR_TEST);
          DrawParked(Params);
          glDisable(GL_CULL_FACE);glEnable(GL_DEPTH_TEST);
          glDepthFunc(GL_LEQUAL);glDepthMask(GL_TRUE);
          glBlendEquationSeparate(GL_FUNC_ADD,GL_FUNC_ADD);
          glBlendFuncSeparate(GL_ONE,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
        end;
        with FHistory[FHistoryCurrent] do begin
          Position:=P;Direction:=D;Up:=U;Captured:=Timer;Valid:=True;
          Projection:=OldProjection;View:=Params.RenderingCamera.Matrix;
          Projection.TryInverse(InverseProjection);InverseView:=Params.RenderingCamera.InverseMatrix;
        end;
        Inc(FHistoryFrames);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER,OldFbo);
        glViewport(OldView.Left,OldView.Bottom,W,H);
        if State.Scissor<>GL_FALSE then glEnable(GL_SCISSOR_TEST);
        glColorMask(State.ColorMask[0],State.ColorMask[1],State.ColorMask[2],State.ColorMask[3]);
        glEnable(GL_BLEND);
        PresentHistory;
      end else PresentHistory(ReusePass);
      { Restore raw bindings before CGE uses its own state cache. }
      State.Restore;
      if not HistoryOnly then DrawLiveWorld(Params);
    end else begin
      if UpdateLayers then begin
        Inc(FFallbacks);
        FHistory[0].Valid:=False;FHistory[1].Valid:=False;FHistoryUsable:=False;
      end;
      { A cut or moving eye may leave several slabs unready. This is the
        ordinary full-camera colour pass and owns its own visibility view. }
      State.Restore;
      if UpdateLayers then PrepareFrameDepth;
      RenderBaseScene(Params);
    end;
    if UpdateLayers then Inc(FFrames);
  finally
    State.Restore;
  end;
end;

procedure TOsmImpostorViewport.PrepareFrameDepth;
begin
  if FFreshDepthReady or not RtxScreenExclusive or not FUseFreshDepth or FForceDepthRedraw or
     (FRtx=nil) or not FRtx.ScreenReady then Exit;
  if not FContextHooked then begin
    ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);FContextHooked:=True;
  end;
  try FFreshDepthReady:=FFreshDepth.Prepare;
  except
    on E:EShaderPreparationRequired do raise;
    on E:Exception do begin FFreshDepthReady:=False;WritelnWarning('World depth reuse',E.Message) end;
  end;
end;

procedure TOsmImpostorViewport.DrawScreenDepth(const Params:TRenderParams);
var SavedOcclusion:Boolean;I:Integer;
begin
  if FMeasuring then FStageTimers[7].BeginSample;
  if (FRtx<>nil)and(FShadowRevision<>FRtx.ScreenRevision)then begin
    FShadowRevision:=FRtx.ScreenRevision;
    for I:=1 to High(FLayers)do FLayers[I].ShadowValid:=False;
  end;
  { Never let the extra depth pass age/reuse visibility queries. }
  SavedOcclusion:=OcclusionCulling;OcclusionCulling:=False;
  SyncScreenShadowReceivers;
  try
    if FFrameCacheUsed and FFreshDepthReady then begin
      { Keep the cached shadow owner from world composition. Final colour
        already contains live traffic depth; only the deferred riders need
        their geometry submitted to the RTX depth target. }
      DrawCachedWorld(Params,False,True);
      if FFreshDepth.CopyToCurrent then begin
        FRenderer.OcclusionCulling:=False;
        DrawTransforms(Params,nil,FScreenRiders);
      end else DrawCachedWorld(Params,False);
    end else if FFrameCacheUsed then DrawCachedWorld(Params,False)
    else if FFreshDepthReady and FFreshDepth.CopyToCurrent then begin
      FRenderer.OcclusionCulling:=False;
      { World color already produced depth, including water and alpha-cutouts.
        Only actors excluded from that pass need new geometry here. Blended
        world events retain their original no-depth-write policy. }
      DrawTransforms(Params,nil,FScreenRiders);
    end else RenderBaseScene(Params);
  finally OcclusionCulling:=SavedOcclusion;
    if FMeasuring then FStageTimers[7].EndSample;end;
end;

procedure TOsmImpostorViewport.DrawScreenForeground(const Params:TRenderParams);
var Pass:TRenderOnePassParams;
begin
  FRenderer.OcclusionCulling:=OcclusionCulling;
  if FScreenRiders.Count=0 then begin
    { The deferred collector already contains just blended world shapes.
      Draw them directly, with the same back-to-front sort as the combined
      actor pass. No actor traversal or copy is needed in this case. }
    Pass.Init;
    Pass.UsingBlending:=True;
    FRenderer.Render(FDeferredBlending,Params,Pass);
    Exit;
  end;
  SetRiderScreenSun(RtxScreenTexture,RtxScreenView,FRtx.ScreenStrength);
  try
    DrawTransforms(Params,nil,FScreenRiders);
  finally
    SetRiderScreenSun(0,Vector4(0,0,1,1),0);
  end;
end;

function TOsmImpostorViewport.BeginScreenFrame(const Params:TRenderParams;
  out Started:TTimerResult):Boolean;
var I:Integer;Ns:QWord;
begin
  Result:=FEnabled and not FFailed and (FWorld<>nil) and FWorld.ExistsInRoot;
  FParkedScenes.Clear;
  if Result and (FWorld is TOsm3dStreamingMap) and FWorld.Visible and
     WorldLayerVisible(wrlVehicles) and OcclusionCulling then begin
    if FParkingChanged then begin
      FParkingChanged:=False;FParkingClassified:=True;Invalidate;
    end;
    { Re-evaluate the workload at a new location/direction. Membership never
      decides visibility, so ordinary movement doesn't require repartitioning. }
    if FParkingClassified and
      (((FParkingEye-Params.RenderingCamera.View.Translation).LengthSqr>Sqr(42)) or
       (TVector3.DotProduct(FParkingDirection,Params.RenderingCamera.View.Direction)<0.82)) then begin
      ResetParking;Invalidate;
    end;
    if not FParkingClassified then begin
      FParkingEye:=Params.RenderingCamera.View.Translation;FParkingDirection:=Params.RenderingCamera.View.Direction;
    end;
    if not FParkingClassified or (FHiddenParking.Count>0) then
      TOsm3dStreamingMap(FWorld).AppendMountedTileScenes(FParkedScenes,True);
  end else if (FParkingClassified or FParkingChanged) then begin
    ResetParking;Invalidate;
  end;
  if FResetOcclusionFrames>0 then begin
    OcclusionCulling:=False;
    Dec(FResetOcclusionFrames);
  end;
  if not FEnabled and (FLayers[0].Fbo<>0) then ReleaseTargets;
  Started:=Default(TTimerResult);
  if FMeasuring then begin
    while FGPUTimer.ReadSample(Ns)do FGPUSamples.Add(Ns/1000000);
    for I:=0 to High(FStageTimers) do
      while FStageTimers[I].ReadSample(Ns)do FStageSamples[I].Add(Ns/1000000);
    FGPUTimer.BeginSample;Started:=Timer;
  end;
  FFrameCacheUsed:=False;
  FFreshDepthReady:=False;
  FGridReady:=False;
  FPendingGrid:=nil;
  FShadowCapture:=-1;
end;

function TOsmImpostorViewport.PrepareLighting(const Params:TRenderParams;UseCache:Boolean):Boolean;
var LightingMode:Integer;
begin
  { Issue no reflection capture or ray dispatch until the opaque colour
    pass has actually shown receivers. Keep the shadow backend independent. }
  FReceiverVisibility.BeginView(FUseReflectionPreflight and (FRtx<>nil) and
    FRtx.ReflectionsReady and not UseCache,Params.RenderingCamera.View.Translation,
    Params.RenderingCamera.View.Direction);
  if FRtx<>nil then begin FRtx.ReflectionRanges:=TVector3.Zero;FRtx.ReflectionPreflight:=@HasReflectionCandidates end;
  if not UseCache then begin
    if (FRtx<>nil) and ((FWorld<>nil)or(FExtraReflectionRoot<>nil)or
       (FReflectionActors.Count>0)or Assigned(FCollectReflectionActors)) then FRtx.RenderReflections(Params,@DrawReflectors)
    else SetRtxMaterialPass(False,0,Vector4(0,0,1,1));
  end;
  LightingMode:=Ord(RtxScreenExclusive) or (Ord((FRtx<>nil)and FRtx.ReflectionsReady) shl 1);
  if LightingMode<>FLightingMode then begin Invalidate;FLightingMode:=LightingMode end;
  { Defer tracing only when colour will provide usable depth. }
  Result:=False;
  if RtxScreenExclusive then begin
    PrepareFrameDepth;
    Result:=UseCache or FFreshDepthReady;
  end;
end;

procedure TOsmImpostorViewport.DrawWorldColour(const Params:TRenderParams;UseCache:Boolean);
begin
  if FMeasuring then FStageTimers[6].BeginSample;
  try
    if not UseCache then begin
      RenderBaseScene(Params);
      Exit;
    end;
    try
      DrawCachedWorld(Params);
    except
      on E:EShaderPreparationRequired do raise;
      on E:Exception do begin
        FFrameCacheUsed:=False;
        FFailed:=True;
        FLastError:=E.Message;
        WritelnWarning('World impostor cache',FLastError);
        if FRtx<>nil then begin
          FRtx.ReflectionRanges:=TVector3.Zero;
          FRtx.RenderReflections(Params,@DrawReflectors);
        end;
        PrepareFrameDepth;
        RenderBaseScene(Params);
      end;
    end;
  finally
    if FMeasuring then FStageTimers[6].EndSample;
  end;
end;

procedure TOsmImpostorViewport.SaveWorldShadows(const Params:TRenderParams);
begin
  try
    BakeShadow(Params);
  except
    on E:EShaderPreparationRequired do raise;
    on E:Exception do begin
      FRtxCache:=False;
      WritelnWarning('World RTX cache',E.Message);
    end;
  end;
end;

procedure TOsmImpostorViewport.EndScreenFrame(const Started:TTimerResult);
var Finished:TTimerResult;
begin
  FReceiverVisibility.Sample;
  if FStabilityRemaining>0 then SampleStability;
  if FMeasuring then begin
    FGPUTimer.EndSample;Finished:=Timer;
    FSubmitSamples.Add(TimerSeconds(Finished,Started)*1000);
    if FHaveLast then FFrameSamples.Add(TimerSeconds(Finished,FMeasureLast)*1000);
    FMeasureLast:=Finished;FHaveLast:=True;
  end;
end;

procedure TOsmImpostorViewport.ProbeStability(const Args,Dest:TJSONObject);
var V:TRectangle;W,H:Integer;
begin
  if Args.Find('frames')<>nil then begin
    FStabilityRemaining:=EnsureRange(Args.Get('frames',0),0,120);
    V:=RenderContext.Viewport;
    W:=EnsureRange(Args.Get('width',256),1,Min(512,Integer(V.Width)));
    H:=EnsureRange(Args.Get('height',256),1,Min(512,Integer(V.Height)));
    FStabilityRect:=Rectangle(V.Left+EnsureRange(Args.Get('x',0),0,Integer(V.Width)-W),
      V.Bottom+EnsureRange(Args.Get('y',0),0,Integer(V.Height)-H),W,H);
    FreeAndNil(FStabilitySamples);FStabilitySamples:=TJSONArray.Create;FStabilityPrevious:=nil;
    FreeAndNil(FStabilityFrames);
    FStabilityPath:=Args.Get('raw_path','');
    FStabilityDepth:=Args.Get('shadow_depth',False);
    if (FStabilityRemaining>0) and (FStabilityPath<>'') then FStabilityFrames:=TMemoryStream.Create;
  end;
  Dest.Add('remaining',FStabilityRemaining);
  Dest.Add('width',FStabilityRect.Width);Dest.Add('height',FStabilityRect.Height);
  Dest.Add('raw_path',FStabilityPath);
  if FStabilitySamples<>nil then Dest.Add('samples',FStabilitySamples.Clone);
end;

procedure TOsmImpostorViewport.SampleStability;
var Pixels:array of Byte;I,D,Changed,Alignment:Integer;Total,Delta:Int64;J,R:TJSONObject;P:TVector3;
begin
  { Explicit, bounded diagnostic only. Never enabled during normal rendering
    or FPS measurements. Adjacent final frames catch every-other-frame flicker. }
  SetLength(Pixels,FStabilityRect.Width*FStabilityRect.Height*3);
  glGetIntegerv(GL_PACK_ALIGNMENT,@Alignment);glPixelStorei(GL_PACK_ALIGNMENT,1);
  try glReadPixels(FStabilityRect.Left,FStabilityRect.Bottom,FStabilityRect.Width,
    FStabilityRect.Height,GL_RGB,GL_UNSIGNED_BYTE,Pointer(Pixels));
  finally glPixelStorei(GL_PACK_ALIGNMENT,Alignment);end;
  Total:=0;Delta:=0;Changed:=0;
  for I:=0 to High(Pixels) do begin
    Inc(Total,Pixels[I]);
    if Length(FStabilityPrevious)=Length(Pixels) then begin
      D:=Abs(Integer(Pixels[I])-FStabilityPrevious[I]);Inc(Delta,D);if D>5 then Inc(Changed);
    end;
  end;
  J:=TJSONObject.Create;J.Add('mean',Total/Length(Pixels));
  J.Add('mean_abs_delta',Delta/Length(Pixels));J.Add('changed_fraction',Changed/Length(Pixels));
  J.Add('time_ms',Int64(GetTickCount64));
  P:=Camera.WorldView.Translation;J.Add('position',TJSONArray.Create([P.X,P.Y,P.Z]));
  P:=Camera.WorldDirection;J.Add('direction',TJSONArray.Create([P.X,P.Y,P.Z]));
  P:=Camera.WorldView.Up;J.Add('up',TJSONArray.Create([P.X,P.Y,P.Z]));
  R:=TJSONObject.Create;GroundShadowDiagnosticSnapshot(R);J.Add('shadow',R);
  if FRtx<>nil then begin
    R:=TJSONObject.Create;FRtx.Snapshot(R);
    if FStabilityDepth then FRtx.DiagnosticDepth(R);
    J.Add('rtx',R);
  end;
  if FStabilityFrames<>nil then FStabilityFrames.WriteBuffer(Pixels[0],Length(Pixels));
  FStabilitySamples.Add(J);FStabilityPrevious:=Pixels;Dec(FStabilityRemaining);
  if FStabilityRemaining=0 then begin
    FStabilityPrevious:=nil;
    if FStabilityFrames<>nil then begin
      try FStabilityFrames.SaveToFile(FStabilityPath);
      finally FreeAndNil(FStabilityFrames);end;
    end;
  end;
end;

procedure TOsmImpostorViewport.Snapshot(Dest:TJSONObject);
var I:Integer;Layers:TJSONArray;L:TJSONObject;Bytes,ShadowBytes,HistoryBytes,ReuseBytes:Int64;
begin
  Dest.Add('prepared_light_hits',Int64(TLightUniforms.PreparedHits));
  Dest.Add('prepared_light_misses',Int64(TLightUniforms.PreparedMisses));
  Dest.Add('collector_allocated',Int64(CollectorAllocated));
  Dest.Add('collector_reused',Int64(CollectorReused));
  Dest.Add('collector_clears',Int64(CollectorClears));
  Dest.Add('sort_key_count',Int64(ShapeSortKeyCount));
  Dest.Add('sort_prepare_ms',ShapeSortPrepareSeconds*1000);
  Dest.Add('occlusion_pending',Int64(OcclusionPending));
  Dest.Add('occlusion_aged',Int64(OcclusionAged));
  Dest.Add('occlusion_fallback',Int64(OcclusionFallback));
  Dest.Add('occlusion_reads',Int64(OcclusionReads));
  Dest.Add('occlusion_read_ms',OcclusionReadSeconds*1000);
  Dest.Add('spatial_queued',Int64(SpatialQueued));
  Dest.Add('spatial_completed',Int64(SpatialCompleted));
  Dest.Add('spatial_declined',Int64(SpatialDeclined));
  Dest.Add('spatial_upload_bytes',Int64(SpatialUploadBytes));
  Dest.Add('spatial_source_bytes',Int64(SpatialSourceBytes));
  Dest.Add('spatial_passes',Int64(SpatialPasses));
  Dest.Add('spatial_draws',Int64(SpatialDraws));
  Dest.Add('spatial_candidate_indices',Int64(SpatialCandidateIndices));
  Dest.Add('spatial_submitted_indices',Int64(SpatialSubmittedIndices));
  Dest.Add('spatial_range_fallbacks',Int64(SpatialRangeFallbacks));
  Dest.Add('static_eye_layers',Int64(FStaticEyeLayers));
  Dest.Add('rotation_eye_layers',Int64(FRotationEyeLayers));
  Dest.Add('reflection_candidate_rebuilds',Int64(FReflectionCandidates.Rebuilds));
  Dest.Add('reflection_candidate_hits',Int64(FReflectionCandidates.Hits));
  Dest.Add('reflection_empty_views',Int64(FReflectionCandidates.EmptyViews));
  FReceiverVisibility.Report(Dest);
  Dest.Add('reflection_actor_collections',Int64(FActorCollections));
  Dest.Add('reflection_actor_range_culled',Int64(FActorRangeCull));
  Dest.Add('reflection_actor_range_passed',Int64(FActorRangePass));
  Dest.Add('extra_reflection_root',FExtraReflectionRoot<>nil);
  Dest.Add('enabled',FEnabled);Dest.Add('failed',FFailed);Dest.Add('error',FLastError);
  Dest.Add('world_assigned',FWorld<>nil);Dest.Add('frames',Int64(FFrames));
  Dest.Add('world_is_viewport_root',FWorld=Items);
  Dest.Add('used_this_frame',FFrameCacheUsed);
  Dest.Add('rtx_depth_reuse_frames',Int64(FDepthReuseFrames));
  Dest.Add('fresh_world_depth_copies',Int64(FFreshDepth.Copies));
  Dest.Add('fresh_window_depth_copies',Int64(FFreshDepth.WindowCopies));
  Dest.Add('fresh_world_depth_fallbacks',Int64(FFreshDepth.Fallbacks));
  Dest.Add('force_depth_redraw',FForceDepthRedraw);
  Dest.Add('rtx_reuse_resolved_with_color',True);
  Dest.Add('rtx_screen', (FRtx<>nil) and FRtx.ScreenShadows);
  Dest.Add('screen_material_riders',FScreenRiders.Count);
  {$ifndef OpenGLES}
  Dest.Add('actor_depth_enabled',FUseActorDepth);
  Dest.Add('actor_depth_submit_ms',FActorDepthSeconds*1000);
  Dest.Add('actor_color_submit_ms',FActorColorSeconds*1000);
  Dest.Add('actor_depth_prepared',Int64(FRenderer.Renderer.CameraDepthPrepared));
  Dest.Add('actor_depth_fallback',Int64(FRenderer.Renderer.CameraDepthFallback));
  Dest.Add('actor_depth_replays',Int64(FRenderer.Renderer.CameraDepthReplay));
  Dest.Add('actor_depth_positions',Int64(FRenderer.Renderer.CameraDepthPositions));
  Dest.Add('actor_depth_captures',Int64(FRenderer.Renderer.CameraDepthCapture));
  {$endif}
  Dest.Add('rtx_cache',FRtxCache);Dest.Add('rtx_shadow_bakes',Int64(FShadowBakes));
  Dest.Add('near_msaa',FNearSamples);
  Dest.Add('detail_layer',FDetailLayer);Dest.Add('detail_m',FDetail);Dest.Add('live_m',LiveDistance);
  Dest.Add('detail_hz',1/FPeriods[1]);
  Dest.Add('overscan_x',FOverscanX);Dest.Add('overscan_y',FOverscanY);
  Dest.Add('fallback_frames',Int64(FFallbacks));Dest.Add('near_m',FNear);
  Dest.Add('middle_m',FMiddle);Dest.Add('far_m',FFar);Dest.Add('resolution',FResolution);
  Dest.Add('hz1',1/FPeriods[2]);Dest.Add('hz2',1/FPeriods[3]);Dest.Add('hz3',1/FPeriods[4]);
  Bytes:=0;ShadowBytes:=0;Layers:=TJSONArray.Create;Dest.Add('layers',Layers);
  for I:=0 to High(FLayers) do begin
    if (I=1)and not FDetailLayer then Continue;
    L:=TJSONObject.Create;Layers.Add(L);L.Add('level',I);L.Add('valid',FLayers[I].Valid);
    L.Add('vertical_invalidations',Int64(FLayers[I].VerticalInvalidations));
    L.Add('shadow_valid',FLayers[I].ShadowValid);
    if FLayers[I].Shadow<>0 then ShadowBytes:=ShadowBytes+Int64(FLayers[I].Width)*FLayers[I].Height*4;
    L.Add('width',FLayers[I].Width);L.Add('height',FLayers[I].Height);
    L.Add('captures',Int64(FLayers[I].Captures));
    L.Add('translation_invalidations',Int64(FLayers[I].TranslationInvalidations));
    L.Add('rotation_invalidations',Int64(FLayers[I].RotationInvalidations));
    L.Add('period_captures',Int64(FLayers[I].PeriodCaptures));
    if I>0 then L.Add('period_s',FPeriods[I]);
    if FLayers[I].Valid then L.Add('age_s',TimerSeconds(Timer,FLayers[I].Captured));
    Bytes:=Bytes+Int64(FLayers[I].Width)*FLayers[I].Height*8;
  end;
  HistoryBytes:=Int64(FHistory[0].Width)*FHistory[0].Height*24;
  Dest.Add('parked_passes',Int64(FParkedPasses));
  Dest.Add('parked_depth_rejected_groups',Int64(FGridRejectedGroups));
  Dest.Add('traffic_depth_rejected_shapes',Int64(FTrafficRejected));
  Dest.Add('parked_classified',FParkingClassified);
  Dest.Add('parked_live_groups',FHiddenParking.Count);
  Dest.Add('parked_native_objects',FNativeParking.Count);
  Dest.Add('parked_rejected_shapes',Int64(FParkedRejectedShapes));
  ReuseBytes:=0;if FReuseTexture<>0 then ReuseBytes:=Int64(FWidth)*FHeight*8;
  Dest.Add('rtx_resolved_reuse_bytes',ReuseBytes);
  Dest.Add('history_texture_bytes',HistoryBytes);
  Dest.Add('history_frames',Int64(FHistoryFrames));
  Dest.Add('history_reusable',FHistoryUsable);
  Dest.Add('texture_bytes',Bytes+HistoryBytes+ReuseBytes);
  Dest.Add('rtx_shadow_texture_bytes',ShadowBytes);
  if FNearFbo<>0 then Dest.Add('near_msaa_bytes',Int64(FWidth)*FHeight*8*FNearSamples)
  else Dest.Add('near_msaa_bytes',0);
end;

procedure TOsmImpostorViewport.SampleViewportPass(const Index: Integer; const Starting: Boolean);
var Stage: Integer;
begin
  Stage := 10 + Index;
  if (Stage < 9) or (Stage > High(FStageTimers)) then Exit;
  if Starting then FStageTimers[Stage].BeginSample else FStageTimers[Stage].EndSample;
end;

procedure TOsmImpostorViewport.Measure(Start:Boolean;Dest:TJSONObject);
  procedure Add(const Key:string;Samples:TFrameSamples);
  var S:TFrameSummary;O:TJSONObject;
  begin
    S:=Samples.Summary;O:=TJSONObject.Create;Dest.Add(Key,O);
    O.Add('samples',S.Count);O.Add('fps',S.FPS);O.Add('mean_ms',S.MeanMs);
    O.Add('p95_ms',S.P95Ms);O.Add('p99_ms',S.P99Ms);O.Add('max_ms',S.MaxMs);O.Add('low1_fps',S.Low1FPS);
  end;
var Ns:QWord;I:Integer;
begin
  if Start then begin
    FFrameSamples.Clear;FSubmitSamples.Clear;FGPUSamples.Clear;
    for I:=0 to High(FStageTimers) do begin FStageTimers[I].Reset;FStageSamples[I].Clear end;
    InternalPassSample:=@SampleViewportPass;
    FGPUTimer.Reset;FMeasureStart:=Timer;FHaveLast:=False;FMeasuring:=True;
  end else begin
    while FGPUTimer.ReadSample(Ns)do FGPUSamples.Add(Ns/1000000);
    for I:=0 to High(FStageTimers) do
      while FStageTimers[I].ReadSample(Ns)do FStageSamples[I].Add(Ns/1000000);
    InternalPassSample:=nil;
    FMeasuring:=False;
    Add('frame',FFrameSamples);Add('submit',FSubmitSamples);Add('gpu',FGPUSamples);
    for I:=0 to High(FLayers) do Add('capture_gpu_'+IntToStr(I),FStageSamples[I]);
    Add('composite_gpu',FStageSamples[5]);
    Add('world_color_inclusive_gpu',FStageSamples[6]);
    Add('world_depth_inclusive_gpu',FStageSamples[7]);
    Add('reflector_capture_gpu',FStageSamples[8]);
    Add('background_gpu',FStageSamples[9]);
    for I:=10 to High(FStageSamples) do
      Add('screen_effect_gpu_'+IntToStr(I-10),FStageSamples[I]);
    Dest.Add('gpu_stages_nested',True);
    Dest.Add('seconds',TimerSeconds(Timer,FMeasureStart));
  end;
end;

procedure TOsmImpostorViewport.ProbeCamera(const Args,Dest:TJSONObject);
  procedure ReadVector(const Key:string;var Value:TVector3);
  var A:TJSONData;I:Integer;
  begin
    A:=Args.Find(Key);if A=nil then Exit;
    if (A.JSONType<>jtArray)or(A.Count<>3)then
      raise Exception.Create(Key+' must have three numbers');
    for I:=0 to 2 do Value.Data[I]:=A.Items[I].AsFloat;
  end;
  procedure AddVector(const Key:string;const Value:TVector3);
  begin Dest.Add(Key,TJSONArray.Create([Value.X,Value.Y,Value.Z]))end;
var P,D,U:TVector3;
begin
  if Camera=nil then raise Exception.Create('No camera');
  if Args.Get('stop',False)then FProbeActive:=False;
  if (Args.Find('position')<>nil)or(Args.Find('direction')<>nil)or
     (Args.Find('duration_s')<>nil)then begin
    FProbeActive:=False;
    Camera.GetWorldView(FProbePosition,FProbeDirection,FProbeUp);
    ReadVector('position',FProbePosition);ReadVector('direction',FProbeDirection);
    ReadVector('up',FProbeUp);
    if (FProbeDirection.Length<0.001)or
       (TVector3.CrossProduct(FProbeDirection,FProbeUp).Length<0.001)then
      raise Exception.Create('Invalid camera direction/up');
    Camera.SetWorldView(FProbePosition,FProbeDirection,FProbeUp);
    Camera.GetWorldView(FProbePosition,FProbeDirection,FProbeUp);
    FProbeVelocity:=TVector3.Zero;ReadVector('velocity',FProbeVelocity);
    FProbeYaw:=DegToRad(Args.Get('yaw_deg_s',0.0));
    FProbeDuration:=EnsureRange(Args.Get('duration_s',0.0),0.0,120.0);
    FProbeStart:=Timer;FProbeActive:=FProbeDuration>0;
  end;
  Camera.GetWorldView(P,D,U);
  AddVector('position',P);AddVector('direction',D);AddVector('up',U);
  Dest.Add('moving',FProbeActive);
end;

procedure TOsmImpostorViewport.AdvanceProbeCamera;
var Elapsed,A,C,S:Single;D,U:TVector3;
  function RotateY(const V:TVector3):TVector3;
  begin Result:=Vector3(C*V.X+S*V.Z,V.Y,-S*V.X+C*V.Z)end;
begin
  if not FProbeActive or(Camera=nil)then Exit;
  Elapsed:=Min(FProbeDuration,TimerSeconds(Timer,FProbeStart));
  A:=FProbeYaw*Elapsed;C:=Cos(A);S:=Sin(A);
  D:=RotateY(FProbeDirection);U:=RotateY(FProbeUp);
  Camera.SetWorldView(FProbePosition+FProbeVelocity*Elapsed,D,U);
  if Elapsed>=FProbeDuration then FProbeActive:=False;
end;

initialization
  RegisterSerializableComponent(TOsmImpostorViewport,'World viewport');
end.

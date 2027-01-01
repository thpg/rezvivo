unit Osm3dWaterShader;

{ overflow/range-проверки выключены намеренно: хеши/упаковка битов рассчитывают на заворот }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses Osm3dStaticGeometry, Osm3dAttributeRuns,
  Classes, SysUtils, Math, CastleVectors, Osm3dGeomMesh,
  CastleRenderOptions,
  X3DNodes, X3DFields,
  Osm3dTileX3D,
  Osm3dCompositeShader           { TCompositeShader — базовый «шейдер композита» }
  {$IFDEF IAM_LIVE}, Osm3dIamLive{$ENDIF}
;

type
  { Анимированная вода как «шейдер композита» (Osm3dCompositeShader).
    Регистрируется в GROUND_MATERIALS[GROUND_MAT_WATER].ShaderClass.
    Open Sea style: directional swell + FBM micro-surface + spectral tint +
    sun glint. Параметры: WaterWaveSize / WaterSeaState / WaterLevelLift. }
  TWaterCompositeShader = class(TCompositeShader)
  protected
    function BuildEffect: TEffectNode; override;
    function ShoreSource(const Effect: TEffectNode): AnsiString; virtual;
  public
    function MeshLift: Single; override;
    procedure Tick(SecondsElapsed: Single); override;
  end;

{ Per-frame / teardown / диагностика — тонкие обёртки над общим
  диспетчером Osm3dCompositeShader. Сохранены, потому что их зовёт
  Osm3dStreamingMap; теперь они покрывают ВСЕ «шейдеры композита», а не
  только воду (новые шейдеры тикаются автоматически). }
type
  PPreparedWaterScale = ^TPreparedWaterScale;
  TPreparedWaterScale = record
    Values: TStaticFloatArray;
    Runs: TAttributeRuns;
  end;

procedure PrepareWaterScale(out Dest: TPreparedWaterScale; const Rec: TTileMeshRec; VertexCount: Integer);
procedure AttachWaterScale(Shape: TShapeNode; const Rec: TTileMeshRec; VertexCount: Integer; OriginX, OriginZ, Kx: Double; Prepared: PPreparedWaterScale = nil);
procedure WaterShaderTick(SecondsElapsed: Single);
procedure ClearWaterShaderRegistry;
function WaterShaderFieldCount: Integer;
function WaterFilmGLSL: string;
function WaterShaderClock: Single;

implementation

uses
  CastleEffectSharing, Osm3dRtxMaterials, Osm3dSunSky, Osm3dStudioSettings, Osm3dSceneLighting, Osm3dWaterWake,
  SceneDaylight;

{
 GLSL SOURCES — embedded, no external files.
 }

{ Reference: Open Sea / Realtime Ocean, supplied as a visual reference.
  https://qdtipu6rd2myk.ok.kimi.link/ (snapshot docs/water-scale-20260914).
  Reference lighting, gradient FBM, Fresnel/glitter/foam. A directional
  spectrum with two phase domains replaces the grid of wave packets.
  Water remains in the terrain composite: normals animate, mesh stays draped.
  Source-body scale is baked once; global world XZ keeps phases across tiles.
  Demo plane-edge fog/bloom are replaced by the scene's existing rendering. }
const
  WATER_NOISE_GLSL: AnsiString =
    'uniform float water_skip_zero;' + #10 +
    '// Open Sea reference: three-octave gradient FBM.' + #10 +
    'vec2 waterHash(vec2 p) {' + #10 +
    '  p=mod(p,256.0);' + #10 +
    '  vec3 h=fract(vec3(p.xyx)*vec3(0.1031,0.1030,0.0973));' + #10 +
    '  h+=dot(h,h.yzx+33.33);' + #10 +
    '  float a=6.28318530718*fract((h.x+h.y)*h.z);' + #10 +
    '  return vec2(cos(a),sin(a));' + #10 +
    '}' + #10 +
    'vec3 waterNoiseSlope(vec2 p) {' + #10 +
    '  vec2 i=floor(p),f=fract(p);' + #10 +
    '  vec2 u=f*f*f*(f*(f*6.0-15.0)+10.0);' + #10 +
    '  vec2 du=30.*f*f*(f-1.)*(f-1.);' + #10 +
    '  vec2 ga=waterHash(i),gb=waterHash(i+vec2(1,0));' + #10 +
    '  vec2 gc=waterHash(i+vec2(0,1)),gd=waterHash(i+vec2(1,1));' + #10 +
    '  float a=dot(ga,f),b=dot(gb,f-vec2(1,0));' + #10 +
    '  float c=dot(gc,f-vec2(0,1)),d=dot(gd,f-vec2(1,1));' + #10 +
    '  float low=mix(a,b,u.x),high=mix(c,d,u.x);' + #10 +
    '  vec2 slope=mix(mix(ga,gb,u.x),mix(gc,gd,u.x),u.y);' + #10 +
    '  slope+=du*vec2(mix(b-a,d-c,u.y),high-low);' + #10 +
    '  return vec3(mix(low,high,u.y),slope);' + #10 +
    '}' + #10 +
    'float waterNoise(vec2 p) { return waterNoiseSlope(p).x; }' + #10 +
    '// Transform each gradient back to the original coordinates before summing.' + #10 +
    'vec3 waterNoiseOctave(vec2 p,mat2 rot,vec2 offset) {' + #10 +
    '  vec3 n=waterNoiseSlope(rot*p+offset);' + #10 +
    '  return vec3(n.x,n.yz*rot);' + #10 +
    '}' + #10 +
    'vec3 waterFbm(vec2 p,float footprint) {' + #10 +
    '  vec3 fade=1.0-smoothstep(vec3(0.2),vec3(0.7),footprint*vec3(1.0,2.236068,3.605551));' + #10 +
    '  vec3 result=vec3(0.);' + #10 +
    '  if(water_skip_zero<.5 || fade.x>0.)result=fade.x*waterNoiseSlope(p);' + #10 +
    '  if(water_skip_zero<.5 || fade.y>0.)result+=.5*fade.y*waterNoiseOctave(p,mat2(2,1,-1,2),vec2(17.3,9.1));' + #10 +
    '  if(water_skip_zero<.5 || fade.z>0.)result+=.25*fade.z*waterNoiseOctave(p,mat2(3,2,-2,3),vec2(42.7,28.6));' + #10 +
    '  return result;' + #10 +
    '}' + #10;

  WATER_VERTEX_GLSL: AnsiString =
    'varying float water_mat_id;' + #10 +
    'varying vec2 water_data;' + #10 +
    'flat varying float water_scale;' + #10 +
    '#ifndef RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
    '#define RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
    'attribute float materialId;' + #10 +
    '#endif' + #10 +
    'attribute float waterScale;' + #10 +
    'void PLUG_vertex_object_space(const in vec4 vertex_object,inout vec3 normal_object) {' + #10 +
    '  water_mat_id=materialId;' + #10 +
    '  water_data=vertex_object.xz; water_scale=waterScale;' + #10 +
    '}' + #10;

  WATER_SKY_GLSL: AnsiString =
    '#ifndef RZ_DAYLIGHT_UNIFORM' + #10 +
    '#define RZ_DAYLIGHT_UNIFORM' + #10 +
    'uniform vec4 rz_daylight;' + #10 +
    '#endif' + #10 +
    SKY_AIR_GLSL +
    '// The sky is already in display space. Precompensate the diffuse' + #10 +
    '// dusk tint applied later to opaque surfaces. A neutral source also' + #10 +
    '// prevents the night window recovery from lighting open sea.' + #10 +
    'vec3 rzWaterHorizon(vec3 ray,vec3 sun){' + #10 +
    '    vec3 haze=rzHorizon(dot(ray,sun),vec4(rz_daylight.x,0.,0.,0.));' + #10 +
    '    vec3 tint=mix(vec3(1.),vec3(1.03,.81,.70),rz_daylight.x);' + #10 +
    '    return mix(haze,vec3(.75,.79,.812),rz_daylight.y)/tint;' + #10 +
    '}' + #10;

  WATER_FRAGMENT_GLSL: AnsiString =
    '#ifndef RZ_SURFACE_UNIFORM' + #10 + '#define RZ_SURFACE_UNIFORM' + #10 + 'uniform vec4 rz_surface;' + #10 + '#endif' + #10 +
    'varying float water_mat_id;' + #10 +
    'varying vec2 water_data;' + #10 +
    'flat varying float water_scale;' + #10 +
    'uniform vec2 waterOriginHi, waterOriginLo;' + #10 +
    'uniform float time;' + #10 +
    'uniform float wave_size;' + #10 +
    'uniform float sea_state;' + #10 +
    '#ifndef GC_SUN_DIR_UNIFORM' + #10 + '#define GC_SUN_DIR_UNIFORM' + #10 + 'uniform vec3 gc_SunDirToward;' + #10 + '#endif' + #10 +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + #10 +
    'vec3 gWaterToCamera;vec4 rzWaterRequest=vec4(0);' + #10 +
    '// Track is the waterline origin and a unit bow vector in scene XZ.' + #10 +
    '// Drive is water level, relative speed, signed curvature and launch run.' + #10 +
    '// Use the same coordinates on both sides of a streaming tile seam.' + #10 +
    'uniform vec4 rz_wake_track0,rz_wake_track1,rz_wake_track2;' + #10 +
    'uniform vec4 rz_wake_drive0,rz_wake_drive1,rz_wake_drive2;' + #10 +
    'vec3 rzPontoon(vec3 eye,vec4 track,vec4 drive,float px){' + #10 +
    '  vec2 d=(eye.xz-track.xy)-gWaterToCamera.xz;' + #10 +
    '  if(dot(d,d)>103. || abs((eye.y-drive.x)-gWaterToCamera.y)>.65)return vec3(0.);' + #10 +
    '  float x=dot(d,track.zw);' + #10 +
    '  if(x>1.82 || x< -9.75)return vec3(0.);' + #10 +
    '  float behind=max(0.,-x-.94);' + #10 +
    '  float z=dot(d,vec2(-track.w,track.z))-.5*drive.z*behind*behind;' + #10 +
    '  float side=abs(z);' + #10 +
    '  if(side>1.85+behind*.47)return vec3(0.);' + #10 +
    '  float run=min(8.,drive.w+.15);' + #10 +
    '  float tail=1.-smoothstep(.0,run+.15,behind);' + #10 +
    '  float flow=drive.y*(.32+.68*smoothstep(.0,.56,drive.w));' + #10 +
    '  float taper=1.-smoothstep(.86,1.42,abs(x-.03));' + #10 +
    '  float beam=abs(side-.502);' + #10 +
    '  float hull=(1.-smoothstep(.12,.58+px,beam))*taper;' + #10 +
    '  float shade=.40*hull+.21*(1.-smoothstep(.2,.8,side))*(1.-smoothstep(.55,1.4,abs(x)));' + #10 +
    '  if(flow<.004 || (tail<=.001 && taper<=.001))return vec3(shade,0.,0.);' + #10 +
    '  float clock=time*(.41+flow*1.52);' + #10 +
    '  // Anchor the turbulent surface in the water. Small eddies drift aft' + #10 +
    '  // more slowly than the paddle wash; fade subpixel detail at distance.' + #10 +
    '  float chop=waterNoise(vec2(x*4.3+clock*2.7,z*6.7-clock*.31));' + #10 +
    '  float fine=0.;' + #10 +
    '  if(px<.075)fine=waterNoise(vec2(13.7*x+clock*8.9,19.5*z+1.9*chop))*(1.-smoothstep(.018,.075,px));' + #10 +
    '  float jitter=.051*chop+.027*fine;' + #10 +
    '  float shell=abs(beam-(.105+.074*taper)+jitter);' + #10 +
    '  float bow=(1.-smoothstep(.002,.098+px,shell))*taper;' + #10 +
    '  float lane=abs(side-.59-.26*(1.12-x)+jitter*(2.+behind));' + #10 +
    '  float rail=(1.-smoothstep(.0,.106+behind*.064+px,lane))*smoothstep(-1.29,-.61,-x);' + #10 +
    '  float width=.195+behind*.153;' + #10 +
    '  float jet=(1.-smoothstep(.046,width+.084+px,abs(z+jitter*1.7)))*smoothstep(.80,1.18,-x);' + #10 +
    '  float wash=jet*(.66+.22*sin(16.*x+clock*9.+5.*chop));' + #10 +
    '  float foam=clamp(.82+chop*1.42+fine*1.27,.0,1.35);' + #10 +
    '  float froth=flow*foam*(.71*bow+tail*(wash+.58*rail));' + #10 +
    '  float bubbles=flow*(.46*bow+tail*(.64*jet+.32*rail));' + #10 +
    '  return vec3(shade,min(.93,froth),min(.68,bubbles));' + #10 +
    '}' + #10 +
    'void rzWakeTint(inout vec3 c,float px){' + #10 +
    '  if(dot(rz_wake_track0.zw,rz_wake_track0.zw)<.5 || px>.43)return;' + #10 +
    '  vec3 eye=position_eye_to_world_space(vec4(0.,0.,0.,1.)).xyz;' + #10 +
    '  vec3 w=rzPontoon(eye,rz_wake_track0,rz_wake_drive0,px);' + #10 +
    '  if(dot(rz_wake_track1.zw,rz_wake_track1.zw)>.5)' + #10 +
    '    w=max(w,rzPontoon(eye,rz_wake_track1,rz_wake_drive1,px));' + #10 +
    '  if(dot(rz_wake_track2.zw,rz_wake_track2.zw)>.5)' + #10 +
    '    w=max(w,rzPontoon(eye,rz_wake_track2,rz_wake_drive2,px));' + #10 +
    '  w*=1.-smoothstep(.12,.43,px);' + #10 +
    '  c*=1.-w.x;' + #10 +
    '  vec3 light=mix(vec3(1.,.992,.963),vec3(.99,.835,.67),rz_daylight.x);' + #10 +
    '  light=mix(light,vec3(.39,.54,.73),rz_daylight.y);' + #10 +
    '  c=mix(c,vec3(.30,.75,.80)*light,w.z);' + #10 +
    '  c=mix(c,vec3(.85,.96,.99)*light,w.y);' + #10 +
    '}' + #10 +
    '#if __VERSION__ >= 330 || (defined(GL_ES) && __VERSION__ >= 300)' + #10 +
    '// Split each float into two 12-bit parts. The four products are exact.' + #10 +
    '// Reduce the large terms separately before adding local metres. Mali can' + #10 +
    '// optimise the arithmetic split below away and move the waves at tile edges.' + #10 +
    'vec2 waterCoordinates(vec2 local, float frequency) {' + #10 +
    '  vec3 inputValue=vec3(waterOriginHi,frequency);' + #10 +
    '  vec3 hi=uintBitsToFloat(floatBitsToUint(inputValue)&uvec3(0xfffff000u));' + #10 +
    '  vec3 lo=inputValue-hi;' + #10 +
    '  // Use fract in cycles. With constant ice frequencies, a sum of mod' + #10 +
    '  // calls can fold back into one imprecise world-space multiplication.' + #10 +
    '  vec2 phase=(fract(hi.xy*(hi.z/256.))+fract(hi.xy*(lo.z/256.))' + #10 +
    '             +fract(lo.xy*(hi.z/256.)))*256.;' + #10 +
    '  phase+=lo.xy*lo.z+waterOriginLo*frequency;' + #10 +
    '  return mod(mod(phase,256.)+mod(local*frequency,256.),256.);' + #10 +
    '}' + #10 +
    '#else' + #10 +
    '// Compensated product: keep fractional phase even millions of metres away.' + #10 +
    'float waterProductError(float a,float b,float product) {' + #10 +
    '  float ac=4097.0*a, bc=4097.0*b;' + #10 +
    '  float ah=ac-(ac-a), bh=bc-(bc-b);' + #10 +
    '  float al=a-ah, bl=b-bh;' + #10 +
    '  return ((ah*bh-product)+ah*bl+al*bh)+al*bl;' + #10 +
    '}' + #10 +
    'float waterCoordinate(float local,float hi,float lo,float frequency,float period) {' + #10 +
    '  float product=hi*frequency;' + #10 +
    '  float error=waterProductError(hi,frequency,product);' + #10 +
    '  return mod(mod(product,period)+mod(error+lo*frequency,period)+mod(local*frequency,period),period);' + #10 +
    '}' + #10 +
    'vec2 waterCoordinates(vec2 local,float frequency) {' + #10 +
    '  return vec2(waterCoordinate(local.x,waterOriginHi.x,waterOriginLo.x,frequency,256.0),' + #10 +
    '              waterCoordinate(local.y,waterOriginHi.y,waterOriginLo.y,frequency,256.0));' + #10 +
    '}' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '// Integer wave numbers preserve the wrapped phase between world origins.' + #10 +
    '// Each vector holds four travelling waves. Their speeds follow deep-water' + #10 +
    '// dispersion, with the size of the water body already included in t.' + #10 +
    'vec3 waterBand(vec2 p,float t,vec4 pixel,float spread,vec4 kx,vec4 kz,vec4 phase0) {' + #10 +
    '  vec4 lengthK=sqrt(kx*kx+kz*kz);' + #10 +
    '  vec4 dx=kx/lengthK,dz=kz/lengthK;' + #10 +
    '  vec4 across=dz*.8-dx*.6;' + #10 +
    '  vec4 weight=1.-mix(2.1,.58,spread)*across*across;' + #10 +
    '  weight*=mix(1.16,1.,spread);' + #10 +
    '  // Project the pixel along the actual crest normal, not the longest' + #10 +
    '  // footprint axis. Looking along a river still resolves lateral waves.' + #10 +
    '  vec4 du=kx*pixel.x+kz*pixel.y, dv=kx*pixel.z+kz*pixel.w;' + #10 +
    '  weight*=1.-smoothstep(vec4(.07),vec4(.335),sqrt(du*du+dv*dv));' + #10 +
    '  vec4 phase=kx*p.x+kz*p.y+phase0-t*sqrt((9.81*6.28318530718/2048.)*lengthK);' + #10 +
    '  vec4 slopes=weight*cos(phase);' + #10 +
    '  float h=dot(weight/lengthK,sin(phase));' + #10 +
    '  return vec3(h,dot(slopes,dx),dot(slopes,dz));' + #10 +
    '}' + #10 +
    'vec3 waterSwell(vec2 p,float t,float scale,vec4 footprint) {' + #10 +
    '  // A 2048 m phase domain at sea scale. Use two different periods so that' + #10 +
    '  // a narrow river cannot tile the same pattern every few metres.' + #10 +
    '  const float ratio=.816496581;' + #10 +
    '  const float turn=6.28318530718/256.;' + #10 +
    '  vec2 q=waterCoordinates(p,.125/scale)*turn;' + #10 +
    '  vec2 longQ=waterCoordinates(p,.125*ratio/scale)*turn;' + #10 +
    '  vec4 pixel=footprint/(2048.*scale);' + #10 +
    '  float spread=clamp(rz_surface.y*(1./1.5),0.,1.);' + #10 +
    '  // Bend a shared wave front. Include the displacement in the analytic' + #10 +
    '  // slope so that the highlight moves with its crest.' + #10 +
    '  vec3 b=vec3(-7.,12.,16.)*q.x+vec3(15.,-7.,-23.)*q.y-t*vec3(.31,.22,.46);' + #10 +
    '  vec3 a=vec3(.006,.004,.0026)*mix(1.7,1.,smoothstep(.12,.78,scale));' + #10 +
    '  vec3 c=cos(b)*a;' + #10 +
    '  vec2 bend=vec2(dot(c,vec3(-7.,12.,16.)),dot(c,vec3(15.,-7.,-23.)));' + #10 +
    '  vec2 wind=vec2(.8,.6);' + #10 +
    '  vec2 shift=wind*dot(sin(b),a);' + #10 +
    '  longQ+=shift*ratio;' + #10 +
    '  q+=shift;' + #10 +
    '  float longT=t*sqrt(ratio);' + #10 +
    '  vec4 wide=pixel*ratio;' + #10 +
    '  vec3 h=waterBand(longQ,longT,wide,spread,vec4(36,52,43,65),vec4(25,11,53,22),vec4(1.5,4.1,2.7,.1))' + #10 +
    '        +waterBand(longQ,longT,wide,spread,vec4(68,31,86,59),vec4(43,79,26,82),vec4(3.9,.4,5.1,2.6))' + #10 +
    '        +waterBand(longQ,longT,wide,spread,vec4(92,109,61,126),vec4(59,31,106,58),vec4(.6,3.8,5.9,.3));' + #10 +
    '  h.x/=ratio;' + #10 +
    '  h+=waterBand(q,t,pixel,spread,vec4(64,126,108,144),vec4(103,14,86,42),vec4(2.5,5.,.01,1.9))' + #10 +
    '    +waterBand(q,t,pixel,spread,vec4(151,93,196,166),vec4(80,161,22,157),vec4(2.1,4.7,.7,.5))' + #10 +
    '    +waterBand(q,t,pixel,spread,vec4(82,263,183,314),vec4(236,51,224,79),vec4(1.8,3.1,4.2,2.3))' + #10 +
    '    +waterBand(q,t,pixel,spread,vec4(277,178,457,337),vec4(209,366,147,375),vec4(4.5,1.8,5.1,.8));' + #10 +
    '  h.yz+=dot(h.yz,wind)*bend;' + #10 +
    '  return vec3(h.x*(2048./6.28318530718)*scale,h.yz)*.0385;' + #10 +
    '}' + #10 +
    'void PLUG_fragment_eye_space(const vec4 vertex_eye,inout vec3 normal_eye) {' + #10 +
    '  gWaterToCamera=position_eye_to_world_space(vec4(-vertex_eye.xyz,0.0)).xyz;' + #10 +
    '}' + #10 +
    '' + #10 +
    '// Periodic scalar hash. A fracture is piecewise linear rather than the' + #10 +
    '// smooth, closed contours of the noise used for wind and open water.' + #10 +
    'float waterIceSeed(vec2 q){' + #10 +
    '  vec3 h=fract(mod(q.xyx,256.)*vec3(.1031,.103,.0973));' + #10 +
    '  h+=dot(h,h.yzx+33.33);' + #10 +
    '  return fract((h.x+h.y)*h.z);' + #10 +
    '}' + #10 +
    '// Value is continuous. Use the local gradient only for stroke width.' + #10 +
    'vec2 waterIceFault(vec2 q,float metres){' + #10 +
    '  vec2 i=floor(q),f=fract(q);' + #10 +
    '  vec2 x=vec2(1.,0.);' + #10 +
    '  if(f.y>f.x){x=x.yx;f=f.yx;}' + #10 +
    '  float a=waterIceSeed(i), b=waterIceSeed(i+x), c=waterIceSeed(i+1.);' + #10 +
    '  vec2 gradient=vec2(b-a,c-b);' + #10 +
    '  // Match stroke width on both sides of each shared edge.' + #10 +
    '  float inside=smoothstep(0.,.09,min(1.-f.x,min(f.y,f.x-f.y)));' + #10 +
    '  float inverseWidth=inversesqrt(mix(.36,max(.05,dot(gradient,gradient)),inside));' + #10 +
    '  return vec2((a-.51+dot(f,gradient))*metres,inverseWidth);' + #10 +
    '}' + #10 +
    '// Reflection rays are traced at half the colour resolution. At grazing' + #10 +
    '// angles, a single discontinuous hit can otherwise occupy a whole square.' + #10 +
    '// Follow the ripple across the screen, keeping alpha premultiplied so a' + #10 +
    '// miss returns sky. Use the same radiance texture, without new rays.' + #10 +
    'vec3 rzRippleEnvironment(vec3 sky,float elevation) {' + #10 +
    '  if(rz_available<.5 || rz_capture>.5)return sky;' + #10 +
    '  vec2 uv=(gl_FragCoord.xy-rz_view.xy)/rz_view.zw;' + #10 +
    '  if(any(lessThan(uv,vec2(0)))||any(greaterThan(uv,vec2(1))))return sky;' + #10 +
    '  vec2 slope=vec2(dFdx(elevation),dFdy(elevation));' + #10 +
    '  float crossSlope=slope.x*slope.y;' + #10 +
    '  float turn=-.38*crossSlope/(abs(crossSlope)+.00001);' + #10 +
    '  vec2 offset=vec2(1.,turn)*1.70/rz_view.zw;' + #10 +
    '  vec4 centre=texture2D(rz_reflection,uv);' + #10 +
    '  vec4 sides=(texture2D(rz_reflection,uv-offset)+texture2D(rz_reflection,uv+offset))*.5;' + #10 +
    '  float variation=smoothstep(.003,.047,abs(slope.x)+abs(slope.y));' + #10 +
    '  vec4 c=mix(centre,sides,.89*mix(.22,1.,variation));' + #10 +
    '  return sky*(1.-c.a)+c.rgb;' + #10 +
    '}' + #10 +
    'void PLUG_fragment_modify(inout vec4 fragment_color) {' + #10 +
    '  if (abs(water_mat_id-20.0)>=0.5) return;' + #10 +
    '  if(rz_surface.w>.55){' + #10 +
    '    // Solid ice has no wave normals or moving reflection requests.' + #10 +
    '    if(rz_capture>.5)return;' + #10 +
    '    vec2 iceXZ=water_data.xy;' + #10 +
    '    // Integer transforms stay continuous across wrapped map coordinates.' + #10 +
    '    float footprint=max(length(dFdx(iceXZ)),length(dFdy(iceXZ)));' + #10 +
    '    vec2 p=waterCoordinates(iceXZ,.0625);' + #10 +
    '    float field=waterNoise(p);' + #10 +
    '    vec2 wind=mat2(1.,-3.,1.,4.)*p;' + #10 +
    '    float drift=waterNoise(wind+vec2(.82,-.46)*field)*(1.-smoothstep(.35,2.4,footprint));' + #10 +
    '    float detail=1.-smoothstep(.17,1.5,footprint);' + #10 +
    '    float grain=0.,powder=0.,split=0.,edge=0.,fleck=0.,dust=0.,frost=0.;' + #10 +
    '    if (detail>.001) {' + #10 +
    '      vec2 rough=mat2(3.,1.,-1.,3.)*wind;' + #10 +
    '      grain=waterNoise(rough+vec2(drift,.62*field))*detail;' + #10 +
    '      float fine=1.-smoothstep(.038,.24,footprint);' + #10 +
    '      if(fine>.001)powder=waterNoise(rough*5.+.3*grain)*fine;' + #10 +
    '      float close=1.-smoothstep(.009,.051,footprint);' + #10 +
    '      if(close>.001){' + #10 +
    '        // Trapped bubbles occur in small patches. Suppress subpixel detail.' + #10 +
    '        vec2 mineral=waterCoordinates(iceXZ,2.);' + #10 +
    '        vec2 q=mat2(3.,2.,-2.,3.)*mineral;' + #10 +
    '        dust=waterNoise(q+vec2(.82,-.55)*powder)*close;' + #10 +
    '        // Irregular clusters of trapped gas. Offset and warp the sparse' + #10 +
    '        // seeds independently of the visible crystal pattern.' + #10 +
    '        q=mat2(14.,-5.,5.,14.)*mineral+vec2(.45,-.66)*grain;' + #10 +
    '        frost=waterNoise(q)*.91*(1.-smoothstep(.004,.019,footprint));' + #10 +
    '        q+=vec2(.68*dust-.41*powder,.79*powder+.31*dust);' + #10 +
    '        float bubble=waterIceSeed(floor(q));' + #10 +
    '        if(bubble>.635){' + #10 +
    '          vec3 pick=fract(vec3(11.13,18.48,33.15)*bubble);' + #10 +
    '          vec2 z=fract(q)-.5-.39*(pick.xy-.5);' + #10 +
    '          float radius=.052+.09*pick.z;' + #10 +
    '          float w=min(.081,footprint*15.);' + #10 +
    '          float blob=1.-smoothstep(max(.0,radius-w),radius+w+.012,length(z));' + #10 +
    '          vec2 group=vec2(.142,.044)*sign(pick.yx-.5);' + #10 +
    '          if(pick.z<.80)blob+=.72*(1.-smoothstep(.007,.065+w,length(z-group)));' + #10 +
    '          if(pick.x>.66)blob+=.55*(1.-smoothstep(.003,.051+w,length(z+vec2(-group.y,group.x))));' + #10 +
    '          fleck=blob*(.004/(.004+footprint))*smoothstep(-.04,.27,grain+.53*powder+dust)*(1.-smoothstep(.003,.01,footprint));' + #10 +
    '        }' + #10 +
    '      }' + #10 +
    '      float fracture=1.-smoothstep(.033,.15,footprint);' + #10 +
    '      if(fracture>.001){' + #10 +
    '        vec2 s=waterIceFault(mat2(4.,2.,-2.,4.)*p,3.57771);' + #10 +
    '        vec2 k=waterIceFault(mat2(13.,-9.,9.,13.)*p+vec2(13.7,23.1),1.01193);' + #10 +
    '        float branch=(1.-smoothstep(.068,.39,abs(s.x)))*smoothstep(-.23,.23,powder+grain*.38);' + #10 +
    '        vec2 tip=waterIceFault(mat2(37.,16.,-16.,37.)*p+vec2(4.1,3.8),.397);' + #10 +
    '      float d=(s.x+.269*k.x+.093*tip.x+.021*powder+.009*dust)*s.y;' + #10 +
    '        float w=max(.001,footprint*.63);' + #10 +
    '        float mask=fracture*smoothstep(-.22,.19,drift-.52*field+.28*powder);' + #10 +
    '        split=(1.-smoothstep(.001,.008+w,abs(d)))*(.024/(.024+w))*mask;' + #10 +
    '        split+=branch*(1.-smoothstep(.001,.007+w,abs(k.x+.063*tip.x+.014*dust)*k.y))*(.010/(.010+w))*mask;' + #10 +
    '        edge=(1.-smoothstep(.005,.019+w,abs(d-.011)))*(.014/(.014+w))*mask;' + #10 +
    '      }' + #10 +
    '    }' + #10 +
    '    float wash=.79*field+.42*drift+.25*grain+.21*powder+.106*dust+.088*frost;' + #10 +
    '    float veil=smoothstep(.04-.045*footprint,.24+.045*footprint,wash);' + #10 +
    '    vec3 ice=mix(vec3(.34,.485,.554),vec3(.625,.749,.787),smoothstep(-.42,.34,field+.29*grain));' + #10 +
    '    ice+=vec3(.121*grain+.092*powder+.054*drift+.094*dust+.118*frost);' + #10 +
    '    ice=mix(ice,vec3(.88,.917,.947)+vec3(.061*grain+.092*powder+.093*dust+.103*frost),veil);' + #10 +
    '    ice-=vec3(.134*edge*(1.-veil));' + #10 +
    '    ice=mix(ice,vec3(.915,.952,.965),min(.96,split+.73*fleck)*(1.-veil));' + #10 +
    '    vec3 view=gWaterToCamera*inversesqrt(max(.00001,dot(gWaterToCamera,gWaterToCamera)));' + #10 +
    '    float grazing=1.-smoothstep(.025,.53,abs(view.y));' + #10 +
    '    ice=mix(ice,vec3(.637,.731,.828),grazing*(.32-.21*veil));' + #10 +
    '    fragment_color=vec4(ice*(.74+.26*clamp(gc_SunDirToward.y,0.,1.)),1.);' + #10 +
    '    return;' + #10 +
    '  }' + #10 +
    '  // Old imported tiles without the optional stream get calm small-water waves.' + #10 +
    '  float scale=water_scale>0.0 ? clamp(water_scale,0.005,1.0) : 0.01;' + #10 +
    '  vec2 xz=water_data.xy;' + #10 +
    '  vec2 p=xz;' + #10 +
    '  float t=time/sqrt(scale);' + #10 +
    '  vec4 pixelXZ=vec4(dFdx(gWaterToCamera.xz),dFdy(gWaterToCamera.xz));' + #10 +
    '  pixelXZ*=rz_capture>.5 ? .5 : 1.;' + #10 +
    '  float pixelMetres=max(length(pixelXZ.xy),length(pixelXZ.zw));' + #10 +
    '#ifdef RZ_SHOALS' + #10 +
    '  vec3 shore=rzWaterEdge(xz,time);' + #10 +
    '#endif' + #10 +
    '  float sea=0.25+1.5*clamp(sea_state,0.0,1.0);' + #10 +
    '  // Only cull the entire spectrum when even the longest crests are far away.' + #10 +
    '  float ocean=smoothstep(.18,.90,scale);' + #10 +
    '  float broadFade=1.0-smoothstep(3.,16.,pixelMetres/scale);' + #10 +
    '  // A long shallow footprint removes waves across one axis earlier' + #10 +
    '  // than the other. Reduce the remaining streak contrast continuously.' + #10 +
    '  float along=max(length(pixelXZ.xy),length(pixelXZ.zw));' + #10 +
    '  float across=min(length(pixelXZ.xy),length(pixelXZ.zw));' + #10 +
    '  // Over short waves, a shallow pixel footprint quickly suppresses all' + #10 +
    '  // but a few parallel crests. Average the grazing reflection before' + #10 +
    '  // they dominate the pond, at the same scale used for wave lengths.' + #10 +
    '  float stretch=smoothstep(2.6,9.,along/max(across,.0001));' + #10 +
    '  float filtered=stretch*smoothstep(mix(0.06,.7,ocean),mix(1.82,6.,ocean),along/scale);' + #10 +
    '  // The footprint may cover several ripples but only part of a long crest.' + #10 +
    '  // waterBand already filters along each wave normal. Limit contrast of' + #10 +
    '  // remaining parallel waves only when their projected extent is very long.' + #10 +
    '  float oblique=ocean*stretch;' + #10 +
    '  float units=along/scale;' + #10 +
    '  float farSea=oblique*(.53*smoothstep(.25,2.32,units)+.47*smoothstep(1.81,8.35,units));' + #10 +
    '  float altitude=abs(gWaterToCamera.y)*inversesqrt(max(.00001,dot(gWaterToCamera,gWaterToCamera)));' + #10 +
    '  float grazingSea=oblique*(1.-smoothstep(.012,.205,altitude));' + #10 +
    '  filtered=max(filtered,farSea);' + #10 +
    '  broadFade*=1.-mix(.68,.27,ocean)*filtered-.24*farSea;' + #10 +
    '  float crest=0.0; vec3 n0=vec3(0,1,0);' + #10 +
    '  if (broadFade>0.001) {' + #10 +
    '    vec3 swell=waterSwell(p,t,scale,pixelXZ)*sea;' + #10 +
    '    crest=swell.x*broadFade;' + #10 +
    '    n0=normalize(mix(n0,normalize(vec3(-swell.y,1.0,-swell.z)),broadFade));' + #10 +
    '  }' + #10 +
    '  // Capillary ripples shrink more slowly than swell; default sea is exactly 1x.' + #10 +
    '  float microFrequency=max(wave_size,0.05)/(0.55*max(sqrt(scale),0.12));' + #10 +
    '  float mt=time;' + #10 +
    '  float footprint=pixelMetres*microFrequency;' + #10 +
    '  // Separate short wind waves and capillary ripples at sea. Keep local' + #10 +
    '  // coordinates fixed so changing the view cannot move a wave.' + #10 +
    '  float windScale=mix(.85,0.29,ocean),rippleScale=mix(2.1,1.58,ocean);' + #10 +
    '  float microFade=1.0-smoothstep(0.08,0.5,footprint*mix(1.,0.309,ocean));' + #10 +
    '  vec3 detail=vec3(0);' + #10 +
    '  float glitterNoise=0.5;' + #10 +
    '  if (microFade>0.001) {' + #10 +
    '    vec2 a=waterCoordinates(xz,windScale*microFrequency)+vec2(mt*0.55,mt*0.32);' + #10 +
    '    vec2 b=waterCoordinates(xz,rippleScale*microFrequency)+vec2(-mt*0.4,mt*0.5);' + #10 +
    '    vec3 fa=waterFbm(a,footprint*windScale);' + #10 +
    '    vec3 fb=waterFbm(b,footprint*rippleScale);' + #10 +
    '    // Evaluate the derivatives with the height, without forward differences.' + #10 +
    '    vec2 slope=fa.yz*.085+fb.yz*.0945;' + #10 +
    '    detail=vec3(-slope.x,0.,-slope.y)*1.25*(sea*.6+.4)*microFade*mix(1.,0.835,ocean);' + #10 +
    '    glitterNoise=fb.x*.5+.5;' + #10 +
    '  }' + #10 +
    '  vec3 N=normalize(n0+detail);rzWaterRequest=vec4(N*.5+.5,1.0);' + #10 +
    '  if(rz_capture>.5)return;' + #10 +
    '  vec3 V=normalize(gWaterToCamera);' + #10 +
    '  vec3 L=normalize(gc_SunDirToward);' + #10 +
    '  float daylight=smoothstep(0.0,0.42,asin(clamp(L.y,-1.0,1.0)));' + #10 +
    '  float sunVisible=smoothstep(-0.03,0.02,L.y);' + #10 +
    '  vec3 deep=mix(vec3(0.02,0.045,0.075),vec3(0.015,0.09,0.11),daylight);' + #10 +
    '  vec3 shallow=mix(vec3(0.09,0.15,0.2),vec3(0.06,0.32,0.36),daylight);' + #10 +
    '  float inland=(1.-smoothstep(.12,.77,scale))*daylight;' + #10 +
    '  deep=mix(deep,vec3(.011,.072,.113),ocean*daylight);' + #10 +
    '  shallow=mix(shallow,vec3(.051,.242,.291),ocean*daylight);' + #10 +
    '  deep=mix(deep,vec3(.051,.105,.114),inland);' + #10 +
    '  shallow=mix(shallow,vec3(.158,.288,.285),inland);' + #10 +
    '  vec3 zenith=mix(vec3(0.03,0.05,0.16),vec3(0.07,0.2,0.42),daylight);' + #10 +
    '  vec3 sun=mix(vec3(1,0.42,0.14),vec3(1,0.93,0.8),daylight)*mix(2.6,1.6,daylight)*sunVisible;' + #10 +
    '  // Crest transmission belongs to a grazing view through the wave.' + #10 +
    '  // From above, it must not paint a high-contrast checkerboard on deep sea.' + #10 +
    '  float transmission=1.0-smoothstep(0.2,0.85,max(V.y,0.0));' + #10 +
    '  vec3 body=mix(deep,shallow,clamp(crest*0.35*mix(0.12,1.0,transmission)*(1.-.51*farSea)+0.45,0.0,1.0));' + #10 +
    '  body+=mix(shallow,sun,0.5)*pow(max(dot(V,L),0.0),3.0)*max(crest,0.0)*0.18*sunVisible*transmission;' + #10 +
    '  vec3 rawR=reflect(-V,N);vec3 R=rawR; R.y=max(R.y,0.04); R=normalize(R);' + #10 +
    '  vec3 horizon=rzWaterHorizon(R,L);' + #10 +
    '  float oldSky=pow(max(R.y,0.0),0.42);' + #10 +
    '  // Filter the horizon angularly: an unresolved tilted normal must not' + #10 +
    '  // turn the full horizon contrast into a broad opaque stripe.' + #10 +
    '  float roughHorizon=smoothstep(-.08,.85,rawR.y);' + #10 +
    '  vec3 sky=mix(horizon,zenith,mix(oldSky,roughHorizon,rz_surface.z));' + #10 +
    '  // At grazing incidence the slopes facing away from the viewer reflect' + #10 +
    '  // other waves. Average that darker radiance as the normals disappear.' + #10 +
    '  float behind=1.-smoothstep(-.095-.11*farSea,.048+.11*farSea,rawR.y);' + #10 +
    '  float shadow=mix(behind,.52,farSea);' + #10 +
    '  vec3 trough=mix(body,horizon*vec3(.29,.50,.61),.38);' + #10 +
    '  sky=mix(sky,trough,ocean*shadow*(.52+.25*grazingSea));' + #10 +
    '  float sr=max(dot(R,L),0.0);' + #10 +
    '  sky+=sun*(pow(sr,180.0)*0.18+rzSunDisc(R,L)*30.0);' + #10 +
    '  float fresnel=0.02+0.98*pow(1.0-clamp(dot(N,V),0.0,1.0),5.0);' + #10 +
    '  float unresolved=max(filtered,.47*(1.-microFade));' + #10 +
    '  // Integrate the missing capillary band separately. Its variance should' + #10 +
    '  // not erase the longer, still resolved, reflection of the sky.' + #10 +
    '  unresolved=mix(unresolved,max(filtered,.24*(1.-microFade)),ocean);' + #10 +
    '  float flatF=pow(1.-clamp(V.y,0.,1.),5.);' + #10 +
    '  fresnel=mix(fresnel,.023+.895*flatF,mix(.81,.76,ocean)*unresolved);' + #10 +
    '  vec3 color=mix(body,rzRippleEnvironment(sky,rawR.y),fresnel);' + #10 +
    '  vec3 H=normalize(L+V);' + #10 +
    '  float nh=max(dot(N,H),0.0);' + #10 +
    '  color+=sun*(pow(nh,500.0)*mix(0.4,3.4,glitterNoise)*microFade+pow(nh,48.0)*0.12);' + #10 +
    '  if (crest>1.0) {' + #10 +
    '    float foamNoise=waterFbm(waterCoordinates(xz,1.1*microFrequency)+vec2(mt*0.22,mt*0.14),footprint*1.1).x*0.5+0.5;' + #10 +
    '    float foam=smoothstep(0.5,0.95,foamNoise)*smoothstep(1.0,2.0,crest);' + #10 +
    '    color=mix(color,vec3(0.82,0.88,0.9),clamp(foam*0.85,0.0,1.0));' + #10 +
    '  }' + #10 +
    '  // The game''s atmospheric fog runs after this plug; no demo-plane edge fade.' + #10 +
    '#ifdef RZ_SHOALS' + #10 +
    '  rzShoal(color,shore,xz,N.xz,V,time,pixelMetres);' + #10 +
    '#endif' + #10 +
    '  rzWakeTint(color,pixelMetres);' + #10 +
    '  fragment_color=vec4(color,1.0);' + #10 +
    '}' + #10;

{
 TWaterCompositeShader — реализация «шейдера композита» для воды.
 Состояние (эффекты отдельных сцен, поля time, общие часы) и весь lifecycle
 (ApplyToShape/Tick/Clear/Instance) живут в базовом TCompositeShader;
 здесь — только построение GLSL-эффекта и вертикальный подъём.
 }

function TWaterCompositeShader.ShoreSource(const Effect: TEffectNode): AnsiString;
begin
  Result:='';
end;

function TWaterCompositeShader.BuildEffect: TEffectNode;
var
  PartVertex, PartFrag: TEffectPartNode;
  TimeField: TSFFloat;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1828);{$ENDIF}
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  { даёт position_eye_to_world_space() — как в шейдере окон домов }
  Result.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  { ApplyToShape attaches this effect to one scene-owned appearance. }

  PartVertex := TEffectPartNode.Create;
  PartVertex.ShaderType := stVertex;
  PartVertex.Contents   := WATER_VERTEX_GLSL;

  PartFrag := TEffectPartNode.Create;
  PartFrag.ShaderType := stFragment;
  { The effect shares the ground mesh with roads. Only override actual water:
    a zero request on dry material would erase the ground effect's puddles. }
  { CGE prepends effect parts while assembling the final shader. Keep shared
    declarations/helpers and their callers in one part: a separate noise part
    placed water_skip_zero after its use in the linked ground shader. }
  PartFrag.Contents   := RTX_MATERIAL_GLSL+SUN_DISC_GLSL+WATER_SKY_GLSL+WATER_NOISE_GLSL+
    ShoreSource(Result)+WATER_FRAGMENT_GLSL+#10+
    '#ifndef RZ_EMISSION_UNIFORM' + #10 +
    '#define RZ_EMISSION_UNIFORM' + #10 +
    'uniform bool castle_ScreenEmission;' + #10 +
    '#endif' + #10 +
    { Open-water material is also used for colour styling without an RTX probe. }
    'void PLUG_fragment_end(inout vec4 color){' + #10 +
    '  if(abs(water_mat_id-20.)<.5){' + #10 +
    '    if(rz_capture>.5)color=rzWaterRequest;' + #10 +
    '    else if(castle_ScreenEmission && rz_surface.w<=.55)color.a=235./255.;' + #10 +
    '  }' + #10 +
    '}';
  AttachRtxMaterial(Result);
  AttachSceneLighting(Result,False,True);
  BindDaylight(Result);
  BindWaterWakes(Result);

  Result.SetParts([PartVertex, PartFrag]);

  { 'time' — общие часы анимации; отдаём базовому классу для Tick. }
  TimeField := TSFFloat.Create(Result, True, 'time', 0.0);
  Result.AddCustomField(TimeField);
  { The field is declared by the ground effect. Without this water effect its
    GL default is zero, retaining the atlas/PBR fallback. No global mode race. }
  Result.AddCustomField(TSFFloat.Create(Result, True, 'gc_water_color_replaced',
    Ord(GetEnvironmentVariable('REZVIVO_LEGACY_WATER_GROUND') <> '1')));
  Result.AddCustomField(TSFFloat.Create(Result, True, 'water_skip_zero',
    Ord(GetEnvironmentVariable('REZVIVO_LEGACY_ZERO_WEIGHTS') <> '1')));
  SetTimeField(TimeField);

  { 'wave_size' — FBM micro spatial frequency (меньше = крупнее рябь). }
  Result.AddCustomField(TSFFloat.Create(Result, True, 'wave_size',
    WaterWaveSizeActive));
  { 'sea_state' — Open Sea intensity 0..1 (0.45 ≈ demo "Sea State 45"). }
  Result.AddCustomField(TSFFloat.Create(Result, True, 'sea_state',
    WaterSeaStateActive));
  { Ветер: windSpeedAt() / uWind* — из composite FS, не дублируем. }
end;

procedure TWaterCompositeShader.Tick(SecondsElapsed: Single);
begin
  if WorldSnowCover<=0.55 then inherited Tick(SecondsElapsed);
end;

function TWaterCompositeShader.MeshLift: Single;
begin
  Result := WaterLevelLiftActive;
end;

function WaterFilmGLSL: string;
begin
  { CGE links ground and water as separate shader objects. A preprocessor
    guard alone cannot prevent duplicate functions between objects. }
  Result := StringReplace(StringReplace(WATER_SKY_GLSL,'rzHorizon',
    'gpHorizon',[rfReplaceAll]),'rzWaterHorizon','gpWaterHorizon',[rfReplaceAll]) +
    'uniform float gp_time;' + #10 +
    'vec3 gpWaterFilmNormal(vec2 p,float pixelMetres,vec3 groundN){' + #10 +
    '    // Millimetric capillary ripples. No ocean swell or displacement on asphalt.' + #10 +
    '    p=mod(p,4096.0);' + #10 +
    '    float aa=1.0-smoothstep(.025,.15,pixelMetres);' + #10 +
    '    vec2 wave=vec2(cos(dot(p,vec2(12.1,8.4))-gp_time*1.8),' + #10 +
    '                   cos(dot(p,vec2(-9.3,17.6))+gp_time*2.1));' + #10 +
    '    return normalize(groundN+vec3(wave.x*.006,0.0,wave.y*.006)*aa);' + #10 +
    '}' + #10 +
    'vec3 gpWaterFilm(vec3 road,vec3 N,vec3 V,vec3 L){' + #10 +
    '    float daylight=smoothstep(0.0,.42,asin(clamp(L.y,-1.0,1.0)));' + #10 +
    '    vec3 R=reflect(-V,N);' + #10 +
    '    vec3 sky=gpWaterHorizon(R,L);' + #10 +
    '    sky=mix(sky,mix(vec3(.03,.05,.16),vec3(.07,.20,.42),daylight),pow(max(R.y,0.0),.42));' + #10 +
    '    float fresnel=.02+.98*pow(1.0-clamp(dot(N,V),0.0,1.0),5.0);' + #10 +
    '    // Transparent water: the darkened road and its markings remain underneath.' + #10 +
    '    vec3 water=mix(road*.68,gpEnvironment(sky),fresnel);' + #10 +
    '    float glint=pow(max(dot(N,normalize(V+L)),0.0),650.0);' + #10 +
    '    return water+vec3(1.0,.94,.83)*glint*.35*smoothstep(-.03,.03,L.y);' + #10 +
    '}' + #10;
end;

{ ----- обёртки над общим диспетчером (см. интерфейс) ----- }

procedure PrepareWaterScale(out Dest: TPreparedWaterScale; const Rec: TTileMeshRec; VertexCount: Integer);
var I: Integer;
begin
  Dest := Default(TPreparedWaterScale);
  for I := 0 to Min(High(Rec.MatIds),VertexCount-1) do
    if Rec.MatIds[I] = 20 then
    begin
      if Dest.Values = nil then SetLength(Dest.Values,VertexCount);
      if (I < Length(Rec.WaterScale)) and (Rec.WaterScale[I] <> 0) then
        Dest.Values[I] := Abs(Rec.WaterScale[I])
      else Dest.Values[I] := 0.01;
    end;
  if UseAttributeRuns then Dest.Runs.Pack(Dest.Values,1);
end;

procedure AttachWaterScale(Shape: TShapeNode; const Rec: TTileMeshRec; VertexCount: Integer; OriginX, OriginZ, Kx: Double; Prepared: PPreparedWaterScale);
var
  Local: TPreparedWaterScale;
  A: TStaticFloatAttribute;
  Geo: TIndexedFaceSetNode;
  E: TEffectNode;
  Part: TEffectPartNode;
  Hi, Lo: TVector2;
begin
  if (Shape = nil) or not (Shape.Geometry is TIndexedFaceSetNode) then Exit;
  if Prepared = nil then begin
    PrepareWaterScale(Local, Rec, VertexCount);
    Prepared := @Local;
  end;
  if (Prepared^.Values=nil) and (Prepared^.Runs.Count=0) then Exit;
  Geo := Shape.Geometry as TIndexedFaceSetNode;
  A := TStaticFloatAttribute.Create;
  A.NameField := 'waterScale'; A.NumComponents := 1;
  A.Attach(Prepared^.Runs,Prepared^.Values,True);
  Geo.FdAttrib.Add(A);
  Hi := Vector2(OriginX,OriginZ);
  Lo := Vector2(OriginX-Double(Hi.X),OriginZ-Double(Hi.Y));
  E := TEffectNode.Create; E.Language := slGLSL;
  Part := TEffectPartNode.Create; Part.ShaderType := stFragment;
  Part.Contents := '// Per-tile compensated water phase origin'; E.SetParts([Part]);
  E.AddCustomField(TSFVec2f.Create(E,True,'waterOriginHi',Hi));
  E.AddCustomField(TSFVec2f.Create(E,True,'waterOriginLo',Lo));
  ShareEffectProgram(E);
  (Shape.Appearance as TAppearanceNode).FdEffects.Add(E);
end;

procedure WaterShaderTick(SecondsElapsed: Single);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1016);{$ENDIF}
  CompositeShaderTickAll(SecondsElapsed);
end;

procedure ClearWaterShaderRegistry;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1017);{$ENDIF}
  CompositeShaderClearAll;
end;

function WaterShaderFieldCount: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1829);{$ENDIF}
  Result := CompositeShaderLiveCount;
end;

function WaterShaderClock: Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1830);{$ENDIF}
  Result := CompositeShaderMaxClock;
end;

end.

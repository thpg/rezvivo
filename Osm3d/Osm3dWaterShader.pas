unit Osm3dWaterShader;

{ overflow/range-проверки выключены намеренно: хеши/упаковка битов рассчитывают на заворот }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses Osm3dStaticGeometry,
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
  public
    function MeshLift: Single; override;
    procedure Tick(SecondsElapsed: Single); override;
  end;

{ Per-frame / teardown / диагностика — тонкие обёртки над общим
  диспетчером Osm3dCompositeShader. Сохранены, потому что их зовёт
  Osm3dStreamingMap; теперь они покрывают ВСЕ «шейдеры композита», а не
  только воду (новые шейдеры тикаются автоматически). }
procedure AttachWaterScale(Shape: TShapeNode; const Rec: TTileMeshRec; VertexCount: Integer; OriginX, OriginZ, Kx: Double);
procedure WaterShaderTick(SecondsElapsed: Single);
procedure ClearWaterShaderRegistry;
function WaterShaderFieldCount: Integer;
function WaterFilmGLSL: string;
function WaterShaderClock: Single;

implementation

uses
  CastleEffectSharing, Osm3dRtxMaterials, Osm3dSunSky, Osm3dStudioSettings, Osm3dSceneLighting
;

{
 GLSL SOURCES — embedded, no external files.
 }

{ Reference: Open Sea / Realtime Ocean, supplied as a visual reference.
  https://qdtipu6rd2myk.ok.kimi.link/.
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
    '  vec3 a=vec3(.006,.004,.0026);' + #10 +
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
    'void PLUG_fragment_modify(inout vec4 fragment_color) {' + #10 +
    '  if (abs(water_mat_id-20.0)>=0.5) return;' + #10 +
    '  if(rz_surface.w>.55){' + #10 +
    '    // Solid ice has no wave normals or moving reflection requests.' + #10 +
    '    if(rz_capture>.5)return;' + #10 +
    '    vec2 iceXZ=water_data.xy;' + #10 +
    '    float frost=waterNoise(waterCoordinates(iceXZ,.13));' + #10 +
    '    float ridge=abs(waterNoise(waterCoordinates(iceXZ,.23))+.12*frost);' + #10 +
    '    float footprint=max(length(dFdx(iceXZ)),length(dFdy(iceXZ)));' + #10 +
    '    float seam=(1.-smoothstep(.006,.028+.14*footprint,ridge))*(1.-smoothstep(.07,.65,footprint));' + #10 +
    '    vec3 ice=mix(vec3(.47,.60,.69),vec3(.66,.77,.82),smoothstep(-.38,.42,frost));' + #10 +
    '    ice=mix(ice,vec3(.86,.91,.93),seam*.56);' + #10 +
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
    '  float sea=0.25+1.5*clamp(sea_state,0.0,1.0);' + #10 +
    '  // Only cull the entire spectrum when even the longest crests are far away.' + #10 +
    '  float broadFade=1.0-smoothstep(3.,16.,pixelMetres/scale);' + #10 +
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
    '  float microFade=1.0-smoothstep(0.08,0.5,footprint);' + #10 +
    '  vec3 detail=vec3(0);' + #10 +
    '  float glitterNoise=0.5;' + #10 +
    '  if (microFade>0.001) {' + #10 +
    '    vec2 a=waterCoordinates(xz,0.85*microFrequency)+vec2(mt*0.55,mt*0.32);' + #10 +
    '    vec2 b=waterCoordinates(xz,2.1*microFrequency)+vec2(-mt*0.4,mt*0.5);' + #10 +
    '    vec3 fa=waterFbm(a,footprint*.85);' + #10 +
    '    vec3 fb=waterFbm(b,footprint*2.1);' + #10 +
    '    // Evaluate the derivatives with the height, without forward differences.' + #10 +
    '    vec2 slope=fa.yz*.085+fb.yz*.0945;' + #10 +
    '    detail=vec3(-slope.x,0.,-slope.y)*1.25*(sea*.6+.4)*microFade;' + #10 +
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
    '  vec3 horizon=mix(vec3(0.85,0.36,0.16),vec3(0.52,0.68,0.82),daylight);' + #10 +
    '  vec3 zenith=mix(vec3(0.03,0.05,0.16),vec3(0.07,0.2,0.42),daylight);' + #10 +
    '  vec3 sun=mix(vec3(1,0.42,0.14),vec3(1,0.93,0.8),daylight)*mix(2.6,1.6,daylight)*sunVisible;' + #10 +
    '  // Crest transmission belongs to a grazing view through the wave.' + #10 +
    '  // From above, it must not paint a high-contrast checkerboard on deep sea.' + #10 +
    '  float transmission=1.0-smoothstep(0.2,0.85,max(V.y,0.0));' + #10 +
    '  vec3 body=mix(deep,shallow,clamp(crest*0.35*mix(0.12,1.0,transmission)+0.45,0.0,1.0));' + #10 +
    '  body+=mix(shallow,sun,0.5)*pow(max(dot(V,L),0.0),3.0)*max(crest,0.0)*0.18*sunVisible*transmission;' + #10 +
    '  vec3 rawR=reflect(-V,N);vec3 R=rawR; R.y=max(R.y,0.04); R=normalize(R);' + #10 +
    '  float oldSky=pow(max(R.y,0.0),0.42);' + #10 +
    '  // Filter the horizon angularly: an unresolved tilted normal must not' + #10 +
    '  // turn the full horizon contrast into a broad opaque stripe.' + #10 +
    '  float roughHorizon=smoothstep(-.08,.85,rawR.y);' + #10 +
    '  vec3 sky=mix(horizon,zenith,mix(oldSky,roughHorizon,rz_surface.z));' + #10 +
    '  float sr=max(dot(R,L),0.0);' + #10 +
    '  sky+=sun*(pow(sr,180.0)*0.18+rzSunDisc(R,L)*30.0);' + #10 +
    '  float fresnel=0.02+0.98*pow(1.0-clamp(dot(N,V),0.0,1.0),5.0);' + #10 +
    '  vec3 color=mix(body,rzEnvironment(sky),fresnel);' + #10 +
    '  vec3 H=normalize(L+V);' + #10 +
    '  float nh=max(dot(N,H),0.0);' + #10 +
    '  color+=sun*(pow(nh,500.0)*mix(0.4,3.4,glitterNoise)*microFade+pow(nh,48.0)*0.12);' + #10 +
    '  if (crest>1.0) {' + #10 +
    '    float foamNoise=waterFbm(waterCoordinates(xz,1.1*microFrequency)+vec2(mt*0.22,mt*0.14),footprint*1.1).x*0.5+0.5;' + #10 +
    '    float foam=smoothstep(0.5,0.95,foamNoise)*smoothstep(1.0,2.0,crest);' + #10 +
    '    color=mix(color,vec3(0.82,0.88,0.9),clamp(foam*0.85,0.0,1.0));' + #10 +
    '  }' + #10 +
    '  // The game''s atmospheric fog runs after this plug; no demo-plane edge fade.' + #10 +
    '  fragment_color=vec4(color,1.0);' + #10 +
    '}' + #10;

{
 TWaterCompositeShader — реализация «шейдера композита» для воды.
 Состояние (эффекты отдельных сцен, поля time, общие часы) и весь lifecycle
 (ApplyToShape/Tick/Clear/Instance) живут в базовом TCompositeShader;
 здесь — только построение GLSL-эффекта и вертикальный подъём.
 }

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
  PartFrag.Contents   := RTX_MATERIAL_GLSL+SUN_DISC_GLSL+WATER_NOISE_GLSL+
    WATER_FRAGMENT_GLSL+#10+
    'void PLUG_fragment_end(inout vec4 color){if(rz_capture>.5 && abs(water_mat_id-20.0)<.5)color=rzWaterRequest;}';
  AttachRtxMaterial(Result);
  AttachSceneLighting(Result,False,True);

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
  Result :=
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
    '    vec3 sky=mix(vec3(.85,.36,.16),vec3(.52,.68,.82),daylight);' + #10 +
    '    sky=mix(sky,mix(vec3(.03,.05,.16),vec3(.07,.20,.42),daylight),pow(max(R.y,0.0),.42));' + #10 +
    '    float fresnel=.02+.98*pow(1.0-clamp(dot(N,V),0.0,1.0),5.0);' + #10 +
    '    // Transparent water: the darkened road and its markings remain underneath.' + #10 +
    '    vec3 water=mix(road*.68,gpEnvironment(sky),fresnel);' + #10 +
    '    float glint=pow(max(dot(N,normalize(V+L)),0.0),650.0);' + #10 +
    '    return water+vec3(1.0,.94,.83)*glint*.35*smoothstep(-.03,.03,L.y);' + #10 +
    '}' + #10;
end;

{ ----- обёртки над общим диспетчером (см. интерфейс) ----- }

procedure AttachWaterScale(Shape: TShapeNode; const Rec: TTileMeshRec; VertexCount: Integer; OriginX, OriginZ, Kx: Double);
var
  Values: array of Single;
  A: TFloatVertexAttributeNode;
  I: Integer;
  HasWater: Boolean;
  Geo: TIndexedFaceSetNode;
  E: TEffectNode;
  Part: TEffectPartNode;
  Hi, Lo: TVector2;
begin
  if (Shape = nil) or not (Shape.Geometry is TIndexedFaceSetNode) then Exit;
  Geo := Shape.Geometry as TIndexedFaceSetNode;
  HasWater := False;
  for I := 0 to High(Rec.MatIds) do
    if Rec.MatIds[I] = 20 then begin HasWater := True; Break end;
  if not HasWater then Exit;
  SetLength(Values,VertexCount);
  for I := 0 to Min(High(Rec.MatIds),VertexCount-1) do
    if Rec.MatIds[I] = 20 then
    begin
      if (I < Length(Rec.WaterScale)) and (Rec.WaterScale[I] <> 0) then
        Values[I] := Abs(Rec.WaterScale[I])
      else Values[I] := 0.01;
    end;
  A := TFloatVertexAttributeNode.Create;
  A.NameField := 'waterScale'; A.NumComponents := 1;
  AssignStaticField(A.FdValue, Values); Geo.FdAttrib.Add(A);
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

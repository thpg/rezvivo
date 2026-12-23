{ Bicycle finishes share the host's optional reflection pass through a small
  bridge. No per-bike captures; normal lighting supplies direct sunlight. }
unit BikeSurfaceMaterial;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes;
type
  TBikeSurfaceFinish = (bsfPlain, bsfMetalflake, bsfChrome, bsfPaint, bsfTire, bsfAnodized, bsfBrushed);
  TBikeColorRole = (bcrNone, bcrFrame, bcrAccent, bcrRim, bcrSuspension);
  TBikeReflectionBinder = procedure(Effect:TEffectNode);
{ Optional application bridge. Standalone editors keep the environment
  fallback and do not depend on the world's renderer or OpenGL resources. }
procedure RegisterBikeReflectionShader(const Shader:String;Binder:TBikeReflectionBinder);
function CreateBikeSurfaceMaterial(const Color, Spec: TVector3;
  Shininess: Single; Finish: TBikeSurfaceFinish;
  Role:TBikeColorRole=bcrNone): TAppearanceNode;
function BikeColorMaterialName(Role:TBikeColorRole):String;
implementation
uses SysUtils, SceneDaylight, X3DFields, CastleRenderOptions, CastleEffectSharing;
var ReflectionShader:String;ReflectionBinder:TBikeReflectionBinder;
const
  ReflectionFallback =
    'vec3 bike_environment(vec3 fallback,float distance2,float rough){return fallback;}'#10+
    'bool bike_capturing(){return false;}'#10+
    'void bike_capture(inout vec4 color,vec3 n,float distance2,float rough){}'#10;
  SurfaceFragment =
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'uniform float bike_surface_f0,bike_surface_roughness;'#10+
    'uniform vec4 rz_daylight;'#10+
    'vec3 bike_surface_view=vec3(0,0,1),bike_surface_normal=vec3(0,1,0);'#10+
    'float bike_surface_range2=1.e6;'#10+
    'void bike_surface_eye(vec4 p,vec3 n){'#10+
    ' bike_surface_range2=dot(p.xyz,p.xyz);'#10+
    ' bike_surface_view=normalize(direction_eye_to_world_space(-p.xyz));'#10+
    ' bike_surface_normal=normalize(direction_eye_to_world_space(n));}'#10+
    'void PLUG_material_occlusion(inout vec4 color){'#10+
    ' if(bike_capturing())return;'#10+
    ' vec3 r=reflect(-bike_surface_view,bike_surface_normal);'#10+
    ' vec3 light=mix(vec3(1.),vec3(1.,.79,.57),rz_daylight.x);'#10+
    ' light=mix(light,vec3(.058,.093,.162),rz_daylight.y);'#10+
    ' float clear=1.-smoothstep(.285,.55,bike_surface_roughness);'#10+
    ' float horizon=smoothstep(-.07,.15,r.y);'#10+
    ' vec3 ground=vec3(.096,.084,.071);'#10+
    ' vec3 environment=mix(ground,vec3(.49,.62,.82),horizon);'#10+
    ' float skyBand=exp2(-abs(r.y-.30)*mix(12.,46.,clear));'#10+
    ' float cloud=exp2(-abs(r.y-.74)*mix(10.,23.,clear));'#10+
    ' environment+=vec3(1.05,1.08,1.13)*skyBand+vec3(.34)*cloud;'#10+
    ' environment=mix(environment,vec3(.27,.31,.36),bike_surface_roughness*bike_surface_roughness);'#10+
    ' environment*=light;'#10+
    ' vec3 reflected=mix(environment,bike_environment(environment,bike_surface_range2,bike_surface_roughness),.6+.32*clear);'#10+
    ' float nv=clamp(dot(bike_surface_normal,bike_surface_view),0.0,1.0);'#10+
    ' float fresnel=bike_surface_f0+(1.0-bike_surface_f0)*pow(1.0-nv,5.0);'#10+
    ' float coating=1.-step(.4,bike_surface_f0);'#10+
    ' float streak=clear*coating*(.118*skyBand+.039*cloud);'#10+
    ' vec3 facing=mix(ground,vec3(.51,.62,.74),.5+.46*bike_surface_normal.y);'#10+
    ' color.rgb+=reflected*fresnel+light*(streak+facing*(.088*coating*(1.-clear)));'#10+
    '}'#10+
    { The application supplies capture output after gamma/fog/tone mapping. }
    'void PLUG_fragment_end(inout vec4 color){bike_capture(color,bike_surface_normal,bike_surface_range2,bike_surface_roughness);}'#10;
  { Filter the fine flecks and small splash marks in the local coordinates
    of the coated tube. Their contrast vanishes before the pixel footprint
    reaches the spacing of the large flecks. }
  ClearCoatFragment =
    'varying vec3 bike_paint_position;'#10+
    'float coatScatter=0.,coatSpeck=0.;'#10+
    'float coatSeed(vec3 p){'#10+
    ' p=fract(p*vec3(.11369,.13787,.1031));p+=dot(p,p.yzx+17.17);'#10+
    ' return fract((p.x+p.y)*p.z);}'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' bike_surface_eye(p,n);'#10+
    '#if !defined(GL_ES) || (__VERSION__ >= 300)'#10+
    ' vec3 q=bike_paint_position*706.;'#10+
    ' q=mat3(.8,.6,0.,-.48,.64,.6,.36,-.48,.8)*q;'#10+
    ' float width=length(fwidth(q));'#10+
    ' float nearWeight=1.-smoothstep(.45,1.65,width);'#10+
    ' vec3 cell=fract(q)-.5;'#10+
    ' float m=coatSeed(floor(q));'#10+
    ' cell-=.42*(fract(m*vec3(19.2,46.6,132.7))-.5);'#10+
    ' float speck=1.-smoothstep(.007,.085,dot(cell,cell));'#10+
    ' coatScatter=nearWeight*speck*smoothstep(.46,.93,m);'#10+
    ' vec3 s=vec3(q.x+.34*q.y,q.y-.28*q.z,q.z+.15*q.x)*.59;'#10+
    ' vec3 c=fract(s)-.5;'#10+
    ' float wet=1.-smoothstep(.012,.153,dot(c,c));'#10+
    ' coatSpeck=wet*smoothstep(.955,.997,coatSeed(floor(s)))*(1.-smoothstep(.85,2.4,width));'#10+
    '#endif'#10+
    '}'#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'#10+
    ' c.rgb*=1.+.31*coatScatter;'#10+
    ' c.rgb=mix(c.rgb,vec3(.19,.132,.076),coatSpeck*.23);'#10+
    '}'#10+
    'void PLUG_material_specular(inout vec3 s){'#10+
    ' s=mix(s,vec3(.76),coatScatter*.54)*(1.-.44*coatSpeck);}'#10;
  SmoothSurfaceFragment =
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){bike_surface_eye(p,n);}'#10;
  { Wheel rubber is too rough for sharp environment capture. Give it
    broad skylight and a restrained grazing sheen. The painted rim keeps
    the shared world reflection, with a much smoother grazing lobe. }
  WheelVertex =
    'varying vec4 wheelRest;'#10+
    'void PLUG_vertex_object_space(inout vec4 vertex,inout vec3 normal){'#10+
    ' float section=dot(normal.xy,vertex.xy)/max(.0001,length(vertex.xy));'#10+
    ' wheelRest=vec4(vertex.xyz,clamp(section,-1.,1.));}'#10;
  WheelFragment =
    'vec3 direction_eye_to_world_space(vec3 d);'#10+
    'uniform float bike_surface_roughness,bike_surface_f0;uniform vec4 rz_daylight;'#10+
    'varying vec4 wheelRest;'#10+
    'float wheelTexture=0.,wheelPrint=0.,wheelMark=0.,wheelDust=0.,wheelGloss=0.;'#10+
    '// Small sidewall mould, read in the direction of rotation on either side.'#10+
    '// Dimensions are local to the tyre. No extra mesh or sampler is needed.'#10+
    'float wbLetter(vec2 q,float aa){'#10+
    ' float id=floor(q.x);'#10+
    ' vec2 p=vec2(fract(q.x)-.5,q.y);'#10+
    ' float x=abs(p.x),y=abs(p.y),d=.8;'#10+
    ' if(id<.5){'#10+
    '   float bowl=abs(length(vec2(p.x*1.03,(p.y-.205)*1.41))-.28);'#10+
    '   d=min(abs(p.x+.27),max(bowl,-p.y-.015));'#10+
    '   d=min(d,max(abs(p.x+.66*p.y),p.y));'#10+
    ' }else if(id<1.5){'#10+
    '   d=min(abs(p.x+.27),max(min(abs(y-.4),y),p.x-.28));'#10+
    ' }else if(id<2.5){'#10+
    '   d=min(max(abs(y-.40),x-.28),abs(p.x-.68*p.y));'#10+
    ' }else if(id<3.5 || (id>=5. && id<6.)){'#10+
    '   d=abs(x-.17-.34*p.y);'#10+
    ' }else if(id<5.)d=x;'#10+
    ' else d=abs(length(p*vec2(1.33,1.))-.398);'#10+
    ' return 1.-smoothstep(.085-aa,.085+aa,max(d,y-.398));'#10+
    '}'#10+
    'float wbSeed(vec2 p){'#10+
    ' vec3 v=fract(p.xyx*vec3(.1031,.11369,.13787));'#10+
    ' v+=dot(v,v.zxy+31.71);return fract((v.x+v.z)*v.y);'#10+
    '}'#10+
    'vec3 wbN=vec3(0,1,0),wbV=vec3(0,0,1);float wbRange2=1.e6;'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    ' wbV=normalize(direction_eye_to_world_space(-p.xyz));'#10+
    ' wbRange2=dot(p.xyz,p.xyz);'#10+
    ' wbN=normalize(direction_eye_to_world_space(n));'#10+
    '#if !defined(GL_ES) || (__VERSION__ >= 300)'#10+
    ' vec3 q=wheelRest.xyz;'#10+
    ' float r=max(length(q.xy),.0001);'#10+
    ' float a=atan(q.y,q.x);'#10+
    ' float fw=length(fwidth(q));'#10+
    ' float fade=1.-smoothstep(.0012,.0045,fw);'#10+
    ' float textureFade=1.-smoothstep(.00045,.0018,fw);'#10+
    ' float h=wheelRest.w;'#10+
    ' float width=max(.012,.5*fwidth(h));'#10+
    ' if(bike_surface_f0>.3){'#10+
    '   // A spun metal surface reflects different amounts of sky along'#10+
    '   // and across its grooves. The tangent lives in the surface plane.'#10+
    '   vec3 tangent=dFdx(p.xyz)*dFdy(r)-dFdy(p.xyz)*dFdx(r);'#10+
    '   tangent=direction_eye_to_world_space(tangent);'#10+
    '   tangent/=sqrt(max(1.e-28,dot(tangent,tangent)));'#10+
    '   float k=dot(tangent,wbV+vec3(.22,.96,-.18));'#10+
    '   wheelGloss=exp2(-5.4*k*k)*fade;'#10+
    '   float hairline=sin(3670.*r+1.4*q.y/r);'#10+
    '   float buff=.095*hairline*textureFade+.066*sin(780.*r)*fade;'#10+
    '   float hub=smoothstep(.024,.068,r);'#10+
    '   wheelTexture=buff-.44*(1.-hub)*fade;'#10+
    ' }else if(fade>.001){'#10+
    '   float rubber=step(.7,bike_surface_roughness);'#10+
    '   vec2 point=q.xy*vec2(531.,548.);'#10+
    '   float grit=wbSeed(floor(point));'#10+
    '   vec2 cell=fract(point)-.5;'#10+
    '   cell-=.49*(fract(grit*vec2(14.1,29.3))-.5);'#10+
    '   vec2 stain=cell*mix(vec2(.87,1.22),vec2(1.33,.79),fract(grit*47.7));'#10+
    '   float dry=(.42+.58*fract(grit*89.1))*(1.-smoothstep(.002,.075,dot(stain,stain)));'#10+
    '   wheelDust=dry*textureFade*smoothstep(.895,.99,grit)*(1.-smoothstep(.00041,.00115,fw));'#10+
    '   float fibre=sin(2340.*(q.x+q.y)+1.2*sin(349.*q.y))*sin(1750.*(q.y-q.x));'#10+
    '   wheelTexture=.034*textureFade*fibre;'#10+
    '   if(rubber>.5){'#10+
    '     float seam=1.-smoothstep(.004,.041+width,abs(h-.53));'#10+
    '     float belt=1.-smoothstep(.010,.060+width,abs(h-.73));'#10+
    '     float oblique=sin(a*128.+abs(q.z)*470.);'#10+
    '     float tread=smoothstep(.74,.97,oblique)*smoothstep(.28,.65,h);'#10+
    '     wheelTexture+=fade*(-.17*seam-.11*belt-.20*tread)+.086*textureFade*(grit-.5);'#10+
    '     float u=(fract(a*.318309886+.82)-.5)*sign(-q.z);'#10+
    '     float v=(h-.228)*2.46;'#10+
    '     vec2 word=vec2(104.*u+3.5-.16*v,v);'#10+
    '     if(abs(v)<.95 && word.x>=0. && word.x<7.)'#10+
    '       wheelPrint=wbLetter(word,clamp(fw*104.,.06,.31))*(1.-smoothstep(.0010,.0027,fw));'#10+
    '     float gap=abs(abs(u)-.042);'#10+
    '     float marker=1.-smoothstep(.0018,.0031,gap);'#10+
    '     wheelMark=fade*marker*(1.-smoothstep(.28,.42,abs(v)));'#10+
    '   }'#10+
    ' }'#10+
    '#endif'#10+
    '}'#10+
    'void PLUG_material_occlusion(inout vec4 c){'#10+
    ' if(bike_capturing())return;'#10+
    ' float rubber=step(.7,bike_surface_roughness);'#10+
    ' float nv=abs(clamp(dot(wbN,wbV),-1.,1.));'#10+
    ' vec3 light=mix(vec3(1.),vec3(1.,.83,.69),rz_daylight.x);'#10+
    ' light=mix(light,vec3(.09,.13,.21),rz_daylight.y);'#10+
    ' vec3 sky=vec3(.55,.63,.74)*light, ground=vec3(.145,.132,.122)*light;'#10+
    ' float y=reflect(-wbV,wbN).y;'#10+
    ' vec3 env=mix(ground,sky,smoothstep(-.28,.34,y));'#10+
    ' if(rubber<.5)env=mix(env,bike_environment(env,wbRange2,bike_surface_roughness),.44);'#10+
    ' vec3 diffuse=mix(ground,sky,.5+.47*wbN.y);'#10+
    ' float rim=1.-nv;rim*=rim;rim*=rim;'#10+
    ' if(bike_surface_f0>.3){'#10+
    '   // Ground stainless steel. The captured scene is blurred by the broad lobe.'#10+
    '   vec3 brushed=mix(env,diffuse,.46);'#10+
    '   c.rgb+=brushed*(.37+.39*rim)+light*vec3(.052,.047,.044);'#10+
    '   c.rgb+=light*vec3(.132,.126,.118)*wheelGloss;'#10+
    ' }else{'#10+
    '   c.rgb+=diffuse*mix(.113,.084,rubber) + env*mix(.101+.42*rim,.035+.089*rim,rubber);'#10+
    '   c.rgb+=light*(vec3(.405,.396,.365)*wheelPrint+vec3(.49,.164,.021)*wheelMark);'#10+
    '   c.rgb+=light*vec3(.082,.069,.055)*wheelDust;'#10+
    ' }'#10+
    ' c.rgb*=1.+wheelTexture;}'#10+
    'void PLUG_fragment_end(inout vec4 c){bike_capture(c,wbN,wbRange2,bike_surface_roughness);}'#10;
  PaintVertex =
    'varying vec3 bike_paint_position;'#10+
    'void PLUG_vertex_object_space(inout vec4 vertex,inout vec3 normal){'#10+
    ' bike_paint_position=vertex.xyz;}'#10;
  PaintFragment =
    'varying vec3 bike_paint_position;'#10+
    '#ifdef GL_ES'#10+
    'uniform highp mat3 castle_NormalMatrix;'#10+
    '#else'#10+
    'uniform mat3 castle_NormalMatrix;'#10+
    '#endif'#10+
    'float bike_flake=0.0;'#10+
    'vec3 bike_hash(vec3 p){p=fract(p*vec3(0.1031,0.1030,0.0973));'#10+
    ' p+=dot(p,p.yxz+33.33);return fract((p.xxy+p.yzz)*p.zyx);}'#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
    { Decorative flakes in 2.4 mm cells (the flakes themselves are smaller).
      Keep them anchored to the frame, and filter the contrast as the cells
      become subpixel. A smooth clear coat remains at riding distance.
      Legacy ES 2 retains a smooth metallic coat without derivative calls. }
    '#if !defined(GL_ES) || (__VERSION__ >= 300)'#10+
    ' vec3 q=bike_paint_position*420.0;vec3 footprint=fwidth(q);'#10+
    ' float pixel=max(footprint.x,max(footprint.y,footprint.z));'#10+
    ' float resolve=1.0-smoothstep(0.60,1.65,pixel);'#10+
    ' vec3 h=bike_hash(floor(q));vec3 local=fract(q)-0.5;'#10+
    ' float grain=1.0-smoothstep(0.22,0.52,length(local));'#10+
    ' bike_flake=grain*smoothstep(0.24,0.42,h.x)*resolve;'#10+
    { Perturb in a tangent frame derived from the actual surface. The grain
      is not emissive: it only catches the same lights as the base paint. }
    ' vec3 jitter=castle_NormalMatrix*(h-0.5);'#10+
    ' n=normalize(n+(jitter-n*dot(n,jitter))*bike_flake*0.50);'#10+
    '#endif'#10+
    ' bike_surface_eye(p,n);'#10+
    '}'#10+
    'void PLUG_material_specular(inout vec3 s){s=mix(s,vec3(0.75),bike_flake*0.75);}'#10+
    'void PLUG_material_shininess(inout float s){s=mix(s,96.0,bike_flake);}'#10+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal_eye){'#10+
    { A metal flake also scatters a little light through the tinted coat.
      This enters the lit material, not the final color: flakes stay dark
      in shadow instead of becoming self-lit white dots. }
    ' color.rgb*=1.0+0.28*bike_flake;}'#10;

procedure RegisterBikeReflectionShader(const Shader:String;Binder:TBikeReflectionBinder);
begin ReflectionShader:=Shader;ReflectionBinder:=Binder end;

function BikeColorMaterialName(Role:TBikeColorRole):String;
const Names:array[TBikeColorRole]of String=('','BikeColor_Frame','BikeColor_Accent','BikeColor_Rim','BikeColor_Suspension');
begin Result:=Names[Role] end;

function CreateBikeSurfaceMaterial(const Color, Spec: TVector3;
  Shininess: Single; Finish: TBikeSurfaceFinish;Role:TBikeColorRole): TAppearanceNode;
var Mat:TMaterialNode;Effect:TEffectNode;V,F:TEffectPartNode;Prefix:String;F0,Rough:Single;
begin
  Mat:=TMaterialNode.Create;
  Mat.DiffuseColor:=Color;Mat.SpecularColor:=Spec;Mat.Shininess:=Shininess;
  Mat.X3DName:=BikeColorMaterialName(Role);
  Result:=TAppearanceNode.Create;Result.Material:=Mat;
  if Finish=bsfPlain then Exit;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  Effect.X3DName:='BikeFinish'+IntToStr(Ord(Finish));
  Effect.AddCustomField(TSFInt32.Create(Effect,True,'bike_surface_finish',Ord(Finish)));
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Prefix:=ReflectionFallback;
  if Finish<>bsfTire then begin
    if ReflectionShader<>'' then Prefix:=ReflectionShader;
    if Assigned(ReflectionBinder)then ReflectionBinder(Effect);
  end;
  BindDaylight(Effect);
  if Finish=bsfTire then begin F0:=0.028;Rough:=0.86 end
  else if Finish=bsfBrushed then begin F0:=0.52;Rough:=0.39 end
  else if Finish=bsfAnodized then begin F0:=0.078;Rough:=0.475 end
  else if Finish=bsfChrome then begin F0:=0.72;Rough:=0.08 end
  else begin F0:=0.04;Rough:=0.28 end;
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'bike_surface_f0',F0));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'bike_surface_roughness',Rough));
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
  if (Finish in [bsfTire,bsfBrushed]) or (Role=bcrRim) then begin
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=WheelVertex;
    F.Contents:=Prefix+WheelFragment;Effect.SetParts([V,F]);
  end else if Finish=bsfMetalflake then begin
    Mat.SpecularColor:=Vector3(0.40,0.40,0.40);Mat.Shininess:=0.66;
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=PaintVertex;
    F.Contents:=Prefix+SurfaceFragment+PaintFragment;Effect.SetParts([V,F]);
  end else if Finish=bsfChrome then begin
    { Keep diffuse low; a white diffuse plus reflection clips to flat white. }
    Mat.X3DName:='BikeChromeMaterial';
    Mat.DiffuseColor:=Vector3(0.12,0.13,0.14);
    Mat.SpecularColor:=Vector3(0.85,0.87,0.90);Mat.Shininess:=0.88;
    F.Contents:=Prefix+SurfaceFragment+SmoothSurfaceFragment;Effect.SetParts([F]);
  end else begin
    if Finish=bsfPaint then begin
      Mat.SpecularColor:=Vector3(0.49,0.49,0.49);Mat.Shininess:=0.84;
    end;
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=PaintVertex;
    F.Contents:=Prefix+SurfaceFragment+ClearCoatFragment;Effect.SetParts([V,F]);
  end;
  ShareEffectProgram(Effect);
  Result.FdEffects.Add(Effect);
end;
end.

unit Osm3dSunSky;
{$mode objfpc}{$H+}
interface
uses X3DNodes, X3DFields, CastleVectors;
const
  { Same display-space asymptote for the sky and the outer terrain rings.
    The ray and the sun may both be in world space or both in eye space. }
  SKY_AIR_GLSL =
'vec3 rzHorizon(float sunCos,vec4 light){'+#10+
'    float facing=clamp(sunCos*.5+.5,0.,1.);'+#10+
'    float sunward=facing*facing;sunward*=sunward;'+#10+
'    vec3 clear=mix(vec3(.680,.760,.835),vec3(.862,.855,.808),sunward);'+#10+
'    vec3 dusk=mix(vec3(.663,.576,.641),vec3(1.,.664,.377),sunward);'+#10+
'    dusk+=vec3(.13,.135,.11)*sunward*sunward*sunward*sunward;'+#10+
'    vec3 dark=vec3(.139,.177,.260)+vec3(.030,.021,.014)*sunward;'+#10+
'    // Forward scattering is continuous through the visible terrain edge.'+#10+
'    dusk+=vec3(.118,.118,.098)/(1.+200.*max(0.,1.-sunCos));'+#10+
'    return mix(mix(clear,dusk,light.x),dark,light.y);'+#10+
'}'+#10;
  SUN_DISC_GLSL =
    'float rzSunDisc(vec3 ray,vec3 sun){float a=dot(normalize(ray),normalize(sun));'+#10+
    ' float w=max(fwidth(a),0.000001);return smoothstep(0.9999892-w,0.9999892+w,a)*min(1.,0.0000108/w);}' + #10;
  { Also used by effects layered over this sky, in the same shader. }
  SKY_LIGHT_GLSL =
    '#ifndef RZ_SKY_LIGHT_UNIFORMS'+#10+
    '#define RZ_SKY_LIGHT_UNIFORMS'+#10+
    'uniform vec3 rz_sky_sun;'+#10+
    '#endif'+#10+
    '#ifndef RZ_DAYLIGHT_UNIFORM'+#10+
    '#define RZ_DAYLIGHT_UNIFORM'+#10+
    'uniform vec4 rz_daylight;'+#10+
    '#endif'+#10;
function CreateSunSkyEffect:TEffectNode;
procedure SetSkySun(const LightDirection:TVector3;Visible:Boolean=True);
implementation
uses Classes,SysUtils,SceneDaylight,CastleRenderOptions,CastleEffectSharing;
type
  TSunSkyEffect=class(TEffectNode)
  public
    Direction:TSFVec3f;
    Visibility:TSFFloat;
    constructor Create(const AName:string='';const ABaseUrl:string='');override;
    destructor Destroy;override;
  end;
var Effects:TList;
constructor TSunSkyEffect.Create(const AName:string;const ABaseUrl:string);
var P,V:TEffectPartNode;
begin
  inherited;Language:=slGLSL;
  SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Direction:=TSFVec3f.Create(Self,True,'rz_sky_sun',Vector3(0.4,0.7,-0.5));AddCustomField(Direction);
  Visibility:=TSFFloat.Create(Self,True,'rz_sky_visible',1);AddCustomField(Visibility);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;
  V.Contents:='vec4 position_eye_to_world_space(vec4 position_eye);'+#10+
    'varying vec3 rz_sky_ray;'+#10+
    'void PLUG_vertex_eye_space(const vec4 vertex_eye,const vec3 normal_eye){'+#10+
    ' rz_sky_ray=position_eye_to_world_space(vec4(vertex_eye.xyz,0.0)).xyz;}';
  P:=TEffectPartNode.Create;P.ShaderType:=stFragment;
  BindDaylight(Self);
  BindAnimeMaterial(Self,'rz_painted_sky');
  P.Contents:=SUN_DISC_GLSL+SKY_AIR_GLSL+
    SKY_LIGHT_GLSL+
'uniform float rz_painted_sky;'+#10+
'uniform bool castle_ScreenEmission;'+#10+
'uniform float rz_sky_visible;'+#10+
'varying vec3 rz_sky_ray;'+#10+
'float skyHash(vec3 p){'+#10+
'    p=fract(p*vec3(.1031,.1030,.0973));'+#10+
'    p+=dot(p,p.yxz+33.33);'+#10+
'    return fract((p.x+p.y)*p.z);'+#10+
'}'+#10+
'float stars(vec3 r,float cells){'+#10+
'    vec3 a=abs(r);'+#10+
'    vec2 uv; float face;'+#10+
'    if(a.x>=a.y && a.x>=a.z){uv=r.zy/a.x;face=sign(r.x);}'+#10+
'    else if(a.y>=a.z){uv=r.xz/a.y;face=3.*sign(r.y);}'+#10+
'    else{uv=r.xy/a.z;face=5.*sign(r.z);}'+#10+
'    vec2 g=uv*cells, cell=floor(g);vec3 id=vec3(cell,face);'+#10+
'    float mag=skyHash(id);vec2 offset=vec2(skyHash(id+11.),skyHash(id+31.))*.64+.18;'+#10+
'    float d=length(fract(g)-offset),aa=max(.014,.55*length(fwidth(g)));'+#10+
'    // Use the entire brightness distribution inside the accepted tenth.'+#10+
'    float rank=clamp((mag-.9)*10.,0.,1.);rank*=rank;'+#10+
'    float rad=mix(.018,.069,rank);'+#10+
'    float disc=1.-smoothstep(max(0.,rad-aa),rad+aa,d);'+#10+
'    return step(.90,mag)*(.38+.62*rank)*disc*min(1.,rad/aa);'+#10+
'}'+#10+
'void PLUG_fragment_end(inout vec4 color){'+#10+
'    vec3 r=normalize(rz_sky_ray),L=normalize(rz_sky_sun);'+#10+
'    float h=max(0.,r.y),sunDot=max(0.,dot(r,L));'+#10+
'    float visible=rz_sky_visible*smoothstep(-.035,.015,L.y);'+#10+
'    float warm=rz_daylight.x,night=rz_daylight.y;'+#10+
'    vec3 daylight=color.rgb;'+#10+
'    float cloud=clamp(1.02-3.8*(daylight.b-daylight.r),0.,1.);'+#10+
'    // Blue skylight between the clouds. Preserve the achromatic cloud tops,'+#10+
'    // the common horizon radiance and the authored twilight gradient.'+#10+
'    float clearSky=smoothstep(.04,.275,daylight.b-daylight.r)*smoothstep(.025,.30,h);'+#10+
'    daylight*=mix(vec3(1.),vec3(.785,.922,1.036),clearSky);'+#10+
'    vec3 horizon=rzHorizon(dot(r,L),rz_daylight);'+#10+
'    // Retain cloud structure from both skyboxes. Desaturate towards the'+#10+
'    // horizon where the view ray passes through a much longer air column.'+#10+
'    color.rgb=mix(horizon,daylight,smoothstep(.002,.145,h));'+#10+
'    if(rz_daylight.w>.0001){'+#10+
'        float band=exp(-h*5.7), glow=pow(sunDot,10.)*exp(-h*2.);'+#10+
'        vec3 evening=mix(vec3(.135,.249,.475),vec3(.73,.393,.386),band);'+#10+
'        evening+=vec3(.41,.19,.018)*glow;'+#10+
'        float density=smoothstep(.03,.24,h)*cloud;'+#10+
'        vec3 litCloud=mix(vec3(.355,.353,.513),vec3(1.,.575,.346),clamp(.65*band+glow,0.,1.));'+#10+
'        evening=mix(evening,litCloud,density*.75);'+#10+
'        vec3 dark=mix(vec3(.012,.022,.066),vec3(.139,.177,.260),exp(-h*4.8));'+#10+
'        dark+=vec3(.039,.039,.043)*density;'+#10+
'        vec3 twilight=mix(mix(daylight,evening,warm),dark,night);'+#10+
'        color.rgb=mix(horizon,twilight,smoothstep(0.,.137,h));'+#10+
'        if(night>.02 && r.y>0.){'+#10+
'            float star=stars(r,63.)+.42*stars(r.zxy,104.);'+#10+
'            color.rgb+=vec3(.80,.88,1.)*star*night*night*smoothstep(.011,.175,h)*(1.-.54*density);'+#10+
'            vec3 moon=normalize(vec3(-L.x*.78+.28,.38+.35*abs(L.y),-L.z*.78+.16));'+#10+
'            vec3 side=normalize(cross(vec3(0,1,0),moon));'+#10+
'            vec2 uv=vec2(dot(r,side),dot(r,cross(moon,side)))/.016;'+#10+
'            float m=length(uv),edge=max(.015,fwidth(m));'+#10+
'            float disc=(1.-smoothstep(1.-edge,1.+edge,m))*step(0.,dot(r,moon));'+#10+
'            float shade=smoothstep(-.25,.25,uv.x*.63+sqrt(max(0.,1.-m*m))*.76);'+#10+
'            float maria=.06*sin(uv.x*8.+sin(uv.y*7.))+.035*cos(uv.y*15.+uv.x*4.);'+#10+
'            float nearMoon=max(0.,dot(r,moon));'+#10+
'            color.rgb+=night*vec3(.19,.24,.34)*pow(nearMoon,260.);'+#10+
'            color.rgb=mix(color.rgb,vec3(.79,.84,.92)*(.24+.76*shade+maria),disc*night);'+#10+
'        }'+#10+
'    }'+#10+
'    vec3 tint=mix(vec3(1.,.93,.69),vec3(1.,.98,.91),smoothstep(0.,.4,L.y));'+#10+
'    float disc=rzSunDisc(r,L)*visible;'+#10+
'    color.rgb+=vec3(.15,.125,.095)*pow(sunDot,145.)*visible*(.40+.60*warm)*smoothstep(0.,.065,h);'+#10+
'    color.rgb=mix(color.rgb,tint,clamp(disc+pow(sunDot,1750.)*.29*visible*smoothstep(0.,.025,h),0.,1.));'+#10+
    '    // Reserve the uncovered sky for GameAnime. Only the original sky'+#10+
    '    // tint and celestial lights go into the premultiplied foreground.'+#10+
    '    // CGE blends translucent shapes over this with ordinary source-over.'+#10+
    '    if(rz_painted_sky>.5 && castle_ScreenEmission){'+#10+
    '        vec4 base=vec4(color.rgb,1.);'+#10+
    '        float halo=smoothstep(.9976,.99995,sunDot)*(1.-night)*.95;'+#10+
    '        float stars=smoothstep(.34,.84,max(base.r,base.b))*night;'+#10+
    '        float core=smoothstep(.94,.998,dot(base.rgb,vec3(.2126,.7152,.0722)));'+#10+
    '        color=mix(base*(.024+.095*night),vec4(mix(vec3(1.,.945,.825),base.rgb,.35),1.),halo);'+#10+
    '        color=mix(color,base,clamp(stars+core*.52,0.,1.));'+#10+
    '    }'+#10+
'}';
  SetParts([V,P]);ShareEffectProgram(Self);Effects.Add(Self);
end;
destructor TSunSkyEffect.Destroy;
begin if Effects<>nil then Effects.Remove(Self);inherited;end;
function CreateSunSkyEffect:TEffectNode;
begin Result:=TSunSkyEffect.Create;end;
procedure SetSkySun(const LightDirection:TVector3;Visible:Boolean);
var I:Integer;E:TSunSkyEffect;Toward:TVector3;
begin
  if Effects=nil then Exit;
  Toward:=-LightDirection;if Toward.Length<1e-6 then Visible:=False else Toward:=Toward.Normalize;
  for I:=0 to Effects.Count-1 do begin
    E:=TSunSkyEffect(Effects[I]);E.Direction.Send(Toward);E.Visibility.Send(Ord(Visible));
  end;
end;
initialization Effects:=TList.Create;
finalization FreeAndNil(Effects);
end.

unit Osm3dSunSky;
{$mode objfpc}{$H+}
interface
uses X3DNodes, X3DFields, CastleVectors;
const
  SUN_DISC_GLSL =
    'float rzSunDisc(vec3 ray,vec3 sun){float a=dot(normalize(ray),normalize(sun));'+#10+
    ' float w=max(fwidth(a),0.000001);return smoothstep(0.9999892-w,0.9999892+w,a)*min(1.,0.0000108/w);}' + #10;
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
  P.Contents:=SUN_DISC_GLSL+
'uniform vec3 rz_sky_sun;'+#10+
'uniform float rz_sky_visible;'+#10+
'uniform vec4 rz_daylight;'+#10+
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
'    float rad=mix(.032,.096,mag);'+#10+
'    return step(.90,mag)*(1.-smoothstep(max(0.,rad-aa),rad+aa,d))*min(1.,rad/aa);'+#10+
'}'+#10+
'void PLUG_fragment_end(inout vec4 color){'+#10+
'    vec3 r=normalize(rz_sky_ray),L=normalize(rz_sky_sun);'+#10+
'    float h=max(0.,r.y),sunDot=max(0.,dot(r,L));'+#10+
'    float visible=rz_sky_visible*smoothstep(-.035,.015,L.y);'+#10+
'    float warm=rz_daylight.x,night=rz_daylight.y;'+#10+
'    vec3 daylight=color.rgb;'+#10+
'    if(rz_daylight.w>.0001){'+#10+
'        float band=exp(-h*6.);'+#10+
'        float facing=.5+.5*dot(r.xz,L.xz);'+#10+
'        vec3 evening=mix(vec3(.15,.24,.48),vec3(.78,.46,.46),band);'+#10+
'        evening+=vec3(.40,.16,.025)*pow(facing,4.)*exp(-h*3.);'+#10+
'        float cloud=clamp(dot(daylight,vec3(.22,.62,.16)),0.,1.);'+#10+
'        evening*=.82+.32*cloud;'+#10+
'        vec3 dark=mix(vec3(.018,.029,.085),vec3(.135,.18,.28),exp(-h*4.6));'+#10+
'        color.rgb=mix(mix(daylight,evening,warm),dark,night);'+#10+
'        if(night>.02 && r.y>0.){'+#10+
'            float star=stars(r,63.)+.42*stars(r.zxy,104.);'+#10+
'            color.rgb+=vec3(.80,.88,1.)*star*night*night*smoothstep(.015,.20,h);'+#10+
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
'    vec3 tint=mix(vec3(1.,.60,.30),vec3(1.,.98,.91),smoothstep(0.,.4,L.y));'+#10+
'    float disc=rzSunDisc(r,L)*visible;'+#10+
'    color.rgb=mix(color.rgb,tint,clamp(disc+pow(sunDot,180.)*(.10+.21*warm)*visible,0.,1.));'+#10+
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

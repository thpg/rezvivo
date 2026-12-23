unit Osm3dVehicleMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,CastleVectors;

{ Call on the private scene template AFTER DeepCopy. The RTX binding belongs
  to the actual effect instance, not to the parsed catalogue's source node. }
procedure PrepareVehicleMaterials(Root:TX3DNode;Dynamic:Boolean=False;Repaint:Boolean=True);
function VehicleTone(ColorId:LongWord):TVector4;
function VehicleLivery(ColorId,Seed:LongWord):TVector4;
function CreateVehicleToneEffect(ColorId:LongWord):TEffectNode; overload;
function CreateVehicleToneEffect(ColorId,Seed:LongWord):TEffectNode; overload;

implementation
uses SysUtils,Math,CastleBoxes,SceneDaylight,X3DFields,CastleRenderOptions,Osm3dRtxMaterials,CastleEffectSharing,Osm3dVehicleData;

function VehicleTone(ColorId:LongWord):TVector4;
{ Preserve the original livery in slot zero. Most other choices are
  graphite, steel, pearl, stone and muted variations of the base paint. }
const Hue:array[0..11]of Single=(0,10,42,188,341,3,28,102,216,7,0,0);
  Saturation:array[0..11]of Single=(1,0.052,0.46,0.38,0.58,0.035,0.12,0.36,0.39,0.09,0.04,0.06);
  Value:array[0..11]of Single=(1,0.83,0.73,0.62,0.74,0.21,1.08,0.60,0.51,0.42,1.29,0.18);
var I:Integer;
begin
  I:=ColorId mod 12;
  Result:=Vector4(Cos(DegToRad(Hue[I])),Sin(DegToRad(Hue[I])),Saturation[I],Value[I]);
end;

function VehicleLivery(ColorId,Seed:LongWord):TVector4;
begin
  Result:=VehicleTone(ColorId);
  { Static and live batches have one vec4 per instance. Use the two exact
    fixed-point palette components to free a slot for a stable registration
    number. Legacy unkeyed tones retain their original meaning. }
  Result.Z:=-(Round(Result.Z*1000)*256+Round(Result.W*100));
  Result.W:=VehicleHash(Seed xor $89F65325) mod (2*512*999);
end;

function ToneEffect(const Value:TVector4):TEffectNode;
begin
  { Field-only group override. All cars use exactly the same program and
    shared mesh; the small numerical palette is private to their transform. }
  Result:=TEffectNode.Create;Result.Language:=slGLSL;
  Result.MetadataString['castle.staticInstanceField']:='vehicle_tone';
  Result.AddCustomField(TSFVec4f.Create(Result,True,'vehicle_tone',Value));
  ShareEffectProgram(Result);
end;

function CreateVehicleToneEffect(ColorId:LongWord):TEffectNode;
begin
  Result:=ToneEffect(VehicleTone(ColorId));
end;

function CreateVehicleToneEffect(ColorId,Seed:LongWord):TEffectNode;
begin
  Result:=ToneEffect(VehicleLivery(ColorId,Seed));
end;

const VehicleFragment = SCREEN_EMISSION_GLSL+
  RTX_MATERIAL_GLSL+#10+
  'vec3 direction_eye_to_world_space(vec3 d);'#10+
  '#ifdef RZ_VEHICLE_LENS'#10+
  'varying float lamp_end;'#10+
  '#endif'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  'varying vec3 vParkedSurface;'#10+
  '#endif'#10+
  'uniform float vehicle_live,vehicle_wheel;'#10+
  'uniform bool castle_ScreenEmission;uniform float rz_probe;'#10+
  'float vehicleEyeDistance2=0.;'#10+
  '#if defined(RZ_VEHICLE_LENS) || defined(RZ_GLAZING) || defined(RZ_VEHICLE_CABIN)'#10+
  'uniform vec4 rz_daylight;'#10+
  '#endif'#10+
  '#ifdef RZ_VEHICLE_PANEL'#10+
  'varying vec3 vVehicleLocal;'#10+
  'float roadFilm=0.;'#10+
  'float filmHash(vec2 p){'#10+
  ' vec3 s=fract(p.xyx*vec3(.1031,.1030,.0973));s+=dot(s,s.yzx+33.33);return fract((s.x+s.y)*s.z);}'#10+
  'float filmNoise(vec2 p){'#10+
  ' vec2 b=floor(p),f=fract(p); f=f*f*(3.-2.*f);'#10+
  ' return mix(mix(filmHash(b),filmHash(b+vec2(1,0)),f.x),'#10+
  '  mix(filmHash(b+vec2(0,1)),filmHash(b+vec2(1)),f.x),f.y);}'#10+
  '#endif'#10+
  'uniform float vehicle_paint,vehicle_glass;'#10+
  'uniform vec4 vehicle_tone;'#10+
  '#ifdef RZ_PLATE'#10+
  'varying vec3 vPlate;'#10+
  'float rzDash(vec2 p,vec2 a,vec2 b){'#10+
  ' vec2 d=b-a;'#10+
  ' return length(p-a-d*clamp(dot(p-a,d)/dot(d,d),0.,1.));'#10+
  '}'#10+
  'float rzLoop(vec2 p,vec2 b,float radius){'#10+
  ' vec2 q=abs(p)-(b-radius);'#10+
  ' return abs(min(max(q.x,q.y),0.)+length(max(q,0.))-radius);'#10+
  '}'#10+
  '// Monoline lettering in a four by seven unit box. Curves are evaluated'#10+
  '// only on the two small plates, with antialiasing in plate space.'#10+
  'float rzLetter(vec2 p,int k){'#10+
  ' if(k==0)return rzLoop(p-vec2(0,3.5),vec2(2,3.5),1.42);'#10+
  ' if(k==1)return min(rzDash(p,vec2(.4,0),vec2(.4,7)),rzDash(p,vec2(-1.6,5.65),vec2(.4,7)));'#10+
  ' if(k==2){'#10+
  '  float arc=length(p-vec2(0,5))-2.;'#10+
  '  float cap=max(abs(arc),max(5.-p.y,-p.x-2.));'#10+
  '  return min(cap,min(rzDash(p,vec2(2,5.1),vec2(-2,0)),rzDash(p,vec2(-2,0),vec2(2,0))));'#10+
  ' }'#10+
  ' if(k==3){'#10+
  '  p.y=abs(p.y-3.5);'#10+
  '  float a=rzLoop(p-vec2(.02,1.75),vec2(1.98,1.75),1.35);'#10+
  '  return min(max(a,-p.x-.61),rzDash(p,vec2(-1.9,3.05),vec2(-.61,3.5)));'#10+
  ' }'#10+
  ' if(k==4)return min(min(rzDash(p,vec2(1.03,0),vec2(1.03,7)),rzDash(p,vec2(-2,2.1),vec2(2,2.1))),'#10+
  '  rzDash(p,vec2(-2,2.1),vec2(1.03,7)));'#10+
  ' if(k==5){'#10+
  '  float a=rzLoop(p-vec2(0,2.08),vec2(2,2.08),1.31);'#10+
  '  return min(min(max(a,min(-p.x-.97,2.63-p.y)),rzDash(p,vec2(-1.84,3.5),vec2(-1.65,7))),'#10+
  '   rzDash(p,vec2(-1.65,7),vec2(1.91,7)));'#10+
  ' }'#10+
  ' if(k==6||k==9){'#10+
  '  if(k==9)p=vec2(0,7)-p;'#10+
  '  float lower=rzLoop(p-vec2(0,2.06),vec2(2,2.06),1.58);'#10+
  '  float upper=rzLoop(p-vec2(0,3.5),vec2(2,3.5),1.72);'#10+
  '  return min(lower,max(upper,max(2.-p.y,p.x-1.10)));'#10+
  ' }'#10+
  ' if(k==7)return min(rzDash(p,vec2(-2,7),vec2(2,7)),rzDash(p,vec2(2,7),vec2(-1.12,0)));'#10+
  ' if(k==8)return rzLoop(vec2(p.x,abs(p.y-3.5)-1.75),vec2(1.95,1.75),1.38);'#10+
  ' float stem=rzDash(p,vec2(-2,0),vec2(-2,7));'#10+
  ' if(k==10)return min(rzDash(vec2(abs(p.x),p.y),vec2(2.12,0),vec2(.13,7)),'#10+
  '   rzDash(p,vec2(-1.39,2.26),vec2(1.39,2.26)));'#10+
  ' if(k==11)return min(stem,rzLoop(p-vec2(0,5.14),vec2(2,1.86),1.02));'#10+
  ' if(k==12)return min(stem,min(rzDash(p,vec2(-2,3.46),vec2(1.82,7)),'#10+
  '   rzDash(p,vec2(-1.95,3.5),vec2(2,0))));'#10+
  ' if(k==13)return min(stem,min(rzDash(p,vec2(-2,3.5),vec2(1.24,3.5)),'#10+
  '   rzDash(vec2(p.x,abs(p.y-3.5)),vec2(-2,3.5),vec2(1.9,3.5))));'#10+
  ' if(k==14||k==15){'#10+
  '  p.x=abs(p.x);'#10+
  '  return min(rzDash(p,vec2(2,0),vec2(2,7)),rzDash(p,vec2(0,3.3),vec2(2,k==14?7.:3.3)));'#10+
  ' }'#10+
  ' if(k==16)return max(rzLoop(p-vec2(0,3.5),vec2(2,3.5),1.53),min(p.x-.84,2.22-abs(p.y-3.5)));'#10+
  ' return min(rzDash(p,vec2(0,0),vec2(0,7)),rzDash(p,vec2(-2,7),vec2(2,7)));'#10+
  '}'#10+
  'vec3 rzRegistration(vec3 paper,vec2 q,float size,float key){'#10+
  ' vec3 blue=vec3(.026,.085,.165),ink=vec3(.015,.019,.023);'#10+
  ' float pixel=max(.38,.57*size);'#10+
  ' float bar=1.-smoothstep(-pixel,pixel,q.x+219.);'#10+
  ' paper=mix(paper,blue,bar);'#10+
  ' float divider=1.-smoothstep(2.-pixel,2.+pixel,abs(q.x-146.));'#10+
  ' float d=1000.;'#10+
  ' if(q.x> -208.&&q.x<242.&&size<31.){'#10+
  '  float n=floor(key+.5);'#10+
  '  float letters=floor(n/999.);'#10+
  '  float value=1.+n-999.*letters;'#10+
  '  int glyph;'#10+
  '  vec2 p;'#10+
  '  float scale=9.38;'#10+
  '  if(q.x< -140.){'#10+
  '   glyph=10+int(mod(letters,8.));scale=7.65;p=q-vec2(-176,-31);'#10+
  '  }else if(q.x<29.){'#10+
  '   float col=clamp(floor((q.x+140.)/56.),0.,2.);'#10+
  '   glyph=int(mod(floor(value/(col<1.?100.:col<2.?10.:1.)),10.));'#10+
  '   p=q-vec2(-112.+56.*col,-32.8);'#10+
  '  }else if(q.x<146.){'#10+
  '   bool second=q.x>85.;'#10+
  '   glyph=10+int(mod(floor(letters/(second?64.:8.)),8.));scale=7.65;'#10+
  '   p=q-vec2(second?110.:60.,-31.);'#10+
  '  }else{'#10+
  '   float region=1.+mod(n*3.+floor(n/512.),99.);'#10+
  '   glyph=int(q.x<202.?floor(region*.1):mod(region,10.));scale=6.52;'#10+
  '   p=q-vec2(q.x<202.?181.:223.,-10.);'#10+
  '  }'#10+
  '  d=(rzLetter(p/scale,glyph)-.487)*scale;'#10+
  ' }'#10+
  ' float fine=1.-smoothstep(-pixel,pixel,d);'#10+
  ' float strip=max(abs(q.x-202.)-30.,abs(q.y+31.)-3.4);'#10+
  ' fine=max(fine,1.-smoothstep(-pixel,pixel,strip));'#10+
  ' vec2 block=abs(q-vec2(0.,2.))-vec2(211.,31.);'#10+
  ' float faded=.278*(1.-smoothstep(-pixel,pixel,max(block.x,block.y)));'#10+
  ' float text=mix(fine,faded,smoothstep(8.,29.,size));'#10+
  ' return mix(paper,ink,max(divider,text));'#10+
  '}'#10+
  '#endif'#10+
  'vec4 vehicleRequest=vec4(0.0);'#10+
  'vec3 vehicleAlbedo=vec3(0.0),vehicleNormal=vec3(0.0,1.0,0.0),vehicleView=vec3(0.0,0.0,1.0);'#10+
  'float vehicleMetal=0.0,vehicleRough=1.0;'#10+
  { These primitive-typed hooks also compile when CGE selects an unlit depth
    or diagnostic shader. Effect declarations precede its MaterialInfo type.
    Native texture hooks run first; read their results without modifying them. }
  'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal_eye){'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  ' if(vParkedSurface.z>0.5){'#10+
  '#else'#10+
  ' if(vehicle_paint>0.5){'#10+
  '#endif'#10+
  '  vec3 axis=vec3(0.577350269);vec3 paint=color.rgb;'#10+
  '  float light=dot(paint,vec3(0.2126,0.7152,0.0722));'#10+
  '  vec3 shifted=paint*vehicle_tone.x+cross(axis,paint)*vehicle_tone.y'#10+
  '    +axis*dot(axis,paint)*(1.0-vehicle_tone.x);'#10+
  '  vec2 sv=vehicle_tone.zw;'#10+
  '  if(sv.x<0.){'#10+
  '   float bits=floor(.5-sv.x);'#10+
  '   sv=vec2(floor(bits/256.)*.001,mod(bits,256.)*.01);'#10+
  '  }'#10+
  '  color.rgb=max(vec3(0.),mix(vec3(light),shifted,sv.x))*sv.y;'#10+
  ' }'#10+
  ' if(vehicle_wheel>.5){'#10+
  '  float rubber=1.-smoothstep(.056,.20,dot(color.rgb,vec3(.21,.72,.07)));'#10+
  '  color.rgb=mix(color.rgb,color.rgb*vec3(.78,.815,.87)+vec3(.007,.008,.009),rubber);'#10+
  ' }'#10+
  '#ifdef RZ_VEHICLE_PANEL'#10+
  ' vec2 q=vec2(vVehicleLocal.z+vVehicleLocal.x*.87,vVehicleLocal.y);'#10+
  ' float px=max(fwidth(q.x),fwidth(q.y));'#10+
  ' if(q.y<.85){'#10+
  '  float splash=filmNoise(q*vec2(3.8,7.2));'#10+
  '  float grit=(filmNoise(q*vec2(54.,77.))-.5)*(1.-smoothstep(.003,.023,px));'#10+
  '  roadFilm=(1.-smoothstep(.14,.41+splash*.37,q.y))*(.12+.17*splash+.20*grit);'#10+
  '  color.rgb=mix(color.rgb,vec3(.145,.118,.089),roadFilm);'#10+
  ' }'#10+
  '#endif'#10+
  '#ifdef RZ_PLATE'#10+
  ' vec2 pf=fwidth(vPlate.xy);'#10+
  ' if(abs(vPlate.z)>.5)'#10+
  '  color.rgb=rzRegistration(color.rgb,vPlate.xy,max(pf.x,pf.y),'#10+
  '    vehicle_tone.z<0.?vehicle_tone.w:710529.);'#10+
  '#endif'#10+
  ' vehicleAlbedo=color.rgb;vehicleNormal=normalize(direction_eye_to_world_space(normal_eye));}'#10+
  'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
  ' vehicleEyeDistance2=dot(p.xyz,p.xyz);'#10+
  ' vehicleView=normalize(direction_eye_to_world_space(-p.xyz));}'#10+
  'void PLUG_material_metallic_roughness(inout float metal,inout float rough){'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  ' rough=vParkedSurface.x;metal=vParkedSurface.y;'#10+
  '#endif'#10+
  '#ifdef RZ_VEHICLE_PANEL'#10+
  ' rough=mix(rough,.88,roadFilm);metal*=1.-roadFilm;'#10+
  '#endif'#10+
  ' if(vehicle_wheel>.5){'#10+
  '  float rubber=1.-smoothstep(.056,.20,dot(vehicleAlbedo,vec3(.21,.72,.07)));'#10+
  '  metal*=1.-rubber;rough=mix(rough,.79,rubber);'#10+
  ' }'#10+
  ' vehicleMetal=clamp(metal,0.0,1.0);vehicleRough=clamp(rough,0.0,1.0);}'#10+
  { AmbientIntensity is ignored by PhysicalMaterial. Add outdoor indirect
    light before emission/tonemapping, leaving its native direct BRDF intact. }
  '// Diffuse irradiance alone makes dark glass opaque. Integrate the sky'#10+
  '// separately for the dielectric interfaces. All lobes are in world'#10+
  '// direction space, so highlights move with the normal and the viewer.'#10+
  'vec3 vehicleOutdoor(vec3 r,float blur){'#10+
  '  vec2 x=vec2(dot(r,vec3(.869,.211,-.448)),dot(r,vec3(.445,.090,.891)));'#10+
  '  vec2 swell=sin(x*vec2(12.,17.)+r.y*vec2(3.2,9.3));'#10+
  '  vec2 detail=sin(x*vec2(37.,56.)+swell.yx*2.7);'#10+
  '  float veil=(swell.x*.54+swell.y*.23+(detail.x*.18+detail.y*.13)*(1.-blur));'#10+
  '  float cloud=smoothstep(.04,.69,veil);'#10+
  '  vec3 sky=mix(vec3(.82,.886,.92),vec3(.215,.402,.726),smoothstep(.16,.97,r.y));'#10+
  '  sky=mix(sky,vec3(.98,.985,.995),cloud*.81);'#10+
  '  float edge=.197+.104*swell.y+.034*detail.y;'#10+
  '  float opening=smoothstep(edge-.025-.24*blur,edge+.024+.24*blur,r.y);'#10+
  '  vec3 low=mix(vec3(.155,.142,.133),vec3(.046,.060,.055),smoothstep(-.31,-.025,r.y));'#10+
  '  vec3 radiance=mix(low,sky,opening);'#10+
  '  radiance+=vec3(.26,.277,.292)*exp2(-abs(r.y-edge-.046)*mix(49.,13.,blur))*(1.-blur);'#10+
  '  return mix(radiance,vec3(.277,.313,.376),blur*blur);'#10+
  '}'#10+
  'void PLUG_material_occlusion(inout vec4 color){'#10+
  ' vec3 n=vehicleNormal;float rough=vehicleRough;'#10+
  ' float sharp=1.0-smoothstep(0.20,0.65,rough);'#10+
  { Capture masks: 0 nonreflective, 1 cached world, 2 live vehicle. A live
    car beyond the near slab must still trace when the world cache is active.
    Rough trim writes depth with mask zero, occluding glass behind it. }
  ' float rayWeight=sharp;'#10+
  ' if(rz_probe>.5)rayWeight*=1.-smoothstep(900.,1600.,vehicleEyeDistance2);'#10+
  ' vehicleRequest=vec4(n*0.5+0.5,step(0.001,rayWeight)*(1.0+vehicle_live));'#10+
  ' if(rz_capture>0.5)return;'#10+
  ' vec3 v=vehicleView;'#10+
  ' vec3 r=reflect(-v,n);'#10+
  ' vec3 sky=vec3(0.24,0.29,0.36),ground=vec3(0.11,0.10,0.08);'#10+
  ' vec3 diffuse=mix(ground,sky,n.y*0.5+0.5);'#10+
  ' vec3 environment=mix(ground,sky,smoothstep(-0.25,0.45,r.y));'#10+
  ' environment=mix(environment,(ground+sky)*0.5,rough*rough);'#10+
  ' float glass=vehicle_glass;'#10+
  ' float panel=vehicle_paint;'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  ' panel=vParkedSurface.z;'#10+
  ' glass=(1.-panel)*(1.-smoothstep(.08,.23,rough));'#10+
  '#endif'#10+
  ' float coat=.65*panel*sharp*smoothstep(.019,.151,dot(vehicleAlbedo,vec3(.21,.72,.07)));'#10+
  ' float gloss=max(glass,coat);'#10+
  ' if(gloss>.001)environment=mix(environment,vehicleOutdoor(r,min(1.,rough*1.67+.12*coat)),gloss);'#10+
  ' vec3 reflected=environment;'#10+
  ' if(rayWeight>0.001)reflected=mix(environment,rzEnvironment(environment),rayWeight);'#10+
  ' float nv=clamp(dot(n,v),0.0,1.0);'#10+
  ' vec3 f0=mix(vec3(0.04),vehicleAlbedo,vehicleMetal);'#10+
  ' f0=mix(f0,vec3(.066,.085,.097),glass);'#10+
  ' vec3 fresnel=f0+(max(vec3(1.0-rough),f0)-f0)*pow(1.0-nv,5.0);'#10+
  ' color.rgb+=vehicleAlbedo*(0.96*(1.0-vehicleMetal))*diffuse+fresnel*reflected;'#10+
  ' color.rgb+=reflected*coat*(.029+.087*pow(1.-nv,3.));'#10+
  '}'#10+
  { Keep normal/depth data out of gamma conversion, fog and tone mapping. }
  'void PLUG_fragment_end(inout vec4 color){'#10+
  ' if(rz_capture>0.5){color=vehicleRequest;return;}'#10+
  { The transparent shell is double sided. The interior face of the other
    pane can be drawn last by the shared glass mesh. Reduce that return. }
  '#ifdef RZ_GLAZING'#10+
  ' if(color.a>.03 && color.a<.999){'#10+
  '  float edge=1.-abs(clamp(dot(vehicleNormal,vehicleView),-1.,1.));'#10+
  '  float night=rz_daylight.y;'#10+
  '  color.a=clamp(.19+color.a*.36+.42*edge*edge-.055*night,.19,.86);'#10+
  '  color.rgb=mix(color.rgb,vec3(.125,.211,.244),.135+.11*night);'#10+
  '  if(!gl_FrontFacing)color.a*=.075;'#10+
  ' }'#10+
  '#endif'#10+
  '#ifdef RZ_VEHICLE_LENS'#10+
  ' float lampPower=abs(lamp_end)<.5 ? 0. : (lamp_end>0.?1.:rz_daylight.z);'#10+
  ' if(lampPower>.001){'#10+
  '  vec3 glass=pow(max(vehicleAlbedo,vec3(0.)),vec3(1./2.2));'#10+
  '  float peak=max(glass.r,max(glass.g,glass.b));'#10+
  '#ifdef RZ_LENS_COVER'#10+
  '  color.a*=1.-.96*smoothstep(.80,.98,abs(lamp_end))*lampPower;'#10+
  '#else'#10+
  '  float mask=1.;vec3 lamp;'#10+
  '  if(lamp_end>0.){'#10+
  '   lamp=vec3(1.,.95,.80)*mix(.48,1.,smoothstep(.055,.91,peak));'#10+
  '  }else{'#10+
  '   float red=glass.r-max(1.35*glass.g,glass.b);'#10+
  '   mask=smoothstep(.012,.10,red)*smoothstep(.08,.24,glass.r);'#10+
  '   lamp=mix(vec3(.39,.012,.008),vec3(1.,.113,.047),smoothstep(.10,.62,glass.r));'#10+
  '   lamp+=vec3(.18,.024,.012)*glass.r;'#10+
  '  }'#10+
  '  color.rgb=mix(color.rgb,lamp,lampPower*mask);'#10+
  '  if(castle_ScreenEmission)color.a=rzPackLight(lampPower*mask);'#10+
  '#endif'#10+
  ' }'#10+
  '#endif'#10+
  '#ifdef RZ_VEHICLE_CABIN'#10+
  ' if(vPlate.z< -.5 && rz_daylight.z>.001){'#10+
  '   float bulb=1.-smoothstep(.015,.16,abs(abs(vPlate.x)*.001-.123));'#10+
  '   float lamp=rz_daylight.z*(.42+.13*bulb);'#10+
  '   color.rgb=mix(color.rgb,vehicleAlbedo*vec3(1.09,1.06,1.02),lamp);'#10+
  '   if(castle_ScreenEmission)color.a=rzPackLight(lamp);'#10+
  ' }'#10+
  '#endif'#10+
  { Do not turn actual transparency or luminous lenses into opaque receivers. }
  ' if(castle_ScreenEmission && rz_probe>.5 && color.a>.999 && vehicleRequest.a>.5 &&'#10+
  '    vehicleRough<.44 && vehicleEyeDistance2<1600.)color.a=(vehicleEyeDistance2<324.?238.:237.)/255.;'#10+
  '}'#10;

type
  TVehicleMaterialVisitor=class
    Dynamic,Repaint,CoverPass:Boolean;
    LensBounds:array[Boolean,Boolean] of TBox3D;
    function MarkPanel(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
      ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
    function MarkLamp(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
      ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
    procedure Visit(Node:TX3DNode);
  end;

function TVehicleMaterialVisitor.MarkPanel(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
  ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
var S:TShapeNode;App:TAppearanceNode;G:TAbstractGeometryNode;Positions:TMFVec3f;
    Name:string;Values:array of Single;I:Integer;P:TVector3;
    Attributes:TMFNode;Attribute:TFloatVertexAttributeNode;
begin
  Result:=nil;S:=TShapeNode(Node);
  if not (S.Appearance is TAppearanceNode) or (S.Geometry=nil) then Exit;
  App:=TAppearanceNode(S.Appearance);
  if not (App.Material is TPhysicalMaterialNode) then Exit;
  Name:=LowerCase(App.X3DName);
  if Name='' then Name:=LowerCase(App.Material.X3DName);
  if not ((Name='body')or(Pos('body_',Name)=1) or
    (Name='taxi')or(Name='ambulance')or(Name='firetruck')or(Name='citybus')or
    (Name='postvan')or(Name='schoolbus')or(Name='police')) then Exit;
  G:=S.Geometry;
  if not (G.Field('attrib') is TMFNode) or not G.InternalCoord(Stack.Top,Positions) or (Positions=nil) then Exit;
  Attributes:=TMFNode(G.Field('attrib'));
  for I:=0 to Attributes.Count-1 do
    if (Attributes[I] is TFloatVertexAttributeNode) and
       (TFloatVertexAttributeNode(Attributes[I]).NameField='vehicleLocal') then Exit;
  { Bake rig-space metres once. Original glTF meshes use differing axes,
    scales and pivots. A world-space texture would slide when the car turns. }
  SetLength(Values,Positions.Count*3);
  for I:=0 to Positions.Count-1 do begin
    P:=Stack.Top.Transformation.Transform.MultPoint(Positions.Items[I]);
    Values[I*3]:=P.X;Values[I*3+1]:=P.Y;Values[I*3+2]:=P.Z;
  end;
  Attribute:=TFloatVertexAttributeNode.Create;Attribute.NameField:='vehicleLocal';
  Attribute.NumComponents:=3;Attribute.SetValue(Values);Attributes.Add(Attribute);
  App.MetadataBoolean['rezvivo.vehiclePanel']:=True;
end;

function TVehicleMaterialVisitor.MarkLamp(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
  ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
var S:TShapeNode;App:TAppearanceNode;G:TAbstractGeometryNode;Positions:TMFVec3f;
    Name:string;Values:array of Single;I:Integer;P:TVector3;Front,Right,HasLamp:Boolean;Attribute:TFloatVertexAttributeNode;Attributes:TMFNode;
begin
  Result:=nil;S:=TShapeNode(Node);
  if not (S.Appearance is TAppearanceNode) or (S.Geometry=nil) then Exit;
  App:=TAppearanceNode(S.Appearance);if not (App.Material is TPhysicalMaterialNode) then Exit;
  Name:=LowerCase(App.X3DName+' '+App.Material.X3DName+' '+S.X3DName);
  if CoverPass then begin
    if Pos('glass',Name)=0 then Exit;
  end else if (Pos('optic',Name)=0) and (Pos('headlight',Name)=0) and (Pos('taillight',Name)=0) then Exit;
  G:=S.Geometry;
  if not (G.Field('attrib') is TMFNode) or not G.InternalCoord(Stack.Top,Positions) or (Positions=nil) then Exit;
  Attributes:=TMFNode(G.Field('attrib'));
  for I:=0 to Attributes.Count-1 do
    if (Attributes[I] is TFloatVertexAttributeNode) and
       (TFloatVertexAttributeNode(Attributes[I]).NameField='lampLongitudinal') then Exit;
  { Catalogue roots are normalized to +Z forward. Preserve that coordinate
    on the real lens mesh before individual car poses and wheel rigs use it. }
  SetLength(Values,Positions.Count);HasLamp:=False;
  for I:=0 to High(Values) do begin
    P:=Stack.Top.Transformation.Transform.MultPoint(Positions.Items[I]);
    { Service vehicles share a single optics material between headlamps,
      roof beacons, side markers and the rear cluster. Only use the main
      road-light group at the ends. Preserve authored decals and beacons. }
    if (P.Y>1.78) or (Abs(P.Z)<1.07) then Continue;
    Front:=P.Z>=0;Right:=P.X>=0;
    if CoverPass then begin
      if LensBounds[Front,Right].IsEmpty or not LensBounds[Front,Right].Contains(P) then Continue;
    end else LensBounds[Front,Right].Include(P);
    if Front then Values[I]:=1 else Values[I]:=-1;
    HasLamp:=True;
  end;
  if not HasLamp then Exit;
  App.MetadataBoolean['rezvivo.liveLens']:=True;
  App.MetadataBoolean['rezvivo.lensCover']:=CoverPass;
  Attribute:=TFloatVertexAttributeNode.Create;Attribute.NameField:='lampLongitudinal';
  Attribute.NumComponents:=1;Attribute.SetValue(Values);Attributes.Add(Attribute);
end;

procedure TVehicleMaterialVisitor.Visit(Node:TX3DNode);
var App:TAppearanceNode;Effect:TEffectNode;Part,Vertex:TEffectPartNode;I:Integer;Name:string;
begin
  App:=TAppearanceNode(Node);
  { Generic renderer diagnostic tag, also on non-PBR vehicle parts. }
  if Dynamic then App.MetadataString['castle.occlusionCategory']:='moving_vehicle'
  else App.MetadataString['castle.occlusionCategory']:='parked_vehicle';
  App.MetadataBoolean['castle.staticInstancing']:=not Dynamic;
  if not Dynamic then App.MetadataString['castle.staticInstanceField']:='vehicle_tone';
  if not(App.Material is TPhysicalMaterialNode)then Exit;
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].Field('rz_vehicle_material')<>nil then Exit;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  App.FdEffects.Add(Effect);
  Effect.AddCustomField(TSFBool.Create(Effect,True,'rz_vehicle_material',True));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_live',Ord(Dynamic)));
  { CGE's glTF loader puts the authored material name on the appearance. }
  Name:=LowerCase(App.X3DName);
  if Name='' then Name:=LowerCase(App.Material.X3DName);
  { Body is a material, not the rig's whole body branch (which also owns
    glazing and lamps). Service liveries keep their identifying colours. }
  App.MetadataBoolean['rezvivo.vehiclePaint']:=Repaint and((Name='body')or(Pos('body_',Name)=1));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_paint',Ord(App.MetadataBoolean['rezvivo.vehiclePaint'])));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_glass',
    Ord((Pos('glass',Name)<>0)or(Pos('window',Name)<>0))));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_wheel',
    Ord((Pos('wheel',Name)<>0)or(Pos('wheek',Name)<>0)or(Pos('tire',Name)<>0))));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'vehicle_tone',VehicleTone(0)));
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  AttachRtxMaterial(Effect);
  Part:=TEffectPartNode.Create;Part.ShaderType:=stFragment;
  if not Dynamic and App.MetadataBoolean['rezvivo.parkedShell'] then begin
    { Distant glass, paint and tyres share one opaque draw, while the
      numerical tone is still inherited from the authored instance. }
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute vec3 parkedSurface; varying vec3 vParkedSurface;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){vParkedSurface=parkedSurface;}';
    Part.Contents:='#define RZ_PARKED_SHELL'+#10+VehicleFragment;
    Effect.SetParts([Vertex,Part]);
  end else if Name='rv_cabintrim' then begin
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute vec3 plateCoord; varying vec3 vPlate;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){vPlate=plateCoord;}';
    Part.Contents:='#define RZ_PLATE'+#10+VehicleFragment;
    if Dynamic then begin
      BindDaylight(Effect);
      Part.Contents:='#define RZ_VEHICLE_CABIN'+#10+Part.Contents;
    end;
    Effect.SetParts([Vertex,Part]);
  end else if App.MetadataBoolean['rezvivo.vehiclePanel'] then begin
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute vec3 vehicleLocal; varying vec3 vVehicleLocal;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){vVehicleLocal=vehicleLocal;}';
    Part.Contents:='#define RZ_VEHICLE_PANEL'+#10+VehicleFragment;
    Effect.SetParts([Vertex,Part]);
  end else if Dynamic and App.MetadataBoolean['rezvivo.liveLens'] then begin
    BindDaylight(Effect);
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute float lampLongitudinal; varying float lamp_end;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){lamp_end=lampLongitudinal;}';
    Part.Contents:='#define RZ_VEHICLE_LENS'+#10+VehicleFragment;
    if App.MetadataBoolean['rezvivo.lensCover'] then Part.Contents:='#define RZ_LENS_COVER'+#10+'#define RZ_GLAZING'+#10+Part.Contents;
    Effect.SetParts([Vertex,Part]);
  end else if (Pos('glass',Name)<>0) or (Pos('window',Name)<>0) then begin
    BindDaylight(Effect);
    Part.Contents:='#define RZ_GLAZING'+#10+VehicleFragment;
    Effect.SetParts([Part]);
  end else begin Part.Contents:=VehicleFragment;Effect.SetParts([Part]) end;
  ShareEffectProgram(Effect);
end;

procedure PrepareVehicleMaterials(Root:TX3DNode;Dynamic:Boolean;Repaint:Boolean);
var Visitor:TVehicleMaterialVisitor;F,R:Boolean;
begin
  if Root=nil then Exit;
  Visitor:=TVehicleMaterialVisitor.Create;
  Visitor.Dynamic:=Dynamic;Visitor.Repaint:=Repaint;
  try
    Root.Traverse(TShapeNode,@Visitor.MarkPanel);
    if Dynamic then begin
      for F:=False to True do for R:=False to True do Visitor.LensBounds[F,R]:=TBox3D.Empty;
      Root.Traverse(TShapeNode,@Visitor.MarkLamp);
      { Some vehicles place smoked transparent covers ahead of the optics.
        Restrict their night transmission change to the actual lamp bounds. }
      for F:=False to True do for R:=False to True do
        if not Visitor.LensBounds[F,R].IsEmpty then
          Visitor.LensBounds[F,R].ExpandMe(Vector3(0.15,0.12,0.28));
      Visitor.CoverPass:=True;Root.Traverse(TShapeNode,@Visitor.MarkLamp);
    end;
    Root.EnumerateNodes(TAppearanceNode,@Visitor.Visit,False);
  finally Visitor.Free end;
end;
end.

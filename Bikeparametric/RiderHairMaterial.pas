unit RiderHairMaterial;
{$mode objfpc}{$H+}
interface
function RiderHairVertexShader:String;
function RiderHairFragmentShader:String;
function RiderHairLightShader:String;
implementation
uses SysUtils, RiderHairData;
function RiderHairVertexShader:String;
begin
  Result:=
    'attribute vec4 riderHairBind;'+#10+
    'attribute vec2 riderHairUV;varying vec2 rhUV;varying vec3 rhRestPosition;'+#10+
    'varying vec3 rhSurface;'+#10+
    'attribute vec3 riderHairRest,riderHairGuide,riderHairStrand,riderHairHelmet;'+#10+
    'uniform vec3 rhGuides['+IntToStr(HairPointCount)+'];'+#10+
    'uniform float rhHelmet,rhStyle; ' + #10 + '#ifndef GL_ES' + #10 + 'uniform mat3 castle_NormalMatrix;' + #10 + '#endif' + #10 + ''+#10+
    'varying vec3 rhFlow; varying vec4 rhParam;'+#10+
    'vec3 rhPosedFlow=vec3(0.);'+#10+
    'vec3 rhRotate(vec3 p,vec3 a,vec3 b) {'+#10+
    ' vec3 v=cross(a,b);float c=clamp(dot(a,b),-1.0,1.0);'+#10+
    ' return p+cross(v,p)+cross(v,cross(v,p))/max(1.0+c,0.08);'+#10+
    '}'+#10+
    'void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n) {'+#10+
    ' rhSurface=p.xyz;'+#10+
    ' rhPosedFlow=riderHairStrand;'+#10+
    // The tight cap follows the same comb direction as the swept locks.
    // Use the surface tangent rather than a horizontal band of highlights.
    ' if(riderHairBind.x<0. && abs(rhStyle-4.)<.1){'+#10+
    '  float temple=1.-smoothstep(.007,.062,abs(p.x));'+#10+
    '  vec3 comb=vec3(0.,-.37+.34*temple*smoothstep(.02,.116,p.z),-.93);'+#10+
    '  vec3 along=comb-n*dot(n,comb);'+#10+
    '  rhPosedFlow=normalize(along+.012*riderHairStrand+vec3(1e-7));}'+#10+
    ' if(riderHairBind.x>=0.0) {'+#10+
    '  float s=min(riderHairBind.y,6.9999);int i=int(riderHairBind.x+floor(s)+0.5);'+#10+
    '  vec3 a=rhGuides[i],b=rhGuides[i+1];'+#10+
    '  int lo=int(riderHairBind.x+0.5),hi=lo+7;'+#10+
    '  vec3 t0=normalize(b-rhGuides[max(i-1,lo)]+vec3(1e-9,0.0,0.0));'+#10+
    '  vec3 t1=normalize(rhGuides[min(i+2,hi)]-a+vec3(1e-9,0.0,0.0));'+#10+
    '  vec3 flow=normalize(mix(t0,t1,fract(s)));'+#10+
    '  vec3 old=normalize(riderHairGuide);'+#10+
    '  vec3 offset=p.xyz-riderHairRest+rhHelmet*riderHairHelmet;'+#10+
    // Keep the rooted cross-section fixed, even when the first free guide
    // segment bends. Rotating it around the guide pulled lobes off the scalp.
    '  float bend=smoothstep(0.0,0.75,s);'+#10+
    // A guide can be several centimetres from a short curl. Cap its
    // rotational leverage so those locks stay close to the skin.
    '  if(abs(rhStyle-3.)<.1||abs(rhStyle-7.)<.1)bend*=min(1.,.006/max(.001,length(offset)));'+#10+
    '  if(abs(rhStyle-4.)<.1&&riderHairBind.x<95.5)bend*=min(1.,.012/max(.001,length(offset)));'+#10+
    '  if(abs(rhStyle-4.)<.1&&riderHairBind.x>=95.5)bend*=min(1.,.017/max(.001,length(offset)));'+#10+
    '  p.xyz=mix(a,b,fract(s))+mix(offset,rhRotate(offset,old,flow),bend);'+#10+
    '  n=normalize(rhRotate(n,old,flow));'+#10+
    '  rhPosedFlow=normalize(rhRotate(riderHairStrand,old,flow));'+#10+
    ' } else if(abs(rhStyle-3.0)<0.1||abs(rhStyle-7.0)<0.1){'+#10+
    '  float lump=sin(p.x*147.0+p.z*61.0)*sin(p.y*191.0-p.z*127.0);'+#10+
    '  p.xyz+=n*(.0042+.0018*lump)*(1.0-.85*rhHelmet);'+#10+
    ' }'+#10+
    '}'+#10+
    'void PLUG_vertex_eye_space(const vec4 v,const vec3 n) {'+#10+
    // A cached position may bypass the object-space change hook.
    ' if(dot(rhPosedFlow,rhPosedFlow)<1e-8){rhPosedFlow=riderHairStrand;rhSurface=riderHairRest;}'+#10+
    ' rhFlow=castle_NormalMatrix*rhPosedFlow;rhParam=riderHairBind;rhUV=riderHairUV;rhRestPosition=riderHairRest;'+#10+
    '}';
end;
function RiderHairFragmentShader:String;
begin
  Result:=
    'varying vec3 rhFlow;varying vec4 rhParam;'+#10+
    'varying vec2 rhUV;varying vec3 rhRestPosition;uniform sampler2D rhAtlas;'+#10+
    'varying vec3 rhSurface;uniform float rhClothHat;'+#10+
    'uniform vec3 rhColor;uniform float rhDetail,rhStyle;uniform bool castle_ScreenEmission;'+#10+
    'vec3 rhTangent=vec3(0.0,1.0,0.0);vec3 rhAlbedo;float rhDensity=1.0;'+#10+
    'float rhCurl(){return max(1.0-step(0.1,abs(rhStyle-3.0)),1.0-step(0.1,abs(rhStyle-7.0)));}'+#10+
    'float rhHash(vec3 p){p=fract(p*vec3(0.1031,0.1030,0.0973));p+=dot(p,p.yxz+33.33);return fract((p.x+p.y)*p.z);}'+#10+
    'float rhNoise(vec3 p){vec3 i=floor(p),u=fract(p);u=u*u*(3.0-2.0*u);'+#10+
    ' return mix(mix(mix(rhHash(i),rhHash(i+vec3(1,0,0)),u.x),mix(rhHash(i+vec3(0,1,0)),rhHash(i+vec3(1,1,0)),u.x),u.y),'+#10+
    ' mix(mix(rhHash(i+vec3(0,0,1)),rhHash(i+vec3(1,0,1)),u.x),mix(rhHash(i+vec3(0,1,1)),rhHash(i+vec3(1,1,1)),u.x),u.y),u.z);}'+#10+
    // Filtered one-dimensional noise follows a lock from the hairline
    // towards the crown. Unlike a periodic wave it has no regular comb.
    'float rhFibre(float x){float k=floor(x);float s=fract(x);s=s*s*(3.-2.*s);'+#10+
    ' return mix(rhHash(vec3(k,2.,4.)),rhHash(vec3(k+1.,2.,4.)),s)-.5;}'+#10+
    // Wavy isocontours of a rest-space volume give the undercoat short
    // arcs at every angle without an unwrap seam. Fade before sub-pixel.
    'vec2 rhRing=vec2(.5,0.);'+#10+
    'vec2 rhRinglets(){'+#10+
    ' vec3 p=rhRestPosition;float px=max(length(dFdx(p)),length(dFdy(p)));'+#10+
    ' float detail=1.-smoothstep(.0012,.0045,px);if(detail<=0.)return vec2(.5,0.);'+#10+
    ' vec3 q=p*mix(119.,165.,step(6.5,rhStyle));'+#10+
    ' float wave=rhNoise(q+vec3(5,17,11));float fibre=rhNoise(q*2.7);'+#10+
    // A curl breaks up into smaller, oblique strands. Contouring a
    // single noise value produced concentric rings on every smooth gap.
    ' float cut=rhNoise(4.4*q+vec3(12.,8.,1.));'+#10+
    ' float spin=wave*12.7+fibre*4.2;'+#10+
    ' float turn=dot(q,vec3(11.9,13.4,-5.2))+6.8*cut+spin;'+#10+
    ' float arc=(.40*sin(turn)*(.29+cut)+.81*(cut-.5)+.46*(fibre-.5))*detail;'+#10+
    ' wave=.61*wave+.39*fibre;'+#10+
    ' return vec2(mix(.5,wave,detail),arc*(1.-smoothstep(.00041,.0017,px)));}'+#10+
    'void PLUG_fragment_eye_space(const vec4 v,inout vec3 n) {'+#10+
    ' rhTangent=normalize(rhFlow+vec3(1e-7,0.0,0.0));'+#10+
    ' n=normalize(n);'+#10+
    ' {'+#10+
    '  float h=0.;if(rhParam.x>=0.)h=texture2D(rhAtlas,rhUV).r*.00024;'+#10+
    '  else if(rhCurl()>.5){rhRing=rhRinglets();h=rhRing.x*.00116+rhRing.y*.000109;}'+#10+
    '  vec3 dx=dFdx(v.xyz),dy=dFdy(v.xyz);'+#10+
    '  vec3 a=cross(dy,n),b=cross(n,dx);float det=dot(dx,a);'+#10+
    '  if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){vec3 g=(a*dFdx(h)+b*dFdy(h))/det;n=normalize(n-g*min(1.0,0.22/max(length(g),1e-6)));}'+#10+
    ' }'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n) {'+#10+
    // Same polar hem as build_head_styles.shell; a low horizontal cut left
    // a visible bald strip between the newly fitted cap and the rear hair.
    ' if(rhClothHat>0.5){vec3 q=rhSurface-vec3(0.0,0.065,-0.003);'+#10+
    '  float radial=max(length(q.xz),0.001),front=q.z/radial;'+#10+
    '  if(atan(radial,q.y)<1.48+0.16*(1.0-front)-0.015)discard;}'+#10+
    ' float shade=0.9;'+#10+
    ' if(rhParam.x<0.0) {'+#10+
    '  vec3 p=rhRestPosition-vec3(0.0,0.065,-0.003);'+#10+
    '  float az=atan(p.x,p.z),front=p.z/max(length(p.xz),1e-8);'+#10+
    '  float hairline=-.012+.046*smoothstep(-.75,.15,front)+.077*smoothstep(.25,.85,front);'+#10+
    '  float pony=1.-step(.1,abs(rhStyle-4.));'+#10+
    '  hairline+=.014*pony*(1.-smoothstep(-.92,-.13,front));'+#10+
    '  hairline-=.007*(1.-smoothstep(-.06,.40,front))*(.4+.6*pony);'+#10+
    '  hairline-=.020*smoothstep(.31,.60,front)*(1.-smoothstep(.635,.954,front));'+#10+
    '  float ear=smoothstep(.054,.069,abs(rhRestPosition.x))*(1.-smoothstep(.012,.036,abs(rhRestPosition.z-.026)));'+#10+
    // Round off the step from temple to ear without growing over the helix.
    '  float helix=ear*max(.0695-hairline,0.);'+#10+
    '  hairline+=helix+.0018*ear;'+#10+
    '  float natural=az*37.+sin(p.y*53.+az*6.)*1.76+sin(az*13.)*.76;'+#10+
    '  float fine=az*125.+p.y*106.+sin(natural*.48)*1.56;'+#10+
    '  float coarse=rhFibre(natural*.41);float wisp=rhFibre(fine);'+#10+
    '  float azPx=fwidth(az);float shortHair=1.-smoothstep(.004,.016,azPx);'+#10+
    '  float baby=rhFibre(az*337.+p.y*284.+sin(fine*.31))*(1.-smoothstep(.001,.010,azPx));'+#10+
    '  hairline+=.0023*sin(az*3.+.47)+.004*coarse+.0021*wisp*shortHair+.00265*baby;'+#10+
    '  hairline+=pony*(.004*smoothstep(.18,.71,abs(az))-.001);'+#10+
    '  float gap=rhRestPosition.y-hairline;float edge=max(fwidth(rhRestPosition.y),.00042);'+#10+
    '  float roots=smoothstep(-.0015,.013,gap);'+#10+
    // A meridian about the tail axis is constant along a combed lock.
    // Deflect that axis away from the forehead close to the hairline.
    '  float crown=.31*(1.-smoothstep(.007,.071,abs(p.x)));'+#10+
    '  float sweep=atan(p.x,p.y-.399*p.z+max(0.,p.z)*crown);'+#10+
    '  float stream=mix(az+.032*sin(az*5.+p.z*31.+.48)+.018*sin(p.y*58.+az*11.),'+#10+
    '    sweep+.024*sin(p.z*58.+sweep*4.)+.016*sin(p.y*94.+p.z*36.+sweep*7.),pony);'+#10+
    '  float width=fwidth(stream);'+#10+
    '  float flow=rhFibre(stream*107.)*(1.-smoothstep(.004,.015,width));'+#10+
    '  float lock=rhFibre(stream*32.)*(1.-smoothstep(.012,.036,width));'+#10+
    '  float strand=rhFibre(stream*553.+lock*2.6)*(1.-smoothstep(.0008,.006,width));'+#10+
    '  shade=(.61+.47*flow+.17*lock+.076*coarse+.41*strand)*(.59+.41*roots);'+#10+
    '  shade=mix(shade,.26+1.12*rhRing.x+.37*rhRing.y,rhCurl());'+#10+
    '  rhDensity=clamp(.27+.5*roots+.51*flow+.24*lock+.52*strand,.09,1.27);'+#10+
    '  rhDensity=mix(rhDensity,clamp(.17+1.12*rhRing.x+.48*rhRing.y,.15,1.58),rhCurl());'+#10+
    // A few uneven tufts separate a swept temple from bare skin. Use
    // stable fibres along the comb direction, never frame-dependent noise.
    '  float parting=(.0047*flow+.0041*strand+.0017*lock)*pony*(1.-.77*ear);'+#10+
    '  c.a=smoothstep(-edge,edge,gap+parting);if(c.a<.5)discard;'+#10+
    ' }'+#10+
    ' else {'+#10+
    '  vec4 atlas=texture2D(rhAtlas,rhUV);'+#10+
    // The eight atlas strips lose their transparent border in small mip
    // levels. A geometric width profile retains a soft pointed silhouette.
    // Solid braid cores (bind.z=0) are not strand cards and stay closed.
    '  float u=rhUV.x*8.,v=clamp(rhParam.y/7.,0.,1.);'+#10+
    '  float seed=rhParam.w*5.7;float strand=fract(u)*22.+seed+sin(v*4.+seed)*.72;'+#10+
    '  float detail=exp2(-39.*fwidth(u)*fwidth(u));float tuft=sin(strand)*detail;'+#10+
    '  float tail=step(95.5,rhParam.x)*(1.-step(.1,abs(rhStyle-4.)));'+#10+
    '  float start=.055+.19*rhParam.w;'+#10+
    '  float tied=1.-step(.1,abs(rhStyle-4.));'+#10+
    '  float baseWidth=mix(.09,mix(.74,.97,rhCurl()),smoothstep(start,start+.26,v));'+#10+
    '  float width=mix(baseWidth,.97,tail)*(1.-.94*smoothstep(.50+.17*rhParam.w,1.,v));'+#10+
    '  float lateral=abs(fract(u)*2.-1.+.055*sin(v*5.4+seed));'+#10+
    '  float cut=1.-smoothstep(width-.21,width+.08,lateral-.123*tuft);'+#10+
    '  float roots=mix(smoothstep(start,start+.135,v+.052*tuft),1.,tail);'+#10+
    // Gaps in the combed base are fine wisps. Avoid long, opaque
    // ribbons across the forehead on the way to the sides.
    '  roots*=1.-.24*tied*(1.-tail);'+#10+
    '  float fibre=rhFibre(u*17.+seed+sin(v*3.+seed))*(1.-smoothstep(.02,.13,fwidth(u)));'+#10+
    '  float thread=rhFibre(u*49.+seed+sin(v*6.+seed)*2.)*(1.-smoothstep(.01,.048,fwidth(u)));'+#10+
    '  float coverage=mix(1.,atlas.a*cut*roots*(1.+.96*fibre+.84*thread),rhParam.z);'+#10+
    '  if(rhParam.z>.5&&rhParam.z<.7)coverage=max(coverage,(1.-smoothstep(.85,1.,v))*.93);'+#10+
    '  float edge=clamp(fwidth(coverage),.04,.42);'+#10+
    '  c.a=clamp((coverage-.415)/edge+.5,0.,1.);'+#10+
    '  if(c.a<.32)discard;'+#10+
    '  shade=mix(.18,.94,atlas.r)*(.68+.42*rhParam.w+.22*tuft*rhParam.z);'+#10+
    '  shade*=mix(.77,1.,smoothstep(.0,2.8,rhParam.y))*(1.+.62*fibre+.62*thread);'+#10+
    '  rhDensity=clamp(.45+.64*fibre+.48*thread+.23*roots+.18*tail,.19,1.23);'+#10+
    '  rhDensity*=1.+rhCurl()*(.48+.38*tuft);'+#10+
    '  if(rhParam.z>.5&&rhParam.z<.7){rhDensity*=1.53;shade*=1.24;}'+#10+
    '  shade*=1.-.42*tail*(1.-smoothstep(.011,.054,abs(v-.070)));'+#10+
    // The solid band shares the same geometry and uniform block.
    '  if(tied>.5&&rhParam.z<.5){rhDensity=.28;rhAlbedo=vec3(.039,.021,.022);'+#10+
    '   c=vec4(rhAlbedo,1.);return;}'+#10+
    ' }'+#10+
    // In the night pass the alpha attachment masks self-lit pixels.
    // Keep strand coverage for the cutout above, never emit light at a tip.
    ' if(castle_ScreenEmission)c.a=1.;'+#10+
    ' rhAlbedo=rhColor*max(.022,shade);c.rgb=rhAlbedo;'+#10+
    '}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r) {m=0.0;r=0.67;}'+#10+
    // A card is a bundle of fibres with open space between them. The
    // generic GGX environment response made each card a small grey mirror.
    'void PLUG_rider_environment_specular(inout vec3 s){'+#10+
    ' s=min(s*rhDensity*mix(.32,.54,rhCurl()),rhAlbedo*.46+vec3(.00275));}'+#10+
    RiderHairLightShader;
end;
function RiderHairLightShader:String;
begin
  Result:=
    // Compact R / TT / TRT lobes. Single-fibre scattering is approximated for
    // a card clump; no claim of full multiple scattering or strand visibility.
    'float rhGaussian(float x,float sigma) {return exp(-0.5*x*x/(sigma*sigma))/(2.5066283*sigma);}'+#10+
    'void PLUG_physical_light_contribution(inout vec3 light,const vec3 L,const vec3 N,const vec3 V) {'+#10+
    ' vec3 T=normalize(rhTangent),H=normalize(L+V+vec3(1e-7));float th=dot(T,H);'+#10+
    ' float wrap=max(dot(N,L)*0.65+0.35,0.0);'+#10+
    ' vec3 tint=mix(vec3(.39,.38,.37),sqrt(max(rhColor,vec3(.003))),.45);'+#10+
    ' vec3 cheap=rhAlbedo*(0.22*wrap)+rhDensity*tint*.029*pow(max(1.0-th*th,0.0),24.0);'+#10+
    ' if(rhDetail<0.01){light=cheap;return;}'+#10+
    ' float sl=clamp(dot(T,L),-0.99,0.99),sv=clamp(dot(T,V),-0.99,0.99);'+#10+
    ' vec3 lp=L-T*sl,vp=V-T*sv;'+#10+
    ' float phi=clamp(dot(lp,vp)/max(length(lp)*length(vp),1e-5),-1.0,1.0);'+#10+
    ' float cd=sqrt(max(1.0-0.25*(sl-sv)*(sl-sv),0.08));'+#10+
    ' float fh=sqrt(max(0.5+0.5*phi,0.0))*cd;'+#10+
    ' float F=0.0465+0.9535*pow(1.0-fh,5.0);'+#10+
    ' float longitudinal=sl+sv;'+#10+
    ' float R=rhGaussian(longitudinal+0.07,0.22)*sqrt(max(0.5+0.5*phi,0.0))*0.25;'+#10+
    ' float TT=rhGaussian(longitudinal-0.035,0.31)*exp(-3.65*phi-3.98);'+#10+
    ' float TRT=rhGaussian(longitudinal-0.14,0.43)*exp(9.0*phi-9.50);'+#10+
    ' vec3 absorption=pow(max(rhAlbedo,vec3(0.002)),vec3(0.65/cd));'+#10+
    ' vec3 single=tint*F*R+(1.0-F)*(1.0-F)*(absorption*TT+F*absorption*absorption*TRT);'+#10+
    ' vec3 scatter=rhAlbedo*(0.14+0.14*sqrt(max(dot(rhColor,vec3(0.2126,0.7152,0.0722)),0.0)))*wrap;'+#10+
    ' vec3 full=single*(1.69*rhDensity)+scatter;'+#10+
    ' float glint=pow(max(1.-th*th,0.),201.)*wrap;'+#10+
    ' full+=tint*glint*.122*rhDensity;'+#10+
    ' light=mix(cheap,full,rhDetail);'+#10+
    '}';
end;
end.

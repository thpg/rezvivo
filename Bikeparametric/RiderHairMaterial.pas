unit RiderHairMaterial;
{$mode objfpc}{$H+}
interface
function RiderHairVertexShader:String;
function RiderHairFragmentShader:String;
function RiderHairLightShader(StrandBinding:Boolean):String;
implementation
uses SysUtils, RiderHairData, ActorScreenMaterial;
function RiderHairVertexShader:String;
begin
  Result:=
    'attribute vec4 riderHairBind;'+#10+
    'attribute vec2 riderHairUV;varying vec2 rhUV;varying vec3 rhRestPosition;'+#10+
    'varying vec3 rhSurface;'+#10+
    'attribute vec3 riderHairRest,riderHairGuide,riderHairStrand,riderHairHelmet;'+#10+
    'uniform vec3 rhGuides['+IntToStr(HairPointCount)+'];'+#10+
    'uniform float rsAnimeFace;uniform vec4 raLook;'+#10+
    'uniform float rhHelmet,rhStyle,rhClothHat; ' + #10 + '#ifndef GL_ES' + #10 + 'uniform mat3 castle_NormalMatrix;' + #10 + '#endif' + #10 + ''+#10+
    'varying vec3 rhFlow; varying vec4 rhParam;'+#10+
    'vec3 rhPosedFlow=vec3(0.);'+#10+
    'vec3 rhRotate(vec3 p,vec3 a,vec3 b) {'+#10+
    ' vec3 v=cross(a,b);float c=clamp(dot(a,b),-1.0,1.0);'+#10+
    ' return p+cross(v,p)+cross(v,cross(v,p))/max(1.0+c,0.08);'+#10+
    '}'+#10+
    'void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n) {'+#10+
    ' rhSurface=p.xyz;'+#10+
    ' rhPosedFlow=riderHairStrand;'+#10+
    // Added scalp locks share the original topology across styles.
    // Collapse them before rasterization (and in the shadow pass) when
    // unused. Knit caps retain short locks below the band at the ears.
    ' if(riderHairBind.x< -1.5){'+#10+
    '   float zone=riderHairBind.z;float t=riderHairBind.y;'+#10+
    '   if(rsAnimeFace*raLook.w<.5 || (rhHelmet>.5 && (rhClothHat<.5||zone<.5))){p.xyz=vec3(0.,.07,.03);return;}'+#10+
    '   bool tied=abs(rhStyle-4.)<.1||rhStyle>8.5;'+#10+
    '   if(zone>2.5&&tied){p.xyz=vec3(0.,.07,.03);return;}'+#10+
    '   float part=fract(dot(raLook.rgb,vec3(5.2,2.7,1.9))+.149*rhStyle);'+#10+
    '   p.xyz+=riderHairHelmet*smoothstep(.15,.83,part);'+#10+
    '   if(raLook.r<raLook.b){p.x=-p.x;n.x=-n.x;rhPosedFlow.x=-rhPosedFlow.x;}'+#10+
    '   if(zone>.5){'+#10+
    '     float lengthen=step(7.5,rhStyle)*.020+.018*(.45-part);'+#10+
    '     lengthen+=step(2.5,zone)*(.012+.014*sin(15.*riderHairBind.w+3.*part));'+#10+
    '     if(!tied)lengthen+=.023*smoothstep(.30,.58,raLook.b-raLook.r);'+#10+
    '     p.y-=lengthen*t*t;'+#10+
    // A convex sweep curves into a narrow tip, with staggered ends.
    '     float bend=sin(21.*riderHairBind.w+3.*part);'+#10+
    '     float sweep=t*t*(1.-t);'+#10+
    '     p.x+=sign(p.x)*sweep*(.029+.052*bend);'+#10+
    '     p.z+=sweep*.050*bend;'+#10+
    '     p.x+=sign(p.x)*(.0045*t*sin(9.*t+6.*part)-.002*t*t*step(1.5,zone));'+#10+
    '     if(rhClothHat>.5)p.xz-=vec2(p.x,p.z-.038)*.18*smoothstep(.015,.083,p.y);'+#10+
    '   }'+#10+
    '   rhSurface=p.xyz;return;'+#10+
    ' }'+#10+
    // The tight cap follows the same comb direction as the swept locks.
    // Use the surface tangent rather than a horizontal band of highlights.
    ' if(riderHairBind.x<0. && (abs(rhStyle-4.)<.1||rhStyle>8.5||abs(rhStyle-1.)<.1)){'+#10+
    '  float temple=1.-smoothstep(.007,.062,abs(p.x));'+#10+
    '  vec3 comb=vec3(0.,-.37+.34*temple*smoothstep(.02,.116,p.z),-.93);'+#10+
    '  if(abs(rhStyle-1.)<.1)comb.x=.30;'+#10+
    '  vec3 along=comb-n*dot(n,comb);'+#10+
    '  rhPosedFlow=normalize(along+.012*riderHairStrand+vec3(1e-7));}'+#10+
    ' if(riderHairBind.x<0. && rsAnimeFace<.5 && rhHelmet<.5 && rhClothHat<.5){'+#10+
    '   // A changing part over the skull. Taper to zero before the ear and'+#10+
    '   // at the hairline, where lifting the shell opens a visible gap.'+#10+
    '   // The highest detail groom rests on the same triangles as the'+#10+
    '   // forehead. Feather the fitted shell down to the actual skin.'+#10+
    '   // Preserve the extra clearance of the enclosing coarse meshes.'+#10+
    '   vec3 shell=p.xyz-riderHairRest;'+#10+
    '   float exact=riderHairBind.w;'+#10+
    '   float front=smoothstep(-.018,.028,riderHairRest.z);'+#10+
    '   float rim=1.-smoothstep(.109,.14,riderHairRest.y);'+#10+
    '   p.xyz-=shell*(exact*front*rim*.72);'+#10+
    '   rhSurface=p.xyz;'+#10+
    '   float upper=smoothstep(.108,.158,p.y);'+#10+
    '   float mass=sin(33.*p.x+13.*p.z+.64);'+#10+
    '   float lift=.00385+.00135*mass;'+#10+
    '   if(abs(rhStyle-1.)<.1)lift+=.00285+.00091*sin(57.*p.x+26.*p.z+1.);'+#10+
    '   float tied=max(step(8.5,rhStyle),1.-step(.1,abs(rhStyle-4.)));'+#10+
    '   p.xyz+=n*(riderHairBind.y+upper*lift*(1.-.56*tied));'+#10+
    ' }'+#10+
    { The short undercoat has a common rest surface with the face at
      LOD0. Taper only below the pressure band. Higher clearance at the
      crown closes the vents and the coarse scalp keeps its full shell. }
    ' if(riderHairBind.x<0. && rhHelmet>.5 && rhClothHat<.5 && rsAnimeFace<.5 && abs(rhStyle-1.)<.1) {'+#10+
    '   float band=1.-smoothstep(.068,.106,riderHairRest.y);'+#10+
    '   float scalp=riderHairBind.w*band;'+#10+
    '   p.xyz-=scalp*(p.xyz-riderHairRest)*.59;'+#10+
    '   rhSurface=p.xyz;'+#10+
    ' }'+#10+
    ' if(riderHairBind.x>=0.0) {'+#10+
    // A cap or helmet holds short hair close to the head. The undercoat
    // remains visible around the ear and neck. Fold the separate loose
    // cards into the cap before animating them. Otherwise a clipped card
    // can stick straight out of the lower edge when the head turns.
    '  if((rhClothHat>.5 || (rhHelmet>.5 && rsAnimeFace<.5)) && abs(rhStyle-1.)<.1){p.xyz=vec3(0.,.07,.03);return;}'+#10+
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
    '  bool ringlet=abs(rhStyle-3.)<.1||abs(rhStyle-7.)<.1;'+#10+
    '  if(ringlet)bend*=min(1.,.006/max(.001,length(offset)));'+#10+
    '  if(abs(rhStyle-4.)<.1&&riderHairBind.x<95.5)bend*=min(1.,.012/max(.001,length(offset)));'+#10+
    '  if(abs(rhStyle-4.)<.1&&riderHairBind.x>=95.5)bend*=min(1.,.017/max(.001,length(offset)));'+#10+
    '  vec3 driven=mix(a,b,fract(s))+mix(offset,rhRotate(offset,old,flow),bend);'+#10+
    { On a short crop several locks share one moving guide. A fast
      turn can push an entire card through the outer shell. Limit the
      combined translation and rotation with a soft travel bound.
      The first 12 guides on tied styles (six on locks) are the
      scalp. Leave free lengths and braid dynamics untouched. }
    '  bool crop=abs(rhStyle-1.)<.1;'+#10+
    '  bool boundRoot=(abs(rhStyle-4.)<.1||rhStyle>8.5) && riderHairBind.x<(rhStyle>11.5?48.:96.);'+#10+
    '  if(rsAnimeFace<.5 && rhHelmet<.5 && rhClothHat<.5 && (crop||ringlet||boundRoot)){'+#10+
    '    vec3 travel=driven-p.xyz;'+#10+
    '    float freeTip=smoothstep(.7,6.8,s);'+#10+
    '    float bound=crop ? .00077+.00192*freeTip : .00093+.00278*freeTip;'+#10+
    '    float weight=bound*inversesqrt(dot(travel,travel)+bound*bound);'+#10+
    '    driven=p.xyz+weight*travel;'+#10+
    '    flow=normalize(mix(old,flow,weight)+vec3(0.,1.e-7,0.));'+#10+
    '  }'+#10+
    '  p.xyz=driven;'+#10+
    '  n=normalize(rhRotate(n,old,flow));'+#10+
    '  rhPosedFlow=normalize(rhRotate(riderHairStrand,old,flow));'+#10+
    { Leave some air above the crown and between swept locks. In a
      helmet or hat keep the existing, mechanically constrained shape. }
    '  if(rsAnimeFace<.5 && rhHelmet<.5 && rhClothHat<.5){'+#10+
    '    if(ringlet){'+#10+
    '      float brow=smoothstep(.058,.096,p.z)*(1.-smoothstep(.102,.147,p.y));'+#10+
    '      float polish=smoothstep(.12,1.95,s)*brow;'+#10+
    '      p.y+=.0074*polish;'+#10+
    '      p.z-=.0027*polish;'+#10+
    '      rhSurface=p.xyz;'+#10+
    '    }'+#10+
    '    float swept=max(step(8.5,rhStyle),1.-step(.1,abs(rhStyle-4.)));'+#10+
    '    float lock=sin(riderHairBind.x*2.39+1.17);'+#10+
    '    float free=smoothstep(.4,2.1,s)*(1.-smoothstep(4.7,7.,s));'+#10+
    '    free*=smoothstep(.055,.122,p.y)*smoothstep(-.069,.023,p.z)*swept;'+#10+
    '    p.xyz+=normalize(vec3(p.x,p.y-.055,p.z-.012)+vec3(0.,1.e-6,0.))*(.0021+.0014*lock)*free*smoothstep(.096,.142,p.y);'+#10+
    '  }'+#10+
    ' } else if(abs(rhStyle-3.0)<0.1||abs(rhStyle-7.0)<0.1){'+#10+
    '  float lump=sin(p.x*147.0+p.z*61.0)*sin(p.y*191.0-p.z*127.0);'+#10+
    '  p.xyz+=n*(.0042+.0018*lump)*(1.0-.85*rhHelmet);'+#10+
    ' }'+#10+
    // The real groom includes thin flyaways around the crown. Compress
    // them slightly for slick styles and fold into the painted scalp.
    // Keep the length of loose tails, braids and curls.
    ' if(riderHairBind.x>=0.){'+#10+
    '  float sleek=max(step(8.5,rhStyle),1.-step(.1,abs(rhStyle-4.)));'+#10+
    // On a short, combed cut the larger cards follow the temple,
    // leaving a few finer tips clear of the main hair mass.
    '  float combed=1.-step(.1,abs(rhStyle-1.));'+#10+
    '  float tuck=mix((.091-.025*(1.-rsAnimeFace)*(1.-rhHelmet)*smoothstep(.091,.141,p.y))*sleek+.048*combed*step(.7,riderHairBind.z),.21,rsAnimeFace*raLook.w);'+#10+
    '  float stray=smoothstep(.028,.115,p.y)*smoothstep(-.112,-.046,p.z);'+#10+
    '  // Keep the side strands rooted when the high detail cap tapers'+#10+
    '  // towards the temples. Leave hanging ends and curls free to move.'+#10+
    '  if(rsAnimeFace<.5 && rhClothHat<.5 && rhHelmet<.5 && riderHairBind.z>.5){'+#10+
    '    float side=smoothstep(.039,.063,abs(p.x))*smoothstep(-.042,.016,p.z);'+#10+
    '    float close=(1.-smoothstep(.091,.133,p.y))*side;'+#10+
    '    tuck+=close*(.096*combed+.046*sleek);'+#10+
    '  }'+#10+
    '  p.xyz-=vec3(p.x,p.y-.061,p.z-.032)*(tuck*stray);'+#10+
    '  // The short groom has a real outer layer. Keep its roots embedded'+#10+
    '  // but let the middle of a lock return above the lifted cap.'+#10+
    '  if(combed>.5 && rsAnimeFace<.5 && rhHelmet<.5 && rhClothHat<.5){'+#10+
    '    float crown=smoothstep(.090,.145,p.y);'+#10+
    '    // The thin flyaways already lie up to 5 mm above the roots of'+#10+
    '    // the broader clumps. Do not bend both around the same peak.'+#10+
    '    float loose=smoothstep(-.4,3.7,riderHairBind.y);'+#10+
    '    float lift=.00158+.00243*riderHairBind.w;'+#10+
    '    lift*=.92+.19*smoothstep(3.2,7.,riderHairBind.y);'+#10+
    '    vec3 outDir=normalize(vec3(p.x,p.y-.066,p.z-.014)+vec3(0.,1.e-6,0.));'+#10+
    '    p.xyz+=outDir*(crown*loose*lift);'+#10+
    { Separate the clumps near the crown, then turn the tips back into
      the comb direction. Keep their root fixed and carry the tilt into
      the tangent used by the anisotropic highlight. }
    '    float t=riderHairBind.y*(1./7.);'+#10+
    '    float seed=riderHairBind.w;'+#10+
    '    float front=smoothstep(-.044,.088,p.z);'+#10+
    '    float strand=sin(seed*176.1);'+#10+
    '    float fan=sin(63.*p.x+28.*p.z+1.4);'+#10+
    '    float curve=t*(2.52-2.24*t);'+#10+
    '    float wave=(.0062+.0016*fan+.00323*strand)*curve;'+#10+
    '    float sweep=t*(.014+.005*fan+.007*sin(67.*seed)-.0021*sin(6.283*t+strand));'+#10+
    '    vec3 side=vec3(1.,.04,-.05)-outDir*outDir.x;'+#10+
    '    float reach=crown*(.24+.76*front);'+#10+
    '    float flank=smoothstep(.018,.056,abs(p.x));'+#10+
    '    float pull=t*(.007+.015*flank);'+#10+
    '    vec3 along=vec3(.23,-.24*flank,-1.);'+#10+
    '    along-=outDir*dot(outDir,along);'+#10+
    '    p.xyz+=reach*(outDir*wave+side*sweep*(1.-.88*flank)+along*pull);'+#10+
    '    rhPosedFlow=normalize(rhPosedFlow+reach*(side*.27+along*.48*flank));'+#10+
    '    rhSurface=p.xyz;'+#10+
    '  }'+#10+
    ' }'+#10+
    // Keep loose locks inside the knit band. Release them progressively
    // below the ear, leaving the tied lengths free to follow the guides.
    ' if(rhClothHat>1.5 && riderHairBind.x>=0.0){'+#10+
    '  vec2 q=vec2(p.x,p.z-.038)/vec2(.073,.094);float r=max(length(q),.001),c=q.y/r;'+#10+
    '  float edge=.062+.026*c+.006*max(0.,-c);'+#10+
    '  float wrap=smoothstep(edge-.034,edge-.002,p.y);'+#10+
    '  if(abs(rhStyle-1.)<.1||abs(rhStyle-8.)<.1)wrap=max(wrap,.92*smoothstep(-.046,.026,p.y));'+#10+
    '  p.xz-=vec2(p.x,p.z-.038)*(wrap*max(0.,1.-.989/r));rhSurface=p.xyz;'+#10+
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
    'uniform vec3 rhColor,rhScalpTone;uniform float rhDetail,rhStyle,rhHelmet;'+#10+
    'vec3 rhTangent=vec3(0.0,1.0,0.0);vec3 rhAlbedo;float rhDensity=1.0,rhRoot=0.;'+#10+
    'float rhCurl(){return max(1.0-step(0.1,abs(rhStyle-3.0)),1.0-step(0.1,abs(rhStyle-7.0)));}'+#10+
    'float rhHash(vec3 p){p=fract(p*vec3(0.1031,0.1030,0.0973));p+=dot(p,p.yxz+33.33);return fract((p.x+p.y)*p.z);}'+#10+
    'float rhNoise(vec3 p){vec3 i=floor(p),u=fract(p);u=u*u*(3.0-2.0*u);'+#10+
    ' return mix(mix(mix(rhHash(i),rhHash(i+vec3(1,0,0)),u.x),mix(rhHash(i+vec3(0,1,0)),rhHash(i+vec3(1,1,0)),u.x),u.y),'+#10+
    ' mix(mix(rhHash(i+vec3(0,0,1)),rhHash(i+vec3(1,0,1)),u.x),mix(rhHash(i+vec3(0,1,1)),rhHash(i+vec3(1,1,1)),u.x),u.y),u.z);}'+#10+
    // Filtered one-dimensional noise follows a lock from the hairline
    // towards the crown. Unlike a periodic wave it has no regular comb.
    'float rhFibre(float x){float k=floor(x);float s=fract(x);s=s*s*(3.-2.*s);'+#10+
    ' return mix(rhHash(vec3(k,2.,4.)),rhHash(vec3(k+1.,2.,4.)),s)-.5;}'+#10+
    {$I RiderAnimeHair.glsl.inc}+#10+
    { Painted highlights belong to the portrait. Without this tag the
      screen shader classifies a mint strand as sunlit vegetation. }
    PortraitDetailSurfaceFS+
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
    ' if(rsAnimeFace>.5)return;'+#10+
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
    ' if(rhParam.x< -1.5){'+#10+
    '   rhAlbedo=rhColor*.68;rhDensity=1.;c=vec4(rhAlbedo,1.);return;'+#10+
    ' }'+#10+
    ' float shade=0.9;float rootTint=0.,scalpGain=1.024;'+#10+
    ' if(rhParam.x<0.0) {'+#10+
    '  vec3 p=rhRestPosition-vec3(0.0,0.065,-0.003);'+#10+
    '  float az=atan(p.x,p.z),front=p.z/max(length(p.xz),1e-8);'+#10+
    '  float hairline=-.012+.046*smoothstep(-.75,.15,front)+.077*smoothstep(.25,.85,front);'+#10+
    '  float pony=max(1.-step(.1,abs(rhStyle-4.)),step(8.5,rhStyle));'+#10+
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
    // A soft central peak and two different temples for tied hair.
    '  float swept=1.-step(.1,abs(rhStyle-1.));'+#10+
    '  float shortCut=swept*(1.-rhHelmet)*(1.-rsAnimeFace);float brow=abs(az-.055-.03*shortCut);'+#10+
    '  float temple=smoothstep(.15,.55,brow)*(1.-smoothstep(.55,.79,brow));'+#10+
    '  hairline+=pony*(.0046*temple-.002*(1.-smoothstep(.08,.33,brow))-.004)*(1.-ear);'+#10+
    '  hairline+=swept*mix(.006*temple-.0025+.003*coarse,.008*temple-.003+.0014*coarse,shortCut)*(1.-ear);'+#10+
    '  if(rsAnimeFace>.5)hairline+=rhFringe(az,pony,front,p.y);'+#10+
    '  if(rsAnimeFace<.5){'+#10+
    '    float edgeMass=(1.-ear)*smoothstep(.19,.77,front);'+#10+
    '    float corner=smoothstep(.22,.58,front)*(1.-smoothstep(.71,.95,front));'+#10+
    '    hairline+=.0006*ear+.0026*corner+.00125*temple;'+#10+
    '    float sideburn=smoothstep(.29,.466,front)*(1.-smoothstep(.53,.67,front));'+#10+
    '    float sweepUp=smoothstep(.51,.68,front)*(1.-smoothstep(.70,.77,front));'+#10+
    '    hairline+=(1.-rhHelmet)*(.51+.49*swept)*(.004*sweepUp-.013*sideburn+.0017*sin(6.*az+2.));'+#10+
    '    hairline+=edgeMass*(.0028*sin(6.7*az+.53)-.0024*coarse+.0017*temple-.0013*wisp*shortHair-.0018*baby);'+#10+
    // The compressed hair under the helmet sits under the front vents.
    '    hairline-=rhHelmet*.0052*smoothstep(.77,.94,front);'+#10+
    '    float neckline=1.-smoothstep(-.91,-.38,front);'+#10+
    '    if(rhHelmet>.5 && rhClothHat<.5 && swept>.5){'+#10+
    '      float rim=1.-smoothstep(-.42,.15,front);'+#10+
    '      float neck=-.007+.028*smoothstep(-.991,-.11,front)+.0016*sin(73.*p.x-.61);'+#10+
    '      neck+=.0017*coarse+.0012*shortHair*wisp+.0011*baby;'+#10+
    '      hairline=mix(hairline,neck,rim);'+#10+
    '      hairline+=((-.0011*coarse-.0015*shortHair*wisp-.0018*baby-.0009)*ear-.0128*sideburn+.0013*sin(6.*az+2.));'+#10+
    '    }'+#10+
    '    hairline+=swept*(1.-rhHelmet)*(.0175*neckline-.0032*corner-.0019*ear+.0012*coarse);'+#10+
    '    float neckEdge=swept*(1.-rhHelmet)*(1.-smoothstep(-.77,-.32,front));'+#10+
    '    hairline=mix(hairline,.012+.0024*coarse+.0021*shortHair*wisp+.0013*baby+.0013*sin(145.*p.x),neckEdge);'+#10+
    '  }'+#10+
    '  float gap=rhRestPosition.y-hairline;float edge=max(fwidth(rhRestPosition.y),.00042);'+#10+
    '  float roots=smoothstep(-.0015,.0117,gap);'+#10+
    // A meridian about the tail axis is constant along a combed lock.
    // Deflect that axis away from the forehead close to the hairline.
    '  float crown=.31*(1.-smoothstep(.007,.071,abs(p.x)));'+#10+
    '  float sweep=atan(p.x,p.y-.399*p.z+max(0.,p.z)*crown);'+#10+
    '  float stream=mix(az+.032*sin(az*5.+p.z*31.+.48)+.018*sin(p.y*58.+az*11.),'+#10+
    '    sweep+.024*sin(p.z*58.+sweep*4.)+.016*sin(p.y*94.+p.z*36.+sweep*7.)-1.42*swept*p.y,pony+swept);'+#10+
    '  if(rsAnimeFace<.5 && swept>.5){'+#10+
    // A short cut sweeps back over the crown, then grows down at
    // the nape. Only tied hair converges towards a single tail.
    '    float high=smoothstep(.007,.088,p.y);'+#10+
    '    float fall=(1.-.85*high)*(1.-smoothstep(-.058,.038,p.z));'+#10+
    '    float layer=p.y+.009-.13*p.z;'+#10+
    '    float arc=atan(p.x,.5*(sqrt(layer*layer+.001)+layer));'+#10+
    '    float nape=12.3*p.x+.039*sin(93.*p.x+56.*p.y+1.1)+.16*high;'+#10+
    '    float comb=mix(arc-.13*high+.036*sin(36.*p.z-22.*p.y+3.1*arc),nape,fall);'+#10+
    '    stream=comb+.017*sin(14.*comb+41.*p.z-33.*p.y)+.009*sin(24.*comb-68.*p.z+1.4);'+#10+
    '    float templeBend=smoothstep(.72,.862,front)*(1.-smoothstep(.049,.112,p.y));'+#10+
    '    stream+=.067*templeBend;'+#10+
    '  }'+#10+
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
    // Vary the fibre direction inside each lock using the same filtered
    // rest-space signal that colours it. The glint follows the strands.
    '  float skew=(.32*flow+.35*lock+.11*strand+.18*coarse)*(pony+swept);'+#10+
    '  rhTangent=normalize(rhTangent+cross(n,rhTangent)*skew+n*(skew*.54));'+#10+
    '  rhDensity*=1.-pony*(.37+.31*(1.-roots))-.10*swept;'+#10+
    '  float parting=(.007*flow+.006*strand+.0032*lock)*(pony+swept)*(1.-.77*ear);'+#10+
    '  if(rsAnimeFace>.5)parting*=.16;'+#10+
    // The first millimetres of roots are thin enough to show skin.
    // Fade their warmth before reaching the scalp crown, under any style.
    '  float babyLine=(1.-roots)*smoothstep(-.16,.65,front);'+#10+
    '  if(rsAnimeFace<.5){'+#10+
    '    // Comb fine strands into the main mass rather than lighting the'+#10+
    '    // scalp as a single smooth sheet. Filter the roots in rest space.'+#10+
    '    float brush=rhFibre(stream*272.+.86*lock+.98*fine*.014);'+#10+
    '    brush*=1.-smoothstep(.0012,.011,width);'+#10+
    '    float sideRoot=smoothstep(-.23,.27,front)*(1.-smoothstep(.84,.97,front));'+#10+
    '    float tufts=rhFibre(az*73.-.35*sin(16.*az)+p.y*96.)*shortHair;'+#10+
    '    tufts=mix(tufts,.79*flow+.21*lock,sideRoot);'+#10+
    '    float lift=clamp(.51+.65*tufts+.34*strand+.55*brush,0.,1.);'+#10+
    '    // The roots at the temple run nearly horizontally. A second field'+#10+
    '    // of vertical strokes across these fibres would look like a net.'+#10+
    '    float line=babyLine*(1.-.30*ear);'+#10+
    '    parting*=1.-.58*line;'+#10+
    '    parting+=line*((.0011*wisp+.0012*baby)*(1.-sideRoot)+.0023*brush+.0021*tufts+.0011);'+#10+
    '    parting*=1.-.58*sideRoot;'+#10+
    '    float temples=sideRoot*(.44+.56*swept)*(1.-rhHelmet);'+#10+
    '    float rootWave=.53*brush+.51*flow+.52*strand;'+#10+
    '    parting+=temples*(.0057*rootWave+.0026*brush-.0013);'+#10+
    '    if(swept>.5 && rhHelmet<.5){'+#10+
    '      float crownEdge=smoothstep(.15,.83,front);'+#10+
    '      float sideEdge=(1.-smoothstep(-.8,-.4,front));'+#10+
    '      float rootsNoise=.0011*wisp+.0012*baby+.0012*tufts+.0014*flow+.0008*strand;'+#10+
    '      parting*=.52-.31*crownEdge;'+#10+
    '      parting+=.83*rootsNoise-.0015*sideEdge+.0004*crownEdge;'+#10+
    '    }'+#10+
    '    float clipped=swept*rhHelmet*max(0.,1.-rhClothHat)*(1.-smoothstep(.59,.87,front));'+#10+
    '    parting=mix(parting,.00265*brush+.00172*flow+.0018*strand+.00121*tufts+.0009*wisp,clipped);'+#10+
    '    float edgeY=gap+parting;'+#10+
    '    float sparse=smoothstep(.0007,.006+edge,edgeY+.0021-.0037*lift+.0026*flow+.0015*strand);'+#10+
    '    float soft=1.-smoothstep(.0,.00235+edge,edgeY);'+#10+
    '    float transition=max(soft,(1.-sparse)*clamp(.70+.43*lift-.58*flow-.58*strand,.21,1.));'+#10+
    '    float filaments=stream*250.+1.78*tufts+.47*coarse+.75*sin(61.*p.z+16.*stream);'+#10+
    '    float strandPx=fwidth(filaments);'+#10+
    '    float rootsFine=rhFibre(filaments)*(1.-smoothstep(.42,1.52,strandPx));'+#10+
    '    float wisps=1.-(.87-.18*sideRoot)*smoothstep(-.03,.39,rootsFine)*smoothstep(.0004,.005,edgeY+.008*temples);'+#10+
    '    rootTint=transition*mix(.80,1.,max(max(line,sideRoot),.82*ear))*wisps*(1.-.94*rhHelmet);'+#10+
    '    if(swept>.5 && rhHelmet<.5){'+#10+
    '      scalpGain=1.12;float combed=.26*brush+.46*rootsFine+.21*flow+.39*strand;'+#10+
    '      float sparseRoot=1.-smoothstep(-.0002,.0045+edge,.8*edgeY+.2*gap+.0034*combed-.0016*tufts);'+#10+
    '      float fade=1.-smoothstep(.00003,.0014+edge,edgeY);'+#10+
    '      rootTint=mix(clamp(.15*rootTint+sparseRoot*(.74+.095*lift-.77*combed),0.,1.),1.,fade);'+#10+
    '    }'+#10+
    '    if(clipped>0.){'+#10+
    '      float fadeN=1.-smoothstep(-.00044,.0068+edge,edgeY-.0010+(.51*rootsFine+.36*strand+.4*brush)*.0057);'+#10+
    '      rootTint=mix(rootTint,clamp(fadeN*(.79-.32*rootsFine),0.,1.),clipped);'+#10+
    '    }'+#10+
    '    shade*=max(.41,1.+.51*brush+.28*strand);'+#10+
    '    rhDensity*=(1.+.24*brush+.07*tufts)*(1.-.58*rootTint);'+#10+
    '    if(swept>.5){'+#10+
    '      // Changes of comb direction and depth vary continuously along a'+#10+
    '      // lock. Keep the highest frequencies out of the distant mips.'+#10+
    '      float run=1.4*p.z-.97*p.y+.011*sin(2.6*stream+13.*p.z);'+#10+
    '      float lockId=stream*14.+.61*sin(39.*run+3.*stream);'+#10+
    '      float thick=rhFibre(lockId)*(1.-smoothstep(.032,.119,width));'+#10+
    '      float seed=stream*51.+1.06*thick+.64*sin(60.*run+.2*lockId);'+#10+
    '      float fork=rhFibre(seed)*(1.-smoothstep(.012,.036,width));'+#10+
    '      float taper=.68+.32*cos(seed+73.*run);'+#10+
    '      float split=rhFibre(stream*139.+165.*run+1.7*fork+2.1*thick)*(1.-smoothstep(.003,.011,width));'+#10+
    '      float grain=rhFibre(248.*stream-133.*run+3.6*fork)*(1.-smoothstep(.002,.008,width));'+#10+
    '      float tress=clamp(.414+.28*thick+.23*fork*taper+.21*flow+.21*brush+.28*split+.32*grain,.089,.95);'+#10+
    // Break the comb lines into overlapping tufts at portrait distances.
    // Keep the sub-millimetre variation fixed in the skin's rest frame.
    '      float detail=1.-smoothstep(.00042,.00127,max(length(dFdx(p)),length(dFdy(p))));'+#10+
    '      float direction=stream*252.+182.*run-36.*p.x+1.4*thick+.92*fork;'+#10+
    '      float shadeLock=1.-smoothstep(.73,1.98,fwidth(direction));'+#10+
    '      float tint=0.;'+#10+
    '      if(detail>.001){'+#10+
    '        float varyHair=rhFibre(17.*stream+89.*p.y+46.*run);'+#10+
    '        float bristle=rhNoise(vec3(stream*271.+fork,run*186.+7.*thick,p.y*105.))-.5;'+#10+
    '        float fib=rhFibre(direction)*shadeLock;'+#10+
    '        tint=(.25*varyHair+.53*bristle+.49*fib)*detail;'+#10+
    '      }'+#10+
    '      shade=mix(shade,max(.06,.17+.62*tress+tint),.98*roots);'+#10+
    '      rhDensity*=.73+.77*tress;'+#10+
    '      rhTangent=normalize(rhTangent+cross(n,rhTangent)*(.35*fork+.42*thick+.23*split));'+#10+
    '    }'+#10+
    '  }'+#10+
    '  c.a=smoothstep(-edge,edge,gap+parting);if(c.a<mix(.14,.5,rsAnimeFace))discard;'+#10+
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
    '  float braid=step(8.5,rhStyle);'+#10+
    '  float swept=1.-step(.1,abs(rhStyle-1.));'+#10+
    '  float baseWidth=mix(.09,mix(.74,.97,rhCurl()),smoothstep(start,start+.26,v));'+#10+
    '  float width=mix(baseWidth,.97,tail)*(1.-.94*smoothstep(.50+.17*rhParam.w,1.,v));'+#10+
    '  float lateral=abs(fract(u)*2.-1.+.055*sin(v*5.4+seed));'+#10+
    '  float cut=1.-smoothstep(width-.21,width+.08,lateral-.123*tuft);'+#10+
    '  float roots=mix(smoothstep(start,start+.135,v+.052*tuft),1.,tail);'+#10+
    // Gaps in the combed base are fine wisps. Avoid long, opaque
    // ribbons across the forehead on the way to the sides.
    '  roots*=1.-.24*tied*(1.-tail)-(.30*braid+.38*swept)*step(.7,rhParam.z);'+#10+
    '  float shortTop=swept*(1.-rsAnimeFace)*(1.-rhHelmet)*smoothstep(.079,.132,rhSurface.y);'+#10+
    '  roots*=1.+.37*shortTop;'+#10+
    '  float fibre=rhFibre(u*17.+seed+sin(v*3.+seed))*(1.-smoothstep(.02,.13,fwidth(u)));'+#10+
    '  float thread=rhFibre(u*49.+seed+sin(v*6.+seed)*2.)*(1.-smoothstep(.01,.048,fwidth(u)));'+#10+
    '  float coverage=mix(1.,atlas.a*cut*roots*(1.+.96*fibre+.84*thread),rhParam.z);'+#10+
    '  if(rhParam.z>.5&&rhParam.z<.7)coverage=max(coverage,(1.-smoothstep(.85,1.,v))*.93);'+#10+
    '  if(rsAnimeFace<.5 && rhParam.z>.5){'+#10+
    { Break the straight cut on both sides, taper before the last
      segment. Root and tip coverage must survive atlas mip changes. }
    '    float crown=smoothstep(.124,.166,rhSurface.y);'+#10+
    '    float side=1.-smoothstep(.05,.72,lateral-.15*thread-.13*fibre);'+#10+
    '    float split=mix(.40,1.,smoothstep(-.37,.17,fibre+.62*thread));'+#10+
    '    float endMask=1.-smoothstep(.59+.19*rhParam.w,.99,v+.19*lateral-.19*thread-.12*fibre);'+#10+
    '    if(rhCurl()>.5 && rhClothHat<.5 && rhHelmet<.5){'+#10+
    '      float overBrow=smoothstep(.045,.088,rhSurface.z)*(1.-smoothstep(.113,.135,rhSurface.y));'+#10+
    '      coverage*=side*split*endMask*(1.-.93*overBrow);'+#10+
    '    }else if(swept>.5 && rhClothHat<.5 && rhHelmet<.5){'+#10+
    '      coverage*=side*(.63+.37*split)*(.31+.69*endMask)*(.53+.47*crown);'+#10+
    '      coverage=max(coverage,(.66+.93*fibre+.68*thread)*side*endMask*roots*crown);'+#10+
    '      float clump=step(.7,rhParam.z);'+#10+
    '      float tip=1.-smoothstep(.47,.81,v+.25*lateral-.19*thread);'+#10+
    '      coverage*=mix(.72+.28*tip,.17+.45*tip+.17*crown,clump);'+#10+
    '    }'+#10+
    '    // Leave the temple to the undercoat. Apply this mask after both'+#10+
    '    // cutouts so neither a card nor a single loose tip crosses bare skin.'+#10+
    '    float temple=smoothstep(.039,.057,abs(rhSurface.x))*smoothstep(-.011,.019,rhSurface.z);'+#10+
    '    if(swept>.5 && rhClothHat<.5 && rhHelmet<.5){'+#10+
    '      float nape=1.-smoothstep(-.056,-.010,rhSurface.z);'+#10+
    '      coverage*=1.-nape*(1.-smoothstep(.026,.062,rhSurface.y));'+#10+
    '    }'+#10+
    '    coverage*=1.-temple*(1.-smoothstep(.096,.117,rhSurface.y));'+#10+
    '  }'+#10+
    '  coverage*=1.-(.7-.56*shortTop)*swept*smoothstep(.78,.97,v)*step(.5,rhParam.z);'+#10+
    '  if(rsAnimeFace>.5 && rhParam.z>.7){'+#10+
    '    float reach=1.-smoothstep(.72,.99,v);'+#10+
    '    float clump=1.-smoothstep(.45,.81,lateral-.11*tuft);'+#10+
    '    coverage=mix(coverage,clump*roots*reach,.84);'+#10+
    '    if(raLook.w>.5 && rhParam.x<95.5)coverage*=1.-smoothstep(.090,.14,rhSurface.y);'+#10+
    '  }'+#10+
    '  float edge=clamp(fwidth(coverage),.04,.42);'+#10+
    '  c.a=clamp((coverage-.415)/edge+.5,0.,1.);'+#10+
    '  if(c.a<.32)discard;'+#10+
    '  shade=mix(.18,.94,atlas.r)*(.68+.42*rhParam.w+.22*tuft*rhParam.z);'+#10+
    '  shade*=mix(.77,1.,smoothstep(.0,2.8,rhParam.y))*(1.+.62*fibre+.62*thread);'+#10+
    '  rhDensity=clamp(.45+.64*fibre+.48*thread+.23*roots+.18*tail,.19,1.23);'+#10+
    '  rhDensity*=1.+rhCurl()*mix(-.18+.28*tuft,.48+.38*tuft,rsAnimeFace)-.27*braid-.39*swept-.17*shortTop;'+#10+
    '  if(rhParam.z>.5&&rhParam.z<.7){rhDensity*=1.53-.48*shortTop;shade*=1.24-.31*shortTop;}'+#10+
    // Match the value of the underlying fibres so the roots blend
    // into the same sweep instead of forming a row of dark wedges.
    '  shade=mix(shade,.621+.38*fibre+.25*thread+.07*tuft,.83*swept-.18*shortTop);'+#10+
    '  shade*=1.+shortTop*(-.28+.18*(rhParam.w-.5)+.23*tuft);'+#10+
    '  shade*=1.-.42*tail*(1.-smoothstep(.011,.054,abs(v-.070)));'+#10+
    // The solid band shares the same geometry and uniform block.
    '  if(tied>.5&&rhParam.z<.5){rhDensity=.28;rhAlbedo=vec3(.039,.021,.022);'+#10+
    '   rhHairTie=1.;c=vec4(rhAlbedo,1.);return;}'+#10+
    ' }'+#10+
    // In the night pass the alpha attachment masks self-lit pixels.
    // Keep strand coverage for the cutout above, never emit light at a tip.
    ' if(castle_ScreenEmission)c.a=1.;'+#10+
    ' rhRoot=rootTint;rhAlbedo=mix(rhColor*max(.022,shade),rhScalpTone*scalpGain,rootTint);c.rgb=rhAlbedo;'+#10+
    '}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r) {m=0.0;r=0.67;}'+#10+
    // A card is a bundle of fibres with open space between them. The
    // generic GGX environment response made each card a small grey mirror.
    'void PLUG_rider_environment_specular(inout vec3 s){'+#10+
    ' s=min(s*rhDensity*mix(.32,.27+.27*rsAnimeFace,rhCurl()),rhAlbedo*.46+vec3(.00275));}'+#10+
    RiderHairLightShader(True);
end;
function RiderHairLightShader(StrandBinding:Boolean):String;
var GlintWeight,RootWeight:String;
begin
  { Only the scalp and long locks have a guide binding. Facial hair uses
    its own strand atlas and a subdued glint across the entire patch. }
  if StrandBinding then GlintWeight:='mix(.011,mix(.122,.033,max(rhCurl(),step(abs(rhStyle-1.),.1))*(1.-rsAnimeFace)),step(0.,rhParam.x))'
  else GlintWeight:='.025';
  RootWeight:='1.';
  if StrandBinding then begin
    { Skin showing through at the edge still receives the skin's
      diffuse light. Do not light it as a dark anisotropic fibre. }
    RootWeight:='1.-rhRoot';
  end;
  Result:=
    // Compact R / TT / TRT lobes. Single-fibre scattering is approximated for
    // a card clump; no claim of full multiple scattering or strand visibility.
    'float rhGaussian(float x,float sigma) {return exp(-0.5*x*x/(sigma*sigma))/(2.5066283*sigma);}'+#10+
    'void PLUG_physical_light_contribution(inout vec3 light,const vec3 L,const vec3 N,const vec3 V) {'+#10+
    ' vec3 T=normalize(rhTangent),H=normalize(L+V+vec3(1e-7));float th=dot(T,H);'+#10+
    ' float wrap=max(dot(N,L)*0.65+0.35,0.0);'+#10+
    ' vec3 tint=mix(vec3(.39,.38,.37),sqrt(max(rhColor,vec3(.003))),.45);'+#10+
    ' vec3 cheap=rhAlbedo*(0.22*wrap)+rhDensity*tint*.029*pow(max(1.0-th*th,0.0),24.0);'+#10+
    ' if(rhDetail<0.01||rsAnimeFace>.5){light=mix(light,cheap,'+RootWeight+');return;}'+#10+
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
    // On the scalp a pixel spans many fibres. Keep the wide lobe there,
    // with sharp glints confined to the individual locks above it.
    ' float glint=pow(max(1.-th*th,0.),201.)*wrap;'+#10+
    ' full+=tint*glint*'+GlintWeight+'*rhDensity;'+#10+
    ' light=mix(light,mix(cheap,full,rhDetail),'+RootWeight+');'+#10+
    '}';
end;
end.

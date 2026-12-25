unit AvatarFabricMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,AvatarGlbIO;

{ One material path for the editor's simulated cloth and the game's GPU skin.
  Pattern coordinates are immutable, so cached animation cannot make it swim. }
function ApplyAvatarFabric(Shape:TShapeNode;const Preset:string;BindScale:Single=1;Doc:TGlbDoc=nil;SkirtLiner:Boolean=False):Boolean;

implementation
uses SysUtils,Math,CastleVectors,CastleUtils,X3DFields,CastleRenderOptions,
  ActorScreenMaterial,RiderShaderSharing,RiderAnimeWardrobe,RenderComplexity,AvatarWardrobeGeometry,GltfCore;
const
  FabricVS=
    '#ifndef GL_ES'+#10+
    'uniform mat3 castle_NormalMatrix;'+#10+
    '#endif'+#10+
    'attribute vec2 avatarFabricUV;attribute vec4 avatarFabricRest;varying vec3 afUV;varying vec4 afRest;'+#10+
    { Store the panel tilt after skinning. The hem can come to rest on
      the thighs. The same side seam relaxes when the actor stands. }
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){'+#10+
    ' vec3 up=castle_NormalMatrix[1];afUV.xy=avatarFabricUV;afRest=avatarFabricRest;'+#10+
    ' afUV.z=dot(n,up)*inversesqrt(max(1.e-12,dot(n,n)*dot(up,up)));'+#10+
    '}';
  FabricFS=AnimeFabricFS+#10+
    'varying vec3 afUV;varying vec4 afRest;uniform vec4 afProfile,afFinish;uniform vec3 afCut;uniform float rz_complexity;'+#10+
    'float afThread=0.0,afYarn=0.0,afFleck=0.0,afSewn=0.0,afStitch=0.0,afEdge=0.0,afShade=0.0,afTrim=0.0;'+#10+
    'float afLine(float d,float w){float aa=max(fwidth(d),.0003);return 1.0-smoothstep(w-aa,w+aa,abs(d));}'+#10+
    'float afHash(vec2 p){vec3 q=fract(vec3(p.xyx)*.1031);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}'+#10+
    'float afNoise(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);'+#10+
    'return mix(mix(afHash(i),afHash(i+vec2(1,0)),f.x),mix(afHash(i+vec2(0,1)),afHash(i+vec2(1,1)),f.x),f.y)*2.0-1.0;}'+#10+
    'float afWave(float q){float f=fwidth(q);if(f>1.34)return 0.0;return cos(6.2831853*q)*exp2(-8.0*f*f);}'+#10+
    'float afTuck(float d,float w){'+#10+
    ' float q=clamp(d/w,-5.0,5.0);'+#10+
    ' return 2.19*q*exp2(-1.82*q*q);'+#10+
    '}'+#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'+#10+
    ' if(raDressed() || rz_complexity<.5)return;'+#10+
    ' if(afCut.z>0.0){'+#10+
    '  float x=abs(afRest.x),y=afRest.y,z=afRest.z,d=abs(y-afCut.x);'+#10+
    '  if(afCut.z>2.5){'+#10+
    { Interpolating a single minimum distance over a large triangle
      imprints the armhole onto the lower binding at the side seam. }
    '   float tail=(1.-afCut.y)*(.006*smoothstep(.08,.16,x)-.007*(1.-smoothstep(-.105,-.045,z)));'+#10+
    '   d=mix(abs(y-afCut.x-tail),abs(afRest.w),smoothstep(.045,.109,y-afCut.x));'+#10+
    '  }else if(afCut.z<1.5){'+#10+
    '   float u=min(1.,x/.101),back=1.-smoothstep(-.087,-.001,z);'+#10+
    '   float neck=1.402+.058*back+(.125-.091*back)*u*u;'+#10+
    '   d=min(d,abs(neck-y));'+#10+
    '   if(afCut.y>.5)d=min(d,abs(.178-.050*smoothstep(1.28,1.40,y)-x));'+#10+
    '  }'+#10+
    '  afEdge=afLine(d-.002,.002);afSewn=afLine(d-.006,.0013);'+#10+
    { End the side seam under the arm. A plane cutting the sleeve makes
      an unintentional sharp V when the elbow comes down from the bind pose. }
    '  float side=.62*afLine(z+.035,.0014)*smoothstep(.12,.165,x);'+#10+
    '  if(afCut.z>2.5){'+#10+
    '    side*=1.-smoothstep(1.247,1.322,y);'+#10+
    '    float raglan=x-.183+.57*(y-1.295)+.12*abs(z+.03);'+#10+
    '    float sleeve=smoothstep(1.274,1.33,y)*(1.-afCut.y);'+#10+
    '    side=max(side,.56*afLine(raglan,.0015)*sleeve);'+#10+
    '  }'+#10+
    '  afSewn=max(afSewn,side);'+#10+
    '  if(afCut.z>1.5 && afCut.z<2.5){'+#10+
    '    float belt=mix(1.004,1.025,afCut.y)-y;'+#10+
    '    afSewn=max(afSewn,max(afLine(belt-.027,.0015),afLine(belt-.004,.0011)));'+#10+
    '    afTrim=.075*(1.0-smoothstep(.024,.030,belt))+.06*(1.0-smoothstep(.006,.011,d));'+#10+
    '    afSewn=max(afSewn,afLine(d-.013,.0011));'+#10+
    '  }else if(afCut.z>2.5){'+#10+
    '    float neck=1.0-smoothstep(.080,.132,x);'+#10+
    '    neck*=smoothstep(1.36,1.43,y);'+#10+
    '    float welt=mix(.013,.019,neck);'+#10+
    '    afSewn=max(afSewn,afLine(d-welt,.0015));'+#10+
    '    afTrim=(.05+.095*neck)*(1.0-smoothstep(welt-.002,welt+.001,d));'+#10+
    '  }'+#10+
    '  float along=(afRest.x+afRest.y+afRest.z)*190.0,aa=fwidth(along);'+#10+
    '  afStitch=afLine(d-.0085,.0006)*(.65+.35*cos(along*6.2831853)*exp2(-8.0*aa*aa));'+#10+
    ' }'+#10+
    ' vec2 q=afUV.xy/afProfile.x;float warp=afWave(q.x),weft=afWave(q.y);'+#10+
    ' if(afProfile.w<.5)afThread=(warp+weft)*.42+warp*weft*.16;'+#10+
    ' else if(afProfile.w<1.5)afThread=.72*afWave((q.x+q.y)*.5)+.18*warp+.10*weft;'+#10+
    ' else if(afProfile.w<2.5)afThread=.65*warp+.35*afWave(q.y+.18*warp);'+#10+
    ' else afThread=(warp+weft)*.4+warp*weft*.2;'+#10+
    ' afYarn=.6*afWave(q.x/4.7)+.4*afWave((q.y+q.x*.17)/5.9);'+#10+
    ' vec2 grain=afUV.xy/afFinish.x;float footprint=max(fwidth(grain.x),fwidth(grain.y));'+#10+
    ' if(footprint<2.17)afFleck=afNoise(grain)*exp2(-3.0*footprint*footprint);'+#10+
    // Reinforcement threads remain only in ripstop, at their physical scale.
    ' if(afProfile.w>2.5){float x=.5+.5*afWave(afUV.x/.006),y=.5+.5*afWave(afUV.y/.006);'+#10+
    ' afYarn=(x*x*x*x+y*y*y*y-.55)*.7;}'+#10+
    ' if(afCut.z>2.5){'+#10+
    '   float ax=abs(afRest.x),torso=1.-smoothstep(.155,.222,ax);'+#10+
    '   vec2 panel=vec2(afRest.x,(afRest.z+.020)*1.45);'+#10+
    '   float angle=atan(panel.x,panel.y+.00001)*.15915494;'+#10+
    '   float ribs=afWave(angle*mix(401.,327.,afCut.y)+.078*sin(afRest.y*48.+.65*afRest.x));'+#10+
    '   vec2 fleck=vec2(angle*197.,afRest.y*57.+.18*sin(angle*74.));'+#10+
    '   float slub=afNoise(fleck)*exp2(-3.*dot(fwidth(fleck),fwidth(fleck)));'+#10+
    '   float yarn=mix(.38,.60,afCut.y);'+#10+
    '   afThread=mix(afThread,ribs+.32*slub,torso*yarn);'+#10+
    '   afYarn=mix(afYarn,.66*slub+.07*ribs,torso);'+#10+
    ' }'+#10+
    ' if(rz_complexity<1.5)return;'+#10+
    { The rolled cloth already has a raised edge in the mesh. Keep
      the relief of the yarn here. Filter it with the stitch coverage. }
    ' vec3 dx=dFdx(p.xyz),dy=dFdy(p.xyz),N=normalize(n);'+#10+
    ' vec3 rx=dFdx(afRest.xyz),ry=dFdy(afRest.xyz);'+#10+
    ' float pixel2=max(dot(rx,rx),dot(ry,ry));'+#10+
    ' float close=1.-smoothstep(.000016,.000256,pixel2);'+#10+
    ' float foldHeight=0.,foldWeight=0.;'+#10+
    ' float h=afProfile.y*(afThread+.45*afYarn+.32*afFleck)+.00031*afEdge+.00017*afSewn+.000065*afStitch;'+#10+
    { On coarse panels a small diagonal fold may fit between two vertices.
      Keep its residual here. Size and orientation depend on panel shear
      measured in the deformed tangent plane, independent of camera and scale. }
    ' if(afCut.z>2.5){'+#10+
    '   vec3 t=normalize(vec3((afRest.z+.035)*1.45+.00001,0,-afRest.x));'+#10+
    '   vec3 warp=dx*ry.y-dy*rx.y,weft=dy*dot(t,rx)-dx*dot(t,ry);'+#10+
    '   float shear=clamp(dot(warp,weft)*inversesqrt(max(dot(warp,warp)*dot(weft,weft),1e-24)),-.8,.8);'+#10+
    '   float side=afRest.x<0.0?-1.0:1.0,ax=abs(afRest.x),y=afRest.y-afCut.x;'+#10+
    '   float flank=smoothstep(.025,.12,ax)*(1.0-smoothstep(.17,.24,ax));'+#10+
    '   float slack=smoothstep(.008,.050,y)*(1.0-smoothstep(.12,.26,y));'+#10+
    '   float phase=(y+.38*ax+.13*afRest.z+1.7*ax*ax)/.051;'+#10+
    '   foldWeight=smoothstep(.04,.77,abs(shear));'+#10+
    '   foldHeight=.0012*flank*slack*mix(1.,.47,afCut.y)*cos(6.2831853*phase);'+#10+
    '   float shoulder=smoothstep(.063,.128,ax)*(1.0-smoothstep(.183,.265,ax));'+#10+
    '   shoulder*=smoothstep(1.17,1.29,afRest.y)*(1.0-smoothstep(1.37,1.49,afRest.y));'+#10+
    '   float slope=(afRest.y-side*.57*afRest.x+.23*afRest.z)/.069;'+#10+
    { Long creases start at the side seam and turn horizontal as they
      cross the relaxed front panel. Keep them in rest metres. The shadow
      inside a fold is visible in diffuse light as well as direct sun. }
    '   foldHeight+=.00174*shoulder*cos(6.2831853*slope);'+#10+
    '   float pullSide=smoothstep(-.070,.070,afRest.x)*2.-1.;float lift=pullSide*.004+.005*sin(afRest.x*27.+afRest.z*21.);'+#10+
    '   float sideFold=afTuck(y-.071+lift+ax*(.19-2.1*ax),.017);'+#10+
    '   float lowFold=afTuck(y-.038+.007*sin(afRest.x*33.+1.2)+.18*afRest.z,.012);'+#10+
    '   float upper=afTuck(y-.174-lift*.58+ax*(.18+ax),.024);'+#10+
    '   float torso=1.0-smoothstep(.15,.202,ax);'+#10+
    '   float waist=torso*(1.0-smoothstep(1.18,1.265,afRest.y))*smoothstep(.010,.033,y);'+#10+
    '   float crease=waist*((.19+.045*pullSide+.08*flank)*sideFold+.32*lowFold+(.19+.32*flank)*upper);'+#10+
    '   float pull=afTuck(afRest.y-1.312-.48*(ax-.16)+.34*afRest.z,.016);'+#10+
    '   float under=afTuck(afRest.y-1.256+2.18*(ax-.065)*(ax-.065)-.14*afRest.z,.026);'+#10+
    '   float stress=shoulder*pull*.29+(.18+.075*afCut.y)*under*torso*smoothstep(.018,.075,afRest.z);'+#10+
    '   foldHeight+=.00124*shoulder*pull;'+#10+
    '   float pinch=afTuck(ax-.133+.28*(afRest.y-1.087)-.006*pullSide,.016);'+#10+
    '   float drag=afTuck(ax-.118+.14*(afRest.y-1.18)+.009*sin(18.*y),.017);'+#10+
    '   stress+=.29*pinch*waist*flank+.39*drag*flank*smoothstep(.06,.19,y)*(1.-smoothstep(.25,.36,y));'+#10+
    '   float anchor=afTuck(y-.111-.008*sin(41.*afRest.x)+.33*ax-.08*afRest.z,.010);'+#10+
    '   float gatherLow=afTuck(y-.103-.18*afRest.x+.012*cos(24.*ax)+.31*afRest.z,.021);'+#10+
    '   float rib=afTuck(afRest.y-1.228+.13*afRest.x-.017*cos(ax*38.)-.19*afRest.z,.013);'+#10+
    '   foldHeight+=.00226*waist*flank*(anchor+.74*gatherLow);'+#10+
    '   stress+=.39*flank*rib*smoothstep(.011,.072,afRest.z);'+#10+
    { The fold axis rotates from the torso to the upper sleeve in bind
      space. Ease accumulates before the elbow, cuff and underarm seam. }
    '   float sleeve=smoothstep(.196,.258,ax)*(1.-afCut.y);'+#10+
    '   float bend=afRest.y-1.388;'+#10+
    '   float elbow=afTuck(ax-.405+.38*bend+.17*afRest.z,.012);'+#10+
    '   float arm=afTuck(ax-.480-.28*bend-.30*afRest.z,.017);'+#10+
    '   float cuff=afTuck(ax-.611-.31*bend+.13*afRest.z,.013);'+#10+
    '   float pit=afTuck(ax-.246+.31*bend+.39*afRest.z,.015);'+#10+
    '   float innerArm=smoothstep(-.120,-.043,afRest.z);'+#10+
    '   sleeve*=.38+.62*innerArm;'+#10+
    '   float armFold=sleeve*(.51*elbow+.69*arm+.41*cuff+.43*pit);'+#10+
    { Sleeve cap twists around the local upper arm. A shortened seam on
      the underside leaves two short ridges opening towards the elbow. }
    '   float sy=afRest.y-1.4346+.137*(ax-.165);'+#10+
    '   float sz=afRest.z+.0846+.061*(ax-.165);'+#10+
    '   float shortArm=smoothstep(.193,.239,ax)*(1.-smoothstep(.306,.379,ax))*(1.-afCut.y);'+#10+
    '   float roll=ax-.285+.39*sz+.52*sy-3.1*sz*sz+.005*side;'+#10+
    '   float arc=afTuck(roll,.0085)*(.92-.34*smoothstep(-.032,.04,sz));'+#10+
    '   float inner=smoothstep(-.051,.021,sz-.41*sy);'+#10+
    '   arc+=.93*inner*afTuck(roll+.018+.47*sz-.23*sy,.006);'+#10+
    '   arc+=(.89-.62*inner)*afTuck(roll-.041-.60*sy+.31*sz,.007);'+#10+
    '   arc*=shortArm*(.74-.32*smoothstep(-.044,.049,sy));'+#10+
    '   armFold+=.69*arc;'+#10+
    '   afShade+=close*(.145*arc-.078*abs(arc));'+#10+
    '   stress+=.59*armFold;'+#10+
    '   foldHeight+=.00141*armFold;'+#10+
    { Ease fans from a raised armhole into the side panel. }
    '   float line=afRest.y-1.304-.53*(ax-.127)+.21*afRest.z;'+#10+
    '   float gather=afTuck(line+.034-.27*(ax-.120),.013);'+#10+
    '   gather+=.67*afTuck(line-.049+.47*(ax-.120),.010);'+#10+
    '   float seamBand=shoulder*(.46+.33*afCut.y);'+#10+
    '   float collar=afTuck(afRest.w-.027+.29*(ax-.059)-.006*side+.14*afRest.z,.012);'+#10+
    '   float chest=smoothstep(1.289,1.376,afRest.y)*(1.-smoothstep(.084,.151,ax));'+#10+
    '   stress+=seamBand*.54*gather+.17*chest*collar*smoothstep(.017,.069,ax);'+#10+
    '   foldHeight+=.0026*seamBand*gather;'+#10+
    { Keep the seam taut. The narrow tucks under the arm open out over
      the ribs and vanish before they cross the centre of the shirt. }
    '   float z=afRest.z+.034;'+#10+
    '   float lineY=afRest.y-1.259+.011*side-.078*z+1.6*z*z+.28*(.141-ax);'+#10+
    '   float ribs=(1.-smoothstep(.149,.198,ax))*smoothstep(.044,.144,ax);'+#10+
    '   float gathered=afTuck(lineY,.010)+.71*afTuck(lineY-.042+.24*z,.008);'+#10+
    '   gathered+=.63*afTuck(lineY+.061+.35*z-1.81*z*z,.014);'+#10+
    '   gathered*=ribs*(1.-.53*afCut.y)*(.50+.23*smoothstep(-.096,.034,z));'+#10+
    '   stress+=.52*gathered;'+#10+
    '   foldHeight+=.0018*(gathered+arc);'+#10+
    '   afShade+=close*(.177*gathered-.105*abs(gathered));'+#10+
    '   h+=.00326*crease+.00356*stress;'+#10+
    '   afShade+=close*(.137*crease+.132*stress-.054*abs(crease)-.053*abs(stress));'+#10+
    ' }else if(afCut.z>1.5){'+#10+
    '   float side=afRest.x<0.?-1.:1.,ax=abs(afRest.x),y=afRest.y-afCut.x;'+#10+
    '   float ease=smoothstep(.012,.036,y)*(1.-smoothstep(.931,.999,afRest.y));'+#10+
    '   float leg=smoothstep(.018,.073,ax)*(1.-smoothstep(.155,.21,ax));'+#10+
    '   float upper=afTuck(ax-.115+.38*(afRest.y-.94)+side*.012,.014);'+#10+
    '   float turn=afTuck(ax-.056-.58*(afRest.y-.829)-.09*afRest.z,.024);'+#10+
    '   float pocket=afTuck(afRest.y-.947+.54*(ax-.134)+side*.012,.016);'+#10+
    '   float press=smoothstep(.76,.88,afRest.y);'+#10+
    '   float crease=ease*leg*(upper*(.27+.54*press)+.39*pocket);'+#10+
    '   crease+=ease*turn*(.52-.26*afCut.y)*smoothstep(.01,.06,ax);'+#10+
    '   float front=smoothstep(.02,.085,afRest.z)*(1.-afCut.y);'+#10+
    '   float seam=smoothstep(.82,.88,afRest.y)*front;'+#10+
    '   afSewn=max(afSewn,afLine(afRest.x,.0018)*seam);'+#10+
    '   afTrim+=.12*afLine(afRest.x,.003)*seam;'+#10+
    '   float rise=afRest.y-.843-ax*(.14+2.31*ax)+.037*afRest.z;'+#10+
    '   float dart=afTuck(rise-.004*side,.0105);'+#10+
    '   float stress=afTuck(rise-.025-.012*side+.018*sin(19.*ax-.3*side),.016);'+#10+
    '   float fan=afTuck(afRest.y-.811+.007*side-.09*ax-1.12*ax*ax,.013);'+#10+
    '   float bunch=afTuck(afRest.y-.935-.026*side+.37*(ax-.106)+.053*afRest.z,.019);'+#10+
    '   float span=1.-smoothstep(.078,.173,ax);'+#10+
    '   crease+=ease*leg*front*(span*(.20*dart+.28*stress+.17*fan)+.26*bunch);'+#10+
    '   float tuck=mix(.76,.38,afCut.y);'+#10+
    '   h+=.0041*tuck*crease;'+#10+
    '   afShade+=close*tuck*(.144*crease-.078*abs(crease));'+#10+
    '   if(afCut.y>.5){'+#10+
    '     float row=clamp((1.025-afRest.y)/.30,0.,1.),a=afRest.w*6.2831853;'+#10+
    '     float freedom=smoothstep(.11,.87,row);'+#10+
    '     float phase=6.*a+.9*row+.4*sin(3.*a);'+#10+
    '     float flute=9.*a-.45*row,grain=4.*a-.7*row;'+#10+
    '     float pleat=sin(phase)+.61*sin(flute)+.36*sin(grain);'+#10+
    '     float valley=max(0.,-pleat);'+#10+
    '     float roll=afTuck(row-.114,.037)*(1.-.53*abs(sin(a)));'+#10+
    '     float pinch=afTuck(sin(3.*a+.49*row+.55),.31)*smoothstep(.075,.29,row);'+#10+
    '     float low=freedom*(.63*pleat-.23*valley*valley);'+#10+
    '     h+=.0038*low+.00155*roll+.00175*pinch;'+#10+
    '     afShade+=close*(.127*low+.092*roll+.068*pinch-.033*abs(pinch));'+#10+
    { U wraps once around the waistband. The load from the side seam
      fans over each bent thigh, leaving the free hem unconstrained. }
    '     float arc=(min(afRest.w,1.-afRest.w)-.25)*1.12;'+#10+
    '     float panel=smoothstep(-.195,-.078,arc)*(1.-smoothstep(-.015,.039,arc));'+#10+
    '     panel*=smoothstep(.087,.25,row)*(1.-smoothstep(.809,1.,row));'+#10+
    '     float tilt=smoothstep(.037,.559,afUV.z);'+#10+
    '     float fanY=(row-.310)*.30-.007*side-1.16*arc*arc;'+#10+
    '     float fold=afTuck(fanY+.26*arc,.010);'+#10+
    '     fold+=.84*smoothstep(-.161,-.041,arc)*afTuck(fanY+.54*arc-.023-.004*side,.009);'+#10+
    '     fold+=.67*smoothstep(-.192,-.068,arc)*afTuck(fanY+.023-.002*side-.17*arc,.007);'+#10+
    '     fold*=panel*(.18+1.05*tilt);'+#10+
    '     float edge=afTuck(arc-.003,.003);'+#10+
    '     h+=.0035*fold+.00095*edge;'+#10+
    '     afShade+=close*(.242*fold-.129*abs(fold)+.057*edge);'+#10+
    '     afSewn=max(afSewn,afLine(arc,.0016));'+#10+
    '   }'+#10+
    ' }'+#10+
    ' vec3 r1=cross(dy,N),r2=cross(N,dx);float det=dot(dx,r1);'+#10+
    { Shear is piecewise constant per triangle. Apply it only to the
      slope, after differentiating the continuous rest-space folds. }
    ' vec2 slope=vec2(dFdx(h),dFdy(h))+foldWeight*vec2(dFdx(foldHeight),dFdy(foldHeight));'+#10+
    ' if(det*det>1e-12*dot(dx,dx)*dot(dy,dy)){'+#10+
    ' vec3 grad=(r1*slope.x+r2*slope.y)/det;'+#10+
    ' grad*=close*inversesqrt(1.+dot(grad,grad)/.3249);'+#10+
    ' n=normalize(N-grad);}'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
    ' if(raDressed()){raClothColor=rafWeave(afRest,afCut.x);c.rgb=raClothColor;return;}'+#10+
    ' if(afCut.z<-.5)c.rgb*=.53;'+#10+
    ' if(afCut.z>1.5 && afCut.z<2.5 && afCut.y>.5 && !gl_FrontFacing)c.rgb*=.76;'+#10+
    ' c.rgb*=1.0+clamp(afShade,-.37,.19)-afTrim+afFinish.y*afThread+afFinish.z*afYarn+afFinish.w*afFleck-.055*afEdge-.035*afSewn+.10*afStitch;'+#10+
    '}'+#10+
    'void PLUG_material_metallic_roughness(inout float m,inout float r){'+#10+
    ' m=0.0;r=clamp(afProfile.z+.035*afThread+.025*afYarn+.03*afFleck,.38,.98);'+#10+
    '}'+#10+
    // Keep the dyed diffuse hemisphere on cloth. The coated rain fabric
    // retains a small broad response; hardware has its own appearance.
    'void PLUG_rider_environment_surface(inout vec3 diff,inout vec3 spec,const vec3 dye,const vec3 N,const vec3 V,const vec3 irradiance){'+#10+
    ' float grazing=1.0-clamp(dot(N,V),0.0,1.0);'+#10+
    ' float coating=1.0-smoothstep(.49,.68,afProfile.z);'+#10+
    ' spec=diff*((.025+.075*coating)*grazing*grazing);'+#10+
    '}';

function FabricProfile(const Preset:string;out Profile,Finish:TVector4):Boolean;
begin
  Result:=True;
  { metres: thread spacing / relief. Finish: fleck scale / three contrasts.
    Slightly legible yarn bundles sit above the subpixel thread detail. }
  Finish:=Vector4(0.005,0.09,0.045,0.055);
  if Preset='jacket'then Profile:=Vector4(0.0016,0.00009,0.68,1)
  else if Preset='loose_jacket'then begin
    Profile:=Vector4(0.0020,0.00012,0.83,0);Finish:=Vector4(0.006,0.12,0.055,0.07);
  end else if Preset='coat'then begin
    Profile:=Vector4(0.0022,0.00016,0.92,1);Finish:=Vector4(0.0035,0.09,0.04,0.20);
  end else if Preset='raincoat'then begin
    Profile:=Vector4(0.0010,0.00004,0.49,3);Finish:=Vector4(0.008,0.055,0.055,0.022);
  end else if Preset='tshirt'then begin
    Profile:=Vector4(0.0014,0.000055,0.84,2);Finish:=Vector4(0.00195,0.18,0.089,0.107);
  end else if Preset='sweatshirt'then begin
    Profile:=Vector4(0.0020,0.00010,0.91,2);Finish:=Vector4(0.0025,0.14,0.071,0.12);
  end else if Preset='jeans'then begin
    Profile:=Vector4(0.0012,0.000065,0.88,1);Finish:=Vector4(0.0035,0.19,0.035,0.065);
  end else if Preset='trousers'then Profile:=Vector4(0.0016,0.000075,0.85,1)
  else if(Preset='tank_top')or(Preset='crop_top')then begin
    Profile:=Vector4(0.0014,0.000055,0.86,2);Finish:=Vector4(0.00195,0.18,0.089,0.107);
  end else if(Preset='short_skirt')or(Preset='shorts')then begin
    Profile:=Vector4(0.0015,0.000075,0.86,1);Finish:=Vector4(0.0024,0.125,0.026,0.155);
  end
  else if Preset='beanie'then begin
    Profile:=Vector4(0.0032,0.00019,0.93,2);Finish:=Vector4(0.005,0.14,0.05,0.10);
  end else if(Preset='cap')or(Preset='bucket')then Profile:=Vector4(0.0018,0.000085,0.82,0)
  else Result:=False;
end;

function ApplyAvatarFabric(Shape:TShapeNode;const Preset:string;BindScale:Single;Doc:TGlbDoc;SkirtLiner:Boolean):Boolean;
var App:TAppearanceNode;Mat:TPhysicalMaterialNode;Geo:TAbstractComposedGeometryNode;
  Coord:TCoordinateNode;UV:TTextureCoordinateNode;UVNode:TX3DNode;
  Attr:TFloatVertexAttributeNode;Effect:TEffectNode;V,F:TEffectPartNode;
  Profile,Finish:TVector4;Cut:TVector3;I,J,A,B:Integer;P:TVector3;T:TVector2;
  EdgeScales:TSingleList;WorldLength,UVLength,Scale,EdgeDistance:Single;
  Frame:TGarmentFrame;AnatomicalCut,SkirtPanel:Boolean;
begin
  Result:=False;
  if not FabricProfile(Preset,Profile,Finish)or
    not(Shape.Appearance is TAppearanceNode)or
    not(Shape.Appearance.Material is TPhysicalMaterialNode)or
    not(Shape.Geometry is TAbstractComposedGeometryNode)then Exit;
  App:=TAppearanceNode(Shape.Appearance);Mat:=TPhysicalMaterialNode(App.Material);
  Geo:=TAbstractComposedGeometryNode(Shape.Geometry);
  if not(Geo.Coord is TCoordinateNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);if Coord.FdPoint.Count=0 then Exit;
  AnatomicalCut:=(Doc<>nil)and((Preset='tshirt')or(Preset='sweatshirt')or
    (Preset='tank_top')or(Preset='crop_top'))and
    (ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody')<>nil);
  if AnatomicalCut then InitGarmentFrame(Doc,Frame);
  Result:=True;
  Attr:=nil;
  for I:=0 to Geo.FdAttrib.Count-1 do
    if(Geo.FdAttrib[I] is TFloatVertexAttributeNode)and
      (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField='avatarFabricUV')then
      Attr:=TFloatVertexAttributeNode(Geo.FdAttrib[I]);
  if Attr=nil then begin
    UVNode:=Geo.TexCoord;
    if(UVNode is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(UVNode).FdTexCoord.Count>0)then
      UVNode:=TMultiTextureCoordinateNode(UVNode).FdTexCoord[0];
    UV:=nil;if UVNode is TTextureCoordinateNode then UV:=TTextureCoordinateNode(UVNode);
    if(UV<>nil)and(UV.FdPoint.Count<>Coord.FdPoint.Count)then UV:=nil;
    Scale:=1;
    { The skirt has a duplicated seam. Keep its continuous sewn U in
      the same attribute used for the distance to the edge of a top. }
    SkirtPanel:=(Preset='short_skirt')and not SkirtLiner and(UV<>nil);
    if(UV<>nil)and(Geo is TIndexedTriangleSetNode)then begin
      { Atlas cuts on tiny folded hems can span several UV islands. Their
        squared jumps dominated the old mean, enlarging yarn into stripes.
        Use the median scale of actual panel edges instead. }
      EdgeScales:=TSingleList.Create;
      try
        for I:=0 to TIndexedTriangleSetNode(Geo).FdIndex.Count div 3-1 do
          for J:=0 to 2 do begin
            A:=TIndexedTriangleSetNode(Geo).FdIndex.Items[I*3+J];
            B:=TIndexedTriangleSetNode(Geo).FdIndex.Items[I*3+(J+1)mod 3];
            P:=Coord.FdPoint.Items[A]-Coord.FdPoint.Items[B];T:=UV.FdPoint.Items[A]-UV.FdPoint.Items[B];
            WorldLength:=P.Length;UVLength:=T.Length;
            if(WorldLength>0.005)and(UVLength>1e-6)then EdgeScales.Add(WorldLength/UVLength);
          end;
        if EdgeScales.Count>0 then begin EdgeScales.Sort;Scale:=EdgeScales[EdgeScales.Count div 2] end;
      finally EdgeScales.Free end;
    end;
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='avatarFabricUV';Attr.NumComponents:=2;
    for I:=0 to Coord.FdPoint.Count-1 do begin
      if UV<>nil then T:=UV.FdPoint.Items[I]*Scale
      else begin P:=Coord.FdPoint.Items[I];T:=Vector2(P.X,P.Y) end;
      Attr.FdValue.Items.Add(T.X);Attr.FdValue.Items.Add(T.Y);
    end;
    Geo.FdAttrib.Add(Attr);
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='avatarFabricRest';Attr.NumComponents:=4;
    for I:=0 to Coord.FdPoint.Count-1 do begin
      P:=Coord.FdPoint.Items[I]/Max(0.01,BindScale);
      Attr.FdValue.Items.Add(P.X);Attr.FdValue.Items.Add(P.Y);Attr.FdValue.Items.Add(P.Z);
      EdgeDistance:=0;
      if AnatomicalCut then begin
        P:=Coord.FdPoint.Items[I];EdgeDistance:=GarmentCutMask(Preset,AvatarGlbIO.V3(P.X,P.Y,P.Z),Frame);
      end;
      if SkirtPanel then EdgeDistance:=UV.FdPoint.Items[I].X;
      Attr.FdValue.Items.Add(EdgeDistance);
    end;
    Geo.FdAttrib.Add(Attr);
  end;
  { Shared appearances get one shader; every primitive keeps its own UVs. }
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='AvatarFabricMaterial'then Exit;
  Mat.Metallic:=0;Mat.Roughness:=Profile.Z;
  Effect:=TEffectNode.Create('AvatarFabricMaterial');Effect.Language:=slGLSL;
  Effect.UniformMissing:=umIgnore;AttachRenderComplexity(Effect,rdRider);
  BindAnimeOutfit(Effect,Preset);
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'afProfile',Profile));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'afFinish',Finish));
  Cut:=Vector3(0,0,0);
  if Preset='tshirt'then Cut:=Vector3(ShirtHem,0,1)
  else if Preset='sweatshirt'then Cut:=Vector3(SweatshirtHem,0,1)
  else if Preset='crop_top'then Cut:=Vector3(CropHem,1,1)
  else if Preset='tank_top'then Cut:=Vector3(TankHem,1,1)
  else if (Preset='short_skirt')and not SkirtLiner then Cut:=Vector3(0.725,1,2)
  else if Preset='shorts'then Cut:=Vector3(ShortsHem,0,2);
  if AnatomicalCut then Cut.Z:=3;
  if SkirtLiner then Cut.Z:=-1;
  Effect.AddCustomField(TSFVec3f.Create(Effect,True,'afCut',Cut));
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=FabricVS;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=FabricFS+CostumeSurfaceFS;
  Effect.SetParts([V,F]);ShareRiderEffect(Effect);App.FdEffects.Add(Effect);
end;
end.

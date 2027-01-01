#version 330 core
uniform sampler2DArray uAtlas;
uniform vec3 uSun;
uniform int uMode,uBake;
uniform int uCheapRejects;
uniform float uDistanceOverride;
uniform vec4 uLodDistances;
in vec3 vColor;
in vec2 vBlade;
in vec2 vStrip;
flat in int vForm;
in vec3 vBladeGain;
flat in float vPopulation;
in vec2 vSurfaceXZ;
uniform float uGrassFall;
in float vCanopy;
in float vSlopeUp;
flat in vec2 vBladeRange;
flat in vec2 vWeedRange;
in vec2 vUV;
flat in int vKind;
flat in int vSlice;
flat in vec4 vAB;
flat in vec2 vC;
flat in float vTopBlend;
flat in vec2 vWeedCard;
in vec2 vRoot;
in vec3 vShadowRelative;
/*__GRASS_SHADOW_LIBRARY__*/
/*__GRASS_SURFACE_LIBRARY__*/
// Soil and seasonal litter stay on the existing horizontal surface, with
// the same subpixel footprint as the blades and no additional depth pass.
vec3 gcForestBed(vec3 turf,vec2 p,float shelter,float fall,float footprint,float d){
  if(shelter<.01 && fall<.01)return turf;
  float small=1.-smoothstep(.012,.058,footprint);
  // Filter scattered leaves separately from the irregular root bed.
  // The interpolation must reach the same mean as the samples it replaces.
  float pile=footprint<1. ? mix(gcGrassNoise(vec2(p.x+p.y,p.y-p.x),255u),.5,
    smoothstep(.16,1.,footprint)) : .5;
  float grain=small>0.?(gcGrassNoise(p*8.,2047u)-.5)*small:0.;
  float wear=smoothstep(.36,1.,shelter+.62*(pile-.5)+.25*grain);
  float coverage=clamp(.057+.17*wear+fall*(.11+.63*shelter),0.,1.);
  vec3 soil=vec3(.31,.237,.147)*(.77+.3*pile+.26*grain);
  vec3 bed=mix(turf,soil,.75*wear);
  vec3 mean=mix(vec3(.397,.293,.156),vec3(.71,.436,.132),fall);
  bed=mix(bed,mean,coverage*(.13+.14*pile));
  float detail=small*(1.-smoothstep(14.,42.,d));
  if(detail<.01)return bed;
  // Integer rotation keeps the 256 m world wrap continuous. Jitter angle,
  // position and species independently of the live patch or its clip triangle.
  vec2 q=mat2(4.,3.,-3.,4.)*p;
  uvec2 id=uvec2(ivec2(floor(q)));
  float hit=gcGrassHash(id,255u);
  if(hit>coverage*(.38+1.12*pile))return bed;
  float choice=gcGrassHash(id+uvec2(41,177),255u);
  float shape=gcGrassHash(id+uvec2(522,39),255u);
  vec2 pt=fract(q)-.5-.265*(vec2(choice,shape)-.5);
  float angle=6.2831853*fract(51.14*choice+shape);
  vec2 axis=vec2(cos(angle),sin(angle));
  vec2 leaf=vec2(dot(pt,axis),dot(pt,vec2(-axis.y,axis.x)));
  leaf/=vec2(.17+.16*shape,.063+.127*choice);
  float halfWidth=1.-leaf.x*leaf.x;
  if(choice>.64)halfWidth*=.72+.28*cos(leaf.x*10.);
  float aa=clamp(footprint*21.,.055,1.);
  float edgeDist=abs(leaf.y-.13*leaf.x*leaf.x)-halfWidth;
  float mask=1.-smoothstep(-aa,aa,edgeDist);
  float vein=(1.-smoothstep(.025,.11+aa,abs(leaf.y)))*(1.-aa);
  vec3 pigment=mix(vec3(.49,.22,.076),vec3(.93,.68,.185),shape);
  pigment=mix(vec3(.40,.29,.145),pigment,.33+.67*fall);
  pigment*=.84+.12*sign(leaf.y)+.07*vein+.18*grain;
  return mix(bed,pigment,.92*mask*detail);
}
out vec4 fragColor;
float edge(vec2 a,vec2 b,vec2 p){vec2 d=b-a;return d.x*(p.y-a.y)-d.y*(p.x-a.x);}
// Independent tests, shared by the baseline and reordered paths. Derivatives
// are captured in main before either call; no implicit texture derivative is
// allowed here, including when this rejects only part of a fragment quad.
float grassFade=1.0;
void rejectGrassCoverage(float lod,float visibility){
  if(uBake==0 && uMode!=2){
    // Use the blend already enabled for the grass draw. Selecting a single
    // opaque blade/card by screen pixel changes the pattern at every pan.
    if(uMode==0)grassFade=(1.-lod)*visibility*vPopulation;
    else if(vSlice==3)grassFade=visibility;
    else grassFade=lod*visibility*(1.-vTopBlend);
    if(grassFade<=.025)discard;
  }
  if(uMode!=0 || vForm>=4){
    vec3 e=vec3(edge(vAB.xy,vAB.zw,vRoot),edge(vAB.zw,vC,vRoot),edge(vC,vAB.xy,vRoot));
    if(!(all(greaterThanEqual(e,vec3(0)))||all(lessThanEqual(e,vec3(0)))))discard;
  }
  if(uMode!=0){
    if(vSlice!=3 && vUV.y>vWeedCard.x && vWeedCard.y<0.5)discard;
  }
}
// A globe of violet florets above overlapping green bracts. Evaluate
// the upper hemisphere in world space even for a vertical view. Only
// a rare thistle uses this path, and sub-pixel florets fade into the
// mean colour before the transition to the existing distant atlas.
vec3 thistle(vec3 front,vec2 p,vec2 seed,float d){
  float r2=dot(p,p);if(r2>1.)discard;
  float depth=sqrt(max(0.,1.-r2));
  vec3 right=normalize(vec3(front.z,0.,-front.x)+vec3(1e-7,0.,0.));
  vec3 n=right*p.x+cross(front,right)*p.y+front*depth;
  float t=n.y;
  float detail=1.-smoothstep(1.40,5.25,d);
  float relief=1.;
  float tuft=0.;
  float purple=smoothstep(-.43,-.09,t);
  if(detail>.001){
    // Map equal areas around the crown. A latitude/longitude grid
    // converges into stripes when viewed from above.
    vec2 globe=n.xz*inversesqrt(max(.12,1.+t));
    vec2 uv=globe*(6.73+1.23*seed.x);
    uv+=.103*sin(uv.yx*2.7+seed*3.)+.085*sin(uv*3.06+seed.yx*2.);
    vec2 k=floor(uv);
    float light=0.;
    float petal=0.;
    for(int i=-1;i<=1;i++)for(int j=-1;j<=1;j++){
      vec2 cell=k+vec2(float(i),float(j));
      vec3 h=fract((cell.xyx+seed.xyy*17.)*vec3(.1031,.1030,.0973));
      h+=dot(h,h.yzx+33.33);
      vec3 rnd=fract((h.xxy+h.yzz)*h.zyx);
      vec2 center=cell+.19+.62*rnd.xy;
      vec2 dir=normalize(center+vec2(.01,-.013));
      vec2 r=uv-center;
      float q=dot(r,dir)*(1.47-.43*t);
      float x=dot(r,vec2(-dir.y,dir.x))+.36*(rnd.z-.5)*q;
      float taper=max(1.37,3.54-2.39*q);
      float shape=1.-smoothstep(.059,1.,x*x*taper+q*q*(1.18-.48*rnd.z));
      float side=.17*sin(x*11.+q*1.6)+.14*x;
      float height=shape*(.61+.28*shape-.45*q+side+.42*(rnd.x-.45));
      // Sunlit outer edge of the floret, turning to a thin pale tip.
      float tip=1.-smoothstep(.0,.13,abs(x+.142+.094*q));
      float rib=tip*shape*(.26+.85*rnd.y)*max(.0,.7-q);
      tuft=max(tuft,rib);
      light=max(light,height);
      petal=max(petal,shape);
    }
    float edge=.565-.422*petal+.078*sin(58.*n.z+29.*n.y+seed.x);
    if(depth<edge*detail)discard;
    relief=mix(1.,.585+light*.603+.042*petal,detail);
    float a=atan(n.z,n.x+1e-6);
    float sepals=-.323+.18*(1.-petal)+.07*sin(a*7.)+.109*sin(a*15.+t*9.);
    purple=mix(purple,smoothstep(sepals-.09,sepals+.101,t),detail);
  }
  vec3 L=normalize(-uSun+vec3(1e-6));
  float shine=uBake==1?.59:max(0.,dot(n,L));
  float rim=(1.-depth)*(1.-depth);
  float q=.672+.29*shine+.123*(t+.18)+.27*rim;
  vec3 violet=mix(vec3(.411,.179,.313),vec3(.586,.333,.539),.29+.48*seed.x);
  vec3 sepals=mix(vec3(.16,.232,.057),vec3(.437,.487,.184),.56+.42*t);
  vec3 sheen=vec3(.577,.537,.501)*tuft*detail*(.135+.84*shine);
  return mix(sepals,violet+sheen,purple)*relief*q;
}
void main(){
  // Take derivatives before any stochastic discard; implicit derivatives
  // after divergent coverage tests can choose inconsistent texture mips.
  vec2 uvDx=dFdx(vUV),uvDy=dFdy(vUV);
  // A crossed stem can be thinner than a pixel even in the live range.
  // Keep the nearest sample along its projected minor axis. Distances are
  // in local blade coordinates, independent of resolution and camera roll.
  // Do not widen silhouettes in precomputed cards.
  float stemHalf=0.,bladeCover=1.;
  // The host triangles do not describe the curved outline. Filter its
  // veins and edge in leaf coordinates before the first discard.
  vec2 leafPixel=vec2(0.);
  if(vForm==4)leafPixel=max(fwidth(vBlade),vec2(.0001));
  if(uMode==0 && uBake==0){
    vec2 span=max(abs(dFdx(vBlade)),abs(dFdy(vBlade)));
    float stripPixel=max(fwidth(vStrip.x),.00001);
    stemHalf=min(.42,.54*span.y);
    // Integrate a subpixel strip against the opaque terrain. Keep the
    // resolved centre of a leaf opaque and keep its existing depth.
    float inv=1./max(.0001,span.y);
    bladeCover=clamp(min(2.*inv,.5+(1.-abs(vBlade.y))*inv),.04,1.);
    if(vStrip.y>=0.){
      // Intersection of the actual strip with a one-pixel box. A blade
      // narrower than the footprint can never fully cover this sample.
      float left=max(-vStrip.y,vStrip.x-.5*stripPixel);
      float right=min(vStrip.y,vStrip.x+.5*stripPixel);
      bladeCover=clamp((right-left)/stripPixel,0.,1.);
    }
    if(vForm==20 || (vForm>=7 && vForm<=11) || vForm==16)
      bladeCover=min(bladeCover,clamp(.092*inv,.11,1.));
    if(vForm==6 || vForm==14 || vForm==15 || vForm==22)
      bladeCover*=clamp(1.35/max(.001,max(span.x,span.y)),.08,1.);
  }
  float footprint=max(length(dFdx(vSurfaceXZ)),length(dFdy(vSurfaceXZ)));
  float d=uDistanceOverride>=0.0?uDistanceOverride:length(vShadowRelative);
  float lod=smoothstep(vBladeRange.x,vBladeRange.y,d);
  // The low part of a card replaces the short carpet at its own distance.
  // Its sparse upper stems replace the tall weed geometry farther away.
  if(uMode!=0 && vSlice!=3 && vUV.y>vWeedCard.x)
    lod=smoothstep(vWeedRange.x,vWeedRange.y,d);
  float visibility=1.0-smoothstep(uLodDistances.z,uLodDistances.w,d);
  float vergeCover=1.;
  if(uCheapRejects!=0)rejectGrassCoverage(lod,visibility);
  // Reject transparent fragments before computing the roadside and
  // bedrock noise. Both atlas gradients were taken before any discard.
  vec4 c=vec4(vColor,1);
  if(uMode!=0){
    c=textureGrad(uAtlas,vec3(vUV,float(vKind*4+vSlice)),uvDx,uvDy);
    if(uMode==1 && vSlice!=3){
      float cover=c.a*smoothstep(0.025,min(0.75,max(0.075,vWeedCard.x*0.75)),vUV.y);
      if(cover<.069)discard;
      bladeCover=smoothstep(.04,.94,cover);
    }
  }
  if(uBake==0) {
    float rock=0.;
#ifdef GC_VERGE_DISTANCE
    if(vSlopeUp < -1.){
      // Threshold whole blades by root in metres, independently of the
      // camera. Distant cards use the same footprint on the ground.
      float growth=gcVergeGrowth(vSurfaceXZ,-2.-vSlopeUp);
      if(uMode!=0 && vSlice==3){
        // The horizontal carpet already blends and never writes depth.
        // Match the terrain's eroded shoulder instead of dropping a whole
        // patch as soon as the first part of its soil becomes visible.
        vergeCover=growth*growth;
        if(vergeCover<=.002)discard;
      }else if(uMode==1){
        vergeCover=growth*growth;
      }else if(growth<.999 && (growth<=.001 ||
               growth<=gcGrassHash(uvec2(ivec2(floor(vSurfaceXZ*64.))),16383u)))discard;
    }else
#endif
    rock=gcSlopeRockMask(vSurfaceXZ,vSlopeUp);
    // The terrain already contains the overhead grass/rock blend. A second
    // opaque carpet here would paint green over the exposed bedrock.
    if(uMode!=0 && vSlice==3 && rock>0.001)discard;
    vergeCover*=1.-rock;
  }
  if(uCheapRejects==0)rejectGrassCoverage(lod,visibility);
  if(uBake==0 && uMode!=2){
    bladeCover*=grassFade*vergeCover;
    if(bladeCover<.037)discard;
  }
  vec3 referenceLight=(vec3(0.55,0.64,0.50)+vec3(1,0.96,0.9)*(2.55*0.68))*0.55;
  if(uMode!=0){
    c.rgb/=max(c.a,0.00001);
    if(uMode==2)c.rgb=mix(vColor*0.70,c.rgb,c.a);
    if(uBake==0 && vSlice==3 && d<10.){
      // A rotating 0.8 m repeat, wrapped exactly at the 4 m carpet period.
      // Keep the gradients from before the cutout and the fractional wrap.
      mat2 repeatUV=mat2(4.,3.,-3.,4.);
      vec2 uv=repeatUV*vUV;
      uv+=.043*sin(6.2831853*(2.*vUV.yx+vUV));
      float layer=float(textureSize(uAtlas,0).z-1);
      vec3 bed=textureGrad(uAtlas,vec3(fract(uv),layer),repeatUV*uvDx,repeatUV*uvDy).rgb;
      float closeMix=(1.-smoothstep(2.2,10.,d))*(1.-smoothstep(.006,.036,footprint));
      c.rgb*=mix(vec3(1.),.205+vec3(1.31,1.225,1.17)*bed,closeMix);
    }
  }else{
    // The lines remain in blade and crown coordinates during gusts. No
    // view noise, extra geometry pass or per-flower texture is needed.
    float bladeT=vBlade.x;
    float bladeS=abs(vBlade.y);
    float relief=1.;
    if(vForm==20){
      float ribs=.14*(1.-bladeS)-.035;
      c.rgb=vColor*(.61+.39*smoothstep(.04,.93,bladeT)+ribs)*vBladeGain;
    }else if(vForm==21){
      float tip=sin(3.14159265*bladeT);
      float side=vBlade.y<0.?.48:0.;
      float phase=fract(bladeT*7.0+side+vUV.y-.66*bladeS);
      float width=sqrt(max(0.,tip))*(.46+.47*fract(floor(7.*bladeT+side+vUV.y)*.617+vUV.x));
      float seed=length(vec2((phase-.5)*2.12,(bladeS-.43*width)*2.35));
      if(bladeS>.069 && (bladeS>width || seed>1.))discard;
      c.rgb=vColor*mix(.74,1.21,smoothstep(.0,.85,phase))*(.73+.27*tip)*vBladeGain;
    }else if(vForm==22){
      float r=length(vBlade);
      float count=vUV.x<.28?12.:(vUV.x<.45?6.:8.);
      float phi=atan(vBlade.y,vBlade.x+1.e-6)*.15915494;
      float petals=phi*count+.46*vUV.y;
      float id=floor(petals);
      float local=fract(petals)-.5;
      float rim=.932+.064*sin(id*11.737+vUV.x*14.);
      float axis=local*6.2831853/count;
      vec2 pet=vec2(r*cos(axis),r*sin(axis));
      vec2 leaf=(pet-vec2(.54,0.))/vec2(rim-.54,1.76/count);
      leaf.y*=1.+.39*(.53-pet.x);
      float edgeDist=dot(leaf,leaf);
      if((r>.252 && edgeDist>1.) || (vUV.y>.5 && r<.231))discard;
      float disk=1.-smoothstep(.183,.235,r);
      float dotSeed=fract(sin(dot(floor(vBlade*39.),vec2(12.13,27.7)))*4273.5);
      float pollen=.92+.19*(dotSeed-.5)-.23*smoothstep(.14,.25,r);
      float crease=.93+.079*cos(5.41*local)+.031*cos(31.*local)*smoothstep(.32,.54,r);
      float fibre=mix(.64,1.06,smoothstep(.14,.79,r))+.088*sin(id*14.194);
      vec3 petal=mix(vColor,vec3(1.,.876,.82),.12*r)*(fibre*crease);
      c.rgb=mix(petal,vec3(.99,.664,.128)*pollen,disk)*vBladeGain;
    }else{
    if(vForm==23){
      float centre=vUV.x;
      if(bladeS>centre){
        float flip=vBlade.y<0.?1.:0.;
        float id=fract(vUV.y*5.71+.312*flip);
        float h=bladeT*(2.25+.94*id);
        float fan=centre*.70+(.90-.21*id-centre*.70)*smoothstep(0.,1.,h);
        fan+=.084*sin(h*5.2+id*3.1)*h;
        float w=.146*(1.-smoothstep(.02,1.,h));
        float first=abs(bladeS-fan);
        float h2=bladeT*(1.69+.66*fract(id*4.52));
        float fan2=.68*centre+(.597-.68*centre)*h2*h2;
        float w2=.127*(1.-smoothstep(.24,1.,h2));
        float second=abs(bladeS-fan2);
        if((h>=1. || first>w) && (h2>=1. || second>w2))discard;
        // A short leaf and a taller neighbour have different tips. Use
        // the winning blade for both height and fold, even at crossings.
        float a=first/max(.00001,w),b=second/max(.00001,w2);
        bool tall=b<a || h>=1.;
        bladeS=clamp(tall?b:a,0.,1.);
        bladeT=tall?h2:h;
        relief=.84+.24*id;
      }else bladeS/=max(.01,centre);
    }
    if(vForm==2 && d<4.){
      // A low rounded rosette, with its petiole sharing the same root.
      float closeMix=1.-smoothstep(2.,4.,d);
      float r=(bladeT-.603)*2.77;
      float outline=sqrt(max(0.,1.-r*r));
      outline*=.92-.185*smoothstep(.77,1.,bladeT)*(1.-smoothstep(.0,.21,bladeS));
      if(bladeS>mix(1.,max(.081,outline),closeMix))discard;
      relief*=.86+.25*smoothstep(.2,.52,bladeT);
    }
    if(vForm>=4 && vForm<20){
      float t=vBlade.x,s=abs(vBlade.y);
      if(vForm==4){
        // A narrow petiole widens into two unequal rounded lobes.
        // Taper within both edges of the diamond, all the way to the tip.
        float v=vBlade.y;
        // Both lobes start past the shoulder at t=.384, so the change
        // in slope is at the petiole and never across the leaf blade.
        float start=.403+.028*(1.-smoothstep(.0,.245,s))+.016*v;
        float a=clamp((t-start)/(1.-start),0.,1.);
        float sides=1.+(.071+.04*vUV.x)*v;
        float detail=1.-smoothstep(.011,.055,leafPixel.x);
        float rim=sin(38.*t+2.81*v+5.*vUV.y);
        float fray=sin(96.*t+6.6*v+4.*vUV.x);
        float width=sqrt(a)*(1.-a)*(1.46-.79*a)*sides;
        width*=1.+.069*rim+.031*detail*fray;
        float stem=(.019-.008*t+.004*vUV.x)*(1.-smoothstep(.38,.92,t));
        float outline=max(stem,width);
        if(s>outline)discard;
        float uv=clamp(s/max(.001,outline),.0,1.);
        float margin=max(.00001,leafPixel.y+.85*leafPixel.x);
        if(uBake==0)bladeCover*=clamp(.5+(outline-s)/margin,.0,1.);
        // Veins stay attached to the leaf when it moves. Fade secondary
        // veins by their projected width and keep the midrib continuous.
        float ribWidth=mix(.018,.004,smoothstep(.36,.94,t));
        float centre=(1.-smoothstep(max(.0,ribWidth-.5*margin),ribWidth+.53*margin,s))
                     *min(1.,2.*ribWidth/margin);
        float branch=(t-.217*s-.168*s*s)*(7.3+1.94*vUV.x)+.33*v+vUV.y;
        float mid=abs(fract(branch)-.5);
        float raised=(1.-smoothstep(.006,.069+2.*margin,mid))*detail;
        raised*=smoothstep(.015,.125,s)*(1.-smoothstep(.74,.984,uv));
        float corrugation=cos(6.283185*branch)*.06*detail;
        float curl=.105*uv*uv-.145*uv+.041*rim*uv;
        float mottling=.039*sin(51.*v+17.*t+1.5*rim)*detail+.053*sin(14.*t-9.*v+3.*vUV.y);
        float lobe=1.+curl+corrugation+mottling+.115*v;
        float flesh=mix(1.16,lobe,smoothstep(.32,.435,t));
        relief*=clamp(flesh+.205*raised+.285*centre,.67,1.47);
      }else if(vForm==5){
        float f=t+.049*sin(t*9.+vUV.y)+.043*vBlade.y;
        float tooth=abs(fract(f*(5.+2.*vUV.x)+.095*sin(t*37.))-.5)*2.;
        float lobes=.68+.32*tooth+.104*sin(f*102.+vUV.x*32.);
        if(s>max(.036,sin(t*3.141593)*lobes))discard;
      }else if(vForm==6){
        if(dot(vBlade,vBlade)>1.)discard;
      }else if(vForm==7){
        if(s>max(0.045,stemHalf))discard;
      }else if(vForm==8){
        float branch=clamp((t-0.72)*3.3,0.0,0.92);
        if(s>max(0.035,stemHalf) && (t<0.72 || abs(s-branch)>0.055))discard;
      }else if(vForm==9 || vForm==10 || vForm==16){
        float start=vForm==9?0.54:0.46;
        float head=clamp((t-start)/(1.0-start),0.0,1.0);
        float side=vBlade.y<0.?.485:0.;
        float f=head*(vForm==9?10.:14.)+vUV.y+side-s*(vForm==9?.57:1.04);
        float node=floor(f);
        float width=(vForm==16?.38:.73)*(.51+.49*fract(node*1.578+vUV.x*2.));
        float r=width*sqrt(max(0.,sin(head*3.14159265)));
        float bud=length(vec2((fract(f)-.48)*2.12,(s-.42*r)/max(.058,.54*r)));
        if(s>max(.041,stemHalf) && (bud>1. || s>r))discard;
        relief=.84+.26*(1.-smoothstep(.15,.83,bud));
      }else if(vForm==11){
        // Open seed panicle, with air between its slender side branches.
        float reach=max(0.015,(1.0-t)*1.8);
        float branch=fract((t-0.54)*20.0);
        if(s>max(0.020,stemHalf) && (t<0.54 || s>reach || abs(branch-s/reach)>0.085))discard;
      }else if(vForm==14){
        float r=length(vBlade),a=atan(vBlade.y,vBlade.x);
        if(r>0.85+0.14*cos(a*15.0))discard;
      }else if(vForm==15){
        float r=length(vBlade),a=atan(vBlade.y,vBlade.x);
        if(r>0.86+0.10*cos(a*7.0))discard;
        vec2 floret=fract(vBlade*4.0)-0.5;
        if(dot(floret,floret)>0.23 && r>0.3)discard;
      }else{
        float outline=sin(t*3.14159265);
        if(vForm==12)outline*=mix(0.72,1.0,abs(sin(t*34.56)));
        else if(vForm==17)outline=sqrt(max(0.0,outline));
        else if(vForm==18)outline*=mix(0.18,1.0,abs(sin(t*31.42)));
        else if(vForm==19)outline*=0.88+0.12*sin(t*37.7);
        if(s>max(0.025,outline))discard;
      }
    }
    if(vForm==3){
      // Paired pinnae lean toward the tip. Their length and the
      // stagger of the two sides vary in fixed leaf coordinates.
      float pinna=vBlade.x*(6.55+2.2*vUV.y)-.57*bladeS+.21*step(0.,vBlade.y);
      float id=fract(floor(pinna)*.618+vUV.y);
      float lobe=abs(fract(pinna)-.5)*2.;
      float tip=1.-smoothstep(.76,1.,vBlade.x);
      float shape=(.65+.35*id)*(.18+.82*tip);
      float margin=mix(.073,shape,1.-smoothstep(.19,.97,lobe));
      float detail=1.-smoothstep(3.1,7.4,d);
      if(bladeS>mix(.64+.27*tip,margin,detail))discard;
      relief*=1.+detail*(.19*(1.-smoothstep(.025,.16,lobe))+.09*id-.107*bladeS);
    }
    float rootShade=mix(.59,1.07,smoothstep(.04,.77,bladeT));
    if(vForm!=0 && vForm!=23)rootShade=mix(.66,1.03,smoothstep(.04,.62,bladeT));
    if(vForm==14 || vForm==15)rootShade=1.0;
    c.rgb=vColor*(1.-.065*bladeS)*rootShade*vBladeGain;
    // Small groups of sun-bleached tips on otherwise green plants.
    // Keep the ground and card bakes unchanged, fade before their transition.
    if(uBake==0 && (vForm==0 || vForm==23)) {
      float tip=smoothstep(.32,.94,bladeT);
      float straw=smoothstep(.71,.99,vUV.y)*tip*(1.-.71*vCanopy);
      c.rgb*=mix(vec3(1.),vec3(1.39,1.156,.94),straw*(1.-lod));
    }
    if(d<5.5 && (vForm<4 || vForm==23)){
      float closeGain=1.-smoothstep(1.3,5.5,d);
      float vein=1.-smoothstep(.018,.083,bladeS);
      float fold=vBlade.y>0.?.92:1.075;
      float rim=smoothstep(.81,.985,bladeS);
      float tip=smoothstep(.47,1.,bladeT);
      float striation=sin(bladeS*18.+bladeT*3.);
      float bulge=fold+.11*vein+.068*rim+.019*striation;
      if(vForm>0 && vForm<4){
        float toEdge=abs(fract(bladeT*9.3-.94*bladeS)-.5);
        float profile=sin(bladeT*3.14159265);
        if(1.-bladeS<.09*closeGain*(1.12-profile))discard;
        bulge+=.072*(1.-smoothstep(.005,.142,toEdge))+.050*bladeS-.032*striation;
        bulge+=.117*profile-.069;
      }
      if(vForm==23){
        float sunlit=smoothstep(.28,.99,vUV.y);
        bulge*=.94+.031*tip+.165*sunlit*tip;
        bulge+=.054*rim*sunlit;
      }
      c.rgb*=mix(vec3(1.),vec3(bulge)*vec3(.966+.345*tip,.965+.104*tip,1.056-.115*tip),closeGain);
    }
    if(vForm==4){
      c.rgb*=mix(vec3(1.115,1.044,.838),vec3(.964,1.,1.129),smoothstep(.138,.418,vBlade.x));
    }else if(vForm==5 || vForm==12 || vForm==13 || (vForm>=17 && vForm<20)){
      float vein=1.0-smoothstep(0.018,0.05,abs(vBlade.y));
      if(d<5.2){
        float v=vBlade.y,s=abs(v);
        float adaxial=.44+.44*step(0.,v);
        float ribs=abs(fract((vBlade.x-.22*s)*(8.+vUV.x*3.)+.15*v)-.5);
        float raised=1.-smoothstep(.0,.072,ribs);
        float wrinkles=.038*sin(vBlade.x*96.+v*29.)+.054*sin(vBlade.x*24.+v*5.);
        float rim=smoothstep(.57,.98,s);
        float crossLight=1.+(.5-adaxial)*.28+.09*raised+.21*rim+wrinkles;
        float leaf=clamp(.89*crossLight+.32*vein,.69,1.49);
        c.rgb*=mix(vec3(1.),leaf*vec3(.93,1.,1.15),1.-smoothstep(2.,5.2,d));
      }else c.rgb*=1.0+0.10*vein;
    }else if(vForm==6){
      c.rgb=thistle(normalize(vColor),vBlade,vUV,d)*vBladeGain;
    }else if(vForm==9 && vBlade.x>0.56){
      float floret=0.85+0.15*sin(vBlade.x*103.0+vBlade.y*13.0);
      c.rgb=mix(c.rgb,vec3(0.61,0.23,0.43)*floret,smoothstep(0.56,0.65,vBlade.x));
    }else if(vForm==10 && vBlade.x>0.48){
      c.rgb=mix(c.rgb,vec3(.54,.363,.19)*(.84+.16*vBlade.y),smoothstep(.48,.65,vBlade.x));
    }else if(vForm==14){
      float disk=1.0-smoothstep(0.23,0.30,length(vBlade));
      c.rgb*=mix(vec3(1),vec3(0.94,0.70,0.12),disk);
    }else if(vForm==15){
      vec2 floret=fract(vBlade*4.0)-0.5;
      c.rgb*=0.89+0.11*smoothstep(0.06,0.20,dot(floret,floret));
    }else if(vForm==16 && vBlade.x>0.50){
      float flower=step(0.25,sin(vBlade.x*103.0+vBlade.y*11.0));
      c.rgb=mix(c.rgb,vec3(0.74,0.61,0.15),flower*smoothstep(0.50,0.65,vBlade.x));
    }
    c.rgb*=relief;
    }
    if(uBake==1){
      vec3 linear=pow(c.rgb,vec3(2.2));
      fragColor=vec4(linear/(referenceLight*max(vec3(0.001),vec3(1)-linear)),1);return;
    }
  }
  if(uBake==0 || uBake==3){
    c.rgb*=gcGrassSurface(vSurfaceXZ,footprint);
    if(uBake==0){
      float exposure=mix(.72,1.,vCanopy);
      c.rgb*=mix(vec3(1.),vec3(1.54,.927,.745),uGrassFall*exposure);
      if(uMode!=0 && vSlice==3)
        c.rgb=gcForestBed(c.rgb,vSurfaceXZ,vCanopy,uGrassFall,footprint,d);
      else {
        c.rgb*=mix(vec3(1.),vec3(1.09,.84,.72),vCanopy);
        if(uMode!=0)bladeCover*=1.-.74*smoothstep(.38,1.,vCanopy);
      }
    }
  }
  fragColor=vec4(c.rgb,1);
#ifdef GRASS_SHADOW
  if(uBake==0){
    gc_riderRelativePosition=vShadowRelative;
#ifdef GC_TURF_RELIGHT
    fragColor.rgb=gcTurfShade(fragColor.rgb,gc_shadowCoverage());
#else
    PLUG_fragment_modify(fragColor);
#endif
  }
#endif
  if(uBake==0 && uMode!=2)fragColor.a=clamp(bladeCover,0.,1.);
  if(uBake==0 && uMode==1 && vSlice==3)fragColor.a*=c.a;
}

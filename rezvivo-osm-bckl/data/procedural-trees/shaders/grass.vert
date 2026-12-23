#version 330 core
layout(location=0) in vec4 inBase;
layout(location=1) in vec4 inSurface;
layout(location=2) in vec4 inAB;
layout(location=3) in vec4 inC;
layout(location=4) in ivec4 aVertexTemplate;
uniform mat4 uProjection,uView,uModel;
uniform mat4 uViewModel;
uniform float uDecalDepthBias;
uniform vec3 uDecalRasterScale;
uniform int uVertexCache;
uniform int uCardEnvelope;
uniform vec2 uEnvelopePoints[8],uEnvelopeViewport;
/*__VEGETATION_CARD_ENVELOPE__*/
layout(location=5) in uvec2 aAcceptedRoot;
uniform int uAcceptedRoots,uAcceptedHead,uAcceptedWeedsOnly,uPatchTableWidth;
uniform sampler2D uPatchTable;
vec4 aBase,aSurface,aAB,aC;
vec4 rootPatchTexel(int i){return texelFetch(uPatchTable,ivec2(i%uPatchTableWidth,i/uPatchTableWidth),0);}

uniform vec3 uCamera,uSun;
// Eye-relative metres. First two rows bound all nearby shoe or seat supports.
uniform int uPressCount;
uniform vec4 uPress[18];
uniform vec4 uProfile[8];
uniform vec4 uGrowth[8]; // broad leaves, rosettes, seed heads, dry blades
uniform vec2 uWeeds[8]; // sparse plants per patch, maximum stalk height
uniform float uVariation[8];
uniform vec3 uColors[8];
uniform vec3 uBladeViewGain[32];
uniform int uComplexity;
uniform float uTime,uWind,uDistanceOverride;
uniform vec4 uLodDistances; // blades start/end, visibility fade/end
uniform vec2 uTopDistances;
uniform vec2 uDensityDistances;
uniform int uMode,uBake,uGrid,uSlice;
uniform int uGeometryDetail;
out vec3 vColor;
out vec2 vBlade;
out vec2 vStrip;
flat out int vForm;
out vec3 vBladeGain;
flat out float vPopulation;
out vec2 vSurfaceXZ;
uniform float uGrassFall;
out float vCanopy;
out float vSlopeUp;
flat out vec2 vBladeRange;
flat out vec2 vWeedRange;
out vec2 vUV;
flat out int vKind;
flat out int vSlice;
flat out vec4 vAB;
flat out vec2 vC;
flat out float vTopBlend;
flat out vec2 vWeedCard;
out vec2 vRoot;
out vec3 vShadowRelative;
uint hash(uint n){n^=n>>16u;n*=0x7feb352du;n^=n>>15u;n*=0x846ca68bu;return n^(n>>16u);}
float edge(vec2 a,vec2 b,vec2 p){vec2 d=b-a;return d.x*(p.y-a.y)-d.y*(p.x-a.x);}
bool inside(vec2 p){vec3 e=vec3(edge(aAB.xy,aAB.zw,p),edge(aAB.zw,aC.xy,p),edge(aC.xy,aAB.xy,p));return all(greaterThanEqual(e,vec3(0)))||all(lessThanEqual(e,vec3(0)));}
const int tri[15]=int[15](0,1,2,1,3,2,2,3,4,3,5,4,4,5,6);
const vec2 quad[6]=vec2[6](vec2(0,0),vec2(1,0),vec2(0,1),vec2(1,0),vec2(1,1),vec2(0,1));
// Tall herbs share the existing two 30-vertex slots. Habitat-weighted choices:
// burdock, thistle, oxeye daisy, yarrow, willowherb, dock, grass, nettle, mullein.
// Entries 0..5 are also representatives in the three side-atlas slices.
const int herbPalette[64]=int[64](
  2,3,6,5,4,1,0,3,  0,7,5,4,6,7,0,7,
  6,3,8,5,1,6,6,3,  2,3,4,1,6,2,3,2,
  0,0,0,0,0,0,0,0,  6,5,8,1,3,6,6,5,
  2,3,6,5,4,1,0,6,  4,2,3,1,6,4,2,4);
const float herbHeight[9]=float[9](0.54,0.90,0.62,0.72,1.0,0.91,0.93,0.85,1.0);
vec3 canopyViewGain(){
  vec3 groundNormal=normalize(vec3(-aSurface.x,1,-aSurface.y));
  float e=dot(normalize(uCamera-aBase.xyz+vec3(0,0.0001,0)),groundNormal);
  int band=e<0.25?0:(e<0.5?1:2);
  float lo=band==0?0.125:(band==1?0.25:0.5);
  float hi=band==0?0.25:(band==1?0.5:0.98);
  return mix(uBladeViewGain[vKind*4+band],uBladeViewGain[vKind*4+band+1],clamp((e-lo)/(hi-lo),0.0,1.0));
}
void main(){
  aBase=inBase;aSurface=inSurface;aAB=inAB;aC=inC;
  int vertexID=gl_VertexID;ivec4 vertexTemplate=aVertexTemplate;
  if(uAcceptedRoots!=0){
    int offset=int(aAcceptedRoot.x)*4;
    aBase=rootPatchTexel(offset);aSurface=rootPatchTexel(offset+1);
    aAB=rootPatchTexel(offset+2);aC=rootPatchTexel(offset+3);
    int id=int(aAcceptedRoot.y);
    if(uAcceptedHead!=0){
      if((uAcceptedWeedsOnly!=0 && id>=2) ||
         (uGeometryDetail==2 && id>=2 && !((gl_VertexID>=6 && gl_VertexID<12) || gl_VertexID>=24))){gl_Position=vec4(2,2,2,1);return;}
      vertexID=uGrid*uGrid*7+id*30+gl_VertexID;vertexTemplate=ivec4(-1,id,0,0);
    }else{
      vertexID=id*7+gl_VertexID;
      vertexTemplate=ivec4(id,id/uGrid,id%uGrid,int((hash(uint(id)^0x68bc21ebu)&3u)!=0u));
    }
  }

  vStrip=vec2(0.,-1.);
  vKind=int(aBase.w+0.5);vec4 profile=uProfile[vKind];
  float d=uDistanceOverride>=0.0?uDistanceOverride:distance(aBase.xyz,uCamera);
  // A following camera already sees the verge several metres ahead of it.
  // Keep actual silhouettes ahead of a camera several metres above the rider.
  int firstHead=uGrid*uGrid*7;
  bool weedGeometry=uMode==0 && vertexID>=firstHead && vertexID<firstHead+60 && uWeeds[vKind].x>0.0;
  float detailHeight=weedGeometry?max(profile.x,uWeeds[vKind].y):profile.x;
  float heightScale=mix(0.8,1.0,clamp((detailHeight-0.09)/0.53,0.0,1.0));
  float bladeEnd=uLodDistances.y*heightScale;
  vBladeRange=uLodDistances.xy*heightScale;
  float weedHeight=uWeeds[vKind].x>0.0?max(profile.x,uWeeds[vKind].y):profile.x;
  vWeedRange=uLodDistances.xy*mix(0.8,1.0,clamp((weedHeight-0.09)/0.53,0.0,1.0));
  float variation=uVariation[vKind];
  float fraction=aBase.w-float(vKind);
  // See SetGrassCover. The spare fractional range stores four shared
  // canopy samples and the habitat used by both CPU and GPU root selection.
  bool wooded=uBake==0 && fraction>=.40625;
  uint canopy=uint(max(0.,fraction-.40625)*2097152.);
  float community=wooded?float(canopy>>12u)*(1./31.):
    (uBake==0?clamp(fraction*2.5,0.0,1.0):0.5);
  vCanopy=0.;
  // Habitat changes the plant community and height, without removing the
  // entire low canopy and exposing broad bare patches between LODs.
  profile.x*=mix(1.0,mix(0.76,1.03,community),variation);
  vSlice=0;vAB=aAB;vC=aC.xy;vUV=vec2(0);vRoot=vec2(0);vColor=vec3(0);vTopBlend=0.0;
  vBlade=vec2(1,0);vForm=0;vBladeGain=vec3(1);vPopulation=1.0;vSurfaceXZ=vec2(0);vSlopeUp=1.0;
  vWeedCard=vec2(2,1);
  // The fragment transition uses its actual position; retain boundary cells.
  if(uBake==0 && ((uMode==0 && d>bladeEnd+2.0) || d>uLodDistances.w+2.0)) {gl_Position=vec4(2,2,2,1);return;}
  vec3 p,normal;vec3 albedo=uColors[vKind];
  if(uMode!=0){
    int card=vertexID/(uCardEnvelope!=0?18:6);
    // Bound horizontal card spread, slope rise and the full plant height.
    // A whole card inside the live-blade range has zero fragment coverage.
    float cardReach=1.7*(1.0+length(aSurface.xy))+max(profile.x,uWeeds[vKind].y)*1.12+0.01;
    if(uBake==0 && card<4 && d+cardReach<vBladeRange.x){gl_Position=vec4(2,2,2,1);return;}
    uint cardBits=hash(uint(aSurface.z)+uint(card)*0x9e3779b9u);
    vSlice=card==4?3:int(cardBits%3u);
    vec2 uv=uCardEnvelope!=0?fullEnvelopeUV(vertexID%18):quad[vertexID%6];vUV=uv;
    vec3 groundNormal=normalize(vec3(-aSurface.x,1.0,-aSurface.y));
    float elevation=dot(normalize(uCamera-aBase.xyz+vec3(0,0.0001,0)),groundNormal);
    // The ground carpet fills gaps continuously. Cards only supply volume;
    // do not punch complementary holes in the carpet below sparse cards.
    vTopBlend=max(smoothstep(0.20,0.45,elevation),smoothstep(uTopDistances.x,uTopDistances.y,d));
    if(vSlice!=3 && vTopBlend>0.999){gl_Position=vec4(2,2,2,1);return;}
    if(vSlice==3){
      // A continuous four-metre overhead bake. Work in patch-local coordinates
      // so UVs and the road cutout remain stable far from the scene origin.
      vec2 off=uv-0.5;
      vec2 tileUV=(mod(aBase.xz-0.5,4.0)+uv)/4.0;
      vUV=vec2(tileUV.x,1.0-tileUV.y);
      // A ground decal: species height must never lift this square into a
      // terrace. Use the exact source plane, including both slope axes.
      p=aBase.xyz+vec3(off.x,dot(aSurface.xy,off),off.y);
      vRoot=off;normal=groundNormal;
    }else{
    vec2 toward=normalize(uCamera.xz-aBase.xz+vec2(0.0001));vec2 right=vec2(toward.y,-toward.x);
    // Four independently scattered tufts replace camera-aligned metre rows.
    // Their seeds and roots stay attached to the ground while the camera moves.
    vec2 jitter=vec2((cardBits>>8u)&255u,(cardBits>>16u)&255u)/255.0;
    vec2 center=(vec2(card%2,card/2)+mix(vec2(0.12),vec2(0.88),jitter))*0.5-0.5;
    float angle=(float((cardBits>>24u)&255u)/255.0-0.5)*1.2;
    right=right*cos(angle)+toward*sin(angle);
    float canopyHeight=uWeeds[vKind].x>0.0?max(profile.x,uWeeds[vKind].y):profile.x;
    float weedCardChoice=float(hash(cardBits^0xa3c59ac3u)&65535u)/65535.0;
    // Each of the three slices now contains two herbs. Four cards times
    // (abundance / 4) times two plants matches the two live candidates.
    float cardAbundance=uWeeds[vKind].x*mix(0.25,1.65,smoothstep(0.2,0.8,community));
    vWeedCard=vec2(profile.x/canopyHeight,weedCardChoice<cardAbundance*0.25?1.0:0.0);
    // Vary the profile of the same low tuft between cards. Do this before
    // fitting its envelope. Preserve the authored height of individual herbs.
    if(vWeedCard.y<.5 && uBake==0)
      canopyHeight*=.77+.23*float((cardBits>>2u)&63u)/63.;
    // A high-weed atlas is cropped at a habitat-dependent height on ordinary
    // cards. Its convex hull cannot be rescaled to that lower UV interval;
    // keep the original rectangle there. Full plants use the union envelope.
    if(uCardEnvelope!=0 && (vWeedCard.y>=0.5 || vWeedCard.x>=1.0)){
      vec2 base=center-right*.9;vec3 origin=aBase.xyz+vec3(base.x,dot(aSurface.xy,base)-.002,base.y);
      vec3 across=vec3(right.x*1.8,dot(aSurface.xy,right)*1.8,right.y*1.8);
      mat4 clip=uProjection*uViewModel;
      if(envelopeFootprint(clip*vec4(origin,1),clip*vec4(across,0),clip*vec4(0,canopyHeight*1.12,0,0),uEnvelopeViewport,512.0))
        uv=uEnvelopePoints[envelopeIndex(vertexID%18)];
      vUV=uv;
    }
    // The side atlas contains a representative of each rare herb. Keep the
    // ordinary low carpet on every card but only retain its upper herbs at
    // their actual density (four cards sampling three source slices).
    // Most cards contain only the short carpet. The fragment shader used to
    // reject this entire blank upper rectangle; trim it before rasterizing.
    if(vWeedCard.y<0.5){uv.y*=min(1.0,vWeedCard.x);vUV=uv;}
    vec2 off=center+right*((uv.x-0.5)*1.8);
    p=aBase.xyz+vec3(off.x,dot(aSurface.xy,off)+uv.y*canopyHeight*1.12-0.002,off.y);
    vRoot=off;normal=vec3(toward.x,0.5,toward.y);
    }
  } else {
    if(uVertexCache==0 && uBake!=2 && (uBake!=1 || aSurface.w<=0.0))vBladeGain=canopyViewGain();
    int headStart=uGrid*uGrid*7;bool head=vertexID>=headStart;
    // The top decal and the ground surface are visible under live flowers.
    // Bake crowns and tall herbs only into the three upright views.
    if(head && uBake==1 && uSlice<0){gl_Position=vec4(2,2,2,1);return;}
    int row=uVertexCache!=0?vertexTemplate.y:(head?(vertexID-headStart)/30:(vertexID/7)/uGrid);
    // Reuse two existing flower slots for whole plants. Admission remains
    // identical to GrassRoots: species/size do not alter roots or counts.
    // These sparse plants survive thinning of the ordinary fine grass.
    if(head && row<2 && uWeeds[vKind].x>0.0){
      uint weedBits=hash(uint(aSurface.z)^uint(row)*0x85ebca6bu^0xb4f03e77u);
      vec4 wr=vec4(weedBits&255u,(weedBits>>8u)&255u,(weedBits>>16u)&255u,weedBits>>24u)/255.0;
      vec2 root=(wr.xy-0.5)*0.76;
      float abundance=uWeeds[vKind].x*mix(0.25,1.65,smoothstep(0.2,0.8,community));
      bool atlasHerb=uBake==1 && uSlice>=0;
      if(atlasHerb){
        abundance=1.01;
        // Two different representatives in EACH slice, instead of baking
        // the same thistle into one slice and leaving the other slices bare.
        root=vec2(row==0?-0.24:0.24,(float(uSlice)+0.5)/3.0-0.5);
      }
      if(wr.w>=abundance || !inside(root) || (uBake==1 && aSurface.w>1.0) ||
         (uSlice>=0 && int(floor((root.y+0.5)*3.0))!=uSlice)){
        gl_Position=vec4(2,2,2,1);return;
      }
      // Neighbouring plants usually share a community (5 m patches), but
      // individuals retain independent size, lean and occasional outsiders.
      ivec2 colony=ivec2(floor((aBase.xz-0.5)/5.0));
      uint colonyBits=hash(uint(colony.x)*0x9e3779b9u^uint(colony.y)*0x85ebca6bu);
      uint identity=hash(weedBits^0x68bc21ebu);
      int choice=int(((identity&3u)==0u?identity:colonyBits)>>8u)&7;
      if(atlasHerb)choice=uSlice*2+row;
      int species=herbPalette[vKind*8+choice];
      float size=float((identity>>16u)&255u)/255.0;
      float h=uWeeds[vKind].y*herbHeight[species]*mix(0.48,1.0,sqrt(size));
      if(atlasHerb)h=uWeeds[vKind].y*herbHeight[species]*mix(0.76,0.94,wr.z);
      int slot=(vertexID-headStart)%30;int section=slot/6;
      vec2 uv=quad[slot%6];float yaw=wr.z*6.2831853;
      float phase=dot(mod(aBase.xz,256.0),vec2(0.17180585,0.12271846))+uTime*0.75;
      vec2 wind=vec2(1,0.35)*sin(phase+wr.y)*h*(uComplexity==0?0.0:uWind)*0.018;
      vec2 lean=vec2(cos(yaw),sin(yaw))*h*mix(0.015,0.12,wr.x)+wind;
      vec2 off;float y;
      if(species!=0 && section<2){
        // Crossed stems carry species-specific silhouettes: open panicles,
        // branching seed stalks or tapered flower racemes, not tinted balls.
        float a=yaw+float(section)*1.5707963;
        vec2 side=vec2(cos(a),sin(a));
        float width=species==6?.23:(species==3?.18:(species==5?.122:.093));
        float stem=uv.y*(species==1?.960:1.);
        off=side*((uv.x-0.5)*h*width)+lean*stem;
        y=h*stem;vBlade=vec2(uv.y,uv.x*2.0-1.0);vForm=7;
        if(species==3)vForm=8;
        else if(species==4)vForm=9;
        else if(species==5)vForm=10;
        else if(species==6)vForm=11;
        else if(species==8)vForm=16;
        vUV=vec2(wr.x,wr.y+float(section)*.37);
        normal=vec3(-side.y,0.5,side.x);albedo*=vec3(0.86,0.98,1.15);
        if(species==6)albedo=mix(albedo,vec3(0.28,0.23,0.09),0.45+uGrowth[vKind].w*0.45);
      }else if(species==1 && section==4){
        // Use the last leaf slot for a round flower head. Two crossed
        // stems stop inside it. The disc carries the orientation of a
        // sphere, so the florets stay in plant space as the camera moves.
        vec2 axis=root+lean*.965;
        vec3 centre=aBase.xyz+vec3(axis.x,dot(aSurface.xy,axis)+h*.965-.002,axis.y);
        vec3 eye=uCamera-centre;
        if(uBake==1)eye=vec3(0.,0.,1.);
        float radius=h*(.031+.007*wr.x);
        vec3 front=normalize(eye+vec3(.000001,0.,.000001));
        vec3 right=normalize(vec3(front.z,0.,-front.x)+vec3(1e-7,0.,0.));
        vec3 up=cross(front,right);
        vBlade=uv*2.-1.;vForm=6;vUV=wr.xy;
        // Put the proxy just in front of the centre, covering the stem
        // tip from the bottom as well as from above.
        vec3 delta=(right*vBlade.x+up*vBlade.y+.52*front)*radius;
        off=lean*.965+delta.xz;
        y=h*.965+delta.y-dot(aSurface.xy,delta.xz);
        normal=front;
      }else if((species==2 || species==3) && section==4){
        // A real inclined flower surface reads from above as well as from
        // the riding camera. Yarrow is a broad, flat cluster; daisy a disk.
        vec2 along=vec2(cos(yaw),sin(yaw)),side=vec2(-along.y,along.x);
        float radius=species==2?mix(0.019,0.032,size):h*0.095;
        vec2 flower=(uv*2.0-1.0)*radius;
        off=lean+side*flower.x+along*flower.y;
        y=h+flower.y*0.38;vBlade=uv*2.0-1.0;vForm=species==2?14:15;
        normal=vec3(-along.x*0.38,1,-along.y*0.38);albedo=vec3(0.60,0.58,0.47);
      }else{
        bool burdock=species==0;
        float a=yaw+float(section)*2.399963;
        vec2 along=vec2(cos(a),sin(a)),side=vec2(-along.y,along.x);
        // The quadrilateral folds slightly across its diagonal. Burdock
        // carries broad drooping leaves; thistle leaves climb the stalk.
        float length=h*(burdock?0.85:(species==8?0.30:0.26))*mix(0.8,1.1,fract(wr.x+float(section)*0.37));
        float halfWidth=length*(burdock?0.587:(species==7?0.33:(species==4 || species==6?0.09:0.23)));
        float t=uv.y,s=uv.x*2.0-1.0;
        float attachment=species==8?0.10+float(section-2)*0.09:0.22+float(section-2)*0.18;
        if(species==1){
          // A narrow upper leaf cups the lower side of the inflorescence.
          attachment=section==2?.664:.901;
          if(section==3){length*=.409;halfWidth*=.46;}
          else{length*=.78;halfWidth*=.71;}
        }
        float crowd=0.;
        if(burdock){
          // A short, upright petiole shares the two shoulder vertices
          // with the blade. Root and tip are the two opposite vertices.
          // Keep the entire rosette attached to the slope.
          float left=uv.x-uv.y;
          t=.5*(uv.x+uv.y)-.116*abs(left);
          s=left;
          float age=fract(wr.x+.382*float(section));
          // A young central leaf points up. The outer leaves spread
          // farther from the root and their tips droop.
          float bud=fract(wr.z+.618*float(section));
          // Taller surrounding grass lifts the shoulder much more than
          // the tip. Use the same height profile as the nearby blades.
          crowd=clamp(profile.x/max(.001,h),.0,1.08);
          float rise=.122+.650*bud*bud+.957*crowd*(1.-.37*bud*bud);
          float hump=(.057+.041*age)*(1.-.56*bud);
          float arch=.384*(.122+.650*bud*bud)+hump+1.037*crowd*(1.-.213*bud*bud);
          float roll=(fract(wr.y+age*.709)-.5)*.136;
          float lift=mix(rise*t,arch+roll*left,abs(left));
          float reach=1.-.223*bud*bud;
          off=(along*length*t+side*(halfWidth*left))*reach+lean*lift;
          y=h*lift;
        }else{
          off=along*(length*t)+side*(halfWidth*s)+lean*attachment;
          y=h*(attachment+(species==1 && section==3?.056:.12)*t);
        }
        if(species==1)y+=h*(.027*abs(s)-.018*t*s-.041*t*t);
        if(species==1 && section==3)y-=h*.007*t;
        vBlade=vec2(t,s);vForm=burdock?4:5;
        vUV=vec2(wr.x,wr.y+float(section)*.37);
        if(species==2 || species==4 || species==6)vForm=13;
        else if(species==3)vForm=18;
        else if(species==5)vForm=19;
        else if(species==7)vForm=12;
        else if(species==8)vForm=17;
        normal=vec3(-along.x,1.5,-along.y);
        if(burdock){
          vec2 bend=along*(.95*t-.73+crowd*(.66*t-.41))+side*(.29*s-.12);
          normal=vec3(bend.x,1.16,bend.y);
          albedo*=mix(vec3(.62,.733,.89),vec3(.997,1.14,1.16),fract(wr.x+.382*float(section)));
        }else albedo*=vec3(0.90,0.96,1.24);
        if(species==8)albedo=mix(albedo,vec3(0.22,0.27,0.17),0.6);
      }
      // Admit the entire living plant at its root. A leaf or a leaning
      // stem may cross an internal triangle or a shoulder boundary. Keep
      // the original surface coordinates when clipping the atlas slices.
      vec2 here=root+off;
      vRoot=uBake==0?root:here;
      p=aBase.xyz+vec3(here.x,dot(aSurface.xy,here)+y-0.002,here.y);
    }else{
    // One candidate per row, scattered across the patch. Using column zero
    // for every flower created metre-spaced stripes even in the live blades.
    uint columnBits=hash(uint(aSurface.z)^uint(row)*0x85ebca6bu^0xc2b2ae35u);
    int flowerColumn=int(uVertexCache!=0?(columnBits&uint(uGrid-1)):(columnBits%uint(uGrid)));
    int blade=head?row*uGrid+flowerColumn:(uVertexCache!=0?vertexTemplate.x:vertexID/7);
    ivec2 cell=uVertexCache!=0?ivec2(head?flowerColumn:vertexTemplate.z,row):ivec2(blade%uGrid,blade/uGrid);
    int part=head?1:0;
    // One stable subset becomes the middle canopy. Its roots, tip and wind
    // never change; removed blades fade before the CPU skips their indices.
    float thinning=uBake==0?smoothstep(uDensityDistances.x,uDensityDistances.y,d):0.0;
    if(part==0 && (uVertexCache!=0?vertexTemplate.w!=0:(hash(uint(blade)^0x68bc21ebu)&3u)!=0u)){
      vPopulation=1.0-thinning;
      if(vPopulation<=0.0){gl_Position=vec4(2,2,2,1);return;}
    }
    uint bits=hash(uint(aSurface.z)+uint(blade)*0x9e3779b9u);
    vec4 rnd=vec4(bits&255u,(bits>>8u)&255u,(bits>>16u)&255u,bits>>24u)/255.0;
    vec2 root=(vec2(cell)+.02+.96*rnd.xy)/float(uGrid)-.5;
    // Related leaves grow in small plants rather than unrelated random strips.
    // A group's identity remains identical in all geometry detail levels.
    ivec2 group=cell/3;
    uint groupBits=hash(uint(aSurface.z)^uint(group.x+group.y*uGrid)*0x85ebca6bu);
    float plantChoice=float(groupBits&65535u)/65535.0;
    vec4 growth=uGrowth[vKind];
    float herbHabitat=mix(1.0,mix(0.22,1.78,smoothstep(0.2,0.8,community)),variation);
    vec2 fractions=growth.xy*herbHabitat;
    fractions/=max(1.0,(fractions.x+fractions.y)/0.92);
    int form=plantChoice<fractions.x?1:(plantChoice<fractions.x+fractions.y?2:0);
    if(form==1 && vKind==1 && ((groupBits>>20u)&3u)!=0u)form=3;
    // Match GrassRoots.SelectGrassRoots. Do not shift partial groups
    // beyond the final row/column and into an adjacent metre.
    vec2 firstCell=vec2(group)*3.;
    vec2 span=min(vec2(3.),float(uGrid)-firstCell);
    vec2 centre=.06+.88*(vec2((groupBits>>16u)&255u,groupBits>>24u)/255.);
    vec2 plantRoot=(firstCell+span*centre)/float(uGrid)-.5;
    root=mix(root,plantRoot,(form==0?.12:.84)*variation);
    if(rnd.w>profile.z || !inside(root) || (uSlice>=0 && int(floor((root.y+0.5)*3.0))!=uSlice)){gl_Position=vec4(2,2,2,1);return;}
    // Extra canopy layers add leaves, not another full population of flowers.
    bool candidate=cell.x==flowerColumn && (row>=2 || uWeeds[vKind].x<=0.) && (uBake==0 || aSurface.w<=1.0);
    bool flower=candidate && rnd.z<profile.w*float(uGrid);
    float headChoice=float(hash(bits^0xb5297a4du)&65535u)/65535.0;
    bool seedHead=candidate && !flower && headChoice<growth.z*mix(0.65,1.35,community);
    if(part>0 && !flower && !seedHead){gl_Position=vec4(2,2,2,1);return;}
    if(flower || seedHead)form=0;
    float yaw=(flower || seedHead?fract(headChoice+.48*rnd.x):rnd.z)*6.2831853;
    if(form!=0)yaw=float(cell.x%3+(cell.y%3)*3)*2.399963+float(groupBits&255u)*0.02464;
    vec2 bend=vec2(cos(yaw),sin(yaw));vec2 side=vec2(-bend.y,bend.x);
    float h=profile.x*mix(mix(0.72,0.42,variation),1.0,rnd.y);
    if(form==1)h*=.50+.22*rnd.z;else if(form==2)h*=.23+.14*rnd.z;else if(form==3)h*=0.80;
    // Decouple azimuth, height and albedo from the row coordinate.
    // Keep flower and seed-head geometry paired with their own stalks.
    float maturity=fract(rnd.x*3.79+rnd.y*2.35+headChoice*1.35);
    float tall=(!flower && !seedHead && form==0)?smoothstep(.115,.216,profile.x):0.;
    h=mix(h,profile.x*mix(.41,1.04,maturity)*(.79+.32*headChoice),tall);
    // Broad gusts and quiet leaf motion. World phase is bounded for long rides.
    float phase=dot(mod(aBase.xz,256.0),vec2(0.17180585,0.12271846))+uTime*0.75;
    vec2 wind=vec2(1,0.35)*(sin(phase)+(uComplexity>=3 ? 0.22*sin(phase*2.0+root.y) : 0.0))*h*(uComplexity==0 ? 0.0 : uWind)*0.055;
    float spread=form==0?mix(.13,.61,rnd.w):(form==2?1.12:1.04);
    vec2 lean=bend*h*spread+wind;
    lean+=tall*((root-plantRoot)*(.15+.46*rnd.y)+side*h*(headChoice-.5)*.49);
    p=aBase.xyz+vec3(root.x,dot(aSurface.xy,root)-0.002,root.y);
    float t,s;
    if(part==0){
      int j=vertexID%7;
      t=j==6?1.0:float(j/2)/3.0;s=j==6?0.0:float(j%2)*2.0-1.0;
      // Even at maximum thinning every flower retains its own stem below.
      // Its ordinary blade is a separate, much shorter leaf at the same root.
      if(flower || seedHead)h*=.49;
      if(uBake==0 && form==0 && !(flower || seedHead) && profile.x<.165){
        // Ground-cover grasses share local tussock vigour, independent
        // direction and a common wind. No change to root admission.
        float vigor=float((groupBits>>16u)&255u)/255.;
        float shade=1.-smoothstep(.115,.165,profile.x);
        // A blade's grid jitter must not also predict its tip height.
        // Shuffle that phase while preserving roots selected by the CPU.
        float age=fract(.73*rnd.y+2.17*rnd.z+vigor);
        float localHeight=profile.x*mix(mix(.72,.42,variation),1.,age);
        h=mix(h,localHeight*(.64+.46*vigor),shade);
        lean*=mix(1.,1.15+.87*rnd.x,shade);
        lean+=shade*(root-plantRoot)*(.081+.21*age);
        albedo*=mix(vec3(1.),mix(vec3(.68,.75,.85),vec3(1.62,1.34,.83),vigor),shade);
      }
      if(form!=0 && uGeometryDetail==2 && j!=6)t=.20;
      float outline=1.-t;
      if(form!=0)outline=(.092+1.38*sin(t*3.14159265))*(1.-.23*t);
      if(form!=0 && uGeometryDetail==2 && j!=6)outline=max(outline,1.20);
      bool tuft=form==0 && d<5.4 && uGeometryDetail==0 && uBake==0;
      float leafWidth=form==0?1.0:(form==2?3.45:(form==3?3.16:2.30));
      float width=profile.y*leafWidth*mix(.57,1.15,rnd.w)*outline*mix(1.,2.,thinning);
      width*=mix(1.,.67+.19*maturity,tall);
      // Resolve short leaves on the two lower pairs of an existing
      // blade. Keep the centre line and tip fixed as the sides contract.
      float layer=tuft ? (1.-smoothstep(1.25,5.4,d))*(1.-smoothstep(.325,.67,t)) : 0.;
      float spreadWidth=1.+layer*(1.+3.7*smoothstep(.0,.32,t));
      float forward=form==0?t*t:t;
      float twist=(rnd.x-.5)*t;
      vec2 edgeAxis=side*(1.-.53*twist*twist)+bend*twist;
      float rasterWidth=width*spreadWidth;
      if(uBake==0 && !tuft && form==0){
        // Extend just the raster support. The taper and true half width are
        // linear across each triangle, including the last pair and the tip.
        float pixel=2.*d/max(1.,uProjection[1][1]*uEnvelopeViewport.y);
        rasterWidth+=min(.74*pixel,2.1*width);
        vStrip=vec2(s*rasterWidth,width);
      }
      vec2 off=edgeAxis*(s*rasterWidth)+lean*forward;
      float rise=form==0?t-(.025+.30*rnd.x)*t*t:(form==2?sin(t*2.16)*.79:t-(.35+.32*rnd.z)*t*t);
      if(form!=0)rise+=.057*(1.-s*s)*t;
      off+=tall*side*h*t*(1.-t)*(.89*rnd.w-.44);
      rise-=tall*t*t*(.14+.26*rnd.y)*t;
      if(form==0 && profile.x<.165 && uBake==0){
        float curve=(1.-smoothstep(.115,.165,profile.x))*t*t;
        off+=side*curve*(rnd.y-.5)*h*.56;
        rise-=curve*(.044+.257*rnd.w);
      }
      if(form!=0){
        off+=side*(rnd.z-.5)*h*.44*t*t;
        rise+=.085*t*s*(rnd.x-.5)+.055*t*(rnd.z-.5);
      }
      p+=vec3(off.x,h*rise+dot(aSurface.xy,off),off.y);
      normal=vec3(bend.x,form==0?.23+t*(.74+rnd.y):1.24,bend.y);
      vBlade=vec2(t,s);vForm=tuft?23:form;
      vUV=vec2(1./spreadWidth,rnd.y);
      albedo*=mix(.67,1.22,mix(rnd.z,maturity,tall));
      albedo*=mix(vec3(1.),mix(vec3(.79,.92,.89),vec3(1.43,1.12,.86),headChoice),tall);
      float dry=smoothstep(1.-growth.w-.12,1.-growth.w+.12,headChoice);
      if(form==0)albedo=mix(albedo,albedo*vec3(1.81,1.07,1.33),dry);
      else albedo*=form==2?vec3(.69,.94,1.36):vec3(.82,.92,1.19);
    }else{
      // The medium and near index buffers expose five quads. The far one
      // exposes only slots 1 and 4. Keep a complete plant on this subset.
      int hv=(vertexID-headStart)%30;
      int slot=hv/6;
      vec2 uv=quad[hv%6];
      float lift=h*(seedHead?1.12:.945);
      vec2 tip=lean*(seedHead?.65:.52);
      float turn=6.2831853*headChoice;
      vec2 tangent=vec2(cos(turn),sin(turn));
      vec2 across=vec2(-tangent.y,tangent.x);
      float radius=clamp(profile.x*(.041+.029*rnd.x),.007,.029);
      float palette=float((groupBits>>8u)&255u)/255.;
      float size=mix(.81,1.12,rnd.w);
      if(slot<2){
        float w=clamp(radius*.042,.00082,.00146);
        if(uGeometryDetail==2)w*=1.35;
        vec2 axis=slot==0?tangent:across;
        vec2 off=tip*uv.y+axis*(uv.x*2.-1.)*w*(1.21-.29*uv.y);
        p+=vec3(off.x,lift*uv.y+dot(aSurface.xy,off),off.y);
        normal=vec3(-axis.y,.34,axis.x);
        vBlade=vec2(uv.y,uv.x*2.-1.);
        vForm=20;
        albedo=mix(uColors[vKind],vec3(.19,.28,.043),.55);
      }else if(seedHead){
        // An open ear with staggered spikelets, aligned with the last
        // segment of the culm. The outer two planes fan out near the tip.
        vec2 axis=slot==4?tangent:(slot==3?across:normalize(across+tangent));
        float w=clamp(.035*h,.003,.022)*size;
        float t0=.832+uv.y*.181;
        vec2 off=tip*t0+axis*(uv.x*2.-1.)*w;
        p+=vec3(off.x,lift*t0+dot(aSurface.xy,off),off.y);
        normal=vec3(-axis.y,.45,axis.x);
        vBlade=vec2(uv.y,uv.x*2.-1.);vForm=21;
        vUV=vec2(rnd.y,float(slot)*.37);
        albedo=mix(uColors[vKind]*vec3(1.6,1.02,1.47),vec3(.52,.349,.096),.44+.40*rnd.x);
      }else{
        // A single lower whorl is always present. Two inclined half discs
        // meet above its centre, giving an open cup even at grazing angles.
        vec2 st=uv*2.-1.;
        bool inner=slot!=4;
        if(inner)st.x=uv.x*(slot==2?-1.:1.);
        float slope=.46*(rnd.w-.5);
        float cup=inner?.255+.23*rnd.x:0.;
        float r=radius*(inner?.87:1.);
        vec2 off=tip+(across*st.x+tangent*st.y)*r;
        float rise=lift+r*(slope*st.y+(inner?.032:0.)+cup*abs(st.x));
        p+=vec3(off.x,rise+dot(aSurface.xy,off),off.y);
        vec2 grad=tangent*slope+across*(slot==2?-cup:cup);
        normal=vec3(-grad.x,1.,-grad.y);
        vBlade=st;vForm=22;
        vUV=vec2(palette,inner?1.:0.);
        albedo=vKind==7?vec3(.81,.184,.39):vec3(.148,.224,.68);
        if(palette<.28)albedo=vec3(.83,.82,.68);
        else if(palette<.45)albedo=vec3(.86,.526,.043);
      }
    }
    vRoot=root;
    }
  }
  // Do this patch-constant work only for vertices that survived density,
  // source-triangle, flower and bake-slice rejection. The gain is identical
  // to the early calculation, including the editor's calibration captures.
  if(uVertexCache!=0 && uMode==0 && uBake!=2 && (uBake!=1 || aSurface.w<=0.0))vBladeGain=canopyViewGain();
  vSurfaceXZ=mod(aBase.xz,256.0)+vRoot;
  // Live descriptors interpolate the source mesh normals. The editor and
  // atlas baker retain their flat default (Reserved=0 or a bake layer).
  if(uBake==0) vSlopeUp=aSurface.w==0.0 && aC.z==0.0 && aC.w==0.0
      ? inversesqrt(1.0+dot(aSurface.xy,aSurface.xy))
      : aSurface.w+dot(aC.zw,vRoot);
  if(wooded){
    vec4 corners=vec4(uvec4(canopy,canopy>>3u,canopy>>6u,canopy>>9u)&uvec4(7u))*(1./7.);
    vec2 w=clamp(vRoot+.5,0.,1.);
    vCanopy=mix(mix(corners.x,corners.y,w.x),mix(corners.z,corners.w,w.x),w.y);
  }
  if(uBake==0 && uMode==0){
    // Low, sparse cover close to trunks. Shorten from the source plane
    // without changing the horizontal positions or the wind phase.
    // A tall herb needs undisturbed soil. Cull the whole plant at its
    // single root on worn ground. Never leave just a leaf or blossom.
    if(weedGeometry && vCanopy>.58){gl_Position=vec4(2,2,2,1);return;}
    float thinning=smoothstep(.22,1.,vCanopy);
    // Scale around the same embedded origin as the stalk and each leaf.
    // Otherwise dry or shaded soil pulls the joint out of the surface.
    float baseY=aBase.y+dot(aSurface.xy,vRoot)-.002;
    float growth=clamp(.89+.22*community-.76*thinning-.11*uGrassFall,.095,1.);
    p.y=mix(baseY,p.y,growth);
    vPopulation*=1.-.73*smoothstep(.57,1.,vCanopy);
  }
  // The worker repurposes normal-up on gentle roadside triangles. Shorten
  // blades at their root before projection, including the simplified LOD.
  if(vSlopeUp < -1. && uMode==0 && uBake==0){
    float clearance=-2.-vSlopeUp;
    if(clearance < -.002){gl_Position=vec4(2,2,2,1);return;}
    // Entire plants share a stable, irregular wear gradient. A densely
    // occupied footprint must not become a straight row of full-height stems.
    vec2 r=abs(fract(vRoot*vec2(3.43,4.87)+fract(aSurface.z*vec2(1./1024.,1./16384.)))-.5);
    float clump=r.x+r.y;
    float h=smoothstep(.03,.45+.37*clump,clearance);
    p.y=mix(aBase.y+dot(aSurface.xy,vRoot)-.002,p.y,.13+.87*h);
  }
  if(uBake==0 && uMode==0 && uPressCount>0 && d<21.){
    float floorY=aBase.y+dot(aSurface.xy,vRoot);
    vec3 rootPos=vec3(aBase.x+vRoot.x,floorY,aBase.z+vRoot.y);
    vec3 q=mat3(uModel)*(rootPos-uCamera);
    if(all(greaterThanEqual(q,uPress[0].xyz)) && all(lessThanEqual(q,uPress[1].xyz))){
      float press=0.;
      for(int i=0;i<16;i++){
        if(i>=uPressCount)break;
        vec4 c=uPress[i+2];
        vec3 delta=q-c.xyz;
        float d2=dot(delta,delta);
        if(d2<4.*c.w*c.w)
          press=max(press,1.-smoothstep(.48,3.8,d2/(c.w*c.w)));
      }
      // A low mat of bent stems. Keep each root anchored to its own slope.
      p.y=mix(p.y,floorY+.002,press*.94);
      albedo*=1.-.24*press;
    }
  }
  // Evaluate root shading after interpolation. Computing it at vertices made
  // the 1/3/5-triangle levels have different mean brightness.
  float sun=0.68;
  if(uBake==0 && uMode==0 && (uVertexCache==0 || d<3.0)) sun=mix(sun,abs(dot(normalize(mat3(uModel)*normal),normalize(-uSun))),0.25*(1.0-smoothstep(1.0,3.0,d)));
  vec3 light=(vec3(0.55,0.64,0.50)+vec3(1,0.96,0.9)*(2.55*sun))*0.55;
  vec3 lit=albedo*light;vColor=pow(lit/(lit+vec3(1)),vec3(1.0/2.2));
  if(vForm==6)vColor=mat3(uModel)*normal;
  // Use the real surface position, before the decal's depth-only bias.
  // Relative shadow matrices retain precision far from the map origin.
  vShadowRelative=mat3(uModel)*(p-uCamera);
  vec4 eyePosition=uVertexCache!=0?uViewModel*vec4(p,1):uView*uModel*vec4(p,1);
  gl_Position=uProjection*eyePosition;
  if(uMode!=0 && vSlice==3){
    // Separately tessellated coplanar primitives also need slope-scaled bias:
    // subpixel XY rounding changes their depth by up to one pixel's slope.
    // A fixed depth-unit allowance alone leaves stripes at oblique angles.
    // Analytic plane gradients avoid fragment-depth writes (early Z stays
    // enabled), extra draws and offsets on the upright cards/live blades.
    vec3 tx=uViewModel[0].xyz+uViewModel[1].xyz*aSurface.x;
    vec3 tz=uViewModel[2].xyz+uViewModel[1].xyz*aSurface.y;
    vec3 planeNormal=cross(tx,tz);
    vec3 planeOrigin=(uViewModel*vec4(aBase.xyz,1)).xyz;
    float denominator=uDecalRasterScale.z>0.5
      ? dot(planeNormal,planeOrigin) : planeNormal.z;
    vec2 rasterSlope=abs(uDecalRasterScale.xy*planeNormal.xy)
      /max(abs(denominator),1e-8);
    float depthBias=uDecalDepthBias+max(rasterSlope.x,rasterSlope.y);
    // Keep screen XY and shading coordinates on the actual surface. A second
    // projection with a metric eye-Z shift is unsafe for clipped patches:
    // vertices behind the near plane can flip that projection's W sign.
    gl_Position.z-=depthBias*gl_Position.w;
  }
}

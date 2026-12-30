{ Shared GLSL source for cached and direct procedural road materials. }
'// Meter-space road material. No lighting, time, camera or cache-page seed.' + #10 +
'float rp_hash(vec2 p) {' + #10 +
'    vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));' + #10 +
'    q += dot(q, q.yzx + 33.33);' + #10 +
'    return fract((q.x + q.y) * q.z);' + #10 +
'}' + #10 +
'float rp_noise(vec2 p) {' + #10 +
'    vec2 i = floor(p), f = fract(p);' + #10 +
'    f = f*f*(3.0-2.0*f);' + #10 +
'    return mix(mix(rp_hash(i), rp_hash(i+vec2(1,0)), f.x),' + #10 +
'               mix(rp_hash(i+vec2(0,1)), rp_hash(i+vec2(1,1)), f.x), f.y);' + #10 +
'}' + #10 +
'// The same value noise plus its analytical gradient. One set of four hashes' + #10 +
'// drives color, roughness and micro-height normals, without derivative taps.' + #10 +
'vec3 rp_noiseGradient(vec2 p) {' + #10 +
'    vec2 i=floor(p), f=fract(p);' + #10 +
'    vec2 u=f*f*(3.0-2.0*f), du=6.0*f*(1.0-f);' + #10 +
'    float a=rp_hash(i), b=rp_hash(i+vec2(1,0));' + #10 +
'    float c=rp_hash(i+vec2(0,1)), d=rp_hash(i+vec2(1,1));' + #10 +
'    return vec3(mix(mix(a,b,u.x),mix(c,d,u.x),u.y),' + #10 +
'                mix(b-a,d-c,u.y)*du.x, mix(c-a,d-b,u.x)*du.y);' + #10 +
'}' + #10 +
'// Artistic aggregate profiles by the existing road material class (24..29).' + #10 +
'// Components: cell size (m), albedo contrast, height range (m), roughness.' + #10 +
'// 0 is generic asphalt/old attributes; retain the residential default.' + #10 +
'vec4 rp_grainProfile(float kind) {' + #10 +
'    // Slightly oversized aggregate stays legible from the riding camera.' + #10 +
'    // Relief remains millimetric: compacted asphalt, not loose gravel.' + #10 +
'    if (kind<0.5) return vec4(0.026,0.145,0.00115,0.76);' + #10 +
'    if (kind<1.5) return vec4(0.042,0.170,0.00210,0.80); // major' + #10 +
'    if (kind<2.5) return vec4(0.034,0.155,0.00160,0.78); // secondary' + #10 +
'    if (kind<3.5) return vec4(0.026,0.145,0.00115,0.76); // residential' + #10 +
'    if (kind<4.5) return vec4(0.038,0.190,0.00250,0.84); // service' + #10 +
'    if (kind<5.5) return vec4(0.014,0.105,0.00045,0.75); // sidewalk' + #10 +
'    return vec4(0.018,0.115,0.00065,0.74);              // cycleway' + #10 +
'}' + #10 +
'// Integer cell keys avoid diagonal correlations and loss of hash precision' + #10 +
'// on long roads. Evaluate only local cell offsets when shaping the stones.' + #10 +
'vec3 rp_stoneKey(ivec2 cell,uint seed) {' + #10 +
'    uint h=uint(cell.x)*0x9e3779b9u ^ uint(cell.y)*0x85ebca6bu ^ seed;' + #10 +
'    h^=h>>16u; h*=0x7feb352du; h^=h>>15u; h*=0x846ca68bu; h^=h>>16u;' + #10 +
'    return vec3(float(h&1023u),float((h>>10u)&1023u),float((h>>20u)&1023u))/1023.0;' + #10 +
'}' + #10 +
'vec3 rp_gritGradient(vec2 p,uint seed) {' + #10 +
'    ivec2 c=ivec2(floor(p)); vec2 f=fract(p);' + #10 +
'    vec2 u=f*f*(3.0-2.0*f),du=6.0*f*(1.0-f);' + #10 +
'    float a=rp_stoneKey(c,seed).z,b=rp_stoneKey(c+ivec2(1,0),seed).z;' + #10 +
'    float e=rp_stoneKey(c+ivec2(0,1),seed).z,d=rp_stoneKey(c+ivec2(1,1),seed).z;' + #10 +
'    return vec3(mix(mix(a,b,u.x),mix(e,d,u.x),u.y),' + #10 +
'        mix(b-a,d-e,u.y)*du.x,mix(e-a,d-b,u.x)*du.y);' + #10 +
'}' + #10 +
'// Height, analytic gradient and albedo variation of compacted aggregate.' + #10 +
'// Jittered angular cells form individual stones, with bevels into bitumen.' + #10 +
'vec4 rp_aggregateCells(vec2 p,uint seed,float footprint,vec3 grit,float exposure,ivec2 mask,out vec3 stoneTint) {' + #10 +
'    ivec2 cell=ivec2(floor(p)),stoneCell=cell;' + #10 +
'    vec2 f=fract(p),v1=vec2(0),v2=vec2(0);' + #10 +
'    float d1=1e10,d2=1e10; vec3 key=vec3(0.5);' + #10 +
'    for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++) {' + #10 +
'        vec3 k=rp_stoneKey((cell+ivec2(x,y))&mask,seed);' + #10 +
'        vec2 v=vec2(x,y)+0.05+0.90*k.xy-f;' + #10 +
'        // Weighted cells let large chips claim more space between fines.' + #10 +
'        float d=dot(v,v)-0.28*(k.z-0.5);' + #10 +
'        if(d<d1){d2=d1;v2=v1;d1=d;v1=v;key=k;stoneCell=cell+ivec2(x,y);}' + #10 +
'        else if(d<d2){d2=d;v2=v;}' + #10 +
'    }' + #10 +
'    float separation=max(length(v2-v1),0.0001);' + #10 +
'    float edge=max(0.0,(d2-d1)/(2.0*separation));' + #10 +
'    vec2 dg=(v1-v2)/separation;' + #10 +
'    // Stones do not tile the whole surface like paving blocks. Break up' + #10 +
'    // the polygon corners with differently sized, slightly rounded grains.' + #10 +
'    vec3 mineral=rp_stoneKey(stoneCell&mask,seed^0xb5297a4du);' + #10 +
'    vec2 stretch=vec2(0.78)+mineral.xy*0.70;' + #10 +
'    float radial=max(length(v1*stretch),0.0001);' + #10 +
'    float radius=mix(0.26,0.76,sqrt(key.z));' + #10 +
'    if(exposure>=0.)radius*=mix(.64,1.08,exposure); // fine binder to exposed coarse crowns' + #10 +
'    if(exposure < -1.5)radius=mix(0.16,0.46,key.z); // separate gravel chips in a fines matrix' + #10 +
'    float rim=radius-radial;' + #10 +
'    if(rim<edge){edge=rim;dg=v1*stretch*stretch/radial;}' + #10 +
'    edge+=(grit.x-0.5)*0.12; dg+=grit.yz*(0.12/0.35);' + #10 +
'    float width=max(0.17,footprint*0.80);' + #10 +
'    float t=clamp((edge-0.012)/width,0.0,1.0),bevel=t*t*(3.0-2.0*t);' + #10 +
'    vec2 tilt=(key.xy-0.5)*0.28;' + #10 +
'    float face=0.60+0.35*mineral.y-dot(v1,tilt);' + #10 +
'    float rawHeight=bevel*face;' + #10 +
'    // Binder fills the lower part of each chip. Only the exposed crown' + #10 +
'    // differs in mineral colour; the rest belongs to a continuous matrix.' + #10 +
'    float binderLevel=mix(0.52,0.27,exposure);' + #10 +
'    bool coated=exposure>=0.0;' + #10 +
'    float revealed=coated ? smoothstep(binderLevel-0.08,binderLevel+0.12,rawHeight) : bevel;' + #10 +
'    vec2 gradient=(face*(6.0*t*(1.0-t)/width)*dg+bevel*tilt)*(coated ? revealed : 1.0);' + #10 +
'    float color=coated ? mix(-0.08,0.16+(mineral.y-0.5)*0.50,revealed)' + #10 +
'        : mix(-0.36,0.27+(mineral.y-0.5)*0.95,bevel)+0.025;' + #10 +
'    // Sparse warm granite, cool grey and pale mineral faces. Tint belongs' + #10 +
'    // to each stone, never to the bitumen or to screen-space noise.' + #10 +
'    stoneTint=vec3(0);' + #10 +
'    if(mineral.z<0.19) stoneTint=vec3(0.036,0.004,-0.023);' + #10 +
'    else if(mineral.z<0.37) stoneTint=vec3(-0.020,0.002,0.027);' + #10 +
'    else if(mineral.z>0.91) stoneTint=vec3(0.033,0.026,0.013);' + #10 +
'    stoneTint*=revealed*(coated ? 0.25+0.45*exposure : 1.0)*(0.65+0.35*mineral.x);' + #10 +
'    return vec4(coated ? max(0.0,rawHeight-binderLevel) : rawHeight,gradient,color);' + #10 +
'}' + #10 +
'vec4 rp_aggregate(vec2 p,uint seed,float footprint,vec3 grit,float exposure,out vec3 stoneTint) {' + #10 +
'    return rp_aggregateCells(p,seed,footprint,grit,exposure,ivec2(-1),stoneTint);' + #10 +
'}' + #10 +
'float rp_segment(vec2 p, vec2 a, vec2 b) {' + #10 +
'    vec2 v=b-a;' + #10 +
'    return length(p-a-v*clamp(dot(p-a,v)/max(dot(v,v),0.0001),0.0,1.0));' + #10 +
'}' + #10 +
'float rp_cover(float distance, float radius, float footprint) {' + #10 +
'    float a=max(footprint,0.002);' + #10 +
'    // Preserve the average coverage of subpixel cracks instead of flickering.' + #10 +
'    return clamp((radius+a-abs(distance))/(2.0*a),0.0,1.0)' + #10 +
'         * min(1.0, 2.0*radius/a);' + #10 +
'}' + #10 +
'float rp_smoothCover(float distance, float radius, float footprint) {' + #10 +
'    float a=max(footprint,0.002);' + #10 +
'    float t=clamp((radius+a-abs(distance))/(2.0*a),0.0,1.0);' + #10 +
'    return t*t*(3.0-2.0*t)*min(1.0,2.0*radius/a);' + #10 +
'}' + #10 +
'// Rounded cavity, not a flat bottom with two near-vertical cutout walls.' + #10 +
'// The quartic bowl has a continuous slope at both its centre and its rim.' + #10 +
'// Exact metric gradients avoid the 2x2-pixel stripes of screen derivatives.' + #10 +
'vec3 rp_cavityGradient(float distance, float radius, float footprint,' + #10 +
'                       vec2 distanceGradient, vec2 radiusGradient) {' + #10 +
'    float aa=max(footprint,0.001), r=radius+aa;' + #10 +
'    float t=clamp(abs(distance)/r,0.0,1.0), bowl=1.0-t*t;' + #10 +
'    float attenuation=radius/r;' + #10 +
'    vec2 dt=sign(distance)*distanceGradient/r-abs(distance)*radiusGradient/(r*r);' + #10 +
'    vec2 gradient=-4.0*t*bowl*attenuation*dt+bowl*bowl*aa/(r*r)*radiusGradient;' + #10 +
'    return vec3(bowl*bowl*attenuation,gradient);' + #10 +
'}' + #10 +
'// A fracture has irregular angular changes, not a pair of straight strokes.' + #10 +
'// Nodes and widths depend only on the feature key, never on a cache page.' + #10 +
'vec2 rp_fracturePoint(float i, float len, vec2 key) {' + #10 +
'    float t=i*0.1;' + #10 +
'    float jitter=(i>0.0 && i<10.0) ? (rp_hash(key+vec2(i,3.7))-0.5)*len*0.09 : 0.0;' + #10 +
'    float bend=(rp_hash(key+43.1)-0.5)*0.5*(4.0*t*(1.0-t));' + #10 +
'    return vec2((2.0*t-1.0)*len+jitter,' + #10 +
'                bend+(rp_hash(key+vec2(i,17.8))-0.5)*0.24);' + #10 +
'}' + #10 +
'void rp_fractureSegment(vec2 p, vec2 a, vec2 b, float wa, float wb, float footprint,' + #10 +
'                        inout vec3 core, inout vec3 shoulder) {' + #10 +
'    vec2 v=b-a;' + #10 +
'    float length2=max(dot(v,v),0.000001);' + #10 +
'    float t=clamp(dot(p-a,v)/length2,0.0,1.0);' + #10 +
'    vec2 delta=p-a-v*t;' + #10 +
'    float dist=length(delta), width=mix(wa,wb,t);' + #10 +
'    vec2 dg=delta/max(dist,0.000001);' + #10 +
'    vec2 wg=(t>0.0 && t<1.0) ? (wb-wa)*v/length2 : vec2(0);' + #10 +
'    vec3 c=rp_cavityGradient(dist,width,footprint,dg,wg);' + #10 +
'    vec3 s=rp_cavityGradient(dist,width*1.65,footprint,dg,wg*1.65);' + #10 +
'    if (c.x>core.x) core=c;' + #10 +
'    if (s.x>shoulder.x) shoulder=s;' + #10 +
'}' + #10 +
'vec2 rp_fracture(vec2 q, float len, float radius, vec2 key, float footprint,' + #10 +
'                 out vec4 gradient) {' + #10 +
'    gradient=vec4(0);' + #10 +
'    if (abs(q.x)>len+0.5+footprint || abs(q.y)>1.6+footprint) return vec2(0);' + #10 +
'    // Small-scale edge irregularity follows the same field for every branch,' + #10 +
'    // so their joins remain connected. Fade it once below a pixel.' + #10 +
'    float warpScale=0.026*(1.0-smoothstep(0.02,0.08,footprint));' + #10 +
'    vec3 warp=rp_noiseGradient(q*vec2(18,11)+key);' + #10 +
'    q.y+=(warp.x-0.5)*warpScale;' + #10 +
'    vec2 warpGradient=warp.yz*vec2(18,11)*warpScale;' + #10 +
'    vec3 core=vec3(0), shoulder=vec3(0);' + #10 +
'    vec2 a=rp_fracturePoint(0.0,len,key);' + #10 +
'    float wa=0.0007;' + #10 +
'    for (int i=1;i<=10;++i) {' + #10 +
'        float t=float(i)*0.1;' + #10 +
'        vec2 b=rp_fracturePoint(float(i),len,key);' + #10 +
'        float wb=0.0007+radius*(4.0*t*(1.0-t))*(0.75+0.5*rp_hash(key+vec2(float(i),61.4)));' + #10 +
'        rp_fractureSegment(q,a,b,wa,wb,footprint,core,shoulder);' + #10 +
'        a=b; wa=wb;' + #10 +
'    }' + #10 +
'    for (int branch=0;branch<2;++branch) {' + #10 +
'        if (branch==1 && rp_hash(key+77.3)<0.45) break;' + #10 +
'        float k=float(branch), h=rp_hash(key+vec2(k,83.2));' + #10 +
'        vec2 start=rp_fracturePoint(3.0+4.0*k,len,key);' + #10 +
'        vec2 dir=normalize(vec2((0.25+0.55*h)*(1.0-2.0*k),1.0-2.0*step(0.5,h)));' + #10 +
'        vec2 side=vec2(-dir.y,dir.x);' + #10 +
'        float branchLen=0.4+0.65*rp_hash(key+vec2(k,91.7));' + #10 +
'        a=start; wa=radius*0.45;' + #10 +
'        for (int i=1;i<=3;++i) {' + #10 +
'            float t=float(i)/3.0;' + #10 +
'            vec2 b=start+dir*(branchLen*t)+side*(rp_hash(key+vec2(float(i),k+104.2))-0.5)*0.14;' + #10 +
'            float wb=0.0005+radius*0.45*(1.0-t);' + #10 +
'            rp_fractureSegment(q,a,b,wa,wb,footprint,core,shoulder);' + #10 +
'            a=b; wa=wb;' + #10 +
'        }' + #10 +
'    }' + #10 +
'    // Chain rule through the small irregular edge warp.' + #10 +
'    gradient=vec4(core.yz+core.z*warpGradient,' + #10 +
'                  shoulder.yz+shoulder.z*warpGradient);' + #10 +
'    return vec2(core.x,shoulder.x);' + #10 +
'}' + #10 +
'// Exact lane bounds are shared with paint, including unequal OSM lane widths.' + #10 +
'uniform sampler2D rp_layout;' + #10 +
'vec4 rp_layoutAt(int profile, int column) {' + #10 +
'    ivec2 at=ivec2((profile%RP_LAYOUTS_PER_ROW)*RP_LAYOUT_COLUMNS+column,profile/RP_LAYOUTS_PER_ROW);' + #10 +
'    return texelFetch(rp_layout,at,0);' + #10 +
'}' + #10 +
'vec4 rp_laneMeta(int profile, float lanes) {' + #10 +
'    vec4 meta=vec4(max(1.0,lanes),0,0,0);' + #10 +
'    if (profile>0) {' + #10 +
'        vec4 data=rp_layoutAt(profile,0);' + #10 +
'        if (data.x>0.5) meta=data;' + #10 +
'    }' + #10 +
'    return meta;' + #10 +
'}' + #10 +
'vec4 rp_laneInterval(float across, float roadWidth, int profile, vec4 meta) {' + #10 +
'  int count=max(1,int(meta.x+0.5));' + #10 +
'  float lateral=across+roadWidth*0.5;' + #10 +
'  float width=max(0.01,(roadWidth-2.0*meta.y)/float(count));' + #10 +
'  int idx=int(clamp(floor((lateral-meta.y)/width),0.0,float(count-1)));' + #10 +
'  float a=meta.y+float(idx)*width, b=a+width;' + #10 +
'  if(meta.w>0.5 && profile>0) {' + #10 +
'    vec4 last=rp_layoutAt(profile,1+count/4);' + #10 +
'    float scale=max(0.01,roadWidth-2.0*meta.y)/max(0.01,last[count%4]-meta.y);' + #10 +
'    float originalLateral=meta.y+(lateral-meta.y)/scale;' + #10 +
'    // Upper bound on at most 32 lanes: five probes, including very wide roads.' + #10 +
'    int lo=0, hi=count-1;' + #10 +
'    for(int step=0;step<5;++step) {' + #10 +
'      if(lo>=hi) break;' + #10 +
'      int mid=(lo+hi+1)/2;' + #10 +
'      vec4 bounds=rp_layoutAt(profile,1+mid/4);' + #10 +
'      if(originalLateral>=bounds[mid%4]) lo=mid; else hi=mid-1;' + #10 +
'    }' + #10 +
'    idx=lo;' + #10 +
'    vec4 bounds=rp_layoutAt(profile,1+idx/4);' + #10 +
'    a=bounds[idx%4];' + #10 +
'    int next=idx+1;' + #10 +
'    if((next%4)==0) bounds=rp_layoutAt(profile,1+next/4);' + #10 +
'    b=bounds[next%4]; a=meta.y+(a-meta.y)*scale; b=meta.y+(b-meta.y)*scale;' + #10 +
'  }' + #10 +
'    return vec4(a,b,float(idx),float(count));' + #10 +
'}' + #10 +
'// road = width / profile handle / motor-vehicle lane count (zero for areas' + #10 +
'// and paths). Decide once per feature, never mask a fracture per fragment.' + #10 +
'vec3 rp_crackDistribution(vec2 center, vec2 key, vec3 road) {' + #10 +
'    float angle=(rp_hash(key+8.3)-0.5)*3.14159265;' + #10 +
'    float probability=0.41/0.73;' + #10 +
'    if (road.z>0.5) {' + #10 +
'        vec4 lane=rp_laneInterval(center.y,road.x,int(road.y),rp_laneMeta(int(road.y),road.z));' + #10 +
'        float t=(center.y+road.x*0.5-lane.x)/max(lane.y-lane.x,0.01);' + #10 +
'        float central=1.0-smoothstep(0.05,0.5,abs(t-0.5));' + #10 +
'        probability=0.18+0.72*central;' + #10 +
'        // Most main fractures run along the lane, with some diagonal and' + #10 +
'        // transverse ones left. Branches retain their angular broken shape.' + #10 +
'        if (rp_hash(key+127.9)<0.80) angle*=0.22;' + #10 +
'    }' + #10 +
'    return vec3(cos(angle),sin(angle),probability);' + #10 +
'}' + #10 +
'float rp_motorLanes(vec4 style) {' + #10 +
'    return floor(mod(style.z,16.0)*0.5)<4.5 ? style.x+style.y : 0.0;' + #10 +
'}' + #10 +
'// Broad, faint rubber accumulation with independently varying wheel tracks.' + #10 +
'// No physical rut displacement: this is dirt and slight surface polishing.' + #10 +
'float rp_tireDirt(vec2 p, float width, vec4 style, vec2 footprint, vec4 lane) {' + #10 +
'    if (rp_motorLanes(style)<0.5) return 0.0;' + #10 +
'    float laneWidth=max(lane.y-lane.x,0.01);' + #10 +
'    float lateral=p.y+width*0.5;' + #10 +
'    float halfTrack=min(0.78,laneWidth*0.22);' + #10 +
'    float center=(lane.x+lane.y)*0.5;' + #10 +
'    vec2 salt=vec2(mod(style.w,251.0),floor(style.w/251.0));' + #10 +
'    float drift=(rp_noise(vec2(p.x*0.08,center)+salt)-0.5)*0.10;' + #10 +
'    float d=abs(abs(lateral-center-drift)-halfTrack);' + #10 +
'    float spread=max(0.12,min(0.24,laneWidth*0.07));' + #10 +
'    float wheels=exp(-pow(d/spread,2.0));' + #10 +
'    float density=rp_noise(p*vec2(0.19,1.7)+salt+163.4);' + #10 +
'    float streak=(rp_noise(p*vec2(0.8,24.0)+salt+191.7)-0.5)*' + #10 +
'        (1.0-smoothstep(0.02,0.08,footprint.y));' + #10 +
'    float fade=1.0-smoothstep(spread*0.5,spread*3.0,footprint.y);' + #10 +
'    return wheels*(0.025+0.045*density+0.012*streak)*fade;' + #10 +
'}' + #10 +
'// Patch probability, fracture density multiplier, width and relief strength.' + #10 +
'// Zero preserves the old untagged cache; 1..5 are explicit condition levels.' + #10 +
'vec4 rp_damageProfile(float condition) {' + #10 +
'    if (condition<0.5) return vec4(0.27,1.0,1.0,1.0);' + #10 +
'    if (condition<1.5) return vec4(0.0,0.008,0.40,0.25);' + #10 +
'    if (condition<2.5) return vec4(0.045,0.25,0.65,0.50);' + #10 +
'    if (condition<3.5) return vec4(0.16,0.70,0.85,0.85);' + #10 +
'    if (condition<4.5) return vec4(0.30,1.30,1.15,1.20);' + #10 +
'    return vec4(0.42,1.90,1.40,1.80);' + #10 +
'}' + #10 +
'float rp_mixGrade(float key) {' + #10 +
'    return key<.24 ? .22 : key<.70 ? .59 : .89;' + #10 +
'}' + #10 +
'// Returns sRGB albedo/roughness and a height in meters / cavity / repair mask.' + #10 +
'void rp_surfaceGradient(vec2 p, float seed, float footprint, vec3 road, float condition,' + #10 +
'                        out vec4 colorRough, out vec3 relief, out vec2 heightGradient) {' + #10 +
'    vec4 damage=rp_damageProfile(condition);' + #10 +
'    // Keep an explicit OSM condition. Unclassified narrow paths do not' + #10 +
'    // experience the same repeated heavy wheel loads as a through road.' + #10 +
'    float lightUse=(condition<.5 && road.z<.5) ? 1.-smoothstep(3.,6.5,road.x) : 0.;' + #10 +
'    damage.xy*=mix(vec2(1.),vec2(.52,.81),lightUse);' + #10 +
'    vec2 salt=vec2(mod(seed,251.0),floor(seed/251.0));' + #10 +
'    uint materialSeed=uint(seed)^0x436bf8adu;' + #10 +
'    // The paver changes mix at transverse construction joints. Their station' + #10 +
'    // varies within each contract, independently of the 16 m cache pages.' + #10 +
'    float wear=condition<0.5 ? 0.45 : clamp((condition-1.0)*0.25,0.0,1.0);' + #10 +
'    float station=p.x+mod(seed,53.);' + #10 +
'    int cellId=int(floor(station/62.)); float local=mod(station,62.);' + #10 +
'    vec3 contract=rp_stoneKey(ivec2(cellId,0),materialSeed);' + #10 +
'    // Transverse paver joint, slightly skew to the road. Sample the two' + #10 +
'    // adjacent mixes symmetrically, including where a cache page ends.' + #10 +
'    float joint=local-8.-45.*contract.x;' + #10 +
'    float aa=clamp(footprint,.006,.22);' + #10 +
'    float apron=.25+.39*wear;' + #10 +
'    if(abs(joint)<1.50){' + #10 +
'        float t=clamp(p.y/max(road.x,.5),-.5,.5);' + #10 +
'        joint+=t*(contract.y-.5)*.51;' + #10 +
'        joint+=(rp_noise(vec2(p.y*8.5,contract.z*80.)+salt)-.5)*.074;' + #10 +
'    }' + #10 +
'    int nearId=cellId-(joint<0. ? 1 : 0);' + #10 +
'    vec3 mixKey=rp_stoneKey(ivec2(nearId,1),materialSeed);' + #10 +
'    float grade=rp_mixGrade(mixKey.x);' + #10 +
'    if(abs(joint)<apron+aa){' + #10 +
'        vec3 other=rp_stoneKey(ivec2(nearId+(joint<0. ? 1 : -1),1),materialSeed);' + #10 +
'        float edge=.43*smoothstep(-aa,aa,abs(joint))+' + #10 +
'                   .57*smoothstep(-apron-aa,apron+aa,abs(joint));' + #10 +
'        grade=mix(rp_mixGrade(other.x),grade,edge);' + #10 +
'        mixKey.yz=mix(other.yz,mixKey.yz,edge);' + #10 +
'    }' + #10 +
'    grade=mix(.47,grade,.40+.32*wear);' + #10 +
'    // One optional, road-aligned relaying pass. The free margins and length' + #10 +
'    // vary; most of the roadway stays uninterrupted between interventions.' + #10 +
'    float block=floor(station/29.);' + #10 +
'    int strip=int(floor((p.y+road.x*.5)/6.5));' + #10 +
'    vec3 pass=rp_stoneKey(ivec2(int(block),strip),materialSeed^0x7438a42bu);' + #10 +
'    float age=.35+.48*mixKey.y;' + #10 +
'    float seam=0., repaired=0.;' + #10 +
'    if(pass.x<(.38+.54*wear)*(1.-.44*lightUse) && condition!=1.) {' + #10 +
'        vec3 cut=rp_stoneKey(ivec2(int(block),strip),materialSeed^0xf13632b1u);' + #10 +
'        float section=min(road.x,6.5);' + #10 +
'        float fullWidth=mix(.85,section*.87,cut.z);' + #10 +
'        float lateral=mod(p.y+road.x*.5,6.5);' + #10 +
'        float start=.05+max(0.,section-fullWidth-.10)*cut.y;' + #10 +
'        float lengthM=3.+18.*pass.y;' + #10 +
'        float from=(27.8-lengthM)*pass.z+.4;' + #10 +
'        vec2 outside=abs(vec2(mod(station,29.)-from-.5*lengthM,lateral-start-.5*fullWidth))' + #10 +
'            -.5*vec2(lengthM,fullWidth);' + #10 +
'        float chip=rp_noise(p*7.3+salt);' + #10 +
'        float edge=max(outside.x,outside.y)+(chip-.5)*.048;' + #10 +
'        float coverage=1.-smoothstep(-aa,aa,edge);' + #10 +
'        float patchGrade=cut.x<.55 ? .135 : cut.x<.79 ? .43 : .855;' + #10 +
'        grade=mix(grade,patchGrade,coverage);' + #10 +
'        seam=rp_smoothCover(edge,.009+.008*pass.y,aa)*(.25+.75*chip)*(.52+.48*cut.y);' + #10 +
'        repaired=coverage*step(.62,cut.x);' + #10 +
'    }' + #10 +
'    float tone=mix(.208,.324,grade)+.008*(mixKey.z-.5);' + #10 +
'    float rough=mix(.748,.918,grade);' + #10 +
'    float height=-seam*.0018, cavity=seam*.10, repair=repaired;' + #10 +
'    heightGradient=vec2(0.);' + #10 +
'    tone-=.026*seam;' + #10 +
'    // Polished wheel paths follow the centres of the paving lanes. Both' + #10 +
'    // roughness and wear reset on a repair and fade outside its road width.' + #10 +
'    float laneCount=road.z>.5 ? road.z : max(1.,floor(road.x/3.25+.5));' + #10 +
'    float laneWidth=max(.01,road.x/laneCount);' + #10 +
'    float wheel=abs(mod(p.y+road.x*.5,laneWidth)-.5*laneWidth)-min(.74,.26*laneWidth);' + #10 +
'    float tracks=step(.5,road.z)*(1.-smoothstep(.055,.24+aa,abs(wheel)))*wear*(1.-repaired);' + #10 +
'    tone-=.009*tracks;rough-=.058*tracks;' + #10 +
'    float stripJoint=rp_smoothCover(joint,.013,aa)*(.31+.43*contract.z)*(1.-repaired);' + #10 +
'    tone-=.026*stripJoint;rough+=.016*stripJoint;' + #10 +
'    height-=.0013*stripJoint;cavity=max(cavity,.095*stripJoint);' + #10 +
'    // One bounded, jittered feature per 6-meter cell. Inspect neighbours so' + #10 +
'    // features continue through cell/page boundaries; no repeated tile motif.' + #10 +
'    vec2 cell=floor(p/6.0);' + #10 +
'    for (int y=-1; y<=1; ++y) for (int x=-1; x<=1; ++x) {' + #10 +
'        vec2 c=cell+vec2(float(x),float(y));' + #10 +
'        // No feature reaches farther than 3.1 m beyond its source cell.' + #10 +
'        // This bound is independent of page orientation and supersampling.' + #10 +
'        vec2 outsideCell=abs(p-(c+.5)*6.)-3.;' + #10 +
'        if(max(outsideCell.x,outsideCell.y)>3.1+footprint)continue;' + #10 +
'        float h=rp_hash(c+salt), h2=rp_hash(c+salt+19.7);' + #10 +
'        vec2 center=(c+0.2+0.6*vec2(h2,rp_hash(c+salt+71.1)))*6.0;' + #10 +
'        // Fractures may start anywhere in a cell, including its boundaries:' + #10 +
'        // a restricted jitter would leave a clean strip around the road axis.' + #10 +
'        if (h>=damage.x) center=(c+vec2(h2,rp_hash(c+salt+71.1)))*6.0;' + #10 +
'        vec2 q=p-center;' + #10 +
'        // Sparse patches, with their size and orientation fixed in meters.' + #10 +
'        if (h < damage.x) {' + #10 +
'            vec2 halfSize=vec2(.4+1.65*h2,.25+.72*rp_hash(c+salt+5.2));' + #10 +
'            vec2 box=abs(q)-halfSize;' + #10 +
'            if(max(box.x,box.y)>.071+footprint)continue;' + #10 +
'            float chip=rp_noise(p*10.7+salt);' + #10 +
'            float edge=max(box.x,box.y)+(chip-.5)*.046;' + #10 +
'            vec2 eg=box.x>box.y ? vec2(sign(q.x),0) : vec2(0,sign(q.y));' + #10 +
'            float t=clamp((edge+footprint)/(2.0*footprint+0.015),0.0,1.0);' + #10 +
'            float cover=1.0-t*t*(3.0-2.0*t);' + #10 +
'            float seal=.18+.74*smoothstep(.22,.78,chip);' + #10 +
'            float seam=rp_smoothCover(edge,.008+.012*chip,footprint)*seal;' + #10 +
'            float bevel=0.025+footprint;' + #10 +
'            float ht=clamp((edge+bevel)/(2.0*bevel),0.0,1.0);' + #10 +
'            float raised=1.0-ht*ht*(3.0-2.0*ht);' + #10 +
'            vec2 raisedGradient=-6.0*ht*(1.0-ht)/(2.0*bevel)*eg;' + #10 +
'            vec3 joint=rp_cavityGradient(edge,0.045,footprint,eg,vec2(0));' + #10 +
'            float patchTone=.196+.054*h2;' + #10 +
'            tone=mix(tone,patchTone,cover);' + #10 +
'            tone-=seam*0.033;' + #10 +
'            // Denser repair asphalt has a broader sheen, varied per patch.' + #10 +
'            rough=mix(rough,0.72+0.04*h2,cover);' + #10 +
'            height+=(raised*(0.002+0.002*h2)-joint.x*0.0018)*damage.w;' + #10 +
'            heightGradient+=(raisedGradient*(0.002+0.002*h2)-joint.yz*0.0018)*damage.w;' + #10 +
'            cavity=max(cavity,joint.x*.24*seal);' + #10 +
'            // Alternate old repaired/repainted and newer unpainted repairs.' + #10 +
'            repair=max(repair,cover*step(0.11,h));' + #10 +
'        } else {' + #10 +
'            // Reject distant cells before looking up lane bounds. The main' + #10 +
'            // line and its branches fit inside this metric radius.' + #10 +
'            if (max(abs(q.x),abs(q.y))>3.1+footprint) continue;' + #10 +
'            vec3 distribution=rp_crackDistribution(center,c+salt,road);' + #10 +
'            if ((h-damage.x)/(1.0-damage.x)>=distribution.z*damage.y) continue;' + #10 +
'            vec2 dir=distribution.xy;' + #10 +
'            vec2 side=vec2(-dir.y,dir.x);' + #10 +
'            float len=0.6+1.45*rp_hash(c+salt+3.1);' + #10 +
'            vec4 crackGradient;' + #10 +
'            vec2 crack=rp_fracture(vec2(dot(q,dir),dot(q,side)),len,(0.009+0.020*h2)*damage.z,c+salt,footprint,crackGradient);' + #10 +
'            tone-=crack.x*0.13+crack.y*0.025;' + #10 +
'            height-=(crack.x*(0.012+0.010*age)+crack.y*0.003)*damage.w;' + #10 +
'            vec2 slope=crackGradient.xy*(0.012+0.010*age)+crackGradient.zw*0.003;' + #10 +
'            heightGradient-=(dir*slope.x+side*slope.y)*damage.w;' + #10 +
'            cavity=max(cavity,crack.x*0.65+crack.y*0.10);' + #10 +
'        }' + #10 +
'    }' + #10 +
'    vec3 tint=mix(vec3(.981,.994,1.014),vec3(1.032,1.009,.979),grade);' + #10 +
'    colorRough=vec4(vec3(clamp(tone,.12,.5))*tint,rough);' + #10 +
'    relief=vec3(height,cavity,repair);' + #10 +
'}' + #10 +
'// Poured road concrete: cement paste, slab joints and occasional fractures.' + #10 +
'// The page, direct fallback and close detail share these metric features.' + #10 +
'void rp_concreteGradient(vec2 p, float seed, float footprint, vec3 road, float condition,' + #10 +
'                         out vec4 colorRough, out vec3 relief, out vec2 heightGradient) {' + #10 +
'    uint keySeed=uint(seed)^0x53a9b4d1u;' + #10 +
'    vec3 roadKey=rp_stoneKey(ivec2(0),keySeed);' + #10 +
'    // Short, hand-laid walking slabs. The motor-lane count is identical' + #10 +
'    // in the cached page and the analytic close-up path.' + #10 +
'    bool path=road.z<.5 && road.x<=4.;' + #10 +
'    float pitch=path ? .96+.53*roadKey.x : 4.1+1.1*roadKey.x;' + #10 +
'    float phase=roadKey.y*pitch;' + #10 +
'    float span=path ? 1.74 : 3.5;' + #10 +
'    float panels=max(1.0,floor(road.x/span+0.5)), panelWidth=road.x/panels;' + #10 +
'    vec2 grid=vec2((p.x+phase)/pitch,(p.y+road.x*0.5)/panelWidth);' + #10 +
'    ivec2 slab=ivec2(floor(grid));' + #10 +
'    vec3 key=rp_stoneKey(slab,keySeed);' + #10 +
'    vec3 mottle=rp_gritGradient(p*0.21,keySeed^0x713e85a9u);' + #10 +
'    vec3 stain=rp_gritGradient(p*vec2(0.62,0.39),keySeed^0x9b4750d3u);' + #10 +
'    float wear=condition<0.5 ? 0.35 : clamp((condition-1.0)*0.25,0.0,1.0);' + #10 +
'    // Small casting differences follow real slabs, not virtual-texture pages.' + #10 +
'    float slabTone=(key.y-0.5)*0.025*(1.0-smoothstep(0.15,0.8,footprint));' + #10 +
'    float tone=0.45+0.045*mottle.x+0.025*(stain.x-0.5)+slabTone;' + #10 +
'    float height=0.0012*(mottle.x-0.5);' + #10 +
'    heightGradient=0.0012*0.21*mottle.yz;' + #10 +
'    float grime=0., aggregateShade=0., chipped=0.;' + #10 +
'    if(path){' + #10 +
'        float edge=max(0.,road.x*.5-abs(p.y));' + #10 +
'        float soil=(1.-smoothstep(.035,.13+.27*stain.x,edge))*(.36+.64*mottle.x);' + #10 +
'        mat2 r=mat2(.8,.6,-.6,.8);' + #10 +
'        vec3 fleck=rp_gritGradient(r*p*8.9,keySeed^0xe06664a3u);' + #10 +
'        float fine=1.-smoothstep(.017,.090,footprint);' + #10 +
'        vec3 wash=rp_gritGradient(p*vec2(1.7,3.8),keySeed^0x9d937721u);' + #10 +
'        grime=clamp(soil+.34*smoothstep(.55,.93,wash.x+.15*(stain.x-.5)),0.,1.);' + #10 +
'        tone+=slabTone*1.38-.184-.069*grime-.015*(stain.x-.5)' + #10 +
'             +.044*(fleck.x-.5)*fine+.019*(wash.x-.5);' + #10 +
'        // Mineral colour belongs to the pour. Wash and wear cross its' + #10 +
'        // edges, based on the same road coordinates in both detail paths.' + #10 +
'        aggregateShade=((key.x-.5)*.81+.33*(stain.x-.5))*(1.-smoothstep(.10,.51,footprint));' + #10 +
'        float grit=clamp(.65*fleck.x+.35*wash.x,0.,1.);' + #10 +
'        chipped=smoothstep(.57,.84,grit)*fine;' + #10 +
'        height+=.00049*(fleck.x-.5)*fine;' + #10 +
'        heightGradient+=.00049*8.9*(fleck.yz*r)*fine;' + #10 +
'    }' + #10 +
'    float along=fract(grid.x)*pitch;' + #10 +
'    if(along>pitch*0.5) along-=pitch;' + #10 +
'    // A narrow recessed joint with a mineral lip. Avoid one blurred,' + #10 +
'    // uniform dark strip along the entire width of every pavement slab.' + #10 +
'    float gap=path ? .0055+.0016*stain.x+.005*chipped : .008;' + #10 +
'    float rim=path ? gap+.005+.013*mottle.x+.012*chipped : .035;' + #10 +
'    vec3 joint=rp_cavityGradient(along,gap,footprint,vec2(1,0),vec2(0));' + #10 +
'    float jointCover=rp_smoothCover(along,gap,footprint);' + #10 +
'    float halo=rp_smoothCover(along,rim,footprint);' + #10 +
'    // A longitudinal pour joint stays inside the road and scales with width.' + #10 +
'    if(panels>1.5) {' + #10 +
'        float boundary=clamp(floor(grid.y+0.5),1.0,panels-1.0);' + #10 +
'        float across=p.y+road.x*0.5-boundary*panelWidth;' + #10 +
'        vec3 crossJoint=rp_cavityGradient(across,0.007,footprint,vec2(0,1),vec2(0));' + #10 +
'        if(crossJoint.x>joint.x) joint=crossJoint;' + #10 +
'        jointCover=max(jointCover,rp_smoothCover(across,0.007,footprint));' + #10 +
'        halo=max(halo,rp_smoothCover(across,path ? rim : .030,footprint));' + #10 +
'    }' + #10 +
'    if(path){' + #10 +
'        float nearSlab=1.-smoothstep(.012,.065,footprint);' + #10 +
'        float bevel=max(0.,halo-jointCover)*nearSlab;' + #10 +
'        tone+=bevel*(.047+.079*chipped);' + #10 +
'        float side=(.5-abs(fract(grid.y)-.5))*panelWidth;' + #10 +
'        float breakage=smoothstep(.64,.94,key.z)*nearSlab;' + #10 +
'        float corner=abs(along)+side*(.66+.78*key.y);' + #10 +
'        float radius=.016+.045*key.x+.013*chipped;' + #10 +
'        float broken=breakage*(1.-smoothstep(radius-.004,radius+.005+footprint,corner));' + #10 +
'        jointCover=max(jointCover,broken*.74);' + #10 +
'        grime=max(grime,max(halo*(.32+.49*stain.x),broken));' + #10 +
'        tone-=.022*chipped*nearSlab;' + #10 +
'    }' + #10 +
'    tone-=0.17*jointCover+(0.016+0.020*wear+(path ? .019 : 0.))*halo;' + #10 +
'    height-=0.005*joint.x; heightGradient-=(path ? .0034 : .005)*joint.yz;' + #10 +
'    float cavity=joint.x*0.38;' + #10 +
'    float chance=condition<0.5 ? 0.075 : max(0.0,condition-1.0)*0.05;' + #10 +
'    if(key.z<chance) {' + #10 +
'        vec2 center=vec2((float(slab.x)+0.5)*pitch-phase,' + #10 +
'                         (float(slab.y)+0.5)*panelWidth-road.x*0.5);' + #10 +
'        vec2 q=p-center, dir=normalize(vec2((key.x-0.5)*0.7,1.0));' + #10 +
'        vec2 side=vec2(-dir.y,dir.x); vec4 slope;' + #10 +
'        vec2 crack=rp_fracture(vec2(dot(q,dir),dot(q,side)),' + #10 +
'            min(1.45,min(panelWidth,pitch)*0.29),0.002+0.004*wear,' + #10 +
'            key.xy*123.0,footprint,slope);' + #10 +
'        float depth=0.003+0.005*wear;' + #10 +
'        tone-=0.18*crack.x+0.015*crack.y; height-=depth*crack.x;' + #10 +
'        heightGradient-=depth*(dir*slope.x+side*slope.y);' + #10 +
'        cavity=max(cavity,crack.x*0.5);' + #10 +
'    }' + #10 +
'    colorRough=vec4(vec3(clamp(tone,0.18,0.62))*vec3(1.015,1.005,0.977),' + #10 +
'        0.89+0.035*stain.x+0.015*wear);' + #10 +
'    colorRough.rgb+=aggregateShade*vec3(.027,.008,-.017);' + #10 +
'    colorRough.rgb*=vec3(1.)-grime*vec3(.012,.058,.127);' + #10 +
'    relief=vec3(height,cavity,0);' + #10 +
'}' + #10 +
'void rp_roadGradient(vec2 p, float seed, float footprint, vec3 road,' + #10 +
'                     float condition, float concrete,' + #10 +
'                     out vec4 colorRough, out vec3 relief, out vec2 gradient) {' + #10 +
'    if(concrete>0.5) rp_concreteGradient(p,seed,footprint,road,condition,colorRough,relief,gradient);' + #10 +
'    else rp_surfaceGradient(p,seed,footprint,road,condition,colorRough,relief,gradient);' + #10 +
'}' + #10 +
'void rp_surface(vec2 p, float seed, float footprint, vec3 road, float condition,' + #10 +
'                out vec4 colorRough, out vec3 relief) {' + #10 +
'    vec2 gradient;' + #10 +
'    rp_surfaceGradient(p,seed,footprint,road,condition,colorRough,relief,gradient);' + #10 +
'}' + #10 +
'// Normal in the original road UV frame: X across road, Y along road.' + #10 +
'vec2 rp_gradientNormal(vec2 gradient) {' + #10 +
'    return normalize(vec3(-gradient.yx,1.0)).xy;' + #10 +
'}' + #10 +
'// Exact average of a repeated dash over the longitudinal pixel footprint.' + #10 +
'float rp_dashIntegral(float s, float period, float dash) {' + #10 +
'    return floor(s/period)*dash+min(mod(s,period),dash);' + #10 +
'}' + #10 +
'float rp_dash(float s, float footprint) {' + #10 +
'    float a=max(footprint,0.005);' + #10 +
'    return clamp((rp_dashIntegral(s+a,9.0,3.0)-rp_dashIntegral(s-a,9.0,3.0))/(2.0*a),0.0,1.0);' + #10 +
'}' + #10 +
'// UV in metres follows the developed profile, from the asphalt over' + #10 +
'// the rounded front to the back. No stretching of grain on the steep face.' + #10 +
'// Surface distance follows ROAD_CURB_OFFSETS and ROAD_CURB_LIFTS.' + #10 +
'// Round only the shading around each real bend in the six-row cross section.' + #10 +
'float rp_curbRound(float offset,float run) {' + #10 +
'    return smoothstep(-run,run,offset)-step(0.,offset);' + #10 +
'}' + #10 +
'void rp_curb(vec2 p, vec2 footprint, out vec4 colorRough, out vec4 normalData) {' + #10 +
'    float pixel=max(footprint.x,footprint.y);' + #10 +
'    float fine=1.-smoothstep(.004,.023,pixel);' + #10 +
'    float coarse=rp_noise(p*vec2(1.6,3.8));' + #10 +
'    float stain=rp_noise(p*vec2(5.,9.)+vec2(8.,13.));' + #10 +
'    float grain=0.,pit=0.,lime=0.,pebble=0.;' + #10 +
'    vec2 slope=vec2(0.);' + #10 +
'    if(fine>.001){' + #10 +
'        // 17 mm aggregate, smaller sand and pores. Keep the gradient in' + #10 +
'        // developed coordinates so it follows the block around both lips.' + #10 +
'        vec3 rock=rp_gritGradient(mat2(.8,.6,-.6,.8)*p*59.,0x1850aa17u);' + #10 +
'        vec3 sand=rp_gritGradient(p*211.,0x53d43c81u);' + #10 +
'        float micro=1.-smoothstep(.0012,.006,pixel);' + #10 +
'        vec3 grit=rp_gritGradient(mat2(.6,-.8,.8,.6)*p*442.,0x6d07a34bu);' + #10 +
'        grain=(rock.x-.5)*fine;' + #10 +
'        lime=(grit.x-.5)*micro;' + #10 +
'        pebble=(sand.x-.5)*micro;' + #10 +
'        pit=smoothstep(.71,.95,sand.x+.20*grain)*micro;' + #10 +
'        slope=mat2(.8,-.6,.6,.8)*rock.yz*(-.060*fine);' + #10 +
'        slope+=micro*(sand.yz*(.026+.118*pit)-mat2(.6,.8,-.8,.6)*grit.yz*.041);' + #10 +
'    }' + #10 +
'    // Shared mortar, interrupted by fractured corners and small chips.' + #10 +
'    float key=floor(p.x+.5);' + #10 +
'    float r=rp_hash(vec2(mod(key,1024.),39.));' + #10 +
'    float j=p.x-key+(r-.5)*.093+(stain-.5)*.004+grain*.0021;' + #10 +
'    float aa=max(.0006,footprint.x);' + #10 +
'    float chip=max(0.,.42*pit+grain+.46*pebble);' + #10 +
'    float joint=rp_cover(j,.002+.0028*r+.004*chip,aa);' + #10 +
'    float lip=rp_cover(j,.008+.005*r+.011*chip,aa);' + #10 +
'    float block=rp_hash(vec2(mod(key-step(j,0.),1024.),17.));' + #10 +
'    float foot=1.-smoothstep(.0,.069+.105*stain,p.y);' + #10 +
'    float back=smoothstep(.358+.031*stain,.510,p.y);' + #10 +
'    float weather=max(foot,back)*(.55+.45*coarse);' + #10 +
'    float salt=(stain-.5)*.086+(coarse-.5)*.081+(block-.5)*.096;' + #10 +
'    float wear=1.-smoothstep(.002,.021,min(abs(p.y-.148),abs(p.y-.36446)));' + #10 +
'    vec3 concrete=vec3(.409,.396,.375)+salt+.117*grain+.122*lime+.126*pebble-.190*pit;' + #10 +
'    // Local spalls interrupt the exposed lip. Their eroded interior' + #10 +
'    // remains darker, the remaining rounded aggregate catches sunlight.' + #10 +
'    float edge=1.-smoothstep(.003,.019+.009*stain,min(abs(p.y-.151),abs(p.y-.36446)));' + #10 +
'    float spall=edge*fine*smoothstep(.56,.90,stain+.58*grain+.32*lip+.14*pebble);' + #10 +
'    concrete+=vec3(.028,.023,.014)*wear*(1.-spall);' + #10 +
'    concrete+=vec3(-.129,-.136,-.139)*spall+vec3(.062)*spall*pebble;' + #10 +
'    slope+=spall*vec2(.31*grain+.15*pebble,.22*(stain-.52)-.12*pit);' + #10 +
'    concrete*=mix(vec3(1.),vec3(.49,.446,.383),weather);' + #10 +
'    float moss=smoothstep(.47,.92,weather+.31*grain+.39*pebble+lip*.22);' + #10 +
'    concrete*=1.-vec3(.20,.13,.29)*moss;' + #10 +
'    concrete*=1.-.41*joint-.16*lip;' + #10 +
'    colorRough=vec4(clamp(concrete,.054,.78),.872+.065*stain-.075*weather);' + #10 +
'    float roll=.51*rp_curbRound(p.y-.12060,.010)+.48*rp_curbRound(p.y-.15001,.008);' + #10 +
'    roll+=.48*rp_curbRound(p.y-.16343,.007)+1.30*rp_curbRound(p.y-.36446,.012+chip*.005);' + #10 +
'    slope+=vec2(-.268*sign(j)*(lip-joint),roll)*fine;' + #10 +
'    normalData=vec4(.5+.5*clamp(slope,vec2(-.79),vec2(.79)),1.-.30*weather-.37*joint-.16*pit,0.);' + #10 +
'}' + #10 +
'void rp_finish(vec2 p, float width, vec4 style, vec2 footprint, vec4 lane, vec2 median,' + #10 +
'               inout vec4 colorRough, inout vec4 normalData) {' + #10 +
'    float seed=style.w;' + #10 +
'    vec2 salt=vec2(mod(seed,251.0),floor(seed/251.0));' + #10 +
'#ifdef RZ_MOBILE_GROUND' + #10 +
'    float marked=mod(style.z,2.);' + #10 +
'    float lateral=p.y+width*.5;' + #10 +
'    float px=max(footprint.x,footprint.y);' + #10 +
'    // Filter the aggregate in road metres. The page carries the broad repairs.' + #10 +
'    float grain=(rp_noise(p*16.+salt)-.5)*.043*(1.-smoothstep(.019,.087,px));' + #10 +
'    if(px<.023)grain+=(rp_noise(p*54.+salt)-.5)*.091*(1.-smoothstep(.004,.023,px));' + #10 +
'    colorRough.rgb+=grain;' + #10 +
'    if(rp_motorLanes(style)>.5){' + #10 +
'        float w=lane.y-lane.x;' + #10 +
'        float d=abs(abs(lateral-(lane.x+lane.y)*.5)-min(.78,w*.22));' + #10 +
'        float pressure=(1.-smoothstep(.04,.37,d))*(1.-smoothstep(.08,.51,px));' + #10 +
'        colorRough.rgb*=1.-pressure*(.04+grain);' + #10 +
'    }' + #10 +
'#else' + #10 +
'    // Millimeter detail is evaluated at its own metric scale and filtered out' + #10 +
'    // smoothly once smaller than a pixel, independently of the page mip.' + #10 +
'    // style.z: marking + 2*grain + 16*condition + 128*concrete + 256*edge-only.' + #10 +
'    // including the direct fallback, so pages never acquire a different grain.' + #10 +
'    bool concrete=mod(style.z,256.0)>=128.0;' + #10 +
'    bool slab=concrete && floor(mod(style.z,16.)*.5)==5.;' + #10 +
'    vec4 aggregate=slab ? vec4(.009,.067,.00019,.91)' + #10 +
'        : concrete ? vec4(0.016,0.062,0.00042,0.91)' + #10 +
'        : rp_grainProfile(floor(mod(style.z,16.0)*0.5));' + #10 +
'#ifdef RP_LIVE_FINISH' + #10 +
'    if(!concrete)aggregate.xyz*=vec3(1.-.15*rz_surface.x,1.-.42*rz_surface.x,1.-.20*rz_surface.x);' + #10 +
'#endif' + #10 +
'    float exposed=0.5;' + #10 +
'    if(!concrete) {' + #10 +
'        // The cached roughness also describes aggregate exposure: fresh' + #10 +
'        // binder/repairs fill the gaps, weathered stretches expose the chips.' + #10 +
'        // Keep stone coordinates fixed, varying relief and contrast only.' + #10 +
'        exposed=clamp((colorRough.a-0.75)/0.17,0.0,1.0);' + #10 +
'        // Scan colours supply most of the grain. Keep the chips in the binder.' + #10 +
'        aggregate.y*=mix(.31,.52,exposed);' + #10 +
'        aggregate.z*=mix(.28,.48,exposed);' + #10 +
'    }' + #10 +
'    float marked=mod(style.z,2.0);' + #10 +
'    // Sand in the paste and the marks of the finishing broom bridge the' + #10 +
'    // gap between centimetre gravel and the much larger individual slabs.' + #10 +
'    // These are applied after page lookup in both sampling paths.' + #10 +
'    if(slab){' + #10 +
'        float px=max(footprint.x,footprint.y);' + #10 +
'        if(px<.051){' + #10 +
'            mat2 rot=mat2(.96,-.28,.28,.96);' + #10 +
'            vec3 sand=rp_gritGradient(rot*p*32.,uint(seed)^0x4ab10559u);' + #10 +
'            float fade=1.-smoothstep(.007,.051,px);' + #10 +
'            vec2 slope=(sand.yz*rot)*.005;' + #10 +
'            float micro=.031*(sand.x-.5);' + #10 +
'            if(px<.018){' + #10 +
'                float nearFade=1.-smoothstep(.002,.018,px);' + #10 +
'                vec3 rake=rp_gritGradient(vec2(115.,14.)*p,uint(seed)^0x83a10e3bu);' + #10 +
'                vec3 grit=rp_gritGradient(rot*p*83.,uint(seed)^0x2ad6231du);' + #10 +
'                micro+=nearFade*(.016*(rake.x-.5)+.049*(grit.x-.5));' + #10 +
'                slope+=nearFade*(vec2(.014,.002)*rake.yz+.012*(grit.yz*rot));' + #10 +
'            }' + #10 +
'            colorRough.rgb+=micro*fade;' + #10 +
'            normalData.xy=clamp(normalData.xy-slope.yx*(.5*fade),vec2(.001),vec2(.999));' + #10 +
'        }' + #10 +
'    }' + #10 +
'    float grainFade=1.0-smoothstep(0.45,2.0,' + #10 +
'        max(footprint.x,footprint.y)/aggregate.x);' + #10 +
'    if(!concrete) colorRough.a=clamp(colorRough.a+(aggregate.w-0.88),0.55,0.99);' + #10 +
'    if (grainFade>0.001) {' + #10 +
'        float fineFade=1.0-smoothstep(0.35,1.4,' + #10 +
'            max(footprint.x,footprint.y)/(aggregate.x*0.35));' + #10 +
'        vec3 grit=vec3(0.5,0,0);' + #10 +
'        if (fineFade>0.001) {' + #10 +
'            grit=rp_gritGradient(p/(aggregate.x*0.35),uint(seed)^0x68bc21ebu);' + #10 +
'            grit=mix(vec3(0.5,0,0),grit,fineFade);' + #10 +
'        }' + #10 +
'        vec3 stoneTint;' + #10 +
'        vec4 grain=rp_aggregate(p/aggregate.x,uint(seed),' + #10 +
'            max(footprint.x,footprint.y)/aggregate.x,grit,slab ? .27 : (concrete ? -1.0 : exposed),stoneTint);' + #10 +
'        // The smaller aggregate also breaks up the faces of larger stones.' + #10 +
'        vec2 slope=grain.yz*0.80+grit.yz*(0.65/0.35);' + #10 +
'        colorRough.rgb+=((grain.w*0.95+(grit.x-0.5)*0.40)*aggregate.y+stoneTint*(concrete ? 0.3 : .28))*grainFade;' + #10 +
'        colorRough.a=clamp(colorRough.a+(0.5-grain.x)*0.10*grainFade,0.55,0.99);' + #10 +
'        // Texture tangent X is across the road, Y along; p is along/across.' + #10 +
'        vec2 microSlope=-slope.yx*(aggregate.z/aggregate.x);' + #10 +
'        normalData.xy=clamp(normalData.xy+microSlope*0.5*grainFade,vec2(0.001),vec2(0.999));' + #10 +
'        if(slab){' + #10 +
'            // Isolated air entrainment bubbles. The shaded rim and the cavity' + #10 +
'            // share the same subpixel footprint. Avoid a lattice of ink blots.' + #10 +
'            vec2 cell=mat2(.8,.6,-.6,.8)*p*77.;' + #10 +
'            vec3 rnd=rp_stoneKey(ivec2(floor(cell)),uint(seed)^0x34f792b7u);' + #10 +
'            vec2 q=fract(cell)-(.178+.644*rnd.xy);' + #10 +
'            float aa=max(.043,77.*max(footprint.x,footprint.y));' + #10 +
'            float radius=.037+.116*rnd.z*rnd.z;' + #10 +
'            float depth=(1.-smoothstep(radius-aa,radius+aa,length(q)))' + #10 +
'                       *min(1.,radius*radius/(aa*aa));' + #10 +
'            vec2 g=(q*mat2(.8,.6,-.6,.8))/radius;' + #10 +
'            colorRough.rgb-=depth*.111*grainFade;' + #10 +
'            normalData.xy=clamp(normalData.xy-g.yx*(depth*.177*grainFade),vec2(.001),vec2(.999));' + #10 +
'            normalData.z*=1.-depth*.135*grainFade;' + #10 +
'        }else if(concrete) {' + #10 +
'            // Sparse pinholes in the cement paste, with analytic bowl normals.' + #10 +
'            float t=clamp((grit.x-0.64)/0.27,0.0,1.0), pore=t*t*(3.0-2.0*t);' + #10 +
'            vec2 poreSlope=grit.zy*(6.0*t*(1.0-t)/0.27)*(0.00055/(aggregate.x*0.35));' + #10 +
'            colorRough.rgb-=pore*0.085*grainFade;' + #10 +
'            normalData.xy=clamp(normalData.xy+poreSlope*0.5*grainFade,vec2(0.001),vec2(0.999));' + #10 +
'            normalData.z*=1.0-pore*0.12*grainFade;' + #10 +
'        }' + #10 +
'    }' + #10 +
'    float lateral=p.y+width*0.5;' + #10 +
'    float dirt=rp_tireDirt(p,width,style,footprint,lane)*mix(.43,1.,marked);' + #10 +
'    colorRough.rgb*=1.0-dirt;' + #10 +
'    // Wheel polishing follows the existing irregular tyre accumulation.' + #10 +
'    colorRough.a=clamp(colorRough.a-dirt*1.6,0.55,0.99);' + #10 +
'#endif' + #10 +
'    if ((marked>0.5 || median.y>.001) && width>=3.0) {' + #10 +
'        if(style.z>=256.0) lane=vec4(0.12,width-0.12,2.0,2.0);' + #10 +
'        float pattern=rp_dash(p.x+mod(seed,9.0),footprint.x);' + #10 +
'        float left=rp_cover(lateral-lane.x,0.06,footprint.y)*(lane.z>1.5 ? 1.0 : pattern);' + #10 +
'        float right=rp_cover(lateral-lane.y,0.06,footprint.y)*(lane.w>1.5 ? 1.0 : pattern);' + #10 +
'        if(median.y>.001){' + #10 +
'            // A shared divider is evaluated on both halves of the asphalt' + #10 +
'            // union. Filter each stripe independently at a grazing angle.' + #10 +
'            if(marked<.5){left=0.; right=0.;}' + #10 +
'            float d=median.x;' + #10 +
'            float pair=rp_cover(d-.15,.068,footprint.y)+rp_cover(d+.15,.068,footprint.y);' + #10 +
'            if(lane.x<1.)left*=1.-median.y;' + #10 +
'            left=max(left,min(1.,pair)*median.y);' + #10 +
'        }' + #10 +
'        float line=max(left,right);' + #10 +
'        // Abrasion follows the binder and the paint edge. Filter chips once' + #10 +
'        // the tyre-height camera can no longer resolve individual flakes.' + #10 +
'#ifdef RZ_MOBILE_GROUND' + #10 +
'        float wear=clamp(.827+1.66*grain,.62,.97);' + #10 +
'#else' + #10 +
'        float wear=.78+.155*rp_noise(p*vec2(1.7,4.1)+salt);' + #10 +
'        if(line>.001 && max(footprint.x,footprint.y)<.045){' + #10 +
'            float fine=1.-smoothstep(.004,.045,max(footprint.x,footprint.y));' + #10 +
'            float chips=rp_noise(p*vec2(48.,84.)+salt);' + #10 +
'            float flake=rp_gritGradient(p*208.,uint(seed)^0x83651fe1u).x;' + #10 +
'            chips+=(flake-.54)*.59*(1.-smoothstep(.001,.007,max(footprint.x,footprint.y)));' + #10 +
'            float rim=smoothstep(.03,.062,min(abs(lateral-lane.x),abs(lateral-lane.y)));' + #10 +
'            float fade=smoothstep(.16,.455,chips+.105*wear-.18*rim);' + #10 +
'            wear*=1.-fine*(1.-fade)*.83;' + #10 +
'        }' + #10 +
'#endif' + #10 +
'        line *= wear*(1.0-normalData.w);' + #10 +
'        colorRough.rgb=mix(colorRough.rgb,vec3(0.647,0.633,0.591),line);' + #10 +
'        colorRough.a=mix(colorRough.a,0.72,line);' + #10 +
'        normalData.xy=mix(normalData.xy,vec2(0.5),line*0.28);' + #10 +
'    }' + #10 +
'}' + #10 +
'' + #10 +
'// Fragment-only edging for footway ribbons. All dimensions are meters.' + #10 +
'// Returns coverage, transverse normal slope and contact occlusion.' + #10 +
'vec3 rp_sidewalkCurb(float along, float edge, vec2 footprint, out vec3 concrete) {' + #10 +
'    float aa=max(footprint.y,0.001);' + #10 +
'    float band=1.-smoothstep(.099-aa,.099+aa,edge);' + #10 +
'    if(band<=0.){concrete=vec3(0.);return vec3(0.,0.,1.);}' + #10 +
'    float pixel=max(aa,footprint.x);' + #10 +
'    vec2 p=vec2(along,edge);' + #10 +
'    float weather=rp_noise(p*vec2(2.9,8.3)+vec2(6.7,1.3));' + #10 +
'    float seam=fract(along+.5)-.5;' + #10 +
'    float joint=rp_cover(seam,.005+.004*weather,max(footprint.x,.001));' + #10 +
'    float bevel=1.-smoothstep(.011-aa,.024+aa,edge);' + #10 +
'    float inner=smoothstep(.072-aa,.092+aa,edge);' + #10 +
'    float detail=1.-smoothstep(.022,.115,pixel);' + #10 +
'    float grit=0.;' + #10 +
'    if(pixel<.024)grit=(rp_gritGradient(p*81.,0x13c82b7bu).x-.5)*(1.-smoothstep(.004,.024,pixel));' + #10 +
'    float pourTone=rp_hash(vec2(floor(along),19.6))-.5;' + #10 +
'    float tone=.258+.051*(weather-.5)+.092*grit+.065*pourTone*detail;' + #10 +
'    concrete=vec3(1.,.979,.924)*tone*(1.-.49*joint-.16*inner-.26*bevel);' + #10 +
'    float slope=(-.78*bevel+.29*inner+grit*.13)*detail;' + #10 +
'    return vec3(band,slope,1.-.30*joint-.24*inner-.25*bevel);' + #10 +
'}' + #10

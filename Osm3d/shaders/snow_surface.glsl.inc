{ Generated from snow_surface.glsl by tools/embed_building_shaders.py. }
  '// Positions are in metres on a 4096 m torus. The pixel footprint comes from' + #10 +
  '// unwrapped coordinates, so material and tile boundaries do not disturb LOD.' + #10 +
  'uint snowSeed(vec2 cell, uint mask) {' + #10 +
  '    uvec2 i = uvec2(ivec2(cell)) & uvec2(mask);' + #10 +
  '    uint h = i.x * 0x9e3779b9u ^ i.y * 0x85ebca6bu;' + #10 +
  '    h ^= h >> 16u; h *= 0x7feb352du; h ^= h >> 15u; h *= 0x846ca68bu;' + #10 +
  '    return h ^ (h >> 16u);' + #10 +
  '}' + #10 +
  'vec2 snowRandom(uint seed) {' + #10 +
  '    return vec2(float(seed & 65535u), float(seed >> 16u)) / 65536.0;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Smooth noise and its analytic gradient in lattice coordinates. Wrap the' + #10 +
  '// four corner identities, so adjacent tiles evaluate the same surface.' + #10 +
  'vec3 snowNoise(vec2 p, uint mask) {' + #10 +
  '    vec2 c=floor(p), f=fract(p);' + #10 +
  '    vec2 u=f*f*(3.0-2.0*f), du=6.0*f*(1.0-f);' + #10 +
  '    vec4 v=vec4(float(snowSeed(c,mask)&65535u),' + #10 +
  '                float(snowSeed(c+vec2(1,0),mask)&65535u),' + #10 +
  '                float(snowSeed(c+vec2(0,1),mask)&65535u),' + #10 +
  '                float(snowSeed(c+vec2(1,1),mask)&65535u))*(2.0/65535.0)-1.0;' + #10 +
  '    vec2 rows=mix(v.xz,v.yw,u.x);' + #10 +
  '    return vec3(mix(rows.x,rows.y,u.y),du.x*mix(v.y-v.x,v.w-v.z,u.y),du.y*(rows.y-rows.x));' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Broad accumulation controls both the colour and the strength of the wind' + #10 +
  '// ridges. YZ is its gradient in world metres, also used to bend the ridges.' + #10 +
  'vec3 snowDriftField(vec2 p) {' + #10 +
  '    p=mod(p,4096.0);' + #10 +
  '    vec2 q=vec2(p.x+.5*p.y,p.y-.5*p.x)/32.0;' + #10 +
  '    vec3 n=snowNoise(q,63u);' + #10 +
  '    return vec3(n.x,(n.y-.5*n.z)/32.0,(.5*n.y+n.z)/32.0);' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec2 snowWindSlope(vec2 p, vec3 drift, float pixel) {' + #10 +
  '    p=mod(p,4096.0);' + #10 +
  '    vec3 bend=snowNoise(p/8.0+vec2(31,17),511u);' + #10 +
  '    vec2 bendSlope=bend.yz/8.0;' + #10 +
  '    vec2 u=vec2(.75,.25), v=vec2(-.125,.25);' + #10 +
  '    vec2 q=vec2(dot(p,u)+2.8*bend.x+5.2*drift.x,dot(p,v)+1.4*drift.x);' + #10 +
  '    vec3 ridge=snowNoise(q,511u);' + #10 +
  '    vec2 slope=ridge.y*(u+2.8*bendSlope+5.2*drift.yz)+ridge.z*(v+1.4*drift.yz);' + #10 +
  '    slope=(.093+.044*drift.x)*slope+.044*ridge.x*drift.yz;' + #10 +
  '    float fine=1.0-smoothstep(.055,.20,pixel);' + #10 +
  '    if (fine>0.0) {' + #10 +
  '        vec2 a=vec2(-.5,1.75), b=vec2(.5,.25);' + #10 +
  '        vec3 grain=snowNoise(vec2(dot(p,a)+1.7*bend.x,dot(p,b)+drift.x)+vec2(9,47),1023u);' + #10 +
  '        slope+=.040*fine*(grain.y*(a+1.7*bendSlope)+grain.z*(b+drift.yz));' + #10 +
  '    }' + #10 +
  '    return slope;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Each occupied 16 m patch contains a short, gently turning trail. The' + #10 +
  '// longest stride and its footprint fit inside the patch even at the edge.' + #10 +
  'vec3 snowHollow(vec2 p) {' + #10 +
  '    vec2 cell=p/16.0;' + #10 +
  '    uint seed=snowSeed(floor(cell),255u);' + #10 +
  '    vec2 trail=snowRandom(seed);' + #10 +
  '    if (trail.x>.48) return vec3(0.0);' + #10 +
  '' + #10 +
  '    vec2 placement=snowRandom(seed*747796405u+2891336453u);' + #10 +
  '    vec2 delta=(fract(cell)-.5)*16.0-(placement-.5)*4.0;' + #10 +
  '    float angle=6.2831853*trail.y;' + #10 +
  '    vec2 along=vec2(cos(angle),sin(angle)), across=vec2(-along.y,along.x);' + #10 +
  '    vec2 path=vec2(dot(delta,across),dot(delta,along));' + #10 +
  '    if (abs(path.x)>1.35) return vec3(0.0);' + #10 +
  '    vec2 gait=snowRandom(seed*1664525u+1013904223u);' + #10 +
  '    float stride=.67+.36*gait.x;' + #10 +
  '    float halfCount=2.0+floor(4.0*gait.y);' + #10 +
  '    float i=floor(path.y/stride+.5);' + #10 +
  '    if (abs(i)>halfCount) return vec3(0.0);' + #10 +
  '' + #10 +
  '    vec2 stepNoise=snowRandom(seed^(uint(int(i)+8)*0x85ebca6bu));' + #10 +
  '    float t=i/halfCount, curve=(placement.y-.5)*1.5;' + #10 +
  '    float side=curve*t*t+(mod(i,2.0)-.5)*(.18+.12*gait.x);' + #10 +
  '    vec2 foot=path-vec2(side+(stepNoise.x-.5)*.07,i*stride+(stepNoise.y-.5)*.10);' + #10 +
  '    // Point the long axis along the local tangent. Depth and stride vary' + #10 +
  '    // slightly between impressions, while they still read as one track.' + #10 +
  '    vec2 tangent=normalize(vec2(2.0*curve*t/(halfCount*stride),1.0));' + #10 +
  '    vec2 lateral=vec2(tangent.y,-tangent.x);' + #10 +
  '    vec2 radii=vec2(.115+.045*stepNoise.x,.17+.065*stepNoise.y);' + #10 +
  '    vec2 q=vec2(dot(foot,lateral),dot(foot,tangent))/radii;' + #10 +
  '    float bowl=max(0.0,1.0-dot(q,q));' + #10 +
  '    float depth=.045+.033*stepNoise.x;' + #10 +
  '    vec2 g=4.0*depth*bowl*q/radii;' + #10 +
  '    vec2 slope=lateral*g.x+tangent*g.y;' + #10 +
  '    return vec3(across*slope.x+along*slope.y,.19*bowl*bowl);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Return the nearest point on the tapered toe in units of its local width.' + #10 +
  '// A narrow tip merges into a wider pad at the base of each print.' + #10 +
  'vec3 snowToe(vec2 p,vec2 tip,float pixel) {' + #10 +
  '    float t=clamp(dot(p,tip)/dot(tip,tip),0.0,1.0);' + #10 +
  '    float width=mix(0.009,0.0032,t)+0.45*pixel;' + #10 +
  '    return vec3((p-tip*t)/width,width);' + #10 +
  '}' + #10 +
  'vec3 snowBirdTrail(vec2 p, float pixel) {' + #10 +
  '    uint seed = snowSeed(floor(p * 0.25),1023u);' + #10 +
  '    vec2 r = snowRandom(seed);' + #10 +
  '    if (r.x > 0.43) return vec3(0.0);' + #10 +
  '    float angle = r.y * 6.2831853;' + #10 +
  '    vec2 along = vec2(cos(angle),sin(angle)), across = vec2(-along.y,along.x);' + #10 +
  '    vec2 delta = (fract(p * 0.25)-0.5)*4.0 - (snowRandom(seed ^ (seed >> 9u) ^ (seed << 7u))-0.5)*1.1;' + #10 +
  '    vec2 trail = vec2(dot(delta,across),dot(delta,along));' + #10 +
  '    if (abs(trail.x)>0.27 || abs(trail.y)>1.12) return vec3(0.0);' + #10 +
  '    float stride = 0.15 + 0.04*r.y;' + #10 +
  '    float i = floor(trail.y/stride + 0.5);' + #10 +
  '    if (abs(i)>4.0+floor(r.y*3.0)) return vec3(0.0);' + #10 +
  '    vec2 stepNoise=snowRandom(seed ^ (uint(int(i)+8)*0x85ebca6bu));' + #10 +
  '    vec2 foot=trail-vec2(0.10*sin(i*.43+angle)+(mod(i,2.0)-.5)*.060,' + #10 +
  '                         i*stride+(stepNoise.x-.5)*.035);' + #10 +
  '    if(abs(foot.x)>.072) return vec3(0.0);' + #10 +
  '    float turn=(stepNoise.y-.5)*.46+.045*cos(i*.43+angle);' + #10 +
  '    vec2 toeAxis=vec2(sin(turn),cos(turn)),sideAxis=vec2(toeAxis.y,-toeAxis.x);' + #10 +
  '    float size=.88+.27*stepNoise.x;' + #10 +
  '    foot=vec2(dot(foot,sideAxis),dot(foot,toeAxis))/size;' + #10 +
  '    vec3 d=snowToe(foot,vec2(.003,.050),pixel);' + #10 +
  '    vec3 toe=snowToe(foot,vec2(.031,.030+.006*stepNoise.y),pixel);' + #10 +
  '    if(dot(toe.xy,toe.xy)<dot(d.xy,d.xy)) d=toe;' + #10 +
  '    toe=snowToe(foot,vec2(-.028,.034),pixel);' + #10 +
  '    if(dot(toe.xy,toe.xy)<dot(d.xy,d.xy)) d=toe;' + #10 +
  '    toe=snowToe(foot,vec2(-.004,-.016),pixel);' + #10 +
  '    if(dot(toe.xy,toe.xy)<dot(d.xy,d.xy)) d=toe;' + #10 +
  '    float cut=max(0.0,1.0-dot(d.xy,d.xy));' + #10 +
  '    float gain=.008/(.008+.45*pixel);' + #10 +
  '    // Softly compacted snow in the pad surrounds the deeper toe grooves.' + #10 +
  '    vec2 pad=foot/vec2(.018,.019);' + #10 +
  '    float padBowl=max(0.0,1.0-dot(pad,pad));' + #10 +
  '    vec2 slope=4.0*(.0035+.0018*stepNoise.y)*gain*cut*d.xy/d.z' + #10 +
  '              + .004*padBowl*pad/vec2(.018,.019);' + #10 +
  '    vec2 rotated=sideAxis*slope.x+toeAxis*slope.y;' + #10 +
  '    return vec3((across*rotated.x+along*rotated.y)/size,' + #10 +
  '                gain*(.31*cut*cut+.075*padBowl*padBowl));' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec3 snowRelief(vec2 p, float pixel, float depth, bool ground, vec3 drift) {' + #10 +
  '    vec3 shape=vec3(0.0);' + #10 +
  '    float resolved = 1.0-smoothstep(0.08,0.45,pixel);' + #10 +
  '    if (resolved<=0.0) return shape;' + #10 +
  '    shape.xy=snowWindSlope(p,drift,pixel);' + #10 +
  '    if (ground && depth>0.0) {' + #10 +
  '        shape += depth*snowHollow(p);' + #10 +
  '        float tracks=1.0-smoothstep(0.008,0.035,pixel);' + #10 +
  '        if (tracks>0.0) shape += depth*tracks*snowBirdTrail(p,pixel);' + #10 +
  '    }' + #10 +
  '    return shape*resolved;' + #10 +
  '}' + #10 +
  'vec3 snowNormal(vec3 base,vec2 gradient) {' + #10 +
  '    vec3 g=vec3(gradient.x,0.0,gradient.y);' + #10 +
  '    return normalize(base - (g-base*dot(g,base)));' + #10 +
  '}' + #10 +
  '' + #10 +
  'float snowGlint(vec2 p,float pixel,vec3 n,vec3 light,vec3 view,float daylight) {' + #10 +
  '    if (daylight<=0.0 || pixel>=0.035 || dot(n,light)<=0.0) return 0.0;' + #10 +
  '    vec2 cell=p*32.0;' + #10 +
  '    uint seed=snowSeed(floor(cell),131071u);' + #10 +
  '    vec2 r=snowRandom(seed);' + #10 +
  '    if (r.x>0.42) return 0.0;' + #10 +
  '    vec2 at=fract(cell)-vec2(0.25+0.5*r.y,0.25+0.5*fract(r.x*37.3));' + #10 +
  '    float radius=0.13+min(pixel*14.0,0.34);' + #10 +
  '    float spot=max(0.0,1.0-dot(at,at)/(radius*radius));' + #10 +
  '    vec2 tilt=snowRandom(seed*747796405u+2891336453u)*2.0-1.0;' + #10 +
  '    vec3 facet=normalize(n+vec3(tilt.x,0.0,tilt.y)*1.1);' + #10 +
  '    vec3 h=light+view;' + #10 +
  '    float aligned=max(0.0,dot(facet,h)*inversesqrt(max(dot(h,h),0.0001)));' + #10 +
  '    return daylight*spot*smoothstep(0.90,0.995,aligned)*(0.13*0.13/(radius*radius))' + #10 +
  '         *(1.0-smoothstep(0.012,0.035,pixel))*smoothstep(0.0,0.25,dot(n,light));' + #10 +
  '}' + #10

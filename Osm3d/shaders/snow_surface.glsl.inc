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
  '// Uneven ground and compacted drifts remain visible after wind texture has' + #10 +
  '// faded out. The two axes span a 4096 m period, even at rotated tile edges.' + #10 +
  'vec3 snowGroundRolling(vec2 p, vec3 drift, float pixel) {' + #10 +
  '    p=mod(p,4096.);' + #10 +
  '    vec2 a=vec2(4.,-3.)/32.,b=vec2(2.,5.)/32.;' + #10 +
  '    vec2 q=vec2(dot(p,a)+1.62*drift.x,dot(p,b)-.94*drift.x);' + #10 +
  '    vec3 n=snowNoise(q+vec2(9.,51.),127u);' + #10 +
  '    vec2 g=n.y*(a+1.62*drift.yz)+n.z*(b-.94*drift.yz);' + #10 +
  '    float fade=1.-smoothstep(.72,2.50,pixel);' + #10 +
  '    float thick=.115+.072*drift.x;' + #10 +
  '    return vec3(.22*drift.yz+fade*(thick*g+.072*n.x*drift.yz),fade*n.x);' + #10 +
  '}' + #10 +
  '' + #10 +
  'vec2 snowWindSlope(vec2 p, vec3 drift, float pixel) {' + #10 +
  '    p=mod(p,4096.);' + #10 +
  '    // Let roughness change over several metres. The two sets of small' + #10 +
  '    // features have different orientations and independent distortions.' + #10 +
  '    vec2 a=vec2(3.,1.)/32., b=vec2(-2.,4.)/32.;' + #10 +
  '    vec3 bend=snowNoise(vec2(dot(p,a),dot(p,b))+vec2(31,17),127u);' + #10 +
  '    vec2 shape=bend.y*a+bend.z*b;' + #10 +
  '    float rough=.5+.5*bend.x;' + #10 +
  '    vec2 u=vec2(.375,.125),v=vec2(-.125,.5);' + #10 +
  '    vec3 ridge=snowNoise(vec2(dot(p,u)+1.15*bend.x+.75*drift.x,' + #10 +
  '                              dot(p,v)-.56*bend.x+1.35*drift.x),511u);' + #10 +
  '    vec2 slope=ridge.y*(u+1.15*shape+.75*drift.yz)+ridge.z*(v-.56*shape+1.35*drift.yz);' + #10 +
  '    slope=(.030+.046*rough)*slope+.023*ridge.x*shape;' + #10 +
  '    float fine=1.-smoothstep(.065,.25,pixel);' + #10 +
  '    if(fine>0.){' + #10 +
  '        a=vec2(-1.,1.25); b=vec2(1.25,.75);' + #10 +
  '        vec3 grain=snowNoise(vec2(dot(p,a)-1.9*bend.x,dot(p,b)+1.2*drift.x)+vec2(9,47),1023u);' + #10 +
  '        slope+=fine*(.009+.011*(1.-rough))*(grain.y*(a-1.9*shape)+grain.z*(b+1.2*drift.yz));' + #10 +
  '    }' + #10 +
  '    float detail=1.-smoothstep(.018,.075,pixel);' + #10 +
  '    if(detail>0.){' + #10 +
  '        a=vec2(3.,-2.); b=vec2(1.5,3.);' + #10 +
  '        vec3 crust=snowNoise(vec2(dot(p,a)+ridge.x,dot(p,b)+bend.x),2047u);' + #10 +
  '        slope+=detail*(.0028+.0035*rough)*(crust.y*a+crust.z*b);' + #10 +
  '    }' + #10 +
  '    return slope;' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Crush the shoulder into irregular blocks rather than smooth wind ridges.' + #10 +
  '// Heights and gradients come from the same world-space noise. Round the' + #10 +
  '// broken faces near each crest and filter out the smaller pieces first.' + #10 +
  'vec3 snowDebris(vec2 p,float pixel){' + #10 +
  '    p=mod(p,4096.);' + #10 +
  '    vec2 a=vec2(2.,-3.),b=vec2(3.,2.);' + #10 +
  '    vec3 n=snowNoise(vec2(dot(p,a),dot(p,b))+vec2(11.,79.),4095u);' + #10 +
  '    vec2 slope=n.y*a+n.z*b;' + #10 +
  '    float lod=1.-smoothstep(.043,.21,pixel);' + #10 +
  '    vec2 tilt=lod*(.032-.019*n.x)*slope;' + #10 +
  '    float recess=lod*n.x;' + #10 +
  '    float small=1.-smoothstep(.014,.064,pixel);' + #10 +
  '    if(small>0.){' + #10 +
  '        a=vec2(7.,4.);b=vec2(-4.,8.);' + #10 +
  '        vec3 ch=snowNoise(vec2(dot(p,a),dot(p,b))+vec2(.79,-1.13)*n.x+vec2(63.,9.),4095u);' + #10 +
  '        vec2 face=ch.y*(a+.79*slope)+ch.z*(b-1.13*slope);' + #10 +
  '        tilt+=small*(.014-.008*ch.x)*face;' + #10 +
  '        recess+=small*.52*ch.x;' + #10 +
  '        float grain=1.-smoothstep(.004,.024,pixel);' + #10 +
  '        if(grain>0.){' + #10 +
  '            vec3 c=snowNoise(p*32.+ch.xx,131071u);' + #10 +
  '            tilt+=grain*.0035*(32.*c.yz+(c.y+c.z)*face);' + #10 +
  '            recess+=grain*.32*c.x;' + #10 +
  '        }' + #10 +
  '    }' + #10 +
  '    return vec3(tilt,recess);' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Shallow meltwater along a cleared lane. Evaluate identically for the' + #10 +
  '// reflection request and the main pass. Do not put water on the snow lip.' + #10 +
  'float snowThaw(vec3 road,float pixel){' + #10 +
  '    float edge=road.z*.5-abs(road.y);' + #10 +
  '    if(edge<.16 || edge>1.45 || road.z<2.8 || pixel>=.19)return 0.;' + #10 +
  '    vec2 st=vec2(road.x,edge);' + #10 +
  '    vec2 p=st+vec2(road.y<0. ? 19. : 53.,7.);' + #10 +
  '    float n=snowNoise(p*vec2(.25,1.25),4095u).x;' + #10 +
  '    float w=snowNoise(p*vec2(1.5,4.),4095u).x;' + #10 +
  '    float fine=1.-smoothstep(.011,.06,pixel);' + #10 +
  '    if(fine>0.)w+=fine*.48*snowNoise(p*vec2(9.,17.),4095u).x;' + #10 +
  '    float relief=abs(edge-.56-.125*n)-.105+.32*n+.117*w;' + #10 +
  '    float aa=.017+.65*pixel;' + #10 +
  '    return (1.-smoothstep(-aa,aa,relief))*smoothstep(.22,.44,edge)*' + #10 +
  '           (1.-smoothstep(.98,1.33,edge))*(1.-smoothstep(.055,.19,pixel));' + #10 +
  '}' + #10 +
  '' + #10 +
  '// Signed distance is positive on the cleared side. Evaluate the same ridge' + #10 +
  '// from the land and road triangles, including the derivative of its profile.' + #10 +
  '// Return coverage, slush, height gradient across the verge and dirt.' + #10 +
  'vec4 snowPlough(vec2 p,float edge,float drift,float pixel,float across){' + #10 +
  '    p=mod(p,4096.);' + #10 +
  '    vec3 pack=snowNoise(vec2(dot(p,vec2(.25,.125)),dot(p,vec2(-.125,.25)))+vec2(61.,21.),511u);' + #10 +
  '    float mass=clamp(.52+.39*pack.x+.21*(drift*2.-1.),.04,1.);' + #10 +
  '    float coarse=1.-smoothstep(.11,.47,pixel);' + #10 +
  '    float chips=0.;' + #10 +
  '    if(coarse>0.){' + #10 +
  '        chips=coarse*snowNoise(vec2(dot(p,vec2(1.,2.)),dot(p,vec2(-2.,1.)))+vec2(17,5),4095u).x;' + #10 +
  '        if(pixel<.085)' + #10 +
  '            chips+=.48*(1.-smoothstep(.024,.085,pixel))*snowNoise(p*8.+vec2(73,5),32767u).x;' + #10 +
  '    }' + #10 +
  '    float front=clamp(.032+.39*mass+.112*chips,.045,.58);' + #10 +
  '    float w=.035+.52*min(.86,across);' + #10 +
  '    float cover=1.-smoothstep(front-w,front+w,edge);' + #10 +
  '    float wet=1.-smoothstep(front-.07,front+.18+.32*mass+.08*chips+w,edge);' + #10 +
  '    float crest=-.07-.14*mass+.085*chips;' + #10 +
  '    float r=edge-crest;' + #10 +
  '    float width=mix(.54+.34*mass,.179+.30*mass,smoothstep(-.06,.06,r));' + #10 +
  '    float t=clamp(abs(r)/width,0.,1.);' + #10 +
  '    float h=max(.015,.035+.164*mass+.058*chips)*(1.-smoothstep(.08,.51,across));' + #10 +
  '    float slope=-sign(r)*6.*t*(1.-t)*min(h,.73*width)/width;' + #10 +
  '    float dirt=wet*smoothstep(-.31,.18,edge)*clamp(.118-.088*chips+.147*mass,.016,.43);' + #10 +
  '    return vec4(cover,wet,slope,dirt);' + #10 +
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

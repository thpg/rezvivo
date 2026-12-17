'// Offline layout in tools/road-atlas/BuildRoadAtlas.pas. Top-down PNG' + #10 +
'// coordinates. Only this sampler is new, shared by every route and season.' + #10 +
'uniform sampler2D gc_roadside_atlas;' + #10 +
'const vec2 raTexel=vec2(1./2048.,-1./1024.);' + #10 +
'vec3 raTile(vec2 cell,bool section,vec2 uv,vec2 dx,vec2 dy) {' + #10 +
'    vec2 size=section ? vec2(512.,384.) : vec2(512.);' + #10 +
'    vec2 base=cell*size+vec2(section ? 1024. : 0.,0.);' + #10 +
'    vec2 span=size-32.;' + #10 +
'    // Pre-wrap derivatives. Bound the longest footprint within the gutters,' + #10 +
'    // particularly along the road when viewed from the saddle.' + #10 +
'    vec2 gx=dx*span,gy=dy*span;' + #10 +
'    float k=min(1.,14.*inversesqrt(max(1.,max(dot(gx,gx),dot(gy,gy)))));' + #10 +
'    vec2 st=vec2(0.,1.)+(base+16.+fract(uv)*span)*raTexel;' + #10 +
'    return textureGrad(gc_roadside_atlas,st,gx*(k*raTexel),gy*(k*raTexel)).rgb;' + #10 +
'}' + #10 +
'// Sample after page lookup and before paint. Fresh patches, worn asphalt' + #10 +
'// and the direct fallback all keep the same metric alignment across pages.' + #10 +
'void raAsphalt(vec2 p,vec2 dx,vec2 dy,float seed,float pixel,inout vec4 surface) {' + #10 +
'    float fade=1.-smoothstep(.055,.26,pixel);' + #10 +
'    if(fade<=0.)return;' + #10 +
'    float fresh=1.-step(.805,surface.a);' + #10 +
'    vec2 cell=vec2(fresh,0.);' + #10 +
'    vec2 offset=fract(vec2(mod(seed,257.),floor(seed/257.))*.379);' + #10 +
'    vec2 freq=vec2(.147,.233);' + #10 +
'    float roll=rp_noise(p*vec2(.057,.11)+offset*13.)-.5;' + #10 +
'    vec2 uv=p*freq+offset+vec2(.41,.135)*roll;' + #10 +
'    vec3 strip=raTile(cell,true,uv,dx*freq,dy*freq);' + #10 +
'    vec3 deviation=strip-mix(vec3(.395,.408,.422),vec3(.290,.295,.314),fresh);' + #10 +
'    vec3 detail=deviation*.265;' + #10 +
'    float fine=1.-smoothstep(.012,.052,pixel);' + #10 +
'    if(fine>0.) {' + #10 +
'        mat2 r=mat2(1.0,.48,-.48,1.0);' + #10 +
'        vec3 rock=raTile(cell,false,r*p+offset+vec2(.15,-.24)*roll,r*dx,r*dy);' + #10 +
'        vec3 fleck=rock-mix(vec3(.384,.378,.377),vec3(.242,.241,.247),fresh);' + #10 +
'        detail+=fleck*(fine*.39);' + #10 +
'    }' + #10 +
'    surface.rgb=max(vec3(.025),surface.rgb+fade*clamp(detail,vec3(-.128),vec3(.175)));' + #10 +
'    surface.a=clamp(surface.a+fade*(detail.g*.39+.022*roll),.6,.98);' + #10 +
'}' + #10

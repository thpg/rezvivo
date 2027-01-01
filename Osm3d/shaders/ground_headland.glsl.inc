    '#ifdef GC_COASTAL_SAND' + #10 +
    '// Stratified coastal stone. A single continuous field spans the authored' + #10 +
    '// cuts, the beach and the headland. Derivatives are supplied before the' + #10 +
    '// material branch, so the detail filter also works on thin silhouettes.' + #10 +
    'void gcHeadland(vec3 p,vec3 N,float footprint,vec3 dx,vec3 dy,' + #10 +
    '    out vec3 albedo,out vec3 normal,out vec2 roughAO) {' + #10 +
    '    vec4 mass=gcRockNoise(p*.125,511u);' + #10 +
    '    vec4 ledge=gcRockNoise(p*.5,2047u);' + #10 +
    '    float shape=.09*mass.x+.87*ledge.x;' + #10 +
    '    float rise=p.y+dot(p.xz,vec2(.044921875,-.029296875));' + #10 +
    '    float bed=rise+.61*mass.x+.28*ledge.x;' + #10 +
    '    float exposure=1.-smoothstep(.20,1.4,footprint);' + #10 +
    '    float layer=sin(1.38*bed+1.1*mass.x)+.39*sin(2.94*bed+ledge.x)*exposure;' + #10 +
    '    float veins=(1.-smoothstep(.03,.24,footprint))*sin(18.9*bed+2.25*ledge.x);' + #10 +
    '    vec3 n=vec3(.044921875,1.,-.029296875)+.07625*mass.yzw+.14*ledge.yzw;' + #10 +
    '    vec3 gradient=.15*mass.yzw+.28*ledge.yzw+n*(.073*layer+.068*veins)*exposure;' + #10 +
    '    // Triplanar colouring, no parallax resample or normal/ORM reads on' + #10 +
    '    // this porous stone. Preserve its broad shading over small fractures.' + #10 +
    '    vec3 w=N*N;w*=w;w/=max(.0001,w.x+w.y+w.z);' + #10 +
    '    vec3 tex=vec3(0.);' + #10 +
    '    vec2 span=1./vec2(u_ground_grid_cols,u_ground_grid_rows);' + #10 +
    '    vec2 cell=vec2(float(10-(10/u_ground_grid_cols)*u_ground_grid_cols),float(10/u_ground_grid_cols))*span;' + #10 +
    '    float interior=1.-2.*u_ground_cell_inset;' + #10 +
    '    for(int k=0;k<3;++k) {' + #10 +
    '        if(w[k]<.003)continue;' + #10 +
    '        vec2 st=k==0?p.zy:(k==1?p.xz:p.xy);' + #10 +
    '        vec2 gx=k==0?dx.zy:(k==1?dx.xz:dx.xy);' + #10 +
    '        vec2 gy=k==0?dy.zy:(k==1?dy.xz:dy.xy);' + #10 +
    '        vec2 scale=k==1?vec2(.125):vec2(.125,.25);' + #10 +
    '        gx*=scale*span*interior;' + #10 +
    '        gy*=scale*span*interior;' + #10 +
    '        vec2 uv=cell+(u_ground_cell_inset+fract(st*scale)*interior)*span;' + #10 +
    '        tex+=w[k]*textureGrad(u_ground_atlas,gcAtlasSafeUV(uv,gx,gy),gx,gy).rgb;' + #10 +
    '    }' + #10 +
    '    float grain=dot(tex,vec3(.25,.65,.10));' + #10 +
    '    float weather=.37*layer+.85*(shape-.48)+.09*veins;' + #10 +
    '    vec3 tint=mix(vec3(.326,.268,.227),vec3(.541,.505,.468),smoothstep(-.84,.85,weather));' + #10 +
    '    albedo=tint*clamp(.65+.97*grain,.60,1.34);' + #10 +
    '    normal=normalize(N-(gradient-N*dot(gradient,N)));' + #10 +
    '    roughAO=vec2(.91,clamp(.79+.33*grain,.75,.99));' + #10 +
    '}' + #10 +
    '#endif' + #10 +

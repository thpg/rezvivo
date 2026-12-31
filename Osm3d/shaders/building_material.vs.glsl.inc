{ Generated from building_material.vs.glsl by tools/embed_building_shaders.py. }
  '#ifndef RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
  '#define RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
  'attribute float materialId;' + #10 +
  '#endif' + #10 +
  'attribute vec2 bldUV;' + #10 +
  'attribute vec3 bldNormal;' + #10 +
  'attribute vec4 bldInfo;' + #10 +
  'uniform mat4 castle_ModelMatrix;' + #10 +
  'uniform vec3 gc_rider_camera;' + #10 +
  'varying vec3 vBldShadowPosition;' + #10 +
  'varying float vBldMatId;' + #10 +
  'varying vec2 vBldUV;' + #10 +
  'varying vec3 vBldNormalOS;' + #10 +
  'varying vec2 vBldMetric;' + #10 +
  'varying vec3 vBldProjection;' + #10 +
  '#ifndef GL_ES' + #10 +
  'uniform mat4 castle_ModelViewMatrix;' + #10 +
  '#endif' + #10 +
  'uniform vec4 u_bld_planes[24];' + #10 +
  'uniform vec4 u_bld_mapping[24];' + #10 +
  'uniform vec4 u_bld_rooms[24];' + #10 +
  'varying vec2 vBldSnowXZ;' + #10 +
  '// Height shares a flat slot with the two per-face keys. Interpolating' + #10 +
  '// footing and eave independently used to switch trim at exact floor limits.' + #10 +
  'flat varying vec4 vBldSeed;' + #10 +
  '' + #10 +
  'void PLUG_vertex_object_space(const in vec4 vertex_object,' + #10 +
  '                              const in vec3 normal_object)' + #10 +
  '{' + #10 +
  '    vec3 world = (castle_ModelMatrix * vertex_object).xyz;' + #10 +
  '    vBldMatId = materialId;' + #10 +
  '    vBldUV = bldUV;' + #10 +
  '    vBldNormalOS = bldNormal;' + #10 +
  '    vBldProjection=vec3(0.);' + #10 +
  '    vec2 rooms=vec2(0.);' + #10 +
  '    if(materialId<0.) {' + #10 +
  '        int id=int(clamp(-materialId-1.,0.,23.));' + #10 +
  '        vec4 plane=u_bld_planes[id],grid=u_bld_mapping[id];' + #10 +
  '        vec3 n=vec3(plane.x,0.,plane.y);' + #10 +
  '        vec3 t=vec3(plane.y,0.,-plane.x);' + #10 +
  '        vec3 eye=(castle_ModelViewMatrix*vertex_object).xyz;' + #10 +
  '        // Tiles are translated rigidly. Interpolate the homogeneous' + #10 +
  '        // intersection with the *wall*, including over recessed glass,' + #10 +
  '        // frame sides and sill tops. All fragments on a ray agree.' + #10 +
  '        vec3 ray=eye*mat3(castle_ModelViewMatrix);' + #10 +
  '        float den=dot(ray,n);' + #10 +
  '        float depth=plane.z-dot(vertex_object.xyz,n);' + #10 +
  '        vec2 st=vec2(dot(t,vertex_object.xyz),vertex_object.y)*grid.xy+grid.zw;' + #10 +
  '        vec2 correction=vec2(dot(t,ray),ray.y)*grid.xy*depth;' + #10 +
  '        // A curtain wall follows the chord coordinates on its real' + #10 +
  '        // geometry. Projecting it on a flat wall would make the ribs' + #10 +
  '        // slide across the glass as the camera passes the building.' + #10 +
  '        vBldProjection=plane.w<0. ? vec3(st,1.) : vec3(st*den+correction,den);' + #10 +
  '        if(plane.w!=0.) {' + #10 +
  '            vec4 r=u_bld_rooms[id];' + #10 +
  '            vec2 wall=vec2(dot(t,vertex_object.xyz),vertex_object.y);' + #10 +
  '            // The plane and its glass cover share a room index at any' + #10 +
  '            // viewing angle. Reuse the pane UV slot for the full strip.' + #10 +
  '            float house=floor(bldInfo.z+.5);' + #10 +
  '            vec2 room=(wall-r.zw)*r.xy+vec2(mod(house,191.),mod(floor(house/191.),173.));' + #10 +
  '            // The same building can contain several identically sized wings.' + #10 +
  '            room+=mod(floor(vec2(r.z,plane.z)*.125),127.);' + #10 +
  '            if(plane.w>0.)' + #10 +
  '                room=room*den+vec2(dot(t,ray),ray.y)*depth*r.xy;' + #10 +
  '            rooms=room;' + #10 +
  '            vBldMatId=-32.;' + #10 +
  '        }' + #10 +
  '        // Both sides of the trim are visible. Choose the closest' + #10 +
  '        // orientation to avoid a zero vector midway through the blend.' + #10 +
  '        if(dot(n,bldNormal)<0.)n=-n;' + #10 +
  '        if(plane.w>=0.)' + #10 +
  '            vBldNormalOS=mix(bldNormal,n,smoothstep(54.,88.,length(eye)));' + #10 +
  '    }' + #10 +
  '    vBldSnowXZ = mod(castle_ModelMatrix[3].xz,4096.0)+(mat3(castle_ModelMatrix)*vertex_object.xyz).xz;' + #10 +
  '    vBldMetric = bldInfo.xy;' + #10 +
  '    vBldSeed = vec4(bldInfo.zw, floor((bldInfo.x+bldInfo.y)*100.0+0.5)*0.01,0.);' + #10 +
  '    if (bldInfo.w < -1.5) {' + #10 +
  '        float height = floor(bldInfo.y/512.)*.01;' + #10 +
  '        vBldMetric.y = height-bldInfo.x;' + #10 +
  '        vBldSeed = vec4(bldInfo.z,393216.+mod(bldInfo.y,512.),height,-1.-bldInfo.w);' + #10 +
  '    }' + #10 +
  '    // Exact RGB24 + bounded surface payload in baked architectural meshes.' + #10 +
  '    // Flat transport avoids interpolation of packed integers at long range.' + #10 +
  '    if (bldUV.y <= -1000000.0) {' + #10 +
  '        vBldSeed = vec4(bldUV,bldInfo.w,bldInfo.z);' + #10 +
  '        // Keep the house or pane id flat too. Even a sub-integer drift' + #10 +
  '        // inside a triangle becomes flashing pixels after hashing.' + #10 +
  '        vBldUV = bldInfo.zw;' + #10 +
  '        // PanelUV: do not interpolate the packed word. The high two bits' + #10 +
  '        // select a grid corner, the low two fields set integral repeats.' + #10 +
  '        float bits = -bldUV.y - 1000000.0;' + #10 +
  '        float kind = floor(bits / 65536.0);' + #10 +
  '        if (kind == 7.0 || (kind >= 9.0 && kind <= 22.0)) {' + #10 +
  '            float corner = floor(mod(bits,65536.0)/16384.0);' + #10 +
  '            float grid = mod(bits,16384.0);' + #10 +
  '            vBldMetric = vec2(mod(corner,2.),floor(corner*.5)) *' + #10 +
  '                         vec2(mod(grid,128.),floor(grid/128.));' + #10 +
  '            vBldSeed.y += corner*16384.0;' + #10 +
  '            vBldSeed.z = bldInfo.z;' + #10 +
  '            vBldSeed.w = floor(grid/128.);' + #10 +
  '            // Dressed open cuts use horizontal courses. The tops of the' + #10 +
  '            // panels may slope, and adjacent panels may differ in height.' + #10 +
  '            if (kind==19. && abs(bldNormal.y)<.2) vBldMetric.y=world.y*1.04;' + #10 +
  '        }' + #10 +
  '    }' + #10 +
  '    // Authored grid/paint uses neither the unpainted wall palette' + #10 +
  '    // nor the UV slot reserved for recessed individual panes.' + #10 +
  '    if(vBldMatId< -24.5)vBldUV=rooms;' + #10 +
  '    // Subtract before interpolation; never reconstruct distant geometry by' + #10 +
  '    // undoing the camera rotation in the fragment shader.' + #10 +
  '    vBldShadowPosition = world - gc_rider_camera;' + #10 +
  '}' + #10

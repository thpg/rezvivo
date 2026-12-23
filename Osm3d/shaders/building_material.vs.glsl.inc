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
  'varying vec2 vBldSnowXZ;' + #10 +
  '// Height shares a flat slot with the two per-face keys. Interpolating' + #10 +
  '// footing and eave independently used to switch trim at exact floor limits.' + #10 +
  'flat varying vec4 vBldSeed;' + #10 +
  '' + #10 +
  'void PLUG_vertex_object_space(const in vec4 vertex_object,' + #10 +
  '                              const in vec3 normal_object)' + #10 +
  '{' + #10 +
  '    vBldMatId = materialId;' + #10 +
  '    vBldUV = bldUV;' + #10 +
  '    vBldNormalOS = bldNormal;' + #10 +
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
  '        vBldSeed = vec4(bldUV,bldInfo.w,0.);' + #10 +
  '        // Packed colour travels flat; the unused atlas UV carries the same' + #10 +
  '        // house identity and height on every authored component.' + #10 +
  '        vBldUV = bldInfo.zw;' + #10 +
  '    }' + #10 +
  '    // Subtract before interpolation; never reconstruct distant geometry by' + #10 +
  '    // undoing the camera rotation in the fragment shader.' + #10 +
  '    vBldShadowPosition = (castle_ModelMatrix * vertex_object).xyz - gc_rider_camera;' + #10 +
  '}' + #10

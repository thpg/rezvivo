{ Generated from building_detail.native.glsl by tools/embed_building_shaders.py. }
  'void PLUG_material_metallic_roughness(inout float metallic, inout float perceptualRoughness)' + #10 +
  '{' + #10 +
  '    metallic=0.0;' + #10 +
  '    float rough=abs(vBldDetailColor.a-1.375)<.01 ? .64 : abs(vBldDetailColor.a-1.125)<.01 ? .69 : abs(vBldDetailColor.a-1.25)<.01 ? .91 : (vBldDetailColor.a>=1.99) ? .49 :' + #10 +
  '        (abs(vBldDetailColor.a-1.5)<.01 ? .86 : abs(vBldDetailColor.a));' + #10 +
  '    perceptualRoughness=mix(rough,.94,' + #10 +
  '        vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,normalize(vBldDetailNormal).y) : 0.);' + #10 +
  '}' + #10

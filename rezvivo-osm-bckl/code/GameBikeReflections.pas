unit GameBikeReflections;
{$mode objfpc}{$H+}
interface
implementation
uses BikeSurfaceMaterial, Osm3dRtxMaterials;
const BikeReflectionShader = RTX_MATERIAL_GLSL+#10+
  'vec3 bike_environment(vec3 fallback){return rzEnvironment(fallback);}'#10+
  'bool bike_capturing(){return rz_capture>0.5;}'#10+
  { Mask 2 is live geometry: never reuse the static world's reflection cache
    for a moving bicycle. All bikes share the existing receiver capture. }
  'void bike_capture(inout vec4 color,vec3 n){if(rz_capture>0.5)color=vec4(n*0.5+0.5,2.0);}'#10;
initialization
  RegisterBikeReflectionShader(BikeReflectionShader,@AttachRtxMaterial);
finalization
  RegisterBikeReflectionShader('',nil);
end.

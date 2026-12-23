unit GameBikeReflections;
{$mode objfpc}{$H+}
interface
implementation
uses BikeSurfaceMaterial, Osm3dRtxMaterials;
const BikeReflectionShader = RTX_MATERIAL_GLSL+#10+
  'bool bike_capturing(){return rz_capture>0.5;}'#10+
  { Mask 2 is live geometry: never reuse the static world's reflection cache
    for a moving bicycle. All bikes share the existing receiver capture. }
  'uniform bool castle_ScreenEmission;uniform float rz_probe;'#10+
  'float bike_trace(float distance2,float rough){'#10+
  '  if(rz_probe<.5)return 1.;'#10+
  '  if(rough>=.42)return 0.;'#10+
  '  float limit=rough<.35?5.29:1.96;'#10+
  '  return 1.-smoothstep(.59*limit,limit,distance2);}'#10+
  'vec3 bike_environment(vec3 fallback,float distance2,float rough){'#10+
  '  float weight=bike_trace(distance2,rough);'#10+
  '  if(weight<=0.)return fallback;'#10+
  '  return mix(fallback,rzEnvironment(fallback),weight);}'#10+
  'void bike_capture(inout vec4 color,vec3 n,float distance2,float rough){'#10+
  '  if(rz_capture>.5){color=vec4(n*.5+.5,bike_trace(distance2,rough)>0.?2.:0.);return;}'#10+
  { Small painted tubes need to be really close. Brushed steel has a
    broader lobe, fine anodized details and rubber use the environment. }
  '  if(castle_ScreenEmission && rz_probe>.5 && color.a>.999 && rough<.42 &&'#10+
  '     distance2<(rough<.35?5.29:1.96))color.a=238./255.;'#10+
  '}'#10;
initialization
  RegisterBikeReflectionShader(BikeReflectionShader,@AttachRtxMaterial);
finalization
  RegisterBikeReflectionShader('',nil);
end.

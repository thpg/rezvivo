unit Osm3dVehicleMaterial;
{$mode objfpc}{$H+}
interface
uses X3DNodes,CastleVectors;

{ Call on the private scene template AFTER DeepCopy. The RTX binding belongs
  to the actual effect instance, not to the parsed catalogue's source node. }
procedure PrepareVehicleMaterials(Root:TX3DNode;Dynamic:Boolean=False;Repaint:Boolean=True);
function VehicleTone(ColorId:LongWord):TVector4;
function CreateVehicleToneEffect(ColorId:LongWord):TEffectNode;

implementation
uses SysUtils,Math,X3DFields,CastleRenderOptions,Osm3dRtxMaterials,CastleEffectSharing;

function VehicleTone(ColorId:LongWord):TVector4;
const Hue:array[0..11]of Single=(0,62,133,196,262,318,30,110,225,285,0,0);
  Saturation:array[0..11]of Single=(1,0.85,0.80,0.95,0.80,0.85,0.35,0.55,0.55,0.65,0.08,0.12);
  Value:array[0..11]of Single=(1,0.88,0.90,0.80,0.90,0.90,1.05,0.80,0.72,1.00,1.12,0.45);
var I:Integer;
begin
  I:=ColorId mod 12;
  Result:=Vector4(Cos(DegToRad(Hue[I])),Sin(DegToRad(Hue[I])),Saturation[I],Value[I]);
end;

function CreateVehicleToneEffect(ColorId:LongWord):TEffectNode;
begin
  { Field-only group override. All cars use exactly the same program and
    shared mesh; the small numerical palette is private to their transform. }
  Result:=TEffectNode.Create;Result.Language:=slGLSL;
  Result.MetadataString['castle.staticInstanceField']:='vehicle_tone';
  Result.AddCustomField(TSFVec4f.Create(Result,True,'vehicle_tone',VehicleTone(ColorId)));
  ShareEffectProgram(Result);
end;

const VehicleFragment =
  RTX_MATERIAL_GLSL+#10+
  'vec3 direction_eye_to_world_space(vec3 d);'#10+
  'uniform float vehicle_live;'#10+
  'uniform float vehicle_paint;'#10+
  'uniform vec4 vehicle_tone;'#10+
  'vec4 vehicleRequest=vec4(0.0);'#10+
  'vec3 vehicleAlbedo=vec3(0.0),vehicleNormal=vec3(0.0,1.0,0.0),vehicleView=vec3(0.0,0.0,1.0);'#10+
  'float vehicleMetal=0.0,vehicleRough=1.0;'#10+
  { These primitive-typed hooks also compile when CGE selects an unlit depth
    or diagnostic shader. Effect declarations precede its MaterialInfo type.
    Native texture hooks run first; read their results without modifying them. }
  'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal_eye){'#10+
  ' if(vehicle_paint>0.5){'#10+
  '  vec3 axis=vec3(0.577350269);vec3 paint=color.rgb;'#10+
  '  float light=dot(paint,vec3(0.2126,0.7152,0.0722));'#10+
  '  vec3 shifted=paint*vehicle_tone.x+cross(axis,paint)*vehicle_tone.y'#10+
  '    +axis*dot(axis,paint)*(1.0-vehicle_tone.x);'#10+
  '  color.rgb=max(vec3(0.0),mix(vec3(light),shifted,vehicle_tone.z))*vehicle_tone.w;'#10+
  ' }'#10+
  ' vehicleAlbedo=color.rgb;vehicleNormal=normalize(direction_eye_to_world_space(normal_eye));}'#10+
  'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n){'#10+
  ' vehicleView=normalize(direction_eye_to_world_space(-p.xyz));}'#10+
  'void PLUG_material_metallic_roughness(inout float metal,inout float rough){'#10+
  ' vehicleMetal=clamp(metal,0.0,1.0);vehicleRough=clamp(rough,0.0,1.0);}'#10+
  { AmbientIntensity is ignored by PhysicalMaterial. Add outdoor indirect
    light before emission/tonemapping, leaving its native direct BRDF intact. }
  'void PLUG_material_occlusion(inout vec4 color){'#10+
  ' vec3 n=vehicleNormal;float rough=vehicleRough;'#10+
  ' float sharp=1.0-smoothstep(0.20,0.65,rough);'#10+
  { Capture masks: 0 nonreflective, 1 cached world, 2 live vehicle. A live
    car beyond the near slab must still trace when the world cache is active.
    Rough trim writes depth with mask zero, occluding glass behind it. }
  ' vehicleRequest=vec4(n*0.5+0.5,step(0.001,sharp)*(1.0+vehicle_live));'#10+
  ' if(rz_capture>0.5)return;'#10+
  ' vec3 v=vehicleView;'#10+
  ' vec3 r=reflect(-v,n);'#10+
  ' vec3 sky=vec3(0.24,0.29,0.36),ground=vec3(0.11,0.10,0.08);'#10+
  ' vec3 diffuse=mix(ground,sky,n.y*0.5+0.5);'#10+
  ' vec3 environment=mix(ground,sky,smoothstep(-0.25,0.45,r.y));'#10+
  ' environment=mix(environment,(ground+sky)*0.5,rough*rough);'#10+
  ' vec3 reflected=environment;'#10+
  ' if(sharp>0.001)reflected=mix(environment,rzEnvironment(environment),sharp);'#10+
  ' float nv=clamp(dot(n,v),0.0,1.0);'#10+
  ' vec3 f0=mix(vec3(0.04),vehicleAlbedo,vehicleMetal);'#10+
  ' vec3 fresnel=f0+(max(vec3(1.0-rough),f0)-f0)*pow(1.0-nv,5.0);'#10+
  ' color.rgb+=vehicleAlbedo*(0.96*(1.0-vehicleMetal))*diffuse+fresnel*reflected;'#10+
  '}'#10+
  { Keep normal/depth data out of gamma conversion, fog and tone mapping. }
  'void PLUG_fragment_end(inout vec4 color){if(rz_capture>0.5)color=vehicleRequest;}'#10;

type
  TVehicleMaterialVisitor=class
    Dynamic,Repaint:Boolean;
    procedure Visit(Node:TX3DNode);
  end;

procedure TVehicleMaterialVisitor.Visit(Node:TX3DNode);
var App:TAppearanceNode;Effect:TEffectNode;Part:TEffectPartNode;I:Integer;Name:string;
begin
  App:=TAppearanceNode(Node);
  { Generic renderer diagnostic tag, also on non-PBR vehicle parts. }
  if Dynamic then App.MetadataString['castle.occlusionCategory']:='moving_vehicle'
  else App.MetadataString['castle.occlusionCategory']:='parked_vehicle';
  App.MetadataBoolean['castle.staticInstancing']:=not Dynamic;
  if not Dynamic then App.MetadataString['castle.staticInstanceField']:='vehicle_tone';
  if not(App.Material is TPhysicalMaterialNode)then Exit;
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].Field('rz_vehicle_material')<>nil then Exit;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  App.FdEffects.Add(Effect);
  Effect.AddCustomField(TSFBool.Create(Effect,True,'rz_vehicle_material',True));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_live',Ord(Dynamic)));
  { CGE's glTF loader puts the authored material name on the appearance. }
  Name:=LowerCase(App.X3DName);
  if Name='' then Name:=LowerCase(App.Material.X3DName);
  { Body is a material, not the rig's whole body branch (which also owns
    glazing and lamps). Service liveries keep their identifying colours. }
  App.MetadataBoolean['rezvivo.vehiclePaint']:=Repaint and((Name='body')or(Pos('body_',Name)=1));
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_paint',Ord(App.MetadataBoolean['rezvivo.vehiclePaint'])));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'vehicle_tone',VehicleTone(0)));
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  AttachRtxMaterial(Effect);
  Part:=TEffectPartNode.Create;Part.ShaderType:=stFragment;
  Part.Contents:=VehicleFragment;Effect.SetParts([Part]);
  ShareEffectProgram(Effect);
end;

procedure PrepareVehicleMaterials(Root:TX3DNode;Dynamic:Boolean;Repaint:Boolean);
var Visitor:TVehicleMaterialVisitor;
begin
  if Root=nil then Exit;
  Visitor:=TVehicleMaterialVisitor.Create;
  Visitor.Dynamic:=Dynamic;Visitor.Repaint:=Repaint;
  try Root.EnumerateNodes(TAppearanceNode,@Visitor.Visit,False);
  finally Visitor.Free end;
end;
end.

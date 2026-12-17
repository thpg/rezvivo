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
uses SysUtils,Math,CastleBoxes,SceneDaylight,X3DFields,CastleRenderOptions,Osm3dRtxMaterials,CastleEffectSharing;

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
  '#ifdef RZ_VEHICLE_LENS'#10+
  'varying float lamp_end; uniform vec4 rz_daylight; uniform bool castle_ScreenEmission;'#10+
  '#endif'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  'varying vec3 vParkedSurface;'#10+
  '#endif'#10+
  'uniform float vehicle_live;'#10+
  'uniform float vehicle_paint,vehicle_glass;'#10+
  'uniform vec4 vehicle_tone;'#10+
  'vec4 vehicleRequest=vec4(0.0);'#10+
  'vec3 vehicleAlbedo=vec3(0.0),vehicleNormal=vec3(0.0,1.0,0.0),vehicleView=vec3(0.0,0.0,1.0);'#10+
  'float vehicleMetal=0.0,vehicleRough=1.0;'#10+
  { These primitive-typed hooks also compile when CGE selects an unlit depth
    or diagnostic shader. Effect declarations precede its MaterialInfo type.
    Native texture hooks run first; read their results without modifying them. }
  'void PLUG_main_texture_apply(inout vec4 color,const vec3 normal_eye){'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  ' if(vParkedSurface.z>0.5){'#10+
  '#else'#10+
  ' if(vehicle_paint>0.5){'#10+
  '#endif'#10+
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
  '#ifdef RZ_PARKED_SHELL'#10+
  ' rough=vParkedSurface.x;metal=vParkedSurface.y;'#10+
  '#endif'#10+
  ' vehicleMetal=clamp(metal,0.0,1.0);vehicleRough=clamp(rough,0.0,1.0);}'#10+
  { AmbientIntensity is ignored by PhysicalMaterial. Add outdoor indirect
    light before emission/tonemapping, leaving its native direct BRDF intact. }
  '// Diffuse irradiance alone makes dark glass opaque. Integrate the sky'#10+
  '// separately for the dielectric interfaces. All lobes are in world'#10+
  '// direction space, so highlights move with the normal and the viewer.'#10+
  'vec3 vehicleOutdoor(vec3 r,float blur){'#10+
  '  vec2 x=vec2(dot(r,vec3(.869,.211,-.448)),dot(r,vec3(.445,.090,.891)));'#10+
  '  vec2 swell=sin(x*vec2(12.,17.)+r.y*vec2(3.2,9.3));'#10+
  '  vec2 detail=sin(x*vec2(37.,56.)+swell.yx*2.7);'#10+
  '  float veil=(swell.x*.54+swell.y*.23+(detail.x*.18+detail.y*.13)*(1.-blur));'#10+
  '  float cloud=smoothstep(.04,.69,veil);'#10+
  '  vec3 sky=mix(vec3(.82,.886,.92),vec3(.215,.402,.726),smoothstep(.16,.97,r.y));'#10+
  '  sky=mix(sky,vec3(.98,.985,.995),cloud*.81);'#10+
  '  float edge=.197+.104*swell.y+.034*detail.y;'#10+
  '  float opening=smoothstep(edge-.025-.24*blur,edge+.024+.24*blur,r.y);'#10+
  '  vec3 low=mix(vec3(.155,.142,.133),vec3(.046,.060,.055),smoothstep(-.31,-.025,r.y));'#10+
  '  vec3 radiance=mix(low,sky,opening);'#10+
  '  radiance+=vec3(.26,.277,.292)*exp2(-abs(r.y-edge-.046)*mix(49.,13.,blur))*(1.-blur);'#10+
  '  return mix(radiance,vec3(.277,.313,.376),blur*blur);'#10+
  '}'#10+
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
  ' float glass=vehicle_glass;'#10+
  ' float panel=vehicle_paint;'#10+
  '#ifdef RZ_PARKED_SHELL'#10+
  ' panel=vParkedSurface.z;'#10+
  ' glass=(1.-panel)*(1.-smoothstep(.08,.23,rough));'#10+
  '#endif'#10+
  ' float coat=.65*panel*sharp*smoothstep(.019,.151,dot(vehicleAlbedo,vec3(.21,.72,.07)));'#10+
  ' float gloss=max(glass,coat);'#10+
  ' if(gloss>.001)environment=mix(environment,vehicleOutdoor(r,min(1.,rough*1.67+.12*coat)),gloss);'#10+
  ' vec3 reflected=environment;'#10+
  ' if(sharp>0.001)reflected=mix(environment,rzEnvironment(environment),sharp);'#10+
  ' float nv=clamp(dot(n,v),0.0,1.0);'#10+
  ' vec3 f0=mix(vec3(0.04),vehicleAlbedo,vehicleMetal);'#10+
  ' f0=mix(f0,vec3(.102,.122,.138),glass);'#10+
  ' vec3 fresnel=f0+(max(vec3(1.0-rough),f0)-f0)*pow(1.0-nv,5.0);'#10+
  ' color.rgb+=vehicleAlbedo*(0.96*(1.0-vehicleMetal))*diffuse+fresnel*reflected;'#10+
  ' color.rgb+=reflected*coat*(.029+.087*pow(1.-nv,3.));'#10+
  '}'#10+
  { Keep normal/depth data out of gamma conversion, fog and tone mapping. }
  'void PLUG_fragment_end(inout vec4 color){'#10+
  ' if(rz_capture>0.5){color=vehicleRequest;return;}'#10+
  { The transparent shell is double sided. The interior face of the other
    pane can be drawn last by the shared glass mesh. Reduce that return. }
  ' if(vehicle_glass>.5 && !gl_FrontFacing && color.a<.999)color.a*=.07;'#10+
  '#ifdef RZ_VEHICLE_LENS'#10+
  ' float lampPower=lamp_end>0.?1.:rz_daylight.z;'#10+
  ' if(lampPower>.001){'#10+
  '  vec3 glass=pow(max(vehicleAlbedo,vec3(0.)),vec3(1./2.2));'#10+
  '  float peak=max(glass.r,max(glass.g,glass.b));'#10+
  '  vec3 lamp=lamp_end>0.?vec3(1.,.94,.76):vec3(1.,.038,.008);'#10+
  '#ifdef RZ_LENS_COVER'#10+
  '  color.a*=1.-.96*smoothstep(.80,.98,abs(lamp_end))*lampPower;'#10+
  '#else'#10+
  '  color.rgb=mix(color.rgb,lamp*mix(lamp_end>0.?.53:.85,1.,min(1.,peak)),lampPower);'#10+
  '  if(castle_ScreenEmission)color.a=1.-lampPower;'#10+
  '#endif'#10+
  ' }'#10+
  '#endif'#10+
  '}'#10;

type
  TVehicleMaterialVisitor=class
    Dynamic,Repaint,CoverPass:Boolean;
    LensBounds:array[Boolean,Boolean] of TBox3D;
    function MarkLamp(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
      ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
    procedure Visit(Node:TX3DNode);
  end;

function TVehicleMaterialVisitor.MarkLamp(Node:TX3DNode;Stack:TX3DGraphTraverseStateStack;
  ParentInfo:PTraversingInfo;var IntoChildren:Boolean):Pointer;
var S:TShapeNode;App:TAppearanceNode;G:TAbstractGeometryNode;Positions:TMFVec3f;
    Name:string;Values:array of Single;I:Integer;P:TVector3;Front,Right,HasLamp:Boolean;Attribute:TFloatVertexAttributeNode;Attributes:TMFNode;
begin
  Result:=nil;S:=TShapeNode(Node);
  if not (S.Appearance is TAppearanceNode) or (S.Geometry=nil) then Exit;
  App:=TAppearanceNode(S.Appearance);if not (App.Material is TPhysicalMaterialNode) then Exit;
  Name:=LowerCase(App.X3DName+' '+App.Material.X3DName+' '+S.X3DName);
  if CoverPass then begin
    if Pos('glass',Name)=0 then Exit;
  end else if (Pos('optic',Name)=0) and (Pos('headlight',Name)=0) and (Pos('taillight',Name)=0) then Exit;
  G:=S.Geometry;
  if not (G.Field('attrib') is TMFNode) or not G.InternalCoord(Stack.Top,Positions) or (Positions=nil) then Exit;
  Attributes:=TMFNode(G.Field('attrib'));
  for I:=0 to Attributes.Count-1 do
    if (Attributes[I] is TFloatVertexAttributeNode) and
       (TFloatVertexAttributeNode(Attributes[I]).NameField='lampLongitudinal') then Exit;
  { Catalogue roots are normalized to +Z forward. Preserve that coordinate
    on the real lens mesh before individual car poses and wheel rigs use it. }
  SetLength(Values,Positions.Count);HasLamp:=False;
  for I:=0 to High(Values) do begin
    P:=Stack.Top.Transformation.Transform.MultPoint(Positions.Items[I]);
    Front:=P.Z>=0;Right:=P.X>=0;
    if CoverPass then begin
      if LensBounds[Front,Right].IsEmpty or not LensBounds[Front,Right].Contains(P) then Continue;
    end else LensBounds[Front,Right].Include(P);
    if Front then Values[I]:=1 else Values[I]:=-1;
    HasLamp:=True;
  end;
  if not HasLamp then Exit;
  App.MetadataBoolean['rezvivo.liveLens']:=True;
  App.MetadataBoolean['rezvivo.lensCover']:=CoverPass;
  Attribute:=TFloatVertexAttributeNode.Create;Attribute.NameField:='lampLongitudinal';
  Attribute.NumComponents:=1;Attribute.SetValue(Values);Attributes.Add(Attribute);
end;

procedure TVehicleMaterialVisitor.Visit(Node:TX3DNode);
var App:TAppearanceNode;Effect:TEffectNode;Part,Vertex:TEffectPartNode;I:Integer;Name:string;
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
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'vehicle_glass',
    Ord((Pos('glass',Name)<>0)or(Pos('window',Name)<>0))));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'vehicle_tone',VehicleTone(0)));
  Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  AttachRtxMaterial(Effect);
  Part:=TEffectPartNode.Create;Part.ShaderType:=stFragment;
  if not Dynamic and App.MetadataBoolean['rezvivo.parkedShell'] then begin
    { Distant glass, paint and tyres share one opaque draw, while the
      numerical tone is still inherited from the authored instance. }
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute vec3 parkedSurface; varying vec3 vParkedSurface;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){vParkedSurface=parkedSurface;}';
    Part.Contents:='#define RZ_PARKED_SHELL'+#10+VehicleFragment;
    Effect.SetParts([Vertex,Part]);
  end else if Dynamic and App.MetadataBoolean['rezvivo.liveLens'] then begin
    BindDaylight(Effect);
    Vertex:=TEffectPartNode.Create;Vertex.ShaderType:=stVertex;
    Vertex.Contents:='attribute float lampLongitudinal; varying float lamp_end;'+#10+
      'void PLUG_vertex_object_space(const vec4 p,const vec3 n){lamp_end=lampLongitudinal;}';
    Part.Contents:='#define RZ_VEHICLE_LENS'+#10+VehicleFragment;
    if App.MetadataBoolean['rezvivo.lensCover'] then Part.Contents:='#define RZ_LENS_COVER'+#10+Part.Contents;
    Effect.SetParts([Vertex,Part]);
  end else begin Part.Contents:=VehicleFragment;Effect.SetParts([Part]) end;
  ShareEffectProgram(Effect);
end;

procedure PrepareVehicleMaterials(Root:TX3DNode;Dynamic:Boolean;Repaint:Boolean);
var Visitor:TVehicleMaterialVisitor;F,R:Boolean;
begin
  if Root=nil then Exit;
  Visitor:=TVehicleMaterialVisitor.Create;
  Visitor.Dynamic:=Dynamic;Visitor.Repaint:=Repaint;
  try
    if Dynamic then begin
      for F:=False to True do for R:=False to True do Visitor.LensBounds[F,R]:=TBox3D.Empty;
      Root.Traverse(TShapeNode,@Visitor.MarkLamp);
      { Some vehicles place smoked transparent covers ahead of the optics.
        Restrict their night transmission change to the actual lamp bounds. }
      for F:=False to True do for R:=False to True do
        if not Visitor.LensBounds[F,R].IsEmpty then
          Visitor.LensBounds[F,R].ExpandMe(Vector3(0.15,0.12,0.28));
      Visitor.CoverPass:=True;Root.Traverse(TShapeNode,@Visitor.MarkLamp);
    end;
    Root.EnumerateNodes(TAppearanceNode,@Visitor.Visit,False);
  finally Visitor.Free end;
end;
end.

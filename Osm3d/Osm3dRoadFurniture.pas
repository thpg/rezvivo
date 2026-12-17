unit Osm3dRoadFurniture;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes;
const
  ROAD_FURNITURE_SHAPE='RoadFurniture';
  SIGN_CROSSING_RIGHT=0; SIGN_CROSSING_LEFT=1;
  SIGN_BUMP_WARNING=2; SIGN_BUMP=3;
  SIGN_METAL=4; SIGN_WHITE=5; SIGN_RUBBER=6; SIGN_YELLOW=7;
function RoadFurnitureUV(Cell:Integer; U,V:Single):TVector2;
function NetUV(U,V:Single):TVector2;
function RoadFurnitureOpaque(U:Single):Boolean;inline;
procedure ApplyRoadFurnitureMaterial(Shape:TShapeNode);
implementation
uses CastleRenderOptions, CastleEffectSharing, Osm3dRiderShadow;
function RoadFurnitureUV(Cell:Integer; U,V:Single):TVector2;
begin
  Result:=Vector2(((Cell mod 4)*256+4+U*248)/1024,
    ((1-Cell div 4)*256+4+V*248)/512);
end;
function NetUV(U,V:Single):TVector2;
begin
  { Atlas UVs are inside [0,1]. Preserve the metric coordinates of the
    net in this same channel until the vertex shader selects white paint. }
  Result:=Vector2(2+U,V);
end;
function RoadFurnitureOpaque(U:Single):Boolean;
begin
  Result:=U<=1.5;
end;
procedure ApplyRoadFurnitureMaterial(Shape:TShapeNode);
var App:TAppearanceNode;Mat:TPhysicalMaterialNode;Tex:TImageTextureNode;
  Props:TTexturePropertiesNode;Eff:TRiderShadowGroundEffect;Vert,Frag:TEffectPartNode;
begin
  App:=TAppearanceNode.Create;Mat:=TPhysicalMaterialNode.Create;
  Mat.BaseColor:=Vector3(1,1,1);Mat.Metallic:=0;Mat.Roughness:=0.85;
  App.Material:=Mat;App.AlphaMode:=amMask;App.AlphaCutoff:=0.5;
  Tex:=TImageTextureNode.Create;
  Tex.SetUrl(['castle-data:/Osm3d/resources/textures/road_signs/road_signs.png']);
  Tex.RepeatS:=False;Tex.RepeatT:=False;
  Props:=TTexturePropertiesNode.Create;Props.GenerateMipMaps:=True;
  Props.AnisotropicDegree:=8;Tex.TextureProperties:=Props;Mat.BaseTexture:=Tex;
  { The flat markings must not cast a broad ground shadow. Pole/board geometry
    still receives the same light and shared world/rider shadow as the road. }
  App.ShadowCaster:=False;
  Eff:=TRiderShadowGroundEffect.Create;Eff.Language:=slGLSL;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Vert:=TEffectPartNode.Create;Vert.ShaderType:=stVertex;
  Vert.Contents:=
    '#ifndef GL_ES'+#10+
    'varying vec4 castle_TexCoord0;'+#10+
    '#endif'+#10+
    'varying vec2 rf_net;'+#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){'+#10+
    '  rf_net=castle_TexCoord0.xy;'+#10+
    '  if(rf_net.x>1.5)castle_TexCoord0.xy=vec2(.375,.25);'+#10+
    '}'+#10;
  Frag:=TEffectPartNode.Create;Frag.ShaderType:=stFragment;
  Frag.Contents:=RIDER_SHADOW_GLSL+#10+
    'vec4 position_eye_to_world_space(vec4 p);'+#10+
    'vec3 direction_eye_to_world_space(vec3 d);'+#10+
    'vec3 rf_indirect; varying vec2 rf_net;'+#10+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 n) {'+#10+
    ' if(rf_net.x>1.5){'+#10+
    '   vec2 width=max(fwidth(rf_net),vec2(.0001));'+#10+
    '   vec2 d=abs(fract(rf_net+.5)-.5);'+#10+
    '   vec2 thread=1.-smoothstep(vec2(.021)-.5*width,vec2(.021)+.5*width,d);'+#10+
    '   thread*=1.-smoothstep(.15,.55,width);'+#10+
    '   float a=max(thread.x,thread.y);'+#10+
    '   if(a<.50)discard;'+#10+
    '   color.rgb*=mix(.32,.68,a);'+#10+
    ' }'+#10+
    ' float h=normalize(direction_eye_to_world_space(n)).y*0.5+0.5;'+#10+
    ' rf_indirect=color.rgb*mix(vec3(0.13,0.12,0.10),vec3(0.35,0.40,0.48),h);'+#10+
    '}'+#10+
    'void PLUG_material_occlusion(inout vec4 color) { color.rgb+=rf_indirect; }'+#10+
    'void PLUG_fragment_eye_space(const vec4 p,inout vec3 n) {'+#10+
    ' gc_riderPosition=position_eye_to_world_space(p).xyz;'+#10+
    ' gc_riderRelativePosition=position_eye_to_world_space(vec4(p.xyz,0.0)).xyz;'+#10+
    '}'+#10;
  Eff.SetParts([Vert,Frag]);Eff.SetGroundFragment(Frag);App.SetEffects([Eff]);
  ShareEffectProgram(Eff);
  Shape.Appearance:=App;
end;
end.

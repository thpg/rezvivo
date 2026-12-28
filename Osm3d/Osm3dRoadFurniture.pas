unit Osm3dRoadFurniture;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes, Osm3dGeomMesh;
const
  ROAD_FURNITURE_SHAPE='RoadFurniture';
  SIGN_CROSSING_RIGHT=0; SIGN_CROSSING_LEFT=1;
  SIGN_BUMP_WARNING=2; SIGN_BUMP=3;
  SIGN_METAL=4; SIGN_WHITE=5; SIGN_RUBBER=6; SIGN_YELLOW=7;
function RoadFurnitureUV(Cell:Integer; U,V:Single):TVector2;
function StreetPanelUV(Cell,Panel:Integer; X,Y:Single):TVector2;
function NetUV(U,V:Single):TVector2;
function RoadFurnitureOpaque(U:Single):Boolean;inline;
procedure ApplyRoadFurnitureMaterial(Shape:TShapeNode);
procedure FurnitureTube(M:TMesh;const A,B:TVector3;R:Single;Sides:Integer;
  Caps:Boolean=False;Cell:Integer=SIGN_METAL);
implementation
uses CastleRenderOptions, CastleEffectSharing, Osm3dRiderShadow;
procedure FurnitureTube(M:TMesh;const A,B:TVector3;R:Single;Sides:Integer;Caps:Boolean;Cell:Integer);
var F,U,V,N:TVector3;AxisAngle:Double;I,J,K,S:Integer;UV:TVector2;
begin
  if (Sides<3) or ((B-A).Length<0.0001) then Exit;
  F:=(B-A).Normalize;
  if Abs(F.Y)<0.9 then U:=TVector3.CrossProduct(F,Vector3(0,1,0)).Normalize
  else U:=TVector3.CrossProduct(F,Vector3(1,0,0)).Normalize;
  V:=TVector3.CrossProduct(F,U);
  K:=M.VertexCount;
  UV:=RoadFurnitureUV(Cell,0.5,0.5);
  for I:=0 to Sides-1 do begin
    AxisAngle:=I*(2*Pi/Sides);
    N:=U*Cos(AxisAngle)+V*Sin(AxisAngle);
    M.AddVertex(A+N*R,N,UV);
    M.AddVertex(B+N*R,N,UV);
  end;
  for I:=0 to Sides-1 do begin
    J:=K+((I+1) mod Sides)*2;
    S:=K+I*2;
    M.AddQuad(S,J,J+1,S+1);
  end;
  if not Caps then Exit;
  { Duplicate the rim so that the painted end of the tube has a flat normal. }
  S:=M.VertexCount;
  for I:=0 to Sides-1 do begin
    M.AddVertex(M.VertexAt[K+I*2].Position,-F,UV);
    M.AddVertex(M.VertexAt[K+I*2+1].Position,F,UV);
  end;
  for I:=1 to Sides-2 do begin
    J:=S+I*2;
    M.AddTriangle(S,J+2,J);
    M.AddTriangle(S+1,J+1,J+3);
  end;
end;


function RoadFurnitureUV(Cell:Integer; U,V:Single):TVector2;
begin
  Result:=Vector2(((Cell mod 4)*256+4+U*248)/1024,
    ((1-Cell div 4)*256+4+V*248)/512);
end;
function StreetPanelUV(Cell,Panel:Integer; X,Y:Single):TVector2;
begin
  { Negative U reserves three distinct unit ranges for white paint,
    rubber and its yellow inlay. V carries a continuous vertical
    coordinate and an integer seed for non-repeating wear. }
  Result:=Vector2(-1-2*(Cell-SIGN_WHITE)-X,2*(Panel and 31)+Y);
end;
function NetUV(U,V:Single):TVector2;
begin
  { Atlas UVs are inside [0,1]. Preserve the metric coordinates of the
    net in this same channel until the vertex shader selects white paint. }
  Result:=Vector2(2+U,V);
end;
function RoadFurnitureOpaque(U:Single):Boolean;
begin
  { Do not project a raised shadow from a few millimetres of paint. }
  Result:=(U<=1.5) and ((U>=0) or (U < -2.5));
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
    '  if(rf_net.x>1.5 || rf_net.x<0.)castle_TexCoord0.xy=vec2(.375,.25);'+#10+
    '}'+#10;
  Frag:=TEffectPartNode.Create;Frag.ShaderType:=stFragment;
  Frag.Contents:=RIDER_SHADOW_GLSL+#10+
    'vec4 position_eye_to_world_space(vec4 p);'+#10+
    'vec3 direction_eye_to_world_space(vec3 d);'+#10+
    'vec3 rf_indirect; varying vec2 rf_net;'+#10+
    'float rfHash(vec2 q){'+#10+
    ' vec3 p=fract(vec3(q.xyx)*vec3(.1031,.1030,.0973));'+#10+
    ' p+=dot(p,p.yzx+33.33);'+#10+
    ' return fract((p.x+p.y)*p.z);'+#10+
    '}'+#10+
    'float rfNoise(vec2 p){'+#10+
    ' vec2 i=floor(p),f=fract(p);'+#10+
    ' f=f*f*(3.-2.*f);'+#10+
    ' return mix(mix(rfHash(i),rfHash(i+vec2(1.,0.)),f.x),'+#10+
    '            mix(rfHash(i+vec2(0.,1.)),rfHash(i+vec2(1.)),f.x),f.y);'+#10+
    '}'+#10+
    'vec3 rfStreetPanel(){'+#10+
    ' float piece=floor((-rf_net.x-.75)*.5);'+#10+
    ' float seed=floor((rf_net.y+.25)*.5);'+#10+
    ' vec2 uv=vec2(-rf_net.x-1.-2.*piece,rf_net.y-2.*seed);'+#10+
    ' vec2 size=vec2(.5,piece<.5 ? 4. : 1.);'+#10+
    ' vec2 dx=dFdx(rf_net)*size,dy=dFdy(rf_net)*size;'+#10+
    ' float pixel=max(.0002,max(length(dx),length(dy)));'+#10+
    ' vec2 p=uv*size;'+#10+
    ' vec2 edge=min(p,size-p);'+#10+
    ' float rim=min(edge.x,edge.y);'+#10+
    ' vec2 w=p+vec2(.769*seed,.15*seed);'+#10+
    ' float dust=rfNoise(w*vec2(2.4,1.3));'+#10+
    ' float specks=0.;'+#10+
    ' if(pixel<.055)specks=(rfNoise(w*vec2(50.,43.))-.5)*(1.-smoothstep(.008,.055,pixel));'+#10+
    ' float grain=0.;'+#10+
    ' if(pixel<.015)grain=(rfNoise(w*vec2(212.,187.))-.5)*(1.-smoothstep(.002,.015,pixel));'+#10+
    ' if(piece<.5){'+#10+
    '   float rough=0.;'+#10+
    '   if(pixel<.085)rough=(rfNoise(w*vec2(21.,15.))-.5)*(1.-smoothstep(.015,.085,pixel));'+#10+
    '   float exposed=1.-smoothstep(.012,.068,rim);'+#10+
    '   float erosion=rough*.50+specks*.79+grain*.69+.17*exposed;'+#10+
    '   float coverage=smoothstep(.22,.57,erosion);'+#10+
    '   if(pixel<.03 && (erosion>.523 || rim<.006*erosion+.001))discard;'+#10+
    '   float chalk=(.86+.15*dust+.17*specks+.24*grain)*(1.-.55*coverage);'+#10+
    '   return vec3(.646,.638,.592)*chalk;'+#10+
    ' }'+#10+
    ' float at=seed+uv.x;'+#10+
    ' float tire=abs(fract((at+.18)*.3125)-.5);'+#10+
    ' float track=1.-smoothstep(.008,.123,tire);'+#10+
    ' float rut=track*(.50+.33*dust+.31*specks+.29*grain);'+#10+
    ' float seam=1.-smoothstep(.002,.005+pixel,rim);'+#10+
    ' float recess=1.-smoothstep(.003,.010+pixel,rim);'+#10+
    ' vec3 base=vec3(.021,.023,.027);'+#10+
    ' float nearby=1.-smoothstep(.006,.042,pixel);'+#10+
    ' float height=0.;'+#10+
    ' if(nearby>.001){'+#10+
    '   vec2 tread=vec2(p.x*24.,p.y*23.+abs(p.x-.25)*9.);'+#10+
    '   vec2 field=abs(fract(tread)-.5);'+#10+
    '   height=(1.-smoothstep(.27,.44,max(field.x,field.y)))*nearby;'+#10+
    '   base*=1.+.48*height*(1.-rut);'+#10+
    ' }'+#10+
    ' if(piece>1.5){'+#10+
    '   float wear=clamp(.37*(1.-dust)+.79*specks+.71*grain+.15*height+.74*rut,.0,1.);'+#10+
    '   base=mix(base,vec3(.664,.437,.043),(.95-.64*wear)*(1.-recess));'+#10+
    '   base*=1.-smoothstep(.31,.59,specks+.59*grain+.15*rut)*.79;'+#10+
    ' }'+#10+
    ' base*=.74+.36*dust+grain*.42+specks*.29+.095*height;'+#10+
    ' base+=vec3(.041,.032,.022)*rut;'+#10+
    ' base*=1.-.72*seam*(1.-smoothstep(.004,.040,pixel));'+#10+
    ' if(pixel<.048){'+#10+
    '   vec2 hole=(abs(uv-.5)-vec2(.319,.377))*size;'+#10+
    '   float d=length(hole);'+#10+
    '   float socket=1.-smoothstep(.023,.026+pixel,d);'+#10+
    '   vec2 cone=abs(hole);'+#10+
    '   float hex=max(cone.y,dot(cone,vec2(.866,.50)));'+#10+
    '   float stud=1.-smoothstep(.010,.012+pixel,hex);'+#10+
    '   float bevel=(1.-smoothstep(.0,.0045+pixel,abs(d-.022)))*.030;'+#10+
    '   float zinc=.16-.098*clamp(hole.y*140.,-1.,1.);'+#10+
    '   base=mix(base,vec3(.006+bevel)+vec3(1.,.92,.76)*(stud*zinc),'+#10+
    '     socket*(1.-smoothstep(.004,.048,pixel)));'+#10+
    ' }'+#10+
    ' return base;'+#10+
    '}'+#10+
    'void PLUG_main_texture_apply(inout vec4 color,const vec3 n) {'+#10+
    ' if(rf_net.x<0.)color.rgb=rfStreetPanel();'+#10+
    ' else if(rf_net.x>1.5){'+#10+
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

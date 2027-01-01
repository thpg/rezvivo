unit Osm3dManholeRender;
{$mode objfpc}{$H+}
interface
uses Generics.Collections, CastleVectors, CastleBoxes, X3DNodes, Osm3dManholeData, Osm3dStaticGeometry;

type
  { Numeric tile data. The producer never creates or touches scene nodes. }
  TPreparedManholes=class
  private
    Positions,Normals:TStaticVec3Array;
    Tangents:specialize TArray<TVector4>;
    TexCoords:TStaticVec2Array;
    Indices:TStaticIndexArray;
    Bounds:TBox3D;
  public
    constructor Create(const Points:TManholeArray; EastScale:Single);
    function Consume:TAbstractChildNode;
  end;

function BuildManholeNode(const Points:TManholeArray; EastScale:Single):TAbstractChildNode;
implementation
uses SysUtils, Math, CastleRenderOptions, CastleEffectSharing, Osm3dRiderShadow;
const BASE='castle-data:/Osm3d/resources/textures/Manholes/';
function Texture(const S:string):TImageTextureNode;
var P:TTexturePropertiesNode;
begin
  Result:=TImageTextureNode.Create;Result.SetUrl([BASE+S+'.png']);
  Result.RepeatS:=False;Result.RepeatT:=False;
  P:=TTexturePropertiesNode.Create;P.GenerateMipMaps:=True;
  P.AnisotropicDegree:=8;Result.TextureProperties:=P;
end;
constructor TPreparedManholes.Create(const Points:TManholeArray;EastScale:Single);
var
  I,J,First,Corners,K,Vertices,Triangles:Integer;
  M:TManhole;U,V,P,N:TVector3;S,T,TX,TY,Angle:Single;Tangent:TVector4;
begin
  inherited Create;
  Bounds:=TBox3D.Empty;
  Vertices:=0;Triangles:=0;
  for I:=0 to High(Points) do begin
    K:=Points[I].Kind;
    if (K<0) or (K>=MANHOLE_COUNT) then Continue;
    if K<=2 then Corners:=24 else Corners:=4;
    Inc(Vertices,Corners);Inc(Triangles,Corners-2);
  end;
  SetLength(Positions,Vertices);SetLength(Normals,Vertices);
  SetLength(Tangents,Vertices);SetLength(TexCoords,Vertices);
  SetLength(Indices,Triangles*4);
  First:=0;K:=0;
  for I:=0 to High(Points) do begin
    M:=Points[I];if (M.Kind<0)or(M.Kind>=MANHOLE_COUNT) then Continue;
    ManholeAxes(M,U,V);U:=U*(MANHOLE_SIZES[M.Kind].X*0.5);
    V:=V*(MANHOLE_SIZES[M.Kind].Y*0.5);
    N:=Vector3(M.Normal.X/EastScale,M.Normal.Y,M.Normal.Z).Normalize;
    { The tangent is constant over a cover, including on a grade. Use
      the same +1 handedness as CGE's generated tangent and apply the
      east scale to the surface axis, inversely to its normal. }
    Tangent:=Vector4(Vector3(U.X*EastScale,U.Y,U.Z).Normalize,1);
    { The depth / ray visibility paths can see solid geometry even where
      the colour pass discards alpha. Bare circular covers therefore need
      a circular outline. Keep gratings and concrete surrounds rectangular.
      All covers remain in the same indexed batch. }
    if M.Kind in [0,1,2] then Corners:=24 else Corners:=4;
    for J:=0 to Corners-1 do begin
      if Corners>4 then begin
        Angle:=(2*Pi/Corners)*J;
        S:=0.5+0.5*Cos(Angle);T:=0.5-0.5*Sin(Angle);
      end else case J of
        0:begin S:=0;T:=0 end;1:begin S:=0;T:=1 end;
        2:begin S:=1;T:=1 end;else begin S:=1;T:=0 end;
      end;
      P:=M.Position+U*(S*2-1)+V*(T*2-1);P.X:=P.X*EastScale;
      Positions[First+J]:=P;Normals[First+J]:=N;
      Tangents[First+J]:=Tangent;
      Bounds.Include(P);
      TX:=((M.Kind mod 4)*256+4+S*248)/1024;
      TY:=((M.Kind div 4)*256+4+T*248)/1024;
      TexCoords[First+J]:=Vector2(TX,TY);
      if J>=2 then begin
        Indices[K]:=First;Indices[K+1]:=First+J-1;Indices[K+2]:=First+J;Indices[K+3]:=-1;
        Inc(K,4);
      end;
    end;
    Inc(First,Corners);
  end;
end;

function BuildManholeNode(const Points:TManholeArray;EastScale:Single):TAbstractChildNode;
var Data:TPreparedManholes;
begin
  Data:=TPreparedManholes.Create(Points,EastScale);
  try Result:=Data.Consume finally Data.Free end;
end;

function TPreparedManholes.Consume:TAbstractChildNode;
var
  Shape:TShapeNode;Geo:TIndexedFaceSetNode;Coord:TCoordinateNode;
  Normal:TNormalNode;UV:TTextureCoordinateNode;App:TAppearanceNode;
  Mat:TPhysicalMaterialNode;Eff:TRiderShadowGroundEffect;Frag:TEffectPartNode;
  Tangent:TTangentNode;
begin
  Result:=nil;if Length(Positions)=0 then Exit;
  Shape:=TShapeNode.Create(MANHOLE_SHAPE_NAME);Geo:=TIndexedFaceSetNode.Create;
  Shape.Geometry:=Geo;
  Coord:=TCoordinateNode.Create;Normal:=TNormalNode.Create;UV:=TTextureCoordinateNode.Create;
  Geo.Coord:=Coord;Geo.Normal:=Normal;Geo.TexCoord:=UV;
  Geo.Solid:=True;Geo.NormalPerVertex:=True;
  Geo.MetadataBoolean['castle.staticMeshWorker']:=True;
  ConsumeStaticField(Coord.FdPoint,Positions);ConsumeStaticField(Normal.FdVector,Normals);
  ConsumeStaticField(UV.FdPoint,TexCoords);ConsumeStaticField(Geo.FdCoordIndex,Indices);
  Tangent:=TTangentNode.Create;
  if not Tangent.FdVector.Items.InternalAdoptArray(Tangents) then begin
    Tangent.FdVector.Send(Tangents);Tangents:=nil;
  end;
  Geo.Tangent:=Tangent;
  Shape.BBox:=Bounds.Grow(0.005);
  App:=TAppearanceNode.Create;Mat:=TPhysicalMaterialNode.Create;
  Mat.BaseColor:=Vector3(1,1,1);Mat.Metallic:=1;Mat.Roughness:=1;
  Mat.BaseTexture:=Texture('manholes_color');
  Mat.MetallicRoughnessTexture:=Texture('manholes_orm');
  App.Material:=Mat;App.AlphaMode:=amMask;App.AlphaCutoff:=0.5;
  App.ShadowCaster:=False;
  { Appearance normal map selects the per-material height scale; a Material
    NormalTexture would instead use the scene's global parallax scale. }
  App.NormalMap:=Texture('manholes_normal_height');
  App.HeightMapScale:=0.002; { atlas UV: shallow millimetre relief }
  Shape.Appearance:=App;
  Eff:=TRiderShadowGroundEffect.Create;Eff.Language:=slGLSL;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Frag:=TEffectPartNode.Create;Frag.ShaderType:=stFragment;
  Frag.Contents:=RIDER_SHADOW_GLSL+#10+
    'vec4 position_eye_to_world_space(vec4 position_eye);'+#10+
    'vec3 direction_eye_to_world_space(vec3 direction_eye);'+#10+
    'vec3 mh_normal, mh_view, mh_albedo;'+#10+
    'float mh_metal, mh_rough;'+#10+
    'void PLUG_fragment_eye_space(const vec4 p, inout vec3 n) {'+#10+
    '  if (dot(p.xyz,p.xyz)>22500.0) discard;'+#10+
    '  gc_riderPosition=position_eye_to_world_space(p).xyz;'+#10+
    '  gc_riderRelativePosition=position_eye_to_world_space(vec4(p.xyz,0.0)).xyz;'+#10+
    '  mh_view=normalize(direction_eye_to_world_space(-p.xyz));'+#10+
    '}'+#10+
    { Capture CGE's already decoded base colour, mapped normal and ORM values,
      after the built-in texture plugs. PBR ignores light AmbientIntensity:
      direct lights alone leave a rough metal without its broad sky reflection.
      This cheap outdoor hemisphere follows the world's lighting conventions,
      adds no texture reads, and is attenuated by the shared shadow receiver. }
    'void PLUG_main_texture_apply(inout vec4 color, const vec3 normal) {'+#10+
    '  mh_albedo=color.rgb;'+#10+
    '  mh_normal=normalize(direction_eye_to_world_space(normal));'+#10+
    '}'+#10+
    'void PLUG_material_metallic_roughness(inout float metal, inout float rough) {'+#10+
    '  mh_metal=clamp(metal,0.0,1.0); mh_rough=clamp(rough,0.0,1.0);'+#10+
    '}'+#10+
    'void PLUG_material_occlusion(inout vec4 color) {'+#10+
    '  // Crests polished by traffic retain their image contrast even in'+#10+
    '  // shade. The oxide in the grooves still tints the diffuse component.'+#10+
    '  float lightness=dot(mh_albedo,vec3(.27,.64,.09));'+#10+
    '  float wear=smoothstep(.004,.064,lightness);'+#10+
    '  float exposed=mh_metal*(.38+.62*wear);'+#10+
    '  vec3 sky=vec3(.52,.595,.69), earth=vec3(.14,.125,.11);'+#10+
    '  vec3 diffuse=mix(earth,sky,clamp(mh_normal.y*.5+.5,0.,1.));'+#10+
    '  float mu=clamp(dot(mh_normal,mh_view),0.,1.);'+#10+
    '  float r=2.*mu*mh_normal.y-mh_view.y;'+#10+
    '  float rough2=mh_rough*mh_rough;'+#10+
    '  float h=mix(smoothstep(-.28,.56,r),.50,rough2);'+#10+
    '  vec3 environment=mix(earth,sky,h);'+#10+
    '  vec3 iron=mix(mh_albedo,vec3(lightness),.77);'+#10+
    '  vec3 f0=iron*(1.75+1.38*wear);'+#10+
    '  vec3 sheen=mix(f0,max(f0,vec3(.29+.22*wear)),pow(1.-mu,5.));'+#10+
    '  color.rgb+=mh_albedo*diffuse*(1.-exposed)+sheen*environment*(1.-.49*rough2);'+#10+
    '}'+#10;
  Eff.SetParts([Frag]);Eff.SetGroundFragment(Frag);App.SetEffects([Eff]);
  ShareEffectProgram(Eff);
  Result:=Shape;
end;
end.

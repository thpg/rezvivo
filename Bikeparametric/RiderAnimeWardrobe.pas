{ Accents and rest-space patterns for street clothing. The look belongs
  to a crowd identity. A separate light response uses the cycling helmet. }
unit RiderAnimeWardrobe;
{$mode objfpc}{$H+}
interface
uses X3DNodes,CastleVectors;

const
  AnimeClothCommon =
    'uniform float rsAnimeFace;uniform vec4 raOutfit;'#10+
    'bool raDressed(){return rsAnimeFace*raOutfit.w>.5;}'#10+
    'const vec3 raCream=vec3(.94,.876,.744);'#10+
    'const vec3 raNavy=vec3(.019,.032,.090);'#10+
    'const vec3 raGold=vec3(1.,.52,.092);'#10+
    'vec3 raClothColor=vec3(0.);float raCrease=0.;'#10+
    'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){'#10+
    ' if(!raDressed())return;'#10+
    ' vec3 k=vec3(.29,.62,.09);'#10+
    ' float light=dot(c.rgb,k)/max(.018,dot(raClothColor,k));'#10+
    ' float plane=.576+.261*smoothstep(.35,.52,light)+.162*smoothstep(.78,.93,light);'#10+
    ' plane=mix(plane,.86,.64*raCrease);'#10+
    ' vec3 painted=raClothColor*mix(vec3(.84,.80,1.),vec3(1.05,1.,.98),plane)*plane;'#10+
    ' c.rgb=mix(c.rgb,painted,.87+.08*raCrease);'#10+
    '}'#10;
  AnimeFabricFS=AnimeClothCommon+{$I RiderAnimeFabric.glsl.inc};
  AnimeShoeFS=AnimeClothCommon+{$I RiderAnimeShoe.glsl.inc};

procedure BindAnimeOutfit(E:TEffectNode;const Preset:String);
procedure SetAnimeOutfit(Parent:TX3DNode;const Accent:TVector4);

procedure BindAnimeHelmet(const Root:TX3DNode);

implementation
uses CastleRenderOptions,SceneDaylight,X3DFields,RiderShaderSharing,ActorScreenMaterial;

procedure BindAnimeHelmet(const Root:TX3DNode);
const
  { The stock helmet stores vents, straps and the shell in one texture.
    Resolve the shell from its material, preserving custom paint and the
    ambient exposure of the actual ride. No added draw or style variant. }
  { The painted jaw is shorter, so the bottom of the stock webbing
    must follow it. Offset the clasp in the same 14.5 degree axes as
    the existing helmet fitting code. Keep the two anchors fixed. }
  ShellVS=
    'uniform float rsAnimeFace;'#10+
    'void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n){'#10+
    ' if(rsAnimeFace<.5 || p.y>=-.010)return;'#10+
    ' float t=clamp((-p.y-.010)/.066,0.,1.);'#10+
    ' float r=t*t*(3.-2.*t);float dr=-6.*t*(1.-t)/.066;'#10+
    ' vec3 fit=vec3(-.074*p.x,.0136,.0036);'#10+
    ' p.xyz+=r*fit;'#10+
    ' n.x/=1.-.055*r;'#10+
    ' n.y=(n.y-dr*(fit.x*n.x+fit.z*n.z))/(1.+fit.y*dr);'#10+
    ' n=normalize(n);'#10+
    '}'#10;
  ShellFS=
    'uniform float rsAnimeFace;vec3 raShell=vec3(0.);'#10+
    'vec3 direction_eye_to_world_space(vec3 direction_eye);'#10+
    'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){raShell=c.rgb;}'#10+
    'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){'#10+
    ' if(rsAnimeFace<.5)return;'#10+
    ' vec3 k=vec3(.29,.62,.09);'#10+
    ' float albedo=dot(raShell,k);'#10+
    ' float bright=dot(max(c.rgb,vec3(0.)),k);'#10+
    ' float sun=smoothstep(.04,.65,bright/max(albedo,.025));'#10+
    ' vec3 N=normalize(n);vec3 W=direction_eye_to_world_space(N);'#10+
    ' float side=abs(dot(N,normalize(v.xyz)));'#10+
    ' float plane=smoothstep(-.019,.019,W.y+.16);'#10+
    ' float key=smoothstep(.485,.531,dot(N,vec3(-.672,.730,.118)));'#10+
    ' float edge=smoothstep(.11,.198,side)*(1.-smoothstep(.240,.321,side));'#10+
    ' float band=smoothstep(.038,.215,side);'#10+
    ' vec3 shell=raShell*mix(vec3(.32,.33,.41),vec3(1.07,1.,.945),plane);'#10+
    ' shell+=vec3(.452,.453,.466)*(key*.87+edge*.649);'#10+
    ' shell*=.28+.72*band;'#10+
    ' float coat=smoothstep(.026,.197,albedo);'#10+
    ' c.rgb=mix(c.rgb,shell*sun,.91*coat*smoothstep(.02,.16,sun));'#10+
    '}'#10+PortraitDetailSurfaceFS;
var
  Shell:TX3DNode;
  App:TAppearanceNode;
  E:TEffectNode;
  V,F:TEffectPartNode;
  I:Integer;
begin
  if Root=nil then Exit;
  Shell:=Root.FindNode(TShapeNode,'RoadHelmetShell_Primitive0',[fnNilOnMissing]);
  if (Shell=nil) or not (TShapeNode(Shell).Appearance is TAppearanceNode) then Exit;
  App:=TAppearanceNode(TShapeNode(Shell).Appearance);
  for I:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[I].X3DName='RiderHelmetSurface' then Exit;
  E:=TEffectNode.Create('RiderHelmetSurface');
  E.Language:=slGLSL;
  E.UniformMissing:=umIgnore;
  BindAnimePortrait(E);
  E.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  V:=TEffectPartNode.Create;
  V.ShaderType:=stVertex;
  V.Contents:=ShellVS;
  F:=TEffectPartNode.Create;
  F.ShaderType:=stFragment;
  F.Contents:=ShellFS;
  E.SetParts([V,F]);
  ShareRiderEffect(E);
  App.FdEffects.Add(E);
end;

procedure BindAnimeOutfit(E:TEffectNode;const Preset:String);
var Kind:Single;
begin
  BindAnimePortrait(E);
  E.AddCustomField(TSFVec4f.Create(E,True,'raOutfit',TVector4.Zero));
  if Preset=''then Exit;
  if Preset='tank_top'then Kind:=1
  else if Preset='crop_top'then Kind:=2
  else if Preset='tshirt'then Kind:=3
  else if Preset='sweatshirt'then Kind:=4
  else if Preset='shorts'then Kind:=6
  else if Preset='short_skirt'then Kind:=7
  else if (Preset='trousers')or(Preset='jeans')then Kind:=8
  else if (Preset='cap')or(Preset='beanie')or(Preset='bucket')then Kind:=9
  else Kind:=5; { outerwear }
  E.AddCustomField(TSFFloat.Create(E,True,'raGarment',Kind));
end;

type
  TLookBinding=class
    Value:TVector4;
    procedure Apply(Node:TX3DNode);
  end;

procedure TLookBinding.Apply(Node:TX3DNode);
var I:Integer;A:TAppearanceNode;E:TEffectNode;Field:TX3DField;
begin
  A:=TAppearanceNode(Node);
  for I:=0 to A.FdEffects.Count-1 do begin
    if not (A.FdEffects[I] is TEffectNode)then Continue;
    E:=TEffectNode(A.FdEffects[I]);
    Field:=E.Field('raOutfit',False);
    if Field is TSFVec4f then TSFVec4f(Field).Send(Value);
  end;
end;

procedure SetAnimeOutfit(Parent:TX3DNode;const Accent:TVector4);
var Binding:TLookBinding;
begin
  if Parent=nil then Exit;
  { Only at actor creation. CharacterRender captures the values in the
    initial material block, even for actors sharing one wardrobe GLB. }
  Binding:=TLookBinding.Create;
  try
    Binding.Value:=Accent;
    Parent.EnumerateNodes(TAppearanceNode,@Binding.Apply,False);
  finally Binding.Free end;
end;
end.

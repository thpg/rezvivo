{ Accents and rest-space patterns for street clothing. The look belongs
  to a crowd identity. Cycling gear and ordinary materials keep weight 0. }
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

implementation
uses SceneDaylight,X3DFields;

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

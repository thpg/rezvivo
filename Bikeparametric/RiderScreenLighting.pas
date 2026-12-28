unit RiderScreenLighting;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}
interface

uses CastleVectors, CastleTransform, X3DNodes;

{ The viewport lends its existing RTX visibility image only while drawing live
  riders. Visibility attenuates the sun before BRDF integration / tone mapping;
  it must not multiply sky irradiance or the finished display colour. }
procedure AttachRiderScreenSun(Effect:TEffectNode;Owner:TCastleTransform);
procedure RegisterCopiedRiderScreenSun(Effect:TEffectNode;Owner:TCastleTransform);
procedure SetRiderScreenSun(Texture:Cardinal;const View:TVector4;Strength:Single);
procedure CollectRiderScreenReceivers(Candidates,Dest:TCastleTransformList);

var RiderScreenLightingEnabled:Boolean=True; { nonpersistent A/B diagnostic }

const RIDER_SCREEN_SUN_GLSL =
  'uniform sampler2D riderScreenShadow;uniform vec4 riderScreenView;'#10+
  'uniform float riderScreenStrength;'#10+
  'float riderSunVisibility(float groundShade){'#10+
  ' if(riderScreenStrength>0.0){'#10+
  '  vec2 uv=(gl_FragCoord.xy-riderScreenView.xy)/riderScreenView.zw;'#10+
  '  float shade=texture2D(riderScreenShadow,uv).r;'#10+
  '  float span=0.;'#10+
  '  /* PLUG: rider_shadow_diffusion (span) */'#10+
  // The R8 visibility image is nearest-filtered. Keep sample centres
  // on a fixed lattice and smoothly change the contribution of the
  // two rings. This filters sunlight only, not the skin or albedo.
  '  if(span>.48){'#10+
  '    vec2 h=1./riderScreenView.zw;'#10+
  '    float first=texture2D(riderScreenShadow,uv+h.x*vec2(1.,0.)).r'#10+
  '               +texture2D(riderScreenShadow,uv-h.x*vec2(1.,0.)).r'#10+
  '               +texture2D(riderScreenShadow,uv+h.y*vec2(0.,1.)).r'#10+
  '               +texture2D(riderScreenShadow,uv-h.y*vec2(0.,1.)).r;'#10+
  '    shade=mix(shade,.25*first,.61*smoothstep(.48,1.64,span));'#10+
  '    if(span>1.3){'#10+
  '      vec2 d=h*vec2(2.,2.),e=h*vec2(2.,-2.);'#10+
  '      float second=texture2D(riderScreenShadow,uv+d).r+texture2D(riderScreenShadow,uv-d).r'#10+
  '                  +texture2D(riderScreenShadow,uv+e).r+texture2D(riderScreenShadow,uv-e).r;'#10+
  '      shade=mix(shade,.25*second,.44*smoothstep(1.3,3.8,span));'#10+
  '    }'#10+
  '  }'#10+
  '  return 1.0-clamp(shade*riderScreenStrength,0.0,1.0);'#10+
  ' }'#10+
  ' return 1.0-0.92*clamp(groundShade,0.0,1.0);'#10+
  '}'#10;

implementation

uses SysUtils, Classes, Generics.Collections, CastleRenderInstance, X3DFields, CastleSceneCore, CastleRenderOptions,
  CastleInternalRenderer, CastleRendererInternalShader, CastleRendererInternalTextureEnv,
  {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif};

type
  TScreenSunTexture=class(TShaderTextureNode);
  TScreenSunResource=class(TSingleTextureResource)
  protected
    class function IsClassForTextureNode(ANode:TAbstractTextureNode):Boolean;override;
    procedure PrepareCore(const Options:TCastleRenderOptions);override;
    procedure UnprepareCore;override;
  public
    function Bind(const TextureUnit:Cardinal):Boolean;override;
    function Enable(const TextureUnit:Cardinal;Shader:TShader;const Env:TTextureEnv):Boolean;override;
  end;
  TSunBinding=class
    Owner:TCastleTransform;
    Active:Boolean;
    View:TSFVec4f;
    Strength:TSFFloat;
    procedure Gone(const Node:TX3DNode);
  end;

type TSceneBindings=specialize TDictionary<TObject,TFPList>;
var ByScene:TSceneBindings;ActiveBindings:TFPList;Lock:TRTLCriticalSection;CurrentTexture:Cardinal;

class function TScreenSunResource.IsClassForTextureNode(ANode:TAbstractTextureNode):Boolean;
begin Result:=ANode is TScreenSunTexture end;
procedure TScreenSunResource.PrepareCore(const Options:TCastleRenderOptions);
begin end;
procedure TScreenSunResource.UnprepareCore;
begin end; { borrowed: the RTX backend owns its lifetime }
function TScreenSunResource.Bind(const TextureUnit:Cardinal):Boolean;
begin
  glActiveTexture(GL_TEXTURE0+TextureUnit);glBindTexture(GL_TEXTURE_2D,CurrentTexture);
  Result:=True;
end;
function TScreenSunResource.Enable(const TextureUnit:Cardinal;Shader:TShader;const Env:TTextureEnv):Boolean;
begin Result:=Bind(TextureUnit) end;

procedure TSunBinding.Gone(const Node:TX3DNode);
var Items:TFPList;
begin
  EnterCriticalSection(Lock);
  try
    if Active then ActiveBindings.Remove(Self);
    if ByScene.TryGetValue(Owner,Items) then begin
      Items.Remove(Self);
      if Items.Count=0 then begin ByScene.Remove(Owner);Items.Free end;
    end;
  finally LeaveCriticalSection(Lock) end;
  Free;
end;

procedure RegisterCopiedRiderScreenSun(Effect:TEffectNode;Owner:TCastleTransform);
var I:Integer;F:TX3DField;View:TSFVec4f;Strength:TSFFloat;B:TSunBinding;Items:TFPList;
begin
  if (Effect.InterfaceDeclarations=nil) or (Owner=nil) then Exit;
  View:=nil;Strength:=nil;
  for I:=0 to Effect.InterfaceDeclarations.Count-1 do begin
    F:=Effect.InterfaceDeclarations[I].Field;
    if (F is TSFVec4f) and (F.X3DName='riderScreenView') then View:=TSFVec4f(F);
    if (F is TSFFloat) and (F.X3DName='riderScreenStrength') then Strength:=TSFFloat(F);
  end;
  if (View=nil) or (Strength=nil) then Exit;
  View.InternalRenderPassUniform:=True;Strength.InternalRenderPassUniform:=True;
  B:=TSunBinding.Create;B.Owner:=Owner;B.View:=View;B.Strength:=Strength;
  Effect.AddDestructionNotification(@B.Gone);
  EnterCriticalSection(Lock);
  try
    if not ByScene.TryGetValue(Owner,Items) then begin Items:=TFPList.Create;ByScene.Add(Owner,Items) end;
    Items.Add(B);
  finally LeaveCriticalSection(Lock) end;
end;

procedure AttachRiderScreenSun(Effect:TEffectNode;Owner:TCastleTransform);
begin
  Effect.AddCustomField(TSFFloat.Create(Effect,True,'riderScreenStrength',0));
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'riderScreenView',Vector4(0,0,1,1)));
  Effect.AddCustomField(TSFNode.Create(Effect,True,'riderScreenShadow',
    [TShaderTextureNode],TScreenSunTexture.Create));
  RegisterCopiedRiderScreenSun(Effect,Owner);
end;

procedure SetRiderScreenSun(Texture:Cardinal;const View:TVector4;Strength:Single);
var I:Integer;B:TSunBinding;
begin
  CurrentTexture:=Texture;if Texture=0 then Strength:=0;
  EnterCriticalSection(Lock);
  try
    for I:=0 to ActiveBindings.Count-1 do begin
      B:=TSunBinding(ActiveBindings[I]);
      if B.Strength.Value<>Strength then B.Strength.Send(Strength);
      if (Strength>0) and not TVector4.PerfectlyEquals(B.View.Value,View) then B.View.Send(View);
    end;
  finally LeaveCriticalSection(Lock) end;
end;

procedure CollectRiderScreenReceivers(Candidates,Dest:TCastleTransformList);
var I:Integer;Node:TCastleTransform;
  function MarkScene(Scene:TObject):Boolean;
  var Items:TFPList;J:Integer;B:TSunBinding;
  begin
    Result:=(Scene<>nil) and ByScene.TryGetValue(Scene,Items);
    if Result then for J:=0 to Items.Count-1 do begin
      B:=TSunBinding(Items[J]);
      if not B.Active then begin B.Active:=True;ActiveBindings.Add(B) end;
    end;
  end;
  function Receives(Root:TCastleTransform):Boolean;
  var J:Integer;Instance:ICastleRenderInstanceSource;
  begin
    if not (Root.Exists and Root.Visible) then Exit(False);
    Result:=MarkScene(Root);
    if Supports(Root,ICastleRenderInstanceSource,Instance) then
      if MarkScene(Instance.InstanceScene) then Result:=True;
    for J:=0 to Root.Count-1 do if Receives(Root[J]) then Result:=True;
  end;
begin
  Dest.Clear;
  EnterCriticalSection(Lock);
  try
    for I:=0 to ActiveBindings.Count-1 do TSunBinding(ActiveBindings[I]).Active:=False;
    ActiveBindings.Clear;
    if Candidates<>nil then for I:=0 to Candidates.Count-1 do begin
      Node:=Candidates[I];
      if Node.ExistsInRoot and Receives(Node) then Dest.Add(Node);
    end;
  finally LeaveCriticalSection(Lock) end;
end;

initialization
  InitCriticalSection(Lock);ByScene:=TSceneBindings.Create;ActiveBindings:=TFPList.Create;
  TTextureResource.RegisterClass(TScreenSunResource);
end.

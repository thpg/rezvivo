program RiderSharedShadowTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, CastleBoxes, CastleScene, CastleTransform, X3DNodes,
  X3DFields, CharacterRender, RiderScreenLighting, SceneDaylight;
var
  World: TCastleRootTransform;
  A, B: TCharacterRenderInstance;
  Group: TCastleTransform;
  Scene: TCastleScene;
  Effect: TEffectNode;
  Asset: ICharacterRenderAsset;
  Casters, Draw: TCastleTransformList;
  View: TSFVec4f;
  Strength,Thermal: TSFFloat;
procedure Check(Condition: Boolean; const Message: string);
begin
  if not Condition then raise Exception.Create(Message);
end;
begin
  World:=TCastleRootTransform.Create(nil);
  Casters:=TCastleTransformList.Create(False);
  Draw:=TCastleTransformList.Create(False);
  Effect:=TEffectNode.Create;
  try
    Scene:=TCastleScene.Create(nil);
    Scene.Load(TX3DRootNode.Create,True);
    Asset:=TCharacterRenderAsset.Create(Scene,Scene,TBox3D.Empty);
    AttachRiderScreenSun(Effect,Scene);
    BindWinterKit(Effect);
    Thermal:=Effect.Field('rsWinterKit') as TSFFloat;
    Check(Thermal.InternalRenderPassUniform,'season baked into rider pose');
    Strength:=Effect.Field('riderScreenStrength') as TSFFloat;
    View:=Effect.Field('riderScreenView') as TSFVec4f;
    Check(Strength.InternalRenderPassUniform and View.InternalRenderPassUniform,
      'pass uniforms would be captured into a pose packet');
    Group:=TCastleTransform.Create(World);
    World.Add(Group);
    A:=TCharacterRenderInstance.Create(World);
    Group.Add(A);
    A.Bind(Asset);
    B:=TCharacterRenderInstance.Create(World);
    World.Add(B);
    B.Bind(Asset);
    Casters.Add(Group);
    Casters.Add(B);
    CollectRiderScreenReceivers(Casters,Draw);
    Check((Draw.Count=2) and (Draw[0]=Group) and (Draw[1]=B),'shared scene missing from the material pass');
    SetDaylightSeason(0.75,False);
    Check(Thermal.Value>0.99,'paused winter kit');
    SetDaylightSeason(0.25,False);
    Check(Thermal.Value<0.01,'paused summer kit');
    SetRiderScreenSun(1,Vector4(10,20,960,540),0.75);
    Check((Strength.Value=0.75) and (View.Value.Z=960),'pass values missing on shared scene');
    SetRiderScreenSun(0,Vector4(0,0,1,1),0);
    Check(Strength.Value=0,'visibility from a previous pass remains active');
    A.Exists:=False;
    CollectRiderScreenReceivers(Casters,Draw);
    Check((Draw.Count=1) and (Draw[0]=B),'hidden actor selected');
    Effect.Free;
    Effect:=nil;
    CollectRiderScreenReceivers(Casters,Draw);
    Check(Draw.Count=0,'destroyed material still selected');
    WriteLn('PASS two character instances, one detached material, visibility and destruction');
  finally
    Effect.Free;
    Draw.Free;
    Casters.Free;
    World.Free;
    Asset:=nil;
  end;
end.

unit GameRideRenderer;

{$I castleconf.inc}

interface

uses Classes, GameWheelContacts, CastleVectors, CastleTransform, BikeParametric, GameGraphicsOptions,
  GameLocalRiderRuntime, GameBrakeBatteries, GameLocalBots, GameRemoteRiders, GameVehicleTraffic,
  GameAmbientPeople, GameDreamWorldScene, Osm3dStreamingMap, Osm3dImpostorCache,
  Osm3dRiderShadow, Osm3dShadowPolicy, Osm3dWaterWake;

type
  { One visual update. Contains no borrowed actor or GPU pointers. A camera
    update while paused is also a new visual update. }
  TRideVisualState = record
    Values:TGraphicsValues;
    Revision:Cardinal;
    HaveSun:Boolean;
    Sun, SkySun:TVector3;
    CameraPosition:TVector3;
    Wakes:TWaterWakeFrame;
  end;

  { Borrowed only during visual preparation. The atlas belongs to the ride.
    GPU objects are bound and released by the viewport on its GL thread. }
  TRideSceneSources = record
    View:TOsmImpostorViewport;
    Map:TOsm3dStreamingMap;
    Dream:TDreamWorldVisual;
    Bike:TBikeInstance;
    Batteries:TBrakeBatteries;
    LocalBots:TLocalBots;
    BotBikes,TestBikes:TList;
    OnCollectReflectionActors:TNotifyEvent;
    Remote:TRemoteRidersManager;
    People:TAmbientPeople;
    Traffic:TVehicleTraffic;
    WorldReady, Terrain, Riders, FocusOnly:Boolean;
    SharedShadows, Shadows, WorldShadows, PreparingPrograms:Boolean;
    DrawWorld:Boolean;
    ShadowPlan:TShadowPlan;
    FrontValid,RearValid:Boolean;
    Front,Rear:TVector3;
  end;

procedure PlanRideFrame(const Frame:TRideVisualState;var Scene:TRideSceneSources);
procedure CollectRideReflectionActors(const Scene:TRideSceneSources;
  const Locals:array of TLocalRiderRuntime);

function RideWheelContacts(const Frame: TRideVisualState; const Scene: TRideSceneSources;
  const Locals: array of TLocalRiderRuntime): TWheelContacts;

procedure PrepareRideFrame(const Frame:TRideVisualState; const Scene:TRideSceneSources;
  const Locals:array of TLocalRiderRuntime; var Atlas:TRiderShadowAtlas);
procedure ReleaseRideRenderer(View:TOsmImpostorViewport;var Atlas:TRiderShadowAtlas);

implementation

uses SysUtils, GamePhysicalAgent, SceneDaylight, CharacterActors, Osm3dStudioSettings, Osm3dWorldVisibility, Osm3dSunSky,
  Osm3dRtxMaterials, Osm3dRoadMaterial, FreezeDiagLog;

function RideWheelContacts(const Frame: TRideVisualState; const Scene: TRideSceneSources;
  const Locals: array of TLocalRiderRuntime): TWheelContacts;
var
  I: Integer;
  A: TLocalBotAgent;
  Direction: TVector3;

  function Riding(B: TBikeInstance): Boolean; inline;
  begin
    Result := Assigned(B) and not B.OnFoot and not B.OnCatamaran and Assigned(B.Group) and
      B.Group.ExistsInRoot and B.Group.Visible;
  end;

  procedure AddLive(B: TBikeInstance; Agent: TPhysicalAgent);
  begin
    if not Assigned(Agent) or not Assigned(Agent.State) then Exit;
    with Agent.State do
      if FrontGroundPointValid and RearGroundPointValid and Riding(B) then
        Result.Add(Frame.CameraPosition, Direction, FrontGroundPoint, RearGroundPoint);
  end;

begin
  Result := Default(TWheelContacts);
  if not Scene.Riders or not Assigned(Scene.View) or
     not Assigned(Scene.View.Camera) then Exit;
  Direction := Scene.View.Camera.WorldDirection;
  if Scene.FrontValid and Scene.RearValid and Riding(Scene.Bike) then
    Result.Add(Frame.CameraPosition, Direction, Scene.Front, Scene.Rear);
  for I := 1 to High(Locals) do
    if Assigned(Locals[I]) then AddLive(Locals[I].Bike, Locals[I].Agent);
  if Assigned(Scene.LocalBots) then
    for I := 0 to Scene.LocalBots.Bikes.Count - 1 do
    begin
      if I >= Scene.LocalBots.Agents.Count then Break;
      A := TLocalBotAgent(Scene.LocalBots.Agents[I]);
      if Assigned(A) and A.Visible then
        AddLive(TBikeInstance(Scene.LocalBots.Bikes[I]), A);
    end;
  if Assigned(Scene.Remote) then
    for I := 0 to Scene.Remote.RemoteVisualCount - 1 do
      AddLive(Scene.Remote.BikeAtIndex(I), Scene.Remote.AgentAtIndex(I));
end;

function MountedTiles(Map:TOsm3dStreamingMap):QWord;
var Batch:TCacheBatch; Tile:TCacheTile;
begin
  Result:=2166136261;
  if Map=nil then Exit;
  for Batch in Map.RootBlocks do
    for Tile in Batch.Tiles do
      if Tile.Active then Result:=(Result xor Tile.MountGen)*16777619;
end;

function ShadowRevision(Tiles:QWord;ScreenRays:Boolean):QWord;
begin
  { Ray queries filter the fixed scene per frame. Legacy screen bridges
    account for visibility in their mesh revisions. The raster cache
    needs the layer revision here to invalidate its projected images. }
  Result:=Tiles xor QWord(Ord(RenderTreesActive)) xor
    (QWord(Ord(ProceduralVegetationActive)) shl 1);
  if not ScreenRays then Result:=Result xor WorldLayerRevision;
end;

procedure CollectRideReflectionActors(const Scene:TRideSceneSources;
  const Locals:array of TLocalRiderRuntime);
var I:Integer;
  procedure Add(Bike:TBikeInstance);
  begin
    if (Bike<>nil) and not Bike.OnFoot and (Bike.Scene<>nil) and
      Bike.Group.Visible and Bike.Scene.ExistsInRoot and Bike.Scene.Visible and
       { Frame paint reaches 2.3 m. Allow another 2.3 m for the full
         bike about its root. Only cull receivers, never ray casters. }
       Scene.View.ReflectionActorInRange(Bike.Group,4.6) then
      Scene.View.AddReflectionActor(Bike.Scene);
  end;
begin
  Scene.View.BeginReflectionActors;
  try
    if not Scene.Riders then Exit;
    Add(Scene.Bike);
    for I:=1 to High(Locals) do Add(Locals[I].Bike);
    if Scene.BotBikes<>nil then
      for I:=0 to Scene.BotBikes.Count-1 do Add(TBikeInstance(Scene.BotBikes[I]));
    if Scene.Remote<>nil then
      for I:=0 to Scene.Remote.RemoteVisualCount-1 do Add(Scene.Remote.BikeAtIndex(I));
    if Scene.TestBikes<>nil then
      for I:=0 to Scene.TestBikes.Count-1 do Add(TBikeInstance(Scene.TestBikes[I]));
  finally
    Scene.View.EndReflectionActors;
  end;
end;

procedure CollectCasters(Atlas:TRiderShadowAtlas;const Plan:TShadowPlan;
  const Scene:TRideSceneSources;const Locals:array of TLocalRiderRuntime);
var I:Integer; Rays:Boolean; Bike:TBikeInstance;
begin
  if Plan.World then begin
    if Scene.Dream<>nil then begin
      Scene.Dream.AppendShadowCasters(Atlas.WorldCasters);
      if Plan.Reflections or (Plan.Mode=shRayScreen) then
        Scene.Dream.AppendReflectionSurfaces(Atlas.WorldCasters);
    end else if Scene.Map<>nil then
      Scene.Map.AppendWorldShadowCasters(Atlas.WorldCasters);
  end;
  { Reflection actors are registered independently, including at night. }
  if Atlas.ReflectionOnly then Exit;
  if Scene.Riders then begin
    if Scene.Bike.Group.Visible then Atlas.Casters.Add(Scene.Bike.Group);
    for I:=1 to High(Locals) do begin
      Bike:=Locals[I].Bike;
      if (Bike<>nil) and Bike.Group.Exists and Bike.Group.Visible then Atlas.Casters.Add(Bike.Group);
    end;
    Rays:=Plan.Mode in [shRayAtlas,shRayScreen];
    if Scene.LocalBots<>nil then Scene.LocalBots.AppendShadowCasters(Atlas.Casters,Rays);
    if Scene.People<>nil then Scene.People.AppendShadowCasters(Atlas.Casters,Rays);
    if Scene.Remote<>nil then Scene.Remote.AppendShadowCasters(Atlas.Casters);
    if Scene.TestBikes<>nil then
      for I:=0 to Scene.TestBikes.Count-1 do Atlas.Casters.Add(TBikeInstance(Scene.TestBikes[I]).Group);
  end;
  if Scene.Traffic<>nil then Scene.Traffic.AppendShadowCasters(Atlas.Casters);
end;

procedure PlanRideFrame(const Frame:TRideVisualState;var Scene:TRideSceneSources);
begin
  { The colour target and the shadow backend must use the same plan,
    including the very first frame after a live switch. }
  Scene.DrawWorld:=not Scene.FocusOnly and Scene.Terrain and Scene.WorldReady and
    (Scene.View<>nil) and (Scene.View.Camera<>nil);
  Scene.ShadowPlan:=GraphicsShadowPlan(Frame.Values,Scene.DrawWorld and Scene.SharedShadows and
    Scene.Shadows and Frame.HaveSun and (Scene.Bike<>nil),Scene.WorldShadows);
end;

procedure SubmitShadows(const Frame:TRideVisualState;const Scene:TRideSceneSources;
  const Plan:TShadowPlan;Tiles:QWord;const Locals:array of TLocalRiderRuntime;
  var Atlas:TRiderShadowAtlas);
var Focus:TVector3;
begin
  { Prepare the normal atlas on load even for a night start. Daybreak and
    live toggles must reuse the sealed pose and caster variants. Once loaded,
    only reflections can require the ray scene while the sun is down. }
  if (Plan.Mode=shOff) or ((SunShadowWeight<=0) and not Scene.PreparingPrograms
    and not Plan.Reflections) then begin
    if Atlas<>nil then Atlas.Suspend;
    Exit;
  end;
  if Atlas=nil then Atlas:=TRiderShadowAtlas.Create;
  Atlas.BeginFrame(Plan,(SunShadowWeight<=0) and not Scene.PreparingPrograms,Scene.PreparingPrograms);
  if not Atlas.ReuseReflectionScene then begin
    if (Scene.Dream=nil) and not Scene.View.ImpostorCache and
       (Plan.Mode in [shCachedTrees,shRayAtlas,shRayScreen]) then Tiles:=MountedTiles(Scene.Map);
    Atlas.RtxRevision:=ShadowRevision(Tiles,Plan.Mode=shRayScreen);
    CollectCasters(Atlas,Plan,Scene,Locals);
  end;
  { Keep the ground probe on the bicycle when a cinematic camera moves away. }
  Atlas.AvatarReceiver:=Scene.Riders and Scene.Bike.Group.Visible;
  if Scene.FrontValid then begin
    Focus:=Scene.Front;
    if Scene.RearValid then Focus:=(Focus+Scene.Rear)*0.5;
  end else Focus:=Scene.Bike.Group.WorldTranslation;
  Atlas.SetGroundProbe(Scene.Front,Plan.World and Scene.Riders and
    Scene.Bike.Group.Visible and Scene.FrontValid,False);
  FreezeDiagSetLocation('PrepareRideFrame: shadow atlas');
  Atlas.Render(Scene.View,Focus,Frame.Sun,Scene.Bike.ShadowStrength);
  Scene.View.Rtx:=Atlas.RtxBackend;
end;

procedure PrepareRideFrame(const Frame:TRideVisualState; const Scene:TRideSceneSources;
  const Locals:array of TLocalRiderRuntime; var Atlas:TRiderShadowAtlas);
var View:TOsmImpostorViewport; Tiles,Revision:QWord;
    Plan:TShadowPlan;
begin
  View:=Scene.View;
  if Scene.DrawWorld and Scene.Riders and not Scene.FocusOnly and not Scene.PreparingPrograms then
    PresentWaterWakes(Frame.Wakes)
  else PresentWaterWakes(Default(TWaterWakeFrame));
  if Scene.Batteries<>nil then
    Scene.Batteries.Present(View,Locals,Scene.Riders and not Scene.FocusOnly and not Scene.PreparingPrograms);
  {$ifdef ANDROID}
  { Compile the upscaler before sealing the shader library even if the
    selected ride scale is 100%. Preview size never enters the settings. }
  if Scene.PreparingPrograms then View.ResolutionScale:=GraphicsResolutionScale(-33)
  else
  {$endif}
    View.ResolutionScale:=GraphicsResolutionScale(Frame.Values[goAntialiasing]);
  View.ResolutionSmoothing:=Frame.Values[goUpscaleSmoothing]<>0;
  View.Rtx:=nil;
  { Retain compatible pose programs while temporarily hiding the pass. }
  View.NativePosePrograms:=Scene.SharedShadows and (Frame.Values[goWorldShadows]=3)
    and (Scene.Shadows or (Atlas<>nil));
  View.ImpostorCache:=Frame.Values[goWorldCache]<>0;
  Plan:=Scene.ShadowPlan;

  Revision:=Frame.Revision;
  Tiles:=2166136261;
  if Scene.Dream<>nil then begin
    View.WorldRoot:=Scene.Dream.RenderRoot;
    Revision:=Revision xor (QWord(Scene.Dream.RenderRevision) shl 32);
  end else begin
    View.WorldRoot:=Scene.Map;
    if View.ImpostorCache then begin
      Tiles:=MountedTiles(Scene.Map);
      Revision:=(Revision xor Tiles)*16777619;
    end;
  end;
  View.WorldRevision(Revision);
  if Scene.Traffic<>nil then View.ExtraReflectionRoot:=Scene.Traffic.ReflectionRoot
  else View.ExtraReflectionRoot:=nil;
  if Plan.Reflections and Scene.Riders then
    View.OnCollectReflectionActors:=Scene.OnCollectReflectionActors
  else begin
    View.OnCollectReflectionActors:=nil;
    View.BeginReflectionActors;View.EndReflectionActors;
  end;
  SetSkySun(Frame.SkySun);
  if not (Plan.Mode in [shRayAtlas,shRayScreen]) then
    SetRtxMaterialPass(False,0,Vector4(0,0,1,1));
  { Ground queries support physics even when the viewport is suppressed. }
  if Scene.Map<>nil then Scene.Map.RenderGpuGround;
  if Scene.DrawWorld then RoadMaterialRender(Frame.CameraPosition);
  { Publish actor parameters once, before the first possible consumer.
    This includes the main viewport when there is no shadow pass. }
  FlushCharacterParameters;
  SubmitShadows(Frame,Scene,Plan,Tiles,Locals,Atlas);
end;

procedure ReleaseRideRenderer(View:TOsmImpostorViewport;var Atlas:TRiderShadowAtlas);
begin
  PresentWaterWakes(Default(TWaterWakeFrame));
  View.Rtx:=nil;
  View.OnCollectReflectionActors:=nil;
  View.NativePosePrograms:=False;
  View.WorldRoot:=nil;
  View.ExtraReflectionRoot:=nil;
  View.BeginReflectionActors;
  View.EndReflectionActors;
  FreeAndNil(Atlas);
end;

end.

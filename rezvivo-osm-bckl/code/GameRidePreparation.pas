unit GameRidePreparation;

{$I castleconf.inc}
{$modeswitch advancedrecords}

interface

uses CastleTimeUtils, fpjson, BikeParametric, GameRideRenderer, GameRiderShaderWarmup,
  GameWorldShaderCatalog, GameCharacterShaderCatalog, GameLocalRiderRuntime,
  GamePhysicalAgent, Osm3dRiderShadow;

type
  TRidePreparationStage=(rpPlayerModel,rpPlayerWarm,rpBots,rpBotsWarm,
    rpWalkers,rpSpectators,rpPeopleWarm,rpVehicles,rpWorldPrograms,rpWorldCatalog);
  TRideLoadStage=(rlRider,rlRiders,rlWalkers,rlSpectators,rlVehicles,
    rlCharacterPrograms,rlWorldPrograms,rlFinish);
  TRideLoadProgress=record
    Stage:TRideLoadStage;
    Completed,Total,Percent:Integer;
  end;

  TCanPrepareRide=function:Boolean of object;

  { Owned by one ride. Work is stepped with the GL context current, after
    the child viewport. Never keep scene pointers across route changes. }
  TRidePreparation=record
  private
    FLocalResourceWarmup:TRiderShaderWarmup;
    FLocalWarmIndex:Integer;
    FShaderCatalog:TWorldShaderCatalog;
    FCharacterShaderCatalog:TCharacterShaderCatalog;
    FSteppingCatalog:TCharacterShaderCatalog;
    FReady,FWorldPrepared,FSharedPrepared:Boolean;
    {$ifdef ANDROID}
    FMobileCatalogReady:Boolean;
    FMenuEpoch:QWord;
    {$endif}
    FEpoch:QWord;
    FPreparationMs:array[TRidePreparationStage] of Double;
    procedure ResetLocal;
    procedure PrepareWorld(const Scene:TRideSceneSources;Atlas:TRiderShadowAtlas);
    procedure PrepareLocal(const Scene:TRideSceneSources;Agent:TPhysicalAgent;
      const Locals:array of TLocalRiderRuntime);
    function PrepareCatalog(const Scene:TRideSceneSources;const CacheRoot:string):Boolean;
    function PrepareActors(const Scene:TRideSceneSources;WithBots:Boolean):Boolean;
  public
    procedure Start;
    procedure AttachLocal;
    procedure StartLocalCompute(Bike:TBikeInstance);
    procedure Stop;
    procedure DetachLocal;
    procedure WorldReleased;
    procedure ContextClosed;
    procedure Pause;
    procedure Resume;
    procedure Invalidate(const Reason:string);
    procedure InvalidateLocal(const Reason:string);
    procedure RecordTime(Stage:TRidePreparationStage;const Started:TTimerResult);
    function LocalReady(Count:Integer):Boolean;
    function CanPrepareOtherActors(LocalCount:Integer):Boolean;
    procedure Step(const Scene:TRideSceneSources;Agent:TPhysicalAgent;
      const Locals:array of TLocalRiderRuntime; Atlas:TRiderShadowAtlas;
      const CacheRoot:string;WithBots:Boolean;CanPrepare:TCanPrepareRide);
    function Progress(const Scene:TRideSceneSources;LocalCount:Integer;WithBots:Boolean):TRideLoadProgress;
    function Diagnostics:TJSONObject;
    property Ready:Boolean read FReady;
    property SharedShadowsPrepared:Boolean read FSharedPrepared;
  end;

implementation

uses {$ifdef ANDROID}CharacterActors,{$endif} SysUtils, Math, CastleInternalRenderer, CastleShaderPreparation, CastleGLUtils, CastleRenderPrimitives,
  CharacterModelLibrary, GameVectorMap, Osm3dStudioSettings, FreezeDiagLog, DebugLog,
  GameLocalBotProfile, GameAmbientPeople, Osm3dVehicleData;

procedure TRidePreparation.Start;
begin
  FillChar(FPreparationMs,SizeOf(FPreparationMs),0);
  BeginShaderPreparation('load ride');
  ContextClosed;
  {$ifdef MSWINDOWS}BeginCharacterImageCache;{$endif}
  FEpoch:=0;
end;

procedure TRidePreparation.StartLocalCompute(Bike:TBikeInstance);
var Started:TTimerResult;
begin
  if (FLocalResourceWarmup=nil) or (Bike=nil) or (FLocalWarmIndex<>0) then Exit;
  Started:=Timer;
  FLocalResourceWarmup.StartCompute(Bike.ReadRider);
  RecordTime(rpPlayerWarm,Started);
end;

procedure TRidePreparation.AttachLocal;
begin
  FLocalResourceWarmup:=TRiderShaderWarmup.Create;
  FLocalWarmIndex:=0;
end;

procedure TRidePreparation.Stop;
begin
  BeginShaderPreparation('leave ride');
  {$ifdef MSWINDOWS}EndCharacterImageCache;{$endif}
  FReady:=False;
  FreeAndNil(FShaderCatalog);
  { Building a sample bicycle can service a queued stop in BuildYield.
    Detach immediately. The active step still owns the partial model until
    its constructor (including its exception cleanup) has returned. }
  if (FCharacterShaderCatalog<>nil) and (FCharacterShaderCatalog=FSteppingCatalog) then begin
    FCharacterShaderCatalog.Invalidate;
    FCharacterShaderCatalog:=nil;
  end else FreeAndNil(FCharacterShaderCatalog);
end;

procedure TRidePreparation.DetachLocal;
begin
  FreeAndNil(FLocalResourceWarmup);
  {$ifdef ANDROID}
  { The ride has detached all actors. A retained definition owns the rig,
    fitted meshes and GL buffers, even after the last actor disappears. }
  PreparedCharacterDefinitions.Clear;
  ClearCharacterModelLibrary;
  {$endif}
end;

procedure TRidePreparation.WorldReleased;
begin
  FSharedPrepared:=False;
end;

procedure TRidePreparation.ContextClosed;
begin
  { Catalogs and warmup own their GL context callbacks. }
  {$ifdef ANDROID}FMenuEpoch:=0;{$endif}
  FWorldPrepared:=False;
  {$ifdef ANDROID}FMobileCatalogReady:=False;{$endif}
  FReady:=False;
  FSharedPrepared:=False;
  FLocalWarmIndex:=0;
end;

procedure TRidePreparation.ResetLocal;
begin
  FLocalWarmIndex:=0;
  if FLocalResourceWarmup<>nil then FLocalResourceWarmup.Finish;
end;

procedure TRidePreparation.InvalidateLocal(const Reason:string);
begin
  { The live skinning switch changes the character and the wheel spin
    effects together. The world and the other actors keep their programs. }
  BeginShaderPreparation(Reason);
  FReady:=False;
  if FCharacterShaderCatalog<>nil then FCharacterShaderCatalog.ResetLocalObservation;
  ResetLocal;
end;

procedure TRidePreparation.Invalidate(const Reason:string);
begin
  BeginShaderPreparation(Reason);
  {$ifdef ANDROID}FMobileCatalogReady:=False;{$endif}
  FReady:=False;
  FWorldPrepared:=False;
  FSharedPrepared:=False;
  FreeAndNil(FShaderCatalog);
  if FCharacterShaderCatalog<>nil then FCharacterShaderCatalog.Invalidate;
  ResetLocal;
  { Revisit actor bindings once, when PrepareWorld has the real lights and
    shadow inputs. Resetting every actor here as well repeats the work. }
end;

procedure TRidePreparation.Pause;
begin
  {$ifdef ANDROID}
  FMenuEpoch:=0;
  if FEpoch<>ShaderPreparationStatistics.Epoch then FReady:=False;
  {$endif}
  BeginShaderPreparation('menu');
  {$ifdef ANDROID}
  if FReady then FMenuEpoch:=ShaderPreparationStatistics.Epoch;
  {$endif}
  FReady:=False;
end;

procedure TRidePreparation.Resume;
begin
  if ShaderPreparationStatistics.Epoch=FEpoch then Exit;
  {$ifdef ANDROID}
  { A menu can use its own new programs. The sealed ride remains valid
    only if the menu was the sole transition in this same GL context.
    Context loss or an explicit invalidation always goes through warmup. }
  if (FMenuEpoch<>0) and (FMenuEpoch=ShaderPreparationStatistics.Epoch) and
     FMobileCatalogReady and FWorldPrepared then begin
    SealShaderPreparation;
    FEpoch:=FMenuEpoch;
    FMenuEpoch:=0;
    FReady:=True;
    Exit;
  end;
  FMenuEpoch:=0;
  {$endif}
  FReady:=False;
  FWorldPrepared:=False;
  ResetLocal;
end;

procedure TRidePreparation.RecordTime(Stage:TRidePreparationStage;const Started:TTimerResult);
begin
  FPreparationMs[Stage]:=FPreparationMs[Stage]+TimerSeconds(Timer,Started)*1000;
end;

function TRidePreparation.CanPrepareOtherActors(LocalCount:Integer):Boolean;
begin
  { Only during initial character preparation. The viewport and shadow
    inputs must already be set up. A nested GL traversal is never allowed. }
  Result:=LocalReady(LocalCount) or
    (FWorldPrepared and (FLocalResourceWarmup<>nil) and FLocalResourceWarmup.DriverBusy);
  {$ifdef ANDROID}Result:=Result and FMobileCatalogReady;{$endif}
end;

function TRidePreparation.LocalReady(Count:Integer):Boolean;
begin
  Result:=(FLocalResourceWarmup=nil) or (FLocalWarmIndex>=Max(1,Count));
end;

procedure TRidePreparation.PrepareLocal(const Scene:TRideSceneSources;Agent:TPhysicalAgent;
  const Locals:array of TLocalRiderRuntime);
var Bike:TBikeInstance;
begin
  if LocalReady(Length(Locals)) then Exit;
  if FLocalWarmIndex=0 then Bike:=Scene.Bike
  else begin
    Bike:=Locals[FLocalWarmIndex].Bike;
    Agent:=Locals[FLocalWarmIndex].Agent;
  end;
  if (Bike<>nil) and (Agent<>nil) and (Agent.Actor<>nil) then begin
    if not FLocalResourceWarmup.PrepareCompute(Bike.ReadRider) then Exit;
    if FWorldPrepared and (FLocalWarmIndex=0) and (FCharacterShaderCatalog<>nil) then begin
      if not FCharacterShaderCatalog.WarmLocal(FLocalResourceWarmup,Scene.View,
        Agent.Actor.Transform,Bike) then Exit;
    end else if not FLocalResourceWarmup.Step(Scene.View,Agent.Actor.Transform,
      Bike.Group,Bike.RiderScene) then Exit;
  end;
  Inc(FLocalWarmIndex);
  if LocalReady(Length(Locals)) then FLocalResourceWarmup.Finish;
end;

procedure TRidePreparation.PrepareWorld(const Scene:TRideSceneSources;Atlas:TRiderShadowAtlas);
begin
  PreparePrimitive2D;
  TCastleRenderUnlitMesh.PreparePrograms;
  PrepareVectorMapPrograms;
  Scene.View.ScreenSpaceAmbientOcclusionAvailable;
  if Atlas<>nil then Atlas.PreparePrograms;
  Scene.View.PreparePrograms;
  if Scene.Batteries<>nil then Scene.Batteries.WarmUp(Scene.View);
  if Scene.Map<>nil then Scene.Map.PrepareGpuPrograms;
  if Scene.Dream<>nil then Scene.Dream.InvalidatePrograms;
  ResetLocal;
  if Scene.LocalBots<>nil then Scene.LocalBots.InvalidateResources;
  if Scene.People<>nil then Scene.People.InvalidateResources;
  if Scene.Traffic<>nil then Scene.Traffic.InvalidateResources;
  if FCharacterShaderCatalog=nil then
    FCharacterShaderCatalog:=TCharacterShaderCatalog.Create(DefaultCacheRoot);
  FCharacterShaderCatalog.BeginLocalObservation;
  FWorldPrepared:=True;
end;

function TRidePreparation.PrepareActors(const Scene:TRideSceneSources;WithBots:Boolean):Boolean;
var Started:TTimerResult;
begin
  Result:=False;
  if WithBots and (Scene.LocalBots<>nil) then begin
    FreezeDiagSetLocation('Ride preparation: bot resources');
    Started:=Timer;
    try
      if not Scene.LocalBots.WarmResources then Exit;
    finally RecordTime(rpBotsWarm,Started) end;
  end;
  if Scene.People<>nil then begin
    FreezeDiagSetLocation('Ride preparation: pedestrian resources');
    Started:=Timer;
    try
      if not Scene.People.WarmResources then Exit;
    finally RecordTime(rpPeopleWarm,Started) end;
  end;
  if (Scene.Traffic<>nil) and not Scene.Traffic.ResourcesReady then begin
    FreezeDiagSetLocation('Ride preparation: vehicle resources');
    Started:=Timer;
    Scene.Traffic.PrepareNext;
    RecordTime(rpVehicles,Started);
    Exit;
  end;
  if (Scene.Dream<>nil) and not Scene.Dream.WarmPrograms(Scene.View) then Exit;
  if (FCharacterShaderCatalog=nil) or (FSteppingCatalog<>nil) then Exit;
  FSteppingCatalog:=FCharacterShaderCatalog;
  try
    if Scene.SharedShadows then Result:=FSteppingCatalog.Step(Scene.View,bsmNone)
    else Result:=FSteppingCatalog.Step(Scene.View,bsmCGE);
  finally
    if FSteppingCatalog=FCharacterShaderCatalog then FSteppingCatalog:=nil
    else begin
      Result:=False;
      FreeAndNil(FSteppingCatalog);
    end;
  end;
end;

function TRidePreparation.PrepareCatalog(const Scene:TRideSceneSources;const CacheRoot:string):Boolean;
var Started:TTimerResult;
begin
  Started:=Timer;
  try
    if FShaderCatalog=nil then
      FShaderCatalog:=TWorldShaderCatalog.Create(IncludeTrailingPathDelimiter(CacheRoot)+'atlas');
    Result:=FShaderCatalog.Step(Scene.View);
  finally RecordTime(rpWorldCatalog,Started) end;
end;

procedure TRidePreparation.Step(const Scene:TRideSceneSources;Agent:TPhysicalAgent;
  const Locals:array of TLocalRiderRuntime; Atlas:TRiderShadowAtlas;
  const CacheRoot:string;WithBots:Boolean;CanPrepare:TCanPrepareRide);
var Started:TTimerResult;
begin
  if not LocalReady(Length(Locals)) then begin
    FreezeDiagSetLocation('Ride preparation: local rider resources');
    Started:=Timer;
    PrepareLocal(Scene,Agent,Locals);
    RecordTime(rpPlayerWarm,Started);
  end;
  if FReady or not CanPrepare() then Exit;
  if not FWorldPrepared then begin
    Started:=Timer;
    PrepareWorld(Scene,Atlas);
    RecordTime(rpWorldPrograms,Started);
  end;
  if not LocalReady(Length(Locals)) then Exit;
  {$ifdef ANDROID}
  { The hidden world samples and the fitted crowd are the two large loads.
    Finish the samples first. Programs stay in the context library while
    the temporary atlases, their meshes and their textures can be dropped. }
  if not FMobileCatalogReady then begin
    if not PrepareCatalog(Scene,CacheRoot) or not CanPrepare() then Exit;
    FreeAndNil(FShaderCatalog);
    FMobileCatalogReady:=True;
    Exit;
  end;
  {$endif}
  if not PrepareActors(Scene,WithBots) then Exit;
  {$ifndef ANDROID}if not PrepareCatalog(Scene,CacheRoot) then Exit;{$endif}
  if CanPrepare() then begin
    {$if defined(MSWINDOWS) and not defined(OpenGLES)}
    if (RendererCache<>nil) and not RendererCache.FinishWarmupLinks then Exit;
    {$endif}
    {$ifdef MSWINDOWS}EndCharacterImageCache;{$endif}
    SealShaderPreparation;
    FEpoch:=ShaderPreparationStatistics.Epoch;
    FSharedPrepared:=Scene.SharedShadows and Scene.Shadows and (Atlas<>nil) and Atlas.WorldShadows;
    FReady:=True;
    Logger.Info('[Shaders] Scene library ready; runtime compilation disabled');
  end;
end;

function TRidePreparation.Progress(const Scene:TRideSceneSources;
  LocalCount:Integer;WithBots:Boolean):TRideLoadProgress;
var
  P:TRideLoadProgress;
  Stages,LocalSteps,LocalDone:Integer;
  CompletedStages:Double;

  { A stage has the same span regardless of how many models it contains.
    Count completed items, including work done in parallel. This measures
    the work list, not time or a prediction of the driver's link latency. }
  procedure Stage(Kind:TRideLoadStage;Done,Count:Integer);
  begin
    Inc(Stages);
    Done:=EnsureRange(Done,0,Count);
    if Count>0 then begin
      CompletedStages:=CompletedStages+Done/Count;
      if Done=Count then Exit;
    end;
    if P.Stage<>rlFinish then Exit;
    P.Stage:=Kind;
    P.Completed:=Done;
    P.Total:=Count;
  end;

  procedure WorldPrograms;
  begin
    {$ifdef ANDROID}
    if FMobileCatalogReady then begin Stage(rlWorldPrograms,1,1);Exit end;
    {$endif}
    if FShaderCatalog=nil then Stage(rlWorldPrograms,0,0)
    else Stage(rlWorldPrograms,FShaderCatalog.PreparedCount,FShaderCatalog.SampleCount);
  end;

begin
  P:=Default(TRideLoadProgress);
  P.Stage:=rlFinish;
  Stages:=0;
  CompletedStages:=0;
  LocalCount:=Max(1,LocalCount);
  { One shared setup, then four real render passes per local rider. The
    warmup may be reset for the final world or reacquired GL context. }
  LocalSteps:=1+LocalCount*TRiderShaderWarmup.RenderPassCount;
  if not FWorldPrepared then LocalDone:=0
  else if LocalReady(LocalCount) then LocalDone:=LocalSteps
  else LocalDone:=1+FLocalWarmIndex*TRiderShaderWarmup.RenderPassCount+
    FLocalResourceWarmup.CompletedPasses;
  Stage(rlRider,LocalDone,LocalSteps);
  {$ifdef ANDROID}WorldPrograms;{$endif}
  if WithBots and (Scene.LocalBots<>nil) then
    Stage(rlRiders,Scene.LocalBots.PreparedCount,LocalBotCount);
  if Scene.People<>nil then begin
    Stage(rlWalkers,Scene.People.PreparedOutfits,2*AmbientModelCount);
    Stage(rlSpectators,Scene.People.PreparedCount-AmbientModelCount,
      AmbientPreparedCount-AmbientModelCount);
  end;
  if Scene.Traffic<>nil then Stage(rlVehicles,Scene.Traffic.PreparedModelCount,VEHICLE_MODEL_COUNT);
  if FCharacterShaderCatalog=nil then Stage(rlCharacterPrograms,0,0)
  else Stage(rlCharacterPrograms,FCharacterShaderCatalog.PreparedCount,
    FCharacterShaderCatalog.VariantCount);
  {$ifndef ANDROID}WorldPrograms;{$endif}
  { Leave the last percent for the driver's outstanding program links. }
  if FReady then P.Percent:=100
  else P.Percent:=Min(99,Trunc(100*CompletedStages/Stages));
  Result:=P;
end;

function TRidePreparation.Diagnostics:TJSONObject;
const StageNames:array[TRidePreparationStage] of string=('player_model','player_warm',
  'bots_prepare','bots_warm','walkers_prepare','spectators_prepare','people_warm',
  'vehicles_prepare','world_programs','world_catalog');
var S:TShaderPreparationStatistics;J,Times:TJSONObject;Stage:TRidePreparationStage;
begin
  S:=ShaderPreparationStatistics;
  J:=TJSONObject.Create(['ready',FReady,'sealed',S.Sealed,
    'epoch',Int64(S.Epoch),'compiles',Int64(S.CompileCalls),'links',Int64(S.LinkCalls),
    'binary_loads',Int64(S.BinaryCalls),'pipeline_creations',Int64(S.PipelineCalls),
    'pipeline_attempts',Int64(S.PipelineAttempts),'runtime_violations',Int64(S.ActiveViolations),
    'last_operation',S.LastOperation,'phase',S.Reason]);
  Times:=TJSONObject.Create;J.Add('preparation_main_ms',Times);
  for Stage:=Low(Stage) to High(Stage) do Times.Add(StageNames[Stage],FPreparationMs[Stage]);
  if FCharacterShaderCatalog<>nil then J.Add('character_catalog',FCharacterShaderCatalog.Diagnostics);
  Result:=J;
end;

end.

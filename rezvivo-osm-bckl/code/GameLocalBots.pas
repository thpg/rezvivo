unit GameLocalBots;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, SceneDaylight, CastleVectors, CastleTransform, CastleScene, CastleViewport,
  BikeParametric, GamePhysicalAgent, GameAgentControllers, GamePhysicsCommon,
  GameWorld, GamePath, GameLocalBotProfile, GameBotEffort, GameBotCompanyMotion, GameBotRouteExcursion, GameBotSocial,
  GameRiderPoseControl, Osm3dRouteSnapper, fpjson, RiderTripo, GameBotShadow, GameRiderShaderWarmup;
type
  TCrossingGround = record
    Points:array of TVector3;
    Ready:array of Boolean;
    ReferenceY:Single;
  end;
  TLocalBotAgent = class(TPhysicalAgent)
  public
    Spawned, Visible, StartGroundPending, Oncoming: Boolean;
    StepDebt: Single;
    AnimationDebt: Single;
    Effort:TBotEffortState;
    Waiting:TBotWaitState;
    ExcursionWait:TBotExcursionWait;
    PowerControl: TPowerController; { owned through Agent.Controller }
    function RequestedCadence:Single;
    procedure UpdateOffline(const SecondsPassed, FixedDelta: Single;
      const MaxSteps: Integer = 4); override;
  end;
  TLocalBotReplay = record
    Spawned, Visible: Boolean;
    StepDebt,AnimationDebt: Single;
    Effort:TBotEffortState;
    Waiting:TBotWaitState;
    ExcursionWait:TBotExcursionWait;
    ControlEnabled:Boolean;
    DesiredPower,BrakeForce:Single;
    HasBike:Boolean;
    Bike:TBikePlaybackState;
    Pose:TPoseManagerReplay;
  end;
  TLocalBotsReplay = record
    Started: Boolean;
    Elapsed, SelectionTime: Double;
    NextAppearance,NextOncoming:Double;
    ReferencePower: Single;
    Excursion:TBotExcursionTarget;
    Social:TBotSocialState;
    Bots: array[0..LocalBotCount-1] of TLocalBotReplay;
    CrossActive:Boolean;
    CrossRoute,CrossVisual:Integer;
    CrossIdentity:Pointer;
    CrossState:TAgentReplayState;
    CrossPose:TPoseManagerReplay;
    CrossUsed:array of Integer;
  end;
  TLocalBotReady = procedure(Bike:TBikeInstance; Agent:TPhysicalAgent) of object;
  TLocalBots = class
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FRoadUsers:TCastleTransform;
    FLevel:TCastleScene;
    FWorld:TGameWorld;
    FAvatar:TPhysicalAgent;
    FLanes:TLaneManager;
    FAgents,FBikes,FPoses:TList;
    FProfiles:array[0..LocalBotCount-1]of TLocalBotProfile;
    FShadows:array[0..LocalBotCount-1]of TBotShadow;
    FShadowPoseDirty:array[0..LocalBotCount-1]of Boolean;
    FJson:string; { shared source configuration; fit and appearance are per bot }
    FPrepareJson:string; { only the currently loading bot, freed after attachment }
    FDistances:array of Double;
    FLength:Double;
    FElapsed,FSelectionTime:Double;
    FNextAppearance,FNextOncoming:Double;
    FReferencePower,FFtp:Single;
    FPrepareIndex,FPrepareStage,FVisibleCount,FRenderLimit:Integer;
    FExternalVisible:Integer;
    FReady,FRenderEnabled,FAnimationEnabled:Boolean;
    FPreparing:Boolean;
    FStarted:Boolean;
    FExcursion:TBotExcursionTarget;
    FSocial:TBotSocialState;
    FSocialRiders:TSocialRiders;
    function SocialAgent(Index:Integer):TPhysicalAgent;
    procedure PlanCompany(Dt:Single;AvatarBike:TBikeInstance);
  private
    FPoseCachePolicy:Integer;
    FGlbWorker:TTripoGlbWorker;
    FMaxPrepareMs,FLastSwitchMs,FMaxSwitchMs:QWord;
    FPrepareTimes:array[0..4]of QWord;
    FShaderWarmup:TRiderShaderWarmup;
    FWarmIndex:Integer;
    FOnReady:TLocalBotReady;
    FOnRosterChanged:TNotifyEvent;
    FCrossings:TBotCrossingArray;
    FCrossGround:array of TCrossingGround;
    FCrossUsed:array of Integer;
    FCrossAgent:TLocalBotAgent;
    FCrossOwner:TComponent;
    FCrossRoute,FCrossVisual:Integer;
    FCrossSerial:Integer;
    FCrossRemoved,FCrossFailed:Integer;
    FCrossError:string;
    FCrossLength:Single;
    FCrossRetryAt:Double;
    procedure WarmupContextClose(Sender:TObject);
    procedure TryCrossing;
    procedure TryOncoming;
    function ReserveTrafficSlot:Boolean;
    procedure CreateCrossing(RouteIndex,VisualIndex:Integer);
    procedure RemoveCrossing;
    function GetAgent(Index:Integer):TLocalBotAgent;
    procedure CreateBot(Index:Integer;Seed:Cardinal;AvatarSex:Single);
    procedure SetVisible(Index:Integer;Value:Boolean;ReserveLane:Boolean=True);
    function PrepareCrossingGround(Index:Integer):Boolean;
    function VisibilityPosition(Agent:TLocalBotAgent):TVector3;
    procedure CameraRelation(Agent:TLocalBotAgent;out Distance:Single;out InCamera:Boolean);
    function Station(const P:TPathPosition):Double;
  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Level:TCastleScene;
      World:TGameWorld;Avatar:TPhysicalAgent;Ftp:Single;Seed:Cardinal);
    destructor Destroy;override;
    { Initial loading only. One model stage / resource group per frame.
      Models remain cached and detached when absent: no GLB/texture loads while riding. }
    procedure PrepareNext;
    function WarmResources:Boolean;
    procedure InvalidateResources;
    procedure ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
    procedure BeforePhysics(Dt:Single;AvatarBike:TBikeInstance=nil);
    procedure ApplySocialLook(ActorIndex:Integer;var Situation:TRiderSituation);
    procedure PrepareSocialContact(BotIndex:Integer;AvatarBike:TBikeInstance);
    function SocialAnimationIndex(Slot:Integer):Integer;
    function SocialContactParticipant(BotIndex:Integer):Boolean;
    function CameraContact(out Helper,Recipient:Integer;out Serial:QWord):Boolean;
    procedure SetRouteExcursion(Active:Boolean;const Nearest:TPathPosition);
    function AnimationStep(Index:Integer;Dt:Single):Single;
    procedure InvalidateShadowPose(Index:Integer);
    property RoadUsers:TCastleTransform read FRoadUsers;
    function CollectHeadlights(out Beams:TBotHeadlights):Integer;
    procedure AppendShadowCasters(List:TCastleTransformList;UseRtx:Boolean=False);
    procedure SetRenderEnabled(Value:Boolean);
    procedure SetAnimationEnabled(Value:Boolean);
    procedure SetRenderLimit(Value:Integer);
    function RenderCapacity:Integer;
    function ReserveAmbientSlot:Boolean;
    procedure SetExternalVisible(Value:Integer);
    procedure SetPoseCachePolicy(Value:Integer);
    procedure SetCrossings(const Value:TBotCrossingArray);
    function RouteGap(Index:Integer):Single;
    function ReferencePower(Index:Integer):Single;
    function CaptureReplay:TLocalBotsReplay;
    procedure RestoreReplay(const Value:TLocalBotsReplay);
    function Diagnostics:TJSONObject;
    property Agents:TList read FAgents;
    property Bikes:TList read FBikes;
    property Poses:TList read FPoses;
    property Ready:Boolean read FReady;
    property PreparedCount:Integer read FPrepareIndex;
    property VisibleCount:Integer read FVisibleCount;
    property RenderLimit:Integer read FRenderLimit;
    property OnReady:TLocalBotReady read FOnReady write FOnReady;
    property CrossAgent:TLocalBotAgent read FCrossAgent;
    property OnRosterChanged:TNotifyEvent read FOnRosterChanged write FOnRosterChanged;
  end;
implementation
uses CharacterActors, CharacterArchetypes, CharacterResourceIdentity, Math, CastleTimeUtils, CastleURIUtils, RiderBodyParameters, RiderGarmentState, jsonparser,
  BikeGeometryLib, BikeFamilies, BikeParametric_Frame, BikeParametric_Crankset,
  GameBikeAvatar, GameRiderTraffic, GameAgentNetwork, GameMath, DebugLog, AppSettings, UiTranslations,
  GameUserData, RiderHandGrip, CastleApplicationProperties;

function TLocalBotAgent.RequestedCadence:Single;
begin
  Result:=0;
  if (State<>nil)and not State.Walking and State.AutoMove and(State.AppliedPowerWatts>1)then
    Result:=EnsureRange(65.0+State.AppliedPowerWatts*0.1,65.0,105.0);
end;

procedure TLocalBotAgent.UpdateOffline(const SecondsPassed,FixedDelta:Single;const MaxSteps:Integer);
var Dt:Single;Tangent:TVector3;
begin
  if not Spawned then Exit;
  if Visible then begin
    if StartGroundPending and Assigned(State.GroundQuery)then begin
      { A GPU contact request needs a render/readback cycle. Keep the
        intended entry speed until wheel probes are ready, instead of the
        physics missing-ground guard turning every arrival into a start
        from rest. No movement or synchronous GPU wait while pending. }
      Physics.UpdateVisualGroundProbes(SecondsPassed);
      Physics.ApplyVisualGroundPlacement(SecondsPassed);
      if not Physics.GroundPlacementValid then Exit;
    end;
    StartGroundPending:=False;
    Dt:=SecondsPassed+StepDebt;StepDebt:=0;
    inherited UpdateOffline(Dt,FixedDelta,Max(MaxSteps,Ceil(Dt/FixedDelta)+1));
  end else begin
    StepDebt:=StepDebt+SecondsPassed;
    if StepDebt<0.20 then Exit;
    Dt:=StepDebt;StepDebt:=0;
    { Geometry is not queried off screen, including beyond loaded tiles.
      The prepared route (and FIT load profile, when present) gives grade. }
    Tangent:=Path.FollowTangent(Path.Position);
    State.CurrentGroundPitch:=RadToDeg(ArcTan2(Tangent.Y,
      Max(0.01,Sqrt(Sqr(Tangent.X)+Sqr(Tangent.Z)))));
    State.CurrentSlopeAngle:=State.CurrentGroundPitch;
    inherited UpdateOffline(Dt,0.05,Ceil(Dt/0.05)+1);
  end;
end;

constructor TLocalBots.Create(Owner:TComponent;Viewport:TCastleViewport;Level:TCastleScene;
  World:TGameWorld;Avatar:TPhysicalAgent;Ftp:Single;Seed:Cardinal);
var I:Integer;Text:TStringList;AvatarSex:Single;
begin
  inherited Create;
  FOwner:=Owner;FViewport:=Viewport;FLevel:=Level;FWorld:=World;FAvatar:=Avatar;
  FRoadUsers:=TCastleTransform.Create(FOwner);
  FRoadUsers.Name:='LocalRoadUsers';
  FViewport.Items.Add(FRoadUsers);
  FFtp:=EnsureRange(Ftp,70,600);FReferencePower:=FFtp*0.75;
  FRenderEnabled:=True;FAnimationEnabled:=True;FRenderLimit:=LocalBotVisibleLimit;
  { Reproducible isolated MCP rides; never changes a normal user's roster. }
  if(GetEnvironmentVariable('REZVIVO_TEST_NO_HARDWARE')='1')and
    (GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')<>'')then
    Seed:=Cardinal(StrToQWordDef(GetEnvironmentVariable('REZVIVO_TEST_BOT_SEED'),Seed));
  FPoseCachePolicy:=-1;ResetBotSocial(FSocial,Seed xor $73518423);
  FShaderWarmup:=TRiderShaderWarmup.Create;
  ApplicationProperties.OnGLContextCloseObject.Add(@WarmupContextClose);
  FAgents:=TList.Create;FBikes:=TList.Create;FPoses:=TList.Create;
  Text:=TStringList.Create;
  try
    Text.LoadFromFile(BikeJsonUrlToFilename('castle-data:/bike_road2.json'));
    FJson:=InjectRiderPath(Text.Text,ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'),False);
  finally Text.Free end;
  AvatarSex:=AvatarBodyParameters.Sex;
  for I:=0 to LocalBotCount-1 do CreateBot(I,Seed,AvatarSex);
end;

destructor TLocalBots.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@WarmupContextClose);
  { World owns agents; FreeAtStop owns their transforms/scenes. Detach before
    bike destruction and before World/LaneManager/viewport are destroyed. }
  RemoveCrossing;
  FreeAndNil(FShaderWarmup);
  FreeAndNil(FGlbWorker);
  for I:=0 to FAgents.Count-1 do SetVisible(I,False);
  for I:=0 to FPoses.Count-1 do TObject(FPoses[I]).Free;
  for I:=0 to High(FShadows)do FreeAndNil(FShadows[I]);
  for I:=0 to FBikes.Count-1 do TObject(FBikes[I]).Free;
  FPoses.Free;FBikes.Free;FAgents.Free;FRoadUsers.Free;
  inherited;
end;

function TLocalBots.GetAgent(Index:Integer):TLocalBotAgent;
begin Result:=TLocalBotAgent(FAgents[Index]) end;

procedure TLocalBots.WarmupContextClose(Sender:TObject);
begin FWarmIndex:=0 end;

procedure TLocalBots.InvalidateResources;
begin FWarmIndex:=0;FShaderWarmup.Finish end;

function TLocalBots.WarmResources:Boolean;
var B:TBikeInstance;A:TLocalBotAgent;
begin
  Result:=False;if not FReady then Exit;
  if FWarmIndex>=FBikes.Count then Exit(True);
  B:=TBikeInstance(FBikes[FWarmIndex]);A:=GetAgent(FWarmIndex);
  if(B=nil)or FShaderWarmup.Step(FViewport,A.Actor.Transform,B.Group,B.RiderScene)then
    Inc(FWarmIndex);
  Result:=FWarmIndex>=FBikes.Count;
  if Result then FShaderWarmup.Finish;
end;

procedure TLocalBots.CreateBot(Index:Integer;Seed:Cardinal;AvatarSex:Single);
var A:TLocalBotAgent;T,S:TCastleTransform;
begin
  FProfiles[Index]:=MakeLocalBotProfile(Index,Seed,AvatarSex);
  T:=TCastleTransform.Create(FOwner);T.Name:='LocalBotTransform'+IntToStr(Index);
  S:=TCastleTransform.Create(FOwner);S.Name:='LocalBotScene'+IntToStr(Index);T.Add(S);
  A:=TLocalBotAgent.Create(FOwner);A.Name:=FProfiles[Index].DisplayName;
  A.Oncoming:=Index=LocalBotOncomingIndex;
  A.SetupActor(T,S,nil,FViewport,nil,FLevel);
  A.PowerControl:=TLocalBotController.Create;A.SetController(A.PowerControl);
  A.RecreatePhysics(pmKinematicCurrent);A.State.WheelContactAtOrigin:=True;
  A.State.AvatarMass:=FProfiles[Index].Body.WeightKg+9;
  A.State.DragCoefficient:=FAvatar.State.DragCoefficient;
  A.State.FrontalArea:=FAvatar.State.FrontalArea;
  A.State.RollingResistance:=FAvatar.State.RollingResistance;
  A.SetPhysicsLOD(plMinimal);A.Initialize;A.NetworkAuthority:=naLocalOnly;
  FWorld.AddBot(A);FWorld.RegisterAgentInNetwork(A);
  FAgents.Add(A);FBikes.Add(nil);FPoses.Add(nil);
end;

procedure TLocalBots.PrepareNext;
var I:Integer;B:TBikeInstance;A:TLocalBotAgent;Slot:TClothSlot;Tick:QWord;
  Advance:Boolean;
  Config, Rider,Wheels:TJSONObject;
  Garment:TRiderGarmentParameters;
  Pose:TObject;ProfileKey,ModelPath:string;
begin
  if FReady or FPreparing then Exit;
  { A native modal loop / thread wait can pump window messages. Never start
    the same model stage a second time while ownership is being transferred. }
  FPreparing:=True;
  try
    Tick:=GetTickCount64;I:=FPrepareIndex;A:=GetAgent(I);B:=TBikeInstance(FBikes[I]);
    Advance:=True;
    try
      case FPrepareStage of
        0:begin
          ModelPath:=ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb');
          Config:=TJSONObject(GetJSON(FJson));
          try
            Config.Objects['params'].Strings['Preset']:=BikeFamilySlugs[FProfiles[I].BikeFamily];
            Wheels:=Config.Objects['components'].Objects['Wheels'];
            { Authored identities keep their wheel choice across sessions.
              Road defaults centre on 50 mm; no rider's fit is inherited. }
            Wheels.Integers['FrontRimHeight']:=40+5*(FProfiles[I].CatalogIndex mod 5);
            Wheels.Integers['RearRimHeight']:=Wheels.Integers['FrontRimHeight']+
              5*((FProfiles[I].CatalogIndex div 5)mod 2);
            if FProfiles[I].BikeFamily in [bfHardtail,bfFullSuspension,bfCity,bfRoadAntique]then begin
              Wheels.Integers['FrontRimHeight']:=25+5*(FProfiles[I].CatalogIndex mod 2);
              Wheels.Integers['RearRimHeight']:=Wheels.Integers['FrontRimHeight'];
            end;
            Rider:=Config.Objects['tripoRider'];
            Rider.Delete('body');Rider.Add('body',WriteRiderBody(FProfiles[I].Body));
            Garment:=DefaultRiderGarment(FProfiles[I].EffortSeed);
            Garment.Ease:=-0.4+(FProfiles[I].CatalogIndex mod 7)*0.2;
            Garment.LengthEase:=((FProfiles[I].CatalogIndex div 7)mod 5-2)*0.2;
            Rider.Delete('garment');Rider.Add('garment',WriteRiderGarment(Garment));
            Rider.Floats['scale']:=1;
            { Cleats follow this bike's actual pedals, not a legacy width
              saved for an older model. No user fit/profile is inherited. }
            Rider.Floats['stanceHalf']:=0;
            Rider.Floats['footYawDeg']:=0;
            ProfileKey:=CharacterTopologyKey(CharacterResourceStamp(ResolveGlbFilesystemPath(ModelPath)),Rider);
            FPrepareJson:=Config.AsJSON;
          finally Config.Free end;
          B:=LoadBikeInstanceFromJSONString(FPrepareJson,FOwner,12,30,65,False,True,True);
          FBikes[I]:=B;B.ShadowMode:=bsmNone;
          B.UseCharacterActors:=True;B.CharacterProfileKey:=ProfileKey;
          if PreparedCharacterDefinitions.Acquire(ProfileKey)=nil then
            FGlbWorker:=TTripoGlbWorker.Create(ModelPath);
          A.Actor.Scene.Add(B.Group);
          B.ClothDyePresetMode:=cdmShader;
          for Slot:=Low(Slot)to High(Slot)do B.StageRiderClothColor(Slot,FProfiles[I].Colors[Slot]);
        end;
        1:begin
          if FGlbWorker<>nil then begin
            if not FGlbWorker.Finished then Exit;
            AttachTripoRiderFromJSON(B,FPrepareJson,FGlbWorker.Prepared);
          end else AttachTripoRiderFromJSON(B,FPrepareJson);
          FreeAndNil(FGlbWorker);
          FPrepareJson:='';
          if not B.HasTripoRider then raise Exception.Create('Companion rider model unavailable');
          { Body was staged before attaching the GLB. Do not deform/upload
            a default body first and repeat it for the bot's real proportions. }
          if not B.FitSaddleToRider then
            raise Exception.Create('Companion rider saddle fit failed');
        end;
        2:begin
          B.TripoRider.HairStyle:=FProfiles[I].Hair;
          B.TripoRider.SetHeadAppearance(FProfiles[I].Headwear,FProfiles[I].Beard,FProfiles[I].Mustache);
          B.SetHeadwearColorLive(FProfiles[I].Helmet,True);
          B.SetPaintDesignLive(FProfiles[I].Frame,FProfiles[I].FrameAccent,True,FProfiles[I].PaintPattern);
          B.SetRimColorLive(FProfiles[I].Rim);
          FPoses[I]:=TRiderPoseManager.Create(B,FProfiles[I].EffortSeed);
          A.Physics.SetWheelProbeHalfSpan(B.AxleHalfSpanM,B.WheelRadiusM);
          B.AnimateFrame(Single(0));
          B.RiderScene.RenderOptions.CachedAnimationRevision:=1;
          FShadows[I]:=TBotShadow.Create(FOwner);B.Group.Add(FShadows[I]);
          FShadows[I].UpdatePose(B);
          if Assigned(FOnReady)then FOnReady(B,A);
          B.PublishCharacterDefinition;B.CommitCharacter;
          B.AnimationEnabled:=FAnimationEnabled;
        end;
        { All four SubScene accessors now refer to the same bicycle scene.
          Upload textures once; compile/draw shapes in bounded loading steps. }
        3:FViewport.PrepareResources(B.Group,[]);
        4:Advance:=FShaderWarmup.Step(FViewport,A.Actor.Transform,B.Group,B.RiderScene);
      end;
      if FPrepareStage<Length(FPrepareTimes) then
        FPrepareTimes[FPrepareStage]:=Max(FPrepareTimes[FPrepareStage],GetTickCount64-Tick);
      if Advance then Inc(FPrepareStage);
    except
      on E:Exception do begin
        Logger.Warning(Format('[LocalBots] prepare %d stage %d: %s: %s',
          [I,FPrepareStage,E.ClassName,E.Message]));
        if Assigned(BackTraceStrFunc) and (ExceptAddr<>nil) then
          Logger.Warning('[LocalBots] '+BackTraceStrFunc(ExceptAddr));
        { Detach all ownership slots before destructors, which may dispatch
          messages while waiting for workers. A failed cleanup must not leave
          a freed bike/pose available to the next preparation attempt. }
        FPrepareStage:=5;
        FBikes[I]:=nil;
        Pose:=TObject(FPoses[I]);FPoses[I]:=nil;
        FreeAndNil(FGlbWorker);
        FPrepareJson:='';
        Pose.Free;
        FreeAndNil(FShadows[I]);
        FShaderWarmup.Finish;
        B.Free;
      end;
    end;
    FMaxPrepareMs:=Max(FMaxPrepareMs,GetTickCount64-Tick);
    if FPrepareStage>=5 then begin
      B:=TBikeInstance(FBikes[I]);if B<>nil then B.Group.Exists:=FRenderEnabled;
      Inc(FPrepareIndex);FPrepareStage:=0;FReady:=FPrepareIndex>=LocalBotCount;
      if FReady then begin
        FWarmIndex:=FBikes.Count;
        FShaderWarmup.Finish;
        Logger.Info(Format('[LocalBots] prepared %d cached riders; max stage=%d ms; visible cap=%d',
          [LocalBotCount,FMaxPrepareMs,LocalBotVisibleLimit]));
      end;
    end;
  finally
    FPreparing:=False;
  end;
end;

procedure TLocalBots.ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
var I:Integer;A:TLocalBotAgent;P:TPathPosition;
begin
  RemoveCrossing;
  for I:=0 to FAgents.Count-1 do SetVisible(I,False);
  FLanes:=Lanes;FAvatar:=Avatar;FElapsed:=0;FSelectionTime:=0;FStarted:=False;
  FExcursion:=Default(TBotExcursionTarget);
  ResetBotSocial(FSocial,FProfiles[0].EffortSeed xor $73518423);
  FNextAppearance:=0;FNextOncoming:=LocalBotOncomingFirst;
  FReferencePower:=FFtp*0.75;FLength:=0;
  SetLength(FDistances,FAvatar.Path.PointCount+1);
  for I:=0 to FAvatar.Path.PointCount-1 do begin
    FDistances[I]:=FLength;
    P.Segment:=I;P.T:=0;
    FLength:=FLength+FAvatar.Path.FollowTangent(P).Length;
  end;
  FDistances[High(FDistances)]:=FLength;
  for I:=0 to FAgents.Count-1 do begin
    A:=GetAgent(I);A.Spawned:=False;A.StepDebt:=0;
    A.AnimationDebt:=0;A.StartGroundPending:=False;
    A.ExcursionWait:=Default(TBotExcursionWait);
    TLocalBotController(A.PowerControl).BrakeForce:=0;
    ResetBotEffort(A.Effort,FProfiles[I].EffortSeed,
      LocalBotSustainablePower(FProfiles[I],FReferencePower,FAvatar.State.AvatarMass)*0.89);
    ResetBotWait(A.Waiting,FProfiles[I].EffortSeed);
    FAvatar.Path.CopyTo(A.Path,A.Oncoming);A.SetPhysicsLOD(plMinimal);
    A.PowerControl.SetEnabled(False);
    A.PowerControl.SetDesiredPower(0);
    A.State.AppliedPowerWatts:=0;A.State.CurrentSpeed:=0;A.State.AutoMove:=False;
  end;
end;

function TLocalBots.Station(const P:TPathPosition):Double;
begin
  Result:=0;
  if(P.Segment>=0)and(P.Segment<Length(FDistances)-1)then
    Result:=FDistances[P.Segment]+P.T*(FDistances[P.Segment+1]-FDistances[P.Segment]);
end;

function TLocalBots.ReferencePower(Index:Integer):Single;
begin
  Result:=0;
  if(Index<0)or(Index>=LocalBotCount)or(FAvatar=nil)then Exit;
  Result:=LocalBotSustainablePower(FProfiles[Index],FReferencePower,FAvatar.State.AvatarMass);
end;

function TLocalBots.RouteGap(Index:Integer):Single;
var P:TPathPosition;
begin
  P:=GetAgent(Index).Path.Position;
  if GetAgent(Index).Oncoming then P:=FAvatar.Path.ReversedPosition(P);
  Result:=Station(P)-Station(FAvatar.Path.Position);
  if FLength>0 then Result:=Result-Floor((Result+FLength*0.5)/FLength)*FLength;
end;

function TLocalBots.VisibilityPosition(Agent:TLocalBotAgent):TVector3;
begin
  Result:=Agent.State.WorldPosition;
  if (Agent<>FCrossAgent) and (not Agent.Visible or Agent.StartGroundPending) then
  begin
    { Minimal physics deliberately does not sample ground. OSM path heights
      may be zero, so its raw Y is not a world-space surface position. Use
      the player's resolved height plus the relative route height for both
      visibility tests and the initial ground-query hint. This also retains
      hills on baked Dream routes, without raycasting the hidden company.
      Cross-road bots already have their own ground-sampled world heights. }
    Result.Y:=FAvatar.State.WorldPosition.Y+
      Agent.Path.RoadCenterAt(Agent.Path.Position).Y-
      FAvatar.Path.RoadCenterAt(FAvatar.Path.Position).Y;
  end;
end;

procedure TLocalBots.CameraRelation(Agent:TLocalBotAgent;out Distance:Single;out InCamera:Boolean);
var P,D,U,V:TVector3;
begin
  FViewport.Camera.GetWorldView(P,D,U);V:=VisibilityPosition(Agent)+Vector3(0,1,0)-P;
  Distance:=V.Length;
  { Wide cone also covers the edges of ultrawide windows. Conservative:
    prefer delaying a spawn over exposing it in a free/cinematic camera. }
  InCamera:=(Distance<1)or(TVector3.DotProduct(V,D)>0.40*Distance);
end;

procedure TLocalBots.SetVisible(Index:Integer;Value:Boolean;ReserveLane:Boolean);
var A:TLocalBotAgent;B:TBikeInstance;H:Integer;Tick:QWord;EntryPosition:TVector3;
begin
  A:=GetAgent(Index);B:=TBikeInstance(FBikes[Index]);
  if Value and (B=nil)then Exit;
  if A.Visible=Value then Exit;
  if Value then EntryPosition:=VisibilityPosition(A);
  Tick:=GetTickCount64;A.Visible:=Value;A.StartGroundPending:=Value;
  A.AnimationDebt:=0.20; { prime a current pose on appearance / replay restore }
  if Value then begin
    if ReserveLane then FNextAppearance:=FElapsed+LocalBotAppearanceInterval;
    Inc(FVisibleCount);A.SetPhysicsLOD(plFull);
    { Settle wheels and reserve a free lane while still outside the camera. }
    A.State.LastGroundY:=EntryPosition.Y;
    A.State.WorldPosition.Y:=EntryPosition.Y;
    A.Physics.ResetTrackingAfterTeleport;
    if ReserveLane then PlaceTrafficAgent(FLanes,A)
    else RegisterTrafficAgent(FLanes,A);
    A.Physics.UpdateVisualGroundPlacement(0);
    { Visibility must not change the skinning pipeline. AnimationEnabled=False
      bakes a CPU pose and tears down GPU skin shaders. Re-enabling it used
      to cause a full shader recompile on the first visible frame. Detached
      scenes receive no updates/draws; keep their prepared GPU pipeline. }
    B.AnimationEnabled:=FAnimationEnabled;
    B.Group.Exists:=FRenderEnabled;
    FRoadUsers.Add(A.Actor.Transform);
  end else begin
    if B<>nil then B.ResetPartnerContact;
    Dec(FVisibleCount);FRoadUsers.Remove(A.Actor.Transform);
    if A.Oncoming then begin
      A.Spawned:=False;A.PowerControl.SetEnabled(False);
      FNextOncoming:=FElapsed+LocalBotOncomingInterval;
    end;
    A.SetPhysicsLOD(plMinimal);A.Actor.RiderOwnsLean:=False;
    A.State.ShadowPlaneWanted:=False;
    if FLanes<>nil then begin H:=FLanes.FindRider(A);if H>=0 then FLanes.UnregisterRider(H) end;
    ClearTrafficConstraints(A);
  end;
  FLastSwitchMs:=GetTickCount64-Tick;
  FMaxSwitchMs:=Max(FMaxSwitchMs,FLastSwitchMs);
  if Assigned(FOnRosterChanged)then FOnRosterChanged(Self);
end;

function TLocalBots.AnimationStep(Index:Integer;Dt:Single):Single;
var A:TLocalBotAgent;B:TBikeInstance;Distance,Interval:Single;InCamera,RevisionCache:Boolean;
begin
  A:=GetAgent(Index);CameraRelation(A,Distance,InCamera);
  { Continuously animated visible riders use the same per-pass policy as the
    avatar: capture only when the detailed mesh participates in shadow passes.
    Forcing a capture of every distant mesh adds a feedback draw and barrier
    even though its shadow is a separate proxy and color is its only pass.
    Keep revision caching for throttled, off-camera poses. }
  RevisionCache:=(FPoseCachePolicy=1)or((FPoseCachePolicy<0)and not InCamera);
  B:=TBikeInstance(FBikes[Index]);
  if (B<>nil)and(B.RiderScene<>nil)then begin
    if not RevisionCache then B.RiderScene.RenderOptions.CachedAnimationRevision:=0
    else if B.RiderScene.RenderOptions.CachedAnimationRevision=0 then
      B.RiderScene.RenderOptions.CachedAnimationRevision:=1;
  end;
  Interval:=0;
  { AnimateFrame also moves the whole bicycle (balance/yaw/steering), not
    just distant limbs. A 30 Hz gate at 35 FPS actually skipped every other
    frame, visibly stepping the bike and its rider. Only the at-most-three
    rendered bikes facing the camera need continuous animation; unseen
    models still use the cheap cadence and hidden agents keep coarse physics. }
  if not InCamera and not SocialContactParticipant(Index)then Interval:=1/8;
  A.AnimationDebt:=A.AnimationDebt+Dt;Result:=0;
  if A.AnimationDebt+0.00001<Interval then Exit;
  Result:=Min(A.AnimationDebt,0.4);A.AnimationDebt:=0;
end;

procedure TLocalBots.InvalidateShadowPose(Index:Integer);
var Visual:Integer;
begin
  Visual:=Index;if Index=LocalBotCount then Visual:=FCrossVisual;
  if(Visual>=0)and(Visual<LocalBotCount)then FShadowPoseDirty[Visual]:=True;
end;

function TLocalBots.CollectHeadlights(out Beams:TBotHeadlights):Integer;
var I:Integer;A:TLocalBotAgent;B:TBikeInstance;P,D,U,Camera:TVector3;T:Single;
begin
  Result:=0;
  if not FRenderEnabled or (FViewport.Camera=nil) then Exit;
  Camera:=FViewport.Camera.WorldTranslation;
  for I:=0 to FBikes.Count-1 do begin
    A:=GetAgent(I);if (A=nil)or not A.Visible then Continue;
    B:=TBikeInstance(FBikes[I]);
    if (B=nil)or B.OnFoot or B.OnCatamaran or not B.Group.ExistsInRoot or not B.Group.Visible then Continue;
    A.Actor.Transform.GetWorldView(P,D,U);
    T:=EnsureRange((Sqr(110.0)-(P-Camera).LengthSqr)/(Sqr(110.0)-Sqr(75.0)),0.0,1.0);
    if T<=0 then Continue;
    Beams[Result]:=BicycleHeadlight(P,D,U);
    Beams[Result].Power:=Beams[Result].Power*T*T*(3-2*T);
    Inc(Result);if Result=Length(Beams)then Break;
  end;
end;

procedure TLocalBots.AppendShadowCasters(List:TCastleTransformList;UseRtx:Boolean);
var I,Visual:Integer;B:TBikeInstance;Distance:Single;InCamera,Proxy:Boolean;
begin
  for I:=0 to FAgents.Count-1 do begin
    if not GetAgent(I).Visible then Continue;
    B:=TBikeInstance(FBikes[I]);if(B=nil)or not B.Group.Exists then Continue;
    Visual:=I;if I=LocalBotCount then Visual:=FCrossVisual;
    { Raster proxies are prepared only by the shadow-map pass. RTX must not
      gather stale proxy buffers or omit a distant rider whose proxy has never
      been drawn. Its posed mesh is shared with the receiver-depth pass. }
    if FShadows[Visual]<>nil then FShadows[Visual].CastShadows:=not UseRtx;
    if not B.Group.Visible then Continue;
    if UseRtx then begin
      if FShadows[Visual]<>nil then FShadows[Visual].Active:=False;
      List.Add(B.Group);
      Continue;
    end;
    CameraRelation(GetAgent(I),Distance,InCamera);
    Proxy:=Distance>24;
    if FShadows[Visual]<>nil then begin
      { Hysteresis avoids oscillating between the two casters at the edge. }
      if FShadows[Visual].Active then Proxy:=Distance>20;
      FShadows[Visual].Active:=Proxy;
      if Proxy then begin
        { Refresh only when this proxy is actually requested for the atlas.
          A pose can change many times while detailed or disabled shadows
          are in use. The first proxy frame must consume the latest pose. }
        if FShadowPoseDirty[Visual]then begin
          FShadows[Visual].UpdatePose(B);FShadowPoseDirty[Visual]:=False;
        end;
        List.Add(FShadows[Visual]);
      end else List.Add(B.Group);
    end else List.Add(B.Group);
  end;
end;

procedure TLocalBots.SetRouteExcursion(Active:Boolean;const Nearest:TPathPosition);
var I:Integer;P:TPathPosition;WasActive:Boolean;
begin
  WasActive:=FExcursion.Active;
  P:=FAvatar.Path.ClampPathPosition(Nearest);
  RequestBotExcursion(FExcursion,Active,Station(P),FAvatar.Path.RoadCenterAt(P));
  if WasActive and not Active then for I:=0 to LocalBotCount-1 do begin
    ResetBotWait(GetAgent(I).Waiting,FProfiles[I].EffortSeed);
    if GetAgent(I).Spawned and(GetAgent(I).State.CurrentSpeed>0.25)then
      GetAgent(I).Waiting.Mode:=bwmRiding;
    GetAgent(I).ExcursionWait:=Default(TBotExcursionWait);
    TLocalBotController(GetAgent(I).PowerControl).BrakeForce:=0;
  end;
end;

function TLocalBots.SocialAgent(Index:Integer):TPhysicalAgent;
begin
  Result:=nil;
  if Index=0 then Result:=FAvatar
  else if(Index>0)and(Index<=LocalBotCount)then Result:=GetAgent(Index-1);
end;

procedure TLocalBots.PlanCompany(Dt:Single;AvatarBike:TBikeInstance);
var I,H:Integer;A:TPhysicalAgent;B:TBikeInstance;P:TRiderPose;
begin
  if FSocial.Debt+Dt+1e-7<0.2 then begin FSocial.Debt:=FSocial.Debt+Dt;Exit end;
  FSocialRiders:=Default(TSocialRiders);
  for I:=0 to High(FSocialRiders)do begin
    A:=SocialAgent(I);if(A=nil)or(A.State=nil)then Continue;
    B:=AvatarBike;if I>0 then B:=TBikeInstance(FBikes[I-1]);
    with FSocialRiders[I]do begin
      Present:=not FExcursion.Active and not A.State.Walking and FRenderEnabled and
        FAnimationEnabled and not A.State.FreeTravel;
      if I>0 then Present:=Present and GetAgent(I-1).Visible and
        not GetAgent(I-1).Oncoming and not GetAgent(I-1).StartGroundPending;
      Moving:=A.State.AutoMove and(A.State.CurrentSpeed>0.5);
      Position:=A.State.WorldPosition;Forward:=A.State.ForwardDir;
      Speed:=A.State.CurrentSpeed;Width:=A.State.CurrentRoadWidth;
      Offset:=A.State.LaneOffset;LateralAccel:=A.State.CurrentLateralAccel;
      Effort:=A.State.AppliedPowerWatts/Max(100,FFtp);Reserve:=1;
      if I>0 then begin
        Effort:=A.State.AppliedPowerWatts/Max(100,ReferencePower(I-1));
        Reserve:=GetAgent(I-1).Effort.Energy;
      end;
      if Present and(B<>nil)then begin
        P:=B.BuildRiderPose('');
        HandsAvailable:=not B.RiderContactsChanging and not P.Grounded and
          (P.Motion.Standing<0.1)and(P.HandPosR>0)and(P.HandPosL>0);
      end;
    end;
  end;
  StepBotSocial(FSocial,FSocialRiders,Dt);
  if FLanes<>nil then for I:=1 to High(FSocialRiders)do begin
    H:=FLanes.FindRider(SocialAgent(I));
    FLanes.SetCompanyLine(H,FSocial.Riders[I].LineWanted and FSocialRiders[I].Present,
      FSocial.Riders[I].LineOffset);
  end;
end;

procedure TLocalBots.ApplySocialLook(ActorIndex:Integer;var Situation:TRiderSituation);
var I:Integer;A,B:TPhysicalAgent;
begin
  if(ActorIndex<0)or(ActorIndex>=SocialRiderCount)then Exit;
  Situation.CompanySupport:=(FSocial.Helper>=0)and
    ((FSocial.Helper=ActorIndex)or(FSocial.Recipient=ActorIndex));
  with FSocial.Riders[ActorIndex]do begin
    if(LookTime<=0)or(LookDelay>0)then Exit;
    I:=LookPartner;
  end;
  A:=SocialAgent(ActorIndex);B:=SocialAgent(I);
  if(A=nil)or(B=nil)then Exit;
  if(I>0)and not GetAgent(I-1).Visible then Exit;
  Situation.PartnerLookSerial:=FSocial.Riders[ActorIndex].LookSerial;
  SetRiderLookTarget(Situation,A.State.WorldPosition,A.State.ForwardDir,
    B.State.WorldPosition+Vector3(0,1.45,0));
end;

function TLocalBots.SocialContactParticipant(BotIndex:Integer):Boolean;
begin
  Result:=(FSocial.Helper>=0)and((FSocial.Helper=BotIndex+1)or
    (FSocial.Recipient=BotIndex+1));
end;

function TLocalBots.CameraContact(out Helper,Recipient:Integer;out Serial:QWord):Boolean;
begin
  Helper:=FSocial.Helper;Recipient:=FSocial.Recipient;Serial:=0;
  Result:=(Helper>0)and(Recipient>=0)and(FSocial.AssistTime>=0.2)and
    FRenderEnabled and FAnimationEnabled;
  if not Result then Exit;
  Result:=GetAgent(Helper-1).Visible and not GetAgent(Helper-1).StartGroundPending;
  if Recipient>0 then Result:=Result and GetAgent(Recipient-1).Visible and
    not GetAgent(Recipient-1).StartGroundPending;
  Serial:=(QWord(Helper)shl 32)or FSocial.Riders[Helper].Helps;
end;

function TLocalBots.SocialAnimationIndex(Slot:Integer):Integer;
var H:Integer;
begin
  Result:=Slot;H:=FSocial.Helper-1;
  if(H<0)or(H>=FBikes.Count)then Exit;
  if Slot=FBikes.Count-1 then Result:=H
  else if Slot>=H then Result:=Slot+1;
end;

procedure TLocalBots.PrepareSocialContact(BotIndex:Integer;AvatarBike:TBikeInstance);
var B,Peer:TBikeInstance;P:TVector3;Frame:TRiderGripFrame;J:Integer;
begin
  B:=TBikeInstance(FBikes[BotIndex]);if B=nil then Exit;
  if FSocial.Helper<>BotIndex+1 then begin
    B.SetPartnerContact(False,TVector3.Zero,Default(TRiderGripFrame));Exit;
  end;
  J:=FSocial.Recipient;Peer:=AvatarBike;
  if J>0 then Peer:=TBikeInstance(FBikes[J-1]);
  if(Peer<>nil)and Peer.Group.Exists and not Peer.RiderContactsChanging and
    Peer.RiderBackContact(B.Group.WorldTranslation,P,Frame)and
    B.SetPartnerContact(True,P,Frame)then Exit;
  { Anatomy/pose may reject an otherwise safe physical pairing. Release it
    immediately instead of stretching the arm or hovering beside the back. }
  B.SetPartnerContact(False,TVector3.Zero,Default(TRiderGripFrame));
  FSocial.Riders[BotIndex+1].Mode:=smPass;
  FSocial.Helper:=-1;FSocial.Recipient:=-1;FSocial.AssistCooldown:=15;
end;

procedure TLocalBots.BeforePhysics(Dt:Single;AvatarBike:TBikeInstance);
var I,CompanionLimit:Integer;A:TLocalBotAgent;C:TLocalBotController;P:TPathPosition;
  Distance,CameraDistance,Target,Gap,Behind:Single;InCamera:Boolean;
  EffortInput:TBotEffortInput;
  WaitInput:TBotWaitInput;WaitControl:TBotWaitControl;RiderMoving:Boolean;
  StartPassage:TPathNarrowPassage;
  SocialBrake,SpeedError,Resistance:Single;
begin
  if not FReady or(Dt<=0)or IsNan(Dt)or IsInfinite(Dt)or(FLength<200)then Exit;
  StepBotExcursionTarget(FExcursion,Dt);
  RiderMoving:=FAvatar.State.AutoMove and (Abs(FAvatar.State.CurrentSpeed)>0.2);
  { A powered rider yielding to oncoming traffic is still riding. Otherwise
    the waiting company stops across the very space needed to finish passing. }
  if FStarted and FAvatar.State.AutoMove and(FAvatar.State.AppliedPowerWatts>20)and
    ((FAvatar.State.TrafficLookAhead>0)or
     (Assigned(FAvatar.State.TrafficMoveConstraint)and
      (FAvatar.State.TrafficSpeedLimit<0.2)))then RiderMoving:=True;
  if RiderMoving then FStarted:=True;
  if RiderMoving or FExcursion.Active then FElapsed:=FElapsed+Dt;
  { One companion can wait at the start; nobody races a motionless player.
    During excursions existing companions keep moving independently. }
  A:=GetAgent(0);
  if not A.Spawned and not FExcursion.Active and not FAvatar.State.FreeTravel and
    (FElapsed>=FNextAppearance)then begin
    if FAvatar.Path.OutAndBack and(Station(FAvatar.Path.Position)<5)then begin
      { Do not place a stationary companion in the only line the player
        can follow. Retry behind once the outbound branch has enough room. }
      Behind:=0;
      if (FElapsed<0.5) and
         not FAvatar.Path.NarrowPassageAt(FAvatar.Path.Position,10,StartPassage) then begin
        Behind:=4;P:=FAvatar.Path.Position;FAvatar.Path.AdvanceFollow(P,Behind);
      end;
    end else begin
      Distance:=24;
      if FAvatar.Path.OutAndBack then Distance:=Min(Distance,Station(FAvatar.Path.Position));
      if FindCompanionStartBehind(FAvatar.Path,FAvatar.Path.Position,Distance,P,Behind,
        FElapsed>=0.5)then
        Behind:=-Behind
      else Behind:=0;
    end;
    if Behind<>0 then begin
      A.TeleportToPath(P);A.State.CumulativeDistance:=FAvatar.State.CumulativeDistance+Behind;
      A.State.CurrentSpeed:=0;A.State.AppliedPowerWatts:=0;A.Spawned:=True;
      if FRenderEnabled and(FVisibleCount<RenderCapacity)then SetVisible(0,True);
    end else FNextAppearance:=FElapsed+1;
  end;
  Target:=FAvatar.State.AppliedPowerWatts;
  if Target>10 then FReferencePower:=FReferencePower+
    (EnsureRange(Target,FFtp*0.30,FFtp*1.5)-FReferencePower)*(1-Exp(-Dt/90));
  PlanCompany(Dt,AvatarBike);
  for I:=0 to LocalBotCount-1 do begin
    A:=GetAgent(I);C:=TLocalBotController(A.PowerControl);
    if not A.Spawned then begin
      if (I=0)or FExcursion.Active or FAvatar.State.FreeTravel or not RiderMoving or A.Oncoming or
        (FElapsed<I*LocalBotJoinInterval) then Continue;
      Behind:=72+I*12;
      { At the start of an out-and-back ride there is no road behind yet.
        Wait, instead of spawning on the opposite-direction return branch. }
      if FAvatar.Path.OutAndBack and(Station(FAvatar.Path.Position)<Behind+5)then Continue;
      P:=FAvatar.Path.Position;FAvatar.Path.AdvanceFollow(P,-Behind);
      A.TeleportToPath(P);A.State.CumulativeDistance:=FAvatar.State.CumulativeDistance-Behind;
      A.State.CurrentSpeed:=FAvatar.State.CurrentSpeed;A.Spawned:=True;
    end;
    EffortInput:=Default(TBotEffortInput);SocialBrake:=0;
    EffortInput.SustainableWatts:=LocalBotSustainablePower(FProfiles[I],FReferencePower,FAvatar.State.AvatarMass);
    EffortInput.CapacitySeconds:=FProfiles[I].CapacitySeconds;
    EffortInput.RecoverySeconds:=FProfiles[I].RecoverySeconds;
    EffortInput.Aggression:=FProfiles[I].Aggression;
    EffortInput.Gap:=RouteGap(I);EffortInput.Speed:=A.State.CurrentSpeed;
    EffortInput.RiderSpeed:=FAvatar.State.CurrentSpeed;
    EffortInput.Racing:=not FExcursion.Active and not A.Oncoming and (EffortInput.RiderSpeed>0.5);
    EffortInput.JoiningGroup:=(I in[1,2])and(A.Effort.Overtakes=0)and
      (EffortInput.Gap< -18)and EffortInput.Racing;
    EffortInput.UnderPressure:=(EffortInput.Gap>0)and(EffortInput.Gap<30)and
      (EffortInput.RiderSpeed>EffortInput.Speed+0.4);
    EffortInput.CompanyControl:=FSocial.Riders[I+1].Control and RiderMoving and
      not FExcursion.Active and not A.Oncoming;
    if EffortInput.CompanyControl then begin
      SpeedError:=FSocial.Riders[I+1].FollowSpeed-A.State.CurrentSpeed;
      Resistance:=0.5*AirDensity*A.State.DragCoefficient*A.State.FrontalArea*Sqr(A.State.CurrentSpeed)+
        A.State.AvatarMass*Gravity*(Sin(DegToRad(A.State.CurrentSlopeAngle))+
        A.State.RollingResistance*Cos(DegToRad(A.State.CurrentSlopeAngle)));
      EffortInput.CompanyPower:=Max(0,(Resistance+A.State.AvatarMass*
        EnsureRange(SpeedError*0.65,-0.8,0.8))*Max(2,A.State.CurrentSpeed));
      { Light physical braking when coasting cannot close a downhill gap.
        Never set velocity or bypass the traffic limiter. }
      if EffortInput.CompanyPower<1 then SocialBrake:=EnsureRange(
        -Resistance-A.State.AvatarMass*SpeedError*0.65,0.0,60.0);
    end;
    WaitInput:=Default(TBotWaitInput);
    WaitInput.Started:=FStarted;WaitInput.RiderMoving:=RiderMoving;
    WaitInput.Distance:=A.State.CumulativeDistance;WaitInput.Gap:=RouteGap(I);
    WaitInput.Speed:=A.State.CurrentSpeed;WaitInput.Mass:=A.State.AvatarMass;
    WaitInput.GradeDeg:=A.State.CurrentSlopeAngle;
    WaitInput.RidingPower:=StepBotEffort(A.Effort,EffortInput,Dt);
    { Passing traffic is not part of the waiting company. Its creation is
      gated by player movement below, but a visible encounter may finish. }
    if FExcursion.Active and not A.Oncoming then begin
      { A fixed subset keeps riding. The others approach an interception
        point on the original route, refreshed only every 30 s / 15 m.
        No teleport, no new path, and no per-frame nearest-route scan. }
      C.SetEnabled(True);C.BrakeForce:=0;
      C.SetDesiredPower(EffortInput.SustainableWatts*0.8);
      A.Waiting.Mode:=bwmRiding;
      if I mod 3<>2 then begin
        WaitInput.RidingPower:=EffortInput.SustainableWatts*0.8;
        WaitControl:=StepBotExcursionWait(A.ExcursionWait,FExcursion,
          Station(A.Path.Position),FLength,WaitInput,Dt);
        C.SetEnabled(WaitControl.Enabled);C.SetDesiredPower(WaitControl.Power);
        C.BrakeForce:=WaitControl.BrakeForce;
        A.Waiting.StopDistance:=A.ExcursionWait.StopDistance;
        A.Waiting.Mode:=bwmApproaching;
        if A.ExcursionWait.Waiting then A.Waiting.Mode:=bwmWaiting;
        if not WaitControl.Enabled then begin
          A.State.AppliedPowerWatts:=0;A.State.CurrentSpeed:=0;
        end;
      end;
    end else if A.Oncoming then begin
      C.SetEnabled(FStarted);C.SetDesiredPower(WaitInput.RidingPower);C.BrakeForce:=0;
    end else begin
      WaitControl:=StepBotWait(A.Waiting,WaitInput,Dt);
      C.SetDesiredPower(WaitControl.Power);C.SetEnabled(WaitControl.Enabled);
      C.BrakeForce:=WaitControl.BrakeForce;
      if A.Waiting.Mode=bwmRiding then C.BrakeForce:=Max(C.BrakeForce,SocialBrake);
      if not WaitControl.Enabled then A.State.AppliedPowerWatts:=0;
    end;
  end;
  if FCrossAgent<>nil then begin
    if FCrossAgent.State.CumulativeDistance>=FCrossLength-25 then begin
      FCrossAgent.PowerControl.SetEnabled(False);
      FCrossAgent.State.CurrentSpeed:=0;FCrossAgent.State.AutoMove:=False;
    end;
    FCrossAgent.UpdateOffline(Dt,1/60,Max(4,Ceil(Dt*60)+1));
    CameraRelation(FCrossAgent,CameraDistance,InCamera);
    Distance:=(VisibilityPosition(FCrossAgent)-FAvatar.State.WorldPosition).Length;
    if BotCanDisappear(Distance,CameraDistance,InCamera)then RemoveCrossing;
  end;
  FSelectionTime:=FSelectionTime-Dt;
  if FSelectionTime>0 then Exit;
  FSelectionTime:=0.25;
  for I:=0 to LocalBotCount-1 do begin
    A:=GetAgent(I);if not A.Spawned then Continue;
    Distance:=(VisibilityPosition(A)-FAvatar.State.WorldPosition).Length;
    CameraRelation(A,CameraDistance,InCamera);
    if A.Visible then begin
      if BotCanDisappear(Distance,CameraDistance,InCamera)then begin
        SetVisible(I,False);
      end;
    end;
  end;
  if not FRenderEnabled or (FElapsed<FNextAppearance) then Exit;
  if not FExcursion.Active and not FAvatar.State.FreeTravel and RiderMoving and(FElapsed>=LocalBotJoinInterval) then TryCrossing;
  if FElapsed<FNextAppearance then Exit;
  if not FExcursion.Active and not FAvatar.State.FreeTravel and RiderMoving then TryOncoming;
  if FElapsed<FNextAppearance then Exit;
  CompanionLimit:=RenderCapacity;
  { ReserveTrafficSlot releases an unwatched distant companion when an
    encounter can actually start. A postponed encounter must not leave a
    permanently empty seat in the riding group. }
  if (FVisibleCount>=CompanionLimit)or(FVisibleCount>=RenderCapacity)or not FRenderEnabled then Exit;
  for I:=0 to LocalBotCount-1 do begin
    if(FCrossAgent<>nil)and(I=FCrossVisual)then Continue;
    A:=GetAgent(I);if not A.Spawned or A.Visible or A.Oncoming then Continue;
    Distance:=(VisibilityPosition(A)-FAvatar.State.WorldPosition).Length;
    Gap:=RouteGap(I);CameraRelation(A,CameraDistance,InCamera);
    if BotCanAppear(Gap,Distance,CameraDistance,InCamera)then begin
      SetVisible(I,True);Break; { at most one activation per selection tick }
    end;
  end;
end;

function TLocalBots.ReserveTrafficSlot:Boolean;
var I:Integer;Distance:Single;InCamera:Boolean;
begin
  if RenderCapacity=0 then Exit(False);
  if FVisibleCount>=RenderCapacity then
    for I:=0 to LocalBotCount-1 do
      if GetAgent(I).Visible and not GetAgent(I).Oncoming then begin
        CameraRelation(GetAgent(I),Distance,InCamera);
        if not InCamera and
          ((VisibilityPosition(GetAgent(I))-FAvatar.State.WorldPosition).Length>120) then begin
          SetVisible(I,False);Break;
        end;
      end;
  Result:=FVisibleCount<RenderCapacity;
end;

function TLocalBots.RenderCapacity:Integer;
begin Result:=Max(0,FRenderLimit) end;
function TLocalBots.ReserveAmbientSlot:Boolean;
begin Result:=ReserveTrafficSlot end;
procedure TLocalBots.SetExternalVisible(Value:Integer);
begin FExternalVisible:=EnsureRange(Value,0,LocalBotVisibleLimit) end;

procedure TLocalBots.TryOncoming;
const AheadM=280.0;
var A:TLocalBotAgent;P:TPathPosition;S,EndS,Distance,CameraDistance:Single;
  InCamera:Boolean;
begin
  A:=GetAgent(LocalBotOncomingIndex);
  if A.Spawned or (FElapsed<FNextOncoming) or (FAvatar.State.CurrentSpeed<2) or
    ((FCrossAgent<>nil)and(FCrossVisual=LocalBotOncomingIndex)) or
    (FBikes[LocalBotOncomingIndex]=nil) then Exit;
  { Never wrap an encounter across the endpoint onto the return branch. }
  if FAvatar.Path.OutAndBack then begin
    S:=Station(FAvatar.Path.Position);EndS:=FDistances[FAvatar.Path.PointCount div 2];
    if S>=EndS then EndS:=FLength;
    if S+AheadM+40>=EndS then Exit;
  end;
  P:=FAvatar.Path.Position;FAvatar.Path.AdvanceFollow(P,AheadM);
  { Avoid head-on traffic in single-track corridors. The shared lane manager
    assigns the normal right-hand offset relative to the REVERSED heading. }
  if FAvatar.Path.RoadWidthAt(P)<3 then Exit;
  A.TeleportToPath(FAvatar.Path.ReversedPosition(P));
  Distance:=(VisibilityPosition(A)-FAvatar.State.WorldPosition).Length;
  CameraRelation(A,CameraDistance,InCamera);
  if (Distance<200) or (CameraDistance<70) or (InCamera and(CameraDistance<220)) then Exit;
  if not ReserveTrafficSlot then Exit;
  A.StepDebt:=0;A.State.CumulativeDistance:=0;A.State.CurrentSpeed:=6;
  A.Spawned:=True;A.PowerControl.SetEnabled(True);
  ResetBotEffort(A.Effort,A.Effort.RandomState,
    LocalBotSustainablePower(FProfiles[LocalBotOncomingIndex],FReferencePower,FAvatar.State.AvatarMass)*0.89);
  A.PowerControl.SetDesiredPower(A.Effort.PowerWatts);
  SetVisible(LocalBotOncomingIndex,True);
end;

procedure TLocalBots.SetCrossings(const Value:TBotCrossingArray);
var I:Integer;
begin
  RemoveCrossing;FCrossRetryAt:=0;FCrossings:=Copy(Value);SetLength(FCrossUsed,Length(Value));
  FCrossGround:=nil;SetLength(FCrossGround,Length(Value));
  for I:=0 to High(FCrossUsed)do FCrossUsed[I]:=-1;
end;

function TLocalBots.PrepareCrossingGround(Index:Integer):Boolean;
var I:Integer;Y:Single;
begin
  Result:=True;
  if Length(FCrossGround[Index].Points)=0 then begin
    FCrossGround[Index].Points:=Copy(FCrossings[Index].Points);
    SetLength(FCrossGround[Index].Ready,Length(FCrossings[Index].Points));
    FCrossGround[Index].ReferenceY:=FAvatar.State.LastGroundY;
  end;
  { GPU ground probes complete asynchronously. Queue all missing samples,
    keep a fixed reference height, and retain completed points. Never wait
    for the GPU or restart the first sample each time the rider moves. }
  for I:=0 to High(FCrossGround[Index].Points)do
    if not FCrossGround[Index].Ready[I]then begin
      if Assigned(FAvatar.State.GroundQuery)and FAvatar.State.GroundQuery(
        FCrossGround[Index].Points[I].X,FCrossGround[Index].Points[I].Z,
        FCrossGround[Index].ReferenceY,Y)then begin
        FCrossGround[Index].Points[I].Y:=Y;FCrossGround[Index].Ready[I]:=True;
      end else Result:=False;
    end;
end;

procedure TLocalBots.CreateCrossing(RouteIndex,VisualIndex:Integer);
var T,S:TCastleTransform;B:TBikeInstance;
  Points:array of TVector3;Widths:array of Single;I:Integer;Start:TPathPosition;
begin
  if(FCrossAgent<>nil)or(RouteIndex<0)or(RouteIndex>=Length(FCrossings))or
    (VisualIndex<0)or(VisualIndex>=LocalBotCount)or GetAgent(VisualIndex).Visible then Exit;
  B:=TBikeInstance(FBikes[VisualIndex]);if B=nil then Exit;
  if not PrepareCrossingGround(RouteIndex)then Exit;
  FCrossOwner:=TComponent.Create(nil);FCrossRoute:=RouteIndex;FCrossVisual:=VisualIndex;
  FCrossAgent:=TLocalBotAgent.Create(FCrossOwner);
  try
    T:=TCastleTransform.Create(FCrossOwner);S:=TCastleTransform.Create(FCrossOwner);T.Add(S);
    FCrossAgent.SetupActor(T,S,nil,FViewport,nil,FLevel);
    FCrossAgent.PowerControl:=TPowerController.Create;FCrossAgent.SetController(FCrossAgent.PowerControl);
    FCrossAgent.RecreatePhysics(pmKinematicCurrent);FCrossAgent.SetPhysicsLOD(plMinimal);
    FCrossAgent.State.WheelContactAtOrigin:=True;
    FCrossAgent.State.AvatarMass:=FProfiles[VisualIndex].Body.WeightKg+9;
    if Assigned(FOnReady)then FOnReady(B,FCrossAgent);
    Points:=Copy(FCrossGround[RouteIndex].Points);SetLength(Widths,Length(Points));
    FCrossLength:=0;
    for I:=0 to High(Points)do begin
      Widths[I]:=FCrossings[RouteIndex].Width;
      if I>0 then FCrossLength:=FCrossLength+(Points[I]-Points[I-1]).Length;
    end;
    FCrossAgent.Path.LoadFromMemory(Points,Widths);
    FCrossAgent.Path.UsePreparedCornerHints(False);
    FCrossAgent.Initialize;FCrossAgent.InitializeAtStart(Points[0].Y);
    { The shared path follower is cyclic. Keep both endpoint joins outside
      the travelled portion; otherwise its lookahead sees a 180-degree
      corner at the first point and unnecessarily brakes the new cyclist. }
    Start.Segment:=0;Start.T:=0;FCrossAgent.Path.AdvanceFollow(Start,25);
    FCrossAgent.TeleportToPath(Start);FCrossAgent.State.CumulativeDistance:=25;
    FCrossAgent.Name:=FProfiles[VisualIndex].DisplayName;Inc(FCrossSerial);
    FCrossAgent.NetworkId:=-1000000-FCrossSerial;FCrossAgent.NetworkAuthority:=naLocalOnly;
    FCrossAgent.PowerControl.SetDesiredPower(160+35*FProfiles[VisualIndex].Ability);
    FCrossAgent.PowerControl.SetEnabled(True);FCrossAgent.Spawned:=True;
    FCrossAgent.State.CurrentSpeed:=6;
    GetAgent(VisualIndex).Actor.Scene.Remove(B.Group);S.Add(B.Group);
    FAgents.Add(FCrossAgent);FBikes.Add(B);FPoses.Add(TRiderPoseManager.Create(B));
    FCrossAgent.Physics.SetWheelProbeHalfSpan(B.AxleHalfSpanM,B.WheelRadiusM);
    SetVisible(LocalBotCount,True);
  except
    { A missing tile must skip this optional event, never stop the ride. }
    on E:Exception do begin
      Inc(FCrossFailed);FCrossError:=E.Message;RemoveCrossing;
    end;
  end;
end;

procedure TLocalBots.RemoveCrossing;
var B:TBikeInstance;
begin
  if FCrossAgent=nil then Exit;
  if FAgents.Count>LocalBotCount then begin
    SetVisible(LocalBotCount,False);
    B:=TBikeInstance(FBikes[LocalBotCount]);
    FCrossAgent.Actor.Scene.Remove(B.Group);GetAgent(FCrossVisual).Actor.Scene.Add(B.Group);
    TObject(FPoses[LocalBotCount]).Free;
    FPoses.Delete(LocalBotCount);FBikes.Delete(LocalBotCount);FAgents.Delete(LocalBotCount);
    Inc(FCrossRemoved);
  end else if Assigned(FCrossAgent.Actor)and Assigned(FCrossAgent.Actor.Scene)then begin
    { Also restore the borrowed model if creation failed between reparenting
      and publication in the roster. The bike keeps its original owner. }
    B:=TBikeInstance(FBikes[FCrossVisual]);
    FCrossAgent.Actor.Scene.Remove(B.Group);
    if (GetAgent(FCrossVisual).Actor.Scene.List=nil)or
      (GetAgent(FCrossVisual).Actor.Scene.List.IndexOf(B.Group)<0)then
      GetAgent(FCrossVisual).Actor.Scene.Add(B.Group);
  end;
  FreeAndNil(FCrossAgent);FreeAndNil(FCrossOwner);
end;

procedure TLocalBots.TryCrossing;
var I,J,Lap,Visual:Integer;V,P,D,U,ToCam:TVector3;Ahead,Dist,CamDist:Single;
begin
  if(FCrossAgent<>nil)or(RenderCapacity=0)or(FAvatar.State.CurrentSpeed<2)or
    (FElapsed<FCrossRetryAt)then Exit;
  Lap:=Floor(Max(0,FAvatar.State.CumulativeDistance)/Max(1,FLength));
  for I:=0 to High(FCrossings)do begin
    if FCrossUsed[I]=Lap then Continue;
    V:=FCrossings[I].Center-FAvatar.State.WorldPosition;V.Y:=0;
    Ahead:=TVector3.DotProduct(V,FAvatar.State.ForwardDir);Dist:=V.Length;
    if(Ahead<70)or(Ahead>220)or(Dist>240)then Continue;
    if not PrepareCrossingGround(I)then Continue;
    FViewport.Camera.GetView(P,D,U);
    ToCam:=FCrossings[I].Points[0]-P;ToCam.Y:=0;CamDist:=ToCam.Length;
    if(CamDist<180)and(TVector3.DotProduct(ToCam,D)>0.4*CamDist)then Continue;
    if not ReserveTrafficSlot then Exit;
    Visual:=-1;
    for J:=0 to LocalBotCount-1 do if not GetAgent(J).Visible and(FBikes[J]<>nil)then begin Visual:=J;Break end;
    if Visual<0 then Exit;
    CreateCrossing(I,Visual);
    if FCrossAgent<>nil then FCrossUsed[I]:=Lap
    else FCrossRetryAt:=FElapsed+2; { streaming can finish while approaching }
    Exit;
  end;
end;

procedure TLocalBots.SetRenderEnabled(Value:Boolean);
var I:Integer;B:TBikeInstance;
begin
  FRenderEnabled:=Value;
  for I:=0 to FBikes.Count-1 do begin
    B:=TBikeInstance(FBikes[I]);if B=nil then Continue;
    B.Group.Exists:=Value;
  end;
end;

procedure TLocalBots.SetAnimationEnabled(Value:Boolean);
var I:Integer;
begin
  if FAnimationEnabled=Value then Exit;
  FAnimationEnabled:=Value;
  for I:=0 to LocalBotCount-1 do if FBikes[I]<>nil then begin
    TBikeInstance(FBikes[I]).AnimationEnabled:=Value;
    { Disabling animation bakes the current pose once. }
    InvalidateShadowPose(I);
  end;
end;

procedure TLocalBots.SetRenderLimit(Value:Integer);
var I:Integer;
begin
  FRenderLimit:=EnsureRange(Value,0,LocalBotVisibleLimit);
  if(FVisibleCount>RenderCapacity)and(FCrossAgent<>nil)then RemoveCrossing;
  for I:=FAgents.Count-1 downto 0 do
    if(FVisibleCount>RenderCapacity)and GetAgent(I).Visible then SetVisible(I,False);
end;

procedure TLocalBots.SetPoseCachePolicy(Value:Integer);
var I:Integer;B:TBikeInstance;
begin
  FPoseCachePolicy:=EnsureRange(Value,-1,1);
  for I:=0 to FBikes.Count-1 do begin
    B:=TBikeInstance(FBikes[I]);
    if (B<>nil)and(B.RiderScene<>nil)then
      B.RiderScene.RenderOptions.CachedAnimationRevision:=Ord(FPoseCachePolicy<>0);
  end;
end;

function TLocalBots.CaptureReplay:TLocalBotsReplay;
var I:Integer;A:TLocalBotAgent;
begin
  Result:=Default(TLocalBotsReplay);
  Result.Started:=FStarted;
  Result.Excursion:=FExcursion;Result.Social:=FSocial;
  Result.Elapsed:=FElapsed;Result.SelectionTime:=FSelectionTime;Result.ReferencePower:=FReferencePower;
  Result.NextAppearance:=FNextAppearance;Result.NextOncoming:=FNextOncoming;
  for I:=0 to LocalBotCount-1 do begin A:=GetAgent(I);
    Result.Bots[I].Spawned:=A.Spawned;Result.Bots[I].Visible:=A.Visible;Result.Bots[I].StepDebt:=A.StepDebt;
    Result.Bots[I].AnimationDebt:=A.AnimationDebt;Result.Bots[I].HasBike:=FBikes[I]<>nil;
    Result.Bots[I].Effort:=A.Effort;
    Result.Bots[I].Waiting:=A.Waiting;
    Result.Bots[I].ExcursionWait:=A.ExcursionWait;
    Result.Bots[I].ControlEnabled:=A.PowerControl.AutoMove;
    Result.Bots[I].DesiredPower:=A.PowerControl.DesiredPowerWatts;
    Result.Bots[I].BrakeForce:=TLocalBotController(A.PowerControl).BrakeForce;
    if FBikes[I]<>nil then Result.Bots[I].Bike:=TBikeInstance(FBikes[I]).CaptureReplay;
    if FPoses[I]<>nil then Result.Bots[I].Pose:=TRiderPoseManager(FPoses[I]).CaptureReplay;
  end;
  Result.CrossUsed:=Copy(FCrossUsed);
  Result.CrossActive:=FCrossAgent<>nil;
  if Result.CrossActive then begin
    Result.CrossIdentity:=Pointer(FCrossAgent);Result.CrossRoute:=FCrossRoute;Result.CrossVisual:=FCrossVisual;
    Result.CrossState:=FCrossAgent.CaptureReplay;
    Result.CrossPose:=TRiderPoseManager(FPoses[LocalBotCount]).CaptureReplay;
  end;
end;

procedure TLocalBots.RestoreReplay(const Value:TLocalBotsReplay);
var I:Integer;A:TLocalBotAgent;
begin
  RemoveCrossing;
  FStarted:=Value.Started;
  FExcursion:=Value.Excursion;FSocial:=Value.Social;
  FElapsed:=Value.Elapsed;FSelectionTime:=Value.SelectionTime;FReferencePower:=Value.ReferencePower;
  for I:=0 to LocalBotCount-1 do begin A:=GetAgent(I);
    A.Spawned:=Value.Bots[I].Spawned;A.StepDebt:=Value.Bots[I].StepDebt;
    SetVisible(I,Value.Bots[I].Visible,False);
    A.AnimationDebt:=Value.Bots[I].AnimationDebt;
    A.Effort:=Value.Bots[I].Effort;
    A.Waiting:=Value.Bots[I].Waiting;
    A.ExcursionWait:=Value.Bots[I].ExcursionWait;
    A.PowerControl.SetEnabled(Value.Bots[I].ControlEnabled);
    A.PowerControl.SetDesiredPower(Value.Bots[I].DesiredPower);
    TLocalBotController(A.PowerControl).BrakeForce:=Value.Bots[I].BrakeForce;
    A.StartGroundPending:=A.Visible;
  end;
  FCrossUsed:=Copy(Value.CrossUsed);
  if Value.CrossActive then begin
    CreateCrossing(Value.CrossRoute,Value.CrossVisual);
    if FCrossAgent<>nil then FCrossAgent.RestoreReplay(Value.CrossState);
  end;
  for I:=0 to LocalBotCount-1 do if Value.Bots[I].HasBike and(FBikes[I]<>nil)then begin
    if FPoses[I]<>nil then TRiderPoseManager(FPoses[I]).RestoreReplay(Value.Bots[I].Pose);
    if(FCrossAgent<>nil)and(I=FCrossVisual)then
      TRiderPoseManager(FPoses[LocalBotCount]).RestoreReplay(Value.CrossPose);
    TBikeInstance(FBikes[I]).RestoreReplay(Value.Bots[I].Bike);
    Inc(TBikeInstance(FBikes[I]).RiderScene.RenderOptions.CachedAnimationRevision);
    InvalidateShadowPose(I);
  end;
  { Restoring a borrowed crossing model must not advance the spawn clock. }
  FNextAppearance:=Value.NextAppearance;FNextOncoming:=Value.NextOncoming;
end;

function TLocalBots.Diagnostics:TJSONObject;
var I:Integer;Rows:TJSONArray;A:TLocalBotAgent;B:TBikeInstance;P,V,BB,Saddle:TVector3;
  RiderDistance,CameraDistance:Single;InCamera:Boolean;
  Fit:TJSONObject;SeatExt,SaddleOff,Spacers,Stem:Single;
  Frame:TFrameComponent;Crank:TCranksetComponent;
begin
  Result:=TJSONObject.Create(['count',FAgents.Count,'company_count',LocalBotCount,
    'social_helper',FSocial.Helper,'social_recipient',FSocial.Recipient,
    'social_contact_time',FSocial.AssistTime,'social_hold_seconds',FSocial.AssistHold,
    'pose_cache_policy',FPoseCachePolicy,
    'crossings',Length(FCrossings),'cross_active',FCrossAgent<>nil,
    'cross_created',FCrossSerial,'cross_removed',FCrossRemoved,
    'cross_failed',FCrossFailed,'cross_error',FCrossError,
    'visible',FVisibleCount,'limit',FRenderLimit,'ambient_visible',FExternalVisible,
    'ready',FReady,'prepared',FPrepareIndex,'max_prepare_ms',Int64(FMaxPrepareMs),
    'last_switch_ms',Int64(FLastSwitchMs),'max_switch_ms',Int64(FMaxSwitchMs),
    'started',FStarted,'elapsed',FElapsed,'reference_power',FReferencePower,
    'route_excursion',FExcursion.Active,'excursion_station',FExcursion.Station,
    'excursion_clock',FExcursion.Clock,'excursion_revision',Int64(FExcursion.Revision),
    'next_appearance',FNextAppearance,'next_oncoming',FNextOncoming,
    'render_enabled',FRenderEnabled,'route_length',FLength,
    'avatar_station',Station(FAvatar.Path.Position),'out_and_back',FAvatar.Path.OutAndBack]);
  Rows:=TJSONArray.Create;Result.Add('bots',Rows);
  Result.Add('shader_warmup',FShaderWarmup.Diagnostics);
  Result.Add('prepare_stage_max_ms',TJSONArray.Create([Int64(FPrepareTimes[0]),Int64(FPrepareTimes[1]),
    Int64(FPrepareTimes[2]),Int64(FPrepareTimes[3]),Int64(FPrepareTimes[4])]));
  for I:=0 to LocalBotCount-1 do begin A:=GetAgent(I);P:=A.State.WorldPosition;
    V:=VisibilityPosition(A);RiderDistance:=(V-FAvatar.State.WorldPosition).Length;
    CameraRelation(A,CameraDistance,InCamera);
    Rows.Add(TJSONObject.Create(['index',I,'spawned',A.Spawned,'visible',A.Visible,
      'social',SocialModeName(FSocial.Riders[I+1].Mode),'partner',FSocial.Riders[I+1].Partner,
      'social_speed',FSocial.Riders[I+1].FollowSpeed,'social_line',FSocial.Riders[I+1].LineOffset,
      'drafts',Int64(FSocial.Riders[I+1].Drafts),'lead_changes',Int64(FSocial.Riders[I+1].Changes),
      'helps',Int64(FSocial.Riders[I+1].Helps),'partner_looks',Int64(FSocial.Riders[I+1].Looks),
      'oncoming',A.Oncoming,'heading',TJSONArray.Create([A.State.ForwardDir.X,A.State.ForwardDir.Y,A.State.ForwardDir.Z]),
      'model_loaded',FBikes[I]<>nil,'ability',FProfiles[I].Ability,
      'effort',BotEffortModeName(A.Effort.Mode),'reserve_pct',A.Effort.Energy*100,
      'fatigue_pct',A.Effort.Fatigue*100,'desired_watts',A.Effort.PowerWatts,
      'effort_time',A.Effort.ModeTime,'chases',A.Effort.Chases,'overtakes',A.Effort.Overtakes,
      'attacks',A.Effort.Attacks,'recoveries',A.Effort.Recoveries,
      'gap',RouteGap(I),'distance',A.State.CumulativeDistance,'speed',A.State.CurrentSpeed,
      'waiting',BotWaitModeName(A.Waiting.Mode),'stop_distance',A.Waiting.StopDistance,
      'power',A.State.AppliedPowerWatts,'physics_lod',Ord(A.PhysicsLOD),
      'visibility_position',TJSONArray.Create([V.X,V.Y,V.Z]),
      'rider_distance',RiderDistance,'camera_distance',CameraDistance,'in_camera',InCamera,
      'ground_pending',A.StartGroundPending,'ground_valid',A.Physics.GroundPlacementValid,
      'position',TJSONArray.Create([P.X,P.Y,P.Z]),'name',A.Name,'catalog_index',FProfiles[I].CatalogIndex,'body',WriteRiderBody(FProfiles[I].Body)]));
    B:=TBikeInstance(FBikes[I]);
    Rows.Objects[Rows.Count-1].Add('bike_family',BikeFamilySlugs[FProfiles[I].BikeFamily]);
    Rows.Objects[Rows.Count-1].Add('paint_pattern',FProfiles[I].PaintPattern);
    if B<>nil then Rows.Objects[Rows.Count-1].Add('bike_preset',B.Preset);
    if (B<>nil)and(B.RiderScene<>nil)then begin
      if FPoses[I]<>nil then begin
        Rows.Objects[Rows.Count-1].Add('pose',TRiderPoseManager(FPoses[I]).CurrentPoseName);
        Rows.Objects[Rows.Count-1].Add('look_yaw',TRiderPoseManager(FPoses[I]).Attention.Frame.Yaw);
        Rows.Objects[Rows.Count-1].Add('look_events',Integer(TRiderPoseManager(FPoses[I]).Attention.Events));
      end;
      Rows.Objects[Rows.Count-1].Add('pedal_phase',B.CaptureReplay.Phase);
      Rows.Objects[Rows.Count-1].Add('pose_cache_revision',Int64(B.RiderScene.RenderOptions.CachedAnimationRevision));
      Rows.Objects[Rows.Count-1].Add('model_enabled',B.Group.Exists);
      Rows.Objects[Rows.Count-1].Add('shared_character',B.CharacterActor<>nil);
      if B.CharacterActor<>nil then
        Rows.Objects[Rows.Count-1].Add('character_frames',Int64(B.CharacterActor.PublishedFrames));
      ReadFitAdjustments(B,SeatExt,SaddleOff,Spacers,Stem);
      Fit:=TJSONObject.Create(['seatpost_mm',SeatExt,'saddle_offset_mm',SaddleOff,
        'spacers_mm',Spacers,'stem_mm',Stem,'wheelbase_mm',B.AxleHalfSpanM*2000]);
      Rows.Objects[Rows.Count-1].Add('fit',Fit);
      if B.BikeAnchor('bb',BB) and B.BikeAnchor('saddle_contact',Saddle) then
        Fit.Add('saddle_height_mm',(Saddle-BB).Length*1000);
      Frame:=TFrameComponent(B.Component(TFrameComponent));
      if Frame<>nil then begin
        Fit.Add('seat_tube_mm',Frame.SeatTubeLength);
        Fit.Add('stack_mm',Frame.Stack);Fit.Add('reach_mm',Frame.Reach);
      end;
      Crank:=TCranksetComponent(B.Component(TCranksetComponent));
      if Crank<>nil then Fit.Add('crank_mm',Crank.CrankLength);
    end;
  end;
  Rows:=TJSONArray.Create;Result.Add('crossing_routes',Rows);
  for I:=0 to High(FCrossings)do begin P:=FCrossings[I].Center;
    Rows.Add(TJSONObject.Create(['distance',FCrossings[I].RouteDistance,
      'way',FCrossings[I].WayId,'width',FCrossings[I].Width,
      'points',Length(FCrossings[I].Points),'center',TJSONArray.Create([P.X,P.Y,P.Z])]));
  end;
  if FCrossAgent<>nil then begin
    P:=FCrossAgent.State.WorldPosition;
    Result.Add('cross_bot',TJSONObject.Create(['route',FCrossRoute,'visual',FCrossVisual,
      'distance',FCrossAgent.State.CumulativeDistance,'length',FCrossLength,
      'position',TJSONArray.Create([P.X,P.Y,P.Z])]));
  end;
end;
end.

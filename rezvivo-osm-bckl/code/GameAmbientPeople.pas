unit GameAmbientPeople;
{$mode objfpc}{$H+}
interface
uses GameLocalLightShadows, Classes, SysUtils, CastleVectors, CastleScene, CastleTransform, CastleViewport,
  GamePedestrianAnimation, CharacterCheer, GamePhysicalAgent, GamePhysicsCommon, GamePath, GameLocalBots, GameAmbientPeopleProfile,
  RiderTripo, CharacterActors, CharacterArchetypes, GameRiderShaderWarmup, GameBotShadow, GameRiderVisibility, GameCameraRiderClearance, Osm3dTravelRoads, GameSpectators, GameSpectatorBehavior, fpjson;
const AmbientModelCount=8; AmbientRoutePoints=64;
  AmbientPreparedCount=AmbientModelCount+SpectatorCapacity;
type
  TCharacterReady=procedure(Character:TCharacterInstance; Agent:TPhysicalAgent)of object;
  TAmbientRoadQuery=function(const Position:TVector3;Radius:Single):TTravelRoads of object;
  TAmbientRoute=record
    Count:Integer;
    Points:array[0..AmbientRoutePoints-1]of TVector3;
    Widths:array[0..AmbientRoutePoints-1]of Single;
    Length:Single;
    Footway:Boolean;
  end;
  TAmbientYield=record
    Hold,ProbeDelay,ProbeAge,ProbeWidth:Single;
    ProbeCenter,ProbeForward,SafeCenter,SafeForward:TVector3;
    Pending,Safe:Boolean;
  end;
  TAmbientSlotReplay=record
    Active:Boolean;
    Serial:Integer;
    Route:TAmbientRoute;
    State:TAgentReplayState;
    Phase,AnimationDebt:Single;
    Yield:TAmbientYield;
    Behavior:TSpectatorState;
    WatchYaw:Single;
  end;
  TAmbientReplay=record
    Clock,NextAt:Double;
    Started:Boolean;
    Serial:Integer;
    Slots:array[0..AmbientModelCount-1]of TAmbientSlotReplay;
    Spectators:TSpectatorReplay;
  end;
  { Independent bounded population. Prepared definitions are shared with
    the spectator pool; pedestrians no longer displace cycling companions. }
  TAmbientPeople=class
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FPlacement:TCastleTransform;
    FAvatar:TPhysicalAgent;
    FLanes:TLaneManager;
    FPassers:TSpectatorPassers;
    FPasserDebt:Single;

    FCompany:TLocalBots;
    FProfiles:array[0..AmbientModelCount-1]of TAmbientProfile;
    FAgents:array[0..AmbientModelCount-1]of TLocalBotAgent;
    FCharacters:array[0..AmbientModelCount-1]of TCharacterInstance; { borrowed when Definition exists }
    FDefinitions:array[0..AmbientModelCount-1]of ICharacterDefinition;
    FResourceKeys:array[0..AmbientModelCount-1]of string;
    FActors:array[0..AmbientModelCount-1]of TCharacterActor;
    FRoots:array[0..AmbientModelCount-1]of TCastleTransform;
    FDetail,FFarBody:array[0..AmbientModelCount-1]of Boolean;
    FBreathPhase:array[0..AmbientModelCount-1]of Double;
    FBreathLoad:array[0..AmbientModelCount-1]of Single;
    FSun:TVector3;
    FHasSun:Boolean;
    FShadows:array[0..AmbientModelCount-1]of TBotShadow;
    FWorker:TTripoGlbWorker;
    FWarmup:TRiderShaderWarmup;
    FWarmIndex:Integer;
    FError:string;
    FIndex,FStage,FActive,FSerial,FSpawned,FRemoved:Integer;
    FSeed:Cardinal;
    FReady,FPreparing,FStarted,FRenderEnabled:Boolean;
    FClock,FNextAt,FRetryAt:Double;
    FMaxPrepareMs:QWord;
    FRoutes:array[0..AmbientModelCount-1]of TAmbientRoute;
    FYields:array[0..AmbientModelCount-1]of TAmbientYield;
    FSerials:array[0..AmbientModelCount-1]of Integer;
    FSpectators:TSpectators;
    FModels:TPedestrianModels;
    FAnimation:array[0..AmbientModelCount-1] of TPedestrianAnimator;
    FBehavior:array[0..AmbientModelCount-1] of TSpectatorState;
    FWatchYaw:array[0..AmbientModelCount-1] of Single;
    FOnReady:TCharacterReady;
    FRoadQuery:TAmbientRoadQuery;
    FFootwaySurface:TGroundQueryFunc;
    procedure PrepareMotion(Index:Integer;Dt,Speed,Slope,Phase:Single;Still:Boolean=False);
    procedure SetFlagGeoQuery(Query:TFlagGeoQuery);
    procedure WarmupContextClose(Sender:TObject);
    function BuildRoute(RunningBack:Boolean;Ahead:Single;out Route:TAmbientRoute):Boolean;
    procedure Hide(Index:Integer=-1);
    procedure Attach(Index:Integer);
    procedure CameraRelation(const P:TVector3;out Distance:Single;out InCamera:Boolean);
    function TrySpawn(Index:Integer;Ahead:Single;CheckVisibility:Boolean):Boolean;
    procedure SamplePassers;
    procedure PlanTraffic(Index:Integer;Dt:Single);
    function GetPreparedCount:Integer;
    function GetActiveAgent:TLocalBotAgent;
  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Level:TCastleScene;
      Avatar:TPhysicalAgent;Company:TLocalBots;Seed:Cardinal);
    destructor Destroy;override;
    procedure PrepareNext;
    function WarmResources:Boolean;
    procedure InvalidateResources;
    procedure ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
    procedure SetRenderEnabled(Enabled:Boolean);
    procedure BeforePhysics(Dt:Single;Enabled:Boolean);
    procedure UpdatePhysics(Dt:Single);
    procedure BeginAnimation(Dt:Single;Enabled:Boolean);
    procedure Animate(Dt:Single;Enabled:Boolean);
    procedure RefreshPose(Character:TCharacterInstance);
    procedure OfferCameraPeople(var Lens:TPeopleLensPath);
    procedure BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
    procedure UpdateVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean;PhysicsDt:Single);
    procedure OfferLocalShadows(Shadows:TLocalLightShadows);
    procedure SetSun(const Direction:TVector3);
    procedure AnimateCharacter(Index:Integer;Dt,Speed,Slope:Single;Phase:Single=-1);
    procedure AppendShadowCasters(List:TCastleTransformList;UseRtx:Boolean);
    function Character(Index:Integer):TCharacterInstance;
    function ReadCharacter(Index:Integer):TCharacterInstance;
    function CaptureReplay:TAmbientReplay;
    procedure RestoreReplay(const State:TAmbientReplay);
    function Diagnostics:TJSONObject;
    function AgentAt(Index:Integer):TLocalBotAgent;
    function AgentSerial(Index:Integer):Integer;
    { Isolated MCP regression only; actual encounters always pass visibility checks. }
    function ProbeSpawn(Kind:TAmbientKind;Ahead:Single):Boolean;
    property Ready:Boolean read FReady;
    property PreparedCount:Integer read GetPreparedCount;
    property OnReady:TCharacterReady read FOnReady write FOnReady;
    property FlagGeoQuery:TFlagGeoQuery write SetFlagGeoQuery;
    procedure SetVergeSurface(Query:TSpectatorSurfaceQuery);
    property RoadQuery:TAmbientRoadQuery read FRoadQuery write FRoadQuery;
    property FootwaySurface:TGroundQueryFunc read FFootwaySurface write FFootwaySurface;
    property ActiveAgent:TLocalBotAgent read GetActiveAgent;
    property Serial:Integer read FSerial;
  end;
function BuildAmbientFootway(const Roads:TTravelRoads;const Origin,Forward:TVector3;
  Surface:TGroundQueryFunc;out Route:TAmbientRoute;out StartAt:Single):Boolean;
function BuildAmbientRoadRoute(const Roads:TTravelRoads;const Rider:TVector3;
  Reverse:Boolean;out Route:TAmbientRoute):Boolean;
implementation
uses Osm3dVehicleData, Osm3dSceneLighting, CharacterGpuProgramPreparation, CharacterResourceIdentity, BikeGpuSkin, Math, CastleTimeUtils, CastleURIUtils, jsonparser, RiderBodyParameters,
  RiderGarmentState, RiderHeadAppearance, GameAgentControllers, GameRiderTraffic,
  GameBikeAvatar, GameRiderWardrobe, GamePedestrianTraffic, AppSettings, DebugLog,
  CastleApplicationProperties;

function BuildAmbientRoadRoute(const Roads:TTravelRoads;const Rider:TVector3;
  Reverse:Boolean;out Route:TAmbientRoute):Boolean;
var I,J,Index,Direction,Next,ND,K:Integer;P,Q,D,V:TVector3;
  Distance,Best,Score,Dot,L:Single;Used:array of Boolean;
begin
  Route:=Default(TAmbientRoute);Result:=False;Index:=-1;Best:=1e30;Direction:=1;
  for I:=0 to High(Roads)do begin
    if(Roads[I].Width<1.8)or(Roads[I].Width>10)then Continue;
    for K:=0 to 1 do begin
      if K=0 then P:=Roads[I].A else P:=Roads[I].B;
      Distance:=Sqrt(RoadDistanceSq(P,Rider));
      if(Distance<55)or(Distance>150)then Continue;
      Score:=Abs(Distance-85);
      if Score<Best then begin Best:=Score;Index:=I;Direction:=1-2*K end;
    end;
  end;
  if Index<0 then Exit;
  if Reverse then Direction:=-Direction;
  SetLength(Used,Length(Roads));
  for K:=0 to AmbientRoutePoints-2 do begin
    Used[Index]:=True;
    if Direction>0 then begin P:=Roads[Index].A;Q:=Roads[Index].B end
    else begin P:=Roads[Index].B;Q:=Roads[Index].A end;
    if Route.Count=0 then begin Route.Points[0]:=P;Route.Widths[0]:=Roads[Index].Width;Route.Count:=1 end;
    L:=(Q-P).Length;if L<0.1 then Break;
    Route.Points[Route.Count]:=Q;Route.Widths[Route.Count]:=Roads[Index].Width;
    Inc(Route.Count);Route.Length:=Route.Length+L;if Route.Length>=260 then Break;
    D:=(Q-P).Normalize;Next:=-1;Best:=-2;
    for J:=0 to High(Roads)do begin
      if Used[J]or(Roads[J].Width<1.8)or(Roads[J].Width>10)then Continue;
      ND:=0;
      if RoadDistanceSq(Q,Roads[J].A)<0.25 then begin ND:=1;V:=Roads[J].B-Roads[J].A end
      else if RoadDistanceSq(Q,Roads[J].B)<0.25 then begin ND:=-1;V:=Roads[J].A-Roads[J].B end;
      if(ND=0)or(V.Length<0.1)then Continue;
      Dot:=TVector3.DotProduct(D,V.Normalize);if Dot<0.1 then Continue;
      Score:=Dot;if Roads[J].WayId=Roads[Index].WayId then Score:=Score+0.15;
      if Score>Best then begin Best:=Score;Next:=J;Direction:=ND end;
    end;
    if Next<0 then Break;Index:=Next;
  end;
  Result:=(Route.Count>=2)and(Route.Length>=35);
end;

{ Find a real parallel sidewalk once, when an ambient walker spawns. The
  finished centreline also goes into the replay. Do not query OSM per step.
  Unknown or motor ways and other vertical levels can never extend a walk. }
function BuildAmbientFootway(const Roads:TTravelRoads;const Origin,Forward:TVector3;
  Surface:TGroundQueryFunc;out Route:TAmbientRoute;out StartAt:Single):Boolean;
type
  TBranch=record
    Points:array[0..(AmbientRoutePoints div 2)-2] of TVector3;
    Widths:array[0..(AmbientRoutePoints div 2)-2] of Single;
    Count:Integer;
    Length:Single;
  end;
var
  I,J,Attempt,Index,Sign:Integer;
  T,Cost,Best,Along,Lateral,Height:Single;
  Q,D,Anchor:TVector3;
  Before,After:TBranch;
  Used,Rejected:array of Boolean;
  function Candidate(K:Integer):Boolean;
  begin
    with Roads[K] do Result:=(Width>=1.15)and(Width<=6)and
      ((Traffic.Flags and (TRAFFIC_KNOWN or TRAFFIC_MOTOR))=TRAFFIC_KNOWN)and
      (RoadDistanceSq(A,B)>0.09);
  end;
  function AtSidewalk(const P:TVector3;Ref:Single;out Y:Single):Boolean;
  begin
    Result:=Surface(P.X,P.Z,Ref,Y)and(Abs(Y-Ref)<0.68);
  end;
  procedure Trace(Sense:Integer;MaxTravel:Single;out Part:TBranch);
  var Current,Next,NDir,K,Dir:Integer;
      P,Target,Delta,Heading,V,Test:TVector3;
      L,Dot,W,Score,Highest,Ref,Level:Single;
  begin
    Part.Count:=0;Part.Length:=0;
    P:=Anchor;Current:=Index;Dir:=Sense;
    while Part.Count<Length(Part.Points) do begin
      Used[Current]:=True;
      Heading:=Roads[Current].B-Roads[Current].A;Heading.Y:=0;
      Heading:=Heading.Normalize*Dir;
      if Dir>0 then Target:=Roads[Current].B else Target:=Roads[Current].A;
      Delta:=Target-P;Delta.Y:=0;L:=Delta.Length;
      if L>0.15 then begin
        if L>MaxTravel-Part.Length then begin
          L:=MaxTravel-Part.Length;
          Target:=P+Heading*L;
          if (Roads[Current].Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0 then
            Target.Y:=RoadProjection(Target,Roads[Current],W).Y;
        end;
        if (Roads[Current].Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0 then Target.Y:=P.Y;
        if Abs(Target.Y-P.Y)>0.45+L*0.25 then Exit;
        Test:=(P+Target)*0.5;
        if not AtSidewalk(Test,Test.Y,Level) then Exit;
        Part.Points[Part.Count]:=Target;
        Part.Widths[Part.Count]:=Roads[Current].Width;
        Inc(Part.Count);Part.Length:=Part.Length+L;
        if Part.Length>=MaxTravel-0.1 then Exit;
        P:=Target;
      end;
      Highest:=0;Next:=-1;
      for K:=0 to High(Roads) do begin
        if Used[K] or not Candidate(K) then Continue;
        if RoadDistanceSq(P,Roads[K].A)<0.04 then begin
          NDir:=1;V:=Roads[K].B-Roads[K].A;Ref:=Roads[K].A.Y;
        end else if RoadDistanceSq(P,Roads[K].B)<0.04 then begin
          NDir:=-1;V:=Roads[K].A-Roads[K].B;Ref:=Roads[K].B.Y;
        end else Continue;
        if ((Roads[K].Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0)and(Abs(P.Y-Ref)>0.65) then Continue;
        V.Y:=0;V:=V.Normalize*NDir;
        Dot:=TVector3.DotProduct(Heading,V);if Dot<0.6 then Continue;
        Score:=Dot;if Roads[K].WayId=Roads[Current].WayId then Score:=Score+0.12;
        if Score<=Highest then Continue;
        Test:=P+V*Min(1.5,0.5*Sqrt(RoadDistanceSq(Roads[K].A,Roads[K].B)));
        if not AtSidewalk(Test,P.Y,Level) then Continue;
        Highest:=Score;Next:=K;Dir:=NDir;
      end;
      if Next<0 then Exit;
      Current:=Next;
    end;
  end;
begin
  Result:=False;StartAt:=0;Route:=Default(TAmbientRoute);
  if not Assigned(Surface)or(Length(Roads)=0) then Exit;
  SetLength(Used,Length(Roads));SetLength(Rejected,Length(Roads));
  for Attempt:=1 to 5 do begin
    Index:=-1;Best:=1e10;Sign:=1;
    for I:=0 to High(Roads) do begin
      if Rejected[I] or not Candidate(I) then Continue;
      Q:=RoadProjection(Origin,Roads[I],T);
      D:=Q-Origin;
      if RoadDistanceSq(Q,Origin)>Sqr(10.0) then Continue;
      if ((Roads[I].Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0) and (Abs(D.Y)>0.7) then Continue;
      Lateral:=D.Z*Forward.X-D.X*Forward.Z;
      { A shared path may be tagged as a footway under the bike itself.
        Only a separate walk can allow cheering near its centre. Otherwise
        keep looking for a sidewalk or use the normal edge/shoulder plan. }
      if Abs(Lateral)<Roads[I].Width*0.5+0.45 then Continue;
      D:=Roads[I].B-Roads[I].A;D.Y:=0;
      Along:=TVector3.DotProduct(D.Normalize,Forward);
      if Abs(Along)<0.78 then Continue;
      Cost:=Sqrt(RoadDistanceSq(Q,Origin))+3.0*(1-Abs(Along));
      if Lateral<0 then Cost:=Cost+1.6;
      if Cost>=Best then Continue;
      if not AtSidewalk(Q,Origin.Y,Height) then begin Rejected[I]:=True;Continue end;
      Q.Y:=Height;Best:=Cost;Index:=I;Anchor:=Q;Sign:=1;
      if Along<0 then Sign:=-1;
    end;
    if Index<0 then Exit;
    Rejected[Index]:=True;FillChar(Used[0],Length(Used)*SizeOf(Boolean),0);
    Trace(-Sign,18,Before);Trace(Sign,110,After);
    if (Before.Length<5)or(After.Length<27) then Continue;
    for J:=Before.Count-1 downto 0 do begin
      Route.Points[Route.Count]:=Before.Points[J];Route.Widths[Route.Count]:=Before.Widths[J];
      Inc(Route.Count);
    end;
    Route.Points[Route.Count]:=Anchor;Route.Widths[Route.Count]:=Roads[Index].Width;Inc(Route.Count);
    for J:=0 to After.Count-1 do begin
      Route.Points[Route.Count]:=After.Points[J];Route.Widths[Route.Count]:=After.Widths[J];
      Inc(Route.Count);
    end;
    for J:=1 to Route.Count-1 do begin
      Route.Length:=Route.Length+(Route.Points[J]-Route.Points[J-1]).Length;
      if J=Before.Count then StartAt:=Route.Length;
    end;
    Route.Footway:=True;
    Exit(True);
  end;
end;


constructor TAmbientPeople.Create(Owner:TComponent;Viewport:TCastleViewport;Level:TCastleScene;
  Avatar:TPhysicalAgent;Company:TLocalBots;Seed:Cardinal);
var I:Integer;T,S:TCastleTransform;A:TLocalBotAgent;
begin
  inherited Create;FOwner:=Owner;FViewport:=Viewport;FAvatar:=Avatar;FCompany:=Company;
  if Company<>nil then FPlacement:=Company.RoadUsers else if Viewport<>nil then FPlacement:=Viewport.Items;
  if(GetEnvironmentVariable('REZVIVO_TEST_NO_HARDWARE')='1')and
    (GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')<>'')then
    Seed:=Cardinal(StrToQWordDef(GetEnvironmentVariable('REZVIVO_TEST_BOT_SEED'),Seed));
  FSeed:=Seed;FActive:=-1;FNextAt:=3+(Seed mod 4);FRenderEnabled:=True;FWarmup:=TRiderShaderWarmup.Create;
  FModels:=TPedestrianModels.Create;
  if FViewport<>nil then FViewport.Items.Add(FModels.Crowd);
  FSpectators:=TSpectators.Create(Owner,Viewport,Avatar,Seed,FModels);
  ApplicationProperties.OnGLContextCloseObject.Add(@WarmupContextClose);
  for I:=0 to AmbientModelCount-1 do begin
    { The eight shared garment definitions are immutable after prewarm. }
    FProfiles[I]:=AmbientPoolProfile(I,Seed,WorldSnowCover>0.18);
    T:=TCastleTransform.Create(FOwner);T.Name:='AmbientPerson'+IntToStr(I);
    S:=TCastleTransform.Create(FOwner);S.Name:='AmbientPersonScene'+IntToStr(I);T.Add(S);
    A:=TLocalBotAgent.Create(FOwner);FAgents[I]:=A;A.Name:=FProfiles[I].Name;
    A.SetupActor(T,S,nil,Viewport,nil,Level);
    A.PowerControl:=TPowerController.Create;A.SetController(A.PowerControl);
    A.RecreatePhysics(pmKinematicCurrent);A.State.Walking:=True;A.State.WheelContactAtOrigin:=True;
    A.State.AvatarMass:=FProfiles[I].Body.WeightKg;A.Physics.SetWheelProbeHalfSpan(0.18);
    A.State.CollisionHalfWidth:=0.28;A.State.CollisionBodyHeight:=FProfiles[I].Body.HeightCm*0.01;
    A.SetPhysicsLOD(plReduced);A.Initialize;
  end;
end;
destructor TAmbientPeople.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@WarmupContextClose);
  Hide;FreeAndNil(FSpectators);FreeAndNil(FWorker);FreeAndNil(FWarmup);
  for I:=0 to AmbientModelCount-1 do begin
    FreeAndNil(FAnimation[I]);FreeAndNil(FShadows[I]);FreeAndNil(FActors[I]);
    if FDefinitions[I]=nil then FreeAndNil(FCharacters[I])else FCharacters[I]:=nil;
    FDefinitions[I]:=nil;FreeAndNil(FRoots[I]);FreeAndNil(FAgents[I]);
  end;
  if (FViewport<>nil) and (FModels<>nil) then FViewport.Items.Remove(FModels.Crowd);
  FModels.Free;
  inherited;
end;
function TAmbientPeople.Character(Index:Integer):TCharacterInstance;
begin
  Result:=nil;if(Index<0)or(Index>=AmbientModelCount)then Exit;
  if FActors[Index]<>nil then Result:=FActors[Index].AcquireEvaluation else Result:=FCharacters[Index];
end;
function TAmbientPeople.ReadCharacter(Index:Integer):TCharacterInstance;
begin
  Result:=nil;if(Index<0)or(Index>=AmbientModelCount)then Exit;
  if FActors[Index]<>nil then Result:=FActors[Index].ReadEvaluation else Result:=FCharacters[Index];
end;
function TAmbientPeople.GetPreparedCount:Integer;
begin Result:=FIndex+FSpectators.PreparedCount end;

procedure TAmbientPeople.SetVergeSurface(Query:TSpectatorSurfaceQuery);
begin
  FSpectators.VergeSurface:=Query;
end;
function TAmbientPeople.AgentAt(Index:Integer):TLocalBotAgent;
begin
  Result:=nil;if(Index>=0)and(Index<AmbientModelCount)and FAgents[Index].Spawned then Result:=FAgents[Index];
end;
function TAmbientPeople.AgentSerial(Index:Integer):Integer;
begin Result:=0;if(Index>=0)and(Index<AmbientModelCount)then Result:=FSerials[Index] end;
function TAmbientPeople.GetActiveAgent:TLocalBotAgent;
var I:Integer;
begin Result:=nil;for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then Exit(FAgents[I])end;

procedure TAmbientPeople.WarmupContextClose(Sender:TObject);
begin FWarmIndex:=0;FModels.ContextLost;FSpectators.InvalidateResources end;

procedure TAmbientPeople.InvalidateResources;
begin FWarmIndex:=0;FModels.ContextLost;FWarmup.Finish;FSpectators.InvalidateResources end;

function TAmbientPeople.WarmResources:Boolean;
begin
  Result:=False;if not FReady then Exit;
  if FWarmIndex>=AmbientModelCount then Exit(FModels.Warm(FViewport,FWarmup) and FSpectators.WarmResources);
  if(FCharacters[FWarmIndex]=nil)or FWarmup.Step(FViewport,
    FAgents[FWarmIndex].Actor.Transform,FRoots[FWarmIndex],FCharacters[FWarmIndex].Scene,FActors[FWarmIndex])then
    Inc(FWarmIndex);
  Result:=FWarmIndex>=AmbientModelCount;
  if Result then begin FWarmup.Finish;Result:=FModels.Warm(FViewport,FWarmup) and FSpectators.WarmResources end;
end;

procedure TAmbientPeople.SetFlagGeoQuery(Query:TFlagGeoQuery);
begin FModels.GeoQuery:=Query;FModels.ResetOrigin end;

procedure TAmbientPeople.PrepareNext;
var C:TCharacterInstance;A:TLocalBotAgent;
  Path:string;Slot:TClothSlot;Advance:Boolean;Tick:QWord;Driver:TGpuRiderSkin;
begin
  if FReady or FPreparing then Exit;
  if FIndex>=AmbientModelCount then begin
    if FAvatar<>nil then FModels.StartAt(FAvatar.State.WorldPosition);
    if not FModels.Warm(FViewport,FWarmup) then Exit;
    FSpectators.PrepareNext(FDefinitions[FSpectators.PreparedCount mod AmbientModelCount],
      FProfiles[FSpectators.PreparedCount mod AmbientModelCount]);
    FReady:=FSpectators.PreparedCount>=SpectatorCapacity;
    if FReady then begin FWarmIndex:=AmbientModelCount;FWarmup.Finish;FSpectators.Reset(FAvatar)end;
    Exit;
  end;
  FPreparing:=True;Tick:=GetTickCount64;
  try
    C:=FCharacters[FIndex];A:=FAgents[FIndex];Advance:=True;
    try
      case FStage of
        0:begin
          Path:=WardrobeRiderPathFor(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'),FProfiles[FIndex].Outfit,True);
          FResourceKeys[FIndex]:=CharacterTopologyKey(CharacterResourceStamp(ResolveGlbFilesystemPath(Path)));
          FDefinitions[FIndex]:=PreparedCharacterDefinitions.Acquire(FResourceKeys[FIndex]);
          if FDefinitions[FIndex]<>nil then begin
            FActors[FIndex]:=FModels.NewActor(FOwner,FDefinitions[FIndex],FProfiles[FIndex]);
            C:=FActors[FIndex].AcquireEvaluation;FCharacters[FIndex]:=C;
            for Slot:=Low(Slot)to High(Slot)do C.SetClothColor(Slot,FProfiles[FIndex].Colors[Slot]);
            FActors[FIndex].CommitIfEvaluating;
          end else begin
            FWorker:=TTripoGlbWorker.Create(Path);
            C:=TCharacterInstance.Create;FCharacters[FIndex]:=C;
            C.ClothDyeMode:=cdmShader;
            for Slot:=Low(Slot)to High(Slot)do C.StageClothColor(Slot,FProfiles[FIndex].Colors[Slot]);
          end;
          FRoots[FIndex]:=TCastleTransform.Create(FOwner);
          A.Actor.Scene.Add(FRoots[FIndex]);
        end;
        1:begin
          if FWorker<>nil then begin
            if not FWorker.Finished then Exit;
            if not C.LoadPrepared(FWorker.Prepared)then
              raise Exception.Create('Pedestrian model unavailable: '+C.LastError);
            FreeAndNil(FWorker);
            C.ApplyBodyParameters(FProfiles[FIndex].Body);
          end else C:=Character(FIndex);
          if C.Garment<>nil then C.Garment.ConfigureGarment(DefaultRiderGarment(FSeed+FIndex));
          C.Scene.Collides:=False;C.Scene.Pickable:=False;
          C.Scene.ProcessEvents:=True;C.Scene.CastGlobalLights:=True;
          C.SetSkinnedAnimationShaders(True);

        end;
        2:begin
          C:=Character(FIndex);
          ApplyAmbientPortrait(C,FProfiles[FIndex]);
          C.HairStyle:=FProfiles[FIndex].Hair;
          C.SetHeadAppearance(FProfiles[FIndex].Headwear,FProfiles[FIndex].Beard,rmNone);
          C.SetHeadwearColor(FProfiles[FIndex].Colors[csJersey]);
          Driver:=nil;
          try
            if FActors[FIndex]=nil then begin
              Driver:=TGpuRiderSkin.Create(C,True);
              if not Driver.Build(nil) then
                raise EInvalidOperation.Create('Unable to prepare pedestrian pose driver');
              Driver.SetNativePose(True);
            end;
            FDetail[FIndex]:=True;AnimateCharacter(FIndex,0,0,0);
            C:=Character(FIndex);
          except Driver.Free;raise end;
          try
            C.Scene.RenderOptions.CachedAnimationRevision:=1;
            FShadows[FIndex]:=TBotShadow.Create(FOwner);FRoots[FIndex].Add(FShadows[FIndex]);
            FShadows[FIndex].UpdateCharacter(C);
            if Assigned(FOnReady)then FOnReady(C,A);
          except Driver.Free;raise end;
          { Definition takes both evaluator and driver, including on failure. }
          if FActors[FIndex]=nil then begin
            FCharacters[FIndex]:=nil;
            FDefinitions[FIndex]:=TCharacterDefinition.Create(C,Driver);
            FCharacters[FIndex]:=C;
            PreparedCharacterDefinitions.Publish(FResourceKeys[FIndex],FDefinitions[FIndex]);
            FActors[FIndex]:=FModels.NewActor(FOwner,FDefinitions[FIndex],FProfiles[FIndex]);
          end;
          FActors[FIndex].CommitIfEvaluating;
          if FAnimation[FIndex]=nil then FAnimation[FIndex]:=TPedestrianAnimator.Create(FActors[FIndex],C,FModels,FProfiles[FIndex]);
          FRoots[FIndex].Add(FActors[FIndex]);
        end;
        3:begin
          Advance:=FWarmup.PrepareCompute(C);
          if Advance then FViewport.PrepareResources(FRoots[FIndex],[]);
        end;
        4:Advance:=FWarmup.Step(FViewport,A.Actor.Transform,FRoots[FIndex],C.Scene,FActors[FIndex]);
      end;
      if Advance then Inc(FStage);
    except on E:Exception do begin
      FError:=E.ClassName+': '+E.Message;Logger.Warning('[AmbientPeople] '+FError);
      FreeAndNil(FWorker);FWarmup.Finish;FreeAndNil(FShadows[FIndex]);
      FreeAndNil(FAnimation[FIndex]);FreeAndNil(FActors[FIndex]);
      if FDefinitions[FIndex]=nil then FreeAndNil(FCharacters[FIndex])else FCharacters[FIndex]:=nil;
      FDefinitions[FIndex]:=nil;FreeAndNil(FRoots[FIndex]);FStage:=5;
    end end;
    if FStage>=5 then begin
      Inc(FIndex);FStage:=0;
      if FReady then begin FWarmIndex:=AmbientModelCount;FWarmup.Finish end;
    end;
  finally FMaxPrepareMs:=Max(FMaxPrepareMs,GetTickCount64-Tick);FPreparing:=False end;
end;
procedure TAmbientPeople.ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
begin
  Hide;FModels.ResetOrigin;FLanes:=Lanes;FAvatar:=Avatar;FPasserDebt:=0;FPassers:=nil;
  if Avatar<>nil then FModels.StartAt(Avatar.State.WorldPosition);FClock:=0;FRetryAt:=0;FStarted:=False;FSerial:=0;
  FNextAt:=3+(FSeed mod 4);FSpectators.Reset(Avatar);
end;
procedure TAmbientPeople.Hide(Index:Integer);
var A:TLocalBotAgent;H,I:Integer;
begin
  for I:=0 to AmbientModelCount-1 do begin
    if(Index>=0)and(I<>Index)then Continue;
    A:=FAgents[I];if (A=nil) or not A.Spawned then Continue;
    if FAnimation[I]<>nil then FAnimation[I].Reset;
    FFarBody[I]:=False;
    FPlacement.Remove(A.Actor.Transform);A.Visible:=False;A.Spawned:=False;
    A.PowerControl.SetEnabled(False);A.State.CurrentSpeed:=0;
    if FLanes<>nil then begin H:=FLanes.FindRider(A);if H>=0 then FLanes.UnregisterRider(H)end;
    ClearTrafficConstraints(A);Inc(FRemoved);FYields[I]:=Default(TAmbientYield);
  end;
  FActive:=-1;for I:=0 to AmbientModelCount-1 do if (FAgents[I]<>nil) and FAgents[I].Spawned then begin FActive:=I;Break end;
end;
procedure TAmbientPeople.CameraRelation(const P:TVector3;out Distance:Single;out InCamera:Boolean);
var C,D,U,V:TVector3;
begin
  FViewport.Camera.GetWorldView(C,D,U);V:=P+Vector3(0,1,0)-C;Distance:=V.Length;
  InCamera:=(Distance<1)or(TVector3.DotProduct(V,D)>Distance*0.40);
end;
function TAmbientPeople.BuildRoute(RunningBack:Boolean;Ahead:Single;out Route:TAmbientRoute):Boolean;
var P:TPathPosition;I:Integer;Dir,Width:Single;Roads:TTravelRoads;
begin
  Route:=Default(TAmbientRoute);Result:=False;
  if FAvatar=nil then Exit;
  if FAvatar.State.FreeTravel and Assigned(FRoadQuery)then begin
    Roads:=FRoadQuery(FAvatar.State.WorldPosition,180);
    Exit(BuildAmbientRoadRoute(Roads,FAvatar.State.WorldPosition,RunningBack,Route));
  end;
  if FAvatar.Path.PointCount<3 then Exit;
  Dir:=1;if RunningBack then Dir:=-1;
  P:=FAvatar.Path.Position;FAvatar.Path.AdvanceFollow(P,Ahead-Dir*25);
  for I:=0 to AmbientRoutePoints-1 do begin
    Width:=FAvatar.Path.RoadWidthAt(P);
    if(Width<1.8)or(Width>10)then Break;
    Route.Points[I]:=FAvatar.Path.RoadCenterAt(P);Route.Widths[I]:=Width;
    if I>0 then Route.Length:=Route.Length+(Route.Points[I]-Route.Points[I-1]).Length;
    Inc(Route.Count);FAvatar.Path.AdvanceFollow(P,Dir*5);
  end;
  Result:=(Route.Count>2)and(Route.Length>35);
end;
procedure TAmbientPeople.Attach(Index:Integer);
var A:TLocalBotAgent;
begin
  FActive:=Index;A:=FAgents[Index];A.Spawned:=True;A.Visible:=True;
  A.StartGroundPending:=True;A.StepDebt:=0;A.AnimationDebt:=0;
  A.State.GroundQuery:=FAvatar.State.GroundQuery;A.State.SlopeQuery:=FAvatar.State.GroundQuery;
  A.State.PositionConstraint:=FAvatar.State.PositionConstraint;
  A.State.TravelTargetSpeed:=FProfiles[Index].Speed;A.State.AppliedPowerWatts:=0;
  A.PowerControl.SetDesiredPower(0);A.PowerControl.SetEnabled(True);A.SetPhysicsLOD(plReduced);
  FRoots[Index].Exists:=FRenderEnabled;FRoots[Index].Visible:=True;FDetail[Index]:=True;
  PlaceTrafficAgent(FLanes,A);AnimateCharacter(Index,0,0,0);
  FPlacement.Add(A.Actor.Transform);

end;
function TAmbientPeople.TrySpawn(Index:Integer;Ahead:Single;CheckVisibility:Boolean):Boolean;
var R,Walk:TAmbientRoute;A:TLocalBotAgent;P:TVector3;Ground,CameraDist,Dist,StartAt,WalkAt,WalkGround:Single;InCamera,Reverse:Boolean;Pos:TPathPosition;
  procedure FollowRoute;
  begin
    A.Path.LoadFromMemory(Slice(R.Points,R.Count),Slice(R.Widths,R.Count));A.Path.BakeWorldPoints;
    A.Path.UsePreparedCornerHints(False);
    Pos.Segment:=0;Pos.T:=0;A.Path.AdvanceFollow(Pos,StartAt);
  end;
begin
  Result:=False;if not FReady or FAgents[Index].Spawned or(FCharacters[Index]=nil)or(FAvatar=nil)then Exit;
  Reverse:=((FSeed+Cardinal(FSerial))mod 3)<>0;
  if not BuildRoute(Reverse,Ahead,R)then Exit;
  { Keep the cyclic follower's artificial closing corner behind the actor. }
  A:=FAgents[Index];A.Path.SetLevelScene(nil);
  StartAt:=Min(25,R.Length*0.25);
  FollowRoute;
  P:=A.Path.RoadCenterAt(Pos);P.Y:=FAvatar.State.WorldPosition.Y;
  if not Assigned(FAvatar.State.GroundQuery)or not FAvatar.State.GroundQuery(P.X,P.Z,P.Y,Ground)then Exit;
  P.Y:=Ground;
  if Assigned(FFootwaySurface) and Assigned(FRoadQuery) and
     BuildAmbientFootway(FRoadQuery(P,94),P,A.Path.FollowDirectionXZ(Pos),FFootwaySurface,Walk,WalkAt) then begin
    R:=Walk;StartAt:=WalkAt;
    FollowRoute;P:=A.Path.RoadCenterAt(Pos);
    if not FFootwaySurface(P.X,P.Z,Ground,WalkGround) then Exit;
    Ground:=WalkGround;
    P.Y:=Ground;
  end;
  Dist:=(P-FAvatar.State.WorldPosition).Length;
  CameraRelation(P,CameraDist,InCamera);
  if CheckVisibility and not AmbientCanAppear(Dist,CameraDist,InCamera)then Exit;

  FRoutes[Index]:=R;A.Path.CarrotWobbleEnabled:=False;A.TeleportToPath(Pos);
  A.State.WorldPosition.Y:=Ground;A.State.LastGroundY:=Ground;A.State.CurrentSpeed:=0;
  A.State.CumulativeDistance:=StartAt;A.Physics.ResetTrackingAfterTeleport;
  Inc(FSerial);FSerials[Index]:=FSerial;
  FBehavior[Index]:=Default(TSpectatorState);FBehavior[Index].Action:=saWalk;
  FBehavior[Index].Clock:=FSerial*0.71;FBehavior[Index].Gesture:=WaitingGesture(FSeed+Cardinal(FSerial),FBehavior[Index].Clock);
  FWatchYaw[Index]:=0;Attach(Index);Inc(FSpawned);Result:=True;
end;
procedure TAmbientPeople.SetRenderEnabled(Enabled:Boolean);
var I:Integer;
begin
  FRenderEnabled:=Enabled;
  FModels.Crowd.Exists:=Enabled;
  { A rendering toggle must not discard route/pose/streaming state. In
    particular a paused scene cannot respawn a discarded population. }
  for I:=0 to AmbientModelCount-1 do
    if FRoots[I]<>nil then FRoots[I].Exists:=Enabled;
  FSpectators.SetRenderEnabled(Enabled);
end;
procedure TAmbientPeople.SamplePassers;
var I,N:Integer;Peer:TPhysicalAgent;
  procedure Store(Index:Integer;A:TPhysicalAgent;Id:QWord);
  begin
    FPassers[Index].Id:=Id;FPassers[Index].Position:=A.State.WorldPosition;
    FPassers[Index].Forward:=A.State.ForwardDir;FPassers[Index].Speed:=Abs(A.State.CurrentSpeed);
  end;
begin
  N:=0;if FLanes<>nil then N:=FLanes.RiderCount;
  SetLength(FPassers,N+1);FPassers[0].Id:=0;
  if (FAvatar<>nil) and not FAvatar.State.Walking then Store(0,FAvatar,1);
  for I:=0 to N-1 do begin
    FPassers[I+1].Id:=0;
    Peer:=TPhysicalAgent(FLanes.RiderTag(I));
    if (Peer=nil) or (Peer=FAvatar) or (FLanes.ParticipantKind(I)<>tpkRider) or Peer.State.Walking then Continue;
    if Peer.NetworkId<>0 then Store(I+1,Peer,QWord(Peer.NetworkId) or (QWord(1) shl 63))
    else Store(I+1,Peer,QWord(I)+2);
  end;
end;
procedure TAmbientPeople.BeforePhysics(Dt:Single;Enabled:Boolean);
var A:TLocalBotAgent;Dist,CameraDist:Single;InCamera:Boolean;I,Index:Integer;
begin
  { Scene quality controls visibility, not the population's simulation clock.
    Continue traffic and reactions while their render roots are hidden. }
  FPasserDebt:=FPasserDebt-Dt;
  if Enabled and (FPasserDebt<=0) then begin SamplePassers;FPasserDebt:=0.08 end;
  FSpectators.Update(Dt,Enabled and((FCompany=nil)or(FCompany.RenderLimit<>0)),FPassers);
  if not Enabled or((FCompany<>nil)and(FCompany.RenderLimit=0))then begin Hide;Exit end;
  if not FReady or(FAvatar=nil)or(Dt<=0)then Exit;
  if Abs(FAvatar.State.CurrentSpeed)>0.2 then FStarted:=True;
  if not FStarted then Exit;
  FClock:=FClock+Dt;
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then begin
    A:=FAgents[I];Dist:=(A.State.WorldPosition-FAvatar.State.WorldPosition).Length;
    CameraRelation(A.State.WorldPosition,CameraDist,InCamera);
    if(Dist>320)or((Dist>180)and(CameraDist>100)and not InCamera)or
      ((A.State.CumulativeDistance>FRoutes[I].Length-9)and not InCamera and(CameraDist>50))then Hide(I)
    else PlanTraffic(I,Dt);
  end;
  if(FClock<FNextAt)or(FClock<FRetryAt)then Exit;
  Index:=-1;
  for I:=0 to AmbientModelCount-1 do if not FAgents[I].Spawned and(FCharacters[I]<>nil)then begin Index:=I;Break end;
  if Index<0 then Exit;
  FRetryAt:=FClock+2;
  { Ahead of a chase camera, less than 100 m is deliberately rejected by
    AmbientCanAppear. Do not retry that same forbidden station forever. }
  if TrySpawn(Index,115+(FSerial mod 3)*16,True)then FNextAt:=FClock+AmbientNextDelay(FSeed,FSerial);
end;
procedure TAmbientPeople.PlanTraffic(Index:Integer;Dt:Single);
var A,Peer:TPhysicalAgent;I,H:Integer;Center,Dir,Right,Edge:TVector3;
    Width,Offset,Distance,DesiredYaw,WatchSpeed,Forecast:Single;Risk,ProbeReady,Safe,Watching,OnShoulder:Boolean;
    Seed:Cardinal;ToRider:TVector3;
  procedure CheckPeer(Peer:TPhysicalAgent);
  begin
    if(Peer=nil)or(Peer=A)or Peer.State.Walking then Exit;
    if PedestrianConflict(Edge,Dir,A.State.CurrentSpeed,Peer.State.WorldPosition,
      Peer.State.ForwardDir,Peer.State.CurrentSpeed)then Risk:=True;
  end;
begin
  A:=FAgents[Index];Dir:=A.Path.FollowDirectionXZ(A.Path.Position);
  Right:=Vector3(-Dir.Z,0,Dir.X);Width:=A.Path.RoadWidthAt(A.Path.Position);
  Center:=A.Path.RoadCenterAt(A.Path.Position);Center.Y:=A.State.LastGroundY;
  Offset:=PedestrianEdge(Width);Edge:=Center+Right*Offset;Risk:=False;
  CheckPeer(FAvatar);
  if FLanes<>nil then for I:=0 to FLanes.RiderCount-1 do begin
    Peer:=TPhysicalAgent(FLanes.RiderTag(I));if Peer=FAvatar then Continue;
    CheckPeer(Peer);
  end;
  Seed:=FSeed+Cardinal(FSerials[Index]);
  H:=SelectPassingRider(FPassers,A.State.WorldPosition,Seed,FBehavior[Index].WatchId);
  if H>=0 then begin
    FBehavior[Index].WatchId:=FPassers[H].Id;ToRider:=FPassers[H].Position-A.State.WorldPosition;WatchSpeed:=FPassers[H].Speed;
  end else begin
    FBehavior[Index].WatchId:=0;ToRider:=FAvatar.State.WorldPosition-A.State.WorldPosition;WatchSpeed:=0;
  end;
  Distance:=ToRider.Length;
  Watching:=not PersonIsWalking(FBehavior[Index].Action);
  FYields[Index].Hold:=Max(0,FYields[Index].Hold-Dt);
  if Risk or Watching or WantsRoadsideStop(FBehavior[Index],Seed,Distance,WatchSpeed) then
    FYields[Index].Hold:=1.8;
  FYields[Index].ProbeDelay:=Max(0,FYields[Index].ProbeDelay-Dt);
  if FYields[Index].Safe and(((Center-FYields[Index].SafeCenter).LengthSqr>9)or
    (TVector3.DotProduct(Dir,FYields[Index].SafeForward)<0.94))then FYields[Index].Safe:=False;
  if FRoutes[Index].Footway then begin
    { Stay on the sidewalk. Stepping another metre off the outside edge
      could put the walker in the road or against a building. }
    Offset:=Min(0.25,Max(0,0.5*Width-0.44));
    FYields[Index].Pending:=False;FYields[Index].Safe:=True;
  end else if FYields[Index].Hold>0 then begin
    if not FYields[Index].Pending and(FYields[Index].ProbeDelay<=0)then begin
      { Fixed positions throughout an asynchronous terrain probe. Changing
        GPU-query coordinates every frame would keep them pending forever. }
      FYields[Index].ProbeCenter:=Center;FYields[Index].ProbeForward:=Dir;FYields[Index].ProbeWidth:=Width;
      FYields[Index].Pending:=True;FYields[Index].ProbeAge:=0;
    end;
    if FYields[Index].Pending then begin
      FYields[Index].ProbeAge:=FYields[Index].ProbeAge+Dt;
      Safe:=ProbePedestrianShoulder(A.State,FYields[Index].ProbeCenter,FYields[Index].ProbeForward,
        FYields[Index].ProbeWidth,ProbeReady);
      if not Safe or ProbeReady or(FYields[Index].ProbeAge>1)then begin
        FYields[Index].Pending:=False;FYields[Index].ProbeDelay:=0.35;
        if ProbeReady or not Safe then begin
          FYields[Index].Safe:=Safe and ProbeReady and((Center-FYields[Index].ProbeCenter).LengthSqr<=9)and
            (TVector3.DotProduct(Dir,FYields[Index].ProbeForward)>=0.94);
          FYields[Index].SafeCenter:=FYields[Index].ProbeCenter;
          FYields[Index].SafeForward:=FYields[Index].ProbeForward;
        end;
      end;
    end;
    if FYields[Index].Safe then Offset:=Offset+PedestrianShoulderExtra;
  end else begin FYields[Index].Pending:=False;FYields[Index].Safe:=False end;
  OnShoulder:=FRoutes[Index].Footway or (FYields[Index].Safe and
    (TVector3.DotProduct(A.State.WorldPosition-Center,Right)>=Width*0.5+0.06));
  StepPassingPerson(FBehavior[Index],Seed,Dt,Distance,WatchSpeed,
    Abs(A.State.CurrentSpeed),OnShoulder);
  DesiredYaw:=0;
  if not PersonIsWalking(FBehavior[Index].Action) and (Abs(A.State.CurrentSpeed)<0.35) then
    DesiredYaw:=ArcTan2(ToRider.X*Dir.Z-ToRider.Z*Dir.X,ToRider.X*Dir.X+ToRider.Z*Dir.Z);
  Forecast:=0;
  if (H>=0) and (DesiredYaw<>0) then Forecast:=PassingYawChange(FPassers[H],A.State.WorldPosition);
  FacePasser(FBehavior[Index],Seed,Dt,DesiredYaw,0,
    PersonIsWalking(FBehavior[Index].Action) or (Abs(A.State.CurrentSpeed)>=0.35),FWatchYaw[Index],Forecast);
  if FLanes<>nil then begin
    H:=FLanes.FindRider(A);FLanes.SetPedestrianLine(H,Offset);
  end else begin
    A.State.LaneOffsetExternal:=True;
    A.State.LaneOffset:=A.State.LaneOffset+
      EnsureRange((Offset-A.State.LaneOffset)*(1-Exp(-3*Dt)),-0.65*Dt,0.85*Dt);
    A.State.TrafficLookAhead:=Max(0.8,A.State.CurrentSpeed*0.45);
  end;
end;
procedure TAmbientPeople.UpdatePhysics(Dt:Single);
var A:TLocalBotAgent;Target:Single;I:Integer;
begin
  if Dt<=0 then Exit;
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then begin
    A:=FAgents[I];Target:=FProfiles[I].Speed*(1+0.035*Sin(FClock*0.15+I*2));
    if A.State.CumulativeDistance>FRoutes[I].Length-8 then Target:=0;
    if FAvatar.State.FreeTravel and((FAvatar.State.WorldPosition-A.State.WorldPosition).Length<2)then Target:=0;
    if not PersonIsWalking(FBehavior[I].Action) then Target:=0;
    A.State.TravelTargetSpeed:=Target;
    A.UpdateOffline(Dt,1/60,Max(4,Min(64,Ceil(Dt*60)+2)));
  end;
end;
procedure TAmbientPeople.OfferLocalShadows(Shadows:TLocalLightShadows);
var I:Integer;
begin
  if not FReady or not FRenderEnabled then Exit;
  FSpectators.OfferLocalShadows(Shadows);
  for I:=0 to High(FAnimation) do
    if FDetail[I] and (FAnimation[I]<>nil) and (FAgents[I]<>nil) and FAgents[I].Spawned and
       FRoots[I].Exists and FRoots[I].Visible then FAnimation[I].OfferLocalShadow(Shadows);
end;

procedure TAmbientPeople.SetSun(const Direction:TVector3);
var I:Integer;
begin
  FSun:=Direction;FHasSun:=True;FSpectators.SetSun(Direction);
  for I:=0 to AmbientModelCount-1 do
    if FCharacters[I]<>nil then begin
      if FActors[I]<>nil then FActors[I].SetWorldSunDirection(FSun)
      else FCharacters[I].SetWorldSunDirection(FSun);
    end;
end;

procedure TAmbientPeople.PrepareMotion(Index:Integer;Dt,Speed,Slope,Phase:Single;Still:Boolean);
var Distance:Single;
begin
  with FBehavior[Index].Turn do
    FAnimation[Index].Place(FActors[Index],FAgents[Index].Actor.Scene,
      Vector3(Center.X*Cos(FWatchYaw[Index])-Center.Y*Sin(FWatchYaw[Index]),
        FBehavior[Index].JumpHeight,Center.X*Sin(FWatchYaw[Index])+Center.Y*Cos(FWatchYaw[Index]))*
        Max(0.6,FAnimation[Index].GaitScale),ModelBaseYRotation+FWatchYaw[Index],
      FDetail[Index] and Initialized and (Abs(Speed)<0.12));
  if FHasSun then FActors[Index].SetWorldSunDirection(FSun);
  FActors[Index].BreathPhase:=FBreathPhase[Index];FActors[Index].BreathLoad:=FBreathLoad[Index];
  Distance:=(FAgents[Index].State.WorldPosition-FViewport.Camera.Translation).Length;
  if HandItemFor(FBehavior[Index].Gesture.WaitingPose)=hiFlag then
    FAnimation[Index].LocateFlag(FSeed+Cardinal(FSerials[Index]),FAgents[Index].State.WorldPosition);
  FAnimation[Index].Prepare(FBehavior[Index].Gesture,Dt,Speed,Pi/2,Slope,Phase,Distance,FDetail[Index],-1,Still);
end;

procedure TAmbientPeople.AnimateCharacter(Index:Integer;Dt,Speed,Slope:Single;Phase:Single);
var C:TCharacterInstance;
begin
  C:=FCharacters[Index];if C=nil then Exit;
  if FActors[Index]<>nil then begin
    if FAnimation[Index]=nil then begin
      C:=FActors[Index].AcquireEvaluation;
      try FAnimation[Index]:=TPedestrianAnimator.Create(FActors[Index],C,FModels,FProfiles[Index])
      finally FActors[Index].CommitIfEvaluating end;
    end;
    PrepareMotion(Index,Dt,Speed,Slope,Phase);FAnimation[Index].Apply;
    FBreathPhase[Index]:=FActors[Index].BreathPhase;FBreathLoad[Index]:=FActors[Index].BreathLoad;
    Exit;
  end;
  { Build the first definition from its source once. Every live person is
    instantiated from that definition and goes through TPedestrianAnimator. }
  try
    if(FDefinitions[Index]<>nil)and(FDefinitions[Index].Definition.Extension<>nil)then
      FDefinitions[Index].Definition.Extension.SetNativePose(True);
    C.AnimateLocomotion(Dt,Speed,Pi/2,Slope,Phase,FDetail[Index],FBreathPhase[Index],FBreathLoad[Index]);
    if FDetail[Index]then begin
      if FHasSun then C.SetWorldSunDirection(FSun);
      if C.Scene.RenderOptions.CachedAnimationRevision<>0 then
        Inc(C.Scene.RenderOptions.CachedAnimationRevision);
    end;
    if FActors[Index]<>nil then FActors[Index].EndEvaluation;
  finally if FActors[Index]<>nil then FActors[Index].CancelEvaluation end;
end;

procedure TAmbientPeople.BeginAnimation(Dt:Single;Enabled:Boolean);
var I:Integer;A:TLocalBotAgent;
begin
  FSpectators.BeginAnimation(Dt,Enabled);
  if not Enabled then Exit;
  for I:=0 to High(FAgents) do if FAgents[I].Spawned then begin
    A:=FAgents[I];
    if FDetail[I] and FAnimation[I].Poll then begin
      FBreathPhase[I]:=FActors[I].BreathPhase;FBreathLoad[I]:=FActors[I].BreathLoad;
    end;
    if Dt<=0 then begin
      if not FDetail[I] or not FAnimation[I].NeedsStill(FBehavior[I].Gesture,
        (A.State.WorldPosition-FViewport.Camera.Translation).Length) then Continue;
    end;
    PrepareMotion(I,Dt,A.State.CurrentSpeed,Tan(DegToRad(EnsureRange(A.State.CurrentGroundPitch,-40,40))),-1,Dt<=0);
    if Dt<=0 then FAnimation[I].Apply;
  end;
end;
procedure TAmbientPeople.Animate(Dt:Single;Enabled:Boolean);
var I:Integer;
begin
  FSpectators.Animate(Dt,Enabled);
  if (Dt<=0) or not Enabled then Exit;
  for I:=0 to High(FAgents) do if FAgents[I].Spawned then begin
    FAnimation[I].Apply;
    FBreathPhase[I]:=FActors[I].BreathPhase;FBreathLoad[I]:=FActors[I].BreathLoad;
  end;
end;
procedure TAmbientPeople.RefreshPose(Character:TCharacterInstance);
var A:TLocalBotAgent;I:Integer;
begin
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned and(Character=FCharacters[I])then begin
    A:=FAgents[I];
    AnimateCharacter(I,0,A.State.CurrentSpeed,Tan(DegToRad(EnsureRange(A.State.CurrentGroundPitch,-40,40))));
  end;
end;

procedure TAmbientPeople.OfferCameraPeople(var Lens:TPeopleLensPath);
var I:Integer;
begin
  if (FCompany<>nil)and(FCompany.RenderLimit=0) then Exit;
  FSpectators.OfferCameraPeople(Lens);
  for I:=0 to AmbientModelCount-1 do
    if (FRoots[I]<>nil)and(FRoots[I].ExistsInRoot)and(FAgents[I]<>nil)and FAgents[I].Spawned then
      Lens.Offer(FRoots[I].Translation,FAgents[I].State.ForwardDir,FAgents[I].State.CurrentSpeed,
        FProfiles[I].Body.HeightCm*0.01,True);
end;

procedure TAmbientPeople.BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
begin
  FSpectators.BeginVisibility(Context,Enabled);
end;

procedure TAmbientPeople.UpdateVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean;PhysicsDt:Single);
var I:Integer;Needed,WasNeeded,RenderVisible:Boolean;P,D:TVector3;Phase:Single;
begin
  FModels.Crowd.BeginView(FViewport);
  FSpectators.ApplyVisibility;
  for I:=0 to AmbientModelCount-1 do if(FCharacters[I]<>nil)and(FRoots[I]<>nil)then begin
    Needed:=Enabled and(FRoots[I].World<>nil)and FRoots[I].ExistsInRoot and
      (not RiderVisibilityEnabled or Context.Visible(FRoots[I].WorldTranslation,
        FProfiles[I].Body.HeightCm*0.01));
    WasNeeded:=FDetail[I];
    RenderVisible:=Needed;
    if Needed and(FLanes<>nil)and(FAgents[I]<>nil)then
      RenderVisible:=FLanes.RecoveryModelVisible(FLanes.FindRider(FAgents[I]));
    FFarBody[I]:=RenderVisible and (FActors[I]<>nil) and
      FModels.Crowd.SelectFar(FRoots[I].WorldTranslation,FProfiles[I].Body.HeightCm*0.01,FFarBody[I]);
    if FFarBody[I] then begin
      P:=FAgents[I].State.WorldPosition;
      P.Y:=P.Y+FBehavior[I].JumpHeight;
      D:=FRoots[I].WorldTransform.MultDirection(Vector3(0,0,1));
      Phase:=FActors[I].Simulation.GaitPhase;
      FModels.Crowd.AddBody(P,ArcTan2(D.X,D.Z),Phase,FAgents[I].State.CurrentSpeed,
        FBehavior[I].Gesture,FProfiles[I]);
    end;
    FDetail[I]:=RenderVisible and not FFarBody[I];
    FRoots[I].Visible:=FDetail[I];
    if WasNeeded and not FDetail[I] and (FAnimation[I]<>nil) then FAnimation[I].Invalidate;
  end;
  FModels.Crowd.Publish;
end;

procedure TAmbientPeople.AppendShadowCasters(List:TCastleTransformList;UseRtx:Boolean);
var Distance:Single;InCamera:Boolean;I:Integer;
begin
  FSpectators.AppendShadowCasters(List);
  if FModels.Crowd.Visible and FModels.Crowd.Exists then List.Add(FModels.Crowd);
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then begin
    if not FRoots[I].Visible or not FRoots[I].Exists then Continue;
    CameraRelation(FAgents[I].State.WorldPosition,Distance,InCamera);
    FShadows[I].Active:=not UseRtx and(Distance>24);
    if(FActors[I]<>nil)and(FActors[I].CurrentFrame.GpuProducer<>nil)then FShadows[I].Active:=False;
    FShadows[I].CastShadows:=not UseRtx;
    if FShadows[I].Active then begin FShadows[I].UpdateCharacter(ReadCharacter(I));List.Add(FShadows[I])end
    else List.Add(FRoots[I]);
  end;
end;
function TAmbientPeople.CaptureReplay:TAmbientReplay;
var I:Integer;
begin
  Result:=Default(TAmbientReplay);Result.Clock:=FClock;Result.NextAt:=FNextAt;
  Result.Started:=FStarted;Result.Serial:=FSerial;Result.Spectators:=FSpectators.CaptureReplay;
  for I:=0 to AmbientModelCount-1 do begin
    Result.Slots[I].Active:=FAgents[I].Spawned;Result.Slots[I].Serial:=FSerials[I];
    if not FAgents[I].Spawned then Continue;
    Result.Slots[I].Behavior:=FBehavior[I];Result.Slots[I].WatchYaw:=FWatchYaw[I];
    Result.Slots[I].Route:=FRoutes[I];Result.Slots[I].Yield:=FYields[I];
    Result.Slots[I].State:=FAgents[I].CaptureReplay;
    if FActors[I]<>nil then Result.Slots[I].Phase:=FActors[I].Simulation.GaitPhase
    else Result.Slots[I].Phase:=ReadCharacter(I).GaitPhase;
    Result.Slots[I].AnimationDebt:=FAgents[I].AnimationDebt;
  end;
end;
procedure TAmbientPeople.RestoreReplay(const State:TAmbientReplay);
var A:TLocalBotAgent;I:Integer;
begin
  Hide;FClock:=State.Clock;FNextAt:=State.NextAt;FRetryAt:=0;FStarted:=State.Started;FSerial:=State.Serial;
  { The last passer sample belongs to the old timeline. One stale
    update can start a greeting or an irreversible rise from the ground.
    Refresh on the next BeforePhysics, after the lanes are restored. }
  FPassers:=nil;FPasserDebt:=0;
  FSpectators.RestoreReplay(State.Spectators);
  for I:=0 to AmbientModelCount-1 do begin
    FSerials[I]:=State.Slots[I].Serial;
    if not State.Slots[I].Active or(FCharacters[I]=nil)then Continue;
    FRoutes[I]:=State.Slots[I].Route;A:=FAgents[I];A.Path.SetLevelScene(nil);
    A.Path.LoadFromMemory(Slice(FRoutes[I].Points,FRoutes[I].Count),Slice(FRoutes[I].Widths,FRoutes[I].Count));A.Path.BakeWorldPoints;
    A.Path.UsePreparedCornerHints(False);A.Path.CarrotWobbleEnabled:=False;
    FBehavior[I]:=State.Slots[I].Behavior;FWatchYaw[I]:=State.Slots[I].WatchYaw;
    Attach(I);A.RestoreReplay(State.Slots[I].State);A.AnimationDebt:=State.Slots[I].AnimationDebt;
    FYields[I]:=State.Slots[I].Yield;
    AnimateCharacter(I,0,A.State.CurrentSpeed,0,State.Slots[I].Phase);
  end;
end;
function TAmbientPeople.ProbeSpawn(Kind:TAmbientKind;Ahead:Single):Boolean;
begin
  if(GetEnvironmentVariable('REZVIVO_TEST_NO_HARDWARE')<>'1')or
    (GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')='')then raise Exception.Create('Isolated test profile required');
  Hide;FStarted:=True;Result:=TrySpawn(Ord(Kind),EnsureRange(Ahead,8,150),False);
end;
function TAmbientPeople.Diagnostics:TJSONObject;
var Rows:TJSONArray;O:TJSONObject;I:Integer;P:TVector3;
begin
  Result:=TJSONObject.Create(['ready',FReady,'prepared',FIndex,'active',FActive,'catalog_count',AmbientCatalogCount,
    'elapsed',FClock,'next_at',FNextAt,'serial',FSerial,'created',FSpawned,'removed',FRemoved,'error',FError,'max_prepare_ms',Int64(FMaxPrepareMs)]);
  Rows:=TJSONArray.Create;Result.Add('people',Rows);
  { Read-only process totals; inspecting an actor must not acquire a CPU pose. }
  Result.Add('character_gpu_evaluations',Int64(CharacterGpuEvaluations));
  Result.Add('character_cpu_evaluations',Int64(CharacterCpuEvaluations));
  Result.Add('warmup',FWarmup.Diagnostics);
  Result.Add('spectators',FSpectators.Diagnostics);
  Result.Add('roaming_capacity',AmbientModelCount);
  Result.Add('distant_count',FModels.Crowd.CountVisible);
  for I:=0 to AmbientModelCount-1 do begin
    P:=FAgents[I].State.WorldPosition;
    O:=TJSONObject.Create(['name',FProfiles[I].Name,'catalog_index',FProfiles[I].CatalogIndex,
      'kind',Ord(FProfiles[I].Kind),'sex',FProfiles[I].Body.Sex,'speed',FAgents[I].State.CurrentSpeed,
      'distance',FAgents[I].State.CumulativeDistance,'x',P.X,'y',P.Y,'z',P.Z,
      'loaded',FCharacters[I]<>nil,'visible',FAgents[I].Spawned,'top',FProfiles[I].Outfit[0],
      'bottom',FProfiles[I].Outfit[1],'outer',FProfiles[I].Outfit[2],'feet',FProfiles[I].Outfit[3]]);
    O.Add('role',PersonRoleName(FBehavior[I].Action));O.Add('action',SpectatorActionName(FBehavior[I].Action));
    O.Add('waiting_pose',WaitingPoseName(FBehavior[I].Gesture.WaitingPose));
    if (FAnimation[I]<>nil) and FDetail[I] and FAgents[I].Spawned then FAnimation[I].DescribeFace(O);
    O.Add('item_visible',(FAnimation[I]<>nil) and FDetail[I] and FAgents[I].Spawned and FAnimation[I].ItemVisible);
    if (FAnimation[I]<>nil) and FAgents[I].Spawned and (FBehavior[I].Gesture.WaitingPose=wpFlag) then FAnimation[I].DescribeFlag(O);
    O.Add('serial',FSerials[I]);O.Add('yielding',FYields[I].Hold>0);
    O.Add('shoulder_safe',FYields[I].Safe);O.Add('shoulder_pending',FYields[I].Pending);
    O.Add('using_footway',FRoutes[I].Footway);
    O.Add('lane_offset',FAgents[I].State.LaneOffset);
    O.Add('road_width',FAgents[I].Path.RoadWidthAt(FAgents[I].Path.Position));
    O.Add('distant',FFarBody[I]);O.Add('shared_render',FActors[I]<>nil);
    if FCharacters[I]<>nil then begin
      O.Add('on_foot',True);
      if FActors[I]<>nil then begin
        O.Add('phase',FActors[I].Simulation.GaitPhase);
        O.Add('gpu_pose',FActors[I].CurrentFrame.GpuProducer<>nil);
        O.Add('gpu_ready',FActors[I].GpuRenderReady);
        O.Add('camera_distance',FActors[I].LastCameraDistance);
      end else O.Add('phase',ReadCharacter(I).GaitPhase);
    end;
    Rows.Add(O);
  end;
end;
end.

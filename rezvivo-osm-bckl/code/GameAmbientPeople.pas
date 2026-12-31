unit GameAmbientPeople;
{$mode objfpc}{$H+}
interface
uses GameLocalLightShadows, GameDogs, Classes, SysUtils, CastleVectors, CastleScene, CastleTransform, CastleViewport,
  GamePedestrianAnimation, CharacterCheer, GamePhysicalAgent, GamePhysicsCommon, GamePath, GameLocalBots, GameAmbientPeopleProfile,
  RiderTripo, CharacterActors, CharacterArchetypes, GameRiderShaderWarmup, GameBotShadow, GameRiderVisibility, GameCameraRiderClearance, GameCameraDetails, Osm3dTravelRoads, Osm3dVergeObjects, GameSpectators, GameSpectatorBehavior, fpjson;
const AmbientModelCount=8; AmbientRoutePoints=64;
  AmbientPreparedCount=AmbientModelCount+SpectatorCapacity;
type
  TCharacterReady=procedure(Character:TCharacterInstance; Agent:TPhysicalAgent)of object;
  TAmbientRoadQuery=function(const Position:TVector3;Radius:Single):TTravelRoads of object;
  TAmbientRoute=record
    Count:Integer;
    Points:array[0..AmbientRoutePoints-1]of TVector3;
    Widths:array[0..AmbientRoutePoints-1]of Single;
    Length,WalkEnd:Single;
    Footway:Boolean;
  end;
  TAmbientYield=record
    Hold,ProbeDelay,ProbeAge,ProbeWidth:Single;
    ProbeCenter,ProbeForward,SafeCenter,SafeForward:TVector3;
    Pending,Safe:Boolean;
    Anchor:TVector3;
    AnchorDistance,AnchorStation:Single;
    Finished:Boolean;
  end;
  TAmbientSlotReplay=record
    Active:Boolean;
    Serial:Integer;
    Route:TAmbientRoute;
    State:TAgentReplayState;
    Phase,AnimationDebt,BreathLoad:Single;
    BreathPhase:Double;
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
    Dogs:TDogReplay;
  end;
  { A detached appearance has no agent, traffic state or scene membership.
    Only the active one participates in regular pose and rendering work. }
  TPedestrianOutfit=class
    Profile:TAmbientProfile;
    Model:TCharacterInstance; { borrowed if Definition is assigned }
    Definition:ICharacterDefinition;
    ResourceKey:string;
    Actor:TCharacterActor;
    Root:TCastleTransform;
    Shadow:TBotShadow;
    Animation:TPedestrianAnimator;
    destructor Destroy;override;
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
    FLooks,FOffSeason:array[0..AmbientModelCount-1]of TPedestrianOutfit;
    FWinter,FChangePending:Boolean;
    FAgents:array[0..AmbientModelCount-1]of TLocalBotAgent;
    FDetail,FFarBody:array[0..AmbientModelCount-1]of Boolean;
    FBreathPhase:array[0..AmbientModelCount-1]of Double;
    FBreathLoad:array[0..AmbientModelCount-1]of Single;
    FSun:TVector3;
    FHasSun:Boolean;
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
    FDogs:TStreetDogs;
    FDogContext:TRiderVisibilityContext;
    FDogView:Boolean;
    FBehavior:array[0..AmbientModelCount-1] of TSpectatorState;
    FWatchYaw:array[0..AmbientModelCount-1] of Single;
    FOnReady:TCharacterReady;
    FRoadQuery:TAmbientRoadQuery;
    FFootwaySurface:TGroundQueryFunc;
    function LeadPoint(Index:Integer;out P:TVector3):Boolean;
    procedure UpdateOutfits;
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
    function IsPreparedScene(const Scene:TCastleScene):Boolean;
    procedure InvalidateResources;
    procedure ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
    procedure SetRenderEnabled(Enabled:Boolean);
    procedure BeforePhysics(Dt:Single;Enabled:Boolean);
    procedure UpdatePhysics(Dt:Single);
    procedure BeginAnimation(Dt:Single;Enabled:Boolean);
    procedure Animate(Dt:Single;Enabled:Boolean);
    procedure RefreshPose(Character:TCharacterInstance);
    procedure OfferCameraPeople(var Lens:TPeopleLensPath);
    procedure OfferCameraDetails(var Search:TDetailSearch);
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
    function PreparedOutfits:Integer;
    property PreparedCount:Integer read GetPreparedCount;
    property OnReady:TCharacterReady read FOnReady write FOnReady;
    property FlagGeoQuery:TFlagGeoQuery write SetFlagGeoQuery;
    procedure SetVergeSurface(Query:TSpectatorSurfaceQuery;Obstacles:TVergeQuery=nil);
    property RoadQuery:TAmbientRoadQuery read FRoadQuery write FRoadQuery;
    property FootwaySurface:TGroundQueryFunc read FFootwaySurface write FFootwaySurface;
    property ActiveAgent:TLocalBotAgent read GetActiveAgent;
    property Serial:Integer read FSerial;
  end;
function BuildAmbientFootway(const Roads:TTravelRoads;const Origin,Forward:TVector3;
  Surface:TGroundQueryFunc;out Route:TAmbientRoute;out StartAt:Single):Boolean;
function BuildAmbientRoadRoute(const Roads:TTravelRoads;const Rider:TVector3;
  Reverse:Boolean;out Route:TAmbientRoute):Boolean;
function PedestrianRouteEnd(const Route:TAmbientRoute;StartAt:Single):Single;
implementation
uses Osm3dVehicleData, Osm3dSceneLighting, CharacterGpuProgramPreparation, CharacterResourceIdentity, BikeGpuSkin, Math, CastleTimeUtils, CastleURIUtils, jsonparser, RiderBodyParameters,
  RiderGarmentState, RiderHeadAppearance, GameAgentControllers, GameRiderTraffic,
  GameBikeAvatar, GameRiderWardrobe, GamePedestrianTraffic, AppSettings, DebugLog,
  CastleApplicationProperties;

{ The verge of the incoming road can still be in the return lane. Look
  back from the cusp for somewhere to stand, once at spawn, not per tick. }
function WalkEndBeforeTurn(const Route:TAmbientRoute;Corner:Integer;Along:Single):Single;
var S:Integer;Back,L,Edge:Single;V,Shoulder:TVector3;
  function OnReturnLane(const P:TVector3):Boolean;
  var J:Integer;D,W:TVector3;T,R:Single;
  begin
    for J:=Corner to Route.Count-2 do begin
      D:=Route.Points[J+1]-Route.Points[J];
      W:=P-Route.Points[J];
      T:=EnsureRange((W.X*D.X+W.Z*D.Z)/Max(0.0001,Sqr(D.X)+Sqr(D.Z)),0,1);
      R:=0.5*Max(Route.Widths[J],Route.Widths[J+1])+0.75;
      if (Abs(W.Y-D.Y*T)<1.8) and (Sqr(W.X-D.X*T)+Sqr(W.Z-D.Z*T)<Sqr(R)) then Exit(True);
    end;
    Result:=False;
  end;
begin
  S:=Corner;
  Back:=PedestrianStopBeforeEnd;
  while (S>0) and (Back<=Along) do begin
    V:=Route.Points[S]-Route.Points[S-1];
    L:=V.Length;
    if (L<0.01) or (Back>L) then begin
      Along:=Along-L;Back:=Back-L;Dec(S);Continue;
    end;
    Edge:=PedestrianEdge(Route.Widths[S])+PedestrianShoulderExtra;
    Shoulder:=Route.Points[S]-V*(Back/L)+Vector3(-V.Z,0,V.X)*(Edge/Max(0.01,Hypot(V.X,V.Z)));
    if not OnReturnLane(Shoulder) then Exit(Along-Back+PedestrianStopBeforeEnd);
    Back:=Back+1;
  end;
  Result:=0;
end;

function PedestrianRouteEnd(const Route:TAmbientRoute;StartAt:Single):Single;
var I:Integer;Incoming,Outgoing:TVector3;
    Along,L1,L2,Dot,Cross,Cut,LastCut,Offset:Single;
begin
  Result:=Route.Length;
  if Route.Footway then Exit; { An actual sidewalk already follows its own centreline. }
  Along:=0;LastCut:=0;
  for I:=1 to Route.Count-2 do begin
    Incoming:=Route.Points[I]-Route.Points[I-1];
    Along:=Along+Incoming.Length;
    if Along<=StartAt then Continue;
    Outgoing:=Route.Points[I+1]-Route.Points[I];
    Incoming.Y:=0;Outgoing.Y:=0;L1:=Incoming.Length;L2:=Outgoing.Length;
    if (L1<0.01) or (L2<0.01) then begin LastCut:=0;Continue end;
    Incoming:=Incoming/L1;Outgoing:=Outgoing/L2;
    Dot:=TVector3.DotProduct(Incoming,Outgoing);
    Cross:=Incoming.X*Outgoing.Z-Incoming.Z*Outgoing.X;
    { On a right turn each end of the inner parallel consumes offset*tan(angle/2)
      of a straight segment. A folded line sends the walker back to the last
      target. Use the normal walk-to-verge stop before that corner instead. }
    Offset:=PedestrianEdge(Route.Widths[I]);
    Cut:=Offset*Max(0,Cross)/Max(0.001,1+Dot);
    if (Dot< -0.97) or ((Cut>0) and
       ((Dot< -0.5) or (Cut+LastCut>=L1) or (Cut>=L2))) then
      Exit(WalkEndBeforeTurn(Route,I,Along));
    LastCut:=Cut;
  end;
end;

function BuildAmbientRoadRoute(const Roads:TTravelRoads;const Rider:TVector3;
  Reverse:Boolean;out Route:TAmbientRoute):Boolean;
var I,J,Index,Direction,Next,ND,K:Integer;P,Q,D,V:TVector3;
  Distance,Best,Score,Dot,L:Single;Used:array of Boolean;
begin
  Route:=Default(TAmbientRoute);Result:=False;Index:=-1;Best:=1e30;Direction:=1;
  for I:=0 to High(Roads)do begin
    if (Roads[I].Width<1.8) or (Roads[I].Width>10) or
      ((Roads[I].Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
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
      if Used[J] or (Roads[J].Width<1.8) or (Roads[J].Width>10) or
        ((Roads[J].Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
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


destructor TPedestrianOutfit.Destroy;
begin
  Animation.Free;Shadow.Free;Actor.Free;
  if Definition=nil then Model.Free;
  Root.Free;inherited;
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
  if FViewport<>nil then begin
    FViewport.Items.Add(FModels.Crowd);
    FViewport.Items.Add(FModels.Dogs);
    FDogs:=TStreetDogs.Create(FSeed,FModels.Dogs);
  end;
  FWinter:=WorldSnowCover>0.18;
  FSpectators:=TSpectators.Create(Owner,Viewport,Avatar,Seed,FModels);
  ApplicationProperties.OnGLContextCloseObject.Add(@WarmupContextClose);
  for I:=0 to AmbientModelCount-1 do begin
    FLooks[I]:=TPedestrianOutfit.Create;
    FLooks[I].Profile:=AmbientPoolProfile(I,Seed,not FWinter);
    T:=TCastleTransform.Create(FOwner);T.Name:='AmbientPerson'+IntToStr(I);
    S:=TCastleTransform.Create(FOwner);S.Name:='AmbientPersonScene'+IntToStr(I);T.Add(S);
    A:=TLocalBotAgent.Create(FOwner);FAgents[I]:=A;A.Name:=FLooks[I].Profile.Name;
    A.SetupActor(T,S,nil,Viewport,nil,Level);
    A.Actor.AnimationOwnsRotation:=True;
    A.PowerControl:=TPowerController.Create;A.SetController(A.PowerControl);
    A.RecreatePhysics(pmKinematicCurrent);A.State.Walking:=True;A.State.WheelContactAtOrigin:=True;
    A.State.AvatarMass:=FLooks[I].Profile.Body.WeightKg;A.Physics.SetWheelProbeHalfSpan(0.18);
    A.State.CollisionHalfWidth:=0.28;A.State.CollisionBodyHeight:=FLooks[I].Profile.Body.HeightCm*0.01;
    A.SetPhysicsLOD(plReduced);A.Initialize;
  end;
end;
destructor TAmbientPeople.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@WarmupContextClose);
  Hide;FreeAndNil(FSpectators);FreeAndNil(FWorker);FreeAndNil(FWarmup);
  for I:=0 to AmbientModelCount-1 do begin
    FOffSeason[I].Free;FLooks[I].Free;FAgents[I].Free;
  end;
  FreeAndNil(FDogs);
  if (FViewport<>nil) and (FModels<>nil) then begin
    FViewport.Items.Remove(FModels.Crowd);
    FViewport.Items.Remove(FModels.Dogs);
  end;
  FModels.Free;
  inherited;
end;
function TAmbientPeople.Character(Index:Integer):TCharacterInstance;
begin
  Result:=nil;if(Index<0)or(Index>=AmbientModelCount)then Exit;
  if FLooks[Index].Actor<>nil then Result:=FLooks[Index].Actor.AcquireEvaluation else Result:=FLooks[Index].Model;
end;
function TAmbientPeople.ReadCharacter(Index:Integer):TCharacterInstance;
begin
  Result:=nil;if(Index<0)or(Index>=AmbientModelCount)then Exit;
  if FLooks[Index].Actor<>nil then Result:=FLooks[Index].Actor.ReadEvaluation else Result:=FLooks[Index].Model;
end;
function TAmbientPeople.PreparedOutfits:Integer;
begin
  { Each walker loads two independent seasonal looks before FIndex advances. }
  Result:=2*FIndex;
  if (FIndex<AmbientModelCount) and (FOffSeason[FIndex]<>nil) then Inc(Result);
end;

function TAmbientPeople.GetPreparedCount:Integer;
begin Result:=FIndex+FSpectators.PreparedCount end;

procedure TAmbientPeople.SetVergeSurface(Query:TSpectatorSurfaceQuery;Obstacles:TVergeQuery);
begin
  FSpectators.VergeSurface:=Query;
  if FDogs<>nil then begin
    FDogs.VergeSurface:=Query;
    FDogs.ObstacleQuery:=Obstacles;
  end;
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
begin
  FWarmIndex:=0;FModels.ContextLost;FSpectators.InvalidateResources;
  if FDogs<>nil then FDogs.Invalidate;
end;

procedure TAmbientPeople.InvalidateResources;
begin
  FWarmIndex:=0;FModels.ContextLost;FWarmup.Finish;FSpectators.InvalidateResources;
  if FDogs<>nil then FDogs.Invalidate;
end;

function TAmbientPeople.IsPreparedScene(const Scene:TCastleScene):Boolean;
begin
  Result:=(FModels<>nil) and FModels.PreparedBatch(Scene);
end;

function TAmbientPeople.WarmResources:Boolean;
var Look:TPedestrianOutfit;I:Integer;WarmRoot:TCastleTransform;
begin
  Result:=False;if not FReady then Exit;
  if FWarmIndex>=2*AmbientModelCount then Exit(FModels.Warm(FViewport,FWarmup) and FSpectators.WarmResources);
  I:=FWarmIndex div 2;
  { The spare outfit has no parent. Step must attach that very subtree
    before calculating its world bounds, including after a context reset. }
  if Odd(FWarmIndex) then begin
    Look:=FOffSeason[I];WarmRoot:=Look.Root;
  end else begin
    Look:=FLooks[I];WarmRoot:=FAgents[I].Actor.Transform;
  end;
  if (Look.Model=nil) or FWarmup.Step(FViewport,WarmRoot,
    Look.Root,Look.Model.Scene,Look.Actor) then Inc(FWarmIndex);
  Result:=FWarmIndex>=2*AmbientModelCount;
  if Result then begin FWarmup.Finish;Result:=FModels.Warm(FViewport,FWarmup) and FSpectators.WarmResources end;
end;

procedure TAmbientPeople.SetFlagGeoQuery(Query:TFlagGeoQuery);
begin FModels.GeoQuery:=Query;FModels.ResetOrigin end;

procedure TAmbientPeople.PrepareNext;
var C:TCharacterInstance;A:TLocalBotAgent;
  I:Integer;Path:string;Slot:TClothSlot;Advance:Boolean;Tick:QWord;Driver:TGpuRiderSkin;
begin
  if FReady or FPreparing then Exit;
  if FIndex>=AmbientModelCount then begin
    if FAvatar<>nil then FModels.StartAt(FAvatar.State.WorldPosition);
    if not FModels.Warm(FViewport,FWarmup) then Exit;
    I:=FSpectators.PreparedCount mod AmbientModelCount;
    FSpectators.PrepareNext(FLooks[I].Definition,FOffSeason[I].Definition,
      FLooks[I].Profile,FOffSeason[I].Profile);
    FReady:=FSpectators.PreparedCount>=SpectatorCapacity;
    if FReady then begin FWarmIndex:=2*AmbientModelCount;FWarmup.Finish;FSpectators.Reset(FAvatar)end;
    Exit;
  end;
  FPreparing:=True;Tick:=GetTickCount64;
  try
    C:=FLooks[FIndex].Model;A:=FAgents[FIndex];Advance:=True;
    try
      case FStage of
        0:begin
          Path:=WardrobeRiderPathFor(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'),FLooks[FIndex].Profile.Outfit,True);
          FLooks[FIndex].ResourceKey:=CharacterTopologyKey(CharacterResourceStamp(ResolveGlbFilesystemPath(Path)));
          FLooks[FIndex].Definition:=PreparedCharacterDefinitions.Acquire(FLooks[FIndex].ResourceKey);
          if FLooks[FIndex].Definition<>nil then begin
            FLooks[FIndex].Actor:=FModels.NewActor(FOwner,FLooks[FIndex].Definition,FLooks[FIndex].Profile);
            C:=FLooks[FIndex].Actor.AcquireEvaluation;FLooks[FIndex].Model:=C;
            for Slot:=Low(Slot)to High(Slot)do C.SetClothColor(Slot,FLooks[FIndex].Profile.Colors[Slot]);
            FLooks[FIndex].Actor.CommitIfEvaluating;
          end else begin
            FWorker:=TTripoGlbWorker.Create(Path);
            C:=TCharacterInstance.Create;FLooks[FIndex].Model:=C;
            C.ClothDyeMode:=cdmShader;
            for Slot:=Low(Slot)to High(Slot)do C.StageClothColor(Slot,FLooks[FIndex].Profile.Colors[Slot]);
          end;
          FLooks[FIndex].Root:=TCastleTransform.Create(FOwner);
          A.Actor.Scene.Add(FLooks[FIndex].Root);
        end;
        1:begin
          if FWorker<>nil then begin
            if not FWorker.Finished then Exit;
            if not C.LoadPrepared(FWorker.Prepared)then
              raise Exception.Create('Pedestrian model unavailable: '+C.LastError);
            FreeAndNil(FWorker);
            C.ApplyBodyParameters(FLooks[FIndex].Profile.Body);
          end else C:=Character(FIndex);
          if C.Garment<>nil then C.Garment.ConfigureGarment(DefaultRiderGarment(FSeed+FIndex));
          C.Scene.Collides:=False;C.Scene.Pickable:=False;
          C.Scene.ProcessEvents:=True;C.Scene.CastGlobalLights:=True;
          C.SetSkinnedAnimationShaders(True);

        end;
        2:begin
          C:=Character(FIndex);
          ApplyAmbientPortrait(C,FLooks[FIndex].Profile);
          C.SetHeadwearColor(FLooks[FIndex].Profile.Colors[csJersey]);
          Driver:=nil;
          try
            if FLooks[FIndex].Actor=nil then begin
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
            FLooks[FIndex].Shadow:=TBotShadow.Create(FOwner);FLooks[FIndex].Root.Add(FLooks[FIndex].Shadow);
            FLooks[FIndex].Shadow.UpdateCharacter(C);
            if Assigned(FOnReady)then FOnReady(C,A);
          except Driver.Free;raise end;
          { Definition takes both evaluator and driver, including on failure. }
          if FLooks[FIndex].Actor=nil then begin
            FLooks[FIndex].Model:=nil;
            FLooks[FIndex].Definition:=TCharacterDefinition.Create(C,Driver);
            FLooks[FIndex].Model:=C;
            PreparedCharacterDefinitions.Publish(FLooks[FIndex].ResourceKey,FLooks[FIndex].Definition);
            FLooks[FIndex].Actor:=FModels.NewActor(FOwner,FLooks[FIndex].Definition,FLooks[FIndex].Profile);
          end;
          FLooks[FIndex].Actor.CommitIfEvaluating;
          if FLooks[FIndex].Animation=nil then FLooks[FIndex].Animation:=TPedestrianAnimator.Create(FLooks[FIndex].Actor,C,FModels,FLooks[FIndex].Profile);
          FLooks[FIndex].Root.Add(FLooks[FIndex].Actor);
        end;
        3:begin
          Advance:=FWarmup.PrepareCompute(C);
          if Advance then FViewport.PrepareResources(FLooks[FIndex].Root,[]);
        end;
        4:Advance:=FWarmup.Step(FViewport,A.Actor.Transform,FLooks[FIndex].Root,C.Scene,FLooks[FIndex].Actor);
      end;
      if Advance then Inc(FStage);
    except on E:Exception do begin
      FError:=E.ClassName+': '+E.Message;Logger.Warning('[AmbientPeople] '+FError);
      FreeAndNil(FWorker);FWarmup.Finish;FreeAndNil(FLooks[FIndex].Shadow);
      FreeAndNil(FLooks[FIndex].Animation);FreeAndNil(FLooks[FIndex].Actor);
      if FLooks[FIndex].Definition=nil then FreeAndNil(FLooks[FIndex].Model)else FLooks[FIndex].Model:=nil;
      FLooks[FIndex].Definition:=nil;FreeAndNil(FLooks[FIndex].Root);FStage:=5;
    end end;
    if FStage>=5 then begin
      FStage:=0;
      if FOffSeason[FIndex]=nil then begin
        FOffSeason[FIndex]:=FLooks[FIndex];
        if FOffSeason[FIndex].Root<>nil then A.Actor.Scene.Remove(FOffSeason[FIndex].Root);
        FLooks[FIndex]:=TPedestrianOutfit.Create;
        FLooks[FIndex].Profile:=AmbientPoolProfile(FIndex,FSeed,FWinter);
      end else Inc(FIndex);
    end;
  finally FMaxPrepareMs:=Max(FMaxPrepareMs,GetTickCount64-Tick);FPreparing:=False end;
end;
procedure TAmbientPeople.ResetOnRoute(Lanes:TLaneManager;Avatar:TPhysicalAgent);
begin
  Hide;FModels.ResetOrigin;FLanes:=Lanes;FAvatar:=Avatar;FPasserDebt:=0;FPassers:=nil;
  if Avatar<>nil then FModels.StartAt(Avatar.State.WorldPosition);FClock:=0;FRetryAt:=0;FStarted:=False;FSerial:=0;
  FNextAt:=3+(FSeed mod 4);FSpectators.Reset(Avatar);
  if FDogs<>nil then FDogs.Reset;
end;
procedure TAmbientPeople.Hide(Index:Integer);
var A:TLocalBotAgent;H,I:Integer;
begin
  for I:=0 to AmbientModelCount-1 do begin
    if(Index>=0)and(I<>Index)then Continue;
    A:=FAgents[I];if (A=nil) or not A.Spawned then Continue;
    if FDogs<>nil then FDogs.RemoveOwner(I);
    if FLooks[I].Animation<>nil then FLooks[I].Animation.Reset;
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
    if FAvatar.Path.WalledVergeAt(P) then Break;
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
  A.State.TravelTargetSpeed:=FLooks[Index].Profile.Speed;A.State.AppliedPowerWatts:=0;
  A.PowerControl.SetDesiredPower(0);A.PowerControl.SetEnabled(True);A.SetPhysicsLOD(plReduced);
  FLooks[Index].Root.Exists:=FRenderEnabled;FLooks[Index].Root.Visible:=True;FDetail[Index]:=True;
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
  Result:=False;if not FReady or FAgents[Index].Spawned or(FLooks[Index].Model=nil)or(FAvatar=nil)then Exit;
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
    R.WalkEnd:=R.Length;
  end else begin
    R.WalkEnd:=PedestrianRouteEnd(R,StartAt);
    { If the requested spawn itself is in the pinch, leave enough room
      to approach on foot. Recheck ground and visibility at the new start. }
    if R.WalkEnd<StartAt+PedestrianStopBeforeEnd+8 then begin
      StartAt:=R.WalkEnd-PedestrianStopBeforeEnd-8;
      if StartAt<5 then Exit;
      Pos.Segment:=0;Pos.T:=0;A.Path.AdvanceFollow(Pos,StartAt);
      P:=A.Path.RoadCenterAt(Pos);
      if not FAvatar.State.GroundQuery(P.X,P.Z,FAvatar.State.WorldPosition.Y,Ground) then Exit;
      P.Y:=Ground;
    end;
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
  FWatchYaw[Index]:=0;
  Attach(Index);
  FYields[Index]:=Default(TAmbientYield);
  FYields[Index].Anchor:=A.State.WorldPosition;
  FYields[Index].AnchorDistance:=StartAt;
  FYields[Index].AnchorStation:=StartAt;
  { Reserve the pedestrian line before evaluating the ground beside
    the owner. Prior to placement this is still the road centre. }
  if (FDogs<>nil) and (FLooks[Index].Profile.Kind=akWalker) then begin
    FDogs.TryCompanion(Index,FSerial,A,R.Footway);
    if FDogs.OnLead(Index) then with FBehavior[Index].Gesture do begin
      WaitingPose:=wpEasy; Side:=-1; LeadHand:=True;
    end;
  end;
  Inc(FSpawned);Result:=True;
end;
procedure TAmbientPeople.SetRenderEnabled(Enabled:Boolean);
var I:Integer;
begin
  FRenderEnabled:=Enabled;
  FModels.Crowd.Exists:=Enabled;
  FModels.Dogs.Exists:=Enabled;
  { A rendering toggle must not discard route/pose/streaming state. In
    particular a paused scene cannot respawn a discarded population. }
  for I:=0 to AmbientModelCount-1 do
    if FLooks[I].Root<>nil then FLooks[I].Root.Exists:=Enabled;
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
  if not Enabled or((FCompany<>nil)and(FCompany.RenderLimit=0))then begin
    Hide;
    if FDogs<>nil then FDogs.Reset;
    Exit;
  end;
  if not FReady or(FAvatar=nil)or(Dt<=0)then Exit;
  if Abs(FAvatar.State.CurrentSpeed)>0.2 then FStarted:=True;
  if not FStarted then Exit;
  FClock:=FClock+Dt;
  if FDogs<>nil then
    FDogs.UpdateLoose(FAvatar,FPassers,TDogRoadQuery(FRoadQuery),FViewport.Camera.Translation,Dt);
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then begin
    A:=FAgents[I];Dist:=(A.State.WorldPosition-FAvatar.State.WorldPosition).Length;
    CameraRelation(A.State.WorldPosition,CameraDist,InCamera);
    if(Dist>320)or((Dist>180)and(CameraDist>100)and not InCamera)or
      (FYields[I].Finished and not InCamera and(CameraDist>50))then Hide(I)
    else PlanTraffic(I,Dt);
  end;
  if(FClock<FNextAt)or(FClock<FRetryAt)then Exit;
  Index:=-1;
  for I:=0 to AmbientModelCount-1 do if not FAgents[I].Spawned and(FLooks[I].Model<>nil)then begin Index:=I;Break end;
  if Index<0 then Exit;
  FRetryAt:=FClock+2;
  { Ahead of a chase camera, less than 100 m is deliberately rejected by
    AmbientCanAppear. Do not retry that same forbidden station forever. }
  if TrySpawn(Index,115+(FSerial mod 3)*16,True)then FNextAt:=FClock+AmbientNextDelay(FSeed,FSerial);
end;
procedure TAmbientPeople.PlanTraffic(Index:Integer;Dt:Single);
var A,Peer:TPhysicalAgent;I,H:Integer;Center,Dir,Right,Edge:TVector3;
    Width,Offset,Distance,DesiredYaw,WatchSpeed,Forecast:Single;Risk,ProbeReady,Safe,Watching,OnShoulder:Boolean;
    Seed:Cardinal;ToRider:TVector3;Station,Remaining:Single;RouteKey:QWord;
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
  if (FLanes<>nil) and not FRoutes[Index].Footway then
    Risk:=FLanes.MotorNearPedestrian(Edge,Dir,A.State.CurrentSpeed);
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
  Station:=A.Path.TrafficStation(A.Path.Position,RouteKey);
  Remaining:=FRoutes[Index].WalkEnd-Station;
  with FYields[Index] do begin
    if Remaining<=PedestrianStopBeforeEnd then Finished:=True;
    { Distance travelled can grow while circling an unreachable target. Check
      actual progress after walking, so waits and cheering never trip the guard. }
    if A.State.CumulativeDistance-AnchorDistance>=2.4 then begin
      if (Station-AnchorStation<0.8) and
         ((A.State.WorldPosition-Anchor).LengthSqr<Sqr(1.0)) then Finished:=True;
      Anchor:=A.State.WorldPosition;
      AnchorDistance:=A.State.CumulativeDistance;AnchorStation:=Station;
    end;
  end;
  FYields[Index].Hold:=Max(0,FYields[Index].Hold-Dt);
  if Risk or Watching or WantsRoadsideStop(FBehavior[Index],Seed,Distance,WatchSpeed) or
     FYields[Index].Finished or PedestrianApproachingEnd(Remaining,FLooks[Index].Profile.Speed) then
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
    Abs(A.State.CurrentSpeed),OnShoulder and ((FDogs=nil) or not FDogs.OnLead(Index)));
  if (FDogs<>nil) and FDogs.OnLead(Index) then begin
    { Keep the right hand free of phones, applause and flags. }
    with FBehavior[Index].Gesture do begin
      WaitingPose:=wpEasy; Side:=-1; LeadHand:=True;
      Wave:=0; Clap:=0; Dance:=0; CheckWrist:=0;
    end;
  end;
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
    A:=FAgents[I];Target:=FLooks[I].Profile.Speed*(1+0.035*Sin(FClock*0.15+I*2));
    if (FDogs<>nil) and FDogs.OwnerWaiting(I) then Target:=0;
    if FYields[I].Finished then Target:=0;
    if FAvatar.State.FreeTravel and((FAvatar.State.WorldPosition-A.State.WorldPosition).Length<2)then Target:=0;
    if not PersonIsWalking(FBehavior[I].Action) then Target:=0;
    A.State.TravelTargetSpeed:=Target;
    A.UpdateOffline(Dt,1/60,Max(4,Min(64,Ceil(Dt*60)+2)));
    if FDogs<>nil then FDogs.UpdateCompanion(I,A,FRoutes[I].Footway,Dt);
  end;
end;
procedure TAmbientPeople.OfferLocalShadows(Shadows:TLocalLightShadows);
var I:Integer;
begin
  if not FReady or not FRenderEnabled then Exit;
  FSpectators.OfferLocalShadows(Shadows);
  if (FDogs<>nil) and FModels.Dogs.Visible and FModels.Dogs.Exists then FDogs.OfferLocalShadows(Shadows);
  for I:=0 to High(FLooks) do
    if FDetail[I] and (FLooks[I].Animation<>nil) and (FAgents[I]<>nil) and FAgents[I].Spawned and
       FLooks[I].Root.Exists and FLooks[I].Root.Visible then FLooks[I].Animation.OfferLocalShadow(Shadows);
end;

procedure TAmbientPeople.SetSun(const Direction:TVector3);
var I:Integer;
begin
  FSun:=Direction;FHasSun:=True;FSpectators.SetSun(Direction);
  for I:=0 to AmbientModelCount-1 do
    if FLooks[I].Model<>nil then begin
      if FLooks[I].Actor<>nil then FLooks[I].Actor.SetWorldSunDirection(FSun)
      else FLooks[I].Model.SetWorldSunDirection(FSun);
    end;
end;

procedure TAmbientPeople.PrepareMotion(Index:Integer;Dt,Speed,Slope,Phase:Single;Still:Boolean);
var Distance:Single;
begin
  with FBehavior[Index].Turn do
    FLooks[Index].Animation.Place(FLooks[Index].Actor,FAgents[Index].Actor.Scene,
      Vector3(Center.X*Cos(FWatchYaw[Index])-Center.Y*Sin(FWatchYaw[Index]),
        FBehavior[Index].JumpHeight,Center.X*Sin(FWatchYaw[Index])+Center.Y*Cos(FWatchYaw[Index]))*
        Max(0.6,FLooks[Index].Animation.GaitScale),ModelBaseYRotation+FWatchYaw[Index],
      FDetail[Index] and Initialized and (Abs(Speed)<0.12));
  if FHasSun then FLooks[Index].Actor.SetWorldSunDirection(FSun);
  FLooks[Index].Actor.BreathPhase:=FBreathPhase[Index];FLooks[Index].Actor.BreathLoad:=FBreathLoad[Index];
  Distance:=(FAgents[Index].State.WorldPosition-FViewport.Camera.Translation).Length;
  if HandItemFor(FBehavior[Index].Gesture.WaitingPose)=hiFlag then
    FLooks[Index].Animation.LocateFlag(FSeed+Cardinal(FSerials[Index]),FAgents[Index].State.WorldPosition);
  FLooks[Index].Animation.Prepare(FBehavior[Index].Gesture,Dt,Speed,Pi/2,Slope,Phase,Distance,FDetail[Index],-1,Still);
end;

procedure TAmbientPeople.AnimateCharacter(Index:Integer;Dt,Speed,Slope:Single;Phase:Single);
var C:TCharacterInstance;
begin
  C:=FLooks[Index].Model;if C=nil then Exit;
  if FLooks[Index].Actor<>nil then begin
    if FLooks[Index].Animation=nil then begin
      C:=FLooks[Index].Actor.AcquireEvaluation;
      try FLooks[Index].Animation:=TPedestrianAnimator.Create(FLooks[Index].Actor,C,FModels,FLooks[Index].Profile)
      finally FLooks[Index].Actor.CommitIfEvaluating end;
    end;
    PrepareMotion(Index,Dt,Speed,Slope,Phase);FLooks[Index].Animation.Apply;
    FBreathPhase[Index]:=FLooks[Index].Actor.BreathPhase;FBreathLoad[Index]:=FLooks[Index].Actor.BreathLoad;
    Exit;
  end;
  { Build the first definition from its source once. Every live person is
    instantiated from that definition and goes through TPedestrianAnimator. }
  try
    if(FLooks[Index].Definition<>nil)and(FLooks[Index].Definition.Definition.Extension<>nil)then
      FLooks[Index].Definition.Definition.Extension.SetNativePose(True);
    C.AnimateLocomotion(Dt,Speed,Pi/2,Slope,Phase,FDetail[Index],FBreathPhase[Index],FBreathLoad[Index]);
    if FDetail[Index]then begin
      if FHasSun then C.SetWorldSunDirection(FSun);
      if C.Scene.RenderOptions.CachedAnimationRevision<>0 then
        Inc(C.Scene.RenderOptions.CachedAnimationRevision);
    end;
    if FLooks[Index].Actor<>nil then FLooks[Index].Actor.EndEvaluation;
  finally if FLooks[Index].Actor<>nil then FLooks[Index].Actor.CancelEvaluation end;
end;

function WalkSlope(A:TLocalBotAgent):Single;inline;
begin
  Result:=Tan(DegToRad(EnsureRange(A.State.CurrentGroundPitch,-40,40)));
end;

procedure TAmbientPeople.UpdateOutfits;
var I:Integer;Winter:Boolean;A:TLocalBotAgent;Current,Next:TPedestrianOutfit;
begin
  if not FReady then Exit;
  Winter:=WorldSnowCover>0.18;
  if (FWinter=Winter) and not FChangePending then Exit;
  FWinter:=Winter;
  FChangePending:=not FSpectators.SelectOutfits(Winter);
  for I:=0 to High(FLooks) do begin
    Current:=FLooks[I];Next:=FOffSeason[I];A:=FAgents[I];
    if (Next.Actor=nil) or (Current.Actor=nil) then Continue;
    if Current.Profile.Winter=Winter then begin
      if Next.Animation.PosePending then Next.Animation.Invalidate;
      Continue;
    end;
    if A.Spawned and FDetail[I] then begin
      Next.Actor.BreathPhase:=FBreathPhase[I];Next.Actor.BreathLoad:=FBreathLoad[I];
      if FHasSun then Next.Actor.SetWorldSunDirection(FSun);
      if FBehavior[I].Gesture.WaitingPose=wpFlag then
        Next.Animation.LocateFlag(FSeed+Cardinal(FSerials[I]),A.State.WorldPosition);
      if not Next.Animation.OutfitPoseReady(FBehavior[I].Gesture,A.State.CurrentSpeed,Pi/2,
        WalkSlope(A),
        Current.Actor.Simulation.GaitPhase,(A.State.WorldPosition-FViewport.Camera.Translation).Length) then begin
        FChangePending:=True;Continue;
      end;
    end;
    Next.Actor.Translation:=Current.Actor.Translation;
    Next.Root.Exists:=Current.Root.Exists;Next.Root.Visible:=Current.Root.Visible;
    Current.Animation.Reset;
    A.Actor.Scene.Remove(Current.Root);A.Actor.Scene.Add(Next.Root);
    FLooks[I]:=Next;FOffSeason[I]:=Current;
  end;
end;
procedure TAmbientPeople.BeginAnimation(Dt:Single;Enabled:Boolean);
var I:Integer;A:TLocalBotAgent;
begin
  UpdateOutfits;
  FSpectators.BeginAnimation(Dt,Enabled);
  if not Enabled then Exit;
  for I:=0 to High(FAgents) do if FAgents[I].Spawned then begin
    A:=FAgents[I];
    if FDetail[I] and FLooks[I].Animation.Poll then begin
      FBreathPhase[I]:=FLooks[I].Actor.BreathPhase;FBreathLoad[I]:=FLooks[I].Actor.BreathLoad;
    end;
    if Dt<=0 then begin
      if not FDetail[I] or not FLooks[I].Animation.NeedsStill(FBehavior[I].Gesture,
        (A.State.WorldPosition-FViewport.Camera.Translation).Length) then Continue;
    end;
    PrepareMotion(I,Dt,A.State.CurrentSpeed,WalkSlope(A),-1,Dt<=0);
    if Dt<=0 then FLooks[I].Animation.Apply;
  end;
end;
function TAmbientPeople.LeadPoint(Index:Integer;out P:TVector3):Boolean;
var D:TVector3;
begin
  Result:=(Index>=0) and (Index<AmbientModelCount) and FAgents[Index].Spawned;
  if not Result then Exit;
  if FDetail[Index] and (FLooks[Index].Animation<>nil) and
    FLooks[Index].Animation.LeadPoint(P) then Exit;
  { Distant walkers have no live armature. Use the same height as their proxy. }
  D:=FAgents[Index].State.ForwardDir;
  P:=FAgents[Index].State.WorldPosition+D*0.17+
    Vector3(-D.Z*0.29,FLooks[Index].Profile.Body.HeightCm*0.0052,D.X*0.29);
end;

procedure TAmbientPeople.Animate(Dt:Single;Enabled:Boolean);
var I:Integer;
begin
  FSpectators.Animate(Dt,Enabled);
  if (Dt>0) and Enabled then for I:=0 to High(FAgents) do if FAgents[I].Spawned then begin
    FLooks[I].Animation.Apply;
    FBreathPhase[I]:=FLooks[I].Actor.BreathPhase;FBreathLoad[I]:=FLooks[I].Actor.BreathLoad;
  end;
  if FDogs<>nil then
    FDogs.Draw(FDogContext,FViewport.Camera.Translation,FDogView and FRenderEnabled,@LeadPoint);
end;
procedure TAmbientPeople.RefreshPose(Character:TCharacterInstance);
var A:TLocalBotAgent;I:Integer;
begin
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned and(Character=FLooks[I].Model)then begin
    A:=FAgents[I];
    AnimateCharacter(I,0,A.State.CurrentSpeed,WalkSlope(A));
  end;
end;

procedure TAmbientPeople.OfferCameraDetails(var Search:TDetailSearch);
var I:Integer;
begin
  if not FReady or not FRenderEnabled or ((FCompany<>nil) and (FCompany.RenderLimit=0)) then Exit;
  if FDogs<>nil then FDogs.OfferCameraDetails(Search);
  FSpectators.OfferCameraDetails(Search);
  { A walker may cross the line of sight to a seated spectator. Sample
    these neighbours only once when choosing a new spectator shot. }
  if (Search.Foreground=nil) or (Search.Best.Kind<>dkFan) then Exit;
  for I:=0 to AmbientModelCount-1 do
    if (FLooks[I].Root<>nil) and FLooks[I].Root.ExistsInRoot and
       (FAgents[I]<>nil) and FAgents[I].Spawned then
      OfferForeground(Search,0,FLooks[I].Root.Translation,
        FAgents[I].State.ForwardDir*FAgents[I].State.CurrentSpeed,
        FLooks[I].Profile.Body.HeightCm*0.01);
end;

procedure TAmbientPeople.OfferCameraPeople(var Lens:TPeopleLensPath);
var I:Integer;
begin
  if (FCompany<>nil)and(FCompany.RenderLimit=0) then Exit;
  FSpectators.OfferCameraPeople(Lens);
  for I:=0 to AmbientModelCount-1 do
    if (FLooks[I].Root<>nil)and(FLooks[I].Root.ExistsInRoot)and(FAgents[I]<>nil)and FAgents[I].Spawned then
      Lens.Offer(FLooks[I].Root.Translation,FAgents[I].State.ForwardDir,FAgents[I].State.CurrentSpeed,
        FLooks[I].Profile.Body.HeightCm*0.01,True);
end;

procedure TAmbientPeople.BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
begin
  FSpectators.BeginVisibility(Context,Enabled);
end;

procedure TAmbientPeople.UpdateVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean;PhysicsDt:Single);
var I:Integer;Needed,WasNeeded,RenderVisible:Boolean;P,D:TVector3;Phase:Single;
begin
  FDogView:=Enabled; FDogContext:=Context;
  FModels.Crowd.BeginView(FViewport);
  FSpectators.ApplyVisibility;
  for I:=0 to AmbientModelCount-1 do if(FLooks[I].Model<>nil)and(FLooks[I].Root<>nil)then begin
    Needed:=Enabled and(FLooks[I].Root.World<>nil)and FLooks[I].Root.ExistsInRoot and
      (not RiderVisibilityEnabled or Context.Visible(FLooks[I].Root.WorldTranslation,
        FLooks[I].Profile.Body.HeightCm*0.01));
    WasNeeded:=FDetail[I];
    RenderVisible:=Needed;
    if Needed and(FLanes<>nil)and(FAgents[I]<>nil)then
      RenderVisible:=FLanes.RecoveryModelVisible(FLanes.FindRider(FAgents[I]));
    FFarBody[I]:=RenderVisible and (FLooks[I].Actor<>nil) and
      FModels.Crowd.SelectFar(FLooks[I].Root.WorldTranslation,FLooks[I].Profile.Body.HeightCm*0.01,FFarBody[I]);
    if FFarBody[I] then begin
      P:=FAgents[I].State.WorldPosition;
      P.Y:=P.Y+FBehavior[I].JumpHeight;
      D:=FLooks[I].Root.WorldTransform.MultDirection(Vector3(0,0,1));
      Phase:=FLooks[I].Actor.Simulation.GaitPhase;
      FModels.Crowd.AddBody(P,ArcTan2(D.X,D.Z),Phase,FAgents[I].State.CurrentSpeed,
        FBehavior[I].Gesture,FLooks[I].Profile);
    end;
    FDetail[I]:=RenderVisible and not FFarBody[I];
    FLooks[I].Root.Visible:=FDetail[I];
    if WasNeeded and not FDetail[I] and (FLooks[I].Animation<>nil) then FLooks[I].Animation.Invalidate;
  end;
  FModels.Crowd.Publish;
end;

procedure TAmbientPeople.AppendShadowCasters(List:TCastleTransformList;UseRtx:Boolean);
var Distance:Single;InCamera:Boolean;I:Integer;
begin
  FSpectators.AppendShadowCasters(List);
  if FModels.Crowd.Visible and FModels.Crowd.Exists then List.Add(FModels.Crowd);
  if FModels.Dogs.Visible and FModels.Dogs.Exists then List.Add(FModels.Dogs);
  for I:=0 to AmbientModelCount-1 do if FAgents[I].Spawned then begin
    if not FLooks[I].Root.Visible or not FLooks[I].Root.Exists then Continue;
    CameraRelation(FAgents[I].State.WorldPosition,Distance,InCamera);
    FLooks[I].Shadow.Active:=not UseRtx and(Distance>24);
    if(FLooks[I].Actor<>nil)and(FLooks[I].Actor.CurrentFrame.GpuProducer<>nil)then FLooks[I].Shadow.Active:=False;
    FLooks[I].Shadow.CastShadows:=not UseRtx;
    if FLooks[I].Shadow.Active then begin FLooks[I].Shadow.UpdateCharacter(ReadCharacter(I));List.Add(FLooks[I].Shadow)end
    else List.Add(FLooks[I].Root);
  end;
end;
function TAmbientPeople.CaptureReplay:TAmbientReplay;
var I:Integer;
begin
  Result:=Default(TAmbientReplay);Result.Clock:=FClock;Result.NextAt:=FNextAt;
  Result.Started:=FStarted;Result.Serial:=FSerial;Result.Spectators:=FSpectators.CaptureReplay;
  if FDogs<>nil then Result.Dogs:=FDogs.Replay;
  for I:=0 to AmbientModelCount-1 do begin
    Result.Slots[I].Active:=FAgents[I].Spawned;Result.Slots[I].Serial:=FSerials[I];
    { The arm holding a lead also follows the breathing cycle. }
    Result.Slots[I].BreathPhase:=FBreathPhase[I];Result.Slots[I].BreathLoad:=FBreathLoad[I];
    if not FAgents[I].Spawned then Continue;
    Result.Slots[I].Behavior:=FBehavior[I];Result.Slots[I].WatchYaw:=FWatchYaw[I];
    Result.Slots[I].Route:=FRoutes[I];Result.Slots[I].Yield:=FYields[I];
    Result.Slots[I].State:=FAgents[I].CaptureReplay;
    if FLooks[I].Actor<>nil then Result.Slots[I].Phase:=FLooks[I].Actor.Simulation.GaitPhase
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
  if FDogs<>nil then FDogs.Restore(State.Dogs);
  for I:=0 to AmbientModelCount-1 do begin
    FSerials[I]:=State.Slots[I].Serial;
    FBreathPhase[I]:=State.Slots[I].BreathPhase;FBreathLoad[I]:=State.Slots[I].BreathLoad;
    if not State.Slots[I].Active or(FLooks[I].Model=nil)then Continue;
    FRoutes[I]:=State.Slots[I].Route;A:=FAgents[I];A.Path.SetLevelScene(nil);
    A.Path.LoadFromMemory(Slice(FRoutes[I].Points,FRoutes[I].Count),Slice(FRoutes[I].Widths,FRoutes[I].Count));A.Path.BakeWorldPoints;
    A.Path.UsePreparedCornerHints(False);A.Path.CarrotWobbleEnabled:=False;
    FBehavior[I]:=State.Slots[I].Behavior;FWatchYaw[I]:=State.Slots[I].WatchYaw;
    Attach(I);A.RestoreReplay(State.Slots[I].State);A.AnimationDebt:=State.Slots[I].AnimationDebt;
    FYields[I]:=State.Slots[I].Yield;
    { Use the same footing as a stationary refresh after a camera change.
      A flat first pose shifts the arm and lead when the walker is on a slope. }
    AnimateCharacter(I,0,A.State.CurrentSpeed,WalkSlope(A),State.Slots[I].Phase);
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
  if FDogs<>nil then Result.Add('dogs',FDogs.Diagnostics);
  Result.Add('roaming_capacity',AmbientModelCount);
  Result.Add('distant_count',FModels.Crowd.CountVisible);
  for I:=0 to AmbientModelCount-1 do begin
    P:=FAgents[I].State.WorldPosition;
    O:=TJSONObject.Create(['name',FLooks[I].Profile.Name,'catalog_index',FLooks[I].Profile.CatalogIndex,
      'kind',Ord(FLooks[I].Profile.Kind),'sex',FLooks[I].Profile.Body.Sex,'speed',FAgents[I].State.CurrentSpeed,
      'distance',FAgents[I].State.CumulativeDistance,'x',P.X,'y',P.Y,'z',P.Z,
      'winter',FLooks[I].Profile.Winter,'loaded',FLooks[I].Model<>nil,'visible',FAgents[I].Spawned,'top',FLooks[I].Profile.Outfit[0],
      'bottom',FLooks[I].Profile.Outfit[1],'outer',FLooks[I].Profile.Outfit[2],'feet',FLooks[I].Profile.Outfit[3]]);
    O.Add('role',PersonRoleName(FBehavior[I].Action));O.Add('action',SpectatorActionName(FBehavior[I].Action));
    O.Add('waiting_pose',WaitingPoseName(FBehavior[I].Gesture.WaitingPose));
    if (FLooks[I].Animation<>nil) and FDetail[I] and FAgents[I].Spawned then FLooks[I].Animation.DescribeFace(O);
    O.Add('item_visible',(FLooks[I].Animation<>nil) and FDetail[I] and FAgents[I].Spawned and FLooks[I].Animation.ItemVisible);
    if (FLooks[I].Animation<>nil) and FAgents[I].Spawned and (FBehavior[I].Gesture.WaitingPose=wpFlag) then FLooks[I].Animation.DescribeFlag(O);
    O.Add('serial',FSerials[I]);O.Add('yielding',FYields[I].Hold>0);
    O.Add('shoulder_safe',FYields[I].Safe);O.Add('shoulder_pending',FYields[I].Pending);
    O.Add('walk_finished',FYields[I].Finished);
    O.Add('using_footway',FRoutes[I].Footway);
    O.Add('lane_offset',FAgents[I].State.LaneOffset);
    O.Add('road_width',FAgents[I].Path.RoadWidthAt(FAgents[I].Path.Position));
    O.Add('distant',FFarBody[I]);O.Add('shared_render',FLooks[I].Actor<>nil);
    if FLooks[I].Model<>nil then begin
      O.Add('on_foot',True);
      if FLooks[I].Actor<>nil then begin
        O.Add('phase',FLooks[I].Actor.Simulation.GaitPhase);
        O.Add('gpu_pose',FLooks[I].Actor.CurrentFrame.GpuProducer<>nil);
        O.Add('gpu_ready',FLooks[I].Actor.GpuRenderReady);
        O.Add('camera_distance',FLooks[I].Actor.LastCameraDistance);
      end else O.Add('phase',ReadCharacter(I).GaitPhase);
    end;
    Rows.Add(O);
  end;
end;
end.

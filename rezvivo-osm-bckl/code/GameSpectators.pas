unit GameSpectators;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,CastleVectors,CastleTransform,CastleViewport,
  RiderFrameWorkers,GamePhysicalAgent,GamePath,GameRiderVisibility,GameAmbientPeopleProfile,
  CastleScene,CastleBoxes,GamePedestrianAnimation,GameSpectatorBehavior,CharacterActors,CharacterCheer,RiderPosePreparation,AvatarGait,TripoRig,fpjson,GameRiderShaderWarmup;
type
  TSpectatorSaved=record
    Site,Member,GroundStage,FootGroundStage:Integer;
    HomePosition:TPathPosition;
    Home,Position,Forward,WatchPosition:TVector3;
    Corridor:array[0..SpectatorCorridorSteps-1]of TVector3;
    Side,Yaw,HomeYaw,Phase,Debt,RoadY,GroundX,GroundZ:Single;
    Active,GroundReady,CanRun,RoadGroundReady:Boolean;
    State:TSpectatorState;
  end;
  TSpectatorReplay=record
    Clock,StreamDebt:Single;
    StreamAnchor:TVector3;
    HasStreamAnchor:Boolean;
    Slots:array[0..SpectatorCapacity-1]of TSpectatorSaved;
  end;
  { The viewport traverses one crowd. A private identity world gives each
    packet a world matrix for the existing raster and RTX subset passes. }
  TSpectatorPopulation=class(TCastleTransform)
  private
    FMembers:TCastleRootTransform;
  protected
    procedure LocalRender(const Params:TRenderParams);override;
    procedure LocalRenderShadowVolume(const Params:TRenderParams;
      const Renderer:TBaseShadowVolumeRenderer);override;
  public
    constructor Create(AOwner:TComponent);override;
    function LocalBoundingBox:TBox3D;override;
    property Members:TCastleRootTransform read FMembers;
  end;
  TSpectatorSlot=class
    Actor:TCharacterActor;
    Root:TCastleTransform;
    Saved:TSpectatorSaved;
    Detailed:Boolean;
    Profile:TAmbientProfile;
    GaitScale:Single;
    Animation:TPedestrianAnimator;
    function CurrentGesture:TCharacterCheer;
    destructor Destroy;override;
  end;
  TSpectators=class
  private const MaxPoseJobs=3;
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FAvatar:TPhysicalAgent;
    FSeed:Cardinal;
    FSlots:array[0..SpectatorCapacity-1]of TSpectatorSlot;
    FSites:TSpectatorSites;
    FPopulation:TSpectatorPopulation;
    FPlacement:TCastleTransform;
    FModels:TPedestrianModels;
    FAnimationSlots:array[0..MaxPoseJobs-1] of TSpectatorSlot;
    FAnimationCount:Integer;
    FWorkerJobs,FPreparedPoses,FBaseHits:QWord;
    FVisibilityTask:TRiderFrameTask;
    FVisibilityContext:TRiderVisibilityContext;
    FVisibilityPositions:array[0..SpectatorCapacity-1]of TVector3;
    FDetailMask:array[0..SpectatorCapacity-1]of Boolean;
    FPrepared,FWarmIndex,FGroundCursor,FAnimationCursor:Integer;
    FClock,FStreamDebt:Single;
    FStreamAnchor:TVector3;
    FHasStreamAnchor:Boolean;
    FSun:TVector3;
    FHasSun:Boolean;
    FWarmup:TRiderShaderWarmup;
    procedure CalculateVisibility;
    procedure Hide(Index:Integer);
    procedure Stream;
    procedure PrepareGround(Index:Integer);
    procedure Place(Index:Integer;Dt:Single=0);

  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Avatar:TPhysicalAgent;Seed:Cardinal;Models:TPedestrianModels);
    destructor Destroy;override;
    procedure PrepareNext(const Definition:ICharacterDefinition;const Profile:TAmbientProfile);
    procedure InvalidateResources;
    function WarmResources:Boolean;
    procedure Reset(Avatar:TPhysicalAgent);
    procedure SetRenderEnabled(Enabled:Boolean);
    procedure Update(Dt:Single;Enabled:Boolean;const Passers:TSpectatorPassers);
    procedure BeginAnimation(Dt:Single;Enabled:Boolean);
    procedure Animate(Dt:Single;Enabled:Boolean);
    procedure BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
    procedure ApplyVisibility;
    procedure AppendShadowCasters(List:TCastleTransformList);
    procedure SetSun(const Sun:TVector3);
    function CaptureReplay:TSpectatorReplay;
    procedure RestoreReplay(const Value:TSpectatorReplay);
    function Diagnostics:TJSONObject;
    property PreparedCount:Integer read FPrepared;
  end;
implementation
uses Math,RiderTripo,RiderHeadAppearance,CharacterArchetypes,RenderComplexity;
function DistanceXZSquared(const A,B:TVector3):Single;
begin Result:=Sqr(A.X-B.X)+Sqr(A.Z-B.Z)end;
constructor TSpectatorPopulation.Create(AOwner:TComponent);
begin
  inherited;
  Name:='SpectatorPopulation';
  Collides:=False;Pickable:=False;
  FMembers:=TCastleRootTransform.Create(Self);
end;

procedure TSpectatorPopulation.LocalRender(const Params:TRenderParams);
var A:TCastleTransform;
begin
  if not CheckVisible or Params.InternalRenderSelfOnly then Exit;
  { Main-camera visibility also admits actors whose shadows reach the view.
    Test the actual pass frustum before visiting their body and hand props.
    The envelope covers the tallest catalog profile with either arm and a
    fully extended flag. Jumps translate the root as a whole. }
  for A in FMembers do if A.Visible and A.Exists then
    if (Params.Frustum=nil)or Params.Frustum^.SphereCollisionPossibleSimple(
      A.Translation+Vector3(0,SpectatorCullCenterY,0),Sqr(SpectatorCullRadius))then A.Render(Params);
end;

procedure TSpectatorPopulation.LocalRenderShadowVolume(const Params:TRenderParams;
  const Renderer:TBaseShadowVolumeRenderer);
begin
  if CheckVisible and CastShadows then FMembers.RenderShadowVolume(Params,Renderer);
end;

function TSpectatorPopulation.LocalBoundingBox:TBox3D;
begin
  if Exists then Result:=FMembers.BoundingBox else Result:=TBox3D.Empty;
end;

function TSpectatorSlot.CurrentGesture:TCharacterCheer;
begin
  Result:=Saved.State.Gesture;
  if Saved.State.Travel<0.01 then begin
    Result.GroundX:=Saved.GroundX*Cos(Saved.Yaw)-Saved.GroundZ*Sin(Saved.Yaw);
    Result.GroundZ:=Saved.GroundX*Sin(Saved.Yaw)+Saved.GroundZ*Cos(Saved.Yaw);
  end;
end;

destructor TSpectatorSlot.Destroy;
begin Animation.Free;if Root<>Actor then Root.Free;Actor.Free;inherited end;
constructor TSpectators.Create(Owner:TComponent;Viewport:TCastleViewport;Avatar:TPhysicalAgent;Seed:Cardinal;Models:TPedestrianModels);
var I:Integer;
begin
  inherited Create;FOwner:=Owner;FViewport:=Viewport;FAvatar:=Avatar;FSeed:=Seed;
  if FViewport<>nil then FPlacement:=FViewport.Items;
  if (FPlacement<>nil) and (GetEnvironmentVariable('REZVIVO_SPECTATOR_BATCH')<>'0') then begin
    FPopulation:=TSpectatorPopulation.Create(FOwner);
    FViewport.Items.Add(FPopulation);FPlacement:=FPopulation.Members;
  end;
  FModels:=Models;
  FWarmup:=TRiderShaderWarmup.Create;
  for I:=0 to SpectatorCapacity-1 do begin FSlots[I]:=TSpectatorSlot.Create;FSlots[I].Saved.Site:=-1 end;
end;
destructor TSpectators.Destroy;
var I:Integer;
begin
  FVisibilityTask.Free;
  FWarmup.Free;
  for I:=0 to High(FSlots) do if FSlots[I]<>nil then begin Hide(I);FSlots[I].Free end;
  FPopulation.Free;
  inherited;
end;
procedure TSpectators.PrepareNext(const Definition:ICharacterDefinition;const Profile:TAmbientProfile);
var S:TSpectatorSlot;C:TCharacterInstance;Palette:TAmbientProfile;Slot:TClothSlot;
begin
  if FPrepared>=SpectatorCapacity then Exit;
  S:=FSlots[FPrepared];
  if Definition<>nil then begin
    if S.Root=nil then begin
    { Reuse the prepared garment definition. Body variants are cached by
      that definition; no GLB read or model clone per spectator. }
    Palette:=SpectatorProfileFor(Profile,FSeed+Cardinal(FPrepared*7));S.Profile:=Palette;
    S.Actor:=FModels.NewActor(FOwner,Definition,Palette);
    if FPopulation<>nil then S.Root:=S.Actor
    else begin
      S.Root:=TCastleTransform.Create(FOwner);S.Root.Collides:=False;S.Root.Pickable:=False;
      S.Root.Add(S.Actor);
    end;
    C:=S.Actor.AcquireEvaluation;
    try
      C.HairStyle:=Palette.Hair;C.SetHeadAppearance(Palette.Headwear,Palette.Beard,rmNone);
      C.SetHeadwearColor(Palette.Colors[csJersey]);
      for Slot:=Low(TClothSlot)to High(TClothSlot)do C.SetClothColor(Slot,Palette.Colors[Slot]);
      S.Animation:=TPedestrianAnimator.Create(S.Actor,C,FModels);
      S.GaitScale:=S.Animation.GaitScale;
      S.Actor.EndEvaluation;
    finally S.Actor.CancelEvaluation end;
    S.Animation.Prepare(Default(TCharacterCheer),0,0,0,0,(FPrepared mod 11)*0.083,0,True);
    S.Animation.Apply;
    FViewport.PrepareResources(S.Root,[]);
    end;
    { Preparing the source scene does not compile its parameterised instance
      programs. Keep this same actor pending until its actual packet has
      traversed bounded color/depth warmup; never instantiate it again. }
    C:=S.Actor.ReadEvaluation;
    if not FWarmup.Step(FViewport,S.Root,S.Root,C.Scene,S.Actor)then Exit;
  end;
  Inc(FPrepared);
  if FPrepared>=SpectatorCapacity then begin FWarmIndex:=FPrepared;FWarmup.Finish end;
end;
procedure TSpectators.InvalidateResources;
begin FWarmIndex:=0;FWarmup.Finish end;
function TSpectators.WarmResources:Boolean;
var S:TSpectatorSlot;
begin
  Result:=False;if FPrepared<SpectatorCapacity then Exit;
  if FWarmIndex>=FPrepared then Exit(True);
  S:=FSlots[FWarmIndex];
  if(S.Actor=nil)or FWarmup.Step(FViewport,S.Root,S.Root,
    S.Actor.ReadEvaluation.Scene,S.Actor)then Inc(FWarmIndex);
  Result:=FWarmIndex>=FPrepared;
  if Result then FWarmup.Finish;
end;
procedure TSpectators.Hide(Index:Integer);
var S:TSpectatorSlot;
begin
  S:=FSlots[Index];if S.Root<>nil then begin FPlacement.Remove(S.Root);S.Root.Visible:=False end;
  if S.Animation<>nil then S.Animation.Reset;
  S.Saved.Active:=False;S.Saved.Site:=-1;S.Saved.GroundReady:=False;S.Detailed:=False;
end;
procedure TSpectators.Reset(Avatar:TPhysicalAgent);
var I:Integer;
begin
  for I:=0 to SpectatorCapacity-1 do Hide(I);
  FAvatar:=Avatar;FClock:=0;FStreamDebt:=0;FHasStreamAnchor:=False;FSites:=nil;
  if(Avatar<>nil)and not Avatar.State.FreeTravel then FSites:=BuildSpectatorSites(Avatar.Path,FSeed);
end;
procedure TSpectators.Stream;
var I,J,K,FreeSlot:Integer;D:Single;S:TSpectatorSlot;Taken,Woman:Boolean;
begin
  for I:=0 to SpectatorCapacity-1 do begin
    S:=FSlots[I];if not S.Saved.Active then Continue;
    if DistanceXZSquared(S.Saved.Home,FAvatar.State.WorldPosition)>Sqr(240)then Hide(I);
  end;
  for I:=0 to High(FSites)do begin
    D:=DistanceXZSquared(FSites[I].Center,FAvatar.State.WorldPosition);
    if D>Sqr(170)then Continue;
    for J:=0 to FSites[I].Count-1 do begin
      { Alternating road sides must not segregate the two sexes. WMMW gives
        equal numbers on each shoulder as well as in the whole start group. }
      Taken:=False;FreeSlot:=-1;Woman:=((I+J)mod 4)in[0,3];
      for K:=0 to SpectatorCapacity-1 do begin
        S:=FSlots[K];
        if S.Saved.Active then begin
          if(S.Saved.Site=I)and(S.Saved.Member=J)then Taken:=True;
        end else if(S.Actor<>nil)and(FreeSlot<0)and((S.Profile.Body.Sex>=0.5)=Woman)then FreeSlot:=K;
      end;
      if Taken or(FreeSlot<0)then Continue;
      S:=FSlots[FreeSlot];S.Saved:=Default(TSpectatorSaved);
      S.Saved.Active:=True;S.Saved.Site:=I;S.Saved.Member:=J;
      S.Saved.Home:=SpectatorHome(FAvatar.Path,FSites[I],J,S.Saved.HomePosition,S.Saved.Side);
      S.Saved.Home.Y:=FAvatar.State.WorldPosition.Y;S.Saved.WatchPosition:=FAvatar.State.WorldPosition;
      S.Saved.Position:=S.Saved.Home;S.Saved.Forward:=FSites[I].Forward;
      S.Saved.State.Clock:=(J*0.713+I*0.37);
      S.Saved.State.Gesture:=WaitingGesture(FSeed+Cardinal(I*13+J),S.Saved.State.Clock);
      S.Saved.HomeYaw:=ArcTan2(S.Saved.Side*FSites[I].Forward.Z,-S.Saved.Side*FSites[I].Forward.X)
        +S.Saved.Side*(0.35-0.12*((I*3+J*5) mod 7));
      S.Saved.Yaw:=S.Saved.HomeYaw;
      S.Saved.Debt:=0.2;S.Root.Visible:=False;
    end;
  end;
end;
procedure TSpectators.PrepareGround(Index:Integer);
var S:TSpectatorSlot;P,Q,Center,F:TVector3;Pos:TPathPosition;Y,Width,D,T:Single;K,J:Integer;Other,Along:TVector3;
begin
  S:=FSlots[Index];if not S.Saved.Active or
    ((S.Saved.GroundStage<0)and(S.Saved.FootGroundStage>=2))then Exit;
  if not Assigned(FAvatar.State.GroundQuery)then Exit;
  if not S.Saved.GroundReady then begin
    P:=S.Saved.Home;
    Center:=FAvatar.Path.RoadCenterAt(S.Saved.HomePosition);
    { Route centres supply XZ only on streamed maps. Query both surfaces
      against the rider's real elevation, never compare terrain to centre.Y. }
    if not S.Saved.RoadGroundReady then begin
      if FAvatar.State.GroundQuery(Center.X,Center.Z,P.Y,Y)then begin
        S.Saved.RoadY:=Y;S.Saved.RoadGroundReady:=True;
      end;
      Exit;
    end;
    Center.Y:=S.Saved.RoadY;
    if not FAvatar.State.GroundQuery(P.X,P.Z,Center.Y,Y)then Exit;
    if Abs(Y-Center.Y)>0.7 then begin S.Saved.GroundStage:=-1;Exit end;
    P.Y:=Y;Q:=P;
    if FAvatar.State.ConstrainBodyMove(Center,Q)then begin S.Saved.GroundStage:=-1;Exit end;
    S.Saved.Home:=P;S.Saved.Position:=P;S.Saved.Corridor[0]:=P;
    S.Saved.GroundReady:=True;S.Saved.GroundStage:=1;
    S.Saved.RoadGroundReady:=False;
    S.Root.Translation:=P;S.Root.Visible:=True;S.Detailed:=True;FPlacement.Add(S.Root);
    Place(Index);
    { Only a small subset attempts a run. The corridor is probed once,
      asynchronously, with fixed positions. Standing people do no queries. }
    if ((Cardinal(S.Saved.Site*13+S.Saved.Member)+FSeed)mod 4<>0) and
      (S.Saved.Member<>FSites[S.Saved.Site].Count-1) then S.Saved.GroundStage:=-1;
    { An open route's finish must not run over the follower's implicit
      closing segment back to the start. }
    if FSites[S.Saved.Site].Terminal and(FSites[S.Saved.Site].Distance>20)then S.Saved.GroundStage:=-1;
    Exit;
  end;
  { Two cached support-plane samples per standing site, never a ray test
    from the pose/render loop. Replay keeps the resulting plane. }
  if S.Saved.FootGroundStage<2 then begin
    P:=S.Saved.Home;
    if S.Saved.FootGroundStage=0 then P.X:=P.X+0.35 else P.Z:=P.Z+0.35;
    if FAvatar.State.GroundQuery(P.X,P.Z,P.Y,Y)then begin
      if Abs(Y-P.Y)<0.18 then begin
        if S.Saved.FootGroundStage=0 then S.Saved.GroundX:=(Y-P.Y)/0.35
        else S.Saved.GroundZ:=(Y-P.Y)/0.35;
      end;
      Inc(S.Saved.FootGroundStage);
    end;
    Exit;
  end;
  K:=S.Saved.GroundStage;if(K<0)or(K>=SpectatorCorridorSteps)then Exit;
  Pos:=S.Saved.HomePosition;FAvatar.Path.AdvanceFollow(Pos,K*SpectatorCorridorStep);
  Center:=FAvatar.Path.RoadCenterAt(Pos);F:=FAvatar.Path.FollowDirectionXZ(Pos);
  Width:=FAvatar.Path.RoadWidthAt(Pos);if Width<1.8 then begin S.Saved.GroundStage:=-1;Exit end;
  if not S.Saved.RoadGroundReady then begin
    if FAvatar.State.GroundQuery(Center.X,Center.Z,S.Saved.Corridor[K-1].Y,Y)then begin
      S.Saved.RoadY:=Y;S.Saved.RoadGroundReady:=True;
    end;
    Exit;
  end;
  Center.Y:=S.Saved.RoadY;
  P:=Center+Vector3(-F.Z,0,F.X)*(S.Saved.Side*(Width*0.5+SpectatorShoulderOffset(FSites[S.Saved.Site],S.Saved.Member)));
  if not FAvatar.State.GroundQuery(P.X,P.Z,Center.Y,Y)then Exit;
  P.Y:=Y;Q:=P;
  if(Abs(P.Y-Center.Y)>0.55)or(Abs(P.Y-S.Saved.Corridor[K-1].Y)>1.3)or
    FAvatar.State.ConstrainBodyMove(S.Saved.Corridor[K-1],Q)then begin S.Saved.GroundStage:=-1;Exit end;
  Along:=P-S.Saved.Corridor[K-1];Along.Y:=0;D:=Along.LengthSqr;
  if D>0.001 then for J:=0 to FSites[S.Saved.Site].Count-1 do if J<>S.Saved.Member then begin
    Other:=SpectatorHome(FAvatar.Path,FSites[S.Saved.Site],J,Pos,T)-S.Saved.Corridor[K-1];
    if T<>S.Saved.Side then Continue;
    Other.Y:=0;T:=EnsureRange(TVector3.DotProduct(Other,Along)/D,0,1);
    if (Other-Along*T).LengthSqr<Sqr(0.72) then begin S.Saved.GroundStage:=-1;Exit end;
  end;
  S.Saved.Corridor[K]:=P;Inc(S.Saved.GroundStage);S.Saved.RoadGroundReady:=False;
  S.Saved.CanRun:=S.Saved.GroundStage=SpectatorCorridorSteps;
end;
procedure TSpectators.Place(Index:Integer;Dt:Single);
var S:TSpectatorSlot;P,F:TVector3;K:Integer;T,Yaw:Single;Moving:Boolean;
begin
  S:=FSlots[Index];P:=S.Saved.Home;
  if S.Saved.CanRun and(S.Saved.State.Travel>0)then begin
    T:=EnsureRange(S.Saved.State.Travel/SpectatorCorridorStep,0,SpectatorCorridorSteps-1.001);
    K:=Trunc(T);T:=Frac(T);P:=S.Saved.Corridor[K]*(1-T)+S.Saved.Corridor[K+1]*T;
    F:=S.Saved.Corridor[K+1]-S.Saved.Corridor[K];
    if S.Saved.State.Action in [saReturn,saWalkBack] then F:=-F
    else if not (S.Saved.State.Action in [saRun,saWalk]) then F:=S.Saved.WatchPosition-P;
  end else F:=S.Saved.WatchPosition-P;
  F.Y:=0;
  if F.LengthSqr>0.1 then S.Saved.Forward:=F.Normalize;
  Yaw:=ArcTan2(S.Saved.Forward.X,S.Saved.Forward.Z);
  Moving:=(S.Saved.State.Action in [saRun,saReturn,saWalk,saWalkBack]) and (Abs(S.Saved.State.Speed)>0.12);
  FacePasser(S.Saved.State,FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),Dt,Yaw,S.Saved.HomeYaw,Moving,S.Saved.Yaw);
  with S.Saved.State.Turn do begin
    P.X:=P.X+Center.X*S.GaitScale;P.Z:=P.Z+Center.Y*S.GaitScale;
    P.Y:=P.Y+(Center.X*S.Saved.GroundX+Center.Y*S.Saved.GroundZ)*S.GaitScale;
  end;
  if not Moving then S.Saved.State.Gesture.LookPitch:=EnsureRange(ArcTan2(P.Y+1.56*S.GaitScale-
    (S.Saved.WatchPosition.Y+1.25),Max(1.0,Sqrt(DistanceXZSquared(P,S.Saved.WatchPosition)))),-0.20,0.22);
  S.Saved.Position:=P;P.Y:=P.Y+S.Saved.State.JumpHeight*Max(0.6,S.GaitScale);
  S.Root.Translation:=P;S.Root.Rotation:=Vector4(0,1,0,S.Saved.Yaw);
end;
procedure TSpectators.SetRenderEnabled(Enabled:Boolean);
var I:Integer;
begin
  if FPopulation<>nil then FPopulation.Exists:=Enabled;
  for I:=0 to SpectatorCapacity-1 do
    if FSlots[I].Root<>nil then FSlots[I].Root.Exists:=Enabled;
end;
procedure TSpectators.Update(Dt:Single;Enabled:Boolean;const Passers:TSpectatorPassers);
var I,J,K,Runner,Companion:Integer;S:TSpectatorSlot;D,Best,Side,Speed:Single;
  CanRun:Boolean;ToFriend,Right:TVector3;
begin
  if not Enabled then begin for I:=0 to SpectatorCapacity-1 do Hide(I);Exit end;
  if(FAvatar=nil)or(FPrepared<SpectatorCapacity)then Exit;
  Dt:=EnsureRange(Dt,0,0.1);FClock:=FClock+Dt;FStreamDebt:=FStreamDebt-Dt;
  { A paused replay can seek to another part of the route. Its simulation
    clock does not advance, but the surrounding population must still move. }
  if(FStreamDebt<=0)or not FHasStreamAnchor or
    (DistanceXZSquared(FStreamAnchor,FAvatar.State.WorldPosition)>Sqr(20))then begin
    Stream;FStreamDebt:=0.5;FStreamAnchor:=FAvatar.State.WorldPosition;FHasStreamAnchor:=True;
  end;
  { At most one ground sample per update, even when a whole group appears. }
  for K:=0 to SpectatorCapacity-1 do begin
    I:=FGroundCursor;FGroundCursor:=(FGroundCursor+1)mod SpectatorCapacity;S:=FSlots[I];
    if S.Saved.Active and(((S.Saved.GroundStage>=0)and(S.Saved.GroundStage<SpectatorCorridorSteps))or
      (S.Saved.GroundReady and(S.Saved.FootGroundStage<2)))then begin PrepareGround(I);Break end;
  end;
  { Loading/paused FIT playback still renders the start area. Finish its
    asynchronous ground placement without advancing the reaction clock. }
  if Dt<=0 then Exit;
  Runner:=-1;
  for I:=0 to SpectatorCapacity-1 do if FSlots[I].Saved.Active and
    (FSlots[I].Saved.State.Action in[saRun,saReturn,saWalk,saWalkBack])then Runner:=I;
  for I:=0 to SpectatorCapacity-1 do begin
    S:=FSlots[I];if not S.Saved.Active or not S.Saved.GroundReady then Continue;
    K:=SelectPassingRider(Passers,S.Saved.Position,FSeed+Cardinal(I),S.Saved.State.WatchId);
    if K>=0 then begin
      S.Saved.State.WatchId:=Passers[K].Id;S.Saved.WatchPosition:=Passers[K].Position;Speed:=Passers[K].Speed;
    end else begin
      S.Saved.State.WatchId:=0;S.Saved.WatchPosition:=FAvatar.State.WorldPosition;Speed:=0;
    end;
    D:=(S.Saved.WatchPosition-S.Saved.Position).Length;
    CanRun:=S.Saved.CanRun and((Runner<0)or(Runner=I))and(D>1.5);
    Companion:=-1;Best:=Sqr(3.6);
    for J:=0 to SpectatorCapacity-1 do
      if(J<>I)and FSlots[J].Saved.Active and FSlots[J].Saved.GroundReady and
        (FSlots[J].Saved.Site=S.Saved.Site)and(FSlots[J].Saved.Side=S.Saved.Side)and
        (FSlots[J].Saved.State.Travel<0.01)then begin
        Side:=DistanceXZSquared(S.Saved.Home,FSlots[J].Saved.Home);
        if Side<Best then begin Best:=Side;Companion:=J end;
      end;
    StepSpectator(S.Saved.State,FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),Dt,D,
      Speed,CanRun,FSites[S.Saved.Site].Terminal,Companion>=0,
      SpectatorDances(FSeed+Cardinal(S.Saved.Site*13),(S.Saved.Member+S.Saved.Site) and 7,
        FSites[S.Saved.Site].Terminal),
      CanRun and (S.Saved.Member=FSites[S.Saved.Site].Count-1));
    if Companion>=0 then begin
      ToFriend:=FSlots[Companion].Saved.Home-S.Saved.Home;
      Right:=Vector3(Cos(S.Saved.Yaw),0,-Sin(S.Saved.Yaw));
      S.Saved.State.Gesture.ConversationSide:=Sign(TVector3.DotProduct(ToFriend,Right));
    end;
    if S.Saved.State.Action in[saRun,saReturn,saWalk,saWalkBack]then Runner:=I;
    S.Saved.Debt:=Min(0.3,S.Saved.Debt+Dt);Place(I,Dt);
  end;
end;
procedure TSpectators.BeginAnimation(Dt:Single;Enabled:Boolean);
var K,I:Integer;S:TSpectatorSlot;Distance,Interval,Speed:Single;Cue:TCharacterCheer;
begin
  FAnimationCount:=0;
  if not Enabled or (Dt<=0) then Exit;
  for K:=0 to SpectatorCapacity-1 do begin
    I:=FAnimationCursor;FAnimationCursor:=(FAnimationCursor+1) mod SpectatorCapacity;S:=FSlots[I];
    if not S.Saved.Active or not S.Saved.GroundReady or not S.Detailed then Continue;
    Distance:=(S.Saved.Position-FViewport.Camera.Translation).Length;
    Cue:=S.CurrentGesture;
    if (Distance<35) or (S.Saved.State.Speed<>0) or
      ((Distance<65) and (Cue.Wave+Cue.Lean+Cue.Conversation+Cue.Dance+Cue.Clap>0.001)) then Interval:=0.05 else Interval:=0.25;
    if S.Saved.Debt<Interval then Continue;
    Speed:=Abs(S.Saved.State.Speed);
    if Cue.WaitingPose=wpFlag then S.Animation.LocateFlag(FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),S.Saved.Position);
    S.Animation.Prepare(Cue,S.Saved.Debt,Speed,0,0,-1,Distance,True,S.Saved.Phase);
    if S.Animation.Queued then Inc(FWorkerJobs);
    FAnimationSlots[FAnimationCount]:=S;Inc(FAnimationCount);
    if FAnimationCount=MaxPoseJobs then Break;
  end;
end;

procedure TSpectators.Animate(Dt:Single;Enabled:Boolean);
var N:Integer;S:TSpectatorSlot;
begin
  for N:=0 to FAnimationCount-1 do begin
    S:=FAnimationSlots[N];
    if not Enabled or (Dt<=0) then begin S.Animation.Reset;Continue end;
    if FHasSun then S.Actor.SetWorldSunDirection(FSun);
    S.Animation.Apply;
    if S.Animation.Prepared then Inc(FPreparedPoses);
    if S.Animation.CacheHit then Inc(FBaseHits);
    S.Saved.Phase:=S.Actor.Simulation.GaitPhase;S.Saved.Debt:=0;
  end;
  FAnimationCount:=0;
end;

procedure TSpectators.CalculateVisibility;
var I:Integer;
begin
  for I:=0 to High(FDetailMask) do
    if FDetailMask[I] then FDetailMask[I]:=FVisibilityContext.Visible(FVisibilityPositions[I],2.1);
end;

procedure TSpectators.BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
const CrowdOrder:array[0..7] of Integer=(0,2,1,3,3,0,2,1);
var I,Quality:Integer;S:TSpectatorSlot;HaveCandidates:Boolean;
begin
  if FVisibilityTask<>nil then FVisibilityTask.Finish;
  FVisibilityContext:=Context;
  Quality:=GetRenderComplexity(rdRider)+1;
  HaveCandidates:=False;
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];
    FDetailMask[I]:=Enabled and (S.Root<>nil) and S.Saved.Active and S.Saved.GroundReady
      and (CrowdOrder[(S.Saved.Member+S.Saved.Site) and 7]<Quality);
    if FDetailMask[I] then begin FVisibilityPositions[I]:=S.Saved.Position;HaveCandidates:=True end;
  end;
  if HaveCandidates and RiderVisibilityEnabled then begin
    if FVisibilityTask=nil then FVisibilityTask:=TRiderFrameTask.Create;
    FVisibilityTask.Submit(fwVisibility,@CalculateVisibility);
  end;
end;

procedure TSpectators.ApplyVisibility;
var I:Integer;S:TSpectatorSlot;
begin
  if FVisibilityTask<>nil then FVisibilityTask.Finish;
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];if S.Root=nil then Continue;
    if S.Detailed and not FDetailMask[I] then S.Animation.InvalidateFlagClip;
    S.Detailed:=FDetailMask[I];S.Root.Visible:=S.Detailed;
  end;
end;
procedure TSpectators.AppendShadowCasters(List:TCastleTransformList);
var I:Integer;
begin for I:=0 to SpectatorCapacity-1 do if(FSlots[I].Root<>nil)and FSlots[I].Root.Exists and FSlots[I].Root.Visible and FSlots[I].Saved.Active then List.Add(FSlots[I].Root)end;
procedure TSpectators.SetSun(const Sun:TVector3);
begin FSun:=Sun;FHasSun:=True end;
function TSpectators.CaptureReplay:TSpectatorReplay;
var I:Integer;
begin
  Result:=Default(TSpectatorReplay);Result.Clock:=FClock;Result.StreamDebt:=FStreamDebt;
  Result.StreamAnchor:=FStreamAnchor;Result.HasStreamAnchor:=FHasStreamAnchor;
  for I:=0 to SpectatorCapacity-1 do Result.Slots[I]:=FSlots[I].Saved;
end;
procedure TSpectators.RestoreReplay(const Value:TSpectatorReplay);
var I:Integer;S:TSpectatorSlot;
begin
  FClock:=Value.Clock;FStreamDebt:=Value.StreamDebt;
  FStreamAnchor:=Value.StreamAnchor;FHasStreamAnchor:=Value.HasStreamAnchor;
  for I:=0 to SpectatorCapacity-1 do begin
    Hide(I);S:=FSlots[I];S.Saved:=Value.Slots[I];
    if not S.Saved.Active or(S.Actor=nil)or not S.Saved.GroundReady then Continue;
    S.Root.Visible:=True;S.Detailed:=True;FPlacement.Add(S.Root);
    S.Root.Translation:=S.Saved.Position+Vector3(0,S.Saved.State.JumpHeight*Max(0.6,S.GaitScale),0);
    S.Root.Rotation:=Vector4(0,1,0,S.Saved.Yaw);
    if S.Saved.State.Gesture.WaitingPose=wpFlag then S.Animation.LocateFlag(FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),S.Saved.Position);
    S.Animation.Prepare(S.CurrentGesture,0,Abs(S.Saved.State.Speed),0,0,S.Saved.Phase,
      (S.Saved.Position-FViewport.Camera.Translation).Length,True);
    S.Animation.Apply;
  end;
end;
function TSpectators.Diagnostics:TJSONObject;
var Rows:TJSONArray;O:TJSONObject;I,N,Women,PreparedWomen:Integer;S:TSpectatorSlot;
begin
  N:=0;Women:=0;PreparedWomen:=0;Rows:=TJSONArray.Create;
  for I:=0 to FPrepared-1 do if(FSlots[I].Actor<>nil)and(FSlots[I].Profile.Body.Sex>=0.5)then Inc(PreparedWomen);
  for I:=0 to SpectatorCapacity-1 do begin S:=FSlots[I];if not S.Saved.Active then Continue;Inc(N);
    if S.Profile.Body.Sex>=0.5 then Inc(Women);
    O:=TJSONObject.Create(['slot',I,'site',S.Saved.Site,'member',S.Saved.Member,
      'ground_ready',S.Saved.GroundReady,'corridor_ready',S.Saved.CanRun,'action',SpectatorActionName(S.Saved.State.Action),
      'travel',S.Saved.State.Travel,'speed',S.Saved.State.Speed,'x',S.Saved.Position.X,'y',S.Saved.Position.Y,'z',S.Saved.Position.Z,
      'watch_id',IntToStr(S.Saved.State.WatchId),'body_yaw',S.Saved.Yaw,'look_yaw',S.Saved.State.Gesture.LookYaw,
      'left_lift',S.Saved.State.Gesture.StepLift[0],'right_lift',S.Saved.State.Gesture.StepLift[1],
      'left_yaw',S.Saved.State.Gesture.FootYaw[0],'right_yaw',S.Saved.State.Gesture.FootYaw[1],
      'clap',S.Saved.State.Gesture.Clap,'shirt_r',S.Profile.Colors[csJersey].X,
      'shirt_g',S.Profile.Colors[csJersey].Y,'shirt_b',S.Profile.Colors[csJersey].Z,
      'visible',S.Detailed,'shared_render',S.Actor<>nil,
      'role',PersonRoleName(S.Saved.State.Action),'waiting_pose',WaitingPoseName(S.Saved.State.Gesture.WaitingPose),
      'greeting',S.Saved.State.Gesture.Wave,'item_visible',S.Detailed and S.Animation.ItemVisible,
      'catalog_index',S.Profile.CatalogIndex,'name',S.Profile.Name,'sex',S.Profile.Body.Sex,
      'top',S.Profile.Outfit[0],'bottom',S.Profile.Outfit[1],'outer',S.Profile.Outfit[2]]);
    if S.Saved.State.Gesture.WaitingPose=wpFlag then S.Animation.DescribeFlag(O);
    Rows.Add(O);
  end;
  Result:=TJSONObject.Create(['prepared',FPrepared,'prepared_women',PreparedWomen,
    'population_batch',FPopulation<>nil,'prepared_poses',Int64(FPreparedPoses),
    'worker_jobs',Int64(FWorkerJobs),'base_pose_hits',Int64(FBaseHits),'site_count',Length(FSites),'active_count',N,'women',Women,'capacity',SpectatorCapacity]);Result.Add('people',Rows);
end;
end.

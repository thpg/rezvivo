unit GameSpectators;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,CastleVectors,CastleTransform,CastleViewport,
  GamePhysicalAgent,GamePath,GameRiderVisibility,GameAmbientPeopleProfile,
  CastleScene,CastleBoxes,GameSpectatorPoses,GameSpectatorBehavior,CharacterActors,CharacterCheer,AvatarGait,TripoRig,fpjson,GameRiderShaderWarmup;
type
  TSpectatorSaved=record
    Site,Member,GroundStage,FootGroundStage:Integer;
    HomePosition:TPathPosition;
    Home,Position,Forward:TVector3;
    Corridor:array[0..SpectatorCorridorSteps-1]of TVector3;
    Side,Yaw,Phase,Debt,RoadY,GroundX,GroundZ:Single;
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
    Job:TSpectatorPoseJob;
    function CurrentGesture:TCharacterCheer;
    procedure ApplyExpression(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure ModifyPose(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure ClearFacePose(Rig:TTripoRig;var Frame:TGaitFrame);
    destructor Destroy;override;
  end;
  TSpectators=class
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FAvatar:TPhysicalAgent;
    FSeed:Cardinal;
    FSlots:array[0..SpectatorCapacity-1]of TSpectatorSlot;
    FSites:TSpectatorSites;
    FPopulation:TSpectatorPopulation;
    FPlacement:TCastleTransform;
    FCaches:array[0..SpectatorCapacity-1] of TSpectatorPoseCache;
    FWorkers:array[0..1] of TSpectatorPoseWorker;
    FWorkerJobs,FPreparedPoses,FBaseHits:QWord;
    FWorkerLimit:Integer;
    FPrepared,FWarmIndex,FGroundCursor,FAnimationCursor:Integer;
    FClock,FStreamDebt:Single;
    FStreamAnchor:TVector3;
    FHasStreamAnchor:Boolean;
    FSun:TVector3;
    FHasSun:Boolean;
    FWarmup:TRiderShaderWarmup;
    procedure Hide(Index:Integer);
    procedure Stream;
    procedure PrepareGround(Index:Integer);
    procedure Place(Index:Integer;Dt:Single=0);

  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Avatar:TPhysicalAgent;Seed:Cardinal);
    destructor Destroy;override;
    procedure PrepareNext(const Definition:ICharacterDefinition;const Profile:TAmbientProfile);
    procedure InvalidateResources;
    function WarmResources:Boolean;
    procedure Reset(Avatar:TPhysicalAgent);
    procedure SetRenderEnabled(Enabled:Boolean);
    procedure Update(Dt:Single;Enabled:Boolean);
    procedure Animate(Dt:Single;Enabled:Boolean);
    procedure UpdateVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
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
  for A in FMembers do if A.Visible and A.Exists then A.Render(Params);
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

procedure TSpectatorSlot.ModifyPose(Rig:TTripoRig;var Frame:TGaitFrame);
begin
  PoseCharacterCheer(Rig,Frame,CurrentGesture);
  ApplyExpression(Rig,Frame);
end;

procedure TSpectatorSlot.ApplyExpression(Rig:TTripoRig;var Frame:TGaitFrame);
var C:TCharacterInstance;Intensity:Single;Gesture:TCharacterCheer;
begin
  Gesture:=Saved.State.Gesture;
  C:=Actor.ActiveEvaluation;
  if(C=nil)or(C.Face=nil)then Exit;
  Intensity:=EnsureRange(Max(Max(Gesture.Dance*0.55,Gesture.Wave),Max(Gesture.Lean,Gesture.Conversation*0.55)),0,1);
  { Reuse the existing face state in this evaluation, including replay.
    No extra animation pass or model rebuild for a cheering expression. }
  C.Face.SetExpression(Intensity>0.001,0.04*Intensity,0.23*Intensity,
    0.06*Intensity*Sin(Saved.State.Gesture.Phase*0.8));
end;
procedure TSpectatorSlot.ClearFacePose(Rig:TTripoRig;var Frame:TGaitFrame);
var C:TCharacterInstance;
begin
  C:=Actor.ActiveEvaluation;
  if(C<>nil)and(C.Face<>nil)then C.Face.SetExpression(False,0,0,0);
end;
destructor TSpectatorSlot.Destroy;
begin Job.Free;if Root<>Actor then Root.Free;Actor.Free;inherited end;
constructor TSpectators.Create(Owner:TComponent;Viewport:TCastleViewport;Avatar:TPhysicalAgent;Seed:Cardinal);
var I:Integer;
begin
  inherited Create;FOwner:=Owner;FViewport:=Viewport;FAvatar:=Avatar;FSeed:=Seed;
  FPlacement:=FViewport.Items;
  if GetEnvironmentVariable('REZVIVO_SPECTATOR_BATCH')<>'0' then begin
    FPopulation:=TSpectatorPopulation.Create(FOwner);
    FViewport.Items.Add(FPopulation);FPlacement:=FPopulation.Members;
  end;
  if SpectatorWorkersEnabled then
    FWorkerLimit:=Min(Length(FWorkers),Max(0,TThread.ProcessorCount-1));
  FWarmup:=TRiderShaderWarmup.Create;
  for I:=0 to SpectatorCapacity-1 do begin FSlots[I]:=TSpectatorSlot.Create;FSlots[I].Saved.Site:=-1 end;
end;
destructor TSpectators.Destroy;
var I:Integer;
begin
  for I:=0 to High(FWorkers) do FWorkers[I].Free;
  FWarmup.Free;
  for I:=0 to High(FSlots) do if FSlots[I]<>nil then begin Hide(I);FSlots[I].Free end;
  for I:=0 to High(FCaches) do FCaches[I].Free;
  FPopulation.Free;
  inherited;
end;
procedure TSpectators.PrepareNext(const Definition:ICharacterDefinition;const Profile:TAmbientProfile);
var S:TSpectatorSlot;C:TCharacterInstance;Palette:TAmbientProfile;Slot:TClothSlot;I:Integer;Cache:TSpectatorPoseCache;
begin
  if FPrepared>=SpectatorCapacity then Exit;
  S:=FSlots[FPrepared];
  if Definition<>nil then begin
    if S.Root=nil then begin
    { Reuse the prepared garment definition. Body variants are cached by
      that definition; no GLB read or model clone per spectator. }
    Palette:=SpectatorProfileFor(Profile,FSeed+Cardinal(FPrepared*7));S.Profile:=Palette;
    S.Actor:=Definition.Definition.Instantiate(FOwner,caWalking,Palette.Body);
    S.Actor.Collides:=False;S.Actor.Pickable:=False;
    if FPopulation<>nil then S.Root:=S.Actor
    else begin
      S.Root:=TCastleTransform.Create(FOwner);S.Root.Collides:=False;S.Root.Pickable:=False;
      S.Root.Add(S.Actor);
    end;
    C:=S.Actor.AcquireEvaluation;
    try
      S.GaitScale:=AvatarGaitScale(C.Rig);
      C.HairStyle:=Palette.Hair;C.SetHeadAppearance(Palette.Headwear,Palette.Beard,rmNone);
      C.SetHeadwearColor(Palette.Colors[csJersey]);
      for Slot:=Low(TClothSlot)to High(TClothSlot)do C.SetClothColor(Slot,Palette.Colors[Slot]);
      Cache:=nil;
      for I:=0 to FPrepared-1 do
        if (FCaches[I]<>nil) and (FSlots[I].Actor.PreparedProfile=S.Actor.PreparedProfile) then begin
          Cache:=FCaches[I];Break;
        end;
      if Cache=nil then begin Cache:=TSpectatorPoseCache.Create;FCaches[FPrepared]:=Cache end;
      S.Job:=TSpectatorPoseJob.Create(C.Rig,Cache);
      S.Actor.EndEvaluation;
    finally S.Actor.CancelEvaluation end;
    S.Actor.AnimateLocomotion(0,0,0,0,(FPrepared mod 11)*0.083,True);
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
      S.Saved.Home.Y:=FAvatar.State.WorldPosition.Y;
      S.Saved.Position:=S.Saved.Home;S.Saved.Forward:=FSites[I].Forward;
      S.Saved.State.Clock:=(J*0.713+I*0.37);
      S.Saved.Yaw:=ArcTan2(-S.Saved.Side*FSites[I].Forward.Z,S.Saved.Side*FSites[I].Forward.X);
      S.Saved.Debt:=0.2;S.Root.Visible:=False;
    end;
  end;
end;
procedure TSpectators.PrepareGround(Index:Integer);
var S:TSpectatorSlot;P,Q,Center,F:TVector3;Pos:TPathPosition;Y,Width:Single;K:Integer;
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
    if(Cardinal(S.Saved.Site*13+S.Saved.Member)+FSeed)mod 4<>0 then S.Saved.GroundStage:=-1;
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
  P:=Center+Vector3(-F.Z,0,F.X)*(S.Saved.Side*(Width*0.5+1.0+(S.Saved.Member mod 3)*0.16));
  if not FAvatar.State.GroundQuery(P.X,P.Z,Center.Y,Y)then Exit;
  P.Y:=Y;Q:=P;
  if(Abs(P.Y-Center.Y)>0.55)or(Abs(P.Y-S.Saved.Corridor[K-1].Y)>1.3)or
    FAvatar.State.ConstrainBodyMove(S.Saved.Corridor[K-1],Q)then begin S.Saved.GroundStage:=-1;Exit end;
  S.Saved.Corridor[K]:=P;Inc(S.Saved.GroundStage);S.Saved.RoadGroundReady:=False;
  S.Saved.CanRun:=S.Saved.GroundStage=SpectatorCorridorSteps;
end;
procedure TSpectators.Place(Index:Integer;Dt:Single);
var S:TSpectatorSlot;P,F:TVector3;K:Integer;T,Yaw,Delta:Single;
begin
  S:=FSlots[Index];P:=S.Saved.Home;
  if S.Saved.CanRun and(S.Saved.State.Travel>0)then begin
    T:=EnsureRange(S.Saved.State.Travel/SpectatorCorridorStep,0,SpectatorCorridorSteps-1.001);
    K:=Trunc(T);T:=Frac(T);P:=S.Saved.Corridor[K]*(1-T)+S.Saved.Corridor[K+1]*T;
    F:=S.Saved.Corridor[K+1]-S.Saved.Corridor[K];
    if S.Saved.State.Action=saReturn then F:=-F;
  end else F:=FAvatar.State.WorldPosition-P;
  F.Y:=0;
  if F.LengthSqr>0.1 then S.Saved.Forward:=F.Normalize;
  Yaw:=ArcTan2(S.Saved.Forward.X,S.Saved.Forward.Z);
  Delta:=Yaw-S.Saved.Yaw;while Delta>Pi do Delta:=Delta-2*Pi;while Delta< -Pi do Delta:=Delta+2*Pi;
  if Dt<=0 then S.Saved.Yaw:=Yaw
  else S.Saved.Yaw:=S.Saved.Yaw+EnsureRange(Delta,-2.5*Dt,2.5*Dt);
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
procedure TSpectators.Update(Dt:Single;Enabled:Boolean);
var I,J,K,Runner,Companion:Integer;S:TSpectatorSlot;D,Best,Side:Single;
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
    (FSlots[I].Saved.State.Action in[saRun,saReturn])then Runner:=I;
  for I:=0 to SpectatorCapacity-1 do begin
    S:=FSlots[I];if not S.Saved.Active or not S.Saved.GroundReady then Continue;
    D:=(FAvatar.State.WorldPosition-S.Saved.Position).Length;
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
      Abs(FAvatar.State.CurrentSpeed),CanRun,FSites[S.Saved.Site].Terminal,Companion>=0,
      SpectatorDances(FSeed+Cardinal(S.Saved.Site*13),(S.Saved.Member+S.Saved.Site) and 7,
        FSites[S.Saved.Site].Terminal));
    if Companion>=0 then begin
      ToFriend:=FSlots[Companion].Saved.Home-S.Saved.Home;
      Right:=Vector3(Cos(S.Saved.Yaw),0,-Sin(S.Saved.Yaw));
      S.Saved.State.Gesture.ConversationSide:=Sign(TVector3.DotProduct(ToFriend,Right));
    end;
    if S.Saved.State.Action in[saRun,saReturn]then Runner:=I;
    S.Saved.Debt:=Min(0.3,S.Saved.Debt+Dt);Place(I,Dt);
  end;
end;
procedure TSpectators.Animate(Dt:Single;Enabled:Boolean);
const MaxJobs=3;
var K,I,N,Count,Sent,JobCount:Integer;S:TSpectatorSlot;Distance,Interval,Speed,Blend:Single;
  Slots:array[0..MaxJobs-1] of TSpectatorSlot;
  Prepare:array[0..MaxJobs-1] of Boolean;
  Jobs:array[0..MaxJobs-1] of TSpectatorPoseJob;
  Gesture:Boolean;Prepared:TCharacterGaitModifier;
begin
  if not Enabled or (Dt<=0) then Exit;
  Count:=0;JobCount:=0;
  for K:=0 to SpectatorCapacity-1 do begin
    I:=FAnimationCursor;FAnimationCursor:=(FAnimationCursor+1) mod SpectatorCapacity;S:=FSlots[I];
    if not S.Saved.Active or not S.Saved.GroundReady or not S.Detailed then Continue;
    Distance:=(S.Saved.Position-FViewport.Camera.Translation).Length;
    Gesture:=((Distance<65) and (S.Saved.State.Gesture.Wave+S.Saved.State.Gesture.Lean+
      S.Saved.State.Gesture.Conversation+S.Saved.State.Gesture.Dance>0.001)) or ((Distance<25) and (S.Saved.State.Speed=0));
    if (Distance<35) or Gesture or (S.Saved.State.Speed<>0) then Interval:=0.05 else Interval:=0.25;
    if S.Saved.Debt<Interval then Continue;
    Slots[Count]:=S;
    Speed:=Abs(S.Saved.State.Speed);
    Blend:=EnsureRange((Speed/Max(0.1,S.GaitScale)-2)/1.1,0,1);
    Blend:=Blend*Blend*(3-2*Blend);
    S.Job.Phase:=AdvanceGaitPhase(S.Saved.Phase,S.Saved.Debt,Speed,S.GaitScale,Blend);
    S.Job.Speed:=Min(Speed,8);
    Blend:=EnsureRange((S.Job.Speed/Max(0.1,S.GaitScale)-2)/1.1,0,1);
    S.Job.Blend:=Blend*Blend*(3-2*Blend);
    S.Job.HasGesture:=Gesture;
    Prepare[Count]:=Gesture or S.Actor.Simulation.Face.OverrideExpression or (S.Actor.LastCameraDistance<36);
    if Prepare[Count] then begin
      S.Job.Gesture:=S.CurrentGesture;Jobs[JobCount]:=S.Job;Inc(JobCount);
    end;
    Inc(Count);if Count=MaxJobs then Break;
  end;
  { One job stays on the caller. Joined workers share only the fitted base
    cache. They receive neither mutable actors nor render/physics callbacks. }
  Sent:=0;
  try
    while (Sent<JobCount-1) and (Sent<FWorkerLimit) do begin
      if FWorkers[Sent]=nil then FWorkers[Sent]:=TSpectatorPoseWorker.Create;
      FWorkers[Sent].Submit(Jobs[Sent]);Inc(Sent);Inc(FWorkerJobs);
    end;
    for I:=Sent to JobCount-1 do Jobs[I].Calculate;
  finally
    { Always join both workers if either one failed. }
    try if Sent>0 then FWorkers[0].Collect
    finally if Sent>1 then FWorkers[1].Collect end;
  end;
  for N:=0 to Count-1 do begin
    S:=Slots[N];Prepared:=nil;
    if Prepare[N] then begin
      Prepared:=@S.Job.Apply;Inc(FPreparedPoses);if S.Job.CacheHit then Inc(FBaseHits);
    end;
    if S.Job.HasGesture then S.Actor.GaitModifier:=@S.ApplyExpression
    else if S.Actor.Simulation.Face.OverrideExpression then S.Actor.GaitModifier:=@S.ClearFacePose
    else S.Actor.GaitModifier:=nil;
    if FHasSun then S.Actor.SetWorldSunDirection(FSun);
    try
      S.Actor.AnimateLocomotion(Min(S.Saved.Debt,0.1),Abs(S.Saved.State.Speed),0,0,S.Job.Phase,True,Prepared);
    finally
      { Subsequent replay, evaluator restoration or GPU fallback may request
        a fresh complete pose outside this prepared batch. }
      if S.Job.HasGesture then S.Actor.GaitModifier:=@S.ModifyPose;
    end;
    S.Saved.Phase:=S.Actor.Simulation.GaitPhase;S.Saved.Debt:=0;
  end;
end;
procedure TSpectators.UpdateVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
const CrowdOrder:array[0..7] of Integer=(0,2,1,3,3,0,2,1);
var I,Quality,Rank:Integer;S:TSpectatorSlot;
begin
  Quality:=GetRenderComplexity(rdRider)+1;
  for I:=0 to SpectatorCapacity-1 do begin
    S:=FSlots[I];if S.Root=nil then Continue;
    { Stable across replay and camera motion. Interleave both sides of the
      road while reducing the number of full character packets and casters. }
    Rank:=CrowdOrder[(S.Saved.Member+S.Saved.Site) and 7];
    S.Detailed:=Enabled and S.Saved.Active and S.Saved.GroundReady and
      (Rank<Quality) and Context.Visible(S.Saved.Position,2.1);
    S.Root.Visible:=S.Detailed;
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
    S.Actor.GaitModifier:=@S.ModifyPose;
    S.Actor.AnimateLocomotion(0,Abs(S.Saved.State.Speed),0,0,S.Saved.Phase,True);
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
      'visible',S.Detailed,'shared_render',S.Actor<>nil,
      'catalog_index',S.Profile.CatalogIndex,'name',S.Profile.Name,'sex',S.Profile.Body.Sex,
      'top',S.Profile.Outfit[0],'bottom',S.Profile.Outfit[1],'outer',S.Profile.Outfit[2]]);Rows.Add(O);
  end;
  Result:=TJSONObject.Create(['prepared',FPrepared,'prepared_women',PreparedWomen,
    'population_batch',FPopulation<>nil,'prepared_poses',Int64(FPreparedPoses),
    'worker_jobs',Int64(FWorkerJobs),'base_pose_hits',Int64(FBaseHits),'site_count',Length(FSites),'active_count',N,'women',Women,'capacity',SpectatorCapacity]);Result.Add('people',Rows);
end;
end.

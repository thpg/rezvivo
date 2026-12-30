unit GameSpectators;
{$mode objfpc}{$H+}
interface
uses GameLocalLightShadows, Classes,SysUtils,CastleVectors,CastleTransform,CastleViewport,
  RiderFrameWorkers,GamePhysicalAgent,GamePath,GameRiderVisibility,GameCameraRiderClearance,GameCameraDetails,GameAmbientPeopleProfile,
  CastleScene,CastleBoxes,GamePedestrianAnimation,GameSpectatorBehavior,CharacterActors,CharacterCheer,RiderPosePreparation,AvatarGait,TripoRig,fpjson,GameRiderShaderWarmup;
type
  TSpectatorSaved=record
    Site,Member,GroundStage,FootGroundStage,SupportChecks:Integer;
    LowCandidate:TRestPosture;
    RestTrial:Integer;
    PoseRemainder:Single;
    HomePosition:TPathPosition;
    Home,ReservedHome,Position,Forward,WatchPosition:TVector3;
    HomeFacing:TVector2;
    Corridor:array[0..SpectatorCorridorSteps-1]of TVector3;
    Side,Yaw,HomeYaw,Phase,Debt,RoadY,GroundX,GroundZ:Single;
    Active,GroundReady,CanRun,RoadGroundReady:Boolean;
    State:TSpectatorState;
  end;
  TSpectatorReplay=record
    Clock,StreamDebt:Single;
    GroundCursor,AnimationCursor:Integer;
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
    Detailed,FarBody:Boolean;
    Profile:TAmbientProfile;
    GaitScale:Single;
    Animation:TPedestrianAnimator;
    function CurrentGesture:TCharacterCheer;
    function InGroup(Quality:Integer):Boolean;inline;
    function EyeHeight:Single;inline;
    destructor Destroy;override;
  end;
  TSpectators=class
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FAvatar:TPhysicalAgent;
    FSeed:Cardinal;
    FVergeSurface:TSpectatorSurfaceQuery;
    FSlots,FOffSeason:array[0..SpectatorCapacity-1]of TSpectatorSlot;
    FOtherPrepared:Boolean;
    FSites:TSpectatorSites;
    FPopulation:TSpectatorPopulation;
    FPlacement:TCastleTransform;
    FModels:TPedestrianModels;
    FAnimationSlots:array[0..MaxSpectatorPoseJobs-1] of TSpectatorSlot;
    FAnimationCount:Integer;
    FWorkerJobs,FPreparedPoses,FBaseHits:QWord;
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
    function PrepareSlot(S:TSpectatorSlot;const Definition:ICharacterDefinition;
      const Profile:TAmbientProfile):Boolean;
    procedure Hide(Index:Integer);
    procedure Stream;
    procedure PrepareGround(Index:Integer);
    procedure SetHome(S:TSpectatorSlot;AlongOffset:Single;Back:Single=0);
    procedure NextRestSite(Index:Integer);
    procedure Place(Index:Integer;Dt:Single=0;Forecast:Single=0);

  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Avatar:TPhysicalAgent;Seed:Cardinal;Models:TPedestrianModels);
    destructor Destroy;override;
    procedure PrepareNext(const Definition,Other:ICharacterDefinition;
      const Profile,OtherProfile:TAmbientProfile);
    function SelectOutfits(Winter:Boolean):Boolean;
    procedure InvalidateResources;
    function WarmResources:Boolean;
    property VergeSurface:TSpectatorSurfaceQuery read FVergeSurface write FVergeSurface;
    procedure Reset(Avatar:TPhysicalAgent);
    procedure SetRenderEnabled(Enabled:Boolean);
    procedure Update(Dt:Single;Enabled:Boolean;const Passers:TSpectatorPassers);
    procedure BeginAnimation(Dt:Single;Enabled:Boolean);
    procedure Animate(Dt:Single;Enabled:Boolean);
    procedure OfferCameraPeople(var Lens:TPeopleLensPath);
    procedure OfferCameraDetails(var Search:TDetailSearch);
    procedure BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
    procedure ApplyVisibility;
    procedure AppendShadowCasters(List:TCastleTransformList);
    procedure OfferLocalShadows(Shadows:TLocalLightShadows);
    procedure SetSun(const Sun:TVector3);
    function CaptureReplay:TSpectatorReplay;
    procedure RestoreReplay(const Value:TSpectatorReplay);
    function Diagnostics:TJSONObject;
    property PreparedCount:Integer read FPrepared;
  end;
implementation
uses Math,RiderTripo,RiderHeadAppearance,CharacterArchetypes,RenderComplexity,Osm3dSceneLighting;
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

function TSpectatorSlot.InGroup(Quality:Integer):Boolean;
begin
  Result:=(Root<>nil) and Saved.Active and Saved.GroundReady and
    SpectatorSelected(Saved.Site,Saved.Member,Quality);
end;

function TSpectatorSlot.EyeHeight:Single;
begin
  Result:=(1.56-0.51*Saved.State.Gesture.Squat-0.27*Saved.State.Gesture.Seat)*GaitScale;
end;

function TSpectatorSlot.CurrentGesture:TCharacterCheer;
begin
  Result:=Saved.State.Gesture;
  OrientSpectatorGround(Result,Saved.State.Travel,Saved.Yaw,Saved.GroundX,Saved.GroundZ);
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
  for I:=0 to SpectatorCapacity-1 do begin
    FSlots[I]:=TSpectatorSlot.Create;FSlots[I].Saved.Site:=-1;
    FOffSeason[I]:=TSpectatorSlot.Create;FOffSeason[I].Saved.Site:=-1;
  end;
end;
destructor TSpectators.Destroy;
var I:Integer;
begin
  FWarmup.Free;
  for I:=0 to High(FSlots) do begin
    if FSlots[I]<>nil then begin Hide(I);FSlots[I].Free end;
    FOffSeason[I].Free;
  end;
  FPopulation.Free;
  inherited;
end;
function TSpectators.PrepareSlot(S:TSpectatorSlot;const Definition:ICharacterDefinition;
  const Profile:TAmbientProfile):Boolean;
var C:TCharacterInstance;Palette:TAmbientProfile;Slot:TClothSlot;
begin
  Result:=False;
  if Definition<>nil then begin
    if S.Root=nil then begin
    { Reuse the prepared garment definition. Body variants are cached by
      that definition; no GLB read or model clone per spectator. }
    Palette:=SpectatorProfileFor(Profile,FSeed,FPrepared);S.Profile:=Palette;
    S.Actor:=FModels.NewActor(FOwner,Definition,Palette);
    if FPopulation<>nil then S.Root:=S.Actor
    else begin
      S.Root:=TCastleTransform.Create(FOwner);S.Root.Collides:=False;S.Root.Pickable:=False;
      S.Root.Add(S.Actor);
    end;
    C:=S.Actor.AcquireEvaluation;
    try
      ApplyAmbientPortrait(C,Palette);
      if Palette.Outfit[4]='beanie' then
        case FPrepared mod 3 of
          0:C.SetHeadwearColor(Palette.Colors[csJersey]*0.5);
          1:C.SetHeadwearColor(Vector3(0.46,0.405,0.325));
          else C.SetHeadwearColor(Palette.Colors[csShorts]*0.68+Palette.Colors[csJersey]*0.24);
        end
      else C.SetHeadwearColor(Palette.Colors[csJersey]);
      for Slot:=Low(TClothSlot)to High(TClothSlot)do C.SetClothColor(Slot,Palette.Colors[Slot]);
      S.Animation:=TPedestrianAnimator.Create(S.Actor,C,FModels,Palette);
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
  Result:=True;
end;
procedure TSpectators.PrepareNext(const Definition,Other:ICharacterDefinition;
  const Profile,OtherProfile:TAmbientProfile);
begin
  if FPrepared>=SpectatorCapacity then Exit;
  if not FOtherPrepared then begin
    FOtherPrepared:=PrepareSlot(FOffSeason[FPrepared],Other,OtherProfile);
    Exit;
  end;
  if not PrepareSlot(FSlots[FPrepared],Definition,Profile) then Exit;
  FOtherPrepared:=False;Inc(FPrepared);
  if FPrepared>=SpectatorCapacity then begin FWarmIndex:=2*FPrepared;FWarmup.Finish end;
end;
procedure TSpectators.InvalidateResources;
begin FWarmIndex:=0;FWarmup.Finish end;
function TSpectators.WarmResources:Boolean;
var S:TSpectatorSlot;
begin
  Result:=False;if FPrepared<SpectatorCapacity then Exit;
  if FWarmIndex>=2*FPrepared then Exit(True);
  if Odd(FWarmIndex) then S:=FOffSeason[FWarmIndex div 2] else S:=FSlots[FWarmIndex div 2];
  if(S.Actor=nil)or FWarmup.Step(FViewport,S.Root,S.Root,
    S.Actor.ReadEvaluation.Scene,S.Actor)then Inc(FWarmIndex);
  Result:=FWarmIndex>=2*FPrepared;
  if Result then FWarmup.Finish;
end;
function TSpectators.SelectOutfits(Winter:Boolean):Boolean;
var I:Integer;S,Next:TSpectatorSlot;P:TVector3;
begin
  Result:=False;if FPrepared<SpectatorCapacity then Exit;
  Result:=True;
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];Next:=FOffSeason[I];
    if (Next.Actor=nil) or (S.Actor=nil) then Continue;
    if S.Profile.Winter=Winter then begin
      if Next.Animation.PosePending then Next.Animation.Invalidate;
      Continue;
    end;
    if S.Saved.Active and S.Saved.GroundReady and S.Detailed then begin
      P:=S.Saved.Position;
      if FHasSun then Next.Actor.SetWorldSunDirection(FSun);
      if S.Saved.State.Gesture.WaitingPose=wpFlag then
        Next.Animation.LocateFlag(FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),P);
      if not Next.Animation.OutfitPoseReady(S.CurrentGesture,Abs(S.Saved.State.Speed),0,0,
        S.Saved.Phase,(P-FViewport.Camera.Translation).Length) then begin Result:=False;Continue end;
    end;
    Next.Saved:=S.Saved;Next.Detailed:=S.Detailed;Next.FarBody:=S.FarBody;
    Next.Root.Exists:=S.Root.Exists;Next.Root.Visible:=S.Root.Visible;
    if S.Saved.Active and S.Saved.GroundReady then begin
      FPlacement.Remove(S.Root);
      P:=S.Saved.Position;P.Y:=P.Y+S.Saved.State.JumpHeight*Max(0.6,Next.GaitScale);
      Next.Animation.Place(Next.Root,Next.Root,P,S.Saved.Yaw,Abs(S.Saved.State.Speed)<=0.12);
      FPlacement.Add(Next.Root);
    end;
    S.Animation.Reset;S.Saved.Active:=False;
    FSlots[I]:=Next;FOffSeason[I]:=S;
  end;
end;
procedure TSpectators.Hide(Index:Integer);
var S:TSpectatorSlot;
begin
  S:=FSlots[Index];if S.Root<>nil then begin FPlacement.Remove(S.Root);S.Root.Visible:=False end;
  if S.Animation<>nil then S.Animation.Reset;
  S.Saved.Active:=False;S.Saved.Site:=-1;S.Saved.GroundReady:=False;S.Detailed:=False;S.FarBody:=False;
end;
procedure TSpectators.Reset(Avatar:TPhysicalAgent);
var I:Integer;
begin
  for I:=0 to SpectatorCapacity-1 do Hide(I);
  FAvatar:=Avatar;FClock:=0;FStreamDebt:=0;FHasStreamAnchor:=False;FSites:=nil;
  FGroundCursor:=0;FAnimationCursor:=0;FAnimationCount:=0;
  if(Avatar<>nil)and not Avatar.State.FreeTravel then FSites:=BuildSpectatorSites(Avatar.Path,FSeed);
end;
procedure TSpectators.SetHome(S:TSpectatorSlot;AlongOffset,Back:Single);
var F:TVector3;
begin
  with S.Saved do begin
    Home:=SpectatorHome(FAvatar.Path,FSites[Site],Member,HomePosition,Side,AlongOffset);
    F:=FAvatar.Path.FollowDirectionXZ(HomePosition);
    Home:=Home+Vector3(-F.Z,0,F.X)*(Side*Back);
    Home.Y:=FAvatar.State.WorldPosition.Y;
    if RestTrial=0 then ReservedHome:=Home;
    Position:=Home;Forward:=F;
    HomeYaw:=ArcTan2(Side*F.Z,-Side*F.X)+Side*(0.35-0.12*((Site*3+Member*5) mod 7));
    Yaw:=HomeYaw;
    HomeFacing:=Vector2(Sin(Yaw),Cos(Yaw));
    GroundStage:=0;FootGroundStage:=0;RoadGroundReady:=False;
    GroundX:=0;GroundZ:=0;
    if LowCandidate=rpStanding then SupportChecks:=2 else SupportChecks:=6;
  end;
end;

procedure TSpectators.NextRestSite(Index:Integer);
const
  Along:array[1..8] of Single=(1.95,-1.95,0.0,3.55,-3.55,5.25,-5.25,6.60);
  Back:array[1..8] of Single=(0,0,1.65,2.80,2.80,1.5,1.5,0);
var S:TSpectatorSlot;J:Integer;Clear:Boolean;
begin
  { Before the first presentation, try the same side of the road a little
    further along. Never relocate a visible spectator or block a neighbour. }
  S:=FSlots[Index];
  while S.Saved.RestTrial<High(Along) do begin
    Inc(S.Saved.RestTrial);
    SetHome(S,Along[S.Saved.RestTrial],Back[S.Saved.RestTrial]);
    Clear:=DistanceXZSquared(S.Saved.Home,FSites[S.Saved.Site].Center)<Sqr(19);
    for J:=0 to High(FSlots) do
      if (J<>Index) and FSlots[J].Saved.Active and
         ((DistanceXZSquared(S.Saved.Home,FSlots[J].Saved.Home)<Sqr(1.11)) or
          { A neighbour still trying out low seats may return to the
            original spot. Keep it free until their first presentation. }
          ((FSlots[J].Saved.RestTrial>0) and not FSlots[J].Saved.GroundReady and
           (DistanceXZSquared(S.Saved.Home,FSlots[J].Saved.ReservedHome)<Sqr(1.11)))) then begin
        Clear:=False;Break;
      end;
    if Clear then Exit;
  end;
  if S.Saved.LowCandidate<>rpStanding then begin
    S.Saved.LowCandidate:=rpStanding;
    S.Saved.RestTrial:=0;
    SetHome(S,0);
  end else begin
    { Keep the hidden slot reserved until this site leaves the stream.
      Do not retry every frame at a junction with no safe strip. }
    S.Saved.GroundStage:=-1;
    S.Saved.FootGroundStage:=S.Saved.SupportChecks;
  end;
end;

function CanFoldLegs(const Profile:TAmbientProfile):Boolean;
begin
  Result:=((Profile.Outfit[1]='jeans') or (Profile.Outfit[1]='trousers') or
           (Profile.Outfit[1]='shorts')) and (Profile.Outfit[2]='');
end;

procedure TSpectators.Stream;
var I,J,K,FreeSlot:Integer;
  {$ifdef ANDROID}Quality:Integer;{$endif}D:Single;S:TSpectatorSlot;Taken,Woman:Boolean;
  Candidate:TRestPosture;
  NewRest:array[0..7] of Integer;
  RestCount:Integer;
  function LowPoseFits(Index:Integer):Boolean;
  begin
    Result:=CanFoldLegs(FSlots[Index].Profile) and
      ((FOffSeason[Index].Actor=nil) or CanFoldLegs(FOffSeason[Index].Profile));
  end;
  procedure ClearRestView(Index:Integer);
  const
    Shift:array[0..10] of Single=(0,0.65,-0.65,1.30,-1.30,2.4,-2.4,3.8,-3.8,5.1,-5.1);
    Depth:array[0..2] of Single=(0,0.61,-0.54);
    Approach:array[0..3] of Single=(4.5,8,12.5,17.0);
  var Slot,Neighbor:TSpectatorSlot;
      Views:array[0..High(Approach)] of TVector3;
      H,L,A,B:Integer;
      Road,Normal,Ray,Offset:TVector3;
      SampleAt:TPathPosition;
      Best,Cost,BestShift,BestDepth,Dist,R,Along,CrossGap,Back:Single;
  begin
    Slot:=FSlots[Index];
    { A low spectator may be physically clear and still disappear behind a
      nearer standing person from every rider view. Score a few sight lines
      once, before sampling the ground or publishing the first body pose. }
    with FSites[Slot.Saved.Site] do begin
      if Count<2 then Exit;
      for H:=0 to High(Approach) do begin
        SampleAt:=FSites[Slot.Saved.Site].Position;
        FAvatar.Path.AdvanceFollow(SampleAt,-Min(Approach[H],Distance));
        Road:=FAvatar.Path.RoadCenterAt(SampleAt);
        Ray:=FAvatar.Path.FollowDirectionXZ(SampleAt);
        Normal:=Vector3(-Ray.Z,0,Ray.X);
        Views[H]:=Road+Normal*(0.14*Width)-Ray*Max(0.0,Approach[H]-Distance);
      end;
    end;
    Best:=1.0e6;BestShift:=0;BestDepth:=0;
    for A:=0 to High(Shift) do for B:=0 to High(Depth) do begin
      Back:=Depth[B];
      if SpectatorShoulderOffset(FSites[Slot.Saved.Site],Slot.Saved.Member)+Back<
        0.96*Max(1.0,Slot.GaitScale) then Continue;
      Cost:=0.22*Abs(Shift[A])+0.41*Abs(Back);
      if Cost>=Best then Continue;
      SetHome(Slot,Shift[A],Back);
      if DistanceXZSquared(Slot.Saved.Home,FSites[Slot.Saved.Site].Center)>Sqr(17) then Continue;
      for L:=0 to High(FSlots) do begin
        Neighbor:=FSlots[L];
        if (L=Index) or not Neighbor.Saved.Active or
           (Neighbor.Saved.Site<>Slot.Saved.Site) or (Neighbor.Saved.Side<>Slot.Saved.Side) then Continue;
        Dist:=DistanceXZSquared(Slot.Saved.Home,Neighbor.Saved.Home);
        if Dist<Sqr(1.09) then begin Cost:=1.0e7;Break end;
        for H:=0 to High(Views) do begin
          Ray:=Slot.Saved.Home-Views[H];
          Offset:=Neighbor.Saved.Home-Views[H];
          R:=Max(0.001,Sqr(Ray.X)+Sqr(Ray.Z));
          Along:=(Offset.X*Ray.X+Offset.Z*Ray.Z)/R;
          if (Along<0.08) or (Along>1.55) then Continue;
          CrossGap:=Abs(Offset.X*Ray.Z-Offset.Z*Ray.X)/Sqrt(R);
          Cost:=Cost+Sqr(Max(0.0,0.34+0.38*Along-CrossGap))*IfThen(Along<1,5.0,1.8);
        end;
        if Cost>=Best then Break;
      end;
      if Cost<Best then begin Best:=Cost;BestShift:=Shift[A];BestDepth:=Back end;
    end;
    SetHome(Slot,BestShift,BestDepth);
  end;
begin
  {$ifdef ANDROID}Quality:=GetRenderComplexity(rdRider)+1;{$endif}
  for I:=0 to SpectatorCapacity-1 do begin
    S:=FSlots[I];if not S.Saved.Active then Continue;
    {$ifdef ANDROID}
    if not SpectatorSelected(S.Saved.Site,S.Saved.Member,Quality) then begin
      Hide(I);Continue
    end;
    {$endif}
    if DistanceXZSquared(S.Saved.Home,FAvatar.State.WorldPosition)>Sqr(240)then Hide(I);
  end;
  for I:=0 to High(FSites)do begin
    D:=DistanceXZSquared(FSites[I].Center,FAvatar.State.WorldPosition);
    if D>Sqr(170)then Continue;
    RestCount:=0;
    for J:=0 to FSites[I].Count-1 do begin
      {$ifdef ANDROID}
      { Hidden group members must not displace a visible group ahead. }
      if not SpectatorSelected(I,J,Quality) then Continue;
      {$endif}
      { Alternating road sides must not segregate the two sexes. WMMW gives
        equal numbers on each shoulder as well as in the whole start group. }
      Taken:=False;FreeSlot:=-1;Woman:=((I+J)mod 4)in[0,3];
      Candidate:=SpectatorRestPosture(FSeed+Cardinal(I*13+J),FSites[I].Terminal);
      if (Candidate=rpSeated) and (WorldSnowCover>0.18) then Candidate:=rpStanding;
      for K:=0 to SpectatorCapacity-1 do begin
        S:=FSlots[K];
        if S.Saved.Active then begin
          if(S.Saved.Site=I)and(S.Saved.Member=J)then Taken:=True;
        end else if (S.Actor<>nil) and ((S.Profile.Body.Sex>=0.5)=Woman) then
          if (FreeSlot<0) or ((Candidate<>rpStanding) and
             not LowPoseFits(FreeSlot) and LowPoseFits(K)) then FreeSlot:=K;
      end;
      if Taken or(FreeSlot<0)then Continue;
      S:=FSlots[FreeSlot];S.Saved:=Default(TSpectatorSaved);
      S.Saved.Active:=True;S.Saved.Site:=I;S.Saved.Member:=J;
      if (Candidate<>rpStanding) and LowPoseFits(FreeSlot) then S.Saved.LowCandidate:=Candidate;
      SetHome(S,0);
      if (S.Saved.LowCandidate<>rpStanding) and (RestCount<Length(NewRest)) then begin
        NewRest[RestCount]:=FreeSlot;Inc(RestCount);
      end;
      S.Saved.WatchPosition:=FAvatar.State.WorldPosition;
      S.Saved.State.Clock:=(J*0.713+I*0.37);
      S.Saved.State.Gesture:=WaitingGesture(FSeed+Cardinal(I*13+J),S.Saved.State.Clock);
      S.Saved.Debt:=0.2;S.Root.Visible:=False;
    end;
    for K:=0 to RestCount-1 do ClearRestView(NewRest[K]);
  end;
end;
procedure TSpectators.PrepareGround(Index:Integer);
var S:TSpectatorSlot;P,Q,Center,F:TVector3;Pos:TPathPosition;Y,Width,D,T:Single;K,J:Integer;Other,Along:TVector3;
  Available:Boolean;
  function Probe(const At:TVector3;Reference:Single):Boolean;
  begin
    if Assigned(FVergeSurface) then
      Result:=FVergeSurface(At.X,At.Z,Reference,S.Saved.LowCandidate=rpStanding,Y,Available)
    else begin
      Result:=FAvatar.State.GroundQuery(At.X,At.Z,Reference,Y);
      Available:=Result;
    end;
  end;
  procedure PublishHome;
  begin
    S.Saved.GroundReady:=True;
    S.Root.Translation:=S.Saved.Home;S.Root.Visible:=True;S.Detailed:=True;FPlacement.Add(S.Root);
    Place(Index);
  end;
begin
  S:=FSlots[Index];if not S.Saved.Active or
    ((S.Saved.GroundStage<0)and(S.Saved.FootGroundStage>=S.Saved.SupportChecks))then Exit;
  if not Assigned(FAvatar.State.GroundQuery)then Exit;
  if S.Saved.GroundStage=0 then begin
    P:=S.Saved.Home;
    if FAvatar.Path.WalledVergeAt(S.Saved.HomePosition) then begin NextRestSite(Index);Exit end;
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
    if not Probe(P,Center.Y) then begin
      if Available then NextRestSite(Index);
      Exit;
    end;
    P.Y:=Y;Q:=P;
    if (Abs(Y-Center.Y)>0.7) or FAvatar.State.ConstrainBodyMove(Center,Q) then begin
      NextRestSite(Index);
      Exit;
    end;
    { Reject the carriageway under either foot, including on an adjacent
      one-way branch of a split road. Only the initial placement pays this. }
    if (S.Saved.LowCandidate=rpStanding) and Assigned(FVergeSurface) then begin
      F:=Vector3(Cos(S.Saved.HomeYaw),0,-Sin(S.Saved.HomeYaw));
      for J:=-1 to 1 do if J<>0 then begin
        Q:=P+F*(J*0.30);
        if not Probe(Q,P.Y) or (Abs(Y-P.Y)>0.21) then begin
          NextRestSite(Index);Exit;
        end;
      end;
    end;
    S.Saved.Home:=P;S.Saved.Position:=P;S.Saved.Corridor[0]:=P;
    S.Saved.GroundStage:=1;S.Saved.RoadGroundReady:=False;
    if S.Saved.LowCandidate<>rpStanding then Exit;
    PublishHome;
    { Only a small subset attempts a run. The corridor is probed once,
      asynchronously, with fixed positions. Standing people do no queries. }
    if ((Cardinal(S.Saved.Site*13+S.Saved.Member)+FSeed)mod 4<>0) and
      (S.Saved.Member<>FSites[S.Saved.Site].Count-1) then S.Saved.GroundStage:=-1;
    { An open route's finish must not run over the follower's implicit
      closing segment back to the start. }
    if FSites[S.Saved.Site].Terminal and(FSites[S.Saved.Site].Distance>20)then S.Saved.GroundStage:=-1;
    Exit;
  end;
  { Two samples for all feet. Only low poses need the four extra contacts.
    Check them once in the same round-robin budget as the corridor. }
  if S.Saved.FootGroundStage<S.Saved.SupportChecks then begin
    P:=S.Saved.Home;K:=S.Saved.FootGroundStage;
    case K of
      0:P.X:=P.X+0.35;
      1:P.Z:=P.Z+0.35;
      2..5:begin
        F:=Vector3(Sin(S.Saved.HomeYaw),0,Cos(S.Saved.HomeYaw));
        D:=Max(0.8,S.GaitScale);
        case K of
          2:P:=P-F*(0.54*D);
          3:P:=P+F*(0.53*D);
          4:P:=P+Vector3(F.Z,0,-F.X)*(0.33*D);
          5:P:=P-Vector3(F.Z,0,-F.X)*(0.33*D);
        end;
        P.Y:=P.Y+(P.X-S.Saved.Home.X)*S.Saved.GroundX+(P.Z-S.Saved.Home.Z)*S.Saved.GroundZ;
      end;
    end;
    if not Probe(P,P.Y) then begin
      if S.Saved.LowCandidate<>rpStanding then NextRestSite(Index)
      else Inc(S.Saved.FootGroundStage);
      Exit;
    end;
    if K<2 then begin
      if Abs(Y-P.Y)<0.18 then begin
        if K=0 then S.Saved.GroundX:=(Y-P.Y)/0.35
        else S.Saved.GroundZ:=(Y-P.Y)/0.35;
      end else if S.Saved.LowCandidate<>rpStanding then begin NextRestSite(Index);Exit end;
      if (K=1) and (S.Saved.LowCandidate<>rpStanding) and
        ((Sqr(S.Saved.GroundX)+Sqr(S.Saved.GroundZ)>Sqr(0.115)) or
        (SpectatorShoulderOffset(FSites[S.Saved.Site],S.Saved.Member)<0.76*Max(1.0,S.GaitScale))) then begin
        NextRestSite(Index);Exit;
      end;
    end else begin
      Q:=P;Q.Y:=Y;
      if (Abs(Y-P.Y)>0.038) or FAvatar.State.ConstrainBodyMove(S.Saved.Home,Q) then begin
        NextRestSite(Index);Exit;
      end;
      if K=5 then begin
        StartSpectatorRest(S.Saved.State,S.Saved.LowCandidate);
        S.Saved.GroundStage:=-1;
        PublishHome;
      end;
    end;
    Inc(S.Saved.FootGroundStage);
    Exit;
  end;
  K:=S.Saved.GroundStage;if(K<0)or(K>=SpectatorCorridorSteps)then Exit;
  Pos:=S.Saved.HomePosition;FAvatar.Path.AdvanceFollow(Pos,K*SpectatorCorridorStep);
  if FAvatar.Path.WalledVergeAt(Pos) then begin S.Saved.GroundStage:=-1;Exit end;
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
  Along:=P-S.Saved.Corridor[K-1];Along.Y:=0;
  if (TVector3.DotProduct(Along,F)<=0) or
    ((K>1) and (TVector3.DotProduct(Along,S.Saved.Corridor[K-1]-S.Saved.Corridor[K-2])<=0)) or
    (Abs(P.Y-Center.Y)>0.55)or(Abs(P.Y-S.Saved.Corridor[K-1].Y)>1.3)or
    FAvatar.State.ConstrainBodyMove(S.Saved.Corridor[K-1],Q)or
    not SpectatorCorridorClear(S.Saved.Corridor[K-1],P,FVergeSurface)then begin S.Saved.GroundStage:=-1;Exit end;
  D:=Along.LengthSqr;
  for J:=0 to High(FSlots) do begin
    if (J=Index) or not FSlots[J].Saved.Active or (FSlots[J].Saved.Site<>S.Saved.Site) or
      (FSlots[J].Saved.Side<>S.Saved.Side) then Continue;
    Other:=FSlots[J].Saved.Home-S.Saved.Corridor[K-1];
    Other.Y:=0;T:=EnsureRange(TVector3.DotProduct(Other,Along)/D,0,1);
    if (Other-Along*T).LengthSqr<Sqr(0.72) then begin S.Saved.GroundStage:=-1;Exit end;
  end;
  S.Saved.Corridor[K]:=P;Inc(S.Saved.GroundStage);S.Saved.RoadGroundReady:=False;
  S.Saved.CanRun:=S.Saved.GroundStage=SpectatorCorridorSteps;
end;
procedure TSpectators.Place(Index:Integer;Dt,Forecast:Single);
var S:TSpectatorSlot;P,F:TVector3;K:Integer;T,Yaw:Single;Moving:Boolean;
begin
  S:=FSlots[Index];P:=S.Saved.Home;
  if S.Saved.CanRun and ((S.Saved.State.Travel>0) or
    (S.Saved.State.Action in [saRun,saWalk])) then begin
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
  if S.Saved.State.Action in [saWalk,saWalkBack,saRun,saReturn] then Forecast:=0;
  FacePasser(S.Saved.State,FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),Dt,Yaw,
    S.Saved.HomeYaw,Moving,S.Saved.Yaw,Forecast);
  with S.Saved.State.Turn do begin
    P.X:=P.X+Center.X*S.GaitScale;P.Z:=P.Z+Center.Y*S.GaitScale;
    P.Y:=P.Y+(Center.X*S.Saved.GroundX+Center.Y*S.Saved.GroundZ)*S.GaitScale;
  end;
  if not Moving then S.Saved.State.Gesture.LookPitch:=EnsureRange(ArcTan2(P.Y+S.EyeHeight-
    (S.Saved.WatchPosition.Y+1.25),Max(1.0,Sqrt(DistanceXZSquared(P,S.Saved.WatchPosition)))),-0.20,0.22);
  S.Saved.Position:=P;P.Y:=P.Y+S.Saved.State.JumpHeight*Max(0.6,S.GaitScale);
  S.Animation.Place(S.Root,S.Root,P,S.Saved.Yaw,S.Detailed and not Moving);
end;
procedure TSpectators.SetRenderEnabled(Enabled:Boolean);
var I:Integer;
begin
  if FPopulation<>nil then FPopulation.Exists:=Enabled;
  for I:=0 to SpectatorCapacity-1 do
    if FSlots[I].Root<>nil then FSlots[I].Root.Exists:=Enabled;
end;
type TCompanions=array[0..SpectatorCapacity-1] of Integer;

procedure PairSpectators(const Slots:array of TSpectatorSlot;Quality:Integer;out Pairs:TCompanions);
var I,J,Best:Integer;A,B:TSpectatorSlot;D,BestD:Single;
  function CanFace(Listener,Other:TSpectatorSlot):Boolean;inline;
  var V:TVector3;Dot:Single;
  begin
    V:=Other.Saved.Home-Listener.Saved.Home;
    Dot:=V.X*Listener.Saved.HomeFacing.X+V.Z*Listener.Saved.HomeFacing.Y;
    { A standing listener can step towards a neighbour. Someone on
      the ground can only turn the upper body. Reject partners behind. }
    if Dot>=0 then Exit(True);
    if Listener.Saved.State.RestPosture<>rpStanding then Result:=Sqr(Dot)<D*0.048
    else Result:=Sqr(Dot)<D*0.49;
  end;
begin
  { Pairs are reciprocal and depend only on the group that is rendered at
    the chosen detail. Looking away must not interrupt a conversation. }
  for I:=0 to High(Slots) do begin
    A:=Slots[I];
    if A.InGroup(Quality) and (A.Saved.State.Travel<0.01) and
      (A.Saved.State.Action in [saIdle,saCooldown]) then Pairs[I]:=-1 else Pairs[I]:=-2;
  end;
  for I:=0 to High(Slots)-1 do if Pairs[I]=-1 then begin
    A:=Slots[I];Best:=-1;BestD:=Sqr(3.6);
    for J:=I+1 to High(Slots) do if Pairs[J]=-1 then begin
      B:=Slots[J];
      if (A.Saved.Site<>B.Saved.Site) or (A.Saved.Side<>B.Saved.Side) then Continue;
      D:=DistanceXZSquared(A.Saved.Home,B.Saved.Home);
      if (D<BestD) and CanFace(A,B) and CanFace(B,A) then begin BestD:=D;Best:=J end;
    end;
    if Best>=0 then begin Pairs[I]:=Best;Pairs[Best]:=I end;
  end;
end;

function ConversationCue(A,B:TSpectatorSlot;Clock:Single;Seed:Cardinal):TSpectatorPeer;
var D:TVector3;Sn,Cs,T,Period:Single;First,Second:Integer;
  function CanPoint(S:TSpectatorSlot):Boolean;inline;
  begin
    Result:=(S.Saved.State.PostureProgress<=0) and
      (S.Saved.State.Gesture.WaitingPose in [wpEasy,wpHip,wpClasp,wpFold]);
  end;
begin
  First:=Min(A.Saved.Member,B.Saved.Member);Second:=Max(A.Saved.Member,B.Saved.Member);
  Period:=14+((First+Second+Integer(Seed and 7)) mod 5);
  T:=Clock+0.71*((First*3+Second+Integer((Seed shr 8) and 7)) mod 18);
  Result.Time:=Frac(T/Period)*Period;
  if CanPoint(A)<>CanPoint(B) then Result.First:=CanPoint(A)
  else Result.First:=(A.Saved.Member=First) xor Odd(Trunc(T/Period));
  Result.ShowRider:=CanPoint(A) or CanPoint(B);
  D:=B.Saved.Home-A.Saved.Home;
  SinCos(A.Saved.Yaw,Sn,Cs);
  Result.Yaw:=ArcTan2(Cs*D.X-Sn*D.Z,Sn*D.X+Cs*D.Z);
  Result.Pitch:=EnsureRange(ArcTan2(A.EyeHeight-B.EyeHeight-D.Y,
    Max(0.65,Sqrt(Sqr(D.X)+Sqr(D.Z)))),-0.43,0.43);
end;

procedure TSpectators.Update(Dt:Single;Enabled:Boolean;const Passers:TSpectatorPassers);
var I,K,Runner,Quality:Integer;S:TSpectatorSlot;D,Speed,Forecast:Single;
  CanRun:Boolean;Pairs:TCompanions;Peer:PSpectatorPeer;Cue:TSpectatorPeer;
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
      (S.Saved.GroundReady and(S.Saved.FootGroundStage<S.Saved.SupportChecks)))then begin PrepareGround(I);Break end;
  end;
  { Loading/paused FIT playback still renders the start area. Finish its
    asynchronous ground placement without advancing the reaction clock. }
  if Dt<=0 then Exit;
  Quality:=GetRenderComplexity(rdRider)+1;
  PairSpectators(FSlots,Quality,Pairs);
  Runner:=-1;
  for I:=0 to SpectatorCapacity-1 do if FSlots[I].InGroup(Quality) and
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
    CanRun:=S.InGroup(Quality) and S.Saved.CanRun and ((Runner<0) or (Runner=I)) and (D>1.5);
    Peer:=nil;
    if Pairs[I]>=0 then begin
      Cue:=ConversationCue(S,FSlots[Pairs[I]],FClock,FSites[S.Saved.Site].LayoutSeed);
      Peer:=@Cue;
    end;
    StepSpectator(S.Saved.State,FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),Dt,D,
      Speed,CanRun,FSites[S.Saved.Site].Terminal,Peer<>nil,
      SpectatorDances(FSeed+Cardinal(S.Saved.Site*13),(S.Saved.Member+S.Saved.Site) and 7,
        FSites[S.Saved.Site].Terminal),
      CanRun and (S.Saved.Member=FSites[S.Saved.Site].Count-1),Peer,WorldSnowCover>0.18);
    if not S.Animation.WearsWatch then S.Saved.State.Gesture.CheckWrist:=0;
    if S.InGroup(Quality) and (S.Saved.State.Action in [saRun,saReturn,saWalk,saWalkBack]) then Runner:=I;
    Forecast:=0;
    if K>=0 then Forecast:=PassingYawChange(Passers[K],S.Saved.Position);
    S.Saved.Debt:=Min(MaxSpectatorPoseDebt,S.Saved.Debt+Dt);Place(I,Dt,Forecast);
  end;
end;
procedure TSpectators.BeginAnimation(Dt:Single;Enabled:Boolean);
var K,I:Integer;S:TSpectatorSlot;Distance,Interval,Speed,Step:Single;Cue:TCharacterCheer;
    Picks:TSpectatorPosePicks;
begin
  FAnimationCount:=0;
  if not Enabled then Exit;
  { Poll every visible slot, even when it is not due for another request.
    Selection for the next update must never delay an already finished result. }
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];
    if not S.Detailed or not S.Saved.Active or (S.Animation=nil) then Continue;
    if S.Animation.Poll then begin
      Inc(FPreparedPoses);
      if S.Animation.CacheHit then Inc(FBaseHits);
      S.Saved.Phase:=S.Actor.Simulation.GaitPhase;
    end;
  end;
  Picks.Count:=0;
  for K:=0 to SpectatorCapacity-1 do begin
    I:=(FAnimationCursor+K) mod SpectatorCapacity;S:=FSlots[I];
    if not S.Saved.Active or not S.Saved.GroundReady or not S.Detailed or
       (S.Animation=nil) or S.Animation.PosePending then Continue;
    Distance:=(S.Saved.Position-FViewport.Camera.Translation).Length;
    if Dt<=0 then begin
      if not S.Animation.NeedsStill(S.CurrentGesture,Distance) then Continue;
      Interval:=0;
    end else Interval:=SpectatorPoseInterval(S.Saved.State.Gesture,Distance,S.Saved.State.Speed);
    OfferSpectatorPose(Picks,I,Distance,Interval,S.Saved.Debt,S.Saved.PoseRemainder);
  end;
  for K:=0 to Picks.Count-1 do begin
    I:=Picks.Items[K].Slot;S:=FSlots[I];
    FAnimationCursor:=(I+1) mod SpectatorCapacity;
    Cue:=S.CurrentGesture;Interval:=Picks.Items[K].Interval;Distance:=Picks.Items[K].Distance;
    Step:=0;
    if Dt>0 then begin
      { A busy slot keeps all its debt until it can accept a new packet.
        Only the selected slots consume their cadence overshoot. }
      S.Saved.PoseRemainder:=EnsureRange(S.Saved.Debt+S.Saved.PoseRemainder-Interval,0,Interval*0.75);
      Step:=Min(0.30,S.Saved.Debt);
    end;
    Speed:=Abs(S.Saved.State.Speed);
    if Cue.WaitingPose=wpFlag then S.Animation.LocateFlag(FSeed+Cardinal(S.Saved.Site*13+S.Saved.Member),S.Saved.Position);
    S.Animation.Prepare(Cue,Step,Speed,0,0,-1,Distance,True,S.Saved.Phase,Dt<=0);
    if S.Animation.Queued then Inc(FWorkerJobs);
    FAnimationSlots[FAnimationCount]:=S;Inc(FAnimationCount);
  end;
end;

procedure TSpectators.Animate(Dt:Single;Enabled:Boolean);
var N:Integer;S:TSpectatorSlot;
begin
  for N:=0 to FAnimationCount-1 do begin
    S:=FAnimationSlots[N];
    if not Enabled then begin S.Animation.Reset;Continue end;
    if FHasSun then S.Actor.SetWorldSunDirection(FSun);
    S.Animation.Apply;
    if S.Animation.Prepared then Inc(FPreparedPoses);
    if S.Animation.CacheHit then Inc(FBaseHits);
    if Dt>0 then begin S.Saved.Phase:=S.Actor.Simulation.GaitPhase;S.Saved.Debt:=0 end;
  end;
  FAnimationCount:=0;
end;

procedure TSpectators.CalculateVisibility;
var I:Integer;
begin
  for I:=0 to High(FDetailMask) do
    if FDetailMask[I] then FDetailMask[I]:=FVisibilityContext.Visible(FVisibilityPositions[I],2.1);
end;

procedure TSpectators.OfferCameraDetails(var Search:TDetailSearch);
var S:TSpectatorSlot; Quality:Integer; C:TDetailSubject; Yaw:Single;
begin
  if Search.Wanted=dkDog then Exit;
  Quality:=GetRenderComplexity(rdRider)+1;
  C:=Default(TDetailSubject);C.Kind:=dkFan;
  for S in FSlots do if S.InGroup(Quality) then begin
    C.Id:=(QWord(Cardinal(S.Saved.Site)) shl 32) or (Cardinal(S.Saved.Member)+1);
    if (Search.LockId<>0) and (C.Id<>Search.LockId) then Continue;
    C.Position:=S.Root.Translation;
    if (C.Position-Search.Origin).LengthSqr>Sqr(24.0) then Continue;
    Yaw:=S.Saved.Yaw+0.7*S.Saved.State.Gesture.LookYaw;
    C.Facing:=Vector3(Sin(Yaw),0,Cos(Yaw));
    C.Height:=S.EyeHeight;
    C.Body:=Vector3(Sin(S.Saved.Yaw),0,Cos(S.Saved.Yaw));
    { The target may be the player or a rider chosen by the local
      director. A greeting to another rider in their group also counts. }
    C.WatchingGroup:=(S.Saved.State.WatchId<>0) and
      ((S.Saved.WatchPosition-Search.Origin).LengthSqr<=Sqr(5.5));
    with S.Saved.State do begin
      C.CheerLeft:=Duration-Elapsed;
      C.Excited:=((Action in [saWave,saLean,saJump,saDance,saClap]) and
        (Max(Gesture.Wave,Max(Gesture.Dance,Gesture.Clap))>0.12) and
        (Gesture.Conversation<0.25)) or ((Action=saRun) and (Speed>0.65));
    end;
    C.Velocity:=S.Saved.Forward*S.Saved.State.Speed;
    OfferDetail(Search,C);
  end;
end;

procedure TSpectators.OfferCameraPeople(var Lens:TPeopleLensPath);
var S:TSpectatorSlot;Quality:Integer;
begin
  Quality:=GetRenderComplexity(rdRider)+1;
  for S in FSlots do if S.InGroup(Quality) then
    Lens.Offer(S.Root.Translation,S.Saved.Forward,S.Saved.State.Speed,S.EyeHeight+0.25,True);
end;

procedure TSpectators.BeginVisibility(const Context:TRiderVisibilityContext;Enabled:Boolean);
var I,Quality:Integer;S:TSpectatorSlot;HaveCandidates:Boolean;
begin
  FVisibilityContext:=Context;
  Quality:=GetRenderComplexity(rdRider)+1;
  HaveCandidates:=False;
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];
    FDetailMask[I]:=Enabled and S.InGroup(Quality);
    if FDetailMask[I] then begin FVisibilityPositions[I]:=S.Saved.Position;HaveCandidates:=True end;
  end;
  { A few frustum dot products are cheaper than dispatching and waiting.
    Use the current camera even on a paused or abruptly turned view. }
  if HaveCandidates and RiderVisibilityEnabled then CalculateVisibility;
end;

procedure TSpectators.ApplyVisibility;
var I:Integer;S:TSpectatorSlot;
begin
  for I:=0 to High(FSlots) do begin
    S:=FSlots[I];if S.Root=nil then Continue;
    S.FarBody:=FDetailMask[I] and FModels.Crowd.SelectFar(
      S.Root.Translation,S.Profile.Body.HeightCm*0.01,S.FarBody);
    if S.FarBody then begin
      with S.Saved do begin
        if Abs(State.Speed)>0.08 then
          Phase:=Frac(Phase+Min(Debt,0.25)*Abs(State.Speed)/(1.46*Max(S.GaitScale,0.65)));
        FModels.Crowd.AddBody(S.Root.Translation,Yaw,Phase,State.Speed,State.Gesture,S.Profile);
        Debt:=0;PoseRemainder:=0;
      end;
    end;
    if S.Detailed and (not FDetailMask[I] or S.FarBody) then S.Animation.Invalidate;
    if not S.Detailed and FDetailMask[I] and not S.FarBody then S.Saved.Debt:=0.25;
    S.Detailed:=FDetailMask[I] and not S.FarBody;S.Root.Visible:=S.Detailed;
  end;
end;
procedure TSpectators.AppendShadowCasters(List:TCastleTransformList);
var I:Integer;
begin for I:=0 to SpectatorCapacity-1 do if(FSlots[I].Root<>nil)and FSlots[I].Root.Exists and FSlots[I].Root.Visible and FSlots[I].Saved.Active then List.Add(FSlots[I].Root)end;
procedure TSpectators.OfferLocalShadows(Shadows:TLocalLightShadows);
var S:TSpectatorSlot;
begin
  for S in FSlots do
    if S.Detailed and S.Saved.Active and (S.Root<>nil) and S.Root.Exists and
       S.Root.Visible and (S.Animation<>nil) then S.Animation.OfferLocalShadow(Shadows);
end;

procedure TSpectators.SetSun(const Sun:TVector3);
begin FSun:=Sun;FHasSun:=True end;
function TSpectators.CaptureReplay:TSpectatorReplay;
var I:Integer;
begin
  Result:=Default(TSpectatorReplay);Result.Clock:=FClock;Result.StreamDebt:=FStreamDebt;
  Result.StreamAnchor:=FStreamAnchor;Result.HasStreamAnchor:=FHasStreamAnchor;
  Result.GroundCursor:=FGroundCursor;Result.AnimationCursor:=FAnimationCursor;
  for I:=0 to SpectatorCapacity-1 do Result.Slots[I]:=FSlots[I].Saved;
end;
procedure TSpectators.RestoreReplay(const Value:TSpectatorReplay);
var I:Integer;S:TSpectatorSlot;
begin
  FClock:=Value.Clock;FStreamDebt:=Value.StreamDebt;
  FStreamAnchor:=Value.StreamAnchor;FHasStreamAnchor:=Value.HasStreamAnchor;
  FGroundCursor:=Value.GroundCursor;FAnimationCursor:=Value.AnimationCursor;FAnimationCount:=0;
  for I:=0 to SpectatorCapacity-1 do begin
    Hide(I);S:=FSlots[I];S.Saved:=Value.Slots[I];
    if not S.Saved.Active or(S.Actor=nil)or not S.Saved.GroundReady then Continue;
    S.Root.Visible:=True;S.Detailed:=True;FPlacement.Add(S.Root);
    S.Animation.Place(S.Root,S.Root,S.Saved.Position+Vector3(0,S.Saved.State.JumpHeight*Max(0.6,S.GaitScale),0),
      S.Saved.Yaw,Abs(S.Saved.State.Speed)<=0.12);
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
      'rest_trials',S.Saved.RestTrial,'rest_kind',Ord(S.Saved.State.RestPosture),
      'squat',S.Saved.State.Gesture.Squat,'seat',S.Saved.State.Gesture.Seat,
      'hand_support',S.Saved.State.Gesture.GroundHand,
      'dance',S.Saved.State.Gesture.Dance,'lean',S.Saved.State.Gesture.Lean,
      'conversation',S.Saved.State.Gesture.Conversation,'wrist',S.Saved.State.Gesture.CheckWrist,
      'peer_yaw',S.Saved.State.Gesture.PeerYaw,'rider_yaw',S.Saved.State.Gesture.RiderYaw,
      'speaking',S.Saved.State.Gesture.Speaker,'point',S.Saved.State.Gesture.Point,
      'follow_point',S.Saved.State.Gesture.FollowPoint,'nod',S.Saved.State.Gesture.Nod,
      'clap',S.Saved.State.Gesture.Clap,'shirt_r',S.Profile.Colors[csJersey].X,
      'shirt_g',S.Profile.Colors[csJersey].Y,'shirt_b',S.Profile.Colors[csJersey].Z,
      'visible',S.Detailed or S.FarBody,'distant',S.FarBody,'shared_render',S.Actor<>nil,
      'role',PersonRoleName(S.Saved.State.Action),'waiting_pose',WaitingPoseName(S.Saved.State.Gesture.WaitingPose),
      'greeting',S.Saved.State.Gesture.Wave,'item_visible',S.Detailed and S.Animation.ItemVisible,
      'catalog_index',S.Profile.CatalogIndex,'name',S.Profile.Name,'sex',S.Profile.Body.Sex,
      'winter',S.Profile.Winter,'boots_luma',S.Profile.Colors[csBoots].Y,
      'top',S.Profile.Outfit[0],'bottom',S.Profile.Outfit[1],'outer',S.Profile.Outfit[2]]);
    if S.Detailed and (S.Animation<>nil) then S.Animation.DescribeFace(O);
    if S.Saved.State.Gesture.WaitingPose=wpFlag then S.Animation.DescribeFlag(O);
    Rows.Add(O);
  end;
  Result:=TJSONObject.Create(['prepared',FPrepared,'prepared_women',PreparedWomen,
    'population_batch',FPopulation<>nil,'prepared_poses',Int64(FPreparedPoses),
    'worker_jobs',Int64(FWorkerJobs),'base_pose_hits',Int64(FBaseHits),'site_count',Length(FSites),'active_count',N,'women',Women,'capacity',SpectatorCapacity]);Result.Add('people',Rows);
end;
end.

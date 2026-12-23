unit GamePedestrianAnimation;
{$mode objfpc}{$H+}
interface

uses GameLocalLightShadows, GameDogBatch, GameDistantPeople,Classes, fpjson, CastleRenderInstance, GameHandFlagGeometry, GameHandFlagClips, GameHandFlagRender, GameRideFlags, CastleTransform, CastleScene, CastleViewport, CastleVectors, CastleBoxes,
  CharacterActors, CharacterCheer, GameAmbientPeopleProfile, GameSpectatorPoses,
  GameRiderShaderWarmup, RiderFace, RiderTripo, AvatarGait, TripoRig;

type
  TFlagGeoQuery=function(const Position:TVector3;out Lat,Lon:Double):Boolean of object;

  THandItemView=class(TCastleTransform, ICastleRenderInstanceSource)
  private
    FFlagPacket: TFlagPosePacket;
    FTip: TVector3;
    FFlagDraw: ICastleRenderInstance;
    FCaches: ICastleRenderInstanceCaches;
  protected
    procedure LocalRender(const Params:TRenderParams);override;
  public
    Model:TCastleScene;
    function InstancePacket: ICastleRenderInstance;
    function InstanceScene: TObject;
    function InstanceShapeCount: Integer;
    function InstanceShape(Index: Integer): TObject;
    function InstanceModelTransform: TMatrix4;
    procedure SetFlagPose(Flag:THandFlagModel;const Points:TFlagPoints);
    procedure ClearFlagPose;
    function LocalBoundingBox:TBox3D;override;
  end;

  TPedestrianModels=class
  private
    FPhone,FWatch:TCastleScene;
    FFlags:array[0..LastFlagDesign] of THandFlagModel;
    FMap:TRideFlagMap;
    FClips:TFlagClipBank;
    FGeoQuery:TFlagGeoQuery;
    FStartFlag:Byte;
    FStartKnown:Boolean;
    FModelsRoot:TCastleRootTransform;
    FWarmed:Integer;
    FCaches:array of record Profile:TCharacterPreparedProfile;Cache:TSpectatorPoseCache end;
    function LoadPhone:TCastleScene;
    function DesignAt(const Position:TVector3):Byte;
    function PoseCache(Actor:TCharacterActor):TSpectatorPoseCache;
  public
    Crowd:TDistantPeople;
    Dogs:TDogBatch;
    constructor Create;
    destructor Destroy;override;
    procedure StartAt(const Position:TVector3);
    procedure ResetOrigin;
    { One immutable scene (one indexed mesh) for every palm in this population. }
    function PhoneModel:TCastleScene;
    function WatchModel:TCastleScene;
    function FlagModel(Design:Byte):THandFlagModel;
    property FlagClips:TFlagClipBank read FClips;
    property GeoQuery:TFlagGeoQuery read FGeoQuery write FGeoQuery;
    function NewActor(Owner:TComponent;const Definition:ICharacterDefinition;
      const Profile:TAmbientProfile):TCharacterActor;
    function Warm(Viewport:TCastleViewport;Warmup:TRiderShaderWarmup):Boolean;
    function PreparedBatch(const Scene:TCastleScene):Boolean;
    procedure ContextLost;
  end;

  { The controller owns no route or role. It consumes the same motion, ground
    and hand cues for a passing walker, runner or roadside spectator. }
  TPedestrianPlacement=record
    Translation:TVector3;
    Yaw:Single;
    Planted:Boolean;
  end;

  TPedestrianFrame=class(TSpectatorPoseJob)
    Placement:TPedestrianPlacement;
    Dt,Velocity,Facing:Single;
    Design:Byte;
    ShowItem:Boolean;
    Generation:Cardinal;
  end;

  TPedestrianAnimator=class
  private
    FActor:TCharacterActor;
    FModels:TPedestrianModels;
    FItem:THandItemView;
    FFlagDesign:Byte;
    FFlagLocated, FResetFlagClip:Boolean;
    FPublishedFlagKey:QWord;
    FPublishedMotion:TFlagMotion;
    FFlagPosition:TVector3;
    FWorker:TSpectatorPoseWorker;
    FJob,FNext:TPedestrianFrame;
    FMoveRoot,FTurnRoot:TCastleTransform;
    FPlacement:TPedestrianPlacement;
    FGeneration:Cardinal;
    FDeferred,FMotionValid,FPresented:Boolean;
    FMotionPhase,FElapsed,FStep,FStillFaceTarget,FWatchScale:Single;
    function FaceView:TRiderFaceView;
    function AccessoryFor(const Cue:TCharacterCheer):THandItem;inline;
    function ShowHandItem(const Cue:TCharacterCheer;Distance:Single):Boolean;
    procedure Snapshot(Job:TPedestrianFrame;const Cue:TCharacterCheer;
      Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single);
  private
    FDt,FSpeed,FFacing,FSlope,FGaitScale:Single;
    FDetail,FPrepared,FQueued,FDrawItem:Boolean;
    procedure Expression(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure FullPose(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure ApplyPlacement(const P:TPedestrianPlacement);
    procedure PublishHand;
  public
    constructor Create(Actor:TCharacterActor;Model:TCharacterInstance;Models:TPedestrianModels;const Profile:TAmbientProfile);
    destructor Destroy;override;
    procedure Prepare(const Cue:TCharacterCheer;Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single=-1;Still:Boolean=False);
    procedure Place(MoveRoot,TurnRoot:TCastleTransform;const Translation:TVector3;Yaw:Single;Planted:Boolean);
    procedure OfferLocalShadow(Shadows:TLocalLightShadows);
    function PosePending:Boolean;inline;
    function NeedsStill(const Cue:TCharacterCheer;Distance:Single):Boolean;
    function Poll:Boolean;
    function OutfitPoseReady(const Cue:TCharacterCheer;Speed,Facing,Slope,Phase,Distance:Single):Boolean;
    procedure Invalidate;
    procedure Apply;
    function LeadPoint(out P:TVector3):Boolean;
    procedure Reset;
    procedure InvalidateFlagClip;
    procedure LocateFlag(Identity:Cardinal;const Position:TVector3);
    procedure DescribeFlag(O:TJSONObject);
    procedure DescribeFace(O:TJSONObject);
    function ItemVisible:Boolean;
    function CacheHit:Boolean;
    property GaitScale:Single read FGaitScale;
    function WearsWatch:Boolean;inline;
    property Prepared:Boolean read FPrepared;
    property Queued:Boolean read FQueued;
  end;

implementation
uses RiderFrameWorkers, CastleTimeUtils, Math, SysUtils, CastleDownload, CastleLog, Osm3dWind, CharacterArchetypes,
  GameWristWatch, RiderPosePreparation, X3DNodes, CastleRenderOptions, CastleEffectSharing, SceneDaylight;

constructor TPedestrianModels.Create;
var Source:TStream;
begin
  inherited;
  PrepareFrameWorkers;
  FModelsRoot:=TCastleRootTransform.Create(nil);
  Crowd:=TDistantPeople.Create(nil);
  Dogs:=TDogBatch.Create(nil);
  try
    Source:=Download('castle-data:/props/ride-countries.bin');
    try FMap:=TRideFlagMap.Create(Source) finally Source.Free end;
  except on E:Exception do WritelnWarning('Ride flags','UCI only: '+E.Message) end;
  try
    Source:=Download('castle-data:/props/flag-cloth.bin');
    try FClips:=TFlagClipBank.Create(Source) finally Source.Free end;
  except on E:Exception do WritelnWarning('Hand flags','Using the rest shape: '+E.Message) end;
end;

destructor TPedestrianModels.Destroy;
var I:Integer;
begin
  Dogs.Free;Crowd.Free;FModelsRoot.Free;FClips.Free;FMap.Free;
  for I:=0 to High(FCaches) do FCaches[I].Cache.Free;
  inherited;
end;

function TPedestrianModels.NewActor(Owner:TComponent;const Definition:ICharacterDefinition;
  const Profile:TAmbientProfile):TCharacterActor;
begin
  Result:=Definition.Definition.Instantiate(Owner,caWalking,Profile.Body);
  Result.Collides:=False;Result.Pickable:=False;
end;

function TPedestrianModels.PoseCache(Actor:TCharacterActor):TSpectatorPoseCache;
var I:Integer;
begin
  for I:=0 to High(FCaches) do
    if FCaches[I].Profile=Actor.PreparedProfile then Exit(FCaches[I].Cache);
  I:=Length(FCaches);SetLength(FCaches,I+1);
  FCaches[I].Profile:=Actor.PreparedProfile;
  Result:=TSpectatorPoseCache.Create;FCaches[I].Cache:=Result;
end;

function TPedestrianModels.LoadPhone:TCastleScene;
const
  PhoneVS=
    'varying vec3 phPoint,phEye,phNormal;'#10+
    'void PLUG_vertex_object_space(inout vec4 p,inout vec3 n){phPoint=p.xyz*1000.;}'#10+
    'void PLUG_vertex_eye_space(const vec4 p,const vec3 n){phEye=p.xyz;phNormal=n;}'#10;
var Shape:TShapeNode;Effect:TEffectNode;VS,FS:TEffectPartNode;
begin
  Result:=TCastleScene.Create(FModelsRoot);
  try
    Result.Load('castle-data:/props/HandPhone.x3d');
    Result.Collides:=False;Result.Pickable:=False;Result.ProcessEvents:=False;
    Shape:=Result.RootNode.FindNode(TShapeNode,'HandPhone') as TShapeNode;
    Effect:=TEffectNode.Create('PhoneGlass');
    Shape.Appearance.FdEffects.Add(Effect);
    Effect.Language:=slGLSL;
    Effect.UniformMissing:=umIgnore;
    BindDaylight(Effect);
    VS:=TEffectPartNode.Create;VS.ShaderType:=stVertex;VS.Contents:=PhoneVS;
    FS:=TEffectPartNode.Create;FS.ShaderType:=stFragment;
    FS.SetUrl(['castle-data:/props/HandPhone.fs']);
    Effect.SetParts([VS,FS]);ShareEffectProgram(Effect);
    FModelsRoot.Add(Result);
  except Result.Free;raise end;
end;

function TPedestrianModels.WatchModel:TCastleScene;
begin
  if FWatch=nil then begin
    FWatch:=CreateWristWatch(FModelsRoot);FModelsRoot.Add(FWatch);
  end;
  Result:=FWatch;
end;

function TPedestrianModels.PhoneModel:TCastleScene;
begin
  if FPhone=nil then FPhone:=LoadPhone;
  Result:=FPhone;
end;

function TPedestrianModels.DesignAt(const Position:TVector3):Byte;
var Lat,Lon:Double;
begin
  Result:=UciFlag;
  if (FMap<>nil) and Assigned(FGeoQuery) and FGeoQuery(Position,Lat,Lon) then Result:=FMap.At(Lat,Lon);
end;

function TPedestrianModels.FlagModel(Design:Byte):THandFlagModel;
begin
  Result:=FFlags[Design];
  if Result<>nil then Exit;
  Result:=THandFlagModel.Create(FModelsRoot);
  try
    Result.LoadDesign(Design);
    Result.Collides:=False;Result.Pickable:=False;Result.ProcessEvents:=False;
    FModelsRoot.Add(Result);
    FFlags[Design]:=Result;
  except Result.Free;raise end;
end;

procedure TPedestrianModels.StartAt(const Position:TVector3);
begin
  if FStartKnown then Exit;
  FStartFlag:=DesignAt(Position);FStartKnown:=True;
end;

procedure TPedestrianModels.ResetOrigin;
begin FStartKnown:=False;FStartFlag:=UciFlag;FWarmed:=Min(FWarmed,5) end;

function TPedestrianModels.Warm(Viewport:TCastleViewport;Warmup:TRiderShaderWarmup):Boolean;
var M:TCastleScene;Count:Integer;
begin
  Count:=5+Ord(FStartFlag<>UciFlag);
  if FWarmed>=Count then Exit(True);
  case FWarmed of
    0:M:=PhoneModel;
    1:M:=FlagModel(UciFlag);
    2:M:=Crowd;
    3:M:=WatchModel;
    4:M:=Dogs;
    else M:=FlagModel(FStartFlag);
  end;
  if Warmup.Step(Viewport,M,M,nil) then Inc(FWarmed);
  Result:=FWarmed=Count;
end;

function TPedestrianModels.PreparedBatch(const Scene:TCastleScene):Boolean;
begin
  { These two scenes retain one fixed shape and material. Animation only
    streams the vertex/index arrays. A new pose cannot invalidate a shader
    warmed by Warm above. ContextLost clears both certificates. }
  Result:=(Scene<>nil) and (((FWarmed>=3) and (Scene=Crowd)) or
    ((FWarmed>=5) and (Scene=Dogs)));
end;

procedure TPedestrianModels.ContextLost;
begin FWarmed:=0 end;

procedure TPedestrianAnimator.LocateFlag(Identity:Cardinal;const Position:TVector3);
begin
  if (Identity and 7)<>4 then begin FFlagDesign:=UciFlag;FFlagLocated:=False;Exit end;
  if FFlagLocated and ((Position-FFlagPosition).LengthSqr<16) then Exit;
  FFlagDesign:=FModels.DesignAt(Position);FFlagPosition:=Position;FFlagLocated:=True;
end;

function TPedestrianAnimator.FaceView:TRiderFaceView;
begin
  if FActor.CurrentFrame=nil then Exit(nil);
  Result:=TRiderFaceView(FActor.CurrentFrame.ViewValue(TRiderFaceView));
end;

procedure TPedestrianAnimator.DescribeFace(O:TJSONObject);
var V:TRiderFaceView;
begin
  V:=FaceView;
  if V=nil then Exit;
  with FActor.Simulation.Face do
    O.Add('face',TJSONObject.Create(['visible',V.State.Visibility,'target',V.State.TargetVisibility,
      'smile',Controls.Y,'requested_smile',Requested.Y,'jaw',Controls.X,'blink',EyeControls.X,
      'eye_yaw',EyeControls.Y,'eye_pitch',EyeControls.Z]));
end;

procedure TPedestrianAnimator.DescribeFlag(O:TJSONObject);
var Mat:TMatrix4;P:TVector3;
begin
  O.Add('flag',FlagCode[FFlagDesign]);
  if not ItemVisible or (FItem.FFlagDraw=nil) or not FItem.HasWorldTransform then Exit;
  O.Add('flag_motion',FlagMotionNames[FPublishedMotion]);
  Mat:=FItem.WorldTransform;
  P:=Mat.MultPoint(FlagRestPoint(0,0,0));
  O.Add('flag_seam',TJSONArray.Create([P.X,P.Y,P.Z]));
  P:=Mat.MultPoint(FItem.FTip);
  O.Add('flag_tip',TJSONArray.Create([P.X,P.Y,P.Z]));
  P:=FItem.FTip;
  O.Add('flag_tip_local',TJSONArray.Create([P.X,P.Y,P.Z]));
end;

{ The shadow collector must see the same shared shape and hand transform
  as LocalRender. A rigid phone needs no per-instance uniforms or mesh copy. }
function THandItemView.InstancePacket: ICastleRenderInstance;
begin Result:=FFlagDraw end;

function THandItemView.InstanceScene: TObject;
begin Result:=Model end;

function THandItemView.InstanceShapeCount: Integer;
begin
  if (Model=nil) or not CheckVisible then Exit(0);
  Result:=Model.Shapes.TraverseList(True,True,False).Count;
end;

function THandItemView.InstanceShape(Index: Integer): TObject;
begin Result:=Model.Shapes.TraverseList(True,True,False)[Index] end;

function THandItemView.InstanceModelTransform: TMatrix4;
begin Result:=Model.Transform end;

function THandItemView.LocalBoundingBox:TBox3D;
begin
  if Exists and (Model<>nil) then Result:=Model.BoundingBox else Result:=TBox3D.Empty;
end;

procedure THandItemView.SetFlagPose(Flag:THandFlagModel;const Points:TFlagPoints);
begin
  Model:=Flag;
  if FCaches=nil then FCaches:=TCastleRenderInstanceCaches.Create;
  { A second collector may still hold the last packet. Publish into exclusive
    storage, so flags of the same design keep independent folds in every pass. }
  if (FFlagPacket=nil) or (FFlagPacket.RefCount<>1) or (FFlagPacket.Source<>Flag.Controls) then begin
    FFlagPacket:=TFlagPosePacket.Create(Flag.Controls,FCaches);
    FFlagDraw:=FFlagPacket;
  end;
  FFlagPacket.Publish(Points);
  FTip:=Points[FlagColumns-1];
end;

procedure THandItemView.ClearFlagPose;
begin
  FFlagPacket:=nil;
  FFlagDraw:=nil;
end;

procedure THandItemView.LocalRender(const Params:TRenderParams);
var Saved:ICastleRenderInstance;
begin
  if not CheckVisible or (Model=nil) then Exit;
  if FFlagDraw=nil then begin Model.Render(Params);Exit end;
  Saved:=Params.InstanceValues;
  Params.InstanceValues:=FFlagDraw;
  try Model.Render(Params) finally Params.InstanceValues:=Saved end;
end;

constructor TPedestrianAnimator.Create(Actor:TCharacterActor;Model:TCharacterInstance;Models:TPedestrianModels;const Profile:TAmbientProfile);
begin
  inherited Create;FActor:=Actor;FModels:=Models;
  FGaitScale:=AvatarGaitScale(Model.Rig);
  if (Profile.Outfit[2]='') and (Profile.Outfit[0]<>'sweatshirt') then
    FWatchScale:=EnsureRange(Sqrt(Max(1.0,Profile.Body.WeightKg)/69.0),0.92,1.14);
  FJob:=TPedestrianFrame.Create(Model.Rig,Models.PoseCache(Actor));
  if FutureFramesEnabled and SpectatorWorkersEnabled then begin
    FNext:=TPedestrianFrame.Create(Model.Rig,Models.PoseCache(Actor));
    Model.BindGaitRest(FNext.Joints);
    FWorker:=TSpectatorPoseWorker.Create;
  end;
  Model.BindGaitRest(FJob.Joints);
end;

destructor TPedestrianAnimator.Destroy;
begin
  FWorker.Free;FNext.Free;FJob.Free;FItem.Free;
  FActor.GaitModifier:=nil;inherited;
end;

procedure TPedestrianAnimator.Invalidate;
begin
  Inc(FGeneration);FElapsed:=0;FMotionValid:=False;FResetFlagClip:=True;
  FDeferred:=False;FQueued:=False;FPresented:=False;
  if FItem<>nil then FItem.Exists:=False;
end;

procedure TPedestrianAnimator.Reset;
begin
  Invalidate;
  FMoveRoot:=nil;FTurnRoot:=nil;FPlacement:=Default(TPedestrianPlacement);
  FResetFlagClip:=True;
  FFlagLocated:=False;FFlagDesign:=UciFlag;FActor.GaitModifier:=nil;FPrepared:=False;FQueued:=False;FDrawItem:=False;
  if FItem<>nil then FItem.Exists:=False;
end;

procedure TPedestrianAnimator.ApplyPlacement(const P:TPedestrianPlacement);
begin
  FMoveRoot.Translation:=P.Translation;
  FTurnRoot.Rotation:=Vector4(0,1,0,P.Yaw);
end;

procedure TPedestrianAnimator.Place(MoveRoot,TurnRoot:TCastleTransform;
  const Translation:TVector3;Yaw:Single;Planted:Boolean);
begin
  { A planted foot is an inverse transform of this exact position and
    yaw. Keep the last accepted pair until the new skeleton is ready.
    Moving agents still follow physics every frame. Scene references
    never go to the worker. }
  FMoveRoot:=MoveRoot;FTurnRoot:=TurnRoot;
  FPlacement.Translation:=Translation;FPlacement.Yaw:=Yaw;FPlacement.Planted:=Planted;
  if not (Planted and FPresented and FJob.Placement.Planted) then ApplyPlacement(FPlacement);
end;

procedure TPedestrianAnimator.InvalidateFlagClip;
begin
  FResetFlagClip:=True;
end;

function TPedestrianAnimator.WearsWatch:Boolean;
begin Result:=FWatchScale>0 end;

function TPedestrianAnimator.AccessoryFor(const Cue:TCharacterCheer):THandItem;
begin
  { A watch does not occupy a hand. Both hands remain free to clap. }
  if WearsWatch and (Cue.Tempo>0) and (Cue.WaitingPose in [wpEasy,wpHip]) then Exit(hiWatch);
  Result:=HandItemFor(Cue.WaitingPose);
end;

function TPedestrianAnimator.ShowHandItem(const Cue:TCharacterCheer;Distance:Single):Boolean;
const ItemRange:array[THandItem] of Single=(0,25,55,11);
var Range:Single;Kind:THandItem;
begin
  Kind:=AccessoryFor(Cue);Range:=ItemRange[Kind];
  if FDrawItem and (Kind=AccessoryFor(FJob.Gesture)) then Range:=Range+2;
  Result:=(Kind<>hiNone) and (Distance<Range);
end;

function ShowGesture(const Cue:TCharacterCheer;Distance:Single;ShowItem:Boolean):Boolean;inline;
begin
  Result:=Cue.LeadHand or ShowItem or ((Distance<65) and (Cue.Wave+Cue.Lean+Cue.Conversation+Cue.Dance+Cue.Clap>0.001)) or
    ((Distance<25) and (Cue.Rest>0.001)) or (Cue.Squat>0) or (Cue.Seat>0);
end;

function NeedsLocalShadow(Distance:Single):Boolean;inline;
begin
  Result:=(Distance<19) or
    ((Distance<48) and ((DaylightPalette.Z>0.001) or (VehicleHeadlightPower>0.001)));
end;

function TPedestrianAnimator.PosePending:Boolean;
begin
  Result:=(FWorker<>nil) and FWorker.Pending;
end;

function TPedestrianAnimator.NeedsStill(const Cue:TCharacterCheer;Distance:Single):Boolean;
var Item:Boolean;V:TRiderFaceView;
begin
  { The reaction clock is stopped. A newly visible actor, a late ground
    sample or a camera crossing an item/gesture range can still change
    the pose. An accepted static packet can otherwise live indefinitely. }
  if PosePending then Exit(False);
  if not FPresented or (not FJob.ReadShadow and NeedsLocalShadow(Distance)) then Exit(True);
  if FPlacement.Planted and (not FJob.Placement.Planted or (FPlacement.Yaw<>FJob.Placement.Yaw)
    or ((FPlacement.Translation-FJob.Placement.Translation).LengthSqr>1e-10)) then Exit(True);
  Item:=ShowHandItem(Cue,Distance);
  Result:=(Item<>FJob.ShowItem) or (ShowGesture(Cue,Distance,Item)<>FJob.HasGesture) or
    (Cue.LeadHand<>FJob.Gesture.LeadHand) or (Cue.WaitingPose<>FJob.Gesture.WaitingPose) or
    (FJob.HasGesture and ((Cue.Phase<>FJob.Gesture.Phase) or
      (Cue.ActionTime<>FJob.Gesture.ActionTime) or (Cue.LookYaw<>FJob.Gesture.LookYaw) or
      (Cue.Conversation<>FJob.Gesture.Conversation) or
        ((Cue.WaitingPose=wpLookout) and (Abs(FJob.Gesture.ShadeFade-(1-SunShadowWeight))>0.015)))) or
    (Cue.Squat<>FJob.Gesture.Squat) or (Cue.Seat<>FJob.Gesture.Seat) or
    (Cue.GroundX<>FJob.Gesture.GroundX) or (Cue.GroundZ<>FJob.Gesture.GroundZ);
  if Result or (Distance>18) or FActor.Simulation.Face.Suspended then Exit;
  { The first draw can discover a nearby face *after* the stationary pose
    was published. Use its feedback once, without advancing any clock.
    No extra work when panning outside the face range or holding a view. }
  V:=FaceView;
  if V<>nil then with V.State do
    Result:=(LastSeen<>0) and (GetTickCount64-LastSeen<=300) and
      (Abs(TargetVisibility-Visibility)>0.035) and
      (Abs(TargetVisibility-FStillFaceTarget)>0.035);
end;

procedure TPedestrianAnimator.Snapshot(Job:TPedestrianFrame;const Cue:TCharacterCheer;Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single);
var Blend:Single;Kind:THandItem;
begin
  Job.Dt:=EnsureRange(Dt,0,0.1);Job.Velocity:=Speed;Job.Facing:=Facing;
  Job.Generation:=FGeneration;Job.Design:=FFlagDesign;
  Job.Placement:=FPlacement;
  Kind:=AccessoryFor(Cue);
  Job.ShowItem:=Detail and ShowHandItem(Cue,Distance);
  Job.ReadShadow:=Detail and NeedsLocalShadow(Distance);
  Job.ReadFlagClip:=Job.ShowItem and (Kind=hiFlag) and (FModels.FlagClips<>nil);
  if Job.ReadFlagClip then begin
    if Job.FlagPlayer=nil then Job.FlagPlayer:=TFlagClipPlayer.Create(FModels.FlagClips);
    if FResetFlagClip then Job.FlagPlayer.Reset;
    FResetFlagClip:=False;
    Job.FlagDt:=Dt;
    Job.FlagWidth:=GameHandFlagRender.FlagWidth(FFlagDesign);
    if FActor.HasWorldTransform then Job.FlagParent:=FActor.WorldTransform
    else Job.FlagParent:=FActor.Transform;
    Job.FlagModel:=FActor.InstanceModelTransform;
    Job.FlagWind:=WindVelocityAt(Job.FlagParent.MultPoint(TVector3.Zero));
  end else FResetFlagClip:=True;
  Job.Gesture:=Cue;
  { Snapshot lighting here. The pose worker does not read mutable scene state. }
  if Cue.WaitingPose=wpLookout then Job.Gesture.ShadeFade:=1-SunShadowWeight;
  Job.WatchVisible:=Job.ShowItem and (Kind=hiWatch);Job.WatchScale:=FWatchScale;
  if Kind<>hiWatch then Job.Gesture.CheckWrist:=0;
  Job.HasGesture:=Detail and ShowGesture(Cue,Distance,Job.ShowItem);
  Job.Speed:=EnsureRange(Abs(Speed),0,8);Job.Slope:=Slope;
  Blend:=EnsureRange((Job.Speed/Max(0.1,FGaitScale)-2)/1.1,0,1);
  Job.Blend:=Blend*Blend*(3-2*Blend);
  if BasePhase<0 then BasePhase:=FActor.Simulation.GaitPhase;
  if Phase>=0 then Job.Phase:=Phase else
    Job.Phase:=AdvanceGaitPhase(BasePhase,Job.Dt,Speed,FGaitScale,Job.Blend);
end;

function TPedestrianAnimator.Poll:Boolean;
var Previous:TPedestrianFrame;
begin
  Result:=False;
  if (FNext=nil) or not FWorker.Pending or
     not FWorker.TryTake(TFramesPerSecond.RenderFrameId) then Exit;
  if FWorker.Failed or (FNext.Generation<>FGeneration) or
     (FElapsed>0.35) or (FNext.ReadFlagClip and (FNext.Design<>FFlagDesign)) then begin
    RejectFrameResult;FResetFlagClip:=True;Exit;
  end;
  { The worker only ever sees the back skeleton. Swap once before dispatch,
    never while the renderer or a hand prop is reading the accepted pose. }
  Previous:=FJob;FJob:=FNext;FNext:=Previous;
  FPrepared:=True;FDeferred:=False;FDrawItem:=FJob.ShowItem;FDetail:=True;
  FDt:=FJob.Dt;FSpeed:=FJob.Velocity;FFacing:=FJob.Facing;FSlope:=FJob.Slope;
  Apply;
  Result:=True;
end;

{ The active outfit stays on screen until its replacement has a valid
  packet for this person's current pose. Never wait for the back skeleton. }
function TPedestrianAnimator.OutfitPoseReady(const Cue:TCharacterCheer;
  Speed,Facing,Slope,Phase,Distance:Single):Boolean;
begin
  if Poll then Exit(True);
  if PosePending then Exit(False);
  Prepare(Cue,0,Speed,Facing,Slope,-1,Distance,True,Phase,True);
  Result:=not PosePending;
  if Result then Apply;
end;

procedure TPedestrianAnimator.Prepare(const Cue:TCharacterCheer;Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single;Still:Boolean);
var Blend,Goal,Step:Single;Player:TFlagClipPlayer;
begin
  FQueued:=False;FPrepared:=False;FDeferred:=False;
  if (FNext<>nil) and Detail and ((Dt>0) or Still) and (Phase<0) and
     (FActor.CurrentFrame.GpuProducer=nil) then begin
    FDeferred:=True;
    if Still then begin
      if FWorker.Pending then Exit;
      Goal:=BasePhase;
      if Goal<0 then Goal:=FActor.Simulation.GaitPhase;
      Step:=0;
    end else begin
      if not FMotionValid then begin
        FMotionValid:=True;FMotionPhase:=BasePhase;
        if FMotionPhase<0 then FMotionPhase:=FActor.Simulation.GaitPhase;
        FStep:=Min(Dt,1/30);
      end;
      FStep:=FStep*0.8+0.2*EnsureRange(Dt,1/240,1/20);
      Blend:=EnsureRange((Abs(Speed)/Max(0.1,FGaitScale)-2)/1.1,0,1);
      Blend:=Blend*Blend*(3-2*Blend);
      FMotionPhase:=AdvanceGaitPhase(FMotionPhase,Min(Dt,0.25),Speed,FGaitScale,Blend);
      FElapsed:=Min(0.5,FElapsed+Dt);
      if FWorker.Pending then Exit;
      Goal:=AdvanceGaitPhase(FMotionPhase,FStep,Speed,FGaitScale,Blend);
      Step:=FElapsed;
    end;
    { Transfer cloth history only after the previous packet was accepted.
      The visible item already owns its published vertex packet. }
    if FJob.FlagPlayer<>nil then begin
      Player:=FNext.FlagPlayer;FNext.FlagPlayer:=FJob.FlagPlayer;FJob.FlagPlayer:=Player;
    end;
    Snapshot(FNext,Cue,Step,Speed,Facing,Slope,Goal,Distance,True,BasePhase);
    FQueued:=FWorker.TrySubmit(fwSpectator,TFramesPerSecond.RenderFrameId,@FNext.Calculate);
    if FQueued then FElapsed:=0;
    Exit;
  end;
  if (FNext<>nil) and (FMotionValid or (Phase>=0)) then Invalidate;
  FDetail:=Detail;FDt:=EnsureRange(Dt,0,0.1);FSpeed:=Speed;FFacing:=Facing;FSlope:=Slope;
  Snapshot(FJob,Cue,Dt,Speed,Facing,Slope,Phase,Distance,Detail,BasePhase);
  FDrawItem:=FJob.ShowItem;
  FPrepared:=Detail and (FJob.HasGesture or FActor.Simulation.Face.OverrideExpression or (FActor.LastCameraDistance<36));
  if FPrepared then FJob.Calculate;
end;

procedure TPedestrianAnimator.Expression(Rig:TTripoRig;var Frame:TGaitFrame);
var C:TCharacterInstance;
begin
  C:=FActor.ActiveEvaluation;
  if (C=nil) or (C.Face=nil) then Exit;
  if FJob.HasGesture then begin
    with FJob.Face do C.Face.SetExpression(Enabled,Jaw,Smile,Strain,Yaw,Pitch,Convergence);
  end else C.Face.SetExpression(False,0,0,0,0,0);
end;

procedure TPedestrianAnimator.FullPose(Rig:TTripoRig;var Frame:TGaitFrame);
begin
  PoseCharacterCheer(Rig,Frame,FJob.Gesture);Expression(Rig,Frame);
end;

function TPedestrianAnimator.LeadPoint(out P:TVector3):Boolean;
var M:TMatrix4; V:TTripoVec3;
begin
  Result:=FPresented and FJob.Gesture.LeadHand and FJob.LeadSocket.Valid and FActor.HasWorldTransform;
  if not Result then Exit;
  M:=FActor.WorldTransform*FActor.InstanceModelTransform;
  V:=FJob.LeadSocket.Position;
  P:=M.MultPoint(Vector3(V.X,V.Y,V.Z));
end;

procedure TPedestrianAnimator.PublishHand;
var Kind:THandItem;Model:TMatrix4;Flag:THandFlagModel;
  function Vec(const V:TTripoVec3):TVector3;inline;
  begin Result:=Vector3(V.X,V.Y,V.Z) end;
begin
  Kind:=AccessoryFor(FJob.Gesture);
  if not (FDrawItem and FPrepared and FJob.Socket.Valid) then begin
    if FItem<>nil then FItem.Exists:=False;
    Exit;
  end;
  if FItem=nil then begin
    FItem:=THandItemView.Create(nil);FItem.Orientation:=otUpYDirectionZ;FItem.Collides:=False;FItem.Pickable:=False;
    FActor.Add(FItem);
  end;
  if Kind=hiWatch then FItem.Scale:=Vector3(FWatchScale,FWatchScale,FWatchScale)
  else FItem.Scale:=Vector3(1,1,1);
  if Kind=hiFlag then begin
    Flag:=FModels.FlagModel(FFlagDesign);
    if FJob.ReadFlagClip then begin
      if (FItem.Model<>Flag) or (FItem.FFlagDraw=nil) or (FPublishedFlagKey<>FJob.FlagPlayer.Revision) then begin
        FItem.SetFlagPose(Flag,FJob.FlagPlayer.Points);
        FPublishedFlagKey:=FJob.FlagPlayer.Revision;
        FPublishedMotion:=FJob.FlagPlayer.Motion;
      end;
    end else begin FItem.ClearFlagPose;FItem.Model:=Flag end;
  end else begin
    FItem.ClearFlagPose;
    if Kind=hiWatch then FItem.Model:=FModels.WatchModel
    else FItem.Model:=FModels.PhoneModel;
  end;
  Model:=FActor.InstanceModelTransform;
  FItem.SetView(Model.MultPoint(Vec(FJob.Socket.Position)),Model.MultDirection(Vec(FJob.Socket.Front)),
    Model.MultDirection(Vec(FJob.Socket.Up)),False);
  FItem.Exists:=FItem.Model<>nil;
end;

procedure TPedestrianAnimator.Apply;
var Pose:TCharacterGaitModifier;Joints:TPreparedGaitJoints;V:TRiderFaceView;
begin
  if FDeferred then Exit;
  if FPlacement.Planted and FJob.Placement.Planted then ApplyPlacement(FJob.Placement);
  Pose:=nil;Joints:=nil;
  FStillFaceTarget:=-1;
  if (FDt=0) and FDetail then begin
    V:=FaceView;
    if V<>nil then FStillFaceTarget:=V.State.TargetVisibility;
  end;
  if FPrepared then begin Pose:=@FJob.Apply;Joints:=FJob.Joints end;
  if FJob.HasGesture or FActor.Simulation.Face.OverrideExpression then FActor.GaitModifier:=@Expression
  else FActor.GaitModifier:=nil;
  try FActor.AnimateLocomotion(FDt,FSpeed,FFacing,FSlope,FJob.Phase,FDetail,Pose,Joints);
  finally if FJob.HasGesture then FActor.GaitModifier:=@FullPose end;
  PublishHand;FPresented:=FDetail;
  if not FPrepared then FJob.ShadowPose.Scale:=0;
end;

procedure TPedestrianAnimator.OfferLocalShadow(Shadows:TLocalLightShadows);
var Model:TMatrix4;Root,H,T,P:TVector3;Scale,Sn,Cs,GX,GZ,HeelLift,ToeLift:Single;I:Integer;
  function Height(const V:TVector3):Single;
  begin Result:=Root.Y+GX*(V.X-Root.X)+GZ*(V.Z-Root.Z) end;
  procedure Support(V:TVector3;Radius,Lift:Single;const Axis:TVector3);
  begin
    if Lift>=0.105 then Exit;
    V.Y:=Height(V);
    Shadows.Ground.Offer(V,Radius*Scale,Axis,EnsureRange((0.105-Lift)/0.08,0.0,1.0));
  end;
begin
  if not FPresented or (FJob.ShadowPose.Scale<=0) or not FActor.HasWorldTransform then Exit;
  Model:=FActor.WorldTransform*FActor.InstanceModelTransform;
  if Shadows.World then Shadows.ConsiderPerson(Model,FJob.ShadowPose);
  if not Shadows.Ground.Active or (FMoveRoot=nil) or (FJob.Gesture.Flight>0) then Exit;
  { Use only the published job. A change of feet, stance or role must not
    move a contact ahead of the visible pose. Undo the slope rotation in
    OrientSpectatorGround and project the actual shoe endpoints. }
  Root:=FMoveRoot.WorldTranslation;
  SinCos(FJob.Placement.Yaw,Sn,Cs);
  GX:=Cs*FJob.Gesture.GroundX+Sn*FJob.Gesture.GroundZ;
  GZ:=Cs*FJob.Gesture.GroundZ-Sn*FJob.Gesture.GroundX;
  Scale:=FJob.ShadowPose.Scale*Model.MultDirection(Vector3(0,1,0)).Length;
  for I:=0 to 1 do begin
    H:=Model.MultPoint(FJob.ShadowPose.Sole[I,0]);T:=Model.MultPoint(FJob.ShadowPose.Sole[I,1]);
    HeelLift:=H.Y-Height(H);ToeLift:=T.Y-Height(T);
    P:=(H+T)*0.5+(T-H)*EnsureRange((HeelLift-ToeLift)*4,-0.36,0.36);
    if (T-H).LengthSqr>0.0001 then Support(P,0.134,Min(HeelLift,ToeLift),(T-H).Normalize);
  end;
  if FJob.Gesture.Seat<=0 then Exit;
  P:=Model.MultPoint(FJob.ShadowPose.Point[1]);
  Support(P,0.244*FJob.Gesture.Seat,P.Y-Height(P)-0.165*Scale,TVector3.Zero);
  if FJob.Gesture.GroundHand<=0 then Exit;
  for I:=0 to 1 do begin
    P:=Model.MultPoint(FJob.ShadowPose.Point[6+7*I]);
    Support(P,0.079,P.Y-Height(P)-0.044*Scale,TVector3.Zero);
  end;
end;

function TPedestrianAnimator.ItemVisible:Boolean;
begin Result:=(FItem<>nil) and FItem.Exists end;
function TPedestrianAnimator.CacheHit:Boolean;
begin Result:=FPrepared and FJob.CacheHit end;
end.

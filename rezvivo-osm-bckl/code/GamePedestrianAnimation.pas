unit GamePedestrianAnimation;
{$mode objfpc}{$H+}
interface

uses Classes, fpjson, CastleRenderInstance, GameHandFlagGeometry, GameHandFlagClips, GameHandFlagRender, GameRideFlags, CastleTransform, CastleScene, CastleViewport, CastleVectors, CastleBoxes,
  CharacterActors, CharacterCheer, GameAmbientPeopleProfile, GameSpectatorPoses,
  GameRiderShaderWarmup, RiderTripo, AvatarGait, TripoRig;

type
  TFlagGeoQuery=function(const Position:TVector3;out Lat,Lon:Double):Boolean of object;

  THandItemView=class(TCastleTransform)
  private
    FFlagPacket: TFlagPosePacket;
    FTip: TVector3;
    FFlagDraw: ICastleRenderInstance;
    FCaches: ICastleRenderInstanceCaches;
  protected
    procedure LocalRender(const Params:TRenderParams);override;
  public
    Model:TCastleScene;
    procedure SetFlagPose(Flag:THandFlagModel;const Points:TFlagPoints);
    procedure ClearFlagPose;
    function LocalBoundingBox:TBox3D;override;
  end;

  TPedestrianModels=class
  private
    FPhone:TCastleScene;
    FFlags:array[0..LastFlagDesign] of THandFlagModel;
    FMap:TRideFlagMap;
    FClips:TFlagClipBank;
    FGeoQuery:TFlagGeoQuery;
    FStartFlag:Byte;
    FStartKnown:Boolean;
    FModelsRoot:TCastleRootTransform;
    FWarmed:Integer;
    FCaches:array of record Profile:TCharacterPreparedProfile;Cache:TSpectatorPoseCache end;
    function LoadProp(const Url:string):TCastleScene;
    function DesignAt(const Position:TVector3):Byte;
    function PoseCache(Actor:TCharacterActor):TSpectatorPoseCache;
  public
    constructor Create;
    destructor Destroy;override;
    procedure StartAt(const Position:TVector3);
    procedure ResetOrigin;
    { One immutable scene (one indexed mesh) for every palm in this population. }
    function PhoneModel:TCastleScene;
    function FlagModel(Design:Byte):THandFlagModel;
    property FlagClips:TFlagClipBank read FClips;
    property GeoQuery:TFlagGeoQuery read FGeoQuery write FGeoQuery;
    function NewActor(Owner:TComponent;const Definition:ICharacterDefinition;
      const Profile:TAmbientProfile):TCharacterActor;
    function Warm(Viewport:TCastleViewport;Warmup:TRiderShaderWarmup):Boolean;
    procedure ContextLost;
  end;

  { The controller owns no route or role. It consumes the same motion, ground
    and hand cues for a passing walker, runner or roadside spectator. }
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
    FJob:TSpectatorPoseJob;
    FDt,FSpeed,FFacing,FSlope,FGaitScale:Single;
    FDetail,FPrepared,FQueued,FDrawItem:Boolean;
    procedure Expression(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure FullPose(Rig:TTripoRig;var Frame:TGaitFrame);
    procedure PublishHand;
  public
    constructor Create(Actor:TCharacterActor;Model:TCharacterInstance;Models:TPedestrianModels);
    destructor Destroy;override;
    procedure Prepare(const Cue:TCharacterCheer;Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single=-1);
    procedure Apply;
    procedure Reset;
    procedure InvalidateFlagClip;
    procedure LocateFlag(Identity:Cardinal;const Position:TVector3);
    procedure DescribeFlag(O:TJSONObject);
    function ItemVisible:Boolean;
    function CacheHit:Boolean;
    property GaitScale:Single read FGaitScale;
    property Prepared:Boolean read FPrepared;
    property Queued:Boolean read FQueued;
  end;

implementation
uses Math, SysUtils, CastleDownload, CastleLog, Osm3dWind, CharacterArchetypes, RiderPosePreparation;

constructor TPedestrianModels.Create;
var Source:TStream;
begin
  inherited;
  FModelsRoot:=TCastleRootTransform.Create(nil);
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
  FModelsRoot.Free;FClips.Free;FMap.Free;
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

function TPedestrianModels.LoadProp(const Url:string):TCastleScene;
begin
  Result:=TCastleScene.Create(FModelsRoot);
  try
    Result.Load(Url);Result.Collides:=False;Result.Pickable:=False;Result.ProcessEvents:=False;
    FModelsRoot.Add(Result);
  except Result.Free;raise end;
end;

function TPedestrianModels.PhoneModel:TCastleScene;
begin
  if FPhone=nil then FPhone:=LoadProp('castle-data:/props/HandPhone.x3d');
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
begin FStartKnown:=False;FStartFlag:=UciFlag;FWarmed:=Min(FWarmed,2) end;

function TPedestrianModels.Warm(Viewport:TCastleViewport;Warmup:TRiderShaderWarmup):Boolean;
var M:TCastleScene;Count:Integer;
begin
  Count:=2+Ord(FStartFlag<>UciFlag);
  if FWarmed>=Count then Exit(True);
  case FWarmed of
    0:M:=PhoneModel;
    1:M:=FlagModel(UciFlag);
    else M:=FlagModel(FStartFlag);
  end;
  if Warmup.Step(Viewport,M,M,nil) then Inc(FWarmed);
  Result:=FWarmed=Count;
end;

procedure TPedestrianModels.ContextLost;
begin FWarmed:=0 end;

procedure TPedestrianAnimator.LocateFlag(Identity:Cardinal;const Position:TVector3);
begin
  if (Identity and 7)<>4 then begin FFlagDesign:=UciFlag;FFlagLocated:=False;Exit end;
  if FFlagLocated and ((Position-FFlagPosition).LengthSqr<16) then Exit;
  FFlagDesign:=FModels.DesignAt(Position);FFlagPosition:=Position;FFlagLocated:=True;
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

constructor TPedestrianAnimator.Create(Actor:TCharacterActor;Model:TCharacterInstance;Models:TPedestrianModels);
begin
  inherited Create;FActor:=Actor;FModels:=Models;
  FGaitScale:=AvatarGaitScale(Model.Rig);
  FJob:=TSpectatorPoseJob.Create(Model.Rig,Models.PoseCache(Actor));
  Model.BindGaitRest(FJob.Joints);
end;

destructor TPedestrianAnimator.Destroy;
begin
  FWorker.Free;FJob.Free;FItem.Free;
  FActor.GaitModifier:=nil;inherited;
end;

procedure TPedestrianAnimator.Reset;
begin
  if FWorker<>nil then FWorker.Collect;
  FResetFlagClip:=True;
  FFlagLocated:=False;FFlagDesign:=UciFlag;FActor.GaitModifier:=nil;FPrepared:=False;FQueued:=False;FDrawItem:=False;
  if FItem<>nil then FItem.Exists:=False;
end;

procedure TPedestrianAnimator.InvalidateFlagClip;
begin
  FResetFlagClip:=True;
end;

procedure TPedestrianAnimator.Prepare(const Cue:TCharacterCheer;Dt,Speed,Facing,Slope,Phase,Distance:Single;Detail:Boolean;BasePhase:Single);
const ItemRange:array[THandItem] of Single=(0,25,55);
var Blend,Range:Single;Kind:THandItem;
begin
  if FWorker<>nil then FWorker.Collect;
  FDetail:=Detail;FDt:=EnsureRange(Dt,0,0.1);FSpeed:=Speed;FFacing:=Facing;FSlope:=Slope;
  Kind:=HandItemFor(Cue.WaitingPose);Range:=ItemRange[Kind];
  if FDrawItem and (Kind=HandItemFor(FJob.Gesture.WaitingPose)) then Range:=Range+2;
  FDrawItem:=Detail and (Kind<>hiNone) and (Distance<Range);
  FJob.ReadFlagClip:=FDrawItem and (Kind=hiFlag) and (FModels.FlagClips<>nil);
  if FJob.ReadFlagClip then begin
    if FJob.FlagPlayer=nil then FJob.FlagPlayer:=TFlagClipPlayer.Create(FModels.FlagClips);
    if FResetFlagClip then FJob.FlagPlayer.Reset;
    FResetFlagClip:=False;
    FJob.FlagDt:=Dt;
    FJob.FlagWidth:=GameHandFlagRender.FlagWidth(FFlagDesign);
    if FActor.HasWorldTransform then FJob.FlagParent:=FActor.WorldTransform
    else FJob.FlagParent:=FActor.Transform;
    FJob.FlagModel:=FActor.InstanceModelTransform;
    FJob.FlagWind:=WindVelocityAt(FJob.FlagParent.MultPoint(TVector3.Zero));
  end else FResetFlagClip:=True;
  FJob.Gesture:=Cue;
  FJob.HasGesture:=Detail and (FDrawItem or ((Distance<65) and (Cue.Wave+Cue.Lean+Cue.Conversation+Cue.Dance+Cue.Clap>0.001)) or
    ((Distance<25) and (Cue.Rest>0.001)));
  FJob.Speed:=EnsureRange(Abs(Speed),0,8);FJob.Slope:=Slope;
  Blend:=EnsureRange((FJob.Speed/Max(0.1,FGaitScale)-2)/1.1,0,1);
  FJob.Blend:=Blend*Blend*(3-2*Blend);
  if BasePhase<0 then BasePhase:=FActor.Simulation.GaitPhase;
  if Phase>=0 then FJob.Phase:=Phase else
    FJob.Phase:=AdvanceGaitPhase(BasePhase,FDt,Speed,FGaitScale,FJob.Blend);
  FPrepared:=Detail and (FJob.HasGesture or FActor.Simulation.Face.OverrideExpression or (FActor.LastCameraDistance<36));
  FQueued:=FPrepared and SpectatorWorkersEnabled;
  if FQueued then begin
    if FWorker=nil then FWorker:=TSpectatorPoseWorker.Create;
    FWorker.Submit(FJob);
  end else if FPrepared then FJob.Calculate;
end;

procedure TPedestrianAnimator.Expression(Rig:TTripoRig;var Frame:TGaitFrame);
var C:TCharacterInstance;Strength,Call,Smile,Horizontal,Vertical:Single;
begin
  C:=FActor.ActiveEvaluation;
  if (C=nil) or (C.Face=nil) then Exit;
  with FJob.Gesture do begin
    if FJob.HasGesture then Strength:=EnsureRange(Max(Max(Dance*0.70,Max(Clap*0.84,Wave)),Max(Lean,Conversation*0.64)),0,1)
    else Strength:=0;
    Call:=Strength*Max(0.0,Sin(Phase*2.35+Side))*Sqr(Max(0.0,Sin(Phase*7.1)));
    if WaitingPose=wpPhone then Call:=0.22*Call;
    Smile:=Strength*(0.19+0.14*Sin(Phase*0.87+Side))+Clap*0.13+Dance*0.19;
    if WaitingPose=wpPhone then Smile:=Smile*(0.52+0.48*Wave);
    if WaitingPose=wpLookout then Call:=Call*0.58;
    Horizontal:=0;Vertical:=0;
    if FJob.HasGesture then begin
      Horizontal:=EyeYaw;Vertical:=LookPitch*0.20;
      if WaitingPose=wpPhone then begin
        Horizontal:=Horizontal+0.075*Side*Rest*(1-Wave);
        Vertical:=Vertical+0.26*Rest*(1-Wave);
      end;
    end;
    C.Face.SetExpression(Strength+Abs(Horizontal)+Abs(Vertical)+Rest*Ord(WaitingPose=wpLookout)>0.001,0.08*Strength+0.52*Call,Smile,0.10*Call+0.14*Rest*Ord(WaitingPose=wpLookout),
      Horizontal,Vertical);
  end;
end;

procedure TPedestrianAnimator.FullPose(Rig:TTripoRig;var Frame:TGaitFrame);
begin
  PoseCharacterCheer(Rig,Frame,FJob.Gesture);Expression(Rig,Frame);
end;

procedure TPedestrianAnimator.PublishHand;
var Kind:THandItem;Model:TMatrix4;Flag:THandFlagModel;
  function Vec(const V:TTripoVec3):TVector3;inline;
  begin Result:=Vector3(V.X,V.Y,V.Z) end;
begin
  Kind:=HandItemFor(FJob.Gesture.WaitingPose);
  if not (FDrawItem and FPrepared and FJob.Socket.Valid) then begin
    if FItem<>nil then FItem.Exists:=False;
    Exit;
  end;
  if FItem=nil then begin
    FItem:=THandItemView.Create(nil);FItem.Orientation:=otUpYDirectionZ;FItem.Collides:=False;FItem.Pickable:=False;
    FActor.Add(FItem);
  end;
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
    FItem.Model:=FModels.PhoneModel;
  end;
  Model:=FActor.InstanceModelTransform;
  FItem.SetView(Model.MultPoint(Vec(FJob.Socket.Position)),Model.MultDirection(Vec(FJob.Socket.Front)),
    Model.MultDirection(Vec(FJob.Socket.Up)),False);
  FItem.Exists:=FItem.Model<>nil;
end;

procedure TPedestrianAnimator.Apply;
var Pose:TCharacterGaitModifier;Joints:TPreparedGaitJoints;
begin
  if FWorker<>nil then FWorker.Collect;
  Pose:=nil;Joints:=nil;
  if FPrepared then begin Pose:=@FJob.Apply;Joints:=FJob.Joints end;
  if FJob.HasGesture or FActor.Simulation.Face.OverrideExpression then FActor.GaitModifier:=@Expression
  else FActor.GaitModifier:=nil;
  try FActor.AnimateLocomotion(FDt,FSpeed,FFacing,FSlope,FJob.Phase,FDetail,Pose,Joints);
  finally if FJob.HasGesture then FActor.GaitModifier:=@FullPose end;
  PublishHand;
end;

function TPedestrianAnimator.ItemVisible:Boolean;
begin Result:=(FItem<>nil) and FItem.Exists end;
function TPedestrianAnimator.CacheHit:Boolean;
begin Result:=FPrepared and FJob.CacheHit end;
end.
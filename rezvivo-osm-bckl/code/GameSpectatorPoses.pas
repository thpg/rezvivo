unit GameSpectatorPoses;
{$mode objfpc}{$H+}
interface

uses GamePedestrianShadow, Classes, SysUtils, Math, CastleVectors, GameHandFlagGeometry, GameHandFlagClips, RiderPosePreparation, RiderFrameWorkers, TripoRig, AvatarGait, CharacterCheer;

type
  TJointMatrices = array of TTripoMat4;
  TSpectatorBasePose = record
    Valid: Boolean;
    Speed, Phase, Blend, Slope: Single;
    Frame: TGaitFrame;
    Delta, World, Skin: TJointMatrices;
  end;

  { Each cache belongs to one immutable fitted character profile. The two
    slots keep a standing pose while an actor briefly starts or stops. }
  TSpectatorPoseCache = class
  private
    FLock: TRTLCriticalSection;
    FEntries: array[0..1] of TSpectatorBasePose;
    FNext: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function BasePose(Rig: TTripoRig; Speed, Phase, Blend, Slope: Single;
      out Frame: TGaitFrame): Boolean;
  end;

  { Personal controls travel with the skeleton that produced them, never
    with the shared base gait. No scene nodes are read on a worker. }
  TPedestrianExpression = record
    Enabled:Boolean;
    Jaw,Smile,Strain,Yaw,Pitch,Convergence:Single;
  end;

  TSpectatorPoseJob = class
  private
    FRig: TTripoRig;
    FCache: TSpectatorPoseCache;
    FFrame: TGaitFrame;
    FShadowIndices:TPersonShadowIndices;
  public
    Joints:TPreparedGaitJoints;
    ShadowPose:TPersonShadowPose;
    Speed, Phase, Blend, Slope: Single;
    Gesture: TCharacterCheer;
    Face: TPedestrianExpression;
    Socket,LeadSocket:THandSocket;
    FlagPlayer:TFlagClipPlayer;
    ReadFlagClip,ReadShadow:Boolean;
    FlagDt,FlagWidth,WatchScale:Single;
    FlagParent,FlagModel:TMatrix4;
    FlagWind:TVector3;
    HasGesture, CacheHit, WatchVisible: Boolean;
    constructor Create(Rig: TTripoRig; Cache: TSpectatorPoseCache);
    destructor Destroy; override;
    procedure Calculate;
    procedure Apply(Rig: TTripoRig; var Frame: TGaitFrame);
  end;

  TSpectatorPoseWorker = class(TRiderFrameTask)
  public
    procedure Submit(Job: TSpectatorPoseJob); reintroduce;
    procedure Collect;
  end;

var
  SpectatorCacheEnabled, SpectatorWorkersEnabled, SpectatorVerifyPoses: Boolean;

implementation

procedure CopyMatrices(const Source: array of TTripoMat4; var Dest: TJointMatrices);
begin
  SetLength(Dest,Length(Source));
  if Length(Source)>0 then Move(Source[0],Dest[0],Length(Source)*SizeOf(TTripoMat4));
end;

procedure RestoreMatrices(const Source: array of TTripoMat4; var Dest: array of TTripoMat4);
begin
  if Length(Dest)<>Length(Source) then raise EInvalidOperation.Create('Spectator skeleton changed');
  if Length(Source)>0 then Move(Source[0],Dest[0],Length(Source)*SizeOf(TTripoMat4));
end;

constructor TSpectatorPoseCache.Create;
begin
  inherited;
  InitCriticalSection(FLock);
end;

destructor TSpectatorPoseCache.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited;
end;

function TSpectatorPoseCache.BasePose(Rig: TTripoRig; Speed, Phase, Blend, Slope: Single;
  out Frame: TGaitFrame): Boolean;
var I: Integer;
  function EnterCache:Boolean; inline;
  begin
    { Only the scene thread has a frame deadline. Workers share the small
      copy section so that back-to-back hits do not become duplicate IK. }
    if GetCurrentThreadId=MainThreadId then Exit(TryEnterCriticalSection(FLock)<>0);
    EnterCriticalSection(FLock);
    Result:=True;
  end;
begin
  if not SpectatorCacheEnabled then begin
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,Slope);
    Exit(False);
  end;
  { A cache miss or a competing solver never stalls a frame. All numerical
    work uses this job's own skeleton, outside the cache lock. }
  if EnterCache then try
    for I:=0 to High(FEntries) do
      if FEntries[I].Valid and (FEntries[I].Speed=Speed) and (FEntries[I].Phase=Phase) and
        (FEntries[I].Blend=Blend) and (FEntries[I].Slope=Slope) then begin
        RestoreMatrices(FEntries[I].Delta,Rig.Delta);
        RestoreMatrices(FEntries[I].World,Rig.WorldPose);
        RestoreMatrices(FEntries[I].Skin,Rig.SkinMatrix);
        Frame:=FEntries[I].Frame;
        Exit(True);
      end;
  finally LeaveCriticalSection(FLock) end;
  PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,Slope);
  if not EnterCache then Exit(False);
  try
    FEntries[FNext].Valid:=False;
    FEntries[FNext].Frame:=Frame;
    FEntries[FNext].Speed:=Speed;
    FEntries[FNext].Phase:=Phase;
    FEntries[FNext].Blend:=Blend;FEntries[FNext].Slope:=Slope;
    CopyMatrices(Rig.Delta,FEntries[FNext].Delta);
    CopyMatrices(Rig.WorldPose,FEntries[FNext].World);
    CopyMatrices(Rig.SkinMatrix,FEntries[FNext].Skin);
    FEntries[FNext].Valid:=True;
    FNext:=(FNext+1) mod Length(FEntries);
    Result:=False;
  finally LeaveCriticalSection(FLock) end;
end;

constructor TSpectatorPoseJob.Create(Rig: TTripoRig; Cache: TSpectatorPoseCache);
begin
  inherited Create;
  FRig:=Rig.ClonePoseSkeleton;WatchScale:=1;
  BindPersonShadow(FRig,FShadowIndices);
  Joints:=TPreparedGaitJoints.Create(FRig);
  FCache:=Cache;
end;

destructor TSpectatorPoseJob.Destroy;
begin
  FlagPlayer.Free;Joints.Free;FRig.Free;
  inherited;
end;

function PrepareExpression(const Cue:TCharacterCheer):TPedestrianExpression;
var Strength,Call,Soft,Accent,Response,Cheek,Time:Single;
begin
  with Cue do begin
    Strength:=EnsureRange(Max(Max(Dance*0.70,Max(Clap*0.84,Wave)),Max(Lean,Conversation*0.64)),0,1);
    Call:=Strength*Max(0.0,Sin(Phase*2.35+Side))*Sqr(Max(0.0,Sin(Phase*7.1)));
    if ActionLength>0 then begin
      { Short calls with a breath between them. The face is still evaluated
        on the same worker as the hands and the rest of the pose. }
      Call:=Max(Call*0.45,Strength*Max(0.0,Sin(ActionTime*4.91-2.36))*
        (0.50+0.38*Lean+0.10*Sin(Phase*3.1)));
    end;
    { A small, slowly varying smile while at ease. Keep it independent
      of the gait phase and let conversation or cheering take over. }
    Soft:=Rest*(1-Strength)*Sqr(0.5+0.5*Sin(Phase*0.78+1.6*Side));
    { A cheering gesture is much longer than a spoken syllable. Stagger
      the peaks relative to hand contact. The cheeks rise before the call
      and remain lifted while the jaw returns to its resting position. }
    Time:=Phase;
    if ActionLength>0 then Time:=ActionTime;
    Accent:=Phase*0.49+1.23*Side+1.19*Vigor+Stagger*4.1;
    Response:=0.5+0.5*Sin(3.21*Time+Accent);
    Cheek:=0.5+0.5*Sin(3.21*Time+Accent+0.41);
    Result.Smile:=Strength*(0.29+0.21*Cheek+0.11*Sin(Phase*0.87+Side))+
      Clap*(0.11+0.18*Cheek)+Dance*0.19+0.21*Soft;
    Result.Smile:=Result.Smile+0.34*Max(0.0,SmileHold-Max(Clap,Max(Wave,Dance)))*
      (1-Conversation)*(1-CheckWrist);
    Result.Convergence:=0;
    Result.Yaw:=EyeYaw*(1-CheckWrist)*(1-Conversation);
    if Conversation>0 then
      Call:=Call*(1-Conversation)+Conversation*Speaker*
        (0.13+0.22*Sqr(Sin(Phase*10.4))+0.15*Sqr(Sin(Phase*4.8)));
    Result.Pitch:=LookPitch*0.20+0.23*CheckWrist;
    if WaitingPose=wpPhone then begin
      Call:=(0.22+0.78*Conversation)*Call;
      Result.Smile:=Result.Smile*(0.47+0.53*Wave);
      { Initial glance as the hand rises. Lock on only once the object
        is in front of the face and the arm has settled. }
      Result.Pitch:=Result.Pitch+0.16*Rest*(1-Wave)*(1-Conversation)*(1-Dance);
    end;
    if WaitingPose=wpLookout then Call:=Call*0.58;
    { Open the jaw as a smile grows into an audible cheer. A listener
      keeps a closed mouth, and short calls retain their own rhythm. }
    Response:=Sqr(Response)*(0.69+0.31*EnsureRange(Vigor,0.0,1.0));
    Call:=EnsureRange(Call,0.0,1.0);
    Result.Jaw:=0.023*Strength*(1-Conversation+Conversation*Speaker)+0.71*Call+
      (1-Conversation)*Sqr(Strength)*(0.22+0.47*Clap+0.21*Dance)*Response*(1-Call);
    Result.Smile:=EnsureRange(Result.Smile+0.15*Call*(1-Conversation),0,1);
    Result.Strain:=0.10*Call+0.14*Rest*Ord(WaitingPose=wpLookout)*(1-ShadeFade);
    Result.Enabled:=Strength+Abs(Result.Yaw)+Abs(Result.Pitch)+Result.Strain+Result.Smile>0.001;
  end;
end;

procedure LookAtItem(R:TTripoRig;const Cue:TCharacterCheer;const Item:THandSocket;
  Watch:Boolean;WatchScale:Single;var Face:TPedestrianExpression);
var H,A,B:Integer;Weight,X,Y,Z,HalfSpan,LeftYaw,RightYaw,Down:Single;
    M:TTripoMat4;Target,L,Right,Dir:TTripoVec3;
begin
  if Watch then Weight:=Cue.Rest*Cue.CheckWrist
  else if Cue.WaitingPose=wpPhone then
    Weight:=Cue.Rest*(1-Cue.Wave)*(1-Cue.Conversation)*(1-Cue.Dance)*(1-Cue.Squat)
  else Exit;
  if Weight<=0.48 then Exit;
  Weight:=EnsureRange((Weight-0.48)/0.52,0,1);Weight:=Sqr(Weight)*(3-2*Weight);
  H:=R.JointIndexByName('Head');A:=R.JointIndexByName('Face_EyeL');B:=R.JointIndexByName('Face_EyeR');
  if (H<0) or (A<0) or (B<0) then Exit;

  { Positions in HandPhone and GameWristWatch are relative to the grip
    and forearm respectively. Aim at the display, not the wrist joint. }
  if Watch then Target:=V3Add(Item.Position,V3Scale(Item.Front,0.02825*WatchScale))
  else Target:=V3Add(Item.Position,V3Add(V3Scale(Item.Up,0.0235),V3Scale(Item.Front,0.0054)));
  { SkinMatrix is relative to the original, unfitted model. Its
    translation already includes the body size correction. }
  M:=R.SkinMatrix[H];L:=R.JointWorldPos(A);Right:=R.JointWorldPos(B);
  Dir:=V3Sub(Target,V3Scale(V3Add(L,Right),0.5));
  { Undo the posed head rotation. The face palette turns about each
    eye's own bind pivot, so the two horizontal angles must differ. }
  X:=M[0]*Dir.X+M[1]*Dir.Y+M[2]*Dir.Z;
  Y:=M[4]*Dir.X+M[5]*Dir.Y+M[6]*Dir.Z;
  Z:=M[8]*Dir.X+M[9]*Dir.Y+M[10]*Dir.Z;
  if Z<=0.06 then Exit;
  HalfSpan:=0.5*V3Len(V3Sub(L,Right));
  LeftYaw:=ArcTan2(X-HalfSpan,Z);
  RightYaw:=ArcTan2(X+HalfSpan,Z);
  Down:=ArcTan2(-Y,Hypot(X,Z));
  Face.Enabled:=True;
  Face.Yaw:=Face.Yaw+Weight*(EnsureRange(0.5*(RightYaw+LeftYaw),-0.22,0.22)-Face.Yaw);
  Face.Pitch:=Face.Pitch+Weight*(EnsureRange(Down,-0.19,0.30)-Face.Pitch);
  Face.Convergence:=Weight*EnsureRange(0.5*(RightYaw-LeftYaw),0,0.14);
end;

procedure TSpectatorPoseJob.Calculate;
var Local, World:TFlagGrip;
  function V(const P:TTripoVec3):TVector3;inline;
  begin Result:=Vector3(P.X,P.Y,P.Z) end;
begin
  CacheHit:=FCache.BasePose(FRig,Speed,Phase,Blend,Slope,FFrame);
  Socket.Valid:=False;
  LeadSocket.Valid:=False;
  if HasGesture then begin
    Face:=PrepareExpression(Gesture);
    PoseCharacterCheer(FRig,FFrame,Gesture);
    { A wristwatch and a dog lead can be held by the same arm. Keep
      both sockets even when the watch crosses its LOD boundary. }
    if Gesture.LeadHand then LeadSocket:=HandSocket(FRig,Gesture);
    if WatchVisible then Socket:=WatchSocket(FRig,Gesture.Side)
    else if HandItemFor(Gesture.WaitingPose)<>hiNone then Socket:=HandSocket(FRig,Gesture);
    if Socket.Valid and not Gesture.LeadHand then LookAtItem(FRig,Gesture,Socket,WatchVisible,WatchScale,Face);
  end else Face:=Default(TPedestrianExpression);
  if ReadFlagClip and Socket.Valid then begin
    Local:=FlagGrip(FlagModel.MultPoint(V(Socket.Position)),FlagModel.MultDirection(V(Socket.Up)),
      FlagModel.MultDirection(V(Socket.Front)));
    World:=FlagGrip(FlagParent.MultPoint(Local.Origin),FlagParent.MultDirection(Local.Up),
      FlagParent.MultDirection(Local.Front));
    FlagPlayer.Advance(World,FlagWind,FlagDt,FlagWidth,Gesture.Wave);
  end;
  if ReadShadow then ReadPersonShadow(FRig,FShadowIndices,FFrame.Scale,ShadowPose)
  else ShadowPose.Scale:=0;
  Joints.CalculateFromPose;
end;

procedure TSpectatorPoseJob.Apply(Rig: TTripoRig; var Frame: TGaitFrame);
var Ref: TGaitFrame;
begin
  if SpectatorVerifyPoses then begin
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Ref,Blend,Slope);
    if HasGesture then PoseCharacterCheer(Rig,Ref,Gesture);
    if Joints.Prepared then Rig.ComputePose;
    if (Rig.JointCount<>FRig.JointCount) or
      not CompareMem(@Ref,@FFrame,SizeOf(Ref)) or
      not CompareMem(@Rig.Delta[0],@FRig.Delta[0],Rig.JointCount*SizeOf(TTripoMat4)) or
      not CompareMem(@Rig.WorldPose[0],@FRig.WorldPose[0],Rig.JointCount*SizeOf(TTripoMat4)) or
      not CompareMem(@Rig.SkinMatrix[0],@FRig.SkinMatrix[0],Rig.JointCount*SizeOf(TTripoMat4)) then
      raise EInvalidOperation.Create('Prepared spectator pose differs from serial pose');
  end;
  { Gait and cheer both request unstabilized IK. Neither solver reads or
    writes the actor's BendCache. Retain its original simulation history. }
  RestoreMatrices(FRig.Delta,Rig.Delta);
  RestoreMatrices(FRig.WorldPose,Rig.WorldPose);
  RestoreMatrices(FRig.SkinMatrix,Rig.SkinMatrix);
  Frame:=FFrame;
end;

procedure TSpectatorPoseWorker.Submit(Job: TSpectatorPoseJob);
begin
  inherited Submit(fwSpectator,@Job.Calculate);
end;

procedure TSpectatorPoseWorker.Collect;
begin
  Finish;
end;

initialization
  SpectatorCacheEnabled:=GetEnvironmentVariable('REZVIVO_SPECTATOR_POSE_CACHE')<>'0';
  SpectatorWorkersEnabled:=RiderFrameWorkersEnabled and
    (GetEnvironmentVariable('REZVIVO_SPECTATOR_WORKERS')<>'0');
  SpectatorVerifyPoses:=GetEnvironmentVariable('REZVIVO_VERIFY_SPECTATOR_POSES')='1';
end.

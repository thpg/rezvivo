unit GameSpectatorPoses;
{$mode objfpc}{$H+}
interface

uses Classes, SysUtils, CastleVectors, GameHandFlagGeometry, GameHandFlagClips, RiderPosePreparation, RiderFrameWorkers, TripoRig, AvatarGait, CharacterCheer;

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

  TSpectatorPoseJob = class
  private
    FRig: TTripoRig;
    FCache: TSpectatorPoseCache;
    FFrame: TGaitFrame;
  public
    Joints:TPreparedGaitJoints;
    Speed, Phase, Blend, Slope: Single;
    Gesture: TCharacterCheer;
    Socket:THandSocket;
    FlagPlayer:TFlagClipPlayer;
    ReadFlagClip:Boolean;
    FlagDt,FlagWidth:Single;
    FlagParent,FlagModel:TMatrix4;
    FlagWind:TVector3;
    HasGesture, CacheHit: Boolean;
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
begin
  if not SpectatorCacheEnabled then begin
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,Slope);
    Exit(False);
  end;
  EnterCriticalSection(FLock);
  try
    for I:=0 to High(FEntries) do
      if FEntries[I].Valid and (FEntries[I].Speed=Speed) and (FEntries[I].Phase=Phase) and
        (FEntries[I].Blend=Blend) and (FEntries[I].Slope=Slope) then begin
        RestoreMatrices(FEntries[I].Delta,Rig.Delta);
        RestoreMatrices(FEntries[I].World,Rig.WorldPose);
        RestoreMatrices(FEntries[I].Skin,Rig.SkinMatrix);
        Frame:=FEntries[I].Frame;
        Exit(True);
      end;
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,Slope);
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
  FRig:=Rig.ClonePoseSkeleton;
  Joints:=TPreparedGaitJoints.Create(FRig);
  FCache:=Cache;
end;

destructor TSpectatorPoseJob.Destroy;
begin
  FlagPlayer.Free;Joints.Free;FRig.Free;
  inherited;
end;

procedure TSpectatorPoseJob.Calculate;
var Local, World:TFlagGrip;
  function V(const P:TTripoVec3):TVector3;inline;
  begin Result:=Vector3(P.X,P.Y,P.Z) end;
begin
  CacheHit:=FCache.BasePose(FRig,Speed,Phase,Blend,Slope,FFrame);
  Socket.Valid:=False;
  if HasGesture then begin
    PoseCharacterCheer(FRig,FFrame,Gesture);
    if HandItemFor(Gesture.WaitingPose)<>hiNone then Socket:=HandSocket(FRig,Gesture);
  end;
  if ReadFlagClip and Socket.Valid then begin
    Local:=FlagGrip(FlagModel.MultPoint(V(Socket.Position)),FlagModel.MultDirection(V(Socket.Up)),
      FlagModel.MultDirection(V(Socket.Front)));
    World:=FlagGrip(FlagParent.MultPoint(Local.Origin),FlagParent.MultDirection(Local.Up),
      FlagParent.MultDirection(Local.Front));
    FlagPlayer.Advance(World,FlagWind,FlagDt,FlagWidth,Gesture.Wave);
  end;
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


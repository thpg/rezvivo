unit GameSpectatorPoses;
{$mode objfpc}{$H+}
interface

uses Classes, SysUtils, SyncObjs, TripoRig, AvatarGait, CharacterCheer;

type
  TJointMatrices = array of TTripoMat4;
  TSpectatorBasePose = record
    Valid: Boolean;
    Speed, Phase, Blend: Single;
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
    function BasePose(Rig: TTripoRig; Speed, Phase, Blend: Single;
      out Frame: TGaitFrame): Boolean;
  end;

  TSpectatorPoseJob = class
  private
    FRig: TTripoRig;
    FCache: TSpectatorPoseCache;
    FFrame: TGaitFrame;
  public
    Speed, Phase, Blend: Single;
    Gesture: TCharacterCheer;
    HasGesture, CacheHit: Boolean;
    constructor Create(Rig: TTripoRig; Cache: TSpectatorPoseCache);
    destructor Destroy; override;
    procedure Calculate;
    procedure Apply(Rig: TTripoRig; var Frame: TGaitFrame);
  end;

  TSpectatorPoseWorker = class(TThread)
  private
    FWake, FDone: TEvent;
    FJob: TSpectatorPoseJob;
    FError: string;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(Job: TSpectatorPoseJob);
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

function TSpectatorPoseCache.BasePose(Rig: TTripoRig; Speed, Phase, Blend: Single;
  out Frame: TGaitFrame): Boolean;
var I: Integer;
begin
  if not SpectatorCacheEnabled then begin
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,0);
    Exit(False);
  end;
  EnterCriticalSection(FLock);
  try
    for I:=0 to High(FEntries) do
      if FEntries[I].Valid and (FEntries[I].Speed=Speed) and (FEntries[I].Phase=Phase) and
        (FEntries[I].Blend=Blend) then begin
        RestoreMatrices(FEntries[I].Delta,Rig.Delta);
        RestoreMatrices(FEntries[I].World,Rig.WorldPose);
        RestoreMatrices(FEntries[I].Skin,Rig.SkinMatrix);
        Frame:=FEntries[I].Frame;
        Exit(True);
      end;
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame,Blend,0);
    FEntries[FNext].Valid:=False;
    FEntries[FNext].Frame:=Frame;
    FEntries[FNext].Speed:=Speed;
    FEntries[FNext].Phase:=Phase;
    FEntries[FNext].Blend:=Blend;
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
  FCache:=Cache;
end;

destructor TSpectatorPoseJob.Destroy;
begin
  FRig.Free;
  inherited;
end;

procedure TSpectatorPoseJob.Calculate;
begin
  CacheHit:=FCache.BasePose(FRig,Speed,Phase,Blend,FFrame);
  if HasGesture then PoseCharacterCheer(FRig,FFrame,Gesture);
end;

procedure TSpectatorPoseJob.Apply(Rig: TTripoRig; var Frame: TGaitFrame);
var Ref: TGaitFrame;
begin
  if SpectatorVerifyPoses then begin
    PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Ref,Blend,0);
    if HasGesture then PoseCharacterCheer(Rig,Ref,Gesture);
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

constructor TSpectatorPoseWorker.Create;
begin
  inherited Create(True);
  FWake:=TEvent.Create(nil,False,False,'');
  FDone:=TEvent.Create(nil,False,False,'');
  Start;
end;

destructor TSpectatorPoseWorker.Destroy;
begin
  Terminate;
  if FWake<>nil then FWake.SetEvent;
  inherited;
  FDone.Free;
  FWake.Free;
end;

procedure TSpectatorPoseWorker.Execute;
begin
  while True do begin
    FWake.WaitFor(INFINITE);
    if Terminated then Exit;
    try
      try FJob.Calculate
      except
        on E:Exception do FError:=E.ClassName+': '+E.Message;
        else FError:='Unexpected exception in spectator pose worker';
      end;
    finally FDone.SetEvent end;
  end;
end;

procedure TSpectatorPoseWorker.Submit(Job: TSpectatorPoseJob);
begin
  FError:=''; FJob:=Job; FWake.SetEvent;
end;

procedure TSpectatorPoseWorker.Collect;
begin
  FDone.WaitFor(INFINITE);
  FJob:=nil;
  if FError<>'' then raise EInvalidOperation.Create(FError);
end;

initialization
  SpectatorCacheEnabled:=GetEnvironmentVariable('REZVIVO_SPECTATOR_POSE_CACHE')<>'0';
  SpectatorWorkersEnabled:=(TThread.ProcessorCount>1) and
    (GetEnvironmentVariable('REZVIVO_SPECTATOR_WORKERS')<>'0');
  SpectatorVerifyPoses:=GetEnvironmentVariable('REZVIVO_VERIFY_SPECTATOR_POSES')='1';
end.


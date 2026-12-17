unit RiderFrameWorkers;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, SyncObjs, CastleTimeUtils;

type
  TRiderFrameWorkKind = (fwSpectator, fwHair, fwPose, fwParameters, fwVisibility, fwCapture, fwCycling, fwGait);
  { One producer owns each task. Ride jobs transfer ownership with TryTake.
    Finish is only for legacy editor, setup and diagnostic calls. }
  TRiderFrameTask = class
  private
    FDone: TEvent;
    FNext: TRiderFrameTask;
    FCalculate: TThreadMethod;
    FError: string;
    FPending,FTimed,FFuture: Boolean;
    FReady: LongInt;
    FIssued: QWord;
    FKind: TRiderFrameWorkKind;
    FGeneration: QWord;
    FWorkMs: Double;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(Kind: TRiderFrameWorkKind; Calculate: TThreadMethod);
    procedure Finish;
    { Future jobs have a single producer. Their owned buffers remain immutable
      to the caller until TryTake succeeds, even when a slot is invalidated. }
    function TrySubmit(Kind:TRiderFrameWorkKind;Frame:QWord;Calculate:TThreadMethod):Boolean;
    function TryTake(Frame:QWord):Boolean;
    function Failed:Boolean;
    property Pending: Boolean read FPending;
  end;

type TRiderFrameWorkStats=record
  Jobs:array[TRiderFrameWorkKind] of QWord;
  Issued,Collected,Skipped,NotReady,Errors,Rejected,BlockingCalls,PeakInFlight,MaxAge:QWord;
  WaitMs,WorkMs:array[TRiderFrameWorkKind] of Double;
end;
function RiderFrameWorkersEnabled: Boolean;
procedure PrepareFrameWorkers;
var RideVisualUpdate:Boolean=False;
function FutureFramesEnabled:Boolean;
procedure RejectFrameResult;
procedure ResetRiderFrameStats(Measure:Boolean);
function ReadRiderFrameStats:TRiderFrameWorkStats;
implementation
uses Math{$ifdef Android},CTypes{$endif};

{$ifdef Android}
{ Bionic bits/sysconf.h, _SC_NPROCESSORS_ONLN. The 3.2.2 Android RTL
  may report only one processor even on an eight-core device. }
function AndroidSysconf(Name:cint):clong;cdecl;external 'c' name 'sysconf';
{$endif}
function OnlineCores:Integer;
{$ifdef Android}var N:clong;{$endif}
begin
  Result:=TThread.ProcessorCount;
  {$ifdef Android}
  N:=AndroidSysconf($0061);
  if (N>0) and (N<=High(Integer)) then Result:=N;
  {$endif}
end;

type
  TRiderFrameWorker = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  Workers: array[0..2] of TRiderFrameWorker;
  Lock: TRTLCriticalSection;
  Wake: TEvent;
  First, Last: TRiderFrameTask;
  Enabled, Stopping, Profiling, Pipeline: Boolean;
  FutureCount:LongInt;
  TestDelay,WorkerCount:Integer;
  Generation:QWord;
  Stats:TRiderFrameWorkStats;
threadvar
  InFrameWorker:Boolean;

procedure ResetRiderFrameStats(Measure:Boolean);
begin
  EnterCriticalSection(Lock);
  try
    Profiling:=Measure;Inc(Generation);Stats:=Default(TRiderFrameWorkStats);
  finally LeaveCriticalSection(Lock) end;
end;

function ReadRiderFrameStats:TRiderFrameWorkStats;
begin
  EnterCriticalSection(Lock);
  try Result:=Stats finally LeaveCriticalSection(Lock) end;
end;

function RiderFrameWorkersEnabled: Boolean;
begin
  Result := Enabled and not InFrameWorker;
end;

function FutureFramesEnabled:Boolean;
begin Result:=Pipeline and RiderFrameWorkersEnabled end;

procedure RejectFrameResult;
begin if Profiling then Inc(Stats.Rejected) end;

procedure StartWorkersLocked;
var I:Integer;
begin
  if (Workers[0]=nil) and not Stopping then
    for I:=0 to WorkerCount-1 do
      Workers[I]:=TRiderFrameWorker.Create(False);
end;

procedure PrepareFrameWorkers;
begin
  if not FutureFramesEnabled or (Workers[0]<>nil) then Exit;
  EnterCriticalSection(Lock);
  try StartWorkersLocked finally LeaveCriticalSection(Lock) end;
end;

procedure TRiderFrameWorker.Execute;
var Task: TRiderFrameTask;Started:TTimerResult;
begin
  InFrameWorker:=True;
  while True do begin
    Wake.WaitFor(INFINITE);
    EnterCriticalSection(Lock);
    try
      Task := First;
      if Task <> nil then begin
        First := Task.FNext;
        Task.FNext := nil;
        if First=nil then Last:=nil else Wake.SetEvent;
        if Stopping then Wake.SetEvent;
      end else if Stopping then begin Wake.SetEvent;Exit end;
    finally
      LeaveCriticalSection(Lock);
    end;
    if Task = nil then Continue;
    if Task.FTimed then Started:=Timer;
    try
      if Task.FFuture and (TestDelay<>0) then Sleep(TestDelay);
      Task.FCalculate();
    except
      on E: Exception do Task.FError := E.ClassName + ': ' + E.Message;
      else Task.FError := 'Unknown character worker failure';
    end;
    if Task.FTimed then Task.FWorkMs:=1000*TimerSeconds(Timer,Started);
    { The release store must be the worker's last access. No event reset,
      lock acquisition or wait is needed when the scene polls a result. }
    if Task.FFuture then begin
      InterlockedDecrement(FutureCount);
      { State 2 transfers the final notification to owner shutdown.
        State 0 publishes the result and releases our last reference. }
      if InterlockedExchange(Task.FReady,1)=2 then Task.FDone.SetEvent;
    end else Task.FDone.SetEvent;
  end;
end;

constructor TRiderFrameTask.Create;
begin
  inherited;
  FDone := TEvent.Create(nil, True, False, '');
end;

procedure TRiderFrameTask.Submit(Kind: TRiderFrameWorkKind; Calculate: TThreadMethod);
begin
  if FPending then raise EInvalidOperation.Create('Character task already pending');
  if not RiderFrameWorkersEnabled then begin Calculate(); Exit end;
  FFuture:=False;
  FDone.ResetEvent;
  FError := '';
  FCalculate := Calculate;
  EnterCriticalSection(Lock);
  try
    StartWorkersLocked;
    FTimed:=Profiling;FGeneration:=Generation;FKind:=Kind;
    if FTimed then Inc(Stats.Jobs[Kind]);
    FPending:=True;
    if Last = nil then First := Self else Last.FNext := Self;
    Last := Self;
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function TRiderFrameTask.TrySubmit(Kind:TRiderFrameWorkKind;Frame:QWord;Calculate:TThreadMethod):Boolean;
var N,Limit:Integer;
begin
  Result:=False;
  if FPending or not FutureFramesEnabled or (Workers[0]=nil) then Exit;
  { Reserve space for the camera subject even when every crowd slot changes.
    Deliberately keep the existing pool, with a bounded nonblocking producer. }
  Limit:=4*WorkerCount;
  if Kind<>fwCycling then Dec(Limit);
  if (InterlockedCompareExchange(FutureCount,0,0)>=Limit) or
     (TryEnterCriticalSection(Lock)=0) then begin
    if Profiling then Inc(Stats.Skipped);
    Exit;
  end;
  try
    if Stopping then Exit;
    if not FFuture then FDone.ResetEvent;
    FFuture:=True;FIssued:=Frame;FReady:=0;FError:='';FCalculate:=Calculate;
    FTimed:=Profiling;FGeneration:=Generation;FKind:=Kind;FPending:=True;
    N:=InterlockedIncrement(FutureCount);
    if FTimed then begin
      Inc(Stats.Jobs[Kind]);Inc(Stats.Issued);
      if N>Stats.PeakInFlight then Stats.PeakInFlight:=N;
    end;
    if Kind=fwCycling then begin
      FNext:=First;First:=Self;if Last=nil then Last:=Self;
    end else begin
      FNext:=nil;
      if Last=nil then First:=Self else Last.FNext:=Self;
      Last:=Self;
    end;
    Wake.SetEvent;
    Result:=True;
  finally LeaveCriticalSection(Lock) end;
end;

function TRiderFrameTask.TryTake(Frame:QWord):Boolean;
begin
  Result:=FPending and FFuture and (Frame>FIssued) and
    (InterlockedCompareExchange(FReady,0,0)<>0);
  if not Result then begin
    if Profiling and FPending then Inc(Stats.NotReady);
    Exit;
  end;
  FPending:=False;
  if FTimed and (FGeneration=Generation) and Profiling then begin
    Inc(Stats.Collected);
    if FError<>'' then Inc(Stats.Errors);
    Stats.WorkMs[FKind]:=Stats.WorkMs[FKind]+FWorkMs;
    if Frame-FIssued>Stats.MaxAge then Stats.MaxAge:=Frame-FIssued;
  end;
end;

function TRiderFrameTask.Failed:Boolean;
begin Result:=not FPending and (FError<>'') end;

procedure TRiderFrameTask.Finish;
var Started:TTimerResult;WaitMs:Double;
begin
  if not FPending then Exit;
  if FFuture then raise EInvalidOperation.Create('Future pose must use TryTake');
  if Profiling then Inc(Stats.BlockingCalls);
  if FTimed then Started:=Timer;
  if FDone.WaitFor(INFINITE) <> wrSignaled then
    raise EInvalidOperation.Create('Character task completion failed');
  FPending := False;
  if FTimed then begin
    WaitMs:=1000*TimerSeconds(Timer,Started);
    EnterCriticalSection(Lock);
    try
      if FGeneration=Generation then begin
        Stats.WorkMs[FKind]:=Stats.WorkMs[FKind]+FWorkMs;
        Stats.WaitMs[FKind]:=Stats.WaitMs[FKind]+WaitMs;
      end;
    finally LeaveCriticalSection(Lock) end;
  end;
  if FError <> '' then raise EInvalidOperation.Create(FError);
end;

destructor TRiderFrameTask.Destroy;
begin
  { Only final shutdown of the owner can join a pending numeric snapshot.
    Hidden and recycled actors invalidate the version without freeing it. }
  if FPending then begin
    if not FFuture or (InterlockedExchange(FReady,2)=0) then begin
      if Profiling then Inc(Stats.BlockingCalls);
      FDone.WaitFor(INFINITE);
    end;
  end;
  FDone.Free;
  inherited;
end;

procedure StopWorkers;
var I: Integer;
begin
  EnterCriticalSection(Lock);
  try Stopping:=True;Wake.SetEvent finally LeaveCriticalSection(Lock) end;
  for I := 0 to High(Workers) do Workers[I].Free;
  Wake.Free;
  DoneCriticalSection(Lock);
end;

initialization
  WorkerCount:=EnsureRange(OnlineCores-1,0,Length(Workers));
  Enabled := (WorkerCount>0) and (GetEnvironmentVariable('REZVIVO_CHARACTER_WORKERS') <> '0');
  Pipeline:=GetEnvironmentVariable('REZVIVO_FRAME_PIPELINE')<>'0';
  if GetEnvironmentVariable('REZVIVO_TEST_NO_HARDWARE')='1' then
    TestDelay:=EnsureRange(StrToIntDef(GetEnvironmentVariable('REZVIVO_TEST_POSE_DELAY_MS'),0),0,1000);
  InitCriticalSection(Lock);
  Wake := TEvent.Create(nil, False, False, '');
finalization
  StopWorkers;
end.

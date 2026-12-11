unit RiderFrameWorkers;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, SyncObjs, CastleTimeUtils;

type
  TRiderFrameWorkKind = (fwSpectator, fwHair, fwPose, fwParameters, fwVisibility, fwCapture, fwCycling, fwGait);
  { A single scene-thread producer owns each task and its numeric buffers.
    Finish is the hand-off before reading results or recycling the inputs. }
  TRiderFrameTask = class
  private
    FDone: TEvent;
    FNext: TRiderFrameTask;
    FCalculate: TThreadMethod;
    FError: string;
    FPending,FTimed: Boolean;
    FKind: TRiderFrameWorkKind;
    FGeneration: QWord;
    FWorkMs: Double;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(Kind: TRiderFrameWorkKind; Calculate: TThreadMethod);
    procedure Finish;
    property Pending: Boolean read FPending;
  end;

type TRiderFrameWorkStats=record
  Jobs:array[TRiderFrameWorkKind] of QWord;
  WaitMs,WorkMs:array[TRiderFrameWorkKind] of Double;
end;
function RiderFrameWorkersEnabled: Boolean;
procedure ResetRiderFrameStats(Measure:Boolean);
function ReadRiderFrameStats:TRiderFrameWorkStats;
implementation
uses Math;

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
  Enabled, Stopping, Profiling: Boolean;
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
      Task.FCalculate();
    except
      on E: Exception do Task.FError := E.ClassName + ': ' + E.Message;
      else Task.FError := 'Unknown character worker failure';
    end;
    if Task.FTimed then Task.FWorkMs:=1000*TimerSeconds(Timer,Started);
    Task.FDone.SetEvent;
  end;
end;

constructor TRiderFrameTask.Create;
begin
  inherited;
  FDone := TEvent.Create(nil, True, False, '');
end;

procedure TRiderFrameTask.Submit(Kind: TRiderFrameWorkKind; Calculate: TThreadMethod);
var I: Integer;
begin
  if FPending then raise EInvalidOperation.Create('Character task already pending');
  if not RiderFrameWorkersEnabled then begin Calculate(); Exit end;
  FDone.ResetEvent;
  FError := '';
  FCalculate := Calculate;
  EnterCriticalSection(Lock);
  try
    if Workers[0]=nil then
      for I:=0 to Min(High(Workers),TThread.ProcessorCount-2) do
        Workers[I]:=TRiderFrameWorker.Create(False);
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

procedure TRiderFrameTask.Finish;
var Started:TTimerResult;WaitMs:Double;
begin
  if not FPending then Exit;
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
  if FPending then FDone.WaitFor(INFINITE);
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
  Enabled := (TThread.ProcessorCount > 1) and (GetEnvironmentVariable('REZVIVO_CHARACTER_WORKERS') <> '0');
  InitCriticalSection(Lock);
  Wake := TEvent.Create(nil, False, False, '');
finalization
  StopWorkers;
end.

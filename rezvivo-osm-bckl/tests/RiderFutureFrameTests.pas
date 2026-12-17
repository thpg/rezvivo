program RiderFutureFrameTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} Classes,SysUtils,SyncObjs,RiderFrameWorkers;

type
  TSample=class
    Gate,Entered,Computed:TEvent;
    Value,PauseMs:Integer;
    RaiseError:Boolean;
    procedure Calculate;
  end;

procedure TSample.Calculate;
begin
  Entered.SetEvent;
  if Gate.WaitFor(5000)<>wrSignaled then raise Exception.Create('Gate timed out');
  if RaiseError then raise Exception.Create('Test failure');
  if PauseMs>0 then Sleep(PauseMs);
  InterlockedIncrement(Value);
  Computed.SetEvent;
end;

procedure Check(Ok:Boolean;const MessageText:string);
begin
  if not Ok then raise Exception.Create(MessageText);
end;

const SlotCount=16;
var Jobs:array[0..SlotCount-1] of TRiderFrameTask;
    Sample:TSample;
    Stats:TRiderFrameWorkStats;
    I,N:Integer;
    SlowStart:QWord;

procedure Submit(Job:TRiderFrameTask;Frame:QWord;Kind:TRiderFrameWorkKind);
var Start:QWord;
begin
  Start:=GetTickCount64;
  while not Job.TrySubmit(Kind,Frame,@Sample.Calculate) do begin
    Check(GetTickCount64-Start<2000,'Unexpected queue saturation');
    Sleep(1);
  end;
end;

procedure Drain(Job:TRiderFrameTask;Frame:QWord);
var Start:QWord;
begin
  Start:=GetTickCount64;
  while not Job.TryTake(Frame) do begin
    Check(GetTickCount64-Start<3000,'No published result');
    Sleep(1);
  end;
  Check(not Job.Pending,'Slot still busy after acquire');
  Check(not Job.TryTake(Frame+1),'Same result consumed twice');
end;

begin
  Writeln('RTL cores ',TThread.ProcessorCount,' pool enabled ',RiderFrameWorkersEnabled);
  if not FutureFramesEnabled then begin Writeln('SKIP worker pool disabled');Halt(0) end;
  PrepareFrameWorkers;
  ResetRiderFrameStats(True);
  Sample:=TSample.Create;
  Sample.Gate:=TEvent.Create(nil,True,False,'');
  Sample.Entered:=TEvent.Create(nil,True,False,'');
  Sample.Computed:=TEvent.Create(nil,True,False,'');
  try
    for I:=0 to High(Jobs) do Jobs[I]:=TRiderFrameTask.Create;
    Submit(Jobs[0],10,fwGait);
    Check(Sample.Entered.WaitFor(2000)=wrSignaled,'Worker did not start');
    Check(not Jobs[0].TrySubmit(fwGait,11,@Sample.Calculate),'Overwrote a running task');
    SlowStart:=GetTickCount64;
    for I:=11 to 35 do begin
      Check(not Jobs[0].TryTake(I),'Consumed unfinished task');
      Sleep(10);
    end;
    Check(GetTickCount64-SlowStart<3000,'Scene stalled on a late worker');
    Sample.Gate.SetEvent;
    Drain(Jobs[0],36);
    Check((Sample.Value=1) and not Jobs[0].Failed,'Lost delayed result');

    Sample.Computed.ResetEvent;
    Submit(Jobs[0],40,fwHair);
    Check(Sample.Computed.WaitFor(2000)=wrSignaled,'Fast worker did not run');
    Sleep(20);
    Check(not Jobs[0].TryTake(40),'Consumed output in submission frame');
    Drain(Jobs[0],41);
    Check(Sample.Value=2,'Fast result differs');
    Sample.RaiseError:=True;
    Submit(Jobs[0],42,fwCycling);
    Drain(Jobs[0],43);
    Check(Jobs[0].Failed,'Failed job reported success');
    Sample.RaiseError:=False;
    Submit(Jobs[0],44,fwGait);
    Drain(Jobs[0],45);
    Check((Sample.Value=3) and not Jobs[0].Failed,'Failed slot cannot be reused');

    Sample.Gate.ResetEvent;
    N:=0;
    for I:=0 to High(Jobs)-1 do
      if Jobs[I].TrySubmit(fwSpectator,50,@Sample.Calculate) then Inc(N);
    Check(N<High(Jobs),'Unbounded work queue');
    Submit(Jobs[High(Jobs)],50,fwCycling);
    Sample.Gate.SetEvent;
    for I:=0 to High(Jobs) do
      if Jobs[I].Pending then begin
        Drain(Jobs[I],51);
        Check(not Jobs[I].Failed,'Overflow task failed');
      end;
    Stats:=ReadRiderFrameStats;
    Check((Stats.Issued=Stats.Collected) and (Stats.Errors=1) and
      (Stats.BlockingCalls=0) and (Stats.Skipped>0) and (Stats.MaxAge=26) and
      (Stats.PeakInFlight<=12),'Invalid future frame accounting');
    { Close with a calculation already in progress. This is the only point
      at which releasing the storage may wait. A previously signaled legacy
      event must not release the buffer while its writer is still running. }
    ResetRiderFrameStats(False);
    Jobs[0].Submit(fwPose,@Sample.Calculate);
    Jobs[0].Finish;
    Sample.Entered.ResetEvent;
    Sample.Computed.ResetEvent;
    Sample.PauseMs:=40;
    Submit(Jobs[0],52,fwGait);
    Check(Sample.Entered.WaitFor(2000)=wrSignaled,'Closing worker did not start');
    FreeAndNil(Jobs[0]);
    Check(Sample.Computed.WaitFor(0)=wrSignaled,'Freed live numeric snapshot');
    Writeln('PASS future frames, delayed worker, bounded queue, recovery and shutdown. Peak ',Stats.PeakInFlight);
  finally
    Sample.Gate.SetEvent;
    for I:=0 to High(Jobs) do Jobs[I].Free;
    Sample.Gate.Free;Sample.Computed.Free;Sample.Entered.Free;
    Sample.Free;
  end;
end.

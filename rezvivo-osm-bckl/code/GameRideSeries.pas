{ Ride history data in elapsed milliseconds. Stopped time remains on the
  axis. A missing channel never masquerades as a zero-watt sample. }
unit GameRideSeries;
{$mode objfpc}{$H+}{$codepage UTF8}
interface

uses Classes, SysUtils, GameSensorLog;

type
  TRideMetric = (rcPower,rcSecond,rcTarget,rcDiff,rcHeart,rcCadence,
    rcSpeed,rcGrade,rcAlt,rcDistance,rcWork,rcTemp,rcCalories,
    rcResistance,rcAvgPower,rcAvgCadence,rcDeviceTime,rcMoving);
  TRideMetrics = set of TRideMetric;
  TChartSample = record
    Time:Integer;
    Cut:Boolean;
    Value:array[TRideMetric] of Single;
  end;
  TChartSamples=array of TChartSample;
  TChartSpan=record Start,Stop:Integer end;
  TChartInterval=record Time,Number:Integer end;
  TChartIndices=array of Integer;
  TActivitySeries=class
  private
    FCount,FStopped:Integer;
    FSourcePositive:TRideMetrics;
    FPausedBefore:array of Integer;
    FPrevActive,FJournal:Boolean;
    FWork,FPrevTime:Double;
    FPrevPower:Word;
    function FindPause(Time:Integer):Integer;
    procedure Append(const Row:TChartSample);
    procedure VisitRow(const Row:TSensorSessionRecord);
    procedure Timer(AtTime:Integer;Active:Boolean);
    procedure Interval(AtTime,Number:Integer);
    procedure Finish;
  public
    Samples:TChartSamples;
    Pauses:array of TChartSpan;
    Steps:array of TChartInterval;
    Duration:Integer;
    EstimatedWork:Boolean;
    Available:TRideMetrics;
    property IsJournal:Boolean read FJournal;
    function TimerAt(Time:Integer):Integer;
    constructor Create;
    class function Load(const Journal:string):TActivitySeries;static;
    function Lower(Time:Integer):Integer;
    function Near(Time:Integer):Integer;
    function Paused(Time:Integer):Boolean;
    function StepAt(Time:Integer):Integer;
    function StepRange(Index:Integer):TChartSpan;
    function Trace(Metric:TRideMetric;FromTime,ToTime,Pixels:Integer):TChartIndices;
  end;

  { Kept on the history page to survive a resize or an asynchronous refresh
    of the map and upload status. Data belongs to the page, not the canvas. }
  TRideChartWindow=class
  public
    Series:TActivitySeries;
    Active:TRideMetrics;
    First,Last,Cursor:Integer;
    Pinned:Boolean;
    constructor Create(Data:TActivitySeries);
    destructor Destroy;override;
    function Span:Integer;
    function Minimum:Integer;
    function Defaults:TRideMetrics;
    procedure Toggle(M:TRideMetric);
    procedure Select(Start,Size:Integer;Pan:Boolean=False);
    procedure Zoom(Factor:Single;Center:Integer);
    procedure ShowStep(Index:Integer);
    procedure Move(Dir:Integer);
  end;

  TRideChartReader=class(TThread)
  private
    FPath:string;
    FData:TActivitySeries;
    FComplete:LongInt;
  protected
    procedure Execute;override;
  public
    constructor Create(const Path:string);
    destructor Destroy;override;
    function Take:TActivitySeries;
    procedure Abandon;
  end;

const
  NoReading=-1000000000;
  PowerGroup=[rcPower,rcSecond,rcTarget];
  DefaultMetrics=PowerGroup+[rcHeart,rcCadence,rcSpeed,rcGrade];
  ChartDigits:array[TRideMetric]of Byte=(0,0,0,0,0,0,1,1,1,2,1,1,0,1,0,0,0,0);

function ChartClock(Millis:Integer):string;

implementation

uses Math, FitFile;

const
  MaxDuration=14*86400000;
  GapLimit=2500;

function ChartClock(Millis:Integer):string;
var S:Integer;
begin
  S:=Max(0,Millis div 1000);
  Result:=Format('%.2d:%.2d',[(S div 60)mod 60,S mod 60]);
  if S>=3600 then Result:=IntToStr(S div 3600)+':'+Result;
end;

function EmptySample(AtTime:Integer):TChartSample;
var M:TRideMetric;
begin
  Result.Time:=AtTime;Result.Cut:=False;
  for M:=Low(M) to High(M) do Result.Value[M]:=NoReading;
end;

constructor TActivitySeries.Create;
begin inherited;FStopped:=-1 end;

procedure TActivitySeries.Timer(AtTime:Integer;Active:Boolean);
var N:Integer;
begin
  if (AtTime<0) or (AtTime>MaxDuration) then Exit;
  if not Active then begin
    if FStopped<0 then FStopped:=AtTime;
    Exit;
  end;
  if (FStopped>=0) and (AtTime>FStopped) then begin
    N:=Length(Pauses);
    if (N>0) and (Pauses[N-1].Stop>=FStopped) then
      Pauses[N-1].Stop:=Max(AtTime,Pauses[N-1].Stop)
    else begin
      SetLength(Pauses,N+1);
      Pauses[N].Start:=FStopped;Pauses[N].Stop:=AtTime;
    end;
  end;
  FStopped:=-1;
end;

procedure TActivitySeries.Interval(AtTime,Number:Integer);
var N:Integer;
begin
  N:=Length(Steps);
  if (Number<0) or (Number>65534) or (AtTime<0) or (AtTime>MaxDuration) then Exit;
  if N>0 then begin
    if Steps[N-1].Time>AtTime then Exit;
    if Steps[N-1].Time=AtTime then begin Steps[N-1].Number:=Number;Exit end;
    if Steps[N-1].Number=Number then Exit;
  end;
  SetLength(Steps,N+1);
  Steps[N].Time:=AtTime;Steps[N].Number:=Number;
end;

procedure TActivitySeries.Append(const Row:TChartSample);
begin
  if (Row.Time<0) or (Row.Time>MaxDuration) then Exit;
  if FCount>0 then begin
    if Row.Time<Samples[FCount-1].Time then Exit;
    if Row.Time=Samples[FCount-1].Time then Dec(FCount);
  end;
  if FCount>=2000000 then raise EReadError.Create('Too many ride samples');
  if Length(Samples)<=FCount then SetLength(Samples,Max(1024,FCount*2));
  Samples[FCount]:=Row;
  Inc(FCount);
end;

procedure TActivitySeries.VisitRow(const Row:TSensorSessionRecord);
var P:TChartSample;AtTime:Integer;Dt:Double;
begin
  if Row.ElapsedSec>MaxDuration/1000 then Exit;
  AtTime:=Round(Row.ElapsedSec*1000);
  Duration:=Max(Duration,AtTime);
  Dt:=Row.ElapsedSec-FPrevTime;
  if FPrevActive and (Dt>0) and (Dt<=GapLimit/1000) and (FPrevPower<>$FFFF) then
    FWork:=FWork+FPrevPower*Dt/1000;
  FPrevTime:=Row.ElapsedSec;FPrevActive:=Row.TimerActive;FPrevPower:=Row.Power;
  if Row.HasSessionState then begin
    Timer(AtTime,Row.TimerActive);
    Interval(AtTime,Row.Lap);
    if not Row.TimerActive then Exit;
  end;
  P:=EmptySample(AtTime);
  with P do begin
    if Row.Power<>$FFFF then Value[rcPower]:=Row.Power;
    if Row.HasSecondaryPower then Value[rcSecond]:=Row.SecondaryPower;
    if Row.HasSessionState and (Row.TargetWatts<>$FFFF) then Value[rcTarget]:=Row.TargetWatts;
    if Row.HeartRate in [1..254] then Value[rcHeart]:=Row.HeartRate;
    if Row.Cadence<255 then Value[rcCadence]:=Row.Cadence;
    Value[rcSpeed]:=Row.SpeedKmh;
    Value[rcGrade]:=Row.SlopePct;
    Value[rcDistance]:=Row.DistanceM/1000;
    Value[rcWork]:=FWork;
    with Row.Extras do if Present then begin
      if AvgPower<>$FFFF then Value[rcAvgPower]:=AvgPower;
      if AvgCadence<>$FF then Value[rcAvgCadence]:=AvgCadence;
      if Calories<>$FFFF then Value[rcCalories]:=Calories;
      if Resistance10<>$7FFF then Value[rcResistance]:=Resistance10/10;
      if DeviceSeconds<=MaxDuration div 1000 then Value[rcDeviceTime]:=DeviceSeconds;
      if Moving in [0,1] then Value[rcMoving]:=Moving;
    end;
  end;
  Append(P);
end;

procedure TActivitySeries.Finish;
var I,J,FinishTime:Integer;M:TRideMetric;KJ:Double;SameAverage:Boolean;
begin
  SetLength(Samples,FCount);
  if FCount=0 then Exit;
  Duration:=Max(1,Max(Duration,Samples[FCount-1].Time));
  Timer(Duration,True);
  SetLength(FPausedBefore,Length(Pauses)+1);
  for I:=0 to High(Pauses) do
    FPausedBefore[I+1]:=FPausedBefore[I]+Pauses[I].Stop-Pauses[I].Start;
  while (Length(Steps)>0) and (Steps[High(Steps)].Time>=Duration) do
    SetLength(Steps,High(Steps));
  { Loading or restarting a workout can advance the journal lap while
    the timer is stopped. Keep the pause on the timeline, but never offer
    an empty interval or expose internal counter jumps as step numbers. }
  J:=0;
  for I:=0 to High(Steps) do begin
    if I=High(Steps) then FinishTime:=Duration else FinishTime:=Steps[I+1].Time;
    if TimerAt(FinishTime)<=TimerAt(Steps[I].Time) then Continue;
    Steps[J]:=Steps[I];
    if (J=0) and Paused(Steps[J].Time) then Steps[J].Time:=Pauses[FindPause(Steps[J].Time)].Stop;
    Inc(J);
  end;
  if J<=1 then Steps:=nil else SetLength(Steps,J);
  J:=0;KJ:=0;SameAverage:=True;
  for I:=0 to FCount-1 do with Samples[I] do begin
    Cut:=I=0;
    if I>0 then begin
      while (J<Length(Pauses)) and (Pauses[J].Stop<=Samples[I-1].Time) do Inc(J);
      Cut:=(Time-Samples[I-1].Time>GapLimit) or ((J<Length(Pauses))and(Pauses[J].Start<Time));
    end;
    for M:=Low(M) to High(M) do begin
      if IsNan(Value[M]) or IsInfinite(Value[M]) or (Abs(Value[M])>1E8) then Value[M]:=NoReading;
    end;
    if (Value[rcAvgPower]<>NoReading) and (Value[rcPower]<>Value[rcAvgPower]) then SameAverage:=False;
    if Value[rcPower]<>NoReading then begin
      if Value[rcSecond]<>NoReading then Value[rcDiff]:=Value[rcSecond]-Value[rcPower];
      if not FJournal and (Value[rcWork]=NoReading) then begin
        EstimatedWork:=True;
        if not Cut then KJ:=KJ+Value[rcPower]*(Time-Samples[I-1].Time)/1000000.0;
        Value[rcWork]:=KJ;
      end;
    end;
    if Value[rcWork]<>NoReading then KJ:=Value[rcWork];
    for M:=Low(M) to High(M) do if Value[M]<>NoReading then begin
      Include(Available,M);
      if Value[M]<>0 then Include(FSourcePositive,M);
    end;
  end;
  { Unreported trainer counters are zero-filled by legacy journals. }
  Available:=Available-([rcTarget,rcAvgPower,rcAvgCadence,rcCalories,rcResistance,rcDeviceTime,
    rcDistance,rcWork,rcSpeed,rcMoving]-FSourcePositive);
  if SameAverage then Exclude(Available,rcAvgPower);
end;

function TActivitySeries.Lower(Time:Integer):Integer;
var Hi,Mid:Integer;
begin
  Result:=0;Hi:=Length(Samples);
  while Result<Hi do begin
    Mid:=(Result+Hi) div 2;
    if Samples[Mid].Time<Time then Result:=Mid+1 else Hi:=Mid;
  end;
end;

function TActivitySeries.FindPause(Time:Integer):Integer;
var Lo,Hi,Mid:Integer;
begin
  Lo:=0;Hi:=Length(Pauses);
  while Lo<Hi do begin
    Mid:=(Lo+Hi) div 2;
    if Pauses[Mid].Stop<=Time then Lo:=Mid+1 else Hi:=Mid;
  end;
  Result:=Lo;
end;

function TActivitySeries.Paused(Time:Integer):Boolean;
var I:Integer;
begin
  I:=FindPause(Time);
  Result:=(I<Length(Pauses)) and (Pauses[I].Start<=Time);
end;

function TActivitySeries.TimerAt(Time:Integer):Integer;
var I:Integer;
begin
  Result:=EnsureRange(Time,0,Duration);
  if Length(Pauses)=0 then Exit;
  I:=FindPause(Result);
  if I<Length(Pauses) then Result:=Min(Result,Pauses[I].Start);
  Dec(Result,FPausedBefore[I]);
end;

function TActivitySeries.Near(Time:Integer):Integer;
begin
  if (Length(Samples)=0) or Paused(Time) then Exit(-1);
  Result:=Min(High(Samples),Lower(Time));
  if(Result>0)and (Time-Samples[Result-1].Time<Samples[Result].Time-Time) then Dec(Result);
  if Abs(Time-Samples[Result].Time)>GapLimit div 2 then Result:=-1;
end;

function TActivitySeries.StepAt(Time:Integer):Integer;
var A,B,M:Integer;
begin
  A:=0;B:=Length(Steps);
  while A<B do begin
    M:=(A+B) div 2;
    if Steps[M].Time<=Time then A:=M+1 else B:=M;
  end;
  Result:=A-1;
end;

function TActivitySeries.StepRange(Index:Integer):TChartSpan;
begin
  Result.Start:=0;Result.Stop:=Duration;
  if (Index<0) or (Index>=Length(Steps)) then Exit;
  Result.Start:=Steps[Index].Time;
  if Index<High(Steps) then Result.Stop:=Steps[Index+1].Time;
end;

{ Retain both extrema and the ends of each pixel column, in time order.
  -1 separates continuous runs. Sampling every Nth point loses brief peaks. }
function TActivitySeries.Trace(Metric:TRideMetric;FromTime,ToTime,Pixels:Integer):TChartIndices;
var I,J,Col,NewCol,N,First,Last,HiPt,LoPt:Integer;V:Single;OutList:TChartIndices;
  procedure Add(K:Integer);
  begin
    if (N>0) and (OutList[N-1]=K) then Exit;
    if N>=Length(OutList) then SetLength(OutList,Max(256,N*2));
    OutList[N]:=K;Inc(N);
  end;
  procedure Flush;
  begin
    if First<0 then Exit;
    Add(First);Add(Min(HiPt,LoPt));Add(Max(HiPt,LoPt));Add(Last);
    First:=-1;
  end;
begin
  Result:=nil;
  if (ToTime<=FromTime) or (Pixels<=0) or not (Metric in Available) then Exit;
  N:=0;Col:=-1;First:=-1;J:=Lower(ToTime+1);
  Last:=0;HiPt:=0;LoPt:=0;
  for I:=Lower(FromTime) to J-1 do begin
    V:=Samples[I].Value[Metric];
    if Samples[I].Cut or (V=NoReading) then begin
      Flush;
      if N>0 then Add(-1);
    end;
    if V=NoReading then Continue;
    NewCol:=(Int64(Samples[I].Time-FromTime)*Pixels) div (ToTime-FromTime);
    if NewCol<>Col then Flush;
    if First<0 then begin First:=I;LoPt:=I;HiPt:=I;Col:=NewCol end;
    if V<Samples[LoPt].Value[Metric] then LoPt:=I;
    if V>Samples[HiPt].Value[Metric] then HiPt:=I;
    Last:=I;
  end;
  Flush; SetLength(OutList,N);Result:=OutList;
end;

{ FIT fallback for rides whose original CSV is no longer on this device.
  DataStart and all offsets below have been checked by TFitFile. Developer
  identifiers are scoped to their data index, never assumed by position. }
type
  TExtraKind=(fkNone,fkSecond,fkTarget,fkLap,fkElapsed,fkAvgPower,fkAvgCadence,
    fkResistance,fkDeviceTime,fkMoving,fkWork);
  TChartFit=class(TFitFile)
  private
    FChart:TActivitySeries;
    FOrigin:LongWord;
    FExtra:array[Word] of TExtraKind;
    FResistanceScale:Byte;
    FLaps:array of Integer;
    procedure MessageData(const Def:TFitMessageDef;Pos:Integer;
      Timestamp:LongWord;Values:PFitActivityRecord);
  public
    function ReadChart(const Path:string;Data:TActivitySeries):Boolean;
  end;

procedure TChartFit.MessageData(const Def:TFitMessageDef;Pos:Integer;
  Timestamp:LongWord;Values:PFitActivityRecord);
const Names:array[TExtraKind]of string=('','secondary_power','target_power',
  'interval_index','journal_elapsed_ms','avg_power','avg_cadence',
  'resistance_level','trainer_elapsed_s','is_moving','work_j');
var
  I,J,A,B,K,StartAt,AtTime,Offset,Size,Count:Integer;
  T:Int64;
  Kind:TExtraKind;
  Dev:array[TExtraKind] of Int64;
  DevName:string;
  P:TChartSample;
  Level:Integer;
  function Unsigned(At,Bytes:Integer):Int64;
  begin
    Result:=-1;
    case Bytes of
      1:if FBuf[At]<>255 then Result:=FBuf[At];
      2:begin Result:=ReadU16At(At,Def.BigEndian);if Result=$FFFF then Result:=-1 end;
      4:begin Result:=ReadU32At(At,Def.BigEndian);if Result=4294967295 then Result:=-1 end;
    end;
  end;
  function Field(ID:Byte):Int64;
  var N:Integer;
  begin
    for N:=0 to High(Def.Fields) do if Def.Fields[N].FieldNum=ID then
      Exit(Unsigned(Pos+Def.Fields[N].Offset,Def.Fields[N].Size));
    Result:=-1;
  end;
  procedure SetExtra(Key:TExtraKind;M:TRideMetric);
  begin if Dev[Key]>=0 then P.Value[M]:=Dev[Key] end;
begin
  if Def.GlobalMsgNum=206 then begin
    A:=Field(0);B:=Field(1);
    if not ((A in [0..254]) and (B in [0..254])) then Exit;
    K:=A*256+B;FExtra[K]:=fkNone;
    for I:=0 to High(Def.Fields) do if Def.Fields[I].FieldNum=3 then begin
      DevName:='';
      for J:=0 to Min(64,Def.Fields[I].Size)-1 do begin
        A:=FBuf[Pos+Def.Fields[I].Offset+J]; if A=0 then Break;
        DevName:=DevName+Chr(A);
      end;
      for Kind:=fkSecond to High(Kind) do if DevName=Names[Kind] then FExtra[K]:=Kind;
      if FExtra[K]=fkResistance then FResistanceScale:=EnsureRange(Field(6),1,254);
    end;
    Exit;
  end;
  if Def.GlobalMsgNum=18 then begin
    T:=Field(7);
    if (T>0) and (T<=MaxDuration) then FChart.Duration:=T;
    Exit;
  end;
  if Def.GlobalMsgNum=19 then begin
    T:=Field(2);
    if (FOrigin>0) and (T>=FOrigin) and (T-FOrigin<=MaxDuration div 1000) then begin
      Count:=Length(FLaps);SetLength(FLaps,Count+1);FLaps[Count]:=(T-FOrigin)*1000;
    end;
    Exit;
  end;
  if not (Def.GlobalMsgNum in [20,21]) or (Timestamp=0) or (Timestamp=$FFFFFFFF) then Exit;
  for Kind:=Low(Kind) to High(Kind) do Dev[Kind]:=-1;
  Level:=$7FFF;
  Offset:=Pos+Def.DataSize;
  for I:=0 to Integer(Def.DevCount)-1 do begin
    StartAt:=Def.DevHeader+3*I;
    K:=Integer(FBuf[StartAt+2])*256+FBuf[StartAt];
    Size:=FBuf[StartAt+1];
    if (FExtra[K]=fkResistance) and (Size=2) then
      Level:=SmallInt(ReadU16At(Offset,Def.BigEndian))
    else if FExtra[K]<>fkNone then Dev[FExtra[K]]:=Unsigned(Offset,Size);
    Inc(Offset,Size);
  end;
  if FOrigin=0 then FOrigin:=Timestamp;
  T:=(Int64(Timestamp)-FOrigin)*1000;
  if Dev[fkElapsed]>=0 then T:=Dev[fkElapsed];
  if (T<0) or (T>MaxDuration) then Exit;
  AtTime:=T;
  if Def.GlobalMsgNum=21 then begin
    if Field(0)=0 then begin
      A:=Field(1);
      if A in [0,1,4,8,9] then FChart.Timer(AtTime,A=0);
    end;
    if (Dev[fkLap]>=0) and (Dev[fkLap]<65535) then FChart.Interval(AtTime,Dev[fkLap]);
    Exit;
  end;
  if Values=nil then Exit;
  P:=EmptySample(AtTime);
  with Values^ do begin
    if Power<>$FFFF then P.Value[rcPower]:=Power;
    if HeartRate in [1..254] then P.Value[rcHeart]:=HeartRate;
    if Cadence<>255 then P.Value[rcCadence]:=Cadence;
    if Grade<>$7FFF then P.Value[rcGrade]:=Grade/100;
    if Speed<>$FFFFFFFF then P.Value[rcSpeed]:=Speed*0.0036;
    if Distance>=0 then P.Value[rcDistance]:=Distance/1000;
    if Altitude<>$FFFFFFFF then P.Value[rcAlt]:=Altitude/5-500;
    if Temperature<>127 then P.Value[rcTemp]:=Temperature;
  end;
  T:=Field(33);if T>=0 then P.Value[rcCalories]:=T;
  T:=Field(10);if T>=0 then P.Value[rcResistance]:=T;
  T:=Field(53);if (T>=0) and (P.Value[rcCadence]<>NoReading) then
    P.Value[rcCadence]:=P.Value[rcCadence]+T/128;
  SetExtra(fkSecond,rcSecond); SetExtra(fkTarget,rcTarget);
  SetExtra(fkAvgPower,rcAvgPower);SetExtra(fkAvgCadence,rcAvgCadence);
  if Level<>$7FFF then P.Value[rcResistance]:=Level/Max(1,FResistanceScale)
  else SetExtra(fkResistance,rcResistance);
  if Dev[fkDeviceTime]<=MaxDuration div 1000 then SetExtra(fkDeviceTime,rcDeviceTime);
  if Dev[fkWork]>=0 then P.Value[rcWork]:=Dev[fkWork]/1000;
  SetExtra(fkMoving,rcMoving);
  FChart.Append(P);
end;

function TChartFit.ReadChart(const Path:string;Data:TActivitySeries):Boolean;
var I:Integer;
begin
  FChart:=Data;
  FActivityVisitor:=@MessageData;
  Result:=LoadFromFile(Path) and (Data.FCount>0);
  if Result and (Length(Data.Steps)=0) and (Length(FLaps)>1) then
    for I:=0 to High(FLaps) do Data.Interval(FLaps[I],I);
end;

class function TActivitySeries.Load(const Journal:string):TActivitySeries;
var F:TChartFit;Path:string;Good:Boolean;
begin
  Result:=nil;
  if Journal='' then Exit;
  Path:=ChangeFileExt(Journal,'.fit');
  try
    if SameText(ExtractFileExt(Journal),'.csv') and FileExists(Journal) then begin
      Result:=TActivitySeries.Create;
      Result.FJournal:=True;
      try
        TSensorLog.VisitSession(Journal,@Result.VisitRow);
        Result.Finish;
        if Result.Available<>[] then Exit;
      except
        on E:EReadError do ;
        on E:EFOpenError do ;
      end;
      FreeAndNil(Result);
    end;
    if FileExists(Path) then begin
      Result:=TActivitySeries.Create;
      F:=TChartFit.Create;
      try Good:=F.ReadChart(Path,Result) finally F.Free end;
      if Good then Result.Finish;
      if Result.Available=[] then FreeAndNil(Result);
    end;
  except
    FreeAndNil(Result);raise;
  end;
end;

constructor TRideChartWindow.Create(Data:TActivitySeries);
begin
  inherited Create;
  Series:=Data;
  Active:=Defaults;
  Last:=Data.Duration;
  Cursor:=Data.Samples[Length(Data.Samples) div 2].Time;
end;

destructor TRideChartWindow.Destroy;
begin Series.Free;inherited end;

function TRideChartWindow.Span:Integer;
begin Result:=Last-First end;

function TRideChartWindow.Minimum:Integer;
begin Result:=Min(Series.Duration,3000) end;

function TRideChartWindow.Defaults:TRideMetrics;
var M:TRideMetric;
begin
  Result:=DefaultMetrics*Series.Available;
  if Result=[] then for M:=Low(M) to High(M) do
    if M in Series.Available then Exit([M]);
end;

procedure TRideChartWindow.Toggle(M:TRideMetric);
begin
  if not (M in Series.Available) then Exit;
  if M in Active then begin
    if Active<>[M] then Exclude(Active,M);
  end else Include(Active,M);
end;

procedure TRideChartWindow.Select(Start,Size:Integer;Pan:Boolean);
var Prev:Integer;
begin
  Size:=EnsureRange(Size,Minimum,Series.Duration);
  Prev:=First;
  First:=EnsureRange(Start,0,Series.Duration-Size);
  Last:=First+Size;
  if Pan then Cursor:=Cursor+(First-Prev);
  Cursor:=EnsureRange(Cursor,First,Last);
end;

procedure TRideChartWindow.Zoom(Factor:Single;Center:Integer);
var Size:Integer;
begin
  Size:=EnsureRange(Round(Double(Span)*Factor),Minimum,Series.Duration);
  Select(Center-Round((Center-First)/Span*Size),Size);
end;

procedure TRideChartWindow.ShowStep(Index:Integer);
var R:TChartSpan;Size,Mid,L,H,I:Integer;
begin
  if (Index<0) or (Index>=Length(Series.Steps)) then Exit;
  R:=Series.StepRange(Index);
  Mid:=R.Start+(R.Stop-R.Start) div 2;
  Cursor:=Mid;
  { Preserve the interval bounds if the midpoint is inside a long pause.
    Prefer the closest recorded sample from the same interval. }
  if Series.Near(Mid)<0 then with Series do begin
    I:=Lower(Mid);
    L:=I-1;
    while (L>=0) and (Samples[L].Time>=R.Start) and Paused(Samples[L].Time) do Dec(L);
    if (L>=0) and (Samples[L].Time>=R.Start) then Cursor:=Samples[L].Time;
    H:=I;
    while (H<=High(Samples)) and (Samples[H].Time<R.Stop) and Paused(Samples[H].Time) do Inc(H);
    if (H<=High(Samples)) and (Samples[H].Time<R.Stop) and
       ((Cursor=Mid) or (Samples[H].Time-Mid<Mid-Cursor)) then Cursor:=Samples[H].Time;
  end;
  Size:=Max(Minimum,R.Stop-R.Start);
  Pinned:=True;
  Select(Mid-Size div 2,Size);
end;

procedure TRideChartWindow.Move(Dir:Integer);
var I:Integer;
begin
  I:=Series.Lower(Cursor+Ord(Dir>0))-Ord(Dir<0);
  Cursor:=Series.Samples[EnsureRange(I,0,High(Series.Samples))].Time;
  if (Cursor<First) or (Cursor>Last) then Select(Cursor-Span div 2,Span);
  Pinned:=True;
end;

constructor TRideChartReader.Create(const Path:string);
begin
  inherited Create(True);
  FPath:=Path;
  Start;
end;

procedure TRideChartReader.Execute;
begin
  try
    FData:=TActivitySeries.Load(FPath);
  finally
    { Older pages may be closed while a long journal is still being parsed.
      Whichever side leaves last owns destruction. No UI synchronization. }
    if InterlockedExchange(FComplete,1)=2 then FreeOnTerminate:=True;
  end;
end;

procedure TRideChartReader.Abandon;
begin if InterlockedExchange(FComplete,2)=1 then Free end;

destructor TRideChartReader.Destroy;
begin FData.Free;inherited end;

function TRideChartReader.Take:TActivitySeries;
begin
  if not Finished then Exit(nil);
  Result:=FData;FData:=nil;
end;
end.

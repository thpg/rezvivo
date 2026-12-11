unit GameLiveRideRecorder;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses GameActivitySamples, GameTransportBase, GameDeviceSensor, GameDeviceService,
  GameBLEHud, GameWorkoutHud, GamePowerAccumulator;

type
  TLiveRideRecorder = record
  private
    FClock: TActivityFrameClock;
    FSensors: array[TActivityMetric] of TDeviceSensor;
    FSessions: array[TActivityMetric] of TTransportSession;
    FSecondarySensor: TDeviceSensor;
    FSecondarySession: TTransportSession;
    FLastDistance: Double;
  public
    procedure Reset;
    { In Training Only the speed sensor supplies distance. In 3D the
      odometer belongs to physics; use its actual endpoints. }
    procedure RecordFrame(Index: Integer; Devices: TGameDeviceService;
      Hud: TBLEHudUpdater; WorkoutHud: TWorkoutHud; ZonePower: TPowerAccumulator;
      Ready, ShowWorkout, SensorDistance: Boolean; SpeedMps, Height, Grade: Double;
      var Distance: Double; EndTick: QWord);
  end;

implementation
uses SysUtils, Math, TrainerData, GameActivityAccounting, GameWorkoutPlayer,
  GameSensorLog, GameRideHistory, GameUserData;

procedure TLiveRideRecorder.Reset;
begin
  FClock.Reset;
  FillChar(FSensors,SizeOf(FSensors),0);
  FillChar(FSessions,SizeOf(FSessions),0);
  FSecondarySensor:=nil;
  FSecondarySession:=nil;
end;

procedure TLiveRideRecorder.RecordFrame(Index: Integer; Devices: TGameDeviceService;
  Hud: TBLEHudUpdater; WorkoutHud: TWorkoutHud; ZonePower: TPowerAccumulator;
  Ready, ShowWorkout, SensorDistance: Boolean; SpeedMps, Height, Grade: Double;
  var Distance: Double; EndTick: QWord);
const
  Kinds: array[TActivityMetric] of TSensorKind = (skPower,skCadence,skSpeed,skHeartRate);
var
  Sources: array[TActivityMetric] of TTransportSession;
  SecondarySource: TTransportSession;
  SecondaryWatts: Word;
  Values: array[TActivityMetric] of TActivityValue;
  M: TActivityMetric;
  Sensor: TDeviceSensor;
  FrameStart, Tick, NextChange: QWord;
  Journal: TSensorLog;
  History: TRideHistory;
  Player: TWorkoutPlayer;
  Power: TMeasuredPower;
  Data: TTrainerDataRecord;
  Accounting: TActivityAccounting;
  WasDone, WasReady, Pedaling, HasWorkout: Boolean;
  Left, Step, ActiveSeconds, ElapsedBefore, Ftp, WorldSpeed: Double;
  FrameSeconds, Consumed, StartDistance, EndDistance: Double;
  Lap, Target: Integer;
  LocalEnd: TDateTime;
  Flags: Byte;

  function SessionForInterval(Current:TDeviceSensor; var Previous:TDeviceSensor;
    var Session:TTransportSession):TTransportSession;
  begin
    Result:=Session;
    if (Current=Previous) and ((Current=nil) or (Session<>nil)) then Exit;
    Previous:=Current;
    Session:=nil;
    if (Current<>nil) and (Devices.Manager<>nil) then
      Session:=Devices.Manager.GetSession(Current.DeviceAddress);
  end;

  function PowerAt(Source:TTransportSession; AtTick:QWord; var UntilTick:QWord):Word;
  var Reading:TActivityValue;
  begin
    Result:=$FFFF;
    if Source=nil then Exit;
    Reading:=Source.ActivityValueAt(tmPower,AtTick,UntilTick);
    if Reading.Valid then Result:=Round(Reading.Value);
  end;

  procedure RecordSeconds(Duration: Double; Active: Boolean);
  begin
    if Duration<=0 then Exit;
    Consumed:=Consumed+Duration;
    if SensorDistance then begin
      if Active then Distance:=Distance+SpeedMps*Duration;
    end else
      Distance:=StartDistance+(EndDistance-StartDistance)*Min(1.0,Consumed/FrameSeconds);
    Accounting.Running:=Active;
    Accounting.Power:=Power;
    Data.Distance:=Round(Max(0.0,Distance));
    Journal.SetSessionState(Active,Lap,Target);
    Journal.LogFrame(Data,Grade,Duration,Flags,SecondaryWatts);
    History.Step(Duration,Distance,Height,Power.Watts,Ftp,Active,Power.Valid);
    Hud.UpdatePowerMetrics(Duration,Accounting,Duration,LocalEnd-(FrameSeconds-Consumed)/86400);
    if ZonePower<>nil then ZonePower.Step(Power.Watts,Duration,Active,Power.Valid);
  end;

begin
  Player:=WorkoutPlayerForRider(Index);
  WasDone:=Player.State=wsFinished;
  Journal:=SensorLogForRider(Index);
  History:=RideHistoryForRider(Index);
  WasReady:=FClock.Armed;
  FrameStart:=FClock.BeginInterval(EndTick,Ready);
  { Sessions are retained by the shared device manager until shutdown.
    A UI reassignment starts the new source at this boundary. Its earlier
    readings may have belonged to a different local participant. }
  for M:=Low(TActivityMetric) to High(TActivityMetric) do begin
    Sensor:=nil;
    if Devices<>nil then Sensor:=Devices.Sensor(Kinds[M]);
    Sources[M]:=SessionForInterval(Sensor,FSensors[M],FSessions[M]);
  end;
  Sensor:=nil;
  if Devices<>nil then Sensor:=Devices.ComparisonPowerSensor(0);
  SecondarySource:=SessionForInterval(Sensor,FSecondarySensor,FSecondarySession);
  StartDistance:=FLastDistance;
  EndDistance:=Distance;
  if FrameStart=EndTick then begin
    { Several renders can share one Windows clock tick. Keep their movement
      for the next measured interval. Rebase only across a recording break. }
    if not Ready or not WasReady then begin
      FLastDistance:=Distance;
      History.RebaseDistance(Distance);
      Journal.SetSessionState(False,Player.JournalLap,0);
      if Ready then begin
        Data:=Hud.BLEData;
        Data.Distance:=Round(Max(0.0,Distance));
        NextChange:=EndTick;
        if (FSessions[tmPower]<>nil) or (FSecondarySession<>nil) then
          Data.InstantPower:=PowerAt(FSessions[tmPower],EndTick,NextChange);
        Journal.LogFrame(Data,Grade,0,0,PowerAt(FSecondarySession,EndTick,NextChange));
      end;
    end;
    if WorkoutHud<>nil then WorkoutHud.Refresh(Ready,ShowWorkout,WasDone);
    Exit;
  end;
  FrameSeconds:=(EndTick-FrameStart)/1000.0;
  WorldSpeed:=SpeedMps;
  Ftp:=EffectiveRiderProfile(Index).FtpW;
  LocalEnd:=Now;
  Flags:=0;
  if Devices<>nil then Flags:=Devices.ActivitySourceFlags;
  Data:=Hud.BLEData;
  Tick:=FrameStart;
  Consumed:=0;
  while Tick<EndTick do begin
    NextChange:=EndTick;
    SecondaryWatts:=PowerAt(SecondarySource,Tick,NextChange);
    for M:=Low(TActivityMetric) to High(TActivityMetric) do begin
      Values[M]:=Default(TActivityValue);
      if Sources[M]<>nil then
        Values[M]:=Sources[M].ActivityValueAt(M,Tick,NextChange);
    end;
    Power:=MeasuredPower(Values[tmPower].Valid,0,Values[tmPower].Value);
    Data.InstantPower:=JournalPower(Power);
    Data.InstantCadence:=Round(Values[tmCadence].Value);
    Data.HeartRate:=Round(Values[tmHeartRate].Value);
    if SensorDistance then SpeedMps:=Values[tmSpeed].Value/3.6
    else begin
      SpeedMps:=WorldSpeed;
      { A single physics frame sampled after suspension is not evidence of
        hours spent coasting. Fresh device packets still count across stalls. }
      if (EndTick-FrameStart>3000) and not (Power.Valid or Values[tmSpeed].Valid or
        Values[tmCadence].Valid) then begin
        if Tick-FrameStart>=3000 then SpeedMps:=0
        else NextChange:=Min(NextChange,FrameStart+3000);
      end;
    end;
    Data.InstantSpeed:=SpeedMps*3.6;
    Pedaling:=WorkoutPedaling(Power.Valid,Values[tmCadence].Valid,Power.Watts,Data.InstantCadence);
    Left:=(NextChange-Tick)/1000.0;
    while Left>1e-9 do begin
      HasWorkout:=Player.State in [wsReady,wsRunning,wsPaused];
      Lap:=Player.JournalLap;
      Target:=EnsureRange(Round(Player.TargetWatts),0,65535);
      if HasWorkout then begin
        Step:=Left;
        if Player.StageRemaining>1e-7 then Step:=Min(Left,Player.StageRemaining);
        ElapsedBefore:=Player.Elapsed;
        Player.StepMeasured(Step,Pedaling,Power.Valid);
        ActiveSeconds:=EnsureRange(Player.Elapsed-ElapsedBefore,0.0,Step);
        RecordSeconds(ActiveSeconds,True);
        RecordSeconds(Step-ActiveSeconds,False);
        if (Left>Step) and (Player.State in [wsReady,wsPaused]) then begin
          RecordSeconds(Left-Step,False);
          Step:=Left;
        end;
      end else begin
        Step:=Left;
        Accounting:=ActivityAccounting(True,False,False,False,SpeedMps,Power);
        RecordSeconds(Step,Accounting.Running);
      end;
      Left:=Left-Step;
    end;
    Tick:=NextChange;
  end;
  if not SensorDistance then Distance:=EndDistance;
  FLastDistance:=Distance;
  if WorkoutHud<>nil then WorkoutHud.Refresh(Ready,ShowWorkout,WasDone);
end;
end.

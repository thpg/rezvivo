{ GameSensorLog — continuous sensor data journal in CSV format.

  Creates a file in sessions/ folder on first valid data.
  Filename: session_YYYY-MM-DD_HH-MM-SS.csv
  Writes each record as a CSV line, flushes every ~1 second.
  Registers ExitProc to flush+close on crash. }
unit GameSensorLog;

{$mode objfpc}{$H+}

interface

uses
  Classes, TrainerData, GameJournalWriter, GameActivitySource;

type
  { Compact storage for trainer counters in a decoded CSV. FIT sentinels
    keep absent measurements separate from a real reading of zero. }
  TJournalExtras = packed record
    DeviceSeconds:Cardinal;
    AvgPower,Calories:Word;
    Resistance10:SmallInt;
    AvgCadence,Moving:Byte;
    Present:Boolean;
  end;

  { Запись сессии прочитанная из CSV — используется FIT-writer'ом и
    очередью загрузки заездов. Совпадает с колонками CSV-журнала
    плюс абсолютный TimestampUtcUnix, восстановленный из имени файла +
    ElapsedSec. Поля без значения (которых не было в источнике)
    помечены через сигнальные значения: HeartRate=0, Power=$FFFF.
    Нулевая мощность означает настоящий накат. }
  TSensorSessionRecord = record
    TimestampUtcUnix: Int64;     { UTC старта + время поездки; CSV Timestamp сохраняет wall time }
    LocalTimestamp:TDateTime;    { Actual wall date/time, only present in new ISO CSV rows }
    HasLocalTimestamp:Boolean;
    ElapsedSec:       Double;
    Power:            Word;       { Вт }
    HasSecondaryPower:Boolean;
    SecondaryPower:   Word;
    Cadence:          Word;       { об/мин }
    HeartRate:        Byte;       { уд/мин }
    SpeedKmh:         Single;
    DistanceM:        Cardinal;
    SlopePct:         Single;
    HasSessionState:  Boolean;
    TimerActive:      Boolean;
    Lap:             Integer;
    TargetWatts:      Word;
    Extras:           TJournalExtras;
    SourceFlags:      Byte; { cumulative provenance, survives crash/resume }
  end;
  TSensorSessionRecordArray = array of TSensorSessionRecord;

  TJournalVisitor = procedure(const Sample:TSensorSessionRecord) of object;

  TSensorLog = class
  private
    FRiderIndex:Integer;
    FWriter: TJournalWriter;
    FOpened: Boolean;
    FFileName: string;
    FOwnerKey:string;
    FLocalError:string;
    FSessionDir: string;
    FStartTime: TDateTime;
    FLinesSinceFlush: Integer;
    FTotalLines: Integer;
    FLastWasZero: Boolean;
    { Thinning: пропускаем записи если значимые поля не изменились с
      предыдущей. Раз в секунду пишем «keep-alive» строку даже без
      изменений, чтобы FIT-парсер видел паузу как реальные секунды,
      а не как пропуск данных. }
    FHasLast: Boolean;
    FLastPower: Word;
    FLastCadence: Byte;
    FLastSpeed: Single;
    FLastHR: Byte;
    FLastDistance: LongWord;
    FLastWriteTime: TDateTime;
    FLastWriteTick,FStartTick: QWord;
    FTimerActive,FLastTimerActive: Boolean;
    FLap,FLastLap,FTarget,FLastTarget: Integer;
    FResumeElapsed,FLastElapsed: Double;
    FLastData:TTrainerDataRecord;
    FLastSlope:Single;
    FRecordingEnabled,FRecordingResumePending:Boolean;
    FActivityClock:Boolean;
    FClockElapsed:Double;
    FHasFrameData:Boolean;
    FFrameData:TTrainerDataRecord;
    FFrameSecondaryPower,FLastSecondaryPower:Word;
    FFrameSlope:Single;
    FSourceFlags,FLastSourceFlags:Byte;
    procedure SetRecordingEnabled(Value:Boolean);
    function GetError:String;
    function GetElapsed:Double;
    procedure OpenFile;
    procedure WriteData(const Data:TTrainerDataRecord;ASlope:Single;Force:Boolean;SecondaryPower:Word);
    procedure FlushFrame;
    class function ReadSession(const AFileName:string;TailOnly,StrictRead:Boolean;
      Visit:TJournalVisitor=nil):TSensorSessionRecordArray;
  public
    constructor Create(const ASessionDir: string = 'sessions'; ARiderIndex:Integer=0);
    destructor Destroy; override;

    { Log one sensor data record. Opens file on first call.
      ASlope is game route slope in percent (not from sensor). }
    procedure LogData(const Data: TTrainerDataRecord; ASlope: Single; SecondaryPower:Word=$FFFF);
    { The ride owns elapsed time. Wall Timestamp and writer durability still
      use real time. LogFrame integrates precisely the same interval and power
      snapshot as activity/daily accounting, including slow/fast simulation. }
    procedure UseActivityClock;
    procedure LogFrame(const Data:TTrainerDataRecord;ASlope:Single;Seconds:Double;
      SourceFlags:Byte=ActivitySourceUnknown;SecondaryPower:Word=$FFFF);

    { Flush buffered data to disk immediately. }
    procedure Flush;

    { Close journal. Safe to call multiple times. }
    procedure Close(Completed:Boolean=True);
    procedure Resume(const Journal:String;Elapsed:Double);overload;
    procedure Resume(const Journal:String;Elapsed:Double;var Guard:TFileStream);overload;
    procedure SetSessionState(TimerActive:Boolean;Lap,TargetWatts:Integer);
    procedure SaveCheckpoint(const Path,Json:String);
    property ErrorText:String read GetError;
    property JournalElapsed:Double read GetElapsed;
    property RecordingEnabled:Boolean read FRecordingEnabled write SetRecordingEnabled;
    property OwnerKey:String read FOwnerKey write FOwnerKey;

    property FileName: string read FFileName;
    property TotalLines: Integer read FTotalLines;
    property IsOpen: Boolean read FOpened;

    { ── Reverse-direction API: чтение CSV обратно в записи ─────────

      Используется FIT-writer'ом и очередью загрузки. В случае
      невалидного формата возвращает nil/empty array, ошибки в лог.
      Имя файла должно соответствовать конвенции
      session_YYYY-MM-DD_HH-MM-SS.csv (только так извлекается
      абсолютная отметка времени старта). }
    class function LoadSession(const AFileName: string;StrictRead:Boolean=False): TSensorSessionRecordArray;
    class procedure VisitSession(const Path:string;Visit:TJournalVisitor);
    class function CanUploadIntervals(const Rows:TSensorSessionRecordArray):Boolean;

    { Извлечь абсолютное время старта из имени файла session_*.csv.
      Возвращает 0 при невалидном формате. }
    class function ParseStartTimeFromName(const AFileName: string): Int64;

    { Полный путь к директории, где TSensorLog пишет CSV. Та же
      функция используется RideUploadQueue для скана оставшихся
      сессий. Возвращает путь без trailing-слэша. }
    class function SessionDir: string;
  end;

{ Global instance — created lazily, flushed+closed on exit }
function SensorLog: TSensorLog;
function SensorLogForRider(Index:Integer=0):TSensorLog;
function RiderSessionDir(Index:Integer=0):String;

implementation


uses
  GameUserData, AppRuntimePaths, SysUtils, StrUtils, StreamEx, DateUtils, Math, DebugLog;

const
  CSVSep = ',';
  JournalHeader = 'Timestamp,ElapsedSec,Power_W,AvgPower_W,Cadence_rpm,AvgCadence_rpm,'+
    'Speed_kmh,HeartRate_bpm,Distance_m,Slope_pct,Calories,ResistanceLevel,ElapsedTime_s,'+
    'IsMoving,TimerActive,Lap,TargetWatts,SourceFlags,SecondaryPower_W';

var
  GSensorLog: TSensorLog = nil;
  RiderLogs:array[1..7]of TSensorLog;
  GOldExitProc: Pointer = nil;

{ ── Exit handler: flush and close on crash ── }
procedure CloseAllRiderLogs;
var I:Integer;
  procedure CloseLog(var Log:TSensorLog);
  begin
    if Log=nil then Exit;
    try Log.Close(False);except end;
    try FreeAndNil(Log);except Log:=nil;end;
  end;
begin
  for I:=1 to 7 do CloseLog(RiderLogs[I]);
  CloseLog(GSensorLog);
end;

procedure SensorLogExitProc;
begin
  CloseAllRiderLogs;
  ExitProc := GOldExitProc;
end;

function SensorLog: TSensorLog;
begin
  if not Assigned(GSensorLog) then
  begin
    GSensorLog := TSensorLog.Create('');
    GOldExitProc := ExitProc;
    ExitProc := @SensorLogExitProc;
  end;
  Result := GSensorLog;
  if not Result.IsOpen then Result.OwnerKey:=RiderDataDir(0);
end;

{ ══════════════════════════════════════════════════════════════════ }

function RiderSessionDir(Index:Integer):String;
begin
  Result:=IncludeTrailingPathDelimiter(RiderDataDir(Index))+'sessions';
  if(Index=0)and(GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')<>'')and
    (GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR')<>'')then Result:=GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR');
end;
function SensorLogForRider(Index:Integer):TSensorLog;
begin
  if(Index<0)or(Index>7)then raise ERangeError.Create('Invalid rider');
  if Index=0 then Exit(SensorLog);
  { Install the single crash handler even if the first recording is secondary. }
  SensorLog;
  if RiderLogs[Index]=nil then RiderLogs[Index]:=TSensorLog.Create('',Index);
  Result:=RiderLogs[Index];
  if not Result.IsOpen then Result.OwnerKey:=RiderDataDir(Index);
end;

constructor TSensorLog.Create(const ASessionDir: string; ARiderIndex:Integer);
begin
  inherited Create;
  FRiderIndex:=ARiderIndex;
  FOpened := False;
  FRecordingEnabled:=True;
  FLinesSinceFlush := 0;
  FTotalLines := 0;
  FLastWasZero := False;
  FHasLast := False;
  FLastWriteTime := 0;
  FSessionDir := ASessionDir;
  FStartTime := Now;
  FStartTick:=GetTickCount64;FResumeElapsed:=0;
end;

destructor TSensorLog.Destroy;
begin
  Close;
  inherited;
end;

procedure TSensorLog.OpenFile;
var
  Dir,Base: string;
  N:Integer;
begin
  if FOpened then Exit;

  FStartTime := Now;
  FStartTick:=GetTickCount64;FResumeElapsed:=0;FLastElapsed:=0;FClockElapsed:=0;
  FHasFrameData:=False;FSourceFlags:=0;FLastSourceFlags:=0;
  FHasLast:=False;FLastWasZero:=False;FLastWriteTime:=0;FTotalLines:=0;FLinesSinceFlush:=0;
  if FOwnerKey='' then FOwnerKey:=RiderDataDir(FRiderIndex);
  Dir := IncludeTrailingPathDelimiter(FOwnerKey)+'sessions';
  if FSessionDir<>'' then Dir := AppDirectory + FSessionDir;
  if ExtractFileDrive(FSessionDir)<>''then Dir:=FSessionDir;
  if GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')<>'' then
    if GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR')<>'' then
      if FRiderIndex=0 then Dir:=GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR');

  if not DirectoryExists(Dir) then
  begin
    try
      ForceDirectories(Dir);
    except
      on E: Exception do
      begin
        Logger.Info('[SensorLog] ' + 'Cannot create dir: ' + E.Message);
        Exit;
      end;
    end;
  end;

  FFileName := Dir + PathDelim +
    'session_' + FormatDateTime('yyyy-mm-dd_hh-nn-ss', FStartTime) + '.csv';
  Base:=ChangeFileExt(FFileName,'');N:=0;
  while FileExists(FFileName)or FileExists(ChangeFileExt(FFileName,'.fit'))or
    FileExists(FFileName+RideSyncReceiptExt) do begin
    Inc(N);FFileName:=Base+'-'+IntToStr(N)+'.csv';
  end;

  try
    FOpened := True;
    FWriter:=TJournalWriter.Create(FFileName,JournalHeader,False,FOwnerKey);FLocalError:='';
    Logger.Info('[SensorLog] ' + 'Started: ' + FFileName);
  except
    on E: Exception do
    begin FLocalError:=E.Message;FOpened:=False;Logger.Warning('[SensorLog] Cannot open file: '+E.Message);end;
  end;
end;

function TSensorLog.GetError:String;
begin
  Result:=FLocalError;
  if(Result='')and(FWriter<>nil)then Result:=FWriter.ErrorText;
end;
function TSensorLog.GetElapsed:Double;
begin
  if FActivityClock then Result:=FClockElapsed
  else if FHasLast then Result:=FLastElapsed else Result:=FResumeElapsed;
end;

procedure TSensorLog.UseActivityClock;
begin
  if FActivityClock then Exit;
  FClockElapsed:=GetElapsed;FActivityClock:=True;
end;

procedure TSensorLog.Resume(const Journal:String;Elapsed:Double);
var Guard:TFileStream;
begin
  Close(False);
  Guard:=LockRideJournal(Journal);
  try Resume(Journal,Elapsed,Guard);finally Guard.Free end;
end;

procedure TSensorLog.Resume(const Journal:String;Elapsed:Double;var Guard:TFileStream);
var Rows:TSensorSessionRecordArray;Last:TSensorSessionRecord;WriterGuard:TFileStream;
begin
  Close(False);FFileName:=Journal;
  if IsNan(Elapsed)or IsInfinite(Elapsed)or(Elapsed<0)then Elapsed:=0;
  { The resume UI needs only the durable tail, not a second in-memory copy of
    the full multi-hour telemetry journal. A torn last line is not durable. }
  Rows:=ReadSession(Journal,True,True);
  FResumeElapsed:=Elapsed;FActivityClock:=True;FHasFrameData:=False;
  FFrameSecondaryPower:=$FFFF;
  FSourceFlags:=ActivitySourceUnknown;
  if Length(Rows)>0 then begin
    Last:=Rows[High(Rows)];FResumeElapsed:=Max(Elapsed,Last.ElapsedSec);
    FSourceFlags:=Last.SourceFlags;
    FFrameData:=Default(TTrainerDataRecord);
    FFrameData.InstantPower:=Last.Power;FFrameData.InstantCadence:=Last.Cadence;
    if Last.HasSecondaryPower then FFrameSecondaryPower:=Last.SecondaryPower;
    FFrameData.HeartRate:=Last.HeartRate;FFrameData.InstantSpeed:=Last.SpeedKmh;
    FFrameData.Distance:=Last.DistanceM;FFrameSlope:=Last.SlopePct;FHasFrameData:=True;
    FLap:=Last.Lap;FTarget:=Last.TargetWatts;
  end;
  FStartTime:=UnixToDateTime(ParseStartTimeFromName(Journal),False);
  FClockElapsed:=FResumeElapsed;FStartTick:=GetTickCount64;
  FHasLast:=False;FLastWriteTick:=0;
  WriterGuard:=Guard;Guard:=nil;
  FWriter:=TJournalWriter.Create(Journal,JournalHeader,True,FOwnerKey,WriterGuard);
  FOpened:=True;FLocalError:='';
  { A checkpoint may be slightly newer than the last CSV row. Stop at the
    durable endpoint before crossing that gap; never extend stale power. }
  FTimerActive:=False;FRecordingEnabled:=True;
  if FHasFrameData then begin
    FClockElapsed:=Last.ElapsedSec;WriteData(FFrameData,FFrameSlope,True,FFrameSecondaryPower);
    FClockElapsed:=FResumeElapsed;
    if FClockElapsed>Last.ElapsedSec then begin
      FFrameSecondaryPower:=$FFFF;
      WriteData(FFrameData,FFrameSlope,True,FFrameSecondaryPower);
    end;
  end;
end;

procedure TSensorLog.SetSessionState(TimerActive:Boolean;Lap,TargetWatts:Integer);
var Changed:Boolean;
begin
  Changed:=(FTimerActive<>TimerActive)or(FLap<>Lap)or(FTarget<>TargetWatts);
  FTimerActive:=TimerActive;FLap:=Lap;FTarget:=TargetWatts;
  if Changed and FOpened and not FRecordingResumePending then begin
    if FActivityClock and FHasFrameData then LogData(FFrameData,FFrameSlope,FFrameSecondaryPower)
    else if FHasLast then LogData(FLastData,FLastSlope,FLastSecondaryPower);
  end;
end;

procedure TSensorLog.SetRecordingEnabled(Value:Boolean);
begin
  if FRecordingEnabled=Value then Exit;
  if not Value then SetSessionState(False,FLap,0);
  FRecordingEnabled:=Value;
  if Value then FRecordingResumePending:=True;
end;

procedure TSensorLog.SaveCheckpoint(const Path,Json:String);
begin
  if not FOpened then OpenFile;
  FlushFrame;
  if FWriter<>nil then FWriter.Snapshot(Path,Json);
end;

procedure TSensorLog.LogData(const Data: TTrainerDataRecord; ASlope: Single; SecondaryPower:Word);
begin
  if not FActivityClock then begin
    if not FOpened then OpenFile;
    FSourceFlags:=FSourceFlags or ActivitySourceUnknown;
  end;
  WriteData(Data,ASlope,False,SecondaryPower);
end;

procedure TSensorLog.LogFrame(const Data:TTrainerDataRecord;ASlope:Single;Seconds:Double;SourceFlags:Byte;SecondaryPower:Word);
var StartData:TTrainerDataRecord;WasActive:Boolean;
begin
  UseActivityClock;
  if not IsNan(Seconds)and not IsInfinite(Seconds)and(Seconds>0)and FRecordingEnabled then begin
    if not FOpened then OpenFile;
    if FOpened then begin
      if FRecordingResumePending then begin
        { Keyboard exploration never belongs to a training FIT. Publish a
          stopped odometer baseline before resuming the measured session,
          so its first frame cannot inherit distance travelled off-record. }
        StartData:=Data;
        if FHasFrameData then StartData.Distance:=FFrameData.Distance;
        WasActive:=FTimerActive;FTimerActive:=False;
        WriteData(StartData,ASlope,True,SecondaryPower);
        FTimerActive:=WasActive;
        FFrameData:=StartData;FFrameSlope:=ASlope;FHasFrameData:=True;
        FRecordingResumePending:=False;
      end;
      if FTimerActive then FSourceFlags:=FSourceFlags or SourceFlags;
      { Current accounting uses this frame's measured power over Seconds.
        Store it at the beginning, with the previous physical distance, then
        end with the new distance. FIT's preceding-sample integration now
        agrees with activity/daily even on power loss and pause boundaries. }
      StartData:=Data;
      if FHasFrameData then StartData.Distance:=FFrameData.Distance else StartData.Distance:=0;
      WriteData(StartData,ASlope,False,SecondaryPower);
      FClockElapsed:=FClockElapsed+Seconds;
      WriteData(Data,ASlope,False,SecondaryPower);
    end;
  end else if FRecordingEnabled then begin
    { Replayed/zero-duration motion establishes a baseline only. In
      particular it must not become FIT distance on the next active row. }
    SetSessionState(False,FLap,FTarget);
    WriteData(Data,ASlope,False,SecondaryPower);
  end;
  FFrameData:=Data;FFrameSecondaryPower:=SecondaryPower;FFrameSlope:=ASlope;FHasFrameData:=True;
end;

procedure TSensorLog.FlushFrame;
begin
  if FOpened and FActivityClock and FHasFrameData and FRecordingEnabled then
    WriteData(FFrameData,FFrameSlope,FLastElapsed<FClockElapsed,FFrameSecondaryPower);
end;

procedure TSensorLog.WriteData(const Data:TTrainerDataRecord;ASlope:Single;Force:Boolean;SecondaryPower:Word);
var
  ElapsedSec: Double;
  Moving,SecondaryText: string;
  IsZero: Boolean;
  NowT: TDateTime;
  Changed: Boolean;
  SecondElapsed: Boolean;
  FS: TFormatSettings;
begin
  if not FRecordingEnabled then Exit;
  IsZero := (Data.InstantPower = 0) and (Data.InstantCadence = 0) and
            (Data.InstantSpeed < 0.1) and (Data.HeartRate = 0);

  { Don't open file until real data arrives }
  if not FOpened then
  begin
    if IsZero and (SecondaryPower=$FFFF) then Exit;
    OpenFile;
  end;
  if not FOpened then Exit;

  { Keep paused and zero-power samples: timer transitions must survive export. }
  FLastWasZero := IsZero;

  NowT := Now;

  { Thinning. Записываем строку только если:
      • это первая запись после открытия файла, ИЛИ
      • значимые сенсорные поля (Power/Cadence/Speed/HR/Distance)
        изменились по сравнению с предыдущей записью, ИЛИ
      • прошла как минимум секунда с предыдущей записи
        (для FIT нужна минимум 1 точка на секунду — иначе восстановить
        ход времени между событиями нельзя).
    Это срезает пустые повторы во много раз: на idle-стенде вместо 60
    Гц получаем 1 Гц; на активной езде — частота меняется с показаниями. }
  if FActivityClock then ElapsedSec:=FClockElapsed
  else ElapsedSec:=FResumeElapsed+(GetTickCount64-FStartTick)/1000.0;
  if FHasLast and not Force then
  begin
    Changed :=
      (Data.InstantPower    <> FLastPower)    or
      (SecondaryPower       <> FLastSecondaryPower) or
      (Data.InstantCadence  <> FLastCadence)  or
      (Abs(Data.InstantSpeed - FLastSpeed) > 0.05) or
      (Data.HeartRate       <> FLastHR)       or
      (Data.Distance        <> FLastDistance) or
      (FTimerActive<>FLastTimerActive) or (FLap<>FLastLap) or(FTarget<>FLastTarget);
    if FActivityClock then SecondElapsed:=ElapsedSec-FLastElapsed>=1
    else SecondElapsed := GetTickCount64-FLastWriteTick>=1000;
    if (not Changed) and (not SecondElapsed) and(FSourceFlags=FLastSourceFlags)then Exit;
  end;

  if Data.IsMoving then Moving := '1' else Moving := '0';
  if SecondaryPower=$FFFF then SecondaryText:='' else SecondaryText:=IntToStr(SecondaryPower);
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;

  try
    FWriter.Add(
      FormatDateTime('yyyy-mm-dd"T"hh:nn:ss.zzz', NowT) + CSVSep +
      Format('%.6f', [ElapsedSec], FS) + CSVSep +
      IntToStr(Data.InstantPower) + CSVSep +
      IntToStr(Data.AveragePower) + CSVSep +
      IntToStr(Data.InstantCadence) + CSVSep +
      IntToStr(Data.AverageCadence) + CSVSep +
      Format('%.1f', [Data.InstantSpeed], FS) + CSVSep +
      IntToStr(Data.HeartRate) + CSVSep +
      IntToStr(Data.Distance) + CSVSep +
      Format('%.1f', [ASlope], FS) + CSVSep +
      IntToStr(Data.TotalEnergy) + CSVSep +
      FormatFloat('0.0', Data.ResistanceLevel, FS) + CSVSep +
      IntToStr(Data.ElapsedTime) + CSVSep +
      Moving+CSVSep+IntToStr(Ord(FTimerActive))+CSVSep+IntToStr(FLap)+CSVSep+IntToStr(FTarget)+CSVSep+
      IntToStr(FSourceFlags)+CSVSep+SecondaryText);
    FLocalError:='';

    Inc(FTotalLines);
    Inc(FLinesSinceFlush);

    FHasLast       := True;
    FLastPower     := Data.InstantPower;
    FLastSecondaryPower:=SecondaryPower;
    FLastCadence   := Data.InstantCadence;
    FLastSpeed     := Data.InstantSpeed;
    FLastHR        := Data.HeartRate;
    FLastDistance  := Data.Distance;
    FLastWriteTime := NowT;
    FLastElapsed:=ElapsedSec;
    FLastData:=Data;FLastSlope:=ASlope;
    FLastWriteTick:=GetTickCount64;FLastTimerActive:=FTimerActive;
    FLastLap:=FLap;FLastTarget:=FTarget;FLastSourceFlags:=FSourceFlags;
  except
    on E: Exception do
    begin
      if FLocalError<>E.Message then Logger.Warning('[SensorLog] Write error: '+E.Message);
      FLocalError:=E.Message;
    end;
  end;
end;

procedure TSensorLog.Flush;
begin
  { The worker commits every second, including when no new samples arrive.
    Close provides the synchronous final drain; UI callers never wait here. }
end;

procedure TSensorLog.Close(Completed:Boolean);
begin
  if not FOpened then Exit;
  try
    try
      FlushFrame;
    finally
      if FWriter<>nil then
        try
          FWriter.Finish(Completed);
          if FWriter.ErrorText<>''then begin
            FLocalError:=FWriter.ErrorText;Logger.Warning('[SensorLog] '+FLocalError);
          end;
        finally FreeAndNil(FWriter);end;
    end;
    Logger.Info('[SensorLog] ' + Format('Closed: %s (%d records)', [FFileName, FTotalLines]));
  except
    on E: Exception do
    begin
      FLocalError:=E.Message;
      Logger.Info('[SensorLog] ' + 'Close error: ' + E.Message);
    end;
  end;
  FOpened := False;
end;

{ ══════════════════════════════════════════════════════════════════
  Reverse-direction API: чтение CSV в массив записей.
  Используется FIT-writer'ом и очередью загрузки заездов.
  ══════════════════════════════════════════════════════════════════ }

class function TSensorLog.SessionDir: string;
begin
  Result := AppDirectory + 'sessions';
  if GetEnvironmentVariable('REZVIVO_TEST_AUTH_FILE')<>'' then
    if GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR')<>'' then
      Result:=GetEnvironmentVariable('REZVIVO_TEST_SESSION_DIR');
end;

class function TSensorLog.ParseStartTimeFromName(
  const AFileName: string): Int64;
var
  Base, TimePart: string;
  Y, Mo, D, H, Mi, S: Integer;
  DT: TDateTime;
begin
  { Имя по схеме session_YYYY-MM-DD_HH-MM-SS.csv (или с путём перед).
    Извлекаем именно эту часть; если формат не совпал — 0. }
  Result := 0;
  Base := ExtractFileName(AFileName);
  if Pos('session_', Base) <> 1 then Exit;
  if Length(Base) < Length('session_YYYY-MM-DD_HH-MM-SS') then Exit;

  { Y-M-D }
  if not TryStrToInt(Copy(Base, 9,  4), Y)  then Exit;
  if not TryStrToInt(Copy(Base, 14, 2), Mo) then Exit;
  if not TryStrToInt(Copy(Base, 17, 2), D)  then Exit;
  TimePart := Copy(Base, 20, 8);  { HH-MM-SS }
  if Length(TimePart) < 8 then Exit;
  if not TryStrToInt(Copy(TimePart, 1, 2), H)  then Exit;
  if not TryStrToInt(Copy(TimePart, 4, 2), Mi) then Exit;
  if not TryStrToInt(Copy(TimePart, 7, 2), S)  then Exit;

  try
    DT := EncodeDate(Y, Mo, D) + EncodeTime(H, Mi, S, 0);
  except
    Exit;
  end;

  { CSV пишет local time, переводим в UTC. }
  Result := DateTimeToUnix(LocalTimeToUniversal(DT));
end;

class function TSensorLog.CanUploadIntervals(const Rows:TSensorSessionRecordArray):Boolean;
var I:Integer;Flags:Byte;Measured:Boolean;
begin
  Flags:=0;Measured:=False;
  for I:=0 to High(Rows)do begin
    Flags:=Flags or Rows[I].SourceFlags;
    if(I<High(Rows))and Rows[I].TimerActive and(Rows[I].Power<>$FFFF)and
      (Rows[I+1].ElapsedSec>Rows[I].ElapsedSec)and
      ((Rows[I].SourceFlags and ActivitySourceSmartTrainer)<>0)then Measured:=True;
  end;
  Result:=Measured and((Flags and ActivitySourceSmartTrainer)<>0)and
    ((Flags and not(ActivitySourceSmartTrainer or ActivitySourceSensors))=0);
end;

class function TSensorLog.LoadSession(
  const AFileName: string;StrictRead:Boolean): TSensorSessionRecordArray;
begin Result:=ReadSession(AFileName,False,StrictRead);end;

class procedure TSensorLog.VisitSession(const Path:string;Visit:TJournalVisitor);
begin
  if Assigned(Visit) then ReadSession(Path,False,True,Visit);
end;

class function TSensorLog.ReadSession(const AFileName:string;TailOnly,StrictRead:Boolean;
  Visit:TJournalVisitor):TSensorSessionRecordArray;
var
  StartUnix: Int64;
  Lines: TStringList;
  I, FieldCount, Capacity, OutCount: Integer;
  Line: string;
  Parts: array of string;
  PreviousTime:Double;
  R:Double;
  Rec: TSensorSessionRecord;
  Elapsed:Double;
  Speed, Slope: Single;
  Power, SecondaryPower, Cadence, Distance: Integer;
  HR: Integer;
  FS: TFormatSettings;
  Input:TFileStream;
  TailOffset:Int64;
  TailByte:Byte;
  CompleteEnd,HasSecondaryColumn:Boolean;
  HeaderReader:TStreamReader;

  procedure SplitCsv(const ALine: string);
  var
    P, Start, Cnt, Len, Idx: Integer;
  begin
    Cnt := 1;
    Len := Length(ALine);
    for P := 1 to Len do
      if ALine[P] = ',' then Inc(Cnt);
    SetLength(Parts, Cnt);
    Start := 1;
    Idx := 0;
    for P := 1 to Len do
      if ALine[P] = ',' then
      begin
        Parts[Idx] := Copy(ALine, Start, P - Start);
        Inc(Idx);
        Start := P + 1;
      end;
    if Idx < Cnt then
      Parts[Idx] := Copy(ALine, Start, Len - Start + 1);
  end;

  function PartFloat(AIdx: Integer; ADefault: Double): Double;
  begin
    if (AIdx < 0) or (AIdx >= Length(Parts)) then
    begin
      Result := ADefault;
      Exit;
    end;
    if not TryStrToFloat(Trim(Parts[AIdx]), Result, FS) then
      Result := ADefault;
  end;

  function PartInt(AIdx, ADefault: Integer): Integer;
  begin
    if (AIdx < 0) or (AIdx >= Length(Parts)) then
    begin
      Result := ADefault;
      Exit;
    end;
    if not TryStrToInt(Trim(Parts[AIdx]), Result) then
      Result := ADefault;
  end;

  function Counter(AIdx,Invalid:Integer):Integer;
  begin
    Result:=PartInt(AIdx,-1);
    if (Result<0) or (Result>=Invalid) then Result:=Invalid;
  end;

begin
  Result := nil;

  StartUnix := ParseStartTimeFromName(AFileName);
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FS.ThousandSeparator := #0;
  if StartUnix = 0 then
  begin
    if StrictRead then raise EReadError.Create('Invalid journal file name');
    Logger.Info('[SensorLog] ' + 'LoadSession: не удалось распознать время старта в имени: ' +
      AFileName);
    Exit;
  end;

  if not FileExists(AFileName) then begin if StrictRead then raise EReadError.Create('Saved ride journal is missing');Exit;end;

  Lines := TStringList.Create;
  try
    try
      Input:=TFileStream.Create(AFileName,fmOpenRead or fmShareDenyNone);
      try
        HeaderReader:=TStreamReader.Create(Input,512,False);
        try HasSecondaryColumn:=EndsStr(',SecondaryPower_W',HeaderReader.ReadLine);
        finally HeaderReader.Free end;
        CompleteEnd:=True;
        if Input.Size>0 then begin
          Input.Position:=Input.Size-1;Input.ReadBuffer(TailByte,1);CompleteEnd:=TailByte=10;
          TailOffset:=0;
          if TailOnly then TailOffset:=Max(Int64(0),Input.Size-65536);
          Input.Position:=TailOffset;
        end;
        Lines.LoadFromStream(Input);
        { The writer always terminates committed rows with LF. Its append
          recovery discards an incomplete final row; readers must agree. }
        if not CompleteEnd and(Lines.Count>0)then Lines.Delete(Lines.Count-1);
      finally Input.Free end;
    except
      on E: Exception do
      begin
        Logger.Info('[SensorLog] ' + 'LoadSession read failed: ' + E.Message);
        if StrictRead then raise;
        Exit;
      end;
    end;

    if Lines.Count < 2 then Exit;     { только заголовок или пусто }

    { Колонки CSV (фиксированы в JournalHeader):
        0  Timestamp
        1  ElapsedSec
        2  Power_W
        3  AvgPower_W
        4  Cadence_rpm
        5  AvgCadence_rpm
        6  Speed_kmh
        7  HeartRate_bpm
        8  Distance_m
        9  Slope_pct
        10 Calories
        11 ResistanceLevel
        12 ElapsedTime_s
        13 IsMoving, 14 TimerActive, 15 Lap, 16 TargetWatts, 17 SourceFlags,
        18 SecondaryPower_W (пусто, если измерения нет) }
    FieldCount := 14;

    Capacity := Lines.Count - 1;
    if not Assigned(Visit) then SetLength(Result, Capacity);
    OutCount := 0;
    PreviousTime := -1;

    for I := 1 to Lines.Count - 1 do
    begin
      Line := Lines[I];
      if Line = '' then Continue;
      SplitCsv(Line);
      { Older locale-dependent writers could split decimal numbers into
        extra columns. Do not silently import these shifted records. }
      if (Length(Parts)<>FieldCount)and(Length(Parts)<>17)and(Length(Parts)<>18)and
        not ((Length(Parts)=19)and HasSecondaryColumn) then Continue;
      Rec:=Default(TSensorSessionRecord);

      Elapsed  := PartFloat(1, 0);
      Power    := PartInt(2, 0);
      Cadence  := PartInt(4, 0);
      Speed    := PartFloat(6, 0);
      HR       := PartInt(7, 0);
      Distance := PartInt(8, 0);
      Slope    := PartFloat(9, 0);
      if IsNan(Elapsed)or IsInfinite(Elapsed)or(Elapsed<0)then Continue;
      if Elapsed<PreviousTime then Continue;
      PreviousTime:=Elapsed;

      Rec.TimestampUtcUnix := StartUnix + Round(Elapsed);
      { Legacy hh:mm:ss rows remain readable, but have no unambiguous date
        after a crash/resume or midnight. Never infer that date from virtual
        elapsed time, which may advance faster/slower than wall time. }
      Rec.HasLocalTimestamp:=(Length(Parts[0])>=19)and(Pos('T',Parts[0])=11)and
        TryISOStrToDateTime(Parts[0],Rec.LocalTimestamp);
      Rec.ElapsedSec       := Elapsed;
      if Power < 0 then Power := 0;
      if Power > 65535 then Power := 65535;
      Rec.Power := Power;
      SecondaryPower:=PartInt(18,-1);
      Rec.HasSecondaryPower:=(SecondaryPower>=0) and (SecondaryPower<$FFFF);
      if Rec.HasSecondaryPower then Rec.SecondaryPower:=SecondaryPower;
      if Cadence < 0 then Cadence := 0;
      if Cadence > 65535 then Cadence := 65535;
      Rec.Cadence := Cadence;
      if HR < 0 then HR := 0;
      if HR > 255 then HR := 255;
      Rec.HeartRate := HR;
      Rec.SpeedKmh  := Speed;
      if Distance < 0 then Distance := 0;
      Rec.DistanceM := Distance;
      Rec.SlopePct  := Slope;
      Rec.HasSessionState:=(Length(Parts)>=17) and (Parts[14]<>'');
      Rec.SourceFlags:=EnsureRange(PartInt(17,ActivitySourceUnknown),0,255);
      Rec.TimerActive:=not Rec.HasSessionState or(PartInt(14,0)<>0);
      Rec.Lap:=PartInt(15,0);Rec.TargetWatts:=EnsureRange(PartInt(16,0),0,65535);

      with Rec.Extras do begin
        Present:=True;
        AvgPower:=Counter(3,$FFFF);
        AvgCadence:=Counter(5,$FF);
        Calories:=Counter(10,$FFFF);
        Resistance10:=$7FFF;
        R:=PartFloat(11,NaN);
        if not IsNan(R) and (R>=-3276.8) and (R<=3276.6) then Resistance10:=Round(R*10);
        DeviceSeconds:=$FFFFFFFF;
        if Length(Parts)>12 then DeviceSeconds:=StrToDWordDef(Trim(Parts[12]),$FFFFFFFF);
        Moving:=Counter(13,$FF);
        if Moving>1 then Moving:=$FF;
      end;
      if Assigned(Visit) then Visit(Rec)
      else begin
        Result[OutCount] := Rec;
        Inc(OutCount);
      end;
    end;

    SetLength(Result, OutCount);
  finally
    Lines.Free;
  end;
end;

finalization
  CloseAllRiderLogs;

end.

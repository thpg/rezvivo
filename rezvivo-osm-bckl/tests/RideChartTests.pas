program RideChartTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Math, GameRideSeries, GameSensorLog, FitFile;

const
  Header='Timestamp,ElapsedSec,Power_W,AvgPower_W,Cadence_rpm,AvgCadence_rpm,'+
    'Speed_kmh,HeartRate_bpm,Distance_m,Slope_pct,Calories,ResistanceLevel,ElapsedTime_s,'+
    'IsMoving,TimerActive,Lap,TargetWatts,SourceFlags,SecondaryPower_W';
var
  Journal,Output,Root:string;
  Rows:TSensorSessionRecordArray;
  W:TFitFileWriter;
  D:TActivitySeries;
  V:TRideChartWindow;
  T:TChartIndices;
  F:TStringList;
  I:Integer;
procedure Check(OK:Boolean;const What:string);
begin
  if not OK then raise Exception.Create(What);
end;
procedure Add(const Elapsed,Power,Secondary:string;Active,Lap:Integer);
begin
  F.Add('2026-01-02T03:04:05.000,'+Elapsed+','+Power+',193,86,83,27.0,142,'+
    IntToStr(F.Count*10)+',-3.5,26,-4.7,708,1,'+IntToStr(Active)+','+
    IntToStr(Lap)+',200,1,'+Secondary);
end;
procedure Reading(const Data:TActivitySeries;AtMS:Integer;Metric:TRideMetric;Expected:Single);
var Idx:Integer;
begin
  Idx:=Data.Near(AtMS);
  Check((Idx>=0) and (Data.Samples[Idx].Time=AtMS),'timestamp '+IntToStr(AtMS));
  Check(Abs(Data.Samples[Idx].Value[Metric]-Expected)<0.001,
    Format('metric %d at %d got %f expected %f',[Ord(Metric),AtMS,Data.Samples[Idx].Value[Metric],Expected]));
end;
function Contains(const Trace:TChartIndices;Index:Integer):Boolean;
var J:Integer;
begin
  for J in Trace do if J=Index then Exit(True);
  Result:=False;
end;
procedure Both(const Data:TActivitySeries);
begin
  Check(Data<>nil,'missing series');
  Check(Data.Duration=8300,'duration');
  Check((Length(Data.Pauses)=1) and Data.Paused(2000) and not Data.Paused(5000),'pause endpoints');
  Check((Data.Near(3950)<0) and (Data.TimerAt(3400)=2000) and (Data.TimerAt(8300)=5300),'active time');
  Check((Length(Data.Steps)=2) and (Data.StepAt(5000)=1) and (Data.StepRange(0).Stop=5000),'intervals');
  Check(not Data.EstimatedWork,'original cumulative work');
  Reading(Data,1000,rcPower,0);
  Reading(Data,1000,rcSecond,0);
  Reading(Data,1000,rcDiff,0);
  Reading(Data,5000,rcPower,NoReading);
  Reading(Data,5000,rcSecond,165);
  Reading(Data,5000,rcDiff,NoReading);
  Reading(Data,6100,rcSecond,NoReading);
  Reading(Data,6100,rcDiff,NoReading);
  Reading(Data,7200,rcDiff,-5);
  Reading(Data,7200,rcTarget,200);
  Reading(Data,7200,rcGrade,-3.5);
  Reading(Data,7200,rcSpeed,27);
  Reading(Data,7200,rcAvgPower,193);
  Reading(Data,7200,rcAvgCadence,83);
  Reading(Data,7200,rcMoving,1);
  Reading(Data,7200,rcDeviceTime,708);
  Reading(Data,7200,rcCalories,26);
  Reading(Data,7200,rcResistance,-4.7);
  Reading(Data,7200,rcWork,0.420);
end;
begin
  if ParamCount<>1 then raise Exception.Create('Pass an empty test directory');
  Root:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  ForceDirectories(Root);
  Journal:=Root+'session_2026-01-02_03-04-05.csv';
  Output:=Root+'chart.fit';
  Check(not FileExists(Journal) and not FileExists(Output),'fixture already present');
  Check(TActivitySeries.Load(Journal)=nil,'absent journal');
  F:=TStringList.Create;
  try
    F.Add(Header);
    F.SaveToFile(Journal);
    Check(TActivitySeries.Load(Journal)=nil,'empty journal');
    Add('0','200','215',1,0);
    Add('0.100','500','506',1,0);
    Add('0.200','40','0',1,0);
    Add('0.300','180','201',1,0);
    Add('1','0','0',1,0);
    Add('2','0','',0,0);
    Add('4','999','999',0,0);
    Add('5','65535','165',1,1);
    Add('6.1','200','',1,1);
    Add('7.2','210','205',1,1);
    Add('8.3','215','219',1,1);
    F.SaveToFile(Journal);
  finally F.Free end;
  D:=TActivitySeries.Load(Journal);
  try
    Both(D);
    Check(D.IsJournal and (Length(D.Samples)=9),'journal resolution');
    T:=D.Trace(rcPower,0,500,1);
    Check((Length(T)=4) and (T[0]=0) and (T[1]=1) and (T[2]=2) and (T[3]=3),'ordered pixel extrema');
    T:=D.Trace(rcSecond,0,D.Duration,80);
    Check(Contains(T,-1),'signal and timer breaks');
    Check(Length(D.Trace(rcPower,1,1,0))=0,'empty window');
  finally D.Free end;
  Rows:=TSensorLog.LoadSession(Journal,True);
  W:=TFitFileWriter.Create;
  try
    Check(W.SaveToFile(Rows,Output),W.ErrorText);
  finally W.Free end;
  D:=TActivitySeries.Load(Root+'chart.csv');
  try
    Both(D);
    Check(not D.IsJournal and (Length(D.Samples)=7),'FIT fallback');
  except D.Free;raise end;
  V:=TRideChartWindow.Create(D);
  try
    Check(rcSecond in V.Active,'secondary visible by default');
    V.Toggle(rcDiff);Check(rcDiff in V.Active,'difference toggle');
    V.Zoom(0.5,4000);Check((V.First=2000) and (V.Last=6150),'zoom anchor');
    V.Select(40000,4000,True);Check((V.Last=D.Duration) and (V.Cursor<=V.Last),'pan boundary');
    V.ShowStep(1);Check(V.Pinned and (V.First=5000) and (V.Last=8300),'step bounds');
    V.Move(1);Check(V.Cursor=7200,'next sample');
    for I:=1 to 5 do V.Zoom(0.5,V.Cursor);
    Check(V.Span=V.Minimum,'minimum zoom');
    V.Move(-1);Check(V.Cursor=6100,'previous sample');
    V.Select(0,D.Duration);Check(V.First=0,'reset');
  finally V.Free end;
  { Restarting an exercise before the first pedal stroke creates journal
    entries without running the timer. A long pause straddles the middle
    of the first real interval. Neither should produce a blank selection. }
  Journal:=Root+'session_2026-01-02_03-04-06.csv';
  Check(not FileExists(Journal),'second fixture already present');
  F:=TStringList.Create;
  try
    F.Add(Header);
    Add('0','0','',0,0);
    Add('1','0','',0,1);
    Add('2','0','',0,2);
    Add('3','167','',1,2);
    Add('4','174','',1,2);
    Add('5','0','',0,2);
    Add('14','188','',1,2);
    Add('15','182','',1,3);
    Add('17','170','',1,3);
    F.SaveToFile(Journal);
  finally F.Free end;
  D:=TActivitySeries.Load(Journal);
  Check(D<>nil,'paused ride');
  V:=TRideChartWindow.Create(D);
  try
    Check(not (rcSecond in D.Available) and not (rcDiff in D.Available),'single power meter');
    Check((Length(D.Steps)=2) and (D.Steps[0].Time=3000),'ignore inactive stages');
    V.ShowStep(0);
    Check((V.First=3000) and (V.Last=15000) and (V.Cursor=4000),'closest active reading within stage');
    Check(D.Near(V.Cursor)>=0,'no empty landing on a pause');
  finally V.Free end;
  WriteLn('PASS ride charts, CSV, FIT fallback, two meters, stops, extrema, navigation');
end.

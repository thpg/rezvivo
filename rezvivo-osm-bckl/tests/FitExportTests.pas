program FitExportTests;
{$mode objfpc}{$H+}
uses SysUtils, Classes, FitFile, GameSensorLog;
var Records: TSensorSessionRecordArray; W: TFitFileWriter; Dir, Name: String;
  I: Integer; S: TStringList;

procedure Sample(Index: Integer; Seconds: Single; Active: Boolean;
  Lap, Power, Target, Distance: Integer);
begin
  Records[Index] := Default(TSensorSessionRecord);
  Records[Index].TimestampUtcUnix := 1800000000 + Round(Seconds);
  Records[Index].ElapsedSec := Seconds;
  Records[Index].HasSessionState := True;
  Records[Index].TimerActive := Active;
  Records[Index].Lap := Lap;
  Records[Index].Power := Power;
  Records[Index].TargetWatts := Target;
  Records[Index].DistanceM := Distance;
  Records[Index].SpeedKmh := 36;
  Records[Index].Cadence := 85;
  Records[Index].HeartRate := 140;
end;

procedure Save(const FileName: String);
begin
  if not W.SaveToFile(Records, Dir + FileName) then raise Exception.Create(W.ErrorText);
end;

begin
  if ParamCount <> 1 then raise Exception.Create('Pass an isolated output directory');
  Dir := IncludeTrailingPathDelimiter(ParamStr(1));
  ForceDirectories(Dir);
  W := TFitFileWriter.Create;
  S := TStringList.Create;
  try
    SetLength(Records, 11);
    Sample(0, 0, True, 1, 100, 200, 1000);
    Sample(1, 10, True, 1, 200, 200, 1100);
    Sample(2, 20, False, 1, 200, 200, 1200);
    Sample(3, 25, False, 1, 200, 205, 1200);
    Sample(4, 30, True, 2, 300, 205, 1200);
    Sample(5, 40, True, 2, 300, 210, 1300);
    Sample(6, 40.2, True, 2, 300, 215, 1300);
    Sample(7, 40.4, False, 2, 300, 215, 1300);
    Sample(8, 40.45, True, 3, 150, 150, 1300);
    Sample(9, 50, True, 3, 150, 150, 1400);
    Sample(10, 60, False, 3, 150, 150, 1500);
    Save('intervals.fit');

    SetLength(Records,5);
    for I:=0 to High(Records) do Sample(I,I,True,0,210,230,I);
    Records[0].HasSecondaryPower:=True;Records[0].SecondaryPower:=224;
    Records[1].HasSecondaryPower:=True;Records[1].SecondaryPower:=0;
    Records[3].HasSecondaryPower:=True;Records[3].SecondaryPower:=218;
    Records[3].Power:=$FFFF;
    Save('dual-power.fit');

    { Several intensity changes and a pause share UTC second 40. Their
      event fields must survive independently of one-per-second records. }
    SetLength(Records, 3);
    Sample(0, 0, True, 0, 100, 0, 1000);
    Sample(1, 10, True, 0, 200, 0, 1100);
    Sample(2, 20, True, 0, 200, 0, 1200);
    for I := 0 to High(Records) do Records[I].HasSessionState := False;
    Save('legacy.fit');

    { A traffic hold has zero virtual speed, but all measured watts are work.
      The independent cadence source disappears halfway through the minute. }
    SetLength(Records,61);
    for I:=0 to 60 do begin
      Sample(I,I,I<60,0,190,0,0);Records[I].SpeedKmh:=0;
      if I>=30 then Records[I].Cadence:=0;
    end;
    Save('stationary.fit');

    { Unknown watts during coasting retain time and distance without inventing
      work. Once stationary with unknown watts, the free-ride timer stops. }
    SetLength(Records,5);
    Sample(0,0,True,0,190,0,0);
    Sample(1,10,True,0,65535,0,100);
    Sample(2,20,False,0,65535,0,200);
    Sample(3,30,True,0,190,0,200);Records[3].SpeedKmh:=0;
    Sample(4,40,False,0,190,0,200);Records[4].SpeedKmh:=0;
    Save('power-dropout.fit');

    { A paused interval excludes pedalling and physical coasting distance. }
    Sample(0,0,True,1,190,200,0);
    Sample(1,10,False,1,190,200,100);
    Sample(2,20,False,1,190,205,200);
    Sample(3,30,True,1,190,205,300);
    Sample(4,40,False,1,190,205,400);
    Save('paused-coasting.fit');

    Name := Dir + 'protected.fit';
    S.Text := 'Existing export must survive failed replacement';
    S.SaveToFile(Name);
    Records[1].ElapsedSec := -1;
    if W.SaveToFile(Records, Name) or (W.ErrorText = '') then
      raise Exception.Create('Bad time must return a useful error');
    S.LoadFromFile(Name);
    if Pos('Existing export', S.Text) <> 1 then
      raise Exception.Create('Failed export destroyed previous file');

    Sample(0, 0, False, 1, 0, 0, 0);
    SetLength(Records, 1);
    if W.SaveToFile(Records, Dir + 'paused.fit') then
      raise Exception.Create('Paused-only journal is not an activity');
    if FileExists(Dir + 'paused.fit') then raise Exception.Create('Invalid file was published');
    WriteLn('PASS FitExportTests; parse intervals.fit and legacy.fit with Check-FitExport.py');
  finally S.Free; W.Free; end;
end.

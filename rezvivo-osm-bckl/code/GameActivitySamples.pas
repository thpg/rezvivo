unit GameActivitySamples;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses TrainerData;

type
  TActivityMetric = tmPower..tmHeartRate;
  TActivityValue = record
    Value: Single;
    Valid: Boolean;
  end;
  TTimedActivityValue = record
    Tick: QWord;
    Reading: TActivityValue;
  end;
  { One history per channel. UI notifications may be coalesced and several
    measurements from the same device can arrive during a single frame. }
  TActivitySampleHistory = record
  private
    FValues: array of TTimedActivityValue;
    FHead, FCount: Integer;
    function Slot(Index: Integer): Integer; inline;
  public
    procedure Append(Tick: QWord; Value: Single; Valid: Boolean);
    function ReadAt(Tick: QWord; var NextChange: QWord): TActivityValue;
  end;
  TActivitySampleBuffer = record
  private
    FHistory: array[TActivityMetric] of TActivitySampleHistory;
    FLastSourceTime: array[TActivityMetric] of TDateTime;
  public
    procedure Receive(Tick: QWord; const Data: TTrainerDataRecord; const Info: TDeviceInfo);
    procedure Disconnect(Tick: QWord);
    function ReadAt(Metric: TActivityMetric; Tick: QWord; var NextChange: QWord): TActivityValue;
  end;
  TActivityFrameClock = record
  private
    FArmed: Boolean;
    FLastTick: QWord;
  public
    function BeginInterval(Tick: QWord; Eligible: Boolean): QWord;
    procedure Reset;
    property Armed: Boolean read FArmed;
  end;

implementation
uses Math;

const
  MaxHistory = 2048;
  FreshMilliseconds = 3000;

function TActivitySampleHistory.Slot(Index: Integer): Integer;
begin
  Result := (FHead + Index) and High(FValues);
end;

procedure TActivitySampleHistory.Append(Tick: QWord; Value: Single; Valid: Boolean);
var I, Last: Integer;
begin
  if FCount > 0 then begin
    Last := Slot(FCount-1);
    if Tick < FValues[Last].Tick then Exit;
    if Tick = FValues[Last].Tick then begin
      FValues[Last].Reading.Value := Value;
      FValues[Last].Reading.Valid := Valid;
      Exit;
    end;
  end;
  if FCount = Length(FValues) then begin
    if FCount < MaxHistory then
      SetLength(FValues, Max(8, FCount * 2))
    else begin
      FHead := Slot(1);
      Dec(FCount);
    end;
  end;
  I := Slot(FCount);
  FValues[I].Tick := Tick;
  FValues[I].Reading.Value := Value;
  FValues[I].Reading.Valid := Valid;
  Inc(FCount);
end;

function TActivitySampleHistory.ReadAt(Tick: QWord; var NextChange: QWord): TActivityValue;
var Lo, Hi, Mid, I: Integer;
    Expiry: QWord;
begin
  Result := Default(TActivityValue);
  if FCount = 0 then Exit;
  I := Slot(FCount-1);
  if FValues[I].Tick > Tick then begin
    Lo := 0;
    Hi := FCount;
    while Lo < Hi do begin
      Mid := Lo + (Hi-Lo) div 2;
      if FValues[Slot(Mid)].Tick <= Tick then Lo := Mid+1 else Hi := Mid;
    end;
    NextChange := Min(NextChange, FValues[Slot(Lo)].Tick);
    if Lo = 0 then Exit;
    I := Slot(Lo-1);
  end;
  if not FValues[I].Reading.Valid then Exit;
  Expiry := FValues[I].Tick + FreshMilliseconds;
  if Tick >= Expiry then Exit;
  Result := FValues[I].Reading;
  NextChange := Min(NextChange, Expiry);
end;

procedure TActivitySampleBuffer.Receive(Tick: QWord; const Data: TTrainerDataRecord;
  const Info: TDeviceInfo);
var M: TActivityMetric; V: Single; Supported, Valid: Boolean;
begin
  for M := Low(TActivityMetric) to High(TActivityMetric) do begin
    if Data.HasMetricMask and not (M in Data.PresentMetrics) then Continue;
    case M of
      tmPower: begin V:=Data.InstantPower; Supported:=Info.SupportsPower end;
      tmCadence: begin V:=Data.InstantCadence; Supported:=Info.SupportsCadence end;
      tmSpeed: begin V:=Data.InstantSpeed; Supported:=Info.SupportsSpeed end;
      tmHeartRate: begin V:=Data.HeartRate; Supported:=Info.SupportsHeartRate end;
    end;
    if not Data.HasMetricMask and not Supported then Continue;
    if Data.HasMetricMask and (Data.MetricTime[M]<>0) then begin
      if Data.MetricTime[M] < FLastSourceTime[M] then Continue;
      FLastSourceTime[M] := Data.MetricTime[M];
    end;
    Valid := (not Data.HasMetricMask or (M in Data.ValidMetrics)) and
      not IsNan(V) and not IsInfinite(V) and (V>=0) and (V<65535);
    if M=tmHeartRate then Valid := Valid and (V>0) and (V<255);
    FHistory[M].Append(Tick,V,Valid);
  end;
end;

procedure TActivitySampleBuffer.Disconnect(Tick: QWord);
var M: TActivityMetric;
begin
  for M := Low(TActivityMetric) to High(TActivityMetric) do begin
    if FHistory[M].FCount > 0 then FHistory[M].Append(Tick,0,False);
    FLastSourceTime[M] := 0;
  end;
end;

function TActivitySampleBuffer.ReadAt(Metric: TActivityMetric; Tick: QWord;
  var NextChange: QWord): TActivityValue;
begin
  Result := FHistory[Metric].ReadAt(Tick,NextChange);
end;

function TActivityFrameClock.BeginInterval(Tick: QWord; Eligible: Boolean): QWord;
begin
  if Eligible and FArmed and (Tick >= FLastTick) then Result:=FLastTick else Result:=Tick;
  FArmed:=Eligible;
  FLastTick:=Tick;
end;

procedure TActivityFrameClock.Reset;
begin
  FArmed:=False;
end;
end.

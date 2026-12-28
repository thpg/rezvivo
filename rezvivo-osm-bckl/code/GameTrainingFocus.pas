unit GameTrainingFocus;

{$mode objfpc}{$H+}{$codepage UTF8}

interface

uses Classes, CastleControls, CastleUIControls, GameMenuTheme, GameTrainingWindow;

type
  TTrainingFocusPanel = class(TCastleRectangleControl)
  private
    FPower, FCadence, FHeart, FWork, FHint, FTime: TCastleLabel;
    FComparisonName, FComparisonPower, FComparisonDelta: TCastleLabel;
    FHasComparison: Boolean;
    FMetricTitles: array[0..2] of TCastleLabel;
    FCard, FIndicator: TMenuPanel;
    FLine: TCastleRectangleControl;
    FShownSecond: Int64;
    FOnTop: TCastleCheckbox;
    FWindow: TTrainingWindow;
    FRefresh: Single;
    procedure ChangeOnTop(Sender: TObject);
  public
    TimerOnly: Boolean;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SyncWindow(Active: Boolean);
    procedure Resize; override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
  end;

implementation

uses Math, SysUtils, CastleVectors, CastleColors, UiTranslations, GameDeviceService,
  GameDailyTraining, GameSensorLog, AppSettings, GameRideMetricsHud,
  GameFocusLayout, GameMenuKit, GameRideMenuStatus, GameWorkoutPlayer, GameRideHistory;

constructor TTrainingFocusPanel.Create(AOwner: TComponent);
const Titles: array[0..2] of String = ('Power', 'Heart rate', 'Cadence');
var I: Integer;
  function Metric(const N: String; Strong: Boolean = True): TCastleLabel;
  begin
    Result := NewText(FCard, '', 14, Strong);
    Result.Name := N;
  end;
begin
  inherited;
  FullSize := True;
  Color := Vector4(0.048, 0.166, 0.228, 1);
  FWindow := TTrainingWindow.Create;
  FWindow.SetOnTop(Settings.GetTrainingFocusOnTop);
  FCard := NewPanel(Self, 14);
  FCard.Stroke := Vector4(0, 0, 0, 0);
  FTime := Metric('FocusRideTime');
  FTime.Caption := '00:00';
  BindUiText(FTime, 'Duration', 'Tooltip');
  FWork := Metric('FocusWork', False);
  FWork.Color := MenuMuted;
  FLine := TCastleRectangleControl.Create(FCard);
  FLine.Color := MenuBorder;
  FCard.InsertFront(FLine);
  for I := 0 to 2 do begin
    FMetricTitles[I] := NewText(FCard, '', 13);
    BindUiText(FMetricTitles[I], Titles[I]);
    FMetricTitles[I].Color := MenuMuted;
  end;
  FPower := Metric('FocusPower');
  FPower.Color := MenuAccent;
  FHeart := Metric('FocusHeart');
  FCadence := Metric('FocusCadence');
  FComparisonName := Metric('FocusPowerMeterName', False);
  FComparisonName.Color := MenuMuted;
  FComparisonPower := Metric('FocusPowerMeterReading');
  FComparisonPower.Color := MenuAccent;
  FComparisonDelta := Metric('FocusPowerMeterDelta', False);
  FIndicator := NewPanel(FCard, 6);
  FIndicator.Stroke := Vector4(0, 0, 0, 0);
  FHint := Metric('FocusHint', False);
  FHint.Color := MenuMuted;
  FOnTop := TCastleCheckbox.Create(Self);
  FOnTop.Name := 'TrainingFocusOnTop';
  BindUiText(FOnTop, 'Always on top');
  FOnTop.CustomFont := MenuFont;
  FOnTop.TextColor := White;
  FOnTop.CheckboxColor := Vector4(0.79, 0.96, 0.97, 1);
  FOnTop.Checked := Settings.GetTrainingFocusOnTop;
  FOnTop.OnChange := @ChangeOnTop;
  {$ifndef MSWINDOWS}
  FOnTop.Exists := False;
  {$endif}
  InsertFront(FOnTop);
  Resize;
end;

destructor TTrainingFocusPanel.Destroy;
begin FWindow.Free; inherited end;

procedure TTrainingFocusPanel.SyncWindow(Active: Boolean);
begin FWindow.SetActive(Active) end;

procedure TTrainingFocusPanel.ChangeOnTop(Sender: TObject);
begin
  FWindow.SetOnTop(FOnTop.Checked);
  Settings.SetTrainingFocusOnTop(FOnTop.Checked);
end;

procedure TTrainingFocusPanel.Resize;
var L: TFocusLayout; S, ColumnWidth: Single; I: Integer;
  procedure Column(LabelControl: TCastleLabel; Index: Integer);
  begin
    LabelControl.FontSize := IfThen(L.W < 366, 15, 18) / S;
    AtTop(LabelControl, (14 + Index * ColumnWidth) / S, IfThen(FHasComparison, 47, 60) / S);
  end;
begin
  inherited;
  if FOnTop = nil then Exit;
  L := FocusLayout(EffectiveWidth, EffectiveHeight, UIScale);
  S := L.Scale;
  FOnTop.FontSize := 13 / S;
  AtTop(FOnTop, (L.X + 3) / S, (L.Y + 51) / S);
  FOnTop.CheckboxSize := 19 / S;
  FOnTop.CaptionMargin := 8 / S;
  Place(FCard, L.X / S, (L.Y + 86) / S, L.W / S, 120 / S);
  FCard.Radius := 14 / S;
  FTime.FontSize := 15 / S;
  AtTop(FTime, 14 / S, 8 / S);
  FWork.FontSize := 12 / S;
  FWork.Anchor(hpRight, -14 / S);
  FWork.Anchor(vpTop, -10 / S);
  FComparisonName.Exists := FHasComparison;
  FComparisonPower.Exists := FHasComparison;
  FComparisonDelta.Exists := FHasComparison;
  if FHasComparison then begin
    { The compact floating panel has room for the second meter between
      the primary values and the status. Keep all workout controls fixed. }
    FComparisonPower.FontSize := IfThen(L.W < 366, 15, 18) / S;
    FComparisonName.FontSize := 12 / S;
    FComparisonDelta.FontSize := 12 / S;
    AtTop(FComparisonPower, 14 / S, 70 / S);
    AtTop(FComparisonName, 104 / S, 72 / S);
    FComparisonDelta.Anchor(hpRight, -14 / S);
    FComparisonDelta.Anchor(vpTop, -72 / S);
  end;
  Place(FLine, 14 / S, IfThen(FHasComparison, 28, 33) / S, (L.W - 28) / S, 1 / S);
  ColumnWidth := (L.W - 22) / 3;
  for I := 0 to 2 do begin
    FMetricTitles[I].FontSize := 12 / S;
    AtTop(FMetricTitles[I], (14 + I * ColumnWidth) / S, IfThen(FHasComparison, 31, 40) / S);
  end;
  Column(FPower, 0);
  Column(FHeart, 1);
  Column(FCadence, 2);
  Place(FIndicator, 14 / S, IfThen(FHasComparison, 100, 96) / S, 9 / S, 9 / S);
  FHint.FontSize := 12 / S;
  AtTop(FHint, 30 / S, IfThen(FHasComparison, 96, 92) / S);
  FRefresh := 0;
end;

procedure TTrainingFocusPanel.Update(const SecondsPassed: Single; var HandleInput: Boolean);
var P, C, H, Status, Meter, Reading, Delta: String; Power: TRideMenuStatus; S: Single;
    Compare: Boolean;
begin
  inherited;
  FRefresh := FRefresh - SecondsPassed;
  if FRefresh > 0 then Exit;
  Compare := (DeviceService <> nil) and (DeviceService.ComparisonPowerLineCount > 0);
  if Compare <> FHasComparison then begin
    FHasComparison := Compare;
    Resize;
  end;
  FRefresh := 0.1;
  S := FocusLayout(EffectiveWidth, EffectiveHeight, UIScale).Scale;
  RefreshRideTimeLabel(FTime, 0, FShownSecond);
  P := '—'; C := '—'; H := '—';
  Power := RideMenuStatus;
  if Power.Fresh then P := IntToStr(Power.Watts);
  if DeviceService <> nil then begin
    if (DeviceService.Cadence <> nil) and DeviceService.Cadence.HasData and
      (DeviceService.Cadence.DataAgeSec < 3) then C := IntToStr(Round(DeviceService.Cadence.Instant));
    if (DeviceService.HR <> nil) and DeviceService.HR.HasData and
      (DeviceService.HR.DataAgeSec < 3) then H := IntToStr(Round(DeviceService.HR.Instant));
  end;
  if FHasComparison then begin
    DeviceService.ComparisonPowerRow(0, UiText('W'), Meter, Reading, Delta);
    FComparisonPower.Caption := Reading;
    FComparisonDelta.Caption := Delta;
    FitText(FComparisonName, Meter, FCard.Width - 126 / S - FComparisonDelta.EffectiveWidth);
    FComparisonName.Tooltip := Meter;
  end;
  FPower.Caption := P + UiText(' W');
  FCadence.Caption := C + ' ' + UiText('rpm');
  FHeart.Caption := H + ' ' + UiText('bpm');
  FitText(FWork, UiText('Today') + '  ' + Format('%.1f', [DailyTraining.WorkJoules / 1000]) +
    ' ' + UiText('kJ') + Format('  ·  %.1f TSS', [DailyTraining.TSS]), FCard.Width - 116 / S);
  FIndicator.Color := Vector4(0.958, 0.685, 0.235, 1);
  if SensorLog.ErrorText <> '' then begin
    Status := SensorLog.ErrorText;
    FIndicator.Color := Vector4(0.87, 0.11, 0.24, 1);
  end else if Power.Signal = msSimulation then begin
    Status := UiText('Data from FIT simulation');
    FIndicator.Color := MenuAccent;
  end else if WorkoutPlayer.State = wsPaused then
    Status := UiText('Paused')
  else if TimerOnly and not Power.Fresh and (WorkoutPlayer.State = wsRunning) then
    Status := UiText('Timer without measured power')
  else if not RideHistory.HasRecordedTime then
    Status := UiText('Not recorded')
  else if not Power.Fresh then
    Status := UiText('Waiting for the power signal')
  else begin
    Status := UiText('Recording');
    FIndicator.Color := MenuSuccess;
  end;
  FitText(FHint, Status, FCard.Width - 46 / S);
  if FHint.Caption <> Status then FHint.Tooltip := Status else FHint.Tooltip := '';
end;

end.

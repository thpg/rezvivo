unit GameRideChartPanel;
{$mode objfpc}{$H+}{$codepage UTF8}
interface

uses Classes, SysUtils, CastleUIControls, CastleControls, GameMenuTheme,
  GameRideSeries, GameRideChartPlot;

type
  TRideChartPanel=class(TMenuPanel)
  private
    FState:TRideChartWindow;
    FPlot:TRideChartPlot;
    FStamp,FPrevious,FNext,FStep,FIn,FOut,FReset:TMenuButton;
    FRange:TMenuLabel;
    FMetric:array[TRideMetric] of record
      Button:TMenuButton;
      Title,Reading:TMenuLabel;
    end;
    FCompact:Boolean;
    FPrevCursor,FPrevFirst,FPrevLast:Integer;
    FPrevPinned:Boolean;
    procedure ClickTool(Sender:TObject);
    procedure ClickMetric(Sender:TObject);
    procedure Readouts;
    procedure AddMetric(M:TRideMetric;X,Y,W,H:Single);
  public
    procedure Setup(State:TRideChartWindow;Scroller:TCastleScrollView;W:Single);
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;

implementation
uses Math, CastleVectors, CastleColors, GameMenuKit, UiTranslations;

const
  RangeDash:string=' – ';
  Separator:string='  ·  ';
  Approx:string='~';
  MetricKey:array[TRideMetric]of string=('Power','Power 2','Target','Difference',
    'Heart rate','Cadence','Speed','Gradient','Elevation','Distance','Work',
    'Temperature','Calories','Resistance','Avg. power','Avg. cadence','Device time','Moving');
  MetricID:array[TRideMetric]of string=('Power','Second','Target','Delta','Heart',
    'Cadence','Speed','Grade','Elevation','Distance','Work','Temperature','Calories',
    'Resistance','AveragePower','AverageCadence','SensorTime','Moving');

procedure TRideChartPanel.ClickMetric(Sender:TObject);
begin
  FState.Toggle(TRideMetric(TComponent(Sender).Tag));
end;

procedure TRideChartPanel.ClickTool(Sender:TObject);
var I:Integer;
begin
  I:=FState.Series.StepAt(FState.Cursor);
  if Sender=FIn then FState.Zoom(0.5,FState.Cursor)
  else if Sender=FOut then FState.Zoom(2,FState.Cursor)
  else if Sender=FReset then begin
    FState.Pinned:=False;FState.Select(0,FState.Series.Duration);
  end else if Sender=FStamp then FState.Pinned:=not FState.Pinned
  else if Sender=FPrevious then FState.ShowStep(I-1)
  else if Sender=FNext then FState.ShowStep(I+1)
  else if Sender=FStep then FState.ShowStep(I)
  else if FState.Active=FState.Series.Available then FState.Active:=FState.Defaults
  else FState.Active:=FState.Series.Available;
  Readouts;
end;

procedure TRideChartPanel.AddMetric(M:TRideMetric;X,Y,W,H:Single);
var Swatch:TMenuPanel;OnPlot:Boolean;Ink,Base:TCastleColor;
begin
  OnPlot:=M in FState.Active;
  Ink:=ChartInk(M);
  with FMetric[M] do begin
    Button:=NewButton(Self,'Chart'+MetricID[M],'',@ClickMetric,mbWhite,Ord(M));
    Place(Button,X,Y,W,H);
    if OnPlot then begin
      Base:=MenuSurface*0.92+Ink*0.08;Base.W:=1;
      Button.CustomColorNormal:=Base;
      Button.CustomColorFocused:=MenuSurface*0.84+Ink*0.16;
    end else Button.CustomColorNormal:=MenuBackground;
    Swatch:=NewPanel(Button,5);
    Swatch.CapturesEvents:=False;
    Swatch.Stroke:=Ink;
    if OnPlot then Swatch.Color:=Ink else Swatch.Color:=MenuSurface;
    Place(Swatch,8,IfThen(FCompact,9,(H-10)/2),10,10);
    Title:=NewText(Button,'',IfThen(FCompact,12,13),OnPlot);
    if not OnPlot then Title.Color:=MenuMuted;
    Reading:=NewText(Button,'',14,True);
    Reading.Name:='ChartValue'+MetricID[M];
    Title.Caption:=UiText(MetricKey[M]);
    if FCompact then begin
      FitText(Title,Title.Caption,W-29);AtTop(Title,23,4);
      AtTop(Reading,9,H-23);
    end else AtMiddle(Title,25);
  end;
end;

procedure TRideChartPanel.Readouts;
var M:TRideMetric;Idx,I,TimeShown:Integer;
    V:Single;ValueText,Suffix:string;W,Limit:Single;
begin
  FPrevCursor:=FState.Cursor;FPrevFirst:=FState.First;
  FPrevLast:=FState.Last;FPrevPinned:=FState.Pinned;
  Idx:=FState.Series.Near(FState.Cursor);
  TimeShown:=FState.Cursor;
  if Idx>=0 then TimeShown:=EnsureRange(FState.Series.Samples[Idx].Time,FState.First,FState.Last);
  if FState.Pinned then FStamp.Style:=mbPrimary else FStamp.Style:=mbSecondary;
  ValueText:=ChartClock(TimeShown);
  if (FState.Span<60000) and FState.Series.IsJournal and (TimeShown<3600000) then
    ValueText:=ValueText+Format('.%.3d',[TimeShown mod 1000]);
  if FState.Series.Paused(FState.Cursor) then ValueText:='II  '+ValueText;
  FStamp.Caption:=ValueText;
  if FRange<>nil then begin
    ValueText:=ChartClock(FState.First)+RangeDash+ChartClock(FState.Last);
    if ((Width>750) or (Width<620)) and (Length(FState.Series.Pauses)>0) then
      ValueText:=UiText('Timer')+' '+ChartClock(FState.Series.TimerAt(TimeShown)+500)+Separator+ValueText;
    if (Width>806) or ((Width>=302) and (Width<620)) then begin
      if FState.Series.IsJournal then Suffix:='CSV' else Suffix:='FIT';
      ValueText:=ValueText+Separator+Suffix;
    end;
    FitText(FRange,ValueText,IfThen(Width<620,Width-28,Width-424));
  end;
  FIn.Enabled:=FState.Span>FState.Minimum;
  FOut.Enabled:=FState.Span<FState.Series.Duration;
  FReset.Enabled:=FOut.Enabled;
  if FStep<>nil then begin
    I:=FState.Series.StepAt(FState.Cursor);
    FPrevious.Enabled:=I>0;FNext.Enabled:=I<High(FState.Series.Steps);
    FStep.Enabled:=I>=0;
    if I>=0 then ValueText:=IntToStr(I+1) else ValueText:='—';
    if FStep.Width<85 then FStep.Caption:='#'+ValueText
    else FitButton(FStep,UiText('Interval')+' '+ValueText,8);
  end;
  for M in FState.Series.Available do with FMetric[M] do begin
    V:=NoReading;
    if Idx>=0 then V:=FState.Series.Samples[Idx].Value[M];
    if V=NoReading then ValueText:='—'
    else if M=rcDeviceTime then ValueText:=ChartClock(Round(V*1000))
    else if M=rcMoving then begin
      if V=1 then ValueText:=UiText('Yes') else ValueText:=UiText('No');
    end
    else begin
      ValueText:=ChartNumber(V,ChartDigits[M]);
      if (M=rcWork) and FState.Series.EstimatedWork then ValueText:=Approx+ValueText;
      Suffix:=ChartUnit(M);
      if Suffix<>'' then ValueText:=ValueText+' '+Suffix;
      if M=rcDiff then begin
        if V>0 then ValueText:='+'+ValueText;
        if FState.Series.Samples[Idx].Value[rcPower]>0 then begin
          Suffix:=ChartNumber(V*100/FState.Series.Samples[Idx].Value[rcPower],1);
          if V>0 then Suffix:='+'+Suffix;
          Suffix:=' ('+Suffix+'%)';
          if Reading.Font.TextWidth(ValueText+Suffix)/UIScale<Button.Width-IfThen(FCompact,15,93) then
            ValueText:=ValueText+Suffix;
        end;
      end;
    end;
    if Reading.Caption<>ValueText then begin
      W:=Button.Width;
      FitText(Reading,ValueText,W-IfThen(FCompact,15,84));
      if not FCompact then begin
        Limit:=Reading.Font.TextWidth(Reading.Caption)/UIScale;
        AtMiddle(Reading,W-Limit-10);
        FitText(Title,UiText(MetricKey[M]),W-44-Limit);
      end;
    end;
  end;
end;

procedure TRideChartPanel.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if (FState<>nil) and ((FPrevCursor<>FState.Cursor) or (FPrevFirst<>FState.First) or
    (FPrevLast<>FState.Last) or (FPrevPinned<>FState.Pinned)) then Readouts;
end;

procedure TRideChartPanel.Setup(State:TRideChartWindow;Scroller:TCastleScrollView;W:Single);
var
  Pad,X,Y,CW,Side,Gap,ToolH,PlotW,ColumnW,RowH,ToolW:Single;
  Narrow:Boolean;
  Heading,Hint:TMenuLabel;
  AllButton:TMenuButton;
  M:TRideMetric;
  I,Cols:Integer;
  function Tool(const ID,LabelKey:string;Size:Single):TMenuButton;
  begin
    Result:=NewButton(Self,'Chart'+ID,'',@ClickTool,mbSecondary);
    Place(Result,X,Y,Size,ToolH);
    Result.FontSize:=IfThen(Narrow,12,14);
    if Size=ToolH then
      Result.FontSize:=19;
    FitButton(Result,UiText(LabelKey),10);
    X:=X+Size+Gap;
  end;
begin
  FState:=State;
  Name:='RideCharts';
  Width:=W;Radius:=17;
  Narrow:=W<560;
  FCompact:=W<754;
  Pad:=IfThen(Narrow,10,18);
  CW:=W-2*Pad;
  ToolH:=37;Gap:=IfThen(Narrow,5,8);
  X:=Pad;Y:=Pad;
  Heading:=NewText(Self,'',IfThen(Narrow,18,21),True);
  Heading.CustomFont:=MenuHeading;
  FitText(Heading,UiText('Ride charts'),IfThen(Narrow,CW,CW-354));
  AtTop(Heading,X,Y+IfThen(Narrow,1,6));
  if Narrow then Y:=Y+34 else X:=W-Pad-348;
  ToolW:=IfThen(Narrow,(CW-2*ToolH-3*Gap)/2,125);
  AllButton:=Tool('All','All metrics',ToolW);
  if FState.Active=FState.Series.Available then FitButton(AllButton,UiText('Default view'),10);
  FOut:=Tool('Out','−',ToolH);
  FIn:=Tool('In','+',ToolH);
  FReset:=Tool('Reset','Full ride',ToolW);
  Y:=Y+ToolH+8;X:=Pad;
  FStamp:=Tool('Stamp','',IfThen(Narrow,96,116));
  FStamp.CustomFont:=MenuFont(True);
  FStamp.FontSize:=IfThen(Narrow,13,16);
  if Length(State.Series.Steps)>0 then begin
    FPrevious:=Tool('Previous','‹',ToolH);
    FStep:=Tool('Interval','',Min(139,W-Pad-X-Gap-ToolH));
    FNext:=Tool('Next','›',ToolH);
  end;
  FRange:=NewText(Self,'',IfThen(W<620,11,13));
  FRange.Color:=MenuMuted;
  if W<620 then begin
    AtTop(FRange,Pad,Y+ToolH+5);
    Y:=Y+19;
  end else begin
    FRange.Anchor(hpRight,-18);
    FRange.Anchor(vpTop,-72);
  end;
  Y:=Y+ToolH+9;
  FPlot:=TRideChartPlot.Create(Self);InsertFront(FPlot);
  FPlot.Name:='RidePlot';
  FPlot.Setup(State,Scroller,Narrow);
  Side:=IfThen(FCompact,0,Min(270,Max(246,CW*0.285)));
  PlotW:=IfThen(FCompact,CW,CW-Side-14);
  Place(FPlot,Pad,Y,PlotW,FPlot.Height);
  if FCompact then begin
    Cols:=EnsureRange(Floor(CW/145),1,4);
    if (CW>=252) and (Cols=1) then Cols:=2;
    Y:=Y+FPlot.Height+8;
    ColumnW:=(CW+5)/Cols;RowH:=53;X:=Pad;
  end else begin
    Cols:=1;ColumnW:=Side+5;RowH:=38;X:=W-Pad-Side;
  end;
  I:=0;
  for M in State.Series.Available do begin
    AddMetric(M,X+(I mod Cols)*ColumnW,Y+(I div Cols)*RowH,ColumnW-5,RowH-4);
    Inc(I);
  end;
  Y:=Y+Max(IfThen(FCompact,0,FPlot.Height),((I+Cols-1) div Cols)*RowH);
  Hint:=NewText(Self,UiText('Select metrics. Tap to pin a point or drag to zoom.'),12);
  Hint.Color:=MenuMuted;Hint.MaxWidth:=CW;AtTop(Hint,Pad,Y+8);
  Height:=Y+Hint.EffectiveHeight+8+Pad;
  Readouts;
end;
end.

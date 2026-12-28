{ Time-aligned chart lanes for ride history. Cache the envelope and drawing
  vertices independently. Moving the cursor does not scan the journal. }
unit GameRideChartPlot;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes, SysUtils, CastleUIControls, CastleControls, CastleKeysMouse,
  CastleVectors, CastleColors, CastleRectangles, GameRideSeries;
type
  TChartVertices=array of TVector2;
  TChartTrace=record
    Index:TChartIndices;
    Lines,Fill:TChartVertices;
  end;
  TChartLane=record
    Metrics:TRideMetrics;
    Key:TRideMetric;
    MinV,MaxV,TopY,BottomY:Single;
    Empty:Boolean;
  end;
  TRideChartPlot=class(TCastleUserInterfaceFont)
  private
    FView:TRideChartWindow;
    FScroll:TCastleScrollView;
    FTrace:array[TRideMetric] of TChartTrace;
    FPreview:TChartTrace;
    FPreviewLane:TChartLane;
    FLanes:array of TChartLane;
    FBounds,FPlot,FMini:TFloatRectangle;
    FScale,FStartX,FStartY,FLastY:Single;
    FFirst,FLast,FPixels,FOrigin,FStartTime,FStartCursor:Integer;
    FDown,FPanning,FVertical,FSelecting,FWasPinned,FCompact:Boolean;
    function ScreenTime(Pixel:Single):Integer;
    function ScreenX(MS:Integer):Single;
    function ScreenY(const Lane:TChartLane;V:Single):Single;
    procedure Ranges;
    procedure Project(var Trace:TChartTrace;const Lane:TChartLane;
      M:TRideMetric;Mini:Boolean);
    procedure Grid;
    procedure Marks;
    procedure Pan(Pixel:Single);
  public
    procedure Setup(State:TRideChartWindow;Scroller:TCastleScrollView;Narrow:Boolean);
    procedure Render;override;
    function Press(const Event:TInputPressRelease):Boolean;override;
    function Release(const Event:TInputPressRelease):Boolean;override;
    function Motion(const Event:TInputMotion):Boolean;override;
  end;

function ChartInk(M:TRideMetric):TCastleColor;
function ChartUnit(M:TRideMetric):string;
function ChartNumber(V:Single;Places:Integer):string;

implementation

uses Math, CastleFonts, CastleGLUtils, CastleRenderOptions, GameMenuTheme,
  UiTranslations;

function ChartInk(M:TRideMetric):TCastleColor;
const Ink:array[TRideMetric] of LongWord=(
  $057672,$CF5B19,$7156B6,$91387E,$CB3B58,$2865C0,$417E2E,
  $925B25,$6855A0,$107192,$99552C,$AF4F43,$AA6322,$7A52A7,
  $29694A,$2E5389,$465971,$556832);
var C:LongWord;
begin
  C:=Ink[M];
  Result:=Vector4((C shr 16)/255,((C shr 8) and 255)/255,(C and 255)/255,1);
end;

function ChartUnit(M:TRideMetric):string;
begin
  case M of
    rcPower,rcSecond,rcTarget,rcDiff,rcAvgPower:Result:=UiText('W');
    rcHeart:Result:=UiText('bpm');
    rcCadence,rcAvgCadence:Result:=UiText('rpm');
    rcSpeed:Result:=UiText('km/h');
    rcGrade:Result:='%';
    rcAlt:Result:=UiText('m');
    rcDistance:Result:=UiText('km');
    rcWork:Result:=UiText('kJ');
    rcTemp:Result:='°C';
    rcCalories:Result:=UiText('kcal');
    else Result:='';
  end;
end;

function ChartNumber(V:Single;Places:Integer):string;
const Fmt:array[0..2]of string=('0','0.0','0.00');
begin
  Result:=FormatFloat(Fmt[Places],V);
  if (Places>0) and ((UiLanguage='ru') or (UiLanguage='de') or
    (UiLanguage='fr') or (UiLanguage='pt') or (UiLanguage='it') or (UiLanguage='es')) then
    Result:=StringReplace(Result,'.',',',[]);
end;

procedure TRideChartPlot.Setup(State:TRideChartWindow;Scroller:TCastleScrollView;Narrow:Boolean);
var N:Integer;M:TRideMetric;
begin
  FView:=State;FScroll:=Scroller;FCompact:=Narrow;
  CustomFont:=MenuFont;FontSize:=IfThen(Narrow,10,11);
  FFirst:=-1;
  for M in FView.Active do begin
    if (M in PowerGroup) and (Length(FLanes)>0) then Continue;
    N:=Length(FLanes);SetLength(FLanes,N+1);
    FLanes[N].Key:=M;
    if M in PowerGroup then FLanes[N].Metrics:=FView.Active*PowerGroup
    else FLanes[N].Metrics:=[M];
  end;
  for M in FView.Series.Available do begin FPreviewLane.Key:=M;Break end;
  N:=Length(FLanes);
  Height:=Max(IfThen(Narrow,284,334),N*IfThen(Narrow,57,64)+
    IfThen(FView.Active*PowerGroup<>[],64,0))+78;
end;

function TRideChartPlot.ScreenTime(Pixel:Single):Integer;
begin
  Result:=FView.First+Round(EnsureRange((Pixel-FPlot.Left)/Max(1,FPlot.Width),0,1)*FView.Span);
end;

function TRideChartPlot.ScreenX(MS:Integer):Single;
begin Result:=FPlot.Left+FPlot.Width*((MS-FView.First)/FView.Span) end;

function TRideChartPlot.ScreenY(const Lane:TChartLane;V:Single):Single;
var S:Single;
begin
  with Lane do begin
    if MaxV=MinV then S:=0.5 else S:=EnsureRange((V-MinV)/(MaxV-MinV),0,1);
    Result:=BottomY+(TopY-BottomY)*(0.08+0.84*S);
  end;
end;

procedure TRideChartPlot.Ranges;
var I,J:Integer;K:TRideMetric;
  procedure Scale(var Lane:TChartLane;const Points:TChartIndices;M:TRideMetric);
  var Idx:Integer;V:Single;
  begin
    for Idx in Points do if Idx>=0 then begin
      V:=FView.Series.Samples[Idx].Value[M];
      with Lane do begin
        if Empty then begin MinV:=V;MaxV:=V;Empty:=False end
        else begin MinV:=Min(V,MinV);MaxV:=Max(V,MaxV) end;
      end;
    end;
  end;
begin
  J:=Max(1,Round(FPlot.Width));
  if J<>FPixels then begin
    FPixels:=J;
    FPreview.Index:=FView.Series.Trace(FPreviewLane.Key,0,FView.Series.Duration,J);
    FPreviewLane.Empty:=True;
    Scale(FPreviewLane,FPreview.Index,FPreviewLane.Key);
  end;
  FFirst:=FView.First;FLast:=FView.Last;
  for I:=0 to High(FLanes) do with FLanes[I] do begin
    Empty:=True;
    for K in Metrics do begin
      FTrace[K].Index:=FView.Series.Trace(K,FFirst,FLast,J);
      Scale(FLanes[I],FTrace[K].Index,K);
    end;
    if (Key in PowerGroup+[rcDiff,rcGrade]) and not Empty then begin
      MinV:=Min(MinV,0);MaxV:=Max(MaxV,0);
    end;
  end;
end;

procedure TRideChartPlot.Project(var Trace:TChartTrace;const Lane:TChartLane;
  M:TRideMetric;Mini:Boolean);
var I,J,NL,NF:Integer;Prev,Pt,Corner:TVector2;Connected,Area,Step:Boolean;
  procedure Segment(const A,B:TVector2);
  begin
    if NL+2>Length(Trace.Lines) then SetLength(Trace.Lines,Max(32,2*NL));
    Trace.Lines[NL]:=A;Trace.Lines[NL+1]:=B;Inc(NL,2);
  end;
  { Screen-anchored dashes keep the measured line visible under a matching
    target. Using a fixed pattern also works when points are subpixel. }
  procedure Target(const A,B:TVector2);
  var X,Left,Right,Period:Single;
  begin
    Period:=9*FScale;
    X:=FPlot.Left+Floor((A.X-FPlot.Left)/Period)*Period;
    while X<B.X do begin
      Left:=Max(A.X,X);Right:=Min(B.X,X+5*FScale);
      if Right>Left then Segment(Vector2(Left,A.Y),Vector2(Right,A.Y));
      X:=X+Period;
    end;
  end;
begin
  if Length(Trace.Index)=0 then begin Trace.Lines:=nil;Trace.Fill:=nil;Exit end;
  NL:=0;NF:=0;Connected:=False;
  SetLength(Trace.Lines,Length(Trace.Index)*4);
  Area:=not Mini and not(M in PowerGroup);
  if Area then SetLength(Trace.Fill,Length(Trace.Index)*6);
  Step:=not Mini and (M in [rcTarget,rcMoving]);
  Prev:=Vector2(0,0);
  for I:=0 to High(Trace.Index) do begin
    J:=Trace.Index[I];
    if J<0 then begin Connected:=False;Continue end;
    with FView.Series.Samples[J] do begin
      if Mini then Pt.X:=FMini.Left+FMini.Width*(Time/FView.Series.Duration)
      else Pt.X:=ScreenX(Time);
      Pt.Y:=ScreenY(Lane,Value[M]);
    end;
    if Connected then begin
      if Step then begin
        Corner:=Vector2(Pt.X,Prev.Y);
        if M=rcTarget then Target(Prev,Corner) else Segment(Prev,Corner);
        if Corner.Y<>Pt.Y then Segment(Corner,Pt);
      end else Segment(Prev,Pt);
      if Area then begin
        Trace.Fill[NF]:=Prev;Trace.Fill[NF+1]:=Vector2(Prev.X,Lane.BottomY);
        if Step then Trace.Fill[NF+2]:=Corner else Trace.Fill[NF+2]:=Pt;
        Trace.Fill[NF+3]:=Trace.Fill[NF+2];
        Trace.Fill[NF+4]:=Vector2(Prev.X,Lane.BottomY);
        Trace.Fill[NF+5]:=Vector2(Pt.X,Lane.BottomY);Inc(NF,6);
      end;
    end else if (I=High(Trace.Index)) or (Trace.Index[I+1]<0) then
      Segment(Pt-Vector2(FScale,0),Pt+Vector2(FScale,0));
    Connected:=True;Prev:=Pt;
  end;
  SetLength(Trace.Lines,NL);
  SetLength(Trace.Fill,NF);
end;

procedure TRideChartPlot.Grid;
var I,N,MS,D:Integer;X,Y,X0,X1:Single;LabelText:string;C:TCastleColor;
  function AxisText(M:TRideMetric;V:Single):string;
  begin
    if M=rcDeviceTime then Result:=ChartClock(Round(V*1000))
    else Result:=ChartNumber(V,D);
  end;
  procedure CaptionAt(const S:string;AtY:Single;const Color:TCastleColor);
  begin
    Font.Print(FPlot.Left-6*FScale-Font.TextWidth(S),AtY-Font.TextHeight('0')/2,Color,S);
  end;
begin
  N:=EnsureRange(Floor(FPlot.Width/FScale/80),2,12);
  N:=Max(1,Min(N,FView.Span div 1000));
  for I:=0 to N do begin
    MS:=FFirst+Round(FView.Span*(I/N));
    X:=ScreenX(MS);
    DrawRectangle(FloatRectangle(X,FPlot.Bottom,1,FPlot.Height),MenuBorder);
    LabelText:=ChartClock(MS);
    Font.Print(X-Font.TextWidth(LabelText)*IfThen(I=0,0.0,IfThen(I=N,1.0,0.5)),FPlot.Bottom-17*FScale,MenuMuted,LabelText);
  end;
  with FView.Series do begin
    if Length(Steps)<300 then for I:=0 to High(Steps) do begin
      MS:=Steps[I].Time;
      if (MS>FFirst) and (MS<FLast) then
        DrawRectangle(FloatRectangle(ScreenX(MS),FPlot.Bottom,1,FPlot.Height),Vector4(0.78,0.84,0.83,1));
    end;
    for I:=0 to High(Pauses) do begin
      if Pauses[I].Start>FLast then Break;
      if Pauses[I].Stop<FFirst then Continue;
      X0:=ScreenX(Max(FFirst,Pauses[I].Start));X1:=ScreenX(Min(FLast,Pauses[I].Stop));
      DrawRectangle(FloatRectangle(X0,FPlot.Bottom,Max(1,X1-X0),FPlot.Height),Vector4(0.95,0.93,0.88,1));
      if X1-X0>16*FScale then begin
        X:=(X0+X1)*0.5;
        DrawRectangle(FloatRectangle(X-3*FScale,FPlot.Top-14*FScale,2*FScale,9*FScale),MenuWarning);
        DrawRectangle(FloatRectangle(X+FScale,FPlot.Top-14*FScale,2*FScale,9*FScale),MenuWarning);
      end;
    end;
  end;
  for I:=0 to High(FLanes) do with FLanes[I] do begin
    DrawRectangle(FloatRectangle(FPlot.Left,TopY,FPlot.Width,1),MenuBorder);
    DrawRectangle(FloatRectangle(FPlot.Left,BottomY,FPlot.Width,1),MenuBorder);
    C:=ChartInk(Key);Y:=(TopY+BottomY)*0.5;
    D:=0;
    if (MaxV-MinV<10) or (Key=rcDistance) then D:=ChartDigits[Key];
    if not Empty then begin
      if (MaxV>0) and (MinV<0) then
        DrawRectangle(FloatRectangle(FPlot.Left,ScreenY(FLanes[I],0),FPlot.Width,1),Vector4(0.67,0.75,0.77,1));
      CaptionAt(AxisText(Key,MaxV),ScreenY(FLanes[I],MaxV),MenuMuted);
      if MinV<>MaxV then CaptionAt(AxisText(Key,MinV),ScreenY(FLanes[I],MinV),MenuMuted)
      else Y:=TopY-6*FScale;
    end;
    LabelText:=ChartUnit(Key);
    if LabelText<>'' then CaptionAt(LabelText,Y,C)
    else DrawRectangle(FloatRectangle(FPlot.Left-15*FScale,Y,8*FScale,2*FScale),C);
  end;
end;

procedure TRideChartPlot.Marks;
var Idx,I:Integer;M:TRideMetric;X,Y,L,R:Single;Pt:TVector2;
  procedure ShowPinned(const Lane:TChartLane);
  var S:string;K:TRideMetric;V,H,W,T,Left:Single;N:Integer;
  begin
    { On a phone the full readout is below the chart. Show the pinned
      values beside the line as well, in the same order as the legend. }
    N:=0;
    for K in Lane.Metrics do Inc(N);
    H:=17*FScale;
    T:=(Lane.TopY+Lane.BottomY+N*H)/2;
    for K in Lane.Metrics do begin
      V:=FView.Series.Samples[Idx].Value[K];
      if V=NoReading then S:='—'
      else if K=rcDeviceTime then S:=ChartClock(Round(V*1000))
      else if K=rcMoving then begin
        if V=1 then S:=UiText('Yes') else S:=UiText('No');
      end else begin
        S:=ChartNumber(V,ChartDigits[K]);
        if (K=rcDiff) and (V>0) then S:='+'+S;
        if (K=rcWork) and FView.Series.EstimatedWork then S:='~'+S;
      end;
      W:=Font.TextWidth(S)+13*FScale;
      if X+W+10*FScale>FPlot.Right then Left:=X-W-8*FScale else Left:=X+8*FScale;
      T:=T-H;
      DrawMenuPanel(FloatRectangle(Left,T,W,H-FScale),3*FScale,MenuSurface);
      DrawRectangle(FloatRectangle(Left+2*FScale,T+3*FScale,2*FScale,H-7*FScale),ChartInk(K));
      Font.Print(Left+7*FScale,T+(H-Font.TextHeight('0'))*0.5,MenuText,S);
    end;
  end;
begin
  DrawMenuPanel(FMini,5*FScale,MenuInset);
  if Length(FPreview.Lines)>0 then
    DrawPrimitive2D(pmLines,FPreview.Lines,Vector4(0.35,0.57,0.62,1),bsSrcAlpha,bdOneMinusSrcAlpha,False,Max(1,FScale));
  L:=FMini.Left+FMini.Width*(FFirst/FView.Series.Duration);
  R:=FMini.Left+FMini.Width*(FLast/FView.Series.Duration);
  if L>FMini.Left then DrawRectangle(FloatRectangle(FMini.Left,FMini.Bottom,L-FMini.Left,FMini.Height),Vector4(0.1,0.26,0.28,0.17));
  if R<FMini.Right then DrawRectangle(FloatRectangle(R,FMini.Bottom,FMini.Right-R,FMini.Height),Vector4(0.1,0.26,0.28,0.17));
  DrawRectangleOutline(FloatRectangle(L,FMini.Bottom,Max(1,R-L),FMini.Height),MenuAccent,Max(1,FScale));
  DrawRectangle(FloatRectangle(L,FMini.Bottom+7*FScale,3*FScale,FMini.Height-14*FScale),MenuAccent);
  DrawRectangle(FloatRectangle(R-3*FScale,FMini.Bottom+7*FScale,3*FScale,FMini.Height-14*FScale),MenuAccent);
  X:=ScreenX(FView.Cursor);
  if FSelecting then begin
    L:=ScreenX(FStartTime);
    DrawRectangle(FloatRectangle(Min(X,L),FPlot.Bottom,Abs(X-L),FPlot.Height),Vector4(0,0.42,0.48,0.16));
  end;
  Idx:=FView.Series.Near(FView.Cursor);
  if Idx>=0 then X:=ScreenX(EnsureRange(FView.Series.Samples[Idx].Time,FFirst,FLast));
  DrawRectangle(FloatRectangle(X,FPlot.Bottom,Max(1,1.3*FScale),FPlot.Height),MenuText);
  if Idx<0 then Exit;
  for I:=0 to High(FLanes) do if not FLanes[I].Empty then
    for M in FLanes[I].Metrics do begin
      Y:=FView.Series.Samples[Idx].Value[M];if Y=NoReading then Continue;
      Pt:=Vector2(X,ScreenY(FLanes[I],Y));
      DrawCircle(Pt,4.4*FScale,4.4*FScale,MenuSurface,16);
      DrawCircle(Pt,3.1*FScale,3.1*FScale,ChartInk(M),16);
    end;
  if FCompact and FView.Pinned and not FSelecting then
    for I:=0 to High(FLanes) do if not FLanes[I].Empty then ShowPinned(FLanes[I]);
end;

procedure TRideChartPlot.Render;
var I:Integer;M:TRideMetric;R:TFloatRectangle;A,B,Y,T:Single;
    C:TCastleColor;Changed:Boolean;
begin
  inherited;
  if (FView=nil) or (Length(FLanes)=0) then Exit;
  R:=RenderRect;
  if (R.Width<70*UIScale) or (R.Height<130*UIScale) then Exit;
  Changed:=(FBounds.Left<>R.Left) or (FBounds.Bottom<>R.Bottom) or
    (FBounds.Width<>R.Width) or (FBounds.Height<>R.Height) or (FScale<>UIScale);
  if Changed or (FFirst<>FView.First) or (FLast<>FView.Last) then begin
    FBounds:=R;FScale:=UIScale;
    A:=IfThen(R.Width<520*FScale,46,54)*FScale;
    FPlot:=FloatRectangle(R.Left+A,R.Bottom+69*FScale,R.Width-A-6*FScale,R.Height-72*FScale);
    FMini:=FloatRectangle(R.Left+2*FScale,R.Bottom+3*FScale,R.Width-4*FScale,36*FScale);
    if (FPixels<>Round(FPlot.Width)) or (FFirst<>FView.First) or (FLast<>FView.Last) then Ranges;
    B:=IfThen((Length(FLanes)>1) and (FLanes[0].Key in PowerGroup),64,0)*FScale;
    T:=(FPlot.Height-B)/Length(FLanes);
    Y:=FPlot.Top;
    for I:=0 to High(FLanes) do begin
      FLanes[I].TopY:=Y-5*FScale;
      Y:=Y-T;
      if I=0 then Y:=Y-B;
      FLanes[I].BottomY:=Y+5*FScale;
      for M in FLanes[I].Metrics do Project(FTrace[M],FLanes[I],M,False);
    end;
    if Changed then begin
      FPreviewLane.BottomY:=FMini.Bottom+3*FScale;
      FPreviewLane.TopY:=FMini.Top-3*FScale;
      Project(FPreview,FPreviewLane,FPreviewLane.Key,True);
    end;
  end;
  Grid;
  for I:=0 to High(FLanes) do
    for M in FLanes[I].Metrics do begin
      C:=ChartInk(M);
      if Length(FTrace[M].Fill)>0 then begin
        C.W:=0.08;DrawPrimitive2D(pmTriangles,FTrace[M].Fill,C);C.W:=1;
      end;
      if Length(FTrace[M].Lines)>0 then
        DrawPrimitive2D(pmLines,FTrace[M].Lines,C,bsSrcAlpha,bdOneMinusSrcAlpha,False,Max(1,1.65*FScale));
    end;
  Marks;
end;

procedure TRideChartPlot.Pan(Pixel:Single);
var Shift:Integer;
begin
  Shift:=Round(((Pixel-FStartX)/Max(1,FMini.Width))*FView.Series.Duration);
  FView.Select(FOrigin+Shift,FView.Span,True);
end;

function TRideChartPlot.Press(const Event:TInputPressRelease):Boolean;
var PanCenter:Integer;
begin
  Result:=inherited;
  if (FView=nil) or (FScale=0) or not RenderRect.Contains(Event.Position) then Exit;
  if mkCtrl in Event.ModifiersDown then begin
    if Event.IsMouseWheel(mwUp) then begin FView.Zoom(0.67,ScreenTime(Event.Position.X));Exit(True) end;
    if Event.IsMouseWheel(mwDown) then begin FView.Zoom(1.5,ScreenTime(Event.Position.X));Exit(True) end;
  end;
  if Event.IsKey(keyArrowLeft) then begin FView.Move(-1);Exit(True) end;
  if Event.IsKey(keyArrowRight) then begin FView.Move(1);Exit(True) end;
  if not Event.IsMouseButton(buttonLeft) then Exit;
  FDown:=True;FVertical:=False;FSelecting:=False;
  FStartX:=Event.Position.X;FStartY:=Event.Position.Y;FLastY:=FStartY;
  FStartCursor:=FView.Cursor;FWasPinned:=FView.Pinned;
  FPanning:=FStartY<=FMini.Top+4*FScale;
  if FPanning then begin
    PanCenter:=Round(((FStartX-FMini.Left)/FMini.Width)*FView.Series.Duration);
    if (PanCenter<FView.First) or (PanCenter>FView.Last) then FView.Select(PanCenter-FView.Span div 2,FView.Span,True);
    FOrigin:=FView.First;
  end else begin
    FStartTime:=ScreenTime(FStartX);FView.Cursor:=FStartTime;
  end;
  Result:=True;
end;

function TRideChartPlot.Motion(const Event:TInputMotion):Boolean;
var DX,DY:Single;
begin
  Result:=inherited;
  if (FView=nil) or (FScale=0) then Exit;
  if not FDown then begin
    if not FView.Pinned and FPlot.Contains(Event.Position) and
       (Event.Pressed=[]) then FView.Cursor:=ScreenTime(Event.Position.X);
    Exit;
  end;
  DX:=Abs(Event.Position.X-FStartX);DY:=Abs(Event.Position.Y-FStartY);
  if not FSelecting and (DY>7*FScale) and (DY>DX) then FVertical:=True;
  if FVertical then begin
    FView.Cursor:=FStartCursor;
    FScroll.Scroll:=FScroll.Scroll+(Event.Position.Y-FLastY)/FScale;
    FLastY:=Event.Position.Y;
  end else if FPanning then Pan(Event.Position.X)
  else begin
    if DX>7*FScale then FSelecting:=True;
    FView.Cursor:=ScreenTime(Event.Position.X);
  end;
  Result:=True;
end;

function TRideChartPlot.Release(const Event:TInputPressRelease):Boolean;
var Size:Integer;
begin
  Result:=inherited;
  if not FDown or not Event.IsMouseButton(buttonLeft) then Exit;
  FDown:=False;
  if not FVertical and not FPanning then begin
    FView.Cursor:=ScreenTime(Event.Position.X);
    if FSelecting then begin
      Size:=Max(FView.Minimum,Abs(FView.Cursor-FStartTime));
      FView.Cursor:=FStartTime+(FView.Cursor-FStartTime) div 2;
      FView.Select(FView.Cursor-Size div 2,Size);
      FView.Pinned:=True;
    end else FView.Pinned:=not (FWasPinned and (Abs(FView.Cursor-FStartCursor)<FView.Span/FPlot.Width*9*FScale));
  end;
  FSelecting:=False;FPanning:=False;FVertical:=False;
  Result:=True;
end;
end.

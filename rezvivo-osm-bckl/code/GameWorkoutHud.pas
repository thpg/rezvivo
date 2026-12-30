unit GameWorkoutHud;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTheme,GameWorkoutPreview,GameDeviceService,GameWorkoutPlayer;
type
  TWorkoutHud=class(TCastleRectangleControl)
  private
    FProfileIndex:Integer;
    FTitle,FStep,FNext,FReference,FTrainerState:TCastleLabel;
    FChart:TWorkoutPreview;
    FCard:TMenuPanel;
    FDuration,FCountdown,FGoal,FIntensity:TCastleLabel;
    FFocusInterior,FStepWidth:Single;

    FPause,FMinus,FPlus,FSkip,FRestart,FContinue,FFinish:TMenuButton;
    FWattsMinus,FWattsPlus:TMenuButton;
    FLastTarget:Integer;
    FLastDevice:Pointer;
    FLastSend:QWord;
    FHadControl:Boolean;
    FFocusMode,FSingleTimer,FIndividualFinish:Boolean;
    procedure LayoutFocus;
    procedure EndIntervals(Sender:TObject);
    procedure ConfirmedFinish(Sender:TObject);
    procedure RestartIntervals(Sender:TObject);
    procedure SetFocusMode(Value:Boolean);
    procedure SetProfileIndex(Value:Integer);
    function RiderDevices:TGameDeviceService;
    function Player:TWorkoutPlayer;
    function RiderWeight:Single;
    procedure ClickPause(Sender:TObject);
    procedure ClickIntensity(Sender:TObject);
    procedure ClickReference(Sender:TObject);
    procedure ClickSkip(Sender:TObject);
    procedure ClickRestart(Sender:TObject);
    procedure ClickContinue(Sender:TObject);
    procedure ClickFinish(Sender:TObject);
    procedure RefreshControls;
  public
    OnFinishRide:TNotifyEvent;
    procedure ReleaseTrainer;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure Resize;override;
    procedure Step(Seconds:Single;WorldReady:Boolean;ShowHud:Boolean=True);
    procedure Refresh(WorldReady,ShowHud,WasDone:Boolean);
    function ControlsTrainer:Boolean;
    property SingleTimer:Boolean read FSingleTimer write FSingleTimer;
    property IndividualFinish:Boolean read FIndividualFinish write FIndividualFinish;
    property ProfileIndex:Integer read FProfileIndex write SetProfileIndex;
    property FocusMode:Boolean read FFocusMode write SetFocusMode;
  end;
implementation
uses Math,CastleVectors,CastleColors,UiTranslations,WorkoutFile,
  GameDeviceSensor,GameDeviceTypes,GameUserData,DebugLog,
  GameTrainerControl,GameRideCommands,GameWorkoutColors,GameTrainingWindow,
  GameMenuSheets,GameRideMenuStatus,GameFocusLayout,GameMenuKit;

function TWorkoutHud.RiderWeight:Single;
begin Result:=EffectiveRiderProfile(FProfileIndex).WeightKg;if Result<=0 then Result:=75;end;

function TWorkoutHud.RiderDevices:TGameDeviceService;
begin
  if DeviceService=nil then Exit(nil);
  Result:=DeviceService.ForRider(FProfileIndex);
end;

function TWorkoutHud.Player:TWorkoutPlayer;
begin Result:=WorkoutPlayerForRider(FProfileIndex) end;

procedure TWorkoutHud.SetProfileIndex(Value:Integer);
begin
  if (Value<0)or(Value>=MaxLocalRiders)then raise ERangeError.Create('Local rider index');
  if FProfileIndex=Value then Exit;
  { Finish the old participant's control transaction before changing context. }
  ReleaseTrainer;
  FProfileIndex:=Value;
  FChart.LoadWorkout(nil);
  RefreshControls;Resize;
end;

constructor TWorkoutHud.Create(AOwner:TComponent);
  function LabelControl(const N:String):TCastleLabel;
  begin Result:=TCastleLabel.Create(Self);Result.Name:=N;Result.Color:=White;InsertFront(Result);end;
  function Button(const N,Caption:String;Click:TNotifyEvent):TMenuButton;
  begin
    Result:=TMenuButton.Create(Self);Result.Name:=N;Result.AutoIcon:=False;
    Result.AutoSize:=False;BindUiText(Result,Caption);Result.OnClick:=Click;InsertFront(Result);
  end;
begin
  inherited;Name:='WorkoutHud';WidthFraction:=1;Color:=Vector4(0.025,0.045,0.065,0.95);
  Anchor(hpLeft);Anchor(vpBottom);Exists:=False;FLastTarget:=-1;
  FCard:=NewPanel(Self);FCard.CapturesEvents:=False;
  FDuration:=NewText(Self,'',12);FDuration.Name:='WorkoutDuration';FDuration.Color:=MenuMuted;
  FCountdown:=NewText(Self,'',18,True);FCountdown.Name:='WorkoutCountdown';FCountdown.Color:=MenuAccent;
  FGoal:=NewText(Self,'',15,True);FGoal.Name:='WorkoutGoal';FGoal.Color:=MenuAccent;
  FIntensity:=NewText(Self,'',13);FIntensity.Name:='WorkoutIntensity';
  FTitle:=LabelControl('WorkoutTitle');FStep:=LabelControl('WorkoutStep');FNext:=LabelControl('WorkoutNext');
  FReference:=LabelControl('WorkoutReference');FReference.Color:=White;
  FTrainerState:=LabelControl('WorkoutTrainerState');FTrainerState.Color:=White;
  FChart:=TWorkoutPreview.Create(Self);FChart.Name:='WorkoutChart';FChart.ShowGrid:=True;
  InsertFront(FChart);
  FPause:=Button('WorkoutPause','Pause',@ClickPause);
  FMinus:=Button('WorkoutEasier','−5%',@ClickIntensity);FMinus.Tag:=-1;
  FPlus:=Button('WorkoutHarder','+5%',@ClickIntensity);FPlus.Tag:=1;
  FWattsMinus:=Button('WorkoutPowerDown','−5 W',@ClickReference);FWattsMinus.Tag:=-1;
  FWattsPlus:=Button('WorkoutPowerUp','+5 W',@ClickReference);FWattsPlus.Tag:=1;
  FSkip:=Button('WorkoutSkip','Skip interval',@ClickSkip);
  FRestart:=Button('WorkoutRestart','Restart workout',@ClickRestart);
  FContinue:=Button('WorkoutContinue','End intervals',@ClickContinue);
  FFinish:=Button('WorkoutFinish','Finish ride',@ClickFinish);FFinish.Style:=mbDanger;
  RefreshControls;Resize;
end;

destructor TWorkoutHud.Destroy;
begin ReleaseTrainer;inherited;end;

procedure TWorkoutHud.ReleaseTrainer;
begin
  if FHadControl and (RiderDevices<>nil)and RiderDevices.HasControlDevice then
    try RiderDevices.SetSimulation(0,0,RiderWeight,10);
    except on E:Exception do Logger.Warning('[Workout] '+E.Message);end;
  FHadControl:=False;FLastTarget:=-1;FLastDevice:=nil;FLastSend:=0;
end;

procedure TWorkoutHud.LayoutFocus;
var L:TFocusLayout;
    S,X,W,Inside,ChartHeight,Actions,Top:Single;
    Power,Done:Boolean;

  procedure LabelAt(C:TCastleLabel;Size,Left,TopY:Single);
  begin
    C.MaxWidth:=0;C.FontSize:=Size/S;
    AtTop(C,(X+Left)/S,TopY/S);
  end;

  procedure Put(B:TMenuButton;Left,TopY,ButtonWidth,ButtonHeight:Single);
  begin
    B.FontSize:=13/S;
    Place(B,(X+Left)/S,TopY/S,ButtonWidth/S,ButtonHeight/S);
  end;

  procedure Pair(First,Second:TMenuButton;TopY:Single);
  begin
    Put(First,14,TopY,(Inside-8)/2,40);
    Put(Second,(W+8)/2,TopY,(Inside-8)/2,40);
  end;

  procedure Adjustment(Minus,Plus:TMenuButton;Caption:TCastleLabel;TopY:Single);
  begin
    Put(Minus,14,TopY,69,36);
    Put(Plus,W-83,TopY,69,36);
    Caption.FontSize:=13/S;
    Caption.Anchor(hpMiddle,hpLeft,(X+W/2)/S);
    Caption.Anchor(vpTop,-(TopY+10)/S);
  end;

begin
  if Parent<>nil then L:=FocusLayout(Parent.EffectiveWidth,Parent.EffectiveHeight,UIScale)
  else L:=FocusLayout(EffectiveWidth,660,UIScale);
  S:=L.Scale;
  if FIndividualFinish then begin
    { In a group this card follows a scrollable grid of rider dashboards. }
    S:=Max(TrainingFocusScale(UIScale),332/Max(1,EffectiveWidth));
    W:=Min(560,EffectiveWidth*S-20);X:=(EffectiveWidth*S-W)/2;
    Anchor(vpBottom);
  end else begin
    W:=L.WorkoutWidth;X:=L.WorkoutX;
    Anchor(vpTop,-L.WorkoutY/S);
  end;
  Height:=FocusWorkoutHeight/S;
  Inside:=W-28;
  FFocusInterior:=Inside/S;FStepWidth:=(Inside-98)/S;
  Color:=Vector4(0,0,0,0);
  FCard.Radius:=14/S;FCard.Stroke:=Vector4(0,0,0,0);
  Place(FCard,X/S,0,W/S,Height);
  Done:=Player.State=wsFinished;
  Power:=(Player.ReferenceWatts>0)and not Done;
  FTitle.Color:=MenuText;FTitle.CustomFont:=MenuFont(True);
  FStep.Color:=MenuText;FStep.CustomFont:=MenuFont(True);
  FNext.Color:=MenuMuted;FReference.Color:=MenuText;
  FTrainerState.Color:=MenuMuted;
  LabelAt(FTitle,15,14,12);
  LabelAt(FDuration,12,14,34);
  LabelAt(FStep,17,14,61);
  LabelAt(FCountdown,18,W-14,60);
  FCountdown.Anchor(hpRight,hpLeft,(X+W-14)/S);
  LabelAt(FGoal,14,14,86);
  Actions:=368;
  if not FSingleTimer then Actions:=Actions-46;
  if Power then Actions:=Actions-84;
  if not Done then Actions:=Actions-46;
  ChartHeight:=Actions-158;
  Place(FChart,(X+10)/S,107/S,(W-20)/S,ChartHeight/S);
  LabelAt(FNext,13,14,Actions-46);
  LabelAt(FTrainerState,12,14,Actions-24);
  Top:=Actions;
  if not Done then begin
    Pair(FPause,FSkip,Top);Top:=Top+46;
    if Power then begin
      Adjustment(FWattsMinus,FWattsPlus,FReference,Top);Top:=Top+42;
      Adjustment(FMinus,FPlus,FIntensity,Top);Top:=Top+42;
    end;
  end;
  Put(FRestart,14,Top,(Inside-8)*0.38,40);
  Put(FContinue,22+(Inside-8)*0.38,Top,(Inside-8)*0.62,40);
  if not FSingleTimer then Put(FFinish,14,Top+46,Inside,40);
end;


procedure TWorkoutHud.Resize;
var S,W,LeftX,ButtonY,ChartY,ButtonHeight,ChartHeight:Single;
  procedure Place(B:TMenuButton;X,Y,ButtonWidth:Single);
  begin
    B.Width:=ButtonWidth/S;B.Height:=ButtonHeight/S;
    B.FontSize:=15/S;
    B.Anchor(hpLeft,X/S);B.Anchor(vpBottom,Y/S);
  end;
  procedure Reserve(NeededWidth:Single);
  begin
    if (LeftX>16) and (LeftX+NeededWidth>W-16) then begin
      LeftX:=16;ButtonY:=ButtonY+ButtonHeight+8;
    end;
  end;
  procedure Append(B:TMenuButton;ButtonWidth:Single);
  begin
    if not B.Exists then Exit;
    Reserve(ButtonWidth);
    Place(B,LeftX,ButtonY,ButtonWidth);LeftX:=LeftX+ButtonWidth+8;
  end;
begin
  inherited;
  if FFinish=nil then Exit;
  FCard.Exists:=FFocusMode;
  FDuration.Exists:=FFocusMode;
  FGoal.Exists:=FFocusMode;
  FCountdown.Exists:=FFocusMode;
  FIntensity.Exists:=FFocusMode and FMinus.Exists;
  FChart.LightPlayback:=FFocusMode;
  if FFocusMode then begin LayoutFocus;Exit end;
  Anchor(vpBottom);
  if not FIndividualFinish then Color:=Vector4(0.025,0.045,0.065,0.95);
  FTitle.CustomFont:=nil;FTitle.Color:=White;
  FStep.CustomFont:=nil;FStep.Color:=White;
  FNext.Color:=White;FReference.Color:=White;
  S:=Max(0.65,Min(1,UIScale));W:=EffectiveWidth*S;
  ButtonHeight:=44;ChartHeight:=76;
  { Keep every action directly on the panel. Wrap complete power-control groups
    when the window is narrow, and grow the panel to contain every hit target. }
  LeftX:=16;ButtonY:=12;
  Append(FPause,140);Append(FSkip,170);Append(FRestart,250);
  Append(FContinue,200);Append(FFinish,190);
  if FReference.Exists then begin
    Reserve(300);
    Append(FWattsMinus,82);
    FReference.FontSize:=14/S;
    FReference.Anchor(hpLeft,(LeftX+6)/S);
    FReference.Anchor(vpBottom,(ButtonY+10)/S);
    LeftX:=LeftX+120;
    Append(FWattsPlus,82);
  end;
  if FMinus.Exists then Reserve(140);
  Append(FMinus,66);Append(FPlus,66);
  FNext.FontSize:=13/S;FNext.MaxWidth:=Max(100,(W-32)/S);
  FNext.Anchor(hpLeft,16/S);FNext.Anchor(vpBottom,(ButtonY+ButtonHeight+10)/S);
  FTrainerState.FontSize:=13/S;FTrainerState.MaxWidth:=Max(100,(W-32)/S);
  FTrainerState.Anchor(hpLeft,16/S);FTrainerState.Anchor(vpBottom,(ButtonY+ButtonHeight+31)/S);
  ChartY:=ButtonY+ButtonHeight+62;
  Height:=(68+ChartHeight+ChartY)/S;
  FTitle.FontSize:=14/S;FTitle.MaxWidth:=Max(100,(W-32)/S);
  FTitle.Anchor(hpLeft,16/S);FTitle.Anchor(vpTop,-10/S);
  if W<1000 then FStep.FontSize:=18/S else FStep.FontSize:=24/S;
  FStep.MaxWidth:=Max(100,(W-32)/S);
  FStep.Anchor(hpLeft,16/S);FStep.Anchor(vpTop,-34/S);
  FChart.Width:=Max(20,(W-32)/S);FChart.Height:=ChartHeight/S;
  FChart.Anchor(hpLeft,16/S);FChart.Anchor(vpBottom,ChartY/S);
end;

procedure TWorkoutHud.SetFocusMode(Value:Boolean);
begin
  if FFocusMode=Value then Exit;
  FFocusMode:=Value;
  if FFocusMode then begin
    BindUiText(FRestart,'Restart');BindUiText(FSkip,'Skip');
    FPause.Style:=mbPrimary;
  end else begin
    BindUiText(FRestart,'Restart workout');BindUiText(FSkip,'Skip interval');
    FPause.Style:=mbSecondary;
  end;
  RefreshControls;Resize;
end;

procedure TWorkoutHud.RefreshControls;
var Done,Power:Boolean;
begin
  Done:=Player.State=wsFinished;
  Power:=not Done and (Player.ReferenceWatts>0);
  FPause.Exists:=not Done;FSkip.Exists:=not Done;
  FWattsMinus.Exists:=Power;FWattsPlus.Exists:=Power;FReference.Exists:=Power;
  FMinus.Exists:=Power;FPlus.Exists:=Power;FIntensity.Exists:=Power and FFocusMode;
  FRestart.Exists:=True;FContinue.Exists:=True;FFinish.Exists:=not FSingleTimer;
  if FIndividualFinish then BindUiText(FFinish,'End my ride')
  else if LocalRiderCount>1 then BindUiText(FFinish,'Finish for everyone')
  else BindUiText(FFinish,'Finish ride');
  if Player.State=wsPaused then BindUiText(FPause,'Resume') else BindUiText(FPause,'Pause');
  FMinus.Enabled:=Player.Intensity>0.25001;
  FPlus.Enabled:=Player.Intensity<1.49999;
  FWattsMinus.Enabled:=Player.ReferenceWatts>1;
  FWattsPlus.Enabled:=Player.ReferenceWatts<2000;
end;

procedure TWorkoutHud.ClickPause(Sender:TObject);
begin
  ExecuteRideCommand(rcPause,FProfileIndex);
end;
procedure TWorkoutHud.ClickIntensity(Sender:TObject);
begin Player.ChangeIntensity(TComponent(Sender).Tag*0.05);end;
procedure TWorkoutHud.ClickReference(Sender:TObject);
begin if TComponent(Sender).Tag<0 then ExecuteRideCommand(rcPowerDown,FProfileIndex)else ExecuteRideCommand(rcPowerUp,FProfileIndex);end;
procedure TWorkoutHud.ClickSkip(Sender:TObject);
begin ExecuteRideCommand(rcSkip,FProfileIndex);RefreshControls;Resize;end;
procedure TWorkoutHud.ClickRestart(Sender:TObject);
begin
  if Player.Plan=nil then Exit;
  ConfirmMenuAction(Self,Container,UiText('Restart intervals?'),Player.Plan.Name,
    UiText('Return to the first step. Ride time is preserved.'),UiText('Restart workout'),
    @RestartIntervals,FProfileIndex,False,'ConfirmRestart');
end;

procedure TWorkoutHud.RestartIntervals(Sender:TObject);
begin
  if (TComponent(Sender).Tag<>FProfileIndex)or(Player.Plan=nil)then Exit;
  Player.Restart;RefreshControls;Resize;
end;

procedure TWorkoutHud.ClickContinue(Sender:TObject);
begin
  if Player.Plan=nil then Exit;
  if Player.State=wsFinished then begin EndIntervals(nil);Exit end;
  ConfirmMenuAction(Self,Container,UiText('End intervals?'),MenuRiderName(FProfileIndex),
    UiText('This will release the workout target. The ride will continue.'),UiText('End intervals'),
    @EndIntervals,FProfileIndex,False,'ConfirmEndIntervals');
end;

procedure TWorkoutHud.EndIntervals(Sender:TObject);
begin
  if (Sender<>nil)and(TComponent(Sender).Tag<>FProfileIndex)then Exit;
  ReleaseTrainer;FChart.LoadWorkout(nil);Player.Stop;Exists:=False;
end;

procedure TWorkoutHud.ClickFinish(Sender:TObject);
begin
  if Assigned(OnFinishRide)then
    AskRideFinish(Self,Container,FProfileIndex,not FIndividualFinish,@ConfirmedFinish);
end;

procedure TWorkoutHud.ConfirmedFinish(Sender:TObject);
begin
  if(TComponent(Sender).Tag=FProfileIndex)and Assigned(OnFinishRide)then OnFinishRide(Self);
end;

function TWorkoutHud.ControlsTrainer:Boolean;
begin Result:=Player.NeedsTrainerControl;end;

procedure TWorkoutHud.Step(Seconds:Single;WorldReady,ShowHud:Boolean);
var PowerFresh,CadenceFresh,WasDone:Boolean;P,C:Double;
begin
  WasDone:=Player.State=wsFinished;
  if Player.State<>wsIdle then begin
    PowerFresh:=(RiderDevices<>nil)and Assigned(RiderDevices.Power)and
      RiderDevices.Power.HasData and(RiderDevices.Power.DataAgeSec<3);
    P:=0;if PowerFresh then P:=RiderDevices.Power.Instant;
    CadenceFresh:=(RiderDevices<>nil)and Assigned(RiderDevices.Cadence)and
      RiderDevices.Cadence.HasData and(RiderDevices.Cadence.DataAgeSec<3);
    C:=0;if CadenceFresh then C:=RiderDevices.Cadence.Instant;
    Player.Step(Seconds,WorldReady,WorkoutPedaling(PowerFresh,CadenceFresh,P,C),PowerFresh);
  end;
  Refresh(WorldReady,ShowHud,WasDone);
end;

procedure TWorkoutHud.Refresh(WorldReady,ShowHud,WasDone:Boolean);
var Done:Boolean;Target:Integer;NowTick:QWord;S,Next:TWorkoutSegment;
    Status,Goal,Message:String;Device:Pointer;
    TrainerState:TTrainerControlStatus;
begin
  Exists:=(Player.State<>wsIdle)and ShowHud;
  { An overlay only hides the controls; elapsed time and trainer commands
    continue while the live ride is behind the menu. }
  if Player.State=wsIdle then begin
    if FHadControl then ReleaseTrainer;
    if FChart.Workout<>nil then FChart.LoadWorkout(nil);
    Exit;
  end;
  if FChart.Workout<>Player.Plan then begin
    FChart.LoadWorkout(Player.Plan);
    FChart.FtpWatts:=Round(Player.InitialReferenceWatts);
    RefreshControls;Resize;
  end;
  Done:=Player.State=wsFinished;S:=Player.Stage;
  { Show completed seconds on the clock and whole seconds still to go.
    On the final approach both countdowns and the arch must agree. }
  Status:=Format(UiText('%s elapsed · %s remaining'),
    [FormatWorkoutDuration(Trunc(Player.Elapsed)),
     FormatWorkoutDuration(Ceil(Max(0,Player.Plan.TotalDuration-Player.Position)))]);
  if FFocusMode then begin
    FitText(FTitle,UiText(Player.Plan.Name),FFocusInterior);
    FitText(FDuration,Status,FFocusInterior);
    FIntensity.Caption:=Format(UiText('Effort %d%%'),[Round(100*Player.Intensity)]);
  end else FTitle.Caption:=UiText(Player.Plan.Name)+UiSectionSeparator+Status;
  FChart.SetPlayback(Player.Index,Player.StageTime,Player.VisualPowerScale);
  FReference.Caption:=Format(UiText('Base: %d W'),[Round(Player.ReferenceWatts)]);
  if Done then Status:=UiText('Workout complete')
  else if Player.State=wsPaused then Status:=UiText('Paused')
  else if Player.SignalLost then Status:=UiText('Waiting for the power signal')
  else if not WorldReady then Status:=UiText('Preparing the ride…')
  else if Player.State=wsReady then Status:=UiText('Start pedaling')
  else if S<>nil then Status:=UiText(WorkoutSegmentKindName(S.Kind)) else Status:='';
  Goal:=UiText('Timed intervals');
  if Player.ReferenceWatts>0 then
    Goal:=IntToStr(Round(Player.TargetWatts))+UiText(' W')+UiSectionSeparator+
      IntToStr(Round(100*Player.Intensity))+'%';
  if (S<>nil)and(S.Kind=wskFreeRide)then Goal:=UiText('Free effort');
  if(S<>nil)and(S.Kind<>wskFreeRide)and(Player.InitialReferenceWatts>0)then
    Goal:=Goal+UiSectionSeparator+Format(UiText('Zone %d'),[
      WorkoutPowerZone(Player.TargetWatts/Player.InitialReferenceWatts)]);
  if FFocusMode then begin
    if Done then begin
      FitText(FStep,Status,FFocusInterior);
      FGoal.Caption:='';FCountdown.Caption:='';
    end else begin
      FitText(FStep,IntToStr(Player.Index+1)+'/'+IntToStr(Player.Plan.Segments.Count)+
        UiSeparator+Status,FStepWidth);
      FitText(FGoal,Goal,FFocusInterior);
      FCountdown.Caption:=FormatWorkoutDuration(Ceil(Player.StageRemaining));
    end;
  end else begin
    FStep.Caption:=Status;
    if not Done then FStep.Caption:=IntToStr(Player.Index+1)+'/'+
      IntToStr(Player.Plan.Segments.Count)+UiSectionSeparator+FStep.Caption+UiSectionSeparator+Goal+UiSectionSeparator+
      FormatWorkoutDuration(Ceil(Player.StageRemaining));
  end;
  FNext.Caption:='';
  if(S<>nil)and(Player.Index+1<Player.Plan.Segments.Count)then begin
    Next:=Player.Plan.Segments[Player.Index+1];
    FNext.Caption:=UiText('Next: ')+UiText(WorkoutSegmentKindName(Next.Kind))+'  '+FormatWorkoutDuration(Next.Duration);
  end;
  Message:=Player.TextMessage;if Message<>'' then FNext.Caption:=Message;
  if Done then FNext.Caption:=UiText('Ride continues');
  FTrainerState.Caption:='';
  if ControlsTrainer and (RiderDevices<>nil) and not RiderDevices.IsSimulationActive then begin
    TrainerState:=RiderDevices.ControlStatus;
    FTrainerState.Caption:=UiText(TrainerControlMessageKey(TrainerState.State));
    if FFocusMode then begin
      if TrainerState.State in [tcsDenied,tcsTimeout,tcsFailed,tcsUnavailable,tcsUnsupported] then
        FTrainerState.Color:=MenuWarning
      else FTrainerState.Color:=MenuMuted;
    end else if TrainerState.State in [tcsDenied,tcsTimeout,tcsFailed,tcsUnavailable,tcsUnsupported] then
      FTrainerState.Color:=Vector4(1,0.65,0.35,1)
    else FTrainerState.Color:=White;
  end;
  if FFocusMode then begin
    FitText(FNext,FNext.Caption,FFocusInterior);
    FitText(FTrainerState,FTrainerState.Caption,FFocusInterior);
  end;
  RefreshControls;
  if Done<>WasDone then Resize;
  if not ControlsTrainer then begin
    if FHadControl then ReleaseTrainer;
    Exit;
  end;
  if (RiderDevices=nil)or not RiderDevices.HasControlDevice then Exit;
  { A short telemetry gap pauses the clock. Do not send a neutral grade
    or a new load to the trainer while its previous ERG target is valid. }
  if WorldReady and Player.SignalLost and FHadControl and (FLastTarget>0) and
    (Pointer(RiderDevices.ControlDevice)=FLastDevice) and
    not RiderDevices.IsSimulationActive and Assigned(RiderDevices.Power) and
    RiderDevices.Power.HasData and Player.CanHoldErgOnSignalLoss(RiderDevices.Power.DataAgeSec) then Exit;
  Target:=0;
  if WorldReady and(Player.State=wsRunning)and(S<>nil)and(S.Kind<>wskFreeRide)then
    Target:=EnsureRange(Round(Player.TargetWatts),0,2000);
  Device:=Pointer(RiderDevices.ControlDevice);NowTick:=GetTickCount64;
  if(NowTick-FLastSend>=500)and((Device<>FLastDevice)or(Target<>FLastTarget)or
    (WorldReady and(Player.State=wsRunning)and(S<>nil)and(S.Kind=wskFreeRide))or
    (NowTick-FLastSend>=2000))then
  begin
    try
      if not FHadControl or(Device<>FLastDevice)then RiderDevices.StartTrainer;
      if Target>0 then RiderDevices.SetTargetPower(Target)
      else if WorldReady and(Player.State=wsRunning)and(S<>nil)and(S.Kind=wskFreeRide)then
        RiderDevices.SetRideSimulation(0,0,RiderWeight,10)
      else RiderDevices.SetSimulation(0,0,RiderWeight,10);
      FHadControl:=True;FLastTarget:=Target;FLastDevice:=Device;FLastSend:=NowTick;
    except on E:Exception do begin FLastSend:=NowTick;Logger.Warning('[Workout] '+E.Message);end;end;
  end;
end;
end.

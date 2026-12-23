unit GameViewDevices;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTile,GameMenuTheme,GameUserData,GameMenuKit;
type
  TDevicesPage=class(TMenuEmbeddedPage)
  private
    FSettingsScroll:TCastleScrollView;
    FSettingsContent:TCastleUserInterface;
    FPicker:TMenuPanel;
    FPickerScroll:TCastleScrollView;
    FPickerContent:TCastleUserInterface;
    FPickerRows:TComponent;
    FPickerTitle:TCastleLabel;
    FPickerClose:TMenuButton;
    FPickerRider,FPickerRole:Integer;
    FAdapters:TMenuFlow;
    FScan,FMore:TMenuButton;
    FDone:TMenuAction;
    FBusy:Boolean;
    FRoles:array[0..MaxLocalRiders-1,0..5]of TMenuAction;
    FLabels:array[0..MaxLocalRiders-1]of TMenuLabel;
    FLastHint,FLastTitle:array[0..MaxLocalRiders-1,0..5]of String;
    FScroll:TCastleScrollView;
    FContent:TCastleUserInterface;
    FRows:TComponent;
    FStatus,FTitle:TCastleLabel;
    FPoll,FLastWidth:Single;
    FSignature:String;
    FWheelEdit:TMenuEdit;
    FWheelLabel:TCastleLabel;
    FAdvanced:TCastleUserInterface;
    FSimulation:TMenuPanel;
    FSimCheck:TCastleCheckbox;
    FSimHint,FSimFile:TCastleLabel;
    FSimChoices:TMenuFlow;
    FSimRoute,FSimPick:TMenuButton;
    FRefreshingSimulation,FSimWasEnabled:Boolean;
    FGradePanel:TMenuPanel;
    FGradeTitle,FGradeValue,FGradeHint:TCastleLabel;
    FGradeSlider:TCastleIntegerSlider;
    FGearCheck:TCastleCheckbox;
    FGearStatus:TCastleLabel;
    FGradeSavePending:Boolean;
    FGradeSaveDelay:Single;
    procedure OpenRolePicker(Sender:TObject);
    procedure CloseRolePicker(Sender:TObject);
    procedure ChooseRoleDevice(Sender:TObject);
    procedure BuildPicker;
    procedure RefreshReadings;
    procedure ClickBack(Sender:TObject);
    procedure GradeChanged(Sender:TObject);
    procedure GearChanged(Sender:TObject);
    procedure RefreshGrade;
    procedure SaveGrade;
    procedure Layout;
    procedure Refresh;
    procedure Rebuild;
    procedure ClickScan(Sender:TObject);
    procedure ClickAdvanced(Sender:TObject);
    procedure WheelChanged(Sender:TObject);
    procedure ToggleAdapter(Sender:TObject);
    procedure ToggleSimulation(Sender:TObject);
    procedure UseRouteFit(Sender:TObject);
    procedure PickSimulationFit(Sender:TObject);
    procedure SimulationFitPicked(const Path:String);
    procedure RefreshSimulation;
  public
    BeforeLaunch:Boolean;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    function HandleBack:Boolean;override;
    function KeyboardRoot:TCastleUserInterface;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;
var ViewDevices:TDevicesPage;
implementation
uses GameRiderPalette,Math,CastleColors,CastleVectors,UiTranslations,GameDeviceService,GameDeviceTypes,
  GameDeviceSensor,GameTransportBase,GameDeviceManager,AppSettings,TrainerData,
  CastleWindow,CastleURIUtils,GameFilePicker,ZwiftControllerProtocol,GameViewMenu,GameRideMenuStatus,CastleKeysMouse;

type
  TDevicePickerPanel=class(TMenuPanel)
  public
    OnClose:TNotifyEvent;
    function Press(const Event:TInputPressRelease):Boolean;override;
    function Release(const Event:TInputPressRelease):Boolean;override;
    function Motion(const Event:TInputMotion):Boolean;override;
  end;
  TRiderDeviceButton=class(TMenuButton)
  public
    RiderIndex,Role,Action:Integer;
    Address,Provider:String;
  end;
const
  RoleTitles:array[0..5]of String=('Trainer','Power meter','Cadence','Heart rate',
    'Steering / buttons','Second power meter');
  RoleHints:array[0..5]of String=('Resistance and power','Primary source of watts',
    'Pedal speed','Connect a heart rate sensor','Steering and gear controls','Extra channel in FIT and CSV');
  RoleGlyphs:array[0..5]of TMenuGlyphKind=(mgTrainer,mgPower,mgCadence,mgHeart,mgSteering,mgSignal);
function TDevicePickerPanel.Press(const Event:TInputPressRelease):Boolean;
begin
  Result:=inherited;
  if not Result and Event.IsKey(keyEscape)and Assigned(OnClose)then OnClose(Self);
  Result:=True;
end;
function TDevicePickerPanel.Release(const Event:TInputPressRelease):Boolean;
begin inherited;Result:=True end;
function TDevicePickerPanel.Motion(const Event:TInputMotion):Boolean;
begin inherited;Result:=True end;
function RoleKind(Role:Integer):TSensorKind;
begin case Role of 1:Result:=skPower;2:Result:=skCadence;3:Result:=skHeartRate;else Result:=skSteering end;end;
function FitsRole(E:TGameDeviceEntry;Role:Integer):Boolean;
begin
  case Role of
    0:Result:=E.IsControllable;
    1:Result:=E.DeviceInfo.SupportsPower or(E.FindSensor(skPower)<>nil);
    2:Result:=E.DeviceInfo.SupportsCadence or(E.FindSensor(skCadence)<>nil);
    3:Result:=E.DeviceInfo.SupportsHeartRate or(E.FindSensor(skHeartRate)<>nil);
    else Result:=E.DeviceInfo.SupportsSteering or E.DeviceInfo.SupportsShifting or IsZwiftControllerName(E.DeviceInfo.Name)or(E.FindSensor(skSteering)<>nil);
  end;
end;
function RoleSelected(C:TGameDeviceService;E:TGameDeviceEntry;Role:Integer):Boolean;
begin
  case Role of
    0:Result:=C.IsControlSelected(E);
    1:Result:=C.IsPowerMeterSelected(E);
    4:Result:=C.IsSensorSelected(skSteering,E)or C.IsSteeringCompanion(E)or C.IsGearController(E);
    else Result:=C.IsSensorSelected(RoleKind(Role),E);
  end;
end;

function VisibleDevice(const E:TGameDeviceEntry):Boolean;
begin
  Result:=(E.DeviceInfo.TransportType<>ttSim)or
    (Settings.GetSimulationEnabled and
      SameFileName(E.DeviceInfo.Address,'sim:'+Settings.EffectiveSimulationFitPath));
end;

constructor TDevicesPage.Create(AOwner:TComponent);
var Bg:TCastleRectangleControl;CB:TCastleCheckbox;I:Integer;P:TTransportProvider;
begin
  inherited;FullSize:=True;Bg:=TCastleRectangleControl.Create(Self);Bg.FullSize:=True;
  Bg.Color:=MenuBackground;InsertBack(Bg);
  FTitle:=NewText(Self,'',30,True);FTitle.CustomFont:=MenuHeading;
  FScan:=NewButton(Self,'DeviceScan','',@ClickScan);
  FMore:=NewButton(Self,'DeviceAdvanced','',@ClickAdvanced);
  FDone:=NewAction(Self,'DevicesDone',mgCheck,UiText('Done'),@ClickBack,mbPrimary);
  FSimulation:=TMenuPanel.Create(Self);FSimulation.Name:='DeviceSimulation';InsertFront(FSimulation);
  FSimCheck:=TCastleCheckbox.Create(Self);FSimCheck.Name:='SimulationEnabled';
  BindUiText(FSimCheck,'Simulation');FSimCheck.TextColor:=MenuText;FSimCheck.CheckboxColor:=MenuAccent;
  FSimCheck.OnChange:=@ToggleSimulation;FSimulation.InsertFront(FSimCheck);
  FSimHint:=TMenuLabel.Create(Self);FSimHint.Color:=MenuMuted;
  BindUiText(FSimHint,'Ride using a recorded FIT instead of sensors.');FSimulation.InsertFront(FSimHint);
  FSimChoices:=TMenuFlow.Create(Self);FSimChoices.Spacing:=10;FSimulation.InsertFront(FSimChoices);
  FSimRoute:=TMenuButton.Create(Self);FSimRoute.Name:='SimulationRouteFit';
  BindUiText(FSimRoute,'Route FIT');FSimRoute.OnClick:=@UseRouteFit;FSimChoices.InsertFront(FSimRoute);
  FSimPick:=TMenuButton.Create(Self);FSimPick.Name:='SimulationPickFit';
  BindUiText(FSimPick,'Choose another FIT…');FSimPick.OnClick:=@PickSimulationFit;FSimChoices.InsertFront(FSimPick);
  FSimRoute.AutoSize:=False;FSimRoute.AutoIcon:=False;FSimRoute.Height:=44;
  FSimPick.AutoSize:=False;FSimPick.AutoIcon:=False;FSimPick.Height:=44;
  FSimFile:=TMenuLabel.Create(Self);FSimFile.Color:=MenuMuted;FSimulation.InsertFront(FSimFile);
  FGradePanel:=TMenuPanel.Create(Self);FGradePanel.Name:='TrainerGradePanel';InsertFront(FGradePanel);
  FGradeTitle:=TMenuLabel.Create(Self);FGradeTitle.Name:='TrainerGradeTitle';BindUiText(FGradeTitle,'Trainer gradient sensitivity');FGradePanel.InsertFront(FGradeTitle);
  FGradeValue:=TMenuLabel.Create(Self);FGradeValue.Name:='TrainerGradeValue';FGradeValue.Color:=MenuAccent;FGradePanel.InsertFront(FGradeValue);
  FGradeSlider:=TCastleIntegerSlider.Create(Self);FGradeSlider.Name:='TrainerGradeSensitivity';
  FGradeSlider.Min:=0;FGradeSlider.Max:=100;FGradeSlider.Value:=Settings.GetTrainerGradeSensitivity;
  FGradeSlider.DisplayValue:=False;FGradeSlider.OnChange:=@GradeChanged;FGradePanel.InsertFront(FGradeSlider);
  FGradeHint:=TMenuLabel.Create(Self);FGradeHint.Name:='TrainerGradeHint';FGradeHint.Color:=MenuMuted;
  BindUiText(FGradeHint,'100%: full gradient. Below 100%: cap steep slopes at 8%, then scale down. 0%: flat. Ride physics and workout power stay unchanged.');
  FGradePanel.InsertFront(FGradeHint);RefreshGrade;
  FGearCheck:=TCastleCheckbox.Create(Self);FGearCheck.Name:='VirtualGearingEnabled';
  FGearCheck.TextColor:=MenuText;FGearCheck.CheckboxColor:=MenuAccent;
  BindUiText(FGearCheck,'Virtual shifting (Click / Play / Ride)');
  FGearCheck.Checked:=Settings.GetVirtualGearingEnabled;FGearCheck.OnChange:=@GearChanged;
  FGradePanel.InsertFront(FGearCheck);
  FGearStatus:=TMenuLabel.Create(Self);FGearStatus.Color:=MenuMuted;
  FGradePanel.InsertFront(FGearStatus);
  FStatus:=TMenuLabel.Create(Self);FStatus.Color:=MenuMuted;InsertFront(FStatus);
  FAdapters:=TMenuFlow.Create(Self);FAdapters.Spacing:=16;FAdapters.Exists:=False;InsertFront(FAdapters);
  if DeviceService<>nil then for I:=0 to DeviceService.Manager.ProviderCount-1 do begin
    P:=DeviceService.Manager.Provider(I);
    if P.TransportType=ttSim then Continue;
    CB:=TCastleCheckbox.Create(Self);CB.Caption:=P.AdapterDisplayName;CB.TextColor:=MenuText;CB.CheckboxColor:=MenuAccent;CB.Tag:=I;
    CB.Checked:=DeviceService.Manager.IsProviderEnabled(P);
    CB.OnChange:=@ToggleAdapter;FAdapters.InsertFront(CB);
  end;
  FWheelLabel:=TMenuLabel.Create(Self);BindUiText(FWheelLabel,'Wheel circumference (mm)');
  FWheelLabel.Color:=MenuMuted;FAdapters.InsertFront(FWheelLabel);
  FWheelEdit:=TMenuEdit.Create(Self);FWheelEdit.Name:='SensorWheelCircumference';
  FWheelEdit.Width:=100;FWheelEdit.Height:=36;
  FWheelEdit.Text:=IntToStr(Settings.GetWheelCircumferenceMm);
  FWheelEdit.OnChange:=@WheelChanged;FAdapters.InsertFront(FWheelEdit);
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;FScroll.ScrollArea.AutoSizeToChildren:=False;FScroll.Border.Bottom:=8;InsertFront(FScroll);
  FContent:=TCastleUserInterface.Create(Self);FContent.Anchor(vpTop);FScroll.ScrollArea.InsertFront(FContent);
  FAdvanced:=TCastleUserInterface.Create(Self);FAdvanced.FullSize:=True;FAdvanced.Border.Top:=180;
  FAdvanced.Border.Bottom:=10;FAdvanced.Exists:=False;InsertFront(FAdvanced);
  RemoveControl(FSimulation);RemoveControl(FGradePanel);RemoveControl(FAdapters);
  FSettingsScroll:=TMenuScrollView.Create(Self);FSettingsScroll.FullSize:=True;FAdvanced.InsertFront(FSettingsScroll);
  FSettingsScroll.ScrollArea.AutoSizeToChildren:=False;
  FSettingsContent:=TCastleUserInterface.Create(Self);FSettingsContent.Anchor(vpTop);FSettingsScroll.ScrollArea.InsertFront(FSettingsContent);
  FSettingsContent.InsertFront(FSimulation);FSettingsContent.InsertFront(FGradePanel);FSettingsContent.InsertFront(FAdapters);FAdapters.Exists:=True;
  FPicker:=TDevicePickerPanel.Create(Self);TDevicePickerPanel(FPicker).OnClose:=@CloseRolePicker;FPicker.FullSize:=True;FPicker.Exists:=False;InsertFront(FPicker);
  FPickerTitle:=TMenuLabel.Create(Self);FPickerTitle.CustomFont:=MenuFont(True);FPicker.InsertFront(FPickerTitle);
  FPickerClose:=NewButton(FPicker,'DevicePickerDone','',@CloseRolePicker,mbPrimary);
  FPickerScroll:=TMenuScrollView.Create(Self);FPickerScroll.FullSize:=True;FPickerScroll.Border.Top:=110;FPickerScroll.Border.Left:=16;FPickerScroll.Border.Right:=16;FPickerScroll.Border.Bottom:=16;FPicker.InsertFront(FPickerScroll);
  FPickerContent:=TCastleUserInterface.Create(Self);FPickerScroll.ScrollArea.InsertFront(FPickerContent);
  RefreshSimulation;
end;
destructor TDevicesPage.Destroy;
begin SaveGrade;inherited;end;
procedure TDevicesPage.PageShown;
begin
  inherited;
  FAdvanced.Exists:=False;FScroll.Exists:=True;FScroll.Scroll:=0;
  if DeviceService<>nil then DeviceService.EnableContinuousScan;
  FSignature:='#refresh';Layout;Refresh;
end;
procedure TDevicesPage.PageHidden;
begin SaveGrade;FPicker.Exists:=False;inherited end;

procedure TDevicesPage.Resize;
begin
  inherited;
  if(FPickerContent<>nil)and Exists then begin
    Layout;FSignature:='#refresh';FPoll:=1;
  end;
end;

function TDevicesPage.KeyboardRoot:TCastleUserInterface;
begin if FPicker.Exists then Result:=FPicker else Result:=nil end;

procedure TDevicesPage.ClickBack(Sender:TObject);
begin ViewMenu.MenuBack end;

procedure TDevicesPage.Layout;
var S,Y,H,W,HH,BW,Gap:Single;I:Integer;Compact,Short:Boolean;Caption:String;
begin
  if FBusy or(FPickerContent=nil)or(EffectiveWidth<=0)then Exit;
  FBusy:=True;
  try
    S:=Max(0.65,Min(1,UIScale));FLastWidth:=EffectiveWidth;
    W:=Max(170,EffectiveWidth-10);Gap:=IfThen(W<420,6,12);
    Short:=EffectiveHeight<465;Compact:=W<740;
    HH:=IfThen(Short,56,IfThen(W<620,68,84));
    BW:=IfThen(W<420,86,120);
    FTitle.FontSize:=IfThen(W<390,21,IfThen(Compact,25,31));
    FDone.Exists:=not BeforeLaunch or FAdvanced.Exists;
    if not FDone.Exists then BW:=0;
    Place(FDone,W-BW,(HH-44)/2,BW,44);
    if not FAdvanced.Exists then begin
      FDone.Style:=mbPrimary;FDone.Define(mgCheck,UiText('Done'));
      Caption:=UiText('Devices');
    end else begin
      FDone.Style:=mbWhite;FDone.Define(mgBack,UiText('Back'));
      Caption:=UiText('Additional settings');
      if W<390 then Caption:=UiText('Settings');
    end;
    if FAdvanced.Exists then FitText(FTitle,Caption,W-BW-8)
    else FitText(FTitle,Caption,IfThen(Compact,W-BW-8,W-BW-452));
    AtTop(FTitle,0,(HH-FTitle.EffectiveHeight)*0.5);
    FScan.Exists:=not FAdvanced.Exists;FMore.Exists:=FScan.Exists;
    if Compact then begin
      BW:=(W-Gap)/2;Place(FScan,0,HH,BW,44);Place(FMore,BW+Gap,HH,BW,44);
      if not FAdvanced.Exists then HH:=HH+56;
    end else begin
      Place(FScan,W-BW-436,(HH-44)/2,188,44);
      Place(FMore,W-BW-236,(HH-44)/2,224,44);
    end;
    FScan.FontSize:=IfThen(W<440,13,15);FMore.FontSize:=FScan.FontSize;
    if W<440 then FitButton(FScan,UiText('Search'))else FitButton(FScan,UiText('Search again'));
    if W<580 then FitButton(FMore,UiText('Settings'))else FitButton(FMore,UiText('Additional settings'));
    FStatus.Exists:=not FAdvanced.Exists and not Short;
    FStatus.FontSize:=IfThen(W<420,14,16);FStatus.MaxWidth:=W;
    AtTop(FStatus,0,HH);
    FScroll.Border.Top:=HH;
    if FStatus.Exists then FScroll.Border.Top:=HH+FStatus.EffectiveHeight+18;
    FScroll.ScrollArea.Width:=W;
    FAdvanced.Border.Top:=HH;
    FSettingsScroll.ScrollArea.Width:=W;
    FSettingsContent.Width:=W;
    FPickerTitle.FontSize:=IfThen(W<420,16,20);
    FPickerTitle.MaxWidth:=Max(72,W-142);
    AtTop(FPickerTitle,14,14);
    FPickerClose.FontSize:=14;Place(FPickerClose,W-104,10,102,44);
    FitButton(FPickerClose,UiText('Done'));
    FPickerScroll.Border.Top:=Max(68,FPickerTitle.EffectiveHeight+28);
    if not FAdvanced.Exists then Exit;
    Y:=0;
    FSimulation.Width:=W;AtTop(FSimulation,0,Y);
    FSimCheck.FontSize:=17/S;AtTop(FSimCheck,16,12);
    FSimHint.FontSize:=14/S;FSimHint.MaxWidth:=W-32;AtTop(FSimHint,16,50);
    H:=50+FSimHint.EffectiveHeight+14;
    if FSimChoices.Exists then begin
      FSimChoices.Width:=W-32;AtTop(FSimChoices,16,H);
      FSimRoute.FontSize:=15/S;FSimPick.FontSize:=15/S;
      FSimRoute.Width:=Min(145,W-32);FSimPick.Width:=Min(235,W-32);
      FitButton(FSimRoute,UiText('Route FIT'));FitButton(FSimPick,UiText('Choose another FIT…'));
      FSimChoices.Arrange;H:=H+FSimChoices.Height+10;
      FSimFile.FontSize:=14/S;FSimFile.MaxWidth:=W-32;
      AtTop(FSimFile,16,H);H:=H+FSimFile.EffectiveHeight+16;
    end;
    FSimulation.Height:=H;Y:=H+14;
    FGradePanel.Width:=W;AtTop(FGradePanel,0,Y);
    FGradeTitle.FontSize:=16/S;FGradeTitle.MaxWidth:=Max(84,W-92);
    AtTop(FGradeTitle,16,15);
    FGradeValue.FontSize:=17/S;FGradeValue.Anchor(hpRight,-16);FGradeValue.Anchor(vpTop,-15);
    H:=Max(24,FGradeTitle.EffectiveHeight)+22;
    Place(FGradeSlider,16,H,W-32,32);
    H:=H+44;FGradeHint.FontSize:=14;FGradeHint.MaxWidth:=W-32;
    AtTop(FGradeHint,16,H);H:=H+FGradeHint.EffectiveHeight+14;
    FGearCheck.FontSize:=IfThen(W<300,13,15);
    if W<465 then FGearCheck.Caption:=UiText('Virtual shifting')
    else FGearCheck.Caption:=UiText('Virtual shifting (Click / Play / Ride)');
    AtTop(FGearCheck,16,H);
    H:=H+Max(34,FGearCheck.EffectiveHeight+9);
    FGearStatus.FontSize:=14;FGearStatus.MaxWidth:=W-32;
    AtTop(FGearStatus,16,H);
    FGradePanel.Height:=H+FGearStatus.EffectiveHeight+16;
    Y:=Y+FGradePanel.Height+18;
    FAdapters.Width:=W;AtTop(FAdapters,0,Y);
    for I:=0 to FAdapters.ControlsCount-1 do
      if FAdapters.Controls[I]is TCastleCheckbox then
        TCastleCheckbox(FAdapters.Controls[I]).FontSize:=IfThen(W<380,14,16);
    FWheelLabel.MaxWidth:=W;FWheelLabel.FontSize:=16;
    FAdapters.Arrange;
    FSettingsContent.Height:=Y+FAdapters.Height+24;
    FSettingsScroll.ScrollArea.Height:=FSettingsContent.Height;
  finally FBusy:=False end;
end;
procedure TDevicesPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;FPoll:=FPoll+SecondsPassed;
  if FGradeSavePending then begin
    FGradeSaveDelay:=FGradeSaveDelay-SecondsPassed;
    if FGradeSaveDelay<=0 then SaveGrade;
  end;
  if Abs(FLastWidth-EffectiveWidth)>1 then begin Layout;FSignature:='#refresh';end;
  if FPoll<0.4 then Exit;FPoll:=0;Refresh;
end;
procedure TDevicesPage.Refresh;
var I,R,Role:Integer;E:TGameDeviceEntry;C:TGameDeviceService;Sig:String;
begin
  if DeviceService=nil then Exit;
  RefreshSimulation;RefreshGrade;Sig:=IntToStr(LocalRiderCount)+UiLanguage;
  for R:=0 to LocalRiderCount-1 do begin
    C:=DeviceService.ForRider(R);Sig:=Sig+'|'+LocalRider(R).Key+LocalRider(R).DisplayName+C.SelectedControlName;
    if LocalRiderCount>1 then Sig:=Sig+'|'+RiderPaletteSignature(R);
    for Role:=1 to 4 do Sig:=Sig+'|'+C.SelectedSensorName(RoleKind(Role));
    for I:=0 to DeviceService.Devices.Count-1 do begin
      E:=DeviceService.Devices[I];Sig:=Sig+'|'+E.DeviceInfo.ProviderName+E.DeviceInfo.Address+IntToStr(Ord(E.ConnectionState))+IntToStr(E.Sensors.Count)+IntToStr(DeviceService.DeviceOwner(E));
      for Role:=0 to 4 do Sig:=Sig+BoolToStr(FitsRole(E,Role),True)+BoolToStr(RoleSelected(C,E,Role),True);
      Sig:=Sig+E.DisplayName+BoolToStr(C.IsSensorSelected(skPower,E),True)+BoolToStr(C.IsSteeringCompanion(E),True)+BoolToStr(C.IsGearController(E),True)+BoolToStr(C.IsSensorSelected(skSteering,E),True);
    end;
  end;
  if Sig<>FSignature then begin FSignature:=Sig;Rebuild;if FPicker.Exists then BuildPicker;end;
  RefreshReadings;
end;

function DeviceOwnerCaption(const Index:Integer):String;
var N:String;
begin
  Result:=Format(UiText('Rider %d'),[Index+1]);
  N:=Trim(EffectiveRiderProfile(Index).Nickname);
  if N<>''then Result:=Result+UiSeparator+N;
end;

procedure TDevicesPage.RefreshReadings;
var R,Role:Integer;A:TMenuAction;C:TGameDeviceService;V:TDeviceSensor;
    S:TRideMenuStatus;Hint,Text,Title,Metric:String;Ink,Base:TCastleColor;
begin
  if DeviceService=nil then Exit;
  S:=RideMenuStatus;
  if LocalRiderCount>1 then Text:=UiText('Select devices for each rider. A device belongs to one rider.')
  else case S.Signal of
    msSimulation:Text:=UiText('Data from FIT simulation');
    msHeartOnly:Text:=UiText('Heart rate received. Connect a trainer or power meter to record power.');
    msPower:Text:=RecordingCaption(S,False);
    msStale:Text:=UiText('Waiting for power · Check devices');
    else Text:=UiText('Turn the pedals to wake up the trainer, then choose a device below.');
  end;
  if FStatus.Caption<>Text then begin FStatus.Caption:=Text;Layout end;
  for R:=0 to LocalRiderCount-1 do begin
    C:=DeviceService.ForRider(R);if C=nil then Continue;
    if FLabels[R]<>nil then
      FitText(FLabels[R],DeviceOwnerCaption(R)+UiSeparator+DeviceCaption(RideMenuStatus(R),True),EffectiveWidth-10);
    for Role:=0 to 5 do begin
      A:=FRoles[R,Role];if A=nil then Continue;
      Title:=UiText(RoleTitles[Role]);Hint:=UiText(RoleHints[Role]);Text:='';Metric:='';
      V:=nil;
      case Role of
        0:begin
          Text:=C.SelectedControlName;
          if C.HasControlDevice then Metric:=UiText('Connected');
        end;
        5:begin
          if C.ComparisonPowerLineCount>0 then begin
            Text:=StringReplace(C.ComparisonPowerText,LineEnding,UiSectionSeparator,[rfReplaceAll]);
            if C.ComparisonPowerLineCount>1 then Title:=UiText('Extra meters')+
              UiSeparator+IntToStr(C.ComparisonPowerLineCount);
          end;
        end;
        else begin
          Text:=C.SelectedSensorName(RoleKind(Role));
          V:=C.Sensor(RoleKind(Role));
          if(V<>nil)then begin
            if Text=''then Text:=V.DeviceName;
            if V.HasData and(V.DataAgeSec<3)then case Role of
              1:Metric:=IntToStr(Round(V.Instant))+UiText(' W');
              2:Metric:=IntToStr(Round(V.Instant))+' '+UiText('rpm');
              3:Metric:=IntToStr(Round(V.Instant))+' '+UiText('bpm');
              4:Metric:=UiText('Connected');
            end;
          end;
        end;
      end;
      if Text<>''then Hint:=Text;
      if Metric<>''then Hint:=Metric+UiSeparator+Hint;
      if (Text<>'')and(Metric='')and(Role in [0..3])then Hint:=UiText('No signal')+UiSeparator+Hint;
      if (Hint=FLastHint[R,Role])and(Title=FLastTitle[R,Role])then Continue;
      FLastHint[R,Role]:=Hint;FLastTitle[R,Role]:=Title;
      if Metric<>''then begin Ink:=MenuSuccess;Base:=Vector4(0.87,0.96,0.90,1)end
      else if LocalRiderCount>1 then begin
        Ink:=RiderPanelPalette(R).Accent;Base:=RiderPanelPalette(R).Surface;
      end else begin Ink:=MenuAccent;Base:=Vector4(0.89,0.955,0.95,1)end;
      A.Define(RoleGlyphs[Role],Title,alRow,True,Hint,True);
      A.Tint(Ink,Base);
    end;
  end;
end;

procedure TDevicesPage.Rebuild;
const Order:array[0..5]of Integer=(0,1,3,2,4,5);
var R,Role,I,Col:Integer;LabelText:String;L:TMenuLabel;
    W,Y,Gap,CW,RowH,Top,X:Single;Side:Boolean;A:TMenuAction;
  procedure Heading(const Text:String;Left,W,YTop:Single;Size:Single);
  begin
    L:=TMenuLabel.Create(FRows);L.FontSize:=Size;L.CustomFont:=MenuFont(True);
    FitText(L,Text,W);AtTop(L,Left,YTop);FContent.InsertFront(L);
  end;
begin
  FContent.ClearControls;FreeAndNil(FRows);FRows:=TComponent.Create(Self);
  FillChar(FRoles,SizeOf(FRoles),0);FillChar(FLabels,SizeOf(FLabels),0);
  W:=Max(175,EffectiveWidth-10);Side:=W>=730;Y:=0;
  Gap:=IfThen(Side,EnsureRange(W*0.035,20.0,56.0),10);
  CW:=IfThen(Side,(W-Gap)/2,W);
  RowH:=IfThen(EffectiveHeight<500,60,72);
  for R:=0 to LocalRiderCount-1 do begin
    if LocalRiderCount>1 then begin
      LabelText:=DeviceOwnerCaption(R)+UiSeparator+DeviceCaption(RideMenuStatus(R),True);
      Heading(LabelText,0,W,Y,18);FLabels[R]:=L;Y:=Y+36;
    end;
    Top:=Y;
    for Col:=0 to 1 do begin
      if Side then begin X:=Col*(CW+Gap);Y:=Top end else X:=0;
      if Col=0 then LabelText:=UiText('For the ride')else LabelText:=UiText('Optional');
      Heading(LabelText,X,CW,Y,16);Y:=Y+32;
      for I:=0 to 2 do begin
        Role:=Order[Col*3+I];
        A:=TMenuAction.Create(FRows);FRoles[R,Role]:=A;
        A.Name:=Format('Rider%dRole%dDevices',[R,Role]);
        A.Style:=mbWhite;A.Caption:='';A.Tag:=R*6+Role;
        A.FontSize:=IfThen(CW<290,13,IfThen(CW<390,14.5,16));
        A.OnClick:=@OpenRolePicker;Place(A,X,Y,CW,RowH);FContent.InsertFront(A);
        FLastHint[R,Role]:='';FLastTitle[R,Role]:='';
        Y:=Y+RowH+10;
      end;
      Y:=Y+10;
    end;
    Y:=Y+12;
  end;
  FContent.Width:=W;FContent.Height:=Max(1,Y);
  FScroll.ScrollArea.Height:=FContent.Height;
end;

procedure TDevicesPage.OpenRolePicker(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;FPickerRider:=K div 6;FPickerRole:=K mod 6;
  FPicker.Exists:=True;FPickerScroll.Scroll:=0;BuildPicker;
end;
procedure TDevicesPage.CloseRolePicker(Sender:TObject);
begin FPicker.Exists:=False;end;
function TDevicesPage.HandleBack:Boolean;
begin
  if FPicker.Exists then begin FPicker.Exists:=False;Exit(True)end;
  if FAdvanced.Exists then begin ClickAdvanced(nil);Exit(True)end;
  Result:=inherited HandleBack;
end;
procedure TDevicesPage.BuildPicker;
var
  I,N,Other,Role:Integer;
  W,Y,S:Single;
  C:TGameDeviceService;E:TGameDeviceEntry;
  Selected,IsMain,HasPrimary:Boolean;
  Text,Id:String;

  procedure Note(const Caption:String;Strong:Boolean=False);
  var L:TMenuLabel;
  begin
    L:=TMenuLabel.Create(FPickerRows);
    if Strong then L.CustomFont:=MenuFont(True)else L.Color:=MenuMuted;
    L.FontSize:=15/S;L.MaxWidth:=W;L.Caption:=Caption;
    AtTop(L,0,Y);FPickerContent.InsertFront(L);
    Y:=Y+L.EffectiveHeight+14;
  end;

  procedure AddChoice(const Caption:String;Action:Integer;Enabled:Boolean=True);
  var B:TRiderDeviceButton;
  begin
    B:=TRiderDeviceButton.Create(FPickerRows);
    B.RiderIndex:=FPickerRider;B.Role:=Role;B.Action:=Action;
    if E<>nil then begin B.Address:=E.DeviceInfo.Address;B.Provider:=E.DeviceInfo.ProviderName end;
    B.Name:=Format('Rider%dRole%dAction%dRow%d',[FPickerRider,FPickerRole,Action,Round(Y)]);
    B.Enabled:=Enabled;B.FontSize:=15/S;B.AutoSize:=False;B.AutoIcon:=False;
    B.Style:=mbWhite;
    if Selected and(Action=0)then begin
      SelectMenuButton(B,True);
      if LocalRiderCount>1 then ApplyRiderMenuButtonPalette(B,FPickerRider,True);
    end;
    B.Caption:=MenuSummary(Caption,B.Font,Max(40,(W-28)*UIScale),3);
    Place(B,0,Y,W,Max(46/S,B.Font.TextHeight(B.Caption)/Max(0.01,UIScale)+20));
    B.OnClick:=@ChooseRoleDevice;FPickerContent.InsertFront(B);
    Y:=Y+B.Height+9;
  end;
begin
  if FPickerRider>=LocalRiderCount then begin FPicker.Exists:=False;Exit end;
  FPickerContent.ClearControls;FreeAndNil(FPickerRows);FPickerRows:=TComponent.Create(Self);
  S:=Max(0.65,Min(1,UIScale));
  W:=Min(875,Max(155,EffectiveWidth-44));Y:=0;
  FPickerTitle.Caption:=UiText(RoleTitles[FPickerRole]);
  C:=DeviceService.ForRider(FPickerRider);E:=nil;Selected:=False;N:=0;
  Role:=FPickerRole;if Role=5 then Role:=1;
  HasPrimary:=C.SelectedSensorName(skPower)<>'';
  if LocalRiderCount>1 then Note(DeviceOwnerCaption(FPickerRider),True);
  if Role=0 then Text:=C.SelectedControlName else Text:=C.SelectedSensorName(RoleKind(Role));
  if FPickerRole=5 then begin
    if not HasPrimary then Note(UiText('Select a primary power meter first.'))
    else begin
      Note(UiText('Select another meter for FIT and CSV. Select it again to remove it.'));
      if C.ComparisonPowerLineCount>0 then Note(C.ComparisonPowerText,True);
    end;
  end else begin
    if Text<>''then Note(UiText('Selected')+UiSeparator+Text,True);
    if Role=1 then begin
      Note(UiText('The primary meter controls your ride. Add another to record both readings.'));
      if C.ComparisonPowerLineCount>0 then Note(C.ComparisonPowerText);
      AddChoice(UiText('Disconnect all power meters'),5);
    end else AddChoice(UiText('None'),5);
  end;
  for I:=0 to DeviceService.Devices.Count-1 do begin
    E:=DeviceService.Devices[I];
    if not VisibleDevice(E)or not FitsRole(E,Role)then Continue;
    IsMain:=(Role=1)and C.IsSensorSelected(skPower,E);
    if (FPickerRole=5)and(IsMain or not HasPrimary)then Continue;
    Other:=DeviceService.DeviceOwner(E);
    Selected:=RoleSelected(C,E,Role);Text:=E.DisplayName;
    if IsMain then Text:=UiText('Primary')+UiSeparator+Text
    else if Selected then Text:=UiText('Selected')+UiSeparator+Text;
    if(Other>=0)and(Other<>FPickerRider)then Text:=Text+' / '+DeviceOwnerCaption(Other);
    if E.ConnectionState=gdcsConnected then Id:=UiText('Connected')
    else if E.ConnectionState=gdcsConnecting then Id:=UiText('Connecting')
    else Id:=UiText('Available');
    AddChoice(Text+UiSeparator+Id,0);Inc(N);
    if(Role=1)and Selected and not IsMain then AddChoice(UiText('Use as primary power'),4);
    if Role=4 then begin
      if C.IsSensorSelected(skSteering,E)then AddChoice(UiText('Center steering'),1);
      if C.CanPairSteering(E)then begin
        if C.IsSteeringCompanion(E)then AddChoice(UiText('Remove from steering pair'),2)
        else AddChoice(UiText('Add to steering pair'),2);
      end;
      if E.DeviceInfo.SupportsShifting or IsZwiftControllerName(E.DeviceInfo.Name)then begin
        if C.IsGearController(E)then AddChoice(UiText('Stop using for shifting'),3)
        else AddChoice(UiText('Use for shifting'),3);
      end;
    end;
  end;
  if(N=0)and((FPickerRole<>5)or HasPrimary)then Note(UiText('No compatible devices found yet.'));
  FPickerContent.Width:=W;FPickerContent.Height:=Y;
  FPickerScroll.ScrollArea.Height:=Y;Layout;
end;
procedure TDevicesPage.ChooseRoleDevice(Sender:TObject);
var B:TRiderDeviceButton;C:TGameDeviceService;E:TGameDeviceEntry;I:Integer;Sensor:TDeviceSensor;
begin
  B:=Sender as TRiderDeviceButton;if B.RiderIndex>=LocalRiderCount then Exit;
  C:=DeviceService.ForRider(B.RiderIndex);
  if B.Action=5 then begin
    case B.Role of
      0:C.SetControlDevice(nil);
      1:C.ClearPowerMeters;
      4:C.ClearSteeringControllers;
      else C.ClearSensor(RoleKind(B.Role));
    end;
    FSignature:='#refresh';Exit;
  end;
  E:=nil;
  for I:=0 to DeviceService.Devices.Count-1 do
    if SameText(DeviceService.Devices[I].DeviceInfo.Address,B.Address)and SameText(DeviceService.Devices[I].DeviceInfo.ProviderName,B.Provider)then begin E:=DeviceService.Devices[I];Break end;
  if(E=nil)or not FitsRole(E,B.Role)then Exit;
  if(FPickerRole=5)and(B.Role=1)and(B.Action=0)and
    ((C.SelectedSensorName(skPower)='')or C.IsSensorSelected(skPower,E))then Exit;
  case B.Action of
    1:C.CenterSteering;
    2:if C.IsSteeringCompanion(E)then C.SelectSteeringCompanion(nil)else C.SelectSteeringCompanion(E);
    3:C.SelectGearController(E);
    4:begin Sensor:=E.FindSensor(skPower);if Sensor<>nil then C.AssignSensor(skPower,Sensor)end;
    else case B.Role of
      0:if C.IsControlSelected(E)then C.SetControlDevice(nil)else C.SetControlDevice(E);
      1:C.TogglePowerMeter(E);
      4:begin
        Sensor:=E.FindSensor(skSteering);
        if Sensor<>nil then begin if C.IsSensorSelected(skSteering,E)then C.ClearSensor(skSteering)else C.AssignSensor(skSteering,Sensor)end
        else if E.DeviceInfo.SupportsShifting or IsZwiftControllerName(E.DeviceInfo.Name)then C.SelectGearController(E);
      end;
      else begin
        Sensor:=E.FindSensor(RoleKind(B.Role));
        if Sensor<>nil then begin if C.IsSensorSelected(RoleKind(B.Role),E)then C.ClearSensor(RoleKind(B.Role))else C.AssignSensor(RoleKind(B.Role),Sensor)end;
      end;
    end;
  end;
  if(E.ConnectionState in[gdcsDisconnected,gdcsError])and RoleSelected(C,E,B.Role)then C.ConnectDevice(E);
  FSignature:='#refresh';
end;
procedure TDevicesPage.ClickScan(Sender:TObject);
begin DeviceService.StartScan;end;
procedure TDevicesPage.ClickAdvanced(Sender:TObject);
begin
  FAdvanced.Exists:=not FAdvanced.Exists;FScroll.Exists:=not FAdvanced.Exists;
  FPicker.Exists:=False;FSettingsScroll.Scroll:=0;Layout;
end;
procedure TDevicesPage.WheelChanged(Sender:TObject);
var V:Integer;
begin
  if not TryStrToInt(Trim(FWheelEdit.Text),V) or (V<500) or (V>4000) then Exit;
  Settings.SetWheelCircumferenceMm(V);
  DeviceService.Manager.RefreshWheelCircumference;
end;

procedure TDevicesPage.ToggleAdapter(Sender:TObject);
var CB:TCastleCheckbox;P:TTransportProvider;
begin
  CB:=Sender as TCastleCheckbox;P:=DeviceService.Manager.Provider(CB.Tag);if P=nil then Exit;
  DeviceService.Manager.SetProviderEnabled(P,CB.Checked);DeviceService.StartScan;
end;

procedure TDevicesPage.RefreshSimulation;
var Enabled:Boolean;Path,Caption:String;
begin
  Enabled:=Settings.GetSimulationEnabled;
  FRefreshingSimulation:=True;
  try FSimCheck.Checked:=Enabled;finally FRefreshingSimulation:=False;end;
  FSimChoices.Exists:=Enabled;FSimFile.Exists:=Enabled;
  SelectMenuButton(FSimRoute,Settings.GetSimulationUseRoute);
  SelectMenuButton(FSimPick,not Settings.GetSimulationUseRoute);
  Path:=Settings.EffectiveSimulationFitPath;
  if Path=''then Caption:=UiText('Select a FIT route in Real World or choose another FIT here.')
  else if not FileExists(Path)then Caption:=UiText('File not found: ')+ExtractFileName(Path)
  else Caption:=ExtractFileName(Path);
  if Caption<>FSimFile.Caption then begin FSimFile.Caption:=Caption;FLastWidth:=-1;end;
  if FSimWasEnabled<>Enabled then begin FSimWasEnabled:=Enabled;FLastWidth:=-1;end;
end;

procedure TDevicesPage.RefreshGrade;
var OldGearStatus:String;
begin
  if not FGradeSavePending then FGradeSlider.Value:=Settings.GetTrainerGradeSensitivity;
  FGradeValue.Caption:=IntToStr(FGradeSlider.Value)+'%';
  if FGearCheck<>nil then begin
    OldGearStatus:=FGearStatus.Caption;
    FGearCheck.Checked:=Settings.GetVirtualGearingEnabled;
    if DeviceService<>nil then case Ord(DeviceService.GearingBackend)of
      0:BindUiText(FGearStatus,'Virtual shifting is off.');
      1:BindUiText(FGearStatus,'Native trainer gears. Left: easier, right: harder. ERG keeps workout power.');
      2:BindUiText(FGearStatus,'Calculated load via target power. A live cadence sensor is required. Trainer response may vary.');
      else BindUiText(FGearStatus,'Connect a controllable trainer. Click V2 and newer Ride firmware may need activation in Zwift.');
    end;
    if FGearStatus.Caption<>OldGearStatus then Layout;
  end;
end;
procedure TDevicesPage.GearChanged(Sender:TObject);
begin
  Settings.SetVirtualGearingEnabled(FGearCheck.Checked);
  RefreshGrade;Layout;
end;

procedure TDevicesPage.GradeChanged(Sender:TObject);
begin
  FGradeSavePending:=True;FGradeSaveDelay:=0.3;
  FGradeValue.Caption:=IntToStr(FGradeSlider.Value)+'%';
end;

procedure TDevicesPage.SaveGrade;
begin
  if FGradeSavePending and (Settings<>nil)then begin
    FGradeSavePending:=False;Settings.SetTrainerGradeSensitivity(FGradeSlider.Value);
  end;
end;

procedure TDevicesPage.ToggleSimulation(Sender:TObject);
begin
  if FRefreshingSimulation then Exit;
  Settings.SetSimulationEnabled(FSimCheck.Checked);
  FSignature:='#refresh';Refresh;Layout;
end;

procedure TDevicesPage.UseRouteFit(Sender:TObject);
begin
  Settings.SetSimulationUseRoute(True);
  FSignature:='#refresh';Refresh;Layout;
end;

procedure TDevicesPage.PickSimulationFit(Sender:TObject);
var Url:String;
begin
  Url:=Settings.GetSimulationFitPath;
  if Url=''then Url:=Settings.EffectiveSimulationFitPath;
  PickGameFile(Self,UiText('Choose FIT file for simulation'),UiText('FIT files (*.fit)|*.fit'),
    @SimulationFitPicked,Url);
end;
procedure TDevicesPage.SimulationFitPicked(const Path:String);
begin
  Settings.SetSimulationFitPath(Path);Settings.SetSimulationUseRoute(False);
  FSignature:='#refresh';Refresh;Layout;
end;
end.

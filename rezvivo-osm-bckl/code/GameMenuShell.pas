{ Navigation chrome. The four destinations never enter the scrolling page.
  A live session has its own drawer, with fixed resume and finish controls. }
unit GameMenuShell;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTheme,GameMenuKit,
  GameMenuLayout;

type
  TMenuCommand=(mcStart,mcRoutes,mcWorkouts,mcHistory,mcDevices,mcSettings,
    mcAccount,mcAssistant,mcKeys,mcVersion,mcDisplay,mcQuit,mcResume,mcFinish,
    mcBack,mcSound,mcGraphics,mcRoom,mcPeople,mcModes,mcBike,mcCalendar,mcEvents);
  TMenuShell=class(TCastleUserInterface)
  private
    FTop,FBottom,FTopLine,FBottomLine,FShade:TCastleRectangleControl;
    FBrand:TCastleImageControl;
    FLogoLink:TMenuButton;
    FButtons:array[mcStart..mcQuit]of TMenuAction;
    FMarker:TMenuPanel;
    FDrawer,FStatus:TMenuPanel;
    FClock,FName,FTitle,FLiveClock,FNowLabel,FSettingsLabel:TMenuLabel;
    FWatch:TMenuGlyph;
    FResume,FBack,FEndRide,FClose:TMenuAction;
    FScroll:TMenuScrollView;
    FRows:array of TMenuAction;
    FOnSelect:TNotifyEvent;
    FActive:Integer;
    FSession,FOverlay,FTimer:Boolean;
    FSessionRider:Integer;
    FLayout:TMenuLayout;
    FLastSignal,FLastName:String;
    procedure Click(Sender:TObject);
    procedure BuildDrawer;
    procedure LayoutDrawer(W,H:Single);
    procedure LayoutMain(W,H:Single);
  public
    constructor Create(AOwner:TComponent);override;
    procedure Arrange(const L:TMenuLayout;W,H:Single;Active,Rider:Integer;
      InSession,InDrawer,IsTimer:Boolean);
    procedure Refresh;
    property OnSelect:TNotifyEvent read FOnSelect write FOnSelect;
  end;

implementation
uses Math,CastleColors,CastleVectors,CastleApplicationProperties,
  UiTranslations,GameUserData,GameBuildInfo,GameWindowMode,GameRideMenuStatus,GameWorkoutPlayer,WorkoutFile;

const
  ButtonName:array[mcStart..mcQuit]of String=('NavStart','NavRoutes','NavTraining','NavHistory',
    'MenuDevicesStatus','MenuSettings','MenuProfile','MenuAssistant','MenuControls',
    'ClientVersion','MenuWindowMode','QuitGame');
  Symbol:array[mcStart..mcQuit]of TMenuGlyphKind=(mgHome,mgRoute,mgTraining,mgHistory,mgSignal,
    mgSettings,mgUser,mgAssistant,mgKeys,mgInfo,mgFullscreen,mgLogout);
  CaptionKey:array[mcStart..mcQuit]of String=('Start','Routes','Workouts','History','Sensors',
    'Settings','Profile','Assistant','Controls','Version','Full screen','Quit');

constructor TMenuShell.Create(AOwner:TComponent);
var K:TMenuCommand;
  function Panel(ParentUI:TCastleUserInterface):TCastleRectangleControl;
  begin
    Result:=TCastleRectangleControl.Create(Self);
    Result.Color:=MenuSurface;Result.CapturesEvents:=False;
    ParentUI.InsertFront(Result);
  end;
begin
  inherited;FullSize:=True;
  FTop:=Panel(Self);FBottom:=Panel(Self);
  FTopLine:=Panel(FTop);FTopLine.Color:=MenuBorder;
  FBottomLine:=Panel(FBottom);FBottomLine.Color:=MenuBorder;
  FLogoLink:=NewButton(Self,'MenuLogo','',@Click,mbGhost,Ord(mcStart));
  FBrand:=TCastleImageControl.Create(Self);
  FBrand.Stretch:=True;FBrand.ProportionalScaling:=psFit;
  FBrand.Url:='castle-data:/menu/illustrations/logo.png';FBrand.CapturesEvents:=False;
  InsertFront(FBrand);
  for K:=mcStart to mcQuit do
    FButtons[K]:=NewAction(Self,ButtonName[K],Symbol[K],'',@Click,mbGhost,Ord(K));
  FMarker:=NewPanel(Self,2);FMarker.Color:=MenuAccent;FMarker.Stroke.W:=0;
  FBack:=NewAction(Self,'MenuBack',mgBack,'',@Click,mbGhost,Ord(mcBack));
  FLiveClock:=NewText(Self,'',14,True);FLiveClock.Color:=MenuSuccess;
  BuildDrawer;
end;

procedure TMenuShell.Click(Sender:TObject);
begin if Assigned(FOnSelect)then FOnSelect(Sender) end;

procedure TMenuShell.BuildDrawer;
  procedure Row(Cmd:TMenuCommand;Glyph:TMenuGlyphKind;const Id:String);
  var B:TMenuAction;
  begin
    B:=NewAction(FScroll.ScrollArea,Id,Glyph,'',@Click,mbWhite,Ord(Cmd));
    B.Tint(MenuAccent,MenuSelected);
    SetLength(FRows,Length(FRows)+1);FRows[High(FRows)]:=B;
  end;
begin
  FShade:=TCastleRectangleControl.Create(Self);FShade.FullSize:=True;
  FShade.Color:=Vector4(0.03,0.10,0.16,0.26);FShade.Exists:=False;InsertFront(FShade);
  FDrawer:=NewPanel(FShade,21);FDrawer.Stroke.W:=0;
  FName:=NewText(FDrawer,'',13,True);FName.Color:=MenuAccent;
  FTitle:=NewText(FDrawer,'',23,True);FTitle.CustomFont:=MenuHeading;
  FClose:=NewAction(FDrawer,'CloseRideMenu',mgWindow,'',@Click,mbGhost,Ord(mcResume));
  FStatus:=NewPanel(FDrawer,12);FStatus.Stroke.W:=0;FStatus.Color:=Vector4(0.87,0.963,0.922,1);
  FWatch:=NewSymbol(FStatus,mgClock,MenuSuccess);
  FClock:=NewText(FStatus,'',15);FClock.Name:='RideMenuClock';FClock.Color:=MenuSuccess;
  FResume:=NewAction(FDrawer,'ResumeRideButton',mgPlay,'',@Click,mbPrimary,Ord(mcResume));
  FScroll:=TMenuScrollView.Create(FDrawer);FScroll.ScrollArea.AutoSizeToChildren:=False;
  FDrawer.InsertFront(FScroll);
  FNowLabel:=NewText(FScroll.ScrollArea,'',16,True);
  FSettingsLabel:=NewText(FScroll.ScrollArea,'',16,True);
  Row(mcWorkouts,mgTraining,'RideIntervals');
  Row(mcDevices,mgSignal,'RideDevices');
  Row(mcGraphics,mgScreen,'RideGraphics');
  Row(mcSound,mgSound,'RideSound');
  Row(mcKeys,mgKeys,'RideControls');
  Row(mcPeople,mgGroup,'RideParticipants');
  Row(mcRoom,mgWorld,'RideWithFriend');
  Row(mcModes,mgBicycle,'RideTravel');
  Row(mcSettings,mgSettings,'RideSettings');
  Row(mcAssistant,mgAssistant,'RideHelp');
  FEndRide:=NewAction(FDrawer,'EndRideButton',mgLogout,'',@Click,mbDanger,Ord(mcFinish));
end;

procedure TMenuShell.LayoutDrawer(W,H:Single);
const Keys:array[0..9]of String=('Intervals','Devices','Graphics','Sound','Controls',
    'Participants','Ride with a friend','Travel mode','Settings','Assistant');
var M,T,Pad,ContentWidth,Y,RowHeight:Single;I:Integer;B:TMenuAction;Short:Boolean;
begin
  Short:=H<505;
  M:=Min(18,Max(5,W*0.024));if Short then M:=5;
  T:=Min(444,W-2*M);Pad:=EnsureRange(T*0.043,9.0,18.0);
  if FTimer then begin
    FShade.Color:=Vector4(0.048,0.166,0.228,1);
    Place(FDrawer,(W-T)*0.5,M,T,H-M*2);
  end else begin
    FShade.Color:=Vector4(0.03,0.10,0.16,0.28);
    Place(FDrawer,Min(W-T-M,M*1.6),M,T,H-M*2);
  end;
  ContentWidth:=T-2*Pad;
  FName.Exists:=not Short;FTitle.Exists:=not Short;FClose.Exists:=not Short;
  FitText(FName,MenuRiderName(FSessionRider),ContentWidth-52);
  AtTop(FName,Pad,13);
  if FTimer then FTitle.Caption:=UiText('Timer menu')else FTitle.Caption:=UiText('Ride menu');
  FTitle.FontSize:=IfThen(T<340,19,23);AtTop(FTitle,Pad,33);
  Place(FClose,T-44-Pad,14,44,44);
  FClose.Define(mgClose,UiText('Close'),alIcon);
  if Short then Y:=8 else Y:=75;
  Place(FStatus,Pad,Y,ContentWidth,IfThen(Short,32,44));AtMiddle(FClock,42);
  FWatch.Width:=20;FWatch.Height:=20;AtMiddle(FWatch,12);
  FClock.FontSize:=IfThen(T<345,13,15);Y:=Y+FStatus.Height+8;
  Place(FResume,Pad,Y,ContentWidth,46);
  if FTimer then FResume.Define(mgPlay,UiText('Return to timer'),alInline,True)
  else FResume.Define(mgPlay,UiText('Return to ride'),alInline,True);
  Y:=Y+55;
  Place(FEndRide,Pad,FDrawer.Height-56,ContentWidth,46);
  if LocalRiderCount>1 then FEndRide.Define(mgFinish,UiText('Finish for everyone'),alInline,True)
  else FEndRide.Define(mgFinish,UiText('Finish ride'),alInline,True);
  Place(FScroll,Pad,Y,ContentWidth,Max(36,FDrawer.Height-Y-65));
  FScroll.ScrollArea.Width:=Max(1,ContentWidth-9);
  FNowLabel.Caption:=UiText('Now');FSettingsLabel.Caption:=UiText('Settings');
  FNowLabel.Exists:=not Short;FSettingsLabel.Exists:=not Short;
  AtTop(FNowLabel,1,7);
  Y:=IfThen(Short,0,35);RowHeight:=IfThen(Short,46,54);
  for I:=0 to High(FRows)do begin
    B:=FRows[I];
    B.Exists:=not(FTimer and(TMenuCommand(B.Tag)in[mcGraphics,mcModes,mcRoom]));
    if (I=2)and not Short then begin
      AtTop(FSettingsLabel,1,Y+11);Y:=Y+40;
    end;
    if not B.Exists then Continue;
    if I<2 then Place(B,0,Y,FScroll.ScrollArea.Width,IfThen(Short,52,64))
    else Place(B,0,Y,FScroll.ScrollArea.Width,RowHeight);
    B.FontSize:=IfThen(T<340,14,15);
    B.Define(B.Glyph.Kind,UiText(Keys[I]),alRow,True,'',True);
    Y:=Y+B.Height+7;
  end;
  FScroll.ScrollArea.Height:=Y;
end;

procedure TMenuShell.LayoutMain(W,H:Single);
const Weights:array[mcStart..mcHistory]of Single=(0.19,0.27,0.30,0.24);
var A:TMenuAction;K:TMenuCommand;Mode:TMenuActionLayout;G,X,Y,T,NavW,BrandW,DeviceW,
    UserW,Side,NavSize,Offset,BarWidth:Single;Active,Icons:Boolean;
begin
  G:=FLayout.Margin;T:=FLayout.HeaderHeight;
  BarWidth:=Min(1620,W-2*G);Side:=(W-BarWidth)*0.5;
  Place(FTop,0,0,W,T);Place(FTopLine,0,T-1,W,1);
  FBottom.Exists:=FLayout.BottomHeight>0;
  if FBottom.Exists then begin
    Place(FBottom,0,H-FLayout.BottomHeight,W,FLayout.BottomHeight);
    Place(FBottomLine,0,0,W,1);
    if FLayout.Footer then FBottom.Color:=MenuBackground else FBottom.Color:=MenuSurface;
  end;
  FBack.Exists:=FSession;FLiveClock.Exists:=FSession;FMarker.Exists:=False;
  FLogoLink.Exists:=not FSession;FBrand.Exists:=FLogoLink.Exists;
  for K:=mcStart to mcQuit do FButtons[K].Exists:=not FSession;
  if FSession then begin
    Place(FBack,8,(T-44)*0.5,Min(188,W*0.48),44);
    FBack.Define(mgBack,UiText('Ride menu'),alInline,True);
    FLiveClock.Anchor(hpRight,-12);FLiveClock.Anchor(vpTop,-(T-18)*0.5);
    Exit;
  end;
  Icons:=not FLayout.BottomNavigation and (BarWidth<808);
  if BarWidth>=1100 then begin
    BrandW:=156;DeviceW:=212;UserW:=139;NavSize:=15;
  end else if BarWidth>=884 then begin
    BrandW:=126;DeviceW:=160;UserW:=86;NavSize:=14;
  end else begin
    BrandW:=Min(124,BarWidth*0.27);DeviceW:=120;UserW:=44;NavSize:=13;
    if BarWidth<345 then DeviceW:=Max(42,BarWidth-BrandW-110);
    if Icons then begin BrandW:=Min(94,BarWidth*0.17);DeviceW:=46 end;
  end;
  X:=Side+BarWidth;
  A:=FButtons[mcAccount];
  Place(A,X-UserW,(T-44)*0.5,UserW,44);A.FontSize:=14;A.CustomTextColor:=MenuText;
  X:=X-UserW-4;
  A:=FButtons[mcSettings];Place(A,X-44,(T-44)*0.5,44,44);
  A.Define(mgSettings,UiText('Settings'),alIcon);X:=X-50;
  A:=FButtons[mcDevices];Place(A,X-DeviceW,(T-44)*0.5,DeviceW,44);
  A.FontSize:=IfThen(DeviceW<174,13,14);
  A.CustomTextColor:=MenuAccent;A.CustomColorNormal:=Vector4(0.89,0.955,0.955,1);
  A.CustomColorFocused:=MenuSelected;
  Place(FLogoLink,Side,(T-44)*0.5,BrandW,44);
  Place(FBrand,Side,(T-36)*0.5,BrandW,36);
  X:=Side+BrandW+IfThen(Icons,6,24);
  NavW:=Min(528,Side+BarWidth-UserW-54-DeviceW-X-8);
  Mode:=alInline;
  if Icons then Mode:=alIcon;
  if FLayout.BottomNavigation then begin
    Mode:=alStack;NavSize:=IfThen(W<352,10,11.5);
    X:=4;NavW:=W-8;Y:=H-FLayout.BottomHeight+4;
  end else Y:=(T-44)*0.5;
  for K:=mcStart to mcHistory do begin
    A:=FButtons[K];A.Style:=mbGhost;
    Active:=Ord(K)=FActive;
    if FLayout.BottomNavigation or Icons then Offset:=NavW/4
    else Offset:=NavW*Weights[K];
    Place(A,X,Y,Max(1,Offset-3),IfThen(FLayout.BottomNavigation,FLayout.BottomHeight-8,44));
    A.FontSize:=NavSize;
    if Active then begin
      A.CustomTextColor:=MenuAccent;
      if FLayout.BottomNavigation or Icons then A.CustomColorNormal:=MenuSelected
      else begin
        FMarker.Exists:=True;Place(FMarker,X+6,T-4,Offset-14,4);
      end;
    end;
    A.Define(Symbol[K],UiText(CaptionKey[K]),Mode,Active);
    X:=X+Offset;
  end;
  for K:=mcAssistant to mcQuit do FButtons[K].Exists:=FLayout.Footer;
  if not FLayout.Footer then Exit;
  Y:=H-(FLayout.BottomHeight+44)*0.5;
  A:=FButtons[mcAssistant];Place(A,Side,Y,140,44);
  A.Define(mgAssistant,UiText('Assistant'));
  A:=FButtons[mcKeys];Place(A,Side+145,Y,156,44);
  A.Define(mgKeys,UiText('Controls'));
  X:=W-Side;
  A:=FButtons[mcQuit];A.Exists:=ApplicationProperties.ShowUserInterfaceToQuit;
  if A.Exists then begin
    Place(A,X-105,Y,105,44);X:=X-111;
    A.Define(mgLogout,UiText('Quit'));
  end;
  A:=FButtons[mcDisplay];A.Exists:=GameFullScreenAvailable;
  if A.Exists then begin Place(A,X-44,Y,44,44);X:=X-50 end;
  A:=FButtons[mcVersion];Place(A,X-184,Y,184,44);
  A.Define(mgInfo,ClientVersion);
end;

procedure TMenuShell.Arrange(const L:TMenuLayout;W,H:Single;Active,Rider:Integer;
  InSession,InDrawer,IsTimer:Boolean);
var I:Integer;
begin
  FLayout:=L;FActive:=Active;FSessionRider:=EnsureRange(Rider,0,LocalRiderCount-1);
  FSession:=InSession;FOverlay:=InDrawer;FTimer:=IsTimer;
  FLastName:='';FLastSignal:='';
  for I:=0 to ControlsCount-1 do Controls[I].Exists:=not FOverlay;
  FShade.Exists:=FOverlay;
  if FOverlay then LayoutDrawer(W,H)else LayoutMain(W,H);
  Refresh;
end;

procedure TMenuShell.Refresh;
var S,Caption,SegmentName:String;A:TMenuAction;D:TRideMenuStatus;P:TWorkoutPlayer;
begin
  if FSession then begin
    S:=SessionClock(FSessionRider);
    P:=WorkoutPlayerForRider(FSessionRider);
    if FTimer then Caption:=UiText('Timer')else Caption:=UiText('Ride in progress');
    if P.State=wsPaused then Caption:=UiText('Intervals paused');
    if FOverlay then begin
      FitText(FClock,Caption+UiSectionSeparator+S,FStatus.Width-50);
      SegmentName:='';
      if P.Plan<>nil then begin
        SegmentName:=UiText(P.Plan.Name);
        if P.State=wsFinished then SegmentName:=UiText('Workout complete')
        else if P.State<>wsIdle then
          SegmentName:=FormatWorkoutDuration(Ceil(P.StageRemaining))+UiSectionSeparator+SegmentName;
      end;
      FRows[0].Define(mgTraining,UiText('Intervals'),alRow,True,SegmentName,True);
      FRows[1].Define(mgSignal,UiText('Devices'),alRow,True,DeviceCaption(RideMenuStatus(FSessionRider)),True);
    end else begin
      if EffectiveWidth<510 then FLiveClock.Caption:=S else FLiveClock.Caption:=Caption+UiSectionSeparator+S;
    end;
    Exit;
  end;
  D:=RideMenuStatus;
  A:=FButtons[mcDevices];
  S:=DeviceCaption(D,A.Width<190);
  if S<>FLastSignal then begin
    FLastSignal:=S;
    if A.Width<85 then A.Define(mgSignal,S,alIcon)
    else A.Define(mgSignal,S,alInline,True);
    if A.Width>=85 then A.Tooltip:=DeviceCaption(D);
  end;
  A:=FButtons[mcAccount];
  S:=MenuRiderName(0);
  if S<>FLastName then begin
    FLastName:=S;
    if A.Width<78 then A.Define(mgUser,UiText('Profile'),alIcon)
    else A.Define(mgUser,S,alInline,False,'',A.Width>100);
  end;
  A:=FButtons[mcDisplay];
  if A.Exists then
    if GameFullScreenActive then A.Define(mgWindow,UiText('Windowed mode (Alt+Enter)'),alIcon)
    else A.Define(mgFullscreen,UiText('Full screen (Alt+Enter)'),alIcon);
end;
end.

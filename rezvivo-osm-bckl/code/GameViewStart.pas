unit GameViewStart;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,fpjson,CastleUIControls,CastleControls,GameMenuTile,GameMenuTheme,GameMenuKit,GameMenuRoutes;
type
  TStartPage=class(TMenuEmbeddedPage)
  private
    FRoute:TMenuRoute;
    FCover:TMenuCover;
    FType,FDetails,FName1,FName2,FOptionsTitle,FRecoverName,FPlanName:TMenuLabel;
    FSourceGlyph:TMenuGlyph;
    FLaunch,FChange,FAbout,FSave,FInput,FRider:TMenuAction;
    FOptions,FRecoveryPanel,FPlanPanel:TMenuPanel;
    FOption:array[0..3]of TMenuAction;
    FLine:array[1..3]of TMenuPanel;
    FRecovery:TJSONObject;
    FContinue,FFinishSaved,FTodayRide,FTodayOnly,FRepeat:TMenuButton;
    FTodayKey,FTodayName,FScheduleLanguage,FOwnerKey,FFinishId:String;
    FScheduleRevision:QWord;
    FRequiredHeight,FViewportHeight,FStatusTick:Single;
    FReadyGeneration:Cardinal;
    FReflowing:Boolean;
    procedure UpdateToday;
    procedure ClickContinue(Sender:TObject);
    procedure ClickFinishSaved(Sender:TObject);
    procedure FinishSaved(Sender:TObject);
    procedure ClickAction(Sender:TObject);
    procedure UpdateRecording;
    procedure OpenScene(Section:Integer);
    procedure ChooseScene(Sender:TObject);
    procedure LayoutCover(W,H:Single;Portrait:Boolean);
    procedure RefreshRoute;
    function IsExplore:Boolean;
    procedure SetViewportHeight(Value:Single);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure RefreshLocalRiders;
    property RequiredHeight:Single read FRequiredHeight;
    property ViewportHeight:Single read FViewportHeight write SetViewportHeight;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    procedure Resize;override;
  end;
implementation
uses GameRideStyle,GameMenuSheets,GameViewCatalog,AppSettings,GameRideMenuStatus,GameReadyRoutes,GameTravel,GameTravelUI, Math,CastleVectors,CastleColors,CastleWindow,CastleURIUtils,CastleApplicationProperties,UiTranslations,
  CastleMessages,
  GameViewMenu,GameUserData,GameRideHistory,WorkoutFile,
  RideUploadQueue,VeloSiteAPI,GameWorkoutSchedule,GameViewSchedule;

const
  SeasonTitles:array[0..3]of String=('Spring','Summer','Autumn','Winter');
  PhaseTitles:array[0..7]of String=('Noon 12:00','Afternoon 16:30','Sunset 18:00',
    'Dusk 19:30','Night 23:00','Predawn 04:45','Dawn 06:00','Morning 08:00');
  PhaseShort:array[0..7]of String=('Day','Afternoon','Sunset','Dusk','Night','Predawn','Dawn','Morning');
  OptionIcons:array[0..3]of TMenuGlyphKind=(mgBicycle,mgTraining,mgGroup,mgSun);
  OptionLabels:array[0..3]of String=('Travel mode','Workout','Participants','Atmosphere');
  OptionNames:array[0..3]of String=('TravelMode','QuickIntervals','Participants','Atmosphere');

constructor TStartPage.Create(AOwner:TComponent);
var I:Integer;
begin
  inherited;FullSize:=True;
  FRecoveryPanel:=NewPanel(Self);
  FRecoverName:=NewText(FRecoveryPanel,'',16,True);
  FContinue:=NewButton(FRecoveryPanel,'ContinueSavedRide','',@ClickContinue,mbPrimary);
  FFinishSaved:=NewButton(FRecoveryPanel,'FinishSavedRide','',@ClickFinishSaved,mbDanger);
  FRecoveryPanel.Exists:=False;
  FCover:=TMenuCover.Create(Self);FCover.Illustrations:=ViewMenu.Art;InsertFront(FCover);
  FSourceGlyph:=NewSymbol(FCover,mgMountain,MenuLime);
  FType:=NewText(FCover,'',14,True);FType.Color:=White;
  FDetails:=NewText(FCover,'',16,True);FDetails.Color:=White;
  FName1:=NewText(FCover,'',52,True);FName1.CustomFont:=MenuHeading;FName1.Color:=White;
  FName2:=NewText(FCover,'',52,True);FName2.CustomFont:=MenuHeading;FName2.Color:=White;
  FLaunch:=NewAction(FCover,'QuickRide',mgPlay,'',@ClickAction,mbStart,0);
  FChange:=NewAction(FCover,'ChooseRoute',mgRoute,'',@ClickAction,mbNight,1);
  FInput:=NewAction(FCover,'RideInput',mgKeys,'',@ClickAction,mbGhost,2);
  FInput.CustomTextColor:=White;FInput.CustomColorFocused:=MenuNight;FInput.CustomColorPressed:=MenuAccent;
  FAbout:=NewAction(FCover,'AboutRoute',mgInfo,'',@ClickAction,mbNight,3);
  FSave:=NewAction(FCover,'FavoriteRoute',mgFavorite,'',@ClickAction,mbNight,4);
  FOptionsTitle:=NewText(Self,'',21,True);FOptionsTitle.CustomFont:=MenuHeading;
  FRider:=NewAction(Self,'RiderAndBike',mgBicycle,'',@ClickAction,mbGhost,5);
  FRider.CustomTextColor:=MenuAccent;
  FOptions:=NewPanel(Self,18);
  for I:=0 to 3 do begin
    FOption[I]:=NewAction(FOptions,OptionNames[I],OptionIcons[I],'',@ClickAction,mbGhost,6+I);
    FOption[I].CustomTextColor:=MenuText;
    if I>0 then begin FLine[I]:=NewPanel(FOptions,0);FLine[I].Color:=MenuBorder;FLine[I].Stroke.W:=0 end;
  end;
  FPlanPanel:=NewPanel(Self);FPlanPanel.Exists:=False;
  FPlanName:=NewText(FPlanPanel,'',16,True);
  FTodayRide:=NewButton(FPlanPanel,'TodayWorkout3D','',@ClickAction,mbPrimary,10);
  FTodayOnly:=NewButton(FPlanPanel,'TodayWorkoutOnly','',@ClickAction,mbWhite,11);
  FRepeat:=NewButton(Self,'RepeatWorkout','',@ClickAction,mbGhost,12);FRepeat.Exists:=False;
end;

destructor TStartPage.Destroy;
begin FRoute.Free;FRecovery.Free;inherited end;

function TStartPage.IsExplore:Boolean;
begin Result:=(Settings.TravelMode<>travelBicycle)or Settings.ExploreBicycle end;

procedure TStartPage.RefreshRoute;
begin
  FreeAndNil(FRoute);FReadyGeneration:=ReadyRoutes.Generation;
  if not IsExplore then FRoute:=CurrentMenuRoute;
  if Assigned(FRoute)then FCover.WorldId:=FRoute.ArtId else FCover.WorldId:='';
end;

procedure TStartPage.PageShown;
begin
  inherited;
  FOwnerKey:=RiderDataDir(0);FreeAndNil(FRecovery);
  if not ViewMenu.SessionUnderneath then FRecovery:=RideHistory.LatestUnfinished;
  FRecoveryPanel.Exists:=FRecovery<>nil;
  FRepeat.Exists:=UserPreference('last_workout')<>'';
  RefreshRoute;
  WorkoutSchedule.Tick;UpdateToday;
  Resize;
end;

procedure TStartPage.PageHidden;
var Details:TRouteDetailsSheet;
begin
  Details:=TRouteDetailsSheet(FindComponent('SelectedRouteDetails'));
  if Details<>nil then Details.Dismiss;
  inherited;
end;

procedure TStartPage.ClickContinue(Sender:TObject);
begin
  if FOwnerKey<>RiderDataDir(0)then begin PageShown;Exit end;
  try if FRecovery<>nil then ViewMenu.ResumeActivity(FRecovery);
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Continue saved ride')+': '+E.Message);end;
end;

procedure TStartPage.ClickFinishSaved(Sender:TObject);
begin
  if(FRecovery=nil)or(FOwnerKey<>RiderDataDir(0))then Exit;
  FFinishId:=FRecovery.Get('id','');
  ConfirmMenuAction(Self,Container,UiText('Finish saved ride?'),
    MenuRiderName(0)+UiSeparator+FRecovery.Get('title','')+UiSeparator+
      FormatWorkoutDuration(FRecovery.Get('seconds',0.0)),
    UiText('The result will stay in history. This ride cannot be resumed after finishing.'),
    UiText('Finish ride'),@FinishSaved);
end;

procedure TStartPage.FinishSaved(Sender:TObject);
begin
  if not Exists or(FOwnerKey<>RiderDataDir(0))or(FRecovery=nil)or
    (FFinishId='')or(FRecovery.Get('id','')<>FFinishId)then Exit;
  try RideHistory.CompleteSaved(FRecovery);UploadQueue.Scan;PageShown;
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Could not finish saved ride')+': '+E.Message);end;
end;

procedure TStartPage.UpdateToday;
var E:TJSONObject;
begin
  FScheduleRevision:=WorkoutSchedule.Revision;FScheduleLanguage:=UiLanguage;E:=WorkoutSchedule.Today;
  FTodayKey:='';FTodayName:='';
  if E<>nil then begin
    FTodayKey:=WorkoutSchedule.EventKey(E);FTodayName:=E.Get('name','');
    if E.Get('duration',0)>0 then FTodayName:=FTodayName+UiSeparator+FormatWorkoutDuration(E.Get('duration',0));
  end;
  FPlanPanel.Exists:=FTodayKey<>'';
end;

procedure TStartPage.RefreshLocalRiders;
begin Resize end;

procedure TStartPage.SetViewportHeight(Value:Single);
begin
  if Abs(Value-FViewportHeight)<0.1 then Exit;
  FViewportHeight:=Value;Resize;
end;

procedure TStartPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var Changed:Boolean;Details:TRouteDetailsSheet;
begin
  inherited;
  Changed:=False;
  if Assigned(FRoute)and FRoute.Poll then Changed:=True;
  if (FReadyGeneration<>ReadyRoutes.Generation)then begin
    FReadyGeneration:=ReadyRoutes.Generation;
    if Assigned(FRoute)and(FRoute.Kind=rmkReal)then begin RefreshRoute;Changed:=True end;
  end;
  if(FScheduleRevision<>WorkoutSchedule.Revision)or(FScheduleLanguage<>UiLanguage)then begin
    UpdateToday;Changed:=True;
  end;
  if Changed then begin
    Details:=TRouteDetailsSheet(FindComponent('SelectedRouteDetails'));
    if Details<>nil then Details.RefreshDetails(FRoute);
    Resize;
  end;
  FStatusTick:=FStatusTick+SecondsPassed;
  if FStatusTick>0.5 then begin FStatusTick:=0;UpdateRecording end;
end;

procedure TStartPage.UpdateRecording;
var S,Shorter:String;D:TRideMenuStatus;
begin
  if Settings.TravelMode=travelBicycle then begin
    D:=RideMenuStatus;
    S:=RecordingCaption(D,False);
    if D.Signal=msSimulation then Shorter:=UiText('Simulation')+' FIT'
    else if D.Fresh then Shorter:=UiText('Recording available')
    else if D.Signal=msStale then Shorter:=UiText('Waiting for power')
    else begin
      {$ifdef ANDROID}
      Shorter:=UiText('Touch · Not recorded');
      {$else}
      Shorter:=UiText('W/S · Not recorded');
      {$endif}
    end;
  end else begin
    S:=UiText('Free exploration');Shorter:=S;
  end;
  FInput.Define(mgKeys,S,alInline,False,'',True);
  { Keep the recording state visible at large interface sizes. }
  if FInput.TitleLabel.Caption<>S then begin
    FInput.Define(mgKeys,Shorter,alInline,False,'',True);
    if FInput.TitleLabel.Caption<>Shorter then
      FInput.Define(mgKeys,Shorter,alInline);
  end;
  if FInput.TitleLabel.Caption<>S then FInput.Tooltip:=S else FInput.Tooltip:='';
end;

procedure TStartPage.LayoutCover(W,H:Single;Portrait:Boolean);
var X,Y,Col,Size,StartW,ChooseW,BH,T,LabelWidth,Scale:Single;
    Title,First,Second,S,LaunchText,OtherText:String;I,J:Integer;
    Valid,TwoLines,Short,Compact:Boolean;
  procedure PlaceMetrics(Limit,Top:Single);
  begin
    FitText(FDetails,FDetails.Caption,Limit);
    if Assigned(FRoute)and FRoute.Data.Closed and FRoute.Data.HasAltitude and
       not FRoute.Data.Invalid and(FDetails.Caption<>FRoute.Metrics)then
      FitText(FDetails,RouteDistance(FRoute.Data.Distance)+UiSeparator+RouteAscent(FRoute.Data.Ascent),Limit);
    AtTop(FDetails,X,Top);
  end;
  procedure ShallowCover;
  var ButtonY,TitleY:Single;
  begin
    { Landscape phones at 125 or 150 percent. Keep the primary action
      and recording state above the fold without scaling down the HUD. }
    FCover.Kind:=ckLandscape;FCover.Radius:=14;
    X:=EnsureRange(W*0.038,10.0,28.0);
    FAbout.Define(mgInfo,UiText('About route'),alIcon);
    Place(FAbout,W-X-96,6,44,44);
    Place(FSave,W-X-44,6,44,44);
    ButtonY:=H-98;
    LabelWidth:=W-2*X-105;
    FName2.Exists:=False;
    FName1.FontSize:=EnsureRange(H*0.12,16.0,28.0);
    TitleY:=Max(6,ButtonY-26-FName1.FontSize*1.14);
    FType.Exists:=H>=180;FSourceGlyph.Exists:=FType.Exists;
    if FType.Exists then begin
      FType.FontSize:=11;
      Place(FSourceGlyph,X,TitleY-25,18,18);
      FitText(FType,S,LabelWidth-23);
      if Assigned(FRoute)and(FType.Caption<>S)then FitText(FType,FRoute.Availability,LabelWidth-23);
      AtTop(FType,X+23,TitleY-23);
    end;
    FitText(FName1,Title,LabelWidth);AtTop(FName1,X,TitleY);
    if FName1.Caption<>Title then FName1.Tooltip:=Title;
    FDetails.FontSize:=IfThen(H<180,11,13);
    PlaceMetrics(LabelWidth,ButtonY-22);
    StartW:=Min(178.0,(W-2*X-8)*0.46);
    ChooseW:=Min(216.0,W-2*X-8-StartW);
    FLaunch.FontSize:=IfThen(StartW<162,12,14);
    FChange.FontSize:=IfThen(ChooseW<190,12,14);
    Place(FLaunch,X,ButtonY,StartW,44);FLaunch.Define(mgPlay,LaunchText,alInline,True);
    Place(FChange,X+StartW+8,ButtonY,ChooseW,44);FChange.Define(mgRoute,OtherText,alInline,True);
    FInput.FontSize:=12;
    Place(FInput,X,ButtonY+48,StartW+8+ChooseW,44);
    UpdateRecording;
  end;
begin
  Scale:=Max(0.01,UIScale);
  Valid:=(FRoute=nil)or FRoute.CanRide;Short:=(H<300)and not Portrait;
  if Assigned(FRoute)then begin
    Title:=FRoute.Caption;
    S:=FRoute.Source+UiGroupSeparator+FRoute.Availability;
    if FRoute.Kind=rmkReal then FSourceGlyph.Kind:=mgRoute else FSourceGlyph.Kind:=mgMountain;
    FDetails.Caption:=FRoute.Metrics;
    LaunchText:=UiText('Start ride');OtherText:=UiText('Change route');
    if not Valid then LaunchText:=UiText('Choose route');
  end else begin
    S:=UiText('Free exploration');FSourceGlyph.Kind:=mgWorld;
    Title:=UiText(TravelTitles[Settings.TravelMode]);
    if Settings.ExploreStartSet then begin
      LaunchText:=UiText('Explore');FDetails.Caption:=Format('%.4f°, %.4f°',[Settings.ExploreLat,Settings.ExploreLon]);
    end else begin LaunchText:=UiText('Pick starting point');FDetails.Caption:=UiText('Pick a point on the map') end;
    OtherText:=UiText('Change route');
  end;
  FAbout.Exists:=FRoute<>nil;
  FSave.Exists:=(FRoute<>nil)and Valid;
  if FSave.Exists then begin
    if FRoute.Favorite then begin FSave.CustomTextColor:=MenuLime;
      FSave.Define(mgFavorite,UiText('Remove from favorites'),alIcon) end
    else begin FSave.CustomTextColor:=White;FSave.Define(mgFavorite,UiText('Add to favorites'),alIcon) end;
  end;
  FLaunch.FontSize:=IfThen(W<1100,14,16);FChange.FontSize:=FLaunch.FontSize;
  FName1.Tooltip:='';
  FChange.Exists:=Valid;
  FType.Exists:=True;FSourceGlyph.Exists:=True;
  if (not Portrait)and(H<248)then begin ShallowCover;Exit end;
  Compact:=Portrait and(H<365);
  if Portrait then begin
    FCover.Kind:=ckPortrait;FCover.Radius:=18;
    X:=EnsureRange(W*0.05,12.0,22.0);Col:=W-2*X;
    Size:=EnsureRange(W*0.070,19.0,30.0);LabelWidth:=Col;
    BH:=IfThen(H<408,44,50);
    Y:=H-2*BH-163;
    FAbout.Define(mgInfo,UiText('About route'),alIcon);
    if Compact then begin
      Y:=H-201;
      Place(FAbout,7,4,44,44);Place(FSave,57,4,44,44);
      Size:=Min(Size,19);
    end else begin
      Place(FAbout,12,12,44,44);Place(FSave,64,12,44,44);
    end;
    if W<226 then begin
      FLaunch.FontSize:=12;FChange.FontSize:=12;
    end;
    FType.FontSize:=IfThen(W<335,11,13);FDetails.FontSize:=IfThen(W<335,11,13);
    ChooseW:=Col;StartW:=Col;FInput.FontSize:=IfThen(W<316,11,13);
  end else begin
    FCover.Kind:=ckHero;FCover.Radius:=Min(26,W*0.022);
    X:=EnsureRange(W*0.044,18.0,62.0);Col:=Max(310,W*0.50);
    Size:=EnsureRange(Min(H*0.14,W*0.052),28.0,76.0);
    BH:=EnsureRange(H*0.128,44.0,60.0);LabelWidth:=Min(Col,W-X*2);
    FAbout.FontSize:=13;
    if(W>820)and not Short then begin
      FAbout.Define(mgInfo,UiText('About route'),alInline,True);
      Place(FAbout,W-226,H-61,154,44);
    end else begin
      FAbout.Define(mgInfo,UiText('About route'),alIcon);
      Place(FAbout,W-116,H-58,44,44);
    end;
    Place(FSave,W-62,H-IfThen(Short or(W<=820),58,61),44,44);
    FType.FontSize:=IfThen(W<820,12,14);
    FDetails.FontSize:=IfThen(W<820,13,16);
    StartW:=EnsureRange(W*0.17,173.0,214.0);
    ChooseW:=EnsureRange(W*0.186,207.0,235.0);
    FInput.FontSize:=IfThen(W<760,12,14);
  end;
  First:=Title;Second:='';FName1.FontSize:=Size;
  if not Portrait and(FName1.Font.TextWidth(First)>LabelWidth*Scale)then begin
    I:=Pos(' ',Title);J:=I;
    while I>0 do begin
      if Abs(I-Length(Title)*0.5)<Abs(J-Length(Title)*0.5)then J:=I;
      I:=Pos(' ',Title,I+1);
    end;
    if J>0 then begin First:=Trim(Copy(Title,1,J-1));Second:=Trim(Copy(Title,J+1,MaxInt)) end;
  end;
  TwoLines:=Second<>'';
  T:=Max(FName1.Font.TextWidth(First),FName1.Font.TextWidth(Second))/Scale;
  if T>LabelWidth then Size:=Max(Min(Size,IfThen(Portrait,14,28)),Size*LabelWidth/T*0.99);
  FName1.FontSize:=Size;FName2.FontSize:=Size;
  FitText(FName1,First,LabelWidth);FitText(FName2,Second,LabelWidth);
  FName2.Exists:=TwoLines;
  if (FName1.Caption<>First)or(FName2.Caption<>Second)then FName1.Tooltip:=Title;
  if not Portrait then begin
    T:=Size*1.10*IfThen(TwoLines,2,1)+BH+IfThen(Short,113,151);
    Y:=Max(12,(H-T)*0.5);
  end;
  FCover.CaptionTop:=Y;
  Place(FSourceGlyph,X,Y-1,18,18);
  FitText(FType,S,Max(10,LabelWidth-25));
  if Portrait and Assigned(FRoute)and(FType.Caption<>S)then
    FitText(FType,FRoute.Availability,LabelWidth-25);
  AtTop(FType,X+25,Y);
  Y:=Y+IfThen(Compact,18,IfThen(Portrait,24,IfThen(Short,22,32)));
  AtTop(FName1,X,Y);
  if TwoLines then begin Y:=Y+Size*1.03;AtTop(FName2,X,Y) end;
  Y:=Y+Size*1.12+IfThen(Short,6,IfThen(Portrait,9,17));
  if Compact then Y:=H-163
  else if Portrait then Y:=H-2*BH-98;
  PlaceMetrics(IfThen(Portrait,Col,Max(Col,380)),Y);
  Y:=Y+IfThen(Compact,21,IfThen(Portrait,31,IfThen(Short,29,44)));
  Place(FLaunch,X,Y,StartW,BH);
  FLaunch.Define(mgPlay,LaunchText,alInline,True);
  if Portrait then begin Y:=Y+BH+IfThen(Compact,6,9);Place(FChange,X,Y,ChooseW,BH)end
  else Place(FChange,X+StartW+12,Y,ChooseW,BH);
  FChange.Define(mgRoute,OtherText,alInline,True);
  if Portrait then begin
    Y:=Y+BH+IfThen(Compact,0,6);Place(FInput,X,Y,Col,44);
  end else begin
    Y:=Y+BH+6;
    Place(FInput,X-6,Y,Min(W-X-148,Max(360,StartW+ChooseW)),42);
  end;
  UpdateRecording;
end;

procedure TStartPage.Resize;
var W,H,V,Top,PanelHeight,Gap,TileW,TileH,Space,HeroH,TitleWidth,TextSize:Single;
    I,Cols:Integer;Portrait,Mobile,Small,Icons,Shallow:Boolean;
    Values:array[0..3]of String;
    Inks,Bases:array[0..3]of TCastleColor;
  procedure Banner(P:TMenuPanel;Heading:TMenuLabel;const Text,First,Second:String;B1,B2:TMenuButton);
  var BW,BannerH:Single;
  begin
    Heading.FontSize:=IfThen(W<460,14,16);
    if W<810 then begin
      BW:=(W-36)*0.5;BannerH:=99;
      FitText(Heading,Text,W-32);AtTop(Heading,16,13);
      Place(B1,12,43,BW,44);Place(B2,24+BW,43,BW,44);
    end else begin
      BW:=188;BannerH:=72;
      FitText(Heading,Text,W-BW*2-62);AtMiddle(Heading,17);
      Place(B1,W-2*BW-24,13,BW,46);Place(B2,W-BW-12,13,BW,46);
    end;
    B1.FontSize:=IfThen(W<395,12,14);B2.FontSize:=B1.FontSize;
    FitButton(B1,First);FitButton(B2,Second);
    Place(P,0,Top,W,BannerH);Top:=Top+BannerH+12;
  end;
begin
  inherited;
  if FReflowing or(FRepeat=nil)or(EffectiveWidth<=0)then Exit;
  FReflowing:=True;
  try
    W:=EffectiveWidthForChildren;V:=FViewportHeight;if V<=0 then V:=EffectiveHeight;
    Shallow:=(W>=330)and(V<325)and(W>V*1.25)and((W<560)or(V<270));
    Portrait:=(W<560)and not Shallow;Mobile:=W<800;Small:=V<475;
    Space:=EnsureRange(V*0.028,9.0,24.0);
    if (Portrait and(V<375))or Shallow then Space:=5;
    Top:=Space;
    if FRecoveryPanel.Exists then
      Banner(FRecoveryPanel,FRecoverName,UiText('Unfinished ride')+UiSeparator+MenuRiderName(0)+UiSeparator+
        FormatWorkoutDuration(FRecovery.Get('seconds',0.0)),UiText('Continue'),UiText('Finish saved ride'),FContinue,FFinishSaved);
    if Mobile then Cols:=2 else Cols:=4;
    if W<288 then Cols:=1;
    TileH:=EnsureRange(V*0.15,78.0,112.0);if Mobile then TileH:=76;
    if Mobile then Gap:=10 else Gap:=0;
    PanelHeight:=(4 div Cols)*(TileH+Gap)-Gap;
    H:=V-Top-PanelHeight-IfThen(Portrait,70,95);
    if FPlanPanel.Exists then H:=H-IfThen(W<810,111,84);
    if Shallow then HeroH:=EnsureRange(V-Space*2,148.0,247.0)
    else if Portrait then HeroH:=EnsureRange(H,EnsureRange(V-Space*2,250.0,365.0),490.0)
    else HeroH:=EnsureRange(H,IfThen(Small,252,304),Min(610.0,Max(350.0,W*0.41)));
    Place(FCover,0,Top,W,HeroH);LayoutCover(W,HeroH,Portrait);
    Top:=Top+HeroH+IfThen(Portrait,7,16);
    if FPlanPanel.Exists then Banner(FPlanPanel,FPlanName,UiText('Today')+UiSeparator+FTodayName,
      UiText('Ride in 3D'),UiText('Timer'),FTodayRide,FTodayOnly);
    FRider.FontSize:=IfThen(W<440,12,14);
    TitleWidth:=IfThen(Portrait,Min(159,W*0.46),215);
    if W<390 then TitleWidth:=44;
    Place(FRider,W-TitleWidth,Top,TitleWidth,44);
    if TitleWidth<80 then FRider.Define(mgBicycle,UiText('Rider and bicycle'),alIcon)
    else FRider.Define(mgBicycle,UiText('Rider and bicycle'));
    FOptionsTitle.FontSize:=IfThen(Portrait or (W<500),16,21);
    FitText(FOptionsTitle,UiText('Ride setup'),W-TitleWidth-6);
    if FOptionsTitle.Caption<>UiText('Ride setup')then
      FitText(FOptionsTitle,UiText('Parameters'),W-TitleWidth-6);
    AtTop(FOptionsTitle,0,Top+IfThen(Portrait,12,9));
    Top:=Top+IfThen(Portrait,48,54);
    Place(FOptions,0,Top,W,PanelHeight);
    FOptions.Color:=MenuSurface;FOptions.Stroke:=MenuBorder;
    if Mobile then begin FOptions.Color:=Vector4(0,0,0,0);FOptions.Stroke.W:=0 end;
    Values[0]:=UiText(TravelTitles[Settings.TravelMode]);
    Values[1]:=ViewMenu.PlannedWorkout;
    if LocalRiderCount=1 then Values[2]:=UiText('One rider')
    else Values[2]:=IntToStr(LocalRiderCount)+UiSeparator+UiText('On this device');
    Values[3]:=UiText(SeasonTitles[Round(Settings.GetTreeSeason*4)mod 4])+
      UiSeparator+UiText(PhaseShort[Settings.GetRideDayPhase]);
    if Settings.GetRideStyle<>rvsNatural then Values[3]:=UiText(RideStyleTitles[Settings.GetRideStyle])+UiSeparator+UiText(PhaseShort[Settings.GetRideDayPhase]);
    Inks[0]:=MenuAccent;Bases[0]:=MenuSelected;
    Inks[1]:=Vector4(0.23,0.35,0.88,1);Bases[1]:=Vector4(0.91,0.926,1,1);
    Inks[2]:=Vector4(0.45,0.26,0.76,1);Bases[2]:=Vector4(0.946,0.917,0.993,1);
    Inks[3]:=Vector4(0.78,0.34,0.028,1);Bases[3]:=Vector4(1,0.948,0.85,1);
    TileW:=(W-Gap*(Cols-1))/Cols;Icons:=TileW>246;
    TextSize:=EnsureRange(TileW*0.061,IfThen(TileW<159,11,13),16);
    for I:=0 to 3 do begin
      if I>0 then begin
        FLine[I].Exists:=not Mobile;
        Place(FLine[I],TileW*I,PanelHeight*0.24,1,PanelHeight*0.52);
      end;
      Place(FOption[I],(I mod Cols)*(TileW+Gap),(I div Cols)*(TileH+Gap),TileW,TileH);
      if Mobile then FOption[I].Style:=mbWhite else FOption[I].Style:=mbGhost;
      FOption[I].CustomTextColor:=MenuText;
      if not Icons then Bases[I].W:=0;
      FOption[I].FontSize:=TextSize;
      FOption[I].Tint(Inks[I],Bases[I]);
      FOption[I].Define(OptionIcons[I],Values[I],alOption,True,UiText(OptionLabels[I]),TileW>=228);
      if FOption[I].Font.TextWidth(Values[I])>TileW*UIScale*0.68 then FOption[I].Tooltip:=Values[I];
    end;
    Top:=Top+PanelHeight+12;
    if FRepeat.Exists then begin
      Place(FRepeat,0,Top,Min(W,350),44);FitButton(FRepeat,UiText('Repeat last workout'));
      Top:=Top+48;
    end;
    FRequiredHeight:=Top;
  finally FReflowing:=False end;
end;

procedure TStartPage.OpenScene(Section:Integer);
var D:TMenuSheet;I,Season,Hour:Integer;S:String;Style:TRideVisualStyle;
  procedure Option(Id:Integer;const Title:String;Selected:Boolean);
  var B:TMenuButton;
  begin
    B:=D.AddAction('SceneChoice'+IntToStr(Id),Title,@ChooseScene,mbWhite,Id);
    if Selected then B.Style:=mbPrimary;
  end;
begin
  D:=TMenuSheet.Create(Self);
  if Section<>0 then
  begin
    BindUiText(D.CloseButton,'Back');
    D.CloseButton.Tag:=0;
    D.CloseButton.OnClick:=@ChooseScene;
  end;
  Season:=Round(Settings.GetTreeSeason*4)mod 4;Hour:=Settings.GetRideDayPhase;
  case Section of
    1:begin
      S:=UiText('Season');
      for I:=0 to 3 do Option(10+I,UiText(SeasonTitles[I]),I=Season);
    end;
    2:begin
      S:=UiText('Time of day');
      for I:=0 to 7 do Option(20+I,UiText(PhaseTitles[I]),I=Hour);
    end;
    3:begin
      S:=UiText('Visual style');
      for Style:=Low(TRideVisualStyle)to High(TRideVisualStyle)do
        Option(30+Ord(Style),UiText(RideStyleTitles[Style]),Settings.GetRideStyle=Style);
    end;
    else begin
      S:=UiText('Atmosphere');
      Option(1,UiText('Season')+UiGroupSeparator+UiText(SeasonTitles[Season]),False);
      Option(2,UiText('Time of day')+UiGroupSeparator+UiText(PhaseTitles[Hour]),False);
      Option(3,UiText('Visual style')+UiGroupSeparator+UiText(RideStyleTitles[Settings.GetRideStyle]),False);
    end;
  end;
  D.Open(Container,S);
end;

procedure TStartPage.ChooseScene(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  if K<10 then begin OpenScene(K);Exit end;
  case K of
    10..13:Settings.SetTreeSeason((K-10)*0.25);
    20..27:Settings.SetRideDayPhase(K-20);
    30..30+Ord(High(TRideVisualStyle)):Settings.SetRideStyle(TRideVisualStyle(K-30));
  end;
  Resize;OpenScene(0);
end;

procedure TStartPage.ClickAction(Sender:TObject);
var D:TRouteDetailsSheet;
begin
  if FOwnerKey<>RiderDataDir(0)then begin PageShown;Exit end;
  case TComponent(Sender).Tag of
    0:if Assigned(FRoute)and not FRoute.CanRide then ViewMenu.OpenTab('catalog')else ViewMenu.QuickRide;
    1:ViewMenu.OpenTab('catalog');
    2:ViewMenu.OpenTab('devices');
    3:if Assigned(FRoute)then begin
      D:=TRouteDetailsSheet.Create(Self);D.Name:='SelectedRouteDetails';
      D.Build(FRoute);
      D.Open(Container,UiText('About route'));
    end;
    4:if Assigned(FRoute)then begin FRoute.Favorite:=not FRoute.Favorite;Resize end;
    5:ViewMenu.OpenRiderBike(0);
    6:ViewMenu.ShowModes;
    7:ViewMenu.ShowWorkoutChoice;
    8:ViewMenu.ShowParticipants;
    9:OpenScene(0);
    10:if FTodayKey<>''then StartScheduledWorkout(FTodayKey,False);
    11:if FTodayKey<>''then StartScheduledWorkout(FTodayKey,True);
    12:ViewMenu.RepeatWorkout;
  end;
end;

end.

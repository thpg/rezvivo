{ Main menu controller. The persistent shell, route selection and live ride
  drawer are independent of the embedded pages and of the ride lifecycle. }
unit GameViewMenu;

{ overflow/range-проверки выключены намеренно: хеши/упаковка битов рассчитывают на заворот }

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses GameMenuLayout, GameMenuTheme, GameMenuKit, GameMenuShell, GameViewCatalog,GameViewSettings,GameViewHistory,
  Classes, SysUtils, fpjson, WorkoutFile, GameViewStart,
  CastleComponentSerialize, CastleUIControls, CastleControls,
  CastleVectors, CastleColors, CastleKeysMouse, GameGlobeMap,
  GameMenuTile,GameUiNavigation,GameRideRoomsUI,GameTravel,GameExploreMap,
  GameViewMapEditor,   { TRoutesPage — встроенная страница «Маршруты» }
  GameViewDevices,     { TDevicesPage — встроенная страница «Устройства» }
  GameViewBikeFit,     { TBikeFitPage — встроенная страница «Байкфит» }
  GameViewEvents,      { TEventsPage — встроенная страница «События» }
  GameViewTraining,    { TTrainingPage — встроенная страница «Тренировки» }
  GameViewRouteLibrary, GameViewSchedule,
  GameViewRouteCreator, GameViewDreamWorld,
  GameUserData, GameViewProfile;     { TProfilePage — встроенная страница «Профиль» }

type
  TRiderProfiles=array[0..MaxLocalRiders-1]of TProfilePage;
  TViewMenu = class(TCastleView)
  published
    Background: TCastleImageControl;
    LabelTitle: TCastleLabel;
    ButtonQuit: TCastleButton;
    TilesHost:  TCastleUserInterface;
    MapSidebar: TCastleRectangleControl;
    LabelMapsHeader: TCastleLabel;
    MapsScroll: TCastleScrollView;
    ButtonMapEditor: TCastleButton;
  private
    FKeyboard:TUiKeyboardNavigation;
    FGlobe: TGlobeMap;
    FShell:TMenuShell;
    FCanvas:TCastleRectangleControl;
    FArt:TMenuIllustrations;
    FReturnRoom:Boolean;
    FChildScroll:Single;
    FContextTab,FAccountKey:String;
    FViaSettings:Boolean;
    FQueuedWorkout:TWorkoutFile;
    FQueuedReference:Double;
    procedure ClickShell(Sender:TObject);
    procedure AccountMenu;
    procedure ClickAccountMenu(Sender:TObject);
    procedure ClickMode(Sender:TObject);
    procedure ClickRiders(Sender:TObject);
    procedure ClickRiderAction(Sender:TObject);
    procedure ClickQueue(Sender:TObject);
    procedure ShowControls;
    function CurrentPage:String;
  private
    FWorldModeBar:TCastleHorizontalGroup;
    FWorldTrack,FWorldExplore:TMenuButton;
    FExplorePage:TExplorePage;
    procedure TravelChanged(Sender:TObject);
    procedure WorldModeChanged(Sender:TObject);
    procedure ShowWorldMode;
    procedure LaunchExplore(Sender:TObject);
  private
    FRoomView:TViewRideRooms;
    procedure ClickWindowMode(Sender: TObject);
    procedure ClickRoom(Sender:TObject);
    procedure LaunchRoom(Sender:TObject);
    procedure RoomSignIn(Sender:TObject);
    procedure RoomChanged(Sender:TObject);
    procedure ClickVersion(Sender:TObject);
    procedure ClickResume(Sender: TObject);
    procedure ClickSettings(Sender: TObject);
  private
    FPageHost:TCastleUserInterface;
    FPageScroll:TMenuScrollView;
    procedure LayoutMenu;
    procedure EnsureGlobe;
  private
    FPendingTab: String;
    FStartPage:TStartPage;
    FCatalogPage:TCatalogPage;
    FHistoryPage:THistoryPage;
    FSchedulePage:TSchedulePage;
    FPendingWorkout:TWorkoutFile;
    FPendingReference:Double;
    FLaunchPane:TCastleRectangleControl;
    FLaunchDevices:TDevicesPage;
    FLaunchTitle,FLaunchHint:TMenuLabel;
    FLaunchBack,FLaunchTimed:TMenuButton;
    FWaitingOwner:String;
    FWaitingPower:Boolean;
    FPendingImport:String;
    FAutoRoute,FEndRequested:Boolean;
    FLaunchEditorWorkout:TWorkoutFile;
    FLaunchEditorReference:Double;
    FChildReturnTab,FChildFocus,FFocusAfterOpen:String;
    FRestoreAttempts:Integer;
    procedure ClickHome(Sender:TObject);
    procedure ClickHistory(Sender:TObject);
    procedure ClickAssistant(Sender:TObject);
    procedure ClickSchedule(Sender:TObject);
    procedure LoadLastMap;
    procedure ApplyPendingWorkout;
    procedure ShowDevicePrompt;
    procedure LayoutDevicePrompt;
    procedure CancelLaunch(Sender:TObject);
    procedure StartTimed(Sender:TObject);
    procedure CloseDevicePrompt;
    procedure ContinueWorkoutLaunch;
  private
    FRoutesPage: TRoutesPage;
    FDevicesPage: TDevicesPage;
    FBikeFitPage: TBikeFitPage;
    FEventsPage:  TEventsPage;
    FTrainingPage: TTrainingPage;
    FProfilePage:  TProfilePage;
    FRiderProfiles:TRiderProfiles;
    FSettingsPage:TSettingsPage;
	FRouteLibraryPage: TRouteLibraryPage;
    FRouteCreatorPage: TRouteCreatorPage;

    FDreamPage: TDreamWorldPage;
    FProfilePollAccum,FLastLayoutW,FLastLayoutH,FLastRequired:Single;
    procedure HideEmbeddedPage;
    procedure TogglePage(var APage;AClass:TMenuEmbeddedPageClass);
    procedure LanguageChanged(Sender:TObject);

    procedure ClickQuit(Sender: TObject);

    procedure ClickDevices(Sender: TObject);
    procedure ClickBikeFit(Sender: TObject);
    { Запуск заезда по FIT, выбранному на странице «Маршруты» (кнопка
      «Ехать» страницы зовёт сюда через TRoutesPage.OnLaunchRide). }
    procedure LaunchSelectedRide(Sender: TObject);
    { ПОЛНОЕ завершение заезда (кнопка «Стоп» страницы «Маршруты»):
      стриминг стоп, запись FIT завершена, ресурсы play освобождены. }
    procedure StopSelectedRide(Sender: TObject);
    procedure ConfirmedFinish(Sender:TObject);
    function SessionRider:Integer;
    { Меню лежит поверх живой play-сессии (оверлей меню)? }
    procedure ClickTraining(Sender: TObject);
    procedure ClickProfile(Sender: TObject);
    procedure ClickEvents(Sender: TObject);
	procedure ClickConnectors(Sender: TObject);
	procedure ClickRouteLibrary(Sender: TObject);
    procedure ClickRouteCreator(Sender:TObject);

    procedure ClickDream(Sender:TObject);
    procedure ClickRoutes(Sender: TObject);



  public
    property Art:TMenuIllustrations read FArt;
    procedure ShowParticipants;
    procedure ShowModes;
    procedure ShowWorkoutChoice;
    procedure QueueWorkout(Plan:TWorkoutFile;ReferenceWatts:Double);
    procedure ClearWorkoutChoice;
    function PlannedWorkout:String;
    procedure OpenRiderBike(Index:Integer);
    function LocalRidersEditable:Boolean;
    procedure LocalRidersChanged;
    procedure OpenLocalRiderProfile(Index:Integer);
    procedure OpenLocalRiderLogin(Index:Integer);
    constructor Create(AOwner: TComponent); override;
    procedure Start; override;
    function PreviewPress(const Event:TInputPressRelease):Boolean;override;
    procedure RenderOverChildren;override;
    procedure Stop; override;
    function Press(const Event: TInputPressRelease): Boolean; override;
    procedure ReturnToRide;
    procedure QuickRide;
    procedure SelectTravelMode(Mode:TTravelMode);
    procedure StartExploration(Lat,Lon:Double);
    procedure ResumeActivity(Activity:TJSONObject;ProfileIndex:Integer=0);
    procedure StartWorkout(Plan:TWorkoutFile;ReferenceWatts:Double;TrainingOnly:Boolean=False);
    procedure StartEditorWorkout(Plan:TWorkoutFile;ReferenceWatts:Double);
    procedure RepeatWorkout;
    procedure RepeatActivity(Activity:TJSONObject);
    procedure FinishRide;
    procedure AcceptFile(const FileName:String);
    procedure OpenChildView(Child: TCastleView);
    procedure CloseChildView(Child: TCastleView; const Tab: String);
    function RideUnderneath: Boolean;
    function SessionUnderneath: Boolean;
    function AccountChangeError:String;
    function CanLaunchRide:Boolean;
    procedure Update(const SecondsPassed: Single;
      var HandleInput: Boolean); override;

    { Библиотека карт упразднена; всегда пустая строка = дефолтный
      террейн. Свойство сохранено для обратной совместимости. }
    function SelectedMapJsonUrl: String;

    { Selected route, or the last selected route restored from settings.
      The optional simulation recording never changes the world route. }
    function SelectedFitPath: String;

    { Открыть вкладку «Маршруты» (без toggle): кнопки «Назад» встроенных
      страниц ведут сюда. }
    procedure ShowRoutesPage;
    procedure LaunchDreamRide(Sender:TObject);
    property DreamPage:TDreamWorldPage read FDreamPage;
    property Globe: TGlobeMap read FGlobe;
    property RoutesPage: TRoutesPage read FRoutesPage;
    property ExplorePage: TExplorePage read FExplorePage;
    procedure OpenCloudRoute(const FileName:String;AutoRide:Boolean=False);

    { Открыть вкладку по имени ('routes','devices','bikefit','events',
      'training','profile'). Неизвестные имена — игнор с предупреждением
      в лог. Вызывает MCP и редактор тренировок при возврате. }
    procedure MenuBack;
    procedure FromSettings(const Tab:String);
    procedure OpenRelated(const Tab:String);
    procedure OpenTab(const AName: String);
    function BikeFitPage: TBikeFitPage;
  published
    property RouteCreator:TRouteCreatorPage read FRouteCreatorPage;
  end;

var
  ViewMenu: TViewMenu;

implementation

uses GameMenuSheets,GameRideMenuStatus,GameMenuRoutes,AppRuntimePaths, GameTravelUI, UiTranslations, GameBuildInfo, GameClientUpdate,GameAccountChange,CastleMessages,
  Math, GameDeviceSensor, GameDeviceTypes, CastleApplicationProperties, CastleWindow, CastleLog, CastleURIUtils,
  GameViewPlay,GameViewTrainingOnly,GameAssistantUI,GameWindowMode,
  GameViewLogin,GameReadyRoutes,
  GameDreamWorldScene, AppSettings, VeloSiteAPI, GameDeviceService, GameWorkoutPlayer, GameRideHistory, DebugLog, GameLocalization, GameRouteLibraryData, Osm3dDreamWorld,GameRideCommands,GameRideRooms;

{ TViewMenu ------------------------------------------------------------------ }

constructor TViewMenu.Create(AOwner: TComponent);
begin
  inherited;
  DesignUrl := 'castle-data:/gameviewmenu.castle-user-interface';
  { The menu can cover a live ride. Keep its mouse/keyboard input here. }
  InterceptInput := True;
end;

{ Диагностический автозапуск «Свободной езды» из командной строки:
  --freeride[=<путь к FIT>] (формы -freeride / /freeride тоже).
  Без значения — как кнопка «Ехать» (SelectedFitPath). }
var
  GFreeRideCliDone: Boolean = False;
  GFreeRideCliPending: Boolean = False;
  GFreeRideCliFit: String = '';

function FreeRideCliFit(out AFit: String): Boolean;
var
  I, P: Integer;
  S: String;
begin
  Result := False;
  AFit := '';
  if GFreeRideCliDone then Exit;
  GFreeRideCliDone := True;   { парсим один раз; возврат в меню не перезапускает }
  for I := 1 to AppParamCount do
  begin
    S := AppParamStr(I);
    if (Length(S) = 0) or (not (S[1] in ['-', '/'])) then Continue;
    while (Length(S) > 0) and (S[1] in ['-', '/']) do Delete(S, 1, 1);
    P := Pos('=', S);
    if P > 0 then
    begin
      if SameText(Copy(S, 1, P - 1), 'freeride') then
      begin
        AFit := Copy(S, P + 1, MaxInt);
        if (Length(AFit) >= 2) and (AFit[1] = '"') and
           (AFit[Length(AFit)] = '"') then
          AFit := Copy(AFit, 2, Length(AFit) - 2);
        Exit(True);
      end;
    end
    else if SameText(S, 'freeride') then
      Exit(True);
  end;
end;

procedure TViewMenu.Start;
var
  FCliFit: String;
  PendingTab: String;
  CliFreeRide: Boolean;
begin
  inherited;
  LocalizeDesignedUi(Self);
  ApplyUserInterfaceScale(Container);
  FKeyboard:=TUiKeyboardNavigation.Create(FreeAtStop);FKeyboard.Exists:=False;InsertFront(FKeyboard);

  if Assigned(Background)then Background.Exists:=False;
  if Assigned(LabelTitle)then LabelTitle.Exists:=False;
  if Assigned(ButtonQuit)then ButtonQuit.Exists:=False;
  if Assigned(MapSidebar)then MapSidebar.Exists:=False;
  if Assigned(ButtonMapEditor)then ButtonMapEditor.Exists:=False;
  if Assigned(TilesHost)then TilesHost.Exists:=False;
  FGlobe:=nil;
  FCanvas:=TCastleRectangleControl.Create(FreeAtStop);
  FCanvas.FullSize:=True;FCanvas.Color:=MenuBackground;InsertBack(FCanvas);
  FArt:=TMenuIllustrations.Create(FreeAtStop);
  FAccountKey:=RiderDataDir(0);FContextTab:='';FReturnRoom:=False;
  FFocusAfterOpen:='';FRestoreAttempts:=0;
  FPageScroll:=TMenuScrollView.Create(FreeAtStop);FPageScroll.FullSize:=True;
  InsertFront(FPageScroll);FPageScroll.ScrollArea.AutoSizeToChildren:=False;
  FPageHost:=TCastleUserInterface.Create(FreeAtStop);FPageHost.WidthFraction:=1;
  FPageHost.Height:=700;FPageHost.Anchor(vpTop);
  FPageScroll.ScrollArea.InsertFront(FPageHost);
  FWorldModeBar:=TCastleHorizontalGroup.Create(FreeAtStop);FWorldModeBar.Spacing:=8;
  FWorldModeBar.Anchor(hpLeft,8);FWorldModeBar.Anchor(vpTop,-2);FWorldModeBar.Exists:=False;
  FPageHost.InsertFront(FWorldModeBar);
  FWorldTrack:=TMenuButton.Create(FreeAtStop);FWorldTrack.Name:='WorldFollowTrack';
  FWorldTrack.AutoIcon:=False;BindUiText(FWorldTrack,'Follow track');FWorldTrack.OnClick:=@WorldModeChanged;
  FWorldModeBar.InsertFront(FWorldTrack);
  FWorldExplore:=TMenuButton.Create(FreeAtStop);FWorldExplore.Name:='WorldFreeExplore';
  FWorldExplore.AutoIcon:=False;FWorldExplore.Tag:=1;BindUiText(FWorldExplore,'Free exploration');
  FWorldExplore.OnClick:=@WorldModeChanged;FWorldModeBar.InsertFront(FWorldExplore);
  FStartPage:=nil;FCatalogPage:=nil;FHistoryPage:=nil;FSchedulePage:=nil;
  FRoutesPage := nil;
  FDreamPage := nil;
  FDevicesPage := nil;
  FBikeFitPage := nil;
  FEventsPage := nil;
  FTrainingPage := nil;
  FProfilePage:=nil;FRiderProfiles:=Default(TRiderProfiles);
  FSettingsPage:=nil;FViaSettings:=False;
	FRouteLibraryPage := nil;
    FRouteCreatorPage := nil;

  FShell:=TMenuShell.Create(FreeAtStop);FShell.OnSelect:=@ClickShell;InsertFront(FShell);
  FLastLayoutW:=-1;FLastLayoutH:=-1;FLastRequired:=0;FProfilePollAccum:=0;
  LayoutMenu;
  ObserveUiLanguage(FreeAtStop, @LanguageChanged);

  { Пакетный режим: --fitstats=<путь к FIT> — открыть страницу
    «Маршруты» и прогнать полную статистику по FIT с записью отчёта
    <fit>.fullstats.txt и автоматическим выходом. Тяжёлая работа идёт
    не здесь, а из Update страницы (StartBatchFullStats лишь взводит
    стейт). Guard по BatchMode — чтобы возврат в меню не перезапустил
    прогон, пока приложение не завершилось. }
  if (BatchFitStatsPath <> '') and
     ((FRoutesPage = nil) or (not FRoutesPage.BatchMode)) then
  begin
    ClickRoutes(nil);
    FRoutesPage.StartBatchFullStats(BatchFitStatsPath);
  end;

  { Диагностический автозапуск «Свободной езды» (--freeride[=<FIT>]).
    Само переключение вью — в Update: SetView во время lifecycle-метода
    вью (Start/Resume/Pause/Stop) запрещён CGE (EInternalError).
    FreeRideCliFit парсит параметры однократно (side-effect «один раз»),
    поэтому его результат используем и для взвода GFreeRideCliPending,
    и для решения об автопоказе «Маршрутов» ниже. }
  CliFreeRide := FreeRideCliFit(FCliFit);
  if CliFreeRide then
  begin
    GFreeRideCliFit     := FCliFit;
    GFreeRideCliPending := True;
  end;

  if (BatchFitStatsPath = '') and (not CliFreeRide) and (not SessionUnderneath)
    and (FPendingTab = '') then
    ClickHome(nil);
  PendingTab := FPendingTab;
  FPendingTab := '';
  if PendingTab <> '' then OpenTab(PendingTab);
end;

procedure TViewMenu.EnsureGlobe;
begin
  if(FGlobe<>nil)or SessionUnderneath then Exit;
  FGlobe:=TGlobeMap.Create(FreeAtStop);
  FGlobe.BackgroundColor:=MenuBackground;FGlobe.Name:='MenuGlobe';
  FGlobe.FullSize:=True;FGlobe.Exists:=False;
  InsertBack(FGlobe);
end;

function TViewMenu.CurrentPage:String;
begin
  if Assigned(FCatalogPage)and FCatalogPage.Exists then Exit('catalog');
  if Assigned(FStartPage)and FStartPage.Exists then Exit('home');
  if Assigned(FTrainingPage)and FTrainingPage.Exists then Exit('training');
  if Assigned(FSchedulePage)and FSchedulePage.Exists then Exit('schedule');
  if Assigned(FHistoryPage)and FHistoryPage.Exists then Exit('history');
  if Assigned(FDreamPage)and FDreamPage.Exists then Exit('dream');
  if Assigned(FRoutesPage)and FRoutesPage.Exists then Exit('routes');
  if Assigned(FExplorePage)and FExplorePage.Exists then Exit('explore');
  if Assigned(FRouteCreatorPage)and FRouteCreatorPage.Exists then Exit('route-create');
  if Assigned(FRouteLibraryPage)and FRouteLibraryPage.Exists then Exit('route-library');
  if Assigned(FDevicesPage)and FDevicesPage.Exists then Exit('devices');
  if Assigned(FSettingsPage)and FSettingsPage.Exists then Exit('settings');
  if Assigned(FProfilePage)and FProfilePage.Exists then Exit(FProfilePage.TabName);
  if Assigned(FBikeFitPage)and FBikeFitPage.Exists then Exit('bikefit');
  if Assigned(FEventsPage)and FEventsPage.Exists then Exit('events');
  if SessionUnderneath then Exit('live');
  Result:='home';
end;

procedure TViewMenu.LayoutMenu;
var L:TMenuLayout;Page:String;W,H,Margin:Single;Session,Drawer:Boolean;ActiveTab:Integer;
begin
  if(FShell=nil)or(FPageScroll=nil)or(EffectiveWidth<=0)or(EffectiveHeight<=0)then Exit;
  W:=EffectiveWidth;H:=EffectiveHeight;
  if FLaunchPane<>nil then LayoutDevicePrompt;
  Session:=SessionUnderneath;Page:=CurrentPage;Drawer:=Page='live';
  L:=MenuLayout(W,H,{$ifdef ANDROID}True{$else}False{$endif},Session);
  ActiveTab:=-1;
  if Page='home'then ActiveTab:=Ord(mcStart)
  else if(Page='routes')or(Page='dream')or(Page='catalog')or(Page='explore')or
    (Page='route-library')or(Page='route-create')then ActiveTab:=Ord(mcRoutes)
  else if(Page='training')or(Page='events')or(Page='schedule')then ActiveTab:=Ord(mcWorkouts)
  else if Page='history'then ActiveTab:=Ord(mcHistory);
  FShell.Arrange(L,W,H,ActiveTab,SessionRider,Session,Drawer,Session and not RideUnderneath);
  { The route map lives inside FRouteArea. Keep the menu canvas behind the toolbar and status line. }
  FCanvas.Exists:=not Drawer;
  FPageScroll.Exists:=not Drawer;
  FLastLayoutW:=W;FLastLayoutH:=H;
  if Drawer then Exit;
  Margin:=IfThen(W<650,6,14);
  if(Page='home')or(Page='catalog')or(Page='training')or(Page='settings')or
    (Page='profile')or(Page='rider')or(Page='connectors')or(Page='devices')or(Page='history')or(Page='schedule')then Margin:=Max(L.Margin,(W-1620)*0.5);
  FPageScroll.Border.Left:=Margin;FPageScroll.Border.Right:=Margin;
  FPageScroll.Border.Top:=L.HeaderHeight;FPageScroll.Border.Bottom:=L.BottomHeight;
  FPageScroll.ScrollArea.Width:=Max(1,W-FPageScroll.Border.TotalWidth);
  H:=Max(1,H-FPageScroll.Border.TotalHeight);
  if Page='home'then begin
    if FStartPage<>nil then begin
      FStartPage.ViewportHeight:=H;
      if FStartPage.RequiredHeight>H+1 then FStartPage.Border.Right:=9
      else FStartPage.Border.Right:=0;
      FLastRequired:=FStartPage.RequiredHeight;
    end;
    H:=Max(H,FLastRequired);
  end else if(Page='routes')and L.Compact then H:=Max(H,IfThen(W<520,540,350))
  else if(Page='bikefit')and(W<760)then H:=Max(H,1040)
  else if not((Page='catalog')or(Page='dream')or(Page='profile')or(Page='rider')or(Page='connectors')or(Page='explore')or
    (Page='schedule')or(Page='history')or(Page='training')or(Page='devices')or(Page='settings'))then H:=Max(H,700);
  if Page='explore'then FPageScroll.Scroll:=0;
  FPageHost.Height:=H;FPageScroll.ScrollArea.Height:=H;
  FPageScroll.EnableDragging:=Page<>'explore';
  FWorldTrack.AutoSize:=False;FWorldExplore.AutoSize:=False;
  FWorldTrack.Width:=Min(220,Max(80,(FPageScroll.ScrollArea.Width-24)/2));
  FWorldExplore.Width:=FWorldTrack.Width;
  FWorldTrack.Height:=42;FWorldExplore.Height:=42;
  FWorldTrack.FontSize:=IfThen(W<520,13,16);
  FWorldExplore.FontSize:=FWorldTrack.FontSize;
end;

procedure TViewMenu.ClickShell(Sender:TObject);
var K:TMenuCommand;P:String;
begin
  K:=TMenuCommand(TComponent(Sender).Tag);
  P:=CurrentPage;
  if K=mcDevices then FViaSettings:=(P='settings')or(FViaSettings and(P='devices'))
  else FViaSettings:=False;
  if K in [mcStart,mcRoutes,mcWorkouts,mcHistory]then FContextTab:=''
  else if(K in [mcDevices,mcSettings,mcKeys,mcSound,mcGraphics])and
    (P<>'devices')and(P<>'profile')and(P<>'rider')and(P<>'connectors')and(P<>'settings')and(P<>'home')and(P<>'live')then FContextTab:=P;
  case K of
    mcStart:ClickHome(nil);
    mcBack:ClickHome(nil);
    mcRoutes:OpenTab('catalog');
    mcWorkouts:ClickTraining(nil);
    mcHistory:begin
      ClickHistory(nil);
      { A direct request for History opens the list, even after an unsaved ride. }
      FHistoryPage.HandleBack;
    end;
    mcDevices:ClickDevices(nil);
    mcSettings:ClickSettings(nil);
    mcGraphics:OpenTab('graphics');
    mcSound:OpenTab('sound');
    mcAccount:AccountMenu;
    mcAssistant:ClickAssistant(nil);
    mcKeys:ShowControls;
    mcVersion:ClickVersion(nil);
    mcDisplay:ClickWindowMode(nil);
    mcQuit:ClickQuit(nil);
    mcResume:ReturnToRide;
    mcFinish:StopSelectedRide(nil);
    mcRoom:ClickRoom(nil);
    mcPeople:ShowParticipants;
    mcModes:ShowModes;
    mcBike:OpenRiderBike(0);
    mcCalendar:ClickSchedule(nil);
    mcEvents:ClickEvents(nil);
  end;
end;

procedure TViewMenu.ShowControls;
begin
  TogglePage(FSettingsPage,TSettingsPage);
  FSettingsPage.OpenSection(ssControls,True);
end;

procedure TViewMenu.ClickResume(Sender:TObject);
begin ReturnToRide;end;
procedure TViewMenu.ClickRoom(Sender:TObject);
var Kind:TRideMapKind;Id:string;
begin
  if FRoomView=nil then begin
    FRoomView:=TViewRideRooms.Create(FreeAtStop);FRoomView.OnRide:=@LaunchRoom;
    FRoomView.OnSignIn:=@RoomSignIn;FRoomView.OnRoomChanged:=@RoomChanged;
  end;
  FRoomView.SourceKind:='dream';FRoomView.SourceFile:='';FRoomView.SourceTitle:='';
  if(FDreamPage<>nil)and FDreamPage.Exists then FRoomView.SourceFile:=FDreamPage.SelectedManifest
  else if(FRoutesPage<>nil)and FRoutesPage.Exists then begin
    FRoomView.SourceKind:='real';FRoomView.SourceFile:=SelectedFitPath;
  end else if RideUnderneath then begin
    if ViewPlay.DreamWorld<>nil then FRoomView.SourceFile:=ViewPlay.DreamWorld.ManifestPath
    else begin FRoomView.SourceKind:='real';FRoomView.SourceFile:=ViewPlay.CurrentFitPath end;
  end else begin
    LastRideMap(Kind,Id);
    if Kind=rmkReal then begin FRoomView.SourceKind:='real';FRoomView.SourceFile:=ReadyRoutes.ResolveFile(Id) end
    else FRoomView.SourceFile:=URIToFilenameSafe('castle-data:/dream-worlds/'+Id+'/world.json');
  end;
  if FRoomView.SourceKind='dream'then FRoomView.SourceTitle:=ExtractFileName(ExtractFileDir(FRoomView.SourceFile))
  else FRoomView.SourceTitle:=ReadyRoutes.Title(FRoomView.SourceFile);
  Container.PushView(FRoomView);
end;
procedure TViewMenu.RoomSignIn(Sender:TObject);
begin FReturnRoom:=True;OpenLocalRiderLogin(0) end;
procedure TViewMenu.RoomChanged(Sender:TObject);
begin if RideUnderneath then ViewPlay.ConnectRideRoom;end;
procedure TViewMenu.LaunchRoom(Sender:TObject);
var I:TRideRoomInfo;WorldId:string;
begin
  if not ClientCanUseOnlineServices then Exit;
  if not RideRooms.Active then Exit;I:=RideRooms.Info;WorldId:='';
  if RideUnderneath then begin
    if ViewPlay.DreamWorld<>nil then WorldId:=ViewPlay.DreamWorld.Id;
    if RideRooms.MatchesRide(ViewPlay.CurrentFitPath,WorldId)then begin
      ViewPlay.ConnectRideRoom;ReturnToRide;Exit;
    end;
  end;
  if I.Kind='real'then OpenCloudRoute(I.RouteFile,True)
  else begin OpenTab('dream');FDreamPage.SelectWorldId(I.WorldId);FDreamPage.AutoStart:=True end;
end;
procedure TViewMenu.ClickVersion(Sender:TObject);
begin ShowClientUpdates(Sender);end;

procedure TViewMenu.ClickWindowMode(Sender: TObject);
begin
  ToggleGameFullScreen;
end;

procedure TViewMenu.ClickQuit(Sender: TObject);
begin
  Application.Terminate;
end;

procedure TViewMenu.ClickDevices(Sender: TObject);
begin
  TogglePage(FDevicesPage, TDevicesPage);
end;

procedure TViewMenu.Stop;
var OldGlobe:TGlobeMap;
begin
  { Detach borrowed ride objects before FreeAtStop destroys page controls. }
  HideEmbeddedPage;
  OldGlobe:=FGlobe;FGlobe:=nil;
  if OldGlobe<>nil then begin
    { Returning to a saved ride can switch views while the globe is still
      inside Update. Keep its tile state alive until the event returns. }
    FreeAtStop.RemoveComponent(OldGlobe);
    RemoveControl(OldGlobe);
    OldGlobe.SetActive(False);
    ApplicationProperties.FreeDelayed(OldGlobe);
  end;
  CloseDevicePrompt;FreeAndNil(FPendingWorkout);
  ClearWorkoutChoice;
  inherited;
  FPageHost:=nil;FPageScroll:=nil;FShell:=nil;FCanvas:=nil;FArt:=nil;FKeyboard:=nil;
  FWorldModeBar:=nil;FWorldTrack:=nil;FWorldExplore:=nil;FExplorePage:=nil;
  FRoomView:=nil;FStartPage:=nil;FCatalogPage:=nil;FHistoryPage:=nil;FSchedulePage:=nil;
  FRoutesPage := nil;
  FDreamPage := nil;
  FDevicesPage := nil;
  FBikeFitPage := nil;
  FEventsPage := nil;
  FTrainingPage := nil;
  FProfilePage:=nil;FRiderProfiles:=Default(TRiderProfiles);
  FSettingsPage:=nil;FViaSettings:=False;
  FRouteLibraryPage := nil;
  FRouteCreatorPage := nil;
end;

procedure TViewMenu.ReturnToRide;
begin
  if not SessionUnderneath then Exit;
  HideEmbeddedPage;
  Container.PopView(Self);
end;

function TViewMenu.PreviewPress(const Event:TInputPressRelease):Boolean;
var Scope:TCastleUserInterface;
begin
  Scope:=Self;
  if Event.EventType in [itKey,itMouseButton]then FRestoreAttempts:=0;
  if FLaunchPane<>nil then begin
    if FLaunchDevices.KeyboardRoot<>nil then Scope:=FLaunchDevices.KeyboardRoot
    else Scope:=FLaunchPane;
  end
  else if(FDevicesPage<>nil)and FDevicesPage.Exists and(FDevicesPage.KeyboardRoot<>nil)then Scope:=FDevicesPage.KeyboardRoot
  else if(FTrainingPage<>nil)and FTrainingPage.Exists and(FTrainingPage.KeyboardRoot<>nil)then Scope:=FTrainingPage.KeyboardRoot
  else if(FBikeFitPage<>nil)and FBikeFitPage.Exists and(FBikeFitPage.KeyboardRoot<>nil)then Scope:=FBikeFitPage.KeyboardRoot;
  if(FKeyboard<>nil)and FKeyboard.Handle(Event,Scope)then Exit(True);
  Result:=inherited;
end;
procedure TViewMenu.RenderOverChildren;
begin inherited;if FKeyboard<>nil then FKeyboard.Render;end;
procedure TViewMenu.OpenRelated(const Tab:String);
begin
  FContextTab:=CurrentPage;OpenTab(Tab);
end;

procedure TViewMenu.FromSettings(const Tab:String);
begin
  FViaSettings:=True;
  OpenTab(Tab);
end;

procedure TViewMenu.MenuBack;
begin
  if FLaunchPane<>nil then begin
    if not FLaunchDevices.HandleBack then CancelLaunch(nil);
    Exit;
  end;
  if Assigned(FCatalogPage)and FCatalogPage.Exists and FCatalogPage.HandleBack then Exit;
  if Assigned(FSchedulePage)and FSchedulePage.Exists and FSchedulePage.HandleBack then Exit;
  if Assigned(FHistoryPage)and FHistoryPage.Exists and FHistoryPage.HandleBack then Exit;
  if Assigned(FRoutesPage) and FRoutesPage.Exists and FRoutesPage.CloseDetails then Exit;
  if Assigned(FBikeFitPage) and FBikeFitPage.Exists and FBikeFitPage.HandleBack then Exit;
  if Assigned(FSettingsPage)and FSettingsPage.Exists and FSettingsPage.HandleBack then Exit;
  if Assigned(FDevicesPage) and FDevicesPage.Exists and FDevicesPage.HandleBack then Exit;
  if Assigned(FTrainingPage) and FTrainingPage.Exists and FTrainingPage.HandleBack then Exit;
  if FViaSettings and ((CurrentPage='devices')or((FProfilePage<>nil)and FProfilePage.Exists))then begin
    FViaSettings:=False;ClickSettings(nil);
  end else if SessionUnderneath then begin
    if CurrentPage='live'then ReturnToRide else ClickHome(nil);
  end else if (Assigned(FRouteCreatorPage)and FRouteCreatorPage.Exists)or
    (Assigned(FRouteLibraryPage)and FRouteLibraryPage.Exists)or
    (Assigned(FDreamPage)and FDreamPage.Exists)or(Assigned(FRoutesPage)and FRoutesPage.Exists)
    or(Assigned(FExplorePage)and FExplorePage.Exists)then OpenTab('catalog')
  else if (Assigned(FSchedulePage)and FSchedulePage.Exists)or
    (Assigned(FEventsPage)and FEventsPage.Exists)then begin FContextTab:='';ClickTraining(nil) end
  else if FContextTab<>''then begin
    OpenTab(FContextTab);FContextTab:='';
  end else if (FStartPage=nil)or not FStartPage.Exists then ClickHome(nil);
end;

function TViewMenu.Press(const Event:TInputPressRelease):Boolean;
begin
  if Event.IsKey(keyEscape)then begin MenuBack;Exit(True) end;
  Result:=inherited;
end;

procedure TViewMenu.OpenChildView(Child:TCastleView);
begin
  FChildReturnTab:=CurrentPage;FChildScroll:=FPageScroll.Scroll;
  FChildFocus:=FKeyboard.SelectedName;
  if(Child<>nil)and(Container.PendingFrontView=Self)then begin
    HideEmbeddedPage;
    Container.PushView(Child);
  end;
end;

procedure TViewMenu.CloseChildView(Child:TCastleView;const Tab:String);
var Dest:String;
begin
  Dest:=Tab;if Dest=''then Dest:=FChildReturnTab;
  if(Container.CurrentViewStackCount>1)and
    (Container.CurrentViewStack[Container.CurrentViewStackCount-2]=Self)then begin
    Container.PopView(Child);
    if FReturnRoom then begin
      FReturnRoom:=False;OpenTab(Dest);ClickRoom(nil);Exit;
    end;
    OpenTab(Dest);
    if Dest=FChildReturnTab then begin
      FPageScroll.Scroll:=FChildScroll;
      FFocusAfterOpen:=FChildFocus;FRestoreAttempts:=4;
    end;
    if(Dest='training')and(FTrainingPage<>nil)then FTrainingPage.RefreshLibrary;
  end else begin Container.View:=Self;OpenTab(Dest);end;
end;

procedure TViewMenu.ClickBikeFit(Sender:TObject);
begin
  if FBikeFitPage<>nil then OpenRiderBike(FBikeFitPage.ProfileIndex)
  else OpenRiderBike(0);
end;

procedure TViewMenu.OpenRiderBike(Index:Integer);
begin
  Index:=EnsureRange(Index,0,LocalRiderCount-1);
  if FBikeFitPage=nil then begin
    FBikeFitPage:=TBikeFitPage.Create(FreeAtStop);FBikeFitPage.Exists:=False;
    FPageHost.InsertFront(FBikeFitPage);
  end;
  if(FBikeFitPage.ProfileIndex<>Index)and FBikeFitPage.Exists then HideEmbeddedPage;
  FBikeFitPage.ProfileIndex:=Index;
  TogglePage(FBikeFitPage,TBikeFitPage);
end;

function TViewMenu.LocalRidersEditable:Boolean;
begin
  Result:=not ((ViewPlay<>nil)and ViewPlay.SessionAlive)and
    not ((ViewTrainingOnly<>nil)and ViewTrainingOnly.SessionAlive);
end;

procedure TViewMenu.LocalRidersChanged;
begin
  if FStartPage<>nil then FStartPage.RefreshLocalRiders;
  LayoutMenu;
end;

procedure TViewMenu.OpenLocalRiderProfile(Index:Integer);
begin
  Index:=EnsureRange(Index,0,LocalRiderCount-1);
  if(FProfilePage<>nil)and FProfilePage.Exists and(FProfilePage.ProfileIndex<>Index)then HideEmbeddedPage;
  if FRiderProfiles[Index]=nil then begin
    FRiderProfiles[Index]:=TProfilePage.Create(FreeAtStop);
    FRiderProfiles[Index].Exists:=False;
    FRiderProfiles[Index].ProfileIndex:=Index;
    FPageHost.InsertFront(FRiderProfiles[Index]);
  end;
  FProfilePage:=FRiderProfiles[Index];
  TogglePage(FProfilePage,TProfilePage);FProfilePage.ShowAccount;
end;

procedure TViewMenu.OpenLocalRiderLogin(Index:Integer);
begin
  ViewLogin.ProfileIndex:=EnsureRange(Index,0,LocalRiderCount-1);
  OpenChildView(ViewLogin);
end;

procedure TViewMenu.ClickDream(Sender:TObject);
begin
  TogglePage(FDreamPage,TDreamWorldPage);
  if FDreamPage<>nil then FDreamPage.OnStartRide:=@LaunchDreamRide;
  if FGlobe<>nil then begin FGlobe.SetActive(not FDreamPage.Exists);FGlobe.Exists:=not FDreamPage.Exists;end;
end;

procedure TViewMenu.LaunchDreamRide(Sender:TObject);
var World:TDreamWorld;Visual:TDreamWorldVisual;
begin
  if not CanLaunchRide then begin if FDreamPage<>nil then FDreamPage.AutoStart:=False;Exit;end;
  if FDreamPage=nil then Exit;
  FDreamPage.AutoStart:=False;
  World:=FDreamPage.TakeWorld;Visual:=FDreamPage.TakeVisual;
  RememberRideMap(rmkDream,World.Id);HideEmbeddedPage;
  if RideUnderneath then begin
    ViewPlay.ResetRideToDream(World,Visual);ApplyPendingWorkout;Container.PopView;
  end else begin
    ViewPlay.PrepareDreamWorld(World,Visual);ApplyPendingWorkout;Container.View:=ViewPlay;
  end;
end;

procedure TViewMenu.LaunchSelectedRide(Sender: TObject);
var
  FitPath: String;
begin
  if not CanLaunchRide then begin FAutoRoute:=False;Exit;end;
  { Заезд запускает стриминг по FIT, выбранному на странице «Маршруты»
    (кнопка «Ехать» страницы). FitPath читаем ДО HideEmbeddedPage: та зовёт
    StopWarmSession и освобождает warm-сессию редактора (двух сессий
    разом не будет). }
  FitPath := SelectedFitPath;
  if (FRoutesPage = nil) or (FRoutesPage.SelectedFitPath = '') then Exit;
  ViewPlay.PrepareRouteTravel;
  RememberRideMap(rmkReal,FitPath);
  FAutoRoute:=False;

  HideEmbeddedPage;

  if RideUnderneath then
  begin
    { Сессия жива под меню (оверлей меню): мир/байк/ботов НЕ пересоздаём —
      новый путь + райдер на старт (ResetRideToFit), затем снимаем меню
      со стека (play продолжится). }
    ViewPlay.ResetRideToFit(FitPath);
    ApplyPendingWorkout;
    Container.PopView;
    Exit;
  end;

  { Свежий запуск (первый заезд или после «Стоп»): полный Start. }
  ViewPlay.PrepareDreamWorld(nil);ViewPlay.PrepareRouteTravel;
  ViewPlay.CurrentFitPath := FitPath;   { пусто = дефолтный мир, без стриминга }
  ApplyPendingWorkout;
  Container.View := ViewPlay;
end;

function TViewMenu.SessionRider:Integer;
begin
  if Assigned(ViewTrainingOnly)and ViewTrainingOnly.SessionAlive then
    Result:=Max(0,ViewTrainingOnly.FocusedIndex)
  else Result:=0;
end;

procedure TViewMenu.StopSelectedRide(Sender:TObject);
begin
  if SessionUnderneath then AskRideFinish(FreeAtStop,Container,SessionRider,True,@ConfirmedFinish);
end;

procedure TViewMenu.ConfirmedFinish(Sender:TObject);
begin if SessionUnderneath then FinishRide end;

procedure TViewMenu.FinishRide;
begin
  if not SessionUnderneath then begin
    FEndRequested:=ViewPlay.SessionAlive or((ViewTrainingOnly<>nil)and ViewTrainingOnly.SessionAlive);Exit;
  end;
  FEndRequested:=False;
  FPendingTab:='result';Container.PopView;Container.View:=ViewMenu;
end;

function TViewMenu.AccountChangeError:String;
begin
  Result:=RideHistory.AccountChangeError((ViewPlay<>nil)and ViewPlay.SessionAlive);
  if Result<>''then Result:=UiText(Result);
end;

function TViewMenu.CanLaunchRide:Boolean;
begin
  if AccountChangePending then begin
    MessageOK(Application.MainWindow,UiText('Account change in progress. Please wait.'));
    Exit(False);
  end;
  Result:=ClientCanStartRide;
end;

function TViewMenu.RideUnderneath: Boolean;
var I:Integer;
begin
  Result := False;
  if (Container = nil) or not ViewPlay.SessionAlive then Exit;
  for I:=1 to Container.CurrentViewStackCount-1 do
    if Container.CurrentViewStack[I]=Self then
      Exit(Container.CurrentViewStack[I-1]=ViewPlay);
end;

procedure TViewMenu.ClickSchedule(Sender:TObject);
begin TogglePage(FSchedulePage,TSchedulePage);end;

procedure TViewMenu.ClickTraining(Sender: TObject);
begin
  TogglePage(FTrainingPage, TTrainingPage);
end;

procedure TViewMenu.ClickProfile(Sender: TObject);
begin
  if FProfilePage<>nil then OpenLocalRiderProfile(FProfilePage.ProfileIndex)
  else OpenLocalRiderProfile(0);
end;

procedure TViewMenu.ClickSettings(Sender:TObject);
begin
  if (FSettingsPage<>nil)and FSettingsPage.Exists then FSettingsPage.OpenSection(ssOverview)
  else TogglePage(FSettingsPage,TSettingsPage);
end;

procedure TViewMenu.ClickEvents(Sender: TObject);
begin
  TogglePage(FEventsPage, TEventsPage);
end;

procedure TViewMenu.ClickConnectors(Sender:TObject);
begin
  OpenLocalRiderProfile(0);
  FProfilePage.ShowConnections;
end;

procedure TViewMenu.ClickRouteLibrary(Sender:TObject);
begin TogglePage(FRouteLibraryPage,TRouteLibraryPage);end;
procedure TViewMenu.ClickRouteCreator(Sender:TObject);
begin TogglePage(FRouteCreatorPage,TRouteCreatorPage);end;

procedure TViewMenu.OpenCloudRoute(const FileName:String;AutoRide:Boolean);
begin
  SelectTravelMode(travelBicycle);Settings.ExploreBicycle:=False;
  ShowRoutesPage;FRoutesPage.OpenLibraryFile(FileName);
  { Keep the user's start request while an absent public route downloads. }
  FAutoRoute:=AutoRide and(IsReadyRouteReference(FileName)or FileExists(FRoutesPage.SelectedFitPath));
end;

function TViewMenu.SessionUnderneath:Boolean;
var I:Integer;
begin
  Result:=RideUnderneath;if Result or(Container=nil)or(ViewTrainingOnly=nil)then Exit;
  if not ViewTrainingOnly.SessionAlive then Exit;
  for I:=1 to Container.CurrentViewStackCount-1 do
    if Container.CurrentViewStack[I]=Self then Exit(Container.CurrentViewStack[I-1]=ViewTrainingOnly);
end;

procedure TViewMenu.HideEmbeddedPage;

  procedure HidePage(const APage: TMenuEmbeddedPage);
  begin
    if Assigned(APage) and APage.Exists then
    begin
      APage.PageHidden;
      APage.Exists := False;
    end;
  end;

begin
  FFocusAfterOpen:='';FRestoreAttempts:=0;
  if FKeyboard<>nil then FKeyboard.Clear;
  if FPageScroll<>nil then FPageScroll.Scroll:=0;
  FLastLayoutW:=-1;
  if FWorldModeBar<>nil then FWorldModeBar.Exists:=False;
  if FExplorePage<>nil then begin FExplorePage.HideMap;FExplorePage.Exists:=False end;
  if Assigned(FRoutesPage) and FRoutesPage.Exists then
  begin
    if FAutoRoute then FreeAndNil(FPendingWorkout);
    FAutoRoute:=False;
    FRoutesPage.PageHidden;
    FRoutesPage.Exists := False;
  end;
  HidePage(FStartPage);HidePage(FCatalogPage);HidePage(FHistoryPage);HidePage(FSchedulePage);
  if(FDreamPage<>nil)and FDreamPage.AutoStart then FreeAndNil(FPendingWorkout);
  HidePage(FDreamPage);
  if FGlobe<>nil then begin
    FGlobe.Exists:=False;FGlobe.SetActive(False);
  end;
  HidePage(FDevicesPage);
  HidePage(FBikeFitPage);
  HidePage(FEventsPage);
  HidePage(FTrainingPage);
  HidePage(FProfilePage);HidePage(FSettingsPage);
	HidePage(FRouteLibraryPage);
  HidePage(FRouteCreatorPage);
end;

procedure TViewMenu.TogglePage(var APage;AClass:TMenuEmbeddedPageClass);
var
  P: TMenuEmbeddedPage;
begin
  if FKeyboard<>nil then FKeyboard.Clear;
  P := TMenuEmbeddedPage(APage);
  if P = nil then
  begin
    P := AClass.Create(FreeAtStop);
    { У свежего контрола Exists=True по умолчанию — гасим ДО toggle-
      логики ниже, иначе первый клик попадает в ветку «свернуть». }
    P.Exists := False;
    FPageHost.InsertFront(P);
    TMenuEmbeddedPage(APage) := P;
  end;
  if P.Exists then Exit;
  HideEmbeddedPage;   { свернуть другую открытую страницу }
  P.Exists := True;
  P.PageShown;
  LayoutMenu;
end;

procedure TViewMenu.SelectTravelMode(Mode:TTravelMode);
begin
  Settings.TravelMode:=Mode;
  TravelChanged(nil);
end;
procedure TViewMenu.StartExploration(Lat,Lon:Double);
begin
  Settings.SetExploreStart(Lat,Lon);LaunchExplore(nil);
end;

procedure TViewMenu.ShowWorldMode;
begin
  FWorldModeBar.Exists:=True;
  FWorldTrack.Enabled:=Settings.TravelMode=travelBicycle;
  SelectMenuButton(FWorldTrack,(Settings.TravelMode=travelBicycle) and not Settings.ExploreBicycle);
  SelectMenuButton(FWorldExplore,not FWorldTrack.Enabled or Settings.ExploreBicycle);
end;
procedure TViewMenu.TravelChanged(Sender:TObject);
var InWorld,InFit:Boolean;
begin
  RefreshTravelTexts;
  InWorld:=((FRoutesPage<>nil)and FRoutesPage.Exists)or((FExplorePage<>nil)and FExplorePage.Exists);
  InFit:=(FBikeFitPage<>nil)and FBikeFitPage.Exists;
  if RideUnderneath then ViewPlay.ChangeTravelMode(Settings.TravelMode);
  if InWorld then begin HideEmbeddedPage;ClickRoutes(nil) end;
  if InFit then begin HideEmbeddedPage;ClickBikeFit(nil) end;
end;
procedure TViewMenu.WorldModeChanged(Sender:TObject);
begin
  Settings.ExploreBicycle:=TComponent(Sender).Tag=1;
  HideEmbeddedPage;ClickRoutes(nil);
end;
procedure TViewMenu.LaunchExplore(Sender:TObject);
begin
  if not CanLaunchRide or not Settings.ExploreStartSet then Exit;
  HideEmbeddedPage;
  ViewPlay.PrepareExploration(Settings.ExploreLat,Settings.ExploreLon,Settings.TravelMode);
  if RideUnderneath then begin
    ViewPlay.ResetRideToExploration;Container.PopView;
  end else Container.View:=ViewPlay;
end;

procedure TViewMenu.ClickRoutes(Sender: TObject);
begin
  if (Settings.TravelMode<>travelBicycle) or Settings.ExploreBicycle then begin
    HideEmbeddedPage;
    if FExplorePage=nil then begin
      FExplorePage:=TExplorePage.Create(FreeAtStop);FExplorePage.Border.Top:=48;
      FExplorePage.OnStart:=@LaunchExplore;FPageHost.InsertFront(FExplorePage);
    end;
    FExplorePage.Exists:=True;LayoutMenu;FExplorePage.ShowMap;ShowWorldMode;
    Exit;
  end;
  { Страница «Маршруты» — встроенная: показывается справа внутри
    главного меню, а не отдельным полноэкранным вью. }
  EnsureGlobe;
  if FRoutesPage = nil then
  begin
    FRoutesPage := TRoutesPage.Create(FreeAtStop);
    FRoutesPage.Globe := FGlobe;FRoutesPage.Border.Top:=48;
    { Кнопка «Ехать» на странице — запуск заезда по выбранному FIT. }
    FRoutesPage.OnLaunchRide := @LaunchSelectedRide;
    { Кнопка «Стоп» — полное завершение заезда (teardown play-сессии). }
    FRoutesPage.OnStopRide := @StopSelectedRide;
    { У свежего контрола Exists=True по умолчанию — гасим ДО toggle-
      логики ниже, иначе первый клик попадает в ветку «свернуть». }
    FRoutesPage.Exists := False;
    FPageHost.InsertFront(FRoutesPage);
  end;
  if FRoutesPage.Exists then
  begin
    Exit;
  end;
  HideEmbeddedPage;   { свернуть другую открытую страницу }
  FRoutesPage.Exists := True;
  if FGlobe<>nil then begin FGlobe.FullSize:=True;FGlobe.Anchor(hpLeft);FGlobe.Anchor(vpBottom);FGlobe.Exists:=True;FGlobe.SetActive(True);end;
  LayoutMenu;FRoutesPage.PageShown;ShowWorldMode;
end;

function TViewMenu.SelectedMapJsonUrl: String;
begin
  Result := '';
end;

function TViewMenu.SelectedFitPath: String;
begin
  Result := '';
  if Assigned(FRoutesPage) then Result := FRoutesPage.SelectedFitPath;
  if Result = '' then Result := Settings.GetSelectedRoutePath;
end;

procedure TViewMenu.ShowRoutesPage;
begin
  if (FRoutesPage = nil) or (not FRoutesPage.Exists) then
    ClickRoutes(nil);
end;

function TViewMenu.BikeFitPage: TBikeFitPage;
begin
  Result := FBikeFitPage;
end;

procedure TViewMenu.OpenTab(const AName: String);
var
  N: String;
begin
  N := LowerCase(Trim(AName));
  { PushView may be deferred while a play Update is processing events.
    FreeAtStop has already destroyed the previous page host. Open the tab
    only after Start has constructed the new controls. }
  if FPageHost = nil then
  begin
    FPendingTab := N;
    Exit;
  end;
  if (N='home')or(N='live')then begin ClickHome(nil);Exit;end;
  if N='catalog'then begin TogglePage(FCatalogPage,TCatalogPage);Exit end;
  if N='explore'then begin ClickRoutes(nil);Exit end;
  if N='controls'then begin ShowControls;Exit end;
  if (N='graphics')or(N='sound')or(N='storage')then begin
    TogglePage(FSettingsPage,TSettingsPage);
    if N='graphics'then FSettingsPage.OpenSection(ssGraphics,True)
    else if N='sound'then FSettingsPage.OpenSection(ssSound,True)
    else FSettingsPage.OpenSection(ssStorage,True);
    Exit;
  end;
  if N='participants'then begin ShowParticipants;Exit end;
  if N='modes'then begin ShowModes;Exit end;
  if N='room'then begin ClickRoom(nil);Exit end;
  if N='assistant'then begin ClickAssistant(nil);Exit end;
  if N='schedule' then begin ClickSchedule(nil);Exit;end;
  if N='history' then begin ClickHistory(nil);Exit;end;
  if N='result' then begin ClickHistory(nil);FHistoryPage.ShowResult;Exit;end;
  if N='rider' then begin OpenLocalRiderProfile(0);FProfilePage.ShowRider;Exit;end;
  if N='intervals' then begin ClickTraining(nil);FTrainingPage.ShowIntervals;Exit;end;
  if N='settings' then begin ClickSettings(nil);Exit;end;
  if N='route-library' then begin if(FRouteLibraryPage=nil)or(not FRouteLibraryPage.Exists)then ClickRouteLibrary(nil);Exit;end;
  if N='route-create' then begin if(FRouteCreatorPage=nil)or(not FRouteCreatorPage.Exists)then ClickRouteCreator(nil);Exit;end;
  if N='connectors' then begin ClickConnectors(nil);Exit;end;
  if (N='dream')or(N='dream-world')then begin
    if(FDreamPage=nil)or not FDreamPage.Exists then ClickDream(nil);Exit;end;
  if (N = 'routes')or(N='real-world') then
    ShowRoutesPage
  else
  if N = 'devices' then
  begin
    if (FDevicesPage = nil) or (not FDevicesPage.Exists) then
      ClickDevices(nil);
  end
  else
  if N = 'bikefit' then
  begin
    if (FBikeFitPage = nil) or (not FBikeFitPage.Exists) then
      ClickBikeFit(nil);
  end
  else
  if N = 'events' then
  begin
    if (FEventsPage = nil) or (not FEventsPage.Exists) then
      ClickEvents(nil);
  end
  else
  if N = 'training' then
  begin
    if (FTrainingPage = nil) or (not FTrainingPage.Exists) then
      ClickTraining(nil);
  end
  else
  if N = 'profile' then
  begin
    ClickProfile(nil);
  end
  else
    Logger.Warning('[Menu] OpenTab: неизвестная вкладка "' + AName + '"');
end;


procedure TViewMenu.ClickHome(Sender:TObject);
begin
  FContextTab:='';FViaSettings:=False;
  if SessionUnderneath then begin HideEmbeddedPage;LayoutMenu;Exit end;
  if(FStartPage<>nil)and FStartPage.Exists then begin
    FPageScroll.Scroll:=0;FStartPage.PageShown;
  end else TogglePage(FStartPage,TStartPage);
end;

procedure TViewMenu.ClickHistory(Sender:TObject);
begin TogglePage(FHistoryPage,THistoryPage);end;

procedure TViewMenu.ClickAssistant(Sender:TObject);
begin FKeyboard.Clear;ShowAssistant(Container) end;
procedure TViewMenu.LoadLastMap;
var Kind:TRideMapKind;MapId:String;
begin
  if not CanLaunchRide then Exit;
  LastRideMap(Kind,MapId);
  if Kind=rmkReal then begin OpenCloudRoute(MapId,True);Exit;end;
  ClickDream(nil);FDreamPage.SelectWorldId(MapId);
  FDreamPage.AutoStart:=True;
end;
procedure TViewMenu.QuickRide;
begin
  if (Settings.TravelMode<>travelBicycle) or Settings.ExploreBicycle then begin
    if Settings.ExploreStartSet then LaunchExplore(nil) else ShowRoutesPage;
    Exit;
  end;
  RideHistory.CancelResume;
  if (FQueuedWorkout<>nil)and(FAccountKey=RiderDataDir(0))then begin
    StartWorkout(FQueuedWorkout,FQueuedReference);Exit;
  end;
  FreeAndNil(FPendingWorkout);LoadLastMap;
end;
procedure TViewMenu.ResumeActivity(Activity:TJSONObject;ProfileIndex:Integer);
var World,Route:String;
begin
  if(ProfileIndex<0)or(ProfileIndex>=LocalRiderCount)then raise ERangeError.Create('Invalid rider');
  if not CanLaunchRide then Exit;
  if SessionUnderneath then Exit;
  if Activity=nil then Exit;
  World:=Activity.Get('world','');Route:=Activity.Get('route','');
  if(World='')and not FileExists(Route)then raise Exception.Create(UiText('File not found: ')+Route);
  RideHistoryForRider(ProfileIndex).RequestResume(Activity);FreeAndNil(FPendingWorkout);
  if World=TrainingOnlyWorld then begin
    if ViewTrainingOnly=nil then ViewTrainingOnly:=TViewTrainingOnly.Create(Application);
    ViewTrainingOnly.Prepare(nil,0);Container.View:=ViewTrainingOnly;Exit;
  end;
  if World<>''then RememberRideMap(rmkDream,World)else RememberRideMap(rmkReal,Route);
  try LoadLastMap;except RideHistoryForRider(ProfileIndex).CancelResume;raise;end;
end;
procedure TViewMenu.StartEditorWorkout(Plan:TWorkoutFile;ReferenceWatts:Double);
begin
  FreeAndNil(FLaunchEditorWorkout);FLaunchEditorWorkout:=Plan.Clone;
  FLaunchEditorReference:=ReferenceWatts;
end;
procedure TViewMenu.StartWorkout(Plan:TWorkoutFile;ReferenceWatts:Double;TrainingOnly:Boolean);
var CopyPlan:TWorkoutFile;
begin
  if Plan=nil then Exit;
  if Settings.TravelMode<>travelBicycle then SelectTravelMode(travelBicycle);
  CopyPlan:=Plan.Clone;FreeAndNil(FPendingWorkout);FPendingWorkout:=CopyPlan;
  FPendingReference:=ReferenceWatts;
  if TrainingOnly then begin
    if not CanLaunchRide then begin FreeAndNil(FPendingWorkout);Exit;end;
    if SessionUnderneath then begin
      ApplyPendingWorkout;
      if RideUnderneath then ViewPlay.TrainingFocusMode:=True;
      ReturnToRide;
    end else begin
      RideHistory.CancelResume;
      if ViewTrainingOnly=nil then ViewTrainingOnly:=TViewTrainingOnly.Create(Application);
      ViewTrainingOnly.Prepare(FPendingWorkout,ReferenceWatts);
      FreeAndNil(FPendingWorkout);Container.View:=ViewTrainingOnly;
    end;
    Exit;
  end;
  if(ReferenceWatts>0)and not RideMenuStatus.Fresh then
    ShowDevicePrompt
  else ContinueWorkoutLaunch;
end;
procedure TViewMenu.ApplyPendingWorkout;
begin
  if FPendingWorkout=nil then Exit;
  if Assigned(ViewTrainingOnly)and ViewTrainingOnly.SessionAlive then
    ViewTrainingOnly.StartWorkoutForAll(FPendingWorkout,FPendingReference)
  else if Assigned(ViewPlay)and ViewPlay.SessionAlive then
    ViewPlay.StartWorkoutForAll(FPendingWorkout,FPendingReference)
  else WorkoutPlayer.Start(FPendingWorkout,FPendingReference,FPendingReference>0,FPendingReference>0);
  RememberWorkout(FPendingWorkout.Url);
  RideHistory.SetWorkout(FPendingWorkout.Name,FPendingWorkout.Url);
  FreeAndNil(FPendingWorkout);
end;
procedure TViewMenu.ContinueWorkoutLaunch;
begin
  if SessionUnderneath then begin ApplyPendingWorkout;ReturnToRide;end
  else LoadLastMap;
end;
procedure TViewMenu.RepeatWorkout;
var W:TWorkoutFile;
begin
  W:=TWorkoutFile.Create;
  try
    if W.LoadFromUrl(UserPreference('last_workout'))then StartWorkout(W,EffectiveRiderProfile.FtpW)
    else OpenTab('training');
  finally W.Free;end;
end;
procedure TViewMenu.RepeatActivity(Activity:TJSONObject);
var Plan:TWorkoutFile;World,Route,Url:String;Timer,Timed:Boolean;
    Reference:Double;Issue:TMenuSheet;
  procedure Missing(const Heading,Detail:String);
  begin
    Issue:=TMenuSheet.Create(FreeAtStop);
    Issue.AddText(UiText(Detail));
    Issue.Open(Container,UiText(Heading));
  end;
begin
  if (Activity=nil)or SessionUnderneath or not CanLaunchRide then Exit;
  World:=Activity.Get('world','');
  Timer:=World=TrainingOnlyWorld;
  Route:=Activity.Get('route','');
  Url:=Activity.Get('workout_url','');
  if not Timer then begin
    if World<>''then begin
      if not FileExists(MenuRoutePath(rmkDream,World))then begin
        Missing('Route unavailable','This world is no longer installed. Choose another route.');Exit;
      end;
    end else if not FileExists(MenuRoutePath(rmkReal,Route))then begin
      Missing('Route unavailable','The original route file is missing. Import it again or choose another route.');Exit;
    end;
  end;
  Plan:=nil;
  try
    if Timer or (Url<>'')then begin
      Plan:=TWorkoutFile.Create;
      if (Url='')or not Plan.LoadFromUrl(Url)then begin
        Missing('Workout unavailable','The original workout file is missing. Select a plan from Workouts.');Exit;
      end;
    end;
    { Replaying an activity must not silently use the last world or the plan
      currently selected for Quick ride. Timed intervals stay timed. }
    Timed:=Activity.Get('workout_timed',Timer and not Activity.Get('has_power',False));
    if Timed then Reference:=0 else Reference:=Max(0,EffectiveRiderProfile.FtpW);
    if not Timer then begin
      if World<>''then RememberRideMap(rmkDream,World)
      else RememberRideMap(rmkReal,Route);
    end;
    RideHistory.CancelResume;
    if Settings.TravelMode<>travelBicycle then SelectTravelMode(travelBicycle);
    Settings.ExploreBicycle:=False;
    if Plan<>nil then StartWorkout(Plan,Reference,Timer)
    else begin FreeAndNil(FPendingWorkout);LoadLastMap end;
  finally FreeAndNil(Plan) end;
end;
procedure TViewMenu.AcceptFile(const FileName:String);
begin
  if not(SameText(ExtractFileExt(FileName),'.fit')or SameText(ExtractFileExt(FileName),'.gpx')or SameText(ExtractFileExt(FileName),'.zwo'))then Exit;
  FPendingImport:=FileName;
  if Container.PendingFrontView<>Self then
    if ViewPlay.SessionAlive then ViewPlay.OpenMenu
    else if(ViewTrainingOnly<>nil)and ViewTrainingOnly.SessionAlive then ViewTrainingOnly.OpenMenu
    else Container.View:=Self;
end;
procedure TViewMenu.ShowDevicePrompt;
begin
  CloseDevicePrompt;FWaitingPower:=True;FWaitingOwner:=RiderDataDir(0);
  FKeyboard.Clear;
  FLaunchPane:=TCastleRectangleControl.Create(FreeAtStop);FLaunchPane.FullSize:=True;
  FLaunchPane.Color:=MenuBackground;InsertFront(FLaunchPane);
  FLaunchTitle:=NewText(FLaunchPane,UiText('Choose your trainer and start pedaling'),23,True);
  FLaunchTitle.CustomFont:=MenuHeading;
  FLaunchHint:=NewText(FLaunchPane,UiText('The workout starts as soon as power is received.'),15);
  FLaunchHint.Color:=MenuMuted;
  FLaunchDevices:=TDevicesPage.Create(FLaunchPane);FLaunchDevices.BeforeLaunch:=True;
  FLaunchDevices.FullSize:=False;
  FLaunchPane.InsertFront(FLaunchDevices);
  FLaunchBack:=NewButton(FLaunchPane,'CancelWorkoutLaunch',UiText('Back'),@CancelLaunch,mbWhite);
  FLaunchTimed:=NewButton(FLaunchPane,'StartWithoutPower',UiText('Start timed intervals'),@StartTimed,mbPrimary);
  LayoutDevicePrompt;FLaunchDevices.PageShown;
end;

procedure TViewMenu.LayoutDevicePrompt;
var Side,W,Y,BW:Single;Short:Boolean;
begin
  if FLaunchTimed=nil then Exit;
  Side:=Max(12,Max(EffectiveWidth*0.044,(EffectiveWidth-1250)*0.5));
  W:=Max(140,EffectiveWidth-2*Side);
  Short:=EffectiveHeight<460;
  FLaunchTitle.FontSize:=IfThen(Short,16,IfThen(W<600,19,25));
  FLaunchTitle.MaxWidth:=W;Y:=IfThen(Short,6,16);AtTop(FLaunchTitle,Side,Y);
  Y:=Y+FLaunchTitle.EffectiveHeight+6;
  FLaunchHint.Exists:=not Short;FLaunchHint.MaxWidth:=W;AtTop(FLaunchHint,Side,Y);
  if not Short then Y:=Y+FLaunchHint.EffectiveHeight+6;
  Place(FLaunchDevices,Side,Y,W,EffectiveHeight-Y-IfThen(Short,56,70));
  BW:=Min(135,W*0.3);
  Y:=EffectiveHeight-IfThen(Short,51,61);
  Place(FLaunchBack,Side,Y,BW,44);
  Place(FLaunchTimed,Side+W-Min(W-BW-10,286),Y,Min(W-BW-10,286),44);
  FitButton(FLaunchTimed,UiText('Start timed intervals'));
end;

procedure TViewMenu.CloseDevicePrompt;
var Old:TCastleRectangleControl;
begin
  FWaitingPower:=False;FWaitingOwner:='';
  FLaunchTitle:=nil;FLaunchHint:=nil;FLaunchBack:=nil;FLaunchTimed:=nil;
  if FLaunchDevices<>nil then FLaunchDevices.PageHidden;
  FLaunchDevices:=nil;Old:=FLaunchPane;FLaunchPane:=nil;
  if Old<>nil then begin Old.Exists:=False;RemoveControl(Old);ApplicationProperties.FreeDelayed(Old);end;
end;
procedure TViewMenu.CancelLaunch(Sender:TObject);
begin CloseDevicePrompt;FreeAndNil(FPendingWorkout);end;
procedure TViewMenu.StartTimed(Sender:TObject);
begin
  if FWaitingOwner<>RiderDataDir(0)then begin CancelLaunch(nil);Exit end;
  CloseDevicePrompt;FPendingReference:=0;ContinueWorkoutLaunch;
end;



procedure TViewMenu.Update(const SecondsPassed: Single;
  var HandleInput: Boolean);
const
  POLL_INTERVAL_SEC = 1.0;
var ImportPath:String;
begin
  inherited;
  if not Active or (FPageScroll=nil) then Exit;
  if (FKeyboard<>nil)and(FRestoreAttempts>0)and(FFocusAfterOpen<>'')then begin
    FKeyboard.FocusNamed(Self,FFocusAfterOpen);
    Dec(FRestoreAttempts);
    if FKeyboard.SelectedName=FFocusAfterOpen then FRestoreAttempts:=0;
  end;
  if FEndRequested then begin FinishRide;Exit;end;
  if FLaunchEditorWorkout<>nil then begin
    StartWorkout(FLaunchEditorWorkout,FLaunchEditorReference);
    FreeAndNil(FLaunchEditorWorkout);Exit;
  end;
  if FAutoRoute and(FRoutesPage<>nil)and FRoutesPage.Exists and FRoutesPage.ReadyToRide then begin
    FAutoRoute:=False;LaunchSelectedRide(nil);Exit;
  end;

  { Диагностический автозапуск «Свободной езды»: переключение вью
    отложено из Start сюда — SetView в lifecycle-методе вью запрещён. }
  if GFreeRideCliPending then
  begin
    GFreeRideCliPending := False;
    if GFreeRideCliFit <> '' then
      ViewPlay.CurrentFitPath := GFreeRideCliFit
    else
      ViewPlay.CurrentFitPath := SelectedFitPath;
    HideEmbeddedPage;
    Container.View := ViewPlay;
    Exit;
  end;


  ApplyUserInterfaceScale(Container);
  if not Active or (FPageScroll=nil) then Exit;
  if (EffectiveWidth <> FLastLayoutW) or
     (EffectiveHeight <> FLastLayoutH) or
     (Abs(FPageScroll.ScrollArea.Width-Max(1,EffectiveWidth-FPageScroll.Border.TotalWidth))>0.1) or
    ((FStartPage<>nil)and FStartPage.Exists and(Abs(FStartPage.RequiredHeight-FLastRequired)>0.1)) then
    LayoutMenu;

  { Прокручиваем очередь TThread.Queue. Без этого queued-вызовы
    (например, FlushPendingConnectionChanged в DeviceManager) копятся
    пока юзер сидит в меню, и реальные обработчики (auto-assign
    sim-сенсоров и т.д.) не отрабатывают до входа в FreeRide. }
  CheckSynchronize(0);
  if not Active or (FPageScroll=nil) then Exit;
  if FPendingImport<>'' then begin
    ImportPath:=FPendingImport;FPendingImport:='';
    if SameText(ExtractFileExt(ImportPath),'.zwo') then begin
      ClickTraining(nil);FTrainingPage.ImportFile(ImportPath);
    end else begin
      Settings.ExploreBicycle:=False;
      if Settings.TravelMode<>travelBicycle then SelectTravelMode(travelBicycle);
      ShowRoutesPage;FRoutesPage.ImportFile(ImportPath);
    end;
  end;
  if FWaitingPower and(FWaitingOwner<>RiderDataDir(0))then begin CancelLaunch(nil);Exit end;
  if FWaitingPower and RideMenuStatus.Fresh then begin
      CloseDevicePrompt;ContinueWorkoutLaunch;Exit;
    end;


  FProfilePollAccum := FProfilePollAccum + SecondsPassed;
  if FProfilePollAccum >= POLL_INTERVAL_SEC then
  begin
    FProfilePollAccum := 0;
    if FAccountKey<>RiderDataDir(0)then begin
      FAccountKey:=RiderDataDir(0);ClearWorkoutChoice;
      if Assigned(FStartPage)and FStartPage.Exists then FStartPage.PageShown;
    end;
    FShell.Refresh;
  end;
end;

procedure TViewMenu.LanguageChanged(Sender:TObject);
begin
  if not Assigned(FShell)then Exit;
  if Assigned(FStartPage)and FStartPage.Exists then FStartPage.PageShown;
  LayoutMenu;
end;

procedure TViewMenu.AccountMenu;
var D:TMenuSheet;
begin
  D:=TMenuSheet.Create(FreeAtStop);
  if not VeloSite.IsAuthorized then D.AddAction('SignIn',UiText('Sign in'),@ClickAccountMenu,mbPrimary,0);
  D.AddAction('OpenProfile',UiText('Profile'),@ClickAccountMenu,mbWhite,1);
  D.AddAction('RiderDetails',UiText('Rider parameters'),@ClickAccountMenu,mbWhite,2);
  D.AddAction('LocalRiderBike1',UiText('Rider and bicycle'),@ClickAccountMenu,mbWhite,3);
  D.AddAction('OpenServices',UiText('Connections'),@ClickAccountMenu,mbWhite,4);
  D.AddAction('OpenParticipants',UiText('Participants'),@ClickAccountMenu,mbWhite,5);
  D.AddAction('RoomFromAccount',UiText('Ride with a friend'),@ClickAccountMenu,mbWhite,6);
  if not MenuLayout(EffectiveWidth,EffectiveHeight,False,False).Footer then begin
    D.AddAction('MenuHelp',UiText('Assistant'),@ClickAccountMenu,mbWhite,7);
    D.AddAction('VersionInfo',ClientVersion,@ClickAccountMenu,mbGhost,8);
    if GameFullScreenAvailable then D.AddAction('DisplayMode',UiText('Full screen'),@ClickAccountMenu,mbGhost,9);
    if ApplicationProperties.ShowUserInterfaceToQuit then D.AddAction('CloseApp',UiText('Quit'),@ClickAccountMenu,mbGhost,10);
  end;
  D.Open(Container,LocalRider(0).DisplayName);
end;

procedure TViewMenu.ClickAccountMenu(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  case K of
    0:OpenLocalRiderLogin(0);
    1:OpenLocalRiderProfile(0);
    2:OpenTab('rider');
    3:OpenRiderBike(0);
    4:ClickConnectors(nil);
    5:ShowParticipants;
    6:ClickRoom(nil);
    7:ClickAssistant(nil);
    8:ClickVersion(nil);
    9:ClickWindowMode(nil);
    10:ClickQuit(nil);
  end;
end;

procedure TViewMenu.ShowModes;
var M:TTravelMode;D:TMenuSheet;B:TMenuButton;
begin
  D:=TMenuSheet.Create(FreeAtStop);
  for M:=Low(TTravelMode)to High(TTravelMode)do if TravelAvailable(M)then begin
    B:=D.AddAction('Mode_'+TravelIds[M],UiText(TravelTitles[M]),@ClickMode,mbWhite,Ord(M));
    if M=Settings.TravelMode then B.Style:=mbPrimary;
  end;
  D.AddText(UiText('Use a bicycle for a track or workout. Walk and fly in free exploration.'));
  D.Open(Container,UiText('Travel mode'));
end;

procedure TViewMenu.ClickMode(Sender:TObject);
var M:TTravelMode;
begin
  M:=TTravelMode(TComponent(Sender).Tag);
  TMenuSheet(TComponent(Sender).Owner).Dismiss;
  if M<>travelBicycle then ClearWorkoutChoice;
  if M=travelBicycle then Settings.ExploreBicycle:=False;
  SelectTravelMode(M);
  if(FStartPage<>nil)and FStartPage.Exists then FStartPage.PageShown;
end;

procedure TViewMenu.ShowParticipants;
var D:TMenuSheet;I:Integer;S:String;B:TMenuButton;
begin
  D:=TMenuSheet.Create(FreeAtStop);
  D.AddText(UiText('On this device')+UiSeparator+IntToStr(LocalRiderCount),True);
  if LocalRidersEditable then begin
    B:=D.AddAction('LocalRidersIncrease',UiText('Add rider'),@ClickRiders,mbPrimary,1);
    B.Enabled:=LocalRiderCount<MaxLocalRiders;
    if LocalRiderCount>1 then
      D.AddAction('LocalRidersDecrease',UiText('Remove last rider'),@ClickRiders,mbWhite,-1);
  end else D.AddText(UiText('The number of riders can be changed after the ride.'));
  if not SessionUnderneath or RideUnderneath then
    D.AddAction('InviteFriend',UiText('Ride with a friend'),@ClickRiderAction,mbWhite,99);
  for I:=0 to LocalRiderCount-1 do begin
    S:=IntToStr(I+1);
    D.AddText(S+UiSeparator+LocalRider(I).DisplayName+UiGroupSeparator+DeviceCaption(RideMenuStatus(I),True),True);
    D.AddAction('LocalRiderProfile'+S,UiText('Profile'),@ClickRiderAction,mbWhite,I);
    D.AddAction('LocalRiderBike'+S,UiText('Rider and bicycle'),@ClickRiderAction,mbWhite,10+I);
    if not RiderApi(I).IsAuthorized and LocalRidersEditable then
      D.AddAction('LocalRiderSignIn'+S,UiText('Sign in'),@ClickRiderAction,mbWhite,20+I);
  end;
  D.Open(Container,UiText('Participants'));
end;

procedure TViewMenu.ClickRiders(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  if not LocalRidersEditable then Exit;
  SetLocalRiderCount(EnsureRange(LocalRiderCount+K,1,MaxLocalRiders));
  LocalRidersChanged;ShowParticipants;
end;

procedure TViewMenu.ClickRiderAction(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  case K of
    0..7:OpenLocalRiderProfile(K);
    10..17:OpenRiderBike(K-10);
    20..27:OpenLocalRiderLogin(K-20);
    99:ClickRoom(nil);
  end;
end;

procedure TViewMenu.QueueWorkout(Plan:TWorkoutFile;ReferenceWatts:Double);
var CopyPlan:TWorkoutFile;
begin
  if (Plan=nil)or SessionUnderneath then Exit;
  CopyPlan:=Plan.Clone;
  ClearWorkoutChoice;FQueuedWorkout:=CopyPlan;
  FQueuedReference:=ReferenceWatts;FAccountKey:=RiderDataDir(0);
  if Settings.TravelMode<>travelBicycle then SelectTravelMode(travelBicycle);
  Settings.ExploreBicycle:=False;
  ClickHome(nil);
end;

procedure TViewMenu.ClearWorkoutChoice;
begin FreeAndNil(FQueuedWorkout);FQueuedReference:=0 end;

function TViewMenu.PlannedWorkout:String;
begin
  if FQueuedWorkout=nil then Exit(UiText('No plan'));
  Result:=UiText(FQueuedWorkout.Name);
end;

procedure TViewMenu.ShowWorkoutChoice;
var D:TMenuSheet;
begin
  if FQueuedWorkout=nil then begin ClickTraining(nil);Exit end;
  D:=TMenuSheet.Create(FreeAtStop);
  D.AddText(UiText(FQueuedWorkout.Name),True);
  if FQueuedReference>0 then D.AddText(Format(UiText('Base: %d W'),[Round(FQueuedReference)]))
  else D.AddText(UiText('Timed intervals'));
  D.AddAction('SelectOtherPlan',UiText('Choose another workout'),@ClickQueue,mbPrimary,1);
  D.AddAction('OpenTimer',UiText('Start timer without 3D'),@ClickQueue,mbWhite,2);
  D.AddAction('ClearPlan',UiText('Ride without a plan'),@ClickQueue,mbWhite,0);
  D.Open(Container,UiText('Workout'));
end;

procedure TViewMenu.ClickQueue(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  case K of
    0:begin ClearWorkoutChoice;ClickHome(nil) end;
    1:ClickTraining(nil);
    2:if FAccountKey=RiderDataDir(0)then StartWorkout(FQueuedWorkout,FQueuedReference,True);
  end;
end;
end.

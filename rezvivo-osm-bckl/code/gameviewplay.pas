unit GameViewPlay;

{ The view owns the ride and schedules its visual update. GameRideRenderer
  prepares the passes consumed by the child viewport on the GL thread. }

interface

uses GameRideRenderer, GameBrakeBatteries, GameWheelContacts, GameVehicleShadows, Osm3dWheelProfile, CastleEffectSharing, Classes,fpjson,GameRideMap,GameRidePanel,GameRiderBadge,GameTravel,Osm3dGeoMath,RiderGroundTurn,GameRoadGuidance,GameRouteReturn,Osm3dTravelRoads,Osm3dVergeObjects,
  CastleComponentSerialize, CastleUIControls, CastleControls,
  CastleKeysMouse, CastleViewport, CastleScene, CastleVectors, CastleCameras,
  CastleTransform, CastleInputs, CastleThirdPersonNavigation, CastleDebugTransform,
  CastleSceneCore, CastleColors, CastleShapes, X3DNodes, X3DFields,
  CastleQuaternions, CastleApplicationProperties, CastleRenderPrimitives,
  GameWorkoutHud, GameWorkoutGates, GameWorkoutGateRoad, GameTrainingFocus,GameTrainingWindow,GameFocusLayout,GameUiNavigation,GameEnemy, GamePhysicalAgent, GameWaterRide, GameBotAgent, GameLocalBots, GameLocalBotProfile, GameWorld, GameLoopbackSession,
  GamePhysicsCommon, GameAgentControllers, GameAgentNetwork, GameMotionTrace, GameAmbientPeople, GameVehicleTraffic, GameVehicleAudioState, Osm3dVehicleData,
  TrainerData, GameRideClient, BikeParametric, GameBikeAvatar, RiderTripo,
  CastleTimeUtils,
  GameRemoteRiders, GameBLEHud, GameCameraControl, PBRTextureUnit,
  GameCinematicCamera, GameCameraWarmup, GameRidePreparation, GameRidePreparationPanel, CastleShaderPreparation, CharacterGpuProgramPreparation, Osm3dCameraPrefetch, GameCameraTracking, GameCameraEncounters, GameCameraDetails, GameCameraRiderClearance, GameTunnelCamera, GameFreeCamera, GameWalkingCamera, GameScreenFX, GameTrip, GameSimClock, GameSimReplay, GameSimCameraTrack,
  GameOsmStreaming, FitFile, GpxFile, GameRideStart, GamePath,
  Osm3dRoadMaterial, Osm3dStudioSettings, Osm3dWorldVisibility, GameTouchControls, GameSceneQualityPanel,
  GameRiderPoseControl, GameLocalRiderRuntime, GameLocalRiderCamera, WorkoutFile, VeloSiteAPI,
  FreezeDiagLog, Osm3dRiderShadow, GameRideMetricsHud, Osm3dDreamWorld, GameDreamWorldScene;

type
  { ── Rider card widget: two-line display for one rider ── }
  TRiderCard = class(TCastleUserInterface)
  public
    Bg: TCastleRectangleControl;
    LblTop: TCastleLabel;     { name + distance on route }
    LblBottom: TCastleLabel;  { speed, power, cadence, hr }
    Badge:TRiderBadge;
    ZoneBack:TCastleRectangleControl;
    ZoneLabel:TCastleLabel;
    RouteDist: Single;        { absolute distance on route, for sorting }
    IsSelf: Boolean;
    constructor Create(AOwner: TComponent); override;
    procedure SetCardWidth(const Value:Single);
    procedure SetData(const AName: string; ARouteDist, ASpeed: Single;
      APower, ACadence, AHR: Integer; ASelf: Boolean);
    procedure SetAppearance(const Color:TVector4;Sex:Integer;Bot:Boolean;Zone,ZoneCount:Integer);
    procedure SetLocalPalette(ProfileIndex:Integer);
  end;

  { Кольцо режимов камеры, переключаемое клавишей C:
      pcmCinematic   — авто-режим (трансляционная камера);
      pcmThirdPerson — ручной вид от третьего лица (следование за аватаром);
      pcmFree        — свободная облётная камера (WASD+EQ / стрелки / мышь). }
  TPlayCameraMode = (pcmCinematic, pcmThirdPerson, pcmFree);

  TViewPlay = class(TCastleView)
  published
    LabelFps: TCastleLabel;
    LabelSpeed: TCastleLabel;
    LabelPower: TCastleLabel;
    LabelWork: TCastleLabel;
    LabelWorkTSS: TCastleLabel;
    LabelCorr: TCastleLabel;
    LabelCadence: TCastleLabel;
    LabelHeart: TCastleLabel;
    LabelSlope: TCastleLabel;
    LabelTransmission:TCastleLabel;
    LabelPitch: TCastleLabel;
    LabelInfo: TCastleLabel;
    MainViewport: TCastleViewport;
    ThirdPersonNavigation: TCastleThirdPersonNavigation;
    SceneAvatar, SceneLevel, SceneRoadBarrier: TCastleScene;
    AvatarTransform: TCastleTransform;
    AvatarRigidBody: TCastleRigidBody;
    CheckboxAimAvatar: TCastleCheckbox;
    CheckboxImmediatelyFixBlockedCamera: TCastleCheckbox;
    SliderAirRotationControl: TCastleFloatSlider;
    SliderAirMovementControl: TCastleFloatSlider;
    SliderPower: TCastleFloatSlider;
    VerticalGroup1: TCastleVerticalGroup;
    ButtonChangeTransformationAuto,
    ButtonChangeTransformationDirect,
    ButtonChangeTransformationVelocity,
    ButtonChangeTransformationForce: TCastleButton;
  private
    Enemies: TEnemyList;

    FTravelMode:TTravelMode;
    FFreeExplore,FPointExplore:Boolean;
    FExploreStart:TLatLon;
    FExploreLoadHint:string;
    FExploreLoadHintTick:QWord;
    FKeyboardPower:Single;
    FKeyboardPowerSelected,FKeyboardPowerActive:Boolean;
    FExploreHint:TCastleLabel;
    FTouchControls:TTravelTouchControls;
    FExploreInputOverride:Boolean;
    FExploreSteer,FExplorePowerAxis,FExploreWalkAxis:Single;
    FHardwareSteer: Single;
    FHardwareSteering: Boolean;
    FManualSteerIntent,FSteeringIntentHold:Single;
    FWalkHold:THeldMovement;
    FRoadGuidance:TRoadGuidance;
    FRouteReturn:TRouteReturnGuide;
    FRouteExcursion,FLeftRouteCorridor,FCancelWarmup:Boolean;
    FSignalRefresh:Single;
    FRoadRefresh,FExplicitTurnTime,FExcursionTime,FReturnDwell:Single;
    FLastManualTurn:Integer;
    procedure CancelWarmup(Sender:TObject);
    procedure LeaveRoute;
    procedure ResumeRoute;
    procedure SyncRestoredTravel;
    function GuideTravel(Dt,Steer:Single;Turn:Integer):Single;
    procedure UpdateRouteReturn(Dt:Single);
    procedure ClickTouchCamera(Sender:TObject);
    procedure ConfigureTravel;
    procedure UpdateTravelInput(Dt:Single;AllowInput:Boolean);
  private
    FLocalRiders:array of TLocalRiderRuntime;
    FLocalCamera:TLocalRiderCamera;
    FLocalCameraAgents:array of TPhysicalAgent;
    FLocalRiderPositions:array of TVector3;
    FCameraLocalIndex:Integer;
    FOfflineWorld: TGameWorld;
    FOfflineAvatar: TPhysicalAgent;
    FOfflineController: TPlayerAgentController;

    FLoopbackSession: TGameLoopbackSession;

    FActiveAvatarAgent: TPhysicalAgent;
    FActivePlayerController: TPlayerAgentController;

    { LOD-based bike instance for the local avatar }
    FBikeInstance: TBikeInstance;
    { Боты, переведённые на ОБЩИЙ пайплайн TBikeInstance (тот же, что у
      аватара и гостей): экземплярам нужен покадровый AnimateFrame, иначе
      Tripo-райдер остаётся в T-позе и не сидит на седле. Список хранит
      ссылки; сами экземпляры следуют жизненному циклу FBikeInstance
      (сцены owned by FreeAtStop). }
    FShadowAtlas: TRiderShadowAtlas;
    FAtlasWorldShadows: Boolean;
    FShadowTestBikes: TList; { local diagnostic objects, never sent to relay }
    FShadowTestRoots: TCastleTransformList;
    FShadowTestZones: Boolean;
    FLocalBots: TLocalBots;
    FAmbientPeople: TAmbientPeople;
    FVehicleTraffic:TVehicleTraffic;
    FCameraWarmup:TCameraWarmup;
    FPrograms:TRidePreparation;
    function CanPrepareRide:Boolean;
    function RenderSources:TRideSceneSources;
    procedure GatherReflectionActors(Sender:TObject);
    procedure InvalidateShaderLibrary(const Reason:string);
    function LocalRiderResourcesReady:Boolean;
    procedure LocalWarmContextClose(Sender:TObject);
    function LocalBotsParticipate:Boolean;
  private
    FPreparationPanel: TRidePreparationPanel;
    FBotBikes: TList; { aliases owned by FLocalBots }
    { Параллельный FBotBikes список агентов ботов (тот же порядок, тот же
      жизненный цикл) — нужен для shadow-LOD: State.ShadowPlaneWanted. }
    FBotAgents: TList;
    { Параллельный FBotBikes список TRiderPoseManager (owned): та же
      авто-смена поз, что у аватара. UpdateBotPoseManagers гоняет только
      ботов ближе 100 м и в зоне видимости камеры. }
    FBotPoseManagers: TList;
    FPoseManager: TRiderPoseManager;   { automatic rider-pose selection from telemetry }

    { Extracted managers }
    FRemoteRiders: TRemoteRidersManager; { borrowed active receiver }
    FPrimaryPublisher: TRemoteRidersManager; { owned publisher for participant 0 }
    { perf-тумблеры для раздельных MCP-замеров стоимости компонентов
      (perf.set); True по умолчанию — поведение игры не меняется }
    FPerfAnim: Boolean;     { False — пропускать AnimateFrame аватара/ботов/remote }
    FPerfRiders: Boolean;   { False — скрыть Tripo-райдеров (людей, не байки) }
    FPerfTerrain: Boolean;  { False — скрыть землю (streaming map / SceneLevel) }
    FPerfShadows: Boolean;  { False — отключить тени всех райдеров }
    FBLEHud: TBLEHudUpdater;
    FRideMetricsHud: TRideMetricsHud;
    FWorkoutHud: TWorkoutHud;
    FFocusPanel:TTrainingFocusPanel;
    FFocusButton:TCastleButton;
    FFocusMode:Boolean;
    FKeyboard:TUiKeyboardNavigation;
    procedure ClickTrainingFocus(Sender:TObject);
    procedure SetTrainingFocus(Value:Boolean);
  private
    FWorkoutGates: TWorkoutGates;
    FBrakeBatteries: TBrakeBatteries;
    FAudioSampleTimer: Single;
    FCamera: TCameraController;

    { Cinematic camera system }
    FCinematicCam: TCinematicCamera;
    FScreenFX: TScreenFX;   { optional scene effects; B bypasses all passes }
    FNearbyBuf: array[0..15] of TCameraRider;
    FNearbyBufCount: Integer;

    { Free-fly camera (третий слот в кольце режимов клавиши C).
      WASD+EQ — полёт, стрелки/перетаскивание ЛКМ — поворот, колесо — наезд. }
    FFreeCam: TFreeCameraController;
    FWalkingCam: TWalkingCamera;
    FCameraMode: TPlayCameraMode;
    FCameraDragging: Boolean;
    FCameraDragButton: TCastleMouseButton;

    { MCP direct chase camera: fixed rear (or offset) view at given distance.
      Overrides cinematic/thirdperson/free while active — each frame places
      MainViewport.Camera behind the avatar along -forward. }
    FChaseCamActive: Boolean;
    FChaseTracking:TCameraTrackingState;
    FPeopleLens:TPeopleLensState;
    FTunnelCameraRoads:TTunnelPassages;
    FChaseDist: Single;       { metres behind rider, negative in front }
    FChaseHeight: Single;     { meters above rider origin }
    FChaseSide: Single;       { meters lateral (+ = rider's right) }
    FChaseAimHeight: Single;  { look-at height on rider }

    { MCP: stationary lean L/R + bar steer (no FIT play / path needed). }
    FLeanTestActive: Boolean;
    FLeanTestPhase: Single;
    FLeanTestPeriodS: Single;
    FLeanTestLeanAmpDeg: Single;
    FLeanTestSteerAmpDeg: Single;
    FLeanTestLastLean: Single;
    FLeanTestLastSteer: Single;

    { PBR road model }

    { Стриминговая карта Osm3d. Заменяет генеренную землю: когда
      назначена кастомная карта, террейн/дорога не запекаются —
      мир стримится вокруг велосипедиста. nil = дефолтная карта. }
    FOsmStreaming: TGameOsmStreaming;

    { Снап маршрута на дорожную сеть OSM завершается асинхронно.
      Когда готов и велосипедист ещё не уехал — путь один раз
      перестраивается на снапнутый трек. Флаг гасит повторную попытку. }
    FOsmSnapApplied: Boolean;
    { Защёлка: один раз после готовности снапа прикрепить OSM-ширины к
      пути и скормить профиль ширины менеджеру полос. Независима от
      свопа позиций (SNAP_SWAP_ENABLED). }
    FOsmWidthsApplied: Boolean;

    { Холд старта заезда на время подготовки маршрута (прогрев тайлов +
      снап), запущенной в ApplyCustomTerrainScene. Пока True — каждый
      кадр гасим AutoMove (иначе BLE/симуляция/клавиша P тронут райдера
      раньше, чем тайлы впереди смонтируются, и он поедет по пустоте).
      Снимается, когда FOsmStreaming.RoutePrepDone И смонтирована земля
      под стартовой точкой (RouteStartGroundY); на снятии райдер встаёт на
      смонтированную землю (InitializeAtStart), оверлей получает
      NotifyRiderPlaced. Экран ожидания — WarmupOverlay карты, он уже
      во вьюпорте. }
    FOsmPrepHold: Boolean;
    { Троттлинг лог-строк ожидания (раз в ~5 с) + флажок «симуляция
      хотела AutoMove, вернуть после снятия холда». }
    FOsmPrepHoldLogTick: QWord;
    FBuildingPushLogTick: QWord; { BUILDING_OBSTACLE rider push log throttle }
    FOsmPrepResumeAutoMove: Boolean;
    { Timer for missing ground AFTER start scene loading. Assembly/mounting
      does not consume this budget. High(QWord) = error already reported;
      placement remains held until a valid ground sample arrives. }
    FOsmPrepGroundSince: QWord;
    { Одноразовый подъём оверлея прогрева на верх UI на первом кадре
      холда: FX-панель тогглов создаётся в Start ПОЗЖЕ пересадки
      оверлея во вью (RaiseWarmupToFront) и иначе рисуется поверх
      списка этапов. False — поднять ещё раз при первом Update холда. }
    FOsmPrepRaised: Boolean;
    { Одноразовая диагностика ПОСЛЕ снятия холда: ~8 с раз в секунду
      пишем AutoMove (контроллер и State), мощность, скорость, позицию
      и число точек пути. Если райдер «крутит педали на месте» — по этим
      строкам сразу видно, какое звено не пускает (флаг/мощность/путь). }
    FOsmPrepDiagUntil: QWord;
    FOsmPrepDiagTick:  QWord;

    { Road texture cycling }

    { Lane management — shared by all riders }
    FLaneManager: TLaneManager;
    FLocalLaneHandle: TLaneRiderHandle;

    { PBR terrain texture processor }
    FTerrainPBR: TPBRTextureProcessor;

    { Terrain texture cycling }
    FTerrainTextureFolders: TStringList;
    FTerrainTextureIndex: Integer;
    FTerrainProcessors: array of TPBRTextureProcessor;
    FTerrainTexSets: array of TPBRTextureSet;
    FTerrainSizeX, FTerrainSizeZ: Single;

    { Rider list display in VerticalGroup1 }
    FRiderScroll: TRidePanelScroll;
    FHasOtherRiders: Boolean;
    FAdminLayoutValid, FAdminLayoutShown: Boolean;
    FAdminLayoutHeight,FAdminLayoutWidth,FAdminLayoutScale,FAdminSceneHeight,FAdminHudBottom: Single;
    FRiderListCount:Integer;
    FRiderInner: TCastleVerticalGroup;
    FRiderCards: array of TRiderCard;
    FRideMap:TRideMapPanel;
    FRidePanelHeader:TRidePanelHeader;
    FRidePanelShow:TCastleButton;
    FRidePanelCollapsed:Boolean;
    FNextRideHud:QWord;
    FMapPath:TGamePath;
    FMapPathCount:Integer;
    FMapPathSnapped:Boolean;
    FMapDistances:array of Double;
    FMapTotal:Double;
    FMapTeleportPending:Boolean;
    FMapTeleportDistance:Single;
    procedure ShowRidePanel(Sender:TObject);
    procedure MinimizeRidePanel(Sender:TObject);
    procedure RidePanelPointer(const Sender:TCastleUserInterface;
      const Event:TInputPressRelease;var Handled:Boolean);
    procedure RidePanelMotion(const Sender:TCastleUserInterface;
      const Event:TInputMotion;var Handled:Boolean);
    procedure RideMapLayout(Sender:TObject);
    procedure RideMapTeleport(Sender:TObject);
    function MapGeo(const P:TVector3):TLatLon;
    procedure UpdateRideMap;
  private

    { Frame profiling — rolling average over ~60 frames }
    FProf_WorldUpdate: Double;
    FProf_BLE: Double;
    FProf_Relay: Double;
    FProf_Pose: Double;

    FProf_PoseCam: Double;      { камера (cinematic/thirdperson clamp) }
    FProf_PoseCull: Double;     { distance culling + rider list (каждые 15/30 кадров) }
    FProf_PoseAnimAv: Double;   { FBikeInstance.AnimateFrame (аватар) }
    FProf_PoseAnimBots: Double; { AnimateBotBikes }
    FProf_PoseMgr: Double;      { FPoseManager.Update }
    FProf_PoseAnimRem: Double;  { FRemoteRiders.AnimateAllRiders }
    FProf_Labels: Double;
    FProf_FrameTotal: Double;
    FFrameLastUpdateMs: Double;
    FFrameLastCoreUpdateMs: Double;
    FPerfAnimatePausedBots: Boolean;
    FProf_Render: Double;
    FProf_AvgCount: Integer;
    FProf_Display: string;
    FProf_LastUpdateEnd: TTimerResult;
    FProf_HasLastUpdate: Boolean;
    FFpsBgRect: TCastleRectangleControl;
    FAdminPanelsHidden: Boolean;

    { Detailed profiling log }
    FProfileLog: TStringList;
    FProfileFrameNum: Integer;
    FProfileDisplayAt: QWord;

    { FREEZE-DIAG — heart-beat timer. Logged at most every 500 ms from
      TViewPlay.Update; if these lines stop arriving in trainer.log,
      the main thread is stuck. Session-start anchor lets log timings
      be read as elapsed-since-session-start. }
    FFreezeDiagSessionStart: QWord;
    FFreezeDiagLastHeartBeat: QWord;

    { Bot debug panel (top-left, /log only) — sends commands to relay server }
    FBotPanel: TCastleRectangleControl;
    FBotPanelLabel: TCastleLabel;
    FBotAddBtn: TCastleButton;
    FBotRemoveBtn: TCastleButton;
    { FX toggle row on the bot panel: one small toggle button per screen
      effect (fog / bloom / tonemap / posterize / kuwahara / hatch) }
    FFxBtnFog, FFxBtnBloom, FFxBtnTone, FFxBtnPoster, FFxBtnKuwa, FFxBtnHatch: TQualityTile;
    FFxBtnAnim, FFxBtnShad, FFxBtnWorldShad, FFxBtnOcclusion: TQualityTile;
    FFxBtnTrees, FFxBtnTreeSeason, FFxBtnTime, FFxBtnTrip, FFxBtnAnime, FFxBtnVideo, FFxBtnPath: TQualityTile;
    FFxPanel: TCastleRectangleControl;
    FSceneQualityPanel:TSceneQualityPanel;
    FMenuButton, FAssistantButton: TCastleButton;

    { Sim-плеер: показывается в нижнем-левом углу когда активен
      sim-провайдер. Включает кнопки пауза/restart, прогресс-бар и
      текст «MM:SS / MM:SS». Всё пере-обновляется в Update. }
    FSimPanel: TCastleRectangleControl;
    FSimBtnPause, FSimBtnReset, FSimBtnFwd, FSimBtnSlow,
      FSimBtnBack, FSimBtnStep: TCastleButton;
    FSimSeek: TCastleFloatSlider;
    FSimTime, FSimRate, FSimStatus: TCastleLabel;
    FSimSeekUpdating: Boolean;
    FSimHistory: TSimReplayHistory;
    FSimCameraReplaying: Boolean;
    FSimCameraShotSerial: Cardinal;
    FSimCameraViewTime: Double;
    FSimLoopSerial: Cardinal;
    FSimAccountedUntil: Double;

    { Кастомная карта: путь к выбранному FIT (пусто = дефолт) и фактический
      путь к INI-файлу точек дороги (для дефолтного пути). }
    FCurrentFitPath: String;
    FRoomStartApplied:Boolean;
    FRoomCheckAt:QWord;
    FDreamWorld,FNextDreamWorld:TDreamWorld;
    FDreamVisual,FNextDreamVisual:TDreamWorldVisual;
    FDefaultSky,FCoastalSky:TCastleBackground;
    FDayPhase:Integer;
    FClockFrom,FClockTo:Single;
    FClockStart:QWord;
    FVisual:TRideVisualState;
    FVisualValid:Boolean;
    FCoastalSkyActive:Boolean;
    procedure CaptureVisualState;
    function NoonSun(out Sun:TVector3):Boolean;
    procedure UpdateRideLighting(const Scene:TRideSceneSources);
    procedure UpdateTrip(RideDt, UiDt, Ftp, Cadence: Single);
    procedure SetCoastalSky(Enabled:Boolean);
    procedure UpdateRideAudio(const Seconds:Single;const Advancing:Boolean);
    procedure ResetRideWorld(const AFitPath:String;AWorld:TDreamWorld;AVisual:TDreamWorldVisual);
    function CurrentSun(out Sun:TVector3):Boolean;
  private
    FRoadPointsFileNameLocal: String;

    procedure ScanTerrainTextureFolders;
    procedure PreloadTerrainTextures;
    procedure ApplyTerrainTextureByIndex(AIndex: Integer);
    procedure ProfileLogLine(const S: string);
    procedure ProfileLogFrameDetail;
    procedure WriteSessionProfileToLog;

    procedure ChangePower(Sender: TObject);

    procedure InitializeAtStart;
    procedure PlayShootSound;
    procedure CreateLocalBotCompany;
    procedure CreateVehicleTraffic;
    function PeopleFlagGeo(const Position:TVector3;out Lat,Lon:Double):Boolean;
    function FootwaySurface(X,Z,ReferenceY:Single;out Y:Single):Boolean;
    function SpectatorVergeSurface(X,Z,ReferenceY:Single;AllowFootway:Boolean;out Y:Single;out Available:Boolean):Boolean;
    function NearbyVergeObjects(const Position:TVector3;Radius:Single):TVergeDiscs;
    function NearbyPeopleRoads(const Position:TVector3;Radius:Single):TTravelRoads;
    function NearbyParkedVehicles(const Position:TVector3;Radius:Single):TTileVehicles;
    procedure UpdateRiderSignals(Dt:Single);
    procedure PrepareVehicleTraffic(Dt:Single);
    function VehicleGround(X,Z,ReferenceY:Single;out Y:Single):Boolean;
    procedure LocalBotPrepared(Bike:TBikeInstance; Agent:TPhysicalAgent);
    procedure AmbientCharacterPrepared(Character:TCharacterInstance; Agent:TPhysicalAgent);
    function RidePreparationHeld:Boolean;
    procedure ArrangeLocalRidersAtStart;
    procedure SpawnBotOffline(APower: Single);
    procedure OnBotAddClick(Sender: TObject);
    procedure OnBotRemoveClick(Sender: TObject);
    procedure ClickMenu(Sender: TObject);
    procedure ClickAssistant(Sender: TObject);
    procedure ClickFinishWorkoutRide(Sender:TObject);
    procedure BeginActivityRecord;
    procedure RestoreActivityRecord;
    procedure SaveActivityCheckpoint;
    procedure OnFxToggleClick(Sender: TObject);
    procedure SceneQualityChanged(Element:TSceneElement;Quality:Integer);
    procedure ChooseCameraShot(Sender:TObject);
    procedure ToggleCameraAuto(Sender:TObject);
    procedure ShowCameraChoice;
    procedure SceneQualityLayout(Sender:TObject);
    procedure ClickRecordVideo(Sender: TObject);
    function AdminPanelsVisible: Boolean;
    procedure UpdateAdminPanels;

    function LocalRiderSeconds(Index:Integer;SimSeconds,RealSeconds:Single):Single;
    procedure SetupLocalParticipants;
    procedure SyncLocalParticipantPaths;
    procedure ConnectLocalParticipants;
    procedure SetupOfflineWorld;
    procedure ActivateOfflineMode;

    { Загрузить путь райдера. В стриминговом (FIT) режиме точки берутся
      напрямую из FIT-маршрута через FOsmStreaming — без промежуточного
      INI. Для нестриминговой (дизайнерской) карты читается дорожный
      файл-ассет. }
    procedure LoadAgentPath(APath: TGamePath);
    procedure ActivateLoopbackDualWorld;
    procedure RestartLoopbackDualWorld;
    procedure UpdateRiderList;
    procedure RiderCountChanged(Sender: TObject);
    procedure UpdateRiderListVisibility;
    { Колёсные пробы активного аватара — по реальным осям FBikeInstance.
      Применяется после загрузки байка и после каждого RecreatePhysics
      (который заново мерит bbox, раздутый теневым rig'ом). }
    procedure ApplyWheelProbeFromBike;

    { Sim player widget. BuildSimPlayer создаётся один раз в Start —
      виджет всегда существует, но прячется когда sim не активен.
      RefreshSimPlayer вызывается в Update раз в кадр (дёшево). }
    procedure BuildSimPlayer;
    procedure LayoutSimPlayer(const PanelWidth: Single);
    procedure RefreshSimPlayer;
    procedure ClickSimPause(Sender: TObject);
    procedure ClickSimReset(Sender: TObject);
    procedure ClickSimFwd(Sender: TObject);
    procedure ClickSimSlow(Sender: TObject);
    procedure ClickSimBack(Sender: TObject);
    procedure ClickSimStep(Sender: TObject);
    procedure ChangeSimSeek(Sender: TObject);
    procedure CaptureSimCheckpoint;
    procedure FinishMotionTrace;
    procedure RestoreSimCheckpoint(var Seconds: Double);
    procedure ClearSimReplay;
    procedure CaptureSimCamera;
    procedure ShowSimCameraFrame(const Frame: TSimCameraFrame);
    function ReplaySimCamera(var CameraDt: Single): Boolean;
    procedure FinishSimCameraReplay;
    function AdvanceSimFrame(RealSeconds: Single): Single;
    procedure ApplyTerrainTexture;

    procedure ResolveMapPaths;
    procedure ApplyCustomTerrainScene;
    { Пробросить общее солнце стриминговой карты (то, что направляет её
      теневые маски) в контактную тень велосипеда. No-op, если стрим
      неактивен, время в FIT отсутствует или солнце ниже горизонта. }
    procedure ApplyWorldSunToBikeShadow(ABike: TBikeInstance);
    procedure ConfigureRemoteLighting(Manager: TRemoteRidersManager);
    procedure ApplyTerrainSlopeToBikeShadow;
    { Per-frame Tripo pose for bots on the shared TBikeInstance pipeline. }
    procedure AnimateBotBikes(const SecondsPassed: Single);
    procedure UpdateRiderVisibility(const PhysicsDt: Single);
    { Shadow LOD ботов: bsmCGE (свой теневой проход) только ближе 50 м
      от аватара; дальше — bsmNone и без проб теневой плоскости. }
  private
    FGroundShadeTarget: Single;
    FGroundShadeAge: Single;
    FGroundShadePoint: TVector3;
    function GetGroundShadeDiag: String;
  published
    property GroundShadeDiag: String read GetGroundShadeDiag;
  private
    procedure UpdateRiderGroundShade(const Dt: Single);
    procedure ReleaseWorldShadows;
    procedure UpdateGroundRiderShadow;
    procedure UpdateBotShadowLOD;
    { Авто-позы ботов (как FPoseManager у аватара): только <100 м и видимы. }
    procedure UpdateBotPoseManagers(const SecondsPassed: Single);
    { Создать/наполнить pose-manager для только что добавленного BotBike. }

    { Подключить провайдер высоты стриминговой карты к физике активного
      велосипедиста. No-op, если стриминговая карта не активна. }
    procedure ApplyStreamingGroundQuery;

    { Подключить провайдер высоты стриминговой карты к физике
      произвольного агента (велосипедист, оффлайн-бот). No-op для
      нестриминговых карт. }
    procedure ApplyGroundQueryToAgent(AAgent: TPhysicalAgent);

    { Один раз перестроить путь велосипедиста на снапнутый трект, когда
      асинхронная привязка к дорожной сети OSM завершится. Вызывается
      каждый кадр из Update; срабатывает только пока велосипедист ещё
      не уехал от старта. No-op для нестриминговых карт. }
    procedure CheckOsmRouteSnap;

    { После готовности снапа: прикрепить OSM-ширины к пути аватара (без
      смены позиций) и передать менеджеру полос профиль ширины. Работает
      и при выключенном свопе позиций (SNAP_SWAP_ENABLED=False). Вызывать
      каждый кадр — отрабатывает один раз (FOsmWidthsApplied). }
    procedure ApplySnapWidthsAndLanes;

    function HasActiveState: Boolean;

    { Кольцо режимов камеры (клавиша C): cinematic → third-person → free → … }
    procedure CycleCameraMode;
    { Согласованно настроить кинематик-камеру, follow-навигацию и свободную
      камеру под текущий FCameraMode. }
    procedure ApplyCameraMode(KeepTouch:Boolean=False);
    { MCP chase: place MainViewport.Camera behind avatar this frame. }
    procedure UpdateShadowTestRiders(const SecondsPassed: Single);
    function UseSharedRiderShadows: Boolean;
    procedure ApplyChaseCameraFrame(Dt:Single=0);
    procedure ProtectFollowLens(Dt:Single);
    procedure KeepCameraInTunnel;
    procedure ApplyWalkingCameraFrame(const Dt: Single);
    function CameraScenePrepared(Scene:TCastleScene):Boolean;
    procedure CameraResourcesInvalidated(Sender:TObject);
    function CameraShotClearPath(const AFrom,ATo:TVector3):Boolean;
    function CameraHead(out WorldHead:TVector3):Boolean;
    procedure OfferCameraDetails(var Search:TDetailSearch);
    procedure FeedCinematicBot(Id:Int64;Bot:TLocalBotAgent);
    procedure ApplyLeanSteerTestFrame(const SecondsPassed: Single);
  public
    constructor Create(AOwner: TComponent); override;
    procedure Start; override;
    procedure Pause; override;
    procedure Resume; override;
    procedure OpenMenu;
    procedure StartVideoRecording;
    procedure BikeFitChanged;
    function RideSpeed: Single;
    function RideCadence: Single;
    procedure Stop; override;
    procedure Render; override;
    function RiderShadowInfo: String;
    function RtxShadowInfo(const Diagnostics:Boolean=False):TJSONObject;
    procedure RenderOverChildren;override;
    function CameraWarmupDiagnostics:TJSONObject;
    function PreviewPress(const Event:TInputPressRelease):Boolean;override;
    procedure SetShadowTestRiders(const Count: Integer; const Zones: Boolean);
    function ShadowTestRiderDiagnostics:TJSONArray;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    function Press(const Event: TInputPressRelease): Boolean; override;
    function Release(const Event: TInputPressRelease): Boolean; override;
    function Motion(const Event: TInputMotion): Boolean; override;

    { Путь к FIT выбранного маршрута (системный путь или URI). Пусто =
      дефолтный мир без стриминга. Ставится меню перед сменой Container.View. }
    property CurrentFitPath: String
      read FCurrentFitPath write FCurrentFitPath;

    { ── Доступ для MCP/скриптового управления (GameMcpServer) ──
      Read-only ссылки на внутренние менеджеры; nil вне Start..Stop
      (мир/камера/стриминг создаются на входе в view и освобождаются
      на выходе). }
    property World: TGameWorld read FOfflineWorld;
    property Bike: TBikeInstance read FBikeInstance;
    procedure SetBikeGpuAnimation(const Enabled:Boolean);
    procedure InvalidateRiderPrograms(const Reason:string);
    property RiderPoseManager: TRiderPoseManager read FPoseManager;
    property MenuButton: TCastleButton read FMenuButton;
    property ScreenFX: TScreenFX read FScreenFX;
    procedure UpdateFxButtonColors;
    property Osm: TGameOsmStreaming read FOsmStreaming;
    property Camera: TCameraController read FCamera;
    property CinematicCam: TCinematicCamera read FCinematicCam;
    property WalkingCam: TWalkingCamera read FWalkingCam;
    function WalkingCameraActive: Boolean;
    property CameraMode: TPlayCameraMode read FCameraMode;
    property WorkoutGates: TWorkoutGates read FWorkoutGates;
    property TrainingFocusMode: Boolean read FFocusMode write SetTrainingFocus;
    { Existing smoothed HUD timings, exposed to the MCP performance sampler. }
    property FrameUpdateMs: Double read FProf_FrameTotal;
    property FrameLastUpdateMs: Double read FFrameLastUpdateMs;
    property FrameLastCoreUpdateMs: Double read FFrameLastCoreUpdateMs;
    property FrameAnimMs: Double read FProf_PoseAnimAv;
    property PerfAnimatePausedBots: Boolean read FPerfAnimatePausedBots write FPerfAnimatePausedBots;

    { Установить режим камеры (кольцо клавиши C) с полным применением
      состояния — тот же путь, что CycleCameraMode. }
    procedure SetCameraMode(const AMode: TPlayCameraMode);

    { MCP: прямое управление chase-камерой. Active=True каждый кадр ставит
      камеру: pos = rider - forward*Distance + up*Height + side*Side,
      look-at = rider + (0, AimHeight, 0). Defaults match cinematic cmMoto
      (3.0 / 1.3 / 0 / 0.85).
      Distance<0 → камера спереди. |Distance|<0.15 → вид сверху (Direction down, Up=forward
      так виден поворот руля). Active=False — вернуть ring C. }
    procedure SetChaseCamera(AActive: Boolean;
      ADistance: Single = 3.0; AHeight: Single = 1.3;
      ASide: Single = 0; AAimHeight: Single = 0.85);
    function ChaseCameraActive: Boolean;
    function ChaseCameraDistance: Single;
    function ChaseCameraHeight: Single;

    { MCP: on-spot lean L/R (+ optional bar steer). No sim.play needed.
      PeriodS = full L→R→L cycle. Amplitudes in degrees. }
    procedure SetLeanSteerTest(AActive: Boolean;
      ALeanAmpDeg: Single = 25; ASteerAmpDeg: Single = 30;
      APeriodS: Single = 4);
    function LeanSteerTestActive: Boolean;
    function LeanSteerTestLastLeanDeg: Single;
    function LeanSteerTestLastSteerDeg: Single;

    { Старт/стоп движения райдера (AutoMove активного контроллера) —
      то же, что клавиша P по отдельным направлениям. }
    procedure StartMoving;
    procedure StopMoving;

    { True, когда play-сессия жива (ESC-пауза: view приостановлен под
      меню, стриминг/байк/мир НЕ разобраны). }
    function RiderBike(Index:Integer):TBikeInstance;
    function RiderAgent(Index:Integer):TPhysicalAgent;
    function RiderCadence(Index:Integer):Single;
    function RiderSpeed(Index:Integer):Single;
    procedure LocalBikeFitChanged(Index:Integer);
    procedure StartWorkoutForAll(Plan:TWorkoutFile;Reference:Double);
    function SessionAlive: Boolean;
    procedure ConnectRideRoom;
    function RoomDiagnostics:TJSONObject;
    function TrafficDiagnosticsSnapshot:TLaneReplayState;

    { Дамп данных притяжения райдера в JSON-файл: путь аватара (мировые
      точки), ширины, центры дороги, origin сессии, число точек снапа,
      высота земли под стартом, позиция/дистанция райдера. Для сравнения
      «первый запуск против повторного». }
    procedure DumpRidePath(const AFileName: String);

    { Смена маршрута БЕЗ пересоздания мира: разобрать только стриминговую
      сессию (теперь быстро — teardown отменяемый), поднять новую по
      AFitPath, путь райдера/бота перечитать и поставить их на старт.
      Зовётся из меню («Ехать») и MCP, когда SessionAlive. }
    procedure ResetRideToFit(const AFitPath: String);
    procedure ChangeTravelMode(Mode:TTravelMode);
    procedure PrepareRouteTravel;
    procedure PrepareExploration(Lat,Lon:Double;Mode:TTravelMode);
    procedure ResetRideToExploration;
    procedure SetExploreInput(PowerAxis,Steer,WalkAxis:Single;OverrideInput:Boolean);
    function TravelDiagnostics:TJSONObject;
    property TravelMode:TTravelMode read FTravelMode;
    property FreeExploration:Boolean read FFreeExplore;
    procedure PrepareDreamWorld(AWorld:TDreamWorld;AVisual:TDreamWorldVisual=nil);
    procedure ResetRideToDream(AWorld:TDreamWorld;AVisual:TDreamWorldVisual);
    property DreamWorld:TDreamWorld read FDreamWorld;
    property DreamVisual:TDreamWorldVisual read FDreamVisual;
    property CoastalSkyActive:Boolean read FCoastalSkyActive;

    { ── perf-тумблеры для раздельных MCP-замеров (perf.set/perf.state) ── }
    procedure SetPerfAnim(AOn: Boolean);      { гейт AnimateFrame всех байков }
    procedure SetPerfRiders(AOn: Boolean);    { видимость Tripo-райдеров }
    procedure SetPerfTerrain(AOn: Boolean);   { видимость земли/карты }
    procedure SetPerfWorldLayer(Layer: TWorldRenderLayer; AOn: Boolean);
    property PerfAnim: Boolean read FPerfAnim;
    property PerfRiders: Boolean read FPerfRiders;
    property PerfTerrain: Boolean read FPerfTerrain;
    property PerfShadows: Boolean read FPerfShadows;
    procedure SetPerfShadows(AOn: Boolean);
    procedure ApplyShadowSettings;
    procedure SetOcclusionCulling(AOn: Boolean; Persist: Boolean = True);
    property AtlasWorldShadows: Boolean read FAtlasWorldShadows;
    procedure SetAtlasWorldShadows(AOn: Boolean);
    { True, когда прогрев streaming-карты завершён (или карты нет). }
    function RoutePrepDone: Boolean;
    property SimHistory: TSimReplayHistory read FSimHistory;
    property LocalBots:TLocalBots read FLocalBots;
    property AmbientPeople:TAmbientPeople read FAmbientPeople;
    property SimCameraReplaying: Boolean read FSimCameraReplaying;
    property SimCameraViewTime: Double read FSimCameraViewTime;
  end;

var
  ViewPlay: TViewPlay;

{ Загрузить terrain.x3d в ATargetScene с тем же reset Translation/
  Rotation и DistanceCulling, как делает TViewPlay при старте кастомной
  карты. ATargetScene должна быть существующим TCastleScene.

  Возвращает True если файл загружен успешно. Используется и игрой
  (через ApplyCustomTerrainScene), и редактором карты (для top-view
  превью), чтобы загрузка делалась ровно одинаково. }
function LoadTerrainSceneFromX3D(const ATerrainX3DUrl: String;
  ATargetScene: TCastleScene): Boolean;

{ Управление режимом FPS извне (MCP app.fps_mode): 'vsync' | 'max' | 'low'.
  Тот же путь, что клавиша V (CycleGameFpsMode) — LimitFPS + swap interval. }
procedure SetGameFpsModeStr(const AMode: string);
function GameFpsModeStr: string;
procedure SetGameGraphicsBenchmarkActive(Value: Boolean);
function CreateGameFpsControl(AOwner:TComponent):TCastleUserInterface;

implementation


uses GameReadyRoutes, Osm3dSignalPriority, Osm3dAccessoryAtlas, CharacterActors, AppRuntimePaths, RiderRuntimeAudit, RiderFrameWorkers, UiTranslations, GameRiderTraffic,GameRideRooms,GameAccountChange,GameClientUpdate,GameActivitySource,
  GameRiderVisibility, CastleFrustum, CastleGLUtils, GameVectorMap,
  SysUtils, Math, jsonparser, CastleSoundEngine, CastleBoxes, CastleURIUtils, GameAudio, Osm3dSoundscape, {$IFDEF MSWINDOWS} Windows, MMSystem, {$ENDIF}
  GameVideoCapture, GameActivityAccounting, GameMenuTheme, GameRiderPalette, GameViewMenu, GameAssistantUI, GameDeviceService, BikeJSON, BikeParametric_Animation, GameSensorLog, DebugLog, RideUploadQueue, GameUserData, GameWorkoutPlayer, GameRideHistory, GameRideRecovery, GameDailyTraining,GameRideCommands,
  Osm3dProfiler, Osm3dWaterWake, GameMcpServer, AppSettings, GameRideStyle, GameGraphicsOptions, GameCoastalSky, SceneDaylight, Osm3dSceneLighting, Osm3dVegetationBudget, Osm3dWind, Osm3dCompositeShader, RiderHair,
  Osm3dImpostorCache,Osm3dSunSky,Osm3dStreamingMap,GameRideLayout,
  EliteSterzoProtocol,GameHudZones,RenderComplexity,TreeRenderer,GrassRenderer;

const
  MaxPower = 2500.0;
  MinPower = 0.0;
  PowerStep = 10.0;
  FixedTimeStep = 1.0 / 60.0;
  RoadPointsFileName = 'castle-data:/terrain_road.ini';
  EnableRoadBarriers = False;  { set True to show curb barriers along road edges }
  BikeJsonFileName = 'castle-data:/bike_road.json';
  BikeJsonFileName2 = 'castle-data:/bike_road2.json';

  { Relay URL берётся из VeloSite.RelayUrl (rezvivo.com, запасной rezvivo.ru). }

{ ── Режимы FPS по клавише V (как V в Osm3dStudio) ─────────────────────
  V temporarily cycles saved settings → uncapped → 30 → saved settings.
  MCP can also force vsync. wglSwapIntervalEXT требует текущий
  GL-контекст, поэтому применение откладывается в Render невидимого
  контрола-апплаера; ApplicationProperties.LimitFPS ставится сразу. }
type
  TFpsLimitMode = (flmVsyncOn, flmVsyncOffMax, flmVsyncOffLow, flmConfigured);

  TFpsSwapApplier = class(TCastleUserInterface)
  private
    procedure GraphicsChanged(Sender: TObject; Changed: TGraphicsOptions);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Render; override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;

  {$IFDEF MSWINDOWS}
  TWglSwapIntervalProc = function(Interval: LongInt): LongBool; stdcall;
  {$ENDIF}

var
  GFpsMode:         TFpsLimitMode = flmConfigured;
  GFpsSimFrameHold: Boolean = False;
  GFpsGraphicsBenchmark: Boolean = False;
  GFpsActiveWorld: Boolean = False;
  GFpsVideoRecording: Boolean = False;
  GFpsSwapPending:  Boolean = False;
  GFpsDesiredSwap:  LongInt = 1;
  {$IFDEF MSWINDOWS}
  GWglSwapInterval: TWglSwapIntervalProc = nil;
  GWglLoaded:       Boolean = False;
  GFpsTimerPeriodActive: Boolean = False;
  {$ENDIF}

{$IFDEF MSWINDOWS}
function WglGetProcAddress(ProcName: PChar): Pointer; stdcall;
  external 'opengl32.dll' name 'wglGetProcAddress';
{$ENDIF}

function HasActiveFpsWorld:Boolean;
begin
  Result:=(ViewPlay<>nil)and(ViewPlay.Container<>nil)and
    (ViewPlay.Container.PendingFrontView=ViewPlay)and ViewPlay.HasActiveState and
    not ViewPlay.RidePreparationHeld and not ViewPlay.TrainingFocusMode and
    (ViewPlay.MainViewport<>nil)and ViewPlay.MainViewport.Exists;
end;

procedure ApplyGameFpsMode;
var Limit: Integer; MenuLimit:Single;
begin
  GFpsActiveWorld:=HasActiveFpsWorld;
  GFpsVideoRecording:=GameVideoRecording;
  case GFpsMode of
    flmVsyncOn:     begin ApplicationProperties.LimitFPS := 0;  GFpsDesiredSwap := 1; end;
    flmVsyncOffMax: begin ApplicationProperties.LimitFPS := 0;  GFpsDesiredSwap := 0; end;
    flmVsyncOffLow: begin ApplicationProperties.LimitFPS := 30; GFpsDesiredSwap := 0; end;
    flmConfigured: begin
      Limit := Settings.GetGraphicsOption(Ord(goFrameLimit));
      ApplicationProperties.LimitFPS := Max(0, Limit);
      GFpsDesiredSwap := Ord(Limit < 0);
    end;
  end;
  MenuLimit:=ApplicationProperties.LimitFPS;
  if (MenuLimit<=0)or(MenuLimit>60)then MenuLimit:=60;
  if GFpsGraphicsBenchmark or GFpsVideoRecording then begin
    ApplicationProperties.LimitFPS:=0; GFpsDesiredSwap:=0;
  end else if GFpsSimFrameHold and GFpsActiveWorld then begin
    ApplicationProperties.LimitFPS:=1; GFpsDesiredSwap:=0;
  end;
  { Keep the chosen setting intact. Menu overlays, the globe, loading maps
    and training-only views always have a finite limit, even after debug V. }
  if not GFpsActiveWorld then begin
    ApplicationProperties.LimitFPS:=MenuLimit;
    GFpsDesiredSwap:=0;
  end;
  if GFpsGraphicsBenchmark or GFpsVideoRecording or(GFpsSimFrameHold and GFpsActiveWorld)then
    SetVegetationFrameLimit(0,False)
  else SetVegetationFrameLimit(ApplicationProperties.LimitFPS,GFpsDesiredSwap<>0);
  {$IFDEF MSWINDOWS}
  // CGE subtracts rendering time before Sleep. The default Windows timer
  // quantum can still stretch 33 ms frames to 47 ms (about 21 FPS).
  // Request 1 ms precision only while capped, with one matching release.
  if ApplicationProperties.LimitFPS > 0 then
  begin
    if not GFpsTimerPeriodActive then
      GFpsTimerPeriodActive:=timeBeginPeriod(1)=TIMERR_NOERROR;
  end else if GFpsTimerPeriodActive then
  begin
    timeEndPeriod(1);
    GFpsTimerPeriodActive:=False;
  end;
  {$ENDIF}
  GFpsSwapPending := True;
end;

procedure CycleGameFpsMode;
begin
  case GFpsMode of
    flmVsyncOn:     GFpsMode := flmVsyncOffMax;
    flmVsyncOffMax: GFpsMode := flmVsyncOffLow;
    flmVsyncOffLow: GFpsMode := flmConfigured;
    flmConfigured: GFpsMode := flmVsyncOffMax;
  end;
  ApplyGameFpsMode;
  Logger.Info('[FPS] V: temporary mode=' + GameFpsModeStr);
end;

procedure SetGameFpsModeStr(const AMode: string);
begin
  if AMode = 'max' then GFpsMode := flmVsyncOffMax
  else if AMode = 'low' then GFpsMode := flmVsyncOffLow
  else if AMode = 'settings' then GFpsMode := flmConfigured
  else GFpsMode := flmVsyncOn;
  ApplyGameFpsMode;
  Logger.Info('[FPS] mode=' + GameFpsModeStr + ' (MCP)');
end;

function GameFpsModeStr: string;
var Limit: Integer;
begin
  case GFpsMode of
    flmVsyncOffMax: Result := 'max';
    flmVsyncOffLow: Result := 'low';
    flmConfigured: begin
      Limit := Settings.GetGraphicsOption(Ord(goFrameLimit));
      case Limit of
        -1: Result := 'vsync';
        0: Result := 'max';
        30: Result := 'low';
      else Result := IntToStr(Limit);
      end;
    end;
  else
    Result := 'vsync';
  end;
end;

constructor TFpsSwapApplier.Create(AOwner: TComponent);
begin
  inherited;
  Settings.OnGraphicsChanged := @GraphicsChanged;
  ApplyGameFpsMode;
end;

destructor TFpsSwapApplier.Destroy;
begin
  Settings.OnGraphicsChanged := nil;
  inherited;
end;

procedure TFpsSwapApplier.GraphicsChanged(Sender: TObject; Changed: TGraphicsOptions);
begin
  { These live values change uniforms, visibility or atlas dimensions.
    Both reflection variants and the visibility probe are prepared at
    startup. Changing the reflection flag only updates the frame plan.
    ApplyShadowSettings separately prepares the shadow on/off transition. }
  if ((Changed - [goFrameLimit,goShadowSize,goShadowFilter,goShadowDistance,goRtxReflections,
    goWorldComplexity,goRiderComplexity,goVegetationComplexity,
    goHair,goSoftening,goTextures
       {$ifdef ANDROID},goAntialiasing,goUpscaleSmoothing{$endif}])<>[]) and (ViewPlay<>nil) then begin
    if ViewPlay.HasActiveState then ViewPlay.InvalidateShaderLibrary('graphics settings changed');
    if ViewPlay.FCameraWarmup<>nil then ViewPlay.FCameraWarmup.InvalidateResources;
  end;
  if ViewPlay<>nil then ViewPlay.FVisualValid:=False;
  if goFrameLimit in Changed then
  begin
    GFpsMode := flmConfigured;
    ApplyGameFpsMode;
  end;
  if ((Changed * [goShadowSize, goShadowFilter, goShadowDistance, goWorldShadows])<>[]) and
     (ViewPlay <> nil) and ViewPlay.HasActiveState then
    ViewPlay.ApplyShadowSettings;
  if (goSoftening in Changed) and (ViewPlay<>nil) and Assigned(ViewPlay.ScreenFX) then
  begin
    ViewPlay.ScreenFX.SofteningLevel:=Settings.GetGraphicsOption(Ord(goSoftening));
    ViewPlay.ScreenFX.Enabled:=True;
  end;
end;

procedure TFpsSwapApplier.Render;
begin
  inherited;
  { Контекст GL здесь текущий — можно звать wglSwapIntervalEXT. }
  if GFpsSwapPending then
  begin
    GFpsSwapPending := False;
    {$IFDEF MSWINDOWS}
    if not GWglLoaded then
    begin
      GWglSwapInterval := TWglSwapIntervalProc(
        WglGetProcAddress('wglSwapIntervalEXT'));
      GWglLoaded := True;
    end;
    if Assigned(GWglSwapInterval) then
      GWglSwapInterval(GFpsDesiredSwap);
    {$ENDIF}
  end;
end;

procedure TFpsSwapApplier.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if (HasActiveFpsWorld<>GFpsActiveWorld) or
     (GameVideoRecording<>GFpsVideoRecording) then ApplyGameFpsMode;
end;

function CreateGameFpsControl(AOwner:TComponent):TCastleUserInterface;
begin
  { Window-owned, rendered in menus as well as rides. }
  Result:=TFpsSwapApplier.Create(AOwner);
end;

{ CLI: --uncapped (-uncapped, /uncapped) — стартовать в режиме без
  vsync/лимита (замеры максимального FPS). }
var
  GCliFlags: TStringList = nil;

function CliFlag(const AName: string): Boolean;
var I: Integer; S: String;
begin
  { Command-line switches never change during a process. Shadow selection
    and drivetrain updates query these repeatedly, so parse only once. }
  if GCliFlags = nil then
  begin
    GCliFlags := TStringList.Create;
    GCliFlags.CaseSensitive := False;
    GCliFlags.Sorted := True;
    GCliFlags.Duplicates := dupIgnore;
    for I := 1 to AppParamCount do
    begin
      S := AppParamStr(I);
      if (Length(S) = 0) or not (S[1] in ['-', '/']) then Continue;
      while (Length(S) > 0) and (S[1] in ['-', '/']) do Delete(S, 1, 1);
      GCliFlags.Add(S);
    end;
  end;
  Result := GCliFlags.IndexOf(AName) >= 0;
end;

function CliUncapped: Boolean;
begin
  Result := CliFlag('uncapped');
end;

{ ДИАГ: --shadowlift=NN (метры) — подъём теневых квадов над землёй.
  Проверка «захоронения» квадов под визуальным мешем террейна.
  --mapdebug — квад с содержимым теневой карты над байком. }
procedure ParseShadowLiftCli;
var
  I: Integer;
begin
  for I := 1 to AppParamCount do
    if Copy(AppParamStr(I), 1, 13) = '--shadowlift=' then
    begin
      BikeShadowQuadLift := StrToFloatDef(
        StringReplace(Copy(AppParamStr(I), 14, MaxInt), '.',
          DefaultFormatSettings.DecimalSeparator, [rfReplaceAll]), 0.003);
      Logger.Info(Format('[DIAG] --shadowlift: квады теней подняты на %.3f м',
        [BikeShadowQuadLift]));
    end;
  if CliFlag('mapdebug') then
  begin
    BikeShadowMapDebugQuad := True;
    Logger.Info('[DIAG] --mapdebug: квад с содержимым теневой карты над байком');
  end;
end;

{ Диагностические разделители кадра (FPS-бисекция):
  --noshadow — байк без движковой тени (bsmNone, без volume-прохода);
  --nolabels — не обновлять HUD-лейблы каждый кадр;
  --nofx     — выключить все проходы ScreenFX. }
var
  GCliNoLabels: Boolean = False;



{ ═══════════════════════════════ TRiderCard ═══════════════════════════════ }

constructor TRiderCard.Create(AOwner: TComponent);
begin
  inherited;
  Width := 178;
  Height := RideRiderCardHeight;
  AutoSizeToChildren := False;

  Bg := TCastleRectangleControl.Create(Self);
  Bg.FullSize := True;
  Bg.Color := Vector4(0.15, 0.15, 0.2, 0.85);
  InsertFront(Bg);

  LblTop := TCastleLabel.Create(Self);
  LblTop.FontSize := 12;
  LblTop.Color := Vector4(1, 1, 1, 1);
  LblTop.Anchor(vpTop, -2);
  LblTop.Anchor(hpLeft, 31);
  InsertFront(LblTop);

  LblBottom := TCastleLabel.Create(Self);
  LblBottom.FontSize := 10;
  LblBottom.Color := Vector4(0.7, 0.8, 0.9, 1);
  LblBottom.Anchor(vpTop, -17);
  LblBottom.Anchor(hpLeft, 31);
  InsertFront(LblBottom);

  Badge:=TRiderBadge.Create(Self);Badge.Anchor(hpLeft,3);Badge.Anchor(vpTop,-3);InsertFront(Badge);
  ZoneBack:=TCastleRectangleControl.Create(Self);ZoneBack.Width:=26;ZoneBack.Height:=14;
  ZoneBack.Anchor(hpRight,-3);ZoneBack.Anchor(vpBottom,3);InsertFront(ZoneBack);
  ZoneLabel:=TCastleLabel.Create(Self);ZoneLabel.FontSize:=10;ZoneLabel.Color:=Black;
  ZoneLabel.Anchor(hpMiddle);ZoneLabel.Anchor(vpMiddle);ZoneBack.InsertFront(ZoneLabel);

  RouteDist := 0;
  IsSelf := False;
end;

procedure TRiderCard.SetCardWidth(const Value:Single);
begin Width:=Value;Height:=RideRiderCardHeight end;

procedure TRiderCard.SetAppearance(const Color:TVector4;Sex:Integer;Bot:Boolean;Zone,ZoneCount:Integer);
begin
  Badge.Color:=Color;Badge.Sex:=Sex;Badge.Bot:=Bot;
  ZoneBack.Exists:=Zone>=0;
  if Zone<0 then Exit;
  ZoneBack.Color:=TrainingZoneColor(Zone,ZoneCount);ZoneLabel.Caption:='Z'+IntToStr(Zone+1);
end;

procedure TRiderCard.SetLocalPalette(ProfileIndex:Integer);
var P:TRiderPanelPalette;
begin
  if LocalRiderCount<=1 then Exit;
  P:=RiderPanelPalette(ProfileIndex);Bg.Color:=P.DarkSurface;
  LblTop.Color:=P.AccentTextColor;
end;

procedure TRiderCard.SetData(const AName: string; ARouteDist, ASpeed: Single;
  APower, ACadence, AHR: Integer; ASelf: Boolean);
var DistStr: string;
begin
  IsSelf := ASelf;
  RouteDist := ARouteDist;

  if ASelf then
    DistStr := ''
  else if Abs(ARouteDist) < 1000 then
  begin
    if ARouteDist >= 0 then
      DistStr := Format('+%.0f m', [ARouteDist])
    else
      DistStr := Format('%.0f m', [ARouteDist]);
  end
  else begin
    if ARouteDist >= 0 then
      DistStr := Format(UiText('+%.2f km'), [ARouteDist / 1000])
    else
      DistStr := Format(UiText('%.2f km'), [ARouteDist / 1000]);
  end;

  if ASelf then
  begin
    LblTop.Caption := MenuEllipsis(AName,LblTop.Font,
      Math.Max(1,(Width-81)*UIScale))+UiText('  (you)');
    LblTop.Color := Vector4(0.3, 1.0, 0.3, 1);
    Bg.Color := Vector4(0.1, 0.25, 0.1, 0.9);
  end else begin
    LblTop.Caption := MenuEllipsis(AName,LblTop.Font,
      Math.Max(1,(Width-96)*UIScale))+'  '+DistStr;
    LblTop.Color := Vector4(1, 1, 1, 1);
    Bg.Color := Vector4(0.15, 0.15, 0.2, 0.85);
  end;

  LblBottom.Caption := Format('%.1f km/h  %d W',[ASpeed*3.6,APower]);
  LblBottom.Caption:=LblBottom.Caption+LineEnding+Format('%d rpm  %d bpm',[ACadence,AHR]);
end;

{ Apply physics params from the live bike instance to agent's TPhysicsState.
  (Раньше тот же JSON парсился заново через LoadBikeFromJSON ради пяти полей
  TAnimationComponent — лишний полный разбор и набор компонентов на каждый
  холодный старт. Те же параметры уже сидят в компонентах загруженного
  TBikeInstance; nil/отсутствие компонента = дефолты, как при старом
  фолбэке по исключению.) }
constructor TViewPlay.Create(AOwner: TComponent);
begin
  inherited;
  FTravelMode:=travelBicycle;
  FAtlasWorldShadows := True;
  DesignUrl := 'castle-data:/gameviewplay.castle-user-interface';
end;

procedure TViewPlay.ChangeTravelMode(Mode:TTravelMode);
begin
  if not TravelAvailable(Mode) or not SessionAlive or(FTravelMode=Mode)then Exit;
  { Keep the current world and position. Route following resumes only on an
    explicit route launch; changing vehicle must not snap back onto the FIT. }
  if FFocusMode then SetTrainingFocus(False);
  FTravelMode:=Mode;FFreeExplore:=True;ClearSimReplay;
  if HasActiveState then begin
    FActiveAvatarAgent.State.CurrentSpeed:=0;
    FActiveAvatarAgent.State.AppliedPowerWatts:=0;
    FActiveAvatarAgent.State.MovementVelocity:=Vector3(0,0,0);
    FActiveAvatarAgent.Physics.ResetTrackingAfterTeleport;
  end;
  ConfigureTravel;
end;
procedure TViewPlay.PrepareRouteTravel;
begin FFreeExplore:=False;FPointExplore:=False;FTravelMode:=travelBicycle end;
procedure TViewPlay.PrepareExploration(Lat,Lon:Double;Mode:TTravelMode);
begin
  if not TravelAvailable(Mode) then raise EArgumentException.Create('Transport is not available');
  if IsNan(Lat) or IsInfinite(Lat) or IsNan(Lon) or IsInfinite(Lon) or
    (Abs(Lat)>85) or (Abs(Lon)>180) then raise EArgumentException.Create('Invalid starting point');
  FreeAndNil(FNextDreamVisual);FreeAndNil(FNextDreamWorld);
  FFreeExplore:=True;FPointExplore:=True;FTravelMode:=Mode;
  FExploreStart:=TLatLon.Make(Lat,Lon);FCurrentFitPath:='';
end;
procedure TViewPlay.ResetRideToExploration;
begin ResetRideWorld('',nil,nil) end;
procedure TViewPlay.SetExploreInput(PowerAxis,Steer,WalkAxis:Single;OverrideInput:Boolean);
begin
  FExploreInputOverride:=OverrideInput;
  FExplorePowerAxis:=EnsureRange(PowerAxis,-1,1);FExploreSteer:=EnsureRange(Steer,-1,1);
  FExploreWalkAxis:=EnsureRange(WalkAxis,-1,1);
end;
procedure TViewPlay.ClickTouchCamera(Sender:TObject);
begin CycleCameraMode end;
function TViewPlay.TravelDiagnostics:TJSONObject;
var Stage,LoadError:string; LoadInfo:TJSONObject;
begin
  Result:=TJSONObject.Create(['mode',TravelIds[FTravelMode],'free',FFreeExplore,
    'point_start',FPointExplore,'keyboard_power',FKeyboardPower,'preparing',RidePreparationHeld]);
  Result.Add('keyboard_power_active',FKeyboardPowerActive);
  Result.Add('power_sensor_valid',(FBLEHud<>nil)and FBLEHud.ReadSensorPower.Valid);
  Result.Add('simulation_active',Assigned(DeviceService)and DeviceService.IsSimulationActive);
  Result.Add('input_override',FExploreInputOverride);
  Result.Add('camera_mode',Ord(FCameraMode));
  if FTouchControls<>nil then begin
    Result.Add('touch_controls',FTouchControls.Exists);
    Result.Add('touch_x',FTouchControls.Movement.X);
    Result.Add('touch_y',FTouchControls.Movement.Y);
    Result.Add('touch_power_axis',FTouchControls.PowerAxis);
    Result.Add('touch_vertical_axis',FTouchControls.VerticalAxis);
  end;
  if FOsmStreaming<>nil then begin
    LoadInfo:=TJSONObject.Create;Result.Add('loading',LoadInfo);
    Stage:=FOsmStreaming.RouteStartGroundStatus(LoadError,LoadInfo);
    Result.Add('loading_stage',Stage);Result.Add('loading_error',LoadError);
  end;
  if FRideMap<>nil then Result.Add('ride_map',FRideMap.Diagnostics);
  Result.Add('ride_panel_collapsed',FRidePanelCollapsed);
  Result.Add('walking_camera',WalkingCameraActive);
  if WalkingCameraActive then begin
    Result.Add('camera_overview',FWalkingCam.Overview);
    Result.Add('camera_still_seconds',FWalkingCam.StillTime);
  end;
  if Container<>nil then begin
    Result.Add('focused',Container.Focused);
    Result.Add('front_view',Container.FrontView=Self);
    Result.Add('input_captured',Container.ForceCaptureInput<>nil);
  end;
  if HasActiveState then begin
    Result.Add('x',FActiveAvatarAgent.State.WorldPosition.X);
    Result.Add('y',FActiveAvatarAgent.State.WorldPosition.Y);
    Result.Add('z',FActiveAvatarAgent.State.WorldPosition.Z);
    Result.Add('speed',FActiveAvatarAgent.State.CurrentSpeed);
    Result.Add('distance',FActiveAvatarAgent.State.CumulativeDistance);
    Result.Add('steer',FActiveAvatarAgent.State.TravelSteering);
    Result.Add('off_road',FActiveAvatarAgent.State.TravelOffRoad);
    Result.Add('route_excursion',FRouteExcursion);
    if FRoadGuidance<>nil then begin
      Result.Add('on_road',FRoadGuidance.OnRoad);
      Result.Add('road_following',FRoadGuidance.Following);
      Result.Add('road_way',FRoadGuidance.WayId);
      Result.Add('pending_turn',FRoadGuidance.PendingTurn);
    end;
    if FRouteReturn<>nil then Result.Add('return_distance',FRouteReturn.Distance);
    Result.Add('hardware_steering',FHardwareSteering);
    Result.Add('hardware_steer_axis',FHardwareSteer);
    Result.Add('lane_offset',FActiveAvatarAgent.State.LaneOffset);
    Result.Add('ground_turn_stage',Ord(FActiveAvatarAgent.State.GroundTurn.Stage));
    Result.Add('ground_turn_blend',FActiveAvatarAgent.State.GroundTurn.Frame.Blend);
    Result.Add('bike_lift',FActiveAvatarAgent.State.GroundTurn.Frame.BikeLift);
    Result.Add('forward_x',FActiveAvatarAgent.State.ForwardDir.X);
    Result.Add('forward_z',FActiveAvatarAgent.State.ForwardDir.Z);
    Result.Add('camera_y',MainViewport.Camera.Translation.Y);
    Result.Add('avatar_visible',(FBikeInstance<>nil)and FBikeInstance.Group.Exists);
    Result.Add('pedal_catamaran',(FBikeInstance<>nil)and FBikeInstance.OnCatamaran);
    Result.Add('surface_height',FActiveAvatarAgent.State.LastGroundY);
    Result.Add('shared_character',(FBikeInstance<>nil)and(FBikeInstance.CharacterActor<>nil));
    if(FBikeInstance<>nil)and(FBikeInstance.CharacterActor<>nil)then
      Result.Add('character_frames',Int64(FBikeInstance.CharacterActor.PublishedFrames));
  end;
end;
procedure TViewPlay.ConfigureTravel;
var I:Integer;R:TLocalRiderRuntime;
begin
  if FRoadGuidance=nil then FRoadGuidance:=TRoadGuidance.Create;
  FRoadGuidance.Reset;FRoadRefresh:=0;FExplicitTurnTime:=0;FLastManualTurn:=0;
  FManualSteerIntent:=0;FSteeringIntentHold:=0;
  FRouteExcursion:=False;FLeftRouteCorridor:=False;FReturnDwell:=0;
  if FRouteReturn<>nil then FRouteReturn.Hide;
  if FTouchControls<>nil then FTouchControls.Reset;
  FKeyboardPower:=0;FExploreInputOverride:=False;
  FExploreLoadHintTick:=0;FExploreLoadHint:='';
  FKeyboardPowerSelected:=False;FKeyboardPowerActive:=False;
  FWalkHold:=Default(THeldMovement);
  if FWalkingCam<>nil then FWalkingCam.Reset;
  if FBLEHud<>nil then begin FBLEHud.ManualPower:=-1;FBLEHud.ManualCadence:=0 end;
  if HasActiveState then begin
    FActiveAvatarAgent.State.FreeTravel:=FFreeExplore;
    FActiveAvatarAgent.State.TravelOffRoad:=False;
    FActiveAvatarAgent.State.Walking:=FTravelMode=travelWalk;
    FActiveAvatarAgent.State.TravelSteering:=0;
    FActiveAvatarAgent.State.GroundTurn:=Default(TGroundTurnState);
    FActiveAvatarAgent.State.TravelBrake:=0;
    FActiveAvatarAgent.State.TravelTargetSpeed:=0;
    ApplyWheelProbeFromBike;
    if FTravelMode=travelWalk then FActiveAvatarAgent.Physics.SetWheelProbeHalfSpan(0.18);
    if FFreeExplore then begin
      FActiveAvatarAgent.State.TrafficMoveConstraint:=nil;
      FActiveAvatarAgent.State.TrafficHeadingConstraint:=nil;
      FActiveAvatarAgent.State.LaneOffset:=0;
      FActiveAvatarAgent.State.SlopeQuery:=FActiveAvatarAgent.State.GroundQuery;
    end;
  end;
  if FLocalBots<>nil then FLocalBots.SetRenderEnabled(FPerfRiders and LocalBotsParticipate);
  if FRemoteRiders<>nil then FRemoteRiders.SetRidersVisible(FPerfRiders and not FFreeExplore);
  if FBikeInstance<>nil then begin
    FBikeInstance.GroundTurn:=Default(TGroundTurnFrame);
    FBikeInstance.OnFoot:=FTravelMode=travelWalk;
    FBikeInstance.Group.Exists:=FPerfRiders and(FTravelMode<>travelFlight);
    if FTravelMode=travelWalk then FBikeInstance.AnimateOnFoot(0,0,Pi/2);
    FBikeInstance.PublishCharacterDefinition;FBikeInstance.CommitCharacter;
  end;
  if FFreeExplore then begin
    FActivePlayerController.SetDesiredPower(0);FActivePlayerController.SetAutoMove(False);
    if FTravelMode=travelFlight then begin
      SetCameraMode(pcmFree);
      if HasActiveState then MainViewport.Camera.SetView(
        FActiveAvatarAgent.State.WorldPosition+Vector3(0,12,10),
        Vector3(0,-0.25,-1).Normalize,Vector3(0,1,0));
    end
    else begin
      SetCameraMode(pcmThirdPerson);
      if FTravelMode<>travelWalk then SetChaseCamera(True,4.5,2.0,0,1.0);
    end;
  end else SetCameraMode(pcmCinematic);
  if FExploreHint=nil then begin
    FExploreHint:=TMenuLabel.Create(FreeAtStop);FExploreHint.Name:='ExploreControls';
    FExploreHint.FontSize:=14;FExploreHint.Color:=White;FExploreHint.MaxWidth:=850;
    FExploreHint.Anchor(hpMiddle);FExploreHint.Anchor(vpBottom,16);InsertFront(FExploreHint);
  end;
  FExploreHint.Exists:=FFreeExplore;
  if FRideMetricsHud<>nil then FRideMetricsHud.Exists:=FTravelMode=travelBicycle;
  if FFocusButton<>nil then FFocusButton.Exists:=FTravelMode=travelBicycle;
  if (FTravelMode<>travelBicycle) and(FWorkoutHud<>nil) then begin
    FWorkoutHud.ReleaseTrainer;WorkoutPlayer.Stop;FWorkoutHud.Exists:=False;
  end;
  for I:=1 to High(FLocalRiders)do begin
    R:=FLocalRiders[I];
    R.Agent.State.FreeTravel:=FFreeExplore;
    R.Agent.State.TravelOffRoad:=False;R.Agent.State.Walking:=FTravelMode=travelWalk;
    R.Agent.State.TravelSteering:=0;R.Agent.State.TravelBrake:=0;
    R.Agent.State.TravelTargetSpeed:=0;
    R.Agent.State.GroundTurn:=Default(TGroundTurnState);
    R.SyncBikeFit;
    if FTravelMode=travelWalk then R.Agent.Physics.SetWheelProbeHalfSpan(0.18);
    RegisterTrafficAgent(FLaneManager,R.Agent);
    if FFreeExplore then R.Agent.State.SlopeQuery:=R.Agent.State.GroundQuery;
    R.Bike.GroundTurn:=Default(TGroundTurnFrame);R.Bike.OnFoot:=FTravelMode=travelWalk;
    R.Bike.Group.Exists:=FPerfRiders and(FTravelMode<>travelFlight);
    R.Metrics.Exists:=FTravelMode=travelBicycle;
    if FTravelMode<>travelBicycle then begin
      R.Controller.SetDesiredPower(0);R.Controller.SetAutoMove(False);
      R.WorkoutHud.ReleaseTrainer;R.Workout.Stop;R.WorkoutHud.Exists:=False;
      if FTravelMode=travelWalk then R.Bike.AnimateOnFoot(0,0,Pi/2);
    end;
    R.Bike.PublishCharacterDefinition;R.Bike.CommitCharacter;
  end;
end;
{$I GameTravelRoads.inc}

procedure TViewPlay.UpdateTravelInput(Dt:Single;AllowInput:Boolean);
var PowerAxis,Steer,WalkAxis,WalkStart,SteeringAxisValue:Single;KeyState:TKeysPressed;
  SteeringTurn,ManualTurn:Integer;
  Sensor,Simulated,AllowManualPower,Fast,SimPaused:Boolean;SimCurrent,SimTotal:Integer;
  LoadStage,LoadError:string;
  Touch,Look:TVector2;CanInput,TouchSteering:Boolean;
begin
  if not HasActiveState then begin FWalkHold:=Default(THeldMovement);Exit end;
  Sensor:=(FBLEHud<>nil)and FBLEHud.ReadSensorPower.Valid and(FTravelMode=travelBicycle);
  Simulated:=Assigned(DeviceService)and DeviceService.IsSimulationActive;
  { A missing sample during a workout must not select keyboard power,
    brake the rider or suspend the live recording clock. }
  AllowManualPower:=(FTravelMode=travelBicycle) and WorkoutPlayer.AllowsKeyboardPower and
    (Simulated or not Sensor);
  CanInput:=AllowInput and (Container<>nil) and (Container.FrontView=Self) and
    Container.Focused and (Container.ForceCaptureInput=nil) and not RidePreparationHeld and not FFocusMode;
  if FTouchControls<>nil then begin
    FTouchControls.Configure(FTravelMode,CanInput,
      (FCameraMode=pcmFree) or (FTravelMode<>travelBicycle) or AllowManualPower,FCameraMode=pcmFree);
    Look:=FTouchControls.TakeLook;
    if CanInput and FSimCameraReplaying and
      (((FCameraMode=pcmFree)and(FTouchControls.Movement.LengthSqr>0)) or
       ((FCameraMode in [pcmFree,pcmThirdPerson])and(Look.LengthSqr>0))) then begin
      { Keep the finger that took over the camera captured. }
      FSimCameraReplaying:=False;
      FChaseCamActive:=False;
      ApplyCameraMode(True);
    end;
    if CanInput and (Look.LengthSqr>0) then begin
      if (FCameraMode=pcmFree) and (FFreeCam<>nil) then
        FFreeCam.MouseDragRotate(Look.X,Look.Y)
      else if WalkingCameraActive then FWalkingCam.DragOrbit(Look)
      else if FCameraMode=pcmThirdPerson then begin
        FChaseCamActive:=False;FCamera.DragRotate(Look,FActiveAvatarAgent);
      end;
    end;
  end;
  PowerAxis:=0;Steer:=0;WalkAxis:=0;Fast:=False;TouchSteering:=False;
  if FExploreInputOverride then begin
    PowerAxis:=FExplorePowerAxis;Steer:=FExploreSteer;WalkAxis:=FExploreWalkAxis;
  end else if CanInput and(Container<>nil)and(Container.FrontView=Self)and
    Container.Focused and(Container.ForceCaptureInput=nil)and(FCameraMode<>pcmFree)then begin
    KeyState:=Container.Pressed;
    if KeyState[keyW]or KeyState[keyArrowUp]or KeyState[keyEqual]or KeyState[keyNumpadPlus]then PowerAxis:=1;
    if KeyState[keyS]or KeyState[keyArrowDown]or KeyState[keyMinus]or KeyState[keyNumpadMinus]then PowerAxis:=-1;
    if KeyState[keyA]or KeyState[keyArrowLeft]then Steer:=1;
    if KeyState[keyD]or KeyState[keyArrowRight]then Steer:=Steer-1;
    if KeyState[keyW]or KeyState[keyArrowUp]then WalkAxis:=1;
    if KeyState[keyS]or KeyState[keyArrowDown]then WalkAxis:=-1;
    Fast:=KeyState[keyShift];
    if (FTouchControls<>nil) and FTouchControls.Exists then begin
      Touch:=FTouchControls.Movement;
      TouchSteering:=Abs(Touch.X)>0.01;
      Steer:=EnsureRange(Steer-Touch.X,-1,1);
      WalkAxis:=EnsureRange(WalkAxis+Touch.Y,-1,1);
      PowerAxis:=EnsureRange(PowerAxis+FTouchControls.PowerAxis,-1,1);
      Fast:=Fast or FTouchControls.Fast;
      if FTouchControls.Braking then FKeyboardPower:=0;
    end;
  end;
  ManualTurn:=0;if Abs(Steer)>0.25 then ManualTurn:=Sign(Steer);
  SteeringTurn:=0;SteeringAxisValue:=0;
  FHardwareSteering:=(FTravelMode in[travelBicycle,travelWalk]) and not FExploreInputOverride and
    CanInput and Assigned(DeviceService) and
    DeviceService.ReadSteeringInput(SteeringAxisValue,SteeringTurn);
  if FHardwareSteering then
  begin
    FHardwareSteer:=SmoothSteering(FHardwareSteer,SteeringAxisValue,Dt);
    Steer:=EnsureRange(Steer+FHardwareSteer,-1,1);
  end else FHardwareSteer:=0;
  if not CanInput and not FExploreInputOverride and Assigned(DeviceService)then
    DeviceService.ResetSteeringInput;
  if(ManualTurn<>0)and(ManualTurn<>FLastManualTurn)then SteeringTurn:=ManualTurn;
  FLastManualTurn:=ManualTurn;
  { Keep the user's combined intent before road assistance replaces Steer.
    A connected neutral controller permits rejoin; an active axis/button does not. }
  FManualSteerIntent:=Steer;
  if(Abs(Steer)>=0.15)or(SteeringTurn<>0)then FSteeringIntentHold:=1.25
  else FSteeringIntentHold:=Math.Max(0,FSteeringIntentHold-Dt);
  Steer:=GuideTravel(Dt,Steer,SteeringTurn);
  if FLaneManager<>nil then
    FLaneManager.SetSteering(FLocalLaneHandle,(FHardwareSteering or TouchSteering) and not FFreeExplore,Steer);
  if not FFreeExplore then begin Steer:=0;WalkAxis:=0 end;
  FActiveAvatarAgent.State.TravelSteering:=Steer;
  if (FTravelMode<>travelWalk)or RidePreparationHeld then WalkAxis:=0;
  if WalkAxis>0 then begin
    WalkStart:=1.4;if Fast then WalkStart:=3.6;
    FActiveAvatarAgent.State.TravelTargetSpeed:=HeldMovementSpeed(FWalkHold,WalkAxis,Dt,WalkStart,5.5,6);
  end else begin
    FWalkHold:=Default(THeldMovement);
    WalkStart:=1.4;if Fast then WalkStart:=2.0;
    FActiveAvatarAgent.State.TravelTargetSpeed:=WalkAxis*WalkStart;
  end;
  if Simulated and FKeyboardPowerSelected then begin
    DeviceService.SimPlayerInfo(SimPaused,SimCurrent,SimTotal);
    if not SimPaused then FKeyboardPowerSelected:=False; { explicit FIT resume }
  end;
  { In a free ride explicit keyboard input can take over FIT playback. }
  if not AllowManualPower then begin
    FKeyboardPowerSelected:=False;FKeyboardPower:=0;
  end
  else if (PowerAxis<>0)and not RidePreparationHeld then begin
    if Simulated and not FKeyboardPowerSelected then begin
      DeviceService.SimSetPaused(True);ClearSimReplay;
    end;
    FKeyboardPowerSelected:=True;
  end;
  FKeyboardPowerActive:=AllowManualPower and (not Simulated or FKeyboardPowerSelected);
  if FKeyboardPowerActive then begin
    FKeyboardPower:=KeyboardPower(FKeyboardPower,PowerAxis,Dt);
    FActivePlayerController.SetDesiredPower(FKeyboardPower);
    FActiveAvatarAgent.State.AppliedPowerWatts:=FKeyboardPower;
  end;
  if FTravelMode<>travelBicycle then begin
    FKeyboardPower:=0;FActivePlayerController.SetDesiredPower(0);
    FActiveAvatarAgent.State.AppliedPowerWatts:=0;
  end;
  if FKeyboardPowerActive and(FKeyboardPower<=0)then
    FActiveAvatarAgent.State.TravelBrake:=3
  else FActiveAvatarAgent.State.TravelBrake:=0;
  FBLEHud.ManualPower:=-1;FBLEHud.ManualCadence:=0;
  if FKeyboardPowerActive then begin
    FBLEHud.ManualPower:=FKeyboardPower;
    if FKeyboardPower>0 then FBLEHud.ManualCadence:=EnsureRange(55+FKeyboardPower*0.1,55,115);
  end;
  if FFreeExplore or FKeyboardPowerActive then
    FActivePlayerController.SetAutoMove(not RidePreparationHeld and(FTravelMode<>travelFlight));
  FExploreHint.Exists:=FFreeExplore or FKeyboardPowerActive;
  if (FTouchControls<>nil) and FTouchControls.Supported then FExploreHint.Exists:=FOsmPrepHold;
  if FOsmPrepHold then begin
    if GetTickCount64>=FExploreLoadHintTick then begin
      FExploreLoadHintTick:=GetTickCount64+500;
      FExploreLoadHint:=UiText('Loading the ground at the selected point...');
      if FOsmStreaming<>nil then begin
        LoadStage:=FOsmStreaming.RouteStartGroundStatus(LoadError);
        if LoadError<>'' then FExploreLoadHint:=UiText('Map loading failed. Retrying automatically; Esc opens the menu.')+LineEnding+LoadError
        else if LoadStage<>'' then FExploreLoadHint:=FExploreLoadHint+LineEnding+LoadStage;
      end;
    end;
    FExploreHint.Caption:=FExploreLoadHint;
  end
  else case FTravelMode of
    travelWalk:FExploreHint.Caption:=UiText('Walk: W/S or arrows; A/D to turn; hold forward to run; Shift to speed up');
    travelFlight:FExploreHint.Caption:=UiText('Fly: WASD, Q/E for height; hold to accelerate; drag to look');
    else begin
      if FFreeExplore then FExploreHint.Caption:=UiText('Steer: A/D or arrows. Power: W/S or +/-. Zero power brakes.')
      else FExploreHint.Caption:=UiText('Following route. Power: W/S or +/-. Keyboard riding is not recorded.');
      FExploreHint.Caption:=FExploreHint.Caption+'  '+IntToStr(Round(FActiveAvatarAgent.State.AppliedPowerWatts))+' W';
    end;
  end;
end;

procedure TViewPlay.LoadAgentPath(APath: TGamePath);
var Widths:array of Single;I:Integer;
begin
  if APath = nil then Exit;
  if FDreamWorld<>nil then begin
    SetLength(Widths,Length(FDreamWorld.Points));
    for I:=0 to High(Widths)do Widths[I]:=FDreamWorld.Width;
    APath.SetLevelScene(nil);APath.LoadFromMemory(FDreamWorld.Points,Widths);Exit;
  end;
  { Стриминговый (FIT) режим: точки пути берём напрямую из FIT-маршрута
    через стриминговую обёртку — без промежуточного road-INI. Для
    нестриминговой карты путь читается из дорожного файла-ассета. }
  if Assigned(FOsmStreaming) and FOsmStreaming.Active then
  begin
    { Точки из LoadAvatarPath — УЖЕ мировые (проекция сессии = проекция
      тайлов). Отвязываем путь от сцены уровня: иначе TGamePath прогонит
      мировые точки через SceneLevel.LocalToWorld (наследие road-INI) и
      любой ненулевой трансформ сцены из дизайна уведёт путь и старт
      райдера в сторону от коридора тайлов. CopyTo переносит nil дальше
      (оффлайн-бот, удалённые райдеры получают ту же отвязку). }
    APath.SetLevelScene(nil);
    FOsmStreaming.LoadAvatarPath(APath, FOsmStreaming.SnapReady);
  end
  else if FCurrentFitPath <> '' then
    { Выбран FIT, но стриминг не поднялся (StartFromFit не удался /
      сессия умерла). Прежний тихий фолбэк на дефолтный road-INI сажал
      райдера на путь дефолтной карты ПОСРЕДИ ПУСТОТЫ (террейн-то уже
      очищен под стриминг) и маскировал реальную ошибку. Теперь путь
      оставляем пустым (PointCount=0 → InitializeAtStart/движение не
      стартуют) и громко пишем в лог. }
    Logger.Info('[ViewPlay] ОШИБКА: выбран FIT (' + FCurrentFitPath
      + '), но стриминг неактивен — путь велосипедиста НЕ загружен '
      + '(фолбэк на road-INI отключён, он маскировал ошибку)')
  else
    APath.LoadRoadPoints(FRoadPointsFileNameLocal);
end;

procedure TViewPlay.StartWorkoutForAll(Plan:TWorkoutFile;Reference:Double);
var I:Integer;Watts:Double;
begin
  if Plan=nil then Exit;
  for I:=0 to Max(0,Length(FLocalRiders)-1)do begin
    Watts:=Reference;if(I>0)and(Watts>0)then Watts:=EffectiveRiderProfile(I).FtpW;
    WorkoutPlayerForRider(I).Start(Plan,Watts,Watts>0,Watts>0);
    RideHistoryForRider(I).SetWorkout(Plan.Name,Plan.Url);
  end;
end;

function TViewPlay.RiderBike(Index:Integer):TBikeInstance;
begin
  Result:=nil;if(Index>=0)and(Index<Length(FLocalRiders))then Result:=FLocalRiders[Index].Bike
  else if Index=0 then Result:=FBikeInstance;
end;
function TViewPlay.RiderAgent(Index:Integer):TPhysicalAgent;
begin
  Result:=nil;if(Index>=0)and(Index<Length(FLocalRiders))then Result:=FLocalRiders[Index].Agent
  else if Index=0 then Result:=FActiveAvatarAgent;
end;
function TViewPlay.RiderCadence(Index:Integer):Single;
begin
  Result:=0;if(Index>=0)and(Index<Length(FLocalRiders))then Result:=FLocalRiders[Index].Hud.BLEData.InstantCadence
  else if Index=0 then Result:=RideCadence;
end;
function TViewPlay.RiderSpeed(Index:Integer):Single;
var A:TPhysicalAgent;
begin A:=RiderAgent(Index);Result:=0;if A<>nil then Result:=A.State.CurrentSpeed end;
procedure TViewPlay.LocalBikeFitChanged(Index:Integer);
begin
  if(Index>=0)and(Index<Length(FLocalRiders))then FLocalRiders[Index].SyncBikeFit
  else if Index=0 then BikeFitChanged;
  if(Index=0)and(FPrimaryPublisher<>nil)then FPrimaryPublisher.PublishBikeConfig(RiderBike(0))
  else if(Index>0)and(Index<Length(FLocalRiders))and(FLocalRiders[Index].Publisher<>nil)then
    FLocalRiders[Index].Publisher.PublishBikeConfig(RiderBike(Index));
end;

function TViewPlay.LocalRiderSeconds(Index:Integer;SimSeconds,RealSeconds:Single):Single;
begin
  if(Index>0)and DeviceService.IsSimulationActive then Result:=RealSeconds
  else Result:=SimSeconds;
end;

procedure TViewPlay.SetupLocalParticipants;
var I:Integer;Title,WorldId:String;
begin
  if Length(FLocalRiders)>0 then Exit;
  SetLength(FLocalRiders,LocalRiderCount);SetLength(FLocalCameraAgents,LocalRiderCount);
  SetLength(FLocalRiderPositions,LocalRiderCount);
  FBrakeBatteries:=TBrakeBatteries.CreateForRiders(FreeAtStop,Length(FLocalRiders));
  MainViewport.Items.Add(FBrakeBatteries);
  FLocalRiders[0]:=TLocalRiderRuntime.Create(0);
  FLocalRiders[0].Bind(FActiveAvatarAgent,FActivePlayerController,FBikeInstance,FPoseManager,
    FBLEHud,FRideMetricsHud,FWorkoutHud);
  FLocalRiders[0].Publisher:=FPrimaryPublisher;
  FLocalCameraAgents[0]:=FActiveAvatarAgent;
  FRideMetricsHud.SetGridSlot(0,LocalRiderCount);
  Title:=ChangeFileExt(ExtractFileName(FCurrentFitPath),'');WorldId:='';
  if FDreamWorld<>nil then begin Title:=FDreamWorld.DisplayTitle(UiLanguage);WorldId:=FDreamWorld.Id end;
  if Title=''then Title:=UiText('Free ride');
  for I:=1 to High(FLocalRiders)do begin
    FLocalRiders[I]:=TLocalRiderRuntime.Create(I);
    FLocalRiders[I].CreateParticipant(FreeAtStop,Self,MainViewport,SceneLevel,
      FOfflineWorld,FActiveAvatarAgent,LocalRiderCount,FTravelMode=travelWalk);
    FLocalCameraAgents[I]:=FLocalRiders[I].Agent;
    ApplyGroundQueryToAgent(FLocalRiders[I].Agent);
    ApplyWorldSunToBikeShadow(FLocalRiders[I].Bike);
    if UseSharedRiderShadows then FLocalRiders[I].Bike.ShadowMode:=bsmNone
    else FLocalRiders[I].Bike.ShadowMode:=bsmCGE;
    FLocalRiders[I].Bike.SetOnFoot(FTravelMode=travelWalk);
    RegisterTrafficAgent(FLaneManager,FLocalRiders[I].Agent);
    FLocalRiders[I].BeginRide(Title,FCurrentFitPath,WorldId,True);
  end;
end;

procedure TViewPlay.SyncLocalParticipantPaths;
var I:Integer;
begin
  if not HasActiveState then Exit;
  for I:=1 to High(FLocalRiders)do begin
    FActiveAvatarAgent.Path.CopyTo(FLocalRiders[I].Agent.Path);
    ApplyGroundQueryToAgent(FLocalRiders[I].Agent);
    if FLocalRiders[I].Publisher<>nil then FLocalRiders[I].Publisher.RefreshPreparedPath;
  end;
end;

procedure TViewPlay.ConnectLocalParticipants;
var I,N:Integer;Rooms:TRideRooms;Info,Primary:TRideRoomInfo;WorldId:String;
  Ids:array of Integer;R:TLocalRiderRuntime;Receiver:TRemoteRidersManager;
begin
  if Length(FLocalRiders)<2 then Exit;
  for I:=1 to High(FLocalRiders)do RideRooms(I).Update;
  if not ClientCanUseOnlineServices(False)then Exit;
  WorldId:='';if FDreamWorld<>nil then WorldId:=FDreamWorld.Id;
  Primary:=RideRooms(0).Info;
  for I:=1 to High(FLocalRiders)do begin
    R:=FLocalRiders[I];if R.Ended then Continue;
    Rooms:=RideRooms(I);
    if not Rooms.Busy and not Rooms.Active then begin
      if RideRooms(0).MatchesRide(FCurrentFitPath,WorldId)then begin
        if(Primary.SessionToken='')or Primary.InviteSession then begin
          if GetTickCount64>=R.RoomRetryAt then begin
            R.RoomRetryAt:=GetTickCount64+15000;
            Rooms.Join(Primary.Code,FCurrentFitPath);
          end;
        end
        else Rooms.AutoJoin(FCurrentFitPath,(FTravelMode=travelBicycle)and R.Devices.HasControlDevice);
      end else if(WorldId='')and(FTravelMode=travelBicycle)then
        Rooms.AutoJoin(FCurrentFitPath,R.Devices.HasControlDevice);
    end;
    if not Rooms.MatchesRide(FCurrentFitPath,WorldId)then begin
      if R.Publisher<>nil then R.Publisher.StopRelay;Continue;
    end;
    Info:=Rooms.Info;
    if R.Publisher=nil then begin
      R.Publisher:=TRemoteRidersManager.Create(FreeAtStop,I);R.Publisher.ReceiveEnabled:=False;
      R.Publisher.Setup(MainViewport,SceneLevel,R.Agent.Actor.Transform,R.Agent.Path);
      R.Publisher.SetLaneManager(FLaneManager,FLaneManager.FindRider(R.Agent));
      R.Publisher.SetRidersVisible(FPerfRiders and not FFreeExplore);
      R.Publisher.SetAnimationEnabled(FPerfAnim);
      ConfigureRemoteLighting(R.Publisher);
    end;
    if(R.Publisher.RideClient=nil)or(R.Publisher.RideClient.LocalRiderId<>Info.RiderId)or
      (R.Publisher.RideClient.ServerUrl<>Info.RelayUrl)then
      R.Publisher.StartRelay(Info.RelayUrl,ResolveActiveBikeJsonUrl(I),BikeJsonFileName2,
        True,Info.RiderId,LocalRider(I).DisplayName,Info.SessionToken,R.Bike);
    if R.Publisher.RideClient<>nil then Rooms.RelayError:=R.Publisher.RideClient.LastError;
  end;
  SetLength(Ids,Length(FLocalRiders));N:=0;
  if(FPrimaryPublisher<>nil)and(FPrimaryPublisher.RideClient<>nil)then begin
    Ids[N]:=FPrimaryPublisher.RideClient.LocalRiderId;Inc(N);
  end;
  for I:=1 to High(FLocalRiders)do if(FLocalRiders[I].Publisher<>nil)and
    (FLocalRiders[I].Publisher.RideClient<>nil)then begin
      Ids[N]:=FLocalRiders[I].Publisher.RideClient.LocalRiderId;Inc(N);
    end;
  SetLength(Ids,N);FPrimaryPublisher.SetLocalRiderIds(Ids);
  for I:=1 to High(FLocalRiders)do if FLocalRiders[I].Publisher<>nil then
    FLocalRiders[I].Publisher.SetLocalRiderIds(Ids);
  Receiver:=FPrimaryPublisher;
  if Receiver.RideClient=nil then
    for I:=1 to High(FLocalRiders)do if(FLocalRiders[I].Publisher<>nil)and
      (FLocalRiders[I].Publisher.RideClient<>nil)then begin Receiver:=FLocalRiders[I].Publisher;Break end;
  { A guest primary may have no eligible trainer while another local rider
    joins the public route. Receive that room once, without publishing the
    primary rider under somebody else's identity. }
  FRemoteRiders:=Receiver;
  FPrimaryPublisher.ReceiveEnabled:=Receiver=FPrimaryPublisher;
  for I:=1 to High(FLocalRiders)do if FLocalRiders[I].Publisher<>nil then
    FLocalRiders[I].Publisher.ReceiveEnabled:=Receiver=FLocalRiders[I].Publisher;
  if Receiver.RideClient<>nil then Receiver.RideClient.OnRiderCountChanged:=@RiderCountChanged;
end;

procedure TViewPlay.SetupOfflineWorld;
begin
  Logger.Info('[ViewPlay] ' + '>>> SetupOfflineWorld START');
  FOfflineController := nil;
  FreeAndNil(FOfflineWorld);

  FOfflineWorld := TGameWorld.Create;
  FOfflineWorld.Name := 'OfflineWorld';
  FOfflineWorld.SetOfflineMode;

  FOfflineController := TPlayerAgentController.Create;

  FOfflineAvatar := TPhysicalAgent.Create(FreeAtStop);
  FOfflineAvatar.Name := 'OfflineAvatar';
  FOfflineAvatar.SetupActor(
    AvatarTransform,
    SceneAvatar,
    AvatarRigidBody,
    MainViewport,
    ThirdPersonNavigation,
    SceneLevel
  );
  FOfflineAvatar.SetController(FOfflineController);
  LoadAgentPath(FOfflineAvatar.Path);
  FOfflineAvatar.RecreatePhysics(pmKinematicCurrent);
  FOfflineAvatar.State.WheelContactAtOrigin := True;   { байк стоит на колёсах в Y=0 своего кадра }
  ApplyBikePhysicsToAgent(FBikeInstance, FOfflineAvatar,True);
  FOfflineAvatar.Initialize;
  FOfflineAvatar.CreateDebugSpheres;
  FOfflineAvatar.NetworkAuthority := naLocalOnly;

  FOfflineWorld.Avatar := FOfflineAvatar;
  FOfflineWorld.AddAgent(FOfflineAvatar);
  FOfflineWorld.RegisterAgentInNetwork(FOfflineAvatar);

  if FOfflineAvatar.Path.PointCount >= 2 then
  begin
    FOfflineAvatar.InitializeAtStart;
    Logger.Info('[Path] ' + 'Loaded ' + IntToStr(FOfflineAvatar.Path.PointCount) + ' points.');
  end;

  Logger.Info('[ViewPlay] ' + '  SetupOfflineWorld: about to call CreateLocalBotCompany');
  CreateLocalBotCompany;
  Logger.Info('[ViewPlay] ' + '<<< SetupOfflineWorld END');
end;

procedure TViewPlay.ApplyGroundQueryToAgent(AAgent: TPhysicalAgent);
begin
  { Стриминговая карта Osm3d: тайлы без коллизий — физике любого
    райдера (велосипедист, оффлайн-бот) нужен прямой провайдер высоты
    вместо raycast-а. No-op для нестриминговых карт. }
  if not Assigned(AAgent) then Exit;
  if not Assigned(AAgent.State) then Exit;
  AAgent.WaterRide.Reset;
  AAgent.State.GroundQuery := nil;
  AAgent.State.EntryGroundQuery:=nil;
  AAgent.State.WheelSurface:=Default(TWheelSurface);
  AAgent.State.TraversableGroundQuery := nil;
  AAgent.State.PositionConstraint := nil;
  AAgent.State.SlopeQuery := nil;
  if FDreamWorld<>nil then begin
    if FTravelMode=travelBicycle then begin
      AAgent.State.GroundQuery:=@FDreamWorld.RidingGroundNearYAt;
      AAgent.State.SlopeQuery:=@FDreamWorld.RidingGroundNearYAt;
    end else begin
      AAgent.State.GroundQuery:=@FDreamWorld.GroundNearYAt;
      AAgent.State.SlopeQuery:=@FDreamWorld.GroundNearYAt;
    end;
    Exit;
  end;
  if not Assigned(FOsmStreaming) then Exit;
  if not FOsmStreaming.Active then Exit;

  AAgent.State.PositionConstraint := {$ifdef FPC}@{$endif} FOsmStreaming.BuildingBodyMove;
  AAgent.State.EntryGroundQuery:=@FOsmStreaming.EntryGroundAt;
  AAgent.State.TraversableGroundQuery:=@FOsmStreaming.TraversableGroundNearYAt;
  AAgent.State.WheelSurface:=FOsmStreaming.WheelSurface;
  AAgent.State.GroundQuery :=
    {$ifdef FPC}@{$endif} FOsmStreaming.GroundNearYAt;
  { Уклон для ускорений/FTMS — с поправкой FIT-слоя (мосты/настил/
    нивелированный профиль); колёса остаются на видимом меше. }
  AAgent.State.SlopeQuery :=
    {$ifdef FPC}@{$endif} FOsmStreaming.GroundNearYCorrAt;
end;

procedure TViewPlay.ApplyStreamingGroundQuery;
begin
  ApplyGroundQueryToAgent(FActiveAvatarAgent);
  if Assigned(FCinematicCam) then begin
    FCinematicCam.GroundQuery := nil;
    if FDreamWorld<>nil then FCinematicCam.GroundQuery:=@FDreamWorld.RidingGroundNearYAt;
  end;
  { Ground height for cinematic camera (same provider as rider physics).
    BuildingResolve is intentionally NOT wired here: TCinematicCamera has
    only GroundQuery; XZ building push for cam must be designed separately
    so it does not thrash look-at yaw. }
  if Assigned(FCinematicCam) and Assigned(FOsmStreaming)
     and FOsmStreaming.Active then
    FCinematicCam.GroundQuery :=
      {$ifdef FPC}@{$endif} FOsmStreaming.GroundNearYAt;
  if Assigned(FOsmStreaming) and FOsmStreaming.Active then
    Logger.Info('[ViewPlay] ' + 'StreamingMap: провайдер высоты подключён '
      + 'к физике велосипедиста (+ cinematic GroundQuery)');
end;

procedure TViewPlay.CheckOsmRouteSnap;
begin
  { ApplySnapWidthsAndLanes publishes the prepared riding path once, before
    the start hold is released. No independent mid-ride raw/snap swap. }
  if Assigned(FOsmStreaming) and FOsmStreaming.SnapReady then
    FOsmSnapApplied:=True;
end;

procedure TViewPlay.ApplySnapWidthsAndLanes;
var
  Path: TGamePath;
  N, I: Integer;
  WD, WW: array of Single;
  Pts: array of TVector3;
begin
  if FOsmWidthsApplied then Exit;
  if not Assigned(FOsmStreaming) then Exit;
  if not FOsmStreaming.Active then Exit;
  if not FOsmStreaming.SnapReady then Exit;
  if not Assigned(FActiveAvatarAgent) then Exit;
  if not HasActiveState then Exit;

  { Publish the worker-prepared route, including building detours.
    Both legacy purposes use the same safe riding geometry. }
  if PathRoadPriorityPullEnabled then
  begin
    FOsmStreaming.ApplySnappedWidths(FActiveAvatarAgent.Path, aspBridge);
    if Assigned(FOfflineAvatar) and (FOfflineAvatar.Path <> FActiveAvatarAgent.Path) then
      FOsmStreaming.ApplySnappedWidths(FOfflineAvatar.Path, aspBridge);
    Logger.Info('[ViewPlay] ApplySnappedWidths purpose=bridge (road-priority pull ON)');
  end
  else
  begin
    FOsmStreaming.ApplySnappedWidths(FActiveAvatarAgent.Path, aspCamera);
    if Assigned(FOfflineAvatar) and (FOfflineAvatar.Path <> FActiveAvatarAgent.Path) then
      FOsmStreaming.ApplySnappedWidths(FOfflineAvatar.Path, aspCamera);
  end;

  { 2. Профиль ширины для менеджера полос: ось дистанции — кумулятивная
       по мировым точкам пути (та же, что LoopPos у менеджера), значение —
       ширина дороги под точкой. Менеджер будет масштабировать разброс
       полос по реальной ширине. }
  Path := FActiveAvatarAgent.Path;
  { Every participant follows the same prepared centerline, widths and turns.
    Bots created during warmup initially had only the raw FIT coordinates. }
  if FBotAgents <> nil then
    for I := 0 to FBotAgents.Count - 1 do
      Path.CopyTo(TPhysicalAgent(FBotAgents[I]).Path);
  N := Path.PointCount;
  if (N >= 2) and Assigned(FLaneManager) then
  begin
    SetLength(Pts, N);
    for I := 0 to N - 1 do Pts[I] := Path.GetPathPointWorld(I);
    SetLength(WD, N);
    SetLength(WW, N);
    WD[0] := 0.0;
    WW[0] := Path.PointWidth(0);
    for I := 1 to N - 1 do
    begin
      WD[I] := WD[I - 1] + (Pts[I] - Pts[I - 1]).Length;
      WW[I] := Path.PointWidth(I);
    end;
    FLaneManager.SetWidthProfile(WD, WW);
    FLaneManager.SetPathLength(WD[N-1] + (Pts[0] - Pts[N-1]).Length);
    Logger.Info('[ViewPlay] ' + Format(
      'StreamingMap: менеджеру полос передан профиль ширины OSM, точек %d', [N]));
  end;

  if Assigned(FRemoteRiders) then FRemoteRiders.RefreshPreparedPath;
  FOsmWidthsApplied := True;
  SyncLocalParticipantPaths;
end;

procedure TViewPlay.ActivateOfflineMode;
begin
  Logger.Info('[ViewPlay] ' + '>>> ActivateOfflineMode');
  FreeAndNil(FLoopbackSession);
  SetupOfflineWorld;

  FActiveAvatarAgent := FOfflineAvatar;
  FActivePlayerController := FOfflineController;

  ApplyStreamingGroundQuery;

  if Assigned(SliderPower) and HasActiveState then
    SliderPower.Value := FActiveAvatarAgent.State.AppliedPowerWatts;
end;

procedure TViewPlay.ActivateLoopbackDualWorld;
begin
  FreeAndNil(FLoopbackSession);
  FLoopbackSession := TGameLoopbackSession.Create(FreeAtStop, MainViewport);
  FLoopbackSession.InitializeAvatarPair(
    AvatarTransform,
    SceneAvatar,
    AvatarRigidBody,
    MainViewport,
    ThirdPersonNavigation,
    SceneLevel,
    FOfflineAvatar.Path
  );

  FActiveAvatarAgent := FLoopbackSession.ClientAvatar;
  FActivePlayerController := FLoopbackSession.ClientController;

  ApplyStreamingGroundQuery;

  if Assigned(SliderPower) and HasActiveState then
    SliderPower.Value := FActiveAvatarAgent.State.AppliedPowerWatts;
end;

procedure TViewPlay.RestartLoopbackDualWorld;
begin
  ActivateLoopbackDualWorld;
end;

{ ═══════════════════════════════════════════════════════════════════
  Profiling log
  ═══════════════════════════════════════════════════════════════════ }

procedure TViewPlay.ProfileLogLine(const S: string);
begin
  if Assigned(FProfileLog) then
    FProfileLog.Add(FormatDateTime('hh:nn:ss.zzz', Now) + '  ' + S);
end;

procedure TViewPlay.ProfileLogFrameDetail;
var
  I: Integer;
  Line, RemoteInfo: string;
  RiderShapes, TotalShapes, ViewportItems, BarrierCount, LevelShapes: Integer;
  RelayData: TRelayProfilingData;
begin
  if not Assigned(FProfileLog) then Exit;

  if (FProfileFrameNum mod 60 <> 0) and (FProf_FrameTotal < 70) then Exit;

  TotalShapes := 0;
  RiderShapes := 0;
  if Assigned(FBikeInstance) then
  begin
    RiderShapes := FBikeInstance.ActiveShapeCount;
    TotalShapes := TotalShapes + RiderShapes;
  end
  else if Assigned(SceneAvatar) and SceneAvatar.Exists then
  begin
    RiderShapes := SceneAvatar.ShapesActiveCount;
    TotalShapes := TotalShapes + RiderShapes;
  end;

  Line := Format('Frame#%d  FPS:%s  Update:%.1fms(W:%.1f B:%.1f R:%.1f P:%.1f U:%.1f)  Render:%.1fms',
    [FProfileFrameNum,
     Container.Fps.ToString,
     FProf_FrameTotal,
     FProf_WorldUpdate, FProf_BLE, FProf_Relay, FProf_Pose, FProf_Labels,
     FProf_Render]);

  RelayData := FRemoteRiders.GetProfilingData;
  if FProf_Relay > 0.5 then
    Line := Line + Format('  R[net:%.1f bld:%.1f cfg:%.1f pos:%.1f]',
      [RelayData.RelayNet, RelayData.RelayBuild,
       RelayData.RelayConfig, RelayData.RelayPos]);

  Line := Line + Format('  Avatar:%d shapes', [RiderShapes]);

  TotalShapes := TotalShapes + FRemoteRiders.CountRemoteShapes;
  FRemoteRiders.GetRemoteRiderShapeInfo(RemoteInfo);
  Line := Line + RemoteInfo;

  if RelayData.PendingBuildCount > 0 then
    Line := Line + Format('  Queue:%d', [RelayData.PendingBuildCount]);

  ViewportItems := 0;
  BarrierCount := 0;
  LevelShapes := 0;
  if Assigned(MainViewport) then
  begin
    ViewportItems := MainViewport.Items.Count;
    for I := 0 to ViewportItems - 1 do
      if MainViewport.Items[I] is TCastleTransformReference then
        Inc(BarrierCount);
  end;
  if Assigned(SceneLevel) then
    LevelShapes := SceneLevel.ShapesActiveCount;

    Line := Line + Format('  Total:%d shapes  VP:%d items  Riders:%d/%d  Level:%d',
      [TotalShapes, ViewportItems,
       RelayData.VisibleRiders, RelayData.RemoteVisualCount, LevelShapes]);

  FProfileLog.Add(FormatDateTime('hh:nn:ss.zzz', Now) + '  ' + Line);
  if GLogEnabled then
    Logger.Info('[Profile] ' + Line);
end;

procedure TViewPlay.WriteSessionProfileToLog;
begin
  if not Assigned(FProfileLog) then Exit;
  if FProfileLog.Count = 0 then Exit;

  Logger.Info('[Profile] session dump (' + IntToStr(FProfileLog.Count) + ' lines)');
  if GLogEnabled then
    Logger.Info('[Profile]' + LineEnding + FProfileLog.Text);
end;

const
  TerrainMacroScale = 4.3;     { macro texture repeat in meters (larger = bigger patches) }
  TerrainMacroBlend = 0.95;    { macro blend strength (0 = off, 1 = full modulate) }

procedure TViewPlay.ScanTerrainTextureFolders;
var
  TerrainDir: string;
  SR: TSearchRec;
begin
  FreeAndNil(FTerrainTextureFolders);
  FTerrainTextureFolders := TStringList.Create;
  FTerrainTextureIndex := -1;

  TerrainDir := URIToFilenameSafe('castle-data:/terrain');
  if not DirectoryExists(TerrainDir) then
  begin
    Logger.Info('[Terrain] ' + 'Terrain texture directory not found: ' + TerrainDir);
    Exit;
  end;

  if FindFirst(TerrainDir + DirectorySeparator + '*', faDirectory, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) <> 0 then
        if (SR.Name <> '.') and (SR.Name <> '..') then
          FTerrainTextureFolders.Add(TerrainDir + DirectorySeparator + SR.Name);
    until FindNext(SR) <> 0;
    SysUtils.FindClose(SR);
  end;

  FTerrainTextureFolders.Sort;
  Logger.Info('[Terrain] ' + Format('Found %d terrain texture folders in %s',
    [FTerrainTextureFolders.Count, TerrainDir]));
end;

procedure TViewPlay.PreloadTerrainTextures;
var
  I: Integer;
  Proc: TPBRTextureProcessor;
  Textures: TPBRTextureSet;
  BBox: TBox3D;
begin
  if not Assigned(FTerrainTextureFolders) then Exit;
  if FTerrainTextureFolders.Count = 0 then Exit;
  if not Assigned(SceneLevel) then Exit;

  { Compute terrain size once }
  BBox := SceneLevel.BoundingBox;
  if BBox.IsEmpty then
  begin
    FTerrainSizeX := 1000;
    FTerrainSizeZ := 1000;
  end else begin
    FTerrainSizeX := BBox.Data[1].X - BBox.Data[0].X;
    FTerrainSizeZ := BBox.Data[1].Z - BBox.Data[0].Z;
    if FTerrainSizeX < 1 then FTerrainSizeX := 1000;
    if FTerrainSizeZ < 1 then FTerrainSizeZ := 1000;
  end;

  SetLength(FTerrainProcessors, FTerrainTextureFolders.Count);
  SetLength(FTerrainTexSets, FTerrainTextureFolders.Count);

  for I := 0 to FTerrainTextureFolders.Count - 1 do
  begin
    Proc := TPBRTextureProcessor.Create;
    FTerrainProcessors[I] := Proc;

    Textures := TPBRTextureProcessor.FindTextures(FTerrainTextureFolders[I]);

    { Downscale textures based on quality level }
    Proc.DownscaleTextureSet(Textures);

    { Pre-process images based on quality level }
    if (GlobalTextureQuality >= tqMedium) and (Textures.Normal <> '') then
      Textures.Normal := Proc.ConvertNormalDXtoGL(Textures.Normal);
    if (GlobalTextureQuality >= tqHigh) and (Textures.Roughness <> '') then
      Textures.Roughness := Proc.InvertRoughnessToShininess(Textures.Roughness);

    FTerrainTexSets[I] := Textures;
    Logger.Info('[Terrain] ' + Format('Preloaded terrain texture [%d/%d]: %s',
      [I + 1, FTerrainTextureFolders.Count,
       ExtractFileName(FTerrainTextureFolders[I])]));
  end;
end;

procedure TViewPlay.ApplyTerrainTextureByIndex(AIndex: Integer);
var
  Proc: TPBRTextureProcessor;
  Textures: TPBRTextureSet;
  PBRFx: TPBREffects;
  NewAppearance: TAppearanceNode;
  TexTransform: TTextureTransformNode;
  SI: TShapeTreeIterator;
  Shape: TShape;
  MacroTex: TAbstractTexture2DNode;
  GlslEffect: TEffectNode;
  GlslPart: TEffectPartNode;
  TexField: TSFNode;
  FS: TFormatSettings;
begin
  if not Assigned(SceneLevel) then Exit;
  if SceneLevel.RootNode = nil then Exit;
  if (AIndex < 0) or (AIndex >= Length(FTerrainTexSets)) then Exit;

  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';

  Proc := FTerrainProcessors[AIndex];
  Textures := FTerrainTexSets[AIndex];

  PBRFx := MakeEffectsForQuality(GlobalTextureQuality, Textures, False);

  { Safely unprepare GPU resources before modifying nodes }
  SceneLevel.GLContextClose;

  SI := TShapeTreeIterator.Create(SceneLevel.Shapes, true, false);
  try
    while SI.GetNext do
    begin
      Shape := SI.Current;
      if Shape.Node = nil then Continue;

      NewAppearance := Proc.BuildAppearance(Textures, PBRFx, 0.0);

      TexTransform := TTextureTransformNode.Create;
      TexTransform.Scale := Vector2(FTerrainSizeX, FTerrainSizeZ);
      NewAppearance.TextureTransform := TexTransform;

      { Macro-scale blend via GLSL Effect }
      if Textures.BaseColor <> '' then
      begin
        MacroTex := Proc.CreateImageTexture(Textures.BaseColor, True, True);

        GlslEffect := TEffectNode.Create;
        GlslEffect.Language := slGLSL;

        TexField := TSFNode.Create(GlslEffect, true, 'macro_tex', [TImageTextureNode, TPixelTextureNode]);
        TexField.Value := MacroTex;
        GlslEffect.AddCustomField(TexField);
    GlslEffect.AddCustomField(TSFFloat.Create(GlslEffect,true,'macro_scale',TerrainMacroScale));
    GlslEffect.AddCustomField(TSFFloat.Create(GlslEffect,true,'macro_blend',TerrainMacroBlend));

        GlslPart := TEffectPartNode.Create;
        GlslPart.FdType.Send('VERTEX');
        GlslPart.Contents :=
          'varying vec2 macro_uv; uniform float macro_scale, macro_blend;' + LineEnding +
          'void PLUG_vertex_object_space(const in vec4 vertex, inout vec3 normal) {' + LineEnding +
          '  macro_uv = vertex.xz / max(0.001, macro_scale);' + LineEnding +
          '}';
        GlslEffect.FdParts.Add(GlslPart);

        GlslPart := TEffectPartNode.Create;
        GlslPart.FdType.Send('FRAGMENT');
        GlslPart.Contents :=
          'uniform sampler2D macro_tex;' + LineEnding +
          'varying vec2 macro_uv; uniform float macro_scale, macro_blend;' + LineEnding +
          'void PLUG_texture_apply(inout vec4 fragment_color, const in vec3 normal_eye) {' + LineEnding +
          '  vec3 mc = texture2D(macro_tex, macro_uv).rgb;' + LineEnding +
          '  fragment_color.rgb *= mix(vec3(1.0), mc, macro_blend);' + LineEnding +
          '}';
        GlslEffect.FdParts.Add(GlslPart);

        ShareEffectProgram(GlslEffect); NewAppearance.FdEffects.Add(GlslEffect);
      end;

      Shape.Node.Appearance := NewAppearance;
    end;
  finally
    SI.Free;
  end;

  SceneLevel.ChangedAll;
  Logger.Info('[Terrain] ' + Format('Switched terrain texture [%d/%d]: %s',
    [AIndex + 1, Length(FTerrainTexSets),
     ExtractFileName(FTerrainTextureFolders[AIndex])]));
end;

procedure TViewPlay.ApplyTerrainTexture;
var
  TerrainFolder: string;
  Textures: TPBRTextureSet;
  PBRFx: TPBREffects;
  NewAppearance: TAppearanceNode;
  TexTransform: TTextureTransformNode;
  ShapeNodes: TX3DNodeList;
  ShapeIdx: Integer;
  ShapeNode: TShapeNode;
  ShapeName: String;
  BBox: TBox3D;
  TerrainSizeX, TerrainSizeZ: Single;
  { Macro-scale blending }
  MacroTex: TAbstractTexture2DNode;
  GlslEffect: TEffectNode;
  GlslPart: TEffectPartNode;
  TexField: TSFNode;
  FS: TFormatSettings;
  SI: TShapeTreeIterator;
  Shape: TShape;

begin
  if not Assigned(SceneLevel) then Exit;
  if SceneLevel.RootNode = nil then Exit;

  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';

  TerrainFolder := URIToFilenameSafe('castle-data:/terrain/BeachGravel01_MR_1K');
  if not DirectoryExists(TerrainFolder) then
  begin
    Logger.Info('[Terrain] ' + 'PBR folder not found: ' + TerrainFolder);
    Exit;
  end;

  { Terrain size from bounding box — needed for UV scale }
  BBox := SceneLevel.BoundingBox;
  if BBox.IsEmpty then
  begin
    TerrainSizeX := 1000;
    TerrainSizeZ := 1000;
  end else begin
    TerrainSizeX := BBox.Data[1].X - BBox.Data[0].X;
    TerrainSizeZ := BBox.Data[1].Z - BBox.Data[0].Z;
    if TerrainSizeX < 1 then TerrainSizeX := 1000;
    if TerrainSizeZ < 1 then TerrainSizeZ := 1000;
  end;
  Logger.Info('[Terrain] ' + Format('Terrain size: %.1f x %.1f', [TerrainSizeX, TerrainSizeZ]));

  FTerrainPBR := TPBRTextureProcessor.Create;
  Textures := TPBRTextureProcessor.FindTextures(TerrainFolder);
  Logger.Info('[Terrain] ' + 'PBR BaseColor=' + Textures.BaseColor);
  Logger.Info('[Terrain] ' + 'PBR Normal=' + Textures.Normal);
  Logger.Info('[Terrain] ' + 'PBR Roughness=' + Textures.Roughness);

  { Downscale textures based on quality level }
  FTerrainPBR.DownscaleTextureSet(Textures);

  PBRFx := MakeEffectsForQuality(GlobalTextureQuality, Textures, False);

  SI := TShapeTreeIterator.Create(SceneLevel.Shapes, true, false);
  ShapeNodes := TX3DNodeList.Create(False);  { не-владелец, ноды живут в RootNode }
  try
    while SI.GetNext do
    begin
      Shape := SI.Current;
      if (Shape.Node <> nil) and (Shape.Node is TShapeNode) then
        ShapeNodes.Add(Shape.Node);
    end;
  finally
    SI.Free;
  end;

  { Общий Appearance для ВСЕХ чанков. Без этого — на 190 шейпах кастомной
    карты:
      - 190 раз создаётся отдельный TPhysicalMaterialNode + Effect →
        memory blowup;
      - 190 раз грузится с диска один и тот же макро-текстурный файл;
      - каждый ShapeNode.Appearance := X триггерит ChangedAll, который
        обходит все 190 шейпов сцены — O(N²) пересборок.
    Один общий Appearance даёт O(N) однократных присваиваний и одну
    финальную ChangedAll. }
  NewAppearance := FTerrainPBR.BuildAppearance(Textures, PBRFx, 0.0);

  TexTransform := TTextureTransformNode.Create;
  TexTransform.Scale := Vector2(TerrainSizeX, TerrainSizeZ);
  NewAppearance.TextureTransform := TexTransform;

  if Textures.BaseColor <> '' then
  begin
    MacroTex := FTerrainPBR.CreateImageTexture(Textures.BaseColor, True, True);

    GlslEffect := TEffectNode.Create;
    GlslEffect.Language := slGLSL;

    TexField := TSFNode.Create(GlslEffect, true, 'macro_tex', [TImageTextureNode, TPixelTextureNode]);
    TexField.Value := MacroTex;
    GlslEffect.AddCustomField(TexField);
    GlslEffect.AddCustomField(TSFFloat.Create(GlslEffect,true,'macro_scale',TerrainMacroScale));
    GlslEffect.AddCustomField(TSFFloat.Create(GlslEffect,true,'macro_blend',TerrainMacroBlend));

    GlslPart := TEffectPartNode.Create;
    GlslPart.FdType.Send('VERTEX');
    GlslPart.Contents :=
      'varying vec2 macro_uv; uniform float macro_scale, macro_blend;' + LineEnding +
      'void PLUG_vertex_object_space(const in vec4 vertex, inout vec3 normal) {' + LineEnding +
      '  macro_uv = vertex.xz / max(0.001, macro_scale);' + LineEnding +
      '}';
    GlslEffect.FdParts.Add(GlslPart);

    GlslPart := TEffectPartNode.Create;
    GlslPart.FdType.Send('FRAGMENT');
    GlslPart.Contents :=
      'uniform sampler2D macro_tex;' + LineEnding +
      'varying vec2 macro_uv; uniform float macro_scale, macro_blend;' + LineEnding +
      'void PLUG_texture_apply(inout vec4 fragment_color, const in vec3 normal_eye) {' + LineEnding +
      '  vec3 mc = texture2D(macro_tex, macro_uv).rgb;' + LineEnding +
      '  fragment_color.rgb *= mix(vec3(1.0), mc, macro_blend);' + LineEnding +
      '}';
    GlslEffect.FdParts.Add(GlslPart);

    ShareEffectProgram(GlslEffect); NewAppearance.FdEffects.Add(GlslEffect);
  end;

  { Присваиваем общий Appearance всем шейпам. У TX3DNode встроен
    reference-counting, удерживающий узел живым пока на него ссылается
    хоть один родитель — ничего не утечёт и не освободится преждевременно. }
  try
    for ShapeIdx := 0 to ShapeNodes.Count - 1 do
    begin
      ShapeNode := ShapeNodes[ShapeIdx] as TShapeNode;
      if ShapeNode = nil then Continue;
      ShapeName := ShapeNode.X3DName;
      ShapeNode.Appearance := NewAppearance;
    end;
  finally
    ShapeNodes.Free;
  end;

  SceneLevel.ChangedAll;
  Logger.Info('[Terrain] ' + 'Terrain PBR texture applied with macro blending.');
end;

{ Определить актуальный путь к INI с точками дороги (дефолтный путь). }
procedure TViewPlay.ResolveMapPaths;
begin
  { Стриминговый режим (выбран FIT) берёт путь райдера из самого FIT —
    road-INI не используется. Дефолт (FIT не выбран) — стандартный INI. }
  FRoadPointsFileNameLocal := RoadPointsFileName;
end;

{ Прочитать map.json, загрузить рядом лежащий terrain.x3d (нерегулярный
  меш с локальным уплотнением вдоль дороги, собранный в editor) и подставить
  его SceneLevel-у. Из того же JSON взять routePoints + roadTexture и
  написать временный INI для существующих road-loader-ов.

  Точки маршрута и меш ОБА сохранены в editor-е уже нормализованными по
  MinY (низшая точка маршрута = 0), поэтому здесь НЕ применяется никаких
  Translation.Y. Если URL пуст или secции "terrainMesh" нет — выходим,
  оставляя дефолтный X3D-террейн из дизайна. }
function LoadTerrainSceneFromX3D(const ATerrainX3DUrl: String;
  ATargetScene: TCastleScene): Boolean;
var
  TerrainX3DPath: String;
begin
  Result := False;
  if ATargetScene = nil then Exit;
  if ATerrainX3DUrl = '' then Exit;

  TerrainX3DPath := URIToFilenameSafe(ATerrainX3DUrl);
  if (TerrainX3DPath = '') or (not FileExists(TerrainX3DPath)) then
  begin
    Logger.Info('[CustomTerrain] ' + 'LoadTerrainSceneFromX3D: x3d не найден: ' + ATerrainX3DUrl);
    Exit;
  end;

  { Сцена сбрасывается в идентичное состояние (без Translation/Rotation
    из дизайна) — координаты меша мировые. Collider mesh пересоберётся
    автоматически по новому корню сцены. }
  ATargetScene.Translation := Vector3(0, 0, 0);
  ATargetScene.Rotation    := Vector4(0, 1, 0, 0);
  ATargetScene.Load(ATerrainX3DUrl);

  { LOD для чанков земли: CGE сам гасит дальние Shape'ы по DistanceCulling
    (метров до камеры). Frustum culling per-shape работает автоматически
    при нескольких Shape-узлах в сцене. У нас в terrain.x3d по одному
    Shape на чанк, так что оба механизма дают эффект. }
  ATargetScene.DistanceCulling := 1500;

  Result := True;
end;

{ Запуск стриминга по выбранному FIT — прямой аналог студийного
  btnGenerateClick: загрузить FIT → StartFromFit → BeginRouteSnap →
  очистить дефолтный террейн (велосипедист едет по тайлам Osm3d).
  Пусто (FIT не выбран) → выходим, оставляя дефолтный мир. }
procedure TViewPlay.SetCoastalSky(Enabled:Boolean);
begin
  if Enabled then begin
    if FCoastalSky=nil then FCoastalSky:=CreateCoastalSky(FreeAtStop);
    MainViewport.Background:=FCoastalSky;
  end else MainViewport.Background:=FDefaultSky;
  FCoastalSkyActive:=Enabled;
end;

procedure TViewPlay.ApplyCustomTerrainScene;
var
  FitPath: String;
  Fit: TFitFile;
  Ride: TPreparedRideRoute;
begin
  SetCoastalSky(False);
  if FDreamWorld<>nil then begin
    if FDreamVisual<>nil then begin
      FCoastalSkyActive:=FDreamVisual.CoastalSky<>nil;
      if FCoastalSkyActive then MainViewport.Background:=FDreamVisual.CoastalSky;
    end;
    if SceneLevel=nil then begin SceneLevel:=TCastleScene.Create(FreeAtStop);MainViewport.Items.Add(SceneLevel);end;
    if FDreamVisual=nil then raise Exception.Create('Dream scene is not prepared');
    FDreamVisual.AttachTo(SceneLevel,False);
    if SceneRoadBarrier<>nil then SceneRoadBarrier.Exists:=False;
    FOsmPrepHold:=False;
    Logger.Info('[DreamWorld] Loaded '+FDreamWorld.Id+'; local baked geometry, no OSM requests');Exit;
  end;
  if FPointExplore then begin
    FOsmStreaming:=TGameOsmStreaming.Create;
    if not FOsmStreaming.StartAtLocation(FExploreStart,MainViewport) then
      raise Exception.Create('Could not start the map');
    FOsmPrepHold:=True;FOsmPrepHoldLogTick:=0;FOsmPrepGroundSince:=0;FOsmPrepRaised:=False;
    FOsmPrepResumeAutoMove:=False;
    if SceneLevel<>nil then begin
      SceneLevel.Load(nil,True);SceneLevel.Translation:=Vector3(0,0,0);
      SceneLevel.Rotation:=Vector4(0,1,0,0);SceneLevel.Scale:=Vector3(1,1,1);
    end;
    if SceneRoadBarrier<>nil then SceneRoadBarrier.Exists:=False;
    Exit;
  end;
  if FCurrentFitPath = '' then Exit;          { FIT не выбран — дефолтный мир }
  if not Assigned(MainViewport) then
  begin
    Logger.Info('[ViewPlay] StreamingMap: MainViewport не назначен, выход');
    Exit;
  end;

  { Принимаем и системный путь, и URI (меню шлёт системный путь). }
  FitPath := URIToFilenameSafe(FCurrentFitPath);
  if (FitPath = '') or (not FileExists(FitPath)) then
    FitPath := FCurrentFitPath;
  if not FileExists(FitPath) then
  begin
    Logger.Info('[ViewPlay] StreamingMap: FIT не найден: ' + FCurrentFitPath);
    Exit;
  end;

  Logger.Info('[ViewPlay] StreamingMap: STAGE 1/3 загрузка маршрута ' + FitPath);
  Fit := NewRouteParserForFile(FitPath);   { .fit или .gpx — по расширению }
  try
    if not Fit.LoadFromFile(FitPath) then
    begin
      Logger.Info('[ViewPlay] StreamingMap: ошибка чтения маршрута: ' + FitPath);
      Exit;
    end;
    if Length(Fit.RouteLatLon) < 2 then
    begin
      Logger.Info('[ViewPlay] StreamingMap: в файле нет валидного GPS-маршрута');
      Exit;
    end;

    Logger.Info('[ViewPlay] StreamingMap: STAGE 2/3 старт стриминга '
      + '(как студийный btnGenerateClick)');
    FOsmStreaming := TGameOsmStreaming.Create;
    { Папка заездов + имя FIT — боевой путь коррекции: FIT-слой высот
      строится в Create сессии, его сигнатура и имя FIT входят в gen-hash.
      РОВНО эти же аргументы передаёт «Полная статистика» страницы
      «Маршруты» — только так её прогрев попадает в кэш игры. }
    Ride := PrepareRideRoute(Fit);
    if Ride.FirstFix > 0 then
      Logger.Info(Format('[RideStart] %s: skipped %d GPS fixes, %.0f s; start %.6f, %.6f',
        [ExtractFileName(FitPath), Ride.FirstFix, Ride.Points[0].TimeSec,
         Ride.Route[0].Lat, Ride.Route[0].Lon]));
    if not FOsmStreaming.StartFromFit(Ride.Route, Ride.StartUTC,
      MainViewport, '',
      ExtractFilePath(FitPath), ExtractFileName(FitPath)) then
    begin
      Logger.Info('[ViewPlay] StreamingMap: StartFromFit не удался');
      FreeAndNil(FOsmStreaming);
      Exit;
    end;

    { Trainer/ride load follows this FIT's distance/elevation independently
      of OSM surface heights; all riders receive the same prepared profile. }
    if Fit.HasAltitude then FOsmStreaming.SetFitLoadReference(Ride.Points);
    { Привязка маршрута к дорожной сети OSM — асинхронно (как студия/оверлей). }
    FOsmStreaming.BeginRouteSnap(Ride.RecoverDeparture);

    { Холд старта заезда: прогрев тайлов маршрута + снап обязаны
      завершиться ДО движения. Update каждый кадр гасит AutoMove, пока
      RoutePrepDone не станет True; прогресс юзеру показывает
      WarmupOverlay карты. Без холда райдер обгоняет генерацию тайлов
      и едет по пустоте, а коридор монтируется у него за спиной. }
    FOsmPrepHold := True;
    FOsmPrepHoldLogTick := 0;
    FOsmPrepResumeAutoMove := False;
    FOsmPrepGroundSince := 0;
    FOsmPrepRaised := False;
    Logger.Info('[ViewPlay] StreamingMap: холд старта — ждём прогрев '
      + 'тайлов маршрута и снап (RoutePrepDone)');

    { Дефолтный террейн из дизайна не нужен — велосипедист едет по тайлам
      Osm3d, физика берёт высоту из GroundQuery стриминга. }
    if Assigned(SceneLevel) then
    begin
      SceneLevel.Load(nil, True);
      { КРИТИЧНО: обнулить трансформ сцены уровня. Точки пути в стриминге
        приходят из LoadAvatarPath уже в МИРОВЫХ координатах (проекция
        сессии = проекция тайлов), но TGamePath прогоняет их через
        FLevelScene.LocalToWorld (наследие road-INI, где точки локальные).
        Ненулевой Translation/Rotation/Scale у SceneLevel из дизайна
        сдвигал/поворачивал путь и старт райдера относительно коридора
        тайлов — райдер уезжал мимо коридора в пустоту. Старый JSON-путь
        (LoadTerrainSceneFromX3D) не зря сбрасывал трансформ явно.
        Пояс к подтяжкам: LoadAgentPath в стриминге дополнительно делает
        SetLevelScene(nil) — путь вообще не трогает сцену. Сброс здесь
        нужен остальным потребителям SceneLevel (RemoteRiders и т.п.). }
      SceneLevel.Translation := Vector3(0, 0, 0);
      SceneLevel.Rotation    := Vector4(0, 1, 0, 0);
      SceneLevel.Scale       := Vector3(1, 1, 1);
      Logger.Info('[ViewPlay] StreamingMap: SceneLevel очищен, трансформ '
        + 'сброшен в identity (стриминг заменяет террейн; путь — мировой)');
    end;
  finally
    Fit.Free;
  end;

  if (FOsmStreaming.Session <> nil) and (FOsmStreaming.Session.Map <> nil) then
    FOsmStreaming.Session.Map.Visible := FPerfTerrain;
  Logger.Info('[ViewPlay] StreamingMap: STAGE 3/3 стриминговая карта запущена');
end;

procedure TViewPlay.UpdateRiderVisibility(const PhysicsDt: Single);
var
  Frustum:TFrustum;
  Context:TRiderVisibilityContext;
  Sun:TVector3;
  Screen:TRiderScreenRay;
  CameraValid,ShadowsActive:Boolean;
  I:Integer;
  RideSurface:TRideSurfaceQuery;
  Frozen:Boolean;
  procedure Apply(Bike:TBikeInstance;LocalAgent:TPhysicalAgent=nil);
  var Needed,WasNeeded,RenderVisible,Changed:Boolean;P:TVector3;RideDt:Single;
  begin
    if Bike=nil then Exit;
    Needed:=FPerfRiders and not FFocusMode and (Bike.Group.World<>nil) and Bike.Group.ExistsInRoot and
      (not RiderVisibilityEnabled or Context.Visible(
        Bike.Group.WorldTranslation,Bike.BodyParameters.HeightCm*0.01));
    Changed:=False;
    WasNeeded:=Bike.VisualDetailRequired;
    { Keep the player current in first-person mode. An unseen companion
      can resume from the surface at its new position when visible again. }
    if (LocalAgent<>nil) and WasNeeded and not Needed and
       (LocalAgent<>FActiveAvatarAgent) then LocalAgent.WaterRide.Reset;
    if (LocalAgent<>nil) and (LocalAgent.State<>nil) and
       (Needed or (LocalAgent=FActiveAvatarAgent)) then begin
      if Bike.OnFoot or ((LocalAgent=FActiveAvatarAgent) and (FTravelMode<>travelBicycle)) then
        LocalAgent.WaterRide.Reset
      else begin
        P:=LocalAgent.State.WorldPosition;
        P.Y:=LocalAgent.State.LastGroundY;
        RideDt:=PhysicsDt;
        if LocalAgent.FrameSecondsOverride>=0 then RideDt:=LocalAgent.FrameSecondsOverride;
        LocalAgent.WaterRide.Update(P,LocalAgent.State.ForwardDir,RideDt,Frozen,RideSurface);
      end;
      Changed:=Bike.OnCatamaran<>LocalAgent.WaterRide.OnWater;
      if Changed then Bike.OnCatamaran:=LocalAgent.WaterRide.OnWater;
    end;
    Bike.VisualDetailRequired:=Needed;
    RenderVisible:=Needed;
    if Needed and(FLaneManager<>nil)and(LocalAgent<>nil)then
      RenderVisible:=FLaneManager.RecoveryModelVisible(FLaneManager.FindRider(LocalAgent));
    { Keep animation warm while the recovery cue hides only the render root. }
    Bike.Group.Visible:=RenderVisible;
    if RenderVisible and Bike.OnCatamaran and (LocalAgent<>nil) and (LocalAgent.State<>nil) then begin
      P:=LocalAgent.State.WorldPosition;P.Y:=LocalAgent.WaterRide.Level;
      FVisual.Wakes.Add(FVisual.CameraPosition,P,LocalAgent.State.ForwardDir,
        LocalAgent.State.CurrentSpeed,LocalAgent.State.CurrentCurvature,LocalAgent.WaterRide.WakeLength);
    end;
    { Camera movement is possible while simulation is paused. Re-enter with
      the current pose immediately, not a buffer from the last visible frame. }
    if Needed and (Changed or not WasNeeded) and (PhysicsDt<=0) then begin
      if Bike.OnFoot then begin
        if LocalAgent<>nil then
          Bike.AnimateOnFoot(0,LocalAgent.State.CurrentSpeed,Pi/2,
            Tan(DegToRad(EnsureRange(LocalAgent.State.CurrentGroundPitch,-45,45))));
      end
      else begin
        PrepareRiderFooting(Bike,LocalAgent);
        Bike.AnimateFrame(Single(0));
      end;
    end;
  end;
begin
  { Parent existence participates in ExistsInRoot. Establish it before
    deciding visibility, including re-entry while simulation is paused. }
  for I:=1 to High(FLocalRiders) do
    with FLocalRiders[I] do
      Bike.Group.Exists:=LocalRiderPresent(FPerfRiders and not FFocusMode and
        (FTravelMode<>travelFlight),Agent.State.WorldPosition,FVisual.CameraPosition);
  Frustum:=Default(TFrustum);
  CameraValid:=(MainViewport is TOsmImpostorViewport)and
    TOsmImpostorViewport(MainViewport).TryCurrentFrustum(Frustum);
  ShadowsActive:=FPerfShadows and (SunShadowWeight>0);
  Sun:=TVector3.Zero;
  Screen:=Default(TRiderScreenRay);
  if ShadowsActive and UseSharedRiderShadows then begin
    if FVisual.HaveSun then Sun:=FVisual.Sun;
    if (FVisual.Values[goWorldShadows]=3) and FAtlasWorldShadows and
       not FOsmPrepHold and (FShadowAtlas<>nil) then
      Screen.Available:=FShadowAtlas.TryGetScreenCasterRay(Screen.ToSun,
        Screen.MaxDistance,Screen.ConeTangent);
  end;
  Context:=PrepareFrameVisibility(Frustum,CameraValid,ShadowsActive,Sun,Screen);
  FVisual.Wakes:=Default(TWaterWakeFrame);
  Frozen:=WorldSnowCover>0.55;
  RideSurface:=nil;
  if FDreamWorld<>nil then RideSurface:=@FDreamWorld.RideSurfaceAt
  else if (FOsmStreaming<>nil) and FOsmStreaming.Active then RideSurface:=@FOsmStreaming.RideSurfaceAt;
  if FAmbientPeople<>nil then FAmbientPeople.BeginVisibility(Context,FPerfRiders and not FFocusMode);
  Apply(FBikeInstance,FActiveAvatarAgent);
  for I:=1 to High(FLocalRiders)do Apply(FLocalRiders[I].Bike,FLocalRiders[I].Agent);
  if FBotBikes<>nil then for I:=0 to FBotBikes.Count-1 do begin
    if(FBotAgents<>nil)and(I<FBotAgents.Count)then
      Apply(TBikeInstance(FBotBikes[I]),TPhysicalAgent(FBotAgents[I]))
    else Apply(TBikeInstance(FBotBikes[I]));
  end;
  if FAmbientPeople<>nil then begin
    FAmbientPeople.UpdateVisibility(Context,FPerfRiders and not FFocusMode,PhysicsDt);
    if FVisual.HaveSun then FAmbientPeople.SetSun(FVisual.Sun);
  end;
  if FRemoteRiders<>nil then for I:=0 to FRemoteRiders.RemoteVisualCount-1 do
    Apply(FRemoteRiders.BikeAtIndex(I),FRemoteRiders.AgentAtIndex(I));
  if FShadowTestBikes<>nil then for I:=0 to FShadowTestBikes.Count-1 do
    Apply(TBikeInstance(FShadowTestBikes[I]));
end;

procedure TViewPlay.AnimateBotBikes(const SecondsPassed: Single);
var
  I,Slot: Integer;
  Order:array[0..LocalBotCount]of Integer;
  BotDt: Single;
  BotBike: TBikeInstance;
  Ag: TPhysicalAgent;
begin
  if not Assigned(FBotBikes) then Exit;
  for Slot:=0 to FBotBikes.Count-1 do Order[Slot]:=FLocalBots.SocialAnimationIndex(Slot);
  for Slot := 0 to FBotBikes.Count - 1 do
  begin
    I:=Order[Slot];
    BotBike := TBikeInstance(FBotBikes[I]);
    if (BotBike=nil)or not TLocalBotAgent(FBotAgents[I]).Visible or not FPerfRiders then Continue;
    if not BotBike.Group.Exists then Continue;
    if not FPerfAnim then begin
      { The baked pose does not change. Only align its light to the moving
        physical agent; keep cached meshes and the shadow proxy intact. }
      BotBike.AnimateFrame(Single(0));
      Continue;
    end;
    BotDt:=FLocalBots.AnimationStep(I,SecondsPassed);
    if BotDt<=0 then Continue;
    if FPerfAnim and Assigned(FBotAgents) and (I < FBotAgents.Count) then
    begin
      Ag := TPhysicalAgent(FBotAgents[I]);
      ApplySteerFromPhysics(BotBike, Ag);
      PrepareRiderFooting(BotBike,Ag);
    end;
    FLocalBots.PrepareSocialContact(I,FBikeInstance);
    BotBike.AnimateFrame(BotDt);
    if (BotBike.RiderScene<>nil) and
       (BotBike.RiderScene.RenderOptions.CachedAnimationRevision<>0) then
      Inc(BotBike.RiderScene.RenderOptions.CachedAnimationRevision);
    FLocalBots.InvalidateShadowPose(I);
    if Assigned(FBotAgents)and(I<FBotAgents.Count)then begin
      Ag:=TPhysicalAgent(FBotAgents[I]);
      if Assigned(Ag)and Assigned(Ag.Actor)and Assigned(Ag.State)and Ag.Actor.RiderOwnsLean then begin
        Ag.State.CurrentTurnAngle:=BotBike.RiderTotalLeanDeg;
        Ag.State.TargetTurnAngle:=Ag.State.CurrentTurnAngle;
      end;
    end;
  end;
end;

procedure TViewPlay.UpdateBotPoseManagers(const SecondsPassed: Single);
const
  { Pose auto-select only for nearby bots — same idea as shadow LOD. }
  PoseMaxDistM   = 100.0;
  PoseMaxDistSq  = PoseMaxDistM * PoseMaxDistM;
  { Rough FOV gate: reject bots well outside the view cone (~75° half-angle). }
  PoseMinCos     = 0.25;
var
  I: Integer;
  PM: TRiderPoseManager;
  BotBike: TBikeInstance;
  Ag: TPhysicalAgent;
  BotPos, CamPos, CamDir, CamUp, ToBot: TVector3;
  DX, DZ, DSq, Dist, Ahead, CrankInterval: Single;
  Sit: TRiderSituation;
  InView, Near: Boolean;
begin
  if not FPerfAnim then Exit;
  if not Assigned(FBotPoseManagers) then Exit;
  if not Assigned(FBotBikes) then Exit;
  if not Assigned(FBotAgents) then Exit;

  CamPos := Vector3(0, 0, 0);
  CamDir := Vector3(0, 0, 1);
  CamUp  := Vector3(0, 1, 0);
  if Assigned(MainViewport) and Assigned(MainViewport.Camera) then
    MainViewport.Camera.GetView(CamPos, CamDir, CamUp);

  for I := 0 to FBotPoseManagers.Count - 1 do
  begin
    if I >= FBotBikes.Count then Break;
    if I >= FBotAgents.Count then Break;
    PM := TRiderPoseManager(FBotPoseManagers[I]);
    BotBike := TBikeInstance(FBotBikes[I]);
    Ag := TPhysicalAgent(FBotAgents[I]);
    if (PM = nil) or (BotBike = nil) or (Ag = nil) then Continue;
    if not Assigned(Ag.State) then Continue;
    if not TLocalBotAgent(Ag).Visible or not FPerfRiders then Continue;
    if not BotBike.Group.Exists then Continue;
    if PM.PoseCount = 0 then Continue;

    { Local bots have power but no cadence sensor. Derive their requested
      cadence from effort, independently of the foot-contact crank lock. }
    Sit:=Default(TRiderSituation);
    Sit.SpeedKmh := Ag.State.CurrentSpeed * 3.6;
    Sit.PowerW := Ag.State.AppliedPowerWatts;
    Sit.CadenceRpm := TLocalBotAgent(Ag).RequestedCadence;
    ApplyObstacleWaiting(Sit,Ag.State.WaitingForObstacle);
    if Sit.CadenceRpm > 0 then CrankInterval := 60 / Sit.CadenceRpm
    else CrankInterval := 9999;
    BotBike.SetAnimationSpeed(CrankInterval, CrankInterval);
    BotBike.SetWheelSpeedMps(Ag.State.CurrentSpeed);
    Sit.GradePct := SlopeDegToGradePct(Ag.State.CurrentSlopeAngle);
    Sit.LateralAccel := Ag.State.CurrentSpeed*Ag.State.CurrentYawRateRad;
    if Assigned(Ag.Actor)and Ag.Actor.RiderOwnsLean then
      BotBike.SetRiderDynamicsSituation(Sit.PowerW,Sit.LateralAccel,0,Ag.State.CurrentModelPitch)
    else BotBike.SetRiderDynamicsSituation(Sit.PowerW,Sit.LateralAccel,
      Ag.State.CurrentTurnAngle,Ag.State.CurrentModelPitch);
    Sit.FtpW := 0;
    if Assigned(FActiveAvatarAgent) and
       ((TVector3.DotProduct(FActiveAvatarAgent.State.WorldPosition-Ag.State.WorldPosition,
         Ag.State.ForwardDir)<-2)or
         ((FActiveAvatarAgent.State.WorldPosition-Ag.State.WorldPosition).LengthSqr<144)) and
       ((FActiveAvatarAgent.State.WorldPosition-Ag.State.WorldPosition).LengthSqr<10000)then
      SetRiderLookTarget(Sit,Ag.State.WorldPosition,Ag.State.ForwardDir,
        FActiveAvatarAgent.State.WorldPosition+Vector3(0,1.45,0));

    if FLocalBots<>nil then FLocalBots.ApplySocialLook(I+1,Sit);

    { Support must also be up to date when a bot enters the camera view. }
    if (Abs(Sit.SpeedKmh) < 1.2) or BotBike.BuildRiderPose('').Grounded then
    begin
      PM.Update(SecondsPassed, Sit,Ag.Path);
      Continue;
    end;

    { Hidden by perf toggle or scene — not "visible". }
    if (BotBike.Group = nil) or (not BotBike.Group.Exists) then Continue;
    if Assigned(Ag.Actor) and Assigned(Ag.Actor.Transform)
       and (not Ag.Actor.Transform.Exists) then Continue;

    BotPos := Ag.State.WorldPosition;
    Near := True;
    if Assigned(AvatarTransform) then
    begin
      DX := BotPos.X - AvatarTransform.Translation.X;
      DZ := BotPos.Z - AvatarTransform.Translation.Z;
      DSq := DX * DX + DZ * DZ;
      Near := DSq <= PoseMaxDistSq;
    end;
    if FLocalBots.SocialContactParticipant(I)then begin PM.Update(SecondsPassed,Sit,Ag.Path);Continue end;
    if not Near then Continue;

    { Visible ≈ in front of camera and inside a wide view cone. }
    ToBot := BotPos - CamPos;
    Ahead := TVector3.DotProduct(ToBot, CamDir);
    if Ahead <= 0 then Continue;   { behind camera }
    Dist := Sqrt(ToBot.X * ToBot.X + ToBot.Y * ToBot.Y + ToBot.Z * ToBot.Z);
    if Dist < 0.01 then
      InView := True
    else
      InView := (Ahead / Dist) >= PoseMinCos;
    if not InView then Continue;

    PM.Update(SecondsPassed, Sit,Ag.Path);
  end;
end;

function TViewPlay.GetGroundShadeDiag: String;
var P: TVector3; Level: Single;
begin
  Result := 'front=unavailable';
  if (FActiveAvatarAgent=nil) or (FActiveAvatarAgent.State=nil) then Exit;
  P := FActiveAvatarAgent.State.FrontGroundPoint;
  Level := 0;
  if (FBikeInstance<>nil) and FBikeInstance.HasTripoRider then
    Level := FBikeInstance.ReadRider.GroundShade;
  Result := Format('front=(%.3f,%.3f,%.3f) valid=%s coverage=%.4f shade=%.4f',
    [P.X,P.Y,P.Z,BoolToStr(FActiveAvatarAgent.State.FrontGroundPointValid,True),
     FGroundShadeTarget,Level]);
end;

procedure TViewPlay.UpdateRiderGroundShade(const Dt: Single);
var Target, Current, Previous, Alpha, ResponseTime: Single; P: TVector3; Valid: Boolean;
begin
  if (FBikeInstance=nil) or not FBikeInstance.HasTripoRider then Exit;
  if not FBikeInstance.VisualDetailRequired then Exit;
  Target := FGroundShadeTarget;
  Valid := False;
  if (Assigned(FOsmStreaming)or Assigned(FDreamWorld)) and Assigned(FActiveAvatarAgent) and
    Assigned(FActiveAvatarAgent.State) and FActiveAvatarAgent.State.FrontGroundPointValid then
  begin
    P := FActiveAvatarAgent.State.FrontGroundPoint;
    if FPerfShadows and FPerfTerrain and FPerfRiders and FAtlasWorldShadows and
      not RidePreparationHeld and UseSharedRiderShadows and (FShadowAtlas <> nil) then
      Valid := FShadowAtlas.TryGroundCoverage(P, Target);
    if Valid then begin
      FGroundShadeAge := 0;
      FGroundShadePoint := P;
    end;
  end;
  if (SunShadowWeight<=0) or not (FPerfShadows and FPerfTerrain and FPerfRiders and FAtlasWorldShadows) or
    FOsmPrepHold or not UseSharedRiderShadows then
  begin
    if FShadowAtlas <> nil then FShadowAtlas.SetGroundProbe(Vector3(0, 0, 0), False);
    FGroundShadeTarget := 0;
    FGroundShadeAge := 0;
    if FBikeInstance.ReadRider.GroundShade<>0 then
      FBikeInstance.TripoRider.GroundShade:=0;
    Exit;
  end;
  { Missing ground/readback is unknown light, not a measured sunny sample.
    Hold briefly through asynchronous misses; never carry shade over a seek. }
  if not Valid then begin
    FGroundShadeAge := FGroundShadeAge + Math.Max(Dt, 0.0);
    Target := FGroundShadeTarget;
    if (FGroundShadeAge > 0.5) or
       (Assigned(FActiveAvatarAgent) and
        ((FActiveAvatarAgent.State.WorldPosition-FGroundShadePoint).Length > 5)) then
      Target := 0;
  end;
  FGroundShadeTarget := Target;
  Previous:=FBikeInstance.ReadRider.GroundShade;Current:=Previous;
  { At rest smooth asynchronous GPU coverage over 0.15 s. At speed keep the
    characteristic response distance within 0.35 m, independent of FPS. }
  ResponseTime := 0.15;
  if Assigned(FActiveAvatarAgent) and Assigned(FActiveAvatarAgent.State) then
    ResponseTime := Math.Min(ResponseTime, 0.35 /
      Math.Max(Abs(FActiveAvatarAgent.State.CurrentSpeed), 0.01));
  Alpha := 1-Exp(-Math.Max(Dt,0.0)/ResponseTime);
  Current := Current+(Target-Current)*Alpha;
  if Abs(Current-Target)<0.001 then Current := Target;
  if Current<>Previous then FBikeInstance.TripoRider.GroundShade:=Current;
end;

procedure TViewPlay.SetShadowTestRiders(const Count: Integer; const Zones: Boolean);
var I: Integer; B: TBikeInstance; Root: TCastleTransform;
begin
  if (Count < 0) or (Count > 15) then raise Exception.Create('Diagnostic rider count must be 0..15');
  if Assigned(FShadowTestBikes) then
    for I := 0 to FShadowTestBikes.Count - 1 do
    begin
      TObject(FShadowTestBikes[I]).Free;
      FShadowTestRoots[I].Free;
    end;
  FreeAndNil(FShadowTestBikes);
  FreeAndNil(FShadowTestRoots);
  FShadowTestZones := Zones;
  if Count = 0 then Exit;
  if (FBikeInstance = nil) or (MainViewport = nil) then
    raise Exception.Create('Start a ride before creating diagnostic riders');
  FShadowTestBikes := TList.Create;
  FShadowTestRoots := TCastleTransformList.Create(False);
  for I := 0 to Count - 1 do
  begin
    Root := TCastleTransform.Create(FreeAtStop);
    B := nil;
    try
      { Benchmark the actual current rider. The legacy bike_road2 JSON may
        reference a removed authoring file and silently yield just a bicycle. }
      B := LoadActiveBikeInstance(FreeAtStop,15,40,80,0,True,False);
      if not B.HasTripoRider then raise Exception.Create('Diagnostic rider model unavailable');
      Root.Add(B.Group);
      MainViewport.Items.Add(Root);
      ApplyWorldSunToBikeShadow(B);
      if UseSharedRiderShadows then B.ShadowMode := bsmNone else B.ShadowMode := bsmCGE;
      FShadowTestBikes.Add(B);
      FShadowTestRoots.Add(Root);
    except
      B.Free;
      Root.Free;
      raise;
    end;
  end;
  UpdateShadowTestRiders(0);
end;

function TViewPlay.ShadowTestRiderDiagnostics:TJSONArray;
var I:Integer;B:TBikeInstance;O:TJSONObject;
begin
  Result:=TJSONArray.Create;
  if FShadowTestBikes<>nil then for I:=0 to FShadowTestBikes.Count-1 do begin
    B:=TBikeInstance(FShadowTestBikes[I]);O:=B.AnimDebugJson;
    O.Add('motion',B.RiderMotionDebugJson);
    O.Add('shared_character',B.CharacterActor<>nil);
    if B.CharacterActor<>nil then O.Add('character_frames',Int64(B.CharacterActor.PublishedFrames));
    Result.Add(O);
  end;
end;

procedure TViewPlay.UpdateShadowTestRiders(const SecondsPassed: Single);
const ZoneDistance: array[0..4] of Single = (2.5, 7, 18, 40, 70);
var I: Integer; B: TBikeInstance; P, D, U, Side, Sun: TVector3;
  Distance, GroundY: Single;
begin
  if (FShadowTestBikes = nil) or (FBikeInstance = nil) then Exit;
  FBikeInstance.Group.Parent.GetWorldView(P, D, U);
  Side := TVector3.CrossProduct(D, U).Normalize;
  if FShadowTestZones and Assigned(FOsmStreaming) and FOsmStreaming.SunWorldDir(Sun) then
    Side := TVector3.CrossProduct(Sun, Vector3(0, 1, 0)).Normalize;
  for I := 0 to FShadowTestBikes.Count - 1 do
  begin
    B := TBikeInstance(FShadowTestBikes[I]);
    if FShadowTestZones then Distance := ZoneDistance[I mod 5]
    else Distance := 2.5 * (1 + I mod 5);
    FShadowTestRoots[I].SetWorldView(P + Side * Distance - D * (I div 5) * 3, D, U);
    if Assigned(FOsmStreaming) and FOsmStreaming.GroundYAt(
      FShadowTestRoots[I].Translation.X, FShadowTestRoots[I].Translation.Z, GroundY) then
      FShadowTestRoots[I].Translation := Vector3(FShadowTestRoots[I].Translation.X,
        GroundY, FShadowTestRoots[I].Translation.Z);
    B.Group.Exists := FPerfRiders;
    B.ShowShadow := FPerfShadows;
    B.AnimationEnabled := FPerfAnim;
    B.AnimateFrame(SecondsPassed); { disabled animation updates only world light }
  end;
end;

function TViewPlay.NoonSun(out Sun:TVector3):Boolean;
begin
  { CurrentSun returns the ray direction, while the package stores toward sun. }
  if FDreamWorld<>nil then begin Sun:=-FDreamWorld.Sun;Exit(True);end;
  Result:=Assigned(FOsmStreaming)and FOsmStreaming.Active and FOsmStreaming.SunWorldDir(Sun);
end;

function TViewPlay.CurrentSun(out Sun:TVector3):Boolean;
begin
  Result:=NoonSun(Sun);
  if Result then Sun:=-KeyLightDirection(-Sun);
end;

procedure TViewPlay.CaptureVisualState;
var T,H:Single;Noon:TVector3;
begin
  UpdateWorldSeason(GetTickCount64);
  if FClockStart<>0 then begin
    T:=Math.Min(1.0,(GetTickCount64-FClockStart)/1800.0);
    H:=FClockFrom+(FClockTo-FClockFrom)*T*T*(3-2*T);
    { Quantize the short crossfade to two minutes of world time to avoid
      publishing identical light values to every loaded tile every frame. }
    if T<1 then H:=Round(H*30)/30 else begin H:=RideHours[FDayPhase];FClockStart:=0 end;
    SetDaylightHour(H,FClockStart<>0);
  end;
  FVisual.Values:=Settings.GraphicsSnapshot(FVisual.Revision);
  FVisual.CameraPosition:=TVector3.Zero;
  if MainViewport.Camera<>nil then FVisual.CameraPosition:=MainViewport.Camera.WorldTranslation;
  FVisual.HaveSun:=NoonSun(Noon);
  if not FVisual.HaveSun then Noon:=Vector3(-0.40,-0.72,0.55);
  FVisual.Sun:=-KeyLightDirection(-Noon);
  FVisual.SkySun:=-SolarDirection(-Noon);
  FVisualValid:=True;
end;

procedure TViewPlay.UpdateTrip(RideDt, UiDt, Ftp, Cadence: Single);
var
  Input: TTripInput;
  Sit: TRiderSituation;
  Agent: TPhysicalAgent;
  Index: Integer;
begin
  if (FScreenFX=nil) or not FScreenFX.TripRunning then Exit;
  Input:=Default(TTripInput);
  Index:=FCameraLocalIndex;
  if (Index<0) or (Index>=Length(FLocalRiders)) then Index:=0;
  Agent:=RiderAgent(Index);
  if Assigned(Agent) and Assigned(Agent.State) and not RidePreparationHeld then
  begin
    Input.RiderIndex:=Index;
    Input.Forward:=Agent.State.ForwardDir;
    Input.SpeedMps:=Agent.State.CurrentSpeed;
    if FTravelMode=travelBicycle then
    begin
      Input.Watts:=Agent.State.AppliedPowerWatts;
      { Share the drivetrain's snapshot, including keyboard cadence and
        fixed-gear coasting. Hidden/frozen models may have skipped posing. }
      if (Ftp<0) and (RideDt>0) and (Index<Length(FLocalRiders)) then
      begin
        Sit:=FLocalRiders[Index].Situation((Index=0) and FKeyboardPowerActive,FKeyboardPower);
        Ftp:=Sit.FtpW;
        Cadence:=Sit.CadenceRpm;
      end;
      Input.Ftp:=Ftp;
      Input.Cadence:=Cadence;
      Input.Grounded:=FPerfRiders and Agent.State.RearGroundPointValid;
      Input.Contact:=Agent.State.RearGroundPoint;
    end;
  end else RideDt:=0;
  FScreenFX.AdvanceTrip(Input,RideDt,UiDt);
end;

procedure TViewPlay.UpdateRideLighting(const Scene:TRideSceneSources);
var Beams:TRideBeams;Bots:TBotHeadlights;BotCount,I:Integer;P,D,U:TVector3;
    UseShadows:Boolean;
begin
  if FScreenFX=nil then Exit;
  SetAnimePortraits(FScreenFX.AnimeRunning);
  Beams:=Default(TRideBeams);BotCount:=0;
  if FVehicleTraffic<>nil then Beams:=FVehicleTraffic.VisibleBeams;
  if DaylightPalette.Z>0.001 then begin
    if FPerfRiders and(FLocalBots<>nil)then
      BotCount:=FLocalBots.CollectHeadlights(Bots);
    if FPerfRiders and (FBikeInstance<>nil) and not FBikeInstance.OnFoot and not FBikeInstance.OnCatamaran and
       (FTravelMode<>travelFlight) and (AvatarTransform<>nil) then begin
      AvatarTransform.GetWorldView(P,D,U);
      Beams[0]:=BicycleHeadlight(P,D,U);
    end;
  end;
  FScreenFX.SetWorldSun(-FVisual.SkySun,Scene.Terrain and Scene.WorldReady,
    Assigned(FDreamWorld) and FDreamWorld.Coastal,
    Assigned(FDreamWorld) and (FDreamWorld.Id='lighthouse-island'));
  UseShadows:=Scene.Shadows and Scene.Terrain and Scene.WorldReady and
    not Scene.FocusOnly and not CliFlag('noshadow');
  if UseShadows and FScreenFX.Enabled and (FTravelMode<>travelFlight) then
    FScreenFX.WheelContacts:=RideWheelContacts(FVisual,Scene,FLocalRiders)
  else
    FScreenFX.WheelContacts:=Default(TWheelContacts);
  if FVehicleTraffic<>nil then
    FVehicleTraffic.ProjectedShadows:=UseShadows and FScreenFX.Enabled;
  if (FVehicleTraffic<>nil)and FVehicleTraffic.ProjectedShadows then
    FScreenFX.VehicleShadows:=FVehicleTraffic.Shadows
  else
    FScreenFX.VehicleShadows:=Default(TVehicleShadows);
  FScreenFX.UpdateDaylight(Beams,Bots,BotCount,UseShadows and Scene.WorldShadows,
    Scene.ShadowPlan.Reflections);
  FScreenFX.BeginLocalShadows(UseShadows,Scene.WorldShadows,Beams,Bots,BotCount);
  if FScreenFX.LocalShadows.Enabled and Scene.Riders then begin
    FScreenFX.LocalShadows.Consider(Scene.Bike);
    if FShadowTestBikes<>nil then
      for I:=0 to FShadowTestBikes.Count-1 do
        FScreenFX.LocalShadows.Consider(TBikeInstance(FShadowTestBikes[I]));
    for I:=1 to High(FLocalRiders) do FScreenFX.LocalShadows.Consider(FLocalRiders[I].Bike);
    if Scene.BotBikes<>nil then
      for I:=0 to Scene.BotBikes.Count-1 do
        FScreenFX.LocalShadows.Consider(TBikeInstance(Scene.BotBikes[I]));
    if Scene.Remote<>nil then
      for I:=0 to Scene.Remote.RemoteVisualCount-1 do
        FScreenFX.LocalShadows.Consider(Scene.Remote.BikeAtIndex(I));
  end;
  if Scene.Riders and (Scene.People<>nil) and
     (FScreenFX.LocalShadows.World or FScreenFX.LocalShadows.Ground.Active) then
    Scene.People.OfferLocalShadows(FScreenFX.LocalShadows);
  FScreenFX.LocalShadows.Publish;
end;

function TViewPlay.UseSharedRiderShadows: Boolean;
begin
  Result := (Assigned(FOsmStreaming)or Assigned(FDreamWorld)) and not CliFlag('legacyridershadows') and
    not CliFlag('catchwhite') and not CliFlag('capsules') and not CliFlag('noshadow');
end;

function TViewPlay.RiderShadowInfo: String;
begin
  if not UseSharedRiderShadows then Exit('legacy');
  if FShadowAtlas = nil then Exit('atlas: waiting');
  Result := FShadowAtlas.DebugInfo;
end;

function TViewPlay.RtxShadowInfo(const Diagnostics:Boolean):TJSONObject;
begin
  Result:=TJSONObject.Create;
  if FShadowAtlas<>nil then begin
    if Diagnostics and(FShadowAtlas.RtxBackend<>nil)then
      FShadowAtlas.RtxBackend.DebugReflections:=True;
    FShadowAtlas.RtxSnapshot(Result);
  end;
end;
procedure TViewPlay.GatherReflectionActors(Sender:TObject);
begin
  { Resolve the live objects on demand. No pointers to frame-local records
    or stack-based arrays survive PrepareRideFrame. }
  if Sender=MainViewport then CollectRideReflectionActors(RenderSources,FLocalRiders);
end;

function TViewPlay.RenderSources:TRideSceneSources;
begin
  Result:=Default(TRideSceneSources);
  Result.View:=TOsmImpostorViewport(MainViewport);
  Result.Dream:=FDreamVisual;
  if (FOsmStreaming<>nil) and (FOsmStreaming.Session<>nil) then
    Result.Map:=FOsmStreaming.Session.Map;
  Result.WorldReady:=(FDreamWorld<>nil) or ((FOsmStreaming<>nil) and FOsmStreaming.Active);
  Result.Bike:=FBikeInstance;
  Result.Batteries:=FBrakeBatteries;
  Result.LocalBots:=FLocalBots;
  Result.BotBikes:=FBotBikes;
  Result.OnCollectReflectionActors:=@GatherReflectionActors;
  Result.TestBikes:=FShadowTestBikes;
  Result.Remote:=FRemoteRiders;
  Result.People:=FAmbientPeople;
  Result.Traffic:=FVehicleTraffic;
  Result.Terrain:=FPerfTerrain;
  Result.Riders:=FPerfRiders;
  Result.FocusOnly:=FFocusMode;
  Result.SharedShadows:=UseSharedRiderShadows;
  Result.Shadows:=FPerfShadows;
  Result.PreparingPrograms:=not FPrograms.Ready;
  Result.WorldShadows:=FAtlasWorldShadows and not FOsmPrepHold;
  if HasActiveState then begin
    Result.FrontValid:=FActiveAvatarAgent.State.FrontGroundPointValid;
    Result.RearValid:=FActiveAvatarAgent.State.RearGroundPointValid;
    Result.Front:=FActiveAvatarAgent.State.FrontGroundPoint;
    Result.Rear:=FActiveAvatarAgent.State.RearGroundPoint;
  end;
end;

procedure TViewPlay.Render;
var Scene:TRideSceneSources;
begin
  FreezeDiagSetLocation('TViewPlay.Render: begin');
  if not FVisualValid then CaptureVisualState;
  Scene:=RenderSources;
  PlanRideFrame(FVisual,Scene);
  {$if defined(MSWINDOWS) and not defined(OpenGLES)}
  if not LocalRiderResourcesReady then FPrograms.StartLocalCompute(Scene.Bike);
  {$endif}
  if HasActiveState then FActiveAvatarAgent.TracePosition(mtRenderBegin);
  if FVehicleTraffic<>nil then FVehicleTraffic.RefreshRenderQuality;
  UpdateRideLighting(Scene);
  PrepareRideFrame(FVisual,Scene,FLocalRiders,FShadowAtlas);
  { Render and Update do not always alternate during a cold start. Keep the
    route map, including its Cancel button, in charge until it releases. }
  if FPreparationPanel<>nil then begin
    if not FOsmPrepHold and RidePreparationHeld then
      FPreparationPanel.ShowProgress(FPrograms.Progress(Scene,Length(FLocalRiders),LocalBotsParticipate))
    else if FPreparationPanel.Exists then FPreparationPanel.HideProgress;
  end;
  if HasActiveState and not FFocusMode then FActiveAvatarAgent.TracePosition(mtRenderReady);
  MotionTrace.EndFrame;
  inherited;
  FreezeDiagSetLocation('TViewPlay.Render: returned / viewport children');
end;

function TViewPlay.CanPrepareRide:Boolean;
begin
  Result:=not FOsmPrepHold and (Container.FrontView=Self) and (Container.PendingFrontView=Self);
end;

procedure TViewPlay.RenderOverChildren;
var CacheRoot:string;
begin
  FreezeDiagSetLocation('TViewPlay.RenderOverChildren: begin');
  inherited;
  if not FPrograms.Ready or not LocalRiderResourcesReady then begin
    if (FOsmStreaming<>nil) and (FOsmStreaming.Session<>nil) then
      CacheRoot:=FOsmStreaming.Session.CacheRoot
    else CacheRoot:=DefaultCacheRoot;
    FPrograms.Step(RenderSources,FActiveAvatarAgent,FLocalRiders,FShadowAtlas,
      CacheRoot,LocalBotsParticipate,@CanPrepareRide);
  end;
  if(FCameraWarmup<>nil)and(FCameraMode=pcmCinematic)and not WalkingCameraActive and
    not FFocusMode and not RidePreparationHeld then begin
    FreezeDiagSetLocation('TViewPlay.RenderOverChildren: camera warmup');
    FCameraWarmup.Step(MainViewport,True);
  end else if(MainViewport<>nil)and(MainViewport.Camera<>nil)then
    ClearCameraPrefetch(PtrUInt(MainViewport.Camera));
  FreezeDiagSetLocation('TViewPlay.RenderOverChildren: keyboard');
  if FKeyboard<>nil then FKeyboard.Render;
  FreezeDiagSetLocation('TViewPlay.RenderOverChildren: returned / present');
end;

function TViewPlay.CameraWarmupDiagnostics:TJSONObject;
begin
  if FCameraWarmup<>nil then Result:=FCameraWarmup.Diagnostics else Result:=TJSONObject.Create;
  Result.Add('shader_library',FPrograms.Diagnostics);
end;

function TViewPlay.PreviewPress(const Event:TInputPressRelease):Boolean;
begin
  if(FKeyboard<>nil)and FKeyboard.Handle(Event,Self)then Exit(True);
  Result:=inherited;
end;

procedure TViewPlay.ClickTrainingFocus(Sender:TObject);
begin SetTrainingFocus(not FFocusMode);end;

procedure TViewPlay.SetTrainingFocus(Value:Boolean);
begin
  if(Value=FFocusMode)or(Value and(FOsmPrepHold or not HasActiveState))then Exit;
  FFocusMode:=Value;FCameraDragging:=False;
  MainViewport.Exists:=not Value;FFocusPanel.Exists:=Value;
  if FRideMetricsHud<>nil then FRideMetricsHud.Exists:=not Value;
  FFocusPanel.SyncWindow(Value and(Container.PendingFrontView=Self) and not AssistantVisible(Container));
  if FWorkoutHud<>nil then FWorkoutHud.FocusMode:=Value;
  if Value then BindUiText(FFocusButton,'Return to 3D')
  else begin
    BindUiText(FFocusButton,'Training focus');
    if Assigned(FCinematicCam)and FCinematicCam.Enabled then FCinematicCam.ResetAtTarget;
  end;
  if FKeyboard<>nil then FKeyboard.Clear;
  FAdminLayoutValid:=False;UpdateAdminPanels;
end;

procedure TViewPlay.ReleaseWorldShadows;
begin
  FVisualValid:=False;
  FPrograms.WorldReleased;
  ReleaseRideRenderer(TOsmImpostorViewport(MainViewport),FShadowAtlas);
end;

procedure TViewPlay.UpdateGroundRiderShadow;
var
  Map: TGeneratedShadowMapNode;
  GroundReceiver: Boolean;
begin
  { Receiver selection belongs to the world, not to temporary map availability.
    Streaming/rebuilding the source must never expose the old transparent quad. }
  GroundReceiver := (Assigned(FOsmStreaming)or(Assigned(FDreamWorld)and UseSharedRiderShadows)) and not CliFlag('catchwhite');
  if Assigned(FBikeInstance) then
    FBikeInstance.SetGroundShadowReceiver(GroundReceiver);
  if not FPerfShadows or (not FPerfRiders and not UseSharedRiderShadows) then
  begin
    HideGroundRiderShadow;
    Exit;
  end;
  if UseSharedRiderShadows then
  begin
    if Assigned(FBikeInstance) then FBikeInstance.ShadowMode := bsmNone;
    if (FDreamWorld=nil)and not FOsmStreaming.Active then HideGroundRiderShadow;
    Exit; { atlas is updated on the render thread after all riders are posed }
  end;
  Map := nil;
  if Assigned(FBikeInstance) and FBikeInstance.Group.Visible and
     GroundReceiver and FOsmStreaming.Active then
    Map := FBikeInstance.GroundShadowMap;
  if (Map <> nil) and (Map.Light is TAbstractPunctualLightNode) then
    SetGroundRiderShadow(Map,
      TAbstractPunctualLightNode(Map.Light).GetProjectorMatrix, FBikeInstance.ShadowStrength)
  else
    ClearGroundRiderShadow;
end;

procedure TViewPlay.UpdateBotShadowLOD;
const
  ShadowLODOnDistSq  = 45.0 * 45.0;   { гистерезис: включить тень < 45 м }
  ShadowLODOffDistSq = 55.0 * 55.0;   { выключить > 55 м }
var
  I: Integer;
  DX, DZ, DSq: Single;
  Ag: TPhysicalAgent;
  BotBike: TBikeInstance;
  Near: Boolean;
begin
  if (not Assigned(FBotAgents)) or (not Assigned(FBotBikes)) then Exit;
  if not Assigned(AvatarTransform) then Exit;
  for I := 0 to FBotAgents.Count - 1 do
  begin
    Ag := TPhysicalAgent(FBotAgents[I]);
    if not Assigned(Ag.State) then Continue;
    DX := Ag.State.WorldPosition.X - AvatarTransform.Translation.X;
    DZ := Ag.State.WorldPosition.Z - AvatarTransform.Translation.Z;
    DSq := DX * DX + DZ * DZ;
    { Гистерезис 45/55 м по ТЕКУЩЕМУ режиму тени: без него бот на границе
      каждый кадр дёргал бы ApplyShadowMode, а она форсит переразметку
      shadow receivers всей сцены (микрофризы/моргание). }
    BotBike := nil;
    if I < FBotBikes.Count then
      BotBike := TBikeInstance(FBotBikes[I]);
    if (BotBike <> nil) and (BotBike.ShadowMode = bsmNone) then
      Near := DSq < ShadowLODOnDistSq
    else
      Near := DSq < ShadowLODOffDistSq;
    { Плоские пробы теневой плоскости считаем только там, где тень
      вообще рисуется: внутри shadow-LOD и при включённых райдерах. }
    Near:=Near and TLocalBotAgent(Ag).Visible;
    Ag.State.ShadowPlaneWanted := Near and FPerfRiders and FPerfShadows and not UseSharedRiderShadows;
    { Свой теневой проход bsmCGE только у ближних ботов; дальних
      тень не рисуем вообще (bsmNone). Сеттер идемпотентен. }
    if BotBike <> nil then
      if Near and not UseSharedRiderShadows then
        BotBike.ShadowMode := bsmCGE
      else
        BotBike.ShadowMode := bsmNone;
  end;
end;

procedure TViewPlay.ConfigureRemoteLighting(Manager: TRemoteRidersManager);
var Sun: TVector3;
begin
  { Match the local bike before attaching a late joiner. Without this
    assignment a Dream bike accepts the world's extra global lights. Both
    the wheel material and its shadow then miss the prelinked programs. }
  if CurrentSun(Sun) then Manager.SetShadowSunWorld(Sun);
  if UseSharedRiderShadows then Manager.SetShadowMode(bsmNone)
  else Manager.SetShadowMode(bsmCGE);
end;

procedure TViewPlay.ApplyWorldSunToBikeShadow(ABike: TBikeInstance);
var
  SunDir: TVector3;
begin
  if ABike = nil then Exit;
  if not CurrentSun(SunDir) then Exit;
  ABike.ShadowSunWorldDir := SunDir;
  Logger.Info(Format(
    '[ViewPlay] Bike contact shadow: world sun (%.3f, %.3f, %.3f)',
    [SunDir.X, SunDir.Y, SunDir.Z]));
end;

procedure TViewPlay.ApplyTerrainSlopeToBikeShadow;
{ Two jobs:
  1) Feed the physics where the shadow CENTRE is (bike + horizontal sun
     projection of the bike's mid height), so its ground-plane fit samples the
     terrain UNDER THE SHADOW, which a low sun pushes off to one side.
  2) Read back the ground normal the physics captured from the wheel/shadow
     samples and hand it to the capsule shadow.
  The offset feed applies to next frame's fit — fine, the sun pans slowly. }
const
  SHADOW_MID_H = 0.7;   { ~mid height of the bike+rider mass, m — sets how far
                          the shadow centre slides from the bike under a low sun }
var
  WorldN, LocalN, Sun: TVector3;
  invY, offX, offZ: Single;
begin
  if FBikeInstance = nil then Exit;
  if not Assigned(FActiveAvatarAgent) then Exit;
  if not Assigned(FActiveAvatarAgent.State) then Exit;

  { shadow-centre offset from the sun: centre slides opposite the sun's
    horizontal travel by mid_height / tan(elevation) }
  Sun := FBikeInstance.ShadowSunWorldDir;   { light travel, Y < 0 }
  if Sun.Y < -0.05 then
  begin
    invY := 1.0 / (-Sun.Y);
    offX := Sun.X * SHADOW_MID_H * invY;
    offZ := Sun.Z * SHADOW_MID_H * invY;
    { cap so a very low sun doesn't fling the sample patch metres away }
    if offX >  2.5 then offX :=  2.5;  if offX < -2.5 then offX := -2.5;
    if offZ >  2.5 then offZ :=  2.5;  if offZ < -2.5 then offZ := -2.5;
    FActiveAvatarAgent.State.ShadowCenterOffset := Vector3(offX, 0, offZ);
  end
  else
    FActiveAvatarAgent.State.ShadowCenterOffset := Vector3(0, 0, 0);

  if not FActiveAvatarAgent.State.ShadowGroundNormalValid then Exit;
  WorldN := FActiveAvatarAgent.State.ShadowGroundNormal;
  LocalN := FBikeInstance.Group.WorldInverseTransform.MultDirection(WorldN);
  FBikeInstance.ShadowGroundNormal := LocalN;
end;

procedure TViewPlay.Start;
var
  SL: TStringList;
  Labels: THudLabels;
  FogDistM: Single;
  FogClearM: Single;
  I: Integer;
  ModelStarted:TTimerResult;
begin
  ResetSignalPriority;FSignalRefresh:=0;
  for I:=0 to LocalRiderCount-1 do if AccountChangePending(I)then
    raise EInvalidOperation.Create(UiText('Account change in progress. Please wait.'));
  inherited;
  FPrograms.Start;
  LocalizeDesignedUi(Self);
  RiderWindSampler:=@WindVelocityAt;
  SceneLifecycleLog(Format('=== TViewPlay.Start BEGIN (old bike inst=$%p) ===',
    [Pointer(FBikeInstance)]));
  Enemies := TEnemyList.Create(true);
  FBotBikes:=nil;FBotAgents:=nil;FBotPoseManagers:=nil;FLocalBots:=nil;FAmbientPeople:=nil;

  { Маркер сборки — по нему в trainer_*.log видно, какая версия
    gameviewplay реально собрана. SNAP_SWAP помечен явно. }
  Logger.Info('[ViewPlay] ' + 'BUILD MARKER: gameviewplay rev=osm3d-8 '
    + 'SNAP_SWAP=OFF fit-stream');

  FOsmStreaming := nil;
  FVisualValid:=False;
  FDayPhase:=Settings.GetRideDayPhase;FClockStart:=0;SetDaylightHour(RideHours[FDayPhase]);
  FDefaultSky:=MainViewport.Background;FCoastalSky:=nil;FCoastalSkyActive:=False;
  if FDefaultSky<>nil then FDefaultSky.SetEffects([CreateSunSkyEffect]);
  FDreamWorld:=FNextDreamWorld;FNextDreamWorld:=nil;FDreamVisual:=FNextDreamVisual;FNextDreamVisual:=nil;
  FOsmSnapApplied := False;
  { perf-тумблеры (MCP perf.set): по умолчанию всё включено — поведение
    игры не меняется; сбрасываем на каждый Start, чтобы прошлый замер
    не протекал в новый заезд }
  FPerfAnim := True;
  FPerfAnimatePausedBots := False;
  { Pooling bike meshes regenerates coordinates and smooth normals every
    frame, saving only a few draw calls. Keep their prepared geometry. }
  MainViewport.DynamicBatching := False;
  MainViewport.OcclusionCulling := Settings.GetOcclusionCulling;
  for I := 1 to AppParamCount do
    if AppParamStr(I) = '--no-occlusion' then
      MainViewport.OcclusionCulling := False;
  FPerfRiders := True;
  FPerfTerrain := True;
  FPerfShadows := Settings.GetGraphicsOption(Ord(goShadowSize)) <> 0;
  FLeanTestActive := False;
  FLeanTestPhase := 0;
  FLeanTestPeriodS := 4;
  FLeanTestLeanAmpDeg := 25;
  FLeanTestSteerAmpDeg := 30;
  FLeanTestLastLean := 0;
  FLeanTestLastSteer := 0;
  FPeopleLens:=Default(TPeopleLensState);
  FChaseCamActive := False;   { MCP chase off each session — no extra cam work }
  { Path wobble off unless CLI re-enables below (must not leak from prior MCP). }
  PathTestWobbleConfigure(False);
  FOsmWidthsApplied := False;
  FGroundShadeTarget := 0;
  FGroundShadeAge := 0;
  FOsmPrepHold := False;            { взводится в ApplyCustomTerrainScene }
  FOsmPrepHoldLogTick := 0;
  FOsmPrepResumeAutoMove := False;
  FOsmPrepGroundSince := 0;
  FOsmPrepDiagUntil := 0;
  FOsmPrepDiagTick := 0;

  { Раннее: определить пути к данным выбранной карты и запустить
    стриминг по FIT до того, как любая логика трогает SceneLevel. }
  ResolveMapPaths;
  { A plain world launch has no implicit training route. Dream Worlds carry
    their own route; selecting a FIT explicitly also enables route following. }
  if (FCurrentFitPath='') and (FDreamWorld=nil) then FFreeExplore:=True;
  ApplyCustomTerrainScene;
  Logger.Info('[ViewPlay] ' + 'Start: после ApplyCustomTerrainScene, '
    + 'продолжаем стандартный Start...');

  { Init profiling log }
  FProfileLog := TStringList.Create;
  FProfileFrameNum := 0;
  FProfileDisplayAt := 0;
  ProfileLogLine('=== Session started ===');

  { FREEZE-DIAG anchors — see TViewPlay.Update. Heart-beat is throttled
    relative to session start so the log reads as ms-since-Start. }
  FFreezeDiagSessionStart  := GetTickCount64;
  FFreezeDiagLastHeartBeat := 0;
  Logger.Info('[FREEZE-DIAG] Session started — heart-beat anchor set');

  { Independent direct-to-disk diagnostic file. Logger.Info buffers
    (we saw 100+ lines arriving as a single burst in trainer.log),
    which makes the moment of a crash invisible — the in-memory buffer
    dies with the process. FreezeDiagLog flushes after every line, so
    the last line we see in freeze_direct_*.log is genuinely the last
    thing the process did. File is written next to the executable. }
  FreezeDiagInit(AppDirectory);
  FreezeDiagWrite('TViewPlay.Start: session begun');
  { Start the watchdog AFTER init. Watchdog writes a tick every 200 ms
    regardless of main thread state. If watchdog tics continue but
    main-thread heart-beat goes silent, main thread is deadlocked /
    stuck in native code. If even watchdog stops, the whole process
    was killed (TaskManager, native crash, signal). This is the final
    arbiter between "stalled" and "killed". }
  FreezeDiagStartWatchdog(200);

  { Режимы FPS по V (как в студии) + CLI --uncapped для автозамеров. }
  if CliUncapped then
  begin
    GFpsMode := flmVsyncOffMax;
    ApplyGameFpsMode;
    Logger.Info('[FPS] --uncapped: vsync off, без лимита FPS');
  end;
  { FPS-бисекция: --noshadow / --nolabels / --nofx / --shadowframe / --cpuprof / --nosteer. }
  GCliNoLabels := CliFlag('nolabels');
  if CliFlag('nosteer') then
  begin
    BikeDebugDisableSteer := True;
    Logger.Info('[FPS] --nosteer: FULL steer off (no SteerRot build, no lean/point)');
  end;
  if CliFlag('steer') then
  begin
    BikeDebugDisableSteer := False;
    Logger.Info('[FPS] --steer: steer ON (SteerRot + path + pedal lean/grips)');
  end;
  { Test: periodic carrot L/R sway so lean+bars are obvious.
    --path-wobble  |  --path-wobble=2.5  (meters each side, period 8 s)
    --no-path-wobble disables. Live toggle: MCP path.wobble. }
  if CliFlag('no-path-wobble') or CliFlag('nopathwobble') then
  begin
    PathTestWobbleConfigure(False);
    Logger.Info('[PATH] --no-path-wobble: test lateral sway OFF');
  end
  else if CliFlag('path-wobble') or CliFlag('pathwobble') then
  begin
    PathTestWobbleConfigure(True, 2.0, 8.0);
    Logger.Info(Format(
      '[PATH] --path-wobble: ±%.1f m @ %.1f s (periodic carrot L/R)',
      [PathTestWobbleGetAmplitudeM, PathTestWobbleGetPeriodS]));
  end
  else
  begin
    for I := 1 to AppParamCount do
      if Copy(AppParamStr(I), 1, 14) = '--path-wobble=' then
      begin
        PathTestWobbleConfigure(True,
          StrToFloatDef(StringReplace(Copy(AppParamStr(I), 15, MaxInt), '.',
            DefaultFormatSettings.DecimalSeparator, [rfReplaceAll]), 2.0),
          8.0);
        Logger.Info(Format(
          '[PATH] --path-wobble=±%.2f m @ %.1f s',
          [PathTestWobbleGetAmplitudeM, PathTestWobbleGetPeriodS]));
        Break;
      end;
  end;
  { ApplySnappedWidths purpose: camera (default) vs bridge (XZ pull).
    --road-pull / --bridge-path  → aspBridge at ApplySnapWidthsAndLanes
    --no-road-pull / --camera-path → aspCamera (default)
    --no-findpath-fullscan / --findpath-fullscan }
  begin
    if CliFlag('no-road-pull') or CliFlag('noroadpull')
       or CliFlag('camera-path') or CliFlag('camerapath') then
      PathBisectConfigure(False, PathFindFullRescanEnabled)
    else if CliFlag('road-pull') or CliFlag('roadpull')
       or CliFlag('bridge-path') or CliFlag('bridgepath') then
      PathBisectConfigure(True, PathFindFullRescanEnabled);
    if CliFlag('no-findpath-fullscan') or CliFlag('nofindpathfullscan') then
      PathBisectConfigure(PathRoadPriorityPullEnabled, False)
    else if CliFlag('findpath-fullscan') or CliFlag('findpathfullscan') then
      PathBisectConfigure(PathRoadPriorityPullEnabled, True);
    Logger.Info('[PATH] ApplySnapped purpose flags ' + PathBisectFlagsJSON);
  end;
  { WheelEcc off by default (BikeDebugDisableWheelEcc=True). Opt-in: --wheelecc }
  if CliFlag('wheelecc') then
  begin
    BikeDebugDisableWheelEcc := False;
    Logger.Info('[FPS] --wheelecc: WheelEcc correction ON (GPU PLUG + CPU T)');
  end;
  if CliFlag('nowheelecc') then
  begin
    BikeDebugDisableWheelEcc := True;
    Logger.Info('[FPS] --nowheelecc: WheelEcc OFF');
  end;
  if CliFlag('nolightsun') then
  begin
    BikeShadowSunGlobal := False;
    Logger.Info('[FPS] --nolightsun: BikeShadowSun не Global');
  end;
  if CliFlag('cpuprof') then
  begin
    GpuFrameProfilingEnabled := True;
    GlobalCpuProfiler.SetEnabled(True);
    InsertFront(TProfiledSceneTick.Create(FreeAtStop));   { GPU frame timer + счётчики;
      owner=FreeAtStop (раньше — Self): иначе каждый Start добавлял ЕЩЁ один
      тик в UI view'а, и GPU-таймеры дублировались с каждым заездом. }
    Logger.Info('[FPS] --cpuprof: CPU/GPU profiler включён (сводка в osm3d-лог)');
  end;
  { FPS-бисекция физики агентов: --nocontrol / --nosteps / --noground. }
  AgentCliNoControl := CliFlag('nocontrol');
  AgentCliNoSteps   := CliFlag('nosteps');
  AgentCliNoGround  := CliFlag('noground');
  if AgentCliNoControl or AgentCliNoSteps or AgentCliNoGround then
    Logger.Info(Format('[FPS] physics bisect: nocontrol=%s nosteps=%s noground=%s',
      [BoolToStr(AgentCliNoControl, True), BoolToStr(AgentCliNoSteps, True),
       BoolToStr(AgentCliNoGround, True)]));

  { ── Camera controller ── }
  FCamera := TCameraController.Create;
  FCamera.Setup(
    ThirdPersonNavigation,
    AvatarTransform,
    FreeAtStop,
    nil, CheckboxAimAvatar,
    nil, CheckboxImmediatelyFixBlockedCamera,
    SliderAirRotationControl, SliderAirMovementControl,
    ButtonChangeTransformationAuto, ButtonChangeTransformationDirect,
    ButtonChangeTransformationVelocity, ButtonChangeTransformationForce
  );

  { ── BLE HUD updater ── }
  FBLEHud := TBLEHudUpdater.Create;
  FBLEHud.Reset;
  if FWorkoutHud=nil then begin
    FWorkoutHud:=TWorkoutHud.Create(FreeAtStop);FWorkoutHud.OnFinishRide:=@ClickFinishWorkoutRide;
    InsertFront(FWorkoutHud);
  end;
  FFocusMode:=False;
  FFocusPanel:=TTrainingFocusPanel.Create(FreeAtStop);FFocusPanel.Exists:=False;InsertBack(FFocusPanel);
  FKeyboard:=TUiKeyboardNavigation.Create(FreeAtStop);FKeyboard.Exists:=False;InsertFront(FKeyboard);
  BeginActivityRecord;
  FRideMetricsHud:=TRideMetricsHud.Create(FreeAtStop);
  InsertFront(FRideMetricsHud);
  Labels:=FRideMetricsHud.Labels;
  LabelSpeed:=Labels.LabelSpeed;
  LabelPower:=Labels.LabelPower;
  LabelCorr:=Labels.LabelCorr;
  LabelCadence:=Labels.LabelCadence;
  LabelHeart:=Labels.LabelHeart;
  LabelSlope:=Labels.LabelSlope;
  LabelTransmission:=Labels.LabelTransmission;
  LabelWork:=Labels.LabelWork;
  LabelWorkTSS:=Labels.LabelWorkTSS;
  Labels.LabelPitch := LabelPitch;
  Labels.LabelInfo := LabelInfo;
  Labels.LabelRecordingStatus:=TCastleLabel.Create(FreeAtStop);
  Labels.LabelRecordingStatus.FontSize:=16;Labels.LabelRecordingStatus.Color:=Vector4(1,0.62,0.22,1);
  Labels.LabelRecordingStatus.Anchor(hpLeft,20);Labels.LabelRecordingStatus.Anchor(vpTop,-160);
  Labels.LabelRecordingStatus.MaxWidth:=700;Labels.LabelRecordingStatus.Exists:=False;
  InsertFront(Labels.LabelRecordingStatus);
  FBLEHud.SetLabels(Labels);

  { ── Rider list panel — scrollable card list ── }
  FHasOtherRiders := LocalRiderCount>1;
  FAdminLayoutValid := False;
  FRiderListCount:=0;
  FRidePanelCollapsed:=False;
  {$ifdef ANDROID}
  if Container<>nil then FRidePanelCollapsed:=
    RideSmallScreen(Container.UnscaledWidth,Container.UnscaledHeight);
  {$endif}
  if Assigned(VerticalGroup1) then
  begin
    VerticalGroup1.AutoSizeHeight := True;
    VerticalGroup1.Padding:=RidePanelPadding;VerticalGroup1.Spacing:=RidePanelGap;
    VerticalGroup1.HorizontalAnchorParent := hpRight;
    VerticalGroup1.HorizontalAnchorSelf := hpRight;
    VerticalGroup1.Translation := Vector2(-10, -210);
    { Children handle map panning / list scrolling first. The group absorbs
      otherwise unhandled pointer events, including a list too short to scroll,
      so a panel gesture never starts a camera drag behind it. }
    VerticalGroup1.OnPress:=@RidePanelPointer;
    VerticalGroup1.OnRelease:=@RidePanelPointer;
    VerticalGroup1.OnMotion:=@RidePanelMotion;

    FRidePanelHeader:=TRidePanelHeader.Create(FreeAtStop);
    FRidePanelHeader.Name:='RidePanelHandle';FRidePanelHeader.OnMinimize:=@MinimizeRidePanel;
    VerticalGroup1.InsertFront(FRidePanelHeader);
    FRidePanelShow:=TMenuButton.Create(FreeAtStop);
    FRidePanelShow.Name:='ShowRidePanel';TMenuButton(FRidePanelShow).AutoIcon:=False;
    FRidePanelShow.AutoSize:=False;BindUiText(FRidePanelShow,'Map & riders');
    FRidePanelShow.OnClick:=@ShowRidePanel;InsertFront(FRidePanelShow);

    FRiderScroll := TRidePanelScroll.Create(FreeAtStop);
    FRiderScroll.Exists := False;
    FRiderScroll.Width := 270;
    FRiderScroll.Height := 600;
    FRiderScroll.ScrollBarWidth := 8;
    FRiderScroll.EnableDragging := True;
    VerticalGroup1.InsertFront(FRiderScroll);

    FRideMap:=TRideMapPanel.Create(FreeAtStop);FRideMap.Name:='RideMap';
    FRideMap.OnLayout:=@RideMapLayout;FRideMap.OnTeleport:=@RideMapTeleport;
    VerticalGroup1.InsertFront(FRideMap);
    FNextRideHud:=0;FMapPath:=nil;FMapPathCount:=-1;FMapDistances:=nil;FMapTotal:=0;FMapTeleportPending:=False;

    FRiderInner := TCastleVerticalGroup.Create(FreeAtStop);
    FRiderInner.Spacing := 3;
    FRiderInner.Padding := 2;
    FRiderScroll.ScrollArea.InsertFront(FRiderInner);
  end;

  Logger.Info('[ViewPlay] ' + '========== START: Loading models ==========');

  { Log SceneAvatar state from design file BEFORE any programmatic loading }
  if Assigned(SceneAvatar) then
  begin
    Logger.Info('[ViewPlay] ' + Format('SceneAvatar BEFORE load: Name="%s" Url="%s" RootNode=$%p Exists=%s',
      [SceneAvatar.Name, SceneAvatar.Url, Pointer(SceneAvatar.RootNode),
       BoolToStr(SceneAvatar.Exists, True)]));
    if not SceneAvatar.BoundingBox.IsEmpty then
      Logger.Info('[ViewPlay] ' + Format('SceneAvatar BEFORE BBox: (%.3f,%.3f,%.3f)-(%.3f,%.3f,%.3f)',
        [SceneAvatar.BoundingBox.Data[0].X, SceneAvatar.BoundingBox.Data[0].Y, SceneAvatar.BoundingBox.Data[0].Z,
         SceneAvatar.BoundingBox.Data[1].X, SceneAvatar.BoundingBox.Data[1].Y, SceneAvatar.BoundingBox.Data[1].Z]))
    else
      Logger.Info('[ViewPlay] ' + 'SceneAvatar BEFORE BBox: EMPTY (ok, not loaded yet)');
  end
  else
    Logger.Info('[ViewPlay] ' + 'WARNING: SceneAvatar is nil!');

  { Load parametric bike+rider as TBikeInstance with 4 LOD levels }
  if Assigned(AvatarTransform) and Assigned(SceneAvatar) then
  begin
    Logger.Info('[ViewPlay] ' + 'Loading AVATAR with LOD (BikeFit selection)');
    try
      { Байкфит: SelectedBikeJson + SelectedRiderGlb из AppSettings }
      ModelStarted:=Timer;
      FBikeInstance := LoadActiveBikeInstance(FreeAtStop,15,40,80,0,True,FTravelMode=travelWalk);
      FPrograms.RecordTime(rpPlayerModel,ModelStarted);
    except
      on E: Exception do
      begin
        Logger.Info('[BikeAvatar] ' + 'Failed to load bike instance: ' + E.Message);
        Logger.Info('[ViewPlay] ' + 'Falling back to single-scene load');
        try
          LoadBikeAvatarFromJSON(ResolveActiveBikeJsonUrl, SceneAvatar);
        except
          on E2: Exception do
            Logger.Info('[BikeAvatar] ' + 'Fallback also failed: ' + E2.Message);
        end;
      end;
    end;
    { Пост-настройка уже загруженного инстанса — ОТДЕЛЬНЫЙ try, без фолбэка:
      исключение здесь (тень/пробы/позы) не должно запускать легаси-загрузку —
      она грузила ВТОРОЙ байк поверх живого (баг «удвоенный велосипед
      после стоп→ехать»: легаси-путь — π-разворот и без райдера). }
    if Assigned(FBikeInstance) then
    try
      SceneAvatar.Load(nil, True);
      SceneAvatar.Add(FBikeInstance.Group);
      SceneLifecycleLog(Format(
        'VIEWPLAY avatar loaded: inst=$%p group=$%p sceneavatar=$%p kids=%d',
        [Pointer(FBikeInstance), Pointer(FBikeInstance.Group),
         Pointer(SceneAvatar), SceneAvatar.Count]));
      Logger.Info('[ViewPlay] TBikeInstance loaded OK, unified scene with 4 LOD groups');

      { Колёсные пробы физики — по реальным осям байка, а не по bbox сцены:
        bbox включает теневой catcher/rig, и пробы улетали на метры вперёд/
        назад от колёс (эффект «подвески» и провалы под текстуру дороги). }
      if Assigned(FOfflineAvatar) and Assigned(FOfflineAvatar.Physics) then
        FOfflineAvatar.Physics.SetWheelProbeHalfSpan(FBikeInstance.AxleHalfSpanM,FBikeInstance.WheelRadiusM);
      ApplyWheelProbeFromBike;

      { Общее солнце сессии -> контактная тень аватара. Стриминговая карта
        уже запущена выше (ApplyCustomTerrainScene), её солнце и теневые
        маски считаются из того же route start UTC. }
      ApplyWorldSunToBikeShadow(FBikeInstance);

      { ДИАГ-флаги ДО ShadowMode: EnsureShadowMapLight (создание catcher'а)
        читает BikeShadowCatcherBlend в момент SetShadowMode — после
        назначения режима флаг уже не действовал. }
      ParseShadowLiftCli;
      if CliFlag('catchwhite') then
      begin
        BikeShadowCatcherBlend := False;
        Logger.Info('[DIAG] --catchwhite: catcher белый opaque');
      end;

      { The rig generates the depth map. UpdateGroundRiderShadow samples it
        on the streamed ground and hides the transparent receiver there. }
      FBikeInstance.ShowShadow := True;
      if UseSharedRiderShadows then FBikeInstance.ShadowMode := bsmNone
      else FBikeInstance.ShadowMode := bsmCGE;
      { теневое солнце должно перебивать глобальное солнце карты на catcher'е,
        иначе тень размывается до невидимости. С Global=False (дефолт после
        фикса мульти-солнц) 30.0 светит ТОЛЬКО на catcher — пересвета байка/
        райдера больше нет, а контраст тени максимален. }
      FBikeInstance.ShadowSunIntensity := 30.0;
      if CliFlag('noshadow') then
      begin
        FBikeInstance.ShadowMode := bsmNone;
        Logger.Info('[FPS] --noshadow: байк без движковой тени');
      end;
      if CliFlag('capsules') then
      begin
        FBikeInstance.ShadowMode := bsmCapsules;
        Logger.Info('[FPS] --capsules: байк на капсульной тени (бот остаётся bsmCGE)');
      end;
      if CliFlag('novolshadow') then
      begin
        FBikeInstance.EngineShadowVolumes := False;
        Logger.Info('[FPS] --novolshadow: свет+catcher есть, volume-проход выключен');
      end;

      FPoseManager := TRiderPoseManager.Create(FBikeInstance);
      Logger.Info(Format('[ViewPlay] Compiled rider catalog: %d poses', [FPoseManager.PoseCount]));
      if Settings.FitParamsValid then
      begin
        FPoseManager.OverlayKneeAnkle(Settings.FitKneeFlare, Settings.FitAnkleFlex);
        ApplyFitKneeAnkle(FBikeInstance,
          Settings.FitKneeFlare, Settings.FitAnkleFlex);
        Logger.Info(Format('[ViewPlay] Pose overlay knee=%.2f ankle=%.0f',
          [Settings.FitKneeFlare, Settings.FitAnkleFlex]));
      end;
      Logger.Info('[ViewPlay] ' + FPoseManager.DumpPoses);
    except
      on E: Exception do
        Logger.Info('[ViewPlay] ' + 'Post-load bike setup failed (инстанс живой, едем дальше): '
          + E.ClassName + ': ' + E.Message);
    end;
  end;

  if Assigned(SceneAvatar) then
  begin
    SceneAvatar.Pickable := false;
    SceneAvatar.Collides := false;
  end;

  if Assigned(AvatarTransform) then
  begin
    AvatarTransform.Pickable := false;
    AvatarTransform.Collides := false;
  end;

  if Assigned(AvatarRigidBody) then
    AvatarRigidBody.Exists := false;

  FCamera.InitDefaults;

  FMenuButton := TMenuButton.Create(FreeAtStop);
  FTouchControls:=TTravelTouchControls.Create(FreeAtStop);
  FTouchControls.CameraButton.OnClick:=@ClickTouchCamera;
  InsertFront(FTouchControls);
  { Map/list gestures take priority over the full-screen camera look pad. }
  if VerticalGroup1<>nil then begin
    if VerticalGroup1.Parent<>nil then VerticalGroup1.Parent.RemoveControl(VerticalGroup1);
    InsertFront(VerticalGroup1);
  end;
  if FRidePanelShow<>nil then FRidePanelShow.MoveToFront;
  TMenuButton(FMenuButton).AutoIcon:=False;
  FMenuButton.Name:='RideMenu';
  {$ifdef ANDROID}BindUiText(FMenuButton,'Menu');{$else}BindUiText(FMenuButton, 'Menu  Esc');{$endif}
  FMenuButton.AutoSize := False;
  FMenuButton.Width := 136;
  FMenuButton.Height := 44;
  FMenuButton.Anchor(hpLeft, 12);
  FMenuButton.Anchor(vpTop, -278);
  FMenuButton.OnClick := @ClickMenu;
  InsertFront(FMenuButton);
  FAssistantButton:=TMenuButton.Create(FreeAtStop);FAssistantButton.Name:='RideAssistant';
  FAssistantButton.AutoSize:=False;TMenuButton(FAssistantButton).AutoIcon:=False;
  BindUiText(FAssistantButton,'Assistant');FAssistantButton.OnClick:=@ClickAssistant;
  InsertFront(FAssistantButton);
  FFocusButton:=TMenuButton.Create(FreeAtStop);BindUiText(FFocusButton,'Training focus');
  TMenuButton(FFocusButton).AutoIcon:=False;
  FFocusButton.Name:='RideTrainingFocus';
  FFocusButton.AutoSize:=False;FFocusButton.Width:=180;FFocusButton.Height:=44;FFocusButton.FontSize:=15;
  FFocusButton.Anchor(hpLeft,160);FFocusButton.Anchor(vpTop,-278);
  FFocusButton.OnClick:=@ClickTrainingFocus;InsertFront(FFocusButton);

  ActivateOfflineMode;

  if Assigned(SceneAvatar) then
  begin
    Logger.Info('[ViewPlay] ' + Format('SceneAvatar AFTER ActivateOfflineMode: Url="%s" RootNode=$%p',
      [SceneAvatar.Url, Pointer(SceneAvatar.RootNode)]));
    if not SceneAvatar.BoundingBox.IsEmpty then
      Logger.Info('[ViewPlay] ' + Format('SceneAvatar post-Activate BBox: (%.3f,%.3f,%.3f)-(%.3f,%.3f,%.3f)',
        [SceneAvatar.BoundingBox.Data[0].X, SceneAvatar.BoundingBox.Data[0].Y, SceneAvatar.BoundingBox.Data[0].Z,
         SceneAvatar.BoundingBox.Data[1].X, SceneAvatar.BoundingBox.Data[1].Y, SceneAvatar.BoundingBox.Data[1].Z]));
  end;
  Logger.Info('[ViewPlay] ' + '========== START: Model loading complete ==========');

  { Dark background for FPS/profiler label. Раньше было только при /log —
    оверлей «пропадал» у всех, кто запускает игру без флага; теперь
    виден всегда (тяжёлый профильный лог по-прежнему под /log). }
  if Assigned(LabelFps) and Assigned(LabelFps.Parent) then
  begin
    LabelFps.Exists := True;
    begin
      FFpsBgRect := TCastleRectangleControl.Create(FreeAtStop);
      FFpsBgRect.Color := Vector4(0, 0, 0, 0.70);
      FFpsBgRect.FullSize := false;
      FFpsBgRect.Width := 480;
      FFpsBgRect.Height := 110;
      FFpsBgRect.HorizontalAnchorParent := hpRight;
      FFpsBgRect.HorizontalAnchorSelf := hpRight;
      FFpsBgRect.VerticalAnchorParent := vpTop;
      FFpsBgRect.VerticalAnchorSelf := vpTop;
      FFpsBgRect.Translation := Vector2(-10, -130);
      LabelFps.Parent.InsertBack(FFpsBgRect);
      LabelFps.FontSize := 14;
      LabelFps.Anchor(hpRight, -18);
      LabelFps.Anchor(vpTop, -138);
    end;
  end;

  { ── Bot debug panel (top-left, /log only) ── }
  if GLogEnabled then
  begin
    FBotPanel := TCastleRectangleControl.Create(FreeAtStop);
    FBotPanel.Color := Vector4(0, 0, 0, 0.70);
    FBotPanel.FullSize := false;
    FBotPanel.Width := 190;
    FBotPanel.Height := 76;   { только бот-ряд; FX-тумблеры переехали в FFxPanel }
    FBotPanel.HorizontalAnchorParent := hpLeft;
    FBotPanel.HorizontalAnchorSelf := hpLeft;
    FBotPanel.VerticalAnchorParent := vpTop;
    FBotPanel.VerticalAnchorSelf := vpTop;
    FBotPanel.Translation := Vector2(10, -10);

    FBotPanelLabel := TCastleLabel.Create(FreeAtStop);
    BindUiText(FBotPanelLabel, 'Server Bots');
    FBotPanelLabel.FontSize := 14;
    FBotPanelLabel.Color := Vector4(0.8, 0.9, 1.0, 1);
    FBotPanelLabel.Anchor(hpLeft, 10);
    FBotPanelLabel.Anchor(vpTop, -8);
    FBotPanel.InsertFront(FBotPanelLabel);

    FBotAddBtn := TMenuButton.Create(FreeAtStop);
    BindUiText(FBotAddBtn, '+ Bot');
    FBotAddBtn.FontSize := 13;
    FBotAddBtn.Width := 80;
    FBotAddBtn.Height := 30;
    FBotAddBtn.Anchor(hpLeft, 10);
    FBotAddBtn.Anchor(vpTop, -36);
    FBotAddBtn.OnClick := {$ifdef FPC}@{$endif} OnBotAddClick;
    FBotPanel.InsertFront(FBotAddBtn);

    FBotRemoveBtn := TMenuButton.Create(FreeAtStop);
    BindUiText(FBotRemoveBtn, 'Clear All');
    FBotRemoveBtn.FontSize := 13;
    FBotRemoveBtn.Width := 80;
    FBotRemoveBtn.Height := 30;
    FBotRemoveBtn.Anchor(hpLeft, 100);
    FBotRemoveBtn.Anchor(vpTop, -36);
    FBotRemoveBtn.OnClick := {$ifdef FPC}@{$endif} OnBotRemoveClick;
    FBotPanel.InsertFront(FBotRemoveBtn);

    InsertFront(FBotPanel);
  end;

  FFxPanel:=TCastleRectangleControl.Create(FreeAtStop);
  FFxPanel.Color:=Vector4(0,0,0,0);
  FFxPanel.FullSize:=False;
  { The enclosing scroll view handles its wheel and drag input.
    The outer panel consumes unused pointer events before they reach the world. }
  if FBotPanel<>nil then begin
    RemoveControl(FBotPanel);FFxPanel.InsertFront(FBotPanel);
    FBotPanel.Color:=MenuInset;FBotPanelLabel.Color:=MenuText;
  end;
  FSceneQualityPanel:=TSceneQualityPanel.Create(FreeAtStop);
  FSceneQualityPanel.OnQualityChange:=@SceneQualityChanged;
  FSceneQualityPanel.OnToggleAuto:=@ToggleCameraAuto;
  FSceneQualityPanel.OnLayoutChanged:=@SceneQualityLayout;
  FSceneQualityPanel.AttachAdvanced(FFxPanel,FBotPanel);
  if FTravelMode=travelBicycle then begin
    FSceneQualityPanel.AddShot(sgRearShot,'ShotFollow','Rear view',Ord(cmMoto),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgCrane,'ShotCrane','Rising shot',Ord(cmCrane),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgRiders,'ShotRideBy','Ride alongside',Ord(cmRideBy),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgFaceShot,'ShotPortrait','Rider portrait',Ord(cmPortrait),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgFanShot,'ShotSpectator','Spectators',Ord(cmSpectator),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgDogShot,'ShotDog','Dogs',Ord(cmDog),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgWheelShot,'ShotWheel','Wheel detail',Ord(cmWheel),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgFrontShot,'ShotFront','Front view',Ord(cmReverse),@ChooseCameraShot);
    FSceneQualityPanel.AddShot(sgAerial,'ShotAerial','Aerial view',Ord(cmHelicopter),@ChooseCameraShot);
  end;
  FFxBtnTreeSeason:=FSceneQualityPanel.AddTool(sgSeason,'FxSeason','Season',@OnFxToggleClick,stsMain);
  FFxBtnTime:=FSceneQualityPanel.AddTool(sgTimeOfDay,'FxTimeOfDay','Time of day',@OnFxToggleClick,stsMain);
  FFxBtnTrip:=FSceneQualityPanel.AddTool(sgTrip,'FxTrip','Fantasy',@OnFxToggleClick,stsMain);
  BindUiText(FFxBtnTrip,'Fantasy. Light follows your power and cadence.','Tooltip');
  FFxBtnAnime:=FSceneQualityPanel.AddTool(sgAnime,'FxAnime','Anime',@OnFxToggleClick,stsMain);
  BindUiText(FFxBtnAnime,'Anime. Ink outlines, painted clouds and cel shading.','Tooltip');
  FFxBtnFog:=FSceneQualityPanel.AddTool(sgFog,'FxFog','Fog',@OnFxToggleClick);
  FFxBtnBloom:=FSceneQualityPanel.AddTool(sgBloom,'FxBloom','Bloom',@OnFxToggleClick);
  FFxBtnTone:=FSceneQualityPanel.AddTool(sgTone,'FxTone','Tone',@OnFxToggleClick);
  FFxBtnPoster:=FSceneQualityPanel.AddTool(sgPoster,'FxPoster','Posterization',@OnFxToggleClick);
  FFxBtnKuwa:=FSceneQualityPanel.AddTool(sgKuwa,'FxKuwahara','Kuwahara',@OnFxToggleClick);
  FFxBtnHatch:=FSceneQualityPanel.AddTool(sgHatch,'FxHatch','Hatching',@OnFxToggleClick);
  FFxBtnAnim:=FSceneQualityPanel.AddTool(sgAnim,'PerfAnim','Animation',@OnFxToggleClick);
  FFxBtnShad:=FSceneQualityPanel.AddTool(sgShadow,'PerfShadow','Shadow',@OnFxToggleClick);
  FFxBtnPath:=FSceneQualityPanel.AddTool(sgPath,'FxPath','Path',@OnFxToggleClick);
  FFxBtnWorldShad:=FSceneQualityPanel.AddTool(sgWorldShadow,'FxWorldShadow','Dynamic world',@OnFxToggleClick);
  FFxBtnOcclusion:=FSceneQualityPanel.AddTool(sgOcclusion,'FxCulling','Culling',@OnFxToggleClick);
  FFxBtnTrees:=FSceneQualityPanel.AddTool(sgTreeModel,'FxTreeModel','Trees',@OnFxToggleClick);
  {$ifndef ANDROID}
  FFxBtnVideo:=FSceneQualityPanel.AddTool(sgVideo,'RecordVideo','Record video',@ClickRecordVideo);
  FFxBtnVideo.ToolState(True,'30 FPS');
  BindUiText(FFxBtnVideo,'Offline recording. Esc finishes and saves the video.','Tooltip');
  {$endif}
  InsertFront(FSceneQualityPanel);

  { ── Remote riders manager ── }
  FRemoteRiders := TRemoteRidersManager.Create(FreeAtStop);
  FPrimaryPublisher:=FRemoteRiders;
  FRemoteRiders.OnProfileLog := {$ifdef FPC}@{$endif} ProfileLogLine;
  FRemoteRiders.Setup(
    MainViewport,
    SceneLevel,
    AvatarTransform,
    FOfflineAvatar.Path
  );
  FRemoteRiders.InitPathCumDist;

  ConfigureRemoteLighting(FRemoteRiders);

  { ── Apply PBR terrain texture ──
    Для стриминга (выбран FIT) пропускаем: террейн стримится из Osm3d.
    Для дефолтной карты — ApplyTerrainTexture по дизайновому SceneLevel. }
  if (FCurrentFitPath = '')and(FDreamWorld=nil)and not FPointExplore then
    ApplyTerrainTexture
  else
    Logger.Info('[ViewPlay] ' + 'StreamingMap: ApplyTerrainTexture пропущен (террейн стримится)');

  { ── Preload terrain texture variants for ' \ cycling ──
    Для стриминга пропускаем: переключение текстур террейна к тайлам
    Osm3d не применяется. }
  if (FCurrentFitPath = '')and(FDreamWorld=nil)and not FPointExplore then
  begin
    ScanTerrainTextureFolders;
    PreloadTerrainTextures;
  end
  else
    Logger.Info('[ViewPlay] ' + 'StreamingMap: PreloadTerrainTextures пропущен');

  FRoomStartApplied:=False;ConnectRideRoom;
  if Assigned(FRemoteRiders.RideClient) then
    FRemoteRiders.RideClient.OnRiderCountChanged := @RiderCountChanged;

  { ── Lane manager — shared by all riders ── }
  FLaneManager := TLaneManager.Create;
  if FDreamWorld<>nil then
    FLaneManager.SetRoad(FDreamWorld.Width, FRemoteRiders.PathTotalLength)
  else
    FLaneManager.SetRoad(8.0, FRemoteRiders.PathTotalLength);
  FLocalLaneHandle := FLaneManager.RegisterRider(FActiveAvatarAgent);
  FRemoteRiders.SetLaneManager(FLaneManager, FLocalLaneHandle);
  CreateVehicleTraffic;

  SetupLocalParticipants;
  ArrangeLocalRidersAtStart;

  { ── Cinematic camera ── }
  FCinematicCam := TCinematicCamera.Create;
  FCameraWarmup:=TCameraWarmup.Create;
  FCameraWarmup.ScenePrepared:=@CameraScenePrepared;
  FCameraWarmup.ResourcesInvalidated:=@CameraResourcesInvalidated;
  FPrograms.AttachLocal;
  ApplicationProperties.OnGLContextCloseObject.Add(@LocalWarmContextClose);
  FCinematicCam.WarmupReady:=@FCameraWarmup.Ready;
  FCinematicCam.HeadQuery:=@CameraHead;
  FCinematicCam.DetailProvider:=@OfferCameraDetails;
  FLocalCamera:=TLocalRiderCamera.Create;FCameraLocalIndex:=0;
  FCinematicCam.Setup(MainViewport, AvatarTransform, FOfflineAvatar.Path);
  FCinematicCam.Enabled := True;   { start in AUTO (cinematic) mode; C cycles the ring }
  if Assigned(FOsmStreaming) and FOsmStreaming.Active then
    FCinematicCam.GroundQuery :=
      {$ifdef FPC}@{$endif} FOsmStreaming.GroundNearYAt;

  { ── Free-fly camera (третий режим в кольце клавиши C) ── }
  FFreeCam := TFreeCameraController.Create;
  FWalkingCam := TWalkingCamera.Create;
  FFreeCam.Camera := MainViewport.Camera;
  if FDreamWorld<>nil then FCinematicCam.GroundQuery:=@FDreamWorld.RidingGroundNearYAt;
  FCameraMode := pcmCinematic;     { стартуем в кинематик-режиме }
  FChaseCamActive := False;
  FChaseDist := 3.0;
  FChaseHeight := 1.3;
  FChaseSide := 0;
  FChaseAimHeight := 0.85;

  { Optional optical softness. Legacy colour/stylization effects remain off;
    B bypasses the complete chain for an immediate before/after comparison. }
  FScreenFX := TScreenFX.Create(MainViewport);
  FScreenFX.VisualStyle:=Settings.GetRideStyle;
  FScreenFX.FogEnabled:=False;
  FScreenFX.SofteningLevel:=Settings.GetGraphicsOption(Ord(goSoftening));

  { Retain the studio's explicit fog setting. It never enables bloom/tone. }
  LoadFogSettings(FogDistM, FogClearM);
  if FogDistM > 0 then
  begin
    FScreenFX.FogRange     := FogDistM;
    FScreenFX.FogClearZone := FogClearM;
    FScreenFX.FogEnabled   := True;
    Logger.Info(Format('[ViewPlay] fog: %.0f m, чистая зона %.0f m (из %s)',
      [FogDistM, FogClearM, FogConfigPath]));
  end;

  { Apply after construction: the old placement ran before FScreenFX existed. }
  if CliFlag('nofx') then FScreenFX.Enabled:=False;

  ApplyShadowSettings;
  UpdateFxButtonColors;   { раскрасить FX-кнопки панели по фактическому состоянию }

  if FRemoteRiders.RideClient<>nil then
    ProfileLogLine('RELAY started, rider_id=' + IntToStr(FRemoteRiders.RideClient.LocalRiderId));

  if Assigned(SliderPower) and HasActiveState then
  begin
    SliderPower.Min := MinPower;
    SliderPower.Max := MaxPower;
    SliderPower.Value := FActiveAvatarAgent.State.AppliedPowerWatts;
    SliderPower.OnChange := {$ifdef FPC}@{$endif} ChangePower;
  end;

  { Если включён dev-режим симуляции — стартуем проигрывание FIT
    только сейчас (после полной инициализации игры), чтобы данные не
    шли пока юзер ещё в меню. См. TGameDeviceService.StartSimPlayback. }
  if Assigned(DeviceService) then
  begin
    if FCurrentFitPath <> '' then Settings.SetSelectedRoutePath(FCurrentFitPath);
    DeviceService.StartSimPlayback;
    { Симулятор стартует на паузе — игрок сам нажимает Play в виджете.
      Также включаем AutoMove чтобы не пришлось жать P отдельно: при
      реальной мощности из FIT-файла авто-движение должно идти.
      Обнуляем начальную мощность: иначе агент стартует с DefaultPower
      (200 Вт из gamephysicscommon) и едет до того как FIT пришлёт
      первый feed. Когда юзер нажмёт Play — FIT перезапишет. }
    if DeviceService.IsSimulationActive then
    begin
      DeviceService.SimRestart;
      DeviceService.SimSetPaused(True);
      { Мощность только из канала датчиков, как у живого тренажёра.
        AutoMove включится, когда FIT пришлёт ватты (sim.play).
        Иначе DefaultPower (200 Вт) трогает аватар до первого пакета. }
      if Assigned(FActivePlayerController) then
        FActivePlayerController.SetDesiredPower(0);
      if HasActiveState then
        FActiveAvatarAgent.State.AppliedPowerWatts := 0;
    end;
  end;

  { In-game плеер для симуляции: создаётся всегда, но виден только
    когда есть активная sim-сессия. }
  FSimHistory:=TSimReplayHistory.Create;
  DeviceService.OnSimSeek:=@RestoreSimCheckpoint;
  FSimLoopSerial:=DeviceService.SimLoopSerial;
  FSimAccountedUntil:=0;
  BuildSimPlayer;
  UpdateAdminPanels;

  { MCP: мир/велосипед/стриминг/камера созданы — публикуем их как
    объекты 'world'/'bike'/'osm'/'camera'. No-op без --mcp-stdio. }
  McpRegisterPlayObjects;
  if Assigned(ThirdPersonNavigation) then begin
    { Camera navigation must never translate/rotate the avatar hierarchy. }
    ThirdPersonNavigation.Input_Forward.Assign(keyNone);
    ThirdPersonNavigation.Input_Backward.Assign(keyNone);
    ThirdPersonNavigation.Input_LeftRotate.Assign(keyNone);
    ThirdPersonNavigation.Input_RightRotate.Assign(keyNone);
    ThirdPersonNavigation.Input_LeftStrafe.Assign(keyNone);
    ThirdPersonNavigation.Input_RightStrafe.Assign(keyNone);
    ThirdPersonNavigation.Input_Crouch.Assign(keyNone);
    ThirdPersonNavigation.Input_Run.Assign(keyNone);
    ThirdPersonNavigation.Input_Jump.Assign(keyNone);
  end;
  ConfigureTravel;
  SceneLifecycleLog('=== TViewPlay.Start END ===');
end;

procedure TViewPlay.Stop;
var
  I: Integer;
begin
  ResetSignalPriority;
  FPrograms.Stop;
  StopGameVideo;
  RideRooms.EndAutomatic;
  FreeAndNil(FRouteReturn);FreeAndNil(FRoadGuidance);
  FRouteExcursion:=False;FCancelWarmup:=False;
  if FFocusMode then SetTrainingFocus(False);
  FExploreHint:=nil;
  if FTouchControls<>nil then FTouchControls.Reset;
  FTouchControls:=nil;
  FFocusPanel:=nil;FFocusButton:=nil;FKeyboard:=nil;
  MotionTrace.Stop;
  if Assigned(DeviceService) then DeviceService.OnSimSeek:=nil;
  ClearSimReplay;
  FreeAndNil(FSimHistory);
  FCameraDragging:=False;
  if Assigned(ThirdPersonNavigation) then ThirdPersonNavigation.MouseLook:=False;
  FreezeDiagWrite('TViewPlay.Stop: BEGIN (clean exit path)');
  SceneLifecycleLog(Format(
    '=== TViewPlay.Stop BEGIN (bike inst=$%p, sceneavatar=$%p) ===',
    [Pointer(FBikeInstance), Pointer(SceneAvatar)]));
  if Assigned(SceneAvatar) then
    SceneLifecycleLog(Format('VIEWPLAY stop: sceneavatar kids=%d',
      [SceneAvatar.Count]));

  { MCP: снимаем объекты 'world'/'bike'/'osm'/'camera' ДО освобождения
    менеджеров ниже — иначе в реестре останутся висячие указатели. }
  McpUnregisterPlayObjects;
  SetShadowTestRiders(0, False);
  ReleaseWorldShadows;

  { Останавливаем симулятор сразу при выходе из активной игры,
    чтобы он не крутился вхолостую в меню. }
  if Assigned(DeviceService) then
    DeviceService.StopSimPlayback;

  { Сбрасываем массив указателей на rider-карты: сами карты owned by
    FreeAtStop и будут освобождены автоматически при уничтожении view,
    но FRiderCards остаётся stale между Stop и следующим Start, что
    вызывает access violation в UpdateRiderList следующего захода. }
  SetLength(FRiderCards, 0);
  FRideMap:=nil;FRiderScroll:=nil;FRiderInner:=nil;FMapPath:=nil;
  FRidePanelHeader:=nil;FRidePanelShow:=nil;
  FMapDistances:=nil;FMapTeleportPending:=False;
  if Assigned(FRemoteRiders) and Assigned(FRemoteRiders.RideClient) then
    FRemoteRiders.RideClient.OnRiderCountChanged := nil;
  { Экземпляры TBikeInstance — plain-class, владельца не имеют: только
    явный Free балансирует KeepExistingBegin rig-узлов (BikeShadowRig) и
    освобождает сам объект. Их FGroup/FScene (owner FreeAtStop) умерли бы
    и без того, но rig-подграф тогда текал по KeepExisting каждый заезд. }
  { Pose managers BEFORE bikes: managers hold a non-owned bike pointer. }
  if FLocalBots<>nil then FLocalBots.OnRosterChanged:=nil;
  FreeAndNil(FBrakeBatteries);
  FreeAndNil(FVehicleTraffic);
  FreeAndNil(FAmbientPeople);
  FreeAndNil(FLocalBots);
  FBotPoseManagers:=nil;FBotBikes:=nil;FBotAgents:=nil;FPreparationPanel:=nil;

  ProfileLogLine('=== Session ending ===');
  WriteSessionProfileToLog;
  FreeAndNil(FProfileLog);

  if Length(FLocalRiders)>0 then begin
    FRemoteRiders:=FPrimaryPublisher;
    for I:=0 to High(FLocalRiders)do begin
      if I>0 then begin
        if RideRooms(I).Info.InviteSession then RideRooms(I).Leave else RideRooms(I).EndAutomatic;
      end;
      FreeAndNil(FLocalRiders[I]);
    end;
    SetLength(FLocalRiders,0);SetLength(FLocalCameraAgents,0);
    FPoseManager:=nil;FBikeInstance:=nil;FBLEHud:=nil;
  end else begin
    RideHistory.Finish;
    if FWorkoutHud<>nil then FWorkoutHud.ReleaseTrainer;
    WorkoutPlayer.Stop;SensorLog.Close;
    FreeAndNil(FPoseManager);FreeAndNil(FBikeInstance);FreeAndNil(FBLEHud);
  end;
  FreeAndNil(FWorkoutGates);
  if GameSound<>nil then GameSound.StopRide;FAudioSampleTimer:=0;
  FRemoteRiders:=nil;
  if FPrimaryPublisher<>nil then FPrimaryPublisher.StopRelay;
  FreeAndNil(FPrimaryPublisher);ClearGroundRiderShadow;
  FreeAndNil(FCamera);
  FreeAndNil(FTerrainPBR);
  FreeAndNil(FLaneManager);
  FreeAndNil(FCinematicCam);
  FreeAndNil(FCameraWarmup);
  ApplicationProperties.OnGLContextCloseObject.Remove(@LocalWarmContextClose);
  FPrograms.DetachLocal;
  FreeAndNil(FLocalCamera);
  FreeAndNil(FFreeCam);
  FreeAndNil(FWalkingCam);
  SetAnimePortraits(False);
  FreeAndNil(FScreenFX);
  { Free terrain preloaded processors }
  if Length(FTerrainProcessors) > 0 then
  begin
    for I := 0 to High(FTerrainProcessors) do
      FTerrainProcessors[I].Free;
    SetLength(FTerrainProcessors, 0);
    SetLength(FTerrainTexSets, 0);
  end;
  FreeAndNil(FTerrainTextureFolders);
  FreeAndNil(FLoopbackSession);
  FOfflineController := nil;
  { Поля агентов обнуляем ЯВНО: сами объекты умрут с FreeAtStop (owner)
    ниже в inherited Stop. Иначе на следующем Start висячий FOfflineAvatar
    проходил проверку Assigned() и звал SetWheelProbeHalfSpan на мёртвом
    объекте — EAccessViolation (gamephysicsbase.pas:604) ровно во втором
    заезде, дальше исключение летело в пост-сетап байка (а до фикса — в
    легаси-фолбэк со вторым велосипедом). }
  FOfflineAvatar := nil;
  FActiveAvatarAgent := nil;
  FActivePlayerController := nil;
  FreeAndNil(FOfflineWorld);
  FreeAndNil(Enemies);

  { Стриминговую карту освобождаем ДО inherited: inherited уничтожает
    MainViewport, а сессия владеет картой сама (Owner=nil) и должна
    быть снята с Viewport.Items раньше, чем вьюпорт исчезнет.
    ВАЖНО: освобождать ПОСЛЕ FLoopbackSession / FOfflineWorld — их
    агенты держат указатель TPhysicsState.GroundQuery на метод
    FOsmStreaming.GroundNearYAt; агенты должны умереть первыми, иначе
    указатель повиснет. }
  FreeAndNil(FOsmStreaming);
  FreeAndNil(FDreamVisual);FreeAndNil(FDreamWorld);

  inherited;
  { Dream World creates this optional design component at runtime. Its
    FreeAtStop owner has gone; do not reuse the pointer on the next Start. }
  SceneLevel:=nil;
  FFpsBgRect := nil;
  FBotPanel := nil;
  FFxPanel := nil;
  FSceneQualityPanel:=nil;
  FFxBtnVideo := nil;
  FSimPanel := nil;
  FMenuButton := nil;
  FAssistantButton := nil;
  FWorkoutHud := nil;
  FRideMetricsHud:=nil;
  LabelSpeed:=nil; LabelPower:=nil; LabelCorr:=nil;
  LabelCadence:=nil; LabelHeart:=nil; LabelSlope:=nil;
  LabelTransmission:=nil;
  LabelWork:=nil; LabelWorkTSS:=nil;
  SceneLifecycleLog('=== TViewPlay.Stop END ===');
  SetDaylightHour(12);
  FreezeDiagWrite('TViewPlay.Stop: END (clean exit completed)');
end;

procedure TViewPlay.ConnectRideRoom;
var WorldId:string;I:TRideRoomInfo;
begin
  if FPrimaryPublisher=nil then Exit;
  if not ClientCanUseOnlineServices(False) then Exit;
  WorldId:='';if FDreamWorld<>nil then WorldId:=FDreamWorld.Id;
  if(WorldId='')and(FTravelMode=travelBicycle)and not Settings.GetSimulationEnabled then begin
    if Assigned(DeviceService)then RideRooms.AutoJoin(FCurrentFitPath,
      DeviceService.HasControlDevice or((DeviceService.ActivitySourceFlags and ActivitySourceSmartTrainer)<>0));
  end else RideRooms.EndAutomatic;
  if not RideRooms.MatchesRide(FCurrentFitPath,WorldId)then begin
    if(FPrimaryPublisher.RideClient<>nil)and FPrimaryPublisher.RideClient.PrivateRoom then
      FPrimaryPublisher.StopRelay;
    Exit;
  end;
  I:=RideRooms.Info;
  if(FPrimaryPublisher.RideClient<>nil)and FPrimaryPublisher.RideClient.PrivateRoom and
    (FPrimaryPublisher.RideClient.ServerUrl=I.RelayUrl)and
    (FPrimaryPublisher.RideClient.LocalRiderId=I.RiderId)then begin
    RideRooms.RelayError:=FPrimaryPublisher.RideClient.LastError;Exit;
  end;
  RideRooms.RelayError:='';
  FPrimaryPublisher.StartRelay(I.RelayUrl,BikeJsonFileName,BikeJsonFileName2,True,I.RiderId,EffectiveRiderProfile.Nickname,I.SessionToken,FBikeInstance);
  if FActiveAvatarAgent<>nil then FPrimaryPublisher.LocalDistance:=FActiveAvatarAgent.State.CumulativeDistance;
  FPrimaryPublisher.RideClient.OnRiderCountChanged:=@RiderCountChanged;
end;

function TViewPlay.TrafficDiagnosticsSnapshot:TLaneReplayState;
begin
  if FLaneManager<>nil then Result:=FLaneManager.CaptureReplay else Result:=nil;
end;

function TViewPlay.RoomDiagnostics:TJSONObject;
var I:TRideRoomInfo;Rows:TRiderBroadcastArray;A,Locals:TJSONArray;N:Integer;
  R:TLocalRiderRuntime;O:TJSONObject;J:TSensorLog;
begin
  RideRooms.Update;I:=RideRooms.Info;
  Result:=TJSONObject.Create(['active',RideRooms.Active,'busy',RideRooms.Busy,
    'error',RideRooms.ErrorText,'code',I.Code,'kind',I.Kind,'world_id',I.WorldId,
    'content_hash',I.ContentHash,'start_slot',I.StartSlot,'account',I.RiderId]);
  Result.Add('relay_error',RideRooms.RelayError);
  if FVehicleTraffic<>nil then Result.Add('motor_traffic',FVehicleTraffic.Diagnostics);
  if not SessionAlive then Exit;
  Result.Add('camera_local_index',FCameraLocalIndex);
  Result.Add('camera_group',Assigned(FLocalCamera)and FLocalCamera.GroupShot);
  Locals:=TJSONArray.Create;Result.Add('local_participants',Locals);
  for N:=0 to High(FLocalRiders)do begin
    R:=FLocalRiders[N];if(R=nil)or(R.Agent=nil)or(R.Hud=nil)then Continue;
    J:=SensorLogForRider(N);
    O:=TJSONObject.Create(['index',N,'key',LocalRider(N).Key,
      'name',LocalRider(N).DisplayName,'guest',not RiderApi(N).IsAuthorized,
      'ended',R.Ended,'distance',R.Agent.State.CumulativeDistance,
      'speed_mps',R.Agent.State.CurrentSpeed,'power',R.Agent.State.AppliedPowerWatts,
      'measured_power',R.Hud.ReadMeasuredPower.Watts,
      'measured_valid',R.Hud.ReadMeasuredPower.Valid,
      'journal_open',J.IsOpen,'recording_enabled',J.RecordingEnabled,
      'journal_elapsed',J.JournalElapsed,'workout_state',Ord(R.Workout.State),
      'workout_elapsed',R.Workout.Elapsed]);
    O.Add('position',TJSONArray.Create([R.Agent.State.WorldPosition.X,
      R.Agent.State.WorldPosition.Y,R.Agent.State.WorldPosition.Z]));
    Locals.Add(O);
  end;
  if FActiveAvatarAgent<>nil then begin
    Result.Add('distance',FActiveAvatarAgent.State.CumulativeDistance);
    Result.Add('position',TJSONArray.Create([FActiveAvatarAgent.State.WorldPosition.X,
      FActiveAvatarAgent.State.WorldPosition.Y,FActiveAvatarAgent.State.WorldPosition.Z]));
  end;
  if FRemoteRiders=nil then Exit;
  Result.Add('visual_count',FRemoteRiders.RemoteVisualCount);
  Result.Add('relay',FRemoteRiders.RideClient<>nil);
  if FRemoteRiders.RideClient<>nil then begin
    Rows:=FRemoteRiders.RideClient.GetAllRemoteRiders;A:=TJSONArray.Create;Result.Add('peers',A);
    for N:=0 to High(Rows)do A.Add(Rows[N].RiderId);
  end;
end;

procedure TViewPlay.ArrangeLocalRidersAtStart;
var I,H: Integer; A: TPhysicalAgent;WorldId:string;Slot:Integer;
begin
  if (FLaneManager=nil) or (FActiveAvatarAgent=nil) then Exit;
  WorldId:='';if FDreamWorld<>nil then WorldId:=FDreamWorld.Id;
  if not FRoomStartApplied and RideRooms.MatchesRide(FCurrentFitPath,WorldId)and
    (FActiveAvatarAgent.Path.PointCount>1)then begin
    FRoomStartApplied:=True;Slot:=RideRooms.Info.StartSlot;
    PlaceTrafficStartSlot(FLaneManager,FActiveAvatarAgent,Slot);
    if FPrimaryPublisher<>nil then FPrimaryPublisher.LocalDistance:=FActiveAvatarAgent.State.CumulativeDistance;
  end;
  H:=RegisterTrafficAgent(FLaneManager,FActiveAvatarAgent);
  FLaneManager.InvalidateRiderPose(H);
  PlaceTrafficAgent(FLaneManager,FActiveAvatarAgent);
  for I:=1 to High(FLocalRiders)do begin
    A:=FLocalRiders[I].Agent;
    FActiveAvatarAgent.Path.CopyTo(A.Path);ApplyGroundQueryToAgent(A);
    A.InitializeAtStart;
    if RideRooms(I).MatchesRide(FCurrentFitPath,WorldId)then Slot:=RideRooms(I).Info.StartSlot
    else Slot:=I;
    PlaceTrafficStartSlot(FLaneManager,A,Slot);
  end;
  if FLocalBots<>nil then begin
    FLocalBots.ResetOnRoute(FLaneManager,FActiveAvatarAgent);
    if Assigned(FOsmStreaming)and Assigned(FOsmStreaming.Session)and Assigned(FOsmStreaming.Session.Map)then
      FLocalBots.SetCrossings(FOsmStreaming.Session.Map.BotCrossings);
  end;
  if FAmbientPeople<>nil then FAmbientPeople.ResetOnRoute(FLaneManager,FActiveAvatarAgent);
end;

procedure TViewPlay.CreateLocalBotCompany;
begin
  FLocalBots:=TLocalBots.Create(FreeAtStop,MainViewport,SceneLevel,FOfflineWorld,
    FOfflineAvatar,EffectiveRiderProfile.FtpW,Cardinal(GetTickCount64));
  FLocalBots.OnReady:=@LocalBotPrepared;FLocalBots.OnRosterChanged:=@RiderCountChanged;
  FBotBikes:=FLocalBots.Bikes;FBotAgents:=FLocalBots.Agents;FBotPoseManagers:=FLocalBots.Poses;
  FLocalBots.SetRenderEnabled(FPerfRiders);FLocalBots.SetAnimationEnabled(FPerfAnim);
  FAmbientPeople:=TAmbientPeople.Create(FreeAtStop,MainViewport,SceneLevel,
    FOfflineAvatar,FLocalBots,Cardinal(GetTickCount64));
  FAmbientPeople.FlagGeoQuery:=@PeopleFlagGeo;
  FAmbientPeople.OnReady:=@AmbientCharacterPrepared;FAmbientPeople.RoadQuery:=@NearbyPeopleRoads;
  FAmbientPeople.SetVergeSurface(@SpectatorVergeSurface,@NearbyVergeObjects);
  if FOsmStreaming<>nil then FAmbientPeople.FootwaySurface:=@FootwaySurface;
  FPreparationPanel:=TRidePreparationPanel.Create(FreeAtStop);
  InsertFront(FPreparationPanel);
end;

procedure TViewPlay.CreateVehicleTraffic;
begin
  { Motor actors borrow the lane manager. Start them only after it exists,
    and never load the vehicle catalogue in a pedestrian/cycling Dream World. }
  FreeAndNil(FVehicleTraffic);
  if (FLaneManager=nil)or(FDreamWorld<>nil)then Exit;
  FVehicleTraffic:=TVehicleTraffic.Create(FreeAtStop,MainViewport,FLaneManager);
  FVehicleTraffic.RoadQuery:=@NearbyPeopleRoads;FVehicleTraffic.ParkedQuery:=@NearbyParkedVehicles;
  FVehicleTraffic.GroundQuery:=@VehicleGround;
  if (FOsmStreaming<>nil)and FOsmStreaming.Active then FVehicleTraffic.WheelSurface:=FOsmStreaming.WheelSurface;
end;

procedure TViewPlay.LocalBotPrepared(Bike:TBikeInstance;Agent:TPhysicalAgent);
begin
  ApplyGroundQueryToAgent(Agent);
  ApplyWorldSunToBikeShadow(Bike);
  Bike.ShadowMode:=bsmNone;Bike.ShowShadow:=FPerfShadows;
end;

procedure TViewPlay.AmbientCharacterPrepared(Character:TCharacterInstance;Agent:TPhysicalAgent);
var Sun:TVector3;
begin
  ApplyGroundQueryToAgent(Agent);
  if CurrentSun(Sun)then begin
    Character.SetWorldSunDirection(Sun);
    if FAmbientPeople<>nil then FAmbientPeople.SetSun(Sun);
  end;
end;

function TViewPlay.RidePreparationHeld:Boolean;
begin
  Result:=FOsmPrepHold or (LocalBotsParticipate and(FLocalBots<>nil)and not FLocalBots.Ready)
    or ((FAmbientPeople<>nil)and not FAmbientPeople.Ready)or not LocalRiderResourcesReady
    or not FPrograms.Ready;
end;

function TViewPlay.LocalBotsParticipate:Boolean;
begin
  Result:=not FFreeExplore or FRouteExcursion;
end;

procedure TViewPlay.LocalWarmContextClose(Sender:TObject);
begin
  FPrograms.ContextClosed;
  FVisualValid:=False;
end;

procedure TViewPlay.InvalidateRiderPrograms(const Reason:string);
begin
  FPrograms.InvalidateLocal(Reason);
end;

procedure TViewPlay.SetBikeGpuAnimation(const Enabled:Boolean);
begin
  if (FBikeInstance=nil) or (FBikeInstance.GpuAnim=Enabled) then Exit;
  InvalidateRiderPrograms('change rider skinning');
  FBikeInstance.GpuAnim:=Enabled;
end;

procedure TViewPlay.InvalidateShaderLibrary(const Reason:string);
begin
  FPrograms.Invalidate(Reason);
end;

procedure TViewPlay.Pause;
begin
  SetAnimePortraits(False);
  FPrograms.Pause;
  inherited;
end;

procedure TViewPlay.Resume;
begin
  inherited;
  FVisualValid:=False;
  FPrograms.Resume;
end;

function TViewPlay.LocalRiderResourcesReady:Boolean;
begin
  Result:=FPrograms.LocalReady(Length(FLocalRiders));
end;

procedure TViewPlay.SpawnBotOffline(APower: Single);
begin
  { Legacy — kept for backward compat, now routes to server }
  OnBotAddClick(nil);
end;

procedure TViewPlay.OnBotAddClick(Sender: TObject);
var
  Power, RiderId: Integer;
begin
  if not Assigned(FRemoteRiders) then Exit;
  if not Assigned(FRemoteRiders.RideClient) then Exit;

  Power := 120 + Random(160);
  RiderId := FRemoteRiders.RideClient.CreateBot('Bot', Power);
  Logger.Info('[ViewPlay] ' + Format(
    'Bot create requested (power=%d) → rider_id=%d', [Power, RiderId]));
end;

procedure TViewPlay.OnBotRemoveClick(Sender: TObject);
begin
  if not Assigned(FRemoteRiders) then Exit;
  if not Assigned(FRemoteRiders.RideClient) then Exit;

  FRemoteRiders.RideClient.RemoveAllBots;
  Logger.Info('[ViewPlay] ' + 'Bot remove_all requested');
end;

procedure TViewPlay.ShowCameraChoice;
var Waiting:Integer;
begin
  if (FSceneQualityPanel=nil) or (FCinematicCam=nil) or not FSceneQualityPanel.Expanded then Exit;
  if not FCinematicCam.Enabled then begin FSceneQualityPanel.IndicateShot(-1,-1,-1,FCinematicCam.AutoSwitch,FPerfRiders);Exit end;
  case FCinematicCam.WaitingDetail of
    dkFan:Waiting:=Ord(cmSpectator);
    dkDog:Waiting:=Ord(cmDog);
    else Waiting:=-1;
  end;
  FSceneQualityPanel.IndicateShot(Ord(FCinematicCam.Mode),FCinematicCam.PendingMode,Waiting,
    FCinematicCam.AutoSwitch,FPerfRiders);
end;

procedure TViewPlay.ToggleCameraAuto(Sender:TObject);
begin
  if (FCinematicCam=nil) or (FTravelMode<>travelBicycle) then Exit;
  FCinematicCam.AutoSwitch:=not FCinematicCam.AutoSwitch;
  ShowCameraChoice;
end;

procedure TViewPlay.ChooseCameraShot(Sender:TObject);
var Mode:TCameraMode;
begin
  if not (Sender is TQualityTile) or (FCinematicCam=nil) or (FTravelMode<>travelBicycle) then Exit;
  Mode:=TCameraMode(TQualityTile(Sender).Tag);
  if (FCameraMode<>pcmCinematic) or FChaseCamActive or FSimCameraReplaying then
    SetCameraMode(pcmCinematic);
  if FLocalCamera<>nil then FLocalCamera.BeginManualShot(FCinematicCam,FLocalCameraAgents);
  FCinematicCam.ChooseShot(Mode);
  ShowCameraChoice;
  { Stay on the page if a requested subject has yet to appear. The same
    button explicitly cancels that request. }
  if (FCinematicCam.WaitingDetail=dkNone) or (FCinematicCam.PendingMode=Ord(Mode)) then
    FSceneQualityPanel.Dismiss;
end;

procedure TViewPlay.SceneQualityLayout(Sender:TObject);
begin FAdminLayoutValid:=False;UpdateAdminPanels end;

procedure TViewPlay.SceneQualityChanged(Element:TSceneElement;Quality:Integer);
const Layers:array[TSceneElement]of TWorldRenderLayer=
  (wrlGround,wrlBuildings,wrlOther,wrlTrees,wrlGrass,wrlOther,wrlVehicles);
begin
  if Element=seRiders then begin
    SetRenderComplexity(rdRider,Max(0,Quality-1));SetPerfRiders(Quality>0);
  end else begin
    SetWorldLayerQuality(Layers[Element],Quality);
    case Element of
      seGround:SetRenderComplexity(rdWorld,Settings.GetGraphicsOption(Ord(goWorldComplexity)));
      seTrees:if ProceduralVegetationActive and (Quality>0) then TreeRenderComplexity:=Quality-1;
    end;
    { Dream Worlds may also include hand-shaped trees and ground cover
      in their static model batches. The streaming renderer handles the
      procedural vegetation independently. }
    if (FDreamVisual<>nil) or not (Layers[Element] in [wrlTrees,wrlGrass]) then begin
      if Assigned(FOsmStreaming)and(FOsmStreaming.Session<>nil)then
        FOsmStreaming.Session.Map.RefreshRenderVisibility
      else if FDreamVisual<>nil then FDreamVisual.RefreshRenderVisibility
      else if SceneLevel<>nil then ApplyMountedVisibility(SceneLevel);
    end;
    if (Layers[Element]=wrlVehicles)and(FVehicleTraffic<>nil)then
      FVehicleTraffic.RefreshRenderQuality;
  end;
  { All shader families are prepared at start. A quality change only updates
    uniforms, existing geometry budgets and numeric visibility distances. }
  TOsmImpostorViewport(MainViewport).Invalidate;
  UpdateFxButtonColors;
end;

procedure TViewPlay.OnFxToggleClick(Sender: TObject);
var Style:TRideVisualStyle;
begin
  if Sender = FFxBtnAnim then
    SetPerfAnim(not FPerfAnim)
  else if Sender = FFxBtnShad then
    SetPerfShadows(not FPerfShadows)
  else if Sender = FFxBtnOcclusion then
    SetOcclusionCulling(not MainViewport.OcclusionCulling)
  else if Sender = FFxBtnTrees then
    Settings.SetProceduralTrees(not ProceduralVegetationActive)
  else if ((Sender=FFxBtnTrip) or (Sender=FFxBtnAnime)) and Assigned(FScreenFX) then begin
    if Sender=FFxBtnAnime then Style:=rvsAnime else Style:=rvsFantasy;
    if FScreenFX.Enabled and (FScreenFX.VisualStyle=Style) then Style:=rvsNatural;
    FScreenFX.VisualStyle:=Style;
    FScreenFX.Enabled:=True;
    Settings.SetRideStyle(Style);
  end
  else if Sender=FFxBtnTime then begin
    FDayPhase:=(FDayPhase+1) mod Length(RideHours);Settings.SetRideDayPhase(FDayPhase);
    FClockFrom:=DaylightHour;FClockTo:=RideHours[FDayPhase];
    if FClockTo-FClockFrom < -12 then FClockTo:=FClockTo+24
    else if FClockTo-FClockFrom > 12 then FClockTo:=FClockTo-24;
    FClockStart:=GetTickCount64;
  end
  else if Sender = FFxBtnTreeSeason then
    Settings.SetTreeSeason((Round(ProceduralVegetationSeason * 4) + 1) mod 4 * 0.25)
  else if Sender = FFxBtnWorldShad then
    SetAtlasWorldShadows(not FAtlasWorldShadows)
  else if Sender = FFxBtnPath then
  begin
    { FIT path spheres: red raw + green snapped on streaming map. }
    if Assigned(FOsmStreaming) and FOsmStreaming.Active then
      FOsmStreaming.SetFitPointOverlays(not FOsmStreaming.FitPointOverlaysOn)
    else
      Logger.Info('[ViewPlay] Path spheres: no active streaming map');
  end
  else if Assigned(FScreenFX) then
  begin
    if Sender = FFxBtnFog then
      FScreenFX.FogEnabled := not FScreenFX.FogEnabled
    else if Sender = FFxBtnBloom then
      FScreenFX.BloomEnabled := not FScreenFX.BloomEnabled
    else if Sender = FFxBtnTone then
      FScreenFX.ToneEnabled := not FScreenFX.ToneEnabled
    else if Sender = FFxBtnPoster then
      FScreenFX.PosterizeEnabled := not FScreenFX.PosterizeEnabled
    else if Sender = FFxBtnKuwa then
      FScreenFX.KuwaharaEnabled := not FScreenFX.KuwaharaEnabled
    else if Sender = FFxBtnHatch then
      FScreenFX.HatchEnabled := not FScreenFX.HatchEnabled;
  end;
  UpdateFxButtonColors;
end;

procedure TViewPlay.UpdateFxButtonColors;
  procedure Paint(Btn:TQualityTile;IsOn:Boolean);
  begin
    if IsOn then Btn.ToolState(True,'On') else Btn.ToolState(False,'Off');
  end;
begin
  if FSceneQualityPanel=nil then Exit;
  begin
    if WorldLayerVisible(wrlGround)then FSceneQualityPanel.SetLevel(seGround,GetRenderComplexity(rdWorld)+1)
    else FSceneQualityPanel.SetLevel(seGround,0);
    FSceneQualityPanel.SetLevel(seBuildings,WorldLayerQuality(wrlBuildings));
    FSceneQualityPanel.SetLevel(seOther,WorldLayerQuality(wrlOther));
    if WorldLayerVisible(wrlTrees)then FSceneQualityPanel.SetLevel(seTrees,TreeRenderComplexity+1)
    else FSceneQualityPanel.SetLevel(seTrees,0);
    if WorldLayerVisible(wrlGrass)then FSceneQualityPanel.SetLevel(seGrass,GrassRenderComplexity+1)
    else FSceneQualityPanel.SetLevel(seGrass,0);
    if FPerfRiders then FSceneQualityPanel.SetLevel(seRiders,GetRenderComplexity(rdRider)+1)
    else FSceneQualityPanel.SetLevel(seRiders,0);
    FSceneQualityPanel.SetLevel(seCars,WorldLayerQuality(wrlVehicles));
  end;
  if Assigned(FScreenFX) then
  begin
    Paint(FFxBtnTrip,   FScreenFX.Enabled and FScreenFX.TripEnabled);
    Paint(FFxBtnAnime,  FScreenFX.Enabled and (FScreenFX.VisualStyle=rvsAnime));
    Paint(FFxBtnFog,    FScreenFX.FogEnabled);
    Paint(FFxBtnBloom,  FScreenFX.BloomEnabled);
    Paint(FFxBtnTone,   FScreenFX.ToneEnabled);
    Paint(FFxBtnPoster, FScreenFX.PosterizeEnabled);
    Paint(FFxBtnKuwa,   FScreenFX.KuwaharaEnabled);
    Paint(FFxBtnHatch,  FScreenFX.HatchEnabled);
  end;
  { perf-кнопки — всегда, не зависят от FScreenFX }
  Paint(FFxBtnAnim, FPerfAnim);
  Paint(FFxBtnShad, FPerfShadows);
  Paint(FFxBtnOcclusion, MainViewport.OcclusionCulling);
  Paint(FFxBtnWorldShad, FAtlasWorldShadows);
  if ProceduralVegetationActive then FFxBtnTrees.ToolState(True,'3D')
  else FFxBtnTrees.ToolState(True,'Textured');
  case FDayPhase of
    0:FFxBtnTime.ToolState(True,'Noon 12:00');
    1:FFxBtnTime.ToolState(True,'Afternoon 16:30');
    2:FFxBtnTime.ToolState(True,'Sunset 18:00');
    3:FFxBtnTime.ToolState(True,'Dusk 19:30');
    4:FFxBtnTime.ToolState(True,'Night 23:00');
    5:FFxBtnTime.ToolState(True,'Predawn 04:45');
    6:FFxBtnTime.ToolState(True,'Dawn 06:00');
    7:FFxBtnTime.ToolState(True,'Morning 08:00');
  end;
  case Round(ProceduralVegetationSeason*4) mod 4 of
    0:FFxBtnTreeSeason.ToolState(True,'Spring');
    1:FFxBtnTreeSeason.ToolState(True,'Summer');
    2:FFxBtnTreeSeason.ToolState(True,'Autumn');
    3:FFxBtnTreeSeason.ToolState(True,'Winter');
  end;
  Paint(FFxBtnPath,
    Assigned(FOsmStreaming) and FOsmStreaming.Active
    and FOsmStreaming.FitPointOverlaysOn);
end;

function TViewPlay.AdminPanelsVisible: Boolean;
begin
  Result := VeloSite.IsAuthorized and VeloSite.HasCachedProfile and
    VeloSite.CachedProfile.IsAdmin and not FAdminPanelsHidden and not GameVideoRecording;
end;

procedure TViewPlay.UpdateAdminPanels;
var ShowPanels: Boolean; LayoutHeight,LayoutWidth,SceneHeight,S,MenuTop,HudBottom: Single;
  L:TRideHudLayout;I,PanelRiders:Integer;ListHeight,MapAvailable,HeaderHeight:Single;
begin
  { Start may spend time preparing GL programs before its first Update.
    Hide the ride widgets from the loading screen from the initial layout,
    and restore them when preparation ends even if the window size is unchanged. }
  if FRideMetricsHud<>nil then FRideMetricsHud.Exists:=not (FOsmPrepHold or FFocusMode);
  for I:=1 to High(FLocalRiders)do
    if(FLocalRiders[I]<>nil)and(FLocalRiders[I].Metrics<>nil)then
      FLocalRiders[I].Metrics.Exists:=not(FOsmPrepHold or FFocusMode);
  if FAssistantButton<>nil then FAssistantButton.Exists:=not FOsmPrepHold;
  if FFocusButton<>nil then FFocusButton.Exists:=not FOsmPrepHold and (FTravelMode=travelBicycle);
  if FSceneQualityPanel<>nil then FSceneQualityPanel.Exists:=not(FOsmPrepHold or FFocusMode or GameVideoRecording);
  UpdateRiderListVisibility;
  ShowPanels := AdminPanelsVisible and not FFocusMode and not FOsmPrepHold and
    (FSceneQualityPanel<>nil)and FSceneQualityPanel.Expanded;
  if FFxBtnVideo<>nil then FFxBtnVideo.Enabled:=not GameVideoBusy and not RidePreparationHeld;
  LayoutHeight := 0;LayoutWidth:=0;HudBottom:=0;
  if Container <> nil then begin
    LayoutHeight := Container.UnscaledHeight;LayoutWidth:=Container.UnscaledWidth;
  end;
  if FCinematicCam<>nil then begin
    FCinematicCam.SmallScreen:=RideSmallScreen(LayoutWidth,LayoutHeight);
    { Keep the world below the fixed metrics panels, including multiple
      local riders and power-meter comparison rows. Refresh even when the
      outer layout did not change (e.g. focus mode or a device footer). }
    if(FRideMetricsHud<>nil)and FRideMetricsHud.Exists then
      HudBottom:=FRideMetricsHud.GridBottom;
    for I:=1 to High(FLocalRiders)do
      if(FLocalRiders[I]<>nil)and(FLocalRiders[I].Metrics<>nil)and
        FLocalRiders[I].Metrics.Exists then
        HudBottom:=Math.Max(HudBottom,FLocalRiders[I].Metrics.GridBottom);
    if LayoutHeight>0 then
      FCinematicCam.ForwardHudBottom:=HudBottom/LayoutHeight;
  end;
  { The workout and replay controls share the bottom of the window. Their
    visibility can change without a resize, including on the first ride frame. }
  SceneHeight:=LayoutHeight;
  if (FWorkoutHud<>nil) and FWorkoutHud.Exists then
    SceneHeight:=SceneHeight-FWorkoutHud.EffectiveHeight;
  if (FSimPanel<>nil) and (LayoutWidth>0) and
     (not FAdminLayoutValid or (LayoutWidth<>FAdminLayoutWidth)) then
    LayoutSimPlayer(Math.Max(1.0,Math.Min(600.0,LayoutWidth-24)));
  if (FSimPanel<>nil) and FSimPanel.Exists then
    SceneHeight:=SceneHeight-FSimPanel.Height-12;
  if FTouchControls<>nil then FTouchControls.SetBottomInset(LayoutHeight-SceneHeight);
  if FAdminLayoutValid and (FAdminLayoutShown = ShowPanels) and
     (FAdminSceneHeight=SceneHeight)and(FAdminHudBottom=HudBottom)and
     (FAdminLayoutHeight = LayoutHeight) and(FAdminLayoutWidth=LayoutWidth)and
     (FAdminLayoutScale=UIScale)then Exit;
  FAdminLayoutValid := True;
  FAdminLayoutShown := ShowPanels;
  FAdminLayoutHeight := LayoutHeight;FAdminSceneHeight:=SceneHeight;FAdminHudBottom:=HudBottom;
  FAdminLayoutWidth:=LayoutWidth;FAdminLayoutScale:=UIScale;
  L:=RideHudLayout(LayoutWidth,LayoutHeight,HudBottom,Length(FLocalRiders)>1);
  if ShowPanels then begin
    L.RidersTop:=Math.Max(L.RidersTop,250);
    L.RidersMaxHeight:=Math.Max(RideRiderCardHeight,Math.Min(L.RidersMaxHeight,LayoutHeight-L.RidersTop-12));
  end;
  if FBotPanel <> nil then FBotPanel.Exists := ShowPanels;
  if LabelFps <> nil then LabelFps.Exists := ShowPanels;
  if FFpsBgRect <> nil then FFpsBgRect.Exists := ShowPanels;
  HeaderHeight:=0;
  if FRidePanelHeader<>nil then HeaderHeight:=FRidePanelHeader.Height;
  PanelRiders:=0;if FHasOtherRiders then PanelRiders:=FRiderListCount;
  RidePanelHeights(L,LayoutHeight,HeaderHeight,PanelRiders,ListHeight,MapAvailable);
  if FRidePanelHeader<>nil then FRidePanelHeader.Width:=L.RidersWidth;
  if FRidePanelShow<>nil then begin
    FRidePanelShow.Width:=L.RidersWidth;FRidePanelShow.Height:=L.ButtonHeight;
    FRidePanelShow.FontSize:=12;
    FRidePanelShow.Anchor(hpRight,-L.Margin);FRidePanelShow.Anchor(vpTop,-L.RidersTop);
  end;
  { The list and cached map share the available right-hand column. }
  if FRiderScroll <> nil then
  begin
    FRiderScroll.Width:=L.RidersWidth;
    FRiderScroll.ScrollBarWidth:=4;
    FRiderScroll.Height:=ListHeight;
    if FRiderInner<>nil then begin
      FRiderInner.AutoSizeWidth:=False;FRiderInner.Width:=L.RidersWidth-6;
      FRiderInner.Spacing:=RideRiderCardGap;
    end;
    for I:=0 to High(FRiderCards)do FRiderCards[I].SetCardWidth(L.RidersWidth-10);
  end;
  if FRideMap<>nil then begin
    FRideMap.SetSize(L.RidersWidth,MapAvailable);
  end;
  if VerticalGroup1 <> nil then
  begin
    VerticalGroup1.Translation := Vector2(-L.Margin,-L.RidersTop);
  end;
  S:=1;MenuTop:=L.ButtonsTop;
  if FFocusMode then S:=TrainingFocusScale(UIScale);
  if FSceneQualityPanel<>nil then FSceneQualityPanel.Place(LayoutWidth,SceneHeight,L.Margin,
    MenuTop+3*(L.ButtonHeight+L.ButtonGap),L.ButtonWidth,L.ButtonHeight,HudBottom);
  if FMenuButton <> nil then begin
    FMenuButton.Width:=L.ButtonWidth/S;FMenuButton.Height:=L.ButtonHeight/S;FMenuButton.FontSize:=12/S;
    FMenuButton.Anchor(hpLeft,L.Margin/S);FMenuButton.Anchor(vpTop,-MenuTop/S);
  end;
  if FFocusButton<>nil then begin
    FFocusButton.Width:=L.ButtonWidth/S;FFocusButton.Height:=L.ButtonHeight/S;FFocusButton.FontSize:=12/S;
    FFocusButton.Anchor(hpLeft,L.Margin/S);FFocusButton.Anchor(vpTop,-(MenuTop+2*(L.ButtonHeight+L.ButtonGap))/S);
  end;
  if FAssistantButton<>nil then begin
    FAssistantButton.Width:=L.ButtonWidth/S;FAssistantButton.Height:=L.ButtonHeight/S;FAssistantButton.FontSize:=12/S;
    FAssistantButton.Anchor(hpLeft,L.Margin/S);FAssistantButton.Anchor(vpTop,-(MenuTop+L.ButtonHeight+L.ButtonGap)/S);
  end;
  if FFocusMode and(FMenuButton<>nil)and(FFocusButton<>nil)and(FAssistantButton<>nil)then
    PositionFocusButtons(FocusLayout(EffectiveWidth,EffectiveHeight,UIScale),
      FMenuButton,FAssistantButton,FFocusButton);
  UpdateRiderListVisibility;
end;

procedure TViewPlay.UpdateRiderListVisibility;
begin
  if FRiderScroll <> nil then FRiderScroll.Exists := FHasOtherRiders and
    (FRiderScroll.Height>0) and not (FFocusMode or FOsmPrepHold);
  if FRideMap<>nil then FRideMap.Exists:=(FRideMap.Height>=30) and not (FFocusMode or FOsmPrepHold);
  if VerticalGroup1 <> nil then
    VerticalGroup1.Exists := not (FRidePanelCollapsed or FFocusMode or FOsmPrepHold);
  if FRidePanelShow<>nil then
    FRidePanelShow.Exists:=FRidePanelCollapsed and not (FFocusMode or FOsmPrepHold);
end;

procedure TViewPlay.ShowRidePanel(Sender:TObject);
begin
  FRidePanelCollapsed:=False;
  FAdminLayoutValid:=False;UpdateAdminPanels;UpdateRiderList;UpdateRideMap;
end;

procedure TViewPlay.RidePanelPointer(const Sender:TCastleUserInterface;
  const Event:TInputPressRelease;var Handled:Boolean);
begin
  Handled:=Handled or(Event.EventType in [itMouseButton,itMouseWheel]);
end;

procedure TViewPlay.RidePanelMotion(const Sender:TCastleUserInterface;
  const Event:TInputMotion;var Handled:Boolean);
begin
  Handled:=True;
end;

procedure TViewPlay.MinimizeRidePanel(Sender:TObject);
begin
  FRidePanelCollapsed:=True;
  FAdminLayoutValid:=False;UpdateAdminPanels;
end;

procedure TViewPlay.RiderCountChanged(Sender: TObject);
begin
  { The relay calls this when publishing a changed count, not every frame.
    FRiderCards is a reusable pool and cannot tell how many riders remain. }
  FHasOtherRiders:=(Length(FLocalRiders)>1)or((FLocalBots<>nil)and(FLocalBots.VisibleCount>0));
  if(FRemoteRiders<>nil)and(FRemoteRiders.RideClient<>nil)then
    FHasOtherRiders:=FHasOtherRiders or(FRemoteRiders.RideClient.RemoteRiderCount>0);
  UpdateRiderListVisibility;
  if FHasOtherRiders then UpdateRiderList;
  FAdminLayoutValid:=False;UpdateAdminPanels;
end;

procedure TViewPlay.BeginActivityRecord;
var Title,WorldName:String;I:Integer;
begin
  Title:='';WorldName:='';
  if FDreamWorld<>nil then begin Title:=FDreamWorld.DisplayTitle(UiLanguage);WorldName:=FDreamWorld.Id end
  else if FCurrentFitPath<>'' then
    { Ready GPX files are named after the content hash. Use the same
      localized catalog caption as the card, including a guest's result. }
    Title:=ReadyRoutes.Title(FCurrentFitPath);
  if Title='' then Title:=UiText('Free ride');
  if WorldName<>'' then RememberRideMap(rmkDream,WorldName)
  else if not FPointExplore then RememberRideMap(rmkReal,FCurrentFitPath);
  if Length(FLocalRiders)>0 then begin
    for I:=0 to High(FLocalRiders)do begin
      FLocalRiders[I].Hud.Reset;
      FLocalRiders[I].BeginRide(Title,FCurrentFitPath,WorldName,I>0);
    end;
  end else RideHistory.BeginRide(Title,FCurrentFitPath,WorldName);
  if HasActiveState then RideHistory.RebaseDistance(FActiveAvatarAgent.State.CumulativeDistance);
  if WorkoutPlayer.Plan<>nil then RideHistory.SetWorkout(WorkoutPlayer.Plan.Name,WorkoutPlayer.Plan.Url);
end;

procedure TViewPlay.RestoreActivityRecord;
var O,R:TJSONObject;Seek:TSimSeekEvent;
begin
  if RidePreparationHeld or not HasActiveState or not RideHistory.RestoreNeeded then Exit;
  O:=RideHistory.TakeResume;
  if O=nil then Exit;
  try
    if O.Get('version',0)<>1 then raise Exception.Create('Unsupported saved ride version');
    R:=O.Objects['rider'];RestoreRidePosition(FActiveAvatarAgent,R);
    WorkoutPlayer.RestoreState(O.Objects['workout']);DailyTraining.RestoreState(O.Objects['daily']);
    if DeviceService.IsSimulationActive and(R.Find('sim_position')<>nil)then begin
      Seek:=DeviceService.OnSimSeek;DeviceService.OnSimSeek:=nil;
      try DeviceService.SimSeekSec(R.Get('sim_position',0.0));DeviceService.SimSetPaused(True);
      finally DeviceService.OnSimSeek:=Seek;end;
      FSimAccountedUntil:=R.Get('sim_accounted',R.Get('sim_position',0.0));
    end;
    if FCinematicCam<>nil then FCinematicCam.ResetAtTarget;
    SetTrainingFocus(R.Get('training_focus',False));
    RideHistory.ResumeApplied;
  except on E:Exception do begin
    Logger.Warning('[RideRecovery] '+E.Message);StopMoving;
    O.Free;
    OpenMenu;ViewMenu.FinishRide;
    raise;
  end;
  end;
  O.Free;
end;

procedure TViewPlay.SaveActivityCheckpoint;
var O:TJSONObject;
begin
  if FFreeExplore or FKeyboardPowerActive or RidePreparationHeld or not HasActiveState or not RideHistory.CheckpointDue then Exit;
  O:=CaptureRidePosition(FActiveAvatarAgent);
  O.Add('training_focus',FFocusMode);
  if DeviceService.IsSimulationActive then begin
    O.Add('sim_position',DeviceService.SimPositionSec);O.Add('sim_accounted',FSimAccountedUntil);
  end;
  RideHistory.Checkpoint(O);
end;

procedure TViewPlay.ClickFinishWorkoutRide(Sender:TObject);
begin OpenMenu;ViewMenu.FinishRide;end;

procedure TViewPlay.ClickMenu(Sender: TObject);
begin
  OpenMenu;
end;

procedure TViewPlay.ClickAssistant(Sender: TObject);
begin
  if Container.PendingFrontView <> Self then Exit;
  if FFocusPanel<>nil then FFocusPanel.SyncWindow(False);
  FCameraDragging := False;
  Container.ReleaseCapture(Self);
  Container.ReleaseCapture(ThirdPersonNavigation);
  ShowAssistant(Container);
end;

procedure TViewPlay.OpenMenu;
begin
  if GameVideoRecording then begin StopGameVideo; Exit end;
  if FOsmPrepHold then begin FCancelWarmup:=True;Exit end;
  if Container.PendingFrontView <> Self then Exit;
  if FFocusPanel<>nil then FFocusPanel.SyncWindow(False);
  FCameraDragging := False;
  if FTouchControls<>nil then FTouchControls.Reset;
  Container.ReleaseCapture(Self);
  Container.ReleaseCapture(ThirdPersonNavigation);
  Container.PushView(ViewMenu);
end;

procedure TViewPlay.ClickRecordVideo(Sender: TObject);
begin StartVideoRecording end;

procedure TViewPlay.StartVideoRecording;
begin
  if not HasActiveFpsWorld then
    raise Exception.Create(UiText('Start a ride before recording video.'));
  StartGameVideo;
  UpdateAdminPanels;
  RefreshSimPlayer;
  ApplyGameFpsMode;
end;

procedure TViewPlay.BikeFitChanged;
begin
  ApplyWheelProbeFromBike;
  ApplyBikePhysicsToAgent(FBikeInstance, FOfflineAvatar,True);
  if FActiveAvatarAgent <> FOfflineAvatar then
    ApplyBikePhysicsToAgent(FBikeInstance, FActiveAvatarAgent,True);
  if Assigned(FPoseManager) and Assigned(FBikeInstance) then
    FPoseManager.OverlayKneeAnkle(FBikeInstance.TripoKneeFlare,
      FBikeInstance.TripoAnkleFlex);
end;

function TViewPlay.RideSpeed: Single;
begin
  Result:=0;if HasActiveState then Result:=FActiveAvatarAgent.State.CurrentSpeed;
end;
function TViewPlay.RideCadence: Single;
begin
  Result := 0;
  if Assigned(FBLEHud) then Result := FBLEHud.BLEData.InstantCadence;
end;

procedure TViewPlay.ApplyWheelProbeFromBike;
begin
  if Assigned(FBikeInstance) and Assigned(FActiveAvatarAgent)
     and Assigned(FActiveAvatarAgent.Physics) then
    FActiveAvatarAgent.Physics.SetWheelProbeHalfSpan(FBikeInstance.AxleHalfSpanM,FBikeInstance.WheelRadiusM);
end;

procedure TViewPlay.RideMapLayout(Sender:TObject);
begin FAdminLayoutValid:=False;UpdateAdminPanels end;

function TViewPlay.PeopleFlagGeo(const Position:TVector3;out Lat,Lon:Double):Boolean;
var Geo:TLatLon;
begin
  Result:=(FDreamWorld=nil) and (FOsmStreaming<>nil) and FOsmStreaming.Active and (FOsmStreaming.Session<>nil);
  if Result then begin Geo:=FOsmStreaming.Session.CameraGeo(Position.X,Position.Z);Lat:=Geo.Lat;Lon:=Geo.Lon end;
end;

function TViewPlay.MapGeo(const P:TVector3):TLatLon;
begin
  if (FOsmStreaming<>nil)and FOsmStreaming.Active and(FOsmStreaming.Session<>nil) then
    Result:=FOsmStreaming.Session.CameraGeo(P.X,P.Z)
  else Result:=TLatLon.Make(P.Z/111195.080233533,-P.X/111195.080233533);
end;

procedure TViewPlay.RideMapTeleport(Sender:TObject);
begin
  if not FFreeExplore or not HasActiveState or RidePreparationHeld or
    (FRideMap=nil)or not FRideMap.Canvas.Map.HasTarget or(FOsmStreaming=nil)or
    not FOsmStreaming.Active then Exit;
  FMapTeleportDistance:=FActiveAvatarAgent.State.CumulativeDistance;
  FMapTeleportPending:=True;FExploreStart:=FRideMap.Canvas.Map.Target;
  StopMoving;ConfigureTravel;
  FOsmStreaming.BeginExploreTeleport(FExploreStart);
  FPointExplore:=True;FOsmStreaming.LoadAvatarPath(FActiveAvatarAgent.Path);
  FOsmPrepHold:=True;FOsmPrepHoldLogTick:=0;FOsmPrepGroundSince:=0;
  FOsmPrepRaised:=False;FOsmPrepResumeAutoMove:=False;
  FMapPath:=nil;FMapPathCount:=-1;FRideMap.Canvas.Following:=True;
end;

procedure TViewPlay.UpdateRideMap;
var P:TGamePath;I,N,K,Sex:Integer;A,B,Pos:TVector3;Geo:TLatLon;C:TVector4;
  Snapped,HasGeo:Boolean;Routes,Lines,Points:TJSONArray;R:TJSONObject;
  Station,Ftp:Single;Riders:TRiderBroadcastArray;ListedBike:TBikeInstance;
  Marks:TRideMapMarkers;
  procedure Marker(const V:TVector3;Inst:TBikeInstance;SelfMarker:Boolean);
  var M:Integer;
  begin
    M:=Length(Marks);SetLength(Marks,M+1);RiderBadgeAppearance(Inst,C,Sex);
    Marks[M].Geo:=MapGeo(V);Marks[M].Color:=C;Marks[M].IsSelf:=SelfMarker;
  end;
begin
  if (FRideMap=nil)or not HasActiveState then Exit;
  HasGeo:=(FOsmStreaming<>nil)and FOsmStreaming.Active;
  FRideMap.SetTravel(FFreeExplore,HasGeo);
  P:=FActiveAvatarAgent.Path;N:=P.PointCount;
  Snapped:=HasGeo and FOsmStreaming.SnapReady;
  if(P<>FMapPath)or(N<>FMapPathCount)or(Snapped<>FMapPathSnapped)then begin
    FMapPath:=P;FMapPathCount:=N;FMapPathSnapped:=Snapped;
    SetLength(FMapDistances,N+1);FMapTotal:=0;Routes:=TJSONArray.Create;
    try
      if not FPointExplore and(N>1)then begin
        Points:=TJSONArray.Create;Lines:=TJSONArray.Create;Lines.Add(Points);
        R:=TJSONObject.Create(['id',0,'map_path',Lines,'line_width',3]);
        R.Add('line_color',TJSONArray.Create([0.13,0.73,0.90,1]));Routes.Add(R);
        for I:=0 to N do begin
          A:=P.GetPathPointWorld(I mod N);Geo:=MapGeo(A);
          Points.Add(TJSONArray.Create([Geo.Lon,Geo.Lat]));
          if I>0 then FMapTotal+=Hypot(A.X-B.X,A.Z-B.Z);
          FMapDistances[I]:=FMapTotal;B:=A;
        end;
      end;
      FRideMap.Canvas.Map.SetRoutes(Routes);
    finally Routes.Free end;
  end;
  Marks:=nil;Marker(FActiveAvatarAgent.State.WorldPosition,FBikeInstance,True);
  for I:=1 to High(FLocalRiders)do
    Marker(FLocalRiders[I].Agent.State.WorldPosition,FLocalRiders[I].Bike,True);
  if FBotAgents<>nil then for I:=0 to FBotAgents.Count-1 do
    if TLocalBotAgent(FBotAgents[I]).Visible then
      Marker(TLocalBotAgent(FBotAgents[I]).State.WorldPosition,TBikeInstance(FBotBikes[I]),False);
  if (FRemoteRiders<>nil)and(FRemoteRiders.RideClient<>nil)then begin
    Riders:=FRemoteRiders.RideClient.GetAllRemoteRiders;
    for I:=0 to High(Riders)do
      if FRemoteRiders.HudRider(Riders[I].RiderId,ListedBike,Pos,Ftp)then Marker(Pos,ListedBike,False);
  end;
  FRideMap.Canvas.Map.Markers:=Marks;
  FRideMap.Canvas.Follow(MapGeo(FActiveAvatarAgent.State.WorldPosition));
  Station:=0;
  if(FMapTotal>0)and(N>0)then begin
    K:=EnsureRange(P.Position.Segment,0,N-1);
    Station:=FMapDistances[K]+EnsureRange(P.Position.T,0.0,1.0)*(FMapDistances[K+1]-FMapDistances[K]);
  end;
  if FFreeExplore then
    FRideMap.SetProgress(FActiveAvatarAgent.State.CumulativeDistance,0,0,False)
  else FRideMap.SetProgress(FActiveAvatarAgent.State.CumulativeDistance,FMapTotal,Station,not P.OutAndBack);
end;

procedure TViewPlay.UpdateRiderList;
var
  Riders: TRiderBroadcastArray;
  I, J, Total, SelfIdx, LocalCount: Integer;
  Bot:TLocalBotAgent;
  Card: TRiderCard;
  LocalDist, LocalSpeed, CrankInt, BotGap: Single;
  LocalPower, LocalCadence, LocalHR: Integer;
  LocalName: string;
  TmpCard: TRiderCard;
  SelfY, ScrollH, ContentH, Ftp: Single;
  Color:TVector4;Sex:Integer;ListedBike:TBikeInstance;Pos:TVector3;
begin
  CountRiderWork(rwRiderList);
  if not Assigned(FRiderInner) then Exit;
  Riders:=nil;LocalDist:=0;LocalName:=EffectiveRiderProfile.Nickname;
  if HasActiveState then LocalDist:=FActiveAvatarAgent.State.CumulativeDistance;
  if Assigned(FRemoteRiders)and Assigned(FRemoteRiders.RideClient)then begin
    Riders:=FRemoteRiders.RideClient.GetAllRemoteRiders;
    LocalName:=LocalRider(0).DisplayName;
  end;
  LocalCount:=0;
  if FBotAgents<>nil then for I:=0 to FBotAgents.Count-1 do
    if TLocalBotAgent(FBotAgents[I]).Visible then Inc(LocalCount);
  Total:=Length(Riders)+Max(1,Length(FLocalRiders))+LocalCount;
  if FRiderListCount<>Total then begin
    FRiderListCount:=Total;FAdminLayoutValid:=False;UpdateAdminPanels;
  end;
  if HasActiveState then
  begin
    LocalSpeed := FActiveAvatarAgent.State.CurrentSpeed;
    LocalPower := Round(FActiveAvatarAgent.State.AppliedPowerWatts);
  end else begin
    LocalSpeed := 0; LocalPower := 0;
  end;
  if FBLEHud.BLEDataValid then
  begin
    LocalCadence := FBLEHud.BLEData.InstantCadence;
    LocalHR := FBLEHud.BLEData.HeartRate;
  end else begin
    LocalCadence := 0; LocalHR := 0;
  end;

  { ── Local avatar animation speed from cadence — перенесено в покадровый
    update (там же AnimateFrame): UpdateRiderList gated на RideClient.Started
    и бежит раз в 30 кадров, в соло-заезде аватар без педалирования. ── }

  { ── Remote riders animation speed from cadence ── }
  if FPerfAnim and Assigned(FRemoteRiders)then FRemoteRiders.UpdateRemoteAnimationSpeeds;

  { Create cards on demand }
  while Length(FRiderCards) < Total do
  begin
    Card := TRiderCard.Create(FreeAtStop);
    if FRiderScroll<>nil then Card.SetCardWidth(FRiderScroll.Width-10);
    FRiderInner.InsertFront(Card);
    SetLength(FRiderCards, Length(FRiderCards) + 1);
    FRiderCards[High(FRiderCards)] := Card;
  end;

  { Fill card 0 = self }
  if Length(FLocalRiders)>1 then LocalName:='1. '+LocalRider(0).DisplayName;
  FRiderCards[0].SetData(LocalName, 0, LocalSpeed,
    LocalPower, LocalCadence, LocalHR, True);
  RiderBadgeAppearance(FBikeInstance,Color,Sex);
  FRiderCards[0].SetAppearance(Color,Sex,False,FBLEHud.PowerZone(LocalPower),FBLEHud.PowerZoneCount);
  FRiderCards[0].SetLocalPalette(0);

  { Fill cards 1..N = remote riders (relative distance from self) }
  for I := 0 to High(Riders) do begin
    FRiderCards[I + 1].SetData(Riders[I].Name,
      Riders[I].Distance - LocalDist,
      Riders[I].Speed, Riders[I].Power,
      Riders[I].Cadence, Riders[I].HeartRate, False);
    ListedBike:=nil;Ftp:=0;FRemoteRiders.HudRider(Riders[I].RiderId,ListedBike,Pos,Ftp);
    RiderBadgeAppearance(ListedBike,Color,Sex);
    FRiderCards[I+1].SetAppearance(Color,Sex,False,FBLEHud.PowerZone(Riders[I].Power,Ftp),FBLEHud.PowerZoneCount);
  end;

  J:=Length(Riders)+1;
  for I:=1 to High(FLocalRiders)do begin
    with FLocalRiders[I]do begin
      LocalPower:=Round(Agent.State.AppliedPowerWatts);
      FRiderCards[J].SetData(IntToStr(I+1)+'. '+LocalRider(I).DisplayName,
        Agent.State.CumulativeDistance-LocalDist,Agent.State.CurrentSpeed,
        LocalPower,Hud.BLEData.InstantCadence,Hud.BLEData.HeartRate,False);
      RiderBadgeAppearance(Bike,Color,Sex);
      FRiderCards[J].SetAppearance(Color,Sex,False,Hud.PowerZone(LocalPower),Hud.PowerZoneCount);
      FRiderCards[J].SetLocalPalette(I);
    end;
    Inc(J);
  end;
  if FBotAgents<>nil then for I:=0 to FBotAgents.Count-1 do begin
    Bot:=TLocalBotAgent(FBotAgents[I]);if not Bot.Visible then Continue;
    BotGap:=Bot.State.CumulativeDistance-LocalDist;
    if Bot.Oncoming and(FLocalBots<>nil)then BotGap:=FLocalBots.RouteGap(I);
    FRiderCards[J].SetData(Bot.Name,BotGap,
      Bot.State.CurrentSpeed,Round(Bot.State.AppliedPowerWatts),
      Round(Bot.RequestedCadence),0,False);
    RiderBadgeAppearance(TBikeInstance(FBotBikes[I]),Color,Sex);
    Ftp:=0;if FLocalBots<>nil then Ftp:=FLocalBots.ReferencePower(I);
    FRiderCards[J].SetAppearance(Color,Sex,True,FBLEHud.PowerZone(Bot.State.AppliedPowerWatts,Ftp),FBLEHud.PowerZoneCount);
    Inc(J);
  end;

  { Hide excess }
  for I := Total to High(FRiderCards) do
    FRiderCards[I].Exists := False;
  for I := 0 to Total - 1 do
    FRiderCards[I].Exists := True;

  { Sort by RouteDist descending: ahead (+) on top, self (0) middle, behind (-) bottom }
  for I := 0 to Total - 2 do
    for J := 0 to Total - 2 - I do
      if FRiderCards[J].RouteDist < FRiderCards[J + 1].RouteDist then
      begin
        TmpCard := FRiderCards[J];
        FRiderCards[J] := FRiderCards[J + 1];
        FRiderCards[J + 1] := TmpCard;
      end;

  { Reorder in UI to match sorted order }
  FRiderInner.ClearControls;
  SelfIdx := 0;
  for I := 0 to Total - 1 do
  begin
    FRiderInner.InsertFront(FRiderCards[I]);
    if FRiderCards[I].IsSelf then SelfIdx := I;
  end;

  { Keep the rider centered unless the user is inspecting other riders. }
  if Assigned(FRiderScroll) and FRiderScroll.AutoCenterAllowed then
  begin
    ScrollH := FRiderScroll.Height;
    ContentH := Total * (RideRiderCardHeight + RideRiderCardGap);
    if ContentH > ScrollH then
    begin
      SelfY := SelfIdx * (RideRiderCardHeight + RideRiderCardGap);
      FRiderScroll.Scroll := EnsureRange(SelfY - ScrollH / 2 + RideRiderCardHeight/2, 0, ContentH - ScrollH);
    end else FRiderScroll.Scroll:=0;
  end;
end;

procedure TViewPlay.InitializeAtStart;
begin
  if HasActiveState then begin
    FActiveAvatarAgent.InitializeAtStart;
    PlaceTrafficAgent(FLaneManager,FActiveAvatarAgent);
  end;
end;

procedure TViewPlay.StartMoving;
begin
  if Assigned(FActivePlayerController) then
    FActivePlayerController.SetAutoMove(true);
end;

procedure TViewPlay.StopMoving;
begin
  if Assigned(FActivePlayerController) then
    FActivePlayerController.SetAutoMove(false);
end;

{ ── ESC-пауза / смена маршрута без пересоздания мира ──────────────────── }

function TViewPlay.SessionAlive: Boolean;
begin
  { Сессия жива, если мир уже поднят (Start отработал и Stop ещё не был).
    По байку надёжнее всего: он создаётся в Start и нилится в Stop. }
  Result := Assigned(FBikeInstance);
end;

procedure TViewPlay.PrepareDreamWorld(AWorld:TDreamWorld;AVisual:TDreamWorldVisual);
begin FreeAndNil(FNextDreamVisual);FreeAndNil(FNextDreamWorld);FNextDreamWorld:=AWorld;FNextDreamVisual:=AVisual;FCurrentFitPath:='';FPointExplore:=False;FTravelMode:=Settings.TravelMode;FFreeExplore:=FTravelMode<>travelBicycle;end;
procedure TViewPlay.ResetRideToDream(AWorld:TDreamWorld;AVisual:TDreamWorldVisual);
begin FPointExplore:=False;FTravelMode:=Settings.TravelMode;FFreeExplore:=FTravelMode<>travelBicycle;ResetRideWorld('',AWorld,AVisual);end;
procedure TViewPlay.ResetRideToFit(const AFitPath:String);
begin PrepareRouteTravel;ResetRideWorld(AFitPath,nil,nil);end;
procedure TViewPlay.ResetRideWorld(const AFitPath:String;AWorld:TDreamWorld;AVisual:TDreamWorldVisual);
var
  I: Integer;
  WorldChanged:Boolean;
  procedure DetachGroundQuery(const Agent: TPhysicalAgent);
  begin
    if (Agent = nil) or (Agent.State = nil) then Exit;
    Agent.State.GroundQuery := nil;
    Agent.State.EntryGroundQuery:=nil;
    Agent.State.TraversableGroundQuery:=nil;
    Agent.State.WheelSurface:=Default(TWheelSurface);
    Agent.State.PositionConstraint := nil;
    Agent.State.SlopeQuery := nil;
  end;
begin
  InvalidateShaderLibrary('load next ride');
  ClearSimReplay;
  RideHistory.Finish;
  if SensorLog.IsOpen then SensorLog.Close;
  if Assigned(UploadQueue) then UploadQueue.Scan;
  if FWorkoutHud<>nil then FWorkoutHud.ReleaseTrainer;
  FreeAndNil(FWorkoutGates);
  if GameSound<>nil then GameSound.StopRide;
  FAudioSampleTimer:=0;
  WorkoutPlayer.Stop;
  FMapPath:=nil;FMapPathCount:=-1;FMapTeleportPending:=False;
  if FRideMap<>nil then FRideMap.CancelTarget;
  WorldChanged:=(FDreamWorld<>nil)or(AWorld<>nil);
  McpUnregisterPlayObjects;
  SceneLifecycleLog(Format('=== TViewPlay.ResetRideToFit: %s (world=%s, bike=$%p) ===',
    [AFitPath, BoolToStr(Assigned(FOfflineWorld), True), Pointer(FBikeInstance)]));

  { Движение и мощность — в ноль: райдер стоит на старте нового маршрута,
    пока юзер не нажмёт Play (как в Start). }
  StopMoving;
  ReleaseWorldShadows;
  { Release motor contacts before replacing the world or lane manager. }
  FreeAndNil(FVehicleTraffic);
  if Assigned(FActivePlayerController) then
  begin
    FActivePlayerController.SetAutoMove(True);
    FActivePlayerController.SetDesiredPower(0);
  end;
  if HasActiveState then
    FActiveAvatarAgent.State.AppliedPowerWatts := 0;

  { Стриминговая сессия — ЕДИНСТВЕННОЕ, что разбирается: teardown теперь
    отменяемый (ACancel по цепочке BuildFitBank/GetRegion) — быстро.
    ВАЖНО: агенты держат method-pointers GroundQuery/SlopeQuery на методы
    старого FOsmStreaming — сразу после подъёма новой сессии перепривязать
    (ниже), иначе висячие указатели. }
  { All borrowed callbacks must be detached before the provider is freed,
    including the camera which survives this route reset. }
  if Assigned(FCinematicCam) then FCinematicCam.GroundQuery := nil;
  DetachGroundQuery(FActiveAvatarAgent);
  for I:=1 to High(FLocalRiders)do begin
    FLocalRiders[I].FinishRide;DetachGroundQuery(FLocalRiders[I].Agent);
    if RideRooms(I).Busy then RideRooms(I).Cancel else RideRooms(I).Leave;
  end;
  if Assigned(FBotAgents) then
    for I := 0 to FBotAgents.Count - 1 do
      DetachGroundQuery(TPhysicalAgent(FBotAgents[I]));
  if Assigned(FOsmStreaming) then
    FreeAndNil(FOsmStreaming);

  FreeAndNil(FDreamVisual);FreeAndNil(FDreamWorld);FDreamWorld:=AWorld;FDreamVisual:=AVisual;
  if AWorld<>nil then begin
    if SceneRoadBarrier<>nil then SceneRoadBarrier.Exists:=False;
  end;
  FCurrentFitPath := AFitPath;
  ResolveMapPaths;
  ApplyCustomTerrainScene;   { новая сессия + BeginRouteSnap + холд прогрева }
  ApplyStreamingGroundQuery;

  { Флаги маршрутного конвейера — как в Start: иначе снап/ширины/постановка
    на старт не отработают для нового маршрута. }
  FOsmSnapApplied   := False;
  FOsmWidthsApplied := False;
  FOsmPrepHoldLogTick := 0;
  FOsmPrepResumeAutoMove := False;
  FOsmPrepGroundSince := 0;
  FOsmPrepRaised    := False;
  FOsmPrepDiagUntil := 0;
  FOsmPrepDiagTick  := 0;

  { Путь райдера из новой сессии (сырой FIT; снап подъедет в Update) +
    перепривязка провайдеров высоты + постановка на старт. }
  if Assigned(FActiveAvatarAgent) then
  begin
    LoadAgentPath(FActiveAvatarAgent.Path);
    ApplyGroundQueryToAgent(FActiveAvatarAgent);
    if FActiveAvatarAgent.Path.PointCount >= 2 then
      FActiveAvatarAgent.InitializeAtStart;
  end;

  { Оффлайн-боты: тот же новый путь/высоты, тоже на старт. }
  if Assigned(FBotAgents) then
    for I := 0 to FBotAgents.Count - 1 do
      if Assigned(FBotAgents[I]) then
      begin
        LoadAgentPath(TPhysicalAgent(FBotAgents[I]).Path);
        ApplyGroundQueryToAgent(TPhysicalAgent(FBotAgents[I]));
        if TPhysicalAgent(FBotAgents[I]).Path.PointCount >= 2 then
          TPhysicalAgent(FBotAgents[I]).InitializeAtStart;
      end;

  { Длины пути для lane-менеджера/удалённых райдеров — как в Start/снап-свапе. }
  if WorldChanged then begin
    if FLocalBots<>nil then FLocalBots.ResetOnRoute(nil,FActiveAvatarAgent);
    if FAmbientPeople<>nil then FAmbientPeople.ResetOnRoute(nil,FActiveAvatarAgent);
    FRemoteRiders:=nil;
    for I:=1 to High(FLocalRiders)do FreeAndNil(FLocalRiders[I].Publisher);
    FreeAndNil(FPrimaryPublisher);FreeAndNil(FLaneManager);
    FRemoteRiders:=TRemoteRidersManager.Create(FreeAtStop);
    FPrimaryPublisher:=FRemoteRiders;
    if Length(FLocalRiders)>0 then FLocalRiders[0].Publisher:=FPrimaryPublisher;
    FRemoteRiders.OnProfileLog:=@ProfileLogLine;
    FRemoteRiders.Setup(MainViewport,SceneLevel,AvatarTransform,FActiveAvatarAgent.Path);
    FRemoteRiders.InitPathCumDist;
    ConfigureRemoteLighting(FRemoteRiders);
    FRoomStartApplied:=False;ConnectRideRoom;
    if Assigned(FRemoteRiders.RideClient) then
      FRemoteRiders.RideClient.OnRiderCountChanged := @RiderCountChanged;
    FLaneManager:=TLaneManager.Create;FLaneManager.SetRoad(7.0,FRemoteRiders.PathTotalLength);
    FLocalLaneHandle:=FLaneManager.RegisterRider(FActiveAvatarAgent);
    FRemoteRiders.SetLaneManager(FLaneManager,FLocalLaneHandle);
  end;
  if Assigned(FRemoteRiders) then
  begin
    FRemoteRiders.InitPathCumDist;
    if Assigned(FLaneManager) then
      if FDreamWorld<>nil then FLaneManager.SetRoad(FDreamWorld.Width,FRemoteRiders.PathTotalLength)
      else FLaneManager.SetRoad(8.0, FRemoteRiders.PathTotalLength);
  end;

  CreateVehicleTraffic;
  SyncLocalParticipantPaths;
  ArrangeLocalRidersAtStart;
  if FLocalCamera<>nil then FLocalCamera.Reset;

  { HUD обнуляем; FIT-плеер — с начала и на паузе (как в Start). }
  if Assigned(FBLEHud) then FBLEHud.Reset;
  BeginActivityRecord;
  if Assigned(DeviceService) then
  begin
    if FCurrentFitPath <> '' then Settings.SetSelectedRoutePath(FCurrentFitPath);
    DeviceService.StartSimPlayback;
    if DeviceService.IsSimulationActive then
    begin
      DeviceService.SimRestart;
      DeviceService.SimSetPaused(True);
    end;
  end;

  { Камера — в кинематик-режим по умолчанию (как в Start). }
  FCameraMode := pcmCinematic;
  ApplyCameraMode;

  ProfileLogLine('=== ResetRideToFit: new route armed ===');
  McpRegisterPlayObjects;
  ConfigureTravel;
  SceneLifecycleLog('=== TViewPlay.ResetRideToFit END ===');
end;

procedure TViewPlay.DumpRidePath(const AFileName: String);
var
  SL: TStringList;
  I, BotI: Integer;
  P, C: TVector3;
  PP: TPathPosition;
  GY: Single;
  Sep: String;
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  SL := TStringList.Create;
  try
    SL.Add('{');
    SL.Add(Format('  "fit": "%s",', [StringToJSONString(FCurrentFitPath)], FS));
    if Assigned(FOsmStreaming) and FOsmStreaming.Active then
    begin
      SL.Add(Format('  "origin": [%.8f, %.8f],',
        [FOsmStreaming.Origin.Lat, FOsmStreaming.Origin.Lon], FS));
      if (FOsmStreaming.Session <> nil) and (FOsmStreaming.Session.Map <> nil) then
      begin
        SL.Add(Format('  "snapped_count": %d,',
          [Length(FOsmStreaming.Session.Map.SnappedRoute)], FS));
        { Original FIT-indexed anchors, before building detours insert points.
          Diagnostics must not compare a prepared path index with a FIT index. }
        SL.Add('  "fit_anchors": [');
        for I := 0 to High(FOsmStreaming.Session.Map.SnappedRouteCenters) do
        begin
          P := FOsmStreaming.Session.GeoToLocal(FOsmStreaming.Session.Map.SnappedRouteCenters[I]);
          if I < High(FOsmStreaming.Session.Map.SnappedRouteCenters) then Sep := ',' else Sep := '';
          SL.Add(Format('    [%.3f,%.3f,%.3f]%s', [P.X,P.Y,P.Z,Sep], FS));
        end;
        SL.Add('  ],');
      end;
      if FOsmStreaming.RouteStartGroundY(GY) then
        SL.Add(Format('  "start_ground_y": %.3f,', [GY], FS))
      else
        SL.Add('  "start_ground_y": null,');
    end;
    if HasActiveState then
    begin
      SL.Add(Format('  "rider_pos": [%.3f, %.3f, %.3f],',
        [FActiveAvatarAgent.State.WorldPosition.X,
         FActiveAvatarAgent.State.WorldPosition.Y,
         FActiveAvatarAgent.State.WorldPosition.Z], FS));
      SL.Add(Format('  "cum_dist": %.2f,',
        [FActiveAvatarAgent.State.CumulativeDistance], FS));
      if Assigned(FActiveAvatarAgent.Path) then
      begin
        SL.Add(Format('  "path_count": %d,', [FActiveAvatarAgent.Path.PointCount], FS));
        SL.Add('  "points": [');
        for I := 0 to FActiveAvatarAgent.Path.PointCount - 1 do
        begin
          P := FActiveAvatarAgent.Path.GetPathPointWorld(I);
          PP.Segment := I; PP.T := 0;
          C := FActiveAvatarAgent.Path.RoadCenterAt(PP);
          if I < FActiveAvatarAgent.Path.PointCount - 1 then Sep := ',' else Sep := '';
          SL.Add(Format('    [%.3f,%.3f,%.3f,%.2f,%.3f,%.3f,%.3f]%s',
            [P.X, P.Y, P.Z, FActiveAvatarAgent.Path.PointWidth(I),
             C.X, C.Y, C.Z, Sep], FS));
        end;
        SL.Add('  ],');
      end;
    end;
    if Assigned(FBotAgents) then
      for BotI := 0 to FBotAgents.Count - 1 do
        if Assigned(FBotAgents[BotI]) and Assigned(TPhysicalAgent(FBotAgents[BotI]).Path) then
          SL.Add(Format('  "bot%d_path_count": %d,',
            [BotI, TPhysicalAgent(FBotAgents[BotI]).Path.PointCount], FS));
    SL.Add('  "end": true');
    SL.Add('}');
    SL.SaveToFile(AFileName);
  finally
    SL.Free;
  end;
end;

{ ── perf-тумблеры (MCP perf.set) ─────────────────────────────────────── }

procedure TViewPlay.SetPerfAnim(AOn: Boolean);
var
  I: Integer;
begin
  FPerfAnim := AOn;
  if Assigned(FBikeInstance) then FBikeInstance.AnimationEnabled := AOn;
  if FLocalBots<>nil then FLocalBots.SetAnimationEnabled(AOn);
  if Assigned(FRemoteRiders) then FRemoteRiders.SetAnimationEnabled(AOn);
  UpdateFxButtonColors;   { синхронизация с MCP perf.set }
end;

procedure TViewPlay.SetPerfRiders(AOn: Boolean);
var
  I: Integer;
begin
  FPerfRiders := AOn;
  if Assigned(FCinematicCam) then FCinematicCam.RiderShotsEnabled:=AOn and (FTravelMode=travelBicycle);
  { Exists всего корня BikeParametric (байк+райдер+тени), а не только
    TripoShowRider — иначе скрывался лишь человек, байк продолжал рисоваться. }
  if Assigned(FBikeInstance) then
    FBikeInstance.Group.Exists := AOn and(FTravelMode<>travelFlight);
  for I:=1 to High(FLocalRiders)do
    if(FLocalRiders[I]<>nil)and(FLocalRiders[I].Bike<>nil)then
      FLocalRiders[I].Bike.Group.Exists:=AOn and(FTravelMode<>travelFlight);
  if Assigned(FBotBikes) then
    for I := 0 to FBotBikes.Count - 1 do
      if FBotBikes[I]<>nil then TBikeInstance(FBotBikes[I]).Group.Exists := AOn;
  if FLocalBots<>nil then FLocalBots.SetRenderEnabled(AOn and(not FFreeExplore or FRouteExcursion));
  if FAmbientPeople<>nil then FAmbientPeople.SetRenderEnabled(AOn);
  if Assigned(FRemoteRiders) then
    FRemoteRiders.SetRidersVisible(AOn);
  { Теневая плоскость аватара: при скрытых райдерах пробы не нужны. }
  if Assigned(FActiveAvatarAgent) and Assigned(FActiveAvatarAgent.State) then
    FActiveAvatarAgent.State.ShadowPlaneWanted := AOn and FPerfShadows and not UseSharedRiderShadows;
  UpdateGroundRiderShadow;
  UpdateFxButtonColors;
end;

procedure TViewPlay.SetAtlasWorldShadows(AOn: Boolean);
begin
  if FAtlasWorldShadows = AOn then Exit;
  if AOn and FPerfShadows and UseSharedRiderShadows and FPrograms.Ready and
     not FPrograms.SharedShadowsPrepared then InvalidateShaderLibrary('first world shadow pass');
  FAtlasWorldShadows := AOn;
  { The next complete atlas render publishes the new caster set.
    Disabling world casters leaves rider shadows only; CPU masks stay off. }
  HideGroundRiderShadow;
  UpdateFxButtonColors;
end;

procedure TViewPlay.SetOcclusionCulling(AOn: Boolean; Persist: Boolean);
begin
  MainViewport.OcclusionCulling := AOn;
  if Persist then Settings.SetOcclusionCulling(AOn);
  UpdateFxButtonColors;
end;

procedure TViewPlay.ApplyShadowSettings;
begin
  FVisualValid:=False;
  SetPerfShadows((Settings.GraphicsShadowSize<>0) and not CliFlag('noshadow'));
end;

procedure TViewPlay.SetPerfShadows(AOn: Boolean);
var
  I: Integer;
  BotBike: TBikeInstance;
begin
  { Shared shadows do not change the actors' materials or their shadow
    mode. Reuse the prepared pass on a live toggle. A first activation
    still needs the atlas programs, as do legacy per-bike shadow maps. }
  if (FPerfShadows<>AOn) and FPrograms.Ready and
     (not UseSharedRiderShadows or (AOn and not FPrograms.SharedShadowsPrepared)) then
    InvalidateShaderLibrary('shadow settings');
  FPerfShadows := AOn;
  if Assigned(FBikeInstance) and (FBikeInstance.ShowShadow <> AOn) then
    FBikeInstance.ShowShadow := AOn;
  if Assigned(FBotBikes) then
    for I := 0 to FBotBikes.Count - 1 do
    begin
      BotBike := TBikeInstance(FBotBikes[I]);
      if (BotBike<>nil)and(BotBike.ShowShadow <> AOn) then
        BotBike.ShowShadow := AOn;
    end;
  if Assigned(FRemoteRiders) then
    FRemoteRiders.SetShadowsVisible(AOn);
  if Assigned(FActiveAvatarAgent) and Assigned(FActiveAvatarAgent.State) then
    FActiveAvatarAgent.State.ShadowPlaneWanted := AOn and FPerfRiders and not UseSharedRiderShadows;
  UpdateBotShadowLOD;
  UpdateGroundRiderShadow;
  UpdateFxButtonColors;
end;

procedure TViewPlay.SetPerfTerrain(AOn: Boolean);
begin
  FPerfTerrain := AOn;
  { Hide rendering only. Exists also removes global lights and physics:
    changing the light set forces new shader programs on the remaining riders. }
  if Assigned(FOsmStreaming) and (FOsmStreaming.Session <> nil)
     and (FOsmStreaming.Session.Map <> nil) then
    FOsmStreaming.Session.Map.Visible := AOn
  else if Assigned(SceneLevel) then
    SceneLevel.Visible := AOn;   { дефолтный (нестриминговый) мир }
  UpdateFxButtonColors;
end;

procedure TViewPlay.SetPerfWorldLayer(Layer: TWorldRenderLayer; AOn: Boolean);
begin
  if not SetWorldLayerVisible(Layer, AOn) then Exit;
  if not SessionAlive then Exit;
  if (FDreamVisual<>nil) or (Layer in [wrlBuildings, wrlOther, wrlGround, wrlVehicles]) then
  begin
    if Assigned(FOsmStreaming) and (FOsmStreaming.Session <> nil) then
      FOsmStreaming.Session.Map.RefreshRenderVisibility
    else if FDreamVisual <> nil then
      FDreamVisual.RefreshRenderVisibility
    else if SceneLevel <> nil then
      ApplyMountedVisibility(SceneLevel);
  end;
  { Cached world images must not keep geometry that was just hidden. }
  TOsmImpostorViewport(MainViewport).Invalidate;
  UpdateFxButtonColors;
end;

function TViewPlay.RoutePrepDone: Boolean;
begin
  { «Можно стартовать» для UI/MCP: плоская карта прогрева снята и райдер
    уже на реальной земле. Map.RoutePrepDone (снап-воркер) наступает РАНЬШЕ —
    одного его мало: иначе sim.play / камера стартуют при avatarY=0, а потом
    земля монтируется → скачок ~сотни метров. FOsmPrepHold держится до
    RouteStartGroundY + InitializeAtStart + NotifyRiderPlaced. }
  { Dream worlds skip OSM streaming but still prepare the character and
    scene programs. Apply the same gate as the audio and simulation. }
  Result := not RidePreparationHeld;
end;

function TViewPlay.HasActiveState: Boolean;
begin
  Result := Assigned(FActiveAvatarAgent) and Assigned(FActiveAvatarAgent.State);
end;

procedure TViewPlay.UpdateRideAudio(const Seconds:Single;const Advancing:Boolean);
var Mix:TEnvironmentMix;P:TVector3;Cars:TVehicleAudioFrame;
begin
  if GameSound=nil then Exit;
  if not HasActiveState or RidePreparationHeld then begin GameSound.StopRide;Exit;end;
  FAudioSampleTimer:=FAudioSampleTimer-Seconds;
  if FAudioSampleTimer<=0 then begin
    FAudioSampleTimer:=0.5;Mix:=Default(TEnvironmentMix);
    P:=FActiveAvatarAgent.State.WorldPosition;P.Y:=FActiveAvatarAgent.State.LastGroundY;
    if FDreamWorld<>nil then Mix:=FDreamWorld.EnvironmentSoundsAt(P)
    else if(FOsmStreaming<>nil)and(FOsmStreaming.Session<>nil)and
      (FOsmStreaming.Session.Map<>nil)then Mix:=FOsmStreaming.Session.Map.EnvironmentSoundsAt(P);
    GameSound.SetEnvironment(Mix,FActiveAvatarAgent.State.CurrentSpeed);
  end;
  Cars:=Default(TVehicleAudioFrame);
  if FVehicleTraffic<>nil then FVehicleTraffic.CaptureAudio(Cars);
  P:=FActiveAvatarAgent.State.WorldPosition;
  if(MainViewport<>nil)and(MainViewport.Camera<>nil)then P:=MainViewport.Camera.WorldTranslation;
  GameSound.SetVehicles(Cars,P);
  GameSound.StepRide(FActiveAvatarAgent.State,WorkoutPlayer,Advancing,Container.FrontView<>Self);
end;

procedure SetGameGraphicsBenchmarkActive(Value: Boolean);
begin
  GFpsGraphicsBenchmark := Value;
  if not Value and (ViewPlay <> nil) then
    ViewPlay.FFreezeDiagLastHeartBeat := GetTickCount64;
  ApplyGameFpsMode;
end;

function TViewPlay.CameraScenePrepared(Scene:TCastleScene):Boolean;
begin
  { Already prepared by TRidePreparation even if the battery is empty. }
  if FPrograms.Ready and (Scene=FBrakeBatteries) then Exit(True);
  { Streaming tiles use the production material catalogue sealed by
    TRidePreparation. The map pins both camera corridors and checks their
    publication in PrepareFutureCamera. Warming every mesh in every tile
    again here can outlive every requested shot. Keep non-map scenes,
    including child scenes and the staged ground preview, independent. }
  if (Scene is TProfiledScene) and FPrograms.Ready and
     (FOsmStreaming<>nil) and FOsmStreaming.Active and
     (FOsmStreaming.Session<>nil) and (FOsmStreaming.Session.Map<>nil) and
     (Scene.Owner=FOsmStreaming.Session.Map) then
    Exit(TProfiledScene(Scene).MountReadyForRender);
  if FPrograms.Ready and (FAmbientPeople<>nil) and
     FAmbientPeople.IsPreparedScene(Scene) then Exit(True);
  Result:=(FVehicleTraffic<>nil)and FVehicleTraffic.IsPreparedScene(Scene);
end;

procedure TViewPlay.CameraResourcesInvalidated(Sender:TObject);
begin
  if FVehicleTraffic<>nil then FVehicleTraffic.InvalidateResources;
end;

function TViewPlay.CameraHead(out WorldHead:TVector3):Boolean;
var B:TBikeInstance;
begin
  B:=RiderBike(FCameraLocalIndex);
  Result:=(B<>nil) and (B.Group<>nil) and B.Group.HasWorldTransform and
    B.RiderJointPos('Head',WorldHead);
  if Result then WorldHead:=B.Group.WorldTransform.MultPoint(WorldHead);
end;

procedure TViewPlay.OfferCameraDetails(var Search:TDetailSearch);
begin
  if FPerfRiders and (FAmbientPeople<>nil) and (FTravelMode=travelBicycle) and
     not FFocusMode then FAmbientPeople.OfferCameraDetails(Search);
end;

function TViewPlay.CameraShotClearPath(const AFrom,ATo:TVector3):Boolean;
var P,Fwd:TVector3;
begin
  Result:=True;
  if(FOsmStreaming=nil)or not FOsmStreaming.Active then Exit;
  P:=ATo;Fwd:=ATo-AFrom;Fwd.Y:=0;
  if Fwd.LengthSqr<0.001 then Fwd:=Vector3(0,0,1)else Fwd:=Fwd.Normalize;
  { Query the swept lens volume, discard its correction. CinematicCamera is
    the sole owner of the camera; blocked close shots are rejected. }
  Result:=not FOsmStreaming.BuildingBodyMove(AFrom,Fwd,Vector3(0.22,0.22,0.22),P);
end;

procedure TViewPlay.FeedCinematicBot(Id:Int64;Bot:TLocalBotAgent);
begin
  if(Bot=nil)or not Bot.Visible or not Bot.Spawned or Bot.StartGroundPending or
    (Bot.Actor=nil)or(Bot.Actor.Transform=nil)or not Bot.Actor.Transform.Exists then Exit;
  FCinematicCam.AddNearbyRider(Id,Bot.Actor.Transform.Translation,
    Bot.Actor.Transform.Direction,Bot.State.CurrentSpeed,Bot.State.CurrentModelPitch,Bot.State.Walking);
end;

procedure TViewPlay.Update(const SecondsPassed: Single; var HandleInput: Boolean);
const
  ProfileBlend = 0.05;
var
  PreparationStage:TRidePreparationStage;PreparationStarted:TTimerResult;
  T0, T1, T2, T3, T4, T5, T5a: TTimerResult;
  T4a, T4b, T4c, T4d, T4e: TTimerResult;
  DtWorld, DtBLE, DtRelay, DtPose, DtLabels, DtTotal: Double;
  DtPoseCam, DtPoseCull, DtPoseAnimAv, DtPoseAnimBots, DtPoseMgr, DtPoseAnimRem: Double;
  SceneCount, TotalShapes, ViewportItems, BarrierCount, LevelShapes: Integer;
  I, J: Integer;
  ContactHelper,ContactRecipient:Integer;
  ContactSerial:QWord;
  S: TCastleScene;
  ProfileLine: string;
  RelayData: TRelayProfilingData;
  TStart, TAfterInherited, TAfterPhysics, TAfterCheckSync: QWord;
  InheritedMs, PhysicsMs, FrameMs: QWord;
  HeartBeatNow: QWord;
  RiderSit: TRiderSituation;
  CamPosV, CamDirV, CamUpV, CamClampedV: TVector3;   { manual-cam terrain clamp }
  PhysSteps: Integer;
  PhysDt, MetricsDt, CameraDt: Single;
  GateSource:TGateRoadSource;
  TripFtp, TripCadence: Single;
  CrankInt: Single;
  LogRec: TTrainerDataRecord;     { сессия: скорость как на оверлее }
  Accounting:TActivityAccounting;
  AccountingPaused:Boolean;AccountingCurSec,AccountingTotalSec:Integer;
  WuRelease: Boolean;             { холд подготовки маршрута можно снимать }
  StartTrafficPosition,StartTrafficDirection:TVector3;
  WuGroundY: Single;              { высота земли под стартом (RouteStartGroundY) }
  WuPlaceErr: string;             { '' либо текст ошибки постановки на старт }
  FocusRemove:TRemoveType;
  LeanAgent:TPhysicalAgent;
  LookDistance,NearestLookDistance:Single;
begin
  T0 := Timer;
  if FCancelWarmup then begin
    FCancelWarmup:=False;Container.View:=ViewMenu;Exit;
  end;
  CountRiderWork(rwViewUpdate);
  if FProfileFrameNum=High(Integer) then FProfileFrameNum:=0;
  Inc(FProfileFrameNum); { scheduling must advance with logging disabled too }
  TStart := GetTickCount64;
  if TStart>=FRoomCheckAt then begin
    FRoomCheckAt:=TStart+1000;RideRooms.Update;
    ConnectRideRoom;
    ConnectLocalParticipants;
  end;

  { The watchdog uses an in-memory heartbeat. Log only a real stall;
    ordinary frames must not pay for periodic file writes. }
  if (FFreezeDiagLastHeartBeat = 0) or
     (TStart - FFreezeDiagLastHeartBeat >= 500) then
  begin
    HeartBeatNow := TStart - FFreezeDiagSessionStart;
    if (FFreezeDiagLastHeartBeat <> 0) and
       (TStart - FFreezeDiagLastHeartBeat >= 1500) then
      Logger.Info(Format('[FREEZE-DIAG] STALL %d ms — main thread blocked (t=%d ms)',
        [TStart - FFreezeDiagLastHeartBeat, HeartBeatNow]));
    { The watchdog reads the in-memory heartbeat. Healthy frames need no
      periodic log line; only a detected stall is written above. }
    FFreezeDiagLastHeartBeat := TStart;
  end;
  { Every Update bumps the alive-marker — even if throttled heart-beat
    line doesn't print, the watchdog still sees us progressing. }
  FreezeDiagMainBeat;

  try
  if (not Container.Focused) or (Container.FrontView<>Self) or
     (not (FCameraDragButton in Container.MousePressed)) then FCameraDragging:=False;
  if HasActiveState then begin
    if MotionTrace.Requested and (MotionTrace.Target <> Pointer(FActiveAvatarAgent)) then
      MotionTrace.Start(FActiveAvatarAgent);
    MotionTrace.BeginFrame(SecondsPassed);
    FActiveAvatarAgent.TracePosition(mtBegin);
  end;
  { While the driver links local programs, advance one normal actor
    preparation step using the already initialized world and lights.
    Sealing still waits for the local rider and every other actor. }
  if FPrograms.CanPrepareOtherActors(Length(FLocalRiders)) then begin
    if LocalBotsParticipate and(FLocalBots<>nil)and not FLocalBots.Ready then begin
      PreparationStarted:=Timer;
      FLocalBots.PrepareNext;
      FPrograms.RecordTime(rpBots,PreparationStarted);
    end else if (FAmbientPeople<>nil)and not FAmbientPeople.Ready then begin
      if FAmbientPeople.PreparedCount<AmbientModelCount then PreparationStage:=rpWalkers
      else PreparationStage:=rpSpectators;
      PreparationStarted:=Timer;
      FAmbientPeople.PrepareNext;
      FPrograms.RecordTime(PreparationStage,PreparationStarted);
    end;
  end;
  UpdateTravelInput(SecondsPassed,HandleInput);
  PhysDt:=AdvanceSimFrame(SecondsPassed);
  if FFreeExplore and(FTravelMode<>travelBicycle) then PhysDt:=SecondsPassed;
  if RidePreparationHeld then PhysDt:=0;
  if FFocusPanel<>nil then FFocusPanel.SyncWindow(FFocusMode and(Container.PendingFrontView=Self) and not AssistantVisible(Container));
  MotionTrace.Row[3] := PhysDt;
  if SecondsPassed>0 then MainViewport.Items.TimeScale:=PhysDt/SecondsPassed;
  FreezeDiagSetLocation('TViewPlay.Update: before inherited');
  inherited;
  FreezeDiagMainBeat;
  FreezeDiagSetLocation('TViewPlay.Update: after inherited');
  if HasActiveState then FActiveAvatarAgent.TracePosition(mtInherited);
  if FFocusMode then begin
    { The hidden viewport no longer visits scenes, bikes or X3D animation.
      Terrain streaming and shared ride physics still provide valid contact. }
    if Assigned(FOsmStreaming)and Assigned(FOsmStreaming.Session)then begin
      FocusRemove:=rtNone;FOsmStreaming.Session.Map.Update(PhysDt,FocusRemove);
    end;
  end else if FDreamVisual<>nil then FDreamVisual.Update(PhysDt);
  TAfterInherited := GetTickCount64;
  InheritedMs := TAfterInherited - TStart;
  if InheritedMs >= 100 then
    Logger.Info(Format('[FREEZE-DIAG] SLOW inherited Update: %d ms '
      + '(child component Update — incl. TOsm3dStreamingMap.Update)',
      [InheritedMs]));

  CheckSynchronize(0);
  TAfterCheckSync := GetTickCount64;
  if (TAfterCheckSync - TAfterInherited) >= 50 then
    Logger.Info(Format('[FREEZE-DIAG] SLOW CheckSynchronize: %d ms',
      [TAfterCheckSync - TAfterInherited]));

  UpdateAdminPanels;
  RefreshSimPlayer;
  FreezeDiagSetLocation('TViewPlay.Update: after RefreshSimPlayer');

  { 0. Холд подготовки маршрута (стриминг): пока прогрев тайлов + снап,
       запущенные в ApplyCustomTerrainScene, не завершились И земля под
       стартовой точкой не смонтирована — райдер стоит. AutoMove гасим
       КАЖДЫЙ кадр: его норовят включить BLE-фиды, симуляция
       (SetAutoMove(True) в Start) и клавиша P; разовое гашение не
       удержит. Экран ожидания рисует WarmupOverlay карты. Вечного
       ожидания нет: у прогрева есть прерывание по застою, снап-воркер
       завершается и при неуспехе, а у ожидания тайла старта — таймаут
       ~20 с (старт без точной высоты). }
  if FOsmPrepHold then
  begin
    { Плоская карта прогрева остаётся до ПОЛНОЙ готовности старта
      (снап + земля + постановка). Карта стримит вокруг старта независимо
      от камеры; камеру ставим однократно после готовности земли. }

    { Оверлей прогрева — на самый верх UI: пересадка из вьюпорта на
      уровень вью (иначе панель Power/Speed и FX-тогглы закрывают список
      этапов). Только здесь, на кадре ПОСЛЕ Start: во время Start вью ещё
      не в контейнере, и пересадка падает (REGISTERCONTAINER AV). }
    if (not FOsmPrepRaised) and Assigned(FOsmStreaming) then
    begin
      FOsmPrepRaised := True;
      if(FOsmStreaming.Session<>nil)and(FOsmStreaming.Session.Map.WarmupOverlay<>nil)then
        FOsmStreaming.Session.Map.WarmupOverlay.OnCancel:=@CancelWarmup;
      FOsmStreaming.RaiseWarmupToFront(Self);
    end;
    if (not Assigned(FOsmStreaming)) or (not FOsmStreaming.Active) then
    begin
      FOsmPrepHold := False;   { стриминг умер — держать больше нечего }
      Logger.Info('[ViewPlay] StreamingMap: холд снят — стриминг неактивен');
    end
    else
    begin
      { Гейт снятия холда — две фазы:
          1) Map.RoutePrepDone — прогрев тайлов маршрута + снап завершились;
          2) земля под СТАРТОВОЙ точкой смонтирована (RouteStartGroundY):
             только тогда ставим райдера (раньше промежуточный
             InitializeAtStart сажал на Y=0 → скачок камеры).
        Через 20 с после загрузки сцены показываем ошибку поверхности. До появления земли
        движение остаётся на удержании; ESC/меню доступны. }
      WuRelease  := False;
      WuPlaceErr := '';
      if FOsmStreaming.RoutePrepDone and (FPointExplore or FOsmStreaming.SnapReady) then
      begin
        { Ставим райдера только на готовую землю. Таймаут сообщает об
          ошибке, но не разрешает старт в пустоте. }
        if FOsmStreaming.RouteStartGroundY(WuGroundY) then
          WuRelease := True
        else if (FTravelMode=travelFlight) and not FOsmStreaming.RouteStartGroundLoading then
        begin WuGroundY:=0;WuRelease:=True end
        else if FOsmPrepGroundSince <> High(QWord) then
        begin
          { A cached route may snap immediately while a large city scene
            still takes tens of seconds to assemble. This is normal loading,
            not a failed surface query. Watch only the start tile, so loading
            unrelated neighbours cannot hide an actual missing surface. }
          if FOsmStreaming.RouteStartGroundLoading then
            FOsmPrepGroundSince := 0
          else if FOsmPrepGroundSince = 0 then
            FOsmPrepGroundSince := GetTickCount64;
          if (FOsmPrepGroundSince <> 0) and
             (GetTickCount64 - FOsmPrepGroundSince >= 20000) then
          begin
            FOsmPrepGroundSince := High(QWord); { report once, still allow recovery }
            WuPlaceErr := UiText('Could not load the ground at the start. ')
              + UiText('Waiting for the map; Esc returns to the menu.');
            if (FOsmStreaming.Session<>nil) and
               (FOsmStreaming.Session.Map<>nil) then
              FOsmStreaming.Session.Map.WarmupFail(5,WuPlaceErr);
            Logger.Info('[ViewPlay] StreamingMap: старт ожидает землю после таймаута');
          end;
        end;
      end;
      if WuRelease and RenderPOIActive and (FVehicleTraffic<>nil) and
         (FTravelMode<>travelFlight) and (FOsmStreaming.Session<>nil) and
         (Length(FOsmStreaming.Session.Map.RideRoute)>0) then begin
        StartTrafficPosition:=FOsmStreaming.Session.GeoToLocal(FOsmStreaming.Session.Map.RideRoute[0]);
        if Length(FOsmStreaming.Session.Map.RideRoute)>1 then
          StartTrafficDirection:=FOsmStreaming.Session.GeoToLocal(FOsmStreaming.Session.Map.RideRoute[1])-StartTrafficPosition
        else StartTrafficDirection:=TVector3.Zero;
        StartTrafficPosition.Y:=WuGroundY;
        WuRelease:=FVehicleTraffic.PrepareRideStart(StartTrafficPosition,StartTrafficDirection);
      end;
      if WuRelease then
      begin
        { One decision after initial tile loading, before the ride starts.
          Streaming new tiles or moving the camera never changes this sky. }
        if(FOsmStreaming.Session<>nil)and(FOsmStreaming.Session.Map<>nil)then
          SetCoastalSky(FOsmStreaming.Session.Map.CoastalAtStart);
        ApplySnapWidthsAndLanes;
        FOsmPrepHold := False;
        { Seed the real height before wheel queries: on GPU their first
          answer may arrive later, even though the start tile is ready. }
        if HasActiveState then
          FActiveAvatarAgent.InitializeAtStart(WuGroundY);
        if FMapTeleportPending and HasActiveState then begin
          FActiveAvatarAgent.State.CumulativeDistance:=FMapTeleportDistance;
          FMapTeleportPending:=False;
        end;
        if FBotAgents <> nil then
          for I := 0 to FBotAgents.Count - 1 do
            TPhysicalAgent(FBotAgents[I]).InitializeAtStart(WuGroundY);
        if not FFreeExplore then ArrangeLocalRidersAtStart;
        { Transfer streaming back to the camera only after moving it into
          the new world. Normal camera ticks use simulation time and remain
          stopped while the FIT player is paused. }
        if Assigned(FCinematicCam) and FCinematicCam.Enabled then
        begin
          if HasActiveState then
          begin
            FCinematicCam.TargetSpeed := FActiveAvatarAgent.State.CurrentSpeed;
            FCinematicCam.TargetPitchDeg := FActiveAvatarAgent.State.CurrentModelPitch;
          end;
          FCinematicCam.ResetAtTarget;
        end;
        if FTravelMode=travelFlight then
          MainViewport.Camera.SetView(FActiveAvatarAgent.State.WorldPosition+Vector3(0,12,10),Vector3(0,-0.25,-1).Normalize,Vector3(0,1,0));
        FOsmStreaming.NotifyRiderPlaced(WuPlaceErr);

        if Assigned(FActivePlayerController) and
           (FOsmPrepResumeAutoMove or
            (Assigned(FBLEHud) and FBLEHud.BLEDataValid)) then
          FActivePlayerController.SetAutoMove(True);
        { Симуляция: Start кладёт на паузу; холд тоже держит паузу. После
          прогрева паузу НЕ снимаем сами — Play в UI / MCP sim.play. }
        FOsmPrepDiagUntil := GetTickCount64 + 8000;
        FOsmPrepDiagTick  := 0;
        Logger.Info(Format(
          '[ViewPlay] StreamingMap: можно стартовать — прогрев+снап+земля '
          + 'готовы, райдер Y=%.2f, оверлей снят (AutoMove=%s)',
          [IfThen(HasActiveState,
             FActiveAvatarAgent.State.WorldPosition.Y, 0.0),
           BoolToStr(Assigned(FActivePlayerController)
              and FActivePlayerController.AutoMove, True)]));
      end
      else
      begin
        if Assigned(FActivePlayerController)
           and FActivePlayerController.AutoMove then
          FOsmPrepResumeAutoMove := True;
        StopMoving;
        { Симуляцию не гоняем вперёд, пока плоская карта: cur_sec не
          тикает до «можно стартовать». На снятии холда вернём play,
          если симуляция активна (как AutoMove). }
        if Assigned(DeviceService) and DeviceService.IsSimulationActive then
          DeviceService.SimSetPaused(True);
        if GetTickCount64 >= FOsmPrepHoldLogTick then
        begin
          FOsmPrepHoldLogTick := GetTickCount64 + 5000;
          if FOsmStreaming.RoutePrepDone and (FPointExplore or FOsmStreaming.SnapReady) then
            Logger.Info('[ViewPlay] StreamingMap: плоская карта — '
              + 'ждём землю под стартом (GroundYAt)…')
          else
            Logger.Info('[ViewPlay] StreamingMap: плоская карта — '
              + 'прогрев тайлов + снап… ['
              + FOsmStreaming.RoutePrepStateStr + ']');
        end;
      end;
    end;
  end;

  RestoreActivityRecord;
  if Length(FLocalRiders)>0 then FLocalRiders[0].SimAccountedUntil:=FSimAccountedUntil;
  if not RidePreparationHeld then for I:=1 to High(FLocalRiders)do FLocalRiders[I].Restore;

  { 0b. Пост-релизная диагностика движения (~8 с после снятия холда,
       раз в секунду): если райдер «крутит педали на месте», эти строки
       называют виновника — AutoMove контроллера/State, мощность,
       скорость, позиция, число точек пути. Самоотключается. }
  if FOsmPrepDiagUntil > 0 then
  begin
    if GetTickCount64 >= FOsmPrepDiagUntil then
      FOsmPrepDiagUntil := 0
    else if GetTickCount64 >= FOsmPrepDiagTick then
    begin
      FOsmPrepDiagTick := GetTickCount64 + 1000;
      if HasActiveState then
        Logger.Info(Format('[ViewPlay] StreamingMap: post-hold diag — '
          + 'ctlAuto=%s stAuto=%s power=%.0fW speed=%.2fм/с '
          + 'pos=(%.1f, %.1f, %.1f) pathPts=%d seg=%d t=%.3f',
          [BoolToStr(Assigned(FActivePlayerController)
             and FActivePlayerController.AutoMove, True),
           BoolToStr(FActiveAvatarAgent.State.AutoMove, True),
           FActiveAvatarAgent.State.AppliedPowerWatts,
           FActiveAvatarAgent.State.CurrentSpeed,
           FActiveAvatarAgent.State.WorldPosition.X,
           FActiveAvatarAgent.State.WorldPosition.Y,
           FActiveAvatarAgent.State.WorldPosition.Z,
           FActiveAvatarAgent.Path.PointCount,
           FActiveAvatarAgent.Path.Position.Segment,
           FActiveAvatarAgent.Path.Position.T]))
      else
        Logger.Info('[ViewPlay] StreamingMap: post-hold diag — '
          + 'нет активного агента/State');
    end;
  end;

  { Живой тренажёр / FIT: ватты в контроллер ДО физики.
    Физика читает DesiredPower+AutoMove контроллера, оверлей — сенсоры.
    Раньше push был только у симуляции и стоял ПОСЛЕ физики — аватар
    стоял, а мощность/каденс на HUD уже были. }
  { Each participant consumes only their assigned sensors. Physics below
    still advances the world once, irrespective of the number of HUDs. }
  for I:=0 to High(FLocalRiders)do begin
    if I=0 then begin
      FLocalRiders[I].Agent:=FActiveAvatarAgent;FLocalRiders[I].Controller:=FActivePlayerController;
    end;
    FLocalRiders[I].Agent.FrameSecondsOverride:=LocalRiderSeconds(I,PhysDt,SecondsPassed);
    if FLocalRiders[I].Ended then FLocalCameraAgents[I]:=nil
    else FLocalCameraAgents[I]:=FLocalRiders[I].Agent;
    if I>0 then FLocalRiders[I].UpdateSteering(SecondsPassed,
      not RidePreparationHeld and(FTravelMode=travelBicycle)and(Container.FrontView=Self)and
      Container.Focused and(Container.ForceCaptureInput=nil),FLaneManager);
    FLocalRiders[I].BeforePhysics(not RidePreparationHeld,(I=0)and FKeyboardPowerActive,
      FTravelMode,FPerfAnim and not((I=0)and FLeanTestActive));
  end;
  if Assigned(FBotAgents)and Assigned(FBotBikes)then
    for I:=0 to Min(FBotAgents.Count,FBotBikes.Count)-1 do begin
      LeanAgent:=TPhysicalAgent(FBotAgents[I]);
      if Assigned(LeanAgent)and Assigned(LeanAgent.Actor)and(FBotBikes[I]<>nil)then
        LeanAgent.Actor.RiderOwnsLean:=TLocalBotAgent(LeanAgent).Visible and FPerfRiders and FPerfAnim and TBikeInstance(FBotBikes[I]).BodyDynamicsEnabled
          and TBikeInstance(FBotBikes[I]).HasTripoRider;
    end;
  T1 := Timer;
  FreezeDiagSetLocation('TViewPlay.Update: physics');
  if HasActiveState then FActiveAvatarAgent.TracePosition(mtBeforePhysics);
  if FAmbientPeople<>nil then FAmbientPeople.BeforePhysics(PhysDt,FTravelMode<>travelFlight);
  PhysSteps := Ceil(PhysDt / FixedTimeStep) + 2;
  if PhysSteps < 4  then PhysSteps := 4;
  if PhysSteps > 64 then PhysSteps := 64;   { верхний предохранитель от спайков }
  try
    if (not RidePreparationHeld) and ((PhysDt>0)or(Length(FLocalRiders)>1)) then
    begin
      UpdateRiderSignals(PhysDt);
      if FVehicleTraffic<>nil then PrepareVehicleTraffic(PhysDt);
      if LocalBotsParticipate and(FLocalBots<>nil)then FLocalBots.BeforePhysics(PhysDt,FBikeInstance);
      if Length(FLocalRiders)>1 then UpdateRiderTraffic(FLaneManager,LocalRiderSeconds(1,PhysDt,SecondsPassed))
      else UpdateRiderTraffic(FLaneManager,PhysDt);
      if FFreeExplore and not FRouteExcursion then begin
        FActiveAvatarAgent.UpdateOffline(PhysDt,FixedTimeStep,PhysSteps);
        for I:=1 to High(FLocalRiders)do FLocalRiders[I].Agent.UpdateOffline(LocalRiderSeconds(I,PhysDt,SecondsPassed),FixedTimeStep,PhysSteps);
      end
      else begin
      if Assigned(FLoopbackSession) then
        FLoopbackSession.Update(PhysDt, FixedTimeStep, PhysSteps)
      else if Assigned(FOfflineWorld) then
        FOfflineWorld.Update(PhysDt, FixedTimeStep, PhysSteps);
      end;
      if FAmbientPeople<>nil then FAmbientPeople.UpdatePhysics(PhysDt);
      if FVehicleTraffic<>nil then FVehicleTraffic.UpdatePhysics(PhysDt);
      if HasActiveState and (FTravelMode=travelBicycle) and (FLaneManager<>nil) and
         (FActiveAvatarAgent.State.CurrentSpeed<=1.2) and (FActiveAvatarAgent.Physics<>nil) then
        FLaneManager.LogRideBrake(FActiveAvatarAgent.State,FActiveAvatarAgent.Path.SteeringSpeedLimit,
          FActiveAvatarAgent.Physics.GroundWaitSeconds);
    end;
  except
    on E: Exception do
    begin
      FreezeDiagWriteFmt('EXCEPTION in physics: %s — %s',
        [E.ClassName, E.Message]);
      raise;
    end;
  end;
  T2 := Timer;
  UpdateRouteReturn(PhysDt);
  FreezeDiagMainBeat;
  FreezeDiagSetLocation('TViewPlay.Update: after physics');
  TAfterPhysics := GetTickCount64;
  PhysicsMs := TAfterPhysics - TAfterCheckSync;
  if PhysicsMs >= 100 then
    Logger.Info(Format('[FREEZE-DIAG] SLOW physics: %d ms', [PhysicsMs]));

  { 1b. Стриминговая карта: один раз перестроить путь на снапнутый
        трек, когда асинхронная привязка к дорожной сети завершится. }
  if not FFreeExplore then CheckOsmRouteSnap;
  { 1c. Когда снап готов — прикрепить OSM-ширины к пути и настроить
        менеджер полос на реальную (переменную) ширину дороги. }
  if not FFreeExplore then ApplySnapWidthsAndLanes;

  { 2. BLE }
  { Ватты — вход физики; скорость — её результат. Скорость маховика
    тренажёра / запись скорости FIT не учитывает дорогу этой игры.
    Подмешивание её после шага физики гасило ускорение от мощности
    и спуска, а на подъёме могло двигать байк даже без педалирования. }
  for I:=0 to High(FLocalRiders)do FLocalRiders[I].TrainerStep(SecondsPassed,FTravelMode);

  T3 := Timer;

  { 3. Relay — wrapped in try/except because this is where the freeze
    log obrives: last lines are "Created visual for rider 501" + "No
    config available for rider 501" from RelayThread, immediately
    followed by complete log silence. If an exception during remote-
    rider init is killing the process, this catch will show it. }
  FreezeDiagSetLocation('TViewPlay.Update: Relay UpdateRelayClient');
  try
    if not FFreeExplore then FPrimaryPublisher.UpdateRelayClient(PhysDt,
      FActiveAvatarAgent,
      FBLEHud.BLEDataValid,
      FBLEHud.BLEData, FOsmPrepHold);
  except
    on E: Exception do
    begin
      FreezeDiagWriteFmt('EXCEPTION in Relay: %s — %s',
        [E.ClassName, E.Message]);
      raise;
    end;
  end;
  FreezeDiagMainBeat;
  FreezeDiagSetLocation('TViewPlay.Update: after Relay');
  for I:=1 to High(FLocalRiders)do
    if FLocalRiders[I].Publisher<>nil then with FLocalRiders[I]do
      Publisher.UpdateRelayClient(LocalRiderSeconds(I,PhysDt,SecondsPassed),Agent,Hud.BLEDataValid,Hud.BLEData,RidePreparationHeld);


  T4 := Timer;
  if HasActiveState then FActiveAvatarAgent.TracePosition(mtRelay);

  CameraDt:=PhysDt;
  if Length(FLocalRiders)>1 then CameraDt:=SecondsPassed;
  if FFocusMode and HasActiveState then begin
    CamPosV:=FActiveAvatarAgent.State.WorldPosition+Vector3(0,4,-8);
    MainViewport.Camera.SetView(CamPosV,Vector3(0,-0.25,1),Vector3(0,1,0));
  end;
  if not FFocusMode and not ReplaySimCamera(CameraDt) then begin
    { 3a-cam. Camera update by mode (кольцо C: cinematic / third-person / free).
      MCP chase overrides all ring modes while active. }
    if FChaseCamActive then
    begin
      ThirdPersonNavigation.Exists := False;
      if ThirdPersonNavigation.Avatar <> nil then
        ThirdPersonNavigation.Avatar := nil;
      if Assigned(FCinematicCam) then
        FCinematicCam.Enabled := False;
      ApplyChaseCameraFrame(CameraDt);
    end
    else if WalkingCameraActive then
      ApplyWalkingCameraFrame(CameraDt)
    else if FCameraMode = pcmFree then
    begin
      { Свободный полёт: и follow-навигация, и кинематик отсоединены — камерой
        правит клавиатура из FFreeCam.Update; поворот мышью и наезд колесом
        приходят через Motion/Press. }
      if ThirdPersonNavigation.Avatar <> nil then
        ThirdPersonNavigation.Avatar := nil;
      if Assigned(FFreeCam) and Assigned(MainViewport)
         and Assigned(MainViewport.Camera) and Assigned(Container) then
      begin
        FFreeCam.Camera := MainViewport.Camera;
        if not FOsmPrepHold and (Container.FrontView=Self)and Container.Focused and(Container.ForceCaptureInput=nil) then
          FFreeCam.Update(Container.Pressed, SecondsPassed,FTouchControls.Movement.X,
            FTouchControls.VerticalAxis,FTouchControls.Movement.Y)
        else FFreeCam.ResetMovement;
      end;
    end
    else if Assigned(FCinematicCam) and FCinematicCam.Enabled then
    begin
      { Detach navigation from avatar — prevents it from overriding camera }
      if ThirdPersonNavigation.Avatar <> nil then
        ThirdPersonNavigation.Avatar := nil;

      ThirdPersonNavigation.Exists := False;
      FCinematicCam.RiderShotsEnabled:=FPerfRiders and (FTravelMode=travelBicycle);
      FCinematicCam.ClearPathQuery:=nil;
      if(FOsmStreaming<>nil)and FOsmStreaming.Active then
        FCinematicCam.ClearPathQuery:=@CameraShotClearPath;
      FCameraLocalIndex:=FLocalCamera.Update(CameraDt,FCinematicCam,MainViewport,FLocalCameraAgents);
      FCinematicCam.ClearNearby;
      for I:=0 to High(FLocalRiders)do
        if(I<>FCameraLocalIndex)or FLocalCamera.GroupShot then with FLocalRiders[I]do
          FCinematicCam.AddNearbyRider(-2000000-I,Agent.State.WorldPosition,Agent.State.ForwardDir,
            Agent.State.CurrentSpeed,Agent.State.CurrentModelPitch);
      if Assigned(AvatarTransform) then
      begin
        FRemoteRiders.GetNearbyCameraRiders(
          AvatarTransform.Translation, 36.0, FNearbyBuf, FNearbyBufCount);
        for I := 0 to FNearbyBufCount - 1 do
          with FNearbyBuf[I]do FCinematicCam.AddNearbyRider(Id,Position,Direction,Speed,Pitch);
        if FPerfRiders and(FBotAgents<>nil)then
          for I:=0 to FBotAgents.Count-1 do FeedCinematicBot(-1-I,TLocalBotAgent(FBotAgents[I]));
        if FPerfRiders and(FLocalBots<>nil)then
          FeedCinematicBot(-1000-Int64(PtrUInt(FLocalBots.CrossAgent)),FLocalBots.CrossAgent);
        if FPerfRiders and(FAmbientPeople<>nil)then
          for I:=0 to AmbientModelCount-1 do
            FeedCinematicBot(-1000000-FAmbientPeople.AgentSerial(I),FAmbientPeople.AgentAt(I));
        if FPerfRiders and(FLocalBots<>nil)and
          FLocalBots.CameraContact(ContactHelper,ContactRecipient,ContactSerial)then begin
          { Id zero denotes the camera subject, which need not be rider 1
            in a local group. Address the actual primary participant. }
          if(FCameraLocalIndex<>0)or FLocalCamera.GroupShot then begin
            if ContactHelper=0 then ContactHelper:=2000000;
            if ContactRecipient=0 then ContactRecipient:=2000000;
          end;
          FCinematicCam.OfferInteraction(ContactSerial,-ContactHelper,-ContactRecipient);
        end;
      end;
      { Скорость райдера (м/с) — питает сценарий "райдер стоит": ниже ~0.3 м/с
        дольше ~1.5 с камера переключается на медленный облёт (cmOrbit) вместо
        трансляционных ракурсов, которые предполагают движение; поехал — вернётся
        к мото-камере. }
      if RiderAgent(FCameraLocalIndex)<>nil then
      begin
        FCinematicCam.TargetSpeed := RiderAgent(FCameraLocalIndex).State.CurrentSpeed;
        FCinematicCam.TargetPitchDeg := RiderAgent(FCameraLocalIndex).State.CurrentModelPitch;
      end;
      { A shot looks ahead. The current view may contain dry pavement only,
        and a cut deliberately invalidates the previous reflection texture.
        Keep the shot available while the backend can produce reflections. }
      FCinematicCam.PuddleReflections:=(FShadowAtlas<>nil) and
        (FShadowAtlas.RtxBackend<>nil) and FShadowAtlas.RtxBackend.ReflectionsReady;
      if CameraDt>0 then FCinematicCam.Update(CameraDt)
      else FCinematicCam.PresentManualShot;
    end
    else if ThirdPersonNavigation.Avatar = nil then
    begin
      { Re-attach navigation }
      ThirdPersonNavigation.Avatar := SceneAvatar;
      ThirdPersonNavigation.Exists := True;
    end;

    ShowCameraChoice;
    { 3a-cam2. Manual (following) camera terrain clamp: the third-person
      navigation orbits the avatar with NO terrain awareness — on a slope the
      "behind + above the rider" point lands INSIDE the hillside. Lift the
      final camera position above the ground under it using the cinematic
      camera's robust floor machinery (seam cross, canopy cap, temporal hold).
      Position-only: the look direction at the avatar is preserved. }
    if (FCameraMode = pcmThirdPerson) and not WalkingCameraActive and Assigned(FCinematicCam)
       and Assigned(MainViewport) and Assigned(MainViewport.Camera) then
    begin
      MainViewport.Camera.GetView(CamPosV, CamDirV, CamUpV);
      CamClampedV := CamPosV;
      FCinematicCam.ClampCameraAboveGround(CamClampedV);
      { Y lift only (ClampCameraAboveGround) — no XZ building push here. }
      if CamClampedV.Y > CamPosV.Y + 0.001 then
        MainViewport.Camera.SetView(CamClampedV, CamDirV, CamUpV);
    end;
    ProtectFollowLens(CameraDt);
    KeepCameraInTunnel;
  end;
  CaptureSimCamera;
  if HasActiveState then FActiveAvatarAgent.TracePosition(mtCamera);

  T4a := Timer;

  { 3b. Distance culling — every 15 frames }
  if (FProfileFrameNum mod 15 = 0) then
  begin
    CountRiderWork(rwDistanceCull);
    FRemoteRiders.UpdateDistanceCulling;
  end;

  CaptureVisualState;
  RideVisualUpdate:=FutureFramesEnabled;
  try
  UpdateRiderVisibility(PhysDt);
  if FAmbientPeople<>nil then FAmbientPeople.BeginAnimation(PhysDt,FPerfAnim and FPerfRiders and not FFocusMode);

  { HUD and cached map are bounded by wall time, including unlimited FPS. }
  if GetTickCount64>=FNextRideHud then begin
    FNextRideHud:=GetTickCount64+1000;UpdateRiderList;UpdateRideMap;
    if(FOsmStreaming<>nil)and(Length(FLocalRiders)>1)then begin
      for I:=0 to High(FLocalRiders)do FLocalRiderPositions[I]:=FLocalRiders[I].Agent.State.WorldPosition;
      FOsmStreaming.SetLocalRiderPositions(FLocalRiderPositions);
    end;
  end;

  T4b := Timer;

  { 3d. Per-frame rider bone animation (legs/arms/torso via CPU FK/IK).
    Runs alongside the pedal/crank animation (X3D-route driven by the
    timesensor whose cycle interval is set in UpdateRiderList every 30
    frames). This call must be per-frame — at 30 Hz the rider would
    visibly stutter. AnimateFrame(SecondsPassed) uses the instance's
    captured params and an internal elapsed-time accumulator.
    FPerfAnim=False (MCP perf.set) — весь блок пропускается. }
  TripFtp:=-1;
  TripCadence:=0;
  if not FFocusMode and (FTravelMode=travelBicycle) and (PhysDt>0) and FPerfAnim and Assigned(FBikeInstance) then
  begin
    RiderSit:=FLocalRiders[0].Situation(FKeyboardPowerActive,FKeyboardPower);
    if FCameraLocalIndex=0 then
    begin
      TripFtp:=RiderSit.FtpW;
      TripCadence:=RiderSit.CadenceRpm;
    end;
    ApplyTerrainSlopeToBikeShadow;   { tilt contact shadow to the ground under the avatar }
    { Steering angle from path curvature / lean — drives SteerRot + hand IK
      inside AnimateFrame/UpdateTripoRider. Stationary lean-test overrides. }
    if FLeanTestActive then
      ApplyLeanSteerTestFrame(PhysDt)
    else if HasActiveState then
      ApplySteerFromPhysics(FBikeInstance, FActiveAvatarAgent);
    { Select support / departure BEFORE advancing the crank. Use the same
      cadence as the drivetrain: simulation may have data without BLEDataValid. }
    if Assigned(FPoseManager) and HasActiveState then
    begin
      if FLeanTestActive then
        RiderSit.LateralAccel:=9.80665*Tan(DegToRad(FLeanTestLastLean));
      if Abs(RiderSit.SpeedKmh)<0.5 then
        SetRiderLookTarget(RiderSit,FActiveAvatarAgent.State.WorldPosition,
          FActiveAvatarAgent.State.ForwardDir,MainViewport.Camera.WorldTranslation)
      else if FBotAgents<>nil then begin
        { Reuse the tiny visible company roster; no scene/raycast query. }
        NearestLookDistance:=144;
        for I:=0 to FBotAgents.Count-1 do begin
          LeanAgent:=TPhysicalAgent(FBotAgents[I]);
          if (LeanAgent=nil)or not TLocalBotAgent(LeanAgent).Visible then Continue;
          LookDistance:=(LeanAgent.State.WorldPosition-FActiveAvatarAgent.State.WorldPosition).LengthSqr;
          if LookDistance<NearestLookDistance then begin
            NearestLookDistance:=LookDistance;
            SetRiderLookTarget(RiderSit,FActiveAvatarAgent.State.WorldPosition,
              FActiveAvatarAgent.State.ForwardDir,LeanAgent.State.WorldPosition+Vector3(0,1.45,0));
          end;
        end;
      end;
      if FLocalBots<>nil then FLocalBots.ApplySocialLook(0,RiderSit);
    end;
    FLocalRiders[0].Animate(PhysDt,RiderSit,not CliFlag('nospinset'));
  end;
  for I:=1 to High(FLocalRiders)do begin
    with FLocalRiders[I]do begin
      if Bike.Group.Exists and FPerfAnim and(LocalRiderSeconds(I,PhysDt,SecondsPassed)>0)then begin
        if FTravelMode=travelWalk then Bike.AnimateOnFoot(LocalRiderSeconds(I,PhysDt,SecondsPassed),Agent.State.CurrentSpeed,Pi/2,
          Tan(DegToRad(EnsureRange(Agent.State.CurrentGroundPitch,-45,45))))
        else begin
          RiderSit:=Situation(False,0);
          if FCameraLocalIndex=I then
          begin
            TripFtp:=RiderSit.FtpW;
            TripCadence:=RiderSit.CadenceRpm;
          end;
          SetRiderLookTarget(RiderSit,Agent.State.WorldPosition,Agent.State.ForwardDir,
            FActiveAvatarAgent.State.WorldPosition+Vector3(0,1.45,0));
          ApplySteerFromPhysics(Bike,Agent);Animate(LocalRiderSeconds(I,PhysDt,SecondsPassed),RiderSit);
        end;
      end;
    end;
  end;

  { Frozen poses still move with the physical agent. Keep their sun aligned
    without running IK, deformation or GPU animation updates. }
  if (FTravelMode=travelWalk)and(FBikeInstance<>nil)and HasActiveState then begin
    SceneAvatar.Rotation:=Vector4(0,1,0,ModelBaseYRotation);
    if FPerfAnim then FBikeInstance.AnimateOnFoot(PhysDt,FActiveAvatarAgent.State.CurrentSpeed,Pi/2,
      Tan(DegToRad(EnsureRange(FActiveAvatarAgent.State.CurrentGroundPitch,-45,45))));
  end;
  if not FFocusMode and (PhysDt>0) and not FPerfAnim and Assigned(FBikeInstance) then
    FBikeInstance.AnimateFrame(Single(0));

  T4c := Timer;

  { Боты на общем пайплайне: без AnimateFrame их Tripo-райдер не позируется. }
  if (not FFreeExplore or FRouteExcursion) and not FFocusMode and (PhysDt>0) then
  begin
    UpdateBotPoseManagers(PhysDt);
    AnimateBotBikes(PhysDt);
  end;
  { Explicit MCP benchmark: animate the real bot instances over a fixed,
    paused world. Physics, camera, bot roster and GPU resources stay identical. }
  if FPerfAnimatePausedBots and not FFocusMode and (PhysDt<=0) then
    AnimateBotBikes(SecondsPassed);
  if FAmbientPeople<>nil then FAmbientPeople.Animate(PhysDt,FPerfAnim and FPerfRiders and not FFocusMode);

  { Shadow LOD ботов: тень (bsmCGE — свой теневой проход) только ближе 50 м. }
  if not FFocusMode then UpdateBotShadowLOD;

  T4d := Timer;



  if not FFocusMode then begin
    if PhysDt>0 then UpdateShadowTestRiders(PhysDt);
    UpdateGroundRiderShadow;
    UpdateRiderGroundShade(PhysDt);
  end;

  T4e := Timer;

  if not FFocusMode and (CameraDt>0) then
    FRemoteRiders.AnimateAllRiders(CameraDt);

  if HasActiveState and FActiveAvatarAgent.State.AutoMove then
    HandleInput := False;

  for I:=0 to High(FLocalRiders)do
    FLocalRiders[I].FinishFrame(LocalRiderSeconds(I,PhysDt,SecondsPassed),SecondsPassed,not RidePreparationHeld,
      (I=0)and FKeyboardPowerActive,(Container.FrontView=Self)and(I=FCameraLocalIndex),
      FTravelMode,not GCliNoLabels);
  if Length(FLocalRiders)>0 then FSimAccountedUntil:=FLocalRiders[0].SimAccountedUntil;
  UpdateTrip(PhysDt,SecondsPassed,TripFtp,TripCadence);
  UpdateRideAudio(SecondsPassed,PhysDt>0);
  if not FFreeExplore and (FWorkoutGates=nil) and (WorkoutPlayer.Plan<>nil) and HasActiveState then
    FWorkoutGates:=TWorkoutGates.Create(FreeAtStop,MainViewport.Items);
  if(FWorkoutGates<>nil)and not FFocusMode and not FFreeExplore then begin
    GateSource:=Default(TGateRoadSource);
    if (FOsmStreaming<>nil) and FOsmStreaming.Active and
      (FOsmStreaming.Session<>nil) and (FOsmStreaming.Session.Map<>nil) then begin
      GateSource.Surface:={$ifdef FPC}@{$endif}FOsmStreaming.GroundNearYAtCpu;
      GateSource.LoadHeight:={$ifdef FPC}@{$endif}FOsmStreaming.Session.Map.RoadLoadHeight;
    end;
    FWorkoutGates.Step(WorkoutPlayer,FActiveAvatarAgent,PhysDt,not RidePreparationHeld,GateSource);
  end;
  SaveActivityCheckpoint;
  for I:=1 to High(FLocalRiders)do
    FLocalRiders[I].Checkpoint(not RidePreparationHeld,False,False);
  CaptureSimCheckpoint;
  FinishMotionTrace;
  finally RideVisualUpdate:=False end;
  { 4. Labels }
  T5a := Timer;
  { Labels are updated by each participant with its accounting. }
  T5 := Timer;

  { Compute times in ms }
  DtWorld := TimerSeconds(T2, T1) * 1000;
  DtBLE := TimerSeconds(T3, T2) * 1000;
  DtRelay := TimerSeconds(T4, T3) * 1000;
  DtPose  := TimerSeconds(T5a, T4) * 1000;   { боты + позы + райдеры }
  DtLabels := TimerSeconds(T5, T5a) * 1000;  { только HUD-лейблы }
  DtTotal := TimerSeconds(T5, T0) * 1000;
  FFrameLastCoreUpdateMs := DtTotal;


  DtPoseCam      := TimerSeconds(T4a, T4) * 1000;
  DtPoseCull     := TimerSeconds(T4b, T4a) * 1000;
  DtPoseAnimAv   := TimerSeconds(T4c, T4b) * 1000;
  DtPoseAnimBots := TimerSeconds(T4d, T4c) * 1000;
  DtPoseMgr      := TimerSeconds(T4e, T4d) * 1000;
  DtPoseAnimRem  := TimerSeconds(T5a, T4e) * 1000;

  { Exponential moving average }
  FProf_WorldUpdate := FProf_WorldUpdate * (1 - ProfileBlend) + DtWorld * ProfileBlend;
  FProf_BLE := FProf_BLE * (1 - ProfileBlend) + DtBLE * ProfileBlend;
  FProf_Relay := FProf_Relay * (1 - ProfileBlend) + DtRelay * ProfileBlend;
  FProf_Pose := FProf_Pose * (1 - ProfileBlend) + DtPose * ProfileBlend;
  FProf_PoseCam := FProf_PoseCam * (1 - ProfileBlend) + DtPoseCam * ProfileBlend;
  FProf_PoseCull := FProf_PoseCull * (1 - ProfileBlend) + DtPoseCull * ProfileBlend;
  FProf_PoseAnimAv := FProf_PoseAnimAv * (1 - ProfileBlend) + DtPoseAnimAv * ProfileBlend;
  FProf_PoseAnimBots := FProf_PoseAnimBots * (1 - ProfileBlend) + DtPoseAnimBots * ProfileBlend;
  FProf_PoseMgr := FProf_PoseMgr * (1 - ProfileBlend) + DtPoseMgr * ProfileBlend;
  FProf_PoseAnimRem := FProf_PoseAnimRem * (1 - ProfileBlend) + DtPoseAnimRem * ProfileBlend;
  FProf_Labels := FProf_Labels * (1 - ProfileBlend) + DtLabels * ProfileBlend;

  if FProf_HasLastUpdate then
    FProf_Render := FProf_Render * (1 - ProfileBlend) +
      TimerSeconds(T0, FProf_LastUpdateEnd) * 1000 * ProfileBlend;
  FProf_LastUpdateEnd := T5;
  FProf_HasLastUpdate := True;

  { Hidden diagnostics must not traverse scenes or format strings. The FPS
    label needs a readable refresh rate, independent of the display FPS. }
  if Assigned(LabelFps) and LabelFps.Exists and (TStart>=FProfileDisplayAt) then
  begin
  FProfileDisplayAt:=TStart+250;
  CountRiderWork(rwProfileDisplay);
  SceneCount := 0;
  TotalShapes := 0;
  if Assigned(FBikeInstance) then
  begin
    Inc(SceneCount);
    Inc(TotalShapes, FBikeInstance.ActiveShapeCount);
  end
  else if Assigned(SceneAvatar) and SceneAvatar.Exists then
  begin
    Inc(SceneCount);
    TotalShapes := TotalShapes + SceneAvatar.ShapesActiveCount;
  end;
  TotalShapes := TotalShapes + FRemoteRiders.CountRemoteShapes;

  RelayData := FRemoteRiders.GetProfilingData;

  ViewportItems := 0;
  BarrierCount := 0;
  LevelShapes := 0;
  if Assigned(MainViewport) then
    ViewportItems := MainViewport.Items.Count;
  if Assigned(SceneLevel) then
    LevelShapes := SceneLevel.ShapesActiveCount;
  for I := 0 to ViewportItems - 1 do
    if MainViewport.Items[I] is TCastleTransformReference then
      Inc(BarrierCount);

  ProfileLine :=
    Format('FPS: %s  Update: %.1fms', [Container.Fps.ToString, FProf_FrameTotal]) + LineEnding +
    Format('World: %.1fms  BLE: %.1fms  Relay: %.1fms  Pose: %.1fms  UI: %.1fms',
      [FProf_WorldUpdate, FProf_BLE, FProf_Relay, FProf_Pose, FProf_Labels]) + LineEnding +
    Format('Riders: %d/%d (%d shapes)  Level: %d shapes',
      [RelayData.VisibleRiders, RelayData.RemoteVisualCount, TotalShapes, LevelShapes]);
    ProfileLine := ProfileLine + LineEnding +
      Format('VP: %d  (streaming map: road in Osm3d tiles)', [ViewportItems]);

  LabelFps.Caption := ProfileLine;
  end;
  if GLogEnabled then ProfileLogFrameDetail;

  { FREEZE-DIAG — full-frame timing. If the frame is heavy (>= 250 ms),
    dump the section breakdown straight to trainer.log so we can see WHO
    ate it. Threshold deliberately above normal jitter; in a healthy run
    this line never appears. }
  FrameMs := GetTickCount64 - TStart;
  if FrameMs >= 250 then
    Logger.Info(Format('[FREEZE-DIAG] HEAVY FRAME %d ms — '
      + 'inherited=%d ms physics=%d ms world=%.0f BLE=%.0f relay=%.0f labels=%.0f total=%.0f',
      [FrameMs, InheritedMs, PhysicsMs,
       DtWorld, DtBLE, DtRelay, DtLabels, DtTotal]));
  FreezeDiagSetLocation('TViewPlay.Update: returned (between frames)');
  { The public raw timer covers the complete Update, including diagnostics;
    the earlier T5 timestamp remains the logical section breakdown. }
  FFrameLastUpdateMs:=TimerSeconds(Timer,T0)*1000;
  FProf_FrameTotal:=FProf_FrameTotal*(1-ProfileBlend)+FFrameLastUpdateMs*ProfileBlend;
  except
    on E: Exception do
    begin
      { Caught anything bubbling out of Update — physics, stream, BLE.
        Write to the direct file FIRST (immediate FlushFileBuffers, so
        the line survives a process crash), then to Logger.Info, then
        RE-RAISE so the host's default handler sees it and the process
        terminates with its normal crash report. Swallowing would mask
        the bug while leaving the app in a corrupted state. }
      FreezeDiagWriteFmt('EXCEPTION in TViewPlay.Update: %s — %s',
        [E.ClassName, E.Message]);
      try
        Logger.Info(Format('[FREEZE-DIAG] EXCEPTION in TViewPlay.Update: %s — %s',
          [E.ClassName, E.Message]));
      except end;
      raise;
    end;
  end;
end;

procedure TViewPlay.ApplyCameraMode(KeepTouch:Boolean);
var P,D,U:TVector3;
begin
  FCameraDragging:=False;
  if (FTouchControls<>nil)and not KeepTouch then FTouchControls.Reset;
  if FFreeCam<>nil then FFreeCam.ResetMovement;
  ThirdPersonNavigation.MouseLook:=False;
  if FTravelMode=travelFlight then FCameraMode:=pcmFree;
  case FCameraMode of
    pcmCinematic:
      begin
        if Assigned(FCinematicCam) then FCinematicCam.Enabled := True;
        { Change ownership immediately: navigation must not write one more
          camera frame before the cinematic controller takes over. }
        ThirdPersonNavigation.Avatar := nil;
        ThirdPersonNavigation.Exists := False;
      end;
    pcmThirdPerson:
      begin
        if Assigned(FCinematicCam) then FCinematicCam.Enabled := False;
        if (FTravelMode=travelWalk)and(FWalkingCam<>nil)then begin
          ThirdPersonNavigation.Avatar:=nil;
          ThirdPersonNavigation.Exists:=False;
          if FWalkingCam.Ready and(AvatarTransform<>nil)then begin
            MainViewport.Camera.GetView(P,D,U);
            FWalkingCam.Resume(AvatarTransform.Translation,AvatarTransform.Direction,P,D);
          end;
          ApplyWalkingCameraFrame(0);
        end else begin
          ThirdPersonNavigation.Avatar := SceneAvatar;
          ThirdPersonNavigation.Exists := True;
        end;
      end;
    pcmFree:
      begin
        if Assigned(FCinematicCam) then FCinematicCam.Enabled := False;
        { Полностью отключаем follow-навигацию, чтобы она не перехватывала
          WASD и не двигала камеру; камерой правит FFreeCam в Update(). }
        ThirdPersonNavigation.Avatar := nil;
        ThirdPersonNavigation.Exists := False;
        FCameraDragging := False;
        { Заводим свободную камеру из ТЕКУЩЕГО вида — вход в режим без рывка. }
        if Assigned(FFreeCam) and Assigned(MainViewport) then
          FFreeCam.Camera := MainViewport.Camera;
      end;
  end;
end;

procedure TViewPlay.CycleCameraMode;
begin
  if FTravelMode=travelFlight then Exit;
  if FFreeExplore then begin
    if FCameraMode=pcmFree then begin
      SetCameraMode(pcmThirdPerson);
      if FTravelMode<>travelWalk then SetChaseCamera(True,4.5,2,0,1);
    end
    else SetCameraMode(pcmFree);
    Exit;
  end;
  case FCameraMode of
    pcmCinematic:   SetCameraMode(pcmThirdPerson);
    pcmThirdPerson: SetCameraMode(pcmFree);
    pcmFree:        SetCameraMode(pcmCinematic);
  end;
end;

procedure TViewPlay.SetCameraMode(const AMode: TPlayCameraMode);
begin
  { An explicit camera choice takes over at the displayed frame, even
    when reselecting free view. FinishSimCameraReplay would jump to the
    recording end and restore a future shot and random seed. Keep the
    track intact so the next seek can still replay the original view. }
  FSimCameraReplaying:=False;
  FChaseCamActive:=False;
  FCameraMode:=AMode;
  ApplyCameraMode;
end;

procedure TViewPlay.SetChaseCamera(AActive: Boolean;
  ADistance: Single; AHeight: Single; ASide: Single; AAimHeight: Single);
begin
  FSimCameraReplaying:=False;
  { 0 = top-down over avatar centre (see ApplyChaseCameraFrame). }
  ADistance:=EnsureRange(ADistance,-200.0,200.0);
  if AHeight < -20 then AHeight := -20; { diagnostic underside view }
  if AHeight > 80 then AHeight := 80;
  if (FChaseCamActive<>AActive) or (FChaseDist<>ADistance) or
     (FChaseHeight<>AHeight) or (FChaseSide<>ASide) then FPeopleLens.Ready:=False;
  FChaseDist := ADistance;
  FChaseHeight := AHeight;
  FChaseSide := ASide;
  FChaseAimHeight := AAimHeight;
  if not FChaseCamActive or not AActive then FChaseTracking:=Default(TCameraTrackingState);
  FChaseCamActive := AActive;
  if AActive then
  begin
    { Detach ring cameras so they don't fight the chase pose. }
    if Assigned(FCinematicCam) then
      FCinematicCam.Enabled := False;
    if Assigned(ThirdPersonNavigation) then
    begin
      ThirdPersonNavigation.Avatar := nil;
      ThirdPersonNavigation.Exists := False;
    end;
    ApplyChaseCameraFrame;
  end
  else
    ApplyCameraMode;   { restore cinematic/thirdperson/free }
end;

function TViewPlay.ChaseCameraActive: Boolean;
begin
  Result := FChaseCamActive;
end;

function TViewPlay.ChaseCameraDistance: Single;
begin
  Result := FChaseDist;
end;

function TViewPlay.ChaseCameraHeight: Single;
begin
  Result := FChaseHeight;
end;

procedure TViewPlay.SetLeanSteerTest(AActive: Boolean;
  ALeanAmpDeg: Single; ASteerAmpDeg: Single; APeriodS: Single);
begin
  FLeanTestActive := AActive;
  if ALeanAmpDeg > 0 then FLeanTestLeanAmpDeg := ALeanAmpDeg;
  if ASteerAmpDeg >= 0 then FLeanTestSteerAmpDeg := ASteerAmpDeg;
  if APeriodS > 0.2 then FLeanTestPeriodS := APeriodS;
  if not AActive then
  begin
    FLeanTestPhase := 0;
    FLeanTestLastLean := 0;
    FLeanTestLastSteer := 0;
    if Assigned(FBikeInstance) then
      FBikeInstance.SteerAngleDeg := 0;
  end;
end;

function TViewPlay.LeanSteerTestActive: Boolean;
begin
  Result := FLeanTestActive;
end;

function TViewPlay.LeanSteerTestLastLeanDeg: Single;
begin
  Result := FLeanTestLastLean;
end;

function TViewPlay.LeanSteerTestLastSteerDeg: Single;
begin
  Result := FLeanTestLastSteer;
end;

procedure TViewPlay.ApplyLeanSteerTestFrame(const SecondsPassed: Single);
var
  Lean, Steer, PitchRad, RollRad: Single;
  BaseRotation, PitchRotation, RollRotation, FinalRotation: TQuaternion;
  AxisAngle: TVector4;
  Sc: TCastleScene;
begin
  if SecondsPassed > 0 then
    FLeanTestPhase := FLeanTestPhase + SecondsPassed;
  if FLeanTestPeriodS > 0.2 then
  begin
    if FLeanTestPhase > FLeanTestPeriodS then
      FLeanTestPhase := FLeanTestPhase - FLeanTestPeriodS
        * Trunc(FLeanTestPhase / FLeanTestPeriodS);
    Lean := FLeanTestLeanAmpDeg
      * Sin(2.0 * Pi * FLeanTestPhase / FLeanTestPeriodS);
    Steer := FLeanTestSteerAmpDeg
      * Sin(2.0 * Pi * FLeanTestPhase / FLeanTestPeriodS);
  end
  else
  begin
    Lean := 0;
    Steer := 0;
  end;
  FLeanTestLastLean := Lean;
  FLeanTestLastSteer := Steer;

  { Bars / SteerRot — same path as ApplySteerFromPhysics. }
  if Assigned(FBikeInstance) then
    FBikeInstance.SteerAngleDeg := Steer;

  { Body roll — force state then re-apply Scene.Rotation (same as
    TCustomActorPhysics.ApplyModelRotation). Physics may have zeroed lean
    this frame because speed/curvature are zero while standing still. }
  if HasActiveState then
  begin
    FActiveAvatarAgent.State.CurrentTurnAngle := Lean;
    FActiveAvatarAgent.State.TargetTurnAngle := Lean;
  end;
  Sc := SceneAvatar;
  if Sc = nil then Exit;
  BaseRotation := QuatFromAxisAngle(Vector3(0, 1, 0), ModelBaseYRotation);
  PitchRad := 0;
  if HasActiveState then
    PitchRad := DegToRad(-FActiveAvatarAgent.State.CurrentModelPitch);
  RollRad := DegToRad(Lean);
  PitchRotation := QuatFromAxisAngle(Vector3(1, 0, 0), PitchRad);
  RollRotation := QuatFromAxisAngle(Vector3(0, 0, 1), RollRad);
  FinalRotation := RollRotation * PitchRotation * BaseRotation;
  AxisAngle := FinalRotation.ToAxisAngle;
  Sc.Rotation := AxisAngle;
end;

function TViewPlay.WalkingCameraActive:Boolean;
begin
  Result:=(FTravelMode=travelWalk)and(FCameraMode=pcmThirdPerson)and
    not FChaseCamActive and(FWalkingCam<>nil);
end;

procedure TViewPlay.ApplyWalkingCameraFrame(const Dt:Single);
var P:TVector3;Speed:Single;
begin
  if not WalkingCameraActive or(AvatarTransform=nil)or(MainViewport=nil)or
    (MainViewport.Camera=nil)then Exit;
  Speed:=0;
  if HasActiveState then Speed:=FActiveAvatarAgent.State.CurrentSpeed;
  FWalkingCam.Update(AvatarTransform.Translation,AvatarTransform.Direction,Speed,Dt);
  P:=FWalkingCam.Position;
  if FCinematicCam<>nil then FCinematicCam.ClampCameraAboveGround(P);
  FWalkingCam.LiftAboveGround(P.Y);
  MainViewport.Camera.SetView(FWalkingCam.Position,FWalkingCam.Direction,Vector3(0,1,0));
end;

{ Run last, after both the upward terrain clamp and the people clearance.
  The replay records the resulting safe frame. The camera controller keeps
  its original shot, including orbit, so leaving a portal restores it. }
procedure TViewPlay.KeepCameraInTunnel;
var Agent:TPhysicalAgent;N:Integer;P,D,U:TVector3;
begin
  if (FOsmStreaming=nil) or not FOsmStreaming.Active or
     (MainViewport=nil) or (MainViewport.Camera=nil) or not HasActiveState or
     ((FCameraMode=pcmFree) and not FChaseCamActive and not WalkingCameraActive) then Exit;
  Agent:=FActiveAvatarAgent;
  if (not FChaseCamActive) and Assigned(FCinematicCam) and FCinematicCam.Enabled and
     (RiderAgent(FCameraLocalIndex)<>nil) then Agent:=RiderAgent(FCameraLocalIndex);
  if (Agent=nil) or (Agent.State=nil) then Exit;
  if (FOsmStreaming.Session=nil) or (FOsmStreaming.Session.Map=nil) then Exit;
  FOsmStreaming.Session.Map.NearbyTunnelRoads(Agent.State.WorldPosition,TunnelCameraRadius,FTunnelCameraRoads,N);
  if N=0 then Exit;
  MainViewport.Camera.GetView(P,D,U);
  if FitTunnelCamera(FTunnelCameraRoads,N,Agent.State.WorldPosition,Agent.State.ForwardDir,P,D,U) then
    MainViewport.Camera.SetView(P,D,U)
end;

procedure TViewPlay.ProtectFollowLens(Dt:Single);
var
  Lens:TPeopleLensPath;
  P,D,U,Aim,V:TVector3;
  Shot:Cardinal;
  Lift:Single;
  I:Integer;
  procedure OfferBot(Bot:TLocalBotAgent);
  begin
    if (Bot=nil)or not Bot.Visible or not Bot.Spawned or Bot.StartGroundPending or
       (Bot.Actor=nil)or(Bot.Actor.Transform=nil)or not Bot.Actor.Transform.Exists then Exit;
    Lens.Offer(Bot.Actor.Transform.Translation,Bot.Actor.Transform.Direction,
      Bot.State.CurrentSpeed,1.88,Bot.State.Walking);
  end;
begin
  { Only tracked views. Free flight, diagnostic views and manual orbit
    have their own camera controls. Recorded views already include the lift. }
  if not FPerfRiders or not HasActiveState or (AvatarTransform=nil) or
     (MainViewport=nil) or (MainViewport.Camera=nil) or
     (FChaseCamActive and (ChaseLooksDown(FChaseDist,FChaseSide) or (FChaseHeight<0))) or
     (not FChaseCamActive and ((FCinematicCam=nil) or not FCinematicCam.Enabled)) then begin
    FPeopleLens.Ready:=False;
    Exit;
  end;
  MainViewport.Camera.GetView(P,D,U);
  if Abs(D.Y)>0.96 then begin FPeopleLens.Ready:=False;Exit end;
  Shot:=0;
  if not FChaseCamActive then Shot:=FCinematicCam.ShotSerial;
  V:=FActiveAvatarAgent.State.ForwardDir*FActiveAvatarAgent.State.CurrentSpeed;
  Aim:=P+D*EnsureRange((AvatarTransform.Translation+Vector3(0,1,0)-P).Length,2.0,12.0);
  if not FChaseCamActive then FCinematicCam.LensMotion(V,Aim);
  Lens.Start(FPeopleLens,P,V,Dt,Shot,FChaseCamActive);
  if FAmbientPeople<>nil then FAmbientPeople.OfferCameraPeople(Lens);
  if FVehicleTraffic<>nil then FVehicleTraffic.OfferCameraVehicles(Lens);
  { Cinematic shots already sweep riders in KeepLensOutsideRiders. }
  if FChaseCamActive then begin
    if FBotAgents<>nil then for I:=0 to FBotAgents.Count-1 do
      OfferBot(TLocalBotAgent(FBotAgents[I]));
    if FLocalBots<>nil then OfferBot(FLocalBots.CrossAgent);
    for I:=1 to High(FLocalRiders) do with FLocalRiders[I] do
      if not Ended and (Agent<>nil) and (Agent.State<>nil) then
        Lens.Offer(Agent.State.WorldPosition,Agent.State.ForwardDir,Agent.State.CurrentSpeed,1.88,Agent.State.Walking);
    if FRemoteRiders<>nil then begin
      FRemoteRiders.GetNearbyCameraRiders(P,28,FNearbyBuf,FNearbyBufCount);
      for I:=0 to FNearbyBufCount-1 do with FNearbyBuf[I] do
        Lens.Offer(Position,Direction,Speed,1.88,False);
    end;
  end;
  Lift:=Lens.Resolve(FPeopleLens,Dt);
  if Lift<=0 then Exit;
  if FChaseCamActive then
    Aim:=FChaseTracking.Position+Vector3(0,FChaseAimHeight,0);
  P.Y:=P.Y+Lift;
  D:=Aim-P;
  if D.LengthSqr>0.00001 then MainViewport.Camera.SetView(P,D.Normalize,U);
end;

procedure TViewPlay.ApplyChaseCameraFrame(Dt:Single);
var
  TPos, Fwd, Side, Up, P, LookAt, Dir: TVector3;
  Cam: TCastleCamera;
  Speed,Pitch:Single;
begin
  if (not FChaseCamActive) or (MainViewport = nil) or (MainViewport.Camera = nil) then
    Exit;
  if AvatarTransform = nil then Exit;
  Cam := MainViewport.Camera;
  Speed:=0;if HasActiveState then Speed:=FActiveAvatarAgent.State.CurrentSpeed;
  UpdateCameraTracking(FChaseTracking,AvatarTransform.Translation,AvatarTransform.Direction,Speed,Dt);
  TPos := FChaseTracking.Position;
  Fwd := CameraTrackingDirection(FChaseTracking);
  Fwd.Y := 0;
  if Fwd.Length > 0.001 then Fwd := Fwd.Normalize
  else Fwd := Vector3(0, 0, 1);
  Up := Vector3(0, 1, 0);
  Side := TVector3.CrossProduct(Fwd, Up);
  if Side.Length > 0.001 then Side := Side.Normalize
  else Side := Vector3(1, 0, 0);

  if ChaseLooksDown(FChaseDist,FChaseSide) then
  begin
    { Top-down over avatar centre: bars yaw is obvious in plan view.
      Camera Up = rider forward so the bike always points "up" on screen. }
    P := TPos + Up * FChaseHeight + Side * FChaseSide;
    if (FChaseHeight>=0) and Assigned(FCinematicCam) then
      FCinematicCam.ClampCameraAboveGround(P);
    { Aim slightly below the camera so SetView stays well-defined; pure
      -Y look with Up=Fwd keeps north = rider heading. }
    Cam.SetView(P, Vector3(0, -1, 0), Fwd);
    Exit;
  end;

  { The same stabilised subject and ground clamp apply on both sides. }
  P := TPos - Fwd * FChaseDist + Up * FChaseHeight + Side * FChaseSide;
  if (FChaseHeight>=0) and Assigned(FCinematicCam) then
    FCinematicCam.ClampCameraAboveGround(P);
  LookAt := TPos + Vector3(0, FChaseAimHeight, 0);
  Dir := LookAt - P;
  if Dir.Length < 1e-4 then Dir := Fwd
  else Dir := Dir.Normalize;
  if FFreeExplore and(FTravelMode=travelBicycle)and Assigned(FCinematicCam)then begin
    Pitch:=0;if HasActiveState then Pitch:=FActiveAvatarAgent.State.CurrentModelPitch;
    FCinematicCam.FrameFollowView(P,Dir,TPos,Fwd,Pitch);
  end;
  Cam.SetView(P, Dir, Up);
end;

function TViewPlay.Release(const Event: TInputPressRelease): Boolean;
var EndDrag:Boolean;
begin
  // Clear first: UI may consume release after the drag crosses a control.
  EndDrag:=FCameraDragging and Event.IsMouseButton(FCameraDragButton);
  if EndDrag then FCameraDragging:=False;
  Result:=inherited Release(Event) or EndDrag;
end;

function TViewPlay.Motion(const Event: TInputMotion): Boolean;
var Delta:TVector2;
begin
  if not (FCameraDragButton in Event.Pressed) then FCameraDragging:=False;
  Result:=inherited Motion(Event);
  if Result then Exit;
  if not FCameraDragging or (Event.FingerIndex<>0) or not Container.Focused then Exit;
  Delta:=Event.Position-Event.OldPosition;
  if (FCameraMode=pcmFree) and Assigned(FFreeCam) then
    FFreeCam.MouseDragRotate(Delta.X,Delta.Y)
  else if (FCameraMode=pcmThirdPerson) and Assigned(FCamera) then
    FCamera.DragRotate(Delta,FActiveAvatarAgent)
  else Exit;
  Result:=True;
end;

function TViewPlay.Press(const Event: TInputPressRelease): Boolean;
  function AvatarRayCast: TCastleTransform;
  var
    RayResult: TRayCastResult;
  begin
    Result := nil;
    if not Assigned(MainViewport) then Exit;
    if not Assigned(AvatarTransform) then Exit;
    RayResult := MainViewport.Items.PhysicsRayCast(
      AvatarTransform.Translation,
      AvatarTransform.Direction
    );
    Result := RayResult.Transform;
  end;
var
  Hit: TCastleTransform;
  Enemy: TEnemy;
  Command:TRideCommand;
begin
  Result := inherited;
  if Result then Exit;
  { The configured interval shortcut has priority during a workout. Otherwise
    PageDown would be swallowed by virtual gearing even with ERG active. }
  if(Container.ForceCaptureInput=nil)and MatchRideCommand(Event,Command)then begin
    if Command=rcFocus then begin ClickTrainingFocus(nil);Exit(True);end;
    if ExecuteRideCommand(Command)then Exit(True);
  end;

  if (Container.ForceCaptureInput=nil)and(FTravelMode=travelBicycle)and
    (Event.IsKey(keyPageUp)or Event.IsKey(keyPageDown))and(DeviceService<>nil)and
    Settings.GetVirtualGearingEnabled then begin
    if not DeviceService.TrainerErgActive then begin
      if Event.IsKey(keyPageUp)then DeviceService.ShiftVirtualGear(1)
      else DeviceService.ShiftVirtualGear(-1);
    end;
    Exit(True);
  end;
  if (FTravelMode=travelBicycle) and (FCameraMode<>pcmFree) and
    (Container.ForceCaptureInput=nil) and (Event.EventType=itKey) and
    (Event.Key in [keyW,keyS,keyArrowUp,keyArrowDown,keyEqual,keyMinus,keyNumpadPlus,keyNumpadMinus]) then Exit(True);
  if FFreeExplore and (Event.EventType=itKey) and
    (Event.Key in [keyW,keyS,keyA,keyD,keyArrowUp,keyArrowDown,keyArrowLeft,keyArrowRight,
      keyEqual,keyMinus,keyNumpadPlus,keyNumpadMinus]) then Exit(True);
  if FSimCameraReplaying and (Container.ForceCaptureInput=nil) then
  begin
    if (FCameraMode=pcmFree) and
      (Event.IsMouseButton(buttonLeft) or (Event.MouseWheel<>mwNone) or
       ((Event.EventType=itKey)and(Event.Key in [keyW,keyA,keyS,keyD,keyQ,keyE,
         keyArrowLeft,keyArrowRight,keyArrowUp,keyArrowDown]))) then
      SetCameraMode(pcmFree)
    else if Event.IsMouseButton(buttonRight) and
      (FCameraMode in [pcmFree,pcmThirdPerson]) then SetCameraMode(FCameraMode);
  end;

  if Event.IsMouseButton(buttonLeft) then
  begin
    if FCameraMode = pcmFree then
    begin
      FCameraDragging := True;
      FCameraDragButton:=buttonLeft;
      Exit(True);
    end;
    PlayShootSound;
    Hit := AvatarRayCast;
    if (Hit <> nil) and (Hit.FindBehavior(TEnemy) <> nil) then
    begin
      Enemy := Hit.FindBehavior(TEnemy) as TEnemy;
      Enemy.Hurt;
    end;
    Exit(true);
  end;

  if Event.IsMouseButton(buttonRight) then
  begin
    if FCameraMode in [pcmThirdPerson,pcmFree] then
    begin FCameraDragging:=True; FCameraDragButton:=buttonRight end;
    Exit(true);
  end;

  { Колесо — наезд/отъезд вдоль взгляда, только в свободном режиме. }
  if (Event.MouseWheel <> mwNone) and (FCameraMode = pcmFree) then
  begin
    if Assigned(FFreeCam) then
      FFreeCam.WheelDolly(Event.MouseWheelScroll);
    Exit(true);
  end;

  if Event.IsKey(keyEscape) then
  begin
    {$ifdef ANDROID}
    if (VerticalGroup1<>nil)and VerticalGroup1.Exists then begin
      MinimizeRidePanel(nil);Exit(True);
    end;
    {$endif}
    OpenMenu;
    Exit(True);
  end;

  { Physical L also works with a Russian keyboard layout. UI edit controls
    receive the key first through inherited Press above. }
  if Event.IsKey(keyL) and (Container.CurrentFrontView = Self) and VeloSite.IsAuthorized and
    VeloSite.HasCachedProfile and VeloSite.CachedProfile.IsAdmin then
  begin
    FAdminPanelsHidden := not FAdminPanelsHidden;
    UpdateAdminPanels;
    RefreshSimPlayer;
    Exit(True);
  end;

  { C = следующий режим камеры в кольце: cinematic → third-person → free → … }
  if Event.IsKey(keyC) then
  begin
    CycleCameraMode;
    Exit(true);
  end;

  { V = next cinematic camera mode; когда кинематик не активен —
    цикл режимов FPS (vsync → uncapped → cap 30), как V в Osm3dStudio. }
  if Event.IsKey(keyV) then
  begin
    if FSimCameraReplaying and (FCameraMode=pcmCinematic) then
      SetCameraMode(pcmCinematic);
    if Assigned(FCinematicCam) and FCinematicCam.Enabled then begin
      if FLocalCamera<>nil then FLocalCamera.BeginManualShot(FCinematicCam,FLocalCameraAgents);
      FCinematicCam.NextMode;
    end else
      CycleGameFpsMode;
    Exit(true);
  end;

  { B = bypass/restore screen post-processing for a before/after comparison. }
  if Event.IsKey(keyB) then
  begin
    if Assigned(FScreenFX) then
    begin
      FScreenFX.Enabled := not FScreenFX.Enabled;
      UpdateFxButtonColors;
    end;
    Exit(true);
  end;

  if Event.IsKey(keyP) then
  begin
    if Assigned(FActivePlayerController) then
      FActivePlayerController.ToggleAutoMove;
    Exit(true);
  end;

  { O = path wobble on/off: periodic L/R carrot sway (meters) so lean+bars
    are obvious while riding. Same live globals as MCP path.wobble / CLI. }
  if Event.IsKey(keyO) then
  begin
    if PathTestWobbleIsEnabled then
    begin
      PathTestWobbleConfigure(False);
      Logger.Info('[PATH] key O: path wobble OFF');
    end
    else
    begin
      PathTestWobbleConfigure(True, 2.5, 6.0);
      Logger.Info(Format(
        '[PATH] key O: path wobble ON (±%.1f m @ %.1f s)',
        [PathTestWobbleGetAmplitudeM, PathTestWobbleGetPeriodS]));
    end;
    Exit(true);
  end;

  if Event.IsKey(keyR) then
  begin
    StopMoving;
    InitializeAtStart;
    Exit(true);
  end;

  if Event.IsKey(keyD) then
  begin
    { В свободном режиме D — это строф вправо (читается покадрово через
      Container.Pressed). Гасим фронт нажатия, чтобы он попутно не
      переключал отладочные коллайдеры. }
    if (FCameraMode <> pcmFree) and HasActiveState then
      FActiveAvatarAgent.ToggleDebugSpheres;
    Exit(true);
  end;

  if Event.IsKey(keyF1) then
  begin
    if HasActiveState then
    begin
      StopMoving;
      FActiveAvatarAgent.RecreatePhysics(pmKinematicCurrent);
      ApplyWheelProbeFromBike;
      FActiveAvatarAgent.Initialize;
      InitializeAtStart;
    end;
    Exit(true);
  end;

  if Event.IsKey(keyF2) then
  begin
    if HasActiveState then
    begin
      StopMoving;
      FActiveAvatarAgent.RecreatePhysics(pmEngineRigidBody);
      ApplyWheelProbeFromBike;
      FActiveAvatarAgent.Initialize;
      InitializeAtStart;
    end;
    Exit(true);
  end;

  if Event.IsKey(keyF9) then
  begin
    ActivateOfflineMode;
    Exit(true);
  end;

  if Event.IsKey(keyF10) then
  begin
    ActivateLoopbackDualWorld;
    Exit(true);
  end;

  if Event.IsKey(keyF11) then
  begin
    RestartLoopbackDualWorld;
    Exit(true);
  end;

  if Event.IsKey(keyF12) then
  begin
    if Assigned(FLoopbackSession) then
      FLoopbackSession.ToggleVisualMode;
    Exit(true);
  end;

  if Event.IsKey(keyNumpadPlus) or Event.IsKey(keyEqual) then
  begin
    if Assigned(DeviceService) and DeviceService.IsSimulationActive then
      Exit(true);
    if Assigned(FActivePlayerController) and HasActiveState then
    begin
      FActiveAvatarAgent.State.AppliedPowerWatts := FActiveAvatarAgent.State.AppliedPowerWatts + PowerStep;
      if FActiveAvatarAgent.State.AppliedPowerWatts > MaxPower then
        FActiveAvatarAgent.State.AppliedPowerWatts := MaxPower;

      FActivePlayerController.SetDesiredPower(FActiveAvatarAgent.State.AppliedPowerWatts);

      if Assigned(SliderPower) then
        SliderPower.Value := FActiveAvatarAgent.State.AppliedPowerWatts;
    end;
    Exit(true);
  end;

  { ── Terrain texture cycling with ' \ ── }
  if Event.IsKey(keyApostrophe) then
  begin
    if Assigned(FTerrainTextureFolders) and (FTerrainTextureFolders.Count > 0) then
    begin
      Dec(FTerrainTextureIndex);
      if FTerrainTextureIndex < -1 then
        FTerrainTextureIndex := FTerrainTextureFolders.Count - 1;
      if FTerrainTextureIndex = -1 then
      begin
        SceneLevel.Exists := False;
        Logger.Info('[Terrain] ' + 'Terrain HIDDEN');
      end else begin
        SceneLevel.Exists := True;
        ApplyTerrainTextureByIndex(FTerrainTextureIndex);
      end;
    end;
    Exit(true);
  end;

  if Event.IsKey(keyBackSlash) then
  begin
    if Assigned(FTerrainTextureFolders) and (FTerrainTextureFolders.Count > 0) then
    begin
      Inc(FTerrainTextureIndex);
      if FTerrainTextureIndex >= FTerrainTextureFolders.Count then
        FTerrainTextureIndex := -1;
      if FTerrainTextureIndex = -1 then
      begin
        SceneLevel.Exists := False;
        Logger.Info('[Terrain] ' + 'Terrain HIDDEN');
      end else begin
        SceneLevel.Exists := True;
        ApplyTerrainTextureByIndex(FTerrainTextureIndex);
      end;
    end;
    Exit(true);
  end;

  if Event.IsKey(keyNumpadMinus) or Event.IsKey(keyMinus) then
  begin
    if Assigned(DeviceService) and DeviceService.IsSimulationActive then
      Exit(true);
    if Assigned(FActivePlayerController) and HasActiveState then
    begin
      FActiveAvatarAgent.State.AppliedPowerWatts := FActiveAvatarAgent.State.AppliedPowerWatts - PowerStep;
      if FActiveAvatarAgent.State.AppliedPowerWatts < MinPower then
        FActiveAvatarAgent.State.AppliedPowerWatts := MinPower;

      FActivePlayerController.SetDesiredPower(FActiveAvatarAgent.State.AppliedPowerWatts);

      if Assigned(SliderPower) then
        SliderPower.Value := FActiveAvatarAgent.State.AppliedPowerWatts;
    end;
    Exit(true);
  end;
end;

procedure TViewPlay.PlayShootSound;
begin
  SoundEngine.Play(SoundEngine.SoundFromName('shoot_sound'));
end;

procedure TViewPlay.ChangePower(Sender: TObject);
begin
  if Assigned(DeviceService) and DeviceService.IsSimulationActive then
    Exit;
  if Assigned(SliderPower) and Assigned(FActivePlayerController) and HasActiveState then
  begin
    FActiveAvatarAgent.State.AppliedPowerWatts := SliderPower.Value;
    FActivePlayerController.SetDesiredPower(SliderPower.Value);
  end;
end;

{ ── Sim player widget ─────────────────────────────────────────────── }

procedure TViewPlay.ClearSimReplay;
begin
  FinishSimCameraReplay;
  FSimCameraShotSerial:=0;
  FSimCameraViewTime:=-1;
  if FSimHistory<>nil then FSimHistory.Clear;
  FSimAccountedUntil:=0;
  if Assigned(DeviceService) then FSimLoopSerial:=DeviceService.SimLoopSerial;
  if Assigned(MainViewport) then MainViewport.Items.TimeScale:=1;
  WindSetPlaybackTime(-1);
  CompositeShaderSetPlaybackTime(-1);
  if GFpsSimFrameHold then begin GFpsSimFrameHold:=False; ApplyGameFpsMode end;
end;

procedure TViewPlay.ShowSimCameraFrame(const Frame: TSimCameraFrame);
begin
  FSimCameraViewTime:=Frame.Seconds;
  FCameraMode:=TPlayCameraMode(Frame.CameraMode);
  FChaseCamActive:=Frame.Chase;
  FCameraDragging:=False;
  ThirdPersonNavigation.MouseLook:=False;
  ThirdPersonNavigation.Avatar:=nil;
  ThirdPersonNavigation.Exists:=False;
  if Assigned(FCinematicCam) then
    FCinematicCam.ShowRecordedView(Frame.Position,Frame.Direction,Frame.Up,
      Frame.CinematicMode,Frame.PendingMode)
  else MainViewport.Camera.SetView(Frame.Position,Frame.Direction,Frame.Up);
  if Frame.FieldOfView>0 then MainViewport.Camera.Perspective.FieldOfView:=Frame.FieldOfView;
end;

procedure TViewPlay.FinishSimCameraReplay;
var Frame: TSimCameraFrame;
begin
  if not FSimCameraReplaying then Exit;
  FSimCameraReplaying:=False;
  if (FSimHistory=nil) or (FSimHistory.CameraTrack.Count=0) then Exit;
  Frame:=FSimHistory.CameraTrack.Last;
  FSimCameraViewTime:=Frame.Seconds;
  FCameraMode:=TPlayCameraMode(Frame.CameraMode);
  FChaseCamActive:=Frame.Chase;
  FChaseDist:=FSimHistory.CameraEndChase.X;
  FChaseHeight:=FSimHistory.CameraEndChase.Y;
  FChaseSide:=FSimHistory.CameraEndChase.Z;
  FChaseAimHeight:=FSimHistory.CameraEndChase.W;
  ApplyCameraMode;
  if Assigned(FCinematicCam) then FCinematicCam.RestoreReplay(FSimHistory.CameraEndState);
  FChaseTracking:=FSimHistory.CameraEndChaseTracking;
  FPeopleLens:=FSimHistory.CameraEndPeopleLens;
  MainViewport.Camera.SetView(Frame.Position,Frame.Direction,Frame.Up);
  if Frame.FieldOfView>0 then MainViewport.Camera.Perspective.FieldOfView:=Frame.FieldOfView;
  FSimCameraShotSerial:=FSimHistory.CameraEndState.ShotSerial;
  RandSeed:=FSimHistory.CameraEndSeed;
end;

function TViewPlay.ReplaySimCamera(var CameraDt: Single): Boolean;
var Frame: TSimCameraFrame; Time: Double;
begin
  Result:=False;
  if not FSimCameraReplaying or (FSimHistory=nil) or FKeyboardPowerActive or
    (FTravelMode<>travelBicycle) then Exit;
  Time:=DeviceService.SimPositionSec;
  if DeviceService.IsSimulationActive and FSimHistory.CameraTrack.Sample(Time,Frame) then begin
    ShowSimCameraFrame(Frame); Exit(True);
  end;
  { Cross the recording boundary with only the unrecorded part of this
    frame's delta, continuing the saved shot and its original timer. }
  CameraDt:=Math.Min(CameraDt,Math.Max(0.0,Time-FSimHistory.CameraTrack.Latest));
  FinishSimCameraReplay;
end;

procedure TViewPlay.CaptureSimCamera;
var Frame,Previous: TSimCameraFrame; State: TCameraReplayState; DT: Double;
begin
  if (FSimHistory=nil) or FSimCameraReplaying or RidePreparationHeld or
    FKeyboardPowerActive or(FTravelMode<>travelBicycle)or
    not HasActiveState or not DeviceService.IsSimulationActive then Exit;
  Frame:=Default(TSimCameraFrame);
  Frame.Seconds:=DeviceService.SimPositionSec;
  MainViewport.Camera.GetView(Frame.Position,Frame.Direction,Frame.Up);
  Frame.FieldOfView:=MainViewport.Camera.Perspective.FieldOfView;
  Frame.CameraMode:=Ord(FCameraMode); Frame.Chase:=FChaseCamActive;
  Frame.CinematicMode:=-1; Frame.PendingMode:=-1;
  State:=Default(TCameraReplayState);
  if Assigned(FCinematicCam) then begin
    State:=FCinematicCam.CaptureReplay;
    Frame.CinematicMode:=Ord(State.Shot.Mode);
    Frame.PendingMode:=FCinematicCam.PendingMode;
    Frame.CutBefore:=(FCameraMode=pcmCinematic) and (State.ShotSerial<>FSimCameraShotSerial);
  end;
  if FSimHistory.CameraTrack.Count>0 then begin
    Previous:=FSimHistory.CameraTrack.Last;
    DT:=Math.Max(0.0,Frame.Seconds-Previous.Seconds);
    { Explicit teleports in free/chase mode also must not become a fly-through. }
    Frame.CutBefore:=Frame.CutBefore or
      ((Frame.Position-Previous.Position).Length>Math.Max(8.0,DT*80)) or
      (TVector3.DotProduct(Frame.Direction,Previous.Direction)<0.5);
  end;
  if FSimHistory.CameraTrack.Append(Frame) then begin
    FSimCameraViewTime:=Frame.Seconds;
    FSimCameraShotSerial:=State.ShotSerial;
    FSimHistory.CameraEndState:=State;
    FSimHistory.CameraEndChase:=Vector4(FChaseDist,FChaseHeight,FChaseSide,FChaseAimHeight);
    FSimHistory.CameraEndChaseTracking:=FChaseTracking;
    FSimHistory.CameraEndPeopleLens:=FPeopleLens;
    FSimHistory.CameraEndSeed:=RandSeed;
  end;
end;

procedure TViewPlay.FinishMotionTrace;
var S: TPhysicsState; P, D, U, R: TVector3;
begin
  if not HasActiveState or (MotionTrace.Target <> Pointer(FActiveAvatarAgent)) then Exit;
  S := FActiveAvatarAgent.State;
  FActiveAvatarAgent.TracePosition(mtEnd);
  with MotionTrace do begin
    Row[4] := -1;
    if DeviceService.IsSimulationActive then Row[4] := DeviceService.SimPositionSec;
    Row[5] := S.SimulationTime;
    Row[6] := FActiveAvatarAgent.Path.Position.Segment;
    Row[7] := FActiveAvatarAgent.Path.Position.T;
    Row[8] := S.CurrentSpeed; Row[9] := S.CurrentRoadWidth;
    Row[10] := S.LaneOffset;
    Row[11] := FActiveAvatarAgent.Path.LastLaneOffsetM;
    Row[12] := FActiveAvatarAgent.Path.LastWobbleOffsetM;
    Row[13] := S.CumulativeDistance; Row[14] := S.AccumulatedTime;
    Row[15] := S.CurrentYawRad; Row[16] := S.CurrentModelPitch; Row[17] := S.CurrentTurnAngle;
    Row[18] := Ord(FActiveAvatarAgent.NetworkAuthority);
    Row[19] := Ord(FActiveAvatarAgent.PhysicsMode);
    Row[20] := Ord(FCameraMode)*10;
    if FChaseCamActive then Row[20] := 30
    else if Assigned(FCinematicCam) then Row[20] := Row[20]+Ord(FCinematicCam.Mode);
    if Assigned(FCinematicCam) then Row[21] := FCinematicCam.ShotSerial;
    Row[22] := Ord(FSimCameraReplaying);
    Row[28] := S.ForwardDir.X; Row[29] := S.ForwardDir.Y; Row[30] := S.ForwardDir.Z;
    Row[31] := S.MovementVelocity.X; Row[32] := S.MovementVelocity.Y; Row[33] := S.MovementVelocity.Z;
    R := FActiveAvatarAgent.Path.LastCarrotWorld;
    Row[34] := R.X; Row[35] := R.Y; Row[36] := R.Z;
    R := FActiveAvatarAgent.Path.RoadCenterAt(FActiveAvatarAgent.Path.Position);
    Row[37] := R.X; Row[38] := R.Y; Row[39] := R.Z;
    MainViewport.Camera.GetView(P,D,U);
    Row[40] := D.X; Row[41] := D.Y; Row[42] := D.Z;
    Row[43] := U.X; Row[44] := U.Y; Row[45] := U.Z;
    Row[46] := MainViewport.Camera.Perspective.FieldOfView;
    if FActiveAvatarAgent.Actor.Scene <> nil then begin
      R := FActiveAvatarAgent.Actor.Scene.WorldTranslation;
      Row[48] := R.X; Row[49] := R.Y; Row[50] := R.Z;
    end;
    if Assigned(FBikeInstance) and Assigned(FBikeInstance.RiderScene) then begin
      R := FBikeInstance.RiderWorldTransform.MultPoint(TVector3.Zero);
      Row[51] := R.X; Row[52] := R.Y; Row[53] := R.Z;
    end;
    R := FActiveAvatarAgent.Actor.Transform.Direction;
    Row[54] := R.X; Row[55] := R.Y; Row[56] := R.Z;
    R := FActiveAvatarAgent.Actor.Transform.Up;
    Row[57] := R.X; Row[58] := R.Y; Row[59] := R.Z;
  end;
end;

procedure TViewPlay.CaptureSimCheckpoint;
var C: TSimCheckpoint; I: Integer;
  procedure AddAgent(Ag: TPhysicalAgent);
  var N: Integer;
  begin
    if (Ag=nil) or (Ag.State=nil) or (Ag.Path=nil) then Exit;
    N:=Length(C.Agents); SetLength(C.Agents,N+1);
    C.Agents[N].Agent:=Ag;
    C.Agents[N].NetworkId:=Ag.NetworkId;
    C.Agents[N].PointCount:=Ag.Path.PointCount;
    C.Agents[N].State:=Ag.CaptureReplay;
  end;
begin
  if (FSimHistory=nil) or RidePreparationHeld or (not HasActiveState) or
    FKeyboardPowerActive or(FTravelMode<>travelBicycle)or
    (not DeviceService.IsSimulationActive) or (FActiveAvatarAgent.Path.PointCount<2) then Exit;
  if not FSimHistory.NeedsSample(DeviceService.SimPositionSec) then Exit;
  if FSimHistory.Count=0 then begin
    { Place the paused opening frame too: neither pose nor camera has had
      an advancing Update yet. Zero delta does not consume playback time. }
    if Assigned(FBikeInstance) then FBikeInstance.AnimateFrame(Single(0));
    if Assigned(FCinematicCam) then FCinematicCam.Update(0);
  end;
  C:=TSimCheckpoint.Create;
  try
    C.Seconds:=DeviceService.SimPositionSec;
    if Assigned(FLaneManager) then C.Lanes:=FLaneManager.CaptureReplay;
    AddAgent(FActiveAvatarAgent);
    if Assigned(FBotAgents) then
      for I:=0 to FBotAgents.Count-1 do AddAgent(TPhysicalAgent(FBotAgents[I]));
    if FLocalBots<>nil then C.LocalBots:=FLocalBots.CaptureReplay;
    if FAmbientPeople<>nil then C.Ambient:=FAmbientPeople.CaptureReplay;
    if Assigned(FBikeInstance) then begin C.HasBike:=True; C.Bike:=FBikeInstance.CaptureReplay end;
    if Assigned(FPoseManager) then begin C.HasPose:=True; C.Pose:=FPoseManager.CaptureReplay end;
    if Assigned(FCinematicCam) then begin C.HasCamera:=True; C.Camera:=FCinematicCam.CaptureReplay end;
    C.CameraMode:=Ord(FCameraMode);
    C.CameraChaseTracking:=FChaseTracking;
    C.PeopleLens:=FPeopleLens;
    if Assigned(FScreenFX) and FScreenFX.TripRunning then C.Trip:=FScreenFX.Trip.Motion;
    MainViewport.Camera.GetView(C.CameraPosition,C.CameraDirection,C.CameraUp);
    C.RandomSeed:=RandSeed;
    FSimHistory.Add(C);
  except C.Free; raise end;
end;

procedure TViewPlay.RestoreSimCheckpoint(var Seconds: Double);
var C: TSimCheckpoint; I,J: Integer; Ag: TPhysicalAgent; Frame: TSimCameraFrame;
begin
  if (FSimHistory=nil) or RidePreparationHeld then begin Seconds:=DeviceService.SimPositionSec; Exit end;
  C:=FSimHistory.Find(Seconds);
  if GameSound<>nil then GameSound.ResetContacts;
  FAudioSampleTimer:=0;
  if C=nil then begin Seconds:=0; Exit end;
  { A route replacement invalidates its indices. Do not restore old indices
    into a newly snapped or loaded path. }
  if not HasActiveState or (Length(C.Agents)=0) or
    (C.Agents[0].Agent<>FActiveAvatarAgent) or
    (C.Agents[0].PointCount<>FActiveAvatarAgent.Path.PointCount) then begin
    FSimHistory.Clear; Seconds:=DeviceService.SimPositionSec; Exit;
  end;
  for I:=0 to High(C.Agents) do begin
    Ag:=nil;
    if C.Agents[I].Agent=FActiveAvatarAgent then Ag:=FActiveAvatarAgent
    else if Assigned(FBotAgents) then
      for J:=0 to FBotAgents.Count-1 do
        if C.Agents[I].Agent=TPhysicalAgent(FBotAgents[J]) then begin Ag:=TPhysicalAgent(FBotAgents[J]); Break end;
    if (Ag<>nil) and (Ag.NetworkId=C.Agents[I].NetworkId) and
      (Ag.Path.PointCount=C.Agents[I].PointCount) then Ag.RestoreReplay(C.Agents[I].State);
  end;
  if Assigned(FActivePlayerController) then begin
    FActivePlayerController.SetDesiredPower(FActiveAvatarAgent.State.AppliedPowerWatts);
    FActivePlayerController.SetAutoMove(FActiveAvatarAgent.State.AutoMove);
  end;
  if C.HasPose and Assigned(FPoseManager) then FPoseManager.RestoreReplay(C.Pose);
  if HasActiveState then RideHistory.RebaseDistance(FActiveAvatarAgent.State.CumulativeDistance);
  if FLocalBots<>nil then FLocalBots.RestoreReplay(C.LocalBots);
  if FAmbientPeople<>nil then FAmbientPeople.RestoreReplay(C.Ambient);
  { Ambient motor traffic is regenerated around the restored riders. It has
    no FIT checkpoint, so old lane contacts must not rewind independently. }
  if FVehicleTraffic<>nil then FVehicleTraffic.Reset;
  if Assigned(FLaneManager) then begin
    FLaneManager.RestoreReplay(C.Lanes);
    if(C.LocalBots.CrossIdentity<>nil)and(FLocalBots<>nil)then
      FLaneManager.ReplaceRiderTag(C.LocalBots.CrossIdentity,Pointer(FLocalBots.CrossAgent));
  end;
  SyncRestoredTravel;
  if C.HasBike and Assigned(FBikeInstance) then FBikeInstance.RestoreReplay(C.Bike);
  FCameraMode:=TPlayCameraMode(C.CameraMode);
  ApplyCameraMode;
  if C.HasCamera and Assigned(FCinematicCam) then FCinematicCam.RestoreReplay(C.Camera);
  FChaseTracking:=C.CameraChaseTracking;
  FPeopleLens:=C.PeopleLens;
  if Assigned(FScreenFX) and FScreenFX.TripRunning then FScreenFX.Trip.Motion.Restore(C.Trip);
  MainViewport.Camera.SetView(C.CameraPosition,C.CameraDirection,C.CameraUp);
  RandSeed:=C.RandomSeed;
  Seconds:=C.Seconds;
  FSimCameraReplaying:=FSimHistory.CameraTrack.Sample(Seconds,Frame);
  if FSimCameraReplaying then ShowSimCameraFrame(Frame);
  WindSetPlaybackTime(Seconds);
  CompositeShaderSetPlaybackTime(Seconds);
  CompositeShaderTickAll(0);
end;

function TViewPlay.AdvanceSimFrame(RealSeconds: Single): Single;
var SimActive,Paused,HoldFrame: Boolean; CurSec,TotalSec: Integer;
begin
  Result:=RealSeconds;
  SimActive:=(FTravelMode=travelBicycle) and not FKeyboardPowerActive and
    Assigned(DeviceService) and DeviceService.IsSimulationActive;
  HoldFrame:=False;
  if SimActive then begin
    if FSimLoopSerial<>DeviceService.SimLoopSerial then ClearSimReplay;
    CaptureSimCheckpoint;
    if RidePreparationHeld then begin Result:=0; DeviceService.SimPublishCurrent end
    else Result:=DeviceService.SimAdvance(RealSeconds);
    if FSimLoopSerial<>DeviceService.SimLoopSerial then ClearSimReplay;
    WindSetPlaybackTime(DeviceService.SimPositionSec);
    CompositeShaderSetPlaybackTime(DeviceService.SimPositionSec);
    DeviceService.SimPlayerInfo(Paused,CurSec,TotalSec);
    HoldFrame:=(DeviceService.SimGetSpeed<=SimFrameSeconds+0.000001) and
      (not Paused) and (not RidePreparationHeld) and (Container.FrontView=Self);
  end else if GameVideoRecording then begin
    WindSetPlaybackTime(GameVideoWindTime);
    CompositeShaderSetPlaybackTime(GameVideoSurfaceTime);
  end else begin
    WindSetPlaybackTime(-1);
    CompositeShaderSetPlaybackTime(-1);
  end;
  if GFpsSimFrameHold<>HoldFrame then begin GFpsSimFrameHold:=HoldFrame; ApplyGameFpsMode end;
end;

procedure TViewPlay.BuildSimPlayer;
  function Button(const AName,Text: String; Click: TNotifyEvent): TCastleButton;
  begin
    Result:=TMenuButton.Create(FreeAtStop); Result.Name:=AName;
    BindUiText(Result,Text); Result.OnClick:=Click;
    Result.Anchor(vpTop,-6);
    Result.AutoSize:=False; Result.Height:=32;
    FSimPanel.InsertFront(Result);
  end;
begin
  FSimPanel:=TCastleRectangleControl.Create(FreeAtStop);
  FSimPanel.Name:='SimPlayer';
  FSimPanel.Color:=Vector4(0.05,0.05,0.10,0.88);
  FSimPanel.FullSize:=False;
  FSimPanel.Anchor(hpLeft,12); FSimPanel.Anchor(vpBottom,12);
  FSimPanel.Exists:=False; InsertFront(FSimPanel);
  FSimBtnReset:=Button('SimRestart','|<',@ClickSimReset);
  FSimBtnBack:=Button('SimBack','-5 s',@ClickSimBack);
  FSimBtnPause:=Button('SimPause','>',@ClickSimPause);
  FSimBtnStep:=Button('SimStep','>|',@ClickSimStep);
  FSimBtnSlow:=Button('SimSlower','<<',@ClickSimSlow);
  FSimBtnFwd:=Button('SimFaster','>>',@ClickSimFwd);
  FSimBtnReset.Tooltip:=UiText('Return to the start');
  FSimBtnBack.Tooltip:=UiText('Rewind 5 seconds');
  FSimBtnPause.Tooltip:=UiText('Pause / resume');
  FSimBtnStep.Tooltip:=UiText('Advance one frame (1/60 s)');
  FSimBtnSlow.Tooltip:=UiText('Slower, down to 1 frame/s');
  FSimBtnFwd.Tooltip:=UiText('Faster, up to 8x');
  FSimRate:=TCastleLabel.Create(FreeAtStop); FSimRate.Name:='SimRate';
  FSimRate.Color:=Vector4(0.9,0.9,0.9,1);
  FSimPanel.InsertFront(FSimRate);
  FSimTime:=TCastleLabel.Create(FreeAtStop); FSimTime.Name:='SimTime';
  FSimTime.Color:=Vector4(0.9,0.9,0.9,1);
  FSimTime.Anchor(hpRight,-10);
  FSimPanel.InsertFront(FSimTime);
  FSimSeek:=TCastleFloatSlider.Create(FreeAtStop); FSimSeek.Name:='SimSeek';
  FSimSeek.Min:=0; FSimSeek.Max:=1; FSimSeek.Value:=0;
  FSimSeek.DisplayValue:=False;
  FSimSeek.Tooltip:=UiText('Seek within the recorded ride');
  FSimSeek.Height:=24;
  FSimSeek.Anchor(hpLeft,10); FSimSeek.Anchor(vpBottom,6);
  FSimSeek.OnChange:=@ChangeSimSeek;
  FSimPanel.InsertFront(FSimSeek);
  FSimStatus:=TCastleLabel.Create(FreeAtStop); FSimStatus.Name:='SimStatus';
  FSimStatus.Color:=Vector4(0.95,0.8,0.5,1);
  FSimStatus.Anchor(hpLeft,10); FSimStatus.Anchor(vpBottom,10);
  BindUiText(FSimStatus,'Simulation unavailable. Choose a valid FIT in Devices.');
  FSimStatus.Exists:=False;
  FSimPanel.InsertFront(FSimStatus);
  FAdminLayoutValid:=False;
end;

procedure TViewPlay.LayoutSimPlayer(const PanelWidth: Single);
var X,W,TextSize:Single;
  procedure Place(const Btn:TCastleButton;LeftPos,BtnWidth:Single);
  begin
    Btn.Anchor(hpLeft,LeftPos);
    Btn.Width:=BtnWidth;
    Btn.FontSize:=TextSize;
  end;
  procedure Next(const Btn:TCastleButton;Extra:Single=0);
  begin
    Place(Btn,Round(X),Round(X+W+Extra)-Round(X));
    X:=X+W+Extra+4;
  end;
begin
  FSimPanel.Width:=PanelWidth;
  FSimSeek.Width:=Math.Max(1.0,PanelWidth-20);
  FSimStatus.MaxWidth:=FSimSeek.Width;
  TextSize:=15;
  if PanelWidth<548 then begin
    { Keep all six controls and the full seek range. Move rate and time
      below the buttons before computing the space for the shot grid. }
    FSimPanel.Height:=96;
    if PanelWidth<260 then TextSize:=11;
    X:=6;
    W:=Math.Max(1.0,(PanelWidth-2*X-5*4-8-16)/6);
    Next(FSimBtnReset);Next(FSimBtnBack,16);
    Next(FSimBtnPause);Next(FSimBtnStep);
    X:=X+8;
    Next(FSimBtnSlow);Next(FSimBtnFwd);
    FSimRate.Anchor(hpLeft,10);FSimRate.Anchor(vpTop,-43);
    FSimTime.Anchor(vpTop,-43);
    FSimStatus.FontSize:=Math.Min(12.0,TextSize);
  end else begin
    FSimPanel.Height:=78;
    Place(FSimBtnReset,6,38);Place(FSimBtnBack,48,56);
    Place(FSimBtnPause,108,38);Place(FSimBtnStep,150,38);
    Place(FSimBtnSlow,200,38);Place(FSimBtnFwd,332,38);
    FSimRate.Anchor(hpLeft,248);FSimRate.Anchor(vpTop,-15);
    FSimTime.Anchor(vpTop,-15);
    FSimStatus.FontSize:=14;
  end;
  FSimTime.FontSize:=Math.Min(14.0,TextSize);
  FSimRate.FontSize:=FSimTime.FontSize;
end;

procedure TViewPlay.RefreshSimPlayer;
  function FmtSec(Seconds: Double): String;
  var MS: Int64;
  begin
    MS:=Max(0,Round(Seconds*1000));
    Result:=Format('%.2d:%.2d.%.3d',[MS div 60000,(MS div 1000) mod 60,MS mod 1000]);
  end;
var SimActive,Paused: Boolean; CurSec,TotalSec: Integer; Rate: Single;
begin
  if FSimPanel=nil then Exit;
  SimActive:=Assigned(DeviceService) and DeviceService.SimPlayerInfo(Paused,CurSec,TotalSec);
  FSimPanel.Exists:=Settings.GetSimulationEnabled and not FFocusMode and
    not GameVideoRecording and(FTravelMode=travelBicycle);
  if not FSimPanel.Exists then Exit;
  if Assigned(FWorkoutHud) and FWorkoutHud.Exists then
    FSimPanel.Anchor(vpBottom,FWorkoutHud.EffectiveHeight+12)
  else FSimPanel.Anchor(vpBottom,12);
  FSimStatus.Exists:=not SimActive;
  FSimTime.Exists:=SimActive; FSimRate.Exists:=SimActive;
  FSimBtnReset.Enabled:=SimActive and not RidePreparationHeld;
  FSimBtnPause.Enabled:=SimActive and not RidePreparationHeld;
  if not SimActive then
  begin
    FSimBtnBack.Enabled:=False; FSimBtnStep.Enabled:=False;
    FSimBtnSlow.Enabled:=False; FSimBtnFwd.Enabled:=False;
    FSimSeek.Exists:=False;
    Exit;
  end;
  if Paused then FSimBtnPause.Caption:='>' else FSimBtnPause.Caption:='II';
  Rate:=DeviceService.SimGetSpeed;
  if Rate<=SimFrameSeconds+0.000001 then FSimRate.Caption:=UiText('1 frame/s')
  else if Rate<1 then FSimRate.Caption:='1/'+IntToStr(Round(1/Rate))+'x'
  else FSimRate.Caption:=Format('%gx',[Rate]);
  FSimBtnSlow.Enabled:=Rate>SimFrameSeconds+0.000001;
  FSimBtnFwd.Enabled:=Rate<8;
  FSimTime.Caption:=FmtSec(DeviceService.SimPositionSec)+' / '+Format('%.2d:%.2d',[TotalSec div 60,TotalSec mod 60]);
  FSimSeekUpdating:=True;
  try
    FSimSeek.Max:=Math.Max(1.0,FSimHistory.Latest);
    FSimSeek.Value:=Math.Min(FSimSeek.Max,DeviceService.SimPositionSec);
    FSimSeek.Exists:=(FSimHistory.Count>1) and not RidePreparationHeld;
  finally FSimSeekUpdating:=False end;
  FSimBtnBack.Enabled:=FSimSeek.Exists;
  FSimBtnStep.Enabled:=not RidePreparationHeld;
end;

procedure TViewPlay.ClickSimPause(Sender: TObject);
begin DeviceService.SimTogglePause end;
procedure TViewPlay.ClickSimReset(Sender: TObject);
begin DeviceService.SimRestart end;
procedure TViewPlay.ClickSimFwd(Sender: TObject);
begin DeviceService.SimCycleSpeed end;
procedure TViewPlay.ClickSimSlow(Sender: TObject);
begin DeviceService.SimCycleSpeed(True) end;
procedure TViewPlay.ClickSimBack(Sender: TObject);
begin DeviceService.SimSeekSec(DeviceService.SimPositionSec-5) end;
procedure TViewPlay.ClickSimStep(Sender: TObject);
begin DeviceService.SimStepFrame end;
procedure TViewPlay.ChangeSimSeek(Sender: TObject);
begin
  if not FSimSeekUpdating then begin
    DeviceService.SimSetPaused(True);
    DeviceService.SimSeekSec(FSimSeek.Value);
  end;
end;


finalization
  FreeAndNil(GCliFlags);
  {$IFDEF MSWINDOWS}
  if GFpsTimerPeriodActive then timeEndPeriod(1);
  {$ENDIF}
end.

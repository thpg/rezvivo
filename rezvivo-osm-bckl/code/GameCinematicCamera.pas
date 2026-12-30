{ GameCinematicCamera — broadcast-style cycling race camera system.

  Modes (like real TV coverage):
    cmMoto       — motorcycle following shot, behind+above, looking ahead on path (MAIN)
    cmHelicopter — high wide shot, shows road ahead and group
    cmRoadside   — static camera at a point ahead, riders zoom past
    cmReverse    — motorcycle ahead looking back at riders
    cmLowTrack   — low angle from roadside, dramatic close-up
    cmOrbit      — STATIONARY-RIDER scenario: short slow orbit segment around
                   the standing rider. Never picked while moving.
    cmStandShot  — STATIONARY-RIDER scenario: static camera at a random angle
                   watching the standing rider (no motion — the restful shot).
    cmFrontQuarterLeft/Right — close tracking portraits ahead and to the side.
    cmRiderPass  — short tracking episode of an actual nearby rider.

  Rules:
    - Moving shots alternate without immediate repeats or forced moto returns.
    - cmMoto runs 8-12s, other views 4-9s.
    - STATIONARY rider (feed TargetSpeed each frame): all broadcast modes
      assume motion (spline look-ahead, placement ahead on the path), so when
      the rider stands still for a moment the manager switches to the
      stationary scenario — mostly STATIC shots from varying angles, with an
      occasional SHORT orbit segment mixed in (constant rotation is dizzying)
      — until the rider moves again, then cuts back to cmMoto.
    - Prepare the new shot's terrain before displaying it. Pending surface
      data never falls back to scene props; physics rays are only for legacy
      maps without a surface provider.
    - Change shots by cutting to a prepared view, including short moves from
      a puddle or another rider. Travel belongs to the shot, not the edit.
    - Damp terrain-relative height, with solid ground clearance and without
      adding delay to the rider's forward motion.
    - When riders are nearby, frames the group }
unit GameCinematicCamera;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math,
  CastleVectors, CastleTransform, CastleViewport, CastleCameras, CastleLog,
  GamePath, DebugLog, Osm3dRoadPuddles, GameCameraEncounters, GameCameraTracking, GameCameraDetails,
  GameCameraRiderClearance,
  Osm3dCameraPrefetch;

type
  TCameraMode = (cmMoto, cmHelicopter, cmRoadside, cmReverse, cmLowTrack,
    cmOrbit, cmStandShot, cmPuddle, cmFrontQuarterLeft, cmFrontQuarterRight,
    cmRiderPass, cmInteraction,
    { Append only. Recorded views and the camera API use the ordinals. }
    cmCrane, cmRideBy, cmPortrait, cmWheel, cmSpectator, cmDog);
  TCameraHeadQuery = function(out WorldHead:TVector3):Boolean of object;

  { Optional terrain-height provider. Filled AY with the world Y of the
    terrain mesh at (X, Z); returns True on success, False when the query
    falls outside the data (e.g. off the loaded streaming tiles).

    Structurally identical to gamephysicscommon.TGroundQueryFunc, so the
    very same method pointer the physics uses (@FOsmStreaming.GroundNearYAt)
    can be assigned to GroundQuery directly — without coupling this unit
    to the physics units. }
  TCameraGroundQuery = function(WorldX, WorldZ, ReferenceY: Single;
    out AY: Single): Boolean of object;
  TCameraClearPathQuery = function(const AFrom, ATo:TVector3):Boolean of object;
  TCameraWarmupReady = function(const Request:TCameraPrefetchRequest):Boolean of object;

  TCameraGroundSample = record
    Valid: Boolean;
    X, Z, Y: Single;
  end;

  TCameraShotState = record
    Mode: TCameraMode;
    CameraGround, LookGround, FrameGround: TCameraGroundSample;
    RoadsideAnchor, StandAnchor: TVector3;
    OrbitAngle, OrbitDir, OrbitRadius, StandHeight: Single;
    Puddle: TRoadPuddleSite;
    PuddleTrackAxis: TVector3;
    PuddleDuration: Single;
    Detail:TDetailShot;
    Age:Single;
    Head,Aim:TVector3;
    Subject:TCameraRider;
    Partner:TCameraRider;
    PairView:TVector3;
    PairDistance:Single;
    LensLift,RiseFloor,GuardDrop:Single;
    Guard:TPeopleLensState;
    LostView:Boolean;
    EventSerial:QWord;
    EncounterKind:TCameraEncounterKind;
    CloseSide:Single;
    { Composition belongs to the shot, including its pending/replay copy.
      Filter only group framing, never the rider's forward travel. }
    GroupReady:Boolean;
    GroupYaw,GroupPitch,GroupPull:Single;
  end;

  TCameraRetargetFallback = record
    Valid:Boolean;
    Target:TCastleTransform;
    Path:TGamePath;
    Tracking:TCameraTrackingState;
    Shot:TCameraShotState;
    Speed,Pitch,Radius:Single;
  end;

  TCameraReplayState = record
    Tracking:TCameraTrackingState;
    ShotSerial: Cardinal;
    Shot: TCameraShotState;
    PendingShot: TCameraShotState;
    Pending: Boolean;
    RetargetCutPending:Boolean;
    GroupRadius:Single;
    PendingAge: Single;
    LastTargetPosition: TVector3;
    HaveTargetPosition: Boolean;
    HeightReady: Boolean;
    HeightOffset: Single;
    FrameDT: Single;
    ModeTimer: Single;
    CamPos: TVector3;
    CamDir: TVector3;
    CamUp: TVector3;
    Enabled: Boolean;
    AutoSwitch: Boolean;
    ExternalSubjectDirector:Boolean;
    TargetSpeed: Single;
    TargetPitchDeg: Single;
    StillTime: Single;
    Stationary: Boolean;
    PathPos: TPathPosition;
    PuddleCooldown, PuddleScan: Single;
    LastPuddleGroup: QWord;
    Details:TDetailSequence;
    Encounters:TCameraEncounterTracker;
    ShotAge:Single;
    HelicopterCooldown:Single;
    LastInteraction:QWord;
    PlannedShot:TCameraShotState;
    Planned,PlanExternal:Boolean;
    PlanTarget:TCastleTransform;
    PlanPath:TGamePath;
    PlanRemaining,PlanDuration,PlanSpeed,PlanPitch,PlanRadius,PendingDuration:Single;
    ForecastSerial:QWord;
    RetargetFallback:TCameraRetargetFallback;
  end;

  {$M+}
  TCinematicCamera = class
  private
    FTracking:TCameraTrackingState;
    FExternalGround:TCameraGroundSample;
    FExternalReference:Single;
    FViewport: TCastleViewport;
    FTarget: TCastleTransform;
    FPath: TGamePath;
    FPathPos: TPathPosition;

    FShot, FPendingShot: TCameraShotState;
    FShotSerial: Cardinal;
    FManualPreview: Boolean;
    FPending, FPreparingShot, FProbeReady: Boolean;
    FRetargetCutPending:Boolean;
    FRetargetFallback:TCameraRetargetFallback;
    FGroupRadius:Single;
    FPendingAge: Single;
    FPlannedShot:TCameraShotState;
    FPlanned,FPlanExternal:Boolean;
    FPlanTarget:TCastleTransform;
    FPlanPath:TGamePath;
    FPlanRemaining,FPlanDuration,FPlanSpeed,FPlanPitch,FPlanRadius,FPendingDuration:Single;
    FForecastSerial:QWord;
    FForecastClock:Single;
    FForecast:TCameraPrefetchRequest;
    FNumericForecast:TCameraPrefetchRequest;
    FForecastCamera:TCinematicCamera;
    FForecastTarget:TCastleTransform;
    FForecastOnly:Boolean;
    FCourseReady,FUseForecastPath:Boolean;
    FCourseTarget:TCastleTransform;
    FCoursePath:TGamePath;
    FCoursePosition,FCourseDirection:TVector3;
    FWarmupReady:TCameraWarmupReady;
    FLastTargetPosition: TVector3;
    FHaveTargetPosition, FTraceCamera: Boolean;
    FHeightReady: Boolean;
    FHeightOffset, FFrameDT: Single;
    FModeTimer: Single;
    FPuddleReflections: Boolean;
    FPuddleCooldown, FPuddleScan: Single;
    FLastPuddleGroup: QWord;
    FDetails:TDetailSequence;
    FDetailProvider:TDetailProvider;
    FHeadQuery:TCameraHeadQuery;
    FEncounters:TCameraEncounterTracker;
    FShotAge:Single;
    FRiderShotsEnabled:Boolean;
    FSmallScreen:Boolean;
    FForwardHudBottom:Single;
    FHelicopterCooldown:Single;
    FClearPathQuery:TCameraClearPathQuery;
    FRiders:array[0..31]of TCameraRider;
    FRiderCount:Integer;
    FInteraction,FLastInteraction:QWord;
    FInteractionA,FInteractionB:Int64;

    FCamPos, FCamDir, FCamUp: TVector3;

    FNearby: array of TVector3;
    FNearbyCount: Integer;
    FEnabled, FAutoSwitch, FExternalSubjectDirector: Boolean;

    { ── stationary-rider scenario ── }
    FTargetSpeed: Single;   { m/s, fed by the owner each frame (0 if never fed) }
    FTargetPitchDeg: Single; { visual bike pitch, not the corrected trainer slope }
    FStillTime: Single;     { how long the speed has been below the enter threshold }
    FStationary: Boolean;   { scenario active — stationary shots until motion resumes }

    { Optional ground-height source (Osm3d streaming map). When assigned,
      It is authoritative, including pending/missing data. Scene physics
      is only used on legacy maps without a surface provider. }
    FGroundQuery: TCameraGroundQuery;

    { DIAG: throttle + last logged look-at yaw for cam target logs }
    FCamTargetLogNext: QWord;
    FLastLoggedLookYaw: Single;
    FLastLoggedMode: TCameraMode;

    function TrackingPosition:TVector3;
    function TrackingDirection:TVector3;
    procedure ResetTracking;
    procedure SetEnabled(const Value: Boolean);
    procedure SetAutoSwitch(const Value:Boolean);
    procedure SetRiderShotsEnabled(const Value:Boolean);
    procedure SetExternalDirector(const Value:Boolean);
    function BuildShot(M:TCameraMode):TCameraShotState;
    procedure ConfigureForecast(ATarget:TCastleTransform;APath:TGamePath;
      Seconds,Speed,Pitch,Radius:Single;const Shot:TCameraShotState);
    procedure UpdateForecast(const Dt:Single);
    function CheckForecastCourse(ATarget:TCastleTransform;APath:TGamePath):Boolean;
    procedure TryPendingShot;
    function TryReturnToFollow:Boolean;
    function CaptureRetargetFallback:TCameraRetargetFallback;
    procedure RestoreRetargetFallback;
    procedure UpdateRetargetView(const Dt:Single);
    function GetMode: TCameraMode;
    function GetPendingMode: Integer;
    procedure SetGroundQuery(const Value: TCameraGroundQuery);
    procedure SyncPathPosition;
    function ModeDuration(M: TCameraMode): Single;
    function ModeName(M: TCameraMode): string;
    procedure LogCamTargets(const M: TCameraMode; const TPos, CamP, LookAt,
      RouteLook: TVector3; const LookSrc: string; const HasRoute: Boolean);
    function PickMovingShot: TCameraMode;
    { Ground Y under (X,Z): Osm3d height manager first (collider-less
      streaming tiles), then a scene raycast (default map). False if neither
      resolves. Used both to clamp the camera and to pin look-at heights to
      the actual surface (spline Y is unreliable on streamed maps). }
    function GroundYAt(const X, Z: Single; out GY: Single): Boolean;
    { Seam-robust ground: GroundYAt can miss exactly on a tile boundary even
      where terrain is rendered. Samples a small cross around (X,Z) and takes
      the highest hit so a seam at the point doesn't drop the caller back to
      the rider's plane. }
    function GroundYRobust(const X, Z: Single; out GY: Single): Boolean;
    { GPU ground queries are asynchronous: False can mean pending. Keep the
      last nearby result for each consumer; the look-ahead point and the
      camera floor can be tens of metres apart and must not share a sample. }
    function GroundYRemembered(const X, Z: Single; const Robust: Boolean;
      var Sample: TCameraGroundSample; out GY: Single): Boolean;
    procedure ComputeMode(M: TCameraMode; out P, D, U: TVector3);
    procedure FrameShot(var P, D: TVector3);
    procedure FrameLocalGroup(var P,D:TVector3);
    procedure SetGroupRadius(Value:Single);
    function TrackingRoad(const T,F:TVector3;out RoadSide:TVector3;out HalfWidth,Across:Single):Boolean;
    function TrackingSide(Preferred,Reach:Single):Single;
    procedure FitTrackingLens(const T,F:TVector3;MinSide:Single;var Lens:TVector3);
    procedure AlignCrane(const T,F:TVector3;var Lens:TVector3);
    procedure SmoothHeight(var P: TVector3);
    procedure AdjustForGroup(var P, D: TVector3);
    procedure KeepRiderInFrame(var P, D: TVector3);
    procedure ClampAboveGround(var P: TVector3; const Framing: Boolean = False);
    procedure PlaceRoadsideCamera;
    function ShotFloor(const X,Z:Single; out FloorY:Single):Boolean;
    { flatten a unit direction so its down-pitch never exceeds asin(MaxDownSin) }
    procedure ClampDownPitch(var D: TVector3; const MaxDownSin: Single);
    { Stationary-rider scenario: pick the next shot (mostly static stand-shots,
      an occasional short orbit) and place the static stand-shot camera. }
    function PickStationary: TCameraMode;
    procedure PlaceStandShot;
    procedure TryPuddleShot;
    function FindDetail(Kind:TDetailKind;Id:QWord;Manual:Boolean;out Subject:TDetailSubject;
      Foreground:PDetailForeground=nil;Continuing:Boolean=False):Boolean;
    function StartDetail(Kind:TDetailKind;Manual:Boolean):Boolean;
    procedure TryDetailShot;
    procedure UpdatePortrait(var Shot:TCameraShotState;Dt:Single);
    function DetailScale:Single;
    function WaitingFor:TDetailKind;
    procedure TryRiderShot(const Dt:Single);
    procedure TryInteractionShot;
    procedure PrepareInteraction(const A,B:TCameraRider;Kind:TCameraEncounterKind;Serial:QWord);
    function FindSubject(Id:Int64;out Rider:TCameraRider):Boolean;
    procedure PrepareRiderShot(const Rider:TCameraRider;Kind:TCameraEncounterKind);
    function RefreshSubject(var Shot:TCameraShotState;Admitting:Boolean=False):Boolean;
    function SubjectPosition:TVector3;
    function ClearShotPath(const AFrom,ATo:TVector3):Boolean;
    function CloseShotSafe(const P:TVector3):Boolean;
    procedure AnticipateRiders(var P,D:TVector3);
    procedure KeepLensOutsideRiders(var P,D:TVector3);
    function GetEncounterKind:TCameraEncounterKind;
    function GetEncounterRider:Int64;
  public
    function CaptureReplay: TCameraReplayState;
    procedure RestoreReplay(const Saved: TCameraReplayState);
    procedure ShowRecordedView(const Position,Direction,Up:TVector3;
      CurrentMode,APendingMode:Integer);
    property ShotSerial: Cardinal read FShotSerial;
  public
    constructor Create;
    destructor Destroy;override;
    { Selecting a destination never moves the visible camera. The same shot
      (including its random anchors) is later committed, not picked again. }
    procedure PlanShot(M:TCameraMode;Seconds:Single;ATarget:TCastleTransform;
      APath:TGamePath;Speed,Pitch,Radius:Single;External:Boolean=True);
    function CommitPlannedShot:Boolean;
    procedure CancelPlannedShot;
    function Forecast(out Request:TCameraPrefetchRequest):Boolean;
    property HasPlannedShot:Boolean read FPlanned;
    property WarmupReady:TCameraWarmupReady read FWarmupReady write FWarmupReady;
    procedure Setup(AViewport: TCastleViewport; ATarget: TCastleTransform; APath: TGamePath);
    { New ride: discard the previous shot and place the camera immediately,
      without advancing simulation time (also works while paused). }
    procedure ResetAtTarget;
    { Keep providers and viewport; prepare the new destination before cutting.
      The previous displayed view stays fixed while terrain data is pending. }
    procedure Retarget(ATarget:TCastleTransform;APath:TGamePath;Cut:Boolean=True);
    property GroupRadius:Single read FGroupRadius write SetGroupRadius;
    procedure Update(const DT: Single);

    procedure ClearNearby;
    procedure AddNearby(const APos: TVector3);
    procedure AddNearbyRider(Id:Int64;const Position,Direction:TVector3;
      Speed,Pitch:Single;OnFoot:Boolean=False);
    { Stable event ID, renewed only for a new physical interaction. Id 0 is
      the player; the others are the same IDs supplied to AddNearbyRider. }
    procedure OfferInteraction(Serial:QWord;FirstId,SecondId:Int64);
    property DetailProvider:TDetailProvider read FDetailProvider write FDetailProvider;
    property HeadQuery:TCameraHeadQuery read FHeadQuery write FHeadQuery;
    property WaitingDetail:TDetailKind read WaitingFor;
    procedure ChooseShot(M:TCameraMode);
    procedure NextMode;
    procedure PresentManualShot;
    procedure LensMotion(var Velocity,Aim:TVector3);
    procedure ForceMode(M: TCameraMode);

    { Lift an EXTERNAL camera position above the terrain under it — for the
      manual third-person navigation camera, which orbits the avatar with no
      terrain awareness and on a slope ends up INSIDE the hillside. Same
      machinery as the cinematic modes: seam-robust ground cross, canopy
      sanity cap, temporal hold over transient query failures. }
    procedure ClampCameraAboveGround(var P: TVector3);

    { Rear view composition shared by the route camera and free cycling.
      Hud bottom is measured from the top of the viewport, not a UI offset. }
    procedure FrameFollowView(var P,D:TVector3;
      const TargetPosition,TargetDirection:TVector3;
      RoadPitchDeg:Single; FramingRadius:Single=0);

    { Assign @FOsmStreaming.GroundNearYAt here for streaming OSM maps. Safe to
      assign even before the map activates: that method self-guards on its
      Active flag and returns False until ready. Keep the recent ground
      sample while pending; nil enables the legacy physics-ray fallback. }
    property GroundQuery: TCameraGroundQuery read FGroundQuery write SetGroundQuery;
    property ClearPathQuery:TCameraClearPathQuery read FClearPathQuery write FClearPathQuery;
  published
    property Enabled: Boolean read FEnabled write SetEnabled;
    property AutoSwitch: Boolean read FAutoSwitch write SetAutoSwitch;
    property ExternalSubjectDirector:Boolean read FExternalSubjectDirector write SetExternalDirector;
    { Запись идёт через ForceMode — тот же путь, что и ручное
      переключение, со сбросом таймера режима. }
    property Mode: TCameraMode read GetMode write ForceMode;
    property PendingMode: Integer read GetPendingMode;
    { Rider speed in m/s — feed every frame (from the agent's CurrentSpeed).
      Drives the stationary-rider scenario: below ~0.3 m/s for ~1.5 s the
      camera switches to the cmOrbit showcase; above ~0.8 m/s it cuts back to
      cmMoto. Never fed (stays 0) on a moving rider = scenario simply engages,
      so owners that want broadcast-only behaviour should feed real speed. }
    property TargetSpeed: Single read FTargetSpeed write FTargetSpeed;
    property TargetPitchDeg: Single read FTargetPitchDeg write FTargetPitchDeg;
    property PuddleReflections: Boolean read FPuddleReflections write FPuddleReflections;
    property RiderShotsEnabled:Boolean read FRiderShotsEnabled write SetRiderShotsEnabled;
    { Current display size, not a graphics preset or an Android-only flag.
      Manual ForceMode remains available even while automatic flight is rare. }
    property SmallScreen:Boolean read FSmallScreen write FSmallScreen;
    property ForwardHudBottom:Single read FForwardHudBottom write FForwardHudBottom;
    property EncounterKind:TCameraEncounterKind read GetEncounterKind;
    property EncounterRider:Int64 read GetEncounterRider;
  end;
  {$M-}

const
  { These shots own a short sequence. A shared screen must not change the
    selected local rider in the middle of a manual camera move. }
  TimedCameraShots = [cmCrane,cmRideBy,cmPortrait,cmWheel,cmSpectator,cmDog];

implementation

uses CastleProjection, GameFollowFraming;

const
  { Moto — the main REAR VIEW: close behind and low, the whole rider+bike
    fills a good part of the frame and fits with margin (at 3 m the model's
    ~1.5 m occupies ~40% of a 60-deg vertical FOV, centered) }
  MotoBehind = 2.35;
  MotoAbove = 1.20;
  MotoAimHeight = 0.85;    { aim at the model's vertical CENTER, so wheels
                             and head are framed symmetrically }
  MotoLookAhead = 18.0;

  { Helicopter — high wide }
  HeliAbove = 24.0;      { m above the rider }
  HeliBehind = 26.0;     { m behind — far enough that the down-pitch stays shallow }
  HeliSide = 10.0;       { m to the side — diagonal framing, road reads as a line }
  HeliLookAhead = 80.0;
  { Helicopter must stay a WIDE shot: never pitch down steeper than ~32 deg.
    horizontal distance to the look point >= height difference * this. }
  HeliMinFlatPerHeight = 1.6;

  { Roadside — fixed point on the side of road }
  RoadsideDist = 5.0;
  RoadsideAbove = 1.4;
  RoadsidePlaceAhead = 30.0;  { place camera 30m ahead of rider }

  { Reverse — motorcycle ahead looking back }
  ReverseAhead = 10.0;
  ReverseAbove = 2.0;

  { Low tracking — low angle from roadside. Height is measured from the
    GROUND under the camera (see cmLowTrack), via the seam-robust sampler, so
    this is true clearance above the local surface. The earlier sink was a
    tile-seam miss dropping the cam to the rider plane, not the margin —
    fixed in GroundYRobust — so this can stay genuinely low. }
  LowTrackSide = 4.0;
  LowTrackAbove = 0.6;

  MinCameraY = 0.3;      { last-resort min height above the rider's ground plane }
  GroundClearance = 0.5; { min height above the terrain actually under the camera;
                           lower it (~0.35) if low-angle shots feel too high —
                           the MinCameraY backstop still prevents burial. }
  { Helicopter must ALWAYS stay a wide shot: max down-pitch ~32 deg
    (sin 32). Applied as the FINAL clamp in Update — after AdjustForGroup,
    which re-aims at the group center and from 24 m up used to dive the
    view into the ground whenever bots were nearby. }
  HeliMaxDownSin = 0.53;
  { ── ground-floor robustness (see ClampAboveGround / GroundYRobust) ── }
  GroundHoldRadius  = 15.0;   { m — query FAILED (streaming tile): hold the last
                                known floor instead of dropping to the rider plane,
                                which on a slope sits INSIDE the hillside }
  MaxGroundAboveRider = 30.0; { m — a "ground" sample this far above the rider is a
                                canopy/roof raycast hit, not terrain: ignore it }

  { ── stationary-rider scenario (cmOrbit + cmStandShot) ── }
  StillEnterSpeed = 0.3;   { m/s — below this the rider counts as standing }
  StillEnterDelay = 1.5;   { s — must stay below for this long (ignores a track-stand wobble) }
  StillExitSpeed  = 0.8;   { m/s — above this the rider is moving again (hysteresis) }
  OrbitRadiusBase = 4.5;   { m — base distance from the rider }
  OrbitRadiusJitter = 1.2; { m — per-cycle random radius variation }
  OrbitHeight     = 1.6;   { m — camera height above the ground UNDER the camera }
  OrbitDegPerSec  = 9.0;   { deg/s — a short segment sweeps only ~60-80 deg }
  OrbitBreathAmp  = 0.7;   { m — slow in/out radius breathing along the arc }
  OrbitChance     = 30;    { % of stationary cycles that are an orbit segment;
                             the rest are static stand-shots — constant
                             rotation is dizzying, so statics dominate }
  StandDistMin    = 3.5;   { m — static stand-shot distance range }
  StandDistMax    = 6.5;
  StandHeightMin  = 1.2;   { m — above the ground UNDER the camera }
  StandHeightMax  = 2.2;

  { Steepest the camera may ever look DOWN, as -sin(pitch). Guards against a
    high side-terrain reading (road cut into a slope, or a tile-seam height
    spike) lifting a close cam — mainly cmLowTrack — far above the rider: the
    look direction then goes near-vertical, the fixed (0,1,0) up vector
    degenerates, and the frame shows only ground with the rider gone. Capping
    the pitch keeps the horizon in view and the up vector valid. ~58 deg. }
  MaxLookDownSin = 0.85;
  RoadsideDetails = [cmSpectator,cmDog];
  DetailModes = [cmPortrait,cmWheel,cmRideBy,cmSpectator,cmDog];
  SafeReturnModes = [cmPuddle,cmRiderPass,cmInteraction,cmSpectator,cmDog];
  ProtectedViews = [cmFrontQuarterLeft,cmFrontQuarterRight,cmRiderPass,cmInteraction,cmCrane,cmPortrait,cmWheel,cmRideBy,cmSpectator,cmDog];
  DetailShotMinHold = 4.0; { Let the previous composition read before a detail cut. }
  SmallScreenFlightGap = 120.0; { seconds outside the aerial shot }

function TCinematicCamera.CaptureReplay: TCameraReplayState;
begin
  Result.Tracking:=FTracking;
  Result.ShotSerial:=FShotSerial;
  Result.Shot:=FShot;
  Result.PendingShot:=FPendingShot;
  Result.Pending:=FPending;
  Result.RetargetCutPending:=FRetargetCutPending;Result.GroupRadius:=FGroupRadius;
  Result.PendingAge:=FPendingAge;
  Result.LastTargetPosition:=FLastTargetPosition;
  Result.HaveTargetPosition:=FHaveTargetPosition;
  Result.HeightReady:=FHeightReady;
  Result.HeightOffset:=FHeightOffset;
  Result.FrameDT:=FFrameDT;
  Result.ModeTimer:=FModeTimer;
  Result.CamPos:=FCamPos;
  Result.CamDir:=FCamDir;
  Result.CamUp:=FCamUp;
  Result.Enabled:=FEnabled;
  Result.AutoSwitch:=FAutoSwitch;
  Result.ExternalSubjectDirector:=FExternalSubjectDirector;
  Result.TargetSpeed:=FTargetSpeed;
  Result.TargetPitchDeg:=FTargetPitchDeg;
  Result.StillTime:=FStillTime;
  Result.Stationary:=FStationary;
  Result.PathPos:=FPathPos;
  Result.PuddleCooldown:=FPuddleCooldown;Result.PuddleScan:=FPuddleScan;
  Result.LastPuddleGroup:=FLastPuddleGroup;
  Result.Details:=FDetails;
  Result.Encounters:=FEncounters;Result.ShotAge:=FShotAge;
  Result.HelicopterCooldown:=FHelicopterCooldown;
  Result.LastInteraction:=FLastInteraction;
  Result.PlannedShot:=FPlannedShot;Result.Planned:=FPlanned;
  Result.PlanExternal:=FPlanExternal;Result.PlanTarget:=FPlanTarget;Result.PlanPath:=FPlanPath;
  Result.PlanRemaining:=FPlanRemaining;Result.PlanDuration:=FPlanDuration;
  Result.PlanSpeed:=FPlanSpeed;Result.PlanPitch:=FPlanPitch;Result.PlanRadius:=FPlanRadius;
  Result.PendingDuration:=FPendingDuration;Result.ForecastSerial:=FForecastSerial;
  Result.RetargetFallback:=FRetargetFallback;
end;

procedure TCinematicCamera.RestoreReplay(const Saved: TCameraReplayState);
begin
  FManualPreview:=False;
  FTracking:=Saved.Tracking;
  FShotSerial:=Saved.ShotSerial;
  FShot:=Saved.Shot;
  FPendingShot:=Saved.PendingShot;
  FPending:=Saved.Pending;
  FRetargetCutPending:=Saved.RetargetCutPending;FGroupRadius:=Saved.GroupRadius;
  FPendingAge:=Saved.PendingAge;
  FLastTargetPosition:=Saved.LastTargetPosition;
  FHaveTargetPosition:=Saved.HaveTargetPosition;
  FHeightReady:=Saved.HeightReady;
  FHeightOffset:=Saved.HeightOffset;
  FFrameDT:=Saved.FrameDT;
  FModeTimer:=Saved.ModeTimer;
  FCamPos:=Saved.CamPos;
  FCamDir:=Saved.CamDir;
  FCamUp:=Saved.CamUp;
  FEnabled:=Saved.Enabled;
  FAutoSwitch:=Saved.AutoSwitch;
  FExternalSubjectDirector:=Saved.ExternalSubjectDirector;
  FTargetSpeed:=Saved.TargetSpeed;
  FTargetPitchDeg:=Saved.TargetPitchDeg;
  FStillTime:=Saved.StillTime;
  FStationary:=Saved.Stationary;
  FPathPos:=Saved.PathPos;
  FPuddleCooldown:=Saved.PuddleCooldown;FPuddleScan:=Saved.PuddleScan;
  FLastPuddleGroup:=Saved.LastPuddleGroup;
  FDetails:=Saved.Details;
  FEncounters:=Saved.Encounters;FShotAge:=Saved.ShotAge;
  FHelicopterCooldown:=Saved.HelicopterCooldown;
  FLastInteraction:=Saved.LastInteraction;
  FPlannedShot:=Saved.PlannedShot;FPlanned:=Saved.Planned;
  FPlanExternal:=Saved.PlanExternal;FPlanTarget:=Saved.PlanTarget;FPlanPath:=Saved.PlanPath;
  FPlanRemaining:=Saved.PlanRemaining;FPlanDuration:=Saved.PlanDuration;
  FPlanSpeed:=Saved.PlanSpeed;FPlanPitch:=Saved.PlanPitch;FPlanRadius:=Saved.PlanRadius;
  FPendingDuration:=Saved.PendingDuration;FForecastSerial:=Saved.ForecastSerial;
  FRetargetFallback:=Saved.RetargetFallback;
  FForecastClock:=0;FForecast:=Default(TCameraPrefetchRequest);
  FNumericForecast:=Default(TCameraPrefetchRequest);
  FCourseReady:=False;FCourseTarget:=nil;FCoursePath:=nil;
  if(FViewport<>nil)and(FViewport.Camera<>nil)then ClearCameraPrefetch(PtrUInt(FViewport.Camera));
  if (FViewport<>nil) and (FViewport.Camera<>nil) then FViewport.Camera.SetView(FCamPos,FCamDir,FCamUp);
end;

procedure TCinematicCamera.ShowRecordedView(const Position,Direction,Up:TVector3;
  CurrentMode,APendingMode:Integer);
begin
  FManualPreview:=False;
  FCamPos:=Position; FCamDir:=Direction; FCamUp:=Up;
  if (CurrentMode>=Ord(Low(TCameraMode))) and (CurrentMode<=Ord(High(TCameraMode))) then
    FShot.Mode:=TCameraMode(CurrentMode);
  FPending:=(APendingMode>=Ord(Low(TCameraMode))) and (APendingMode<=Ord(High(TCameraMode)));
  if FPending then FPendingShot.Mode:=TCameraMode(APendingMode);
  if (FViewport<>nil) and (FViewport.Camera<>nil) then
    FViewport.Camera.SetView(Position,Direction,Up);
end;

constructor TCinematicCamera.Create;
begin
  inherited;
  FShot.Mode := cmMoto;
  FModeTimer := 20;
  FCamUp := Vector3(0, 1, 0);
  FCamDir := Vector3(0, 0, 1);
  FEnabled := False;
  FAutoSwitch := True;
  FRiderShotsEnabled:=True;
  FHelicopterCooldown:=SmallScreenFlightGap;
  FGroundQuery := nil;
  FTargetSpeed := 0;
  FStillTime := 0;
  FStationary := False;
  FShot.OrbitAngle := 0;
  FShot.OrbitDir := 1;
  FShot.OrbitRadius := OrbitRadiusBase;
  FCamTargetLogNext := 0;
  FLastLoggedLookYaw := 0;
  FLastLoggedMode := cmMoto;
  FTraceCamera := GetEnvironmentVariable('REZVIVO_CAMERA_TRACE') = '1';
end;

destructor TCinematicCamera.Destroy;
begin
  if FForecast.Owner<>0 then ClearCameraPrefetch(FForecast.Owner);
  FForecastCamera.Free;FForecastTarget.Free;
  inherited;
end;

procedure TCinematicCamera.CancelPlannedShot;
begin
  FPlanned:=False;FPlanTarget:=nil;FPlanPath:=nil;FForecastClock:=0;
  FForecast:=Default(TCameraPrefetchRequest);
  FNumericForecast:=Default(TCameraPrefetchRequest);
  FCourseReady:=False;FCourseTarget:=nil;FCoursePath:=nil;
  Inc(FForecastSerial);
  if(FViewport<>nil)and(FViewport.Camera<>nil)then ClearCameraPrefetch(PtrUInt(FViewport.Camera),True);
end;

procedure TCinematicCamera.SetAutoSwitch(const Value:Boolean);
begin
  if FAutoSwitch=Value then Exit;
  FAutoSwitch:=Value;CancelPlannedShot;
end;

procedure TCinematicCamera.SetRiderShotsEnabled(const Value:Boolean);
begin
  if FRiderShotsEnabled=Value then Exit;
  FRiderShotsEnabled:=Value;
  if Value then Exit;
  FDetails.Waiting:=dkNone;
  if FPlanned and (FPlannedShot.Mode in ProtectedViews-[cmCrane]) then CancelPlannedShot;
  if FPending and (FPendingShot.Mode in ProtectedViews-[cmCrane]) then begin
    FPending:=False;FPendingDuration:=0;FForecastClock:=0;
  end;
  if FEnabled and (FShot.Mode in ProtectedViews-[cmCrane]) then begin
    FManualPreview:=True;ForceMode(cmMoto);
  end;
end;

procedure TCinematicCamera.SetExternalDirector(const Value:Boolean);
begin
  if FExternalSubjectDirector=Value then Exit;
  FExternalSubjectDirector:=Value;CancelPlannedShot;
end;

procedure TCinematicCamera.ConfigureForecast(ATarget:TCastleTransform;APath:TGamePath;
  Seconds,Speed,Pitch,Radius:Single;const Shot:TCameraShotState);
var P,D,Origin,Offset:TVector3;Cursor:TPathPosition;I:Integer;C:TCinematicCamera;
begin
  if FForecastCamera=nil then begin
    FForecastCamera:=TCinematicCamera.Create;
    FForecastTarget:=TCastleTransform.Create(nil);
  end;
  C:=FForecastCamera;P:=ATarget.Translation;D:=ATarget.Direction;
  if ATarget=FTarget then begin P:=TrackingPosition;D:=TrackingDirection end;
  Origin:=P;Cursor:=Default(TPathPosition);
  if FCourseReady and(FCourseTarget=ATarget)and(FCoursePath=APath)and not FUseForecastPath then APath:=nil;
  if(APath<>nil)and(APath.PointCount>=2)then begin
    Cursor:=APath.ProjectFollow(P,APath.Position,8);
    Offset:=P-APath.GetSplinePosition(Cursor);
    { Ordinary body sway must not bend the forecast. A deliberate turn off
      the route must: then extrapolate the filtered heading instead. }
    if(Offset.Length>8)or(TVector3.DotProduct(D,APath.FollowDirectionXZ(Cursor))<0.78)then
      APath:=nil;
  end;
  if(APath<>nil)and(APath.PointCount>=2)then begin
    { Preserve the lane and actual height offset, not pedal/body wobble. }
    APath.AdvanceFollow(Cursor,Max(0,Speed)*Seconds);
    P:=APath.GetSplinePosition(Cursor)+Offset;D:=APath.FollowDirectionXZ(Cursor);
  end else P:=P+D*(Max(0,Speed)*Seconds);
  FForecastTarget.Translation:=P;FForecastTarget.Direction:=D;
  C.FTarget:=FForecastTarget;C.FViewport:=FViewport;C.FPath:=APath;C.FPathPos:=Cursor;
  C.FTracking:=Default(TCameraTrackingState);
  UpdateCameraTracking(C.FTracking,P,D,Speed,0);
  C.FDetails:=FDetails;
  C.FShot:=Shot;C.FCamPos:=FCamPos+(P-Origin);C.FCamDir:=FCamDir;
  C.FTargetSpeed:=Speed;C.FTargetPitchDeg:=Pitch;C.FGroupRadius:=Radius;
  C.FGroundQuery:=nil;C.FForecastOnly:=True;C.FPreparingShot:=True;C.FProbeReady:=True;
  C.FHeightReady:=False;C.FFrameDT:=0;C.FForwardHudBottom:=FForwardHudBottom;
  C.FNearbyCount:=FNearbyCount;SetLength(C.FNearby,FNearbyCount);
  for I:=0 to FNearbyCount-1 do C.FNearby[I]:=FNearby[I]+(P-Origin);
  if Shot.Mode=cmRiderPass then
    C.FShot.Subject.Position:=Shot.Subject.Position+Shot.Subject.Direction*(Shot.Subject.Speed*Seconds);
  if Shot.Mode=cmInteraction then begin
    C.FShot.Subject.Position:=Shot.Subject.Position+Shot.Subject.Direction*(Shot.Subject.Speed*Seconds);
    C.FShot.Partner.Position:=Shot.Partner.Position+Shot.Partner.Direction*(Shot.Partner.Speed*Seconds);
  end;
end;

function TCinematicCamera.CheckForecastCourse(ATarget:TCastleTransform;APath:TGamePath):Boolean;
var P,D,Delta,RoutePoint,RouteDir:TVector3;Cursor:TPathPosition;
    UseRoute,NewSubject:Boolean;DotRoute,Lateral:Single;
begin
  P:=ATarget.Translation;D:=ATarget.Direction;
  if ATarget=FTarget then begin P:=TrackingPosition;D:=TrackingDirection end;
  D.Y:=0;if D.LengthSqr<0.001 then D:=Vector3(0,0,1)else D:=D.Normalize;
  NewSubject:=not FCourseReady or(FCourseTarget<>ATarget)or(FCoursePath<>APath);
  UseRoute:=False;
  if(APath<>nil)and(APath.PointCount>=2)then begin
    Cursor:=APath.ProjectFollow(P,APath.Position,8);RoutePoint:=APath.GetSplinePosition(Cursor);
    RouteDir:=APath.FollowDirectionXZ(Cursor);Delta:=P-RoutePoint;Delta.Y:=0;
    DotRoute:=TVector3.DotProduct(D,RouteDir);
    if NewSubject or FUseForecastPath then UseRoute:=(Delta.Length<=8)and(DotRoute>=0.78)
    else UseRoute:=(Delta.Length<4)and(DotRoute>0.9);
  end;
  Result:=False;
  if not NewSubject then begin
    Result:=UseRoute<>FUseForecastPath;
    if not UseRoute then begin
      Delta:=P-FCoursePosition;Delta.Y:=0;
      Lateral:=Abs(Delta.X*FCourseDirection.Z-Delta.Z*FCourseDirection.X);
      Result:=Result or(Lateral>8)or(TVector3.DotProduct(D,FCourseDirection)<0.78);
    end;
  end;
  if NewSubject or Result then begin
    FCourseReady:=True;FCourseTarget:=ATarget;FCoursePath:=APath;
    FCoursePosition:=P;FCourseDirection:=D;FUseForecastPath:=UseRoute;
  end;
end;

procedure TCinematicCamera.PlanShot(M:TCameraMode;Seconds:Single;ATarget:TCastleTransform;
  APath:TGamePath;Speed,Pitch,Radius:Single;External:Boolean);
begin
  if(ATarget=nil)or(FViewport=nil)or(M in[cmPuddle,cmRiderPass,cmInteraction,cmDog,cmSpectator])then Exit;
  Seconds:=EnsureRange(Seconds,0,CameraPrefetchLeadSeconds);
  if FPlanned and(FPlanTarget=ATarget)and(FPlanPath=APath)and
    (FPlannedShot.Mode=M)and(FPlanExternal=External)then begin
    FPlanRemaining:=Seconds;FPlanSpeed:=Speed;FPlanPitch:=Pitch;FPlanRadius:=Radius;Exit;
  end;
  CancelPlannedShot;
  FPlanTarget:=ATarget;FPlanPath:=APath;FPlanRemaining:=Seconds;
  FPlanSpeed:=Speed;FPlanPitch:=Pitch;FPlanRadius:=Radius;FPlanExternal:=External;
  CheckForecastCourse(ATarget,APath);
  ConfigureForecast(ATarget,APath,Seconds,Speed,Pitch,Radius,FShot);
  FPlannedShot:=FForecastCamera.BuildShot(M);
  FPlanDuration:=FForecastCamera.ModeDuration(M);
  FPlanned:=True;UpdateForecast(0);
end;

function TCinematicCamera.CommitPlannedShot:Boolean;
var Shot:TCameraShotState;Duration,Speed,Pitch,Radius:Single;
    Target:TCastleTransform;Path:TGamePath;Serial:QWord;
begin
  Result:=FPlanned;if not Result then Exit;
  Shot:=FPlannedShot;Duration:=FPlanDuration;Target:=FPlanTarget;Path:=FPlanPath;
  Speed:=FPlanSpeed;Pitch:=FPlanPitch;Radius:=FPlanRadius;Serial:=FForecastSerial;
  if((FTarget<>Target)or(FPath<>Path))and
    (FShot.Mode in[cmRoadside,cmStandShot,cmPuddle])then begin
    { Return to the old subject first. The director can submit its next
      subject again; it must never leave a static fallback behind. }
    TryReturnToFollow;
    { This is a safety return, not acceptance of the director's new subject. }
    Result:=False;Exit;
  end;
  if(FTarget<>Target)or(FPath<>Path)then begin
    { Do not Retarget/ForceMode here: that would make an intermediate cut and
      discard the prepared shot. Keep the displayed view until this one is ready. }
    if not FRetargetFallback.Valid then FRetargetFallback:=CaptureRetargetFallback;
    FTarget:=Target;FPath:=Path;FTracking:=Default(TCameraTrackingState);
    UpdateCameraTracking(FTracking,Target.Translation,Target.Direction,Speed,0);
    FRetargetCutPending:=True;FHaveTargetPosition:=False;
  end;
  FTargetSpeed:=Speed;FTargetPitchDeg:=Pitch;FGroupRadius:=Radius;
  FPlanned:=False;FForecastSerial:=Serial;
  FPendingShot:=Shot;FPendingDuration:=Duration;FPending:=True;FPendingAge:=0;
  FForecastClock:=0;UpdateForecast(0);TryPendingShot;
end;

function TCinematicCamera.Forecast(out Request:TCameraPrefetchRequest):Boolean;
begin
  Request:=FForecast;Result:=FEnabled and(FForecast.Owner<>0);
end;

procedure TCinematicCamera.UpdateForecast(const Dt:Single);
var I:Integer;Lead,Speed,Pitch,Radius,After:Single;Target:TCastleTransform;
    Path:TGamePath;Shot,FollowShot:TCameraShotState;C:TCinematicCamera;Previous:TCameraPrefetchRequest;
begin
  if not FEnabled or(FTarget=nil)or(FViewport=nil)or(FViewport.Camera=nil)then Exit;
  FForecastClock:=FForecastClock-Dt;
  if(FForecastClock>0)and(FForecast.Owner<>0)then begin
    PublishCameraPrefetch(FForecast);Exit;
  end;
  FForecastClock:=0.25;
  Target:=FTarget;Path:=FPath;Speed:=FTargetSpeed;Pitch:=FTargetPitchDeg;Radius:=FGroupRadius;
  Lead:=CameraPrefetchLeadSeconds;Shot:=FShot;
  if FPending then begin Lead:=0;Shot:=FPendingShot end
  else if FPlanned then begin
    Lead:=Max(0,FPlanRemaining);Shot:=FPlannedShot;Target:=FPlanTarget;Path:=FPlanPath;
    Speed:=FPlanSpeed;Pitch:=FPlanPitch;Radius:=FPlanRadius;
  end;
  if Target=nil then Exit;
  if CheckForecastCourse(Target,Path)then begin
    Inc(FForecastSerial);
    if Shot.Mode in[cmRoadside,cmStandShot]then begin
      ConfigureForecast(Target,Path,Lead,Speed,Pitch,Radius,Shot);
      Shot:=FForecastCamera.BuildShot(Shot.Mode);
      if FPending then FPendingShot:=Shot else if FPlanned then FPlannedShot:=Shot;
    end;
  end;
  Previous:=FNumericForecast;
  if FForecastSerial=0 then Inc(FForecastSerial);
  FForecast.Owner:=PtrUInt(FViewport.Camera);FForecast.Serial:=FForecastSerial;
  FForecast.Projection:=FViewport.Camera.ProjectionMatrix;
  FForecast.SecondsToCut:=Lead;FForecast.PlannedCut:=FPending or FPlanned;
  FForecast.HasFollow:=True;FForecast.FollowOnly:=False;
  FForecast.RearLiftTransition:=FPending and not FRetargetCutPending and
    (FGroupRadius=0) and
    (((FShot.Mode=cmMoto) and (Shot.Mode=cmCrane)) or
     ((FShot.Mode=cmCrane) and (Shot.Mode=cmMoto)));
  for I:=0 to High(FForecast.Views)do begin
    After:=I*CameraPrefetchTravelSeconds/(CameraPrefetchViewCount-1);
    ConfigureForecast(Target,Path,Lead+After,Speed,Pitch,Radius,Shot);C:=FForecastCamera;
    { Predict the motion inside the new shot. Waiting in the warm-up
      queue never advances its crane or dolly. }
    C.FShot.Age:=Shot.Age+After;
    if not FForecast.PlannedCut then C.FShot.Age:=C.FShot.Age+Lead;
    if Shot.Mode in RoadsideDetails then
      C.FShot.Detail.Anchor.Position:=Shot.Detail.Anchor.Position+
        Shot.Detail.Subject.Velocity*Min(Lead+After,1.5);
    if Shot.Mode=cmOrbit then C.FShot.OrbitAngle:=Shot.OrbitAngle+
      DegToRad(OrbitDegPerSec)*Shot.OrbitDir*After;
    C.ComputeMode(Shot.Mode,FForecast.Views[I].Position,
      FForecast.Views[I].Direction,FForecast.Views[I].Up);
    C.FrameShot(FForecast.Views[I].Position,FForecast.Views[I].Direction);
    if Shot.Mode=cmMoto then C.FrameFollowView(FForecast.Views[I].Position,
      FForecast.Views[I].Direction,C.TrackingPosition,C.TrackingDirection,Pitch,Radius);
  end;
  { Keep the return corridor alive independently of the next cut. These
    positions start NOW, not five seconds after the primary shot's lead. }
  FollowShot:=Default(TCameraShotState);FollowShot.Mode:=cmMoto;
  for I:=0 to High(FForecast.FollowViews)do begin
    After:=I*CameraPrefetchTravelSeconds/(CameraPrefetchViewCount-1);
    ConfigureForecast(FTarget,FPath,After,FTargetSpeed,FTargetPitchDeg,FGroupRadius,FollowShot);
    C:=FForecastCamera;
    C.ComputeMode(cmMoto,FForecast.FollowViews[I].Position,
      FForecast.FollowViews[I].Direction,FForecast.FollowViews[I].Up);
    C.FrameShot(FForecast.FollowViews[I].Position,FForecast.FollowViews[I].Direction);
    C.FrameFollowView(FForecast.FollowViews[I].Position,FForecast.FollowViews[I].Direction,
      C.TrackingPosition,C.TrackingDirection,FTargetPitchDeg,FGroupRadius);
  end;
  { Large course changes invalidate readiness once. The live tracking filter,
    path projection and generous thresholds ignore small steering/body sway. }
  if(Previous.Owner=FForecast.Owner)and(Previous.Serial=FForecast.Serial)and
    (((Previous.Views[0].Position-FForecast.Views[0].Position).Length>12)or
     (TVector3.DotProduct(Previous.Views[0].Direction,FForecast.Views[0].Direction)<0.78))then begin
    Inc(FForecastSerial);FForecast.Serial:=FForecastSerial;
    if FPlanned and(FPlannedShot.Mode in[cmRoadside,cmStandShot])then begin
      ConfigureForecast(Target,Path,Lead,Speed,Pitch,Radius,Shot);
      { Reposition the anchor, retaining the selected mode/duration. }
      FPlannedShot:=FForecastCamera.BuildShot(Shot.Mode);FForecastClock:=0;
    end;
  end;
  FNumericForecast:=FForecast;
  PublishCameraPrefetch(FForecast);
end;

function TCinematicCamera.ModeName(M: TCameraMode): string;
begin
  case M of
    cmMoto:       Result := 'moto';
    cmHelicopter: Result := 'heli';
    cmRoadside:   Result := 'roadside';
    cmReverse:    Result := 'reverse';
    cmLowTrack:   Result := 'lowtrack';
    cmOrbit:      Result := 'orbit';
    cmStandShot:  Result := 'standshot';
    cmPuddle:     Result := 'puddle';
    cmFrontQuarterLeft:Result:='front-quarter-left';
    cmFrontQuarterRight:Result:='front-quarter-right';
    cmRiderPass:Result:='rider-pass';
    cmInteraction:Result:='interaction';
    cmCrane:Result:='crane';
    cmRideBy:Result:='ride-by';
    cmPortrait:Result:='portrait';
    cmWheel:Result:='wheel';
    cmSpectator:Result:='spectator';
    cmDog:Result:='dog';
  else
    Result := '?';
  end;
end;

procedure TCinematicCamera.LogCamTargets(const M: TCameraMode;
  const TPos, CamP, LookAt, RouteLook: TVector3; const LookSrc: string;
  const HasRoute: Boolean);
var
  NowTick: QWord;
  LookYaw, DYaw: Single;
  DX, DZ, Dist: Single;
  Force: Boolean;
begin
  if FPreparingShot or not FTraceCamera or not Assigned(Logger) then Exit;

  DX := LookAt.X - CamP.X;
  DZ := LookAt.Z - CamP.Z;
  LookYaw := RadToDeg(ArcTan2(DX, DZ));
  DYaw := LookYaw - FLastLoggedLookYaw;
  while DYaw > 180 do DYaw := DYaw - 360;
  while DYaw < -180 do DYaw := DYaw + 360;

  NowTick := GetTickCount64;
  Force := (M <> FLastLoggedMode) or (Abs(DYaw) >= 12.0);
  if (not Force) and (NowTick < FCamTargetLogNext) then Exit;
  FCamTargetLogNext := NowTick + 250; { 4 Hz steady; jumps/mode change always }
  FLastLoggedLookYaw := LookYaw;
  FLastLoggedMode := M;

  Dist := Sqrt(DX * DX + (LookAt.Y - CamP.Y) * (LookAt.Y - CamP.Y) + DZ * DZ);
  if HasRoute then
    Logger.Info(Format(
      '[CineCam] mode=%s spd=%.2f still=%.2f stat=%d | rider=(%.1f,%.1f,%.1f) '
      + 'cam=(%.1f,%.1f,%.1f) | lookSrc=%s look=(%.1f,%.1f,%.1f) yaw=%.1f dYaw=%.1f dist=%.1f '
      + '| routeLook=(%.1f,%.1f,%.1f) pathSeg=%d pathT=%.3f',
      [ModeName(M), FTargetSpeed, FStillTime, Ord(FStationary),
       TPos.X, TPos.Y, TPos.Z,
       CamP.X, CamP.Y, CamP.Z,
       LookSrc, LookAt.X, LookAt.Y, LookAt.Z, LookYaw, DYaw, Dist,
       RouteLook.X, RouteLook.Y, RouteLook.Z,
       FPathPos.Segment, FPathPos.T]))
  else
    Logger.Info(Format(
      '[CineCam] mode=%s spd=%.2f still=%.2f stat=%d | rider=(%.1f,%.1f,%.1f) '
      + 'cam=(%.1f,%.1f,%.1f) | lookSrc=%s look=(%.1f,%.1f,%.1f) yaw=%.1f dYaw=%.1f dist=%.1f',
      [ModeName(M), FTargetSpeed, FStillTime, Ord(FStationary),
       TPos.X, TPos.Y, TPos.Z,
       CamP.X, CamP.Y, CamP.Z,
       LookSrc, LookAt.X, LookAt.Y, LookAt.Z, LookYaw, DYaw, Dist]));
end;

procedure TCinematicCamera.Setup(AViewport: TCastleViewport;
  ATarget: TCastleTransform; APath: TGamePath);
begin
  FViewport := AViewport;
  FGroupRadius:=0;
  FTarget := ATarget;
  FPath := APath;
  ResetTracking;
  FShot.CameraGround.Valid := False;
  FShot.LookGround.Valid := False;   { new world/target — forget both samples }
  if Assigned(FTarget) then
    FCamPos := TrackingPosition + Vector3(0, MotoAbove, -MotoBehind);
end;

procedure TCinematicCamera.ResetAtTarget;
begin
  ClearNearby;
  ResetTracking;
  Update(0);
end;

function TCinematicCamera.CaptureRetargetFallback:TCameraRetargetFallback;
begin
  Result.Valid:=FTarget<>nil;Result.Target:=FTarget;Result.Path:=FPath;
  Result.Tracking:=FTracking;Result.Shot:=FShot;
  Result.Speed:=FTargetSpeed;Result.Pitch:=FTargetPitchDeg;Result.Radius:=FGroupRadius;
end;

procedure TCinematicCamera.RestoreRetargetFallback;
begin
  if FRetargetFallback.Valid then begin
    FTarget:=FRetargetFallback.Target;FPath:=FRetargetFallback.Path;
    FTracking:=FRetargetFallback.Tracking;FShot:=FRetargetFallback.Shot;
    FTargetSpeed:=FRetargetFallback.Speed;FTargetPitchDeg:=FRetargetFallback.Pitch;
    FGroupRadius:=FRetargetFallback.Radius;
    UpdateCameraTracking(FTracking,FTarget.Translation,FTarget.Direction,FTargetSpeed,0);
    FLastTargetPosition:=FTarget.Translation;FHaveTargetPosition:=True;
    FHeightReady:=False;SyncPathPosition;
  end;
  FRetargetFallback:=Default(TCameraRetargetFallback);FRetargetCutPending:=False;
end;

procedure TCinematicCamera.UpdateRetargetView(const Dt:Single);
var PendingSubject:TCameraRetargetFallback;PendingPathPos:TPathPosition;
    P,D,U:TVector3;
begin
  if not FRetargetFallback.Valid then Exit;
  { While a different rider's shot is waiting, continue the old camera's
    shot instead of leaving a frozen camera behind a moving company. }
  PendingSubject:=CaptureRetargetFallback;PendingPathPos:=FPathPos;
  FTarget:=FRetargetFallback.Target;FPath:=FRetargetFallback.Path;
  FTracking:=FRetargetFallback.Tracking;FShot:=FRetargetFallback.Shot;
  FTargetSpeed:=FRetargetFallback.Speed;FTargetPitchDeg:=FRetargetFallback.Pitch;
  FGroupRadius:=FRetargetFallback.Radius;FPreparingShot:=True;FProbeReady:=True;
  try
    UpdateCameraTracking(FTracking,FTarget.Translation,FTarget.Direction,FTargetSpeed,Dt);
    SyncPathPosition;ComputeMode(FShot.Mode,P,D,U);FrameShot(P,D);
    if FShot.Mode=cmMoto then
      FrameFollowView(P,D,TrackingPosition,TrackingDirection,FTargetPitchDeg,FGroupRadius);
    KeepLensOutsideRiders(P,D);
    FRetargetFallback.Tracking:=FTracking;FRetargetFallback.Shot:=FShot;
    if FProbeReady then begin
      FCamPos:=P;FCamDir:=D;FCamUp:=U;FViewport.Camera.SetView(P,D,U);
    end;
  finally
    FTarget:=PendingSubject.Target;FPath:=PendingSubject.Path;FPathPos:=PendingPathPos;
    FTracking:=PendingSubject.Tracking;FShot:=PendingSubject.Shot;
    FTargetSpeed:=PendingSubject.Speed;FTargetPitchDeg:=PendingSubject.Pitch;
    FGroupRadius:=PendingSubject.Radius;FPreparingShot:=False;
  end;
end;

procedure TCinematicCamera.Retarget(ATarget:TCastleTransform;APath:TGamePath;Cut:Boolean);
var Previous:TCameraRetargetFallback;
begin
  if ATarget=nil then Exit;
  if(FTarget=ATarget)and(FPath=APath)and not Cut then Exit;
  if Cut and(FShot.Mode in[cmRoadside,cmStandShot,cmPuddle])then TryReturnToFollow;
  Previous:=CaptureRetargetFallback;
  FTarget:=ATarget;FPath:=APath;
  ClearNearby;ResetTracking;
  if Cut then begin
    FRetargetFallback:=Previous;
    FRetargetCutPending:=True;
    ForceMode(cmMoto);
  end;
end;

procedure TCinematicCamera.SetGroupRadius(Value:Single);
begin
  if IsNan(Value)or IsInfinite(Value)then Value:=0;
  FGroupRadius:=EnsureRange(Value,0,100);
end;

function TCinematicCamera.TrackingPosition:TVector3;
begin
  if FTracking.Ready then Result:=FTracking.Position else Result:=FTarget.Translation;
end;
function TCinematicCamera.TrackingDirection:TVector3;
begin
  if FTracking.Ready then Result:=CameraTrackingDirection(FTracking)else Result:=FTarget.Direction;
end;

procedure TCinematicCamera.ResetTracking;
begin
  CancelPlannedShot;FPendingDuration:=0;
  if(FViewport<>nil)and(FViewport.Camera<>nil)then ClearCameraPrefetch(PtrUInt(FViewport.Camera));
  FRetargetFallback:=Default(TCameraRetargetFallback);
  FManualPreview:=False;
  FTracking:=Default(TCameraTrackingState);
  FExternalGround.Valid:=False;
  Inc(FShotSerial);
  FRetargetCutPending:=False;
  FShot:=Default(TCameraShotState);
  FShot.Mode := cmMoto;
  FShot.CameraGround.Valid := False;
  FShot.LookGround.Valid := False;
  FShot.FrameGround.Valid := False;
  FShot.GroupReady := False;
  FHeightReady := False;
  FPending := False;
  FStillTime := 0;
  FStationary := False;
  FHaveTargetPosition := False;
  FHeightReady := False;
  FModeTimer := ModeDuration(cmMoto);
  FPuddleCooldown:=0;FPuddleScan:=0;FLastPuddleGroup:=0;
  FDetails:=Default(TDetailSequence);
  FEncounters:=Default(TCameraEncounterTracker);FShotAge:=0;
  FEncounters.Cooldown:=4;
  FInteraction:=0;FLastInteraction:=0;
end;

procedure TCinematicCamera.SetEnabled(const Value: Boolean);
begin
  if FEnabled = Value then Exit;
  FEnabled := Value;
  if Value then ResetTracking else begin FPending:=False;CancelPlannedShot;
    if(FViewport<>nil)and(FViewport.Camera<>nil)then ClearCameraPrefetch(PtrUInt(FViewport.Camera));
  end;
end;

function TCinematicCamera.GetMode: TCameraMode;
begin Result := FShot.Mode end;

function TCinematicCamera.GetPendingMode: Integer;
begin
  if FPending then Result := Ord(FPendingShot.Mode) else Result := -1;
end;

procedure TCinematicCamera.SyncPathPosition;
begin
  if Assigned(FPath) and Assigned(FTarget) and (FPath.PointCount>=2) then
    // Same geometry and current branch as the rider. Project continuously in
    // metres; never quantize a long GPX segment or change the physics cursor.
    FPathPos:=FPath.ProjectFollow(TrackingPosition,FPath.Position,2.0);
end;

procedure TCinematicCamera.SetGroundQuery(const Value: TCameraGroundQuery);
begin
  CancelPlannedShot;
  if(FViewport<>nil)and(FViewport.Camera<>nil)then ClearCameraPrefetch(PtrUInt(FViewport.Camera));
  FGroundQuery := Value;
  FExternalGround.Valid:=False;
  FPending := False;
  FShot.CameraGround.Valid := False;
  FShot.LookGround.Valid := False; { A replacement route may have a different floor. }
  FShot.FrameGround.Valid := False;
  FHeightReady := False;
end;

function TCinematicCamera.ModeDuration(M: TCameraMode): Single;
begin
  case M of
    cmMoto:       Result := 8 + Random * 4;
    cmHelicopter: Result := 6 + Random * 3;
    cmRoadside:   Result := 3.5 + Random;
    cmReverse:    Result := 6 + Random * 3;
    cmLowTrack:   Result := 4 + Random * 2;
    cmOrbit:      Result := 6 + Random * 3;    { 6-9s — a SHORT arc, not a full circle }
    cmStandShot:  Result := 6 + Random * 4;    { 6-10s — restful static view }
    cmPuddle:     Result := FShot.PuddleDuration;
    cmFrontQuarterLeft,cmFrontQuarterRight:Result:=4.5+Random*1.5;
    cmRiderPass:if FShot.EncounterKind=ceOncoming then Result:=2.8 else Result:=3.6;
    cmInteraction:if FShot.EncounterKind=ceSupport then Result:=3.5 else Result:=2.8;
    cmCrane:Result:=CraneTime+0.7;
    cmRideBy:Result:=TrackingTime+0.2;
    cmPortrait:Result:=PortraitTime;
    cmWheel:Result:=WheelTime;
    cmSpectator:Result:=FShot.Detail.Subject.Window;
    cmDog:Result:=3.8;
    else Result := 15;
  end;
end;

function TCinematicCamera.PickMovingShot: TCameraMode;
const DefaultWeight:array[TCameraMode]of Integer=(30,12,16,16,10,0,0,0,11,11,0,0,11,12,9,6,0,0);
var R,Total: Integer;M:TCameraMode;Weight:array[TCameraMode]of Integer;
  function Allowed(Mode:TCameraMode):Boolean;
  begin
    Result:=(Weight[Mode]>0)and(Mode<>FShot.Mode)and
      (FRiderShotsEnabled or not(Mode in[cmFrontQuarterLeft,cmFrontQuarterRight,cmPortrait,cmWheel,cmRideBy]));
    if (Mode in [cmHelicopter,cmCrane]) and (FShot.Mode in [cmHelicopter,cmCrane]) then Result:=False;
    if (Mode in DetailModes) and ((FShot.Mode in DetailModes) or (FGroupRadius>0)) then Result:=False;
    if(FShot.Mode in[cmFrontQuarterLeft,cmFrontQuarterRight])and
      (Mode in[cmFrontQuarterLeft,cmFrontQuarterRight])then Result:=False;
  end;
begin
  Weight:=DefaultWeight;
  if FSmallScreen then begin
    { A wide aerial view makes the rider too small on a phone. Keep the
      overview, but reduce its selection weight fivefold and prevent clusters. }
    if FHelicopterCooldown>0 then Weight[cmHelicopter]:=0
    else Weight[cmHelicopter]:=3;
    if FHelicopterCooldown>0 then Weight[cmCrane]:=0 else Weight[cmCrane]:=2;
  end;
  { No mandatory return behind the rider. Exclude the current shot so every
    cut changes the view; stationary orbit modes remain a separate scenario. }
  Total:=0;
  for M:=Low(TCameraMode)to High(TCameraMode)do if Allowed(M)then Inc(Total,Weight[M]);
  R:=Random(Total);
  for M:=Low(TCameraMode)to High(TCameraMode)do if Allowed(M)then begin
    if R<Weight[M] then Exit(M);
    Dec(R,Weight[M]);
  end;
  Result:=cmMoto;
end;

function TCinematicCamera.GroundYAt(const X, Z: Single; out GY: Single): Boolean;
var
  RayResult: TRayCastResult;
  OriginY: Single;
begin
  Result := False;
  if FForecastOnly then begin
    { Numeric preview must never enqueue GPU readbacks or scene ray casts.
      The real pending shot still probes the terrain before it may commit. }
    GY:=TrackingPosition.Y;Exit(True);
  end;

  { 1) Osm3d height manager — direct query against the terrain mesh.
       Streaming tiles have no colliders, so a raycast would miss there.
       Returns False when (X,Z) is outside the loaded data. }
  if Assigned(FGroundQuery) then
  begin
    if Assigned(FTarget) then OriginY:=SubjectPosition.Y else OriginY:=0;
    Result := FGroundQuery(X, Z, OriginY, GY);
    if Result then Result := not IsNan(GY) and not IsInfinite(GY);
    { False also means GPU readback pending. The dedicated surface provider
      is authoritative: never substitute a rider, prop or another collider. }
    Exit;
  end;

  { 2) Default ElevationGrid map (has collision) — scene raycast straight
       down. Origin is well above the rider so terrain that climbs ahead of
       the rider (the look-ahead point may be on a hill) is still bracketed. }
  if Assigned(FViewport) and Assigned(FTarget) then
  begin
    OriginY := TrackingPosition.Y + 60;
    RayResult := FViewport.Items.PhysicsRayCast(
      Vector3(X, OriginY, Z), Vector3(0, -1, 0), 200);
    if RayResult.Hit then
    begin
      GY := OriginY - RayResult.Distance;
      Result := True;
    end;
  end;
end;

function TCinematicCamera.GroundYRobust(const X, Z: Single; out GY: Single): Boolean;
const
  R = 1.5;   { cross radius — wider than a tile seam, narrower than a tile }
var
  SampleY, Best: Single;
  Any: Boolean;

  procedure TrySample(const SX, SZ: Single);
  begin
    if GroundYAt(SX, SZ, SampleY) then
    begin
      { canopy/roof sanity: a raycast that hit a tree crown or a building far
        above the rider is NOT terrain — taking it as the floor catapults the
        camera up. Plausible slope-side terrain stays well under this cap. }
      if Assigned(FTarget) and
         (SampleY > TrackingPosition.Y + MaxGroundAboveRider) then Exit;
      if (not Any) or (SampleY > Best) then Best := SampleY;
      Any := True;
    end;
  end;

begin
  Any := False;
  Best := 0;
  TrySample(X, Z);          { the point itself }
  TrySample(X + R, Z);      { neighbours rescue a seam right under the point }
  TrySample(X - R, Z);
  TrySample(X, Z + R);
  TrySample(X, Z - R);
  GY := Best;
  Result := Any;
end;

procedure TCinematicCamera.ClampCameraAboveGround(var P: TVector3);
var GY,RefY:Single;
begin
  { Chase, walking and manual orbit do not advance the cinematic tracker.
    A remembered uphill shot or another rider must not select an overhead
    deck at a crossing. Use the live target and an independent hold sample. }
  if not Assigned(FGroundQuery) or not Assigned(FTarget) then
  begin
    ClampAboveGround(P); Exit
  end;
  RefY:=FTarget.Translation.Y;
  if FGroundQuery(P.X,P.Z,RefY,GY) and not IsNan(GY) and not IsInfinite(GY)
    and (GY<=RefY+MaxGroundAboveRider) then
  begin
    FExternalGround.Valid:=True;
    FExternalGround.X:=P.X; FExternalGround.Z:=P.Z; FExternalGround.Y:=GY;
    FExternalReference:=RefY
  end
  else if FExternalGround.Valid and (Abs(RefY-FExternalReference)<1.5) and
    (Sqr(P.X-FExternalGround.X)+Sqr(P.Z-FExternalGround.Z)<Sqr(GroundHoldRadius)) then
    GY:=FExternalGround.Y
  else
  begin
    P.Y:=Max(P.Y,RefY+MinCameraY);
    Exit
  end;
  P.Y:=Max(P.Y,GY+GroundClearance)
end;

function TCinematicCamera.GroundYRemembered(const X, Z: Single;
  const Robust: Boolean; var Sample: TCameraGroundSample;
  out GY: Single): Boolean;
var
  DistSq: Single;
begin
  DistSq := Sqr(X - Sample.X) + Sqr(Z - Sample.Z);
  { Prefer the surface directly under the point. With asynchronous queries,
    taking max() of five probes every frame selects a different subset while
    patches are pending. On a slope that changes the floor by metres even
    though the camera hardly moved. Neighbour probes only bootstrap a shot
    when neither an exact hit nor a recent nearby floor is available. }
  Result := GroundYAt(X, Z, GY);
  if Robust and Result and Assigned(FTarget) and
     (GY > TrackingPosition.Y + MaxGroundAboveRider) then Result := False;
  if FPreparingShot and Assigned(FGroundQuery) and not Result then
    FProbeReady := False;
  if not Result and Sample.Valid and (DistSq < Sqr(GroundHoldRadius)) then
  begin
    GY := Sample.Y;
    Exit(True);
  end;
  { Async terrain misses need time, not four more requests at other points.
    Neighbour rays are only a legacy-map seam fallback. }
  if not Result and Robust and not Assigned(FGroundQuery) then
    Result := GroundYRobust(X, Z, GY);
  if Result then
  begin
    Sample.Valid := True;
    Sample.X := X; Sample.Z := Z; Sample.Y := GY;
  end;
end;

procedure TCinematicCamera.ClampAboveGround(var P: TVector3; const Framing: Boolean);
var
  GY, MinY: Single;
  Found: Boolean;
begin
  if Framing then
    Found := GroundYRemembered(P.X, P.Z, True, FShot.FrameGround, GY)
  else
    Found := GroundYRemembered(P.X, P.Z, True, FShot.CameraGround, GY);
  if Found then
  begin
    MinY := GY + GroundClearance;
    if P.Y < MinY then P.Y := MinY;
    Exit;
  end;

  { Backstop — never drop below the rider's own ground plane (covers the
    case where neither the provider nor the raycast resolved). }
  if Assigned(FTarget) then
  begin
    MinY := SubjectPosition.Y + MinCameraY;
    if P.Y < MinY then P.Y := MinY;
  end;
end;

procedure TCinematicCamera.PlaceRoadsideCamera;
var
  AheadDist, RoadsideSide: Single;
  LP: TPathPosition;
  AheadPos, AheadDir, SideVec: TVector3;
begin
  if not Assigned(FTarget) then Exit;

  { Place camera 30m ahead of current position on path }
  AheadDist := RoadsidePlaceAhead;
  if Assigned(FPath) and (FPath.PointCount >= 2) then
  begin
    LP := FPathPos;
    FPath.AdvanceFollow(LP, AheadDist);
    AheadPos := FPath.RoadCenterAt(LP);
    AheadDir := FPath.FollowDirectionXZ(LP);
  end else begin
    AheadDir := TrackingDirection;
    AheadDir.Y := 0;
    if AheadDir.Length < 0.001 then AheadDir := Vector3(0, 0, 1)
    else AheadDir := AheadDir.Normalize;
    AheadPos := TrackingPosition + AheadDir * AheadDist;
  end;

  { Pick random side }
  if Random(2) = 0 then RoadsideSide := 1.0 else RoadsideSide := -1.0;

  SideVec := TVector3.CrossProduct(AheadDir, Vector3(0, 1, 0));
  if SideVec.Length > 0.001 then SideVec := SideVec.Normalize
  else SideVec := Vector3(1, 0, 0);

  FShot.RoadsideAnchor := AheadPos
    + SideVec * (RoadsideDist * RoadsideSide)
    + Vector3(0, RoadsideAbove, 0);

  { Keep the point on the lane that the passer will occupy. Its Y can
    be zero on a streamed route. Resolve its level only on a large drop
    at the side of the road, during preparation of this fixed shot. }
  FShot.LookGround.X:=AheadPos.X;
  FShot.LookGround.Z:=AheadPos.Z;
  FShot.LookGround.Valid:=False;
end;

function TCinematicCamera.ShotFloor(const X,Z:Single; out FloorY:Single):Boolean;
const
  MaxSideDrop=2.25; { up to 5 m laterally from the road or the rider }
var Rider:TVector3; RoadY,Run,PredictedY:Single;
begin
  Result:=GroundYRemembered(X,Z,True,FShot.CameraGround,FloorY);
  if not Result then Exit;
  Rider:=TrackingPosition;
  if FloorY>=Rider.Y-MaxSideDrop then Exit;
  if FShot.Mode<>cmRoadside then
  begin
    { Orbit and close angles can extend over a parapet. The street
      below the deck is not a suitable reference for the lens. }
    FloorY:=Rider.Y;
    Exit
  end;

  { A roadside lens is placed further ahead. Preserve real descents by
    checking the centre at that station. The probe follows the existing
    async shot gate and never runs once the anchor has been committed. }
  if not GroundYRemembered(FShot.LookGround.X,FShot.LookGround.Z,True,
      FShot.LookGround,RoadY) then
  begin
    if Assigned(FGroundQuery) then Exit(False);
    RoadY:=Rider.Y { legacy map without a collider at the lane centre }
  end;
  Run:=Sqrt(Sqr(FShot.LookGround.X-Rider.X)+Sqr(FShot.LookGround.Z-Rider.Z));
  { Both samples can come from the underpass at the end of a bridge.
    A drop beyond even a steep 18% descent needs a second check against
    the current pitch. Only use the estimate for an implausible level. }
  if RoadY<Rider.Y-0.18*Run-0.75 then
  begin
    PredictedY:=Rider.Y+Run*Tan(DegToRad(EnsureRange(FTargetPitchDeg,-18.0,18.0)));
    if RoadY<PredictedY-MaxSideDrop then RoadY:=PredictedY
  end;
  if FloorY<RoadY-MaxSideDrop then FloorY:=RoadY
end;

function TCinematicCamera.PickStationary: TCameraMode;
begin
  { Mostly restful static shots; an occasional short orbit arc for life.
    Two orbit segments in a row are avoided — after an orbit always cut to
    a static, so the frame never rotates for long. }
  if (FShot.Mode <> cmOrbit) and (Random(100) < OrbitChance) then
    Result := cmOrbit
  else
    Result := cmStandShot;
end;

procedure TCinematicCamera.PlaceStandShot;
var
  Ang, Dist, H: Single;
begin
  if not Assigned(FTarget) then Exit;
  { Random angle / distance / height around the standing rider. Height is
    anchored to the ground UNDER the camera (seam-robust), so a rider stopped
    on a slope gets a valid shot from the uphill side too. Placed ONCE on
    entry — the camera then holds perfectly still (the restful shot). }
  Ang  := Random * 2 * Pi;
  Dist := StandDistMin + Random * (StandDistMax - StandDistMin);
  H    := StandHeightMin + Random * (StandHeightMax - StandHeightMin);
  FShot.StandAnchor := TrackingPosition
    + Vector3(Cos(Ang) * Dist, 0, Sin(Ang) * Dist);
  FShot.StandHeight := H;
  FShot.StandAnchor.Y := TrackingPosition.Y + H;
end;

{ ── Camera computations ── }

procedure TCinematicCamera.TryPuddleShot;
var S:TRoadPuddleSite;Fwd,Side,Axis,Outward,Delta:TVector3;Ahead:Single;
begin
  if not FPuddleReflections or not FAutoSwitch or FStationary or FPending or
    (FTargetSpeed<1.5) or (FPuddleCooldown>0) or (FShotAge<DetailShotMinHold) or
    not(FShot.Mode in [cmMoto,cmReverse,cmLowTrack]) then Exit;
  if FPuddleScan>0 then Exit;
  FPuddleScan:=0.35;
  Fwd:=TrackingDirection;Fwd.Y:=0;if Fwd.LengthSqr<0.01 then Exit;Fwd:=Fwd.Normalize;
  if not FindRoadPuddle(TrackingPosition,Fwd,Max(4.0,FTargetSpeed*0.9),
    EnsureRange(FTargetSpeed*3.0,12.0,32.0),7.5,FLastPuddleGroup,S)then Exit;
  Side:=TVector3.CrossProduct(Fwd,Vector3(0,1,0));Delta:=S.Position-TrackingPosition;
  Ahead:=TVector3.DotProduct(Delta,Fwd);
  Outward:=S.Outward;
  if Outward.LengthSqr<0.1 then begin
    { Open asphalt has no street axis. }
    Axis:=Fwd;
    Outward:=Side;if TVector3.DotProduct(Delta,Side)<0 then Outward:=-Outward;
  end else begin
    Axis:=S.Along;
    if TVector3.DotProduct(Axis,Fwd)<0 then Axis:=-Axis;
    if TVector3.DotProduct(Axis,Fwd)<0.60 then Exit; { crossing street }
  end;
  CancelPlannedShot;FPendingDuration:=0;
  FPendingShot:=Default(TCameraShotState);FPendingShot.Mode:=cmPuddle;
  FPendingShot.Puddle:=S;
  FPendingShot.PuddleDuration:=EnsureRange(Ahead/FTargetSpeed+0.65,2.8,4.5);
  FPendingShot.PuddleTrackAxis:=Axis;
  if TVector3.DotProduct(Outward,Side)<0 then FPendingShot.CloseSide:=-1.55
  else FPendingShot.CloseSide:=1.55;
  { Stay inside the edge at the site, even when the approach was a bend. }
  FPendingShot.RoadsideAnchor:=S.Position-Outward*1.65;
  { A failed terrain probe must not enqueue the same shot every frame. }
  FPuddleCooldown:=3;
  FPending:=True;FPendingAge:=0;TryPendingShot;
end;

function TCinematicCamera.SubjectPosition:TVector3;
begin
  if FShot.Mode in RoadsideDetails then Result:=FShot.Detail.Anchor.Position
  else if FShot.Mode=cmRiderPass then Result:=FShot.Subject.Position
  else if FShot.Mode=cmInteraction then Result:=(FShot.Subject.Position+FShot.Partner.Position)*0.5
  else Result:=TrackingPosition;
end;

function TCinematicCamera.GetEncounterKind:TCameraEncounterKind;
begin
  if FShot.Mode in[cmRiderPass,cmInteraction]then Result:=FShot.EncounterKind else Result:=ceNone;
end;

function TCinematicCamera.GetEncounterRider:Int64;
begin
  if FShot.Mode in[cmRiderPass,cmInteraction]then Result:=FShot.Subject.Id else Result:=0;
end;

function TCinematicCamera.FindSubject(Id:Int64;out Rider:TCameraRider):Boolean;
var I:Integer;
begin
  Rider:=Default(TCameraRider);
  if Id=0 then begin
    Result:=FTarget<>nil;if not Result then Exit;
    Rider.Position:=TrackingPosition;Rider.Direction:=TrackingDirection;
    Rider.Speed:=FTargetSpeed;Rider.Pitch:=FTargetPitchDeg;Exit;
  end;
  for I:=0 to FRiderCount-1 do if FRiders[I].Id=Id then begin Rider:=FRiders[I];Exit(True) end;
  Result:=False;
end;

function TCinematicCamera.RefreshSubject(var Shot:TCameraShotState;Admitting:Boolean):Boolean;
var R:TCameraRider;Detail:TDetailSubject;Lens,Aim,View:TVector3;
  function Refresh(var Subject:TCameraRider):Boolean;
  begin
    Result:=FindSubject(Subject.Id,R);
    if Result then Result:=(R.Position-Subject.Position).Length<=Max(3,FFrameDT*Max(20,Subject.Speed)*3);
    if Result then Subject:=R;
  end;
begin
  if Shot.Mode in RoadsideDetails then begin
    if not FindDetail(Shot.Detail.Subject.Kind,Shot.Detail.Subject.Id,True,Detail,nil,
      not Admitting) then Exit(False);
    if not UpdateDetail(Shot.Detail,Detail,FFrameDT) then Exit(False);
    if Shot.Mode=cmSpectator then begin
      { Also check where the face is relative to the lens. During a
        sharp turn the rider and the camera can be on different sides. }
      FrameDetail(Shot.Detail,Shot.Age,DetailScale,Lens,Aim);
      View:=Lens-Aim;View.Y:=0;
      if TVector3.DotProduct(Detail.Facing,View)<0.32*View.Length then Exit(False);
    end;
    Exit(True);
  end;
  if Shot.Mode=cmPortrait then UpdatePortrait(Shot,FFrameDT);
  if not(Shot.Mode in[cmRiderPass,cmInteraction])then Exit(True);
  Result:=Refresh(Shot.Subject);
  if Result and(Shot.Mode=cmInteraction)then Result:=Refresh(Shot.Partner)and
    ((Shot.Subject.Position-Shot.Partner.Position).Length<24);
end;

function TCinematicCamera.ClearShotPath(const AFrom,ATo:TVector3):Boolean;
var Delta:TVector3;Hit:TRayCastResult;Distance:Single;
begin
  if Assigned(FClearPathQuery)then Exit(FClearPathQuery(AFrom,ATo));
  Result:=True;
  if Assigned(FGroundQuery)then Exit; { streaming geometry uses the owner query }
  Delta:=ATo-AFrom;Distance:=Delta.Length;
  if Distance<0.01 then Exit;
  { Legacy maps have colliders. The last metre belongs to the subject. }
  Hit:=FViewport.Items.PhysicsRayCast(AFrom,Delta/Distance,Max(0.01,Distance-1));
  Result:=not Hit.Hit;
end;

function TCinematicCamera.CloseShotSafe(const P:TVector3):Boolean;
var Focus:TVector3;
begin
  if FShot.Mode in DetailModes then Focus:=FShot.Aim
  else Focus:=SubjectPosition+Vector3(0,0.95,0);
  { The destination has already passed the terrain/clearance probes. A cut
    needs a clear view of its subject, not a flyable path from the old lens. }
  Result:=ClearShotPath(P,Focus);
  if Result and(FShot.Mode=cmInteraction)then
    Result:=ClearShotPath(P,FShot.Subject.Position+Vector3(0,1,0))and
      ClearShotPath(P,FShot.Partner.Position+Vector3(0,1,0));
end;

procedure TCinematicCamera.AnticipateRiders(var P,D:TVector3);
var Lens:TPeopleLensPath;I:Integer;V,Aim:TVector3;Dt,Lift,Floor,Previous:Single;
  procedure Offer(const Feet,Fwd:TVector3;Speed:Single;Walker:Boolean);
  var Offset:TVector3;
  begin
    { Three overlapping samples cover the corners of the final safety box
      as well as a helmet. No broad-phase search beyond the camera list. }
    if (Abs(Feet.X-P.X)>30) or (Abs(Feet.Z-P.Z)>30) then Exit;
    Lens.Offer(Feet,Fwd,Speed,2.22,False);
    if Walker then Exit;
    Offset:=Fwd*0.68;
    Lens.Offer(Feet-Offset,Fwd,Speed,2.22,False);
    Lens.Offer(Feet+Offset,Fwd,Speed,2.22,False);
  end;
begin
  if not (FShot.Mode in TimedCameraShots) then Exit;
  { This filter belongs to the individual shot and its replay checkpoint.
    A pending shot is sampled from its start, without advancing the filter. }
  Dt:=FFrameDT;
  if FPreparingShot then begin
    Dt:=0;FShot.Guard:=Default(TPeopleLensState);FShot.RiseFloor:=0;FShot.GuardDrop:=0;
  end;
  Aim:=FShot.Aim;V:=TrackingDirection*FTargetSpeed;
  LensMotion(V,Aim);
  Previous:=FShot.Guard.Lift;
  Lens.Start(FShot.Guard,P,V,Dt,0,False);
  { A cyclist's near edge reaches us before their centre. During the
    ascent, do not rely on clearance that will be gained only by the
    predicted time of closest approach. Keep the downhill prediction. }
  if FShot.Mode=cmCrane then Lens.Velocity.Y:=Min(0.0,Lens.Velocity.Y);
  if FShot.Mode in RoadsideDetails then
    Offer(FTarget.Translation,FTarget.Direction,FTargetSpeed,False);
  for I:=0 to FRiderCount-1 do with FRiders[I] do
    Offer(Position,Direction,Speed,OnFoot);
  Lift:=Lens.Resolve(FShot.Guard,Dt);
  if FShot.Mode=cmCrane then begin
    { Let the normal rise catch the safety lift. Do not dip when the
      overtaking rider drops out of the near field. }
    Floor:=TrackingPosition.Y;
    if Lift>0.001 then FShot.RiseFloor:=Max(FShot.RiseFloor,P.Y+Lift-Floor);
    Lift:=Max(Lift,FShot.RiseFloor+Floor-P.Y);
  end else if not Lens.Cut and (Dt>0) and (Lift<Previous) then begin
    { Ease back down to a wheel or face after an overtake. Limit only the
      release. Full clearance is still mandatory on the way up. }
    FShot.GuardDrop:=Min(3.0,FShot.GuardDrop+12*Dt);
    Lift:=Max(Lift,Previous-FShot.GuardDrop*Dt);
    FShot.Guard.Lift:=Lift;
  end else if Lens.Cut or (Dt>0) then FShot.GuardDrop:=0;
  if Lift<=0.0001 then Exit;
  P.Y:=P.Y+Lift;
  D:=Aim-P;
  if D.LengthSqr>0.00001 then D:=D.Normalize else D:=TrackingDirection;
  ClampDownPitch(D,MaxLookDownSin);
end;

procedure TCinematicCamera.KeepLensOutsideRiders(var P,D:TVector3);
var I,Pass:Integer;R:TCameraRider;FromP,Focus:TVector3;Top,Dt,Lift:Single;
  Lifted:Boolean;
begin
  AnticipateRiders(P,D);
  { A small safety cut, held for the rest of this shot. Releasing the offset
    every frame would make a drafting rider push the camera up and down. }
  if FShot.Mode in DetailModes then Focus:=FShot.Aim
  else Focus:=P+D*Max(2,(SubjectPosition+Vector3(0,1,0)-P).Length);
  P.Y:=P.Y+FShot.LensLift;Lifted:=False;
  for Pass:=0 to FRiderCount+1 do begin
    { A safety lift used to re-aim at the nearby rider, tilting the road
      underneath the HUD. Compose the final lens, then check its clearance.
      Retrying only after a new lift also checks the framing pullback. }
    if FShot.Mode=cmMoto then begin
      { Re-aim after the held safety lift BEFORE applying the visible-road
        limit. Keeping the old low-lens direction here would retreat much
        too far to fit the rider below it, needlessly shrinking the rider. }
      if FShot.LensLift>0 then begin
        D:=Focus-P;if D.LengthSqr>0.001 then D:=D.Normalize;
      end;
      FrameFollowView(P,D,TrackingPosition,TrackingDirection,FTargetPitchDeg,FGroupRadius);
    end;
    Top:=P.Y;Dt:=0;FromP:=P;
    if not FPreparingShot and FHaveTargetPosition then begin
      FromP:=FCamPos;Dt:=FFrameDT;
    end;
    for I:=-1 to FRiderCount-1 do begin
      if I<0 then begin
        if not FindSubject(0,R)then Continue;
        { Composition uses the stable anchor; collision safety uses the real
          rider, including a genuine lateral move during the camera delay. }
        R.Position:=FTarget.Translation;R.Direction:=FTarget.Direction;
        { A portrait is mounted above the front wheel of its OWN bike.
          It is safe ahead of the face and above the bars. Retain the
          full swept box for every other rider and for unsafe positions. }
        if (FShot.Mode=cmPortrait) and (P.Y>R.Position.Y+0.98) and
           (TVector3.DotProduct(P-FShot.Aim,R.Direction)>0.42) and
           (TVector3.DotProduct(P-R.Position,R.Direction)>0.56) then Continue;
      end else R:=FRiders[I];
      if CameraCrossesRider(FromP,P,R,Dt)then Top:=Max(Top,R.Position.Y+2.8);
    end;
    Lift:=Max(0,Top-P.Y);
    if Lift<=0.0001 then Break;
    P.Y:=Top;FShot.LensLift:=FShot.LensLift+Lift;Lifted:=True;
    if FShot.Mode<>cmMoto then Break;
  end;
  if Lifted and not FPreparingShot then Inc(FShotSerial);
  if (FShot.LensLift>0)and(FShot.Mode<>cmMoto) then begin
    D:=Focus-P;if D.LengthSqr>0.001 then D:=D.Normalize;
  end;
end;

procedure TCinematicCamera.PrepareRiderShot(const Rider:TCameraRider;
  Kind:TCameraEncounterKind);
var Side:TVector3;
begin
  CancelPlannedShot;FPendingDuration:=0;
  FPendingShot:=Default(TCameraShotState);FPendingShot.Mode:=cmRiderPass;
  FPendingShot.Subject:=Rider;FPendingShot.EncounterKind:=Kind;
  Side:=TVector3.CrossProduct(Rider.Direction,Vector3(0,1,0));
  FPendingShot.CloseSide:=1;
  if TVector3.DotProduct(FCamPos-Rider.Position,Side)<0 then FPendingShot.CloseSide:=-1;
  FPending:=True;FPendingAge:=0;TryPendingShot;
end;

procedure TCinematicCamera.OfferInteraction(Serial:QWord;FirstId,SecondId:Int64);
begin
  FInteraction:=Serial;FInteractionA:=FirstId;FInteractionB:=SecondId;
end;

procedure TCinematicCamera.PrepareInteraction(const A,B:TCameraRider;
  Kind:TCameraEncounterKind;Serial:QWord);
var Side,Fwd,Span:TVector3;
begin
  CancelPlannedShot;FPendingDuration:=0;
  FPendingShot:=Default(TCameraShotState);FPendingShot.Mode:=cmInteraction;
  FPendingShot.Subject:=A;FPendingShot.Partner:=B;FPendingShot.EncounterKind:=Kind;
  FPendingShot.EventSerial:=Serial;Fwd:=A.Direction;Fwd.Y:=0;
  if Fwd.LengthSqr<0.01 then Fwd:=Vector3(0,0,1)else Fwd:=Fwd.Normalize;
  Side:=TVector3.CrossProduct(Fwd,Vector3(0,1,0));
  Span:=B.Position-A.Position;Span.Y:=0;
  if Kind=ceSupport then begin
    { Look over the helper's outside shoulder at the hand on the back. }
    if TVector3.DotProduct(Span,Side)>0 then Side:=-Side;
    FPendingShot.PairView:=(-Fwd*0.88+Side*0.48).Normalize;
  end else if(Kind=cePedestrian)and(FPath<>nil)and(FPath.PointCount>=2)then
    { The passer-by occupies the edge. Film along the carriageway so a
      bridge parapet/fence does not hide the legs from an off-road lens. }
    FPendingShot.PairView:=-FPath.FollowDirectionXZ(FPathPos)
  else if Span.LengthSqr>0.1 then
    { Put the pair across the wide dimension of the frame, at similar depth.
      A generic rider angle required retreating 25 m on a wide street. }
    FPendingShot.PairView:=TVector3.CrossProduct(Span,Vector3(0,1,0)).Normalize
  else FPendingShot.PairView:=-Fwd;
  FPendingShot.CloseSide:=1;
  if(Kind<>ceSupport)and
    (TVector3.DotProduct(FCamPos-(A.Position+B.Position)*0.5,FPendingShot.PairView)<0)then
    FPendingShot.CloseSide:=-1;
  FPending:=True;FPendingAge:=0;TryPendingShot;
  { Try the other side once if a wall/terrain hides either participant.
    Once committed, the shot keeps its side; no left/right reconsideration. }
  if FPending then begin
    FPendingShot.CloseSide:=-FPendingShot.CloseSide;TryPendingShot;
  end;
end;

procedure TCinematicCamera.TryInteractionShot;
var A,B:TCameraRider;
begin
  if not FAutoSwitch or not FRiderShotsEnabled or(FInteraction=0)or
    (FInteraction=FLastInteraction)or(FShotAge<0.8)or FPending or
    (FShot.Mode in [cmCrane,cmInteraction,cmRideBy,cmPortrait,cmWheel,cmSpectator,cmDog]) then Exit;
  if not FindSubject(FInteractionA,A)or not FindSubject(FInteractionB,B)then Exit;
  if((A.Position-B.Position).Length>3)or
    (((A.Position+B.Position)*0.5-TrackingPosition).Length>22)then Exit;
  FLastInteraction:=FInteraction;
  FEncounters.Cooldown:=Max(FEncounters.Cooldown,12);
  FEncounters.PeopleCooldown:=Max(FEncounters.PeopleCooldown,8);
  PrepareInteraction(A,B,ceSupport,FInteraction);
end;

procedure TCinematicCamera.TryRiderShot(const Dt:Single);
var Index:Integer;Kind:TCameraEncounterKind;Player:TCameraRider;
begin
  { A group centre is not a person for automatic two-person encounters.
    Explicit interactions use the real participant ids and remain enabled. }
  if FGroupRadius>0 then Exit;
  Index:=UpdateCameraEncounters(FEncounters,FRiders,FRiderCount,
    TrackingPosition,TrackingDirection,FTargetSpeed,Dt,
    FRiderShotsEnabled and FAutoSwitch and not FStationary and not FPending and
    (FShotAge>=DetailShotMinHold)and
    (FShot.Mode in[cmMoto,cmReverse,cmLowTrack,cmFrontQuarterLeft,cmFrontQuarterRight]),Kind,
    FRiderShotsEnabled and FAutoSwitch and not FPending and(FShotAge>=1.2)and
    not(FShot.Mode in SafeReturnModes) and not(FShot.Mode in [cmCrane,cmWheel,cmPortrait,cmRideBy]));
  if Index>=0 then begin
    if Kind=cePedestrian then begin
      FindSubject(0,Player);PrepareInteraction(Player,FRiders[Index],Kind,0);
    end else PrepareRiderShot(FRiders[Index],Kind);
  end;
end;

{ Use the road under the subject, not a ray against a tile's complete
  bounds. The projected path position also belongs to this shot during
  prefetch. A missing width or a rider off the path gives no useful edge. }
function TCinematicCamera.TrackingRoad(const T,F:TVector3;out RoadSide:TVector3;
  out HalfWidth,Across:Single):Boolean;
var Axis:TVector3;
begin
  Result:=False;
  if (FPath=nil) or (FPath.PointCount<2) then Exit;
  HalfWidth:=0.5*FPath.RoadWidthAt(FPathPos);
  if HalfWidth<1.2 then Exit;
  Axis:=FPath.FollowDirectionXZ(FPathPos);
  { A return leg can share its centerline with the outgoing leg. }
  if TVector3.DotProduct(Axis,F)<0 then Axis:=-Axis;
  if TVector3.DotProduct(Axis,F)<0.80 then Exit;
  RoadSide:=Vector3(-Axis.Z,0,Axis.X);
  Across:=TVector3.DotProduct(T-FPath.RoadCenterAt(FPathPos),RoadSide);
  Result:=Abs(Across)<=HalfWidth+0.2
end;

function TCinematicCamera.TrackingSide(Preferred,Reach:Single):Single;
var S:TVector3;HalfWidth,Across:Single;
begin
  Result:=Preferred;
  { Choose once for the complete shot, including its preview and replay.
    Never sweep through the bicycle when the rider changes lanes. }
  if TrackingRoad(TrackingPosition,TrackingDirection,S,HalfWidth,Across) and
     (Across*Preferred>0.30) and (HalfWidth-Across*Preferred<Reach+0.55) then
    Result:=-Preferred
end;

procedure TCinematicCamera.FitTrackingLens(const T,F:TVector3;MinSide:Single;var Lens:TVector3);
var S,Along:TVector3;HalfWidth,Across,Offset,Room,Excess,Back:Single;
begin
  if not TrackingRoad(T,F,S,HalfWidth,Across) then Exit;
  Offset:=TVector3.DotProduct(Lens-T,S);
  { A tracking shot may reach a narrower section or the rider can move
    outwards. Reserve the near plane and the space occupied by a kerb,
    railing or pole. Ease the last 40 cm, keeping the subject in frame. }
  Room:=Max(MinSide,HalfWidth-0.55-Sign(Offset)*Across);
  Excess:=Abs(Offset)-Room;
  if Excess<=-0.20 then Exit;
  if Excess<0.20 then Excess:=Sqr(Excess+0.20)/0.80;
  { A HUD or narrow field of view can move the lens farther out while
    fitting the rider. Spend that extra distance along the road. }
  if FShot.Mode in [cmLowTrack,cmFrontQuarterLeft,cmFrontQuarterRight] then begin
    Along:=Vector3(S.Z,0,-S.X);
    if FShot.Mode=cmLowTrack then Along:=-Along;
    Back:=Max(0.0,TVector3.DotProduct(Lens-T,Along));
    Lens:=Lens+Along*(Sqrt(Sqr(Back)+Excess*(2*Abs(Offset)-Excess))-Back)
  end;
  Lens:=Lens-S*(Sign(Offset)*Excess)
end;

procedure TCinematicCamera.AlignCrane(const T,F:TVector3;var Lens:TVector3);
var LP:TPathPosition;Center,Back,Delta,Near,Far:TVector3;
  Distance,Bend,Weight,RangeSq:Single;
begin
  if (FPath=nil) or (FPath.PointCount<2) then Exit;
  { Keep the lens over the lane on bends. Preserve the deliberate
    lateral move on straight roads. Avoid snapping to the centre line
    at route ends, sharp hairpins or when riding off the route. }
  Center:=FPath.RoadCenterAt(FPathPos);
  Delta:=Center-T;Delta.Y:=0;RangeSq:=Delta.LengthSqr;
  if RangeSq>=64 then Exit;
  Distance:=TVector3.DotProduct(T-Lens,F);
  if Distance<=4 then Exit;
  LP:=FPathPos;FPath.AdvanceFollow(LP,-Distance);
  Back:=FPath.RoadCenterAt(LP);Delta:=Center-Back;Delta.Y:=0;
  Bend:=TVector3.DotProduct(Delta,F)/Distance;
  Weight:=EnsureRange((Bend-0.42)/0.42,0,1)*EnsureRange((64-RangeSq)/48,0,1)*
          EnsureRange((Abs(Delta.X*F.Z-Delta.Z*F.X)-0.25)/1.8,0,1)*
          EnsureRange(3-Delta.Length/Distance*2,0,1);
  if Weight<=0 then Exit;
  Weight:=Sqr(Weight)*(3-2*Weight);
  { A short symmetric chord avoids following each tiny turn of the GPX.
    Preserve the deliberate vertical lift instead of inheriting map noise. }
  FPath.AdvanceFollow(LP,-2.5);Near:=FPath.RoadCenterAt(LP);
  FPath.AdvanceFollow(LP,5);Far:=FPath.RoadCenterAt(LP);
  if (Far-Near).LengthSqr<36 then Back:=Back*0.5+(Near+Far)*0.25;
  Back.Y:=Lens.Y;
  Lens:=Lens+(Back-Lens)*Weight;
end;

procedure TCinematicCamera.ComputeMode(M: TCameraMode; out P, D, U: TVector3);
var
  TPos, Fwd, Side, LookAt, RouteLook: TVector3;
  LP: TPathPosition;
  GY: Single;
  HDir: TVector3;
  HLen: Single;
  LookSrc: string;
  HasRoute: Boolean;
begin
  U := Vector3(0, 1, 0);
  TPos := TrackingPosition;
  Fwd := TrackingDirection;
  Fwd.Y := 0;
  if Fwd.Length > 0.001 then Fwd := Fwd.Normalize else Fwd := Vector3(0, 0, 1);
  Side := TVector3.CrossProduct(Fwd, Vector3(0, 1, 0));
  if Side.Length > 0.001 then Side := Side.Normalize else Side := Vector3(1, 0, 0);
  LookSrc := 'none';
  HasRoute := False;
  RouteLook := TPos;
  LookAt := TPos + Vector3(0, 1.2, 0);

  case M of
    cmCrane:
    begin
      FrameCrane(TPos,Fwd,Side,FShot.Age,FShot.CloseSide,DegToRad(FTargetPitchDeg),P,LookAt);
      AlignCrane(TPos,Fwd,P);
    end;
    cmRideBy:
      FrameTracking(TPos,Fwd,Side,FShot.Age,FShot.CloseSide,DegToRad(FTargetPitchDeg),DetailScale,P,LookAt);
    cmPortrait:
      FramePortrait(TPos,Fwd,Side,FShot.Head,FShot.Age,FShot.CloseSide,DegToRad(FTargetPitchDeg),DetailScale,P,LookAt);
    cmWheel:
      FrameWheel(TPos,Fwd,Side*FShot.CloseSide,FShot.Age,DegToRad(FTargetPitchDeg),DetailScale,P,LookAt);
    cmSpectator,cmDog:
      FrameDetail(FShot.Detail,FShot.Age,DetailScale,P,LookAt);
    cmInteraction:
    begin
      TPos:=SubjectPosition;
      P:=TPos+FShot.PairView*(6.5*FShot.CloseSide)+Vector3(0,1.9,0);
      LookAt:=TPos+Vector3(0,1,0);LookSrc:='interaction:pair';
    end;
    cmFrontQuarterLeft,cmFrontQuarterRight,cmRiderPass:
    begin
      if M=cmRiderPass then begin
        TPos:=FShot.Subject.Position;Fwd:=FShot.Subject.Direction;Fwd.Y:=0;
        if Fwd.LengthSqr>0.001 then Fwd:=Fwd.Normalize else Fwd:=Vector3(0,0,1);
        Side:=TVector3.CrossProduct(Fwd,Vector3(0,1,0));
      end;
      P:=TPos+Fwd*3.3+Side*(2.35*FShot.CloseSide)+Vector3(0,1.45,0);
      LookAt:=TPos+Vector3(0,0.95,0);
      LookSrc:='close:rider';
    end;
    cmMoto:
    begin
      { Motorcycle following — behind + above, looking ahead on the rider route }
      P := TPos - Fwd * MotoBehind + Vector3(0, MotoAbove, 0);
      if Assigned(FPath) and (FPath.PointCount >= 2) then
      begin
        LP := FPathPos;
        FPath.AdvanceFollow(LP, MotoLookAhead);
        LookAt := FPath.RoadCenterAt(LP);
        { Route Y is unreliable on streamed maps (the route's elevation does
          not match the terrain mesh the rider actually rides on), which made
          this point sit BELOW the surface so the cam looked into the ground.
          Pin the look-ahead height to the real ground under that XZ. }
        if GroundYRemembered(LookAt.X, LookAt.Z, False, FShot.LookGround, GY) then
          LookAt.Y := GY + 1.5
        else
          LookAt.Y := TPos.Y + 1.5;
        RouteLook := LookAt;
        HasRoute := True;
        { 82% rider / 18% road ahead: the rider is the SUBJECT of the rear
          view (whole model centered in frame), the ahead-point only steers
          the framing into upcoming turns }
        LookAt := LookAt * 0.18 + (TPos + Vector3(0, MotoAimHeight, 0)) * 0.82;
        LookSrc := 'moto:0.18*route+0.82*rider';
      end
      else
      begin
        LookAt := TPos + Fwd * 3.2 + Vector3(0, MotoAimHeight, 0);
        LookSrc := 'moto:fwd3.2(no-path)';
      end;
    end;

    cmHelicopter:
    begin
      { High wide shot — shows road layout and group. Placed far back + to
        the side + high; the height also respects the terrain under the
        CAMERA (a hill behind the rider must not eat the altitude). }
      P := TPos - Fwd * HeliBehind + Side * HeliSide + Vector3(0, HeliAbove, 0);
      if GroundYRemembered(P.X, P.Z, True, FShot.CameraGround, GY) and
         (P.Y < GY + HeliAbove * 0.7) then
        P.Y := GY + HeliAbove * 0.7;
      if Assigned(FPath) and (FPath.PointCount >= 2) then
      begin
        LP := FPathPos;
        FPath.AdvanceFollow(LP, HeliLookAhead);
        LookAt := FPath.RoadCenterAt(LP);
        if GroundYRemembered(LookAt.X, LookAt.Z, False, FShot.LookGround, GY) then
          LookAt.Y := GY + 1.0
        else
          LookAt.Y := TPos.Y + 1.0;
        RouteLook := LookAt;
        HasRoute := True;
        { 70% road ahead, 30% rider — a helicopter frames the ROUTE; the old
          50/50 pulled the aim onto the rider 12 m away and the cam stared
          almost straight down: the frame was all ground, which read as
          "flying half a meter above the terrain" }
        LookAt := LookAt * 0.7 + (TPos + Vector3(0, 1, 0)) * 0.3;
        LookSrc := 'heli:0.7*route+0.3*rider';
      end
      else
      begin
        LookAt := TPos + Fwd * 40 + Vector3(0, 1, 0);
        LookSrc := 'heli:fwd40(no-path)';
      end;
      { WIDE-shot guarantee: if the look point ended up too close horizontally
        (a short route look-ahead, sharp switchback), push it away along the
        same bearing until the down-pitch is <= ~32 deg — the horizon stays in
        frame no matter what the path data does. }
      HDir := LookAt - P; HDir.Y := 0;
      HLen := HDir.Length;
      if HLen < (P.Y - LookAt.Y) * HeliMinFlatPerHeight then
      begin
        if HLen > 0.001 then HDir := HDir * (1.0 / HLen) else HDir := Fwd;
        LookAt := Vector3(P.X, LookAt.Y, P.Z)
          + HDir * ((P.Y - LookAt.Y) * HeliMinFlatPerHeight);
        LookSrc := LookSrc + '+wideClamp';
      end;
    end;

    cmRoadside:
    begin
      { Static camera — placed once, watches riders pass }
      if FPreparingShot and ShotFloor(FShot.RoadsideAnchor.X,
        FShot.RoadsideAnchor.Z, GY) then
        FShot.RoadsideAnchor.Y := GY + RoadsideAbove;
      P := FShot.RoadsideAnchor;
      LookAt := TPos + Vector3(0, 1.0, 0);
      LookSrc := 'roadside:rider';
    end;

    cmPuddle:
    begin
      { Travel in the rider's lane on approach. Near the site ease into
        a parallel track along the actual road tangent. Projecting the
        entry heading all the way around a bend could put the lens in trees
        on the opposite verge. Both tracks keep moving with the rider. }
      HDir:=FShot.PuddleTrackAxis;
      HLen:=TVector3.DotProduct(FShot.RoadsideAnchor-TPos,HDir);
      P:=FShot.RoadsideAnchor-HDir*(HLen+1.25);
      HLen:=EnsureRange((HLen-4.0)/12.0,0.0,1.0);
      HLen:=HLen*HLen*(3-2*HLen);
      P:=P+(TPos+Side*FShot.CloseSide-Fwd*1.25-P)*HLen;
      P.Y:=TPos.Y+0.55;
      if GroundYRemembered(P.X,P.Z,False,FShot.CameraGround,GY) then begin
        { Another level, embankment or obstruction is not a usable low shot. }
        if FPreparingShot and(Abs(GY-FShot.Puddle.Position.Y)>0.6)then FProbeReady:=False;
        P.Y:=GY+0.55;
      end;
      { Let the reflection slide under the lens. Avoid whipping around
        to look backwards once the centre has passed. }
      LookAt:=FShot.Puddle.Position;
      HLen:=2.8-TVector3.DotProduct(LookAt-P,HDir);
      LookAt:=LookAt+HDir*(0.5*(HLen+Sqrt(Sqr(HLen)+1.0)));
      LookSrc:='puddle:reflection';
    end;

    cmReverse:
    begin
      { Motorcycle ahead — looking back at approaching rider }
      P := TPos + Fwd * ReverseAhead + Vector3(0, ReverseAbove, 0);
      LookAt := TPos + Vector3(0, 1.2, 0);
      LookSrc := 'reverse:rider';
    end;

    cmLowTrack:
    begin
      { Low angle from the roadside — dramatic, close. Anchor the height to
        the GROUND under the camera's own XZ (seam-robust), not the rider's
        Y: where the road is cut into a slope the side terrain sits above the
        rider, so a rider-relative low cam ended up inside the hillside. }
      P := TPos + Side * (LowTrackSide*FShot.CloseSide);
      FitTrackingLens(TPos,Fwd,2.1,P);
      if ShotFloor(P.X,P.Z,GY) then
        P.Y := GY + LowTrackAbove
      else
        P.Y := TPos.Y + LowTrackAbove;
      LookAt := TPos + Vector3(0, 1.0, 0);
      LookSrc := 'lowtrack:rider';
    end;

    cmOrbit:
    begin
      { STATIONARY-RIDER scenario — a SHORT slow arc around the standing
        rider (6-9 s at ~9 deg/s ≈ a 60-80 deg sweep, then a cut to a static
        shot — continuous rotation is dizzying). FShot.OrbitAngle is advanced in
        Update (it has the DT); here we only place the camera on that
        azimuth. Radius breathes gently along the arc. Height is anchored to
        the ground UNDER the camera (seam-robust) like cmLowTrack, so
        arcing around a rider stopped on a slope never buries the cam in the
        hillside on the uphill part. }
      GY := FShot.OrbitRadius + OrbitBreathAmp * Sin(FShot.OrbitAngle * 0.5);  { GY reused as radius }
      P := TPos + Vector3(Cos(FShot.OrbitAngle) * GY, 0, Sin(FShot.OrbitAngle) * GY);
      if ShotFloor(P.X,P.Z,GY) then
        P.Y := GY + OrbitHeight
      else
        P.Y := TPos.Y + OrbitHeight;
      LookAt := TPos + Vector3(0, 1.2, 0);   { rider's chest }
      LookSrc := 'orbit:rider';
    end;

    cmStandShot:
    begin
      { STATIONARY-RIDER scenario — perfectly still camera at a random angle,
        placed once on entry (PlaceStandShot). The restful default shot the
        scenario keeps returning to between short orbit arcs. }
      if FPreparingShot and ShotFloor(FShot.StandAnchor.X,
        FShot.StandAnchor.Z, GY) then
        FShot.StandAnchor.Y := GY + FShot.StandHeight;
      P := FShot.StandAnchor;
      LookAt := TPos + Vector3(0, 1.2, 0);   { rider's chest }
      LookSrc := 'standshot:rider';
    end;
  end;

  case M of
    cmRideBy: FitTrackingLens(TPos,Fwd,2.05,P);
    cmWheel: FitTrackingLens(TPos,Fwd,1.24,P);
    cmFrontQuarterLeft,cmFrontQuarterRight: FitTrackingLens(TPos,Fwd,0.70,P);
  end;
  FShot.Aim:=LookAt;
  { Clamp the camera above ground FIRST, then aim. If we aimed before
    clamping, a clamp that lifts P (e.g. on a descent, where the ground
    behind the rider sits higher than the rider) would leave the look
    direction pointing at the camera's OLD position — which reads as the
    moto cam staring straight into the ground. }
  ClampAboveGround(P);
  if not FPreparingShot then SmoothHeight(P);
  D := LookAt - P;
  if D.Length > 0.001 then D := D.Normalize
  else D := Fwd;

  { per-mode down-pitch limit — see ClampDownPitch; re-applied once more in
    Update AFTER AdjustForGroup, because the group re-aim runs last }
  ClampDownPitch(D, MaxLookDownSin);

  { DIAG: targets found for this frame (throttled inside). }
  LogCamTargets(M, TPos, P, LookAt, RouteLook, LookSrc, HasRoute);
end;

{ Never look more steeply down than MaxDownSin. If the aim is steeper — e.g.
  a close side cam lifted high by a terrain height spike, or the GROUP
  re-aim from a high helicopter — flatten the pitch to the limit keeping the
  horizontal heading, so the (0,1,0) up vector stays well-defined and the
  frame keeps the horizon instead of showing bare ground. D must be a unit
  vector; a near-vertical D keeps its (tiny) horizontal heading. }
procedure TCinematicCamera.ClampDownPitch(var D: TVector3; const MaxDownSin: Single);
var
  HDir: TVector3;
  HLen: Single;
begin
  if D.Y >= -MaxDownSin then Exit;
  HLen := Sqrt(1.0 - MaxDownSin * MaxDownSin);        { horizontal part of a unit dir }
  HDir := Vector3(D.X, 0, D.Z);
  if HDir.Length > 0.001 then HDir := HDir.Normalize
  else HDir := Vector3(1, 0, 0);                       { aim ~straight down: any heading }
  D := HDir * HLen + Vector3(0, -MaxDownSin, 0);       { unit length, pitch = asin(MaxDownSin) }
end;

{ ── Nearby riders ── }

procedure TCinematicCamera.ClearNearby;
begin FNearbyCount := 0;FRiderCount:=0;FInteraction:=0 end;

procedure TCinematicCamera.AddNearby(const APos: TVector3);
begin
  if FNearbyCount >= Length(FNearby) then SetLength(FNearby, FNearbyCount + 8);
  FNearby[FNearbyCount] := APos;
  Inc(FNearbyCount);
end;

procedure TCinematicCamera.AddNearbyRider(Id:Int64;const Position,Direction:TVector3;
  Speed,Pitch:Single;OnFoot:Boolean);
begin
  if(Id=0)or(FRiderCount>=Length(FRiders))or(FTarget=nil)or
    (((Position-TrackingPosition).Length>36)and((Position-FCamPos).Length>12))then Exit;
  AddNearby(Position);
  FRiders[FRiderCount].Id:=Id;FRiders[FRiderCount].Position:=Position;
  FRiders[FRiderCount].Direction:=Direction;FRiders[FRiderCount].Speed:=Speed;
  FRiders[FRiderCount].Pitch:=Pitch;FRiders[FRiderCount].OnFoot:=OnFoot;Inc(FRiderCount);
end;

procedure TCinematicCamera.AdjustForGroup(var P, D: TVector3);
var
  I: Integer;
  Center, CamRight, ToR, GroupDirection: TVector3;
  MaxSide, SD, Pull, TotalWeight, Weight, BaseYaw, BasePitch,
    GroupYaw, GroupPitch, Alpha, Pitch: Single;

  function Fade(const A,B,Value:Single):Single;
  begin
    Result:=EnsureRange((Value-A)/(B-A),0.0,1.0);
    Result:=Result*Result*(3-2*Result);
  end;

  function RiderWeight(const Pos: TVector3): Single;
  var ToLens:TVector3; Depth, Distance:Single;
  begin
    Result := EnsureRange((30.0 - (Pos - TrackingPosition).Length) / 10.0, 0.0, 1.0);
    if Result<=0 then Exit;
    ToLens:=Pos+Vector3(0,1.2,0)-P;
    Depth:=TVector3.DotProduct(ToLens,D);
    if Depth<=0.8 then Exit(0);
    Distance:=ToLens.Length;
    { Use the unadjusted shot, not the previous displayed frame. A drafting
      rider behind the lens must never pull the group centroid through the
      camera and fight KeepRiderInFrame. Feather near/peripheral subjects
      instead of flicking them in and out at the view boundary. }
    Result:=Result*Fade(0.8,4.0,Depth)*Fade(0.35,0.8,Depth/Max(0.01,Distance));
  end;

  procedure Follow(var Value:Single;const Wanted,MaxRate:Single);
  begin
    if FPreparingShot or not FShot.GroupReady then Value:=Wanted
    else Value:=Value+EnsureRange((Wanted-Value)*Alpha,-MaxRate*FFrameDT,MaxRate*FFrameDT);
  end;
begin
  Center := TrackingPosition;
  TotalWeight := 1;
  for I := 0 to FNearbyCount - 1 do
  begin
    Weight := RiderWeight(FNearby[I]);
    Center := Center + FNearby[I] * Weight;
    TotalWeight := TotalWeight + Weight;
  end;
  Center := Center * (1.0 / TotalWeight);

  CamRight := TVector3.CrossProduct(D, Vector3(0, 1, 0));
  if CamRight.Length > 0.001 then CamRight := CamRight.Normalize;

  MaxSide := 0;
  for I := 0 to FNearbyCount - 1 do
  begin
    ToR := FNearby[I] - Center;
    SD := Abs(TVector3.DotProduct(ToR, CamRight)) * RiderWeight(FNearby[I]);
    if SD > MaxSide then MaxSide := SD;
  end;

  Pull:=Max(0,MaxSide-3)*0.8;
  GroupDirection:=D;
  ToR := (Center + Vector3(0, 1.2, 0)) - (P-D*Pull);
  if (TotalWeight>1.0001) and (ToR.Length > 0.001) then
  begin
    Weight := Min(1.0, TotalWeight - 1.0);
    GroupDirection := D * (1 - Weight) + ToR.Normalize * Weight;
    if GroupDirection.Length > 0.001 then GroupDirection:=GroupDirection.Normalize
    else GroupDirection:=D;
  end;

  BaseYaw:=ArcTan2(D.X,D.Z);BasePitch:=ArcSin(EnsureRange(D.Y,-1.0,1.0));
  GroupYaw:=ArcTan2(GroupDirection.X,GroupDirection.Z)-BaseYaw;
  while GroupYaw>Pi do GroupYaw:=GroupYaw-2*Pi;
  while GroupYaw< -Pi do GroupYaw:=GroupYaw+2*Pi;
  GroupPitch:=ArcSin(EnsureRange(GroupDirection.Y,-1.0,1.0))-BasePitch;
  Alpha:=1-Exp(-3*FFrameDT);
  Follow(FShot.GroupYaw,GroupYaw,DegToRad(25));
  Follow(FShot.GroupPitch,GroupPitch,DegToRad(15));
  Follow(FShot.GroupPull,Pull,3);
  FShot.GroupReady:=True;
  if FShot.GroupPull>0.0001 then begin
    P:=P-D*FShot.GroupPull;ClampAboveGround(P,True);
  end;
  { Live follow stays attached to the rider. Only the relative composition
    eases when company appears/disappears; real shot cuts remain immediate. }
  Pitch:=EnsureRange(BasePitch+FShot.GroupPitch,-Pi*0.49,Pi*0.49);
  D:=Vector3(Sin(BaseYaw+FShot.GroupYaw)*Cos(Pitch),Sin(Pitch),
    Cos(BaseYaw+FShot.GroupYaw)*Cos(Pitch));
end;

{ ── Mode switching ── }

procedure TCinematicCamera.KeepRiderInFrame(var P, D: TVector3);
var
  Corners: array[0..15] of TVector3;
  Center, Fwd, Side, BodyUp, Aim, Right, Up, V, Offset, Candidate: TVector3;
  Fov: TVector2;
  TanX, TanY, Distance, Required, Depth, Lo, Hi, Blend, Pitch: Single;
  I, Pass,Count: Integer;

  procedure Envelope(const R:TCameraRider;Start:Integer);
  var J:Integer;F,S,C,B:TVector3;L,A:Single;
  begin
    F:=R.Direction;F.Y:=0;
    if F.LengthSqr<0.001 then F:=Vector3(0,0,1)else F:=F.Normalize;
    S:=TVector3.CrossProduct(F,Vector3(0,1,0));A:=DegToRad(R.Pitch);
    if R.OnFoot then A:=0;
    B:=Vector3(0,Cos(A),0)-F*Sin(A);F:=F*Cos(A)+Vector3(0,Sin(A),0);
    C:=R.Position+B*0.95;L:=1.15;if R.OnFoot then L:=0.65;
    for J:=0 to 7 do Corners[Start+J]:=C+F*(L*(2*(J and 1)-1))+
      S*(0.5*(2*((J shr 1)and 1)-1))+B*(1.1*(2*((J shr 2)and 1)-1));
  end;

  procedure Basis(const Direction: TVector3);
  begin
    Right:=TVector3.CrossProduct(Direction,Vector3(0,1,0));
    if Right.Length<0.001 then Right:=Side else Right:=Right.Normalize;
    Up:=TVector3.CrossProduct(Right,Direction).Normalize;
  end;

  function Fits(const Direction: TVector3): Boolean;
  var K: Integer; ToCorner: TVector3; Z: Single;
  begin
    Basis(Direction);
    for K:=0 to Count-1 do
    begin
      ToCorner:=Corners[K]-P;
      Z:=TVector3.DotProduct(ToCorner,Direction);
      if (Z<0.1) or (Abs(TVector3.DotProduct(ToCorner,Right))>Z*TanX) or
        (Abs(TVector3.DotProduct(ToCorner,Up))>Z*TanY) then Exit(False);
    end;
    Result:=True;
  end;

begin
  if (FTarget=nil) or (FViewport=nil) or (FViewport.Camera=nil) then Exit;
  if FViewport.Camera.ProjectionType<>ptPerspective then Exit;
  { A stable envelope, in metres, for the bike and rider through a pedal
    cycle. Do not read rest-pose skin bounds or bounds of the shadow rig. }
  if FShot.Mode=cmRiderPass then Fwd:=FShot.Subject.Direction else Fwd:=TrackingDirection;
  Fwd.Y:=0;
  if Fwd.Length<0.001 then Fwd:=Vector3(0,0,1) else Fwd:=Fwd.Normalize;
  Side:=TVector3.CrossProduct(Fwd,Vector3(0,1,0));
  if FShot.Mode=cmRiderPass then Pitch:=DegToRad(FShot.Subject.Pitch)
  else Pitch:=DegToRad(FTargetPitchDeg);
  BodyUp:=Vector3(0,Cos(Pitch),0)-Fwd*Sin(Pitch);
  Fwd:=Fwd*Cos(Pitch)+Vector3(0,Sin(Pitch),0);
  Center:=SubjectPosition+BodyUp*0.95;
  Count:=8;
  for I:=0 to Count-1 do
    Corners[I]:=Center+Fwd*(1.15*(2*(I and 1)-1))+
      Side*(0.5*(2*((I shr 1) and 1)-1))+
      BodyUp*(1.1*(2*((I shr 2) and 1)-1));
  if FShot.Mode=cmInteraction then begin
    Envelope(FShot.Subject,0);Envelope(FShot.Partner,8);Count:=16;
    Center:=SubjectPosition+Vector3(0,0.95,0);
    Aim:=Center-P;Distance:=Aim.Length;
    { Hold the widest composition of this short event, avoiding a zoom in
      and out as two people meet. Cuts still use the freshly prepared view. }
    if(Distance>0.01)and(FShot.PairDistance>Distance)then begin
      P:=Center-Aim*(FShot.PairDistance/Distance);D:=Aim/Distance;
      ClampAboveGround(P,True);
    end;
  end;
  try
  Fov:=FViewport.Camera.Perspective.EffectiveFieldOfView;
  if Fov.X<=0 then Fov.X:=FViewport.Camera.Perspective.FieldOfView;
  if Fov.Y<=0 then Fov.Y:=FViewport.Camera.Perspective.FieldOfView;
  TanX:=Tan(Fov.X*0.5)*0.85; TanY:=Tan(Fov.Y*0.5)*0.85;
  if Fits(D) then Exit;

  { Only retreat when even a centered shot cannot contain the envelope.
    Recheck after terrain clearance raises the camera on a hillside. }
  for Pass:=0 to 3 do
  begin
    Aim:=Center-P; Distance:=Aim.Length;
    if Distance<0.01 then Aim:=-Fwd else Aim:=Aim/Distance;
    if Fits(Aim) then Break;
    Basis(Aim); Required:=Distance;
    for I:=0 to Count-1 do
    begin
      Offset:=Corners[I]-Center; Depth:=TVector3.DotProduct(Offset,Aim);
      Required:=Max(Required,Max(Abs(TVector3.DotProduct(Offset,Right))/TanX,
        Abs(TVector3.DotProduct(Offset,Up))/TanY)-Depth);
    end;
    P:=Center-Aim*(Required+0.1);
    case FShot.Mode of
      cmLowTrack: FitTrackingLens(SubjectPosition,Fwd,2.1,P);
      cmFrontQuarterLeft,cmFrontQuarterRight: FitTrackingLens(SubjectPosition,Fwd,0.70,P);
    end;
    ClampAboveGround(P, True);
  end;
  Aim:=Center-P;
  if Aim.Length<0.001 then Exit;
  Aim:=Aim.Normalize;
  if Fits(D) then Exit;

  { Keep as much route/group look-ahead as the frame allows. A bounded
    search changes direction continuously as the slope increases, instead
    of switching abruptly between road aim and rider aim. No mesh queries. }
  Lo:=0; Hi:=1;
  for I:=1 to 10 do
  begin
    Blend:=(Lo+Hi)*0.5;
    V:=D*(1-Blend)+Aim*Blend;
    if V.Length<0.001 then begin Lo:=Blend; Continue end;
    Candidate:=V.Normalize;
    if Fits(Candidate) then Hi:=Blend else Lo:=Blend;
  end;
  D:=(D*(1-Hi)+Aim*Hi).Normalize;
  finally
    if FShot.Mode=cmInteraction then FShot.PairDistance:=Max(FShot.PairDistance,(P-Center).Length);
  end;
end;

function TCinematicCamera.DetailScale:Single;
var Fov:TVector2;HalfAngle:Single;
begin
  Result:=1;
  if (FViewport=nil) or (FViewport.Camera=nil) or
     (FViewport.Camera.ProjectionType<>ptPerspective) then Exit;
  Fov:=FViewport.Camera.Perspective.EffectiveFieldOfView;
  HalfAngle:=0.5*Min(Fov.X,Fov.Y);
  if HalfAngle>0.01 then Result:=EnsureRange(0.43/Max(0.1,Tan(HalfAngle)),1.0,2.4);
end;

procedure TCinematicCamera.UpdatePortrait(var Shot:TCameraShotState;Dt:Single);
var H,Offset,F,S:TVector3;Pitch:Single;
begin
  { Use the head of the actual rider, including body lean. Retain the
    offset in the filtered bike axes for the predictive camera. }
  F:=TrackingDirection;S:=TVector3.CrossProduct(F,Vector3(0,1,0));
  H:=Vector3(0.32,1.42,0);
  if Assigned(FHeadQuery) and FHeadQuery(Offset) and
     ((Offset-FTarget.Translation).LengthSqr<6.25) and
     (Offset.Y-FTarget.Translation.Y>0.72) then begin
    Offset:=Offset-TrackingPosition;
    H:=Vector3(TVector3.DotProduct(Offset,F),Offset.Y,TVector3.DotProduct(Offset,S));
  end else begin
    Pitch:=DegToRad(FTargetPitchDeg);
    H:=Vector3(0.32*Cos(Pitch)-1.42*Sin(Pitch),1.42*Cos(Pitch)+0.32*Sin(Pitch),0);
  end;
  if Shot.Head.Y<0.1 then Shot.Head:=H
  else if Dt>0 then Shot.Head:=Shot.Head+(H-Shot.Head)*(1-Exp(-11*Dt));
end;

function TCinematicCamera.WaitingFor:TDetailKind;
begin
  Result:=FDetails.Waiting;
end;

function TCinematicCamera.FindDetail(Kind:TDetailKind;Id:QWord;Manual:Boolean;
  out Subject:TDetailSubject;Foreground:PDetailForeground;Continuing:Boolean):Boolean;
var Search:TDetailSearch;
begin
  Result:=False;
  if (FTarget=nil) or not Assigned(FDetailProvider) or not FRiderShotsEnabled or
     (FGroupRadius>0) then Exit;
  Search:=Default(TDetailSearch);
  Search.Origin:=FTarget.Translation;Search.Forward:=TrackingDirection;
  Search.Continuing:=Continuing;
  Search.Wanted:=Kind;Search.LockId:=Id;Search.Manual:=Manual;
  Search.Foreground:=Foreground;
  Search.SkipFan:=FDetails.LastFan;Search.SkipDog:=FDetails.LastDog;
  Search.Speed:=Abs(FTargetSpeed);
  FDetailProvider(Search);
  Subject:=Search.Best;
  Result:=Subject.Kind<>dkNone;
end;

function TCinematicCamera.StartDetail(Kind:TDetailKind;Manual:Boolean):Boolean;
var Target:TDetailSubject; Shot:TCameraShotState; S:TVector3;
  Crowd:TDetailForeground;
begin
  Result:=False;
  Crowd.Count:=0;
  if not FindDetail(Kind,0,Manual,Target,@Crowd) then Exit;
  Shot:=Default(TCameraShotState);
  if Target.Kind=dkDog then Shot.Mode:=cmDog else Shot.Mode:=cmSpectator;
  if not UpdateDetail(Shot.Detail,Target,0) then Exit;
  S:=TVector3.CrossProduct(Target.Facing,Vector3(0,1,0));
  { Film from the road side of the verge. Dogs on leads need separation
    from their owner and a clear side view of the legs. }
  if TVector3.DotProduct(S,TrackingPosition-Target.Position)<0 then
    Shot.Detail.Side:=-1 else Shot.Detail.Side:=1;
  { A chasing dog runs towards the rider's wheel. Shoot from the outer
    verge to keep the approaching bicycle clear of this knee-high lens. }
  if (Target.Kind=dkDog) and not Target.OnLead then begin
    S:=TVector3.CrossProduct(TrackingDirection,Vector3(0,1,0));
    if TVector3.DotProduct(S,Target.Position-TrackingPosition)<0 then
      Shot.Detail.Side:=-1 else Shot.Detail.Side:=1;
  end;
  Shot.Detail.Wide:=FDetails.WideFan or (Target.Height<1.17) or
    (Target.Velocity.LengthSqr>0.5);
  if Target.Kind=dkFan then begin
    { Plan the pan once from the approaching rider's path. Start closer
      to the incoming direction, end looking across the road. }
    PlanSpectatorPan(Shot.Detail,FTarget.Translation,TrackingDirection,Abs(FTargetSpeed));
    if not FitSpectatorView(Shot.Detail,Crowd,DetailScale) then Exit;
  end;
  CancelPlannedShot;
  FPendingShot:=Shot;FPendingDuration:=0;
  FPending:=True;FPendingAge:=0;FForecastClock:=0;
  TryPendingShot;
  Result:=True;
end;

procedure TCinematicCamera.TryDetailShot;
begin
  if (FDetails.Scan>0) or not Assigned(FDetailProvider) or not FRiderShotsEnabled or
     FPending or FRetargetCutPending or (FGroupRadius>0) then Exit;
  if FDetails.Waiting<>dkNone then begin
    FDetails.Scan:=0.22;
    StartDetail(FDetails.Waiting,True);
    Exit;
  end;
  if not FAutoSwitch or FExternalSubjectDirector or FStationary or
     (FTargetSpeed<0.85) or (FShotAge<DetailShotMinHold) or
     (FDetails.Cooldown>0) or
     not (FShot.Mode in [cmMoto,cmReverse,cmLowTrack,cmFrontQuarterLeft,cmFrontQuarterRight]) then Exit;
  FDetails.Scan:=0.25;
  StartDetail(dkNone,False);
end;

procedure TCinematicCamera.ChooseShot(M:TCameraMode);
var Wanted:TDetailKind;
begin
  if not FEnabled or (FTarget=nil) then Exit;
  if not FRiderShotsEnabled and (M in ProtectedViews-[cmCrane]) then Exit;
  Wanted:=dkNone;
  if M=cmSpectator then Wanted:=dkFan else if M=cmDog then Wanted:=dkDog;
  if (Wanted<>dkNone) and (Wanted=FDetails.Waiting) then begin
    FDetails.Waiting:=dkNone;
    if FPending and (FPendingShot.Mode=M) then begin
      FPending:=False;CancelPlannedShot;
    end;
    Exit;
  end;
  FDetails.Waiting:=Wanted;
  FManualPreview:=True;
  if Wanted=dkNone then ForceMode(M)
  else begin
    FDetails.Scan:=0.25;
    if FPending and (FPendingShot.Mode in RoadsideDetails) then FPending:=False;
    StartDetail(Wanted,True);
  end;
end;

procedure TCinematicCamera.LensMotion(var Velocity,Aim:TVector3);
begin
  if FShot.Mode in DetailModes then Aim:=FShot.Aim;
  if FShot.Mode in RoadsideDetails then Velocity:=FShot.Detail.Subject.Velocity
  else if FShot.Mode in [cmStandShot,cmRoadside,cmPuddle] then Velocity:=TVector3.Zero;
end;

procedure TCinematicCamera.NextMode;
const Sequence:array[0..12] of TCameraMode=(cmMoto,cmCrane,cmRideBy,cmPortrait,
  cmSpectator,cmDog,cmWheel,cmReverse,cmLowTrack,cmFrontQuarterLeft,
  cmHelicopter,cmRoadside,cmFrontQuarterRight);
var I,J:Integer; M,Current:TCameraMode;
begin
  Current:=FShot.Mode;
  if FPending then Current:=FPendingShot.Mode;
  if Current=cmStandShot then Current:=cmRoadside;
  I:=0;
  while (I<High(Sequence)) and (Sequence[I]<>Current) do Inc(I);
  FDetails.Waiting:=dkNone;
  FManualPreview:=True;
  for J:=1 to Length(Sequence) do begin
    M:=Sequence[(I+J) mod Length(Sequence)];
    if FStationary and (M=cmRoadside) then M:=cmStandShot;
    if not FRiderShotsEnabled and (M in [cmFrontQuarterLeft,cmFrontQuarterRight,cmRideBy,
       cmWheel,cmPortrait,cmSpectator,cmDog]) then Continue;
    if (FGroupRadius>0) and (M in DetailModes) then Continue;
    if M=cmSpectator then begin if StartDetail(dkFan,True) then Exit;Continue end;
    if M=cmDog then begin if StartDetail(dkDog,True) then Exit;Continue end;
    ForceMode(M);Exit;
  end;
end;

{ A paused FIT clock freezes tracking, shot timers and automatic editing.
  A user cut still needs to poll the same surface and warmup checks. Never
  wait for workers here or show the candidate before it is admitted. }
procedure TCinematicCamera.PresentManualShot;
begin
  if not FManualPreview or not FEnabled or (FViewport=nil) or
     (FViewport.Camera=nil) or (FTarget=nil) then Exit;
  FFrameDT:=0;
  if FPending then TryPendingShot;
  if FPending then Exit;
  FManualPreview:=False;
  FViewport.Camera.SetView(FCamPos,FCamDir,FCamUp);
end;

function TCinematicCamera.BuildShot(M:TCameraMode):TCameraShotState;
var Active:TCameraShotState;P:TVector3;
begin
  Active := FShot;
  try
    FShot := Default(TCameraShotState);
    FShot.Mode := M;
    if M=cmFrontQuarterLeft then FShot.CloseSide:=-1 else FShot.CloseSide:=1;
    if FDetails.LeftSide and (M in [cmCrane,cmRideBy,cmPortrait]) then FShot.CloseSide:=-1;
    case M of
      cmLowTrack:FShot.CloseSide:=TrackingSide(1,LowTrackSide);
      cmRideBy:FShot.CloseSide:=TrackingSide(FShot.CloseSide,3.28*DetailScale);
      cmWheel:FShot.CloseSide:=TrackingSide(1,1.81*DetailScale);
    end;
    if M=cmPortrait then UpdatePortrait(FShot,0);
    if M = cmRoadside then PlaceRoadsideCamera;
    if M = cmStandShot then PlaceStandShot;
    if M = cmOrbit then
    begin
      if Random(2) = 0 then FShot.OrbitDir := 1 else FShot.OrbitDir := -1;
      FShot.OrbitRadius := OrbitRadiusBase + (Random - 0.5) * 2 * OrbitRadiusJitter;
      P := FCamPos - TrackingPosition;
      if Sqrt(Sqr(P.X) + Sqr(P.Z)) > 0.5 then
        FShot.OrbitAngle := ArcTan2(P.Z, P.X)
      else FShot.OrbitAngle := Random * 2 * Pi;
    end;
    Result := FShot;
  finally FShot := Active end;
end;

procedure TCinematicCamera.ForceMode(M: TCameraMode);
var I,Best:Integer;Distance,Nearest:Single;
begin
  if not Assigned(FTarget) or not Assigned(FViewport) then Exit;
  if M in[cmPuddle,cmInteraction]then Exit;
  if M in RoadsideDetails then begin ChooseShot(M);Exit end;
  { Leaving a stationary scenario may already display Moto because its
    StandShot never passed preparation. There is no new view to warm. }
  if(M=cmMoto)and(FShot.Mode=cmMoto)and not FRetargetCutPending then begin
    FPending:=False;FPendingDuration:=0;CancelPlannedShot;
    FModeTimer:=ModeDuration(cmMoto);Exit;
  end;
  if(M=cmMoto)and not FRetargetCutPending and TryReturnToFollow then Exit;
  if(M in[cmFrontQuarterLeft,cmFrontQuarterRight,cmRiderPass,cmPortrait,cmWheel,cmRideBy])and not FRiderShotsEnabled then Exit;
  if M=cmRiderPass then begin
    Best:=-1;Nearest:=18;
    for I:=0 to FRiderCount-1 do begin
      Distance:=(FRiders[I].Position-TrackingPosition).Length;
      if Distance<Nearest then begin Best:=I;Nearest:=Distance end;
    end;
    if Best>=0 then PrepareRiderShot(FRiders[Best],ceNone);
    Exit;
  end;
  CancelPlannedShot;SyncPathPosition;
  FPendingShot:=BuildShot(M);FPendingDuration:=0;
  FPending := True;
  FPendingAge := 0;
  TryPendingShot;
end;

function TCinematicCamera.TryReturnToFollow:Boolean;
var Active,FollowShot:TCameraShotState;P,D,U:TVector3;R:TCameraPrefetchRequest;
begin
  Result:=False;
  if(FTarget=nil)or(FViewport=nil)or(FViewport.Camera=nil)or FRetargetCutPending then Exit;
  if FShot.Mode=cmMoto then Exit;
  Active:=FShot;FShot:=BuildShot(cmMoto);FPreparingShot:=True;FProbeReady:=True;
  try
    ComputeMode(cmMoto,P,D,U);FrameShot(P,D);KeepLensOutsideRiders(P,D);
    if(FGroupRadius>0)and not CloseShotSafe(P)then FProbeReady:=False;
    FollowShot:=FShot;
  finally FShot:=Active;FPreparingShot:=False end;
  if not FProbeReady then Exit;
  FForecastClock:=0;UpdateForecast(0);R:=FForecast;R.FollowOnly:=True;
  R.FollowViews[0].Position:=P;R.FollowViews[0].Direction:=D;R.FollowViews[0].Up:=U;
  if Assigned(FWarmupReady)and not FWarmupReady(R)then Exit;
  CancelPlannedShot;FPending:=False;FPendingDuration:=0;FPendingAge:=0;
  FShot:=FollowShot;FShotAge:=0;FHeightReady:=False;Inc(FShotSerial);
  FModeTimer:=ModeDuration(cmMoto);FCamPos:=P;FCamDir:=D;FCamUp:=U;
  FViewport.Camera.SetView(P,D,U);
  if Assigned(Logger)then Logger.Info('[CineCam] cut=moto prepared-return=ready');
  Result:=True;
end;

procedure TCinematicCamera.TryPendingShot;
var
  Active: TCameraShotState;
  P, D, U,Offset,Fwd: TVector3;
  Ahead:Single;
  FollowRequest:TCameraPrefetchRequest;
begin
  if not FPending then Exit;
  if(FPendingShot.Mode=cmMoto)and not FRetargetCutPending and TryReturnToFollow then Exit;
  if(FPendingShot.Mode=cmInteraction)and(FPendingShot.EncounterKind=ceSupport)and
    (FInteraction<>FPendingShot.EventSerial)then begin FPending:=False;Exit end;
  if not RefreshSubject(FPendingShot,True) or
    ((FPendingShot.Mode in RoadsideDetails) and (FPendingAge>1.8)) then begin
    FPending:=False;CancelPlannedShot;
    FDetails.Scan:=0.4;
    Exit;
  end;
  if FPendingShot.Mode=cmPuddle then begin
    { This moving close-up only exists during the approach. Let a slow
      warmup miss it instead of blocking the director for a full timeout
      or cutting backwards to a puddle the rider has already passed. }
    Offset:=FPendingShot.Puddle.Position-TrackingPosition;Offset.Y:=0;
    Fwd:=TrackingDirection;Fwd.Y:=0;
    if Fwd.LengthSqr>0.01 then Fwd:=Fwd.Normalize else Fwd:=Vector3(0,0,0);
    Ahead:=TVector3.DotProduct(Offset,Fwd);
    if not FAutoSwitch or not FPuddleReflections or (FTargetSpeed<1.5) or
       (Ahead<Max(3.0,FTargetSpeed*0.75)) or
       (Offset.LengthSqr-Sqr(Ahead)>Sqr(8.5)) or
       (FPendingAge>=FPendingShot.PuddleDuration-0.8) then begin
      FPending:=False;FPendingDuration:=0;CancelPlannedShot;
      Exit;
    end;
    { Keep the 0.65 s tail after arrival even if admission is delayed. }
    FPendingDuration:=Min(FPendingShot.PuddleDuration,Ahead/FTargetSpeed+0.65);
  end;
  if(FPendingShot.Mode=cmRoadside)and(FTargetSpeed>StillExitSpeed)then begin
    { A prepared fixed point can be obsolete by the time its resources are
      ready. Reposition the candidate BEFORE a cut, never show a lost group
      for one frame and immediately cut back to Moto. The new position must
      pass the same terrain/resource checks as every other candidate. }
    Offset:=FPendingShot.RoadsideAnchor-TrackingPosition;Offset.Y:=0;
    if(Offset.LengthSqr>Sqr(60.0))or
      (TVector3.DotProduct(Offset,TrackingDirection)<-8)then begin
      FPendingShot:=BuildShot(cmRoadside);FForecastClock:=0;Inc(FForecastSerial);
    end;
  end;
  Active := FShot;
  FShot := FPendingShot;
  FPreparingShot := True;
  FProbeReady := True;
  try
    ComputeMode(FShot.Mode, P, D, U);
    FrameShot(P, D);
    KeepLensOutsideRiders(P,D);
    if (FShot.Mode=cmPuddle) and not ClearShotPath(P,FShot.Puddle.Position) then
      FProbeReady:=False;
    if((FGroupRadius>0)or(FShot.Mode in ProtectedViews))and
      not CloseShotSafe(P)then FProbeReady:=False;
    FPendingShot := FShot;
  finally
    FShot := Active;
    FPreparingShot := False;
  end;
  { Resource preparation may take seconds. Pending is a real request, not
    permission to expose an unfinished view after the terrain alone resolves. }
  if Assigned(FWarmupReady)then begin
    UpdateForecast(0);
    FForecast.Views[0].Position:=P;FForecast.Views[0].Direction:=D;
    FForecast.Views[0].Up:=U;PublishCameraPrefetch(FForecast);
    if not FWarmupReady(FForecast)then FProbeReady:=False;
    if FPendingShot.Mode in[cmRoadside,cmStandShot,cmPuddle,cmSpectator,cmDog]then begin
      FollowRequest:=FForecast;FollowRequest.FollowOnly:=True;
      if not FWarmupReady(FollowRequest)then FProbeReady:=False;
      { Admission reserves the far end too. A certificate for only today's
        starting point cannot promise a safe return after the static shot. }
      FollowRequest.FollowViews[0]:=FForecast.FollowViews[High(FForecast.FollowViews)];
      if not FWarmupReady(FollowRequest)then FProbeReady:=False;
    end;
  end;
  if FProbeReady then
  begin
    { Switch both position and framing in the same frame. Even a short
      1.2-second flight around a nearby rider causes a fast screen-wide pan.
      ShotSerial also marks a real cut in the simulation camera recording. }
    Inc(FShotSerial);
    FShot := FPendingShot;
    FShotAge:=0;
    FPending := False;
    FRetargetCutPending:=False;
    FRetargetFallback:=Default(TCameraRetargetFallback);
    FHeightReady := False;
    if FPendingDuration>0 then FModeTimer:=FPendingDuration
    else FModeTimer:=ModeDuration(FShot.Mode);
    if(FShot.Mode in[cmRoadside,cmPuddle])then FModeTimer:=Min(FModeTimer,4.5);
    FPendingDuration:=0;FPlanned:=False;FForecastClock:=0;
    if FShot.Mode in [cmHelicopter,cmCrane] then FHelicopterCooldown:=SmallScreenFlightGap;
    if FShot.Mode in [cmCrane,cmRideBy,cmPortrait] then FDetails.LeftSide:=not FDetails.LeftSide;
    if FShot.Mode in RoadsideDetails then begin
      if FShot.Mode=cmDog then FDetails.LastDog:=FShot.Detail.Subject.Id
      else begin
        FDetails.LastFan:=FShot.Detail.Subject.Id;
        FDetails.WideFan:=not FDetails.WideFan;
      end;
      FDetails.Cooldown:=18;
      FDetails.Waiting:=dkNone;
    end;
    if FShot.Mode=cmPuddle then begin
      FLastPuddleGroup:=FShot.Puddle.Group;FPuddleCooldown:=35;
    end;
    FCamPos := P; FCamDir := D; FCamUp := U;
    if Assigned(Logger) then
      Logger.Info('[CineCam] cut=' + ModeName(FShot.Mode) + ' terrain=ready');
  end else if ((not Assigned(FWarmupReady))and(FPendingAge>=2.0))or(FPendingAge>=30.0) then
  begin
    { Unloaded terrain or a missing surface: retain a valid shot, retry a
      different cut later. Never stall the game or snap to a guessed floor. }
    FPending := False;
    RestoreRetargetFallback;
    CancelPlannedShot;
    FModeTimer := 5;
  end;
end;

procedure TCinematicCamera.SmoothHeight(var P: TVector3);
var Offset, Alpha: Single;
begin
  { Static shots hold their anchor. Moving shots follow the rider without
    motion lag; only the terrain-relative correction is damped. This absorbs
    short GPU holds followed by a fresh slope sample. }
  if FShot.Mode in [cmRoadside, cmStandShot,cmPuddle] then Exit;
  Offset := P.Y - SubjectPosition.Y;
  if FHeightReady then
  begin
    Alpha := 1 - Exp(-8 * FFrameDT);
    P.Y := SubjectPosition.Y + FHeightOffset + (Offset-FHeightOffset)*Alpha;
    { A rising surface remains solid; smoothing may never bury the camera. }
    ClampAboveGround(P);
  end;
  FHeightOffset := P.Y - SubjectPosition.Y;
  FHeightReady := True;
end;

procedure TCinematicCamera.FrameLocalGroup(var P,D:TVector3);
var Aim,Offset:TVector3;Fov:TVector2;HalfAngle,Required:Single;
begin
  if(FTarget=nil)or(FViewport=nil)or(FViewport.Camera=nil)then Exit;
  Aim:=TrackingPosition+Vector3(0,1,0);Offset:=P-Aim;
  if Offset.LengthSqr<0.001 then Offset:=-TrackingDirection+Vector3(0,0.3,0);
  HalfAngle:=DegToRad(22);
  if FViewport.Camera.ProjectionType=ptPerspective then begin
    Fov:=FViewport.Camera.Perspective.EffectiveFieldOfView;
    if Fov.X<=0 then Fov.X:=FViewport.Camera.Perspective.FieldOfView;
    if Fov.Y<=0 then Fov.Y:=FViewport.Camera.Perspective.FieldOfView;
    HalfAngle:=EnsureRange(Min(Fov.X,Fov.Y)*0.5,DegToRad(5),DegToRad(65));
  end;
  Required:=(FGroupRadius+1.6)/Max(0.05,Sin(HalfAngle*0.85));
  P:=Aim+Offset.Normalize*Max(Offset.Length,Required);
  ClampAboveGround(P,True);
  D:=(Aim-P).Normalize;
end;

procedure TCinematicCamera.FrameFollowView(var P,D:TVector3;
  const TargetPosition,TargetDirection:TVector3;
  RoadPitchDeg:Single;FramingRadius:Single);
var Frame:TFollowFrame;Fov:TVector2;Fwd,Side,BodyUp,Center:TVector3;
  Corners:array[0..7]of TVector3;Pitch,Required:Single;I,Pass:Integer;
begin
  if(FViewport=nil)or(FViewport.Camera=nil)then Exit;
  if FViewport.Camera.ProjectionType<>ptPerspective then Exit;
  Fov:=FViewport.Camera.Perspective.EffectiveFieldOfView;
  if Fov.X<=0 then Fov.X:=FViewport.Camera.Perspective.FieldOfView;
  if Fov.Y<=0 then Fov.Y:=FViewport.Camera.Perspective.FieldOfView;
  Frame:=FollowFrame(D,Fov,FForwardHudBottom,RoadPitchDeg);D:=Frame.Direction;
  { Same pose-independent envelope as the other shots: no mesh bounds,
    pedalling bob, shader data or per-frame scene traversal. }
  Fwd:=Vector3(TargetDirection.X,0,TargetDirection.Z);
  if Fwd.LengthSqr<0.001 then Fwd:=Vector3(0,0,1)else Fwd:=Fwd.Normalize;
  Side:=TVector3.CrossProduct(Fwd,Vector3(0,1,0));Pitch:=DegToRad(RoadPitchDeg);
  BodyUp:=Vector3(0,Cos(Pitch),0)-Fwd*Sin(Pitch);
  Fwd:=Fwd*Cos(Pitch)+Vector3(0,Sin(Pitch),0);
  Center:=TargetPosition+BodyUp*0.95;
  for I:=0 to 7 do Corners[I]:=Center+Fwd*(1.15*(2*(I and 1)-1))+
    Side*(0.5*(2*((I shr 1)and 1)-1))+BodyUp*(1.1*(2*((I shr 2)and 1)-1));
  for Pass:=0 to 3 do begin
    Required:=FollowPointsRetreat(Frame,P,Corners);
    if FramingRadius>0 then Required:=Max(Required,
      FollowSphereRetreat(Frame,P,TargetPosition+Vector3(0,1,0),FramingRadius+1.6));
    if Required<=0.0001 then Break;
    P:=P+Frame.RetreatAxis*(Required+0.01);
    ClampAboveGround(P,True);
  end;
end;

procedure TCinematicCamera.FrameShot(var P, D: TVector3);
begin
  if FGroupRadius>0 then begin FrameLocalGroup(P,D);Exit end;
  { These shots deliberately frame a face, an animal or a wheel. Fitting
    the entire bicycle would undo the requested close composition. }
  if (FShot.Mode=cmPuddle) or (FShot.Mode in DetailModes) then Exit;
  if FShot.Mode=cmCrane then begin KeepRiderInFrame(P,D);Exit end;
  if not(FShot.Mode in[cmFrontQuarterLeft,cmFrontQuarterRight,cmRiderPass,cmInteraction])then
    AdjustForGroup(P, D);
  if FShot.Mode = cmHelicopter then ClampDownPitch(D, HeliMaxDownSin)
  else ClampDownPitch(D, MaxLookDownSin);
  if FShot.Mode<>cmMoto then KeepRiderInFrame(P, D);
end;

{ ── Main update ── }

procedure TCinematicCamera.Update(const DT: Single);
var
  TP, TD, TU: TVector3;
  FirstFrame,ReturnToRider:Boolean;
  NextShot:TCameraMode;
begin
  if not FEnabled then Exit;
  if not Assigned(FViewport) or not Assigned(FTarget) or (FViewport.Camera = nil) then Exit;
  if IsNan(DT) or IsInfinite(DT) or (DT < 0) then Exit;
  FManualPreview:=False;
  FFrameDT := DT;
  UpdateCameraTracking(FTracking,FTarget.Translation,FTarget.Direction,FTargetSpeed,DT);
  if FRetargetCutPending then begin
    SyncPathPosition;
    UpdateForecast(DT);
    if not FPending then ForceMode(cmMoto);
    if FPending then begin FPendingAge:=FPendingAge+DT;TryPendingShot end;
    if FRetargetCutPending then begin UpdateRetargetView(DT);Exit end;
  end;
  FShotAge:=FShotAge+DT;
  FShot.Age:=FShotAge;
  FDetails.Cooldown:=Max(0.0,FDetails.Cooldown-DT);
  FDetails.Scan:=Max(0.0,FDetails.Scan-DT);
  if not (FShot.Mode in [cmHelicopter,cmCrane]) then
    FHelicopterCooldown:=Max(0,FHelicopterCooldown-DT);
  FPuddleCooldown:=Max(0,FPuddleCooldown-DT);FPuddleScan:=Max(0,FPuddleScan-DT);

  { Scene preparation/teleport may move the rider onto a completely different
    level. A static anchor or a floor from before that move is no longer valid. }
  if FHaveTargetPosition and
    ((FTarget.Translation - FLastTargetPosition).Length > Max(20.0, Abs(FTargetSpeed) * DT * 3 + 3)) then
    ResetTracking;
  FirstFrame:=not FHaveTargetPosition;
  FLastTargetPosition := FTarget.Translation;
  FHaveTargetPosition := True;

  { ── stationary-rider scenario: detect stop/start with hysteresis ──
    Enter after the speed stays below StillEnterSpeed for StillEnterDelay
    (a track-stand wobble or a brief zero between frames does not trigger);
    exit immediately once the rider is clearly moving again. }
  if FAutoSwitch then
  begin
    if FTargetSpeed < StillEnterSpeed then
      FStillTime := FStillTime + DT
    else
      FStillTime := 0;

    if (not FStationary) and (FStillTime >= StillEnterDelay) then
    begin
      FStationary := True;
      if not FPending and not (FShot.Mode in TimedCameraShots+[cmInteraction]) then
        ForceMode(cmStandShot);
    end
    else if FStationary and (FTargetSpeed > StillExitSpeed) then
    begin
      FStationary := False;
      FStillTime := 0;
      if not FPending and not (FShot.Mode in TimedCameraShots+[cmInteraction]) then
        ForceMode(cmMoto);
    end;
  end;

  { A pending expensive cut must not pause the lifetime of a fixed camera.
    Return through its independently prepared corridor before the group leaves. }
  if (FTargetSpeed>StillExitSpeed)and
    (FShot.Mode in[cmRoadside,cmStandShot,cmPuddle])and
    ((FShotAge>=4.25)or
      (((FCamPos-TrackingPosition).Length>40)and
       (TVector3.DotProduct(FCamPos-TrackingPosition,TrackingDirection)<0)))then TryReturnToFollow;

  { advance the orbit while it runs (ComputeMode has no DT) }
  if FShot.Mode = cmOrbit then
    FShot.OrbitAngle := FShot.OrbitAngle + DegToRad(OrbitDegPerSec) * FShot.OrbitDir * DT;

  SyncPathPosition;

  if not RefreshSubject(FShot) and not FPending then begin
    { A disappearing subject ends the shot with a prepared cut. Never
      retain a pointer to a bot that may have despawned. }
    ForceMode(cmMoto);
  end;
  if not FRiderShotsEnabled and not FPending and (FShot.Mode in ProtectedViews) and (FShot.Mode<>cmCrane) then
    ForceMode(cmMoto);
  if not FirstFrame and(DT>0)then TryInteractionShot;
  if not FirstFrame and(DT>0)then TryRiderShot(DT);
  if not FirstFrame and(DT>0)then TryDetailShot;
  if FShot.Mode=cmInteraction then begin
    if FShot.EncounterKind=ceSupport then begin
      if(FInteraction=FShot.EventSerial)and(FShotAge<4.5)then FModeTimer:=Max(FModeTimer,0.7)
      else if FShotAge>0.8 then FModeTimer:=Min(FModeTimer,0.6);
    end else if(FShotAge>0.9)and
      ((FShot.Subject.Position-FShot.Partner.Position).Length>12)then FModeTimer:=0;
  end;

  if(FShot.Mode=cmPuddle)and not FPuddleReflections then ForceMode(cmMoto);
  if not FirstFrame and(DT>0)then TryPuddleShot;

  { Auto-switch: Moto → cutaway → Moto → ... While the rider stands, the
    scenario alternates its own shots: mostly static angles, an occasional
    SHORT orbit arc, never two orbits in a row — no prolonged rotation. }
  if FAutoSwitch and not FPending then
  begin
    FModeTimer := FModeTimer - DT;
    ReturnToRider:=(FShot.Mode in SafeReturnModes) or
      (FExternalSubjectDirector and (FShot.Mode in TimedCameraShots));
    if(FModeTimer<=CameraPrefetchLeadSeconds)and not FPlanned and
      (not FExternalSubjectDirector or ReturnToRider)then begin
      if(FShot.Mode=cmInteraction)and FStationary then NextShot:=cmStandShot
      else if ReturnToRider then NextShot:=cmMoto
      else if FStationary then NextShot:=PickStationary else NextShot:=PickMovingShot;
      PlanShot(NextShot,Max(0,FModeTimer),FTarget,FPath,FTargetSpeed,FTargetPitchDeg,FGroupRadius,False);
    end;
    if FPlanned and not FPlanExternal then begin
      FPlanRemaining:=Max(0,FModeTimer);FPlanSpeed:=FTargetSpeed;FPlanPitch:=FTargetPitchDeg;
    end;
    if FModeTimer <= 0 then
    begin
      if FPlanned and not FPlanExternal then CommitPlannedShot
      else if(FShot.Mode=cmInteraction)and FStationary then ForceMode(cmStandShot)
      else if ReturnToRider then
        ForceMode(cmMoto)
      else if FExternalSubjectDirector then
        FModeTimer:=1
      else if FStationary then
        ForceMode(PickStationary)
      else
        ForceMode(PickMovingShot);
    end;
  end;

  if FPending then
  begin
    FPendingAge := FPendingAge + DT;
    TryPendingShot;
  end;

  { An obstructed tracking shot is over. While preparing the return,
    keep the last safe view. Resuming the abandoned pan when a gap
    opens would apply the entire hidden movement in a single frame. }
  if FShot.LostView and FPending and (FPendingShot.Mode=cmMoto) then begin
    UpdateForecast(DT);
    Exit;
  end;
  FShot.LostView:=False;
  { Compute camera for current mode }
  ComputeMode(FShot.Mode, TP, TD, TU);
  FrameShot(TP, TD);
  KeepLensOutsideRiders(TP,TD);

  if((FGroupRadius>0)or(FShot.Mode in ProtectedViews))and
    not CloseShotSafe(TP)then begin
    FModeTimer:=0;
    { An obstruction invalidates even a manually selected close-up. Queue
      the existing safe follow shot, including when AutoSwitch is disabled. }
    if not FPending then ForceMode(cmMoto);
    FShot.LostView:=FPending and (FPendingShot.Mode=cmMoto) and (FShot.Mode in TimedCameraShots);
    { ForceMode has either committed a safe view or retained the last one
      while probing. Do not overwrite it with this frame's obstructed shot. }
    TP:=FCamPos;TD:=FCamDir;TU:=FCamUp;
  end;

  { Rigid follow — instant, like broadcast }
  FCamPos := TP;
  FCamDir := TD;
  FCamUp := Vector3(0, 1, 0);

  FViewport.Camera.SetView(FCamPos, FCamDir, FCamUp);
  UpdateForecast(DT);
end;

end.

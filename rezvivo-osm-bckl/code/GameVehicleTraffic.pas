unit GameVehicleTraffic;
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses SceneDaylight,Classes,CastleVectors,CastleScene,CastleTransform,CastleViewport,X3DNodes,X3DFields,
  GamePhysicsCommon,GameMotorRoads,Osm3dTravelRoads,Osm3dVehicleData,Osm3dVehicleRender,
  GameCameraRiderClearance,GameVehicleVisual,GameVehicleShadows,Osm3dWheelProfile,GameVehicleAudioState,GameRiderShaderWarmup,GameVehiclePlanner,fpjson;
const
  MaxTrafficVehicles=VehicleAudioInputCount;MaxParkedContacts=192;
  TrafficRetireUnseen=420;TrafficRoadRadius=900;
type
  TVehicleFoci=TMotorFoci;
  TVehicleRoadQuery=function(const Position:TVector3;Radius:Single):TTravelRoads of object;
  TVehicleParkedQuery=function(const Position:TVector3;Radius:Single):TTileVehicles of object;
  TVehicleContact=class
    Handle:Integer;
    Placement:TTileVehicle;
    Active,Seen:Boolean;
  end;
  TMovingVehicle=class(TVehicleContact)
    AudioId:QWord;
    PathRevision:QWord;
    Path:TMotorPath;
    Distance,Speed,Width,StopWait,Offset,TargetOffset:Single;
    CyclePass:TMotorCyclePass;
    NextPlan,NextExtend:Double;
    TerminalWait:Single;
    ExtensionFailed:Boolean;
    Direction:TVector3;
    Gate,PassedStop:Integer;
    Flow,SpawnFocus:Integer; { 0 following, 1 oncoming, 2 crossing/local }
    FlowFocus,FlowDirection:TVector3;
    FlowWay:Int64;
    HeadingRejected,MovementRejected:LongWord;
    Switch:TSwitchNode;
    Transform:TTransformNode;
    Paint:TSFVec4f;
    Visual:TVehicleVisual;
    VisualModel:Integer;
    Dimensions:TVector3;
    CullRadiusSquared:Single;
    FrameTravel,FrameYaw:Single;
  end;
  TBeamCars=array[1..3] of TMovingVehicle;
  TBeamDistances=array[1..3] of Single;
  TVehicleTraffic=class
  private
    FOwner:TComponent;
    FViewport:TCastleViewport;
    FLanes:TLaneManager;
    FCatalogue:TVehicleCatalogue;
    FScene:TCastleScene;
    FSceneTemplates:array[0..VEHICLE_MODEL_COUNT-1]of TGroupNode;
    FRoot:TX3DRootNode;
    FCars:array[0..MaxTrafficVehicles-1]of TMovingVehicle;
    FParked:array[0..MaxParkedContacts-1]of TVehicleContact;
    FFoci,FFocusDirections:TVehicleFoci;
    FRoads:TTravelRoads;
    FPlanner:TMotorPlanWorker;
    FPlannerGeneration,FNetworkRevision:QWord;
    FPlanSubmitted,FPlanCompleted,FPlanDiscarded,FPlanErrors:QWord;
    FPlanMilliseconds:Double;
    FPlanError:string;
    FRoadQuery:TVehicleRoadQuery;
    FParkedQuery:TVehicleParkedQuery;
    FGroundQuery:TGroundQueryFunc;
    FWheelSurface:TWheelSurface;
    FVisibleBeams:TRideBeams;
    FShadows:TVehicleShadows;
    FProjected:Boolean;
    FBeamCars:TBeamCars;
    FBeamIds:array[1..3] of QWord;
    FBeamTick:QWord;
    FClock,FRefresh,FNextSpawn,FContactsRefresh:Double;
    FSeed,FSpawned,FRemoved,FSpawnAttempt:LongWord;
    FSpawnFocus:Integer;
    FRecentModels:array[0..5]of LongWord;
    FRecentCount:Integer;
    FEnabled,FInitialPlacement:Boolean;
    FStartDeadline:QWord;
    FWarmup:TRiderShaderWarmup;
    FWarmActor:TCastleTransform;
    FWarmScene:TCastleScene;
    FWarmModel:Integer;
    FWarmInvalidated:Boolean;
    procedure UpdateHeadlights(const Cars:TBeamCars;const Distances:TBeamDistances;Enabled:Boolean);
    procedure FinishInitialPlacement;
    function GetResourcesReady:Boolean;
    procedure WarmupContextClose(Sender:TObject);
    procedure RefreshRoads;
    procedure RefreshContacts;
    procedure Remove(Car:TMovingVehicle);
    procedure UpdateGate(Car:TMovingVehicle);
    procedure PublishIntent(Car:TMovingVehicle);
    procedure ExtendPath(Car:TMovingVehicle);
    procedure AcceptExtension(Car:TMovingVehicle;const Extra:TMotorPath);
    procedure CaptureSpawnRequest(out Request:TMotorSpawnRequest);
    function AcceptSpawn(const Candidate:TMotorSpawnCandidate;AllowVisible:Boolean):Boolean;
    function AcceptSpawnPlan(const Plan:TMotorSpawnResult;AllowVisible:Boolean):Boolean;
    procedure ApplyPlanner;
    function NearestFocus(const P:TVector3):Single;
    function ApproachingFocus(const P,Dir:TVector3):Boolean;
    function VisibleToCamera(const P:TVector3):Boolean;
    function CanIntroduce(const P,Dir,Dimensions:TVector3):Boolean;
    function Spawn(AllowVisible:Boolean):Boolean;
  public
    constructor Create(Owner:TComponent;Viewport:TCastleViewport;Lanes:TLaneManager);
    destructor Destroy;override;
    procedure Reset;
    function PrepareRideStart(const Position,Direction:TVector3):Boolean;
    procedure BeforePhysics(Dt:Single;const Foci:TVehicleFoci;Enabled:Boolean;
      const Directions:TVehicleFoci=nil);
    procedure UpdatePhysics(Dt:Single);
    procedure OfferCameraVehicles(var Lens:TPeopleLensPath);
    procedure CaptureAudio(out Frame:TVehicleAudioFrame);
    procedure AppendShadowCasters(List:TCastleTransformList);
    function ReflectionRoot:TCastleTransform;
    function IsPreparedScene(Scene:TCastleScene):Boolean;
    function Diagnostics:TJSONObject;
    procedure RefreshRenderQuality;
    property VisibleBeams:TRideBeams read FVisibleBeams;
    property Shadows:TVehicleShadows read FShadows;
    property ProjectedShadows:Boolean read FProjected write FProjected;
    function ProbeSpawn:Boolean;
    procedure PrepareNext;
    procedure InvalidateResources;
    function PreparedModelCount:Integer;
    property ResourcesReady:Boolean read GetResourcesReady;
    property RoadQuery:TVehicleRoadQuery read FRoadQuery write FRoadQuery;
    property ParkedQuery:TVehicleParkedQuery read FParkedQuery write FParkedQuery;
    property WheelSurface:TWheelSurface read FWheelSurface write FWheelSurface;
    property GroundQuery:TGroundQueryFunc read FGroundQuery write FGroundQuery;
  end;
var
  { Explicit MCP profiling only. Flush is included in publication time. }
  VehiclePublishSeconds,VehicleTransformFlushSeconds:Double;
implementation
uses SysUtils,Math,Generics.Collections,CastleApplicationProperties,Osm3dAccessoryAtlas,GameMotorMotion,
  FreezeDiagLog,Osm3dVehicleMaterial,Osm3dWorldVisibility,CastleFrustum,CastleProjection,CastleRectangles,
  CastleTimeUtils,CastleRendererInternalShader,CastleStaticInstancePackets;
type
  TVehicleTrafficViewportAccess=class(TCastleViewport);
var
  { Traffic is updated on the main thread. Keep identities across manager
    recreation as well as Reset, so a lingering fade cannot adopt a new car. }
  NextVehicleAudioId:QWord;

constructor TVehicleTraffic.Create(Owner:TComponent;Viewport:TCastleViewport;Lanes:TLaneManager);
var I,J:Integer;WarmGroup:TSwitchNode;Tone:TEffectNode;
begin
  inherited Create;FOwner:=Owner;FViewport:=Viewport;FLanes:=Lanes;FSeed:=$71AC92;
  ApplicationProperties.OnGLContextCloseObject.Add(@WarmupContextClose);
  FCatalogue:=AcquireVehicleCatalogue;
  FRoot:=TX3DRootNode.Create;
  WarmGroup:=TSwitchNode.Create;WarmGroup.WhichChoice:=-1;FRoot.AddChildren(WarmGroup);
  for I:=0 to High(FSceneTemplates)do begin
    FSceneTemplates[I]:=FCatalogue.Template(I,0,True);WarmGroup.AddChildren(FSceneTemplates[I]);
  end;
  for I:=0 to High(FCars)do begin
    FCars[I]:=TMovingVehicle.Create;FCars[I].Handle:=-1;FCars[I].VisualModel:=0;
    FCars[I].Switch:=TSwitchNode.Create;FCars[I].Switch.WhichChoice:=-1;
    FCars[I].Transform:=TTransformNode.Create;
    Tone:=CreateVehicleToneEffect(0);FCars[I].Transform.AddChildren(Tone);
    FCars[I].Paint:=TSFVec4f(Tone.Field('vehicle_tone'));
    FCars[I].Switch.AddChildren(FCars[I].Transform);FRoot.AddChildren(FCars[I].Switch);
    FCars[I].Visual:=TVehicleVisual.Create(FCars[I].Transform,FSceneTemplates[0],
      FCatalogue.Rig(0),VehicleDimensions(0));
    for J:=1 to High(FSceneTemplates)do
      FCars[I].Visual.PrepareModel(FSceneTemplates[J],FCatalogue.Rig(J),VehicleDimensions(J));
    FCars[I].Visual.SealModels;
  end;
  for I:=0 to High(FParked)do begin FParked[I]:=TVehicleContact.Create;FParked[I].Handle:=-1 end;
  FScene:=TCastleScene.Create(Owner);FScene.Name:='MotorTraffic';FScene.RenderOptions.ShareSourceGeometry:=True;
  { The one traffic scene is an explicit shadow caster. Its switches have
    already removed invisible cars and inactive model choices before the
    shadow collector runs. ReceiveShadowVolumes is independent of it. }
  FScene.CastShadows:=True;FScene.ReceiveShadowVolumes:=False;FScene.Load(FRoot,True);
  FScene.Collides:=False;FScene.Pickable:=False;FViewport.Items.Add(FScene);
  if ApplicationProperties.IsGLContextOpen then FViewport.PrepareResources(FScene,[prRenderSelf]);
  FPlanner:=TMotorPlanWorker.Create;
end;

destructor TVehicleTraffic.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@WarmupContextClose);
  FreeAndNil(FPlanner);
  FreeAndNil(FWarmup);FreeAndNil(FWarmActor);FWarmScene:=nil;
  for I:=0 to High(FCars)do if FCars[I]<>nil then begin
    Remove(FCars[I]);FCars[I].Visual.Free;FCars[I].Free end;
  for I:=0 to High(FParked)do if FParked[I]<>nil then begin
    if FParked[I].Handle>=0 then FLanes.UnregisterRider(FParked[I].Handle);FParked[I].Free;
  end;
  FreeAndNil(FScene);FRoot:=nil;ReleaseVehicleCatalogue(FCatalogue);inherited;
end;

function TVehicleTraffic.PreparedModelCount:Integer;
begin
  if FWarmInvalidated then Result:=0 else Result:=FWarmModel;
end;

function TVehicleTraffic.GetResourcesReady:Boolean;
begin Result:=(FWarmModel>=VEHICLE_MODEL_COUNT)and not FWarmInvalidated end;

procedure TVehicleTraffic.WarmupContextClose(Sender:TObject);
begin
  FWarmModel:=0;FWarmInvalidated:=False;
  FreeAndNil(FWarmActor);FWarmScene:=nil;
end;

procedure TVehicleTraffic.InvalidateResources;
begin
  { Called by graphics/config invalidation, possibly outside a GL frame. }
  FWarmInvalidated:=True;
end;

procedure TVehicleTraffic.PrepareNext;
var Root:TX3DRootNode;SavedPreparing,Done:Boolean;Parked:TShapeNode;
begin
  if not ApplicationProperties.IsGLContextOpen then Exit;
  if FWarmInvalidated then begin
    FreeAndNil(FWarmup);WarmupContextClose(nil);
  end;
  if ResourcesReady then Exit;
  FreezeDiagSetLocation('Vehicle warmup: begin');
  if FWarmup=nil then FWarmup:=TRiderShaderWarmup.Create;
  if FWarmActor=nil then begin
    { A temporary view of an already loaded immutable template. No live car
      switch, lane position, spawn state or physics is changed for warmup. }
    FWarmActor:=TCastleTransform.Create(nil);
    FWarmScene:=TCastleScene.Create(FWarmActor);
    FWarmScene.Name:='VehicleWarmup'+IntToStr(FWarmModel);
    FWarmScene.RenderOptions.ShareSourceGeometry:=True;
    FreezeDiagSetLocation('Vehicle warmup: template '+IntToStr(FWarmModel));
    Root:=TX3DRootNode.Create;Root.AddChildren(CreateVehicleToneEffect(0));
    { Prepare the parked instancing path and the moving optical surfaces
      before the ride seals its shader library. }
    Root.AddChildren(FCatalogue.Template(FWarmModel,0,False));
    { All distant models have identical shader inputs. Submit one actual
      representative here, independent of the current ride camera, so the
      optional rigid program is available after the library is sealed. }
    if FWarmModel=0 then begin
      Parked:=FCatalogue.ParkedShell(0);
      if Parked<>nil then Root.AddChildren(Parked);
    end;
    Root.AddChildren(FCatalogue.Template(FWarmModel,0,True));
    FreezeDiagSetLocation('Vehicle warmup: scene load '+IntToStr(FWarmModel));
    FWarmScene.Load(Root,True);FWarmScene.Collides:=False;FWarmScene.Pickable:=False;
    FWarmActor.Add(FWarmScene);
    FreezeDiagSetLocation('Vehicle warmup: scene loaded');
    Exit;
  end;
  SavedPreparing:=PreparingStaticInstanceVariant;PreparingStaticInstanceVariant:=True;
  try Done:=FWarmup.Step(FViewport,FWarmActor,FWarmScene,FWarmScene)
  finally PreparingStaticInstanceVariant:=SavedPreparing end;
  if Done then begin
    FreezeDiagSetLocation('Vehicle warmup: release prepared scene');
    FWarmup.Finish;Inc(FWarmModel);FreeAndNil(FWarmActor);FWarmScene:=nil;
  end;
  FreezeDiagSetLocation('Vehicle warmup: returned');
end;

procedure TVehicleTraffic.Remove(Car:TMovingVehicle);
begin
  if Car.Handle>=0 then FLanes.UnregisterRider(Car.Handle);
  Car.Handle:=-1;if Car.Active then Inc(FRemoved);Car.Active:=False;Car.AudioId:=0;
  Car.Path:=nil;Car.Switch.WhichChoice:=-1;
end;

function TVehicleTraffic.NearestFocus(const P:TVector3):Single;
var I:Integer;
begin
  Result:=1e30;for I:=0 to High(FFoci)do Result:=Min(Result,RoadDistanceSq(P,FFoci[I]));
  Result:=Sqrt(Result);
end;

function TVehicleTraffic.ApproachingFocus(const P,Dir:TVector3):Boolean;
var I:Integer;V:TVector3;
begin
  Result:=False;
  for I:=0 to High(FFoci)do begin
    V:=FFoci[I]-P;V.Y:=0;
    if(V.LengthSqr<Sqr(TrafficRetireFar))and(TVector3.DotProduct(V,Dir)>V.Length*0.15)then Exit(True);
  end;
end;

function TVehicleTraffic.VisibleToCamera(const P:TVector3):Boolean;
begin
  Result:=False;if(FViewport=nil)or(FViewport.Camera=nil)then Exit;
  { Include the whole largest vehicle and a margin at the frame edge.
    The camera frustum follows projection/pose changes, including helicopter
    and portrait views. Distance alone must not permit visible spawning. }
  Result:=FViewport.Camera.Frustum.SphereCollisionPossibleSimple(P+Vector3(0,1.5,0),144);
end;

function TVehicleTraffic.CanIntroduce(const P,Dir,Dimensions:TVector3):Boolean;
var I:Integer;Q,Right:TVector3;Clip:TVector4;Screen:TVector2;
  ViewProjection:TMatrix4;Lo,Hi:TVector2;
begin
  if not VisibleToCamera(P)then Exit(True);
  Result:=False;
  { A straight road can remain visible all the way to the horizon. Requiring
    off-screen spawning alone removes its entire oncoming stream. Only allow
    a visible entry in the far shell when the FULL projected vehicle fits
    inside twelve physical pixels, including high-DPI/orthographic views.
    Five pixels excluded all frontal cars even at the outer 750 m shell. }
  if(NearestFocus(P)<450)or(FViewport.EffectiveWidth<=0)or(FViewport.EffectiveHeight<=0)then Exit;
  Screen:=FViewport.PositionFromWorld(P); { refresh the effective projection }
  ViewProjection:=FViewport.Camera.ProjectionMatrix*FViewport.Camera.Matrix;
  Right:=TrafficRight(Dir);Lo:=Vector2(1e30,1e30);Hi:=Vector2(-1e30,-1e30);
  for I:=0 to 7 do begin
    Q:=P+Right*(Dimensions.X*(Single(I and 1)-0.5))+
      Dir*(Dimensions.Z*(Single((I shr 1)and 1)-0.5))+Vector3(0,Dimensions.Y*((I shr 2)and 1),0);
    Clip:=ViewProjection*Vector4(Q.X,Q.Y,Q.Z,1);
    if(Clip.W<=0.001)or(Clip.Z< -Clip.W)then Exit;
    Screen:=Vector2(Clip.X/Clip.W,Clip.Y/Clip.W);
    Lo.X:=Min(Lo.X,Screen.X);Lo.Y:=Min(Lo.Y,Screen.Y);
    Hi.X:=Max(Hi.X,Screen.X);Hi.Y:=Max(Hi.Y,Screen.Y);
  end;
  Result:=((Hi.X-Lo.X)*FViewport.RenderRect.Width*0.5<=12)and
    ((Hi.Y-Lo.Y)*FViewport.RenderRect.Height*0.5<=12);
end;

procedure TVehicleTraffic.RefreshRoads;
var Near,NextRoads:TTravelRoads;I,J,N:Integer;Keys:specialize TDictionary<string,Boolean>;Key:string;
  Changed:Boolean;
begin
  if not Assigned(FRoadQuery)then begin
    if Length(FRoads)>0 then begin Inc(FNetworkRevision);FPlanner.Cancel end;
    FRoads:=nil;FLanes.SetTrafficRoads(nil);Exit end;N:=0;
  Keys:=specialize TDictionary<string,Boolean>.Create;
  try
    for I:=0 to High(FFoci)do begin
      Near:=FRoadQuery(FFoci[I],TrafficRoadRadius);
      for J:=0 to High(Near)do begin
        if not MotorRoadUsable(Near[J],False)and not MotorRoadUsable(Near[J],True)then Continue;
        Key:=IntToStr(Near[J].WayId)+':'+IntToStr(Near[J].Traffic.NodeA)+':'+IntToStr(Near[J].Traffic.NodeB);
        if Keys.ContainsKey(Key)then Continue;Keys.Add(Key,True);
        if N=Length(NextRoads)then SetLength(NextRoads,Max(128,N*2));NextRoads[N]:=Near[J];Inc(N);
      end;
    end;
    SetLength(NextRoads,N);Changed:=N<>Length(FRoads);
    if not Changed then for I:=0 to N-1 do begin
      if(NextRoads[I].WayId<>FRoads[I].WayId)or(NextRoads[I].Width<>FRoads[I].Width)or
        (NextRoads[I].Bridge<>FRoads[I].Bridge)or
        ((NextRoads[I].A-FRoads[I].A).LengthSqr<>0)or
        ((NextRoads[I].B-FRoads[I].B).LengthSqr<>0)or
        not CompareMem(@NextRoads[I].Traffic,@FRoads[I].Traffic,SizeOf(TTrafficRoadInfo))then begin Changed:=True;Break end;
    end;
    { A periodic query is not a network revision. Keep connectivity and turn
      proofs while the actual roads/heights/permissions are unchanged. }
    if Changed or(FNetworkRevision=0)then begin
      Inc(FNetworkRevision);FPlanner.Cancel;FRoads:=NextRoads;
      FLanes.SetTrafficRoads(FRoads);
    end;
  finally Keys.Free end;
end;

procedure TVehicleTraffic.RefreshContacts;
var I,J,K,Slot:Integer;Near:TTileVehicles;Dim,Dir:TVector3;C:TVehicleContact;
  procedure Collect(const P:TVector3;Radius:Single);
  var A,B,FreeSlot:Integer;
  begin
    Near:=FParkedQuery(P,Radius);
    for A:=0 to High(Near)do begin
      Slot:=-1;FreeSlot:=-1;
      for B:=0 to High(FParked)do begin
        if FParked[B].Active and(FParked[B].Placement.SourceId=Near[A].SourceId)and
          (FParked[B].Placement.Seed=Near[A].Seed)and
          (RoadDistanceSq(FParked[B].Placement.Position,Near[A].Position)<0.01)then begin Slot:=B;Break end;
        if not FParked[B].Active and(FreeSlot<0)then FreeSlot:=B;
      end;
      if Slot<0 then Slot:=FreeSlot;if Slot<0 then Continue;
      C:=FParked[Slot];C.Seen:=True;if C.Active then Continue;
      C.Placement:=Near[A];Dim:=VehicleDimensions(C.Placement.ModelId);
      C.Handle:=FLanes.RegisterRider(C);FLanes.SetParticipantShape(C.Handle,tpkParkedVehicle,Dim.Z*0.5,Dim.X*0.5,Dim.Y);
      Dir:=Vector3(Sin(C.Placement.Yaw),0,Cos(C.Placement.Yaw));
      FLanes.SetRiderPose(C.Handle,C.Placement.Position,Dir,0,0,0);C.Active:=True;
    end;
  end;
begin
  for I:=0 to High(FParked)do FParked[I].Seen:=False;
  if FEnabled and Assigned(FParkedQuery)then begin
    for I:=0 to High(FFoci)do Collect(FFoci[I],55);
    for I:=0 to High(FCars)do if FCars[I].Active then Collect(FCars[I].Placement.Position,35);
  end;
  for I:=0 to High(FParked)do if FParked[I].Active and not FParked[I].Seen then begin
    FLanes.UnregisterRider(FParked[I].Handle);FParked[I].Active:=False;FParked[I].Handle:=-1;
  end;
end;

{$I GameVehicleSpawn.inc}

procedure TVehicleTraffic.ExtendPath(Car:TMovingVehicle);
var Job:TMotorPlanJob;I:Integer;Base:Single;
begin
  if(Length(FRoads)=0)or(FClock<Car.NextExtend)or FPlanner.Busy then Exit;
  if Car.Path[High(Car.Path)].ResumeA=0 then Exit;
  Base:=Car.Path[High(Car.Path)].Distance;
  if Base-Car.Distance>Max(120,Car.Speed*10+30)then Exit;
  Job:=TMotorPlanJob.Create;Job.Kind:=mpExtend;
  Job.Generation:=FPlannerGeneration;Job.RoadRevision:=FNetworkRevision;
  Job.Roads:=Copy(FRoads);Job.Path:=Copy(Car.Path);Job.CarId:=Car.AudioId;
  Job.PathRevision:=Car.PathRevision;Job.Slot:=-1;
  for I:=0 to High(FCars)do if FCars[I]=Car then begin Job.Slot:=I;Break end;
  Job.Seed:=VehicleHash(QWord(Car.Placement.Seed)xor QWord(Round(Base)));
  Job.ModelId:=Car.Placement.ModelId;
  if FPlanner.Submit(Job)then begin Inc(FPlanSubmitted);Car.NextExtend:=FClock+2 end
  else Job.Free;
end;

procedure TVehicleTraffic.AcceptExtension(Car:TMovingVehicle;const Extra:TMotorPath);
var Joined:TMotorPath;I,Cut,Keep:Integer;Base:Single;
begin
  Car.ExtensionFailed:=(Length(Extra)<2)or(Extra[High(Extra)].Distance<0.5);
  if Car.ExtensionFailed then Exit;
  Car.TerminalWait:=0;
  Base:=Car.Path[High(Car.Path)].Distance;
  { Keep absolute travelled distance, current segment and any held junction.
    Drop consumed points so hours of circulation cannot grow the path buffer. }
  Cut:=0;
  while(Cut+2<Length(Car.Path))and(Car.Path[Cut+1].Distance<Car.Distance-20)do Inc(Cut);
  Cut:=Min(Cut,Car.Gate);Keep:=Length(Car.Path)-Cut;
  SetLength(Joined,Keep+Length(Extra)-1);
  for I:=0 to Keep-1 do Joined[I]:=Car.Path[Cut+I];
  { The artificial zero-speed tail becomes an ordinary through point. }
  Joined[Keep-1]:=Extra[0];Joined[Keep-1].Distance:=Base;
  for I:=1 to High(Extra)do begin
    Joined[Keep+I-1]:=Extra[I];Joined[Keep+I-1].Distance:=Base+Extra[I].Distance;
  end;
  Car.Path:=Joined;Inc(Car.PathRevision);Car.Gate:=Max(0,Car.Gate-Cut);
  if Car.PassedStop>=0 then Car.PassedStop:=Car.PassedStop-Cut;
end;

procedure TVehicleTraffic.UpdateGate(Car:TMovingVehicle);
var D:Single;Red:Boolean;G:TMotorPathPoint;
begin
  while(Car.Gate<Length(Car.Path))and((Car.Path[Car.Gate].Junction=0)or
    (Car.Path[Car.Gate].Distance<Car.Distance-Max(18,Car.Dimensions.Z+10)))do Inc(Car.Gate);
  if Car.Gate>=Length(Car.Path)then begin FLanes.SetJunction(Car.Handle,0,0,False);Exit end;
  G:=Car.Path[Car.Gate];D:=G.Distance-Car.Distance-Car.Dimensions.Z*0.5-0.5;
  if D>45 then begin FLanes.SetJunction(Car.Handle,0,0,False);Exit end;
  Red:=False;
  if G.Signal and(D>=-0.25)then begin
    Red:=not TrafficSignalAllows(G.Approach,G.Junction);
  end;
  if Red then FLanes.SetJunction(Car.Handle,0,0,False)
  else FLanes.SetJunction(Car.Handle,G.Junction,D,D< -0.25);
end;

procedure TVehicleTraffic.PublishIntent(Car:TMovingVehicle);
var Intent:TTrafficIntent;I,K,Vertex:Integer;S,V,W,D,BaseY,Offset,Lo,Hi,Span,NextS,EndS,StepS:Single;
  P,Dir,BeforeDir,AfterDir:TVector3;G:TMotorPathPoint;
begin
  Intent:=Default(TTrafficIntent);
  Intent.PlannedOffset:=Car.TargetOffset;
  SampleMotorPath(Car.Path,Car.Distance,P,Dir,V,W);BaseY:=Car.Placement.Position.Y-P.Y;
  Intent.Ready:=Car.TerminalWait=0;
  Intent.DesiredSpeed:=Min(V,Car.CyclePass.SpeedLimit);Span:=Max(75,Max(Car.Speed,V)*10+15);
  if Car.Gate<Length(Car.Path)then begin
    G:=Car.Path[Car.Gate];D:=G.Distance-Car.Distance-Car.Dimensions.Z*0.5-0.5;
    Intent.ApproachDirection:=G.Approach;Intent.Priority:=G.Priority;
    Intent.SignalControlled:=G.Signal;
    if(D>=-0.25)and(D<45)then
      Intent.Ready:=Intent.Ready and not(G.Signal and not TrafficSignalAllows(G.Approach,G.Junction))and
        not(G.Stop and(Car.PassedStop<>Car.Gate));
  end;
  S:=Max(0,Car.Distance-15);EndS:=Min(Car.Distance+Span,Car.Path[High(Car.Path)].Distance);
  StepS:=Max(3,Span/70);Vertex:=1;
  for I:=0 to High(Intent.Points)do begin
    if I>0 then begin
      NextS:=Min(EndS,S+StepS);
      if(S<Car.Distance)and(NextS>Car.Distance)then NextS:=Car.Distance;
      if(Car.CyclePass.Phase=cpPassing)and(S<Car.CyclePass.ReturnAt)then
        NextS:=Min(NextS,Car.CyclePass.ReturnAt);
      while(Vertex<High(Car.Path))and(Car.Path[Vertex].Distance<=S+0.01)do Inc(Vertex);
      K:=Vertex;
      while(K<High(Car.Path))and(Car.Path[K].Distance<NextS-0.01)do begin
        BeforeDir:=Car.Path[K].Position-Car.Path[K-1].Position;BeforeDir.Y:=0;
        AfterDir:=Car.Path[K+1].Position-Car.Path[K].Position;AfterDir.Y:=0;
        if(Car.Path[K].Junction<>0)or
          ((BeforeDir.LengthSqr>0.001)and(AfterDir.LengthSqr>0.001)and
           (TVector3.DotProduct(BeforeDir.Normalize,AfterDir.Normalize)<0.995))then begin
          NextS:=Car.Path[K].Distance;Break;
        end;
        Inc(K);
      end;
      S:=NextS;
    end;
    if(Intent.Count>0)and(S-Car.Distance<=Intent.Points[Intent.Count-1].Distance+0.01)then Continue;
    SampleMotorGeometry(Car.Path,S,P,Dir,Intent.Points[Intent.Count].RoadCenter,
      Intent.Points[Intent.Count].RoadHalfWidth,Lo,Hi,Car.CyclePass.Borrowing);
    if(Car.CyclePass.Phase=cpPassing)and(S>Car.CyclePass.ReturnAt)then begin
      Offset:=MotorOffsetAfterTravel(Car.Offset,Car.TargetOffset,Car.CyclePass.ReturnAt-Car.Distance,Car.Speed);
      Offset:=MotorOffsetAfterTravel(Offset,EnsureRange(0.0,Lo,Hi),S-Car.CyclePass.ReturnAt,Car.Speed);
    end else Offset:=MotorOffsetAfterTravel(Car.Offset,EnsureRange(Car.TargetOffset,Lo,Hi),S-Car.Distance,Car.Speed);
    Intent.Points[Intent.Count].Position:=P+TrafficRight(Dir)*Offset+Vector3(0,BaseY,0);
    Intent.Points[Intent.Count].RoadCenter.Y:=Intent.Points[Intent.Count].RoadCenter.Y+BaseY;
    Intent.Points[Intent.Count].Distance:=S-Car.Distance;Inc(Intent.Count);
    if S>=EndS-0.01 then Break;
  end;
  FLanes.SetTrafficIntent(Car.Handle,Intent);
end;

procedure TVehicleTraffic.Reset;
var I:Integer;
begin
  FPlanner.Cancel;Inc(FPlannerGeneration);Inc(FNetworkRevision);
  for I:=0 to High(FCars)do if FCars[I].Active then Remove(FCars[I]);
  FShadows.Clear;FProjected:=False;
  FEnabled:=False;FFoci:=nil;FFocusDirections:=nil;FScene.Exists:=False;RefreshContacts;
  FRoads:=nil;
  FLanes.SetTrafficRoads(nil);
  FClock:=0;FRefresh:=0;FNextSpawn:=0;FContactsRefresh:=0;FSeed:=$71AC92;FSpawnFocus:=0;FSpawnAttempt:=0;
  FRecentCount:=0;FInitialPlacement:=False;FStartDeadline:=0;
  FBeamTick:=0;FBeamCars:=Default(TBeamCars);FVisibleBeams:=Default(TRideBeams);
end;

procedure TVehicleTraffic.UpdateHeadlights(const Cars:TBeamCars;const Distances:TBeamDistances;Enabled:Boolean);
var Targets:array[1..3] of Single;Matched:array[1..3] of Boolean;
  I,J:Integer;Car:TMovingVehicle;Tick:QWord;Dt,T:Single;
  function Target(Index:Integer):Single;
  var Gain:Single;
  begin
    Gain:=EnsureRange((Sqr(130.0)-Distances[Index])/(Sqr(130.0)-Sqr(80.0)),0.0,1.0);
    Result:=VehicleHeadlightPower*Gain*Gain*(3-2*Gain);
  end;
begin
  if not Enabled then begin
    if FBeamTick<>0 then begin
      FBeamTick:=0;FBeamCars:=Default(TBeamCars);FVisibleBeams:=Default(TRideBeams);
    end;
    Exit;
  end;
  Tick:=GetTickCount64;Dt:=0;
  if FBeamTick<>0 then Dt:=Min(0.12,(Tick-FBeamTick)*0.001);
  FBeamTick:=Tick;
  FillChar(Targets,SizeOf(Targets),0);FillChar(Matched,SizeOf(Matched),0);
  { Keep the same source while two cars exchange distance rank. A recycled
    traffic slot represents a new car and must enter with its own fade. }
  for I:=1 to High(Cars) do if Cars[I]<>nil then
    for J:=1 to High(FBeamCars) do if (FBeamCars[J]=Cars[I])and(FBeamIds[J]=Cars[I].AudioId) then begin
      Targets[J]:=Target(I);Matched[I]:=True;Break;
    end;
  for I:=1 to High(Cars) do if (Cars[I]<>nil)and not Matched[I] then
    for J:=1 to High(FBeamCars) do if FBeamCars[J]=nil then begin
      FBeamCars[J]:=Cars[I];FBeamIds[J]:=Cars[I].AudioId;Targets[J]:=Target(I);Break;
    end;
  for J:=1 to High(FBeamCars) do begin
    Car:=FBeamCars[J];if Car=nil then Continue;
    if Car.Active and(Car.AudioId=FBeamIds[J])and(Car.Switch.WhichChoice>=0) then begin
      FVisibleBeams[J].Origin:=Car.Placement.Position+Car.Direction*(Car.Dimensions.Z*0.48)
        +Vector3(0,Min(1.1,Car.Dimensions.Y*0.46),0);
      FVisibleBeams[J].Direction:=Car.Direction;
    end;
    T:=FVisibleBeams[J].Power;
    if Targets[J]>T then T:=Min(Targets[J],T+1.8*Dt) else T:=Max(Targets[J],T-3.0*Dt);
    FVisibleBeams[J].Power:=T;
    if (T=0)and(Targets[J]=0)then FBeamCars[J]:=nil;
  end;
end;

procedure TVehicleTraffic.RefreshRenderQuality;
var I,Choice,J,K:Integer;Visible,AnyVisible,CameraReady:Boolean;
  BeamDistances:TBeamDistances;Selected:TBeamCars;DistanceSq:Single;NightBeams:Boolean;
  Limit,WheelPixels,LimitSquared:Single;P,CameraPosition,CameraUp,Dim,Q:TVector3;
  Car:TMovingVehicle;ViewProjection:TMatrix4;ClipA,ClipB:TVector4;
  Projection:TProjection;ViewRect:TRectangle;Frustum:TFrustum;
  ProfileStarted,FlushStarted:TTimerResult;
begin
  if ProfileSharedEffects then ProfileStarted:=Timer;
  try
  { This is the sole visual publication barrier. The final main camera is
    already selected; reflection/shadow passes use precisely the same set.
    A car outside the frame deliberately contributes neither of those. }
  AnyVisible:=False;
  FShadows.Clear;
  Selected:=Default(TBeamCars);
  NightBeams:=VehicleHeadlightPower>0.001;
  for J:=1 to High(BeamDistances) do BeamDistances[J]:=Sqr(130.0);
  Limit:=WorldLayerRenderDistance(wrlVehicles);
  CameraReady:=(FViewport<>nil)and(FViewport.Camera<>nil);
  if CameraReady then begin
    ViewRect:=FViewport.RenderRect.Round;
    CameraReady:=(ViewRect.Width>0)and(ViewRect.Height>0);
  end;
  LimitSquared:=Sqr(Limit+6);
  CameraPosition:=TVector3.Zero;
  if CameraReady then begin
    { Camera.Frustum/ProjectionMatrix still describe the preceding draw.
      Match ApplyProjection locally, including resize and distortion, without
      changing the shared camera or GL state before shadow/reflection passes. }
    Projection:=TVehicleTrafficViewportAccess(FViewport).CalculateProjection;
    {$push}{$warnings off} { OnProjection is deprecated but still supported. }
    if Assigned(FViewport.OnProjection)then FViewport.OnProjection(Projection);
    {$pop}
    Projection.PerspectiveAnglesRad.Y:=Projection.PerspectiveAnglesRad.Y*
      FViewport.InternalDistortFieldOfViewY;
    CameraPosition:=FViewport.Camera.WorldTranslation;
    ViewProjection:=Projection.Matrix(FViewport.InternalDistortViewAspect*
      ViewRect.Width/ViewRect.Height)*FViewport.Camera.Matrix;
    Frustum.Init(ViewProjection);
    CameraUp:=FViewport.Camera.Up;
  end;
  for I:=0 to High(FCars)do if FCars[I].Active then begin
    Car:=FCars[I];P:=Car.Placement.Position;Dim:=Car.Dimensions;
    Visible:=FEnabled and WorldLayerVisible(wrlVehicles);
    if Visible and (Limit>0) then begin
      DistanceSq:=(P-CameraPosition).LengthSqr;
      Visible:=DistanceSq<LimitSquared;
    end;
    if Visible and CameraReady then begin
      { Bounds include the complete body, wheels and suspension, rather than
        testing the centre or using the 12 m spawn exclusion sphere. }
      Visible:=Frustum.SphereCollisionPossibleSimple(
        P+Vector3(0,Dim.Y*0.5,0),Car.CullRadiusSquared);
    end;
    Visible:=Visible and FLanes.RecoveryModelVisible(Car.Handle);
    WheelPixels:=0;
    if Visible and CameraReady and(Car.Visual<>nil)then begin
      ClipA:=ViewProjection*Vector4(P.X,P.Y,P.Z,1);
      Q:=P+CameraUp*(Car.Visual.MaxRadius*2);
      ClipB:=ViewProjection*Vector4(Q.X,Q.Y,Q.Z,1);
      if(ClipA.W>0.001)and(ClipB.W>0.001)then
        WheelPixels:=Abs(ClipB.Y/ClipB.W-ClipA.Y/ClipA.W)*FViewport.RenderRect.Height*0.5;
    end;
    if Car.Visual<>nil then begin
      if Visible then Car.Visual.WheelSurface:=FWheelSurface;
      Car.Visual.UpdatePose(P,Car.Direction,FGroundQuery,WheelPixels,Visible);
      if Visible then begin
        Car.Placement.Pitch:=Car.Visual.Pitch;Car.Placement.Roll:=Car.Visual.Roll;
      end;
    end;
    Choice:=-1;
    if Visible then begin
      AnyVisible:=True;Choice:=0;
      if NightBeams and CameraReady then begin
        if Limit<=0 then DistanceSq:=(P-CameraPosition).LengthSqr;
        for J:=1 to 3 do if DistanceSq<BeamDistances[J] then begin
          for K:=3 downto J+1 do begin
            BeamDistances[K]:=BeamDistances[K-1];Selected[K]:=Selected[K-1];
          end;
          BeamDistances[J]:=DistanceSq;Selected[J]:=Car;
          Break;
        end;
      end;
      Car.Visual.PublishPlacement(P,Car.Placement.Yaw);
      if CameraReady then Car.Visual.AppendShadow(FShadows,CameraPosition,P,Car.Direction,Dim);
    end;
    if Car.Switch.WhichChoice<>Choice then Car.Switch.WhichChoice:=Choice;
  end;
  UpdateHeadlights(Selected,BeamDistances,NightBeams and CameraReady and FEnabled and WorldLayerVisible(wrlVehicles));
  FScene.Visible:=AnyVisible;
  { Items.Update ran before physics/camera. Flush current poses once, before
    any pass reads bounds/matrices, including a paused camera-only switch. }
  if ProfileSharedEffects then FlushStarted:=Timer;
  try
    FScene.InternalFlushTransformations;
  finally
    if ProfileSharedEffects then VehicleTransformFlushSeconds:=VehicleTransformFlushSeconds+
      TimerSeconds(Timer,FlushStarted);
  end;
  finally
    if ProfileSharedEffects then VehiclePublishSeconds:=VehiclePublishSeconds+
      TimerSeconds(Timer,ProfileStarted);
  end;
end;

procedure TVehicleTraffic.BeforePhysics(Dt:Single;const Foci:TVehicleFoci;Enabled:Boolean;
  const Directions:TVehicleFoci);
var I,Active:Integer;Car:TMovingVehicle;Distance,Lo,Hi,V,W:Single;Retired:Boolean;P,Dir:TVector3;
begin
  if FInitialPlacement then FinishInitialPlacement;
  FFoci:=Foci;FFocusDirections:=Directions;FEnabled:=Enabled and(Length(FFoci)>0);FScene.Exists:=FEnabled;
  if not FEnabled then begin
    if FPlanner.Busy then begin FPlanner.Cancel;Inc(FPlannerGeneration)end;
    for I:=0 to High(FCars)do if FCars[I].Active then Remove(FCars[I]);
    RefreshContacts;Exit;
  end;
  FClock:=FClock+Max(0,Dt);FRefresh:=FRefresh-Dt;FContactsRefresh:=FContactsRefresh-Dt;
  if FRefresh<=0 then begin RefreshRoads;FRefresh:=2 end;
  ApplyPlanner;
  Active:=0;Retired:=False;
  for I:=0 to High(FCars)do begin
    Car:=FCars[I];if not Car.Active then Continue;
    Distance:=NearestFocus(Car.Placement.Position);
    { No off-screen global simulation: reclaim the model slot, path and lane
      participant as soon as it leaves every local avatar's neighbourhood. }
    if(Distance>TrafficRetireFar)or((Distance>TrafficRetireUnseen)and
      not VisibleToCamera(Car.Placement.Position)and
      not ApproachingFocus(Car.Placement.Position,Car.Direction))then begin Remove(Car);Retired:=True;Continue end;
    ExtendPath(Car);
    { At a genuine end of trip a stationary car has no forward intent.
      Give an extension time to arrive. Retire unseen trips first and bound
      the dwell even when a rider is watching the dead end. Queues upstream
      of a signal or another vehicle never qualify as arrivals. }
    if (Car.Path[High(Car.Path)].Distance-Car.Distance<=0.15) and
       (Car.Speed<0.5) then
      Car.TerminalWait:=Car.TerminalWait+Max(0,Dt)
    else Car.TerminalWait:=0;
    if (Car.TerminalWait>=3) and
       ((Car.Path[High(Car.Path)].ResumeA=0) or Car.ExtensionFailed) and
       ((Car.TerminalWait>=12) or not VisibleToCamera(Car.Placement.Position)) then begin
      Remove(Car);Retired:=True;Continue;
    end;
    if(Car.Distance>=Car.Path[High(Car.Path)].Distance-3.0)and
      (Car.Speed<0.5)and(Distance>TrafficSpawnNear)and not VisibleToCamera(Car.Placement.Position)then begin Remove(Car);Retired:=True;Continue end;
    Inc(Active);FLanes.SetRiderPose(Car.Handle,Car.Placement.Position,Car.Direction,Car.Width,Car.Offset,Car.Speed);
    { Publish the corridor we are going to drive, before shared arbitration.
      Selecting it only in UpdatePhysics left a blocked straight intent in
      the scheduler while the vehicle was trying to take a free adjacent lane. }
    if FClock>=Car.NextPlan then begin
      SampleMotorPath(Car.Path,Car.Distance,P,Dir,V,W);
      if not FLanes.PlanCyclePass(Car.Handle,Car.Path,Car.Distance,P.Y,V,
        MotorAcceleration(Car.Dimensions.Z),Car.CyclePass,Car.TargetOffset)then begin
        MotorPathBounds(Car.Path,Car.Distance,Lo,Hi);
        Car.TargetOffset:=FLanes.MotorOffsetOnPath(Car.Handle,Lo,Hi,Car.Offset,Dir);
      end;
      Car.NextPlan:=FClock+0.25;
    end;
    UpdateGate(Car);PublishIntent(Car);
  end;
  if Retired or(FContactsRefresh<=0)then begin RefreshContacts;FContactsRefresh:=0.35 end;
  if(FClock>=FNextSpawn)and(Active<Min(MaxTrafficVehicles,20+(Length(FFoci)-1)*4))then begin
    if Spawn(False)then FNextSpawn:=FClock+0.55 else FNextSpawn:=FClock+0.2;
  end;
end;

procedure TVehicleTraffic.UpdatePhysics(Dt:Single);
var I,J,Steps:Integer;Car:TMovingVehicle;P,Dir,Move,Allowed,Heading,Right,SteerPoint,SteerDir:TVector3;
  Desired,Width,Travel,StepDt,Fraction,Y,D,Lo,Hi,Target,NewOffset,Acceleration,
  PlannedCurvature,Lookahead,StopDistance,OffsetSpeed:Single;
  G:TMotorPathPoint;Red:Boolean;
begin
  if not FEnabled or(Dt<=0)then Exit;
  for I:=0 to High(FCars)do begin FCars[I].FrameTravel:=0;FCars[I].FrameYaw:=0 end;
  Steps:=EnsureRange(Ceil(Dt/0.025),1,128);StepDt:=Dt/Steps;
  for J:=1 to Steps do for I:=0 to High(FCars)do begin
    Car:=FCars[I];if not Car.Active then Continue;
    SampleMotorPath(Car.Path,Car.Distance,P,Dir,Desired,Width);
    MotorPathBounds(Car.Path,Car.Distance,Lo,Hi,Car.CyclePass.Borrowing);
    Target:=EnsureRange(Car.TargetOffset,Lo,Hi);
    Desired:=Min(Desired,Car.CyclePass.SpeedLimit);
    Desired:=Min(Desired,FLanes.TrafficLimit(Car.Handle,Abs(Target-Car.Offset)>0.12));
    if Car.Gate<Length(Car.Path)then begin
      G:=Car.Path[Car.Gate];D:=G.Distance-Car.Distance-Car.Dimensions.Z*0.5-0.5;
      if(D<45)and(D>=-0.25)then begin
        Red:=False;
        if G.Signal then begin
          Red:=not TrafficSignalAllows(G.Approach,G.Junction);
        end;
        StopDistance:=D;
        if G.Stop and(Car.PassedStop<>Car.Gate)then begin
          StopDistance:=FLanes.ScheduledStopDistance(Car.Handle,D);
          if(StopDistance<1)and(Car.Speed<0.25)then Car.StopWait:=Car.StopWait+StepDt
          else Car.StopWait:=0;
          if Car.StopWait>=1.2 then begin Car.PassedStop:=Car.Gate;Car.StopWait:=0 end else Red:=True;
        end;
        if Red then Desired:=Min(Desired,Sqrt(4*Max(0,StopDistance)));
      end;
    end;
    Acceleration:=MotorAcceleration(Car.Dimensions.Z);
    if Desired>Car.Speed then Car.Speed:=Min(Desired,Car.Speed+Acceleration*StepDt)
    else Car.Speed:=Max(Desired,Car.Speed-4.5*StepDt);
    Travel:=Car.Speed*StepDt;OffsetSpeed:=Car.Speed;
    NewOffset:=MotorOffsetAfterTravel(Car.Offset,Target,Travel,OffsetSpeed);
    SampleMotorPath(Car.Path,Car.Distance+Travel,P,Dir,Desired,Width);
    Right:=TrafficRight(Dir);P:=P+Right*NewOffset;
    Move:=P-Car.Placement.Position;Move.Y:=0;
    { Steering a stopped car changes its wheels, not the whole body yaw.
      In particular a waiting car at a path vertex must not pivot in place
      towards the tangent of the following junction segment. }
    if Move.Length<0.00001 then begin
      { The first fraction of a millimetre can round to the same world
        coordinate. Let acceleration build until a sweep is representable. }
      if Car.Distance>=Car.Path[High(Car.Path)].Distance then Car.Speed:=0;
      Continue;
    end;
    { Advance the body and rear-axle heading as one rigid motion. A blocked
      prefix changes BOTH position and yaw; no rotate-first side swing. }
    Allowed:=FLanes.ConstrainMotorMotion(Car,Car.Placement.Position,Car.Direction,
      Move,Car.Dimensions.Z*0.31,Heading);
    Dir:=Heading;
    Fraction:=1;if Move.Length>0.0001 then Fraction:=EnsureRange(Allowed.Length/Move.Length,0,1);
    if Fraction<0.999 then begin
      Inc(Car.MovementRejected);Car.Speed:=0;
      P:=Car.Placement.Position+Allowed;Travel:=Travel*Fraction;
      { The sweep accepted a prefix of this straight micro-step. Preserve
        its actual lateral fraction, including a step that reached target. }
      NewOffset:=Car.Offset+(NewOffset-Car.Offset)*Fraction;
      if Fraction<0.0001 then Continue;
    end;
    Car.Distance:=Min(Car.Path[High(Car.Path)].Distance,Car.Distance+Travel);Car.Offset:=NewOffset;
    Car.FrameTravel:=Car.FrameTravel+Allowed.Length;
    Car.FrameYaw:=Car.FrameYaw+ArcTan2(Dir.X*Car.Direction.Z-Dir.Z*Car.Direction.X,
      TVector3.DotProduct(Dir,Car.Direction));
    Car.Direction:=Dir;Car.Width:=Width;Car.Placement.Position:=P;Car.Placement.Yaw:=ArcTan2(Dir.X,Dir.Z);
    FLanes.SetRiderPose(Car.Handle,P,Dir,Width,Car.Offset,Car.Speed);UpdateGate(Car);
  end;
  { Keep only numerical motion here. Publishing any hidden transform makes
    CGE walk every prepared model choice even when there are zero draw calls.
    Render quality and the final camera decide which poses to publish later. }
  for I:=0 to High(FCars)do begin
    Car:=FCars[I];if not Car.Active then Continue;
    P:=Car.Placement.Position;Dir:=Car.Direction;
    if Assigned(FGroundQuery)and FGroundQuery(P.X,P.Z,P.Y,Y)and(Abs(Y-P.Y)<2)then P.Y:=Y+0.015;
    if Car.Visual<>nil then begin
      { The wheel steering request still exists at zero accepted travel.
        Look down the existing motor corridor; never rotate a stationary body. }
      Lookahead:=Max(3.5,Car.Visual.Wheelbase+Car.Speed*0.25);
      SampleMotorPath(Car.Path,Car.Distance+Lookahead,SteerPoint,SteerDir,Desired,Width);
      SteerPoint:=SteerPoint+TrafficRight(SteerDir)*Car.TargetOffset-P;SteerPoint.Y:=0;
      Right:=Vector3(Dir.Z,0,-Dir.X);
      PlannedCurvature:=2*TVector3.DotProduct(SteerPoint,Right)/Max(1,SteerPoint.LengthSqr);
      Car.Visual.AdvanceMotion(Dt,Car.FrameTravel,Car.FrameYaw,Car.Speed,PlannedCurvature);
    end;
    Car.Placement.Position:=P;
    FLanes.SetRiderPose(Car.Handle,P,Car.Direction,Car.Width,Car.Offset,Car.Speed);
  end;
end;

procedure TVehicleTraffic.OfferCameraVehicles(var Lens:TPeopleLensPath);
var I:Integer;Car:TMovingVehicle;
begin
  if not FEnabled or not WorldLayerVisible(wrlVehicles) then Exit;
  { Use the current physics placement, even on a camera cut. Visibility
    from the preceding frame and a rendered wheel pose are both stale. }
  for I:=0 to High(FCars) do begin
    Car:=FCars[I];
    if (Car=nil) or not Car.Active then Continue;
    if (Car.Placement.Position-Lens.Origin).LengthSqr>Sqr(42.0) then Continue;
    if FLanes.RecoveryModelVisible(Car.Handle) then
      Lens.OfferVehicle(Car.Placement.Position,Car.Direction,Car.Dimensions,Car.Speed)
  end
end;

procedure TVehicleTraffic.CaptureAudio(out Frame:TVehicleAudioFrame);
var I:Integer;Car:TMovingVehicle;Dim:TVector3;
begin
  Frame:=Default(TVehicleAudioFrame);if not FEnabled then Exit;
  for I:=0 to High(FCars)do begin
    Car:=FCars[I];if not Car.Active then Continue;
    Frame[I].Id:=Car.AudioId;Frame[I].ModelId:=Car.Placement.ModelId;
    Frame[I].Seed:=Car.Placement.Seed;Frame[I].Speed:=Car.Speed;
    Dim:=Car.Dimensions;
    Frame[I].Position:=Car.Placement.Position+Vector3(0,Min(1.2,Dim.Y*0.4),0);
  end;
end;

procedure TVehicleTraffic.AppendShadowCasters(List:TCastleTransformList);
var Root:TCastleTransform;
begin
  { In a normal ride the outdoor lighting pass resolves the vehicle
    footprint, so its full CGE geometry must not be sent to the dynamic
    BLAS as well. Other viewports can use the regular atlas. }
  if FProjected then Exit;
  Root:=ReflectionRoot;if Root<>nil then List.Add(Root);
end;

function TVehicleTraffic.ReflectionRoot:TCastleTransform;
begin
  Result:=nil;
  if FEnabled and(FScene<>nil)and FScene.Visible and WorldLayerVisible(wrlVehicles)then Result:=FScene;
end;

function TVehicleTraffic.IsPreparedScene(Scene:TCastleScene):Boolean;
begin
  { Resource ownership survives q0 and an empty/off-screen traffic frame. }
  Result:=(Scene=FScene)and ResourcesReady;
end;

function TVehicleTraffic.Diagnostics:TJSONObject;
var I,Active,Parked:Integer;Rows:TJSONArray;R:TJSONObject;P,D:TVector3;V,W:Single;
begin
  Result:=TJSONObject.Create;Active:=0;Parked:=0;Rows:=TJSONArray.Create;
  for I:=0 to High(FCars)do if FCars[I].Active then begin
    Inc(Active);R:=TJSONObject.Create;R.Add('id',I);R.Add('model',Integer(FCars[I].Placement.ModelId));
    R.Add('color',Integer(FCars[I].Placement.ColorId));
    R.Add('render_visible',FScene.Visible and(FCars[I].Switch.WhichChoice=0));
    R.Add('lane_handle',FCars[I].Handle);
    R.Add('audio_id',Int64(FCars[I].AudioId));
    R.Add('spawn_flow',FCars[I].Flow);R.Add('spawn_focus',FCars[I].SpawnFocus);
    R.Add('flow_way',FCars[I].FlowWay);
    R.Add('flow_focus_x',FCars[I].FlowFocus.X);R.Add('flow_focus_z',FCars[I].FlowFocus.Z);
    R.Add('flow_dir_x',FCars[I].FlowDirection.X);R.Add('flow_dir_z',FCars[I].FlowDirection.Z);
    R.Add('yaw',FCars[I].Placement.Yaw);R.Add('width',FCars[I].Dimensions.X);
    R.Add('length',FCars[I].Dimensions.Z);R.Add('height',FCars[I].Dimensions.Y);
    R.Add('speed',FCars[I].Speed);R.Add('distance',FCars[I].Distance);
    R.Add('path_length',FCars[I].Path[High(FCars[I].Path)].Distance);R.Add('path_points',Length(FCars[I].Path));R.Add('gate',FCars[I].Gate);
    SampleMotorPath(FCars[I].Path,FCars[I].Distance,P,D,V,W);
    R.Add('path_speed',V);R.Add('remaining_m',FCars[I].Path[High(FCars[I].Path)].Distance-FCars[I].Distance);
    R.Add('terminal_wait_s',FCars[I].TerminalWait);
    R.Add('recovering',FLanes.IsRecovering(FCars[I].Handle));
    R.Add('offset',FCars[I].Offset);R.Add('target_offset',FCars[I].TargetOffset);
    R.Add('heading_rejected',Int64(FCars[I].HeadingRejected));R.Add('movement_rejected',Int64(FCars[I].MovementRejected));
    R.Add('traffic_limit',FLanes.TrafficLimit(FCars[I].Handle));R.Add('junction_limit',FLanes.JunctionLimit(FCars[I].Handle));
    if FCars[I].Visual<>nil then R.Add('rig',FCars[I].Visual.Diagnostics);
    R.Add('x',FCars[I].Placement.Position.X);R.Add('y',FCars[I].Placement.Position.Y);R.Add('z',FCars[I].Placement.Position.Z);Rows.Add(R);
  end;
  for I:=0 to High(FParked)do if FParked[I].Active then Inc(Parked);
  Result.Add('enabled',FEnabled);Result.Add('roads',Length(FRoads));Result.Add('active',Active);
  Result.Add('planner_threaded',FPlanner.Threaded);Result.Add('planner_busy',FPlanner.Busy);
  Result.Add('planner_submitted',Int64(FPlanSubmitted));Result.Add('planner_completed',Int64(FPlanCompleted));
  Result.Add('planner_discarded',Int64(FPlanDiscarded));Result.Add('planner_errors',Int64(FPlanErrors));
  Result.Add('planner_work_ms',FPlanMilliseconds);Result.Add('planner_last_error',FPlanError);
  Result.Add('visual_model_choices',MaxTrafficVehicles*VEHICLE_MODEL_COUNT);
  Result.Add('scene_visible',FScene.Visible);
  Result.Add('scene_resource_revision',Int64(FScene.InternalResourceRevision));
  Result.Add('prediction_seconds',10);Result.Add('recovery_count',FLanes.RecoveryCount);
  Result.Add('focus_count',Length(FFoci));Result.Add('spawn_near',TrafficSpawnNear);
  Result.Add('spawn_far',TrafficSpawnFar);Result.Add('retire_far',TrafficRetireFar);
  Result.Add('parked_contacts',Parked);Result.Add('spawned',Int64(FSpawned));Result.Add('removed',Int64(FRemoved));Result.Add('vehicles',Rows);
end;
function TVehicleTraffic.ProbeSpawn:Boolean;
begin RefreshRoads;Result:=Spawn(True) end;
end.

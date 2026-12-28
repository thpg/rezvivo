program PeopleEventTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,CastleTransform,CastleViewport,CastleCameras,
  GamePhysicsCommon,GamePhysicalAgent,GamePath,GameRiderTraffic,GameAgentControllers,
  GamePedestrianTraffic,GameCinematicCamera,GameCameraEncounters;
type TProbe=class
  Missing,Wall,Drop,Blocked,ShoulderWall:Boolean;
  function Ground(X,Z,ReferenceY:Single;out Y:Single):Boolean;
  function Body(const P,D,H:TVector3;var Q:TVector3):Boolean;
  function ClearPath(const P,Q:TVector3):Boolean;
end;
function TProbe.Ground(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin Y:=0;if Drop and(X< -1)then Y:=-2;Result:=not Missing end;
function TProbe.Body(const P,D,H:TVector3;var Q:TVector3):Boolean;
begin Result:=(Wall and(Q.Z>5)) or (ShoulderWall and (Q.X< -3.75));if Result then Q:=P end;
function TProbe.ClearPath(const P,Q:TVector3):Boolean;
begin Result:=not Blocked end;
procedure Check(V:Boolean;const Msg:string);
begin if not V then raise Exception.Create(Msg) end;

procedure Shoulder;
var S:TPhysicsState;G:TProbe;Ready,Safe:Boolean;
begin
  S:=TPhysicsState.Create;G:=TProbe.Create;
  try
    S.Walking:=True;S.ForwardDir:=Vector3(0,0,1);
    S.GroundQuery:=@G.Ground;S.PositionConstraint:=@G.Body;
    Safe:=ProbePedestrianShoulder(S,TVector3.Zero,Vector3(0,0,1),2,Ready);
    Check(Safe and Ready,'flat shoulder rejected');
    G.Drop:=True;Safe:=ProbePedestrianShoulder(S,TVector3.Zero,Vector3(0,0,1),2,Ready);
    Check(not Safe,'cliff accepted');G.Drop:=False;
    G.Wall:=True;Safe:=ProbePedestrianShoulder(S,TVector3.Zero,Vector3(0,0,1),2,Ready);
    Check(not Safe,'wall ahead on shoulder accepted');G.Wall:=False;
    G.Missing:=True;Safe:=ProbePedestrianShoulder(S,TVector3.Zero,Vector3(0,0,1),2,Ready);
    Check(not Ready,'pending GPU terrain mistaken for validated ground');
    Check(PedestrianConflict(TVector3.Zero,Vector3(0,0,1),1.4,
      Vector3(0.5,0,28),Vector3(0,0,-1),7),'oncoming not predicted');
    Check(PedestrianConflict(TVector3.Zero,Vector3(0,0,1),1.4,
      Vector3(0.5,0,-16),Vector3(0,0,1),7),'overtaking not predicted');
    Check(not PedestrianConflict(TVector3.Zero,Vector3(0,0,1),1.4,
      Vector3(0.5,0,8),Vector3(0,0,1),7),'departing cyclist triggers yielding');
    Check(not PedestrianConflict(TVector3.Zero,Vector3(0,0,1),1.4,
      Vector3(3,0,28),Vector3(0,0,-1),7),'separate clear lane triggers yielding');
    Check(not PedestrianConflict(TVector3.Zero,Vector3(0,0,1),1.4,
      Vector3(0,4,28),Vector3(0,0,-1),7),'overpass triggers yielding');
    Writeln('PASS shoulder: flat, cliff, wall ahead, pending terrain; encounter prediction');
  finally G.Free;S.Free end;
end;

procedure Passing(Width:Single;FPS:Integer;Opposing,CanYield:Boolean);
var A,B:TPhysicalAgent;M:TLaneManager;G:TProbe;C:TPowerController;
  P:TPathPosition;I:Integer;Dt,Hold,Extra,MaxOffset,MinGap,SignB:Single;Edge:TVector3;
  Passed:Boolean;
  procedure Init(Agent:TPhysicalAgent;Reverse:Boolean;Z:Single;Foot:Boolean);
  begin
    if Reverse then Agent.Path.LoadFromMemory([Vector3(0,0,300),Vector3(0,0,-300)],[Width,Width])
    else Agent.Path.LoadFromMemory([Vector3(0,0,-300),Vector3(0,0,300)],[Width,Width]);
    Agent.Path.CarrotWobbleEnabled:=False;Agent.Actor.Transform:=TCastleTransform.Create(nil);
    Agent.State.GroundQuery:=@G.Ground;Agent.State.PhysicsLOD:=plMinimal;
    Agent.State.Walking:=Foot;Agent.State.TravelTargetSpeed:=1.4;
    Agent.RecreatePhysics(pmKinematicCurrent);Agent.InitializeAtStart;
    P.Segment:=0;if Reverse then P.T:=(300-Z)/600 else P.T:=(300+Z)/600;
    Agent.TeleportToPath(P);PlaceTrafficAgent(M,Agent);
    C:=TPowerController.Create;C.SetDesiredPower(230*Ord(not Foot));C.SetAutoMove(True);
    Agent.SetController(C);
  end;
begin
  M:=TLaneManager.Create;G:=TProbe.Create;A:=TPhysicalAgent.Create(nil);B:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(Width,1200);Dt:=1/FPS;Hold:=0;MaxOffset:=0;MinGap:=100;Passed:=False;
    Init(A,False,0,True);SignB:=1;if Opposing then SignB:=-1;
    Init(B,Opposing,-SignB*30,False);A.State.CurrentSpeed:=1.4;B.State.CurrentSpeed:=7;
    for I:=1 to FPS*40 do begin
      Hold:=Max(0,Hold-Dt);Edge:=Vector3(-PedestrianEdge(Width),0,A.State.WorldPosition.Z);
      if PedestrianConflict(Edge,Vector3(0,0,1),A.State.CurrentSpeed,
        B.State.WorldPosition,B.State.ForwardDir,B.State.CurrentSpeed)then Hold:=1.8;
      Extra:=0;if CanYield and(Hold>0)then Extra:=PedestrianShoulderExtra;
      M.SetPedestrianLine(M.FindRider(A),PedestrianEdge(Width)+Extra);
      UpdateRiderTraffic(M,Dt);A.UpdateOffline(Dt,Min(Dt,1/60),5);B.UpdateOffline(Dt,Min(Dt,1/60),5);
      MaxOffset:=Max(MaxOffset,-A.State.WorldPosition.X);
      MinGap:=Min(MinGap,(A.State.WorldPosition-B.State.WorldPosition).Length);
      Check(A.State.LaneOffset>Width*0.5-0.5,'pedestrian lane returned to centre');
      if SignB*(B.State.WorldPosition.Z-A.State.WorldPosition.Z)>10 then begin Passed:=True;Break end;
    end;
    if not Passed then Writeln('STALLED ',A.State.WorldPosition.ToString,' ',B.State.WorldPosition.ToString);
    Check(Passed,'pedestrian/cyclist deadlock');Check(MinGap>0.8,'bodies crossed');
    if CanYield and not Opposing then Check(MaxOffset>Width*0.5+0.35,'did not step onto shoulder');
    Writeln('PASS road=',Width:0:1,' fps=',FPS,' opposing=',Opposing,' shoulder=',CanYield,
      ' clearance=',MinGap:0:2,' offset=',MaxOffset:0:2);
  finally A.Actor.Transform.Free;B.Actor.Transform.Free;A.Free;B.Free;G.Free;M.Free end;
end;

{ An approaching cyclist may be too late to make an already stopped
  walker yield. Exercise the normal pedestrian steering up to a route end
  even when no cyclists are nearby yet. }
procedure RoadsideFinish(FPS:Integer;Speed:Single;Verge:Boolean);
const Width=7.5;
var A:TPhysicalAgent;M:TLaneManager;G:TProbe;C:TPowerController;P:TPathPosition;
    I,H:Integer;Dt,Left,Target,Offset:Single;Safe,Ready:Boolean;
begin
  M:=TLaneManager.Create;G:=TProbe.Create;A:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(Width,1200);Dt:=1/FPS;
    A.Path.LoadFromMemory([Vector3(0,0,-300),Vector3(0,0,300)],[Width,Width]);
    A.Path.CarrotWobbleEnabled:=False;A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@G.Ground;A.State.PhysicsLOD:=plReduced;
    A.State.Walking:=True;A.RecreatePhysics(pmKinematicCurrent);A.InitializeAtStart;
    P.Segment:=0;P.T:=0.5;A.TeleportToPath(P);PlaceTrafficAgent(M,A);
    C:=TPowerController.Create;C.SetDesiredPower(0);C.SetAutoMove(True);A.SetController(C);
    H:=M.FindRider(A);A.State.CurrentSpeed:=Speed;A.State.CumulativeDistance:=0;
    G.ShoulderWall:=not Verge;A.State.PositionConstraint:=@G.Body;
    for I:=1 to FPS*32 do begin
      Left:=36-A.State.CumulativeDistance;
      Target:=PedestrianEdge(Width);
      if PedestrianApproachingEnd(Left,Speed) then begin
        Safe:=ProbePedestrianShoulder(A.State,Vector3(0,0,A.State.WorldPosition.Z),
          Vector3(0,0,1),Width,Ready);
        if Safe and Ready then Target:=Target+PedestrianShoulderExtra;
      end;
      M.SetPedestrianLine(H,Target);
      if Left<PedestrianStopBeforeEnd then A.State.TravelTargetSpeed:=0
      else A.State.TravelTargetSpeed:=Speed;
      UpdateRiderTraffic(M,Dt);A.UpdateOffline(Dt,Min(Dt,1/60),5);
    end;
    Offset:=-A.State.WorldPosition.X;
    Writeln('Roadside finish fps=',FPS,' speed=',Speed:0:1,' verge=',Verge,
      ' offset=',Offset:0:3,' remaining=',Left:0:2);
    Check((A.State.CurrentSpeed<0.05) and (Left<=PedestrianStopBeforeEnd),
      'pedestrian did not finish the walk');
    if Verge then Check(Offset>Width*0.5+0.55,'walker stopped in the riding line')
    else Check(Offset<Width*0.5,'walker bypassed shoulder safety check');
  finally A.Actor.Transform.Free;A.Free;G.Free;M.Free end;
end;

procedure CameraEvents;
var V:TCastleViewport;T:TCastleTransform;Cam:TCinematicCamera;G:TProbe;
  I,Shots:Integer;P,D,U,R,Right,Up,Delta:TVector3;Saved:TCameraReplayState;Serial:Cardinal;Seen:Boolean;
  procedure Reset;
  var J:Integer;
  begin
    Cam.Enabled:=False;Cam.Setup(V,T,nil);Cam.GroundQuery:=@G.Ground;Cam.ClearPathQuery:=@G.ClearPath;
    Cam.RiderShotsEnabled:=True;Cam.AutoSwitch:=True;Cam.TargetSpeed:=7;Cam.Enabled:=True;
    T.Translation:=TVector3.Zero;T.Direction:=Vector3(0,0,1);Cam.ClearNearby;
    for J:=1 to 65 do Cam.Update(1/60);
  end;
  procedure InFrame(const Position:TVector3);
  var K:Integer;Depth:Single;
  begin
    V.Camera.GetView(P,D,U);Right:=TVector3.CrossProduct(D,U).Normalize;
    Up:=TVector3.CrossProduct(Right,D).Normalize;
    for K:=0 to 1 do begin
      Delta:=Position+Vector3(0,K*1.9,0)-P;Depth:=TVector3.DotProduct(Delta,D);
      Check(Depth>0,'participant behind lens');
      Check(Abs(TVector3.DotProduct(Delta,Right))<Depth*Tan(V.Camera.Perspective.FieldOfView*0.5),
        'participant outside horizontal frame');
      Check(Abs(TVector3.DotProduct(Delta,Up))<Depth*Tan(V.Camera.Perspective.FieldOfView*0.5),
        'participant outside vertical frame');
    end;
  end;
begin
  V:=TCastleViewport.Create(nil);T:=TCastleTransform.Create(nil);Cam:=TCinematicCamera.Create;G:=TProbe.Create;
  try
    if V.Camera=nil then begin V.Camera:=TCastleCamera.Create(V);V.Items.Add(V.Camera)end;
    Reset;Serial:=Cam.ShotSerial;R:=Vector3(1,0,0.2);
    for I:=1 to 180 do begin
      T.Translation:=Vector3(0,0,I*7/60);R:=T.Translation+Vector3(1,0,0.2);
      Cam.ClearNearby;Cam.AddNearbyRider(-1,R,Vector3(0,0,1),7,0);
      Cam.OfferInteraction(1,-1,0);Cam.Update(1/60);
      Check(Cam.Mode=cmInteraction,'support event not framed');
      Check(Cam.EncounterKind=ceSupport,'support event kind');InFrame(R);InFrame(T.Translation);
      Check(Cam.ShotSerial=Serial+1,'same contact causes repeated cuts');
    end;
    Saved:=Cam.CaptureReplay;Cam.Update(1/60);V.Camera.GetView(R,D,U);
    Cam.RestoreReplay(Saved);Cam.Update(1/60);V.Camera.GetView(P,D,U);
    Check((R-P).Length<0.0001,'pair camera replay diverges');
    for I:=1 to 90 do begin Cam.ClearNearby;Cam.AddNearbyRider(-1,T.Translation+Vector3(1,0,0.2),Vector3(0,0,1),7,0);Cam.Update(1/60)end;
    Check(Cam.Mode=cmMoto,'ended contact did not return to player');
    Reset;Cam.AutoSwitch:=False;Cam.AddNearbyRider(-1,Vector3(1,0,0.2),Vector3(0,0,1),7,0);
    Cam.OfferInteraction(2,-1,0);Cam.Update(1/60);Check(Cam.Mode=cmMoto,'manual camera stolen');
    Reset;G.Blocked:=True;
    for I:=1 to 150 do begin
      Cam.ClearNearby;Cam.AddNearbyRider(-1,Vector3(1,0,0.2),Vector3(0,0,1),7,0);
      Cam.OfferInteraction(3,-1,0);Cam.Update(1/60);
      Check(Cam.Mode<>cmInteraction,'occluded pair accepted');
    end;G.Blocked:=False;
    Reset;for I:=1 to 250 do Cam.Update(1/60);Seen:=False;Shots:=0;
    for I:=1 to 180 do begin
      T.Translation:=Vector3(0,0,I*7/60);R:=Vector3(6,0,18-I*1.4/60);
      Cam.ClearNearby;Cam.AddNearbyRider(-100001,R,Vector3(0,0,-1),1.4,0,True);
      Serial:=Cam.ShotSerial;Cam.Update(1/60);
      if Cam.Mode=cmInteraction then begin
        Seen:=True;if Cam.ShotSerial<>Serial then Inc(Shots);
        Check(Cam.EncounterKind=cePedestrian,'pedestrian event kind');InFrame(R);InFrame(T.Translation);
      end;
    end;
    Check(Seen and(Shots=1),'no unique pedestrian encounter');
    Writeln('PASS camera: both participants, one cut, replay, release, manual override, occlusion, pedestrian');
  finally G.Free;Cam.Free;T.Free;V.Free end;
end;
begin
  Shoulder;
  RoadsideFinish(30,1.4,True);RoadsideFinish(60,3.2,True);
  RoadsideFinish(144,1.4,True);RoadsideFinish(60,1.4,False);
  Passing(2,30,False,True);Passing(2,60,False,True);Passing(2,144,False,True);
  Passing(2,60,True,False);Passing(3.5,60,False,False);Passing(6,60,True,True);
  CameraEvents;Writeln('PEOPLE_EVENTS_OK');
end.

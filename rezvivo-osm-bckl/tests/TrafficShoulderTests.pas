program TrafficShoulderTests;
{$mode objfpc}{$H+}
uses SysUtils,Windows,Math,CastleVectors,CastleTransform,GamePath,GameAgentControllers,GameTrafficCollision,GamePhysicsCommon,GamePhysicalAgent,GameRiderTraffic;
type TSurface=class
 Mode,GroundCalls,WallCalls:Integer;Half:TVector3;OriginX:Single;
 function Ground(X,Z,R:Single;out Y:Single):Boolean;
 function Wall(const From,Dir,HalfSize:TVector3;var Target:TVector3):Boolean;
end;
function TSurface.Ground(X,Z,R:Single;out Y:Single):Boolean;
begin Inc(GroundCalls);Y:=0;X:=X-OriginX;Result:=Abs(X)<8;
 if Mode=5 then Result:=Abs(X)<20;
 if Mode=8 then Result:=True;
 if Mode=9 then Result:=(Abs(X)<1.9) or (Abs(X)>5.5) or (Z<10) or (Z>17);
 if Mode=7 then Result:=X>=-3.25;
 if Mode=1 then Result:=Abs(X)<1.01;
 if Mode=4 then Result:=Abs(X)<1.5; { water/unknown shoulder denied by semantic provider }
 if Mode=3 then Y:=Abs(X)*2; { physically steep side slope }
end;
function TSurface.Wall(const From,Dir,HalfSize:TVector3;var Target:TVector3):Boolean;
begin Inc(WallCalls);if(HalfSize-Half).Length>0.00001 then raise Exception.Create('wrong CollisionHalfSize vector');
 Result:=((Mode=2)and(Abs(Target.X)>1)) or ((Mode=6)and(Target.X-OriginX>0.20));if Result then Target:=From;
end;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S)end;
procedure Run(Mode:Integer;Free:Boolean=False);
var M:TLaneManager;A:TPhysicalAgent;B:TObject;Surface:TSurface;H,C,I,Before:Integer;R,Saved:TLaneReplayState;
begin M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);B:=TObject.Create;Surface:=TSurface.Create;
 try Surface.Mode:=Mode;M.SetRoad(2,1000);
 A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[2,2,2]);
 A.State.WorldPosition:=Vector3(0,0,0);A.State.ForwardDir:=Vector3(0,0,1);A.State.CurrentSpeed:=3;
 A.State.AutoMove:=True;A.State.FreeTravel:=Free;A.State.AppliedPowerWatts:=200;
 Surface.Half:=A.State.CollisionHalfSize;A.State.GroundQuery:=@Surface.Ground;A.State.TraversableGroundQuery:=@Surface.Ground;
 A.State.PositionConstraint:=@Surface.Wall;
 H:=RegisterTrafficAgent(M,A);C:=M.RegisterRider(B);M.SetParticipantShape(C,tpkParkedVehicle,2.2,0.85,1.5);
 M.SetRiderPose(C,Vector3(0,0,12),Vector3(1,0,0),2,0,0);
 UpdateRiderTraffic(M,0.1);R:=M.CaptureReplay;
 if(Mode=0)and not Free then begin
  Check(R[H].BypassActive,'dry reachable shoulder not selected');
  Check(Abs(R[H].BypassOffset)>1,'shoulder was clamped to road width');
  Saved:=R;Before:=Surface.GroundCalls;A.State.ObstacleWaitSeconds:=1.3;
  UpdateRiderTraffic(M,Single(0.01));R:=M.CaptureReplay;
  Check(Surface.GroundCalls=Before,'pending retry unexpectedly ran terrain planner');
  Check(R[H].BypassActive and A.State.TrafficSteeringActive,'pending retry erased active checked bypass');
  Check(R[H].BypassPath.Count=Saved[H].BypassPath.Count,'pending retry replaced checked path');
  for I:=0 to R[H].BypassPath.Count-1 do
   Check((R[H].BypassPath.Points[I].Position-Saved[H].BypassPath.Points[I].Position).Length<0.000001,'pending retry changed checked path vertices');
  Check(R[H].Intent.Count>2,'pending retry published centreline instead of checked corridor');
  A.State.ObstacleWaitSeconds:=0;
  Writeln('PASS actual UpdateRiderTraffic pending retry persists wait=1.3 dt=.01');

  for I:=1 to 40 do UpdateRiderTraffic(M,0.1);
  Check(Abs(M.GetSmoothOffset(H,2))>1,'external meter offset remapped to virtual road slot');
  M.UnregisterRider(C);
  UpdateRiderTraffic(M,1/60);
  Check(not A.State.TrafficSteeringActive,'departed obstacle kept the old speed cap until the end of the detour');
  Check((Abs(A.State.LaneOffset)<0.02) and (A.State.TrafficSpeedLimit>10),
    'return to free lane retained a phantom steering target or brake');
 end else Check(not R[H].BypassActive,'unsafe or manual/free shoulder selected');
 if not Free then Check(Surface.GroundCalls>0,'candidate terrain was not checked');
 Before:=Surface.GroundCalls;for I:=1 to 10 do UpdateRiderTraffic(M,0.001);
 Check(Surface.GroundCalls=Before,'shoulder terrain queried every frame');
 Writeln('PASS shoulder mode=',Mode,' free=',Free,' groundcalls=',Surface.GroundCalls,' bodyqueries=',Surface.WallCalls);
 finally M.Free;A.Free;B.Free;Surface.Free end;
end;
procedure PlaceRoadsideAgent(M:TLaneManager;S:TSurface;Agent:TPhysicalAgent;
Offset,Station,Speed:Single;Walking:Boolean;W:Single=7.5);
var Pos:TPathPosition;Control:TPowerController;Handle:Integer;
begin
  Agent.Path.LoadFromMemory([Vector3(0,0,-200),Vector3(0,0,500),Vector3(0,0,1000)],[W,W,W]);
  Agent.Path.CarrotWobbleEnabled:=False;Agent.Actor.Transform:=TCastleTransform.Create(nil);
  Agent.State.Walking:=Walking;Agent.State.WheelContactAtOrigin:=Walking;
  Agent.State.GroundQuery:=@S.Ground;Agent.State.TraversableGroundQuery:=@S.Ground;
  Agent.State.PositionConstraint:=@S.Wall;Agent.State.PhysicsLOD:=plFull;
  Agent.RecreatePhysics(pmKinematicCurrent);Agent.InitializeAtStart;
  Pos.Segment:=0;Pos.T:=(200+Station)/700;Agent.TeleportToPath(Pos);
  Agent.State.WorldPosition:=Vector3(-Offset,0,Station);
  Agent.State.PrevWorldPosition:=Agent.State.WorldPosition;
  Agent.State.AutoMove:=not Walking;Agent.State.LaneOffset:=Offset;
  Agent.Actor.Transform.Translation:=Agent.State.WorldPosition;
  Agent.Physics.UpdateVisualGroundPlacement(0);
  Handle:=RegisterTrafficAgent(M,Agent);
  if Walking then M.SetPedestrianLine(Handle,Offset)
  else begin
    Control:=TPowerController.Create;Control.SetDesiredPower(200);
    Control.SetAutoMove(True);Agent.SetController(Control);
    Agent.State.CurrentSpeed:=Speed;Agent.State.AppliedPowerWatts:=200;
    M.SetCompanyLine(Handle,True,Offset);
  end;
end;

{ A companion on the left and a stationary person near the right curb.
  An unnecessary shoulder escape or a short steering target here used to
  stop the bicycle, even with no predicted contact on the selected line. }
procedure RoadsidePair(Fps:Integer;Side,Gap,Speed:Single);
const W=7.5;
var M:TLaneManager;A,B,Ped:TPhysicalAgent;S:TSurface;I,H:Integer;Dt:Single;
  DX,DZ,Direct,Reverse:Double;
begin
  RandSeed:=1729;M:=TLaneManager.Create;S:=TSurface.Create;Dt:=1/Fps;
  A:=TPhysicalAgent.Create(nil);B:=TPhysicalAgent.Create(nil);Ped:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(W,1000);PlaceRoadsideAgent(M,S,A,Side,0,Speed,False);S.Half:=A.State.CollisionHalfSize;
    PlaceRoadsideAgent(M,S,Ped,3.3,Gap,0,True);
    PlaceRoadsideAgent(M,S,B,Side-1.6,0.3,Speed,False);H:=M.FindRider(A);
    for I:=1 to 7*Fps do begin
      UpdateRiderTraffic(M,Dt);
      Check(not A.State.TrafficSteeringActive,'clear road sent the rider onto the verge or into opposing traffic');
      A.UpdateOffline(Dt,Min(Dt,1/60),4);B.UpdateOffline(Dt,Min(Dt,1/60),4);
      Check(A.State.CurrentSpeed>Speed*0.8,'passing a roadside pedestrian abruptly stopped a powered rider');
      Check((A.State.WorldPosition.X<0) and (A.State.WorldPosition.X> -3.30),'left the directed lane');
      DX:=A.State.WorldPosition.X-B.State.WorldPosition.X;DZ:=A.State.WorldPosition.Z-B.State.WorldPosition.Z;
      TrafficPairClearance(DX,DZ,A.State.CurrentYawRad,B.State.CurrentYawRad,Direct,Reverse);
      Check(Min(Direct,Reverse)>=-0.0001,'overlapped the companion');
      if A.State.CumulativeDistance>Gap+6 then Break;
    end;
    Check(A.State.CumulativeDistance>Gap+6,'did not pass the spectator');
    Check(not M.IsRecovering(H),'clear pass required jam recovery');
    Writeln('PASS roadside pair fps=',Fps,' initial speed=',Speed:0:2);
  finally
    A.Actor.Transform.Free;B.Actor.Transform.Free;Ped.Actor.Transform.Free;
    M.Free;A.Free;B.Free;Ped.Free;S.Free;
  end;
end;

{ A retry after a real stop must not turn a queue behind the user
  into the obstacle ahead. Measured positions in the local road frame. }
procedure RearQueueOnClimb;
var M:TLaneManager;Tags:array[0..2] of TObject;H:array[0..2] of Integer;
    I:Integer;RightOnly:Boolean;Horizon:Single;R:TLaneReplayState;
begin
  M:=TLaneManager.Create;M.SetRoad(8,1000);
  for I:=0 to High(Tags) do begin Tags[I]:=TObject.Create;H[I]:=M.RegisterRider(Tags[I]) end;
  try
    M.SetParticipantShape(H[1],tpkPedestrian,0.35,0.30,1.8);
    M.SetRiderPose(H[0],Vector3(0,0,3.01),Vector3(1,0,0),7.5,3.01,0);
    M.SetRiderPose(H[1],Vector3(2.49,0.20,3.39),Vector3(-1,0,0),7.5,-3.39,0);
    M.SetRiderPose(H[2],Vector3(-2.50,-0.20,2.94),Vector3(1,0,0),7.5,2.94,0);
    Check(M.BypassProbe(H[0],1,Horizon,RightOnly,True),'lost obstacle ahead');
    R:=M.CaptureReplay;
    Check((R[H[0]].BypassBlocker=H[1]) and RightOnly,'planned to overtake a rider behind us');
    M.UnregisterRider(H[1]);
    Check(not M.BypassProbe(H[0],1,Horizon,RightOnly,True),'a stopped follower blocked a free road');
    Check(M.TrafficLimit(H[0])>90,'rear queue kept braking on a free road');
  finally
    M.Free;for I:=0 to High(Tags) do Tags[I].Free;
  end;
end;

{ A rider starting beside the curb must let the bicycle already
  overtaking on the left pass, then move off without a fixed pause. }
{ Four-metre exit with a stationary pedestrian and a faster companion.
  Keep both bodies and the full pedestrian footprint in the test. }
procedure NarrowPair(Fps:Integer;Gap,Side,Companion,CompanionSpeed:Single);
const W=4.0;Speed=7.64;
var M:TLaneManager;A,B,Ped:TPhysicalAgent;S:TSurface;I,H,detour:Integer;Dt,MinSpeed,MinSpace:Single;
  DX,DZ,Direct,Reverse,Space:Double;
begin
  RandSeed:=1729;M:=TLaneManager.Create;S:=TSurface.Create;Dt:=1/Fps;
  A:=TPhysicalAgent.Create(nil);B:=TPhysicalAgent.Create(nil);Ped:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(W,1000);PlaceRoadsideAgent(M,S,A,1.59,0,Speed,False,W);S.Half:=A.State.CollisionHalfSize;
    PlaceRoadsideAgent(M,S,Ped,Side,Gap,0,True,W);
    PlaceRoadsideAgent(M,S,B,Companion,-2.8,CompanionSpeed,False,W);H:=M.FindRider(A);
    MinSpeed:=Speed;MinSpace:=20;detour:=0;
    for I:=1 to 7*Fps do begin
      UpdateRiderTraffic(M,Dt);
      if A.State.TrafficSteeringActive then Inc(detour);
      A.UpdateOffline(Dt,Min(Dt,1/60),4);B.UpdateOffline(Dt,Min(Dt,1/60),4);
      MinSpeed:=Min(MinSpeed,A.State.CurrentSpeed);
      DX:=A.State.WorldPosition.X-B.State.WorldPosition.X;DZ:=A.State.WorldPosition.Z-B.State.WorldPosition.Z;
      TrafficPairClearance(DX,DZ,A.State.CurrentYawRad,B.State.CurrentYawRad,Direct,Reverse);
      Check(Min(Direct,Reverse)>=-0.0001,'overlapped the companion');
      Space:=TrafficBoxClearance(A.State.WorldPosition.X-Ped.State.WorldPosition.X,
        A.State.WorldPosition.Z-Ped.State.WorldPosition.Z,
        ArcTan2(A.State.ForwardDir.Z,A.State.ForwardDir.X),Pi*0.5,
        S.Half.Z,S.Half.X,0.35,0.30);
      MinSpace:=Min(MinSpace,Space);
      if A.State.CumulativeDistance>Gap+6 then Break;
    end;
    Writeln('narrow fps=',Fps,' gap=',Gap:0:1,' right=',Side:0:2,' peer=',Companion:0:1,' v=',CompanionSpeed:0:1,' detour=',detour,' min speed=',MinSpeed:0:2,' d=',A.State.CumulativeDistance:0:1,' pass=',MinSpace:0:2);
    Check(detour=0,'a person on a narrow slip road triggered the stopped-bike pivot');
    Check(MinSpeed>1,'moving pair stopped instead of steering past a spectator');
    Check(MinSpace>=-0.001,'bicycle intersected a pedestrian on a ramp');
    Check(A.State.CumulativeDistance>Gap+6,'rider did not clear the pedestrian');
    Check(not M.IsRecovering(H),'clear pass required jam recovery');
  finally
    A.Actor.Transform.Free;B.Actor.Transform.Free;Ped.Actor.Transform.Free;
    M.Free;A.Free;B.Free;Ped.Free;S.Free;
  end;
end;
procedure WaitingRider(Fps:Integer;Gap:Single);
var M:TLaneManager;A,B,Ped:TPhysicalAgent;S:TSurface;
    I,H:Integer;Dt,MinSpeed,MinGap,Deflect,ReleaseDelay:Single;D:TVector3;
    Direct,Reverse:Double;
begin
  RandSeed:=1729;M:=TLaneManager.Create;S:=TSurface.Create;Dt:=1/Fps;
  A:=TPhysicalAgent.Create(nil);B:=TPhysicalAgent.Create(nil);Ped:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(8,1000);PlaceRoadsideAgent(M,S,A,1.38,-Gap,2.43,False);S.Half:=A.State.CollisionHalfSize;
    PlaceRoadsideAgent(M,S,Ped,3.39,2.50,0,True);
    PlaceRoadsideAgent(M,S,B,2.91,0,0,False);
    H:=M.FindRider(A);B.State.ObstacleWaitSeconds:=0.6;
    M.SetCompanyLine(H,True,1.69);
    MinSpeed:=100;MinGap:=100;Deflect:=0;ReleaseDelay:=0;
    for I:=1 to 9*Fps do begin
      UpdateRiderTraffic(M,Dt);
      A.UpdateOffline(Dt,Min(Dt,1/60),4);B.UpdateOffline(Dt,Min(Dt,1/60),4);
      D:=A.State.WorldPosition-B.State.WorldPosition;
      TrafficPairClearance(D.X,D.Z,A.State.CurrentYawRad,B.State.CurrentYawRad,Direct,Reverse);
      MinGap:=Min(MinGap,Min(Direct,Reverse));
      MinSpeed:=Min(MinSpeed,A.State.CurrentSpeed);
      if A.State.WorldPosition.Z<B.State.WorldPosition.Z+2 then Deflect:=Max(Deflect,2.91+B.State.WorldPosition.X);
      if (D.Z>2.5) and (B.State.CurrentSpeed<0.15) then ReleaseDelay:=ReleaseDelay+Dt;
      if B.State.WorldPosition.Z>10 then Break;
    end;
    Check((MinSpeed>2.4) and (MinGap>0.1) and (Deflect<0.15),
      'a stopped bicycle steered into an overtaking rider');
    Check((B.State.WorldPosition.Z>=10) and (ReleaseDelay<1.3) and (M.RecoveryCount=0),
      'waited too long after the overtaking rider cleared the lane');
    Writeln('PASS leaving stop ',Fps,' delay=',ReleaseDelay:0:2,' gap=',Gap:0:2,' min=',MinSpeed:0:2,' clear=',MinGap:0:4,' deflect=',Deflect:0:2,' elapsed=',I*Dt:0:2,
        ' dist=',B.State.WorldPosition.Z:0:2,' recovery=',M.RecoveryCount);
  finally
    A.Actor.Transform.Free;B.Actor.Transform.Free;Ped.Actor.Transform.Free;
    M.Free;A.Free;B.Free;Ped.Free;S.Free;
  end;
end;

{ A slow rider caught between two passing bicycles and three spectators
  at the right edge. The former escape pointed across both lanes. }
procedure CrowdBypass(Fps:Integer);
var M:TLaneManager;A,B,C:TPhysicalAgent;Ped:array[0..2] of TPhysicalAgent;S:TSurface;
    I,H,J:Integer;Dt,MinSide,MaxSide,Wait:Single;D:TVector3;
begin
  RandSeed:=1729;M:=TLaneManager.Create;S:=TSurface.Create;Dt:=1/Fps;
  A:=TPhysicalAgent.Create(nil);B:=TPhysicalAgent.Create(nil);C:=TPhysicalAgent.Create(nil);
  for J:=0 to 2 do Ped[J]:=TPhysicalAgent.Create(nil);
  try
    M.SetRoad(8,1000);PlaceRoadsideAgent(M,S,A,3.13,0,0,False);S.Half:=A.State.CollisionHalfSize;
    for J:=0 to 2 do PlaceRoadsideAgent(M,S,Ped[J],3.39,2.50+J*2.50,0,True);
    PlaceRoadsideAgent(M,S,B,1.86,3.91,2.56,False);
    PlaceRoadsideAgent(M,S,C,0.42,4.93,3.54,False);
    H:=M.FindRider(A);A.State.ObstacleWaitSeconds:=0.6;
    MinSide:=100;MaxSide:=-100;Wait:=0;
    for I:=1 to 15*Fps do begin
      UpdateRiderTraffic(M,Dt);
      A.UpdateOffline(Dt,Min(Dt,1/60),4);B.UpdateOffline(Dt,Min(Dt,1/60),4);C.UpdateOffline(Dt,Min(Dt,1/60),4);
      MinSide:=Min(MinSide,-A.State.WorldPosition.X);MaxSide:=Max(MaxSide,-A.State.WorldPosition.X);
      if A.State.CurrentSpeed<0.1 then Wait:=Wait+Dt;
      for J:=0 to 2 do begin
        D:=A.State.WorldPosition-Ped[J].State.WorldPosition;
        Check(TrafficBoxClearance(D.X,D.Z,A.State.CurrentYawRad,Pi/2,1.1,0.45,0.35,0.30)>=-0.0002,
          'cut through the waiting group');
      end;
      if A.State.WorldPosition.Z>18 then Break;
    end;
    Check((MinSide>=0.45) and (MaxSide<=3.35),'left the directed lane to bypass curbside spectators');
    Check((Wait<1.5) and (A.State.WorldPosition.Z>=18) and (I*Dt<9),
      'waited on the old detour after the adjacent riders pulled ahead');
    Check((M.RecoveryCount=0) and not A.State.TrafficSteeringActive,'short escape never released steering');
    Writeln('PASS crowd ',Fps,' min=',MinSide:0:2,' max=',MaxSide:0:2,' elapsed=',I*Dt:0:2,' wait=',Wait:0:2,
        ' dist=',A.State.WorldPosition.Z:0:2,' recovery=',M.RecoveryCount);
  finally
    A.Actor.Transform.Free;B.Actor.Transform.Free;C.Actor.Transform.Free;
    for J:=0 to 2 do begin Ped[J].Actor.Transform.Free;Ped[J].Free end;
    M.Free;A.Free;B.Free;C.Free;S.Free;
  end;
end;

procedure PhysicsPass(Distance:Single;RoadWidth:Single=2;Mode:Integer=0;Motor:Boolean=False;LongBus:Boolean=False);
const DT=1/60;
var M:TLaneManager;A:TPhysicalAgent;B:TObject;Surface:TSurface;H,C,I:Integer;Controller:TPowerController;
 D,CarP,CarMove,CarAllowed:TVector3;CarIntent:TTrafficIntent;J:Integer;CarSpeed:Single;SawReservation:Boolean;
 Clearance,MinClear,MaxOffset,MaxValidated,HalfX,ColdMs,WorstMs,TickMs,HotTotal:Double;HotCount:Integer;
 Q0,Q1,Freq:Int64;BeforeQueries,Seconds,StoredPoints:Integer;CarHalfLength,CarHalfWidth,DryLimit:Single;Replay:TLaneReplayState;
begin RandSeed:=1729;M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);B:=TObject.Create;Surface:=TSurface.Create;
 try Surface.Mode:=Mode;CarHalfLength:=2.2;CarHalfWidth:=0.85;DryLimit:=8;Seconds:=45;StoredPoints:=0;
 if LongBus then begin Surface.Mode:=5;CarHalfLength:=9;CarHalfWidth:=1.3;DryLimit:=20;Seconds:=90 end;
 M.SetRoad(RoadWidth,1000);
 A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[RoadWidth,RoadWidth,RoadWidth]);
 A.Path.CarrotWobbleEnabled:=False;A.Actor.Transform:=TCastleTransform.Create(nil);A.State.GroundQuery:=@Surface.Ground;
 A.State.TraversableGroundQuery:=@Surface.Ground;A.State.PositionConstraint:=@Surface.Wall;
 A.State.PhysicsLOD:=plFull;A.RecreatePhysics(pmKinematicCurrent);A.InitializeAtStart;
 Surface.Half:=A.State.CollisionHalfSize;Controller:=TPowerController.Create;Controller.SetDesiredPower(220);
 Controller.SetAutoMove(True);A.SetController(Controller);H:=RegisterTrafficAgent(M,A);
 C:=M.RegisterRider(B);if Motor then M.SetParticipantShape(C,tpkVehicle,CarHalfLength,CarHalfWidth,3)else M.SetParticipantShape(C,tpkParkedVehicle,CarHalfLength,CarHalfWidth,3);
 CarP:=Vector3(0,0,Distance);CarSpeed:=0;SawReservation:=False;
 M.SetRiderPose(C,CarP,Vector3(1,0,0),6,0,0);
 MinClear:=1e20;MaxOffset:=0;MaxValidated:=1;WorstMs:=0;ColdMs:=0;HotTotal:=0;HotCount:=0;Windows.QueryPerformanceFrequency(Freq);
 for I:=1 to 60*Seconds do begin
  if Motor then begin
   CarIntent:=Default(TTrafficIntent);CarIntent.Count:=3;CarIntent.Ready:=I>600;
   for J:=0 to 2 do begin CarIntent.Points[J].Distance:=-15+J*45;
    CarIntent.Points[J].Position:=CarP+Vector3(CarIntent.Points[J].Distance,0,0);
    CarIntent.Points[J].RoadCenter:=CarIntent.Points[J].Position;CarIntent.Points[J].RoadHalfWidth:=3;
   end;M.SetTrafficIntent(C,CarIntent);
  end;
  BeforeQueries:=Surface.GroundCalls;Windows.QueryPerformanceCounter(Q0);
  UpdateRiderTraffic(M,DT);Windows.QueryPerformanceCounter(Q1);TickMs:=(Q1-Q0)*1000/Freq;WorstMs:=Max(WorstMs,TickMs);
  if Surface.GroundCalls>BeforeQueries then ColdMs:=Max(ColdMs,TickMs)else begin HotTotal:=HotTotal+TickMs;Inc(HotCount)end;
  MaxValidated:=Max(MaxValidated,Abs(M.PlannedOffset(H)));
  if LongBus and(MaxValidated>8)and(StoredPoints=0)then begin Replay:=M.CaptureReplay;StoredPoints:=Replay[H].BypassPath.Count;Check((StoredPoints>2)and(StoredPoints<=41),'long bypass path exceeded stored intent capacity')end;
  A.UpdateOffline(DT,DT);
  if Motor then begin
   SawReservation:=SawReservation or(M.JunctionLimit(H)<MaxSpeed);
   CarSpeed:=0;if I>600 then CarSpeed:=Min(2,M.TrafficLimit(C));
   CarMove:=Vector3(CarSpeed*DT,0,0);CarAllowed:=M.ConstrainMovement(B,CarP,CarMove,True);
   CarP:=CarP+CarAllowed;M.SetRiderPose(C,CarP,Vector3(1,0,0),6,0,CarAllowed.Length/DT);
  end;
  D:=A.State.WorldPosition-CarP;
  Clearance:=TrafficBoxClearance(D.X,D.Z,ArcTan2(A.State.ForwardDir.Z,A.State.ForwardDir.X),0,1.1,0.45,CarHalfLength,CarHalfWidth);
  MinClear:=Min(MinClear,Clearance);MaxOffset:=Max(MaxOffset,Abs(A.State.WorldPosition.X));
  Check(Clearance>=-0.001,'physical shoulder pass penetrated parked car');
  HalfX:=Surface.Half.X*Abs(A.State.ForwardDir.Z)+Surface.Half.Z*Abs(A.State.ForwardDir.X);
  Check(Abs(A.State.WorldPosition.X)+HalfX<=DryLimit+0.001,'actual body left validated dry support');
  Check(Abs(A.State.WorldPosition.X)<=MaxValidated+0.25,Format('actual motion overshot validated meter corridor x=%.6f bound=%.6f z=%.6f obstacle=%.2f',[A.State.WorldPosition.X,MaxValidated,A.State.WorldPosition.Z,Distance]));
 end;
 Writeln('physics obstacle_distance=',Distance:0:2,' z=',A.State.WorldPosition.Z:0:4,' x=',A.State.WorldPosition.X:0:4,
  ' maxoffset=',MaxOffset:0:4,' clearance=',MinClear:0:5,' speed=',A.State.CurrentSpeed:0:4,
  ' max_plan_ms=',ColdMs:0:5,' max_update_ms=',WorstMs:0:5,' hot_mean_ms=',HotTotal/Max(1,HotCount):0:6,' hot_ticks=',HotCount,' queries=',Surface.GroundCalls);
 if Mode<>0 then begin
  Check(A.State.WorldPosition.Z<Distance,'unsafe ground/wall passed through parked car');
  Check(A.State.CurrentSpeed<0.1,'unsafe ground/wall failed to stop');
  Check(MaxOffset<1,'unsafe ground/wall entered unvalidated shoulder');
  Writeln('PASS real kinematic unsafe STOP mode=',Mode);Exit;
 end;
 Check(A.State.WorldPosition.Z>Distance+15,'physical shoulder pass did not clear nose/tail');
 Check(MaxOffset>1,'physical shoulder pass never selected usable bypass');
 if LongBus then begin Check(MaxOffset>8,'long cross-bus did not force genuinely far bypass');Check(StoredPoints>2,'far bypass was never stored');Writeln('long_bus stored_points=',StoredPoints,' simulated_seconds=',Seconds)end;
 if Motor then begin Writeln('motor x=',CarP.X:0:4,' reservation_seen=',SawReservation);Check(CarP.X>25,'typed moving cross car failed to clear');Check(SawReservation,'typed moving car valid-intent reservation disappeared')end;
 Check(Abs(A.State.WorldPosition.X)+Surface.Half.X<RoadWidth*0.5,'physical shoulder pass did not rejoin usable road');
 Writeln('PASS real kinematic shoulder pass/rejoin distance=',Distance:0:2);
 finally A.Actor.Transform.Free;A.Free;M.Free;B.Free;Surface.Free end;
end;
{ First two-way street after a left turn. A stopped car is in our own
  lane, another may be just in front. We have a dry right verge. An empty
  opposite lane at this instant is not a reservation to ride into traffic. }
procedure QueueBypass(Count:Integer;Limited:Boolean);
const RoadWidth=6.5;Offset=2.58;
var M:TLaneManager;A:TPhysicalAgent;Surface:TSurface;H,C,I:Integer;
    R:TLaneReplayState;Cars:array[1..3]of TObject;
begin
  M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);Surface:=TSurface.Create;
  for I:=1 to 3 do Cars[I]:=nil;
  try
    if Limited then Surface.Mode:=7;
    M.SetRoad(RoadWidth,1000);
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[RoadWidth,RoadWidth,RoadWidth]);
    A.State.WorldPosition:=Vector3(-Offset,0,0);A.State.ForwardDir:=Vector3(0,0,1);
    A.State.CurrentSpeed:=5.8;A.State.AutoMove:=True;A.State.AppliedPowerWatts:=216;
    Surface.Half:=A.State.CollisionHalfSize;A.State.GroundQuery:=@Surface.Ground;
    A.State.TraversableGroundQuery:=@Surface.Ground;A.State.PositionConstraint:=@Surface.Wall;
    H:=RegisterTrafficAgent(M,A);
    for I:=1 to Count do begin
      Cars[I]:=TObject.Create;C:=M.RegisterRider(Cars[I]);
      M.SetParticipantShape(C,tpkVehicle,2.2,0.92,1.7);
      M.SetRiderPose(C,Vector3(-1.6,0,7.75+(I-1)*5),Vector3(0,0,1),RoadWidth,1.6,0);
    end;
    Cars[3]:=TObject.Create;C:=M.RegisterRider(Cars[3]);
    M.SetParticipantShape(C,tpkVehicle,2.2,0.92,1.7);
    M.SetRiderPose(C,Vector3(1.6,0,39.5),Vector3(0,0,-1),RoadWidth,1.6,7);
    UpdateRiderTraffic(M,0.1);R:=M.CaptureReplay;
    Writeln('queue=',Count,' limited=',Limited,' bypass=',R[H].BypassActive,' target=',R[H].BypassOffset:0:2);
    if not Limited then Check(R[H].BypassActive,'dry near shoulder ignored while passing queued cars');
    if R[H].BypassActive then begin
      Check(R[H].BypassOffset>0,'planned a pass into the opposite stream');
      for I:=0 to R[H].BypassPath.Count-1 do
        Check(R[H].BypassPath.Points[I].Position.X<=0.01,'crossed centre line around a queue');
    end;
  finally A.Free;M.Free;Surface.Free;for I:=1 to 3 do Cars[I].Free end;
end;

procedure RecordedContact(Fps:Integer;Mirror:Single;RearWall:Boolean=False;AtMapPosition:Boolean=False);
var A,Peer:TPhysicalAgent;M:TLaneManager;Surface:TSurface;Controller:TPowerController;
    H,PeerH,I:Integer;Pose:TPathPosition;PeerP,PeerDir,Delta,Goal,Origin:TVector3;
    OldYaw,Turn,MinClear,Direct,Reverse,Odometer:Double;DT:Single;SawBackOut:Boolean;
  function MapPoint(X,Z:Single):TVector3;
  begin Result:=Origin+Vector3(X*Mirror,0,Z) end;
begin
  M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);Peer:=TPhysicalAgent.Create(nil);Surface:=TSurface.Create;
  try
    { Karpinsk, 1545.28 m. Exercise the measured world coordinates as well
      as the relative geometry mirrored around the origin. }
    Origin:=TVector3.Zero;
    if AtMapPosition then Origin:=Vector3(-6752.134765625,0,295.0474853515625);
    Surface.OriginX:=Origin.X;
    M.SetRoad(7.5,1000);DT:=1/Fps;SawBackOut:=False;
    if RearWall then Surface.Mode:=6;
    A.Path.LoadFromMemory([MapPoint(-6.532,14.420),MapPoint(-3.869,10.065),
      MapPoint(-1.360,5.369),MapPoint(0.576,1.068),MapPoint(2.281,-3.823),
      MapPoint(3.938,-8.582),MapPoint(5.281,-12.879),MapPoint(13,-40)],[7.5,7.5,7.5,7.5,7.5,7.5,7.5,7.5]);
    A.Path.CarrotWobbleEnabled:=False;A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@Surface.Ground;A.State.TraversableGroundQuery:=@Surface.Ground;
    A.State.PositionConstraint:=@Surface.Wall;Surface.Half:=A.State.CollisionHalfSize;
    A.State.PhysicsLOD:=plFull;A.RecreatePhysics(pmKinematicCurrent);A.InitializeAtStart;
    Pose.Segment:=3;Pose.T:=0.15822;A.TeleportToPath(Pose);
    A.State.WorldPosition:=Origin;A.State.PrevWorldPosition:=Origin;
    A.State.ForwardDir:=Vector3(-0.87346047*Mirror,0,-0.48689508);
    A.State.CurrentYawRad:=ArcTan2(A.State.ForwardDir.Z,A.State.ForwardDir.X);
    A.Actor.Transform.SetView(A.State.WorldPosition,A.State.ForwardDir,Vector3(0,1,0));
    Controller:=TPowerController.Create;Controller.SetDesiredPower(189);Controller.SetAutoMove(True);A.SetController(Controller);
    H:=RegisterTrafficAgent(M,A);PeerH:=M.RegisterRider(Peer);
    PeerP:=MapPoint(-1.681640625,-0.070068359375);
    PeerDir:=Vector3(0.35496253*Mirror,0,-0.93488055);
    M.SetRiderPose(PeerH,PeerP,PeerDir,7.5,-2.51,0);
    M.SetRiderPose(H,A.State.WorldPosition,A.State.ForwardDir,7.5,-0.89,0);
    Check(M.ConstrainMovement(A,A.State.WorldPosition,A.State.ForwardDir*0.01,False).Length<1e-6,'fixture must block forward motion');
    Goal:=Vector3(0.3290653*Mirror,0,-0.9443072);Turn:=0;MinClear:=1;
    for I:=1 to Fps*25 do begin
      OldYaw:=A.State.CurrentYawRad;Odometer:=A.State.CumulativeDistance;
      UpdateRiderTraffic(M,DT);A.UpdateOffline(DT,Min(DT,1/60),6);
      if A.State.TrafficBacking then begin
        SawBackOut:=True;
        Check(Abs(A.State.CumulativeDistance-Odometer)<0.0001,'backwards roll earned course distance');
        Check(Abs(A.State.CurrentYawRad-OldYaw)<0.0001,'turned the bike while rolling backwards');
      end;
      if RearWall and (I>=Fps*5) then Break;
      Turn:=ArcTan2(Sin(A.State.CurrentYawRad-OldYaw),Cos(A.State.CurrentYawRad-OldYaw));
      Check(Abs(Turn)<2*Pi*DT,'contact escape snapped its heading');
      Delta:=A.State.WorldPosition-PeerP;
      TrafficPairClearance(Delta.X,Delta.Z,A.State.CurrentYawRad,ArcTan2(PeerDir.Z,PeerDir.X),Direct,Reverse);
      MinClear:=Min(MinClear,Min(Direct,Reverse));
      if TVector3.DotProduct(A.State.WorldPosition-Origin,Goal)>8 then Break;
    end;
    WriteLn('recorded contact fps=',Fps,' mirror=',Mirror:0:0,' exit_elapsed=',I*DT:0:2,' position=',A.State.WorldPosition.X:0:2,',',A.State.WorldPosition.Z:0:2,' clearance=',MinClear:0:6);
    Check(MinClear>=-0.0001,'escape penetrated the stopped bicycle');
    if RearWall then begin
      Check(not SawBackOut,'approved a backwards roll through a wall');
      Check((A.State.WorldPosition-Origin).Length<0.02,'escaped through the blocked rear corridor');
    end else begin
      Check(SawBackOut,'did not exercise the checked backwards manoeuvre');
      Check(TVector3.DotProduct(A.State.WorldPosition-Origin,Goal)>8,'powered rider stayed pinned at the recorded junction');
    end;
    Check(M.RecoveryCount=0,'used collision exemption for an unpowered peer');
  finally A.Actor.Transform.Free;A.Free;Peer.Free;M.Free;Surface.Free end;
end;
procedure ParkedOutsideBend;
var M:TLaneManager;R,C:TObject;H,K:Integer;Path:TTrafficIntent;S:Single;B:Boolean;
begin
  M:=TLaneManager.Create;R:=TObject.Create;C:=TObject.Create;
  try
    M.SetRoad(2,1000);H:=M.RegisterRider(R);K:=M.RegisterRider(C);
    M.SetParticipantShape(K,tpkParkedVehicle,2.2,0.9,1.5);
    M.SetRiderPose(H,Vector3(0,0,0),Vector3(0,0,1),2,0,4);
    M.SetRiderPose(K,Vector3(0,0,7),Vector3(0,0,1),2,0,0);
    Path:=Default(TTrafficIntent);Path.Ready:=True;Path.Count:=4;
    Path.Points[0].Distance:=-2;Path.Points[0].Position:=Vector3(0,0,-2);
    Path.Points[1].Position:=Vector3(0,0,0);
    Path.Points[2].Distance:=5;Path.Points[2].Position:=Vector3(4,0,3);
    Path.Points[3].Distance:=21;Path.Points[3].Position:=Vector3(4,0,19);
    M.SetTrafficIntent(H,Path);
    Check(not M.BypassProbe(H,1,S,B,False),'unneeded detour on a clear bend');
    Check(M.TrafficLimit(H)>6,'parked vehicle on the tangent braked a rider turning away');
    Path.Points[2].Position:=Vector3(0,0,5);Path.Points[3].Position:=Vector3(0,0,21);
    M.SetTrafficIntent(H,Path);
    Check(M.BypassProbe(H,1,S,B,False),'parked vehicle in the lane went undetected');
    Check(M.TrafficLimit(H)<5,'missed brake for parked vehicle in the lane');
    Path.Count:=3;Path.Points[2].Position:=Vector3(4,0,3);
    M.SetTrafficIntent(H,Path);
    Check(M.BypassProbe(H,1,S,B,False),'assumed clearance beyond a truncated path');
    M.SetParticipantShape(K,tpkVehicle,2.2,0.9,1.5);
    M.SetRiderPose(K,Vector3(0,0,7),Vector3(1,0,0),6,0,0);
    Path.Points[1].Position:=Vector3(0,0,7);
    Path.Points[2].Position:=Vector3(5,0,7);
    M.SetTrafficIntent(K,Path);
    Check(not M.BypassProbe(H,1,S,B,False),'shoulder detour around joining traffic');
    Check(M.BypassProbe(H,1,S,B,True),'confirmed blockage cannot replan')
  finally C.Free;R.Free;M.Free end
end;
procedure DynamicQueueEdge;
var M:TLaneManager;A:TPhysicalAgent;S:TSurface;H,C:Integer;Car:TObject;
begin
  M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);S:=TSurface.Create;Car:=TObject.Create;
  try
    M.SetRoad(4,1000);S.Mode:=9;
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,100),Vector3(0,0,200)],[4,4,4]);
    A.State.WorldPosition:=Vector3(0,0,0);A.State.ForwardDir:=Vector3(0,0,1);
    A.State.CurrentSpeed:=3;A.State.AutoMove:=True;A.State.AppliedPowerWatts:=200;
    S.Half:=A.State.CollisionHalfSize;A.State.GroundQuery:=@S.Ground;
    A.State.TraversableGroundQuery:=@S.Ground;A.State.PositionConstraint:=@S.Wall;
    H:=RegisterTrafficAgent(M,A);C:=M.RegisterRider(Car);
    M.SetParticipantShape(C,tpkVehicle,2.2,0.95,1.7);
    M.SetRiderPose(C,Vector3(0,0,12),Vector3(1,0,0),6,0,0);
    UpdateRiderTraffic(M,0.1);
    Check(not M.WideBypassAllowed(H),'chose a remote path around a live queue');
    Check(Abs(M.PlannedOffset(H))<=3.61,'directed into a remote side yard');
  finally A.Free;S.Free;Car.Free;M.Free end
end;
procedure PinchedByTraffic(Fps:Integer;AtWorld:Boolean;StaleTarget:Boolean);
const
  CarX:array[0..3]of Single=(-0.9355,4.765,10.574,-4.536);
  CarZ:array[0..3]of Single=(-1.878,-1.827,-1.827,1.193);
var M:TLaneManager;A:TPhysicalAgent;S:TSurface;Controller:TPowerController;OldPlan:TTrafficIntent;
    Cars:array[0..3]of TObject;H,Car,I,K:Integer;D,Origin,Heading:TVector3;
    DT,SignDir,Travel,MinClear,Clear,MaxAcross:Single;Pose:TPathPosition;
  function At(X,Z:Single):TVector3;
  begin Result:=Origin+Vector3(X,0,Z) end;
begin
  M:=TLaneManager.Create;A:=TPhysicalAgent.Create(nil);S:=TSurface.Create;
  FillChar(Cars,SizeOf(Cars),0);
  try
    { Recorded centre and heading on the first street, stopped vehicles on
      both sides. A path checked before the oncoming queue is now obstructed. }
    Origin:=TVector3.Zero;if AtWorld then Origin:=Vector3(-8174.39453,0,440.66705);
    M.SetRoad(6.5,1000);S.OriginX:=Origin.X;S.Mode:=8;DT:=1/Fps;
    A.Path.LoadFromMemory([At(-12,-0.454),At(0,-0.411),At(12,-0.367),
      At(40,-0.265),At(90,-0.085),At(200,0.31)],[6.5,6.5,6.5,6.5,6.5,6.5]);
    A.Path.CarrotWobbleEnabled:=False;A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@S.Ground;A.State.TraversableGroundQuery:=@S.Ground;
    A.State.PositionConstraint:=@S.Wall;S.Half:=A.State.CollisionHalfSize;
    A.State.PhysicsLOD:=plFull;A.RecreatePhysics(pmKinematicCurrent);A.InitializeAtStart;
    Pose.Segment:=1;Pose.T:=0;A.TeleportToPath(Pose);
    A.State.WorldPosition:=Origin;A.State.PrevWorldPosition:=Origin;
    Heading:=Vector3(0.896,0,-0.443).Normalize;
    A.State.ForwardDir:=Heading;A.State.CurrentYawRad:=ArcTan2(Heading.Z,Heading.X);
    A.Actor.Transform.SetView(Origin,Heading,Vector3(0,1,0));
    Controller:=TPowerController.Create;Controller.SetDesiredPower(326);Controller.SetAutoMove(True);A.SetController(Controller);
    H:=RegisterTrafficAgent(M,A);
    for K:=0 to High(Cars)do begin
      Cars[K]:=TObject.Create;Car:=M.RegisterRider(Cars[K]);SignDir:=IfThen(K=3,1,-1);
      M.SetParticipantShape(Car,tpkVehicle,2.18,0.980,1.55);
      M.SetRiderPose(Car,At(CarX[K],CarZ[K]),Vector3(SignDir,0,0.004*SignDir).Normalize,6.5,1.5,0);
    end;
    M.SetRiderPose(H,Origin,Vector3(1,0,0.004).Normalize,6.5,0.411,0);
    M.SetRiderHeading(H,Heading);
    if StaleTarget then begin
      { The exact original polyline was not logged. Inject an obsolete
        direction into the measured gap to exercise the replan. }
      OldPlan:=Default(TTrafficIntent);OldPlan.Count:=3;OldPlan.Ready:=True;
      OldPlan.Points[0].Position:=Origin;OldPlan.Points[1].Position:=At(4,-3.3);
      OldPlan.Points[1].Distance:=5.185;OldPlan.Points[2].Position:=At(15,-0.36);
      OldPlan.Points[2].Distance:=16.57;
      M.SetBypassTrajectory(H,OldPlan,7);
    end;
    MinClear:=10;MaxAcross:=0;
    for I:=1 to Fps*8 do begin
      UpdateRiderTraffic(M,DT);A.UpdateOffline(DT,Min(DT,1/60),6);
      for K:=0 to High(Cars) do begin
        D:=A.State.WorldPosition-At(CarX[K],CarZ[K]);
        Clear:=TrafficBoxClearance(D.X,D.Z,A.State.CurrentYawRad,0.004,1.1,0.45,2.18,0.98);
        MinClear:=Min(MinClear,Clear);
      end;
      Travel:=A.State.WorldPosition.X-Origin.X;
      MaxAcross:=Max(MaxAcross,Abs(A.State.WorldPosition.Z-Origin.Z+0.411));
      if Travel>=8 then Break;
    end;
    WriteLn('pinch fps=',Fps,' world=',AtWorld,' stale=',StaleTarget,' time=',I*DT:0:2,' x=',Travel:0:2,' clear=',MinClear:0:6,' max lateral=',MaxAcross:0:2);
    Check(MinClear>=-0.0002,'swept bicycle crossed a stopped car');
    Check(M.RecoveryCount=0,'disabled collisions to leave a stationary queue');
    Check(MaxAcross<2.96,'left the road to escape the queue');
    Check(Travel>=8,'stale bypass trapped the rider between two queues');
  finally A.Actor.Transform.Free;A.Free;S.Free;M.Free;for K:=0 to High(Cars)do Cars[K].Free end;
end;
{ Replay a widening avenue. A stopped car on a straight runs through
  the ordinary lane planner while the bicycle has enough room to pass.
  A late shoulder detour used to cancel the pass with a 78 degree pivot. }
procedure WideningAvenue(FPS:Integer; CarShift,Speed,Side,Reveal:Single; Company:Boolean);
var
  M:TLaneManager; A:TPhysicalAgent; S:TSurface; C:TObject; Ctl:TPowerController;
  H,Car,I:Integer; D,Lead,Origin,Heading,Right,CP,Axis:TVector3;
  DT,Clear,Gap,Along,Offset:Single; Pose:TPathPosition;
  function Pt(X,Z:Single):TVector3;
  begin Result:=Vector3(X,0,Z) end;
begin
  M:=TLaneManager.Create; A:=TPhysicalAgent.Create(nil); S:=TSurface.Create; C:=TObject.Create;
  try
    S.Mode:=8; DT:=1/FPS; M.SetRoad(8,1000);
    A.Path.LoadFromMemory([
      Pt(0.000,0.000), Pt(3.637,2.030), Pt(8.215,4.496), Pt(12.431,6.766),
      Pt(16.610,9.071), Pt(21.372,12.060), Pt(25.963,14.940), Pt(30.205,17.602),
      Pt(30.205,17.602), Pt(40.187,23.999), Pt(45.475,27.387), Pt(50.377,30.529),
      Pt(55.279,33.670), Pt(60.371,36.939), Pt(65.318,40.012), Pt(70.468,43.147),
      Pt(75.817,46.413), Pt(81.310,49.768), Pt(86.281,52.806), Pt(91.442,55.956),
      Pt(97.661,59.751), Pt(102.808,62.891), Pt(108.880,66.515), Pt(114.632,69.869),
      Pt(120.746,73.434), Pt(126.676,76.891), Pt(132.753,80.526), Pt(138.971,84.293)],
      [10.5,10.5,10.5,10.5,10.5,10.5,10.5,10.5,10.5,11.2,12.36,13.53,14.69,15.24,
       15.61,16.02,16.63,17.15,17.36,17.36,17.36,17.36,17.36,17.36,17.36,17.36,17.36,17.36]);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@S.Ground; A.State.TraversableGroundQuery:=@S.Ground;
    A.State.PositionConstraint:=@S.Wall; S.Half:=A.State.CollisionHalfSize;
    A.State.PhysicsLOD:=plFull; A.RecreatePhysics(pmKinematicCurrent); A.InitializeAtStart;
    Pose.Segment:=4; Pose.T:=0; A.TeleportToPath(Pose);
    Heading:=Pt(0.8469775,0.5316287).Normalize;
    Origin:=Pt(16.610,9.071)+Pt(-Heading.Z,Heading.X)*Side;
    A.State.WorldPosition:=Origin; A.State.PrevWorldPosition:=Origin;
    A.State.ForwardDir:=Heading; A.State.CurrentYawRad:=ArcTan2(Heading.Z,Heading.X);
    A.Actor.Transform.SetView(Origin,Heading,Vector3(0,1,0));
    Ctl:=TPowerController.Create; Ctl.SetDesiredPower(238); Ctl.SetAutoMove(True); A.SetController(Ctl);
    A.State.CurrentSpeed:=Speed; A.State.AppliedPowerWatts:=238;
    H:=RegisterTrafficAgent(M,A); M.SetRiderPose(H,Origin,Heading,10.5,Side,Speed);
    if Company then M.SetCompanyLine(H,True,Side);
    Lead:=Pt(0.84,0.543).Normalize; Right:=Pt(-Lead.Z,Lead.X);
    CP:=Pt(57.735,39.890)+Right*CarShift;
    Car:=-1; Along:=0; Gap:=TVector3.DotProduct(CP-Origin,Lead);
    for I:=1 to FPS*18 do begin
      if (Car<0) and (Gap<=Reveal) then begin
        Car:=M.RegisterRider(C);
        M.SetParticipantShape(Car,tpkVehicle,2.18,0.98,1.55);
        M.SetRiderPose(Car,CP,Lead,14.9,3.8+CarShift,0)
      end;
      { Establish the approach speed before the intervention zone. }
      if Along<14 then A.State.CurrentSpeed:=Speed;
      UpdateRiderTraffic(M,DT);
      A.UpdateOffline(DT,Min(DT,1/60),6);
      D:=A.State.WorldPosition-CP;
      Gap:=-TVector3.DotProduct(D,Lead);
      Along:=TVector3.DotProduct(A.State.WorldPosition-Origin,Heading);
      if Gap>32 then Continue;
      Clear:=TrafficBoxClearance(D.X,D.Z,A.State.CurrentYawRad,ArcTan2(Lead.Z,Lead.X),
        1.1,0.45,2.18,0.98);
      Check(Clear>0.20,'insufficient clearance to the stopped car');
      Check(A.State.CurrentSpeed>0.5,'stopped despite an open through lane');
      Check(TVector3.DotProduct(Lead,A.State.ForwardDir)>Cos(DegToRad(31)),
        'pivoted across the avenue');
      Pose:=A.Path.ProjectFollow(A.State.WorldPosition,A.Path.Position,12);
      Axis:=A.Path.FollowDirectionXZ(Pose);
      Offset:=TVector3.DotProduct(A.State.WorldPosition-A.Path.RoadCenterAt(Pose),Pt(-Axis.Z,Axis.X));
      Check(Abs(Offset)+0.4<A.Path.RoadWidthAt(Pose)*0.5,'swung past the kerb');
      if Gap< -5 then Break;
    end;
    Check((Car>=0) and (Gap< -5) and (M.RecoveryCount=0),'failed to pass within the allotted time');
  finally
    A.Actor.Transform.Free; A.Free; S.Free; M.Free; C.Free
  end
end;

procedure CheckWideningAvenue(FPS:Integer);
begin
  WideningAvenue(FPS,0,8.5,2.025,56,True);
  WideningAvenue(FPS,1.32,6,3.225,56,False);
  WideningAvenue(FPS,-1.32,11,2.025,16,False);
  WideningAvenue(FPS,-1.32,8.5,2.625,16,True)
end;

begin try
 CheckWideningAvenue(30); CheckWideningAvenue(60); CheckWideningAvenue(144);
 ParkedOutsideBend;
 RearQueueOnClimb;
 NarrowPair(30,16.2,2.39,-0.6,9.0);
 NarrowPair(60,16.2,1.89,-0.6,9.5);
 NarrowPair(144,16.2,1.64,-0.6,9.0);
 NarrowPair(30,8.2,1.64,0.3,9.0);
 NarrowPair(60,12.2,1.64,-1.05,9.5);
 WaitingRider(30,1.03);WaitingRider(60,1.03);WaitingRider(144,1.03);WaitingRider(60,2.50);
 CrowdBypass(30);CrowdBypass(60);CrowdBypass(144);
 RoadsidePair(30,2.4,8.5,2.2);RoadsidePair(60,2.4,8.5,2.2);
 RoadsidePair(144,2.2,7.8,4.7);
 if ParamStr(1)='pinch' then begin
   DynamicQueueEdge;
   PinchedByTraffic(60,True,True);PinchedByTraffic(30,False,True);
   PinchedByTraffic(144,True,True);PinchedByTraffic(60,True,False)
 end
 else if ParamStr(1)='contact' then begin RecordedContact(30,1,False,True);RecordedContact(144,-1);RecordedContact(60,1,True)end
 else if ParamStr(1)='far' then PhysicsPass(35,2,0,False,True)
 else if ParamStr(1)='cost' then PhysicsPass(12)
 else if ParamStr(1)='physics' then begin PhysicsPass(12);PhysicsPass(3)end
 else if ParamStr(1)='onroad' then begin PhysicsPass(12,8);PhysicsPass(3,8)end
 else if ParamStr(1)='motor' then begin PhysicsPass(12,8,0,True);PhysicsPass(3,8,0,True)end
 else if ParamStr(1)='unsafe' then begin PhysicsPass(12,2,1);PhysicsPass(12,2,2);PhysicsPass(12,2,3);PhysicsPass(12,2,4)end
 else begin Run(0);Run(1);Run(2);Run(3);Run(0,True);QueueBypass(1,False);QueueBypass(2,False);QueueBypass(1,True)end;
 Writeln('PASS TrafficShoulderTests');
 except on E:Exception do begin Writeln('FAIL ',E.Message);Halt(1)end end end.

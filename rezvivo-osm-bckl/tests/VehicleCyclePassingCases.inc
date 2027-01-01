function TestRoad(const Direction:TVector3;Width,Speed:Single;BothWays:Boolean):TTravelRoad;
begin
  Result:=Default(TTravelRoad);Result.A:=-Direction*120;Result.B:=Direction*1080;
  Result.Width:=Width;Result.WayId:=11;
  with Result.Traffic do begin
    NodeA:=31;NodeB:=32;ForwardLanes:=1;Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or
      TRAFFIC_HEIGHT_VALID or TRAFFIC_FORWARD;
    if BothWays then begin BackwardLanes:=1;Flags:=Flags or TRAFFIC_BACKWARD end;
    SpeedLimit:=Speed;
  end;
end;

procedure RidePastCase(Fps:Integer;Reverse,Oncoming:Boolean;Late:Boolean=False;Group:Boolean=False;OppStart:Single=170);
var F:TFixture;A,B:TPhysicalAgent;R:TTravelRoads;D,Right,P,V:TVector3;
  H,Opp,I:Integer;Other:TObject;Intent:TTrafficIntent;DT,Width,Cruise,Speed,W:Single;
  BikeStation,CarStation,OppStation,Gap,BikeOffset,OppOffset,Lo,Hi,Clearance,MinClear,MinGap:Single;
  MaxBikeRight,MaxOut,PassAt,BackAt,OldOffset,MaxStep,FirstBorrow,MinOncomingTime:Single;
  Row:TJSONObject;AbortSeen,Abreast:Boolean;NormalLine,GroupRight,TimeToOncomingAtReturn:Single;
  function StartBike(Bike:TPhysicalAgent;At:Single):Integer;
  var Pos:TPathPosition;Controller:TPowerController;Location:TVector3;Offset:Single;
  begin
    Bike.Path.LoadFromMemory([R[0].A,R[0].B],[Width,Width]);Bike.Path.CarrotWobbleEnabled:=False;
    Bike.Actor.Transform:=TCastleTransform.Create(nil);Bike.State.PhysicsLOD:=plFull;
    Bike.RecreatePhysics(pmKinematicCurrent);Bike.InitializeAtStart;
    Pos.Segment:=0;Pos.T:=(120+At)/1200;Bike.TeleportToPath(Pos);
    Bike.State.CurrentSpeed:=5;Bike.State.ForwardDir:=D;Bike.State.CurrentYawRad:=ArcTan2(D.Z,D.X);
    Controller:=TPowerController.Create;Controller.SetDesiredPower(155);Controller.SetAutoMove(True);
    Bike.SetController(Controller);Result:=RegisterTrafficAgent(F.M,Bike);
    Offset:=F.M.GetSmoothOffset(Result,Width);Location:=D*At+Right*Offset;
    Bike.State.WorldPosition:=Location;Bike.State.PrevWorldPosition:=Location;
    Bike.Actor.Transform.SetView(Location,D,Vector3(0,1,0));
    F.M.SetRiderPose(Result,Location,D,Width,Offset,5);
  end;
  procedure Measure(Bike:TPhysicalAgent);
  begin
    Gap:=TVector3.DotProduct(Bike.State.WorldPosition,D)-CarStation;
    if Abs(Gap)>=F.C.Dimensions.Z*0.5+1.1 then Exit;
    Abreast:=True;
    Clearance:=TVector3.DotProduct(Bike.State.WorldPosition-F.C.Placement.Position,Right)-
      F.C.Dimensions.X*0.5*Abs(TVector3.DotProduct(F.C.Direction,D))-
      F.C.Dimensions.Z*0.5*Abs(TVector3.DotProduct(F.C.Direction,Right))-
      0.45*Abs(TVector3.DotProduct(Bike.State.ForwardDir,D))-1.1*Abs(TVector3.DotProduct(Bike.State.ForwardDir,Right));
    MinClear:=Min(MinClear,Clearance);
    if F.C.CyclePass.Phase=cpReturning then MinGap:=Min(MinGap,Gap);
  end;
begin
  F:=TFixture.Create;A:=TPhysicalAgent.Create(nil);B:=nil;Other:=TObject.Create;
  try
    DT:=1/Fps;Width:=6.4;Cruise:=13;D:=Vector3(0.8,0,0.6);if Reverse then D:=-D;
    Right:=TrafficRight(D);SetLength(R,1);R[0]:=TestRoad(D,Width,Cruise,True);
    F.M.SetRoad(Width,1200);F.C.Path:=BuildMotorPath(R,0,False,0,123,0);
    F.C.Dimensions:=VehicleDimensions(0);F.M.SetParticipantShape(F.C.Handle,tpkVehicle,
      F.C.Dimensions.Z*0.5,F.C.Dimensions.X*0.5,F.C.Dimensions.Y);
    F.C.Distance:=120;SampleMotorPath(F.C.Path,120,P,V,Speed,W);
    F.C.Placement.Position:=P;F.C.Direction:=V;F.C.Width:=Width;F.C.Speed:=11;
    F.C.Offset:=0;F.C.TargetOffset:=0;F.C.NextPlan:=0;F.C.Gate:=0;F.C.NextExtend:=1e20;
    F.C.CyclePass:=Default(TMotorCyclePass);F.C.CyclePass.SpeedLimit:=MaxSpeed;
    F.M.SetRiderPose(F.C.Handle,P,V,Width,0,F.C.Speed);
    H:=StartBike(A,32);BikeOffset:=F.M.GetSmoothOffset(H,Width);NormalLine:=BikeOffset;GroupRight:=0;
    if Group then begin B:=TPhysicalAgent.Create(nil);StartBike(B,42)end;
    Opp:=-1;OppStation:=OppStart;TimeToOncomingAtReturn:=0;OppOffset:=-Width/4;
    if Oncoming then begin
      Opp:=F.M.RegisterRider(Other);F.M.SetParticipantShape(Opp,tpkVehicle,2.1,0.9,1.6);
      Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.DesiredSpeed:=16;
    end;
    MinClear:=1e5;MaxBikeRight:=BikeOffset;MaxOut:=0;PassAt:=-1;BackAt:=-1;FirstBorrow:=-1;
    MaxStep:=0;MinGap:=1e5;MinOncomingTime:=1e5;
    AbortSeen:=False;Abreast:=False;
    for I:=1 to Fps*55 do begin
      if Oncoming and(not Late or(I*DT>=1.8))then begin
        OppStation:=OppStart-16*I*DT;P:=D*OppStation+Right*OppOffset;
        F.M.SetRiderPose(Opp,P,-D,Width,0,16);F.M.SetTrafficIntent(Opp,Intent);
      end;
      F.Foci[0]:=A.State.WorldPosition;
      F.T.BeforePhysics(DT,F.Foci,True,F.Hints);OldOffset:=F.M.GetSmoothOffset(H,Width);
      UpdateRiderTraffic(F.M,DT);MaxStep:=Max(MaxStep,Abs(F.M.GetSmoothOffset(H,Width)-OldOffset));
      A.UpdateOffline(DT,Min(DT,1/60),6);if Group then B.UpdateOffline(DT,Min(DT,1/60),6);
      F.T.UpdatePhysics(DT);
      BikeStation:=TVector3.DotProduct(A.State.WorldPosition,D);CarStation:=F.C.Distance-120;
      BikeOffset:=TVector3.DotProduct(A.State.WorldPosition,Right);MaxBikeRight:=Max(MaxBikeRight,BikeOffset);
      Gap:=BikeStation-CarStation;MaxOut:=Max(MaxOut,-F.C.Offset);MotorPathBounds(F.C.Path,F.C.Distance,Lo,Hi);
      if Oncoming and(not Late or(I*DT>=1.8))and(OppStation>CarStation)and(F.C.Offset<Lo-0.04)then
        MinOncomingTime:=Min(MinOncomingTime,(OppStation-CarStation)/(F.C.Speed+16));
      if(F.C.Offset<Lo-0.04)and(FirstBorrow<0)then FirstBorrow:=I*DT;
      if Late and(FirstBorrow>=0)and(I*DT>=1.8)and(OppStation>CarStation)and
        (F.C.CyclePass.Phase=cpReturning)and not Abreast then AbortSeen:=True;
      Measure(A);if Group then begin
        Measure(B);GroupRight:=Max(GroupRight,TVector3.DotProduct(B.State.WorldPosition,Right));
      end;
      if Group and Abreast and(Gap>0)then
        Check(F.C.CyclePass.Phase<>cpReturning,'car cut back into a short gap inside the group');
      if(Gap< -F.C.Dimensions.Z*0.5-1.1)and(PassAt<0)then PassAt:=I*DT;
      if(PassAt>=0)and(BackAt<0)and(F.C.CyclePass.Phase=cpFollowing)and(Abs(F.C.Offset)<0.06)then begin
        BackAt:=I*DT;TimeToOncomingAtReturn:=(OppStation-CarStation-F.C.Dimensions.Z*0.5-2.1)/(16+F.C.Speed);
      end;
      if(BackAt>0)and(I*DT>BackAt+5)and(Abs(BikeOffset-NormalLine)<0.15)then Break;
    end;
    WriteLn('cycle fps=',Fps,' reverse=',Reverse,' oncoming=',Oncoming,' bike_right=',MaxBikeRight:0:2,
      ' group=',Group,' late=',Late,' first_borrow=',FirstBorrow:0:2,' passed=',PassAt:0:2,' returned=',BackAt:0:2,
      ' side_clear=',MinClear:0:2,' offset_peak=',MaxOut:0:2,' gap=',Gap:0:2,' bike_speed=',A.State.CurrentSpeed:0:2);
    Check(MaxStep<=0.75*DT+0.00001,'abrupt change in the guided bicycle line');
    Check((MaxBikeRight>Width/2-1.15)and(MaxBikeRight<Width/2-0.45),'bicycle failed to yield within road edge');
    if Group then Check(GroupRight>Width/2-1.15,'second cyclist did not yield');
    Check(Abs(BikeOffset-NormalLine)<0.15,'bicycle did not resume its normal line');
    Check((FirstBorrow>0)and(PassAt>FirstBorrow)and(BackAt>PassAt),'car did not complete overtaking and merge');
    Check((MinClear>=0.95)and(MinClear<1e4),'insufficient lateral clearance alongside bicycle');
    Check(MinGap>1e4,'cut in before the tail cleared the bicycle');
    Check(MinOncomingTime>2.0,'left too little time before oncoming traffic');
    if Late then Check(AbortSeen,'did not cancel the pass behind the bike when an oncoming car appeared')
    else if Oncoming then begin
      if OppStart<200 then Check(FirstBorrow>4,'borrowed despite near oncoming traffic')
      else Check((FirstBorrow<4)and(TimeToOncomingAtReturn>2),'failed to finish within a usable opposing gap');
    end;
    Row:=TJSONObject.Create(['case','pass moving rider','fps',Fps,'reverse',Reverse,'oncoming',Oncoming,'late',Late,'group',Group,
      'max_bicycle_offset_m',MaxBikeRight,'first_borrow_s',FirstBorrow,'pass_s',PassAt,'return_s',BackAt,
      'min_side_clearance_m',MinClear,'max_requested_step_m',MaxStep]);
    if Oncoming then begin
      Row.Add('oncoming_start_m',OppStart);
      if TimeToOncomingAtReturn>0 then Row.Add('oncoming_margin_s',TimeToOncomingAtReturn);
    end;
    Rows.Add(Row);
  finally
    if A.Actor.Transform<>nil then A.Actor.Transform.Free;
    if (B<>nil)and(B.Actor.Transform<>nil)then B.Actor.Transform.Free;
    F.Free;A.Free;B.Free;Other.Free;
  end;
end;

procedure CycleDecisionCases;
var M:TLaneManager;Paths:TTravelRoads;Path:TMotorPath;Pass:TMotorCyclePass;
  A,B,O,Second,Sign:Integer;D,R,P,Tangent:TVector3;C,BikeTag,Peer,SecondCar:TObject;
  Line,Speed,W,Start:Single;Intent:TTrafficIntent;
  procedure Rider(Station,Lateral,Height,Velocity:Single;const Dir:TVector3);
  begin
    M.SetRiderPose(B,D*Station+R*Lateral+Vector3(0,Height,0),Dir,6.4,Lateral,Velocity);
  end;
  procedure Driver(Both:Boolean;Width:Single);
  begin
    Paths[0]:=TestRoad(D,Width,13,Both);
    Path:=BuildMotorPath(Paths,0,False,0,42,0);
    SampleMotorPath(Path,120,P,Tangent,Speed,W);
    M.SetRiderPose(A,P,Tangent,Width,0,12);M.SetRoad(Width,1200);
  end;
  function Decide:Boolean;
  begin
    Pass:=Default(TMotorCyclePass);M.PlanCyclePass(A,Path,120,P.Y,13,2.2,Pass,Line);
    Result:=Pass.Phase=cpPassing;
  end;
begin
  SetLength(Paths,1);
  for Sign:=-1 to 1 do if Sign<>0 then begin
    M:=TLaneManager.Create;C:=TObject.Create;BikeTag:=TObject.Create;
    Peer:=TObject.Create;SecondCar:=TObject.Create;
    try
      A:=M.RegisterRider(C);M.SetParticipantShape(A,tpkVehicle,2.1,0.9,1.6);
      B:=M.RegisterRider(BikeTag);M.SetParticipantShape(B,tpkRider,1.1,0.45,1.75);
      D:=Vector3(Sign,0,0);R:=TrafficRight(D);Driver(True,6.4);
      Rider(28,1.2,0,5,D);Check(Decide and Pass.Borrowing,'empty opposing lane was unusable');
      O:=M.RegisterRider(Peer);M.SetParticipantShape(O,tpkVehicle,2.3,0.95,1.6);
      Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.DesiredSpeed:=22;
      M.SetRiderPose(O,D*260-R*1.6,-D,6.4,0,22);M.SetTrafficIntent(O,Intent);
      Check(not Decide,'fast oncoming car beyond the immediate collision preview was ignored');
      M.SetRiderPose(O,D*850-R*1.6,-D,6.4,0,22);
      Check(Decide,'sufficient oncoming gap was rejected');
      Second:=M.RegisterRider(SecondCar);M.SetParticipantShape(Second,tpkVehicle,2,0.9,1.6);
      M.SetRiderPose(Second,D*180-R*1.5,-D,6.4,0,17);
      Check(not Decide,'checked only the first of two oncoming vehicles');M.UnregisterRider(Second);
      M.SetRiderPose(O,D*45+R*1.6,D,6.4,0,1);
      Check(not Decide,'no space to merge behind a slow car ahead of the bike');
      M.UnregisterRider(O);
      Rider(28,1.2,8,5,D);Check(not Decide,'overpass rider claimed the motor road');
      Rider(28,8,0,5,D);Check(not Decide,'bicycle on parallel road claimed the motor road');
      Rider(28,1.2,0,15,D);Check(not Decide,'tried to pass a faster cyclist');
      Rider(28,1.2,0,5,-D);Check(not Decide,'oncoming cyclist classified as moving with car');
      Rider(28,1.2,0,5,D);Path[1].Distance:=180;
      Check(not Decide,'road too short for return');Driver(True,6.4);
      SetLength(Path,3);Path[2]:=Path[1];Path[1]:=Path[0];
      Path[1].Distance:=200;Path[1].Position:=Path[0].Position+D*200;
      Path[1].RoadCenter:=Path[0].RoadCenter+D*200;Path[1].Junction:=711;
      Check(not Decide,'started a pass across a junction');
      Path[1].Junction:=0;Path[1].Position.Y:=8;Path[2].Position.Y:=-42;
      Rider(28,1.2,0,5,D);Check(not Decide,'blind crest did not close the opposing lane');
      Driver(False,3.2);Rider(28,0.3,0,5,D);Check(not Decide,'borrowed past a one-way carriageway');
      { A cyclist waiting to turn can be abreast of the car on a wider
        road. Being 1.27 m further along the road does not make a rider
        5 m to the left the car's leader. Check the right side as well. }
      Driver(True,14.5);
      M.SetRiderPose(A,P,Tangent,14.5,0,0);
      M.SetRiderPose(B,P+D*1.27-R*5.28,D,14.5,0,0);
      Check(not Decide and (Pass.SpeedLimit>13),
        'waiting cyclist in a separate left lane blocked the granted vehicle');
      M.SetRiderPose(B,P+D*1.27+R*2.85,D,14.5,0,0);
      Check(not Decide and (Pass.SpeedLimit>13),
        'waiting cyclist in a separate right lane blocked the granted vehicle');
      M.SetRiderPose(B,P+D*1.27+R*0.25,D,14.5,0,0);Decide;
      Check(Pass.SpeedLimit<0.1,'stopped cyclist on the car line was ignored');
      Driver(True,12);Rider(28,4.7,0,5,D);
      Check(Decide and not Pass.Borrowing,'wide same-direction lane should suffice');
      Driver(True,6.4);Rider(28,1.2,0,5,D);M.SetFreeMotion(B,True);
      Start:=M.GetSmoothOffset(B,6.4);Decide;M.Update(0.25);
      Check(Abs(M.GetSmoothOffset(B,6.4)-Start)<0.01,'moved manually steered free rider');
      M.SetFreeMotion(B,False);M.SetSteering(B,True,0);Decide;M.Update(0.25);
      Check(Abs(M.GetSmoothOffset(B,6.4)-Start)<0.01,'overrode a physical steering controller');
      M.SetSteering(B,False,0);O:=M.RegisterRider(Peer);M.SetParticipantShape(O,tpkParkedVehicle,2.1,0.9,1.6);
      M.SetRiderPose(O,D*30+R*2.65,D,6.4,0,0);Decide;M.Update(0.1);
      Check(M.PlannedOffset(B)<2,'cyclist steered into a parked car at the edge');
      M.UnregisterRider(O);
      O:=M.RegisterRider(Peer);M.SetParticipantShape(O,tpkRider,1.1,0.45,1.75);
      Rider(22,1.2,0,5,D);M.SetRiderPose(O,D*32+R*1.1,D,6.4,1.1,5);
      Check(Decide and(Pass.ReturnAt>120+32+5),'short gap in a group chosen for merge');
      { At a widening a car may already be driving next to another car
        before it catches a bicycle. If it cannot overtake before the
        junction, it must not return through that neighbouring car. }
      M.UnregisterRider(O);
      Paths[0]:=TestRoad(D,17.1,13,False);
      Paths[0].Traffic.ForwardLanes:=5;
      Path:=BuildMotorPath(Paths,0,False,0,42,0);
      SampleMotorPath(Path,120,P,Tangent,Speed,W);
      SetLength(Path,3);Path[2]:=Path[1];Path[1]:=Path[0];
      Path[1].Distance:=200;Path[1].Position:=Path[0].Position+D*200;
      Path[1].RoadCenter:=Path[0].RoadCenter+D*200;Path[1].Junction:=711;
      M.SetRoad(17.1,1200);
      M.SetRiderPose(A,P-R*3.1,D,17.1,-3.1,8.8);
      M.SetRiderPose(B,P+D*32,D,17.1,0,8.75);
      O:=M.RegisterRider(Peer);M.SetParticipantShape(O,tpkVehicle,2.54,1.0,1.5);
      M.SetRiderPose(O,P+D*2.8,D,17.1,0,8.8);
      Check(not Decide and (Pass.SpeedLimit<13),'failed to follow bicycle near a junction');
      Check(Abs(Line+3.1)<0.001,'refused pass pulled follower through adjacent car');
      M.SetRiderPose(O,P+D*88,D,17.1,0,8.8);
      Check(not Decide and (Abs(Line)<0.001) and (Pass.SpeedLimit<13),
        'clear lane still blocked after neighbouring car left');

      { Rebuild the directed lane metadata, including a real through gate.
        A vehicle in the target lane, even one coming up from behind, has
        priority over a car initiating a pass. }
      SetLength(Paths,2);
      Paths[0]:=TestRoad(D,12.8,13,False);
      Paths[0].Traffic.ForwardLanes:=4;Paths[1]:=Paths[0];
      Paths[0].B:=D*91;Paths[1].A:=Paths[0].B;
      Paths[0].Traffic.Flags:=Paths[0].Traffic.Flags or TRAFFIC_SIGNAL_B;
      Paths[1].Traffic.NodeA:=32;Paths[1].Traffic.NodeB:=33;
      Path:=BuildMotorPath(Paths,0,False,0,42,0);
      SampleMotorPath(Path,120,P,Tangent,Speed,W);
      M.SetRoad(12.8,1200);M.SetRiderPose(A,P,D,12.8,0,9);
      M.SetRiderPose(B,P+D*31,D,12.8,4.8,4);
      M.SetRiderPose(O,P-D*16-R*3.2,D,12.8,0,17);
      Check(not Decide,'cut off a faster car approaching in the adjacent lane');
      M.SetRiderPose(O,P+D*1.5-R*3.2,D,12.8,0,9);
      Check(not Decide,'drove through an occupied lane to reach an empty one');
      M.SetRiderPose(O,P+D*2-R*6.4,D,12.8,0,9);
      Check(Decide and not Pass.Borrowing and (Abs(Line+3.2)<0.02),
        'an unrelated third lane blocked a clear lane');
      M.UnregisterRider(O);
      Paths[1].Traffic.ForwardLanes:=1;Paths[1].Width:=3.2;
      Path:=BuildMotorPath(Paths,0,False,0,42,0);
      Check(not Decide,'ignored a disappearing lane');
      Paths[1].Width:=12.8;Paths[1].Traffic.ForwardLanes:=4;
      Paths[1].B:=Paths[1].A+R*180;
      Path:=BuildMotorPath(Paths,0,False,0,42,0);
      Check(not Decide,'passed across a right turn');
      SetLength(Paths,1);
    finally M.Free;SecondCar.Free;Peer.Free;BikeTag.Free;C.Free end;
  end;
  Writeln('PASS motor passing decisions, both road directions');
end;

{ A protected, straight-through lane continues across a stop line.
  Cars may use the next lane to pass, but still have to stop at the line. }
procedure ThroughLaneCase(Fps:Integer;Moving,Queued:Boolean);
const Width=12.8;
var F:TFixture;Roads:TTravelRoads;D,P,V,Right,Bike:TVector3;
  H,I,Other:Integer;Follower:TObject;DT,Speed,W,Clearance,Closest,Gap,At,Velocity:Single;
  Waited,Passed,SideBySide:Boolean;
begin
  F:=TFixture.Create;Follower:=TObject.Create;
  try
    D:=Vector3(1,0,0);Right:=TrafficRight(D);DT:=1/Fps;
    SetLength(Roads,2);Roads[0]:=TestRoad(D,Width,13,False);
    Roads[0].Traffic.ForwardLanes:=4;Roads[1]:=Roads[0];
    Roads[0].B:=D*91;Roads[1].A:=Roads[0].B;
    Roads[0].Traffic.Flags:=Roads[0].Traffic.Flags or TRAFFIC_STOP_B;
    Roads[1].Traffic.NodeA:=32;Roads[1].Traffic.NodeB:=33;
    F.M.SetRoad(Width,1200);F.Path(0,False,0);
    F.C.Path:=BuildMotorPath(Roads,0,False,0,42,0);
    F.C.Dimensions:=VehicleDimensions(0);F.C.Distance:=120;
    SampleMotorPath(F.C.Path,120,P,V,Speed,W);
    F.C.Placement.Position:=P;F.C.Direction:=V;F.C.Width:=Width;
    F.C.Speed:=0;if Moving then F.C.Speed:=10;
    F.C.NextPlan:=0;F.C.Gate:=0;F.C.NextExtend:=1e20;
    F.C.CyclePass:=Default(TMotorCyclePass);F.C.CyclePass.SpeedLimit:=MaxSpeed;
    F.M.SetRiderPose(F.C.Handle,P,V,Width,0,F.C.Speed);
    F.AddPeer(P+D*31,D,tpkRider,1.1,0.45,False);H:=F.PeerH;
    Velocity:=0;if Moving then Velocity:=4.0;
    At:=31;Other:=-1;
    if Queued then begin
      Other:=F.M.RegisterRider(Follower);F.M.SetParticipantShape(Other,tpkVehicle,2.1,0.9,1.55);
      F.M.SetRiderPose(Other,P-D*5.25,D,Width,0,0);
    end;
    Closest:=100;Waited:=False;Passed:=False;SideBySide:=False;
    for I:=1 to Fps*25 do begin
      Bike:=P+D*At;F.M.SetRiderPose(H,Bike,D,Width,P.Z,Velocity);
      F.Foci[0]:=F.C.Placement.Position;F.Tick(DT);
      At:=At+Velocity*DT;Gap:=At-F.C.Placement.Position.X;
      Check(not F.C.CyclePass.Borrowing,'through lane used opposing traffic');
      if Abs(Gap)<F.C.Dimensions.Z*0.5+1.1 then begin
        SideBySide:=True;
        Clearance:=-F.C.Offset-0.45-F.C.Dimensions.X*0.5-
          Abs(TVector3.DotProduct(Right,F.C.Direction))*F.C.Dimensions.Z*0.5;
        Closest:=Min(Closest,Clearance);
      end;
      if Gap< -5 then Passed:=True;
      if (F.C.Placement.Position.X>75) and (F.C.Speed<0.25) and
         (F.C.PassedStop<0) then Waited:=True;
      if (F.C.Placement.Position.X>100) and (F.C.PassedStop>=0) then Break;
    end;
    Writeln('through lane fps=',Fps,' moving=',Moving,' queue=',Queued,
      ' clearance=',Closest:0:2,' end=',F.C.Placement.Position.X:0:2,' stop=',Waited);
    Check(SideBySide and Passed,'car queued behind bicycle despite free adjacent lane');
    Check(Closest>=1.0,'car cut across bicycle in through lane');
    Check(Waited and (F.C.PassedStop>=0) and (F.C.Placement.Position.X>100),
      'missed stop line or failed to leave it');
    if Other>=0 then F.M.UnregisterRider(Other);
  finally F.Free;Follower.Free end;
end;

procedure CyclePassingCases;
begin
  CycleDecisionCases;
  ThroughLaneCase(30,False,False);ThroughLaneCase(60,False,True);
  ThroughLaneCase(144,True,False);
  RidePastCase(30,False,False);RidePastCase(144,True,True);
  RidePastCase(60,True,False,False,True);RidePastCase(60,False,True,True);RidePastCase(60,False,True,False,False,540);
end;

program BrakeEnergyTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,fpjson,CastleVectors,CastleTransform,GamePhysicsCommon,
  GameBrakeEnergy,GamePhysicalAgent,GameAgentControllers,GameRideRecovery;

type
  TBarrier=class
    Active:Boolean;
    function Body(const From,Forward,HalfSize:TVector3;var Target:TVector3):Boolean;
    function Rider(Tag:Pointer;const Position,Movement:TVector3;Commit:Boolean):TVector3;
  end;
function TBarrier.Body(const From,Forward,HalfSize:TVector3;var Target:TVector3):Boolean;
begin Result:=Active;if Result then Target:=From end;
function TBarrier.Rider(Tag:Pointer;const Position,Movement:TVector3;Commit:Boolean):TVector3;
begin if Active then Result:=Vector3(0,0,0) else Result:=Movement end;
procedure Check(Ok:Boolean;const Msg:String);
begin if not Ok then raise Exception.Create(Msg) end;
procedure Close(const Got,Want,Tolerance:Double;const Msg:String);
begin Check(Abs(Got-Want)<=Tolerance,Format('%s: %.7f expected %.7f',[Msg,Got,Want])) end;

procedure EnergyBalance;
var E:TBrakeEnergy;S:TBrakeEnergyStep;I:Integer;Offer,V,Stored:Double;
begin
  E:=Default(TBrakeEnergy);S:=Default(TBrakeEnergyStep);S.StartSpeed:=5;S.PredictedSpeed:=5.01;
  S.PassiveForce:=20;
  E.Settle(S,250,0,85,5,1);Close(E.Joules,150,0.0001,'100 W sustain motion, 150 W banked');
  E.Settle(S,0,0,85,0,1);Close(E.Joules,150,0.0001,'no regeneration from lost momentum');
  E.Hold(250,2);Close(E.Joules,650,0.0001,'stopped effort');
  Close(E.Offer(1),0,0,'no release while held');
  S.PredictedSpeed:=5;E.Settle(S,100,0,85,5,1);
  for I:=1 to 25 do begin
    Offer:=E.Offer(0.1);
    Check((Offer>=0)and(Offer<=100),'bounded release');
    if I=1 then Close(Offer,5,0.001,'gradual release');
    V:=5;S.StartSpeed:=V;S.PredictedSpeed:=V;S.PassiveForce:=(100+Offer)/V;
    Stored:=E.Joules;E.Settle(S,100,Offer,85,V,0.1);
    Close(Stored-E.Joules,Offer*0.1,0.0001,'only actual assist debited');
  end;
  E.Joules:=1;Offer:=E.Offer(1);Close(Offer,1,0.0001,'last joule');
  S.PassiveForce:=101/5;E.Settle(S,100,Offer,85,5,1);Close(E.Joules,0,0.00001,'empty reserve');
  S.StartSpeed:=9;S.PredictedSpeed:=9;S.Braking:=True;S.PassiveForce:=-30;
  E.Settle(S,0,0,85,7,1);Close(E.Joules,0,0,'gravity and braking cannot generate work');
  Writeln('PASS partial/full braking, passive resistance, gradual release and energy conservation');
end;

procedure OpenRoad(FreeRide:Boolean);
const Dt=1/60;
var A:TPhysicalAgent;C:TPowerController;I:Integer;
begin
  A:=TPhysicalAgent.Create(nil);
  try
    A.Path.LoadFromMemory([Vector3(8000,0,8000),Vector3(8000,0,9200),
      Vector3(9200,0,9200)],[6,6,6]);A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(pmKinematicCurrent);A.InitializeAtStart;
    A.State.FreeTravel:=FreeRide;A.State.BrakeEnergyInputValid:=True;
    C:=TPowerController.Create;C.SetAutoMove(True);C.SetDesiredPower(250);A.SetController(C);
    for I:=1 to 60*30 do A.UpdateOffline(Dt,Dt,4);
    Close(A.State.BrakeEnergy.Joules,0,0.01,'unobstructed ride has no braking work');
    Check(A.State.CumulativeDistance>50,'open road advanced');
    Writeln('PASS open road at large world coordinates, free=',FreeRide);
  finally A.Actor.Transform.Free;A.Free end;
end;

procedure PartialTrafficLimit(Mode:TPhysicsMode;FreeRide:Boolean);
const Dt=1/60; CruiseSpeed=5; CruiseWatts=100; RiderWatts=250;
var A:TPhysicalAgent;C:TPowerController;Traffic:TBarrier;I:Integer;
begin
  A:=TPhysicalAgent.Create(nil);Traffic:=TBarrier.Create;
  try
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,500),Vector3(500,0,500)],[6,6,6]);
    A.Path.CarrotWobbleEnabled:=False;A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.PhysicsLOD:=plMinimal;A.RecreatePhysics(Mode);A.InitializeAtStart;
    A.State.FreeTravel:=FreeRide;A.State.CurrentSpeed:=CruiseSpeed;
    A.State.DragCoefficient:=0;
    A.State.RollingResistance:=CruiseWatts/(CruiseSpeed*A.State.AvatarMass*Gravity);
    A.State.TrafficSpeedLimit:=CruiseSpeed;A.State.TrafficMoveConstraint:=@Traffic.Rider;
    C:=TPowerController.Create;C.SetAutoMove(True);C.SetDesiredPower(RiderWatts);A.SetController(C);
    { Start the accounting interval on the straight, beyond the circuit seam. }
    for I:=1 to 60*20 do A.UpdateOffline(Dt,Dt,4);
    Close(A.State.CurrentSpeed,CruiseSpeed,0.001,'settled at traffic speed');
    A.State.BrakeEnergyInputValid:=True;
    for I:=1 to 120 do A.UpdateOffline(Dt,Dt,4);
    Close(A.State.CurrentSpeed,CruiseSpeed,0.001,'following traffic at constant speed');
    Close(A.State.BrakeEnergy.Joules,(RiderWatts-CruiseWatts)*2,0.25,'only excess watts banked behind moving traffic');
    Close(A.State.BrakeEnergy.AssistWatts,0,0,'no discharge into the same traffic limit');
    A.State.TrafficSpeedLimit:=MaxSpeed;
    for I:=1 to 180 do A.UpdateOffline(Dt,Dt,4);
    Check(A.State.CurrentSpeed>CruiseSpeed,'speed rises when traffic clears');
    Check((A.State.BrakeEnergy.Joules>0)and(A.State.BrakeEnergy.Joules<200),'reserve is released gradually');
    Writeln('PASS moving traffic limit mode=',Ord(Mode),' free=',FreeRide);
  finally A.Actor.Transform.Free;A.Free;Traffic.Free end;
end;

procedure PhysicalRide(Mode:TPhysicsMode;FreeRide,BodyHit:Boolean);
const Dt=1/60;
var A:TPhysicalAgent;C:TPowerController;Barrier:TBarrier;Saved:TAgentReplayState;
  O:TJSONObject;Stored:Double;
  procedure Steps(N:Integer);
  var J:Integer;
  begin for J:=1 to N do A.UpdateOffline(Dt,Dt,4) end;
begin
  A:=TPhysicalAgent.Create(nil);Barrier:=TBarrier.Create;
  try
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,600),Vector3(400,0,600)], [6,6,6]);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.PhysicsLOD:=plMinimal;A.RecreatePhysics(Mode);A.InitializeAtStart;
    A.State.FreeTravel:=FreeRide;
    C:=TPowerController.Create;C.SetAutoMove(True);C.SetDesiredPower(250);A.SetController(C);
    Barrier.Active:=True;
    if BodyHit then A.State.PositionConstraint:=@Barrier.Body else
      A.State.TrafficMoveConstraint:=@Barrier.Rider;
    A.State.TrafficSpeedLimit:=MaxSpeed;
    Steps(30);Close(A.State.BrakeEnergy.Joules,0,0,'unmeasured controller excluded');
    A.State.BrakeEnergyInputValid:=True;Steps(120);
    Close(A.State.BrakeEnergy.Joules,500,0.1,'two seconds at 250 W against obstacle');
    Close(A.State.CurrentSpeed,0,0.0001,'blocked speed');
    Saved:=A.CaptureReplay;O:=CaptureRidePosition(A);
    try
      A.State.BrakeEnergy.Joules:=50;RestoreRidePosition(A,O);
      Close(A.State.BrakeEnergy.Joules,500,0.1,'ride recovery');
      O.Delete('brake_energy_j');RestoreRidePosition(A,O);
      Close(A.State.BrakeEnergy.Joules,0,0,'older save starts empty');
    finally O.Free end;
    A.RestoreReplay(Saved);
    Close(A.State.BrakeEnergy.Joules,500,0.1,'rewind restores balance');
    C.SetDesiredPower(0);Steps(60);
    Close(A.State.BrakeEnergy.Joules,500,0.1,'stopped zero watts');
    C.SetDesiredPower(250);Barrier.Active:=False;Steps(240);
    Check((A.State.BrakeEnergy.Joules<498)and(A.State.BrakeEnergy.Joules>=100),'gradual useful release after collision');
    Close(A.State.AppliedPowerWatts,250,0,'recorded watts are unchanged');
    Check(A.State.CurrentSpeed>1,'released bicycle moves');
    Stored:=A.State.BrakeEnergy.Joules;
    A.State.BrakeEnergyInputValid:=False;Steps(60);
    Close(A.State.BrakeEnergy.Joules,Stored,0,'stale or manual input freezes balance');
    A.State.BrakeEnergyInputValid:=True;
    if not BodyHit then begin
      A.State.TrafficSpeedLimit:=0;Steps(60);
      Close(A.State.BrakeEnergy.Joules-Stored,250,0.1,'traffic stop banks only current effort');
      Close(A.State.CurrentSpeed,0,0.0001,'reserve cannot override traffic');
    end;
    if FreeRide then begin
      A.State.TrafficSpeedLimit:=MaxSpeed;Barrier.Active:=False;
      A.State.TravelBrake:=12;Stored:=A.State.BrakeEnergy.Joules;Steps(60);
      Check(A.State.BrakeEnergy.Joules>Stored+100,'manual braking banks work');
      Close(A.State.BrakeEnergy.AssistWatts,0,0,'no discharge under manual brake');
    end;
    Writeln('PASS physical mode=',Ord(Mode),' free=',FreeRide,' body contact=',BodyHit);
  finally A.Actor.Transform.Free;A.Free;Barrier.Free end;
end;
begin
  EnergyBalance;
  OpenRoad(False);OpenRoad(True);
  PartialTrafficLimit(pmKinematicCurrent,False);PartialTrafficLimit(pmKinematicCurrent,True);
  PartialTrafficLimit(pmEngineRigidBody,False);
  PhysicalRide(pmKinematicCurrent,False,True);PhysicalRide(pmKinematicCurrent,False,False);
  PhysicalRide(pmKinematicCurrent,True,True);PhysicalRide(pmKinematicCurrent,True,False);
  PhysicalRide(pmEngineRigidBody,False,True);PhysicalRide(pmEngineRigidBody,False,False);
end.

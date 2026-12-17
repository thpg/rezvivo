program RiderBuildingPassTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, CastleTransform, GamePhysicsCommon,
  GamePhysicsKinematic, GamePath, Osm3dBuildingObstacleIndex, fpjson,
  GamePhysicalAgent, GameAgentControllers, GameRideRecovery;

type
  TStop = class
    function Block(Tag: Pointer; const Position, Movement: TVector3;
      Commit: Boolean): TVector3;
  end;

function TStop.Block(Tag: Pointer; const Position, Movement: TVector3;
  Commit: Boolean): TVector3;
begin
  Result:=Vector3(0,0,0);
end;

procedure Check(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise Exception.Create(Msg);
end;

procedure AddBlock(Ob: TBuildingObstacleIndex; const Ring: array of Single;
  const Shift: TVector3);
var A: TBuildingObstacleArray; I: Integer;
begin
  SetLength(A,1);
  SetLength(A[0].Footprint,Length(Ring) div 2);
  for I:=0 to High(A[0].Footprint) do
    A[0].Footprint[I]:=Vector3(Ring[2*I],0,Ring[2*I+1])+Shift;
  A[0].MaxY:=12;
  RebuildObstacleAABB(A[0]);
  Ob.AddObstacles(A,1);
end;

type TCase = (Walls, Unprepared, NoPower, Traffic, OnFoot, FreeRide, Alley, Clear);

procedure Run(Kind: TCase; AsBot: Boolean; Hz: Integer; Distant: Boolean=False);
var
  Ob: TBuildingObstacleIndex;
  Source, Path: TGamePath;
  Actor: TPhysicsActor;
  State: TPhysicsState;
  Physics: TKinematicActorPhysics;
  Debug: TPhysicsDebug;
  Stop: TStop;
  Prev, V, Shift, HoldingAt: TVector3;
  I, Still, TrafficTicks: Integer;
  HeldDistance: Double;
  Dt, PeakWait, LargestStep, FloorY, RoofY: Single;
  Entered, Between, Exited, CheckedReplay: Boolean;
  Snapshot: TPhysicsReplayState;
begin
  Dt:=1/Hz;
  Shift:=Vector3(0,0,0);
  if Distant then Shift:=Vector3(3790,0,6099.63);
  Actor:=TPhysicsActor.Create;
  Actor.Transform:=TCastleTransform.Create(nil);
  Debug:=TPhysicsDebug.Create;
  State:=TPhysicsState.Create;
  Source:=TGamePath.Create;
  Path:=TGamePath.Create;
  Stop:=TStop.Create;
  Ob:=TBuildingObstacleIndex.Create;
  Physics:=nil;
  try
    if Kind=Alley then
    begin
      { The original turn and the two opposing corners, in local metres. }
      Source.LoadFromMemory([Vector3(6.10,0,22)+Shift,Vector3(6.10,0,1.11)+Shift,
        Vector3(0.93,0,1.17)+Shift,Vector3(-10.65,0,-23.91)+Shift,
        Vector3(-21,0,-33.5)+Shift,Vector3(-50,0,70)+Shift],[0,0,0,0,0,0]);
      AddBlock(Ob,[0.32,-5.87, 0.18,-1.25, 26.57,-0.39, 26.76,-6.34],Shift);
      AddBlock(Ob,[4.68,8.63, 4.62,2.63, -0.55,2.69,
        -0.6,-1.51, -16.24,-1.36, -16.13,8.83],Shift);
    end else begin
      Source.LoadFromMemory([Vector3(0,0,0)+Shift,Vector3(0,0,100)+Shift,
        Vector3(150,0,100)+Shift],[0,0,0]);
      if Kind<>Clear then begin
        AddBlock(Ob,[-10,9, -10,22, 10,22, 10,9],Shift);
        AddBlock(Ob,[-10,32, -10,36, 10,36, 10,32],Shift);
      end;
    end;
    if Kind<>Unprepared then Source.UsePreparedCornerHints(False);
    if AsBot then Source.CopyTo(Path)
    else begin Path.Free;Path:=Source;Source:=nil end;
    Path.CarrotWobbleEnabled:=False;
    State.PhysicsLOD:=plMinimal;
    Physics:=TKinematicActorPhysics.Create(Actor,State,Path,Debug,nil);
    Physics.InitializeAtStart;
    State.PositionConstraint:=@Ob.ConstrainBoxMove;
    State.AppliedPowerWatts:=216;
    State.FreeTravel:=Kind=FreeRide;
    State.Walking:=Kind=OnFoot;
    State.TravelTargetSpeed:=2;
    if Kind=Traffic then begin
      State.TrafficMoveConstraint:=@Stop.Block;
      State.TrafficSpeedLimit:=10;
    end;
    Physics.StartMoving;
    PeakWait:=0; Still:=0; LargestStep:=0; TrafficTicks:=0;
    HeldDistance:=0;
    HoldingAt:=Vector3(0,0,0);
    Entered:=False; Between:=False; Exited:=False; CheckedReplay:=False;
    for I:=1 to Hz*35 do
    begin
      if (I>Hz*10) and (Kind in [Unprepared,NoPower,Traffic,OnFoot,FreeRide]) then Break;
      Prev:=State.WorldPosition-Shift;
      if (Kind=Walls) and (Prev.Z>13) and (TrafficTicks<=Hz) then
      begin
        if TrafficTicks=0 then
        begin
          HoldingAt:=Prev;
          HeldDistance:=State.CumulativeDistance;
          State.TrafficMoveConstraint:=@Stop.Block;
        end else begin
          Check((Prev-HoldingAt).Length<0.0001,'wall pass bypassed traffic');
          Check(Abs(State.CumulativeDistance-HeldDistance)<0.0001,'held movement credited');
        end;
        if TrafficTicks=Hz then State.TrafficMoveConstraint:=nil;
        Inc(TrafficTicks);
      end;
      if (Kind=NoPower) and (Prev.Z>7) then State.AppliedPowerWatts:=0;
      Physics.FixedStep(Dt);
      V:=State.WorldPosition-Shift;
      if not (Kind in [Walls,Alley]) then
        Check(not Ob.TryQuery(V.X,V.Z,FloorY,RoofY),'entered wall without authorization');
      LargestStep:=Max(LargestStep,(V-Prev).Length);
      PeakWait:=Max(PeakWait,State.BuildingPass.BlockedSeconds);
      if (State.CurrentSpeed<0.05) and (I>Hz) then Inc(Still);
      if Kind=Walls then
      begin
        if State.BuildingPass.Active then
        begin
          Entered:=True;
          Check(PeakWait>0.79,'passed before a real wall stop');
          if not CheckedReplay then begin
            Snapshot:=State.CaptureReplay;
            State.BuildingPass:=Default(TRiderBuildingPass);
            State.RestoreReplay(Snapshot);
            Check(State.BuildingPass.Active,'replay lost active wall contact');
            CheckedReplay:=True;
          end;
        end;
        if (V.Z>25) and (V.Z<28) then begin
          Between:=True;
          Check(not State.BuildingPass.Active and (State.BuildingPass.Count=1),
            'contact leaked across distinct buildings');
        end;
      end;
      if ((Kind=Alley) and (V.Z < -12)) or ((Kind<>Alley) and (V.Z>42)) then
      begin Exited:=True;Break end;
    end;
    WriteLn('case=',Ord(Kind),' bot=',AsBot,' hz=',Hz,' distant=',Distant,' passes=',State.BuildingPass.Count,
      ' peak_wait=',PeakWait:0:3,' still=',Still,' at ',V.X:0:2,',',V.Z:0:2,' max_step=',LargestStep:0:3);
    Check(not State.BuildingPass.Active,'building pass remained active');
    Check(LargestStep<8.5/Hz,'unnatural jump or backward wall correction');
    if Kind=Walls then Check(TrafficTicks>Hz,'missed traffic inside building');
    case Kind of
      Walls: begin
        Check(Entered and Between and Exited and (State.BuildingPass.Count=2),'failed to pass both walls');
        Check(Abs(State.CumulativeDistance-V.Z)<0.10,'odometer includes rejected movement');
      end;
      Alley: Check(Exited and (State.BuildingPass.Count>0),'wedged in opposing inside corners');
      Clear: Check(Exited and (State.BuildingPass.Count=0),'false pass on clear route');
      FreeRide: Check(State.BuildingPass.Count=0,'pass active in free travel');
      else Check((State.BuildingPass.Count=0) and (V.Z<9.01),'unauthorized pass');
    end;
  finally
    Physics.Free;Debug.Free;State.Free;Actor.Transform.Free;Actor.Free;
    Path.Free;Source.Free;Ob.Free;Stop.Free;
  end;
end;

{ The smallest rider can get farther into the gap before turning.
  A backward contact correction then exceeds the forward stall radius. }
procedure CheckAngledExit(Mode: TPhysicsMode; Hz: Integer; Radius: Single);
var
  Ob: TBuildingObstacleIndex;
  A: TPhysicalAgent;
  Control: TPowerController;
  Prev: TVector3;
  I: Integer;
  Peak: Single;
begin
  Ob:=TBuildingObstacleIndex.Create;
  A:=TPhysicalAgent.Create(nil);
  try
    AddBlock(Ob,[3790.32251,6094.12891, 3790.18189,6098.75391, 3816.57251,6099.61328,
      3816.76001,6093.66016, 3808.97876,6093.39453, 3809.11939,6089.19141,
      3803.33814,6089.00391, 3803.15064,6094.55078],Vector3(0,0,0));
    AddBlock(Ob,[3794.68189,6108.62891, 3794.61939,6102.62891, 3789.44751,6102.69141,
      3789.40064,6098.48828, 3773.76001,6098.64453, 3773.86939,6108.83203],Vector3(0,0,0));
    A.Path.LoadFromMemory([Vector3(3829.00537,0,6255.68897),Vector3(3813.88062,0,6197.76514),
      Vector3(3804.34570,0,6181.01709),Vector3(3796.10376,0,6101.11084),
      Vector3(3790.93066,0,6101.17334),Vector3(3779.34497,0,6076.09229),
      Vector3(3769.07690,0,6066.47949),Vector3(3755.02686,0,6031.67285),
      Vector3(3730.36719,0,5957.00049)],[0,0,0,0,0,0,0,0,0]);
    A.Path.UsePreparedCornerHints(False);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(Mode);
    A.InitializeAtStart;
    A.State.CollisionHalfWidth:=Radius;
    A.State.PositionConstraint:=@Ob.ConstrainBoxMove;
    Control:=TPowerController.Create;Control.SetAutoMove(True);Control.SetDesiredPower(216);
    A.SetController(Control);
    Peak:=0;
    for I:=1 to Hz*90 do begin
      Prev:=A.State.WorldPosition;
      A.UpdateOffline(1/Hz,1/Hz,4);
      if A.Path.Position.Segment=4 then Peak:=Max(Peak,(A.State.WorldPosition-Prev).Length);
      if A.Path.Position.Segment>=6 then Break;
    end;
    Writeln('angled exit mode=',Ord(Mode),' Hz=',Hz,' width=',2*Radius:0:3,
      ' peak_step=',Peak:0:3,' segment=',A.Path.Position.Segment,' passes=',A.State.BuildingPass.Count);
    Check(A.Path.Position.Segment>=6,'looping backwards between two corners');
    Check(Peak<10/Hz,'large jump between two corners');
    Check(A.State.CumulativeDistance<220,'rejected displacement inflated distance at a wall');
    Check((A.State.BuildingPass.Count=1) and not A.State.BuildingPass.Active,'did not exit the wall once');
  finally A.Actor.Transform.Free; A.Free; Ob.Free end;
end;

procedure CheckResume(Mode: TPhysicsMode);
const Dt=1/60;
var
  Ob: TBuildingObstacleIndex;
  A: TPhysicalAgent;
  Control: TPowerController;
  Saved: TJSONObject;
  I: Integer;
  Resumed: Boolean;
  PrevZ: Single;
begin
  Ob:=TBuildingObstacleIndex.Create;
  A:=TPhysicalAgent.Create(nil);
  Saved:=nil;
  try
    AddBlock(Ob,[-10,9,-10,22,10,22,10,9],Vector3(0,0,0));
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,100),Vector3(150,0,100)],[0,0,0]);
    A.Path.UsePreparedCornerHints(False);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(Mode);
    A.InitializeAtStart;
    A.State.PositionConstraint:=@Ob.ConstrainBoxMove;
    Control:=TPowerController.Create;
    Control.SetAutoMove(True); Control.SetDesiredPower(216);
    A.SetController(Control);
    Resumed:=False;
    for I:=1 to 60*30 do
    begin
      PrevZ:=A.Actor.Transform.Translation.Z;
      A.UpdateOffline(Dt,Dt,4);
      Check(A.Actor.Transform.Translation.Z>=PrevZ-0.01,'pushed back to the entrance');
      Check(Abs(A.Actor.Transform.Translation.X)<0.02,'unexpected heading change after resume');
      Check(Abs(A.State.CumulativeDistance-A.Actor.Transform.Translation.Z)<0.03,
        'wall contact or resume created phantom distance');
      if not Resumed and (A.Actor.Transform.Translation.Z>14) then
      begin
        Check(A.State.BuildingPass.Active,'no entry before save');
        Saved:=CaptureRidePosition(A);
        A.State.BuildingPass:=Default(TRiderBuildingPass);
        RestoreRidePosition(A,Saved);
        Check(A.State.BuildingPass.Active,'resume lost wall contact');
        Resumed:=True;
      end;
      if A.Actor.Transform.Translation.Z>26 then Break;
    end;
    Check(Resumed and (A.Actor.Transform.Translation.Z>26) and not A.State.BuildingPass.Active,
      'failed to resume across a building');
    Saved.Delete('building_pass');
    A.State.BuildingPass.Active:=True;
    RestoreRidePosition(A,Saved);
    Check(not A.State.BuildingPass.Active,'old save retained stale contact');
    Writeln('PASS saved building contact, physics mode=',Ord(Mode));
  finally
    Saved.Free; A.Actor.Transform.Free; A.Free; Ob.Free;
  end;
end;

var C: TCase;
begin
  for C:=Low(C) to High(C) do Run(C,False,60);
  Run(Walls,True,120);
  Run(Alley,True,120);
  Run(Alley,False,60,True);
  Run(Alley,True,120,True);
  Run(Walls,True,120,True);
  CheckAngledExit(pmKinematicCurrent,60,0.306);
  CheckAngledExit(pmEngineRigidBody,60,0.306);
  CheckAngledExit(pmKinematicCurrent,30,0.432);
  CheckAngledExit(pmKinematicCurrent,120,0.36);
  CheckResume(pmKinematicCurrent);
  CheckResume(pmEngineRigidBody);
  Writeln('PASS rider building recovery');
end.

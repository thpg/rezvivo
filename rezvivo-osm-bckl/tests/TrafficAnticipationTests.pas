program TrafficAnticipationTests;

{$mode objfpc}{$H+}

{ No assets or sensors. The road surface is flat. Bikes use the game
  controller and offline physics, cars accelerate along prescribed straight
  approaches and obey the same reservations and swept collision constraints.
  A position clamp, even for one committed step, is a test failure. }
uses SysUtils, Math, CastleVectors, CastleTransform, GamePath, GamePhysicsCommon,
  GamePhysicalAgent, GameRiderTraffic, GameAgentControllers, GamePedestrianTraffic;

type
  TCase = (StoppedPair, BlockedTurn, CrossTraffic, FullIntersection, TwoPerArm, LeftAcross,
    TurnQueue, ParallelRows, MergingRows, OpposingExit, StationaryCar, FollowingWheel, WalkingAcross,
    OvertakeAtTurn, ThreeAcross, StaggeredRow, InsideLine, NarrowExit, Fork, ClearExit, TangentPass,
    ReturnAfterPass, QueueBesideCar, LateOncoming, MeetingQueue, ExitRows, MergeBehindCar, InnerCurb, StaggeredTurn,
    RestartMargin, MainRoadNear);
  TGuard = (Normal, ManualControl, NoSupport, RemovePeer, PowerCut);
  TRoute = (Turn, West, North, East, South, LeftTurn);
  TSurface = class
    Manager: TLaneManager;
    LimitedSteps: Integer;
    Closed: Boolean;
    Axis: TVector3;
    RoadWidth: Single;
    function Move(Tag: Pointer; const P, Delta: TVector3; Commit: Boolean): TVector3;
    function Ground(X, Z, RefY: Single; out Y: Single): Boolean;
    function Drivable(X, Z, RefY: Single; out Y: Single): Boolean;
    function Wall(const P, Dir, Size: TVector3; var Target: TVector3): Boolean;
  end;
  TMotor = record
    Tag: TObject;
    Handle: Integer;
    P, Dir: TVector3;
    Speed, Cruise, StartTime, Side: Single;
  end;

var
  Passed: Integer;
  LongestWait: Single;
  SoloSpeed: array of Single;

function TSurface.Ground(X, Z, RefY: Single; out Y: Single): Boolean;
begin
  Y := 0;
  Result := True;
end;

function TSurface.Drivable(X, Z, RefY: Single; out Y: Single): Boolean;
begin
  Y := 0;
  if Closed then Exit(False);
  if Axis.X<>0 then
    Result := Abs(X*Axis.Z - Z*Axis.X) < RoadWidth*0.5 + 0.5
  else
    Result := Abs(X - 0.028 * Min(0.0, Z)) < RoadWidth*0.5 + 0.5;
  Result := Result or (Abs(Z) < RoadWidth*0.5 + 0.5);
end;

function TSurface.Wall(const P, Dir, Size: TVector3; var Target: TVector3): Boolean;
begin
  Result := False;
end;

function TSurface.Move(Tag: Pointer; const P, Delta: TVector3; Commit: Boolean): TVector3;
begin
  Result := Manager.ConstrainMovement(Tag, P, Delta, Commit);
  if Commit and (Result.Length + 0.00002 < Delta.Length) then Inc(LimitedSteps);
end;

function V(X, Z: Single): TVector3;
begin
  Result := Vector3(X, 0, Z);
end;

procedure Run(Scenario: TCase; FPS: Integer; Swapped: Boolean; Delay: Single;
  Guard: TGuard = Normal; CarCount: Integer = 3; Solo: Boolean = False);
var
  M: TLaneManager;
  Ground: TSurface;
  Bikes: array[0..7] of TPhysicalAgent;
  Cars: array[0..2] of TMotor;
  Feet: array[0..1] of TPhysicalAgent;
  Hold: array[0..1] of Single;
  NWalkers: Integer;
  Stopped: array[0..7] of Single;
  NBikes, NCars, Frame, I, J: Integer;
  Time, Dt, Goal, Wait, OldSpeed, Width: Single;
  EarlyYield, Finished: Boolean;

  procedure Check(Condition: Boolean; const Reason: String);
  begin
    if Condition then Exit;
    WriteLn('FAIL ', Scenario, ' fps=', FPS, ' swapped=', Swapped, ' delay=', Delay:0:1, ' cars=', NCars, ' guard=', Guard,
      ' t=', Time:0:2, ' ', Reason);
    raise Exception.Create(Reason);
  end;

  procedure AddBike(Route: TRoute; Distance, Offset, Speed, Power: Single;
    HeadingX: Single = 0; HeadingZ: Single = 0);
  var
    A: TPhysicalAgent;
    Control: TPowerController;
    Pos: TPathPosition;
    D: TVector3;
  begin
    A := TPhysicalAgent.Create(nil);
    Bikes[NBikes] := A;
    Stopped[NBikes] := 0;
    Inc(NBikes);
    case Route of
      Turn:
        if Scenario in [NarrowExit, TangentPass, InnerCurb] then
          A.Path.LoadFromMemory([V(200,0),V(75,0),V(0,0),Ground.Axis*66,Ground.Axis*200],
            [Width,Width,Width,Width,Width])
        else
          A.Path.LoadFromMemory([V(200,0),V(75,0),V(0,0),V(-1.88,-66),V(-5,-200)],
            [Width,Width,Width,Width,Width]);
      LeftTurn: A.Path.LoadFromMemory([V(200,0),V(0,0),Ground.Axis*(-200)], [Width,Width,Width]);
      West: A.Path.LoadFromMemory([V(200,0),V(0,0),V(-200,0)], [Width,Width,Width]);
      North: A.Path.LoadFromMemory([Ground.Axis*(-200),V(0,0),Ground.Axis*200], [Width,Width,Width]);
      East: A.Path.LoadFromMemory([V(-200,0),V(0,0),V(200,0)], [Width,Width,Width]);
      South: A.Path.LoadFromMemory([V(0,-200),V(0,0),V(0,200)], [Width,Width,Width]);
    end;
    A.Path.UsePreparedCornerHints(False);
    A.Path.CarrotWobbleEnabled := False;
    A.Actor.Transform := TCastleTransform.Create(nil);
    A.State.GroundQuery := @Ground.Ground;
    A.State.TraversableGroundQuery := @Ground.Drivable;
    A.State.PositionConstraint := @Ground.Wall;
    A.State.PhysicsLOD := plFull;
    A.RecreatePhysics(pmKinematicCurrent);
    A.InitializeAtStart;
    Pos.Segment := 0;
    Pos.T := 0;
    A.Path.AdvanceFollow(Pos, 200 - Distance);
    A.TeleportToPath(Pos);
    D := A.Path.FollowDirectionXZ(Pos);
    A.State.WorldPosition := A.State.WorldPosition + V(-D.Z,D.X) * Offset;
    A.State.PrevWorldPosition := A.State.WorldPosition;
    A.Actor.Transform.Translation := A.State.WorldPosition;
    A.State.LaneOffset := Offset;
    A.State.CurrentSpeed := Speed;
    A.State.AutoMove := True;
    A.State.AppliedPowerWatts := Power;
    A.Physics.UpdateVisualGroundPlacement(0);
    RegisterTrafficAgent(M, A);
    Control := TPowerController.Create;
    Control.SetAutoMove(True);
    Control.SetDesiredPower(Power);
    A.SetController(Control);
    if (HeadingX <> 0) or (HeadingZ <> 0) then begin
      D := V(HeadingX, HeadingZ).Normalize;
      A.State.ForwardDir := D;
      A.Path.SmoothedRouteDir := D;
      A.State.CurrentYawRad := ArcTan2(D.Z, D.X);
    end;
  end;

  procedure AddWalk(X, Speed: Single; Direction: Integer);
  var
    A: TPhysicalAgent;
    Control: TPowerController;
    Pos: TPathPosition;
  begin
    A := TPhysicalAgent.Create(nil);
    Feet[NWalkers] := A;
    Hold[NWalkers] := 0;
    Inc(NWalkers);
    A.Path.LoadFromMemory([V(-400*Direction,0),V(400*Direction,0)], [Width,Width]);
    A.Path.CarrotWobbleEnabled := False;
    A.Actor.Transform := TCastleTransform.Create(nil);
    A.State.GroundQuery := @Ground.Ground;
    A.State.PhysicsLOD := plFull;
    A.State.Walking := True;
    A.State.TravelTargetSpeed := Speed;
    A.RecreatePhysics(pmKinematicCurrent);
    A.InitializeAtStart;
    Pos.Segment := 0;
    Pos.T := (400+X*Direction)/800;
    A.TeleportToPath(Pos);
    PlaceTrafficAgent(M,A);
    A.State.CurrentSpeed := Speed;
    Control := TPowerController.Create;
    Control.SetDesiredPower(0);
    Control.SetAutoMove(True);
    A.SetController(Control);
  end;

  procedure WalkLines;
  var
    K, L: Integer;
    D, Edge: TVector3;
    Offset: Single;
  begin
    for K := 0 to NWalkers-1 do with Feet[K] do begin
      D := Path.FollowDirectionXZ(Path.Position);
      Offset := PedestrianEdge(Width);
      if Scenario in [OvertakeAtTurn, ReturnAfterPass, QueueBesideCar, LateOncoming] then begin
        { Flat, clear shoulder. WalkingAcross has no extra shoulder. }
        Edge := Path.RoadCenterAt(Path.Position) + V(-D.Z,D.X)*Offset;
        Hold[K] := Max(0,Hold[K]-Dt);
        if M.MotorNearPedestrian(Edge,D,State.CurrentSpeed) then Hold[K] := 1.8;
        for L := 0 to NBikes-1 do
          if PedestrianConflict(Edge,D,State.CurrentSpeed,Bikes[L].State.WorldPosition,
            Bikes[L].State.ForwardDir,Bikes[L].State.CurrentSpeed) then Hold[K] := 1.8;
        if Hold[K]>0 then Offset := Offset+PedestrianShoulderExtra;
      end;
      M.SetPedestrianLine(M.FindRider(Feet[K]),Offset);
    end;
  end;

  procedure AddCar(const P, Dir: TVector3; Initial, CruiseSpeed, Start: Single;
    Offset: Single = 1.625);
  begin
    if NCars >= CarCount then Exit;
    with Cars[NCars] do begin
      Tag := TObject.Create;
      Handle := M.RegisterRider(Tag);
      M.SetParticipantShape(Handle, tpkVehicle, 2.14, 0.875, 1.58);
      Speed := Initial;
      Cruise := CruiseSpeed;
      StartTime := Start;
      Side := Offset;
    end;
    Cars[NCars].P := P;
    Cars[NCars].Dir := Dir;
    Inc(NCars);
  end;

  procedure PublishCars;
  var
    K, L: Integer;
    Intent: TTrafficIntent;
    S: Single;
  begin
    for K := 0 to NCars - 1 do with Cars[K] do begin
      M.SetRiderPose(Handle, P, Dir, Width, Side, Speed);
      Intent := Default(TTrafficIntent);
      Intent.Count := 2;
      Intent.Ready := Time >= StartTime;
      Intent.DesiredSpeed := Cruise;
      Intent.ApproachDirection := Dir;
      if Scenario in [RestartMargin, MainRoadNear] then Intent.Priority := 1;
      for L := 0 to 1 do begin
        S := -15 + 130 * L;
        Intent.Points[L].Position := P + Dir * S;
        Intent.Points[L].Distance := S;
        Intent.Points[L].RoadCenter := P - V(-Dir.Z,Dir.X) * Side + Dir * S;
        Intent.Points[L].RoadHalfWidth := Width / 2;
      end;
      M.SetTrafficIntent(Handle, Intent);
    end;
  end;

  procedure AdvanceCars;
  var
    K: Integer;
    Limit: Single;
    Allowed, Heading: TVector3;
  begin
    for K := 0 to NCars - 1 do with Cars[K] do begin
      Limit := Min(Cruise, M.TrafficLimit(Handle));
      if Time < StartTime then Limit := 0;
      Speed := Speed + EnsureRange(Limit - Speed, -4.5*Dt, 2.5*Dt);
      if Speed <= 0.0001 then Continue;
      Allowed := M.ConstrainMotorMotion(Tag, P, Dir, Dir * (Speed*Dt), 1.43, Heading);
      Check(Allowed.Length + 0.00001 >= Speed*Dt, 'contact constrained a car');
      P := P + Allowed;
      M.SetRiderPose(Handle, P, Dir, Width, Side, Speed);
    end;
  end;

  procedure StartScene;
  const
    ColumnSpeed: array[0..4] of Single = (7.107,7.526,6.486,6.887,6.9);
    StaggerSpeed: array[0..4] of Single = (7.452,6.958,7.314,6.816,7.176);
    StaggerPower: array[0..4] of Integer = (164,173,247,256,141);
    ColumnPower: array[0..4] of Integer = (173,184,246,257,144);
    SpeedBySlot: array[0..5] of Single = (6.4,6.592,6.784,6.016,6.208,6.4);
    PowerBySlot: array[0..5] of Integer = (202,182,225,209,197,236);
  var
    Row, Slot: Integer;
    CarDir: TVector3;
  begin
    case Scenario of
      { Translate the two recorded standstills into road-relative metres.
        Both heading and lateral offset are essential for the locked pair. }
      StoppedPair:
        begin
          if Swapped then AddBike(Turn, 5.067, 1.003, 0, 232, -0.995,-0.096);
          AddBike(Turn, 3.947,-0.277, 0, 232, -0.169,-0.986);
          if not Swapped then AddBike(Turn, 5.067, 1.003, 0, 232, -0.995,-0.096);
          AddCar(V(-0.223,1.627),V(1,0),0,8,Delay);
          AddCar(V(45,-1.625),V(-1,0),8.3,8.3,0);
          AddCar(V(75,-1.625),V(-1,0),8.3,8.3,0);
        end;
      BlockedTurn:
        begin
          if Swapped then AddBike(South, 0.463, 0.143, 0, 232, 0.523,0.852);
          AddBike(Turn, 1.747,-0.667, 0, 232, -0.937,-0.348);
          if not Swapped then AddBike(South, 0.463, 0.143, 0, 232, 0.523,0.852);
          AddCar(V(9.68,-1.625),V(-1,0),0,8,Delay);
          AddCar(V(14.47,-1.625),V(-1,0),0,8,Delay);
          AddCar(V(-1.89,-9.47),V(0.028,0.99961),0,7,0);
        end;
      ClearExit:
        begin
          { An oncoming car is waiting for two stopped bicycles.
            They can reach the exit without a second pivot. }
          if Swapped then AddBike(Turn, 5.07, 1, 0, 232);
          AddBike(Turn, 3.95, -0.28, 0, 232);
          if not Swapped then AddBike(Turn, 5.07, 1, 0, 232);
          AddCar(V(-0.22,1.625),V(1,0),0,8,Delay);
        end;
      InnerCurb:
        begin
          { Neighbouring wheels and the oncoming car prevent widening
            the turn. The innermost cyclist needs a tighter arc. }
          for Row := 0 to 2 do begin
            Slot := Row;
            if Swapped then Slot := 2-Row;
            AddBike(Turn, 30, (0.12+Slot*1.21)*Width/6.5, 6.6, 178+Slot*17);
          end;
          CarDir := Ground.Axis;
          AddCar(CarDir*(-26)+V(-CarDir.Z,CarDir.X)*(Width/4),CarDir,7,8,0,Width/4);
          AddCar(V(-26,Width/4),V(1,0),4,8,0,Width/4);
        end;
      RestartMargin, MainRoadNear:
        begin
          { Front wheel just past the approach margin, still clear of
            the main road. Test the same start with a close and a
            distant priority car and both orders of registration. }
          if Scenario=RestartMargin then CarDir := V(0,75)
          else CarDir := V(0,25);
          if Swapped then AddCar(CarDir,V(0,-1),7,7,0,0);
          AddBike(West,4.5,1.3,0,232);
          if not Swapped then AddCar(CarDir,V(0,-1),7,7,0,0);
        end;
      StaggeredTurn:
        begin
          { An outside bicycle is still ahead when a neighbouring
            rider starts turning on a shorter inside radius. }
          for Row := 0 to 4 do begin
            Slot := Row;
            if Swapped then Slot := 4-Row;
            AddBike(LeftTurn,29.64+Slot*6.44,Width/5,StaggerSpeed[Slot],StaggerPower[Slot]);
          end;
        end;
      ExitRows:
        begin
          { The rider on the outside of a left turn starts accelerating
            on the exit while another bicycle still faces the approach. }
          for Row := 0 to 4 do begin
            Slot := Row;
            if Swapped then Slot := 4-Row;
            AddBike(LeftTurn,29+Slot*6.3,1.58,ColumnSpeed[Slot],ColumnPower[Slot]);
          end;
        end;
      MergeBehindCar:
        begin
          { Offset on entry by more than the static side clearance.
            The planned return already overlaps a decelerating car. }
          if Swapped then AddCar(V(11,-1.975),V(-1,0),2,8,3.2,1.975);
          AddBike(Turn,22,0.51,7.208,256);
          if not Swapped then AddCar(V(11,-1.975),V(-1,0),2,8,3.2,1.975);
        end;
      MeetingQueue:
        begin
          { A third bicycle follows the first. Its predicted acceleration
            must not reserve the leader's only escape to the right. }
          Goal := 15;
          for Row := 0 to 2 do begin
            Slot := Row;
            if Swapped then Slot := 2-Row;
            case Slot of
              0: AddBike(West, 0, 0, 0, 230);
              1: AddBike(East, 2.5, 0, 0, 230);
              2: AddBike(West, 4, 0, 0, 230);
            end;
            M.SetCompanyLine(M.FindRider(Bikes[Row]),True,0);
          end;
        end;
      TangentPass:
        begin
          { A turn and the opposing stream share an exit road.
            One bike crosses the old tangent as the leader turns. }
          Goal := 70;
          for Row := 0 to 2 do begin
            Slot := Row;
            if Swapped then Slot := 2-Row;
            AddBike(Turn,29+Slot*5.4,1.2*Width/6.5,
              SpeedBySlot[2*Slot],PowerBySlot[2*Slot]);
            AddBike(South,29.4+Slot*5.4,1.25*Width/6.5,
              SpeedBySlot[2*Slot+1],PowerBySlot[2*Slot+1]);
          end;
        end;
      CrossTraffic, FullIntersection:
        begin
          if Swapped then AddBike(North,21,1.3,6,232);
          AddBike(West,21,1.3,6,232);
          if not Swapped then AddBike(North,21,1.3,6,232);
          if Scenario = FullIntersection then begin
            AddBike(East,21,1.3,6,232);
            AddBike(South,21,1.3,6,232);
          end;
        end;
      TwoPerArm:
        begin
          Goal := 70;
          for Row := 0 to 1 do begin
            Slot := Row;
            if Swapped then Slot := 1-Row;
            AddBike(West, 31+3.6*Slot,1.3,6.2,220);
            AddBike(North,31+3.6*Slot,1.3,6.2,220);
            AddBike(East, 31+3.6*Slot,1.3,6.2,220);
            AddBike(South,31+3.6*Slot,1.3,6.2,220);
          end;
        end;
      LeftAcross:
        begin
          if Swapped then AddBike(East,27,1.6,6.6,232);
          AddBike(LeftTurn,25,1.5,7.4,232);
          if not Swapped then AddBike(East,27,1.6,6.6,232);
        end;
      TurnQueue, ParallelRows, MergingRows, OpposingExit:
        begin
          Goal := 70;
          for Row := 0 to 3 do begin
            Slot := Row;
            if Swapped then Slot := 3-Row;
            case Scenario of
              TurnQueue:
                AddBike(Turn,26+4.5*Slot,1.2,6.6+0.2*Slot,170+26*Slot);
              ParallelRows:
                begin
                  AddBike(Turn,28+5*Slot,0.6,6.9,204+10*Slot);
                  AddBike(Turn,27.54+5*Slot,2.1,7.0,198+15*Slot);
                end;
              MergingRows, OpposingExit:
                begin
                  AddBike(Turn,28+5*Slot,1.2,6.4,195+12*Slot);
                  if Scenario = MergingRows then AddBike(North,28.4+5*Slot,1.25,6.4,195+16*Slot)
                  else AddBike(South,28.4+5*Slot,1.25,6.4,195+16*Slot);
                end;
            end;
          end;
        end;
      Fork:
        begin
          { Straight rider follows a turning leader on another route. }
          if Swapped then AddBike(West,28,1.4,8.1,232);
          AddBike(Turn,24,1.1,7.5,232);
          if not Swapped then AddBike(West,28,1.4,8.1,232);
        end;
      NarrowExit:
        begin
          { Two pairs merge on a 5.8 metre road. A car on the
            opposite side of the exit is also yielding to cross traffic. }
          Goal := 70;
          for Row := 0 to 3 do begin
            Slot := Row;
            if Swapped then Slot := 3-Row;
            case Slot of
              0: AddBike(Turn,18,1.56*Width/6.5,6.89,220);
              1: AddBike(North,22,1.25*Width/6.5,6.11,251);
              2: AddBike(Turn,22,1.60*Width/6.5,6.693,231);
              3: AddBike(North,27,1.40*Width/6.5,6.75,211);
            end;
          end;
          CarDir := -Ground.Axis;
          AddCar(Ground.Axis*28+V(-CarDir.Z,CarDir.X)*(Width/4),CarDir,5,7,0,Width/4);
          AddCar(V(-4,Width/4),V(1,0),0,7,4,Width/4);
        end;
      ThreeAcross, StaggeredRow:
        begin
          { An outside wheel ahead of its inside neighbour can form a
            circular chain of yielding decisions with a third cyclist. }
          Goal := 70;
          for Row := 0 to 2 do begin
            Slot := Row;
            if Swapped then Slot := 2-Row;
            if Scenario=ThreeAcross then
              AddBike(Turn,30,0.12+1.21*Slot,6.6-0.18*Slot,178+17*Slot)
            else
              AddBike(Turn,29.1+0.9*Slot,0.12+1.21*Slot,7.0-0.32*Slot,178+17*Slot);
          end;
        end;
      InsideLine:
        begin
          if Swapped then AddBike(Turn,31,2.54,7.0,210)
          else AddBike(Turn,31,1.35,7.0,210);
        end;
      FollowingWheel, WalkingAcross, OvertakeAtTurn, ReturnAfterPass:
        begin
          { Long approach to a right turn. The companion requests
            the very same wheel track, in either registration order. }
          for Row := 0 to 1 do begin
            Slot := Row xor Ord(Swapped);
            if Solo and (Slot=1) then Continue;
            if Scenario in [OvertakeAtTurn, ReturnAfterPass] then begin
              if Slot=0 then AddBike(Turn,104,1.19,7.77,175)
              else if Scenario=ReturnAfterPass then AddBike(Turn,108,1.19,7.84,165)
              else AddBike(Turn,107.75,1.19,7.84,157);
            end else begin
              if Slot=0 then AddBike(Turn,88,1.19,7.77,175)
              else AddBike(Turn,91.25,1.19,7.70,170);
            end;
            if (Slot=1) and (Scenario<>WalkingAcross) then
              M.SetCompanyLine(M.FindRider(Bikes[Row]),True,1.19);
          end;
          Goal := 115;
          if Scenario = WalkingAcross then begin
            AddCar(V(-96,1.625),V(1,0),7.6,7.8,0);
            AddCar(V(118,-1.625),V(-1,0),8.4,8.7,0);
            AddWalk(20.8,1.32,-1);
            AddWalk(26,3.8,1);
          end else if Scenario in [OvertakeAtTurn, ReturnAfterPass] then begin
            Goal := 131;
            if Scenario=ReturnAfterPass then AddCar(V(-104,1.625),V(1,0),7.6,7.8,0)
            else AddCar(V(-88,1.625),V(1,0),7.6,7.8,0);
            AddCar(V(166,-1.625),V(-1,0),8.4,8.7,0);
            AddCar(V(44,-1.75),V(-1,0),0,8,9.5,1.75);
            if Scenario=ReturnAfterPass then AddWalk(19,1.48,-1)
            else AddWalk(22.6,1.48,-1);
            AddWalk(34,3.8,1);
          end;
        end;
      QueueBesideCar:
        begin
          { Both bikes make room for the same oncoming car. Even
            when the rear bike advances first it needs a full step
            of free space before the leading wheel moves. }
          for Row := 0 to 1 do begin
            Slot := Row xor Ord(Swapped);
            if Slot=0 then AddBike(Turn,101.8,1.19,7.60,173)
            else begin
              AddBike(Turn,105.43,1.19,7.77,169);
              M.SetCompanyLine(M.FindRider(Bikes[Row]),True,1.19);
            end;
          end;
          Goal := 128.8;
          AddCar(V(-108,1.625),V(1,0),7.6,7.8,0);
          AddCar(V(157.8,-1.625),V(-1,0),8.4,8.7,0);
          AddCar(V(44,-1.75),V(-1,0),0,8,9.72,1.75);
          AddWalk(19,1.4,-1);
          AddWalk(30,3.8,1);
        end;
      LateOncoming:
        begin
          { An oncoming driver asks cyclists to keep right when a
            standing car is still beside them. Keep passing on the
            clear side of that car until the rear wheel is clear. }
          for Row := 0 to 1 do begin
            Slot := Row xor Ord(Swapped);
            if Slot=0 then AddBike(Turn,105.8,1.19,7.798,181)
            else begin
              AddBike(Turn,110.24,1.19,7.77,170);
              M.SetCompanyLine(M.FindRider(Bikes[Row]),True,1.19);
            end;
          end;
          Goal := 132.8;
          AddCar(V(-100.8,1.625),V(1,0),7.6,7.8,0);
          AddCar(V(161.8,-1.625),V(-1,0),8.4,8.7,0);
          AddCar(V(44,-1.75),V(-1,0),0,8,9.09,1.75);
          AddWalk(19,1.4,-1);
          AddWalk(30,3.8,1);
        end;
      StationaryCar:
        begin
          if Swapped then AddBike(Turn,29,1.3,8.5,230);
          AddBike(Turn,24,1.16,7.5,232);
          if not Swapped then AddBike(Turn,29,1.3,8.5,230);
          AddBike(Turn,35,0.7,8.6,248);
          AddCar(V(2,-1.625),V(-1,0),0,8,5+Delay);
          AddCar(V(-12,1.625),V(1,0),3,8,0);
        end;
    end;
  end;

  procedure CheckRetreatGuards;
  var
    F, Rider, Peer: Integer;
  begin
    Ground.Closed := Guard = NoSupport;
    if Guard = ManualControl then
      for Rider := 0 to NBikes-1 do M.SetSteering(M.FindRider(Bikes[Rider]), True, 0);
    for F := 0 to 2*FPS do begin
      Time := F*Dt;
      PublishCars;
      UpdateRiderTraffic(M, Dt);
      for Rider := 0 to NBikes-1 do begin
        if Bikes[Rider].State.TrafficBacking then begin
          Check(Guard in [RemovePeer, PowerCut], 'unexpected automatic retreat');
          if Guard = RemovePeer then begin
            Peer := M.FindRider(Bikes[1-Rider]);
            M.UnregisterRider(Peer);
          end else begin
            Bikes[Rider].State.AppliedPowerWatts := 0;
            Bikes[Rider].State.CurrentSpeed := 0;
          end;
          { Allow one publication of the new intent and the next decision. }
          UpdateRiderTraffic(M, Dt);
          UpdateRiderTraffic(M, Dt);
          Check(not Bikes[Rider].State.TrafficBacking, 'obsolete reverse request');
          Exit;
        end;
        Bikes[Rider].UpdateOffline(Dt, Min(Dt,1/60), Max(4,Ceil(Dt*60)+1));
      end;
      AdvanceCars;
    end;
    Check(Guard in [NoSupport, ManualControl], 'retreat was not exercised');
  end;

begin
  RandSeed := 12028;
  NBikes := 0;
  NWalkers := 0;
  NCars := 0;
  Goal := 52;
  Wait := 0;
  Time := 0;
  Dt := 1/FPS;
  EarlyYield := False;
  M := TLaneManager.Create;
  Ground := TSurface.Create;
  try
    Ground.Manager := M;
    Ground.Axis := V(0,-1);
    Width := 6.5;
    if Scenario=StaggeredTurn then begin
      Width := 8.01;
      Ground.Axis.X := Sin(-7*Pi/180);
      Ground.Axis.Z := -Sqrt(1-Sqr(Ground.Axis.X));
    end;
    if Scenario=MeetingQueue then Width := 3.7;
    if Scenario in [ExitRows, MergeBehindCar] then Width := 7.9;
    if Scenario in [ExitRows, InnerCurb] then Ground.Axis := V(Sin(8*Pi/180),-Cos(8*Pi/180));
    if Scenario in [NarrowExit, TangentPass, InnerCurb] then Width := 5.8;
    if Scenario = NarrowExit then begin
      Ground.Axis.X := Sin(16*Pi/180);
      Ground.Axis.Z := -Sqrt(1-Sqr(Ground.Axis.X));
    end;
    Ground.RoadWidth := Width;
    if Scenario in [FollowingWheel, WalkingAcross, OvertakeAtTurn, ReturnAfterPass,
                    QueueBesideCar, LateOncoming, MeetingQueue] then
      M.SetRoad(8,600) { ten slots on the network, narrower road locally }
    else M.SetRoad(Width,600);
    StartScene;
    if Guard <> Normal then begin
      CheckRetreatGuards;
      Inc(Passed);
      Exit;
    end;
    if Solo then SetLength(SoloSpeed, 40*FPS+1);
    for Frame := 0 to 40*FPS do begin
      Time := Frame * Dt;
      WalkLines;
      PublishCars;
      UpdateRiderTraffic(M, Dt);
      Check(M.RecoveryCount = 0, 'jam fallback was needed');
      Finished := True;
      for I := 0 to NBikes-1 do begin
        with Bikes[I] do begin
          State.TrafficMoveConstraint := @Ground.Move;
          OldSpeed := State.CurrentSpeed;
          if (Scenario = CrossTraffic) and (State.CumulativeDistance < 11) and
             (State.TrafficSpeedLimit < 5.9) then EarlyYield := True;
          UpdateOffline(Dt, Min(Dt,1/60), Max(4,Ceil(Dt*60)+1));
          Check(Ground.LimitedSteps = 0, 'contact constrained a bicycle');
          if State.CumulativeDistance < Goal then begin
            Finished := False;
            if State.CurrentSpeed < 0.15 then begin
              Stopped[I] := Stopped[I]+Dt;
              Wait := Max(Wait, Stopped[I]);
            end else Stopped[I] := 0;
            if Solo then SoloSpeed[Frame] := State.CurrentSpeed;
            if (Scenario = FollowingWheel) and not Solo and ((I=0)<>Swapped) and
               (State.WorldPosition.X > 6) then begin
              Check(State.WorldPosition.Z < -0.5, 'follower pushed leader out of its lane');
              { Match the same bend with no traffic. A raw threshold would
                confuse correct corner deceleration with a following brake. }
              Check(State.TrafficSpeedLimit >= OldSpeed-0.01, 'follower limited its leader');
              Check(Abs(State.CurrentSpeed-SoloSpeed[Frame]) < 0.1, 'follower changed approach speed');
            end;
            if (Scenario = LeftAcross) and ((I=0) = Swapped) then
              Check(State.CurrentSpeed > 6, 'unnecessary braking on the priority approach');
            if (Scenario=Fork) and ((I=1)<>Swapped) and (State.WorldPosition.X>10) then
              Check(State.WorldPosition.Z > -1.7, 'a follower passed the turning leader on the inside');
            if Scenario=InnerCurb then
              Check(Min(Abs(State.WorldPosition.Z),
                Abs(State.WorldPosition.X*Ground.Axis.Z-State.WorldPosition.Z*Ground.Axis.X))
                <= Width*0.5, 'cut across the inside curb');
            { Slow following is appropriate in a group. A step change of
              speed on a clear tangent is a different failure. }
            if (Scenario=RestartMargin) and (Frame=0) then
              Check(State.TrafficSpeedLimit>1, 'a distant car blocked a clear restart');
            if (Scenario=MainRoadNear) and (Time<2) then
              Check(State.CurrentSpeed<0.15, 'a restart cut off a priority car');
            if Scenario=StaggeredTurn then
              Check(State.CurrentSpeed>0.5, 'the inside rider took the lead in the middle of a bend');
            if Scenario=ExitRows then begin
              Check(State.CurrentSpeed>0.5, 'a rider on the exit blocked a free lane');
              Check(State.TrafficSpeedLimit>=OldSpeed-0.8, 'sudden brake across a free tangent');
            end;
            if (Scenario=MergeBehindCar) and (Frame=0) then
              Check(State.TrafficSpeedLimit<6.2, 'late braking during return behind a car');
            if (Scenario=MergeBehindCar) and (Frame>0) and (Time<1) then
              Check(OldSpeed-State.CurrentSpeed<0.7, 'sudden correction on lateral overlap');
            if Scenario = InsideLine then
              Check(OldSpeed - State.CurrentSpeed <= Max(0.5, 5*Dt), 'late braking for an inside corner');
            if Scenario in [StoppedPair, BlockedTurn, CrossTraffic, LeftAcross, ClearExit] then
              Check(OldSpeed - State.CurrentSpeed <= 1, 'abrupt braking');
          end;
        end;
      end;
      for J := 0 to NWalkers-1 do with Feet[J] do begin
        State.TrafficMoveConstraint := @Ground.Move;
        UpdateOffline(Dt, Min(Dt,1/60), Max(4,Ceil(Dt*60)+1));
        Check(Ground.LimitedSteps = 0, 'contact constrained a walker');
      end;
      AdvanceCars;
      if Finished then Break;
    end;
    Check(Finished, 'the whole group must clear the intersection');
    if Scenario in [StoppedPair, BlockedTurn, ClearExit] then
      Check(Wait < 3.5, 'delayed release of an already blocked pair');
    if Scenario = MeetingQueue then
      Check(Wait < 2, 'following bicycle blocked an oncoming pass');
    if Scenario = TangentPass then
      Check(Wait = 0, 'opposing cyclist on the outgoing road stopped a turning group');
    if Scenario = TwoPerArm then begin
      Check(Wait < 5, 'admitted traffic kept slowing for waiting riders');
      Check(Time < 22, 'slow passage through an unobstructed junction');
    end;
    if Scenario in [ThreeAcross, StaggeredRow, InsideLine] then begin
      Check(Wait < 0.3, 'an unobstructed row stopped');
      Check(Time < 24, 'slow passage through an unobstructed bend');
    end;
    if Scenario=RestartMargin then Check(Wait<0.5, 'slow restart at approach margin');
    if Scenario=MainRoadNear then Check(Wait<5, 'distant tail held the priority road');
    if Scenario = CrossTraffic then Check(EarlyYield, 'yield began too late');
    LongestWait := Max(LongestWait, Wait);
    Inc(Passed);
  finally
    for J := 0 to NBikes-1 do begin
      Bikes[J].Actor.Transform.Free;
      Bikes[J].Free;
    end;
    for J := 0 to NWalkers-1 do begin
      Feet[J].Actor.Transform.Free;
      Feet[J].Free;
    end;
    for J := 0 to NCars-1 do Cars[J].Tag.Free;
    Ground.Free;
    M.Free;
  end;
end;

const
  Rates: array[0..5] of Integer = (10,30,60,144,20,120);
var
  CaseId: TCase;
  Guard: TGuard;
  Reverse: Boolean;
  RateIndex, LastRate: Integer;
begin
  LastRate := 2;
  if ParamStr(1) = '--full' then LastRate := High(Rates);
  for CaseId := Low(TCase) to High(TCase) do begin
    LongestWait := 0;
    for RateIndex := 0 to LastRate do
      for Reverse := False to True do begin
        if (CaseId=FollowingWheel) and not Reverse then
          Run(CaseId, Rates[RateIndex], False, 0, Normal, 0, True);
        Run(CaseId, Rates[RateIndex], Reverse, 0);
        { No dependency on an incidental car-to-rider intersection.
          The last car may have driven away before either bike starts. }
        if CaseId in [StoppedPair, BlockedTurn] then begin
          Run(CaseId, Rates[RateIndex], Reverse, 0, Normal, 0);
          Run(CaseId, Rates[RateIndex], Reverse, 2, Normal, 1);
          Run(CaseId, Rates[RateIndex], Reverse, 0, Normal, 2);
        end;
        if CaseId in [StoppedPair, BlockedTurn, StationaryCar, ClearExit] then
          Run(CaseId, Rates[RateIndex], Reverse, 2);
      end;
    WriteLn('PASS ', CaseId, ' maximum continuous wait ', LongestWait:0:2, ' s');
  end;
  for Guard := ManualControl to PowerCut do begin
    for Reverse := False to True do Run(StoppedPair, 30, Reverse, 0, Guard);
    WriteLn('PASS ', Guard);
  end;
  WriteLn('PASS TrafficAnticipationTests scenarios=', Passed);
end.

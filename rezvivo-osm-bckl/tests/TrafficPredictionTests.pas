program TrafficPredictionTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, CastleTransform, GamePhysicsCommon,
  GamePhysicsBase, GamePhysicsKinematic, GamePath, GameAgentControl, GameTrafficCollision;

type
  TActor = record
    Tag: TObject;
    Handle: Integer;
    Position, Direction, LaneDirection: TVector3;
    Speed, DesiredSpeed, RoadWidth, Offset, Travel: Single;
    Kind: TTrafficParticipantKind;
    RouteKey: QWord;
    WillMove, SignalControlled: Boolean;
  end;
  TGround = class
    Available: Boolean;
    function Query(X, Z, ReferenceY: Single; out Y: Single): Boolean;
  end;
  TFixture = class
    Manager: TLaneManager;
    Actors: array of TActor;
    constructor Create;
    destructor Destroy; override;
    function Add(const Position, Direction: TVector3;
      Kind: TTrafficParticipantKind; Speed: Single): Integer;
    procedure Publish;
    procedure Tick(Dt: Single);
    procedure Wait(Seconds: Single);
    function Attempt(Index: Integer; Distance: Single; Commit: Boolean): TVector3;
  end;

var Checks: Integer;

procedure Check(Value: Boolean; const MessageText: string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(MessageText);
end;

function TGround.Query(X, Z, ReferenceY: Single; out Y: Single): Boolean;
begin
  Y := 100;
  Result := Available;
end;

constructor TFixture.Create;
begin
  inherited;
  Manager := TLaneManager.Create;
  Manager.SetRoad(4, 4000);
end;

destructor TFixture.Destroy;
var I: Integer;
begin
  Manager.Free;
  for I := 0 to High(Actors) do Actors[I].Tag.Free;
  inherited;
end;

function TFixture.Add(const Position, Direction: TVector3;
  Kind: TTrafficParticipantKind; Speed: Single): Integer;
var N: Integer;
begin
  N := Length(Actors);
  SetLength(Actors, N + 1);
  Actors[N].Tag := TObject.Create;
  Actors[N].Handle := Manager.RegisterRider(Actors[N].Tag);
  Actors[N].Position := Position;
  Actors[N].Direction := Direction.Normalize;
  Actors[N].LaneDirection := Actors[N].Direction;
  Actors[N].Speed := Speed;
  Actors[N].DesiredSpeed := Speed;
  Actors[N].RoadWidth := 4;
  Actors[N].Kind := Kind;
  Actors[N].WillMove := Kind <> tpkParkedVehicle;
  case Kind of
    tpkRider: Manager.SetParticipantShape(Actors[N].Handle, Kind, 1.1, 0.45, 1.8);
    tpkPedestrian: Manager.SetParticipantShape(Actors[N].Handle, Kind, 0.35, 0.30, 1.8);
    else Manager.SetParticipantShape(Actors[N].Handle, Kind, 2.2, 0.85, 1.5);
  end;
  Result := N;
end;

procedure TFixture.Publish;
var I, J: Integer; Intent: TTrafficIntent; S: Single;
begin
  for I := 0 to High(Actors) do begin
    Manager.SetRiderPose(Actors[I].Handle, Actors[I].Position,
      Actors[I].LaneDirection, Actors[I].RoadWidth, Actors[I].Offset, Actors[I].Speed);
    Manager.SetRiderHeading(Actors[I].Handle, Actors[I].Direction);
    Intent := Default(TTrafficIntent);
    Intent.Ready := Actors[I].WillMove;
    Intent.RouteKey := Actors[I].RouteKey;
    if Intent.RouteKey <> 0 then begin
      Intent.RouteStation := 100 + Actors[I].Position.Z;
      Intent.PlannedOffset := Actors[I].Offset;
    end;
    Intent.DesiredSpeed := Actors[I].DesiredSpeed;
    Intent.SignalControlled := Actors[I].SignalControlled;
    Intent.Count := 2;
    for J := 0 to 1 do begin
      S := -15 + J * 175;
      Intent.Points[J].Distance := S;
      Intent.Points[J].Position := Actors[I].Position + Actors[I].Direction * S;
      Intent.Points[J].RoadCenter := Intent.Points[J].Position;
      if Intent.RouteKey <> 0 then
        Intent.Points[J].RoadCenter.X := Intent.Points[J].Position.X + Actors[I].Offset;
      Intent.Points[J].RoadHalfWidth := Actors[I].RoadWidth * 0.5;
    end;
    Manager.SetTrafficIntent(Actors[I].Handle, Intent);
  end;
end;

{ The inside participant sees the outside one exactly on the extension
  of its current heading. The two guided paths are parallel arcs. }
procedure SeparateLanesOnBend(InsideCar: Boolean; Radius, Lane: Single;
  CutCorner, ShortPath: Boolean);
var F: TFixture; A, B: Integer; Angle, T, V1, V2, Preferred: Single;
  procedure PublishArc(Index: Integer; Outbound: Boolean);
  var Intent: TTrafficIntent; I: Integer;
      Side, StartAngle, Theta, S, SignDir, Shift, R, Long: Single;
      P, D, Normal: TVector3;
  begin
    Side := Lane; StartAngle := 0; SignDir := 1;
    if not Outbound then begin
      Side := -Lane; StartAngle := Angle; SignDir := -1;
    end;
    Intent := Default(TTrafficIntent);
    Intent.Ready := True;
    Intent.DesiredSpeed := F.Actors[Index].Speed;
    Intent.Count := 58;
    if ShortPath and not Outbound then Intent.Count := 7;
    if F.Actors[Index].Kind = tpkRider then Intent.PlannedOffset := Lane;
    for I := 0 to Intent.Count - 1 do begin
      S := (I - 4) * 0.5;
      if I = 57 then S := 120;
      R := Radius - Side;
      Theta := StartAngle + SignDir * S / R;
      Long := (Theta - EnsureRange(Theta, 0, Pi/2)) * R;
      Theta := EnsureRange(Theta, 0, Pi/2);
      D := Vector3(Cos(Theta), 0, Sin(Theta));
      Normal := Vector3(-D.Z, 0, D.X);
      P := Vector3(0, 0, Radius) - Normal * Radius + D * Long;
      Shift := Side;
      if CutCorner and not Outbound then
        Shift := Side + 2 * Lane * EnsureRange(S / 3, 0, 1);
      Intent.Points[I].Distance := S;
      Intent.Points[I].RoadCenter := P;
      Intent.Points[I].Position := P + Normal * Shift;
      Intent.Points[I].RoadHalfWidth := 3.75;
      if I = 4 then begin
        F.Manager.SetRiderPose(F.Actors[Index].Handle, Intent.Points[I].Position,
          D * SignDir, 7.5, Intent.PlannedOffset, F.Actors[Index].Speed);
        F.Manager.SetRiderHeading(F.Actors[Index].Handle, D * SignDir);
        if F.Actors[Index].Kind = tpkRider then F.Manager.SetCompanyLine(F.Actors[Index].Handle, True, Lane);
      end;
    end;
    F.Manager.SetTrafficIntent(F.Actors[Index].Handle, Intent);
  end;
begin
  F := TFixture.Create;
  try
    F.Manager.SetRoad(7.5, 4000);
    Angle := ArcCos((Radius - Lane) / (Radius + Lane));
    if InsideCar then begin
      A := F.Add(Vector3(0,0,0), Vector3(1,0,0), tpkVehicle, 7);
      B := F.Add(Vector3(0,0,0), Vector3(-1,0,0), tpkRider, 5.2);
    end else begin
      B := F.Add(Vector3(0,0,0), Vector3(-1,0,0), tpkVehicle, 7);
      A := F.Add(Vector3(0,0,0), Vector3(1,0,0), tpkRider, 5.2);
    end;
    PublishArc(A, True);
    PublishArc(B, False);
    F.Manager.ResolveCrossings;
    T := F.Manager.PredictionConflictTime(F.Actors[A].Handle, F.Actors[B].Handle);
    V1 := F.Manager.TrafficLimit(F.Actors[A].Handle);
    V2 := F.Manager.TrafficLimit(F.Actors[B].Handle);
    F.Manager.Update(1/60);
    if InsideCar then Preferred := F.Manager.PlannedOffset(F.Actors[B].Handle)
    else Preferred := F.Manager.PlannedOffset(F.Actors[A].Handle);
    if ShortPath then
      Check(V1 < F.Actors[A].Speed, 'assumed clearance beyond an incomplete intent')
    else if CutCorner then begin
      Check((T>=0) and (T<1), 'missed vehicle entering the bicycle lane on a turn');
      Check(V1 < F.Actors[A].Speed, 'ignored a cut across the inner lane');
    end else begin
      Check(T<0, 'rotating the box across half a second invented contact on a bend');
      Check((V1>90) and (V2>90), 'following brake on separate curved lanes');
      Check(Abs(Preferred-Lane)<0.01, 'a tangent sent a cyclist into opposing traffic');
    end;
  finally
    F.Free;
  end;
end;

procedure EarlyAvoidanceLeavesUserAlone;
var F: TFixture; UserOffset, BotOffset: Single; Before, After: TLaneReplayState;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 5);
    F.Add(Vector3(80, 0, 0), Vector3(-1, 0, 0), tpkRider, 5);
    F.Actors[0].RoadWidth := 0;
    F.Manager.SetFreeMotion(F.Actors[0].Handle, True);
    F.Publish;
    UserOffset := F.Manager.PlannedOffset(F.Actors[0].Handle);
    Before := F.Manager.CaptureReplay;
    F.Tick(0.25);
    After := F.Manager.CaptureReplay;
    BotOffset := F.Manager.PlannedOffset(F.Actors[1].Handle);
    Check(Abs(BotOffset - F.Actors[1].Offset) > 0.5,
      'bot did not choose a lateral avoidance line 8 seconds before meeting');
    Check(Abs(F.Manager.PlannedOffset(F.Actors[0].Handle) - UserOffset) < 0.0001,
      'prediction changed the free user lane');
    Check((After[F.Actors[0].Handle].WorldPosition -
      Before[F.Actors[0].Handle].WorldPosition).Length < 0.0001,
      'prediction moved the free user');
    Check(F.Manager.RecoveryCount = 0, 'early lateral avoidance used jam recovery');
    Writeln('PASS early bot avoidance preserves free user, bot_offset=', BotOffset:0:3);
  finally F.Free end;
end;

{ Two bicycles on the same road. Keep a free strip before a few cm
  of lateral drift trigger emergency braking, including at a tunnel exit. }
procedure AdjacentRiders(Reverse, Wall, Block, OtherRoute: Boolean; Gap: Single);
var F: TFixture; A,B: Integer; Inner,Outer,X,Y: Single;
  function Rider(Offset, Z, Speed: Single): Integer;
  begin
    Result := F.Add(Vector3(-Offset,0,Z),Vector3(0,0,1),tpkRider,Speed);
    F.Actors[Result].RoadWidth := 8.7;
    F.Actors[Result].RouteKey := 55;
    F.Actors[Result].Offset := Offset;
  end;
begin
  F := TFixture.Create;
  try
    F.Manager.SetRoad(8.7,4000);
    if Wall then Outer:=3.54 else Outer:=3.32;
    Inner:=Outer-Gap;
    if Reverse then begin B:=Rider(Outer,0.55,9.92); A:=Rider(Inner,0,9.48) end
    else begin A:=Rider(Inner,0,9.48); B:=Rider(Outer,0.55,9.92) end;
    if Block then Rider(Inner-1.17,0.3,9.5);
    if OtherRoute then F.Actors[B].RouteKey:=56;
    F.Publish;
    F.Manager.Update(1/60);
    X:=F.Manager.PlannedOffset(F.Actors[A].Handle);
    Y:=F.Manager.PlannedOffset(F.Actors[B].Handle);
    WriteLn('parallel lines (reverse/wall/block/alternate) ',Reverse,' ',Wall,' ',Block,' ',OtherRoute,
      ' shift ',X-Inner:0:3,' / ',Y-Outer:0:3);
    if (Gap>1.5) or OtherRoute then begin
      Check((Abs(Inner-X)<0.001) and (Abs(Outer-Y)<0.001),'abreast unrelated line changed');
      Exit
    end;
    Check((Abs(Inner-X)<0.2) and (Abs(Outer-Y)<0.2),'large abreast correction');
    if Block then Check(Abs(Inner-X)<0.001,'pushed into parallel third rider')
    else Check(Inner-X>0.02,'no early room for inner rider');
    if Wall then Check(Abs(Outer-Y)<0.001,'pushed to edge of tunnel')
    else Check(Y-Outer>0.02,'no early room for outer rider');
  finally F.Free end;
end;

procedure TFixture.Tick(Dt: Single);
begin
  Publish;
  Manager.Update(Dt);
end;

procedure TFixture.Wait(Seconds: Single);
var I: Integer;
begin
  for I := 1 to Ceil(Seconds / 0.05) do Tick(0.05);
end;

function TFixture.Attempt(Index: Integer; Distance: Single; Commit: Boolean): TVector3;
begin
  Result := Manager.ConstrainMovement(Actors[Index].Tag, Actors[Index].Position,
    Actors[Index].Direction * Distance, Commit);
  if Commit then begin
    Actors[Index].Position := Actors[Index].Position + Result;
    Actors[Index].Travel := Actors[Index].Travel + Result.Length;
  end;
end;

procedure EarlyConflict(KindA, KindB: TTrafficParticipantKind; SpeedA, SpeedB: Single);
var F: TFixture; T, Reverse: Single;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), KindA, SpeedA);
    F.Add(Vector3((SpeedA + SpeedB) * 8, 0, 0), Vector3(-1, 0, 0), KindB, SpeedB);
    F.Tick(0.25);
    T := F.Manager.PredictionConflictTime(F.Actors[0].Handle, F.Actors[1].Handle);
    Reverse := F.Manager.PredictionConflictTime(F.Actors[1].Handle, F.Actors[0].Handle);
    Check((T >= 5) and (T <= 10), 'conflict was not found 5-10 seconds ahead');
    Check(Abs(T - Reverse) < 0.001, 'prediction depends on pair ordering');
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle), 'distant conflict enabled overlap recovery');
    Check(F.Manager.RecoveryCount = 0, 'prediction alone counted as a recovered jam');
    Writeln('PASS early prediction kinds=', Ord(KindA), '/', Ord(KindB), ' seconds=', T:0:3);
  finally F.Free end;
end;

procedure ClimbForecast;
var F:TFixture; I:Integer; T,V:Single;
begin
  { A long preview can find a real future conflict at the intended pace.
    It must not brake two already slow participants at each refresh while
    their current closing speed still leaves ample stopping distance. }
  F:=TFixture.Create;
  try
    F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,2.5);
    F.Add(Vector3(52,0,0),Vector3(-1,0,0),tpkVehicle,3.2);
    F.Actors[0].DesiredSpeed:=7;F.Actors[1].DesiredSpeed:=12;
    F.Manager.SetFreeMotion(F.Actors[0].Handle,True);
    for I:=1 to 12 do begin
      F.Tick(0.25);
      T:=F.Manager.PredictionConflictTime(F.Actors[0].Handle,F.Actors[1].Handle);
      Check((T>1) and (T<10),'lost the advance prediction');
      V:=F.Manager.TrafficLimit(F.Actors[0].Handle);
      Check(V>=2.5,'forecast of possible acceleration braked a slow rider on a clear approach');
      Check(F.Manager.TrafficLimit(F.Actors[1].Handle)>=3.2-0.001,'distant bicycle stalled an oncoming car');
      F.Actors[0].Position.X:=F.Actors[0].Position.X+2.5*0.25;
      F.Actors[1].Position.X:=F.Actors[1].Position.X-3.2*0.25;
    end;
    F.Actors[1].Position:=F.Actors[0].Position+Vector3(3.55,0,0);
    F.Tick(0.25);
    Check(F.Manager.TrafficLimit(F.Actors[0].Handle)<0.2,'close head-on blockage lost its stop');
    F.Manager.UnregisterRider(F.Actors[1].Handle);
    F.Manager.Update(1/60);
    Check(F.Manager.TrafficLimit(F.Actors[0].Handle)>5,'removed obstruction left a stale speed limit');
    Writeln('PASS long preview without repeated false braking, real stop, immediate release');
  finally F.Free end;
end;

procedure TurnedPedestrian;
var F:TFixture; Heading,Step,Turn,Accepted:TVector3;Gap:Double;
begin
  { Measured in a route replay. The walker faces diagonally while the
    cyclist passes on the left. The two measured bodies are disjoint. }
  F:=TFixture.Create;
  try
    Heading:=Vector3(0.289,0,-0.957).Normalize;
    F.Add(Vector3(0,0,0),Heading,tpkRider,3.4);
    F.Add(Vector3(1.34,0,-0.40),Vector3(0.924,0,-0.383),tpkPedestrian,0);
    F.Actors[1].WillMove:=False;F.Publish;
    Gap:=TrafficBoxClearance(-1.34,0.40,ArcTan2(Heading.Z,Heading.X),
      ArcTan2(-0.383,0.924),1.1,0.45,0.35,0.30);
    Check(Gap>0.20,'invalid passing clearance in fixture');
    Step:=F.Attempt(0,2,False);
    Check(Step.Length>1.999,'turning a pedestrian sideways blocked a clear bicycle sweep');
    Turn:=Vector3(0.305,0,-0.952).Normalize;
    Accepted:=F.Manager.ConstrainHeading(F.Actors[0].Tag,F.Actors[0].Position,Heading,Turn,False);
    Check((Turn-Accepted).Length<0.0001,'pedestrian outside the body prevented a clear steering arc');
    F.Actors[1].Position:=Heading*1.65;F.Publish;
    Step:=F.Attempt(0,2,False);
    Check(Step.Length<0.4,'rider did not stop for pedestrian directly ahead');
    Writeln('PASS diagonal roadside pedestrian and genuine contact');
  finally F.Free end;
end;

procedure IndependentPaths;
var F: TFixture;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkVehicle, 6);
    F.Add(Vector3(0, 0, 4), Vector3(1, 0, 0), tpkVehicle, 6);
    F.Add(Vector3(70, 6, 0), Vector3(-1, 0, 0), tpkRider, 4);
    F.Tick(0.25);
    Check(F.Manager.PredictionConflictTime(F.Actors[0].Handle, F.Actors[1].Handle) < 0,
      'separate parallel lane produced a conflict');
    Check(F.Manager.PredictionConflictTime(F.Actors[0].Handle, F.Actors[2].Handle) < 0,
      'separate bridge deck produced a conflict');
    Check(F.Manager.RecoveryCount = 0, 'independent paths entered recovery');
    Writeln('PASS parallel lane and separate deck');
  finally F.Free end;
end;

procedure ExactRecordedPair(FPS: Integer; ReverseOrder: Boolean);
var F: TFixture; A, B, I, J, K, OldCount: Integer; Move: TVector3;
  OriginalA, OriginalB: TVector3; Limit: Single;
begin
  F := TFixture.Create;
  try
    if ReverseOrder then begin B := 0; A := 1 end else begin A := 0; B := 1 end;
    for I := 0 to 1 do
      if I = A then F.Add(Vector3(-2020.7567138671875, 183.85653686523438, 2515.829833984375),
        Vector3(-0.17519399523735046, 0, -0.9845339059829712), tpkRider, 0)
      else F.Add(Vector3(-2021.2664794921875, 183.77938842773438, 2513.708740234375),
        Vector3(0.17419706284999847, 0, 0.9847108125686646), tpkRider, 0);
    F.Actors[A].RoadWidth := 0;
    F.Manager.SetFreeMotion(F.Actors[A].Handle, True);
    F.Actors[B].LaneDirection := Vector3(-0.1780495047569275, 0, 0.9840216040611267);
    F.Actors[B].Offset := 0.8446728587150574;
    F.Tick(1 / FPS);
    Move := F.Attempt(A, 0.02, False);
    Check(Move.Length < 0.001, 'recorded fixture no longer reproduces a blocked forward sweep');
    for I := 1 to FPS * 6 do begin
      F.Tick(1 / FPS);
      Check(not F.Manager.IsRecovering(F.Actors[A].Handle) and
        not F.Manager.IsRecovering(F.Actors[B].Handle), 'recovery began before the no-progress timeout');
    end;
    for I := 1 to FPS * 10 do F.Tick(1 / FPS);
    Check(F.Manager.IsRecovering(F.Actors[A].Handle) or F.Manager.IsRecovering(F.Actors[B].Handle),
      'already jammed recorded pair never entered recovery');
    Check(F.Manager.RecoveryCount > 0, 'jam recovery was not counted');
    Move := F.Attempt(A, 0.02, False);
    Check(Move.Length > 0.019, 'recovery did not release the actual blocked movement');
    OriginalA := F.Actors[A].Position;
    OriginalB := F.Actors[B].Position;
    { Drive the actual recorded pair through its jam. Position changes use
      the production limiter and committed collision constraint only. }
    for J := 1 to FPS * 30 do begin
      for K := 0 to 1 do begin
        Limit := Min(2, F.Manager.TrafficLimit(F.Actors[K].Handle));
        Move := F.Attempt(K, Limit / FPS, True);
        F.Actors[K].Speed := Move.Length * FPS;
      end;
      F.Tick(1 / FPS);
      if (F.Actors[A].Travel > 5) and
        not F.Manager.IsRecovering(F.Actors[A].Handle) and
        not F.Manager.IsRecovering(F.Actors[B].Handle) then Break;
    end;
    Check(F.Actors[A].Travel > 5, 'recorded pair did not physically drive out of the jam');
    Check(not F.Manager.IsRecovering(F.Actors[A].Handle) and
      not F.Manager.IsRecovering(F.Actors[B].Handle), 'recovery remained after bodies separated');
    OldCount := F.Manager.RecoveryCount;
    F.Actors[A].Position := OriginalA;
    F.Actors[B].Position := OriginalB;
    F.Actors[A].Speed := 0;
    F.Actors[B].Speed := 0;
    F.Tick(0.25);
    Check(F.Attempt(A, 0.02, False).Length < 0.001,
      'old recovered pair could overlap again without another jam timeout');
    Check(F.Manager.RecoveryCount = OldCount, 'separation did not reset the timeout');
    Writeln('PASS recorded 2.18149m jam FPS=', FPS, ' reverse=', ReverseOrder,
      ' driven_m=', F.Actors[A].Travel:0:3, ' drive_seconds=', J / FPS:0:3);
  finally F.Free end;
end;

procedure MovingPairDoesNotGhost;
var F: TFixture; I, J: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 1);
    F.Add(Vector3(2.25, 0, 0), Vector3(1, 0, 0), tpkRider, 1);
    for I := 1 to 600 do begin
      for J := 0 to 1 do F.Actors[J].Position.X := F.Actors[J].Position.X + 1 / 30;
      F.Tick(1 / 30);
      Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
        not F.Manager.IsRecovering(F.Actors[1].Handle), 'moving close convoy entered recovery');
    end;
    Check(F.Manager.RecoveryCount = 0, 'moving convoy counted as a jam');
    Writeln('PASS close moving convoy never ghosts');
  finally F.Free end;
end;

procedure Drive(F: TFixture; const Goals: array of Single; Dt: Single);
var I: Integer; Limit: Single; Move: TVector3;
begin
  for I := 0 to High(F.Actors) do F.Actors[I].DesiredSpeed := Goals[I];
  F.Tick(Dt);
  for I := 0 to High(F.Actors) do begin
    Limit := Min(Goals[I], F.Manager.TrafficLimit(F.Actors[I].Handle));
    F.Actors[I].Speed := Min(Limit, F.Actors[I].Speed + 2 * Dt);
    Move := F.Attempt(I, F.Actors[I].Speed * Dt, True);
    F.Actors[I].Speed := Move.Length / Dt;
  end;
end;

procedure FasterFollowerConvoy;
var F: TFixture; I: Integer; Delta: TVector3; Clearance: Double; TailDistance: Single;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(30, 0, 0), Vector3(1, 0, 0), tpkVehicle, 6);
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkVehicle, 10);
    TailDistance := 0;
    for I := 1 to 30 * 60 do begin
      Drive(F, [6.0, 10.0], 1 / 30);
      Delta := F.Actors[0].Position - F.Actors[1].Position;
      Clearance := TrafficBoxClearance(Delta.X, Delta.Z, 0, 0, 2.2, 0.85, 2.2, 0.85);
      Check(Clearance >= -0.0001, 'faster follower penetrated the moving leader');
      Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
        not F.Manager.IsRecovering(F.Actors[1].Handle), 'moving following convoy used overlap recovery');
      Check(F.Actors[0].Speed > 5.9, 'following prediction braked the unconstrained leader');
      if I = 30 * 40 then TailDistance := F.Actors[1].Travel;
    end;
    Check(F.Actors[1].Travel > 320, 'faster follower lost steady progress behind a 6m/s leader');
    Check(F.Actors[1].Travel - TailDistance > 110,
      'faster follower continued braking instead of matching the moving leader');
    Check(F.Manager.RecoveryCount = 0, 'moving following convoy counted as a jam');
    Writeln('PASS 60s convoy leader6 follower10 distance=', F.Actors[1].Travel:0:3,
      ' last20s=', F.Actors[1].Travel - TailDistance:0:3);
  finally F.Free end;
end;

procedure TimeSeparatedCrossingArrivals;
var F: TFixture; I, J: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(-20, 0, 0), Vector3(1, 0, 0), tpkVehicle, 5);
    F.Add(Vector3(0, 0, -90), Vector3(0, 0, 1), tpkVehicle, 5);
    for I := 1 to 30 * 40 do begin
      Drive(F, [5.0, 5.0], 1 / 30);
      for J := 0 to 1 do Check(F.Actors[J].Speed > 4.5,
        'time-separated crossing arrivals unnecessarily braked');
    end;
    for J := 0 to 1 do Check(F.Actors[J].Travel > 190,
      'time-separated crossing actor lost steady progress');
    Check(F.Manager.RecoveryCount = 0, 'time-separated crossing used overlap recovery');
    Writeln('PASS two time-separated crossing arrivals retain cruise speed');
  finally F.Free end;
end;

procedure RiderRestartsIntoGap;
var F:TFixture; Mode,Order,R,C,I:Integer; Distance,CarV:Single;
begin
  { A bicycle has stopped at the edge of a four-metre road. A car on
    its right has priority, but may be many seconds from the crossing. }
  for Order:=0 to 1 do for Mode:=0 to 5 do
  begin
    F:=TFixture.Create;
    try
      R:=Order;C:=1-R;
      Distance:=108;CarV:=7;
      if Mode=1 then Distance:=16;
      if Mode=2 then CarV:=22;
      for I:=0 to 1 do
        if I=R then F.Add(Vector3(-4,0,0),Vector3(1,0,0),tpkRider,0)
        else F.Add(Vector3(0,0,Distance),Vector3(0,0,-1),tpkVehicle,CarV);
      F.Actors[R].DesiredSpeed:=6;
      if Mode=3 then F.Actors[R].SignalControlled:=True;
      if Mode=4 then F.Actors[R].DesiredSpeed:=0.3;
      if Mode=5 then F.Add(Vector3(3.9,0,0),Vector3(1,0,0),tpkParkedVehicle,0);
      F.Tick(0.05);
      if Mode=0 then
      begin
        Check(F.Manager.JunctionLimit(F.Actors[R].Handle)>6,'distant car kept stopped rider at empty crossing');
        for I:=1 to 5*30 do
        begin
          if Order=0 then Drive(F,[6.0,7.0],1/30) else Drive(F,[7.0,6.0],1/30);
          Check(F.Actors[C].Speed>6.98,'early restart forced distant car to brake');
        end;
        Check(F.Actors[R].Travel>10,'bicycle failed to leave the empty crossing');
      end else
        Check(F.Manager.JunctionLimit(F.Actors[R].Handle)<0.2,
          'released into unsafe, signal-controlled or blocked crossing mode='+IntToStr(Mode));
    finally F.Free end;
  end;
  Writeln('PASS restart gap, near car, fast car, signal, slow rider and blocked exit in both orders');
end;

procedure FreeCarCruise;
var F: TFixture; I: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkVehicle, 8);
    F.Add(Vector3(0, 0, 5), Vector3(1, 0, 0), tpkVehicle, 8);
    for I := 1 to 30 * 30 do begin
      Drive(F, [8.0, 8.0], 1 / 30);
      Check((F.Actors[0].Speed > 7.99) and (F.Actors[1].Speed > 7.99),
        'free car cruise slowed for an independent parallel lane');
    end;
    Check((F.Actors[0].Travel > 239) and (F.Actors[1].Travel > 239),
      'free car cruise did not retain physical progress');
    Check(F.Manager.RecoveryCount = 0, 'free car cruise used overlap recovery');
    Writeln('PASS free car cruise in independent parallel lanes');
  finally F.Free end;
end;

procedure StoppedCarQueue;
var F: TFixture; I, J, Released: Integer; Move: TVector3; AllMoved: Boolean;
begin
  F := TFixture.Create;
  try
    for I := 0 to 15 do F.Add(Vector3(-I * 4.41, 0, 0), Vector3(1, 0, 0), tpkVehicle, 0);
    F.Add(Vector3(4.41, 0, 0), Vector3(-1, 0, 0), tpkVehicle, 0);
    F.Tick(0.05);
    Check(F.Attempt(0, 0.03, False).Length < 0.02, 'queue front was not blocked');
    F.Wait(6);
    Check(F.Manager.RecoveryCount = 0, 'car queue ghosted before the jam timeout');
    F.Wait(10);
    Check(F.Manager.RecoveryCount > 0, '16-car stationary queue never enabled recovery');
    Released := 0;
    for I := 0 to 15 do if F.Attempt(I, 0.2, False).Length > 0.19 then Inc(Released);
    Check(Released > 0, 'car queue recovery released no actual movement');
    { Only the named pair may overlap. The oncoming car successively
      reaches the next queued car, so a long queue needs several bounded
      recovery periods rather than one global collision exemption. }
    for J := 1 to 6000 do begin
      for I := 0 to High(F.Actors) do begin
        Move := F.Attempt(I, Min(2, F.Manager.TrafficLimit(F.Actors[I].Handle)) * 0.05, True);
        F.Actors[I].Speed := Move.Length / 0.05;
      end;
      F.Tick(0.05);
      AllMoved := True;
      for I := 0 to 15 do if F.Actors[I].Travel <= 5 then AllMoved := False;
      if AllMoved then Break;
    end;
    for I := 0 to 15 do Check(F.Actors[I].Travel > 5,
      'recovered queue did not propagate progress to car ' + IntToStr(I));
    Writeln('PASS existing 16-car jam released=', Released, ' progress_seconds=', J * 0.05:0:2);
  finally F.Free end;
end;

procedure SameDirectionQueue;
var F:TFixture;I:Integer;
begin
  F:=TFixture.Create;
  try
    for I:=0 to 3 do F.Add(Vector3(-I*4.41,0,0),Vector3(1,0,0),tpkVehicle,0);
    F.Wait(35);
    Check(F.Manager.RecoveryCount=0,'followers were allowed to drive through their stationary leader');
    Check(F.Attempt(1,0.2,False).Length<0.02,'same-lane cars lost their physical separation');
    F.Manager.UnregisterRider(F.Actors[0].Handle);
    Check(F.Attempt(1,0.2,False).Length>0.199,'follower still blocked after the lead car departed');
  finally F.Free end;
end;

procedure AngledRiderQueue(ReverseOrder: Boolean);
var F: TFixture; I,J: Integer; D,Axis,Move: TVector3; L: Single;
begin
  F:=TFixture.Create;
  try
    { Two following riders at the exit from the gap. A last steering
      correction left their bodies 38.5 degrees apart on the same road. }
    Axis:=Vector3(-0.37431467,0,-0.92730182);
    for I:=0 to 3 do
    begin
      if ReverseOrder then J:=3-I else J:=I;
      case J of
        0: F.Add(Vector3(3765.9753,174.15,6058.8457),Vector3(-0.370844,0,-0.928695),tpkRider,0);
        1: F.Add(Vector3(3766.9399,174.15,6061.1519),Vector3(-0.395365,0,-0.918524),tpkRider,0);
        2: F.Add(Vector3(3767.8911,174.15,6063.4634),Vector3(-0.423298,0,-0.905990),tpkRider,0);
        3: F.Add(Vector3(3769.2512,174.15,6065.6099),Vector3(-0.895091,0,-0.445884),tpkRider,0);
      end;
      F.Actors[I].LaneDirection:=Axis;
    end;
    F.Wait(50);
    Check(F.Manager.RecoveryCount=0,'steered queue treated as opposing traffic at the 12 second timeout');
    for I:=0 to 3 do F.Actors[I].Direction:=Axis;
    for J:=1 to 400 do
    begin
      F.Tick(0.05);
      for I:=0 to 3 do
      begin
        L:=Min(1.0,F.Manager.TrafficLimit(F.Actors[I].Handle));
        Move:=F.Attempt(I,L*0.05,True);
        F.Actors[I].Speed:=Move.Length/0.05;
      end;
      for I:=1 to 3 do
      begin
        D:=F.Actors[I-1].Position-F.Actors[I].Position;
        if ReverseOrder then D:=-D;
        Check(TVector3.DotProduct(D,Axis)>2.10,'riders merged while restarting a queue');
      end;
    end;
    for I:=0 to 3 do Check(F.Actors[I].Travel>5,'steered queue never restarted');
    Writeln('PASS angled rider queue reverse=',ReverseOrder);
  finally F.Free end;
end;

procedure RecordedRiderQueue(ReverseOrder,Overlapping:Boolean);
var F:TFixture; I,J,Front,Back:Integer; Axis,Delta,Move:TVector3; Limit:Single;
begin
  F:=TFixture.Create;
  try
    if ReverseOrder then Front:=1 else Front:=0;
    Back:=1-Front;
    { Waiting at a crossing just beyond a narrow exit. Both riders want
      to continue. Only the front one has to yield to crossing traffic. }
    for I:=0 to 1 do
      if I=Front then
        F.Add(Vector3(3765.97,174.15,6058.85),Vector3(-0.370,0,-0.929),tpkRider,0)
      else
        F.Add(Vector3(3766.93,174.25,6061.16),Vector3(-0.375,0,-0.927),tpkRider,0);
    Axis:=F.Actors[Front].Direction;
    if Overlapping then F.Actors[Back].Position:=F.Actors[Front].Position-Axis*0.4;
    F.Wait(20);
    if not Overlapping then
    begin
      Check(F.Manager.RecoveryCount=0,'parallel waiting riders incorrectly released as an opposing jam');
      Check(F.Attempt(Back,1,False).Length<0.5,'follower could pass through the waiting leader');
    end;
    for J:=1 to 400 do
    begin
      for I:=0 to 1 do
      begin
        Limit:=Min(1.0,F.Manager.TrafficLimit(F.Actors[I].Handle));
        Move:=F.Attempt(I,Limit*0.05,True);
        F.Actors[I].Speed:=Move.Length/0.05;
      end;
      F.Tick(0.05);
      Delta:=F.Actors[Front].Position-F.Actors[Back].Position;
      Check(TVector3.DotProduct(Delta,Axis)>0,'rear rider overtook through leader');
      if not Overlapping then Check(Delta.Length>2.16,'physical queue separation collapsed');
      if F.Actors[Back].Travel>5 then Break;
    end;
    Check(F.Actors[Back].Travel>5,'rider queue never restarted');
    Check((Delta.Length>2.16)and not F.Manager.IsRecovering(F.Actors[Back].Handle),
      'two riders remained coupled at identical speed');
    Writeln('PASS rider queue reverse=',ReverseOrder,' overlap=',Overlapping);
  finally F.Free end;
end;

procedure RedQueueDoesNotGhost;
var F: TFixture; I: Integer;
begin
  F := TFixture.Create;
  try
    for I := 0 to 2 do F.Add(Vector3(-I * 4.41, 0, 0), Vector3(1, 0, 0), tpkVehicle, 0);
    F.Actors[0].WillMove := False;
    F.Actors[0].SignalControlled := True;
    F.Wait(20);
    Check(F.Manager.RecoveryCount = 0, 'red-light queue enabled overlap recovery');
    for I := 0 to 2 do Check(not F.Manager.IsRecovering(F.Actors[I].Handle),
      'red-light queue actor entered recovery');
    Check(F.Attempt(1, 0.1, False).Length < 0.02,
      'rear car could ghost through a car waiting for a red light');
    Writeln('PASS red-light readiness propagates through a three-car queue');
  finally F.Free end;
end;

procedure ExclusiveQueueWaitsForMovingOwner;
const Key: QWord = 731229;
var F: TFixture; I: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 20), Vector3(0, 0, 1), tpkRider, 2);
    F.Add(Vector3(0, 0, -10), Vector3(0, 0, 1), tpkRider, 0);
    F.Add(Vector3(0, 0, -12.21), Vector3(0, 0, 1), tpkRider, 0);
    F.Manager.SetNarrowPassage(F.Actors[0].Handle, Key, True, True, -20, True);
    F.Manager.SetNarrowPassage(F.Actors[1].Handle, Key, True, False, 10, True);
    F.Manager.SetNarrowPassage(F.Actors[2].Handle, Key, True, False, 12.21, True);
    for I := 1 to 400 do begin
      F.Actors[0].Position.Z := F.Actors[0].Position.Z + 0.1;
      F.Tick(0.05);
      Check(not F.Manager.IsRecovering(F.Actors[1].Handle) and
        not F.Manager.IsRecovering(F.Actors[2].Handle),
        'queue waiting for a moving exclusive-passage owner enabled overlap recovery');
    end;
    Check(F.Manager.RecoveryCount = 0, 'legitimate exclusive wait counted as a jam');
    Check(F.Attempt(2, 0.1, False).Length < 0.02,
      'exclusive queue rear could overlap the waiting front rider');
    Writeln('PASS exclusive-passage queue remains solid while its owner makes progress');
  finally F.Free end;
end;

procedure ThirdParticipantRemainsSolid;
var F: TFixture; Move: TVector3;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(2.18, 0, 0), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'third participant fixture never recovered');
    Check(F.Attempt(0, 0.02, False).Length > 0.019, 'named recovery peer was not released');
    F.Add(Vector3(6, 0, 0), Vector3(1, 0, 0), tpkParkedVehicle, 0);
    F.Publish;
    Move := F.Attempt(0, 10, False);
    Check((Move.Length > 2) and (Move.Length < 2.71),
      'recovery disabled collision against an unrelated third participant');
    Check(not F.Manager.IsRecovering(F.Actors[2].Handle), 'third participant inherited the pair exemption');
    Writeln('PASS named pair recovery keeps unrelated parked body solid');
  finally F.Free end;
end;

procedure RecoveryKeepsGroundLease;
var F: TFixture; Ground: TGround; Actor: TPhysicsActor; State: TPhysicsState;
  Path: TGamePath; Physics: TKinematicActorPhysics; Debug: TPhysicsDebug;
  Input: TAgentControlInput; I: Integer; StartZ: Single;
begin
  F := TFixture.Create;
  Ground := TGround.Create;
  Actor := TPhysicsActor.Create;
  State := TPhysicsState.Create;
  Path := TGamePath.Create;
  Debug := TPhysicsDebug.Create;
  Physics := nil;
  Actor.Transform := TCastleTransform.Create(nil);
  try
    F.Add(Vector3(0, 100, 0), Vector3(0, 0, 1), tpkRider, 0);
    F.Add(Vector3(0, 100, 2.18), Vector3(0, 0, -1), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'ground fixture never recovered');
    Path.LoadFromMemory([Vector3(0, 0, 0), Vector3(0, 0, 10000)], [4, 4]);
    Path.CarrotWobbleEnabled := False;
    Ground.Available := True;
    State.GroundQuery := @Ground.Query;
    State.PhysicsLOD := plFull;
    State.ShadowPlaneWanted := False;
    State.AvatarMass := 85;
    Input.Reset;
    Input.WantsAutoMove := True;
    Input.DesiredPowerWatts := 250;
    Physics := TKinematicActorPhysics.Create(Actor, State, Path, Debug, @Input);
    Physics.Initialize;
    Physics.InitializeAtStart(100);
    Physics.StartMoving;
    Physics.UpdateVisualGroundPlacement(1 / 60);
    Check(Physics.GroundPlacementValid, 'ground fixture did not establish a real spatial lease');
    State.TrafficTag := F.Actors[0].Tag;
    State.TrafficMoveConstraint := @F.Manager.ConstrainMovement;
    State.TrafficSpeedLimit := 100;
    State.CurrentSpeed := 4;
    StartZ := State.WorldPosition.Z;
    Ground.Available := False;
    for I := 1 to 600 do begin
      Physics.FixedStep(1 / 60);
      F.Actors[0].Position := State.WorldPosition;
      F.Tick(1 / 60);
    end;
    Check(State.WorldPosition.Z - StartZ > 0.5, 'named peer still blocked actual production physics');
    Check(State.WorldPosition.Z - StartZ <= 1.5001,
      'jam recovery allowed production physics beyond the missing-ground lease');
    Check(Physics.GroundLeaseLimitedSteps > 100, 'ground hold was bypassed during jam recovery');
    Check(Physics.GroundLeaseRejectedMeters > 0, 'ground rejected displacement was not recorded');
    Writeln('PASS actual kinematic physics preserves missing-ground lease during recovery');
  finally
    Physics.Free;
    Debug.Free;
    Actor.Transform.Free;
    Actor.Free;
    State.Free;
    Path.Free;
    Ground.Free;
    F.Free;
  end;
end;

procedure UnregisterResetsPair;
var F: TFixture; OldHandle, NewHandle, I: Integer; NewTag: TObject;
begin
  F := TFixture.Create;
  NewTag := TObject.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(2.18, 0, 0), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.RecoveryCount > 0, 'unregister fixture never recovered');
    OldHandle := F.Actors[1].Handle;
    F.Manager.UnregisterRider(OldHandle);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle), 'unregister retained an ignored pair');
    Check(F.Manager.PredictionConflictTime(F.Actors[0].Handle, OldHandle) < 0,
      'unregister retained prediction data');
    NewHandle := F.Manager.RegisterRider(NewTag);
    F.Manager.SetParticipantShape(NewHandle, tpkRider, 1.1, 0.45, 1.8);
    F.Manager.SetRiderPose(NewHandle, Vector3(100, 0, 0), Vector3(1, 0, 0), 4, 0, 0);
    { Do not publish the removed actor into its potentially reused handle. }
    for I := 1 to 8 do F.Manager.Update(0.05);
    Check(not F.Manager.IsRecovering(NewHandle), 'reused slot inherited recovery');
    Check(F.Manager.PredictionConflictTime(F.Actors[0].Handle, NewHandle) < 0,
      'reused slot inherited an old prediction');
    Writeln('PASS unregister and handle reuse reset prediction/recovery');
  finally F.Free; NewTag.Free end;
end;

procedure ReadinessLossCancelsClearRecovery;
var F: TFixture; Count: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(2.18, 0, 0), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'readiness-loss fixture never recovered');
    Count := F.Manager.RecoveryCount;
    { Clear of penetration but still inside the normal recovery release
      margin: readiness loss must remove the temporary pair exemption. }
    F.Actors[1].Position.X := 2.4;
    F.Actors[1].WillMove := False;
    F.Actors[1].SignalControlled := True;
    F.Tick(0.25);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle),
      'readiness loss retained a recovery exemption outside overlap');
    Check(F.Attempt(0, 0.3, False).Length < 0.21,
      'new intentional wait did not restore ordinary collision clipping');
    F.Wait(20);
    Check(F.Manager.RecoveryCount = Count, 'intentional wait restarted recovery after readiness loss');
    Writeln('PASS readiness loss outside overlap removes recovery exemption');
  finally F.Free end;
end;

procedure ReactivationStartsFreshTimeout;
var F: TFixture; Count: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(2.18, 0, 0), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'reactivation fixture never recovered');
    Count := F.Manager.RecoveryCount;
    F.Manager.SetRiderActive(F.Actors[1].Handle, False);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle), 'deactivation retained a recovery pair');
    F.Manager.SetRiderActive(F.Actors[1].Handle, True);
    F.Tick(0.25);
    F.Wait(6);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle), 'reactivation reused the old stall timeout');
    Check(F.Manager.RecoveryCount = Count, 'reactivation immediately restarted recovery');
    F.Wait(7);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle) and
      F.Manager.IsRecovering(F.Actors[1].Handle), 'reactivated genuine jam did not recover after a fresh timeout');
    Check(F.Manager.RecoveryCount = Count + 1, 'reactivated jam did not record exactly one new recovery');
    Writeln('PASS deactivation clears pair and reactivation waits for a fresh timeout');
  finally F.Free end;
end;

procedure RecordedPairProductionPhysics;
var F: TFixture; Actors: array[0..1] of TPhysicsActor;
  States: array[0..1] of TPhysicsState; Paths: array[0..1] of TGamePath;
  Physics: array[0..1] of TKinematicActorPhysics; Debug: array[0..1] of TPhysicsDebug;
  Inputs: array[0..1] of TAgentControlInput; Cursor: TPathPosition;
  I, Step: Integer; Start: TVector3; SawRecovery: Boolean;
begin
  F := TFixture.Create;
  FillChar(Actors, SizeOf(Actors), 0);
  FillChar(States, SizeOf(States), 0);
  FillChar(Paths, SizeOf(Paths), 0);
  FillChar(Physics, SizeOf(Physics), 0);
  FillChar(Debug, SizeOf(Debug), 0);
  try
    F.Add(Vector3(-2020.7567138671875, 183.85653686523438, 2515.829833984375),
      Vector3(-0.17519399523735046, 0, -0.9845339059829712), tpkRider, 0);
    F.Add(Vector3(-2021.2664794921875, 183.77938842773438, 2513.708740234375),
      Vector3(0.17419706284999847, 0, 0.9847108125686646), tpkRider, 0);
    F.Actors[0].RoadWidth := 0;
    F.Actors[1].LaneDirection := Vector3(-0.1780495047569275, 0, 0.9840216040611267);
    F.Actors[1].Offset := 0.8446728587150574;
    F.Manager.SetFreeMotion(F.Actors[0].Handle, True);
    Start := F.Actors[0].Position;
    for I := 0 to 1 do begin
      Actors[I] := TPhysicsActor.Create;
      Actors[I].Transform := TCastleTransform.Create(nil);
      States[I] := TPhysicsState.Create;
      Paths[I] := TGamePath.Create;
      Debug[I] := TPhysicsDebug.Create;
      { Recorded positions/headings and powers are real. The two straight
        paths and ground-free CPU environment are synthetic: this is not
        a restoration of the original OSM scene, route or random state. }
      Paths[I].LoadFromMemory([F.Actors[I].Position - F.Actors[I].Direction * 20,
        F.Actors[I].Position + F.Actors[I].Direction * 200], [4, 4]);
      Paths[I].CarrotWobbleEnabled := False;
      States[I].PhysicsLOD := plMinimal;
      States[I].ShadowPlaneWanted := False;
      States[I].AvatarMass := 95;
      States[I].LaneOffsetExternal := True;
      Inputs[I].Reset;
      Inputs[I].WantsAutoMove := True;
      if I = 0 then Inputs[I].DesiredPowerWatts := 276.9864807128906
      else Inputs[I].DesiredPowerWatts := 206.53756713867188;
      F.Actors[I].DesiredSpeed := Sqrt(Inputs[I].DesiredPowerWatts / 5);
      Physics[I] := TKinematicActorPhysics.Create(Actors[I], States[I], Paths[I], Debug[I], @Inputs[I]);
      Physics[I].Initialize;
      Physics[I].InitializeAtStart(F.Actors[I].Position.Y);
      Physics[I].StartMoving;
      Cursor.Segment := 0;
      Cursor.T := 20 / 220;
      Paths[I].Position := Cursor;
      States[I].WorldPosition := F.Actors[I].Position;
      States[I].PrevWorldPosition := F.Actors[I].Position;
      States[I].ForwardDir := F.Actors[I].Direction;
      States[I].CurrentYawRad := ArcTan2(F.Actors[I].Direction.Z, F.Actors[I].Direction.X);
      States[I].CurrentSpeed := 0;
      States[I].FreeTravel := I = 0;
      States[I].TrafficTag := F.Actors[I].Tag;
      States[I].TrafficMoveConstraint := @F.Manager.ConstrainMovement;
      States[I].TrafficHeadingConstraint := @F.Manager.ConstrainHeading;
      Actors[I].Transform.Translation := States[I].WorldPosition;
      Actors[I].Transform.Direction := States[I].ForwardDir;
    end;
    SawRecovery := False;
    for Step := 1 to 60 * 45 do begin
      F.Tick(1 / 60);
      SawRecovery := SawRecovery or F.Manager.IsRecovering(F.Actors[0].Handle);
      for I := 0 to 1 do begin
        States[I].TrafficSpeedLimit := Min(2, F.Manager.TrafficLimit(F.Actors[I].Handle));
        Physics[I].FixedStep(1 / 60);
        F.Actors[I].Position := States[I].WorldPosition;
        F.Actors[I].Direction := States[I].ForwardDir;
        F.Actors[I].Speed := States[I].CurrentSpeed;
      end;
      if Step = 60 * 6 then Check((States[0].WorldPosition - Start).Length < 0.01,
        'recorded production fixture did not initially reproduce a stationary jam');
      if (States[0].CumulativeDistance > 5) and
        not F.Manager.IsRecovering(F.Actors[0].Handle) then Break;
    end;
    Check(SawRecovery and (F.Manager.RecoveryCount > 0),
      'recorded production physics never activated jam recovery');
    Check(States[0].CumulativeDistance > 5,
      'recorded free primary could not drive out through actual kinematic fixed steps');
    Check((States[0].WorldPosition - Start).Length > 4.9,
      'recorded production odometer advanced without physical displacement');
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle),
      'recorded production recovery remained after the actual drive-out');
    Writeln('PASS recorded free primary and route bot through actual kinematic physics',
      ' synthetic_paths=True distance=', States[0].CumulativeDistance:0:3,
      ' seconds=', Step / 60:0:3);
  finally
    for I := 0 to 1 do begin
      Physics[I].Free;
      Debug[I].Free;
      Paths[I].Free;
      States[I].Free;
      if Actors[I] <> nil then Actors[I].Transform.Free;
      Actors[I].Free;
    end;
    F.Free;
  end;
end;

procedure EllipseSeparationRestoresCollision;
var F: TFixture; Direct, Reverse, Box: Double;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(1.6, 0, 0.6), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'ellipse separation fixture never recovered');
    { Both bodies make some progress, ending with clear ellipses while
      the corners of their conservative enclosing boxes still overlap. }
    F.Actors[0].Position.X := 0.6;
    F.Actors[1].Position := Vector3(2.2, 0, 0.7);
    TrafficPairClearance(1.6, 0.7, 0, Pi, Direct, Reverse);
    Box := TrafficBoxClearance(1.6, 0.7, 0, Pi, 1.1, 0.45, 1.1, 0.45);
    Check((Direct > 0.1) and (Reverse > 0.1) and (Box < 0),
      'ellipse-clear/box-overlap separation fixture is invalid');
    F.Tick(0.25);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle),
      'clear rider ellipses retained recovery because their box corners overlap');
    Check(F.Attempt(0, 0.5, False).Length < 0.3,
      'ellipse separation did not restore ordinary collision clipping');
    Writeln('PASS clear ellipses restore collision while enclosing box corners still overlap');
  finally F.Free end;
end;

procedure PartialProgressThenStallExpires;
var F: TFixture; Direct, Reverse: Double; Count: Integer;
begin
  F := TFixture.Create;
  try
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
    F.Add(Vector3(1.6, 0, 0.6), Vector3(-1, 0, 0), tpkRider, 0);
    F.Wait(16);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle), 'partial progress fixture never recovered');
    Count := F.Manager.RecoveryCount;
    { 20cm exceeds the recent-progress threshold but does not complete
      the normal 50cm release distance. The exemption must still expire
      if the now-clear pair makes no further progress for eight seconds. }
    F.Actors[0].Position.Z := -0.2;
    TrafficPairClearance(1.6, 0.8, 0, Pi, Direct, Reverse);
    Check((Direct > 0) and (Reverse > 0), 'partial progress did not clear the actual bodies');
    F.Tick(0.25);
    F.Wait(6);
    Check(F.Manager.IsRecovering(F.Actors[0].Handle),
      'partial progress did not start a fresh bounded recovery window');
    F.Wait(3);
    Check(not F.Manager.IsRecovering(F.Actors[0].Handle) and
      not F.Manager.IsRecovering(F.Actors[1].Handle),
      'partial progress left a permanent recovery exemption after another stall');
    Check(F.Manager.RecoveryCount = Count, 'timed-out pair immediately started another exemption');
    Check(F.Attempt(0, 1, False).Length < 0.7,
      'recovery timeout did not restore ordinary collision clipping');
    Writeln('PASS 20cm partial progress then eight-second stall expires recovery');
  finally F.Free end;
end;

procedure RecoveryBlinkTiming(FPS: Integer; Kind: TTrafficParticipantKind);
var F: TFixture; Dt, Gap, LimitA, LimitB: Single; Clock, Phase: Double;
  Before, After: TLaneReplayState; I, J, K, A, B, Count, Recoveries,
  VisibleFrames, HiddenFrames, Transitions: Integer; Visible, Previous: Boolean;
  MoveBefore, MoveAfter: TVector3;
begin
  F := TFixture.Create;
  try
    case Kind of
      tpkRider: Gap := 2.18;
      tpkPedestrian: Gap := 0.68;
      else Gap := 4.38;
    end;
    F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), Kind, 0);
    F.Add(Vector3(Gap, 0, 0), Vector3(-1, 0, 0), Kind, 0);
    F.Add(Vector3(200, 0, 0), Vector3(1, 0, 0), tpkParkedVehicle, 0);
    A := F.Actors[0].Handle;
    B := F.Actors[1].Handle;
    Check(F.Manager.RecoveryModelVisible(A) and F.Manager.RecoveryModelVisible(B),
      'ordinary participants blinked before recovery');
    Dt := 1 / FPS;
    Clock := 0;
    for I := 1 to FPS * 16 do begin
      F.Tick(Dt);
      Clock := Clock + Dt;
      if F.Manager.IsRecovering(A) then Break;
    end;
    Check(F.Manager.IsRecovering(A) and F.Manager.IsRecovering(B),
      'blink timing fixture never recovered');
    Before := F.Manager.CaptureReplay;
    Check(Abs(Before[A].RecoverySince - Before[B].RecoverySince) < 1e-9,
      'recovery pair did not share one phase origin');
    Check(F.Manager.RecoveryModelVisible(A) and F.Manager.RecoveryModelVisible(B),
      'recovery did not begin with a visible model');
    VisibleFrames := 0;
    HiddenFrames := 0;
    Transitions := 0;
    Previous := True;
    for I := 0 to FPS * 3 do begin
      if I > 0 then begin F.Tick(Dt); Clock := Clock + Dt end;
      LimitA := F.Manager.TrafficLimit(A);
      LimitB := F.Manager.TrafficLimit(B);
      MoveBefore := F.Attempt(0, 0.02, False);
      Before := F.Manager.CaptureReplay;
      Count := F.Manager.RiderCount;
      Recoveries := F.Manager.RecoveryCount;
      Visible := F.Manager.RecoveryModelVisible(A);
      Check(Visible = F.Manager.RecoveryModelVisible(B), 'pair blink phases diverged');
      Phase := Frac((Clock - Before[A].RecoverySince) * 2);
      { The query is specified in simulation time. Avoid asserting at a
        floating-point representation of the 64% transition itself. }
      if Abs(Phase - 0.64) > 0.0001 then
        Check(Visible = (Phase < 0.64), 'blink timing did not follow 320ms visible / 180ms hidden');
      if Visible then Inc(VisibleFrames) else Inc(HiddenFrames);
      if Visible <> Previous then Inc(Transitions);
      Previous := Visible;
      for J := 1 to 20 do begin
        Check(F.Manager.RecoveryModelVisible(A) = Visible, 'read-only blink query advanced its phase');
        Check(F.Manager.RecoveryModelVisible(B) = Visible, 'repeated pair query changed its phase');
        Check(F.Manager.RecoveryModelVisible(F.Actors[2].Handle), 'unrelated participant blinked');
        Check(F.Manager.RecoveryModelVisible(-1) and
          F.Manager.RecoveryModelVisible(F.Manager.RiderCount + 100), 'invalid handle was hidden');
      end;
      After := F.Manager.CaptureReplay;
      Check((F.Manager.RiderCount = Count) and (F.Manager.RecoveryCount = Recoveries),
        'blink query changed registration or recovery count');
      for K := 0 to High(Before) do begin
        Check((Before[K].WorldPosition - After[K].WorldPosition).Length = 0,
          'blink query changed a physical position');
        Check((Before[K].CollisionDir - After[K].CollisionDir).Length = 0,
          'blink query changed a physical heading');
        Check((Before[K].Speed = After[K].Speed) and (Before[K].Active = After[K].Active) and
          (Before[K].Tag = After[K].Tag), 'blink query changed speed or participant identity');
        Check((Before[K].RecoveryActive = After[K].RecoveryActive) and
          (Before[K].RecoveryPeer = After[K].RecoveryPeer) and
          (Before[K].RecoverySince = After[K].RecoverySince), 'blink query changed the collision exemption');
      end;
      Check((F.Manager.TrafficLimit(A) = LimitA) and (F.Manager.TrafficLimit(B) = LimitB),
        'blink query changed a physical speed limit');
      MoveAfter := F.Attempt(0, 0.02, False);
      Check((MoveBefore - MoveAfter).Length = 0, 'blink query changed accepted physical movement');
      Check(MoveAfter.Length > 0.019, 'hidden or visible phase disabled the named recovery exemption');
    end;
    Check((VisibleFrames > 0) and (HiddenFrames > 0) and (Transitions >= 10),
      'three-second recovery did not show several full blink cycles');
    Writeln('PASS recovery model timing/read-only FPS=', FPS, ' kind=', Ord(Kind),
      ' visible_frames=', VisibleFrames, ' hidden_frames=', HiddenFrames,
      ' transitions=', Transitions);
  finally F.Free end;
end;

procedure RecoveryBlinkLifecycle;
var F: TFixture; Mode, I, OldHandle, NewHandle: Integer; NewTag: TObject;
begin
  for Mode := 0 to 2 do begin
    F := TFixture.Create;
    NewTag := TObject.Create;
    try
      F.Add(Vector3(0, 0, 0), Vector3(1, 0, 0), tpkRider, 0);
      F.Add(Vector3(2.18, 0, 0), Vector3(-1, 0, 0), tpkRider, 0);
      F.Add(Vector3(200, 0, 0), Vector3(1, 0, 0), tpkParkedVehicle, 0);
      F.Wait(16);
      for I := 1 to 20 do begin
        if not F.Manager.RecoveryModelVisible(F.Actors[0].Handle) then Break;
        F.Tick(0.05);
      end;
      Check(not F.Manager.RecoveryModelVisible(F.Actors[0].Handle) and
        not F.Manager.RecoveryModelVisible(F.Actors[1].Handle),
        'blink lifecycle fixture did not reach a hidden phase');
      OldHandle := F.Actors[1].Handle;
      case Mode of
        0: begin
          F.Attempt(0, 8, True);
          F.Tick(0.25);
        end;
        1: F.Manager.UnregisterRider(OldHandle);
        2: F.Manager.SetRiderActive(OldHandle, False);
      end;
      Check(not F.Manager.IsRecovering(F.Actors[0].Handle), 'blink lifecycle fixture retained recovery');
      Check(F.Manager.RecoveryModelVisible(F.Actors[0].Handle) and
        F.Manager.RecoveryModelVisible(OldHandle),
        'recovery exit/removal/deactivation retained a hidden model');
      if Mode = 1 then begin
        NewHandle := F.Manager.RegisterRider(NewTag);
        Check(NewHandle = OldHandle, 'blink reuse fixture did not reuse the removed slot');
        F.Manager.SetParticipantShape(NewHandle, tpkRider, 1.1, 0.45, 1.8);
        F.Manager.SetRiderPose(NewHandle, Vector3(100, 0, 0), Vector3(1, 0, 0), 4, 0, 0);
        Check(F.Manager.RecoveryModelVisible(NewHandle), 'reused participant inherited a hidden phase');
      end;
      Writeln('PASS recovery blink immediately visible after lifecycle mode=', Mode);
    finally F.Free; NewTag.Free end;
  end;
end;

begin
  try
    SeparateLanesOnBend(False, 7.0, 1.65, False, False);
    SeparateLanesOnBend(True, 7.0, 1.65, False, False);
    SeparateLanesOnBend(False, 5.0, 1.30, False, False);
    SeparateLanesOnBend(True, 5.0, 1.30, False, False);
    SeparateLanesOnBend(False, 19.0, 1.65, False, False);
    SeparateLanesOnBend(False, 7.0, 1.65, True, False);
    SeparateLanesOnBend(False, 7.0, 1.65, False, True);
    EarlyConflict(tpkRider, tpkRider, 5, 5);
    EarlyConflict(tpkRider, tpkVehicle, 5, 8);
    EarlyConflict(tpkPedestrian, tpkVehicle, 1.4, 8);
    EarlyAvoidanceLeavesUserAlone;
    IndependentPaths;
    ExactRecordedPair(10, False);
    ExactRecordedPair(30, True);
    ExactRecordedPair(144, False);
    MovingPairDoesNotGhost;
    TurnedPedestrian;
    AdjacentRiders(False,False,False,False,1.14);
    AdjacentRiders(True,False,False,False,1.14);
    AdjacentRiders(False,True,False,False,1.14);
    AdjacentRiders(False,False,True,False,1.14);
    AdjacentRiders(True,False,True,False,1.14);
    AdjacentRiders(False,False,False,False,1.6);
    AdjacentRiders(False,False,False,True,1.14);
    ClimbForecast;
    FasterFollowerConvoy;
    TimeSeparatedCrossingArrivals;
    RiderRestartsIntoGap;
    FreeCarCruise;
    StoppedCarQueue;
    SameDirectionQueue;
    AngledRiderQueue(False);
    AngledRiderQueue(True);
    RecordedRiderQueue(False,False);
    RecordedRiderQueue(True,False);
    RecordedRiderQueue(False,True);
    RecordedRiderQueue(True,True);
    RedQueueDoesNotGhost;
    ExclusiveQueueWaitsForMovingOwner;
    ThirdParticipantRemainsSolid;
    RecoveryKeepsGroundLease;
    UnregisterResetsPair;
    ReadinessLossCancelsClearRecovery;
    ReactivationStartsFreshTimeout;
    RecordedPairProductionPhysics;
    EllipseSeparationRestoresCollision;
    PartialProgressThenStallExpires;
    RecoveryBlinkTiming(10, tpkRider);
    RecoveryBlinkTiming(30, tpkRider);
    RecoveryBlinkTiming(144, tpkRider);
    RecoveryBlinkTiming(30, tpkVehicle);
    RecoveryBlinkTiming(30, tpkPedestrian);
    RecoveryBlinkLifecycle;
    Writeln('PASS TrafficPredictionTests checks=', Checks);
  except
    on E: Exception do begin Writeln('FAIL ', E.Message); Halt(1) end;
  end;
end.

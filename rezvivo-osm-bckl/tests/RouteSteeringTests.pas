program RouteSteeringTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, CastleTransform, GamePhysicalAgent, GamePath,
  GamePhysicsCommon, GameAgentControllers;
type
  TGround = class
    function Query(X,Z,ReferenceY: Single; out Y: Single): Boolean;
  end;

function TGround.Query(X,Z,ReferenceY: Single; out Y: Single): Boolean;
begin Y:=0; Result:=True end;

procedure RideCircularLane(Path: TGamePath; const Radius,Lane: Single);
var
  Rider: TPhysicalAgent;
  Ground: TGround;
  Control: TPowerController;
  Step: Integer;
  Position: TVector3;
begin
  Rider:=TPhysicalAgent.Create(nil);
  Ground:=TGround.Create;
  try
    Path.CopyTo(Rider.Path);
    Rider.Path.CarrotWobbleEnabled:=False;
    Rider.Actor.Transform:=TCastleTransform.Create(nil);
    Rider.State.GroundQuery:=@Ground.Query;
    Rider.State.PhysicsLOD:=plMinimal;
    Rider.RecreatePhysics(pmKinematicCurrent);
    Rider.InitializeAtStart;
    Rider.State.CurrentSpeed:=12;
    Rider.State.LaneOffsetExternal:=True;
    Rider.State.LaneOffset:=Lane;
    Control:=TPowerController.Create;
    Control.SetDesiredPower(450);
    Control.SetAutoMove(True);
    Rider.SetController(Control);
    for Step:=1 to 60*30 do begin
      Rider.UpdateOffline(1/60,1/60,4);
      Position:=Rider.State.WorldPosition;
      if Abs(Hypot(Position.X,Position.Z)-Radius)>2.75 then
        raise Exception.CreateFmt('bicycle left the 5.5 m road on lane %.1f', [Lane]);
    end;
    if Rider.State.CumulativeDistance<2*Pi*Radius then
      raise Exception.Create('bicycle did not finish a lap of the bend');
  finally
    Rider.Actor.Transform.Free;
    Rider.Free;
    Ground.Free;
  end;
end;

procedure SampledBend(const Count: Integer);
const Radius = 24.0;
var
  Path, ReversePath: TGamePath;
  Points: array of TVector3;
  Widths: array of Single;
  Pos: TPathPosition;
  Angle, LimitSquared: Double;
  I: Integer;

  function TargetDistance(const Lane:Single):Single;
  var Tangent,World: TVector3;
  begin
    Tangent:=Path.FollowDirectionXZ(Pos);
    World:=Path.RoadCenterAt(Pos)+Vector3(-Tangent.Z,0,Tangent.X)*Lane;
    Path.Position:=Pos;
    Path.GetSmartRouteDirection(World,7.0,1/60,Lane,True);
    Result:=(Path.LastCarrotWorld-World).Length;
  end;
begin
  Path:=TGamePath.Create;
  ReversePath:=TGamePath.Create;
  try
    SetLength(Points,Count+1);
    SetLength(Widths,Count+1);
    for I:=0 to Count-1 do begin
      Angle:=2*Pi*(I+0.22*Sin(I*Pi/2))/Count;
      Points[I]:=Vector3(Radius*Cos(Angle),0,Radius*Sin(Angle));
      Widths[I]:=5.5;
    end;
    Points[Count]:=Points[0]; { the island mesh repeats its first point }
    Widths[Count]:=Widths[0];
    Path.LoadFromMemory(Points,Widths);
    Path.CopyTo(ReversePath,True);
    for I:=0 to Count do begin
      Pos.Segment:=I;
      Pos.T:=0.4;
      LimitSquared:=Path.BendSpeedSquaredAt(Pos);
      if (LimitSquared>RouteComfortLateralAccel*Radius*1.02) or
         (LimitSquared<RouteComfortLateralAccel*Radius*0.55) then
        raise Exception.CreateFmt('bend sampled at %d points, segment %d: speed cap %.2f m/s',
          [Count,I,Sqrt(LimitSquared)]);
      if Abs(ReversePath.BendSpeedSquaredAt(Path.ReversedPosition(Pos))-LimitSquared)>
        0.1*RouteComfortLateralAccel*Radius then
        raise Exception.Create('bend speed depends on direction of travel');
    end;
    if Count=192 then begin
      Pos.Segment:=0;Pos.T:=0.4;
      Path.CarrotWobbleEnabled:=False;
      Path.CarrotYOffset:=0;
      if (TargetDistance(0)<6.5) or (TargetDistance(-2.35)>5.5) or
         (TargetDistance(2.35)>5.5) then
        raise Exception.Create('look-ahead must shorten near either edge of a bend');
      RideCircularLane(Path,Radius,1.5);
      RideCircularLane(ReversePath,Radius,1.5);
    end;
    Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,500),Vector3(0,0,500),
      Vector3(0,0,1000)],[]);
    Pos.Segment:=0;Pos.T:=0.5;
    if Path.BendSpeedSquaredAt(Pos)<Sqr(25.0) then
      raise Exception.Create('a distant turn restricted the middle of a long straight');
  finally
    ReversePath.Free;
    Path.Free;
  end;
end;

function ShiftLane(FPS: Integer): Single;
var
  A: TPhysicalAgent; G: TGround; C: TPowerController; P: TPathPosition;
  I: Integer; Dt, LastYaw, PeakRate, Offset: Single;
begin
  A:=TPhysicalAgent.Create(nil); G:=TGround.Create;
  try
    A.Path.LoadFromMemory([Vector3(0,0,-500),Vector3(0,0,500)],[10,10]);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@G.Query; A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(pmKinematicCurrent); A.InitializeAtStart;
    P.Segment:=0; P.T:=0.5; A.TeleportToPath(P);
    A.State.CurrentSpeed:=10; A.State.LaneOffsetExternal:=True;
    C:=TPowerController.Create; C.SetDesiredPower(230); C.SetAutoMove(True); A.SetController(C);
    Dt:=1/FPS; PeakRate:=0; Result:=0;
    for I:=1 to FPS*7 do
    begin
      if I<=FPS then A.State.LaneOffset:=0 else A.State.LaneOffset:=3;
      LastYaw:=A.State.CurrentYawRad;
      A.UpdateOffline(Dt,Min(Dt,1/60),Max(4,Ceil(Dt*60)+1));
      if I>FPS then
      begin
        Result:=Max(Result,A.State.CurrentSpeed*Abs(A.State.CurrentYawRad-LastYaw)/Dt);
        PeakRate:=Max(PeakRate,Abs(A.State.CurrentYawRad-LastYaw)/Dt);
      end;
    end;
    Offset := -A.State.WorldPosition.X;
    Writeln('lane shift 3m, ',FPS,' FPS: peak_yaw_deg_s=',RadToDeg(PeakRate):0:2,
      ' peak_lateral_m_s2=',Result:0:2,' final_offset_m=',Offset:0:2);
    if Abs(Offset-3)>0.25 then raise Exception.Create('lane change incomplete');
  finally A.Actor.Transform.Free; A.Free; G.Free end;
end;

procedure StreetCorner;
var A: TPhysicalAgent; G: TGround; C: TPowerController; P: TPathPosition;
  I: Integer; X,Z,Dist,MaxDist,MinSpeed: Single;
begin
  A:=TPhysicalAgent.Create(nil); G:=TGround.Create;
  try
    A.Path.LoadFromMemory([Vector3(0,0,-60), Vector3(0,0,0), Vector3(100,0,0),
      Vector3(100,0,100)],[8,8,8,8]);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@G.Query; A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(pmKinematicCurrent); A.InitializeAtStart;
    P.Segment:=0; P.T:=0.25; A.TeleportToPath(P);
    A.State.CurrentSpeed:=10; A.State.LaneOffsetExternal:=True;
    C:=TPowerController.Create; C.SetDesiredPower(230); C.SetAutoMove(True); A.SetController(C);
    MaxDist:=0; MinSpeed:=10;
    for I:=1 to 60*15 do
    begin
      A.UpdateOffline(1/60,1/60,4);
      X:=A.State.WorldPosition.X; Z:=A.State.WorldPosition.Z;
      Dist:=Min(Hypot(X,Max(Z,0)),Hypot(Min(X,0),Z));
      MaxDist:=Max(MaxDist,Dist); MinSpeed:=Min(MinSpeed,A.State.CurrentSpeed);
      if X>=25 then Break;
    end;
    Writeln('90 degree corner: max_centerline_distance_m=',MaxDist:0:2,
      ' min_speed_m_s=',MinSpeed:0:2,' progress_m=',X:0:2);
    if (X<25) or (MaxDist>3.55) then raise Exception.Create('rider missed street corner');
  finally A.Actor.Transform.Free; A.Free; G.Free end;
end;

function Horizon(Gap,Across: Single): Single;
var M: TLaneManager; A,B: Integer;
begin
  M:=TLaneManager.Create;
  try
    M.SetRoad(6,500);
    A:=M.RegisterRider(Pointer(1)); B:=M.RegisterRider(Pointer(2));
    M.SetRiderPose(A,Vector3(0,0,0),Vector3(0,0,1),6,0,4);
    M.SetRiderPose(B,Vector3(Across,0,Gap),Vector3(0,0,-1),6,0,4);
    M.Update(1/60);
    Result:=M.TrafficLookAhead(A);
  finally M.Free end;
end;

procedure PredictedPass(Diverge:Boolean; UnrelatedPeer:Boolean=False);
var M:TLaneManager; Intent:TTrafficIntent; H:array[0..1] of Integer;
  I,Other:Integer; P,D:TVector3; Contact,Target,Urgent:Single;
begin
  M:=TLaneManager.Create;
  try
    M.SetRoad(6,500);
    for I:=0 to 1 do
    begin
      H[I]:=M.RegisterRider(Pointer(PtrUInt(I+1)));
      P:=Vector3(0,0,I*16); D:=Vector3(0,0,1-2*I);
      M.SetRiderPose(H[I],P,D,6,0,4);
      M.SetCompanyLine(H[I],True,0);
      Intent:=Default(TTrafficIntent); Intent.Ready:=True; Intent.DesiredSpeed:=4;
      Intent.Count:=3; Intent.Points[0].Position:=P;
      Intent.Points[1].Position:=P+D*2; Intent.Points[1].Distance:=2;
      if Diverge then D:=Vector3(1-2*I,0,0);
      Intent.Points[2].Position:=Intent.Points[1].Position+D*40;
      Intent.Points[2].Distance:=42;
      M.SetTrafficIntent(H[I],Intent);
    end;
    if UnrelatedPeer then
    begin
      Other:=M.RegisterRider(Pointer(3));
      M.SetFreeMotion(Other,True);
      M.SetRiderPose(Other,Vector3(-2.4,0,12),Vector3(0,0,-1),6,0,4);
    end;
    M.Update(1/60);
    Contact:=M.PredictionConflictTime(H[0],H[1]); Target:=M.PlannedOffset(H[0]);
    Urgent:=M.TrafficLookAhead(H[0]);
    Writeln('approach 16m apart: diverging=',Diverge,' forecast_contact_s=',Contact:0:2,
      ' planned_offset_m=',Target:0:2,' urgent_horizon_m=',Urgent:0:2);
    if (Urgent<>0) or (Diverge and ((Contact>=0) or (Abs(Target)>0.1))) or
       (not Diverge and ((Contact<=1.1) or (Contact>3) or (Target<0.65))) then
      raise Exception.Create('anticipatory steering must follow the predicted paths');
    if UnrelatedPeer and (Abs(Target-0.9)>0.01) then
      raise Exception.Create('a clear third rider changed the agreed passing line');
  finally M.Free end;
end;

procedure RideInsideJunction(Path: TGamePath; Side: Integer);
var A: TPhysicalAgent; G: TGround; C: TPowerController; P: TPathPosition;
  I: Integer; LastYaw, Turned, Delta: Single;
begin
  A:=TPhysicalAgent.Create(nil); G:=TGround.Create;
  try
    Path.CopyTo(A.Path);
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@G.Query; A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(pmKinematicCurrent); A.InitializeAtStart;
    P.Segment:=2; P.T:=0.44; A.TeleportToPath(P);
    A.State.WorldPosition:=Vector3(5.3*Side,0,-5.1);
    A.State.PrevWorldPosition:=A.State.WorldPosition;
    A.Actor.Transform.Translation:=A.State.WorldPosition;
    A.State.ForwardDir:=Vector3(Cos(DegToRad(157))*Side,0,Sin(DegToRad(157)));
    A.State.CurrentYawRad:=ArcTan2(A.State.ForwardDir.Z,A.State.ForwardDir.X);
    A.Actor.Transform.Direction:=A.State.ForwardDir;
    A.State.LaneOffsetExternal:=True; A.State.LaneOffset:=3.1*Side;
    A.State.CurrentSpeed:=2.5;
    A.Path.GetSmartRouteDirection(A.State.WorldPosition,2.5,1/60,3.1*Side,True);
    C:=TPowerController.Create; C.SetDesiredPower(170); C.SetAutoMove(True); A.SetController(C);
    Turned:=0;
    for I:=1 to 60*12 do begin
      LastYaw:=A.State.CurrentYawRad;
      A.UpdateOffline(1/60,1/60,4);
      Delta:=A.State.CurrentYawRad-LastYaw;
      Turned:=Turned+Abs(ArcTan2(Sin(Delta),Cos(Delta)));
      if A.State.WorldPosition.Z < -20 then Break;
    end;
    Writeln('inside lane, side=',Side,' total turn=',RadToDeg(Turned):0:1,
      ' elapsed=',I/60:0:2,' exit Z=',A.State.WorldPosition.Z:0:1);
    if (A.State.WorldPosition.Z>=-20) or (Turned>DegToRad(225)) then
      raise Exception.Create('rider circled instead of joining the outgoing lane');
  finally A.Actor.Transform.Free; A.Free; G.Free end;
end;


procedure InsideJunction(const Side: Integer);
var Path: TGamePath; P: TPathPosition; World,Dir: TVector3;
begin
  Path:=TGamePath.Create;
  try
    { Measured incoming/outgoing arms at the Karpinsk junction. An oncoming
      rider in the inside lane is already south of the centreline apex. }
    Path.LoadFromMemory([Vector3(70*Side,0,-5.2),Vector3(20*Side,0,-5.2),
      Vector3(11.84*Side,0,-5.2),Vector3(0,0,0.875),Vector3(0,0,-1.27),
      Vector3(0,0,-2.95),Vector3(0,0,-14),Vector3(0,0,-50)],
      [14.5,14.5,14.5,11,11,11,11,11]);
    Path.UsePreparedCornerHints;
    Path.CarrotWobbleEnabled:=False;
    P.Segment:=2; P.T:=0.63; Path.Position:=P;
    World:=Vector3(3.1*Side,0,-3.9);
    Dir:=Path.GetSmartRouteDirection(World,2.4,1/60,3.1*Side,True);
    if (Dir.Z> -0.8) or (Path.LastCarrotWorld.Z>World.Z-1) then
      raise Exception.Create('inside junction: targeting the bend behind the rider');
    RideInsideJunction(Path,Side);
    Path.SetPointWidths([14.5,14.5,14.5,11,11,0,0,0]);
    Path.Position:=P;
    Dir:=Path.GetSmartRouteDirection(World,2.4,1/60,3.1*Side,True);
    if Path.LastCarrotWorld.Z< -1.28 then
      raise Exception.Create('inside junction: extended target into zero-width detour');
    Writeln('PASS Karpinsk inside lane, exit direction and detour boundary, side=',Side);
  finally Path.Free end;
end;


procedure PoweredTurn(Side,FPS:Integer;StartSpeed,Shift:Single);
var A: TPhysicalAgent; G: TGround; C: TPowerController; P: TPathPosition;
  I: Integer; LastYaw, Turned, Delta, Worst, Left, Over: Single;V:TVector3;
begin
  A:=TPhysicalAgent.Create(nil); G:=TGround.Create;
  try
    A.Path.LoadFromMemory([Vector3(175.46*Side,0,400.6),Vector3(168.35*Side,0,402.35),
      Vector3(161.12*Side,0,404.13),Vector3(149.68*Side,0,410.79),Vector3(149.72*Side,0,406.48),
      Vector3(149.79*Side,0,403.08),Vector3(149.45*Side,0,398.43),Vector3(147.76*Side,0,394.61),
      Vector3(143.72*Side,0,388.26),Vector3(128*Side,0,363.8),Vector3(90*Side,0,307)],
      [6.3,6.3,6.3,6.3,6.79,7.88,9.66,10.81,11,11,11]);
    A.Path.UsePreparedCornerHints;
    A.Path.CarrotWobbleEnabled:=False;
    A.Actor.Transform:=TCastleTransform.Create(nil);
    A.State.GroundQuery:=@G.Query; A.State.PhysicsLOD:=plMinimal;
    A.RecreatePhysics(pmKinematicCurrent); A.InitializeAtStart;
    P.Segment:=2; P.T:=0.55; A.TeleportToPath(P);
    A.State.WorldPosition:=Vector3(154.4*Side,0,407.2);
    A.State.PrevWorldPosition:=A.State.WorldPosition;
    A.Actor.Transform.Translation:=A.State.WorldPosition;
    A.State.ForwardDir:=Vector3(Cos(DegToRad(149))*Side,0,Sin(DegToRad(149)));
    A.State.CurrentYawRad:=ArcTan2(A.State.ForwardDir.Z,A.State.ForwardDir.X);
    A.Actor.Transform.Direction:=A.State.ForwardDir;
    A.State.LaneOffsetExternal:=True; A.State.LaneOffset:=Shift*Side;
    A.State.CurrentSpeed:=StartSpeed;
    A.Path.GetSmartRouteDirection(A.State.WorldPosition,StartSpeed,1/FPS,A.State.LaneOffset,True);
    C:=TPowerController.Create; C.SetDesiredPower(295); C.SetAutoMove(True); A.SetController(C);
    Turned:=0;Worst:=-100;Left:=-100;Over:=0;
    for I:=1 to FPS*14 do begin
      LastYaw:=A.State.CurrentYawRad;
      A.UpdateOffline(1/FPS,1/FPS,4);
      Delta:=A.State.CurrentYawRad-LastYaw;
      Turned:=Turned+Abs(ArcTan2(Sin(Delta),Cos(Delta)));
      P:=A.Path.Position;V:=A.State.WorldPosition;
      if (P.Segment>=3) and (P.Segment<8) then begin
        Delta:=TVector3.DotProduct(V-A.Path.RoadCenterAt(P),TVector3.CrossProduct(A.Path.FollowDirectionXZ(P),Vector3(0,1,0)))*Side;
        Left:=Max(Left,-Delta);Worst:=Max(Worst,Abs(Delta)-0.5*A.Path.RoadWidthAt(P))
      end;
      Over:=Max(Over,V.Z-410.79);
      if V.Z < 388 then Break;
    end;
    Writeln('turn ',Side,' ',FPS,' speed=',StartSpeed:0:1,' lane=',Shift:0:1,
      ' degrees=',RadToDeg(Turned):0:1,' elapsed=',I/FPS:0:2,' exit Z=',V.Z:0:1,
      ' edge clearance=',-Worst:0:2,' left=',Left:0:2,' depth=',Over:0:2);
    if (V.Z>=388) or (Worst> -0.5) or (Turned>DegToRad(175)) or (Over>0.5) or
       ((Shift>=1) and (Left>0)) then
      raise Exception.Create('large deviation on exit from powered turn')
  finally A.Actor.Transform.Free; A.Free; G.Free end
end;


procedure BypassAtCorner;
var Path:TGamePath;P,Q:TPathPosition;W,H:TVector3;
begin
  Path:=TGamePath.Create;
  try
    Path.LoadFromMemory([Vector3(168.35,0,402.35),Vector3(161.12,0,404.13),
      Vector3(149.68,0,410.79),Vector3(149.72,0,406.48),Vector3(149.79,0,403.08),
      Vector3(149.45,0,398.43),Vector3(147.76,0,394.61),Vector3(143.72,0,388.26)],
      [6.3,6.3,6.3,6.79,7.88,9.66,10.81,11]);
    Path.UsePreparedCornerHints;
    P.Segment:=1;P.T:=0.70;W:=Vector3(151.8,15.2,405.7);H:=Vector3(0,0,-1);
    Q:=Path.ProjectRider(W,H,P,2);
    if (Q.Segment<>3) or (Q.T<0.18) or (Q.T>0.28) then
      raise Exception.Create('bypass stayed on incoming arm after turn');
    Q:=Path.ProjectRider(W,Path.FollowDirectionXZ(P),P,2);
    if Q.Segment<>1 then raise Exception.Create('incoming rider jumped to outgoing arm');
    Path.SetPointWidths([6.3,6.3,6.3,0,7.88,9.66,10.81,11]);
    Q:=Path.ProjectRider(W,H,P,2);
    if Q.Segment<>1 then raise Exception.Create('cut corner through building detour')
  finally Path.Free end
end;

procedure ThroughLaneAtFork;
var
  Road,Back:TGamePath;
  Pos,ReversePos:TPathPosition;
  Nodes:array[0..23] of TVector3;
  Width:array[0..23] of Single;
  I,J:Integer;
  Value,Previous:Single;

  procedure Require(B:Boolean;const Why:string);
  begin
    if not B then raise Exception.Create('through lane: '+Why);
  end;

begin
  Road:=TGamePath.Create;Back:=TGamePath.Create;
  try
    for I:=0 to High(Nodes) do begin
      Nodes[I]:=Vector3(I*8,0,0);
      if I<=12 then Width[I]:=17.1 else Width[I]:=10.5;
    end;
    Pos.Segment:=8;Pos.T:=0;
    Road.LoadFromMemory(Nodes,Width);
    Require(Road.LaneGuideWidthAt(Pos)>17,'unprepared road changed');
    Road.UsePreparedCornerHints;
    Value:=Road.LaneGuideWidthAt(Pos);
    Require((Value>13) and (Value<15),'approach did not taper 32 m ahead');
    Require((Road.TrafficWidthAt(Pos)>17) and (Road.LaneGuideWidthAt(Pos,False)>17),
      'through lane changed the pavement or the walking line');
    Road.CopyTo(Back,True);ReversePos:=Road.ReversedPosition(Pos);
    Require(Back.LaneGuideWidthAt(ReversePos)>17,'reverse widening became a narrowing');
    Previous:=17.1;
    for I:=0 to 144 do begin
      Pos.Segment:=I div 8;Pos.T:=(I mod 8)/8;
      Value:=Road.LaneGuideWidthAt(Pos);
      Require((Value<=Previous+0.001) and (Previous-Value<0.20) and
        (Value<=Road.TrafficWidthAt(Pos)+0.001),'folded or abrupt taper');
      if I<30 then Require(Value>17,'unrelated road lost width');
      if I>=96 then Require(Abs(Value-10.5)<0.001,'not in lane at fork');
      Previous:=Value;
    end;
    Pos.Segment:=8;Pos.T:=0;
    Width[11]:=0;Road.SetPointWidths(Width);
    Require(Road.LaneGuideWidthAt(Pos)>17,'looked through an off-road section');
    Width[11]:=17.1;
    for I:=13 to High(Nodes) do Nodes[I]:=Vector3(96,0,(I-12)*8);
    Road.LoadFromMemory(Nodes,Width);Road.UsePreparedCornerHints;
    Require(Road.LaneGuideWidthAt(Pos)>17,'shortcut across a right angle');
    for I:=0 to High(Nodes) do begin
      J:=(I+12) mod Length(Nodes);
      Nodes[J]:=Vector3(I*8,0,0);
      if I<=12 then Width[J]:=17.1 else Width[J]:=10.5;
    end;
    Road.LoadFromMemory(Nodes,Width);Road.UsePreparedCornerHints;
    Pos.Segment:=20;Pos.T:=0;
    Value:=Road.LaneGuideWidthAt(Pos);
    Require((Value>13) and (Value<15),'loop seam lost approaching fork');
    for I:=0 to High(Width) do Width[I]:=17.1;
    Road.SetPointWidths(Width);
    Require(Road.LaneGuideWidthAt(Pos)>17,'stale lane guide after rebake');
    Writeln('PASS through lane profile incl. loop, reversal, corners and foot traffic');
  finally Road.Free;Back.Free end;
end;

var Peak, Far, Close, Adjacent: Single;
begin
  ThroughLaneAtFork;
  BypassAtCorner;
  PoweredTurn(1,60,3.8,1.2); PoweredTurn(-1,30,1.2,1.2); PoweredTurn(1,144,6.1,1.2);
  PoweredTurn(1,60,3.8,0); PoweredTurn(1,60,3.8,2.1); PoweredTurn(1,60,3.8,-1.2);
  SampledBend(192); SampledBend(24);
  InsideJunction(1); InsideJunction(-1);
  PredictedPass(False); PredictedPass(True); PredictedPass(False,True); StreetCorner;
  Peak:=ShiftLane(30);
  Peak:=Max(Peak,ShiftLane(60)); Peak:=Max(Peak,ShiftLane(144));
  Far:=Horizon(16,0); Close:=Horizon(4,0); Adjacent:=Horizon(4,2.5);
  Writeln('urgent horizon in m: 16m ahead=',Far:0:2,' 4m ahead=',Close:0:2,' 4m ahead in clear lane=',Adjacent:0:2);
  if (Far<>0) or (Close<=0) or (Adjacent<>0) then raise Exception.Create('urgent steering classification');
  if Peak>2.45 then raise Exception.Create('abrupt steering without conflict');
end.

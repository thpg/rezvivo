unit GameWorkoutGateGuide;
{$mode objfpc}{$H+}
interface
uses CastleVectors, CastleColors, GamePath, GameWorkoutPlayer,
  GamePhysicsCommon,GameWorkoutGateForecast,GameWorkoutGateRoad;
const WorkoutGateLeadSeconds=20.0;
type
  TWorkoutGatePose=record
    Visible,Finish:Boolean;
    Position,Forward:TVector3;
    Width,Opacity,Remaining,DistanceAhead:Single;
    Color:TCastleColor;
    NextIndex:Integer;
  end;
  { No rendering or physics mutation: the same guide is exercised by route tests. }
  TWorkoutGateGuide=class
  private
    FUpcoming,FPassed:TWorkoutGatePose;
    FHaveSample,FWasRunning:Boolean;
    FRevision:QWord;
    FRoute:TGamePath;
    FLastIndex:Integer;
    FLastElapsed:Double;
    FLastPosition:TVector3;
    FLastSpeed,FAcceleration,FVisibleAge:Single;
    FForecast:TWorkoutGateForecast;
    FLastStation,FNextForecast,FForecastAhead,FInitialAhead,FProgress,FCorrections:Single;
    FLastPlaneGap,FFirstError,FTotalCorrections:Single;
    FCrossings:Integer;
    FCrossingPoint:TVector3;
    FCrossingElapsed:Double;
    FCrossingPlaneError:Single;
    function TravelSinceLast(Route:TGamePath;const Here:TPathPosition):Single;
    function PlaceDistance(Player:TWorkoutPlayer;Route:TGamePath;State:TPhysicsState;
      const Here:TPathPosition;const Speed,Remaining,Dt,Travel:Single;const First:Boolean;
      Input:PGateRoadSource):Single;
  public
    procedure Reset;
    procedure Update(Player:TWorkoutPlayer;Route:TGamePath;
      const RiderPosition,RiderForward:TVector3;Speed,Seconds:Single;WorldReady:Boolean;
      State:TPhysicsState=nil;Input:PGateRoadSource=nil);
    property Upcoming:TWorkoutGatePose read FUpcoming;
    property Passed:TWorkoutGatePose read FPassed;
    property InitialAhead:Single read FInitialAhead;
    property Corrections:Single read FCorrections;
    property FirstError:Single read FFirstError;
    property TotalCorrections:Single read FTotalCorrections;
    property LastPlaneGap:Single read FLastPlaneGap;
    property Crossings:Integer read FCrossings;
    property CrossingPoint:TVector3 read FCrossingPoint;
    property CrossingElapsed:Double read FCrossingElapsed;
    property CrossingPlaneError:Single read FCrossingPlaneError;
  end;

function WorkoutGatePlacement(Route:TGamePath;const RiderPosition,RiderForward:TVector3;
  const DistanceAhead:Single):TWorkoutGatePose;

implementation
uses Math,GameWorkoutColors;

function FlatDirection(const V,Fallback:TVector3):TVector3;
var L:Single;
begin
  L:=Sqrt(Sqr(V.X)+Sqr(V.Z));
  if L>0.0001 then Result:=Vector3(V.X/L,0,V.Z/L) else Result:=Fallback;
end;

function PlacementFrom(Route:TGamePath;Cursor:TPathPosition;
  const RiderPosition,RiderForward:TVector3;const DistanceAhead:Single):TWorkoutGatePose;
var Here,Delta,D,Right:TVector3;Near,Error,Side:Single;Before,After:TPathPosition;
begin
  Result:=Default(TWorkoutGatePose);
  Here:=Route.RoadCenterAt(Cursor);
  Route.AdvanceFollow(Cursor,Max(0.0,DistanceAhead));
  Result.Position:=Route.RoadCenterAt(Cursor);
  { Average the bearing at a join. Small corrections should not make
    the arch snap from the heading of one road segment to the next. }
  Before:=Cursor;After:=Cursor;
  Route.AdvanceFollow(Before,-2.4);Route.AdvanceFollow(After,2.4);
  D:=FlatDirection(Route.RoadCenterAt(After)-Route.RoadCenterAt(Before),
    Route.FollowDirectionXZ(Cursor));
  Near:=EnsureRange(1-DistanceAhead/8,0.0,1.0);
  Near:=Near*Near*(3-2*Near);
  Result.Forward:=FlatDirection(D*(1-Near)+FlatDirection(RiderForward,D)*Near,D);
  { At zero distance the plane passes through the actual rendered rider,
    including lateral lane changes and longitudinal route corrections. }
  Delta:=RiderPosition-Here;
  Error:=TVector3.DotProduct(Delta,Result.Forward)*Near;
  Result.Position:=Result.Position+Result.Forward*Error;
  { Route elevations may be relative or all zero. Anchor the profile
    to the rider's road contact throughout the approach. This leaves only
    a local terrain residual for the visual's cached ground correction. }
  Result.Position.Y:=RiderPosition.Y+(Result.Position.Y-Here.Y);
  Result.Width:=EnsureRange(Route.RoadWidthAt(Cursor)+1.0,5.0,22.0);
  Right:=Vector3(Result.Forward.Z,0,-Result.Forward.X);
  Side:=TVector3.DotProduct(Delta,Right);
  Error:=Side-EnsureRange(Side,-Result.Width*0.5+1,Result.Width*0.5-1);
  Result.Position:=Result.Position+Right*(Error*Near);
  Result.DistanceAhead:=DistanceAhead;
  Result.Visible:=True;
end;

function WorkoutGatePlacement(Route:TGamePath;const RiderPosition,RiderForward:TVector3;
  const DistanceAhead:Single):TWorkoutGatePose;
begin
  if (Route=nil) or (Route.PointCount<2) then Exit(Default(TWorkoutGatePose));
  Result:=PlacementFrom(Route,Route.ProjectFollow(RiderPosition,Route.Position,12),
    RiderPosition,RiderForward,DistanceAhead);
end;

procedure TWorkoutGateGuide.Reset;
begin
  FUpcoming:=Default(TWorkoutGatePose);FPassed:=FUpcoming;
  FHaveSample:=False;FWasRunning:=False;FRoute:=nil;
  FVisibleAge:=0;FCrossings:=0;
  FCrossingElapsed:=0;FCrossingPlaneError:=0;
  FLastPlaneGap:=0;FFirstError:=0;FTotalCorrections:=0;
  FInitialAhead:=0;FCorrections:=0;
end;

function TWorkoutGateGuide.TravelSinceLast(Route:TGamePath;const Here:TPathPosition):Single;
var S,LengthM:Single;Last:TPathPosition;Key:QWord;
begin
  S:=Route.TrafficStation(Here,Key);
  Result:=S-FLastStation;
  Last.Segment:=Route.PointCount-1;Last.T:=1;
  LengthM:=Route.TrafficStation(Last,Key);
  if Result< -0.5*LengthM then Result:=Result+LengthM
  else if Result>0.5*LengthM then Result:=Result-LengthM;
  FLastStation:=S;
end;

function TWorkoutGateGuide.PlaceDistance(Player:TWorkoutPlayer;Route:TGamePath;
  State:TPhysicsState;const Here:TPathPosition;const Speed,Remaining,Dt,Travel:Single;
  const First:Boolean;Input:PGateRoadSource):Single;
var OldDistance,Error,Allowance,Weight,ShortDistance,Blend:Single;
begin
  { Keep the finish line at a fixed station between forecasts. Subtract
    distance on the same road polyline, not time times filtered speed. }
  if First then begin
    FNextForecast:=0;FProgress:=0;FCorrections:=0;
  end else begin
    FNextForecast:=FNextForecast-Dt;
    FForecastAhead:=FForecastAhead-Travel;FProgress:=FProgress+Travel;
  end;
  if FNextForecast<=0 then begin
    FForecastAhead:=FForecast.Distance(Player,Route,State,Here,Speed,Remaining,Input);
    FNextForecast:=0.30;
  end;
  if First then begin
    FInitialAhead:=FForecastAhead;
    Exit(FForecastAhead);
  end;
  OldDistance:=FUpcoming.DistanceAhead-Travel;
  { Ignore sub-metre fluctuations in a long forecast. Ease corrections
    faster as the uncertainty and the available time both decrease. }
  Allowance:=0.055*Remaining;
  Error:=FForecastAhead-OldDistance;
  Error:=Error-EnsureRange(Error,-Allowance,Allowance);
  Weight:=1-Exp(-Dt/(0.12+0.16*Remaining));
  Result:=OldDistance+Error*Weight;
  if Remaining<2.0 then begin
    { A late stop or a sudden sprint takes priority over an old forecast.
      The end position must converge without a speed floor or a filter tail. }
    ShortDistance:=Remaining*Max(0.0,Speed+0.5*Remaining*FAcceleration);
    Blend:=EnsureRange((2.0-Remaining)/1.8,0.0,1.0);
    Blend:=Blend*Blend*(3-2*Blend);
    Result:=Result+(ShortDistance-Result)*Blend;
  end;
  Result:=Max(0.0,Result);
  FCorrections:=FCorrections+Abs(Result-OldDistance);
end;

procedure TWorkoutGateGuide.Update(Player:TWorkoutPlayer;Route:TGamePath;
  const RiderPosition,RiderForward:TVector3;Speed,Seconds:Single;WorldReady:Boolean;
  State:TPhysicsState;Input:PGateRoadSource);
var Remaining,Alpha,RawAccel,Distance,Fraction,Age,Travel,Y:Single;
    BoundaryElapsed,ElapsedStep:Double;
    Running,Changed,First,ObserveRoute:Boolean;Here:TPathPosition;
begin
  if (Player=nil) or (Player.Plan=nil) or (Route=nil) or
     (Route.PointCount<2) or not WorldReady then begin Reset;Exit;end;
  if IsNan(Seconds) or IsInfinite(Seconds) then Seconds:=0;
  Seconds:=Max(0.0,Seconds);
  if IsNan(Speed) or IsInfinite(Speed) then Speed:=0;
  Speed:=EnsureRange(Speed,0.0,60.0);
  Changed:=not FHaveSample or (FRevision<>Player.Revision) or (FRoute<>Route) or
    (Player.Elapsed<FLastElapsed-0.00001);
  if Changed then begin
    FUpcoming.Visible:=False;FPassed.Visible:=False;FHaveSample:=False;
    FAcceleration:=0;FVisibleAge:=0;
  end;
  Running:=Player.State=wsRunning;
  Remaining:=Player.StageRemaining;
  First:=Changed or not FWasRunning or (Player.Index<>FLastIndex);
  ObserveRoute:=Running and (Player.Index<Player.Plan.Segments.Count) and
    (Remaining>0) and (Remaining<=WorkoutGateLeadSeconds);
  Travel:=0;
  if ObserveRoute or FUpcoming.Visible then begin
    Here:=Route.ProjectFollow(RiderPosition,Route.Position,12);
    Travel:=TravelSinceLast(Route,Here);
  end;
  { Retire the only arch when the rider crosses. Never draw the old
    interval again behind the rider for the chase camera to pass twice. }
  FPassed.Visible:=False;
  if FHaveSample and FWasRunning and FUpcoming.Visible and
     (Player.Index>=FUpcoming.NextIndex) and (Player.Index>FLastIndex) then begin
    BoundaryElapsed:=FLastElapsed+FUpcoming.Remaining;
    ElapsedStep:=Player.Elapsed-FLastElapsed;
    Fraction:=1;
    if ElapsedStep>0 then
      Fraction:=EnsureRange((BoundaryElapsed-FLastElapsed)/ElapsedStep,0.0,1.0);
    FCrossingPoint:=FLastPosition+(RiderPosition-FLastPosition)*Fraction;
    { Measure the previous actual gate separately from the exact fractional
      crossing plane. The latter is constructed at the interpolated rider. }
    FLastPlaneGap:=Abs(TVector3.DotProduct(FCrossingPoint-FUpcoming.Position,FUpcoming.Forward));
    FFirstError:=FInitialAhead-(FProgress+Travel*Fraction);
    FTotalCorrections:=FCorrections;
    FPassed:=WorkoutGatePlacement(Route,FCrossingPoint,RiderForward,0);
    FPassed.NextIndex:=FUpcoming.NextIndex;FPassed.Finish:=FUpcoming.Finish;
    FPassed.Color:=FUpcoming.Color;FPassed.Visible:=False;
    FPassed.Opacity:=0;
    FCrossingPlaneError:=Abs(TVector3.DotProduct(FCrossingPoint-FPassed.Position,FPassed.Forward));
    FCrossingElapsed:=BoundaryElapsed;Inc(FCrossings);
    FVisibleAge:=0;
  end;
  if Running and (State<>nil) then
    FForecast.Observe(Player,State.AppliedPowerWatts,Seconds,First);
  if First then FAcceleration:=0
  else if Seconds>0.00001 then begin
    Alpha:=1-Exp(-Seconds/0.4);
    RawAccel:=EnsureRange((Speed-FLastSpeed)/Seconds,-6.0,4.5);
    FAcceleration:=FAcceleration+(RawAccel-FAcceleration)*Alpha;
  end;
  if ObserveRoute then begin
    FVisibleAge:=FVisibleAge+Seconds;
    Distance:=PlaceDistance(Player,Route,State,Here,Speed,Remaining,Seconds,
      Travel,First or not FUpcoming.Visible,Input);
    FUpcoming:=PlacementFrom(Route,Here,RiderPosition,RiderForward,Distance);
    if (Input<>nil) and (State<>nil) and (Distance>3) and
       FForecast.Level(FLastStation+Distance,Y) then FUpcoming.Position.Y:=Y;
    FUpcoming.NextIndex:=Player.Index+1;FUpcoming.Remaining:=Remaining;
    FUpcoming.Finish:=FUpcoming.NextIndex=Player.Plan.Segments.Count;
    if FUpcoming.Finish then FUpcoming.Color:=Vector4(1.0,0.74,0.22,1)
    else FUpcoming.Color:=WorkoutSegmentColor(Player.Plan.Segments[FUpcoming.NextIndex],Player.VisualPowerScale);
    Age:=Min(FVisibleAge,WorkoutGateLeadSeconds-Remaining);
    { The rider reaches the plane before the chase camera. Soften the
      last few frames without retaining a second arch behind the bike. }
    Alpha:=EnsureRange(Min(Age/0.35,Remaining/0.32),0.0,1.0);
    FUpcoming.Opacity:=Alpha*Alpha*(3-2*Alpha);
  end else begin
    FUpcoming.Visible:=False;FVisibleAge:=0;
  end;
  FRevision:=Player.Revision;FRoute:=Route;FHaveSample:=True;FWasRunning:=Running;
  FLastElapsed:=Player.Elapsed;FLastIndex:=Player.Index;
  FLastPosition:=RiderPosition;FLastSpeed:=Speed;
end;
end.

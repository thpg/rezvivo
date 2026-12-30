unit GameWorkoutGateForecast;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses GameWorkoutPlayer,GamePhysicsCommon,GamePath,GameWorkoutGateRoad;

type
  { Only power history and a local height strip are cached. Inputs are read
    synchronously and never owned, advanced or written by the predictor. }
  TWorkoutGateForecast=record
  private
    FRoad:TWorkoutGateRoad;
    FMeanWatts,FMeanTarget,FScale,FAge:Single;
    FSlowWatts,FSlowTarget,FHoldPower,FMotion,FSettling:Single;
    function WattsAt(Player:TWorkoutPlayer;const Ahead:Single):Single;
  public
    procedure Observe(Player:TWorkoutPlayer;const Watts,Seconds:Single;const First:Boolean);
    function Distance(Player:TWorkoutPlayer;Route:TGamePath;State:TPhysicsState;
      const Here:TPathPosition;const Speed,Remaining:Single;
      Input:PGateRoadSource=nil):Single;
    function Level(Station:Single;out Height:Single):Boolean;
  end;

implementation
uses Math,CastleVectors,WorkoutFile,GameRoadGrade;

procedure TWorkoutGateForecast.Observe(Player:TWorkoutPlayer;const Watts,Seconds:Single;const First:Boolean);
var Target,Scale,Measured,Weight,Change,Response,SlowBias,Bias:Single;
begin
  Target:=Player.TargetWatts;
  Scale:=Player.ReferenceWatts*Player.Intensity;
  if IsNan(Watts) or IsInfinite(Watts) then Measured:=Target
  else Measured:=EnsureRange(Watts,0.0,4000.0);
  if First or (Abs(Scale-FScale)>0.01) then begin
    FRoad.Reset;
    FScale:=Scale;FAge:=0;
    FMeanWatts:=Measured;FMeanTarget:=Target;
    FSlowWatts:=Measured;FSlowTarget:=Target;FHoldPower:=0;
    FMotion:=0;FSettling:=0;
    Exit;
  end;
  { Filter the target over exactly the same window as the meter. Otherwise
    even a rider tracking a ramp perfectly appears to be losing power. }
  Weight:=1-Exp(-Max(0.0,Seconds)/0.85);
  FMeanWatts:=FMeanWatts+Weight*(Measured-FMeanWatts);
  FMeanTarget:=FMeanTarget+Weight*(Target-FMeanTarget);
  { The slow watt average can catch the fast one as the direction of
    effort reverses. That instant is not evidence of a steady rider. }
  FMotion:=FMotion+Weight*(Min(1.0,Abs(Measured-FMeanWatts)/
    Max(1.0,Abs(Target-FMeanTarget)*0.65))-FMotion);
  FAge:=Min(10.0,FAge+Seconds);
  { Compare two time windows of the measured effort and the scheduled
    effort. A rider holding the same watts through a changing target
    is unlikely to follow the rest of that ramp. Do not extrapolate
    pedal noise or the initial lag of a trainer as a long-term trend. }
  Weight:=1-Exp(-Max(0.0,Seconds)/4.0);
  FSlowWatts:=FSlowWatts+Weight*(Measured-FSlowWatts);
  FSlowTarget:=FSlowTarget+Weight*(Target-FSlowTarget);
  { Falling absolute error after a step is trainer lag. It must not be
    learned as a permanent watt offset over the next twenty seconds.
    Compare equally filtered residuals, not raw powers on a ramp. }
  SlowBias:=FSlowWatts-FSlowTarget;
  Bias:=FMeanWatts-FMeanTarget;
  FSettling:=EnsureRange((Abs(SlowBias)-Abs(Bias)-6.0)/Max(10.0,Abs(Bias)*0.65),0.0,1.0);
  Change:=Abs(FMeanTarget-FSlowTarget);
  Response:=Abs(FMeanWatts-FSlowWatts)/Max(1.0,Change);
  FHoldPower:=EnsureRange((FAge-2.0)*0.5,0.0,1.0)*
    EnsureRange((Change-2.0)*0.25,0.0,1.0)*
    EnsureRange((0.7-Response)*2,0.0,1.0)*EnsureRange((0.7-FMotion)*2,0.0,1.0);
end;

function TWorkoutGateForecast.WattsAt(Player:TWorkoutPlayer;const Ahead:Single):Single;
var Early,Learned,Bias,Target:Single;
begin
  if (FScale<=0) or (Player.Stage.Kind=wskFreeRide) then Exit(FMeanWatts);
  Target:=Player.TargetWattsAhead(Ahead);
  Early:=Exp(-Ahead/(1.6-1.25*FSettling));
  { After a power step, allow the trainer time to settle. If the measured
    effort continues to differ, retain that offset on the rest of the ramp. }
  Learned:=EnsureRange((FAge-2.25)/1.75,0.0,1.0)*(1.0-FSettling);
  Bias:=(FMeanWatts-FMeanTarget)*(Early+(1-Early)*Learned);
  Result:=EnsureRange(Target+Bias+FHoldPower*(FMeanWatts-Target-Bias),0.0,4000.0);
end;

function TWorkoutGateForecast.Level(Station:Single;out Height:Single):Boolean;
begin Result:=FRoad.Level(Station,Height);end;

function TWorkoutGateForecast.Distance(Player:TWorkoutPlayer;Route:TGamePath;State:TPhysicsState;
  const Here:TPathPosition;const Speed,Remaining:Single;Input:PGateRoadSource):Single;
const HalfSpan=GateRoadStep;StepSeconds=0.25;
var Cursor,AtMid,Before,After:TPathPosition;
    A,B,Dir0,Dir1:TVector3;
    I,Steps:Integer;
    Correction:TRoadGrade;
    MeshGrade,LoadGrade,Alpha:Single;
    V,NextV,Dt,D,Travel,Slope,Grade,Source,Height,Curvature,Limit,Accel,
      InitialSlope,Watts,Offset,Width,LaneScale,SignedBend,Station,SampleAt:Single;
begin
  if Remaining<=0 then Exit(0);
  if (State=nil) or (State.AvatarMass<=0) then Exit(Speed*Remaining);
  Cursor:=Here;Travel:=0;V:=Speed;
  Steps:=EnsureRange(Ceil(Remaining/StepSeconds),1,80);
  Dt:=Remaining/Steps;
  Width:=Route.LaneGuideWidthAt(Here);
  InitialSlope:=State.CurrentSlopeAngle;
  if IsNan(InitialSlope) or IsInfinite(InitialSlope) then InitialSlope:=0;
  if Input<>nil then Correction:=Input^.Grade else Correction:=Default(TRoadGrade);
  Alpha:=GradeAlpha(Dt);
  Station:=FRoad.BeginForecast(Route,Here,Input,State.LastGroundY,InitialSlope);
  { Walk a local copy of the path. The optional lookup is strictly CPU
    resident. Never request a GPU readback or modify the rider. }
  for I:=0 to Steps-1 do begin
    AtMid:=Cursor;
    Route.AdvanceFollow(AtMid,0.5*V*Dt);
    Before:=AtMid;After:=AtMid;
    Route.AdvanceFollow(Before,-HalfSpan);
    Route.AdvanceFollow(After,HalfSpan);
    if Route.FitLoadAtPosition(AtMid,Grade,Source,Height) then
      Slope:=RadToDeg(ArcTan(Grade*0.01))
    else begin
      SampleAt:=Station+Travel+0.5*V*Dt;
      FRoad.Extend(Route,Input,SampleAt+HalfSpan);
      if FRoad.GradeAt(SampleAt,MeshGrade,LoadGrade) then
        Slope:=Correction.Advance(MeshGrade,LoadGrade,Alpha,V*Dt)
      else begin
        A:=Route.RoadCenterAt(Before);B:=Route.RoadCenterAt(After);
        { No source profile and the next tile is not resident yet. }
        if (A.Y=0) and (B.Y=0) then Slope:=InitialSlope*Exp(-Travel/65)
        else Slope:=RadToDeg(ArcTan2(B.Y-A.Y,Max(1.0,Sqrt(Sqr(B.X-A.X)+Sqr(B.Z-A.Z)))));
      end;
    end;
    Dir0:=Route.FollowDirectionXZ(Before);Dir1:=Route.FollowDirectionXZ(After);
    Curvature:=(Dir1-Dir0).Length/(2*HalfSpan);
    { Target the same cross-section as the actual rider. A right lane
      on a right turn covers a shorter arc than the centre line. The
      lane length per unit station is 1 - offset * signed curvature.
      Limit the correction through discontinuous joins and U-turns. }
    Offset:=TaperedLaneOffset(Route.LastLaneOffsetM,Width,Route.LaneGuideWidthAt(AtMid));
    SignedBend:=(Dir0.X*Dir1.Z-Dir0.Z*Dir1.X)/(2*HalfSpan);
    LaneScale:=1/(1-EnsureRange(Offset*SignedBend,-0.15,0.15));
    Curvature:=Curvature*LaneScale;
    Limit:=Sqrt(Max(0.0,Route.BendSpeedSquaredAt(AtMid,Offset)));
    Watts:=WattsAt(Player,(I+0.5)*Dt);
    { The solver returns acceleration at the end of its step. A half
      step gives the midpoint force for the full interval, especially
      important at low speed where traction changes rapidly. }
    Accel:=ComputeCyclingAcceleration(Watts,V,State.AvatarMass,
      State.DragCoefficient,State.FrontalArea,State.RollingResistance,
      EnsureRange(Slope,-30.0,30.0),0.5*Dt,Curvature);
    { Steering is an actual speed cap after the force step in the ride. }
    NextV:=EnsureRange(V+Accel*Dt,0.0,Min(Limit,MaxSpeed));
    D:=(V+NextV)*0.5*Dt*LaneScale;
    Route.AdvanceFollow(Cursor,D);Travel:=Travel+D;
    V:=NextV;
  end;
  { Even for FIT the height of the arch must follow the actual deck,
    which can be several metres above or below the FIT altitude. }
  FRoad.Extend(Route,Input,Station+Travel+HalfSpan);
  Result:=Travel;
end;

end.

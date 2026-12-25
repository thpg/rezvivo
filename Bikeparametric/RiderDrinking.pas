{ A drink is a transient reach over a seated pose. The rider coasts while
  the right hand is down and pedals during the sip. The bottle, hands and
  short crank stops all use the same playback clock. }
unit RiderDrinking;

{$mode objfpc}{$H+}

interface

uses Math, CastleVectors, RiderTripo, RiderAttention, RiderHandGrip, BikeHydration;

const
  DrinkDuration = 6.96;
  DrinkHandLow = 0.73;
  DrinkHandClear = 1.83;
  DrinkReturnSpeed = 2.35;

type
  TDrinkBrake = record
    Start, EntryPhase, EntryRate, Cruise, Brake: Single;
  end;
  TDrinkState = record
    Elapsed: Single;       { seconds, zero = idle }
    Returning: Boolean;   { shortened for braking or a manoeuvre }
    Coast: TDrinkBrake;   { analytic crank motion, also saved in replays }
  end;
  TDrinkFrame = record
    Time, OffBar, Reach, Lean, Take, Lift, Clear, Hoist, Offer, Sip: Single;
    Lips, Glance: Single;
  end;

procedure StepDrink(var S: TDrinkState; Dt: Single; Interrupt: Boolean);
function CoastForDrink(var S: TDrinkState; const CrankR: TVector3;
  Direction, Dt: Single; var Phase, Rate: Single): Boolean;
function DrinkFrame(Elapsed: Single): TDrinkFrame;
procedure DrinkPosture(const D: TDrinkFrame; var P: TRiderPose);
procedure DrinkGaze(const D: TDrinkFrame; var Look: TRiderAttentionFrame);
function DrinkContact(const D: TDrinkFrame; const Fit: TBottleFixture;
  const Mouth: TVector3; var P: TRiderPose; var GripR: TVector3): TBottleTransform;

implementation

function Ease(T,A,B: Single): Single; inline;
begin
  T:=EnsureRange((T-A)/(B-A),0.0,1.0);
  Result:=T*T*(3-2*T);
end;

function MixPoint(const A,B: TVector3; T: Single): TVector3; inline;
begin
  Result:=A+(B-A)*T;
end;

procedure StepDrink(var S: TDrinkState; Dt: Single; Interrupt: Boolean);
begin
  if S.Elapsed<=0 then Exit;
  if Interrupt and not S.Returning then begin
    { Retrace the current reach. The path is symmetric, so the grasp, neck,
      and bottle transform at the turnaround point are continuous. }
    S.Elapsed:=DrinkDuration-Min(S.Elapsed,DrinkDuration-S.Elapsed);
    S.Returning:=True;
    S.Coast:=Default(TDrinkBrake);
  end;
  if S.Returning then Dt:=Dt*DrinkReturnSpeed;
  S.Elapsed:=S.Elapsed+Max(0.0,Dt);
  if S.Elapsed>=DrinkDuration then S:=Default(TDrinkState);
end;

function CoastForDrink(var S: TDrinkState; const CrankR: TVector3;
  Direction, Dt: Single; var Phase, Rate: Single): Boolean;
const
  { The right shoe should stop below and a little behind the bottom
    bracket. Never reverse or accelerate to reach this angle. }
  RightAtRest = -130.0/360;
var
  StopAt, Scale, T, Span, Travel, Shortest, Longest, Ref, BrakeTime: Single;
begin
  Result:=False;
  if S.Elapsed<=0 then Exit;
  if S.Elapsed<=DrinkHandClear then StopAt:=DrinkHandLow
  else if (S.Elapsed>=DrinkDuration-DrinkHandClear-DrinkHandLow) and
          (S.Elapsed<=DrinkDuration-DrinkHandLow) then
    StopAt:=DrinkDuration-DrinkHandClear
  else begin
    S.Coast:=Default(TDrinkBrake);
    Exit;
  end;
  Result:=True;
  Scale:=1;
  if S.Returning then Scale:=DrinkReturnSpeed;
  with S.Coast do begin
    if Brake<=0 then begin
      if (S.Elapsed>=StopAt) or (Rate<=0) then begin Rate:=0; Exit end;
      if Dt<=0 then Exit;
      Start:=Max(StopAt-DrinkHandLow,S.Elapsed-Dt*Scale);
      Span:=(StopAt-Start)/Scale;
      { Select the last reachable forward pass of the right pedal.
        Leave room for a smooth brake. If cadence is low or the return
        was interrupted, settle where we can get without a speed burst. }
      Ref:=ArcTan2(CrankR.Y,CrankR.X)/(2*Pi);
      Travel:=(RightAtRest-Ref)*Direction-Phase;
      Travel:=Travel-Floor(Travel);
      Shortest:=Min(0.08,0.5*Span)*Rate;
      Longest:=Span*Rate-Shortest;
      if Travel+1<=Longest then Travel:=Travel+Floor(Longest-Travel);
      Travel:=EnsureRange(Travel,Shortest,Longest)/Rate;
      Cruise:=Max(0.0,2*Travel-Span);
      Brake:=2*(Travel-Cruise);
      EntryPhase:=Phase;
      EntryRate:=Rate;
    end;
    { Integrate a constant speed followed by a linear deceleration.
      The clamped endpoint is identical on every frame of the hold. }
    T:=Max(0.0,(Min(S.Elapsed,StopAt)-Start)/Scale);
    BrakeTime:=EnsureRange(T-Cruise,0.0,Brake);
    if S.Elapsed>=StopAt then BrakeTime:=Brake;
    Phase:=Frac(EntryPhase+EntryRate*(Min(T,Cruise)+
      BrakeTime*(1-0.5*BrakeTime/Brake)));
    Rate:=EntryRate*(1-BrakeTime/Brake);
  end;
end;

function DrinkFrame(Elapsed: Single): TDrinkFrame;
var T: Single;
begin
  T:=Max(0.0,Min(Elapsed,DrinkDuration-Elapsed));
  Result.Time:=T;
  Result.OffBar:=Ease(T,0.07,0.38);
  Result.Reach:=Ease(T,0.19,1.02);
  Result.Take:=Ease(T,0.82,1.0);
  Result.Lift:=Ease(T,1.11,1.30);
  Result.Clear:=Ease(T,1.21,1.59);
  Result.Hoist:=Ease(T,1.37,2.24);
  Result.Offer:=Ease(T,2.00,2.77);
  Result.Sip:=Ease(T,2.75,3.32);
  Result.Lips:=Ease(T,2.39,2.73);
  Result.Glance:=Ease(T,0,0.44)*(1-Ease(T,0.91,1.63));
  Result.Lean:=Ease(T,0.04,0.96)*(1-Ease(T,1.32,2.34));
end;

procedure DrinkPosture(const D: TDrinkFrame; var P: TRiderPose);
var Bend,Up: Single;
begin
  { Shift about the hips before the regular split between pelvis and spine.
    The saddle and both pedal targets stay in the normal cycling solve. }
  Up:=Ease(D.Time,1.53,2.55);
  { Lead the hand with the hips and the right shoulder. A late reach
    correction at full extension would pull the head down in one frame. }
  Bend:=(-86-P.SpineAngles[0])*D.Lean+(-49-P.SpineAngles[0])*Up;
  P.SpineAngles[0]:=P.SpineAngles[0]+Bend;
  P.SpineAngles[4]:=P.SpineAngles[4]-Bend*0.83;
  P.SpineRoll[0]:=P.SpineRoll[0]+5.0*D.Lean;
  P.SpineYaw[3]:=P.SpineYaw[3]+8.0*D.Lean;
  P.SpineYaw[4]:=P.SpineYaw[4]-8.0*D.Lean;
  P.SpineRoll[3]:=P.SpineRoll[3]+3.0*D.Lean;
  P.SpineRoll[4]:=P.SpineRoll[4]-6.0*D.Lean;
  P.ScapulaProtraction[0]:=P.ScapulaProtraction[0]+4.5*D.Lean;
  P.ScapulaElevation[0]:=P.ScapulaElevation[0]-3.4*D.Lean;
end;

procedure DrinkGaze(const D: TDrinkFrame; var Look: TRiderAttentionFrame);
var Glance,Chin: Single;
begin
  Glance:=D.Glance;
  Chin:=Ease(D.Time,1.94,2.84);
  Look:=Default(TRiderAttentionFrame);
  Look.Pitch:=-12*Glance+8*Chin+12*D.Sip;
  Look.Yaw:=-7*Glance-10*Chin;
  Look.TorsoYaw:=-3.5*D.Lean;
  Look.Roll:=1.5*Glance-2*Chin;
end;

function DrinkContact(const D: TDrinkFrame; const Fit: TBottleFixture;
  const Mouth: TVector3; var P: TRiderPose; var GripR: TVector3): TBottleTransform;
var
  Hold: TRiderGripFrame;
  Seat,Trail,Contact,Fwd: TVector3;
  Tilt,Bank,Side,Arc,Opening: Single;
begin
  { The first few millimetres free the stop. Pull right through the short side of
    the cage before lifting past the top tube. Pass behind the handlebar,
    tipping the nozzle in only after clearing the stem and the right knee. }
  Tilt:=Fit.Tilt*(1-Ease(D.Time,1.35,1.95))+DegToRad(-68*D.Offer-31*D.Sip);
  Bank:=-0.16*D.Hoist-0.18*D.Offer;
  Result:=BottleTransform(Fit.Home.Base,Tilt,Bank);
  Seat:=Fit.Home.Base+Fit.Home.Axis*(BottleGripHeight+BottleLift*D.Lift);
  Seat.Z:=Seat.Z+0.115*D.Clear;
  Seat.X:=Seat.X+0.046*Ease(D.Time,1.27,1.52);
  Arc:=4*D.Hoist*(1-D.Hoist);
  Trail:=MixPoint(Seat,Vector3(0.292,1.092,0.252),D.Hoist)
    +Vector3(0.023,0.0,0.024)*Arc;
  Contact:=Mouth-Result.Axis*(BottleHeight-BottleGripHeight);
  Trail:=MixPoint(Trail,Contact,D.Offer);
  Trail:=Trail+Vector3(0.067,0.029,0.028)*(4*D.Offer*(1-D.Offer));
  if D.Lift>0 then Result.Base:=Trail-Result.Axis*BottleGripHeight
  else Result:=Fit.Home;
  { Index finger points toward the valve. Roll the palm around the
    cylinder, without turning the label or the valve with the wrist. }
  Side:=0.8-0.43*Ease(D.Time,1.66,2.05);
  Fwd:=Vector3(Cos(Tilt),-Sin(Tilt),0);
  Hold:=Default(TRiderGripFrame);
  Hold.Forward:=Fwd*Cos(Side)+TVector3.CrossProduct(Result.Axis,Fwd)*Sin(Side);
  Hold.Palm:=TVector3.CrossProduct(Result.Axis,Hold.Forward);
  Hold.Weight:=1;
  { Grasp the recessed neck from the right. Approach axially over the
    cap so the fingertips clear the tube before they wrap around it. }
  Arc:=Ease(D.Time,0.64,0.92)*(1-Ease(D.Time,0.92,1.09));
  Contact:=Trail+Result.Axis*(0.012+0.076*Arc)
    -Hold.Palm*0.02425-Hold.Forward*0.011;
  Arc:=4*D.Reach*(1-D.Reach);
  GripR:=MixPoint(GripR,Contact,D.Reach)+Vector3(-0.027,0.014,0.060)*Arc;
  GripR.Y:=GripR.Y+0.041*Ease(D.Time,0.11,0.36)*(1-D.Reach);
  P.HandFrameR:=BlendGripFrame(P.HandFrameR,Hold,D.Reach);
  P.HandFrameR.Weight:=P.HandFrameR.Weight*(1-0.53*Arc);
  P.ArmPronationR:=P.ArmPronationR*(1-D.OffBar);
  P.BottleGrip:=Ease(D.Time,0.58,0.87);
  Opening:=0.5*D.OffBar*(1-D.Take);
  P.HandRelax[0]:=P.HandRelax[0]*(1-D.OffBar)+Opening;
  P.ElbowDown[0]:=D.OffBar+0.35*Ease(D.Time,0.31,0.92)*(1-Ease(D.Time,1.29,2.41));
end;

end.

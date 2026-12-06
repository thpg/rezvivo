unit GameSpectatorBehavior;
{$mode objfpc}{$H+}
interface
uses CastleVectors,GamePath,CharacterCheer;
const SpectatorCapacity=24;SpectatorCorridorSteps=5;SpectatorCorridorStep=4.0;
type
  TSpectatorAction=(saIdle,saWave,saJump,saLean,saRun,saReturn,saCooldown,saDance);
  TSpectatorState=record
    Action:TSpectatorAction;
    Elapsed,Duration,Travel,Speed,Clock,JumpHeight:Single;
    Reaction:Integer;
    Gesture:TCharacterCheer;
  end;
  TSpectatorSite=record
    Key,Count:Integer;
    Position:TPathPosition;
    Center,Forward:TVector3;
    Width,Distance:Single;
    Terminal:Boolean;
  end;
  TSpectatorSites=array of TSpectatorSite;
function BuildSpectatorSites(Path:TGamePath;Seed:Cardinal):TSpectatorSites;
function SpectatorHome(Path:TGamePath;const Site:TSpectatorSite;Member:Integer;
  out Position:TPathPosition;out Side:Single):TVector3;
procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean=False;HasCompany:Boolean=False;Dances:Boolean=False);
function SpectatorDances(SiteSeed:Cardinal;Member:Integer;Terminal:Boolean):Boolean;
function SpectatorActionName(Action:TSpectatorAction):string;
procedure SpectatorJumpMotion(Cycle:Single;out Height,Velocity,Acceleration:Single);
implementation
uses Math;
function Noise(Seed:Cardinal):Cardinal;
var V:QWord;
begin V:=QWord(Seed)*1664525+1013904223;Result:=Cardinal(V and $ffffffff)end;
function BuildSpectatorSites(Path:TGamePath;Seed:Cardinal):TSpectatorSites;
var I,N,Segment,Serial:Integer;D:array of Single;Total,Next,Gap,T:Single;
  Loop:Boolean;P:TPathPosition;
  procedure Add(At:Single;Count:Integer;Terminal:Boolean);
  var S:TSpectatorSite;
  begin
    while(Segment<Path.PointCount-2)and(D[Segment+1]<At)do Inc(Segment);
    P.Segment:=Segment;P.T:=EnsureRange((At-D[Segment])/Max(0.001,D[Segment+1]-D[Segment]),0,1);
    S:=Default(TSpectatorSite);S.Position:=P;S.Center:=Path.RoadCenterAt(P);
    S.Width:=Path.RoadWidthAt(P);S.Forward:=Path.FollowDirectionXZ(P);
    if(S.Width<1.8)or(S.Width>24)or(S.Forward.LengthSqr<0.5)then Exit;
    S.Key:=Length(Result);S.Count:=Count;S.Terminal:=Terminal;S.Distance:=At;
    N:=Length(Result);SetLength(Result,N+1);Result[N]:=S;
  end;
begin
  Result:=nil;if(Path=nil)or(Path.PointCount<3)then Exit;
  SetLength(D,Path.PointCount);D[0]:=0;
  for I:=1 to High(D)do D[I]:=D[I-1]+(Path.GetPathPointWorld(I)-Path.GetPathPointWorld(I-1)).Length;
  Total:=D[High(D)];if Total<45 then Exit;
  Loop:=(Path.GetPathPointWorld(0)-Path.GetPathPointWorld(Path.PointCount-1)).Length<35;
  Segment:=0;Add(Min(7,Total*0.05),8,True);Serial:=0;
  Next:=190+(Seed mod 80);
  while(Next<Total-90)and(Length(Result)<4094)do begin
    Inc(Serial);
    { Keep both solitary spectators and pairs on the same route. The low bit
      of the LCG above is constant for these odd serials, so it cannot choose
      this distribution. Stagger the small-site sizes, with a seeded phase. }
    if Odd(Serial)then Add(Next,1+((Serial div 2+Integer(Seed and 1))mod 2),False)
    else Add(Next,3+Integer(Noise(Seed+Cardinal(Serial))mod 3),False);
    Next:=Next+190+Noise(Seed+Cardinal(Serial*31))mod 100;
  end;
  if not Loop then Add(Max(15,Total-8),8,True);
end;
function SpectatorHome(Path:TGamePath;const Site:TSpectatorSite;Member:Integer;
  out Position:TPathPosition;out Side:Single):TVector3;
var F,R:TVector3;W:Single;
begin
  Side:=1;if Odd(Member+Site.Key)then Side:=-1;
  Position:=Site.Position;
  Path.AdvanceFollow(Position,(Member div 2)*1.65);
  F:=Path.FollowDirectionXZ(Position);R:=Vector3(-F.Z,0,F.X);
  W:=Path.RoadWidthAt(Position);
  Result:=Path.RoadCenterAt(Position)+R*(Side*(W*0.5+1.0+(Member mod 3)*0.16));
end;
function SpectatorDances(SiteSeed:Cardinal;Member:Integer;Terminal:Boolean):Boolean;
begin
  if Terminal then
    { Crowd density always retains members 0 and 5 of the starting group.
      Give one the rhythmic greeting, leaving the other free to wave. }
    Result:=(Member=Integer(SiteSeed and 1)*5) or (Member=2+Integer((SiteSeed shr 1) and 1))
  else Result:=(QWord(SiteSeed)+Cardinal(Member))mod 5=2;
end;

procedure SpectatorJumpMotion(Cycle:Single;out Height,Velocity,Acceleration:Single);
const FlightTime=0.38;TakeoffSpeed=9.81*FlightTime/2;
  procedure Transition(T,Duration,H0,V0,A0,H1,V1,A1:Single);
  var X,C0,C1,C2,C3,C4,C5,D,E,F:Double;
  begin
    X:=EnsureRange(T/Duration,0,1);C0:=H0;C1:=V0*Duration;C2:=A0*Sqr(Duration)/2;
    D:=H1-C0-C1-C2;E:=V1*Duration-C1-2*C2;F:=A1*Sqr(Duration)-2*C2;
    C3:=10*D-4*E+F/2;C4:=-15*D+7*E-F;C5:=6*D-3*E+F/2;
    Height:=C0+X*(C1+X*(C2+X*(C3+X*(C4+X*C5))));
    Velocity:=(C1+X*(2*C2+X*(3*C3+X*(4*C4+X*5*C5))))/Duration;
    Acceleration:=(2*C2+X*(6*C3+X*(12*C4+X*20*C5)))/Sqr(Duration);
  end;
var T:Single;
begin
  { Continuous position, velocity and acceleration at all five boundaries.
    The same curve drives root height, leg compression and soft tissue. }
  if Cycle<0.20 then Transition(Cycle,0.20,0,0,0,-0.065,0,0)
  else if Cycle<0.32 then Transition(Cycle-0.20,0.12,-0.065,0,0,0,TakeoffSpeed,-9.81)
  else if Cycle<0.70 then begin
    T:=Cycle-0.32;Height:=TakeoffSpeed*T-4.905*T*T;
    Velocity:=TakeoffSpeed-9.81*T;Acceleration:=-9.81;
  end else if Cycle<0.82 then
    { Absorb the landing monotonically within 10 cm. Spreading this stop
      over 0.20 s made the quintic dip below its endpoint, rebound and pause
      before recovery. The remaining time belongs to standing back up. }
    Transition(Cycle-0.70,0.12,0,-TakeoffSpeed,-9.81,-0.10,0,0)
  else Transition(Cycle-0.82,0.28,-0.10,0,0,0,0,0);
end;

procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean;HasCompany:Boolean;Dances:Boolean);
var H:Cardinal;Envelope,P,Cycle,T,EnvelopeV,EnvelopeA,EnvelopeRate,Y,V,A:Single;
  Waiting:Boolean;
  procedure Change(Action:TSpectatorAction;Duration:Single);
  begin State.Action:=Action;State.Elapsed:=0;State.Duration:=Duration end;
begin
  Dt:=EnsureRange(Dt,0,0.1);State.Clock:=State.Clock+Dt;State.Elapsed:=State.Elapsed+Dt;
  State.Speed:=0;State.JumpHeight:=0;State.Gesture:=Default(TCharacterCheer);
  State.Gesture.Side:=1;if Odd(Seed)then State.Gesture.Side:=-1;
  State.Gesture.Phase:=State.Clock*(0.9+(Seed mod 7)*0.08)+(Seed mod 19)*0.12;
  State.Gesture.Rest:=1;
  Waiting:=StartArea and(RiderSpeed<0.45)and(RiderDistance<25);
  { The start crowd greets a rider who has just been placed on the grid.
    Locomotion still requires real forward movement. Idle conversation uses
    the replay clock, so pausing/seeking and offline recording remain exact. }
  if HasCompany and(State.Action in[saIdle,saCooldown])then begin
    T:=Frac((State.Clock+(Seed mod 13)*0.83)/(12+(Seed mod 5)))*(12+(Seed mod 5));
    P:=EnsureRange(Min(T/1.2,(5.5-T)/1.2),0,1);
    State.Gesture.Conversation:=P*P*(3-2*P);
  end;
  case State.Action of
    saIdle:if(RiderDistance<25)and((RiderSpeed>0.45)or
      (Waiting and(State.Elapsed>=0.15+(Seed mod 11)*0.09)))then begin
      { A potential accompanying runner waits for the rider to come level.
        Starting a wave at 25 m would put them in cooldown before that. }
      if not Waiting and CanRun and(Seed mod 4=0)and(RiderSpeed<12)and(RiderDistance>=11)then Exit;
      Inc(State.Reaction);H:=Noise(Seed+Cardinal(State.Reaction*173));
      if Dances and (Waiting or not (CanRun and (Seed mod 4=0))) then
        Change(saDance,4.3+(H mod 12)*0.1)
      else if Waiting then Change(saWave,2.8+(H mod 19)*0.1)
      else if CanRun and(Seed mod 4=0)and(RiderDistance<11)and(RiderSpeed<12)then Change(saRun,2.5+(H mod 16)*0.1)
      else case H mod 4 of
        0:Change(saJump,3.2);
        1:Change(saLean,2.8);
        else Change(saWave,3.5+(H mod 18)*0.1);
      end;
    end;
    saWave,saJump,saLean,saDance:begin
      P:=EnsureRange(State.Elapsed/Max(0.1,State.Duration),0,1);
      T:=State.Elapsed/0.55;EnvelopeRate:=1/0.55;
      if(State.Duration-State.Elapsed)/0.65<T then begin
        T:=(State.Duration-State.Elapsed)/0.65;EnvelopeRate:=-1/0.65;
      end;
      if(T<=0)or(T>=1)then begin EnvelopeV:=0;EnvelopeA:=0 end
      else begin
        EnvelopeV:=30*Sqr(T)*Sqr(T-1)*EnvelopeRate;
        EnvelopeA:=60*T*(2*T*T-3*T+1)*Sqr(EnvelopeRate);
      end;
      T:=EnsureRange(T,0,1);Envelope:=T*T*T*(10+T*(-15+6*T));
      if State.Action=saDance then State.Gesture.Dance:=Envelope
      else if State.Action=saLean then begin State.Gesture.Lean:=Envelope;State.Gesture.Wave:=Envelope*0.30 end
      else State.Gesture.Wave:=Envelope;
      if State.Action=saJump then begin
        { A single C2 curve replaces independent root/crouch oscillators. }
        Cycle:=Frac(State.Elapsed/1.10)*1.10;
        State.Gesture.Jump:=Envelope;
        SpectatorJumpMotion(Cycle,Y,V,A);
        State.JumpHeight:=Envelope*Max(0,Y);
        State.Gesture.Crouch:=Envelope*Max(0,-Y)/0.065;
        State.Gesture.VerticalVelocity:=Envelope*V+EnvelopeV*Y;
        State.Gesture.VerticalAcceleration:=Envelope*A+2*EnvelopeV*V+EnvelopeA*Y;
        State.Gesture.Airborne:=(Cycle>=0.32)and(Cycle<0.70);
        if(Cycle>=0.20)and(Cycle<0.32)then
          State.Gesture.ToeRoll:=Envelope*Sin((Cycle-0.20)/0.12*Pi/2)
        else if State.Gesture.Airborne then begin
          T:=(Cycle-0.32)/0.38;
          State.Gesture.Flight:=Envelope*Max(0.0001,Sin(Pi*T));
          State.Gesture.ToeRoll:=Envelope*(1-T);
        end;
      end;
      if State.Elapsed>=State.Duration then Change(saCooldown,10+(Seed mod 7));
    end;
    saRun:begin
      State.Gesture.Rest:=0;
      if not CanRun then begin Change(saReturn,12);Exit end;
      State.Speed:=Min(3.4,Max(2.4,RiderSpeed*0.85))*Min(1,State.Elapsed/0.7);
      State.Travel:=Min(14,State.Travel+State.Speed*Dt);
      if(State.Elapsed>=State.Duration)or(State.Travel>=14)or(RiderDistance>32)then Change(saReturn,12);
    end;
    saReturn:begin
      State.Gesture.Rest:=0;
      State.Speed:=-1.4;State.Travel:=Max(0,State.Travel-1.4*Dt);
      if State.Travel<=0 then begin State.Speed:=0;Change(saCooldown,15+(Seed mod 8))end;
    end;
    saCooldown:if(State.Elapsed>=State.Duration)and((RiderDistance>30)or Waiting)then Change(saIdle,0);
  end;
end;
function SpectatorActionName(Action:TSpectatorAction):string;
begin
  case Action of
    saIdle:Result:='idle';saWave:Result:='wave';saJump:Result:='jump';saLean:Result:='lean';
    saRun:Result:='run_along';saReturn:Result:='return';saCooldown:Result:='cooldown';saDance:Result:='dance';
  end;
end;
end.

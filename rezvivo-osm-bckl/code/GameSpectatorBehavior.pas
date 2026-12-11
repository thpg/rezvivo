unit GameSpectatorBehavior;
{$mode objfpc}{$H+}
interface
uses CastleVectors,GamePath,CharacterCheer;
const SpectatorCapacity=24;SpectatorCorridorSteps=5;SpectatorCorridorStep=4.0;
  SpectatorCullCenterY=1.16;SpectatorCullRadius=2.06;
type
  TSpectatorAction=(saIdle,saWave,saJump,saLean,saRun,saReturn,saCooldown,saDance,saWalk,saWalkBack,saClap);
  TSpectatorPasser=record
    Id:QWord;Position,Forward:TVector3;Speed:Single;
  end;
  TSpectatorPassers=array of TSpectatorPasser;
  TStanceTurn=record
    Foot:array[0..1] of Single;
    StepFrom,StepTo,Center:TVector2;
    Anchor:array[0..1] of TVector2;
    Gaze,Progress,StartYaw,EndYaw:Single;
    Swing,LastSwing:ShortInt;
    Initialized:Boolean;
  end;
  TSpectatorState=record
    Turn:TStanceTurn;
    WatchId:QWord;
    Action:TSpectatorAction;
    Elapsed,Duration,Travel,Speed,Clock,JumpHeight:Single;
    Reaction:Integer;
    Braking:Boolean;
    Gesture:TCharacterCheer;
  end;
  TSpectatorSite=record
    Key,Count:Integer;
    LayoutSeed:Cardinal;
    Position:TPathPosition;
    Center,Forward:TVector3;
    Width,Distance:Single;
    Terminal:Boolean;
  end;
  TSpectatorSites=array of TSpectatorSite;
function SelectPassingRider(const Passers:TSpectatorPassers;const Home:TVector3;
  Seed:Cardinal;Previous:QWord):Integer;
function SpectatorShoulderOffset(const Site:TSpectatorSite;Member:Integer):Single;
procedure FacePasser(var State:TSpectatorState;Seed:Cardinal;Dt,TargetYaw,HomeYaw:Single;
  Moving:Boolean;var BodyYaw:Single);
function BuildSpectatorSites(Path:TGamePath;Seed:Cardinal):TSpectatorSites;
function SpectatorHome(Path:TGamePath;const Site:TSpectatorSite;Member:Integer;
  out Position:TPathPosition;out Side:Single):TVector3;
procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean=False;HasCompany:Boolean=False;Dances:Boolean=False;CanWalk:Boolean=False);
function WaitingGesture(Seed:Cardinal;Clock:Single):TCharacterCheer;
function PersonRoleName(Action:TSpectatorAction):string;
function WaitingPoseName(Pose:TWaitingPose):string;
function PersonIsWalking(Action:TSpectatorAction):Boolean;
function WantsRoadsideStop(const State:TSpectatorState;Seed:Cardinal;Distance,RiderSpeed:Single):Boolean;
procedure StepPassingPerson(var State:TSpectatorState;Seed:Cardinal;Dt,Distance,RiderSpeed,Speed:Single;
  OnShoulder:Boolean);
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
    S.Key:=Length(Result);S.LayoutSeed:=Noise(Seed xor Cardinal(S.Key*131));S.Count:=Count;S.Terminal:=Terminal;S.Distance:=At;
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
const Along:array[0..7] of Single=(0,1.75,0.95,2.84,4.72,6.52,5.81,3.98);
var F,R:TVector3;W,Distance:Single;
begin
  Side:=1;
  if Site.Count<=2 then begin
    if Odd(Site.Key) then Side:=-1;
    Distance:=Member*(0.95+0.07*(Site.LayoutSeed mod 5));
  end else begin
    if Odd(Member+Site.Key)then Side:=-1;
    Distance:=Along[Member and 7];
    { A pair and a loose trio on the busier verge. The end member has
      room beyond the others even on a narrow shoulder. }
    if Site.Terminal and (Member=6) then begin
      Side:=-Side;Distance:=8.45+0.19*((Site.LayoutSeed shr 4) mod 5);
    end;
    if Site.LayoutSeed and 1<>0 then Distance:=8.90-Distance;
    Distance:=Distance+0.055*((Site.LayoutSeed shr ((Member mod 5)+1)) mod 5);
  end;
  Position:=Site.Position;
  Path.AdvanceFollow(Position,Distance);
  F:=Path.FollowDirectionXZ(Position);R:=Vector3(-F.Z,0,F.X);
  W:=Path.RoadWidthAt(Position);
  Result:=Path.RoadCenterAt(Position)+R*(Side*(W*0.5+SpectatorShoulderOffset(Site,Member)));
end;
function SelectPassingRider(const Passers:TSpectatorPassers;const Home:TVector3;
  Seed:Cardinal;Previous:QWord):Integer;
var I:Integer;D:TVector3;D2,Range,Along,Lateral,Score,Best:Single;
begin
  Result:=-1;Best:=1e20;
  for I:=0 to High(Passers) do with Passers[I] do begin
    if (Id=0) or (Speed<0.35) then Continue;
    D:=Home-Position;D2:=D.X*D.X+D.Z*D.Z;
    if (D2>48*48) or (Abs(D.Y)>4) then Continue;
    Range:=Sqrt(D2);Along:=D.X*Forward.X+D.Z*Forward.Z;
    Lateral:=Abs(D.X*Forward.Z-D.Z*Forward.X);
    if (Range>12) and (Lateral>8) then Continue;
    Score:=Range*0.64+Lateral*0.7;
    if Along>0 then Score:=Score+Min(7.0,Along/Max(1,Speed))*0.55
    else Score:=Score+Min(18.0,-Along*1.3);
    if Previous=Id then Score:=Score-5.0;
    Score:=Score+0.13*((Cardinal(Id) xor Seed) mod 7);
    if Score<Best then begin Best:=Score;Result:=I end;
  end;
end;
function AngleDelta(A,B:Single):Single;inline;
begin
  Result:=A-B;
  while Result>Pi do Result:=Result-2*Pi;
  while Result< -Pi do Result:=Result+2*Pi;
end;

procedure FacePasser(var State:TSpectatorState;Seed:Cardinal;Dt,TargetYaw,HomeYaw:Single;
  Moving:Boolean;var BodyYaw:Single);
var Error,Spacing,Threshold,NewHeading,T,P,Lift,Attention,Desired,LookError:Single;I:Integer;
begin
  with State.Turn do begin
    if Moving then begin
      BodyYaw:=BodyYaw+EnsureRange(AngleDelta(TargetYaw,BodyYaw),-2.4*Dt,2.4*Dt);
      Initialized:=False;
      Center:=Center*Max(0.0,1-8*Dt);
      for I:=0 to 1 do begin Anchor[I]:=Center;State.Gesture.StepX[I]:=0;State.Gesture.StepZ[I]:=0 end;
      Exit;
    end;
    if not Initialized then begin
      Foot[0]:=BodyYaw;Foot[1]:=BodyYaw;Gaze:=BodyYaw;
      Swing:=-1;Initialized:=True;
    end;
    Attention:=1;
    if State.Action in [saIdle,saCooldown] then begin
      if State.Gesture.WaitingPose=wpPhone then Attention:=0.16
      else Attention:=0.63+(Seed mod 4)*0.09;
      Attention:=Attention*(1-0.72*State.Gesture.Conversation);
    end;
    Desired:=HomeYaw+Attention*AngleDelta(TargetYaw,HomeYaw);
    LookError:=AngleDelta(Desired,Gaze);
    Gaze:=Gaze+EnsureRange(LookError,-2.75*Dt,2.75*Dt);
    Error:=AngleDelta(Gaze,BodyYaw);
    Spacing:=AngleDelta(Foot[0],Foot[1]);
    Threshold:=0.60+0.045*(Seed mod 5);
    if (Swing<0) and (Dt>0) and (State.Gesture.Jump<0.01) and (State.Gesture.Dance<0.20) then begin
      if Abs(Spacing)>0.12 then begin
        { Close the trailing foot even when the rider stops halfway through a turn. }
        if LastSwing=0 then Swing:=1 else Swing:=0;
        NewHeading:=Foot[1-Swing];
      end else if Abs(Error)>Threshold then begin
        if Error>0 then Swing:=1 else Swing:=0;
        NewHeading:=BodyYaw+EnsureRange(Error*0.74,-0.60,0.60);
      end;
      if Swing>=0 then begin
        StartYaw:=Foot[Swing];EndYaw:=StartYaw+AngleDelta(NewHeading,StartYaw);
        StepFrom:=Anchor[Swing];
        StepTo:=Vector2(0.135*(Sin(NewHeading)-Sin(HomeYaw)),
          0.135*(Cos(NewHeading)-Cos(HomeYaw)));
        Progress:=0;LastSwing:=Swing;
      end;
    end;
    Lift:=0;
    if Swing>=0 then begin
      Progress:=Min(1.0,Progress+Dt/(0.28+0.018*(Seed mod 5)));
      P:=Progress;T:=P*P*(3-2*P);
      Foot[Swing]:=StartYaw+(EndYaw-StartYaw)*T;
      Anchor[Swing]:=StepFrom+(StepTo-StepFrom)*T;
      Lift:=Sqr(Sin(Pi*P));
      if Progress>=1 then begin Foot[Swing]:=EndYaw;Swing:=-1;Lift:=0 end;
    end;
    BodyYaw:=Foot[0]+0.5*AngleDelta(Foot[1],Foot[0]);
    Center:=(Anchor[0]+Anchor[1])*0.5;
    for I:=0 to 1 do begin
      State.Gesture.StepX[I]:=(Anchor[I].X-Center.X)*Cos(BodyYaw)-(Anchor[I].Y-Center.Y)*Sin(BodyYaw);
      State.Gesture.StepZ[I]:=(Anchor[I].X-Center.X)*Sin(BodyYaw)+(Anchor[I].Y-Center.Y)*Cos(BodyYaw);
      State.Gesture.FootYaw[I]:=AngleDelta(Foot[I],BodyYaw);
      if I=Swing then State.Gesture.StepLift[I]:=Lift else State.Gesture.StepLift[I]:=0;
    end;
    State.Gesture.LookYaw:=EnsureRange(AngleDelta(Gaze,BodyYaw),-1.12,1.12);
    State.Gesture.EyeYaw:=EnsureRange(AngleDelta(Desired,Gaze)+0.15*State.Gesture.LookYaw,-0.30,0.30);
  end;
end;

function SpectatorShoulderOffset(const Site:TSpectatorSite;Member:Integer):Single;
const Depth:array[0..7] of Single=(1.04,1.74,1.92,1.08,1.33,1.12,1.03,1.95);
begin
  Result:=Depth[(Member+Integer(Site.LayoutSeed mod 8)) and 7]+0.03*((Site.LayoutSeed shr 4) mod 5);
end;
function SpectatorDances(SiteSeed:Cardinal;Member:Integer;Terminal:Boolean):Boolean;
begin
  if Terminal then
    Result:=Member=Integer(SiteSeed and 1)*5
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

function WaitingGesture(Seed:Cardinal;Clock:Single):TCharacterCheer;
const Poses:array[0..7] of TWaitingPose=(wpClasp,wpPhone,wpHip,wpEasy,wpFlag,wpFold,wpFlag,wpLookout);
begin
  Result:=Default(TCharacterCheer);
  Result.WaitingPose:=Poses[Seed and 7];Result.WaveStyle:=TWaveStyle((Seed div 3) mod 3);
  Result.Side:=1;if Odd(Seed xor (Seed shr 3)) then Result.Side:=-1;
  Result.Stagger:=(Integer(((Seed and 7)*5) and 7)-3.5)*0.014;
  Result.StanceWidth:=0.006+(Seed mod 5)*0.006;
  Result.SupportSide:=(Integer(((Seed and 7)*3) and 7)-3.5)/3.5;
  Result.Phase:=Clock*(0.9+(Seed mod 7)*0.08)+(Seed mod 19)*0.12;
  Result.Rest:=1;
end;

function PersonIsWalking(Action:TSpectatorAction):Boolean;
begin Result:=Action in [saWalk,saWalkBack] end;

function PersonRoleName(Action:TSpectatorAction):string;
begin
  if PersonIsWalking(Action) then Result:='pedestrian' else Result:='spectator';
end;
function WaitingPoseName(Pose:TWaitingPose):string;
const Names:array[TWaitingPose] of string=('relaxed','hands_together','hand_on_hip','folded_arms','lookout','phone','flag');
begin Result:=Names[Pose] end;

function WantsRoadsideStop(const State:TSpectatorState;Seed:Cardinal;Distance,RiderSpeed:Single):Boolean;
begin
  Result:=(State.Action=saWalk) and (State.Elapsed>=State.Duration) and (Seed mod 3<>0)
    and (RiderSpeed>0.6) and (Distance>=4) and (Distance<28);
end;

procedure StepPassingPerson(var State:TSpectatorState;Seed:Cardinal;Dt,Distance,RiderSpeed,Speed:Single;
  OnShoulder:Boolean);
var Still:Single;
  procedure WalkAgain;
  begin State.Action:=saWalk;State.Elapsed:=0;State.Duration:=27+Seed mod 13 end;
begin
  if Dt<=0 then Exit;
  Dt:=Min(Dt,0.1);
  Still:=EnsureRange(1-Abs(Speed)/0.85,0,1);Still:=Still*Still*(3-2*Still);
  if State.Action=saWalk then begin
    State.Elapsed:=State.Elapsed+Dt;State.Clock:=State.Clock+Dt;
    State.Gesture:=WaitingGesture(Seed,State.Clock);State.Gesture.Rest:=Still;
    if OnShoulder and WantsRoadsideStop(State,Seed,Distance,RiderSpeed) then begin
      State.Action:=saIdle;State.Elapsed:=0;State.Duration:=0;
    end;
  end else if not OnShoulder then WalkAgain
  else if (State.Action=saIdle) and (Abs(Speed)>0.18) then begin
    State.Clock:=State.Clock+Dt;State.Elapsed:=State.Elapsed+Dt;
    State.Gesture:=WaitingGesture(Seed,State.Clock);State.Gesture.Rest:=Still;
    if State.Elapsed>3 then WalkAgain;
  end else begin
    { The passerby has already seen the rider. Finish that greeting even if
      the bike passes the shoulder while the walker is slowing down. }
    StepSpectator(State,Seed,Dt,Min(Distance,22),Max(RiderSpeed,0.7),False,False,False,
      SpectatorDances(Seed,0,False));
    if (State.Action=saCooldown) and (State.Elapsed>1.3) then WalkAgain;
  end;
end;

procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean;HasCompany:Boolean;Dances:Boolean;CanWalk:Boolean);
var H:Cardinal;Envelope,P,Cycle,T,EnvelopeV,EnvelopeA,EnvelopeRate,Y,V,A:Single;
  Waiting,Interested:Boolean;PreviousSpeed,ReactDistance:Single;
  procedure Change(Action:TSpectatorAction;Duration:Single);
  begin State.Action:=Action;State.Elapsed:=0;State.Duration:=Duration;State.Braking:=False end;
begin
  if Dt<=0 then Exit;
  Dt:=Min(Dt,0.1);State.Clock:=State.Clock+Dt;State.Elapsed:=State.Elapsed+Dt;
  PreviousSpeed:=Abs(State.Speed);State.Speed:=0;State.JumpHeight:=0;State.Gesture:=WaitingGesture(Seed,State.Clock);
  Waiting:=StartArea and(RiderSpeed<0.45)and(RiderDistance<25);
  Interested:=not (StartArea or HasCompany) or not ((Seed and 7) in [2,5]);
  ReactDistance:=10.0+1.65*(((Seed and 7)*3) and 7);
  if not (StartArea or HasCompany) then ReactDistance:=24;
  { The start crowd greets a rider who has just been placed on the grid.
    Locomotion still requires real forward movement. Idle conversation uses
    the replay clock, so pausing/seeking and offline recording remain exact. }
  if HasCompany and(State.Action in[saIdle,saCooldown])then begin
    T:=Frac((State.Clock+(Seed mod 13)*0.83)/(12+(Seed mod 5)))*(12+(Seed mod 5));
    P:=EnsureRange(Min(T/1.2,(5.5-T)/1.2),0,1);
    State.Gesture.Conversation:=P*P*(3-2*P);
  end;
  case State.Action of
    saIdle:if CanWalk and (RiderDistance>30) and (State.Elapsed>9+(Seed mod 7)) then begin
      if State.Travel>1 then Change(saWalkBack,0) else Change(saWalk,0);
    end else if Interested and (RiderDistance<ReactDistance) and ((RiderSpeed>0.45) or
      (Waiting and ((Seed and 7) in [3,4]) and (State.Elapsed>=0.6+(Seed mod 5)*0.83))) then begin
      { A potential accompanying runner waits for the rider to come level.
        Starting a wave at 25 m would put them in cooldown before that. }
      if not Waiting and not Dances and CanRun and(Seed mod 4=0)and(RiderSpeed<12)and(RiderDistance>=11)then Exit;
      Inc(State.Reaction);H:=Noise(Seed+Cardinal(State.Reaction*173));
      if Dances then
        Change(saDance,4.3+(H mod 12)*0.1)
      else if not Waiting and CanRun and(Seed mod 4=0)and(RiderDistance<11)and(RiderSpeed<12)then Change(saRun,2.5+(H mod 16)*0.1)
      else if (HandItemFor(State.Gesture.WaitingPose)=hiNone) and ((Seed and 7) in [0,3,7]) then
        Change(saClap,2.9+(H mod 15)*0.14)
      else if Waiting or (HandItemFor(State.Gesture.WaitingPose)<>hiNone) then Change(saWave,3.1+(H mod 16)*0.15)
      else case (H shr 9) mod 4 of
        0:Change(saJump,3.2);
        1:Change(saLean,2.8);
        else Change(saWave,3.5+(H mod 18)*0.1);
      end;
    end;
    saWave,saJump,saLean,saDance,saClap:begin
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
      if State.Action=saClap then State.Gesture.Clap:=Envelope
      else if State.Action=saDance then State.Gesture.Dance:=Envelope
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
    saWalk,saWalkBack:begin
      if State.Action=saWalk then P:=14-State.Travel else P:=State.Travel;
      T:=Min(1.0,Min(State.Elapsed/0.85,Sqrt(Max(0,P/0.75))));
      State.Speed:=(1.05+0.08*(Seed mod 5))*T;
      State.Braking:=State.Braking or ((RiderDistance<16) and (RiderSpeed>0.6) and (State.Elapsed>2));
      if State.Braking then State.Speed:=Min(State.Speed,Max(0,PreviousSpeed-1.65*Dt));
      T:=Min(1.0,State.Speed/0.85);
      if State.Action=saWalkBack then State.Speed:=-State.Speed;
      State.Travel:=EnsureRange(State.Travel+State.Speed*Dt,0,14);
      State.Gesture.Rest:=Sqr(1-T);
      if (P<0.02) or (State.Braking and (Abs(State.Speed)<0.01)) then Change(saIdle,0);
    end;
    saCooldown:if CanWalk and (State.Elapsed>2.5+Seed mod 4) and
      ((RiderDistance>26) or (Waiting and HasCompany and (State.Reaction>=2))) then begin
      if State.Travel>1 then Change(saWalkBack,0) else Change(saWalk,0);
    end else if(State.Elapsed>=State.Duration)and((RiderDistance>30)or Waiting)then Change(saIdle,0);
  end;
end;
function SpectatorActionName(Action:TSpectatorAction):string;
begin
  case Action of
    saIdle:Result:='idle';saWave:Result:='wave';saJump:Result:='jump';saLean:Result:='lean';
    saRun:Result:='run_along';saReturn:Result:='return';saCooldown:Result:='cooldown';saDance:Result:='dance';
    saWalk:Result:='walk';saWalkBack:Result:='walk_back';saClap:Result:='clap';
  end;
end;
end.

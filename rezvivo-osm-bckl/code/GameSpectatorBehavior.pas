unit GameSpectatorBehavior;
{$mode objfpc}{$H+}
interface
uses CastleVectors,GamePath,CharacterCheer;
const
  { Mobile shows at most four of eight people per large roadside group.
    Reuse the same eight fitted pairs of summer/winter outfits across sites. }
  SpectatorCapacity={$ifdef ANDROID}8{$else}24{$endif};
  SpectatorCorridorSteps=5;SpectatorCorridorStep=4.0;
  MaxSpectatorPoseJobs=3;
  MaxSpectatorPoseDebt=0.60;
  SpectatorCullCenterY=1.16;SpectatorCullRadius=2.06;
type
  TSpectatorPosePick=record
    Slot:Integer;
    Distance,Interval,Priority:Single;
  end;
  TSpectatorPosePicks=record
    Count:Integer;
    Items:array[0..MaxSpectatorPoseJobs-1] of TSpectatorPosePick;
  end;
  TSpectatorSurfaceQuery=function(X,Z,ReferenceY:Single;AllowFootway:Boolean;out Y:Single;out Available:Boolean):Boolean of object;
  TSpectatorAction=(saIdle,saWave,saJump,saLean,saRun,saReturn,saCooldown,saDance,saWalk,saWalkBack,saClap);
  TSpectatorPasser=record
    Id:QWord;Position,Forward:TVector3;Speed:Single;
  end;
  TSpectatorPassers=array of TSpectatorPasser;
TStanceTurn=record
    Foot:array[0..1] of Single;
    StepFrom,StepTo,Center:TVector2;
    Anchor:array[0..1] of TVector2;
    Gaze,GazeRate,EyeOffset,PointRate,Progress,StartYaw,EndYaw:Single;
    { A persistent direction can warrant a new stance. Changes in gaze
      during the swing never move the landing spot. }
    Intent,Goal,Duration,Delay,Twist,LiftScale,TwistRate:Single;
    HeelYaw:array[0..1] of Single;
    HeelStart,Balance,BalanceRate,ReleaseTime:Single;
    Swing,RearSide:ShortInt;
    Initialized,Adjusting,Closing,Pivot:Boolean;
  end;
  TSpectatorPeer=record
    Time,Yaw,Pitch:Single;
    First,ShowRider:Boolean;
  end;
  PSpectatorPeer=^TSpectatorPeer;
  TSpectatorState=record
    Turn:TStanceTurn;
    WatchId:QWord;
    Action:TSpectatorAction;
    Elapsed,Duration,Travel,Speed,Clock,JumpHeight,RestRate:Single;
    Reaction:Integer;
    RestPosture:TRestPosture;
    PostureProgress,SeatSupport,ReactionDelay:Single;
    Rising,ReturningToRest:Boolean;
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
function SpectatorCorridorClear(const A,B:TVector3;Query:TSpectatorSurfaceQuery):Boolean;
function SpectatorShoulderOffset(const Site:TSpectatorSite;Member:Integer):Single;
procedure FacePasser(var State:TSpectatorState;Seed:Cardinal;Dt,TargetYaw,HomeYaw:Single;
  Moving:Boolean;var BodyYaw:Single;Forecast:Single=0);
function PassingYawChange(const Rider:TSpectatorPasser;const Observer:TVector3):Single;
procedure OrientSpectatorGround(var Cue:TCharacterCheer;Travel,Yaw,GradeX,GradeZ:Single);
function SpectatorSelected(Site,Member,Quality:Integer):Boolean;inline;
function BuildSpectatorSites(Path:TGamePath;Seed:Cardinal):TSpectatorSites;
function SpectatorHome(Path:TGamePath;const Site:TSpectatorSite;Member:Integer;
  out Position:TPathPosition;out Side:Single;AlongOffset:Single=0):TVector3;
procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean=False;HasCompany:Boolean=False;Dances:Boolean=False;CanWalk:Boolean=False;
  Peer:PSpectatorPeer=nil;SnowCovered:Boolean=False);
function WaitingGesture(Seed:Cardinal;Clock:Single):TCharacterCheer;
function SpectatorRestPosture(Seed:Cardinal;Terminal:Boolean):TRestPosture;
function SpectatorPoseInterval(const Cue:TCharacterCheer;Distance,Speed:Single):Single;
procedure StartSpectatorRest(var State:TSpectatorState;Posture:TRestPosture);
function PersonRoleName(Action:TSpectatorAction):string;
function WaitingPoseName(Pose:TWaitingPose):string;
function PersonIsWalking(Action:TSpectatorAction):Boolean;
function WantsRoadsideStop(const State:TSpectatorState;Seed:Cardinal;Distance,RiderSpeed:Single):Boolean;
procedure StepPassingPerson(var State:TSpectatorState;Seed:Cardinal;Dt,Distance,RiderSpeed,Speed:Single;
  OnShoulder:Boolean);
function SpectatorDances(SiteSeed:Cardinal;Member:Integer;Terminal:Boolean):Boolean;
function SpectatorActionName(Action:TSpectatorAction):string;
procedure SpectatorJumpMotion(Cycle:Single;out Height,Velocity,Acceleration:Single);
procedure OfferSpectatorPose(var Picks:TSpectatorPosePicks;Slot:Integer;
  Distance,Interval,Debt,Remainder:Single);

implementation
uses Math;
function Noise(Seed:Cardinal):Cardinal;
var V:QWord;
begin V:=QWord(Seed)*1664525+1013904223;Result:=Cardinal(V and $ffffffff)end;
function SpectatorSelected(Site,Member,Quality:Integer):Boolean;
const CrowdOrder:array[0..7] of Integer=(0,2,1,3,3,0,2,1);
begin
  Result:=CrowdOrder[(Member+Site) and 7]<Quality;
end;
function BuildSpectatorSites(Path:TGamePath;Seed:Cardinal):TSpectatorSites;
var I,N,Segment,Serial:Integer;D:array of Single;Total,Next,Gap,T:Single;
  Loop:Boolean;P:TPathPosition;
  procedure Add(At:Single;Count:Integer;Terminal:Boolean);
  var S:TSpectatorSite;
  begin
    while(Segment<Path.PointCount-2)and(D[Segment+1]<At)do Inc(Segment);
    P.Segment:=Segment;P.T:=EnsureRange((At-D[Segment])/Max(0.001,D[Segment+1]-D[Segment]),0,1);
    if Path.WalledVergeAt(P) then Exit;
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
  out Position:TPathPosition;out Side:Single;AlongOffset:Single):TVector3;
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
  Path.AdvanceFollow(Position,Distance+AlongOffset);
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

function PassingYawChange(const Rider:TSpectatorPasser;const Observer:TVector3):Single;
const Horizon=0.76;
var X,Z,D2,Travel:Single;
begin
  { Only the feet need a forecast: the rider can cross the spectator's
    view during the time it takes to commit and make a single step. }
  X:=Rider.Position.X-Observer.X;Z:=Rider.Position.Z-Observer.Z;
  D2:=X*X+Z*Z;
  if (Rider.Speed<0.35) or (D2<0.1) then Exit(0);
  Travel:=Horizon*Min(Rider.Speed,22);
  Result:=ArcTan2(Travel*(Rider.Forward.X*Z-Rider.Forward.Z*X),
    D2+Travel*(Rider.Forward.X*X+Rider.Forward.Z*Z));
end;

function ReleasePhase(Pivot:Boolean):Single;inline;
begin
  if Pivot then Result:=0.12 else Result:=0.21;
end;

procedure SettleValue(var X,V:Single;Goal,Rate,Dt:Single);
var Decay,Error,Start:Single;
begin
  { Exact critically damped response for a constant goal. }
  if (X=Goal) and (V=0) then Exit;
  Decay:=Exp(-Rate*Dt);
  Error:=X-Goal;
  Start:=V+Rate*Error;
  X:=Goal+(Error+Start*Dt)*Decay;
  V:=(V-Rate*Start*Dt)*Decay;
  if Abs(X-Goal)+Abs(V)<0.00005 then begin X:=Goal;V:=0 end;
end;

function Ease(T:Single):Single;inline;
begin
  T:=EnsureRange(T,0,1);
  Result:=T*T*(3-2*T);
end;

procedure OrientSpectatorGround(var Cue:TCharacterCheer;Travel,Yaw,GradeX,GradeZ:Single);
const SampleDistance=0.35;
var Weight,Sn,Cs:Single;
begin
  { The two grade probes describe the patch at the resting spot only.
    Fade the contact plane across that patch in both directions. }
  Cue.GroundX:=0;Cue.GroundZ:=0;
  if Travel>=SampleDistance then Exit;
  Weight:=1-Ease(Travel/SampleDistance);
  SinCos(Yaw,Sn,Cs);
  Cue.GroundX:=(GradeX*Cs-GradeZ*Sn)*Weight;
  Cue.GroundZ:=(GradeX*Sn+GradeZ*Cs)*Weight;
end;

function TurnMean(const Turn:TStanceTurn):Single;inline;
begin
  Result:=Turn.Foot[0]+0.5*AngleDelta(Turn.Foot[1],Turn.Foot[0]);
end;

procedure LookToward(var Turn:TStanceTurn;Target,Dt:Single);
const Peak=2.74;Gain=10.6;Acceleration=15.8;
var Gap,Rate,Prev,Delta,H:Single;
begin
  { A passing group can replace a receding target with one approaching
    from the other side. Slow down before crossing the new bearing and
    retain momentum if it is already coming back. Never snap to it. }
  while Dt>0 do begin
    H:=Min(Dt,0.034);
    Gap:=AngleDelta(Target,Turn.Gaze);
    Rate:=Gap*Gain;
    Rate:=Rate/Sqrt(1+Sqr(Rate/Peak));
    Prev:=Turn.GazeRate;
    Delta:=EnsureRange(Rate-Prev,-Acceleration*H,Acceleration*H);
    Turn.GazeRate:=Prev+Delta;
    Turn.Gaze:=Turn.Gaze+(Prev+0.5*Delta)*H;
    Dt:=Dt-H;
  end;
end;

function AcquireEyes(var Turn:TStanceTurn;Target,Look,Dt:Single):Single;inline;
var Want,Delta:Single;
begin
  { Fast eye movement leads the neck, even when the passing cyclist
    changes. Limit a full left-to-right transfer to several samples. }
  Want:=EnsureRange(AngleDelta(Target,Turn.Gaze)+0.15*Look,-0.30,0.30);
  Delta:=(Want-Turn.EyeOffset)*Min(1.0,33.0*Dt);
  Turn.EyeOffset:=Turn.EyeOffset+EnsureRange(Delta,-6.2*Dt,6.2*Dt);
  Result:=Turn.EyeOffset;
end;

procedure PlanStance(var Turn:TStanceTurn;Seed:Cardinal;
  Dt,Desired,HomeYaw,Peer,Forecast:Single;Returning:Boolean);
var Mid,Delta,GazeDelta,Threshold,Trigger,Gap,A,B,Split,Travel,Heading,Reach,Lead,Reserve:Single;
    I,Opening:Integer;
begin
  with Turn do begin
    Delay:=Max(0.0,Delay-Dt);
    Mid:=TurnMean(Turn);
    Delta:=AngleDelta(Desired,Mid);
    GazeDelta:=AngleDelta(Gaze,Mid);
    { An approaching rider can take strain OFF the stance. Do not start
      toward a future bearing which has not yet been seen. }
    if Forecast*Delta<0 then begin
      Delta:=Sign(Delta)*Max(0.0,Abs(Delta)-Abs(Forecast));
      Desired:=Mid+Delta;
    end;
    if Returning then begin
      Goal:=Mid+AngleDelta(HomeYaw,Mid);Adjusting:=True;Intent:=0;
    end else begin
      { The gaze must actually reach the edge of comfortable tracking
        and stay on that side. A glance or two riders crossing do not
        accumulate two halves of a request. }
      { A very large turn merits carrying the pelvis further round.
        Keep some rotation in reserve for the shoulders and neck. }
      Reserve:=0.94+0.021*(Seed mod 4)-0.25*Peer-
        0.173*Ease((Abs(AngleDelta(Desired,HomeYaw))-1.61)/0.38);
      if Adjusting then begin
        Gap:=AngleDelta(Goal,Mid);
        if (Delta*Gap<0) or (Abs(Delta)<0.70) then begin
          Adjusting:=False;
          { A new target can cancel loading the support leg, but not
            change the landing point once a shoe is off the ground. }
          if (Swing>=0) and (Progress<=ReleasePhase(Pivot)) then Swing:=-1;
        end
        else if Abs(Delta)>Abs(Gap)+Reserve+0.055 then
          Goal:=Mid+Delta-Sign(Delta)*Reserve;
      end;
      Threshold:=1.337+0.026*(Seed mod 7)-0.30*Peer;
      Trigger:=0.33+0.031*((Seed div 3) mod 6);
      if (not Adjusting) and (Abs(Delta)>Threshold) and (GazeDelta*Delta>0)
         and (Abs(GazeDelta)>0.42) then begin
        { The threshold was crossed between two samples. Charge half
          of that first interval, especially at a low simulation rate. }
        if Intent*Delta<=0 then Intent:=Sign(Delta)*(0.5*Dt)
        else Intent:=Intent+Sign(Delta)*Dt;
        if (Abs(Intent)>=Trigger) and (Abs(GazeDelta)>Threshold-0.16) then begin
          Goal:=Mid+Delta-Sign(Delta)*Reserve;
          Adjusting:=True;Intent:=0;
        end;
      end else Intent:=0;
    end;
    if (Swing>=0) or (Delay>0) or not Adjusting then Exit;
    Gap:=AngleDelta(Goal,Mid);
    Split:=AngleDelta(Foot[0],Foot[1]);
    A:=Gap-0.5*Split;B:=Gap+0.5*Split;
    if Returning then begin
      if Max(Abs(A),Abs(B))<0.0001 then begin Adjusting:=False;Exit end;
    end else begin
      { An open stance is a valid resting pose. Never square the feet
        solely because one of them has moved. }
      if (Abs(Gap)<0.236) or ((Abs(Gap)<0.397) and (Split>0.26)
        and (Abs(Delta)<1.15-0.13*Peer)) then begin Adjusting:=False;Delay:=0.54;Exit end;
    end;
    { +X is the model's left. Open on the side of the turn, then
      transfer only as far as necessary onto that new support. }
    if Gap>=0 then Opening:=0 else Opening:=1;
    I:=Opening;
    if Split>0.20 then I:=1-Opening;
    if Returning and (Abs(A-B)>0.001) and (A*B<=0.0) then
      if Abs(A)>Abs(B) then I:=0 else I:=1;
    if (I=0) and (Abs(A)<0.001) then I:=1
    else if (I=1) and (Abs(B)<0.001) then I:=0;
    Closing:=I<>Opening;
    Lead:=0;
    if not Returning then Lead:=(1-2*I)*(0.067+0.012*(Seed mod 4));
    Heading:=Mid+Gap+Lead;
    Gap:=Heading-Foot[1-I];
    if I=0 then Travel:=EnsureRange(Gap,0,0.596)
    else Travel:=EnsureRange(Gap,-0.596,0);
    StartYaw:=Foot[I];
    EndYaw:=StartYaw+AngleDelta(Foot[1-I]+Travel,StartYaw);
    Travel:=Abs(EndYaw-StartYaw);
    if (Travel<0.0001) or ((not Returning) and (Travel<0.125)) then begin
      Adjusting:=False;Delay:=0.34;Exit;
    end;
    Swing:=I;Progress:=0;
    StepFrom:=Anchor[I];HeelStart:=HeelYaw[I];
    { A small trailing correction can roll on the heel. Bound the total
      rotation about the same contact until a step plants a new heel. }
    Pivot:=Closing and not Returning and (Abs(AngleDelta(EndYaw,HomeYaw))>0.14)
      and (Abs(HeelStart-(EndYaw-StartYaw))<0.608);
    Gap:=Abs(AngleDelta(EndYaw,HomeYaw));
    Reach:=(0.152+0.004*((Seed div 2) mod 4))*Ease(Gap/0.59)*
      (1-0.19*Ease((Gap-1.83)/1.07));
    StepTo:=Vector2(Reach*(Sin(EndYaw)-Sin(HomeYaw)),
                    Reach*(Cos(EndYaw)-Cos(HomeYaw)));
    if Pivot then StepTo:=StepFrom;
    Duration:=0.405+0.17*Travel+0.013*(Seed mod 5);
    LiftScale:=Min(0.62,0.16+0.65*Travel);
    if Closing then begin
      Duration:=Duration*1.05;LiftScale:=LiftScale*0.48;
    end;
  end;
end;

procedure StepStance(var Turn:TStanceTurn;var Cue:TCharacterCheer;Dt:Single);
var U,R,Support,Roll:Single;I:Integer;
begin
  Cue.StepLift[0]:=0;Cue.StepLift[1]:=0;
  Cue.StepRoll[0]:=0;Cue.StepRoll[1]:=0;
  Support:=0;
  with Turn do begin
    if Swing>=0 then begin
      I:=Swing;
      Progress:=Min(1.0,Progress+Dt/Duration);
      { Shift weight before unloading a foot. Seat its heel before
        passing the weight on to the next support. }
      U:=Progress-ReleasePhase(Pivot);
      if Pivot then U:=EnsureRange(U/0.78,0,1)
      else U:=EnsureRange(U/0.65,0,1);
      R:=Ease(U);
      Foot[I]:=StartYaw+(EndYaw-StartYaw)*R;
      Anchor[I]:=StepFrom+(StepTo-StepFrom)*R;
      Support:=(2*I-1)*Ease((0.89-Progress)/0.43);
      if Pivot then begin
        HeelYaw[I]:=HeelStart-(Foot[I]-StartYaw);
        Cue.StepRoll[I]:=-0.058*Ease(U/0.32)*Ease((1-U)/0.34);
        Support:=Support*0.54;
      end else begin
        HeelYaw[I]:=HeelStart*(1-R);
        Cue.StepLift[I]:=LiftScale*16*Sqr(U*(1-U));
        Roll:=0.093*Ease(U/0.29)*Ease((0.69-U)/0.40)
             -0.045*Ease((U-0.56)/0.22)*Ease((1-U)/0.22);
        Cue.StepRoll[I]:=Roll*(0.6+LiftScale);
      end;
      if Progress>=1 then begin
        Foot[I]:=EndYaw;Anchor[I]:=StepTo;Swing:=-1;
        Delay:=0.058+0.09*LiftScale;
      end;
    end;
    { Critical damping keeps the centre of mass moving continuously
      across contacts, even if a greeting interrupts the turn. }
    SettleValue(Balance,BalanceRate,Support,15.0,Dt);
    Cue.StepWeight:=Balance;
    for I:=0 to 1 do Cue.HeelYaw[I]:=HeelYaw[I];
  end;
end;

procedure SettleStance(var Turn:TStanceTurn;var Cue:TCharacterCheer;
  Dt:Single;Fixed,Returning:Boolean;var BodyYaw:Single);
var Mid,Delta,Want,MaxTwist,Sn,Cs:Single;I:Integer;
begin
  with Turn do begin
    Mid:=TurnMean(Turn);
    Delta:=AngleDelta(Gaze,Mid);
    { The pelvis can follow the chest while the soles stay fixed.
      Reduce this allowance as the stance opens to protect both knees. }
    MaxTwist:=Max(0.0,0.310-0.5*Abs(AngleDelta(Foot[0],Foot[1])));
    Want:=Sign(Delta)*Min(0.235,Max(0.0,Abs(Delta)-0.25)*0.245);
    if Fixed or Returning then Want:=0
    else if Adjusting and Closing then Want:=0.08*Want;
    if Fixed then begin Twist:=0;TwistRate:=0 end
    else SettleValue(Twist,TwistRate,Want,10.5,Dt);
    BodyYaw:=Mid+Twist*(MaxTwist/0.310);
    Center:=(Anchor[0]+Anchor[1])*0.5;
    SinCos(BodyYaw,Sn,Cs);
    for I:=0 to 1 do begin
      Cue.StepX[I]:=(Anchor[I].X-Center.X)*Cs-(Anchor[I].Y-Center.Y)*Sn;
      Cue.StepZ[I]:=(Anchor[I].X-Center.X)*Sn+(Anchor[I].Y-Center.Y)*Cs;
      Cue.FootYaw[I]:=AngleDelta(Foot[I],BodyYaw);
    end;
    Cue.Turning:=(Swing>=0) or (Abs(Balance)>0.03) or (Abs(GazeRate)>0.42) or (Abs(Twist-Want)>0.025);
  end;
end;

procedure BeginWalking(var Turn:TStanceTurn;var Cue:TCharacterCheer;
  Dt,TargetYaw:Single;var BodyYaw:Single);
const Transfer=0.46;
var I:Integer;Weight,Last:Single;
begin
  with Turn do begin
    if Initialized then begin
      Initialized:=False;ReleaseTime:=Transfer;
      if (Swing>=0) and (Progress<=ReleasePhase(Pivot)) then Swing:=-1;
    end;
    BodyYaw:=BodyYaw+EnsureRange(AngleDelta(TargetYaw,BodyYaw),-2.4*Dt,2.4*Dt);
    if ReleaseTime<=0 then Exit;
    { Keep the momentum of a lifted shoe. Fade the old placement as
      walking takes over. The gait can start while looking over a shoulder. }
    ReleaseTime:=Max(0.0,ReleaseTime-Dt);
    Weight:=Ease(ReleaseTime/Transfer);
    LookToward(Turn,TargetYaw,Dt);
    StepStance(Turn,Cue,Dt);
    SettleStance(Turn,Cue,Dt,False,True,Last);
    Center:=Center*Weight;
    Cue.LookYaw:=Weight*EnsureRange(AngleDelta(Gaze,BodyYaw),-1.27,1.27);
    Cue.EyeYaw:=Weight*AcquireEyes(Turn,TargetYaw,Cue.LookYaw,Dt);
    Cue.StepWeight:=Cue.StepWeight*Weight;
    for I:=0 to 1 do begin
      Cue.StepX[I]:=Cue.StepX[I]*Weight;Cue.StepZ[I]:=Cue.StepZ[I]*Weight;
      Cue.FootYaw[I]:=Cue.FootYaw[I]*Weight;Cue.HeelYaw[I]:=Cue.HeelYaw[I]*Weight;
      Cue.StepLift[I]:=Cue.StepLift[I]*Weight;Cue.StepRoll[I]:=Cue.StepRoll[I]*Weight;
    end;
    if ReleaseTime=0 then Swing:=-1;
  end;
end;

procedure FacePasser(var State:TSpectatorState;Seed:Cardinal;Dt,TargetYaw,HomeYaw:Single;
  Moving:Boolean;var BodyYaw:Single;Forecast:Single);
var Error,P,Attention,Desired,Rate:Single;Fixed:Boolean;
begin
  if (Dt<=0) and (State.Turn.Initialized or (State.Turn.ReleaseTime>0)) then Exit;
  with State.Turn do begin
    if Moving then begin
      BeginWalking(State.Turn,State.Gesture,Dt,TargetYaw,BodyYaw);
      Exit;
    end;
    if not Initialized then begin
      Foot[0]:=BodyYaw;Foot[1]:=BodyYaw;Gaze:=BodyYaw;
      Anchor[0]:=Center;Anchor[1]:=Center;ReleaseTime:=0;
      Swing:=-1;Initialized:=True;
      Intent:=0;GazeRate:=0;EyeOffset:=0;Twist:=0;TwistRate:=0;Delay:=0;Adjusting:=False;Closing:=False;Pivot:=False;
      HeelYaw[0]:=0;HeelYaw[1]:=0;Balance:=0;BalanceRate:=0;RearSide:=0;
    end;
    Attention:=1;
    if State.Action in [saIdle,saCooldown] then begin
      if State.Gesture.WaitingPose=wpPhone then Attention:=0.16
      else Attention:=0.63+(Seed mod 4)*0.09;
      Attention:=Attention*(1-0.72*State.Gesture.Conversation);
    end;
    { An almost directly rearward bearing alternates between -pi and
      +pi. Choose a shoulder before attenuating the gaze of an idle
      observer. Release the choice once the target is to the side. }
    P:=AngleDelta(TargetYaw,HomeYaw);
    if Abs(P)<2.47 then RearSide:=0
    else begin
      if RearSide=0 then RearSide:=Sign(P);
      P:=RearSide*Min(Abs(P),2.84);
    end;
    Desired:=HomeYaw+Attention*P;
    if State.ReturningToRest then Desired:=HomeYaw
    else if (State.Gesture.Conversation>0) and (Abs(State.Gesture.PeerYaw)>0.001) then begin
      { A companion along the road can be over a quarter turn away.
        Share that turn with a step. Keep the feet still when seated. }
      P:=AngleDelta(BodyYaw,HomeYaw)+State.Gesture.PeerYaw;
      P:=Sign(P)*EnsureRange(Abs(P)-0.58,0.0,1.34);
      Desired:=Desired+AngleDelta(HomeYaw+P,Desired)*State.Gesture.Conversation;
    end;
    Dt:=EnsureRange(Dt,0,0.1);
    LookToward(State.Turn,Desired,Dt);
    Fixed:=State.PostureProgress>0;
    if not Fixed and (State.Gesture.Jump<0.01) and (State.Gesture.Dance<0.20)
      and not (State.Action in [saWalk,saWalkBack,saRun]) and (Dt>0) then
      PlanStance(State.Turn,Seed,Dt,Desired,HomeYaw,State.Gesture.Conversation,
        Forecast*Attention*(1-State.Gesture.Conversation),State.ReturningToRest)
    else if Dt>0 then begin Intent:=0;Adjusting:=False end;
    StepStance(State.Turn,State.Gesture,Dt);
    SettleStance(State.Turn,State.Gesture,Dt,Fixed,State.ReturningToRest,BodyYaw);
    if State.Gesture.FollowPoint>0 then begin
      { Switching the tracked rider must not whip the pointing arm across the chest. }
      Error:=EnsureRange(AngleDelta(TargetYaw,BodyYaw),-1.2,1.2);
      { Lead with the eyes. Accelerate the forearm into the new bearing
        and decelerate before reaching it, even on a change of target. }
      Rate:=EnsureRange((Error-State.Gesture.RiderYaw)*8.5,-2.3,2.3);
      PointRate:=PointRate+EnsureRange(Rate-PointRate,-14*Dt,14*Dt);
      State.Gesture.RiderYaw:=EnsureRange(State.Gesture.RiderYaw+PointRate*Dt,-1.2,1.2);
    end else PointRate:=0;
    State.Gesture.LookYaw:=EnsureRange(AngleDelta(Gaze,BodyYaw),-1.27,1.27);
    State.Gesture.EyeYaw:=AcquireEyes(State.Turn,Desired,State.Gesture.LookYaw,Dt);
  end;
end;

function SpectatorCorridorClear(const A,B:TVector3;Query:TSpectatorSurfaceQuery):Boolean;
var I,Steps:Integer;LengthXZ,T,Y:Single;P:TVector3;Available:Boolean;
begin
  { The gait advances by a full corridor step. Near a hairpin that much
    travel on the centreline can collapse to almost nothing on the verge. }
  LengthXZ:=Hypot(B.X-A.X,B.Z-A.Z);
  if (LengthXZ<0.5*SpectatorCorridorStep) or (LengthXZ>2*SpectatorCorridorStep) then Exit(False);
  Result:=True;
  if not Assigned(Query) then Exit;
  { Corner cutting between the 4 m path samples can cross a branch even
    with safe endpoints. Test once before allowing motion in either direction. }
  Steps:=Max(1,Ceil(LengthXZ/0.60));
  for I:=1 to Steps do begin
    T:=I/Steps;P:=A+(B-A)*T;
    if not Query(P.X,P.Z,P.Y,True,Y,Available) or (Abs(P.Y-Y)>0.26) then Exit(False);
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
var H:Cardinal;
begin
  Result:=Default(TCharacterCheer);H:=Noise(Noise(Seed));
  Result.WaitingPose:=Poses[Seed and 7];
  Result.WaveStyle:=TWaveStyle((H shr 13) and 3);
  Result.Side:=1;if Odd(Seed xor (Seed shr 3)) then Result.Side:=-1;
  Result.Stagger:=(Integer((H shr 8) and 15)-7.5)*0.012;
  Result.StanceWidth:=0.023+((H shr 23) and 7)*0.008;
  { Select the load-bearing leg independently of the waiting pose.
    The low three seed bits are already used for the activity. }
  Result.SupportSide:=(Integer((H shr 27) and 31)-15.5)/15.5;
  Result.Phase:=Clock*(0.82+((H shr 16) and 7)*0.043)+(Seed mod 19)*0.41;
  Result.Tempo:=0.87+((H shr 20) and 15)*0.021;
  Result.Vigor:=0.62+((H shr 1) and 15)*0.025;
  Result.Rest:=1;
end;

function SpectatorPoseInterval(const Cue:TCharacterCheer;Distance,Speed:Single):Single;
var Active:Boolean;
begin
  Active:=Cue.Turning or Cue.Airborne or (Cue.Jump>0.001) or (Abs(Speed)>0.01) or
    (Cue.Wave+Cue.Lean+Cue.Clap+Cue.Dance+Cue.StepLift[0]+Cue.StepLift[1]+Cue.CheckWrist+Cue.Point>0.001) or
    ((Cue.Rest>0.01) and (Cue.Rest<0.99)) or
    ((Cue.GroundHand>0) and (Cue.GroundHand<1)) or ((Cue.FreeHands>0) and (Cue.FreeHands<1)) or
    ((Cue.Squat>0) and (Cue.Squat<1)) or ((Cue.Seat>0) and (Cue.Seat<1)) or
    ((Distance<14) and (Max(Cue.Speaker,Cue.Nod)>0.001));
  { Keep the budget for moving hands, foot plants and getting up. An
    observer who is only breathing or shifting weight hardly changes at
    all over 100 ms. A flag, tapping fingers and a face in conversation
    still need intermediate poses while the rest of the body is quiet. }
  if Active then begin
    if Distance<9 then Exit(1/60);
    if Distance<21 then Exit(1/30);
    if Distance<33 then Exit(1/24);
    if Distance<65 then Exit(1/12);
  end;
  if (Cue.Conversation>0.001) or (Cue.WaitingPose in [wpPhone,wpFlag,wpLookout]) then begin
    if Distance<9 then Exit(1/30);
    if Distance<25 then Exit(1/12);
    if Distance<38 then Exit(1/9);
  end;
  if Distance<8 then Exit(1/20);
  if Distance<14 then Exit(1/12);
  if Distance<35 then Exit(1/8);
  Result:=0.25;
end;

procedure OfferSpectatorPose(var Picks:TSpectatorPosePicks;Slot:Integer;
  Distance,Interval,Debt,Remainder:Single);
var AtIndex,J:Integer;Pick:TSpectatorPosePick;
begin
  if Debt+Remainder+1e-6<Interval then Exit;
  Pick.Slot:=Slot;Pick.Interval:=Interval;Pick.Distance:=Distance;
  { Spend the same three requests first on the largest number of missed
    intervals. Age overdue requests gradually, even below 30 fps. A hard
    priority boost at 250 ms would monopolise a whole group of frames.
    Equal priorities preserve the rotating input order. Interval
    zero denotes a still requested by a camera change while paused. }
  if Interval<=0 then Pick.Priority:=1
  else if Debt>=MaxSpectatorPoseDebt then Pick.Priority:=64
  else Pick.Priority:=(Debt+Remainder)/Interval+24*Max(0,Debt-0.35);
  AtIndex:=Picks.Count;
  while (AtIndex>0) and (Pick.Priority>Picks.Items[AtIndex-1].Priority) do Dec(AtIndex);
  if AtIndex>=MaxSpectatorPoseJobs then Exit;
  if Picks.Count<MaxSpectatorPoseJobs then Inc(Picks.Count);
  for J:=Picks.Count-1 downto AtIndex+1 do Picks.Items[J]:=Picks.Items[J-1];
  Picks.Items[AtIndex]:=Pick;
end;

function SpectatorRestPosture(Seed:Cardinal;Terminal:Boolean):TRestPosture;
var H:Cardinal;
begin
  Result:=rpStanding;
  { Reserve unencumbered, less excitable spectators. Most groups have no
    more than one low pose. Isolated passersby are much less likely to sit. }
  H:=Noise(Noise(Seed));
  if (not Terminal) and ((H shr 15) and 3<>0) then Exit;
  case Seed and 7 of
    5:if (H shr 18) and 3<>0 then Result:=rpSeated;
    2:if (H shr 17) and 3<>0 then Result:=rpSquatting;
  end;
end;

procedure ApplyRestPosture(var State:TSpectatorState);
var P:Single;
begin
  if State.RestPosture=rpStanding then Exit;
  P:=State.PostureProgress;
  with State.Gesture do begin
    { Feet stay at these anchors even after rising. A sitter first folds
      at the knees, then sits back and eases a heel out. Reverse to stand. }
    StanceWidth:=0.092+0.022*Abs(SupportSide);Stagger:=Side*0.037;
    if State.RestPosture=rpSeated then begin
      { Load the palm before drawing the feet in. Keep room between
        the raised thighs and abdomen until the hip starts to lift. }
      HeelDraw:=Ease((P-0.38)/0.30);
      GroundHand:=Ease((1-P)/0.212)*Ease((P-0.46)/0.25);
      Squat:=Ease(P/0.54);
      Seat:=Ease((P-0.435)/0.383);
    end else Squat:=Ease(P);
  end;
end;

procedure StartSpectatorRest(var State:TSpectatorState;Posture:TRestPosture);
begin
  if (Posture=rpStanding) or (State.Action<>saIdle) or
     (State.Reaction<>0) or (State.Travel>0) then Exit;
  State.RestPosture:=Posture;
  State.PostureProgress:=1;
  ApplyRestPosture(State);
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

{ A passerby can start greeting just before coming to a complete stop.
  Preserve the velocity of the blend through that change of role. This is
  the exact critically damped response for a constant goal over one step.
  Ground contacts still use the gait's own speed and support phase. }
procedure SettleHands(var State:TSpectatorState;Previous,Dt:Single);
begin
  SettleValue(Previous,State.RestRate,State.Gesture.Rest,7.0,Dt);
  State.Gesture.Rest:=EnsureRange(Previous,0,1);
end;

procedure StepPassingPerson(var State:TSpectatorState;Seed:Cardinal;Dt,Distance,RiderSpeed,Speed:Single;
  OnShoulder:Boolean);
var Still:Single;
  procedure WalkingHands;
  const ReleaseTime=0.94;
  var Old:TCharacterCheer;Fade:Single;
  begin
    Old:=State.Gesture;
    State.Elapsed:=State.Elapsed+Dt;State.Clock:=State.Clock+Dt;
    State.Gesture:=WaitingGesture(Seed,State.Clock);State.Gesture.Rest:=Still;
    State.Gesture.CheckWrist:=Max(0.0,Old.CheckWrist-2.4*Dt);
    SettleHands(State,Old.Rest,Dt);
    { The verge can disappear halfway through a wave. Resume the route
      immediately, letting the upper body finish over the first stride.
      The ratio preserves the amplitude at interruption, even mid-rise. }
    if (State.Elapsed<ReleaseTime) and (Old.Wave+Old.Clap+Old.Dance>0) then begin
      Fade:=Ease((ReleaseTime-State.Elapsed)/ReleaseTime)/
        Ease((ReleaseTime-State.Elapsed+Dt)/ReleaseTime);
      with State.Gesture do begin
        ActionTime:=Old.ActionTime+Dt;ActionLength:=Old.ActionLength;
        Wave:=Old.Wave*Fade;Lean:=Old.Lean*Fade;
        Clap:=Old.Clap*Fade;Dance:=Old.Dance*Fade;Jump:=Old.Jump*Fade;
        Crouch:=Max(0.0,Old.Crouch-5*Dt);
        ToeRoll:=Max(0.0,Old.ToeRoll-5*Dt);
      end;
    end;
  end;
  procedure WalkAgain;
  begin
    State.Action:=saWalk;State.Elapsed:=0;State.Duration:=27+Seed mod 13;
    State.JumpHeight:=0;
  end;
begin
  if Dt<=0 then Exit;
  Dt:=Min(Dt,0.1);
  Still:=Ease(1-Abs(Speed)/0.85);
  if State.Action=saWalk then begin
    WalkingHands;
    if OnShoulder and WantsRoadsideStop(State,Seed,Distance,RiderSpeed) then begin
      State.Action:=saIdle;State.Elapsed:=0;State.Duration:=0;
    end;
  end else if not OnShoulder and not State.Gesture.Airborne then WalkAgain
  else if (State.Action=saIdle) and (Abs(Speed)>0.18) then begin
    WalkingHands;
    if State.Elapsed>3 then WalkAgain;
  end else begin
    { Finish an airborne arc before the first step, even if the verge was
      lost. Otherwise the route would keep the height from mid-jump.
      A rider passing during deceleration still gets a greeting. }
    StepSpectator(State,Seed,Dt,Min(Distance,22),Max(RiderSpeed,0.7),False,False,False,
      SpectatorDances(Seed,0,False));
    if (State.Action=saCooldown) and (State.Elapsed>1.3) then WalkAgain;
  end;
end;

procedure ShiftSeatedWeight(var State:TSpectatorState;Seed:Cardinal;Dt:Single);
var T,Period,Goal:Single;
begin
  { A long wait is a chance to lean on the free hand for a few seconds.
    Use the already verified support position. An approaching rider can
    interrupt at any point, including halfway through reaching down. }
  if State.RestPosture<>rpSeated then Exit;
  Goal:=0;
  if (State.PostureProgress>=1) and not State.Rising then begin
    if State.Action=saIdle then begin
      Period:=20+((Seed shr 4) and 7);
      T:=Frac((State.Elapsed+0.38*((Seed shr 3) and 7))/Period)*Period;
      if (T>=5.6) and (T<9.3+0.44*((Seed shr 6) and 7)) then Goal:=1;
    end else if (State.Action=saWave) and (State.SeatSupport>0.5) then Goal:=1;
  end else if State.Rising and (State.SeatSupport>0) then begin
    { Once the rise has taken the load, its own motor releases the palm. }
    if State.PostureProgress>0.78 then Goal:=1 else State.SeatSupport:=0;
  end;
  State.SeatSupport:=State.SeatSupport+EnsureRange(Goal-State.SeatSupport,-Dt/0.75,Dt/0.94);
  State.Gesture.GroundHand:=Max(State.Gesture.GroundHand,Ease(State.SeatSupport));
end;

procedure TalkToPeer(var State:TSpectatorState;const Old:TCharacterCheer;
  Peer:PSpectatorPeer;Seed:Cardinal;Dt:Single;HasCompany:Boolean);
var T,Goal,Voice,Pointing,Watch,NodAmount,PeerSide,Yaw,Pitch:Single;First:Boolean;
  function Window(A,B,InTime,OutTime:Single):Single;inline;
  begin Result:=Ease(Min((T-A)/InTime,(B-T)/OutTime)) end;
  function Move(V,Target,Rate:Single):Single;inline;
  begin Result:=V+EnsureRange(Target-V,-Rate*Dt,Rate*Dt) end;
begin
  if not HasCompany and (Old.Conversation<=0) then Exit;
  Goal:=0;NodAmount:=0;
  PeerSide:=Old.ConversationSide;Yaw:=Old.PeerYaw;Pitch:=Old.PeerPitch;
  { Keep the shape of the outgoing gesture during an interruption.
    Its strength is already fading with the conversation envelope.
    Fading each factor independently yanks the hand back four times as fast. }
  Voice:=Old.Speaker;Pointing:=Old.Point;Watch:=Old.FollowPoint;
  if HasCompany and (State.Action in [saIdle,saCooldown]) and
     not ((State.PostureProgress>0) and (State.PostureProgress<1)) then begin
    if Peer<>nil then begin
      T:=Peer^.Time;First:=Peer^.First;
      if Old.Conversation<0.001 then PeerSide:=Sign(Peer^.Yaw);
      { Keep a stable side even when one member pivots or leaves the pair. }
      Yaw:=PeerSide*Min(2.42,Abs(Peer^.Yaw));Pitch:=Peer^.Pitch;
    end else begin
      T:=Frac((State.Clock+(Seed mod 13)*0.83)/(12+(Seed mod 5)))*(12+(Seed mod 5));
      First:=(Seed and 1)=0;
    end;
    Goal:=Window(0,5.75,1.05,1.14);
    Watch:=0;Pointing:=0;
    if First then begin
      Voice:=Window(0.57,3.35,0.65,0.72);
      NodAmount:=Window(4.14,4.76,0.23,0.39);
    end else begin
      Voice:=Window(3.12,5.52,0.72,0.75);
      NodAmount:=Window(2.46,3.12,0.24,0.42);
    end;
    if (Peer<>nil) and Peer^.ShowRider then begin
      if First then begin
        Pointing:=Window(1.12,3.25,0.68,0.73);
        Watch:=Window(0.91,3.43,0.76,0.81);
      end else Watch:=Window(1.55,3.81,0.82,0.73);
    end;
  end;
  with State.Gesture do begin
    Conversation:=Old.Conversation+EnsureRange(Goal-Old.Conversation,-2.0*Dt,1.3*Dt);
    if Conversation<=0 then Exit;
    ConversationSide:=PeerSide;PeerYaw:=Yaw;PeerPitch:=Pitch;
    { Keep the road-side arm available for indicating the rider, without
      switching hands during the gesture if either person turns. }
    ConversationHand:=Old.ConversationHand;
    if ConversationHand=0 then begin
      ConversationHand:=PeerSide;
      if (Peer<>nil) and Peer^.First and Peer^.ShowRider then ConversationHand:=-PeerSide;
    end;
    Speaker:=Move(Old.Speaker,Voice,2.4);Point:=Move(Old.Point,Pointing,2.5);
    FollowPoint:=Move(Old.FollowPoint,Watch,2.15);
    RiderYaw:=Old.RiderYaw;
    Nod:=Move(Old.Nod,NodAmount,5.6);
  end;
end;

procedure StepSpectator(var State:TSpectatorState;Seed:Cardinal;
  Dt,RiderDistance,RiderSpeed:Single;CanRun:Boolean;
  StartArea:Boolean;HasCompany:Boolean;Dances:Boolean;CanWalk:Boolean;Peer:PSpectatorPeer;SnowCovered:Boolean);
var H:Cardinal;Envelope,P,Cycle,T,Y,V,A,Talk,OldWrist,Goal,Rise,Release:Single;
  Old:TCharacterCheer;
  Waiting,Interested,StaySeated,AwaitRunner:Boolean;PreviousSpeed,ReactDistance:Single;
  procedure Change(Action:TSpectatorAction;Duration:Single);
  begin
    State.Action:=Action;State.Elapsed:=0;State.Duration:=Duration;State.Braking:=False;
  end;
  procedure Greet(Action:TSpectatorAction;Duration:Single);
  begin
    { Stagger the start. Give a conversational hand time to settle before
      taking it up into another gesture. Only the replay clock advances it. }
    State.ReactionDelay:=0.06+((H shr 16) and 15)*0.044;
    State.ReactionDelay:=Max(State.ReactionDelay,0.50*Max(State.Gesture.Conversation,
      State.Gesture.CheckWrist)+0.045);
    if Action=saClap then
      State.ReactionDelay:=Max(State.ReactionDelay,0.75*State.SeatSupport);
    Change(Action,Duration+State.ReactionDelay);
  end;
begin
  if Dt<=0 then Exit;
  Dt:=Min(Dt,0.1);State.Clock:=State.Clock+Dt;State.Elapsed:=State.Elapsed+Dt;
  Old:=State.Gesture;Talk:=Old.Conversation;
  OldWrist:=Old.CheckWrist;
  PreviousSpeed:=Abs(State.Speed);State.Speed:=0;State.JumpHeight:=0;State.Gesture:=WaitingGesture(Seed,State.Clock);
  Waiting:=StartArea and(RiderSpeed<0.45)and(RiderDistance<25);
  SnowCovered:=SnowCovered and (State.RestPosture=rpSeated);
  StaySeated:=(State.RestPosture=rpSeated) and ((Seed shr 3) and 1=0) and
    (State.PostureProgress>=1) and not State.Rising;
  if SnowCovered and (State.Action in [saIdle,saCooldown]) then begin
    StaySeated:=False;State.Rising:=True;
  end;
  if State.RestPosture<>rpStanding then begin
    if not StaySeated and (RiderSpeed>0.45) and (RiderDistance<Min(38.0,14+RiderSpeed*2.7)) then State.Rising:=True;
    if not SnowCovered and (RiderDistance>36) and (State.Action=saIdle) and (State.PostureProgress<=0) then State.Rising:=False;
    { Return both supports to the patch that was tested before sitting. }
    State.ReturningToRest:=(State.Action=saIdle) and not State.Rising and
      (RiderDistance>36) and (State.Elapsed>4.5) and (State.PostureProgress<=0);
    if State.Rising or (State.Action<>saIdle) or (State.Travel>0) then begin
      if not StaySeated then begin
        if State.RestPosture=rpSeated then Rise:=2.18 else Rise:=1.13;
        State.PostureProgress:=Max(0.0,State.PostureProgress-Dt/Rise);
      end;
    end else if (State.PostureProgress<1) and ((State.PostureProgress>0) or
      ((State.Elapsed>6) and (RiderDistance>36) and
       ((not State.Turn.Initialized) or ((State.Turn.Swing<0) and
        (State.Turn.Center.LengthSqr<0.000025) and
        (Abs(State.Turn.HeelYaw[0])+Abs(State.Turn.HeelYaw[1])<0.002) and
        (Abs(State.Turn.Twist)+Abs(State.Turn.Balance)<0.02))))) then begin
      { Finish sitting if a slow rider stops just inside the entry distance.
        A renewed approach still overrides this with a rise above. }
      if State.RestPosture=rpSeated then Rise:=2.36 else Rise:=1.30;
      State.PostureProgress:=Min(1.0,State.PostureProgress+Dt/Rise);
    end;
    ApplyRestPosture(State);
    ShiftSeatedWeight(State,Seed,Dt);
    { Keep the hands loose between pushing off and greeting. Folding
      both arms again for a fraction of a second looks like a false start. }
    if State.Rising and (State.Action<>saCooldown) and (RiderDistance<33) then
      State.Gesture.FreeHands:=Min(1.0,Old.FreeHands+Dt*2.35)
    else State.Gesture.FreeHands:=Max(0.0,Old.FreeHands-Dt*1.25);
    CanWalk:=False;CanRun:=False;
  end;
  Interested:=(State.RestPosture<>rpStanding) or not (StartArea or HasCompany) or not ((Seed and 7) in [2,5]);
  ReactDistance:=10.0+1.65*(((Seed and 7)*3) and 7);
  if not (StartArea or HasCompany) then ReactDistance:=24;
  TalkToPeer(State,Old,Peer,Seed,Dt,HasCompany);
  if (State.RestPosture=rpStanding) and
     (State.Gesture.WaitingPose in [wpClasp,wpFold,wpHip]) then begin
    { On interruption keep the hands available for cheering. Do not
      fold them against the chest between pointing and a greeting. }
    if (State.Action in [saWave,saLean,saClap,saDance,saJump]) and
       ((Talk*Old.Speaker>0.15) or (Old.FreeHands>0)) then
      State.Gesture.FreeHands:=Min(1.0,Old.FreeHands+Dt*2.35)
    else State.Gesture.FreeHands:=Max(0.0,Old.FreeHands-Dt*1.25);
  end;
  Goal:=0;
  if (State.Action in [saIdle,saCooldown]) and (State.RestPosture=rpStanding) and
     (State.Gesture.WaitingPose in [wpEasy,wpHip]) and (Talk<0.01) then begin
    T:=Frac((State.Clock+(Seed mod 17)*1.23)/21)*21;
    Goal:=Ease(Min((T-5)/0.85,(7.7-T)/0.80));
  end;
  State.Gesture.CheckWrist:=OldWrist+EnsureRange(Goal-OldWrist,-2.4*Dt,1.6*Dt);
  { Wait for the rider to come level before accompanying them. }
  AwaitRunner:=not Waiting and not Dances and CanRun and (Seed mod 4=0) and
    (RiderSpeed<12) and (RiderDistance>=11);
  case State.Action of
    saIdle:if CanWalk and (RiderDistance>30) and (State.Elapsed>9+(Seed mod 7)) then begin
      if State.Travel>1 then Change(saWalkBack,0) else Change(saWalk,0);
    end else if Interested and not AwaitRunner and ((State.PostureProgress<=0) or StaySeated) and
      (RiderDistance<ReactDistance) and ((RiderSpeed>0.45) or
      (Waiting and ((Seed and 7) in [3,4]) and (State.Elapsed>=0.6+(Seed mod 5)*0.83))) then begin
      Inc(State.Reaction);H:=Noise(Noise(Seed+Cardinal(State.Reaction*173)));
      if StaySeated then begin
        if Odd(State.Reaction) then Greet(saWave,3.8) else Greet(saClap,3.25);
      end else if Dances and (HandItemFor(State.Gesture.WaitingPose)=hiNone) then
        Greet(saDance,4.3+(H mod 12)*0.1)
      else if not Waiting and CanRun and(Seed mod 4=0)and(RiderDistance<11)and(RiderSpeed<12)then Change(saRun,3.1+(H mod 11)*0.1)
      else if HandItemFor(State.Gesture.WaitingPose)<>hiNone then Greet(saWave,3.65+(H mod 15)*0.11)
      else if ((Seed and 7) in [0,3]) and (State.Reaction=1) then Greet(saClap,3.7+(H mod 12)*0.10)
      else if Waiting then Greet(saWave,3.45+(H mod 13)*0.12)
      else case (H shr 10) mod 8 of
        0:Greet(saJump,3.2);
        1,2:Greet(saLean,2.9+(H mod 6)*0.13);
        3,4:Greet(saClap,3.6+(H mod 10)*0.12);
        else Greet(saWave,3.5+(H mod 15)*0.1);
      end;
    end;
    saWave,saJump,saLean,saDance,saClap:begin
      P:=Max(0.0,State.Elapsed-State.ReactionDelay);
      State.Gesture.ActionTime:=P;
      State.Gesture.ActionLength:=State.Duration-State.ReactionDelay;
      Rise:=0.66/State.Gesture.Tempo;Release:=0.84/State.Gesture.Tempo;
      T:=EnsureRange(Min(P/Rise,(State.Duration-State.Elapsed)/Release),0,1);
      Envelope:=EnsureRange(T*T*T*(10+T*(-15+6*T)),0,1);
      if State.Action=saClap then State.Gesture.Clap:=Envelope
      else if State.Action=saDance then State.Gesture.Dance:=Envelope
      else if State.Action=saLean then begin State.Gesture.Lean:=Envelope;State.Gesture.Wave:=Envelope end
      else State.Gesture.Wave:=Envelope;
      if State.Action=saJump then begin
        { One complete takeoff and landing inside the hold, without scaling
          ballistic acceleration or repeating a cut-off partial bounce. }
        Cycle:=EnsureRange(P-0.93,0,1.10);
        State.Gesture.Jump:=Envelope;
        if (Cycle>0) and (Cycle<1.10) then begin
          SpectatorJumpMotion(Cycle,Y,V,A);
          State.JumpHeight:=Max(0,Y);
          State.Gesture.Crouch:=Max(0,-Y)/0.065;
          State.Gesture.VerticalVelocity:=V;
          State.Gesture.VerticalAcceleration:=A;
          State.Gesture.Airborne:=(Cycle>=0.32)and(Cycle<0.70);
          if(Cycle>=0.20)and(Cycle<0.32)then begin
            { The heel finishes rising as the body leaves the ground.
              Carry the last part of the launch through the ankle. }
            T:=(Cycle-0.20)/0.12;
            State.Gesture.ToeRoll:=T*T*(0.45+0.55*T);
          end else if State.Gesture.Airborne then begin
            T:=(Cycle-0.32)/0.38;
            State.Gesture.Flight:=Max(0.0001,Sin(Pi*T));
            { Touch down on the forefoot with flexion still available in
              both legs. Unrolling onto the heel takes up the first part
              of the landing without altering the ballistic root. }
            State.Gesture.ToeRoll:=1-0.42*Ease(T);
          end else if (Cycle>=0.70)and(Cycle<0.82) then begin
            T:=1-(Cycle-0.70)/0.12;
            State.Gesture.ToeRoll:=0.58*T*T*T;
          end;
        end;
      end;
      if State.Elapsed>=State.Duration then Change(saCooldown,10+(Seed mod 7));
    end;
    saRun:if not CanRun then Change(saReturn,12) else begin
      T:=Ease((State.Elapsed-0.24)/0.79)*Ease((State.Duration-State.Elapsed)/0.72);
      State.Speed:=Min(3.4,Max(2.4,RiderSpeed*0.85))*T;
      State.Gesture.Rest:=1-Ease(State.Speed/1.08);
      State.Travel:=Min(14,State.Travel+State.Speed*Dt);
      if(State.Elapsed>=State.Duration)or(State.Travel>=14)or(RiderDistance>32)then Change(saReturn,12);
    end;
    saReturn:begin
      { Let the gaze and feet turn before heading back down the shoulder. }
      T:=Min(Ease((State.Elapsed-0.86)/0.74),Sqrt(Max(0.0,State.Travel/0.60)));
      State.Speed:=-1.52*Min(1.0,T);
      State.Gesture.Rest:=1-Ease(Abs(State.Speed)/1.08);
      State.Travel:=Max(0,State.Travel+State.Speed*Dt);
      if State.Travel<0.002 then begin
        State.Travel:=0;State.Speed:=0;Change(saCooldown,15+(Seed mod 8));
      end;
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
      State.Gesture.Rest:=1-Ease(T);
      if (P<0.02) or (State.Braking and (Abs(State.Speed)<0.01)) then Change(saIdle,0);
    end;
    saCooldown:if CanWalk and (State.Elapsed>2.5+Seed mod 4) and
      ((RiderDistance>26) or (Waiting and HasCompany and (State.Reaction>=2))) then begin
      if State.Travel>1 then Change(saWalkBack,0) else Change(saWalk,0);
    end else if(State.Elapsed>=State.Duration)and((RiderDistance>30)or Waiting)then Change(saIdle,0);
  end;
  if Old.Tempo>0 then SettleHands(State,Old.Rest,Dt);
  { Use the replay clock, independent of how many worker jobs are
    visible. The lip corners settle after the hands have come down. }
  State.Gesture.SmileHold:=Max(Max(State.Gesture.Clap,State.Gesture.Wave),
    Max(State.Gesture.Dance,Old.SmileHold-Dt*(0.62+0.045*(Seed mod 5))));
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

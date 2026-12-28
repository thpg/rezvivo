unit GameDogBehavior;

{$mode objfpc}{$H+}

interface

uses CastleVectors, GameSpectatorBehavior, GameDogModels, GameDogMotion, GameDogLead, GameDogFooting, GameDogRoute;

const
  LeadCount = DogLeadSlots;
  DogMarkLimit = 24;
  TrailSamples = 57;
  StationStep = 1.20;

type
  TDogAction = (daAbsent, daWalking, daWaiting, daListening, daRunning,
    daSlowing, daTurning, daReturning, daHome);

  { No object references in the snapshots. A dog follows an encounter, not a
    reusable pedestrian pool slot. Rider identities can include network IDs. }
  TDogState = record
    Action: TDogAction;
    Breed: TDogBreed;
    Serial, Owner: Integer;
    ContactPoint,ContactHeading: TVector3;
    Blocked: Boolean;
    Target: QWord;
    Position, Forward, SamplePoint, LastStepCenter, LastStepHeading: TVector3;
    Motion: TDogMotion;
    Footing: TDogFooting;
    Guide: TLeadGuide;
    Pressed: array[0..3] of Boolean;
    MarkCount,NextMark: Integer;
    Marks: array[0..DogMarkLimit-1] of TVector4;
    Elapsed, Duration, Station, Speed, Side, Escape, SideSpeed, Height, Grade: Single;
    Lost, WidthLimit, SampleIn, Offset, CrossGrade, Orbit, LeadPull: Single;
  end;

  TDogTrail = record
    Count: Integer;
    Side: ShortInt;
    Points: array[0..TrailSamples-1] of TVector3;
    Distance, CrossGrade: array[0..TrailSamples-1] of Single;
  end;

const
  DogActionName: array[TDogAction] of String = ('absent','walking','waiting',
    'listening','running','slowing','turning','returning','home');

function DogHeading(const D: TVector3): TVector3;
function DogRight(const D: TVector3): TVector3; inline;
function DogRoll(Seed: Cardinal; Serial, Stream: Integer): Cardinal;
procedure StartCompanion(out Dog: TDogState; Serial, Owner: Integer;
  Breed: TDogBreed; const P,Forward: TVector3; WidthLimit: Single);
procedure WalkCompanion(var Dog: TDogState; const Model: TDogModel;
  const P,Forward: TVector3; Speed,WidthLimit,GroundY,Grade,Dt: Single;
  Surface: TSpectatorSurfaceQuery = nil; Contacts: PDogContacts = nil);
function AddDogStation(var Trail: TDogTrail; const P: TVector3): Boolean;
function TrailPoint(const Trail: TDogTrail; At: Single): TVector3;
procedure StartLooseDog(out Dog: TDogState; Serial: Integer; Breed: TDogBreed;
  const Trail: TDogTrail; Duration: Single);
procedure StepLooseDog(var Dog: TDogState; const Model: TDogModel;
  const Trail: TDogTrail; const Riders: TSpectatorPassers; Dt: Single;
  Surface: TSpectatorSurfaceQuery = nil; Contacts: PDogContacts = nil);
procedure GroundDog(var Dog: TDogState; const Model: TDogModel;
  Y,Pitch,Bank: Single);

implementation

uses Math;

function DogRoll(Seed: Cardinal; Serial, Stream: Integer): Cardinal;
var V: QWord;
begin
  V:=(QWord(Seed)+QWord(Serial)*2654435761+QWord(Stream)*2246822519) and $ffffffff;
  V:=((V xor (V shr 16))*2246822519) and $ffffffff;
  V:=((V xor (V shr 13))*3266489917) and $ffffffff;
  Result:=Cardinal(V xor (V shr 16));
end;

function Dot(const A,B: TVector3): Single; inline;
begin
  Result:=A.X*B.X+A.Z*B.Z;
end;

function DogHeading(const D: TVector3): TVector3;
var L: Single;
begin
  L:=Sqrt(Dot(D,D));
  if L<0.0001 then Exit(Vector3(0,0,1));
  Result:=Vector3(D.X/L,0,D.Z/L);
end;

function DogRight(const D: TVector3): TVector3;
begin
  Result:=Vector3(-D.Z,0,D.X);
end;

function YawTo(const A,B: TVector3): Single;
begin
  Result:=ArcTan2(A.Z*B.X-A.X*B.Z,Dot(A,B));
end;

procedure Turn(var Dog: TDogState; const Desired: TVector3; Limit,Dt: Single);
var A,S,C,Step: Single;
begin
  A:=YawTo(Dog.Forward,Desired);
  Step:=EnsureRange(A,-Limit*Dt,Limit*Dt);
  SinCos(Step,S,C);
  Dog.Forward:=DogHeading(Dog.Forward*C-DogRight(Dog.Forward)*S);
  Dog.Motion.TurnRate:=Dog.Motion.TurnRate+
    (Step/Max(0.001,Dt)-Dog.Motion.TurnRate)*(1-Exp(-Dt*9));
end;

function Ramp(T: Single): Single; inline;
begin
  T:=EnsureRange(T,0,1);
  Result:=Sqr(T)*(3-2*T);
end;

procedure LeavePrints(var Dog: TDogState; const Model: TDogModel; const Stride: TDogStride);
var I,J: Integer; Down:Boolean; Center,Axis,Contact,Dir:TVector3;
  function ToWorld(const V:TVector3):TVector3;inline;
  begin
    Result:=Vector3(Dog.Forward.Z*V.X+Dog.Forward.X*V.Z,V.Y,
      Dog.Forward.Z*V.Z-Dog.Forward.X*V.X);
  end;
begin
  for I:=0 to 3 do begin
    Down:=PlantedPaw(Model,Dog.Motion,Stride,I,Dog.Pressed[I],Center,Axis);
    if Down and not Dog.Pressed[I] then begin
      Contact:=Dog.Position+ToWorld(Center);
      Dir:=ToWorld(Axis);
      J:=Dog.NextMark;
      Dog.Marks[J]:=Vector4(Contact.X,Contact.Y,Contact.Z,ArcTan2(Dir.X,Dir.Z));
      if Dog.MarkCount<DogMarkLimit then Inc(Dog.MarkCount);
      Dog.NextMark:=(J+1) mod DogMarkLimit;
    end;
    Dog.Pressed[I]:=Down;
  end;
end;

procedure Animate(var Dog: TDogState; const Model: TDogModel;
  Speed,Look,Nod,Sniff,Alert,Dt: Single; Surface: TSpectatorSurfaceQuery);
var S: TDogStride; A: Single;
begin
  { A sudden change of lateral clearance is not an instantaneous
    change of gait. Foot locks follow the real body displacement. }
  Speed:=Dog.Motion.Speed+EnsureRange(Speed-Dog.Motion.Speed,-8.6*Dt,9.3*Dt);
  S:=DogStride(Model,Speed,Dog.Motion.TurnRate);
  A:=1-Exp(-Dt*8);
  Dog.Motion.Clock:=Dog.Motion.Clock+Dt;
  Dog.Motion.Phase:=Frac(Dog.Motion.Phase+Dt*S.Rate);
  Dog.Motion.Speed:=Speed;
  Dog.Motion.Look:=Dog.Motion.Look+A*(EnsureRange(Look,-1.16,1.16)-Dog.Motion.Look);
  Dog.Motion.Nod:=Dog.Motion.Nod+A*(Nod-Dog.Motion.Nod);
  { Apply the speed gate to the target, never to the posed neck.
    Pivot steps can start while the muzzle is still down. }
  Sniff:=Sniff*(1-Ramp((Speed-0.18)/1.20));
  Dog.Motion.Sniff:=Dog.Motion.Sniff+EnsureRange(
    (1-Exp(-Dt*4.8))*(Sniff-Dog.Motion.Sniff),-1.86*Dt,1.58*Dt);
  Dog.Motion.BreathPhase:=Frac(Dog.Motion.BreathPhase+
    Dt*(2.25+1.5*Dog.Motion.Excitement)/(2*Pi));
  Dog.Motion.Excitement:=Dog.Motion.Excitement+A*(Alert-Dog.Motion.Excitement);
  AdvanceSteps(Model,Dog.Motion,S,Dog.LastStepCenter,Dog.Position,Dog.LastStepHeading,Dog.Forward,Dt);
  FitDogFooting(Dog.Footing,Model,Dog.Motion,S,Dog.Position,Dog.Forward,Surface,Dt);
  Dog.LastStepCenter:=Dog.Position;
  Dog.LastStepHeading:=Dog.Forward;
  LeavePrints(Dog,Model,S);
end;

procedure GroundDog(var Dog: TDogState; const Model: TDogModel;
  Y,Pitch,Bank: Single);
var I: Integer; Foot: TVector3;
begin
  Dog.Position.Y:=Y;
  Pitch:=EnsureRange(Pitch,-0.36,0.36);
  Bank:=EnsureRange(Bank,-0.28,0.28);
  Dog.Motion.Bank:=Bank;
  Dog.Motion.Pitch:=Pitch;
  for I:=0 to 3 do
  begin
    Foot:=Model.Rest[DogFirstLeg+DogLegBones*I+3];
    Dog.Motion.Ground[I]:=Foot.Z*Pitch+Foot.X*Bank;
  end;
end;

procedure InitDog(out Dog: TDogState; Serial: Integer; Breed: TDogBreed);
begin
  Dog:=Default(TDogState);
  Dog.Serial:=Serial;
  Dog.Owner:=-1;
  Dog.Breed:=Breed;
  Dog.Motion.Clock:=(Serial mod 53)*0.921;
  Dog.Motion.Phase:=Frac(Serial*0.3721);
  Dog.Motion.BreathPhase:=Frac(Serial*0.7142);
  Dog.Motion.OtherLead:=Odd(Serial);
end;

procedure StartCompanion(out Dog: TDogState; Serial, Owner: Integer;
  Breed: TDogBreed; const P,Forward: TVector3; WidthLimit: Single);
begin
  InitDog(Dog,Serial,Breed);
  Dog.Owner:=Owner;
  Dog.Action:=daWalking;
  Dog.Forward:=DogHeading(Forward);
  Dog.WidthLimit:=WidthLimit;
  Dog.Position:=P+DogRight(Dog.Forward)*Min(0.74,WidthLimit)+
    Dog.Forward*Min(1.09,0.66+Max(0,0.63-WidthLimit));
  Dog.Height:=P.Y;
  Dog.Offset:=0.66;
  TrackLead(Dog.Guide,P,Dog.Forward,Dog.Position);
end;

{ Meet the limit with a continuous slope. The quadratic blend approaches
  from below so it can never use more than the available width. }
function SoftMin(A,B,Width: Single): Single; inline;
begin
  Result:=Min(A,B)-Sqr(Max(0,Width-Abs(A-B)))*(0.25/Width);
end;

procedure GuideAroundOwner(var Dog: TDogState; const Model: TDogModel;
  const P,F,SideGoal: TVector3; Speed,Dt: Single; var Velocity: TVector3);
var
  Delta,Normal,Tangent,Relative: TVector3;
  Range,Room,Angle,Across,Radial,Stretch,Pull: Single;
begin
  Delta:=Dog.Position-P;
  Delta.Y:=0;
  Range:=Delta.Length;
  if Range<0.001 then begin
    Dog.LeadPull:=0;
    Exit;
  end;
  Normal:=Delta/Range;
  Tangent:=-DogRight(Normal);
  Room:=0.57+0.40*Model.Withers;
  Relative:=Velocity-F*Speed;
  Angle:=YawTo(Normal,SideGoal);
  Across:=Dot(Tangent,Relative);
  { A direct pursuit of the new side target cuts through the walker's
    legs on a tight corner. Guide the animal round the person and
    remember the chosen side across the +/- pi boundary. }
  if Abs(Angle)>0.88 then begin
    if (Abs(Angle)>2.17) and (Dog.Orbit<>0) then Angle:=Abs(Angle)*Dog.Orbit;
    if (Dog.Orbit=0) and (Abs(Angle)>2.60) then Angle:=Abs(Angle);
    Dog.Orbit:=Sign(Angle);
    Across:=Across+(Sign(Angle)*2.27-Across)*Ramp((Abs(Angle)-0.88)/0.67);
  end else Dog.Orbit:=0;
  { Ease out of the inner clearance and into the outer lead limit.
    The lower speed bound is a smooth maximum via negation. }
  Radial:=-SoftMin(-Dot(Normal,Relative),(Range-Room)*4.2,0.1);
  Radial:=SoftMin(Radial,(1.09-Range)*4.2,0.1);
  Across:=Across*(1-0.64*Ramp((Range-0.95)/0.28));
  Velocity:=F*Speed+Normal*Radial+Tangent*Across;
  { Begin turning back while the lead still has slack. The hard bound
    below is reserved for recovery from an external displacement. }
  Stretch:=Dot(Dog.Forward*Dog.Speed-F*Speed,Normal);
  Pull:=Ramp((Range+Stretch*0.36-1.024)/0.31);
  { Stretch includes the last brake impulse. Feeding the new pull back
    in full can amplify that impulse by 1.5 * 0.36 / 0.31 * 1.04 and
    alternate the steering every step. Relax the force in simulation
    time, capped at half a correction even on a long step. }
  Dog.LeadPull:=Dog.LeadPull+Min(0.5,1-Exp(-Dt*14))*(Pull-Dog.LeadPull);
  Velocity:=Velocity-(Normal*0.91+Dog.Forward*0.13)*Dog.LeadPull;
end;

{ Resolve the proposed pose before lead, foot locks, gait and tracks see it.
  The head, breathing and pursuit clock keep running while the feet rest. }
function ContactStop(var Dog: TDogState; const Model: TDogModel;
  Contacts: PDogContacts; const Start,Heading,Proposed: TVector3): Boolean;
begin
  Result:=False;
  if Contacts<>nil then begin
    { Recheck the rejected sweep before accelerating from rest. Otherwise
      the much shorter first step clears and produces repeated little lunges.
      A runner is free to abandon the chase, turn, and go home. }
    if Dog.Blocked and (Dog.Action in [daWalking,daRunning,daReturning]) then
      Result:=not DogStepClear(Contacts^,Model,Start,Heading,Dog.ContactPoint,Dog.ContactHeading);
    if not Result and not DogStepClear(Contacts^,Model,Start,Heading,Proposed,Dog.Forward) then begin
      Result:=True;
      Dog.ContactPoint:=Proposed;
      Dog.ContactHeading:=Dog.Forward;
    end;
  end;
  Dog.Blocked:=Result;
  if Result then begin
    Dog.Forward:=Heading;
    Dog.Speed:=0;
    Dog.SideSpeed:=0;
    Dog.Motion.Speed:=0;
    Dog.Motion.TurnRate:=0;
  end;
end;

procedure WalkCompanion(var Dog: TDogState; const Model: TDogModel;
  const P,Forward: TVector3; Speed,WidthLimit,GroundY,Grade,Dt: Single;
  Surface: TSpectatorSurfaceQuery; Contacts: PDogContacts);
var F,R,Gap,V,Old,SideGoal,Start,Heading: TVector3;
    A,T,Side,Ahead,L,Desired,Drift,Sniff,Look,Steps,ToOwner,Glance,Pitch,Tension: Single;
begin
  if (Dt<=0) or (Dog.Action<>daWalking) then Exit;
  Start:=Dog.Position;
  Heading:=Dog.Forward;
  F:=DogHeading(Forward);
  R:=DogRight(F);
  T:=Dog.Motion.Clock;
  Dog.Elapsed:=Dog.Elapsed+Dt;
  A:=1-Exp(-Dt*3.4);
  { Let the dog lead, fall back to smell the verge and then catch up.
    On a narrow walk the pair use length rather than extra width. }
  Dog.WidthLimit:=Dog.WidthLimit+A*(WidthLimit-Dog.WidthLimit);
  Drift:=Sin(T*0.66)+0.26*Sin(T*1.70);
  Side:=SoftMin(Dog.WidthLimit,0.78+0.115*Sin(T*0.84+0.52),0.033);
  Ahead:=0.50+0.31*Drift;
  ToOwner:=Ramp((0.66-Side)/0.38);
  Ahead:=Ahead+(1.01+0.12*Drift-Ahead)*ToOwner;
  { P is already at the end of the step. Compare both positions and
    the wandering target at the start, then advance them once. Otherwise
    changes in Dt look like sudden changes in the length of the lead. }
  SideGoal:=R*Side+F*Dog.Offset;
  Dog.Offset:=Dog.Offset+A*(Ahead-Dog.Offset);
  Gap:=(Dog.Guide.Origin-Dog.Position)+SideGoal;
  Gap.Y:=0;
  L:=Gap.Length;
  V:=(P-Dog.Position)+SideGoal;
  V.Y:=0;
  if (V.LengthSqr>9) or (Dt>0.5) then begin
    Dog.Position:=Dog.Position+V;
    Dog.Guide.Angle:=0;
    Dog.LeadPull:=0;
    Dog.Orbit:=0;
    Dog.Forward:=F;
    Dog.Speed:=Speed;
    Desired:=Speed;
    V:=F;
  end else begin
    V:=F*Speed+Gap*3.1;
    GuideAroundOwner(Dog,Model,Dog.Guide.Origin,F,SideGoal,Speed,Dt,V);
    Desired:=Min(3.55,V.Length);
  end;
  Tension:=Dog.LeadPull;
  { A stationary owner can turn to look around without dragging the
    dog around a circle. Only reposition when the person actually moves. }
  if (Speed<0.12) and ((Dog.Position-P).LengthSqr>0.38*0.38)
    and ((Dog.Position-P).LengthSqr<1.31*1.31) then Desired:=0;
  { Anticipate a change in the walking direction during a pause. The
    feet take pivot steps, but the centre stays put until the restart. }
  if (Speed<0.12) and (Dog.Orbit<>0) and (Desired<0.09) then
    Turn(Dog,V+F*1.1,5.15,Dt)
  else if Desired>0.09 then begin
    if (Dot(F,V)<0.04) and (L<0.59) then begin V:=F;Desired:=0 end;
    Turn(Dog,V,3.8+Max(2.0*Tension,1.35*Ramp((1.45-Dog.Speed)/1.23)),Dt);
    Desired:=Desired*Ramp((Dot(Dog.Forward,DogHeading(V))+0.12)/0.98);
  end else Turn(Dog,Dog.Forward,0,Dt);
  Dog.Speed:=Max(0,Dog.Speed+EnsureRange(Desired-Dog.Speed,-(6.75+1.35*Tension)*Dt,5.3*Dt));
  Old:=Dog.Position;
  Dog.Position:=Old+Dog.Forward*(Dog.Speed*Dt);
  { Hard length bound after an actor is moved by recovery or sharp steering. }
  Gap:=Dog.Position-P; Gap.Y:=0;
  if Gap.LengthSqr>Sqr(1.29) then Dog.Position:=P+Gap.Normalize*1.29;
  if ContactStop(Dog,Model,Contacts,Start,Heading,Dog.Position) then begin
    Dog.Position:=Start;
    Old:=Start;
    Gap:=Start-P;Gap.Y:=0;
  end;
  TrackLead(Dog.Guide,P,F,Dog.Position);
  Steps:=Sqrt(Dot(Dog.Position-Old,Dog.Position-Old))/Max(0.001,Dt);
  Sniff:=Ramp((0.84-Sin(T*1.23))*0.84)*Ramp((1.05-Dog.Speed)/0.88);
  { A brief check back, usually when the leash slackens. Track the
    handler's actual side. A sniff and a raised head are exclusive. }
  Look:=0.21*Sin(T*1.75)+0.17*Sin(T*0.82+0.93);
  Glance:=Ramp((Sin(0.73*T+0.53*Sin(T*0.39))-0.78)*5.5)*
    Ramp((1.28-Ahead)*1.59)*Ramp((2.26-Dog.Speed)*1.6);
  Pitch:=0.048*Cos(T*2);
  if Glance>0 then begin
    Look:=Look+Glance*(EnsureRange(YawTo(Dog.Forward,-Gap),-1.13,1.13)-Look);
    Pitch:=Pitch+Glance*(0.342-Pitch);
    Sniff:=Sniff*(1-Glance);
  end;
  Desired:=Max(Steps,Abs(Dog.Motion.TurnRate)*Model.Withers*0.43);
  Dog.Motion.PivotFraction:=1-Steps/Max(0.001,Desired);
  V:=Dog.Position-Old;
  GroundDog(Dog,Model,GroundY+Grade*Dot(V,Dog.Forward)
    -Dog.CrossGrade*Dot(V,DogRight(Dog.Forward)),Grade,Dog.CrossGrade);
  Animate(Dog,Model,Min(3.65,Desired),Look,Pitch,Sniff,0.17+0.27*Glance,Dt,Surface);
end;

function AddDogStation(var Trail: TDogTrail; const P: TVector3): Boolean;
var N: Integer; V: TVector3; L: Single;
begin
  Result:=False;
  N:=Trail.Count;
  if (N<0) or (N>=TrailSamples) then Exit;
  if N>0 then begin
    V:=P-Trail.Points[N-1];
    L:=Sqrt(Dot(V,V));
    if (L<0.50) or (L>2.16) or (Abs(V.Y)>0.26*L+0.075) then Exit;
    if (N>1) and (Dot(DogHeading(V),DogHeading(Trail.Points[N-1]-Trail.Points[N-2]))<0.925) then Exit;
    Trail.Distance[N]:=Trail.Distance[N-1]+L;
  end else Trail.Distance[0]:=0;
  Trail.Points[N]:=P;
  Inc(Trail.Count);
  Result:=True;
end;

function TrailSample(const Trail: TDogTrail; At: Single; out CrossGrade: Single): TVector3;
var I,J,M: Integer; K: Single;
begin
  if Trail.Count<2 then begin
    CrossGrade:=Trail.CrossGrade[0];
    Exit(Trail.Points[0]);
  end;
  I:=0;
  J:=Trail.Count-1;
  while I+1<J do begin
    M:=(I+J) div 2;
    if Trail.Distance[M]<At then I:=M else J:=M;
  end;
  K:=EnsureRange((At-Trail.Distance[I])/(Trail.Distance[J]-Trail.Distance[I]),0,1);
  Result:=Trail.Points[I]+(Trail.Points[J]-Trail.Points[I])*K;
  CrossGrade:=Trail.CrossGrade[I]+(Trail.CrossGrade[J]-Trail.CrossGrade[I])*K;
end;

function TrailPoint(const Trail: TDogTrail; At: Single): TVector3;
var Unused: Single;
begin
  Result:=TrailSample(Trail,At,Unused);
end;

function TrailDirection(const Trail: TDogTrail; At: Single): TVector3;
begin
  Result:=DogHeading(TrailPoint(Trail,At+1.05)-TrailPoint(Trail,At-1.05));
end;

procedure StartLooseDog(out Dog: TDogState; Serial: Integer; Breed: TDogBreed;
  const Trail: TDogTrail; Duration: Single);
begin
  InitDog(Dog,Serial,Breed);
  if Trail.Count<3 then Exit;
  Dog.Action:=daWaiting;
  Dog.Duration:=Duration;
  Dog.Position:=Trail.Points[0];
  Dog.Forward:=TrailDirection(Trail,0);
  Dog.Forward:=DogHeading(Dog.Forward*0.49-DogRight(Dog.Forward)*Trail.Side);
  Dog.Side:=Trail.Side;
end;

procedure Enter(var Dog: TDogState; Action: TDogAction); inline;
begin
  Dog.Action:=Action;
  Dog.Elapsed:=0;
end;

function FindRider(const Dog: TDogState; const Trail: TDogTrail;
  const Riders: TSpectatorPassers): Integer;
var I: Integer; Along,Dist,Score,Best: Single; F,V: TVector3;
begin
  F:=TrailDirection(Trail,Min(9,Trail.Distance[Trail.Count-1]));
  Best:=1e6;
  Result:=-1;
  for I:=0 to High(Riders) do with Riders[I] do begin
    if Id=0 then Continue;
    V:=Position-Dog.Position;
    if (Abs(V.Y)>3) or (V.LengthSqr>Sqr(23)) then Continue;
    if Dog.Action=daRunning then begin
      if Id=Dog.Target then Exit(I);
      Continue;
    end;
    Along:=Dot(V,F);
    if (Speed<2.8) or (Dot(Forward,F)<0.60) or (Along>1.3) or
      (Along< -17) or (Abs(Dot(V,DogRight(F)))>10) then Continue;
    Dist:=V.Length;
    { Prefer the player in a group but respond to another rider if the
      player is still too far away to see the encounter. }
    Score:=Dist-8*Ord(Id=1)-1.9*Ord(Id=Dog.Target);
    if Score<Best then begin Best:=Score; Result:=I end;
  end;
end;

procedure ClearPassingRiders(var Dog: TDogState; const Tangent: TVector3;
  const Riders: TSpectatorPassers; Dt: Single);
const Reserve=0.52;
var I: Integer; D,Normal: TVector3;
  Along,Across,Target,Rate,Own,Approach,Time,Bias,Move: Single;
begin
  { Predict relative motion before the next 80 ms passer sample. Keep
    the extra room until the full animal, including the hindquarters,
    has turned past the rider. Clamp motion to the surveyed strip. }
  Target:=0;
  Normal:=DogRight(Tangent)*Dog.Side;
  Own:=Dog.Speed;
  if Dog.Action=daReturning then Own:=-Own;
  if Dog.Action in [daRunning,daSlowing,daTurning,daReturning] then
    for I:=0 to High(Riders) do with Riders[I] do if Id<>0 then
    begin
      D:=Position-Dog.Position;
      if (Abs(D.Y)>2.6) or (D.LengthSqr>Sqr(28)) then Continue;
      Along:=Dot(D,Tangent);
      Rate:=Speed*Dot(Forward,Tangent)-Own;
      Time:=0;
      if Along*Rate<0 then Time:=Min(1.05,-Along/Rate);
      Approach:=Abs(Along+Rate*Time);
      if Approach>6.4 then Continue;
      Across:=Dog.Escape+Dot(D,Normal);
      Bias:=0.5*Speed*Dot(Forward,Normal)*Time;
      Across:=Max(Across,Across+Bias);
      Target:=Max(Target,Reserve*Ramp((6.4-Approach)/3.2)*Ramp((1.70+Across)/0.82));
    end;
  Move:=EnsureRange((Target-Dog.Escape)*5.5,-0.99,1.09);
  Dog.SideSpeed:=Dog.SideSpeed+EnsureRange(Move-Dog.SideSpeed,-5.3*Dt,5.3*Dt);
  Dog.Escape:=EnsureRange(Dog.Escape+Dog.SideSpeed*Dt,0,Reserve);
end;

function TurnSpace(const Dog: TDogState; const Tangent: TVector3;
  const Riders: TSpectatorPassers; LengthLeft: Single; var Wish: Single): Boolean;
var I: Integer; D,Normal: TVector3; Along,Ahead,Rate,Across: Single;
begin
  Result:=True;
  { At the end of a chase a stopped group may cover several adjacent
    bicycle lengths. Allow time to walk clear, but bound the wait for
    a continuous line of riders. }
  if (Dog.Speed>1.64) or (Dog.Elapsed>6.5) then Exit;
  Normal:=DogRight(Tangent);
  for I:=0 to High(Riders) do with Riders[I] do if Id<>0 then
  begin
    D:=Position-Dog.Position;
    if (Abs(D.Y)>1.65) or (D.LengthSqr>Sqr(24)) then Continue;
    Along:=Dot(D,Tangent);
    Rate:=Speed*Dot(Forward,Tangent);
    Ahead:=Along+Rate*0.85;
    if (Min(Along,Ahead)>1.82) or (Max(Along,Ahead)< -1.82) then Continue;
    { Project the pass on the chord between the two headings. }
    Across:=Dot(D,Normal);
    if Along*Rate<0 then Across:=Across+0.5*Speed*Dot(Forward,Normal)*Min(0.9,-Along/Rate);
    if Abs(Across)>1.05 then Continue;
    if Abs(Rate)>0.84 then Result:=False
    else if LengthLeft>1.8+Along then begin
      Result:=False;
      Wish:=1.56;
    end;
  end;
end;


procedure StepLooseDog(var Dog: TDogState; const Model: TDogModel;
  const Trail: TDogTrail; const Riders: TSpectatorPassers; Dt: Single;
  Surface: TSpectatorSurfaceQuery; Contacts: PDogContacts);
const MaxPace: array[TDogBreed] of Single = (10.4,9.3,10.8,5.6);
var
  Target: Integer;
  Ahead,Limit,Gap,Wish,Look,Nod,Sniff,Alert,T,LengthLeft,L,Stride,Pitch,
  A,Travel,ReturnDir,CrossGrade,Station,Escape: Single;
  V,Line,Tangent,Goal,Pt,Next,Prev,Heading: TVector3;
begin
  if (Dt<=0) or (Trail.Count<3) or (Dog.Action in [daAbsent,daWalking]) then Exit;
  Dog.Elapsed:=Dog.Elapsed+Dt;
  T:=Dog.Motion.Clock;
  Look:=0.30*Sin(T*1.14)+0.23*Sin(T*2.7);
  Sniff:=Ramp((Sin(T*1.68)-0.25)/0.58);
  Nod:=0.055*Cos(T*2.3);
  Alert:=0.10;
  Wish:=0;
  Limit:=Trail.Distance[Trail.Count-1];
  LengthLeft:=Max(0,Limit-0.7-Dog.Station);
  Line:=TrailDirection(Trail,Min(9,Limit));
  Tangent:=TrailDirection(Trail,Dog.Station);
  Goal:=Dog.Forward;
  if Dog.Action in [daWaiting,daListening,daRunning] then begin
    Target:=FindRider(Dog,Trail,Riders);
    if Target>=0 then begin
      V:=Riders[Target].Position-Dog.Position;
      Dog.Lost:=0;
      Ahead:=Dot(V,Line);
      if Dog.Action<>daRunning then begin
        Dog.Target:=Riders[Target].Id;
        if Dog.Action=daWaiting then Enter(Dog,daListening);
        { Wind up while the bicycle approaches. At 8 m/s this head
          start covers the acceleration part of the pursuit. }
        Goal:=DogHeading(Tangent-DogRight(Tangent)*(0.55*Dog.Side));
        if Ahead> -Min(5.1,Riders[Target].Speed*0.41) then Enter(Dog,daRunning);
      end;
      if Dog.Action=daRunning then begin
        Ahead:=Dot(V,Tangent);
        { Accelerate along the outside edge, with stretches alongside and
          stretches further behind. Never steer through the chased rider. }
        { On the diagonal, the verge tangent points at the cyclist.
          Project the gap onto the road and transition to the measured
          tangent as soon as the path is parallel to it. }
        A:=Ramp((Dog.Station-0.8)/6.7);
        Ahead:=Dot(V,Line)*(1-A)+Ahead*A;
        Gap:=1.95+1.49*Sin(Dog.Elapsed*1.60-0.15);
        Wish:=Riders[Target].Speed+1.38*(Ahead-Gap)
          -1.02*Cos(Dog.Elapsed*1.60-0.15);
        Wish:=Max(Wish,(1-A)*Riders[Target].Speed*1.03);
        Wish:=EnsureRange(Wish,0,MaxPace[Dog.Breed]);
        if (Riders[Target].Speed<1.6) or (Dot(Tangent,Riders[Target].Forward)<0.36) or
          ((Dog.Elapsed>0.85) and (Ahead< -3.4)) or (Ahead>17) then Enter(Dog,daSlowing);
      end;
      Look:=YawTo(Dog.Forward,V);
      if Dog.Action=daRunning then begin
        { Watch the way ahead between glances. A sustained ninety degree
          head turn at a gallop would twist the neck every stride. }
        A:=Ramp((Sin(3.2*T+0.6)-0.07)*1.48);
        Look:=EnsureRange(Look,-1.15,1.15)*(0.18+0.51*A);
      end;
      Nod:=0.12+0.03*Sin(T*4);
      Sniff:=0; Alert:=1;
    end else begin
      Dog.Lost:=Dog.Lost+Dt;
      if (Dog.Action=daRunning) and (Dog.Lost>0.24) then Enter(Dog,daSlowing)
      else if Dog.Action=daRunning then Wish:=Dog.Speed;
      if (Dog.Action=daListening) and (Dog.Lost>1.4) then begin
        Enter(Dog,daWaiting);
        Dog.Target:=0;
      end;
    end;
    if (Dog.Action=daRunning) and
      ((Dog.Elapsed>Dog.Duration) or (LengthLeft<1.4+Sqr(Dog.Speed)/11.5)) then
      Enter(Dog,daSlowing);
  end;
  if Dog.Action=daSlowing then begin
    Wish:=0;
    Alert:=0.65; Sniff:=0;
    Look:=0.42*Dog.Side;
    if TurnSpace(Dog,Tangent,Riders,LengthLeft,Wish) and (Dog.Speed<0.08) then begin
      Dog.Target:=0;
      Enter(Dog,daTurning);
    end;
  end;
  if Dog.Action=daTurning then begin
    { Turn outward first. Picking the sign explicitly avoids a half-turn
      flip when the requested headings are exactly opposite. }
    if Dog.Elapsed<0.47 then Goal:=DogRight(Tangent)*Dog.Side else Goal:=-Tangent;
    Sniff:=0; Alert:=0.36;
    Look:=EnsureRange(YawTo(Dog.Forward,Goal),-0.72,0.72);
    if Dot(Dog.Forward,Tangent)< -0.91 then Enter(Dog,daReturning);
  end;
  if Dog.Action=daReturning then begin
    Sniff:=0;
    Alert:=0.24;
    Wish:=Min(2.40+0.21*Sin(T*1.2),Sqrt(Max(0,6.2*Dog.Station)));
    if Dog.Station<0.03 then begin
      Enter(Dog,daHome);
      Dog.Station:=0;
      Dog.Speed:=0;
      Wish:=0;
    end;
  end;
  if Dog.Action in [daRunning,daSlowing,daReturning] then begin
    ReturnDir:=1;
    if Dog.Action=daReturning then ReturnDir:=-1;
    Goal:=Tangent*ReturnDir;
  end;
  Heading:=Dog.Forward;
  Station:=Dog.Station;
  Escape:=Dog.Escape;
  ClearPassingRiders(Dog,Tangent,Riders,Dt);
  if Dog.Action in [daRunning,daSlowing,daReturning] then
    Goal:=DogHeading(Goal*Max(2.4,Dog.Speed)+DogRight(Tangent)*(Dog.Side*Dog.SideSpeed));
  Turn(Dog,Goal,4.2,Dt);
  Dog.Speed:=Max(0,Dog.Speed+EnsureRange(Wish-Dog.Speed,-7*Dt,7.8*Dt));
  Travel:=Dog.Speed*Dt*Max(0,Dot(Dog.Forward,Goal));
  if Dog.Action=daReturning then Dog.Station:=Max(0,Dog.Station-Travel)
  else if Dog.Action in [daRunning,daSlowing] then
    Dog.Station:=Min(Limit,Dog.Station+Travel);
  Pt:=TrailSample(Trail,Dog.Station,CrossGrade);
  Tangent:=TrailDirection(Trail,Dog.Station);
  Pt:=Pt+DogRight(Tangent)*(Dog.Escape*Dog.Side);
  Pt.Y:=Pt.Y+Dog.Escape*CrossGrade;
  if ContactStop(Dog,Model,Contacts,Dog.Position,Heading,Pt) then begin
    Dog.Station:=Station;
    Dog.Escape:=Escape;
    Pt:=Dog.Position;
  end;
  Stride:=Min(MaxPace[Dog.Breed]+0.3,Sqrt(Dot(Pt-Dog.Position,Pt-Dog.Position))/Max(Dt,0.001));
  { Let the paws take short steps on a turn in place. }
  Travel:=Stride;
  Stride:=Max(Stride,Abs(Dog.Motion.TurnRate)*Model.Withers*0.43);
  Dog.Motion.PivotFraction:=1-Travel/Max(0.001,Stride);
  if not Dog.Blocked then begin
    Dog.Position:=Pt;
    Prev:=TrailPoint(Trail,Dog.Station-0.52);
    Next:=TrailPoint(Trail,Dog.Station+0.52);
    L:=Max(0.1,Sqrt(Dot(Next-Prev,Next-Prev)));
    Pitch:=(Next.Y-Prev.Y)/L;
    { Both grades were measured at survey time. Rotate the tangent plane
      under the paws during the turn back towards the starting point. }
    V:=Tangent*Pitch+DogRight(Tangent)*(CrossGrade*Dog.Side);
    GroundDog(Dog,Model,Pt.Y,Dot(Dog.Forward,V),-Dot(DogRight(Dog.Forward),V));
  end;
  Animate(Dog,Model,Stride,Look,Nod,Sniff,Alert,Dt,Surface);
end;

end.

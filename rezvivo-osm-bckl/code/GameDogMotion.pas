unit GameDogMotion;

{$mode objfpc}{$H+}

interface

uses Math, CastleVectors, GameDogModels;

type
  TDogGround = array[0..3] of Single;
  TPawStep = record
    { XZ displacement from the rest ankle. Y carries yaw.
      In flight this is the offset at push-off. }
    Offset: TVector3;
    Progress: Single;
    Planted: Boolean;
  end;
  TFootPlacement = record
    { Levels are relative to the simulated origin. Body and paw heights
      can differ on a kerb, even when the centre moves on a level path. }
    Level: TDogGround;
    Hold: array[0..3] of TVector3;
    Down: array[0..3] of Boolean;
    Base, Slope, Nose: Single;
    Valid: Boolean;
  end;
  TDogMotion = record
    Pads: TFootPlacement;
    HasSteps: Boolean;
    Step: array[0..3] of TPawStep;
    { Local Y is height, Z forward. Phase is in turns, angles in radians.
      Ground is relative to the origin at the four paw stations. }
    Phase, Clock, Speed, Look, Nod, Sniff, Excitement, TurnRate, BreathPhase: Single;
    Ground: TDogGround;
    Pitch, Bank, PivotFraction: Single;
    OtherLead: Boolean;
  end;

  TDogBasis = record
    X, Y, Z, Offset: TVector3;
  end;
  TDogRig = array[0..DogBoneCount-1] of TDogBasis;
  TDogPose = record
    Bones: TDogRig;
    Paw: array[0..3] of TVector3;
    Stance: array[0..3] of Boolean;
    Collar, Nose: TVector3;
  end;
  TDogStride = record
    Rate, Duty, Length, Travel, Moving, Trot, Run, Sprint: Single;
  end;

function DogStride(const Model: TDogModel; Speed: Single; TurnRate: Single = 0): TDogStride;
procedure AdvanceSteps(const Model: TDogModel; var State: TDogMotion;
  const Gait: TDogStride; const Before, After, OldHeading, Heading: TVector3; Dt: Single);
function PlantedPaw(const Model: TDogModel; const State: TDogMotion;
  const Gait: TDogStride; I: Integer; Previous: Boolean;
  out Center, Axis: TVector3): Boolean;
procedure PoseDog(const Model: TDogModel; const State: TDogMotion; out Pose: TDogPose);
function DogPoint(const Bone: TDogBasis; const Point: TVector3): TVector3; inline;
function DogWeightedPoint(const Rig: TDogRig; const Influence: TDogInfluence;
  const Point: TVector3): TVector3;
procedure PlaceDog(var Rig: TDogRig; const Ground, Forward: TVector3);
function LandingOffset(const Model: TDogModel; const State: TDogMotion;
  const Gait: TDogStride; I: Integer; Progress: Single): TVector3;

implementation

const
  Tau = 2*Pi;

function Saturate(X: Single): Single; inline;
begin
  Result:=EnsureRange(X,0.0,1.0);
end;

function Ease(X: Single): Single; inline;
begin
  X:=Saturate(X);
  Result:=Sqr(X)*(3-2*X);
end;

function Cycle(X: Single): Single; inline;
begin
  Result:=X-Floor(X);
end;

function DogStride(const Model: TDogModel; Speed: Single; TurnRate: Single): TDogStride;
var S, Pace, Span: Single;
begin
  S:=Sqrt(Model.Withers/0.56);
  Pace:=Abs(Speed)/S;
  Result.Moving:=Ease(Pace/0.58);
  Result.Trot:=Ease((Pace-1.24)/0.82);
  Result.Run:=Ease((Pace-3.42)/1.18);
  Result.Sprint:=Ease((Pace-5.45)/1.77);
  Result.Rate:=(1.03+Min(0.82,Pace*0.49)+Result.Trot*0.27+
    0.13*Max(0.0,Pace-2)+Result.Run*0.14)/S;
  { Shorten the stride during a pivot. Long steps on a tight arc would
    cross the midline, especially with the hind paws. }
  Result.Rate:=Max(Result.Rate,Abs(TurnRate)*1.04)*Min(1.0, Pace*8.0);
  Result.Length:=Abs(Speed)/Max(0.31,Result.Rate);
  Span:=Model.Withers*(0.70+0.10*Result.Trot+0.056*Result.Run);
  { Keep the hind paw outside the forward pad until the latter has
    cleared the track. Use the actual spacing of both feet. }
  Span:=Min(Span,Model.Rest[17].Z-Model.Rest[27].Z-0.207*Model.Withers);
  if Model.Withers<0.37 then Span:=Span*0.76;
  Result.Duty:=Min(0.64-0.18*Result.Trot-0.13*Result.Run,
    Span/Max(Result.Length,0.01));
  Result.Travel:=Result.Duty*Result.Length;
end;

function Direction(const R: TDogBasis; const V: TVector3): TVector3; inline;
begin
  Result.X:=R.X.X*V.X+R.Y.X*V.Y+R.Z.X*V.Z;
  Result.Y:=R.X.Y*V.X+R.Y.Y*V.Y+R.Z.Y*V.Z;
  Result.Z:=R.X.Z*V.X+R.Y.Z*V.Y+R.Z.Z*V.Z;
end;

function DogPoint(const Bone: TDogBasis; const Point: TVector3): TVector3;
begin
  Result:=Direction(Bone,Point)+Bone.Offset;
end;

function DogWeightedPoint(const Rig: TDogRig; const Influence: TDogInfluence;
  const Point: TVector3): TVector3;
var I: Integer;
begin
  Result:=Vector3(0,0,0);
  for I:=0 to 3 do
  begin
    if Influence.Weight[I]=0 then Break;
    Result:=Result+DogPoint(Rig[Influence.Bone[I]],Point)*(Influence.Weight[I]*(1/255));
  end;
end;

procedure PlaceDog(var Rig: TDogRig; const Ground, Forward: TVector3);
var I: Integer;
  function ToWorld(const V: TVector3): TVector3; inline;
  begin
    Result:=Vector3(Forward.Z*V.X+Forward.X*V.Z, V.Y, Forward.Z*V.Z-Forward.X*V.X);
  end;
begin
  for I:=0 to High(Rig) do
  begin
    Rig[I].X:=ToWorld(Rig[I].X);
    Rig[I].Y:=ToWorld(Rig[I].Y);
    Rig[I].Z:=ToWorld(Rig[I].Z);
    Rig[I].Offset:=ToWorld(Rig[I].Offset)+Ground;
  end;
end;

function Frame(const Origin, Anchor: TVector3; Pitch, Yaw, Roll: Single): TDogBasis;
var Sp,Cp,Sy,Cy,Sr,Cr: Single;
begin
  SinCos(Pitch,Sp,Cp);
  SinCos(Yaw,Sy,Cy);
  SinCos(Roll,Sr,Cr);
  Result.Z:=Vector3(Cp*Sy, Sp, Cp*Cy);
  Result.X:=Vector3(Cr*Cy-Sr*Sp*Sy, Sr*Cp, -Cr*Sy-Sr*Sp*Cy);
  Result.Y:=Vector3(-Sr*Cy-Cr*Sp*Sy, Cr*Cp, Sr*Sy-Cr*Sp*Cy);
  Result.Offset:=Anchor-Direction(Result,Origin);
end;

function Follow(const Parent: TDogBasis; const Origin: TVector3;
  Pitch, Yaw, Roll: Single): TDogBasis;
begin
  Result:=Frame(Origin,Origin,Pitch,Yaw,Roll);
  Result.X:=Direction(Parent,Result.X);
  Result.Y:=Direction(Parent,Result.Y);
  Result.Z:=Direction(Parent,Result.Z);
  Result.Offset:=DogPoint(Parent,Result.Offset);
end;

function AngleYZ(const V: TVector3): Single; inline;
begin
  Result:=ArcTan2(V.Y,V.Z);
end;

function Segment(const A,B,P,Q: TVector3): TDogBasis;
var
  U,D: TVector3;
  S,C,R,L: Single;
  procedure Bend(var Axis: TVector3); inline;
  var X,Y: Single;
  begin
    X:=Axis.X;
    Y:=TVector3.DotProduct(Axis,U);
    Axis.X:=X*C+Y*S;
    Axis:=Axis+U*(Y*(C-1)-X*S);
  end;
begin
  Result:=Frame(A,P,AngleYZ(Q-P)-AngleYZ(B-A),0,0);
  { After flexion in the sagittal plane, aim the bone at the lateral
    paw offset. Keep the elbow pointing in the original direction. }
  if Abs((Q.X-P.X)-(B.X-A.X))<0.00005 then Exit;
  D:=Q-P;
  L:=Sqrt(Sqr(D.Y)+Sqr(D.Z));
  if L<1e-5 then Exit;
  U:=Vector3(0,D.Y/L,D.Z/L);
  R:=ArcTan2(D.X,L)-ArcTan2(B.X-A.X,Sqrt(Sqr(B.Y-A.Y)+Sqr(B.Z-A.Z)));
  SinCos(R,S,C);
  Bend(Result.X);
  Bend(Result.Y);
  Bend(Result.Z);
  Result.Offset:=P-Direction(Result,A);
end;

function DotYZ(const P: TVector3): Single; inline;
begin
  Result:=Sqr(P.Y)+Sqr(P.Z);
end;

function Elbow(const A,B: TVector3; First2, Second2, Side: Single): TVector3;
var D: TVector3; D2, F, H: Single;
begin
  D:=B-A;
  D2:=Max(0.00001,DotYZ(D));
  F:=0.5+(First2-Second2)*0.5/D2;
  H:=Sqrt(Max(0.0,First2/D2-Sqr(F)))*Side;
  Result:=Vector3((A.X+B.X)*0.5,A.Y+F*D.Y-H*D.Z,A.Z+F*D.Z+H*D.Y);
end;

function LegPhase(I: Integer; const Gait: TDogStride; Reverse: Boolean): Single;
var Hand, Diagonal, Canter: Single;
begin
  { Walking is four-beat. At a trot, diagonal feet land together.
    Offset the leading hind and fore at speed, keeping phase continuous. }
  Hand:=I and 1;
  if Reverse then Hand:=1-Hand;
  if I<2 then
  begin
    Diagonal:=0.218+0.282*Gait.Trot+0.5*Hand;
    Canter:=0.22+Hand*0.22+Gait.Sprint*(0.11+0.01*Hand);
  end else
  begin
    Diagonal:=0.5*Hand;
    Canter:=Hand*(0.22-0.078*Gait.Sprint);
  end;
  Result:=Diagonal+Gait.Run*(Canter-Diagonal);
end;

procedure SweepPaw(const State: TDogMotion; const Paw:TVector3;
  var Reach:Single; out Dx,Yaw:Single);inline;
var Si,Co,R:Single;
begin
  Dx:=0;
  Yaw:=0;
  if (Abs(State.TurnRate)>0.001) and (State.Speed>0.001) then
  begin
    { Pose this paw at the point where it will be midway through stance.
      In a steady turn the body travels on an arc about the instantaneous
      centre of rotation. The four paws follow different radii. }
    Yaw:=EnsureRange(State.TurnRate*Reach/State.Speed,-0.43,0.43);
    SinCos(Yaw,Si,Co);
    R:=State.Speed*(1-State.PivotFraction)/State.TurnRate;
    Dx:=(Paw.X-R)*(Co-1)+Paw.Z*Si;
    Reach:=Paw.Z*(Co-1)-(Paw.X-R)*Si;
  end;
end;

function PawX(Offset,Base: Single): Single; inline;
begin
  Result:=Base*EnsureRange(Offset/Base,-0.46,1.08);
end;

function PawLimit(const Model: TDogModel): Single; inline;
begin
  Result:=0.5*Min(Model.Withers*0.73,Model.Rest[17].Z-Model.Rest[27].Z-Model.Withers*0.205);
end;

function LandingOffset(const Model: TDogModel; const State: TDogMotion;
  const Gait: TDogStride; I: Integer; Progress: Single): TVector3;
var Paw:TVector3; Limit:Single;
begin
  Paw:=Model.Rest[DogFirstLeg+I*DogLegBones+3];
  Limit:=PawLimit(Model);
  Result.Z:=Gait.Travel*(0.5-Progress);
  SweepPaw(State,Paw,Result.Z,Result.X,Result.Y);
  Result.X:=Paw.X*EnsureRange(Result.X/Paw.X,-0.27,0.82);
  Result.Z:=EnsureRange(Result.Z,-Limit,Limit);
end;

procedure AdvanceSteps(const Model: TDogModel; var State: TDogMotion;
  const Gait: TDogStride; const Before, After, OldHeading, Heading: TVector3; Dt: Single);
var
  I,Count,Last,Coming: Integer;
  Reset: Boolean;
  Score,Best,Up,Load: Single;
  LastPoint: TVector3;
  Si,Co,Yaw,Dx,Dz,Advance,Want,U,Next,Error,InAir,Support,Over,Limit,K: Single;
  Paw,Shift,Contact,Delta: TVector3;
  function AtStep(Fraction: Single): TVector3;
  begin
    Result:=LandingOffset(Model,State,Gait,I,Fraction);
  end;
begin
  { Transform every stance point by the inverse body displacement, in
    local coordinates even on long routes. The terrain plane supplies Y.
    Re-align the gait during flight, when there is no ground constraint. }
  Si:=OldHeading.Z*Heading.X-OldHeading.X*Heading.Z;
  Co:=OldHeading.Z*Heading.Z+OldHeading.X*Heading.X;
  if (Si=0) and (Co>=0) then begin Co:=1; Yaw:=0 end
  else Yaw:=ArcTan2(Si,Co);
  Delta:=After-Before;
  State.Pads:=Default(TFootPlacement);
  Reset:=not State.HasSteps or (Delta.LengthSqr>1.0) or (Dt>0.1);
  Dx:=Delta.X*Heading.Z-Delta.Z*Heading.X;
  Dz:=Delta.X*Heading.X+Delta.Z*Heading.Z;
  Advance:=Gait.Rate*Dt;
  Support:=Gait.Duty;
  InAir:=1-Support;
  Limit:=PawLimit(Model);
  LastPoint:=TVector3.Zero;
  Last:=-1;
  Coming:=0;
  Best:=99;
  Up:=-1;
  Count:=0;
  Load:=0;
  { Give the next landing a small head start when the dog is
    balancing on just one leg. Do not alter the flight of a gallop. }
  if (Gait.Trot<0.92) and not Reset then begin
    for I:=0 to 3 do with State.Step[I] do
      if Planted then Inc(Count) else if Progress>Up then begin Coming:=I; Up:=Progress end;
    if Count<2 then Load:=0.54 else if Count=2 then Load:=0.15;
  end;
  Count:=0;
  for I:=0 to 3 do with State.Step[I] do
  begin
    Paw:=Model.Rest[DogFirstLeg+I*DogLegBones+3];
    if Reset or not Planted then Want:=Cycle(State.Phase-LegPhase(I,Gait,State.OtherLead));
    if Reset then
    begin
      Planted:=(Want<Support) or (Gait.Moving=0);
      if Planted then begin
        Progress:=Min(1.0,Want/Support);
        Offset:=AtStep(Progress);
      end else begin
        Progress:=(Want-Support)/InAir;
        Offset:=AtStep(1.0);
      end;
      Continue;
    end;
    if Planted then
    begin
      Shift:=Paw+Offset;
      Contact:=Vector3(Shift.X*Co-Shift.Z*Si-Dx-Paw.X,Offset.Y-Yaw,
        Shift.X*Si+Shift.Z*Co-Dz-Paw.Z);
      Next:=Progress+Advance/Support;
      if ((Next<1) or (Advance<0.00001)) and
        (Abs(Contact.Z)<=Limit) and (Abs(Contact.Y)<0.51) and
        (Contact.X/Paw.X>= -0.46) and (Contact.X/Paw.X<=1.08) then
      begin
        Inc(Count);
        Progress:=Next;
        Offset:=Contact;
        Continue;
      end;
      Score:=Abs(Contact.Z)/Limit+Abs(Contact.X/Paw.X)*0.43+Abs(Contact.Y)*0.4;
      if Score<Best then begin Best:=Score; Last:=I; LastPoint:=Contact end;
      { Interpolate the actual push-off inside this time step. A sudden
        change in direction can force the paw to leave early. }
      Over:=Max(0.0,(Next-1)*Support);
      K:=EnsureRange(1-Over/Max(1e-6,Advance),0.0,1.0);
      Offset:=Offset+(Contact-Offset)*K;
      Offset.Z:=EnsureRange(Offset.Z,-Limit,Limit);
      Offset.X:=PawX(Offset.X,Paw.X);
      Progress:=EnsureRange(Over/InAir,0.038,0.76);
      Planted:=False;
    end else begin
      U:=Support+Progress*InAir;
      Error:=Cycle(Want-U-Advance+0.5)-0.5;
      K:=EnsureRange(Error*3.3,-0.36,0.57);
      if I=Coming then K:=K+Load;
      K:=K+0.15*(1-Gait.Trot);
      Next:=Progress+Dt*Min(7.5+0.6*Gait.Trot,Max(1.26,Gait.Rate)*(1+K)/InAir);
      if Next>=1 then
      begin
        Progress:=EnsureRange((Next-1)*InAir/Support,0,0.98);
        Offset:=AtStep(Progress);
        Inc(Count);
        Planted:=True;
      end else Progress:=Next;
    end;
  end;
  { Walks have no suspended phase. Hold the best placed paw a little
    longer, or complete the most advanced swing if that would stretch
    the leg too far. Keep the two airborne phases of a fast gallop. }
  if (Count=0) and not Reset and (Gait.Trot<0.67) then
  begin
    if Last>=0 then K:=LastPoint.X/Model.Rest[DogFirstLeg+Last*DogLegBones+3].X;
    if (Last>=0) and ((Up<0) or ((K>= -0.5) and (K<=1.19) and
      (Abs(LastPoint.Z)<=Limit+0.008) and (Abs(LastPoint.Y)<0.6))) then
    with State.Step[Last] do
    begin
      Planted:=True;
      Progress:=0.99;
      Offset:=LastPoint;
    end else
    with State.Step[Coming] do
    begin
      Paw:=Model.Rest[DogFirstLeg+Coming*DogLegBones+3];
      Planted:=True;
      Offset:=Offset+(AtStep(0.0)-Offset)*Ease(Progress);
      Offset.X:=PawX(Offset.X,Paw.X);
      Offset.Z:=EnsureRange(Offset.Z,-Limit,Limit);
      Progress:=Min(0.68,1-Progress);
    end;
  end;
  State.HasSteps:=True;
end;


{ Report a new support just once per leg. Only a landing needs the
  small ankle transform. No skinning or additional surface lookup. }
{ A planted pad pivots about the middle of the toe print. Tilting
  the ankle alone displaces the point by fractions of a millimetre,
  enough to move it to the other side of a vertical edge. }
function AnkleOffset(const Toe:TVector3;Pitch,Yaw,Roll:Single):TVector3;
var Sp,Cp,Sy,Cy,Sr,Cr,X,Z:Single;
begin
  SinCos(Pitch,Sp,Cp);
  SinCos(Roll,Sr,Cr);
  SinCos(Yaw,Sy,Cy);
  X:=0.5*(Toe.X*(1-Cr)+Sr*Toe.Y);
  Z:=0.5*(Toe.Z*(1-Cp)+Sp*(Cr*Toe.Y+Sr*Toe.X));
  Result:=Vector3(X*Cy+Z*Sy,0.5*(Toe.Y*(1-Cr*Cp)-Toe.Z*Sp-Toe.X*Sr*Cp),Z*Cy-X*Sy);
end;

function PlantedPaw(const Model: TDogModel; const State: TDogMotion;
  const Gait: TDogStride; I: Integer; Previous: Boolean;
  out Center, Axis: TVector3): Boolean;
var Start:Integer; P,Reach,Dx,Yaw,Scale:Single; Paw,Toe:TVector3; Basis:TDogBasis;
begin
  if State.HasSteps then Result:=State.Step[I].Planted
  else begin
    P:=Cycle(State.Phase-LegPhase(I,Gait,State.OtherLead));
    Result:=(P<Gait.Duty) or (Gait.Moving=0);
  end;
  if Previous or not Result then Exit;
  Start:=DogFirstLeg+I*DogLegBones+3;
  Paw:=Model.Rest[Start];
  if State.HasSteps then with State.Step[I].Offset do
  begin Dx:=X; Yaw:=Y; Reach:=Z end
  else begin
    Reach:=Gait.Travel*(0.5-Min(1.0,P/Gait.Duty));
    SweepPaw(State,Paw,Reach,Dx,Yaw);
  end;
  Paw.Y:=Paw.Y+State.Ground[I]+State.Pitch*Reach+State.Bank*Dx;
  Paw.Z:=Paw.Z+Reach;
  Paw.X:=Paw.X+Dx;
  if State.Pads.Valid then
  begin
    Scale:=State.Pads.Slope;
    Paw:=Paw+AnkleOffset(Model.Rest[Start+1]-Model.Rest[Start],ArcTan(State.Pitch*Scale),Yaw,ArcTan(State.Bank*Scale));
  end else Scale:=1;
  Basis:=Frame(Model.Rest[Start],Paw,ArcTan(State.Pitch*Scale),Yaw,ArcTan(State.Bank*Scale));
  Toe:=DogPoint(Basis,Model.Rest[Start+1]);
  Center:=(Paw+Toe)*0.5;
  if State.Pads.Valid then Center.Y:=State.Pads.Level[I]
  else Center.Y:=Center.X*State.Bank+Center.Z*State.Pitch;
  Axis:=Basis.Z;
end;

procedure Leg(const Model: TDogModel; const State: TDogMotion;
  const Gait: TDogStride; I: Integer; var Pose: TDogPose);
var
  Start, Root: Integer;
  Fore: Boolean;
  P, Swing, Arc, Reach, Travel, Height, Side, L1, L2, L3, Ratio, Z, Lift,
    FootAngle, Fold, Step, MaxD, MinD, Limit, Bias, Yaw, Dx, Cx, Bx, PitchSlope, RollSlope: Single;
  A, B, C, Paw, Toe, Delta: TVector3;
  procedure FlexAnkle;
  var Y,X,W,Move,Folded,Goal:Single;
  begin
    { Keep the pad on its arc and rotate the pastern first. At full
      extension it comes into line with the leg. On a high step the
      front carpus folds forwards and the hock folds backwards.
      Vary the fold continuously across both sides of the joint. }
    Y:=A.Y-Paw.Y;
    X:=A.Z-Paw.Z;
    W:=Ease((DotYZ(C-A)-Sqr(MaxD-0.058*Height))/(0.62*MaxD*Height));
    Move:=Z;
    if W>0 then begin
      Goal:=EnsureRange(X/Sqrt(Max(0.00001,Sqr(X)+Sqr(Y))),-0.872,0.872);
      Move:=Move+W*(Goal-Move);
    end;
    Folded:=Ease(((0.396+0.038*Ord(Fore))*Height+L3-Y)/(0.358*Height));
    Folded:=Folded*Ease((Side*X+0.459*Height)/(0.391*Height));
    Move:=Move+Folded*(Side*0.926-Move);
    Move:=Move*(1-0.048*Ease((0.42-Height)/0.132));
    C.Y:=Paw.Y+L3*Sqrt(Max(0.,1-Sqr(Move)));
    C.Z:=Paw.Z+L3*Move;
  end;
begin
  Start:=DogFirstLeg+I*DogLegBones;
  Fore:=I<2;
  Root:=Ord(Fore);
  Height:=Model.Withers;
  L1:=DotYZ(Model.Rest[Start+1]-Model.Rest[Start]);
  L2:=DotYZ(Model.Rest[Start+2]-Model.Rest[Start+1]);
  L3:=(Model.Rest[Start+2]-Model.Rest[Start+3]).Length;
  Side:=-1;
  if Fore then Side:=1;
  Travel:=Gait.Travel;
  if State.HasSteps then
  begin
    Pose.Stance[I]:=State.Step[I].Planted;
    if Pose.Stance[I] then Swing:=0 else Swing:=State.Step[I].Progress;
    P:=Gait.Duty;
  end else begin
    { A standalone pose can be sampled without simulation history. }
    P:=Cycle(State.Phase-LegPhase(I,Gait,State.OtherLead));
    Pose.Stance[I]:=(P<Gait.Duty) or (Gait.Moving=0);
    Swing:=Saturate((P-Gait.Duty)/(1-Gait.Duty));
  end;
  Arc:=Sin(Pi*Swing);
  { The support interval has exactly minus the dog's velocity in the
    moving frame. Ease in the return over the rest of the stride. }
  Reach:=Travel*(0.5-Min(1.0,P/Gait.Duty));
  if Swing>0 then
    Reach:=Reach+Travel*Ease(Swing)-Min(Height*(0.059+0.058*Gait.Run),Gait.Length*(1-Gait.Duty)/(2*Pi))*Sin(Tau*Swing);
  Fold:=Arc*Gait.Moving;
  if State.HasSteps then Fold:=Max(Fold,Arc*0.56);
  Lift:=Height*Fold*(0.086+0.046*Gait.Trot+0.040*Gait.Run);
  if Fore then
  begin
    Reach:=Reach+Height*Fold*Gait.Run*(0.213*Swing-0.031);
    Lift:=Lift*(1+0.27*Cos(Pi*Swing));
  end else
  begin
    Reach:=Reach+Height*Fold*Gait.Run*(0.053-0.235*Swing);
    Lift:=Lift*(1-0.20*Cos(Pi*Swing));
  end;
  Paw:=Model.Rest[Start+3];
  if not State.HasSteps then SweepPaw(State,Paw,Reach,Dx,Yaw)
  else with State.Step[I].Offset do begin
    if Pose.Stance[I] then begin Dx:=X; Yaw:=Y; Reach:=Z end
    else begin
      { Interpolate from the actual push-off point to the landing
        point predicted for this turn. Retain the toe and wrist arcs. }
      Bias:=Ease(Swing);
      Delta.Z:=0.5*Travel;
      SweepPaw(State,Paw,Delta.Z,Delta.X,Delta.Y);
      Delta.X:=Paw.X*EnsureRange(Delta.X/Paw.X,-0.27,0.82);
      Dx:=PawX(X+(Delta.X-X)*Bias,Paw.X);
      Limit:=PawLimit(Model);
      Reach:=Reach+Travel*(0.5-Bias)+Z+(Delta.Z-Z)*Bias;
      Reach:=EnsureRange(Reach,-Limit,Limit);
      Yaw:=EnsureRange(Y+(Delta.Y-Y)*Bias,-0.55,0.55);
    end;
  end;
  if State.Pads.Valid and not Pose.Stance[I] then
  begin
    { Natural swing lift already includes the clearance needed on a
      level path. Do not add a full second lift over a raised kerb. }
    Bias:=(State.Pads.Level[I]-State.Ground[I])/Height;
    Lift:=Lift*(1-0.79*Ease((Bias-0.033)/0.134)*Ease((Arc-0.507)/0.325));
  end;
  FootAngle:=-Fold*(0.59+0.56*Gait.Trot+0.29*Gait.Run)*(0.93+0.52*Cos(Pi*Swing));
  if not Fore then FootAngle:=FootAngle*0.49;
  Toe:=Model.Rest[Start+4]-Model.Rest[Start+3];
  if Toe.Z>0.001 then FootAngle:=Max(FootAngle,-ArcTan2(Lift,Toe.Z+0.009));
  if State.Pads.Valid then
  begin
    { The contact height is measured at the middle of the pad. Pivot
      the paw about that point when following a continuous grade. }
    if State.Pads.Hold[I].Y>0 then begin
      Delta:=State.Pads.Hold[I];
      Toe:=(Model.Rest[Start+4]-Paw)*0.5;
      Bias:=Sin(Yaw);
      Z:=Cos(Yaw);
      Dx:=PawX(Dx+(Delta.X-Paw.X-Toe.X*Z-Toe.Z*Bias-Dx)*Delta.Y,Paw.X);
      { A raised foot can reach farther out, but never into
        the other leg's space underneath the abdomen. }
      Limit:=PawLimit(Model);
      Reach:=Reach+(Delta.Z-Paw.Z-Toe.Z*Z+Toe.X*Bias-Reach)*Delta.Y;
      Bias:=Limit+Height*(0.224+0.109*Gait.Run);
      Z:=Limit;
      if not Fore then
        Z:=EnsureRange(Pose.Paw[I-2].Z-Paw.Z-Height*0.2,Limit,Bias)
      else if State.Step[I+2].Planted then
        Z:=EnsureRange(Paw.Z-Model.Rest[Start+3+2*DogLegBones].Z-Height*0.2-
          State.Step[I+2].Offset.Z,Limit,Bias)
      else Z:=Min(Bias,Paw.Z-Model.Rest[Start+3+2*DogLegBones].Z-Height*0.195);
      if Fore then Reach:=EnsureRange(Reach,-Z,Bias)
      else Reach:=EnsureRange(Reach,-Bias,Z);
    end;
    { The hind foot may already be reaching down when the same-side
      foreleg is folding. Make room for the incoming paw rather than
      pushing it back into a kerb after planning its touchdown. }
    if Fore and not Pose.Stance[I] and not State.Step[I+2].Planted and
      (State.Step[I+2].Progress>0.67) then begin
      Delta:=State.Pads.Hold[I+2];
      if State.Pads.Down[I+2] and (Delta.Y>0) then begin
        Toe:=(Model.Rest[Start+2*DogLegBones+4]-Model.Rest[Start+2*DogLegBones+3])*0.5;
        Z:=Delta.Z-Toe.Z-Paw.Z+Height*0.206;
        Bias:=Delta.Y*Ease((State.Step[I+2].Progress-0.747)/0.153);
        Reach:=Max(Reach,Reach+Bias*(Z-Reach));
      end;
    end;
    if not Fore and not Pose.Stance[I] then
      Reach:=Min(Reach,Pose.Paw[I-2].Z-Paw.Z-Height*0.195);
    PitchSlope:=ArcTan(State.Pitch*State.Pads.Slope);
    RollSlope:=ArcTan(State.Bank*State.Pads.Slope);
    Toe:=Model.Rest[Start+4]-Paw;
    Paw:=Paw+AnkleOffset(Toe,PitchSlope+FootAngle,Yaw,RollSlope);
    Paw.Y:=Paw.Y+State.Pads.Level[I]+Lift;
  end else begin
    PitchSlope:=ArcTan(State.Pitch);
    RollSlope:=ArcTan(State.Bank);
    Paw.Y:=Paw.Y+State.Ground[I]+State.Pitch*Reach+State.Bank*Dx+Lift;
  end;
  Paw.Z:=Paw.Z+Reach;
  Paw.X:=Paw.X+Dx;
  Pose.Paw[I]:=Paw;
  { Establish a carpal/hock target a rigid metacarpal above the pad.
    A lifted front wrist folds farther back than the hind hock. }
  Ratio:=Reach/Height;
  Z:=(Model.Rest[Start+2].Z-Model.Rest[Start+3].Z)/L3;
  Z:=Z-Ratio*(1.05+0.06*Gait.Run);
  if Fore then Z:=Z+0.19*Max(0.,Ratio);
  if Fore then Z:=Z+Fold*(0.79+Gait.Trot*0.45+Gait.Run*0.24)*Cos(2.62*Swing-0.31)
          else Z:=Z-Fold*(0.34+0.26*Gait.Run);
  Z:=EnsureRange(Z,-0.831,0.86);
  Cx:=Model.Rest[Start+2].X+0.86*Dx;
  Bx:=Model.Rest[Start+1].X+0.48*Dx;
  L3:=Sqrt(Max(0.00001,Sqr(L3)-Sqr(Cx-Paw.X)));
  C:=Vector3(Cx,Paw.Y+L3*Sqrt(1-Sqr(Z)),Paw.Z+Z*L3);
  A:=DogPoint(Pose.Bones[Root],Model.Rest[Start]);
  Step:=0.118+0.124*Ord(Fore);
  A.Z:=A.Z+Reach*Step;
  A.X:=A.X+0.095*Dx;
  L1:=Max(L1*0.75,L1-Sqr(Bx-A.X)+Sqr(Model.Rest[Start+1].X-Model.Rest[Start].X));
  L2:=Max(L2*0.75,L2-Sqr(Cx-Bx)+Sqr(Model.Rest[Start+2].X-Model.Rest[Start+1].X));
  { Rotate and translate the scapula before solving the two long bones.
    Near full extension keep the feet planted by giving at the shoulder. }
  MaxD:=0.974*(Sqrt(L1)+Sqrt(L2));
  MinD:=Max(Abs(Sqrt(L1)-Sqrt(L2))+0.006,Height*(0.18+0.087*Ord(Fore)));
  Limit:=Height*(0.044+0.007*Ord(Fore));
  if State.Pads.Valid then
  begin
    Bias:=Ease((0.42-Height)/0.132);
    MaxD:=MaxD*(1-0.012*Bias);
    MinD:=Max(MinD,Height*(0.148+0.111*Bias));
    FlexAnkle;
  end;
  Delta:=C-A;
  if DotYZ(Delta)>Sqr(MaxD) then
  begin
    Bias:=Max(0., Abs(Delta.Z)-MaxD*0.61);
    A.Z:=A.Z+Sign(Delta.Z)*Min(Bias,Limit);
    A.Y:=Min(A.Y,C.Y+Sqrt(Max(0.0001,Sqr(MaxD)-Sqr(C.Z-A.Z))));
  end;
  if DotYZ(C-A)<Sqr(MinD) then
    A.Y:=C.Y+Sqrt(Max(0.0001,Sqr(MinD)-Sqr(A.Z-C.Z)));
  if (Fore or State.Pads.Valid) and (Side*(C.Z-A.Z)<0.013*Height*Ord(State.Pads.Valid)) then
  begin
    Bias:=Sqrt(L1)*(0.11+0.078*Ord(Fore));
    Z:=A.Z-Side*Sqrt(L1-Sqr(Bias));
    A.Y:=Max(A.Y,C.Y+Bias+Sqrt(Max(0.0,L2-Sqr(C.Z-Z))));
  end;
  B:=Elbow(A,C,L1,L2,Side);
  B.X:=Bx;
  Pose.Bones[Start]:=Segment(Model.Rest[Start],Model.Rest[Start+1],A,B);
  Pose.Bones[Start+1]:=Segment(Model.Rest[Start+1],Model.Rest[Start+2],B,C);
  Pose.Bones[Start+2]:=Segment(Model.Rest[Start+2],Model.Rest[Start+3],C,Paw);
  Pose.Bones[Start+3]:=Frame(Model.Rest[Start+3],Paw,
    FootAngle+PitchSlope,Yaw,RollSlope);
  Pose.Bones[Start+4]:=Pose.Bones[Start+3];
end;

procedure PoseDog(const Model: TDogModel; const State: TDogMotion; out Pose: TDogPose);
var G: TDogStride;
  H, Clock, P, A, B, Sway, Bounce, Fast, Breath, Alert, Pull, Look, Nod, Roll,
  Yaw, Bob, Bank, Curve, RaiseTail, Support, Tilt, Slope, Blink, Wink, Flutter, Sniff, Lower, Terrain: Single;
  EarBeat, EarPitch, EarYaw, EarRoll, Pant, TipSwing: Single;
  I: Integer;
  Here, Anchor: TVector3;
begin
  G:=DogStride(Model,State.Speed,State.TurnRate);
  H:=Model.Withers;
  P:=Tau*State.Phase;
  Clock:=State.Clock;
  Fast:=G.Run*G.Moving;
  Alert:=Saturate(State.Excitement);
  Sniff:=Saturate(State.Sniff);
  if State.Pads.Valid and (Sniff>0.24) then begin
    Terrain:=State.Pads.Base+Model.Nose.Z*State.Pitch;
    Lower:=Max(0.0,State.Pads.Nose-Terrain-0.007);
    Sniff:=Sniff*(1-Min(0.77,Lower*(0.78+0.65*Ease((0.42-H)/0.13))/H)
      *Ease((Sniff-0.24)/0.31));
  end;
  Breath:=Sin(Tau*State.BreathPhase);
  Sway:=G.Moving*Sin(P+0.44);
  if State.OtherLead then Sway:=-Sway;
  A:=0.5*(State.Ground[2]+State.Ground[3]);
  B:=0.5*(State.Ground[0]+State.Ground[1]);
  Tilt:=ArcTan(State.Pitch);
  Bounce:=Sin(2*P-1.11)*G.Moving*(0.017+0.013*G.Trot)*(1.-Fast);
  { Short pivot steps lack the vertical impulse and the centrifugal
    force of a full stride. }
  Bounce:=Bounce*(1-0.68*Ease((Abs(State.TurnRate)-1.25)/2.2));
  Roll:=0.045*Sway*(1-Fast*0.84);
  Bank:=EnsureRange(-State.TurnRate*State.Speed*(1-State.PivotFraction)*0.041,-0.28,0.28);
  Pull:=Fast*Cos(P-0.52);
  Slope:=0.073*Pull;
  Support:=G.Moving*(0.012+0.019*G.Trot);
  for I:=0 to 1 do
  begin
    Here:=Model.Rest[I];
    Bob:=Bounce-Support;
    Yaw:=Sway*(1-Fast)*(0.086-I*0.141);
    if I=0 then
    begin
      Here.Y:=Here.Y+A;
      Here.Z:=Here.Z+H*(0.032*Pull);
      Bob:=Bob-Fast*(0.006+0.053*Sin(P+0.29));
    end else
    begin
      Here.Y:=Here.Y+B;
      Here.Z:=Here.Z-H*(0.025*Pull);
      Bob:=Bob+0.004*Breath-Fast*(0.016+0.052*Sin(P-2.03))-0.146*Sniff;
    end;
    Here.Y:=Here.Y+Bob*H;
    Here.X:=Here.X+H*(0.016*Sway-Bank*0.22);
    Pose.Bones[I]:=Frame(Model.Rest[I],Here,Tilt+Slope-Sniff*(0.082+0.101*I),Yaw,Bank+Roll*(1-2*I));
  end;

  { A dog's head counteracts the shoulder bounce. Do not orient it as an
    extension of the spine, including while watching a passing rider. }
  Look:=EnsureRange(State.Look,-1.23,1.23)*(1-0.54*Sniff)+0.124*Sniff*Sin(Clock*5.7);
  Nod:=EnsureRange(State.Nod,-0.53,0.39)*(1-0.94*Sniff);
  Anchor:=DogPoint(Pose.Bones[1],Model.Rest[2]);
  Pose.Bones[2]:=Frame(Model.Rest[2],Anchor,
    Tilt*(0.69+0.31*Sniff)-0.10-0.25*Fast+Nod*0.49-1.42*Sniff+0.041*Alert-0.027*Breath,
    0.49*Look-0.032*Sway, Bank*0.52);
  Anchor:=DogPoint(Pose.Bones[2],Model.Rest[3]);
  Curve:=0.5+0.5*Sin(Clock*7.4+0.68);
  Pose.Bones[3]:=Frame(Model.Rest[3],Anchor,Tilt*(0.52+0.48*Sniff)-0.068+Nod-0.112*Fast
    -0.31*Bounce+0.025*Sin(Clock*2.9)-0.992*Sniff,Look+0.038*Sway,
    Bank*0.35+0.058*Sin(0.85*Clock)*Abs(Look));
  if Sniff>0.42 then
  begin
    { Let the nose approach the surface by flexing the front legs.
      Respect both slopes, and keep the muzzle clear of the ground. }
    Here:=DogPoint(Pose.Bones[3],Model.Nose);
    Terrain:=State.Pads.Base+Here.Z*State.Pitch+Here.X*State.Bank;
    if State.Pads.Valid then Terrain:=Max(Terrain,State.Pads.Nose);
    Lower:=(Terrain+0.045+H*(0.039+0.009*Sin(Clock*9.15))-Here.Y)*Ease((Sniff-0.42)/0.58);
    Lower:=EnsureRange(Lower,-0.14*H,0.22*H);
    for I:=1 to 3 do Pose.Bones[I].Offset.Y:=Pose.Bones[I].Offset.Y+Lower;
  end;
  { Front paws first. Hind feet can tuck in behind them at a ledge. }
  for I:=0 to 3 do Leg(Model,State,G,I,Pose);
  { Keep the mouth together on a quiet walk. Opening the jaw, panting
    and extending the tongue must agree during the transition to a run. }
  Pant:=Saturate(Ease((Alert-0.35)/0.65)+0.29*G.Trot+0.56*Fast)*(1-Sniff);
  Pose.Bones[4]:=Follow(Pose.Bones[3],Model.Rest[4],
    -(0.004+0.009*Curve+Pant*(0.206+0.041*Curve)),0,0);
  { The foot chains have no separate toe mesh. Spare terminal slot 18
    moves the tip of the tongue with the lower jaw. }
  Anchor:=Model.Nose;
  Anchor.Y:=Anchor.Y-H*0.055;
  Anchor.Z:=Anchor.Z-H*0.047;
  { The tip follows the vertical stride with a small delay. Keep the
    resting tongue tucked inside the mouth, including during a sniff. }
  TipSwing:=Fast*Sin(P-0.86);
  Pose.Bones[DogTongueBone]:=Follow(Pose.Bones[4],Anchor,
    -(0.394+0.284*Curve+0.102*TipSwing)*Pant,
    (0.062*Sin(Clock*2)+0.077*Fast*Sin(P+0.93))*Pant,0.094*TipSwing);
  Pose.Bones[DogTongueBone].Offset:=Pose.Bones[DogTongueBone].Offset+
    Pose.Bones[4].Z*(H*(0.061*Pant-0.015-0.023*Sniff))+
    Pose.Bones[4].Y*(H*0.011*Pant);
  { A brief fast closure and longer reopening. Offset the two gaps
    within the period, so a group of animals cannot blink in unison. }
  Wink:=Frac(Clock/8.63)*8.63;
  if Wink<3.54 then Wink:=Wink-1.81 else Wink:=Wink-5.31;
  if Wink<0 then Blink:=1-Ease(-Wink/0.074)
  else Blink:=1-Ease(Wink/0.139);
  Pose.Bones[DogUpperLid]:=Pose.Bones[3];
  Pose.Bones[DogLowerLid]:=Pose.Bones[3];
  Pose.Bones[DogUpperLid].Offset:=Pose.Bones[3].Offset+
    (Pose.Bones[3].Z*0.185-Pose.Bones[3].Y*0.758)*(Blink*Model.EyeRadius);
  Pose.Bones[DogLowerLid].Offset:=Pose.Bones[3].Offset+
    (Pose.Bones[3].Z*0.170+Pose.Bones[3].Y*0.405)*(Blink*Model.EyeRadius);
  { Local +Y reaches upright ear tips, -Y reaches the hanging ones.
    Air drag and head bob therefore have different signs and amplitudes.
    Keep the ear roots with the skull and the two folds out of phase. }
  for I:=5 to 6 do
  begin
    A:=I*2-11;
    Flutter:=0.035*Sin(Clock*5.19+A)*Sqr(Curve);
    EarBeat:=G.Moving*Sin(2*P-0.42+A*0.32);
    case Model.Breed of
      dbShepherd,dbCorgi:
        begin
          EarPitch:=0.18*Fast-0.036*Alert+Flutter
            +EarBeat*(0.024+0.026*G.Trot)+0.048*Fast*Sin(P+A*0.26);
          EarYaw:=A*(0.062*Sin(Clock*2.41+A)-0.07*Alert+0.12*Fast);
          EarRoll:=A*(0.061*Alert-0.073*Fast+0.036*Sin(Clock*1.63+A));
        end;
      dbCollie:
        begin
          EarPitch:=-0.047*Fast+Flutter+0.085*EarBeat+0.08*Fast*Sin(P-0.9+A*0.31);
          EarYaw:=A*(0.104*Fast-0.087*Alert+0.041*Sin(Clock*2.41+A));
          EarRoll:=A*(0.107*Alert+0.065*EarBeat-0.081*Fast*Sin(P+A*0.26));
        end;
      dbLabrador:
        begin
          EarPitch:=-0.124*Fast+0.031*EarBeat+0.046*Fast*Sin(P-1.11+A*0.34);
          EarYaw:=A*(0.046*Fast+0.017*EarBeat);
          EarRoll:=A*(0.012+0.031*G.Moving+0.037*EarBeat+
            0.110*Fast*(1.+Sin(P-1.08+A*0.21)));
        end;
    end;
    Pose.Bones[I]:=Follow(Pose.Bones[3],Model.Rest[I],EarPitch,EarYaw,EarRoll);
  end;
  Anchor:=DogPoint(Pose.Bones[0],Model.Rest[7]);
  RaiseTail:=0.07+0.22*G.Moving+0.18*Alert;
  for I:=7 to 13 do
  begin
    A:=(I-7)/6;
    Yaw:=(0.15+0.32*Alert)*Sin(Clock*5.13-A*1.79)+0.18*Sway-A*State.TurnRate*0.16;
    Pose.Bones[I]:=Frame(Model.Rest[I],Anchor,
      Tilt*0.54-RaiseTail*(0.86+0.44*A)+0.086*Sin(Clock*3.12-A*2)+Sway*0.05,Yaw,0);
    if I<13 then Anchor:=DogPoint(Pose.Bones[I],Model.Rest[I+1]);
  end;
  { The drop ring and brass tag pivot on a transverse pin under
    the collar. Preserve the down direction during a deep sniff. }
  Anchor:=DogWeightedPoint(Pose.Bones,Model.TagBind,Model.TagPivot);
  Pose.Bones[DogTagBone]:=Frame(Model.TagPivot,Anchor,
    0.045+0.082*G.Moving*Sin(2*P-1.42)+0.124*Fast*Sin(P-1.13)-0.141*Sniff,
    0.515*Look+Sway*0.095+0.035*Breath,
    0.105*G.Moving*Sin(P-0.31)+Bank*0.48);
  Pose.Collar:=DogWeightedPoint(Pose.Bones,Model.RingBind,Model.Ring);
  Pose.Nose:=DogPoint(Pose.Bones[3],Model.Nose);
end;

end.

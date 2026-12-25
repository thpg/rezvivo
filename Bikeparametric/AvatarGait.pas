unit AvatarGait;
{$mode objfpc}{$H+}
interface
uses Math, SysUtils, TripoRig, RiderDynamics;
const GAIT_HEIGHT_SAMPLES=32;
type
  TGaitHeightCurve=array[0..GAIT_HEIGHT_SAMPLES-1]of Single;
  { Immutable phase-independent support solution. Numeric only; valid for the
    exact fitted limb/sole bind and gait inputs used to prepare it. }
  TGaitPrepared = record
    Duty, Travel, RunStart, SupportBase: Single;
    RunDuty,StartZ,HalfWidth:Single;
    Speed,RunBlend,GroundSlope,Scale,Rate,Amount,Run,Pace,RunPace:Single;
    Forward,Lateral:TTripoVec3;
    WalkHeight: TGaitHeightCurve;
  end;
  TGaitAxialRole=(garRest,garPelvis,garWaist,garSpine01,garSpine02,garNeck,garHead);
  TGaitAxialNode=record
    BindLocal,BindWorld:TTripoMat4;
    Role:TGaitAxialRole;
  end;
  { Captured once per fitted profile. Treat Nodes as immutable. Only the
    root-to-head ancestor chain is retained, with no live rig references. }
  TGaitAxialProfile=record
    Nodes:array of TGaitAxialNode;
    HeadInverseBind:TTripoMat4;
  end;
  TGaitAxialFrame=record
    HeadSkin:TTripoMat4;
    Waist,Chest:TTripoVec3;
    HasWaist,HasChest:Boolean;
  end;
  TGaitPreparedCacheStats = record
    Hits, Misses, Bypasses: QWord;
  end;
  TGaitFoot = record
    Stance: Boolean;
    Phase, Pitch, KneeFlexion, Error, SoleY, SwingCorrection: Single;
    Ankle, Contact: TTripoVec3;
  end;
  TGaitFrame = record
    Offset, Forward, Lateral: TTripoVec3;
    Feet: array[0..1] of TGaitFoot;
    FootContactsValid:Boolean; { False for coarse body-only frame; no invented IK contacts }
    Cadence, Duty, StepLength, PelvisYaw, ShoulderYaw: Single;
    Phase, Amount, Run, Scale: Single;
    VerticalVelocity, VerticalAcceleration: Single;
    { A non-locomotion action supplies the same body motion/contact used by
      its pose. Ordinary walking/running keeps the phase-integrated path. }
    ActionDynamics:Boolean;
    ActionSupport,ActionAmount:Single;
    WalkHeight:TGaitHeightCurve;
    ShoulderProtraction: array[0..1] of Single; { left, right; degrees }
  end;
  TGaitDynamicsState = record
    Initialized: Boolean;
    Phase: Double;
    Velocity: array[0..3] of Double;
    Frame: TRiderDynamicsFrame;
  end;
  { Actor-owned procedural gesture, evaluated before skin, cloth and hair.
    Never retain a mutable rig outside the actor's evaluation scope. }
  TCharacterGaitModifier=procedure(Rig:TTripoRig;var Frame:TGaitFrame)of object;
const
  { Local MCP, PIP, DIP and base spread, in the order used by PoseHandAngles.
    The index and thumb trail the swing while the two outer fingers curl in. }
  GaitLooseHand:TFingerAngles=(
    (23,34,15,1.4),(28,41,18,-0.3),(32,47,21,-1.7),(36,52,23,-4.0),(15,22,12,41));
  GaitClosedHand:TFingerAngles=(
    (65,85,65,0),(65,85,65,0),(65,85,65,0),(65,85,65,0),(12,35,35,55));
function LooseArmProportion(UpperLength,ForeLength,Scale:Single):Single;inline;
procedure GaitHandAngles(const Frame:TGaitFrame;Side:Single;out Angles:TFingerAngles);
procedure FitLooseArm(R:TTripoRig;const Shoulder,Lat,Fwd:TTripoVec3;
  Side,Scale,UpperLength,ForeLength,Pace,Margin:Single;var Elbow,Hand:TTripoVec3);
function GaitFrequency(Speed, Scale: Single; Running: Boolean;
  RunBlend:Single=-1): Single;
procedure ClearHangingHand(R:TTripoRig;const Lateral,Forward:TTripoVec3;
  Side,Scale,Allowance:Single;var Elbow,Hand:TTripoVec3);
function AdvanceGaitPhase(Phase,Dt,Speed,Scale,RunBlend:Single):Single;
function AvatarGaitScale(R: TTripoRig): Single;
procedure AvatarGaitSole(R:TTripoRig;Foot:Integer;const Forward:TTripoVec3;
  out Heel,Toe:TTripoVec3);
function GaitSupport(Phase,Duty:Single):Single;
procedure GaitVerticalMotion(Phase,Duty,Rate:Single;out Height,Velocity,Acceleration:Single);
procedure GaitBodyMotion(Phase,Duty,Rate,Scale,Amount,Run:Single;
  const WalkHeight:TGaitHeightCurve;
  out Height,Velocity,Acceleration:Single);
procedure PoseAvatarGait(R: TTripoRig; Phase, Speed: Single; Running: Boolean;
  out Frame: TGaitFrame; RunBlend:Single=-1; GroundSlope:Single=0);
procedure ApplyGaitAxialPose(Rig:TTripoRig;const Prepared:TGaitPrepared;Phase:Single);
function CaptureGaitAxialProfile(Rig:TTripoRig):TGaitAxialProfile;
function CalculateGaitHeadSkin(const Profile:TGaitAxialProfile;
  const Prepared:TGaitPrepared;Phase:Single):TTripoMat4;
function CalculateGaitAxialFrame(const Profile:TGaitAxialProfile;
  const Prepared:TGaitPrepared;Phase:Single):TGaitAxialFrame;
procedure CalculateGaitBodyFrame(const Prepared:TGaitPrepared;
  Phase,Speed,RunBlend,Slope:Single;out Frame:TGaitFrame);
procedure PrepareAvatarGaitSetup(R:TTripoRig;Speed:Single;Running:Boolean;
  out Setup:TGaitPrepared;RunBlend:Single=-1;GroundSlope:Single=0);
procedure AdvanceGaitDynamics(var State:TGaitDynamicsState;
  const Gait:TGaitFrame; Effort,Composition,Dt:Single);
{ Set False for an uncached parity oracle. Environment
  REZVIVO_GAIT_PREPARED_CACHE=0 sets the initial value to False. }
var GaitPreparedCacheEnabled: Boolean = True;
function GaitPreparedCacheStats: TGaitPreparedCacheStats;
procedure ClearGaitPreparedCache;
implementation
const GAIT_PREPARED_CACHE_SIZE=64;
type
  TGaitPreparedKey = packed record
    Indices: array[0..6] of Integer; { pelvis, L/R thigh, calf, foot }
    BindWorld, BindLocal: array[0..6] of TTripoMat4;
    FootNativeInvBind: array[0..1] of TTripoMat4;
    Speed, RunBlend, Slope: Single;
    Running: Byte;
  end;
  TGaitPreparedEntry = record
    Valid: Boolean;
    Hash: QWord;
    Key: TGaitPreparedKey;
    Value: TGaitPrepared;
  end;
  TGaitKeyBytes=array[0..SizeOf(TGaitPreparedKey)-1]of Byte;
  PGaitKeyBytes=^TGaitKeyBytes;
var
  PreparedLock: TRTLCriticalSection;
  PreparedEntries: array[0..GAIT_PREPARED_CACHE_SIZE-1]of TGaitPreparedEntry;
  PreparedNext: Integer;
  PreparedStats: TGaitPreparedCacheStats;
function GaitPreparedCacheStats: TGaitPreparedCacheStats;
begin
  EnterCriticalSection(PreparedLock);
  try Result:=PreparedStats finally LeaveCriticalSection(PreparedLock) end;
end;
procedure ClearGaitPreparedCache;
begin
  EnterCriticalSection(PreparedLock);
  try
    FillChar(PreparedEntries,SizeOf(PreparedEntries),0);
    PreparedNext:=0;PreparedStats:=Default(TGaitPreparedCacheStats);
  finally LeaveCriticalSection(PreparedLock) end;
end;
{$push}{$Q-}{$R-}
function PreparedKeyHash(const Key:TGaitPreparedKey):QWord;
var I:Integer;B:PGaitKeyBytes;
begin
  Result:=QWord($CBF29CE484222325);B:=@Key;
  for I:=0 to SizeOf(Key)-1 do Result:=(Result xor B^[I])*QWord($100000001B3);
end;
{$pop}
function FindPrepared(const Key:TGaitPreparedKey;Hash:QWord;
  out Value:TGaitPrepared):Boolean;
var I:Integer;
begin
  EnterCriticalSection(PreparedLock);
  try
    for I:=0 to High(PreparedEntries)do
      if PreparedEntries[I].Valid and(PreparedEntries[I].Hash=Hash)and
        (CompareByte(PreparedEntries[I].Key,Key,SizeOf(Key))=0)then begin
        Value:=PreparedEntries[I].Value;Inc(PreparedStats.Hits);Exit(True);
      end;
    Inc(PreparedStats.Misses);Result:=False;
  finally LeaveCriticalSection(PreparedLock) end;
end;
procedure StorePrepared(const Key:TGaitPreparedKey;Hash:QWord;
  const Value:TGaitPrepared);
begin
  EnterCriticalSection(PreparedLock);
  try
    PreparedEntries[PreparedNext].Key:=Key;
    PreparedEntries[PreparedNext].Hash:=Hash;
    PreparedEntries[PreparedNext].Value:=Value;
    PreparedEntries[PreparedNext].Valid:=True;
    PreparedNext:=(PreparedNext+1)mod GAIT_PREPARED_CACHE_SIZE;
  finally LeaveCriticalSection(PreparedLock) end;
end;

{ Contact-constrained, dimension-scaled approximation of adult level gait.
  Sagittal patterns and speed dependence informed by Scherpereel et al.:
  https://doi.org/10.1038/s41597-023-02840-6 and Fukuchi et al.:
  https://doi.org/10.1038/s41597-019-0124-4 . These are authored curves,
  not measured mocap or a musculoskeletal dynamics simulation. }
function Blend(A,B,T: Single): Single;
begin Result:=A+(B-A)*EnsureRange(T,0.0,1.0) end;
function Ease(T: Single): Single;
begin T:=EnsureRange(T,0.0,1.0);Result:=T*T*(3-2*T) end;
procedure ClearHangingHand(R:TTripoRig;const Lateral,Forward:TTripoVec3;
  Side,Scale,Allowance:Single;var Elbow,Hand:TTripoVec3);
var Hip:Integer;Local,Shift:TTripoVec3;X,Z,Near,Need,Gap,Soft:Single;
begin
  { A wrist may clear the chest while the fingertips pass through the
    moving hip. Measure from the pelvis, leaving the elbow free to bend.
    Release the constraint smoothly as the arm swings past the garment. }
  if R.ClothingRadiusX<=0 then Exit;
  Hip:=R.JointIndexByName('Pelvis');if Hip<0 then Exit;
  Local:=V3Sub(Hand,R.JointWorldPos(Hip));
  Z:=Abs(V3Dot(Local,Forward)/Scale-0.017);
  Near:=(1-Ease((Z-0.040)/0.268))*(1-Ease((Local.Y/Scale-0.14)/0.22));
  X:=Side*V3Dot(Local,Lateral);
  Need:=R.ClothingRadiusX+Scale*Allowance;
  Gap:=Need-X;Soft:=Max(0,0.026*Scale-Abs(Gap));
  Shift:=V3Scale(Lateral,Side*Near*(Max(0,Gap)+Soft*Soft/(0.104*Scale)));
  Hand:=V3Add(Hand,Shift);Elbow:=V3Add(Elbow,V3Scale(Shift,0.43));
end;

function LooseArmProportion(UpperLength,ForeLength,Scale:Single):Single;inline;
begin
  { Relative reach, normalized to the range of the ambient skeletons.
    Longer arms have a little more elbow flex and a shorter angular arc. }
  Result:=EnsureRange(((UpperLength+ForeLength)/Max(0.1,Scale)-0.586)*28,-1.0,1.0);
end;

procedure GaitHandAngles(const Frame:TGaitFrame;Side:Single;out Angles:TFingerAngles);
var Digit,Segment:Integer;Grip,Curl:Single;
begin
  { Keep the hand being lowered from a gesture continuous with the
    moving wrist. Both paths sample exactly the same locomotion pose. }
  Grip:=0.25+Frame.Run*0.39;
  Curl:=0.94+Side*Frame.Amount*0.113*Sin(2*Pi*Frame.Phase-0.65);
  for Digit:=0 to 4 do for Segment:=0 to 3 do
    Angles[Digit,Segment]:=Blend(GaitClosedHand[Digit,Segment]*Grip,
      GaitLooseHand[Digit,Segment]*Curl,1-Frame.Run);
end;

procedure FitLooseArm(R:TTripoRig;const Shoulder,Lat,Fwd:TTripoVec3;
  Side,Scale,UpperLength,ForeLength,Pace,Margin:Single;var Elbow,Hand:TTripoVec3);
var Local,Shift:TTripoVec3;Pelvis:Integer;Reach,Near,Gap,Soft,Flare:Single;
  function DroppingY(const Origin,J:TTripoVec3;Length:Single):Single;
  begin
    Result:=Origin.Y-Sqrt(Max(0,Sqr(Length)-Sqr(J.X-Origin.X)-Sqr(J.Z-Origin.Z)));
  end;
begin
  { A hanging hand sweeps across the thigh. Ease the clearance over the
    swing, allowing for the skirt in rig units even on short legs. }
  Pelvis:=R.JointIndexByName('Pelvis');
  if (R.ClothingRadiusX>0) and (Pelvis>=0) then begin
    Local:=V3Sub(Hand,R.JointWorldPos(Pelvis));
    Reach:=Abs(V3Dot(Local,Fwd)/Scale-0.017);
    Near:=1-0.34*Ease(Reach/0.29);
    Flare:=Ease((R.ClothingRadiusX-0.203)/0.019);
    Gap:=R.ClothingRadiusX+Scale*(Margin+(0.010+0.010*Pace*Pace)*Flare)
      -Side*V3Dot(Local,Lat);
    Soft:=Max(0,0.026*Scale-Abs(Gap));
    Shift:=V3Scale(Lat,Side*Near*(Max(0,Gap)+Soft*Soft/(0.104*Scale)));
    Elbow:=V3Add(Elbow,V3Scale(Shift,0.49));Hand:=V3Add(Hand,Shift);
  end;
  { Adjust the drop of BOTH segments before solving IK. A lateral push
    on a nearly extended wrist would otherwise erase the elbow bend. }
  Elbow.Y:=DroppingY(Shoulder,Elbow,UpperLength);
  Hand.Y:=DroppingY(Elbow,Hand,ForeLength);
end;

function Hermite(A,B,DA,DB,T: Single): Single;
begin Result:=(2*T*T*T-3*T*T+1)*A+(T*T*T-2*T*T+T)*DA+
  (-2*T*T*T+3*T*T)*B+(T*T*T-T*T)*DB end;

{ Cubic slopes are shared by adjacent keys. A heel rolling onto the
  forefoot should only stop on a plateau or at a reversal. }
function Curve(T:Single;const Times,Values:array of Single;
  FirstSlope:Single=0;LastSlope:Single=0):Single;
var I: Integer;Span:Single;
  function Slope(K:Integer):Single;
  var A,B:Single;
  begin
    if K=0 then Exit(FirstSlope);
    if K=High(Times)then Exit(LastSlope);
    A:=(Values[K]-Values[K-1])/(Times[K]-Times[K-1]);
    B:=(Values[K+1]-Values[K])/(Times[K+1]-Times[K]);
    if A*B<=0 then Exit(0);
    Result:=2*A*B/(A+B);
  end;
begin
  if T<=Times[0] then Exit(Values[0]);
  for I:=1 to High(Times) do if T<=Times[I] then begin
    Span:=Times[I]-Times[I-1];
    Exit(Hermite(Values[I-1],Values[I],Slope(I-1)*Span,Slope(I)*Span,(T-Times[I-1])/Span));
  end;
  Result:=Values[High(Values)];
end;
function GaitFrequency(Speed, Scale: Single; Running: Boolean;
  RunBlend:Single): Single;
var Velocity,TimeScale:Single;
begin
  { Shorten the stride at an easy pace. At the brisk end of the walk
    raise cadence before the trailing leg runs out of reach. }
  TimeScale:=Sqrt(Max(Scale,0.1));
  Velocity:=Speed/TimeScale;
  if RunBlend<0 then RunBlend:=Ord(Running);
  Result:=Blend(EnsureRange(0.565+Velocity*0.275+0.25*Max(0,Velocity-1.38),0.60,1.42),
    EnsureRange(1.20+Velocity*0.055,1.32,1.80),RunBlend);
  Result:=Result/TimeScale;
end;

function AdvanceGaitPhase(Phase,Dt,Speed,Scale,RunBlend:Single):Single;
begin
  { Stride travel is Speed / Frequency. Multiplying this clock by the pose
    amplitude as well makes a planted foot move slower than the actor at
    small speeds. Idle fades through stride length and limb excursion. }
  Result:=Frac(Phase+EnsureRange(Dt,0,0.1)*Sign(Speed)*
    GaitFrequency(Abs(Speed),Scale,Abs(Speed)>2.5,RunBlend));
  if Result<0 then Result:=Result+1;
end;

function GaitSupport(Phase,Duty:Single):Single;
begin
  Phase:=Frac(Phase+2);Duty:=EnsureRange(Duty,0.12,0.75);
  if Phase<Duty then Result:=Sin(Pi*Phase/Duty)*Pi/(4*Duty) else Result:=0;
end;

procedure GaitVerticalMotion(Phase,Duty,Rate:Single;out Height,Velocity,Acceleration:Single);
{ Integrate the SAME two support pulses used by the tissue/muscle solver.
  Their average is one body weight. Periodic position/velocity determine the
  integration constants; unsupported flight has acceleration -g. This also
  stays continuous while duty crosses 0.5 in the walk/run transition. }
var P,D,F,A0,V0:Double;
  function Integral1(X:Double):Double;
  begin
    if X<D then Result:=(1-Cos(Pi*X/D))*0.25 else Result:=0.5;
  end;
  function Integral2(X:Double):Double;
  begin
    if X<D then Result:=X*0.25-D*Sin(Pi*X/D)/(4*Pi)
    else Result:=X*0.5-D*0.25;
  end;
begin
  P:=Frac(Phase*2+4)*0.5;D:=EnsureRange(Duty,0.12,0.75);F:=Max(Rate,0.1);
  A0:=Integral1(0.5);V0:=-(0.75-0.5*D-A0);
  Height:=9.81/Sqr(F)*(V0*P+Integral2(P)+Integral2(P+0.5)-Integral2(0.5)-A0*P-0.5*P*P);
  Velocity:=9.81/F*(V0+Integral1(P)+Integral1(P+0.5)-A0-P);
  Acceleration:=9.81*(GaitSupport(P,D)+GaitSupport(P+0.5,D)-1);
end;

procedure GaitBodyMotion(Phase,Duty,Rate,Scale,Amount,Run:Single;
  const WalkHeight:TGaitHeightCurve;
  out Height,Velocity,Acceleration:Single);
var H,V,A,T,C0,C1,C2,C3,P0,P1,P2,P3,W:Single;I:Integer;
begin
  if Amount<=0 then begin
    Height:=WalkHeight[0];Velocity:=0;Acceleration:=0;Exit;
  end;
  if Run>=1 then begin
    GaitVerticalMotion(Phase,Duty,Rate,Height,Velocity,Acceleration);
    Height:=Height*Amount;Velocity:=Velocity*Amount;Acceleration:=Acceleration*Amount;
    Exit;
  end;
  { A periodic cubic B-spline keeps position, velocity and acceleration
    continuous through the exchange of support. Its control heights come
    from the actual leg/sole geometry, not a fixed crouch-and-bob offset. }
  T:=Frac(Phase+2)*GAIT_HEIGHT_SAMPLES;I:=Floor(T);T:=T-I;
  P0:=WalkHeight[(I+GAIT_HEIGHT_SAMPLES-1)mod GAIT_HEIGHT_SAMPLES];
  P1:=WalkHeight[I mod GAIT_HEIGHT_SAMPLES];
  P2:=WalkHeight[(I+1)mod GAIT_HEIGHT_SAMPLES];
  P3:=WalkHeight[(I+2)mod GAIT_HEIGHT_SAMPLES];
  C0:=(P0+4*P1+P2)/6;C1:=(P2-P0)*0.5;
  C2:=(P0-2*P1+P2)*0.5;C3:=(-P0+3*P1-3*P2+P3)/6;
  W:=GAIT_HEIGHT_SAMPLES*Rate;
  Height:=C0+T*(C1+T*(C2+T*C3));
  Velocity:=(C1+T*(2*C2+T*3*C3))*W;
  Acceleration:=(2*C2+T*6*C3)*W*W;
  if Run<=0 then Exit;
  GaitVerticalMotion(Phase,Duty,Rate,H,V,A);
  Height:=Blend(Height,H*Amount,Run);
  Velocity:=Blend(Velocity,V*Amount,Run);
  Acceleration:=Blend(Acceleration,A*Amount,Run);
end;
function AvatarGaitScale(R: TTripoRig): Single;
var A,B,C:Integer;
begin
  A:=R.JointIndexByName('L_Thigh');B:=R.JointIndexByName('L_Calf');C:=R.JointIndexByName('L_Foot');
  if (A<0) or (B<0) or (C<0) then Exit(1);
  Result:=(V3Len(V3Sub(R.JointBindPos(A),R.JointBindPos(B)))+
    V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(C))))/0.805;
end;
procedure AvatarGaitSole(R:TTripoRig;Foot:Integer;const Forward:TTripoVec3;
  out Heel,Toe:TTripoVec3);
var Native,Rest:TTripoMat4;Origin,P:TTripoVec3;
begin
  { Inseam moves the ankle's bind position but does not stretch its shoe.
    Measure support in the authored shoe frame, then transform its offsets
    into the current rest frame. Never infer sole depth from world Y. }
  Native:=Mat4Inverse(R.NativeInvBind[Foot]);
  Origin:=V3(Native[12],Native[13],Native[14]);
  Rest:=Mat4Mul(R.BindWorld[Foot],R.NativeInvBind[Foot]);
  P:=V3Add(Origin,V3Scale(Forward,-0.078));P.Y:=0.029;
  Heel:=V3Sub(Mat4MulPoint(Rest,P),R.JointBindPos(Foot));
  P:=V3Add(Origin,V3Scale(Forward,0.205));P.Y:=0.029;
  Toe:=V3Sub(Mat4MulPoint(Rest,P),R.JointBindPos(Foot));
end;
procedure SetWorldRotation(R: TTripoRig; J: Integer; const Q: TTripoVec4);
var Parent: Integer; Pre: TTripoVec4;
begin
  if J<0 then Exit;
  Parent:=R.JointParent[J];Pre:=Mat4ToQuat(R.BindLocal[J]);
  if Parent>=0 then Pre:=QuatMul(R.JointWorldRot(Parent),Pre);
  R.SetJointDeltaQuat(J,QuatMul(QuatConj(Pre),Q));R.ComputePoseFrom(J);
end;

type
  TGaitRotation=record Yaw,Roll,Lean:Single end;
  TGaitTrunk=array[TGaitAxialRole]of TGaitRotation;
const
  GaitAxisNames:array[TGaitAxialRole]of string=
    ('','Pelvis','Waist','Spine01','Spine02','NeckTwist01','Head');

function AxisAngles(Yaw,Roll,Lean:Single):TGaitRotation;inline;
begin Result.Yaw:=Yaw;Result.Roll:=Roll;Result.Lean:=Lean end;

function BodyRotation(const Axis:TGaitRotation;const Fwd,Lat:TTripoVec3):TTripoVec4;inline;
begin
  Result:=QuatMul(QuatFromAxisAngle(0,1,0,DegToRad(Axis.Yaw)),
    QuatMul(QuatFromAxisAngle(Fwd.X,Fwd.Y,Fwd.Z,DegToRad(Axis.Roll)),
    QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,DegToRad(Axis.Lean))));
end;

function LateralShift(Cycle,Scale,Move,Run:Single):Single;inline;
begin
  Result:=Blend(0.023,0.012,Run)*Scale*Move*Sin(Cycle-0.18*(1-Run));
end;

function PelvisAngles(Cycle,Pace,RunPace,Move,Run:Single):TGaitRotation;inline;
begin
  Result.Yaw:=-Blend(Blend(3.3,5.2,Pace),Blend(4,7,RunPace),Run)*Move*Cos(Cycle-0.19*(1-Run));
  Result.Roll:=Blend(2.8,Blend(2.5,3.2,RunPace),Run)*Move*Sin(Cycle-0.21*(1-Run));
  Result.Lean:=Blend(3.5*Move,Blend(2,4,RunPace),Run);
end;

function ThoraxYaw(Cycle,Pace,RunPace,Move,Run:Single):Single;inline;
var Lag:Single;
begin
  Lag:=DegToRad(Blend(Blend(110,206,Pace),Blend(65,165,Max(Pace,Run)),Run));
  Result:=-Blend(Blend(2.4,5.65,Pace),Blend(4.5,8,RunPace),Run)*Move*Cos(Cycle-Lag);
end;

function ShoulderTravel(P,RunPace,Move,Run:Single):Single;inline;
begin
  Result:=(1-Run)*1.25-Blend(3.45,Blend(6,10,RunPace),Run)*Move*Cos(2*Pi*P-0.12*Run);
end;

function ShoulderLift(P,Move,Run:Single):Single;inline;
begin
  { The resting shoulder girdle settles as the last stride ends. }
  Result:=Blend(-4.4+1.9*Move,0.6,Run)+Move*Blend(0.97,1.7,Run)*Sin(2*Pi*P-0.3);
end;

{ Pose the same spine in the full solver, axial LOD and read-only head
  projection. In this bind pose the shoulders start behind the hips.
  Recover the balance over the supporting foot through the whole chain.
  Arm swing compensates the chest pitch so the arms still hang freely. }
procedure TrunkAngles(const Setup:TGaitPrepared;Phase:Single;out Trunk:TGaitTrunk);
var Cycle,Move,Run,Yaw,Roll,Lean:Single;Pelvis:TGaitRotation;
begin
  Cycle:=2*Pi*Phase;Move:=Setup.Amount;Run:=Setup.Run;
  Pelvis:=PelvisAngles(Cycle,Setup.Pace,Setup.RunPace,Move,Run);
  Yaw:=ThoraxYaw(Cycle,Setup.Pace,Setup.RunPace,Move,Run);
  Roll:=-Pelvis.Roll*Blend(0.73,0.45,Run);
  { The neutral rig carries both shoulders behind the hips. Support
    the upper trunk at a stop too, fading into the walking inclination. }
  Lean:=(1-Move)*(1-Run)*7.4+Move*Blend(11.15+Setup.Pace*4.25,Blend(3.5,7,Setup.RunPace),Run)+
    Move*Blend(1.16,0.7,Run)*Sin(2*Cycle-0.4);
  Trunk[garRest]:=AxisAngles(0,0,0);
  Trunk[garPelvis]:=Pelvis;
  Trunk[garWaist]:=AxisAngles(Blend(Pelvis.Yaw,Yaw,0.35),Pelvis.Roll*0.35,Lean*0.45);
  Trunk[garSpine01]:=AxisAngles(Blend(Pelvis.Yaw,Yaw,0.72),Roll*0.5,Lean*0.78);
  Trunk[garSpine02]:=AxisAngles(Yaw,Roll,Lean);
  { Let the base of the neck travel with the chest. The head above
    it counters the remaining pitch to keep the gaze near the horizon. }
  Trunk[garNeck]:=AxisAngles(Yaw*0.28,Roll*0.25,Lean*Blend(0.58,0.35,Run));
  { Keep the gaze stable through weight transfer. A small delayed nod
    follows each landing. It is relative to world up, so inclination
    of the chest cannot drive the face into the ground. }
  Trunk[garHead]:=AxisAngles(Yaw*0.08,Roll*(0.05+0.12*(1-Run)),
    Move*(0.6+(1-Run)*(1.21+0.73*Sin(2*Cycle-1.11)+0.16*Sin(Cycle+0.73))));
end;

procedure EvaluateAvatarGait(R: TTripoRig; Phase, Speed: Single; Running: Boolean;
  out Frame: TGaitFrame; RunBlend,GroundSlope:Single;SetupOnly:Boolean;
  out Setup:TGaitPrepared);
const Sides: array[0..1] of string=('L','R');
var Lat,Fwd,Up,Center,A,B,V,Target,Pole: TTripoVec3;
  Upper,Mid,Foot,Toe: array[0..1] of Integer;
  Orient: array[0..1] of TTripoVec4;
  HeelOffset,ToeOffset: array[0..1] of TTripoVec3;
  HeelGround,ToeGround:array[0..1]of TTripoVec3;
  Scale,LegLength,Rate,Duty,Move,Run,Travel,P,U,Pitch,
  L1,L2,Reach,LimitY,MinY,HalfWidth,StartZ,MinKnee,
  Pace,ChestLean,HeelPlane,ToePlane,
  RunPace,RunDuty,SupportBase,FittedBase,Bob,Vel,Acc,SamplePhase,PlantPitch,RunStart: Single;
  I,K,Pass,FitSamples: Integer; Q,ChestQ: TTripoVec4;
  PreparedKey:TGaitPreparedKey;PreparedHash:QWord;
  Prepared:TGaitPrepared;UsePrepared,PreparedHit:Boolean;KeyJoint:Integer;
  RunTarget,RunContact: TTripoVec3;
  RunOrient:TTripoVec4;
  Trunk:TGaitTrunk;Role:TGaitAxialRole;Joint:Integer;
  function ReleaseSlope(IsRunning:Boolean):Single;inline;
  begin
    { Degrees of ankle rotation per unit stance, not per second. }
    if IsRunning then Result:=Min(192.0,Travel/Scale*203)
    else Result:=Min(330.0,Travel/Scale*305.0);
    Result:=Result*Move;
  end;
  function RunningPitch(T:Single):Single;
  begin
    { Neutral mild rear/midfoot landing, rather than copying the particular
      forefoot strike of one elite runner. Push-off grows with speed. }
    Result:=Curve(T,[0,0.18,0.56,1],[-6*Move,0,12*Move,Blend(43,53,RunPace)*Move],0,ReleaseSlope(True));
  end;
  function WalkingPitch(T:Single):Single;
  var Strength:Single;
  begin
    { Heel settles quickly, the sole stays flat through loading, and
      the heel then rises progressively around the planted forefoot. }
    Strength:=Move*Blend(0.17,1.0,Ease((Speed/Scale-0.15)/1.4));
    Result:=Curve(T,[0,0.098,0.173,0.44,0.655,0.742,0.829,1],
      [-21*Strength,-3.85*Strength,0,0,3.25*Strength,5.8*Strength,11.85*Strength,45.1*Strength],
      21*13.0*Strength,ReleaseSlope(False));
  end;
  function WalkingKnee(T:Single):Single;
  begin
    Result:=Blend(3,Curve(T,[0,0.12,0.22,0.35,0.415,0.5],[11,23.0,16,5,5,24.0]),Move*Blend(0.45,1.0,Ease((Speed/Scale-0.2)/1.12)));
  end;
  procedure Plant(Index:Integer;Along,Angle,Clearance:Single;
    out Pos,Contact:TTripoVec3;out Rotation:TTripoVec4;RollAnchor:Boolean=True);
  var Rot:TTripoVec4;H,T,Correction:TTripoVec3;HP,TP:Single;
  begin
    Rot:=QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,DegToRad(Angle)-ArcTan(GroundSlope));
    H:=QuatRotateV3(Rot,HeelOffset[Index]);T:=QuatRotateV3(Rot,ToeOffset[Index]);
    HP:=H.Y-GroundSlope*V3Dot(H,Fwd);TP:=T.Y-GroundSlope*V3Dot(T,Fwd);
    Pos:=V3Add(Center,V3Add(V3Scale(Lat,(1-2*Index)*HalfWidth),V3Scale(Fwd,Along)));
    { Roll about the sole ALREADY aligned with the ground. On a slope,
      switching between unrotated heel/toe pivots changes the ankle's
      horizontal position even with a flat foot; roundoff then chooses a
      different pivot from frame to frame. Both corrections are zero at 0. }
    if Angle<0 then Correction:=V3Sub(HeelGround[Index],H)
    else Correction:=V3Sub(ToeGround[Index],T);
    if RollAnchor then Pos:=V3Add(Pos,V3Scale(Fwd,V3Dot(Correction,Fwd)));
    Pos.Y:=GroundSlope*V3Dot(Pos,Fwd)-Min(HP,TP)+Clearance;
    if Angle<0 then Contact:=V3Add(Pos,H) else Contact:=V3Add(Pos,T);
    Rotation:=QuatMul(Rot,Mat4ToQuat(R.BindWorld[Foot[Index]]));
  end;
  function HipAtPhase(Index:Integer;AtPhase:Single;IncludeHeight:Boolean=True):TTripoVec3;
  var Id:Integer;Rot:TTripoVec4;Origin,H:TTripoVec3;B0,V0,A0,C:Single;
  begin
    Id:=R.JointIndexByName('Pelvis');
    if Id>=0 then Origin:=R.JointBindPos(Id)
    else Origin:=V3Scale(V3Add(R.JointBindPos(Upper[0]),R.JointBindPos(Upper[1])),0.5);
    C:=2*Pi*AtPhase;
    Rot:=BodyRotation(PelvisAngles(C,Pace,RunPace,Move,Run),Fwd,Lat);
    H:=V3Sub(R.JointBindPos(Upper[Index]),Origin);
    Result:=V3Add(Origin,QuatRotateV3(Rot,H));
    Result:=V3Add(Result,V3Scale(Lat,LateralShift(C,Scale,Move,Run)));
    if IncludeHeight then begin
      GaitBodyMotion(AtPhase,Duty,Rate,Scale,Move,Run,Frame.WalkHeight,B0,V0,A0);
      Result.Y:=Result.Y+SupportBase+B0;
    end;
  end;
  function WalkSupportHeight(Index:Integer;AtPhase,Along,Angle,Knee:Single):Single;
  var Pos,Contact,Hip,D:TTripoVec3;Rot:TTripoVec4;LenA,LenB,Reach2:Single;
  begin
    Plant(Index,Along,Angle,0,Pos,Contact,Rot);
    Hip:=HipAtPhase(Index,AtPhase,False);D:=V3Sub(Pos,Hip);D.Y:=0;
    LenA:=V3Len(V3Sub(R.JointBindPos(Mid[Index]),R.JointBindPos(Upper[Index])));
    LenB:=V3Len(V3Sub(R.JointBindPos(Foot[Index]),R.JointBindPos(Mid[Index])));
    Reach2:=Sqr(LenA)+Sqr(LenB)+2*LenA*LenB*Cos(DegToRad(Knee));
    Result:=Pos.Y+Sqrt(Max(0.001,Reach2-V3Dot(D,D)))-Hip.Y;
  end;
  procedure FitWalkDuty;
  var Desired,Low,High,Trial,Fit:Single;Iteration:Integer;
    function RearFootCanStay(Candidate:Single):Boolean;
    var Side:Integer;AtPhase,LeadHeight,RearHeight,Knee:Single;
    begin
      Duty:=Candidate;Travel:=Speed/Sqrt(1+Sqr(GroundSlope))*Duty/Rate;
      Result:=True;
      for Side:=0 to 1 do begin
        AtPhase:=Frac(Duty-0.5+Side*0.5);
        Knee:=WalkingKnee(Duty-0.5);
        { Uphill loading naturally needs more knee flexion. }
        Knee:=Knee+Max(0,GroundSlope)*100*Move;
        LeadHeight:=WalkSupportHeight(Side,AtPhase,StartZ-Travel*(Duty-0.5)/Duty,
          WalkingPitch((Duty-0.5)/Duty),Knee);
        RearHeight:=WalkSupportHeight(1-Side,AtPhase,StartZ-Travel,WalkingPitch(1),3);
        if RearHeight<LeadHeight then Exit(False);
      end;
    end;
  begin
    { At walking onset the nearly coincident feet make the rear reach
      inequality ill-conditioned. Jumping straight from the minimum duty
      to full support rewinds the foot through the first swing. Keep the
      normal contact clock for short steps. The height fit always enforces
      reach, including on slopes. }
    Fit:=Ease((Speed/Scale-0.35)/0.42);
    if (Run>=1)or(Fit<=0)then Exit;
    Desired:=EnsureRange(0.673-Speed/Scale*0.040,0.58,0.68);
    if not RearFootCanStay(Desired)then begin
      { Double support ends before the trailing leg would force the new
        support knee into a crouch. Long legs do not enlarge the shoe,
        so a speed-only duty factor cannot satisfy all body proportions. }
      Low:=0.54;High:=Desired;
      for Iteration:=1 to 10 do begin
        Trial:=(Low+High)*0.5;
        if RearFootCanStay(Trial)then Low:=Trial else High:=Trial;
      end;
      Desired:=Blend(Desired,Low,Fit);
    end;
    Duty:=Blend(Desired,RunDuty,Run);
    Travel:=Speed/Sqrt(1+Sqr(GroundSlope))*Duty/Rate;
  end;
  procedure BuildWalkHeight;
  var N,Side,SupportSide,Iteration:Integer;AtPhase,FootPhase,Knee,H,Ceiling,Delta,ContactPhase:Single;
    Previous:TGaitHeightCurve;
    TakeoffHeight,LandingHeight:array[0..1]of Single;
  begin
    if Run>=1 then Exit;
    if Move<0.001 then begin
      H:=Min(WalkSupportHeight(0,0,0,0,3),WalkSupportHeight(1,0,0,0,3));
      for N:=0 to GAIT_HEIGHT_SAMPLES-1 do Frame.WalkHeight[N]:=H;
      Exit;
    end;
    for Side:=0 to 1 do begin
      ContactPhase:=Frac(Duty-Side*0.5+1);
      TakeoffHeight[Side]:=WalkSupportHeight(Side,ContactPhase,StartZ-Travel,WalkingPitch(1),3);
      ContactPhase:=Frac(1-Side*0.5);
      LandingHeight[Side]:=WalkSupportHeight(Side,ContactPhase,StartZ,WalkingPitch(0),3);
    end;
    for N:=0 to GAIT_HEIGHT_SAMPLES-1 do begin
      AtPhase:=N/GAIT_HEIGHT_SAMPLES;SupportSide:=Ord(AtPhase>=0.5);
      FootPhase:=Frac(AtPhase+SupportSide*0.5);
      Knee:=WalkingKnee(FootPhase);
      H:=WalkSupportHeight(SupportSide,AtPhase,StartZ-Travel*FootPhase/Duty,
        WalkingPitch(FootPhase/Duty),Knee);
      for Side:=0 to 1 do begin
        FootPhase:=Frac(AtPhase+Side*0.5);
        if FootPhase<Duty then begin
          Ceiling:=WalkSupportHeight(Side,AtPhase,StartZ-Travel*FootPhase/Duty,
            WalkingPitch(FootPhase/Duty),3);
          H:=Min(H,Ceiling);
        end else begin
          { Removing a contact constraint must not instantly release a
            higher pelvis position. Relax its height bound gradually, and
            anticipate the upcoming contact in the same way, especially
            on hills. The derivative of the maximum leg reach is not the
            body's velocity and must not drag it down after toe-off. }
          Delta:=FootPhase-Duty;
          Ceiling:=TakeoffHeight[Side]+0.5*9.81*Sqr(Delta/Rate);
          H:=Min(H,Ceiling);
          Delta:=FootPhase-1;
          Ceiling:=LandingHeight[Side]+0.5*9.81*Sqr(Delta/Rate);
          H:=Min(H,Ceiling);
        end;
      end;
      Frame.WalkHeight[N]:=H;
    end;
    { A change of supporting leg should not imprint a corner on the
      pelvis path. Fair the cyclic control polygon, then reapply leg
      reach locally in LowerWalkHeight before accepting the profile. }
    for Iteration:=1 to 2 do begin
      Previous:=Frame.WalkHeight;
      for N:=0 to GAIT_HEIGHT_SAMPLES-1 do
        Frame.WalkHeight[N]:=0.25*(Previous[(N+GAIT_HEIGHT_SAMPLES-1)mod GAIT_HEIGHT_SAMPLES]+
          2*Previous[N]+Previous[(N+1)mod GAIT_HEIGHT_SAMPLES]);
    end;
  end;
  procedure FairReachLimits;
  var Previous:TGaitHeightCurve;N,Iteration:Integer;
  begin
    { A local reach limit must also slow the approach to it. Only lower
      the neighbouring control points: the cubic basis is nonnegative,
      so no stance that already fits can be lifted past the limit. }
    for Iteration:=1 to 5 do begin
      Previous:=Frame.WalkHeight;
      for N:=0 to GAIT_HEIGHT_SAMPLES-1 do
        Frame.WalkHeight[N]:=Min(Previous[N],0.25*(
          Previous[(N+GAIT_HEIGHT_SAMPLES-1)mod GAIT_HEIGHT_SAMPLES]+
          2*Previous[N]+Previous[(N+1)mod GAIT_HEIGHT_SAMPLES]));
    end;
  end;
  procedure LowerWalkHeight(AtPhase,Delta:Single);
  var T,Sum:Single;Weights:array[0..3]of Single;N,Index:Integer;
  begin
    { Correct a local reach overshoot locally. Lowering the whole cycle
      for one extreme contact is what leaves every support knee bent. }
    if (Delta>=0)or(Run>=1)then Exit;
    T:=Frac(AtPhase+2)*GAIT_HEIGHT_SAMPLES;Index:=Floor(T);T:=T-Index;
    Weights[0]:=Sqr(1-T)*(1-T)/6;
    Weights[1]:=(3*T*T*T-6*T*T+4)/6;
    Weights[2]:=(-3*T*T*T+3*T*T+3*T+1)/6;
    Weights[3]:=T*T*T/6;
    Sum:=0;for N:=0 to 3 do Sum:=Sum+Sqr(Weights[N]);
    for N:=0 to 3 do
      Frame.WalkHeight[(Index+N+GAIT_HEIGHT_SAMPLES-1)mod GAIT_HEIGHT_SAMPLES]:=
        Frame.WalkHeight[(Index+N+GAIT_HEIGHT_SAMPLES-1)mod GAIT_HEIGHT_SAMPLES]+Delta*Weights[N]/Sum;
  end;
  procedure FootPath(Index:Integer;FootPhase:Single;IsRunning:Boolean;
    out Pos,Contact:TTripoVec3;out Rotation:TTripoVec4;out Angle:Single);
  const WalkKnots:array[0..4]of Single=(0,0.268,0.475,0.744,1);
        RunKnots:array[0..4]of Single=(0,0.305,0.56,0.82,1);
  var Knots:array[0..4]of Single;Points:array[0..4]of TTripoVec3;Tangents:array[0..4]of TTripoVec3;
    N,Segment:Integer;StepPace,T,Span,Theta,Knee,UpperLen,LowerLen,AtPhase,StartAlong,Takeoff,Landing:Single;
    Hip,Rel,Unused,PivotOffset:TTripoVec3;UnusedRot:TTripoVec4;
    Release,HeelRate,Tension:Single;
  begin
    if Move<0.001 then begin
      Angle:=0;Plant(Index,0,0,0,Pos,Contact,Rotation);Exit;
    end;
    if IsRunning then StartAlong:=RunStart else StartAlong:=StartZ;
    if FootPhase<Duty then begin
      if IsRunning then Angle:=RunningPitch(FootPhase/Duty)
      else Angle:=WalkingPitch(FootPhase/Duty);
      Plant(Index,StartAlong-Travel*FootPhase/Duty,Angle,0,Pos,Contact,Rotation);Exit;
    end;
    if IsRunning then begin
      Knots:=RunKnots;Tension:=0.70;StepPace:=0;HeelRate:=0;
      Takeoff:=RunningPitch(1);Landing:=RunningPitch(0);
    end else begin
      Knots:=WalkKnots;Tension:=1.145;
      StepPace:=Ease((Speed/Scale-0.15)/1.53);
      Takeoff:=WalkingPitch(1);Landing:=WalkingPitch(0);
      HeelRate:=-Landing*13.0*(1-Duty)/Duty;
    end;
    T:=(FootPhase-Duty)/(1-Duty);
    Plant(Index,StartAlong-Travel,Takeoff,0,Points[0],Unused,UnusedRot);
    Plant(Index,StartAlong,Landing,0,Points[4],Unused,UnusedRot);
    UpperLen:=V3Len(V3Sub(R.JointBindPos(Upper[Index]),R.JointBindPos(Mid[Index])));
    LowerLen:=V3Len(V3Sub(R.JointBindPos(Mid[Index]),R.JointBindPos(Foot[Index])));
    for N:=1 to 3 do begin
      if IsRunning then begin
        case N of
          1:begin Theta:=Blend(-10,-3,RunPace);Knee:=Blend(103,132,RunPace) end;
          2:begin Theta:=Blend(29,47,RunPace);Knee:=Blend(88,108,RunPace) end;
          else begin Theta:=Blend(30,45,RunPace);Knee:=Blend(38,56,RunPace) end;
        end;
      end else begin
        { Fold during early swing, then extend for the next heel contact.
          A fixed clearance above the ground makes a trailing leg stretch
          when the supporting hip rises, delaying recovery unnaturally. }
        case N of
          1:begin Theta:=Blend(6,7.8,StepPace)*Move;Knee:=Blend(37,63.6,StepPace)*Move end;
          2:begin Theta:=Blend(13,24.0,StepPace)*Move;Knee:=Blend(29,56.8,StepPace)*Move end;
          else begin Theta:=Blend(15,30.0,StepPace)*Move;Knee:=Blend(4,23.0,StepPace)*Move end;
        end;
      end;
      AtPhase:=Frac(Duty+Knots[N]*(1-Duty)-Index*0.5+1);
      Hip:=HipAtPhase(Index,AtPhase);
      { The ankle line at rest can be several centimetres ahead of the
        hip. Fade that difference with the knee excursion at walking
        onset. Leave the support path and the stride speed untouched. }
      if Move<1 then Hip:=V3Add(Hip,V3Scale(Fwd,(1-Move)*V3Dot(V3Sub(Center,Hip),Fwd)));
      { Knee recovery and thigh swing set the ankle path. A free leg cannot
        push the pelvis down to satisfy an arbitrary low foot trajectory. }
      Rel:=V3Scale(Fwd,UpperLen*Sin(DegToRad(Theta))+LowerLen*Sin(DegToRad(Theta-Knee)));
      Rel.Y:=-UpperLen*Cos(DegToRad(Theta))-LowerLen*Cos(DegToRad(Theta-Knee));
      Points[N]:=V3Add(Hip,Rel);
      Points[N].Y:=Points[N].Y+GroundSlope*V3Dot(Points[N],Fwd);
      Points[N]:=V3Add(Points[N],V3Scale(Lat,
        V3Dot(Center,Lat)+(1-2*Index)*HalfWidth-V3Dot(Points[N],Lat)));
    end;
    Tangents[0]:=V3Scale(Fwd,-Travel*(1-Duty)/Duty);
    Tangents[0].Y:=GroundSlope*V3Dot(Tangents[0],Fwd);Tangents[4]:=Tangents[0];
    { At toe-off the heel is still rising. Carry the velocity of the ankle
      around the loaded forefoot into the first unsupported interval. }
    Release:=ReleaseSlope(IsRunning)*(1-Duty)/Duty;
    PivotOffset:=QuatRotateV3(QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,
      DegToRad(Takeoff)-ArcTan(GroundSlope)),ToeOffset[Index]);
    Tangents[0]:=V3Sub(Tangents[0],V3Scale(V3Cross(Lat,PivotOffset),DegToRad(Release)));
    if not IsRunning then begin
      PivotOffset:=QuatRotateV3(QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,
        DegToRad(Landing)-ArcTan(GroundSlope)),HeelOffset[Index]);
      Tangents[4]:=V3Sub(Tangents[4],V3Scale(V3Cross(Lat,PivotOffset),DegToRad(HeelRate)));
    end;
    for N:=1 to 3 do Tangents[N]:=V3Scale(V3Sub(Points[N+1],Points[N-1]),
      Tension/(Knots[N+1]-Knots[N-1]));
    Segment:=0;while(Segment<3)and(T>Knots[Segment+1])do Inc(Segment);
    Span:=Knots[Segment+1]-Knots[Segment];T:=(T-Knots[Segment])/Span;
    Pos:=V3(Hermite(Points[Segment].X,Points[Segment+1].X,Tangents[Segment].X*Span,Tangents[Segment+1].X*Span,T),
      Hermite(Points[Segment].Y,Points[Segment+1].Y,Tangents[Segment].Y*Span,Tangents[Segment+1].Y*Span,T),
      Hermite(Points[Segment].Z,Points[Segment+1].Z,Tangents[Segment].Z*Span,Tangents[Segment+1].Z*Span,T));
    { The foot continues the toe roll while the heel rises behind the
      knee. Let the sole turn with the recovering shin, then unwind as
      it comes forwards. Both ends match the support pitch and rate. }
    if IsRunning then
      Angle:=Curve((FootPhase-Duty)/(1-Duty),[0,0.316,0.70,1],
        [Takeoff,Blend(99,119,RunPace)*Move,26*Move,Landing],Release)
    else
      Angle:=Curve((FootPhase-Duty)/(1-Duty),[0,0.126,0.277,0.534,0.865,1],
        [Takeoff,Takeoff*1.24,(7+38.2*StepPace)*Move,(1+2*StepPace)*Move,Landing*1.5,Landing],Release,HeelRate);
    { Pos already includes the ankle's rocker displacement. Applying it
      again while measuring clearance lifts the swing foot on a slope. }
    Plant(Index,V3Dot(V3Sub(Pos,Center),Fwd),Angle,0,Unused,Contact,Rotation,False);
    { Sole clearance is a unilateral constraint, also on sloping ground. }
    Pos.Y:=Max(Pos.Y,Unused.Y);
    Contact:=V3Add(Contact,V3Sub(Pos,Unused));
  end;
  procedure ConstrainSwing(Index:Integer);
  var Hip,D,N,T,Before,H,Tip:TTripoVec3;Rot:TTripoVec4;
    LenA,LenB,NearReach,FarReach,Distance,Plane,NormalLength,HeightLimit,Along:Single;
    Swing,Arch,Recovery,Softness,Guard,Delta:Single;
  begin
    if Frame.Feet[Index].Stance then Exit;
    Hip:=V3Add(R.JointWorldPos(Upper[Index]),Frame.Offset);
    Before:=Frame.Feet[Index].Ankle;D:=V3Sub(Before,Hip);
    LenA:=V3Len(V3Sub(R.JointBindPos(Mid[Index]),R.JointBindPos(Upper[Index])));
    LenB:=V3Len(V3Sub(R.JointBindPos(Foot[Index]),R.JointBindPos(Mid[Index])));
    { At near extension small errors in ankle distance create a large
      change in knee angle. Guide the unloaded leg along a rounded reach
      limit and leave room for heel clearance before the next contact. }
    Swing:=EnsureRange((Frame.Feet[Index].Phase-Duty)/(1-Duty),0,1);
    Arch:=4*Swing*(1-Swing);
    Recovery:=Ease(Swing/0.30)*(1-Ease((Swing-0.30)/0.67));
    Guard:=Blend(2+Move*(4+4*Arch+Blend(12,34,Pace)*Recovery),
      10+9*Arch+68*Recovery,Run);
    FarReach:=Sqrt(Sqr(LenA)+Sqr(LenB)+2*LenA*LenB*Cos(DegToRad(Guard)));
    NearReach:=Sqrt(Sqr(LenA)+Sqr(LenB)+2*LenA*LenB*Cos(DegToRad(142)));
    Distance:=V3Len(D);
    Softness:=Scale*(Blend(0.0073,0.032,Run)*Arch+Blend(0.0005*Move,0.014,Run));
    Delta:=Max(0,Softness-Abs(Distance-FarReach));
    Delta:=Min(Distance,FarReach)-0.25*Delta*Delta/Max(Softness,1e-6);
    if Distance>0.00001 then D:=V3Scale(D,Max(NearReach,Delta)/Distance);
    Rot:=QuatMul(Orient[Index],QuatConj(Mat4ToQuat(R.BindWorld[Foot[Index]])));
    H:=QuatRotateV3(Rot,HeelOffset[Index]);Tip:=QuatRotateV3(Rot,ToeOffset[Index]);
    HeightLimit:=-Min(H.Y-GroundSlope*V3Dot(H,Fwd),Tip.Y-GroundSlope*V3Dot(Tip,Fwd));
    N:=V3Add(V3Scale(Fwd,-GroundSlope),Up);NormalLength:=V3Len(N);N:=V3Scale(N,1/NormalLength);
    Plane:=(HeightLimit-Hip.Y+GroundSlope*V3Dot(Hip,Fwd))/NormalLength+
      Scale*Move*Blend(0.0045+0.0076*Pace,0.021,Run)*Sqr(Arch);
    Along:=V3Dot(D,N);
    Softness:=0.015*Scale*Arch;
    Delta:=Max(0,Softness-Abs(Along-Plane));
    if (Along<Plane)or(Delta>0)then begin
      Plane:=Max(Along,Plane)+0.25*Delta*Delta/Max(Softness,1e-6);
      T:=V3Sub(D,V3Scale(N,Along));Distance:=V3Len(T);
      if Distance>0.00001 then T:=V3Scale(T,Min(1,Sqrt(Max(0,Sqr(FarReach)-Sqr(Plane)))/Distance));
      D:=V3Add(T,V3Scale(N,Plane));
    end;
    Frame.Feet[Index].Ankle:=V3Add(Hip,D);
    Frame.Feet[Index].SwingCorrection:=V3Len(V3Sub(Frame.Feet[Index].Ankle,Before));
    Frame.Feet[Index].SoleY:=Max(0,Frame.Feet[Index].Ankle.Y-
      GroundSlope*V3Dot(Frame.Feet[Index].Ankle,Fwd)-HeightLimit);
    Frame.Feet[Index].Contact:=V3Add(Frame.Feet[Index].Contact,V3Sub(Frame.Feet[Index].Ankle,Before));
  end;
  procedure RelaxHands;
  var Angles:TFingerAngles;Side:Integer;
  begin
    if R.JointIndexByName('L_IndexMetacarpal')<0 then Exit;
    for Side:=0 to 1 do begin
      GaitHandAngles(Frame,1-2*Side,Angles);
      R.PoseHandAngles(Sides[Side]+'_',Angles);
    end;
  end;
  procedure Arm(Index: Integer);
  var Clavicle,Shoulder,Elbow,Hand,IndexFinger,Little,Middle: Integer;
    Swing,Flex,ArmSide,Angle,LA,LB,Elevation,Walk,Arc,Carry,Outward,ReachBias,Clearance: Single;
    S,E,H,D1,D2,Axis,Palm,Want,BindAxis,ArmFwd,ArmLat,ArmUp,RawE,RawH:TTripoVec3;
    HQ,CQ:TTripoVec4;
    procedure ClearGarment(var Point:TTripoVec3;LimbRadius:Single);
    var Origin,Local:TTripoVec3;Z,X,Need,RZ,Feather,Soft:Single;
    begin
      if R.ClothingRadiusX<=0 then Exit;
      Origin:=R.JointWorldPos(R.JointIndexByName('Spine01'));
      Local:=V3Sub(Point,Origin);Z:=V3Dot(Local,ArmFwd)-0.025*Scale;
      RZ:=(R.ClothingRadiusZ+LimbRadius)*Scale;
      { Bound the torso ellipse by its central parabola. The elliptical
        section itself has an infinite slope as the hand comes around
        the front of the garment. Feather the onset of contact as well. }
      Need:=(R.ClothingRadiusX+LimbRadius)*Scale*(1-0.5*Sqr(Z/RZ));
      X:=V3Dot(Local,ArmLat)*ArmSide;
      Feather:=0.061*Scale;
      Soft:=Max(0,Feather-Abs(Need-X));
      Point:=V3Add(Point,V3Scale(ArmLat,ArmSide*(Max(0,Need-X)+Soft*Soft/(4*Feather))));
    end;
  begin
    Shoulder:=R.JointIndexByName(Sides[Index]+'_Upperarm');
    Elbow:=R.JointIndexByName(Sides[Index]+'_Forearm');
    Hand:=R.JointIndexByName(Sides[Index]+'_Hand');
    if (Shoulder<0) or (Elbow<0) or (Hand<0) then Exit;
    ArmSide:=1-2*Index;P:=Frac(Phase+Index*0.5);
    { Keep the elbow behind the hand, with the forearm catching up
      after the shoulder reverses. Carrying the upper arm back balances
      the extra flexion so the wrist still passes the side seam. }
    LA:=V3Len(V3Sub(R.JointBindPos(Elbow),R.JointBindPos(Shoulder)));
    LB:=V3Len(V3Sub(R.JointBindPos(Hand),R.JointBindPos(Elbow)));
    ReachBias:=LooseArmProportion(LA,LB,Scale);
    Arc:=2*Pi*P;
    Carry:=19.2+ArmSide*0.92+1.85*ReachBias+Move*(2.6+1.25*Pace-
      (4.9+3.6*Pace)*Cos(Arc-0.54)+(1.17+1.3*Pace)*Cos(2*Arc-0.82));
    Swing:=Blend(ChestLean-5.8-0.71*ReachBias+
      Move*(-0.37-Cos(Arc-0.14-0.10*Cos(Arc))*Blend(6.6,14.4,Pace)*(1-0.054*ReachBias)),
      -Cos(Arc)*Blend(25,39,RunPace)*Move,Run);
    Flex:=Blend(Carry,Blend(78,88,RunPace)+Blend(9,15,RunPace)*Sin(Arc-0.2),Run);
    Outward:=0.148+Move*(0.022*Sin(Arc-0.67)+0.01*Cos(2*Arc-0.5));
    { The shoulder girdle follows the same swing as the arm. Its excursion
      is relative to the thorax, not a second world-space arm controller. }
    Frame.ShoulderProtraction[Index]:=ShoulderTravel(P,RunPace,Move,Run);
    Elevation:=ShoulderLift(P,Move,Run);
    Clavicle:=R.JointIndexByName(Sides[Index]+'_Clavicle');
    if Clavicle>=0 then begin
      CQ:=QuatMul(QuatFromAxisAngle(Up.X,Up.Y,Up.Z,
        DegToRad(-ArmSide*Frame.ShoulderProtraction[Index])),
        QuatFromAxisAngle(Fwd.X,Fwd.Y,Fwd.Z,DegToRad(ArmSide*Elevation)));
      SetWorldRotation(R,Clavicle,QuatMul(ChestQ,QuatMul(CQ,Mat4ToQuat(R.BindWorld[Clavicle]))));
    end;
    ArmFwd:=QuatRotateV3(ChestQ,Fwd);ArmLat:=QuatRotateV3(ChestQ,Lat);
    ArmUp:=QuatRotateV3(ChestQ,Up);
    { Carry the elbow outside the rib cage while the wrist returns
      towards the hip. The clearance at the wrist alone cannot keep the
      upper arm out of the side panel during the backward swing. }
    D1:=V3Norm(V3Add(V3Add(V3Scale(ArmFwd,Sin(DegToRad(Swing))),
      V3Scale(ArmUp,-Cos(DegToRad(Swing)))),V3Scale(ArmLat,ArmSide*Blend(Outward,0.17,Run))));
    D2:=V3Norm(V3Add(V3Add(V3Scale(ArmFwd,Sin(DegToRad(Swing+Flex))),
      V3Scale(ArmUp,-Cos(DegToRad(Swing+Flex)))),
      V3Scale(ArmLat,ArmSide*Blend(-0.027,-0.18*Max(0,Sin(DegToRad(Swing+Flex))),Run))));
    S:=R.JointWorldPos(Shoulder);E:=V3Add(S,V3Scale(D1,LA));H:=V3Add(E,V3Scale(D2,LB));
    if R.ClothingRadiusX>0 then begin
      Walk:=1-Run;RawE:=E;RawH:=H;Clearance:=0;
      if Walk<1 then begin
        { During the transition the fingers are still low as the forearm
          turns in. Leave room for the moving hem until the wrist rises. }
        Clearance:=4*Run*Walk*(0.012+0.017*Ease((R.ClothingRadiusX-0.203)/0.019));
        ClearGarment(E,0.052);ClearGarment(H,Blend(0.055,0.070,Run));
        ClearHangingHand(R,Lat,Fwd,ArmSide,Scale,
          0.038+0.006*Ease((R.ClothingRadiusX-0.203)/0.019)+Clearance,E,H);
      end;
      if Walk>0 then begin
        FitLooseArm(R,S,Lat,Fwd,ArmSide,Scale,LA,LB,Pace,0.043+Clearance,RawE,RawH);
        E:=V3Add(E,V3Scale(V3Sub(RawE,E),Walk));
        H:=V3Add(H,V3Scale(V3Sub(RawH,H),Walk));
      end;
    end;
    R.SolveTwoBone(Shoulder,Elbow,Hand,H,V3Sub(E,S),False);
    Axis:=V3Norm(V3Sub(R.JointWorldPos(Hand),R.JointWorldPos(Elbow)));
    BindAxis:=V3Norm(V3Sub(R.JointBindPos(Hand),R.JointBindPos(Elbow)));
    HQ:=QuatMul(QuatFromTo(BindAxis,Axis),Mat4ToQuat(R.BindWorld[Hand]));
    IndexFinger:=R.JointIndexByName(Sides[Index]+'_Index1');
    Little:=R.JointIndexByName(Sides[Index]+'_Little1');
    Middle:=R.JointIndexByName(Sides[Index]+'_Middle1');
    if (IndexFinger>=0) and (Little>=0) and (Middle>=0) then begin
      Palm:=V3Norm(V3Cross(V3Sub(R.JointBindPos(IndexFinger),R.JointBindPos(Little)),
        V3Sub(R.JointBindPos(Middle),R.JointBindPos(Hand))));
      Palm:=V3Scale(Palm,ArmSide);
      Palm:=QuatRotateV3(QuatMul(HQ,QuatConj(Mat4ToQuat(R.BindWorld[Hand]))),Palm);
      Palm:=V3Norm(V3Sub(Palm,V3Scale(Axis,V3Dot(Palm,Axis))));
      { Index-to-little crossed with wrist-to-middle describes the BACK of
        the hand in this rig. Point it outwards: palms face the thighs and
        thumbs point forwards, rather than adding 180 degrees of pronation. }
      Want:=V3Add(V3Scale(ArmLat,ArmSide),V3Scale(ArmFwd,
        (1-Run)*(0.37+Move*0.201*Cos(Arc-0.98))));
      Want:=V3Norm(V3Sub(Want,V3Scale(Axis,V3Dot(Want,Axis))));
      Angle:=ArcTan2(V3Dot(Axis,V3Cross(Palm,Want)),V3Dot(Palm,Want));
      HQ:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Angle),HQ);
    end;
    { The palm trails the distal forearm at each reversal. }
    if Run<1 then begin
      Angle:=DegToRad((1-Run)*(12.0+Move*(6.7*Sin(Arc-0.58)-2.65)));
      HQ:=QuatMul(QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,Angle),HQ);
      { A small extension at the wrist leaves room for the curled fingers. }
      Angle:=DegToRad(ArmSide*(1-Run)*(2.6+Move*1.68*Sin(Arc-0.77)));
      HQ:=QuatMul(QuatFromAxisAngle(Fwd.X,Fwd.Y,Fwd.Z,Angle),HQ);
    end;
    SetWorldRotation(R,Hand,HQ);
    R.DistributeForearmTwist(Sides[Index]+'_');
  end;
begin
  Setup:=Default(TGaitPrepared);
  Frame:=Default(TGaitFrame);if not SetupOnly then begin R.ResetPose;R.ComputePose end;
  GroundSlope:=EnsureRange(GroundSlope,-1,1);
  for I:=0 to 1 do begin
    Upper[I]:=R.JointIndexByName(Sides[I]+'_Thigh');Mid[I]:=R.JointIndexByName(Sides[I]+'_Calf');
    Foot[I]:=R.JointIndexByName(Sides[I]+'_Foot');Toe[I]:=R.JointIndexByName(Sides[I]+'_ToeBase');
    if (Upper[I]<0) or (Mid[I]<0) or (Foot[I]<0) then Exit;
  end;
  Lat:=V3Sub(R.JointBindPos(Upper[0]),R.JointBindPos(Upper[1]));Lat.Y:=0;Lat:=V3Norm(Lat);
  Up:=V3(0,1,0);Fwd:=V3Norm(V3Cross(Lat,Up));
  Frame.Forward:=Fwd;Frame.Lateral:=Lat;
  LegLength:=V3Len(V3Sub(R.JointBindPos(Upper[0]),R.JointBindPos(Mid[0])))+
    V3Len(V3Sub(R.JointBindPos(Mid[0]),R.JointBindPos(Foot[0])));
  Scale:=LegLength/0.805;Speed:=Max(0,Speed);Move:=Ease(Speed/(0.45*Scale));
  if RunBlend<0 then RunBlend:=Ord(Running);
  Run:=EnsureRange(RunBlend,0,1)*Move;Phase:=Frac(Phase);
  Frame.Phase:=Phase;Frame.Amount:=Move;Frame.Run:=Run;Frame.Scale:=Scale;
  Rate:=GaitFrequency(Speed,Scale,Running,RunBlend);
  RunPace:=Ease((Speed/Sqrt(Scale)-2.0)/5.5);
  Pace:=Ease((Speed/Scale-0.4)/1.7);
  { Shorter support at higher speed. Bound the sweep by the actual leg
    length instead of letting an unreachable trailing foot drag the body. }
  RunDuty:=Min(EnsureRange(0.43-Speed/Sqrt(Scale)*0.018,0.20,0.44),
    LegLength*Rate/Max(Speed,0.1));
  { Leave a little extension in reserve for the last part of push-off. }
  RunDuty:=EnsureRange(RunDuty*0.94,0.12,0.46);
  Duty:=Blend(EnsureRange(0.673-Speed/Scale*0.040,0.58,0.68),RunDuty,Run);
  if Speed>0 then Frame.Cadence:=120*Rate;
  Frame.StepLength:=Speed/(2*Rate);
  { Host speed is measured along the ground, while the rig's forward axis
    is horizontal. Match the host's displacement also on hills. }
  Travel:=Speed/Sqrt(1+Sqr(GroundSlope))*Duty/Rate;
  HalfWidth:=Scale*Blend(0.075,0.055,Run);
  Center:=V3Scale(V3Add(R.JointBindPos(Foot[0]),R.JointBindPos(Foot[1])),0.5);
  for I:=0 to 1 do begin
    AvatarGaitSole(R,Foot[I],Fwd,HeelOffset[I],ToeOffset[I]);
    Q:=QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,-ArcTan(GroundSlope));
    HeelGround[I]:=QuatRotateV3(Q,HeelOffset[I]);ToeGround[I]:=QuatRotateV3(Q,ToeOffset[I]);
  end;
  UsePrepared:=GaitPreparedCacheEnabled;PreparedHit:=False;
  if UsePrepared then begin
    PreparedKey:=Default(TGaitPreparedKey);
    PreparedKey.Indices[0]:=R.JointIndexByName('Pelvis');
    for I:=0 to 1 do begin
      PreparedKey.Indices[1+I*3]:=Upper[I];
      PreparedKey.Indices[2+I*3]:=Mid[I];
      PreparedKey.Indices[3+I*3]:=Foot[I];
      PreparedKey.FootNativeInvBind[I]:=R.NativeInvBind[Foot[I]];
    end;
    for I:=0 to 6 do begin
      KeyJoint:=PreparedKey.Indices[I];
      if KeyJoint>=0 then begin
        PreparedKey.BindWorld[I]:=R.BindWorld[KeyJoint];
        PreparedKey.BindLocal[I]:=R.BindLocal[KeyJoint];
      end;
    end;
    PreparedKey.Speed:=Speed;PreparedKey.RunBlend:=RunBlend;
    PreparedKey.Slope:=GroundSlope;PreparedKey.Running:=Ord(Running);
    PreparedHash:=PreparedKeyHash(PreparedKey);
    PreparedHit:=FindPrepared(PreparedKey,PreparedHash,Prepared);
  end else Inc(PreparedStats.Bypasses);
  if PreparedHit then begin
    Duty:=Prepared.Duty;Travel:=Prepared.Travel;RunStart:=Prepared.RunStart;StartZ:=Prepared.StartZ;
    SupportBase:=Prepared.SupportBase;Frame.WalkHeight:=Prepared.WalkHeight;
    Frame.Duty:=Duty;
  end else begin
  { Place the landing foot half a step in front of the hip. The rest
    ankle can sit farther back in a different rig. Using it as origin
    shortens one reach and locks the other knee during double support. }
  A:=V3Scale(V3Add(R.JointBindPos(Upper[0]),R.JointBindPos(Upper[1])),0.5);
  StartZ:=Travel/(4*Duty)+(V3Dot(V3Sub(A,Center),Fwd)+(0.023-0.024*Pace)*Scale)*Move;
  FitWalkDuty;Frame.Duty:=Duty;RunStart:=Travel*0.34;
  { Parametric limb fitting can move the rest ankle below the authored
    ground. Support must be allowed to RAISE the body as well as lower it;
    clamping to a negative rest offset leaves taller riders crouched even
    at zero speed. Accumulate independently, keeping predicted hips at a
    zero reference height throughout the fit. }
  SupportBase:=0;FittedBase:=MaxSingle;
  BuildWalkHeight;
  FitSamples:=16;if Run<1 then FitSamples:=64;
  for Pass:=Ord(Run>=1) to 1 do for I:=0 to 1 do begin
    if (Pass=1)and(I=0)and(Run<1) then FairReachLimits;
    L1:=V3Len(V3Sub(R.JointBindPos(Mid[I]),R.JointBindPos(Upper[I])));
    L2:=V3Len(V3Sub(R.JointBindPos(Foot[I]),R.JointBindPos(Mid[I])));
    { First correct walking reach locally, then fit the residual clearance
      and running height over the cycle. Sample more densely than the
      control points; this requires no posing, raycast or mesh work. }
    for K:=0 to FitSamples do begin
      U:=K/FitSamples;SamplePhase:=Frac(U*Duty-I*0.5+1);
      MinKnee:=Blend(3+Move*(2.8+6*Pace*Ease((U-0.72)/0.28)),15+10*U,Run);
      Reach:=Sqrt(Sqr(L1)+Sqr(L2)+2*L1*L2*Cos(DegToRad(MinKnee)));
      PlantPitch:=Blend(WalkingPitch(U),RunningPitch(U),Run);
      Plant(I,Blend(StartZ,RunStart,Run)-Travel*U,PlantPitch,0,Target,V,Q);
      A:=HipAtPhase(I,SamplePhase);
      V:=V3Sub(Target,A);V.Y:=0;
      LimitY:=Target.Y+Sqrt(Max(0.001,Sqr(Reach)-V3Dot(V,V)))-A.Y;
      LimitY:=LimitY-Blend(0.00055,0.004,Run)*Scale*Move;
      if Pass=0 then LowerWalkHeight(SamplePhase,LimitY)
      else FittedBase:=Min(FittedBase,LimitY);
    end;
  end;
  SupportBase:=FittedBase;
  end;
  Setup.Duty:=Duty;Setup.Travel:=Travel;Setup.RunStart:=RunStart;
  Setup.RunDuty:=RunDuty;Setup.StartZ:=StartZ;Setup.HalfWidth:=HalfWidth;
  Setup.SupportBase:=SupportBase;Setup.WalkHeight:=Frame.WalkHeight;
  Setup.Speed:=Speed;Setup.RunBlend:=RunBlend;Setup.GroundSlope:=GroundSlope;
  Setup.Scale:=Scale;Setup.Rate:=Rate;Setup.Amount:=Move;Setup.Run:=Run;
  Setup.Pace:=Pace;Setup.RunPace:=RunPace;Setup.Forward:=Fwd;Setup.Lateral:=Lat;
  if UsePrepared and not PreparedHit then StorePrepared(PreparedKey,PreparedHash,Setup);
  if SetupOnly then Exit;
  GaitBodyMotion(Phase,Duty,Rate,Scale,Move,Run,Frame.WalkHeight,Bob,Vel,Acc);
  Frame.VerticalVelocity:=Vel;Frame.VerticalAcceleration:=Acc;
  Frame.Offset:=V3Scale(Lat,LateralShift(2*Pi*Phase,Scale,Move,Run));
  Frame.Offset.Y:=SupportBase+Bob;
  for I:=0 to 1 do begin
    P:=Frac(Phase+0.5*I);
    Frame.Feet[I].Phase:=P;Frame.Feet[I].Stance:=(P<Duty) or (Move<0.001);
    if Run>=1 then FootPath(I,P,True,Target,V,Orient[I],Pitch)
    else FootPath(I,P,False,Target,V,Orient[I],Pitch);
    if (Run>0)and(Run<1)then begin
      FootPath(I,P,True,RunTarget,RunContact,RunOrient,PlantPitch);
      Target:=V3Add(V3Scale(Target,1-Run),V3Scale(RunTarget,Run));
      Pitch:=Blend(Pitch,PlantPitch,Run);
    end;
    Q:=QuatFromAxisAngle(Lat.X,Lat.Y,Lat.Z,DegToRad(Pitch)-ArcTan(GroundSlope));
    A:=QuatRotateV3(Q,HeelOffset[I]);B:=QuatRotateV3(Q,ToeOffset[I]);
    HeelPlane:=A.Y-GroundSlope*V3Dot(A,Fwd);
    ToePlane:=B.Y-GroundSlope*V3Dot(B,Fwd);
    MinY:=Min(HeelPlane,ToePlane);
    LimitY:=GroundSlope*V3Dot(Target,Fwd)-MinY;
    if Frame.Feet[I].Stance then Target.Y:=LimitY else Target.Y:=Max(Target.Y,LimitY);
    Frame.Feet[I].Ankle:=Target;
    if Pitch<0 then Frame.Feet[I].Contact:=V3Add(Target,A)
    else Frame.Feet[I].Contact:=V3Add(Target,B);
    Frame.Feet[I].Pitch:=Pitch;Frame.Feet[I].SoleY:=Target.Y-LimitY;
    Orient[I]:=QuatMul(Q,Mat4ToQuat(R.BindWorld[Foot[I]]));
  end;
  { Faster gait increases pelvis/thorax counter-rotation. Distribute it
    along the spine, with a small phase lag and a stabilized head.
    Pontzer et al., J Exp Biol 2009, doi:10.1242/jeb.024927. }
  TrunkAngles(Setup,Phase,Trunk);
  Frame.PelvisYaw:=Trunk[garPelvis].Yaw;Frame.ShoulderYaw:=Trunk[garSpine02].Yaw;
  ChestLean:=Trunk[garSpine02].Lean;ChestQ:=BodyRotation(Trunk[garSpine02],Fwd,Lat);
  for Role:=garPelvis to garHead do begin
    Joint:=R.JointIndexByName(GaitAxisNames[Role]);if Joint<0 then Continue;
    if Role=garSpine02 then Q:=ChestQ else Q:=BodyRotation(Trunk[Role],Fwd,Lat);
    SetWorldRotation(R,Joint,QuatMul(Q,Mat4ToQuat(R.BindWorld[Joint])));
  end;
  { Height is fitted over the entire cycle, including walking double
    support. Releasing a supporting leg must not make the body jump up. }
  for I:=0 to 1 do begin
    ConstrainSwing(I);
    Target:=V3Sub(Frame.Feet[I].Ankle,Frame.Offset);
    Pole:=V3Add(Fwd,V3Scale(Lat,(1-2*I)*0.025));
    R.SolveTwoBone(Upper[I],Mid[I],Foot[I],Target,Pole,False);
    SetWorldRotation(R,Foot[I],Orient[I]);
    if Toe[I]>=0 then begin
      Pitch:=-Max(0,Frame.Feet[I].Pitch)*0.72;
      { Toe extension belongs to the loaded forefoot rocker. After toe-off
        the toes release, and the whole shoe follows the ankle in swing.
        Keeping this compensation airborne made the forefoot look level. }
      if not Frame.Feet[I].Stance then
        Pitch:=Pitch*(1-Ease((Frame.Feet[I].Phase-Duty)/Max(0.001,(1-Duty)*0.16)));
      R.ApplyWorldPitchByIndex(Toe[I],Lat.X,Lat.Y,Lat.Z,DegToRad(Pitch));
    end;
    A:=V3Norm(V3Sub(R.JointWorldPos(Upper[I]),R.JointWorldPos(Mid[I])));
    B:=V3Norm(V3Sub(R.JointWorldPos(Foot[I]),R.JointWorldPos(Mid[I])));
    Frame.Feet[I].KneeFlexion:=180-RadToDeg(ArcCos(EnsureRange(V3Dot(A,B),-1.0,1.0)));
    Frame.Feet[I].Error:=V3Len(V3Sub(R.JointWorldPos(Foot[I]),Target));
  end;
  Arm(0);Arm(1);RelaxHands;
  Frame.FootContactsValid:=True;
end;

function CaptureGaitAxialProfile(Rig:TTripoRig):TGaitAxialProfile;
var Chain:array[0..255]of Integer;Seen:array[0..255]of Boolean;
  J,I,N:Integer;Name:string;
begin
  Result:=Default(TGaitAxialProfile);
  if(Rig=nil)or(Rig.JointCount<=0)or(Rig.JointCount>Length(Chain))then
    raise EArgumentException.Create('Unsupported gait axial profile');
  J:=Rig.JointIndexByName('Head');
  if J<0 then raise EArgumentException.Create('Gait axial profile has no head');
  Result.HeadInverseBind:=Rig.InvBind[J];FillChar(Seen,SizeOf(Seen),0);N:=0;
  while J>=0 do begin
    if(J>=Rig.JointCount)or Seen[J]then raise EArgumentException.Create('Invalid gait axial parent chain');
    Seen[J]:=True;Chain[N]:=J;Inc(N);J:=Rig.JointParent[J];
  end;
  SetLength(Result.Nodes,N);
  for I:=0 to N-1 do begin
    J:=Chain[N-1-I];Result.Nodes[I].BindLocal:=Rig.BindLocal[J];
    Result.Nodes[I].BindWorld:=Rig.BindWorld[J];Name:=Rig.JointName[J];
    if Name='Pelvis'then Result.Nodes[I].Role:=garPelvis
    else if Name='Waist'then Result.Nodes[I].Role:=garWaist
    else if Name='Spine01'then Result.Nodes[I].Role:=garSpine01
    else if Name='Spine02'then Result.Nodes[I].Role:=garSpine02
    else if Name='NeckTwist01'then Result.Nodes[I].Role:=garNeck
    else if Name='Head'then Result.Nodes[I].Role:=garHead
    else Result.Nodes[I].Role:=garRest;
  end;
end;
function CalculateGaitHeadSkin(const Profile:TGaitAxialProfile;
  const Prepared:TGaitPrepared;Phase:Single):TTripoMat4;
begin Result:=CalculateGaitAxialFrame(Profile,Prepared,Phase).HeadSkin end;

function CalculateGaitAxialFrame(const Profile:TGaitAxialProfile;
  const Prepared:TGaitPrepared;Phase:Single):TGaitAxialFrame;
var I:Integer;World,Delta:TTripoMat4;Pre,Desired:TTripoVec4;
  Trunk:TGaitTrunk;
begin
  Result:=Default(TGaitAxialFrame);
  if(Length(Profile.Nodes)=0)or(Prepared.Rate<=0)or(Prepared.Scale<=0)or
    IsNan(Phase)or IsInfinite(Phase)then raise EArgumentException.Create('Invalid gait axial input');
  TrunkAngles(Prepared,Frac(Phase),Trunk);
  World:=Mat4Identity;
  for I:=0 to High(Profile.Nodes)do begin
    Delta:=Mat4Identity;
    if Profile.Nodes[I].Role<>garRest then begin
      Desired:=QuatMul(BodyRotation(Trunk[Profile.Nodes[I].Role],Prepared.Forward,Prepared.Lateral),
        Mat4ToQuat(Profile.Nodes[I].BindWorld));
      Pre:=Mat4ToQuat(Profile.Nodes[I].BindLocal);
      if I>0 then Pre:=QuatMul(Mat4ToQuat(World),Pre);
      Delta:=Mat4FromQuat(QuatMul(QuatConj(Pre),Desired));
    end;
    if I=0 then World:=Mat4Mul(Profile.Nodes[I].BindLocal,Delta)
    else World:=Mat4Mul(Mat4Mul(World,Profile.Nodes[I].BindLocal),Delta);
    if Profile.Nodes[I].Role=garWaist then begin Result.Waist:=V3(World[12],World[13],World[14]);Result.HasWaist:=True end;
    if Profile.Nodes[I].Role=garSpine02 then begin Result.Chest:=V3(World[12],World[13],World[14]);Result.HasChest:=True end;
  end;
  Result.HeadSkin:=Mat4Mul(World,Profile.HeadInverseBind);
end;

procedure ApplyGaitAxialPose(Rig:TTripoRig;const Prepared:TGaitPrepared;Phase:Single);
const MaxAxialJoints=256;
var Frame:TGaitFrame;Desired:array[0..MaxAxialJoints-1]of TTripoVec4;
  HasDesired:array[0..MaxAxialJoints-1]of Boolean;Visited:array[0..MaxAxialJoints-1]of Byte;J,I,Id:Integer;
  ArmSide,P,Elevation:Single;Trunk:TGaitTrunk;Role:TGaitAxialRole;
  ChestQ,CQ:TTripoVec4;
  procedure Visit(K:Integer);
  var Parent:Integer;Pre:TTripoVec4;
  begin
    if Visited[K]=2 then Exit;
    if Visited[K]=1 then raise EArgumentException.Create('Cyclic gait axial rig');
    Visited[K]:=1;Parent:=Rig.JointParent[K];
    if Parent>=0 then begin
      if Parent>=Rig.JointCount then raise EArgumentException.Create('Invalid gait axial parent');
      Visit(Parent);
    end;
    if HasDesired[K]then begin
      Pre:=Mat4ToQuat(Rig.BindLocal[K]);
      if Parent>=0 then Pre:=QuatMul(Rig.JointWorldRot(Parent),Pre);
      Rig.SetJointDeltaQuat(K,QuatMul(QuatConj(Pre),Desired[K]));
    end;
    if Parent<0 then Rig.WorldPose[K]:=Mat4Mul(Rig.BindLocal[K],Rig.Delta[K])
    else Rig.WorldPose[K]:=Mat4Mul(Mat4Mul(Rig.WorldPose[Parent],Rig.BindLocal[K]),Rig.Delta[K]);
    Rig.SkinMatrix[K]:=Mat4Mul(Rig.WorldPose[K],Rig.InvBind[K]);Visited[K]:=2;
  end;
begin
  if(Rig=nil)or(Rig.JointCount>MaxAxialJoints)then raise EArgumentException.Create('Unsupported gait axial rig');
  CalculateGaitBodyFrame(Prepared,Phase,Prepared.Speed,Prepared.RunBlend,Prepared.GroundSlope,Frame);
  FillChar(HasDesired,SizeOf(HasDesired),0);FillChar(Visited,SizeOf(Visited),0);
  Phase:=Frac(Phase);TrunkAngles(Prepared,Phase,Trunk);
  ChestQ:=BodyRotation(Trunk[garSpine02],Prepared.Forward,Prepared.Lateral);
  for Role:=garPelvis to garHead do begin
    Id:=Rig.JointIndexByName(GaitAxisNames[Role]);if Id<0 then Continue;
    if Role=garSpine02 then CQ:=ChestQ
    else CQ:=BodyRotation(Trunk[Role],Prepared.Forward,Prepared.Lateral);
    Desired[Id]:=QuatMul(CQ,Mat4ToQuat(Rig.BindWorld[Id]));HasDesired[Id]:=True;
  end;
  for I:=0 to 1 do begin
    if I=0 then Id:=Rig.JointIndexByName('L_Clavicle')else Id:=Rig.JointIndexByName('R_Clavicle');
    if Id<0 then Continue;ArmSide:=1-2*I;P:=Frac(Phase+I*0.5);
    Elevation:=ShoulderLift(P,Prepared.Amount,Prepared.Run);
    CQ:=QuatMul(QuatFromAxisAngle(0,1,0,DegToRad(-ArmSide*Frame.ShoulderProtraction[I])),
      QuatFromAxisAngle(Prepared.Forward.X,Prepared.Forward.Y,Prepared.Forward.Z,DegToRad(ArmSide*Elevation)));
    Desired[Id]:=QuatMul(ChestQ,QuatMul(CQ,Mat4ToQuat(Rig.BindWorld[Id])));HasDesired[Id]:=True;
  end;
  { One parent-first FK. Desired world rotations depend only on axial parents;
    no leg/arm IK is evaluated or copied. Legacy execution remains unchanged. }
  Rig.ResetPose;SetLength(Rig.WorldPose,Rig.JointCount);SetLength(Rig.SkinMatrix,Rig.JointCount);
  for J:=0 to Rig.JointCount-1 do Visit(J);
end;

procedure CalculateGaitBodyFrame(const Prepared:TGaitPrepared;
  Phase,Speed,RunBlend,Slope:Single;out Frame:TGaitFrame);
var Bob,Vel,Acc,Cycle,P:Single;I:Integer;Pelvis:TGaitRotation;
begin
  if(Prepared.Rate<=0)or(Prepared.Scale<=0)then
    raise EArgumentException.Create('Gait body frame setup invalid');
  Speed:=Max(0,Speed);Slope:=EnsureRange(Slope,-1,1);
  if RunBlend<0 then RunBlend:=Prepared.RunBlend;
  if(Speed<>Prepared.Speed)or(RunBlend<>Prepared.RunBlend)or
    (Slope<>Prepared.GroundSlope)then
    raise EArgumentException.Create('Gait body frame needs matching prepared inputs');
  Frame:=Default(TGaitFrame);Phase:=Frac(Phase);
  Frame.Phase:=Phase;Frame.Amount:=Prepared.Amount;Frame.Run:=Prepared.Run;Frame.Scale:=Prepared.Scale;
  Frame.Forward:=Prepared.Forward;Frame.Lateral:=Prepared.Lateral;
  Frame.Duty:=Prepared.Duty;Frame.WalkHeight:=Prepared.WalkHeight;
  if Speed>0 then Frame.Cadence:=120*Prepared.Rate;
  Frame.StepLength:=Speed/(2*Prepared.Rate);
  GaitBodyMotion(Phase,Prepared.Duty,Prepared.Rate,Prepared.Scale,Prepared.Amount,
    Prepared.Run,Prepared.WalkHeight,Bob,Vel,Acc);
  Frame.VerticalVelocity:=Vel;Frame.VerticalAcceleration:=Acc;
  Cycle:=2*Pi*Phase;
  Frame.Offset:=V3Scale(Prepared.Lateral,LateralShift(Cycle,Prepared.Scale,Prepared.Amount,Prepared.Run));
  Frame.Offset.Y:=Prepared.SupportBase+Bob;
  Pelvis:=PelvisAngles(Cycle,Prepared.Pace,Prepared.RunPace,Prepared.Amount,Prepared.Run);
  Frame.PelvisYaw:=Pelvis.Yaw;
  Frame.ShoulderYaw:=ThoraxYaw(Cycle,Prepared.Pace,Prepared.RunPace,Prepared.Amount,Prepared.Run);
  for I:=0 to 1 do begin
    P:=Frac(Phase+0.5*I);Frame.Feet[I].Phase:=P;
    Frame.Feet[I].Stance:=(P<Prepared.Duty)or(Prepared.Amount<0.001);
    Frame.ShoulderProtraction[I]:=ShoulderTravel(P,Prepared.RunPace,Prepared.Amount,Prepared.Run);
  end;
  { AdvanceGaitDynamics uses phase/duty/height/amount, not posed ankle/contact.
    Contact positions, foot pitch/knee/error remain unavailable, explicitly. }
  Frame.FootContactsValid:=False;
end;

procedure PoseAvatarGait(R:TTripoRig;Phase,Speed:Single;Running:Boolean;
  out Frame:TGaitFrame;RunBlend,GroundSlope:Single);
var Setup:TGaitPrepared;
begin EvaluateAvatarGait(R,Phase,Speed,Running,Frame,RunBlend,GroundSlope,False,Setup) end;
procedure PrepareAvatarGaitSetup(R:TTripoRig;Speed:Single;Running:Boolean;
  out Setup:TGaitPrepared;RunBlend,GroundSlope:Single);
var Frame:TGaitFrame;
begin EvaluateAvatarGait(R,0,Speed,Running,Frame,RunBlend,GroundSlope,True,Setup) end;

procedure AdvanceGaitDynamics(var State:TGaitDynamicsState;
  const Gait:TGaitFrame; Effort,Composition,Dt:Single);
var Steps,Step,Side,I,Channel:Integer;
  H,Delta,Phase,P,U,Support,TotalSupport,Activation,Target,Rate,
  Omega,Damping,Acceleration,Softness,Size,Amount,LoadScale:Double;
  BodyHeight,BodyVelocity,BodyAcceleration:Single;
  Loads:array[0..1]of Double;
begin
  if not State.Initialized then begin
    State:=Default(TGaitDynamicsState);State.Initialized:=True;State.Phase:=Gait.Phase;
    for I:=0 to 7 do State.Frame.Muscle[I]:=0.04;
  end;
  Dt:=EnsureRange(Dt,0,0.1);if Dt<=0 then Exit;
  Delta:=Gait.Phase-State.Phase;
  if Delta>0.5 then Delta:=Delta-1 else if Delta< -0.5 then Delta:=Delta+1;
  Steps:=Max(1,Ceil(Dt*240));H:=Dt/Steps;
  Softness:=1-EnsureRange(Composition,0,1);Size:=Max(0.6,Gait.Scale);
  Amount:=Gait.Amount;
  if Gait.ActionDynamics then Amount:=Max(Amount,Gait.ActionAmount);
  for Step:=1 to Steps do begin
    Phase:=State.Phase+Delta*Step/Steps;TotalSupport:=0;
    for Side:=0 to 1 do begin
      P:=Frac(Phase+(1-Side)*0.5+2);
      if Gait.ActionDynamics then Loads[Side]:=Gait.ActionSupport*0.5
      else Loads[Side]:=GaitSupport(P,Gait.Duty);
      TotalSupport:=TotalSupport+Loads[Side];
    end;
    if Gait.ActionDynamics then Acceleration:=Gait.VerticalAcceleration
    else begin
      GaitBodyMotion(Phase,Gait.Duty,Gait.Cadence/120,Gait.Scale,Amount,Gait.Run,Gait.WalkHeight,
        BodyHeight,BodyVelocity,BodyAcceleration);
      Acceleration:=BodyAcceleration;
    end;
    { Split the vertical load between the supporting legs. The contact
      envelopes select the side; the actual body acceleration sets force. }
    LoadScale:=0;
    if TotalSupport>0.00001 then LoadScale:=Max(0,1+Acceleration/9.81)/TotalSupport;
    for Side:=0 to 1 do begin
      { Dynamics channels are right then left; gait contacts are left then
        right. A finite landing pulse avoids a frame-dependent impulse. }
      P:=Frac(Phase+(1-Side)*0.5+2);U:=P/Max(0.2,Gait.Duty);
      Loads[Side]:=Loads[Side]*LoadScale;Support:=Loads[Side];
      for I:=0 to 3 do begin
        case I of
          0:Activation:=Support*0.38*Max(0,1-U*0.8);
          1:Activation:=Support*0.48*Max(0,1-U*0.7);
          2:Activation:=0.22*Max(0,Cos(2*Pi*(P-0.90)));
          else Activation:=Support*0.55*Ease((U-0.3)/0.45);
        end;
        if Gait.ActionDynamics then begin
          case I of
            0:Activation:=Support*0.55;
            1:Activation:=Support*0.60;
            2:Activation:=Support*0.22;
            else Activation:=Support*0.40;
          end;
        end;
        Channel:=Side*4+I;
        Target:=EnsureRange(0.04+Amount*Activation*(0.6+0.4*Effort),0,1);
        Rate:=0.08;if Target>State.Frame.Muscle[Channel]then Rate:=0.035;
        State.Frame.Muscle[Channel]:=State.Frame.Muscle[Channel]+
          (Target-State.Frame.Muscle[Channel])*(1-Exp(-H/Rate));
      end;
    end;
    { Four damped radial tissue modes use the existing muscle envelopes and
      shader normal correction. Landing/support accelerates the skeleton;
      the soft tissue lags and rings down. No saddle contact while on foot. }
    for I:=0 to 3 do begin
      Side:=I mod 2;Channel:=Side*4+Ord(I>=2);
      Omega:=2*Pi*(5.0-1.5*Softness+1.8*State.Frame.Muscle[Channel])/Sqrt(Size);
      Damping:=0.25+0.13*(1-Softness)+0.16*State.Frame.Muscle[Channel];
      Target:=0.0015*Size*Amount*(Loads[Side]-0.5)*(0.35+0.65*Softness);
      Rate:=Blend(0.12,0.24,Gait.Run)*(0.45+0.55*Softness);
      State.Velocity[I]:=(State.Velocity[I]+H*(Sqr(Omega)*(Target-State.Frame.Tissue[I])-
        Acceleration*Rate))/(1+2*Damping*Omega*H);
      State.Frame.Tissue[I]:=EnsureRange(State.Frame.Tissue[I]+H*State.Velocity[I],-0.012*Size,0.012*Size);
    end;
  end;
  State.Phase:=Gait.Phase;
end;
initialization
  InitCriticalSection(PreparedLock);
  GaitPreparedCacheEnabled:=GetEnvironmentVariable('REZVIVO_GAIT_PREPARED_CACHE')<>'0';
finalization
  DoneCriticalSection(PreparedLock);
end.

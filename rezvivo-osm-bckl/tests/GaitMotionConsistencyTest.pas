program GaitMotionConsistencyTest;
{$mode objfpc}{$H+}
uses SysUtils,Math,TripoRig,AvatarGait;
const Speeds:array[0..5]of Single=(0.08,0.2,0.4,1.4,3.9,6);
  Slopes:array[0..2]of Single=(-0.3,0,0.3);
var R:TTripoRig;G,G0,G1,Gm2,Gp2:TGaitFrame;
  I,J,K,Direction,Failures:Integer;
  Speed,Scale,Run,Phase,Dt,Slip,Velocity,Acceleration,Along:Single;
  Shift:TTripoVec3;
procedure Check(OK:Boolean;const Msg:string);
begin if not OK then begin Inc(Failures);WriteLn('FAIL: ',Msg) end end;
procedure CheckFirstStep;
var I,J:Integer;Still,Slow:TGaitFrame;Drift,Peak:Single;
begin
  Peak:=0;
  for I:=0 to 31 do begin
    PoseAvatarGait(R,I/32,0,False,Still);
    PoseAvatarGait(R,I/32,0.015,False,Slow);
    for J:=0 to 1 do begin
      Drift:=Abs(V3Dot(V3Sub(Slow.Feet[J].Ankle,Still.Feet[J].Ankle),Still.Forward));
      Peak:=Max(Peak,Drift);
    end;
  end;
  Writeln('First step excursion mm=',1000*Peak:0:2);
  Check(Peak<0.014,'foot jumped to the hip line at walking onset');
end;
procedure CheckWalkingCycle;
const Nodes:array[0..7]of string=('L_Calf','R_Calf','L_Foot','R_Foot',
  'L_Hand','R_Hand','L_Upperarm','R_Upperarm');
type TPoints=array[0..7]of TTripoVec3;
var Now,Previous,Older:TPoints;Ids:array[0..7]of Integer;
  Tick,Index,LeftHip,RightHip:Integer;Peak:array[0..2]of Single;
  Elbows:array[0..1]of Integer;Arm,Forearm:TTripoVec3;MinBend,MaxBend,Bend:Single;
  StepPhase,MaxKnee,MaxPhase,AtContact,OffsetSum,StepScale:Single;
  Hips,Shoulders,Second:TTripoVec3;Pose:TGaitFrame;
  MinForward:Single;
begin
  { A smooth ankle path by itself does not prevent the IK knee from
    snapping on either side of heel contact. Check actual posed joints
    across several complete strides, including the wrap to phase zero. }
  FillChar(Peak,SizeOf(Peak),0);OffsetSum:=0;MaxKnee:=0;MaxPhase:=0;
  StepPhase:=0;StepScale:=AvatarGaitScale(R);AtContact:=0;
  LeftHip:=R.JointIndexByName('L_Thigh');RightHip:=R.JointIndexByName('R_Thigh');
  for Index:=0 to High(Ids)do Ids[Index]:=R.JointIndexByName(Nodes[Index]);
  Elbows[0]:=R.JointIndexByName('L_Forearm');Elbows[1]:=R.JointIndexByName('R_Forearm');
  MinBend:=180;MaxBend:=0;MinForward:=2;
  for Tick:=0 to 372 do begin
    PoseAvatarGait(R,StepPhase,1.4,False,Pose);
    for Index:=0 to High(Now)do begin
      Now[Index]:=V3Add(R.JointWorldPos(Ids[Index]),Pose.Offset);
      if (Tick>=2)and(Index<6)then begin
        Second:=V3Sub(V3Add(Older[Index],Now[Index]),V3Scale(Previous[Index],2));
        Peak[Index div 2]:=Max(Peak[Index div 2],V3Len(Second));
      end;
    end;
    for Index:=0 to 1 do begin
      Arm:=V3Add(R.JointWorldPos(Elbows[Index]),Pose.Offset);
      Forearm:=V3Norm(V3Sub(Now[4+Index],Arm));
      Arm:=V3Norm(V3Sub(Arm,Now[6+Index]));
      Bend:=RadToDeg(ArcCos(EnsureRange(V3Dot(Arm,Forearm),-1.0,1.0)));
      MinBend:=Min(MinBend,Bend);MaxBend:=Max(MaxBend,Bend);
      { A lateral clearance correction by itself is not elbow flexion. }
      MinForward:=Min(MinForward,V3Dot(V3Sub(Forearm,Arm),Pose.Forward));
    end;
    Hips:=V3Scale(V3Add(R.JointWorldPos(LeftHip),R.JointWorldPos(RightHip)),0.5);
    Shoulders:=V3Sub(V3Scale(V3Add(Now[6],Now[7]),0.5),Pose.Offset);
    OffsetSum:=OffsetSum+V3Dot(V3Sub(Shoulders,Hips),Pose.Forward);
    if Tick=0 then AtContact:=Pose.Feet[0].KneeFlexion;
    if Pose.Feet[0].KneeFlexion>MaxKnee then begin
      MaxKnee:=Pose.Feet[0].KneeFlexion;MaxPhase:=StepPhase;
    end;
    if Tick>0 then Older:=Previous;
    Previous:=Now;StepPhase:=AdvanceGaitPhase(StepPhase,1/60,1.4,StepScale,0);
  end;
  OffsetSum:=OffsetSum/373;
  WriteLn('Walk 60 Hz: garment radius=',R.ClothingRadiusX:0:3,', elbow bend=',MinBend:0:1,'..',MaxBend:0:1,
    ', shoulder lead mm=',1000*OffsetSum:0:1,
    ', knee at contact=',AtContact:0:1,', peak=',MaxKnee:0:1,' at ',MaxPhase:0:3,
    ', peak second difference mm (knee/ankle/wrist)=',
    Peak[0]*1000:0:2,'/',Peak[1]*1000:0:2,'/',Peak[2]*1000:0:2);
  Check((OffsetSum>=-0.012*StepScale)and(OffsetSum<0.043*StepScale),'walking trunk out of balance');
  Check((AtContact>2)and(AtContact<12),'knee fails to extend before contact');
  Check((MaxKnee>53)and(MaxKnee<72)and(MaxPhase>0.67)and(MaxPhase<0.77),'untimely swing recovery');
  Check(Peak[0]<0.010*StepScale,'knee snaps during walking');
  Check(Peak[1]<0.013*StepScale,'ankle snaps during walking');
  Check(Peak[2]<0.005*StepScale,'wrist snaps during walking');
  Check((MinBend>12)and(MaxBend<35)and(MaxBend-MinBend>8),'walking elbow locks or stays rigid');
  Check(MinForward>0.15,'elbow must bend forward, not just sideways');
end;
begin
  SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  R:=TTripoRig.Create;Failures:=0;
  try
    if not R.LoadFromFile(ParamStr(1)) then raise Exception.Create('Cannot load rig');
    CheckFirstStep;
    CheckWalkingCycle;
    { The relaxed elbow must also survive the clearance of actual garments. }
    R.ClothingRadiusX:=0.203;R.ClothingRadiusZ:=0.143;CheckWalkingCycle;
    R.ClothingRadiusX:=0.222;R.ClothingRadiusZ:=0.150;CheckWalkingCycle;
    R.ClothingRadiusX:=0;R.ClothingRadiusZ:=0;
    Scale:=AvatarGaitScale(R);
    for I:=0 to High(Speeds) do for K:=0 to High(Slopes) do
      for Direction:=-1 to 1 do if Direction<>0 then begin
      Speed:=Speeds[I];Run:=EnsureRange((Speed/Scale-2)/1.1,0,1);Run:=Run*Run*(3-2*Run);
      PoseAvatarGait(R,0,Speed,Speed>2.5,G,Run,Slopes[K]);
      { Flat-foot midstance: the supporting foot must be stationary in the
        world while the actor moves at the requested physical speed. }
      Phase:=G.Duty*0.35;Dt:=0.002;
      PoseAvatarGait(R,Phase,Speed,Speed>2.5,G0,Run,Slopes[K]);
      PoseAvatarGait(R,AdvanceGaitPhase(Phase,Dt,Speed*Direction,Scale,Run),
        Speed,Speed>2.5,G1,Run,Slopes[K]);
      Along:=Speed*Direction*Dt/Sqrt(1+Sqr(Slopes[K]));
      Shift:=V3Add(V3Sub(G1.Feet[0].Contact,G0.Feet[0].Contact),V3Scale(G.Forward,Along));
      Shift.Y:=Shift.Y+Along*Slopes[K];
      Slip:=V3Len(Shift)/Dt;
      WriteLn('speed=',Speed*Direction:0:2,' slope=',Slopes[K]:0:1,' stance_slip=',Slip:0:4,' m/s');
      Check(Slip<0.002,'Support foot slides at constant speed');
      { Finite differences of the ACTUAL posed pelvis path, rather than
        another copy of the acceleration formula under test. }
      for J:=0 to 7 do begin
        { Avoid sampling exactly at landing: its force has a kink, so a
          finite-width second difference averages across that boundary. }
        Phase:=(J+0.31)/8;Dt:=0.003;
        PoseAvatarGait(R,AdvanceGaitPhase(Phase,Dt,-Speed*Direction,Scale,Run),Speed,Speed>2.5,G0,Run,Slopes[K]);
        PoseAvatarGait(R,Phase,Speed,Speed>2.5,G,Run,Slopes[K]);
        PoseAvatarGait(R,AdvanceGaitPhase(Phase,Dt,Speed*Direction,Scale,Run),Speed,Speed>2.5,G1,Run,Slopes[K]);
        PoseAvatarGait(R,AdvanceGaitPhase(Phase,2*Dt,-Speed*Direction,Scale,Run),Speed,Speed>2.5,Gm2,Run,Slopes[K]);
        PoseAvatarGait(R,AdvanceGaitPhase(Phase,2*Dt,Speed*Direction,Scale,Run),Speed,Speed>2.5,Gp2,Run,Slopes[K]);
        { Fourth-order position differences resolve the cubic support path.
          Differentiate the independently checked velocity for acceleration
          to avoid subtracting nearly equal Single positions twice. }
        Velocity:=(-Double(Gp2.Offset.Y)+8*Double(G1.Offset.Y)-8*Double(G0.Offset.Y)+Double(Gm2.Offset.Y))/(12*Dt);
        Acceleration:=(G1.VerticalVelocity-G0.VerticalVelocity)*Direction/(2*Dt);
        Check(Abs(Velocity-G.VerticalVelocity*Direction)<0.002,
          Format('Pelvis velocity disagrees with animation: phase %.2f, %.4f vs %.4f',[Phase,Velocity,G.VerticalVelocity*Direction]));
        Check(Abs(Acceleration-G.VerticalAcceleration)<0.06,
          Format('Pelvis acceleration disagrees with animation: phase %.2f, %.4f vs %.4f',[Phase,Acceleration,G.VerticalAcceleration]));
      end;
    end;
  finally R.Free end;
  if Failures>0 then begin WriteLn(Failures,' failures');Halt(1) end;
  WriteLn('PASS: support speed and body derivatives agree for slow walk, walk and run.');
end.

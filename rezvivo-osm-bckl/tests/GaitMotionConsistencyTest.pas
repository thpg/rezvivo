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
begin
  SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  R:=TTripoRig.Create;Failures:=0;
  try
    if not R.LoadFromFile(ParamStr(1)) then raise Exception.Create('Cannot load rig');
    CheckFirstStep;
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

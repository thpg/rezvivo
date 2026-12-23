program GaitKinematicsTest;
{$mode objfpc}{$H+}
uses SysUtils,Math,TripoRig,AvatarGait;
const Speeds:array[0..8]of Single=(0,0.6,1.4,2.2,2.6,3.2,3.9,6,8);
  Slopes:array[0..2]of Single=(-0.3,0,0.3);
  Duties:array[0..4]of Single=(0.18,0.3,0.44,0.5,0.64);
var R:TTripoRig;G,Previous:TGaitFrame;
  Trial,Grade,I,J,K,Id:Integer;Scale,Speed,Run,MinY,MaxY,MaxJump,PeakKnee,
  PeakPhase,MaxSole,MinPhase,MaxPhase,Rate,P,
  MaxError,HeightLow,HeightHigh,StartTime:Double;
  H,V,A,H0,V0,A0,H1,V1,A1:Single;
  X,Last,Shin:TTripoVec3;
  Calf:array[0..1]of Integer;AnkleAngle:Double;
procedure Require(Condition:Boolean;const Message:string);
begin if not Condition then raise Exception.Create(Message) end;
begin
  SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  { A single contact force must drive both ballistic body motion and soft
    tissue inertia. Check derivatives and periodicity, not sampled presets. }
  for J:=0 to High(Duties)do for I:=0 to 1000 do begin
    P:=I/1000;Rate:=1.6;
    GaitVerticalMotion(P,Duties[J],Rate,H,V,A);
    GaitVerticalMotion(P+1,Duties[J],Rate,H0,V0,A0);
    Require(Abs(H-H0)<0.000002,'Non-periodic body height');
    Require(Abs(V-V0)<0.00002,'Non-periodic body velocity');
    GaitVerticalMotion(P-0.0001,Duties[J],Rate,H0,V0,A0);
    GaitVerticalMotion(P+0.0001,Duties[J],Rate,H1,V1,A1);
    Require(Abs((H1-H0)*Rate/0.0002-V)<0.002,'Height/velocity mismatch');
    Require(Abs((V1-V0)*Rate/0.0002-A)<0.08,'Support/body acceleration mismatch');
    if (Frac(P)>=Duties[J])and(Frac(P+0.5)>=Duties[J])then
      Require(Abs(A+9.81)<0.0001,'Flight is not ballistic');
  end;
  R:=TTripoRig.Create;
  try
    Require(R.LoadFromFile(ParamStr(1)),'Cannot load rig');Scale:=AvatarGaitScale(R);
    Calf[0]:=R.JointIndexByName('L_Calf');Calf[1]:=R.JointIndexByName('R_Calf');
    Id:=R.JointIndexByName('Pelvis');StartTime:=GetTickCount64;
    HeightLow:=0;HeightHigh:=0;
    for Trial:=0 to High(Speeds)do for Grade:=0 to High(Slopes)do begin
      Speed:=Speeds[Trial];Run:=EnsureRange((Speed/Scale-2)/1.1,0,1);Run:=Run*Run*(3-2*Run);
      MinY:=1e9;MaxY:=-1e9;MaxJump:=0;PeakKnee:=0;MaxSole:=0;MaxError:=0;
      Previous:=Default(TGaitFrame);Last:=V3(0,0,0);
      for I:=0 to 720 do begin
        P:=I/720;PoseAvatarGait(R,P,Speed,Speed>2.5,G,Run,Slopes[Grade]);
        if G.Offset.Y<MinY then begin MinY:=G.Offset.Y;MinPhase:=P end;
        if G.Offset.Y>MaxY then begin MaxY:=G.Offset.Y;MaxPhase:=P end;
        if G.Feet[0].KneeFlexion>PeakKnee then begin PeakKnee:=G.Feet[0].KneeFlexion;PeakPhase:=P end;
        MaxSole:=Max(MaxSole,G.Feet[0].SoleY);
        X:=V3Add(R.JointWorldPos(Id),G.Offset);
        if I>0 then MaxJump:=Max(MaxJump,V3Len(V3Sub(X,Last)));
        Last:=X;
        for K:=0 to 1 do begin
          MaxError:=Max(MaxError,G.Feet[K].Error);
          Require(G.Feet[K].SoleY>=-0.0001,'Foot penetrates ground');
          Require((G.Feet[K].KneeFlexion>=2)and(G.Feet[K].KneeFlexion<=145),
            Format('Knee outside authored range: speed %.2f slope %.2f phase %.4f side %d knee %.3f',
              [Speed,Slopes[Grade],P,K,G.Feet[K].KneeFlexion]));
          { During recovery the toe turns with the shin. The previous
            walking pitch left the running foot level behind the knee. }
          if (Run>=0.99)and(Slopes[Grade]=0)and not G.Feet[K].Stance then begin
            Shin:=V3Sub(V3Add(R.JointWorldPos(Calf[K]),G.Offset),G.Feet[K].Ankle);
            AnkleAngle:=G.Feet[K].Pitch-RadToDeg(ArcTan2(V3Dot(Shin,G.Forward),Shin.Y));
            Require(Abs(AnkleAngle)<45,Format('Foot detached from shin: speed %.2f phase %.4f side %d angle %.3f',
              [Speed,P,K,AnkleAngle]));
          end;
          if I>0 then Require(V3Len(V3Sub(G.Feet[K].Ankle,Previous.Feet[K].Ankle))<0.035*Scale,
            Format('Foot snaps across a phase boundary: speed %.2f slope %.2f phase %.4f side %d jump %.4f',
              [Speed,Slopes[Grade],P,K,V3Len(V3Sub(G.Feet[K].Ankle,Previous.Feet[K].Ankle))]));
        end;
        Previous:=G;
      end;
      WriteLn('speed=',Speed:0:1,' slope=',Slopes[Grade]:0:2,' run=',Run:0:2,
        ' root=',(MaxY-MinY)*100:0:2,'cm jump=',MaxJump*1000:0:3,'mm knee=',PeakKnee:0:1,
        ' error=',MaxError*1000:0:3,'mm');
      Require(MaxJump<0.004*Scale,'Pelvis jumps when a leg leaves the ground');
      Require(MaxError<0.002,'Leg target unreachable');
      if (Run>0.999)and(Grade=1)then begin
        Require(MaxY-MinY<0.13*Scale,'Excessive body bounce');
        Require(Frac(MinPhase*2)*0.5<G.Duty,'Pelvis drops during flight');
        Require(Frac(MaxPhase*2)*0.5>G.Duty,'Body does not rise into flight');
        Require((PeakPhase>G.Duty)and((PeakPhase-G.Duty)/(1-G.Duty)<0.5),'Leg folds too late during recovery');
      end;
      if (Trial=6)and(Grade=1)then HeightLow:=MaxSole;
      if (Trial=8)and(Grade=1)then HeightHigh:=MaxSole;
    end;
    Require(HeightHigh>HeightLow*1.1,'Heel recovery is not speed dependent');
    WriteLn('PASS: ',Length(Speeds)*Length(Slopes)*721,' poses, support/flight, recovery, transitions and slopes.');
    WriteLn('Mean pose CPU: ',(GetTickCount64-StartTime)/(Length(Speeds)*Length(Slopes)*721):0:4,' ms');
  finally R.Free end;
end.

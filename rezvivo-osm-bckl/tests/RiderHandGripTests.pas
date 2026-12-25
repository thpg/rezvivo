program RiderHandGripTests;
{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, TripoRig, RiderHandGrip;

procedure Check(B:Boolean;const Message:string);
begin if not B then raise Exception.Create(Message);end;

function Angle(const A,B:TTripoVec3):Single;
begin Result:=RadToDeg(ArcCos(EnsureRange(V3Dot(V3Norm(A),V3Norm(B)),-1.0,1.0)));end;

procedure TestSteering;
var R,L,F:TRiderGripFrame; D,Z,V,W,Q,Last:Single; I:Integer;
begin
  R:=RiderGripFrame(1,0);L:=RiderGripFrame(1,1);
  Check((RiderHoodTurn(R,0)=0)and(RiderHoodTurn(L,1)=0),'no straight correction');
  Last:=0;
  for I:=0 to 450 do begin
    D:=DegToRad(I*0.1);
    Z:=R.Forward.Z*Cos(D)+R.Forward.X*Sin(D);
    F:=R; F.Forward.Z:=Z;
    V:=RiderElbowPole(F,0,0,V3(-1,0,0),V3(0,0,1));
    W:=RiderElbowPole(F,0,0,V3(0,0,-1),V3(1,0,0));
    F:=L; F.Forward.Z:=-Z;
    Q:=RiderElbowPole(F,1,0,V3(-1,0,0),V3(0,0,1));
    Check((V<=0)and(V>=-0.11)and(Abs(V+Q)<1e-6)and(Abs(V+W)<1e-6),
      'inside elbow clears knee, both rig bases');
    Check((V<=Last+0.00001)and(Abs(Last-V)<0.001),'continuous steering');
    Last:=V;
    if I<=50 then Check(V=0,'normal cadence leaves elbow pole alone');
    F.Forward.Z:=-R.Forward.Z*Cos(D)+R.Forward.X*Sin(D);
    Q:=RiderElbowPole(F,1,0,V3(-1,0,0),V3(0,0,1));
    Check((Q<=0)and(Q>=-0.28),'outside elbow follows turn');
    F.Weight:=0;
    Check(RiderElbowPole(F,1,0,V3(-1,0,0),V3(0,0,1))=0,'released hand');
    F.Weight:=1;F.Hood:=0;
    Check(RiderElbowPole(F,1,0,V3(-1,0,0),V3(0,0,1))=0,'no hood');
  end;
  Check((V<-0.09)and(Q<-0.25),'full steering response');
end;

procedure TestFingers(Rig:TTripoRig);
var I,J,K,Mode,Hand,Thumb,Index,Middle:Integer; Prefix:string;
  Bank:array[0..2]of array of TTripoMat4;
  H:TTripoMat4;D:TTripoVec3; F:TRiderGripFrame;
  procedure CheckKnuckle(const Digit:string;MinAngle:Single);
  var A,B:Integer;Bend:Single;
  begin
    A:=Rig.JointIndexByName(Prefix+Digit+'1');
    B:=Rig.JointIndexByName(Prefix+Digit+'2');
    Check((A>=0)and(B>=0),Digit+' proximal joint chain');
    Bend:=Angle(V3Sub(Rig.JointBindPos(B),Rig.JointBindPos(A)),
                V3Sub(Rig.JointWorldPos(B),Rig.JointWorldPos(A)));
    Check((Bend>MinAngle)and(Bend<72),Prefix+Digit+' hood knuckle bend '+FloatToStr(Bend));
  end;
begin
  if Rig.JointIndexByName('L_IndexMetacarpal')<0 then Exit;
  for I:=0 to 2 do begin
    SetLength(Bank[I],Rig.JointCount);
    Rig.ClosedHandMatrices(Bank[I],I*0.5);
  end;
  for I:=0 to 1 do begin
    if I=0 then Prefix:='R_' else Prefix:='L_';
    Hand:=Rig.JointIndexByName(Prefix+'Hand');
    Thumb:=Rig.JointIndexByName(Prefix+'Thumb3');
    Index:=Rig.JointIndexByName(Prefix+'Index3');
    Middle:=Rig.JointIndexByName(Prefix+'Middle3');
    Check((Hand>=0)and(Thumb>=0)and(Index>=0)and(Middle>=0),'Finger chains');
    for Mode:=0 to 2 do begin
      Rig.ResetPose;
      if I=0 then Rig.ApplyHandGrip(1,1,Mode*0.5,0)
      else Rig.ApplyHandGrip(1,1,0,Mode*0.5);
      for J:=0 to Rig.JointCount-1 do begin
        H:=Mat4Mul(Rig.WorldPose[J],Mat4Inverse(Rig.BindWorld[J]));
        for K:=0 to 15 do begin
          if Rig.JointDescendsFrom(J,Hand) then
            Check(Abs(Bank[Mode][J][K]-H[K])<0.0001,'Prepared and manual grip agree')
          else Check(Abs(Bank[0][J][K]-H[K])<0.0001,'Independent grip per hand');
        end;
      end;
    end;
    CheckKnuckle('Index',20);
    CheckKnuckle('Middle',26);
    CheckKnuckle('Ring',32);
    CheckKnuckle('Little',36);
    D:=V3Sub(Rig.JointWorldPos(Index),Rig.JointWorldPos(Thumb));
    Check(V3Len(D)>0.03,'Hood thumb does not fold into index finger');
    D:=V3Sub(Rig.JointWorldPos(Middle),Rig.JointWorldPos(Index));
    Check(V3Len(D)>0.012,'Separated distal joints');
    Check(RiderGripFrame(1,I).Hood=1,'Hood profile selected');
    F:=RiderGripFrame(1,I);
    Check((F.Forward.Y< -0.28)and(F.Forward.Y> -0.55),'Knuckles slope down from the wrist');
    Check((F.Palm.Y<0)and(F.Palm.Z*(1-2*I)<0),'Hood supported by inner palm');
    for J:=2 to 6 do Check(RiderGripFrame(J,I).Hood=0,'Other bar positions');
    Check(RiderAeroGripFrame(29,I).Hood=0,'Aero extension');
    F:=BlendGripFrame(RiderGripFrame(1,I),RiderGripFrame(5,I),0.25);
    Check(Abs(F.Hood-0.75)<1e-6,'Continuous grip transfer');
  end;
  Rig.ResetPose;
end;

procedure TestModel(const Path:string);
var Rig:TTripoRig; Errors:TStringList; Side,Grip,I,J:Integer;
    LocalF,LocalP,F,P,D:TTripoVec3; Q,Natural:TTripoVec4;
    Frame:TRiderGripFrame; Normals:array[0..1,0..2] of TTripoVec3;
begin
  Rig:=TTripoRig.Create;Errors:=TStringList.Create;
  try
    if not Rig.LoadFromFile(Path,Errors) then
      raise Exception.Create('Cannot load '+Path+' '+Errors.Text);
    TestFingers(Rig);
    for Side:=0 to 1 do begin
      RiderHandAxes(Rig,Side,LocalF,LocalP);
      Check(Abs(V3Dot(LocalF,LocalP))<1e-5,'orthogonal anatomical hand frame');
      if Side=0 then J:=Rig.JointIndexByName('R_Hand') else J:=Rig.JointIndexByName('L_Hand');
      Natural:=Mat4ToQuat(Rig.BindWorld[J]);
      for Grip:=1 to 6 do begin
        Frame:=RiderGripFrame(Grip,Side);
        for I:=0 to 6 do begin
          case I of
            0:F:=V3(1,0,0);1:F:=V3(0,-1,0);2:F:=V3Norm(V3(1,-1,0.2));
            3:F:=V3(-1,0,0);4:F:=V3(0,1,0);5:F:=V3Norm(V3(1,-2,-0.3));
            else F:=V3(0,0,1);
          end;
          Q:=RiderGripOrientation(Natural,F,LocalF,LocalP,Frame,0,1,Side);
          Check(not IsNan(Q.W) and not IsInfinite(Q.W),'finite grip quaternion');
          D:=QuatRotateV3(Q,LocalF);P:=QuatRotateV3(Q,LocalP);
          Check(Angle(D,F)<25.02,'wrist bend limited to 25 degrees');
          { In reach of the requested orientation the palm fits it exactly.
            Extreme backward/vertical targets exercise the bend limit instead. }
          if Angle(F,V3(Frame.Forward.X,Frame.Forward.Y,Frame.Forward.Z))<25 then begin
            F:=V3(Frame.Palm.X,Frame.Palm.Y,Frame.Palm.Z);
            F:=V3Sub(F,V3Scale(D,V3Dot(F,D)));
            if V3Len(F)>1e-5 then Check(V3Dot(V3Norm(F),P)>0.9999,'palm faces grip');
          end;
        end;
      end;
      Frame:=RiderGripFrame(1,Side);F:=V3(1,0,0);
      for I:=0 to 2 do begin
        Q:=RiderGripOrientation(Natural,F,LocalF,LocalP,Frame,(I-1)*20,1,Side);
        Normals[Side,I]:=QuatRotateV3(Q,LocalP);
      end;
      Check(Normals[Side,2].Y<Normals[Side,1].Y,'positive pronation turns palm down');
      Check(Normals[Side,0].Y>Normals[Side,1].Y,'negative pronation turns palm up');
    end;
    for I:=0 to 2 do begin
      Check(Abs(Normals[0,I].Y-Normals[1,I].Y)<1e-5,'same anatomical pronation both sides');
      Check(Abs(Normals[0,I].Z+Normals[1,I].Z)<1e-5,'mirrored palm normals');
    end;
  finally Errors.Free;Rig.Free;end;
end;

begin
  TestSteering;
  TestModel('data/avatars/RIDER.glb');
  TestModel('data/avatars/MEN.glb');TestModel('data/avatars/FEM.glb');
  WriteLn('RIDER_HAND_GRIP_OK');
end.

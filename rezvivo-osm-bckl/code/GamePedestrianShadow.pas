unit GamePedestrianShadow;

{$mode objfpc}{$H+}

interface

uses CastleVectors, TripoRig;

const
  PersonShadowJoints=17;

type
  TPersonShadowIndices=record
    Joint:array[1..PersonShadowJoints] of Integer;
    Sole:array[0..1,0..1] of TTripoVec3;
  end;
  TPersonShadowPose=record
    Point:array[1..PersonShadowJoints] of TVector3;
    Sole:array[0..1,0..1] of TVector3;
    Center:TVector3;
    Scale,HalfHeight,HalfWidth,Radius,FootLevel:Single;
  end;

procedure BindPersonShadow(Rig:TTripoRig;out Indices:TPersonShadowIndices);
procedure ReadPersonShadow(Rig:TTripoRig;const Indices:TPersonShadowIndices;
  Scale:Single;out Pose:TPersonShadowPose);

procedure FinishPersonShadow(var Pose:TPersonShadowPose);

implementation

uses Math, AvatarGait;

procedure BindPersonShadow(Rig:TTripoRig;out Indices:TPersonShadowIndices);
const Names:array[1..PersonShadowJoints] of ShortString=(
  'Pelvis','NeckTwist01','Head',
  'L_Upperarm','L_Forearm','L_Hand','L_Thigh','L_Calf','L_Foot','L_ToeBase',
  'R_Upperarm','R_Forearm','R_Hand','R_Thigh','R_Calf','R_Foot','R_ToeBase');
var I,J:Integer;Lat,F:TTripoVec3;Q:TTripoVec4;
begin
  for I:=1 to PersonShadowJoints do Indices.Joint[I]:=Rig.JointIndexByName(Names[I]);
  for I:=1 to PersonShadowJoints do if Indices.Joint[I]<0 then Exit;
  { Match AvatarGait and CharacterCheer. Sole offsets are rig-dependent and
    constant for the entire life of this worker's skeleton. }
  Lat:=V3Sub(Rig.JointBindPos(Indices.Joint[7]),Rig.JointBindPos(Indices.Joint[14]));Lat.Y:=0;
  F:=V3Norm(V3Cross(Lat,V3(0,1,0)));
  for I:=0 to 1 do begin
    J:=Indices.Joint[9+7*I];
    AvatarGaitSole(Rig,J,F,Indices.Sole[I,0],Indices.Sole[I,1]);
    Q:=QuatConj(Mat4ToQuat(Rig.BindWorld[J]));
    Indices.Sole[I,0]:=QuatRotateV3(Q,Indices.Sole[I,0]);
    Indices.Sole[I,1]:=QuatRotateV3(Q,Indices.Sole[I,1]);
  end;
end;

procedure ReadPersonShadow(Rig:TTripoRig;const Indices:TPersonShadowIndices;
  Scale:Single;out Pose:TPersonShadowPose);
var I,K,J:Integer;P:TTripoVec3;Q:TTripoVec4;
begin
  { Read the posed skeleton once, on the same job that prepares the skin.
    A custom rig without all chains can still cast through world depth. }
  Pose.Scale:=0;
  for I:=1 to PersonShadowJoints do begin
    if Indices.Joint[I]<0 then Exit;
    P:=Rig.JointWorldPos(Indices.Joint[I]);
    Pose.Point[I]:=Vector3(P.X,P.Y,P.Z);
  end;
  for I:=0 to 1 do begin
    J:=9+7*I;Q:=Rig.JointWorldRot(Indices.Joint[J]);
    for K:=0 to 1 do begin
      P:=QuatRotateV3(Q,Indices.Sole[I,K]);
      Pose.Sole[I,K]:=Pose.Point[J]+Vector3(P.X,P.Y,P.Z);
    end;
  end;
  Pose.Scale:=Scale;
  FinishPersonShadow(Pose);
end;

procedure FinishPersonShadow(var Pose:TPersonShadowPose);
var I:Integer;V:TVector3;Top,Bottom:Single;
begin
  { End joints are pivots. Extend the silhouette to the crown, fingers
    and tips of the shoes. Compute all bounds on the pose worker. }
  with Pose do begin
    Top:=Point[1].Y;Bottom:=Top;
    for I:=1 to PersonShadowJoints do begin
      V:=Point[I];
      case I of
        3:V:=V+(V-Point[I-1])*0.63;
        6,13:V:=V+(V-Point[I-1])*0.24;
        10,17:V:=V+(V-Point[I-1])*0.23;
      end;
      Point[I]:=V;
      Top:=Max(Top,V.Y);Bottom:=Min(Bottom,V.Y);
    end;
    Center:=Point[1]*0.5+(Point[9]+Point[16])*0.25;
    Center.Y:=(Top+Bottom)*0.5;
    HalfWidth:=0;Radius:=0;
    for I:=1 to PersonShadowJoints do begin
      V:=Point[I]-Center;
      HalfWidth:=Max(HalfWidth,V.X*V.X+V.Z*V.Z);
      Radius:=Max(Radius,V.LengthSqr);
    end;
    HalfWidth:=Sqrt(HalfWidth)+0.155*Scale;
    HalfHeight:=(Top-Bottom)*0.5+0.155*Scale;
    Radius:=Sqrt(Radius)+0.155*Scale;
    FootLevel:=Min(Point[9].Y,Point[16].Y)-Center.Y-0.043*Scale;
  end;
end;

end.

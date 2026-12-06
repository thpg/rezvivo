unit CharacterCheer;
{$mode objfpc}{$H+}
interface
uses TripoRig,AvatarGait;
type
  TCharacterCheer=record
    Wave,Lean,Jump,Crouch,Phase,Side,Flight,ToeRoll,Rest,GroundX,GroundZ:Single;
    VerticalVelocity,VerticalAcceleration:Single;
    Conversation,ConversationSide,Dance:Single;
    Airborne:Boolean;
  end;
procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
implementation
uses Math;
procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
type TArmGesture=(agWave,agTalk,agDance);
var F,L:TTripoVec3;W,Lean,Rest,Sway,Chat,Dance,Beat:Single;
  procedure WorldRotation(J:Integer;const Q:TTripoVec4);
  var Parent:Integer;Pre:TTripoVec4;
  begin
    if J<0 then Exit;
    Parent:=R.JointParent[J];Pre:=Mat4ToQuat(R.BindLocal[J]);
    if Parent>=0 then Pre:=QuatMul(R.JointWorldRot(Parent),Pre);
    R.SetJointDeltaQuat(J,QuatMul(QuatConj(Pre),Q));R.ComputePoseFrom(J);
  end;
  procedure Bend(const Name:string;Angle:Single);
  var J:Integer;
  begin
    J:=R.JointIndexByName(Name);if J<0 then Exit;
    WorldRotation(J,QuatMul(QuatFromAxisAngle(L.X,L.Y,L.Z,DegToRad(Angle)),R.JointWorldRot(J)));
  end;
  procedure Turn(const Name:string;const Axis:TTripoVec3;Angle:Single);
  var J:Integer;
  begin
    J:=R.JointIndexByName(Name);if J<0 then Exit;
    WorldRotation(J,QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,DegToRad(Angle)),R.JointWorldRot(J)));
  end;
  procedure Arm(const Prefix:string;Sign,Amount:Single;Gesture:TArmGesture=agWave);
  var A,B,H,C:Integer;S,E,T,Old,OldElbow,Axis,Clavicle,Direction:TTripoVec3;
    LA,LB,Wave,Lift,Elevation,Protraction:Single;Q:TTripoVec4;
  begin
    A:=R.JointIndexByName(Prefix+'_Upperarm');B:=R.JointIndexByName(Prefix+'_Forearm');
    H:=R.JointIndexByName(Prefix+'_Hand');if(A<0)or(B<0)or(H<0)then Exit;
    LA:=V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(A)));
    LB:=V3Len(V3Sub(R.JointBindPos(H),R.JointBindPos(B)));
    S:=R.JointWorldPos(A);Old:=R.JointWorldPos(H);
    OldElbow:=R.JointWorldPos(B);
    Wave:=Sin(Cheer.Phase*2*Pi+Sign*0.4);
    if Gesture=agWave then begin
      { Shoulder-relative directions from CMU Graphics Lab, 143_25 (Waving).
        The elbow leads out and forward; the forearm opens and closes the arc. }
      Lift:=0.5+0.5*Sin(Cheer.Phase*2.1+Sign);
      Direction:=V3Add(V3Scale(L,Sign*(0.74+0.17*Lift)),V3Scale(F,0.43-0.12*Lift));
      Direction.Y:=Direction.Y-0.46+0.36*Lift;
      E:=V3Add(S,V3Scale(V3Norm(Direction),LA));
      Direction:=V3Add(V3Scale(L,Sign*(-0.15+0.43*Wave)),V3Scale(F,0.53-0.10*Wave));
      Direction.Y:=Direction.Y+0.78+0.08*Sin(Cheer.Phase*2*Pi-0.6);
      T:=V3Add(E,V3Scale(V3Norm(Direction),LB));
    end else if Gesture=agDance then begin
      E:=V3Add(S,V3Add(V3Scale(L,Sign*LA*0.36),V3Scale(F,LA*(0.22-Sign*Beat*0.12))));
      E.Y:=E.Y-LA*0.85;
      T:=V3Add(E,V3Add(V3Scale(L,-Sign*LB*0.23),V3Scale(F,LB*(0.70-Sign*Beat*0.15))));
      T.Y:=T.Y+LB*(0.23+Sign*Beat*0.21);
    end else begin
      E:=V3Add(S,V3Add(V3Scale(L,Sign*LA*0.40),V3Scale(F,LA*0.22)));
      E.Y:=E.Y-LA*0.75;
      T:=V3Add(E,V3Add(V3Scale(F,LB*(0.65+0.12*Sin(Cheer.Phase*1.8))),
        V3Scale(L,Sign*LB*(0.10+0.10*Sin(Cheer.Phase*1.3)))));
      T.Y:=T.Y+LB*(0.23+0.12*Sin(Cheer.Phase*1.5));
    end;
    T:=V3Add(Old,V3Scale(V3Sub(T,Old),Amount));
    { Define the hand target on the thorax first. The clavicle shares real
      upper-arm elevation. A low conversational reach needs protraction
      but almost no lift; it should not shrug like an overhead wave. }
    C:=R.JointIndexByName(Prefix+'_Clavicle');
    if C>=0 then begin
      Direction:=V3Norm(V3Sub(E,S));
      Elevation:=Amount*EnsureRange((ArcSin(EnsureRange(Direction.Y,-1.0,1.0))
        +DegToRad(55))*0.20,0.0,DegToRad(18));
      Protraction:=Amount*DegToRad(11)*Max(0.0,V3Dot(Direction,F));
      Clavicle:=V3Norm(V3Sub(S,R.JointWorldPos(C)));
      Axis:=V3Norm(V3Cross(Clavicle,V3(0,1,0)));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Elevation),R.JointWorldRot(C));
      Axis:=V3Norm(V3Cross(Clavicle,F));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Protraction),Q);
      WorldRotation(C,Q);
    end;
    E:=V3Add(OldElbow,V3Scale(V3Sub(E,OldElbow),Amount));
    R.SolveTwoBone(A,B,H,T,V3Sub(E,R.JointWorldPos(A)),False);
    Q:=R.JointWorldRot(H);
    if Gesture=agWave then
      Q:=QuatMul(QuatFromAxisAngle(F.X,F.Y,F.Z,DegToRad(Wave*9*Amount)),Q);
    WorldRotation(H,Q);R.DistributeForearmTwist(Prefix+'_');
  end;
  procedure SupportLegs;
  const Sides:array[0..1]of string=('L','R');
  var I,A,B,H:Integer;Target,Pole,Heel,Toe,Rotated,D:TTripoVec3;Q,Roll,Tilt:TTripoVec4;
    Depth,Angle,YH,YT,Reach,Horizontal2,LowerRoot,Tap,TapLift,FootSide:Single;
    Legs:array[0..1]of record
      A,B,H:Integer;Target:TTripoVec3;Rotation:TTripoVec4;Angle:Single;
    end;
  begin
    Depth:=0.065*Max(0.6,Frame.Scale)*EnsureRange(Cheer.Crouch,0,2);
    if not Frame.FootContactsValid then Exit;
    Frame.Offset.Y:=Frame.Offset.Y-Depth-Dance*(0.012+0.022*Sqr(Beat))*Frame.Scale;
    { Transfer body weight over the planted feet, rather than sliding both
      ankles with a waving torso. IK retains their original ground anchors. }
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,Sway*0.034*Frame.Scale));
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,Dance*Beat*0.073*Frame.Scale));
    LowerRoot:=0;
    for I:=0 to 1 do begin
      A:=R.JointIndexByName(Sides[I]+'_Thigh');B:=R.JointIndexByName(Sides[I]+'_Calf');
      H:=R.JointIndexByName(Sides[I]+'_Foot');
      Legs[I].A:=A;Legs[I].B:=B;Legs[I].H:=H;
      if(A<0)or(B<0)or(H<0)then Continue;
      Q:=R.JointWorldRot(H);Target:=V3Sub(Frame.Feet[I].Ankle,Frame.Offset);
      if(Cheer.Flight<=0)and(Abs(Cheer.GroundX)+Abs(Cheer.GroundZ)>0.00001)then begin
        Tilt:=QuatFromTo(V3(0,1,0),V3Norm(V3(-Cheer.GroundX,1,-Cheer.GroundZ)));
        Q:=QuatMul(Tilt,Q);AvatarGaitSole(R,H,F,Heel,Toe);
        Roll:=QuatMul(Q,QuatConj(Mat4ToQuat(R.BindWorld[H])));
        Heel:=QuatRotateV3(Roll,Heel);Toe:=QuatRotateV3(Roll,Toe);
        YH:=Cheer.GroundX*(Frame.Feet[I].Ankle.X+Heel.X)+Cheer.GroundZ*(Frame.Feet[I].Ankle.Z+Heel.Z)-Heel.Y;
        YT:=Cheer.GroundX*(Frame.Feet[I].Ankle.X+Toe.X)+Cheer.GroundZ*(Frame.Feet[I].Ankle.Z+Toe.Z)-Toe.Y;
        Target.Y:=Max(YH,YT)-Frame.Offset.Y;
      end;
      FootSide:=1-2*I;
      Tap:=Sqr(Max(0.0,-FootSide*Beat));
      if Dance>0 then begin
        D:=V3Scale(L,-FootSide*0.066*Frame.Scale*Dance*Tap);
        TapLift:=0.029*Frame.Scale*Dance*4*Tap*(1-Tap);
        Target:=V3Add(Target,D);
        Target.Y:=Target.Y+TapLift+Cheer.GroundX*D.X+Cheer.GroundZ*D.Z;
        if TapLift>0.001 then Frame.Feet[I].Stance:=False;
      end;
      Angle:=DegToRad(18*Cheer.ToeRoll);
      if Cheer.Flight>0 then begin
        { Once airborne, release the old ground anchors. Both knees relax
          and the ankles plantarflex; the root follows the ballistic arc. }
        Target:=V3Add(Target,V3Scale(F,-0.024*Cheer.Flight*Frame.Scale));
        Target.Y:=Target.Y+0.035*Cheer.Flight*Frame.Scale;
        Angle:=Angle+DegToRad(14*Cheer.Flight);
        Frame.Feet[I].Stance:=False;
      end;
      Roll:=QuatFromAxisAngle(L.X,L.Y,L.Z,Angle);
      if(Cheer.Flight<=0)and(Angle>0.0001)then begin
        AvatarGaitSole(R,H,F,Heel,Toe);
        { The sole offsets are in bind space. Preserve the ACTUAL world toe
          on a sloped support plane, not the unrotated template toe. }
        Tilt:=QuatMul(Q,QuatConj(Mat4ToQuat(R.BindWorld[H])));
        Toe:=QuatRotateV3(Tilt,Toe);
        Rotated:=QuatRotateV3(Roll,Toe);
        Target:=V3Add(Target,V3Sub(Toe,Rotated));
      end;
      Q:=QuatMul(Roll,Q);
      Legs[I].Target:=Target;Legs[I].Rotation:=Q;Legs[I].Angle:=Angle;
      if Cheer.Flight<=0 then begin
        { A rolled pelvis raises one hip. Keep both planted ankles reachable
          by settling the body's height before either leg is solved; letting
          two-bone IK clamp the target otherwise lifts the support foot. }
        Reach:=V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(A)))+
          V3Len(V3Sub(R.JointBindPos(H),R.JointBindPos(B)))-0.00005;
        D:=V3Sub(R.JointWorldPos(A),Target);Horizontal2:=Sqr(D.X)+Sqr(D.Z);
        if(Reach>0)and(Horizontal2<Sqr(Reach))and(D.Y>0)then
          LowerRoot:=Max(LowerRoot,D.Y-Sqrt(Sqr(Reach)-Horizontal2));
      end;
    end;
    Frame.Offset.Y:=Frame.Offset.Y-LowerRoot;
    for I:=0 to 1 do begin
      A:=Legs[I].A;B:=Legs[I].B;H:=Legs[I].H;
      if(A<0)or(B<0)or(H<0)then Continue;
      Target:=Legs[I].Target;Target.Y:=Target.Y+LowerRoot;
      Pole:=V3Add(F,V3Scale(L,(1-2*I)*0.025));
      R.SolveTwoBone(A,B,H,Target,Pole,False);WorldRotation(H,Legs[I].Rotation);
      Frame.Feet[I].Ankle:=V3Add(R.JointWorldPos(H),Frame.Offset);
      Frame.Feet[I].Pitch:=Frame.Feet[I].Pitch+RadToDeg(Legs[I].Angle);
    end;
    if Cheer.Flight>0 then Frame.FootContactsValid:=False;
  end;
begin
  if R=nil then Exit;
  F:=Frame.Forward;L:=Frame.Lateral;
  if Cheer.Jump>0.00001 then begin
    Frame.ActionDynamics:=True;Frame.ActionAmount:=Cheer.Jump;
    Frame.ActionSupport:=Ord(not Cheer.Airborne);
    Frame.VerticalVelocity:=Cheer.VerticalVelocity*Max(0.6,Frame.Scale);
    Frame.VerticalAcceleration:=Cheer.VerticalAcceleration*Max(0.6,Frame.Scale);
  end;
  W:=EnsureRange(Cheer.Wave,0,1);Lean:=EnsureRange(Cheer.Lean,0,1);
  Rest:=EnsureRange(Cheer.Rest,0,1)*(1-EnsureRange(Cheer.Jump,0,1));
  Chat:=EnsureRange(Cheer.Conversation,0,1)*Rest*(1-W);
  Sway:=Rest*(0.65*Sin(Cheer.Phase*0.71)+0.35*Sin(Cheer.Phase*0.27+1.3));
  Dance:=EnsureRange(Cheer.Dance,0,1);Beat:=Sin(Cheer.Phase*2*Pi*0.76);
  Turn('Pelvis',F,-Sway*2.2-Dance*Beat*4);
  if Dance>0 then begin
    Turn('Spine02',V3(0,1,0),Dance*Sin(Cheer.Phase*2*Pi*0.76-0.35)*5);
    Turn('Spine01',F,Dance*Beat*2.4);
  end;
  Turn('Spine01',F,Sway*1.1+Cheer.Side*W*1.5);
  Turn('Spine01',V3(0,1,0),Cheer.ConversationSide*Chat*12);
  Turn('Spine02',V3(0,1,0),Cheer.Side*W*3.5+Cheer.ConversationSide*Chat*15);
  Turn('NeckTwist01',V3(0,1,0),Cheer.ConversationSide*Chat*16);
  Bend('Waist',Lean*3);Bend('Spine01',Lean*4+W*1.5);Bend('Spine02',Lean*3);
  Bend('NeckTwist01',-Lean*3+Rest*0.8*Sin(Cheer.Phase*0.43));
  SupportLegs;
  if W>0.001 then begin
    if Cheer.Side>=0 then Arm('L',1,W)else Arm('R',-1,W);
    if Cheer.Jump>0.01 then begin
      if Cheer.Side>=0 then Arm('R',-1,W*(0.32+0.38*Cheer.Flight))
      else Arm('L',1,W*(0.32+0.38*Cheer.Flight));
    end;
    R.ApplyHandGrip(0.16+0.08*Sin(Cheer.Phase*1.4),0.18-0.07*Sin(Cheer.Phase*1.1));
  end;
  if Dance>0.001 then begin Arm('L',1,Dance,agDance);Arm('R',-1,Dance,agDance) end;
  if Chat>0.001 then begin
    if Cheer.ConversationSide>=0 then Arm('L',1,Chat,agTalk)else Arm('R',-1,Chat,agTalk);
    Bend('NeckTwist01',Chat*1.8*Sin(Cheer.Phase*2.1));
  end;
  { Every changed branch has already been propagated, including the grip. }
end;
end.

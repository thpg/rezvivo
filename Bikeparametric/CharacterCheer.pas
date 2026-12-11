unit CharacterCheer;
{$mode objfpc}{$H+}
interface
uses TripoRig,AvatarGait;
type
  TWaitingPose=(wpEasy,wpClasp,wpHip,wpFold,wpLookout,wpPhone,wpFlag);
  TWaveStyle=(wsArc,wsClose,wsSweep);
  THandItem=(hiNone,hiPhone,hiFlag);
  THandSocket=record
    Position,Front,Up:TTripoVec3;
    Valid:Boolean;
  end;
  TCharacterCheer=record
    WaitingPose:TWaitingPose;
    WaveStyle:TWaveStyle;
    Wave,Lean,Jump,Crouch,Phase,Side,Flight,ToeRoll,Rest,GroundX,GroundZ:Single;
    VerticalVelocity,VerticalAcceleration:Single;
    Conversation,ConversationSide,Dance,Clap,LookYaw,EyeYaw,LookPitch:Single;
    Stagger,StanceWidth,SupportSide:Single;
    FootYaw,StepLift,StepX,StepZ:array[0..1] of Single;
    Airborne:Boolean;
  end;
function HandItemFor(Pose:TWaitingPose):THandItem;
function HandSocket(R:TTripoRig;const Gesture:TCharacterCheer):THandSocket;
procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
implementation
uses Math,CastleVectors,RiderHandGrip;
function HandItemFor(Pose:TWaitingPose):THandItem;
begin
  case Pose of
    wpPhone:Result:=hiPhone;
    wpFlag:Result:=hiFlag;
    else Result:=hiNone;
  end;
end;

function HandSocket(R:TTripoRig;const Gesture:TCharacterCheer):THandSocket;
var H,I,K:Integer;Prefix:string;Side:Single;Fingers,Palm,Across,Knuckles:TTripoVec3;
begin
  Result:=Default(THandSocket);
  if (R=nil) or (HandItemFor(Gesture.WaitingPose)=hiNone) then Exit;
  if Gesture.Side>=0 then begin Prefix:='L_';Side:=1 end else begin Prefix:='R_';Side:=-1 end;
  H:=R.JointIndexByName(Prefix+'Hand');I:=R.JointIndexByName(Prefix+'Index1');K:=R.JointIndexByName(Prefix+'Little1');
  if (H<0) or (I<0) or (K<0) then Exit;
  Knuckles:=V3Scale(V3Add(R.JointWorldPos(I),R.JointWorldPos(K)),0.5);
  Fingers:=V3Norm(V3Sub(Knuckles,R.JointWorldPos(H)));
  Across:=V3Norm(V3Sub(R.JointWorldPos(I),R.JointWorldPos(K)));
  Palm:=V3Scale(V3Norm(V3Cross(Fingers,Across)),Side);
  if Gesture.WaitingPose=wpPhone then begin
    { Fingers wrap across the back; the long edge rises toward the thumb. }
    Result.Up:=V3Norm(V3Add(V3Scale(Fingers,0.60),V3Scale(Across,0.80)));
    Result.Front:=Palm;
    Result.Position:=V3Add(Knuckles,V3Add(V3Scale(Palm,0.015),V3Add(V3Scale(Fingers,0.009),V3Scale(Across,0.014))));
  end else begin
    Result.Up:=Across;Result.Front:=V3Scale(Fingers,Side);
    Result.Position:=V3Add(Knuckles,V3Scale(Palm,0.023));
  end;
  Result.Valid:=True;
end;
function MixPoint(const A,B:TTripoVec3;Amount:Single):TTripoVec3;inline;
begin Result:=V3Add(A,V3Scale(V3Sub(B,A),Amount)) end;

procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
type TArmGesture=(agRest,agWave,agTalk,agDance,agCounter,agClap);
var F,L,Chest:TTripoVec3;W,Lean,Rest,Sway,Chat,Dance,Beat,Attention,Shade,FrontClearance:Single;
  LeftShoulder,RightShoulder:Integer;GripR,GripL,Clap,Contact,Tap,Look:Single;
  function BodyPoint(X,Y,Z:Single):TTripoVec3;
  begin
    Result:=V3Add(Chest,V3Scale(V3Add(V3Scale(L,X),V3Scale(F,Z)),Frame.Scale));
    Result.Y:=Result.Y+Y*Frame.Scale;
  end;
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
    if Angle=0 then Exit;J:=R.JointIndexByName(Name);if J<0 then Exit;
    WorldRotation(J,QuatMul(QuatFromAxisAngle(L.X,L.Y,L.Z,DegToRad(Angle)),R.JointWorldRot(J)));
  end;
  procedure Turn(const Name:string;const Axis:TTripoVec3;Angle:Single);
  var J:Integer;
  begin
    if Angle=0 then Exit;J:=R.JointIndexByName(Name);if J<0 then Exit;
    WorldRotation(J,QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,DegToRad(Angle)),R.JointWorldRot(J)));
  end;
  procedure Arm(const Prefix:string;Sign,Amount:Single;Gesture:TArmGesture);
  var A,B,H,C:Integer;S,E,T,Old,OldElbow,Axis,Clavicle,Direction:TTripoVec3;
    LA,LB,Wave,Lift,Elevation,Protraction,Idle,HandWeight,Width,Osc:Single;
    BaseHand,BaseElbow,DesiredF,DesiredPalm,LocalF,LocalPalm:TTripoVec3;
    Q:TTripoVec4;HandFrame:TRiderGripFrame;Lead:Boolean;
    Phone:THandSocket;Tip,Touch:TTripoVec3;FingerEnd:Integer;
  begin
    Lead:=(Sign>0)=(Cheer.Side>=0);
    Idle:=Rest;
    case Cheer.WaitingPose of
      wpEasy:Idle:=0;
      wpHip,wpFlag:if not Lead then Idle:=0;
      wpLookout:if Lead then Idle:=Idle*Shade else Idle:=0;
      wpPhone:if not Lead then Idle:=Idle*Tap*(1-W)*(1-Dance);
    end;
    { Check relaxed hands against the fitted hip even when the base standing
      pose supplies the whole arm. Only solve IK if clearance is needed. }
    A:=R.JointIndexByName(Prefix+'_Upperarm');B:=R.JointIndexByName(Prefix+'_Forearm');
    H:=R.JointIndexByName(Prefix+'_Hand');if(A<0)or(B<0)or(H<0)then Exit;
    LA:=V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(A)));
    LB:=V3Len(V3Sub(R.JointBindPos(H),R.JointBindPos(B)));
    S:=R.JointWorldPos(A);Old:=R.JointWorldPos(H);
    OldElbow:=R.JointWorldPos(B);
    Width:=Abs(V3Dot(V3Sub(S,Chest),L))/Max(0.5,Frame.Scale);
    if (Idle<0.001) and (Amount<0.001) then begin
      Protraction:=Max(Width+0.028,R.ClothingRadiusX+0.024)
        -Sign*V3Dot(V3Sub(Old,Chest),L)/Frame.Scale;
      if (Rest<0.001) or (Protraction<=0) then Exit;
      T:=V3Add(Old,V3Scale(L,Sign*Min(Protraction,0.09)*Frame.Scale*Rest));
      E:=V3Add(OldElbow,V3Scale(L,Sign*0.022*Frame.Scale*Rest));
      R.SolveTwoBone(A,B,H,T,V3Sub(E,S),False);
      Exit;
    end;
    Wave:=Sin(Cheer.Phase*2*Pi+Sign*0.4+0.56*Sin(Cheer.Phase*1.17))*(0.76+0.24*Sin(Cheer.Phase*1.61));Osc:=Sin(Cheer.Phase*1.83);
    E:=OldElbow;T:=Old;HandWeight:=0;
    DesiredF:=F;DesiredPalm:=V3(0,-1,0);
    if Idle>0.001 then begin
      E:=BodyPoint(Sign*(Width+0.045),-0.26,0.055);
      case Cheer.WaitingPose of
        wpClasp:begin
          T:=BodyPoint(Sign*0.080,-0.355+0.012*Ord(Lead),FrontClearance+0.023*Ord(Lead));
          DesiredF:=V3Add(V3Scale(L,-Sign),V3Scale(F,0.18));DesiredF.Y:=-0.20;
          DesiredPalm:=V3Add(V3Scale(F,-0.55),V3(0,-0.8,0));HandWeight:=Idle;
        end;
        wpHip:begin
          T:=BodyPoint(Sign*(Width+0.022),-0.34,0.045);
          E:=BodyPoint(Sign*(Width+0.16),-0.20,-0.055);
          DesiredF:=V3Add(V3Scale(F,0.30),V3(0,-1,0));DesiredPalm:=V3Scale(L,-Sign);HandWeight:=Idle;
        end;
        wpFold:begin
          E:=BodyPoint(Sign*(Width+0.022),-0.255,0.12);
          if Lead then begin
            T:=BodyPoint(-Sign*Width*0.53,-0.19,FrontClearance+0.024);
            DesiredPalm:=V3Scale(F,-1);
          end else begin
            { Tuck the lower hand under the other arm, below the upper wrist. }
            T:=BodyPoint(-Sign*Width*0.29,-0.277,FrontClearance+0.011);
            DesiredPalm:=V3Add(V3Scale(F,-0.55),V3(0,0.84,0));
          end;
          DesiredF:=V3Scale(L,-Sign);DesiredF.Y:=0.17;HandWeight:=Idle;
        end;
        wpLookout:begin
          E:=BodyPoint(Sign*(Width+0.13),-0.045,0.12);T:=BodyPoint(Sign*0.105,0.21,0.14);
          FingerEnd:=R.JointIndexByName('Face_EyeL');
          if FingerEnd>=0 then begin
            T:=R.JointWorldPos(FingerEnd);
            T:=V3Add(T,V3Scale(L,(Sign*0.103-V3Dot(V3Sub(T,Chest),L)/Frame.Scale)*Frame.Scale));
            T:=V3Add(T,V3Scale(F,0.052*Frame.Scale));T.Y:=T.Y+0.060*Frame.Scale;
          end;
          DesiredF:=V3Scale(L,-Sign);DesiredPalm:=V3(0,-1,0);HandWeight:=Idle;
        end;
        wpPhone:begin
          if Lead then begin
            T:=BodyPoint(Sign*0.098,-0.16+0.028*Attention,FrontClearance+0.10);
            DesiredF:=V3Add(V3(0,0.88,0),V3Scale(F,0.47));
            DesiredPalm:=V3Add(V3Scale(F,-0.88),V3(0,0.47,0));
          end else begin
            Phone:=HandSocket(R,Cheer);
            DesiredF:=V3Norm(V3Add(V3Scale(L,-Sign*0.69),V3Add(V3Scale(F,0.62),V3(0,0.37,0))));
            DesiredPalm:=V3Norm(V3Add(V3(0,-0.68,0),V3Scale(F,0.60)));
            T:=BodyPoint(Sign*0.035,-0.19,FrontClearance+0.065);
            FingerEnd:=R.JointIndexByName(Prefix+'_Index3');
            if Phone.Valid and (FingerEnd>=0) then begin
              Touch:=V3Add(Phone.Position,V3Add(V3Scale(Phone.Front,(0.013+0.012*(1-Osc))*Frame.Scale),
                V3Scale(Phone.Up,(0.045+0.012*Osc)*Frame.Scale)));
              Tip:=V3Sub(R.JointBindPos(FingerEnd),R.JointBindPos(H));
              T:=V3Sub(Touch,V3Scale(DesiredF,V3Len(Tip)+0.013*Frame.Scale));
            end;
            E:=BodyPoint(Sign*(Width+0.024),-0.235,0.065);
          end;
          HandWeight:=Idle;
        end;
        wpFlag:begin
          T:=BodyPoint(Sign*(Width+0.075),-0.245,0.21);
          DesiredF:=F;DesiredPalm:=V3Scale(L,-Sign);HandWeight:=Idle;
        end;
        else ;
      end;
    end;
    BaseHand:=MixPoint(Old,T,Idle);BaseElbow:=MixPoint(OldElbow,E,Idle);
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
      if Lead and (Cheer.WaitingPose=wpPhone) then begin
        { Film the approaching rider with a smaller wrist excursion. }
        E:=BodyPoint(Sign*(Width+0.09),-0.115,0.17);
        T:=BodyPoint(Sign*(0.16+Wave*0.038),0.075+Lift*0.037,FrontClearance+0.18);
      end else if Lead and (Cheer.WaitingPose=wpFlag) then begin
        E:=BodyPoint(Sign*(Width+0.17),-0.12+0.07*Lift,0.12);
        T:=BodyPoint(Sign*(Width+0.15+0.095*Wave),0.045+0.06*Lift,0.26);
      end else if Cheer.WaveStyle=wsClose then begin
        E:=BodyPoint(Sign*(Width+0.07),-0.18,0.125);
        T:=BodyPoint(Sign*(Width+0.07+0.046*Wave),0.042,0.24);
      end else if Cheer.WaveStyle=wsSweep then begin
        T:=V3Add(T,V3Scale(L,Sign*0.072*Sin(Cheer.Phase*Pi)));
        T.Y:=T.Y-0.055*(1-Lift);
      end;
      if not (Cheer.WaitingPose in [wpPhone,wpFlag]) then begin
        DesiredF:=V3Norm(V3Add(V3(0,0.94,0),V3Add(V3Scale(L,Sign*0.27*Wave),V3Scale(F,0.20))));
        DesiredPalm:=V3Add(F,V3Scale(L,Sign*0.26*Wave));HandWeight:=Amount*0.83;
      end;
    end else if Gesture=agClap then begin
      { Wrist separation allows for the heel of each palm; fingers overlap obliquely. }
      E:=BodyPoint(Sign*(Width+0.073+0.043*(1-Contact)),-0.210,0.105);
      T:=BodyPoint(Sign*(0.032+0.136*(1-Contact)),-0.155+Sign*0.006+0.014*Contact,
        FrontClearance+0.082+Sign*0.008);
      DesiredF:=V3Norm(V3Add(V3(0,0.78,0),V3Add(V3Scale(F,0.58),V3Scale(L,-Sign*0.22))));
      DesiredPalm:=V3Add(V3Scale(L,-Sign),V3Scale(F,-Sign*0.18));HandWeight:=Amount;
    end else if Gesture=agCounter then begin
      E:=BodyPoint(Sign*(Width+0.035),-0.235,-0.022);
      T:=BodyPoint(Sign*Max(Width+0.026,R.ClothingRadiusX+0.024),-0.38+0.027*Osc,0.10+0.027*Wave);
    end else if Gesture=agDance then begin
      E:=V3Add(S,V3Add(V3Scale(L,Sign*LA*0.36),V3Scale(F,LA*(0.22-Sign*Beat*0.12))));
      E.Y:=E.Y-LA*0.85;
      T:=V3Add(E,V3Add(V3Scale(L,-Sign*LB*0.23),V3Scale(F,LB*(0.70-Sign*Beat*0.15))));
      T.Y:=T.Y+LB*(0.23+Sign*Beat*0.21);
    end else if Gesture=agTalk then begin
      E:=V3Add(S,V3Add(V3Scale(L,Sign*LA*0.40),V3Scale(F,LA*0.22)));
      E.Y:=E.Y-LA*0.75;
      T:=V3Add(E,V3Add(V3Scale(F,LB*(0.65+0.12*Sin(Cheer.Phase*1.8))),
        V3Scale(L,Sign*LB*(0.10+0.10*Sin(Cheer.Phase*1.3)))));
      T.Y:=T.Y+LB*(0.23+0.12*Sin(Cheer.Phase*1.5));
    end;
    T:=MixPoint(BaseHand,T,Amount);
    E:=MixPoint(BaseElbow,E,Amount);
    { Define the hand target on the thorax first. The clavicle shares real
      upper-arm elevation. A low conversational reach needs protraction
      but almost no lift; it should not shrug like an overhead wave. }
    C:=R.JointIndexByName(Prefix+'_Clavicle');
    if C>=0 then begin
      Direction:=V3Norm(V3Sub(E,S));
      Elevation:=Max(Idle,Amount)*EnsureRange((ArcSin(EnsureRange(Direction.Y,-1.0,1.0))
        +DegToRad(55))*0.20,0.0,DegToRad(18));
      Protraction:=Max(Idle,Amount)*DegToRad(11)*Max(0.0,V3Dot(Direction,F));
      Clavicle:=V3Norm(V3Sub(S,R.JointWorldPos(C)));
      Axis:=V3Norm(V3Cross(Clavicle,V3(0,1,0)));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Elevation),R.JointWorldRot(C));
      Axis:=V3Norm(V3Cross(Clavicle,F));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Protraction),Q);
      WorldRotation(C,Q);
    end;
    R.SolveTwoBone(A,B,H,T,V3Sub(E,R.JointWorldPos(A)),False);
    Q:=R.JointWorldRot(H);
    if Lead and (Cheer.WaitingPose in [wpPhone,wpFlag]) then begin
      if Cheer.WaitingPose=wpPhone then begin
        DesiredF:=V3Norm(V3Add(V3Scale(L,-Sign*0.73),V3Add(V3(0,0.65,0),V3Scale(F,0.29-0.22*Amount))));
        DesiredPalm:=V3Add(V3Scale(F,-1),V3(0,0.42-0.30*Amount,0));
      end else begin
        DesiredF:=F;DesiredPalm:=V3Add(V3Scale(L,-Sign),V3(0,0.36*Wave*Amount,0));
      end;
      HandWeight:=Max(Idle,Amount);
    end else if not (Gesture in [agClap,agWave]) then HandWeight:=HandWeight*(1-Amount);
    if HandWeight>0.001 then begin
      RiderHandAxes(R,Ord(Sign>0),LocalF,LocalPalm);
      HandFrame.Forward:=Vector3(DesiredF.X,DesiredF.Y,DesiredF.Z);
      HandFrame.Palm:=Vector3(DesiredPalm.X,DesiredPalm.Y,DesiredPalm.Z);
      HandFrame.Weight:=HandWeight;
      Q:=RiderGripOrientation(Q,V3Sub(R.JointWorldPos(H),R.JointWorldPos(B)),
        LocalF,LocalPalm,HandFrame,0,1,Ord(Sign>0));
    end;
    if Gesture=agWave then
      Q:=QuatMul(QuatFromAxisAngle(F.X,F.Y,F.Z,DegToRad(Wave*9*Amount)),Q);
    WorldRotation(H,Q);R.DistributeForearmTwist(Prefix+'_');
  end;
  procedure PoseArm(const Prefix:string;Sign:Single);
  var Lead:Boolean;
  begin
    Lead:=(Sign>0)=(Cheer.Side>=0);
    if Clap>0.001 then Arm(Prefix,Sign,Clap,agClap)
    else if Dance>0.001 then Arm(Prefix,Sign,Dance,agDance)
    else if Lead and (W>0.001) then Arm(Prefix,Sign,W,agWave)
    else if (Cheer.Jump>0.01) and (W>0.001) then Arm(Prefix,Sign,W*(0.32+0.38*Cheer.Flight),agWave)
    else if W>0.001 then Arm(Prefix,Sign,W*(0.56+0.18*Sin(Cheer.Phase*1.3)),agCounter)
    else if (Chat>0.001) and ((Sign>0)=(Cheer.ConversationSide>=0)) and
      not (Lead and (HandItemFor(Cheer.WaitingPose)<>hiNone)) then Arm(Prefix,Sign,Chat,agTalk)
    else Arm(Prefix,Sign,0,agRest);
  end;
  procedure TouchScreen(const Prefix:string;Weight:Single);
  var A,B,H,I2,I3:Integer;Socket:THandSocket;Q:TTripoVec4;Pad,Tip,Target,Axis,E:TTripoVec3;
  begin
    if Weight<0.01 then Exit;
    Socket:=HandSocket(R,Cheer);if not Socket.Valid then Exit;
    A:=R.JointIndexByName(Prefix+'_Upperarm');B:=R.JointIndexByName(Prefix+'_Forearm');
    H:=R.JointIndexByName(Prefix+'_Hand');I2:=R.JointIndexByName(Prefix+'_Index2');I3:=R.JointIndexByName(Prefix+'_Index3');
    if (A<0) or (B<0) or (H<0) or (I2<0) or (I3<0) then Exit;
    Axis:=V3Norm(V3Sub(R.JointWorldPos(I3),R.JointWorldPos(I2)));
    Tip:=V3Add(R.JointWorldPos(I3),V3Scale(Axis,0.014*Frame.Scale));
    Pad:=V3Add(Socket.Position,V3Add(V3Scale(Socket.Up,(0.027+0.012*Sin(Cheer.Phase*1.83))*Frame.Scale),
      V3Scale(Socket.Front,(0.010+0.008*Sqr(Sin(Cheer.Phase*2.7)))*Frame.Scale)));
    Target:=V3Add(R.JointWorldPos(H),V3Scale(V3Sub(Pad,Tip),Weight));
    Q:=R.JointWorldRot(H);E:=V3Sub(R.JointWorldPos(B),R.JointWorldPos(A));
    R.SolveTwoBone(A,B,H,Target,E,False);WorldRotation(H,Q);R.DistributeForearmTwist(Prefix+'_');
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
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,(Sway*0.034+Cheer.SupportSide*Rest*0.027+
      (Cheer.StepLift[1]-Cheer.StepLift[0])*0.042)*Frame.Scale));
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,Dance*Beat*0.073*Frame.Scale));
    LowerRoot:=0;
    for I:=0 to 1 do begin
      A:=R.JointIndexByName(Sides[I]+'_Thigh');B:=R.JointIndexByName(Sides[I]+'_Calf');
      H:=R.JointIndexByName(Sides[I]+'_Foot');
      Legs[I].A:=A;Legs[I].B:=B;Legs[I].H:=H;
      if(A<0)or(B<0)or(H<0)then Continue;
      Q:=R.JointWorldRot(H);Target:=V3Sub(Frame.Feet[I].Ankle,Frame.Offset);
      FootSide:=1-2*I;
      if Abs(Cheer.FootYaw[I])+Cheer.StepLift[I]+Abs(Cheer.Stagger)+Cheer.StanceWidth>0.00001 then begin
        D:=V3Add(Frame.Feet[I].Ankle,V3Scale(V3Add(V3Scale(F,Cheer.Stagger),
          V3Scale(L,Cheer.StanceWidth)),FootSide*Rest*Frame.Scale));
        Tilt:=QuatFromAxisAngle(0,1,0,Cheer.FootYaw[I]);
        D:=QuatRotateV3(Tilt,D);Target.X:=D.X-Frame.Offset.X;Target.Z:=D.Z-Frame.Offset.Z;
        Q:=QuatMul(QuatMul(Tilt,QuatFromAxisAngle(0,1,0,FootSide*Rest*Cheer.StanceWidth*2.6)),Q);
      end;
      Target.X:=Target.X+Cheer.StepX[I]*Frame.Scale;
      Target.Z:=Target.Z+Cheer.StepZ[I]*Frame.Scale;
      if(Cheer.Flight<=0)and(Abs(Cheer.GroundX)+Abs(Cheer.GroundZ)>0.00001)then begin
        Tilt:=QuatFromTo(V3(0,1,0),V3Norm(V3(-Cheer.GroundX,1,-Cheer.GroundZ)));
        Q:=QuatMul(Tilt,Q);AvatarGaitSole(R,H,F,Heel,Toe);
        Roll:=QuatMul(Q,QuatConj(Mat4ToQuat(R.BindWorld[H])));
        Heel:=QuatRotateV3(Roll,Heel);Toe:=QuatRotateV3(Roll,Toe);
        YH:=Cheer.GroundX*(Target.X+Frame.Offset.X+Heel.X)+Cheer.GroundZ*(Target.Z+Frame.Offset.Z+Heel.Z)-Heel.Y;
        YT:=Cheer.GroundX*(Target.X+Frame.Offset.X+Toe.X)+Cheer.GroundZ*(Target.Z+Frame.Offset.Z+Toe.Z)-Toe.Y;
        Target.Y:=Max(YH,YT)-Frame.Offset.Y;
      end;
      if Cheer.StepLift[I]>0 then begin
        Target.Y:=Target.Y+0.047*Frame.Scale*Cheer.StepLift[I];
        Frame.Feet[I].Stance:=False;
      end;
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
      Target.X:=Target.X+Cheer.StepX[I]*Frame.Scale;
      Target.Z:=Target.Z+Cheer.StepZ[I]*Frame.Scale;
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
  Clap:=EnsureRange(Cheer.Clap,0,1);
  Contact:=0.5+0.5*Cos(Cheer.Phase*11.5+0.55*Sin(Cheer.Phase*1.32));
  Contact:=EnsureRange((Contact-0.12)/0.81,0,1);
  Contact:=Contact*Contact*(3-2*Contact)*(1-2.8*Max(0.0,Sin(Cheer.Phase*1.6)-0.81));
  Attention:=0.55+0.45*Sin(0.68*Cheer.Phase);
  Tap:=EnsureRange(2.4*(Attention-0.31),0,1);Tap:=Tap*Tap*(3-2*Tap);
  Look:=RadToDeg(Cheer.LookYaw)*0.85;
  Shade:=EnsureRange(1.6*Sin(Cheer.Phase*0.55)-0.15,0,1);
  Shade:=Shade*Shade*(3-2*Shade);
  if Cheer.WaitingPose=wpPhone then Chat:=Chat*(1-Attention)*0.30;
  if Cheer.WaitingPose in [wpHip,wpFold] then Sway:=0.62*Sway+0.38*Rest*Cheer.Side;
  Turn('Pelvis',F,-Sway*2.2-Dance*Beat*4-Cheer.SupportSide*Rest*2.3);
  Turn('Spine01',V3(0,1,0),Look*0.13);
  Turn('Spine02',V3(0,1,0),Look*0.20);
  Turn('NeckTwist01',V3(0,1,0),Look*0.44);
  Turn('Head',V3(0,1,0),Look*0.23);
  Bend('Spine02',Clap*(1.5+1.7*Contact));
  if Dance>0 then begin
    Turn('Spine02',V3(0,1,0),Dance*Sin(Cheer.Phase*2*Pi*0.76-0.35)*5);
    Turn('Spine01',F,Dance*Beat*2.4);
  end;
  Turn('Spine01',F,Sway*1.1+Cheer.Side*W*1.5);
  Turn('Spine01',V3(0,1,0),Cheer.ConversationSide*Chat*12);
  Turn('Spine02',V3(0,1,0),Cheer.Side*W*3.5+Cheer.ConversationSide*Chat*15);
  Turn('NeckTwist01',V3(0,1,0),Cheer.ConversationSide*Chat*16);
  Bend('Waist',Lean*3);Bend('Spine01',Lean*4+W*1.5);Bend('Spine02',Lean*3);
  Bend('NeckTwist01',-Lean*3+Rest*0.8*Sin(Cheer.Phase*0.43)+RadToDeg(Cheer.LookPitch)*0.65);
  Bend('Head',RadToDeg(Cheer.LookPitch)*0.15);
  if Cheer.WaitingPose=wpPhone then begin
    Bend('Spine02',Rest*(1-W)*(1-Dance)*(3+3*Attention));
    Bend('NeckTwist01',Rest*(1-W)*(1-Dance)*(9+12*Attention));
  end else if Cheer.WaitingPose=wpLookout then
    Turn('NeckTwist01',V3(0,1,0),12*Rest*(1-W)*Shade*Sin(Cheer.Phase*0.90));
  if ((Rest>0.001) and (Frame.Amount<0.02)) or (W>0.001) or (Dance>0.001) or (Cheer.Flight>0) then SupportLegs;
  LeftShoulder:=R.JointIndexByName('L_Upperarm');RightShoulder:=R.JointIndexByName('R_Upperarm');
  if (LeftShoulder<0) or (RightShoulder<0) then Exit;
  Chest:=V3Scale(V3Add(R.JointWorldPos(LeftShoulder),R.JointWorldPos(RightShoulder)),0.5);
  FrontClearance:=Max(0.18,R.ClothingRadiusZ+0.050);
  if Cheer.Side>=0 then begin PoseArm('L',1);PoseArm('R',-1) end
  else begin PoseArm('R',-1);PoseArm('L',1) end;
  if Chat>0.001 then Bend('NeckTwist01',Chat*1.8*Sin(Cheer.Phase*2.1));
  if (W>0.001) or (Clap>0.001) or (HandItemFor(Cheer.WaitingPose)<>hiNone) or
    ((Cheer.WaitingPose=wpFold) and (Rest>0.001)) then begin
    GripR:=0.15+W*0.055*Sin(Cheer.Phase*1.4)+Rest*(1-W)*Ord(Cheer.WaitingPose=wpFold)*0.17;
    GripL:=0.15-W*0.055*Sin(Cheer.Phase*1.1)+Rest*(1-W)*Ord(Cheer.WaitingPose=wpFold)*0.17;
    if Cheer.WaitingPose=wpPhone then begin
      if Cheer.Side>=0 then begin
        R.PoseFingers('L_',0.82,0.32,0.48,0.60,0.72);
        R.PoseFingers('R_',0.25,0.21-0.18*Tap,0.39,0.47,0.50);
        TouchScreen('R',Tap*(1-W)*(1-Dance)*Rest);
      end else begin
        R.PoseFingers('R_',0.82,0.32,0.48,0.60,0.72);
        R.PoseFingers('L_',0.25,0.21-0.18*Tap,0.39,0.47,0.50);
        TouchScreen('L',Tap*(1-W)*(1-Dance)*Rest);
      end;
    end else begin
      if Cheer.WaitingPose=wpFlag then begin
        if Cheer.Side>=0 then GripL:=0.84 else GripR:=0.84;
      end;
      R.PoseFingers('R_',GripR*0.76,GripR*0.78,GripR,GripR*1.04,GripR*1.12);
      R.PoseFingers('L_',GripL*0.76,GripL*0.78,GripL,GripL*1.04,GripL*1.12);
    end;
  end;
  { Every changed branch has already been propagated, including the grip. }
end;
end.

unit CharacterCheer;
{$mode objfpc}{$H+}
interface
uses TripoRig,AvatarGait;
type
  TWaitingPose=(wpEasy,wpClasp,wpHip,wpFold,wpLookout,wpPhone,wpFlag);
  TWaveStyle=(wsArc,wsClose,wsSweep,wsPump);
  TRestPosture=(rpStanding,rpSquatting,rpSeated);
  THandItem=(hiNone,hiPhone,hiFlag,hiWatch);
  THandSocket=record
    Position,Front,Up:TTripoVec3;
    Valid:Boolean;
  end;
  TCharacterCheer=record
    WaitingPose:TWaitingPose;
    WaveStyle:TWaveStyle;
    Wave,Lean,Jump,Crouch,Phase,Side,Flight,ToeRoll,Rest,GroundX,GroundZ:Single;
    VerticalVelocity,VerticalAcceleration:Single;
    Conversation,ConversationSide,ConversationHand,Dance,Clap,LookYaw,EyeYaw,LookPitch:Single;
    Speaker,Point,FollowPoint,Nod,PeerYaw,PeerPitch,RiderYaw:Single;
    { Residual cheek lift after a last clap, wave or dance. }
    SmileHold:Single;
    Stagger,StanceWidth,SupportSide:Single;
    { Local time belongs to this reaction, Phase to the independent idle motion.
      A zero duration also supports direct sampling by the pose tools. }
    ActionTime,ActionLength,Tempo,Vigor:Single;
    Squat,Seat,CheckWrist,GroundHand,HeelDraw,FreeHands,ShadeFade:Single;
    FootYaw,StepLift,StepX,StepZ:array[0..1] of Single;
    StepRoll,HeelYaw:array[0..1] of Single;
    StepWeight:Single;
    Turning,Airborne,LeadHand:Boolean;
  end;
function HandItemFor(Pose:TWaitingPose):THandItem;
function HandSocket(R:TTripoRig;const Gesture:TCharacterCheer):THandSocket;
function WatchSocket(R:TTripoRig;Side:Single):THandSocket;
procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
implementation
uses Math,CastleVectors,RiderHandGrip,CharacterRestSupport;
function HandItemFor(Pose:TWaitingPose):THandItem;
begin
  case Pose of
    wpPhone:Result:=hiPhone;
    wpFlag:Result:=hiFlag;
    else Result:=hiNone;
  end;
end;

const
  { The 12 mm shaft and this pose were fitted together against the skinned
    palms and fingertips. Keep the two hand bases orthonormal: the visible
    pole and the moving cloth must share the same axis. }
  FlagFingers:TFingerAngles=(
    (62.1,105.6,61.0,-3.5),(81.8,105.3,59.7,-2.7),(80.3,100.1,64.8,0.1),
    (66.9,89.8,54.4,0.6),(12.4,47.3,23.9,32.7));
  { The index rests along the edge, the next fingers curl around it.
    Keep the thumb on the screen side and the little finger at the corner. }
  PhoneFingers:TFingerAngles=(
    (5.74,18.23,36.97,1.95),(6.75,70.02,44.86,-0.70),(8.50,74.91,40.69,-0.24),
    (13.51,40.07,48.15,8.47),(31.0,12.8,3.9,15.8));
  { The leash rests lower in the hand than a straight flag shaft. }
  LeadFingers:TFingerAngles=(
    (71.0,103.0,64.0,-2.0),(82.0,105.0,61.0,-1.7),(83.2,101.5,65.8,0.1),
    (72.0,94.3,58.0,0.3),(19.0,52.4,33.2,35.1));

function HandSocket(R:TTripoRig;const Gesture:TCharacterCheer):THandSocket;
var H,I,K:Integer;Prefix:string;Side:Single;Fingers,Palm,Across,Knuckles:TTripoVec3;
begin
  Result:=Default(THandSocket);
  if (R=nil) or ((HandItemFor(Gesture.WaitingPose)=hiNone) and not Gesture.LeadHand) then Exit;
  if Gesture.Side>=0 then begin Prefix:='L_';Side:=1 end else begin Prefix:='R_';Side:=-1 end;
  H:=R.JointIndexByName(Prefix+'Hand');I:=R.JointIndexByName(Prefix+'Index1');K:=R.JointIndexByName(Prefix+'Little1');
  if (H<0) or (I<0) or (K<0) then Exit;
  Knuckles:=V3Scale(V3Add(R.JointWorldPos(I),R.JointWorldPos(K)),0.5);
  Fingers:=V3Norm(V3Sub(Knuckles,R.JointWorldPos(H)));
  Across:=V3Norm(V3Sub(R.JointWorldPos(I),R.JointWorldPos(K)));
  Palm:=V3Scale(V3Norm(V3Cross(Fingers,Across)),Side);
  Across:=V3Scale(V3Cross(Palm,Fingers),Side);
  if Gesture.WaitingPose=wpPhone then begin
    Result.Front:=V3Norm(V3Add(Palm,V3Add(V3Scale(Fingers,0.017),V3Scale(Across,-0.028))));
    Result.Up:=V3Add(V3Scale(Across,0.96404),V3Scale(Fingers,0.26577));
    Result.Up:=V3Norm(V3Sub(Result.Up,V3Scale(Result.Front,V3Dot(Result.Front,Result.Up))));
    Result.Position:=V3Add(Knuckles,V3Add(V3Scale(Palm,0.0248),
      V3Add(V3Scale(Fingers,0.0152),V3Scale(Across,0.0244))));
  end else begin
    Result.Up:=V3Norm(V3Add(Across,V3Add(V3Scale(Palm,0.005),V3Scale(Fingers,-0.003))));
    Result.Front:=V3Scale(V3Norm(V3Sub(Fingers,V3Scale(Result.Up,V3Dot(Fingers,Result.Up)))),Side);
    Result.Position:=V3Add(Knuckles,V3Add(V3Scale(Palm,0.0225),V3Scale(Fingers,-0.0043)));
  end;
  Result.Valid:=True;
end;

function WatchSocket(R:TTripoRig;Side:Single):THandSocket;
var H,E,I,K:Integer;Prefix:string;Arm,Fingers,Across,Back:TTripoVec3;
begin
  Result:=Default(THandSocket);if R=nil then Exit;
  if Side>=0 then begin Prefix:='L_';Side:=1 end else begin Prefix:='R_';Side:=-1 end;
  H:=R.JointIndexByName(Prefix+'Hand');E:=R.JointIndexByName(Prefix+'Forearm');
  I:=R.JointIndexByName(Prefix+'Index1');K:=R.JointIndexByName(Prefix+'Little1');
  if (H<0) or (E<0) or (I<0) or (K<0) then Exit;
  { Stay on the forearm during wrist flexion. Only the roll comes from
    the hand, so the band cannot travel up the thumb during a wave. }
  Arm:=V3Sub(R.JointWorldPos(H),R.JointWorldPos(E));
  Fingers:=V3Sub(V3Scale(V3Add(R.JointWorldPos(I),R.JointWorldPos(K)),0.5),R.JointWorldPos(H));
  Across:=V3Sub(R.JointWorldPos(I),R.JointWorldPos(K));
  Back:=V3Scale(V3Norm(V3Cross(Fingers,Across)),-Side);
  Result.Up:=V3Norm(Arm);
  Result.Front:=V3Norm(V3Sub(Back,V3Scale(Result.Up,V3Dot(Back,Result.Up))));
  Result.Position:=V3Sub(R.JointWorldPos(H),V3Scale(Arm,0.14));
  Result.Valid:=True;
end;
{$I CharacterRestHands.inc}
{$I CharacterCheerMotion.inc}

function MixPoint(const A,B:TTripoVec3;Amount:Single):TTripoVec3;inline;
begin Result:=V3Add(A,V3Scale(V3Sub(B,A),Amount)) end;

function MixRotation(const A,B:TTripoVec4;Amount:Single):TTripoVec4;inline;
var V:Single;
begin
  V:=Amount;
  if A.X*B.X+A.Y*B.Y+A.Z*B.Z+A.W*B.W<0 then V:=-V;
  Result.X:=(1-Amount)*A.X+V*B.X;Result.Y:=(1-Amount)*A.Y+V*B.Y;
  Result.Z:=(1-Amount)*A.Z+V*B.Z;Result.W:=(1-Amount)*A.W+V*B.W;
  Result:=QuatNormalize(Result);
end;

procedure PoseCharacterCheer(R:TTripoRig;var Frame:TGaitFrame;const Cheer:TCharacterCheer);
type TArmGesture=(agRest,agWave,agTalk,agDance,agCounter,agClap);
var F,L,Chest,ContactF,ContactL,ContactCenter:TTripoVec3;W,Lean,Rest,Sway,Chat,Dance,Beat,Attention,Shade,FrontClearance:Single;
  LowRest,Seat,Brace,Settle,Push,Rock,WristCheck,Speaking,Pointing,WatchRoad,HeadPitch,ToPeer,TalkHand:Single;
  Motion:TCheerMotion;
  Stance,Quiet,Load,RestX,ShoulderTurn:Single;
  FootJoint:array[0..1] of Integer;
  SoleRotation:array[0..1] of TTripoVec4;
  ChestF,ChestL:TTripoVec3;WaistAllowance:Single;
  LeftShoulder,RightShoulder:Integer;GripR,GripL,Clap,Contact,Tap,ScreenReach,Reading,Look,FingerRest,FingerWalk,Grip:Single;
  ScreenPoint:TTripoVec3;
  function ReadingGesture:TTripoVec3;
  { Offsets in metres in the handset frame. Approach, tap, drag, lift,
    then tap at the new location. The glass stays at a fixed depth even
    when a taller spectator holds the same phone. }
  const Period=2*Pi/0.68;
  var T,Press,Side,MoveIn,Slide,MoveOut:Single;
    function Touch(Down,Up:Single):Single;inline;
    begin
      Result:=CheerEase(1+(T-Down)/0.17)*CheerEase(1+(Up-T)/0.21);
    end;
  begin
    T:=Cheer.Phase-Period*Floor(Cheer.Phase/Period);
    if Cheer.Side>=0 then Side:=1 else Side:=-1;
    MoveIn:=CheerEase((T-1.22)/0.48);
    Slide:=CheerEase((T-1.90)/0.61);
    MoveOut:=CheerEase((T-2.67)/0.49);
    Press:=Max(Touch(0.94,1.04),Max(Touch(1.86,2.54),Touch(3.43,3.54)));
    Result:=V3(Side*(0.012-0.008*MoveIn+0.006*Slide+0.005*MoveOut),
      0.048-0.020*MoveIn+0.033*Slide-0.016*MoveOut,0.00855+0.01345*(1-Press));
  end;
  function ScreenTarget(const Socket:THandSocket;Lift:Single):TTripoVec3;inline;
  begin
    Result:=V3Add(Socket.Position,V3Add(V3Scale(V3Cross(Socket.Up,Socket.Front),ScreenPoint.X),
      V3Add(V3Scale(Socket.Up,ScreenPoint.Y),V3Scale(Socket.Front,ScreenPoint.Z+Lift))));
  end;
  function BodyPoint(X,Y,Z:Single):TTripoVec3;
  begin
    Result:=V3Add(Chest,V3Scale(V3Add(V3Scale(L,X),V3Scale(F,Z)),Frame.Scale));
    Result.Y:=Result.Y+Y*Frame.Scale;
  end;
  function ChestPoint(X,Y,Z:Single):TTripoVec3;
  begin
    Result:=V3Add(Chest,V3Scale(V3Add(V3Scale(ChestL,X),V3Scale(ChestF,Z)),Frame.Scale));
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
  procedure PrepareRestSupport;
  var Spine,HipL,HipR:Integer;Q:TTripoVec4;
  begin
    { A hand on a support must follow that support when the head turns.
      Folded arms travel with the shoulders. Hands at the belt follow the
      lower spine, which turns much less than the shoulder line. }
    ContactF:=F;ContactL:=L;ContactCenter:=Chest;
    WaistAllowance:=0;
    { Contact poses are specified in leg-length units. Fingers retain
      their length when hip breadth and leg length vary independently. }
    if (R.WaistSide>0) and (Cheer.WaitingPose<>wpFold) then begin
      HipL:=R.JointIndexByName('L_Thigh');HipR:=R.JointIndexByName('R_Thigh');
      if (HipL>=0) and (HipR>=0) then
        WaistAllowance:=EnsureRange(0.5*V3Len(V3Sub(R.JointBindPos(HipL),
          R.JointBindPos(HipR)))/Max(0.1,Frame.Scale)-0.1075,0.0,0.0265);
    end;
    if Cheer.WaitingPose=wpFold then begin
      ContactL:=V3Norm(V3Sub(R.JointWorldPos(LeftShoulder),R.JointWorldPos(RightShoulder)));
      ContactF:=V3Norm(V3Cross(ContactL,V3(0,1,0)));
    end else begin
      Spine:=R.JointIndexByName('Spine01');
      if Spine<0 then Exit;
      Q:=QuatMul(R.JointWorldRot(Spine),QuatConj(Mat4ToQuat(R.BindWorld[Spine])));
      ContactF:=QuatRotateV3(Q,F);ContactL:=QuatRotateV3(Q,L);
      ContactCenter:=V3Sub(R.JointWorldPos(Spine),V3Scale(ContactF,0.019*Frame.Scale));
      ContactCenter.Y:=Chest.Y;
    end;
  end;
  procedure Arm(const Prefix:string;Sign,Amount:Single;Gesture:TArmGesture);
  var Transfer,SoftSpan,Limit,Over:Single;
    A,B,H,C:Integer;S,E,T,Old,OldElbow,Axis,Clavicle,Direction:TTripoVec3;
    LA,LB,Wave,Lift,Elevation,Protraction,Idle,HandWeight,Width:Single;
    BaseHand,BaseElbow,DesiredF,DesiredPalm,LocalF,LocalPalm,Knee:TTripoVec3;
    Q,RestGoal,ActiveGoal,MidGoal:TTripoVec4;HandFrame:TRiderGripFrame;Lead,Held,Calling:Boolean;
    FreeHand,FreeElbow,RestF,RestPalm,HeadL,HeadF,HeadUp:TTripoVec3;
    Strength,Relaxed,OpenArm,Reach,GripWeight,IdleWeight,PlantAmount:Single;
    Phone:THandSocket;Tip,Touch,Plant:TTripoVec3;FingerEnd:Integer;
    Support:PRestHand;Flank,Hem,Padding,BendLimit:Single;
    Travel,HandSide,Opening,CommonX,LoadArm:Single;
    procedure LoweredArm;
    var Pressure,Drift,UpperPitch,ForePitch,Spread,Roll,Pitch,ReachBias,Follow,Margin:Single;
    begin
      { Support transfers lead at the shoulder. The forearm follows more
        slowly and the wrist hangs below it. Use the existing idle clock
        so pausing or sampling a pose never needs a previous frame. }
      Pressure:=Sign*(0.63*Cheer.SupportSide+0.37*Motion.Shift);
      Pressure:=Pressure+(Sign*Motion.Support-Pressure)*Quiet;
      Drift:=Sin(1.37*Cheer.Phase+Sign*1.17+0.58*Motion.Shift);
      ReachBias:=LooseArmProportion(LA,LB,Frame.Scale);
      Follow:=Sin(1.37*Cheer.Phase+Sign*1.17-0.54+0.35*Motion.Shift);
      UpperPitch:=DegToRad(-6.7-0.71*ReachBias+1.2*Pressure+1.8*Drift+0.65*Motion.Breath);
      ForePitch:=DegToRad(14.2+1.14*ReachBias+4.8*Pressure+3.5*Follow
        +Sign*Quiet*(2.5*Motion.Follow+3.1*(Motion.Follow-Motion.Support))
        -1.2*Motion.Breath+Sign*Cheer.Side*1.1);
      Spread:=0.133+0.036*Pressure+0.018*Drift;
      FreeElbow:=V3Add(S,V3Add(V3Scale(ChestL,Sign*LA*Spread),
        V3Scale(ChestF,LA*Sin(UpperPitch))));
      FreeHand:=V3Add(FreeElbow,V3Add(V3Scale(ChestL,-Sign*LB*(0.048+0.022*Drift+0.012*Pressure)),
        V3Scale(ChestF,LB*Sin(ForePitch))));
      { Use the fitted side seam when it is available. The width of the
        relaxed palm stays nearly constant when the legs change length.
        Leave room for a flared hem and for rotation of the torso. }
      Margin:=0.052;
      if R.ThighSide>0 then
        Margin:=Max(0.027,R.ThighSide+0.060-R.ClothingRadiusX)/Max(0.5,Frame.Scale);
      FitLooseArm(R,S,L,F,Sign,Frame.Scale,LA,LB,0,
        Margin+0.010*Min(1.0,Abs(Cheer.LookYaw)),FreeElbow,FreeHand);
      Roll:=0.37+0.098*Drift-0.061*Pressure+0.058*Sign*Motion.Follow*Quiet;
      Pitch:=ForePitch-DegToRad(11+2.1*Drift+1.2*Motion.Shift+1.8*Pressure);
      RestF:=V3Add(V3(0,-1,0),V3Scale(ChestF,Sin(Pitch)));
      RestF:=V3Add(RestF,V3Scale(L,Sign*0.118));
      RestPalm:=V3Add(V3Scale(ChestL,-Sign),V3Scale(ChestF,-Roll));
    end;
    function HandGoal(const Aim,Palm:TTripoVec3):TTripoVec4;inline;
    begin
      HandFrame.Forward:=Vector3(Aim.X,Aim.Y,Aim.Z);
      HandFrame.Palm:=Vector3(Palm.X,Palm.Y,Palm.Z);
      HandFrame.Weight:=1;HandFrame.Hood:=0;
      Result:=RiderGripTarget(LocalF,LocalPalm,HandFrame);
    end;
    function ArmDirection(const V:TTripoVec3):TTripoVec3;inline;
    begin
      Result:=V3Add(V3Scale(ContactL,Sign*V.X),V3Scale(ContactF,V.Z));
      Result.Y:=Result.Y+V.Y;
    end;
  begin
    Lead:=(Sign>0)=(Cheer.Side>=0);
    Held:=Lead and (Cheer.LeadHand or (Cheer.WaitingPose in [wpPhone,wpFlag]));
    Calling:=(Gesture=agWave) and Lead and not Held and (Lean>0);
    Idle:=Rest;Support:=RestHand(Cheer.WaitingPose,Lead);
    case Cheer.WaitingPose of
      wpEasy:Idle:=0;
      wpHip:if not Lead then Idle:=0;
      wpFlag:if not Lead then Idle:=0
        else Idle:=Rest+(1-Rest)*0.43*(1-Frame.Run);
      wpLookout:if Lead then Idle:=Idle*Shade else Idle:=0;
      wpPhone:if not Lead then Idle:=ScreenReach;
    end;
    if Cheer.WaitingPose in [wpClasp,wpFold] then
      Idle:=Idle*(1-0.8*Speaking)*(1-W);
    Idle:=Idle*(1-CheerEase(Cheer.FreeHands));
    if (Rest<0.001) and (Amount<0.001) and not Held then Exit;
    A:=R.JointIndexByName(Prefix+'_Upperarm');B:=R.JointIndexByName(Prefix+'_Forearm');
    H:=R.JointIndexByName(Prefix+'_Hand');if(A<0)or(B<0)or(H<0)then Exit;
    LA:=V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(A)));
    LB:=V3Len(V3Sub(R.JointBindPos(H),R.JointBindPos(B)));
    S:=R.JointWorldPos(A);Old:=R.JointWorldPos(H);
    OldElbow:=R.JointWorldPos(B);
    if Held and (Rest<1) and (Frame.Run<0.58) and (R.ClothingRadiusX>0) then begin
      { A closed grip occupies more room beside the moving thigh.
        Release the clearance while the running forearm rises. }
      E:=OldElbow;T:=Old;
      FitLooseArm(R,S,L,F,Sign,Frame.Scale,LA,LB,Frame.Amount,0.062,E,T);
      Reach:=1-CheerEase((Frame.Run-0.24)/0.34);
      OldElbow:=MixPoint(OldElbow,E,Reach);Old:=MixPoint(Old,T,Reach);
    end;
    Width:=Abs(V3Dot(V3Sub(S,Chest),ChestL))/Max(0.5,Frame.Scale);
    Wave:=Motion.Arc;
    Lift:=Motion.Lift;
    OpenArm:=Max(Width+0.039,R.ClothingRadiusX+0.044);
    LoweredArm;
    E:=FreeElbow;T:=FreeHand;
    HandWeight:=0;
    DesiredF:=RestF;DesiredPalm:=RestPalm;
    if Idle>0.001 then begin
      E:=BodyPoint(Sign*(Width+0.045),-0.26,0.055);
      case Cheer.WaitingPose of
        wpClasp,wpHip,wpFold:if Support<>nil then begin
          BaseHand:=Support^.Wrist;
          DesiredF:=Support^.Forward;
          Flank:=0;Hem:=0;
          if R.WaistSide>0 then Flank:=EnsureRange(R.WaistSide-0.157,-0.011,0.048);
          if R.WaistFront>0 then Hem:=EnsureRange(R.WaistFront-0.107,-0.008,0.027);
          { A thick outer layer has room to billow in front of the belt. }
          if R.ClothingRadiusZ>0.16 then Hem:=Max(Hem,0.005)+0.012;
          case Cheer.WaitingPose of
            wpHip:begin
              { A padded side panel extends beyond the leg-scaled pose.
                Use the fitted half width, leaving room for the fingers
                to lie along the front while the ribcage turns. }
              if R.ClothingRadiusZ>0.16 then
                Flank:=Flank+EnsureRange(R.WaistSide/Max(0.5,Frame.Scale)-R.WaistSide,0.0,0.026);
              Padding:=Max(0,WaistAllowance-0.74*Max(0,Flank));
              BaseHand.X:=BaseHand.X+1.10*Max(-0.0025,Flank)+0.67*Padding;
              BaseHand.Z:=BaseHand.Z+0.52*Max(-0.003,Hem)+0.89*Padding;
            end;
            wpClasp:begin
              BaseHand.Z:=BaseHand.Z+0.80*Hem+Max(0,WaistAllowance-0.012);
              { Stack the fingertips of the upper hand on the lower palm.
                Account for the actual hand length when sizing the overlap. }
              FingerEnd:=R.JointIndexByName(Prefix+'_Middle3');
              if Lead and (FingerEnd>=0) then begin
                Tip:=V3Sub(R.JointBindPos(FingerEnd),R.JointBindPos(H));
                BaseHand.Z:=BaseHand.Z+EnsureRange(0.50*V3Len(Tip)/Max(0.1,Frame.Scale)
                  -0.0605,0,0.036);
              end;
            end;
            wpFold:begin
              { A padded sleeve moves the palm onto the outer upper arm. }
              Padding:=EnsureRange(Flank*36,0,1);
              BaseHand.Z:=BaseHand.Z+Padding*0.010;
              if Lead then DesiredF.Z:=DesiredF.Z+Padding*0.115;
            end;
            else ;
          end;
          T:=V3Add(ContactCenter,V3Scale(ArmDirection(BaseHand),Frame.Scale));
          E:=V3Add(Chest,V3Scale(ArmDirection(Support^.Elbow),Frame.Scale));
          DesiredF:=ArmDirection(DesiredF);
          DesiredPalm:=ArmDirection(Support^.Palm);
          HandWeight:=Idle;
        end;
        wpLookout:begin
          { Carry the palm with the brow even when looking across the
            shoulder. Leave room for the forearm on the way up and down. }
          E:=ChestPoint(Sign*(Width+0.151),-0.079,0.121);
          T:=ChestPoint(Sign*0.105,0.21,0.156);HeadL:=ChestL;HeadF:=ChestF;
          FingerEnd:=R.JointIndexByName('Head');
          if FingerEnd>=0 then begin
            Q:=QuatMul(R.JointWorldRot(FingerEnd),QuatConj(Mat4ToQuat(R.BindWorld[FingerEnd])));
            HeadL:=QuatRotateV3(Q,L);HeadF:=QuatRotateV3(Q,F);
            FingerEnd:=R.JointIndexByName('Face_EyeL');
            if FingerEnd>=0 then begin
              T:=R.JointWorldPos(FingerEnd);
              T:=V3Add(T,V3Scale(HeadL,(Sign*0.106-0.032)*Frame.Scale));
              T:=V3Add(T,V3Scale(HeadF,0.074*Frame.Scale));T.Y:=T.Y+0.059*Frame.Scale;
            end;
          end;
          DesiredF:=V3Scale(HeadL,-Sign);DesiredPalm:=V3(0,-1,0);HandWeight:=Idle;
        end;
        wpPhone:begin
          { Both hands travel with the chest. Let the tapping finger
            disengage before lowering the phone to talk to a neighbor. }
          if Lead then begin
            E:=ChestPoint(Sign*(Width+0.045),-0.26,0.055);
            T:=ChestPoint(Sign*(0.074+0.024*Chat),-0.145+0.018*Attention-0.096*Chat,
              FrontClearance+0.251-0.202*Chat);
            DesiredF:=V3Add(V3(0,0.88,0),V3Scale(ChestF,0.47));
            DesiredPalm:=V3Add(V3Scale(ChestF,-0.88),V3(0,0.47,0));
          end else begin
            Phone:=HandSocket(R,Cheer);
            { Reach in from the side. Keep the three curled fingers on
              the near side of the glass, clear of the supporting grip. }
            DesiredF:=ChestF;DesiredPalm:=V3(0,-1,0);
            T:=ChestPoint(Sign*0.035,-0.19,FrontClearance+0.065);
            FingerEnd:=R.JointIndexByName(Prefix+'_Index3');
            if Phone.Valid and (FingerEnd>=0) then begin
              { Turn with the phone. The palm faces down, thumb inwards.
                As the index moves up the display, let the wrist follow. }
              Direction:=V3Scale(V3Cross(Phone.Up,Phone.Front),-Sign);
              DesiredF:=V3Norm(V3Add(V3Scale(Direction,0.45),V3Add(V3Scale(Phone.Up,0.607+ScreenPoint.Y*2.15),V3Scale(Phone.Front,-0.55))));
              DesiredPalm:=V3Add(V3Scale(Direction,0.30),V3Add(V3Scale(Phone.Up,-0.68),V3Scale(Phone.Front,-0.67)));
              Touch:=ScreenTarget(Phone,0);
              Tip:=V3Sub(R.JointBindPos(FingerEnd),R.JointBindPos(H));
              T:=V3Sub(Touch,V3Scale(DesiredF,V3Len(Tip)+0.013*Frame.Scale));
            end;
            E:=ChestPoint(Sign*(Width-0.007),-0.23,0.069);
          end;
          HandWeight:=Idle;
        end;
        wpFlag:begin
          E:=ChestPoint(Sign*(Width+0.066),-0.258,-0.018);
          T:=ChestPoint(Sign*(Width+0.093),-0.384,0.161);
          DesiredF:=F;DesiredPalm:=V3Scale(L,-Sign);HandWeight:=Idle;
        end;
        else ;
      end;
    end;
    BaseHand:=MixPoint(MixPoint(Old,FreeHand,Rest),T,Idle);
    BaseElbow:=MixPoint(MixPoint(OldElbow,FreeElbow,Rest),E,Idle);
    if (Idle>0) and (Idle<1) then begin
      { Travel around the hip before crossing the body. The reverse arc
        releases a held pose to the same swing without a stored frame. }
      case Cheer.WaitingPose of
        wpLookout:Direction:=V3Add(V3Scale(ChestF,0.162),V3Scale(ChestL,Sign*0.074));
        wpClasp:Direction:=V3Add(V3Scale(ChestF,0.111),V3Scale(ChestL,Sign*0.076));
        wpFold:Direction:=V3Add(V3Scale(ChestF,0.144),V3Scale(ChestL,Sign*0.110));
        wpHip:Direction:=V3Add(V3Scale(ChestF,0.056),V3Scale(ChestL,Sign*0.061));
        wpPhone:if Lead then Direction:=V3Add(V3Scale(ChestF,0.118),V3Scale(ChestL,Sign*0.081))
          else Direction:=V3Add(V3Scale(ChestF,0.143-0.134*Idle),V3Scale(ChestL,Sign*0.118));
        else Direction:=V3(0,0,0);
      end;
      BaseHand:=V3Add(BaseHand,V3Scale(Direction,Frame.Scale*4*Idle*(1-Idle)));
    end;
    IdleWeight:=HandWeight;
    if (WristCheck>0.001) and Lead then begin
      T:=ChestPoint(Sign*0.014,-0.072+0.009*Motion.Breath,0.461);
      E:=ChestPoint(Sign*(Width+0.091),-0.218,0.167);
      BaseHand:=MixPoint(BaseHand,T,WristCheck);BaseElbow:=MixPoint(BaseElbow,E,WristCheck);
    end;
    PlantAmount:=0;LoadArm:=0;
    if LowRest>0.001 then begin
      { The support comes from the solved knee, after root height and slope.
        One forearm lies across it, the other hand hangs over the shin. }
      FingerEnd:=R.JointIndexByName(Prefix+'_Calf');
      if FingerEnd>=0 then begin
        Knee:=R.JointWorldPos(FingerEnd);
        if not Held and (Length(R.RestSupport.Knees[Ord(Sign<0)])>0) then
          LoadArm:=CheerEase(Seat)*(1-Push)*(1-Amount)*(1-WristCheck);
        { Carry the elbow outside the rising knee. In the folded stance
          leave space for the calf and the sleeve even with both legs
          together. The seated hand settles onto its own support below. }
        Direction:=V3Add(V3Scale(L,Sign*(0.010+0.030*Ord(not Lead)-0.055*Seat)),
          V3Scale(F,0.154-0.037*Seat+0.016*Ord(not Lead)));
        if R.HasSkirt then Direction:=V3Add(Direction,V3Scale(L,Sign*(0.017+0.066*Seat)));
        T:=V3Add(Knee,V3Scale(Direction,Frame.Scale));
        T.Y:=T.Y+(0.076+0.030*Seat-0.022*Ord(not Lead))*Frame.Scale;
        E:=V3Add(Knee,V3Scale(V3Add(V3Scale(L,Sign*0.184),V3Scale(F,-0.064)),Frame.Scale));
        E.Y:=E.Y+(0.131+0.030*Seat)*Frame.Scale;
        if Push>0 then begin
          if not Lead then begin
            { A stationary palm on the same plane as the soles. Bring
              the elbow around the knee instead of passing through it. }
            PlantAmount:=Push;
            Plant:=V3Scale(V3Add(V3Scale(L,Sign*0.302),V3Scale(F,-0.341)),Frame.Scale);
            Plant.Y:=Frame.Scale*0.050+Cheer.GroundX*Plant.X+Cheer.GroundZ*Plant.Z;
            Plant:=V3Sub(Plant,Frame.Offset);
            T:=MixPoint(T,Plant,PlantAmount);
            T:=V3Add(T,V3Scale(L,Sign*Frame.Scale*(0.63+0.418*Seat)*PlantAmount*(1-PlantAmount)));
            E:=MixPoint(E,ChestPoint(Sign*(Width+0.138),-0.221,-0.167),PlantAmount);
            { Clear the knee before lowering the hand. Carry the elbow
              outside the shoulder-wrist axis throughout the transfer. }
            Transfer:=Frame.Scale*PlantAmount*(1-PlantAmount);
            T.Y:=T.Y+Transfer*(0.28+0.48*(1-PlantAmount)*Seat);
            T:=V3Add(T,V3Scale(F,0.57*Transfer*(1-PlantAmount)*Seat));
            E:=V3Add(E,V3Scale(L,Sign*0.64*Transfer));
          end else begin
            { Counterbalance with the other arm. }
            T:=V3Add(T,V3Scale(F,Frame.Scale*0.049*Rock));
            T.Y:=T.Y+Frame.Scale*0.041*Rock;
          end;
        end;
        BaseHand:=MixPoint(BaseHand,T,Brace);BaseElbow:=MixPoint(BaseElbow,E,Brace);
        { Clear the top of the thigh on the way between the knee and
          the resting arm. Keep both support targets fixed at the ends. }
        Transfer:=Frame.Scale*4*Brace*(1-Brace);
        BaseHand:=V3Add(BaseHand,V3Scale(V3Add(V3Scale(L,Sign*0.096),V3Scale(F,0.100)),Transfer));
        BaseElbow:=V3Add(BaseElbow,V3Scale(L,Sign*0.043*Transfer));
        IdleWeight:=IdleWeight*(1-Brace);
      end;
    end;
    { Preserve the rest orientation all the way through the transfer of
      support. Switching to an unweighted hand on the first frame of a
      clap produces a discontinuity even when the wrist is in the right place. }
    GripWeight:=Rest;
    if Held then GripWeight:=Max(GripWeight,Idle);
    if (Rest+Amount>0.001) or Held then begin
      RiderHandAxes(R,Ord(Sign>0),LocalF,LocalPalm);
      RestGoal:=HandGoal(RestF,RestPalm);
      if IdleWeight>0.001 then begin
        ActiveGoal:=HandGoal(DesiredF,DesiredPalm);
        if (Cheer.WaitingPose=wpLookout) and Lead then begin
          { Carry the palm forward first on its way from the thigh to
            the brow. The direct endpoints are close to a half-turn. }
          Q:=HandGoal(ChestF,V3(0,-1,0));
          RestGoal:=MixRotation(MixRotation(RestGoal,Q,IdleWeight),
            MixRotation(Q,ActiveGoal,IdleWeight),IdleWeight);
        end else RestGoal:=MixRotation(RestGoal,ActiveGoal,IdleWeight);
      end;
      if Brace>0.001 then begin
        Direction:=V3Add(V3Scale(ChestF,0.39),V3(0,-0.84,0));
        if Lead then Direction:=V3Add(Direction,V3Scale(ChestL,-0.48*Sign));
        RestGoal:=MixRotation(RestGoal,HandGoal(Direction,
          V3Add(V3Scale(ChestL,-Sign*(0.77-0.54*Seat)),V3(0,-0.45-0.5*Seat,0))),Brace);
        if LoadArm>0 then begin
          if R.HasSkirt then begin
            CradleKnee(Knee,V3Sub(Frame.Feet[Ord(Sign<0)].Ankle,Frame.Offset),
              L,F,Sign,LoadArm,BaseHand,BaseElbow,Direction,DesiredPalm);
          end else begin
            Direction:=V3Add(V3Scale(L,-0.29*Sign),V3Scale(F,0.38));Direction.Y:=-0.91;
            DesiredPalm:=V3Add(V3Scale(L,-0.29*Sign),V3Scale(F,-1));
          end;
          RestGoal:=MixRotation(RestGoal,HandGoal(Direction,DesiredPalm),LoadArm);
        end;
      end;
      if PlantAmount>0 then begin
        Direction:=V3Add(V3Scale(F,0.87),V3Scale(L,Sign*0.36));
        Direction.Y:=-0.244+Cheer.GroundX*Direction.X+Cheer.GroundZ*Direction.Z;
        ActiveGoal:=HandGoal(Direction,V3(Cheer.GroundX,-1,Cheer.GroundZ));
        RestGoal:=MixRotation(RestGoal,ActiveGoal,PlantAmount);
      end;
      if (WristCheck>0.001) and Lead then begin
        ActiveGoal:=HandGoal(V3Add(V3Scale(ChestL,-Sign),V3Scale(ChestF,0.31)),V3Add(V3(0,-1,0),V3Scale(ChestF,0.42)));
        RestGoal:=MixRotation(RestGoal,ActiveGoal,WristCheck);
      end;
    end;
    DesiredF:=RestF;DesiredPalm:=RestPalm;
    Strength:=Motion.Energy;Reach:=Motion.Reach;
    E:=BaseElbow;T:=BaseHand;
    if Gesture=agWave then begin
      { CMU Graphics Lab 143_25: lead with the elbow, open the forearm,
        then reverse the wrist. The chest frame follows the rider. }
      Direction:=V3Add(V3Scale(ChestL,Sign*(0.66+0.25*Lift)),V3Scale(ChestF,0.48-0.12*Lift));
      Direction.Y:=Direction.Y-0.48+0.365*Lift;
      E:=V3Add(S,V3Scale(V3Norm(Direction),LA));
      Direction:=V3Add(V3Scale(ChestL,Sign*(-0.15+0.46*Wave*Strength)),V3Scale(ChestF,0.44-0.14*Wave));
      Direction.Y:=Direction.Y+0.84+0.09*Motion.Wrist;
      T:=V3Add(E,V3Scale(V3Norm(Direction),LB));
      if Held and (Cheer.WaitingPose=wpPhone) then begin
        { Keep the horizon stable. Pan with the chest rather than shaking
          the phone at waving frequency. }
        E:=ChestPoint(Sign*(Width+0.055),-0.135,0.128);
        T:=ChestPoint(Sign*(0.134+0.028*Reach),0.041+0.029*Reach,FrontClearance+0.16);
      end else if Held then begin
        E:=ChestPoint(Sign*(Width+0.178+0.033*Wave),-0.105+0.094*Lift,0.102);
        T:=ChestPoint(Sign*(Width+0.228+0.083*Wave),0.067+0.093*Lift,0.300+0.034*Reach);
      end else if Calling then begin
        { Cup a hand beside the mouth while calling to the rider. }
        E:=ChestPoint(Sign*(Width+0.290),-0.205+0.022*Lift,-0.240);
        T:=ChestPoint(Sign*0.117,0.034,0.174);
        HeadL:=ChestL;HeadF:=ChestF;HeadUp:=V3(0,1,0);
        FingerEnd:=R.JointIndexByName('Head');
        if FingerEnd>=0 then begin
          Q:=QuatMul(R.JointWorldRot(FingerEnd),QuatConj(Mat4ToQuat(R.BindWorld[FingerEnd])));
          HeadL:=QuatRotateV3(Q,L);HeadF:=QuatRotateV3(Q,F);
          HeadUp:=QuatRotateV3(Q,V3(0,1,0));
          FingerEnd:=R.JointIndexByName('Face_LipLower');
          if FingerEnd>=0 then begin
            { Follow the lip in the neutral face rig. The heel of the hand
              rests beside the jaw, fingers pointing out past the cheek. }
            T:=R.JointWorldPos(FingerEnd);
            T:=V3Add(T,V3Scale(HeadL,Sign*Frame.Scale*(0.100+0.007*Reach)));
            T:=V3Add(T,V3Scale(HeadF,(0.047+0.008*Motion.Accent)*Frame.Scale));
            T:=V3Add(T,V3Scale(HeadUp,-0.082*Frame.Scale));
          end;
        end;
      end else case Cheer.WaveStyle of
        wsClose:begin
          E:=ChestPoint(Sign*(Width+0.067),-0.196+0.069*Lift,0.121);
          T:=ChestPoint(Sign*(Width+0.094+0.061*Wave),0.028+0.092*Lift,0.24);
        end;
        wsSweep:begin
          T:=V3Add(T,V3Scale(ChestL,Sign*0.098*(Reach-0.5)));
          T.Y:=T.Y-0.051*(1-Lift);
        end;
        wsPump:begin
          E:=ChestPoint(Sign*(Width+0.117),-0.209+0.15*Motion.Accent,0.123);
          T:=ChestPoint(Sign*(Width+0.062+0.039*Motion.Counter),0.016+0.175*Motion.Accent,0.23+0.036*Reach);
        end;
        else ;
      end;
      DesiredF:=V3Norm(V3Add(V3(0,1,0),V3Add(V3Scale(ChestL,Sign*0.32*Motion.Wrist),V3Scale(ChestF,0.131))));
      DesiredPalm:=V3Add(ChestF,V3Scale(ChestL,Sign*0.22*Motion.Wrist));
      if Calling then begin
        DesiredF:=V3Add(V3Scale(HeadUp,0.40),V3Add(V3Scale(HeadF,0.91),V3Scale(HeadL,-Sign*0.02)));
        DesiredPalm:=V3Add(V3Scale(HeadL,-Sign),V3Scale(HeadF,0.15));
      end else if Cheer.WaveStyle=wsPump then
        DesiredPalm:=V3Add(V3Scale(ChestL,-Sign),V3Scale(ChestF,-0.48));
    end else if Gesture=agClap then begin
      { One palm catches the other. The dominant side opens farther,
        then both approach the same moving contact patch. Keep the
        lateral clearance in world units on every body size. }
      HandSide:=Sign*Cheer.Side;
      Opening:=Motion.ClapSpread;
      Travel:=Opening*(1+0.235*HandSide);
      CommonX:=Cheer.Side*(-0.012+0.0065*Motion.Shift);
      E:=ChestPoint(CommonX*0.52+Sign*(Width+0.077+0.047*Travel),
        -0.212+0.27*Motion.ClapHeight+0.009*HandSide,0.113-0.014*Travel);
      T:=ChestPoint(CommonX+Sign*(0.02257/Max(0.5,Frame.Scale)+0.116*Travel),
        Motion.ClapHeight+Sign*0.006+0.013*Contact+Opening*(0.023*HandSide-0.012),
        FrontClearance+0.126+Sign*0.006-0.023*Travel);
      DesiredF:=V3Norm(V3Add(V3(0,0.77+Sign*0.038-Opening*(0.11-0.09*HandSide),0),
        V3Add(V3Scale(ChestF,0.61-Sign*0.038+0.093*Travel),
              V3Scale(ChestL,-Sign*(0.042+0.082*Travel)))));
      DesiredPalm:=V3Add(V3Scale(ChestL,-Sign),
        V3Scale(ChestF,Opening*(0.14*HandSide-0.056)));
    end else if Gesture=agCounter then begin
      { Small passive backswing beside the hip. The opposite elbow does
        not follow the waving wrist. A seated supporter keeps the knee. }
      E:=ChestPoint(Sign*(OpenArm+0.041),-0.275,-0.064+0.016*Motion.Counter);
      T:=ChestPoint(Sign*(OpenArm+0.042),-0.48+0.024*Motion.Counter,0.114+0.048*Reach);
    end else if Gesture=agDance then begin
      E:=ChestPoint(Sign*(OpenArm+0.044),-0.248+0.025*Sign*Motion.Counter,0.055-Sign*Beat*0.059);
      T:=ChestPoint(Sign*(Width+0.015-0.054*Sign*Beat),
        -0.212+0.078*Sign*Motion.Counter+0.034*Motion.Accent,0.275-0.073*Sign*Beat);
      DesiredF:=V3Add(V3Scale(ChestF,0.80),V3(-Sign*0.25,0.53,0));
      DesiredPalm:=V3Scale(ChestL,-Sign);
    end else if Gesture=agTalk then begin
      E:=ChestPoint(Sign*(OpenArm+0.045),-0.26,0.08);
      T:=ChestPoint(Sign*(Width+0.043+0.056*Sin(Cheer.Phase*2.7)),
        -0.208+0.051*Sin(Cheer.Phase*3.1),0.273+0.036*Sin(Cheer.Phase*1.8));
      DesiredF:=ChestF;
      DesiredPalm:=V3Add(V3(0,0.91,0),V3Scale(ChestL,-Sign*0.52));
      if Cheer.Point>0 then begin
        { A glance along the route precedes the indication. Keep some
          flex in the elbow and a small rise at the end of the reach. }
        { The gaze is specified relative to the feet. Aim in the same frame
          and allow the torso to twist independently. }
        Direction:=V3Add(V3Scale(F,Cos(Cheer.RiderYaw)),V3Scale(L,Sin(Cheer.RiderYaw)));
        Direction:=V3Add(Direction,V3Scale(ChestF,0.20));
        Direction.Y:=-0.16+Motion.Breath*0.06;Direction:=V3Norm(Direction);
        T:=MixPoint(T,V3Add(S,V3Scale(Direction,(LA+LB)*0.928)),Cheer.Point);
        E:=MixPoint(E,ChestPoint(Sign*(Width+0.078),-0.177,0.205),Cheer.Point);
        DesiredF:=MixPoint(DesiredF,Direction,Cheer.Point);
        DesiredPalm:=MixPoint(DesiredPalm,V3Add(V3(0,-0.53,0),V3Scale(ChestL,-Sign)),Cheer.Point);
      end;
    end;
    T:=MixPoint(BaseHand,T,Amount);
    E:=MixPoint(BaseElbow,E,Amount);
    if (Amount>0) and (Amount<1) then begin
      { Open the hands before lifting them out of a joined pose. The top
        palm leaves its support forwards. Both return by the same arc. }
      Transfer:=4*Amount*(1-Amount)*Frame.Scale;
      if Gesture in [agClap,agDance] then case Cheer.WaitingPose of
        wpClasp:begin
          T:=V3Add(T,V3Scale(ChestL,Sign*0.074*Transfer));
          if Lead then T:=V3Add(T,V3Scale(ChestF,0.056*Transfer));
        end;
        wpFold:begin
          { Untuck the lower forearm beneath the rising one. }
          if Lead then T.Y:=T.Y+0.080*Transfer
          else T.Y:=T.Y-0.064*Transfer;
          T:=V3Add(T,V3Scale(ChestF,0.040*Transfer));
        end;
      end;
      { Keep the fingertips outside the thigh until they point up. }
      if (Cheer.WaitingPose in [wpEasy,wpHip,wpLookout]) and
         (Gesture in [agClap,agDance,agWave,agCounter]) then
        T:=V3Add(T,V3Scale(ChestL,Sign*(0.026+0.036*Sqr(1-Amount))*Transfer));
    end;
    if Cheer.LeadHand and Lead then begin
      { Keep some shoulder swing while the elbow carries the slack. The
        leash attaches to the closed palm after the two-bone solve. }
      Direction:=V3Add(V3Scale(ChestL,Sign*0.26),V3Add(V3(0,-0.98,0),V3Scale(ChestF,-0.11)));
      E:=MixPoint(V3Add(S,V3Scale(V3Norm(Direction),LA)),OldElbow,0.22);
      Direction:=V3Add(V3Scale(ChestL,Sign*0.24),V3Add(V3(0,-0.63,0),
        V3Scale(ChestF,0.81+0.07*Motion.Shift)));
      T:=MixPoint(V3Add(E,V3Scale(V3Norm(Direction),LB)),Old,0.12);
      GripWeight:=1;
    end;
    { Define the hand target on the thorax first. The clavicle shares real
      upper-arm elevation. A low conversational reach needs protraction
      but almost no lift; it should not shrug like an overhead wave. }
    C:=R.JointIndexByName(Prefix+'_Clavicle');
    if (C>=0) and (Idle+Amount+Brace+WristCheck>0.001) then begin
      Direction:=V3Norm(V3Sub(E,S));
      Elevation:=Max(Max(Idle,Amount),Brace)*EnsureRange((ArcSin(EnsureRange(Direction.Y,-1.0,1.0))
        +DegToRad(55))*0.20,0.0,DegToRad(18));
      Protraction:=Max(Max(Idle,Amount),Brace)*DegToRad(11)*Max(0.0,V3Dot(Direction,F));
      Clavicle:=V3Sub(S,R.JointWorldPos(C));
      if PlantAmount>0 then begin
        { Depress the shoulder as the arm takes weight. Fit the reach
          to this rig and local slope, keeping a little flex in the elbow. }
        Relaxed:=V3Len(V3Sub(S,T))-(LA+LB)+0.014*Frame.Scale;
        Elevation:=Elevation-PlantAmount*EnsureRange(Relaxed/
          Max(0.06,V3Len(Clavicle)),0,DegToRad(18));
      end;
      Clavicle:=V3Norm(Clavicle);
      Axis:=V3Norm(V3Cross(Clavicle,V3(0,1,0)));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Elevation),R.JointWorldRot(C));
      Axis:=V3Norm(V3Cross(Clavicle,F));
      Q:=QuatMul(QuatFromAxisAngle(Axis.X,Axis.Y,Axis.Z,Protraction),Q);
      WorldRotation(C,Q);
    end;
    if (LoadArm>0) and not R.HasSkirt then begin
      S:=R.JointWorldPos(A);
      RestForearm(R,S,Knee,L,F,Sign,Frame.Scale,LA,LB,LoadArm,T,E);
    end;
    if (PlantAmount<0.999) then begin
      { As the hips come forward, the knee can briefly be beyond the
        relaxed arm span. Keep a little elbow flex without moving the
        planted palm. The rational tail matches the incoming slope. }
      S:=R.JointWorldPos(A);Axis:=V3Sub(T,S);
      Reach:=V3Len(Axis);
      { Free targets already include the desired bend. Fade in a reach
        limit only for intentional gestures and supporting contacts. }
      SoftSpan:=Frame.Scale*(0.012+0.009*Brace)*(1-PlantAmount)*
        Max(Max(Amount,Idle),Max(Brace,WristCheck));
      Limit:=LA+LB-2*SoftSpan;
      if (SoftSpan>0) and (Reach>Limit) then begin
        Over:=Reach-Limit;
        T:=V3Add(S,V3Scale(Axis,(Limit+SoftSpan*Over/(SoftSpan+Over))/Reach));
      end;
    end;
    R.SolveTwoBone(A,B,H,T,V3Sub(E,R.JointWorldPos(A)),False);
    Q:=R.JointWorldRot(H);
    if Held then begin
      if Cheer.LeadHand then begin
        DesiredF:=V3Norm(V3Add(ChestF,V3(0,-0.75,0)));
        DesiredPalm:=V3Scale(ChestL,-Sign);
      end else if Cheer.WaitingPose=wpPhone then begin
        DesiredF:=V3Norm(V3Add(V3Scale(ChestL,-Sign*0.84),V3Add(V3(0,0.36+0.29*Amount,0),V3Scale(ChestF,0.22-0.15*Amount))));
        DesiredPalm:=V3Add(V3Scale(ChestF,-1),V3(0,0.48-0.36*Amount+0.17*Chat,0));
      end else begin
        DesiredF:=ChestF;
        DesiredPalm:=V3Add(V3Scale(ChestL,-Sign),V3(0,0.32+(0.060+0.153*Motion.Wrist)*Amount,0));
      end;
      RestGoal:=HandGoal(DesiredF,DesiredPalm);
    end else if Amount>0.001 then begin
      ActiveGoal:=HandGoal(DesiredF,DesiredPalm);
      if (Gesture=agWave) and not Calling then begin
        { Lead with the fingers along the direction of travel. Directly
          interpolating down to up changes quaternion hemispheres as the
          arm moves past the chest and can reverse a half turn in one tick. }
        MidGoal:=HandGoal(ChestF,V3Scale(ChestL,-Sign));
        RestGoal:=MixRotation(MixRotation(RestGoal,MidGoal,Amount),
          MixRotation(MidGoal,ActiveGoal,Amount),Amount);
      end else RestGoal:=MixRotation(RestGoal,ActiveGoal,Amount);
    end;
    GripWeight:=Max(GripWeight,Amount);
    if GripWeight>0.001 then begin
      BendLimit:=25+52*PlantAmount+42*LoadArm;
      if Gesture=agClap then BendLimit:=BendLimit+33*Amount;
      { Let the cupped hand lead the forearm past the mouth. The ordinary
        wave keeps the smaller wrist angle, including its return to rest. }
      if (Cheer.WaitingPose=wpPhone) and not Lead then BendLimit:=BendLimit+20*Idle;
      if Calling then BendLimit:=BendLimit+19*Lean;
      if Support<>nil then BendLimit:=BendLimit+17*Idle*(1-Amount)*(1-Brace);
      Q:=RiderGripPoseOrientation(Q,RestGoal,V3Sub(R.JointWorldPos(H),R.JointWorldPos(B)),
        LocalF,GripWeight,0,1,Ord(Sign>0),BendLimit);
    end;
    if (Gesture=agWave) and not Held and (Cheer.WaveStyle<>wsPump) and not Calling then
      Q:=QuatMul(QuatFromAxisAngle(ChestF.X,ChestF.Y,ChestF.Z,DegToRad(Motion.Wrist*10*Amount)),Q);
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
    else if (W>0.001) and (LowRest<0.999) then Arm(Prefix,Sign,W*(1-LowRest)*(0.55+0.16*Motion.Counter),agCounter)
    else if (Speaking>0.001) and ((Sign>0)=(TalkHand>=0)) and
      not (Lead and (HandItemFor(Cheer.WaitingPose)<>hiNone)) then Arm(Prefix,Sign,Speaking,agTalk)
    else Arm(Prefix,Sign,0,agRest);
  end;
  procedure TouchScreen(const Prefix:string;Weight:Single);
  var A,B,H,I2,I3:Integer;Socket:THandSocket;Q:TTripoVec4;Pad,Tip,Target,Axis,E:TTripoVec3;
  begin
    if Weight<0.0001 then Exit;
    Socket:=HandSocket(R,Cheer);if not Socket.Valid then Exit;
    A:=R.JointIndexByName(Prefix+'_Upperarm');B:=R.JointIndexByName(Prefix+'_Forearm');
    H:=R.JointIndexByName(Prefix+'_Hand');I2:=R.JointIndexByName(Prefix+'_Index2');I3:=R.JointIndexByName(Prefix+'_Index3');
    if (A<0) or (B<0) or (H<0) or (I2<0) or (I3<0) then Exit;
    Axis:=V3Norm(V3Sub(R.JointWorldPos(I3),R.JointWorldPos(I2)));
    Tip:=V3Add(R.JointWorldPos(I3),V3Scale(Axis,0.014));
    { Clear the edge with the other fingers while reaching in or out. }
    Pad:=ScreenTarget(Socket,0.148*(1-Weight));
    Target:=V3Add(R.JointWorldPos(H),V3Scale(V3Sub(Pad,Tip),Weight));
    Q:=R.JointWorldRot(H);E:=V3Sub(R.JointWorldPos(B),R.JointWorldPos(A));
    R.SolveTwoBone(A,B,H,Target,E,False);WorldRotation(H,Q);R.DistributeForearmTwist(Prefix+'_');
  end;
  procedure RememberFoot(I:Integer;const JointName:string);inline;
  begin
    FootJoint[I]:=R.JointIndexByName(JointName);
    if FootJoint[I]>=0 then SoleRotation[I]:=R.JointWorldRot(FootJoint[I]);
  end;
  procedure SupportLegs;
  const Sides:array[0..1]of string=('L','R');
  var I,A,B,H:Integer;Target,Pole,Heel,Toe,Rotated,D,PlantHeel:TTripoVec3;Q,Roll,Tilt,PlantRot:TTripoVec4;
    Depth,Angle,YH,YT,Reach,Horizontal2,LowerRoot,Tap,TapLift,FootSide:Single;
    HipY,PlantY,HeelOut,Weight,PlaneLimit,Overlap,Band,OpenRest,Along,Limit2:Single;
    ClearAxis,Clearance:TTripoVec3;SeatShift:Single;
    Legs:array[0..1]of record
      A,B,H:Integer;Target,Pole:TTripoVec3;Rotation:TTripoVec4;Angle:Single;
    end;
  begin
    Depth:=0.065*Max(0.6,Frame.Scale)*EnsureRange(Cheer.Crouch,0,2);
    if not Frame.FootContactsValid then Exit;
    Frame.Offset.Y:=Frame.Offset.Y-Depth-Dance*(0.012+0.022*Sqr(Beat))*Frame.Scale;
    { Transfer body weight over the planted feet, rather than sliding both
      ankles with a waving torso. IK retains their original ground anchors. }
    Weight:=Abs(Cheer.StepWeight);
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,(RestX*(1-Sqr(Weight))+
      Cheer.StepWeight*(0.069+0.25*Cheer.StanceWidth))*Stance*Frame.Scale*(1-Cheer.Jump)));
    if Quiet>0 then begin
      Frame.Offset:=V3Add(Frame.Offset,V3Scale(F,Load*Cheer.Stagger*0.29*Frame.Scale));
      Frame.Offset.Y:=Frame.Offset.Y-0.0058*(1-Sqr(Motion.Support))*Quiet*Frame.Scale
    end;
    if Weight>0 then begin
      Frame.Offset:=V3Add(Frame.Offset,V3Scale(F,Cheer.StepWeight*Cheer.Stagger*0.58*Stance*Frame.Scale));
      Frame.Offset.Y:=Frame.Offset.Y-Weight*0.004*Stance*Frame.Scale;
    end;
    Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,Dance*Beat*0.073*Frame.Scale));
    HipY:=0;OpenRest:=0;ClearAxis:=V3(0,0,0);
    if LowRest>0 then begin
      { As the heels draw in, leave room for the calf behind the thigh.
        A seated hip travels back along the ground. A squatting hip can
        also rise. Apply one displacement to the pelvis for both feet. }
      ClearAxis:=V3Norm(V3(-F.X,1-Seat,-F.Z));
      A:=R.JointIndexByName('Pelvis');
      if A>=0 then begin
        Frame.Offset:=V3Add(Frame.Offset,V3Scale(F,(-0.224*LowRest-0.154*Seat+0.020*Rock)*Frame.Scale));
        Frame.Offset:=V3Add(Frame.Offset,V3Scale(L,-Cheer.Side*0.029*Push*Frame.Scale));
        HipY:=R.JointWorldPos(A).Y;
        PlantY:=Cheer.GroundX*Frame.Offset.X+Cheer.GroundZ*Frame.Offset.Z;
        Frame.Offset.Y:=Frame.Offset.Y+LowRest*(PlantY+Frame.Scale*(0.309-0.196*Seat+
          (1-Seat)*0.021*Abs(Cheer.SupportSide))-HipY-Frame.Offset.Y);
      end;
    end;
    LowerRoot:=0;
    for I:=0 to 1 do begin
      A:=R.JointIndexByName(Sides[I]+'_Thigh');B:=R.JointIndexByName(Sides[I]+'_Calf');
      H:=FootJoint[I];
      Legs[I].A:=A;Legs[I].B:=B;Legs[I].H:=H;
      if(A<0)or(B<0)or(H<0)then Continue;
      Q:=SoleRotation[I];Target:=V3Sub(Frame.Feet[I].Ankle,Frame.Offset);
      FootSide:=1-2*I;
      if Abs(Cheer.FootYaw[I])+Abs(Cheer.HeelYaw[I])+Cheer.StepLift[I]+Abs(Cheer.Stagger)+Cheer.StanceWidth>0.00001 then begin
        D:=V3Add(Frame.Feet[I].Ankle,V3Scale(V3Add(V3Scale(F,Cheer.Stagger),
          V3Scale(L,Cheer.StanceWidth)),FootSide*Rest*Frame.Scale));
        Tilt:=QuatFromAxisAngle(0,1,0,Cheer.FootYaw[I]);
        if Cheer.HeelYaw[I]<>0 then D:=QuatRotateV3(QuatFromAxisAngle(0,1,0,Cheer.HeelYaw[I]),D);
        D:=QuatRotateV3(Tilt,D);Target.X:=D.X-Frame.Offset.X;Target.Z:=D.Z-Frame.Offset.Z;
        Q:=QuatMul(QuatMul(Tilt,QuatFromAxisAngle(0,1,0,FootSide*Rest*Cheer.StanceWidth*2.6)),Q);
      end;
      Target.X:=Target.X+Cheer.StepX[I]*Frame.Scale;
      Target.Z:=Target.Z+Cheer.StepZ[I]*Frame.Scale;
      { The slide ends after the pelvis clears the seat. Both the
        position and the sole rotation must finish on the heel curve. }
      if Cheer.HeelDraw>0 then begin
        if FootSide*Cheer.Side>0 then HeelOut:=0.242 else HeelOut:=0.195;
        Target:=V3Add(Target,V3Scale(F,Frame.Scale*Cheer.HeelDraw*HeelOut));
        Q:=QuatMul(QuatFromAxisAngle(L.X,L.Y,L.Z,-1.23*Cheer.HeelDraw*HeelOut),Q);
      end;
      if Cheer.HeelYaw[I]<>0 then PlantRot:=QuatMul(QuatFromAxisAngle(0,1,0,Cheer.HeelYaw[I]),Q);
      if Cheer.StepRoll[I]<>0 then begin
        D:=QuatRotateV3(QuatFromAxisAngle(0,1,0,Cheer.FootYaw[I]),L);
        Q:=QuatMul(QuatFromAxisAngle(D.X,D.Y,D.Z,Cheer.StepRoll[I]),Q);
      end;
      if (Seat>0) or (Cheer.HeelDraw>0) or (Abs(Cheer.GroundX)+Abs(Cheer.GroundZ)>0.00001) or (Cheer.StepRoll[I]<>0) or (Cheer.HeelYaw[I]<>0) then begin
        Tilt:=QuatFromTo(V3(0,1,0),V3Norm(V3(-Cheer.GroundX,1,-Cheer.GroundZ)));
        Q:=QuatMul(Tilt,Q);AvatarGaitSole(R,H,F,Heel,Toe);
        Roll:=QuatMul(Q,QuatConj(Mat4ToQuat(R.BindWorld[H])));
        if Cheer.HeelYaw[I]<>0 then begin
          { Rotate about this shoe's actual heel on its support plane.
            The ensuing stance retains that pivot until the next step. }
          PlantRot:=QuatMul(QuatMul(Tilt,PlantRot),QuatConj(Mat4ToQuat(R.BindWorld[H])));
          PlantHeel:=QuatRotateV3(PlantRot,Heel);
        end;
        Heel:=QuatRotateV3(Roll,Heel);Toe:=QuatRotateV3(Roll,Toe);
        if Cheer.HeelYaw[I]<>0 then begin
          Target.X:=Target.X+PlantHeel.X-Heel.X;
          Target.Z:=Target.Z+PlantHeel.Z-Heel.Z;
        end;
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
      { StepX/Z were already applied before solving the support plane. }
      Roll:=QuatFromAxisAngle(L.X,L.Y,L.Z,Angle);
      if Cheer.ToeRoll>0.0001 then begin
        AvatarGaitSole(R,H,F,Heel,Toe);
        { The sole offsets are in bind space. Preserve the ACTUAL world toe
          on a sloped support plane, not the unrotated template toe. }
        Tilt:=QuatMul(Q,QuatConj(Mat4ToQuat(R.BindWorld[H])));
        Toe:=QuatRotateV3(Tilt,Toe);
        { The toe-off displacement is part of the launch pose. Release
          it as the foot unrolls in flight. Otherwise the ankle drops by
          the full roll distance on the first airborne sample. }
        if Cheer.Flight>0 then
          Tilt:=QuatFromAxisAngle(L.X,L.Y,L.Z,DegToRad(18*Cheer.ToeRoll))
        else Tilt:=Roll;
        Rotated:=QuatRotateV3(Tilt,Toe);
        Target:=V3Add(Target,V3Sub(Toe,Rotated));
      end;
      Q:=QuatMul(Roll,Q);
      if Stance<1 then begin
        Target:=MixPoint(V3Sub(Frame.Feet[I].Ankle,Frame.Offset),Target,Stance);
        Q:=MixRotation(SoleRotation[I],Q,Stance);
      end;
      Legs[I].Target:=Target;Legs[I].Rotation:=Q;Legs[I].Angle:=Angle;
      if Cheer.Flight<=0 then begin
        { A rolled pelvis raises one hip. Keep both planted ankles reachable
          by settling the body's height before either leg is solved; letting
          two-bone IK clamp the target otherwise lifts the support foot. }
        Reach:=V3Len(V3Sub(R.JointBindPos(B),R.JointBindPos(A)))+
          V3Len(V3Sub(R.JointBindPos(H),R.JointBindPos(B)))-0.0025*Frame.Scale;
        D:=V3Sub(R.JointWorldPos(A),Target);Horizontal2:=Sqr(D.X)+Sqr(D.Z);
        if (LowRest>0)and(Reach>0) then begin
          { Solve |D + t * ClearAxis| = 0.41 * reach. Smooth the maximum
            across both legs so the pelvis never snaps between supports. }
          Along:=V3Dot(D,ClearAxis);
          Limit2:=Sqr(0.410*Reach)-V3Dot(D,D)+Sqr(Along);
          if (Along>0)and(Limit2>0) then begin
            PlaneLimit:=Sqrt(Limit2)-Along;
            Band:=0.018*Frame.Scale;
            Overlap:=Max(0,Band-Abs(PlaneLimit-OpenRest));
            OpenRest:=Max(OpenRest,PlaneLimit)+0.25*Sqr(Overlap)/Max(Band,1e-6);
          end;
        end;
        if(Reach>0)and(Horizontal2<Sqr(Reach))and(D.Y>0)then begin
          PlaneLimit:=D.Y-Sqrt(Sqr(Reach)-Horizontal2);
          Band:=0.011*Frame.Scale;
          Overlap:=Max(0,Band-Abs(PlaneLimit-LowerRoot));
          LowerRoot:=Max(LowerRoot,PlaneLimit)+0.25*Sqr(Overlap)/Max(Band,1e-6);
        end;
      end;
    end;
    Frame.Offset.Y:=Frame.Offset.Y-LowerRoot;
    if OpenRest>0 then begin
      Clearance:=V3Scale(ClearAxis,OpenRest);
      Frame.Offset:=V3Add(Frame.Offset,Clearance);
    end;
    for I:=0 to 1 do begin
      A:=Legs[I].A;B:=Legs[I].B;H:=Legs[I].H;
      if(A<0)or(B<0)or(H<0)then Continue;
      Target:=Legs[I].Target;Target.Y:=Target.Y+LowerRoot;
      if OpenRest>0 then Target:=V3Sub(Target,Clearance);
      { As the thigh approaches horizontal a purely forward knee hint
        becomes singular. Roll the bend plane up and slightly out. }
      Pole:=V3Add(V3Scale(F,1-0.74*Seat),V3Scale(L,(1-2*I)*(0.025+0.208*LowRest+0.160*Seat+0.084*Push)));
      { Keep the feet on their existing anchors. With a joined hem,
        bend the knees closer together as the cloth settles across them.
        Let the shins, rather than the knees, take the extra stance width. }
      if R.HasSkirt then
        Pole:=V3Sub(Pole,V3Scale(L,(1-2*I)*(0.288*LowRest+Seat*(0.180+1.91*EnsureRange(Cheer.StanceWidth,0,0.114)))));
      if Abs(Cheer.FootYaw[I])>0.00001 then
        Pole:=QuatRotateV3(QuatFromAxisAngle(0,1,0,0.65*Stance*Cheer.FootYaw[I]),Pole);
      Pole.Y:=Pole.Y+0.27*LowRest+0.73*Seat;
      Legs[I].Target:=Target;Legs[I].Pole:=Pole;
      R.SolveTwoBone(A,B,H,Target,Pole,False);
    end;
    SeatShift:=0;
    if (Seat>0) and (HipY>0) and (Length(R.RestSupport.Seat)>0) then
      SeatShift:=CheerEase(Seat)*SeatedCorrection(R,Frame.Scale,HipY,Cheer.GroundX,Cheer.GroundZ);
    Frame.Offset.Y:=Frame.Offset.Y+SeatShift;
    for I:=0 to 1 do begin
      A:=Legs[I].A;B:=Legs[I].B;H:=Legs[I].H;
      if(A<0)or(B<0)or(H<0)then Continue;
      if Abs(SeatShift)>0.00001 then begin
        Target:=Legs[I].Target;Target.Y:=Target.Y-SeatShift;
        R.SolveTwoBone(A,B,H,Target,Legs[I].Pole,False);
      end;
      WorldRotation(H,Legs[I].Rotation);
      Frame.Feet[I].Ankle:=V3Add(R.JointWorldPos(H),Frame.Offset);
      Frame.Feet[I].Pitch:=Frame.Feet[I].Pitch+RadToDeg(Legs[I].Angle);
    end;
    if Cheer.Flight>0 then Frame.FootContactsValid:=False;
  end;
begin
  if R=nil then Exit;
  F:=Frame.Forward;L:=Frame.Lateral;
  Motion:=CheerMotion(Cheer);
  { Preserve the gait solver's foot orientations before bending or rolling
    the pelvis. Otherwise a tilted pelvis tilts the soles too, even though
    the ankle positions still come from the original support plane. }
  if Frame.FootContactsValid then begin
    RememberFoot(0,'L_Foot');RememberFoot(1,'R_Foot');
  end;
  if Cheer.Jump>0.00001 then begin
    Frame.ActionDynamics:=True;Frame.ActionAmount:=Cheer.Jump;
    Frame.ActionSupport:=Ord(not Cheer.Airborne);
    Frame.VerticalVelocity:=Cheer.VerticalVelocity*Max(0.6,Frame.Scale);
    Frame.VerticalAcceleration:=Cheer.VerticalAcceleration*Max(0.6,Frame.Scale);
  end;
  W:=EnsureRange(Cheer.Wave,0,1);Lean:=EnsureRange(Cheer.Lean,0,1);
  Rest:=EnsureRange(Cheer.Rest,0,1);
  { Use exactly the gait solver's blend. Even the first few centimetres
    per second of walking must share support with the previous stance. }
  Stance:=1-EnsureRange(Frame.Amount,0,1);
  LowRest:=EnsureRange(Cheer.Squat,0,1);Seat:=EnsureRange(Cheer.Seat,0,LowRest);
  Brace:=LowRest*(2-LowRest);
  Settle:=LowRest*(1-LowRest)*4;
  Push:=EnsureRange(Cheer.GroundHand,0,1)*Brace;
  Rock:=4*Seat*(1-Seat);
  WristCheck:=CheerEase(Cheer.CheckWrist)*Rest;
  Chat:=CheerEase(Cheer.Conversation)*Rest*(1-W)*(1-WristCheck);
  Sway:=Rest*Motion.Shift;
  Dance:=EnsureRange(Cheer.Dance,0,1);Beat:=Motion.Beat;
  Clap:=EnsureRange(Cheer.Clap,0,1);Contact:=Motion.ClapContact;
  Attention:=0.55+0.45*Sin(0.68*Cheer.Phase);
  Tap:=EnsureRange(2.4*(Attention-0.31),0,1);Tap:=Tap*Tap*(3-2*Tap);
  Reading:=0;
  if Cheer.WaitingPose=wpPhone then Reading:=Rest*(1-W)*(1-Dance)*(1-Chat)*(1-Brace);
  ScreenReach:=Rest*Tap*Reading;
  if Cheer.WaitingPose=wpPhone then ScreenPoint:=ReadingGesture;
  Look:=RadToDeg(Cheer.LookYaw)*0.85*(1-Max(Reading,WristCheck))+
    Cheer.Side*(5*Reading+8*WristCheck);
  Shade:=EnsureRange(1.6*Sin(Cheer.Phase*0.55)-0.15,0,1);
  Shade:=Shade*Shade*(3-2*Shade);
  if Cheer.WaitingPose=wpLookout then Shade:=Shade*(1-Chat)*(1-Cheer.ShadeFade);
  HeadPitch:=Cheer.LookPitch*(1-Max(Reading,WristCheck));
  WatchRoad:=Cheer.FollowPoint*Chat;
  ToPeer:=Chat-WatchRoad;
  if Abs(Cheer.PeerYaw)>0.001 then begin
    { Account for the 43 degree turn shared by the spine and neck below. }
    Look:=Look*(1-Chat)+EnsureRange(RadToDeg(Cheer.PeerYaw),-82,82)*ToPeer+
      EnsureRange(RadToDeg(Cheer.RiderYaw),-69,69)*WatchRoad-Cheer.ConversationSide*43*Chat;
    HeadPitch:=HeadPitch+(Cheer.PeerPitch-HeadPitch)*ToPeer;
  end;
  TalkHand:=Cheer.ConversationHand;if TalkHand=0 then TalkHand:=Cheer.ConversationSide;
  Speaking:=Chat*Cheer.Speaker*(1-Brace);
  if Cheer.WaitingPose in [wpPhone,wpLookout] then Speaking:=0;
  Pointing:=Cheer.Point*Speaking;
  Motion.Nod:=Motion.Nod*(1-Chat)+Cheer.Nod*Chat;
  if Cheer.WaitingPose in [wpHip,wpFold] then Sway:=0.62*Sway+0.38*Rest*Cheer.Side;
  Sway:=Sway*(1-0.86*LowRest);
  { A turn, a step, a seated pose and a jump already have their own
    support trajectories. Avoid adding the standing transfer twice. }
  Quiet:=Stance*Rest*(1-Brace)*(1-Max(Max(Clap,W),Dance))*(1-Lean)*
    (1-Sqr(Cheer.StepWeight))*(1-Cheer.Jump)*(1-0.65*WristCheck);
  if Cheer.WaitingPose in [wpHip,wpFold,wpPhone] then Quiet:=Quiet*0.63;
  Load:=Quiet*Motion.Support;
  RestX:=Sway*0.034+Cheer.SupportSide*Rest*0.032;
  RestX:=RestX+Quiet*((0.038+0.219*Cheer.StanceWidth)*Motion.Support+
    0.006*Motion.Shift+0.009*Cheer.SupportSide-RestX);
  ShoulderTurn:=Quiet*(Look*0.075+2.7*Motion.Follow);
  if LowRest>0 then begin
    { Hinge from the hips first. The chin counter-rotates to keep sight of
      the riders during the weight transfer and in the low stance. }
    Bend('Pelvis',-15*LowRest-6*Seat);
    Turn('Waist',F,Cheer.Side*Push*18.5);
    Bend('Waist',31*LowRest-18*Seat+6*Settle+4*Rock);
    Bend('Spine01',15*LowRest-5*Seat+5*Settle+5*Rock);
    Bend('Spine02',10*LowRest-3*Seat);
    Bend('NeckTwist01',-23*LowRest+12*Seat-6*Settle-8*Rock);
    Bend('Head',-12*LowRest+6*Seat);
  end;
  Turn('Pelvis',F,Stance*(((-Sway*2.2-Cheer.SupportSide*Rest*2.3)*(1-Quiet)-3.9*Load)*(1-Abs(Cheer.StepWeight))
    -Cheer.StepWeight*2.6)-Dance*Beat*4);
  Turn('Spine01',V3(0,1,0),Look*0.13);
  Turn('Spine02',V3(0,1,0),Look*0.20+ShoulderTurn);
  Turn('NeckTwist01',V3(0,1,0),Look*0.44-ShoulderTurn);
  Turn('Head',V3(0,1,0),Look*0.23);
  Bend('Spine02',Clap*(2.5+1.4*Contact)+W*(1.7+1.65*Motion.Accent)
    +Rest*(0.67*Motion.Breath+2.7*WristCheck));
  Bend('Head',Motion.Nod*6.6+WristCheck*10.4+Reading*4+Clap*1.6*Motion.Accent);
  Turn('Head',F,Rest*1.9*Motion.Shift+Cheer.Side*W*2.7);
  Bend('NeckTwist01',Motion.Nod*4.2+WristCheck*18);
  if Dance>0 then begin
    Turn('Spine02',V3(0,1,0),Dance*Motion.Counter*8.6);
    Turn('Spine01',F,Dance*Beat*2.4);
  end;
  Turn('Spine01',F,Sway*(1.7-Quiet)+Quiet*Motion.Follow*3.1+
    Cheer.Side*W*(1.2+1.4*Motion.Reach));
  Turn('Spine01',V3(0,1,0),Cheer.ConversationSide*Chat*12);
  Turn('Spine02',V3(0,1,0),Cheer.Side*W*3.5+Cheer.ConversationSide*Chat*15);
  Turn('NeckTwist01',V3(0,1,0),Cheer.ConversationSide*Chat*16);
  Bend('Waist',Lean*5);Bend('Spine01',Lean*4.5+W*1.7);Bend('Spine02',Lean*2.6);
  Bend('NeckTwist01',-Lean*3+Rest*0.8*Sin(Cheer.Phase*0.43)+RadToDeg(HeadPitch)*0.65);
  Bend('Head',RadToDeg(HeadPitch)*0.15);
  if Cheer.WaitingPose=wpPhone then begin
    Bend('Spine02',Reading*(3+3*Attention));
    Bend('NeckTwist01',Reading*(14+2*Attention));
  end else if Cheer.WaitingPose=wpLookout then
    Turn('NeckTwist01',V3(0,1,0),12*Rest*(1-W)*Shade*Sin(Cheer.Phase*0.90));
  if ((Rest>0.001) and (Stance>0.001)) or (W>0.001) or (Dance>0.001) or (Cheer.Flight>0) then SupportLegs;
  LeftShoulder:=R.JointIndexByName('L_Upperarm');RightShoulder:=R.JointIndexByName('R_Upperarm');
  if (LeftShoulder<0) or (RightShoulder<0) then Exit;
  Chest:=V3Scale(V3Add(R.JointWorldPos(LeftShoulder),R.JointWorldPos(RightShoulder)),0.5);
  ChestL:=V3Sub(R.JointWorldPos(LeftShoulder),R.JointWorldPos(RightShoulder));
  ChestL.Y:=0;ChestL:=V3Norm(ChestL);ChestF:=V3Cross(ChestL,V3(0,1,0));
  if Cheer.WaitingPose in [wpHip,wpClasp,wpFold] then PrepareRestSupport;
  FrontClearance:=Max(0.18,R.ClothingRadiusZ+0.050);
  if Cheer.Side>=0 then begin PoseArm('L',1);PoseArm('R',-1) end
  else begin PoseArm('R',-1);PoseArm('L',1) end;
  if Chat>0.001 then Bend('NeckTwist01',Chat*1.8*Sin(Cheer.Phase*2.1));
  FingerRest:=Rest*(1-W)*(1-Dance)*(1-Clap)*(1-Brace)*(1-WristCheck)*(1-Speaking)*(1-CheerEase(Cheer.FreeHands));
  if Cheer.LeadHand or (Rest+W+Clap+Dance>0.001) or (HandItemFor(Cheer.WaitingPose)<>hiNone) then begin
    FingerWalk:=(1-Rest)*(1-W)*(1-Dance)*(1-Clap)*(1-Brace);
    GripR:=0.29+0.035*Motion.Breath+Dance*0.25-Clap*0.19+Brace*(0.16-0.115*Seat*(1-Push));
    GripL:=0.29-0.031*Motion.Breath+Dance*0.22-Clap*0.19+Brace*(0.16-0.115*Seat*(1-Push));
    if R.HasSkirt and (Seat>0) then begin
      Grip:=Seat*(1-Push)*(1-Clap)*(1-W);
      GripL:=GripL+(0.33-GripL)*Grip;GripR:=GripR+(0.33-GripR)*Grip;
    end;
    if Clap>0 then begin
      { Open the fingers on final approach. Let them follow the wrist
        on rebound rather than keeping the entire hand rigid. }
      GripR:=GripR+(0.050+Motion.ClapSpread*(0.094-0.019*Cheer.Side)-GripR)*Clap;
      GripL:=GripL+(0.050+Motion.ClapSpread*(0.094+0.019*Cheer.Side)-GripL)*Clap;
    end;
    if (Cheer.WaveStyle=wsPump) and (Lean=0) then Grip:=0.86
    else Grip:=0.094+0.04*Motion.Wrist;
    if Cheer.Side>=0 then GripL:=GripL+(Grip-GripL)*W
    else GripR:=GripR+(Grip-GripR)*W;
    if Cheer.Side>0 then GripR:=GripR*(1-0.8*Push)
    else GripL:=GripL*(1-0.8*Push);
    if (Cheer.WaitingPose=wpPhone) and (Cheer.Side<0) then
      R.PoseHandAngles('R_',PhoneFingers)
    else if Cheer.LeadHand then R.PoseHandAngles('R_',LeadFingers)
  else if (Cheer.WaitingPose=wpFlag) and (Cheer.Side<0) then
      R.PoseHandAngles('R_',FlagFingers)
    else PoseFreeFingers(R,'R_',RestHand(Cheer.WaitingPose,Cheer.Side<0),GripR,FingerRest,
      Pointing*Ord(TalkHand<0),0.94+0.062*Motion.Shift-0.049*Motion.Breath,FingerWalk,ScreenReach,Frame);
    if (Cheer.WaitingPose=wpPhone) and (Cheer.Side>=0) then
      R.PoseHandAngles('L_',PhoneFingers)
    else if (Cheer.WaitingPose=wpFlag) and (Cheer.Side>=0) then
      R.PoseHandAngles('L_',FlagFingers)
    else PoseFreeFingers(R,'L_',RestHand(Cheer.WaitingPose,Cheer.Side>=0),GripL,FingerRest,
      Pointing*Ord(TalkHand>=0),0.94-0.053*Motion.Shift+0.062*Motion.Breath,FingerWalk,ScreenReach,Frame);
    { Track the screen only near contact. Pulling on a distant fingertip
      as soon as the gesture starts also pulls the elbow through the hip. }
    if ScreenReach>0 then begin
      if Cheer.Side>=0 then TouchScreen('R',Sqr(ScreenReach))
      else TouchScreen('L',Sqr(ScreenReach));
    end;
  end;
  { Every changed branch has already been propagated, including the grip. }
end;
end.

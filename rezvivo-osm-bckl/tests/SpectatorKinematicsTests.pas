program SpectatorKinematicsTests;
{$mode objfpc}{$H+}
{ Pass data/avatars/MEN.glb and data/avatars/FEM.glb. Exercise the same
  fitted joints, gait, gestures and attachments as the pose worker. }
uses SysUtils,Math,TripoRig,AvatarGait,CharacterCheer,GameSpectatorBehavior;

const
  Dt=1/60;
  Side:array[0..1] of string=('L_','R_');
type
  TTrial=(turn,conversation,interrupt,applause,film,signal,shout,sit,stoop,stay,waitSeated,liftFromHand,clapOnSeat);
  TSample=record
    Hand,Elbow,Foot,Knee,KneeStep,HandStep,ElbowStep:TTripoVec3;
    Rotation:TTripoVec4;
    Planted:Boolean;
  end;

procedure Run(const Model:string);
var
  Rig:TTripoRig;
  Frame:TGaitFrame;
  S:TSpectatorState;
  Peer:TSpectatorPeer;
  Trial:TTrial;
  Tick,Frames,Seed,Mirror,YawIndex:Integer;
  Angle,MaxHandTurn,MaxHandSpeed,MaxElbowSpeed,MaxSlip,MaxSoleError,MaxPalmDrift,MinKneeClearance:Single;
  Old:array[0..1] of TSample;
  MaxJumpDelta,MaxGestureDelta:Single;

  procedure Require(Value:Boolean;const What:string);
  begin
    if not Value then
      raise Exception.CreateFmt('%s trial %d seed %d frame %d - %s',
        [ExtractFileName(Model),Ord(Trial),Seed,Tick,What]);
  end;

  function Joint(const Name:string):TTripoVec3;
  var Index:Integer;
  begin
    Index:=Rig.JointIndexByName(Name);
    Require(Index>=0,Name);
    Result:=Rig.JointWorldPos(Index);
  end;

  function ToWorld(const V:TTripoVec3):TTripoVec3;
  begin
    Result:=QuatRotateV3(QuatFromAxisAngle(0,1,0,Angle),V);
    Result:=V3Add(Result,V3Scale(V3(S.Turn.Center.X,S.JumpHeight,S.Turn.Center.Y),Frame.Scale));
  end;

  function Knuckles(I:Integer):TTripoVec3;
  begin
    Result:=V3Scale(V3Add(Joint(Side[I]+'Index1'),Joint(Side[I]+'Little1')),0.5);
  end;

  function Height(const V:TTripoVec3):Single;
  begin
    Result:=V.Y-S.Gesture.GroundX*V.X-S.Gesture.GroundZ*V.Z;
  end;

  procedure Measure(I:Integer);
  var P:TSample;V,H,T,Arm,Knee:TTripoVec3;Q,D:TTripoVec4;
      J:Integer;A:Single;
  begin
    P.Hand:=ToWorld(V3Add(Joint(Side[I]+'Hand'),Frame.Offset));
    P.Elbow:=ToWorld(V3Add(Joint(Side[I]+'Forearm'),Frame.Offset));
    P.Rotation:=Rig.JointWorldRot(Rig.JointIndexByName(Side[I]+'Hand'));
    P.Foot:=ToWorld(Frame.Feet[I].Ankle);
    P.Knee:=ToWorld(V3Add(Joint(Side[I]+'Calf'),Frame.Offset));
    P.KneeStep:=V3(0,0,0);P.ElbowStep:=P.KneeStep;P.HandStep:=P.KneeStep;
    P.Planted:=S.Gesture.StepLift[I]<0.00001;
    Require((Abs(P.Hand.Y)<3.0) and (Abs(P.Foot.Y)<2.0),'invalid joint');
    if Tick>0 then begin
      P.KneeStep:=V3Sub(P.Knee,Old[I].Knee);
      P.HandStep:=V3Sub(P.Hand,Old[I].Hand);
      P.ElbowStep:=V3Sub(P.Elbow,Old[I].Elbow);
      if Tick>1 then begin
        if (Trial=interrupt) and (Seed=21) then
          MaxJumpDelta:=Max(MaxJumpDelta,V3Len(V3Sub(P.KneeStep,Old[I].KneeStep)));
        if Trial in [applause,conversation,interrupt] then
          MaxGestureDelta:=Max(MaxGestureDelta,Max(V3Len(V3Sub(P.HandStep,Old[I].HandStep)),
            V3Len(V3Sub(P.ElbowStep,Old[I].ElbowStep))));
      end;
      D:=QuatMul(QuatConj(Old[I].Rotation),P.Rotation);
      A:=RadToDeg(2*ArcCos(EnsureRange(Abs(D.W),0,1)));
      MaxHandTurn:=Max(MaxHandTurn,A);
      MaxHandSpeed:=Max(MaxHandSpeed,V3Len(V3Sub(Old[I].Hand,P.Hand))/Dt);
      MaxElbowSpeed:=Max(MaxElbowSpeed,V3Len(V3Sub(Old[I].Elbow,P.Elbow))/Dt);
      if (Trial=turn) and Old[I].Planted and P.Planted then
        MaxSlip:=Max(MaxSlip,V3Len(V3Sub(Old[I].Foot,P.Foot)));
      if Trial in [sit,stoop] then
        Require(Abs(P.Foot.Y-Old[I].Foot.Y)<0.004,'step in support height');
    end;
    Old[I]:=P;
    if not (Trial in [sit,stoop,stay,waitSeated,liftFromHand,clapOnSeat]) then Exit;
    { A planted foot must still leave space for the calf behind the thigh,
      including the transition from ground support to standing. }
    V:=Joint(Side[I]+'Thigh');H:=Joint(Side[I]+'Calf');T:=Joint(Side[I]+'Foot');
    Require(V3Len(V3Sub(V,T))>=0.38*(V3Len(V3Sub(V,H))+V3Len(V3Sub(H,T))),
      'leg folded through shorts during low pose');
    if (S.Gesture.Seat>0.999) and (S.Gesture.Wave+S.Gesture.Clap<0.001) then begin
      { Closest point of the forearm segment to the supporting knee.
        Test the entire path to the ground, not just its two endpoints. }
      Arm:=V3Sub(P.Hand,P.Elbow);
      Knee:=V3Sub(ToWorld(V3Add(Joint(Side[I]+'Calf'),Frame.Offset)),P.Elbow);
      A:=EnsureRange(V3Dot(Knee,Arm)/Max(0.0001,V3Dot(Arm,Arm)),0,1);
      MinKneeClearance:=Min(MinKneeClearance,V3Len(V3Sub(Knee,V3Scale(Arm,A)))/Frame.Scale);
    end;
    J:=Rig.JointIndexByName(Side[I]+'Foot');
    AvatarGaitSole(Rig,J,Frame.Forward,H,T);
    Q:=QuatMul(Rig.JointWorldRot(J),QuatConj(Mat4ToQuat(Rig.BindWorld[J])));
    H:=V3Add(Frame.Feet[I].Ankle,QuatRotateV3(Q,H));
    T:=V3Add(Frame.Feet[I].Ankle,QuatRotateV3(Q,T));
    MaxSoleError:=Max(MaxSoleError,Abs(Min(Height(H),Height(T))));
    if (S.Gesture.GroundHand>0.999) and ((I=0)<>(S.Gesture.Side>=0)) then begin
      V:=V3Add(Joint(Side[I]+'Hand'),Frame.Offset);
      MaxPalmDrift:=Max(MaxPalmDrift,Abs(Height(V)-Frame.Scale*0.050));
      V:=V3Add(Knuckles(I),Frame.Offset);
      Require((Height(V)>0.008) and (Height(V)<0.065),'palm missed support plane');
    end;
  end;

  procedure CheckCall;
  var I,H:Integer;Q:TTripoVec4;
      Up,Ahead,Lateral,Lip,Eye,Tip,V:TTripoVec3;
  begin
    I:=Ord(S.Gesture.Side<0);
    H:=Rig.JointIndexByName('Head');
    Require(H>=0,'missing head');
    Q:=QuatMul(Rig.JointWorldRot(H),QuatConj(Mat4ToQuat(Rig.BindWorld[H])));
    Ahead:=QuatRotateV3(Q,Frame.Forward);
    Up:=QuatRotateV3(Q,V3(0,1,0));
    Lateral:=V3Scale(QuatRotateV3(Q,Frame.Lateral),S.Gesture.Side);
    Lip:=Joint('Face_LipLower');
    V:=V3Sub(Knuckles(I),Lip);
    Require(V3Len(V)<0.176*Frame.Scale,'call misses mouth');
    Require(V3Len(V)>0.055*Frame.Scale,'palm inside face');
    { A shout should still look like a shout from the side. Check in
      head space so that tracking a rider does not mask a face-covering hand. }
    Eye:=V3Scale(V3Add(Joint('Face_EyeL'),Joint('Face_EyeR')),0.5);
    Tip:=Joint(Side[I]+'Index3');
    V:=V3Sub(Tip,Lip);
    Require(V3Dot(V,Ahead)>0.035*Frame.Scale,'index against face');
    Require(V3Dot(V3Sub(Eye,Tip),Up)>0.005*Frame.Scale,'index across eyes');
    Require(V3Dot(V,Lateral)>0.010*Frame.Scale,'hand in front of mouth');
  end;

  procedure Exercise(Kind:TTrial;Variant:Integer;Slope:Single=0;
    CallSide:Integer=0;CallYaw:Single=0);
  var T,Target,Speed,Distance,Compact:Single;
      I,N,Contacts:Integer;
      Socket:THandSocket;
      V,Eye:TTripoVec3;
      Apart,Observed:Boolean;
  begin
    Trial:=Kind;Seed:=Variant;
    S:=Default(TSpectatorState);Angle:=0;
    S.Clock:=(Seed and 7)*0.713+0.37*(Seed div 8);
    S.Gesture:=WaitingGesture(Seed,S.Clock);
    case Kind of
      sit,stay:StartSpectatorRest(S,rpSeated);
      waitSeated,liftFromHand,clapOnSeat:begin
        StartSpectatorRest(S,rpSeated);S.Elapsed:=5.22;
        if Kind=clapOnSeat then S.Reaction:=1;
      end;
      stoop:StartSpectatorRest(S,rpSquatting);
      else ;
    end;
    Contacts:=0;Apart:=True;Observed:=False;
    for N:=0 to 372 do begin
      Tick:=N;
      Inc(Frames);
      T:=Tick*Dt;
      Speed:=0;if T>=0.68 then Speed:=6;
      Target:=0;
      case Kind of
        waitSeated:Speed:=0;
        liftFromHand,clapOnSeat:if T<2.1 then Speed:=0;
        turn:begin Speed:=0;Target:=1.52*Sin(1.13*T) end;
        conversation,interrupt:begin
          if (Kind=conversation) or (T<=1.45+0.075*((Seed shr 2) and 15)) then Speed:=0;
          Peer.Time:=T;Peer.First:=(Seed and 16)=0;
          Peer.ShowRider:=(Seed and 7) in [0,2,3,5];
          Peer.Yaw:=(1-2*((Seed shr 3) and 1))*(1.34+0.29*((Seed shr 2) and 3))-Angle;
          Peer.Pitch:=0.20*Cos(T);
          Target:=1.24*ArcTan((T-3.1)*1.32);
          if Peer.ShowRider and (T>=2.30) then Target:=1.57;
        end;
        else ;
      end;
      if Kind in [conversation,interrupt] then
        StepSpectator(S,Seed,Dt,7,Speed,False,False,Speed=0,False,False,@Peer)
      else StepSpectator(S,Seed,Dt,7,Speed,False,False,False,False,False);
      FacePasser(S,Seed,Dt,Target,0,False,Angle);
      if (Kind=shout) and (CallSide<>0) then begin
        S.Gesture.Side:=CallSide;
        S.Gesture.LookYaw:=CallYaw;
        S.Gesture.LookPitch:=0.11*Cos(T);
      end;
      S.Gesture.GroundX:=Slope;S.Gesture.GroundZ:=-0.5*Slope;
      PoseAvatarGait(Rig,0.12,0,False,Frame);
      PoseCharacterCheer(Rig,Frame,S.Gesture);
      for I:=0 to 1 do Measure(I);
      if Kind in [sit,stoop,stay] then begin
        Compact:=(Joint('Pelvis').Y+Frame.Offset.Y)/Frame.Scale;
        if Tick=12 then begin
          if Kind=stoop then Require((Compact>0.24) and (Compact<0.39),'squat depth')
          else Require((Compact>0.067) and (Compact<0.165),'seat height');
        end;
        if (Tick>210) and (Kind<>stay) then Require(Compact>0.79,'rise incomplete');
        if Kind=stay then Require(Compact<0.175,'stood during seated greeting');
        if Kind=sit then Observed:=Observed or (S.Gesture.GroundHand>0.999)
        else Observed:=Observed or (S.Gesture.Wave+S.Gesture.Clap>0.7);
      end;
      if Kind in [waitSeated,liftFromHand,clapOnSeat] then begin
        if Tick=110 then Require(S.Gesture.GroundHand>0.999,'missing seated hand rest');
        if Tick=360 then begin
          Require(S.Gesture.GroundHand=0,'hand stayed planted');
          Require((S.Gesture.Seat=0)=(Kind=liftFromHand),'wrong exit from hand rest');
        end;
        if S.Gesture.Clap>0.001 then Require(S.Gesture.GroundHand<0.001,'clapped through the ground');
      end;
      if S.Gesture.Clap>0.92 then begin
        Distance:=V3Len(V3Sub(Knuckles(0),Knuckles(1)))/Frame.Scale;
        Require(Distance>0.014,'palms crossed');
        { Distance alone misses interpenetrating fingers since the hands
          can be offset vertically while the fingertips cross sideways. }
        if Distance<0.055 then begin
          V:=V3Norm(V3Sub(Joint('L_Upperarm'),Joint('R_Upperarm')));
          Require(V3Dot(V,V3Sub(Joint('L_Middle3'),Joint('R_Middle3')))>0.012,
            'middle fingers crossed during applause');
          Require(V3Dot(V,V3Sub(Joint('L_Index3'),Joint('R_Index3')))>0.012,
            'index fingers crossed during applause');
        end;
        if Apart and (Distance<0.049) then begin Apart:=False;Inc(Contacts) end;
        if Distance>0.145 then Apart:=True;
      end;
      if (Kind=shout) and (S.Gesture.Lean>0.98) then begin
        CheckCall;
        Observed:=True;
      end;
      if (Kind in [film,signal]) and (S.Gesture.Wave>0.78) then begin
        Socket:=HandSocket(Rig,S.Gesture);
        Require(Socket.Valid and (Socket.Up.Y>0.63),'invalid or inverted item');
        Eye:=V3Scale(V3Add(Joint('Face_EyeL'),Joint('Face_EyeR')),0.5);
        V:=V3Sub(Eye,Socket.Position);
        if Kind=film then
          Require((V3Dot(Socket.Front,V3Norm(V))>0.64) and (V3Len(V)>0.155),'phone not facing reader')
        else begin
          V:=V3Sub(V,V3Scale(Socket.Up,EnsureRange(V3Dot(V,Socket.Up),-0.09,0.60)));
          Require(V3Len(V)>0.19,'flag shaft crosses face');
        end;
        Observed:=True;
      end;
    end;
    if Kind=clapOnSeat then Require(Contacts>=3,'lost seated claps');
    if Kind=applause then Require(Contacts>=4,'missing distinct clap impacts');
    if Kind in [sit,stoop,stay,signal,film,shout] then Require(Observed,'trial did not reach test pose');
  end;

  procedure CheckTurnContacts(Direction:Integer;SlopeX,SlopeZ:Single);
  var I,N,J:Integer;
      Q:TTripoVec4;
      H,T,A:TTripoVec3;
      LastHeel,LastToe:array[0..1] of TTripoVec3;
      Planted:array[0..1] of Boolean;
      Stable,Lifted:Boolean;
      ExtraY,Hole,MaxHeel,MaxPivot:Single;
  begin
    Trial:=turn;Seed:=18;
    S:=Default(TSpectatorState);Angle:=0;S.Action:=saWave;
    FillChar(Planted,SizeOf(Planted),0);
    FillChar(LastHeel,SizeOf(LastHeel),0);
    FillChar(LastToe,SizeOf(LastToe),0);
    Lifted:=False;MaxHeel:=0;MaxPivot:=0;
    for N:=0 to 359 do begin
      Tick:=N;Inc(Frames);
      S.Gesture:=WaitingGesture(Seed,N*Dt);
      S.ReturningToRest:=N>=157;
      FacePasser(S,Seed,Dt,Direction*1.7,0,False,Angle);
      { A common world plane must stay fixed when the pelvis changes yaw. }
      OrientSpectatorGround(S.Gesture,0,Angle,SlopeX,SlopeZ);
      ExtraY:=(SlopeX*S.Turn.Center.X+SlopeZ*S.Turn.Center.Y);
      PoseAvatarGait(Rig,0.12,0,False,Frame);
      PoseCharacterCheer(Rig,Frame,S.Gesture);
      for I:=0 to 1 do begin
        J:=Rig.JointIndexByName(Side[I]+'Foot');
        AvatarGaitSole(Rig,J,Frame.Forward,H,T);
        Q:=QuatMul(Rig.JointWorldRot(J),QuatConj(Mat4ToQuat(Rig.BindWorld[J])));
        A:=Frame.Feet[I].Ankle;
        H:=ToWorld(V3Add(A,QuatRotateV3(Q,H)));
        T:=ToWorld(V3Add(A,QuatRotateV3(Q,T)));
        H.Y:=H.Y+ExtraY*Frame.Scale;T.Y:=T.Y+ExtraY*Frame.Scale;
        Hole:=Min(H.Y-SlopeX*H.X-SlopeZ*H.Z,T.Y-SlopeX*T.X-SlopeZ*T.Z);
        Stable:=S.Gesture.StepLift[I]<0.00001;
        Require(Hole>=-0.0006,'sole below slope during turn');
        if Stable then Require(Abs(Hole)<0.0007,'lifted supporting foot');
        if (N>0) and Stable and Planted[I] then begin
          MaxHeel:=Max(MaxHeel,V3Len(V3Sub(H,LastHeel[I])));
          if S.Turn.Pivot and (S.Turn.Swing=I) then
            MaxPivot:=Max(MaxPivot,V3Len(V3Sub(T,LastToe[I])));
        end;
        Lifted:=Lifted or (Hole>0.009);
        Planted[I]:=Stable;LastHeel[I]:=H;LastToe[I]:=T;
      end;
    end;
    Writeln(ExtractFileName(Model),' side=',Direction,' grade=',SlopeX:0:3,
      ' heel_mm=',MaxHeel*1000:0:3,' toe_mm=',MaxPivot*1000:0:3);
    Require(Lifted and (MaxPivot>0.003),'missing step or heel pivot');
    Require(MaxHeel<0.0007,'pivot moved supporting heel');
    Require((Abs(Angle)<0.005) and (S.Turn.Center.LengthSqr<1e-7),'failed to return after turn');
  end;

  procedure CheckWalkStart(Kind,Variant:Integer);
  const
    { Includes a sustained side look, leaving mid-turn, a runner,
      a passing person and a straight start. }
    BeginAt:array[0..4] of Single=(2.8,0.94,2.8,0.94,2.8);
  var I,N,J,First:Integer;
      Phase,Speed,Target,Direction,Scale,Gx,Gz,Ground,MaxHeel,MaxWrist,MaxHip,PrevTravel:Single;
      H,T,A,W,P,OldP:TTripoVec3;Q:TTripoVec4;
      OldHeel,OldToe,OldWrist:array[0..1] of TTripoVec3;
      Moving,WasWalking:Boolean;
  begin
    Trial:=turn;Seed:=Variant;
    S:=Default(TSpectatorState);Angle:=0;S.Action:=saWave;
    Direction:=1-2*(Seed and 1);Phase:=0.12;Scale:=AvatarGaitScale(Rig);
    Speed:=0;MaxHeel:=0;MaxWrist:=0;MaxHip:=0;Gx:=0;Gz:=0;
    if (Seed and 2)<>0 then begin Gx:=0.132*Direction;Gz:=-0.112 end;
    First:=Round(BeginAt[Kind]/Dt);WasWalking:=False;
    OldP:=Default(TTripoVec3);
    FillChar(OldHeel,SizeOf(OldHeel),0);
    FillChar(OldToe,SizeOf(OldToe),0);
    FillChar(OldWrist,SizeOf(OldWrist),0);
    { Only the last standing frame and the first few frames on
      the move need full rig poses. Advance attention from the start. }
    for N:=1 to First+39 do begin
      Tick:=N;Moving:=False;PrevTravel:=S.Travel;
      if N<First then begin
        S.Gesture:=WaitingGesture(Seed,N*Dt);
        if Kind=4 then Target:=0 else Target:=1.7*Direction;
      end else begin
        if N=First then begin
          S.Elapsed:=0;S.Clock:=N*Dt;S.Duration:=3.1;
          if Kind=2 then S.Action:=saRun else S.Action:=saWalk;
        end;
        Target:=-Direction*1.47;
        if Kind=3 then begin
          Speed:=(N-First+1)*Dt*1.25;
          StepPassingPerson(S,Seed,Dt,36,2,Speed,True);
          Target:=0;Moving:=True;
        end else begin
          StepSpectator(S,Seed,Dt,13,2,True,False,False,False,True);
          Speed:=Abs(S.Speed);Moving:=Speed>0.12;
        end;
        Phase:=AdvanceGaitPhase(Phase,Dt,Speed,Scale,0);
      end;
      FacePasser(S,Seed,Dt,Target,0,Moving,Angle);
      if N<First-1 then Continue;
      Inc(Frames);
      OrientSpectatorGround(S.Gesture,S.Travel,Angle,Gx,Gz);
      Ground:=(Gx*S.Turn.Center.X+Gz*S.Turn.Center.Y)*Scale;
      PoseAvatarGait(Rig,Phase,Speed,False,Frame,0);
      PoseCharacterCheer(Rig,Frame,S.Gesture);
      P:=ToWorld(V3Add(Joint('Pelvis'),Frame.Offset));P.Y:=P.Y+Ground;
      if N>=First then MaxHip:=Max(MaxHip,V3Len(V3Sub(P,OldP)));
      OldP:=P;
      for I:=0 to 1 do begin
        J:=Rig.JointIndexByName(Side[I]+'Foot');
        AvatarGaitSole(Rig,J,Frame.Forward,H,T);
        Q:=QuatMul(Rig.JointWorldRot(J),QuatConj(Mat4ToQuat(Rig.BindWorld[J])));
        A:=Frame.Feet[I].Ankle;
        H:=ToWorld(V3Add(A,QuatRotateV3(Q,H)));H.Y:=H.Y+Ground;
        T:=ToWorld(V3Add(A,QuatRotateV3(Q,T)));T.Y:=T.Y+Ground;
        if (N>=First) and (PrevTravel<0.01) and (S.Travel>=0.01) then begin
          Require(Abs(H.Y-OldHeel[I].Y)<0.016,'heel jumped off the support plane');
          Require(Abs(T.Y-OldToe[I].Y)<0.016,'toe jumped off the support plane');
        end;
        OldToe[I]:=T;
        W:=ToWorld(V3Add(Joint(Side[I]+'Hand'),Frame.Offset));W.Y:=W.Y+Ground;
        if N>=First then begin
          MaxHeel:=Max(MaxHeel,V3Len(V3Sub(H,OldHeel[I])));
          MaxWrist:=Max(MaxWrist,V3Len(V3Sub(W,OldWrist[I])));
        end;
        OldHeel[I]:=H;OldWrist[I]:=W;
      end;
      WasWalking:=WasWalking or Moving;
      if Speed>=0.35 then Break;
    end;
    Require(WasWalking,'did not leave stance');
    Require(MaxHeel<0.054,'heel snap on gait entry');
    Require(MaxHip<0.027,'pelvis snap on gait entry');
    Require(MaxWrist<0.090,'hand snap on gait entry');
  end;

  procedure QuietStance(Variant:Integer);
  const Duration=16*60;
  var
    N,I:Integer;
    Pose:TCharacterCheer;
    D,Lo,Hi,PlantDrift,Fastest,MaxDelta,Prior,Speed,Delta,ArmMin,ArmMax:Single;
    Anchors:array[0..1] of TTripoVec3;
    ArmTravel:TTripoVec3;
  begin
    Trial:=stay;Seed:=Variant;
    Lo:=10;Hi:=-10;PlantDrift:=0;Fastest:=0;MaxDelta:=0;Delta:=0;Prior:=0;
    ArmMin:=10;ArmMax:=-10;
    for N:=0 to Duration do begin
      Tick:=N;
      PoseAvatarGait(Rig,0.27,0,False,Frame,0,0);
      Pose:=WaitingGesture(Seed,N*Dt);
      Pose.LookYaw:=0.68*Sin(N*Dt*0.84);
      Pose.GroundX:=0.036;Pose.GroundZ:=-0.057;
      PoseCharacterCheer(Rig,Frame,Pose);
      for I:=0 to 1 do begin
        if N=0 then Anchors[I]:=Frame.Feet[I].Ankle;
        PlantDrift:=Max(PlantDrift,V3Len(V3Sub(Anchors[I],Frame.Feet[I].Ankle)));
      end;
      D:=V3Dot(Frame.Offset,Frame.Lateral)/Frame.Scale;
      Lo:=Min(Lo,D);Hi:=Max(Hi,D);
      ArmTravel:=V3Sub(Joint('L_Hand'),Joint('L_Upperarm'));
      Speed:=V3Dot(Frame.Forward,ArmTravel)/Frame.Scale;
      ArmMin:=Min(ArmMin,Speed);ArmMax:=Max(ArmMax,Speed);
      if N>0 then begin
        Fastest:=Max(Fastest,Abs(D-Prior)/Dt);
        if N>1 then MaxDelta:=Max(MaxDelta,Abs((D-Prior)-Delta)/(Dt*Dt));
        Delta:=D-Prior
      end;
      Prior:=D;
    end;
    Require(PlantDrift<0.0007,'resting feet drift on slope');
    Require((Lo< -0.02) and (Hi>0.02) and (Hi-Lo>0.071) and
      (Hi-Lo<0.14),'standing load does not shift between supports');
    Require((Fastest<0.17) and (MaxDelta<0.52),'abrupt transfer');
    Require((ArmMax-ArmMin>0.07) and (ArmMax-ArmMin<0.18),'idle arm travel');
    Writeln(ExtractFileName(Model),' quiet seed=',Seed,' travel_mm=',(Hi-Lo)*1000:0:1,
      ' drift_mm=',PlantDrift*1000:0:3,' speed=',Fastest:0:3,
      ' accel=',MaxDelta:0:3,' hand_mm=',(ArmMax-ArmMin)*1000:0:1);
  end;

  procedure CheckLooseArms(WearSkirt:Boolean);
  const
    Duration=300;
  var
    N,I:Integer;Phase,Speed,X,Bend,Curl,MinBend,MaxBend,Peak,TipDelta:Single;
    MinIdle,MaxIdle,MinCurl,MaxCurl:array[0..1]of Single;
    Shoulder,Elbow,Hand,Knuckle,Tip,Arm,Forearm:TTripoVec3;
    Prior,Step:array[0..1]of TTripoVec3;
    Cue:TCharacterCheer;
  begin
    { Spontaneous stop, a quiet pause, and the first few strides.
      Test the dressed rig after both the gait and spectator IK passes. }
    Trial:=stay;Seed:=3+8*Ord(WearSkirt);
    Rig.ClothingRadiusX:=0.203;Rig.ClothingRadiusZ:=0.143;
    if WearSkirt then begin
      Rig.ClothingRadiusX:=0.222;Rig.ClothingRadiusZ:=0.150;
      Rig.ThighSide:=0.202;Rig.WaistSide:=0.167;Rig.WaistFront:=0.139;
    end;
    Phase:=0.37;Peak:=0;MinBend:=180;MaxBend:=0;
    for I:=0 to 1 do begin
      MinIdle[I]:=180;MaxIdle[I]:=0;MinCurl[I]:=180;MaxCurl[I]:=0;
    end;
    for N:=0 to Duration do begin
      Tick:=N;
      X:=EnsureRange((Abs(N*Dt-2.5)-0.58)/1.20,0,1);
      Speed:=1.45*X*X*(3-2*X);
      Phase:=AdvanceGaitPhase(Phase,Dt,Speed,AvatarGaitScale(Rig),0);
      PoseAvatarGait(Rig,Phase,Speed,False,Frame,0,0);
      Cue:=WaitingGesture(Seed,N*Dt+3);
      X:=EnsureRange(1-Speed/0.85,0,1);Cue.Rest:=X*X*(3-2*X);
      if Cue.Rest>0.001 then PoseCharacterCheer(Rig,Frame,Cue);
      for I:=0 to 1 do begin
        Shoulder:=Joint(Side[I]+'Upperarm');Elbow:=Joint(Side[I]+'Forearm');
        Hand:=Joint(Side[I]+'Hand');Knuckle:=Joint(Side[I]+'Middle1');Tip:=Joint(Side[I]+'Middle3');
        Arm:=V3Norm(V3Sub(Elbow,Shoulder));Forearm:=V3Norm(V3Sub(Hand,Elbow));
        Bend:=RadToDeg(ArcCos(EnsureRange(V3Dot(Arm,Forearm),-1.0,1.0)));
        MinBend:=Min(MinBend,Bend);MaxBend:=Max(MaxBend,Bend);
        Require(V3Dot(V3Sub(Forearm,Arm),Frame.Forward)>0.12,'passive elbow points sideways');
        if Speed=0 then begin
          MinIdle[I]:=Min(MinIdle[I],Bend);MaxIdle[I]:=Max(MaxIdle[I],Bend);
        end;
        if Speed>1.3 then begin
          Curl:=RadToDeg(ArcCos(EnsureRange(V3Dot(V3Norm(V3Sub(Knuckle,Hand)),
            V3Norm(V3Sub(Tip,Knuckle))),-1.0,1.0)));
          MinCurl[I]:=Min(MinCurl[I],Curl);MaxCurl[I]:=Max(MaxCurl[I],Curl);
        end;
        Tip:=V3Add(Tip,Frame.Offset);
        if N>=2 then begin
          TipDelta:=V3Len(V3Sub(V3Sub(Tip,Prior[I]),Step[I]));
          Peak:=Max(Peak,TipDelta);
        end;
        if N>0 then Step[I]:=V3Sub(Tip,Prior[I]);
        Prior[I]:=Tip;
      end;
    end;
    Require((MinBend>11) and (MaxBend<36),'free arm too straight or too tense');
    for I:=0 to 1 do begin
      Require(MaxIdle[I]-MinIdle[I]>0.35,'idle elbow frozen');
      Require((MinCurl[I]>18) and (MaxCurl[I]-MinCurl[I]>4),'walking fingers frozen');
    end;
    Require(Peak<0.007*Frame.Scale,'middle finger snaps at walking threshold');
    Writeln(ExtractFileName(Model),' free elbow=',MinBend:0:1,'..',MaxBend:0:1,
      ' middle finger second difference mm=',1000*Peak:0:2);
    Rig.ClothingRadiusX:=0;Rig.ClothingRadiusZ:=0;
    Rig.ThighSide:=0;Rig.WaistSide:=0;Rig.WaistFront:=0;
  end;

  procedure CheckGestureBraking;
  var I,N,J:Integer;Speed,Phase,Dist,Peak:Single;Prior:array[0..1]of TTripoVec3;
    Tip:TTripoVec3;Changed:Boolean;
  const Cases:array[0..6]of Integer=(8,1,2,11,4,5,7);
  begin
    Trial:=stay;Peak:=0;
    for J:=Low(Cases) to High(Cases)do begin
      Seed:=Cases[J];Speed:=1.4;Phase:=0.69;Changed:=False;
      S:=Default(TSpectatorState);S.Action:=saWalk;S.Duration:=0.75;S.Clock:=8.4;
      S.Gesture:=WaitingGesture(Seed,S.Clock);S.Gesture.Rest:=0;
      for N:=0 to 90 do begin
        Tick:=N;
        StepPassingPerson(S,Seed,Dt,12,5.5,Speed,True);
        if S.Action<>saWalk then Speed:=Speed+EnsureRange(-Speed*4,-4,2)*Dt;
        Phase:=AdvanceGaitPhase(Phase,Dt,Speed,AvatarGaitScale(Rig),0);
        PoseAvatarGait(Rig,Phase,Speed,False,Frame,0,0);
        if (S.Gesture.Rest>0.001) or (S.Gesture.WaitingPose in [wpPhone,wpFlag]) then
          PoseCharacterCheer(Rig,Frame,S.Gesture);
        for I:=0 to 1 do begin
          Tip:=V3Add(Joint(Side[I]+'Middle3'),Frame.Offset);
          if N>=52 then begin
            Dist:=V3Len(V3Sub(Tip,Prior[I]))/Frame.Scale;
            Peak:=Max(Peak,Dist);
            Require(Dist<0.064,'fingertip jumped from walk to greeting');
          end;
          Prior[I]:=Tip;
        end;
        Changed:=Changed or not(S.Action in [saWalk,saIdle]);
      end;
      Require(Changed,'no greeting during braking fixture');
    end;
    Writeln(ExtractFileName(Model),' braking peak finger step mm=',Peak*1000:0:1);
  end;

  procedure CheckKneeArc(Speed,Limit:Single);
  var I,N:Integer;Phase,Scale,Peak:Single;Knee,Step:TTripoVec3;
    Prior,PriorStep:array[0..1] of TTripoVec3;
  begin
    { At 60 Hz a bent leg can turn suddenly even though its average
      speed and ankle clearance are both correct. Measure changes in
      displacement through several heel strikes, including cycle wrap. }
    Phase:=0;Scale:=AvatarGaitScale(Rig);Peak:=0;
    for N:=0 to 372 do begin
      Tick:=N;PoseAvatarGait(Rig,Phase,Speed,Speed>2.5,Frame);
      for I:=0 to 1 do begin
        Knee:=V3Add(Joint(Side[I]+'Calf'),Frame.Offset);
        if N>0 then begin
          Step:=V3Sub(Knee,Prior[I]);
          if N>1 then Peak:=Max(Peak,V3Len(V3Sub(Step,PriorStep[I])));
          PriorStep[I]:=Step;
        end;
        Prior[I]:=Knee;
      end;
      Phase:=AdvanceGaitPhase(Phase,Dt,Speed,Scale,Ord(Speed>2.5));
    end;
    Writeln(ExtractFileName(Model),' gait_mps=',Speed:0:2,' knee_delta_mm=',1000*Peak:0:2);
    Require((Peak>0) and (Peak<Limit),'knee arc discontinuity');
  end;

begin
  Rig:=TTripoRig.Create;
  try
    if not Rig.LoadFromFile(Model) then raise Exception.Create('Cannot load '+Model);
    MaxJumpDelta:=0;MaxGestureDelta:=0;
    Frames:=0;MaxHandTurn:=0;MaxHandSpeed:=0;MaxElbowSpeed:=0;MaxSlip:=0;
    MaxSoleError:=0;MaxPalmDrift:=0;MinKneeClearance:=10;
    for Mirror:=-1 to 1 do if Mirror<>0 then begin
      CheckTurnContacts(Mirror,0,0);
      CheckTurnContacts(Mirror,0.107,-0.064);
      CheckTurnContacts(Mirror,-0.107,0.064);
    end;
    for Mirror:=0 to 4 do for YawIndex:=0 to 7 do CheckWalkStart(Mirror,YawIndex);
    Exercise(turn,3);
    Exercise(applause,0);
    Exercise(film,1);
    Exercise(signal,4);
    Exercise(shout,39);
    for Mirror:=-1 to 1 do if Mirror<>0 then
      for YawIndex:=-3 to 3 do Exercise(shout,39,0,Mirror,DegToRad(YawIndex*14));
    Exercise(conversation,25);
    Exercise(conversation,5);
    Exercise(interrupt,21);
    Exercise(interrupt,37);
    Exercise(interrupt,35);
    Exercise(interrupt,11);
    Exercise(sit,13);
    Exercise(sit,29,0.043);
    Exercise(sit,13,-0.082);
    Exercise(sit,29,0.092);
    Exercise(stoop,10,-0.067);
    Exercise(stay,5);
    Exercise(waitSeated,5,0.072);
    Exercise(liftFromHand,13,-0.082);
    Exercise(clapOnSeat,5,0.092);
    Writeln(ExtractFileName(Model),' samples=',Frames,' wrist_deg=',MaxHandTurn:0:2,
      ' hand_mps=',MaxHandSpeed:0:2,' elbow_mps=',MaxElbowSpeed:0:2,
      ' pivot_mm=',MaxSlip*1000:0:3,' sole_mm=',MaxSoleError*1000:0:3,
      ' hand_support_mm=',MaxPalmDrift*1000:0:3,' knee_clearance_mm=',MinKneeClearance*1000:0:2);
    Writeln('landing_delta_mm=',MaxJumpDelta*1000:0:2,' gesture_delta_mm=',MaxGestureDelta*1000:0:2);
    Require((MaxJumpDelta>0.005) and (MaxJumpDelta<0.035),'knee snap on landing');
    Require((MaxGestureDelta>0) and (MaxGestureDelta<0.030),'hand or elbow snap');
    Require(MaxHandTurn<20,'wrist snap');
    Require((MaxHandSpeed<4.8) and (MaxElbowSpeed<4.0),'arm discontinuity');
    Require(MaxSlip<0.0007,'double pivot translation');
    Require(MaxSoleError<0.002,'lost heel and toe contact');
    Require(MaxPalmDrift<0.005,'lost hand support');
    Require((MinKneeClearance>=0.085) and (MinKneeClearance<1),'forearm intersects knee');
    for Mirror:=0 to 5 do QuietStance(3+Mirror*8);
    CheckLooseArms(False);CheckLooseArms(True);CheckGestureBraking;
    CheckKneeArc(0.43,0.020);CheckKneeArc(1.40,0.030);CheckKneeArc(3.55,0.045);
  finally Rig.Free end;
end;

begin
  if ParamCount<>2 then raise Exception.Create('Pass paths to MEN.glb and FEM.glb');
  Run(ParamStr(1));Run(ParamStr(2));
  Writeln('PASS SpectatorKinematicsTests');
end.

program CharacterReactionTests;
{$mode objfpc}{$H+}
{ Run from the game directory. Check the same body, clothing and gesture
  paths used when a worker evaluates a spectator without a renderer. }
uses {$ifdef unix}cthreads,{$endif}
  SysUtils,Math,TripoRig,AvatarGait,CharacterCheer,CharacterRestSupport,GameSpectatorPoses,GameSpectatorBehavior,RiderFace;

procedure Check(Condition:Boolean;const MessageText:string);
begin
  if not Condition then raise Exception.Create(MessageText);
end;

procedure CheckBlink;
var I,Events,Last,Shortest,Longest:Integer;V,Prev,Delta:Single;
begin
  Events:=0;Last:=-1;Shortest:=MaxInt;Longest:=0;Prev:=0;Delta:=0;
  for I:=0 to 6000 do begin
    V:=RiderFaceBlink(I/200);
    Check((V>=0)and(V<=1),'Eyelid left its valid range');
    Check(Abs(V-RiderFaceBlink(I/200))<0.00001,'Blink changed on replay');
    if (V>0.6) and (Prev<=0.6) then begin
      Inc(Events);
      if Last>=0 then begin
        Shortest:=Min(Shortest,I-Last);
        Longest:=Max(Longest,I-Last);
      end;
      Last:=I;
    end;
    Delta:=Max(Delta,Abs(V-Prev));Prev:=V;
  end;
  Check((Events>=5)and(Events<=14)and(Longest>2*Shortest),'Uniform blink cadence');
  Check(Delta<0.13,'Lid snapped between samples');
  Check((RiderFaceBlink(1.85)>0.97)and(RiderFaceBlink(1.80)<RiderFaceBlink(1.90)),
    'Expected a quick close and a slower recovery');
  WriteLn('BLINK events=',Events,' delta_5ms=',Delta:0:3);
end;

procedure CheckPassingGroup(FPS:Integer);
var S:TSpectatorState;I:Integer;
    Dt,Time,Yaw,Target,Rate,Eye,Peak,EyeSpeed,Accel:Single;
begin
  S:=Default(TSpectatorState);S.Action:=saClap;
  Dt:=1/FPS;Yaw:=0;Peak:=0;EyeSpeed:=0;Accel:=0;
  FacePasser(S,0,0,0,0,False,Yaw);
  for I:=1 to 3*FPS do begin
    Time:=I*Dt;
    if Time<0.7 then Target:=-0.76*Time
    else Target:=Max(-0.74,1.30-1.6*(Time-0.7));
    Rate:=S.Turn.GazeRate;Eye:=S.Gesture.EyeYaw;
    FacePasser(S,0,Dt,Target,0,False,Yaw);
    Peak:=Max(Peak,Abs(S.Turn.GazeRate));
    Accel:=Max(Accel,Abs(S.Turn.GazeRate-Rate)/Dt);
    EyeSpeed:=Max(EyeSpeed,Abs(S.Gesture.EyeYaw-Eye)/Dt);
    if I=Round(0.82*FPS) then
      Check((S.Gesture.EyeYaw>0.20) and (S.Turn.Gaze<0),'Gaze did not precede the head');
  end;
  WriteLn('GROUP fps=',FPS,' yaw_rate=',Peak:0:3,' yaw_accel=',Accel:0:3,' eye_rate=',EyeSpeed:0:3);
  Check((Peak>1.8)and(Peak<2.8)and(Accel<16.0),'Head snapped between riders');
  Check((EyeSpeed<6.3) and (Abs(S.Turn.Gaze+0.74)<0.008),'Unsettled gaze');
end;

procedure CheckRelease;
var S:TSpectatorState;I:Integer;FinalHold:Single;
begin
  S:=Default(TSpectatorState);S.Action:=saClap;S.Duration:=3.0;
  for I:=1 to 181 do StepSpectator(S,3,1/60,4,4,False);
  FinalHold:=S.Gesture.SmileHold;
  Check((S.Gesture.Clap=0) and (FinalHold>0.30),'Smile ended with the hands');
  for I:=1 to 120 do StepSpectator(S,3,1/60,4,4,False);
  Check(S.Gesture.SmileHold=0,'Frozen smile after cheering');
  WriteLn('RELEASE cheeks=',FinalHold:0:3,' after_2s=',S.Gesture.SmileHold:0:3);
end;

procedure CheckCheer(R:TTripoRig);
var Job:TSpectatorPoseJob;Cache:TSpectatorPoseCache;
    I,Starts:Integer;Jaw,Peak,Low,Smiling,Prev,Delta:Single;
begin
  Cache:=TSpectatorPoseCache.Create;Job:=nil;
  try
    Job:=TSpectatorPoseJob.Create(R,Cache);
    Job.HasGesture:=True;
    Job.Gesture.Rest:=1;Job.Gesture.Side:=1;Job.Gesture.Clap:=1;
    Job.Gesture.Vigor:=0.86;Job.Gesture.ActionLength:=7;
    Peak:=0;Low:=1;Smiling:=0;Starts:=0;Delta:=0;Prev:=0;
    for I:=0 to 420 do begin
      Job.Gesture.ActionTime:=I/60;
      Job.Gesture.Phase:=0.91+I*0.026;
      Job.Calculate;
      Jaw:=Job.Face.Jaw;
      Check((Jaw>=0)and(Jaw<=1)and(Job.Face.Smile>=0)and(Job.Face.Smile<=1),
        'Expression out of range');
      if I>0 then begin
        Delta:=Max(Delta,Abs(Jaw-Prev));
        if (Prev<0.28)and(Jaw>=0.28) then Inc(Starts);
      end;
      if Jaw<0.08 then Smiling:=Max(Smiling,Job.Face.Smile);
      Peak:=Max(Peak,Jaw);Low:=Min(Low,Jaw);Prev:=Jaw;
    end;
    Check((Starts>=2)and(Peak>0.32)and(Low<0.05),'Clap held a fixed jaw');
    Check((Smiling>0.26)and(Delta<0.12),'Mouth and cheek timing');
    Job.Gesture.Clap:=0;Job.Gesture.Conversation:=1;Job.Gesture.Speaker:=0;
    Job.Calculate;Check(Job.Face.Jaw<0.001,'Listener still speaking');
    Job.Gesture.Speaker:=1;Job.Calculate;Check(Job.Face.Jaw>0.05,'Speaker did not react');
    Job.HasGesture:=False;Job.Calculate;Check(not Job.Face.Enabled,'Stale expression');
    WriteLn('CHEER starts=',Starts,' jaw=',Low:0:3,'..',Peak:0:3,' step=',Delta:0:3);
  finally Job.Free;Cache.Free end;
end;

procedure CheckPhone(R:TTripoRig);
var Job:TSpectatorPoseJob;Cache:TSpectatorPoseCache;
    I,S,I2,I3,H:Integer;Frame:TGaitFrame;Prefix:string;
    Tip,Axis,K,Previous:TTripoVec3;
    Height,Gap,Start,Travel,MaxStep:Single;
begin
  Cache:=TSpectatorPoseCache.Create;Job:=nil;
  try
    Job:=TSpectatorPoseJob.Create(R,Cache);
    Job.HasGesture:=True;
    Job.Gesture.Rest:=1;Job.Gesture.WaitingPose:=wpPhone;
    for S:=0 to 1 do begin
      Job.Gesture.Side:=2*S-1;
      if S=0 then Prefix:='L_' else Prefix:='R_';
      H:=R.JointIndexByName(Prefix+'Hand');
      I2:=R.JointIndexByName(Prefix+'Index2');I3:=R.JointIndexByName(Prefix+'Index3');
      Start:=0;Travel:=0;MaxStep:=0;Previous:=V3(0,0,0);
      for I:=-90 to 330 do begin
        Job.Gesture.Phase:=I/60;
        Job.Calculate;Job.Apply(R,Frame);
        Check(Job.Socket.Valid,'Missing reader phone');
        Axis:=V3Norm(V3Sub(R.JointWorldPos(I3),R.JointWorldPos(I2)));
        Tip:=V3Add(R.JointWorldPos(I3),V3Scale(Axis,0.014));
        if I>-90 then MaxStep:=Max(MaxStep,V3Len(V3Sub(Previous,Tip)));
        Previous:=Tip;
        K:=V3Sub(Tip,Job.Socket.Position);
        Height:=V3Dot(K,Job.Socket.Up);
        Gap:=V3Dot(K,Job.Socket.Front);
        { The fingertip centre stays above the glass through both taps
          and the drag. Test depth independently of the two arm lengths. }
        if (I=59) or (I=209) or ((I>=114)and(I<=150)) then begin
          Check((Gap>0.007)and(Gap<0.010),'Unstable fingertip depth');
          Check(Abs(V3Dot(K,V3Cross(Job.Socket.Up,Job.Socket.Front)))<0.025,'Tap missed screen');
          Check(V3Dot(V3Sub(R.JointWorldPos(H),Tip),Job.Socket.Front)>0.073,
            'Second hand turned back towards reader');
        end;
        if I=114 then Start:=Height;
        if I=150 then Travel:=Height-Start;
        if (I=86) or (I=181) then Check(Gap>0.016,'No release between taps');
      end;
      WriteLn('PHONE side=',S,' drag_mm=',Travel*1000:0:2,' max_step_mm=',MaxStep*1000:0:2);
      Check((Travel>0.030)and(Travel<0.037),'Missing scroll');
      Check(MaxStep<0.055,'Phone gesture jumped');
    end;
  finally Job.Free;Cache.Free end;
end;

procedure CheckStride(R:TTripoRig);
var I:Integer;Frame:TGaitFrame;L,H,UpperArm,Elbow,Hand:TTripoVec3;
    Angle,Reach,Pitch,MinElbow,MaxElbow,MinReach,MaxReach:Single;
  function AtJoint(const Name:string):TTripoVec3;
  begin Result:=R.JointWorldPos(R.JointIndexByName(Name)) end;
begin
  Pitch:=0;MinElbow:=180;MaxElbow:=0;MinReach:=1;MaxReach:=-1;
  for I:=0 to 119 do begin
    PoseAvatarGait(R,I/120,1.4,False,Frame);
    H:=AtJoint('Pelvis');UpperArm:=AtJoint('L_Upperarm');
    L:=V3Sub(V3Scale(V3Add(UpperArm,AtJoint('R_Upperarm')),0.5),H);
    Pitch:=Pitch+RadToDeg(ArcTan2(V3Dot(L,Frame.Forward),L.Y))/120;
    Elbow:=AtJoint('L_Forearm');Hand:=AtJoint('L_Hand');
    Angle:=RadToDeg(ArcCos(EnsureRange(V3Dot(V3Norm(V3Sub(Elbow,UpperArm)),
      V3Norm(V3Sub(Hand,Elbow))),-1,1)));
    Reach:=V3Dot(V3Sub(Hand,UpperArm),Frame.Forward)/Frame.Scale;
    MinElbow:=Min(MinElbow,Angle);MaxElbow:=Max(MaxElbow,Angle);
    MinReach:=Min(MinReach,Reach);MaxReach:=Max(MaxReach,Reach);
  end;
  Check((Pitch>1.3)and(Pitch<6),'Walking posture');
  Check((MinElbow>11)and(MaxElbow-MinElbow>8)and(MaxElbow<48),'Rigid elbow');
  Check((MinReach< -0.07)and(MaxReach>0.11),'Lost the back or forward arm swing');
  WriteLn('STRIDE pitch=',Pitch:0:2,' elbow=',MinElbow:0:2,'..',MaxElbow:0:2);
end;

procedure CheckRest(R:TTripoRig);
var State:TRigFitState;CopyRig:TTripoRig;Frame:TGaitFrame;Cue:TCharacterCheer;
    Knee:array[0..1] of Single;Feet:array[0..1,0..1] of TTripoVec3;
    I,J,Mode:Integer;MaxDrift:Single;
begin
  R.HasSkirt:=True;R.CaptureFit(State);
  R.HasSkirt:=False;R.RestoreFit(State);
  Check(R.HasSkirt,'Fitted skirt lost on restore');
  CopyRig:=R.ClonePoseSkeleton;
  try Check(CopyRig.HasSkirt,'Worker lost the skirt') finally CopyRig.Free end;
  for Mode:=0 to 1 do begin
    Cue:=Default(TCharacterCheer);Cue.Rest:=1;Cue.Side:=1;
    Cue.Squat:=1;Cue.Seat:=Mode;
    for I:=0 to 1 do begin
      R.HasSkirt:=I=1;
      PoseAvatarGait(R,0.38,0,False,Frame);
      PoseCharacterCheer(R,Frame,Cue);
      Knee[I]:=V3Len(V3Sub(R.JointWorldPos(R.JointIndexByName('L_Calf')),
        R.JointWorldPos(R.JointIndexByName('R_Calf'))))/Frame.Scale;
      for J:=0 to 1 do Feet[I,J]:=Frame.Feet[J].Ankle;
    end;
    MaxDrift:=0;
    for J:=0 to 1 do MaxDrift:=Max(MaxDrift,V3Len(V3Sub(Feet[1,J],Feet[0,J])));
    WriteLn('REST seat=',Mode,' knees=',Knee[0]:0:3,'/',Knee[1]:0:3,' feet_mm=',MaxDrift*1000:0:3);
    Check((Knee[1]<Knee[0]-0.035)and(Knee[1]>0.10),'Knees crossed or stretched the hem');
    Check(MaxDrift<0.002,'Wardrobe moved planted feet');
  end;
  R.HasSkirt:=False;
end;

{ Fit a small cloth patch to the actual bind frame. A pose-only clone must
  be able to solve its contacts after the source has changed wardrobe. }
procedure CheckRestContacts(Source:TTripoRig);
var R,W:TTripoRig;Fit:TRigFitState;Frame:TGaitFrame;Cue:TCharacterCheer;
    Hip,I,K:Integer;P:TTripoVec3;Gap,MaxGap,S:Single;

  procedure Place(Index,Joint:Integer;Below,Front:Single);
  var Bind:TTripoMat4;
  begin
    Bind:=Mat4Inverse(R.NativeInvBind[Joint]);
    R.Positions[Index]:=V3(Bind[12],Bind[13]-Below,Bind[14]+Front);
    R.Joints[Index]:=Default(TJointInf);R.Weights[Index]:=Default(TWeightInf);
    R.Joints[Index][0]:=Joint;R.Weights[Index][0]:=1;
  end;

begin
  R:=Source.Clone;
  try
    Hip:=R.JointIndexByName('Pelvis');
    S:=Abs(Mat4Inverse(R.NativeInvBind[Hip])[13]);
    Place(0,Hip,0.102*S,-0.085*S);
    Place(1,R.JointIndexByName('L_Calf'),0,0.052*S);
    Place(2,R.JointIndexByName('R_Calf'),0,0.052*S);
    BindRestSupport(R,0,1,1,2,fcSweatshirt);
    R.CaptureFit(Fit);
    BindRestSupport(R,-1,1,0,0,fcSkin);
    Check(Length(R.RestSupport.Seat)=0,'Empty fit retained the previous seat');
    R.RestoreFit(Fit);
    W:=R.ClonePoseSkeleton;
    try
      BindRestSupport(R,0,0,0,0,fcSkin);
      Check((Length(W.RestSupport.Seat)=1)and(W.RestSupport.Sleeve>0),'Lost seated fit');
      for K:=0 to 1 do Check(Length(W.RestSupport.Knees[K])=1,'Knee patch missing');
      Cue:=Default(TCharacterCheer);Cue.Rest:=1;Cue.Side:=1;
      Cue.Squat:=1;Cue.Seat:=1;Cue.StanceWidth:=0.107;Cue.Stagger:=0.037;Cue.HeelDraw:=1;
      MaxGap:=0;
      for I:=-1 to 1 do begin
        Cue.GroundX:=I*0.06;Cue.GroundZ:=-I*0.08;
        PoseAvatarGait(W,0.38,0,False,Frame);
        PoseCharacterCheer(W,Frame,Cue);
        P:=V3Add(Mat4MulPoint(W.SkinMatrix[Hip],R.Positions[0]),Frame.Offset);
        Gap:=P.Y-Cue.GroundX*P.X-Cue.GroundZ*P.Z;
        MaxGap:=Max(MaxGap,Abs(Gap));
      end;
      WriteLn('SEAT max_gap_mm=',MaxGap*1000:0:4);
      Check(MaxGap<0.002,'Seat does not follow the ground plane');
      W.HasSkirt:=True;
      for I:=-1 to 1 do begin
        Cue.GroundX:=I*0.06;Cue.GroundZ:=-I*0.08;
        PoseAvatarGait(W,0.38,0,False,Frame);
        PoseCharacterCheer(W,Frame,Cue);
        P:=V3Add(Mat4MulPoint(W.SkinMatrix[Hip],R.Positions[0]),Frame.Offset);
        Gap:=P.Y-Cue.GroundX*P.X-Cue.GroundZ*P.Z;
        Check(Abs(Gap-0.0016*Frame.Scale)<0.00015,'Skirt liner missing ground clearance');
      end;
    finally W.Free end;
  finally R.Free end;
end;

procedure CheckHeelTransfer(R:TTripoRig;FPS:Integer);
var S:TSpectatorState;Frame:TGaitFrame;Cue:TCharacterCheer;
    Previous,Speed:array[0..1] of TTripoVec3;
    V:TTripoVec3;I,J,Bank,Seen:Integer;Peak,Accel:Single;
begin
  Peak:=0;Accel:=0;
  for Bank:=-1 to 1 do begin
    S:=Default(TSpectatorState);S.Action:=saIdle;S.Gesture:=WaitingGesture(8,0);
    StartSpectatorRest(S,rpSeated);Seen:=0;
    for I:=1 to 3*FPS do begin
      StepSpectator(S,8,1/FPS,31,9,False);
      if S.PostureProgress>0.75 then Continue;
      if S.PostureProgress<0.33 then Break;
      Cue:=S.Gesture;Cue.GroundX:=Bank*0.08;Cue.GroundZ:=-Bank*0.12;
      PoseAvatarGait(R,0.38,0,False,Frame);PoseCharacterCheer(R,Frame,Cue);
      for J:=0 to 1 do begin
        if Seen>0 then begin
          V:=V3Scale(V3Sub(Frame.Feet[J].Ankle,Previous[J]),FPS/Frame.Scale);
          Peak:=Max(Peak,V3Len(V));
          if Seen>1 then Accel:=Max(Accel,FPS*V3Len(V3Sub(V,Speed[J])));
          Speed[J]:=V;
        end;
        Previous[J]:=Frame.Feet[J].Ankle;
      end;
      Inc(Seen);
    end;
    Check(Seen>FPS*0.8,'Missed the seated heel transfer');
  end;
  WriteLn('HEEL fps=',FPS,' peak_m_s=',Peak:0:3,' accel_m_s2=',Accel:0:3);
  { The longer slide is 242 mm with cubic easing over 0.30 * 2.18 s.
    Peak horizontal speed is 0.555 m/s. Allow for sole tilt on slopes. }
  Check(Peak<0.65,'Heel snapped at the seat to squat transition');
  Check(Accel<5.0,'Discontinuous heel speed while rising');
end;

procedure CheckModel(const Name:string);
var R:TTripoRig;
begin
  WriteLn(Name);
  R:=TTripoRig.Create;
  try
    Check(R.LoadFromFile('data/avatars/'+Name+'.glb'),'Missing model');
    CheckStride(R);CheckCheer(R);CheckPhone(R);CheckRest(R);CheckRestContacts(R);
    CheckHeelTransfer(R,30);CheckHeelTransfer(R,60);CheckHeelTransfer(R,144);
  finally R.Free end;
end;

begin
  CheckBlink;
  CheckPassingGroup(30);CheckPassingGroup(60);CheckPassingGroup(144);CheckRelease;
  CheckModel('FEM');CheckModel('MEN');CheckModel('RIDER');
  WriteLn('CHARACTER_REACTION_OK');
end.

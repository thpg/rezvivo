program SpectatorPoseWorkerTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} Classes,SysUtils,Math,CastleVectors,CastleQuaternions,TripoRig,AvatarGait,CharacterCheer,GameSpectatorPoses;

procedure CheckReading(R:TTripoRig;Job:TSpectatorPoseJob);
var I,J,H,B,Side,Kind:Integer;Frame:TGaitFrame;M:TTripoMat4;
    Eye,Dir,Ray,Target:TTripoVec3;Yaw,Pitch,D:Single;
begin
  Job.Speed:=0;Job.Blend:=0;Job.Slope:=0;Job.HasGesture:=True;
  H:=R.JointIndexByName('Head');
  for Kind:=0 to 1 do for Side:=0 to 1 do for I:=0 to 31 do begin
    Job.WatchVisible:=Kind=1;Job.WatchScale:=0.92+0.22*Side;
    Job.Gesture:=Default(TCharacterCheer);
    with Job.Gesture do begin
      Rest:=1;Phase:=I*0.37;SupportSide:=Cos(Phase);
      LookYaw:=0.52*Sin(Phase);LookPitch:=-0.08*Cos(Phase);
      if Job.WatchVisible then CheckWrist:=1 else WaitingPose:=wpPhone;
    end;
    Job.Gesture.Side:=2*Side-1;
    Job.Calculate;Job.Apply(R,Frame);
    if not Job.Socket.Valid then raise Exception.Create('No display in hand');
    if Job.WatchVisible then Target:=V3Add(Job.Socket.Position,V3Scale(Job.Socket.Front,0.02825*Job.WatchScale))
    else Target:=V3Add(Job.Socket.Position,V3Add(V3Scale(Job.Socket.Up,0.0235),V3Scale(Job.Socket.Front,0.0054)));
    Pitch:=Job.Face.Pitch;
    for J:=0 to 1 do begin
      if J=0 then B:=R.JointIndexByName('Face_EyeL') else B:=R.JointIndexByName('Face_EyeR');
      M:=R.SkinMatrix[H];Eye:=R.JointWorldPos(B);
      Dir:=V3Sub(Target,Eye);
      if (V3Len(Dir)<0.20) or (V3Len(Dir)>0.42) then raise Exception.Create('Uncomfortable reading reach');
      Yaw:=Job.Face.Yaw+(2*J-1)*Job.Face.Convergence;
      M[12]:=0;M[13]:=0;M[14]:=0;
      Ray:=Mat4MulPoint(M,V3(Sin(Yaw)*Cos(Pitch),-Sin(Pitch),Cos(Yaw)*Cos(Pitch)));
      D:=V3Dot(Ray,Job.Socket.Front);
      if D>-0.77 then raise Exception.Create('Display faces away from the reader');
      { Both eye rays land near the centre, leaving room for the small
        autonomous eye movements that are added during face evaluation. }
      if V3Len(V3Sub(Dir,V3Scale(Ray,V3Dot(Dir,Job.Socket.Front)/D)))>0.006 then
        raise Exception.Create('Gaze missed the display');
    end;
  end;
  Job.Gesture.CheckWrist:=0;Job.Calculate;
  if Job.Face.Convergence<>0 then raise Exception.Create('Kept reading a lowered watch');
end;

procedure CheckFittedReading(Body:TTripoRig);
var R:TTripoRig;Job:TSpectatorPoseJob;Cache:TSpectatorPoseCache;J:Integer;
begin
  R:=Body.ClonePoseSkeleton;Cache:=TSpectatorPoseCache.Create;Job:=nil;
  try
    { Lengthen the torso while retaining the original inverse binds,
      just like a fitted actor on the native skin path. }
    J:=R.JointIndexByName('Spine01');
    R.BindLocal[J][13]:=R.BindLocal[J][13]+0.065;
    R.RecomputeBindWorld(True);
    Job:=TSpectatorPoseJob.Create(R,Cache);
    CheckReading(R,Job);
  finally Job.Free;Cache.Free;R.Free end;
end;

var R:array[0..2] of TTripoRig;
  C:array[0..1] of TSpectatorPoseCache;
  J:array[0..2] of TSpectatorPoseJob;
  W:array[0..1] of TSpectatorPoseWorker;
  Frame:TGaitFrame;I,K,Pass,Hits,Bone:Integer;Start:QWord;
  Rest:array[0..2] of array of TVector4;
  Serial:array[0..299,0..2] of TPedestrianExpression;
  Q:TTripoVec4;Local:TQuaternion;D:TTripoMat4;Expected:Single;
begin
  for I:=0 to 1 do begin C[I]:=TSpectatorPoseCache.Create;W[I]:=TSpectatorPoseWorker.Create end;
  try
    for I:=0 to 2 do begin
      R[I]:=TTripoRig.Create;
      if not R[I].LoadFromFile(ParamStr(1+I div 2)) then raise Exception.Create('Cannot load test rig');
      J[I]:=TSpectatorPoseJob.Create(R[I],C[I div 2]);
      J[I].ReadShadow:=True;
      SetLength(Rest[I],R[I].JointCount);
      for Bone:=0 to High(Rest[I]) do Rest[I][Bone]:=Vector4(0,1,0,Bone*0.003);
      J[I].Joints.SetRest(Rest[I]);
    end;
    for Pass:=0 to 3 do begin
      SpectatorVerifyPoses:=Pass=0;SpectatorCacheEnabled:=Pass<>1;Hits:=0;Start:=GetTickCount64;
      for K:=0 to 299 do begin
        for I:=0 to 2 do begin
          if (K mod 50<42) then begin J[I].Phase:=0.38;J[I].Speed:=0;J[I].Blend:=0 end
          else begin J[I].Phase:=Frac((K+I)*0.036);J[I].Speed:=1+0.8*I;J[I].Blend:=I*0.23 end;
          J[I].HasGesture:=K mod 7<>0;
          J[I].Gesture.Phase:=K*0.038+I;J[I].Gesture.Rest:=0.7;J[I].Gesture.Side:=1-I;
          J[I].Gesture.Wave:=0.3+I*0.3;J[I].Gesture.GroundX:=0.013;J[I].Gesture.GroundZ:=-0.02;
          J[I].Gesture.WaitingPose:=TWaitingPose((K div 4+I) mod (Ord(High(TWaitingPose))+1));
          J[I].Gesture.WaveStyle:=TWaveStyle((K div 7+I) mod (Ord(High(TWaveStyle))+1));
          J[I].Slope:=0.09*Ord(K mod 50>=42);
          J[I].Gesture.Conversation:=0.25;J[I].Gesture.Dance:=0;
          J[I].Gesture.LookYaw:=0.81*Sin(K*0.032+I);
          J[I].Gesture.Stagger:=0.014*(I-1);J[I].Gesture.StanceWidth:=0.019;
          J[I].Gesture.FootYaw[0]:=0.22*Sin(K*0.05);J[I].Gesture.FootYaw[1]:=-J[I].Gesture.FootYaw[0];
          J[I].Gesture.StepLift[0]:=Sqr(Max(0.0,Sin(K*0.05)));J[I].Gesture.Clap:=0;
          if (I=2) and (HandItemFor(J[I].Gesture.WaitingPose)=hiNone) then J[I].Gesture.Clap:=0.87;
          with J[I] do begin
            Gesture.Squat:=0;Gesture.Seat:=0;Gesture.Point:=0;Gesture.Speaker:=0;
            Gesture.ActionTime:=K*0.016;Gesture.ActionLength:=4.8;
            WatchVisible:=HasGesture and (Gesture.WaitingPose in [wpEasy,wpHip]);
            if (I=0) and (K mod 50<42) and (HandItemFor(Gesture.WaitingPose)=hiNone) then begin
              Gesture.Squat:=Min(1.0,(K mod 50)/15);
              Gesture.Seat:=EnsureRange(((K mod 50)-12)/17,0,1);
            end else if (I=2) and (K mod 4=0) then begin
              Gesture.Speaker:=0.75;Gesture.Point:=0.60;
              Gesture.ConversationSide:=-1;Gesture.Conversation:=0.85;
              Gesture.Clap:=0;Gesture.Wave:=0;
            end;
          end;
          if I=1 then begin J[I].Gesture.Wave:=0;J[I].Gesture.Conversation:=0;J[I].Gesture.Dance:=0.85 end;
        end;
        if Pass in [0,3] then begin
          W[0].Submit(J[0]);W[1].Submit(J[1]);J[2].Calculate;W[0].Collect;W[1].Collect;
        end else for I:=0 to 2 do J[I].Calculate;
        for I:=0 to 2 do begin
          J[I].Apply(R[I],Frame);
          with J[I].ShadowPose do begin
            if (Scale<0.7) or (Scale>1.3) or (Point[3].Y<Point[1].Y+0.25) then
              raise Exception.Create('Invalid person shadow scale or axis');
            if (Point[9].Y>Point[1].Y+0.08) or (Point[16].Y>Point[1].Y+0.08) then
              raise Exception.Create('Invalid person shadow feet');
            for Bone:=1 to High(Point) do
              if ((Point[Bone]-Center).Length>Radius) or (Abs(Point[Bone].Y-Center.Y)>HalfHeight) or
                 (Hypot(Point[Bone].X-Center.X,Point[Bone].Z-Center.Z)>HalfWidth) then
                raise Exception.Create('Joint outside person shadow');
            with R[I].JointWorldPos(R[I].JointIndexByName('R_Forearm')) do
              if (Point[12]-Vector3(X,Y,Z)).LengthSqr>1e-8 then
                raise Exception.Create('Shadow and skin use different poses');
          end;
          if J[I].WatchVisible and (not J[I].Socket.Valid or
            (Abs(V3Dot(J[I].Socket.Up,J[I].Socket.Front))>0.0001)) then
            raise Exception.Create('Invalid watch attachment');
          with J[I].Face do begin
            if Enabled<>J[I].HasGesture then raise Exception.Create('Gesture/face mismatch');
            if Enabled then begin
              if not ((Smile>0) and (Smile<=1) and (Jaw>=0) and (Jaw<1)) then
                raise Exception.Create('Expression out of range');
              if (Pitch>0)<>(J[I].Gesture.WaitingPose=wpPhone) then
                raise Exception.Create('Unexpected phone gaze');
            end else if Abs(Jaw)+Abs(Smile)+Abs(Strain)+Abs(Yaw)+Abs(Pitch)<>0 then
              raise Exception.Create('Retained inactive expression');
            if Pass=0 then Serial[K,I]:=J[I].Face
            else if (Serial[K,I].Enabled<>Enabled) or (Serial[K,I].Jaw<>Jaw)
              or (Serial[K,I].Smile<>Smile) or (Serial[K,I].Strain<>Strain)
              or (Serial[K,I].Yaw<>Yaw) or (Serial[K,I].Pitch<>Pitch)
              or (Serial[K,I].Convergence<>Convergence) then
                raise Exception.Create('Worker and serial expressions differ');
          end;
          if J[I].CacheHit then Inc(Hits);
          if Pass<>0 then Continue;
          if not J[I].Joints.Matches(R[I],Rest[I]) then raise Exception.Create('Native gait inputs differ');
          for Bone:=0 to R[I].JointCount-1 do begin
            Q:=R[I].DeltaQuat(Bone);
            Local:=CastleQuaternions.QuatFromAxisAngle(Rest[I][Bone])*Quaternion(Vector4(Q.X,Q.Y,Q.Z,Q.W));
            if not TVector4.PerfectlyEquals(Local.ToAxisAngle,J[I].Joints.LocalRotations[Bone]) then
              raise Exception.Create('Native joint rotation differs');
            D:=R[I].Delta[Bone];
            Expected:=ArcTan2(D[6],D[10]);
            if Expected<>J[I].Joints.Angles[3*Bone] then raise Exception.Create('Native joint angle X differs');
            Expected:=ArcTan2(-D[2],Sqrt(Sqr(D[0])+Sqr(D[1])));
            if Expected<>J[I].Joints.Angles[3*Bone+1] then raise Exception.Create('Native joint angle Y differs');
            Expected:=ArcTan2(D[1],D[0]);
            if Expected<>J[I].Joints.Angles[3*Bone+2] then raise Exception.Create('Native joint angle Z differs');
          end;
          Rest[I][0].W:=0.5;
          if J[I].Joints.Matches(R[I],Rest[I]) then raise Exception.Create('Stale rest pose accepted');
          Rest[I][0].W:=0;
        end;
      end;
      if SpectatorCacheEnabled and (Hits<700) then raise Exception.Create('Repeated poses missed the cache');
      Writeln('mode=',Pass,' poses=900 hits=',Hits,' ms=',GetTickCount64-Start);
    end;
    CheckReading(R[0],J[0]);CheckReading(R[2],J[2]);CheckFittedReading(R[0]);
    J[0].ReadShadow:=False;J[0].Calculate;
    if J[0].ShadowPose.Scale<>0 then raise Exception.Create('Retained daytime shadow');
  finally
    for I:=0 to 1 do W[I].Free;
    for I:=0 to 2 do begin J[I].Free;R[I].Free end;
    for I:=0 to 1 do C[I].Free;
  end;
end.

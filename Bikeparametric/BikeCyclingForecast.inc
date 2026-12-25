{ The contact predictors operate entirely in rig space. The same kernels
  are used at load time, by the future job and for final exact contact. }
type TWristSolution=record
  Upper,Middle,EndQ,Natural:TTripoVec4;
  Elbow,Palm,Axis,NextOffset:TTripoVec3;
end;

function FootOrientation(const Leg:TGpuShLeg;const Tgt,Hint:TTripoVec3;
  const FootTurn:TTripoVec4;var Aim:TTripoVec3;FirstPass:Integer;LastPass:Integer=2):TTripoVec4;
var ContactLower,ContactAxis,Mid,Root,UDir,MDir,pM:TTripoVec3;
    ContactLength:Single;Pass:Integer;qU,qMpre,qM,qEnat,qE:TTripoVec4;
begin
  with Leg do begin
    Root:=HP;
        ContactLower := V3Add(V3Scale(AXE, L2),
          QuatRotateV3(QuatMul(QuatConj(MR), ER), CT));
        ContactLength := V3Len(ContactLower);
        ContactAxis := V3Norm(ContactLower);
        for Pass := FirstPass to LastPass do
        begin
          Mid := ShSolveJoint(Root, Aim, L1, ContactLength, Hint,
            0.02 * (L1 + ContactLength));
          UDir := V3Norm(V3Sub(Mid, Root));
          qU := QuatMul(QuatFromTo(QuatRotateV3(UR, AXM), UDir), UR);
          pM := V3Add(Root, V3Scale(UDir, L1));
          qMpre := QuatMul(qU, QuatMul(QuatConj(UR), MR));
          MDir := V3Norm(V3Sub(Aim, pM));
          qM := QuatMul(QuatFromTo(QuatRotateV3(qMpre, ContactAxis), MDir), qMpre);
          qEnat := QuatMul(qM, QuatMul(QuatConj(MR), ER));
          qE := QuatMul(FootTurn, qEnat);
          Aim := V3Add(Tgt, V3Sub(QuatRotateV3(qEnat, CT), QuatRotateV3(qE, CT)));
        end;
    Result:=qE;
  end;
end;

procedure SolveGrip(const Input:TGripSample;Side:Integer;const Offset:TTripoVec3;out Sol:TWristSolution);
var Root,Tgt,Hint,Mid,Aim,RequestedAim,Sv,UDir,MDir,pM,FoAxis,NewAim,HandPos:TTripoVec3;
    qU0,qU,qMpre,qM,qEnat,qE:TTripoVec4;
    Reach,Sl,GripWeight,Pron:Single;Pass:Integer;
begin
  Root:=Input.Root;Tgt:=Input.Target;Hint:=Input.Hint;qU0:=Input.Shoulder;
  GripWeight:=Input.Weight;Pron:=Input.Pron;
  with Input.Arm do begin
        Aim:=V3Add(Tgt,Offset);  Reach := L1 + L2;
        pM := V3(0, 0, 0);
        for Pass := 0 to 7 do
        begin
          RequestedAim := Aim;
          Sv := V3Sub(Aim, Root);  Sl := V3Len(Sv);
          if Sl > Reach * 0.999 then
            Aim := V3Add(Root, V3Scale(Sv, Reach * 0.999 / Sl));
          Mid := ShSolveJoint(Root, Aim, L1, L2, Hint);
          UDir := V3Norm(V3Sub(Mid, Root));
          qU := QuatMul(QuatFromTo(QuatRotateV3(qU0, AXM), UDir), qU0);
          pM := V3Add(Root, V3Scale(UDir, L1));
          qMpre := QuatMul(qU, QuatMul(QuatConj(UR), MR));
          MDir := V3Norm(V3Sub(Aim, pM));
          qM := QuatMul(QuatFromTo(QuatRotateV3(qMpre, AXE), MDir), qMpre);
          qEnat := QuatMul(qM, QuatMul(QuatConj(MR), ER));
          FoAxis := V3Norm(V3Sub(Aim, pM));
          qE:=RiderGripPoseOrientation(qEnat,Input.Grip,FoAxis,HandForward,GripWeight,
            Pron,Input.Level,Side,Input.WristLimit);
          HandPos := V3Add(pM, V3Scale(MDir, L2));
          NewAim := V3Sub(Tgt, QuatRotateV3(qE, CT));
          if V3Len(V3Sub(NewAim, RequestedAim)) < 1e-5 then Break;
          if Pass = 0 then Aim := NewAim
          else Aim := V3Add(Aim, V3Scale(V3Sub(NewAim, Aim), 0.35));
        end;
    Sol.Upper:=qU;Sol.Middle:=qM;Sol.EndQ:=qE;Sol.Natural:=qEnat;
    Sol.Elbow:=pM;Sol.Palm:=HandPos;Sol.Axis:=FoAxis;
    Sol.NextOffset:=V3Sub(NewAim,Tgt);
  end;
end;

function SimilarFit(const A,B:TCrankFit):Boolean;
begin
  Result:=(A.Direction=B.Direction) and (Abs(A.Stance-B.Stance)<0.0001) and
    (Abs(A.Ankle-B.Ankle)<2.0) and (Abs(A.Knee-B.Knee)<0.04) and
    ((A.RightArm-B.RightArm).LengthSqr<1e-8) and ((A.LeftArm-B.LeftArm).LengthSqr<1e-8) and
    CompareMem(@A.Legs,@B.Legs,SizeOf(A.Legs)) and
    ((A.Inv.MultPoint(A.Center)-B.Inv.MultPoint(B.Center)).LengthSqr<Sqr(0.055)) and
    ((A.Inv.MultDirection(A.RightArm)-B.Inv.MultDirection(B.RightArm)).LengthSqr<Sqr(0.02));
end;

constructor TCyclingForecast.Create;
begin inherited;FTask:=TRiderFrameTask.Create end;
destructor TCyclingForecast.Destroy;
begin FTask.Free;inherited end;

procedure TCyclingForecast.Invalidate;
begin FHaveCycle:=False;FHaveHands:=False;FHavePrevious:=False;FValid:=False end;

procedure TCyclingForecast.Calculate;
var I,Side:Integer;Angle,Sn,Cs,Flex:Single;W:TWristSolution;
    Crank,P:TVector3;Target,Aim,H:TTripoVec3;Turn:TTripoVec4;
begin
  for Side:=0 to 1 do if FBackHands[Side].Arm.Ok then begin
    SolveGrip(FBackHands[Side],Side,V3(0,0,0),W);
    FBackOffsets[Side]:=W.NextOffset;
  end;
  if not FBake then Exit;
  { Cache two iterations of the shoe/contact solve over a complete turn.
    A final pass uses the actual pelvis, crank and foot angle at display. }
  with FBackFit do for Side:=0 to 1 do if Legs[Side].Ok then begin
    if Side=0 then Crank:=RightArm else Crank:=LeftArm;
    H:=V3Add(Hint,V3Scale(Flare,Knee*(1-2*Side)));
    for I:=0 to High(FBackCycle[Side]) do begin
      Angle:=Direction*I*(2*Pi/Length(FBackCycle[Side]));SinCos(Angle,Sn,Cs);
      P:=Inv.MultPoint(Center+Vector3(Crank.X*Cs-Crank.Y*Sn,Crank.X*Sn+Crank.Y*Cs,Stance*(1-2*Side)));
      Target:=V3(P.X,P.Y,P.Z);Aim:=Target;
      if Side=0 then Turn:=Yaw else Turn:=QuatConj(Yaw);
      Flex:=-DegToRad(BicycleAnkleFlexCurve(90-RadToDeg(ArcTan2(Crank.Y,Crank.X)+Angle),Ankle));
      Turn:=QuatMul(Turn,QuatFromAxisAngle(Lean.X,Lean.Y,Lean.Z,Flex));
      FootOrientation(Legs[Side],Target,H,Turn,Aim,0,1);
      FBackCycle[Side,I]:=V3Sub(Aim,Target);
    end;
  end;
end;

procedure TCyclingForecast.Poll;
var Frame:QWord;
begin
  Frame:=TFramesPerSecond.RenderFrameId;
  if (FLastFrame<>0) and (Frame>FLastFrame+4) then Invalidate;
  FLastFrame:=Frame;
  if not FTask.TryTake(Frame) then Exit;
  if not FValid or FTask.Failed then begin RejectFrameResult;Exit end;
  FHaveHands:=True;FHands:=FBackHands;FOffsets:=FBackOffsets;
  if FBake then begin FFit:=FBackFit;FCycle:=FBackCycle;FHaveCycle:=True end;
end;

procedure TCyclingForecast.Schedule(const Fit:TCrankFit;const Hands:TGripSamples);
var I:Integer;D:TTripoVec3;
begin
  if not FTask.Pending then begin
    FBackHands:=Hands;FBake:=not FHaveCycle;
    if FBake then FBackFit:=Fit;
    if FHavePrevious then for I:=0 to 1 do begin
      D:=V3Sub(Hands[I].Target,FPrevious[I].Target);
      if V3Len(D)<0.02 then FBackHands[I].Target:=V3Add(Hands[I].Target,D);
    end;
    FValid:=FTask.TrySubmit(fwCycling,FLastFrame,@Calculate);
  end;
  FPrevious:=Hands;FHavePrevious:=True;
end;

function TCyclingForecast.FootSeed(Side:Integer;Phase:Single;out Offset:TTripoVec3):Boolean;
var I,N:Integer;T:Single;
begin
  Result:=FHaveCycle;if not Result then Exit;
  N:=Length(FCycle[Side]);T:=(Phase-Floor(Phase))*N;I:=Floor(T) mod N;T:=Frac(T);
  Offset:=V3Add(V3Scale(FCycle[Side,I],1-T),V3Scale(FCycle[Side,(I+1) mod N],T));
end;

function TCyclingForecast.HandSeed(Side:Integer;const Input:TGripSample;out Offset:TTripoVec3):Boolean;
begin
  Offset:=V3(0,0,0);
  Result:=FHaveHands and FHands[Side].Arm.Ok and
    (V3Len(V3Sub(Input.Target,FHands[Side].Target))<0.035) and
    (V3Len(V3Sub(Input.Root,FHands[Side].Root))<0.035) and
    (Abs(Input.Weight-FHands[Side].Weight)<0.1);
  if Result then Offset:=FOffsets[Side];
end;

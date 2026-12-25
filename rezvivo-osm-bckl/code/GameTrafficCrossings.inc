{ Short physical path intents are published by every road user before the
  shared physics tick. No scene queries, map IDs, or per-frame allocations.
  Motor junctions and crossing cycle/foot paths use the same admission. }
function TLaneManager.HasMotorTraffic:Boolean;
var I:Integer;
begin
  for I:=0 to FCount-1 do if FRiders[I].Active and
    (FRiders[I].Kind=tpkVehicle)then Exit(True);
  Result:=False;
end;

procedure TLaneManager.SetTrafficIntent(AHandle:Integer;const Intent:TTrafficIntent);
var Reduced:TTrafficIntent;I,N:Integer;A,B,D,Error,RoadError:TVector3;L,T:Single;
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  Reduced:=Intent;Reduced.Count:=0;
  for I:=0 to Min(High(Intent.Points),Intent.Count-1)do begin
    N:=Reduced.Count;
    if N>=2 then begin
      A:=Reduced.Points[N-2].Position;B:=Reduced.Points[N-1].Position;
      D:=Intent.Points[I].Position-A;L:=D.LengthSqr;
      if L>1e-8 then begin
        T:=TVector3.DotProduct(B-A,D)/L;Error:=B-(A+D*T);
        RoadError:=Reduced.Points[N-1].RoadCenter-(Reduced.Points[N-2].RoadCenter+
          (Intent.Points[I].RoadCenter-Reduced.Points[N-2].RoadCenter)*T);
        { Remove redundant samples, not bends or elevation changes. Keep the
          signed arc-distance mapping too: the stop line must not move. }
        if(T>0)and(T<1)and(Error.LengthSqr<=1e-8)and(RoadError.LengthSqr<=1e-8)and
          (Abs(Reduced.Points[N-1].BendSpeedSquared-(Reduced.Points[N-2].BendSpeedSquared+
           (Intent.Points[I].BendSpeedSquared-Reduced.Points[N-2].BendSpeedSquared)*T))<0.001)and
          (Abs(Reduced.Points[N-1].RoadHalfWidth-(Reduced.Points[N-2].RoadHalfWidth+
           (Intent.Points[I].RoadHalfWidth-Reduced.Points[N-2].RoadHalfWidth)*T))<0.001)and
          (Abs(Reduced.Points[N-1].Distance-(Reduced.Points[N-2].Distance+
           (Intent.Points[I].Distance-Reduced.Points[N-2].Distance)*T))<0.001)then Dec(Reduced.Count);
      end;
    end;
    Reduced.Points[Reduced.Count]:=Intent.Points[I];Inc(Reduced.Count);
  end;
  FRiders[AHandle].Intent:=Reduced;
end;

function TLaneManager.PairCrossing(A,B:Integer):PTrafficCrossing;
var T:Integer;
begin
  Result:=nil;
  if(A<0)or(B<0)or(A>=FCrossingStride)or(B>=FCrossingStride)or(A=B)then Exit;
  if A>B then begin T:=A;A:=B;B:=T end;
  Result:=@FCrossings[A*FCrossingStride+B];
end;

procedure TLaneManager.ClearCrossings(AHandle:Integer);
var I:Integer;C:PTrafficCrossing;
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  FForecastNext:=0;
  if AHandle<Length(FForecast) then FForecast[AHandle].TouchUntil:=0;
  FRiders[AHandle].Intent.Count:=0;FRiders[AHandle].CrossingTicket:=0;
  ClearRecovery(AHandle);
  FRiders[AHandle].CrossingSeen:=False;
  FRiders[AHandle].CrossingGranted:=False;
  FRiders[AHandle].CrossingOccupied:=False;
  FRiders[AHandle].CrossingExitBlocker:=-1;
  FRiders[AHandle].BypassActive:=False;FRiders[AHandle].BypassReturning:=False;
  FRiders[AHandle].BypassQueryIn:=0;FRiders[AHandle].BypassBlocker:=-1;
  FRiders[AHandle].BypassPath.Count:=0;FRiders[AHandle].BypassProgress:=0;
  for I:=0 to FCount-1 do begin
    if (FRiders[I].PassingTime>0) and (FRiders[I].PassingPeer=AHandle) then FRiders[I].PassingTime:=0;
    C:=PairCrossing(AHandle,I);if C<>nil then C^.Active:=False;
  end;
end;

procedure TLaneManager.SetTrafficRoads(const Roads:TTravelRoads);
begin
  FTrafficRoads:=Roads;
end;

function TrafficIntentAt(const Path:TTrafficIntent;Distance:Single;
  out Position,Direction:TVector3):Boolean;
var I:Integer;L,T:Single;
begin
  Result:=False;
  if(Path.Count<2)or(Distance<Path.Points[0].Distance-0.01)or
    (Distance>Path.Points[Path.Count-1].Distance+0.01)then Exit;
  for I:=1 to Path.Count-1 do if Distance<=Path.Points[I].Distance+0.01 then begin
    Direction:=Path.Points[I].Position-Path.Points[I-1].Position;Direction.Y:=0;
    L:=Path.Points[I].Distance-Path.Points[I-1].Distance;
    if(L<0.001)or(Direction.LengthSqr<1e-8)then Continue;
    T:=EnsureRange((Distance-Path.Points[I-1].Distance)/L,0,1);
    Position:=Path.Points[I-1].Position+(Path.Points[I].Position-Path.Points[I-1].Position)*T;
    Direction:=Direction.Normalize;Exit(True);
  end;
end;

function TLaneManager.CrossingExitClear(A:Integer;EntryDistance,ExitDistance:Single;
  Clearing,RecordBlocker:Boolean):Boolean;
var J:Integer;D,P,Q,Dir,NextDir,Move:TVector3;S,Finish,Step,Margin:Single;
    Yaw,PeerYaw:Double;
begin
  Result:=False;
  if RecordBlocker then begin
    FRiders[A].CrossingExitBlocker:=-1;FRiders[A].CrossingBlockedAt:=0;
  end;
  { The full body must fit beyond the conflicting strip. A stationary queue
    on the exit prevents entry, even if the stop line itself is empty. }
  S:=Max(0,EntryDistance);Finish:=ExitDistance+2;
  { A committed body already inside must be allowed to advance into the
    available space. Requiring its entire future exit to be empty can lock
    several stopped approaches even though their first motions are clear.
    New admissions and a rider's complete bypass keep the full exit check. }
  if Clearing then Finish:=Min(Finish,S+Max(1.5,FRiders[A].Speed*0.75));
  Margin:=0.1;if EntryDistance<=0 then Margin:=0;
  { Already inside: use the true body, otherwise extra admission padding
    can falsely prohibit BOTH physically clear escape directions. }
  if not TrafficIntentAt(FRiders[A].Intent,S,P,Dir)then Exit;
  while S<Finish do begin
    Step:=Min(1.5,Finish-S);
    if not TrafficIntentAt(FRiders[A].Intent,S+Step,Q,NextDir)then Exit;
    Move:=Q-P;Yaw:=ArcTan2(Dir.Z,Dir.X);
    for J:=0 to FCount-1 do if(J<>A)and FRiders[J].Active and FRiders[J].PoseValid and
      (FRiders[J].Speed<0.5)then begin
      if RecoveryPair(A,J)then Continue;
      D:=P-FRiders[J].WorldPosition;
      if HeightSeparated(A,J,-D.Y)or
        (Sqr(D.X)+Sqr(D.Z)>Sqr(Step+FRiders[A].HalfLength+FRiders[J].HalfLength+3))then Continue;
      PeerYaw:=ArcTan2(FRiders[J].CollisionDir.Z,FRiders[J].CollisionDir.X);
      if TrafficBoxClearance(D.X,D.Z,Yaw,PeerYaw,
        FRiders[A].HalfLength+Margin,FRiders[A].HalfWidth+Margin,
        FRiders[J].HalfLength,FRiders[J].HalfWidth)<0 then begin
        if RecordBlocker then begin FRiders[A].CrossingExitBlocker:=J;FRiders[A].CrossingBlockedAt:=S end;
        Exit;
      end;
      if TrafficBoxSweepLimit(D.X,D.Z,Move.X,Move.Z,Dir.X,Dir.Z,
        FRiders[J].CollisionDir.X,FRiders[J].CollisionDir.Z,Move.Length,
        FRiders[A].HalfLength+Margin,FRiders[A].HalfWidth+Margin,
        FRiders[J].HalfLength,FRiders[J].HalfWidth)<0.999 then begin
        if RecordBlocker then begin FRiders[A].CrossingExitBlocker:=J;FRiders[A].CrossingBlockedAt:=S end;
        Exit;
      end;
    end;
    S:=S+Step;P:=Q;Dir:=NextDir;
  end;
  Result:=True;
end;

{ The queue log needs two completely stopped participants. A lone
  powered bicycle moving at 2 km/h never met that condition. Record only
  unusually slow, constrained travel, with no names or world coordinates. }
procedure TLaneManager.LogRideBrake(State:TPhysicsState;SteeringLimit,GroundWait:Single);
var A,B,Kind,JunctionPeer:Integer;F:^TTrafficForecast;D:TVector3;
    Gap,Side,Preview,Junction,Contact:Single;Reason:String;
begin
  if (FCrossingClock<FNextBrakeLog) or (State=nil) or not State.AutoMove or
     State.Walking or State.FreeTravel or (State.CumulativeDistance<20) or
     (State.AppliedPowerWatts<90) or (State.CurrentSpeed>1.2) then Exit;
  A:=FindRider(State.TrafficTag);
  if (A<0) or (A>=Length(FForecast)) or not FForecast[A].Valid then Exit;
  F:=@FForecast[A];Preview:=F^.SpeedLimit;
  if (State.TrafficSpeedLimit>1.5) and (SteeringLimit>1.5) and
     (F^.TouchUntil<=FCrossingClock) and not State.TrafficSteeringActive and
     (State.ObstacleWaitSeconds<0.2) and (GroundWait<=0) then Exit;
  FNextBrakeLog:=FCrossingClock+5;
  Junction:=JunctionHold(A,JunctionPeer);B:=-1;Reason:='obstacle';
  if F^.TouchUntil>FCrossingClock then begin Reason:='contact';B:=F^.TouchPeer end
  else if GroundWait>0 then Reason:='ground'
  else if (SteeringLimit<1.5) and (SteeringLimit<State.TrafficSpeedLimit) then Reason:='bend'
  else if FRiders[A].RecoveryActive then begin Reason:='recovery';B:=FRiders[A].RecoveryPeer end
  else if F^.FollowingPeer>=0 then begin Reason:='following';B:=F^.FollowingPeer end
  else if Junction<1.5 then begin Reason:='junction';B:=JunctionPeer end
  else if Preview<1.5 then begin Reason:='preview';B:=F^.LimitPeer end
  else if State.TrafficSteeringActive then begin Reason:='detour';B:=FRiders[A].BypassBlocker end
  else if FRiders[A].PassageKey<>0 then Reason:='passage';
  Kind:=-1;Gap:=0;Side:=0;Contact:=-1;
  if (B>=0) and (B<FCount) and (B<>A) and FRiders[B].Active and FRiders[B].PoseValid then begin
    D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    Kind:=Ord(FRiders[B].Kind);Gap:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
    Side:=D.Z*FRiders[A].ForwardDir.X-D.X*FRiders[A].ForwardDir.Z;
    Contact:=ContactTimeLeft(A,B);
  end;
  WritelnLog('Ride brake',Format('time=%.2f m=%.1f W=%.0f kmh=%.2f slope_deg=%.2f reason=%s '+
    'traffic_mps=%.2f turn_mps=%.2f junction_mps=%.2f preview_mps=%.2f '+
    'detour=%d peer=%d kind=%d ahead_m=%.2f right_m=%.2f ttc_s=%.2f reserve_J=%.0f',
    [FCrossingClock,State.CumulativeDistance,State.AppliedPowerWatts,State.CurrentSpeed*3.6,
     State.CurrentSlopeAngle,Reason,State.TrafficSpeedLimit,SteeringLimit,Junction,Preview,Ord(State.TrafficSteeringActive),
     B,Kind,Gap,Side,Contact,State.BrakeEnergy.Joules]));
end;

procedure TLaneManager.LogStoppedTraffic;
var A,B,Stopped,Blocked,Rows,Pairs:Integer;Limit:Single;C:PTrafficCrossing;
  function StoppedParticipant(I:Integer):Boolean;
  begin
    Result:=FRiders[I].Active and FRiders[I].PoseValid and
      (FRiders[I].Kind<>tpkParkedVehicle)and(FRiders[I].Speed<0.15);
  end;
begin
  { Diagnostic only. Probe once a second, log a sustained queue after ten
    seconds, then at most once per thirty seconds. No per-frame JSON/rig dump. }
  if FCrossingClock<FJamNextProbe then Exit;
  FJamNextProbe:=FCrossingClock+1;Stopped:=0;Blocked:=0;
  for A:=0 to FCount-1 do if StoppedParticipant(A)then Inc(Stopped);
  if Stopped<2 then begin FJamSince:=0;FJamNextLog:=0;Exit end;
  for A:=0 to FCount-1 do if StoppedParticipant(A)and(TrafficLimit(A)<0.2)then Inc(Blocked);
  if Blocked<2 then begin FJamSince:=0;FJamNextLog:=0;Exit end;
  if FJamSince=0 then FJamSince:=FCrossingClock;
  if(FCrossingClock-FJamSince<10)or(FCrossingClock<FJamNextLog)then Exit;
  FJamNextLog:=FCrossingClock+30;
  WritelnLog('Traffic wait',Format('time=%.1f stopped=%d blocked=%d duration=%.1f',
    [FCrossingClock,Stopped,Blocked,FCrossingClock-FJamSince]));
  Rows:=0;
  for A:=0 to FCount-1 do if StoppedParticipant(A)then begin
    if Rows>=32 then Break;Inc(Rows);Limit:=TrafficLimit(A);
    WritelnLog('Traffic wait',Format('handle=%d kind=%d tag=%s pos=(%.2f,%.2f,%.2f) '+
      'dir=(%.3f,%.3f) speed=%.3f limit=%.3f intent=%d ready=%d grant=%d occupied=%d '+
      'entry=%.2f exit=%.2f exit_blocker=%d blocked_at=%.2f',
      [A,Ord(FRiders[A].Kind),IntToHex(PtrUInt(FRiders[A].Tag),SizeOf(Pointer)*2),
       FRiders[A].WorldPosition.X,FRiders[A].WorldPosition.Y,FRiders[A].WorldPosition.Z,
       FRiders[A].CollisionDir.X,FRiders[A].CollisionDir.Z,FRiders[A].Speed,Limit,
       Ord(FRiders[A].Intent.Ready),Ord(FRiders[A].CrossingReady),Ord(FRiders[A].CrossingGranted),
       Ord(FRiders[A].CrossingOccupied),FRiders[A].CrossingEntry,
       FRiders[A].CrossingExit,FRiders[A].CrossingExitBlocker,FRiders[A].CrossingBlockedAt]));
  end;
  Pairs:=0;
  for A:=0 to FCount-1 do if StoppedParticipant(A)then
    for B:=A+1 to FCount-1 do if FRiders[B].Active and FRiders[B].PoseValid then begin
      C:=PairCrossing(A,B);
      if(C=nil)or not C^.Active then Continue;
      if Pairs<32 then WritelnLog('Traffic wait',Format('pair=%d,%d winner=%d concurrent=%d '+
        'kinds=%d,%d speeds=%.1f,%.1f body_a=%.1f..%.1f body_b=%.1f..%.1f',
        [A,B,C^.Winner,Ord(C^.Concurrent),Ord(FRiders[A].Kind),Ord(FRiders[B].Kind),
         FRiders[A].Speed,FRiders[B].Speed,C^.BodyEntryA,C^.BodyExitA,C^.BodyEntryB,C^.BodyExitB]));
      Inc(Pairs);
    end;
  WritelnLog('Traffic wait',Format('rows=%d/%d pairs=%d/%d',
    [Rows,Stopped,Min(Pairs,32),Pairs]));
end;

procedure TLaneManager.PlanCrossings;
var A,B,I,J,OldStride,NewStride:Integer;C:PTrafficCrossing;
    Old:array of TTrafficCrossing;
    PA,PB,DA,DB,D,PointA,PointB,Center:TVector3;
    LA,LB,Den,TA,TB,SA,SB,SinAngle,CosAngle,ExtentA,ExtentB:Single;
    EntryA,EntryB,ExitA,ExitB,Best,Score,EtaA,EtaB,BodyNearA,BodyNearB,BodyFarA,BodyFarB:Single;
    Found,InsideA,InsideB,ReadyA,ReadyB,Expanded:Boolean;
    P0,P1,Q0,Q1,U,V:TVector3;
    TicketA,TicketB:Double;
    FromRightA,FromRightB,Opposing,LeftA,LeftB:Boolean;
    RoadA,RoadB,RightA,RightB,RoadDirA,RoadDirB:TVector3;
    HalfA,HalfB,ShiftA,ShiftB,NearA,NearB,FarA,FarB,PairEntry,PairExit,AngleA,AngleB:Single;
  { Separate turning arcs can share road space without their centre lines
    crossing. For finite segments a closest non-intersecting pair has an
    endpoint on at least one segment. Test bend vertices against the other
    polyline in both directions. Use the same tickets, exit tests and
    rear-clearance rules as for an ordinary intersection. }
  procedure CheckTurnVertices(First,Second:Integer);
  const Inbound=7.0;
  var I,J:Integer; X,Y,H,Arm,L,R,P,Q,Unused:TVector3;
      LL,RR,Dot,Side,Radius,T,Along,Other,Near1,Near2,Far1,Far2,
      Span1,Span2,Score,Gap:Single;
      F,G:^TTrafficIntent;
  begin
    F:=@FRiders[First].Intent;G:=@FRiders[Second].Intent;
    Radius:=FRiders[First].HalfWidth+FRiders[Second].HalfWidth+0.20;
    for I:=1 to F^.Count-2 do
    begin
      Along:=F^.Points[I].Distance;
      if Along< -FRiders[First].HalfLength-3 then Continue;
      X:=F^.Points[I].Position;
      L:=X-F^.Points[I-1].Position;R:=F^.Points[I+1].Position-X;
      L.Y:=0;R.Y:=0;
      if Abs(L.X*R.Z-L.Z*R.X)<0.02*Sqrt(L.LengthSqr*R.LengthSqr) then Continue;
      if not TrafficIntentAt(F^,Along-Inbound,P,Unused) then Continue;
      L:=X-P;L.Y:=0;LL:=L.Length;
      if LL<2 then Continue;
      L:=L/LL;
      for J:=1 to G^.Count-1 do
      begin
        if G^.Points[J].Distance< -FRiders[Second].HalfLength-3 then Continue;
        Y:=G^.Points[J-1].Position;H:=G^.Points[J].Position;
        if (X.X<Min(Y.X,H.X)-Radius) or (X.X>Max(Y.X,H.X)+Radius) or
           (X.Z<Min(Y.Z,H.Z)-Radius) or (X.Z>Max(Y.Z,H.Z)+Radius) then Continue;
        Arm:=H-Y;Arm.Y:=0;RR:=Arm.LengthSqr;
        if RR<0.00001 then Continue;
        T:=EnsureRange(TVector3.DotProduct(X-Y,Arm)/RR,0,1);
        Y:=Y+(H-Y)*T;
        Gap:=Sqr(X.X-Y.X)+Sqr(X.Z-Y.Z);
        if (Gap>=Sqr(Radius)) or HeightSeparated(First,Second,Y.Y-X.Y) then Continue;
        Other:=G^.Points[J-1].Distance+(G^.Points[J].Distance-G^.Points[J-1].Distance)*T;
        if not TrafficIntentAt(G^,Other-Inbound,Q,Unused) then Continue;
        R:=Y-Q;R.Y:=0;RR:=R.Length;
        if RR<2 then Continue;
        R:=R/RR;
        Dot:=Abs(TVector3.DotProduct(L,R));
        H:=P-Q;
        Side:=Max(Abs(H.X*L.Z-H.Z*L.X),Abs(H.X*R.Z-H.Z*R.X));
        { A convoy on the same curved road, or opposite straight lanes,
          must continue to use normal leader/follower spacing. }
        if (Side<Radius+0.45) or (Dot>0.996) then Continue;
        Span1:=FRiders[First].HalfLength+0.35;
        Span2:=FRiders[Second].HalfLength+0.35;
        Far1:=Along+Span1+Radius;Far2:=Other+Span2+Radius;
        if (Far1<0) or (Far2<0) then Continue;
        Gap:=Min(5.5,Sqrt(Max(0.0,Sqr(Radius)-Gap))/Max(0.2,Abs(L.X*R.Z-L.Z*R.X)));
        Near1:=Along-Span1-Gap;Near2:=Other-Span2-Gap;
        Score:=Max(Near1,Near2);
        if Score>=Best then Continue;
        Found:=True;Best:=Score;Center:=(X+Y)*0.5;
        if First=A then
        begin BodyNearA:=Near1;BodyFarA:=Far1;BodyNearB:=Near2;BodyFarB:=Far2 end
        else
        begin BodyNearB:=Near1;BodyFarB:=Far1;BodyNearA:=Near2;BodyFarA:=Far2 end;
        EntryA:=BodyNearA-0.65;ExitA:=BodyFarA+0.65;
        EntryB:=BodyNearB-0.65;ExitB:=BodyFarB+0.65
      end
    end
  end;

  { A lane change on a bend can cross the motor's line at a large
    angle. Compare the road axes, not the two steered headings. Walk
    measured metres along each axis: the inner lane has a shorter arc
    and the rider and vehicle sample their paths at different stations. }
  function RoadSample(const Plan:TTrafficIntent;Segment,Step:Integer;
    Origin:TVector3;out Point:TVector3):Boolean;
  var N:Integer;D:TVector3;Remaining,Len:Single;
  begin
    Result:=False;Remaining:=7;
    N:=Segment;if Step<0 then Dec(N);
    while (N>=0) and (N<Plan.Count) do begin
      if Plan.Points[N].RoadHalfWidth<=0 then Exit;
      D:=Plan.Points[N].RoadCenter-Origin;D.Y:=0;Len:=D.Length;
      if Len>=Remaining then begin
        Point:=Origin+D*(Remaining/Len);Exit(True)
      end;
      Remaining:=Remaining-Len;Origin:=Plan.Points[N].RoadCenter;Inc(N,Step);
    end;
  end;

  function SameRoadStream:Boolean;
  const ToleranceSq=1.0;
  var Step:Integer;X,Y,D:TVector3;
  begin
    Result:=False;
    if not (((FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkVehicle)) or
             ((FRiders[B].Kind=tpkRider) and (FRiders[A].Kind=tpkVehicle))) or
       FRiders[A].Intent.BackOut or FRiders[B].Intent.BackOut or
       (TVector3.DotProduct(RoadDirA,RoadDirB)<0.8) then Exit;
    D:=RoadA-RoadB;D.Y:=0;if D.LengthSqr>ToleranceSq then Exit;
    Step:=-1;
    repeat
      if not RoadSample(FRiders[A].Intent,I,Step,RoadA,X) or
         not RoadSample(FRiders[B].Intent,J,Step,RoadB,Y) then Exit;
      D:=X-Y;D.Y:=0;if D.LengthSqr>ToleranceSq then Exit;
      Inc(Step,2);
    until Step>1;
    Result:=True;
  end;

  function RiderClearsBeforeCar(Rider,Car:Integer;RiderExit,CarEntry:Single):Boolean;
  const ReserveSteps=4; { 2 s at the existing half-second forecast resolution }
  var K:Integer;
  begin
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Speed>2) or (FRiders[Rider].CrossingEntry>2.5) or
       FRiders[Rider].FreeMotion or FRiders[Rider].Intent.BackOut or
       FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.SignalControlled or
       (FRiders[Rider].Intent.DesiredSpeed<=0) or (CarEntry<=0) or (RiderExit<=0) or
       (Rider>=Length(FForecast)) or (Car>=Length(FForecast)) or
       not FForecast[Rider].Valid or not FForecast[Car].Valid or
       (ContactTimeLeft(Rider,Car)>=0) then Exit;
    { Constant-speed ETA cannot release someone starting from zero.
      Reuse the acceleration/turn forecast. Round the bicycle clearance
      time up and bound the car by both its forecast and a faster approach.
      A missing or too short prediction never authorizes a restart. }
    for K:=1 to High(FForecast[Rider].Distances)-ReserveSteps do
      if FForecast[Rider].Distances[K]>=RiderExit+0.5 then
        Exit(CarEntry>Max(FForecast[Car].Distances[K+ReserveSteps],
          (FRiders[Car].Speed+3)*((K+ReserveSteps)*0.5)));
  end;
  function CanPassStoppedCar(Rider,Car:Integer;Finish:Single):Boolean;
  var Delta:TVector3;
  begin
    Result:=False;
    if(FRiders[Rider].Kind<>tpkRider)or(FRiders[Car].Kind<>tpkVehicle)or
      (FRiders[Car].Speed>=0.25)or not FRiders[Rider].Intent.Ready then Exit;
    if not FRiders[Rider].BypassActive and FRiders[Car].CrossingReady then Exit;
    Delta:=FRiders[Car].WorldPosition-FRiders[Rider].WorldPosition;
    if(Delta.LengthSqr>Sqr(25))or(Finish<=0)then Exit;
    { A stationary vehicle does not own an entire free road indefinitely.
      Admit the selected curved bypass only if the FULL physical sweep to
      the exit clears every stopped body. The car remains reserved against
      this rider until its rear clears; no collision/crawl override. }
    Result:=CrossingExitClear(Rider,0,Finish);
  end;
begin
  if FCount>FCrossingStride then begin
    OldStride:=FCrossingStride;Old:=FCrossings;FCrossings:=nil;
    NewStride:=Max(16,OldStride*2);while NewStride<FCount do NewStride:=NewStride*2;
    SetLength(FCrossings,NewStride*NewStride);FCrossingStride:=NewStride;
    for A:=0 to OldStride-1 do for B:=A+1 to OldStride-1 do
      FCrossings[A*NewStride+B]:=Old[A*OldStride+B];
  end;
  for A:=0 to FCount-1 do begin
    FRiders[A].CrossingSeen:=False;FRiders[A].CrossingEntry:=1e30;FRiders[A].CrossingExit:=0;
    FRiders[A].CrossingOccupied:=False;FRiders[A].CrossingExitBlocker:=-1;
    FRiders[A].CrossingBlockedAt:=0;
    FRiders[A].CrossingProgress:=FRiders[A].TrafficProgress;
  end;
  for A:=0 to FCount-1 do for B:=A+1 to FCount-1 do begin
    C:=PairCrossing(A,B);
    C^.Active:=False;C^.Concurrent:=False;
    if RecoveryPair(A,B)then Continue;
    if not FRiders[A].Active or not FRiders[B].Active or
      not FRiders[A].PoseValid or not FRiders[B].PoseValid or
      not((FRiders[A].Kind=tpkVehicle)or(FRiders[B].Kind=tpkVehicle))or
      (FRiders[A].Intent.Count<2)or(FRiders[B].Intent.Count<2)then Continue;
    D:=FRiders[A].WorldPosition-FRiders[B].WorldPosition;
    if(Sqr(D.X)+Sqr(D.Z)>Sqr(Max(150,10*(FRiders[A].Speed+FRiders[B].Speed)+20)))then Continue;
    Best:=1e30;Found:=False;
    for I:=1 to FRiders[A].Intent.Count-1 do begin
      PA:=FRiders[A].Intent.Points[I-1].Position;
      DA:=FRiders[A].Intent.Points[I].Position-PA;DA.Y:=0;LA:=DA.Length;
      if LA<0.001 then Continue;
      for J:=1 to FRiders[B].Intent.Count-1 do begin
        PB:=FRiders[B].Intent.Points[J-1].Position;
        DB:=FRiders[B].Intent.Points[J].Position-PB;DB.Y:=0;
        { Cheap segment AABB rejection before divisions / normalization. }
        if(Max(PA.X,PA.X+DA.X)<Min(PB.X,PB.X+DB.X))or
          (Max(PB.X,PB.X+DB.X)<Min(PA.X,PA.X+DA.X))or
          (Max(PA.Z,PA.Z+DA.Z)<Min(PB.Z,PB.Z+DB.Z))or
          (Max(PB.Z,PB.Z+DB.Z)<Min(PA.Z,PA.Z+DA.Z))then Continue;
        LB:=DB.Length;if LB<0.001 then Continue;
        Den:=DA.X*DB.Z-DA.Z*DB.X;SinAngle:=Abs(Den)/(LA*LB);
        { Parallel traffic keeps its ordinary following / oncoming planner. }
        if SinAngle<0.30 then Continue;
        D:=PB-PA;TA:=(D.X*DB.Z-D.Z*DB.X)/Den;
        TB:=(D.X*DA.Z-D.Z*DA.X)/Den;
        if(TA<0)or(TA>1)or(TB<0)or(TB>1)then Continue;
        PointA:=PA+(FRiders[A].Intent.Points[I].Position-PA)*TA;
        PointB:=PB+(FRiders[B].Intent.Points[J].Position-PB)*TB;
        if HeightSeparated(A,B,PointB.Y-PointA.Y)then Continue;
        SA:=FRiders[A].Intent.Points[I-1].Distance+
          (FRiders[A].Intent.Points[I].Distance-FRiders[A].Intent.Points[I-1].Distance)*TA;
        SB:=FRiders[B].Intent.Points[J-1].Distance+
          (FRiders[B].Intent.Points[J].Distance-FRiders[B].Intent.Points[J-1].Distance)*TB;
        { At a shared bend, incoming/outgoing segments also intersect at
          their common vertex. Compare the surrounding corridor so a convoy
          remains following traffic, including different path tessellations. }
        if TrafficIntentAt(FRiders[A].Intent,SA-3,P0,U)and
          TrafficIntentAt(FRiders[A].Intent,SA+3,P1,U)and
          TrafficIntentAt(FRiders[B].Intent,SB-3,Q0,V)and
          TrafficIntentAt(FRiders[B].Intent,SB+3,Q1,V)then begin
          U:=P1-P0;V:=Q1-Q0;U.Y:=0;V.Y:=0;
          if(U.LengthSqr>0.01)and(V.LengthSqr>0.01)and
            (Abs(TVector3.DotProduct(U,V))>0.97*Sqrt(U.LengthSqr*V.LengthSqr))then Continue;
        end;
        CosAngle:=Abs(TVector3.DotProduct(DA,DB)/(LA*LB));
        RoadA:=FRiders[A].Intent.Points[I-1].RoadCenter+
          (FRiders[A].Intent.Points[I].RoadCenter-FRiders[A].Intent.Points[I-1].RoadCenter)*TA;
        RoadB:=FRiders[B].Intent.Points[J-1].RoadCenter+
          (FRiders[B].Intent.Points[J].RoadCenter-FRiders[B].Intent.Points[J-1].RoadCenter)*TB;
        HalfA:=FRiders[A].Intent.Points[I-1].RoadHalfWidth+
          (FRiders[A].Intent.Points[I].RoadHalfWidth-FRiders[A].Intent.Points[I-1].RoadHalfWidth)*TA;
        HalfB:=FRiders[B].Intent.Points[J-1].RoadHalfWidth+
          (FRiders[B].Intent.Points[J].RoadHalfWidth-FRiders[B].Intent.Points[J-1].RoadHalfWidth)*TB;
        RoadDirA:=FRiders[A].Intent.Points[I].RoadCenter-FRiders[A].Intent.Points[I-1].RoadCenter;RoadDirA.Y:=0;
        RoadDirB:=FRiders[B].Intent.Points[J].RoadCenter-FRiders[B].Intent.Points[J-1].RoadCenter;RoadDirB.Y:=0;
        if HalfA<=0 then begin HalfA:=FRiders[A].HalfWidth;RoadA:=PointA;RoadDirA:=DA end;
        if HalfB<=0 then begin HalfB:=FRiders[B].HalfWidth;RoadB:=PointB;RoadDirB:=DB end;
        if(RoadDirA.LengthSqr<0.0001)or(RoadDirB.LengthSqr<0.0001)then Continue;
        RoadDirA:=RoadDirA.Normalize;RoadDirB:=RoadDirB.Normalize;
        RightA:=Vector3(-RoadDirA.Z,0,RoadDirA.X);RightB:=Vector3(-RoadDirB.Z,0,RoadDirB.X);
        AngleA:=TVector3.DotProduct(DA/LA,RightB);AngleB:=TVector3.DotProduct(DB/LB,RightA);
        if(Abs(AngleA)<0.15)or(Abs(AngleB)<0.15)then Continue;
        { Only a common approach AND departure is ordinary following.
          A side road that merges here and a vehicle that turns across a
          rider still need junction admission. Timed and contact sweeps
          remain active for lane changes on the same road. }
        if (HalfA>0) and (HalfB>0) and SameRoadStream then Continue;
        ShiftA:=TVector3.DotProduct(RoadB-PointB,RightB)/AngleA;
        ShiftB:=TVector3.DotProduct(RoadA-PointA,RightA)/AngleB;
        CosAngle:=Abs(TVector3.DotProduct(DA/LA,RoadDirB));
        ExtentA:=FRiders[A].HalfLength+(HalfB+
          FRiders[A].HalfWidth*CosAngle)/Abs(AngleA)+0.65;
        CosAngle:=Abs(TVector3.DotProduct(DB/LB,RoadDirA));
        ExtentB:=FRiders[B].HalfLength+(HalfA+
          FRiders[B].HalfWidth*CosAngle)/Abs(AngleB)+0.65;
        NearA:=SA+ShiftA-ExtentA;FarA:=SA+ShiftA+ExtentA;
        NearB:=SB+ShiftB-ExtentB;FarB:=SB+ShiftB+ExtentB;
        { Stop before the WHOLE road, but release after the rear clears the
          actual other swept strip. Road width is not body occupancy. }
        CosAngle:=Abs(TVector3.DotProduct(DA,DB)/(LA*LB));
        ExtentA:=FRiders[A].HalfLength+(FRiders[B].HalfWidth+
          FRiders[A].HalfWidth*CosAngle)/SinAngle+0.35;
        ExtentB:=FRiders[B].HalfLength+(FRiders[A].HalfWidth+
          FRiders[B].HalfWidth*CosAngle)/SinAngle+0.35;
        if(SA+ExtentA<0)or(SB+ExtentB<0)then Continue;
        Score:=Max(NearA,NearB);
        if Score>=Best then Continue;
        Best:=Score;Found:=True;Center:=(PointA+PointB)*0.5;
        EntryA:=NearA;ExitA:=FarA;EntryB:=NearB;ExitB:=FarB;
        BodyNearA:=SA-ExtentA;BodyFarA:=SA+ExtentA;
        BodyNearB:=SB-ExtentB;BodyFarB:=SB+ExtentB;
      end;
    end;
    if not Found and (FRiders[A].Kind=tpkVehicle) and (FRiders[B].Kind=tpkVehicle) then
    begin
      CheckTurnVertices(A,B);
      CheckTurnVertices(B,A)
    end;
    if not Found then Continue;
    EtaA:=Max(0,EntryA)/Max(2,FRiders[A].Speed);
    EtaB:=Max(0,EntryB)/Max(2,FRiders[B].Speed);
    if Min(EtaA,EtaB)>10 then Continue;
    C^.Active:=True;C^.Center:=Center;
    C^.EntryA:=EntryA;C^.ExitA:=ExitA;C^.EntryB:=EntryB;C^.ExitB:=ExitB;
    C^.BodyEntryA:=BodyNearA;C^.BodyExitA:=BodyFarA;
    C^.BodyEntryB:=BodyNearB;C^.BodyExitB:=BodyFarB;
    if(FRiders[A].Speed>2)and(FRiders[B].Speed>2)and(EntryA>0)and(EntryB>0)then
      C^.Concurrent:=(Max(0,BodyFarA)/FRiders[A].Speed+2<Max(0,BodyNearB)/(FRiders[B].Speed+3))or
        (Max(0,BodyFarB)/FRiders[B].Speed+2<Max(0,BodyNearA)/(FRiders[A].Speed+3));
    C^.ProgressA:=FRiders[A].TrafficProgress;C^.ProgressB:=FRiders[B].TrafficProgress;
    FRiders[A].CrossingSeen:=True;FRiders[B].CrossingSeen:=True;
    if EntryA<FRiders[A].CrossingEntry then begin FRiders[A].CrossingEntry:=EntryA;FRiders[A].CrossingExit:=ExitA end;
    if EntryB<FRiders[B].CrossingEntry then begin FRiders[B].CrossingEntry:=EntryB;FRiders[B].CrossingExit:=ExitB end;
  end;
  { Merge only overlapping strips of the nearest junction. A queue at a
    separate junction forty metres later must not block this one's exit. }
  for A:=0 to FCount-1 do if FRiders[A].CrossingSeen then repeat
    Expanded:=False;
    for B:=0 to FCount-1 do if B<>A then begin
      C:=PairCrossing(A,B);if not C^.Active then Continue;
      if A<B then begin PairEntry:=C^.EntryA;PairExit:=C^.ExitA end
      else begin PairEntry:=C^.EntryB;PairExit:=C^.ExitB end;
      if(PairEntry<=FRiders[A].CrossingExit+0.5)and(PairExit>FRiders[A].CrossingExit)then begin
        FRiders[A].CrossingExit:=PairExit;Expanded:=True;
      end;
    end;
  until not Expanded;
  for A:=0 to FCount-1 do for B:=A+1 to FCount-1 do begin
    C:=PairCrossing(A,B);if not C^.Active then Continue;
    if(C^.EntryA>FRiders[A].CrossingExit+0.5)or(C^.EntryB>FRiders[B].CrossingExit+0.5)then C^.Active:=False;
    if C^.Active then begin
      if(C^.BodyEntryA<=0)and(C^.BodyExitA>=0)then FRiders[A].CrossingOccupied:=True;
      if(C^.BodyEntryB<=0)and(C^.BodyExitB>=0)then FRiders[B].CrossingOccupied:=True;
    end;
  end;
  { One exit check and one stable queue ticket per participant, shared by all
    its conflicts. Pairwise ETA winners form A->B->C->A cycles at a crossroad. }
  for A:=0 to FCount-1 do begin
    if not FRiders[A].CrossingSeen then begin
      FRiders[A].CrossingTicket:=0;FRiders[A].CrossingGranted:=False;
      FRiders[A].CrossingReady:=False;Continue end;
    if FRiders[A].CrossingTicket=0 then begin
      FRiders[A].CrossingTicket:=Max(0.0001,FCrossingClock)+
        Round(Max(0,FRiders[A].CrossingEntry)/Max(2,FRiders[A].Speed)*2)*0.5;
      FRiders[A].CrossingOrder:=FRiders[A].WorldPosition;
      CaptureCrossingApproach(A);
    end;
    FRiders[A].CrossingReady:=FRiders[A].Intent.Ready and
      CrossingExitClear(A,FRiders[A].CrossingEntry,FRiders[A].CrossingExit,
        FRiders[A].CrossingOccupied or
        ((FRiders[A].CrossingEntry<=0)and(FRiders[A].CrossingGranted or FRiders[A].JunctionInside)),True);
  end;
  for A:=0 to FCount-1 do for B:=A+1 to FCount-1 do begin
    C:=PairCrossing(A,B);if not C^.Active then Continue;
    InsideA:=(C^.BodyEntryA<=0)or((C^.EntryA<=0)and FRiders[A].CrossingGranted);
    InsideB:=(C^.BodyEntryB<=0)or((C^.EntryB<=0)and FRiders[B].CrossingGranted);
    ReadyA:=FRiders[A].CrossingReady;ReadyB:=FRiders[B].CrossingReady;
    if ReadyA and ReadyB and not InsideA and not InsideB and not C^.Concurrent and
       (C^.EntryA>0) and (C^.EntryB>0) then
      C^.Concurrent:=RiderClearsBeforeCar(A,B,C^.BodyExitA,C^.BodyEntryB) or
        RiderClearsBeforeCar(B,A,C^.BodyExitB,C^.BodyEntryA);
    C^.Winner:=-1;
    if CanPassStoppedCar(A,B,C^.ExitA)then C^.Winner:=A
    else if CanPassStoppedCar(B,A,C^.ExitB)then C^.Winner:=B
    else if InsideA and InsideB and ReadyA and not ReadyB then C^.Winner:=A
    else if InsideA and InsideB and ReadyB and not ReadyA then C^.Winner:=B
    else if InsideA and not InsideB then C^.Winner:=A
    else if InsideB and not InsideA then C^.Winner:=B
    else if ReadyA and not ReadyB then C^.Winner:=A
    else if ReadyB and not ReadyA then C^.Winner:=B
    else if ReadyA and ReadyB then begin
      TicketA:=FRiders[A].CrossingTicket;TicketB:=FRiders[B].CrossingTicket;
      FromRightA:=TVector3.DotProduct(-FRiders[B].CrossingApproach,TrafficRight(FRiders[A].CrossingApproach))>0.25;
      FromRightB:=TVector3.DotProduct(-FRiders[A].CrossingApproach,TrafficRight(FRiders[B].CrossingApproach))>0.25;
      Opposing:=TVector3.DotProduct(FRiders[A].CrossingApproach,FRiders[B].CrossingApproach)< -0.65;
      LeftA:=TVector3.DotProduct(FRiders[A].CrossingOutgoing,TrafficRight(FRiders[A].CrossingApproach))< -0.25;
      LeftB:=TVector3.DotProduct(FRiders[B].CrossingOutgoing,TrafficRight(FRiders[B].CrossingApproach))< -0.25;
      if not(FRiders[A].Intent.SignalControlled or FRiders[B].Intent.SignalControlled)and
        (FRiders[A].CrossingPriority<>FRiders[B].CrossingPriority)then begin
        if FRiders[A].CrossingPriority>FRiders[B].CrossingPriority then C^.Winner:=A else C^.Winner:=B;
      end else if Opposing and(LeftA<>LeftB)then begin
        if LeftA then C^.Winner:=B else C^.Winner:=A;
      end else if FromRightA<>FromRightB then begin
        if FromRightA then C^.Winner:=B else C^.Winner:=A;
      end else if TicketA<TicketB then C^.Winner:=A
      else if TicketB<TicketA then C^.Winner:=B
      else if(FRiders[A].CrossingOrder.X<FRiders[B].CrossingOrder.X)or
        ((FRiders[A].CrossingOrder.X=FRiders[B].CrossingOrder.X)and
         (FRiders[A].CrossingOrder.Z<FRiders[B].CrossingOrder.Z))then C^.Winner:=A
      else C^.Winner:=B;
    end;
  end;
  ArbitrateCrossings;
  LogStoppedTraffic;
end;

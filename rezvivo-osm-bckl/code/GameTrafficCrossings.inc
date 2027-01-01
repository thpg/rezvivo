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
  if AHandle<Length(FForecast) then begin
    FForecast[AHandle].TouchUntil:=0;
    FForecast[AHandle].WalkingPeer:=-1;
  end;
  FRiders[AHandle].Intent.Count:=0;FRiders[AHandle].CrossingTicket:=0;
  ClearRecovery(AHandle);
  FRiders[AHandle].CrossingSeen:=False;
  FRiders[AHandle].CrossingGranted:=False;
  FRiders[AHandle].CrossingOccupied:=False;
  FRiders[AHandle].CrossingExitBlocker:=-1;
  FRiders[AHandle].BypassActive:=False;FRiders[AHandle].BypassReturning:=False;
  FRiders[AHandle].BypassQueryIn:=0;FRiders[AHandle].BypassBlocker:=-1;
  FRiders[AHandle].GiveRoomUntil:=0;FRiders[AHandle].KeepLineUntil:=0;
  FRiders[AHandle].BypassPath.Count:=0;FRiders[AHandle].BypassProgress:=0;
  for I:=0 to FCount-1 do begin
    if (FRiders[I].PassingTime>0) and (FRiders[I].PassingPeer=AHandle) then FRiders[I].PassingTime:=0;
    if FRiders[I].BypassBlocker=AHandle then FRiders[I].BypassBlocker:=-1;
    if (I<Length(FForecast)) and (FForecast[I].WalkingPeer=AHandle) then
      FForecast[I].WalkingPeer:=-1;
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
  { A stopped queue upstream is outside the exit sweep. A follower
    cannot use its ticket to hold a cross street while its own leader
    is waiting for that very street. It can still roll up to the line. }
  function ApproachClear:Boolean;
  var B:Integer;Gap:Single;Delta,Axis:TVector3;
  begin
    Result:=True;
    if not RecordBlocker or Clearing or (EntryDistance<=0.6) or
       FRiders[A].BypassActive or (FRiders[A].Kind<>tpkRider) then Exit;
    Axis:=FRiders[A].ForwardDir;
    for B:=0 to FCount-1 do begin
      if (A=B) or not FRiders[B].Active or not FRiders[B].PoseValid or
         (FRiders[B].Speed>=0.5) or (FRiders[B].Kind=tpkPedestrian) or
         RecoveryPair(A,B) or (TVector3.DotProduct(Axis,FRiders[B].ForwardDir)<0.9) then Continue;
      Delta:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
      Gap:=TVector3.DotProduct(Delta,Axis);
      if (Gap<=0.25) or (Gap>EntryDistance) or HeightSeparated(A,B,Delta.Y) then Continue;
      if not FollowsIntoTurn(A,B) and
         (Abs(Delta.Z*Axis.X-Delta.X*Axis.Z)>=PairSideClearance(A,B)) then Continue;
      FRiders[A].CrossingExitBlocker:=B;FRiders[A].CrossingBlockedAt:=Gap;
      Exit(False);
    end;
  end;
begin
  Result:=False;
  if RecordBlocker then begin
    FRiders[A].CrossingExitBlocker:=-1;FRiders[A].CrossingBlockedAt:=0;
  end;
  if not ApproachClear then Exit;
  { The full body must fit beyond the conflicting strip. A stationary queue
    on the exit prevents entry, even if the stop line itself is empty. }
  S:=Max(0,EntryDistance);Finish:=ExitDistance+2;
  { A committed body already inside must be allowed to advance into the
    available space. Requiring its entire future exit to be empty can lock
    several stopped approaches even though their first motions are clear.
    New admissions and a rider's complete bypass keep the full exit check. }
  if Clearing then Finish:=Min(Finish,S+Max(1.5,FRiders[A].Speed*0.75))
  else if (FRiders[A].Kind=tpkRider) and RecordBlocker and
          FRiders[A].CrossingGranted and (FRiders[A].Speed>1) and
          (EntryDistance<=0.6) then begin
    { The front of a moving, admitted bicycle has passed the actual
      stop line used by JunctionHold. A vehicle still beyond braking
      range must not revoke the grant for one frame. Keep scanning
      enough free path to stop, including travel before the next tick. }
    Finish:=Min(Finish,S+Max(1.5,Sqr(FRiders[A].Speed)*0.25+
      FRiders[A].Speed*Max(0.1,FLastDT)+0.6));
  end;
  Margin:=0.1;if EntryDistance<=0 then Margin:=0;
  { Already inside: use the true body, otherwise extra admission padding
    can falsely prohibit BOTH physically clear escape directions. }
  if not TrafficIntentAt(FRiders[A].Intent,S,P,Dir)then Exit;
  if (S=0) and (FRiders[A].Kind=tpkRider) then Dir:=FRiders[A].CollisionDir;
  while S<Finish do begin
    Step:=Min(1.5,Finish-S);
    if not TrafficIntentAt(FRiders[A].Intent,S+Step,Q,NextDir)then Exit;
    Move:=Q-P;Yaw:=ArcTan2(Dir.Z,Dir.X);
    for J:=0 to FCount-1 do if(J<>A)and FRiders[J].Active and FRiders[J].PoseValid and
      ((FRiders[J].Speed<0.5) or
       { When restarting inside the box, let an already crossing wheel
         actually clear the first step before rotating into its path.
         A speed threshold alone releases a still occupied strip. }
       ((S=0) and (FRiders[A].Kind=tpkRider) and (FRiders[J].Kind=tpkRider) and
        (FRiders[A].Speed<0.5) and not FRiders[A].CrossingGranted and
        (Abs(TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[J].ForwardDir))<0.8))) then begin
      if RecoveryPair(A,J)then Continue;
      D:=P-FRiders[J].WorldPosition;
      if HeightSeparated(A,J,-D.Y)or
        (Sqr(D.X)+Sqr(D.Z)>Sqr(Step+FRiders[A].HalfLength+FRiders[J].HalfLength+3))then Continue;
      { At rest a bicycle cannot instantly turn to match the first
        planned chord. Test the actual initial forward sweep too. }
      if (S=0) and (FRiders[A].Speed<0.15) and not UseBoxContact(A,J) and
         (TrafficSweepLimit(D.X,D.Z,Dir.X,Dir.Z,Dir.X,Dir.Z,
          FRiders[J].CollisionDir.X,FRiders[J].CollisionDir.Z,1,
          FRiders[A].HalfLength+0.1,FRiders[A].HalfWidth+0.1,
          FRiders[J].HalfLength,FRiders[J].HalfWidth)<0.999) then begin
        if RecordBlocker then begin FRiders[A].CrossingExitBlocker:=J;FRiders[A].CrossingBlockedAt:=S end;
        Exit;
      end;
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
var A,B,I,J,Stopped,Blocked,Rows,Pairs,Peer:Integer;
    Limit,Junction:Single;C:PTrafficCrossing;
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
    Junction:=JunctionHold(A,Peer);
    WritelnLog('Traffic wait',Format('handle=%d kind=%d tag=%s pos=(%.2f,%.2f,%.2f) '+
      'dir=(%.3f,%.3f) speed=%.3f limit=%.3f intent=%d ready=%d grant=%d occupied=%d '+
      'entry=%.2f exit=%.2f exit_blocker=%d blocked_at=%.2f junction_peer=%d junction_mps=%.2f',
      [A,Ord(FRiders[A].Kind),IntToHex(PtrUInt(FRiders[A].Tag),SizeOf(Pointer)*2),
       FRiders[A].WorldPosition.X,FRiders[A].WorldPosition.Y,FRiders[A].WorldPosition.Z,
       FRiders[A].CollisionDir.X,FRiders[A].CollisionDir.Z,FRiders[A].Speed,Limit,
       Ord(FRiders[A].Intent.Ready),Ord(FRiders[A].CrossingReady),Ord(FRiders[A].CrossingGranted),
       Ord(FRiders[A].CrossingOccupied),FRiders[A].CrossingEntry,
       FRiders[A].CrossingExit,FRiders[A].CrossingExitBlocker,FRiders[A].CrossingBlockedAt,Peer,Junction]));
  end;
  Pairs:=0;
  { A moving peer with a lower handle can be the only cause of a
    stop. Visit both directions, report a stationary pair just once,
    and keep the order of the stored footprint intervals. }
  for I:=0 to FCount-1 do if StoppedParticipant(I) then
    for J:=0 to FCount-1 do if (I<>J) and FRiders[J].Active and FRiders[J].PoseValid then begin
      if (J<I) and StoppedParticipant(J) then Continue;
      A:=Min(I,J);B:=Max(I,J);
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
    Found,InsideA,InsideB,ReadyA,ReadyB,Expanded,Curved,FootPair,ThroughBefore:Boolean;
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
        { A curved merge behind a departing bicycle cannot create a
          fresh stop upstream once its rear is past the closest point
          and the timed footprints are already disjoint. }
        if (((Along< -Span1) and (FRiders[First].Speed>1)) or
            ((Other< -Span2) and (FRiders[Second].Speed>1))) and
           (ContactTimeLeft(First,Second)<0) and
           (((FRiders[First].Kind=tpkRider) and (FRiders[Second].Kind=tpkRider)) or
            ((FRiders[First].Kind<>FRiders[Second].Kind) and TangentClearOnPath(First,Second))) then Continue;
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
    if FRiders[A].Intent.BackOut or FRiders[B].Intent.BackOut or
       (TVector3.DotProduct(RoadDirA,RoadDirB)<0.8) then Exit;
    D:=RoadA-RoadB;D.Y:=0;if D.LengthSqr>ToleranceSq then Exit;
    Step:=-1;
    if (FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkRider) then begin
      { A merge is over when both bicycles occupy the same directed
        exit and the leader has passed the intersection. Its old
        approach may still cross the follower's lane-change path. }
      if (Min(SA,SB)>=-PairLongClearance(A,B)) or
         (TVector3.DotProduct(RoadDirA,RoadDirB)<0.98) or
         (TVector3.DotProduct(FRiders[A].ForwardDir,RoadDirA)<0.98) or
         (TVector3.DotProduct(FRiders[B].ForwardDir,RoadDirB)<0.98) or
         (ContactTimeLeft(A,B)>=0) then Exit;
      Step:=1;
    end else if FRiders[A].Kind=FRiders[B].Kind then Exit;
    repeat
      if not RoadSample(FRiders[A].Intent,I,Step,RoadA,X) or
         not RoadSample(FRiders[B].Intent,J,Step,RoadB,Y) then Exit;
      D:=X-Y;D.Y:=0;if D.LengthSqr>ToleranceSq then Exit;
      Inc(Step,2);
    until Step>1;
    Result:=True;
  end;

  function IndependentRiders(X,Y:Integer):Boolean;
  var DX,DZ,Reach:Single;
  begin
    Result:=False;
    if (FRiders[X].Kind<>tpkRider) or (FRiders[Y].Kind<>tpkRider) or
       FRiders[X].FreeMotion or FRiders[Y].FreeMotion or
       FRiders[X].ManualSteering or FRiders[Y].ManualSteering or
       GivingRoomTo(X,Y) or GivingRoomTo(Y,X) or
       (((FRiders[X].PassingTime>0) and (FRiders[X].PassingPeer=Y) or
         (FRiders[Y].PassingTime>0) and (FRiders[Y].PassingPeer=X)) and
         ((Max(X,Y)>=Length(FForecast)) or
          (Min(FForecast[X].TurnDistance,FForecast[Y].TurnDistance)>38))) or
       not FRiders[X].Intent.Ready or not FRiders[Y].Intent.Ready then Exit;
    { Two followers at different stations of one turn have a longitudinal
      order. Intersections between their offset polylines are not junctions.
      A loop may still visit the same junction on independent legs. }
    if (FRiders[X].Intent.RouteKey<>0) and
       (FRiders[X].Intent.RouteKey=FRiders[Y].Intent.RouteKey) and
       (Abs(FRiders[X].Intent.RouteStation-FRiders[Y].Intent.RouteStation)<150) then Exit;
    if (X<Length(FForecast)) and (Y<Length(FForecast)) and
       FForecast[X].Valid and FForecast[Y].Valid then begin
      DX:=Max(FForecast[X].MinPosition.X-FForecast[Y].MaxPosition.X,
              FForecast[Y].MinPosition.X-FForecast[X].MaxPosition.X);
      DZ:=Max(FForecast[X].MinPosition.Z-FForecast[Y].MaxPosition.Z,
              FForecast[Y].MinPosition.Z-FForecast[X].MaxPosition.Z);
      Reach:=Abs(FForecast[X].ReservedOffset-FForecast[X].BaseOffset)+
             Abs(FForecast[Y].ReservedOffset-FForecast[Y].BaseOffset)+
             (FRiders[X].Speed+FRiders[Y].Speed)*0.25+1;
      if Max(DX,DZ)>Reach then Exit;
    end;
    Result:=True;
  end;
  function AtRiderTurn(H:Integer;Along:Single):Boolean;
  begin
    Result:=(FRiders[H].Kind=tpkRider) and (H<Length(FForecast)) and
      FForecast[H].Valid and (Abs(FForecast[H].TurnDistance-Along)<8);
  end;
  function RiderClearsBeforeCar(Rider,Car:Integer;RiderExit,CarEntry:Single):Boolean;
  const ReserveSteps=4; { 2 s at the existing half-second forecast resolution }
  var K:Integer;
  begin
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       ((FRiders[Rider].Speed<=2) and (FRiders[Rider].CrossingEntry>2.5)) or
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
  function SharedApproach:Boolean;
  var Delta,Axis:TVector3;Gap:Single;
  begin
    { A rider behind a car that continues straight, or a car behind
      a rider about to turn off, still shares the approach. A crossing
      of their offset curves here is ordinary following until the fork.
      Never use this for adjacent streams, separate roads or a merge. }
    Result:=False;
    if (FRiders[A].Kind=FRiders[B].Kind) or
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)<0.95) then Exit;
    Axis:=FRiders[A].ForwardDir;
    Delta:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    Gap:=TVector3.DotProduct(Delta,Axis);
    if (Abs(Gap)<PairLongClearance(A,B)) or
       (Abs(Delta.Z*Axis.X-Delta.X*Axis.Z)>PairSideClearance(A,B)) then Exit;
    if not RoadSample(FRiders[A].Intent,I,-1,RoadA,P0) or
       not RoadSample(FRiders[B].Intent,J,-1,RoadB,Q0) then Exit;
    { The short inside arc reaches the conflict at a different
      station than the centre line. Compare the incoming corridors
      across the road and bound the longitudinal error by its width. }
    Delta:=P0-Q0;
    Gap:=TVector3.DotProduct(Delta,Axis);
    Result:=(Abs(Gap)<=Max(HalfA,HalfB)) and
      ((Delta-Axis*Gap).LengthSqr<Sqr(1.6));
  end;
  function FollowingOnApproach(Rider,Car:Integer;BikeAt,CarAt:Single):Boolean;
  var Axis,Motor,D,P,Q,U,V:TVector3;Gap,Width,Clearance,S:Single;
  begin
    { At a fork the lane of a feeder can already have its own road
      centre. Check the actual strip travelled by the two bodies up to
      the conflict. A trailing driver must keep following distance even
      when the lines of the two movements briefly cross. }
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Intent.RouteKey=0) or FRiders[Rider].FreeMotion or
       FRiders[Rider].ManualSteering or FRiders[Rider].BypassActive or
       FRiders[Car].Intent.BackOut or FRiders[Rider].Intent.BackOut or
       FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.SignalControlled or
       (BikeAt>24) or (CarAt<=0) then Exit;
    Axis:=FRiders[Rider].ForwardDir;Motor:=FRiders[Car].ForwardDir;
    if TVector3.DotProduct(Axis,Motor)<0.975 then Exit;
    D:=FRiders[Rider].WorldPosition-FRiders[Car].WorldPosition;
    Gap:=TVector3.DotProduct(D,Axis);
    Clearance:=PairLongClearance(Car,Rider);
    Width:=FRiders[Rider].HalfWidth+FRiders[Car].HalfWidth;
    if (Gap<=Clearance) or (CarAt-BikeAt<=Clearance) or
       (Abs(CarAt-BikeAt-Gap)>Width) or
       (Abs(D.Z*Axis.X-D.X*Axis.Z)>Width) or
       (Abs(D.Z*Motor.X-D.X*Motor.Z)>Width) or HeightSeparated(Car,Rider,D.Y) then Exit;
    { Compare the middle of the gap and the rider's current station.
      If the histories are short, the paths deviate or a second crossing
      occurs after the paths separate, retain ordinary junction admission. }
    S:=-Gap*0.5;
    repeat
      if not TrafficIntentAt(FRiders[Rider].Intent,S,P,U) or
         not TrafficIntentAt(FRiders[Car].Intent,S+Gap,Q,V) or
         HeightSeparated(Car,Rider,P.Y-Q.Y) or
         (Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z)>Sqr(Width)) or
         ((S<=0) and (TVector3.DotProduct(U,V)<0.95)) then Exit;
      if S<0 then S:=0 else S:=S+3;
    until S>Max(0,BikeAt);
    Result:=True;
  end;

  { On a common road, the cyclist ahead must be able to turn off
    before a following car drives through the same spot. ETA tickets
    would otherwise let a car still many metres behind close the gap
    while the cyclist waits for it in the middle of the junction. }
  function TurnsBeforeFollower(Rider,Car:Integer):Boolean;
  var Axis,D:TVector3;Gap,Across:Single;
  begin
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Intent.TurnSide=0) or FRiders[Rider].BypassActive or
       FRiders[Rider].ManualSteering or FRiders[Rider].FreeMotion or
       FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.SignalControlled then Exit;
    Axis:=FRiders[Rider].ForwardDir;
    if TVector3.DotProduct(Axis,FRiders[Car].ForwardDir)<0.97 then Exit;
    D:=FRiders[Rider].WorldPosition-FRiders[Car].WorldPosition;
    Gap:=TVector3.DotProduct(D,Axis);
    Across:=D.Z*Axis.X-D.X*Axis.Z;
    Result:=(Gap>PairLongClearance(Rider,Car)) and
      (Abs(Across)<=PairSideClearance(Rider,Car)+0.6) and
      (Abs(Across-FRiders[Rider].ActualOffset+FRiders[Car].ActualOffset)<0.8);
  end;
  function CommittedApproach(H:Integer;Entry:Single):Boolean;
  begin
    { Keep a moving participant's grant once a normal stop at this
      entry is no longer possible, using JunctionHold's braking curve.
      Actual occupants, a closed exit and a red light take precedence. }
    Result:=FRiders[H].CrossingGranted and
      FRiders[H].CrossingReady and not FRiders[H].Intent.SignalControlled and
      (FRiders[H].Speed>1) and (Entry<Sqr(FRiders[H].Speed)*0.25+0.6);
  end;
  { A slip lane can have its own centreline and right of way. A queued
    driver on it must not reserve a crossing several car lengths ahead
    while the head of the queue is already at that crossing. Give the
    leading bicycle a protected departure, never a concurrent grant.
    Occupancy, the exit sweep and committed movements are tested first. }
  function LeadsTurningQueue(Rider,Car:Integer;BikeNear,BikeFar,CarNear,StopAt:Single):Boolean;
  var Axis,D,P,U:TVector3;Gap,Side,Room,SampleAt:Single;
  begin
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Intent.RouteKey=0) or (FRiders[Rider].Intent.DesiredSpeed<=0) or
       FRiders[Rider].FreeMotion or FRiders[Rider].ManualSteering or
       FRiders[Rider].Intent.BackOut or FRiders[Rider].BypassActive or
       FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.BackOut or
       (BikeFar<=0) or (BikeNear>Max(5.0,Sqr(FRiders[Rider].Speed)*0.25+2)) then Exit;
    Axis:=FRiders[Rider].ForwardDir;
    if TVector3.DotProduct(Axis,FRiders[Car].ForwardDir)<0.95 then Exit;
    D:=FRiders[Rider].WorldPosition-FRiders[Car].WorldPosition;
    Gap:=TVector3.DotProduct(D,Axis);
    Side:=Abs(D.Z*Axis.X-D.X*Axis.Z);
    Room:=PairLongClearance(Rider,Car)+1.5;
    if (Gap<Room) or (Side>Max(3.5,FRiders[Rider].RoadWidth*0.5)) or
       (CarNear-BikeFar<Room) or (StopAt<Sqr(FRiders[Car].Speed)*0.25+1.5) or
       (Abs(CarNear-BikeNear-Gap)>Room+Side) then Exit;
    { Compare the incoming corridor, not just the two current headings.
      A separate approach can curve back across the road in between. }
    SampleAt:=Min(Gap*0.5,CarNear-1);
    if not TrafficIntentAt(FRiders[Car].Intent,SampleAt,P,U) or
       (TVector3.DotProduct(Axis,U)<0.9) then Exit;
    D:=P-FRiders[Car].WorldPosition;
    if (Abs(D.Z*Axis.X-D.X*Axis.Z)>Max(1.75,Side)) or
       not TrafficIntentAt(FRiders[Rider].Intent,Max(0,BikeNear),P,U) or
       (TVector3.DotProduct(Axis,U)<0.90) then Exit;
    Result:=CrossingExitClear(Rider,0,FRiders[Rider].CrossingExit)
  end;

  function CanPassStoppedCar(Rider,Car:Integer;Finish:Single):Boolean;
  var Delta,Axis:TVector3;Along,Across,Nose,Dot,Side:Single;
  begin
    Result:=False;
    if(FRiders[Rider].Kind<>tpkRider)or(FRiders[Car].Kind<>tpkVehicle)or
      (FRiders[Car].Speed>=0.25)or not FRiders[Rider].Intent.Ready then Exit;
    Delta:=FRiders[Car].WorldPosition-FRiders[Rider].WorldPosition;
    if(Delta.LengthSqr>Sqr(25))or(Finish<=0)then Exit;
    if not FRiders[Rider].BypassActive and FRiders[Car].CrossingReady then begin
      { At a shallow exit, a stopped car behind a bicycle can have the
        higher road priority but no physical way forward until the bicycle
        clears its nose. Only release the leader if the entire car is
        already behind it and the forward sweep below is clear. }
      Axis:=FRiders[Rider].ForwardDir;
      Dot:=TVector3.DotProduct(Axis,FRiders[Car].CollisionDir);
      if (Dot<0.82) or FRiders[Car].Intent.BackOut or
         FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.SignalControlled then Exit;
      Side:=Abs(TVector3.DotProduct(TrafficRight(Axis),FRiders[Car].CollisionDir));
      Along:=-TVector3.DotProduct(Axis,Delta);
      Across:=Abs(TVector3.DotProduct(TrafficRight(Axis),Delta));
      Nose:=Dot*FRiders[Car].HalfLength+Side*FRiders[Car].HalfWidth;
      if (Along<FRiders[Rider].HalfLength+Nose+0.15) or
         (Along>FRiders[Rider].HalfLength+Nose+4.0) or
         (Across>FRiders[Rider].HalfWidth+Side*FRiders[Car].HalfLength+
          Dot*FRiders[Car].HalfWidth+0.35) then Exit;
    end;
    { A stationary vehicle does not own an entire free road indefinitely.
      Admit the selected curved bypass only if the FULL physical sweep to
      the exit clears every stopped body. The car remains reserved against
      this rider until its rear clears; no collision/crawl override. }
    Result:=CrossingExitClear(Rider,0,Finish);
  end;
  procedure HoldBeforeLeftTurn(A,B:Integer;var Entry:Single);
  begin
    { For a left turn across a straight oncoming lane, the wheel
      starts sweeping across that lane before the road axes meet.
      Wait upstream of the steering arc until the opposing rider or
      vehicle clears it. Keep the actual body interval for release. }
    if (FRiders[A].Kind=tpkRider) and (FRiders[A].Intent.TurnSide<0) and
       (FRiders[A].Intent.TurnDistance>0) and
       (Abs(FRiders[A].Intent.TurnDistance-Entry)<10) and
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)< -0.8) then
      Entry:=Min(Entry,FRiders[A].Intent.TurnDistance-4.5);
  end;
  { A bicycle passing beside a car may turn across its bonnet.
    Reserving only the intersection of the centre lines lets the
    waiting vehicle's front corner reach the steering arc. }
  procedure HoldBesideTurn(Rider,Car:Integer;var Entry:Single);
  var Axis,D:TVector3;Across,Along:Single;
  begin
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Intent.TurnSide=0) or (FRiders[Rider].Intent.TurnDistance<0) then Exit;
    Axis:=FRiders[Rider].ForwardDir;
    if TVector3.DotProduct(Axis,FRiders[Car].ForwardDir)<0.95 then Exit;
    D:=FRiders[Car].WorldPosition-FRiders[Rider].WorldPosition;
    Across:=(D.Z*Axis.X-D.X*Axis.Z)*FRiders[Rider].Intent.TurnSide;
    if (Across<PairSideClearance(Rider,Car)) or (Across>FRiders[Rider].RoadWidth*0.5) then Exit;
    Along:=FRiders[Rider].Intent.TurnDistance-TVector3.DotProduct(D,Axis);
    if Abs(Along-Entry)<10 then
      Entry:=Min(Entry,Along-4.5-FRiders[Car].HalfLength);
  end;
  { A car leaving a wide avenue may cross the kerb lane *from the
    same approach*. Its tangent extended across the entire avenue
    puts its stop line upstream of the actual turn, even behind an
    approaching bicycle. Use the start of the bend, bounded by the
    first contact of the swept bodies. Never take a grant from a car
    already in the conflict or too close to stop before the bend. }
  function ThroughRider(Rider,Car:Integer;BikeNear,BikeFar,CarNear,CarFar:Single;
    var CarEntry:Single):Boolean;
  var Axis,D,P,Q,U,V:TVector3;Gap,Across,Station,Hold:Single;K:Integer;
    function IncomingCenter(const Plan:TTrafficIntent;out CenterLine:TVector3):Boolean;
    var I:Integer;Step:Single;
    begin
      Result:=False;
      for I:=1 to Plan.Count-1 do if Plan.Points[I].Distance>=0 then begin
        Step:=Plan.Points[I].Distance-Plan.Points[I-1].Distance;
        if (Step<=0) or (Plan.Points[I-1].Distance>0) or
           (Min(Plan.Points[I].RoadHalfWidth,Plan.Points[I-1].RoadHalfWidth)<=0) then Exit;
        CenterLine:=Plan.Points[I].RoadCenter+(Plan.Points[I-1].RoadCenter-
          Plan.Points[I].RoadCenter)*(Plan.Points[I].Distance/Step);
        Exit(True)
      end;
    end;
  begin
    Result:=False;
    if (FRiders[Rider].Kind<>tpkRider) or (FRiders[Car].Kind<>tpkVehicle) or
       (FRiders[Rider].Intent.RouteKey=0) or (FRiders[Rider].Speed<0.8) or
       FRiders[Rider].FreeMotion or FRiders[Rider].ManualSteering or
       FRiders[Rider].BypassActive or FRiders[Car].Intent.BackOut or
       FRiders[Rider].Intent.SignalControlled or FRiders[Car].Intent.SignalControlled or
       ((BikeNear<=0) and not ThroughBefore) or (BikeFar<=0) or (CarNear<=0) then Exit;
    Axis:=FRiders[Rider].ForwardDir;
    if TVector3.DotProduct(Axis,FRiders[Car].ForwardDir)<0.97 then Exit;
    D:=FRiders[Rider].WorldPosition-FRiders[Car].WorldPosition;
    Gap:=TVector3.DotProduct(D,Axis);
    Across:=D.Z*Axis.X-D.X*Axis.Z;
    if ((Gap< -0.25) and not ThroughBefore) or (Across<PairSideClearance(Rider,Car)) or
       (Across>FRiders[Rider].RoadWidth*0.5+0.5) then Exit;
    if not IncomingCenter(FRiders[Rider].Intent,P) or
       not IncomingCenter(FRiders[Car].Intent,Q) then Exit;
    D:=P-Q;
    if Abs(D.Z*Axis.X-D.X*Axis.Z)>1.35 then Exit;
    Station:=(CarNear+CarFar)*0.5;
    if not TrafficIntentAt(FRiders[Rider].Intent,(BikeNear+BikeFar)*0.5,P,U) or
       not TrafficIntentAt(FRiders[Car].Intent,Station,Q,V) or
       (TVector3.DotProduct(U,Axis)<0.97) or
       (TVector3.DotProduct(V,TrafficRight(U))<0.20) then Exit;
    if ThroughBefore then begin
      { The polyline is sampled afresh around the moving car. Keep the
        physical stop line and subtract measured progress. Never extend
        it into a newly detected conflict. }
      if Car=A then Hold:=C^.EntryA-(FRiders[Car].TrafficProgress-C^.ProgressA)
      else Hold:=C^.EntryB-(FRiders[Car].TrafficProgress-C^.ProgressB);
      CarEntry:=Min(CarNear-0.65,Hold);
      Exit(True);
    end;
    Hold:=CarNear-0.65;
    with FRiders[Car].Intent do
      for K:=1 to Count-1 do begin
        if Points[K].Distance<=0 then Continue;
        if Points[K-1].Distance>=Hold then Break;
        D:=Points[K].Position-Points[K-1].Position;
        if (D.LengthSqr>0.001) and (TVector3.DotProduct(D,TrafficRight(Axis))>0.12*D.Length) then begin
          Hold:=Min(Hold,Points[K-1].Distance-FRiders[Car].HalfLength-0.6);
          Break;
        end;
      end;
    if Hold<Sqr(FRiders[Car].Speed)*0.25+0.6 then Exit;
    CarEntry:=Hold;
    Result:=True;
  end;


  procedure RegisterPair;
  begin
    HoldBeforeLeftTurn(A,B,EntryA);
    HoldBeforeLeftTurn(B,A,EntryB);
    HoldBesideTurn(A,B,EntryB);
    HoldBesideTurn(B,A,EntryA);
    ThroughBefore:=ThroughBefore and ((C^.Center-Center).LengthSqr<64);
    C^.ThroughBicycle:=ThroughRider(A,B,BodyNearA,BodyFarA,BodyNearB,BodyFarB,EntryB) or
      ThroughRider(B,A,BodyNearB,BodyFarB,BodyNearA,BodyFarA,EntryA);
    C^.Active:=True;C^.Center:=Center;
    C^.EntryA:=EntryA;C^.ExitA:=ExitA;C^.EntryB:=EntryB;C^.ExitB:=ExitB;
    C^.BodyEntryA:=BodyNearA;C^.BodyExitA:=BodyFarA;
    C^.BodyEntryB:=BodyNearB;C^.BodyExitB:=BodyFarB;
    if(FRiders[A].Speed>2)and(FRiders[B].Speed>2)and(EntryA>0)and(EntryB>0)then
      C^.Concurrent:=(Max(0,BodyFarA)/FRiders[A].Speed+2<Max(0,BodyNearB)/(FRiders[B].Speed+3))or
        (Max(0,BodyFarB)/FRiders[B].Speed+2<Max(0,BodyNearA)/(FRiders[A].Speed+3));
    { On a turn the signed road entry can already be negative while the
      cyclist is still metres from the conflict. A much later car must
      not turn a blocked exit several metres ahead into a zero-speed cap
      here. Require the complete swept body to clear with time in reserve. }
    if not C^.Concurrent and ((EntryA<=0) or (EntryB<=0)) then
      C^.Concurrent:=((FRiders[A].Speed>2) and RiderClearsBeforeCar(A,B,BodyFarA,BodyNearB)) or
        ((FRiders[B].Speed>2) and RiderClearsBeforeCar(B,A,BodyFarB,BodyNearA));
    C^.ProgressA:=FRiders[A].TrafficProgress;C^.ProgressB:=FRiders[B].TrafficProgress;
    FRiders[A].CrossingSeen:=True;FRiders[B].CrossingSeen:=True;
    if EntryA<FRiders[A].CrossingEntry then begin FRiders[A].CrossingEntry:=EntryA;FRiders[A].CrossingExit:=ExitA end;
    if EntryB<FRiders[B].CrossingEntry then begin FRiders[B].CrossingEntry:=EntryB;FRiders[B].CrossingExit:=ExitB end;
  end;
  function CrossingWalker(Rider,Walker:Integer):Boolean;
  begin
    Result:=(FRiders[Rider].Kind=tpkRider) and (FRiders[Walker].Kind=tpkPedestrian) and
      (Rider<Length(FForecast)) and FForecast[Rider].Valid and
      (FRiders[Rider].Intent.TurnSide<>0) and (FRiders[Rider].Intent.TurnDistance<32) and
      not FRiders[Rider].FreeMotion and not FRiders[Rider].ManualSteering and
      not FRiders[Rider].BypassActive and (FRiders[Walker].Speed>0.25) and
      FRiders[Walker].Intent.Ready and
      ((FRiders[Rider].WorldPosition-FRiders[Walker].WorldPosition).LengthSqr<Sqr(42));
  end;
  { At the end of a shared approach the bicycle can turn across
    a pedestrian who continues along the roadside. Reserve only
    the interval in which the walker occupies the turning arc.
    A walker is not queued as a vehicle at a junction. }
  procedure GiveWayToWalker(Rider,Walker:Integer;AtBike,AtFoot:Single);
  var BikeExtent,FootExtent,StartT,FinishT,Limit,Entry:Single;
    function Travel(T:Single):Single;
    var K:Integer;
    begin
      T:=EnsureRange(T*2,0.0,19.999);
      K:=Trunc(T);
      with FForecast[Rider] do
        Result:=Distances[K]+(Distances[K+1]-Distances[K])*(T-K)
    end;
  begin
    if (AtBike<=0) or (AtBike>32) or (SinAngle<0.45) then Exit;
    BikeExtent:=FRiders[Rider].HalfLength+(FRiders[Walker].HalfWidth+
      FRiders[Rider].HalfWidth*CosAngle)/SinAngle+0.3;
    FootExtent:=FRiders[Walker].HalfLength+(FRiders[Rider].HalfWidth+
      FRiders[Walker].HalfWidth*CosAngle)/SinAngle+0.25;
    StartT:=(AtFoot-FootExtent)/FRiders[Walker].Speed;
    FinishT:=(AtFoot+FootExtent)/FRiders[Walker].Speed;
    if (FinishT<0) or (StartT>6) then Exit;
    { A cyclist who is already crossing ahead of a walker cannot
      stop on the crosswalk to give way to that same walker. }
    if (TVector3.DotProduct(FRiders[Rider].ForwardDir,FRiders[Walker].ForwardDir)>0.8) and
       (TVector3.DotProduct(FRiders[Rider].WorldPosition-FRiders[Walker].WorldPosition,
         FRiders[Walker].ForwardDir)>0.6) and
       (FRiders[Rider].Speed>FRiders[Walker].Speed+0.5) then Exit;
    Entry:=AtBike-BikeExtent;
    if (Travel(StartT-0.85)>AtBike+BikeExtent) or (Travel(FinishT+0.25)<Entry) then Exit;
    { Keep the front wheel clear during the turn itself. A diagonal
      bike stopped at the centreline intersection can still reach
      the walking strip with its front wheel. }
    Limit:=Max(Sqrt(4*Max(0,Entry-1.3)),FRiders[Rider].Speed-3.0*Max(0.001,FLastDT));
    if Limit<FForecast[Rider].WalkingLimit then begin
      FForecast[Rider].WalkingLimit:=Limit;FForecast[Rider].WalkingPeer:=Walker
    end
  end;
  function AtRest(I:Integer):Boolean;
  begin
    with FRiders[I] do Result:=(Kind=tpkRider) and (Speed<0.15) and
      (Intent.RouteKey<>0) and (RoadWidth>=3.5) and
      not (ManualSteering or FreeMotion or ExternalLine or BypassActive or
        Intent.SignalControlled or RecoveryActive) and (PassageKey=0);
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
    if A<Length(FForecast) then begin
      FForecast[A].WalkingLimit:=MaxSpeed;FForecast[A].WalkingPeer:=-1;
    end;
    { Lock a yielding cyclist's last few metres to the road. Chords
      of a turning peer can otherwise move the line forward and back
      on successive ticks. Drop the reference on release or re-entry. }
    with FRiders[A] do begin
      if (Kind=tpkRider) and CrossingSeen and CrossingReady and not CrossingGranted and
         not (ManualSteering or FreeMotion or BypassActive) and
         (CrossingEntry>0) and (CrossingEntry<6) then begin
        if YieldEntry<CrossingEntry-1.5 then YieldEntry:=CrossingEntry;
        YieldEntry:=Min(YieldEntry,CrossingEntry)-(TrafficProgress-CrossingProgress);
      end else YieldEntry:=1e30;
    end;
    FRiders[A].CrossingSeen:=False;FRiders[A].CrossingEntry:=1e30;FRiders[A].CrossingExit:=0;
    FRiders[A].CrossingOccupied:=False;FRiders[A].CrossingExitBlocker:=-1;
    FRiders[A].CrossingBlockedAt:=0;
    FRiders[A].CrossingProgress:=FRiders[A].TrafficProgress;
  end;
  for A:=0 to FCount-1 do for B:=A+1 to FCount-1 do begin
    C:=PairCrossing(A,B);
    ThroughBefore:=C^.Active and C^.ThroughBicycle and not C^.Concurrent and
      ((C^.Winner=A) or (C^.Winner=B)) and (FRiders[C^.Winner].Kind=tpkRider) and
      FRiders[C^.Winner].CrossingGranted;
    C^.Active:=False;C^.Concurrent:=False;C^.ThroughBicycle:=False;
    if RecoveryPair(A,B)then Continue;
    if not FRiders[A].Active or not FRiders[B].Active or
      not FRiders[A].PoseValid or not FRiders[B].PoseValid or
      (FRiders[A].Intent.Count<2)or(FRiders[B].Intent.Count<2)then Continue;
    if AtRest(A) and AtRest(B) and FacingRiders(A,B) then begin
      { A first tick after placement has no power sample yet. Reserve
        the departure itself, then let the ordinary exit sweep decide
        which actual heading has room. No moving car is required. }
      Center:=(FRiders[A].WorldPosition+FRiders[B].WorldPosition)*0.5;
      EntryA:=0;EntryB:=0;BodyNearA:=0;BodyNearB:=0;
      ExitA:=PairLongClearance(A,B);ExitB:=ExitA;BodyFarA:=ExitA;BodyFarB:=ExitB;
      RegisterPair;
      Continue;
    end;
    FootPair:=CrossingWalker(A,B) or CrossingWalker(B,A);
    if not (FootPair or (FRiders[A].Kind=tpkVehicle) or (FRiders[B].Kind=tpkVehicle) or
      IndependentRiders(A,B)) then Continue;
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
        if FootPair then begin
          CosAngle:=Abs(TVector3.DotProduct(DA,DB)/(LA*LB));
          if FRiders[A].Kind=tpkRider then GiveWayToWalker(A,B,SA,SB)
          else GiveWayToWalker(B,A,SB,SA);
          Continue;
        end;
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
        Curved:=AtRiderTurn(A,SA) or AtRiderTurn(B,SB);
        if (Abs(AngleA)<0.15)or(Abs(AngleB)<0.15)then Continue;
        if Curved and SharedApproach then Continue;
        if FollowingOnApproach(A,B,SA,SB) or FollowingOnApproach(B,A,SB,SA) then Continue;
        { For the other pairs require both a common approach AND departure.
          A side road that merges here and a vehicle that turns across a
          rider still need junction admission. Timed and contact sweeps
          remain active for lane changes on the same road. }
        if (HalfA>0) and (HalfB>0) and SameRoadStream then Continue;
        if not Curved then begin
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
        end;
        { Stop before the WHOLE road, but release after the rear clears the
          actual other swept strip. Road width is not body occupancy. }
        CosAngle:=Abs(TVector3.DotProduct(DA,DB)/(LA*LB));
        ExtentA:=FRiders[A].HalfLength+(FRiders[B].HalfWidth+
          FRiders[A].HalfWidth*CosAngle)/SinAngle+0.35;
        ExtentB:=FRiders[B].HalfLength+(FRiders[A].HalfWidth+
          FRiders[B].HalfWidth*CosAngle)/SinAngle+0.35;
        if(SA+ExtentA<0)or(SB+ExtentB<0)then Continue;
        { A tangent inside a curve does not describe the whole street.
          Extending a nearly parallel tangent across a full road width
          can put the stop line behind an approaching rider in one step.
          Use the same footprint bounds as the curved merge test. }
        if Curved then begin
          NearA:=SA-ExtentA-0.65;FarA:=SA+ExtentA+0.65;
          NearB:=SB-ExtentB-0.65;FarB:=SB+ExtentB+0.65;
        end;
        Score:=Max(NearA,NearB);
        if Score>=Best then Continue;
        Best:=Score;Found:=True;Center:=(PointA+PointB)*0.5;
        EntryA:=NearA;ExitA:=FarA;EntryB:=NearB;ExitB:=FarB;
        BodyNearA:=SA-ExtentA;BodyFarA:=SA+ExtentA;
        BodyNearB:=SB-ExtentB;BodyFarB:=SB+ExtentB;
      end;
    end;
    if FootPair then Continue;
    if not Found and (FRiders[A].Kind=FRiders[B].Kind) and
       ((FRiders[A].Kind=tpkVehicle) or
        ((FRiders[A].Kind=tpkRider) and (Max(A,B)<Length(FForecast)) and
         (Min(FForecast[A].TurnDistance,FForecast[B].TurnDistance)<38))) then
    begin
      CheckTurnVertices(A,B);
      CheckTurnVertices(B,A)
    end;
    if not Found and (FRiders[A].Kind<>FRiders[B].Kind) and
       (Max(A,B)<Length(FForecast)) and
       (Abs(TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir))<0.92) then begin
      if (FRiders[A].Kind=tpkRider) and (FForecast[A].TurnDistance<38) then CheckTurnVertices(A,B);
      if (FRiders[B].Kind=tpkRider) and (FForecast[B].TurnDistance<38) then CheckTurnVertices(B,A);
    end;
    if not Found then Continue;
    EtaA:=Max(0,EntryA)/Max(2,FRiders[A].Speed);
    EtaB:=Max(0,EntryB)/Max(2,FRiders[B].Speed);
    if Min(EtaA,EtaB)>10 then Continue;
    RegisterPair;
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
    { At a restart the first wheel can be over the approach margin
      without occupying the conflicting strip. InsideA/B already test
      physical entry and previous grants. The same full exit time and
      safety reserve must be available on either side of the margin. }
    if ReadyA and ReadyB and not InsideA and not InsideB and not C^.Concurrent then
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
    else if ReadyA and ReadyB and CommittedApproach(A,C^.EntryA) and
       not CommittedApproach(B,C^.EntryB) then C^.Winner:=A
    else if ReadyA and ReadyB and CommittedApproach(B,C^.EntryB) and
       not CommittedApproach(A,C^.EntryA) then C^.Winner:=B
    else if ReadyA and ReadyB then begin
      if C^.ThroughBicycle or
         LeadsTurningQueue(A,B,C^.BodyEntryA,C^.BodyExitA,C^.BodyEntryB,C^.EntryB) or
         LeadsTurningQueue(B,A,C^.BodyEntryB,C^.BodyExitB,C^.BodyEntryA,C^.EntryA) then begin
        if FRiders[A].Kind=tpkRider then C^.Winner:=A else C^.Winner:=B;
        Continue
      end;
      if TurnsBeforeFollower(A,B) then begin C^.Winner:=A;Continue end;
      if TurnsBeforeFollower(B,A) then begin C^.Winner:=B;Continue end;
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

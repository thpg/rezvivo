{ Traffic uses physical positions and metre clearances. Lane numbers alone
  cannot describe clearance on a narrowing road, or while changing lanes. }
function TLaneManager.FindRider(ATag: Pointer): TLaneRiderHandle;
var I: Integer;
begin
  if ATag=nil then Exit(-1);
  for I:=0 to FCount-1 do if FRiders[I].Tag=ATag then Exit(I);
  Result:=-1;
end;

function TLaneManager.RiderTag(AHandle: TLaneRiderHandle): Pointer;
begin
  Result:=nil;
  if (AHandle>=0) and (AHandle<FCount) and FRiders[AHandle].Active and
    (FRiders[AHandle].Kind in [tpkRider,tpkPedestrian]) then
    Result:=FRiders[AHandle].Tag;
end;

function TLaneManager.ParticipantKind(AHandle:TLaneRiderHandle):TTrafficParticipantKind;
begin
  Result:=tpkParkedVehicle;
  if(AHandle>=0)and(AHandle<FCount)then Result:=FRiders[AHandle].Kind;
end;

procedure TLaneManager.SetParticipantShape(AHandle:TLaneRiderHandle;
  Kind:TTrafficParticipantKind;HalfLength,HalfWidth,Height:Single);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if IsNan(HalfLength)or IsInfinite(HalfLength)or IsNan(HalfWidth)or
    IsInfinite(HalfWidth)or IsNan(Height)or IsInfinite(Height)or
    (HalfLength<=0)or(HalfWidth<=0)or(Height<=0)then
    raise EArgumentException.Create('Invalid traffic footprint');
  FRiders[AHandle].Kind:=Kind;FRiders[AHandle].Pedestrian:=Kind=tpkPedestrian;
  FRiders[AHandle].HalfLength:=EnsureRange(HalfLength,0.1,12);
  FRiders[AHandle].HalfWidth:=EnsureRange(HalfWidth,0.1,3);
  FRiders[AHandle].Height:=EnsureRange(Height,0.2,6);
  FRiders[AHandle].ExternalLine:=Kind in [tpkVehicle,tpkParkedVehicle];
end;

function TLaneManager.HeightSeparated(A,B:Integer;DeltaY:Single):Boolean;
begin
  Result:=(DeltaY>FRiders[A].Height+0.25)or(-DeltaY>FRiders[B].Height+0.25);
end;

function TLaneManager.CanOccupy(AHandle:Integer;const Position,Direction:TVector3):Boolean;
var J:Integer;D:TVector3;Yaw,Other:Double;
begin
  Result:=False;if(AHandle<0)or(AHandle>=FCount)then Exit;
  Yaw:=ArcTan2(Direction.Z,Direction.X);
  for J:=0 to FCount-1 do if(J<>AHandle)and FRiders[J].Active and FRiders[J].PoseValid then begin
    D:=FRiders[J].WorldPosition-Position;if HeightSeparated(AHandle,J,D.Y)then Continue;
    if RecoveryPair(AHandle,J)then Continue;
    if D.LengthSqr>Sqr(FRiders[AHandle].HalfLength+FRiders[J].HalfLength+4)then Continue;
    Other:=ArcTan2(FRiders[J].CollisionDir.Z,FRiders[J].CollisionDir.X);
    if TrafficBoxClearance(D.X,D.Z,Yaw,Other,FRiders[AHandle].HalfLength+0.5,
      FRiders[AHandle].HalfWidth+0.2,FRiders[J].HalfLength,FRiders[J].HalfWidth)<0 then Exit;
  end;
  Result:=True;
end;

procedure TLaneManager.SetJunction(AHandle:Integer;Key:Int64;Distance:Single;Inside:Boolean);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if FRiders[AHandle].JunctionKey<>Key then FRiders[AHandle].JunctionAge:=0;
  FRiders[AHandle].JunctionKey:=Key;FRiders[AHandle].JunctionDistance:=Distance;
  FRiders[AHandle].JunctionInside:=Inside;
end;

function TLaneManager.JunctionLimit(AHandle:Integer):Single;
var J:Integer;C:PTrafficCrossing;Entry:Single;
begin
  Result:=MaxSpeed;if(AHandle<0)or(AHandle>=FCount)then Exit;
  for J:=0 to FCount-1 do if(J<>AHandle)and FRiders[J].Active and FRiders[J].PoseValid then begin
    C:=PairCrossing(AHandle,J);
    if RecoveryPair(AHandle,J)then Continue;
    if(C=nil)or not C^.Active or C^.Concurrent or(C^.Winner=AHandle)then Continue;
    { Wait before the first conflicting strip of the junction, not in front
      of a later lane after already obstructing another admitted approach. }
    Entry:=FRiders[AHandle].CrossingEntry-
      (FRiders[AHandle].TrafficProgress-FRiders[AHandle].CrossingProgress);
    Result:=Min(Result,Sqrt(4*Max(0,Entry-0.6)));
  end;
end;

function TLaneManager.ScheduledStopDistance(AHandle:Integer;AuthoredDistance:Single):Single;
var Progress,Entry,Finish:Single;
begin
  Result:=AuthoredDistance;
  if(AHandle<0)or(AHandle>=FCount)or not FRiders[AHandle].CrossingSeen then Exit;
  Progress:=FRiders[AHandle].TrafficProgress-FRiders[AHandle].CrossingProgress;
  Entry:=FRiders[AHandle].CrossingEntry-Progress-0.6;
  Finish:=FRiders[AHandle].CrossingExit-Progress;
  { A STOP may be authored at the start of the turn, while the shared
    scheduler holds the vehicle before the whole crossing road. Serve the
    stop at that same line. A different junction further ahead cannot serve
    this STOP, nor can an unrelated following queue. }
  if(AuthoredDistance>=Entry)and(AuthoredDistance<=Finish)then Result:=Entry;
end;

function TLaneManager.MotorOffset(AHandle:Integer;Minimum,Maximum,Current:Single):Single;
var Dir:TVector3;
begin
  Dir:=Vector3(0,0,1);
  if(AHandle>=0)and(AHandle<FCount)then Dir:=FRiders[AHandle].ForwardDir;
  Result:=MotorOffsetOnPath(AHandle,Minimum,Maximum,Current,Dir);
end;

function TLaneManager.MotorOffsetOnPath(AHandle:Integer;Minimum,Maximum,Current:Single;
  const PathDirection:TVector3):Single;
var K,J:Integer;Target,Best,Cost,Gap,Across,LongGap,SideGap,Horizon,Shift,Alignment,C,S:Single;
    Delta,Right,Forward:TVector3;Clear:Boolean;
begin
  Result:=EnsureRange(Current,Minimum,Maximum);
  if(AHandle<0)or(AHandle>=FCount)or not FRiders[AHandle].PoseValid then Exit;
  { Offsets and lane boundaries live in the road frame, never in the yaw
    frame of a steering vehicle. Changing that frame midway through a pass
    reverses the target and can wedge a long body beside the obstacle. }
  Forward:=Vector3(PathDirection.X,0,PathDirection.Z);
  if Forward.Length<0.001 then Exit;Forward:=Forward.Normalize;
  Right:=TrafficRight(Forward);
  Horizon:=Max(20,FRiders[AHandle].Speed*5+6);Best:=1e30;
  { Stay inside the directed carriageway; never enter oncoming lanes to pass.
    Test the whole lateral sweep against adjacent actors before selecting it. }
  for K:=0 to 8 do begin
    if K=0 then Target:=EnsureRange(Current,Minimum,Maximum)
    else if K=1 then Target:=EnsureRange(0.0,Minimum,Maximum)
    else Target:=Minimum+(Maximum-Minimum)*(K-2)/6;
    Shift:=Target-Current;Clear:=True;
    for J:=0 to FCount-1 do begin
      if(J=AHandle)or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
      if RecoveryPair(AHandle,J)then Continue;
      Delta:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
      if HeightSeparated(AHandle,J,Delta.Y)or(Delta.LengthSqr>Sqr(Horizon+15))then Continue;
      Gap:=TVector3.DotProduct(Delta,Forward);
      C:=Abs(TVector3.DotProduct(Forward,FRiders[J].CollisionDir));
      S:=Abs(Forward.X*FRiders[J].CollisionDir.Z-Forward.Z*FRiders[J].CollisionDir.X);
      LongGap:=FRiders[AHandle].HalfLength+FRiders[J].HalfLength*C+FRiders[J].HalfWidth*S+0.2;
      SideGap:=FRiders[AHandle].HalfWidth+FRiders[J].HalfWidth*C+FRiders[J].HalfLength*S+0.25;
      Alignment:=TVector3.DotProduct(Forward,FRiders[J].ForwardDir);
      { A slower same-direction follower behind the full body clearance
        yields to its leader; it must not reserve the leader's escape lanes. }
      if(Gap< -LongGap)and(Alignment>0.5)and
        (FRiders[J].Speed<=FRiders[AHandle].Speed+0.5)then Continue;
      if(Gap< -LongGap-4)or(Gap>Horizon+LongGap)then Continue;
      Across:=TVector3.DotProduct(Delta,Right);
      if Abs(Gap)<LongGap+2 then begin
        { The projected corridor can overlap a parked car at an angle even
          when the bodies are clear. Allow escape from that corridor; the
          physical swept boxes still prohibit actual body collisions. }
        if(Abs(Across-Shift)<SideGap)or
          ((Abs(Across)>=SideGap)and
           (Across>Min(0.0,Shift)-SideGap)and(Across<Max(0.0,Shift)+SideGap))then begin Clear:=False;Break end;
      end else if(Gap>0)and((FRiders[J].Speed<FRiders[AHandle].Speed+2)or(Alignment<0.5))then
        if Abs(Across-Shift)<SideGap then begin Clear:=False;Break end;
    end;
    Cost:=Abs(Target)*0.2+Abs(Shift)*0.1;
    if Clear and(Cost<Best)and ForecastLaneClear(AHandle,Target)then begin Best:=Cost;Result:=Target end;
  end;
end;

function TLaneManager.PairLongClearance(A,B:Integer):Single;
var C,S:Single;
begin
  { Preserve bicycle lane planning: physical yaw sweeps use ellipses,
    while rectangular body projections apply only to motor contacts. }
  if not FRiders[A].ExternalLine and not FRiders[B].ExternalLine then Exit(2.4);
  C:=Abs(TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].CollisionDir));
  S:=Abs(FRiders[A].ForwardDir.X*FRiders[B].CollisionDir.Z-
    FRiders[A].ForwardDir.Z*FRiders[B].CollisionDir.X);
  Result:=FRiders[A].HalfLength+FRiders[B].HalfLength*C+FRiders[B].HalfWidth*S+0.2;
end;

function TLaneManager.PairSideClearance(A,B:Integer):Single;
var C,S:Single;
begin
  { Preserve bicycle lane planning: physical yaw sweeps use ellipses,
    while rectangular body projections apply only to motor contacts. }
  if not FRiders[A].ExternalLine and not FRiders[B].ExternalLine then Exit(0.95);
  C:=Abs(TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].CollisionDir));
  S:=Abs(FRiders[A].ForwardDir.X*FRiders[B].CollisionDir.Z-
    FRiders[A].ForwardDir.Z*FRiders[B].CollisionDir.X);
  Result:=FRiders[A].HalfWidth+FRiders[B].HalfWidth*C+FRiders[B].HalfLength*S+0.05;
end;

procedure TLaneManager.SetRiderPose(AHandle: TLaneRiderHandle;
  const Position, Direction: TVector3; RoadWidth, ActualOffset, Speed: Single);
var D: TVector3;
begin
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  { A route seek/reconnect teleport releases the old entry priority. }
  if FRiders[AHandle].PoseValid and
    ((Position-FRiders[AHandle].WorldPosition).Length>Max(8,FRiders[AHandle].Speed*FLastDT*3+2))then begin
    FRiders[AHandle].PassageKey:=0;FRiders[AHandle].PassageAge:=0;
    FRiders[AHandle].PassingTime:=0;
    ClearCrossings(AHandle);
  end else if FRiders[AHandle].PoseValid then
    FRiders[AHandle].TrafficProgress:=FRiders[AHandle].TrafficProgress+
      Sqrt(Sqr(Position.X-FRiders[AHandle].WorldPosition.X)+Sqr(Position.Z-FRiders[AHandle].WorldPosition.Z));
  D:=Vector3(Direction.X,0,Direction.Z);
  if D.Length<0.001 then D:=Vector3(0,0,1) else D:=D.Normalize;
  if FRiders[AHandle].PoseValid and
    (TVector3.DotProduct(D,FRiders[AHandle].ForwardDir)<0.85)then FForecastNext:=0;
  FRiders[AHandle].WorldPosition:=Position;
  FRiders[AHandle].ForwardDir:=D;
  FRiders[AHandle].CollisionDir:=D;
  FRiders[AHandle].RoadWidth:=Max(0,RoadWidth);
  FRiders[AHandle].ActualOffset:=ActualOffset;
  FRiders[AHandle].Speed:=Max(0,Speed);
  FRiders[AHandle].PoseValid:=True;
end;

procedure TLaneManager.SetRiderHeading(AHandle:TLaneRiderHandle;const Direction:TVector3);
var D:TVector3;
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  D:=Vector3(Direction.X,0,Direction.Z);
  if D.Length>0.001 then FRiders[AHandle].CollisionDir:=D.Normalize;
end;

procedure TLaneManager.InvalidateRiderPose(AHandle: TLaneRiderHandle);
begin
  if (AHandle>=0) and (AHandle<FCount) then begin
    ClearCrossings(AHandle);
    FRiders[AHandle].PoseValid:=False;
    FRiders[AHandle].PassingTime:=0;
    FRiders[AHandle].PassageKey:=0;FRiders[AHandle].PassageAge:=0;
  end;
end;

procedure TLaneManager.SetNarrowPassage(AHandle:TLaneRiderHandle;Key:QWord;
  Forward,Inside:Boolean;EntryDistance:Single;Exclusive:Boolean);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if(FRiders[AHandle].PassageKey<>Key)or
    (FRiders[AHandle].PassageForward<>Forward)then FRiders[AHandle].PassageAge:=0;
  FRiders[AHandle].PassageKey:=Key;FRiders[AHandle].PassageForward:=Forward;
  FRiders[AHandle].PassageInside:=Inside;FRiders[AHandle].PassageDistance:=EntryDistance;
  FRiders[AHandle].PassageExclusive:=Exclusive;
end;

function TLaneManager.ReservePlacement(AHandle: TLaneRiderHandle;
  const Center, Direction: TVector3; RoadWidth: Single; out Offset: Single): Boolean;
var L,J,Best: Integer; Cost,BestCost,Along,Across,C,S,LongGap,SideGap: Single;
    P,D,Right,Delta: TVector3; SlotFree: Boolean;
begin
  Result:=False; Offset:=0;
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  D:=Vector3(Direction.X,0,Direction.Z);
  if D.Length<0.001 then D:=Vector3(0,0,1) else D:=D.Normalize;
  Right:=Vector3(-D.Z,0,D.X); Best:=-1; BestCost:=1e30;
  for L:=0 to FLaneCount-1 do begin
    P:=Center+Right*OffsetForWidth(L,RoadWidth); SlotFree:=True;
    for J:=0 to FCount-1 do begin
      if (J=AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
      Delta:=FRiders[J].WorldPosition-P;
      if HeightSeparated(AHandle,J,Delta.Y) then Continue;
      Along:=TVector3.DotProduct(Delta,D); Across:=TVector3.DotProduct(Delta,Right);
      C:=Abs(TVector3.DotProduct(D,FRiders[J].CollisionDir));
      S:=Abs(D.X*FRiders[J].CollisionDir.Z-D.Z*FRiders[J].CollisionDir.X);
      if not FRiders[AHandle].ExternalLine and not FRiders[J].ExternalLine then begin
        LongGap:=2.4;SideGap:=0.95;
      end else begin
        LongGap:=FRiders[AHandle].HalfLength+FRiders[J].HalfLength*C+FRiders[J].HalfWidth*S+0.2;
        SideGap:=FRiders[AHandle].HalfWidth+FRiders[J].HalfWidth*C+FRiders[J].HalfLength*S+0.05;
      end;
      if (Abs(Along)<LongGap) and (Abs(Across)<SideGap) then begin SlotFree:=False;Break end;
    end;
    Cost:=Abs(L-FDefaultLane);
    if FRiders[AHandle].Pedestrian then begin
      { Wait for an empty edge slot farther along the path, never spawn a
        pedestrian in the centre just because a cyclist occupies the edge. }
      if L<>FLaneCount-1 then Continue;
      Cost:=0;
    end;
    if SlotFree and (Cost<BestCost) then begin Best:=L;BestCost:=Cost end;
  end;
  if Best<0 then Exit;
  FRiders[AHandle].Lane:=Best; FRiders[AHandle].SmoothLane:=Best;
  Offset:=OffsetForWidth(Best,RoadWidth);
  if FRiders[AHandle].Pedestrian then begin
    FRiders[AHandle].FootOffset:=Offset;FRiders[AHandle].FootSmoothOffset:=Offset;
  end;
  SetRiderPose(AHandle,Center+Right*Offset,D,RoadWidth,Offset,0);
  Result:=True;
end;

function TLaneManager.LaneClear(AHandle: Integer; ALane, Clearance: Single): Boolean;
var J: Integer; Target,OtherTarget,Gap,Across,FutureAcross,CurrentAcross,LowSide,HighSide,LongGap,SideGap: Single;
    Right,OtherRight,Delta,Future: TVector3;
    Cooperative:Boolean;
begin
  Result:=True;
  if not FRiders[AHandle].PoseValid then begin
    for J:=0 to FCount-1 do begin
      if (J=AHandle) or not FRiders[J].Active then Continue;
      Gap:=WrapDistance(FRiders[J].LoopPos-FRiders[AHandle].LoopPos,FPathTotalLength);
      if Gap>FPathTotalLength*0.5 then Gap:=Gap-FPathTotalLength;
      if (Abs(Gap)<Clearance) and
         ((FRiders[J].Lane=ALane) or (Abs(FRiders[J].SmoothLane-ALane)<0.95)) then Exit(False);
    end;
    Exit;
  end;
  Right:=Vector3(-FRiders[AHandle].ForwardDir.Z,0,FRiders[AHandle].ForwardDir.X);
  Target:=OffsetForWidth(ALane,FRiders[AHandle].RoadWidth);
  CurrentAcross:=FRiders[AHandle].ActualOffset;
  LowSide:=Min(CurrentAcross,Target)-0.95;
  HighSide:=Max(CurrentAcross,Target)+0.95;
  for J:=0 to FCount-1 do begin
    if (J=AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    if RecoveryPair(AHandle,J)then Continue;
    Delta:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if (HeightSeparated(AHandle,J,Delta.Y)) or (Delta.Length>Clearance+5) then Continue;
    LongGap:=PairLongClearance(AHandle,J);SideGap:=PairSideClearance(AHandle,J);
    LowSide:=Min(CurrentAcross,Target)-SideGap;HighSide:=Max(CurrentAcross,Target)+SideGap;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    if Abs(Gap)>=Clearance then Continue;
    { A same-direction follower behind the full bicycle clearance already
      yields through TrafficLimit/swept contact. At equal or lower speed it
      must not reserve every exit lane in front of its leader. }
    if(Gap< -LongGap)and(TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)>0.5)and
      (FRiders[J].Speed<=FRiders[AHandle].Speed+0.5)then Continue;
    { Company riders may follow a moving wheel, but an oncoming rider or
      a stopped obstacle still reserves the full approach corridor. }
    if FRiders[AHandle].CompanyLine and(FRiders[J].Kind=tpkRider)and(Gap>=Max(2.8,LongGap))and(FRiders[J].Speed>0.5)and
      (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)>0.95)then Continue;
    Across:=CurrentAcross+TVector3.DotProduct(Delta,Right);
    OtherRight:=Vector3(-FRiders[J].ForwardDir.Z,0,FRiders[J].ForwardDir.X);
    OtherTarget:=TargetOffset(J);
    { A stopped cyclist cannot slide to a requested lane: steering needs
      forward travel. Reserving that phantom side position blocks the real
      free side as well and deadlocks an exit beside a waiting cyclist. }
    Cooperative:=(FRiders[AHandle].PassingTime>0)and(FRiders[J].PassingTime>0)and
      (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)<-0.65);
    if(FRiders[J].Speed<0.1)and not Cooperative then OtherTarget:=FRiders[J].ActualOffset;
    Future:=Delta+OtherRight*(OtherTarget-FRiders[J].ActualOffset);
    FutureAcross:=CurrentAcross+TVector3.DotProduct(Future,Right);
    if(Abs(FutureAcross-Target)<SideGap)or
      ((Abs(Across-Target)<SideGap)and not(Cooperative and(Gap>0)))then Exit(False);
    { A target beyond a nearby bicycle is not reachable by steering through
      its side. Re-evaluate that lane before braking reaches zero, while the
      genuinely free side remains selectable. }
    { A bicycle whose centre is slightly behind is still alongside us.
      A far-side target can be farther from its centre than our current
      position, yet reaching it would still cross the whole bicycle. }
    if(Gap> -LongGap)and(Gap<6)and
      (Across>Min(CurrentAcross,Target))and(Across<Max(CurrentAcross,Target))then Exit(False);
    { Do not sweep sideways through a rider already alongside us. }
    if (Abs(Gap)<LongGap) and
      (((Across>LowSide) and (Across<HighSide) and
        (Abs(Across-Target)<Abs(Across-CurrentAcross))) or
       ((FutureAcross>LowSide) and (FutureAcross<HighSide) and
        (Abs(FutureAcross-Target)<Abs(FutureAcross-CurrentAcross))))then Exit(False);
  end;
  Result:=ForecastLaneClear(AHandle,Target);
end;

function TLaneManager.ConstrainMovement(Tag: Pointer; const Position, Movement: TVector3;
  Commit: Boolean): TVector3;
var I,J: Integer; Delta,CurrentHeading: TVector3;
    Limit,Travel,HeadingLength: Single;PairLimit:Double;
begin
  Result:=Movement; I:=FindRider(Tag);
  if (I<0) or not FRiders[I].Active or not FRiders[I].PoseValid then Exit;
  Limit:=1; Travel:=Movement.Length;
  { A render frame can contain many fixed steps. The proposed displacement
    already follows this step's physical heading, unlike the frame snapshot.
    Keep extrapolation read-only; only committed motion updates the snapshot. }
  CurrentHeading:=FRiders[I].CollisionDir;
  HeadingLength:=Sqrt(Sqr(Movement.X)+Sqr(Movement.Z));
  if (HeadingLength>0.000001) and not FRiders[I].ExternalLine then
    CurrentHeading:=Vector3(Movement.X/HeadingLength,0,Movement.Z/HeadingLength);
  if Travel>0.000001 then for J:=0 to FCount-1 do begin
    if (J=I) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    if RecoveryPair(I,J)then Continue;
    Delta:=Position-FRiders[J].WorldPosition;
    if (HeightSeparated(I,J,-Delta.Y)) or (Sqr(Delta.X)+Sqr(Delta.Z)>Sqr(Travel+FRiders[I].HalfLength+FRiders[J].HalfLength+FRiders[I].HalfWidth+FRiders[J].HalfWidth)) then Continue;
    { Segment tangents jump at path vertices; the bicycle itself turns
      continuously. Using lane tangents here expands its ellipse sideways
      into an adjacent rider at a bend, creating a false existing overlap. }
    if FRiders[I].ExternalLine or FRiders[J].ExternalLine then
      PairLimit:=TrafficBoxSweepLimit(Delta.X,Delta.Z,Movement.X,Movement.Z,
        CurrentHeading.X,CurrentHeading.Z,FRiders[J].CollisionDir.X,
        FRiders[J].CollisionDir.Z,Travel,FRiders[I].HalfLength,FRiders[I].HalfWidth,
        FRiders[J].HalfLength,FRiders[J].HalfWidth)
    else PairLimit:=TrafficSweepLimit(Delta.X,Delta.Z,Movement.X,Movement.Z,
      CurrentHeading.X,CurrentHeading.Z,FRiders[J].CollisionDir.X,
      FRiders[J].CollisionDir.Z,Travel,FRiders[I].HalfLength,FRiders[I].HalfWidth,
      FRiders[J].HalfLength,FRiders[J].HalfWidth);
    Limit:=Min(Limit,PairLimit);
    if Limit<=0 then Break;
  end;
  Result:=Movement*Limit;
  { Keep subsequent fixed steps and other riders' sweeps up to date. }
  if Commit then begin
    FRiders[I].TrafficProgress:=FRiders[I].TrafficProgress+Sqrt(Sqr(Result.X)+Sqr(Result.Z));
    FRiders[I].WorldPosition:=Position+Result;
    FRiders[I].CollisionDir:=CurrentHeading;
  end;
end;

function TLaneManager.ConstrainHeading(Tag:Pointer;
  const Position,PreviousDir,ProposedDir:TVector3;Commit:Boolean):TVector3;
var I,J,Nodes:Integer;Delta:TVector3;PreviousYaw,AcceptedYaw,PeerYaw:Double;
    HaveAngles:Boolean;
begin
  Result:=ProposedDir;I:=FindRider(Tag);
  if(I<0)or not FRiders[I].Active or not FRiders[I].PoseValid then Exit;
  HaveAngles:=False;
  { No allocation, no raycast and no trig for zero turns or remote peers. }
  if(Sqr(ProposedDir.X-PreviousDir.X)+Sqr(ProposedDir.Z-PreviousDir.Z)>1e-14)then
    for J:=0 to FCount-1 do begin
      if(J=I)or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
      if RecoveryPair(I,J)then Continue;
      Delta:=Position-FRiders[J].WorldPosition;
      if(HeightSeparated(I,J,-Delta.Y))or(Sqr(Delta.X)+Sqr(Delta.Z)>Sqr(FRiders[I].HalfLength+FRiders[J].HalfLength+FRiders[I].HalfWidth+FRiders[J].HalfWidth))then Continue;
      if not HaveAngles then begin
        PreviousYaw:=ArcTan2(PreviousDir.Z,PreviousDir.X);
        AcceptedYaw:=ArcTan2(ProposedDir.Z,ProposedDir.X);HaveAngles:=True;
      end;
      PeerYaw:=ArcTan2(FRiders[J].CollisionDir.Z,FRiders[J].CollisionDir.X);
      if FRiders[I].ExternalLine or FRiders[J].ExternalLine then
        AcceptedYaw:=TrafficBoxYawLimit(Delta.X,Delta.Z,PreviousYaw,AcceptedYaw,PeerYaw,
          FRiders[I].HalfLength,FRiders[I].HalfWidth,FRiders[J].HalfLength,FRiders[J].HalfWidth,Nodes)
      else AcceptedYaw:=TrafficYawLimit(Delta.X,Delta.Z,PreviousYaw,AcceptedYaw,PeerYaw,Nodes,
        FRiders[I].HalfLength,FRiders[I].HalfWidth,FRiders[J].HalfLength,FRiders[J].HalfWidth);
    end;
  if HaveAngles then Result:=Vector3(Cos(AcceptedYaw),0,Sin(AcceptedYaw));
  { Turnaround may return before a translation step: publish the accepted
    physical heading here as well, but never mutate during a read-only query. }
  if Commit then FRiders[I].CollisionDir:=Result;
end;

function TLaneManager.TrafficLimit(AHandle: TLaneRiderHandle;AllowMotorCrawl:Boolean): Single;
var J: Integer; Delta,Right,PairForward,PairRight: TVector3; Gap,Across,LeaderSpeed,LeadLimit: Single;
    PeerWins,Exclusive:Boolean;SideRequest,LongGap,SideGap,FollowingGap:Single;
    Crossing:PTrafficCrossing;
begin
  Result:=JunctionLimit(AHandle);
  if (AHandle<0) or (AHandle>=FCount) or not FRiders[AHandle].PoseValid then Exit;
  if(AHandle<Length(FForecast))and FForecast[AHandle].Valid then
    Result:=Min(Result,FForecast[AHandle].SpeedLimit);
  if FRiders[AHandle].RecoveryActive then begin
    if not FRiders[AHandle].RecoveryLeader and
      (FCrossingClock-FRiders[AHandle].RecoverySince<1.5)then Exit(0);
    Result:=Min(Result,2.0);
  end;
  Right:=Vector3(-FRiders[AHandle].ForwardDir.Z,0,FRiders[AHandle].ForwardDir.X);
  for J:=0 to FCount-1 do begin
    if (J=AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    if RecoveryPair(AHandle,J)then Continue;
    Exclusive:=FRiders[AHandle].PassageExclusive or FRiders[J].PassageExclusive;
    if Exclusive then
      { One physical queue into a terminal: front bicycle first, then hold
        every follower until its return. No local-handle tie-breaker. }
      { No distance dead band here: side-by-side riders can wait at the same
        stop line, and a 10 cm tie previously admitted both. Use a strict
        shared order, independent of the local registration handles. }
      PeerWins:=FRiders[J].PassageInside or
        (FRiders[J].PassageDistance<FRiders[AHandle].PassageDistance)or
        ((FRiders[J].PassageDistance=FRiders[AHandle].PassageDistance)and
         ((FRiders[J].WorldPosition.X<FRiders[AHandle].WorldPosition.X)or
          ((FRiders[J].WorldPosition.X=FRiders[AHandle].WorldPosition.X)and
           (FRiders[J].WorldPosition.Z<FRiders[AHandle].WorldPosition.Z))))
    else PeerWins:=FRiders[J].PassageInside or
      (FRiders[J].PassageAge>FRiders[AHandle].PassageAge+2)or
      ((Abs(FRiders[J].PassageAge-FRiders[AHandle].PassageAge)<=2)and FRiders[J].PassageForward);
    { Reserve a whole connected single-file corridor, including bends hundreds
      of metres ahead. Wait on the wide approach, leaving room for its exit.
      Riders already inside clear it first. Among approaches the oldest request
      wins; arrivals within the relay delay choose the same canonical direction
      on every client, independent of local handle allocation. }
    if(FRiders[AHandle].PassageKey<>0)and not FRiders[AHandle].PassageInside and
      (FRiders[J].PassageKey=FRiders[AHandle].PassageKey)and
      (Exclusive or(FRiders[J].PassageForward<>FRiders[AHandle].PassageForward))and PeerWins then
      Result:=Min(Result,Sqrt(4*Max(0,FRiders[AHandle].PassageDistance-20)));
    Crossing:=PairCrossing(AHandle,J);
    { A crossing is a shared reservation, not two stationary leaders facing
      each other. Its stop line is upstream of both full footprints. Actual
      swept contacts remain authoritative even for the admitted participant. }
    if(Crossing<>nil)and Crossing^.Active then Continue;
    Delta:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if (HeightSeparated(AHandle,J,Delta.Y)) or (Delta.Length>Max(40,FRiders[AHandle].Speed*4+15)) then Continue;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    Across:=Abs(TVector3.DotProduct(Delta,Right));
    if TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)<-0.65 then begin
      { On a bend the other bicycle lies across the extension of OUR tangent,
        even when both already occupy separate sides. The shared chord frame
        measures the clearance between the two approaches symmetrically. }
      PairForward:=(FRiders[AHandle].ForwardDir-FRiders[J].ForwardDir).Normalize;
      PairRight:=Vector3(-PairForward.Z,0,PairForward.X);
      Gap:=TVector3.DotProduct(Delta,PairForward);
      Across:=Abs(TVector3.DotProduct(Delta,PairRight));
    end;
    LongGap:=PairLongClearance(AHandle,J);SideGap:=PairSideClearance(AHandle,J);
    if (Gap<=0) or (Across>=SideGap) then Continue;
    LeaderSpeed:=Max(0,FRiders[J].Speed*TVector3.DotProduct(
      FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir));
    FollowingGap:=LongGap+0.1;
    if FRiders[AHandle].Kind=tpkVehicle then
      FollowingGap:=LongGap+1+FRiders[AHandle].Speed*0.9;
    LeadLimit:=Sqrt(Sqr(LeaderSpeed)+4*Max(0,Gap-FollowingGap));
    { A validated adjacent lane may bypass ordinary following, never the
      crossing reservation already accumulated in Result. }
    if AllowMotorCrawl and(FRiders[AHandle].Kind=tpkVehicle)then LeadLimit:=Max(LeadLimit,1.0);
    if FRiders[AHandle].BypassActive and(J=FRiders[AHandle].BypassBlocker)and
      (FRiders[J].Speed<0.5)then LeadLimit:=Max(LeadLimit,2.0);
    { A free side can be reached at walking speed; the physical sweep remains
      authoritative. Min with Result preserves a zero corridor reservation. }
    if not FRiders[AHandle].ExternalLine and(LeadLimit<0.8)and
      (Abs(TargetOffset(AHandle)-FRiders[AHandle].ActualOffset)>
        IfThen((FRiders[AHandle].PassingTime>0)or(FRiders[J].Speed<0.1),0.005,0.15))and
      LaneClear(AHandle,FRiders[AHandle].Lane,6)then LeadLimit:=0.8;
    { When already nose-to-nose, first turn into the agreed free side.
      Crawling straight ahead during the lane blend consumes the remaining
      turning clearance and wedges both swept bicycle shapes together. }
    if not FRiders[AHandle].ExternalLine and not FRiders[AHandle].Pedestrian and(FRiders[AHandle].PassingTime>0)and(Gap<4)and(Across<0.65)and
      (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)<-0.65)and
      (OffsetForWidth(FRiders[AHandle].Lane,FRiders[AHandle].RoadWidth)-FRiders[AHandle].ActualOffset>0.2)and
      (TVector3.DotProduct(FRiders[AHandle].CollisionDir,Right)<Min(0.55,
       (OffsetForWidth(FRiders[AHandle].Lane,FRiders[AHandle].RoadWidth)-FRiders[AHandle].ActualOffset)*0.8))then LeadLimit:=0;
    { Departing beside a stationary wheel needs turning space too. Rotate
      toward the clear lane before the crawl consumes the rear clearance;
      the heading sweep still rejects rotations into an adjacent bicycle. }
    SideRequest:=TargetOffset(AHandle)-FRiders[AHandle].ActualOffset;
    if not FRiders[AHandle].ExternalLine and not FRiders[AHandle].Pedestrian and(FRiders[J].Speed<0.1)and
      (Gap<4)and(Across<0.65)and(Abs(SideRequest)>0.2)and
      LaneClear(AHandle,FRiders[AHandle].Lane,6)and
      (TVector3.DotProduct(FRiders[AHandle].CollisionDir,Right)*Sign(SideRequest)<
        Min(0.55,Abs(SideRequest)*0.8))then LeadLimit:=0;
    Result:=Min(Result,LeadLimit);
  end;
end;

function TLaneManager.TrafficLookAhead(AHandle:TLaneRiderHandle):Single;
var J:Integer;Delta,Right:TVector3;Gap:Single;
begin
  Result:=0;
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if(AHandle>=0)and(AHandle<FCount)and FRiders[AHandle].Pedestrian then
    Exit(Max(0.8,FRiders[AHandle].Speed*0.45));
  if(AHandle>=0)and(AHandle<FCount)and(FRiders[AHandle].PassingTime>0)then
    Exit(Max(0.7,FRiders[AHandle].Speed*0.65));
  { A nearby stopped wheel needs the same tight steering horizon as an
    oncoming pass. The normal five-metre route carrot otherwise drives us
    into its rear before reaching the already selected free lane. Preserve
    ordinary route smoothing as soon as there is lateral clearance. }
  if not FRiders[AHandle].PoseValid then Exit;
  Right:=Vector3(-FRiders[AHandle].ForwardDir.Z,0,FRiders[AHandle].ForwardDir.X);
  if(Abs(TargetOffset(AHandle)-FRiders[AHandle].ActualOffset)<0.005)and
    (Abs(TVector3.DotProduct(FRiders[AHandle].CollisionDir,Right))<0.03)then Exit;
  for J:=0 to FCount-1 do begin
    if(J=AHandle)or not FRiders[J].Active or not FRiders[J].PoseValid or
      (FRiders[J].Speed>0.5)then Continue;
    Delta:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if(HeightSeparated(AHandle,J,Delta.Y))or(Delta.LengthSqr>100)then Continue;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    { Keep the short horizon while straightening alongside the obstacle.
      Restoring the distant carrot at the first clear centimetre otherwise
      lets the bicycle's remaining yaw carry it over a narrow road edge. }
    if(Gap> -2.4)and(Gap<8)and(Abs(TVector3.DotProduct(Delta,Right))<1.6)then
      Exit(Min(Max(0.7,FRiders[AHandle].Speed*0.65),Max(0.25,(Gap-2.4)*0.5)));
  end;
end;

procedure TLaneManager.PlanOncoming(const Dt:Single);
var I,J:Integer;Delta,Right,PairForward:TVector3;Along,Across,Horizon,Width,Target:Single;
  procedure ChooseSide(A,B:Integer);
  var R,D:TVector3;PeerOffset,Edge,Candidate,Clearance:Single;
  begin
    if FRiders[A].ExternalLine or FRiders[A].FreeMotion or FRiders[A].Pedestrian then Exit;
    R:=Vector3(-FRiders[A].ForwardDir.Z,0,FRiders[A].ForwardDir.X);
    Candidate:=Max(FRiders[A].ActualOffset,Max(0.9,OffsetForWidth(FDefaultLane,FRiders[A].RoadWidth)));
    if FRiders[B].FreeMotion then begin
      { Only the bot commits to a manoeuvre. The user is an observed moving
        body, never a fictitious second participant obeying our lane plan. }
      D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
      PeerOffset:=FRiders[A].ActualOffset+TVector3.DotProduct(D,R);
      Edge:=Max(0,FRiders[A].RoadWidth*0.5-FRiders[A].HalfWidth-0.15);
      Clearance:=PairSideClearance(A,B)+0.15;
      Candidate:=Max(Candidate,PeerOffset+Clearance);
      if Candidate>Edge then Candidate:=PeerOffset-Clearance;
      if(Candidate< -Edge)or(Candidate>Edge)then Exit;
    end;
    FRiders[A].PassingOffset:=Candidate;FRiders[A].PassingTime:=1.2;
  end;
begin
  for I:=0 to FCount-1 do FRiders[I].PassingTime:=Max(0,FRiders[I].PassingTime-Max(0,Dt));
  { Decide both sides from the same pose snapshot, before lane selection.
    Centre-following on a cycle track must still leave its right half usable.
    Truly single-file passages remain governed by their entry reservation. }
  for I:=0 to FCount-1 do if FRiders[I].Active and FRiders[I].PoseValid then
    for J:=I+1 to FCount-1 do if FRiders[J].Active and FRiders[J].PoseValid then begin
      if FRiders[I].ExternalLine and FRiders[J].ExternalLine then Continue;
      if RecoveryPair(I,J)then Continue;
      Width:=Min(FRiders[I].RoadWidth,FRiders[J].RoadWidth);
      if FRiders[I].FreeMotion then Width:=FRiders[J].RoadWidth;
      if FRiders[J].FreeMotion then Width:=FRiders[I].RoadWidth;
      if Width<TrafficPassingWidth then Continue;
      if TVector3.DotProduct(FRiders[I].ForwardDir,FRiders[J].ForwardDir)>-0.65 then Continue;
      Delta:=FRiders[J].WorldPosition-FRiders[I].WorldPosition;
      Horizon:=EnsureRange(10*(FRiders[I].Speed+FRiders[J].Speed)+8,18,400);
      if(HeightSeparated(I,J,Delta.Y))or(Delta.LengthSqr>Sqr(Horizon+4))then Continue;
      Along:=TVector3.DotProduct(Delta,FRiders[I].ForwardDir);
      if(Along< -4)or(Along>Horizon)then Continue;
      Along:=TVector3.DotProduct(-Delta,FRiders[J].ForwardDir);
      if(Along< -4)or(Along>Horizon)then Continue;
      PairForward:=(FRiders[I].ForwardDir-FRiders[J].ForwardDir).Normalize;
      Right:=Vector3(-PairForward.Z,0,PairForward.X);
      Across:=Abs(TVector3.DotProduct(Delta,Right));
      if Across>Min(4,Width*0.5)+0.9 then Continue;
      { Keep an agreed pass until the bodies have passed each other. A clear
        prediction is the result of that manoeuvre, not a reason to return
        both riders to the centre line before they meet. }
      if(Delta.LengthSqr>Sqr(18))and(FRiders[I].PassingTime<=0)and
        (FRiders[J].PassingTime<=0)and(ForecastConflict(I,J,0)<0)then Continue;
      ChooseSide(I,J);ChooseSide(J,I);
    end;
  for I:=0 to FCount-1 do if(FRiders[I].PassingTime>0)and not FRiders[I].ExternalLine and
    not FRiders[I].FreeMotion and not FRiders[I].Pedestrian then begin
    { Do not pull a rider already farther right across its waiting neighbour
      merely to form the minimum passing line. }
    Target:=FRiders[I].PassingOffset;
    FRiders[I].Lane:=LaneForOffset(Target,FRiders[I].RoadWidth);
  end;
end;

procedure TLaneManager.SetSteering(AHandle: TLaneRiderHandle; Enabled: Boolean; Axis: Single);
begin
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  FRiders[AHandle].ManualSteering:=Enabled;
  FRiders[AHandle].SteeringAxis:=EnsureRange(Axis,-1,1);
end;

procedure TLaneManager.SetCompanyLine(AHandle:TLaneRiderHandle;Enabled:Boolean;Offset:Single);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  FRiders[AHandle].CompanyLine:=Enabled;
  FRiders[AHandle].CompanyOffset:=Offset;
end;

function TLaneManager.TargetOffset(AHandle:Integer):Single;
begin
  if FRiders[AHandle].ExternalLine or FRiders[AHandle].FreeMotion then Result:=FRiders[AHandle].ActualOffset
  else if FRiders[AHandle].BypassActive then Result:=FRiders[AHandle].BypassOffset
  else if FRiders[AHandle].Pedestrian then Result:=FRiders[AHandle].FootOffset
  else Result:=OffsetForWidth(FRiders[AHandle].Lane,FRiders[AHandle].RoadWidth);
end;

procedure TLaneManager.SetPedestrianLine(AHandle:TLaneRiderHandle;Offset:Single);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if not FRiders[AHandle].Pedestrian then FRiders[AHandle].FootSmoothOffset:=Offset;
  FRiders[AHandle].Pedestrian:=True;FRiders[AHandle].FootOffset:=Offset;
  SetParticipantShape(AHandle,tpkPedestrian,0.35,0.30,1.8);
  FRiders[AHandle].Lane:=FLaneCount-1;
end;

function TLaneManager.PlannedOffset(AHandle:Integer):Single;
begin
  Result:=0;if(AHandle>=0)and(AHandle<FCount)then Result:=TargetOffset(AHandle);
end;

procedure TLaneManager.ResolveCrossings;
begin
  ResolveStoppedTraffic;
  UpdateForecast;
  PlanCrossings;
end;

procedure TLaneManager.Update(const DeltaTime: Single;DeferCrossings:Boolean);
var I,L,Best: Integer; Approach,Cost,BestCost,Alpha,Preferred: Single;
begin
  FCrossingClock:=FCrossingClock+Max(0,DeltaTime);
  ResolveStoppedTraffic;
  UpdateForecast;
  PlanOncoming(DeltaTime);
  for I:=0 to FCount-1 do begin
    if not FRiders[I].Active then Continue;
    if FRiders[I].PassageKey<>0 then FRiders[I].PassageAge:=FRiders[I].PassageAge+Max(0,DeltaTime);
    if FRiders[I].JunctionKey<>0 then FRiders[I].JunctionAge:=FRiders[I].JunctionAge+Max(0,DeltaTime);
    if FRiders[I].ExternalLine or FRiders[I].FreeMotion then Continue;
    if FRiders[I].BypassActive then Continue;
    if FRiders[I].Pedestrian then begin
      FRiders[I].Lane:=FLaneCount-1;Continue;
    end;
    FRiders[I].Lane:=EnsureRange(FRiders[I].Lane,0,FLaneCount-1);
    if FRiders[I].PassingTime>0 then Continue;
    if FRiders[I].ManualSteering then
    begin
      { Center holds the selected line. Request the next slot only after the
        previous smooth transition; traffic clearance and road edges still
        apply. The normal traffic speed limiter handles a blocked line. }
      if (FRiders[I].Speed>0.3) and (Abs(FRiders[I].SteeringAxis)>0.08) and
        (Abs(FRiders[I].SmoothLane-FRiders[I].Lane)<0.2) then
      begin
        L:=EnsureRange(Round(FRiders[I].Lane)-Sign(FRiders[I].SteeringAxis),0,FLaneCount-1);
        if (L<>FRiders[I].Lane) and LaneClear(I,L,4) then FRiders[I].Lane:=L;
      end;
      Continue;
    end;
    if FRiders[I].CompanyLine then begin
      Preferred:=LaneForOffset(FRiders[I].CompanyOffset,FRiders[I].RoadWidth);
      { 2.8 m between centres is longer than a bicycle. Collision sweeps,
        heading constraints and TrafficLimit still arbitrate every step. }
      if LaneClear(I,Preferred,12+FRiders[I].Speed)then begin
        FRiders[I].Lane:=Preferred;Continue;
      end;
    end;
    Approach:=12+Min(18,FRiders[I].Speed*0.8);
    if not LaneClear(I,FRiders[I].Lane,Approach) then begin
      Best:=-1; BestCost:=1e30;
      for L:=0 to FLaneCount-1 do if LaneClear(I,L,Approach) then begin
        Cost:=Abs(L-FDefaultLane)+0.2*Abs(L-FRiders[I].SmoothLane);
        if Cost<BestCost then begin Best:=L;BestCost:=Cost end;
      end;
      if Best>=0 then FRiders[I].Lane:=Best;
    end else if (FRiders[I].Lane<>FDefaultLane) and LaneClear(I,FDefaultLane,Approach+5) then
      FRiders[I].Lane:=FDefaultLane;
  end;
  Alpha:=1-Exp(-3*Max(DeltaTime,0));
  for I:=0 to FCount-1 do begin
    if FRiders[I].BypassActive or FRiders[I].BypassReturning then begin
      FRiders[I].BypassSmoothOffset:=FRiders[I].BypassSmoothOffset+
        (TargetOffset(I)-FRiders[I].BypassSmoothOffset)*Alpha;
      if not FRiders[I].BypassActive and
        (Abs(TargetOffset(I)-FRiders[I].BypassSmoothOffset)<0.02)then FRiders[I].BypassReturning:=False;
    end;
    if FRiders[I].Pedestrian then begin
      FRiders[I].FootSmoothOffset:=FRiders[I].FootSmoothOffset+
        EnsureRange((FRiders[I].FootOffset-FRiders[I].FootSmoothOffset)*Alpha,
          -0.65*Max(0,DeltaTime),0.85*Max(0,DeltaTime));
    end;
    if FRiders[I].CompanyLine and not FRiders[I].ManualSteering and(FRiders[I].PassingTime<=0) then
      FRiders[I].SmoothLane:=FRiders[I].SmoothLane+
        (FRiders[I].Lane-FRiders[I].SmoothLane)*(1-Exp(-Max(DeltaTime,0)))
    else FRiders[I].SmoothLane:=FRiders[I].SmoothLane+(FRiders[I].Lane-FRiders[I].SmoothLane)*Alpha;
    FRiders[I].PrevLoopPos:=FRiders[I].LoopPos;
  end;
  FLastDT:=DeltaTime;
  if not DeferCrossings then PlanCrossings;
end;

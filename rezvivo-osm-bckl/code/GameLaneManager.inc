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

function TLaneManager.JunctionHold(AHandle:Integer;out Blocker:Integer):Single;
var J:Integer;C:PTrafficCrossing;Entry:Single;
begin
  Result:=MaxSpeed;Blocker:=-1;
  if (AHandle<0) or (AHandle>=FCount) or not FRiders[AHandle].CrossingSeen then Exit;
  for J:=0 to FCount-1 do if (J<>AHandle) and FRiders[J].Active and FRiders[J].PoseValid then begin
    C:=PairCrossing(AHandle,J);
    if (C=nil) or not C^.Active or C^.Concurrent or (C^.Winner=AHandle) or
       RecoveryPair(AHandle,J) then Continue;
    Blocker:=J;
    { Prefer the admitted participant to an unready member of its queue. }
    if C^.Winner=J then Break;
  end;
  if Blocker<0 then Exit;
  { All losing pairs share one stop line before the first conflicting strip.
    Do not wait at a later lane after obstructing an admitted approach. }
  Entry:=FRiders[AHandle].CrossingEntry-
    (FRiders[AHandle].TrafficProgress-FRiders[AHandle].CrossingProgress);
  Result:=Min(MaxSpeed,Sqrt(4*Max(0,Entry-0.6)));
end;

function TLaneManager.JunctionLimit(AHandle:Integer):Single;
var Blocker:Integer;
begin
  Result:=JunctionHold(AHandle,Blocker);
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
  { Ordinary obstacle avoidance stays inside the directed carriageway.
    PlanCyclePass owns the timed excursion around a slower bicycle. }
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
    FForecastNext:=0;
    FRiders[AHandle].PassageKey:=0;FRiders[AHandle].PassageAge:=0;
    FRiders[AHandle].PassingTime:=0;
    FRiders[AHandle].YieldUntil:=0;FRiders[AHandle].YieldBlend:=False;
    ClearCrossings(AHandle);
  end else if FRiders[AHandle].PoseValid then
    FRiders[AHandle].TrafficProgress:=FRiders[AHandle].TrafficProgress+
      Sqrt(Sqr(Position.X-FRiders[AHandle].WorldPosition.X)+Sqr(Position.Z-FRiders[AHandle].WorldPosition.Z));
  D:=Vector3(Direction.X,0,Direction.Z);
  if D.Length<0.001 then D:=Vector3(0,0,1) else D:=D.Normalize;
  if not FRiders[AHandle].PoseValid or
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
    FRiders[AHandle].YieldUntil:=0;FRiders[AHandle].YieldBlend:=False;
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
    Cooperative,Separated:Boolean;
    Closing,ShiftTime:Single;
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
    if PassingRiderLines(AHandle,J,Target,Separated) then begin
      if not Separated then Exit(False);
      Continue; { ForecastLaneClear below still checks the moving footprints. }
    end;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    if Abs(Gap)>=Clearance then Continue;
    { A same-direction follower behind the full bicycle clearance already
      yields through TrafficLimit/swept contact. At equal or lower speed it
      must not reserve every exit lane in front of its leader. }
    if(Gap< -LongGap)and(TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)>0.5)and
      (FRiders[J].Speed<=FRiders[AHandle].Speed+0.5)then Continue;
    { Several riders can yield in single file. A longitudinal gap that
      stays open throughout the shift does not reserve the roadside slot.
      The shared trajectory forecast below still checks the complete sweep. }
    if(FRiders[AHandle].Kind=tpkRider)and
      (FRiders[AHandle].YieldBlend or
       ((FRiders[AHandle].YieldUntil>0)and(Abs(ALane-FDefaultLane)<0.01))or
      ((FRiders[AHandle].YieldUntil>FCrossingClock)and(Target>=CurrentAcross-0.01)))and
      (FRiders[J].Kind=tpkRider)and(Min(FRiders[J].Speed,FRiders[AHandle].Speed)>0.5)and
      (TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[J].ForwardDir)>0.95)then begin
      Closing:=Sign(Gap)*(FRiders[AHandle].Speed-FRiders[J].Speed);
      if FRiders[AHandle].Intent.Ready and FRiders[J].Intent.Ready then
        Closing:=Max(Closing,Sign(Gap)*(FRiders[AHandle].Intent.DesiredSpeed-FRiders[J].Intent.DesiredSpeed));
      ShiftTime:=Max(2.0,Abs(Target-CurrentAcross)/0.75+0.5);
      if Abs(Gap)-Max(0.0,Closing)*ShiftTime>LongGap+1 then Continue;
    end;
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
      ((Abs(Across-Target)<SideGap)and not(Cooperative and(Gap>0)))then begin
      { This exemption only covers the published line. A new lane
        still needs the ordinary clearance and the shifted preview. }
      if (Abs(Target-FRiders[AHandle].Intent.PlannedOffset)<0.01) and
         TangentClearOnPath(AHandle,J) then Continue;
      Exit(False);
    end;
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

{ The two directional bicycle ellipses deliberately keep shafts and
  wheels apart. Projecting the long bike onto a turned pedestrian's axes
  can overlap one ellipse despite a clear gap across the entire bicycle.
  For mixed contacts use the same separating axes as the traffic preview. }
function TLaneManager.UseBoxContact(A,B:Integer):Boolean;
begin
  Result:=(FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkRider);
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
  if (HeadingLength>0.000001) and not FRiders[I].ExternalLine then begin
    CurrentHeading:=Vector3(Movement.X/HeadingLength,0,Movement.Z/HeadingLength);
    { Translation along a checked reverse leg preserves the bicycle's nose.
      Both footprint types are symmetric about their longitudinal axis. }
    if TVector3.DotProduct(CurrentHeading,FRiders[I].CollisionDir)<-0.9999 then CurrentHeading:=-CurrentHeading;
  end;
  if Travel>0.000001 then for J:=0 to FCount-1 do begin
    if (J=I) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    if RecoveryPair(I,J)then Continue;
    Delta:=Position-FRiders[J].WorldPosition;
    if (HeightSeparated(I,J,-Delta.Y)) or (Sqr(Delta.X)+Sqr(Delta.Z)>Sqr(Travel+FRiders[I].HalfLength+FRiders[J].HalfLength+FRiders[I].HalfWidth+FRiders[J].HalfWidth)) then Continue;
    { Segment tangents jump at path vertices; the bicycle itself turns
      continuously. Using lane tangents here expands its ellipse sideways
      into an adjacent rider at a bend, creating a false existing overlap. }
    if UseBoxContact(I,J) then
      PairLimit:=TrafficBoxSweepLimit(Delta.X,Delta.Z,Movement.X,Movement.Z,
        CurrentHeading.X,CurrentHeading.Z,FRiders[J].CollisionDir.X,
        FRiders[J].CollisionDir.Z,Travel,FRiders[I].HalfLength,FRiders[I].HalfWidth,
        FRiders[J].HalfLength,FRiders[J].HalfWidth)
    else PairLimit:=TrafficSweepLimit(Delta.X,Delta.Z,Movement.X,Movement.Z,
      CurrentHeading.X,CurrentHeading.Z,FRiders[J].CollisionDir.X,
      FRiders[J].CollisionDir.Z,Travel,FRiders[I].HalfLength,FRiders[I].HalfWidth,
      FRiders[J].HalfLength,FRiders[J].HalfWidth);
    if Commit and (PairLimit<Limit) and (I<Length(FForecast)) then begin
      FForecast[I].TouchPeer:=J;
      FForecast[I].TouchUntil:=FCrossingClock+0.25;
    end;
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
      if UseBoxContact(I,J) then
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
    PeerWins,Exclusive,Separated:Boolean;SideRequest,LongGap,SideGap,FollowingGap:Single;
    Crossing:PTrafficCrossing;
begin
  Result:=JunctionLimit(AHandle);
  if (AHandle<0) or (AHandle>=FCount) or not FRiders[AHandle].PoseValid then Exit;
  if(AHandle<Length(FForecast))and FForecast[AHandle].Valid then begin
    UpdateForecastLimits;
    FForecast[AHandle].FollowingPeer:=-1;
    Result:=Min(Result,FForecast[AHandle].SpeedLimit);
  end;
  if FRiders[AHandle].RecoveryActive then begin
    if not FRiders[AHandle].RecoveryLeader and
      (FRiders[AHandle].RecoveryFollow or
       (FCrossingClock-FRiders[AHandle].RecoverySince<1.5))then Exit(0);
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
    if TangentClearOnPath(AHandle,J) then Continue;
    LeaderSpeed:=Max(0,FRiders[J].Speed*TVector3.DotProduct(
      FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir));
    { A bicycle on the outgoing leg can lie directly on the tangent of the
      incoming leg. Separate lines on the same bend need no following brake. }
    if PassingRiderLines(AHandle,J,TargetOffset(AHandle),Separated) and Separated and
       (Abs(FRiders[AHandle].ActualOffset-FRiders[J].ActualOffset)>=SideGap+0.15) and
       (ContactTimeLeft(AHandle,J)<0) then Continue;
    FollowingGap:=LongGap+0.1;
    if FRiders[AHandle].Kind=tpkVehicle then
      FollowingGap:=LongGap+1+FRiders[AHandle].Speed*0.9;
    LeadLimit:=Sqrt(Sqr(LeaderSpeed)+4*Max(0,Gap-FollowingGap));
    { A validated adjacent lane may bypass ordinary following, never the
      crossing reservation already accumulated in Result. }
    if AllowMotorCrawl and(FRiders[AHandle].Kind=tpkVehicle)then LeadLimit:=Max(LeadLimit,1.0);
    if FRiders[AHandle].BypassActive then begin
      { The kinematic controller turns toward the checked segment before
        moving. Requiring a second, steeper lane-change angle below can
        hold it forever. Keep ordinary braking for all other obstacles. }
      if (J=FRiders[AHandle].BypassBlocker) and (FRiders[J].Speed<0.5) then
        LeadLimit:=Max(LeadLimit,2.0);
      if (LeadLimit<Result) and (AHandle<Length(FForecast)) then FForecast[AHandle].FollowingPeer:=J;
      Result:=Min(Result,LeadLimit);
      Continue;
    end;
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
    if (LeadLimit<Result) and (AHandle<Length(FForecast)) then FForecast[AHandle].FollowingPeer:=J;
    Result:=Min(Result,LeadLimit);
  end;
end;

function TLaneManager.TrafficLookAhead(AHandle:TLaneRiderHandle):Single;
var
  J: Integer;
  Delta, Right, PairDir: TVector3;
  Gap, Across, Closing, NearM, LongGap, TightHorizon: Single;
  SideHeading, EdgeRoom, SideLimit, Contact: Single;
  Adjusting, Oncoming, NearEdge: Boolean;
begin
  Result := 0;
  if (AHandle < 0) or (AHandle >= FCount) then Exit;
  if FRiders[AHandle].Pedestrian then Exit(Max(0.8, FRiders[AHandle].Speed*0.45));
  if not FRiders[AHandle].PoseValid then Exit;
  Right := Vector3(-FRiders[AHandle].ForwardDir.Z, 0, FRiders[AHandle].ForwardDir.X);
  SideHeading := TVector3.DotProduct(FRiders[AHandle].CollisionDir, Right);
  EdgeRoom := FRiders[AHandle].RoadWidth*0.5 - FRiders[AHandle].HalfWidth -
    Abs(FRiders[AHandle].ActualOffset);
  NearEdge := (SideHeading*Sign(FRiders[AHandle].ActualOffset) > 0.055) and
    (EdgeRoom < 0.6 + Abs(SideHeading)*Max(1.0,FRiders[AHandle].Speed));
  Adjusting := (Abs(TargetOffset(AHandle)-FRiders[AHandle].ActualOffset) >= 0.005) or
    (Abs(SideHeading) >= 0.03);
  if not Adjusting and (FRiders[AHandle].PassingTime <= 0) then Exit;
  for J := 0 to FCount-1 do
  begin
    if (J = AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    Oncoming := (FRiders[AHandle].PassingTime > 0) and
      (TVector3.DotProduct(FRiders[AHandle].ForwardDir, FRiders[J].ForwardDir) < -0.65);
    if not Oncoming and ((FRiders[J].Speed > 0.5) or not Adjusting) then Continue;
    Delta := FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if (Delta.LengthSqr > Sqr(25)) or HeightSeparated(AHandle,J,Delta.Y) then Continue;
    PairDir := FRiders[AHandle].ForwardDir;
    Closing := FRiders[AHandle].Speed;
    if Oncoming then
    begin
      PairDir := (PairDir-FRiders[J].ForwardDir).Normalize;
      Closing := Closing + FRiders[J].Speed;
    end;
    Gap := TVector3.DotProduct(Delta, PairDir);
    Across := Abs(Delta.Z*PairDir.X - Delta.X*PairDir.Z);
    LongGap := PairLongClearance(AHandle,J);
    NearM := LongGap + EnsureRange(Closing*0.85, 1.6, 15.0);
    SideLimit := PairSideClearance(AHandle,J) + 0.65;
    { Finish straightening after passing a stopped wheel at the road edge.
      Releasing the tight steering while still pointing off the pavement
      consumes the last lateral clearance during the turn back. }
    if NearEdge and not Oncoming then SideLimit := SideLimit + 1.2;
    if (Gap <= -LongGap) or (Gap >= NearM) or (Across >= SideLimit) then Continue;
    Contact := ContactTimeLeft(AHandle,J);
    { A sharp steering target for a pedestrian we already clear can turn
      the bicycle into a rider alongside it. Keep the ordinary horizon
      unless actually heading off the road or into an occupied footprint. }
    if not NearEdge and not Oncoming and (Contact<0) and
       TangentClearOnPath(AHandle,J) then Continue;
    { A predicted safe pass needs no sharp correction. At a stopped nose,
      the newly planned departure can already predict clearance while the
      actual bicycle still has to turn to execute it. }
    if (Contact < 0) or (Contact > 1.1) then
      if not ((FRiders[J].Speed <= 0.5) and (NearEdge or
        ((Gap < LongGap+1.6) and (Across < PairSideClearance(AHandle,J)+0.35)))) then Continue;
    TightHorizon := Max(0.7, FRiders[AHandle].Speed*0.65);
    if not Oncoming then TightHorizon := Min(TightHorizon, Max(0.55,(Gap-LongGap)*0.5));
    if (Result = 0) or (TightHorizon < Result) then Result := TightHorizon;
  end;
end;

procedure TLaneManager.PlanOncoming(const Dt:Single);
var I,J:Integer;Delta,Right,PairForward:TVector3;Along,Across,Horizon,Width,Target,Contact,BlendRate:Single;
  function GuidedLeg(A:Integer):Boolean;
  begin
    with FRiders[A] do
      Result:=(Kind=tpkRider) and (Intent.SignedLegStation<>0) and
        not (ExternalLine or FreeMotion or ManualSteering or BypassActive or PassageExclusive);
  end;
  function ReturnApproach(A,B:Integer;out Gap:Single):Boolean;
  var SA,SB:Single;
  begin
    Result:=False;
    if not GuidedLeg(A) or not GuidedLeg(B) or (FRiders[A].Intent.RouteKey=0) or
       (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) then Exit;
    SA:=FRiders[A].Intent.SignedLegStation; SB:=FRiders[B].Intent.SignedLegStation;
    if (SA>0)=(SB>0) then Exit;
    Gap:=-SA-SB;
    Result:=(Gap>0) and (Gap<=EnsureRange(4*(FRiders[A].Speed+FRiders[B].Speed)+3,12,60)) and
      (Delta.LengthSqr<=Sqr(Gap+4)) and (Abs(Delta.Y)<=1.0+0.27*Gap);
  end;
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
    FRiders[A].PassingOffset:=Candidate;FRiders[A].PassingTime:=1.2;FRiders[A].PassingPeer:=B;
    FRiders[A].PassingBlendRate:=Max(FRiders[A].PassingBlendRate,BlendRate);
  end;
  procedure CommitPass(A,B:Integer;Gap,ContactTime:Single);
  var Deadline:Single;
  begin
    Deadline:=Max(0.0,Gap-PairLongClearance(A,B))/Max(0.5,FRiders[A].Speed+FRiders[B].Speed);
    if ContactTime>=0 then Deadline:=Min(Deadline,ContactTime);
    BlendRate:=EnsureRange(6.0/Max(Deadline,0.5),0.85,3.0);
    ChooseSide(A,B); ChooseSide(B,A);
  end;
begin
  for I:=0 to FCount-1 do begin
    FRiders[I].PassingTime:=Max(0,FRiders[I].PassingTime-Max(0,Dt));
    FRiders[I].PassingBlendRate:=0.85;
  end;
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
      { On a steep road the current height difference can look like two
        decks. Only use a proven common return leg to request the right
        side early. Height and collision checks still govern braking. }
      if ReturnApproach(I,J,Along) then begin
        CommitPass(I,J,Along,-1);
        Continue;
      end;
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
      Contact:=ContactTimeLeft(I,J);
      if (Contact<0) and
         not ((FRiders[I].PassingTime>0) and (FRiders[I].PassingPeer=J)) and
         not ((FRiders[J].PassingTime>0) and (FRiders[J].PassingPeer=I)) then
      begin
        { A queued bicycle immediately behind its passing leader occupies
          the same corridor, even if the lead pair is currently stopped.
          Carry their convention through that short, aligned queue. }
        Horizon:=PairLongClearance(I,J)+1.6;
        if ((FRiders[I].PassingTime>0) or (FRiders[J].PassingTime>0)) and
           not FRiders[I].FreeMotion and not FRiders[J].FreeMotion then Horizon:=Max(Horizon,8.0);
        if (Delta.LengthSqr>Sqr(Horizon)) or (Across>=PairSideClearance(I,J)) then Continue;
        if TangentClearOnPath(I,J) then Continue;
      end;
      { A successful plan clears the predicted contact before the bikes
        have actually reached their respective sides. Keep the deadline
        for completing the agreed pass while they are still approaching. }
      CommitPass(I,J,Along,Contact);
    end;
  for I:=0 to FCount-1 do if(FRiders[I].PassingTime>0)and not FRiders[I].ExternalLine and
    not FRiders[I].FreeMotion and not FRiders[I].Pedestrian then begin
    { Do not pull a rider already farther right across its waiting neighbour
      merely to form the minimum passing line. }
    Target:=FRiders[I].PassingOffset;
    FRiders[I].Lane:=LaneForOffset(Target,FRiders[I].RoadWidth);
    ReserveRiderLine(I);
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
var I:Integer;Alpha,Smoothed,Remaining,Preferred:Single;
  procedure KeepClearSteeringTarget(A:Integer);
  var B:Integer;Current,Next,Actual:Single;Clear:Boolean;
  begin
    if (FRiders[A].Intent.RouteKey=0) or not FRiders[A].Active or FRiders[A].ManualSteering or
       FRiders[A].FreeMotion or FRiders[A].BypassActive or (FRiders[A].PassingTime>0) then Exit;
    Current:=OffsetForWidth(FRiders[A].SmoothLane,FRiders[A].RoadWidth);
    Next:=TargetOffset(A);Actual:=FRiders[A].ActualOffset;
    if (Abs(Current-Next)<0.05) or
       ((Current>=Min(Actual,Next)-0.01) and (Current<=Max(Actual,Next)+0.01)) then Exit;
    for B:=0 to FCount-1 do if (A<>B) and FRiders[B].Active and FRiders[B].PoseValid and
      PassingRiderLines(A,B,Current,Clear) and not Clear then begin
      if PassingRiderLines(A,B,Next,Clear) and Clear then begin
        { Cancel the remainder of the old, rejected steering command. The
          bicycle starts the accepted turn at its actual road position,
          with normal yaw, lateral acceleration and collision limits. }
        FRiders[A].SmoothLane:=LaneForOffset(FRiders[A].ActualOffset,FRiders[A].RoadWidth);
        Exit;
      end;
    end;
  end;
  procedure SelectLane(I:Integer);
  var L,Best:Integer;Approach,Cost,BestCost,Preferred:Single;
  begin
    if not FRiders[I].Active then Exit;
    FRiders[I].PassBeside:=False;
    if FRiders[I].PassageKey<>0 then FRiders[I].PassageAge:=FRiders[I].PassageAge+Max(0,DeltaTime);
    if FRiders[I].JunctionKey<>0 then FRiders[I].JunctionAge:=FRiders[I].JunctionAge+Max(0,DeltaTime);
    if FRiders[I].ExternalLine or FRiders[I].FreeMotion then Exit;
    if FRiders[I].BypassActive then Exit;
    if FRiders[I].Pedestrian then begin
      FRiders[I].Lane:=FLaneCount-1;Exit;
    end;
    FRiders[I].Lane:=EnsureRange(FRiders[I].Lane,0,FLaneCount-1);
    if FRiders[I].PassingTime>0 then Exit;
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
      Exit;
    end;
    if PassBesideStop(I) then begin
      FRiders[I].PassBeside:=True;
      FRiders[I].Lane:=LaneForOffset(FRiders[I].ActualOffset,FRiders[I].RoadWidth);
      FRiders[I].SmoothLane:=FRiders[I].Lane;
      Exit;
    end;
    if YieldToMotor(I)then Exit;
    if FRiders[I].CompanyLine then begin
      Preferred:=LaneForOffset(FRiders[I].CompanyOffset,FRiders[I].RoadWidth);
      { 2.8 m between centres is longer than a bicycle. Collision sweeps,
        heading constraints and TrafficLimit still arbitrate every step. }
      if LaneClear(I,Preferred,12+FRiders[I].Speed)then begin
        FRiders[I].Lane:=Preferred;Exit;
      end;
      { A blocked request to join a companion is also a reason to stay on
        our present line. Trying the default lane here can send us across
        the same rider again before the overtake is complete. }
      if LaneClear(I,FRiders[I].Lane,12+FRiders[I].Speed) then Exit;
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
begin
  FCrossingClock:=FCrossingClock+Max(0,DeltaTime);
  ResolveStoppedTraffic;
  UpdateForecast;
  PlanOncoming(DeltaTime);
  for I:=0 to FCount-1 do begin
    SelectLane(I);
    ReserveRiderLine(I);
  end;
  Alpha:=1-Exp(-3*Max(DeltaTime,0));
  for I:=0 to FCount-1 do begin
    KeepClearSteeringTarget(I);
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
    if FRiders[I].PassingTime>0 then
      FRiders[I].SmoothLane:=FRiders[I].SmoothLane+(FRiders[I].Lane-FRiders[I].SmoothLane)*
        (1-Exp(-FRiders[I].PassingBlendRate*Max(DeltaTime,0)))
    else if FRiders[I].YieldBlend and not FRiders[I].ManualSteering then begin
      Smoothed:=OffsetForWidth(FRiders[I].SmoothLane,FRiders[I].RoadWidth);
      Remaining:=OffsetForWidth(FRiders[I].Lane,FRiders[I].RoadWidth)-Smoothed;
      Smoothed:=Smoothed+EnsureRange(Remaining*(1-Exp(-Max(DeltaTime,0))),
        -0.75*Max(DeltaTime,0),0.75*Max(DeltaTime,0));
      FRiders[I].SmoothLane:=LaneForOffset(Smoothed,FRiders[I].RoadWidth);
      Preferred:=FDefaultLane;
      if FRiders[I].CompanyLine then Preferred:=LaneForOffset(FRiders[I].CompanyOffset,FRiders[I].RoadWidth);
      if(FCrossingClock>=FRiders[I].YieldUntil)and(Abs(Remaining)<0.02)and
        (Abs(Smoothed-OffsetForWidth(Preferred,FRiders[I].RoadWidth))<0.02)then FRiders[I].YieldBlend:=False;
    end else if FRiders[I].CompanyLine and not FRiders[I].ManualSteering then
      FRiders[I].SmoothLane:=FRiders[I].SmoothLane+
        (FRiders[I].Lane-FRiders[I].SmoothLane)*(1-Exp(-Max(DeltaTime,0)))
    else FRiders[I].SmoothLane:=FRiders[I].SmoothLane+(FRiders[I].Lane-FRiders[I].SmoothLane)*Alpha;
    FRiders[I].PrevLoopPos:=FRiders[I].LoopPos;
  end;
  FLastDT:=DeltaTime;
  if not DeferCrossings then PlanCrossings;
end;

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
var J:Integer;C:PTrafficCrossing;Entry,StopRoom,Brake:Single;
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
  Entry:=FRiders[AHandle].CrossingEntry;
  if (FRiders[AHandle].Kind=tpkRider) and (FRiders[Blocker].Kind=tpkRider) and
     (Entry-FRiders[AHandle].YieldEntry<=1.5) then
    Entry:=Min(Entry,FRiders[AHandle].YieldEntry);
  Entry:=Entry-(FRiders[AHandle].TrafficProgress-FRiders[AHandle].CrossingProgress);
  StopRoom:=Max(0,Entry-0.6);
  Result:=Min(MaxSpeed,Sqrt(4*StopRoom));
  { A linear final approach avoids repeated starts as the crossing
    point shifts. No hold remains when the crossing is free. }
  if (FRiders[AHandle].Kind=tpkRider) and (FRiders[AHandle].Intent.RouteKey<>0) and
     not (FRiders[AHandle].FreeMotion or FRiders[AHandle].ManualSteering or
          FRiders[AHandle].BypassActive) then begin
    Brake:=FRiders[AHandle].Speed-3*Max(0.001,FLastDT);
    Result:=Min(Result,Max(StopRoom/0.8,Brake));
    { A moving junction can take up the extra approach buffer
      in a single tick. Limit that deceleration only while we can
      still stop short of the entire reserved strip. }
    if (Brake>Result) and (Entry>0.15) and not FRiders[AHandle].Intent.SignalControlled then
      Result:=Min(Brake,Sqrt(4*(Entry-0.15)));
    if Result<0.1 then Result:=0;
  end;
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

{ A stationary car aligned with a wide road normally leaves space for a
  lane change. Keep the low-speed escape planner for actual blockages. }
function RollingPastStoppedCar(const Rider,Car:TLaneRider):Boolean; inline;
begin
  Result:=(Rider.Kind=tpkRider) and (Car.Kind=tpkVehicle) and (Car.Speed<0.5) and
    (Rider.Speed>1) and (Rider.RoadWidth>=7) and
    not (Rider.ExternalLine or Rider.ManualSteering or Rider.FreeMotion or Rider.BypassActive) and
    (TVector3.DotProduct(Rider.ForwardDir,Car.ForwardDir)>0.90);
end;

function TLaneManager.LaneClear(AHandle: Integer; ALane, Clearance: Single): Boolean;
var J: Integer; Target,OtherTarget,Gap,Across,FutureAcross,CurrentAcross,LowSide,HighSide,LongGap,SideGap: Single;
    Right,OtherRight,Delta,Future: TVector3;
    Cooperative,Separated:Boolean;
    Closing,ShiftTime,PassingSide:Single;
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
    if FollowsIntoTurn(J,AHandle) and
       (Abs(Target-TargetOffset(AHandle))<0.01) then Continue;
    if PassingRiderLines(AHandle,J,Target,Separated) then begin
      if not Separated then Exit(False);
      Continue; { ForecastLaneClear below still checks the moving footprints. }
    end;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    if Abs(Gap)>=Clearance then Continue;
    { A same-direction follower behind the full bicycle clearance already
      yields through TrafficLimit/swept contact. At equal or lower speed it
      must not reserve every exit lane in front of its leader. }
    if (Gap< -LongGap) and KeepingLeadLine(AHandle,J,Target) then Continue;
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
    if (Gap> -LongGap) and RollingPastStoppedCar(FRiders[AHandle],FRiders[J]) then begin
      { Allow a margin for the heading during the pass. Once the planned
        line clears one side, a new preview must not switch to the far side
        through the car. Other traffic and the swept tests can still stop us. }
      if Abs(Across-Target)<SideGap+0.65 then Exit(False);
      PassingSide:=TargetOffset(AHandle)-Across;
      if (Abs(PassingSide)>SideGap+0.3) and (PassingSide*(Target-Across)<0) then Exit(False);
    end;
    { An overtaking car may be behind longitudinally but already
      committed to a free strip. A target *past* that strip looks
      clear at both endpoints. Reserve the time needed to cross it
      before the cyclist can start steering into a closing bumper. }
    if (FRiders[AHandle].Kind=tpkRider) and (FRiders[J].Kind=tpkVehicle) and
       (Gap<0) and (Abs(Across-CurrentAcross)>=SideGap) and
       ((Target-Across)*(CurrentAcross-Across)<0) and
       (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)>0.9) then begin
      Closing:=FRiders[J].Speed-FRiders[AHandle].Speed;
      if -Gap<LongGap+Max(0,Closing)*RiderLaneChangeSeconds(Target-CurrentAcross) then Exit(False);
    end;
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
  if (I<Length(FForecast)) and (FRiders[I].Speed<0.15) and
     (FollowsIntoTurn(I,FForecast[I].Abreast) or
      ((FRiders[I].Kind=tpkRider) and FRiders[I].CrossingSeen and
       not FRiders[I].CrossingGranted and not FRiders[I].ManualSteering and
       not FRiders[I].FreeMotion and not FRiders[I].BypassActive)) then Exit(PreviousDir);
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
    PeerWins,Exclusive,Separated,SameLine,ThroughTurn:Boolean;SideRequest,LongGap,SideGap,FollowingGap:Single;
    Crossing:PTrafficCrossing;
  { Match a slower car during the merge, before the two footprints
    overlap laterally. Require a timed conflict and a shift into
    that car's strip. Leave the actual gap intact for steering. }
  function MergingBehindMotor(A,B:Integer):Boolean;
  var Shift:Single;
  begin
    Result:=False;
    if not FRiders[B].ExternalLine or (FRiders[A].Kind<>tpkRider) or
       (FRiders[A].Intent.RouteKey=0) or FRiders[A].ManualSteering or
       FRiders[A].FreeMotion or FRiders[A].BypassActive or
       (FRiders[A].Speed<=FRiders[B].Speed) or
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)<0.92) or
       (ContactTimeLeft(A,B)<0) then Exit;
    Shift:=TargetOffset(A)-FRiders[A].ActualOffset;
    Result:=(Shift*TVector3.DotProduct(Delta,Right)>0) and
      (Across-Abs(Shift)<SideGap);
  end;
  function FollowingThroughTurn(A,B:Integer):Boolean;
  begin
    Result:=(FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkRider) and
      (FRiders[A].Intent.RouteKey<>0) and
      (FRiders[A].Intent.RouteKey=FRiders[B].Intent.RouteKey) and
      (FRiders[A].Intent.TurnSide<>0) and (FRiders[A].Intent.TurnDistance<12) and
      (FRiders[B].Intent.RouteStation>FRiders[A].Intent.RouteStation) and
      (FRiders[B].Intent.RouteStation-FRiders[A].Intent.RouteStation<16) and
      not (FRiders[A].ManualSteering or FRiders[B].ManualSteering or
           FRiders[A].BypassActive or FRiders[B].BypassActive) and
      (FRiders[B].Speed>0.5) and
      (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)>0) and
      (ContactTimeLeft(A,B)<0);
  end;
  function OpposingAxis(A,B:Integer;out Axis:TVector3):Boolean;
  const Opposed=-0.65;
  begin
    { At the apex the route still reports the incoming tangent until
      the wheel projects onto the exit. For guided riders meeting on
      that exit, measure across their actual opposing headings if the
      timed sweep confirms they will clear one another. }
    if (FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkRider) and
       (FRiders[A].Intent.TurnSide<>0) and (Abs(FRiders[A].Intent.TurnDistance)<6) and
       (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) and
       (FRiders[A].Intent.RouteKey<>0) and (FRiders[B].Intent.RouteKey<>0) and
       (Min(FRiders[A].Speed,FRiders[B].Speed)>0.5) and
       not (FRiders[A].ManualSteering or FRiders[B].ManualSteering) and
       (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)<Opposed) and
       (Max(A,B)<Length(FForecast)) and FForecast[A].Valid and FForecast[B].Valid and
       (ContactTimeLeft(A,B)<0) then
      Axis:=FRiders[A].CollisionDir-FRiders[B].CollisionDir
    else if TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)<Opposed then
      Axis:=FRiders[A].ForwardDir-FRiders[B].ForwardDir
    else Exit(False);
    Axis:=Axis.Normalize;
    Result:=True;
  end;
begin
  Result:=JunctionLimit(AHandle);
  if (AHandle<0) or (AHandle>=FCount) or not FRiders[AHandle].PoseValid then Exit;
  if(AHandle<Length(FForecast))and FForecast[AHandle].Valid then begin
    UpdateForecastLimits;
    FForecast[AHandle].FollowingPeer:=-1;
    Result:=Min(Result,FForecast[AHandle].SpeedLimit);
    J:=FForecast[AHandle].WalkingPeer;
    if (J>=0) and (J<FCount) and FRiders[J].Active and FRiders[J].PoseValid and
       (FRiders[J].Kind=tpkPedestrian) and (FForecast[AHandle].WalkingLimit<Result) then begin
      Result:=FForecast[AHandle].WalkingLimit;
      FForecast[AHandle].FollowingPeer:=J
    end;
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
    { When a neighbour is backing to open our line, do not rotate into
      the small gap created by its first few centimetres of movement. }
    if GivingRoomTo(J,AHandle) and (FRiders[J].BypassProgress<0.7) then Exit(0);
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
    { An announced turn may intersect the path of a vehicle on our own
      approach. Its rear bumper is upstream of the junction stop line.
      Retain ordinary following until the two approaches diverge. }
    if (Crossing<>nil) and Crossing^.Active and
       (TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[J].ForwardDir)<0.82) then Continue;
    if FollowsIntoTurn(AHandle,J) then begin
      { Meter the follower into the curve. Use the leader's speed along
        the route even when its instantaneous heading has turned 90 deg. }
      Gap:=RiderTurnGap(AHandle,J);
      if (Gap>0) or (FForecast[AHandle].Abreast=J) then begin
        FollowingGap:=PairLongClearance(AHandle,J)+0.45+FRiders[AHandle].Speed*0.35;
        LeadLimit:=Max(0,FRiders[J].Speed+(Gap-FollowingGap)*0.7);
        LeadLimit:=Min(LeadLimit,Sqrt(Sqr(FRiders[J].Speed)+4*Max(0,Gap-2.6)));
        LeadLimit:=Max(LeadLimit,FRiders[AHandle].Speed-2.8*Max(0.001,FLastDT));
        if (LeadLimit<Result) and (AHandle<Length(FForecast)) then FForecast[AHandle].FollowingPeer:=J;
        Result:=Min(Result,LeadLimit);
        Continue;
      end;
    end;
    Delta:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if (HeightSeparated(AHandle,J,Delta.Y)) or (Delta.Length>Max(40,FRiders[AHandle].Speed*4+15)) then Continue;
    Gap:=TVector3.DotProduct(Delta,FRiders[AHandle].ForwardDir);
    Across:=Abs(TVector3.DotProduct(Delta,Right));
    if OpposingAxis(AHandle,J,PairForward) then begin
      PairRight:=Vector3(-PairForward.Z,0,PairForward.X);
      Gap:=TVector3.DotProduct(Delta,PairForward);
      Across:=Abs(TVector3.DotProduct(Delta,PairRight));
    end;
    LongGap:=PairLongClearance(AHandle,J);SideGap:=PairSideClearance(AHandle,J);
    if Gap<=0 then Continue;
    { A pedestrian stepping back from the shoulder already reserves
      the target strip if the motor would catch up during the move.
      Waiting for lateral overlap leaves no stopping distance. }
    if (FRiders[AHandle].Kind=tpkVehicle) and (FRiders[J].Kind=tpkPedestrian) and
       (Across>=SideGap) and (FRiders[J].Speed>0.15) and
       (TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[J].ForwardDir)>0.92) and
       (FRiders[J].FootOffset<FRiders[J].ActualOffset) and
       (TVector3.DotProduct(Delta,Right)>0) then
      Across:=Max(0,Across+FRiders[J].FootOffset-FRiders[J].ActualOffset);
    if (Across>=SideGap+0.9) and not FRiders[J].ExternalLine then Continue;
    SameLine:=(FRiders[AHandle].Kind=tpkRider) and (FRiders[J].Kind=tpkRider) and
       { Making room for an oncoming car does not remove the
        headway to a bicycle following the same road. Only the
        negotiated pair itself can be passing one another. }
      ((FRiders[AHandle].PassingTime<=0) or (FRiders[AHandle].PassingPeer<>J)) and
      ((FRiders[J].PassingTime<=0) or (FRiders[J].PassingPeer<>AHandle)) and
       (FRiders[AHandle].Intent.RouteKey<>0) and FRiders[J].Intent.Ready and
       (FRiders[AHandle].Intent.RouteKey=FRiders[J].Intent.RouteKey) and
       (TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[J].ForwardDir)>0.92) and
       (TVector3.DotProduct(FRiders[AHandle].CollisionDir,FRiders[J].CollisionDir)>0.85);
    { A rider returning to the queue will take up lateral space
      before the next speed decision. Open the longitudinal gap
      while the two strips are still physically separate. }
    if (Across>=SideGap) and not MergingBehindMotor(AHandle,J) and (not SameLine or
       (Abs(FRiders[AHandle].Intent.PlannedOffset-FRiders[J].Intent.PlannedOffset)>=SideGap) or
       (Min(FRiders[AHandle].Speed,FRiders[J].Speed)<0.5) or
       not (FRiders[AHandle].CrossingSeen or FRiders[J].CrossingSeen)) then Continue;
    if TangentClearOnPath(AHandle,J) then Continue;
    { Other riders may be following a different wheel in the group.
      Project speed along the actual bend when their old road tangent
      ceases to describe the direction of travel. }
    ThroughTurn:=FollowingThroughTurn(AHandle,J);
    if ThroughTurn then
      LeaderSpeed:=FRiders[J].Speed*Sqrt(0.5*(1+TVector3.DotProduct(
        FRiders[AHandle].CollisionDir,FRiders[J].CollisionDir)))
    else LeaderSpeed:=Max(0,FRiders[J].Speed*TVector3.DotProduct(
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
    { A second row can enter the following corridor mid-turn. Apply
      the normal approach ramp only while 4 m/s^2 still leave the
      full space behind it, and never during a predicted conflict. }
    if ThroughTurn and (LeadLimit<FRiders[AHandle].Speed) and (Gap>FollowingGap) then
      LeadLimit:=Max(LeadLimit,Min(FRiders[AHandle].Speed-3*Max(0.001,FLastDT),
        Sqrt(Sqr(LeaderSpeed)+8*(Gap-FollowingGap))));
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
    { Matching the speed of a leading bicycle is insufficient when
      the gap is already too small. Either bicycle may be integrated
      first. Leave a step of room, including a restart from a queue. }
    if SameLine then
      LeadLimit:=Min(LeadLimit,Max(0,LeaderSpeed+
        (Gap-FollowingGap-FRiders[AHandle].Speed*Max(0.1,FLastDT))*0.9));
    if (LeadLimit<Result) and (AHandle<Length(FForecast)) then FForecast[AHandle].FollowingPeer:=J;
    Result:=Min(Result,LeadLimit);
  end;
end;

function TLaneManager.TrafficLookAhead(AHandle:TLaneRiderHandle):Single;
var
  J: Integer;
  Delta, Right, PairDir: TVector3;
  Gap, Across, Closing, NearM, LongGap, TightHorizon: Single;
  SideHeading, EdgeRoom, SideLimit, Contact, Shift, SignedSide, SideRate: Single;
  Adjusting, Oncoming, NearEdge: Boolean;
begin
  Result := 0;
  if (AHandle < 0) or (AHandle >= FCount) then Exit;
  if FRiders[AHandle].Pedestrian then Exit(Max(0.8, FRiders[AHandle].Speed*0.45));
  if not FRiders[AHandle].PoseValid then Exit;
  Right := Vector3(-FRiders[AHandle].ForwardDir.Z, 0, FRiders[AHandle].ForwardDir.X);
  SideHeading := TVector3.DotProduct(FRiders[AHandle].CollisionDir, Right);
  { A bicycle already turning is necessarily oblique to the old lane.
    A short lateral correction would target the incoming leg behind its
    front wheel. Keep following the outgoing street, with normal speed
    reservations and physical constraints throughout the corner. }
  if (AHandle<Length(FForecast)) and FForecast[AHandle].Valid and
     (FForecast[AHandle].TurnDistance<=5.0) and
     (SideHeading*FForecast[AHandle].TurnSide>0.25) and
     not FRiders[AHandle].ManualSteering and not FRiders[AHandle].FreeMotion then Exit;
  EdgeRoom := FRiders[AHandle].RoadWidth*0.5 - FRiders[AHandle].HalfWidth -
    Abs(FRiders[AHandle].ActualOffset);
  NearEdge := (SideHeading*Sign(FRiders[AHandle].ActualOffset) > 0.055) and
    (EdgeRoom < 0.6 + Abs(SideHeading)*Max(1.0,FRiders[AHandle].Speed));
  { The inside edge of the incoming road ends where the new
    road begins. Do not straighten toward that edge mid-turn.
    An actual close threat can still request immediate steering. }
  if NearEdge and (AHandle<Length(FForecast)) and FForecast[AHandle].Valid and
     (FForecast[AHandle].TurnDistance<=5.0) and
     (SideHeading*FForecast[AHandle].TurnSide>0) and
     not FRiders[AHandle].ManualSteering and not FRiders[AHandle].FreeMotion then NearEdge:=False;
  Shift:=TargetOffset(AHandle)-FRiders[AHandle].ActualOffset;
  Adjusting := (Abs(Shift) >= 0.005) or
    (Abs(SideHeading) >= 0.03);
  if not Adjusting and (FRiders[AHandle].PassingTime <= 0) then Exit;
  for J := 0 to FCount-1 do
  begin
    if (J = AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    Oncoming := (FRiders[AHandle].PassingTime > 0) and
      (TVector3.DotProduct(FRiders[AHandle].ForwardDir, FRiders[J].ForwardDir) < -0.65);
    if not Oncoming and not Adjusting then Continue;
    if not Oncoming and (FRiders[J].Speed>0.5) and
       ((FRiders[J].Kind<>tpkRider) or (Abs(Shift)<0.15) or
        (FRiders[AHandle].Speed<=FRiders[J].Speed+0.5)) then Continue;
    Delta := FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if (Delta.LengthSqr > Sqr(25)) or HeightSeparated(AHandle,J,Delta.Y) then Continue;
    PairDir := FRiders[AHandle].ForwardDir;
    if not Oncoming and (FRiders[J].Speed>0.5) then begin
      { Finish the agreed outward shift if the slower rider is being
        squeezed towards us. Waiting for the physical sweep here can
        stop both bicycles side by side despite two free lanes. }
      if TVector3.DotProduct(PairDir,FRiders[J].ForwardDir)<0.9 then Continue;
      SignedSide:=TVector3.DotProduct(Delta,Right);
      if (Shift*SignedSide>=0) or (Abs(SignedSide)>PairSideClearance(AHandle,J)+0.65) then Continue;
      Gap:=TVector3.DotProduct(Delta,PairDir);
      Closing:=FRiders[AHandle].Speed-FRiders[J].Speed;
      if (Gap<0) or (Gap>PairLongClearance(AHandle,J)+Closing) then Continue;
      SideRate:=TVector3.DotProduct(FRiders[J].CollisionDir,Right)*FRiders[J].Speed-
        SideHeading*FRiders[AHandle].Speed;
      if Sign(SignedSide)*SideRate< -0.10 then begin
        TightHorizon:=Max(2.4,FRiders[AHandle].Speed*0.45);
        if (Result=0) or (TightHorizon<Result) then Result:=TightHorizon
      end;
      Continue
    end;
    Closing := FRiders[AHandle].Speed;
    if Oncoming then
    begin
      PairDir := (PairDir-FRiders[J].ForwardDir).Normalize;
      Closing := Closing + FRiders[J].Speed;
    end;
    Gap := TVector3.DotProduct(Delta, PairDir);
    Across := Abs(Delta.Z*PairDir.X - Delta.X*PairDir.Z);
    LongGap := PairLongClearance(AHandle,J);
    { Follow the lane we already reserved beside a roadside pedestrian.
      With the normal long carrot, company-line blending followed by yaw
      smoothing can still leave the rider inside the walking line at the
      predicted passing station. Turn gently while there is room. }
    if not Oncoming and (FRiders[J].Kind=tpkPedestrian) and
       (Gap>LongGap+0.6) and (Gap<LongGap+Max(6,Closing*2.5)) and
       (Across<PairSideClearance(AHandle,J)) and
       (Shift*TVector3.DotProduct(Delta,Right)< -0.02) then begin
      TightHorizon:=EnsureRange((Gap-LongGap)*0.34,1.8,Max(3.0,Closing*0.65));
      TightHorizon:=Max(TightHorizon,Abs(Shift)*3.6);
      if (Result=0) or (TightHorizon<Result) then Result:=TightHorizon
    end;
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
    if not Oncoming and (Contact<0) then begin
      { A stopped vehicle whose nose we are already leaving cannot
        require a snap outwards. Shortening a remaining 2 m lane
        change to a half-metre target steers us past the shoulder. }
      if (Gap<0) and (Shift*SideHeading>=0) and
         (Across>=PairSideClearance(AHandle,J)) then Continue;
      if not NearEdge and TangentClearOnPath(AHandle,J) then Continue;
    end;
    { A predicted safe pass needs no sharp correction. At a stopped nose,
      the newly planned departure can already predict clearance while the
      actual bicycle still has to turn to execute it. }
    if (Contact < 0) or (Contact > 1.1) then
      if not ((FRiders[J].Speed <= 0.5) and (NearEdge or
        ((Gap < LongGap+1.6) and (Across < PairSideClearance(AHandle,J)+0.35)))) then Continue;
    TightHorizon := Max(0.7, FRiders[AHandle].Speed*0.65);
    if not Oncoming then TightHorizon := Min(TightHorizon, Max(0.55,(Gap-LongGap)*0.5));
    if not Oncoming and (Contact<0) and (Shift*SideHeading>=0) and
       RollingPastStoppedCar(FRiders[AHandle],FRiders[J]) then begin
      { A short target beside a stationary bumper can steer the whole
        bike off the road. Keep steering proportional to the lateral
        shift and resume the normal look-ahead as soon as we diverge. }
      if (Across>PairSideClearance(AHandle,J)) and
         (TVector3.DotProduct(Delta,Right)*SideHeading<0) then Continue;
      TightHorizon:=Max(TightHorizon,Abs(Shift)*2.65);
    end;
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
  { Two guided tracks can be oncoming on the departure leg long
    before the current road axes point at each other. Use the actual
    time of overlap. An ordinary transverse crossing still takes a ticket. }
  function OncomingAtTurn(A,B:Integer;out ContactTime:Single):Boolean;
  var K:Integer;
  begin
    Result:=False;
    if (FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkRider) or
       (FRiders[A].Intent.RouteKey=0) or (FRiders[B].Intent.RouteKey=0) or
       FRiders[A].ManualSteering or FRiders[B].ManualSteering or
       FRiders[A].BypassActive or FRiders[B].BypassActive or
       not FRiders[A].Intent.Ready or not FRiders[B].Intent.Ready or
       (Min(FForecast[A].TurnDistance,FForecast[B].TurnDistance)>38) then Exit;
    ContactTime:=ContactTimeLeft(A,B);
    if (ContactTime<0) or (ContactTime>4) then Exit;
    K:=Min(High(FForecast[A].Directions),Ceil((ContactTime+FCrossingClock-FForecastTime)*2)+1);
    Result:=TVector3.DotProduct(FForecast[A].Directions[K],FForecast[B].Directions[K])< -0.75;
  end;
  function NeedsPassingRoom(A,B:Integer):Boolean;
  var Lateral:Single;
  begin
    { A stopped car on the other side of a queue can start before
      we turn. The default bicycle line on a narrow road is near
      the centre. Leave room for the shoulders and a steering
      correction even when cruising envelopes just miss. }
    Result:=False;
    if (FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkVehicle) or
       FRiders[A].ManualSteering or FRiders[A].FreeMotion or FRiders[A].BypassActive or
       (FRiders[A].Intent.RouteKey=0) or (FRiders[A].RoadWidth<4.5) or
       (Delta.LengthSqr>Sqr(EnsureRange(4*(
          Max(FRiders[A].Speed,FRiders[A].Intent.DesiredSpeed)+
          Max(FRiders[B].Speed,FRiders[B].Intent.DesiredSpeed))+4,16,70))) or
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)> -0.95) then Exit;
    Lateral:=OffsetForWidth(FDefaultLane,FRiders[A].RoadWidth)+FRiders[B].ActualOffset;
    Result:=(Lateral<PairSideClearance(A,B)+0.4) and
      (Across<FRiders[A].RoadWidth*0.5+FRiders[B].HalfWidth);
  end;
  { Keep the passing line until the whole bicycle is past the
    slower vehicle. A far oncoming peer may already be asking for
    the right side. It cannot grant access through a third body. }
  function ReturningAcrossMotor(A,B:Integer;Shift:Single;const Axis:TVector3):Boolean;
  var K:Integer;Distance,Side,Room,Closing,LongGap:Single;D:TVector3;
  begin
    Result:=False;
    if (Shift<=0.01) or (FRiders[A].Intent.RouteKey=0) then Exit;
    for K:=0 to FCount-1 do begin
      if (K=A) or (K=B) or not FRiders[K].Active or not FRiders[K].PoseValid or
         not FRiders[K].ExternalLine or RecoveryPair(A,K) then Continue;
      D:=FRiders[K].WorldPosition-FRiders[A].WorldPosition;
      if HeightSeparated(A,K,D.Y) then Continue;
      Side:=TVector3.DotProduct(D,Axis);
      if Side<=0 then Continue;
      Room:=PairSideClearance(A,K);
      if (Side<Room) or (Side>Shift+Room) then Continue;
      Closing:=FRiders[A].Speed-FRiders[K].Speed;
      if (Closing<=0) or (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[K].ForwardDir)<0.85) then Continue;
      Distance:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
      LongGap:=PairLongClearance(A,K);
      if (Distance> -LongGap) and
         (Distance<LongGap+Closing*RiderLaneChangeSeconds(Shift)) then Exit(True);
    end;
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
    if (Candidate>TargetOffset(A)+0.01) and
       ReturningAcrossMotor(A,B,Candidate-FRiders[A].ActualOffset,R) then Exit;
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
      if TVector3.DotProduct(FRiders[I].ForwardDir,FRiders[J].ForwardDir)>-0.65 then begin
        if OncomingAtTurn(I,J,Contact) then CommitPass(I,J,
          (FRiders[J].WorldPosition-FRiders[I].WorldPosition).Length,Contact);
        Continue;
      end;
      if (FRiders[I].Kind=tpkRider) and (FRiders[J].Kind=tpkRider) and
         (PairCrossing(I,J)<>nil) and PairCrossing(I,J)^.Active then Continue;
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
      if (Contact<0) and not NeedsPassingRoom(I,J) and not NeedsPassingRoom(J,I) and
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
  Result:=0;
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  { A new arrival has not chosen a lane yet. Predict from its actual
    track until the first set of mutually compatible lines is ready. }
  if (FRiders[AHandle].Intent.Count<2) and (FRiders[AHandle].Kind=tpkRider) then
    Exit(FRiders[AHandle].ActualOffset);
  Result:=TargetOffset(AHandle);
end;

function TLaneManager.RiderLineChanged(AHandle:Integer):Boolean;
begin
  Result:=(AHandle>=0) and (AHandle<FCount) and
    ((FRiders[AHandle].Intent.Count<2) or
     (Abs(FRiders[AHandle].Intent.PlannedOffset-TargetOffset(AHandle))>0.001));
end;

procedure TLaneManager.ResolveCrossings;
begin
  ResolveStoppedTraffic;
  UpdateForecast;
  PlanCrossings;
end;

procedure TLaneManager.Update(const DeltaTime: Single;DeferCrossings:Boolean);
const CornerInset=1.55;
var I:Integer;Alpha,Smoothed,Remaining,Preferred:Single;
  { A bicycle hugging the inside edge can cut through the curb even
    with both straight legs inside the road. Reserve space to round the
    corner while there is still room to move over. Never pull across an
    ongoing overtake or a parallel line that cannot safely yield. }
  procedure ReserveCornerSpace(A:Integer);
  var Side,Margin,Line:Single;
  begin
    if not FForecast[A].Valid or (FRiders[A].Kind<>tpkRider) or
       FRiders[A].ExternalLine or FRiders[A].ManualSteering or FRiders[A].FreeMotion or
       FRiders[A].BypassActive or (FRiders[A].PassingTime>0) or
       (FRiders[A].RoadWidth<4.5) or (FForecast[A].TurnDistance<2) or
       (FForecast[A].TurnDistance>Max(38.0,FRiders[A].Speed*5+4)) then Exit;
    Side:=FForecast[A].TurnSide;
    Margin:=FRiders[A].RoadWidth*0.5-CornerInset;
    { At narrow right turns a nominal slot can put the frame across
      the centreline. If an approaching car will occupy the exit,
      keep the right-hand clearance we already have. }
    if (Side>0) and FForecast[A].OpposingFlow and (FForecast[A].Abreast<0) and
       (TargetOffset(A)<FRiders[A].HalfWidth+0.15) and
       (FRiders[A].ActualOffset>FRiders[A].HalfWidth+0.15) then begin
      Line:=Min(Margin,Min(FRiders[A].ActualOffset,2*FRiders[A].HalfWidth));
      FRiders[A].Lane:=LaneForOffset(Line,FRiders[A].RoadWidth);
      Exit;
    end;
    if TargetOffset(A)*Side<=Margin then Exit;
    Line:=LaneForOffset(Side*Margin,FRiders[A].RoadWidth);
    { If the neighbouring row only just cleared, there may be no
      distance left for a shift before steering into the corner.
      Keep the established line and let its narrower arc set speed. }
    if Side*FRiders[A].ActualOffset>=Margin then begin
      if FForecast[A].TurnDistance<2+FRiders[A].Speed*
        RiderLaneChangeSeconds(Side*FRiders[A].ActualOffset-Margin) then Exit;
      if not LaneClear(A,Line,Min(7.0,FForecast[A].TurnDistance)) then Exit;
    end;
    FRiders[A].Lane:=Line;
  end;
  procedure KeepClearSteeringTarget(A:Integer);
  var B:Integer;Current,Next,Actual:Single;Clear:Boolean;
  begin
    if not FRiders[A].Active or FRiders[A].ManualSteering or
       FRiders[A].FreeMotion or FRiders[A].BypassActive or (FRiders[A].PassingTime>0) then Exit;
    Current:=OffsetForWidth(FRiders[A].SmoothLane,FRiders[A].RoadWidth);
    Next:=TargetOffset(A);Actual:=FRiders[A].ActualOffset;
    { A rider already on the reserved company line must not steer
      back to a stale smoothing target alongside another rider. }
    if FRiders[A].CompanyLine and (Abs(Actual-Next)<0.02) and
       (Abs(Current-Next)>0.1) then begin
      FRiders[A].SmoothLane:=FRiders[A].Lane;
      Exit
    end;
    if FRiders[A].Intent.RouteKey=0 then Exit;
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
  { Keep an independent approach stable while resolving priority.
    A lateral dodge changes the intersection and may itself move the
    bike into the opposing stream just as it receives a grant. }
  function CrossingApproach(A:Integer):Boolean;
  var B:Integer;C:PTrafficCrossing;D:TVector3;Gap,Alignment,QueueRange:Single;
  begin
    Result:=False;
    if (FRiders[A].Intent.RouteKey=0) or not FRiders[A].Intent.Ready then Exit;
    { Keep yielding on the agreed line while the crossing rider turns
      in front of us. Its heading may already match ours mid-merge. }
    if FRiders[A].CrossingSeen and FRiders[A].CrossingReady and
       not FRiders[A].CrossingGranted and
       (FRiders[A].CrossingEntry<Max(10.0,FRiders[A].Speed*3+3)) then
      FRiders[A].KeepLineUntil:=FCrossingClock+0.4;
    { When the last crossing body clears, retain the approach line
      through two prediction updates. Allow acceleration immediately.
      The departing queue has not yet opened room for overtaking. }
    if FCrossingClock<FRiders[A].KeepLineUntil then Exit(True);
    for B:=0 to FCount-1 do begin
      if (A=B) or not FRiders[B].Active or not FRiders[B].PoseValid or
         not FRiders[B].Intent.Ready or (FRiders[B].Intent.Count<2) or
         (FRiders[B].Kind=tpkPedestrian) or FRiders[B].FreeMotion then Continue;
      Alignment:=TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir);
      if (FRiders[B].Kind=tpkRider) and (Alignment>0.9) then begin
        QueueRange:=0;
        if FRiders[B].Intent.RouteKey=FRiders[A].Intent.RouteKey then begin
          { A waiting leader can revoke its follower's ticket. That
            is not an invitation to pass the queue on the inside. }
          if FRiders[B].CrossingSeen and not FRiders[B].CrossingGranted then
            QueueRange:=Max(12.0,FRiders[A].Speed*3+3);
        end else if (Alignment>0.94) and (FRiders[B].Intent.RouteKey<>0) and
                    (FRiders[B].Intent.TurnSide<>0) and (FRiders[B].Intent.TurnDistance>=0) then
          { Respect a leader turning off our approach on another route
            even before the first crossing ticket has been issued. }
          QueueRange:=Max(12.0,FRiders[A].Speed*4+4)-FRiders[B].Intent.TurnDistance;
        if QueueRange>0 then begin
          D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
          Gap:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
          if (Gap>0) and (Gap<QueueRange) and not HeightSeparated(A,B,D.Y) and
             (Abs(D.Z*FRiders[A].ForwardDir.X-D.X*FRiders[A].ForwardDir.Z)<PairSideClearance(A,B)) then Exit(True);
        end;
      end;
      if Alignment>0.80 then Continue;
      C:=PairCrossing(A,B);
      { Oncoming traffic waiting to turn left already has a stop
        line. A lateral dodge by the rider with priority moves the
        crossing behind that line and cancels its own right of way. }
      if (C<>nil) and C^.Active then Exit(True);
      if (Alignment>= -0.80) and
         (ContactTimeLeft(A,B)>=0) then Exit(True);
    end;
  end;
  { Holding both measured offsets indefinitely lets small steering errors
    accumulate while a slow overtake is in progress. Bias the steering
    targets apart within the same half of the carriageway. The accepted
    line must still pass the normal checks for a third rider or a car. }
  function AbreastLane(A,B:Integer):Single;
  var Delta:TVector3;Side,Space,Offset,Candidate:Single;
  begin
    Offset:=FRiders[A].ActualOffset;
    Result:=LaneForOffset(Offset,FRiders[A].RoadWidth);
    if (B>=FCount) or (B>=Length(FForecast)) or not FForecast[B].Valid or
       not FRiders[B].Active or not FRiders[B].PoseValid or
       (FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkRider) or
       (FRiders[A].Intent.RouteKey=0) or
       (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) or
       not FRiders[A].Intent.Ready or not FRiders[B].Intent.Ready or
       FRiders[B].FreeMotion or FRiders[B].BypassActive or FRiders[B].ManualSteering or
       (FRiders[A].PassingTime>0) or (FRiders[B].PassingTime>0) or
       (Min(FRiders[A].Speed,FRiders[B].Speed)<0.8) or
       (Min(FForecast[A].TurnDistance,FForecast[B].TurnDistance)<18) then Exit;
    Delta:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    if Abs(TVector3.DotProduct(Delta,FRiders[A].ForwardDir))>3 then Exit;
    Side:=Delta.Z*FRiders[A].ForwardDir.X-Delta.X*FRiders[A].ForwardDir.Z;
    if (Abs(Side)<0.85) or ((FRiders[B].ActualOffset-Offset)*Side<=0) then Exit;
    Space:=PairSideClearance(A,B)+0.33-Abs(Side);
    if Space<0.01 then Exit;
    Candidate:=Offset-Sign(Side)*Min(0.18,Space*0.7);
    if (Candidate<FRiders[A].HalfWidth+0.15) or
       (Candidate>FRiders[A].RoadWidth*0.5-0.8) then Exit;
    Candidate:=LaneForOffset(Candidate,FRiders[A].RoadWidth);
    if LaneClear(A,Candidate,Max(7.0,FRiders[A].Speed*1.35)) then Result:=Candidate;
  end;
  procedure SelectLane(I:Integer);
  var L,Best:Integer;Approach,Cost,BestCost,Preferred,Offset:Single;NearTurn:Boolean;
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
    if (I<Length(FForecast)) and FForecast[I].Valid and
       (FForecast[I].Abreast>=0) and not FRiders[I].ManualSteering then begin
      FRiders[I].Lane:=AbreastLane(I,FForecast[I].Abreast);
      FRiders[I].SmoothLane:=FRiders[I].Lane;
      Exit;
    end;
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
    if (I<Length(FForecast)) and FollowsIntoTurn(I,FForecast[I].TurnLeader) then Exit;
    if PassBesideStop(I) then begin
      FRiders[I].PassBeside:=True;
      FRiders[I].Lane:=LaneForOffset(FRiders[I].ActualOffset,FRiders[I].RoadWidth);
      FRiders[I].SmoothLane:=FRiders[I].Lane;
      Exit;
    end;
    if YieldToMotor(I)then Exit;
    if CrossingApproach(I) then Exit;
    { Keep the announced lane on the approach. Steering across the
      centre line changes both the conflict point and the priority. }
    if (I<Length(FForecast)) and (not FRiders[I].CompanyLine or
       ((FForecast[I].TurnDistance>=0) and
        (FForecast[I].TurnDistance<Max(10.0,2.0*FRiders[I].Speed)))) and
       (FRiders[I].Intent.RouteKey<>0) and (FRiders[I].RoadWidth>=4.5) and
       (FForecast[I].TurnDistance<Max(14.0,Max(FRiders[I].Speed,FRiders[I].Intent.DesiredSpeed)*4.0+4)) then Exit;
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
      { Changing lanes, passing and merging back takes longer than
        just reaching a new line. Don't start an opposing-lane pass
        which would still be in progress at the corner. A blocked
        approach can still request a checked low-speed detour. }
      NearTurn:=(FRiders[I].Kind=tpkRider) and (FRiders[I].RoadWidth>=4.5) and
        (FRiders[I].Intent.TurnSide<>0) and (FRiders[I].Intent.TurnDistance>=0);
      for L:=0 to FLaneCount-1 do begin
        Offset:=OffsetForWidth(L,FRiders[I].RoadWidth);
        if FForecast[I].OpposingFlow and (Offset<FRiders[I].HalfWidth+0.15) then Continue;
        { A pass along the inner shoulder may leave no way back when
          the rider in front slows and occupies our return lane. }
        if NearTurn and ((Offset<0) or
           (Offset*FRiders[I].Intent.TurnSide>FRiders[I].RoadWidth*0.5-CornerInset)) then Continue;
        if not LaneClear(I,L,Approach) then Continue;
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
    ReserveCornerSpace(I);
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
    end else if FRiders[I].CompanyLine and not FRiders[I].ManualSteering and
      (Abs(TargetOffset(I)-FRiders[I].CompanyOffset)<0.02) then
      FRiders[I].SmoothLane:=FRiders[I].SmoothLane+
        (FRiders[I].Lane-FRiders[I].SmoothLane)*(1-Exp(-Max(DeltaTime,0)))
    else FRiders[I].SmoothLane:=FRiders[I].SmoothLane+(FRiders[I].Lane-FRiders[I].SmoothLane)*Alpha;
    FRiders[I].PrevLoopPos:=FRiders[I].LoopPos;
  end;
  FLastDT:=DeltaTime;
  if not DeferCrossings then PlanCrossings;
end;

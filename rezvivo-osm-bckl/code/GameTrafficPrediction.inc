{ Shared time-domain preview. Paths remain owned by their controllers; this
  cache predicts their physical motion, including finite lane-change time.
  No GL/scene queries, allocations after capacity growth or extra physics ticks. }
procedure TLaneManager.SetFreeMotion(AHandle:Integer;Enabled:Boolean);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if FRiders[AHandle].FreeMotion<>Enabled then FForecastNext:=0;
  FRiders[AHandle].FreeMotion:=Enabled;
end;

{ The physical controller slows before a bend and accelerates out of it.
  Take the minimum of the published speed profile across the half-second
  step so a slower apex between its endpoints is included. }
function ForecastBendSpeed(const Intent:TTrafficIntent;FromS,ToS:Single;var Segment:Integer):Single;
var I:Integer;Limit:Single;
  function AtDistance(I:Integer;S:Single):Single;
  var F,LengthM:Single;
  begin
    LengthM:=Intent.Points[I].Distance-Intent.Points[I-1].Distance;
    if LengthM<=0 then Exit(Intent.Points[I].BendSpeedSquared);
    F:=EnsureRange((S-Intent.Points[I-1].Distance)/LengthM,0,1);
    Result:=Intent.Points[I-1].BendSpeedSquared+
      F*(Intent.Points[I].BendSpeedSquared-Intent.Points[I-1].BendSpeedSquared);
  end;
begin
  while (Segment<Intent.Count-1) and (Intent.Points[Segment].Distance<FromS) do Inc(Segment);
  I:=Segment;Limit:=AtDistance(I,FromS);
  while (I<Intent.Count-1) and (Intent.Points[I].Distance<ToS) do begin
    Limit:=Min(Limit,Intent.Points[I].BendSpeedSquared);Inc(I);
  end;
  Result:=Sqrt(Max(0.0,Min(Limit,AtDistance(I,ToS))));
end;

{ The centreline station can jump several metres when an inside wheel
  projects onto the outgoing road. Use the actual longitudinal separation
  along the bisector of the two bicycle headings for nearby followers.
  Keep route order for folded or opposing legs. }
function TLaneManager.RiderTurnGap(A,B:Integer):Single;
var D,Axis:TVector3;L2:Single;
begin
  Result:=FRiders[B].Intent.RouteStation-FRiders[A].Intent.RouteStation;
  if Abs(Result)>16 then Exit;
  Axis:=FRiders[A].CollisionDir+FRiders[B].CollisionDir;
  L2:=Axis.LengthSqr;
  { Before the paths diverge a rider can already be pointing across
    its neighbour. Projecting on that bisector would reverse their
    order without either one having moved. }
  if (L2<0.7) or ((L2<2.8) and
     (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.9)) then Exit;
  D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
  Result:=TVector3.DotProduct(D,Axis)/Sqrt(L2);
end;

function TLaneManager.FollowsIntoTurn(A,B:Integer):Boolean;
begin
  Result:=(A>=0) and (A<Length(FForecast)) and FForecast[A].Valid and
    (FForecast[A].TurnLeader=B) and (B>=0) and (B<FCount) and FRiders[B].Active and
    (FRiders[A].Intent.RouteKey<>0) and
    (FRiders[A].Intent.RouteKey=FRiders[B].Intent.RouteKey) and
    not FRiders[B].BypassActive and not FRiders[A].BypassActive;
end;

procedure TLaneManager.PlanRiderApproaches;
var A,B,Inside:Integer;Gap,Best,Side,Reach,InsideGap,AbreastGap:Single;Delta:TVector3;
  { Do not wait for a predicted contact to reserve the opposing
    lane. A straight rider can start passing at the same instant a
    rider turns into it. Test their shared road over the time needed
    for the pass, including the half interval between samples. }
  function MeetsOncoming(I,J:Integer):Boolean;
  const Last=12; { six seconds }
  var K:Integer;D,Axis:TVector3;Gap,Width:Single;
  begin
    Result:=False;
    if (FRiders[I].RoadWidth<4.5) or
       (Delta.LengthSqr>Sqr(FForecast[I].Distances[Last]+FForecast[J].Distances[Last]+6)) then Exit;
    Width:=Min(FRiders[I].RoadWidth,FRiders[J].RoadWidth);
    for K:=1 to Last do begin
      Axis:=FForecast[I].Directions[K];
      if TVector3.DotProduct(Axis,FForecast[J].Directions[K])> -0.85 then Continue;
      D:=FForecast[J].Positions[K]-FForecast[I].Positions[K];
      Gap:=TVector3.DotProduct(D,Axis);
      if (Gap>PairLongClearance(I,J)+1) or
         (Gap< -(FForecast[I].Distances[K]-FForecast[I].Distances[K-1]+
                 FForecast[J].Distances[K]-FForecast[J].Distances[K-1]+1)) or
         (Abs(D.X*Axis.Z-D.Z*Axis.X)>Width) or HeightSeparated(I,J,D.Y) then Continue;
      Exit(True);
    end;
  end;
  { A bicycle near the centreline will take up the inside strip
    as it returns from a pass into a right turn. The follower's
    request for a parallel line cannot reserve that same space. }
  function NeedsReturnGap(I,J:Integer):Boolean;
  begin
    Result:=(FForecast[I].TurnSide>0) and (FForecast[J].TurnSide>0) and
      (FForecast[J].TurnDistance>=0) and
      (FRiders[J].ActualOffset<FRiders[J].HalfWidth+0.15) and
      (FRiders[I].ActualOffset>FRiders[I].HalfWidth+0.15) and
      (TVector3.DotProduct(FRiders[I].ForwardDir,FRiders[J].ForwardDir)>0.9) and
      (Gap<=PairLongClearance(I,J)+1+FRiders[I].Speed*0.35);
  end;
  { Each cyclist follows at most one wheel. In a staggered row two
    neighbours can prefer the inside line while the innermost cyclist
    sees the outer wheel ahead. Open each closed chain at its inside
    rider before any speed decisions. Do not waive physical clearance,
    ordinary following or right of way at the intersection. }
  procedure OrderTurningGroups;
  var Start,I,J,First:Integer;Inside,Best:Single;
  begin
    for Start:=0 to FCount-1 do begin
      if (FForecast[Start].TurnLeader<0) or (FForecast[Start].ApproachVisit<>0) then Continue;
      I:=Start;
      while (I>=0) and (FForecast[I].ApproachVisit=0) do begin
        FForecast[I].ApproachVisit:=Start+1;
        I:=FForecast[I].TurnLeader;
      end;
      if (I<0) or (FForecast[I].ApproachVisit<>Start+1) then Continue;
      First:=I;Best:=FRiders[I].ActualOffset*FForecast[I].TurnSide;
      J:=FForecast[I].TurnLeader;
      while J<>I do begin
        Inside:=FRiders[J].ActualOffset*FForecast[J].TurnSide;
        if (Inside>Best) or ((Inside=Best) and
           (FRiders[J].Intent.RouteStation>FRiders[First].Intent.RouteStation)) then begin
          First:=J;Best:=Inside;
        end;
        J:=FForecast[J].TurnLeader;
      end;
      FForecast[First].TurnLeader:=-1;
    end;
  end;
  function FixedObstacle(I:Integer):Boolean;
  var J:Integer;D:TVector3;Along,Across:Single;
  begin
    Result:=False;
    for J:=0 to FCount-1 do begin
      if (I=J) or not FForecast[J].Valid or (FRiders[J].Speed>0.5) or
         FRiders[J].Intent.Ready then Continue;
      D:=FRiders[J].WorldPosition-FRiders[I].WorldPosition;
      Along:=TVector3.DotProduct(D,FRiders[I].ForwardDir);
      if (Along<0) or (Along>Max(12.0,FRiders[I].Speed*3)) or
         HeightSeparated(I,J,D.Y) then Continue;
      Across:=FRiders[I].ActualOffset+D.Z*FRiders[I].ForwardDir.X-D.X*FRiders[I].ForwardDir.Z;
      if Abs(Across)<FRiders[I].RoadWidth*0.5+FRiders[J].HalfWidth then Exit(True);
    end;
  end;
begin
  for A:=0 to FCount-1 do begin
    FForecast[A].TurnLeader:=-1;FForecast[A].Abreast:=-1;FForecast[A].ApproachVisit:=0;
    FForecast[A].OpposingFlow:=False;
    if not FForecast[A].Valid or (FRiders[A].Kind<>tpkRider) or
       FRiders[A].FreeMotion or FRiders[A].ManualSteering or FRiders[A].BypassActive or
       not FRiders[A].Intent.Ready or (FRiders[A].Intent.RouteKey=0) then Continue;
    { Slowing in a queue must not shorten the planning horizon and
      reopen overtaking as the next cyclist comes up behind. }
    Reach:=Min(38.0,Max(13.0,Max(FRiders[A].Speed,FRiders[A].Intent.DesiredSpeed)*3.5+3));
    Inside:=-1;InsideGap:=1e30;AbreastGap:=1e30;
    Best:=Min(Reach,Max(10.0,FRiders[A].Speed*2+4));
    for B:=0 to FCount-1 do begin
      if (A=B) or not FForecast[B].Valid or
         not (FRiders[B].Kind in [tpkRider,tpkVehicle]) or FRiders[B].FreeMotion or
         FRiders[B].BypassActive or not FRiders[B].Intent.Ready or RecoveryPair(A,B) then Continue;
      if (FRiders[B].Kind=tpkVehicle) and (FForecast[A].OpposingFlow or
         (FForecast[A].TurnSide<=0) or (FForecast[A].TurnDistance>Reach)) then Continue;
      { Two occupied tracks cannot simultaneously converge on the
        nominal lane, even on a straight approach or before a fork.
        Reserve from measured poses, independent of registration order. }
      Delta:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
      if not FForecast[A].OpposingFlow and MeetsOncoming(A,B) then
        FForecast[A].OpposingFlow:=True;
      if FRiders[B].Kind<>tpkRider then Continue;
      if (Min(FRiders[A].RoadWidth,FRiders[B].RoadWidth)>=4.5) and
         (Delta.LengthSqr<Sqr(4.5)) and
         (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.95) and
         (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)>0.94) and
         (Abs(TVector3.DotProduct(Delta,FRiders[A].ForwardDir))<2.8) and
         not HeightSeparated(A,B,Delta.Y) then begin
        { Watch the nearest strip, independent of registration order.
          LaneClear still reserves space for the entire group. }
        Side:=Abs(Delta.X*FRiders[A].ForwardDir.Z-Delta.Z*FRiders[A].ForwardDir.X);
        if (Side>0.85) and (Side<AbreastGap) then begin
          FForecast[A].Abreast:=B;
          AbreastGap:=Side;
        end;
      end;
      if (FForecast[A].TurnDistance>Reach) or
         (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) then Continue;
      Gap:=RiderTurnGap(A,B);
      { The outside rider starts steering earlier. Its front wheel can
        already point across the straight while the chasing bicycle
        is still a full bike length behind on the same approach.
        Rank by the shared straight until they really draw level. }
      if (Abs(Gap)<1.6) and (FForecast[A].TurnSide<>0) and
         (FForecast[B].TurnSide=FForecast[A].TurnSide) and
         (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.95) and
         (Abs(TVector3.DotProduct(Delta,FRiders[A].ForwardDir))>=1.6) then
        Gap:=TVector3.DotProduct(Delta,FRiders[A].ForwardDir);
      if (Gap< -2.8) or (Gap>=Best) or
         (Delta.LengthSqr>Sqr(Gap+8)) then Continue;
      Side:=Abs(FRiders[A].ActualOffset-FRiders[B].ActualOffset);
      { The inside bicycle reaches the turn first when the front wheels
        are almost level. Preserve both approach lines while it clears.
        A strictly longitudinal test leaves both riders steering toward
        the same empty strip between them. }
      if (Abs(Gap)<2.8) and (Side>0.85) and (FForecast[A].TurnSide<>0) and
         (Min(FForecast[A].TurnDistance,FForecast[B].TurnDistance)>0) and
         (FForecast[B].TurnSide=FForecast[A].TurnSide) and
         (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.9) and
         (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)>0.9) then begin
        FForecast[A].Abreast:=B;
        if Abs(Gap)<1.6 then begin
          if (Side<InsideGap) and
             ((FRiders[B].ActualOffset-FRiders[A].ActualOffset)*FForecast[A].TurnSide>0) then begin
            Inside:=B;InsideGap:=Side;
          end;
          Continue;
        end;
      end;
      if (Gap<=0) or ((Gap<1.6) and
         (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)>0.75)) then Continue;
      if (ContactTimeLeft(A,B)<0) and
         (Max(Side,Abs(FForecast[A].ReservedOffset-FForecast[B].ReservedOffset))>=
          PairSideClearance(A,B)+0.15) and
         ((FRiders[A].CompanyLine and ((FForecast[A].TurnDistance>9) or (FRiders[B].Speed>=3))) or
          ((Side>=1.15) and (Gap>4.5))) and not NeedsReturnGap(A,B) then Continue;
      Best:=Gap;FForecast[A].TurnLeader:=B;
    end;
    { Each rider in a wide row yields to the next inside wheel,
      independent of the order in which the bikes were registered. }
    if Inside>=0 then begin
      FForecast[A].TurnLeader:=Inside;
      FForecast[A].Abreast:=Inside;
    end;
    if (FForecast[A].Abreast>=0) and (FForecast[A].TurnDistance>Reach) and
       FixedObstacle(A) then FForecast[A].Abreast:=-1;
  end;
  OrderTurningGroups;
end;

procedure TLaneManager.UpdateForecast;
var I,J,K,SpeedSegment:Integer;S,V,NextV,Desired,Acceleration,EndS,Radius:Single;
    P,D,Base,Correction:TVector3;HavePath,HaveBendSpeeds:Boolean;
begin
  if Length(FForecast)<Length(FRiders)then begin
    I:=Length(FForecast);
    SetLength(FForecast,Length(FRiders));FForecastNext:=0;
    { A preview query may precede the first crossing pass. Zero is
      a valid handle and cannot mean "no pedestrian" here. }
    for J:=I to High(FForecast) do FForecast[J].WalkingPeer:=-1;
  end;
  if FCrossingClock<FForecastNext then Exit;
  FForecastLimitsDirty:=True;
  FPreviewStep:=EnsureRange(FCrossingClock-FForecastTime,0,0.3);
  FForecastTime:=FCrossingClock;
  FForecastNext:=FCrossingClock+0.2;
  for I:=0 to FCount-1 do begin
    FForecast[I].Valid:=FRiders[I].Active and FRiders[I].PoseValid;
    if not FForecast[I].Valid then Continue;
    FForecast[I].TurnSide:=FRiders[I].Intent.TurnSide;
    if FForecast[I].TurnSide=0 then FForecast[I].TurnDistance:=1e30
    else FForecast[I].TurnDistance:=FRiders[I].Intent.TurnDistance;
    FForecast[I].Origin:=FRiders[I].WorldPosition;
    FForecast[I].BaseOffset:=FRiders[I].Intent.PlannedOffset;
    FForecast[I].ActualOffset:=FRiders[I].ActualOffset;
    FForecast[I].ReservedOffset:=FForecast[I].BaseOffset;
    FForecast[I].Speed:=FRiders[I].Speed;
    FForecast[I].BaseShiftDistance:=0;
    FForecast[I].SpeedLimit:=MaxSpeed;
    FForecast[I].LaneTestCount:=0;
    V:=FRiders[I].Speed;S:=0;D:=FRiders[I].CollisionDir;
    Desired:=FRiders[I].Intent.DesiredSpeed;
    if Desired<=0 then Desired:=Max(V,1);
    if not FRiders[I].Intent.Ready then Desired:=0;
    Acceleration:=1;if FRiders[I].Kind=tpkVehicle then Acceleration:=2;
    if FRiders[I].Kind=tpkPedestrian then Acceleration:=0.6;
    HavePath:=not FRiders[I].FreeMotion and
      TrafficIntentAt(FRiders[I].Intent,0,Base,D);
    if HavePath then begin
      if FRiders[I].Kind=tpkRider then
        FForecast[I].BaseShiftDistance:=RiderLaneChangeDistance(
          FForecast[I].BaseOffset-FForecast[I].ActualOffset,FForecast[I].Speed);
      Correction:=FRiders[I].WorldPosition-Base;
      EndS:=Max(0,FRiders[I].Intent.Points[FRiders[I].Intent.Count-1].Distance);
    end else begin Correction:=Vector3(0,0,0);EndS:=1e30 end;
    HaveBendSpeeds:=HavePath and (FRiders[I].Intent.Points[0].BendSpeedSquared>0);
    SpeedSegment:=1;
    FForecast[I].MinPosition:=FRiders[I].WorldPosition;
    FForecast[I].MaxPosition:=FRiders[I].WorldPosition;
    for K:=0 to 20 do begin
      if K>0 then begin
        NextV:=V+EnsureRange(Desired-V,-1.0,Acceleration*0.5);
        if HaveBendSpeeds then NextV:=Min(NextV,ForecastBendSpeed(FRiders[I].Intent,
          S,Min(EndS,S+(V+NextV)*0.25),SpeedSegment));
        S:=Min(EndS,S+(V+NextV)*0.25);V:=NextV;
      end;
      if HavePath and TrafficIntentAt(FRiders[I].Intent,S,P,D)then
        P:=P+Correction*Exp(-S/20)
      else begin D:=FRiders[I].CollisionDir;P:=FRiders[I].WorldPosition+D*S end;
      { At a bend the chord ending at distance zero still follows the
        incoming lane. Anchor that sweep to the actual wheel heading.
        On straight roads keep the planned passing tangent, since a
        stationary bicycle can pivot before departing. }
      if K=0 then begin
        P:=FRiders[I].WorldPosition;
        if (FRiders[I].Kind=tpkVehicle) or (FForecast[I].TurnDistance<38) then
          D:=FRiders[I].CollisionDir;
      end else if FRiders[I].Kind=tpkVehicle then begin
        D:=MotorBodyHeading(FForecast[I].Directions[K-1],
          P-FForecast[I].Positions[K-1],Max(0.5,FRiders[I].HalfLength*0.6));
      end;
      FForecast[I].Positions[K]:=P;FForecast[I].Directions[K]:=D;
      FForecast[I].Distances[K]:=S;
      FForecast[I].MinPosition.X:=Min(FForecast[I].MinPosition.X,P.X);
      FForecast[I].MinPosition.Z:=Min(FForecast[I].MinPosition.Z,P.Z);
      FForecast[I].MaxPosition.X:=Max(FForecast[I].MaxPosition.X,P.X);
      FForecast[I].MaxPosition.Z:=Max(FForecast[I].MaxPosition.Z,P.Z);
    end;
    Radius:=FRiders[I].HalfLength+FRiders[I].HalfWidth+0.2;
    FForecast[I].MinPosition:=FForecast[I].MinPosition-Vector3(Radius,0,Radius);
    FForecast[I].MaxPosition:=FForecast[I].MaxPosition+Vector3(Radius,0,Radius);
  end;
  { A zero-shift intersection is symmetric. Share one result per pair
    between advance braking, passing and steering until the next snapshot. }
  for I:=0 to FCount-1 do if FForecast[I].Valid then
  begin
    if Length(FForecast[I].ContactTimes)<I then SetLength(FForecast[I].ContactTimes,I);
    for J:=0 to I-1 do if FForecast[J].Valid then
    begin
      if (FRiders[I].Speed<=0.05) and not FRiders[I].Intent.Ready and
         (FRiders[J].Speed<=0.05) and not FRiders[J].Intent.Ready then
        FForecast[I].ContactTimes[J]:=-1
      else FForecast[I].ContactTimes[J]:=ForecastConflict(I,J,0);
    end;
  end;
  PlanRiderApproaches;
end;

procedure TLaneManager.ReserveRiderLine(A:Integer);
var B:Integer;Offset,T:Single;
begin
  if not FForecast[A].Valid or (FRiders[A].Kind<>tpkRider) or
     FRiders[A].ExternalLine or FRiders[A].FreeMotion or FRiders[A].BypassActive or
     not FRiders[A].Intent.Ready or (FRiders[A].Intent.Count<2) then Exit;
  Offset:=TargetOffset(A);
  if Abs(Offset-FForecast[A].ReservedOffset)<0.005 then Exit;
  FForecast[A].ReservedOffset:=Offset;
  { A later cyclist choosing a line must see this commitment immediately.
    Update only pairs involving the changed rider. ContactTimes are relative
    to the snapshot, whereas ForecastConflict samples from the current pose. }
  for B:=0 to FCount-1 do if (B<>A) and FForecast[B].Valid then begin
    FForecast[B].LaneTestCount:=0;
    T:=ForecastConflict(A,B,Offset-FForecast[A].BaseOffset,
      FForecast[B].ReservedOffset-FForecast[B].BaseOffset);
    if (T>=0) or (FForecast[Max(A,B)].ContactTimes[Min(A,B)]>=0) then FForecastLimitsDirty:=True;
    if T>=0 then T:=T+(FCrossingClock-FForecastTime);
    FForecast[Max(A,B)].ContactTimes[Min(A,B)]:=T;
  end;
end;

{ A faster guided follower can pass or adjust its own speed. It does
  not displace a leader already on the announced line. During an agreed
  oncoming pass this includes the first shift to the right: the follower
  must leave room for the first bicycle to start. Opening a new
  line always needs its own swept clearance in both directions. }
function TLaneManager.KeepingLeadLine(A,B:Integer;Offset:Single):Boolean;
begin
  Result:=(FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkRider) and
    (Abs(Offset-TargetOffset(A))<0.01) and
    ((Abs(Offset-FRiders[A].ActualOffset)<0.35) or
     ((FRiders[A].PassingTime>0) and (FRiders[B].PassingTime>0) and
      (FRiders[A].PassingPeer=FRiders[B].PassingPeer))) and
    (FRiders[A].Intent.RouteKey<>0) and (FRiders[A].Intent.RouteKey=FRiders[B].Intent.RouteKey) and
    not FRiders[B].ManualSteering and not FRiders[B].BypassActive and
    (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.95) and
    (TVector3.DotProduct(FRiders[A].WorldPosition-FRiders[B].WorldPosition,
      FRiders[A].ForwardDir)>PairLongClearance(A,B));
end;

function TLaneManager.PassingRiderLines(A,B:Integer;Target:Single;out Separated:Boolean):Boolean;
var Gap,Closing,Margin,PeerTarget,Side:Single;
begin
  Result:=False;Separated:=False;
  if (FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkRider) or
     (FRiders[A].Intent.RouteKey=0) or (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) or
     (A>=Length(FForecast)) or (B>=Length(FForecast)) or
     not FForecast[A].Valid or not FForecast[B].Valid or
     not FRiders[A].Intent.Ready or not FRiders[B].Intent.Ready or
     FRiders[A].FreeMotion or FRiders[B].FreeMotion or FRiders[A].ExternalLine or FRiders[B].ExternalLine or
     FRiders[A].BypassActive or FRiders[B].BypassActive or
     (FRiders[A].PassageKey<>0) or (FRiders[B].PassageKey<>0) or
     (Min(FRiders[A].Speed,FRiders[B].Speed)<0.8) then Exit;
  { Signed distance along the shared road also orders the bikes when one
    is already around the corner and their current headings differ. }
  Gap:=FRiders[B].Intent.RouteStation-FRiders[A].Intent.RouteStation;
  Closing:=Sign(Gap)*(FRiders[A].Speed-FRiders[B].Speed);
  Closing:=Max(Closing,Sign(Gap)*(FRiders[A].Intent.DesiredSpeed-FRiders[B].Intent.DesiredSpeed));
  if Abs(Gap)>FRiders[A].HalfLength+FRiders[B].HalfLength+Max(1.0,Min(18.0,Closing*5)) then Exit;
  Margin:=FRiders[A].HalfWidth+FRiders[B].HalfWidth+0.20;
  Side:=FRiders[A].ActualOffset-FRiders[B].ActualOffset;
  PeerTarget:=FForecast[B].ReservedOffset;
  if Abs(Side)<Margin then begin
    { Bodies can cut the inside of a corner. Keep the established ordering
      until they clear it, while the swept forecast checks their actual paths. }
    Side:=FForecast[A].ReservedOffset-PeerTarget;
    if Abs(Side)<Margin then Exit;
    Separated:=(Target-PeerTarget)*Sign(Side)>=Margin;
    Exit(True);
  end;
  { Require disjoint lateral ranges throughout the pass, even if one rider
    slows for the turn sooner than the other. Rejoining opens as the gap grows. }
  if Side>0 then
    Separated:=Min(FRiders[A].ActualOffset,Target)-Max(FRiders[B].ActualOffset,PeerTarget)>=Margin
  else
    Separated:=Min(FRiders[B].ActualOffset,PeerTarget)-Max(FRiders[A].ActualOffset,Target)>=Margin;
  { If both riders need to avoid the same obstacle, the outside
    rider may move farther out in parallel. Do not require the other
    bike to wait for the full width of this shift to become vacant.
    ForecastLaneClear still checks both paths at the same time. }
  if not Separated and
     (Min(FForecast[A].TurnDistance,FForecast[B].TurnDistance)>18) and
     ((Target-FRiders[A].ActualOffset)*Sign(Side)>0) and
     ((Target-PeerTarget)*Sign(Side)>=Margin) then Separated:=True;
  Result:=True;
end;

{ The verge is terrain-checked by the walking controller. Test the
  normal return line, even while the pedestrian is already outside it.
  Sweep the cached motor path so a parallel lane or a turn away
  does not trigger a move onto the shoulder. }
function TLaneManager.MotorNearPedestrian(const Edge,Dir:TVector3;Speed:Single):Boolean;
var I,K:Integer;D,E,Move,Axis:TVector3;HalfWidth,HalfLength,Along,Across,T:Single;
begin
  Result:=False;
  for I:=0 to Min(FCount,Length(FForecast))-1 do begin
    if not FForecast[I].Valid or not FRiders[I].Active or (FRiders[I].Kind<>tpkVehicle) then Continue;
    HalfWidth:=FRiders[I].HalfWidth+0.55;HalfLength:=FRiders[I].HalfLength+0.6;
    D:=FRiders[I].WorldPosition-Edge;
    if D.LengthSqr>Sqr(FForecast[I].Distances[8]+Speed*4+HalfLength+2) then Continue;
    for K:=1 to 8 do begin
      E:=FForecast[I].Positions[K]-Edge-Dir*(K*0.5*Speed);
      Move:=E-D;Axis:=FForecast[I].Directions[K];
      T:=EnsureRange(-TVector3.DotProduct(D,Move)/Max(0.001,Move.LengthSqr),0,1);
      Move:=D+Move*T;
      Along:=TVector3.DotProduct(Move,Axis);
      Across:=Move.X*Axis.Z-Move.Z*Axis.X;
      if (Abs(Along)<HalfLength) and (Abs(Across)<HalfWidth) and (Abs(Move.Y)<1.4) then Exit(True);
      D:=E;
    end
  end
end;
procedure TLaneManager.UpdateForecastLimits;
const PreviewDeceleration=2.0; ReactionTime=1.5;
var I,J,Last:Integer;T,Alignment,PreviewLimit,FreeDistance,SafeClosing:Single;D,Correction:TVector3;
  function OtherWillYield(A,B:Integer):Boolean;
  var C:PTrafficCrossing;StopRoom:Single;
  begin
    { Unconstrained cruising through a stop line is not the plan of
      the yielding rider. Without the grant the two preview brakes
      can slow even the winner to a crawl at a four-way crossing. }
    Result:=False;
    if (FRiders[A].Kind<>tpkRider) or not FRiders[A].CrossingGranted or
       FRiders[B].CrossingGranted or not (FRiders[B].Kind in [tpkRider,tpkVehicle]) then Exit;
    C:=PairCrossing(A,B);
    if (C=nil) or not C^.Active or C^.Concurrent or (C^.Winner<>A) then Exit;
    if A<B then StopRoom:=C^.BodyEntryB else StopRoom:=C^.BodyEntryA;
    StopRoom:=StopRoom-(FRiders[B].TrafficProgress-FRiders[B].CrossingProgress);
    Result:=StopRoom>Sqr(FRiders[B].Speed)/(2*PreviewDeceleration)+0.25;
    { On an oblique merge the freely accelerating forecast of a car
      waiting at its stop line can cross the admitted bicycle. Only
      ignore that preview when the junction still holds the car and
      the actual riding line clears its entire stationary footprint. }
    if Result and (FRiders[B].Kind=tpkVehicle) then
      Result:=(FRiders[B].Speed<0.25) and not FRiders[B].Intent.BackOut and
        (JunctionLimit(B)<0.25) and IntentClearsBody(A,B);
  end;
begin
  if not FForecastLimitsDirty then Exit;
  FForecastLimitsDirty:=False;
  Last:=Min(FCount,Length(FForecast))-1;
  for I:=0 to Last do if FForecast[I].Valid then begin
    FForecast[I].SpeedLimit:=MaxSpeed;FForecast[I].LimitPeer:=-1;
  end;
  { Gentle advance braking when the future occupied envelopes meet. The
    normal following/junction solver still owns the final stopping distance. }
  for I:=0 to Last do if FForecast[I].Valid and(FForecast[I].Speed>0.5)then
    for J:=0 to Last do if(J<>I)and FForecast[J].Valid then begin
      T:=ContactTimeLeft(I,J);if(T<0.5)or(T>10)then Continue;
      Alignment:=TVector3.DotProduct(FRiders[I].CollisionDir,FRiders[J].CollisionDir);
      Correction:=FRiders[J].WorldPosition-FRiders[I].WorldPosition;
      if(Alignment>0.5)and(TVector3.DotProduct(Correction,FRiders[I].CollisionDir)<0)then Continue;
      if ((Alignment<0.65) or (FRiders[J].Kind=tpkVehicle)) and
         OtherWillYield(I,J) then Continue;
      if Abs(Alignment)<0.65 then begin
        { Motor junctions have their own persistent grant, signs and stop
          line. For cyclists alone use the same right-hand approach order. }
        if(FRiders[I].Kind=tpkVehicle)or(FRiders[J].Kind=tpkVehicle)then Continue;
        D:=Vector3(-FRiders[I].CollisionDir.Z,0,FRiders[I].CollisionDir.X);
        if TVector3.DotProduct(-FRiders[J].CollisionDir,D)<0 then Continue;
      end;
      { Apply advance braking as a bounded acceleration over elapsed preview
        time, not an instantaneous percentage loss at every replan. Close
        physical gaps still have the ordinary stopping-distance limit. }
      PreviewLimit:=Max(0,FForecast[I].Speed-Min(PreviewDeceleration,
        FForecast[I].Speed/(T+ReactionTime))*FPreviewStep);
      { The preview also tests future acceleration. Two slow participants
        can keep predicting the same distant conflict and brake each other
        to walking pace. Reserve reaction time and braking distance at the
        actual closing speed. Keep the long preview for choosing a line. }
      if ((FRiders[I].Kind=tpkRider) or (FRiders[J].Kind=tpkRider) or
          ((FRiders[I].Kind=tpkVehicle) and (FRiders[J].Kind=tpkPedestrian) and (Alignment>0.9))) and
         (Abs(Alignment)>=0.65) then begin
        FreeDistance:=Max(0.0,Hypot(Correction.X,Correction.Z)-
          Hypot(FRiders[I].HalfLength,FRiders[I].HalfWidth)-
          Hypot(FRiders[J].HalfLength,FRiders[J].HalfWidth)-0.2);
        SafeClosing:=Sqrt(Sqr(PreviewDeceleration*ReactionTime)+
          2*PreviewDeceleration*FreeDistance)-PreviewDeceleration*ReactionTime;
        PreviewLimit:=Max(PreviewLimit,SafeClosing+Min(0.0,FForecast[J].Speed*Alignment));
      end;
      { Forecasting acceleration toward the road speed must not repeatedly
        brake a convoy below its leader's speed. Matching the leader already
        prevents that future catch; the ordinary gap solver still brakes
        harder whenever the actual following distance requires it. }
      if Alignment>0.5 then PreviewLimit:=Max(PreviewLimit,FForecast[J].Speed*Alignment);
      if PreviewLimit<FForecast[I].SpeedLimit then FForecast[I].LimitPeer:=J;
      FForecast[I].SpeedLimit:=Min(FForecast[I].SpeedLimit,PreviewLimit);
    end;
end;

{ Sweep the relative motion over one time interval. The projection
  includes both endpoint headings. Only planning uses the 12 cm margin,
  actual motion still goes through the full physical collision tests. }
function TLaneManager.ForecastSweep(A,B:Integer;const D0,D1,DA,DB,EndA,EndB:TVector3;
  out EnterAt:Single):Boolean;
var LeaveAt:Single;
  function OverlapOnAxis(const Axis:TVector3):Boolean;
  var X,V,R,Lo,Hi,Swap,C,S:Single;
    function Extent(I:Integer;const Heading:TVector3):Single;
    begin
      C:=Abs(TVector3.DotProduct(Axis,Heading));
      S:=Abs(Axis.X*Heading.Z-Axis.Z*Heading.X);
      Result:=FRiders[I].HalfLength*C+FRiders[I].HalfWidth*S;
    end;
  begin
    R:=Max(Extent(A,DA),Extent(A,EndA))+Max(Extent(B,DB),Extent(B,EndB))+0.12;
    X:=TVector3.DotProduct(D0,Axis);V:=TVector3.DotProduct(D1-D0,Axis);
    if Abs(V)<0.000001 then Exit(Abs(X)<R);
    Lo:=(-R-X)/V;Hi:=(R-X)/V;
    if Lo>Hi then begin Swap:=Lo;Lo:=Hi;Hi:=Swap end;
    EnterAt:=Max(EnterAt,Lo);LeaveAt:=Min(LeaveAt,Hi);
    Result:=EnterAt<=LeaveAt;
  end;
begin
  EnterAt:=0;LeaveAt:=1;
  Result:=OverlapOnAxis(DA) and OverlapOnAxis(Vector3(-DA.Z,0,DA.X)) and
    OverlapOnAxis(DB) and OverlapOnAxis(Vector3(-DB.Z,0,DB.X));
end;

function TLaneManager.ForecastConflict(A,B:Integer;ShiftA:Single;ShiftB:Single):Single;
var K:Integer;P0,P1,Q0,Q1,D0,D1,DA,DB,EndA,EndB,CA,CB:TVector3;
    EnterAt,T0,T1,Reach,TransitionA,TransitionB:Single;
  function Transition(I:Integer;Shift:Single):Single;
  var Move:Single;
  begin
    if Abs(Shift)<0.001 then Exit(0);
    if FForecast[I].BaseShiftDistance>0 then begin
      Move:=FForecast[I].BaseOffset+Shift-FForecast[I].ActualOffset;
      { For a new line around a stopped car check the shortest steerable
        change too. Rejecting every nearby line on comfort time alone
        used to leave only a cut across the entire avenue. The current
        trajectory, braking and per-step collision checks stay in force. }
      if (I=A) and RollingPastStoppedCar(FRiders[I],FRiders[B]) then
        Result:=RiderLaneChangeMinimum(Move,FForecast[I].Speed)
      else Result:=RiderLaneChangeDistance(Move,FForecast[I].Speed)
    end
    else begin
      Result:=Max(1.5,Abs(Shift)/0.8);
      if FRiders[I].Kind=tpkRider then Result:=Max(Result,RiderLaneChangeSeconds(Shift));
    end;
  end;
  function Blend(Distance,Span:Single):Single;
  begin
    Result:=EnsureRange(Distance/Span,0,1);
    Result:=Result*Result*(3-2*Result);
  end;
  function Shifted(I,Sample:Integer;Shift,Span:Single;const Correction:TVector3):TVector3;
  var Lateral,S,Speed,OldShift:Single;Dir:TVector3;
  begin
    Result:=FForecast[I].Positions[Sample]+Correction;
    if (Span=0) or (Sample=0) then Exit;
    S:=FForecast[I].Distances[Sample];
    if FForecast[I].BaseShiftDistance>0 then begin
      { Replace the transition already baked into the intent. Simply adding
        another full lane change predicts the wrong arc when cancelling one. }
      OldShift:=FForecast[I].BaseOffset-FForecast[I].ActualOffset;
      Lateral:=(OldShift+Shift)*Blend(S,Span)-OldShift*Blend(S,FForecast[I].BaseShiftDistance);
    end else if FRiders[I].Kind=tpkVehicle then begin
      Speed:=S/(Sample*0.5);
      Lateral:=MotorOffsetAfterTravel(FForecast[I].ActualOffset,FForecast[I].BaseOffset+Shift,S,Speed)-
        MotorOffsetAfterTravel(FForecast[I].ActualOffset,FForecast[I].BaseOffset,S,Speed);
    end else Lateral:=Shift*Min(Blend(Sample*0.5,Span),S*0.35/Abs(Shift));
    Dir:=FForecast[I].Directions[Sample];
    Result:=Result+Vector3(-Dir.Z,0,Dir.X)*Lateral;
  end;
  function Hit:Boolean;
  begin
    Result:=ForecastSweep(A,B,D0,D1,DA,DB,EndA,EndB,EnterAt);
  end;
  { A half-second box enclosing both headings can touch the next lane
    even though the vehicles turn past each other. Only refine a possible
    hit, on guided turns. Sweep shorter intervals continuously along the
    two published paths, keeping the lane shifts at both endpoints. }
  function ConfirmTurn:Boolean;
  const Steps=6;
  type TArc=record
    S,Travel:Single;
    Correction0,Correction1,StartDir,EndDir:TVector3;
  end;
  var ArcA,ArcB:TArc;I:Integer;U,Coarse:Single;P,Q:TVector3;
    function Prepare(H:Integer;const Start,Finish:TVector3;out Arc:TArc):Boolean;
    var Pos,D:TVector3;
    begin
      Result:=False;
      if FRiders[H].FreeMotion or FRiders[H].ManualSteering or
         not FRiders[H].Intent.Ready or FRiders[H].Intent.BackOut then Exit;
      Arc.S:=FForecast[H].Distances[K];
      Arc.Travel:=FForecast[H].Distances[K+1]-Arc.S;
      Arc.StartDir:=FForecast[H].Directions[K];Arc.EndDir:=FForecast[H].Directions[K+1];
      if (TVector3.DotProduct(Arc.StartDir,Arc.EndDir)<0) or
         not TrafficIntentAt(FRiders[H].Intent,Arc.S,Pos,D) then Exit;
      Arc.Correction0:=Start-Pos;
      if not TrafficIntentAt(FRiders[H].Intent,Arc.S+Arc.Travel,Pos,D) then Exit;
      Arc.Correction1:=Finish-Pos;
      Result:=True;
    end;
    function Sample(H:Integer;const Arc:TArc;out Pos,Heading:TVector3):Boolean;
    begin
      Result:=TrafficIntentAt(FRiders[H].Intent,Arc.S+Arc.Travel*U,Pos,Heading);
      if not Result then Exit;
      Pos:=Pos+Arc.Correction0*(1-U)+Arc.Correction1*U;
      Heading:=(Arc.StartDir*(1-U)+Arc.EndDir*U).Normalize;
    end;
  begin
    Result:=True;
    if not (((FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkVehicle)) or
            ((FRiders[B].Kind=tpkRider) and (FRiders[A].Kind=tpkVehicle))) or
       ((TVector3.DotProduct(DA,EndA)>0.995) and (TVector3.DotProduct(DB,EndB)>0.995)) then Exit;
    if not Prepare(A,P0,P1,ArcA) or not Prepare(B,Q0,Q1,ArcB) then Exit;
    Coarse:=EnterAt;
    for I:=1 to Steps do begin
      U:=I/Steps;
      if not Sample(A,ArcA,P,EndA) or not Sample(B,ArcB,Q,EndB) then begin
        EnterAt:=Coarse;Exit;
      end;
      D1:=Q-P;D1.Y:=0;
      if Hit then begin EnterAt:=(I-1+EnterAt)/Steps;Exit end;
      D0:=D1;DA:=EndA;DB:=EndB;
    end;
    Result:=False;
  end;
begin
  Result:=-1;
  if(A<0)or(B<0)or(A=B)or(A>=FCount)or(B>=FCount)or
    (A>=Length(FForecast))or(B>=Length(FForecast))then Exit;
  if not FRiders[A].Active or not FRiders[B].Active or not FRiders[A].PoseValid or not FRiders[B].PoseValid or
    not FForecast[A].Valid or not FForecast[B].Valid or RecoveryPair(A,B)then Exit;
  CA:=FRiders[A].WorldPosition-FForecast[A].Origin;
  CB:=FRiders[B].WorldPosition-FForecast[B].Origin;
  Reach:=Abs(ShiftA)+Abs(ShiftB);
  if(FForecast[A].MinPosition.X+CA.X-Reach>FForecast[B].MaxPosition.X+CB.X)or
    (FForecast[B].MinPosition.X+CB.X>FForecast[A].MaxPosition.X+CA.X+Reach)or
    (FForecast[A].MinPosition.Z+CA.Z-Reach>FForecast[B].MaxPosition.Z+CB.Z)or
    (FForecast[B].MinPosition.Z+CB.Z>FForecast[A].MaxPosition.Z+CA.Z+Reach)then Exit;
  TransitionA:=Transition(A,ShiftA);TransitionB:=Transition(B,ShiftB);
  P1:=FForecast[A].Positions[0]+CA;Q1:=FForecast[B].Positions[0]+CB;
  for K:=0 to 19 do begin
    P0:=P1;Q0:=Q1;
    P1:=Shifted(A,K+1,ShiftA,TransitionA,CA);
    Q1:=Shifted(B,K+1,ShiftB,TransitionB,CB);
    if HeightSeparated(A,B,Q0.Y-P0.Y)and HeightSeparated(A,B,Q1.Y-P1.Y)and
      ((Q0.Y-P0.Y)*(Q1.Y-P1.Y)>0)then Continue;
    D0:=Q0-P0;D1:=Q1-P1;D0.Y:=0;D1.Y:=0;
    DA:=FForecast[A].Directions[K];DB:=FForecast[B].Directions[K];
    EndA:=FForecast[A].Directions[K+1];EndB:=FForecast[B].Directions[K+1];
    if not Hit or not ConfirmTurn then Continue;
    T0:=K*0.5;T1:=EnsureRange(EnterAt,0,1)*0.5;
    Exit(T0+T1);
  end;
end;

function TLaneManager.ContactTimeLeft(A,B:Integer):Single;
var Hi,Lo:Integer;
begin
  Result:=-1;
  Hi:=Max(A,B);Lo:=Min(A,B);
  if (Lo<0) or (Hi>=Length(FForecast)) or not FForecast[Hi].Valid or
     not FForecast[Lo].Valid or (Lo>=Length(FForecast[Hi].ContactTimes)) then Exit;
  Result:=FForecast[Hi].ContactTimes[Lo];
  if Result>=0 then Result:=Max(0.0,Result-(FCrossingClock-FForecastTime));
end;

function TLaneManager.PredictionConflictTime(A,B:Integer):Single;
begin
  UpdateForecast;
  Result:=ForecastConflict(A,B,0);
end;

function TLaneManager.ForecastLaneClear(A:Integer;Offset:Single):Boolean;
var B,K:Integer;T,Existing,Across,Move:Single;Right:TVector3;
begin
  Result:=True;
  if(A<0)or(A>=Length(FForecast))or not FForecast[A].Valid then Exit;
  for K:=0 to FForecast[A].LaneTestCount-1 do
    if Abs(Offset-FForecast[A].LaneTargets[K])<0.005 then Exit(FForecast[A].LaneClear[K]);
  for B:=0 to FCount-1 do if(B<>A)and FRiders[B].Active and FRiders[B].PoseValid then begin
    if FollowsIntoTurn(B,A) and (Abs(Offset-TargetOffset(A))<0.01) then Continue;
    T:=ForecastConflict(A,B,Offset-FForecast[A].BaseOffset,
      FForecast[B].ReservedOffset-FForecast[B].BaseOffset);
    if T<0 then Continue;
    { A walker may have already stopped or turned by the time
      we arrive. Keep the current line until a lateral move would
      be useful. Preview braking and proposed changes of lane
      still consider the entire forecast. }
    if (FRiders[B].Kind=tpkPedestrian) and (FRiders[A].Kind=tpkRider) and
       (T>RiderLaneChangeSeconds(2.0)+1.5) and
       (Abs(Offset-TargetOffset(A))<0.01) and (Abs(Offset-FRiders[A].ActualOffset)<0.35) and
       (FRiders[A].Intent.TurnSide<>0) then Continue;
    if (T>0.6) and KeepingLeadLine(A,B,Offset) then Continue;
    { The car requesting room is responsible for matching this
      cyclist's speed until it can pass. Its unconstrained cruise
      prediction must not push the bicycle into the opposing lane.
      Keep all close checks, including a car already overtaking. }
    if (T>2.0) and (FRiders[A].YieldUntil>FCrossingClock) and
       (FRiders[B].Kind=tpkVehicle) and (Offset>=FRiders[A].ActualOffset-0.01) and
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].CollisionDir)>0.90) and
       (TVector3.DotProduct(FRiders[A].WorldPosition-FRiders[B].WorldPosition,
         FRiders[A].ForwardDir)>PairLongClearance(A,B)+5) then Continue;
    { Moving away from a present contact must remain possible. The exact
      per-step sweep guards the initial envelope; future contacts do not. }
    Move:=Offset-FRiders[A].ActualOffset;
    if (T<0.6) and (Abs(Move)>0.005) then begin
      if (FRiders[A].Kind<>tpkRider) or (FRiders[B].Kind<>tpkRider) or
         (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)<0.5) then Continue;
      Existing:=ContactTimeLeft(A,B);
      Right:=Vector3(-FRiders[A].ForwardDir.Z,0,FRiders[A].ForwardDir.X);
      Across:=TVector3.DotProduct(FRiders[B].WorldPosition-FRiders[A].WorldPosition,Right);
      if (Move*Across<=0) and ((T<=0.001) or ((Existing>=0) and (Existing<0.6))) then Continue;
    end;
    Result:=False;Break;
  end;
  K:=FForecast[A].LaneTestCount;
  if K<Length(FForecast[A].LaneTargets)then begin
    FForecast[A].LaneTargets[K]:=Offset;FForecast[A].LaneClear[K]:=Result;
    Inc(FForecast[A].LaneTestCount);
  end;
end;

function TLaneManager.IsRecovering(AHandle:Integer):Boolean;
begin
  Result:=(AHandle>=0)and(AHandle<FCount)and FRiders[AHandle].RecoveryActive;
end;

function TLaneManager.RecoveryModelVisible(AHandle:Integer):Boolean;
begin
  if not IsRecovering(AHandle)then Exit(True);
  { Two short disappearances per simulation second, visible for 320ms and
    hidden for 180ms. This query never changes collision, registration, pose
    or model lifetime. ClearRecovery immediately restores ordinary rendering. }
  Result:=Frac(Max(0.0,FCrossingClock-FRiders[AHandle].RecoverySince)*2)<0.64;
end;

function TLaneManager.RecoveryPair(A,B:Integer):Boolean;
begin
  Result:=(A<>B)and IsRecovering(A)and IsRecovering(B)and
    (FRiders[A].RecoveryPeer=B)and(FRiders[B].RecoveryPeer=A);
end;

procedure TLaneManager.ClearRecovery(A:Integer);
var B:Integer;
begin
  if(A<0)or(A>=FCount)then Exit;
  if FRiders[A].RecoveryActive then begin
    B:=FRiders[A].RecoveryPeer;
    if RecoveryPair(A,B)then begin
      FRiders[B].RecoveryActive:=False;FRiders[B].StallSince:=FCrossingClock;
      FRiders[B].StallAnchor:=FRiders[B].WorldPosition;
    end;
  end;
  FRiders[A].RecoveryActive:=False;FRiders[A].StallSince:=FCrossingClock;
  FRiders[A].StallAnchor:=FRiders[A].WorldPosition;FForecastNext:=0;
  if A<Length(FForecast)then FForecast[A].Valid:=False;
end;

function TLaneManager.StoppedBlocker(A:Integer):Integer;
var B:Integer;D,Move:TVector3;Limit,Best:Double;
begin
  Result:=-1;Best:=1;Move:=FRiders[A].CollisionDir*3;
  for B:=0 to FCount-1 do if(B<>A)and FRiders[B].Active and FRiders[B].PoseValid and
    (FRiders[B].Speed<0.3)and not RecoveryPair(A,B)then begin
    D:=FRiders[A].WorldPosition-FRiders[B].WorldPosition;
    if HeightSeparated(A,B,-D.Y)or
      (D.LengthSqr>Sqr(3+FRiders[A].HalfLength+FRiders[B].HalfLength+2))then Continue;
    { Use the same footprint as actual movement and turning. }
    if UseBoxContact(A,B) then
      Limit:=TrafficBoxSweepLimit(D.X,D.Z,Move.X,Move.Z,
        FRiders[A].CollisionDir.X,FRiders[A].CollisionDir.Z,
        FRiders[B].CollisionDir.X,FRiders[B].CollisionDir.Z,3,
        FRiders[A].HalfLength,FRiders[A].HalfWidth,FRiders[B].HalfLength,FRiders[B].HalfWidth)
    else Limit:=TrafficSweepLimit(D.X,D.Z,Move.X,Move.Z,
        FRiders[A].CollisionDir.X,FRiders[A].CollisionDir.Z,
        FRiders[B].CollisionDir.X,FRiders[B].CollisionDir.Z,3,
        FRiders[A].HalfLength,FRiders[A].HalfWidth,FRiders[B].HalfLength,FRiders[B].HalfWidth);
    if Limit<Best then begin Best:=Limit;Result:=B end;
  end;
end;

function TLaneManager.RecoveryQueueAllowed(A:Integer):Boolean;
var I,B,C:Integer;
begin
  Result:=False;B:=A;
  for I:=0 to FCount do begin
    if(B<0)then Exit(True);
    { Propagate red lights, STOP and intentional waiting through the whole
      stationary queue, even if the rear cars cannot see the junction yet. }
    if(FRiders[B].Kind=tpkParkedVehicle)or not FRiders[B].Intent.Ready then Exit;
    { Waiting outside a reserved single-file corridor is intentional too.
      A long out-and-back passage can take minutes. Its waiting queue must
      not become permeable while the admitted rider is still clearing it. }
    if(FRiders[B].PassageKey<>0)and not FRiders[B].PassageInside then
      for C:=0 to FCount-1 do if(C<>B)and FRiders[C].Active and FRiders[C].PoseValid and
        (FRiders[C].PassageKey=FRiders[B].PassageKey)and
        (FRiders[C].PassageInside or(FRiders[C].Speed>0.3))then Exit;
    B:=StoppedBlocker(B);if B=A then Exit(True);
  end;
  Result:=True; { a genuine cycle, with every participant requesting motion }
end;

procedure TLaneManager.ResolveStoppedTraffic;
var A,B,J:Integer;D,QueueAxis:TVector3;Clearance,Direct,Reverse,Stalled:Double;
    NearbyRecovery,BodiesClear,SafelySeparated,Convoy:Boolean;

  procedure MeasurePair;
  begin
    D:=FRiders[A].WorldPosition-FRiders[B].WorldPosition;
    Clearance:=TrafficBoxClearance(D.X,D.Z,
      ArcTan2(FRiders[A].CollisionDir.Z,FRiders[A].CollisionDir.X),
      ArcTan2(FRiders[B].CollisionDir.Z,FRiders[B].CollisionDir.X),
      FRiders[A].HalfLength,FRiders[A].HalfWidth,FRiders[B].HalfLength,FRiders[B].HalfWidth);
    BodiesClear:=Clearance>=0;
    SafelySeparated:=Clearance>0.4;
    if not UseBoxContact(A,B) then begin
      TrafficPairClearance(D.X,D.Z,
        ArcTan2(FRiders[A].CollisionDir.Z,FRiders[A].CollisionDir.X),
        ArcTan2(FRiders[B].CollisionDir.Z,FRiders[B].CollisionDir.X),Direct,Reverse,
        FRiders[A].HalfLength,FRiders[A].HalfWidth,FRiders[B].HalfLength,FRiders[B].HalfWidth);
      BodiesClear:=(Direct>=0)and(Reverse>=0);
      { Squared normalized ellipse clearance: 0.1 leaves about 5% of
        the relevant radius as skin, without waiting for empty box corners. }
      SafelySeparated:=(Direct>0.1)and(Reverse>0.1);
    end;
  end;

begin
  if FCrossingClock<FRecoveryNext then Exit;
  FRecoveryNext:=FCrossingClock+0.2;
  for A:=0 to FCount-1 do if FRiders[A].Active and FRiders[A].PoseValid then begin
    if FRiders[A].RecoveryActive then begin
      B:=FRiders[A].RecoveryPeer;
      if not RecoveryPair(A,B)or not FRiders[B].Active or not FRiders[B].PoseValid then
        begin ClearRecovery(A);Continue end;
      if(FRiders[A].WorldPosition-FRiders[A].StallAnchor).LengthSqr>0.0225 then begin
        FRiders[A].StallAnchor:=FRiders[A].WorldPosition;
        FRiders[A].StallSince:=FCrossingClock;
      end;
      MeasurePair;
      { A pause or newly red signal cancels a not-yet-started release. Keep
        the pair exemption during actual overlap only, so the moving body
        can finish clearing it instead of becoming stuck inside the other. }
      if BodiesClear and
        (not RecoveryQueueAllowed(A)or not RecoveryQueueAllowed(B))then begin
        ClearRecovery(A);Continue;
      end;
      if SafelySeparated and
        (((FRiders[A].WorldPosition-FRiders[A].RecoveryOrigin).LengthSqr>0.25)or
         ((FRiders[B].WorldPosition-FRiders[B].RecoveryOrigin).LengthSqr>0.25))then ClearRecovery(A);
      { If the elected mover is held by something outside this pair, do not
        create a new permanent lock. Abort only outside overlap; during an
        overlap both may clear after the short initial priority interval. }
      if FRiders[A].RecoveryActive and BodiesClear and
        (FCrossingClock-Max(FRiders[A].StallSince,FRiders[B].StallSince)>8)then ClearRecovery(A);
      Continue;
    end;
    if not FRiders[A].Intent.Ready or(FRiders[A].Speed>0.3)or
      ((FRiders[A].WorldPosition-FRiders[A].StallAnchor).LengthSqr>0.0225)then begin
      FRiders[A].StallAnchor:=FRiders[A].WorldPosition;FRiders[A].StallSince:=FCrossingClock;
    end;
  end;
  for A:=0 to FCount-1 do begin
    if not FRiders[A].Active or not FRiders[A].PoseValid or FRiders[A].RecoveryActive or
      not FRiders[A].Intent.Ready or(FRiders[A].Kind=tpkParkedVehicle)or
      (FCrossingClock-FRiders[A].StallSince<12)then Continue;
    B:=StoppedBlocker(A);
    if(B<0)or FRiders[B].RecoveryActive or
      (FCrossingClock-FRiders[B].StallSince<8)or not RecoveryQueueAllowed(A)then Continue;
    { Cars travelling in the same direction are a queue. Passing through a
      stationary leader just stacks two bodies at the same stopping point. }
    if (FRiders[A].Kind=tpkVehicle) and (FRiders[B].Kind=tpkVehicle) and
       (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir)>0.7) then Continue;
    { A crossing can hold several riders for longer than the jam timer.
      Do not release a follower through a stationary bicycle ahead of it.
      A follower may have stopped mid-steer. Compare each bicycle to
      the common road direction, not to the other's steering angle. }
    QueueAxis:=FRiders[A].ForwardDir+FRiders[B].ForwardDir;
    Convoy:=(FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkRider) and
      (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)>0.8) and
      (TVector3.DotProduct(FRiders[A].CollisionDir,QueueAxis)>0) and
      (TVector3.DotProduct(FRiders[B].CollisionDir,QueueAxis)>0);
    if Convoy then begin
      MeasurePair;
      if BodiesClear then Continue;
    end;
    { One release per local queue, keeping third participants solid. A
      model stays exempt only from its named peer until both bodies clear. }
    NearbyRecovery:=False;
    for J:=0 to FCount-1 do if FRiders[J].RecoveryActive and
      (FCrossingClock-FRiders[J].RecoverySince<10)and
      ((FRiders[J].WorldPosition-FRiders[A].WorldPosition).LengthSqr<400)then begin
      NearbyRecovery:=True;Break;
    end;
    if NearbyRecovery then Continue;
    FRiders[A].RecoveryActive:=True;FRiders[B].RecoveryActive:=True;
    FRiders[A].RecoveryPeer:=B;FRiders[B].RecoveryPeer:=A;
    FRiders[A].RecoveryFollow:=Convoy; FRiders[B].RecoveryFollow:=Convoy;
    if Convoy then
      { Already overlapping, e.g. after a tight squeeze. Choose by
        physical position independently of registration order. }
      FRiders[A].RecoveryLeader:=TVector3.DotProduct(D,QueueAxis)>=0
    else
      FRiders[A].RecoveryLeader:=FRiders[A].FreeMotion or not FRiders[B].FreeMotion;
    FRiders[B].RecoveryLeader:=not FRiders[A].RecoveryLeader;
    FRiders[A].RecoveryOrigin:=FRiders[A].WorldPosition;
    FRiders[B].RecoveryOrigin:=FRiders[B].WorldPosition;
    FRiders[A].RecoverySince:=FCrossingClock;FRiders[B].RecoverySince:=FCrossingClock;
    Stalled:=FCrossingClock-FRiders[A].StallSince;
    FRiders[A].StallAnchor:=FRiders[A].WorldPosition;FRiders[A].StallSince:=FCrossingClock;
    FRiders[B].StallAnchor:=FRiders[B].WorldPosition;FRiders[B].StallSince:=FCrossingClock;
    Inc(FRecoveryCount);FForecastNext:=0;
    J:=A;if not FRiders[A].RecoveryLeader then J:=B;
    WritelnLog('Traffic recovery',Format('pair=%d,%d leader=%d stalled=%.1fs',
      [A,B,J,Stalled]));
  end;
end;

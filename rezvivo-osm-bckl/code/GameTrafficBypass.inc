procedure TLaneManager.SetBypassOffset(AHandle:Integer;Enabled:Boolean;Offset:Single);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if Enabled then begin
    if not FRiders[AHandle].BypassActive and not FRiders[AHandle].BypassReturning then
      FRiders[AHandle].BypassSmoothOffset:=FRiders[AHandle].ActualOffset;
    FRiders[AHandle].BypassOffset:=Offset;FRiders[AHandle].BypassReturning:=False;
  end else if FRiders[AHandle].BypassActive then FRiders[AHandle].BypassReturning:=True;
  if FRiders[AHandle].BypassActive<>Enabled then FForecastNext:=0;
  FRiders[AHandle].BypassActive:=Enabled;
  if not Enabled then begin
    FRiders[AHandle].BypassPath.Count:=0;
    FRiders[AHandle].GiveRoomUntil:=0;
  end;
end;

{ Ground and static body checks are not sufficient for an escape.
  Test the first three seconds against the same moving footprints as
  regular steering. A short local path ends on a live traffic lane,
  so keep reserving its last pose until this entry check finishes. }
function TLaneManager.BypassEntryClear(A:Integer;const Path:TTrafficIntent):Boolean;
const Steps=6;
var B,K:Integer;S,Speed,NextSpeed,EndS,Entry:Single;
    Positions,Headings:array[0..Steps] of TVector3;
    Delta0,Delta1,Correction,PeerDir,NextDir:TVector3;
begin
  Result:=False;
  if (A<0) or (A>=FCount) or (Path.Count<2) then Exit;
  EndS:=Path.Points[Path.Count-1].Distance;
  S:=0;Speed:=Min(RiderBypassSpeed,FRiders[A].Speed);
  Positions[0]:=FRiders[A].WorldPosition;Headings[0]:=FRiders[A].CollisionDir;
  for K:=1 to Steps do begin
    if Path.BackOut and (S<Path.Points[1].Distance-0.01) then begin
      Speed:=RiderBackingSpeed;S:=Min(Path.Points[1].Distance,S+Speed*0.5);
    end else begin
      NextSpeed:=Min(RiderBypassSpeed,Speed+0.5);
      S:=Min(EndS,S+(Speed+NextSpeed)*0.25);Speed:=NextSpeed;
    end;
    if not TrafficIntentAt(Path,S,Positions[K],Headings[K]) then Exit;
  end;
  for B:=0 to Min(FCount,Length(FForecast))-1 do begin
    if (A=B) or not FForecast[B].Valid or not FRiders[B].Active or
       not FRiders[B].PoseValid or (FRiders[B].Speed<0.5) or RecoveryPair(A,B) then Continue;
    Correction:=FRiders[B].WorldPosition-FForecast[B].Origin;
    Delta1:=FRiders[B].WorldPosition-Positions[0];
    if Sqr(Delta1.X)+Sqr(Delta1.Z)>Sqr(S+FForecast[B].Distances[Steps]+
      FRiders[A].HalfLength+FRiders[B].HalfLength+3) then Continue;
    PeerDir:=FRiders[B].CollisionDir;
    for K:=1 to Steps do begin
      Delta0:=Delta1;
      NextDir:=FForecast[B].Directions[K];
      Delta1:=FForecast[B].Positions[K]+Correction-Positions[K];
      if not (HeightSeparated(A,B,Delta0.Y) and HeightSeparated(A,B,Delta1.Y) and
         (Delta0.Y*Delta1.Y>0)) and
         ForecastSweep(A,B,Delta0,Delta1,Headings[K-1],PeerDir,Headings[K],NextDir,Entry) then Exit;
      PeerDir:=NextDir;
    end;
  end;
  Result:=True;
end;

{ Only a validated retreat can ask the other bicycle to hold its line.
  Release the hold if either participant disappears, steering changes,
  power is lost, or the backing path itself becomes blocked. }
function TLaneManager.GivingRoomTo(A,B:Integer):Boolean;
begin
  Result:=(FRiders[A].GiveRoomUntil>FCrossingClock) and
    (FRiders[A].BypassBlocker=B) and FRiders[A].BypassActive and
    FRiders[A].Intent.Ready and not FRiders[A].ManualSteering and not FRiders[A].FreeMotion and
    (B>=0) and (B<FCount) and FRiders[B].Active and FRiders[B].PoseValid and
    not FRiders[B].ManualSteering and not FRiders[B].FreeMotion;
end;

procedure TLaneManager.SetBypassTrajectory(AHandle:Integer;const Path:TTrafficIntent;Offset:Single;
  GiveRoomTo:Integer);
begin
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  SetBypassOffset(AHandle,True,Offset);
  FRiders[AHandle].GiveRoomUntil:=0;
  if (GiveRoomTo>=0) and (GiveRoomTo<FCount) then begin
    FRiders[AHandle].BypassBlocker:=GiveRoomTo;
    FRiders[AHandle].GiveRoomUntil:=FCrossingClock+1.5+Path.Points[1].Distance/RiderBackingSpeed;
  end;
  FRiders[AHandle].BypassPath:=Path;FRiders[AHandle].BypassProgress:=0;
end;

function TLaneManager.BypassTrajectory(AHandle:Integer;out Intent:TTrafficIntent;out Target:TVector3):Boolean;
var I,N:Integer;P,V,Q,Dir:TVector3;T,L,Error,Best,S,AtS,Look:Single;
  R:^TLaneRider;
begin
  Result:=False;Intent:=Default(TTrafficIntent);Target:=Vector3(0,0,0);
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  R:=@FRiders[AHandle];if not R^.BypassActive or(R^.BypassPath.Count<2)then Exit;
  if (R^.GiveRoomUntil>0) and not GivingRoomTo(AHandle,R^.BypassBlocker) then begin
    SetBypassOffset(AHandle,False,0);Exit;
  end;
  P:=R^.WorldPosition;Best:=1e30;S:=R^.BypassProgress;
  for I:=1 to R^.BypassPath.Count-1 do begin
    if R^.BypassPath.BackOut and (I>1) and (S<R^.BypassPath.Points[1].Distance-0.04) then Break;
    if(R^.BypassPath.Points[I].Distance<S-0.2)or
      (R^.BypassPath.Points[I-1].Distance>S+6)then Continue;
    Q:=R^.BypassPath.Points[I-1].Position;V:=R^.BypassPath.Points[I].Position-Q;V.Y:=0;L:=V.LengthSqr;
    if L<0.00001 then Continue;
    T:=EnsureRange(TVector3.DotProduct(P-Q,V)/L,0,1);Q:=Q+V*T;
    Error:=Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z);
    if Error<Best then begin
      Best:=Error;AtS:=R^.BypassPath.Points[I-1].Distance+
        (R^.BypassPath.Points[I].Distance-R^.BypassPath.Points[I-1].Distance)*T;
      R^.BypassProgress:=Max(S,AtS);
    end;
  end;
  S:=R^.BypassProgress;N:=R^.BypassPath.Count-1;
  if (R^.BypassPath.Points[N].Distance-S<0.3) and
     (not R^.BypassPath.BackOut or (N>1) or
      (R^.BypassPath.Points[N].Distance-S<=0.04)) and
    ((P-R^.BypassPath.Points[N].Position).LengthSqr<0.25)then begin
    SetBypassOffset(AHandle,False,0);R^.BypassReturning:=False;Exit;
  end;
  Look:=EnsureRange(R^.Speed*0.4,0.6,1.3);
  Intent.BackOut:=R^.BypassPath.BackOut and (S<R^.BypassPath.Points[1].Distance-0.04);
  if Intent.BackOut then Target:=R^.BypassPath.Points[1].Position
  else if not TrafficIntentAt(R^.BypassPath,Min(R^.BypassPath.Points[N].Distance,S+Look),Target,Dir)then Exit;
  { The same validated polyline drives the bike and junction admission.
    Do not reinterpret its metre offset as a separate distant carrot. }
  Intent.Ready:=True;Intent.Count:=2;
  if Intent.BackOut then Intent.DesiredSpeed:=RiderBackingSpeed
  else Intent.DesiredSpeed:=RiderBypassSpeed;
  Intent.PlannedOffset:=R^.BypassOffset;
  Intent.Points[0]:=R^.BypassPath.Points[0];Intent.Points[0].Position:=P-R^.CollisionDir*15;
  Intent.Points[0].Distance:=-15;
  Intent.Points[1]:=R^.BypassPath.Points[0];Intent.Points[1].Position:=P;Intent.Points[1].Distance:=0;
  for I:=1 to N do if R^.BypassPath.Points[I].Distance>S+0.05 then begin
    Intent.Points[Intent.Count]:=R^.BypassPath.Points[I];
    Intent.Points[Intent.Count].Distance:=R^.BypassPath.Points[I].Distance-S;Inc(Intent.Count);
    if Intent.Count=Length(Intent.Points)then Break;
  end;
  Result:=True;
end;

{ The tangent may cross the other body even when the real path does not.
  Check every forward leg up to and past that body, including both ends
  of turns. Unknown or truncated plans retain the normal stopping distance. }
function TLaneManager.IntentClearsBody(A,B:Integer):Boolean;
const Margin=0.16;
var I:Integer; Start,Segment,Delta,Front,BodyDir:TVector3;
    Travel,Reach,Radius,Extent,Side:Single;
    Path:^TTrafficIntent;
begin
  Result:=False;
  if FRiders[A].ManualSteering or FRiders[A].FreeMotion then Exit;
  Path:=@FRiders[A].Intent;
  if not Path^.Ready or Path^.BackOut or (Path^.Count<2) or
     (Path^.Points[0].Distance>0) then Exit;
  Start:=FRiders[A].WorldPosition;BodyDir:=FRiders[B].CollisionDir;
  Delta:=Start-FRiders[B].WorldPosition;
  Radius:=Hypot(FRiders[A].HalfWidth,FRiders[A].HalfLength)+
          Hypot(FRiders[B].HalfWidth,FRiders[B].HalfLength)+2*Margin;
  Reach:=Hypot(Delta.X,Delta.Z)+Radius;
  if Path^.Points[Path^.Count-1].Distance<Reach then Exit;
  Front:=FRiders[A].CollisionDir;
  if TrafficBoxClearance(Delta.X,Delta.Z,ArcTan2(Front.Z,Front.X),
    ArcTan2(BodyDir.Z,BodyDir.X),FRiders[A].HalfLength,FRiders[A].HalfWidth,
    FRiders[B].HalfLength,FRiders[B].HalfWidth)<Margin then Exit;
  for I:=1 to Path^.Count-1 do
  begin
    if Path^.Points[I].Distance<=0 then Continue;
    Segment:=Path^.Points[I].Position-Start;Segment.Y:=0;Travel:=Segment.Length;
    if Travel<0.001 then Continue;
    if Sqr(Delta.X)+Sqr(Delta.Z)<=Sqr(Radius+Travel) then
    begin
      Front:=Segment*(1/Travel);
      { Also check the starting footprint in the new direction. The
        movement sweep alone permits escape from an existing overlap. }
      Side:=Abs(Front.X*Delta.Z-Front.Z*Delta.X);
      Extent:=FRiders[A].HalfWidth+Margin+
              FRiders[B].HalfLength*Abs(Front.X*BodyDir.Z-Front.Z*BodyDir.X)+
              FRiders[B].HalfWidth*Abs(TVector3.DotProduct(Front,BodyDir));
      if Side<=Extent then
      begin
        if TrafficBoxClearance(Delta.X,Delta.Z,ArcTan2(Front.Z,Front.X),
          ArcTan2(BodyDir.Z,BodyDir.X),FRiders[A].HalfLength,FRiders[A].HalfWidth,
          FRiders[B].HalfLength,FRiders[B].HalfWidth)<Margin then Exit;
        if TrafficBoxSweepLimit(Delta.X,Delta.Z,Segment.X,Segment.Z,Front.X,Front.Z,
          BodyDir.X,BodyDir.Z,Travel,FRiders[A].HalfLength+Margin,FRiders[A].HalfWidth+Margin,
          FRiders[B].HalfLength,FRiders[B].HalfWidth)<1 then Exit
      end
    end;
    if Path^.Points[I].Distance>=Reach then Exit(True);
    Start:=Path^.Points[I].Position;Delta:=Start-FRiders[B].WorldPosition
  end
end;

function TLaneManager.TangentClearOnPath(A,B:Integer):Boolean;
begin
  Result:=False;
  if (FRiders[A].Kind=tpkRider) and ((FRiders[B].Kind=tpkParkedVehicle) or
     ((FRiders[B].Kind=tpkPedestrian) and (FRiders[B].Speed<0.1) and
      not FRiders[B].Intent.Ready)) then
    Exit((ContactTimeLeft(A,B)<0) and IntentClearsBody(A,B));
  if not (((FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkVehicle)) or
          ((FRiders[B].Kind=tpkRider) and (FRiders[A].Kind=tpkVehicle)) or
          ((FRiders[A].Kind=tpkRider) and (FRiders[B].Kind=tpkPedestrian) and
           (FRiders[A].Intent.TurnSide<>0) and (FRiders[A].Intent.TurnDistance<12) and
           FRiders[B].Intent.Ready)) then Exit;
  { A moving pair needs all three checks. Both plans must clear the
    other's current footprint even if it stops, and the shared timed
    preview must clear the moving bodies, including lane changes. }
  if (Max(A,B)>=Length(FForecast)) or not FForecast[A].Valid or not FForecast[B].Valid or
     (Abs(FForecast[A].ReservedOffset-FRiders[A].Intent.PlannedOffset)>0.02) or
     (Abs(FForecast[B].ReservedOffset-FRiders[B].Intent.PlannedOffset)>0.02) or
     (ContactTimeLeft(A,B)>=0) then Exit;
  Result:=IntentClearsBody(A,B) and IntentClearsBody(B,A);
end;

function TLaneManager.OnRoadBypass(AHandle:Integer):Boolean;
var J:Integer;
begin
  Result:=False;
  if (AHandle<0) or (AHandle>=FCount) or (FRiders[AHandle].RoadWidth<4.5) then Exit;
  J:=FRiders[AHandle].BypassBlocker;
  Result:=(J>=0) and (J<FCount) and FRiders[J].Active and
    (FRiders[J].Kind=tpkPedestrian);
end;

{ A rider starting from a stop needs room to turn. A checked escape
  cannot claim a gap occupied by an overtaking bicycle a moment later.
  Keep the line through a close pass, using the peer's route at our
  station. Re-evaluate each tick, with no delay once the gap opens. }
function TLaneManager.PassBesideStop(A:Integer):Boolean;
var B:Integer;D,Right,P,Dir:TVector3;Gap,Across,Side,Travel:Single;
    Obstacle:Boolean;
begin
  Result:=False;
  if (FRiders[A].Kind<>tpkRider) or (FRiders[A].Speed>0.15) or
     (FRiders[A].RoadWidth<4.5) or not FRiders[A].PoseValid then Exit;
  Right:=Vector3(-FRiders[A].ForwardDir.Z,0,FRiders[A].ForwardDir.X);
  Obstacle:=False;
  for B:=0 to FCount-1 do begin
    if (B=A) or not FRiders[B].Active or not FRiders[B].PoseValid or
       (FRiders[B].Kind<>tpkPedestrian) or (FRiders[B].Speed>=0.5) or RecoveryPair(A,B) then Continue;
    D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    if (D.LengthSqr>16) or HeightSeparated(A,B,D.Y) then Continue;
    Gap:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
    if (Gap>0) and (Gap<PairLongClearance(A,B)+0.3) and
       (Abs(TVector3.DotProduct(D,Right))<PairSideClearance(A,B)) and
       { Check departure along the standing wheel. A simulated lateral
         escape may avoid the obstacle only by crossing the overtaker. }
       ((Abs(FRiders[A].Intent.PlannedOffset-FRiders[A].ActualOffset)>0.05) or
        not TangentClearOnPath(A,B)) then begin Obstacle:=True;Break end;
  end;
  if not Obstacle then Exit;
  for B:=0 to FCount-1 do begin
    if (B=A) or not FRiders[B].Active or not FRiders[B].PoseValid or
       not (FRiders[B].Kind in [tpkRider,tpkVehicle]) or (FRiders[B].Speed<0.5) or
       RecoveryPair(A,B) then Continue;
    D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    if HeightSeparated(A,B,D.Y) or
       (TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[B].ForwardDir)<0.6) then Continue;
    Gap:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
    if (Gap>PairLongClearance(A,B)) or (-Gap>FRiders[B].Speed*1.5) then Continue;
    Travel:=Max(0.0,-Gap);
    if (Travel>0) and TrafficIntentAt(FRiders[B].Intent,Travel,P,Dir) then
      D:=P-FRiders[A].WorldPosition;
    Across:=TVector3.DotProduct(D,Right);Side:=PairSideClearance(A,B);
    if (Abs(Across)>=Side-0.1) and (Abs(Across)<Side+1.6) and
       (Across*FRiders[A].ActualOffset<0) then Exit(True);
  end;
end;

function TLaneManager.WideBypassAllowed(AHandle:Integer):Boolean;
var J:Integer;
begin
  Result:=False;
  if (AHandle<0) or (AHandle>=FCount) then Exit;
  J:=FRiders[AHandle].BypassBlocker;
  { A queue can move while the bike is still turning out of a side street.
    Going several metres outside the road is reserved for a static
    obstruction such as a vehicle parked across a narrow track. }
  Result:=(J>=0) and (J<FCount) and FRiders[J].Active and
    (FRiders[J].Kind=tpkParkedVehicle);
end;

{ A checked detour is needed only until normal steering is safe again.
  Keep a committed escape off the road, in reverse or between queued bodies.
  On the road, a departed blocker must not hold the rider at walking speed
  for the remaining length of the old polyline. }
function TLaneManager.CanResumeRiderLane(A:Integer):Boolean;
var B:Integer;D,Right:TVector3;Gap,Across,Target,Side,Space:Single;
begin
  Result:=False;
  B:=FRiders[A].BypassBlocker;
  if (B=A) or FRiders[A].BypassPath.BackOut or
     (FRiders[A].Kind<>tpkRider) or FRiders[A].FreeMotion or
     (Abs(FRiders[A].ActualOffset)+FRiders[A].HalfWidth+0.12>FRiders[A].RoadWidth*0.5) or
     (TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[A].ForwardDir)<0.92) then Exit;
  Target:=OffsetForWidth(FRiders[A].Lane,FRiders[A].RoadWidth);
  Space:=Max(8.0,FRiders[A].Speed*2+3);
  { Clearing or reusing the obstacle's handle invalidates the old
    blocker. The road still has to be clear before we merge back. }
  if (B>=0) and (B<FCount) and FRiders[B].Active and FRiders[B].PoseValid then begin
    D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    Gap:=TVector3.DotProduct(D,FRiders[A].ForwardDir);
    if not HeightSeparated(A,B,D.Y) and (Gap>=-PairLongClearance(A,B)) and
       not ((Gap>Space) and (FRiders[B].Speed*TVector3.DotProduct(
         FRiders[B].CollisionDir,FRiders[A].ForwardDir)>FRiders[A].Speed)) then begin
      if FRiders[B].Kind=tpkParkedVehicle then Exit;
      Right:=Vector3(-FRiders[A].ForwardDir.Z,0,FRiders[A].ForwardDir.X);
      Across:=TVector3.DotProduct(D,Right);
      Side:=PairSideClearance(A,B)+0.15;
      if (Abs(Across)<Side) or ((Across+FRiders[A].ActualOffset-Target)*Sign(Across)<Side) then Exit;
    end;
  end;
  Result:=LaneClear(A,FRiders[A].Lane,Space);
end;

{ A pair can be boxed in even when both bikes share one route and no
  car has requested this junction. Test the actual wheel directions,
  independently of their planned tangents and registration order. }
function TLaneManager.FacingRiders(A,B:Integer):Boolean;
var D:TVector3;
begin
  D:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
  Result:=(D.LengthSqr<=Sqr(2.6)) and not HeightSeparated(A,B,D.Y) and
    (Abs(TVector3.DotProduct(FRiders[A].CollisionDir,FRiders[B].CollisionDir))<=0.9) and
    (TVector3.DotProduct(D,FRiders[A].CollisionDir)>=0.35) and
    (TVector3.DotProduct(-D,FRiders[B].CollisionDir)>=0.35);
end;

{ A bicycle already facing across a stationary neighbour needs
  clearance before either can start. Prefer the rider still aligned
  with its approach for a short straight retreat. }
function TLaneManager.RiderNeedingRoom(A:Integer;Dt:Single):Integer;
var B:Integer;Delta:TVector3;AlongA,AlongB:Single;
  function CanYield(I:Integer):Boolean;
  begin
    with FRiders[I] do Result:=Active and PoseValid and (Kind=tpkRider) and
      (Speed<0.15) and Intent.Ready and (RoadWidth>=3.5) and
      not (ManualSteering or FreeMotion or ExternalLine or BypassActive or
        Intent.SignalControlled or RecoveryActive) and (PassageKey=0) and
      (FCrossingClock-StallSince>0.4);
  end;
begin
  Result:=-1;
  if (A<0) or (A>=FCount) or not CanYield(A) or
     (FRiders[A].BypassQueryIn>Dt) then Exit;
  for B:=0 to FCount-1 do begin
    if (A=B) or not CanYield(B) then Continue;
    Delta:=FRiders[B].WorldPosition-FRiders[A].WorldPosition;
    if not FacingRiders(A,B) then Continue;
    if (FRiders[A].CrossingExitBlocker<>B) and
       (FRiders[B].CrossingExitBlocker<>A) then Continue;
    { Give priority to the bicycle already farther into the crossing.
      At a tied merge let the straight approach clear before the turn.
      On the same bend the rider still aligned can back along the
      approach. Never use registration order as a tie breaker. }
    AlongA:=Min(0.0,FRiders[A].CrossingEntry);
    AlongB:=Min(0.0,FRiders[B].CrossingEntry);
    if Abs(AlongA-AlongB)<0.75 then begin
      AlongA:=TVector3.DotProduct(FRiders[A].ForwardDir,FRiders[A].CollisionDir);
      AlongB:=TVector3.DotProduct(FRiders[B].ForwardDir,FRiders[B].CollisionDir);
      if (FRiders[A].Intent.RouteKey<>FRiders[B].Intent.RouteKey) and
         (Max(A,B)<Length(FForecast)) and FForecast[A].Valid and FForecast[B].Valid then begin
        if FForecast[A].TurnDistance<8 then AlongA:=AlongA+2;
        if FForecast[B].TurnDistance<8 then AlongB:=AlongB+2;
      end;
    end;
    if (AlongA<AlongB) or ((AlongA=AlongB) and
       ((Delta.X>0) or ((Delta.X=0) and (Delta.Z>0)))) then Continue;
    FRiders[A].BypassQueryIn:=0.5;
    Exit(B);
  end;
end;

function TLaneManager.BypassProbe(AHandle:Integer;Dt:Single;out Horizon:Single;
  out KeepRight:Boolean;Replan:Boolean):Boolean;
var J,L,Blocker:Integer;D,Right:TVector3;Gap,Across,Best,Alignment,HalfRoad:Single;
  HaveLane:Boolean;
  function ScheduledWait(B:Integer):Boolean;
  begin
    Result:=False;
    if FRiders[AHandle].BypassActive or (FRiders[B].Intent.Count<2) or
       not (FRiders[B].Kind in [tpkRider,tpkVehicle]) then Exit;
    Result:=FollowsIntoTurn(AHandle,B) or
      (FRiders[AHandle].CrossingSeen and (FRiders[AHandle].CrossingEntry>0) and
       not FRiders[AHandle].CrossingGranted) or
      ((FRiders[B].Kind=tpkRider) and FRiders[B].Intent.Ready and
       (FRiders[AHandle].Intent.RouteKey<>0) and
       (FRiders[AHandle].Intent.RouteKey=FRiders[B].Intent.RouteKey) and
       (TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[B].ForwardDir)>0.9) and
       (RiderTurnGap(AHandle,B)>PairLongClearance(AHandle,B)-0.1));
  end;
begin
  Result:=False;KeepRight:=False;Horizon:=0;if(AHandle<0)or(AHandle>=FCount)then Exit;
  if not FRiders[AHandle].PoseValid or FRiders[AHandle].ExternalLine or
    FRiders[AHandle].Pedestrian or FRiders[AHandle].ManualSteering or
    (FRiders[AHandle].RoadWidth<=0)then begin SetBypassOffset(AHandle,False,0);Exit end;
  if FRiders[AHandle].PassBeside or
     ((AHandle<Length(FForecast)) and FollowsIntoTurn(AHandle,FForecast[AHandle].Abreast)) then begin
    FRiders[AHandle].BypassQueryIn:=0;Exit
  end;
  if FRiders[AHandle].BypassActive and CanResumeRiderLane(AHandle) then begin
    SetBypassOffset(AHandle,False,0);
    { Start ordinary smoothing at the actual contact line, not at a target
      on the far side of the road that the bike never reached. }
    FRiders[AHandle].BypassReturning:=False;
    FRiders[AHandle].SmoothLane:=LaneForOffset(FRiders[AHandle].ActualOffset,FRiders[AHandle].RoadWidth);
    FRiders[AHandle].BypassBlocker:=-1;
    Exit;
  end;
  FRiders[AHandle].BypassQueryIn:=FRiders[AHandle].BypassQueryIn-Max(0,Dt);
  if FRiders[AHandle].BypassQueryIn>0 then Exit;
  FRiders[AHandle].BypassQueryIn:=0.5;
  if FRiders[AHandle].GiveRoomUntil>0 then Exit;
  if not FRiders[AHandle].BypassActive then
    for J:=0 to FCount-1 do
      if FRiders[J].Active and GivingRoomTo(J,AHandle) then Exit;
  if FRiders[AHandle].BypassActive and(FRiders[AHandle].BypassPath.Count>1)and not Replan then Exit;
  Horizon:=Max(20,FRiders[AHandle].Speed*2.5+10);Blocker:=-1;Best:=Horizon;
  Right:=Vector3(-FRiders[AHandle].ForwardDir.Z,0,FRiders[AHandle].ForwardDir.X);
  for J:=0 to FCount-1 do begin
    if(J=AHandle)or not FRiders[J].Active or not FRiders[J].PoseValid or
      not(FRiders[J].Kind in [tpkVehicle,tpkParkedVehicle,tpkRider,tpkPedestrian])or
      (FRiders[J].Speed>=0.5)then Continue;
    D:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
    if HeightSeparated(AHandle,J,D.Y)then Continue;
    Gap:=TVector3.DotProduct(D,FRiders[AHandle].ForwardDir);
    Across:=Abs(TVector3.DotProduct(D,Right));
    { A stopped follower behind us is not the reason we cannot move
      forward. During a retry the smallest signed gap used to pick that
      follower instead of the real obstacle. A physical side contact
      can still be found by StoppedBlocker below. }
    if (Gap<0) or (Gap>Best) then Continue;
    if(Across>PairSideClearance(AHandle,J)+0.3)and
      not(FRiders[AHandle].BypassActive and(J=FRiders[AHandle].BypassBlocker))then Continue;
    if TangentClearOnPath(AHandle,J) then Continue;
    { Waiting for a scheduled conflict is not a blocked verge. A retry
      must not turn a bicycle across a queue with a live departure. }
    if ScheduledWait(J) then Continue;
    if not Replan then
    begin
      { A shoulder escape can pivot in place. Never replace a moving
        rider's preview and ordinary lane change by a pivot for a person
        ahead, even on a narrow slip road. Following, yield and the body
        sweep stay active. A genuine blockage still admits a checked
        escape at walking pace or on a stalled retry. }
      if ((FRiders[J].Kind=tpkPedestrian) or
          ((FRiders[J].Kind=tpkRider) and FRiders[J].Intent.Ready)) and
         ((FRiders[AHandle].Speed>1.0) or (FRiders[AHandle].RoadWidth>=4.5) or
          (Across>=PairSideClearance(AHandle,J))) then Continue;
      { A stopped cross-traffic participant with an announced exit may
        start again immediately. Leave priority to the intersection
        solver. A persistent physical obstruction can still replan. }
      if (FRiders[J].Kind in [tpkVehicle,tpkRider]) and
         (FRiders[J].Intent.Count>=2) and
         (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)<0.82) then Continue
    end;
    Blocker:=J;Best:=Gap;
  end;
  { At a junction the actual bicycle can be facing across its lane. Use
    its physical swept footprint for a stalled replan as well. }
  if (Blocker<0) and Replan then begin
    Blocker:=StoppedBlocker(AHandle);
    if (Blocker>=0) and ScheduledWait(Blocker) then Exit;
    if Blocker>=0 then Best:=0;
  end;
  if Blocker<0 then begin
    if not FRiders[AHandle].BypassActive then SetBypassOffset(AHandle,False,0);
    Exit;
  end;
  if not FRiders[AHandle].BypassActive then begin
    { Do not replace a rolling pass with a late, opposite shoulder turn.
      A stalled retry or a slow approach may still request a checked detour. }
    if not Replan and RollingPastStoppedCar(FRiders[AHandle],FRiders[Blocker]) then Exit;
    HaveLane:=False;
    for L:=0 to FLaneCount-1 do if LaneClear(AHandle,L,Horizon)then begin HaveLane:=True;Break end;
    { A nominally clear slot is not proof that a close bicycle can reach it
      without hitting a corner. Use the same checked path at close range. }
    if HaveLane and(Best>Max(8,FRiders[AHandle].Speed*1.2))then Exit;
  end;
  FRiders[AHandle].BypassBlocker:=Blocker;
  Horizon:=Min(70,Max(18,Best+PairLongClearance(AHandle,Blocker)+12));
  { An empty opposing lane now is no reservation for the whole pass.
    When filtering past a queue, retain the directed side of the road.
    Narrow paths and transverse blockages keep both escape directions. }
  HalfRoad:=FRiders[AHandle].RoadWidth*0.5;
  { A group at the curb is not a road closure. Do not cross into an
    unreserved opposing lane to escape a short wait beside another bike. }
  if OnRoadBypass(AHandle) then KeepRight:=True;
  if HalfRoad>=2.25 then
    for J:=0 to FCount-1 do begin
      if (J=AHandle) or not FRiders[J].Active or not FRiders[J].PoseValid or
        not (FRiders[J].Kind in [tpkVehicle,tpkParkedVehicle]) then Continue;
      D:=FRiders[J].WorldPosition-FRiders[AHandle].WorldPosition;
      if HeightSeparated(AHandle,J,D.Y) then Continue;
      Gap:=TVector3.DotProduct(D,FRiders[AHandle].ForwardDir);
      if (Gap< -2) or (Gap>Horizon+6*FRiders[J].Speed) then Continue;
      Across:=FRiders[AHandle].ActualOffset+TVector3.DotProduct(D,Right);
      if Abs(Across)>HalfRoad+FRiders[J].HalfWidth then Continue;
      Alignment:=TVector3.DotProduct(FRiders[AHandle].ForwardDir,FRiders[J].ForwardDir);
      if (Alignment< -0.75) and (FRiders[J].Kind=tpkVehicle) then KeepRight:=True;
      if (Alignment<0.75) or (Across<0) or (FRiders[J].Speed>=0.5) or
        (Gap>Best+16) then Continue;
      KeepRight:=True;
      { Aim to rejoin beyond the queue, not between its bumpers. }
      Horizon:=Min(70,Max(Horizon,Gap+PairLongClearance(AHandle,J)+12));
    end;
  Result:=True;
end;

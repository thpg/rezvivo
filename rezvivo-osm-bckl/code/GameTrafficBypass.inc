procedure TLaneManager.SetBypassOffset(AHandle:Integer;Enabled:Boolean;Offset:Single);
begin
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  if Enabled then begin
    if not FRiders[AHandle].BypassActive and not FRiders[AHandle].BypassReturning then
      FRiders[AHandle].BypassSmoothOffset:=FRiders[AHandle].ActualOffset;
    FRiders[AHandle].BypassOffset:=Offset;FRiders[AHandle].BypassReturning:=False;
  end else if FRiders[AHandle].BypassActive then FRiders[AHandle].BypassReturning:=True;
  FRiders[AHandle].BypassActive:=Enabled;
  if not Enabled then FRiders[AHandle].BypassPath.Count:=0;
end;

procedure TLaneManager.SetBypassTrajectory(AHandle:Integer;const Path:TTrafficIntent;Offset:Single);
begin
  SetBypassOffset(AHandle,True,Offset);
  FRiders[AHandle].BypassPath:=Path;FRiders[AHandle].BypassProgress:=0;
end;

function TLaneManager.BypassTrajectory(AHandle:Integer;out Intent:TTrafficIntent;out Target:TVector3):Boolean;
var I,N:Integer;P,V,Q,Dir:TVector3;T,L,Error,Best,S,AtS,Look:Single;
  R:^TLaneRider;
begin
  Result:=False;Intent:=Default(TTrafficIntent);Target:=Vector3(0,0,0);
  if(AHandle<0)or(AHandle>=FCount)then Exit;
  R:=@FRiders[AHandle];if not R^.BypassActive or(R^.BypassPath.Count<2)then Exit;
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
  if(R^.BypassPath.Points[N].Distance-S<0.3)and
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

{ A parked car on the continuation of the current tangent can be well
  outside the actual bend. Confirm clearance on the published path before
  discarding a tangent hit. Unknown/short paths and imminent contacts keep
  the normal brake and obstacle logic. Translation and yaw sweeps still
  validate every physical step. }
function TLaneManager.ParkedClearOfIntent(A,B:Integer):Boolean;
const Margin=0.16;
var I:Integer; Start,Segment,Delta,Front,CarDir:TVector3;
    Travel,Reach,Radius,Extent,Side:Single;
    Path:^TTrafficIntent;
begin
  Result:=False;
  if (FRiders[B].Kind<>tpkParkedVehicle) or (FRiders[A].Kind<>tpkRider) or
     FRiders[A].ManualSteering or (ContactTimeLeft(A,B)>=0) then Exit;
  Path:=@FRiders[A].Intent;
  if not Path^.Ready or Path^.BackOut or (Path^.Count<2) or
     (Path^.Points[0].Distance>0) then Exit;
  Start:=FRiders[A].WorldPosition;CarDir:=FRiders[B].CollisionDir;
  Delta:=Start-FRiders[B].WorldPosition;
  Radius:=Hypot(FRiders[A].HalfWidth,FRiders[A].HalfLength)+
          Hypot(FRiders[B].HalfWidth,FRiders[B].HalfLength)+2*Margin;
  Reach:=Hypot(Delta.X,Delta.Z)+Radius;
  if Path^.Points[Path^.Count-1].Distance<Reach then Exit;
  Front:=FRiders[A].CollisionDir;
  if TrafficBoxClearance(Delta.X,Delta.Z,ArcTan2(Front.Z,Front.X),
    ArcTan2(CarDir.Z,CarDir.X),FRiders[A].HalfLength,FRiders[A].HalfWidth,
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
              FRiders[B].HalfLength*Abs(Front.X*CarDir.Z-Front.Z*CarDir.X)+
              FRiders[B].HalfWidth*Abs(TVector3.DotProduct(Front,CarDir));
      if Side<=Extent then
      begin
        if TrafficBoxClearance(Delta.X,Delta.Z,ArcTan2(Front.Z,Front.X),
          ArcTan2(CarDir.Z,CarDir.X),FRiders[A].HalfLength,FRiders[A].HalfWidth,
          FRiders[B].HalfLength,FRiders[B].HalfWidth)<Margin then Exit;
        if TrafficBoxSweepLimit(Delta.X,Delta.Z,Segment.X,Segment.Z,Front.X,Front.Z,
          CarDir.X,CarDir.Z,Travel,FRiders[A].HalfLength+Margin,FRiders[A].HalfWidth+Margin,
          FRiders[B].HalfLength,FRiders[B].HalfWidth)<1 then Exit
      end
    end;
    if Path^.Points[I].Distance>=Reach then Exit(True);
    Start:=Path^.Points[I].Position;Delta:=Start-FRiders[B].WorldPosition
  end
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

function TLaneManager.BypassProbe(AHandle:Integer;Dt:Single;out Horizon:Single;
  out KeepRight:Boolean;Replan:Boolean):Boolean;
var J,L,Blocker:Integer;D,Right:TVector3;Gap,Across,Best,LongGap,Alignment,HalfRoad:Single;
  HaveLane:Boolean;
begin
  Result:=False;KeepRight:=False;Horizon:=0;if(AHandle<0)or(AHandle>=FCount)then Exit;
  if not FRiders[AHandle].PoseValid or FRiders[AHandle].ExternalLine or
    FRiders[AHandle].Pedestrian or FRiders[AHandle].ManualSteering or
    (FRiders[AHandle].RoadWidth<=0)then begin SetBypassOffset(AHandle,False,0);Exit end;
  FRiders[AHandle].BypassQueryIn:=FRiders[AHandle].BypassQueryIn-Max(0,Dt);
  if FRiders[AHandle].BypassQueryIn>0 then Exit;
  FRiders[AHandle].BypassQueryIn:=0.5;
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
    Across:=Abs(TVector3.DotProduct(D,Right));LongGap:=PairLongClearance(AHandle,J);
    if(Gap< -LongGap-3)or(Gap>Best)then Continue;
    if(Across>PairSideClearance(AHandle,J)+0.3)and
      not(FRiders[AHandle].BypassActive and(J=FRiders[AHandle].BypassBlocker))then Continue;
    if not Replan then
    begin
      if (Gap< -LongGap) or ParkedClearOfIntent(AHandle,J) then Continue;
      { A stopped cross-traffic participant with an announced exit may
        start again immediately. Leave priority to the intersection
        solver. A persistent physical obstruction can still replan. }
      if (FRiders[J].Kind in [tpkVehicle,tpkRider]) and
         (FRiders[J].Intent.Count>=2) and
         (TVector3.DotProduct(FRiders[J].ForwardDir,FRiders[AHandle].ForwardDir)<0.82) then Continue
    end;
    Blocker:=J;Best:=Gap;
  end;
  { Keep an in-progress checked return path even when its original blocker
    has departed. Completion or explicit invalidation releases it. }
  { At a junction the actual bicycle can be facing across its lane. Use
    its physical swept footprint for a stalled replan as well. }
  if (Blocker<0) and Replan then begin
    Blocker:=StoppedBlocker(AHandle);
    if Blocker>=0 then Best:=0;
  end;
  if Blocker<0 then begin
    if not FRiders[AHandle].BypassActive then SetBypassOffset(AHandle,False,0);
    Exit;
  end;
  if not FRiders[AHandle].BypassActive then begin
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

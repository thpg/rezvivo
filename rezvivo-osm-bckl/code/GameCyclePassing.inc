{ A motor plans against its directed OSM path. Rider offsets live in a
  different frame, relative to the road centre. Compare them in world space. }
function TLaneManager.YieldToMotor(A:Integer):Boolean;
var Edge,Start,Slot:Single;I:Integer;
begin
  Result:=False;
  if(FCrossingClock>=FRiders[A].YieldUntil)or(FRiders[A].Kind<>tpkRider)or
    FRiders[A].PassageInside or FRiders[A].BypassReturning then Exit;
  Start:=FRiders[A].ActualOffset;
  Edge:=Max(Start,FRiders[A].RoadWidth*0.5-FRiders[A].HalfWidth-0.4);
  { Try the road edge first. A parked car or another bicycle can leave only
    part of the requested space reachable without crossing its footprint. }
  for I:=4 downto 1 do begin
    Slot:=LaneForOffset(Start+(Edge-Start)*I/4,FRiders[A].RoadWidth);
    if LaneClear(A,Slot,12+Min(12.0,FRiders[A].Speed))then begin
      FRiders[A].Lane:=Slot;FRiders[A].YieldBlend:=True;Exit(True);
    end;
  end;
end;

function TLaneManager.PlanCyclePass(A:Integer;const Path:TMotorPath;Station,RoadY,Cruise,Acceleration:Single;
  var Pass:TMotorCyclePass;out Line:Single):Boolean;
const SideSpace=1.15; TimeReserve=2.0;
var
  I,J,N,GroupCount:Integer;
  Current,HeightBias,Sense,Lo,Hi,Gap,Across,Alignment,Margin,RearGap,Closing:Single;
  DesiredLine,BikeSpeed,RearSpeed,FollowCap,PassTime,OutTime,InTime,LateralRate:Single;
  LastBike,MergeAt,Finish,OwnLaneAt,Sight,TrafficTime,CatchDistance,GapAtMerge:Single;
  PeerSpeed,PeerRadius,SweepMin,SweepMax,ReturnTime,EndGap:Single;
  Observation:TCyclePassBike;LateralMove:Single;
  Borrow,CanStart,CanMerge,CanDropBehind,ForwardLane:Boolean;
  LaneTarget,ShiftTime:Single;

  function PeerOnRoad(B:Integer;Behind,Ahead:Single;out Along,Side,HeadingDot:Single):Boolean;
  var Place,Tangent,Center,Projected:TVector3;HalfW,L,H,S:Single;
  begin
    Result:=False;
    if not ProjectMotorPath(Path,FRiders[B].WorldPosition,Station-Behind,Station+Ahead,
      S,Side,Projected)then Exit;
    if HeightSeparated(A,B,FRiders[B].WorldPosition.Y-Projected.Y-HeightBias)then Exit;
    SampleMotorGeometry(Path,S,Place,Tangent,Center,HalfW,L,H);
    if Abs(TVector3.DotProduct(FRiders[B].WorldPosition-Center,TrafficRight(Tangent)))>
      HalfW+0.2 then Exit;
    Along:=S-Station;HeadingDot:=TVector3.DotProduct(Tangent,FRiders[B].ForwardDir);
    Result:=True;
  end;

  function PreviewClear(B:Integer):Boolean;
  begin
    Result:=(A>=Length(FForecast))or not FForecast[A].Valid or
      (ForecastConflict(A,B,DesiredLine-FForecast[A].BaseOffset)<0);
  end;

  function FollowingCap(B:Integer;Along:Single):Single;
  begin
    Result:=Sqrt(Sqr(FRiders[B].Speed)+4*Max(0.0,Along-FRiders[A].HalfLength-
      FRiders[B].HalfLength-1.5-0.85*FRiders[A].Speed));
  end;

  procedure StartReturn;
  begin
    Pass.Phase:=cpReturning;Pass.InForwardLane:=False;Line:=0;
    if Abs(Current)<0.05 then begin Pass.Phase:=cpFollowing;Pass.Borrowing:=False end;
  end;

begin
  Result:=False;Line:=0;Pass.SpeedLimit:=MaxSpeed;
  if(A<0)or(A>=FCount)or(Length(Path)<2)or not FRiders[A].PoseValid then Exit;
  Current:=FRiders[A].ActualOffset;
  HeightBias:=FRiders[A].WorldPosition.Y-RoadY;
  Sense:=EnsureRange(12+Cruise*5,24.0,85.0);
  N:=0;
  for J:=0 to FCount-1 do begin
    if not FRiders[J].Active or not FRiders[J].PoseValid or(FRiders[J].Kind<>tpkRider)then Continue;
    if RoadDistanceSq(FRiders[A].WorldPosition,FRiders[J].WorldPosition)>Sqr(Sense+45)then Continue;
    if not PeerOnRoad(J,25,Sense+40,Gap,Across,Alignment)or(Alignment<0.85)then Continue;
    RearGap:=FRiders[A].HalfLength+FRiders[J].HalfLength+2+0.65*FRiders[J].Speed;
    if(Gap< -RearGap)or((Gap<0)and(Pass.Phase=cpFollowing))then Continue;
    { Do not turn a cyclist in a separate lane into the leader of this
      car. In particular a bike waiting on the left to cross a granted
      motor lane must not stop that motor or be asked to move across it.
      Test the entire return to the native line and reserve any movement
      towards it. Junctions and collision sweeps still check both paths. }
    LateralMove:=0;
    if not FRiders[J].FreeMotion and (FRiders[J].Intent.Count>=2) and
       (FRiders[J].Speed>0.25) then
      LateralMove:=(FRiders[J].Intent.PlannedOffset-FRiders[J].ActualOffset)*Alignment;
    Margin:=FRiders[A].HalfWidth+FRiders[J].HalfWidth+SideSpace;
    if (Across+Max(0.0,LateralMove)<=Min(Current,0.0)-Margin) or
       ((Pass.Phase=cpFollowing) and
        (Across+Min(0.0,LateralMove)>=Max(Current,0.0)+Margin)) then Continue;
    Closing:=Cruise-FRiders[J].Speed;
    if (Pass.Phase=cpFollowing)and((Closing<1.0)or(Gap>Sense+35))then Continue;
    if ((Gap<=Max(18.0,Closing*7+10))or((Pass.Phase<>cpFollowing)and(Gap<Sense)))and
      (FRiders[A].Speed>0.5)and((FRiders[A].Speed>=FRiders[J].Speed-0.5)or(Pass.Phase<>cpFollowing))then
      if not FRiders[J].FreeMotion and not FRiders[J].ManualSteering then
        FRiders[J].YieldUntil:=FCrossingClock+0.9;
    { Credit rightward yielding only to the extent already achieved. }
    Observation.Handle:=J;Observation.Gap:=Gap;
    Observation.Offset:=Across+Min(0.0,LateralMove);
    if N=Length(FPassBikes)then SetLength(FPassBikes,N+8);
    I:=N;
    while(I>0)and(FPassBikes[I-1].Gap>Gap)do begin
      FPassBikes[I]:=FPassBikes[I-1];Dec(I);
    end;
    FPassBikes[I]:=Observation;Inc(N);
  end;
  if(N=0)and(Pass.Phase=cpFollowing)then Exit;
  if(N>0)and(Pass.Phase=cpFollowing)and
    (FPassBikes[0].Gap>Max(18.0,Min(Sense,10+(Cruise-FRiders[FPassBikes[0].Handle].Speed)*7)))then Exit;
  Result:=True;
  MotorPathBounds(Path,Station,Lo,Hi);
  DesiredLine:=0;BikeSpeed:=0;LastBike:=-1e9;FollowCap:=MaxSpeed;RearSpeed:=0;GroupCount:=0;
  for I:=0 to N-1 do begin
    J:=FPassBikes[I].Handle;Gap:=FPassBikes[I].Gap;Across:=FPassBikes[I].Offset;
    { A short gap inside a group cannot accommodate this car and both
      transitions. Plan to clear all those riders in one manoeuvre. }
    if(I>0)and(Gap-FPassBikes[I-1].Gap>2*FRiders[A].HalfLength+8+Cruise*2.0)then Break;
    Inc(GroupCount);
    Margin:=FRiders[A].HalfWidth+FRiders[J].HalfWidth+SideSpace;
    DesiredLine:=Min(DesiredLine,Across-Margin);
    if (Gap>=0)and(Across-Current<Margin-0.06)then FollowCap:=Min(FollowCap,FollowingCap(J,Gap));
    BikeSpeed:=Max(BikeSpeed,FRiders[J].Speed);
    RearGap:=FRiders[A].HalfLength+FRiders[J].HalfLength+2+0.65*FRiders[J].Speed;
    LastBike:=Max(LastBike,Gap+RearGap);
    if I=0 then RearSpeed:=FRiders[J].Speed;
  end;
  if Pass.Phase=cpPassing then begin
    if N=0 then DesiredLine:=Pass.Line
    else if FPassBikes[0].Gap<FRiders[A].HalfLength+
      FRiders[FPassBikes[0].Handle].HalfLength+2 then
      { When already alongside keep our attained clearance. While still
        behind, use the space the rider has actually made on the right. }
      DesiredLine:=Min(DesiredLine,Current);
  end;
  if Pass.Phase=cpReturning then DesiredLine:=Pass.Line;
  Borrow:=(DesiredLine<Lo-0.001)or(Current<Lo-0.05);
  LateralRate:=Min(0.6,0.15*Max(1.0,Min(Cruise,Max(FRiders[A].Speed,RearSpeed))));
  OutTime:=Abs(DesiredLine-Current)/LateralRate;
  InTime:=Abs(DesiredLine)/LateralRate+0.4;
  Closing:=Cruise-BikeSpeed;
  { During pull-out the car may still have to match the bicycle. Account for
    accelerating back up to road speed and for the actual lateral rate cap. }
  CatchDistance:=Max(0.0,LastBike)+0.5*Sqr(Max(0.0,Cruise-Min(FRiders[A].Speed,BikeSpeed)))/
    Max(0.5,Acceleration);
  PassTime:=OutTime+CatchDistance/Max(0.5,Closing);
  MergeAt:=Station+Cruise*PassTime;
  Finish:=MergeAt+Cruise*InTime+FRiders[A].HalfLength+3;
  { The native bound already includes the vehicle's full half-width. Once
    the body is inside it, the remaining travel to lane centre is clear
    of the opposing stream. Still check road and merge space to the end. }
  TrafficTime:=PassTime+InTime;OwnLaneAt:=Finish;
  if Borrow then begin
    TrafficTime:=PassTime+Max(0.0,Lo+0.12-DesiredLine)/LateralRate+0.4;
    OwnLaneAt:=Station+Cruise*TrafficTime+FRiders[A].HalfLength+3;
  end;
  TrafficTime:=TrafficTime+TimeReserve;
  Sight:=Finish;
  if Borrow then Sight:=Max(Finish,OwnLaneAt+Max(Cruise,10.0)*(TrafficTime+0.5));
  { A clear lane in our own direction needs no gap in opposing traffic
    or predicted slot for a return. Re-evaluate the return after passing. }
  ForwardLane:=(N>0) and not Borrow and (Pass.Phase<>cpReturning) and
    MotorPassingLane(Path,Station,Current,DesiredLine,Cruise,Pass.InForwardLane,LaneTarget,ShiftTime);
  if ForwardLane then begin
    DesiredLine:=LaneTarget;
    PassTime:=Max(2.0,ShiftTime)+1;InTime:=0;TrafficTime:=PassTime+TimeReserve;
    Finish:=Station+Max(Cruise,4.0)*PassTime;Sight:=Finish;
    MergeAt:=Path[High(Path)].Distance;
    CanStart:=Closing>=1.0;
  end else
    CanStart:=(N>0)and(Closing>=1.0)and(not Borrow or(TrafficTime<23))and
      MotorPassRoadClear(Path,Station,Finish,Sight,DesiredLine,Cruise,Borrow);
  CanMerge:=True;CanDropBehind:=True;
  ReturnTime:=Abs(Current)/LateralRate+0.5;
  for J:=0 to FCount-1 do begin
    if(J=A)or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    PeerSpeed:=Max(FRiders[J].Speed,FRiders[J].Intent.DesiredSpeed);
    PeerRadius:=Max(35.0,Finish-Station+(TrafficTime+1)*PeerSpeed+12);
    if RoadDistanceSq(FRiders[A].WorldPosition,FRiders[J].WorldPosition)>Sqr(PeerRadius+12)then Continue;
    if not PeerOnRoad(J,Max(35.0,PeerSpeed*TrafficTime+8),PeerRadius,Gap,Across,Alignment)then begin
      { A turning car or pedestrian may currently be outside this road. }
      if CanStart then CanStart:=PreviewClear(J);
      Continue;
    end;
    Margin:=FRiders[A].HalfWidth+FRiders[J].HalfWidth+0.3;
    RearGap:=FRiders[A].HalfLength+FRiders[J].HalfLength+2;
    if Alignment>0.5 then begin
      if FRiders[J].Kind=tpkRider then begin
        Margin:=Margin+SideSpace-0.3;RearGap:=RearGap+0.65*FRiders[J].Speed;
      end;
      EndGap:=Gap+(FRiders[J].Speed*Alignment-FRiders[A].Speed)*ReturnTime;
      if(Across>=Min(Current,0.0)-Margin)and(Across<=Max(Current,0.0)+Margin)and
        (Min(Gap,EndGap)<RearGap)and(Max(Gap,EndGap)>-RearGap)then CanMerge:=False;
      if(FRiders[J].Kind=tpkRider)and(Gap<RearGap+Max(0.0,FRiders[A].Speed-RearSpeed)*ReturnTime)and
        (Gap> -RearGap)then CanDropBehind:=False;
    end;
    if not CanStart then Continue;
    if(FRiders[J].Kind=tpkRider)and(Alignment>0.85)then begin
      I:=0;
      while(I<GroupCount)and(FPassBikes[I].Handle<>J)do Inc(I);
      if I<GroupCount then Continue;
    end;
    SweepMin:=Min(Current,DesiredLine)-Margin;SweepMax:=Max(0.0,Current)+Margin;
    if ForwardLane then begin
      SweepMax:=Max(Current,DesiredLine)+Margin;
      { A stopped queue behind us in our old lane does not own the
        adjacent lane. Cars closing from behind still need a clear gap. }
      if (Alignment>0.85) and (Gap< -PairLongClearance(A,J)) and
         (Abs(Across-Current)<Margin) and (Abs(Across-DesiredLine)>Margin) and
         (FRiders[J].Speed<=FRiders[A].Speed+0.1) then Continue;
    end;
    if(Alignment< -0.5)and Borrow then begin
      { Include approaching traffic beyond the 10 s collision preview: its
        nose must still be clear after our tail has re-entered our lane. }
      if(Gap>= -RearGap)and(Gap<=OwnLaneAt-Station+PeerSpeed*TrafficTime+RearGap)then CanStart:=False;
      Continue;
    end;
    if(Across<SweepMin)or(Across>SweepMax)then begin
      if (Abs(Alignment)<0.85)and(Gap>=0)and(Gap<Finish-Station)then CanStart:=False
      else CanStart:=PreviewClear(J);
      Continue;
    end;
    GapAtMerge:=Gap+FRiders[J].Speed*Alignment*(PassTime+InTime)-(Finish-Station);
    if(Gap>= -RearGap)and(GapAtMerge<RearGap+2)then CanStart:=False
    else if(Gap< -RearGap)and(Gap+(PeerSpeed-Cruise)*TrafficTime> -RearGap)then CanStart:=False;
    if CanStart then CanStart:=PreviewClear(J);
  end;
  if Pass.Phase=cpReturning then begin
    Pass.SpeedLimit:=FollowCap;
    if not CanMerge then begin Line:=Current;Exit end;
    StartReturn;Exit;
  end;
  if(N>0)and CanStart then begin
    Pass.Phase:=cpPassing;Pass.Line:=DesiredLine;Pass.Borrowing:=Borrow;
    Pass.InForwardLane:=ForwardLane;Pass.ReturnAt:=MergeAt;Pass.SightEnd:=Sight;
    Pass.SpeedLimit:=FollowCap;Line:=DesiredLine;Exit;
  end;
  if(Pass.Phase=cpPassing)and(not CanMerge or((N>0)and not CanDropBehind))then begin
    { Already abreast: never cut back through a bicycle. The physical sweep,
      oncoming preview and junction reservation remain active throughout. }
    Line:=Pass.Line;Pass.SpeedLimit:=FollowCap;
    Pass.ReturnAt:=Max(Station+Cruise*0.5,Pass.ReturnAt);Exit;
  end;
  { A follower can be offset by an earlier lane change, even before
    a cycle pass starts. Keep the current line until the way back is
    clear, while retaining the speed limit for the rider in front. }
  if (Pass.Phase=cpFollowing) and not CanMerge then Line:=Current;
  if Pass.Phase=cpPassing then StartReturn;
  if(N>0)then Pass.SpeedLimit:=Min(FollowCap,FollowingCap(FPassBikes[0].Handle,FPassBikes[0].Gap));
end;

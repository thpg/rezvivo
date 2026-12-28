procedure TViewPlay.CancelWarmup(Sender:TObject);
begin FCancelWarmup:=True end;

procedure TViewPlay.LeaveRoute;
begin
  if FFreeExplore or not HasActiveState then Exit;
  FFreeExplore:=True;FRouteExcursion:=FActiveAvatarAgent.Path.PointCount>2;
  FExcursionTime:=0;FReturnDwell:=0;FLeftRouteCorridor:=False;
  FActiveAvatarAgent.State.FreeTravel:=True;
  FActiveAvatarAgent.State.TrafficMoveConstraint:=nil;
  FActiveAvatarAgent.State.TrafficHeadingConstraint:=nil;
  FActiveAvatarAgent.State.LaneOffset:=0;
  FActiveAvatarAgent.State.SlopeQuery:=FActiveAvatarAgent.State.GroundQuery;
  SetCameraMode(pcmThirdPerson);SetChaseCamera(True,4.5,2.0,0,1.0);
  if(FRouteReturn=nil)and FRouteExcursion then
    FRouteReturn:=TRouteReturnGuide.Create(FreeAtStop,MainViewport.Items);
  if FLocalBots<>nil then FLocalBots.SetRouteExcursion(FRouteExcursion,FActiveAvatarAgent.Path.Position);
end;

procedure TViewPlay.ResumeRoute;
begin
  if not FRouteExcursion or not HasActiveState or(FRouteReturn=nil)then Exit;
  ResumeAgentRoute(FActiveAvatarAgent,FRouteReturn.Target);
  FFreeExplore:=False;FRouteExcursion:=False;FExplicitTurnTime:=0;
  FRoadGuidance.Reset;FRouteReturn.Hide;
  if FOsmStreaming<>nil then FActiveAvatarAgent.State.SlopeQuery:=@FOsmStreaming.GroundNearYCorrAt;
  if FLaneManager<>nil then FLocalLaneHandle:=RegisterTrafficAgent(FLaneManager,FActiveAvatarAgent);
  if FLocalBots<>nil then FLocalBots.SetRouteExcursion(False,FActiveAvatarAgent.Path.Position);
end;

procedure TViewPlay.SyncRestoredTravel;
begin
  if not HasActiveState then Exit;
  FFreeExplore:=FActiveAvatarAgent.State.FreeTravel;
  FRouteExcursion:=RestoredRouteExcursion(FActiveAvatarAgent,FPointExplore);
  FExplicitTurnTime:=0;FExcursionTime:=0;FReturnDwell:=0;FLeftRouteCorridor:=False;
  FManualSteerIntent:=0;FSteeringIntentHold:=0;FLastManualTurn:=0;FRoadRefresh:=0;
  if FRoadGuidance=nil then FRoadGuidance:=TRoadGuidance.Create;
  FRoadGuidance.Reset;
  if FRouteReturn<>nil then FRouteReturn.Hide;
  FActiveAvatarAgent.State.TravelRoadGuided:=False;
  FActiveAvatarAgent.State.TravelOffRoad:=False;
  if FFreeExplore then begin
    FActiveAvatarAgent.State.TrafficMoveConstraint:=nil;
    FActiveAvatarAgent.State.TrafficHeadingConstraint:=nil;
    FActiveAvatarAgent.State.LaneOffsetExternal:=False;
    FActiveAvatarAgent.State.TrafficSpeedLimit:=MaxSpeed;
    FActiveAvatarAgent.State.SlopeQuery:=FActiveAvatarAgent.State.GroundQuery;
  end else begin
    ApplyGroundQueryToAgent(FActiveAvatarAgent);
    if FLaneManager<>nil then FLocalLaneHandle:=RegisterTrafficAgent(FLaneManager,FActiveAvatarAgent);
  end;
  if FRouteExcursion then begin
    if FRouteReturn=nil then FRouteReturn:=TRouteReturnGuide.Create(FreeAtStop,MainViewport.Items);
    FRouteReturn.Step(FActiveAvatarAgent.Path,FActiveAvatarAgent.State.WorldPosition,
      FActiveAvatarAgent.State.ForwardDir,0,True);
    FLeftRouteCorridor:=FRouteReturn.Distance>Math.Max(4.0,
      FActiveAvatarAgent.Path.RoadWidthAt(FRouteReturn.Target)*0.5+1);
  end;
  if FLocalBots<>nil then begin
    if FRouteExcursion then FLocalBots.SetRouteExcursion(True,FRouteReturn.Target)
    else FLocalBots.SetRouteExcursion(False,FActiveAvatarAgent.Path.Position);
    FLocalBots.SetRenderEnabled(FPerfRiders and(not FFreeExplore or FRouteExcursion));
  end;
  if FExploreHint<>nil then FExploreHint.Exists:=FFreeExplore;
end;

procedure TViewPlay.UpdateRiderSignals(Dt:Single);
var Radius:Single; Path:TGamePath; Roads:TTravelRoads;
begin
  if (Dt<=0) or not AnimateTrafficSignalsActive or (FOsmStreaming=nil) or
     (FTravelMode<>travelBicycle) or not HasActiveState then Exit;
  FSignalRefresh:=FSignalRefresh-Dt;
  if FSignalRefresh>0 then Exit;
  FSignalRefresh:=0.2;
  Radius:=SignalLookAhead(FActiveAvatarAgent.State.CurrentSpeed);
  if Radius<=0 then Exit;
  Roads:=NearbyPeopleRoads(FActiveAvatarAgent.State.WorldPosition,Radius+10);
  if FFreeExplore or FRouteExcursion or FHardwareSteering then Path:=nil
  else Path:=FActiveAvatarAgent.Path;
  FindRiderSignals(Roads,FActiveAvatarAgent.State.WorldPosition,
    FActiveAvatarAgent.State.ForwardDir,FActiveAvatarAgent.State.CurrentSpeed,
    Path,WorldTrafficSignalPhase);
end;

procedure TViewPlay.PrepareVehicleTraffic(Dt:Single);
var I,N:Integer;Positions,Directions:TVehicleFoci;
begin
  N:=0;SetLength(Positions,Max(1,Length(FLocalRiders)));SetLength(Directions,Length(Positions));
  for I:=0 to High(FLocalRiders)do if(FLocalRiders[I]<>nil)and
    (FLocalRiders[I].Agent<>nil)and not FLocalRiders[I].Ended then begin
    Positions[N]:=FLocalRiders[I].Agent.State.WorldPosition;
    Directions[N]:=FLocalRiders[I].Agent.State.ForwardDir;Inc(N);
  end;
  if(N=0)and(FActiveAvatarAgent<>nil)then begin
    Positions[0]:=FActiveAvatarAgent.State.WorldPosition;
    Directions[0]:=FActiveAvatarAgent.State.ForwardDir;N:=1;
  end;
  SetLength(Positions,N);SetLength(Directions,N);
  FVehicleTraffic.BeforePhysics(Dt,Positions,RenderPOIActive,Directions);
end;

function TViewPlay.NearbyParkedVehicles(const Position:TVector3;Radius:Single):TTileVehicles;
begin
  Result:=nil;
  if(FOsmStreaming<>nil)and(FOsmStreaming.Session<>nil)and(FOsmStreaming.Session.Map<>nil)then
    Result:=FOsmStreaming.Session.Map.NearbyParkedVehicles(Position,Radius);
end;

function TViewPlay.VehicleGround(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Result:=False;Y:=ReferenceY;
  if FDreamWorld<>nil then Result:=FDreamWorld.GroundNearYAt(X,Z,ReferenceY,Y)
  { Cars sample isolated moving points, not a dense patch. Keep numerical
    traffic and visible suspension on the exact resident surface index;
    hidden cars must not submit terrain compute/readback jobs every few metres. }
  else if FOsmStreaming<>nil then Result:=FOsmStreaming.GroundNearYAtCpu(X,Z,ReferenceY,Y);
end;

function TViewPlay.FootwaySurface(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Y:=ReferenceY;
  Result:=(FOsmStreaming<>nil) and (FOsmStreaming.Session<>nil) and (FOsmStreaming.Session.Map<>nil) and
    FOsmStreaming.Session.Map.FootwayNearYAt(X,Z,ReferenceY,Y);
end;

function TViewPlay.SpectatorVergeSurface(X,Z,ReferenceY:Single;AllowFootway:Boolean;out Y:Single;out Available:Boolean):Boolean;
begin
  Y:=0;
  if (FOsmStreaming<>nil) and (FOsmStreaming.Session<>nil) and (FOsmStreaming.Session.Map<>nil) then
    Exit(FOsmStreaming.Session.Map.VergeGroundNearYAt(X,Z,ReferenceY,AllowFootway,Y,Available));
  Available:=(FDreamWorld<>nil) and FDreamWorld.GroundNearYAt(X,Z,ReferenceY,Y);
  Result:=Available;
end;

function TViewPlay.NearbyVergeObjects(const Position:TVector3;Radius:Single):TVergeDiscs;
begin
  Result:=nil;
  if (FOsmStreaming<>nil) and (FOsmStreaming.Session<>nil) and (FOsmStreaming.Session.Map<>nil) then
    Result:=FOsmStreaming.Session.Map.NearbyVergeObjects(Position,Radius)
  else if FDreamWorld<>nil then Result:=FDreamWorld.NearbyVergeObjects(Position,Radius);
end;

function TViewPlay.NearbyPeopleRoads(const Position:TVector3;Radius:Single):TTravelRoads;
var I,N,Count:Integer;Q:TVector3;T:Single;R:TTravelRoad;RoadPos:TPathPosition;
begin
  Result:=nil;
  if not HasActiveState then Exit;
  if(FOsmStreaming<>nil)and(FOsmStreaming.Session<>nil)and(FOsmStreaming.Session.Map<>nil)then
    Exit(FOsmStreaming.Session.Map.NearbyTravelRoads(Position,Radius));
  if(FDreamWorld=nil)or(FActiveAvatarAgent.Path.PointCount<3)then Exit;
  N:=FActiveAvatarAgent.Path.PointCount;Count:=0;
  for I:=0 to N-1 do begin
    RoadPos.Segment:=I;RoadPos.T:=0;R:=Default(TTravelRoad);
    R.A:=FActiveAvatarAgent.Path.RoadCenterAt(RoadPos);
    R.B:=R.A+FActiveAvatarAgent.Path.FollowTangent(RoadPos);
    Q:=RoadProjection(Position,R,T);
    if RoadDistanceSq(Q,Position)>Sqr(Radius)then Continue;
    R.Width:=FActiveAvatarAgent.Path.PointWidth(I);R.WayId:=1;
    if Count=Length(Result)then SetLength(Result,Max(64,Count*2));
    Result[Count]:=R;Inc(Count);
  end;
  SetLength(Result,Count);
end;

function TViewPlay.GuideTravel(Dt,Steer:Single;Turn:Integer):Single;
var Roads:TTravelRoads;P:TVector3;Guided,AcquireDelay:Single;
begin
  Result:=Steer;
  if HasActiveState then FActiveAvatarAgent.State.TravelRoadGuided:=False;
  if not HasActiveState or RidePreparationHeld or(FTravelMode=travelFlight)then Exit;
  if FRoadGuidance=nil then FRoadGuidance:=TRoadGuidance.Create;
  if Abs(Steer)>0.35 then FExplicitTurnTime:=FExplicitTurnTime+Math.Min(Dt,0.25)
  else FExplicitTurnTime:=0;
  if Turn<>0 then FRoadGuidance.QueueTurn(Turn);
  if not FFreeExplore and(FExplicitTurnTime>0.45)then LeaveRoute;
  if not FFreeExplore and(Turn=0)and(FRoadGuidance.PendingTurn=0)then Exit;
  FRoadRefresh:=FRoadRefresh-Dt;
  if FRoadRefresh<=0 then begin
    FRoadRefresh:=0.2;Roads:=NearbyPeopleRoads(FActiveAvatarAgent.State.WorldPosition,90);
    FRoadGuidance.SetRoads(Roads);
  end;
  P:=FActiveAvatarAgent.State.WorldPosition;
  AcquireDelay:=0;if FFreeExplore then AcquireDelay:=RoadAcquireSeconds;
  Guided:=FRoadGuidance.Step(P,FActiveAvatarAgent.State.ForwardDir,
    FActiveAvatarAgent.State.CurrentSpeed,Steer,Dt,AcquireDelay);
  if not FFreeExplore and FRoadGuidance.TurnTaken then begin
    if RouteTurnFollowsPath(FActiveAvatarAgent.Path,FActiveAvatarAgent.Path.Position,
      FRoadGuidance.SelectedTurnRoad,FRoadGuidance.SelectedTurnDirection)then
      FRoadGuidance.Reset
    else LeaveRoute;
  end;
  if FFreeExplore then begin
    Result:=Guided;
    FActiveAvatarAgent.State.TravelOffRoad:=not FRoadGuidance.OnRoad;
    FActiveAvatarAgent.State.TravelRoadGuided:=FRoadGuidance.Following;
    FActiveAvatarAgent.State.TravelRoadSpeedLimit:=FRoadGuidance.SpeedLimit;
    if(FTravelMode=travelWalk)and FRoadGuidance.Following then
      Result:=Result*Math.Min(1.25,Abs(FActiveAvatarAgent.State.CurrentSpeed)*0.55)/1.8;
  end;
end;

procedure TViewPlay.UpdateRouteReturn(Dt:Single);
var Heading:TVector3;
begin
  if not FRouteExcursion or not HasActiveState or(FRouteReturn=nil)then Exit;
  FExcursionTime:=FExcursionTime+Dt;
  FRouteReturn.Step(FActiveAvatarAgent.Path,FActiveAvatarAgent.State.WorldPosition,
    FActiveAvatarAgent.State.ForwardDir,Dt,True);
  if FLocalBots<>nil then FLocalBots.SetRouteExcursion(True,FRouteReturn.Target);
  if FRouteReturn.Distance>Math.Max(4.0,FActiveAvatarAgent.Path.RoadWidthAt(FRouteReturn.Target)*0.5+1)then
    FLeftRouteCorridor:=True;
  Heading:=FActiveAvatarAgent.Path.FollowDirectionXZ(FRouteReturn.Target);
  if(FExcursionTime>4)and(FLeftRouteCorridor or(FExcursionTime>8))and
    (FActiveAvatarAgent.State.CurrentSpeed>=0.2)and
    RouteReturnAligned(FRouteReturn.Distance,
      TVector3.DotProduct(Heading,FActiveAvatarAgent.State.ForwardDir),FManualSteerIntent,
      (FSteeringIntentHold>0)or(FRoadGuidance.PendingTurn<>0))then
    FReturnDwell:=FReturnDwell+Math.Min(Dt,0.25) else FReturnDwell:=0;
  if FReturnDwell>=RoadAcquireSeconds then ResumeRoute;
end;

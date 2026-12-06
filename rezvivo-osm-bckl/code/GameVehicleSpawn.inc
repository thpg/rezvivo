{ Numerical route construction is owned by GameVehiclePlanner. Only current
  camera/occupancy checks and scene publication run here, on the main thread. }
procedure TVehicleTraffic.CaptureSpawnRequest(out Request:TMotorSpawnRequest);
var I:Integer;
begin
  Request:=Default(TMotorSpawnRequest);
  Request.Foci:=Copy(FFoci);Request.Directions:=Copy(FFocusDirections);
  Request.State.Seed:=FSeed;Request.State.Attempt:=FSpawnAttempt;Request.State.Focus:=FSpawnFocus;
  Request.RecentModels:=FRecentModels;Request.RecentCount:=FRecentCount;
  SetLength(Request.Cars,Length(FCars));
  for I:=0 to High(FCars)do if FCars[I].Active then begin
    Request.Cars[I].Active:=True;Request.Cars[I].Placement:=FCars[I].Placement;
    Request.Cars[I].Distance:=FCars[I].Distance;
    Request.Cars[I].Path:=Copy(FCars[I].Path);
  end;
end;

function TVehicleTraffic.AcceptSpawn(const Candidate:TMotorSpawnCandidate;AllowVisible:Boolean):Boolean;
var I,J,Slot:Integer;Car:TMovingVehicle;P,Dir,Dim:TVector3;Speed,Width,Dist:Single;
begin
  Result:=False;if Length(Candidate.Path)<2 then Exit;Slot:=-1;
  for I:=0 to High(FCars)do if not FCars[I].Active then begin Slot:=I;Break end;
  if Slot<0 then Exit;
  Dim:=VehicleDimensions(Candidate.ModelId);
  SampleMotorPath(Candidate.Path,0,P,Dir,Speed,Width);Dist:=NearestFocus(P);
  { A completed plan is a proposal, never permission to appear or move.
    The camera and lane occupants may have changed while it was computing. }
  if not AllowVisible and((Dist<TrafficSpawnNear)or(Dist>TrafficSpawnFar)or
    not CanIntroduce(P,Dir,Dim))then Exit;
  Car:=FCars[Slot];Car.Handle:=FLanes.RegisterRider(Car);
  FLanes.SetParticipantShape(Car.Handle,tpkVehicle,Dim.Z*0.5,Dim.X*0.5,Dim.Y);
  if not FLanes.CanOccupy(Car.Handle,P,Dir)then begin
    FLanes.UnregisterRider(Car.Handle);Car.Handle:=-1;Exit;
  end;
  Car.Placement:=Default(TTileVehicle);Car.Placement.Seed:=Candidate.Seed;
  Car.Placement.ModelId:=Candidate.ModelId;Car.Placement.ColorId:=(Candidate.Seed shr 16)mod VEHICLE_COLOR_COUNT;
  Car.Path:=Candidate.Path;Inc(Car.PathRevision);Car.Distance:=0;Car.Speed:=Speed;
  Car.Direction:=Dir;Car.Width:=Width;Car.Flow:=Candidate.Flow;Car.SpawnFocus:=Candidate.FocusIndex;
  Car.FlowFocus:=Candidate.FocusPoint;Car.FlowDirection:=Candidate.FocusDirection;Car.FlowWay:=Candidate.FlowWay;
  Car.HeadingRejected:=0;Car.MovementRejected:=0;Car.StopWait:=0;Car.Gate:=0;Car.PassedStop:=-1;
  Car.Offset:=0;Car.TargetOffset:=0;Car.NextPlan:=0;Car.NextExtend:=0;Car.Active:=True;
  Car.Placement.Position:=P;Car.Placement.Yaw:=ArcTan2(Dir.X,Dir.Z);
  FScene.BeginChangesSchedule;
  try
    if Car.VisualModel<>Integer(Car.Placement.ModelId)then
      Car.Visual.Configure(FSceneTemplates[Car.Placement.ModelId],FCatalogue.Rig(Car.Placement.ModelId),Dim);
    Car.VisualModel:=Car.Placement.ModelId;
    Car.Paint.Send(VehicleTone(Car.Placement.ColorId));
    Car.Visual.Reset(Speed);Car.FrameTravel:=0;Car.FrameYaw:=0;
    Car.Visual.PublishPlacement(P,Car.Placement.Yaw);
    Car.Switch.WhichChoice:=0;
  finally FScene.EndChangesSchedule end;
  FLanes.SetRiderPose(Car.Handle,P,Dir,Width,0,Car.Speed);
  Inc(NextVehicleAudioId);if NextVehicleAudioId=0 then Inc(NextVehicleAudioId);
  Car.AudioId:=NextVehicleAudioId;
  for J:=High(FRecentModels)downto 1 do FRecentModels[J]:=FRecentModels[J-1];
  FRecentModels[0]:=Candidate.ModelId;FRecentCount:=Min(Length(FRecentModels),FRecentCount+1);
  Inc(FSpawned);Result:=True;
end;

function TVehicleTraffic.AcceptSpawnPlan(const Plan:TMotorSpawnResult;AllowVisible:Boolean):Boolean;
var I:Integer;
begin
  FSeed:=Plan.State.Seed;FSpawnAttempt:=Plan.State.Attempt;FSpawnFocus:=Plan.State.Focus;
  for I:=0 to High(Plan.Candidates)do if AcceptSpawn(Plan.Candidates[I],AllowVisible)then Exit(True);
  Result:=False;
end;

procedure TVehicleTraffic.ApplyPlanner;
var Job:TMotorPlanJob;Car:TMovingVehicle;I:Integer;Stale:Boolean;
begin
  Job:=FPlanner.Take;if Job=nil then Exit;
  try
    Inc(FPlanCompleted);FPlanMilliseconds:=FPlanMilliseconds+Job.ElapsedMs;
    if(Job.Generation<>FPlannerGeneration)or(Job.RoadRevision<>FNetworkRevision)or not FEnabled then begin
      Inc(FPlanDiscarded);Exit;
    end;
    if Job.ErrorText<>'' then begin
      Inc(FPlanErrors);FPlanError:=Job.ErrorText;FNextSpawn:=FClock+2;Exit;
    end;
    if Job.Kind=mpExtend then begin
      if(Job.Slot<0)or(Job.Slot>High(FCars))then begin Inc(FPlanDiscarded);Exit end;
      Car:=FCars[Job.Slot];
      if not Car.Active or(Car.AudioId<>Job.CarId)or(Car.PathRevision<>Job.PathRevision)then begin
        Inc(FPlanDiscarded);Exit;
      end;
      AcceptExtension(Car,Job.Extension);
    end else begin
      Stale:=Length(Job.Spawn.Foci)<>Length(FFoci);
      if not Stale then for I:=0 to High(FFoci)do
        if RoadDistanceSq(FFoci[I],Job.Spawn.Foci[I])>Sqr(25)then begin Stale:=True;Break end;
      if Stale then begin Inc(FPlanDiscarded);FNextSpawn:=FClock;Exit end;
      if AcceptSpawnPlan(Job.SpawnResult,False)then FNextSpawn:=FClock+0.55
      else FNextSpawn:=FClock+0.2;
    end;
  finally Job.Free end;
end;

function TVehicleTraffic.Spawn(AllowVisible:Boolean):Boolean;
var Job:TMotorPlanJob;Request:TMotorSpawnRequest;Plan:TMotorSpawnResult;Network:TMotorRoadNetwork;
begin
  Result:=False;if Length(FRoads)=0 then Exit;
  if AllowVisible then begin
    { Explicit diagnostic spawn keeps its synchronous contract. The normal
      simulation never constructs or queries a road network on this thread. }
    FPlanner.Cancel;Inc(FPlannerGeneration);CaptureSpawnRequest(Request);Request.AllowVisible:=True;
    Network:=TMotorRoadNetwork.Create(FRoads);
    try Plan:=PlanMotorSpawn(FRoads,Network,Request);Result:=AcceptSpawnPlan(Plan,True);
    finally Network.Free end;
    Exit;
  end;
  if FPlanner.Busy then Exit;
  Job:=TMotorPlanJob.Create;Job.Kind:=mpSpawn;
  Job.Generation:=FPlannerGeneration;Job.RoadRevision:=FNetworkRevision;
  Job.Roads:=Copy(FRoads);CaptureSpawnRequest(Job.Spawn);
  Result:=FPlanner.Submit(Job);
  if Result then Inc(FPlanSubmitted)else Job.Free;
end;

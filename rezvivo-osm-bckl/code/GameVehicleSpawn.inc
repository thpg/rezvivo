{ Numerical route construction is owned by GameVehiclePlanner. Only current
  camera/occupancy checks and scene publication run here, on the main thread. }
procedure TVehicleTraffic.CaptureSpawnRequest(out Request:TMotorSpawnRequest);
var I:Integer;
begin
  Request:=Default(TMotorSpawnRequest);Request.InitialPlacement:=FInitialPlacement;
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
var I,J,Slot:Integer;Car:TMovingVehicle;P,Dir,Dim,Q,PassDir,Center:TVector3;
    Speed,Width,Dist,Radius,Station,Side,HalfW,Lo,Hi:Single;
begin
  Result:=False;if Length(Candidate.Path)<2 then Exit;Slot:=-1;
  for I:=0 to High(FCars)do if not FCars[I].Active then begin Slot:=I;Break end;
  if Slot<0 then Exit;
  Dim:=VehicleDimensions(Candidate.ModelId);
  SampleMotorPath(Candidate.Path,0,P,Dir,Speed,Width);Dist:=NearestFocus(P);
  { A completed plan is a proposal, never permission to appear or move.
    The camera and lane occupants may have changed while it was computing. }
  if not AllowVisible then begin
    if Dist>TrafficSpawnFar then Exit;
    if FInitialPlacement then begin
      if Dist<TrafficStartClearance then Exit;
    end else if (Dist<TrafficSpawnNear)or not CanIntroduce(P,Dir,Dim)then Exit;
  end;
  { A worker may finish after an oncoming gap has been reserved. Do not
    introduce another car into that gap while the overtaker is exposed. }
  for I:=0 to High(FCars)do begin
    Car:=FCars[I];
    if not Car.Active or not Car.CyclePass.Borrowing then Continue;
    if not ProjectMotorPath(Car.Path,P,Car.Distance-Car.Dimensions.Z,Car.CyclePass.SightEnd,
      Station,Side,Q)then Continue;
    if Abs(Q.Y-P.Y)>2 then Continue;
    SampleMotorGeometry(Car.Path,Station,Q,PassDir,Center,HalfW,Lo,Hi);
    if(Abs(TVector3.DotProduct(P-Center,TrafficRight(PassDir)))<HalfW+Dim.X*0.5)and
      (TVector3.DotProduct(PassDir,Dir)< -0.5)then Exit;
  end;
  Car:=FCars[Slot];Car.Handle:=FLanes.RegisterRider(Car);
  FLanes.SetParticipantShape(Car.Handle,tpkVehicle,Dim.Z*0.5,Dim.X*0.5,Dim.Y);
  if not FLanes.CanOccupy(Car.Handle,P,Dir)then begin
    FLanes.UnregisterRider(Car.Handle);Car.Handle:=-1;Exit;
  end;
  Car.Placement:=Default(TTileVehicle);Car.Placement.Seed:=Candidate.Seed;
  Car.Placement.ModelId:=Candidate.ModelId;Car.Placement.ColorId:=(Candidate.Seed shr 16)mod VEHICLE_COLOR_COUNT;
  Car.Dimensions:=Dim;
  Radius:=Dim.Length*0.5+0.35;
  Car.CullRadiusSquared:=Sqr(Radius);
  Car.Path:=Candidate.Path;Inc(Car.PathRevision);Car.Distance:=0;Car.Speed:=Speed;
  Car.Direction:=Dir;Car.Width:=Width;Car.Flow:=Candidate.Flow;Car.SpawnFocus:=Candidate.FocusIndex;
  Car.FlowFocus:=Candidate.FocusPoint;Car.FlowDirection:=Candidate.FocusDirection;Car.FlowWay:=Candidate.FlowWay;
  Car.HeadingRejected:=0;Car.MovementRejected:=0;Car.StopWait:=0;Car.Gate:=0;Car.PassedStop:=-1;
  Car.Offset:=0;Car.TargetOffset:=0;Car.NextPlan:=0;Car.NextExtend:=0;
  Car.CyclePass:=Default(TMotorCyclePass);Car.CyclePass.SpeedLimit:=MaxSpeed;
  Car.TerminalWait:=0;Car.ExtensionFailed:=False;Car.Active:=True;
  Car.Placement.Position:=P;Car.Placement.Yaw:=ArcTan2(Dir.X,Dir.Z);
  FScene.BeginChangesSchedule;
  try
    if Car.VisualModel<>Integer(Car.Placement.ModelId)then
      Car.Visual.Configure(FSceneTemplates[Car.Placement.ModelId],FCatalogue.Rig(Car.Placement.ModelId),Dim);
    Car.VisualModel:=Car.Placement.ModelId;
    Car.Paint.Send(VehicleLivery(Car.Placement.ColorId,Car.Placement.Seed));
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
  Result:=False;
  for I:=0 to High(Plan.Candidates)do if AcceptSpawn(Plan.Candidates[I],AllowVisible)then begin
    Result:=True;
    if AllowVisible or not FInitialPlacement then Exit;
  end;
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
      if Job.Spawn.InitialPlacement<>FInitialPlacement then begin Inc(FPlanDiscarded);Exit end;
      if AcceptSpawnPlan(Job.SpawnResult,False)then begin
        { Recover a sparse neighbourhood after a teleport or a late tile.
          Arrival spacing still applies to every candidate on these retries. }
        if FSpawned-FRemoved<6 then FNextSpawn:=FClock+1.5+(FSeed mod 1001)*0.001
        else FNextSpawn:=FClock+3.5+(FSeed mod 3001)*0.001;
      end else FNextSpawn:=FClock+0.8;
    end;
  finally Job.Free end;
end;

procedure TVehicleTraffic.FinishInitialPlacement;
begin
  if FPlanner.Busy then begin FPlanner.Cancel;Inc(FPlannerGeneration)end;
  FInitialPlacement:=False;
end;

function TVehicleTraffic.PrepareRideStart(const Position,Direction:TVector3):Boolean;
const MaxStartWaitMs=450;
var I:Integer;Completed:QWord;
begin
  { Only the opaque map-loading screen calls this. Live updates always
    restore ordinary frustum and distance checks before consuming a job. }
  Result:=True;
  if not FInitialPlacement then begin
    if FStartDeadline<>0 then Exit;
    for I:=0 to High(FCars)do if FCars[I].Active then Exit;
    FStartDeadline:=GetTickCount64+MaxStartWaitMs;
    FFoci:=[Position];FFocusDirections:=[Direction];
    RefreshRoads;
    if Length(FRoads)=0 then Exit;
    FEnabled:=True;FInitialPlacement:=True;RefreshContacts;
  end;
  Completed:=FPlanCompleted;ApplyPlanner;
  if(FPlanCompleted<>Completed)or(GetTickCount64>=FStartDeadline)then begin
    FinishInitialPlacement;Exit;
  end;
  if not FPlanner.Busy then Spawn(False);
  Result:=False;
end;

function TVehicleTraffic.Spawn(AllowVisible:Boolean):Boolean;
var Job:TMotorPlanJob;Request:TMotorSpawnRequest;Plan:TMotorSpawnResult;Network:TMotorRoadNetwork;
begin
  Result:=False;if Length(FRoads)=0 then Exit;
  if AllowVisible then begin
    { Explicit diagnostic spawn keeps its synchronous contract. The normal
      simulation never constructs or queries a road network on this thread. }
    FPlanner.Cancel;Inc(FPlannerGeneration);CaptureSpawnRequest(Request);Request.AllowVisible:=True;Request.InitialPlacement:=False;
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

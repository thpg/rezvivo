program MotorRoadFlowTests;
{$mode objfpc}{$H+}
{ Independent geographic/topological flow oracles. Prepare now; run after GO. }
uses SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dOsmData,
  Osm3dVehicleData,Osm3dRoadTraffic,Osm3dTravelRoads,GameMotorRoads,GameVehiclePlanner;
var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
function Road(const A,B:TVector3;NA,NB:Int64):TTravelRoad;
begin
  Result:=Default(TTravelRoad);Result.A:=A;Result.B:=B;Result.Width:=8;Result.WayId:=NA*100+NB;
  Result.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_HEIGHT_VALID;
  Result.Traffic.NodeA:=NA;Result.Traffic.NodeB:=NB;
  Result.Traffic.ForwardLanes:=2;Result.Traffic.SpeedLimit:=50/3.6;
end;
procedure GeographicSides;
var Proj:TLocalProjection;R:TTravelRoad;South,North,Center,East,ForwardP,ReverseP:TVector3;
  I:Integer;
begin
  Proj:=TLocalProjection.Create(TLatLon.Make(55,37));
  try
    South:=Proj.Project(TLatLon.Make(54.999,37));North:=Proj.Project(TLatLon.Make(55.001,37));
    Center:=Proj.Project(TLatLon.Make(55,37));East:=Proj.Project(TLatLon.Make(55,37.001));
    Check((North.Z>South.Z)and(East.X<Center.X),'independent geography establishes north/east axes');
    R:=Road(South,North,1,2);R.Traffic.ForwardLanes:=1;R.Traffic.BackwardLanes:=1;
    R.Traffic.Flags:=R.Traffic.Flags or TRAFFIC_BACKWARD;
    for I:=0 to 1 do begin
      if I=1 then R.Traffic.Flags:=R.Traffic.Flags or TRAFFIC_LEFT_HAND;
      ForwardP:=MotorLanePoint(R,False,0.5);ReverseP:=MotorLanePoint(R,True,0.5);
      if I=0 then begin
        Check(ForwardP.X<Center.X-1,'RHT northbound is geographically east of centre');
        Check(ReverseP.X>Center.X+1,'RHT southbound is geographically west of centre');
      end else begin
        Check(ForwardP.X>Center.X+1,'LHT northbound is geographically west of centre');
        Check(ReverseP.X<Center.X-1,'LHT southbound is geographically east of centre');
      end;
      Check(Abs(ForwardP.Z-Center.Z)<0.01,'lateral lane placement does not change station');
    end;
    R:=Road(North,South,2,1);R.Traffic.ForwardLanes:=1;R.Traffic.BackwardLanes:=1;
    R.Traffic.Flags:=R.Traffic.Flags or TRAFFIC_BACKWARD;
    ReverseP:=MotorLanePoint(R,True,0.5);
    Check(ReverseP.X<Center.X-1,'reversed OSM way keeps northbound on same RHT side');
  finally Proj.Free end;
end;
procedure Junctions;
var R:TTravelRoads;P:TMotorPath;N:TMotorRoadNetwork;I,Seed:Integer;Tail:TVector3;
begin
  { South approach to a cross: only actual outgoing road arms are legal. }
  SetLength(R,4);R[0]:=Road(Vector3(0,0,-200),Vector3(0,0,0),1,2);
  R[1]:=Road(Vector3(0,0,0),Vector3(0,0,200),2,3);
  R[2]:=Road(Vector3(0,0,0),Vector3(-200,0,0),2,4);
  R[3]:=Road(Vector3(0,0,0),Vector3(200,0,0),2,5);
  N:=TMotorRoadNetwork.Create(R);
  try
    for Seed:=1 to 20 do begin
      P:=N.Build(0,False,0,Seed,0);Check(Length(P)>2,'cross junction creates through path');
      Tail:=P[High(P)].Position;
      Check((Tail.Z>190)or(Abs(Tail.X)>190),'cross reaches one real outgoing arm');
      Check(Tail.Z> -5,'cross never reverses onto incoming south arm');
      for I:=1 to High(P)do Check((P[I].Position-P[I-1].Position).Length<250,'no disconnected junction teleport');
    end;
  finally N.Free end;
  { Remove north continuation: a T must use east or west, not invent a U-turn. }
  R[1]:=R[3];SetLength(R,3);N:=TMotorRoadNetwork.Create(R);
  try
    for Seed:=1 to 20 do begin
      P:=N.Build(0,False,0,Seed,0);Tail:=P[High(P)].Position;
      Check((Abs(Tail.X)>190)and(Abs(Tail.Z)<5),'T junction follows a real lateral arm');
      Check(Tail.Z> -5,'T junction does not reverse incoming lane');
    end;
  finally N.Free end;
  { Divided carriageways and a geometrically crossing road have distinct IDs. }
  SetLength(R,5);R[0]:=Road(Vector3(-4,0,-100),Vector3(-4,0,0),10,11);
  R[1]:=Road(Vector3(-4,0,0),Vector3(-4,0,100),11,12);
  R[2]:=Road(Vector3(4,0,100),Vector3(4,0,0),20,21);
  R[3]:=Road(Vector3(4,0,0),Vector3(4,0,-100),21,22);
  R[4]:=Road(Vector3(-100,0,0),Vector3(100,0,0),30,31);
  N:=TMotorRoadNetwork.Create(R);
  try P:=N.Build(0,False,0,42,0);
    Writeln('divided path points=',Length(P),' tail=',P[High(P)].Position.X:0:6,',',P[High(P)].Position.Z:0:6);
    { The final disconnected node now stops the complete body before its cap. }
    Check((100-P[High(P)].Position.Z>=VehicleDimensions(0).Z*0.5)and
      (100-P[High(P)].Position.Z<=VehicleDimensions(0).Z*0.5+1),
      'divided intersection reaches connected terminal with safe body clearance');
    for I:=0 to High(P)do Check(P[I].Position.X<0,'no jump across median or unconnected crossing');
    Check(Length(N.Build(0,True,0,42,0))=0,'divided one-way cannot be used backwards');
  finally N.Free end;
end;
procedure AsymmetricLaneBounds;
var Roads:TTravelRoads;P:TMotorPath;I,J:Integer;Lo,Hi,Shift,LowX,HighX,HalfWidth:Single;
  Center,Dim:TVector3;
begin
  SetLength(Roads,1);Roads[0]:=Road(Vector3(0,0,-200),Vector3(0,0,200),1,2);
  Roads[0].Width:=12;Roads[0].Traffic.ForwardLanes:=2;Roads[0].Traffic.BackwardLanes:=1;
  Roads[0].Traffic.Flags:=Roads[0].Traffic.Flags or TRAFFIC_BACKWARD;
  Dim:=VehicleDimensions(0);HalfWidth:=Dim.X*0.5;
  for I:=0 to 1 do begin
    if I=1 then Roads[0].Traffic.Flags:=Roads[0].Traffic.Flags or TRAFFIC_LEFT_HAND;
    P:=BuildMotorPath(Roads,0,False,0,1,0);
    Check(Length(P)>=2,'asymmetric two-way lane creates path');
    MotorPathBounds(P,100,Lo,Hi);Center:=MotorLanePoint(Roads[0],False,0.25);
    { Two northbound lanes occupy eight metres of a twelve metre road.
      Geographic east is -X; RHT allocates [-6,+2], LHT [-2,+6]. }
    if I=0 then begin LowX:=-6;HighX:=2 end else begin LowX:=-2;HighX:=6 end;
    for J:=0 to 1 do begin
      Shift:=Lo;if J=1 then Shift:=Hi;
      Check((Center.X-Shift-HalfWidth>=LowX-0.001)and
        (Center.X-Shift+HalfWidth<=HighX+0.001),'entire body at lane-bound extremes remains in directed carriageway');
    end;
  end;
end;
procedure TaggedSpeeds;
var Tags:TOSMTags;Info:TTrafficRoadInfo;R:TTravelRoads;P:TMotorPath;
  V,D:TVector3;S,W:Single;I:Integer;TurnSlows:Boolean;
begin
  Tags:=TOSMTags.Create;
  try
    Tags.Add('highway','primary');Tags.Add('maxspeed','50');Info:=ParseRoadTraffic(Tags,2,0);
    Check(Abs(Info.SpeedLimit-50/3.6)<0.0001,'maxspeed50 means13.889mps');
    Tags.Add('maxspeed','30 mph');Info:=ParseRoadTraffic(Tags,2,0);
    Check(Abs(Info.SpeedLimit-13.4112)<0.0001,'mph speed unit conversion');
    Tags.Add('maxspeed','90');Info:=ParseRoadTraffic(Tags,2,0);
    Check(Abs(Info.SpeedLimit-25)<0.0001,'90kmh is25mps');
  finally Tags.Free end;
  SetLength(R,2);R[0]:=Road(Vector3(0,0,-200),Vector3(0,0,0),1,2);
  R[1]:=Road(Vector3(0,0,0),Vector3(-1000,0,0),2,3);
  P:=BuildMotorPath(R,0,False,0,1729,0);TurnSlows:=False;
  for I:=1 to High(P)-1 do if P[I].Speed<8 then TurnSlows:=True;
  Check(TurnSlows,'right-angle junction has local turn speed constraint');
  SampleMotorPath(P,450,V,D,S,W);
  Check(V.X< -200,'speed oracle samples long straight after turn, not the junction');
  Check(S>10,'turn cap must not persist across entire following straight');
  Check(Abs(S-50/3.6)<0.001,'straight after turn restores tagged road speed');
end;
procedure GeometrySamplerParity;
var Roads:TTravelRoads;Path:TMotorPath;I,J,K:Integer;At,Speed,Width,Half,OldHalf,Lo,Hi,OldLo,OldHi:Single;
  P,D,C,OldP,OldD,OldC:TVector3;
  procedure AtDistance(const Distance:Single);
  begin
    SampleMotorPath(Path,Distance,OldP,OldD,Speed,Width);
    SampleMotorCorridor(Path,Distance,OldC,OldHalf);
    MotorPathBounds(Path,Distance,OldLo,OldHi);
    SampleMotorGeometry(Path,Distance,P,D,C,Half,Lo,Hi);
    Check(CompareMem(@P,@OldP,SizeOf(P)),'geometry position byteexact old sampler');
    Check(CompareMem(@D,@OldD,SizeOf(D)),'geometry direction byteexact old sampler');
    Check(CompareMem(@C,@OldC,SizeOf(C)),'geometry corridor byteexact old sampler');
    Check(CompareMem(@Half,@OldHalf,SizeOf(Half)),'geometry halfwidth byteexact old sampler');
    Check(CompareMem(@Lo,@OldLo,SizeOf(Lo))and CompareMem(@Hi,@OldHi,SizeOf(Hi)),
      'geometry lane bounds byteexact old sampler');
    Check(not IsNan(P.X)and not IsInfinite(P.X)and not IsNan(Half),'geometry finite');
  end;
begin
  Path:=nil;AtDistance(0);SetLength(Path,1);AtDistance(100);
  SetLength(Roads,4);
  Roads[0]:=Road(Vector3(0,0,-400),Vector3(0,0,0),1,2);
  Roads[1]:=Road(Vector3(0,0,0),Vector3(-300,1,0),2,3);
  Roads[2]:=Road(Vector3(-300,1,0),Vector3(-300,2,500),3,4);
  Roads[3]:=Road(Vector3(-300,2,500),Vector3(700,3,500),4,5);
  for I:=0 to High(Roads)do Roads[I].Width:=8+I;
  for I:=1 to 12 do begin
    Path:=BuildMotorPath(Roads,0,False,0,I,0);
    Check(Length(Path)>2,'sampler sedan fixture contains segments seed='+IntToStr(I));
    for J:=0 to High(Path)do for K:=-2 to 3 do begin
      At:=Path[J].Distance;
      case K of -2:At:=At-18.001;-1:At:=At-18;0:At:=At-0.001;
        1:At:=At;2:At:=At+0.001;3:At:=At+18 end;
      AtDistance(At);
    end;
    for J:=0 to 200 do AtDistance(Path[High(Path)].Distance*J/200);
    AtDistance(-100);AtDistance(Path[High(Path)].Distance+100);
  end;
end;

procedure ArrivalSpacing(TwoWay:Boolean);
var Roads:TTravelRoads;Network:TMotorRoadNetwork;Request:TMotorSpawnRequest;
  Plan:TMotorSpawnResult;Candidate:TMotorSpawnCandidate;
  I,J,K,N,Attempt,Stream:Integer;Focus,Direction:TVector3;
  Distance,Seconds,Other,Gap,Speed,Width:Single;
  Streams:array[0..7]of Integer;
begin
  SetLength(Roads,36);
  for I:=0 to High(Roads)do begin
    Roads[I]:=Road(Vector3(0,0,I*100),Vector3(0,0,(I+1)*100),I+1,I+2);
    Roads[I].WayId:=42;Roads[I].Width:=12;
    if TwoWay then begin
      Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags or TRAFFIC_BACKWARD;
      Roads[I].Traffic.BackwardLanes:=1;
    end;
  end;
  Focus:=Vector3(0,0,1750);
  Request:=Default(TMotorSpawnRequest);Request.Foci:=[Focus];Request.Directions:=[Vector3(0,0,1)];
  Request.State.Seed:=1729;SetLength(Request.Cars,Length(Streams));N:=0;
  Network:=TMotorRoadNetwork.Create(Roads);
  try
    for Attempt:=1 to 64 do begin
      { Move established cars downstream so a new plan must use current
        stations and can reuse arrival slots after the preceding car passed. }
      for J:=0 to N-1 do begin
        Request.Cars[J].Distance:=Request.Cars[J].Distance+25;
        SampleMotorPath(Request.Cars[J].Path,Request.Cars[J].Distance,
          Request.Cars[J].Placement.Position,Direction,Speed,Width);
      end;
      Request.InitialPlacement:=N<4;
      Plan:=PlanMotorSpawn(Roads,Network,Request);Request.State:=Plan.State;
      if Length(Plan.Candidates)=0 then Continue;
      if Plan.Candidates[0].Flow=2 then Continue; { Local routes may avoid the focus. }
      for K:=0 to High(Plan.Candidates)do begin
        Candidate:=Plan.Candidates[K];Stream:=Candidate.Flow;
        Check((Stream=0)or(TwoWay and(Stream=1)),'illegal stream on straight road');
        Distance:=Abs(Candidate.Path[0].Position.Z-Focus.Z);
        Seconds:=Distance/Roads[0].Traffic.SpeedLimit;
        if not Request.InitialPlacement then Check(Distance>=TrafficSpawnNear-1,'live entry inside clearance');
        for J:=0 to N-1 do begin
          Other:=(Focus.Z-Request.Cars[J].Placement.Position.Z)/Roads[0].Traffic.SpeedLimit;
          if Streams[J]=1 then Other:=-Other;
          if Streams[J]=Stream then Gap:=TrafficFollowingHeadway else Gap:=TrafficOpposingHeadway;
          Check(Abs(Seconds-Other)>=Gap-0.02,'conflicting arrival proposed on straight road');
        end;
      end;
      Candidate:=Plan.Candidates[0];
      if N=0 then Check(Abs(Candidate.Path[0].Position.Z-Focus.Z)<TrafficSpawnNear,'empty start has no nearby car');
      Request.Cars[N].Path:=Candidate.Path;Request.Cars[N].Active:=True;
      Request.Cars[N].Placement.Position:=Candidate.Path[0].Position;Streams[N]:=Candidate.Flow;Inc(N);
      if N=Length(Streams)then Break;
    end;
    Check(N=Length(Streams),'spaced flow stopped replenishing');
  finally Network.Free end;
end;

procedure PlannerWorkerContracts;
var Roads,Changed:TTravelRoads;Request:TMotorSpawnRequest;Direct,Again:TMotorSpawnResult;
  N:TMotorRoadNetwork;Worker:TMotorPlanWorker;Job,Done:TMotorPlanJob;
  Path,Extension:TMotorPath;I,J:Integer;Started:QWord;
  procedure SamePath(const A,B:TMotorPath);
  var K:Integer;
  begin
    Check(Length(A)=Length(B),'worker path point count');
    for K:=0 to High(A)do begin
      Check(CompareMem(@A[K].Position,@B[K].Position,SizeOf(TVector3)),'worker exact position');
      Check(CompareMem(@A[K].RoadCenter,@B[K].RoadCenter,SizeOf(TVector3)),'worker exact centre');
      Check((A[K].Distance=B[K].Distance)and(A[K].Speed=B[K].Speed)and
        (A[K].Width=B[K].Width)and(A[K].MinOffset=B[K].MinOffset)and
        (A[K].MaxOffset=B[K].MaxOffset),'worker exact scalar geometry');
      Check((A[K].Junction=B[K].Junction)and(A[K].Signal=B[K].Signal)and
        (A[K].Stop=B[K].Stop)and(A[K].ResumeWay=B[K].ResumeWay)and
        (A[K].ResumeA=B[K].ResumeA)and(A[K].ResumeB=B[K].ResumeB)and
        (A[K].ResumeT=B[K].ResumeT)and(A[K].ResumeReverse=B[K].ResumeReverse)and(A[K].ResumeLane=B[K].ResumeLane),
        'worker exact topology and continuation');
    end;
  end;
  procedure SameSpawn(const A,B:TMotorSpawnResult);
  var K:Integer;
  begin
    Check((A.State.Seed=B.State.Seed)and(A.State.Attempt=B.State.Attempt)and
      (A.State.Focus=B.State.Focus),'pure planner exact output state');
    Check(Length(A.Candidates)=Length(B.Candidates),'pure planner candidate count');
    for K:=0 to High(A.Candidates)do begin
      Check((A.Candidates[K].ModelId=B.Candidates[K].ModelId)and
        (A.Candidates[K].Seed=B.Candidates[K].Seed)and(A.Candidates[K].Flow=B.Candidates[K].Flow)and
        (A.Candidates[K].FocusIndex=B.Candidates[K].FocusIndex)and
        (A.Candidates[K].FlowWay=B.Candidates[K].FlowWay),'pure planner candidate identity');
      Check(CompareMem(@A.Candidates[K].FocusPoint,@B.Candidates[K].FocusPoint,SizeOf(TVector3))and
        CompareMem(@A.Candidates[K].FocusDirection,@B.Candidates[K].FocusDirection,SizeOf(TVector3)),
        'pure planner focus exact');
      SamePath(A.Candidates[K].Path,B.Candidates[K].Path);
    end;
  end;
  function NewJob(const Revision:QWord):TMotorPlanJob;
  begin
    Result:=TMotorPlanJob.Create;Result.Kind:=mpSpawn;Result.Roads:=Copy(Roads);
    Result.Spawn:=Request;Result.Generation:=QWord($100000001)+Revision;
    Result.RoadRevision:=Revision;Result.CarId:=QWord($200000002)+Revision;
    Result.PathRevision:=QWord($300000003)+Revision;Result.Slot:=17;
  end;
  function AwaitJob:TMotorPlanJob;
  var T:QWord;
  begin
    T:=GetTickCount64;Result:=nil;
    repeat Result:=Worker.Take;if Result<>nil then Break;Sleep(1) until GetTickCount64-T>10000;
    Check(Result<>nil,'bounded worker completion');Check(Result.ErrorText='','worker no error');
    Check(not IsNan(Result.ElapsedMs)and(Result.ElapsedMs>=0),'worker finite elapsed');
  end;
  procedure Identity(const A:TMotorPlanJob;const Revision:QWord);
  begin
    Check((A.Generation=QWord($100000001)+Revision)and(A.RoadRevision=Revision)and
      (A.CarId=QWord($200000002)+Revision)and(A.PathRevision=QWord($300000003)+Revision)and
      (A.Slot=17),'generation roads car path slot identity metadata preserved');
  end;
begin
  SetLength(Roads,32);
  for I:=0 to High(Roads)do begin
    Roads[I]:=Road(Vector3(0,0,I*200),Vector3(0,0,(I+1)*200),I+1,I+2);
    Roads[I].Width:=12;Roads[I].Traffic.BackwardLanes:=2;
    Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags or TRAFFIC_BACKWARD;
  end;
  Request:=Default(TMotorSpawnRequest);SetLength(Request.Foci,1);SetLength(Request.Directions,1);
  Request.Foci[0]:=Vector3(0,0,1600);Request.Directions[0]:=Vector3(0,0,1);
  Request.State.Seed:=1729;Request.AllowVisible:=False;
  N:=TMotorRoadNetwork.Create(Roads);
  try
    Direct:=PlanMotorSpawn(Roads,N,Request);Again:=PlanMotorSpawn(Roads,N,Request);SameSpawn(Direct,Again);
    Check((Length(Direct.Candidates)>0)and(Length(Direct.Candidates)<=8),'bounded nonempty spawn proposals');
    Path:=N.Build(0,False,0,123,0);Extension:=N.ContinuePath(Path,123,0);
    Check(Length(Extension)>1,'extension fixture has actual continuation');
  finally N.Free end;
  Worker:=TMotorPlanWorker.Create;
  try
    Job:=NewJob(1);Check(Worker.Submit(Job),'spawn accepted');
    Done:=AwaitJob;
    try Identity(Done,1);SameSpawn(Direct,Done.SpawnResult)finally Done.Free end;
    Check(not Worker.Busy,'worker released after take');
    Job:=NewJob(1);Job.Kind:=mpExtend;Job.Path:=Copy(Path);Job.Seed:=123;Job.ModelId:=0;
    Check(Worker.Submit(Job),'extension accepted');Done:=AwaitJob;
    try Identity(Done,1);SamePath(Extension,Done.Extension)finally Done.Free end;
    Changed:=Copy(Roads);for I:=0 to High(Changed)do begin
      Changed[I].A.Y:=10;Changed[I].B.Y:=10;
    end;
    Request.Foci[0].Y:=10;N:=TMotorRoadNetwork.Create(Changed);
    try Again:=PlanMotorSpawn(Changed,N,Request)finally N.Free end;
    Check(Length(Again.Candidates)>0,'replacement network proposal nonempty');
    Job:=NewJob(2);Job.Roads:=Changed;Check(Worker.Submit(Job),'new road revision accepted');Done:=AwaitJob;
    try Identity(Done,2);SameSpawn(Again,Done.SpawnResult)finally Done.Free end;
    for I:=1 to 12 do begin
      Job:=NewJob(100+I);Check(Worker.Submit(Job),'cancellation job accepted');
      if I mod 2=0 then begin
        Started:=GetTickCount64;
        while Worker.Busy and(GetTickCount64-Started<10)do Sleep(1);
      end;
      Worker.Cancel;Started:=GetTickCount64;
      while Worker.Busy and(GetTickCount64-Started<10000)do Sleep(1);
      Check(not Worker.Busy,'cancelled job drains in bounded time');
      Done:=Worker.Take;Check(Done=nil,'cancel removes pending completed or in-flight result');Done.Free;
      Job:=NewJob(200+I);Check(Worker.Submit(Job),'resubmit after cancellation');Done:=AwaitJob;
      try Identity(Done,200+I)finally Done.Free end;
    end;
  finally Worker.Free end;
  for J:=0 to 2 do begin
    Worker:=TMotorPlanWorker.Create;Job:=NewJob(300+J);
    Check(Worker.Submit(Job),'destroy-busy accepted');Started:=GetTickCount64;Worker.Free;
    Check(GetTickCount64-Started<10000,'destroy busy joins without dangling result');
  end;
end;
begin
  try GeographicSides;AsymmetricLaneBounds;Junctions;TaggedSpeeds;GeometrySamplerParity;
    ArrivalSpacing(False);ArrivalSpacing(True);PlannerWorkerContracts;Writeln('PASS MotorRoadFlowTests checks=',Checks);
  except on E:Exception do begin Writeln(StdErr,'FAIL ',E.Message);Halt(1) end end;
end.

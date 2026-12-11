unit GameVehiclePlanner;
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses SysUtils,CastleVectors,GameMotorRoads,Osm3dTravelRoads,Osm3dVehicleData
  {$ifndef CASTLE_WEBGL},Classes,SyncObjs{$endif};
const
  TrafficSpawnNear=90;TrafficSpawnFar=750;TrafficRetireFar=800;
  TrafficStartClearance=30;TrafficInitialCars=8;
  TrafficFollowingHeadway=8.0;TrafficOpposingHeadway=3.0;
type
  TMotorFoci=array of TVector3;
  TMotorSpawnCar=record
    Active:Boolean;
    Placement:TTileVehicle;
    Path:TMotorPath;
    Distance:Single;
  end;
  TMotorSpawnState=record
    Seed,Attempt:LongWord;
    Focus:Integer;
  end;
  TMotorSpawnRequest=record
    Foci,Directions:TMotorFoci;
    Cars:array of TMotorSpawnCar;
    State:TMotorSpawnState;
    RecentModels:array[0..5]of LongWord;
    RecentCount:Integer;
    AllowVisible,InitialPlacement:Boolean;
  end;
  TMotorSpawnCandidate=record
    Path:TMotorPath;
    ModelId,Seed:LongWord;
    Flow,FocusIndex:Integer;
    FocusPoint,FocusDirection:TVector3;
    FlowWay:Int64;
  end;
  TMotorSpawnResult=record
    State:TMotorSpawnState;
    Candidates:array of TMotorSpawnCandidate;
  end;
  TMotorPlanKind=(mpSpawn,mpExtend);
  TMotorPlanJob=class
  private
    Epoch:QWord;
  public
    Kind:TMotorPlanKind;
    Generation,RoadRevision,CarId,PathRevision:QWord;
    Roads:TTravelRoads;
    Spawn:TMotorSpawnRequest;
    SpawnResult:TMotorSpawnResult;
    Slot:Integer;
    Path,Extension:TMotorPath;
    Seed,ModelId:LongWord;
    ErrorText:string;
    ElapsedMs:Double;
  end;
  { One bounded in-flight job, one privately owned road network. Neither
    borrowed scenes/tiles nor lane-manager callbacks can enter this worker. }
  TMotorPlanWorker=class({$ifdef CASTLE_WEBGL}TObject{$else}TThread{$endif})
  private
    {$ifndef CASTLE_WEBGL}
    FLock:TCriticalSection;
    FWake:TEvent;
    FWorking:Boolean;
    FPending:TMotorPlanJob;
    {$endif}
    FCompleted:TMotorPlanJob;
    FEpoch,FNetworkRevision:QWord;
    FNetwork:TMotorRoadNetwork;
    procedure Process(Job:TMotorPlanJob);
  protected
    {$ifndef CASTLE_WEBGL}procedure Execute;override;{$endif}
  public
    constructor Create;
    destructor Destroy;override;
    function Busy:Boolean;
    { True transfers ownership. False leaves it with the caller. }
    function Submit(Job:TMotorPlanJob):Boolean;
    function Take:TMotorPlanJob;
    procedure Cancel;
    function Threaded:Boolean;
  end;
function PlanMotorSpawn(const FRoads:TTravelRoads;FNetwork:TMotorRoadNetwork;
  const Request:TMotorSpawnRequest):TMotorSpawnResult;
implementation
uses Math,CastleTimeUtils;
function PlanMotorSpawn(const FRoads:TTravelRoads;FNetwork:TMotorRoadNetwork;
  const Request:TMotorSpawnRequest):TMotorSpawnResult;
var I,J,K,Index,FocusIndex,Count,BestCount,FocusRoad,Flow,Category,TryFocus,Chosen,Repeats:Integer;
  Counts,Targets:array[0..2]of Integer;
  Tried:array[0..15]of Integer;
  Rev,FocusReverse,ForwardLegal,ReverseLegal,WasTried,OverlapsArrival:Boolean;
  P,Dir,Dim,FocusPoint,FocusDir,Q,Hint,Anchor:TVector3;
  Dist,Speed,Width,NearDistance,T,FocusT,StartT,Len,EntryDistance,Score,BestScore:Single;
  Candidate:TMotorSpawnCandidate;Path:TMotorPath;ModelId:LongWord;N:Integer;
  Arrivals:array of record Flow:Integer;Seconds:Single end;
  CandidateTimes:array[0..7]of Single;
  ArrivalCount:Integer;Arrival,Gap,Clearance:Single;
  function NearestFocus(const P:TVector3):Single;
  var A:Integer;
  begin
    Result:=1e30;for A:=0 to High(Request.Foci)do Result:=Min(Result,RoadDistanceSq(P,Request.Foci[A]));
    Result:=Sqrt(Result);
  end;
  function StreamAtFocus(const Candidate:TMotorPath;FromDistance:Single;out Seconds:Single):Integer;
  var A:Integer;V,C:TVector3;U,L2,Error,Best,Along,AtDistance,Station,Lo,Hi,Span:Single;
  begin
    Result:=2;Seconds:=0;Station:=0;Best:=Sqr(Max(8,FRoads[FocusRoad].Width*0.5+3));Along:=0;
    for A:=0 to High(Candidate)-1 do begin
      if Candidate[A+1].Distance<FromDistance-80 then Continue;
      V:=Candidate[A+1].Position-Candidate[A].Position;V.Y:=0;L2:=V.LengthSqr;
      if L2<0.01 then Continue;
      U:=EnsureRange(TVector3.DotProduct(FocusPoint-Candidate[A].Position,V)/L2,0,1);
      C:=Candidate[A].Position+(Candidate[A+1].Position-Candidate[A].Position)*U;Error:=RoadDistanceSq(FocusPoint,C);
      AtDistance:=Candidate[A].Distance+(Candidate[A+1].Distance-Candidate[A].Distance)*U;
      if(Error<Best)and(AtDistance>=FromDistance-80)and
        (AtDistance>=TrafficStartClearance)and(Candidate[High(Candidate)].Distance-AtDistance>=60)and
        (Abs(C.Y-FocusPoint.Y)<3)then begin
        Best:=Error;Station:=AtDistance;Along:=TVector3.DotProduct(V/Sqrt(L2),FocusDir);
        if Along>0.55 then Result:=0 else if Along< -0.55 then Result:=1 else Result:=2;
      end;
    end;
    if Result=2 then Exit;
    { Free-flow time along the actual lane, including slower turns. A car
      just past the focus has a negative time and still protects its gap. }
    Lo:=Min(FromDistance,Station);Hi:=Max(FromDistance,Station);
    for A:=0 to High(Candidate)-1 do begin
      if Candidate[A].Distance>=Hi then Break;
      Span:=Min(Hi,Candidate[A+1].Distance)-Max(Lo,Candidate[A].Distance);
      if Span>0 then Seconds:=Seconds+Span/Max(2.5,Candidate[A].Speed);
    end;
    if Station<FromDistance then Seconds:=-Seconds;
  end;
  function ServesThroughRoad:Boolean;
  var Probe:TMotorPath;R:Integer;Seconds:Single;
  begin
    Result:=False;
    for R:=0 to 1 do begin
      Probe:=FNetwork.BuildApproach(FocusRoad,R<>0,FocusT,120,Request.State.Seed,0);
      if(Length(Probe)>1)and(StreamAtFocus(Probe,0,Seconds)<2)and
        (NearestFocus(Probe[High(Probe)].Position)>=TrafficSpawnNear)then Exit(True);
    end;
  end;
begin
  Result:=Default(TMotorSpawnResult);Result.State:=Request.State;
  if(Length(FRoads)=0)or(FNetwork=nil)or(Length(Request.Foci)=0)then Exit;
  FocusIndex:=-1;BestCount:=MaxInt;
  for I:=0 to High(Request.Foci)do begin
    Index:=(Result.State.Focus+I)mod Length(Request.Foci);Count:=0;
    for J:=0 to High(Request.Cars)do if Request.Cars[J].Active and
      (RoadDistanceSq(Request.Cars[J].Placement.Position,Request.Foci[Index])<Sqr(TrafficRetireFar))then Inc(Count);
    if Count<BestCount then begin BestCount:=Count;FocusIndex:=Index end;
  end;
  if FocusIndex<0 then Exit;Result.State.Focus:=(FocusIndex+1)mod Length(Request.Foci);
  Anchor:=Request.Foci[FocusIndex];FocusPoint:=Anchor;FocusDir:=Vector3(0,0,1);FocusRoad:=-1;NearDistance:=1e30;
  for I:=0 to High(FRoads)do begin
    Q:=RoadProjection(FocusPoint,FRoads[I],T);Dist:=RoadDistanceSq(FocusPoint,Q);
    if Dist<NearDistance then begin NearDistance:=Dist;FocusRoad:=I end;
  end;
  Hint:=Vector3(0,0,0);
  if FocusIndex<Length(Request.Directions)then Hint:=Request.Directions[FocusIndex];Hint.Y:=0;
  if Hint.LengthSqr>0.0001 then Hint:=Hint.Normalize;
  NearDistance:=Sqrt(NearDistance);Chosen:=-1;
  { A rider can start in a courtyard/service dead end. Use the nearest
    connected through street, not a procession ending at the rider's feet. }
  for TryFocus:=0 to High(Tried)do begin
    BestScore:=1e30;Index:=-1;
    for I:=0 to High(FRoads)do begin
      WasTried:=False;for J:=0 to TryFocus-1 do if Tried[J]=I then WasTried:=True;
      if WasTried then Continue;
      Q:=RoadProjection(Anchor,FRoads[I],T);Dist:=Sqrt(RoadDistanceSq(Anchor,Q));
      if Dist>NearDistance+150 then Continue;
      Dir:=FRoads[I].B-FRoads[I].A;Dir.Y:=0;Dir:=Dir.Normalize;
      Score:=Dist+10*(1-Abs(TVector3.DotProduct(Dir,Hint)));
      { Traffic is concentrated on a nearby through street, not a tight
        courtyard simply because the rider starts a few metres closer to it. }
      Score:=Score+Max(0,5.5-FRoads[I].Width)*24+
        Max(0,8.33-FRoads[I].Traffic.SpeedLimit)*12;
      if Score<BestScore then begin BestScore:=Score;Index:=I end;
    end;
    if Index<0 then Break;Tried[TryFocus]:=Index;FocusRoad:=Index;
    FocusPoint:=RoadProjection(Anchor,FRoads[FocusRoad],FocusT);
    FocusDir:=FRoads[FocusRoad].B-FRoads[FocusRoad].A;FocusDir.Y:=0;FocusDir:=FocusDir.Normalize;
    FocusReverse:=TVector3.DotProduct(FocusDir,Hint)<0;if FocusReverse then FocusDir:=-FocusDir;
    if Request.AllowVisible or ServesThroughRoad then begin Chosen:=Index;Break end;
  end;
  if Chosen<0 then Exit;
  ForwardLegal:=MotorRoadUsable(FRoads[FocusRoad],FocusReverse);
  ReverseLegal:=MotorRoadUsable(FRoads[FocusRoad],not FocusReverse);
  Counts[0]:=0;Counts[1]:=0;Counts[2]:=0;
  ArrivalCount:=0;SetLength(Arrivals,Length(Request.Cars));
  if Request.InitialPlacement then Clearance:=TrafficStartClearance else Clearance:=TrafficSpawnNear;
  for I:=0 to High(Request.Cars)do if Request.Cars[I].Active and
    (RoadDistanceSq(Request.Cars[I].Placement.Position,FocusPoint)<Sqr(TrafficRetireFar))then
    begin
      Flow:=StreamAtFocus(Request.Cars[I].Path,Request.Cars[I].Distance,Arrival);
      Inc(Counts[Flow]);
      if (Flow<2)and(Arrival> -TrafficFollowingHeadway)then begin
        Arrivals[ArrivalCount].Flow:=Flow;Arrivals[ArrivalCount].Seconds:=Arrival;Inc(ArrivalCount);
      end;
    end;
  Targets[0]:=8;Targets[1]:=8;Targets[2]:=4;
  if not ForwardLegal then begin Targets[0]:=0;Targets[1]:=16 end;
  if not ReverseLegal then begin Targets[1]:=0;Targets[0]:=16 end;
  { Independent budgets: even an impossible/visible approach cannot fill
    all twenty slots with perpendicular cars. On one-way roads transfer the
    directional budget to the legal stream, not to cross traffic. }
  Inc(Result.State.Attempt);Category:=Integer(Result.State.Attempt mod 5);
  if Category=4 then Category:=2 else Category:=Category mod 2;
  if Request.InitialPlacement then Category:=Integer(Result.State.Attempt mod 2);
  if Counts[Category]>=Targets[Category]then begin
    Category:=-1;BestScore:=-1;
    for I:=0 to 2 do if(Targets[I]>0)and(Counts[I]<Targets[I])then begin
      Score:=(Targets[I]-Counts[I])/Targets[I];
      if Score>BestScore then begin BestScore:=Score;Category:=I end;
    end;
  end;
  if(Category<0)and not Request.AllowVisible then Exit;
  if Request.AllowVisible then Category:=2;
  for K:=0 to 47 do begin
    Result.State.Seed:=VehicleHash(QWord(Result.State.Seed)+$9E3779B9);
    ModelId:=SelectTrafficVehicle(Result.State.Seed);Dim:=VehicleDimensions(ModelId);
    { Inspect successful introductions, not failed road probes. Prefer a
      varied procession, but keep a bounded fallback for a narrow road on
      which only one catalogue model can legally fit. }
    if(K<32)and(Request.RecentCount>0)then begin
      Repeats:=0;for J:=0 to Request.RecentCount-1 do if Request.RecentModels[J]=ModelId then Inc(Repeats);
      if(ModelId=Request.RecentModels[0])or(Repeats>=2)then Continue;
    end;
    if Category<2 then begin
      Rev:=FocusReverse;if Category=1 then Rev:=not Rev;
      { Shorter entries behind/outside the frustum, progressively farther
        entries for a straight visible oncoming road. Build the whole legal
        connected path through the focus, not a random disconnected way. }
      if Request.InitialPlacement and(K<32)then
        EntryDistance:=EnsureRange((4+BestCount*9+((Result.State.Seed shr 10)mod 400)*0.01)*
          FRoads[FocusRoad].Traffic.SpeedLimit,TrafficStartClearance+6,TrafficSpawnFar-30)
      else EntryDistance:=TrafficSpawnNear+30+(Result.State.Seed shr 10)mod 600;
      Path:=FNetwork.BuildApproach(FocusRoad,Rev,FocusT,EntryDistance,Result.State.Seed,ModelId);
    end else begin
      Index:=Result.State.Seed mod LongWord(Length(FRoads));Rev:=(Result.State.Seed and 256)<>0;
      if not MotorRoadUsable(FRoads[Index],Rev)then Continue;
      Q:=RoadProjection(FocusPoint,FRoads[Index],T);
      Len:=Sqrt(RoadDistanceSq(FRoads[Index].A,FRoads[Index].B));
      EntryDistance:=TrafficSpawnNear+30+(Result.State.Seed shr 10)mod 600;
      if(Result.State.Seed and 512)<>0 then EntryDistance:=-EntryDistance;
      StartT:=EnsureRange(T+EntryDistance/Len,0.08,0.92);if Request.AllowVisible then StartT:=0.5;
      Path:=FNetwork.Build(Index,Rev,StartT,Result.State.Seed,ModelId);
    end;
    if(Length(Path)<2)or(Path[High(Path)].Distance<90)then Continue;
    if not Request.AllowVisible and(NearestFocus(Path[High(Path)].Position)<TrafficSpawnNear)then Continue;
    Flow:=StreamAtFocus(Path,0,Arrival);
    if not Request.AllowVisible and((Flow<>Category)or(Counts[Flow]>=Targets[Flow]))then Continue;
    SampleMotorPath(Path,0,P,Dir,Speed,Width);Dist:=NearestFocus(P);
    if not Request.AllowVisible and((Dist<Clearance)or
      (RoadDistanceSq(P,FocusPoint)>Sqr(TrafficSpawnFar)))then Continue;
    if not Request.AllowVisible and(Flow<2)then begin
      OverlapsArrival:=False;
      for J:=0 to ArrivalCount-1 do begin
        if Flow=Arrivals[J].Flow then Gap:=TrafficFollowingHeadway else Gap:=TrafficOpposingHeadway;
        if Abs(Arrival-Arrivals[J].Seconds)<Gap then begin OverlapsArrival:=True;Break end;
      end;
      if OverlapsArrival then Continue;
    end;
    Candidate:=Default(TMotorSpawnCandidate);Candidate.Path:=Path;
    Candidate.ModelId:=ModelId;Candidate.Seed:=Result.State.Seed;Candidate.Flow:=Flow;
    Candidate.FocusIndex:=FocusIndex;Candidate.FocusPoint:=FocusPoint;
    Candidate.FocusDirection:=FocusDir;Candidate.FlowWay:=FRoads[FocusRoad].WayId;
    N:=Length(Result.Candidates);SetLength(Result.Candidates,N+1);J:=N;
    { Offer the earliest available arrival first. Keep alternatives for a
      camera or lane-occupancy rejection when the result is committed. }
    if not Request.AllowVisible and(Flow<2)then
      while(J>0)and(CandidateTimes[J-1]>Arrival)do begin
        Result.Candidates[J]:=Result.Candidates[J-1];CandidateTimes[J]:=CandidateTimes[J-1];Dec(J);
      end;
    Result.Candidates[J]:=Candidate;CandidateTimes[J]:=Arrival;
    { A bounded batch lets the main thread reject occupied/currently visible
      entries without asking the planner to rebuild the same approaches. }
    if N>=7 then Exit;
  end;
end;

function PlanInitialTraffic(const Roads:TTravelRoads;Network:TMotorRoadNetwork;
  const Initial:TMotorSpawnRequest):TMotorSpawnResult;
var Request:TMotorSpawnRequest;Plan:TMotorSpawnResult;Car:TMotorSpawnCar;
  C:TMotorSpawnCandidate;Attempt,N,I:Integer;
begin
  Result:=Default(TMotorSpawnResult);Request:=Initial;
  Request.Cars:=Copy(Initial.Cars);
  for Attempt:=1 to TrafficInitialCars*3 do begin
    Plan:=PlanMotorSpawn(Roads,Network,Request);Request.State:=Plan.State;
    if Length(Plan.Candidates)=0 then Continue;
    C:=Plan.Candidates[0];
    N:=Length(Result.Candidates);SetLength(Result.Candidates,N+1);Result.Candidates[N]:=C;
    if N+1=TrafficInitialCars then Break;
    { Reserve each planned arrival before choosing the next. The live lane
      manager still validates all placements while the loading screen is up. }
    Car:=Default(TMotorSpawnCar);Car.Active:=True;Car.Path:=C.Path;
    Car.Placement.Position:=C.Path[0].Position;
    I:=Length(Request.Cars);SetLength(Request.Cars,I+1);Request.Cars[I]:=Car;
    for I:=High(Request.RecentModels)downto 1 do Request.RecentModels[I]:=Request.RecentModels[I-1];
    Request.RecentModels[0]:=C.ModelId;Request.RecentCount:=Min(Length(Request.RecentModels),Request.RecentCount+1);
  end;
  Result.State:=Request.State;
end;

constructor TMotorPlanWorker.Create;
begin
  {$ifdef CASTLE_WEBGL}
  inherited Create;
  {$else}
  inherited Create(True);
  FLock:=TCriticalSection.Create;FWake:=TEvent.Create(nil,False,False,'');
  Start;
  {$endif}
end;
destructor TMotorPlanWorker.Destroy;
begin
  {$ifndef CASTLE_WEBGL}
  Terminate;FWake.SetEvent;WaitFor;
  FPending.Free;FWake.Free;FLock.Free;
  {$endif}
  FCompleted.Free;FNetwork.Free;inherited;
end;
function TMotorPlanWorker.Threaded:Boolean;
begin Result:={$ifdef CASTLE_WEBGL}False{$else}True{$endif} end;
function TMotorPlanWorker.Busy:Boolean;
begin
  {$ifndef CASTLE_WEBGL}FLock.Enter;try{$endif}
    Result:=(FCompleted<>nil){$ifndef CASTLE_WEBGL}or FWorking or(FPending<>nil){$endif};
  {$ifndef CASTLE_WEBGL}finally FLock.Leave end;{$endif}
end;
function TMotorPlanWorker.Submit(Job:TMotorPlanJob):Boolean;
begin
  Result:=False;if Job=nil then Exit;
  {$ifdef CASTLE_WEBGL}
  if FCompleted<>nil then Exit;
  Job.Epoch:=FEpoch;Process(Job);FCompleted:=Job;Result:=True;
  {$else}
  FLock.Enter;
  try
    if Terminated or FWorking or(FPending<>nil)or(FCompleted<>nil)then Exit;
    Job.Epoch:=FEpoch;FPending:=Job;Result:=True;FWake.SetEvent;
  finally FLock.Leave end;
  {$endif}
end;
function TMotorPlanWorker.Take:TMotorPlanJob;
begin
  {$ifndef CASTLE_WEBGL}FLock.Enter;try{$endif}
    Result:=FCompleted;FCompleted:=nil;
  {$ifndef CASTLE_WEBGL}finally FLock.Leave end;{$endif}
end;
procedure TMotorPlanWorker.Cancel;
var Completed:TMotorPlanJob;{$ifndef CASTLE_WEBGL}Pending:TMotorPlanJob;{$endif}
begin
  {$ifndef CASTLE_WEBGL}FLock.Enter;try{$endif}
    Inc(FEpoch);Completed:=FCompleted;FCompleted:=nil;
    {$ifndef CASTLE_WEBGL}Pending:=FPending;FPending:=nil;{$endif}
  {$ifndef CASTLE_WEBGL}finally FLock.Leave end;Pending.Free;{$endif}
  Completed.Free;
end;
procedure TMotorPlanWorker.Process(Job:TMotorPlanJob);
var Started:TTimerResult;
begin
  Started:=Timer;
  try
    if(FNetwork=nil)or(FNetworkRevision<>Job.RoadRevision)then begin
      FreeAndNil(FNetwork);FNetwork:=TMotorRoadNetwork.Create(Job.Roads);
      FNetworkRevision:=Job.RoadRevision;
    end;
    if Job.Kind=mpSpawn then begin
      if Job.Spawn.InitialPlacement then Job.SpawnResult:=PlanInitialTraffic(Job.Roads,FNetwork,Job.Spawn)
      else Job.SpawnResult:=PlanMotorSpawn(Job.Roads,FNetwork,Job.Spawn);
    end else Job.Extension:=FNetwork.ContinuePath(Job.Path,Job.Seed,Job.ModelId);
  except on E:Exception do Job.ErrorText:=E.ClassName+': '+E.Message end;
  Job.ElapsedMs:=Started.ElapsedTime*1000;
end;
{$ifndef CASTLE_WEBGL}
procedure TMotorPlanWorker.Execute;
var Job:TMotorPlanJob;
begin
  while not Terminated do begin
    FWake.WaitFor(INFINITE);
    if Terminated then Break;
    FLock.Enter;
    try Job:=FPending;FPending:=nil;FWorking:=Job<>nil;
    finally FLock.Leave end;
    if Job=nil then Continue;
    Process(Job);
    FLock.Enter;
    try
      FWorking:=False;
      if not Terminated and(Job.Epoch=FEpoch)then begin
        FCompleted:=Job;Job:=nil;
      end;
    finally FLock.Leave end;
    Job.Free;
  end;
end;
{$endif}
end.


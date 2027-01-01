unit GameMotorRoads;
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses CastleVectors,Generics.Collections,Osm3dTravelRoads,Osm3dVehicleData;
type
  TMotorPathPoint=record
    Position,RoadCenter:TVector3;
    Distance,Speed,Width,MinOffset,MaxOffset,BorrowLeft,LaneStep:Single;
    Junction:Int64;
    Signal,Stop,Through:Boolean;
    Approach:TVector3;
    Priority:Integer;
    { Only a truncated path tail carries a continuation. Physical dead ends
      leave these zero. Stable OSM IDs survive refresh of the local index. }
    ResumeWay,ResumeA,ResumeB:Int64;
    ResumeT:Single;
    ResumeReverse:Boolean;
    ResumeLane:Byte;
  end;
  TMotorPath=array of TMotorPathPoint;
  TMotorCyclePassPhase=(cpFollowing,cpPassing,cpReturning);
  TMotorCyclePass=record
    Phase:TMotorCyclePassPhase;
    Line,ReturnAt,SightEnd,SpeedLimit:Single; { offsets and stations in the motor path frame }
    Borrowing,InForwardLane:Boolean;
  end;
  TMotorEdges=array of Integer;
  TMotorAdjacency=specialize TDictionary<Int64,TMotorEdges>;
  TMotorTurnResult=record
    Len,Radius,Handle:Single;
    EntryLane,ExitLane:Byte;
    Fits:Boolean;
  end;
  TMotorTurnCache=specialize TDictionary<Int64,TMotorTurnResult>;
  TMotorRoadNetwork=class
  private
    FRoads:TTravelRoads;
    FEdges:TMotorAdjacency;
    FIncoming:TMotorAdjacency;
    FTurns:TMotorTurnCache;
    function BuildFrom(Start:Integer;Reverse:Boolean;StartT:Single;Seed,ModelId:LongWord;
      const Guide:TMotorEdges;Lane:Integer):TMotorPath;
  public
    constructor Create(const Roads:TTravelRoads);
    destructor Destroy;override;
    function Build(Start:Integer;Reverse:Boolean;StartT:Single;Seed:LongWord;
      ModelId:LongWord;const Guide:TMotorEdges=nil):TMotorPath;
    function BuildApproach(FocusRoad:Integer;Reverse:Boolean;FocusT,Behind:Single;
      Seed,ModelId:LongWord):TMotorPath;
    function ContinuePath(const Previous:TMotorPath;Seed,ModelId:LongWord):TMotorPath;
  end;
function MotorRoadUsable(const Road:TTravelRoad;Reverse:Boolean):Boolean;
function MotorLanePoint(const Road:TTravelRoad;Reverse:Boolean;T:Single):TVector3;
function BuildMotorPath(const Roads:TTravelRoads;Start:Integer;Reverse:Boolean;
  StartT:Single;Seed:LongWord;ModelId:LongWord=0):TMotorPath;
procedure SampleMotorPath(const Path:TMotorPath;Distance:Single;
  out Position,Direction:TVector3;out Speed,Width:Single);
{ A corridor forecast needs geometry, not another braking-speed lookahead
  for every future point. Resolve its segment once for all of these values. }
procedure SampleMotorGeometry(const Path:TMotorPath;Distance:Single;
  out Position,Direction,Center:TVector3;out HalfWidth,LowOffset,HighOffset:Single;
  Passing:Boolean=False);
procedure MotorPathBounds(const Path:TMotorPath;Distance:Single;out LowOffset,HighOffset:Single;
  Passing:Boolean=False);
function MotorPassRoadClear(const Path:TMotorPath;Start,Finish,Sight,Line,Cruise:Single;
  Borrowing:Boolean):Boolean;
function MotorPassingLane(const Path:TMotorPath;Start,Current,Wanted,Cruise:Single;
  Holding:Boolean;out Target,ShiftTime:Single):Boolean;
procedure SampleMotorCorridor(const Path:TMotorPath;Distance:Single;out Center:TVector3;out HalfWidth:Single);
function ProjectMotorPath(const Path:TMotorPath;const Position:TVector3;
  MinDistance,MaxDistance:Single;out Distance,Offset:Single;out Projected:TVector3):Boolean;
implementation
uses Math,GameMotorMotion;
function MotorRoadUsable(const Road:TTravelRoad;Reverse:Boolean):Boolean;
var Mask:LongWord;
begin
  Mask:=TRAFFIC_FORWARD;if Reverse then Mask:=TRAFFIC_BACKWARD;
  Result:=MotorRoad(Road.Traffic)and((Road.Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0)and
    ((Road.Traffic.Flags and Mask)<>0)and(Road.Traffic.NodeA<>0)and(Road.Traffic.NodeB<>0)and
    (Road.Width>=3.0)and(Road.Width<=60)and(RoadDistanceSq(Road.A,Road.B)>1);
end;
function LanePosition(const Road:TTravelRoad;Reverse:Boolean;T:Single;Lane:Integer):TVector3;
var D,Right:TVector3;Lanes:Integer;LaneWidth,Offset:Single;
begin
  D:=Road.B-Road.A;D.Y:=0;if D.Length<0.001 then Exit(Road.A);D:=D.Normalize;
  Lanes:=Road.Traffic.ForwardLanes+Road.Traffic.BackwardLanes;
  LaneWidth:=Road.Width/Max(1,Lanes);
  Offset:=Max(0,(Road.Width-LaneWidth)*0.5)-Lane*LaneWidth;
  if(Road.Traffic.Flags and TRAFFIC_LEFT_HAND)<>0 then Offset:=-Offset;
  if Reverse then Offset:=-Offset;
  Right:=TrafficRight(D);
  Result:=Road.A+(Road.B-Road.A)*EnsureRange(T,0,1)+Right*Offset;
end;
function MotorLanePoint(const Road:TTravelRoad;Reverse:Boolean;T:Single):TVector3;
begin
  Result:=LanePosition(Road,Reverse,T,0);
end;

{ Lane 0 is the outside lane in the direction of travel. When an avenue
  widens at a merge, stay in the aligned through lane. A short height
  sample after the node must not force a lane change or a dead end.
  This changes the reference line only. The swept body still has to fit. }
function ThroughLane(const Incoming,Outgoing:TTravelRoad;const B,C,ND:TVector3;
  Dot:Single;Lane:Integer):Integer;
const Both=TRAFFIC_FORWARD or TRAFFIC_BACKWARD;
var Count,K:Integer;LW,Inward:Single;
begin
  Result:=0;
  if (Dot<0.985) or ((Lane=0) and (Outgoing.Width<Incoming.Width+2.5)) or
     ((Incoming.Traffic.Flags and Both)=Both) or ((Outgoing.Traffic.Flags and Both)=Both) or
     (((Incoming.Traffic.Flags or Outgoing.Traffic.Flags) and TRAFFIC_ROUNDABOUT)<>0) or
     (((Incoming.Traffic.Flags xor Outgoing.Traffic.Flags) and TRAFFIC_LEFT_HAND)<>0) or
     (Incoming.Traffic.Layer<>Outgoing.Traffic.Layer) then Exit;
  Count:=Outgoing.Traffic.ForwardLanes+Outgoing.Traffic.BackwardLanes;
  if Count<2 then Exit;
  LW:=Outgoing.Width/Count;
  Inward:=TVector3.DotProduct(C-B,TrafficRight(ND));
  if (Outgoing.Traffic.Flags and TRAFFIC_LEFT_HAND)<>0 then Inward:=-Inward;
  K:=Round(Inward/LW);
  if (K>0) and (K<Count) and (Abs(Inward-K*LW)<0.35*LW) then Result:=K;
end;

procedure LaneBounds(const Road:TTravelRoad;Reverse:Boolean;HalfWidth:Single;Lane:Integer;out Lo,Hi:Single);
var LW,V:Single;Count:Integer;
begin
  Count:=Road.Traffic.ForwardLanes;if Reverse then Count:=Road.Traffic.BackwardLanes;
  LW:=Road.Width/Max(1,Road.Traffic.ForwardLanes+Road.Traffic.BackwardLanes);
  Hi:=Max(0,LW*0.5-HalfWidth-0.12);
  Lo:=Min(0,-(Count-0.5)*LW+HalfWidth+0.12);
  Lo:=Lo+Lane*LW;Hi:=Hi+Lane*LW;
  if(Road.Traffic.Flags and TRAFFIC_LEFT_HAND)<>0 then begin V:=Hi;Hi:=-Lo;Lo:=-V end;
end;
function PassingLaneStep(const Road:TTravelRoad;Reverse:Boolean;HalfWidth:Single):Single;
var Count:Integer;
begin
  Result:=0;
  if (Road.Traffic.Flags and (TRAFFIC_LEFT_HAND or TRAFFIC_ROUNDABOUT))<>0 then Exit;
  Count:=Road.Traffic.ForwardLanes;
  if Reverse then Count:=Road.Traffic.BackwardLanes;
  if Count<2 then Exit;
  Result:=Road.Width/(Road.Traffic.ForwardLanes+Road.Traffic.BackwardLanes);
  if (Result<2*HalfWidth+0.3)or(Result>4.5)then Result:=0;
end;
function BorrowableLane(const Road:TTravelRoad;Reverse:Boolean;HalfWidth:Single):Single;
var LW:Single;
begin
  Result:=0;
  if not MotorRoadUsable(Road,not Reverse) or
    ((Road.Traffic.Flags and (TRAFFIC_LEFT_HAND or TRAFFIC_ROUNDABOUT or TRAFFIC_TUNNEL))<>0)then Exit;
  LW:=Road.Width/Max(1,Road.Traffic.ForwardLanes+Road.Traffic.BackwardLanes);
  if LW>=2*HalfWidth+0.3 then Result:=LW;
end;
{$I GameMotorTurns.inc}
{$I GameMotorExits.inc}
constructor TMotorRoadNetwork.Create(const Roads:TTravelRoads);
var I,K:Integer;Key:Int64;Edges:TMotorEdges;
begin
  inherited Create;FRoads:=Roads;FEdges:=TMotorAdjacency.Create;FIncoming:=TMotorAdjacency.Create;
  FTurns:=TMotorTurnCache.Create;
  for I:=0 to High(Roads)do for K:=0 to 1 do if MotorRoadUsable(Roads[I],K=1)then begin
    Key:=Roads[I].Traffic.NodeA;if K=1 then Key:=Roads[I].Traffic.NodeB;
    if not FEdges.TryGetValue(Key,Edges)then Edges:=nil;
    SetLength(Edges,Length(Edges)+1);Edges[High(Edges)]:=I*2+K;FEdges.AddOrSetValue(Key,Edges);
    Key:=Roads[I].Traffic.NodeB;if K=1 then Key:=Roads[I].Traffic.NodeA;
    if not FIncoming.TryGetValue(Key,Edges)then Edges:=nil;
    SetLength(Edges,Length(Edges)+1);Edges[High(Edges)]:=I*2+K;FIncoming.AddOrSetValue(Key,Edges);
  end;
  FitMotorExits(Roads,FRoads,FEdges,FIncoming);
end;
destructor TMotorRoadNetwork.Destroy;
begin FTurns.Free;FEdges.Free;FIncoming.Free;inherited end;
function TMotorRoadNetwork.Build(Start:Integer;Reverse:Boolean;StartT:Single;
  Seed:LongWord;ModelId:LongWord;const Guide:TMotorEdges):TMotorPath;
begin
  Result:=BuildFrom(Start,Reverse,StartT,Seed,ModelId,Guide,0);
end;
function TMotorRoadNetwork.BuildFrom(Start:Integer;Reverse:Boolean;StartT:Single;
  Seed,ModelId:LongWord;const Guide:TMotorEdges;Lane:Integer):TMotorPath;
var N,Step,I,K,Next,J,Choices,Index,NextLane:Integer;Rev,NR,TryRev:Boolean;Edges:TMotorEdges;
  EndNode:Int64;A,B,C,D,E,F,Dir,ND,Dim,CenterShift,IncomingShift,OutgoingShift:TVector3;
  T,Len,NextLen,Radius,Handle,ChosenRadius,ChosenHandle,CurveRadius,Dot,Score,Best,Speed,Width,Lo,Hi,NLo,NHi:Single;
  LastWay:Int64;Signal,Stop,Gate,Through:Boolean;Borrow,NextBorrow,SegmentBorrow:Single;
  StepWidth,NextWidth:Single;NodeFlags:LongWord;
  TurnKey:Int64;Turn:TMotorTurnResult;
  procedure Add(const P:TVector3;V,W,LowLane,HighLane:Single;Node:Int64=0;Sig:Boolean=False;Halt:Boolean=False);
  var L:Single;
  begin
    L:=0;if N>0 then L:=(P-Result[N-1].Position).Length;
    if(N>0)and(L<0.02)then begin
      if Node<>0 then begin Result[N-1].Junction:=Node;Result[N-1].Signal:=Sig;Result[N-1].Stop:=Halt end;
      Exit;
    end;
    if N=Length(Result)then SetLength(Result,Max(64,N*2));
    Result[N]:=Default(TMotorPathPoint);Result[N].Position:=P;Result[N].Speed:=V;Result[N].Width:=W;
    Result[N].RoadCenter:=P-CenterShift;
    Result[N].Approach:=Dir;
    Result[N].Priority:=TrafficApproachPriority(FRoads[Index].Traffic,Rev);
    Result[N].BorrowLeft:=SegmentBorrow;Result[N].LaneStep:=StepWidth;
    Result[N].MinOffset:=LowLane;Result[N].MaxOffset:=HighLane;
    if N>0 then Result[N].Distance:=Result[N-1].Distance+L;
    Result[N].Junction:=Node;Result[N].Signal:=Sig;Result[N].Stop:=Halt;Inc(N);
  end;
begin
  Result:=nil;N:=0;
  if(Start<0)or(Start>=Length(FRoads))or not MotorRoadUsable(FRoads[Start],Reverse)then Exit;
  if not VehicleFitsRoad(ModelId,FRoads[Start].Traffic,FRoads[Start].Width)then Exit;
  Index:=Start;Rev:=Reverse;LastWay:=0;Dim:=VehicleDimensions(ModelId);
  A:=LanePosition(FRoads[Index],Rev,StartT,Lane);
  for Step:=0 to 127 do begin
    Width:=FRoads[Index].Width;Speed:=FRoads[Index].Traffic.SpeedLimit;
    IncomingShift:=LanePosition(FRoads[Index],Rev,0,Lane)-FRoads[Index].A;CenterShift:=IncomingShift;
    LaneBounds(FRoads[Index],Rev,Dim.X*0.5,Lane,Lo,Hi);
    StepWidth:=PassingLaneStep(FRoads[Index],Rev,Dim.X*0.5);
    Borrow:=BorrowableLane(FRoads[Index],Rev,Dim.X*0.5);SegmentBorrow:=Borrow;
    T:=1;if Rev then T:=0;B:=LanePosition(FRoads[Index],Rev,T,Lane);
    Dir:=FRoads[Index].B-FRoads[Index].A;if Rev then Dir:=-Dir;Dir.Y:=0;Dir:=Dir.Normalize;
    EndNode:=FRoads[Index].Traffic.NodeB;if Rev then EndNode:=FRoads[Index].Traffic.NodeA;
    Len:=Sqrt(RoadDistanceSq(A,B));Next:=-1;NR:=False;Best:=-1e30;Choices:=0;NextLane:=0;
    if FEdges.TryGetValue(EndNode,Edges)then for K:=0 to High(Edges)do begin
      I:=Edges[K]div 2;TryRev:=(Edges[K]and 1)<>0;if I=Index then Continue;
      if not VehicleFitsRoad(ModelId,FRoads[I].Traffic,FRoads[I].Width)then Continue;
      if TryRev then C:=FRoads[I].B else C:=FRoads[I].A;
      if Abs(C.Y-B.Y)>1.5 then Continue;
      ND:=FRoads[I].B-FRoads[I].A;if TryRev then ND:=-ND;ND.Y:=0;ND:=ND.Normalize;
      Dot:=TVector3.DotProduct(Dir,ND);if Dot< -0.65 then Continue;
      NextLen:=Sqrt(RoadDistanceSq(FRoads[I].A,FRoads[I].B));
      Radius:=Min(Max(7,Dim.Z*1.25),Min(Len*0.38,NextLen*0.38));
      if(Dim.Z>6)and(Dot<0.85)and(Radius<Dim.Z*0.85)then Continue;
      T:=0;if TryRev then T:=1;C:=MotorLanePoint(FRoads[I],TryRev,T);
      { Geometry is immutable for this network. Different cars repeatedly
        request the same connection; retain its proof, including entry trim. }
      TurnKey:=Int64((QWord(Index)shl 32)or(QWord(I)shl 8)or
        QWord((ModelId mod VEHICLE_MODEL_COUNT)*4+Ord(Rev)*2+Ord(TryRev)));
      if not FTurns.TryGetValue(TurnKey,Turn)or(Turn.Len<>Len)or(Turn.EntryLane<>Lane)then begin
        Turn:=Default(TMotorTurnResult);Turn.Len:=Len;Turn.EntryLane:=Lane;
        Turn.ExitLane:=ThroughLane(FRoads[Index],FRoads[I],B,C,ND,Dot,Lane);
        if Turn.ExitLane<>0 then begin
          E:=LanePosition(FRoads[I],TryRev,T,Turn.ExitLane);
          Turn.Fits:=MotorTurnFits(FRoads[Index],FRoads[I],B,E,Dir,ND,Dim,Len,NextLen,Turn.Radius,Turn.Handle);
          if not Turn.Fits then Turn.ExitLane:=0
        end;
        if Turn.ExitLane=0 then
          Turn.Fits:=MotorTurnFits(FRoads[Index],FRoads[I],B,C,Dir,ND,Dim,Len,NextLen,Turn.Radius,Turn.Handle);
        FTurns.AddOrSetValue(TurnKey,Turn);
      end;
      if not Turn.Fits then Continue;Radius:=Turn.Radius;Handle:=Turn.Handle;
      Inc(Choices);
      if(Step+1<Length(Guide))and(Edges[K]<>Guide[Step+1])then Continue;
      Score:=Dot*2+VehicleHash(QWord(Seed)xor QWord(FRoads[I].WayId)xor QWord(Step*29+K))/High(LongWord);
      if FRoads[I].WayId=FRoads[Index].WayId then Score:=Score+1.3;
      if FRoads[I].WayId=LastWay then Score:=Score-1.8;
      if Score>Best then begin Best:=Score;Next:=I;NR:=TryRev;NextLane:=Turn.ExitLane;
        ChosenRadius:=Radius;ChosenHandle:=Handle end;
    end;
    if N=0 then Add(A,Speed,Width,Lo,Hi);
    if Next<0 then begin
      { The body, including its nose, stops before an unusable connection. }
      T:=0;if Len>0.001 then T:=Max(0,Len-Dim.Z*0.5-0.7)/Len;
      Add(A+(B-A)*T,0,Width,Lo,Hi);Break end;
    T:=0;if NR then T:=1;C:=LanePosition(FRoads[Next],NR,T,NextLane);
    OutgoingShift:=LanePosition(FRoads[Next],NR,0,NextLane)-FRoads[Next].A;
    ND:=FRoads[Next].B-FRoads[Next].A;if NR then ND:=-ND;ND.Y:=0;ND:=ND.Normalize;
    NextLen:=Sqrt(RoadDistanceSq(FRoads[Next].A,FRoads[Next].B));
    Radius:=ChosenRadius;Handle:=ChosenHandle;
    Dot:=EnsureRange(TVector3.DotProduct(Dir,ND),-1,1);
    if Dot<0.985 then begin
      { Radius above is the tangent trim distance, not a curvature radius.
        A shallow road bend must not inherit a right-angle junction speed. }
      CurveRadius:=Radius/Max(0.05,Tan(ArcCos(Dot)*0.5));
      Speed:=Min(Speed,Max(2.2,Sqrt(Max(1.0,CurveRadius)*2.0)));
    end;
    Speed:=Min(Speed,FRoads[Next].Traffic.SpeedLimit);
    D:=B-Dir*Radius;E:=C+ND*Radius;
    F:=RoadProjection(D,FRoads[Index],T);D.Y:=F.Y;
    F:=RoadProjection(E,FRoads[Next],T);E.Y:=F.Y;
    NodeFlags:=FRoads[Index].Traffic.Flags;
    Signal:=(NodeFlags and TRAFFIC_SIGNAL_B)<>0;Stop:=(NodeFlags and TRAFFIC_STOP_B)<>0;
    if Rev then begin Signal:=(NodeFlags and TRAFFIC_SIGNAL_A)<>0;Stop:=(NodeFlags and TRAFFIC_STOP_A)<>0 end;
    LaneBounds(FRoads[Next],NR,Dim.X*0.5,NextLane,NLo,NHi);
    { Do not change lanes in a turn. A gate is held until the tail clears it. }
    NextBorrow:=BorrowableLane(FRoads[Next],NR,Dim.X*0.5);
    Gate:=(Choices>1)or(Dot<0.985)or Signal or Stop or
      ((not Rev)and((NodeFlags and TRAFFIC_YIELD_B)<>0))or
      (Rev and((NodeFlags and TRAFFIC_YIELD_A)<>0));
    NextWidth:=PassingLaneStep(FRoads[Next],NR,Dim.X*0.5);
    Through:=Gate and (Dot>=0.997) and (StepWidth>0) and
      (Abs(NextWidth-StepWidth)<0.25) and (Max(Lo,NLo)<=-StepWidth) and
      (Abs(TVector3.DotProduct(C-B,TrafficRight(Dir)))<0.35);
    if Gate then begin
      SegmentBorrow:=0;
      if Through then
        Add(D,Speed,Width,Max(Lo,NLo),Min(Hi,NHi),EndNode,Signal,Stop)
      else Add(D,Speed,Width,0,0,EndNode,Signal,Stop);
      Result[N-1].Through:=Through;
    end
    else Add(D,Speed,Width,Lo,Hi);
    for J:=1 to 10 do begin
      T:=J/10;
      CenterShift:=IncomingShift*(1-T)+OutgoingShift*T;
      F:=MotorTurnPoint(D,E,Dir,ND,Handle,T);
      { The endpoint starts the next straight: restore its lane corridor.
        Leaving it at zero pinned cars to the centre for the entire segment,
        so a roadside obstacle could never be passed after the first turn. }
      if J=10 then begin
        SegmentBorrow:=NextBorrow;StepWidth:=NextWidth;
        { Speed at a point applies to the following segment. The turn has
          ended here; its cap must not survive over the entire next street. }
        Add(F,FRoads[Next].Traffic.SpeedLimit,FRoads[Next].Width,NLo,NHi)
      end else if Gate and not Through then Add(F,Speed,Min(Width,FRoads[Next].Width),0,0)
      else begin
        { Collinear OSM way splits do not close a through lane. Use the
          intersection of both carriageways across this short connection. }
        if not Gate then SegmentBorrow:=Max(0.0,Max(Lo,NLo)-Max(Lo-Borrow,NLo-NextBorrow));
        Add(F,Speed,Min(Width,FRoads[Next].Width),Max(Lo,NLo),Min(Hi,NHi));
      end;
    end;
    LastWay:=FRoads[Index].WayId;Index:=Next;Rev:=NR;A:=E;Lane:=NextLane;
    Result[N-1].ResumeWay:=FRoads[Index].WayId;
    Result[N-1].ResumeA:=FRoads[Index].Traffic.NodeA;
    Result[N-1].ResumeB:=FRoads[Index].Traffic.NodeB;
    Result[N-1].ResumeReverse:=Rev;
    Result[N-1].ResumeLane:=Lane;
    C:=FRoads[Index].B-FRoads[Index].A;C.Y:=0;
    Result[N-1].ResumeT:=EnsureRange(TVector3.DotProduct(E-FRoads[Index].A,C)/C.LengthSqr,0,1);
    if Result[N-1].Distance>900 then begin Result[N-1].Speed:=0;Break end;
  end;
  SetLength(Result,N);
  if N>0 then Result[N-1].Speed:=0;
end;
function TMotorRoadNetwork.BuildApproach(FocusRoad:Integer;Reverse:Boolean;
  FocusT,Behind:Single;Seed,ModelId:LongWord):TMotorPath;
var Chain,Guide,Edges:TMotorEdges;Index,N,K,I,Next,J:Integer;Rev,NR,Seen:Boolean;
  Node:Int64;T,Len,Available,Best,Score,Dot:Single;Dir,ND,EndP,StartP:TVector3;
begin
  Result:=nil;
  if(FocusRoad<0)or(FocusRoad>=Length(FRoads))or
    not MotorRoadUsable(FRoads[FocusRoad],Reverse)then Exit;
  Index:=FocusRoad;Rev:=Reverse;T:=EnsureRange(FocusT,0,1);N:=1;
  SetLength(Chain,128);Chain[0]:=Index*2+Ord(Rev);
  while N<Length(Chain)do begin
    Len:=Sqrt(RoadDistanceSq(FRoads[Index].A,FRoads[Index].B));
    Available:=Len*T;if Rev then Available:=Len*(1-T);
    if Behind<=Available then begin
      if Rev then T:=T+Behind/Len else T:=T-Behind/Len;
      SetLength(Guide,N);for J:=0 to N-1 do Guide[J]:=Chain[N-1-J];
      Exit(Build(Index,Rev,T,Seed,ModelId,Guide));
    end;
    Behind:=Behind-Available;
    Node:=FRoads[Index].Traffic.NodeA;StartP:=FRoads[Index].A;
    if Rev then begin Node:=FRoads[Index].Traffic.NodeB;StartP:=FRoads[Index].B end;
    Dir:=FRoads[Index].B-FRoads[Index].A;if Rev then Dir:=-Dir;Dir.Y:=0;Dir:=Dir.Normalize;
    Next:=-1;Best:=-1e30;NR:=False;
    if FIncoming.TryGetValue(Node,Edges)then for K:=0 to High(Edges)do begin
      I:=Edges[K]div 2;if I=Index then Continue;
      Seen:=False;for J:=0 to N-1 do if Chain[J]=Edges[K]then Seen:=True;if Seen then Continue;
      if not VehicleFitsRoad(ModelId,FRoads[I].Traffic,FRoads[I].Width)then Continue;
      ND:=FRoads[I].B-FRoads[I].A;EndP:=FRoads[I].B;
      if(Edges[K]and 1)<>0 then begin ND:=-ND;EndP:=FRoads[I].A end;
      if Abs(EndP.Y-StartP.Y)>1.5 then Continue;
      ND.Y:=0;ND:=ND.Normalize;Dot:=TVector3.DotProduct(Dir,ND);if Dot< -0.65 then Continue;
      Score:=Dot*3+VehicleHash(QWord(Seed)xor QWord(Edges[K]))/High(LongWord)*0.25;
      if FRoads[I].WayId=FRoads[Index].WayId then Score:=Score+1;
      if Score>Best then begin Best:=Score;Next:=I;NR:=(Edges[K]and 1)<>0 end;
    end;
    if Next<0 then Exit;
    Index:=Next;Rev:=NR;T:=1;if Rev then T:=0;Chain[N]:=Index*2+Ord(Rev);Inc(N);
  end;
end;
function TMotorRoadNetwork.ContinuePath(const Previous:TMotorPath;Seed,ModelId:LongWord):TMotorPath;
var I:Integer;Tail:TMotorPathPoint;
begin
  Result:=nil;if Length(Previous)<2 then Exit;Tail:=Previous[High(Previous)];
  if(Tail.ResumeA=0)or(Tail.ResumeB=0)then Exit;
  for I:=0 to High(FRoads)do
    if(FRoads[I].WayId=Tail.ResumeWay)and(FRoads[I].Traffic.NodeA=Tail.ResumeA)and
      (FRoads[I].Traffic.NodeB=Tail.ResumeB)then begin
      if Tail.ResumeLane>=Max(1,FRoads[I].Traffic.ForwardLanes+FRoads[I].Traffic.BackwardLanes) then Exit;
    Result:=BuildFrom(I,Tail.ResumeReverse,Tail.ResumeT,Seed,ModelId,nil,Tail.ResumeLane);
      if(Length(Result)<2)then Exit(nil);
      { A changed deck/road alignment must not teleport the actor. }
      if(Result[0].Position-Tail.Position).Length>0.05 then Result:=nil;
      Exit;
    end;
end;

function BuildMotorPath(const Roads:TTravelRoads;Start:Integer;Reverse:Boolean;
  StartT:Single;Seed:LongWord;ModelId:LongWord):TMotorPath;
var Network:TMotorRoadNetwork;
begin
  Network:=TMotorRoadNetwork.Create(Roads);
  try Result:=Network.Build(Start,Reverse,StartT,Seed,ModelId)finally Network.Free end;
end;
function Segment(const Path:TMotorPath;Distance:Single):Integer;
var L,H,M:Integer;
begin
  L:=0;H:=High(Path);
  while L+1<H do begin M:=(L+H)div 2;if Path[M].Distance<=Distance then L:=M else H:=M end;
  Result:=Min(L,High(Path)-1);
end;
function ProjectMotorPath(const Path:TMotorPath;const Position:TVector3;
  MinDistance,MaxDistance:Single;out Distance,Offset:Single;out Projected:TVector3):Boolean;
var I,Last:Integer;V,D,Q,Right:TVector3;Len2,Span,T,A,B,Error,Best:Single;
begin
  Result:=False;Distance:=MinDistance;Offset:=0;Projected:=Position;
  if(Length(Path)<2)or(MaxDistance<MinDistance)then Exit;
  I:=Segment(Path,Max(0,MinDistance));Last:=Segment(Path,MaxDistance);Best:=1e30;
  { Search only the current motion interval, never another lap/crossing. }
  while I<=Last do begin
    V:=Path[I+1].Position-Path[I].Position;V.Y:=0;Len2:=V.LengthSqr;
    Span:=Path[I+1].Distance-Path[I].Distance;
    if(Len2>1e-8)and(Span>0.001)then begin
      A:=EnsureRange((MinDistance-Path[I].Distance)/Span,0,1);
      B:=EnsureRange((MaxDistance-Path[I].Distance)/Span,0,1);
      D:=Position-Path[I].Position;D.Y:=0;
      T:=EnsureRange(TVector3.DotProduct(D,V)/Len2,A,B);
      Q:=Path[I].Position+(Path[I+1].Position-Path[I].Position)*T;
      Error:=RoadDistanceSq(Q,Position);
      if Error<Best then begin
        Best:=Error;Distance:=Path[I].Distance+T*Span;V:=V/Sqrt(Len2);
        Right:=TrafficRight(V);Offset:=TVector3.DotProduct(Position-Q,Right);
        Projected:=Q+Right*Offset;
        Result:=RoadDistanceSq(Projected,Position)<Sqr(0.02);
      end;
    end;
    Inc(I);
  end;
end;

function LeftBound(const Point:TMotorPathPoint;Passing:Boolean):Single;inline;
begin
  Result:=Point.MinOffset;if Passing then Result:=Result-Point.BorrowLeft;
end;
procedure SegmentBounds(const Path:TMotorPath;I:Integer;Distance:Single;Passing:Boolean;
  out LowOffset,HighOffset:Single);inline;
begin
  LowOffset:=LeftBound(Path[I],Passing);HighOffset:=Path[I].MaxOffset;
  if Path[I+1].Distance-Distance<18 then begin
    LowOffset:=Max(LowOffset,LeftBound(Path[I+1],Passing));
    HighOffset:=Min(HighOffset,Path[I+1].MaxOffset);
  end;
end;
procedure MotorPathBounds(const Path:TMotorPath;Distance:Single;out LowOffset,HighOffset:Single;
  Passing:Boolean);
begin
  LowOffset:=0;HighOffset:=0;if Length(Path)<2 then Exit;
  SegmentBounds(Path,Segment(Path,Distance),Distance,Passing,LowOffset,HighOffset);
end;

{ Only a signed, same-direction lane can be held through a junction.
  Reserve the shift and enough distance to change back before a lane ends.
  Signals and priority still apply to the vehicle at the original gate. }
function MotorPassingLane(const Path:TMotorPath;Start,Current,Wanted,Cruise:Single;
  Holding:Boolean;out Target,ShiftTime:Single):Boolean;
var I,First:Integer;Step,Finish,ChangeEnd,Lo,Hi:Single;
begin
  Result:=False;
  if (Length(Path)<2)or(Wanted>=-0.01)then Exit;
  First:=Segment(Path,Start);
  Step:=Path[First].LaneStep;
  if Step<=0 then Exit;
  Target:=-Step*Max(1,Ceil((-Wanted-0.01)/Step));
  ShiftTime:=Abs(Target-Current)/0.6;
  ChangeEnd:=Start+Max(4.0,Cruise)*ShiftTime;
  Finish:=ChangeEnd+Max(4.0,Cruise)*Abs(Target)/0.6+10;
  if Finish>Path[High(Path)].Distance then Exit;
  for I:=First to High(Path)-1 do begin
    if Path[I].Distance>Finish then Break;
    if (Abs(Path[I].LaneStep-Step)>0.25)or(Path[I].Speed<1)then Exit;
    SegmentBounds(Path,I,Min(Finish,Path[I+1].Distance),False,Lo,Hi);
    if (Target<Lo-0.001)or(Target>Hi+0.001)then Exit;
    if (Path[I].Junction<>0)and
       (not Path[I].Through or ((I=First) and not Holding and (Start-Path[I].Distance<8)))then Exit;
    if (Path[I+1].Junction<>0)and(Path[I+1].Distance<=Finish)and
       (not Path[I+1].Through or (Path[I+1].Distance<ChangeEnd+6))then Exit;
  end;
  Result:=True;
end;
function MotorPassRoadClear(const Path:TMotorPath;Start,Finish,Sight,Line,Cruise:Single;
  Borrowing:Boolean):Boolean;
var I,First:Integer;V,Heading:TVector3;Horizontal,Grade,HighestGrade,Lo,Hi:Single;
begin
  Result:=False;
  if(Length(Path)<2)or(Sight>Path[High(Path)].Distance)then Exit;
  First:=Segment(Path,Start);Heading:=TVector3.Zero;HighestGrade:=-1e9;
  for I:=First to High(Path)-1 do begin
    if Path[I].Distance>Sight then Break;
    if (Path[I+1].Junction<>0)and(Path[I+1].Distance<=Sight)then Exit;
    if (Path[I].Junction<>0)and(Start-Path[I].Distance<8)then Exit;
    if (I=First)or(Path[I].Distance<=Finish)then begin
      SegmentBounds(Path,I,Min(Finish,Path[I+1].Distance),Borrowing,Lo,Hi);
      if(Line<Lo-0.001)or(Line>Hi+0.001)or(Path[I].Speed+0.5<Cruise)then Exit;
    end;
    V:=Path[I+1].Position-Path[I].Position;Horizontal:=Sqrt(Sqr(V.X)+Sqr(V.Z));
    if Horizontal<0.01 then Continue;
    Grade:=V.Y/Horizontal;V.Y:=0;V:=V/Horizontal;
    if I=First then Heading:=V;
    if(TVector3.DotProduct(Heading,V)<0.94)or(Borrowing and(HighestGrade-Grade>0.07))then Exit;
    HighestGrade:=Max(HighestGrade,Grade);
  end;
  Result:=True;
end;
procedure SampleMotorCorridor(const Path:TMotorPath;Distance:Single;out Center:TVector3;out HalfWidth:Single);
var I:Integer;T,D:Single;
begin
  Center:=Vector3(0,0,0);HalfWidth:=0;if Length(Path)<2 then Exit;
  I:=Segment(Path,Distance);D:=Path[I+1].Distance-Path[I].Distance;
  T:=0;if D>0.001 then T:=EnsureRange((Distance-Path[I].Distance)/D,0,1);
  Center:=Path[I].RoadCenter+(Path[I+1].RoadCenter-Path[I].RoadCenter)*T;
  HalfWidth:=(Path[I].Width+(Path[I+1].Width-Path[I].Width)*T)*0.5;
end;
procedure SampleMotorPath(const Path:TMotorPath;Distance:Single;
  out Position,Direction:TVector3;out Speed,Width:Single);
var I,M:Integer;T,D:Single;
begin
  Position:=Vector3(0,0,0);Direction:=Vector3(0,0,1);Speed:=0;Width:=3;
  if Length(Path)<2 then Exit;I:=Segment(Path,Distance);D:=Path[I+1].Distance-Path[I].Distance;
  T:=0;if D>0.001 then T:=EnsureRange((Distance-Path[I].Distance)/D,0,1);
  Position:=Path[I].Position+(Path[I+1].Position-Path[I].Position)*T;
  Direction:=Path[I+1].Position-Path[I].Position;Direction.Y:=0;
  if Direction.Length>0.001 then Direction:=Direction.Normalize else Direction:=Vector3(0,0,1);
  Width:=Path[I].Width;Speed:=Path[I].Speed;
  for M:=I+1 to High(Path)do begin
    D:=Path[M].Distance-Distance;if D>100 then Break;
    { A terminal point already includes nose clearance. The turn anticipation
      margin would otherwise stop every car 2.5 m short of its destination. }
    if M<High(Path) then D:=D-2.5;
    Speed:=Min(Speed,Sqrt(Max(0,Sqr(Path[M].Speed)+4*Max(0,D))));
  end;
end;
procedure SampleMotorGeometry(const Path:TMotorPath;Distance:Single;
  out Position,Direction,Center:TVector3;out HalfWidth,LowOffset,HighOffset:Single;
  Passing:Boolean);
var I:Integer;T,D:Single;
begin
  Position:=Vector3(0,0,0);Direction:=Vector3(0,0,1);Center:=Position;
  HalfWidth:=0;LowOffset:=0;HighOffset:=0;
  if Length(Path)<2 then Exit;
  I:=Segment(Path,Distance);D:=Path[I+1].Distance-Path[I].Distance;
  T:=0;if D>0.001 then T:=EnsureRange((Distance-Path[I].Distance)/D,0,1);
  Position:=Path[I].Position+(Path[I+1].Position-Path[I].Position)*T;
  Direction:=Path[I+1].Position-Path[I].Position;Direction.Y:=0;
  if Direction.Length>0.001 then Direction:=Direction.Normalize else Direction:=Vector3(0,0,1);
  Center:=Path[I].RoadCenter+(Path[I+1].RoadCenter-Path[I].RoadCenter)*T;
  HalfWidth:=(Path[I].Width+(Path[I+1].Width-Path[I].Width)*T)*0.5;
  SegmentBounds(Path,I,Distance,Passing,LowOffset,HighOffset);
end;
end.

unit GameRiderTraffic;
{$mode objfpc}{$H+}
interface
uses GamePhysicsCommon, GamePhysicalAgent, GamePath, CastleVectors, Osm3dTravelRoads;
function SignalLookAhead(Speed:Single):Single;
procedure FindRiderSignals(const Roads:TTravelRoads;const Position,Forward:TVector3;
  Speed:Single;Path:TGamePath;Normal:Integer);
function RegisterTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent): TLaneRiderHandle;
procedure PlaceTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent);
procedure PlaceTrafficStartSlot(Manager:TLaneManager;Agent:TPhysicalAgent;Slot:Integer);
{ A negative route distance is not necessarily physically behind the rider:
  the loop seam may double back or cross the outgoing branch. Check the
  starting corridor once per spawn, without querying scene geometry. }
function FindCompanionStartBehind(Path:TGamePath;const Start:TPathPosition;
  MaxBehind:Single;out Position:TPathPosition;out Behind:Single;
  LateJoin:Boolean=False):Boolean;
procedure UpdateRiderTraffic(Manager: TLaneManager; Dt: Single);
procedure ClearTrafficConstraints(Agent:TPhysicalAgent);
implementation
uses Math, GamePedestrianTraffic, Osm3dVehicleData, Osm3dSignalPriority;

function SignalLookAhead(Speed:Single):Single;
begin
  if Speed<1.5 then Exit(0);
  Result:=EnsureRange(Speed*5.2+3.0,12.0,130.0);
end;

procedure FindRiderSignals(const Roads:TTravelRoads;const Position,Forward:TVector3;
  Speed:Single;Path:TGamePath;Normal:Integer);
type TCandidate=record Node:Int64;Green:Integer;Distance:Single end;
var Found:array[0..PrioritySignalCount-1] of TCandidate;
  I,J,N:Integer; A,B,D:TVector3; Limit,Travel,Step,L:Single;
  Cursor:TPathPosition; ElevationOffset:Single;
  Legs:array[0..32] of record Start,Dir:TVector3;At,Len:Single end;

  procedure Consider(const R:TTravelRoad;const Entry,Stop:TVector3;Node:Int64);
  var Approach,Delta:TVector3; LengthXZ,Along,Side,Distance:Single;
    K,S,Green:Integer; C:TCandidate;
  begin
    if (Node<=0) or (Node>MaxSignalNode) then Exit;
    Approach:=Stop-Entry;
    LengthXZ:=Hypot(Approach.X,Approach.Z);
    if LengthXZ<0.1 then Exit;
    Approach:=Approach*(1/LengthXZ);
    if Abs(Approach.Z)>=Abs(Approach.X) then Green:=SignalGreenZ
    else Green:=SignalGreenX;
    for K:=0 to N-1 do with Legs[K] do begin
      if Dir.X*Approach.X+Dir.Z*Approach.Z<0.88 then Continue;
      Delta:=Stop-Start;
      Along:=Delta.X*Dir.X+Delta.Z*Dir.Z;
      if (Along<0) or (At+Along>Limit+0.1) then Continue;
      { Four-metre route chords can cut inside a tight bend. Include the
        endpoint of an inbound leg when the control node sits just beyond
        that chord, within the width of the same approach. }
      Side:=Abs(Delta.X*Dir.Z-Delta.Z*Dir.X);
      if Sqr(Side)+Sqr(Max(0.0,Along-Len))>Sqr(Min(7.5,R.Width*0.5+0.85)) then Continue;
      if ((R.Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0) and
         (Abs(Delta.Y-Dir.Y*Along)>2.0+Min(2.0,0.055*(At+Along))) then Continue;
      Distance:=At+Along;
      for S:=0 to High(Found) do if Found[S].Node=Node then Exit;
      C.Node:=Node; C.Green:=Green; C.Distance:=Distance;
      for S:=0 to High(Found) do begin
        if (Found[S].Node=0) or (C.Distance<Found[S].Distance) then begin
          if S<High(Found) then Found[S+1]:=Found[S];
          Found[S]:=C;
          Exit;
        end;
      end;
      Exit;
    end;
  end;

begin
  Limit:=SignalLookAhead(Speed);
  if (Limit=0) or (Length(Roads)=0) then Exit;
  { Walk the route in short chords, or project the live heading when free
    steering. Reject a parallel road, the opposite approach and other decks. }
  N:=0;
  if (Path<>nil) and (Path.PointCount>=2) then begin
    Cursor:=Path.Position;
    A:=Path.RoadCenterAt(Cursor); Travel:=0;
    { GPX/FIT centre lines may be flat or use a different elevation datum.
      Start on the physical deck. Preserve relative grade along the route. }
    ElevationOffset:=Position.Y-A.Y;
    A.Y:=Position.Y;
    while (Travel<Limit-0.01) and (N<Length(Legs)) do begin
      Step:=Min(4.0,Limit-Travel);
      Path.AdvanceFollow(Cursor,Step);
      B:=Path.RoadCenterAt(Cursor); B.Y:=B.Y+ElevationOffset; D:=B-A;
      L:=Hypot(D.X,D.Z);
      if L>0.1 then begin
        Legs[N].Start:=A; Legs[N].Dir:=D*(1/L);
        Legs[N].At:=Travel; Legs[N].Len:=L;
        Inc(N);
      end;
      A:=B; Travel:=Travel+Step;
    end;
  end else begin
    L:=Hypot(Forward.X,Forward.Z);
    if L<0.1 then Exit;
    Legs[0].Start:=Position; Legs[0].Dir:=Forward*(1/L);
    Legs[0].At:=0; Legs[0].Len:=Limit; N:=1;
  end;
  FillChar(Found,SizeOf(Found),0);
  for I:=0 to High(Roads) do with Roads[I] do begin
    if ((Traffic.Flags and (TRAFFIC_SIGNAL_A or TRAFFIC_SIGNAL_B))=0)
       or not MotorRoad(Traffic) then Continue;
    if (Traffic.Flags and (TRAFFIC_SIGNAL_B or TRAFFIC_FORWARD))=
       (TRAFFIC_SIGNAL_B or TRAFFIC_FORWARD) then Consider(Roads[I],A,B,Traffic.NodeB);
    if (Traffic.Flags and (TRAFFIC_SIGNAL_A or TRAFFIC_BACKWARD))=
       (TRAFFIC_SIGNAL_A or TRAFFIC_BACKWARD) then Consider(Roads[I],B,A,Traffic.NodeA);
  end;
  for J:=0 to High(Found) do if Found[J].Node<>0 then
    RequestSignalPriority(Found[J].Node,Found[J].Green,Normal);
end;



function FindCompanionStartBehind(Path:TGamePath;const Start:TPathPosition;
  MaxBehind:Single;out Position:TPathPosition;out Behind:Single;
  LateJoin:Boolean):Boolean;
var Candidate,A,B,V,D:TVector3;Cursor,Next:TPathPosition;
    Step:Integer;T:Single;Clear:Boolean;
begin
  Result:=False;Position:=Start;Behind:=4;
  { A companion who could not wait at the start must not materialize
    in the middle of the moving group or in a normal following camera.
    Keep the spawn independent of the current view and replay angle. }
  if LateJoin then Behind:=16;
  if (Path=nil)or(Path.PointCount<2)then Exit;
  { The front 12 m must remain free for acceleration and steering. Sampling
    every 1 m with a 2.8 m clearance is conservative even at sharp bends. }
  while Behind<=Min(24,MaxBehind)do begin
    Position:=Start;Path.AdvanceFollow(Position,-Behind);
    Candidate:=Path.RoadCenterAt(Position);Cursor:=Start;Clear:=True;
    if LateJoin then begin
      D:=Candidate-Path.RoadCenterAt(Start);D.Y:=0;
      if D.LengthSqr<Sqr(12.0) then begin Behind:=Behind+4;Continue end;
    end;
    for Step:=1 to 12 do begin
      Next:=Cursor;Path.AdvanceFollow(Next,1);
      A:=Path.RoadCenterAt(Cursor);B:=Path.RoadCenterAt(Next);
      V:=B-A;V.Y:=0;D:=Candidate-A;D.Y:=0;
      T:=0;if V.LengthSqr>1e-8 then T:=EnsureRange(TVector3.DotProduct(D,V)/V.LengthSqr,0,1);
      if (D-V*T).LengthSqr<Sqr(2.8)then begin Clear:=False;Break end;
      Cursor:=Next;
    end;
    if Clear then Exit(True);
    Behind:=Behind+4;
  end;
end;

procedure BindTrafficConstraints(Manager:TLaneManager;Agent:TPhysicalAgent);
begin
  Agent.State.LaneOffsetExternal:=True;
  Agent.State.TrafficTag:=Agent;
  Agent.State.TrafficMoveConstraint:=@Manager.ConstrainMovement;
  Agent.State.TrafficHeadingConstraint:=@Manager.ConstrainHeading;
end;

procedure ClearTrafficConstraints(Agent:TPhysicalAgent);
begin
  Agent.State.LaneOffsetExternal:=False;
  Agent.State.TrafficMoveConstraint:=nil;
  Agent.State.TrafficHeadingConstraint:=nil;
  Agent.State.TrafficSpeedLimit:=MaxSpeed;
  Agent.State.TrafficLookAhead:=0;Agent.State.ObstacleWaitSeconds:=0;
  Agent.State.TrafficSteeringActive:=False;Agent.State.TrafficBacking:=False;
end;

procedure PlaceTrafficStartSlot(Manager:TLaneManager;Agent:TPhysicalAgent;Slot:Integer);
var P:TPathPosition;
begin
  if(Manager=nil)or(Agent=nil)or(Agent.Path.PointCount<2)then Exit;
  if Agent.State.FreeTravel then begin RegisterTrafficAgent(Manager,Agent);Exit end;
  if(Slot>0)and(Slot<8)and(Agent.State.CumulativeDistance<0.1)then begin
    P:=Agent.Path.Position;Agent.Path.AdvanceFollow(P,Slot*3.0);Agent.TeleportToPath(P);
    Agent.State.CumulativeDistance:=Slot*3.0;
  end;
  PlaceTrafficAgent(Manager,Agent);
end;

function RegisterTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent): TLaneRiderHandle;
begin
  Result := -1;
  if (Manager=nil) or (Agent=nil) then Exit;
  Result := Manager.FindRider(Agent);
  if Result<0 then Result:=Manager.RegisterRider(Agent);
  { Travel changes retain the actor identity, but not the previous footprint. }
  if Agent.State.Walking then Manager.SetParticipantShape(Result,tpkPedestrian,0.35,0.30,1.8)
  else Manager.SetParticipantShape(Result,tpkRider,1.1,0.45,1.75);
  if Agent.State.FreeTravel then begin
    BindTrafficConstraints(Manager,Agent);Agent.State.LaneOffsetExternal:=False;
  end else BindTrafficConstraints(Manager,Agent);
  Agent.State.TrafficSpeedLimit:=MaxSpeed;
end;

procedure PlaceTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent);
var H, Row: Integer; P, Start: TPathPosition; Center, Dir, Right: TVector3;
    Offset, Advance, Width: Single; Found: Boolean;
begin
  if (Manager=nil) or (Agent=nil) or (Agent.Path.PointCount<2) then Exit;
  if Agent.State.FreeTravel then begin RegisterTrafficAgent(Manager,Agent);Exit end;
  H:=RegisterTrafficAgent(Manager,Agent);
  if Agent.State.Walking then
    Manager.SetPedestrianLine(H,PedestrianEdge(Agent.Path.RoadWidthAt(Agent.Path.Position)));
  Manager.InvalidateRiderPose(H);
  Start:=Agent.Path.Position; Advance:=0; Found:=False;
  for Row:=0 to Manager.RiderCount do begin
    P:=Start; Agent.Path.AdvanceFollow(P,Advance);
    Center:=Agent.Path.RoadCenterAt(P); Dir:=Agent.Path.FollowDirectionXZ(P);
    Center.Y:=Agent.State.LastGroundY; { preserve the resolved start ground, not raw FIT elevation }
    Width:=Agent.Path.LaneGuideWidthAt(P,not Agent.State.Walking);
    if Manager.ReservePlacement(H,Center,Dir,Width,Offset) then begin Found:=True;Break end;
    Advance:=Advance+2.5;
  end;
  if not Found then Exit;
  Agent.TeleportToPath(P);
  Right:=Vector3(-Dir.Z,0,Dir.X);
  Agent.State.WorldPosition:=Center+Right*Offset;
  Agent.State.PrevWorldPosition:=Agent.State.WorldPosition;
  Agent.State.LaneOffset:=Offset;
  Agent.State.CumulativeDistance:=Agent.State.CumulativeDistance+Advance;
  if Agent.Actor.Transform<>nil then Agent.Actor.Transform.Translation:=Agent.State.WorldPosition;
  if Agent.Physics<>nil then Agent.Physics.UpdateVisualGroundPlacement(0);
  Manager.SetRiderPose(H,Agent.State.WorldPosition,Dir,Width,Offset,Agent.State.CurrentSpeed);
end;

{$I GameRiderBypass.inc}

{ At an inside corner the two offset straight lines meet BEFORE the
  centreline vertex. Joining samples on opposite sides of the vertex
  directly can send the forecast backwards, then across the other lane.
  Join the two tangents at their offset intersection with a quadratic arc.
  Only the announced path changes; exact road centres, walls and the
  continuous physical sweep are still authoritative. }
function RoundRiderIntent(Path:TGamePath;const Pos:TPathPosition;
  const Dir:TVector3;Offset:Single;var P:TVector3;Shift:PSingle=nil):Boolean;
const Reach=5.0;
var Along,Span,Dot,Join,Half,T:Single;I:Integer;
    Next:TPathPosition;Incoming,Outgoing,Base,Q,Tangent:TVector3;
begin
  Result:=False;
  if Path.PointCount<3 then Exit;
  Span:=Path.FollowTangent(Pos).Length;
  Along:=Pos.T*Span;
  if Min(Along,Span-Along)>Reach then Exit;
  Next:=Pos;
  if Along<Span-Along then begin
    if Pos.Segment<=0 then Exit;
    Next.Segment:=Pos.Segment-1;Next.T:=1;
    Incoming:=Path.FollowDirectionXZ(Next);Outgoing:=Dir;
  end else begin
    if Pos.Segment>=Path.PointCount-2 then Exit;
    Next.Segment:=Pos.Segment+1;Next.T:=0;Along:=Along-Span;
    Incoming:=Dir;Outgoing:=Path.FollowDirectionXZ(Next);
  end;
  Dot:=TVector3.DotProduct(Incoming,Outgoing);
  if (Dot>0.95) or (Dot< -0.5) or (Path.TrafficWidthAt(Next)<3.5) then Exit;
  Half:=Min(Reach,Min(Span,Path.FollowTangent(Next).Length)*0.5);
  if (Half<1) or (Abs(Along)>=Half) then Exit;
  Join:=Offset*(Incoming.X*Outgoing.Z-Incoming.Z*Outgoing.X)/(1+Dot);
  if Join>=Half then Exit;
  T:=(Along+Half)/(2*Half);
  Base:=Path.RoadCenterAt(Next)-Incoming*Half+Vector3(-Incoming.Z,0,Incoming.X)*Offset;
  if Shift<>nil then begin
    { At the apex, station on the incoming or outgoing straight jumps.
      Project the current pose onto this same arc, once per intent. }
    for I:=1 to 3 do begin
      Q:=Base+(Incoming*(2*T)+(Outgoing-Incoming)*(T*T))*(Half-Join);
      Tangent:=(Incoming+(Outgoing-Incoming)*T)*(2*(Half-Join));
      T:=EnsureRange(T+TVector3.DotProduct(P-Q,Tangent)/Max(0.01,Tangent.LengthSqr),0,1);
    end;
    Shift^:=(2*T-1)*Half-Along;
  end;
  Q:=Base+(Incoming*(2*T)+(Outgoing-Incoming)*(T*T))*(Half-Join);
  P.X:=Q.X;P.Z:=Q.Z;Result:=True;
end;

procedure PublishRiderIntent(Manager:TLaneManager;Handle:Integer;A:TPhysicalAgent);
var Intent:TTrafficIntent;I:Integer;S,Offset,BaseY,Target,Blend,Transition,FutureOffset,Span,PreviousS,Width,StartWidth:Single;
  Cursor:TPathPosition;P,Dir,Center,Correction,Prev:TVector3;
  Rounded,OnArc:Boolean;Meters,ArcShift:Single;
  PreviousDir:TVector3;
  procedure RecordTurn;
  var Dot,After,AtM:Single;
  begin
    { Use the headings of the actual road legs. A single corner can
      straddle a sample. Measuring turns between the sampled chords
      then gives two smaller angles and loses the intersection. }
    if (Intent.Count=0) or (Intent.TurnSide<>0) or A.State.Walking or
       (Meters< -6) then Exit;
    Dot:=TVector3.DotProduct(PreviousDir,Dir);
    if Dot>=0.8 then Exit;
    After:=Cursor.T*A.Path.FollowTangent(Cursor).Length;
    AtM:=Meters-(Meters-Intent.Points[Intent.Count-1].Distance)*
      EnsureRange(After/Max(0.01,S-PreviousS),0,1);
    { Ignore a reversal behind the start of the outbound leg. }
    if (AtM< -6) or ((AtM<=0.01) and (Dot< -0.94)) then Exit;
    Intent.TurnSide:=Sign(PreviousDir.X*Dir.Z-PreviousDir.Z*Dir.X);
    Intent.TurnDistance:=AtM;
  end;
begin
  Intent:=Default(TTrafficIntent);
  Intent.Ready:=A.State.AutoMove and((A.State.CurrentSpeed>0.15)or
    (A.State.AppliedPowerWatts>0)or(A.State.Walking and(A.State.TravelTargetSpeed>0)));
  Intent.DesiredSpeed:=A.State.CurrentSpeed;
  if Intent.Ready then Intent.DesiredSpeed:=Max(Intent.DesiredSpeed,
    Min(12,Sqrt(Max(0,A.State.AppliedPowerWatts)/5)));
  if A.State.Walking then Intent.DesiredSpeed:=Max(A.State.CurrentSpeed,A.State.TravelTargetSpeed);
  Span:=Max(75,Intent.DesiredSpeed*10+15);
  if A.State.FreeTravel then begin
    Intent.Count:=2;Intent.Points[0].Distance:=-15;Intent.Points[1].Distance:=Span;
    Intent.Points[0].Position:=A.State.WorldPosition-A.State.ForwardDir*15;
    Intent.Points[1].Position:=A.State.WorldPosition+A.State.ForwardDir*Span;
  end else begin
    Cursor:=A.Path.Position;Center:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);
    Offset:=TVector3.DotProduct(A.State.WorldPosition-Center,Vector3(-Dir.Z,0,Dir.X));
    Target:=Manager.PlannedOffset(Handle);
    StartWidth:=A.Path.LaneGuideWidthAt(Cursor,not A.State.Walking);
    { During the turn, projecting onto the incoming straight measures
      the bend itself as a lane change. Use the steering lane on the
      arc and anchor it at the real pose below. }
    P:=A.State.WorldPosition;ArcShift:=0;
    if not A.State.Walking and (StartWidth>=3.5) and
       RoundRiderIntent(A.Path,Cursor,Dir,A.State.LaneOffset,P,@ArcShift) then
      Offset:=A.State.LaneOffset
    else P:=Center+Vector3(-Dir.Z,0,Dir.X)*Offset;
    Intent.PlannedOffset:=Target;
    if not A.State.Walking then begin
      Intent.RouteStation:=A.Path.TrafficStation(Cursor,Intent.RouteKey);
      Intent.SignedLegStation:=A.Path.SignedLegStation(Cursor);
    end;
    if A.State.Walking then Transition:=Max(3.0,Abs(Target-Offset)*2.5+A.State.CurrentSpeed*0.35)
    else Transition:=RiderLaneChangeDistance(Target-Offset,A.State.CurrentSpeed);
    BaseY:=A.State.WorldPosition.Y-Center.Y;
    Correction:=A.State.WorldPosition-P;Correction.Y:=0;
    PreviousS:=-15;OnArc:=False;Meters:=0;Prev:=A.State.WorldPosition;PreviousDir:=Dir;
    for I:=0 to 40 do begin
      if I<=5 then S:=-15+I*3 else S:=(I-5)*Span/35;
      Cursor:=A.Path.Position;A.Path.AdvanceFollow(Cursor,S+ArcShift);
      Center:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);
      Blend:=EnsureRange(S/Transition,0,1);Blend:=Blend*Blend*(3-2*Blend);
      Width:=A.Path.TrafficWidthAt(Cursor);
      { A rider entering a centred segment cannot follow a parallel lane.
        Keep the true current position and the same lane change distance. }
      if A.Path.PreparedBuildingRoute and (Width<=0) then
        FutureOffset:=Offset*(1-Blend)
      else begin
        FutureOffset:=Offset+(Target-Offset)*Blend;
        if (S>0) and not A.State.Walking then
          FutureOffset:=TaperedLaneOffset(FutureOffset,StartWidth,A.Path.LaneGuideWidthAt(Cursor))
      end;
      P:=Center+Vector3(-Dir.Z,0,Dir.X)*FutureOffset+Vector3(0,BaseY,0);
      Rounded:=not A.State.Walking and (Width>=3.5) and
        RoundRiderIntent(A.Path,Cursor,Dir,FutureOffset,P);
      if S=0 then Correction:=A.State.WorldPosition-P;
      P:=P+Correction*Exp(-Abs(S)/8);
      { Do not predict a teleport over an open route's terminal seam. }
      if(Intent.Count>0)and((P-Prev).Length>Max(8,(S-PreviousS)*1.75+2))then begin
        if S<=0 then Intent.Count:=0 else Break;
      end;
      { Arrival time and stop distances use the actual lane arc. Keep
        RouteStation on the centreline for ordering bikes on the same road. }
      if S<=0 then Meters:=S
      else if OnArc or Rounded then Meters:=Meters+Max(0.01,(P-Prev).Length)
      else Meters:=Meters+(S-PreviousS);
      OnArc:=Rounded;
      RecordTurn;
      PreviousDir:=Dir;
      Intent.Points[Intent.Count].Position:=P;Intent.Points[Intent.Count].Distance:=Meters;
      Intent.Points[Intent.Count].RoadCenter:=Center+Vector3(0,BaseY,0);
      if not A.State.Walking then
        Intent.Points[Intent.Count].BendSpeedSquared:=Min(Sqr(MaxSpeed),A.Path.BendSpeedSquaredAt(Cursor,FutureOffset));
      Intent.Points[Intent.Count].RoadHalfWidth:=Max(0,Width*0.5);
      Inc(Intent.Count);Prev:=P;PreviousS:=S;
    end;
  end;
  Manager.SetTrafficIntent(Handle,Intent);
end;

procedure UpdateRiderTraffic(Manager: TLaneManager; Dt: Single);
var I: Integer; A: TPhysicalAgent; Center, Dir, Right: TVector3; Width: Single;
    Passage:TPathNarrowPassage;LocalIntent:TTrafficIntent;WasSteering:Boolean;
begin
  if Manager=nil then Exit;
  for I:=0 to Manager.RiderCount-1 do begin
    A:=TPhysicalAgent(Manager.RiderTag(I));
    if A=nil then Continue;
    Manager.SetFreeMotion(I,A.State.FreeTravel);
    if not A.State.FreeTravel and(A.Path.PointCount<2)then Continue;
    if A.State.FreeTravel then begin
      BindTrafficConstraints(Manager,A);A.State.LaneOffsetExternal:=False;
      Manager.SetRiderPose(I,A.State.WorldPosition,A.State.ForwardDir,0,0,A.State.CurrentSpeed);
      Manager.SetNarrowPassage(I,0,False,False,0);
      PublishRiderIntent(Manager,I,A);Continue;
    end;
    Center:=A.Path.RoadCenterAt(A.Path.Position); Dir:=A.Path.FollowDirectionXZ(A.Path.Position);
    Right:=Vector3(-Dir.Z,0,Dir.X); Width:=A.Path.LaneGuideWidthAt(A.Path.Position,not A.State.Walking);
    Manager.SetRiderPose(I,A.State.WorldPosition,Dir,Width,
      TVector3.DotProduct(A.State.WorldPosition-Center,Right),A.State.CurrentSpeed);
    Manager.SetRiderHeading(I,A.State.ForwardDir);
    if A.Path.NarrowPassageAt(A.Path.Position,Max(60,Sqr(A.State.CurrentSpeed)/4+12),Passage)then
      Manager.SetNarrowPassage(I,Passage.Key,Passage.Forward,Passage.Inside,Passage.EntryDistance,Passage.Exclusive)
    else Manager.SetNarrowPassage(I,0,False,False,0);
    { Every participant, including a new or teleported one, publishes
      before the forecast and lane selection. Rebuild only changed lines
      after that decision. The checked bypass keeps its own polyline. }
    if not A.State.TrafficSteeringActive then PublishRiderIntent(Manager,I,A);
  end;
  { Current poses and intentions -> compatible lanes -> reservations -> motion. }
  Manager.Update(Dt,True);
  for I:=0 to Manager.RiderCount-1 do begin
    A:=TPhysicalAgent(Manager.RiderTag(I));if A=nil then Continue;
    if A.State.FreeTravel or(A.Path.PointCount>=2)then begin
      WasSteering:=A.State.TrafficSteeringActive;
      PlanRiderShoulder(Manager,I,A,Dt);
      A.State.TrafficSteeringActive:=not A.State.FreeTravel and
        Manager.BypassTrajectory(I,LocalIntent,A.State.TrafficSteeringTarget);
      A.State.TrafficBacking:=A.State.TrafficSteeringActive and LocalIntent.BackOut;
      { The ordinary direction filter is idle while the checked detour
        steers the bike. Resume from its actual yaw, never from a cached
        turn toward the obstacle or the verge before the detour. }
      if WasSteering and not A.State.TrafficSteeringActive and not A.State.FreeTravel then
        A.Path.SmoothedRouteDir:=A.State.ForwardDir;
      if A.State.TrafficSteeringActive then begin
        LocalIntent.Ready:=A.State.AutoMove and((A.State.CurrentSpeed>0.15)or(A.State.AppliedPowerWatts>0));
        Manager.SetTrafficIntent(I,LocalIntent);
      end else if not A.State.FreeTravel and (WasSteering or Manager.RiderLineChanged(I)) then
        PublishRiderIntent(Manager,I,A);
    end;
  end;
  Manager.ResolveCrossings;
  for I:=0 to Manager.RiderCount-1 do begin
    A:=TPhysicalAgent(Manager.RiderTag(I));
    if A=nil then Continue;
    if not A.State.FreeTravel and(A.Path.PointCount<2)then Continue;
    if A.State.FreeTravel then begin
      BindTrafficConstraints(Manager,A);A.State.LaneOffsetExternal:=False;
      { Free steering remains user controlled; continuous contact is shared. }
      A.State.TrafficSpeedLimit:=Manager.TrafficLimit(I);Continue;
    end;
    BindTrafficConstraints(Manager,A);
    A.State.LaneOffset:=Manager.GetSmoothOffset(I,A.Path.LaneGuideWidthAt(A.Path.Position,not A.State.Walking));
    A.State.TrafficSpeedLimit:=Manager.TrafficLimit(I);
    A.State.TrafficLookAhead:=Manager.TrafficLookAhead(I);
  end;
end;
end.

unit GameRiderTraffic;
{$mode objfpc}{$H+}
interface
uses GamePhysicsCommon, GamePhysicalAgent, GamePath;
function RegisterTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent): TLaneRiderHandle;
procedure PlaceTrafficAgent(Manager: TLaneManager; Agent: TPhysicalAgent);
procedure PlaceTrafficStartSlot(Manager:TLaneManager;Agent:TPhysicalAgent;Slot:Integer);
{ A negative route distance is not necessarily physically behind the rider:
  the loop seam may double back or cross the outgoing branch. Check the
  starting corridor once per spawn, without querying scene geometry. }
function FindCompanionStartBehind(Path:TGamePath;const Start:TPathPosition;
  MaxBehind:Single;out Position:TPathPosition;out Behind:Single):Boolean;
procedure UpdateRiderTraffic(Manager: TLaneManager; Dt: Single);
procedure ClearTrafficConstraints(Agent:TPhysicalAgent);
implementation
uses Math, CastleVectors, GamePedestrianTraffic;

function FindCompanionStartBehind(Path:TGamePath;const Start:TPathPosition;
  MaxBehind:Single;out Position:TPathPosition;out Behind:Single):Boolean;
var Candidate,A,B,V,D:TVector3;Cursor,Next:TPathPosition;
    Step:Integer;T:Single;Clear:Boolean;
begin
  Result:=False;Position:=Start;Behind:=4;
  if (Path=nil)or(Path.PointCount<2)then Exit;
  { The front 12 m must remain free for acceleration and steering. Sampling
    every 1 m with a 2.8 m clearance is conservative even at sharp bends. }
  while Behind<=Min(24,MaxBehind)do begin
    Position:=Start;Path.AdvanceFollow(Position,-Behind);
    Candidate:=Path.RoadCenterAt(Position);Cursor:=Start;Clear:=True;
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
    Width:=Agent.Path.RoadWidthAt(P);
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

procedure PublishRiderIntent(Manager:TLaneManager;Handle:Integer;A:TPhysicalAgent);
var Intent:TTrafficIntent;I:Integer;S,Offset,BaseY,Target,Blend,Transition,FutureOffset,Span,PreviousS:Single;
  Cursor:TPathPosition;P,Dir,Center,Correction,Prev:TVector3;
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
    Intent.PlannedOffset:=Target;
    if not A.State.Walking then Intent.RouteStation:=A.Path.TrafficStation(Cursor,Intent.RouteKey);
    if A.State.Walking then Transition:=Max(3.0,Abs(Target-Offset)*2.5+A.State.CurrentSpeed*0.35)
    else Transition:=RiderLaneChangeDistance(Target-Offset,A.State.CurrentSpeed);
    BaseY:=A.State.WorldPosition.Y-Center.Y;
    Correction:=A.State.WorldPosition-Center-Vector3(-Dir.Z,0,Dir.X)*Offset;Correction.Y:=0;
    PreviousS:=-15;
    for I:=0 to 40 do begin
      if I<=5 then S:=-15+I*3 else S:=(I-5)*Span/35;
      Cursor:=A.Path.Position;A.Path.AdvanceFollow(Cursor,S);
      Center:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);
      Blend:=EnsureRange(S/Transition,0,1);Blend:=Blend*Blend*(3-2*Blend);
      FutureOffset:=Offset+(Target-Offset)*Blend;
      P:=Center+Vector3(-Dir.Z,0,Dir.X)*FutureOffset+Vector3(0,BaseY,0)+Correction*Exp(-Abs(S)/8);
      { Do not predict a teleport over an open route's terminal seam. }
      if(Intent.Count>0)and((P-Prev).Length>Max(8,(S-PreviousS)*1.75+2))then begin
        if S<=0 then Intent.Count:=0 else Break;
      end;
      Intent.Points[Intent.Count].Position:=P;Intent.Points[Intent.Count].Distance:=S;
      Intent.Points[Intent.Count].RoadCenter:=Center+Vector3(0,BaseY,0);
      if not A.State.Walking then
        Intent.Points[Intent.Count].BendSpeedSquared:=Min(Sqr(MaxSpeed),A.Path.BendSpeedSquaredAt(Cursor));
      Intent.Points[Intent.Count].RoadHalfWidth:=Max(0,A.Path.RoadWidthAt(Cursor)*0.5);
      Inc(Intent.Count);Prev:=P;PreviousS:=S;
    end;
  end;
  Manager.SetTrafficIntent(Handle,Intent);
end;

procedure UpdateRiderTraffic(Manager: TLaneManager; Dt: Single);
var I: Integer; A: TPhysicalAgent; Center, Dir, Right: TVector3; Width: Single;
    Passage:TPathNarrowPassage;LocalIntent:TTrafficIntent;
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
      Manager.SetNarrowPassage(I,0,False,False,0);Continue;
    end;
    Center:=A.Path.RoadCenterAt(A.Path.Position); Dir:=A.Path.FollowDirectionXZ(A.Path.Position);
    Right:=Vector3(-Dir.Z,0,Dir.X); Width:=A.Path.RoadWidthAt(A.Path.Position);
    Manager.SetRiderPose(I,A.State.WorldPosition,Dir,Width,
      TVector3.DotProduct(A.State.WorldPosition-Center,Right),A.State.CurrentSpeed);
    Manager.SetRiderHeading(I,A.State.ForwardDir);
    if A.Path.NarrowPassageAt(A.Path.Position,Max(60,Sqr(A.State.CurrentSpeed)/4+12),Passage)then
      Manager.SetNarrowPassage(I,Passage.Key,Passage.Forward,Passage.Inside,Passage.EntryDistance,Passage.Exclusive)
    else Manager.SetNarrowPassage(I,0,False,False,0);
  end;
  { Coherent pose snapshot -> choose reachable lanes -> publish the chosen
    trajectories -> resolve one shared admission -> integrate all bodies. }
  Manager.Update(Dt,True);
  for I:=0 to Manager.RiderCount-1 do begin
    A:=TPhysicalAgent(Manager.RiderTag(I));if A=nil then Continue;
    if A.State.FreeTravel or(A.Path.PointCount>=2)then begin
      PlanRiderShoulder(Manager,I,A,Dt);
      A.State.TrafficSteeringActive:=not A.State.FreeTravel and
        Manager.BypassTrajectory(I,LocalIntent,A.State.TrafficSteeringTarget);
      A.State.TrafficBacking:=A.State.TrafficSteeringActive and LocalIntent.BackOut;
      if A.State.TrafficSteeringActive then begin
        LocalIntent.Ready:=A.State.AutoMove and((A.State.CurrentSpeed>0.15)or(A.State.AppliedPowerWatts>0));
        Manager.SetTrafficIntent(I,LocalIntent);
      end else PublishRiderIntent(Manager,I,A);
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
    A.State.LaneOffset:=Manager.GetSmoothOffset(I,A.Path.RoadWidthAt(A.Path.Position));
    A.State.TrafficSpeedLimit:=Manager.TrafficLimit(I);
    A.State.TrafficLookAhead:=Manager.TrafficLookAhead(I);
  end;
end;
end.

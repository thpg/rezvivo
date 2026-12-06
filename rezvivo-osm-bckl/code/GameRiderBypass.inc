{ One checked local path for both steering and traffic admission. It includes
  the return to the road; checking just a fraction of a distant offset is unsafe. }
procedure PlanRiderShoulder(Manager:TLaneManager;Handle:Integer;A:TPhysicalAgent;Dt:Single);
const Extra:array[0..5]of Single=(0.8,1.6,3,5,9,15);
var Horizon,Offset,HalfRoad,Target,Entry,ReturnAt,Finish,T,Y,SideY,ReferenceY,Step:Single;
  Center,Dir,Right,Previous,P,Edge,Requested,Allowed,Move,StartCenter,Correction,HalfSize:TVector3;
  Cursor:TPathPosition;K,Side,Variant:Integer;Found:Boolean;Plan:TTrafficIntent;
  function CheckSegment(const Destination:TVector3):Boolean;
  var N,J,Fore,Across:Integer;Start,Sample,SideDir:TVector3;Distance:Single;
  begin
    Result:=False;Start:=Previous;Move:=Destination-Start;Move.Y:=0;Distance:=Move.Length;
    if Distance<0.001 then Exit(True);
    Dir:=Move/Distance;SideDir:=Vector3(-Dir.Z,0,Dir.X);N:=Ceil(Distance/0.5);
    for J:=1 to N do begin
      Sample:=Start+(Destination-Start)*(J/N);
      if not A.State.TraversableGroundQuery(Sample.X,Sample.Z,ReferenceY,Y)then Exit;
      Step:=Sqrt(Sqr(Sample.X-Previous.X)+Sqr(Sample.Z-Previous.Z));
      if Abs(Y-ReferenceY)>0.12+Step*0.4 then Exit;
      Sample.Y:=Y;
      for Fore:=-1 to 1 do for Across:=-1 to 1 do if (Fore<>0)or(Across<>0)then begin
        Edge:=Sample+Dir*(Fore*HalfSize.Z)+SideDir*(Across*(HalfSize.X+0.12));
        if not A.State.TraversableGroundQuery(Edge.X,Edge.Z,Y,SideY)or(Abs(SideY-Y)>0.35)then Exit;
      end;
      Requested:=Sample;A.State.PositionConstraint(Previous,Dir,HalfSize,Requested);
      if(Requested-Sample).LengthSqr>0.0001 then Exit;
      if not Manager.CanOccupy(Handle,Sample,Dir)then Exit;
      Move:=Sample-Previous;
      if Assigned(A.State.TrafficMoveConstraint)then begin
        Allowed:=A.State.TrafficMoveConstraint(A.State.TrafficTag,Previous,Move,False);
        if(Allowed-Move).LengthSqr>0.0001 then Exit;
      end;
      Previous:=Sample;ReferenceY:=Y;
    end;
    Result:=True;
  end;
  function AddPoint(Along,Lateral:Single):Boolean;
  var N:Integer;
  begin
    Result:=False;N:=Plan.Count;if N>=Length(Plan.Points)-2 then Exit;
    Cursor:=A.Path.Position;A.Path.AdvanceFollow(Cursor,Along);
    Center:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);Right:=Vector3(-Dir.Z,0,Dir.X);
    P:=Center+Right*Lateral+Correction*Exp(-Along/8);
    if not CheckSegment(P)then Exit;
    Plan.Points[N].Position:=Previous;
    Plan.Points[N].Distance:=Plan.Points[N-1].Distance+(Previous-Plan.Points[N-1].Position).Length;
    Plan.Points[N].RoadCenter:=Center;Plan.Points[N].RoadCenter.Y:=Previous.Y;
    Plan.Points[N].RoadHalfWidth:=Max(0,A.Path.RoadWidthAt(Cursor)*0.5);
    Inc(Plan.Count);Result:=True;
  end;
  function ClearPath(Candidate,EntryLength:Single):Boolean;
  var N,J:Integer;
  begin
    Result:=False;Previous:=A.State.WorldPosition;ReferenceY:=Previous.Y;
    Plan:=Default(TTrafficIntent);Plan.Count:=1;Plan.Ready:=True;
    Plan.Points[0].Position:=Previous;Plan.Points[0].RoadCenter:=StartCenter;
    Plan.Points[0].RoadCenter.Y:=Previous.Y;Plan.Points[0].RoadHalfWidth:=HalfRoad;
    ReturnAt:=Max(EntryLength+2,Horizon-9);
    Finish:=ReturnAt+Max(6,Abs(Candidate)*2);
    N:=Max(1,Ceil(Sqrt(Sqr(EntryLength)+Sqr(Candidate-Offset))/2));
    for J:=1 to N do begin
      T:=J/N;if not AddPoint(EntryLength*T,Offset+(Candidate-Offset)*T)then Exit;
    end;
    N:=Max(1,Ceil((ReturnAt-EntryLength)/3));
    for J:=1 to N do if not AddPoint(EntryLength+(ReturnAt-EntryLength)*J/N,Candidate)then Exit;
    N:=Max(3,Ceil((Finish-ReturnAt)/2));
    for J:=1 to N do begin
      T:=J/N;if not AddPoint(ReturnAt+(Finish-ReturnAt)*T,Candidate*(1-T))then Exit;
    end;
    Result:=True;
  end;
begin
  if A.State.FreeTravel or A.State.Walking or not A.State.AutoMove then Exit;
  { A pending retry must not erase the currently checked steering corridor.
    Otherwise every frame between the half-second probes falls back to the
    obstructed centreline and re-blocks the whole crossing. }
  if not Manager.BypassProbe(Handle,Dt,Horizon,A.State.ObstacleWaitSeconds>1.2)then Exit;
  if not Assigned(A.State.TraversableGroundQuery)or not Assigned(A.State.PositionConstraint)then Exit;
  HalfSize:=A.State.CollisionHalfSize;
  Cursor:=A.Path.Position;StartCenter:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);
  Right:=Vector3(-Dir.Z,0,Dir.X);Offset:=TVector3.DotProduct(A.State.WorldPosition-StartCenter,Right);
  Correction:=A.State.WorldPosition-StartCenter-Right*Offset;Correction.Y:=0;
  HalfRoad:=A.Path.RoadWidthAt(Cursor)*0.5;Found:=False;Target:=0;
  for K:=-2 to High(Extra)do begin
    if Found then Break;
    for Side:=0 to 1 do begin
      if K=-2 then Target:=HalfRoad*0.66
      else if K=-1 then Target:=Max(0,HalfRoad-HalfSize.X-0.2)
      else Target:=HalfRoad+Extra[K];
      if(Offset<0)xor(Side=1)then Target:=-Target;
      for Variant:=0 to 2 do begin
        Entry:=Max(3,Abs(Target-Offset)*2);
        if Variant=1 then Entry:=1.0 else if Variant=2 then Entry:=0.2;
        if ClearPath(Target,Entry)then begin Found:=True;Break end;
      end;
      if Found then Break;
    end;
  end;
  if Found then Manager.SetBypassTrajectory(Handle,Plan,Target);
end;

{ One checked local path for both steering and traffic admission. It includes
  the return to the road; checking just a fraction of a distant offset is unsafe. }
procedure PlanRiderShoulder(Manager:TLaneManager;Handle:Integer;A:TPhysicalAgent;Dt:Single);
const Extra:array[0..5]of Single=(0.8,1.6,3,5,9,15);
var Horizon,Offset,HalfRoad,Target,Entry,ReturnAt,Finish,T,Y,SideY,ReferenceY,Step:Single;
  Center,Dir,Right,Previous,P,Edge,Requested,Allowed,Move,StartCenter,Correction,HalfSize:TVector3;
  Cursor:TPathPosition;K,Side,Variant,GiveRoomTo:Integer;Found,KeepRight,AllowWide,OnRoad:Boolean;Plan:TTrafficIntent;
  function CheckSegment(const Destination:TVector3;FromContact:Boolean=False):Boolean;
  var N,J,Fore,Across:Integer;Start,Sample,SideDir:TVector3;Distance:Single;
  begin
    Result:=False;Start:=Previous;Move:=Destination-Start;Move.Y:=0;Distance:=Move.Length;
    if Distance<0.001 then Exit(True);
    Dir:=Move/Distance;
    if (Plan.Count=1) and not Plan.BackOut and Assigned(A.State.TrafficHeadingConstraint) then begin
      Allowed:=A.State.TrafficHeadingConstraint(A.State.TrafficTag,Start,A.State.ForwardDir,Dir,False);
      if (Allowed-Dir).LengthSqr>0.00001 then Exit;
    end;
    SideDir:=Vector3(-Dir.Z,0,Dir.X);N:=Ceil(Distance/0.5);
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
      { The optional passing margin can already contain a neighbour at the
        start of an escape. Sweep the real bodies throughout, then require
        the full margin again at its endpoint. }
      if (not FromContact or (J=N)) and not Manager.CanOccupy(Handle,Sample,Dir)then Exit;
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
  procedure BeginPlan;
  begin
    Plan:=Default(TTrafficIntent);Plan.Count:=1;Plan.Ready:=True;
    Previous:=A.State.WorldPosition;ReferenceY:=Previous.Y;
    Plan.Points[0].Position:=Previous;Plan.Points[0].RoadCenter:=StartCenter;
    Plan.Points[0].RoadCenter.Y:=Previous.Y;Plan.Points[0].RoadHalfWidth:=HalfRoad;
  end;
  { Close to a right turn the shoulder offset can jump across
    the inside of the corner. Try the ordinary exit lane first,
    checking the entire segment against ground, walls and traffic. }
  function TryCornerExit:Boolean;
  var ExitDir,Vertex,D:TVector3;Remaining,Width,Distance,Side,Along:Single;
  begin
    Result:=False;
    if (A.State.ObstacleWaitSeconds<0.45) or (A.State.CurrentSpeed>0.15) or
       (Cursor.Segment>=A.Path.PointCount-2) or (HalfRoad<2.25) then Exit;
    Remaining:=A.Path.FollowTangent(Cursor).Length*(1-Cursor.T);
    if Remaining>HalfRoad+HalfSize.X then Exit;
    Inc(Cursor.Segment);Cursor.T:=0;
    ExitDir:=A.Path.FollowDirectionXZ(Cursor);
    if (Dir.X*ExitDir.Z-Dir.Z*ExitDir.X<0.6) or
       (TVector3.DotProduct(Dir,ExitDir)< -0.5) then Exit;
    Width:=A.Path.TrafficWidthAt(Cursor);
    Distance:=Min(6.0,A.Path.FollowTangent(Cursor).Length-0.1);
    if (Width<4.5) or (Distance<3) then Exit;
    Vertex:=A.Path.RoadCenterAt(Cursor);
    D:=A.State.WorldPosition-Vertex;
    Along:=TVector3.DotProduct(D,ExitDir);
    Side:=ExitDir.X*D.Z-ExitDir.Z*D.X;
    if (Side<HalfSize.X) or (Side>Width*0.5+HalfSize.X) or (Along>=Distance-1) then Exit;
    BeginPlan;
    if not AddPoint(Remaining+Distance,Width*0.25) then Exit;
    if not Manager.BypassEntryClear(Handle,Plan) then Exit;
    Manager.SetBypassTrajectory(Handle,Plan,Width*0.25);
    Result:=True;
  end;
  function TryBackOut:Boolean;
  const Retreat:array[0..2] of Single=(0.8,1.3,1.9);
  var I:Integer;Origin,Forward,RoadDir,Pivot,ExitPoint,ExitDir:TVector3;
  begin
    Result:=False;
    if (A.State.ObstacleWaitSeconds<0.45) or (A.State.CurrentSpeed>0.14) or
       (A.State.AppliedPowerWatts<=0) or ((GiveRoomTo<0) and (A.State.TrafficSpeedLimit<0.3)) or
       not Assigned(A.State.TrafficMoveConstraint) or not Assigned(A.State.TrafficHeadingConstraint) then Exit;
    Origin:=A.State.WorldPosition;Forward:=A.State.ForwardDir;
    Allowed:=A.State.TrafficMoveConstraint(A.State.TrafficTag,Origin,Forward*0.4,False);
    if (GiveRoomTo<0) and (Allowed.Length>0.12) then Exit;
    RoadDir:=A.Path.FollowDirectionXZ(A.Path.Position);
    ExitPoint:=StartCenter+RoadDir*4;ExitPoint.Y:=Origin.Y;
    for I:=0 to High(Retreat) do begin
      Plan:=Default(TTrafficIntent);Plan.Count:=1;Plan.Ready:=True;Plan.BackOut:=True;
      Plan.Points[0].Position:=Origin;Plan.Points[0].RoadCenter:=StartCenter;
      Plan.Points[0].RoadHalfWidth:=HalfRoad;
      Previous:=Origin;ReferenceY:=Origin.Y;
      if (GiveRoomTo>=0) and (Retreat[I]<1.0) then Continue;
      if not CheckSegment(Origin-Forward*Retreat[I],True) then Continue;
      Pivot:=Previous;
      if GiveRoomTo>=0 then begin
        Plan.Count:=2;Plan.Points[1]:=Plan.Points[0];Plan.Points[1].Position:=Pivot;
        Plan.Points[1].Distance:=(Pivot-Origin).Length;
        if not Manager.BypassEntryClear(Handle,Plan) then Continue;
        Manager.SetBypassTrajectory(Handle,Plan,Offset,GiveRoomTo);
        Exit(True);
      end;
      ExitDir:=ExitPoint-Pivot;ExitDir.Y:=0;
      if ExitDir.LengthSqr<0.01 then Continue;
      ExitDir:=ExitDir.Normalize;
      Allowed:=A.State.TrafficHeadingConstraint(A.State.TrafficTag,Pivot,Forward,ExitDir,False);
      if (Allowed-ExitDir).LengthSqr>0.00001 then Continue;
      Plan.Count:=2;Plan.Points[1]:=Plan.Points[0];Plan.Points[1].Position:=Pivot;
      Plan.Points[1].Distance:=(Pivot-Origin).Length;
      if not CheckSegment(ExitPoint) then Continue;
      Plan.Count:=3;Plan.Points[2]:=Plan.Points[0];Plan.Points[2].Position:=Previous;
      Plan.Points[2].RoadCenter:=ExitPoint;
      Plan.Points[2].Distance:=Plan.Points[1].Distance+(Previous-Pivot).Length;
      if not Manager.BypassEntryClear(Handle,Plan) then Continue;
      Manager.SetBypassTrajectory(Handle,Plan,0);
      Exit(True);
    end;
  end;
  function ClearPath(Candidate,EntryLength:Single):Boolean;
  var N,J:Integer;Rejoin:Single;
  begin
    Result:=False;BeginPlan;
    ReturnAt:=Max(EntryLength+2,Horizon-9);
    Finish:=ReturnAt+Max(6,Abs(Candidate)*2);
    { An on-road move ends on an ordinary lane with the front wheel
      past the obstruction. A moving bicycle ahead need not have cleared
      a 17 m return corridor before we can even start steering. }
    if OnRoad then ReturnAt:=Max(EntryLength+0.5,HalfSize.Z+0.8);
    N:=Max(1,Ceil(Sqrt(Sqr(EntryLength)+Sqr(Candidate-Offset))/2));
    for J:=1 to N do begin
      T:=J/N;if not AddPoint(EntryLength*T,Offset+(Candidate-Offset)*T)then Exit;
    end;
    N:=Max(1,Ceil((ReturnAt-EntryLength)/3));
    for J:=1 to N do if not AddPoint(EntryLength+(ReturnAt-EntryLength)*J/N,Candidate)then Exit;
    if OnRoad then Exit(True);
    { Rejoin the directed lane instead of steering at the centre line
      beside queued oncoming cars. Narrow paths still use the centre. }
    Cursor:=A.Path.Position;A.Path.AdvanceFollow(Cursor,Finish);
    Rejoin:=A.Path.TrafficWidthAt(Cursor);
    if Rejoin>=4.5 then Rejoin:=Rejoin*0.25 else Rejoin:=0;
    N:=Max(3,Ceil((Finish-ReturnAt)/2));
    for J:=1 to N do begin
      T:=J/N;if not AddPoint(ReturnAt+(Finish-ReturnAt)*T,Candidate+(Rejoin-Candidate)*T)then Exit;
    end;
    Result:=True;
  end;
begin
  if A.State.FreeTravel or A.State.Walking or not A.State.AutoMove then Exit;
  { A pending retry must not erase the currently checked steering corridor.
    Otherwise every frame between the half-second probes falls back to the
    obstructed centreline and re-blocks the whole crossing. }
  GiveRoomTo:=-1;
  if A.State.ObstacleWaitSeconds>=0.45 then GiveRoomTo:=Manager.RiderNeedingRoom(Handle,Dt);
  if (GiveRoomTo<0) and not Manager.BypassProbe(Handle,Dt,Horizon,KeepRight,A.State.ObstacleWaitSeconds>=0.45)then Exit;
  if not Assigned(A.State.TraversableGroundQuery)or not Assigned(A.State.PositionConstraint)then Exit;
  HalfSize:=A.State.CollisionHalfSize;
  Cursor:=A.Path.Position;StartCenter:=A.Path.RoadCenterAt(Cursor);Dir:=A.Path.FollowDirectionXZ(Cursor);
  Right:=Vector3(-Dir.Z,0,Dir.X);Offset:=TVector3.DotProduct(A.State.WorldPosition-StartCenter,Right);
  Correction:=A.State.WorldPosition-StartCenter-Right*Offset;Correction.Y:=0;
  HalfRoad:=A.Path.RoadWidthAt(Cursor)*0.5;
  if GiveRoomTo>=0 then begin TryBackOut;Exit end;
  if TryCornerExit then Exit;
  Found:=False;Target:=0;
  OnRoad:=Manager.OnRoadBypass(Handle);
  AllowWide:=not KeepRight and Manager.WideBypassAllowed(Handle);
  { Also try the middle and inner part of our own lane. At 7.5 m road
    width the old first choice was only 0.9 m from a curbside spectator,
    followed immediately by the opposite lane. }
  for K:=-4 to High(Extra)do begin
    if (K< -2) and not OnRoad then Continue;
    if OnRoad and (K>=0) then Break;
    { Check the near verge before leaving a two-way street. Wait
      behind a motor queue if the right edge has no safe support. }
    if Found or ((K>1) and not AllowWide) then Break;
    for Side:=0 to 1 do begin
      if KeepRight and (Side<>0) then Break;
      if K=-4 then Target:=HalfRoad*0.50
      else if K=-3 then Target:=Max(HalfSize.X+0.20,HalfRoad*0.27)
      else if K=-2 then Target:=HalfRoad*0.66
      else if K=-1 then Target:=Max(0,HalfRoad-HalfSize.X-0.2)
      else Target:=HalfRoad+Extra[K];
      if not KeepRight and ((Offset<0)xor(Side=1))then Target:=-Target;
      { A shallow departure straightens the bike first. The old minimum
        angle (about 27 degrees) swung its tail back into the opposite
        queue and rejected a clear strip immediately in front of it. }
      for Variant:=-1 to 2 do begin
        Entry:=Max(3,Abs(Target-Offset)*2);
        if Variant<0 then begin
          if (Entry>=Horizon-9) or (K>1) then Continue;
          Entry:=Min(Max(6,Abs(Target-Offset)*5),Horizon-9);
        end;
        if Variant=1 then Entry:=1.0 else if Variant=2 then Entry:=0.2;
        if ClearPath(Target,Entry) and Manager.BypassEntryClear(Handle,Plan) then begin
          Found:=True;Break
        end;
      end;
      if Found then Break;
    end;
  end;
  if Found then Manager.SetBypassTrajectory(Handle,Plan,Target)
  else TryBackOut;
end;

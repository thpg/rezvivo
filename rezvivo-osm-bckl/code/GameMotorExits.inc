{ A shallow one-way slip road often starts at the *axis* of the avenue.
  Following both centrelines with different lane offsets sends a car across
  the avenue and back before a right exit. In the shared pavement, keep
  the outside edge of the exit on the outside edge of the through lanes.
  Only the motor planner sees this corridor. Node IDs, guide steps, widths,
  elevations and the source geometry used for cycling and drawing survive. }
procedure FitMotorExits(const Source:TTravelRoads;var Roads:TTravelRoads;
  Outgoing,Incoming:TMotorAdjacency);
const
  Structures=TRAFFIC_BRIDGE or TRAFFIC_TUNNEL or TRAFFIC_ROUNDABOUT;
  AtA=TRAFFIC_SIGNAL_A or TRAFFIC_STOP_A or TRAFFIC_YIELD_A;
  AtB=TRAFFIC_SIGNAL_B or TRAFFIC_STOP_B or TRAFFIC_YIELD_B;
var
  I,Entry:Integer;Node:Int64;InList,OutList:TMotorEdges;Copied:Boolean;
  function Axis(Edge:Integer;out A,B:TVector3):Boolean;
  var R:TTravelRoad;
  begin
    R:=Source[Edge div 2];
    Result:=not R.Bridge and ((R.Traffic.Flags and Structures)=0) and
      (R.Traffic.Layer=Source[I].Traffic.Layer) and
      (((R.Traffic.Flags xor Source[I].Traffic.Flags) and TRAFFIC_LEFT_HAND)=0) and
      ((R.Traffic.Flags and (TRAFFIC_FORWARD or TRAFFIC_BACKWARD))<>
        (TRAFFIC_FORWARD or TRAFFIC_BACKWARD));
    if Odd(Edge) then begin A:=R.B;B:=R.A end else begin A:=R.A;B:=R.B end;
  end;
  function Controlled(Edge:Integer;Ending:Boolean):Boolean;
  var Mask:LongWord;
  begin
    if Ending=Odd(Edge) then Mask:=AtA else Mask:=AtB;
    Result:=(Source[Edge div 2].Traffic.Flags and Mask)<>0;
  end;
  procedure Fit(Through,Branch:Integer);
  const MaxEdges=4;
  var
    Parts:array[0..MaxEdges-1] of Integer;
    Points:array[0..MaxEdges] of TVector3;
    A,B,C,D,U,V,Tangent,Outside,Dir,Origin:TVector3;
    Wide,Narrow,Anchor,Span,Along,Outward,PrevAlong,PrevOut:Single;
    J,K,N,Edge:Integer;NextNode:Int64;Prev,Next:TMotorEdges;
  begin
    Wide:=Source[Through div 2].Width;Narrow:=Source[Branch div 2].Width;
    if (Abs(Wide-Source[I].Width)>0.6) or (Wide-Narrow<2.8) or
       (Source[Through div 2].WayId<>Source[I].WayId) then Exit;
    if not Axis(Entry,A,B) or not Axis(Through,C,D) or Controlled(Entry,True) or
       Controlled(Through,False) or ((B-C).Length>0.15) then Exit;
    Tangent:=D-C;Tangent.Y:=0;Span:=Tangent.Length;Tangent:=Tangent/Span;
    Dir:=B-A;Dir.Y:=0;
    if TVector3.DotProduct(Dir.Normalize,Tangent)<0.995 then Exit;
    Outside:=TrafficRight(Tangent);
    if (Source[I].Traffic.Flags and TRAFFIC_LEFT_HAND)<>0 then Outside:=-Outside;
    Anchor:=(Min(Source[I].Width,Wide)-Narrow)*0.5-0.09;
    Origin:=C;PrevAlong:=0;PrevOut:=0;N:=0;Edge:=Branch;
    repeat
      if (N=MaxEdges) or not Axis(Edge,U,V) or Controlled(Edge,False) or
         ((U-Origin).Length>0.15) or (Abs(Source[Edge div 2].Width-Narrow)>0.10) or
         (Source[Edge div 2].WayId<>Source[Branch div 2].WayId) then Exit;
      Along:=TVector3.DotProduct(V-C,Tangent);
      Outward:=TVector3.DotProduct(V-C,Outside);
      { Require the strips to overlap continuously to the rejoin point.
        No extrapolation across a median, a junction or a change of level. }
      if (Along>Min(Span,65.0)) or (Along<=PrevAlong+1) or
         (Outward<PrevOut+(Along-PrevAlong)*0.055) or
         (Outward>PrevOut+(Along-PrevAlong)*0.55) or
         (Outward>0.5*(Wide+Narrow)-0.55) or
         (Abs(V.Y-(C.Y+(D.Y-C.Y)*Along/Span))>0.45) then Exit;
      Parts[N]:=Edge;
      Points[N]:=U+Outside*(Anchor-TVector3.DotProduct(U-C,Outside));
      Inc(N);
      if Outward>=Anchor then begin Points[N]:=V;Break end;
      if Controlled(Edge,True) then Exit;
      if Odd(Edge) then NextNode:=Source[Edge div 2].Traffic.NodeA
      else NextNode:=Source[Edge div 2].Traffic.NodeB;
      if not Incoming.TryGetValue(NextNode,Prev) or (Length(Prev)<>1) or
         not Outgoing.TryGetValue(NextNode,Next) or (Length(Next)<>1) then Exit;
      Origin:=V;PrevAlong:=Along;PrevOut:=Outward;Edge:=Next[0];
    until False;
    if not Copied then begin Roads:=Copy(Source);Copied:=True end;
    for J:=0 to N-1 do begin
      K:=Parts[J] div 2;
      if Odd(Parts[J]) then begin Roads[K].A:=Points[J+1];Roads[K].B:=Points[J] end
      else begin Roads[K].A:=Points[J];Roads[K].B:=Points[J+1] end;
    end;
  end;
begin
  Copied:=False;
  for I:=0 to High(Source) do begin
    if (Source[I].Width<8.0) or (Source[I].WayId=0) then Continue;
    Entry:=I*2;
    case Source[I].Traffic.Flags and (TRAFFIC_FORWARD or TRAFFIC_BACKWARD) of
      TRAFFIC_FORWARD:Node:=Source[I].Traffic.NodeB;
      TRAFFIC_BACKWARD:begin Node:=Source[I].Traffic.NodeA;Inc(Entry) end;
      else Continue;
    end;
    if Outgoing.TryGetValue(Node,OutList) and (Length(OutList)=2) and
       Incoming.TryGetValue(Node,InList) and (Length(InList)=1) and (InList[0]=Entry) then
      if Source[OutList[0] div 2].Width>Source[OutList[1] div 2].Width then Fit(OutList[0],OutList[1])
      else Fit(OutList[1],OutList[0]);
  end;
end;

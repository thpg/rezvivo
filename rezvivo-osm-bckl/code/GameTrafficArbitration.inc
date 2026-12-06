{ Capture the incoming approach once, before a turn. A rotating body must
  not change which road is on its right, or switch its traffic-light phase. }
procedure TLaneManager.CaptureCrossingApproach(A:Integer);
var P,Q,D,V:TVector3;I:Integer;T,Cost,Best,Alignment:Single;Reverse:Boolean;
begin
  if not TrafficIntentAt(FRiders[A].Intent,
    Max(FRiders[A].Intent.Points[0].Distance,FRiders[A].CrossingEntry-2),P,D)then begin
    P:=FRiders[A].WorldPosition;D:=FRiders[A].ForwardDir;
  end;
  FRiders[A].CrossingPriority:=FRiders[A].Intent.Priority;
  if FRiders[A].Intent.ApproachDirection.LengthSqr>0.5 then
    D:=FRiders[A].Intent.ApproachDirection;
  FRiders[A].CrossingApproach:=D;
  if not TrafficIntentAt(FRiders[A].Intent,
    Min(FRiders[A].Intent.Points[FRiders[A].Intent.Count-1].Distance,
      FRiders[A].CrossingExit+4),Q,V)then V:=D;
  FRiders[A].CrossingOutgoing:=V;
  if FRiders[A].Intent.ApproachDirection.LengthSqr>0.5 then Exit;
  { FIT and free riders share the same resident road metadata as cars.
    Match the upstream path and its heading, never the crossing road nearest
    to the current centre. This runs once per junction, not per frame. }
  Best:=1e30;
  for I:=0 to High(FTrafficRoads)do begin
    V:=FTrafficRoads[I].B-FTrafficRoads[I].A;V.Y:=0;
    if V.LengthSqr<0.001 then Continue;V:=V.Normalize;
    Alignment:=TVector3.DotProduct(D,V);if Abs(Alignment)<0.9 then Continue;
    Q:=RoadProjection(P,FTrafficRoads[I],T);
    if Abs(Q.Y-P.Y)>1.5 then Continue;
    Cost:=RoadDistanceSq(P,Q);if Cost>Sqr(FTrafficRoads[I].Width*0.5+1)then Continue;
    Cost:=Cost+20*(1-Abs(Alignment));if Cost>=Best then Continue;
    Best:=Cost;Reverse:=Alignment<0;
    FRiders[A].CrossingPriority:=TrafficApproachPriority(FTrafficRoads[I].Traffic,Reverse);
  end;
end;

procedure TLaneManager.ArbitrateCrossings;
var A,B,I,Chosen,Counter,StackCount,ComponentCount,Comp:Integer;
    C:PTrafficCrossing;HasDependency,HasOutgoing:Boolean;
  function Before(X,Y:Integer):Boolean;
  begin
    if Y<0 then Exit(True);
    if FRiders[X].CrossingTicket<>FRiders[Y].CrossingTicket then
      Exit(FRiders[X].CrossingTicket<FRiders[Y].CrossingTicket);
    if FRiders[X].CrossingOrder.X<>FRiders[Y].CrossingOrder.X then
      Exit(FRiders[X].CrossingOrder.X<FRiders[Y].CrossingOrder.X);
    Result:=FRiders[X].CrossingOrder.Z<FRiders[Y].CrossingOrder.Z;
  end;
  function WaitsFor(X,Y:Integer):Boolean;
  var Pair:PTrafficCrossing;
  begin
    Result:=False;if X=Y then Exit;
    Pair:=PairCrossing(X,Y);
    Result:=(Pair<>nil)and Pair^.Active and not Pair^.Concurrent and(Pair^.Winner=Y);
  end;
  procedure Visit(X:Integer);
  var Y,Z:Integer;
  begin
    Inc(Counter);FCrossingNodes[X].Index:=Counter;FCrossingNodes[X].Low:=Counter;
    FCrossingStack[StackCount]:=X;Inc(StackCount);FCrossingNodes[X].OnStack:=True;
    for Y:=0 to FCount-1 do if(FCrossingNodes[Y].State=0)and WaitsFor(X,Y)then begin
      if FCrossingNodes[Y].Index=0 then begin
        Visit(Y);FCrossingNodes[X].Low:=Min(FCrossingNodes[X].Low,FCrossingNodes[Y].Low);
      end else if FCrossingNodes[Y].OnStack then
        FCrossingNodes[X].Low:=Min(FCrossingNodes[X].Low,FCrossingNodes[Y].Index);
    end;
    if FCrossingNodes[X].Low=FCrossingNodes[X].Index then begin
      repeat
        Dec(StackCount);Z:=FCrossingStack[StackCount];FCrossingNodes[Z].OnStack:=False;
        FCrossingNodes[Z].Component:=ComponentCount;
      until Z=X;
      Inc(ComponentCount);
    end;
  end;
begin
  if Length(FCrossingNodes)<FCount then begin
    SetLength(FCrossingNodes,FCrossingStride);SetLength(FCrossingStack,FCrossingStride);
  end;
  for A:=0 to FCount-1 do begin
    FCrossingNodes[A]:=Default(TCrossingArbitration);FCrossingNodes[A].State:=3;
    if FRiders[A].Active and FRiders[A].CrossingSeen and FRiders[A].CrossingReady then
      FCrossingNodes[A].State:=0;
  end;
  repeat
    Chosen:=-1;
    for A:=0 to FCount-1 do if FCrossingNodes[A].State=0 then begin
      HasDependency:=False;
      for B:=0 to FCount-1 do if(FCrossingNodes[B].State=0)and WaitsFor(A,B)then begin HasDependency:=True;Break end;
      if not HasDependency and Before(A,Chosen)then Chosen:=A;
    end;
    if Chosen<0 then begin
      { Right-hand priority can form a four-way cycle. Break only a sink
        strongly-connected component; never a mere queue leading into it. }
      Counter:=0;StackCount:=0;ComponentCount:=0;
      for A:=0 to FCount-1 do begin
        FCrossingNodes[A].Index:=0;FCrossingNodes[A].OnStack:=False;
      end;
      for A:=0 to FCount-1 do if(FCrossingNodes[A].State=0)and(FCrossingNodes[A].Index=0)then Visit(A);
      for Comp:=0 to ComponentCount-1 do begin
        HasOutgoing:=False;
        for A:=0 to FCount-1 do if(FCrossingNodes[A].State=0)and(FCrossingNodes[A].Component=Comp)then
          for B:=0 to FCount-1 do if(FCrossingNodes[B].State=0)and
            (FCrossingNodes[B].Component<>Comp)and WaitsFor(A,B)then HasOutgoing:=True;
        if not HasOutgoing then for A:=0 to FCount-1 do
          if(FCrossingNodes[A].State=0)and(FCrossingNodes[A].Component=Comp)and Before(A,Chosen)then Chosen:=A;
      end;
    end;
    if Chosen<0 then Break;
    FCrossingNodes[Chosen].State:=1;
    for B:=0 to FCount-1 do if(B<>Chosen)and(FCrossingNodes[B].State=0)then begin
      C:=PairCrossing(Chosen,B);if(C<>nil)and C^.Active and not C^.Concurrent then FCrossingNodes[B].State:=2;
    end;
  until False;
  for A:=0 to FCount-1 do FRiders[A].CrossingGranted:=FCrossingNodes[A].State=1;
  for A:=0 to FCount-1 do for B:=A+1 to FCount-1 do begin
    C:=PairCrossing(A,B);if(C=nil)or not C^.Active then Continue;
    C^.Winner:=-1;
    if FCrossingNodes[A].State=1 then C^.Winner:=A
    else if FCrossingNodes[B].State=1 then C^.Winner:=B;
  end;
end;

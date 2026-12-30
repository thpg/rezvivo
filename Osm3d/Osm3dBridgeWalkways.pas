unit Osm3dBridgeWalkways;

{$mode objfpc}{$H+}
{ A named bridge may have several motor ways, a ramp joining in the
  middle and sidewalks split at completely unrelated OSM nodes. Walk
  the *exposed* edge of the solved elevated road. A split way must never
  start a new elevated approach along the previous sidewalk. }
interface

uses Osm3dGeomBridges,Osm3dGeomRoads;

procedure MeasureWalkway(var Path:TBridgeSpec);

procedure JoinNamedWalkways(var Spans:TBridgeSpecArray;CurbHeight:Single);

procedure ConnectWalkEntrances(var Spans:TBridgeSpecArray;const Roads:TRoadCenterlineSegArray);

implementation

uses Math,Osm3dVehicleData,Osm3dBridgeForks,Osm3dBridgeDetails,Osm3dGeoMath,Osm3dGroundComposite;

type
  TEdge=record
    A,B:TXZ;
    HA,HB:Single;
    Span,Row,Side,Outward:Integer;
    Named:Boolean
  end;
  TEdges=array of TEdge;

function D2(const A,B:TXZ):Double;inline;
begin Result:=Sqr(A.X-B.X)+Sqr(A.Z-B.Z) end;

procedure MeasureWalkway(var Path:TBridgeSpec);
var N,I:Integer;
begin
  if (Length(Path.Center)=0) or (Length(Path.Center)<>Length(Path.CenterY)) then Exit;
  N:=High(Path.Center);SetLength(Path.AccumLen,N+1);
  Path.AccumLen[0]:=0;
  for I:=1 to N do
    Path.AccumLen[I]:=Path.AccumLen[I-1]+Sqrt(D2(Path.Center[I-1],Path.Center[I])+
      Sqr(Path.CenterY[I]-Path.CenterY[I-1]));
end;

function Walk(const S:TBridgeSpec):Boolean;
begin
  Result:=(S.BridgeName<>'') and (S.Width>0) and (S.Width<=4) and
    (S.Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) and
    not S.WeldJoints and (not S.ExplicitDetails or (S.Details.WalkwayOf>0)) and
    (S.Details.DeckGroup='') and
    (Length(S.Center)>1) and (S.CurbSign=0)
end;

procedure Fit(var Spans:TBridgeSpecArray;var Path:TBridgeSpec;CurbHeight:Single);
var
  Start,Finish:TXZ;
  DX,DZ,Len:Double;
  Edges:TEdges;
  Order:array of Integer;
  Count,N,I,J,K,First,Last,Outward:Integer;
  Named:Boolean;
  Lip,Centers:TXZArray;

  function Along(const P:TXZ):Double;inline;
  begin Result:=(P.X-Start.X)*DX+(P.Z-Start.Z)*DZ end;

  function Off(const P:TXZ):Double;inline;
  begin Result:=(P.X-Start.X)*DZ-(P.Z-Start.Z)*DX end;

  procedure Add(SpanId,Segment,Sign:Integer;const P,Q:TXZ;Known:Boolean);
  var T0,T1,L:Double;E:TEdge;
  begin
    T0:=Along(P);T1:=Along(Q);
    if (Max(T0,T1)< -12) or (Min(T0,T1)>Len+12) or
       (Abs(Off(P))>6) or (Abs(Off(Q))>6) then Exit;
    L:=Sqrt(D2(P,Q));
    if (L<0.03) or (Abs(T0-T1)<0.80*L) then Exit;
    E.Span:=SpanId;E.Row:=Segment;E.Side:=Sign;E.Named:=Known;
    if T1>T0 then begin
      E.A:=P;E.B:=Q;E.Outward:=Sign;
      E.HA:=Spans[SpanId].CenterY[Segment];E.HB:=Spans[SpanId].CenterY[Segment+1]
    end else begin
      E.B:=P;E.A:=Q;E.Outward:=-Sign;
      E.HB:=Spans[SpanId].CenterY[Segment];E.HA:=Spans[SpanId].CenterY[Segment+1]
    end;
    { Reject the side looking away from the mapped walk. }
    if (Off(P)+Off(Q))*E.Outward>4 then Exit;
    if Count=Length(Edges) then SetLength(Edges,32+Count*2);
    Edges[Count]:=E;Inc(Count)
  end;

  procedure Candidates(S:Integer);
  var R:Integer;Known:Boolean;
  begin
    with Spans[S] do begin
      if not Overpass or WeldJoints or (Layer<>Path.Layer) or
        (Length(Center)<2) or (Length(CenterY)<>Length(Center)) then Exit;
      Known:=BridgeName=Path.BridgeName;
      { Edited decks are closed to inference. A shorter sidewalk may
        explicitly share one outer edge, still subject to all the
        continuity, bank, layer, width and direction checks. }
      if Path.Details.WalkwayOf>0 then begin
        if not Known or (WayId<>Path.Details.WalkwayOf) or (WayId=Path.WayId) or
           Details.Suspension or (Details.DeckOffset<>0) or (Width<4) or
           (Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) then Exit
      end else if ExplicitDetails then Exit;
      if Known then InitSections(Spans[S])
      else if (BridgeName<>'') or (Length(Sections)<>Length(Center)) then Exit;
      for R:=0 to High(Sections)-1 do with Sections[R] do begin
        { A nameless arm is usable only on its welded length and only
          if the walk also has a continuous, named part. }
        if not Known and (OpenSide=0) then Continue;
        if not WalkPositive and (OpenSide<>1) then
          Add(S,R,1,Positive,Sections[R+1].Positive,Known);
        if not WalkNegative and (OpenSide<>-1) then
          Add(S,R,-1,Negative,Sections[R+1].Negative,Known)
      end
    end
  end;

  function Nearest(const P:TXZ;AtEnd:Boolean):Integer;
  var R:Integer;Best,D:Double;
  begin
    Best:=Sqr(10.0);Result:=-1;
    for R:=0 to Count-1 do begin
      if AtEnd then D:=D2(Edges[R].B,P) else D:=D2(Edges[R].A,P);
      if D<Best then begin Best:=D;Result:=R end
    end
  end;

  { Motor and pedestrian spans need not end on the same cross line.
    Keep the mapped landing when the fitted walk ends short. Extending
    only the mesh-cut depth would instead remove the last metres of the
    footway (particularly on an approach which turns back on itself). }
  procedure Landing(Side:Integer;const Bank:TXZ);
  var Row,New,L,Edge:Integer;V:TXZ;Ahead,Dist:Double;AtStart:Boolean;
  begin
    if ((Side=0) and (Path.ApprStartWayId=0)) or
       ((Side=1) and (Path.ApprEndWayId=0)) then Exit;
    L:=Length(Path.Center); Row:=Side*(L-1);
    V.X:=Bank.X-Path.Center[Row].X;V.Z:=Bank.Z-Path.Center[Row].Z;
    Ahead:=(2*Side-1)*(V.X*DX+V.Z*DZ);
    Dist:=Hypot(V.X,V.Z);
    if (Ahead<0.7) or (Ahead<0.8*Dist) or (Dist>11) then Exit;
    { An authored walk may span just the last part of the parent.
      Only an actual end of the motor deck owns a ground approach.
      The two ways can have opposite directions. }
    if Path.Details.WalkwayOf>0 then begin
      if Side=0 then Edge:=First else Edge:=Last;
      AtStart:=(Side=0)=(Edges[Edge].Side=Edges[Edge].Outward);
      with Spans[Edges[Edge].Span] do begin
        if AtStart and (Edges[Edge].Row=0) then
          Path.WalkApproach[Side]:=ApprStartWayId
        else if not AtStart and (Edges[Edge].Row=High(Center)-1) then
          Path.WalkApproach[Side]:=ApprEndWayId;
        Path.WalkLift:=CurbHeight
      end
    end;
    SetLength(Path.Center,L+1);SetLength(Path.CenterY,L+1);
    SetLength(Path.CurbEdge,L+1);
    if Side=0 then begin
      Move(Path.Center[0],Path.Center[1],L*SizeOf(TXZ));
      Move(Path.CenterY[0],Path.CenterY[1],L*SizeOf(Path.CenterY[0]));
      Move(Path.CurbEdge[0],Path.CurbEdge[1],L*SizeOf(TXZ));
      Row:=1
    end;
    New:=Side*L;
    Path.Center[New]:=Bank;
    Path.CenterY[New]:=Path.CenterY[Row];
    Path.CurbEdge[New].X:=Path.CurbEdge[Row].X+V.X;
    Path.CurbEdge[New].Z:=Path.CurbEdge[Row].Z+V.Z
  end;

  function PathContinues(Node:Int64):Boolean;
  var R:Integer;
  begin
    if Node<>0 then for R:=0 to High(Spans) do with Spans[R] do
      if (WayId<>Path.WayId) and (BridgeName=Path.BridgeName) and
         (Layer=Path.Layer) and (Mat=Path.Mat) and
         ((EndNodes[0]=Node) or (EndNodes[1]=Node)) then Exit(True);
    Result:=False
  end;

begin
  Start:=Path.BankNode[0];Finish:=Path.BankNode[1];
  Len:=Sqrt(D2(Start,Finish));if (Len<8) or (Len>1800) then Exit;
  DX:=(Finish.X-Start.X)/Len;DZ:=(Finish.Z-Start.Z)/Len;
  { A path which deliberately diverges must retain its own span. }
  for I:=0 to High(Path.Center) do
    if (Along(Path.Center[I])>0) and (Along(Path.Center[I])<Len) and
      (Abs(Off(Path.Center[I]))>5) then Exit;
  Count:=0;
  for I:=0 to High(Spans) do Candidates(I);
  if Count=0 then Exit;
  First:=Nearest(Start,False);Last:=Nearest(Finish,True);
  if (First<0) or (Last<0) then Exit;
  SetLength(Order,Count);N:=0;K:=First;Named:=False;
  Outward:=Edges[First].Outward;
  repeat
    if (N>=Count) or (K<0) then Exit;
    Order[N]:=K;Inc(N);Named:=Named or Edges[K].Named;
    if K=Last then Break;
    J:=-1;
    for I:=0 to Count-1 do
      if (Edges[I].Outward=Outward) and (D2(Edges[K].B,Edges[I].A)<0.0004)
        and (Abs(Edges[K].HB-Edges[I].HA)<0.015) then begin
        if J>=0 then Exit;
        J:=I
      end;
    K:=J
  until False;
  if not Named or (Along(Edges[Last].B)-Along(Edges[First].A)<0.8*Len) then Exit;
  SetLength(Lip,N+1);Lip[0]:=Edges[First].A;
  for I:=1 to N do Lip[I]:=Edges[Order[I-1]].B;
  OffsetPolyline(Lip,Outward*0.5*Path.Width,Centers);
  for I:=0 to N-1 do
    if Along(Centers[I+1])<=Along(Centers[I])+0.01 then Exit;
  Path.CurbEdge:=Lip;Path.Center:=Centers;Path.CurbSign:=-Outward;
  if Outward>0 then Path.Details.NegativeRail:=brNone else Path.Details.PositiveRail:=brNone;
  SetLength(Path.CenterY,N+1);
  Path.CenterY[0]:=Edges[First].HA+CurbHeight;
  for I:=0 to N-1 do with Edges[Order[I]] do begin
    Path.CenterY[I+1]:=HB+CurbHeight;
    if Side>0 then Spans[Span].Sections[Row].WalkPositive:=True
    else Spans[Span].Sections[Row].WalkNegative:=True
  end;
  if PathContinues(Path.EndNodes[0]) then Path.ApprStartWayId:=0;
  if PathContinues(Path.EndNodes[1]) then Path.ApprEndWayId:=0;
  Landing(0,Start);Landing(1,Finish);
  MeasureWalkway(Path);N:=High(Path.Center);
  Path.StartReach:=Sqrt(D2(Start,Path.Center[0]));
  Path.EndReach:=Sqrt(D2(Finish,Path.Center[N]));
  Path.BankWidth:=Path.Width
end;

{ A contiguous sidewalk can cross several way records, one of which
  is missing layer. Inherit only one unambiguous value along an actual
  shared node. A crossing at the same XZ or an explicit layer=0 never
  joins the elevated walk by inference. }
procedure CompleteWalkLayers(var Spans:TBridgeSpecArray);
var Queue:array of Integer;Seen:array of Boolean;
    I,J,K,Head,Tail,Level:Integer;Known,Mixed:Boolean;
  function Connected(const L,R:TBridgeSpec):Boolean;
  var A:Integer;Node:Int64;
  begin
    for A:=0 to 1 do begin
      Node:=L.EndNodes[A];
      if (Node<>0) and ((Node=R.EndNodes[0]) or (Node=R.EndNodes[1])) then Exit(True)
    end;
    Result:=False
  end;
begin
  Seen:=nil;Queue:=nil;
  for I:=0 to High(Spans) do begin
    if not Spans[I].LayerMissing or not Walk(Spans[I]) then Continue;
    if Length(Seen)=0 then begin
      SetLength(Seen,Length(Spans));SetLength(Queue,Length(Spans))
    end;
    if Seen[I] then Continue;
    Seen[I]:=True;Queue[0]:=I;Head:=0;Tail:=1;
    Known:=False;Mixed:=False;Level:=0;
    while Head<Tail do begin
      K:=Queue[Head];Inc(Head);
      for J:=0 to High(Spans) do begin
        if Seen[J] or (Spans[J].BridgeName<>Spans[I].BridgeName) or
           (Spans[J].Mat<>Spans[I].Mat) or not Walk(Spans[J]) then Continue;
        if not Connected(Spans[J],Spans[K]) then Continue;
        if Spans[J].LayerMissing then begin
          Seen[J]:=True;Queue[Tail]:=J;Inc(Tail)
        end else begin
          if Known and (Level<>Spans[J].Layer) then Mixed:=True;
          Known:=True;Level:=Spans[J].Layer
        end
      end
    end;
    if Known and not Mixed then for J:=0 to Tail-1 do Spans[Queue[J]].Layer:=Level
  end
end;

{ Offset the whole corner once. The closing normals of two separate
  polylines differ at a bend even if their inner curbs meet exactly.
  The two slabs and both guard rails must use one cross section. }
procedure ShareWalkSection(var First,Second:TBridgeSpec;E,F:Integer);
var A,B:Integer;P,Q,Outside:TXZ;D,Scale:Double;
  procedure SetEdge(var S:TBridgeSpec;Row:Integer);
  begin
    InitSections(S);
    if S.CurbSign>0 then begin
      S.Sections[Row].Positive:=S.CurbEdge[Row];
      S.Sections[Row].Negative:=Outside
    end else begin
      S.Sections[Row].Negative:=S.CurbEdge[Row];
      S.Sections[Row].Positive:=Outside
    end
  end;
begin
  if (First.EndNodes[E]=0) or (First.EndNodes[E]<>Second.EndNodes[F]) or
     (First.BridgeName<>Second.BridgeName) or (First.Mat<>Second.Mat) or
     (First.Layer<>Second.Layer) or ((E=F)=(First.CurbSign=Second.CurbSign)) then Exit;
  A:=E*High(First.Center);B:=F*High(Second.Center);
  if (D2(First.CurbEdge[A],Second.CurbEdge[B])>0.0004) or
     (Abs(First.CenterY[A]-Second.CenterY[B])>0.015) then Exit;
  P.X:=First.Center[A].X-First.CurbEdge[A].X;P.Z:=First.Center[A].Z-First.CurbEdge[A].Z;
  Q.X:=Second.Center[B].X-Second.CurbEdge[B].X;Q.Z:=Second.Center[B].Z-Second.CurbEdge[B].Z;
  D:=Hypot(P.X,P.Z);if D<0.1 then Exit;
  P.X/=D;P.Z/=D;
  D:=Hypot(Q.X,Q.Z);if D<0.1 then Exit;
  Q.X/=D;Q.Z/=D;
  D:=P.X*Q.X+P.Z*Q.Z;if D<0.6 then Exit;
  Scale:=(First.Width+Second.Width)*0.5/(1+D);
  Outside.X:=(First.CurbEdge[A].X+Second.CurbEdge[B].X)*0.5+Scale*(P.X+Q.X);
  Outside.Z:=(First.CurbEdge[A].Z+Second.CurbEdge[B].Z)*0.5+Scale*(P.Z+Q.Z);
  SetEdge(First,A);SetEdge(Second,B)
end;

procedure JoinNamedWalkways(var Spans:TBridgeSpecArray;CurbHeight:Single);
var I,J,E,F:Integer;
begin
  CompleteWalkLayers(Spans);
  for I:=0 to High(Spans) do
    if Walk(Spans[I]) then Fit(Spans,Spans[I],CurbHeight);
  for I:=0 to High(Spans)-1 do if (Spans[I].CurbSign<>0) and
      (Spans[I].BridgeName<>'') and (Length(Spans[I].CurbEdge)>1) then
    for J:=I+1 to High(Spans) do if (Spans[J].CurbSign<>0) and
        (Length(Spans[J].CurbEdge)>1) then
      for E:=0 to 1 do for F:=0 to 1 do ShareWalkSection(Spans[I],Spans[J],E,F)
end;

{ A third pedestrian way can come in sideways at the shared node of
  two footway spans. Keep the deck continuous, open only its outside
  parapet and use the height at the actual crossing for the side path. }
procedure ConnectWalkEntrances(var Spans:TBridgeSpecArray;const Roads:TRoadCenterlineSegArray);
var I,J,E,A,B:Integer;Node:Int64;U,V,X,Z,Len,OutX,OutZ,Across,T,Reach:Double;
begin
  for I:=0 to High(Spans) do with Spans[I] do begin
    if (CurbSign=0) or (BridgeName='') or (Length(Center)<2) or
       (Length(CurbEdge)<>Length(Center)) then Continue;
    for E:=0 to 1 do begin
      Node:=EndNodes[E];
      if (Node=0) or ((E=0) and (ApprStartWayId<>0)) or
         ((E=1) and (ApprEndWayId<>0)) then Continue;
      A:=E*High(Center);B:=A+1-2*E;
      U:=Center[B].X-Center[A].X;V:=Center[B].Z-Center[A].Z;
      Len:=Hypot(U,V);if Len<0.05 then Continue;
      U/=Len;V/=Len;
      OutX:=Center[A].X-CurbEdge[A].X;OutZ:=Center[A].Z-CurbEdge[A].Z;
      for J:=0 to High(Roads) do with Roads[J] do begin
        if IsBridge or ((Traffic.Flags and (TRAFFIC_MOTOR or TRAFFIC_TUNNEL or TRAFFIC_BRIDGE))<>0) or
           (Width<0.7) or (Width>4) then Continue;
        if Traffic.NodeA=Node then begin X:=X1-X0;Z:=Z1-Z0 end
        else if Traffic.NodeB=Node then begin X:=X0-X1;Z:=Z0-Z1 end else Continue;
        Across:=Hypot(X,Z);if Across<0.2 then Continue;
        X/=Across;Z/=Across;
        Across:=(X*OutX+Z*OutZ)/Max(0.1,Hypot(OutX,OutZ));
        if Across<0.65 then Continue;
        T:=(BankNode[E].X-Center[A].X)*U+(BankNode[E].Z-Center[A].Z)*V;
        Reach:=T+0.5*Width/Across+0.18;
        if (Reach<=WalkOpening[E]) or (T>Len+0.3) or (Reach>6) then Continue;
        WalkOpening[E]:=Reach;
        WalkHeight[E]:=CenterY[A]+EnsureRange(T/Len,0.0,1.0)*(CenterY[B]-CenterY[A])
      end
    end
  end
end;
end.

unit Osm3dRouteDeparture;
{$mode objfpc}{$H+}

{ Connect a confirmed recording gap at the start of a loop. Called only
  by route preparation, using the road sidecars already read for snapping.
  Never edit the original track, its 1:1 snap cache or the tiles. }
interface

uses CastleVectors, Osm3dGeoMath, Osm3dMapUtils, Osm3dTravelRoads;

type
  TDepartureResult = (depUnchanged, depConnected, depOpenTrack);
  TRideGuide = record
    Centers, Recorded: TRouteLatLonArray;
    Widths: TRouteWidthArray;
    Ways: TRouteWayIdArray;
    Source: TRouteSourceArray;
    ConnectionM: Double;
    JoinIndex: Integer;
  end;

function BuildRideGuide(RecoverDeparture: Boolean;
  const Recorded, Centers: TRouteLatLonArray; const Widths: TRouteWidthArray;
  const Ways: TRouteWayIdArray; const Roads: TTravelRoads;
  Projection: TLocalProjection; out Guide: TRideGuide): TDepartureResult;
procedure MapGuideSources(const Guide: TRideGuide; var Indices: TRouteSourceArray);

implementation

uses Math, Generics.Collections, gpriorityqueue, Osm3dVehicleData;

type
  TNode = record
    P: TVector3;
    OsmId: Int64;
    Head, NextAtPoint, Layer, Prev, ArrivedBy: Integer;
    Cost: Double;
  end;
  TLink = record
    Dest, Road, Next: Integer;
    Cost: Double;
  end;
  TVisit = record
    Node: Integer;
    Cost: Double;
  end;
  TNearer = class
    class function C(const A,B: TVisit): Boolean; static; inline;
  end;
  TFrontier = specialize TPriorityQueue<TVisit,TNearer>;
  TNodeTable = specialize TDictionary<Int64,Integer>;
  TAnchor = record
    Road: Integer;
    P: TVector3;
    T: Single;
  end;
  TConnectionPoint = record
    P: TVector3;
    Road: Integer;
    Along: Double;
  end;
  TConnection = array of TConnectionPoint;

class function TNearer.C(const A,B: TVisit): Boolean;
begin
  Result:=(A.Cost>B.Cost) or ((A.Cost=B.Cost) and (A.Node>B.Node));
end;

function Eligible(const R: TTravelRoad): Boolean; inline;
begin
  { Exclude virtual shoulders and narrow foot-only strips. }
  Result:=(R.WayId>0) and (R.Width>=1.6) and (RoadDistanceSq(R.A,R.B)>=0.01);
end;

function AnchorOnRoad(const Roads: TTravelRoads; const P: TVector3;
  PreferredWay: Int64; MaxDistance: Single; out Anchor: TAnchor): Boolean;
var I: Integer; D, Best, T: Single; Q: TVector3;
begin
  Anchor.Road:=-1;
  Best:=Sqr(MaxDistance);
  for I:=0 to High(Roads) do
  begin
    if not Eligible(Roads[I]) or
       ((PreferredWay<>0) and (Roads[I].WayId<>PreferredWay)) then Continue;
    Q:=RoadProjection(P,Roads[I],T);
    D:=RoadDistanceSq(P,Q);
    if D>=Best then Continue;
    Best:=D;
    Anchor.Road:=I;
    Anchor.P:=Q;
    Anchor.T:=T;
  end;
  Result:=Anchor.Road>=0;
end;

{ Only shared endpoints connect. In particular crossing polylines never
  introduce a junction at a bridge. Legacy sidecars lack OSM node ids,
  so permit coincident endpoints on the same level in that case. }
function FindConnection(const Roads: TTravelRoads; const Start, Finish: TAnchor;
  out Path: TConnection): Boolean;
const
  SourceNode = 0;
  GoalNode = 1;
var
  Nodes: array of TNode;
  Links: array of TLink;
  ById, ByPoint: TNodeTable;
  Queue: TFrontier;
  N,L,I,A,B,V,J,RouteCount: Integer;
  MaxLength, Cost, Weight: Double;
  PosDir, NegDir: Boolean;
  Item, Candidate: TVisit;
  Chain: array of Integer;

  function AddNode(const P: TVector3): Integer;
  begin
    Result:=N;
    Inc(N);
    if N>Length(Nodes) then SetLength(Nodes,Max(128,Length(Nodes)*2));
    Nodes[Result].P:=P;
    Nodes[Result].Head:=-1;
    Nodes[Result].Prev:=-1;
    Nodes[Result].Cost:=1e30;
  end;

  function Vertex(const P: TVector3; Id: Int64; Layer: Integer): Integer;
  var Key: Int64; First, K: Integer;
  begin
    if (Id<>0) and ById.TryGetValue(Id,Result) then
    begin
      { Different tile revisions or clipped legacy segments can carry
        a stale id. Never turn that discrepancy into a cross-town link. }
      if RoadDistanceSq(P,Nodes[Result].P)>Sqr(1.0) then Result:=AddNode(P);
      Exit;
    end;
    Key:=(Round(P.X*20) shl 32) or (Round(P.Z*20) and Int64($FFFFFFFF));
    if not ByPoint.TryGetValue(Key,First) then First:=-1;
    K:=First;
    while K>=0 do
    begin
      if ((Id=0) or (Nodes[K].OsmId=0)) and (Layer=Nodes[K].Layer) then
      begin
        if Id<>0 then begin Nodes[K].OsmId:=Id; ById.Add(Id,K) end;
        Exit(K);
      end;
      K:=Nodes[K].NextAtPoint;
    end;
    Result:=AddNode(P);
    Nodes[Result].OsmId:=Id;
    Nodes[Result].Layer:=Layer;
    Nodes[Result].NextAtPoint:=First;
    ByPoint.AddOrSetValue(Key,Result);
    if Id<>0 then ById.Add(Id,Result);
  end;

  procedure Link(From,Dest,RoadIndex: Integer);
  begin
    if From=Dest then Exit;
    if L=Length(Links) then SetLength(Links,Max(256,L*2));
    Links[L].Dest:=Dest;
    Links[L].Next:=Nodes[From].Head;
    Links[L].Road:=RoadIndex;
    Links[L].Cost:=Sqrt(RoadDistanceSq(Nodes[From].P,Nodes[Dest].P))*Weight;
    Nodes[From].Head:=L;
    Inc(L);
  end;

  procedure BuildGraph;
  var R: TTravelRoad; I: Integer;
  begin
    N:=0;L:=0;
    AddNode(Start.P);
    AddNode(Finish.P);
    for I:=0 to High(Roads) do
    begin
      R:=Roads[I];
      if not Eligible(R) then Continue;
      if (I<>Start.Road) and (I<>Finish.Road) and
         (Sqrt(RoadDistanceSq(Start.P,R.A))+Sqrt(RoadDistanceSq(Finish.P,R.A))>MaxLength) then Continue;
      A:=Vertex(R.A,R.Traffic.NodeA,R.Traffic.Layer);
      B:=Vertex(R.B,R.Traffic.NodeB,R.Traffic.Layer);
      { Prefer regular streets. Keep short connecting cycle paths. }
      Weight:=1+0.12*Max(0.0,5-R.Width);
      if (R.Traffic.Flags and (TRAFFIC_KNOWN or TRAFFIC_MOTOR))=TRAFFIC_KNOWN then
        Weight:=Weight+0.5;
      PosDir:=((R.Traffic.Flags and TRAFFIC_KNOWN)=0) or
        ((R.Traffic.Flags and TRAFFIC_FORWARD)<>0);
      NegDir:=((R.Traffic.Flags and TRAFFIC_KNOWN)=0) or
        ((R.Traffic.Flags and TRAFFIC_BACKWARD)<>0);
      if PosDir then Link(A,B,I);
      if NegDir then Link(B,A,I);
      if I=Start.Road then
      begin
        if NegDir or (Start.T<=0.00001) then Link(SourceNode,A,I);
        if PosDir or (Start.T>=0.99999) then Link(SourceNode,B,I);
        if (I=Finish.Road) and
           ((PosDir and (Start.T<=Finish.T)) or (NegDir and (Start.T>=Finish.T))) then
          Link(SourceNode,GoalNode,I);
      end;
      if I=Finish.Road then
      begin
        if PosDir or (Finish.T<=0.00001) then Link(A,GoalNode,I);
        if NegDir or (Finish.T>=0.99999) then Link(B,GoalNode,I);
      end;
    end;
  end;

begin
  Result:=False;
  Path:=nil;
  MaxLength:=1.65*Sqrt(RoadDistanceSq(Start.P,Finish.P))+35;
  ById:=TNodeTable.Create;
  ByPoint:=TNodeTable.Create;
  Queue:=TFrontier.Create;
  try
    BuildGraph;
    Nodes[SourceNode].Cost:=0;
    Item.Node:=SourceNode; Item.Cost:=0;
    Queue.Push(Item);
    while not Queue.IsEmpty do
    begin
      Item:=Queue.Top; Queue.Pop;
      V:=Item.Node;
      if Item.Cost>Nodes[V].Cost then Continue;
      if V=GoalNode then Break;
      J:=Nodes[V].Head;
      while J>=0 do
      begin
        Cost:=Item.Cost+Links[J].Cost;
        B:=Links[J].Dest;
        if Cost<Nodes[B].Cost then
        begin
          Nodes[B].Cost:=Cost;
          Nodes[B].Prev:=V;
          Nodes[B].ArrivedBy:=Links[J].Road;
          Candidate.Node:=B; Candidate.Cost:=Cost;
          Queue.Push(Candidate);
        end;
        J:=Links[J].Next;
      end;
    end;
    if Nodes[GoalNode].Prev<0 then Exit;

    SetLength(Chain,N);
    V:=GoalNode;
    RouteCount:=0;
    repeat
      Chain[RouteCount]:=V;
      Inc(RouteCount);
      V:=Nodes[V].Prev;
    until V<0;
    SetLength(Path,RouteCount);
    N:=0;
    for I:=RouteCount-1 downto 0 do
    begin
      V:=Chain[I];
      if (N>0) and (RoadDistanceSq(Path[N-1].P,Nodes[V].P)<0.01) then Continue;
      Path[N].P:=Nodes[V].P;
      if N>0 then
      begin
        Path[N-1].Road:=Nodes[V].ArrivedBy;
        Path[N].Along:=Path[N-1].Along+Sqrt(RoadDistanceSq(Path[N-1].P,Path[N].P));
      end;
      Inc(N);
    end;
    SetLength(Path,N);
    Result:=(N>=2) and (Path[N-1].Along<=MaxLength);
  finally
    Queue.Free; ByPoint.Free; ById.Free;
  end;
end;

function BuildRideGuide(RecoverDeparture: Boolean;
  const Recorded, Centers: TRouteLatLonArray; const Widths: TRouteWidthArray;
  const Ways: TRouteWayIdArray; const Roads: TTravelRoads;
  Projection: TLocalProjection; out Guide: TRideGuide): TDepartureResult;
var
  N,I,K,J,Prefix: Integer;
  Start,Finish: TAnchor;
  Path: TConnection;
  P: TVector3;
begin
  Guide:=Default(TRideGuide);
  N:=Length(Centers);
  if not RecoverDeparture or (N<5) or (Length(Recorded)<>N) or
     (Length(Widths)<>N) or (Length(Ways)<>N) then
  begin
    Guide.Centers:=Centers; Guide.Widths:=Widths;
    Guide.Ways:=Ways; Guide.Recorded:=Recorded;
    Exit(depUnchanged);
  end;

  { At reacquisition the first couple of fixes can snap to a side street
    at the junction. Join the first stable way in the immediate vicinity,
    avoiding an invented out-and-back spur. }
  J:=1;
  for I:=1 to Min(High(Centers)-2,6) do
  begin
    if Recorded[1].DistanceTo(Recorded[I])>25 then Break;
    if (Ways[I]<>0) and (Ways[I]=Ways[I+1]) and (Ways[I]=Ways[I+2]) and
       (Centers[I].DistanceTo(Centers[I+2])>=1) then begin J:=I; Break end;
  end;
  if (Ways[J]<>0) and AnchorOnRoad(Roads,Projection.Project(Recorded[0]),0,18,Start)
     and AnchorOnRoad(Roads,Projection.Project(Centers[J]),Ways[J],1.0,Finish)
     and FindConnection(Roads,Start,Finish,Path) then
  begin
    Prefix:=High(Path);
    Result:=depConnected;
  end else begin
    { Do not reinstate the chord if the street network is disconnected.
      Start at the first trustworthy fix and use normal open-route rules. }
    Prefix:=0;
    J:=1;
    Result:=depOpenTrack;
  end;
  Guide.JoinIndex:=J;
  if Prefix>0 then Guide.ConnectionM:=Path[Prefix].Along;
  SetLength(Guide.Centers,Prefix+N-J);
  SetLength(Guide.Recorded,Length(Guide.Centers));
  SetLength(Guide.Widths,Length(Guide.Centers));
  SetLength(Guide.Ways,Length(Guide.Centers));
  SetLength(Guide.Source,Length(Guide.Centers));
  for I:=0 to Prefix-1 do
  begin
    P:=Path[I].P;
    Guide.Centers[I]:=Projection.Unproject(P.X,P.Z);
    Guide.Recorded[I]:=Guide.Centers[I];
    Guide.Widths[I]:=Roads[Path[I].Road].Width;
    Guide.Ways[I]:=Roads[Path[I].Road].WayId;
    { All inserted points belong to the first missing FIT interval.
      Keep them fractional so the load profile advances smoothly. }
    Guide.Source[I]:=Path[I].Along/Guide.ConnectionM;
  end;
  for I:=J to N-1 do
  begin
    K:=Prefix+I-J;
    Guide.Centers[K]:=Centers[I];
    Guide.Recorded[K]:=Recorded[I];
    Guide.Widths[K]:=Widths[I];
    Guide.Ways[K]:=Ways[I];
    Guide.Source[K]:=I;
  end;
end;

procedure MapGuideSources(const Guide: TRideGuide; var Indices: TRouteSourceArray);
var I,J,N: Integer; S,B: Double;
begin
  N:=Length(Guide.Source);
  if N=0 then Exit;
  for I:=0 to High(Indices) do
  begin
    S:=EnsureRange(Indices[I],0.0,Double(N));
    J:=Min(N-1,Floor(S));
    if J<N-1 then B:=Guide.Source[J+1] else B:=Guide.Source[J]+1;
    Indices[I]:=Guide.Source[J]+(S-J)*(B-Guide.Source[J]);
  end;
end;

end.

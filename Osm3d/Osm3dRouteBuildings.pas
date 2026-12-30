unit Osm3dRouteBuildings;
{$mode objfpc}{$H+}
interface
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dMapUtils,
  Osm3dBuildingObstacleIndex, Osm3dDetourTypes;

const
  ROUTE_CLOSE_DISTANCE_M = 100.0;

{ Nearby endpoints may close a lap. Distant endpoints must return along
  the recorded route instead of inventing a cross-country closing edge. }
function RouteNeedsTurnarounds(const Centers: TRouteLatLonArray): Boolean;

{ Derived riding polyline. Original FIT points and 1:1 snap diagnostics stay
  intact. Open routes are prepared once, then mirrored without duplicating
  either endpoint. Their turnaround indices are 0 and Length(Ride) div 2.
  Recorded fixes and way IDs let the worker identify a false reversal at
  a junction when the recording already follows the outgoing road. }
procedure PrepareBuildingSafeRoute(const Centers: TRouteLatLonArray;
  const Widths: TRouteWidthArray; Projection: TLocalProjection;
  Obstacles: TBuildingObstacleIndex; out Ride: TRouteLatLonArray;
  out RideWidths: TRouteWidthArray; out Detours: Integer;
  SourceIndices: PRouteSourceArray = nil; const Recorded: TRouteLatLonArray = nil;
  const Ways: TRouteWayIdArray = nil; const DeckHeights: TRouteDeckHeights = nil);

implementation

function RouteNeedsTurnarounds(const Centers: TRouteLatLonArray): Boolean;
begin
  Result := (Length(Centers) >= 2) and
    (Centers[0].DistanceTo(Centers[High(Centers)]) > ROUTE_CLOSE_DISTANCE_M);
end;

procedure PrepareBuildingSafeRoute(const Centers: TRouteLatLonArray;
  const Widths: TRouteWidthArray; Projection: TLocalProjection;
  Obstacles: TBuildingObstacleIndex; out Ride: TRouteLatLonArray;
  out RideWidths: TRouteWidthArray; out Detours: Integer;
  SourceIndices: PRouteSourceArray; const Recorded: TRouteLatLonArray;
  const Ways: TRouteWayIdArray; const DeckHeights: TRouteDeckHeights);
var
  I,J,K,N,Count,Steps,WorkCount,LastEdge,LastTarget: Integer;
  OutAndBack: Boolean;
  Work: TRouteLatLonArray; WorkWidths: TRouteWidthArray;
  C,D: TVector3;
  A,B: TVector3;
  BaseY,MaxY,W,MinDeckY: Single;
  Points: TDetourPoints;
  Status: TDetourResult;
  WorkSource, RideSource: TRouteSourceArray;
  SourceA,SourceB,DetourLength,Along: Double;
  Previous: TVector3;
  Skip: array of Boolean;
  WorkDeck: TRouteDeckHeights;
  function LevelAt(Index: Integer): Single; inline;
  begin
    if Length(WorkDeck)=0 then Exit(UNKNOWN_DECK_Y);
    Result:=WorkDeck[Index mod N]
  end;

  procedure MarkJunctionDrift;
  const ClusterM = 1.75;
  var ExitIndex, First, K: Integer;
    EndPos, P, EntryDir, ExitDir, RawStart, RawDelta: TVector3;
    Along, Furthest, RawFurthest, Travel: Single;
    Reversed: Boolean;
  begin
    if (Length(Recorded)<>N) or (Length(Ways)<>N) or (Length(Widths)<>N) then Exit;
    for ExitIndex:=2 to N-3 do
    begin
      if (Ways[ExitIndex]=0) or (Ways[ExitIndex+1]=0) or
         (Ways[ExitIndex]=Ways[ExitIndex+1]) or (Ways[ExitIndex+1]<>Ways[ExitIndex+2]) or
         (Widths[ExitIndex]<=0) or (Widths[ExitIndex+1]<=0) then Continue;
      EndPos:=Projection.Project(Centers[ExitIndex]);
      First:=ExitIndex;
      while (First>1) and (Ways[First-1]=Ways[ExitIndex]) and
        (Widths[First-1]=Widths[ExitIndex]) and
        ((Projection.Project(Centers[First-1])-EndPos).LengthSqr<=Sqr(ClusterM)) do Dec(First);
      if (ExitIndex-First<2) or (Ways[First-1]<>Ways[First]) then Continue;
      EntryDir:=Projection.Project(Centers[First])-Projection.Project(Centers[First-1]);
      ExitDir:=Projection.Project(Centers[ExitIndex+2])-Projection.Project(Centers[ExitIndex+1]);
      if (EntryDir.LengthSqr<0.25) or (ExitDir.LengthSqr<0.25) then Continue;
      EntryDir:=EntryDir.Normalize; ExitDir:=ExitDir.Normalize;
      { Projections lingering on the incoming street can reverse by centimetres
        while the recorded rider is already travelling down the outgoing street.
        A genuine U-turn on the same arm must retain its vertices. }
      RawStart:=Projection.Project(Recorded[First]);
      RawDelta:=Projection.Project(Recorded[ExitIndex])-RawStart;
      Travel:=RawDelta.Length;
      if (Travel<4) or (TVector3.DotProduct(RawDelta,ExitDir)<0.8*Travel) or
         (Abs(TVector3.DotProduct(RawDelta,EntryDir))>0.4*Travel) then Continue;
      Furthest:=-1e30; RawFurthest:=0; Reversed:=False;
      for K:=First to ExitIndex do
      begin
        P:=Projection.Project(Centers[K])-EndPos;
        Along:=TVector3.DotProduct(P,EntryDir);
        if Furthest-Along>0.15 then Reversed:=True;
        Furthest:=Max(Furthest,Along);
        { A recorded excursion followed by a turn can have the same net
          displacement. Require continuous progress along the outgoing arm,
          allowing for stationary GPS jitter. }
        P:=Projection.Project(Recorded[K])-RawStart;
        Along:=TVector3.DotProduct(P,ExitDir);
        if (RawFurthest-Along>ClusterM) or
           (Abs(P.X*ExitDir.Z-P.Z*ExitDir.X)>Max(ClusterM,Travel*0.30)) then
        begin
          Reversed:=False;
          Break;
        end;
        RawFurthest:=Max(RawFurthest,Along);
      end;
      if not Reversed then Continue;
      if Length(Skip)=0 then SetLength(Skip,N);
      for K:=First to ExitIndex-1 do Skip[K]:=True;
    end;
  end;

  procedure Append(const P: TVector3; Width: Single; Source: Double);
  var Previous: TVector3;
  begin
    { Stationary FIT samples must not hide an endpoint behind empty edges. }
    if OutAndBack and (Count>0) then
    begin
      Previous:=Projection.Project(Ride[Count-1]);
      if (P-Previous).Length<0.001 then
      begin
        RideWidths[Count-1]:=Min(RideWidths[Count-1],Width);
        Exit;
      end;
    end;
    if Count=Length(Ride) then
    begin
      SetLength(Ride,Max(64,Count*2)); SetLength(RideWidths,Length(Ride));
      SetLength(RideSource,Length(Ride));
    end;
    Ride[Count]:=Projection.Unproject(P.X,P.Z);
    RideSource[Count]:=Source;
    RideWidths[Count]:=Width; Inc(Count);
  end;

  function WidthAt(Index: Integer): Single;
  begin
    if Index<Length(WorkWidths) then Result:=WorkWidths[Index] else Result:=0;
  end;


begin
  Ride:=nil; RideWidths:=nil; Count:=0; Detours:=0; N:=Length(Centers);
  if SourceIndices<>nil then SourceIndices^:=nil;
  if N<2 then Exit;
  OutAndBack:=RouteNeedsTurnarounds(Centers);
  { Bound each local search even for sparse GPX tracks. A closing edge is
    allowed only for nearby endpoints, never for the out-and-back route. }
  Work:=nil; WorkWidths:=nil; WorkCount:=0;
  MarkJunctionDrift;
  LastEdge:=N-1;
  if OutAndBack then Dec(LastEdge);
  for I:=0 to LastEdge do
  begin
    if (Length(Skip)>0) and Skip[I] then Continue;
    K:=I+1;
    if Length(Skip)>0 then while (K<N) and Skip[K] do Inc(K);
    C:=Projection.Project(Centers[I]); D:=Projection.Project(Centers[K mod N]);
    Steps:=Max(1,Ceil((D-C).Length/80));
    if WorkCount+Steps>Length(Work) then
    begin
      SetLength(Work,Max(WorkCount+Steps,Max(64,Length(Work)*2)));
      SetLength(WorkWidths,Length(Work));
      SetLength(WorkSource,Length(Work));
      if Length(DeckHeights)=N then SetLength(WorkDeck,Length(Work));
    end;
    for J:=0 to Steps-1 do
    begin
      A:=C+(D-C)*(J/Steps); Work[WorkCount]:=Projection.Unproject(A.X,A.Z);
      WorkSource[WorkCount]:=I+(K-I)*J/Steps;
      if Assigned(WorkDeck) then
      begin
        WorkDeck[WorkCount]:=DeckHeights[I];
        if J<>0 then WorkDeck[WorkCount]:=Min(DeckHeights[I],DeckHeights[K mod N])
      end;
      if I<Length(Widths) then WorkWidths[WorkCount]:=Widths[I] else WorkWidths[WorkCount]:=0;
      Inc(WorkCount);
    end;
  end;
  if OutAndBack then
  begin
    SetLength(Work,WorkCount+1); SetLength(WorkWidths,WorkCount+1);
    SetLength(WorkSource,WorkCount+1);WorkSource[WorkCount]:=N-1;
    Work[WorkCount]:=Centers[N-1];
    if Assigned(WorkDeck) then
    begin
      SetLength(WorkDeck,WorkCount+1);
      WorkDeck[WorkCount]:=DeckHeights[N-1]
    end;
    if N<=Length(Widths) then WorkWidths[WorkCount]:=Widths[N-1];
    Inc(WorkCount);
  end;
  N:=WorkCount;
  LastTarget:=N;
  if OutAndBack then Dec(LastTarget);
  A:=Projection.Project(Work[0]); W:=WidthAt(0);
  if Obstacles.TryPushOutXZ(A.X,A.Z,BaseY,MaxY,BUILDING_ROUTE_CLEARANCE_M,LevelAt(0)) then W:=0;
  Append(A,W,0); I:=1;SourceA:=0;
  while I<=LastTarget do
  begin
    J:=I;
    MinDeckY:=LevelAt(I-1);
    repeat
      { N is visited only for a nearby closing endpoint. }
      B:=Projection.Project(Work[J mod N]);
      if J=N then B:=Projection.Project(Ride[0]);
      if OutAndBack and (J=LastTarget) then
        if Obstacles.TryPushOutXZ(B.X,B.Z,BaseY,MaxY,BUILDING_ROUTE_CLEARANCE_M,LevelAt(J)) then WorkWidths[J]:=0;
      { Skipping consecutive covered samples can itself produce a span
        too long for the local search. Retain the last confirmed blocked
        point so a long roof is handled in bounded steps. }
      if (J>I) and ((B-A).LengthSqr>Sqr(BUILDING_ROUTE_MAX_SPAN_M)) then
      begin
        Dec(J);
        B:=Projection.Project(Work[J]);
        Status:=drTargetBlocked;
        Break;
      end;
      { Both endpoints and all skipped samples must clear the roof.
        An unknown sample, including a bridge approach, keeps XZ avoidance. }
      MinDeckY:=Min(MinDeckY,LevelAt(J));
      Status:=Obstacles.FindDetour(A,B,Points,MinDeckY);
      if (Status<>drTargetBlocked) or (J=LastTarget) then Break;
      Inc(J);
    until False;
    if J=N then SourceB:=Length(Centers) else SourceB:=WorkSource[J];
    if Status=drFound then
    begin
      RideWidths[Count-1]:=0;
      DetourLength:=0;Previous:=A;
      for K:=0 to High(Points) do begin
        DetourLength:=DetourLength+(Points[K]-Previous).Length;Previous:=Points[K];
      end;
      Along:=0;Previous:=A;
      for K:=0 to High(Points) do begin
        Along:=Along+(Points[K]-Previous).Length;Previous:=Points[K];
        Append(Points[K],0,SourceA+(SourceB-SourceA)*Along/Max(DetourLength,0.001));
      end;
      Inc(Detours);
    end
    else if Status=drClear then Append(B,WidthAt(J mod N),SourceB)
    else if Status in [drNoPassage,drTargetBlocked] then
    begin
      { An enclosed yard or touching buildings can leave no free path.
        Keep just this connector centered. Real wall contact and a
        sustained stop are still required before a rider can cross. }
      RideWidths[Count-1]:=0;
      Append(B,0,SourceB);
    end
    else
      raise Exception.CreateFmt('Building-safe route: cannot connect points %d..%d at (%.1f, %.1f)',
        [I-1,J,A.X,A.Z]);
    A:=B; I:=J+1;SourceA:=SourceB;
  end;
  if OutAndBack then
  begin
    { Return over the very same safe segments, including building detours.
      No second obstacle search, no far-end -> start connection. }
    N:=Count;
    if N<2 then raise Exception.Create('Building-safe route: no traversable segments');
    SetLength(Ride,2*N-2); SetLength(RideWidths,2*N-2);
    SetLength(RideSource,2*N-2);
    RideWidths[0]:=0; RideWidths[N-1]:=0; { approach turnarounds on the centerline }
    for I:=1 to N-2 do
    begin
      Ride[N-1+I]:=Ride[N-1-I];
      RideWidths[N-1+I]:=RideWidths[N-1-I];
      RideSource[N-1+I]:=RideSource[N-1-I];
    end;
    Count:=2*N-2;
  end
  else
    { Closing point equals the first one; GamePath closes the lap itself. }
    if Count>1 then Dec(Count);
  SetLength(Ride,Count); SetLength(RideWidths,Count);
  if SourceIndices<>nil then begin SetLength(RideSource,Count);SourceIndices^:=RideSource end;
end;
end.

program RouteDepartureTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dMapUtils, Osm3dTravelRoads,
  Osm3dVehicleData, Osm3dRouteDeparture, Osm3dRouteBuildings, Osm3dBuildingObstacleIndex;

type TTest = (Ordinary, Connected, PartialTags, Disconnected, Overpass, OneWay,
  WrongLayer, TooLong, SingleRoad, WrongNode, NoRoads, StaleNode);

procedure Check(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise Exception.Create(Msg);
end;

procedure Run(Kind: TTest);
var
  Projection: TLocalProjection;
  Raw,Centers,Ride: TRouteLatLonArray;
  Widths,RideWidths: TRouteWidthArray;
  Ways: TRouteWayIdArray;
  Roads: TTravelRoads;
  Guide: TRideGuide;
  Indices: TRouteSourceArray;
  Obstacles: TBuildingObstacleIndex;
  Status: TDepartureResult;
  I,N,Detours: Integer;
  Distance: Double;
  P,Q: TVector3;

  procedure Road(X0,Z0,X1,Z1: Single; Id,From,Dest: Integer);
  var J: Integer;
  begin
    J:=Length(Roads);
    SetLength(Roads,J+1);
    with Roads[J] do
    begin
      A:=Vector3(X0,0,Z0); B:=Vector3(X1,0,Z1); Width:=4; WayId:=Id;
      Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_BACKWARD;
      Traffic.NodeA:=From; Traffic.NodeB:=Dest;
    end;
  end;

  procedure Fix(X,Z: Single; Way: Integer);
  var J: Integer;
  begin
    J:=Length(Centers);
    SetLength(Centers,J+1); SetLength(Ways,J+1); SetLength(Widths,J+1);
    Centers[J]:=Projection.Unproject(X,Z);
    Ways[J]:=Way;
    if Way>0 then Widths[J]:=4;
  end;

begin
  Projection:=TLocalProjection.Create(TLatLon.Make(50,60));
  Obstacles:=TBuildingObstacleIndex.Create;
  try
    Fix(0,0,0);
    Fix(298,2,91);Fix(299,1,91);
    Fix(300,0,3);Fix(304,0,3);Fix(309,0,3);
    Fix(320,0,3);Fix(320,-100,4);Fix(0,-100,5);Fix(0,-3,1);
    Raw:=Copy(Centers);
    if Kind=SingleRoad then Road(-10,0,330,0,3,101,102)
    else if Kind<>NoRoads then begin
      Road(0,-10,0,35,1,101,102);
      if Kind=Overpass then Road(-20,20,300,20,2,105,106)
      else if Kind<>Disconnected then begin
        Road(0,35,300,35,2,102,103);
        if Kind=OneWay then Roads[1].Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_BACKWARD;
        if Kind=WrongLayer then begin
          Roads[1].Traffic:=Default(TTrafficRoadInfo);
          Roads[1].Traffic.Layer:=1;
        end;
        if Kind=WrongNode then Roads[1].Traffic.NodeA:=999;
        if Kind=StaleNode then Roads[1].A.X:=100;
        if Kind=PartialTags then Roads[1].Traffic:=Default(TTrafficRoadInfo);
        if Kind=TooLong then begin
          Roads[1].B:=Vector3(0,0,210);Roads[1].Traffic.NodeB:=110;
          Road(0,210,300,210,2,110,111);
          Road(300,210,300,35,2,111,103);
        end;
      end;
      Road(300,35,300,0,3,103,104);
      Road(300,0,320,0,3,104,107);
    end;
    { A shorter tempting crossing at z=0 has no shared junctions. }
    if Kind<>NoRoads then Road(-8,0,335,0,0,0,0);
    Status:=BuildRideGuide(Kind<>Ordinary,Raw,Centers,Widths,Ways,Roads,Projection,Guide);
    Check((Length(Raw)=10) and (Length(Centers)=10) and (Ways[0]=0) and
      (Widths[0]=0) and (Centers[0].DistanceTo(Centers[1])>290),'modified input');
    Check((Length(Guide.Centers)=Length(Guide.Widths)) and
      (Length(Guide.Recorded)=Length(Guide.Ways)) and
      (Length(Guide.Ways)=Length(Guide.Widths)),'parallel guide arrays');
    if Kind=Ordinary then begin
      Check((Status=depUnchanged) and (Length(Guide.Source)=0) and
        (Length(Guide.Centers)=Length(Centers)),'changed an unflagged recording');
      Exit;
    end;
    if Kind in [Connected,PartialTags,SingleRoad] then begin
      Check(Status=depConnected,'lost connected start');
      if Kind=SingleRoad then Distance:=300 else Distance:=370;
      Check(Abs(Guide.ConnectionM-Distance)<0.05,'wrong distance or invented shortcut');
      Check(Guide.JoinIndex=3,'side-street spur at reacquisition');
      Check(not RouteNeedsTurnarounds(Guide.Centers),'doubled a loop');
    end else begin
      Check(Status=depOpenTrack,'routed across disconnected or forbidden road');
      Check(Guide.Source[0]=1,'dropped first valid open fix');
      Check(RouteNeedsTurnarounds(Guide.Centers),'closed over a missing road');
    end;
    PrepareBuildingSafeRoute(Guide.Centers,Guide.Widths,Projection,Obstacles,
      Ride,RideWidths,Detours,@Indices,Guide.Recorded,Guide.Ways);
    MapGuideSources(Guide,Indices);
    N:=Length(Ride);
    Check((N=Length(Indices)) and (N=Length(RideWidths)) and (N>=2),'index mapping');
    for I:=0 to N-1 do
    begin
      P:=Projection.Project(Ride[I]);Q:=Projection.Project(Ride[(I+1) mod N]);
      Check((Q-P).Length<=80.01,'oversized jump in derived path');
      Check((Indices[I]>=0) and (Indices[I]<=Length(Centers)),'source out of bounds');
      if (I>0) and ((Status=depConnected) or (I<=N div 2)) then
        Check(Indices[I]>=Indices[I-1],'non-monotone FIT mapping');
      if (Status=depOpenTrack) and (I>0) then
        Check(Abs(Indices[I]-Indices[N-I])<0.0001,'return lost source mapping');
    end;
    if Status=depConnected then begin
      Check((Indices[0]=0) and (Indices[1]>0) and
        (Indices[1]<1),'missing fractional altitude anchor');
      Check(Abs(Indices[N-1]-High(Centers))<0.0001,'lost final GPS anchor');
    end;
    Writeln('PASS case=',Ord(Kind),' status=',Ord(Status),' length=',Guide.ConnectionM:0:1);
  finally
    Obstacles.Free;Projection.Free;
  end;
end;

var Kind: TTest;
begin
  for Kind:=Low(Kind) to High(Kind) do Run(Kind);
  Writeln('PASS route departure');
end.

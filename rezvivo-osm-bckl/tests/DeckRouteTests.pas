program DeckRouteTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dTileX3D, Osm3dVehicleData,
  Osm3dMapUtils, Osm3dDetourTypes, Osm3dDeckClearance, Osm3dBuildingObstacleIndex,
  Osm3dRouteBuildings;
var
  Projection: TLocalProjection; Index: TBuildingObstacleIndex;
  Road,Other: TTileRoadSeg; Decks: TDeckSegments; Levels: TRouteDeckHeights;
  Widths,RideWidths: TRouteWidthArray; Centers,Ride: TRouteLatLonArray;
  Ways: TRouteWayIdArray; Origin:TLatLon; I,Count,Detours: Integer;
  Points:TDetourPoints; P:TVector3;

procedure Check(OK:Boolean; const Msg:String);
begin
  Inc(Count);
  if not OK then raise Exception.Create(Msg)
end;

procedure Building(X,Roof:Single);
var A:TBuildingObstacleArray;
begin
  SetLength(A,1); SetLength(A[0].Footprint,4);
  A[0].Footprint[0]:=Vector3(X-2,0,-2); A[0].Footprint[1]:=Vector3(X+2,0,-2);
  A[0].Footprint[2]:=Vector3(X+2,0,2); A[0].Footprint[3]:=Vector3(X-2,0,2);
  A[0].BaseY:=Roof-4; A[0].MaxY:=Roof; RebuildObstacleAABB(A[0]);
  Index.AddObstacles(A,1)
end;

procedure Route;
begin
  Levels:=MatchDeckHeights(Decks,Projection,Centers,Ways);
  PrepareBuildingSafeRoute(Centers,Widths,Projection,Index,Ride,RideWidths,
    Detours,nil,nil,Ways,Levels)
end;

begin
  Origin.Lat:=55.773; Origin.Lon:=37.623;
  Projection:=TLocalProjection.Create(Origin,WorldScaleLatBand(Origin.Lat));
  Index:=TBuildingObstacleIndex.Create;
  try
    Road:=Default(TTileRoadSeg); Road.X0:=-60; Road.X1:=60; Road.Width:=11.75;
    Road.IsBridge:=True; Road.WayId:=4100000001; Road.Traffic.Layer:=1;
    Road.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_BRIDGE or TRAFFIC_MOTOR;
    Road.Traffic.Y0:=155; Road.Traffic.Y1:=157;
    SetLength(Centers,6); SetLength(Ways,6); SetLength(Widths,6);
    for I:=0 to 5 do
    begin
      Centers[I]:=Projection.Unproject(I*24-60,0);
      Ways[I]:=Road.WayId; Widths[I]:=Road.Width
    end;
    Building(0,147.33);
    CollectDeckSegment(Decks,Road);
    Route;
    Check((Length(Levels)=0) and (Detours>0),'absent deck heights must keep avoidance');
    Road.Traffic.Flags:=Road.Traffic.Flags or TRAFFIC_HEIGHT_VALID;
    Other:=Road; Other.Z0:=5; Other.Z1:=5; Other.Traffic.Y0:=35; Other.Traffic.Y1:=37;
    CollectDeckSegment(Decks,Other);
    Route;
    Check(Detours>0,'another segment of this way is at the wrong XZ');
    CollectDeckSegment(Decks,Road);
    Route;
    Check((Detours=0) and (Length(Ride)=10),'roof below road caused detour');
    for I:=0 to 5 do
    begin
      Check(Abs(Levels[I]-(155+I*0.4))<0.002,'matched deck interpolation');
      if (I>0) and (I<5) then Check(RideWidths[I]=Road.Width,'bridge lane width lost');
      Check(Abs(Projection.Project(Ride[I]).Z)<0.001,'spurious lateral shift')
    end;
    Ways[3]:=20; Route;
    Check(Detours>0,'street under the bridge ignored a building');
    Ways[3]:=Road.WayId;
    Building(-60,147); Building(60,147); Route;
    Check((Ride[0].DistanceTo(Centers[0])<0.005) and
      (Ride[5].DistanceTo(Centers[5])<0.005),'turnaround displaced by roof');
    Building(6,158); Route;
    Check(Detours>0,'higher wall on same span should still obstruct');
    P:=Vector3(-12,0,0);
    Check(Index.FindDetour(P,Vector3(12,0,0),Points,156)=drFound,'tall obstacle missed');
    for I:=0 to High(Points) do Check(Points[I].X>0,'detour around suppressed roof');
    Index.Clear; Building(0,155.55); Route;
    Check(Detours>0,'insufficient clearance accepted');
    Index.Clear; Building(0,-8); Decks:=Default(TDeckSegments);
    Road.Traffic.Y0:=-1; Road.Traffic.Y1:=1; CollectDeckSegment(Decks,Road); Route;
    Check(Detours=0,'real elevation crossing zero rejected');
    Check(Index.FindDetour(P,Vector3(12,0,0),Points)=drFound,'default query must use XZ')
  finally
    Index.Free; Projection.Free
  end;
  Writeln('PASS DeckRouteTests checks=',Count)
end.

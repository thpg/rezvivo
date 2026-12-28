program RouteSnapCachedCornerTests;
{$mode objfpc}{$H+}
{ Replay the complete 1621-point Ahun route using cached road topology.
  No network, generation or GL. Only the explicitly supplied fixture output
  is written; the production v7 cache and O3DT inputs remain untouched. }
uses SysUtils,Math,md5,CastleVectors,FitFile,GpxFile,Osm3dStudioSettings,
  Osm3dGeoMath,Osm3dMapUtils,Osm3dGeoTileGrid,Osm3dGeoTileBlock,
  Osm3dGeoTileCache,Osm3dTileX3D,Osm3dRouteCoverage,Osm3dRouteSnapper,
  Osm3dRouteSnapCache,Osm3dRouteBuildings,Osm3dBuildingObstacleIndex;
var S:TStudioSettings;F:TFitFile;Origin,SO:TLatLon;P:TLocalProjection;Cache:TGeoTileCache;
  Tiles:TGeoTileIdArray;Raw,Snapped,Centers,OldSnapped,OldCenters,Loaded,LoadedCenters,
    Ride,LoadedRide:TRouteLatLonArray;W,OldW,LoadedW,RideW,LoadedRideW:TRouteWidthArray;
  Ways,OldWays,LoadedWays:TRouteWayIdArray;Road:TTileRoadSegArray;R:TTileRoadSeg;
  Segs:TSnapSegmentArray;Seg:TSnapSegment;I,J,N,Changed,Detours:Integer;
  C,A,B:TVector3;Obs:TBuildingObstacleIndex;Buildings:TBuildingObstacleArray;
  BeforeDigest:TMD5Digest;Started:QWord;

procedure Check(OK:Boolean;const Text:string);
begin if not OK then raise Exception.Create(Text) end;

function ExpectedChanged(Index:Integer):Boolean;
begin
  case Index of
    15,16,91,92,126,127,156,157,158,489,490,491,492,493,494,523,524,525,526,
    534,535,536,555,606,607,615,1218,1219,1220,1429,1509:Result:=True;
    else Result:=False;
  end;
end;

begin
  Check(ParamCount=5,'route cache-root gen-hash v7-snap-reference fixture-output');
  Check(ParamStr(4)<>ParamStr(5),'fixture output must not overwrite v7');
  BeforeDigest:=MD5File(ParamStr(4));
  S:=TStudioSettings.Defaults;F:=NewRouteParserForFile(ParamStr(1));
  Check(F.LoadFromFile(ParamStr(1)),'read route');Raw:=Copy(F.RouteLatLon);F.Free;
  Check(Length(Raw)=1621,'wrong raw fixture');Origin:=TRouteSrc.OriginCentroid(Raw);
  P:=TLocalProjection.Create(Origin,EffectiveWorldScaleLat(S,Origin.Lat));
  Cache:=TGeoTileCache.Create(ParamStr(2),ParamStr(3),S.HeightmapZoom,GEO_TILE_EDGE_PX,
    EffectiveWorldScaleLat(S,Origin.Lat));Obs:=TBuildingObstacleIndex.Create;Segs:=nil;
  try
    Check(LoadRouteSnapCache(ParamStr(4),Length(Raw),OldSnapped,OldCenters,OldW,OldWays),
      'v7 fixture checksum');
    Tiles:=RouteCoverageTiles(Cache.Grid,Raw,ROUTE_SNAP_MARGIN_M);N:=0;
    Check(Pos('route-snap-v12',RouteSnapCachePath(Cache,Tiles,Raw,Origin,
      EffectiveWorldScaleLat(S,Origin.Lat)))>0,'obsolete snap namespace');
    for I:=0 to High(Tiles) do begin
      Check(Cache.TryLoadRoadSegs(Tiles[I],Road,SO),'missing cached roads');C:=P.Project(SO);
      for J:=0 to High(Road) do begin
        R:=RoadSegmentToFrame(Road[J],C,TileFrameScaleX(Tiles[I],Cache.Grid,
          EffectiveWorldScaleLat(S,Origin.Lat),S.WorldScaleLatDeg));
        if TRouteSnapper.MakeSnapSegment(R.X0,R.Z0,R.X1,R.Z1,R.Width,R.WayId,Seg,R.IsBridge) then begin
          if N=Length(Segs) then SetLength(Segs,Max(1024,N*2));Segs[N]:=Seg;Inc(N);
        end;
      end;
      Check(Cache.TryLoadBuildingObstacles(Tiles[I],Buildings,SO),'missing cached obstacles');
      C:=P.Project(SO);Buildings:=OffsetObstaclesXZ(Buildings,C.X,C.Z,
        TileFrameScaleX(Tiles[I],Cache.Grid,EffectiveWorldScaleLat(S,Origin.Lat),S.WorldScaleLatDeg));
      Obs.AddObstacles(Buildings,Tiles[I].ToKey);
    end;
    SetLength(Segs,N);Started:=GetTickCount64;
    Snapped:=TRouteSnapper.Snap(Raw,Segs,P,W,Centers,nil,'',nil,@Ways);
    Writeln('Snap ms=',GetTickCount64-Started,' segments=',N,' cached tiles=',Length(Tiles));
    Changed:=0;
    for I:=0 to High(Raw) do begin
      A:=P.Project(Centers[I]);B:=P.Project(OldCenters[I]);
      if ((A-B).Length>0.002) or (Ways[I]<>OldWays[I]) then begin
        Inc(Changed);Check(ExpectedChanged(I),'unexpected correction at '+IntToStr(I));
        Writeln('changed point=',I,' displacement=',(A-B).Length:0:3,
          ' old-way=',OldWays[I],' new-way=',Ways[I]);
      end else Check(not ExpectedChanged(I),'known wrong projection remains at '+IntToStr(I));
      if not ExpectedChanged(I) then Check(W[I]=OldW[I],'unrelated road width changed');
    end;
    Check(Changed=31,'unexpected changed point count');
    A:=P.Project(Centers[156]);B:=P.Project(Raw[156]);
    Check((A-B).Length<0.31,'close corner replaced by distant previous endpoint');
    Check((Ways[156]=77767914) and (Ways[157]=53214927) and (Ways[158]=53214927),
      'junction turn still held on incoming way');
    Check((Ways[126]=77767914) and (Ways[127]=77767914),'previous short false return remains');
    for I:=489 to 491 do Check(Ways[I]=785650921,'recorded narrow entry suppressed');
    for I:=492 to 494 do Check(Ways[I]=1561305433,'recorded narrow continuation suppressed');
    for I:=523 to 533 do begin
      Check(Ways[I]=785650920,'recorded connected branch erased by rejoin');
      Check((P.Project(Centers[I])-P.Project(Raw[I])).Length<0.6,'exact branch displaced');
    end;
    PrepareBuildingSafeRoute(OldCenters,OldW,P,Obs,LoadedRide,LoadedRideW,Detours);
    Writeln('old with same obstacles: points=',Length(LoadedRide),' detours=',Detours);
    PrepareBuildingSafeRoute(Centers,W,P,Obs,Ride,RideW,Detours);
    Writeln('actual obstacles=',Obs.Count,' ride points=',Length(Ride),' detours=',Detours);
    for I:=1 to Length(Ride) div 2-1 do if RideW[I]=0 then begin
      A:=P.Project(Ride[I]);Writeln('zero-width index=',I,' point=',A.X:0:3,',',A.Z:0:3);
    end;
    Check(Length(Ride)=3230,'unexpected full derived route point count');
    Check(Detours=1,'the existing far-end building detour changed');
    Check(SaveRouteSnapCache(ParamStr(5),Snapped,Centers,W,Ways),'write fixture cache');
    Check(LoadRouteSnapCache(ParamStr(5),Length(Raw),Loaded,LoadedCenters,LoadedW,LoadedWays),
      'fixture cache hit/checksum');
    for I:=0 to High(Raw) do Check((LoadedCenters[I].Lat=Centers[I].Lat) and
      (LoadedCenters[I].Lon=Centers[I].Lon) and (LoadedW[I]=W[I]) and
      (LoadedWays[I]=Ways[I]),'cache changed snap result');
    PrepareBuildingSafeRoute(LoadedCenters,LoadedW,P,Obs,LoadedRide,LoadedRideW,Detours);
    Check(Length(LoadedRide)=Length(Ride),'cache-hit geometry differs');
    for I:=0 to High(Ride) do begin
      Check(LoadedRide[I].DistanceTo(Ride[I])<0.001,'cache-hit vertex differs');
      if (I>0) and (I<Length(Ride) div 2) then
        Check(Ride[I].DistanceTo(Ride[Length(Ride)-I])<0.001,'mirrored route differs');
    end;
    Check(MD5Print(BeforeDigest)=MD5Print(MD5File(ParamStr(4))),'production cache was modified');
    Writeln('PASS actual complete cached Ahun: 1621 raw, 3230 ride, 31 local corrections, ',
      'one retained building detour, all other points/widths unchanged, mirror/cache-hit identical');
  finally Obs.Free;Cache.Free;P.Free end;
end.

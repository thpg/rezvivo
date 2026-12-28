program FreshBridgeProbe;
{$mode objfpc}{$H+}{$codepage UTF8}
{ Rebuild the Turya approaches from a local OSM cache. This checks the
  horizontal bearing cut, independently of saved mesh heights and DEM.
  DeckSeamTests checks the fully built tile with elevation data. }
uses {$IFDEF LCL}LazUTF8,{$ENDIF}SysUtils,Math,CastleVectors,
  Osm3dGeoMath,Osm3dGeomRoads,Osm3dGeomMesh,Osm3dOsmData,
  Osm3dStudioSettings,Osm3dStreamingLauncher,Osm3dBlockGenerator,
  Osm3dCache,Osm3dCacheHTTPFetcher,Osm3dGeoTileCache,Osm3dGeoTileGrid,
  Osm3dTileX3D,Osm3dTileBinary,Osm3dGroundComposite,Osm3dGeomBridges;
var S:TStudioSettings; H:string; Model:TTileModel; Cache:TGeoTileCache;
  Http:THTTPFetcherWithCache; Generator:TOsm3dBlockGenerator; DS:TOSMDataset;
  P:TLocalProjection; Box:TLatLonBox; Roads:TRoadMeshes;
  Segs:TRoadCenterlineSegArray; K:TRoadKind; M:TMesh; I,J:Integer;
  Sp:TBridgeSpecArray;B,L:Integer;DX,DZ,D,Lo:Double; N:Integer;
  V:TMeshVertex;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  if ParamCount<>2 then raise Exception.Create('Usage: FreshBridgeProbe scene.o3dt cache-root');
  S:=TStudioSettings.Defaults; S.CacheRoot:=ParamStr(2);
  H:=ComputeGenHash(S,GEO_TILE_EDGE_M);
  Model:=TTileBinary.LoadFile(ParamStr(1),[]);
  Cache:=TGeoTileCache.Create(ParamStr(2),H,13,256);
  Http:=THTTPFetcherWithCache.Create(TFileSystemCache.Create(ParamStr(2)),True);
  Generator:=TOsm3dBlockGenerator.Create(Http,nil,nil,S,H,GEO_TILE_EDGE_M);
  P:=TLocalProjection.Create(Model.Origin,WorldScaleLatBand(Model.Origin.Lat));
  DS:=nil;
  try
    Box:=Model.Box;
    Box.MinLat-=0.001;Box.MaxLat+=0.001;
    Box.MinLon-=0.002;Box.MaxLon+=0.002;
    DS:=Generator.CachedOsmDatasetForBox(Box);
    if DS=nil then raise Exception.Create('No cached OSM for this tile');
    Cache.Recipes.Apply(DS,Box);
    Roads:=TRoadBuilder.BuildAll(DS,nil,P,Segs,nil,nil,True,True);
    try
      Sp:=TBridgeBuilder.Collect(DS,P,nil,nil,nil,nil,Segs);
      Writeln('Bridges ',Length(Sp));
      TBridgeBuilder.ClipRoadsUnderDecks(Sp,Roads,nil);
      N:=0;
      for B:=0 to High(Sp) do if Sp[B].WayId=67142936 then with Sp[B] do begin
        Writeln(WayId,' to ',ApprStartWayId,' ',ApprEndWayId,' weld=',WeldJoints,' span points ',Length(Center));
        for I:=0 to High(Segs) do
          if ((Segs[I].Traffic.NodeA=811007570) and (Segs[I].Traffic.NodeB=811007497)) or
             ((Segs[I].Traffic.NodeB=811007570) and (Segs[I].Traffic.NodeA=811007497)) then
            if (ApprStartWayId<>Segs[I].WayId) and (ApprEndWayId<>Segs[I].WayId) then
              raise Exception.Create('Approach does not use the merged ribbon owner');
        L:=High(Center);
        if L<1 then raise Exception.Create('Missing span');
        if ApprStartWayId=67142864 then begin L:=0;J:=1 end
        else if ApprEndWayId=67142864 then J:=L-1
        else raise Exception.Create('Lost connection to the road approach');
        DX:=Center[L].X-Center[J].X;DZ:=Center[L].Z-Center[J].Z;
        D:=Hypot(DX,DZ);
        if D<0.001 then raise Exception.Create('Degenerate deck');
        DX:=DX/D;DZ:=DZ/D;
        Lo:=1e10;
        for K:=Low(TRoadKind) to High(TRoadKind) do begin
          M:=Roads.UVMesh[K];
          if M=nil then Continue;
          for I:=0 to M.TriangleCount*3-1 do begin
            V:=M.VertexAt[M.Indices[I]];
            if V.OsmId<>67142864 then Continue;
            D:=(V.Position.X-Center[L].X)*DX+(V.Position.Z-Center[L].Z)*DZ;
            Lo:=Min(Lo,D);Inc(N)
          end
        end;
        Writeln('edge ',Center[L].X:1:4,' ',Center[L].Z:1:4,' vertices ',N,' min clearance ',Lo:1:6);
        if (N=0) or (Abs(Lo)>0.02) then raise Exception.Create('wrong cut');
      end;
      if N=0 then raise Exception.Create('missing bridge');
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind) to High(TRoadKind) do begin Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free end;
    end;
  finally DS.Free;P.Free;Generator.Free;Http.Free;Cache.Free;Model.Free end;
  Writeln('PASS FreshBridgeProbe')
end.

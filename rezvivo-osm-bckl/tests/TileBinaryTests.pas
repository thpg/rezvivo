program TileBinaryTests;
{$mode objfpc}{$H+}{$codepage UTF8}
uses Classes, SysUtils, Math, Windows, CastleVectors, Osm3dGeoMath,
  Osm3dGeoTileGrid, Osm3dGeomMesh, Osm3dSceneMaterials, Osm3dGeomPOI,
  Osm3dRoadSurface, Osm3dTileX3D, Osm3dTileBinary, Osm3dGeoTileCache,
  Osm3dBuildingObstacleIndex, Osm3dRouteSnapCache, Osm3dMapUtils;

procedure Check(OK: Boolean; const Msg: string);
begin if not OK then raise Exception.Create(Msg) end;

procedure EqualBytes(A, B: Pointer; N: SizeInt; const Msg: string);
begin Check((N = 0) or CompareMem(A, B, N), Msg) end;

procedure Compare(A, B: TTileModel);
var I, J: Integer; MA, MB: TTileMeshRec; VA, VB: TMeshVertexArray;
  IA, IB: TMeshIndexArray; TA, TB: TTileTreeRec; RA, RB: TTileRoadSeg;
  PA, PB: TTilePOIRec;
begin
  Check(A.TileId.Equals(B.TileId) and (A.GenHash = B.GenHash), 'identity');
  Check(A.BridgeSurfacesBaked=B.BridgeSurfacesBaked, 'bridge bake marker');
  EqualBytes(@A.Origin, @B.Origin, SizeOf(A.Origin), 'origin');
  EqualBytes(@A.Box, @B.Box, SizeOf(A.Box), 'bbox');
  Check(A.MeshCount = B.MeshCount, 'mesh count');
  for I := 0 to A.MeshCount-1 do
  begin
    MA := A.Meshes[I]; MB := B.Meshes[I];
    Check((MA.Name = MB.Name) and (MA.Material = MB.Material) and (MA.Solid = MB.Solid), 'mesh properties');
    VA := MA.Mesh.Vertices; VB := MB.Mesh.Vertices;
    IA := MA.Mesh.Indices; IB := MB.Mesh.Indices;
    Check((Length(VA) = Length(VB)) and (Length(IA) = Length(IB)), 'geometry count');
    for J := 0 to High(VA) do
    begin
      EqualBytes(@VA[J].Position, @VB[J].Position, 32, 'vertex bits');
      Check(VA[J].OsmId = VB[J].OsmId, '64-bit OSM ID');
    end;
    EqualBytes(Pointer(IA), Pointer(IB), Length(IA)*4, 'indices');
    Check((Length(MA.MatIds) = Length(MB.MatIds)) and
      (Length(MA.WaterScale) = Length(MB.WaterScale)) and
      (Length(MA.BorderIdx) = Length(MB.BorderIdx)), 'mesh attribute lengths');
    EqualBytes(Pointer(MA.MatIds), Pointer(MB.MatIds), Length(MA.MatIds)*4, 'material ids');
    EqualBytes(Pointer(MA.WaterScale), Pointer(MB.WaterScale), Length(MA.WaterScale)*4, 'water scales');
    EqualBytes(Pointer(MA.BorderIdx), Pointer(MB.BorderIdx), Length(MA.BorderIdx)*4, 'seam indices');
  end;
  Check(A.TreeCount = B.TreeCount, 'tree count');
  for I := 0 to A.TreeCount-1 do
  begin
    TA := A.Trees[I]; TB := B.Trees[I];
    EqualBytes(@TA.X, @TB.X, 24, 'tree float bits');
    EqualBytes(@TA.Procedural, @TB.Procedural, 12, 'procedural tags');
    Check(TA.IsShrub = TB.IsShrub, 'shrub flag');
  end;
  Check(A.POICount = B.POICount, 'POI count');
  for I := 0 to A.POICount-1 do
  begin
    PA := A.POIs[I]; PB := B.POIs[I];
    Check(PA.Kind = PB.Kind, 'POI kind');
    EqualBytes(@PA.Position, @PB.Position, 16, 'POI floats');
    Check(PA.Height=PB.Height,'POI lamp height');
  end;
  Check(A.RoadSegCount = B.RoadSegCount, 'road count');
  for I := 0 to A.RoadSegCount-1 do
  begin
    RA := A.RoadSegs[I]; RB := B.RoadSegs[I];
    EqualBytes(@RA.X0, @RB.X0, 20, 'road coordinates');
    Check((RA.WayId = RB.WayId) and (RA.IsBridge = RB.IsBridge), 'road identity');
    EqualBytes(@RA.Surface, @RB.Surface, SizeOf(RA.Surface), 'road surface/profile');
  end;
  Check(Length(A.BuildingObstacles) = Length(B.BuildingObstacles), 'building count');
  for I := 0 to High(A.BuildingObstacles) do
  begin
    Check((A.BuildingObstacles[I].BaseY = B.BuildingObstacles[I].BaseY) and
      (A.BuildingObstacles[I].MaxY = B.BuildingObstacles[I].MaxY), 'building height');
    Check(Length(A.BuildingObstacles[I].Footprint) = Length(B.BuildingObstacles[I].Footprint), 'footprint count');
    for J := 0 to High(A.BuildingObstacles[I].Footprint) do
      Check((A.BuildingObstacles[I].Footprint[J].X = B.BuildingObstacles[I].Footprint[J].X) and
        (A.BuildingObstacles[I].Footprint[J].Z = B.BuildingObstacles[I].Footprint[J].Z), 'footprint');
  end;
  Check(Length(A.ModelInstances) = Length(B.ModelInstances), 'model count');
  for I := 0 to High(A.ModelInstances) do
  begin
    Check(A.ModelInstances[I].FileName = B.ModelInstances[I].FileName, 'model filename');
    EqualBytes(@A.ModelInstances[I].Position, @B.ModelInstances[I].Position, 12, 'model position');
    EqualBytes(@A.ModelInstances[I].Scale, @B.ModelInstances[I].Scale, 12, 'model scale');
    EqualBytes(@A.ModelInstances[I].Rotation, @B.ModelInstances[I].Rotation, 16, 'model rotation');
  end;
  Check(Length(A.Manholes) = Length(B.Manholes), 'manhole count');
  for I := 0 to High(A.Manholes) do
  begin
    EqualBytes(@A.Manholes[I].Position, @B.Manholes[I].Position, 28, 'manhole floats');
    Check(A.Manholes[I].Kind = B.Manholes[I].Kind, 'manhole kind');
  end;
end;

function Sample: TTileModel;
var Mesh: TMesh; V: TMeshVertex; Ids: TTileMatIdArray;
  Water: TTileWaterScaleArray; T: TTileTreeRec; R: TTileRoadSeg; I: Integer;
begin
  Result := TTileModel.Create;
  Result.BridgeSurfacesBaked:=True;
  Result.GenHash := 'binary-test-v1'; Result.TileId := TGeoTileId.Make(0, True, 5001, 2993);
  Result.Origin := TLatLon.Make(43.123456789, 39.987654321);
  Result.Box.MinLat := 43; Result.Box.MinLon := 39;
  Result.Box.MaxLat := 44; Result.Box.MaxLon := 40;
  Mesh := TMesh.Create('проверка швов'); FillChar(V, SizeOf(V), 0);
  for I := 0 to 5 do
  begin
    V.Position := Vector3(I mod 3, 0.125, 4);
    if I < 3 then V.Normal := Vector3(0, 1, 0) else V.Normal := Vector3(0, 0, 1);
    V.UV := Vector2(I/7, I/3); V.OsmId := Int64(12345678901234)+I;
    Mesh.AddVertex(V);
  end;
  Mesh.AddTriangle(0, 1, 2); Mesh.AddTriangle(3, 4, 5);
  SetLength(Ids, 6); SetLength(Water, 6);
  for I := 0 to 5 do begin Ids[I] := I; Water[I] := 0.1*(I+1) end;
  Result.AddCompositeMesh('проверка швов', smkSurface, Mesh, Ids, False);
  Result.SetWaterScale(0, Water); Ids := nil; SetLength(Ids, 2); Ids[1] := 5;
  Result.SetBorderIdx(0, Ids);
  Result.AddMesh('empty', smkSurface, TMesh.Create);
  FillChar(T, SizeOf(T), 0);
  for I := 0 to 2 do
  begin
    T.X := I+0.25; T.Y := 42; T.Z := -I; T.Scale := 10.25;
    T.Rotation := 2.3; T.Seed := 0.349123; T.IsShrub := I = 1;
    T.Procedural.TypePlusOne := I*7;
    T.Procedural.LatE7 := 431234567; T.Procedural.LonE7 := -123456789;
    Result.AddTree(T);
  end;
  Result.AddPOI(Low(TPOIKindExt), Vector3(1, 2, 3), 0.75);
  Result.AddPOI(High(TPOIKindExt), Vector3(3, 2, 1), -2.3);
  Result.AddPOI(pkxLampCurved,Vector3(4,5,6),0.5,7.2);
  FillChar(R, SizeOf(R), 0);
  R.X0 := 1.1; R.Z0 := 2.2; R.X1 := 3.3; R.Z1 := 4.4;
  R.Width := 9.6; R.WayId := 9876543210123; R.IsBridge := True;
  R.Surface.ForwardLanes := 2; R.Surface.BackwardLanes := 1;
  R.Surface.UVMin := -1; R.Surface.UVMax := 2; R.Surface.UVScale := 12;
  R.Surface.Marked := 1; R.Surface.Asphalt := ROAD_SURFACE_CONCRETE;
  R.Surface.Condition := 5; R.Surface.Layout.Count := 3;
  R.Surface.Layout.BothWays := 1; R.Surface.Layout.Custom := 1;
  R.Surface.Layout.Edge := 0.2;
  for I := 0 to 2 do R.Surface.Layout.Widths[I] := 3.2;
  Result.AddRoadSeg(R); R.IsBridge := False; R.Surface.Layout.Count := 0;
  R.Width:=8;R.Surface.WidthStart:=6;R.Surface.WidthEnd:=8;
  FillChar(R.Surface.Layout.Widths, SizeOf(R.Surface.Layout.Widths), 0);
  Result.AddRoadSeg(R);
  SetLength(Result.BuildingObstacles, 1);
  with Result.BuildingObstacles[0] do
  begin
    BaseY := 3; MaxY := 20; SetLength(Footprint, 4);
    Footprint[0] := Vector3(0, 0, 0); Footprint[1] := Vector3(10, 0, 0);
    Footprint[2] := Vector3(10, 0, 5); Footprint[3] := Vector3(0, 0, 5);
  end;
  RebuildObstacleAABB(Result.BuildingObstacles[0]);
  SetLength(Result.ModelInstances, 2);
  for I := 0 to 1 do with Result.ModelInstances[I] do
  begin
    FileName := 'models/маяк.glb'; Position := Vector3(I, 2, 3);
    Rotation := Vector4(0, 1, 0, 0.25); Scale := Vector3(2, 3, 4);
  end;
  SetLength(Result.Manholes, 1);
  with Result.Manholes[0] do
  begin Position := Vector3(1, 2, 3); Normal := Vector3(0, 1, 0); Rotation := 0.7; Kind := 8 end;
end;

procedure WriteText(const Path, Text: string);
var S: TStringList;
begin
  S := TStringList.Create;
  try S.Text := Text; S.SaveToFile(Path) finally S.Free end;
end;

procedure ExpectBad(const Path: string);
var M: TTileModel; Failed: Boolean;
begin
  Failed := False; M := nil;
  try M := TTileBinary.LoadFile(Path) except on E: Exception do Failed := True end;
  M.Free; Check(Failed, 'corrupt tile accepted');
end;

procedure UnitTests;
var A, B, C: TTileModel; Cache: TGeoTileCache;
  Mem: TMemoryStream; Offset: QWord; N: LongWord;
  Segs: TTileRoadSegArray; Obs: TBuildingObstacleArray; Origin: TLatLon;
  Bytes:Int64;
  Root, Path, BinaryPath, Snap1, Snap2, LibraryRoot: string; Tiles: TGeoTileIdArray;
  Route: TRouteLatLonArray;
begin
  Root := ExpandFileName('tile-cache-tests'); ForceDirectories(Root);
  Path := Root + PathDelim + 'sample.o3dt'; A := Sample;
  try
    TTileBinary.SaveFile(Path, A); B := TTileBinary.LoadFile(Path);
    try Compare(A, B) finally B.Free end;
    B := TTileBinary.LoadFile(Path, [tblRoads, tblBuildings]);
    try
      Check((B.MeshCount = 0) and (B.TreeCount = 0) and (B.POICount = 0), 'partial load read geometry');
      Check((B.RoadSegCount = 2) and (Length(B.BuildingObstacles) = 1), 'partial layers');
      Check((B.RoadSegs[1].Surface.WidthStart=6) and (B.RoadSegs[1].Surface.WidthEnd=8),
        'partial road load lost endpoint widths');
    finally B.Free end;
    Mem := TMemoryStream.Create;
    try
      Mem.LoadFromFile(Path);
      Mem.Position := 32+40+8; Mem.ReadBuffer(Offset, 8); { first MESH payload }
      PByte(Mem.Memory+Offset+3)^ := PByte(Mem.Memory+Offset+3)^ xor $40;
      Mem.SaveToFile(Root + PathDelim + 'bad-mesh.o3dt');
      ExpectBad(Root + PathDelim + 'bad-mesh.o3dt');
      B := TTileBinary.LoadFile(Root + PathDelim + 'bad-mesh.o3dt', [tblRoads]);
      try Check(B.RoadSegCount = 2, 'independent chunk read failed') finally B.Free end;
      Mem.LoadFromFile(Path); Mem.Size := Mem.Size-1;
      Mem.SaveToFile(Root + PathDelim + 'truncated.o3dt'); ExpectBad(Root + PathDelim + 'truncated.o3dt');
      Mem.LoadFromFile(Path); Mem.Position := 16; N := High(LongWord); Mem.WriteBuffer(N, 4);
      Mem.SaveToFile(Root + PathDelim + 'bad-count.o3dt'); ExpectBad(Root + PathDelim + 'bad-count.o3dt');
    finally Mem.Free end;
    B := TTileModel.Create;
    try TTileBinary.SaveFile(Root + PathDelim + 'empty.o3dt', B);
      C := TTileBinary.LoadFile(Root + PathDelim + 'empty.o3dt');
      try Compare(B, C) finally C.Free end;
    finally B.Free end;

    WriteText(Root + PathDelim + 'tile-cache-format.cfg', 'x3d');
    Cache := TGeoTileCache.Create(Root, A.GenHash, 13, 256);
    try Cache.Delete(A.TileId); Cache.Save(A.TileId, A); Path := Cache.PathFor(A.TileId);
      Check(ExtractFileExt(Path) = '.x3d', 'text option');
      Check(Cache.Has(A.TileId), 'text presence');
    finally Cache.Free end;
    FreeAndNil(A); A := TTileX3D.LoadFile(Path); { text precision is the migration input }
    WriteText(Root + PathDelim + 'tile-cache-format.cfg', 'binary');
    Cache := TGeoTileCache.Create(Root, A.GenHash, 13, 256);
    try
      BinaryPath := Cache.PathFor(A.TileId);
      Check(Cache.Has(A.TileId), 'legacy presence under binary default');
      Check(Cache.TryLoad(A.TileId, B), 'legacy migration');
      try Compare(A, B) finally B.Free end;
      Check(FileExists(BinaryPath) and not FileExists(Path) and not FileExists(Path+'.roads'), 'migration cleanup');
      Check(Cache.TryLoad(A.TileId, B), 'binary reload');
      try Compare(A, B) finally B.Free end;
      Check(Cache.TryLoadRoadSegs(A.TileId, Segs, Origin) and (Length(Segs) = 2), 'partial cache roads');
      Check(Segs[0].Surface.Asphalt = ROAD_SURFACE_CONCRETE, 'concrete profile');
      Check(Cache.TryLoadBuildingObstacles(A.TileId, Obs, Origin) and (Length(Obs) = 1), 'partial cache obstacles');
      SetLength(Tiles, 1); Tiles[0] := A.TileId; SetLength(Route, 2);
      Route[0] := A.Origin; Route[1] := TLatLon.Make(A.Origin.Lat+0.001, A.Origin.Lon+0.001);
      Snap1 := RouteSnapCachePath(Cache, Tiles, Route, A.Origin, 1);
      Check(Snap1 <> '', 'binary snap cache dependency');
      Cache.Save(A.TileId, A);
      Snap2 := RouteSnapCachePath(Cache, Tiles, Route, A.Origin, 1);
      Check(Snap1 = Snap2, 'stable binary snap cache signature');
      Cache.Delete(A.TileId); Check(not Cache.Has(A.TileId), 'delete presence');
      Check(not Cache.TryLoad(A.TileId, B), 'deleted tile loaded');
      Check(RouteSnapCachePath(Cache, Tiles, Route, A.Origin, 1) = '', 'deleted tile snap hit');
      Check(FileExists(Root + PathDelim + 'TILE_CACHE_FORMAT.md') and
        FileExists(Root + PathDelim + 'tile_cache.py'), 'support files installation');
    finally Cache.Free end;
    LibraryRoot:=Root+PathDelim+'pack';
    Cache:=TGeoTileCache.Create(LibraryRoot,A.GenHash,13,256);
    try
      BinaryPath:=Cache.PathFor(A.TileId);
      ForceDirectories(ExtractFileDir(BinaryPath));
      TTileBinary.SaveFile(BinaryPath,A);
    finally Cache.Free end;
    Cache:=TGeoTileCache.Create(Root,A.GenHash,13,256,0,LibraryRoot);
    try
      Check(Cache.Has(A.TileId),'read-only pack presence');
      Check(Cache.TryLoad(A.TileId,B),'pack model');try Compare(A,B) finally B.Free end;
      Check(Cache.ValidateCached(A.TileId,Bytes) and (Bytes>0),'pack offline readiness');
      Check(Cache.TryLoadRoadSegs(A.TileId,Segs,Origin) and (Length(Segs)=2),'pack roads');
      Check(Cache.TryLoadBuildingObstacles(A.TileId,Obs,Origin) and (Length(Obs)=1),'pack walls');
      Check(Cache.RoadFingerprint(A.TileId)<>'','pack route fingerprint');
      Check(not FileExists(Cache.PathFor(A.TileId)),'pack duplicated in user cache');
      Cache.Save(A.TileId,A);
      Check(FileExists(Cache.PathFor(A.TileId)),'save bypassed writable cache');
      Cache.Delete(A.TileId);
      Check(Cache.Has(A.TileId) and FileExists(BinaryPath),'deletion touched pack');
    finally Cache.Free end;
    Cache:=TGeoTileCache.Create(Root,A.GenHash+'-new',13,256,0,LibraryRoot);
    try Check(not Cache.Has(A.TileId),'obsolete pack generator accepted')
    finally Cache.Free end;
    SysUtils.DeleteFile(BinaryPath);
  finally A.Free end;
  WriteLn('PASS synthetic roundtrip, partial loads, corruption, empty tile, migration, text option, route cache');
end;

procedure RealTiles;
var Names, Paths: TStringList; I, Pass: Integer; A, B: TTileModel;
  Name, Source, Dest: string; Start, Finish, Frequency: Int64;
  FileStream: TFileStream;
begin
  Names := TStringList.Create; Paths := TStringList.Create;
  try
    Names.LoadFromFile('samples.txt'); QueryPerformanceFrequency(Frequency);
    for I := 0 to Names.Count-1 do
    begin
      Name := Names[I]; Paths.LoadFromFile(Name+'.path.txt'); Source := Trim(Paths.Text);
      Dest := Name+'.o3dt';
      A := TTileX3D.LoadFile(Source);
      try
        QueryPerformanceCounter(Start); TTileBinary.SaveFile(Dest, A); QueryPerformanceCounter(Finish);
        WriteLn('WRITE,',Name,',',(Finish-Start)*1000/Frequency:0:3);
        B := TTileBinary.LoadFile(Dest);
        try Compare(A, B) finally B.Free end;
        WriteLn('EXACT,',Name,',meshes=',A.MeshCount,',trees=',A.TreeCount,',roads=',A.RoadSegCount);
      finally A.Free end;
      FileStream := TFileStream.Create(Dest, fmOpenRead);
      try WriteLn('SIZE,',Name,',',FileStream.Size) finally FileStream.Free end;
      for Pass := 0 to 2 do
      begin
        QueryPerformanceCounter(Start); B := TTileX3D.LoadFile(Source); QueryPerformanceCounter(Finish);
        B.Free; WriteLn('LOAD,',Name,',x3d,',(Finish-Start)*1000/Frequency:0:3);
        QueryPerformanceCounter(Start); B := TTileBinary.LoadFile(Dest); QueryPerformanceCounter(Finish);
        B.Free; WriteLn('LOAD,',Name,',binary,',(Finish-Start)*1000/Frequency:0:3);
        QueryPerformanceCounter(Start); B := TTileBinary.LoadFile(Dest, [tblRoads, tblBuildings]); QueryPerformanceCounter(Finish);
        B.Free; WriteLn('LOAD,',Name,',roads_buildings,',(Finish-Start)*1000/Frequency:0:3);
      end;
    end;
  finally Names.Free; Paths.Free end;
end;

begin
  DefaultFormatSettings.DecimalSeparator := '.';
  UnitTests;
  if ParamStr(1) = '--real' then RealTiles;
end.

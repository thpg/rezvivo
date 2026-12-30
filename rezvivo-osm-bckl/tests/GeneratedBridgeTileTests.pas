program GeneratedBridgeTileTests;
{ Offline integration test. Pass a previously generated test tile, or
  a root with cached OSM and DEM sources and a NEW output file. The
  checks run on the serialized mesh before any streaming repair. }
{$mode objfpc}{$H+}{$codepage UTF8}
uses {$IFDEF LCL}LazUTF8,{$ENDIF}SysUtils,Classes,Math,CastleVectors,
  Osm3dGeoMath,Osm3dStudioSettings,Osm3dStreamingLauncher,Osm3dBlockGenerator,
  Osm3dCache,Osm3dCacheHTTPFetcher,Osm3dGeoTileCache,Osm3dGeoTileGrid,
  Osm3dGeoTileBlock,Osm3dHeightmap,Osm3dOsmOverpass,Osm3dTileStreamer,
  Osm3dTileX3D,Osm3dTileBinary,Osm3dGroundComposite,Osm3dGeomBridges,
  Osm3dGeomMesh,Osm3dDeckSeams,Osm3dRouteCoverage,Osm3dStudioUtils,Osm3dMapUtils;

procedure Check(B:Boolean;const Msg:string);
begin
  if not B then raise Exception.Create(Msg)
end;

procedure Verify(const FileName:string);
const
  Lanes:array[0..6] of Double=(463.2,465.9,466.8,469.65,473,474.65,475.3);
  X0=-7743.0; StepM=0.025; Last=2720;
var
  Model:TTileModel;R:TTileMeshRec;Proj:TLocalProjection;Shift,A,B,C:TVector3;
  Vert:TMeshVertexArray;Idx:TMeshIndexArray;
  Top,Bottom,Terrain,Foot,Water,Lower:array[0..Last] of Double;
  Lane,J,First,Stop,Material,VI:Integer;
  D,X,Z,U,W,H,Peak,DeckHeight:Double;

  procedure Sample;
  var I,K:Integer;
  begin
    for K:=0 to Last do begin
      Top[K]:=-1e9;Bottom[K]:=1e9;Terrain[K]:=-1e9;
      Foot[K]:=-1e9;Water[K]:=-1e9;Lower[K]:=-1e9
    end;
    for I:=0 to R.Mesh.TriangleCount-1 do begin
      VI:=Idx[3*I];Material:=R.MatIds[VI];
      if not (Material in [GROUND_MAT_TERRAIN,GROUND_MAT_WATER,
        GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_CYCLEWAY]) then Continue;
      A:=Vert[VI].Position+Shift;
      B:=Vert[Idx[3*I+1]].Position+Shift;C:=Vert[Idx[3*I+2]].Position+Shift;
      if (Min(A.Z,Min(B.Z,C.Z))>Z) or (Max(A.Z,Max(B.Z,C.Z))<Z) then Continue;
      First:=Max(0,Floor((Min(A.X,Min(B.X,C.X))-X0)/StepM));
      Stop:=Min(Last,Ceil((Max(A.X,Max(B.X,C.X))-X0)/StepM));
      if First>Stop then Continue;
      B:=B-A;C:=C-A;D:=Double(B.X)*C.Z-Double(C.X)*B.Z;if Abs(D)<1e-8 then Continue;
      for K:=First to Stop do begin
        X:=X0+K*StepM;
        U:=((X-A.X)*C.Z-(Z-A.Z)*C.X)/D;
        W:=((Z-A.Z)*B.X-(X-A.X)*B.Z)/D;
        if (U< -1e-7) or (W< -1e-7) or (U+W>1.0000001) then Continue;
        H:=A.Y+U*B.Y+W*C.Y;
        case Material of
          GROUND_MAT_TERRAIN:Terrain[K]:=Max(Terrain[K],H);
          GROUND_MAT_WATER:Water[K]:=Max(Water[K],H);
          GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE:begin
            Top[K]:=Max(Top[K],H);Bottom[K]:=Min(Bottom[K],H)
          end;
          else begin
            Foot[K]:=Max(Foot[K],H);
            if Vert[VI].OsmId=1339187963 then Lower[K]:=Max(Lower[K],H)
          end
        end
      end
    end
  end;

begin
  Model:=TTileBinary.LoadFile(FileName);
  Proj:=TLocalProjection.Create(TLatLon.Make(59.755079,60.039932),WorldScaleLatBand(59.755079));
  try
    Shift:=Proj.Project(Model.Origin);R:=Model.Meshes[0];
    Vert:=R.Mesh.Vertices;Idx:=R.Mesh.Indices;Peak:=0;DeckHeight:=0;
    for Lane:=0 to High(Lanes) do begin
      Z:=Lanes[Lane];Sample;
      for J:=0 to Last do begin
        X:=X0+J*StepM;
        Check(Top[J]>0,'missing asphalt at '+FloatToStr(X));
        Check(Top[J]-Bottom[J]<0.002,'second layer of asphalt');
        if (X> -7737.65) and (X< -7681.1) then begin
          Check(Terrain[J]<Top[J]-0.002,'bank protrudes through the deck');
          Check(Foot[J]<Top[J]-0.01,'walkway occupies the lane')
        end;
        if J>0 then Peak:=Max(Peak,Abs(Top[J]-Top[J-1]))
      end;
      if Lane=3 then begin
        J:=Round((-7710-X0)/StepM);DeckHeight:=Top[J];
        Check((Water[J]>0) and (Water[J]<DeckHeight-2),'river under the deck');
        J:=Round((-7690.7-X0)/StepM);
        Check((Lower[J]>0) and (Lower[J]<Top[J]-1.7),'lower walkway missing or lifted')
      end
    end;
    Check(Peak<0.01,'vertical step at a support');
    Z:=477.4;Sample;
    Check(Abs(Foot[Round((-7710-X0)/StepM)]-DeckHeight-0.14)<0.002,'sidewalk height');
    Check(Model.BridgeSurfacesBaked,'missing bridge marker');
    Check(MatchDeckApproaches(Model)=0,'second correction on load');
    Writeln('PASS GeneratedBridgeTileTests lane samples=',Length(Lanes)*(Last+1),
      ' max step (mm)=',Peak*1000:0:3)
  finally Proj.Free;Model.Free end
end;

{ Use the game grid and GPX/FIT reader for both desktop and mobile
  exports. An owner pack serializes a one-tile block at a time. }
procedure SetupPackGrid(const S:TStudioSettings);
begin
  Check(S.LOD.GeoBlockSize=1,'Set REZVIVO_OSM_BLOCK_SIZE=1 for single-tile packs');
  GEO_TILE_EDGE_PX:=S.LOD.GeoTileEdgePx;
  Check((GEO_TILE_EDGE_PX=32) or (GEO_TILE_EDGE_PX=64) or
    (GEO_TILE_EDGE_PX=128) or (GEO_TILE_EDGE_PX=256),'Unsupported grid');
end;

procedure Coverage(const FileName:string;MarginM:Integer);
var S:TStudioSettings;Grid:TGeoTileGrid;Route:TRouteLatLonArray;
    Ids:TGeoTileIdArray;Id:TGeoTileId;
begin
  Check((MarginM>=0) and (MarginM<=5000),'Invalid coverage margin in metres');
  S:=TStudioSettings.Defaults;SetupPackGrid(S);
  Route:=TFitAdapter.LoadAsLatLonArray(FileName);
  Check(Length(Route)>=2,'Route not loaded');
  Grid:=TGeoTileGrid.Create(S.HeightmapZoom,GEO_TILE_EDGE_PX,Route[0].Lat);
  try
    Ids:=RouteCoverageTiles(Grid,Route,MarginM);
    Writeln('Coverage PX',GEO_TILE_EDGE_PX,' z',S.HeightmapZoom,' points=',
      Length(Route),' margin=',MarginM,' tiles=',Length(Ids));
    for Id in Ids do Writeln('Tile ',Id.TX,' ',Id.TY)
  finally Grid.Free end
end;

procedure Generate(const CacheRoot,Dest:string;X:Integer=5465;Y:Integer=2389;
  Pack:Boolean=False);
var S:TStudioSettings;H:string;Cache:TGeoTileCache;
  Http,OH,TH:THTTPFetcherWithCache;Provider:TFileSystemCache;
  Generator:TOsm3dBlockGenerator;Ter:TTerrariumFetcher;Over:TOverpassClient;
  Id:TGeoTileId; Box:TLatLonBox;B:TBlockId;Res:TBlockGenResult;
  I:Integer; M:TTileModel;Saved:Boolean;Start:QWord;
  SizeBytes,GridWidth:Int64;OutputRoot,FilePath:string;
begin

  Check(GetEnvironmentVariable('REZVIVO_OFFLINE')='1','Offline only');
  Check(not FileExists(Dest),'Output already exists');
  S:=TStudioSettings.Defaults;S.CacheRoot:=CacheRoot;
  if Pack then SetupPackGrid(S) else GEO_TILE_EDGE_PX:=256;
  H:=ComputeGenHash(S,GEO_TILE_EDGE_M);
  OutputRoot:=CacheRoot;
  if Pack then begin
    Check((Dest<>'') and not SameFileName(ExpandFileName(CacheRoot),ExpandFileName(Dest)),
      'Use a separate output directory');
    GridWidth:=(Int64(SLIPPY_TILE_PIXELS) shl S.HeightmapZoom) div GEO_TILE_EDGE_PX;
    Check((X>=0) and (Y>=0) and (X<GridWidth) and (Y<GridWidth),
      'Invalid tile coordinates');
    OutputRoot:=Dest;
  end;
  Cache:=TGeoTileCache.Create(OutputRoot,H,S.HeightmapZoom,GEO_TILE_EDGE_PX);
  Provider:=TFileSystemCache.Create(CacheRoot);
  Http:=THTTPFetcherWithCache.Create(Provider);TH:=THTTPFetcherWithCache.Create(Provider);
  OH:=THTTPFetcherWithCache.Create(Provider);
  Ter:=TTerrariumFetcher.Create(TH,S.TerrariumUrlTemplate,32);
  Over:=TOverpassClient.Create(OH,S.OverpassEndpoints,64);
  Over.TileZoom:=S.OverpassTileZoom;
  Generator:=TOsm3dBlockGenerator.Create(Http,Ter,Over,S,H,GEO_TILE_EDGE_M,1);
  Generator.Recipes:=Cache.Recipes;
  try
    Id:=TGeoTileId.Make(0,True,X,Y);
    if Pack then begin
      FilePath:=Cache.PathFor(Id);
      Check(SameText(ExtractFileExt(FilePath),'.o3dt'),'Binary tile format required');
      Check(not FileExists(FilePath) and not FileExists(ChangeFileExt(FilePath,'.x3d')),
        'Output tile exists, use a fresh directory');
    end;
    B:=BlockOf(Id,1); Box:=BlockHaloBox(B,Cache.Grid,220,1);
    Start:=GetTickCount64;Writeln('Start ',Id.ToString,' PX',GEO_TILE_EDGE_PX,' z',S.HeightmapZoom,' ',H);Flush(Output);
    Res:=Generator.GenerateBlock(B,Box,Box.Center,nil);
    try
      if not Res.Success then raise Exception.Create('Generation failed '+Res.Error);
      Saved:=False;
      for M in Res.Tiles do if M.TileId.Equals(Id) then begin
        Writeln('Tile ',M.TileId.ToString,' roads=',M.RoadSegCount,' generation ms=',GetTickCount64-Start);
        if Pack then begin
          { Stamp the active tile recipe before serializing. A raw export
            has no guarantee its internal revision matches the on-disk key. }
          Cache.Save(Id,M);
          Check(Cache.ValidateCached(Id,SizeBytes) and (SizeBytes>0),'Output validation failed');
          Writeln('Wrote ',FilePath,' hash=',M.GenHash)
        end else TTileBinary.SaveFile(Dest,M);
        Saved:=True
      end;
      if not Saved then raise Exception.Create('Missing tile');
    finally
      for I:=0 to High(Res.Tiles) do Res.Tiles[I].Free;
      for I:=0 to High(Res.Previews) do Res.Previews[I].Free
    end
  finally Generator.Free;Over.Free;Ter.Free;OH.Free;TH.Free;Http.Free;Provider.Free;Cache.Free end
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);SetMultiByteFileSystemCodePage(CP_UTF8);
  case ParamCount of
    1:Verify(ParamStr(1));
    2:begin Generate(ParamStr(1),ParamStr(2));Verify(ParamStr(2)) end;
    3:begin
        Check(ParamStr(1)='--coverage','Expected --coverage route.gpx margin-m');
        Coverage(ParamStr(2),StrToInt(ParamStr(3)))
      end;
    5:begin
        Check((ParamStr(1)='--generate') or (ParamStr(1)='--pack'),'Expected --generate or --pack');
        Generate(ParamStr(2),ParamStr(5),StrToInt(ParamStr(3)),StrToInt(ParamStr(4)),ParamStr(1)='--pack')
      end;
    else raise Exception.Create('Usage: GeneratedBridgeTileTests [cache-root] tile.o3dt | --generate cache-root x y new.o3dt | --pack cache-root x y new-directory | --coverage route.gpx margin-m')
  end
end.

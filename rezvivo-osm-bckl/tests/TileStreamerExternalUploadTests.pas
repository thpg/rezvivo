program TileStreamerExternalUploadTests;
{$mode objfpc}{$H+}
{ CPU only, actual disk cache and streamer IO workers. The argument is a
  disposable output/cache directory. Only one synthetic triangle is stored. }
uses SysUtils,Classes,CastleVectors,Osm3dGeoMath,Osm3dGeoTileGrid,
 Osm3dGeoTileCache,Osm3dGeomMesh,Osm3dSceneMaterials,Osm3dTileX3D,Osm3dTileStreamer,Osm3dMemBudget;
type TFixture=class
 Cache:TGeoTileCache;Streamer:TTileStreamer;Tile:TGeoTileId;Camera:TLatLon;
 constructor Create(const Root:string;Ordinary:Boolean);
 destructor Destroy;override;
 function Reject(const Id:TGeoTileId):Boolean;
 procedure Tick(ExternalRequest,WithinUpload:Boolean);
 function WaitReady(ExternalRequest,WithinUpload:Boolean):Boolean;
end;
var Checks,Failures:Integer;OutputRoot:string;
procedure Check(Value:Boolean;const MessageText:string);
begin Inc(Checks);if not Value then begin Inc(Failures);WriteLn('FAIL: ',MessageText)end end;
constructor TFixture.Create(const Root:string;Ordinary:Boolean);
var Model:TTileModel;Mesh:TMesh;
begin
 inherited Create;
 Cache:=TGeoTileCache.Create(Root,'synthetic-external-upload',13,256,55.7);
 Tile:=TGeoTileId.Make(0,True,4947,2560);Camera:=Cache.Grid.TileCenter(Tile);
 Model:=TTileModel.Create;Mesh:=TMesh.Create('fixture-triangle');
 try
  Model.Origin:=Camera;Model.Box:=Cache.Grid.TileBox(Tile);
  Mesh.AddVertex(Vector3(0,12,0));Mesh.AddVertex(Vector3(1,12,0));Mesh.AddVertex(Vector3(0,12,1));
  Mesh.AddTriangle(0,1,2);Model.AddMesh('fixture-triangle',smkTerrain,Mesh);Mesh:=nil;
  Cache.Save(Tile,Model);
 finally Mesh.Free;Model.Free end;
 Streamer:=TTileStreamer.Create(Cache,Camera,1,220,1,1);
 Streamer.UploadRadius:=100;Streamer.NearRadius:=100;Streamer.ForwardRadius:=100;
 Streamer.UnloadRadius:=1e9;Streamer.SceneUnloadRadius:=1e9;Streamer.EvictLagFrames:=100000;
 if not Ordinary then Streamer.WantFilter:=@Reject;
end;
destructor TFixture.Destroy;
begin Streamer.Free;Cache.Free;inherited end;
function TFixture.Reject(const Id:TGeoTileId):Boolean;
begin Result:=False end;
procedure TFixture.Tick(ExternalRequest,WithinUpload:Boolean);
begin
 Streamer.Pump(Camera,1/60);
 { The production local-rider/future-camera consumers request AFTER Pump. }
 if ExternalRequest then Streamer.WantTile(Tile,0,WithinUpload);
end;
function TFixture.WaitReady(ExternalRequest,WithinUpload:Boolean):Boolean;
var Started:QWord;
begin
 Started:=GetTickCount64;
 repeat Tick(ExternalRequest,WithinUpload);if Streamer.TileReadyToShow(Tile)then Exit(True);Sleep(1)
 until GetTickCount64-Started>=5000;
 Result:=False;
end;
procedure CheckDetailLifetime;
var F:TFixture;FarId,Id:TGeoTileId;Model:TTileModel;I:Integer;Pins:TGeoTileIdArray;
const MiB=Int64(1024)*1024;
begin
 Check(not TrimSceneCache(100,300,1000,1000),'cache allowed with headroom');
 Check(TrimSceneCache(850,850,1000,1000),'resident memory headroom');
 Check(TrimSceneCache(200,1300,1000,1000),'do not rely solely on resident working set');
 Check(TrimSceneCache(100*MiB,200*MiB,800*MiB,9000*MiB),'external memory pressure');
 Check(not TrimSceneCache(0,0,0,9000*MiB),'missing system counters are not pressure');
 F:=TFixture.Create(OutputRoot+'detail',False);
 try
  F.Streamer.EvictLagFrames:=4;
  Check(F.WaitReady(True,True),'cache test mounted source');
  if not F.Streamer.NextUpload(Id,Model) then begin Check(False,'cache source available');Exit end;
  F.Streamer.MarkUploaded(Id);
  FarId:=F.Tile;Inc(FarId.TX,3);
  for I:=1 to 7 do F.Tick(False,False);
  Check(not F.Streamer.ColdScene(F.Tile),'protect camera even outside route filter');
  F.Tick(True,True);
  F.Camera:=F.Cache.Grid.TileCenter(FarId);
  F.Tick(False,False);
  Check(not F.Streamer.ColdScene(F.Tile),'turning does not evict immediately');
  for I:=1 to 6 do F.Tick(False,False);
  Check(F.Streamer.ColdScene(F.Tile),'outside detailed window');
  SetLength(Pins,1);Pins[0]:=F.Tile;F.Streamer.SetPinnedTiles(Pins);
  Check(not F.Streamer.ColdScene(F.Tile),'camera prediction pins win over distance');
  F.Streamer.SetPinnedTiles([]);
  F.Streamer.ForwardRadius:=F.Cache.Grid.EdgeMetersAt(F.Camera.Lat)*3.0-50;
  Check(not F.Streamer.ColdScene(F.Tile),'hysteresis outside prefetch boundary');
  F.Streamer.ForwardRadius:=F.Cache.Grid.EdgeMetersAt(F.Camera.Lat)*3.0-345;
  Check(F.Streamer.ColdScene(F.Tile),'retire obsolete detail before another large city tile arrives');
  F.Streamer.ForwardRadius:=100;
  Check(F.Streamer.ColdScene(F.Tile),'unpinned outside hysteresis');
  F.Streamer.NotifySceneEvicted(F.Tile);
  F.Camera:=F.Cache.Grid.TileCenter(F.Tile);
  Check(F.WaitReady(True,True),'previously evicted detail returns from cache');
  Check(F.Streamer.NextUpload(Id,Model),'return produces new upload');
  F.Streamer.MarkUploaded(F.Tile);
 finally F.Free end;
end;

procedure ExternalUpload;
var F:TFixture;Id:TGeoTileId;M,Other:TTileModel;Got:Boolean;I:Integer;
begin
 F:=TFixture.Create(OutputRoot+'external',False);
 try
  Check(F.WaitReady(True,True),'external IO result becomes ready');
  for I:=1 to 10 do F.Streamer.WantTile(F.Tile,I,True);
  Got:=F.Streamer.NextUpload(Id,M);Check(Got,'after-Pump external request enters upload queue');
  if Got then begin
   Check(Id.Equals(F.Tile),'external upload identity');
   Check((M<>nil)and(M.MeshCount=1),'external upload contains synthetic mesh');
   Check(M.Meshes[0].Mesh.VertexCount=3,'external upload retains triangle');
   Check(not F.Streamer.NextUpload(Id,Other),'repeated WantTile queues only once');
   F.Streamer.WantTile(F.Tile,0,True);
   Check(not F.Streamer.NextUpload(Id,Other),'WantTile while borrowed does not duplicate upload');
   F.Streamer.MarkUploaded(F.Tile);F.Streamer.MarkUploaded(F.Tile);
   F.Tick(True,True);
   Check(not F.Streamer.TileReadyToShow(F.Tile),'MarkUploaded consumes ready model');
   Check(not F.Streamer.NextUpload(Id,Other),'uploaded tile is not queued again');
  end;
 finally F.Free end;
end;
procedure UpgradeAndRelease;
var F:TFixture;Id:TGeoTileId;M,Other:TTileModel;Got:Boolean;I:Integer;
begin
 F:=TFixture.Create(OutputRoot+'upgrade-release',False);M:=nil;
 try
  Check(F.WaitReady(True,False),'outside-upload request can load model');
  for I:=1 to 5 do F.Tick(True,False);
  Check(not F.Streamer.NextUpload(Id,Other),'WithinUpload=False never queues upload');
  F.Streamer.WantTile(F.Tile,0,True);F.Streamer.WantTile(F.Tile,1,False);
  Got:=F.Streamer.NextUpload(Id,M);Check(Got,'ready model upgraded after Pump uploads immediately');
  if Got then begin
   F.Streamer.WantTile(F.Tile,0,True);
   Check(not F.Streamer.NextUpload(Id,Other),'upgrade cannot duplicate borrowed model');
   F.Streamer.ReleaseUploadOwnership(F.Tile);
   Check(not F.Streamer.TileReadyToShow(F.Tile),'ownership release removes the borrowed model');
   F.Streamer.Clear;FreeAndNil(F.Streamer);
   Check((M.MeshCount=1)and(M.Meshes[0].Mesh.TriangleCount=1),'released model survives Clear and streamer destruction');
   M.Free;M:=nil;
  end;
 finally F.Free end;
end;
procedure FailedAdoption;
var F:TFixture;Id:TGeoTileId;M,Other:TTileModel;I:Integer;
begin
 F:=TFixture.Create(OutputRoot+'retry-assembly',False);M:=nil;
 try
  F.Streamer.TileFailCooldownFrames:=10;
  if not F.WaitReady(True,True) then begin Check(False,'initial model becomes ready');Exit end;
  if not F.Streamer.NextUpload(Id,M) then begin Check(False,'initial model can be borrowed');Exit end;
  F.Streamer.ReleaseUploadOwnership(Id);
  for I:=1 to 5 do F.Tick(True,True);
  Check(not F.Streamer.NextUpload(Id,Other),'in-flight model cannot be duplicated');
  F.Streamer.RetryUpload(Id,M);
  FreeAndNil(M);
  Check(not F.Streamer.NextUpload(Id,Other),'failed adoption honors the retry delay');
  if not F.WaitReady(True,True) then begin Check(False,'failed adoption reloads a wanted tile');Exit end;
  if not F.Streamer.NextUpload(Id,Other) then begin Check(False,'retried model can be borrowed');Exit end;
  F.Streamer.ReleaseUploadOwnership(Id);
  F.Streamer.MarkUploaded(Id);
  Other.Free;
  for I:=1 to 5 do F.Tick(True,True);
  Check(not F.Streamer.NextUpload(Id,Other),'successfully adopted model stays uploaded');
 finally M.Free;F.Free end;
end;
procedure OrdinaryKeyhole;
var F:TFixture;Id:TGeoTileId;M,Other:TTileModel;Got:Boolean;
begin
 F:=TFixture.Create(OutputRoot+'ordinary',True);
 try
  Check(F.WaitReady(False,False),'ordinary camera keyhole still loads model');
  Got:=F.Streamer.NextUpload(Id,M);Check(Got,'ordinary Pump still promotes upload');
  if Got then begin
   Check(Id.Equals(F.Tile),'ordinary upload identity');
   Check(not F.Streamer.NextUpload(Id,Other),'ordinary upload unique');
   F.Streamer.MarkUploaded(F.Tile);F.Tick(False,False);
   Check(not F.Streamer.NextUpload(Id,Other),'ordinary uploaded model stays consumed');
  end;
 finally F.Free end;
end;
begin
 if ParamCount<>1 then begin WriteLn('TileStreamerExternalUploadTests <disposable-output-directory>');Halt(2)end;
 OutputRoot:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));ForceDirectories(OutputRoot);
 CheckDetailLifetime;ExternalUpload;UpgradeAndRelease;FailedAdoption;OrdinaryKeyhole;
 WriteLn('TileStreamerExternalUploadTests: ',Checks,' checks, ',Failures,' failures');
 if Failures<>0 then Halt(1);
end.

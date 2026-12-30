program TileStreamerCameraUploadTests;
{$mode objfpc}{$H+}
{ CPU only. Args: disposable output directory. BASELINE_STREAMER omits the
  new query but records the same actual Pump/NextUpload sets for old/new comparison. }
uses SysUtils,Classes,Math,fpjson,CastleVectors,Osm3dGeoMath,Osm3dGeoTileGrid,
 Osm3dGeoTileCache,Osm3dGeomMesh,Osm3dSceneMaterials,Osm3dTileX3D,Osm3dTileStreamer;
type TFixture=class
 Cache:TGeoTileCache;Streamer:TTileStreamer;Camera:TLatLon;FilterMode:Integer;
 constructor Create(const Root:string;Lat,FracX,FracY:Double;Recorded:Boolean);
 destructor Destroy;override;
 function Accept(const Id:TGeoTileId):Boolean;
end;
var Checks,Failures:Integer;OutputRoot:string;Report:TJSONObject;Rows:TJSONArray;
procedure Check(Value:Boolean;const S:string);
begin Inc(Checks);if not Value then begin Inc(Failures);WriteLn('FAIL: ',S)end end;
function NewSet:TStringList;
begin Result:=TStringList.Create;Result.Sorted:=True;Result.Duplicates:=dupIgnore end;
procedure IdSet(const Ids:TGeoTileIdArray;Dest:TStringList);
var Id:TGeoTileId;
begin Dest.Clear;for Id in Ids do Dest.Add(Id.ToString)end;
function AsJson(S:TStringList):TJSONArray;
var I:Integer;
begin Result:=TJSONArray.Create;for I:=0 to S.Count-1 do Result.Add(S[I])end;
constructor TFixture.Create(const Root:string;Lat,FracX,FracY:Double;Recorded:Boolean);
var C,Id:TGeoTileId;X,Y:Integer;PX,PY:Double;M:TTileModel;Mesh:TMesh;
begin
 inherited Create;Cache:=TGeoTileCache.Create(Root,'synthetic-camera-keyhole',13,256,Lat);
 Camera:=TLatLon.Make(Lat,37.41932689);C:=Cache.Grid.TileAt(Camera);
 if Recorded then Camera:=TLatLon.Make(55.76677071,37.41932689)
 else begin
  PX:=(C.TX+FracX)*Cache.Grid.EdgePx;PY:=(C.TY+FracY)*Cache.Grid.EdgePx;
  Camera:=TLatLon.Make((2*ArcTan(Exp(Pi*(1-2*PY/Cache.Grid.WorldPx)))-Pi/2)*180/Pi,
    PX/Cache.Grid.WorldPx*360-180);
 end;
 C:=Cache.Grid.TileAt(Camera);
 { Cover the bounded test rings independently of CameraUploadTiles. No generated
   request determines which fixtures exist: every case gets the full 9x9 cache. }
 for Y:=-4 to 4 do for X:=-4 to 4 do begin
  Id:=TGeoTileId.Make(0,True,Cardinal(Integer(C.TX)+X),Cardinal(Integer(C.TY)+Y));
  M:=TTileModel.Create;Mesh:=TMesh.Create('camera-keyhole-triangle');
  try
   M.Origin:=Cache.Grid.TileCenter(Id);M.Box:=Cache.Grid.TileBox(Id);
   Mesh.AddVertex(Vector3(0,12,0));Mesh.AddVertex(Vector3(1,12,0));Mesh.AddVertex(Vector3(0,12,1));
   Mesh.AddTriangle(0,1,2);M.AddMesh('camera-keyhole-triangle',smkTerrain,Mesh);Mesh:=nil;
   Cache.Save(Id,M);
  finally Mesh.Free;M.Free end;
 end;
 Streamer:=TTileStreamer.Create(Cache,Camera,1,220,2,1);
 Streamer.UnloadRadius:=1e9;Streamer.SceneUnloadRadius:=1e9;Streamer.EvictLagFrames:=100000;
 Streamer.WantFilter:=@Accept;
end;
destructor TFixture.Destroy;
begin Streamer.Free;Cache.Free;inherited end;
function TFixture.Accept(const Id:TGeoTileId):Boolean;
begin case FilterMode of 1:Result:=(Id.TX and 1)=0;2:Result:=False;else Result:=True end end;
procedure RunCase(const Name:string;Lat,FracX,FracY,UploadEdges,NearEdges,ForwardEdges,ClampEdges:Double;
 Scan,FilterMode,ExpectedCount:Integer;Recorded:Boolean=False;Reserve:Boolean=False);
var F:TFixture;Row:TJSONObject;Actual,Expected,Again:TStringList;Id:TGeoTileId;M:TTileModel;
 Edge:Double;Started,QuietAt:QWord;FrameBefore:Int64;I:Integer;AnyUpload:Boolean;
begin
 WriteLn('CASE ',Name);Row:=TJSONObject.Create(['case',Name]);Rows.Add(Row);
 F:=TFixture.Create(OutputRoot+Name,Lat,FracX,FracY,Recorded);
 Actual:=NewSet;Expected:=NewSet;Again:=NewSet;
 try
  Edge:=F.Cache.Grid.EdgeMetersAt(F.Camera.Lat);
  if not Recorded then begin
   F.Streamer.UploadRadius:=UploadEdges*Edge;F.Streamer.NearRadius:=NearEdges*Edge;
   F.Streamer.ForwardRadius:=ForwardEdges*Edge;
  end;
  F.FilterMode:=FilterMode;F.Streamer.MaxScanTiles:=Scan;
  Row.Add('camera_lat',F.Camera.Lat);Row.Add('camera_lon',F.Camera.Lon);Row.Add('edge_m',Edge);
  Row.Add('upload_m',F.Streamer.UploadRadius);Row.Add('near_m',F.Streamer.NearRadius);
  Row.Add('forward_m',F.Streamer.ForwardRadius);Row.Add('max_scan',Scan);
  {$ifndef BASELINE_STREAMER}
  if Reserve then begin
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Actual);
   F.Streamer.ReserveForNextTile(True,2000);
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Expected);
   for I:=0 to Expected.Count-1 do
    Check(Actual.IndexOf(Expected[I])>=0,Name+' no additional requests under pressure');
   F.Streamer.ReserveForNextTile(False,16999);
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Again);
   Check(Expected.Text=Again.Text,Name+' headroom survives a short pressure dip');
   F.Streamer.ReserveForNextTile(False,17000);
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Again);
   Check(Actual.Text=Again.Text,Name+' normal prefetch resumes after recovery');
   F.Streamer.ReserveForNextTile(True,17500);
   Actual.Clear;
  end;
  FrameBefore:=F.Streamer.Frame;
  for I:=1 to 3 do begin IdSet(F.Streamer.CameraUploadTiles(F.Camera),Again)end;
  Check(F.Streamer.Frame=FrameBefore,Name+' query does not advance Pump frame');
  Check(F.Streamer.PendingVisibleTiles=0,Name+' query schedules no model work');
  Check(not F.Streamer.NextUpload(Id,M),Name+' query creates no upload');
  {$endif}
  Started:=GetTickCount64;QuietAt:=Started;
  repeat
   if ClampEdges>0 then F.Streamer.ClampLoadRadius(ClampEdges*Edge);
   F.Streamer.Pump(F.Camera,1/60);
   {$ifndef BASELINE_STREAMER}
   { Pump eases a memory clamp. Query its resulting current state, not the
     pre-Pump clamp, and verify repeated pure queries preserve that state. }
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Expected);
   IdSet(F.Streamer.CameraUploadTiles(F.Camera),Again);
   Check(Expected.Text=Again.Text,Name+' stable read-only query');
   {$endif}
   AnyUpload:=False;
   while F.Streamer.NextUpload(Id,M)do begin
    AnyUpload:=True;
    Check(Actual.IndexOf(Id.ToString)<0,Name+' normal upload is unique');
    Check((M<>nil)and(M.MeshCount=1)and(M.Meshes[0].Mesh.TriangleCount=1),Name+' actual IO yields fixture mesh');
    Actual.Add(Id.ToString);F.Streamer.MarkUploaded(Id);
   end;
   if AnyUpload or(F.Streamer.PendingVisibleTiles<>0)then QuietAt:=GetTickCount64;
   Sleep(1);
  until((F.Streamer.PendingVisibleTiles=0)and(GetTickCount64-QuietAt>=35))or(GetTickCount64-Started>5000);
  Check(F.Streamer.PendingVisibleTiles=0,Name+' bounded ordinary upload completion');
  {$ifndef BASELINE_STREAMER}
  Check(Actual.Text=Expected.Text,Name+' CameraUploadTiles exactly equals actual Pump/NextUpload set');
  Row.Add('query_ids',AsJson(Expected));
  {$endif}
  if ExpectedCount>=0 then Check(Actual.Count=ExpectedCount,Name+' independent expected normal count');
  if (Pos('large_tile_',Name)=1)and(ExpectedCount=1)then
   Check(Actual.IndexOf(F.Cache.Grid.TileAt(F.Camera).ToString)>=0,Name+' exact tile containing the camera');
  if Recorded then begin
   Check(Actual.IndexOf('Z0N/4947/2559')>=0,Name+' recorded north tile');
   Check(Actual.IndexOf('Z0N/4946/2560')>=0,Name+' recorded west tile');
   Check(Actual.IndexOf('Z0N/4947/2560')>=0,Name+' recorded containing tile');
   Check(Actual.IndexOf('Z0N/4948/2560')>=0,Name+' recorded east tile');
   Check(Actual.IndexOf('Z0N/4946/2559')<0,Name+' unnecessary corner is excluded');
   Check(Actual.IndexOf('Z0N/4948/2561')<0,Name+' unnecessary far corner is excluded');
  end;
  Row.Add('pump_upload_ids',AsJson(Actual));Row.Add('uploads',Actual.Count);
  Row.Add('elapsed_ms',Int64(GetTickCount64-Started));
 finally Again.Free;Expected.Free;Actual.Free;F.Free end;
end;
var N:Integer;Text:TStringList;
begin
 if ParamCount<>1 then begin WriteLn('TileStreamerCameraUploadTests <disposable-output-directory>');Halt(2)end;
 OutputRoot:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));ForceDirectories(OutputRoot);
 Report:=TJSONObject.Create;Rows:=TJSONArray.Create;Report.Add('cases',Rows);
 try
  {$ifndef BASELINE_STREAMER}
  { At the centre, the four neighbours are a full grid step away. At
    a corner all four cells are needed. Do not shrink the near disc
    or postpone large configured prefetch windows by more than 10%. }
  RunCase('reserve_reference',55.76,0.5,0.5,3.0,0.91,1.09,0,20000,0,5);
  RunCase('reserve_centre',55.76,0.5,0.5,3.0,0.91,1.09,0,20000,0,1,False,True);
  RunCase('reserve_corner',55.76,0.99,0.01,3.0,0.91,1.09,0,20000,0,4,False,True);
  RunCase('reserve_near',55.76,0.5,0.5,3.0,1.02,1.09,0,20000,0,5,False,True);
  RunCase('reserve_wide',55.76,0.5,0.5,3.0,0.91,1.16,0,20000,0,5,False,True);
  {$endif}
  RunCase('equator_center',0,0.5,0.5,0.8,2.2,1.4,0,20000,0,1);
  RunCase('midlatitude_edge',55.77,0.96,0.04,1.3,2.4,2.0,0,20000,0,-1);
  { A 256 px fixture at this latitude has an edge around 2.47 km.
    The start is inside a tile whose centre is 0.95 km away. }
  RunCase('large_tile_start',59.7,0.775,0.767,0.243,0.263,0.365,0,20000,0,1);
  RunCase('large_tile_far_corner',59.7,0.999,0.001,0.243,0.263,0.365,0,20000,0,1);
  RunCase('large_tile_small_upload',59.7,0.992,0.10,0.1,2.0,2.5,0,20000,0,1);
  RunCase('large_tile_memory_clamp',59.7,0.98,0.05,1.1,1.4,1.4,0.10,20000,0,1);
  RunCase('large_tile_route_excludes_camera',59.7,0.775,0.767,0.243,0.263,0.365,0,20000,2,0);
  RunCase('large_tile_upload_disabled',59.7,0.775,0.767,0,0.263,0.365,0,20000,0,0);
  RunCase('highlatitude_scanclamp',80,0.12,0.91,2.8,3.0,2.0,0,25,0,-1);
  RunCase('southlatitude',-55,0.35,0.64,1.4,2.0,2.2,0,20000,0,-1);
  RunCase('upload_larger_than_wanted',55,0.5,0.5,3.2,0.7,0.8,0,20000,0,1);
  RunCase('forward_larger_than_near',55,0.5,0.5,2.8,0.6,1.6,0,20000,0,9);
  RunCase('memory_clamp',55,0.12,0.91,2.8,3.0,2.0,0.65,20000,0,-1);
  RunCase('even_x_filter',55,0.5,0.5,3.2,3.0,3.0,0,9,1,-1);
  RunCase('empty_route_filter',55,0.5,0.5,3.2,3.0,3.0,0,9,2,0);
  for N:=0 to 2 do RunCase('tiny_scan_'+IntToStr(N),80,0.5,0.5,3.2,3.0,3.0,0,N,0,N);
  RunCase('tiny_scan_8',80,0.5,0.5,3.2,3.0,3.0,0,8,0,8);
  RunCase('tiny_scan_9',80,0.5,0.5,3.2,3.0,3.0,0,9,0,9);
  RunCase('tiny_scan_10',80,0.5,0.5,3.2,3.0,3.0,0,10,0,9);
  RunCase('scan_square_25',80,0.5,0.5,3.2,3.0,3.0,0,25,0,25);
  RunCase('krylatskoe_recorded_stationary',55.76677071,0,0,0,0,0,0,20000,0,4,True);
 finally
  Report.Add('checks',Checks);Report.Add('failures',Failures);Report.Add('passed',Failures=0);
  {$ifdef BASELINE_STREAMER}Report.Add('variant','old-normal-pump');{$else}Report.Add('variant','current-query-and-pump');{$endif}
  Report.Add('scope','CPU actual disk cache/IO workers and normal Pump/NextUpload, numeric synthetic geometry only. Recorded GPX start coordinates and actual default streamer radii; no full map, GL, network, user cache or generated OSM.');
  Text:=TStringList.Create;try Text.Text:=Report.FormatJSON;Text.SaveToFile(OutputRoot+'report.json')finally Text.Free end;Report.Free;
 end;
 WriteLn('TileStreamerCameraUploadTests: ',Checks,' checks, ',Failures,' failures');
 if Failures<>0 then Halt(1);
end.

program GeneratedTileCacheTests;
{$mode objfpc}{$H+}
{ CPU regression. A live mount is allowed to weld positions and repair
  triangles. None of those changes belongs to the generator result. }
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Classes, CastleVectors, Osm3dGeoMath, Osm3dGeoTileGrid,
  Osm3dGeoTileBlock, Osm3dGeoTileCache, Osm3dGeomMesh, Osm3dSceneMaterials,
  Osm3dTileX3D, Osm3dTileStreamer;

type
  TMount = (mBorrow, mRelease, mRetry, mClear, mDistant, mPrefetch);
  TFixture = class
    Id: TGeoTileId;
    Center: TLatLon;
    Box: TLatLonBox;
    Builds: LongInt;
    function Source: TTileModel;
    function Generate(const Block: TBlockId; const Halo: TLatLonBox;
      const Origin: TLatLon; Cancel: PBoolean): TBlockGenResult;
    function Reject(const Tile: TGeoTileId): Boolean;
  end;

var
  Checks: Integer;

procedure Check(OK: Boolean; const Operation: string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Operation);
end;

function TFixture.Source: TTileModel;
var V: TMesh; Mats, Border: TTileMatIdArray; Seg: TTileRoadSeg;
begin
  Result := TTileModel.Create;
  Result.TileId := Id;
  Result.Origin := Center;
  Result.Box := Box;
  Result.BridgeSurfacesBaked := True;
  V := TMesh.Create('path');
  V.AddVertex(Vector3(0,12,0)); V.AddVertex(Vector3(0,12,1));
  V.AddVertex(Vector3(1,12,0)); V.AddVertex(Vector3(1,12,1));
  V.AddTriangle(0,1,2); V.AddTriangle(2,1,3);
  SetLength(Mats,4);
  Mats[0] := 1;
  Result.AddCompositeMesh('paved',smkSurface,V,Mats);
  SetLength(Border,1);
  Border[0] := 0;
  Result.SetBorderIdx(0,Border);
  Seg := Default(TTileRoadSeg);
  Seg.X1 := 1;
  Seg.WayId := 52;
  Seg.Width := 2.2;
  Result.AddRoadSeg(Seg);
end;

function TFixture.Generate(const Block: TBlockId; const Halo: TLatLonBox;
  const Origin: TLatLon; Cancel: PBoolean): TBlockGenResult;
begin
  InterlockedIncrement(Builds);
  Result := Default(TBlockGenResult);
  SetLength(Result.Tiles,1);
  Result.Tiles[0] := Source;
  Result.Success := True;
end;

function TFixture.Reject(const Tile: TGeoTileId): Boolean;
begin
  Result := False;
end;

procedure MountChanges(M: TTileModel);
var R: TTileMeshRec; Indices: TMeshIndexArray; Seg: TTileRoadSeg;
begin
  R := M.Meshes[0];
  R.Mesh.SetVertexPosition(0,Vector3(0.25,12.01,0));
  Indices := R.Mesh.Indices;
  Indices[2] := 3;
  Indices[3] := 0;
  Indices[4] := 3;
  Indices[5] := 2;
  R.MatIds[0] := 7;
  R.BorderIdx[0] := 1;
  Seg := M.RoadSegs[0];
  Seg.Width := 4;
  M.SetRoadSeg(0,Seg);
end;

procedure CheckSource(M: TTileModel);
var R: TTileMeshRec;
begin
  Check(M.BridgeSurfacesBaked and (M.MeshCount=1),'persistent flags');
  R := M.Meshes[0];
  Check(R.Mesh.VertexAt[0].Position.X=0,'cached border must precede weld');
  Check(R.Mesh.IndexAt[2]=2,'cached triangles must precede contact repair');
  Check((R.BorderIdx[0]=0) and (R.MatIds[0]=1),'source attributes');
  Check((M.RoadSegCount=1) and (Abs(M.RoadSegs[0].Width-2.2)<0.001),'source road');
end;

procedure StreamTrial(const Root: string; Mode: TMount);
var
  C: TGeoTileCache;
  S: TTileStreamer;
  F: TFixture;
  M,Loaded: TTileModel;
  Id: TGeoTileId;
  Started: QWord;
  procedure WaitReady(Within: Boolean);
  begin
    Started := GetTickCount64;
    repeat
      S.Pump(F.Center,1/60);
      S.WantTile(F.Id,0,Within);
      if S.TileReadyToShow(F.Id) then Exit;
      Sleep(1);
    until GetTickCount64-Started>6500;
    raise Exception.Create('stream timeout '+S.BlockErrorForTile(F.Id));
  end;
begin
  F := TFixture.Create;
  C := nil;
  S := nil;
  Loaded := nil;
  M := nil;
  try
    C := TGeoTileCache.Create(Root,'source-cache-test',13,256,55.7);
    F.Id := TGeoTileId.Make(0,True,5000,2540);
    F.Center := C.Grid.TileCenter(F.Id);
    F.Box := C.Grid.TileBox(F.Id);
    Check(not C.Has(F.Id),'use an empty test cache');
    S := TTileStreamer.Create(C,F.Center,1,220,1,1);
    S.WantFilter := @F.Reject;
    S.OnGenerateBlock := @F.Generate;
    S.TileFailCooldownFrames := 2;
    if Mode=mPrefetch then
    begin
      S.PregenTile(F.Id,0);
      Started := GetTickCount64;
      repeat
        S.Pump(F.Center,1/60);
        if C.Has(F.Id) then Break;
        Sleep(1);
      until GetTickCount64-Started>6500;
    end
    else
    begin
      WaitReady(Mode<>mDistant);
      if Mode<>mDistant then
      begin
        Check(S.NextUpload(Id,M) and Id.Equals(F.Id),'borrow source');
        MountChanges(M);
        if Mode=mBorrow then
        begin
          M := nil;  { borrowed, still slot-owned }
          S.MarkUploaded(Id);
        end
        else
        begin
          S.ReleaseUploadOwnership(Id);
          case Mode of
            mRetry: begin S.RetryUpload(Id,M); WaitReady(True); end;
            mClear: S.Clear;
          else S.MarkUploaded(Id);
          end;
          FreeAndNil(M);
        end;
      end;
    end;
    FreeAndNil(S); { also drains a pending write on immediate shutdown }
    Check(F.Builds=1,'tile was generated more than once');
    Check(C.TryLoad(F.Id,Loaded),'missing source after stream retirement');
    CheckSource(Loaded);
  finally
    Loaded.Free;
    S.Free;
    C.Free;
    F.Free;
  end;
end;

procedure SnapshotTrial;
var F: TFixture; M,Snapshot: TTileModel;
begin
  F := TFixture.Create;
  M := F.Source;
  Snapshot := nil;
  try
    Check(M.CaptureForCache(1)=nil,'refuse an over-budget copy');
    SetLength(M.FacadeLayouts,1);
    SetLength(M.FacadeLayouts[0].Bays,1);
    M.FacadeLayouts[0].Bays[0].Width := 3;
    SetLength(M.BuildingObstacles,1);
    SetLength(M.BuildingObstacles[0].Footprint,1);
    M.BuildingObstacles[0].Footprint[0] := Vector3(7,8,9);
    Snapshot := M.CaptureForCache(16384);
    Check(Snapshot<>nil,'capture normal source');
    MountChanges(M);
    M.FacadeLayouts[0].Bays[0].Width := 7;
    M.BuildingObstacles[0].Footprint[0].X := 2;
    FreeAndNil(M);
    CheckSource(Snapshot);
    Check(Snapshot.FacadeLayouts[0].Bays[0].Width=3,'facade ownership');
    Check(Snapshot.BuildingObstacles[0].Footprint[0].X=7,'footprint ownership');
  finally
    Snapshot.Free;
    M.Free;
    F.Free;
  end;
end;

var Mode: TMount; Root: string;
begin
  if ParamCount<>1 then begin WriteLn('GeneratedTileCacheTests <empty-test-directory>'); Halt(2) end;
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  SnapshotTrial;
  for Mode := Low(TMount) to High(TMount) do
    StreamTrial(Root+'case'+IntToStr(Ord(Mode)),Mode);
  WriteLn('PASS GeneratedTileCacheTests ',Checks);
end.

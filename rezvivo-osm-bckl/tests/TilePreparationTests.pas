program TilePreparationTests;

{$mode objfpc}{$H+}

uses SysUtils, CastleVectors, Osm3dGeoMath, Osm3dGeoTileGrid, Osm3dGeomMesh,
  Osm3dSceneMaterials, Osm3dRoadCurbs, Osm3dTileX3D, Osm3dRenderGrass,
  Osm3dGpuGround, Osm3dTilePreparation;

var
  Checks: Integer;
  Model, Replacement: TTileModel;
  Mesh: TMesh;
  Id: TGeoTileId;
  Origin, Other: TLatLon;
  Curbs: TCurbMesh;
  Rules: TGrassSourceRules;
  Data: TPreparedTileCpu;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  Inc(Checks);
  if not Condition then raise Exception.Create(MessageText);
end;

function Current: Boolean;
begin
  Result := PreparedTileCpuMatches(Data, Model, Id, 42, Origin, 100, 200, 2);
end;

begin
  Model := TTileModel.Create;
  Replacement := TTileModel.Create;
  try
    Origin.Lat := 55.75;
    Origin.Lon := 37.5;
    Id := TGeoTileId.Make(0, True, 101, 203);
    Model.TileId := Id;
    Model.GenHash := 'a';
    Replacement.TileId := Id;
    Replacement.GenHash := Model.GenHash;
    Mesh := TMesh.Create;
    Model.AddMesh('ground', smkTerrain, Mesh);
    Mesh.AddVertex(Vector3(0, 0, 0));
    Mesh.AddVertex(Vector3(0, 0, 8));
    Mesh.AddVertex(Vector3(8, 0, 0));
    Mesh.AddTriangle(0, 1, 2);
    SetLength(Curbs.Positions, 3);
    SetLength(Curbs.Indices, 3);
    Curbs.Positions[0] := Vector3(1, 0, 1);
    Curbs.Positions[1] := Vector3(1, 0, 2);
    Curbs.Positions[2] := Vector3(2, 0.2, 1);
    Curbs.Indices[0] := 0;
    Curbs.Indices[1] := 1;
    Curbs.Indices[2] := 2;
    Rules := Default(TGrassSourceRules);
    Data := PrepareTileCpu(Model, Curbs, 42, Origin, 100, 200, 2, True, False, Rules);
    Check(Current, 'Fresh worker data rejected');
    Check(Data.GroundWasCpu and Data.Ground.GroundHasField, 'CPU field missing');
    Check(Length(Data.Ground.GroundBin) = GroundGridN * GroundGridN, 'Grid size');
    Check(Length(Data.Ground.GroundVertices) = 6, 'Missing curb vertices');
    Check(Data.Ground.GroundVertices[2].X = 16, 'Terrain needs X scale');
    Check(Data.Ground.GroundVertices[5].X = 2, 'Curb scaled twice');
    Check(Data.Ground.GroundCurbFirst = 1, 'Curb face offset');
    Check(Data.Ground.GroundIndices[5] = 5, 'Curb index offset');
    Check(Data.Ground.GroundMaterials[1] = GROUND_CONTACT_CURB, 'Curb material lost');
    Check(not PreparedTileCpuMatches(Data, Replacement, Id, 42, Origin, 100, 200, 2), 'Replaced model');
    Check(not PreparedTileCpuMatches(Data, Model, Id, 43, Origin, 100, 200, 2), 'Stale job');
    Other := Origin;
    Other.Lon := Other.Lon + 0.001;
    Check(not PreparedTileCpuMatches(Data, Model, Id, 42, Other, 100, 200, 2), 'Stale origin');
    Check(not PreparedTileCpuMatches(Data, Model, Id, 42, Origin, 101, 200, 2), 'Stale center');
    Check(not PreparedTileCpuMatches(Data, Model, Id, 42, Origin, 100, 200, 1), 'Stale scale');
    Inc(Model.TileId.TX);
    Check(not Current, 'Different tile');
    Model.TileId := Id;
    Model.GenHash := 'b';
    Check(not Current, 'Stale generator');
    Data := PrepareTileCpu(nil, Curbs, 42, Origin, 100, 200, 2, True, True, Rules);
    Check(not Data.Ready, 'Missing tile marked ready');
    WriteLn('PASS tile preparation ', Checks, ' checks');
  finally
    Replacement.Free;
    Model.Free;
  end;
end.

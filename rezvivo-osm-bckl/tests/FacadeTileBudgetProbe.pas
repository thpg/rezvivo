program FacadeTileBudgetProbe;
{$mode objfpc}{$H+}

{ Count actual facade sheets and near-only batches in one cached O3DT.
  Use the tile projection and the normal CPU feature builder, with no
  ground or bridge underside pass. No renderer, network or cache writes. }

uses
  {$ifdef UNIX}cthreads,{$endif}
  {$ifdef MSWINDOWS}Windows, ShellApi,{$endif}
  SysUtils, CastleParameters, CastleVectors, Osm3dTileX3D, Osm3dTileBinary,
  Osm3dGeoMath, Osm3dSceneAssembler, Osm3dFacadeBake;

function TileName: string;
{$ifdef MSWINDOWS}
type TNativeArgs = array[0..1] of PWideChar; PNativeArgs = ^TNativeArgs;
var Args: pLPWSTR; ArgCount: LongInt;
{$endif}
begin
  if Parameters.High <> 1 then
    raise Exception.Create('Usage: FacadeTileBudgetProbe <tile.o3dt>');
  Result := Parameters[1];
  {$ifdef MSWINDOWS}
  Args := CommandLineToArgvW(GetCommandLineW, @ArgCount);
  if Args <> nil then
  try
    if ArgCount = 2 then Result := UTF8Encode(UnicodeString(PNativeArgs(Args)^[1]));
  finally
    LocalFree(HLOCAL(Args));
  end;
  {$endif}
end;

procedure Measure(const FileName: string);
var
  Tile: TTileModel;
  Projection: TLocalProjection;
  EmptyGround: TPreparedCachedGroundTile;
  Features: TPreparedTileFeatures;
  Bake: TFacadeBake;
  Group, I, Count, NearCount, Total, Mapped, Vertices: Integer;
begin
  Tile := TTileBinary.LoadFile(FileName);
  if Tile = nil then raise Exception.Create('Cannot load tile ' + FileName);
  Projection := nil;
  Features := nil;
  try
    Projection := TLocalProjection.Create(Tile.Origin);
    SetLength(EmptyGround, Tile.MeshCount);
    Features := TPreparedTileFeatures.Create(Tile, EmptyGround,
      Vector3(0, 0, 0), 1, Projection, True);
    if (Features.Buildings = nil) or (Features.Buildings.TriangleCount = 0) then
    begin
      WriteLn('triangles=0');
      Exit;
    end;
    if (Features.Facade = nil) or (Features.Facade.Bake = nil) then
      raise Exception.Create('Building geometry has no level of detail');
    Bake := Features.Facade.Bake;
    if (Bake.Size > FacadeMaxPixels) or (Bake.Size < FacadeSheetPixels) or
       (Bake.Charts > FacadePlaneCount) then
      raise Exception.Create('Facade atlas out of bounds');
    Total := 0;
    NearCount := 0;
    Vertices := 0;
    Mapped := 0;
    for Group := 0 to High(Bake.Draws) do
      with Bake.Draws[Group] do
      begin
        if (Length(Indices) mod 4 <> 0) or (Length(Points) <> Length(Material)) then
          raise Exception.Create('Invalid facade vertex or index count');
        Count := Length(Indices) div 4;
        Inc(Total, Count);
        Inc(Vertices, Length(Points));
        if Group > 0 then Inc(NearCount, Count);
        for I := 0 to High(Material) do
          if Material[I] < 0 then
          begin
            if (Material[I] < -Bake.Charts) or (Material[I] > -1) then
              raise Exception.Create('Missing facade projection');
            Inc(Mapped);
          end;
        for I := 0 to High(Indices) do
          if (I mod 4 = 3) then
          begin
            if Indices[I] <> -1 then raise Exception.Create('Invalid triangle separator');
          end else if (Indices[I] < 0) or (Indices[I] >= Length(Points)) then
            raise Exception.Create('Invalid triangle index');
      end;
    if (Total <> Features.Buildings.TriangleCount) or (NearCount <> Bake.TrimTriangles) then
      raise Exception.Create('Inconsistent facade triangle totals');
    WriteLn('atlas_side=', Bake.Size, ' projections=', Bake.Charts,
      ' near_groups=', High(Bake.Draws), ' triangles=', Total,
      ' near_only=', NearCount, ' mapped_vertices=', Mapped, ' vertices=', Vertices);
  finally
    Features.Free;
    Projection.Free;
    Tile.Free;
  end;
end;

begin
  Measure(TileName);
end.

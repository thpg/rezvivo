unit Osm3dOverviewCache;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses Osm3dCacheHTTPFetcher, Osm3dGeoMath, Osm3dOsmData;

function LoadPackedOverview(Http: THTTPFetcherWithCache; const Tile: TTileXY; const ServiceBase: string = ''; CachedOnly: Boolean = False): TOSMDataset;

implementation

uses Classes, SysUtils, ZStream, CastleLog;

const
  WireMagic = 'RZOV1'#0#0#0;
  MaxChunk = 16 * 1024 * 1024;
  MaxExpanded = 64 * 1024 * 1024;
  MaxObjects = 1000000;
  { Matches overviewTagNames in tools/osm_tile_index/overview_build.go. }
  TagKeys: array[0..10] of string = (
    'name', 'name:en', 'population', 'place', 'highway', 'natural',
    'landuse', 'waterway', 'type', 'bridge', 'layer');

type
  TOverviewBytes = record
    Data: TBytes;
    Offset: SizeInt;
    function ByteValue: Byte;
    function UInt32: LongWord;
    function VarUInt: QWord;
    function Signed: Int64;
    function Count(MinBytes: SizeInt): SizeInt;
    function PosId: Int64;
    function UTF8Text: string;
    procedure Tags(Dest: TOSMTags);
  end;

function TOverviewBytes.ByteValue: Byte;
begin
  if Offset >= Length(Data) then raise EOSMError.Create('Truncated overview tile');
  Result := Data[Offset];
  Inc(Offset);
end;

function TOverviewBytes.UInt32: LongWord;
var I: Integer;
begin
  Result := 0;
  for I := 0 to 3 do Result := Result or (LongWord(ByteValue) shl (8*I));
end;

function TOverviewBytes.VarUInt: QWord;
var B: Byte; Shift: Integer;
begin
  Shift := 0;
  Result := 0;
  repeat
    B := ByteValue;
    if (Shift = 63) and (B > 1) then raise EOSMError.Create('Invalid overview integer');
    Result := Result or (QWord(B and 127) shl Shift);
    if B < 128 then Exit;
    Inc(Shift, 7);
  until False;
end;

function TOverviewBytes.Signed: Int64;
var V: QWord;
begin
  V := VarUInt;
  Result := Int64(V shr 1);
  if Odd(V) then Result := -Result - 1;
end;

function TOverviewBytes.Count(MinBytes: SizeInt): SizeInt;
var V: QWord;
begin
  V := VarUInt;
  if (V > MaxObjects) or (V > QWord((Length(Data)-Offset) div MinBytes)) then
    raise EOSMError.Create('Invalid overview object count');
  Result := SizeInt(V);
end;

function TOverviewBytes.PosId: Int64;
var V: QWord;
begin
  V := VarUInt;
  if (V = 0) or (V > High(Int64)) then raise EOSMError.Create('Invalid overview OSM ID');
  Result := Int64(V);
end;

function TOverviewBytes.UTF8Text: string;
var N: QWord;
begin
  N := VarUInt;
  if (N > 65536) or (N > QWord(Length(Data)-Offset)) then
    raise EOSMError.Create('Invalid overview string length');
  SetLength(Result, N);
  if N > 0 then Move(Data[Offset], Result[1], N);
  Inc(Offset, N);
end;

procedure TOverviewBytes.Tags(Dest: TOSMTags);
var Mask: QWord; I: Integer; S: string;
begin
  Mask := VarUInt;
  if Mask shr Length(TagKeys) <> 0 then raise EOSMError.Create('Invalid overview tag mask');
  for I := Low(TagKeys) to High(TagKeys) do
    if (Mask and (QWord(1) shl I)) <> 0 then begin
      S := UTF8Text;
      Dest.Add(TagKeys[I], S);
    end;
end;

function CoordComponent(Value, Limit: Int64): Int64;
begin
  if (Value < -Limit) or (Value > Limit) then raise EOSMError.Create('Invalid overview coordinate');
  Result := Value;
end;

procedure DecodeChunk(var Data: TOverviewBytes; Dest: TOSMDataset; Http: THTTPFetcherWithCache);
var
  Lat, Lon, Id, Ref: Int64;
  I, J, N: SizeInt;
  Node: TOSMNode;
  Way: TOSMWay;
  Rel: TOSMRelation;
  Pos: TLatLon;
begin
  N := Data.Count(4);
  for I := 0 to N-1 do begin
    if Http.Aborted then raise EAbort.Create('Overview cancelled');
    Id := Data.PosId;
    Lat := CoordComponent(Data.Signed, 90000000);
    Lon := CoordComponent(Data.Signed, 180000000);
    Node := TOSMNode.Create(Id, TLatLon.Make(Lat * 1e-6, Lon * 1e-6));
    try
      Data.Tags(Node.Tags);
      Dest.AddNode(Node);
      Node := nil;
    finally
      Node.Free;
    end;
  end;
  N := Data.Count(3);
  for I := 0 to N-1 do begin
    if Http.Aborted then raise EAbort.Create('Overview cancelled');
    Way := TOSMWay.Create(Data.PosId);
    try
      Data.Tags(Way.Tags);
      SetLength(Way.NodeRefs, Data.Count(2));
      Lat := 0;
      Lon := 0;
      for J := 0 to High(Way.NodeRefs) do begin
        Lat := CoordComponent(Lat + CoordComponent(Data.Signed, 180000000), 90000000);
        Lon := CoordComponent(Lon + CoordComponent(Data.Signed, 360000000), 180000000);
        { The same e6 coordinate uses the same local ID in every ring and chunk.
          Actual OSM point IDs remain positive and identify named places. }
        Ref := -((Lat + 90000000) * Int64(360000001) + Lon + 180000000 + 1);
        if Dest.FindNode(Ref) = nil then begin
          Pos := TLatLon.Make(Lat * 1e-6, Lon * 1e-6);
          Dest.AddNode(TOSMNode.Create(Ref, Pos));
        end;
        Way.NodeRefs[J] := Ref;
      end;
      if Dest.FindWay(Way.Id) = nil then begin
        Dest.AddWay(Way);
        Way := nil;
      end;
    finally
      Way.Free;
    end;
  end;
  N := Data.Count(3);
  for I := 0 to N-1 do begin
    if Http.Aborted then raise EAbort.Create('Overview cancelled');
    Rel := TOSMRelation.Create(Data.PosId);
    try
      Data.Tags(Rel.Tags);
      SetLength(Rel.Members, Data.Count(2));
      for J := 0 to High(Rel.Members) do begin
        Rel.Members[J].Kind := omkWay;
        Rel.Members[J].Ref := Data.PosId;
        Rel.Members[J].Role := Data.UTF8Text;
      end;
      Dest.AddRelation(Rel);
      Rel := nil;
    finally
      Rel.Free;
    end;
  end;
  if Data.Offset <> Length(Data.Data) then raise EOSMError.Create('Extra overview chunk bytes');
end;

procedure ReadOverview(const Bytes: TBytes; Dest: TOSMDataset; Http: THTTPFetcherWithCache;
  ExpectedChunks: Integer);
var
  Wire, Chunk: TOverviewBytes;
  N, Expanded: LongWord;
  I: Integer;
  Extra: Byte;
  Source: TBytesStream;
  Zip: TDecompressionStream;
begin
  Wire.Data := Bytes;
  if (Length(Bytes) < Length(WireMagic)+1) or
     not CompareMem(@Bytes[0], PChar(WireMagic), Length(WireMagic)) then
    raise EOSMError.Create('Invalid overview tile format');
  Wire.Offset := Length(WireMagic);
  if Wire.ByteValue <> ExpectedChunks then raise EOSMError.Create('Invalid overview tile list');
  for I := 1 to ExpectedChunks do begin
    N := Wire.UInt32;
    if N = 0 then Continue;
    if (N <= 4) or (N > MaxChunk) or (N > Length(Bytes)-Wire.Offset) then
      raise EOSMError.Create('Invalid overview chunk length');
    Expanded := Wire.UInt32;
    Dec(N, 4);
    if (Expanded < 3) or (Expanded > MaxExpanded) then
      raise EOSMError.Create('Invalid overview expanded length');
    Source := TBytesStream.Create(Copy(Bytes, Wire.Offset, N));
    try
      Zip := TDecompressionStream.Create(Source);
      try
        SetLength(Chunk.Data, Expanded);
        Chunk.Offset := 0;
        Zip.ReadBuffer(Chunk.Data[0], Expanded);
        if Zip.Read(Extra, 1) <> 0 then raise EOSMError.Create('Oversize overview chunk');
      finally
        Zip.Free;
      end;
    finally
      Source.Free;
    end;
    Inc(Wire.Offset, N);
    DecodeChunk(Chunk, Dest, Http);
  end;
  if Wire.Offset <> Length(Bytes) then raise EOSMError.Create('Extra overview response bytes');
end;

function LoadPackedOverview(Http: THTTPFetcherWithCache; const Tile: TTileXY; const ServiceBase: string; CachedOnly: Boolean): TOSMDataset;
var Base, URL: string; R: TFetchResult; Chunks: Integer;
begin
  Result := nil;
  if (Tile.Zoom < 7) or (Tile.Zoom > 11) then Exit;
  Base := ServiceBase;
  if Base = '' then Base := Trim(GetEnvironmentVariable('REZVIVO_OSM_OVERVIEW_URL'));
  if Base = '' then Base := Trim(GetEnvironmentVariable('REZVIVO_OSM_PBF_URL'));
  while (Base <> '') and (Base[Length(Base)] = '/') do SetLength(Base, Length(Base)-1);
  if Base = '' then Exit;
  URL := Base + Format('/v1/overview/%d/%d/%d', [Tile.Zoom, Tile.X, Tile.Y]);
  if CachedOnly then R := Http.GetUrlCachedOnly(URL)
  else R := Http.GetUrl(URL, 1500, 1);
  if not R.Success or Http.Aborted then Exit;
  Chunks := 1;
  if Tile.Zoom = 10 then Chunks := 4;
  Result := TOSMDataset.Create;
  try
    try
      ReadOverview(R.Data, Result, Http, Chunks);
    except
      on E: EAbort do raise;
      on E: Exception do begin
        Http.InvalidateGetUrl(URL);
        WritelnLog('OSM overview', Tile.ToString + ': ' + E.Message);
        FreeAndNil(Result);
      end;
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

end.


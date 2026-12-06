unit Osm3dFlatMapLoading;

{$mode objfpc}{$H+}

interface

uses SysUtils, Osm3dGeoMath, Osm3dCacheHTTPFetcher;

type
  TFlatMapRequest = record
    Id, StartedAt, UpdatedAt, ElapsedMs: QWord;
    Tile: TTileXY;
    Host, Path, Method, Source: string;
    Active, Cached, Cancelled: Boolean;
    QueueState: string;
    QueuePosition, QueueTotal, CachedTiles, TileCount: Integer;
    Status: Integer;
    Bytes: Int64;
  end;
  TFlatMapRequests = array of TFlatMapRequest;

  { Owned by a globe. Its workers are cancelled and joined before disposal. }
  TFlatMapLoadLog = class
  private
    FLock: TRTLCriticalSection;
    FRows: array[0..35] of TFlatMapRequest;
    FBackgroundRows: array[0..11] of TFlatMapRequest;
    FWriteCount, FBackgroundWriteCount: QWord;
    FNextId: QWord;
  public
    constructor Create;
    destructor Destroy; override;
    function Add(const Row: TFlatMapRequest): QWord;
    procedure Finish(const Row: TFlatMapRequest);
    function Snapshot: TFlatMapRequests;
  end;

  TFlatMapLoadObserver = class
  private
    FLog: TFlatMapLoadLog;
    FTile: TTileXY;
    FPending: TFlatMapRequest;
    function Describe(const URL, Method: string): TFlatMapRequest;
    procedure BeginRequest(Sender: TObject; const URL, Method: string; BodySize: Integer);
    procedure EndRequest(Sender: TObject; const URL, Method: string;
      const Response: TFetchResult; ElapsedMs: QWord);
    procedure QueueProgress(Sender: TObject; const URL, State: string; Position, Total, CachedTiles, TileCount: Integer);
    procedure CacheHit(Sender: TObject; const URL: string; SizeBytes: Int64);
  public
    constructor Create(Log: TFlatMapLoadLog; const Tile: TTileXY; Http: THTTPFetcherWithCache);
    destructor Destroy; override;
  end;

function FlatMapFeatureRequest(const Row: TFlatMapRequest): Boolean;

implementation

uses Classes, URIParser;

function FlatMapFeatureRequest(const Row: TFlatMapRequest): Boolean;
begin
  Result := (Row.Source = 'Overpass') or (Pos('PBF', Row.Source) = 1);
end;

constructor TFlatMapLoadLog.Create;
begin
  inherited;
  InitCriticalSection(FLock);
end;

destructor TFlatMapLoadLog.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited;
end;

function TFlatMapLoadLog.Add(const Row: TFlatMapRequest): QWord;
var Stored: TFlatMapRequest;
    I: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FNextId);
    Result := FNextId;
    Stored := Row;
    Stored.Id := Result;
    { A viewport may request many more images than vector tiles. }
    if not FlatMapFeatureRequest(Row) then begin
      I := FBackgroundWriteCount mod Length(FBackgroundRows);
      FBackgroundRows[I] := Stored;
      Inc(FBackgroundWriteCount);
    end else begin
      I := FWriteCount mod Length(FRows);
      FRows[I] := Stored;
      Inc(FWriteCount);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TFlatMapLoadLog.Finish(const Row: TFlatMapRequest);

  function UpdateRow(var Rows: array of TFlatMapRequest): Boolean;
  var I: Integer;
  begin
    for I := Low(Rows) to High(Rows) do
      if Rows[I].Id = Row.Id then begin
        Rows[I] := Row;
        Exit(True);
      end;
    Result := False;
  end;

begin
  if Row.Id = 0 then begin Add(Row); Exit end;
  EnterCriticalSection(FLock);
  try
    if FlatMapFeatureRequest(Row) then begin
      if UpdateRow(FRows) then Exit;
    end else if UpdateRow(FBackgroundRows) then Exit;
  finally
    LeaveCriticalSection(FLock);
  end;
  { A slow request can finish after many fast cache reads. }
  Add(Row);
end;

function TFlatMapLoadLog.Snapshot: TFlatMapRequests;
var I, MainLeft, BackgroundLeft, MainIndex, BackgroundIndex: Integer;
    MainWrite, BackgroundWrite: QWord;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    MainWrite := FWriteCount;
    BackgroundWrite := FBackgroundWriteCount;
    MainLeft := Length(FRows);
    BackgroundLeft := Length(FBackgroundRows);
    if MainWrite < QWord(MainLeft) then MainLeft := MainWrite;
    if BackgroundWrite < QWord(BackgroundLeft) then BackgroundLeft := BackgroundWrite;
    SetLength(Result, MainLeft + BackgroundLeft);
    for I := 0 to High(Result) do begin
      MainIndex := (MainWrite + Length(FRows) - 1) mod Length(FRows);
      BackgroundIndex := (BackgroundWrite + Length(FBackgroundRows) - 1) mod Length(FBackgroundRows);
      if (MainLeft > 0) and ((BackgroundLeft = 0) or
        (FRows[MainIndex].Id > FBackgroundRows[BackgroundIndex].Id)) then begin
        Result[I] := FRows[MainIndex];
        Dec(MainWrite);
        Dec(MainLeft);
      end else begin
        Result[I] := FBackgroundRows[BackgroundIndex];
        Dec(BackgroundWrite);
        Dec(BackgroundLeft);
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TFlatMapLoadObserver.Create(Log: TFlatMapLoadLog;
  const Tile: TTileXY; Http: THTTPFetcherWithCache);
begin
  inherited Create;
  FLog := Log;
  FTile := Tile;
  Http.OnNetworkRequest := @BeginRequest;
  Http.OnNetworkResult := @EndRequest;
  Http.OnCacheHit := @CacheHit;
  Http.OnQueueProgress := @QueueProgress;
end;

destructor TFlatMapLoadObserver.Destroy;
begin
  if FPending.Id <> 0 then begin
    FPending.Active := False;
    FPending.Cancelled := True;
    FPending.UpdatedAt := GetTickCount64;
    FLog.Finish(FPending);
  end;
  inherited;
end;

function TFlatMapLoadObserver.Describe(const URL, Method: string): TFlatMapRequest;
var U: TURI; Parts: TStringArray; I,Z,X,Y: Integer; P: string;
begin
  U := ParseURI(URL, False);
  Result := Default(TFlatMapRequest);
  Result.Tile := FTile;
  Result.Host := U.Host;
  if U.Port <> 0 then Result.Host := Result.Host + ':' + IntToStr(U.Port);
  Result.Path := U.Path + U.Document;
  Result.Method := Method;
  P := LowerCase(Result.Path);
  if Pos('/v1/overview/', P) > 0 then Result.Source := 'PBF overview'
  else if (Pos('/v1/tiles/', P) > 0) or (Pos('/v1/cache/', P)>0) then Result.Source := 'PBF z14'
  else if (Pos('/map/land-', P) > 0) or (Pos('/map/world-', P) > 0)
    or SameText(U.Host,'tile.openstreetmap.org') then Result.Source := 'Map background'
  else if SameText(U.Protocol, 'overpass-cache') or (Method = 'POST') then Result.Source := 'Overpass'
  else Result.Source := 'DEM';
  if Result.Source <> 'Overpass' then begin
    P := ChangeFileExt(P, '');
    Parts := P.Split(['/']);
    I := High(Parts);
    if (I >= 2) and TryStrToInt(Parts[I-2], Z) and TryStrToInt(Parts[I-1], X)
       and TryStrToInt(Parts[I], Y) and (Z >= 0) and (Z <= 24)
       and (X >= 0) and (X < 1 shl Z) and (Y >= 0) and (Y < 1 shl Z) then
      Result.Tile := TTileXY.Make(X,Y,Z);
  end;
  Result.StartedAt := GetTickCount64;
  Result.UpdatedAt := Result.StartedAt;
end;

procedure TFlatMapLoadObserver.BeginRequest(Sender: TObject; const URL, Method: string;
  BodySize: Integer);
begin
  { Several transport retries can belong to a single fetch. }
  if FPending.Id <> 0 then Exit;
  FPending := Describe(URL, Method);
  FPending.Active := True;
  FPending.Id := FLog.Add(FPending);
end;

procedure TFlatMapLoadObserver.EndRequest(Sender: TObject; const URL, Method: string;
  const Response: TFetchResult; ElapsedMs: QWord);
begin
  if FPending.Id = 0 then FPending := Describe(URL, Method);
  FPending.Active := False;
  FPending.Cancelled := THTTPFetcherWithCache(Sender).Aborted;
  FPending.Status := Response.StatusCode;
  FPending.Bytes := Length(Response.Data);
  FPending.ElapsedMs := ElapsedMs;
  FPending.UpdatedAt := GetTickCount64;
  FLog.Finish(FPending);
  FPending := Default(TFlatMapRequest);
end;

procedure TFlatMapLoadObserver.QueueProgress(Sender: TObject; const URL, State: string; Position, Total, CachedTiles, TileCount: Integer);
begin
  if FPending.Id=0 then Exit;
  FPending.QueueState := State;
  FPending.QueuePosition := Position;
  FPending.QueueTotal := Total;
  FPending.CachedTiles := CachedTiles;
  FPending.TileCount := TileCount;
  FPending.UpdatedAt := GetTickCount64;
  FLog.Finish(FPending);
end;

procedure TFlatMapLoadObserver.CacheHit(Sender: TObject; const URL: string; SizeBytes: Int64);
var Row: TFlatMapRequest;
begin
  Row := Describe(URL, '');
  Row.Cached := True;
  Row.Bytes := SizeBytes;
  FLog.Add(Row);
end;

end.


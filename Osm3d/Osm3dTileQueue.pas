unit Osm3dTileQueue;

{$mode objfpc}{$H+}

interface

uses Osm3dCacheHTTPFetcher;

function FetchQueuedTiles(Fetcher: THTTPFetcherWithCache; const Base, TileURL, Method,
  Batch: string; out Supported: Boolean; PrepareCount: Integer = 0): TFetchResult;

implementation

uses Classes, SysUtils, fpjson, jsonparser, Osm3dGenerationProgress, Osm3dNetworkAudit;

function ReadTicket(const Data: TBytes; out Id, State: string; out Position, Total, Cached, TileCount: Integer): Boolean;
var Stream: TBytesStream; Value: TJSONData; Obj: TJSONObject; C: Char;
begin
  Result := False;
  if Length(Data)>2048 then Exit;
  Stream := TBytesStream.Create(Data);
  try
    try
      Value := GetJSON(Stream);
      try
        if not (Value is TJSONObject) then Exit;
        Obj := TJSONObject(Value);
        Id := Obj.Get('id','');
        if Length(Id)<>32 then Exit;
        for C in Id do if not (C in ['0'..'9','a'..'f']) then Exit;
        State := Obj.Get('state','');
        Position := Obj.Get('position',-1);
        Total := Obj.Get('total',0);
        Cached := Obj.Get('cached',-1); TileCount := Obj.Get('tiles',0);
        Result := (Total>0) and (((State='queued') and (Position>=1) and (Position<=Total))
          or ((State='running') and (Position=0)));
      finally Value.Free end;
    except on E: Exception do Result := False end;
  finally Stream.Free end;
end;

function FetchQueuedTiles(Fetcher: THTTPFetcherWithCache; const Base, TileURL, Method,
  Batch: string; out Supported: Boolean; PrepareCount: Integer): TFetchResult;
var Id, NextId, State, TicketURL, SubmitURL: string;
    Position, Total, Cached, TileCount, Retry, I: Integer;
    Started: QWord;
    TicketOpen: Boolean;
    Cleanup: THTTPFetcherWithCache;

  procedure CheckWanted;
  begin
    CheckGenerationCancelled;
    if Fetcher.Aborted then raise EAbort.Create('Map request cancelled');
  end;

  function ValidReady(const Data: TBytes): Boolean;
  var Stream:TBytesStream; V:TJSONData; O:TJSONObject;
  begin
    Result:=False;
    if Length(Data)>2048 then Exit;
    Stream:=TBytesStream.Create(Data);
    try
      try
        V:=GetJSON(Stream);
        try
          if not (V is TJSONObject) then Exit;
          O:=TJSONObject(V);
          Result:=(O.Get('state','')='ready') and (O.Get('tiles',0)=PrepareCount)
            and (O.Get('cached',-1)=PrepareCount);
        finally V.Free end;
      except on E:Exception do Result:=False end;
    finally Stream.Free end;
  end;

begin
  Supported := True;
  Result := TFetchResult.Failure('Map request cancelled');
  if GetEnvironmentVariable('REZVIVO_OFFLINE')='1' then Exit;
  CheckWanted;
  Started := GetTickCount64;
  TicketOpen := False;
  Id := '';
  if PrepareCount>0 then SubmitURL:=Base+'/v1/cache/prepare' else SubmitURL:=Base+'/v1/queue/tiles';
  if Assigned(Fetcher.OnNetworkRequest) then Fetcher.OnNetworkRequest(Fetcher,TileURL,Method,Length(Batch));
  try
    for Retry := 0 to 1 do begin
      Result := Fetcher.QueueRequest('POST',SubmitURL,Batch,6000);
      if (Result.StatusCode=404) or (Result.StatusCode=405) or (Result.StatusCode=501) then begin
        Supported := False;
        Exit;
      end;
      while Result.StatusCode=202 do begin
        if not ReadTicket(Result.Data,NextId,State,Position,Total,Cached,TileCount) or
          ((PrepareCount>0) and ((TileCount<>PrepareCount) or (Cached<0) or (Cached>TileCount))) or
          ((Id<>'') and (NextId<>Id)) then begin
          Result := TFetchResult.Failure('Invalid map queue response');
          Exit;
        end;
        Id := NextId;
        TicketURL := Base+'/v1/queue/'+Id;
        TicketOpen := True;
        if Assigned(Fetcher.OnQueueProgress) then
          Fetcher.OnQueueProgress(Fetcher,TileURL,State,Position,Total,Cached,TileCount);
        if State='queued' then GenerationProgress(MapQueueStage,Position,Total)
        else if PrepareCount>0 then GenerationProgress(MapPrepareStage,Cached,TileCount)
        else GenerationProgress(MapReadingStage,0,0);
        for I := 1 to 10 do begin
          CheckWanted;
          Sleep(50);
        end;
        CheckWanted;
        Result := Fetcher.QueueRequest('POST',TicketURL,'',45000);
        if Result.StatusCode=0 then begin
          CheckWanted;
          Result := Fetcher.QueueRequest('POST',TicketURL,'',45000);
        end;
      end;
      if Result.StatusCode<>0 then TicketOpen := False;
      if Result.StatusCode<>410 then begin
        if (PrepareCount>0) and (Result.StatusCode=200) and not ValidReady(Result.Data) then
          Result:=TFetchResult.Failure('Invalid tile cache readiness response');
        Exit;
      end;
      Id := '';
      CheckWanted;
    end;
  finally
    if TicketOpen then begin
      { The worker's fetcher may already be aborted. Expiry also covers a lost DELETE. }
      Cleanup := THTTPFetcherWithCache.Create(nil);
      try
        Cleanup.TimeoutMs := 600;
        Cleanup.QueueRequest('DELETE',TicketURL,'',600);
      finally Cleanup.Free end;
    end;
    if Fetcher.Aborted or ((GenerationProgressContext.Cancel<>nil) and GenerationProgressContext.Cancel^) then
      Result := TFetchResult.Failure('Map request cancelled');
    AuditMapRequest(TileURL,Method,Result.StatusCode,Length(Result.Data),GetTickCount64-Started);
    if Assigned(Fetcher.OnNetworkResult) then
      Fetcher.OnNetworkResult(Fetcher,TileURL,Method,Result,GetTickCount64-Started);
    if (Result.StatusCode=200) and Assigned(Fetcher.OnNetworkSuccess) then
      Fetcher.OnNetworkSuccess(Fetcher,TileURL,Method,200,Length(Result.Data),GetTickCount64-Started);
  end;
end;
end.


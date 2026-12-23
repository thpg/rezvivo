unit CharacterAssetLibrary;
{$mode objfpc}{$H+}

{ Immutable authored fields used by cyclists, walkers and runners. File and
  JSON work is per resource revision; each consumer receives an independently
  positioned stream and metadata object. No mutable stream is shared. }
interface
uses Classes, SysUtils, fpjson;
type
  TCharacterAssetStats = record
    HeaderReads, BlockReads, BlockHits, ExtraReads, BytesRead, BytesCopied: QWord;
    ReaderViews, ViewedBytes: QWord;
    RetainedBytes, Evictions: QWord;
  end;
function CharacterExtra(const Path, Key: string): TJSONObject;
{ Private copies of selected scalar, array and object extras only. }
function CharacterExtraFields(const Path:string;const Keys:array of string):TJSONObject;
function CharacterDataBlock(const Path, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
{ Independent cursor over retained immutable bytes, without copying them.
  Write/resize fail. Memory may only be read. Use CharacterDataBlock when
  the consumer needs an editable copy. A view survives cache eviction. }
function CharacterDataReader(const Path, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
{ Read-only, independently positioned view of a decompressed head binding.
  Shares the same bounded LRU and revision check as embedded GLB blocks. }
function CharacterHeadFitReader(const Path: string): TMemoryStream;
function CharacterAssetStatistics: TCharacterAssetStats;
procedure ClearCharacterAssetLibrary;

implementation
uses jsonparser, GltfCore, CharacterResourceIdentity, ZStream;
type
  TCharacterDataView = class(TMemoryStream)
  private
    FBytes: TBytes;
  protected
    function Realloc(var NewCapacity: PtrInt): Pointer; override;
  public
    constructor Create(const Bytes: TBytes);
    destructor Destroy; override;
    procedure SetSize({$ifdef CPU64}const NewSize: Int64{$else}NewSize: LongInt{$endif}); override;
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;
  TBlock = record
    Key: string;
    Data: TBytes;
  end;
  TAsset = class
    Stamp: string;
    Root: TJSONObject;
    BinOffset, BinLength: Int64;
    Blocks: array of TBlock;
    Used: QWord;
    RetainedBytes: QWord;
    destructor Destroy; override;
  end;
var
  Guard: TRTLCriticalSection;
  Assets: array of TAsset;
  Sequence: QWord;
  Stats: TCharacterAssetStats;
const MaxAssets = 8; MaxRetainedBytes = 32*1024*1024;

constructor TCharacterDataView.Create(const Bytes: TBytes);
begin
  inherited Create;
  FBytes := Bytes;
  if Length(FBytes)>0 then SetPointer(@FBytes[0],Length(FBytes));
end;

destructor TCharacterDataView.Destroy;
begin
  { TMemoryStream.Clear/Realloc must never free the borrowed array storage. }
  SetPointer(nil,0); FBytes := nil;
  inherited;
end;

function TCharacterDataView.Realloc(var NewCapacity: PtrInt): Pointer;
begin
  if NewCapacity<>0 then raise EStreamError.Create('Character data view is read-only');
  Result := nil;
end;

procedure TCharacterDataView.SetSize({$ifdef CPU64}const NewSize: Int64{$else}NewSize: LongInt{$endif});
begin
  raise EStreamError.Create('Character data view is read-only');
end;

function TCharacterDataView.Write(const Buffer; Count: LongInt): LongInt;
begin
  Result := 0;
  raise EStreamError.Create('Character data view is read-only');
end;

destructor TAsset.Destroy;
begin
  Dec(Stats.RetainedBytes,RetainedBytes);
  Root.Free; inherited;
end;

procedure TrimAssets;
var I,Oldest,N:Integer;
begin
  while(Length(Assets)>0)and(Stats.RetainedBytes>MaxRetainedBytes)do begin
    Oldest:=0;
    for I:=1 to High(Assets)do if Assets[I].Used<Assets[Oldest].Used then Oldest:=I;
    Assets[Oldest].Free;Inc(Stats.Evictions);
    N:=High(Assets);Assets[Oldest]:=Assets[N];SetLength(Assets,N);
  end;
end;

function FindAsset(const Stamp:string): TAsset;
var I: Integer;
begin
  Inc(Sequence);
  for I := 0 to High(Assets) do
    if Assets[I].Stamp = Stamp then begin
      Assets[I].Used := Sequence; Exit(Assets[I]);
    end;
  Result := nil;
end;

procedure Retain(Asset:TAsset; const Stamp:string);
var I, Oldest, N: Integer;
begin
  Asset.Stamp := Stamp; Asset.Used := Sequence;
  if Length(Assets) >= MaxAssets then begin
    Oldest := 0;
    for I := 1 to High(Assets) do
      if Assets[I].Used < Assets[Oldest].Used then Oldest := I;
    Assets[Oldest].Free; Assets[Oldest] := Asset;
    Inc(Stats.Evictions);
  end else begin
    N := Length(Assets); SetLength(Assets, N+1); Assets[N] := Asset;
  end;
end;

function CharacterHeadFitReader(const Path: string): TMemoryStream;
var
  A: TAsset;
  Stamp: string;
  Input: TFileStream;
  Z: TDecompressionStream;
  Decoded: TMemoryStream;
  Magic: array[0..3] of AnsiChar;
  Version: LongWord;
begin
  Stamp := 'head-fit|' + CharacterResourceStamp(Path);
  EnterCriticalSection(Guard);
  try
    A := FindAsset(Stamp);
    if A = nil then begin
      A := TAsset.Create;
      try
        Input := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
        try
          Input.ReadBuffer(Magic, SizeOf(Magic));
          Input.ReadBuffer(Version, SizeOf(Version));
          if (Magic <> 'RZHF') or (Version <> 2) then
            raise EReadError.Create('Unsupported head binding format');
          Z := TDecompressionStream.Create(Input);
          try
            Decoded := TMemoryStream.Create;
            try
              Decoded.CopyFrom(Z, 0);
              SetLength(A.Blocks, 1);
              SetLength(A.Blocks[0].Data, Decoded.Size);
              if Decoded.Size <> 0 then
                Move(Decoded.Memory^, A.Blocks[0].Data[0], Decoded.Size);
            finally Decoded.Free end;
          finally Z.Free end;
          Inc(Stats.BytesRead, Input.Size);
        finally Input.Free end;
        A.RetainedBytes := Length(A.Blocks[0].Data);
        Inc(Stats.RetainedBytes, A.RetainedBytes);
        Inc(Stats.BlockReads);
        Retain(A, Stamp);
      except
        A.Free;
        raise;
      end;
    end else Inc(Stats.BlockHits);
    Result := TCharacterDataView.Create(A.Blocks[0].Data);
    Inc(Stats.ReaderViews); Inc(Stats.ViewedBytes, A.RetainedBytes);
    TrimAssets;
  finally LeaveCriticalSection(Guard) end;
end;

function Acquire(const Path: string): TAsset;
var Stamp: string; F: TFileStream;
  H: array[0..2] of LongWord; C: array[0..1] of LongWord;
  S: RawByteString; D: TJSONData;
begin
  Stamp := CharacterResourceStamp(Path);
  Result := FindAsset(Stamp);
  if Result <> nil then Exit;
  Result := TAsset.Create; D := nil;
  try
    F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      if F.Size < SizeOf(H) then raise EReadError.Create('Truncated character GLB');
      F.ReadBuffer(H, SizeOf(H));
      if (H[0] <> GLB_MAGIC) or (H[1] <> 2) or (H[2] <> F.Size) then
        raise EReadError.Create('Invalid character GLB');
      while F.Position < F.Size do begin
        if F.Size - F.Position < SizeOf(C) then raise EReadError.Create('Truncated GLB chunk');
        F.ReadBuffer(C, SizeOf(C));
        if Int64(C[0]) > F.Size - F.Position then raise EReadError.Create('Invalid GLB chunk size');
        case C[1] of
          GLB_CHUNK_JSON: begin
            if (C[0] > 16*1024*1024) or (S <> '') then raise EReadError.Create('Invalid GLB JSON');
            SetLength(S, C[0]); if C[0] > 0 then F.ReadBuffer(S[1], C[0]);
          end;
          GLB_CHUNK_BIN: begin
            Result.BinOffset := F.Position; Result.BinLength := C[0];
            F.Seek(C[0], soCurrent);
          end;
          else F.Seek(C[0], soCurrent);
        end;
      end;
      D := GetJSON(S);
      if not (D is TJSONObject) then raise EReadError.Create('Missing character GLB JSON');
      Result.Root := TJSONObject(D); D := nil;
      Result.RetainedBytes:=Length(S);Inc(Stats.RetainedBytes,Length(S));
      Inc(Stats.HeaderReads); Inc(Stats.BytesRead, Length(S));
    finally F.Free end;
    Retain(Result, Stamp);
  except
    D.Free; Result.Free; raise;
  end;
end;

function CharacterExtraFields(const Path:string;const Keys:array of string):TJSONObject;
var Source:TJSONObject; Value:TJSONData; K:Integer; A:TAsset;
begin
  Result:=TJSONObject.Create;
  try
    EnterCriticalSection(Guard);
    try
      A:=Acquire(Path);
      Inc(Stats.ExtraReads);
      Source:=ObjOf(A.Root,'extras');
      if Source<>nil then
        for K:=0 to High(Keys) do begin
          Value:=Source.Find(Keys[K]);
          if (Value<>nil) and (Result.Find(Keys[K])=nil) then
            Result.Add(Keys[K],Value.Clone);
        end;
      TrimAssets;
    finally LeaveCriticalSection(Guard) end;
  except
    Result.Free;
    raise;
  end;
end;

function CharacterExtra(const Path, Key: string): TJSONObject;
var A: TAsset; O: TJSONObject;
begin
  Result := nil;
  EnterCriticalSection(Guard);
  try
    A := Acquire(Path); Inc(Stats.ExtraReads);
    O := ObjOf(ObjOf(A.Root, 'extras'), Key);
    if O <> nil then Result := TJSONObject(O.Clone);
    TrimAssets;
  finally LeaveCriticalSection(Guard) end;
end;

function ReadData(const Path, Key: string;
  out Metadata: TJSONObject; const ReadOnly: Boolean): TMemoryStream;
var A: TAsset; O, V: TJSONObject; I, Index: Integer; Offset, Size: Int64;
  F: TFileStream; Data: TBytes;
begin
  Result := nil; Metadata := nil;
  EnterCriticalSection(Guard);
  try
    A := Acquire(Path); O := ObjOf(ObjOf(A.Root, 'extras'), Key);
    if O = nil then Exit;
    V := ObjAt(ArrOf(A.Root, 'bufferViews'), IntOf(O, 'bufferView', -1));
    Offset := IntOf(V, 'byteOffset', 0); Size := IntOf(V, 'byteLength', -1);
    if (V = nil) or (IntOf(V, 'buffer', -1) <> 0) or (Offset < 0) or
      (Size <= 0) or (Size > High(Integer)) or (Offset > A.BinLength) or
      (Size > A.BinLength-Offset) or (A.BinOffset = 0) then
      raise EReadError.Create('Invalid embedded character block: '+Key);
    Index := -1;
    for I := 0 to High(A.Blocks) do
      if A.Blocks[I].Key = Key then begin Index := I; Break end;
    if Index < 0 then begin
      SetLength(Data, Size);
      F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
      try F.Position := A.BinOffset+Offset; F.ReadBuffer(Data[0], Size)
      finally F.Free end;
      Index := Length(A.Blocks); SetLength(A.Blocks, Index+1);
      A.Blocks[Index].Key := Key; A.Blocks[Index].Data := Data;
      Inc(A.RetainedBytes,Size);Inc(Stats.RetainedBytes,Size);
      Inc(Stats.BlockReads); Inc(Stats.BytesRead, Size);
    end else Inc(Stats.BlockHits);
    try
      Metadata := TJSONObject(O.Clone);
      if ReadOnly then begin
        Result := TCharacterDataView.Create(A.Blocks[Index].Data);
        Inc(Stats.ReaderViews); Inc(Stats.ViewedBytes,Size);
      end else begin
        Result := TMemoryStream.Create;
        Result.WriteBuffer(A.Blocks[Index].Data[0], Size); Result.Position := 0;
        Inc(Stats.BytesCopied, Size);
      end;
    except FreeAndNil(Result); FreeAndNil(Metadata); raise end;
    { Copies own their memory; read-only views retain their array reference.
      Even an oversized resource can leave the cache with active readers. }
    TrimAssets;
  finally LeaveCriticalSection(Guard) end;
end;

function CharacterDataBlock(const Path, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
begin
  Result := ReadData(Path,Key,Metadata,False);
end;

function CharacterDataReader(const Path, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
begin
  Result := ReadData(Path,Key,Metadata,True);
end;

function CharacterAssetStatistics: TCharacterAssetStats;
begin
  EnterCriticalSection(Guard);
  try Result := Stats finally LeaveCriticalSection(Guard) end;
end;

procedure ClearCharacterAssetLibrary;
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    for I := 0 to High(Assets) do Assets[I].Free;
    SetLength(Assets, 0);
  finally LeaveCriticalSection(Guard) end;
end;
initialization InitCriticalSection(Guard);
finalization ClearCharacterAssetLibrary; DoneCriticalSection(Guard);
end.

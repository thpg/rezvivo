unit CharacterModelLibrary;
{$mode objfpc}{$H+}

{ Shared rest resources for every human activity. Numeric rig decoding may
  run on a worker. X3D loading, cloning and destruction require the main
  thread, even for detached nodes: CGE has process-wide node registries.
  The two caches keep repeated requests from parsing the same source again. }
interface
uses Classes, SysUtils, X3DNodes, TripoRig;
type
  TCharacterModelStats = record
    Requests, Hits, Parses, Evictions, ParseMs, CloneMs: QWord;
    EstimatedRetainedBytes: QWord;
    Templates: Integer;
  end;
procedure AcquireCharacterModel(const Path: string; out Root: TX3DRootNode;
  out Rig: TTripoRig);
procedure AcquireCharacterRoot(const Path: string; out Root: TX3DRootNode);
procedure AcquireCharacterRig(const Path: string; out Rig: TTripoRig);
function CharacterModelStatistics: TCharacterModelStats;
{ Main-thread only. Share identical embedded textures during ride loading.
  Nodes are private. Matching portraits detach on a pixel edit. }
procedure BeginCharacterImageCache;
procedure EndCharacterImageCache;
procedure ClearCharacterModelLibrary;

implementation
uses Math, X3DLoad, CastleURIUtils, CharacterResourceIdentity, CastleImages, CharacterPortraitTexture;
type
  TCharacterLoadOptions = class(TCastleSceneLoadOptions)
  private
    type TTexture = record
      Mime: string;
      Encoded: TBytes;
      Image: TCastleImage;
    end;
    var
    FTextures: array of TTexture;
    FPortraits: TCharacterPortraitCache;
    FBytes: QWord;
    function Decode(const Stream: TMemoryStream; const MimeType: string): TCastleImage;
  public
    destructor Destroy; override;
  end;
  TTemplate = class
    Key: string;
    Root: TX3DRootNode;
    Used: QWord;
    EstimatedBytes: QWord;
    Accounted: Boolean;
    destructor Destroy; override;
  end;
  TRigTemplate = class
    Key: string;
    Rig: TTripoRig;
    Used, EstimatedBytes: QWord;
    Accounted: Boolean;
    destructor Destroy; override;
  end;
var
  Guard: TRTLCriticalSection;
  ImageCache: TCharacterLoadOptions;
  Templates: array of TTemplate;
  RigTemplates: array of TRigTemplate;
  RigRetainedBytes: QWord;
  Stats: TCharacterModelStats;
  Sequence: QWord;
const
  { Bounded CPU source cache. Active instances do not reference these nodes,
    so eviction never invalidates a scene or a GPU buffer. }
  MaximumTemplates = 4;
  MaximumEstimatedBytes = 128*1024*1024;
  MaximumRigEstimatedBytes = 64*1024*1024;

destructor TTemplate.Destroy;
begin
  if Accounted then Dec(Stats.EstimatedRetainedBytes,EstimatedBytes);
  Root.Free; inherited;
end;

destructor TRigTemplate.Destroy;
begin
  if Accounted then Dec(RigRetainedBytes,EstimatedBytes);
  Rig.Free; inherited;
end;

procedure RequireCharacterGraphMainThread;
begin
  if(MainThreadID<>0)and(GetCurrentThreadId<>MainThreadID)then
    raise EInvalidOperation.Create('Character X3D resources require the main thread');
end;

function TCharacterLoadOptions.Decode(const Stream: TMemoryStream; const MimeType: string): TCastleImage;
const MaxTextures = 64;
  MaxBytes = 64*1024*1024;
var I: Integer;
  Needed: QWord;
begin
  { Different outfits share identical PNG and JPEG chunks. Names and file
    offsets are not reliable identifiers. Compare the entire encoded image,
    then return a private copy before glTF applies its vertical flip. }
  for I:=0 to High(FTextures) do
    with FTextures[I] do
      if (Length(Encoded)=Stream.Size) and (MimeType=Mime) and
         CompareMem(@Encoded[0],Stream.Memory,Length(Encoded)) then
        Exit(Image.MakeCopy);
  Result:=LoadImage(Stream,MimeType,[]);
  if (Length(FTextures)>=MaxTextures) or (Stream.Size<=0) or (Result=nil) then Exit;
  Needed:=QWord(Result.Size)+QWord(Stream.Size);
  if (Needed<64*1024) or (FBytes+Needed>MaxBytes) then Exit;
  I:=Length(FTextures);
  try
    SetLength(FTextures,I+1);
    FTextures[I].Mime:=MimeType;
    SetLength(FTextures[I].Encoded,Stream.Size);
    Move(Stream.Memory^,FTextures[I].Encoded[0],Stream.Size);
    FTextures[I].Image:=Result.MakeCopy;
    Inc(FBytes,Needed);
  except
    on E:EOutOfMemory do SetLength(FTextures,I);
    else begin
      SetLength(FTextures,I);
      FreeAndNil(Result);
      raise;
    end;
  end;
end;

destructor TCharacterLoadOptions.Destroy;
var I:Integer;
begin
  FPortraits.Free;
  for I:=0 to High(FTextures) do FTextures[I].Image.Free;
  inherited;
end;

procedure BeginCharacterImageCache;
begin
  RequireCharacterGraphMainThread;
  FreeAndNil(ImageCache);
  {$ifdef MSWINDOWS}
  ImageCache:=TCharacterLoadOptions.Create(nil);
  ImageCache.GltfDecodeImage:=@ImageCache.Decode;
  ImageCache.FPortraits:=TCharacterPortraitCache.Create;
  {$endif}
end;

procedure EndCharacterImageCache;
begin
  RequireCharacterGraphMainThread;
  FreeAndNil(ImageCache);
end;

procedure AcquireCharacterRoot(const Path: string; out Root: TX3DRootNode);
var Key, Url: string; I, Index, Oldest: Integer; T: TTemplate; Started: QWord;
  FileInfo:TSearchRec;
begin
  Root := nil;
  RequireCharacterGraphMainThread;
  Key := CharacterResourceStamp(Path);
  EnterCriticalSection(Guard);
  try
    Inc(Stats.Requests); Inc(Sequence); Index := -1;
    for I := 0 to High(Templates) do
      if Templates[I].Key = Key then begin Index := I; Break end;
    if Index < 0 then begin
      Started := GetTickCount64;
      T := TTemplate.Create;
      try
        Url := Path;
        if Pos('://', Url) = 0 then Url := FilenameToURISafe(Url);
        T.Root := LoadNode(Url,ImageCache);
        if T.Root = nil then raise EReadError.Create('Empty character model: ' + Path);
        if ImageCache<>nil then ImageCache.FPortraits.Apply(T.Root);
        T.Key := Key;
        { A conservative retention estimate, not a resident-memory metric.
          Parsed nodes/rig expand the source; bound the cache by both size
          and count, independently from live character ownership. }
        if FindFirst(Path,faAnyFile,FileInfo)=0 then begin
          T.EstimatedBytes:=QWord(Max(FileInfo.Size,0))*3;
          FindClose(FileInfo);
        end;
        Inc(Stats.EstimatedRetainedBytes,T.EstimatedBytes);
        T.Accounted := True;
        if Length(Templates) >= MaximumTemplates then begin
          Oldest := 0;
          for I := 1 to High(Templates) do
            if Templates[I].Used < Templates[Oldest].Used then Oldest := I;
          Templates[Oldest].Free; Templates[Oldest] := T; Index := Oldest;
          Inc(Stats.Evictions);
        end else begin
          Index := Length(Templates); SetLength(Templates, Index + 1);
          Templates[Index] := T;
        end;
        T := nil;
        Inc(Stats.Parses); Inc(Stats.ParseMs, GetTickCount64 - Started);
      finally T.Free end;
    end else Inc(Stats.Hits);
    Templates[Index].Used := Sequence;
    Started := GetTickCount64;
    try
      Root := Templates[Index].Root.DeepCopy as TX3DRootNode;
    except
      FreeAndNil(Root); raise;
    end;
    Inc(Stats.CloneMs, GetTickCount64 - Started);
    while(Length(Templates)>0)and(Stats.EstimatedRetainedBytes>MaximumEstimatedBytes)do begin
      Oldest:=0;
      for I:=1 to High(Templates)do
        if Templates[I].Used<Templates[Oldest].Used then Oldest:=I;
      Templates[Oldest].Free;Inc(Stats.Evictions);
      Index:=High(Templates);Templates[Oldest]:=Templates[Index];SetLength(Templates,Index);
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure AcquireCharacterRig(const Path: string; out Rig: TTripoRig);
var Key:string; I,Index,Oldest:Integer; T:TRigTemplate; FileInfo:TSearchRec;
begin
  Rig:=nil;
  Key:=CharacterResourceStamp(Path);
  EnterCriticalSection(Guard);
  try
    Inc(Sequence);Index:=-1;
    for I:=0 to High(RigTemplates)do
      if RigTemplates[I].Key=Key then begin Index:=I;Break end;
    if Index<0 then begin
      T:=TRigTemplate.Create;
      try
        T.Key:=Key;
        T.Rig:=TTripoRig.Create;
        if not T.Rig.LoadFromFile(Path)then
          raise EReadError.Create('Cannot parse character rig: '+Path);
        if FindFirst(Path,faAnyFile,FileInfo)=0 then begin
          T.EstimatedBytes:=QWord(Max(FileInfo.Size,0))*3;
          FindClose(FileInfo);
        end;
        Inc(RigRetainedBytes,T.EstimatedBytes);T.Accounted:=True;
        if Length(RigTemplates)>=MaximumTemplates then begin
          Oldest:=0;
          for I:=1 to High(RigTemplates)do
            if RigTemplates[I].Used<RigTemplates[Oldest].Used then Oldest:=I;
          RigTemplates[Oldest].Free;RigTemplates[Oldest]:=T;Index:=Oldest;
        end else begin
          Index:=Length(RigTemplates);SetLength(RigTemplates,Index+1);
          RigTemplates[Index]:=T;
        end;
        T:=nil;
      finally T.Free end;
    end;
    RigTemplates[Index].Used:=Sequence;
    Rig:=RigTemplates[Index].Rig.Clone;
    while(Length(RigTemplates)>0)and(RigRetainedBytes>MaximumRigEstimatedBytes)do begin
      Oldest:=0;
      for I:=1 to High(RigTemplates)do
        if RigTemplates[I].Used<RigTemplates[Oldest].Used then Oldest:=I;
      RigTemplates[Oldest].Free;
      Index:=High(RigTemplates);RigTemplates[Oldest]:=RigTemplates[Index];
      SetLength(RigTemplates,Index);
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure AcquireCharacterModel(const Path:string;out Root:TX3DRootNode;
  out Rig:TTripoRig);
begin
  Root:=nil;Rig:=nil;
  AcquireCharacterRoot(Path,Root);
  try AcquireCharacterRig(Path,Rig)
  except FreeAndNil(Root);FreeAndNil(Rig);raise end;
end;

function CharacterModelStatistics: TCharacterModelStats;
begin
  EnterCriticalSection(Guard);
  try
    Result := Stats; Result.Templates := Length(Templates);
    Inc(Result.EstimatedRetainedBytes,RigRetainedBytes);
  finally LeaveCriticalSection(Guard) end;
end;

procedure ClearCharacterModelLibrary;
var I: Integer;
begin
  RequireCharacterGraphMainThread;
  EnterCriticalSection(Guard);
  try
    EndCharacterImageCache;
    for I := 0 to High(Templates) do Templates[I].Free;
    SetLength(Templates, 0);
    for I:=0 to High(RigTemplates)do RigTemplates[I].Free;
    SetLength(RigTemplates,0);
  finally LeaveCriticalSection(Guard) end;
end;

initialization InitCriticalSection(Guard);
finalization
  ClearCharacterModelLibrary;
  DoneCriticalSection(Guard);
end.

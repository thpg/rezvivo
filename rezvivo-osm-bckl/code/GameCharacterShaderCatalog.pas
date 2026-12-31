unit GameCharacterShaderCatalog;
{$mode objfpc}{$H+}
{$if defined(MSWINDOWS) or defined(ANDROID)}{$define HAS_WARMUP_RECEIPTS}{$endif}

interface

uses Classes, fpjson, CastleTransform, CastleViewport, BikeParametric, RiderTripo, GameRiderShaderWarmup;

type
  { Loading-only representatives of the bundled material families. These
    are never published as people in the ride. Profiles, names, colours,
    poses and dimensions are data, not additional catalogue entries. }
  TCharacterShaderCatalog=class
  private
    FOwner:TComponent;
    FBike:TBikeInstance;
    FIndex,FCount:Integer;
    FBuildMs,FWarmMs,FStarted:QWord;
    FCounts:array of TJSONObject;
    FObserved,FResident,FLocalObservation:TStringList;
    FDirectory,FEnvironment,FCalibration:string;
    FReused,FFullBuilds,FSampleAttempts,FSamplesAccepted,FSampleFallbacks:Integer;
    FSampleActive:Boolean;
    FRequired:array of TStringList;
    FOrder:array of Integer;
    FOrderPrepared:Boolean;
    FReader:TTripoGlbWorker;
    FReaderIndex:Integer;
    FWaitStarted,FWaitMs:QWord;
    FRestart,FCapsulePrepared,FStepping:Boolean;
    FWarmup:TRiderShaderWarmup;
    procedure DropReader;
    procedure Prefetch(Index:Integer);
    function ModelPath(Index:Integer):string;
    function EnvironmentKey(ShadowMode:TBikeShadowMode):string;
    function FamilyKey(Index:Integer):string;
    function CurrentSample(Index:Integer;out Path:string):Boolean;
    procedure SetCalibration(Keys:TStringList);
    procedure LoadReceipts;
    procedure RefreshResident;
    procedure PrepareOrder;
    function MissingRequired(Index:Integer;out First:string):Integer;
    function ReadReceipt(Index:Integer):Boolean;
    procedure CompleteReceipt(Index:Integer);
    function StepOnce(Viewport:TCastleViewport;ShadowMode:TBikeShadowMode):Boolean;
    procedure ContextClose(Sender:TObject);
    procedure ReleasePrototype;
    function Build(Index:Integer;const Path:string;UseReader:Boolean):TBikeInstance;
  public
    constructor Create(const CacheRoot:string);
    destructor Destroy;override;
    property PreparedCount:Integer read FIndex;
    property VariantCount:Integer read FCount;
    function Diagnostics:TJSONObject;
    procedure Invalidate;
    procedure BeginLocalObservation;
    procedure ResetLocalObservation;
    function WarmLocal(Warmup:TRiderShaderWarmup;Viewport:TCastleViewport;
      Actor:TCastleTransform;Bike:TBikeInstance):Boolean;
    function Step(Viewport:TCastleViewport;ShadowMode:TBikeShadowMode):Boolean;
  end;

implementation

uses {$ifdef MSWINDOWS}Windows, {$endif}SysUtils, Math, CastleShaderPreparation, CastleApplicationProperties, AppSettings, GameBikeAvatar,
  GameRiderWardrobe, GameWardrobePrebake, BikeFamilies, RiderBodyParameters, RiderHair,
  RiderHeadAppearance, CharacterGpuProgramPreparation, CastleInternalResourceWarmup,
  CastleInternalRenderer, CastleComputeProgramCache, CastleGLVersion, GameGraphicsOptions,
  CharacterResourceIdentity, GameRouteLibraryData, {$ifdef ANDROID}GameBuildInfo, CastleGLES, {$endif}MD5, fgl;

constructor TCharacterShaderCatalog.Create(const CacheRoot:string);
var I:Integer;
begin
  inherited Create;
  FWarmup:=TRiderShaderWarmup.Create;
  FCount:=Max(WardrobeShaderVariantCount,Ord(High(TBikeFamily))+1);
  SetLength(FCounts,FCount);SetLength(FRequired,FCount);SetLength(FOrder,FCount);
  for I:=0 to FCount-1 do FRequired[I]:=NewResourceWarmupKeys;
  FObserved:=NewResourceWarmupKeys;FResident:=NewResourceWarmupKeys;FLocalObservation:=NewResourceWarmupKeys;
  {$ifdef HAS_WARMUP_RECEIPTS}
  FDirectory:=SysUtils.GetEnvironmentVariable('REZVIVO_TEST_CATALOG_CACHE_DIR');
  if (FDirectory='') and (CacheRoot<>'') then FDirectory:=IncludeTrailingPathDelimiter(CacheRoot)+'character-warmup';
  {$endif}
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;

destructor TCharacterShaderCatalog.Destroy;
var I:Integer;
begin
  DropReader;
  FObserved.Free;FResident.Free;FLocalObservation.Free;
  for I:=0 to High(FCounts)do begin FCounts[I].Free;FRequired[I].Free end;
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  FWarmup.Free;
  ReleasePrototype;
  inherited;
end;

function TCharacterShaderCatalog.Diagnostics:TJSONObject;
var A:TJSONArray;O:TJSONObject;
begin
  Result:=TJSONObject.Create(['prepared',FIndex,'count',FCount,'reused',FReused,'worker_wait_ms',Int64(FWaitMs),'build_ms',Int64(FBuildMs),'warm_ms',Int64(FWarmMs)]);
  Result.Add('full_builds',FFullBuilds);Result.Add('sample_attempts',FSampleAttempts);
  Result.Add('sample_accepted',FSamplesAccepted);Result.Add('sample_fallbacks',FSampleFallbacks);
  Result.Add('wardrobe_prebake',PrebakedWardrobeDiagnostics);
  A:=TJSONArray.Create;Result.Add('families',A);
  for O in FCounts do if O<>nil then A.Add(O.Clone);
end;

procedure TCharacterShaderCatalog.ContextClose(Sender:TObject);
begin FIndex:=0;FRestart:=True end;

procedure TCharacterShaderCatalog.ReleasePrototype;
begin
  FreeAndNil(FBike);
  FreeAndNil(FOwner);
end;

procedure TCharacterShaderCatalog.Invalidate;
var I:Integer;
begin
  { Building the bike pumps synchronized main-thread callbacks. A quality
    change can arrive before Build returns the prototype to FBike. Its owner
    must stay alive until that construction and its exception handlers exit. }
  if FStepping then begin FRestart:=True;Exit end;
  FIndex:=0;FRestart:=False;FCapsulePrepared:=False;
  DropReader;FWaitMs:=0;FOrderPrepared:=False;
  for I:=0 to High(FCounts)do FreeAndNil(FCounts[I]);
  FEnvironment:='';ResetLocalObservation;FObserved.Clear;FResident.Clear;
  FReused:=0;FBuildMs:=0;FWarmMs:=0;FSampleActive:=False;
  FFullBuilds:=0;FSampleAttempts:=0;FSamplesAccepted:=0;FSampleFallbacks:=0;
  FWarmup.Finish;
  ReleasePrototype;
end;

procedure TCharacterShaderCatalog.DropReader;
begin
  if FReader=nil then Exit;
  if FReader.Finished then FreeAndNil(FReader)
  else begin DetachBackgroundThread(FReader);FReader:=nil end;
  FWaitStarted:=0;
end;

procedure TCharacterShaderCatalog.Prefetch(Index:Integer);
begin
  if (Index>=FCount)or(FReader<>nil)then Exit;
  { Only the wardrobe bake and numeric rig decoder run off-thread. Delay
    speculative work when an existing receipt may cover this whole family. }
  if (FDirectory<>'') and FileExists(IncludeTrailingPathDelimiter(FDirectory)+
    'family-'+IntToStr(Index)+'.json') then Exit;
  FReaderIndex:=Index;
  FReader:=TTripoGlbWorker.Create(ModelPath(Index));
end;

function TCharacterShaderCatalog.ModelPath(Index:Integer):string;
begin
  Result:=WardrobeRiderPathFor(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'),
    WardrobeShaderVariant(Index mod WardrobeShaderVariantCount));
end;

function TCharacterShaderCatalog.EnvironmentKey(ShadowMode:TBikeShadowMode):string;
var Entries:TStringList;Option:TGraphicsOption;Dir:string;
  procedure Assets(const Folder:string);
  var R:TSearchRec;Path:string;
  begin
    if FindFirst(IncludeTrailingPathDelimiter(Folder)+'*',faAnyFile,R)<>0 then Exit;
    try repeat
      if (R.Name='.') or (R.Name='..') or ((R.Attr and faSymLink)<>0) then Continue;
      Path:=IncludeTrailingPathDelimiter(Folder)+R.Name;
      if (R.Attr and faDirectory)<>0 then Assets(Path)
      else Entries.Add(CharacterResourceStamp(Path));
    until FindNext(R)<>0 finally FindClose(R)end;
  end;
begin
  Entries:=NewResourceWarmupKeys;
  try
    {$ifdef ANDROID}
    { The launcher path does not identify a particular native library.
      A new native build must learn its draw layouts again. }
    Entries.Add('mobile-draw-v1|'+ClientVersion+'|'+IntToStr(ClientBuild)+'|'+
      {$I %DATE%}+'|'+{$I %TIME%});
    {$else}
    Entries.Add('draw-catalogue-v2|'+CharacterResourceStamp(ParamStr(0)));
    {$endif}
    Entries.Add(GLVersion.Vendor+'|'+GLVersion.Renderer+'|'+GLVersion.VersionString);
    Entries.Add('shadows='+IntToStr(Ord(ShadowMode)));
    for Option:=Low(TGraphicsOption)to High(TGraphicsOption)do
      Entries.Add(IntToStr(Ord(Option))+'='+IntToStr(Settings.GetGraphicsOption(Ord(Option))));
    Dir:=ExtractFileDir(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'));
    Assets(Dir);
    Result:=MD5Print(MD5String(Entries.Text));
  finally Entries.Free end;
end;

function TCharacterShaderCatalog.CurrentSample(Index:Integer;out Path:string):Boolean;
var Dir,Full,Key,Hashes:string; Manifest:TJSONObject;
begin
  { A receipt proves which layouts are needed. Check the sample itself
    before preparing GL programs: an outdated wardrobe can otherwise link a
    second, obsolete set before the coverage check falls back to the full one. }
  Result:=False;
  Key:=IntToStr(Index);
  Dir:=ExtractFileDir(ExtractFileDir(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb')))+
    PathDelim+'character-samples'+PathDelim;
  Path:=Dir+Key+'.glb';
  if not FileExists(Path) then Exit;
  try
    Manifest:=ReadAccountJSON(Dir+'checksums.json');
    if Manifest=nil then Exit;
    try Hashes:=Manifest.Get(Key,'') finally Manifest.Free end;
    if Length(Hashes)<>65 then Exit;
    Full:=ChangeFileExt(ModelPath(Index),'.glb');
    if not FileExists(Full) then Exit;
    { The companion marker selects the garment material addon. }
    if FileExists(ChangeFileExt(Path,'.wardrobe'))<>
       FileExists(ChangeFileExt(Full,'.wardrobe')) then Exit;
    Result:=Hashes=MD5Print(MD5File(UTF8Decode(Full),128*1024))+'|'+
      MD5Print(MD5File(UTF8Decode(Path),128*1024));
  except
    on E:Exception do Result:=False;
  end;
end;

function TCharacterShaderCatalog.FamilyKey(Index:Integer):string;
var Path:string;
begin
  Path:=ModelPath(Index);
  Result:=FEnvironment+'|'+FCalibration+'|'+IntToStr(Index)+'|'+CharacterResourceStamp(Path);
  if SameText(ExtractFileExt(Path),'.wardrobe')then Result:=Result+'|'+CharacterResourceStamp(ChangeFileExt(Path,'.glb'));
  Result:=MD5Print(MD5String(Result));
end;

function ReceiptName(const Directory:string;Index:Integer):string;
begin
  Result:=IncludeTrailingPathDelimiter(Directory)+'family-'+IntToStr(Index)+'.json';
end;

procedure TCharacterShaderCatalog.LoadReceipts;
var I:Integer;O:TJSONObject;Info:TSearchRec;Key,Name,Payload:string;
begin
  {$ifdef ANDROID}
  if not GLVersion.AtLeast(3,1) or not Assigned(glGetTexLevelParameteriv) then Exit;
  {$endif}
  if (FDirectory='') or (FCalibration='') or
     (SysUtils.GetEnvironmentVariable('REZVIVO_CATALOG_REFERENCE')='1') then Exit;
  for I:=0 to FCount-1 do begin
    Name:=ReceiptName(FDirectory,I);
    if FindFirst(Name,faAnyFile,Info)<>0 then Continue;
    FindClose(Info);
    if (Info.Size<1) or (Info.Size>1024*1024) then Continue;
    O:=nil;
    try
      try
        O:=ReadAccountJSON(Name);
        if O=nil then Continue;
        Key:=FamilyKey(I);
        if O.Get('family','')<>Key then Continue;
        Payload:=O.Get('keys','');
        if (Payload='') or (O.Get('checksum','')<>MD5Print(MD5String(Key+'|'+Payload)))then Continue;
        FRequired[I].Text:=Payload;
        if FRequired[I].IndexOf('!')>=0 then FRequired[I].Clear;
      except on E:Exception do FRequired[I].Clear end;
    finally O.Free end;
  end;
end;

procedure TCharacterShaderCatalog.RefreshResident;
begin
  FResident.Clear;
  {$ifdef HAS_WARMUP_RECEIPTS}
  if RendererCache<>nil then RendererCache.CollectResidentWarmupKeys(FResident);
  {$endif}
  {$ifdef MSWINDOWS}CollectReadyComputeKeys(FResident);{$endif}
end;

procedure TCharacterShaderCatalog.PrepareOrder;
type TFamilyMap=specialize TFPGMap<string,Cardinal>;
var Families:TFamilyMap;I,J,K,At,Mask,Best,Count,BestCount,PosIndex:Integer;
  Key:string;Covered:Boolean;
begin
  for I:=0 to FCount-1 do begin FOrder[I]:=I;FRequired[I].Clear end;
  FOrderPrepared:=True;
  LoadReceipts;
  { Each uncovered draw has a bit for every family known to warm it.
    Nine bundled families give only 512 possible subsets. The subset is
    a scheduling hint: every omitted model must still pass ReadReceipt
    against the current GL context after the representatives have run. }
  if FCount>12 then Exit;
  for I:=0 to FCount-1 do if FRequired[I].Count=0 then Exit;
  RefreshResident;
  Families:=TFamilyMap.Create;Families.Sorted:=True;
  try
    for I:=0 to FCount-1 do for J:=0 to FRequired[I].Count-1 do begin
      Key:=FRequired[I][J];
      if FResident.IndexOf(Key)>=0 then Continue;
      if Families.Find(Key,At) then Families.Data[At]:=Families.Data[At] or (Cardinal(1) shl I)
      else Families.Add(Key,Cardinal(1) shl I);
    end;
    Best:=(1 shl FCount)-1;BestCount:=FCount;
    for Mask:=0 to (1 shl FCount)-1 do begin
      Count:=0;
      for I:=0 to FCount-1 do if (Mask and (1 shl I))<>0 then Inc(Count);
      if Count>=BestCount then Continue;
      Covered:=True;
      for J:=0 to Families.Count-1 do
        if (Families.Data[J] and Cardinal(Mask))=0 then begin Covered:=False;Break end;
      if Covered then begin Best:=Mask;BestCount:=Count end;
    end;
    PosIndex:=0;
    for K:=1 downto 0 do for I:=0 to FCount-1 do
      if Ord((Best and (1 shl I))<>0)=K then begin FOrder[PosIndex]:=I;Inc(PosIndex)end;
  finally Families.Free end;
end;

function TCharacterShaderCatalog.MissingRequired(Index:Integer;out First:string):Integer;
var I:Integer;
begin
  Result:=0;First:='';RefreshResident;
  for I:=0 to FRequired[Index].Count-1 do
    if FResident.IndexOf(FRequired[Index][I])<0 then begin
      if Result=0 then First:=FRequired[Index][I];
      Inc(Result);
    end;
end;

function TCharacterShaderCatalog.ReadReceipt(Index:Integer):Boolean;
var Missing:Integer;First:string;
begin
  Result:=False;
  if FRequired[Index].Count=0 then Exit;
  Missing:=MissingRequired(Index,First);
  if Missing<>0 then FCounts[Index].Add('missing_key',First);
  FCounts[Index].Add('required_variants',FRequired[Index].Count);
  FCounts[Index].Add('missing_variants',Missing);
  Result:=Missing=0;
end;

procedure TCharacterShaderCatalog.SetCalibration(Keys:TStringList);
var I,Split:Integer;Key:string;Calibration:TStringList;
begin
  if Keys.Count=0 then Exit;
  if (Keys.Count=1) and (Keys[0]='!') then Exit;
  Calibration:=NewResourceWarmupKeys;
    try
      for I:=0 to Keys.Count-1 do begin
        Key:=Keys[I];Split:=Pos('|',Key);
        if Split=33 then begin Delete(Key,1,Split);Split:=Pos('|',Key);
          Key:=Copy(Keys[I],1,32)+Copy(Key,Split,MaxInt)end;
        Calibration.Add(Key);
      end;
      FCalibration:=MD5Print(MD5String(Calibration.Text));
    finally Calibration.Free end;
end;

procedure TCharacterShaderCatalog.BeginLocalObservation;
begin
  {$ifdef ANDROID}
  { Discard the previous context before observing the live rider. Doing
    this later in Step would also erase the new context's calibration. }
  if FRestart and not FStepping then Invalidate;
  {$endif}
  ResetLocalObservation;
  if FIndex=0 then Prefetch(0);
end;

procedure TCharacterShaderCatalog.ResetLocalObservation;
begin
  FLocalObservation.Clear;FCalibration:='';
end;

function TCharacterShaderCatalog.WarmLocal(Warmup:TRiderShaderWarmup;Viewport:TCastleViewport;
  Actor:TCastleTransform;Bike:TBikeInstance):Boolean;
var Previous:TStrings;
begin
  {$ifdef HAS_WARMUP_RECEIPTS}
  Previous:=ResourceWarmupCapture;
  if FDirectory<>'' then ResourceWarmupCapture:=FLocalObservation;
  try
  {$endif}
    Result:=Warmup.Step(Viewport,Actor,Bike.Group,Bike.RiderScene);
  {$ifdef HAS_WARMUP_RECEIPTS}
  finally ResourceWarmupCapture:=Previous end;
  if Result and (FDirectory<>'') then SetCalibration(FLocalObservation);
  {$endif}
end;

procedure TCharacterShaderCatalog.CompleteReceipt(Index:Integer);
var Key,Payload,FileName,Temp:string;O:TJSONObject;
begin
  if (FDirectory='')or(FObserved.Count=0)then Exit;
  {$ifdef ANDROID}
  if (FObserved.IndexOf('!')>=0) or not GLVersion.AtLeast(3,1) or
     not Assigned(glGetTexLevelParameteriv) then Exit;
  {$endif}
  FCounts[Index].Add('draw_variants',FObserved.Count);
  {$ifdef MSWINDOWS}CollectReadyComputeKeys(FObserved);{$endif}
  if (Index=0)and(FCalibration='')then SetCalibration(FObserved);
  Key:=FamilyKey(Index);Payload:=FObserved.Text;
  if Length(Payload)>768*1024 then Exit;
  FileName:=ReceiptName(FDirectory,Index);
  O:=TJSONObject.Create(['family',Key,'keys',Payload,'checksum',MD5Print(MD5String(Key+'|'+Payload))]);
  try
    {$ifdef MSWINDOWS}
    Temp:=FileName+'.'+IntToHex(GetCurrentProcessId,8)+'.new';
    try
      try
        WriteAccountJSON(Temp,O);
        MoveFileExW(PWideChar(UTF8Decode(Temp)),PWideChar(UTF8Decode(FileName)),MOVEFILE_REPLACE_EXISTING);
      finally SysUtils.DeleteFile(Temp);SysUtils.DeleteFile(Temp+'.tmp')end;
    except on E:Exception do ;end;
    {$endif}
    {$ifdef ANDROID}
    { WriteAccountJSON atomically replaces the old receipt. An unwritable
      cache simply means the next launch must do the full warmup again. }
    try WriteAccountJSON(FileName,O) except on E:Exception do ;end;
    {$endif}
  finally O.Free end;
end;

function TCharacterShaderCatalog.Build(Index:Integer;const Path:string;UseReader:Boolean):TBikeInstance;
var Config,Rider:TJSONObject;Json:string;Presets:TWardrobePresets;
  Head:TRiderHeadwear;Beard:TRiderBeard;Mustache:TRiderMustache;
begin
  Presets:=WardrobeShaderVariant(Index mod WardrobeShaderVariantCount);
  Config:=TJSONObject.Create;
  try
    Config.Add('params',TJSONObject.Create(['Preset',
      BikeFamilySlugs[TBikeFamily(Index mod(Ord(High(TBikeFamily))+1))]]));
    Rider:=TJSONObject.Create(['path',Path]);Config.Add('tripoRider',Rider);
    Rider.Add('body',WriteRiderBody(DefaultRiderBody));
    Json:=Config.AsJSON;
    FOwner:=TComponent.Create(nil);
    Result:=LoadBikeInstanceFromJSONString(Json,FOwner,15,40,80,False);
    try
      Result.UseCharacterActors:=True;
      Result.ClothDyePresetMode:=cdmShader;
      { A representative must not evict a live definition or pin another
        complete fitted body in the global character cache. Programs alone
        survive ReleasePrototype through the context's resident library. }
      Result.CharacterDefinitionCacheEnabled:=False;
      if UseReader and (FReader<>nil) and (FReaderIndex=Index) and (FReader.Prepared<>nil) and FReader.Prepared.Ok then
        AttachTripoRiderFromJSON(Result,Json,FReader.Prepared)
      else AttachTripoRiderFromJSON(Result,Json);
      if not Result.HasTripoRider then
        raise EReadError.Create('Cannot prepare bundled character materials: '+Result.TripoRiderError);
      Head:=TRiderHeadwear(Index mod(Ord(High(TRiderHeadwear))+1));
      if Presets[4]<>''then Head:=rhwNone;
      Beard:=TRiderBeard(Index mod(Ord(High(TRiderBeard))+1));
      Mustache:=TRiderMustache(Index mod(Ord(High(TRiderMustache))+1));
      Result.TripoRider.HairStyle:=TRiderHairStyle(1+Index mod Ord(High(TRiderHairStyle)));
      Result.TripoRider.SetHeadAppearance(Head,Beard,Mustache);
      Result.AnimateFrame(Single(0));
      Result.PublishCharacterDefinition;
      Result.CommitCharacter;
    except Result.Free;raise end;
  finally Config.Free end;
end;

function TCharacterShaderCatalog.Step(Viewport:TCastleViewport;
  ShadowMode:TBikeShadowMode):Boolean;
begin
  if FStepping then Exit(False);
  if FRestart then Invalidate;
  FStepping:=True;
  try
    try
      Result:=StepOnce(Viewport,ShadowMode) and not FRestart;
    except on E:Exception do begin
      if not FSampleActive then raise;
      FCounts[FOrder[FIndex]].Add('sample_error',E.Message);
      if FOrder[FIndex]=0 then FCapsulePrepared:=False;
      FSampleActive:=False;Inc(FSampleFallbacks);
      FWarmup.Finish;ReleasePrototype;
      Result:=False;
    end end;
  finally FStepping:=False end;
end;

function TCharacterShaderCatalog.StepOnce(Viewport:TCastleViewport;
  ShadowMode:TBikeShadowMode):Boolean;
var Family,Missing:Integer;B:TBikeInstance;T:QWord;S:TShaderPreparationStatistics;
  Path,First:string;
begin
  Result:=FIndex>=FCount;
  if Result then Exit;
  if not FOrderPrepared then begin
    if FDirectory<>'' then FEnvironment:=EnvironmentKey(ShadowMode);
    PrepareOrder;
  end;
  Family:=FOrder[FIndex];
  if FBike=nil then begin
    if (FReader<>nil)and(FReaderIndex<>Family)then DropReader;
    if (FReader<>nil)and(FReaderIndex=Family)and not FReader.Finished then begin
      if FWaitStarted=0 then FWaitStarted:=GetTickCount64;
      Exit(False);
    end;
    if FWaitStarted<>0 then begin Inc(FWaitMs,GetTickCount64-FWaitStarted);FWaitStarted:=0 end;
    T:=GetTickCount64;
    FSampleActive:=False;
    if FCounts[Family]=nil then begin
      FStarted:=T;S:=ShaderPreparationStatistics;
      FCounts[Family]:=TJSONObject.Create(['index',Family,'order',FIndex,'links_start',Int64(S.LinkCalls)]);
      if ReadReceipt(Family) then begin
        DropReader;
        if Family=0 then FCapsulePrepared:=True;
        FCounts[Family].Add('reused',True);Inc(FReused);Inc(FIndex);
        Exit(FIndex>=FCount);
      end;
      { A receipt is produced exclusively by a full model. The miniature is
        allowed to satisfy it only through actual draws in this context. }
      if FRequired[Family].Count>0 then begin
        FSampleActive:=CurrentSample(Family,Path);
        if not FSampleActive then FCounts[Family].Add('sample_unavailable',True);
      end;
    end;
    FObserved.Clear;
    try
      if FSampleActive then begin
        Inc(FSampleAttempts);
        try FBike:=Build(Family,Path,False)
        except on E:Exception do begin
          FCounts[Family].Add('sample_error',E.Message);
          ReleasePrototype;FSampleActive:=False;Inc(FSampleFallbacks);
        end end;
      end;
      if not FSampleActive then begin
        Inc(FFullBuilds);FBike:=Build(Family,ModelPath(Family),True);
      end;
    finally DropReader end;
    if not FRestart and (FIndex+1<FCount) then Prefetch(FOrder[FIndex+1]);
    Inc(FBuildMs,GetTickCount64-T);
    FCounts[Family].Int64s['build_ms']:=FCounts[Family].Get('build_ms',Int64(0))+Int64(GetTickCount64-T);
    Exit(False);
  end;
  T:=GetTickCount64;
  try
  {$ifdef HAS_WARMUP_RECEIPTS}if FDirectory<>'' then ResourceWarmupCapture:=FObserved;{$endif}
  B:=FBike;
  B.ShadowMode:=ShadowMode;
  if not FCapsulePrepared and (Family=0) then
  begin
    { Resource look-ahead may visit the hidden capsule receiver. Prepare the
      real receiver under the ride's render state before sealing the library,
      without switching the visible bike into capsule mode. }
    FCapsulePrepared:=FWarmup.Step(Viewport,B.Group,B.CapsuleShadowSceneForPreparation,nil);
    if FCapsulePrepared then FWarmup.Finish;
    Exit(False);
  end;
  if not FWarmup.PrepareCompute(B.ReadRider) then Exit(False);
  { Whole bicycle plus its actor packet: native bike and instanced person,
    all LODs, both colour and depth, using the actual ride lights. }
  if FWarmup.Step(Viewport,B.Group,B.Group,B.RiderScene)then begin
    if FSampleActive and not FRestart then begin
      Missing:=MissingRequired(Family,First);
      FCounts[Family].Add('sample_missing_variants',Missing);
      if Missing<>0 then begin
        Inc(FSampleFallbacks);FCounts[Family].Add('sample_missing_key',First);
        FSampleActive:=False;FWarmup.Finish;ReleasePrototype;
        if Family=0 then FCapsulePrepared:=False;
        Exit(False);
      end;
      Inc(FSamplesAccepted);
    end;
    S:=ShaderPreparationStatistics;
    FCounts[Family].Add('elapsed_ms',Int64(GetTickCount64-FStarted));
    FCounts[Family].Add('links_end',Int64(S.LinkCalls));
    if not FRestart and not FSampleActive then CompleteReceipt(Family);
    FSampleActive:=False;
    Inc(FIndex);
    FWarmup.Finish;
    ReleasePrototype;
  end;
  Result:=FIndex>=FCount;
  finally {$ifdef HAS_WARMUP_RECEIPTS}ResourceWarmupCapture:=nil;{$endif}Inc(FWarmMs,GetTickCount64-T)end;
end;

end.

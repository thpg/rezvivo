unit GameWardrobePrebake;

{$mode objfpc}{$H+}
interface

uses fpjson;

{ Recreate the exact generated GLB from a shipped garment delta and the
  player's bundled base. Called on a wardrobe-cache miss under its build lock.
  The caller owns the temporary file and publishes it after success. }
const BarePalmRevision='bare-joins2';

function RestorePrebakedWardrobe(const Recipe:TJSONObject;
  const Revision,TemporaryFile:string):Boolean;

function WardrobeRecipeKey(const Recipe:TJSONObject;const Revision:string):string;
function PrebakedWardrobeDiagnostics:TJSONObject;

implementation

uses Classes,SysUtils,MD5,ZStream;

type
  TDigestText=packed array[0..31] of AnsiChar;
  TPackHeader=packed record
    Magic:packed array[0..7] of AnsiChar;
    BaseDigest,LodJsonDigest,LodBinDigest,ResultDigest:TDigestText;
    HeaderBytes,SourceOffset,SourceBytes,TailBytes:LongWord;
  end;

var Checked,Restored,ElapsedMs:LongInt;

function PrebakedWardrobeDiagnostics:TJSONObject;
begin
  Result:=TJSONObject.Create(['checked',InterlockedCompareExchange(Checked,0,0),
    'restored',InterlockedCompareExchange(Restored,0,0),
    'elapsed_ms',InterlockedCompareExchange(ElapsedMs,0,0)]);
end;

function FileDigest(const Path:string):string;
begin
  Result:=MD5Print(MD5File(UTF8Decode(Path),128*1024));
end;

function WardrobeRecipeKey(const Recipe:TJSONObject;const Revision:string):string;
var Items:TJSONArray;Item:TJSONObject;I:Integer;Key:string;
begin
  Result:='';
  if Recipe=nil then Exit;
  Items:=Recipe.Get('items',TJSONArray(nil));
  if (Items=nil) or (Items.Count=0) or (Items.Count>5) then Exit;
  Key:=Revision;
  if Recipe.Get('bareHands',False) then Key:=Key+'|'+BarePalmRevision;
  for I:=0 to Items.Count-1 do begin
    if not (Items[I] is TJSONObject) then Exit;
    Item:=TJSONObject(Items[I]);
    Key:=Key+'|'+Item.Get('slot','')+'='+Item.Get('preset','');
  end;
  Result:=MD5Print(MD5String(Key));
end;

function RestorePrebakedWardrobe(const Recipe:TJSONObject;
  const Revision,TemporaryFile:string):Boolean;
var
  Key,Base,Folder,Archive:string;
  InFile,BaseFile,OutFile:TFileStream;
  Data:TDecompressionStream;
  H:TPackHeader;
  Extra:Byte;
  Started:QWord;
begin
  Result:=False;
  Key:=WardrobeRecipeKey(Recipe,Revision);
  if Key='' then Exit;
  Base:=Recipe.Get('base','');
  Folder:=ExtractFileDir(Base);
  Archive:=IncludeTrailingPathDelimiter(ExtractFileDir(Folder))+'wardrobe-warmup'+
    PathDelim+Key+'.rwz';
  if not FileExists(Archive) then Exit;
  InterlockedIncrement(Checked);
  Started:=GetTickCount64;
  try
   try
    InFile:=TFileStream.Create(Archive,fmOpenRead or fmShareDenyWrite);
    try
      if (InFile.Size<=SizeOf(H)) or (InFile.Size>16*1024*1024) then Exit;
      InFile.ReadBuffer(H,SizeOf(H));
      if (H.Magic<>'RZWRD001') or (H.HeaderBytes<28) or
         (H.HeaderBytes>4*1024*1024) or (H.SourceOffset<28) or
         (H.SourceBytes=0) or (H.SourceBytes>96*1024*1024) or
         (H.TailBytes=0) or (H.TailBytes>16*1024*1024) then Exit;
      if (FileDigest(Base)<>H.BaseDigest) or
         (FileDigest(Folder+PathDelim+'wardrobe-lod.json')<>H.LodJsonDigest) or
         (FileDigest(Folder+PathDelim+'wardrobe-lod.bin')<>H.LodBinDigest) then Exit;
      BaseFile:=TFileStream.Create(Base,fmOpenRead or fmShareDenyWrite);
      try
        if BaseFile.Size<>Int64(H.SourceOffset)+H.SourceBytes then Exit;
        BaseFile.Position:=H.SourceOffset;
        Data:=TDecompressionStream.Create(InFile);
        try
          OutFile:=TFileStream.Create(TemporaryFile,fmCreate);
          try
            if OutFile.CopyFrom(Data,H.HeaderBytes)<>H.HeaderBytes then Exit;
            if OutFile.CopyFrom(BaseFile,H.SourceBytes)<>H.SourceBytes then Exit;
            if OutFile.CopyFrom(Data,H.TailBytes)<>H.TailBytes then Exit;
            if Data.Read(Extra,1)<>0 then Exit;
          finally OutFile.Free end;
        finally Data.Free end;
      finally BaseFile.Free end;
    finally InFile.Free end;
    Result:=FileDigest(TemporaryFile)=H.ResultDigest;
    if Result then InterlockedIncrement(Restored);
   except
    on E:Exception do Result:=False;
   end;
  finally
    InterlockedExchangeAdd(ElapsedMs,LongInt(GetTickCount64-Started));
  end;
end;

end.

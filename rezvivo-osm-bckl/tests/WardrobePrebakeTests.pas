program WardrobePrebakeTests;
{$mode objfpc}{$H+}

uses Classes,SysUtils,fpjson,jsonparser,MD5,GameWardrobePrebake;

function ReadObject(const Path:string):TJSONObject;
var Source:TFileStream;
begin
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Result:=GetJSON(Source) as TJSONObject finally Source.Free end;
end;

procedure Check(Value:Boolean;const MessageText:string);
begin if not Value then raise Exception.Create(MessageText) end;

var Stage,ResultFile,Key,Revision:string;I:Integer;List,Recipe:TJSONObject;Keys:TJSONArray;
begin
  if ParamCount<>2 then begin
    WriteLn('WardrobePrebakeTests NATIVE_BUILDER_STAGING_DIR TEMPORARY_DIR');Halt(2)
  end;
  Stage:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  ForceDirectories(ParamStr(2));
  ResultFile:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(2)))+
    'wardrobe-test-'+IntToHex(GetProcessID,8)+'.glb';
  Check(not FileExists(ResultFile),'Temporary output already exists');
  List:=ReadObject(Stage+'outfits.json');
  try
    Keys:=List.Arrays['outfits'];Revision:=List.Strings['revision'];
    Check(Keys.Count>0,'No generated outfits');
    for I:=0 to Keys.Count-1 do begin
      Key:=Keys.Strings[I];
      Recipe:=ReadObject(Stage+Key+'.wardrobe');
      try
        Check(WardrobeRecipeKey(Recipe,Revision)=Key,'Recipe identity '+Key);
        Check(not RestorePrebakedWardrobe(Recipe,Revision+'-changed',ResultFile),'Stale recipe accepted');
        Check(RestorePrebakedWardrobe(Recipe,Revision,ResultFile),'Restore failed '+Key);
        Check(MD5Match(MD5File(ResultFile),MD5File(Stage+Key+'.glb')),'Generated GLB differs '+Key);
      finally Recipe.Free end;
    end;
    WriteLn('PASS ',Keys.Count,' generated outfits');
  finally List.Free;DeleteFile(ResultFile) end;
end.

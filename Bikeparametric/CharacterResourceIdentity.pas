unit CharacterResourceIdentity;
{$mode objfpc}{$H+}
interface
uses SysUtils;
{ A change to the file invalidates all layers together. No rider profile,
  activity, account or display name belongs in the resource identity. }
function CharacterResourceStamp(const Path: string): string;
implementation
function CharacterResourceStamp(const Path: string): string;
var R: TSearchRec;
begin
  Result := Path;
  if Pos('://', Path) > 0 then Exit;
  Result := ExpandFileName(Path);
  {$ifdef MSWINDOWS}Result := LowerCase(Result);{$endif}
  if FindFirst(Path, faAnyFile, R) = 0 then
  try
    Result := Result + '|' + IntToStr(R.Size) + '|' + IntToStr(R.Time);
    {$ifdef MSWINDOWS}
    Result := Result + '|' + IntToStr(R.FindData.ftLastWriteTime.dwHighDateTime) +
      ':' + IntToStr(R.FindData.ftLastWriteTime.dwLowDateTime);
    {$endif}
  finally FindClose(R) end;
end;
end.

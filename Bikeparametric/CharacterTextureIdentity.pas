unit CharacterTextureIdentity;
{$mode objfpc}{$H+}
interface
uses SysUtils;
{ Immutable generated textures use content identities, not instance IDs.
  Keep the CPU image attached for GL context recreation. This URI is an
  in-memory cache identity and must not be serialized as an asset path. }
function CharacterTextureKey(const Format: string; Width, Height: Cardinal;
  Data: Pointer; Bytes: SizeUInt): string;
implementation
uses MD5;
function CharacterTextureKey(const Format: string; Width, Height: Cardinal;
  Data: Pointer; Bytes: SizeUInt): string;
begin
  if (Data = nil) or (Bytes = 0) then
    raise EArgumentException.Create('Empty character texture');
  Result := 'castle-internal:/character/' + Format + '/' + IntToStr(Width) +
    'x' + IntToStr(Height) + '/' + MD5Print(MD5Buffer(Data^, Bytes));
end;
end.

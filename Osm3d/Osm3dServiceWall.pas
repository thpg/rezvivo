unit Osm3dServiceWall;
{$mode objfpc}{$H+}
interface
uses Osm3dOsmData;
const
  SERVICE_NONE = 0;
  SERVICE_HOUSE = 1;
  SERVICE_GARAGE = 2;
  SERVICE_ROW = 3;
  SERVICE_DOOR = 4;
  SERVICE_METAL = 8;
  SERVICE_BASE = 65536;
  SERVICE_WIDTH_SCALE = 32;
  SERVICE_WIDTH_SHIFT = 16;
{ A windowless surface has zero vertical UV span. Reserve a negative
  integer band for such utility walls, separate from authored components.
  U remains in metres. The same positive magnitude fits the unused
  interval between face hashes and residential facade bits in bldInfo.w. }
function ServiceKind(const Tags:TOSMTags):Byte;
function ServiceCode(Kind:Byte;Span:Single):Integer;inline;
function ServiceSpan(Code:Integer):Single;inline;
function ServiceBand(V:Single):Boolean;inline;
implementation
function ServiceKind(const Tags:TOSMTags):Byte;
var K,M:string;
begin
  Result:=SERVICE_NONE;
  if (Tags.Get('building:part')<>'') or (Tags.Get('bridge:support')<>'') then Exit;
  K:=Tags.GetLower('building');
  if K='garage' then Result:=SERVICE_GARAGE
  else if K='garages' then Result:=SERVICE_ROW
  else if (K='service') or (K='industrial') or (K='shed') or (K='barn') then Result:=SERVICE_HOUSE
  else Exit;
  M:=Tags.GetLower('building:material');
  if (M='metal') or (M='steel') or
    ((M='') and ((K='shed') or (K='industrial'))) then Result:=Result or SERVICE_METAL;
end;

function ServiceCode(Kind:Byte;Span:Single):Integer;
begin
  Result:=0;
  if (Kind and 3=0) or (Span<1.90) or (Span>=127.95) then Exit;
  Result:=SERVICE_BASE+Round(Span*SERVICE_WIDTH_SCALE)*SERVICE_WIDTH_SHIFT+Kind;
end;

function ServiceSpan(Code:Integer):Single;
begin
  Result:=((Code-SERVICE_BASE) div SERVICE_WIDTH_SHIFT)/SERVICE_WIDTH_SCALE;
end;

function ServiceBand(V:Single):Boolean;
begin
  Result:=(V< -SERVICE_BASE) and (V> -2*SERVICE_BASE);
end;
end.

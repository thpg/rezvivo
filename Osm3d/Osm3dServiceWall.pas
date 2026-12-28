unit Osm3dServiceWall;
{$mode objfpc}{$H+}
interface
uses CastleVectors,Osm3dOsmData;
const
  SERVICE_NONE = 0;
  SERVICE_HOUSE = 1;
  SERVICE_GARAGE = 2;
  SERVICE_ROW = 3;
  SERVICE_DOOR = 4;
  SERVICE_METAL = 8;
  { Style bits 00, formerly unassigned, with material bit set.
    Full low nibble 8 for siding, 12 when it carries an entrance. }
  SERVICE_SIDING = 8;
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
{ Anonymous small enclosures get a scale-appropriate opaque shell.
  Do not assign a function to the OSM object. }
function CompactEnclosure(const Tags:TOSMTags;
  const Outline:array of TVector3):Boolean;
implementation
uses Math;

function CompactEnclosure(const Tags:TOSMTags;
  const Outline:array of TVector3):Boolean;
var I:Integer;K:string;X,Z,H:Double;
    Side,Across,Along,MinD,MaxD,MinA,MaxA,Area:Double;
begin
  Result:=False;
  if (Length(Outline)<4) or (Length(Outline)>12) or
     (Tags.GetLower('building')<>'yes') then Exit;
  { Named, addressed or authored volumes may be kiosks, monuments or
    part of a house. All explicit use and appearance tags take priority. }
  for I:=0 to Tags.Count-1 do begin
    K:=Tags.Keys[I];
    if (K<>'building') and (K<>'source') and (K<>'created_by') and
       (K<>'attribution') and (Copy(K,1,7)<>'source:') then Exit
  end;
  { Longest edge gives an orientation independent of ring direction.
    The area ratio also admits extra collinear OSM boundary nodes. }
  Side:=0;X:=0;Z:=0;Area:=0;
  for I:=0 to High(Outline) do begin
    Along:=Outline[(I+1) mod Length(Outline)].X-Outline[I].X;
    Across:=Outline[(I+1) mod Length(Outline)].Z-Outline[I].Z;
    Area+=(Outline[I].X-Outline[0].X)*Across-(Outline[I].Z-Outline[0].Z)*Along;
    H:=Sqr(Along)+Sqr(Across);
    if H>Side then begin Side:=H;X:=Along;Z:=Across end
  end;
  Area:=Abs(Area)*0.5;
  if (Side<0.01) or (Area<4.2) or (Area>18) then Exit;
  Side:=Sqrt(Side);X/=Side;Z/=Side;
  MinD:=0;MaxD:=0;MinA:=0;MaxA:=0;
  for I:=1 to High(Outline) do begin
    Along:=(Outline[I].X-Outline[0].X)*X+(Outline[I].Z-Outline[0].Z)*Z;
    Across:=(Outline[I].Z-Outline[0].Z)*X-(Outline[I].X-Outline[0].X)*Z;
    MinD:=Min(MinD,Along);MaxD:=Max(MaxD,Along);
    MinA:=Min(MinA,Across);MaxA:=Max(MaxA,Across)
  end;
  Along:=MaxD-MinD;Across:=MaxA-MinA;
  Result:=(Min(Along,Across)>=1.76) and (Max(Along,Across)<=5.4) and
    (Area>=0.89*Along*Across)
end;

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
  if (Result=SERVICE_HOUSE) and ((M='vinyl') or (M='vinyl_siding') or
     (M='siding') or (M='pvc')) then Exit(SERVICE_SIDING);
  if (M='metal') or (M='steel') or
    ((M='') and ((K='shed') or (K='industrial'))) then Result:=Result or SERVICE_METAL;
end;

function ServiceCode(Kind:Byte;Span:Single):Integer;
begin
  Result:=0;
  if ((Kind and 3=0) and ((Kind and not SERVICE_DOOR)<>SERVICE_SIDING))
     or (Span<1.90) or (Span>=127.95) then Exit;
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

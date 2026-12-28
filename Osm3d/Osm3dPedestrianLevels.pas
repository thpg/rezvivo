unit Osm3dPedestrianLevels;
{$mode objfpc}{$H+}

{ Distinguish indoor underground routes from outdoor walks. "layer" alone
  orders overlapping structures and does not put a path inside a building. }
interface

uses Osm3dOsmData;

type
  TWalkLevel=(wlOutdoor,wlBelow,wlEntrance);

function IndoorWalkLevel(Tags:TOSMTags):TWalkLevel;
function UnderpassLink(Tags:TOSMTags):Boolean;

implementation

uses SysUtils;

function IndoorWalkLevel(Tags:TOSMTags):TWalkLevel;
var Indoor,S:string;P,I,N,Lo,Hi:Integer;
begin
  Result:=wlOutdoor;
  if (Tags=nil) or not Tags.HasKey('indoor') then Exit;
  Indoor:=Tags.GetLower('indoor');
  if (Indoor='') or (Indoor='no') or (Indoor='false') or (Indoor='0') then Exit;
  S:=Tags.Get('level');
  if Pos('-',S)=0 then Exit;
  Lo:=MaxInt;Hi:=-MaxInt;P:=1;
  for I:=1 to Length(S)+1 do if (I>Length(S)) or (S[I]=';') then begin
    if not TryStrToInt(Trim(Copy(S,P,I-P)),N) then Exit;
    if N<Lo then Lo:=N;
    if N>Hi then Hi:=N;
    P:=I+1
  end;
  if Hi<0 then Result:=wlBelow
  else if (Lo=-1) and (Hi=0) then Result:=wlEntrance
end;

function UnderpassLink(Tags:TOSMTags):Boolean;
var Kind:string;
begin
  Result:=False;
  if (Tags=nil) or not Tags.HasKey('tunnel') or
     (Tags.GetLower('tunnel')<>'yes') then Exit;
  Kind:=Tags.GetLower('highway');
  Result:=((Kind='footway') or (Kind='corridor') or (Kind='path') or
           (Kind='pedestrian')) and (Trim(Tags.Get('level'))='-1') and
           (IndoorWalkLevel(Tags)=wlBelow)
end;
end.

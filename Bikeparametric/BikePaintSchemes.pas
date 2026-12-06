{ Curated two-colour factory paint for REZVIVO's own bicycle families.
  Stable IDs and RGB values are independent of translated captions. }
unit BikePaintSchemes;
{$mode objfpc}{$H+}
interface
uses CastleVectors, BikeFamilies;
const BikePaintSchemeCount = 3;
type
  TBikePaintScheme = record
    Id, Caption: string;
    Primary, Accent: TVector3;
  end;
function BikePaintScheme(Family:TBikeFamily;Index:Integer):TBikePaintScheme;
function BikePaintPatternFromSettings(const PatternText,LegacySchemeId:string):Integer;
implementation
uses SysUtils;
type TPaint = record Name:string; Main,Detail:LongWord end;
const Paint:array[TBikeFamily,0..2]of TPaint=(
  ((Name:'Peloton';Main:$174887;Detail:$E9EEE9),
   (Name:'Sprint';Main:$BD343D;Detail:$202D3B),
   (Name:'Glacier';Main:$DCE9E4;Detail:$167E87)),
  ((Name:'Bordeaux';Main:$702F40;Detail:$E4D3AB),
   (Name:'Riviera';Main:$337786;Detail:$F0E5C9),
   (Name:'British';Main:$254F43;Detail:$D2B16A)),
  ((Name:'Velocity';Main:$242D3C;Detail:$F0B72F),
   (Name:'Vector';Main:$DCE7EC;Detail:$D44B38),
   (Name:'Pulse';Main:$382D63;Detail:$57C9CC)),
  ((Name:'Lagoon';Main:$176C7C;Detail:$E9C481),
   (Name:'Coral';Main:$CB584B;Detail:$213F59),
   (Name:'Pacific';Main:$20395E;Detail:$A9DFDC)),
  ((Name:'Sage';Main:$60745B;Detail:$DFCEAA),
   (Name:'Terracotta';Main:$AF6347;Detail:$303F43),
   (Name:'Slate';Main:$405B6A;Detail:$DAAC70)),
  ((Name:'Signal';Main:$F0B52B;Detail:$253348),
   (Name:'Velodrome';Main:$224F78;Detail:$F1E3CB),
   (Name:'Magenta';Main:$9B3D71;Detail:$B6D9CF)),
  ((Name:'Pine';Main:$2F594C;Detail:$E9AD40),
   (Name:'Ember';Main:$C16C38;Detail:$2D3A48),
   (Name:'Alpine';Main:$5B91A3;Detail:$E4DFC9)),
  ((Name:'Basalt';Main:$35404B;Detail:$C6D76A),
   (Name:'Canyon';Main:$9C4B3F;Detail:$E7C78D),
   (Name:'Glacier trail';Main:$B2D0D4;Detail:$285970)),
  ((Name:'Mint';Main:$83ACA0;Detail:$F0E4CD),
   (Name:'Port';Main:$253C59;Detail:$D6B789),
   (Name:'Rosewood';Main:$9D686D;Detail:$E8DAC4))
);
function RGB(Value:LongWord):TVector3;
begin Result:=Vector3(((Value shr 16)and 255)/255,((Value shr 8)and 255)/255,(Value and 255)/255)end;
function BikePaintScheme(Family:TBikeFamily;Index:Integer):TBikePaintScheme;
begin
  if(Index<0)or(Index>=BikePaintSchemeCount)then raise ERangeError.Create('Invalid bicycle paint scheme');
  Result.Id:=BikeFamilySlugs[Family]+'/'+IntToStr(Index+1);
  Result.Caption:=Paint[Family,Index].Name;
  Result.Primary:=RGB(Paint[Family,Index].Main);Result.Accent:=RGB(Paint[Family,Index].Detail);
end;
function BikePaintPatternFromSettings(const PatternText,LegacySchemeId:string):Integer;
begin
  if not TryStrToInt(PatternText,Result)then begin
    { Migrate existing factory selections once; subsequent custom palette
      edits retain the explicit pattern even when the factory ID is cleared. }
    Result:=StrToIntDef(Copy(LegacySchemeId,LastDelimiter('/',LegacySchemeId)+1,MaxInt),1)-1;
  end;
  if(Result<0)or(Result>=BikePaintSchemeCount)then Result:=0;
end;
end.

{ REZVIVO-owned bicycle families. Stable IDs are independent of files, brands,
  language and handlebar component layout. No catalogue is downloaded or read. }
unit BikeFamilies;
{$mode objfpc}{$H+}
interface
uses SysUtils;
type
  TBikeFamily = (bfRoad, bfRoadAntique, bfTT, bfTriathlon, bfGravel,
    bfFixed, bfHardtail, bfFullSuspension, bfCity);
  TBikePedalKind = (bpkRoadContact, bpkMtbContact, bpkPlatform);
const
  BikeFamilySlugs: array[TBikeFamily] of string = ('road','road-antique','tt',
    'triathlon','gravel','fixed','mtb-hardtail','mtb-full-suspension','city');
  BikeFamilyCaptions: array[TBikeFamily] of string = ('Road','Road Antique','TT',
    'Triathlon','Gravel','Fixed / Track','Mountain Bike — Hardtail',
    'Mountain Bike — Full Suspension','City');
  BikeSizeNames: array[0..5] of string = ('XS','S','M','L','XL','XXL');
function BikeFamilyId(F: TBikeFamily): string;
function BikeFamilyFromId(const Id: string; out F: TBikeFamily): Boolean;
function NormalizeBikeId(const Id: string): string;
function NormalizeBikeSize(const Size: string; F: TBikeFamily): string;
function IsMountainBikePreset(const Preset: string): Boolean;
function IsFlatBikePreset(const Preset: string): Boolean;
function IsAeroBikePreset(const Preset: string): Boolean;
function IsKnownBikePreset(const Preset: string): Boolean;
{ Derived from the existing stable preset, including old MTB aliases. This is
  shared by local bicycles, bots and received configurations; no new setting. }
function BikePedalKindForPreset(const Preset: string): TBikePedalKind;
implementation
uses Math;
function BikeFamilyId(F: TBikeFamily): string;
begin Result := 'rezvivo-bike:/' + BikeFamilySlugs[F] end;
function BikeFamilyFromId(const Id: string; out F: TBikeFamily): Boolean;
var K: TBikeFamily; S: string;
begin
  S:=LowerCase(Trim(Id));
  for K:=Low(K) to High(K) do
    if (S=BikeFamilyId(K)) or (S=BikeFamilySlugs[K]) then begin F:=K;Exit(True) end;
  F:=bfRoad;Result:=False;
end;
function NormalizeBikeId(const Id: string): string;
var F: TBikeFamily; S: string;
  function Has(const Part: string): Boolean;
  begin Result:=Pos(Part,S)>0 end;
begin
  if BikeFamilyFromId(Id,F) then Exit(BikeFamilyId(F));
  { One-way legacy selection migration. Names only: never open a third-party
    geometry file, even if an old installation still contains it. }
  S:=LowerCase(Id);F:=bfRoad;
  if Has('fixed') or Has('track-') then F:=bfFixed
  else if Has('full-suspension') or Has('fuel-ex') or Has('stumpjumper') or
    Has('epic-') or Has('scalpel') or Has('supercaliber') or Has('hightower') or
    Has('spectral') or Has('spark') or Has('sb120') then F:=bfFullSuspension
  else if Has('mtb') or Has('hardtail') or Has('scale-') then F:=bfHardtail
  else if Has('triathlon') or Has('speedmax') or Has('trinity') or
    Has('speed-concept') or Has('shiv') or Has('p-series') then F:=bfTriathlon
  else if Has('time-trial') or Has('/tt') then F:=bfTT
  else if Has('gravel') or Has('grail') or Has('grizl') or Has('checkpoint') or
    Has('diverge') or Has('crux') or Has('stigmata') or Has('kanzo') or
    Has('revolt') or Has('topstone') or Has('exploro') then F:=bfGravel
  else if Has('antique') or Has('classic') then F:=bfRoadAntique
  else if Has('city') or Has('commuter') then F:=bfCity;
  Result:=BikeFamilyId(F);
end;
function NormalizeBikeSize(const Size: string; F: TBikeFamily): string;
var I: Integer; V: Double; S: string;
begin
  S:=UpperCase(Trim(Size));
  for I:=0 to High(BikeSizeNames) do if S=BikeSizeNames[I] then Exit(S);
  if S='ML' then Exit('L');if S='SM' then Exit('S');
  if S='2XL' then Exit('XXL');if S='XXS' then Exit('XS');
  { Old numeric road labels (cm or mm), or MTB seat tube inches. }
  if TryStrToFloat(S,V) then begin
    if V>100 then V:=V/10;
    if V<30 then I:=Round((V-15)/2) else I:=Round((V-48)/3);
    Exit(BikeSizeNames[EnsureRange(I,0,High(BikeSizeNames))]);
  end;
  Result:='M';
end;
function IsMountainBikePreset(const Preset: string): Boolean;
begin Result:=SameText(Preset,'mtb') or SameText(Preset,'mtb-hardtail') or
  SameText(Preset,'mtb-full-suspension') end;
function IsFlatBikePreset(const Preset: string): Boolean;
begin Result:=IsMountainBikePreset(Preset) or SameText(Preset,'city') end;
function IsAeroBikePreset(const Preset: string): Boolean;
begin Result:=SameText(Preset,'tt') or SameText(Preset,'triathlon') end;
function IsKnownBikePreset(const Preset: string): Boolean;
var F: TBikeFamily;
begin Result:=BikeFamilyFromId(Preset,F) or SameText(Preset,'mtb') end;
function BikePedalKindForPreset(const Preset: string): TBikePedalKind;
var F:TBikeFamily;
begin
  if SameText(Preset,'mtb')then Exit(bpkMtbContact);
  BikeFamilyFromId(Preset,F);
  case F of
    bfGravel,bfHardtail,bfFullSuspension:Result:=bpkMtbContact;
    bfRoadAntique,bfFixed,bfCity:Result:=bpkPlatform;
    else Result:=bpkRoadContact;
  end;
end;
end.

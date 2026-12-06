unit BikeCatalogNames;
{$mode objfpc}{$H+}
interface
function BikeBrandDisplayName(const Brand:string):string;
function BikeCatalogDisplayName(const FileName:string):string;
implementation
uses BikeFamilies;
function BikeBrandDisplayName(const Brand:string):string;
begin Result:='REZVIVO' end;
function BikeCatalogDisplayName(const FileName:string):string;
var F:TBikeFamily;
begin BikeFamilyFromId(NormalizeBikeId(FileName),F);Result:='REZVIVO '+BikeFamilyCaptions[F] end;
end.

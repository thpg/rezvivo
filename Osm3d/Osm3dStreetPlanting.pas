unit Osm3dStreetPlanting;
{$mode objfpc}{$H+}
interface
uses Osm3dGeoMath;

{ A band follows a street in travel order. Positive offset is to the
  right. Heights are visual estimates for planted trees without dimensions.
  A zero result leaves the regular species/age rules in charge. }
function StreetPlantingHeight(const LL:TLatLon;const Key:Cardinal):Single;

implementation
uses Math;

type
  TPlantingBand=record
    Lat0,Lon0,Lat1,Lon1:Double;
    Offset,Radius,H0,H1:Single;
  end;

{$I landmarks/GardenRingTrees.inc}

function BandHeight(const LL:TLatLon;const Bands:array of TPlantingBand):Single;
const North=111195.0;
var I:Integer;West,X,Z,DX,DZ,Len2,T,Side,Dist2,Best,Gap:Double;
begin
  Result:=0;Best:=1E30;
  West:=-North*Cos(DegToRad(LL.Lat));
  for I:=0 to High(Bands) do with Bands[I] do begin
    X:=(LL.Lon-Lon0)*West;Z:=(LL.Lat-Lat0)*North;
    DX:=(Lon1-Lon0)*West;DZ:=(Lat1-Lat0)*North;
    Gap:=Radius+Abs(Offset);
    if (Abs(X)>Abs(DX)+Gap) or (Abs(Z)>Abs(DZ)+Gap) then Continue;
    Len2:=DX*DX+DZ*DZ;
    if Len2<0.01 then Continue;
    T:=EnsureRange((X*DX+Z*DZ)/Len2,0.0,1.0);
    Side:=Offset/Sqrt(Len2);
    Dist2:=Sqr(X-T*DX+DZ*Side)+Sqr(Z-T*DZ-DX*Side);
    if (Dist2>Sqr(Radius)) or (Dist2>=Best) then Continue;
    Best:=Dist2;
    Result:=H0+(H1-H0)*T;
  end;
end;

function StreetPlantingHeight(const LL:TLatLon;const Key:Cardinal):Single;
var Mixed:Cardinal;
begin
  Result:=0;
  if (LL.Lat<55.724) or (LL.Lat>55.781) or
    (LL.Lon<37.566) or (LL.Lon>37.667) then Exit;
  Result:=BandHeight(LL,GardenPlanting);
  if Result<=0 then Exit;
  { Adjacent IDs often run in order along a row. Do not turn a single
    height estimate into an identical line of clipped crowns. }
  Mixed:=Key xor (Key shr 16);
  Mixed:=Mixed xor (Mixed shl 13);Mixed:=Mixed xor (Mixed shr 17);
  Mixed:=Mixed xor (Mixed shl 5);
  Result:=Result*(0.78+0.44*(Mixed and $FFFF)/65535.0);
end;

end.

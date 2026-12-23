{ One style per ride. Stable keys are used in settings and MCP, while the
  user-facing names are translated at the point of display. }
unit GameRideStyle;
{$mode objfpc}{$H+}
interface

type
  TRideVisualStyle = (rvsNatural, rvsFantasy, rvsAnime);
const
  RideStyleKeys: array[TRideVisualStyle] of String = ('natural', 'fantasy', 'anime');
  RideStyleTitles: array[TRideVisualStyle] of String = ('Natural', 'Fantasy', 'Anime');

function ReadRideStyle(const Key: String; LegacyTrip: Boolean): TRideVisualStyle;

implementation
uses SysUtils;

function ReadRideStyle(const Key: String; LegacyTrip: Boolean): TRideVisualStyle;
var Style: TRideVisualStyle;
begin
  for Style:=Low(TRideVisualStyle) to High(TRideVisualStyle) do
    if SameText(Key, RideStyleKeys[Style]) then Exit(Style);
  if LegacyTrip then Exit(rvsFantasy);
  Result:=rvsNatural;
end;

end.

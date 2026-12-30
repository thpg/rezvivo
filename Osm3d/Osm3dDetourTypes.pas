unit Osm3dDetourTypes;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
const
  { Heights are metres above the same datum as obstacle roofs. Zero
    and below-sea-level spans are valid. Unknown means keep every wall. }
  UNKNOWN_DECK_Y = -1.0e20;
type
  TRouteDeckHeights = array of Single;
  TDetourPoints = array of TVector3;
  TDetourResult = (drClear, drFound, drTargetBlocked, drUnavailable, drNoPassage);
implementation
end.

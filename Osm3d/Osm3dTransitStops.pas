unit Osm3dTransitStops;
{$mode objfpc}{$H+}
interface

uses Osm3dOsmData;

type TRoadStopKind=(rskNone,rskRoadPoint,rskPlatform);
function RoadStopKind(Tags:TOSMTags):TRoadStopKind;

implementation

function RoadStopKind(Tags:TOSMTags):TRoadStopKind;
var H,Mode,R:string;
begin
  Result:=rskNone;
  if Tags=nil then Exit;
  H:=Tags.GetLower('highway');
  Mode:=Tags.GetLower('public_transport');
  if (H<>'bus_stop') and (H<>'platform') and (Mode<>'station') and
     (Mode<>'platform') and (Mode<>'stop_position') then Exit;

  { A subway station is often mapped at the centre of its platforms,
    directly under the main road. It cannot provide or suppress a road
    shelter. A negative layer alone can also mean an open underpass. }
  if Tags.HasKeyValue('location','underground') then Exit;
  if (H<>'bus_stop') and not Tags.HasKeyValue('bus','yes') and
     not Tags.HasKeyValue('trolleybus','yes') then begin
    R:=Tags.GetLower('railway');
    if (R='station') or (R='halt') or (R='stop') or (R='platform') or
       (R='subway_entrance') or Tags.HasKeyValue('station','subway') or
       Tags.HasKeyValue('subway','yes') or Tags.HasKeyValue('train','yes') or
       Tags.HasKeyValue('light_rail','yes') or Tags.HasKeyValue('ferry','yes') then Exit;
  end;
  if (Mode='stop_position') and (H<>'bus_stop') and (H<>'platform')
    then Result:=rskRoadPoint else Result:=rskPlatform;
end;
end.

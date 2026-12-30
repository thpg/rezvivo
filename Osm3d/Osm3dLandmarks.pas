unit Osm3dLandmarks;

{ Catalogue entry points. See landmarks/README.md for placement, surface
  encoding, offline baking and the distinction between art and traffic. }

{$mode objfpc}{$H+}

{ Compile-time catalogue for hand-authored baked scenery. Adding an area does
  not add a runtime asset, main-thread callback or dependency on a server. }
interface

uses CastleVectors, Osm3dGeoMath, Osm3dGeomMesh, Osm3dStreetArchitecture,
  Osm3dArchitecture;

type TUpperWays=array of Int64;

function LookupTunnelUpperWays(Id:Int64):TUpperWays;
function LookupSpanPavement(Id:Int64):Single;
function LookupTunnelCompanion(Id:Int64):Int64;
procedure LookupTunnelFinish(Id:Int64;var Portal,Wall,Lamp:Cardinal;var Spacing:Single);
function LookupElevation(Id:Int64;const Position:TLatLon;out Profile:TStreetProfile):Boolean;
procedure EmitStreetCrown(Id:Int64;const Profile:TStreetProfile;Center:TVector3;
  Target:TMesh;out Casters:TArchCasters);

implementation

uses Math, Osm3dLandmarkMesh, Osm3dClassicalFacades;

{$I landmarks/GardenRing.inc}

function LookupTunnelUpperWays(Id:Int64):TUpperWays;
begin
  Result:=GardenRingUpperWays(Id);
end;

function LookupTunnelCompanion(Id:Int64):Int64;
begin
  Result:=GardenRingCompanion(Id);
end;

function LookupSpanPavement(Id:Int64):Single;
begin
  Result:=GardenRingPavement(Id);
end;

procedure LookupTunnelFinish(Id:Int64;var Portal,Wall,Lamp:Cardinal;var Spacing:Single);
begin
  GardenRingTunnel(Id,Portal,Wall,Lamp,Spacing);
end;

function LookupElevation(Id:Int64;const Position:TLatLon;out Profile:TStreetProfile):Boolean;
begin
  Profile:=Default(TStreetProfile);
  if (Position.Lat>=55.720) and (Position.Lat<=55.785) and
     (Position.Lon>=37.57) and (Position.Lon<=37.675) then
    GardenRingElevation(Id,Profile);
  Result:=Profile.Style<>0;
end;

procedure EmitStreetCrown(Id:Int64;const Profile:TStreetProfile;Center:TVector3;
  Target:TMesh;out Casters:TArchCasters);
var Tower:TStreetCrown;
begin
  Tower.Init(Target,Profile,Center);
  GardenRingCrown(Id,Tower);
  Casters:=Tower.Casters;
end;

end.

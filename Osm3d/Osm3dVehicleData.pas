unit Osm3dVehicleData;
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses CastleVectors;
const
  TRAFFIC_KNOWN = 1;
  TRAFFIC_MOTOR = 2;
  TRAFFIC_FORWARD = 4;
  TRAFFIC_BACKWARD = 8;
  TRAFFIC_LEFT_HAND = 16;
  TRAFFIC_SIGNAL_A = 32;
  TRAFFIC_SIGNAL_B = 64;
  TRAFFIC_STOP_A = 128;
  TRAFFIC_STOP_B = 256;
  TRAFFIC_BRIDGE = 512;
  TRAFFIC_TUNNEL = 1024;
  TRAFFIC_ROUNDABOUT = 2048;
  TRAFFIC_HEIGHT_VALID = 4096;
  VEHICLE_PARKED_ROADSIDE = 1;
  VEHICLE_PARKED_GRID = 2;
  VEHICLE_GRID_REVERSED = 4;
  PARKING_BAY_WIDTH = 2.8;
  PARKING_ROW_STEP = 11.5;
  TRAFFIC_NO_BUS = 8192;
  TRAFFIC_NO_HGV = 16384;
  TRAFFIC_YIELD_A = 32768;
  TRAFFIC_YIELD_B = 65536;
  TRAFFIC_PRIORITY = 131072;
  TRAFFIC_RULES_VALID = 262144;
  TRAFFIC_ALL_FLAGS = 524287;
  VEHICLE_PASSENGER_COUNT = 10;
  VEHICLE_MODEL_COUNT = 20;
  VEHICLE_COLOR_COUNT = 12;
type
  { Optional road attributes. Zero flags means old/unknown data, never permission
    to put motor traffic on a footway. Node IDs describe connectivity; Layer is
    an ordering tag, not an elevation offset. Heights are absolute world metres. }
  TTrafficRoadInfo = packed record
    NodeA,NodeB:Int64;
    Flags:LongWord;
    Layer:LongInt;
    ForwardLanes,BackwardLanes:Word;
    SpeedLimit,Y0,Y1:Single;
  end;
  { Built-in catalogue IDs avoid unpublished per-tile model dependencies. The
    render catalogue can replace a template without rewriting map placements.
    Yaw is about +Y, front is local +Z; pitch/roll follow wheel ground contact. }
  TTileVehicle = packed record
    Position:TVector3;
    Yaw,Pitch,Roll:Single;
    ModelId,ColorId,Seed,Flags:LongWord;
    SourceId:Int64;
  end;
  TTileVehicles = array of TTileVehicle;
function TrafficRight(const Forward:TVector3):TVector3;inline;
function MotorRoad(const Info:TTrafficRoadInfo):Boolean;inline;
function TrafficApproachPriority(const Info:TTrafficRoadInfo;Reverse:Boolean):Integer;
function VehicleDimensions(ModelId:LongWord):TVector3;
function VehicleAsset(ModelId:LongWord):string;
function SelectPassengerVehicle(Seed:LongWord):LongWord;
function SelectTrafficVehicle(Seed:LongWord):LongWord;
function VehicleFitsRoad(ModelId:LongWord;const Info:TTrafficRoadInfo;Width:Single):Boolean;
function VehiclePaint(ColorId:LongWord):TVector3;
function VehicleHash(Value:QWord):LongWord;inline;
function ParkingOffset(Seed:LongWord;out Reverse:Boolean):TVector3;
implementation
function TrafficRight(const Forward:TVector3):TVector3;inline;
begin
  { OSM projection is west-positive X and north-positive Z. }
  Result:=Vector3(-Forward.Z,0,Forward.X);
end;
function MotorRoad(const Info:TTrafficRoadInfo):Boolean;inline;
begin
  Result:=((Info.Flags and (TRAFFIC_KNOWN or TRAFFIC_MOTOR))=
    (TRAFFIC_KNOWN or TRAFFIC_MOTOR))and
    ((Info.Flags and (TRAFFIC_FORWARD or TRAFFIC_BACKWARD))<>0);
end;
function TrafficApproachPriority(const Info:TTrafficRoadInfo;Reverse:Boolean):Integer;
var YieldMask:LongWord;
begin
  YieldMask:=TRAFFIC_STOP_B or TRAFFIC_YIELD_B;
  if Reverse then YieldMask:=TRAFFIC_STOP_A or TRAFFIC_YIELD_A;
  if(Info.Flags and YieldMask)<>0 then Exit(-1);
  if(Info.Flags and(TRAFFIC_PRIORITY or TRAFFIC_ROUNDABOUT))<>0 then Exit(1);
  Result:=0;
end;
function VehicleDimensions(ModelId:LongWord):TVector3;
begin
  { Authored pack scale, normalized feet-on-ground templates. Includes mirrors.
    IDs are stable: compact/coupe/hatchback/minivan/offroad/pickup/sedan/sport/suv/wagon. }
  case ModelId mod VEHICLE_MODEL_COUNT of
    0:Result:=Vector3(1.607,1.315,3.257);
    1:Result:=Vector3(1.884,1.278,4.239);
    2:Result:=Vector3(1.741,1.352,3.956);
    3:Result:=Vector3(1.868,1.763,4.609);
    4:Result:=Vector3(1.960,1.570,3.939);
    5:Result:=Vector3(2.068,1.698,5.180);
    6:Result:=Vector3(1.942,1.342,4.359);
    7:Result:=Vector3(1.768,1.040,3.912);
    8:Result:=Vector3(2.068,1.733,4.611);
    9:Result:=Vector3(1.950,1.380,4.383);
    10:Result:=Vector3(2.535,2.516,9.951);
    11:Result:=Vector3(2.186,1.978,5.343);
    12:Result:=Vector3(1.999,1.504,5.085);
    13:Result:=Vector3(2.618,2.831,7.653);
    14:Result:=Vector3(2.376,2.394,6.941);
    15:Result:=Vector3(2.234,2.194,5.274);
    16:Result:=Vector3(2.552,2.670,7.908);
    17:Result:=Vector3(2.590,2.574,6.896);
    18:Result:=Vector3(2.590,2.933,8.354);
    else Result:=Vector3(1.999,1.878,5.172);
  end;
end;
function VehicleAsset(ModelId:LongWord):string;
const Names:array[0..VEHICLE_MODEL_COUNT-1]of string=(
  'compact','coupe','hatchback','minivan','offroad','pickup','sedan','sport','suv','wagon',
  'citybus','postvan','taxi','garbage_truck','towtruck','road_service_truck',
  'school_bus','ambulance','fire_truck','police_sedan');
begin
  ModelId:=ModelId mod VEHICLE_MODEL_COUNT;
  Result:='castle-data:/Osm3d/resources/vehicles/';
  if ModelId<VEHICLE_PASSENGER_COUNT then Result:=Result+'passenger_pack/'
  else Result:=Result+'civil_service_pack/';
  Result:=Result+Names[ModelId]+'.glb';
end;
function SelectPassengerVehicle(Seed:LongWord):LongWord;
begin
  { The caller uses the low digits of the seed for occupancy and service
    classes. Draw the body type independently, for ordinary urban traffic. }
  case VehicleHash(Seed xor $9B9D37AD) mod 100 of
    0..17: Result:=0;   { compact }
    18..21:Result:=1;   { coupe }
    22..38:Result:=2;   { hatchback }
    39..47:Result:=3;   { minivan }
    48..52:Result:=4;   { off-road }
    53..56:Result:=5;   { pickup }
    57..78:Result:=6;   { sedan }
    79:    Result:=7;   { sports }
    80..91:Result:=8;   { SUV }
    else   Result:=9;   { wagon }
  end;
end;
function SelectTrafficVehicle(Seed:LongWord):LongWord;
begin
  case Seed mod 100 of
    0..3:Result:=10; 4..8:Result:=11; 9..16,20,40,60,80:Result:=12;
    17:Result:=13;18:Result:=14;19:Result:=15;
    else Result:=SelectPassengerVehicle(Seed);
  end;
end;
function VehicleFitsRoad(ModelId:LongWord;const Info:TTrafficRoadInfo;Width:Single):Boolean;
var D:TVector3;Lanes:Integer;Heavy,Bus:Boolean;
begin
  D:=VehicleDimensions(ModelId);Lanes:=Info.ForwardLanes+Info.BackwardLanes;
  Heavy:=(D.Z>6)or(ModelId in [13,14,15,18]);Bus:=ModelId in [10,16];
  Result:=MotorRoad(Info)and(Lanes>0);
  if not Result then Exit;
  if Heavy then begin
    Result:=(Width/Lanes>=D.X+0.55)and
      ((Info.Flags and(TRAFFIC_BRIDGE or TRAFFIC_TUNNEL))=0);
    if Bus then Result:=Result and((Info.Flags and TRAFFIC_NO_BUS)=0)
    else Result:=Result and((Info.Flags and TRAFFIC_NO_HGV)=0);
  end else Result:=Width/Lanes>=D.X+0.2;
end;
function VehiclePaint(ColorId:LongWord):TVector3;
const Colors:array[0..VEHICLE_COLOR_COUNT-1]of LongWord=(
  $ECEAE3,$BCC1C3,$4B5056,$23262A,$224669,$7A2529,
  $7B858B,$D5D1C3,$34554C,$385F89,$A7A49B,$9B8247);
var C:LongWord;
begin
  C:=Colors[ColorId mod VEHICLE_COLOR_COUNT];
  Result:=Vector3(((C shr 16)and 255)/255,((C shr 8)and 255)/255,(C and 255)/255);
end;
function VehicleHash(Value:QWord):LongWord;inline;
begin
  Value:=Value xor(Value shr 30);Value:=Value*QWord($BF58476D1CE4E5B9);
  Value:=Value xor(Value shr 27);Value:=Value*QWord($94D049BB133111EB);
  Result:=LongWord(Value xor(Value shr 31));
end;
{ Local offsets across, along and around the normal of a generated bay.
  Keep them reproducible so the road worker can recover the undeformed grid
  directly from a cached placement, without storing a second parking mesh. }
function ParkingOffset(Seed:LongWord;out Reverse:Boolean):TVector3;
var J:LongWord;
begin
  J:=VehicleHash(Seed xor $5EFC2149);
  Result.X:=((J and 255)-127.5)*0.00084;
  Result.Y:=(((J shr 8) and 255)-127.5)*0.00133;
  Result.Z:=(((J shr 16) and 255)-127.5)*0.00017;
  Reverse:=(J shr 24)<82;
end;

end.

unit Osm3dRoadTraffic;
{$mode objfpc}{$H+}
interface
uses Osm3dOsmData,Osm3dVehicleData;
function ParseRoadTraffic(Tags:TOSMTags;ForwardLanes,BackwardLanes:Integer;
  DefaultLeftHand:Boolean=False):TTrafficRoadInfo;
procedure SetTrafficEndpoints(var Info:TTrafficRoadInfo;A,B:TOSMNode;Y0,Y1:Single);
function DatasetLeftHandTraffic(Data:TOSMDataset):Boolean;
implementation
uses SysUtils,Math;
function DatasetLeftHandTraffic(Data:TOSMDataset):Boolean;
var R:TOSMRelation;
begin
  Result:=False;if Data=nil then Exit;
  for R in Data.Relations.Values do
    if(R.Tags.Get('admin_level')='2')and(R.Tags.GetLower('driving_side')='left')then Exit(True);
end;
function AllowedAccess(const V:string):Boolean;
begin Result:=(V='')or(V='yes')or(V='designated')or(V='permissive') end;
function ParseRoadTraffic(Tags:TOSMTags;ForwardLanes,BackwardLanes:Integer;
  DefaultLeftHand:Boolean):TTrafficRoadInfo;
var H,V,S:string;Allowed:Boolean;Speed:Double;Fmt:TFormatSettings;
begin
  Result:=Default(TTrafficRoadInfo);if Tags=nil then Exit;
  Result.Flags:=TRAFFIC_KNOWN or TRAFFIC_RULES_VALID;H:=Tags.GetLower('highway');
  Allowed:=(H='motorway')or(H='motorway_link')or(H='trunk')or(H='trunk_link')or
    (H='primary')or(H='primary_link')or(H='secondary')or(H='secondary_link')or
    (H='tertiary')or(H='tertiary_link')or(H='residential')or(H='unclassified')or
    (H='living_street')or(H='service')or(H='road');
  V:=Tags.GetLower('motorcar');if V='' then V:=Tags.GetLower('motor_vehicle');
  if V='' then V:=Tags.GetLower('vehicle');if V='' then V:=Tags.GetLower('access');
  if not AllowedAccess(V)then Allowed:=False;
  if(Tags.GetLower('motorcar')='yes')or((Tags.GetLower('motorcar')='')and
    (Tags.GetLower('motor_vehicle')='yes'))then Allowed:=True;
  if(Tags.Get('access:conditional')<>'')or(Tags.Get('motorcar:conditional')<>'')or
    (Tags.Get('motor_vehicle:conditional')<>'')or(Tags.Get('vehicle:conditional')<>'')then Allowed:=False;
  if(H='construction')or(H='proposed')or(Tags.GetLower('area')='yes')then Allowed:=False;
  if Allowed then Result.Flags:=Result.Flags or TRAFFIC_MOTOR;
  { Heavy vehicles use conservative eligibility when conditional or dimensional
    restrictions cannot be resolved. No invented clearance below bridges. }
  if not AllowedAccess(Tags.GetLower('bus')) or(Tags.Get('bus:conditional')<>'')or
    (H='service')or(H='living_street')then Result.Flags:=Result.Flags or TRAFFIC_NO_BUS;
  if not AllowedAccess(Tags.GetLower('hgv')) or(Tags.Get('hgv:conditional')<>'')or
    (H='service')or(H='living_street')then Result.Flags:=Result.Flags or TRAFFIC_NO_HGV;
  if(Tags.Get('maxweight')<>'')or(Tags.Get('maxheight')<>'')or(Tags.Get('maxwidth')<>'')or
    (Tags.Get('maxlength')<>'')or(Tags.Get('maxaxleload')<>'')then
    Result.Flags:=Result.Flags or TRAFFIC_NO_BUS or TRAFFIC_NO_HGV;
  Result.Layer:=EnsureRange(StrToIntDef(Tags.Get('layer'),0),-100,100);
  Result.ForwardLanes:=EnsureRange(ForwardLanes,0,8);
  Result.BackwardLanes:=EnsureRange(BackwardLanes,0,8);
  V:=Tags.GetLower('oneway');
  if(V='reversible')or(V='alternating')then Result.Flags:=Result.Flags and not TRAFFIC_MOTOR;
  if V='' then if(H='motorway')or(Tags.GetLower('junction')='roundabout')then V:='yes';
  if(V='-1')or(V='reverse')then begin
    Result.Flags:=Result.Flags or TRAFFIC_BACKWARD;
    Result.BackwardLanes:=Max(1,Max(Result.BackwardLanes,Result.ForwardLanes));Result.ForwardLanes:=0;
  end else if(V='yes')or(V='1')or(V='true')then begin
    Result.Flags:=Result.Flags or TRAFFIC_FORWARD;
    Result.ForwardLanes:=Max(1,Max(Result.BackwardLanes,Result.ForwardLanes));Result.BackwardLanes:=0;
  end else begin
    Result.Flags:=Result.Flags or TRAFFIC_FORWARD or TRAFFIC_BACKWARD;
    Result.ForwardLanes:=Max(1,Result.ForwardLanes);Result.BackwardLanes:=Max(1,Result.BackwardLanes);
  end;
  V:=Tags.GetLower('driving_side');
  if(V='left')or((V='')and DefaultLeftHand)then Result.Flags:=Result.Flags or TRAFFIC_LEFT_HAND;
  V:=Tags.GetLower('bridge');if(V<>'')and(V<>'no')then Result.Flags:=Result.Flags or TRAFFIC_BRIDGE;
  V:=Tags.GetLower('tunnel');if(V<>'')and(V<>'no')then Result.Flags:=Result.Flags or TRAFFIC_TUNNEL;
  if Tags.GetLower('junction')='roundabout' then Result.Flags:=Result.Flags or TRAFFIC_ROUNDABOUT;
  V:=Tags.GetLower('priority_road');
  if(V='yes')or(V='designated')then Result.Flags:=Result.Flags or TRAFFIC_PRIORITY;
  Speed:=50;if(H='service')then Speed:=20 else if H='living_street' then Speed:=7
  else if H='residential' then Speed:=30 else if H='trunk' then Speed:=90
  else if H='motorway' then Speed:=110;
  V:=Trim(Tags.GetLower('maxspeed'));S:=V;
  if Pos('mph',S)>0 then S:=Trim(Copy(S,1,Pos('mph',S)-1));
  Fmt:=DefaultFormatSettings;Fmt.DecimalSeparator:='.';
  if(S<>'')and TryStrToFloat(S,Speed,Fmt)then begin
    if Pos('mph',V)>0 then Speed:=Speed*1.609344;
  end else begin
    Speed:=50;if H='service' then Speed:=20 else if H='living_street' then Speed:=7
    else if H='residential' then Speed:=30 else if H='trunk' then Speed:=90
    else if H='motorway' then Speed:=110;
  end;
  if IsNan(Speed)or IsInfinite(Speed)then Speed:=30;
  Result.SpeedLimit:=EnsureRange(Speed,3,130)/3.6;
end;
procedure SetTrafficEndpoints(var Info:TTrafficRoadInfo;A,B:TOSMNode;Y0,Y1:Single);
  procedure FlagsFor(N:TOSMNode;AtStart:Boolean);
  var V,D:string;F:LongWord;
  begin
    if N=nil then Exit;V:=N.Tags.GetLower('highway');D:=N.Tags.GetLower('traffic_signals:direction');
    if D='' then D:=N.Tags.GetLower('direction');F:=0;
    if(V='traffic_signals')and((D='')or(D='both')or(AtStart and(D='backward'))or
      (not AtStart and(D='forward')))then
      if AtStart then F:=TRAFFIC_SIGNAL_A else F:=TRAFFIC_SIGNAL_B;
    if((V='stop')or(V='give_way'))and((D='')or(D='both')or
      (AtStart and(D='backward'))or(not AtStart and(D='forward')))then begin
      if V='stop' then begin
        if AtStart then F:=F or TRAFFIC_STOP_A else F:=F or TRAFFIC_STOP_B;
      end else if AtStart then F:=F or TRAFFIC_YIELD_A else F:=F or TRAFFIC_YIELD_B;
    end;
    Info.Flags:=Info.Flags or F;
  end;
begin
  Info.Flags:=Info.Flags and not(TRAFFIC_SIGNAL_A or TRAFFIC_SIGNAL_B or TRAFFIC_STOP_A or TRAFFIC_STOP_B or
    TRAFFIC_YIELD_A or TRAFFIC_YIELD_B);
  Info.NodeA:=0;Info.NodeB:=0;
  if A<>nil then Info.NodeA:=A.Id;if B<>nil then Info.NodeB:=B.Id;
  Info.Y0:=Y0;Info.Y1:=Y1;FlagsFor(A,True);FlagsFor(B,False);
end;
end.

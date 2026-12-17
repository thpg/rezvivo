unit Osm3dDeckClearance;
{$mode objfpc}{$H+}
interface
uses Osm3dGeoMath, Osm3dTileX3D, Osm3dMapUtils;

type
  TDeckSegments = record
    Items: TTileRoadSegArray;
    Count: Integer;
  end;

{ Computed in the snap worker, from the same world-frame road sidecars
  on both cache paths. Only the derived ride widths are modified. }
procedure CollectDeckSegment(var List: TDeckSegments; const S: TTileRoadSeg);
function LimitDeckRideWidths(const List: TDeckSegments; Projection: TLocalProjection;
  const Ride: TRouteLatLonArray; const Sources: TRouteSourceArray;
  const Ways: TRouteWayIdArray; var Widths: TRouteWidthArray): Integer;

implementation
uses Math, CastleVectors, Osm3dVehicleData;

procedure CollectDeckSegment(var List: TDeckSegments; const S: TTileRoadSeg);
begin
  if not S.IsBridge or (S.WayId=0) or (S.Width<=0) then Exit;
  if (S.Traffic.Flags and (TRAFFIC_KNOWN or TRAFFIC_BRIDGE or TRAFFIC_TUNNEL)) <>
     (TRAFFIC_KNOWN or TRAFFIC_BRIDGE) then Exit;
  if List.Count=Length(List.Items) then
    SetLength(List.Items,Max(16,2*List.Count));
  List.Items[List.Count]:=S;
  Inc(List.Count)
end;

{ Some parallel footbridges have their centreline on the outer edge
  of the road deck. Reserve the full width of the footbridge, including
  the part extending above the traffic lanes. Reject cross streets,
  stacked levels, unknown access, and separated parallel spans. }
function ClearWidth(const Road, Walk: TTileRoadSeg): Single;
var DX,DZ,L,X,Z,D0,D1,T0,T1,Lo,Hi,A,B,Inset,H: Single;
begin
  Result:=0;
  if (Walk.WayId=Road.WayId) or ((Walk.Traffic.Flags and TRAFFIC_MOTOR)<>0)
    or (Walk.Traffic.Layer<>Road.Traffic.Layer)
    or (Walk.Width>4) or (Walk.Width>=Road.Width*0.6) then Exit;
  DX:=Road.X1-Road.X0; DZ:=Road.Z1-Road.Z0;
  L:=Hypot(DX,DZ);
  if L<0.5 then Exit;
  DX:=DX/L; DZ:=DZ/L;
  X:=Walk.X0-Road.X0; Z:=Walk.Z0-Road.Z0;
  T0:=X*DX+Z*DZ; D0:=X*DZ-Z*DX;
  X:=Walk.X1-Road.X0; Z:=Walk.Z1-Road.Z0;
  T1:=X*DX+Z*DZ; D1:=X*DZ-Z*DX;
  if (Abs(D1-D0)>Abs(T1-T0)*0.12) or (D0*D1<=0) then Exit;
  Lo:=Max(0.0,Min(T0,T1)); Hi:=Min(L,Max(T0,T1));
  if Hi-Lo<Min(1.0,L*0.75) then Exit;
  if ((Walk.Traffic.Flags and Road.Traffic.Flags and TRAFFIC_HEIGHT_VALID)<>0) then
  begin
    H:=(Lo+Hi)*0.5;
    A:=Road.Traffic.Y0+(Road.Traffic.Y1-Road.Traffic.Y0)*H/L;
    B:=Walk.Traffic.Y0+(Walk.Traffic.Y1-Walk.Traffic.Y0)*(H-T0)/(T1-T0);
    if Abs(A-B)>1.4 then Exit
  end;
  A:=D0+(D1-D0)*(Lo-T0)/(T1-T0);
  B:=D0+(D1-D0)*(Hi-T0)/(T1-T0);
  Inset:=Min(Abs(A),Abs(B))-Walk.Width*0.5;
  if (Inset>=Road.Width*0.5-0.025) or (Inset<Road.Width*0.30) then Exit;
  { The lane manager adds its own handlebar margin. Its corridor is
    symmetric, so both directions use the same smaller clearance. }
  Result:=2*Inset
end;

function LimitDeckRideWidths(const List: TDeckSegments; Projection: TLocalProjection;
  const Ride: TRouteLatLonArray; const Sources: TRouteSourceArray;
  const Ways: TRouteWayIdArray; var Widths: TRouteWidthArray): Integer;
const
  { OSM centre lines end short of the actual bearing. Cover its full
    extension, then taper in metres rather than in recorded GPS samples. }
  Support = 14.0;
  Taper = 18.0;
var I,J,K,N,M: Integer; W,Limit,Along,DX,DZ,L: Single;
  Road: TTileRoadSeg; P: TVector3; Original: TRouteWidthArray;
  procedure Restrict(Start,Direction: Integer);
  var H,Prev: Integer; Distance,T,Target: Single;
  begin
    Distance:=0; H:=Start; Prev:=H;
    while (H>=0) and (H<Length(Ride)) do
    begin
      if H<>Prev then Distance+=Ride[H].DistanceTo(Ride[Prev]);
      if Distance>=Support+Taper then Break;
      T:=Max(0.0,(Distance-Support)/Taper);
      Target:=Limit+(Original[H]-Limit)*T*T*(3-2*T);
      if (Original[H]>Limit) and (Target<Widths[H]) then
      begin
        if Widths[H]=Original[H] then Inc(Result);
        Widths[H]:=Target
      end;
      Prev:=H; Inc(H,Direction)
    end
  end;
begin
  Result:=0;
  if (List.Count<2) or (Length(Ride)<>Length(Widths)) or
     (Length(Ride)<>Length(Sources)) or (Length(Ways)=0) then Exit;
  Original:=nil;
  for I:=0 to List.Count-1 do
  begin
    Road:=List.Items[I];
    if not MotorRoad(Road.Traffic) then Continue;
    Limit:=Road.Width;
    for J:=0 to List.Count-1 do
    begin
      W:=ClearWidth(Road,List.Items[J]);
      if W>0 then Limit:=Min(Limit,W)
    end;
    if Limit>=Road.Width then Continue;
    DX:=Road.X1-Road.X0; DZ:=Road.Z1-Road.Z0; L:=Hypot(DX,DZ);
    DX:=DX/L; DZ:=DZ/L;
    for K:=0 to High(Ride) do
    begin
      N:=Floor(Sources[K]); M:=Ceil(Sources[K]);
      if (N<0) or (M>High(Ways)) then Continue;
      if (Ways[N]<>Road.WayId) and (Ways[M]<>Road.WayId) then Continue;
      P:=Projection.Project(Ride[K]); P.X-=Road.X0; P.Z-=Road.Z0;
      Along:=P.X*DX+P.Z*DZ;
      if (Along< -1) or (Along>L+1) or (Abs(P.X*DZ-P.Z*DX)>2) then Continue;
      if Original=nil then Original:=Copy(Widths);
      Restrict(K,-1); Restrict(K,1)
    end
  end
end;

end.

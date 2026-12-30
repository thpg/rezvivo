unit Osm3dDeckClearance;
{$mode objfpc}{$H+}
interface
uses Osm3dGeoMath, Osm3dTileX3D, Osm3dMapUtils, Osm3dDetourTypes;

type
  TDeckSegments = record
    Items: TTileRoadSegArray;
    Count: Integer;
  end;

{ Computed in the snap worker, from the same world-frame road sidecars
  on both cache paths. Only the derived ride widths are modified. }
procedure CollectDeckSegment(var List: TDeckSegments; const S: TTileRoadSeg);
procedure CollectTunnelSegment(var List: TDeckSegments; const S: TTileRoadSeg);
function MatchDeckHeights(const List: TDeckSegments; Projection: TLocalProjection;
  const Centers: TRouteLatLonArray; const Ways: TRouteWayIdArray): TRouteDeckHeights;
function LimitDeckRideWidths(const List: TDeckSegments; Projection: TLocalProjection;
  const Ride: TRouteLatLonArray; const Sources: TRouteSourceArray;
  const Ways: TRouteWayIdArray; var Widths: TRouteWidthArray): Integer;

function LimitTunnelRideWidths(const List: TDeckSegments; Projection: TLocalProjection;
  const Ride: TRouteLatLonArray; const Sources: TRouteSourceArray;
  const Ways: TRouteWayIdArray; var Widths: TRouteWidthArray;
  out Walled: TRouteWalledVerge): Integer;

implementation
uses Math, Generics.Collections, CastleVectors, Osm3dVehicleData, Osm3dRoadSurface;

procedure AppendSegment(var List: TDeckSegments; const S: TTileRoadSeg);
begin
  if List.Count=Length(List.Items) then
    SetLength(List.Items,Max(16,2*List.Count));
  List.Items[List.Count]:=S;
  Inc(List.Count)
end;

procedure CollectDeckSegment(var List: TDeckSegments; const S: TTileRoadSeg);
begin
  if not S.IsBridge or (S.WayId=0) or (S.Width<=0) then Exit;
  if (S.Traffic.Flags and (TRAFFIC_KNOWN or TRAFFIC_BRIDGE or TRAFFIC_TUNNEL)) <>
     (TRAFFIC_KNOWN or TRAFFIC_BRIDGE) then Exit;
  AppendSegment(List,S)
end;

procedure CollectTunnelSegment(var List: TDeckSegments; const S: TTileRoadSeg);
begin
  if (S.WayId=0) or (S.Width<TUNNEL_LINING_MIN_WIDTH) or not MotorRoad(S.Traffic) or
    ((S.Traffic.Flags and (TRAFFIC_TUNNEL or TRAFFIC_BRIDGE))<>TRAFFIC_TUNNEL) then Exit;
  AppendSegment(List,S)
end;

function MatchDeckHeights(const List: TDeckSegments; Projection: TLocalProjection;
  const Centers: TRouteLatLonArray; const Ways: TRouteWayIdArray): TRouteDeckHeights;
type THeads = specialize TDictionary<Int64,Integer>;
var Heads: THeads; Next: array of Integer; I,J: Integer; P:TVector3;
  DX,DZ,L2,X,Z,T,D2,Best,Y: Single;
begin
  Result:=nil;
  if (List.Count=0) or (Length(Centers)<>Length(Ways)) then Exit;
  { Index by the way selected by the snapper. An overpass in a nearby
    cell or on a crossing road must never exempt a street-level rider. }
  Heads:=THeads.Create;
  try
    SetLength(Next,List.Count);
    for I:=0 to List.Count-1 do
    with List.Items[I] do
    begin
      if (Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0 then Continue;
      if IsNan(Traffic.Y0) or IsNan(Traffic.Y1) or
        IsInfinite(Traffic.Y0) or IsInfinite(Traffic.Y1) then Continue;
      if not Heads.TryGetValue(WayId,Next[I]) then Next[I]:=-1;
      Heads.AddOrSetValue(WayId,I)
    end;
    if Heads.Count=0 then Exit;
    SetLength(Result,Length(Centers));
    for I:=0 to High(Centers) do
    begin
      Result[I]:=UNKNOWN_DECK_Y;
      if not Heads.TryGetValue(Ways[I],J) then Continue;
      P:=Projection.Project(Centers[I]);
      Best:=Sqr(0.75);
      while J>=0 do
      begin
        with List.Items[J] do
        begin
          X:=P.X-X0; Z:=P.Z-Z0; DX:=X1-X0; DZ:=Z1-Z0;
          L2:=DX*DX+DZ*DZ;
          if L2>0.0001 then
          begin
            T:=EnsureRange((X*DX+Z*DZ)/L2,0.0,1.0);
            D2:=Sqr(X-T*DX)+Sqr(Z-T*DZ);
            Y:=Traffic.Y0+T*(Traffic.Y1-Traffic.Y0);
            if (D2<Best) or ((D2=Best) and (Y<Result[I])) then
            begin
              Result[I]:=Y;
              Best:=D2
            end
          end
        end;
        J:=Next[J]
      end
    end
  finally Heads.Free end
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

{ Use the selected way, as for deck clearance. A parallel frontage road or
  an overpass in the same XZ cell must retain its full usable width. }
function LimitTunnelRideWidths(const List: TDeckSegments; Projection: TLocalProjection;
  const Ride: TRouteLatLonArray; const Sources: TRouteSourceArray;
  const Ways: TRouteWayIdArray; var Widths: TRouteWidthArray;
  out Walled: TRouteWalledVerge): Integer;
type THeads = specialize TDictionary<Int64,Integer>;
const
  { The outer wall is up to 47 cm inside the nominal edge. Allow another
    43 cm for convergence of centre line and chord on the bends. The
    lane manager then reserves its normal handlebar clearance. }
  Allowance = TUNNEL_WALL_TOE + TUNNEL_WALL_BATTER + 0.43;
  Taper = 28.0;
  Run = TUNNEL_WALL_RUN + Taper;
var
  Heads:THeads; Next:array of Integer;
  Gap:array of Single;
  Axis:array of TVector3;
  I,N,M:Integer; P:TVector3; T,Target:Single;
  function InBore(Way:Int64; out Direction:TVector3):Boolean;
  var J:Integer; X,Z,DX,DZ,U,L2:Single;
  begin
    Result:=False;
    if not Heads.TryGetValue(Way,J) then Exit;
    while J>=0 do begin
      with List.Items[J] do begin
        X:=P.X-X0; Z:=P.Z-Z0; DX:=X1-X0; DZ:=Z1-Z0;
        L2:=DX*DX+DZ*DZ;
        if L2>0.01 then begin
          U:=EnsureRange((X*DX+Z*DZ)/L2,0.0,1.0);
          if Sqr(X-U*DX)+Sqr(Z-U*DZ)<=Sqr(2.0) then begin
            Direction:=Vector3(DX,0,DZ)/Sqrt(L2);
            Exit(True)
          end
        end
      end;
      J:=Next[J]
    end
  end;
  { Walk the actual path in both directions. Keep a single envelope
    over adjacent bores and duplicate halo segments. Stop propagation
    at sharp turns away from the access ramp. }
  procedure Sweep(First,Step:Integer);
  var J,K:Integer; A,B,D,Previous:TVector3; L,Dist:Single;
  begin
    Dist:=Run; Previous:=TVector3.Zero;
    J:=First;
    while (J>=0) and (J<Length(Ride)) do begin
      K:=J-Step;
      if Gap[J]=0 then begin Dist:=0; Previous:=Axis[J] end
      else if Dist<Run then begin
        A:=Projection.Project(Ride[K]); B:=Projection.Project(Ride[J]);
        D:=B-A; L:=D.Length;
        if L>0.01 then begin
          { Way direction is independent of route direction. }
          if Abs(TVector3.DotProduct(Previous,D))<0.74*L then
            Dist:=Max(TUNNEL_WALL_RUN,Dist);
          Previous:=D/L
        end;
        Dist+=L;
        Gap[J]:=Min(Gap[J],Dist)
      end;
      Inc(J,Step)
    end
  end;
begin
  Result:=0;
  Walled:=nil;
  if (List.Count=0) or (Length(Ride)<>Length(Widths)) or
    (Length(Ride)<>Length(Sources)) or (Length(Ways)=0) then Exit;
  Heads:=THeads.Create;
  try
    SetLength(Next,List.Count);
    for I:=0 to List.Count-1 do with List.Items[I] do begin
      if not Heads.TryGetValue(WayId,Next[I]) then Next[I]:=-1;
      Heads.AddOrSetValue(WayId,I)
    end;
    SetLength(Gap,Length(Ride)); SetLength(Axis,Length(Ride));
    for I:=0 to High(Ride) do begin
      Gap[I]:=Run;
      N:=Floor(Sources[I]); M:=Ceil(Sources[I]);
      if (N<0) or (M>High(Ways)) then Continue;
      P:=Projection.Project(Ride[I]);
      if InBore(Ways[N],Axis[I]) or ((M<>N) and InBore(Ways[M],Axis[I])) then Gap[I]:=0
    end
  finally Heads.Free end;
  Sweep(0,1); Sweep(High(Ride),-1);
  for I:=0 to High(Ride) do begin
    if Gap[I]>=Run then Continue;
    { The strip reserved for the wall is not a pedestrian shoulder.
      Keep this independent of any previous narrowing of the same road. }
    if Walled=nil then SetLength(Walled,Length(Ride));
    Walled[I]:=True;
    if Widths[I]<=3.8 then Continue;
    T:=EnsureRange((Run-Gap[I])/Taper,0.0,1.0);
    Target:=Max(3.8,Widths[I]-2*Allowance*T*T*(3-2*T));
    if Target<Widths[I] then begin Widths[I]:=Target; Inc(Result) end
  end
end;


end.

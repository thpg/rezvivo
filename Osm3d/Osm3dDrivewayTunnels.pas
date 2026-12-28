unit Osm3dDrivewayTunnels;

{$mode objfpc}{$H+}
{ A narrow covered driveway may join a wide street just beyond the
  mapped mouth. The grade belongs on the driveway. Measuring the ramp
  up to the street centre would put half the climb in a through lane. }
interface

uses Osm3dGeoMath,Osm3dGeomBridges,Osm3dGeomRoads,Osm3dGeomTerrain,Osm3dOsmData;

procedure FitDrivewayTunnel(var S:TBridgeSpec;Way:TOSMWay;Dataset:TOSMDataset;
  const Roads:TRoadCenterlineSegArray;Terrain:TTerrainSampler;Projection:TLocalProjection);

implementation

uses Math,Osm3dVehicleData,Osm3dOsmTagUtils;

function SurfaceJoin(const Roads:TRoadCenterlineSegArray;Node:Int64;DriveWidth:Single;Dataset:TOSMDataset;
  out Point:TXZ;out Run:Double):Boolean;
const SearchM=48.0;
var I,Pass,Edge,Prev:Integer;AtA:Boolean;DX,DZ,Len,Distance,Side,Half,Gap:Double;
    Incoming:TXZ;Next:Int64;Way:TOSMWay;
begin
  Result:=False;Run:=0;Distance:=0;Prev:=-1;Next:=0;
  if Node<=0 then Exit;
  Incoming:=Default(TXZ);
  for Pass:=0 to 11 do begin
    Edge:=-1;Gap:=SearchM;
    for I:=0 to High(Roads) do with Roads[I] do begin
      if (I=Prev) or IsBridge or
        ((Traffic.NodeA<>Node) and (Traffic.NodeB<>Node)) then Continue;
      { A service driveway closed to simulated traffic is still a road.
        Follow it without granting access to passing cars. }
      if (Traffic.Flags and TRAFFIC_MOTOR)=0 then begin
        Way:=Dataset.FindWay(WayId);
        if (Way=nil) or (Way.Tags.GetLower('highway')<>'service') then Continue
      end;
      AtA:=Traffic.NodeA=Node;
      DX:=X1-X0;DZ:=Z1-Z0;Len:=Hypot(DX,DZ);if Len<0.001 then Continue;
      if Prev>=0 then begin
        Side:=Abs(Incoming.X*DZ-Incoming.Z*DX)/Len;
        if (Side>0.35) and (Roads[I].Width>=DriveWidth*1.35) then begin
          Half:=Roads[I].Width*0.5;
          Gap:=Min(Gap,Max(0.0,Distance-Half/Side));
          if AtA then begin Point.X:=X0;Point.Z:=Z0 end
          else begin Point.X:=X1;Point.Z:=Z1 end;
          Continue
        end
      end;
      if Edge<>-1 then begin Edge:=-2;Continue end;
      Edge:=I;
      if AtA then Next:=Traffic.NodeB else Next:=Traffic.NodeA
    end;
    if Gap<SearchM then begin Run:=Gap;Exit(True) end;
    if (Edge<0) or (Next<=0) or (Next=Node) then Exit;
    with Roads[Edge] do begin
      if Roads[Edge].Width>DriveWidth*1.5 then Exit;
      DX:=X1-X0;DZ:=Z1-Z0;Len:=Hypot(DX,DZ);
      Distance+=Len;if Distance>SearchM then Exit;
      Incoming.X:=DX/Len;Incoming.Z:=DZ/Len
    end;
    Prev:=Edge;Node:=Next
  end
end;

procedure FitDrivewaySections(var S:TBridgeSpec);
var I:Integer;NX,NZ,Radius,Before,After,Projection:Double;
begin
  { Offsetting the unit bisector by a half width alone pinches the
    passage in a corner. The floor, lining and cut share the same rows.
    Limit the mitre to 38% of the shorter adjoining chord to keep the
    inner edge of successive sections in the right order. }
  with S do begin
    SetLength(Sections,Length(Center));
    for I:=0 to High(Center) do begin
      PerpAt(Center,I,NX,NZ);Radius:=Width*0.5;
      if (I>0) and (I<High(Center)) then begin
        Before:=Hypot(Center[I].X-Center[I-1].X,Center[I].Z-Center[I-1].Z);
        After:=Hypot(Center[I+1].X-Center[I].X,Center[I+1].Z-Center[I].Z);
        if Before>0.01 then begin
          Projection:=(NX*(Center[I].Z-Center[I-1].Z)-NZ*(Center[I].X-Center[I-1].X))/Before;
          if Projection>0.55 then Radius:=Min(Radius/Projection,
            Hypot(Radius,0.38*Min(Before,After)))
        end
      end;
      Sections[I].Positive.X:=Center[I].X+NX*Radius;
      Sections[I].Positive.Z:=Center[I].Z+NZ*Radius;
      Sections[I].Negative.X:=Center[I].X-NX*Radius;
      Sections[I].Negative.Z:=Center[I].Z-NZ*Radius
    end
  end
end;

procedure FitDrivewayTunnel(var S:TBridgeSpec;Way:TOSMWay;Dataset:TOSMDataset;
  const Roads:TRoadCenterlineSegArray;Terrain:TTerrainSampler;Projection:TLocalProjection);
const Slope=0.2;Spacing=8.0;
var I,J,K,N,E:Integer;D,T,Len,Total,Limit,H,Height:Double;
    Access,Service:string;P:TXZ;Ends:array[0..1] of Double;
    C:TXZArray;Y:TSingleArray;Fit:Boolean;

  function PassengerClearance:Boolean;
  var Heavy,Bus,Lanes,Physical:string;
  begin
    Result:=False;
    Heavy:=Way.Tags.GetLower('hgv');Bus:=Way.Tags.GetLower('bus');
    Lanes:=Way.Tags.Get('lanes');
    if ((Heavy<>'') and (Heavy<>'no')) or ((Bus<>'') and (Bus<>'no')) or
      ((Lanes<>'') and (Lanes<>'1')) then Exit;
    Limit:=ParseOSMMeters(Way.Tags.Get('maxheight'));
    if (Limit>3.5) or ((Limit<=0) and (Way.Tags.Get('maxheight')<>'')) then Exit;
    Physical:=Way.Tags.Get('maxheight:physical');
    if Physical<>'' then begin
      Limit:=ParseOSMMeters(Physical);
      { A measured opening takes precedence over an assumed passenger
        height. Do not invent space above a posted physical limit. }
      if (Limit<2.0) or (Limit>3.75) then Exit
    end else Limit:=Max(2.2,Limit+0.25);
    Result:=True
  end;
begin
  if (Way=nil) or (Dataset=nil) or (S.Width>5.2) or (Length(Roads)=0) or (Terrain=nil) or
     (Projection=nil) or (Length(S.Center)<2) or (Length(S.CenterY)<>Length(S.Center)) or
     (Length(S.Sections)>0) or (S.Width<=0) or
     S.TunnelJoint[0] or S.TunnelJoint[1] then Exit;
  if (Way.Tags.GetLower('highway')<>'service') or (Way.Tags.GetLower('oneway')<>'yes') then Exit;
  Service:=Way.Tags.GetLower('service');Access:=Way.Tags.GetLower('access');
  if (Service<>'parking_aisle') and ((Service<>'driveway') or
     ((Access<>'customers') and (Access<>'private'))) then Exit;
  if not PassengerClearance then Exit;
  Total:=0;N:=1;
  for I:=1 to High(S.Center) do begin
    Len:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    Total+=Len;Inc(N,Max(1,Trunc(Len/Spacing)))
  end;
  if (Total<16) or (Total>350) then Exit;
  Fit:=False;
  for E:=0 to 1 do begin
    Ends[E]:=S.CenterY[High(S.Center)*E];
    if not SurfaceJoin(Roads,S.EndNodes[E],S.Width,Dataset,P,D) then Continue;
    H:=Terrain.SampleAtXZ(Projection,P.X,P.Z)-Min(0.12*D,0.07*D+0.20);
    if H<=Ends[E]+0.5 then Continue;
    Ends[E]:=H;Fit:=True
  end;
  if not Fit then Exit;
  { Passenger cars only. Leave room for an explicitly taller vehicle.
    Fit a continuous slope inside the mapped covered ramp, retaining the
    low part of the bore. Extra cross sections do not alter the OSM path. }
  S.TunnelHeadroom:=Limit;
  SetLength(C,N);SetLength(Y,N);D:=0;K:=0;
  C[0]:=S.Center[0];Y[0]:=Max(Ends[0],Ends[1]-Slope*Total);
  for I:=1 to High(S.Center) do begin
    Len:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    { Leave room for the mitre inside a tight bend. Offsetting very
      short inserted chords would put them behind the preceding corner. }
    N:=Max(1,Trunc(Len/Spacing));
    for J:=1 to N do begin
      Inc(K);T:=J/N;
      C[K].X:=S.Center[I-1].X+T*(S.Center[I].X-S.Center[I-1].X);
      C[K].Z:=S.Center[I-1].Z+T*(S.Center[I].Z-S.Center[I-1].Z);
      Height:=S.CenterY[I-1]+T*(S.CenterY[I]-S.CenterY[I-1]);
      Y[K]:=Max(Height,Max(Ends[0]-Slope*(D+T*Len),Ends[1]-Slope*(Total-D-T*Len)))
    end;
    D+=Len
  end;
  S.Center:=C;S.CenterY:=Y;
  FitDrivewaySections(S)
end;

end.

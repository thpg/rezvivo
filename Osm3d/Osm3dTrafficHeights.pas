unit Osm3dTrafficHeights;
{$mode objfpc}{$H+}
interface
uses Osm3dGeomRoads,Osm3dGeomBridges,Osm3dGeomTerrain,Osm3dGeoMath,
  Osm3dGroundSurfaceQuery;
procedure ResolveTrafficHeights(var Roads:TRoadCenterlineSegArray;
  const Bridges,Tunnels:TBridgeSpecArray;Sampler:TTerrainSampler;
  Projection:TLocalProjection;Surface:TGroundSurfaceQuery);
implementation
uses Math,Osm3dVehicleData,Osm3dGenerationProgress;
procedure ResolveTrafficHeights(var Roads:TRoadCenterlineSegArray;
  const Bridges,Tunnels:TBridgeSpecArray;Sampler:TTerrainSampler;
  Projection:TLocalProjection;Surface:TGroundSurfaceQuery);
var I:Integer;A,B:Single;
  function Profile(const Specs:TBridgeSpecArray;Way:Int64;X,Z:Single;out Y:Single):Boolean;
  var S,J:Integer;DX,DZ,L,T,D,Best:Double;
  begin
    Result:=False;Best:=1e30;
    for S:=0 to High(Specs)do if Specs[S].WayId=Way then
      for J:=0 to High(Specs[S].Center)-1 do begin
        if Length(Specs[S].CenterY)<>Length(Specs[S].Center)then Continue;
        DX:=Specs[S].Center[J+1].X-Specs[S].Center[J].X;
        DZ:=Specs[S].Center[J+1].Z-Specs[S].Center[J].Z;L:=DX*DX+DZ*DZ;
        if L<0.0001 then Continue;
        T:=EnsureRange(((X-Specs[S].Center[J].X)*DX+(Z-Specs[S].Center[J].Z)*DZ)/L,0,1);
        D:=Sqr(X-Specs[S].Center[J].X-DX*T)+Sqr(Z-Specs[S].Center[J].Z-DZ*T);
        if(D<Best)and(D<Sqr(Specs[S].Width+5))then begin
          Best:=D;Y:=Specs[S].CenterY[J]*(1-T)+Specs[S].CenterY[J+1]*T;Result:=True;
        end;
      end;
  end;
  function Height(const R:TRoadCenterlineSeg;X,Z:Single;out Y:Single):Boolean;
  var Hit:TSurfaceHit;Ref:Single;
  begin
    if R.IsBridge then Exit(Profile(Bridges,R.WayId,X,Z,Y)or Profile(Tunnels,R.WayId,X,Z,Y));
    Result:=False;if(Surface=nil)or(Sampler=nil)then Exit;
    Ref:=Sampler.SampleAtXZ(Projection,X,Z);
    if Surface.Sample(X,Z,Hit,False,Ref)and(Abs(Hit.Position.Y-Ref)<12)then begin
      Y:=Hit.Position.Y;Result:=True;
    end;
  end;
begin
  for I:=0 to High(Roads)do begin
    if(I and 255)=0 then CheckGenerationCancelled;
    Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags and not TRAFFIC_HEIGHT_VALID;
    if Height(Roads[I],Roads[I].X0,Roads[I].Z0,A)and
      Height(Roads[I],Roads[I].X1,Roads[I].Z1,B)then begin
      Roads[I].Traffic.Y0:=A;Roads[I].Traffic.Y1:=B;
      Roads[I].Traffic.Flags:=Roads[I].Traffic.Flags or TRAFFIC_HEIGHT_VALID;
    end;
  end;
end;
end.

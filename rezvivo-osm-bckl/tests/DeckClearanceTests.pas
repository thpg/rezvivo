program DeckClearanceTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dTileX3D, Osm3dTileBinary,
  Osm3dMapUtils, Osm3dVehicleData, Osm3dDeckClearance;
var Tests: Integer;
procedure Check(Ok: Boolean; const Msg: String);
begin
  Inc(Tests);
  if not Ok then raise Exception.Create(Msg)
end;

procedure Verify(const Road, Walk: TTileRoadSeg; Active: Boolean);
const Last=120;
var L: TDeckSegments; P: TLocalProjection; O: TLatLon;
  Ride: TRouteLatLonArray; Source: TRouteSourceArray;
  Ways: TRouteWayIdArray; Widths: TRouteWidthArray;
  Direction,I,N: Integer; DX,DZ,Len,T: Single;
begin
  O.Lat:=59.755079; O.Lon:=60.039932;
  P:=TLocalProjection.Create(O,WorldScaleLatBand(O.Lat));
  try
    DX:=Road.X1-Road.X0; DZ:=Road.Z1-Road.Z0;
    Len:=Hypot(DX,DZ); DX:=DX/Len; DZ:=DZ/Len;
    SetLength(Ride,Last+1); SetLength(Source,Last+1);
    SetLength(Ways,Last+1); SetLength(Widths,Last+1);
    for Direction:=-1 to 1 do if Direction<>0 then
    begin
      L:=Default(TDeckSegments);
      if Direction=1 then CollectDeckSegment(L,Road);
      CollectDeckSegment(L,Walk);
      if Direction<0 then CollectDeckSegment(L,Road);
      for I:=0 to Last do
      begin
        T:=(I-Last div 2)*Direction+Len*0.5;
        Ride[I]:=P.Unproject(Road.X0+T*DX,Road.Z0+T*DZ);
        Source[I]:=I; Widths[I]:=Road.Width; Ways[I]:=789;
        if (T>0) and (T<Len) then Ways[I]:=Road.WayId
      end;
      N:=LimitDeckRideWidths(L,P,Ride,Source,Ways,Widths);
      Check((N>0)=Active,'wrong deck classification');
      for I:=0 to Last do
      begin
        Check(Widths[I]<=Road.Width,'corridor grew');
        if I>0 then Check(Abs(Widths[I]-Widths[I-1])<0.26,'width discontinuity');
        if not Active or (I=0) or (I=Last) then Check(Widths[I]=Road.Width,'unrelated width');
        if Active and (Abs(I-60)<Len*0.5+10) then
          Check((Widths[I]>11.5) and (Widths[I]<12.55),'missing clear edge')
      end;
      for I:=0 to Last do begin Widths[I]:=Road.Width; Ways[I]:=999 end;
      Check(LimitDeckRideWidths(L,P,Ride,Source,Ways,Widths)=0,'road underneath changed')
    end
  finally P.Free end
end;

procedure VerifyTunnel;
const Last=250; Center=125;
var L:TDeckSegments; Tunnel,Other:TTileRoadSeg; P:TLocalProjection; O:TLatLon;
  Ride:TRouteLatLonArray; Sources:TRouteSourceArray;
  Ways:TRouteWayIdArray; Widths:TRouteWidthArray;
  Walled:TRouteWalledVerge;
  Direction,I,N,Mode:Integer; X,Dist:Single;
begin
  O.Lat:=55.755; O.Lon:=37.62;
  P:=TLocalProjection.Create(O,WorldScaleLatBand(O.Lat));
  try
    Tunnel:=Default(TTileRoadSeg);
    Tunnel.IsBridge:=True; Tunnel.Width:=10.5; Tunnel.WayId:=1001;
    Tunnel.X0:=-40; Tunnel.X1:=40;
    Tunnel.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_TUNNEL;
    L:=Default(TDeckSegments);
    Other:=Tunnel; Other.Width:=5; CollectTunnelSegment(L,Other);
    Other:=Tunnel; Other.Traffic.Flags:=Other.Traffic.Flags and not TRAFFIC_MOTOR;
    CollectTunnelSegment(L,Other);
    Other:=Tunnel; Other.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_BRIDGE;
    CollectTunnelSegment(L,Other);
    CollectDeckSegment(L,Tunnel);
    Check(L.Count=0,'misclassified bore, footpath or bridge');
    CollectTunnelSegment(L,Tunnel); CollectTunnelSegment(L,Tunnel);
    Check(L.Count=2,'missing tagged tunnel');
    SetLength(Ride,Last+1); SetLength(Sources,Last+1);
    SetLength(Ways,Last+1); SetLength(Widths,Last+1);
    for Mode:=0 to 4 do
    for Direction:=-1 to 1 do if Direction<>0 then begin
      for I:=0 to Last do begin
        X:=Direction*(I-Center)*2.0;
        if Mode=2 then Ride[I]:=P.Unproject(X,9)
        else Ride[I]:=P.Unproject(X,0);
        if Mode=3 then Widths[I]:=3.1 else Widths[I]:=Tunnel.Width;
        Sources[I]:=I; Ways[I]:=999;
        if (Abs(X)<=40) and (Mode<>1) then Ways[I]:=Tunnel.WayId;
        if Mode=4 then begin
          if X>=0 then Ride[I]:=P.Unproject(0,X);
          if X>0 then Ways[I]:=998
        end
      end;
      Sources[Center-1]:=Center-0.8;
      N:=LimitTunnelRideWidths(L,P,Ride,Sources,Ways,Widths,Walled);
      if Mode in [1,2] then Check(Walled=nil,'spurious retaining wall')
      else begin
        Check(Length(Walled)=Length(Widths),'missing verge metadata');
        Check(Walled[Center] and not Walled[0] and not Walled[Last],'incorrect verge range');
        if Mode<>3 then for I:=0 to Last do
          Check(Walled[I]=(Widths[I]<10.5),'mismatched verge and clearance')
      end;
      if Mode in [1,2,3] then begin
        Check(N=0,'overpass, parallel or narrow way restricted'); Continue
      end;
      Check(N>0,'missing tunnel envelope');
      for I:=0 to Last do begin
        X:=Direction*(I-Center)*2.0; Dist:=Abs(X);
        Check((Widths[I]<=10.5) and (Widths[I]>=8.69),'stacking halo reserves');
        if (Dist>232) or ((Mode=4) and (X>33)) then Check(Widths[I]=10.5,Format('width not restored mode=%d dir=%d x=%.1f w=%.3f',[Mode,Direction,X,Widths[I]]));
        if (Dist<195) and ((Mode=0) or (X<=0)) then Check(Abs(Widths[I]-8.7)<0.01,'lining clearance');
        if I>0 then Check(Abs(Widths[I]-Widths[I-1])<0.21,'sudden move on ramp')
      end
    end
  finally P.Free end
end;

var Road,Walk,Other: TTileRoadSeg; Model: TTileModel; I: Integer;
begin
  VerifyTunnel;
  Road:=Default(TTileRoadSeg); Road.X1:=42; Road.Width:=14.5;
  Road.WayId:=11; Road.IsBridge:=True; Road.Traffic.Layer:=1;
  Road.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_FORWARD or TRAFFIC_BACKWARD or
    TRAFFIC_MOTOR or TRAFFIC_BRIDGE or TRAFFIC_HEIGHT_VALID;
  Walk:=Road; Walk.WayId:=12; Walk.Width:=2.2;
  Walk.Traffic.Flags:=Walk.Traffic.Flags and not TRAFFIC_MOTOR;
  Walk.Z0:=7.25; Walk.Z1:=7.25; Walk.X0:=42; Walk.X1:=0;
  Verify(Road,Walk,True);
  Other:=Walk; Other.Z0:=9; Other.Z1:=9; Verify(Road,Other,False);
  Other:=Walk; Other.Traffic.Layer:=2; Verify(Road,Other,False);
  Other:=Walk; Other.Traffic.Flags:=0; Verify(Road,Other,False);
  Other:=Walk; Other.Traffic.Flags:=Road.Traffic.Flags; Verify(Road,Other,False);
  Other:=Walk; Other.Traffic.Y0:=5; Other.Traffic.Y1:=5; Verify(Road,Other,False);
  Other:=Walk; Other.Z0:=-7.25; Verify(Road,Other,False);
  Other:=Walk; Other.X0:=90; Other.X1:=45; Verify(Road,Other,False);
  if ParamCount>0 then
  begin
    Road.WayId:=0; Walk.WayId:=0;
    Model:=TTileBinary.LoadFile(ParamStr(1));
    try
      for I:=0 to Model.RoadSegCount-1 do
        case Model.RoadSegs[I].WayId of
          67142936: Road:=Model.RoadSegs[I];
          1063208611: Walk:=Model.RoadSegs[I];
        end;
      Check((Road.WayId>0) and (Walk.WayId>0),'missing Turya decks');
      Verify(Road,Walk,True)
    finally Model.Free end
  end;
  Writeln('PASS DeckClearanceTests checks=',Tests)
end.

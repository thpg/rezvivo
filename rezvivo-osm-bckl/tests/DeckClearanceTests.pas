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

var Road,Walk,Other: TTileRoadSeg; Model: TTileModel; I: Integer;
begin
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

program YardPavingTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dOsmData, Osm3dGeomTerrain,
  Osm3dYardPaving,Osm3dGeomRoads,Osm3dVehicleData,Osm3dCarveGround,Osm3dCarveLattice;
var Data:TOSMDataset;Proj:TLocalProjection;Roads:TRoadCenterlineSegArray;
    Paving,Entries:TLatRingBag;Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
function Area(Id:Integer;X,Z,W,H:Single;Reverse:Boolean):TOSMWay;
var I,J:Integer;
begin
  Result:=TOSMWay.Create(Id);Data.AddWay(Result);SetLength(Result.NodeRefs,5);
  for I:=0 to 3 do begin
    if Reverse then J:=3-I else J:=I;
    Result.NodeRefs[I]:=Id*10+J;
    Data.AddNode(TOSMNode.Create(Id*10+J,Proj.Unproject(X+Ord(J in [1,2])*W,Z+Ord(J>1)*H)));
  end;
  Result.NodeRefs[4]:=Result.NodeRefs[0];
end;
procedure Fence(X,Z:Single);
var W:TOSMWay;
begin
  W:=TOSMWay.Create(10000);Data.AddWay(W);SetLength(W.NodeRefs,2);
  W.Tags.Add('barrier','fence');W.NodeRefs[0]:=11111;W.NodeRefs[1]:=11112;
  Data.AddNode(TOSMNode.Create(11111,Proj.Unproject(X,Z-14)));
  Data.AddNode(TOSMNode.Create(11112,Proj.Unproject(X,Z+14)));
end;
procedure Run;
begin
  Paving:=Default(TLatRingBag);Entries:=Default(TLatRingBag);
  AppendYardPaving(Data,Proj,nil,Roads,nil,Paving,Entries);
end;
procedure TestPairs;
var V,I:Integer;Lo,Hi:Single;
begin
  for V:=0 to 4 do begin
    Data:=TOSMDataset.Create;
    try
      Roads:=nil;
      Area(1,0,0,57,6,Odd(V)).Tags.Add('building','garages');
      Area(2,1,12+Ord(V=2)*9,55,6,V=1).Tags.Add('building','garages');
      if V=3 then Fence(20,7);
      if V=4 then begin Data.AddNode(TOSMNode.Create(10000,Proj.Unproject(20,8)));
        Data.FindNode(10000).Tags.Add('natural','tree') end;
      Run;
      Check(Entries.N=0,'driveway through a garage');
    Check(Paving.N=Ord(V<2),'paired court variant '+IntToStr(V));
      if V<2 then begin
        Lo:=1e9;Hi:=-1e9;
        for I:=0 to High(Paving.Rings[0]) do begin
          Lo:=Min(Lo,LatToWorld(Paving.Rings[0][I].Z));Hi:=Max(Hi,LatToWorld(Paving.Rings[0][I].Z));
        end;
        Check((Abs(Lo-6)<0.06)and(Abs(Hi-12)<0.06),'paving crosses a wall');
      end;
    finally Data.Free end;
  end;
end;
procedure TestMouth;
var V,I:Integer;W:TOSMWay;
begin
  for V:=0 to 8 do begin
    Data:=TOSMDataset.Create;
    try
      W:=Area(1,0,0,62,38,False);
      W.Tags.Add('amenity','parking');W.Tags.Add('parking','surface');
      if V=2 then W.Tags.Add('access','private');
      W:=TOSMWay.Create(10);Data.AddWay(W);
      W.Tags.Add('highway','service');
      if V<>3 then W.Tags.Add('service','parking_aisle');
      Roads:=nil;SetLength(Roads,1);
      with Roads[0] do begin
        Width:=4.6;X0:=-23;X1:=-8;Z0:=8.55;Z1:=8.55;WayId:=10;
        Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
        if V=4 then IsBridge:=True;
        if V>=7 then begin
          Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_FORWARD or TRAFFIC_BACKWARD;
          if V=7 then W.Tags.Add('motor_vehicle','destination')
          else W.Tags.Add('motor_vehicle','no');
        end;
        if V=5 then X1:=-1.9;
        if V=6 then X1:=7;
      end;
      if V=1 then Fence(-4,8);
      Run;
      Check(Paving.N=0,'curb across a vehicle entrance');
    Check(Entries.N=Ord(V in [0,7]),'parking entrance variant '+IntToStr(V));
      if V=0 then for I:=0 to High(Entries.Rings[0]) do
        Check(Abs(LatToWorld(Entries.Rings[0][I].Z)-8.55)<2.78,'mouth across parked car');
    finally Data.Free end;
  end;
end;
procedure TestFrames;
var L:TIntCaptureLayer;P,Q,R:TVector2;
begin
  L.InvUV:=0.1;
  SetLength(L.Rings,1,4);
  L.Rings[0][0]:=LatPoint(220,100);L.Rings[0][1]:=LatPoint(223,104);
  L.Rings[0][2]:=LatPoint(219,107);L.Rings[0][3]:=LatPoint(216,103);
  CapturePanelAxes(L);
  SetLength(L.Rings[0],0);
  P:=PanelUV(L,220,100); Q:=PanelUV(L,223,104); R:=PanelUV(L,216,103);
  Check((Abs(P.Y-Q.Y)<0.001)and(Abs(Q.X-P.X-0.5)<0.001),'apron rotation lost');
  Check((Abs(P.X-R.X)<0.001)and(Abs(R.Y-P.Y-0.5)<0.001),'unequal metric scale');
  Q:=PanelUV(L,0,50);
  Check((Abs(Q.X)<0.001)and(Abs(Q.Y-5)<0.001),'outside apron mapping changed');
end;
begin
  TestFrames;
  Proj:=TLocalProjection.Create(TLatLon.Make(55.76,37.42));
  try TestPairs;TestMouth;WriteLn('PASS court boundaries, barriers and lanes ',Checks)
  finally Proj.Free end;
end.

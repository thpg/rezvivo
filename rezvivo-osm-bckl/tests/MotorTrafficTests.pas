program MotorTrafficTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dOsmData,
  Osm3dTileX3D,Osm3dTileBinary,Osm3dVehicleData,Osm3dRoadTraffic,Osm3dTravelRoads,GameMotorRoads,
  GameTrafficCollision,GamePhysicsCommon,Osm3dAccessoryAtlas;
var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
function Road(X0,Z0,X1,Z1:Single;NA,NB:Int64):TTravelRoad;
begin
  Result:=Default(TTravelRoad);Result.A:=Vector3(X0,0,Z0);Result.B:=Vector3(X1,0,Z1);
  Result.Width:=8;Result.WayId:=NA;
  Result.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_HEIGHT_VALID;
  Result.Traffic.NodeA:=NA;Result.Traffic.NodeB:=NB;
  Result.Traffic.ForwardLanes:=2;Result.Traffic.SpeedLimit:=15;
end;
procedure Parser;
var T:TOSMTags;R:TTrafficRoadInfo;A,B:TOSMNode;LL:TLatLon;
begin
  T:=TOSMTags.Create;LL:=Default(TLatLon);A:=TOSMNode.Create(17,LL);B:=TOSMNode.Create(18,LL);
  try
    T.Add('highway','primary');T.Add('oneway','-1');T.Add('maxspeed','30 mph');
    R:=ParseRoadTraffic(T,1,1);Check(MotorRoad(R),'primary motor permission');
    Check((R.Flags and TRAFFIC_FORWARD)=0,'reverse one-way forward forbidden');
    Check((R.Flags and TRAFFIC_BACKWARD)<>0,'reverse one-way backward permitted');
    Check(Abs(R.SpeedLimit-13.4112)<0.001,'mph conversion');
    A.Tags.Add('highway','stop');B.Tags.Add('highway','traffic_signals');
    SetTrafficEndpoints(R,A,B,3,4);
    Check((R.NodeA=17)and(R.NodeB=18),'endpoint identities');
    Check((R.Flags and TRAFFIC_STOP_A)<>0,'stop endpoint');
    Check((R.Flags and TRAFFIC_SIGNAL_B)<>0,'signal endpoint');
    SetTrafficEndpoints(R,nil,nil,0,0);
    Check((R.NodeA=0)and(R.NodeB=0)and((R.Flags and
      (TRAFFIC_STOP_A or TRAFFIC_SIGNAL_B))=0),'reused endpoints clear old flags');
    T.Add('motor_vehicle','yes');T.Add('motorcar','no');
    R:=ParseRoadTraffic(T,1,1);Check(not MotorRoad(R),'specific motorcar restriction wins');
  finally B.Free;A.Free;T.Free end;
  T:=TOSMTags.Create;
  try T.Add('highway','cycleway');R:=ParseRoadTraffic(T,1,1);
    Check(not MotorRoad(R),'cycleway is not motor road');
  finally T.Free end;
  T:=TOSMTags.Create;
  try T.Add('highway','residential');T.Add('access:conditional','yes @ (Mo-Fr)');
    R:=ParseRoadTraffic(T,1,1);Check(not MotorRoad(R),'unresolved conditional access rejected');
  finally T.Free end;
end;
procedure RuleMetadata;
var T:TOSMTags;R:TTrafficRoadInfo;A,B:TOSMNode;LL:TLatLon;M,Loaded:TTileModel;Seg:TTileRoadSeg;FileName:string;
begin
 T:=TOSMTags.Create;LL:=Default(TLatLon);A:=TOSMNode.Create(1,LL);B:=TOSMNode.Create(2,LL);
 try
  T.Add('highway','residential');T.Add('priority_road','designated');
  R:=ParseRoadTraffic(T,1,1);
  Check((R.Flags and TRAFFIC_RULES_VALID)<>0,'new traffic rules marked valid');
  Check((R.Flags and TRAFFIC_PRIORITY)<>0,'explicit priority road');
  A.Tags.Add('highway','stop');B.Tags.Add('highway','give_way');SetTrafficEndpoints(R,A,B,0,0);
  Check((R.Flags and TRAFFIC_STOP_A)<>0,'STOP A preserved');
  Check((R.Flags and TRAFFIC_YIELD_A)=0,'STOP not YIELD');
  Check((R.Flags and TRAFFIC_YIELD_B)<>0,'give_way maps to YIELD B');
  Check((R.Flags and TRAFFIC_STOP_B)=0,'give_way not mandatory STOP');
  Check(TrafficApproachPriority(R,False)=-1,'forward approach yields at B');
  Check(TrafficApproachPriority(R,True)=-1,'reverse approach stops at A');
  SetTrafficEndpoints(R,nil,nil,0,0);
  Check((R.Flags and (TRAFFIC_STOP_A or TRAFFIC_STOP_B or TRAFFIC_YIELD_A or TRAFFIC_YIELD_B))=0,'endpoint reuse clears stop/yield');
  Check(TrafficApproachPriority(R,False)=1,'priority restored without approach sign');
 finally B.Free;A.Free;T.Free end;
 M:=TTileModel.Create;
 try
  Seg:=Default(TTileRoadSeg);Seg.X1:=20;Seg.Width:=8;
  Seg.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_BACKWARD or TRAFFIC_RULES_VALID or TRAFFIC_PRIORITY or TRAFFIC_YIELD_A or TRAFFIC_YIELD_B or TRAFFIC_STOP_A;
  Seg.Traffic.SpeedLimit:=10;Seg.Traffic.ForwardLanes:=1;Seg.Traffic.BackwardLanes:=1;
  M.AddRoadSeg(Seg);FileName:=GetEnvironmentVariable('TEMP')+PathDelim+'REZVIVO-traffic-rules-roundtrip.o3dt';
  TTileBinary.SaveFile(FileName,M);Loaded:=TTileBinary.LoadFile(FileName,[tblRoads]);
  try Check((Loaded.RoadSegCount=1)and(Loaded.RoadSegs[0].Traffic.Flags=Seg.Traffic.Flags),'binary new high-bit rules roundtrip')finally Loaded.Free end;
 finally M.Free end;
 Writeln('PASS STOP/YIELD separation, approach direction, priority, rules marker and binary roundtrip');
end;
procedure Catalogue;
var I:Integer;D:TVector3;R:TTrafficRoadInfo;Base:TTravelRoad;
begin
  Base:=Road(0,0,100,0,1,2);R:=Base.Traffic;
  for I:=0 to VEHICLE_MODEL_COUNT-1 do begin
    D:=VehicleDimensions(I);Check((D.X>1)and(D.X<4)and(D.Y>0.5)and(D.Y<5)and(D.Z>2)and(D.Z<15),'catalogue dimensions '+IntToStr(I));
    Check(ExtractFileExt(VehicleAsset(I))='.glb','catalogue resource '+IntToStr(I));
    Check(not VehicleFitsRoad(I,R,2),'narrow road rejected '+IntToStr(I));
    Check(VehicleFitsRoad(I,R,12),'wide road accepted '+IntToStr(I));
    if D.Z>6 then begin
      R.Flags:=R.Flags or TRAFFIC_BRIDGE;
      Check(not VehicleFitsRoad(I,R,12),'heavy unknown bridge rejected');
      R.Flags:=R.Flags and not TRAFFIC_BRIDGE;
    end;
  end;
  for I:=0 to 999 do Check(VehicleDimensions(SelectPassengerVehicle(I)).Z<6,'parking excludes heavy vehicles');
end;
procedure Paths;
var R:TTravelRoads;P,Q:TMotorPath;N:TMotorRoadNetwork;I:Integer;TurnGate:Boolean;
    V,D,Previous,PD:TVector3;S,W,Lo,Hi:Single;
begin
  SetLength(R,3);R[0]:=Road(0,0,100,0,1,2);
  R[1]:=Road(100,0,160,60,2,3);R[2]:=Road(160,60,260,60,3,4);
  N:=TMotorRoadNetwork.Create(R);
  try P:=N.Build(0,False,0,1729,0);Q:=BuildMotorPath(R,0,False,0,1729,0);
    Check((Length(P)>12)and(Length(P)=Length(Q)),'indexed builder follows connected roads');
    Previous:=P[0].Position;PD:=Vector3(1,0,0);TurnGate:=False;
    for I:=0 to High(P)do begin
      Check((P[I].Position-Q[I].Position).Length<0.0001,'indexed/public deterministic equivalence');
      if P[I].Junction=2 then TurnGate:=True;
      if I>0 then Check(P[I].Distance>P[I-1].Distance,'strict increasing arc distance');
    end;
    Check(TurnGate,'single-choice bend reserves junction before turning');
    { The last Bezier point begins a long straight. Its corridor must not
      inherit the turn's zero-width lane-change restriction. }
    MotorPathBounds(P,(P[11].Distance+P[12].Distance)*0.5,Lo,Hi);
    Check((Lo< -0.5)and(Hi>0.5),'straight after first turn restores usable lateral corridor');
    MotorPathBounds(P,(P[5].Distance+P[6].Distance)*0.5,Lo,Hi);
    Check((Abs(Lo)<0.00001)and(Abs(Hi)<0.00001),'turn interior still forbids lane changes');
    for I:=0 to Floor(P[High(P)].Distance*4)-1 do begin
      SampleMotorPath(P,I*0.25,V,D,S,W);
      Check((V-Previous).Length<0.4,'continuous sampled position');
      Check(TVector3.DotProduct(PD,D)>0.9,'continuous sampled tangent');
      MotorPathBounds(P,I*0.25,Lo,Hi);Check(Lo<=Hi,'valid carriageway bounds');
      Previous:=V;PD:=D;
    end;
    Check(Length(N.Build(0,True,0,1,0))=0,'wrong-direction start rejected');
  finally N.Free end;
  R[0].Traffic.Flags:=R[0].Traffic.Flags and not TRAFFIC_HEIGHT_VALID;
  Check(Length(BuildMotorPath(R,0,False,0,1))=0,'unknown height rejected');
  R[0]:=Road(0,0,100,0,1,2);R[1].A.Y:=8;R[1].B.Y:=8;
  P:=BuildMotorPath(R,0,False,0,1);
  Check(Length(P)=2,'same node on separate level cannot connect');
end;
{ Measured one- and three-lane exits from a wide avenue. A short
  subdivision before the slip leaves the main carriageway is intentional. }
procedure AvenueFork(Triple,Mirror,Backwards:Boolean;Excluded:Integer);
const N=6;
var
  R,Original:TTravelRoads;G:TMotorEdges;Network:TMotorRoadNetwork;P,Q:TMotorPath;
  I,L:Integer;Node:Int64;Back,Ang,Extent,Z0:Single;V,D:TVector3;
  procedure Segment(K:Integer;X1,Z1,X2,Z2,W:Single;Lanes:Integer;Way,A,B:Int64);
  begin
    if Mirror then begin Z1:=-Z1;Z2:=-Z2 end;
    if Backwards then begin
      R[K]:=Road(X2,Z2,X1,Z1,B,A);
      R[K].Traffic.Flags:=(R[K].Traffic.Flags and not TRAFFIC_FORWARD) or TRAFFIC_BACKWARD;
      R[K].Traffic.ForwardLanes:=0;R[K].Traffic.BackwardLanes:=Lanes
    end else begin
      R[K]:=Road(X1,Z1,X2,Z2,A,B);R[K].Traffic.ForwardLanes:=Lanes
    end;
    R[K].Width:=W;R[K].WayId:=Way;
    if Mirror then R[K].Traffic.Flags:=R[K].Traffic.Flags or TRAFFIC_LEFT_HAND;
  end;
begin
  SetLength(R,N);
  if Triple then begin
    Segment(0,-26.37,0.24,0,0,17.36,6,1,1,2);
    Segment(1,0,0,73.7,0.56,17.36,6,1,2,3);
    Segment(2,0,0,21.47,5.76,11,3,2,2,4);
    Segment(3,21.47,5.76,38.07,11.59,11,3,2,4,5);
    Segment(4,38.07,11.59,55.14,15.03,11,3,2,5,6);
    Segment(5,55.14,15.03,91.19,16.35,11,3,2,6,7)
  end else begin
    Segment(0,-12.17,0.22,0,0,17.1,5,1,1,2);
    Segment(1,0,0,129.26,-5.2,17.1,5,1,2,3);
    Segment(2,0,0,23.70,3.70,3.75,1,2,2,4);
    Segment(3,23.70,3.70,34.45,6.69,3.75,1,2,4,5);
    Segment(4,34.45,6.69,45.28,11.34,3.75,1,2,5,6);
    Segment(5,45.28,11.34,51.41,12.42,3.75,1,2,6,7)
  end;
  case Excluded of
  1:begin
    if Backwards then R[0].Traffic.Flags:=R[0].Traffic.Flags or TRAFFIC_SIGNAL_A
    else R[0].Traffic.Flags:=R[0].Traffic.Flags or TRAFFIC_SIGNAL_B
  end;
  2:if Backwards then begin R[2].A.Y:=0.8;R[3].B.Y:=0.8 end
    else begin R[2].B.Y:=0.8;R[3].A.Y:=0.8 end;
  3:R[2].Traffic.Layer:=1;
  4:begin
    SetLength(R,N+1);
    Segment(N,-30,-24,0,0,5,1,7,88,2);
  end;
  end;
  Original:=Copy(R);SetLength(G,N-1);G[0]:=Ord(Backwards);
  for I:=1 to High(G) do G[I]:=(I+1)*2+Ord(Backwards);
  Network:=TMotorRoadNetwork.Create(R);
  try
    P:=Network.Build(0,Backwards,Ord(Backwards),1003,0,G);
    Check(Length(P)>3,'missing fork');
    Z0:=Abs(P[0].Position.Z);Back:=0;Ang:=0;Node:=0;Extent:=0;L:=0;
    for I:=1 to High(P) do begin
      V:=P[I].Position;D:=V-P[I-1].Position;
      if Mirror then begin V.Z:=-V.Z;D.Z:=-D.Z end;
      if P[I].Junction=2 then Node:=2;
      if (L=0) and (P[I].ResumeWay=2) then L:=I;
      if V.X>32 then Break;
      Back:=Max(Back,Z0-V.Z);Ang:=Max(Ang,-RadToDeg(ArcTan2(D.Z,D.X)));Extent:=Max(Extent,V.X);
    end;
    Q:=Network.Build(0,Backwards,Ord(Backwards),1003,0,[Ord(Backwards),2+Ord(Backwards)]);
    Check((Node=2) and (Extent>20) and (P[High(P)].Position.X>47),'dropped junction or exit');
    Check((Length(Q)>1) and (Q[High(Q)].Position.X>65),'lost through lane');
    if Excluded=0 then begin
      Check((Ang<5) and (Back<1.6),'car steers across through lanes before leaving avenue');
      Check(L>0,'lost exit continuation');
      Q:=Network.ContinuePath(Copy(P,0,L+1),1003,0);
      Check((Length(Q)>1) and ((Q[0].Position-P[L].Position).Length<0.05),'jump on exit continuation');
    end else Check(Ang>10,'changed a controlled or disconnected exit');
    for I:=0 to High(R) do Check(((R[I].A-Original[I].A).LengthSqr=0)and((R[I].B-Original[I].B).LengthSqr=0),'mutated shared geometry');
  finally Network.Free end;
end;

procedure AvenueExits;
var Triple,Mirror,Reverse:Boolean;Excluded:Integer;
begin
  for Excluded:=0 to 4 do for Triple:=False to True do
    for Mirror:=False to True do for Reverse:=False to True do
      AvenueFork(Triple,Mirror,Reverse,Excluded);
end;
{ A three-lane flyover and its frontage road join a five-lane avenue.
  The first 5.9 m piece of the wider road ends at a height sample.
  The car can keep going straight without crossing a lane at the join. }
procedure WideningAvenue;
var
  R:TTravelRoads;P,Q:TMotorPath;M:TMotorRoadNetwork;
  I,K,PathStep:Integer;Shift,Side,Lo,Hi,W:Single;B,D,U:TVector3;
  Mirror,Backwards:Boolean;
  procedure Segment(Index:Integer;XA,ZA,XB,ZB,Width:Single;Lanes:Integer;N1,N2,Way:Int64);
  begin
    if Mirror then begin ZA:=-ZA;ZB:=-ZB end;
    if Backwards then begin
      R[Index]:=Road(XB,ZB,XA,ZA,N2,N1);
      R[Index].Traffic.Flags:=(R[Index].Traffic.Flags and not TRAFFIC_FORWARD) or TRAFFIC_BACKWARD;
      R[Index].Traffic.ForwardLanes:=0;R[Index].Traffic.BackwardLanes:=Lanes
    end else begin
      R[Index]:=Road(XA,ZA,XB,ZB,N1,N2);
      R[Index].Traffic.ForwardLanes:=Lanes
    end;
    R[Index].Width:=Width;R[Index].WayId:=Way;
    if Mirror then R[Index].Traffic.Flags:=R[Index].Traffic.Flags or TRAFFIC_LEFT_HAND
  end;
begin
  SetLength(R,5);
  for Backwards:=False to True do for Mirror:=False to True do begin
    Segment(0,-35.83,0.27,0,0,10.5,3,101,103,1);
    Segment(1,-46.29,3.8,0,0,11.0,3,102,103,2);
    Segment(2,0,0,5.90,0,18,5,103,-104,3);
    Segment(3,5.90,0,23.60,0,18,5,-104,-105,3);
    Segment(4,23.60,0,85,0,18,5,-105,106,3);
    M:=TMotorRoadNetwork.Create(R);
    try
      for K:=0 to 1 do for I:=0 to 9 do begin
        P:=M.Build(K,Backwards,Ord(Backwards),1003,I);
        Check((Length(P)>2)and(P[High(P)].Position.X>75),'false dead end at the start of a wider road');
        Side:=1;if Mirror then Side:=-1;
        B:=MotorLanePoint(R[K],Backwards,Ord(not Backwards));
        Shift:=Sign(B.Z);
        for PathStep:=1 to High(P) do begin
          D:=P[PathStep].Position-P[PathStep-1].Position;
          if P[PathStep].Position.X> -3 then begin
            Check(D.X>0,'reverse motion during merge');
            Check(Abs(D.Z)<D.X*0.25,'swerved between lanes during merge')
          end
        end;
        SampleMotorGeometry(P,P[High(P)].Distance-24,B,D,U,W,Lo,Hi);
        Check(Abs(B.Z-Shift*3.6)<0.05,'did not stay in the through lane');
        Check((Abs(U.Z)<0.01)and(Abs(W-9)<0.01),'lost physical road centre');
        Check((Lo< -3)and(Hi>3),'adjacent lanes inaccessible');
        Check(Abs((Hi+Lo)*0.5+3.6*Side)<0.02,'passing corridor moved with the lane');
        P:=M.Build(2,Backwards,Ord(Backwards),1003,I);
        Check(Abs(Abs(P[0].Position.Z)-7.2)<0.05,'normal start lost the outside lane');
        Check(Abs(Abs(P[High(P)].Position.Z)-7.2)<0.05,'turn cache mixed two through lanes')
      end
    finally M.Free end;
    { A continuation requested by the planning worker must start in the
      same lane, including when the OSM way is stored in reverse. }
    Segment(3,5.9,0,950,0,18,5,-104,-105,3);
    Segment(4,950,0,1100,0,18,5,-105,106,3);
    M:=TMotorRoadNetwork.Create(R);
    try
      P:=M.Build(0,Backwards,Ord(Backwards),1003,9);
      Check((Length(P)>2)and(P[High(P)].ResumeLane=1),'lost lane at path horizon');
      Q:=M.ContinuePath(P,1007,9);
      Check((Length(Q)>1)and((Q[0].Position-P[High(P)].Position).Length<0.05)
        and(Q[High(Q)].Position.X>1060),'path extension cannot start on inside lane')
    finally M.Free end;
    { The nearest wider road is on another level. }
    R[2].A.Y:=6;R[2].B.Y:=6;
    P:=BuildMotorPath(R,0,Backwards,Ord(Backwards),1003,9);
    Check((Length(P)>1)and(P[High(P)].Position.X<0),'joined a disconnected deck')
  end
end;
procedure Contacts;
var L,E:Double;Nodes,I,A,B:Integer;M:TLaneManager;T1,T2:TObject;V:TVector3;
  Intent:TTrafficIntent;
begin
  L:=TrafficBoxSweepLimit(-10,0,20,0,1,0,1,0,20,2.5,1,1.1,0.45);
  Check((L>0)and(L<0.5),'vehicle/bicycle sweep catches tunnelling');
  Check(TrafficBoxClearance(-10+20*L,0,0,0,2.5,1,1.1,0.45)>=0,'sweep stops outside contact');
  Check(TrafficBoxSweepLimit(-10,3,20,0,1,0,1,0,20,2.5,1,1.1,0.45)=1,'clear parallel pass');
  E:=TrafficBoxYawLimit(0,3,0,Pi,0,2.5,1,1.1,0.45,Nodes);
  for I:=0 to 1000 do Check(TrafficBoxClearance(0,3,E*I/1000,0,2.5,1,1.1,0.45)>=-1e-8,'accepted yaw prefix clear');
  M:=TLaneManager.Create;T1:=TObject.Create;T2:=TObject.Create;
  try
    M.SetRoad(8,1000);A:=M.RegisterRider(T1);B:=M.RegisterRider(T2);
    M.SetParticipantShape(A,tpkVehicle,2.5,1,3.5);M.SetParticipantShape(B,tpkRider,1.1,0.45,1.75);
    Check(not M.HeightSeparated(A,B,3),'peer above intersects tall vehicle');
    Check(M.HeightSeparated(A,B,-3),'peer below separated');
    Check(M.HeightSeparated(B,A,3),'reversed ordering uses shorter lower actor');
    M.SetRiderPose(A,Vector3(0,0,0),Vector3(1,0,0),8,0,5);
    M.SetRiderPose(B,Vector3(10,0,0),Vector3(1,0,0),8,0,0);
    V:=M.ConstrainMovement(T1,Vector3(0,0,0),Vector3(20,0,0),False);
    Check((V.X>0)and(V.X<10),'typed lane swept contact');
    Check((M.MotorOffset(A,-2,0,0)>=-2)and(M.MotorOffset(A,-2,0,0)<=0),'motor offset stays in directed bounds');
    M.SetRiderPose(A,Vector3(6.4,0,0),Vector3(1,0,0),8,0,5);
    M.SetRiderPose(B,Vector3(10,0,0),Vector3(0,0,1),8,0,2);
    Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.Count:=2;
    Intent.Points[0].Position:=Vector3(-20,0,0);Intent.Points[0].Distance:=-26.4;
    Intent.Points[1].Position:=Vector3(30,0,0);Intent.Points[1].Distance:=23.6;
    M.SetTrafficIntent(A,Intent);
    Intent.Points[0].Position:=Vector3(10,0,-20);Intent.Points[0].Distance:=-20;
    Intent.Points[1].Position:=Vector3(10,0,30);Intent.Points[1].Distance:=30;
    M.SetTrafficIntent(B,Intent);M.Update(0.05);
    Check(M.JunctionLimit(A)=0,'inside peer path owns crossing');
    Intent.Count:=0;M.SetTrafficIntent(B,Intent);M.Update(0.05);
    Check(M.JunctionLimit(A)>0,'nonconflicting paths independent');
    Check(M.RiderTag(A)=nil,'vehicle tag excluded from rider casts');
  finally M.Free;T2.Free;T1.Free end;
end;
procedure Signals;
begin
  Check(WorldTrafficSignalPhase=0,'initial world signal green');
  Check(TrafficSignalAllows(Vector3(0,0,1))and TrafficSignalAllows(Vector3(0,0,-1)),'both primary approaches green');
  Check(not TrafficSignalAllows(Vector3(1,0,0)),'perpendicular approach red');
  AdvanceWorldTrafficSignals(ACCESSORY_TL_GREEN_S);
  Check(WorldTrafficSignalPhase=1,'world signal yellow boundary');
  Check(not TrafficSignalAllows(Vector3(0,0,1))and not TrafficSignalAllows(Vector3(1,0,0)),'yellow holds both approaches');
  AdvanceWorldTrafficSignals(ACCESSORY_TL_YELLOW_S);
  Check((WorldTrafficSignalPhase=2)and TrafficSignalAllows(Vector3(-1,0,0)),'secondary approach green');
  Check(not TrafficSignalAllows(Vector3(0,0,-1)),'primary red');
  AdvanceWorldTrafficSignals(-100);Check(WorldTrafficSignalPhase=2,'negative elapsed ignored');
  AdvanceWorldTrafficSignals(ACCESSORY_TL_RED_S);
  Check(WorldTrafficSignalPhase=0,'shared phase wraps');
end;
procedure MotorEscape;
{ Geographic fixture: +X is west, so right-hand curb lies north (+Z).
  The earlier -Z curb fixtures were mirrored by the old incorrect right basis. }
var M:TLaneManager;A,B,C:Integer;Tags:array[0..2]of TObject;I:Integer;
  Offset:Single;P,Move:TVector3;
begin
  M:=TLaneManager.Create;for I:=0 to 2 do Tags[I]:=TObject.Create;
  try
    M.SetRoad(8,1000);A:=M.RegisterRider(Tags[0]);B:=M.RegisterRider(Tags[1]);
    M.SetParticipantShape(A,tpkVehicle,2.2,0.85,1.5);
    M.SetParticipantShape(B,tpkParkedVehicle,2.2,0.85,1.5);
    P:=Vector3(-4.309,0,52.5);
    M.SetRiderPose(A,P,Vector3(1,0,0),8,0,0);
    M.SetRiderPose(B,Vector3(0,0,55),Vector3(0,0,1),0,0,0);
    Check(M.CanOccupy(A,P,Vector3(1,0,0)),'angled parking fixture bodies initially clear');
    Offset:=M.MotorOffset(A,-3,0,0);
    Check((Offset< -0.8)and(Offset>=-3),'escape left from conservative projected corridor');
    Move:=M.ConstrainMovement(Tags[0],P,Vector3(0,0,Offset),False);
    Check((Move-Vector3(0,0,Offset)).Length<0.00001,'selected outward escape physically clear');
    { A second car is initially outside our corridor, but lies across the
      required left escape. Selection must not tunnel through its corridor. }
    C:=M.RegisterRider(Tags[2]);M.SetParticipantShape(C,tpkParkedVehicle,2.2,0.85,1.5);
    M.SetRiderPose(C,P+Vector3(0,0,-2.5),Vector3(1,0,0),0,0,0);
    Check(Abs(M.MotorOffset(A,-3,0,0))<0.00001,'clear initial corridor cannot cross another car to escape');
    Move:=M.ConstrainMovement(Tags[0],P,Vector3(0,0,-3),False);
    Check((Move.Z<0)and(Move.Z> -1),'physical sweep remains authoritative across parked car');
  finally M.Free;for I:=0 to 2 do Tags[I].Free end;
end;
procedure ReplayIsolation;
var M:TLaneManager;Tags:array[0..2]of TObject;H:array[0..2]of Integer;
  Saved,Current:TLaneReplayState;I:Integer;
begin
  M:=TLaneManager.Create;for I:=0 to 2 do Tags[I]:=TObject.Create;
  try
    M.SetRoad(8,1000);
    for I:=0 to 2 do begin H[I]:=M.RegisterRider(Tags[I]);
      M.SetRiderPose(H[I],Vector3(I*20,0,0),Vector3(1,0,0),8,0,0);
    end;
    M.SetParticipantShape(H[0],tpkVehicle,2.2,0.85,1.5);
    M.SetParticipantShape(H[1],tpkParkedVehicle,2.2,0.85,1.5);
    M.SetJunction(H[0],123,10,False);Saved:=M.CaptureReplay;
    for I:=0 to 2 do M.SetRiderPose(H[I],Vector3(I*20+5,0,10),Vector3(0,0,1),8,1,3);
    M.SetJunction(H[0],456,-2,True);M.RestoreReplay(Saved);Current:=M.CaptureReplay;
    for I:=0 to 1 do begin
      Check((Current[H[I]].WorldPosition-Vector3(I*20+5,0,10)).Length<1e-6,'motor contact remains current during rider replay');
      Check(Current[H[I]].Speed=3,'motor speed not rewound without vehicle state');
    end;
    Check((Current[H[0]].JunctionKey=456)and Current[H[0]].JunctionInside,'motor junction ownership not rewound');
    Check((Current[H[2]].WorldPosition-Saved[H[2]].WorldPosition).Length<1e-6,'ordinary rider replay still restores pose');
    Check(Current[H[2]].Speed=0,'ordinary rider replay restores speed');
  finally M.Free;for I:=0 to 2 do Tags[I].Free end;
end;
procedure Projection;
var P:TMotorPath;I:Integer;D,O,Mid,Angle:Single;Q,V,A,B,Dir,Right:TVector3;
  procedure Point(Index:Integer;const Value:TVector3);
  begin
    P[Index]:=Default(TMotorPathPoint);P[Index].Position:=Value;
    if Index>0 then P[Index].Distance:=P[Index-1].Distance+(Value-P[Index-1].Position).Length;
  end;
begin
  SetLength(P,2);Point(0,Vector3(0,5,0));Point(1,Vector3(100,15,0));
  Check(ProjectMotorPath(P,Vector3(30,999,2),0,P[1].Distance,D,O,Q),'straight projection succeeds');
  Check((Abs(D-P[1].Distance*0.3)<0.0001)and(Abs(O-2)<0.0001),'straight projection distance and signed offset');
  Check((Q-Vector3(30,8,2)).Length<0.0001,'projection retains road height rather than input height');
  Check(not ProjectMotorPath(P,Vector3(30,999,2),P[1].Distance*0.4,P[1].Distance*0.6,D,O,Q),
    'point behind permitted progress cannot become a valid backward projection');
  Check(D>=P[1].Distance*0.4-0.0001,'restricted projection never moves behind minimum distance');
  Check(ProjectMotorPath(P,Vector3(50,999,2),P[1].Distance*0.4,P[1].Distance*0.6,D,O,Q),
    'point inside restricted motion interval accepted');
  Check(Abs(D-P[1].Distance*0.5)<0.0001,'restricted projection recovers current progress');
  Check(not ProjectMotorPath(P,Vector3(70,999,2),P[1].Distance*0.4,P[1].Distance*0.6,D,O,Q),
    'point ahead of interval cannot jump forward');
  Check(D<=P[1].Distance*0.6+0.0001,'restricted projection cannot exceed maximum distance');
  SetLength(P,17);
  for I:=0 to 16 do begin Angle:=I*Pi/32;Point(I,Vector3(10*Cos(Angle),2+I*0.1,10*Sin(Angle))) end;
  A:=P[7].Position;B:=P[8].Position;Dir:=B-A;Dir.Y:=0;Dir:=Dir.Normalize;
  Right:=Vector3(-Dir.Z,0,Dir.X);V:=(A+B)*0.5+Right*0.3;V.Y:=999;
  Mid:=(P[7].Distance+P[8].Distance)*0.5;
  Check(ProjectMotorPath(P,V,P[6].Distance,P[9].Distance,D,O,Q),'curved path projection succeeds');
  Check((Abs(D-Mid)<0.0001)and(Abs(O-0.3)<0.0001),'curved projection recovers geometric arc progress and offset');
  V.Y:=(A.Y+B.Y)*0.5;Check((Q-V).Length<0.0001,'curved projection preserves authored path height');
  SetLength(P,4);Point(0,Vector3(-10,3,-10));Point(1,Vector3(10,3,10));
  Point(2,Vector3(-10,20,10));Point(3,Vector3(10,20,-10));
  Check(ProjectMotorPath(P,Vector3(0,999,0),0,P[1].Distance,D,O,Q),'self-crossing current leg projects');
  Check((Abs(D-P[1].Distance*0.5)<0.0001)and(Abs(Q.Y-3)<0.0001),'self crossing stays on first leg');
  Check(ProjectMotorPath(P,Vector3(0,999,0),P[2].Distance,P[3].Distance,D,O,Q),'self-crossing later leg projects within its own interval');
  Check((Abs(D-(P[2].Distance+P[3].Distance)*0.5)<0.0001)and(Abs(Q.Y-20)<0.0001),
    'restricted self crossing cannot jump to earlier lap or wrong deck');
  Check(not ProjectMotorPath(P,Vector3(0,0,0),10,5,D,O,Q),'reversed interval rejected');
  P:=nil;Check(not ProjectMotorPath(P,Vector3(0,0,0),0,1,D,O,Q),'empty path rejected');
end;
procedure Continuation;
var R,Reordered,Changed:TTravelRoads;P,Q,Again:TMotorPath;N:TMotorRoadNetwork;
  I,J,ResumeIndex:Integer;Tail:TMotorPathPoint;V,D0,D1:TVector3;Speed,Width:Single;
begin
  SetLength(R,4);R[0]:=Road(0,0,300,0,101,102);R[1]:=Road(300,0,300,300,102,103);
  R[2]:=Road(300,300,0,300,103,104);R[3]:=Road(0,300,0,0,104,101);
  N:=TMotorRoadNetwork.Create(R);
  try
    P:=N.Build(0,False,0,1729,0);
    Check((Length(P)>2)and(P[High(P)].ResumeA<>0),'artificially truncated loop publishes continuation identity');
    Tail:=P[High(P)];Q:=N.ContinuePath(P,1730,0);
    Check(Length(Q)>2,'closed loop continues rather than stopping at generation budget');
    Check((Q[0].Position-Tail.Position).Length<0.0001,'continuation joins exact lane endpoint without teleport');
    Check((Abs(Q[0].MinOffset-Tail.MinOffset)<0.0001)and
      (Abs(Q[0].MaxOffset-Tail.MaxOffset)<0.0001),'continuation retains carriageway offset bounds');
    Check((Q[0].MinOffset< -0.5)and(Q[0].MaxOffset>0.5),'continued straight retains useful lane corridor');
    SampleMotorPath(P,Tail.Distance-0.05,V,D0,Speed,Width);
    SampleMotorPath(Q,0.05,V,D1,Speed,Width);
    Check(TVector3.DotProduct(D0,D1)>0.98,'continuation preserves outgoing heading');
    Check(Q[High(Q)].Distance>500,'continuation provides meaningful forward horizon');
  finally N.Free end;
  SetLength(Reordered,Length(R));for I:=0 to High(R)do Reordered[I]:=R[High(R)-I];
  N:=TMotorRoadNetwork.Create(Reordered);
  try Again:=N.ContinuePath(P,1730,0);
    Check(Length(Again)=Length(Q),'road index reorder preserves continuation');
    for I:=0 to High(Q)do Check((Again[I].Position-Q[I].Position).Length<0.0001,'stable IDs preserve full continuation geometry');
  finally N.Free end;
  ResumeIndex:=-1;for I:=0 to High(R)do if(R[I].WayId=Tail.ResumeWay)and
    (R[I].Traffic.NodeA=Tail.ResumeA)and(R[I].Traffic.NodeB=Tail.ResumeB)then ResumeIndex:=I;
  Check(ResumeIndex>=0,'resume identity corresponds to a live road');
  for J:=0 to 1 do begin
    Changed:=Copy(R,0,Length(R));
    if J=0 then begin Changed[ResumeIndex].A.Y:=3;Changed[ResumeIndex].B.Y:=3 end
    else begin Changed[ResumeIndex].A.X:=Changed[ResumeIndex].A.X+0.2;
      Changed[ResumeIndex].B.X:=Changed[ResumeIndex].B.X+0.2 end;
    N:=TMotorRoadNetwork.Create(Changed);
    try Check(Length(N.ContinuePath(P,1730,0))=0,'changed deck/alignment rejects continuation teleport');
    finally N.Free end;
  end;
  SetLength(R,1);R[0]:=Road(0,0,100,0,1,2);N:=TMotorRoadNetwork.Create(R);
  try P:=N.Build(0,False,0,1,0);
    Check((P[High(P)].ResumeA=0)and(P[High(P)].ResumeB=0),'physical dead end has no artificial resume marker');
    Check(Length(N.ContinuePath(P,1,0))=0,'physical dead end never loops back by accident');
  finally N.Free end;
end;
procedure FollowerEscape;
var M:TLaneManager;Tags:array[0..2]of TObject;H:array[0..2]of Integer;
  Models:array[0..2]of Integer;I:Integer;D,P,Move:TVector3;Offset:Single;
begin
  M:=TLaneManager.Create;for I:=0 to 2 do Tags[I]:=TObject.Create;
  try
    M.SetRoad(10,1000);Models[0]:=6;Models[1]:=13;Models[2]:=0;
    for I:=0 to 2 do begin
      H[I]:=M.RegisterRider(Tags[I]);D:=VehicleDimensions(Models[I]);
      if I=2 then M.SetParticipantShape(H[I],tpkParkedVehicle,D.Z*0.5,D.X*0.5,D.Y)
      else M.SetParticipantShape(H[I],tpkVehicle,D.Z*0.5,D.X*0.5,D.Y);
    end;
    P:=Vector3(-3.089,0,52.37);
    M.SetRiderPose(H[0],P,Vector3(1,0,0),10,-0.13,1);
    M.SetRiderPose(H[1],Vector3(-10.295,0,52.5),Vector3(1,0,0),10,0,0);
    M.SetRiderPose(H[2],Vector3(0,0,55),Vector3(0,0,1),0,0,0);
    Offset:=M.MotorOffset(H[0],-1.409,1.409,-0.13);
    Check((Offset< -0.3)and(Offset>=-1.409),'slower follower behind full body clearance releases sedan left escape');
    Move:=M.ConstrainMovement(Tags[0],P,Vector3(0,0,Offset+0.13),False);
    Check((Move-Vector3(0,0,Offset+0.13)).Length<0.00001,'slower rear follower does not physically block outward escape');
    M.SetRiderPose(H[1],Vector3(-10.295,0,52.5),Vector3(1,0,0),10,0,8);
    Check(Abs(M.MotorOffset(H[0],-1.409,1.409,-0.13)+0.13)<0.00001,'fast closing follower still reserves crossing corridor');
    M.SetRiderPose(H[1],P+Vector3(-1,0,-2.5),Vector3(1,0,0),10,0,0);
    Check(Abs(M.MotorOffset(H[0],-1.409,1.409,-0.13)+0.13)<0.00001,'alongside follower body cannot be ignored as safely behind');
    Move:=M.ConstrainMovement(Tags[0],P,Vector3(0,0,-1),False);
    Check(Move.Z> -0.3,'physical boxes prevent sideways crossing into alongside truck');
  finally M.Free;for I:=0 to 2 do Tags[I].Free end;
end;
procedure TruckPathFramePlanning;
var M:TLaneManager;Tags:array[0..2]of TObject;H:array[0..2]of Integer;
  I,J:Integer;D,P,Heading:TVector3;Targets:array[0..2]of Single;Offset:Single;
begin
  M:=TLaneManager.Create;for I:=0 to 2 do Tags[I]:=TObject.Create;
  try
    M.SetRoad(10,1000);H[0]:=M.RegisterRider(Tags[0]);D:=VehicleDimensions(13);
    M.SetParticipantShape(H[0],tpkVehicle,D.Z*0.5,D.X*0.5,D.Y);
    H[1]:=M.RegisterRider(Tags[1]);D:=VehicleDimensions(0);
    M.SetParticipantShape(H[1],tpkParkedVehicle,D.Z*0.5,D.X*0.5,D.Y);
    M.SetRiderPose(H[1],Vector3(0,0,55),Vector3(0,0,1),0,0,0);
    { Both early planning and the exact 600c wedge must use the ROAD frame.
      Body yaw changes while Current/limits remain path-relative offsets. }
    for J:=0 to 1 do begin
      if J=0 then begin P:=Vector3(-16,0,52.5);Offset:=0 end
      else begin P:=Vector3(-4.7036667,0,52.363266);Offset:=-0.136734 end;
      for I:=-1 to 1 do begin
        Heading:=Vector3(Cos(I*0.15),0,Sin(I*0.15));
        M.SetRiderPose(H[0],P,Heading,10,Offset,4);
        Targets[I+1]:=M.MotorOffsetOnPath(H[0],-1.071,1.071,Offset,Vector3(1,0,0));
        Writeln('truck_path_frame case=',J,' yaw=',I*0.15:0:3,' current=',Offset:0:6,' target=',Targets[I+1]:0:6);
        Check((Targets[I+1]<Offset-0.2)and(Targets[I+1]>=-1.071),
          'garbage truck keeps feasible left bypass despite transient body yaw');
      end;
      Check((Abs(Targets[0]-Targets[1])<0.00001)and(Abs(Targets[2]-Targets[1])<0.00001),
        'road-relative target invariant under yaw minus/plus0.15');
    end;
    { A temporary leader cannot be crossed. Once it leaves, the same obstacle
      must immediately provide the same usable bypass instead of losing it. }
    P:=Vector3(-10,0,52.5);M.SetRiderPose(H[0],P,Vector3(1,0,0),10,0,2);
    H[2]:=M.RegisterRider(Tags[2]);D:=VehicleDimensions(6);
    M.SetParticipantShape(H[2],tpkVehicle,D.Z*0.5,D.X*0.5,D.Y);
    M.SetRiderPose(H[2],P+Vector3(6,0,-0.5),Vector3(1,0,0),10,-0.5,0);
    Check(Abs(M.MotorOffsetOnPath(H[0],-1.071,1.071,0,Vector3(1,0,0)))<0.00001,
      'temporary front leader blocks unsafe lateral corridor');
    M.UnregisterRider(H[2]);
    Check(M.MotorOffsetOnPath(H[0],-1.071,1.071,0,Vector3(1,0,0))< -0.2,
      'bypass becomes available immediately after temporary leader clears');
  finally M.Free;for I:=0 to 2 do Tags[I].Free end;
end;
begin
  try Parser;RuleMetadata;Catalogue;Paths;AvenueExits;WideningAvenue;Contacts;Signals;MotorEscape;ReplayIsolation;Projection;Continuation;FollowerEscape;TruckPathFramePlanning;Writeln('PASS MotorTrafficTests checks=',Checks);
  except on E:Exception do begin Writeln(StdErr,'FAIL ',E.Message);Halt(1) end end;
end.

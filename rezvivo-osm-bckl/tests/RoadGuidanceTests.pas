program RoadGuidanceTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dTileX3D,Osm3dVehicleData,Osm3dTravelRoads,GameRoadGuidance;
var Checks:Integer;
procedure Check(B:Boolean;const Why:String);
begin Inc(Checks);if not B then raise Exception.Create(Why) end;
function Road(X0,Z0,X1,Z1,W:Single;Id:Int64):TTravelRoad;
begin Result:=Default(TTravelRoad);Result.A:=Vector3(X0,0,Z0);Result.B:=Vector3(X1,0,Z1);Result.Width:=W;Result.WayId:=Id end;
procedure Follow;
var G:TRoadGuidance;R:TTravelRoads;P,H:TVector3;A:Single;I:Integer;
begin
  G:=TRoadGuidance.Create;
  try
    SetLength(R,4);R[0]:=Road(0,0,0,-30,6,1);R[1]:=Road(0,-30,0,-60,6,1);
    R[2]:=Road(0,-30,-30,-30,6,2);R[3]:=Road(0,-30,30,-30,6,3);G.SetRoads(R);
    P:=Vector3(1,0,-10);H:=Vector3(0,0,-1);A:=G.Step(P,H,5,0,0.1,0);
    Check(G.Following and G.OnRoad,'road lock');Check(Abs(A)<0.001,'preserve natural lateral position');
    P:=Vector3(1,0,-28);A:=G.Step(P,H,5,0,0.1,0);Check(Abs(A)<0.001,'straight junction without input');
    G.QueueTurn(1);A:=G.Step(P,H,5,0,0.1,0);Check(G.TurnTaken and(A>0),'single left command selects left branch');
    A:=G.Step(P,H,5,0,0.1,0);Check(not G.TurnTaken and(A>0),'chosen branch persists after release');
    G.Reset;G.QueueTurn(-1);A:=G.Step(P,H,5,0,0.1,0);Check(G.TurnTaken and(A<0),'right branch');
    G.Reset;for I:=1 to 6 do A:=G.Step(Vector3(0,0,-10),H,5,1,0.1,0);
    Check(not G.Following and(A=1),'held turn overrides road');
    G.Reset;A:=G.Step(Vector3(15,0,-10),H,5,0,0.1,0);Check(not G.OnRoad and not G.Following,'off road does not snap');
    G.Reset;G.QueueTurn(1);for I:=1 to 70 do A:=G.Step(Vector3(0,0,-10),H,5,0,0.1,0);
    Check(G.PendingTurn=0,'unavailable junction command expires');
    { A bridge crossing in the middle of a segment is not a graph junction. }
    SetLength(R,2);R[0]:=Road(0,0,0,-60,6,1);R[1]:=Road(-30,-30,30,-30,6,2);
    R[1].Bridge:=True;G.Reset;G.SetRoads(R);G.QueueTurn(1);
    A:=G.Step(Vector3(0,0,-28),H,5,0,0.1,0);Check(not G.TurnTaken,'no false turn onto crossing bridge');
    G.Reset;A:=G.Step(Vector3(0,0,-10),H,0,1,0.1,0);Check(A=1,'standing turn stays manual');
  finally G.Free end;
end;
procedure CurvedMotion;
var G:TRoadGuidance;R:TTravelRoads;P,H,Q:TVector3;V,A,Rate,T,D,Best,MaxError:Single;I,J,Fps:Integer;
begin
  for Fps in[30,60,144]do begin
    G:=TRoadGuidance.Create;
    try
      SetLength(R,3);R[0]:=Road(0,0,0,-30,6,1);R[1]:=Road(0,-30,-40,-30,6,2);R[2]:=Road(0,-30,0,-70,6,1);
      G.SetRoads(R);P:=Vector3(0,0,-20);H:=Vector3(0,0,-1);V:=7;G.QueueTurn(1);MaxError:=0;
      for I:=1 to Fps*10 do begin
        A:=G.Step(P,H,V,0,1/Fps,0);
        if V>G.SpeedLimit then V:=Max(G.SpeedLimit,V-3/Fps);
        Rate:=Min(1.25,V*0.55);Rate:=Min(Rate,5/Max(1,V));
        H:=RotatePointAroundAxis(Vector4(0,1,0,A*Rate/Fps),H);
        P:=P+H*(V/Fps);Best:=1e30;
        for J:=0 to High(R)do begin Q:=RoadProjection(P,R[J],T);D:=Sqrt(RoadDistanceSq(P,Q));Best:=Min(Best,D)end;
        if P.X> -38 then MaxError:=Max(MaxError,Best);
      end;
      Check((P.X< -25)and(Abs(P.Z+30)<3.2),'continuous junction turn at '+IntToStr(Fps));
      Check(MaxError<3.1,'road corridor maintained at '+IntToStr(Fps)+' error='+FloatToStr(MaxError));
    finally G.Free end;
  end;
end;
procedure Index;
var M:TTileModel;Idx:TTravelRoadIndex;S:TTileRoadSeg;R:TTravelRoads;N,I:Integer;
begin
  M:=TTileModel.Create;Idx:=nil;
  try
    S:=Default(TTileRoadSeg);S.X0:=0;S.Z0:=0;S.X1:=0;S.Z1:=-100;S.Width:=7;S.WayId:=123;M.AddRoadSeg(S);
    S.X0:=300;S.X1:=300;M.AddRoadSeg(S);
    Idx:=TTravelRoadIndex.Create(M,100,200,1);
    N:=0;R:=nil;Idx.Nearby(100,150,40,R,N);
    Check(N=1,'spatial bins de-duplicate one segment crossing several cells');
    Check((R[0].A.X=100)and(R[0].A.Z=200),'tile to world transform');
    for I:=1 to 100 do begin N:=0;Idx.Nearby(100,150,40,R,N);Check(N=1,'stable query stamp')end;
    N:=0;Idx.Nearby(-1000,-1000,40,R,N);Check(N=0,'outside tile');
  finally Idx.Free;M.Free end;
end;
procedure Acquisition;
var G:TRoadGuidance;R:TTravelRoads;P,H:TVector3;A:Single;I,Fps:Integer;
  procedure Along(Frames:Integer);
  var K:Integer;
  begin
    for K:=1 to Frames do begin P.Z:=P.Z-0.5;A:=G.Step(P,H,5,0,0.1)end;
  end;
  procedure Restart;
  begin G.Reset;P:=Vector3(1,0,-1);H:=Vector3(0,0,-1)end;
begin
  G:=TRoadGuidance.Create;
  try
    SetLength(R,3);R[0]:=Road(0,0,0,-12,6,1);
    R[1]:=Road(0,-12,0,-200,6,2);R[2]:=Road(20,0,20,-200,6,3);
    G.SetRoads(R);
    for Fps in[30,60,144]do begin
      Restart;
      for I:=1 to Fps*3 do begin
        P.Z:=-1-I*5/Fps;
        if I mod 6=0 then G.SetRoads(R);
        A:=G.Step(P,H,5,0,1/Fps);
        if I<Fps*3 then begin
          Check(not G.Following,'no early acquisition at '+IntToStr(Fps));
          Check(A=0,'manual steering unchanged while acquiring');
        end;
      end;
      Check(G.Following,'three seconds across connected way IDs at '+IntToStr(Fps));
      Check(Abs(A)<0.001,'acquisition preserves lateral position');
    end;
    Restart;Along(29);A:=G.Step(P,H,0,0,0.1);
    Check(G.AcquireTime=0,'stopping resets acquisition');Along(29);
    Check(not G.Following,'old dwell not reused after stop');Along(1);Check(G.Following,'resume acquires after three new seconds');
    Restart;Along(29);A:=G.Step(Vector3(50,0,P.Z),H,5,0,0.1);
    Check(G.AcquireTime=0,'leaving road resets acquisition');Along(29);
    Check(not G.Following,'old dwell not reused after departure');
    Restart;Along(29);A:=G.Step(P,H,5,0.2,0.1);
    Check((Abs(A-0.2)<1e-6)and(G.AcquireTime=0),'manual steering resets acquisition');
    Restart;Along(29);P.X:=20;Along(1);
    Check(not G.Following and(G.AcquireTime<0.11),'parallel unconnected road starts a new dwell');
    Restart;Along(30);P.X:=20;Along(1);
    Check(not G.Following,'existing lock cannot transfer to unrelated road');
    Restart;Along(29);A:=G.Step(P,-H,5,0,0.1);
    Check(not G.Following and(G.AcquireTime<0.11),'reversing heading restarts dwell');
    Restart;
    for I:=1 to 60 do A:=G.Step(P,Vector3(Sqrt(0.75),0,-0.5),5,0,0.1);
    Check(not G.Following and(G.AcquireTime=0),'diagonal crossing never acquires');
    for I:=1 to 60 do A:=G.Step(P,Vector3(1,0,0),5,0,0.1);
    Check(not G.Following and(G.AcquireTime=0),'perpendicular crossing never acquires');
    for I:=1 to 60 do A:=G.Step(P,H,0,0,0.1);
    Check(not G.Following and(G.AcquireTime=0),'stationary avatar never acquires');
  finally G.Free end;
end;
procedure CrossingLevel;
var R:TTravelRoads;Y:Single;P,D:TVector3;
begin
  SetLength(R,2);P:=Vector3(0,0,0);D:=Vector3(0,0,1);
  R[0]:=Road(-15,0,15,0,8,1);R[0].A.Y:=150;R[0].B.Y:=151;
  R[1]:=Road(0,-25,0,25,8,2);R[1].Bridge:=True;
  R[1].A.Y:=157;R[1].B.Y:=157;
  Check(not RoadLevelAlong(R,P,D,Y),'old tile has no reliable reference');
  R[0].Traffic.Flags:=TRAFFIC_HEIGHT_VALID;R[1].Traffic.Flags:=TRAFFIC_HEIGHT_VALID;
  Check(RoadLevelAlong(R,P,D,Y) and SameValue(Y,157,0.001),'start on deck');
  Check(RoadLevelAlong(R,P,-D,Y) and SameValue(Y,157,0.001),'reverse deck');
  Check(RoadLevelAlong(R,P,Vector3(1,0,0),Y) and SameValue(Y,150.5,0.001),'underpass');
  Check(not RoadLevelAlong(R,Vector3(6,0,0),D,Y),'outside bridge');
  R[1].A.X:=0;R[0].A:=Vector3(0,150,-30);R[0].B:=Vector3(0,150,30);
  Check(not RoadLevelAlong(R,P,D,Y),'do not guess a stacked parallel road')
end;
procedure TrafficIsland;
var M:TTileModel;Idx:TTravelRoadIndex;
  procedure Arc(A,B:Integer;X1,Z1,X2,Z2:Single;Ring:Boolean=True);
  var S:TTileRoadSeg;
  begin
    S:=Default(TTileRoadSeg);S.Width:=7;S.WayId:=100+A+B;
    S.X0:=X1;S.Z0:=Z1;S.X1:=X2;S.Z1:=Z2;
    S.Traffic.Flags:=TRAFFIC_HEIGHT_VALID or TRAFFIC_MOTOR;
    if Ring then S.Traffic.Flags:=S.Traffic.Flags or TRAFFIC_ROUNDABOUT;
    S.Traffic.NodeA:=A;S.Traffic.NodeB:=B;S.Traffic.Y0:=19;S.Traffic.Y1:=19;
    M.AddRoadSeg(S)
  end;
begin
  M:=TTileModel.Create;
  try
    Arc(2,1,-20,0,0,-20);Arc(3,2,0,20,-20,0);
    Arc(2,10,-20,0,-40,0,False);
    Arc(4,3,20,0,0,20);Arc(4,5,20,0,40,0,False);
    Idx:=TTravelRoadIndex.Create(M,100,-15,1);
    try
      Check(not Idx.OnTrafficIsland(100,19,-15),'a partial ring has no implied island')
    finally Idx.Free end;
    Arc(4,1,20,0,0,-20);
    Idx:=TTravelRoadIndex.Create(M,100,-15,1);
    try
      Check(Idx.OnTrafficIsland(100,19,-15),'separate ways including a reversed arc form a ring');
      Check(Idx.OnTrafficIsland(97,19,-3),'grass verge inside the circle');
      Check(not Idx.OnTrafficIsland(85,19,0),'bounding rectangle outside actual island');
      Check(not Idx.OnTrafficIsland(100,19,10),'the outside verge remains accessible');
      Check(not Idx.OnTrafficIsland(100,12,-15),'a lower storey is not an island')
    finally Idx.Free end
  finally M.Free end
end;
begin CrossingLevel;TrafficIsland;Follow;CurvedMotion;Index;Acquisition;WriteLn('Road guidance: PASS ',Checks)end.

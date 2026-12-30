program MotorTurnRegressionTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dTravelRoads,Osm3dVehicleData,GameMotorRoads,GameMotorMotion;
var Checks:Integer;
procedure Check(B:Boolean;const S:String);
begin Inc(Checks);if not B then raise Exception.Create(S)end;
function Road(const A,B:TVector3;W:Single;NA,NB:Int64):TTravelRoad;
begin
 Result:=Default(TTravelRoad);Result.A:=A;Result.B:=B;Result.Width:=W;Result.WayId:=NA;
 Result.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_HEIGHT_VALID;
 Result.Traffic.ForwardLanes:=1;Result.Traffic.BackwardLanes:=1;
 Result.Traffic.NodeA:=NA;Result.Traffic.NodeB:=NB;Result.Traffic.SpeedLimit:=12;
end;
{ Independent finite segment capsule distance, not production polygon clipping. }
function Outside(const P:TVector3;const R:TTravelRoad):Single;
var D,V:TVector3;L,S,C:Single;
begin
 D:=R.B-R.A;D.Y:=0;L:=D.Length;D:=D/L;V:=P-R.A;
 S:=TVector3.DotProduct(V,D);C:=Abs(V.X*D.Z-V.Z*D.X);
 Result:=Max(0,Sqrt(Sqr(Max(0,Max(-S,S-L)))+Sqr(C))-R.Width*0.5);
end;
procedure Fixture(Id:Integer;const A,B,C:TVector3;W:Single;Model:LongWord);
var R:TTravelRoads;P:TMotorPath;Dim,V,D,Right,InDir,OutDir,BodyHeading,StartHeading,Chord:TVector3;
 I,J,K,H,Steps,Turn,YawSteps:Integer;S,L,X,Z,MaxOutside,Progress,Prev,Yaw0,YawDelta:Single;Continued:Boolean; Worst,WorstCenter,WorstDir:TVector3;
begin
 SetLength(R,2);R[0]:=Road(A,B,W,1,2);R[1]:=Road(B,C,W,2,3);
 P:=BuildMotorPath(R,0,False,0,1729,Model);Dim:=VehicleDimensions(Model);
 if Length(P)=0 then begin
  Check(not VehicleFitsRoad(Model,R[0].Traffic,W),'eligible approach unexpectedly missing fixture='+IntToStr(Id));
  Writeln('turn fixture=',Id,' model=',Model,' rejected by straight road eligibility');Exit;
 end;
 Check(Length(P)>=2,'missing safe approach fixture='+IntToStr(Id));
 InDir:=(B-A).Normalize;OutDir:=(C-B).Normalize;
 Continued:=TVector3.DotProduct(P[High(P)].Position-B,OutDir)>Dim.Z;
 MaxOutside:=0;Turn:=-1;Prev:=-1e20;
 for I:=0 to High(P)do if P[I].Junction=2 then begin Turn:=I;Break end;
 { A fold changes progress backwards along the incoming/outgoing bisector. }
 for I:=0 to High(P)do begin
  Progress:=TVector3.DotProduct(P[I].Position-A,InDir+OutDir);
  Check(Progress>=Prev-0.001,'curve folds backward fixture='+IntToStr(Id));Prev:=Progress;
 end;
 if Continued then begin
  Check(Turn>=0,'admitted turn has no junction gate');
  { Runtime now advances body yaw by rear-axle no-slip, not instantaneous
    path tangents. MotorMotionTests independently validates this integrator.
    Keep the same complete-body capsule oracle and 0.025m tolerance. }
  BodyHeading:=InDir;
  for H:=Turn to Min(High(P)-1,Turn+10)do begin
   Chord:=P[H+1].Position-P[H].Position;Chord.Y:=0;L:=Chord.Length;
   if L<0.00001 then Continue;
   if H=Turn+10 then L:=Min(L,Dim.Z*0.31*6);
   D:=Chord.Normalize;StartHeading:=BodyHeading;Steps:=Max(1,Ceil(L/0.08));
   for I:=0 to Steps do begin
    S:=L*I/Steps;V:=P[H].Position+D*S;
    BodyHeading:=MotorBodyHeading(StartHeading,D*S,Dim.Z*0.31);
    Right:=Vector3(-BodyHeading.Z,0,BodyHeading.X);
    for J:=0 to 20 do for K:=0 to 40 do begin
     X:=Dim.X*(J/20-0.5);Z:=Dim.Z*(K/40-0.5);
     Progress:=Min(Outside(V+Right*X+BodyHeading*Z,R[0]),Outside(V+Right*X+BodyHeading*Z,R[1]));
     if Progress>MaxOutside then begin MaxOutside:=Progress;Worst:=V+Right*X+BodyHeading*Z;WorstCenter:=V;WorstDir:=BodyHeading end;
    end;
   end;
  end;
  if MaxOutside>0.025 then Writeln('worst footprint=',Worst.X:0:6,',',Worst.Z:0:6,' center=',WorstCenter.X:0:6,',',WorstCenter.Z:0:6,' dir=',WorstDir.X:0:6,',',WorstDir.Z:0:6);
  Check(MaxOutside<=0.025,'admitted full footprint leaves rounded road union fixture='+IntToStr(Id)+' outside='+FloatToStr(MaxOutside));
 end else begin
  V:=P[High(P)].Position;
  Check(TVector3.DotProduct(B-V,InDir)>=Dim.Z*0.5-0.025,
   'rejected turn stops nose inside junction fixture='+IntToStr(Id));
 end;
 Writeln('turn fixture=',Id,' model=',Model,' admitted=',Continued,' points=',Length(P),' max_outside=',MaxOutside:0:6);
end;
procedure CacheInvariance;
const Models:array[0..3]of LongWord=(0,7,10,13);
 Starts:array[0..5]of Single=(0,0.25,0.75,0.95,0.99,0.25);
var R:TTravelRoads;Shared,Fresh:TMotorRoadNetwork;A,B:TMotorPath;
 Pass,M,O,T,I,StartIndex:Integer;Reverse:Boolean;
 procedure SamePath;
 var J:Integer;
 begin
  Check(Length(A)=Length(B),'turn cache changes path admission/count');
  for J:=0 to High(A)do begin
   Check((A[J].Position-B[J].Position).Length<0.00001,'turn cache changes body trajectory');
   Check((A[J].RoadCenter-B[J].RoadCenter).Length<0.00001,'turn cache changes road corridor');
   Check((A[J].Distance=B[J].Distance)and(A[J].Speed=B[J].Speed)and(A[J].Width=B[J].Width)
    and(A[J].MinOffset=B[J].MinOffset)and(A[J].MaxOffset=B[J].MaxOffset),'turn cache changes numeric path limits');
   Check((A[J].Junction=B[J].Junction)and(A[J].Signal=B[J].Signal)and(A[J].Stop=B[J].Stop)
    and(A[J].ResumeWay=B[J].ResumeWay)and(A[J].ResumeA=B[J].ResumeA)and(A[J].ResumeB=B[J].ResumeB)
    and(A[J].ResumeT=B[J].ResumeT)and(A[J].ResumeReverse=B[J].ResumeReverse)and(A[J].ResumeLane=B[J].ResumeLane),'turn cache changes metadata');
  end;
 end;
begin
 SetLength(R,2);R[0]:=Road(Vector3(0,2,-80),Vector3(0,6,0),8,1,2);
 R[1]:=Road(Vector3(0,6,0),Vector3(80,10,0),8,2,3);
 for I:=0 to 1 do R[I].Traffic.Flags:=R[I].Traffic.Flags or TRAFFIC_BACKWARD;
 Shared:=TMotorRoadNetwork.Create(R);
 try
  for Pass:=0 to 1 do for T:=0 to High(Starts)do for O:=0 to 1 do for M:=0 to High(Models)do begin
   StartIndex:=O;Reverse:=O=1;
   Fresh:=TMotorRoadNetwork.Create(R);
   try
    A:=Shared.Build(StartIndex,Reverse,Starts[T],1729,Models[M]);
    B:=Fresh.Build(StartIndex,Reverse,Starts[T],1729,Models[M]);SamePath;
    A:=Shared.Build(StartIndex,Reverse,Starts[T],1729,Models[M]);SamePath;
   finally Fresh.Free end;
  end;
 finally Shared.Free end;
 Writeln('PASS cache invariance model/orientation/entry-length/repeated-call cases=96');
end;
var I,J:Integer;
begin try
 CacheInvariance;
 for I:=0 to 2 do begin
  case I of 0:J:=7;1:J:=0;else J:=10 end;
  Fixture(I,Vector3(-190.39322,0,1562.01074),Vector3(-190.37759,0,1557.93262),Vector3(-167.79947,0,1558.10449),4,J);
 end;
 for I:=0 to 1 do for J:=0 to 2 do begin
  Fixture(10+I*3+J,Vector3(0,0,-80),Vector3(0,0,0),Vector3((I*2-1)*80,0,0),4+J*2,0);
  Fixture(20+I*3+J,Vector3(0,0,-80),Vector3(0,0,0),Vector3((I*2-1)*80,0,0),4+J*2,10);
 end;
 Fixture(30,Vector3(0,0,-100),Vector3(0,0,0),Vector3(20,0,100),6,13);
 Fixture(31,Vector3(0,0,-100),Vector3(0,0,0),Vector3(-20,0,100),6,13);
 Fixture(32,Vector3(0,0,-100),Vector3(0,0,0),Vector3(20,0,100),8,13);
 Fixture(33,Vector3(0,0,-100),Vector3(0,0,0),Vector3(-20,0,100),8,13);
 Fixture(34,Vector3(0,0,-100),Vector3(0,0,0),Vector3(20,0,100),10,13);
 Fixture(35,Vector3(0,0,-100),Vector3(0,0,0),Vector3(-20,0,100),10,13);
 Writeln('PASS MotorTurnRegressionTests checks=',Checks);
 except on E:Exception do begin Writeln('FAIL ',E.Message);Halt(1)end end;
end.

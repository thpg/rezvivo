program CameraTrackingTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,GameCameraTracking,GameSimReplay;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S)end;
function Delta(A:Single):Single;
begin while A>Pi do A:=A-2*Pi;while A< -Pi do A:=A+2*Pi;Result:=A end;
procedure Run(FPS:Integer;out YawGain,LateralGain,TurnLag:Double);
var S,Saved,A,B:TCameraTrackingState;I,N:Integer;T,Dt,Yaw,Angle:Double;
 P,D,Right,Offset:TVector3;SY,SX,RY,RX:Double;
begin
 S:=Default(TCameraTrackingState);Dt:=1/FPS;SY:=0;SX:=0;RY:=0;RX:=0;N:=0;
 for I:=0 to FPS*20 do begin
  T:=I*Dt;Yaw:=DegToRad(1)*Sin(2*Pi*1.5*T);
  P:=Vector3(0.12*Sin(2*Pi*1.5*T),0.03*T,8*T);D:=Vector3(Sin(Yaw),0,Cos(Yaw));
  UpdateCameraTracking(S,P,D,8,Dt);
  Check(Abs(S.Position.Y-P.Y)<1e-5,'terrain height lag');
  Right:=Vector3(Cos(S.Yaw),0,-Sin(S.Yaw));Offset:=S.Position-P;
  Check(Abs(TVector3.DotProduct(Offset,Right))<=0.80001,'lateral bound');
  if T>5 then begin SY:=SY+Sqr(S.Yaw);RY:=RY+Sqr(Yaw);SX:=SX+Sqr(S.Position.X);RX:=RX+Sqr(P.X);Inc(N)end;
 end;
 YawGain:=Sqrt(SY/RY);LateralGain:=Sqrt(SX/RX);
 Check((YawGain>0.065)and(YawGain<0.14),'yaw attenuation unexpected');
 Check((LateralGain>0.10)and(LateralGain<0.36),'lateral attenuation unexpected');
 Saved:=S;A:=S;B:=Saved;
 for I:=1 to FPS*2 do begin
  T:=20+I*Dt;D:=Vector3(Sin(T*0.1),0,Cos(T*0.1));P:=Vector3(T,1,T*8);
  UpdateCameraTracking(A,P,D,8,Dt);UpdateCameraTracking(B,P,D,8,Dt);
  Check((A.Position-B.Position).Length<1e-6,'replay position mismatch');Check(Abs(A.Yaw-B.Yaw)<1e-7,'replay yaw mismatch');
 end;
 P:=A.RawPosition+Vector3(50,3,0);UpdateCameraTracking(A,P,Vector3(1,0,0),8,Dt);
 Check((A.Position-P).Length<1e-6,'teleport must reset position');Check(Abs(A.Yaw-Pi/2)<1e-6,'teleport must reset yaw');
 S:=Default(TCameraTrackingState);TurnLag:=0;
 for I:=0 to Ceil((Pi/2)/(8/15)*FPS)do begin
  T:=I*Dt;Angle:=Min(Pi/2,T*8/15);P:=Vector3(15*(1-Cos(Angle)),0,15*Sin(Angle));
  D:=Vector3(Sin(Angle),0,Cos(Angle));UpdateCameraTracking(S,P,D,8,Dt);
  TurnLag:=Max(TurnLag,Abs(Delta(Angle-S.Yaw)));
 end;
 Check(TurnLag<DegToRad(26),'90deg road turn excessive heading lag');
 for I:=1 to FPS*2 do UpdateCameraTracking(S,P,D,0,Dt);
 Check(Abs(Delta(Pi/2-S.Yaw))<DegToRad(1),'sustained turn not followed');
 S:=Default(TCameraTrackingState);
 for I:=0 to FPS*3 do begin P:=Vector3(0,2+I*Dt,8*I*Dt);UpdateCameraTracking(S,P,Vector3(0,0,1),8,Dt);
  Check(Abs(S.Position.Z-P.Z)<1e-6,'straight forward lag');Check(Abs(S.Position.Y-P.Y)<1e-6,'straight height lag');end;
 Writeln('FPS=',FPS,' yaw_gain=',YawGain:0:6,' lateral_gain=',LateralGain:0:6,' turn_lag_deg=',RadToDeg(TurnLag):0:4);
end;
procedure CheckReplayBoundaries;
var H:TSimReplayHistory;C:TSimCheckpoint;S,A,B,CheckpointState,EndState:TCameraTrackingState;I:Integer;
 procedure Step(var V:TCameraTrackingState;N:Integer);
 var T,Y:Double;
 begin
  T:=N/60;Y:=0.2*T+0.05*Sin(T*4);
  UpdateCameraTracking(V,Vector3(0.4*Sin(T*3),0.1*T,5*T),Vector3(Sin(Y),0,Cos(Y)),5,1/60);
 end;
 procedure EqualState(const X,Y:TCameraTrackingState;const Context:string);
 begin
  Check(X.Ready=Y.Ready,Context+' ready');
  Check((X.RawPosition-Y.RawPosition).Length<1e-7,Context+' raw position');
  Check((X.StagePosition-Y.StagePosition).Length<1e-7,Context+' stage position');
  Check((X.Position-Y.Position).Length<1e-7,Context+' output position');
  Check(Abs(Delta(X.StageYaw-Y.StageYaw))<1e-7,Context+' stage yaw');
  Check(Abs(Delta(X.Yaw-Y.Yaw))<1e-7,Context+' output yaw');
 end;
 begin
 H:=TSimReplayHistory.Create;
 try
  S:=Default(TCameraTrackingState);
  for I:=0 to 120 do Step(S,I);
  CheckpointState:=S;C:=TSimCheckpoint.Create;C.Seconds:=2;
  C.CameraChaseTracking:=S;H.Add(C);
  for I:=121 to 150 do Step(S,I);
  EndState:=S;H.CameraEndChaseTracking:=S;
  Check((EndState.RawPosition-CheckpointState.RawPosition).Length<20,'short seek must avoid teleport reset');
  Check(Abs(EndState.StageYaw-EndState.Yaw)>0.001,'fixture must retain both filter poles');
  for I:=151 to 180 do Step(S,I);
  A:=S;A:=H.Find(2).CameraChaseTracking;B:=CheckpointState;
  for I:=121 to 180 do begin Step(A,I);Step(B,I);EqualState(A,B,'short seek continuation') end;
  A:=H.CameraEndChaseTracking;B:=EndState;
  for I:=151 to 210 do begin Step(A,I);Step(B,I);EqualState(A,B,'end-of-recording continuation') end;
  H.Clear;S:=Default(TCameraTrackingState);EqualState(H.CameraEndChaseTracking,S,'clear end state');
  Writeln('PASS replay checkpoint short seek, end-of-recording continuation, both poles, history clear');
 finally H.Free end;
end;
var Y30,Y60,Y120,X30,X60,X120,L30,L60,L120:Double;
begin
 Check(ChaseLooksDown(0,0) and ChaseLooksDown(0,2),'explicit plan view');
 Check(ChaseLooksDown(0.08,-0.01),'near-vertical singularity');
 Check(not ChaseLooksDown(0.08,0.62),'near lateral view pointed at road');
 Check(not ChaseLooksDown(-0.02,-0.55),'near front lateral view pointed at road');
 Check(not ChaseLooksDown(3,0),'rear tracking view');
 CheckReplayBoundaries;
 Run(30,Y30,X30,L30);Run(60,Y60,X60,L60);Run(120,Y120,X120,L120);
 Check(Abs(Y30-Y120)<0.015,'yaw response FPS-dependent');
 Check(Abs(X30-X120)<0.035,'lateral response FPS-dependent');
 Check(Abs(L30-L120)<DegToRad(2),'turn lag FPS-dependent');
 Writeln('PASS CameraTrackingTests attenuation, lateral/height/forward invariants,90degturn,FPS,replay,teleport');
end.

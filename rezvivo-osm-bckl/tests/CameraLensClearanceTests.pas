program CameraLensClearanceTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,CastleTransform,CastleViewport,CastleCameras,
  GameCameraEncounters,GameCinematicCamera,GameCameraRiderClearance;
type TGround=class
  Overpass,Missing:Boolean;
  function Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
end;
function TGround.Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Result:=not Missing;
  Y:=0;
  if Overpass and (ReferenceY>3.9) then Y:=4.7
end;
procedure Check(V:Boolean;const Message:string);
begin if not V then raise Exception.Create(Message)end;
procedure CheckPeopleLens(FPS:Integer;Walking:Boolean);
var
  S,Saved:TPeopleLensState;
  Q:TPeopleLensPath;
  I:Integer;
  Dt,Speed,T,Correction,Prev,PeakRate,Margin,RangeAtPass,Height:Single;
  P,V,Feet,Along:TVector3;
begin
  S:=Default(TPeopleLensState);
  Dt:=1/FPS; Prev:=0; PeakRate:=0;
  Along:=Vector3(0,0,1);V:=Along*9;
  if Walking then begin Height:=1.80;Speed:=0;RangeAtPass:=0.66 end
  else begin Height:=1.88;Speed:=3;RangeAtPass:=1.02 end;
  Margin:=100;
  for I:=0 to 4*FPS do begin
    T:=I*Dt;P:=Vector3(0,1.20,(T-1)*V.Z);
    Feet:=Along*((T-1)*Speed);
    Q.Start(S,P,V,Dt,7,True);
    Q.Offer(Feet,Along,Speed,Height,Walking);
    Correction:=Q.Resolve(S,Dt);
    if I=0 then Check(Correction=0,'premature lift');
    if I=FPS div 2 then Check(Correction>0.1,'lens did not predict crossing');
    PeakRate:=Max(PeakRate,Abs(Correction-Prev)*FPS);
    if Abs(P.Z-Feet.Z)<RangeAtPass then
      Margin:=Min(Margin,P.Y+Correction-Height);
    Prev:=Correction;
  end;
  Check(PeakRate<4.2,'lens jumped at ordinary speed');
  Check(Margin>0.35,'actor in lens at contact');
  Check(Correction=0,'lingering lift after leaving a crowd');

  S:=Default(TPeopleLensState);P:=Vector3(0,1.2,0);
  Q.Start(S,P,V,Dt,9,True);
  Q.Offer(Vector3(0,4,0),Along,0,Height,Walking);
  Q.Offer(Vector3(0,-4,0),Along,0,Height,Walking);
  Q.Offer(Vector3(1.7,0,1),Along,0,Height,Walking);
  Check(Q.Resolve(S,Dt)=0,'unrelated level or person beside lens affected view');
  Q.Start(S,P,V,Dt,9,True);
  Q.Offer(TVector3.Zero,Along,0,Height,Walking);
  Correction:=Q.Resolve(S,Dt);
  Check(Correction>0.95,'no safety reserve for a new subject');
  Saved:=S;
  Q.Start(S,P,V,0,9,True);
  Check(Q.Resolve(S,0)=Correction,'lift drift during pause');
  Q.Start(S,P,V,Dt,10,True);
  Check(Q.Resolve(S,Dt)=0,'lift carried over to a different shot');
  S:=Saved; Q.Start(S,P+Vector3(55,0,0),V,Dt,9,True);
  Check(Q.Resolve(S,Dt)=0,'lift carried over to a new route point');
  WriteLn('PASS lens sweep FPS=',FPS,' walker=',Walking,
    ' min headroom=',Margin:0:3,' max rate=',PeakRate:0:2);
end;

procedure CheckVehicleLens(FPS:Integer;RelativeSpeed:Single);
var S:TPeopleLensState;Q:TPeopleLensPath;P,V,Base,F,Size:TVector3;
    I:Integer;T,Dt,Correction,Prev:Single;
begin
  S:=Default(TPeopleLensState);
  Dt:=1/FPS;Prev:=0;
  F:=Vector3(0,0,1);Size:=Vector3(1.86,1.58,4.90);
  V:=F*(16-RelativeSpeed);
  for I:=0 to 5*FPS do begin
    T:=I*Dt-1.6;Base:=F*(T*16);
    P:=V*T+Vector3(0.35,0.75,0);
    Q.Start(S,P,V,Dt,44,False);
    Q.OfferVehicle(Base,F,Size,16);
    Correction:=Q.Resolve(S,Dt);
    if I=0 then Check(Correction=0,'premature lift over traffic');
    if Abs(P.Z-Base.Z)<2.65 then
      Check(P.Y+Correction>Size.Y+0.35,'camera inside vehicle');
    Check(Abs(Correction-Prev)*FPS<4.5,'abrupt vehicle clearance');
    Prev:=Correction
  end;
  Check(Correction=0,'camera remained high after passing car');
  P:=Vector3(0,0.75,0);
  Q.Start(S,P,V,Dt,45,False);
  Q.OfferVehicle(Vector3(2.4,0,0),F,Vector3(2,2.4,11.0),16);
  Q.OfferVehicle(Vector3(0,4.3,0),F,Size,16);
  Q.OfferVehicle(Vector3(0,-4.3,0),F,Size,16);
  Check(Q.Resolve(S,Dt)=0,'parallel lane or different deck affected camera');
  Q.Start(S,P,V,Dt,46,False);
  Q.OfferVehicle(Vector3(2.25,0,0),Vector3(-1,0,0),Size,0);
  Check(Q.Resolve(S,Dt)>1.2,'cut into stationary crossing car');
  Q.Start(S,P,V,Dt,47,False);
  Check(Q.Resolve(S,Dt)=0,'previous vehicle affected new shot')
end;

var R:TCameraRider;A,B,P,D,U,Base,Expected:TVector3;
  View:TCastleViewport;Target:TCastleTransform;Cam:TCinematicCamera;
  Ground:TGround;FPS,I:Integer;Serial:Cardinal;Saved:TCameraReplayState;
begin
  for FPS in [15,30,60,144] do begin
    CheckVehicleLens(FPS,5.5);CheckVehicleLens(FPS,-12);CheckVehicleLens(FPS,28)
  end;
  for FPS in [30,60,144] do begin
    CheckPeopleLens(FPS,True); CheckPeopleLens(FPS,False)
  end;
  R:=Default(TCameraRider);R.Id:=42;R.Direction:=Vector3(0,0,1);
  R.Position:=Vector3(0,0,0);R.Speed:=0;
  A:=Vector3(-2,1.65,0);B:=Vector3(2,1.65,0);
  Check(CameraCrossesRider(A,B,R,1/30),'swept lens misses head');
  Check(CameraCrossesRider(Vector3(0,1.8,0),Vector3(0,1.8,0),R,0),'stationary lens inside head');
  Check(not CameraCrossesRider(Vector3(0,2.8,0),Vector3(0,2.8,0),R,0),'safe elevated lens rejected');
  Check(not CameraCrossesRider(A+Vector3(0,4,0),B+Vector3(0,4,0),R,0),'different deck rejected');
  R.Position:=Vector3(0,0,2);R.Speed:=120;
  Check(CameraCrossesRider(Vector3(0,1.6,0),Vector3(0,1.6,0),R,1/30),'moving rider crossed a static lens between frames');
  R.Speed:=0;R.Position:=Vector3(0,0,0);R.Direction:=Vector3(1,0,0);
  Check(CameraCrossesRider(Vector3(1.1,1.5,0),Vector3(1.1,1.5,0),R,0),'rotated rider envelope');
  R.OnFoot:=True;
  Check(not CameraCrossesRider(Vector3(1.1,1.5,0),Vector3(1.1,1.5,0),R,0),'walker retained bicycle length');
  View:=TCastleViewport.Create(nil);Target:=TCastleTransform.Create(nil);
  Cam:=TCinematicCamera.Create;Ground:=TGround.Create;
  try
    if View.Camera=nil then begin View.Camera:=TCastleCamera.Create(View);View.Items.Add(View.Camera)end;
    Target.Direction:=Vector3(0,0,1); Target.Translation:=Vector3(0,24,0);
    Cam.Setup(View,Target,nil); Cam.GroundQuery:=@Ground.Query;
    Cam.Enabled:=True; Cam.Update(1/30); Cam.Enabled:=False;
    Ground.Overpass:=True;
    Target.Translation:=Vector3(0,0,30);
    P:=Vector3(0,1.56,25); Cam.ClampCameraAboveGround(P);
    Check(Abs(P.Y-1.56)<0.001,'stale cinematic altitude put chase on bridge');
    Target.Translation:=Vector3(0,4.7,30);
    P:=Vector3(0,4.71,25); Cam.ClampCameraAboveGround(P);
    Check(P.Y>5.15,'failed to clear upper deck');
    Ground.Missing:=True;
    P:=Vector3(0,4.71,25); Cam.ClampCameraAboveGround(P);
    Check(P.Y>5.15,'lost short ground hold');
    Target.Translation:=Vector3(0,0,30);
    P:=Vector3(0,1.56,25); Cam.ClampCameraAboveGround(P);
    Check(P.Y<1.6,'stale bridge sample held on lower road');
    Ground.Missing:=False; Ground.Overpass:=False;
    for FPS in [30,60,144]do begin
      Cam.Enabled:=False;Target.Translation:=Vector3(0,0,0);Target.Direction:=Vector3(0,0,1);
      Cam.Setup(View,Target,nil);Cam.GroundQuery:=@Ground.Query;Cam.AutoSwitch:=False;
      Cam.RiderShotsEnabled:=False;Cam.TargetSpeed:=7;Cam.ClearNearby;Cam.Enabled:=True;
      Cam.ForceMode(cmMoto);Cam.Update(0);View.Camera.GetView(Base,D,U);Serial:=Cam.ShotSerial;
      { A bot moves laterally across the lens, then remains beneath it. }
      R:=Default(TCameraRider);R.Id:=42;R.Direction:=Vector3(1,0,0);R.Speed:=2;
      for I:=1 to FPS*3 do begin
        R.Position:=Vector3(Base.X-2+Min(2,I/FPS*2),0,Base.Z);
        Cam.ClearNearby;Cam.AddNearbyRider(R.Id,R.Position,R.Direction,R.Speed,0);
        Cam.Update(1/FPS);View.Camera.GetView(P,D,U);
        Check(not CameraCrossesRider(P,P,R,0),'camera rendered inside bot');
      end;
      Check(P.Y>=2.799,'lens did not clear helmet '+FloatToStr(P.Y));
      Check(Cam.ShotSerial=Serial+1,'lens guard created repeated cuts');
      Expected:=P;Saved:=Cam.CaptureReplay;Cam.ClearNearby;
      for I:=1 to FPS do Cam.Update(1/FPS);
      View.Camera.GetView(P,D,U);Check(Abs(P.Y-Expected.Y)<0.001,'lens dropped after bot left');
      Cam.RestoreReplay(Saved);Cam.ClearNearby;Cam.Update(0);View.Camera.GetView(P,D,U);
      Check((P-Expected).Length<0.01,'replay lost protected lens position');
      { A new shot may release the held lift; no sweep across a camera cut. }
      { The next shot is a rider shot; the fixture disabled those above. }
      Cam.RiderShotsEnabled:=True;
      Cam.ForceMode(cmFrontQuarterLeft);Cam.Update(0);View.Camera.GetView(P,D,U);
      Check(Cam.Mode=cmFrontQuarterLeft,'new rider shot was not selected');
      Check(Cam.PendingMode=-1,'new rider shot remained pending');
      Saved:=Cam.CaptureReplay;
      Check(Abs(Saved.Shot.LensLift)<0.00001,'new shot retained safety lift state');
      Check(P.Y<2.8,'new clear shot retained previous safety lift');
      Writeln('PASS lens clearance, one cut, held lift and replay at ',FPS,' fps');
    end;
  finally Cam.Free;Ground.Free;Target.Free;View.Free end;
  Writeln('PASS camera lens clearance');
end.

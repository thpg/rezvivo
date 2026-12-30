program CinematicCameraTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, CastleTransform, CastleViewport,
  CastleCameras, GamePath, GameCinematicCamera, GameRideLayout;

type
  TGround = class
    Ready, Missing, CentrePending: Boolean;
    Slope, Offset, EdgeDrop: Single;
    Calls: Integer;
    function Query(X, Z, ReferenceY: Single; out Y: Single): Boolean;
  end;

function TGround.Query(X, Z, ReferenceY: Single; out Y: Single): Boolean;
begin
  Inc(Calls);
  Y := Offset + Z * Slope;
  if Z > 20 then Y := Y + 8;
  if Abs(X)>3 then Y:=Y-EdgeDrop;
  Result := not Missing and (Ready or (Z <= 20)) and
    not (CentrePending and (Abs(X)<2) and (Z>20));
end;

procedure Check(const Value: Boolean; const Msg: string);
begin if not Value then raise Exception.Create(Msg) end;

procedure Near(const A, B, Epsilon: Single; const Msg: string);
begin
  Check(Abs(A - B) <= Epsilon, Format('%s: %.6f vs %.6f', [Msg, A, B]));
end;

var
  View: TCastleViewport;
  Target: TCastleTransform;
  Camera: TCinematicCamera;
  Ground: TGround;
  P, D, U, Prev, BaseDir: TVector3;
  I, J, Cuts, RearFrames: Integer;
  Seen: array[TCameraMode] of Boolean;
  PreviousMode: TCameraMode;
  DesktopFlights,SmallFlights:Integer;
  Saved:TCameraReplayState;

procedure Reset;
begin
  Camera.Enabled := False;
  Target.Translation := Vector3(0, 0, 0);
  Target.Direction := Vector3(0, 0, 1);
  Ground.Ready := True; Ground.Missing := False; Ground.CentrePending:=False;
  Ground.Slope := 0; Ground.Offset := 0; Ground.EdgeDrop:=0;
  Camera.TargetPitchDeg:=0;
  Camera.Setup(View, Target, nil);
  Camera.GroundQuery := @Ground.Query;
  Camera.SmallScreen := False;
  Camera.AutoSwitch := False;
  Camera.Enabled := True;
  Camera.TargetSpeed := 1;
  Camera.ClearNearby;
  Camera.Update(1/60);
end;

procedure MeasureFlights(const Small:Boolean;out Flights:Integer);
var K:Integer;T,LastExit:Single;WasFlying:Boolean;State:TCameraReplayState;
begin
  Reset;
  Camera.SmallScreen:=Small;
  State:=Camera.CaptureReplay;State.HelicopterCooldown:=120;
  Camera.RestoreReplay(State);
  RandSeed:=48291;Camera.AutoSwitch:=True;Camera.TargetSpeed:=7;
  Flights:=0;LastExit:=0;WasFlying:=False;
  { Twenty minutes of timed camera cuts. Measure the outcome rather than
    copying the weighting formula into the test. }
  for K:=1 to 24000 do begin
    T:=K/20;Target.Translation:=Vector3(0,8,100+T*7);
    Camera.Update(0.05);
    if(Camera.Mode=cmHelicopter)and not WasFlying then begin
      Inc(Flights);
      if Small then Check(T-LastExit>=119.9,'Small-screen flights must have a two-minute gap');
    end;
    if(Camera.Mode<>cmHelicopter)and WasFlying then LastExit:=T;
    WasFlying:=Camera.Mode=cmHelicopter;
  end;
end;

begin
  View := TCastleViewport.Create(nil);
  Target := TCastleTransform.Create(nil);
  Ground := TGround.Create;
  Camera := TCinematicCamera.Create;
  try
    if View.Camera = nil then
    begin
      View.Camera := TCastleCamera.Create(View);
      View.Items.Add(View.Camera);
    end;
    Reset;
    Ground.Ready := False;
    Camera.ForceMode(cmRoadside);
    Check(Camera.Mode = cmMoto, 'Pending roadside must not replace the active camera');
    Check(Camera.PendingMode = Ord(cmRoadside), 'Roadside must be pending');
    for I := 1 to 8 do Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'Delayed GPU query must keep the previous shot');
    Ground.Ready := True;
    Camera.Update(1/60);
    Check(Camera.Mode = cmRoadside, 'Ready terrain must activate the new shot');
    View.Camera.GetView(P, D, U);
    Near(P.Y, 9.4, 0.01, 'First roadside frame already uses its own ground');
    Prev := P;
    Target.Translation := Vector3(0, 0.1, 0.4);
    Camera.Update(1/60);
    View.Camera.GetView(P, D, U);
    Near((P-Prev).Length, 0, 0.001, 'No second-frame height pop');
    Writeln('PASS async terrain: no speculative shot and no delayed 8 m pop');

    Reset;
    Ground.Ready := False;
    Camera.ForceMode(cmRoadside);
    for I := 1 to 150 do Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'Unavailable terrain must not activate the shot');
    Check(Camera.PendingMode = -1, 'Unavailable shot must time out without blocking');
    Writeln('PASS missing terrain: bounded preparation, valid shot retained');

    Reset;
    Ground.Slope := 0.5;
    Camera.ForceMode(cmLowTrack);
    Camera.Update(1/60);
    View.Camera.GetView(Prev, D, U);
    for I := 1 to 20 do
    begin
      Target.Translation := Vector3(0, I*0.005, I*0.01);
      Camera.Update(1/60);
      View.Camera.GetView(P, D, U);
      Near(P.Y - Prev.Y, 0.005, 0.001, 'Continuous floor between 30 cm boundaries');
      Prev := P;
    end;
    Camera.TargetSpeed := 0;
    for I := 1 to 200 do Camera.Update(1/60);
    Check(Camera.Mode = cmLowTrack, 'AutoSwitch=false must also disable stop/start cuts');
    Writeln('PASS slope sampling and manual mode lock');

    Reset;
    Camera.ForceMode(cmLowTrack);
    Camera.Update(1/60);
    View.Camera.GetView(Prev, D, U);
    Ground.Offset := -2;
    Camera.Update(1/60);
    View.Camera.GetView(P, D, U);
    Check((Prev.Y-P.Y > 0) and (Prev.Y-P.Y < 0.3), 'A late lower floor must ease down');
    Ground.Offset := 1;
    Camera.Update(1/60);
    View.Camera.GetView(P, D, U);
    Check(P.Y >= 1.5, 'Height smoothing must not cross an uphill surface');
    Writeln('PASS terrain-height damping with hard ground clearance');

    { A camera five metres to one side can hit the street below a flyover.
      The unshifted road is 30 m ahead on a real 10% descent. }
    Reset;
    Ground.Offset:=-8; Ground.Slope:=-0.10; Ground.EdgeDrop:=11;
    Camera.TargetPitchDeg:=-RadToDeg(ArcTan(0.10));
    Ground.CentrePending:=True;
    Camera.ForceMode(cmRoadside);
    Camera.Update(1/60);
    Check((Camera.Mode=cmMoto) and (Camera.PendingMode=Ord(cmRoadside)),
      'Do not expose a shot at the lower level while the lane probe is pending');
    Ground.CentrePending:=False;
    Camera.Update(1/60);
    View.Camera.GetView(P,D,U);
    Check(Camera.Mode=cmRoadside,'Descending bridge must allow a roadside shot');
    Near(P.Y,-3+1.4,0.01,'Bridge shot must use the level of the descending deck');
    Prev:=P;
    Target.Translation:=Vector3(0,-0.5,5);
    Camera.Update(1/60);
    View.Camera.GetView(P,D,U);
    Near((P-Prev).Length,0,0.001,'The corrected bridge camera must stay fixed');

    Reset;
    Ground.Offset:=-8; Ground.Slope:=-0.18;
    Camera.ForceMode(cmRoadside);
    Camera.Update(1/60);
    View.Camera.GetView(P,D,U);
    Near(P.Y,-5.4+1.4,0.01,'A genuine steep road must stay at the local height');

    for PreviousMode:=cmRoadside to cmStandShot do
      if PreviousMode in [cmRoadside,cmLowTrack,cmOrbit,cmStandShot] then
      begin
        Reset;
        Ground.Offset:=-12;
        if PreviousMode=cmRoadside then Ground.Offset:=-20;
        Camera.ForceMode(PreviousMode);
        for I:=1 to 5 do Camera.Update(1/60);
        View.Camera.GetView(P,D,U);
        Check(Camera.Mode=PreviousMode,'A camera on a bridge must remain available');
        Check((P.Y>=0.3) and (P.Y<4),'The lens must stay at rider level over a second road');
      end;
    Writeln('PASS elevated deck, lateral drop, descending grade and fixed bridge shots');

    Reset;
    Camera.ForceMode(cmRoadside);
    Camera.Update(1/60);
    Camera.Enabled := False;
    { Query adds an 8m plateau at Z>20: relocation must stay on its surface. }
    Target.Translation := Vector3(100, 8, 100);
    Camera.Enabled := True;
    Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'Reactivating must not reuse a stale fixed anchor');
    View.Camera.GetView(P, D, U);
    Check((P-Target.Translation).Length < 20, 'Reactivated camera follows current rider');
    Camera.ForceMode(cmStandShot);
    Camera.Update(1/60);
    Ground.Offset := 181;
    Target.Translation := Vector3(100, 189, 100);
    Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'World-height initialization invalidates old anchors');
    View.Camera.GetView(P, D, U);
    Check(P.Y > 181, 'Camera follows the initialized ground level');
    Writeln('PASS resume and world-height relocation');

    Reset;
    Camera.Update(1/60);
    View.Camera.GetView(P, BaseDir, U);
    Camera.AddNearby(Vector3(17.9994, 0, 23.9992));
    Camera.Update(1/60);
    View.Camera.GetView(P, D, U);
    Check((D-BaseDir).Length < 0.001, 'A bot at the collection boundary must fade in');
    Camera.ClearNearby;
    Camera.Update(1/60);
    View.Camera.GetView(P, D, U);
    Check((D-BaseDir).Length < 0.001, 'A disappearing bot must preserve the original aim');
    Writeln('PASS continuous framing at the nearby-rider boundary');

    Reset;
    Camera.AutoSwitch := True;
    Camera.TargetSpeed := 0;
    for I := 1 to 80 do Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'A brief stop must not cut immediately');
    for I := 1 to 20 do Camera.Update(1/60);
    Check(Camera.Mode = cmStandShot, 'A sustained stop uses a prepared stationary shot');
    Camera.TargetSpeed := 0.5;
    for I := 1 to 10 do Camera.Update(1/60);
    Check(Camera.Mode = cmStandShot, 'Stop/start hysteresis must not chatter');
    Camera.TargetSpeed := 1;
    Camera.Update(1/60);
    Check(Camera.Mode = cmMoto, 'Moving resumes the follow shot');
    Writeln('PASS stationary-shot entry and exit hysteresis');

    Reset;
    RandSeed := 48291;
    Camera.AutoSwitch := True;
    Camera.TargetSpeed := 7;
    FillChar(Seen, SizeOf(Seen), 0);
    Cuts := 0; RearFrames := 0; PreviousMode := Camera.Mode;
    { Ten minutes of a real timed camera sequence, including terrain readiness.
      The rear view must remain available without alternating every other cut. }
    for I := 1 to 36000 do
    begin
      Target.Translation := Vector3(0, 8, 100+I*7/60);
      Camera.Update(1/60);
      Seen[Camera.Mode] := True;
      if Camera.Mode=cmMoto then Inc(RearFrames);
      if Camera.Mode<>PreviousMode then Inc(Cuts);
      PreviousMode := Camera.Mode;
    end;
    J := 0;
    for PreviousMode := cmMoto to cmLowTrack do if Seen[PreviousMode] then Inc(J);
    Check(J=5, 'All five moving shots must be used');
    Check(Seen[cmFrontQuarterLeft] and Seen[cmFrontQuarterRight],
      'Both front three-quarter shots must enter the automatic sequence');
    Check(Cuts>55, 'Moving sequence should not stay in a single shot');
    Check((RearFrames>3600) and (RearFrames<16200), 'Rear view should occupy 10-45% of the timed sequence');
    Writeln('PASS moving-shot variety: cuts=', Cuts, ' rear=', RearFrames/360:0:1, '%');

    Check(RideSmallScreen(360,780)and RideSmallScreen(780,360),
      'Phone size policy must survive orientation changes');
    Check(not RideSmallScreen(1280,800)and not RideSmallScreen(1200,600),
      'Tablet/desktop must retain the normal shot frequency');
    Check(not RideSmallScreen(0,0),'Unknown initial size must not count as a phone');
    MeasureFlights(False,DesktopFlights);
    MeasureFlights(True,SmallFlights);
    Check((SmallFlights>0)and(SmallFlights*3<DesktopFlights),
      'Phone aerial shots must remain available but be substantially rarer');
    Writeln('PASS 20-minute sequences: desktop flights=',DesktopFlights,
      ', small-screen flights=',SmallFlights,', minimum gap=120 s');

    Camera.AutoSwitch:=False;
    Camera.ForceMode(cmHelicopter);
    Check(Camera.Mode=cmHelicopter,'Explicit aerial selection must remain available');
    Camera.ForceMode(cmMoto);Camera.Update(7);
    Saved:=Camera.CaptureReplay;
    Camera.Update(9);Camera.RestoreReplay(Saved);
    Near(Camera.CaptureReplay.HelicopterCooldown,Saved.HelicopterCooldown,0.001,
      'Replay must restore the flight cooldown');
    Camera.Enabled:=False;Camera.Enabled:=True;
    Near(Camera.CaptureReplay.HelicopterCooldown,Saved.HelicopterCooldown,0.001,
      'Camera toggles must not reset the flight cooldown');
    Writeln('PASS manual aerial selection, replay and camera toggle');
  finally
    Camera.Free; Ground.Free; Target.Free; View.Free;
  end;
end.

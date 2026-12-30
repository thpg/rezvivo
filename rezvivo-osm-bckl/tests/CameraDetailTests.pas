program CameraDetailTests;
{$mode objfpc}{$H+}
{ Headless exercise of the actual shot selector, forecast, lens protection,
  replay state and moving subjects. No engine window or device needed. }
uses SysUtils,Math,CastleVectors,CastleTransform,CastleViewport,CastleCameras,
  GamePath,GameCameraDetails,GameCinematicCamera,Osm3dCameraPrefetch;

type
  TFixture=class
    V:TCastleViewport;
    T:TCastleTransform;
    C:TCinematicCamera;
    Fan,Dog:TDetailSubject;
    Ready,Blocked,Other:Boolean;
    Queries,Calls,NowFrame,Hz:Integer;
    function Ground(X,Z,Reference:Single;out Height:Single):Boolean;
    function Visible(const A,B:TVector3):Boolean;
    function Warm(const R:TCameraPrefetchRequest):Boolean;
    procedure Offer(var S:TDetailSearch);
    procedure OfferCrowd(var S:TDetailSearch);
    constructor Create;
    destructor Destroy;override;
    procedure Tick(Dt:Single);
  end;

var Checks:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(Why);
end;

function TFixture.Ground(X,Z,Reference:Single;out Height:Single):Boolean;
begin Height:=0;Result:=True end;
function TFixture.Visible(const A,B:TVector3):Boolean;
begin Result:=not Blocked end;
function TFixture.Warm(const R:TCameraPrefetchRequest):Boolean;
begin Result:=Ready end;
procedure TFixture.Offer(var S:TDetailSearch);
var B:TDetailSubject;
begin
  Inc(Queries);
  if Other then begin B:=Fan;B.Id:=9;B.Position.Z:=T.Translation.Z+6;OfferDetail(S,B) end;
  OfferDetail(S,Fan);OfferDetail(S,Dog);
end;

procedure TFixture.OfferCrowd(var S:TDetailSearch);
var B:TDetailSubject;J,K:Integer;
begin
  Inc(Queries);
  { A roadside with gaps, up to 24 fixed spectators and different dogs. }
  if S.Wanted<>dkDog then
  for J:=0 to 23 do begin
    K:=Floor(T.Translation.Z/4)+J-11;
    B:=Fan;B.Id:=1000+K;
    if (S.LockId<>0)and(S.LockId<>B.Id) then Continue;
    if ((K div 12) mod 4)=3 then Continue;
    B.Excited:=(K mod 3)<>0;
    B.Position:=Vector3(-4-0.18*(K mod 5),0,K*4);
    B.Facing:=(T.Translation-B.Position).Normalize;B.Body:=B.Facing;
    OfferDetail(S,B);Inc(Calls);
  end;
  if (S.Wanted<>dkFan) and ((NowFrame div Hz mod 69)<19) then begin
    B:=Dog;
    B.Id:=20+(NowFrame div (Hz*69));
    B.Position:=T.Translation+Vector3(3.1,0,-0.6);
    OfferDetail(S,B);Inc(Calls);
  end;
end;

constructor TFixture.Create;
begin
  inherited;
  V:=TCastleViewport.Create(nil);
  if V.Camera=nil then begin V.Camera:=TCastleCamera.Create(V);V.Items.Add(V.Camera) end;
  T:=TCastleTransform.Create(nil);
  T.Translation:=TVector3.Zero;T.Direction:=Vector3(0,0,1);
  Ready:=True;
  Fan.Kind:=dkFan;Fan.Id:=12;Fan.Position:=Vector3(-4,0,9);
  Fan.Height:=1.52;Fan.Facing:=Vector3(0.6,0,-0.8);Fan.Body:=Fan.Facing;
  Fan.Excited:=True;Fan.WatchingGroup:=True;Fan.CheerLeft:=4.3;
  Dog.Kind:=dkDog;Dog.Id:=16;Dog.Position:=Vector3(3.1,0,8);
  Dog.Height:=0.48;Dog.Facing:=T.Direction;Dog.Velocity:=T.Direction*6;
  Dog.Excited:=True;
  C:=TCinematicCamera.Create;
  C.Setup(V,T,nil);C.GroundQuery:=@Ground;C.ClearPathQuery:=@Visible;
  C.WarmupReady:=@Warm;C.DetailProvider:=@Offer;C.AutoSwitch:=False;
  C.Enabled:=True;C.TargetSpeed:=6;C.Update(1/60);
end;

destructor TFixture.Destroy;
begin C.Free;T.Free;V.Free;inherited end;

procedure TFixture.Tick(Dt:Single);
var P,D,U:TVector3;
begin
  T.Translation:=T.Translation+T.Direction*(C.TargetSpeed*Dt);
  Dog.Position:=Dog.Position+Dog.Velocity*Dt;
  C.Update(Dt);
  V.Camera.GetView(P,D,U);
  Check(P.Y>=0.499,'lens below the surface');
  Check(Abs(D.Length-1)<0.0001,'invalid camera direction');
  Check(Abs(D.Y)<0.89,'vertical lens');
end;

procedure TimedShots(Fps:Integer);
var F:TFixture;P,D,U,Prev,Final,Look:TVector3;I:Integer;S:TCameraReplayState;
  R:TCameraPrefetchRequest;Dt,LastHeight:Single;
begin
  F:=TFixture.Create;
  try
    Dt:=1/Fps;
    F.C.NextMode;F.C.PresentManualShot;
    Check(F.C.Mode=cmCrane,'V must start a crane from the rear');
    F.V.Camera.GetView(P,D,U);LastHeight:=P.Y;
    Check((LastHeight<1.6) and (P.Z< -3) and (P.Z> -5.3) and (D.Y> -0.12),'rise starts at street level');
    for I:=1 to Fps*9 do begin
      Prev:=P;F.Tick(Dt);F.V.Camera.GetView(P,D,U);
      Check(P.Y+0.0002>=LastHeight,Format('crane altitude reversal frame %d, %.4f -> %.4f (%d)',[I,LastHeight,P.Y,Ord(F.C.Mode)]));
      Check((P-Prev).Length<0.7,'crane jump');
      Check(P.Z<F.T.Translation.Z,'lens crossed rider');
      LastHeight:=P.Y;
      if I=Fps*2 then begin
        Check(F.C.Forecast(R),'missing crane forecast');
        Check(R.Views[High(R.Views)].Position.Y>R.Views[0].Position.Y,'flat crane forecast');
      end;
      if I=Fps*4 then begin S:=F.C.CaptureReplay;Look:=F.T.Translation end;
    end;
    Final:=P;
    Check((Final.Y>3.5) and (Final.Y<3.96) and
      ((Final-F.T.Translation).Length<7.2),'rise pulled away from the rider');
    Check((D.Y< -0.31) and (D.Y> -0.50),'rise did not tilt towards the rider');
    F.T.Translation:=Look;F.C.RestoreReplay(S);
    for I:=1 to Fps*5 do F.Tick(Dt);
    F.V.Camera.GetView(P,D,U);
    Check((P-Final).Length<0.02,'crane history is not deterministic');
    F.C.NextMode;F.C.PresentManualShot;Check(F.C.Mode=cmRideBy,'missing side tracking');
    F.V.Camera.GetView(P,D,U);
    Check(P.Z<F.T.Translation.Z,'tracking starts too far forward');
    for I:=1 to Fps*7 do F.Tick(Dt);
    F.V.Camera.GetView(P,D,U);
    Check(P.Z>F.T.Translation.Z,'camera did not pass the rider');
    Check(Abs(P.X)>2,'tracking intersects rider');
    F.C.NextMode;Check(F.C.Mode=cmPortrait,'missing portrait');
    F.Tick(Dt);F.V.Camera.GetView(P,D,U);
    Check(((P-F.T.Translation).Length<3.6) and (P.Y>1.2) and (D.Z<0),'portrait composition');
    F.Dog.Kind:=dkNone;
    F.C.NextMode;Check(F.C.Mode=cmWheel,'unavailable subjects must be skipped');
    F.Tick(Dt);F.V.Camera.GetView(P,D,U);
    Check((P.Y<0.8) and (Abs(P.X)>1.65),'wheel composition');
    Writeln('PASS moving sequence ',Fps,' fps, final height ',Final.Y:0:3);
  finally F.Free end;
end;

procedure Encounters;
var F:TFixture;S:TCameraReplayState;I:Integer;P,D,U,Prev,Expected,Aim:TVector3;
begin
  F:=TFixture.Create;
  try
    F.Ready:=False;
    F.C.ChooseShot(cmSpectator);
    Check((F.C.PendingMode=Ord(cmSpectator)) and (F.C.Mode=cmMoto),'cut shown before warm-up');
    F.C.PresentManualShot;Check(F.C.Mode=cmMoto,'paused cold shot');
    F.Ready:=True;F.C.PresentManualShot;
    Check(F.C.Mode=cmSpectator,'manual fan while paused');
    S:=F.C.CaptureReplay;
    Check((S.Shot.Detail.Subject.Id=12) and (S.ShotAge=0),'missing fan identity');
    F.Other:=True;F.Fan.Facing:=Vector3(0.9,0,-0.436);
    F.V.Camera.GetView(Prev,D,U);
    for I:=1 to 45 do F.Tick(1/60);
    F.V.Camera.GetView(P,D,U);
    FrameDetail(S.Shot.Detail,0.75,(Prev-F.Fan.Position-Vector3(0,1.52-0.12+0.046,0)).Length/1.46,Expected,Aim);
    Check((P-Expected).Length<0.0004,'camera copied the spectator head turn');
    Check(F.C.CaptureReplay.Shot.Detail.Subject.Id=12,'cut changed identity');
    F.Fan.Id:=18;F.Tick(1/60);
    Check(F.C.Mode=cmMoto,'missing fan did not restore follow');
    F.Other:=False;F.Fan.Id:=12;
    F.C.ChooseShot(cmDog);
    F.C.PresentManualShot;Check(F.C.Mode=cmDog,'dog unavailable');
    F.V.Camera.GetView(Prev,D,U);
    for I:=1 to 150 do begin
      F.Tick(1/60);F.V.Camera.GetView(P,D,U);
      Check((P-Prev).Length<0.18,Format('dog camera jitter %d: %.3f m',[I,(P-Prev).Length]));
      Check((P-F.Dog.Position).Length<3.3,'camera lost moving dog');
      Prev:=P;
    end;
    F.Blocked:=True;F.Tick(1/60);
    Check(F.C.Mode=cmMoto,'obstruction must end the detail');
    F.Blocked:=False;F.Dog.Kind:=dkNone;
    F.C.ChooseShot(cmDog);
    Check((F.C.WaitingDetail=dkDog) and (F.C.Mode=cmMoto),'unavailable request stole view');
    F.C.ChooseShot(cmDog);Check(F.C.WaitingDetail=dkNone,'second click must cancel');
    F.C.ChooseShot(cmDog);S:=F.C.CaptureReplay;
    F.C.ChooseShot(cmRideBy);Check(F.C.WaitingDetail=dkNone,'explicit shot did not clear queue');
    F.C.RestoreReplay(S);F.Dog.Kind:=dkDog;
    for I:=1 to 19 do F.Tick(1/60);
    Check((F.C.Mode=cmDog) and (F.C.WaitingDetail=dkNone),'queued dog or replay restore');
    F.Dog.Position.Z:=F.Dog.Position.Z+9;F.Tick(1/60);
    Check(F.C.Mode=cmMoto,'pooled subject teleported');
    F.Dog.Kind:=dkNone;
    F.C.ChooseShot(cmDog);
    Check(F.C.WaitingDetail=dkDog,'expected a queued subject before hiding people');
    F.C.RiderShotsEnabled:=False;
    Check(F.C.WaitingDetail=dkNone,'queue persisted when people were hidden');
    F.C.ChooseShot(cmSpectator);
    Check(F.C.WaitingDetail=dkNone,'hidden crowd accepted a manual request');
    F.C.ChooseShot(cmPortrait);
    Check(F.C.Mode=cmMoto,'portrait while disabled');
    Writeln('PASS identities, subject loss, obstruction, manual queue, pause and replay');
  finally F.Free end;
end;

procedure Relevance;
var F:TFixture;S:TDetailSearch;B:TDetailSubject;Manual:Boolean;
  procedure Admit(Expected:Boolean;const Why:string);
  begin
    S.Best:=Default(TDetailSubject);
    OfferDetail(S,B);
    Check((S.Best.Kind=dkFan)=Expected,Why);
  end;
begin
  F:=TFixture.Create;
  try
    for Manual:=False to True do begin
      S:=Default(TDetailSearch);S.Wanted:=dkFan;S.Manual:=Manual;
      S.Forward:=F.T.Direction;S.Speed:=6;
      B:=F.Fan;Admit(True,'head-on greeting was lost');
      B.Excited:=False;Admit(False,'resting spectator');
      B:=F.Fan;B.WatchingGroup:=False;Admit(False,'unrelated rider');
      B:=F.Fan;B.Body:=-B.Body;Admit(False,'back to the rider');
      B:=F.Fan;B.Facing:=-B.Facing;Admit(False,'turned away from the rider');
      B:=F.Fan;B.CheerLeft:=0.43;Admit(False,'greeting almost over');
      B:=F.Fan;B.Position.Z:=32.96;Admit(False,'Krylatskoye far group');
      B:=F.Fan;B.Position.X:=-9;B.Position.Z:=5;Admit(False,'parallel path');
      B:=F.Fan;B.Position.Y:=3;Admit(False,'different road level');
      B:=F.Fan;B.Position.Z:=-2;B.Body:=Vector3(1,0,0);B.Facing:=B.Body;
      Admit(False,'late cut to a passed spectator');
      B:=F.Fan;S.Speed:=17;Admit(False,'short flash at high speed');
      S.Speed:=1;Admit(False,'too early while climbing');
      S.Speed:=6;B:=F.Fan;B.Position:=Vector3(-3.2,0,8);
      B.Height:=0.79;B.Body:=-B.Body;
      Admit(False,'seated with back to the riders');
      B.Body:=-B.Body;
      Admit(True,'active seated spectator facing the rider');
      S.LockId:=B.Id;
      B.Position:=Vector3(-3,0,2);B.Body:=Vector3(1,0,0);B.Facing:=B.Body;
      Admit(False,'too late after preparation');
      S.Continuing:=True;Admit(True,'lost a live greeting as rider drew level');
      B.Position.Z:=-3;Admit(False,'lingered after rider passed');
      B:=F.Fan;B.Excited:=False;Admit(False,'held on a stopped greeting');
    end;
    F.Fan.Excited:=False;
    F.C.ChooseShot(cmSpectator);
    Check((F.C.WaitingDetail=dkFan) and (F.C.Mode=cmMoto),'wait for a nearby reaction');
    F.Fan.Excited:=True;
    F.Tick(0.26);
    Check(F.C.Mode=cmSpectator,'eligible greeting missed');
    F.Fan.Body:=-F.Fan.Body;F.Tick(1/60);
    Check(F.C.Mode=cmMoto,'hold must end on a turned back');
    F.Fan.Body:=-F.Fan.Body;
    F.Ready:=False;
    F.C.ChooseShot(cmSpectator);
    Check(F.C.PendingMode=Ord(cmSpectator),'prepare greeting');
    F.Fan.WatchingGroup:=False;F.Ready:=True;F.Tick(1/60);
    Check((F.C.Mode=cmMoto) and (F.C.PendingMode<0) and
      (F.C.WaitingDetail=dkFan),'showed stale fan after warm-up');
    F.C.ChooseShot(cmSpectator);
    Check(F.C.WaitingDetail=dkNone,'cancel after missed group');
    Writeln('PASS greetings, distance, face and body, passing window and expiry');
  finally F.Free end;
end;

procedure LensApproach(Mode:TCameraMode;Fps:Integer;Gap:Single=11.45);
var F:TFixture;P,D,U,Prev,R:TVector3;Step,Dt,T,Peak:Single;I,Count:Integer;
begin
  F:=TFixture.Create;
  try
    if Mode=cmWheel then
      F.C.AddNearbyRider(17,Vector3(-1.81,0,-Gap),Vector3(0,0,1),12,0);
    F.C.ChooseShot(Mode);F.C.PresentManualShot;
    F.V.Camera.GetView(Prev,D,U);
    Peak:=0;Dt:=1/Fps;
    if Mode=cmCrane then Count:=3*Fps else Count:=6*Fps;
    for I:=1 to Count do begin
      T:=I*Dt;
      { A rider approaches from behind, alongside the moving camera. }
      if Mode=cmCrane then R:=Vector3(-1.1,0,12*T-Gap)
      else if Mode=cmWheel then R:=Vector3(-1.81,0,12*T-Gap)
      else R:=Vector3(-3.1,0,12*T-24);
      F.C.ClearNearby;F.C.AddNearbyRider(17,R,Vector3(0,0,1),12,0);
      F.Tick(Dt);F.V.Camera.GetView(P,D,U);
      Step:=Abs(P.Y-Prev.Y)*Fps;Peak:=Max(Peak,Step);
      if (Abs(P.X-R.X)<0.7) and (Abs(P.Z-R.Z)<1.25) then
        Check(P.Y>2.35,'camera inside passing cyclist');
      if Mode=cmCrane then Check(P.Y+0.001>=Prev.Y,'rising camera dipped after avoiding rider');
      Prev:=P;
    end;
    Writeln('lens approach mode=',Ord(Mode),' fps=',Fps,' peak m/s=',Peak:0:3);
    Check(Peak<5.5,'one-frame lens displacement on approach');
  finally F.Free end;
end;

procedure Automatic(Kind:TDetailKind);
var F:TFixture;I:Integer;Entered,Returned:Boolean;Expected:TCameraMode;
begin
  F:=TFixture.Create;
  try
    F.C.AutoSwitch:=True;
    if Kind=dkFan then begin
      F.Dog.Kind:=dkNone;F.Fan.Position.Z:=31;Expected:=cmSpectator;
    end else Expected:=cmDog;
    Entered:=False;Returned:=False;
    for I:=1 to 530 do begin
      F.Tick(1/60);
      if F.C.Mode=Expected then Entered:=True;
      if Entered and (F.C.Mode=cmMoto)then Returned:=True;
    end;
    Check(Entered and Returned,'missing automatic shot or return');
    Check(F.Queries<300,'unbounded population scans');
    Writeln('PASS automatic encounter ',Ord(Kind),' and return, queries ',F.Queries);
  finally F.Free end;
end;

procedure LongRide(Hz,N:Integer; Compact:Boolean);
var F:TFixture; I,J,Prev,MaxFrames,K:Integer;
    Dt,Z,TopGap,FrameDiff:Single;
    PP,P,D,U,R:TVector3;
    Start,Duration,Current,Locked,LastFan,LastDog:QWord;
    Captured:TCameraReplayState;
    Counts,Frames:array[TCameraMode]of Integer;
    Mode,Last:TCameraMode;
    LastCut:Cardinal;
    Warmed,Occluded,Changes,DetailCuts,Raises:Integer;
    Peak:array[TCameraMode]of Single;
begin
  RandSeed:=106202612;
  F:=TFixture.Create;
  FillChar(Peak,SizeOf(Peak),0);Raises:=0;
  FillChar(Counts,SizeOf(Counts),0);FillChar(Frames,SizeOf(Frames),0);
  try
    PP:=TVector3.Zero;F.C.DetailProvider:=@F.OfferCrowd;
    F.Hz:=Hz;Dt:=1.0/Hz;F.C.SmallScreen:=Compact;
    F.C.AutoSwitch:=True;Last:=F.C.Mode;Prev:=0;MaxFrames:=0;
    LastCut:=0;Locked:=0;TopGap:=0;Changes:=0;DetailCuts:=0;
    LastFan:=0;LastDog:=0;Warmed:=0;Occluded:=0;
    Start:=GetTickCount64;
    for I:=1 to N*Hz do begin
      F.NowFrame:=I;
      { Periodically delay preparation and block the sight line. Riders
        move in both directions. Wrap each lane well outside lens range. }
      F.Ready:=((I mod (Hz*41))>Hz*0.68);
      if not F.Ready then Inc(Warmed);
      F.Blocked:=(I mod (Hz*29)<Hz*0.22);
      if F.Blocked then Inc(Occluded);
      F.C.ClearNearby;
      for J:=0 to 15 do begin
        K:=I+J*271;
        if Odd(J) then begin
          Z:=K mod (Hz*23)*4.0/Hz-46;
          R:=Vector3(1.05+J*0.085,0,F.T.Translation.Z+Z);
          F.C.AddNearbyRider(J+1,R,Vector3(0,0,1),10,0);
        end else begin
          Z:=K mod (Hz*13)*12.0/Hz-78;
          R:=Vector3(-1.3-J*0.096,0,F.T.Translation.Z-Z);
          F.C.AddNearbyRider(17+J,R,Vector3(0,0,-1),6,0);
        end;
      end;
      F.Tick(Dt);
      F.V.Camera.GetView(P,D,U);Mode:=F.C.Mode;
      Check(not IsNan(P.X+P.Y+P.Z+D.X+D.Y+D.Z) and (P.LengthSqr<1.0e11),'lens coordinates');
      if (I=1)or(Mode<>Last)then begin
        if I<>1 then MaxFrames:=Max(MaxFrames,I-Prev);
        Prev:=I;Inc(Counts[Mode]);if I>1 then Inc(Changes);
      end;
      if (I>1)and(Mode=Last)and(LastCut<>F.C.ShotSerial)and(Mode in TimedCameraShots)then begin
        Inc(Raises);
        Captured:=F.C.CaptureReplay;
        Writeln('safety hz=',Hz,' time=',I/Hz:0:2,' mode=',Ord(Mode),' prev=',PP.Y:0:3,' now=',P.Y:0:3,' offset=',Captured.Shot.LensLift:0:3);
      end;
      if (F.C.ShotSerial<>LastCut)or(I=1)then begin
        Locked:=0;LastCut:=F.C.ShotSerial;
      end else if Mode in TimedCameraShots then begin
        FrameDiff:=Abs(P.Y-PP.Y);TopGap:=Max(TopGap,FrameDiff);
        if FrameDiff>Peak[Mode]then begin
          Captured:=F.C.CaptureReplay;Peak[Mode]:=FrameDiff;
          if FrameDiff*Hz>5.5 then Writeln('fast hz=',Hz,' time=',I/Hz:0:3,' mode=',Ord(Mode),' t=',Captured.Shot.Age:0:3,' y=',P.Y:0:3,' prev=',PP.Y:0:3,' speed=',(P.Y-PP.Y)*Hz:0:2,' lift=',Captured.Shot.Guard.Lift:0:3);
        end;
      end;
      Inc(Frames[Mode]);
      if Mode in [cmSpectator,cmDog] then begin
        Captured:=F.C.CaptureReplay;Current:=Captured.Shot.Detail.Subject.Id;
        if Locked=0 then begin
          Locked:=Current;
          if Mode<>Last then begin
            Inc(DetailCuts);
            if Mode=cmDog then begin
              Check(LastDog<>Locked,'automatic repeat dog');LastDog:=Locked;
            end else begin
              Check(LastFan<>Locked,'automatic repeat fan');LastFan:=Locked;
            end;
          end;
        end;
        Check((Current>0)and(Locked=Current),'target swapped');
      end;
      PP:=P;Last:=Mode;
    end;
    Duration:=GetTickCount64-Start;
    Writeln('Summary hz=',Hz,' seconds=',N,' small=',Ord(Compact),' frames=',N*Hz,
      ' mode_changes=',Changes,' subject_cuts=',DetailCuts,' max_dwell_s=',Max(MaxFrames,N*Hz-Prev)/Hz:0:3,
      ' max_tracking_vertical_step_m=',TopGap:0:4,' scans=',F.Queries,' offers=',F.Calls,
      ' raises=',Raises,' delayed_frames=',Warmed,' blocked_frames=',Occluded,' wall_ms=',Duration);
    for Mode:=Low(Mode)to High(Mode)do
      if Counts[Mode]>0 then Writeln('Mode ',Ord(Mode),' ',Counts[Mode],' ',Frames[Mode],' peak=',Peak[Mode]*Hz:0:3);
    Check((Counts[cmDog]>0) and (Counts[cmSpectator]>0),'missing encounters');
    Check(Max(MaxFrames,N*Hz-Prev)/Hz<31,'director stuck');
    Check(Raises=0,'last-resort lens jump during a continuous shot');
    Check(TopGap*Hz<6,'unexpected vertical speed in dense traffic');
    Check(Changes>N/20,'insufficient variety');
  finally F.Free end;
end;

procedure SeatedCrowd(Scale:Single;Mirror:Integer);
var Shot:TDetailShot;Crowd:TDetailForeground;Search:TDetailSearch;
    Seated,Near:TDetailSubject;Eye,Aim,Axis,Relative:TVector3;
    I:Integer;Clearance,Nearest,Forward,Radius,Before:Single;
  function Gap(Age:Single):Single;
  begin
    FrameDetail(Shot,Age,Scale,Eye,Aim);
    Axis:=Eye-Aim;Axis.Y:=0;Radius:=Axis.Length;Axis:=Axis/Radius;
    Relative:=Near.Position-Aim;Relative.Y:=0;
    Forward:=TVector3.DotProduct(Axis,Relative);
    if (Forward<=0) or (Forward>Radius) then Exit(100);
    Result:=Abs(Axis.X*Relative.Z-Axis.Z*Relative.X);
  end;
begin
  { Krylatskoye at 59 s. A standing neighbour 1.7 m in front of a
    seated spectator occupied the centre for much of the shot. }
  Seated:=Default(TDetailSubject);
  Seated.Kind:=dkFan;Seated.Id:=3;Seated.Height:=0.782;
  Seated.Facing:=Vector3(Sin(-3.271)*Mirror,0,Cos(-3.271));
  Near:=Seated;Near.Id:=1;Near.Height:=1.56;
  Near.Position:=Vector3(0.776*Mirror,0.043,-1.519);
  Search:=Default(TDetailSearch);
  Crowd.Count:=0;Search.Foreground:=@Crowd;
  Search.Forward:=Vector3(0,0,-1);
  Search.Manual:=True;
  OfferDetail(Search,Seated);OfferDetail(Search,Near);
  Check(Crowd.Count=2,'missing neighbour');
  Shot:=Default(TDetailShot);Shot.Wide:=True;Shot.Side:=Mirror;
  Check(UpdateDetail(Shot,Seated,0),'no seated anchor');
  Before:=Gap(0);
  Check(Before<0.12,'obstruction fixture must cover its subject');
  Check(FitSpectatorView(Shot,Crowd,Scale),'no clear arc');
  Nearest:=100;
  for I:=0 to 216 do begin
    Clearance:=Gap(I/60);
    Nearest:=Min(Nearest,Clearance);
    Check(Clearance>0.63,'foreground crossed the seated subject');
    Check(Eye.Y>0.98,'seated camera at knee height');
    Check(Shot.Subject.Id=Seated.Id,'changing subject instead of angle');
  end;
  Writeln('PASS seated fan scale=',Scale:0:2,' side=',Mirror,
    ' original gap=',Before:0:3,' fitted minimum=',Nearest:0:3);
  Crowd.Count:=0;OfferDetail(Search,Seated);
  Shot.Side:=Mirror;Shot.PanOffset:=0;
  Check(FitSpectatorView(Shot,Crowd,Scale) and (Shot.Side=Mirror) and
    (Shot.PanOffset=0),'empty foreground changed view');
  OfferForeground(Search,0,Near.Position,TVector3.Zero,1.7);
  Check(FitSpectatorView(Shot,Crowd,Scale) and (Gap(0)>0.63),'walkers must count too');
  Crowd.Count:=0;OfferDetail(Search,Seated);
  Shot.Side:=Mirror;Shot.PanOffset:=0;
  OfferForeground(Search,0,Near.Position+Vector3(0,-2.4,0),TVector3.Zero,1.7);
  Check(FitSpectatorView(Shot,Crowd,Scale) and (Shot.Side=Mirror) and
    (Shot.PanOffset=0),'person below sight line moved the camera');
end;

procedure BlockedPan(Fps:Integer);
var F:TFixture;P,D,U,Last:TVector3;I:Integer;
begin
  F:=TFixture.Create;
  try
    F.C.ChooseShot(cmRideBy);F.C.PresentManualShot;
    for I:=1 to 2*Fps do F.Tick(1/Fps);
    F.V.Camera.GetView(Last,D,U);
    F.Ready:=False;
    { Obstruction is shorter than preparation of the return. There must
      be no one-frame catch-up to the abandoned pan in the gap. }
    for I:=1 to Fps div 2 do begin
      F.Blocked:=I<=Fps div 5;
      F.Tick(1/Fps);F.V.Camera.GetView(P,D,U);
      Check((P-Last).Length<0.0001,'abandoned tracking shot resumed');
    end;
    F.Ready:=True;F.Tick(1/Fps);
    Check(F.C.Mode=cmMoto,'delayed return did not finish');
  finally F.Free end;
end;

procedure LatePass(Fps:Integer);
begin
  { A near edge crosses the rising camera before the predicted centre.
    The second case exercises a low camera settling back to the cranks. }
  Writeln('Late approach and wheel return ',Fps,' fps');
  LensApproach(cmCrane,Fps,19);
  LensApproach(cmWheel,Fps,8.5);
end;

procedure ColdRise;
var F:TFixture;I:Integer;P,D,U:TVector3;R,S:TCameraPrefetchRequest;Path:TCameraPrefetchPath;
begin
  F:=TFixture.Create;
  try
    F.Ready:=False;
    F.V.Camera.GetView(P,D,U);
    F.C.ChooseShot(cmCrane);F.C.PresentManualShot;
    Check(F.C.Mode=cmMoto,'unprepared rise was admitted');
    Check(F.C.Forecast(R) and R.RearLiftTransition,'missing pending rear rise');
    Check(CameraRiseTracksFollow(R,P,D),'normal lift did not share the rear view');
    Check(not CameraRiseTracksFollow(R,P,-D),'different live direction');
    Check(not CameraRiseTracksFollow(R,P+Vector3(10,0,0),D),'different live position');
    S:=R;S.FollowOnly:=True;
    Check(not CameraRiseTracksFollow(S,P,D),'return cut borrowed incomplete tiles');
    S:=R;S.RearLiftTransition:=False;
    Check(not CameraRiseTracksFollow(S,P,D),'unrelated cut');
    S:=R;S.SecondsToCut:=3;
    Check(not CameraRiseTracksFollow(S,P,D),'speculative future cut');
    S:=R;S.Views[5].Position.Y:=S.Views[5].Position.Y+12;
    Check(not CameraRiseTracksFollow(S,P,D),'high flyover');
    S:=R;S.Views[8].Direction:=-S.Views[8].Direction;
    Check(not CameraRiseTracksFollow(S,P,D),'changed forecast heading');
    Path:=BuildCameraPrefetchPath(R);
    Check(CameraTileBeyondRise(Path,Vector3(1230,0,-2450),Vector3(3680,0,2)),'far background');
    Check(CameraTileBeyondRise(Path,Vector3(-1230,0,-2450),Vector3(-3680,0,2)),'mirrored background');
    Check(not CameraTileBeyondRise(Path,Vector3(-800,0,-2450),Vector3(-3250,0,2)),'near edge, distant centre');
    Check(not CameraTileBeyondRise(Path,Vector3(-1200,0,17),Vector3(1250,0,2467)),'crossing a seam');
    Check(not CameraTileBeyondRise(Path,Vector3(-1200,0,Path.Maximum.Z+1000),
      Vector3(1250,0,Path.Maximum.Z+3450)),'last forecast sample or boundary ignored');
    PublishCameraPrefetch(R);
    SetCameraPrefetchReady(R.Owner,R.Serial,True);
    Check(CameraPrefetchReady(R.Owner,R.Serial),'normal lift coverage');
    S:=R;S.RearLiftTransition:=False;PublishCameraPrefetch(S);
    Check(not CameraPrefetchReady(S.Owner,S.Serial),'other view reused partial coverage');
    F.C.ChooseShot(cmRideBy);F.C.PresentManualShot;
    Check(F.C.Forecast(S) and not S.RearLiftTransition,'lateral shot shared the old background');
    F.Ready:=True;F.C.PresentManualShot;
    Check(F.C.Mode=cmRideBy,'lateral shot never resumed');
    F.Ready:=False;F.C.ChooseShot(cmCrane);F.C.PresentManualShot;
    Check(F.C.Forecast(S) and not S.RearLiftTransition,'lift after side shot');
    F.Ready:=True;F.C.PresentManualShot;
    for I:=1 to 540 do F.Tick(1/60);
    F.V.Camera.GetView(P,D,U);
    Check((F.C.Mode=cmCrane)and(P.Y>3.5),'missing upper tracking view');
    F.Ready:=False;F.C.ChooseShot(cmHelicopter);F.C.PresentManualShot;
    Check(F.C.Forecast(S) and not S.RearLiftTransition,'aerial view borrowed the lifted background');
    F.C.ChooseShot(cmMoto);F.C.PresentManualShot;
    Check((F.C.Mode=cmCrane)and F.C.Forecast(S)and S.RearLiftTransition,
      'return from the upper tracking height not prepared');
    Check(CameraRiseTracksFollow(S,P,D),'lower tracking height lost the common backdrop');
    S.FollowOnly:=True;
    Check(not CameraRiseTracksFollow(S,P,D),'shared background certified an independent return');
    F.Ready:=True;F.C.PresentManualShot;
    Check(F.C.Mode=cmMoto,'normal rear view not restored');
    Writeln('PASS both rear heights share only the far background of a matching live follow view');
  finally F.Free end;
end;

procedure SideClearance(Width,Shift:Single;Mode:TCameraMode);
var F:TFixture;Path:TGamePath;P,D,U:TVector3;I:Integer;FirstSide,Travel:Single;
begin
  Path:=TGamePath.Create;F:=TFixture.Create;
  try
    Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,160)],[Width,Width]);
    F.T.Translation:=Vector3(-Shift,0,0);
    F.C.Setup(F.V,F.T,Path);F.C.Update(1/60);
    F.C.ForceMode(Mode);F.C.PresentManualShot;
    Check(F.C.Mode=Mode,'side camera not admitted');
    FirstSide:=0;
    for I:=1 to 90 do begin
      F.Tick(1/30);
      F.V.Camera.GetView(P,D,U);
      Travel:=P.X-F.T.Translation.X;
      if I=1 then FirstSide:=Travel;
      Check(Travel*FirstSide>0,'tracking camera changed sides');
      if Abs(P.X)>0.5*Width-0.35 then WriteLn('out ',Ord(Mode),' i=',I,' lens=',P.X:0:3,' rider=',F.T.Translation.X:0:3,' width=',Path.RoadWidthAt(Path.Position):0:2,' forward=',Path.FollowDirectionXZ(Path.Position).Z:0:3);
      Check(Abs(P.X)<=0.5*Width-0.35,'camera beyond the rail');
      if Mode in [cmLowTrack,cmRideBy] then begin
        Check(Abs(Travel)>2.0,'side shot collapsed against rider');
        if Abs(Shift)>0.1 then Check(Travel*Shift>0,'did not choose the clear side')
      end;
    end
  finally F.Free;Path.Free end
end;

begin
  SideClearance(8.7,2.175,cmRideBy);
  SideClearance(10.5,2.625,cmLowTrack);
  SideClearance(10.5,2.625,cmWheel);
  SideClearance(8.7,2.175,cmFrontQuarterRight);
  SideClearance(8.7,-2.175,cmFrontQuarterLeft);
  SideClearance(8.7,-2.175,cmRideBy);
  SideClearance(12.0,0,cmLowTrack);
  ColdRise;
  Relevance;
  TimedShots(30);TimedShots(60);TimedShots(120);
  LensApproach(cmCrane,30);LensApproach(cmCrane,60);LensApproach(cmCrane,120);
  LensApproach(cmRideBy,30);LensApproach(cmRideBy,60);LensApproach(cmRideBy,120);
  LatePass(30);LatePass(60);LatePass(120);
  BlockedPan(30);BlockedPan(60);BlockedPan(120);
  SeatedCrowd(1.04,1);SeatedCrowd(1.04,-1);SeatedCrowd(2.4,1);
  Encounters;
  Automatic(dkFan);Automatic(dkDog);
  if (ParamCount>0)and(ParamStr(1)='--long') then begin
    LongRide(30,1800,True);LongRide(60,3600,False);LongRide(120,1800,False);
  end;
  Writeln('PASS camera detail checks ',Checks);
end.

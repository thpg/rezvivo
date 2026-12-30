program WorkoutGateForecastTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,WorkoutFile,GamePath,GameFitLoadProfile,
  GamePhysicsCommon,GameWorkoutPlayer,GameWorkoutGateGuide,GameWorkoutGateForecast,GameWorkoutGateRoad,GameRoadGrade;

procedure Check(Ok:Boolean;const Message:String);
begin if not Ok then raise Exception.Create(Message);end;

{ A measured simulation at 120 Hz, independent of the quarter-second
  forecast, with a precise stage clock. The route has a zero rendering
  datum. All load changes come from its source profile. }
procedure Trial(const Name:String;Low,High,StartSpeed,Grade,Offset:Single;
  const Fps:Integer;const Free,Noise:Boolean;const Duration:Integer=24;const FixedPower:Single=-1;
  const TransitionFrom:Single=-1;const TransitionSeconds:Single=2.2);
const StartX=150.0;Hz=120;
var Player:TWorkoutPlayer;Plan:TWorkoutFile;Stage:TWorkoutSegment;
    Guide:TWorkoutGateGuide;Route:TGamePath;State:TPhysicsState;
    H,D:TFitLoadValues;Pos:TPathPosition;X,FirstX,FirstSpeed,V:Double;
    I,J:Integer;Power,NowGrade,S,Y,A,PowerAhead,FirstAhead,Travel,FlatError,
      Prev,Change,MaxJump,TrueSlope:Single;
begin
  Plan:=TWorkoutFile.Create;Player:=TWorkoutPlayer.Create;
  Guide:=TWorkoutGateGuide.Create;Route:=TGamePath.Create;State:=TPhysicsState.Create;
  try
    if Free then Stage:=Plan.AddSegment(wskFreeRide)
    else Stage:=Plan.AddSegment(wskRamp);
    Stage.Duration:=Duration;Stage.PowerLow:=Low/250;Stage.PowerHigh:=High/250;
    Stage:=Plan.AddSegment(wskSteady);Stage.Duration:=60;Stage.PowerLow:=1.6;
    Player.Start(Plan,250,False,False);
    if not Free then begin
      PowerAhead:=Player.TargetWattsAhead(100);
      Check(Abs(PowerAhead-High)<0.001,'The next interval cannot propel the rider before its start');
      Check((Player.Index=0) and (Player.StageTime=0),'Prediction moved the workout clock');
    end;
    Route.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(1000,0,1000),Vector3(0,0,1000)],[7,7,7,7]);
    SetLength(H,401);SetLength(D,401);
    for I:=0 to 400 do begin
      D[I]:=10*I;
      H[I]:=120+Grade*0.01*EnsureRange(Min(D[I]-205,800-D[I]),0.0,170.0);
    end;
    Route.SetFitLoadProfile(BuildFitLoadProfile(D,H),[0,100,200,300]);
    Pos:=Default(TPathPosition);X:=StartX;V:=StartSpeed;
    FirstX:=-1;FirstSpeed:=0;FirstAhead:=0;MaxJump:=0;Prev:=0;
    for I:=0 to Duration*Fps+1 do begin
      if I>0 then begin
        for J:=1 to Hz div Fps do begin
          Power:=Low+(High-Low)*((I-1)/Fps+J/Hz)/Duration+Offset;
          if FixedPower>=0 then Power:=FixedPower;
          if TransitionFrom>=0 then
            Power:=Power+(TransitionFrom-Low)*Max(0.0,1.0-((I-1)/Fps+J/Hz)/TransitionSeconds);
          if Noise then Power:=Power+26*Sin(2*Pi*((I-1)/Fps+J/Hz)*1.3);
          Pos.T:=X/1000;
          Check(Route.FitLoadAtPosition(Pos,NowGrade,S,Y),'Missing synthetic profile');
          TrueSlope:=RadToDeg(ArcTan(NowGrade*0.01));
          A:=ComputeCyclingAcceleration(Power,V,State.AvatarMass,State.DragCoefficient,
            State.FrontalArea,State.RollingResistance,TrueSlope,1/Hz);
          V:=Max(0.0,V+A/Hz);
          X:=X+V/Hz;
        end;
        Player.Step(1/Fps,True,True,True);
      end else begin
        Power:=Low+Offset;TrueSlope:=0;
        if FixedPower>=0 then Power:=FixedPower;
        if TransitionFrom>=0 then Power:=TransitionFrom;
      end;
      State.AppliedPowerWatts:=Power;State.CurrentSlopeAngle:=TrueSlope;
      State.CurrentSpeed:=V;
      Pos.T:=X/1000;Route.Position:=Pos;
      Guide.Update(Player,Route,Vector3(X,120,1.3),Vector3(1,0,0),V,1/Fps,True,State);
      Check((Route.Position.Segment=0) and (Route.Position.T=Pos.T),'Prediction mutated the real route');
      Check((State.AppliedPowerWatts=Power) and (Abs(State.CurrentSpeed-V)<0.00001),'Prediction mutated the rider');
      if Guide.Crossings>0 then Break;
      if not Guide.Upcoming.Visible then Continue;
      if FirstX<0 then begin
        FirstX:=X;FirstSpeed:=V;FirstAhead:=Guide.Upcoming.DistanceAhead;
        Check(Abs(Guide.Upcoming.Remaining-20)<=1.01/Fps,'Window opened at the wrong time');
      end else begin
        Change:=Abs(Guide.Upcoming.Position.X-Prev);
        MaxJump:=Max(MaxJump,Change);
      end;
      Prev:=Guide.Upcoming.Position.X;
    end;
    Check(Guide.Crossings=1,'Missing crossing');
    Travel:=Guide.CrossingPoint.X-FirstX;
    FlatError:=FirstSpeed*20-Travel;
    Writeln(Name,' ',Fps,' fps', ' actual=',Travel:0:2,' first=',FirstAhead:0:2,
      ' error=',Guide.FirstError:0:3,' const-v=',FlatError:0:2,
      ' corrections=',Guide.TotalCorrections:0:2,' jump=',MaxJump:0:3,' end=',Guide.LastPlaneGap:0:3);
    Check(Abs(Guide.FirstError-(FirstAhead-Travel))<0.003,'Diagnostic uses a different station');
    Check(Abs(Guide.FirstError)<1.50,'20-second forecast missed by more than 1.5 m');
    Check(Guide.TotalCorrections<2.8,'Excessive arch motion');
    Check(Guide.LastPlaneGap<0.08,'Arch visibly drifted on the last rendered frame');
    Check(MaxJump<0.30,'Arch jumped between frames');
  finally
    State.Free;Route.Free;Guide.Free;Player.Free;Plan.Free;
  end;
end;

{ On a bend the odometer measures the lane arc; the gate is built at
  the station of the road centre. Hold 9 m/s with the exact level-road
  wattage for the displaced lane radius. }
procedure CircularLane(Offset:Single);
const Radius=112.0;Speed=9.0;N=720;Time=20;
var Plan:TWorkoutFile;Player:TWorkoutPlayer;Route:TGamePath;State:TPhysicsState;
    Pred:TWorkoutGateForecast;Stage:TWorkoutSegment;P:TPathPosition;
    Line:array[0..N-1] of TVector3; Width:array[0..N-1] of Single;
    K:Integer;A,Expected,D,Power:Single;
begin
  Plan:=TWorkoutFile.Create;Player:=TWorkoutPlayer.Create;
  Route:=TGamePath.Create;State:=TPhysicsState.Create;
  try
    for K:=0 to N-1 do begin
      A:=K*2*Pi/N;Line[K]:=Vector3(Radius*Cos(A),12,Radius*Sin(A));Width[K]:=10;
    end;
    Route.LoadFromMemory(Line,Width);Route.LastLaneOffsetM:=Offset;
    P:=Default(TPathPosition);P.Segment:=N-18;
    Power:=Speed*(State.AvatarMass*Gravity*State.RollingResistance+Sqr(Speed)*
      (0.5*AirDensity*State.DragCoefficient*State.FrontalArea+TurnDragFactor/(Radius-Offset)));
    Stage:=Plan.AddSegment(wskSteady);
    Stage.Duration:=Time;Stage.PowerLow:=Power/250;Stage.PowerHigh:=Stage.PowerLow;
    Player.Start(Plan,250,False,False);
    Pred:=Default(TWorkoutGateForecast);
    Pred.Observe(Player,Power,0,True);
    D:=Pred.Distance(Player,Route,State,P,Speed,Time);
    Expected:=Time*Speed*Radius/(Radius-Offset);
    Writeln('circle offset=',Offset:0:1,' expected=',Expected:0:2,' first=',D:0:2,' difference=',D-Expected:0:3);
    Check(Abs(D-Expected)<0.23,'Incorrect inner or outer lane distance');
  finally
    State.Free;Route.Free;Player.Free;Plan.Free;
  end;
end;

type
  TGateDeck=class
    Reads:Integer;
    Shift,UnavailableFrom,WrongDeckFrom:Single;
    function Level(X:Single):Single;
    function Load(X,Z,GroundY:Single):Single;
    function Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
  end;

function TGateDeck.Level(X:Single):Single;
begin
  { A descending ramp to a bore and an exit ramp. The GPX itself is flat. }
  Result:=132+Shift-0.085*EnsureRange(X-160,0.0,66.0)+0.085*EnsureRange(X-276,0.0,66.0);
end;

function TGateDeck.Load(X,Z,GroundY:Single):Single;
begin
  Result:=132+Shift+(GroundY-132-Shift)*0.23;
end;

function TGateDeck.Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Inc(Reads);Y:=Level(X);
  if (WrongDeckFrom>0) and (X>=WrongDeckFrom) then Y:=Y+6;
  { Emulate a second stacked road. A query anchored to rider altitude
    throughout the whole ramp would incorrectly pick the upper level. }
  if (X>234) and (X<269) and (ReferenceY>Y+4) then Y:=Y+5;
  Result:=(UnavailableFrom<=0) or (X<UnavailableFrom);
end;

procedure RoadTrial;
const StartX=150.0;Speed=6.1;Power=238.0;Horizon=20;Hz=120;
var Player:TWorkoutPlayer;Plan:TWorkoutFile;Stage:TWorkoutSegment;
    Road:TGateDeck;Route:TGamePath;State:TPhysicsState;P:TPathPosition;
    F:TWorkoutGateForecast;Input:TGateRoadSource;X,V:Double;Pitch,A,D,Flat,Y,WithFit:Single;
    H,S:TFitLoadValues;I,Count:Integer;
    Corrected:TWorkoutGateForecast;G:TRoadGrade;Mesh,Forecast:Single;
begin
  Plan:=TWorkoutFile.Create;Player:=TWorkoutPlayer.Create;
  Route:=TGamePath.Create;State:=TPhysicsState.Create;Road:=TGateDeck.Create;
  try
    Route.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(1000,0,1000),Vector3(0,0,1000)],[7,7,7,7]);
    Stage:=Plan.AddSegment(wskSteady);
    Stage.Duration:=Horizon;Stage.PowerLow:=Power/250;Stage.PowerHigh:=Stage.PowerLow;
    Player.Start(Plan,250,False,False);
    F:=Default(TWorkoutGateForecast);
    P:=Default(TPathPosition);P.T:=StartX/1000;
    Input:=Default(TGateRoadSource);Input.Surface:=@Road.Query;
    State.LastGroundY:=Road.Level(StartX);
    F.Observe(Player,Power,0,True);
    Flat:=F.Distance(Player,Route,State,P,Speed,Horizon);
    X:=StartX;V:=Speed;
    for I:=1 to Hz*Horizon do begin
      Pitch:=RadToDeg(ArcTan2(Road.Level(X+6)-Road.Level(X-6),12));
      A:=ComputeCyclingAcceleration(Power,V,State.AvatarMass,
        State.DragCoefficient,State.FrontalArea,State.RollingResistance,Pitch,1/Hz,0);
      V:=V+A/Hz;X:=X+V/Hz;
    end;
    D:=F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Writeln('GPX ramp, bore, exit: actual=',X-StartX:0:2,' first=',D:0:2,
      ' flat=',Flat:0:2,' reads=',Road.Reads);
    Check(Abs(Flat-D)>10,'Fixture must detect missing GPX heights');
    Check(Abs(X-StartX-D)<0.40,'Failed to anticipate a descent and climb');
    Check(F.Level(242,Y) and (Abs(Y-Road.Level(242))<0.03),'Selected the overhead road');
    Count:=Road.Reads;
    Check(Count<48,'Too many lookups for the initial gate position');
    P.T:=(StartX+3)/1000;
    F.Distance(Player,Route,State,P,Speed,Horizon-0.5,@Input);
    Check(Road.Reads<=Count+2,'Repeated the forward height queries');
    P.T:=StartX/1000;
    Road.Shift:=6;State.LastGroundY:=Road.Level(StartX);
    F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Check(F.Level(242,Y) and (Abs(Y-Road.Level(242))<0.03),'Level change retained the old surface');
    F.Observe(Player,Power,0,True);
    Road.UnavailableFrom:=205;
    F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Check(not F.Level(242,Y),'Extrapolated a missing road into a different tile');
    Road.UnavailableFrom:=0;Road.WrongDeckFrom:=205;
    F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Check(not F.Level(242,Y),'Jumped six metres onto a different road');
    Road.WrongDeckFrom:=0;
    F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Check(F.Level(242,Y) and (Abs(Y-Road.Level(242))<0.03),'Missing span was never retried');
    { An unrecorded profile can have a smoothed grade very different
      from the visible tunnel ramp. Simulate an existing correction and
      debt at full physics rate and compare with the 20 s preview. }
    Input.LoadHeight:=@Road.Load;
    Input.Grade.CorrectionPct:=1.5;Input.Grade.ElevDebtM:=0.22;
    G:=Input.Grade;
    X:=StartX;V:=Speed;
    for I:=1 to Hz*Horizon do begin
      Mesh:=(Road.Level(X+6)-Road.Level(X-6))*100/12;
      Pitch:=G.Advance(Mesh,Mesh*0.23,GradeAlpha(1/Hz),V/Hz);
      A:=ComputeCyclingAcceleration(Power,V,State.AvatarMass,
        State.DragCoefficient,State.FrontalArea,State.RollingResistance,Pitch,1/Hz,0);
      V:=V+A/Hz;X:=X+V/Hz;
    end;
    Corrected:=Default(TWorkoutGateForecast);
    Corrected.Observe(Player,Power,0,True);
    Forecast:=Corrected.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Writeln('GPX corrected load: actual=',X-StartX:0:2,' first=',Forecast:0:2,
      ' visible-only=',D:0:2);
    Check(Abs(X-StartX-D)>9,'Fixture must detect missing road correction');
    Check(Abs(X-StartX-Forecast)<0.6,'Corrected grade prediction missed the exit');
    Check((Input.Grade.CorrectionPct=1.5) and (Abs(Input.Grade.ElevDebtM-0.22)<0.00001),
      'Forecast advanced real grade state');
    Check(Corrected.Level(242,Y) and (Abs(Y-Road.Level(242))<0.03),
      'Corrected load moved the gate to a fictitious altitude');
    SetLength(H,401);SetLength(S,401);
    for I:=0 to 400 do begin S[I]:=10*I;H[I]:=210;end;
    Route.SetFitLoadProfile(BuildFitLoadProfile(S,H),[0,100,200,300]);
    WithFit:=F.Distance(Player,Route,State,P,Speed,Horizon,@Input);
    Check(Abs(WithFit-Flat)<0.01,'Visible deck overrode recorded FIT load');
    Check(F.Level(242,Y) and (Abs(Y-Road.Level(242))<0.03),'FIT altitude moved the arch off the deck');
    F.Distance(Player,Route,State,P,Speed,Horizon);
    Check(not F.Level(242,Y),'Removed map still controls the arch');
  finally Road.Free;State.Free;Route.Free;Player.Free;Plan.Free;end;
end;

begin
  RoadTrial;
  Trial('ramp',90,380,6,0,0,60,False,False);
  Trial('cooldown',385,80,11,0,0,30,False,False);
  Trial('climb',260,260,10,7,0,30,False,False);
  Trial('descent',140,140,6,-6,0,60,False,False);
  Trial('offset',170,170,7,0,68,30,False,False);
  Trial('free',196,196,11,0,0,30,True,False);
  Trial('start',275,275,0,0,0,15,False,False);
  Trial('standing',270,270,0,0,0,60,False,False,20);
  Trial('noisy',220,220,10,0,0,30,False,True);
  Trial('steady through cooldown',211.5,105.75,6,11,0,30,False,False,24,238);
  Trial('steady through warmup',164.5,258.5,6,9,0,30,False,False,27,238);
  Trial('ramp with offset',90,380,6,6,25,30,False,False);
  Trial('step down',202,202,10,0,0,30,False,False,22,-1,322);
  Trial('step up',250,250,8,0,0,30,False,False,24,-1,145,1.9);
  Trial('step into cooldown',325,145,9,0,0,30,False,False,26,-1,202,1.8);
  CircularLane(0);CircularLane(2.1);CircularLane(-2.1);
  Writeln('PASS gate power, slope, timing, forecast accuracy and stability');
end.

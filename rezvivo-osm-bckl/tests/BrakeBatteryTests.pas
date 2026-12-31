program BrakeBatteryTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, GameBrakeEnergy, GameBrakeBatteryState;

procedure Check(OK: Boolean; const Msg: String);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure Near(Got, Want: Double; const Msg: String);
begin
  Check(Abs(Got-Want)<1E-5,Msg);
end;

procedure Geometry;
var Axle, Centre:TVector3;
begin
  Near(BrakeBatteryHeight,0.35,'height including terminal');
  Near(BrakeBatteryHeight/(2*BrakeBatteryRadius),3.5,'AA proportions');
  Axle:=Vector3(1,2,3);
  Centre:=BrakeBatteryCentre(Axle,Vector3(1,0,0));
  Near(Centre.Z,3+BrakeBatteryOffset,'right of local +X');
  Near(Centre.Y,2,'centre at axle');
  Centre:=BrakeBatteryCentre(Axle,Vector3(0,0.3,-1));
  Near(Centre.X,1+BrakeBatteryOffset,'right in world space');
  Near(Centre.Y,2,'climb');
  Centre:=BrakeBatteryCentre(Axle,Vector3(-3,-0.5,4));
  Near((Centre-Axle).Length,BrakeBatteryOffset,'constant clearance on descent');
  Near(Centre.X,1-0.8*BrakeBatteryOffset,'turned right axis X');
  Near(Centre.Z,3-0.6*BrakeBatteryOffset,'turned right axis Z');
end;

procedure Cycle(Fps:Integer);
var S:TBrakeBatteryState; E:TBrakeEnergy; Step:TBrakeEnergyStep;
    Dt,O,P:Single; I:Integer;
begin
  S:=Default(TBrakeBatteryState);
  E:=Default(TBrakeEnergy);
  Dt:=1/Fps;
  S.Sample(E,Dt,True);
  Check(not S.Visible,'empty at start');
  for I:=1 to Fps do begin
    E.Hold(250,Dt);
    S.Sample(E,Dt,True);
    Check(S.Visible and (S.Flow>0),'rise on measured braking');
  end;
  Near(S.Level,0.2,'250 J');
  Near(S.Phase,0.92,'charge phase independent of frame rate');
  P:=S.Phase;
  S.Sample(E,0,True);
  Near(S.Phase,P,'pause');
  Near(S.Flow,1,'no flicker on pause');
  S.Sample(E,Dt,True);
  Near(S.Flow,0,'steady balance');
  E.WasLimited:=False;
  Step:=Default(TBrakeEnergyStep);
  Step.StartSpeed:=5;Step.PredictedSpeed:=5;Step.PassiveForce:=70;
  for I:=1 to Fps div 2 do begin
    O:=E.Offer(Dt);
    E.Settle(Step,250,O,75,5,Dt);
    S.Sample(E,Dt,True);
    Check(S.Visible and (S.Flow<0),'useful assistance');
  end;
  Near(S.Phase,0.46,'reverse motion');
  Check(S.Level<0.2,'drain');
  for I:=1 to 5*Fps do begin
    O:=E.Offer(Dt);
    E.Settle(Step,250,O,75,5,Dt);
    S.Sample(E,Dt,True);
    Check(S.Visible=(E.Joules>0),'exact visibility on depletion');
  end;
  Check(not S.Visible and (S.Flow=0),'empty at finish');
end;

procedure Recovery;
var S:TBrakeBatteryState; E:TBrakeEnergy;
begin
  S:=Default(TBrakeBatteryState);E:=Default(TBrakeEnergy);
  E.Joules:=1000;E.WasLimited:=True;
  S.Sample(E,0.05,True);
  Check(S.Visible and (S.Flow=0),'restored balance');
  Near(S.Level,0.5,'1 kJ');
  E.Joules:=5000;
  S.Sample(E,0.05,False);
  Check(S.Visible and (S.Flow=0),'no spurious flow on input loss');
  E.Joules:=0.0001;E.WasLimited:=False;
  S.Sample(E,0.05,True);
  Check(S.Visible and (S.Flow=0),'small reserve after seek');
  E.Joules:=0;S.Sample(E,0,False);
  Check(not S.Visible,'rewind to empty');
  E.Joules:=NaN;S.Sample(E,0.05,False);
  Check(not S.Visible,'invalid balance');
end;

begin
  Geometry;
  Cycle(30);Cycle(60);Cycle(120);
  Recovery;
  WriteLn('Brake battery geometry, activity and recovery OK');
end.

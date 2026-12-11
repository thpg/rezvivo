unit GameBrakeEnergy;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface

type
  TBrakeEnergyStep = record
    StartSpeed, PredictedSpeed, PassiveForce, Drag: Double;
    Braking: Boolean;
  end;
  PBrakeEnergyStep = ^TBrakeEnergyStep;

  TBrakeEnergy = record
    Joules: Double;
    AssistWatts: Single;
    WasLimited:Boolean;
    function Offer(const Dt: Single): Single;
    procedure Hold(const MeasuredWatts, Dt: Single);
    procedure Settle(const Step: TBrakeEnergyStep; const MeasuredWatts,
      OfferedWatts, Mass, AcceptedSpeed, Dt: Single);
  end;

const
  BrakeEnergyMaxAssist = 100.0; { W }
  BrakeEnergyAssistRamp = 50.0; { W/s }

implementation
uses Math;

function TBrakeEnergy.Offer(const Dt: Single): Single;
begin
  if (Dt<=0) or (Joules<=0) or WasLimited then Exit(0);
  Result:=Min(Joules/Dt,Min(BrakeEnergyMaxAssist,AssistWatts+BrakeEnergyAssistRamp*Dt));
end;

procedure TBrakeEnergy.Hold(const MeasuredWatts, Dt: Single);
begin
  AssistWatts:=0;WasLimited:=True;
  if (Dt>0) and (MeasuredWatts>0) then Joules:=Joules+Double(MeasuredWatts)*Dt;
end;

procedure TBrakeEnergy.Settle(const Step: TBrakeEnergyStep; const MeasuredWatts,
  OfferedWatts, Mass, AcceptedSpeed, Dt: Single);
var Limited: Boolean; V, RequiredW, CreditW, SpentW: Double;
begin
  AssistWatts:=0;
  if (Dt<=0) or (Mass<=0) then Exit;
  V:=Max(0.0,Double(AcceptedSpeed));
  Limited:=Step.Braking or (V+0.00001<Step.PredictedSpeed);
  WasLimited:=Limited;
  if not Limited and (OfferedWatts<=0) then Exit;
  { Invert the same backward-Euler force balance at the speed that actually
    made it through the movement constraints. Only paid pedal work can be
    banked. A fall in kinetic energy or a downhill never mints joules. }
  RequiredW:=Max(0.0,V*(Mass*(V-Step.StartSpeed)/Dt+Step.PassiveForce+Step.Drag*V*V));
  CreditW:=0;
  if Limited then CreditW:=Max(0.0,MeasuredWatts-RequiredW);
  SpentW:=EnsureRange(RequiredW-MeasuredWatts,0.0,Double(OfferedWatts));
  Joules:=Max(0.0,Joules+(CreditW-SpentW)*Dt);
  if Joules<0.000001 then Joules:=0;
  if Joules>0 then AssistWatts:=SpentW;
end;
end.

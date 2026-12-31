unit GameBrakeBatteryState;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors, GameBrakeEnergy;

const
  BrakeBatteryHeight = 0.35;   { metres, including the positive terminal }
  BrakeBatteryRadius = 0.050;  { AA proportions }
  BrakeBatteryOffset = 0.34;   { from the rear axle to the cell centre }

type
  { Visual state only. The physical reserve is unbounded, with 1 kJ at
    half height. Charge and release are measured from settled work. }
  TBrakeBatteryState = record
  private
    FPrevious: Double;
    FKnown: Boolean;
  public
    Level, Flow, Phase: Single;
    procedure Sample(const Energy: TBrakeEnergy; Dt: Single; InputValid: Boolean);
    function Visible: Boolean; inline;
  end;

function BrakeBatteryCentre(const Axle, Forward: TVector3): TVector3;

implementation

uses Math;

function BrakeBatteryCentre(const Axle, Forward: TVector3): TVector3;
var Right: TVector3;
begin
  { Stay upright in a turn, at axle height even on grades. }
  Right := Vector3(-Forward.Z, 0, Forward.X);
  if Right.LengthSqr < 1E-8 then Exit(Axle);
  Result := Axle + Right.Normalize * BrakeBatteryOffset;
end;

function TBrakeBatteryState.Visible: Boolean;
begin
  Result := Level > 0;
end;

procedure TBrakeBatteryState.Sample(const Energy: TBrakeEnergy; Dt: Single; InputValid: Boolean);
var J: Double; Direction: Single;
begin
  J := Energy.Joules;
  if IsNan(J) or IsInfinite(J) or (J <= 0) then
  begin
    Self := Default(TBrakeBatteryState);
    FKnown := True;
    Exit;
  end;

  Level := J / (1000.0 + J);
  { A restored balance is not a new charge. A paused replay keeps its phase. }
  Direction := 0;
  if FKnown and InputValid and (Dt > 0) then
  begin
    if (J > FPrevious) and Energy.WasLimited then Direction := 1
    else if (J < FPrevious) and (Energy.AssistWatts > 0) then Direction := -1;
  end;
  if (Dt <= 0) and FKnown and (J = FPrevious) then Exit;
  FPrevious := J;
  FKnown := True;
  if Direction = 0 then
  begin
    Flow := 0;
    Exit;
  end;
  if Flow * Direction <= 0 then Flow := 0;
  Flow := Direction * Min(1.0, Abs(Flow) + Dt * 8);
  Phase := Phase + Direction * Dt * 0.92;
  Phase := Phase - Floor(Phase);
end;

end.

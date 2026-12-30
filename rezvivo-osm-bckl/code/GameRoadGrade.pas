unit GameRoadGrade;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface

const RoadHalfSpanM = 6.0;

type
  { Grade is expressed in percent, debt in metres. A forecast may step
    its own copy, without advancing the simulated rider or trainer. }
  TRoadGrade = record
    CorrectionPct, ElevDebtM: Single;
    function Angle(MeshG: Single): Single;
    function Advance(MeshG, TargetG, Alpha, Ds: Single): Single;
  end;

function GradeToDeg(G: Single): Single;
function GradeAlpha(Dt: Single): Single;

implementation
uses Math;

function GradeToDeg(G: Single): Single;
begin
  Result := RadToDeg(ArcTan(G * 0.01));
end;

function GradeAlpha(Dt: Single): Single;
const CorrTauSec = 2.2;
begin
  Result := 1.0 - Exp(-Dt / CorrTauSec);
end;

function SignLockedGrade(const BaseG, Desired: Single): Single;
const FlatG = 1.0; AmpMaxK = 2.0;
var Limit, FlatAllowance: Single;
begin
  Limit := BaseG * AmpMaxK;
  FlatAllowance := Max(0.0, FlatG - Abs(Limit));
  Result := EnsureRange(Desired, Min(0.0, Limit) - FlatAllowance,
    Max(0.0, Limit) + FlatAllowance);
end;

function TRoadGrade.Angle(MeshG: Single): Single;
var OutG: Single;
begin
  OutG := SignLockedGrade(MeshG, MeshG + CorrectionPct);
  Result := EnsureRange(GradeToDeg(OutG), -30.0, 30.0);
end;

function TRoadGrade.Advance(MeshG, TargetG, Alpha, Ds: Single): Single;
const PayHorizonM = 50.0; DebtMaxM = 8.0;
var DesiredG, OutG: Single;
begin
  DesiredG := SignLockedGrade(MeshG, TargetG + ElevDebtM / PayHorizonM * 100.0);
  CorrectionPct := CorrectionPct + (DesiredG - MeshG - CorrectionPct) * Alpha;
  Result := Angle(MeshG);
  OutG := Tan(DegToRad(Result)) * 100.0;
  ElevDebtM := EnsureRange(ElevDebtM + (TargetG - OutG) * 0.01 * Ds,
    -DebtMaxM, DebtMaxM);
end;

end.

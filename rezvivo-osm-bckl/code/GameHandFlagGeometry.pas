unit GameHandFlagGeometry;
{$mode objfpc}{$H+}
interface
uses CastleVectors;

const
  FlagColumns = 7;
  FlagRows = 4;
  FlagPointCount = FlagColumns * FlagRows;
  FlagHeight = 0.22;
  FlagTop = 0.447;
  FlagSeamX = 0.008;
  FlagMeshWidth = 0.4125;

type
  TFlagPoints = array[0..FlagPointCount-1] of TVector3;
  TFlagGrip = record
    Origin, Right, Up, Front: TVector3;
  end;

function FlagGrip(const Origin, Up, Front: TVector3): TFlagGrip;
function FlagRestPoint(Column, Row: Integer; Width: Single): TVector3;
function GripOffset(const Grip:TFlagGrip;const P:TVector3):TVector3; inline;

implementation

function FlagGrip(const Origin, Up, Front: TVector3): TFlagGrip;
begin
  Result.Origin := Origin;
  Result.Up := Up.Normalize;
  Result.Right := TVector3.CrossProduct(Result.Up, Front).Normalize;
  Result.Front := TVector3.CrossProduct(Result.Right, Result.Up);
end;

function FlagRestPoint(Column, Row: Integer; Width: Single): TVector3;
begin
  Result := Vector3(FlagSeamX + Width * Column / (FlagColumns-1),
    FlagTop - FlagHeight * Row / (FlagRows-1), 0);
end;

function GripOffset(const Grip: TFlagGrip; const P: TVector3): TVector3; inline;
begin
  Result := Grip.Right * P.X + Grip.Up * P.Y + Grip.Front * P.Z;
end;

end.

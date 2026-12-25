{ Shared seat stay centreline for the frame, brake bosses and brake bridge.
  All dimensions are in skeleton space. TireHalf is the tyre section radius. }
unit BikeSeatStay;

{$mode objfpc}{$H+}

interface

uses Math, CastleVectors;

type
  TSeatStayPath = record
    Drop, Delta: TVector3;
    Run, BendAt, ClearAt, Bow: Single;
  end;

function SeatStayPath(const Drop, Joint: TVector3;
  WheelRadius, TireHalf, TubeRadius, MM: Single): TSeatStayPath;
function SeatStayPoint(const Path: TSeatStayPath; T: Single): TVector3;
function SeatStayTangent(const Path: TSeatStayPath; T: Single): TVector3;
function SeatStayStation(const Path: TSeatStayPath; Index, Last: Integer): Single;

implementation

function Turn(U: Single): Single; inline;
begin
  Result:=U*U*(1.55-0.55*U);
end;

function SeatStayPath(const Drop, Joint: TVector3;
  WheelRadius, TireHalf, TubeRadius, MM: Single): TSeatStayPath;
var
  Guard, Offset, U: Single;
begin
  Result.Drop:=Drop;
  Result.Delta:=Joint-Drop;
  Result.Run:=Max(MM,Hypot(Result.Delta.X,Result.Delta.Y));
  { Leave room for tyre, tread and the full radius of the stay. The curve
    must pass the outside of this envelope before the final inward turn. }
  Result.ClearAt:=EnsureRange((WheelRadius+2*MM)/Result.Run,0.12,0.97);
  Result.BendAt:=Max(0.06,Result.ClearAt-Min(0.52*(1-Result.ClearAt),0.14));
  Guard:=TireHalf+TubeRadius+6*MM;
  Offset:=Guard-Abs(Drop.Z+Result.Delta.Z*Result.ClearAt);
  U:=(Result.ClearAt-Result.BendAt)/(1-Result.BendAt);
  Result.Bow:=Max(0.0,Offset/Max(0.02,Result.ClearAt-Turn(U)));
  if Drop.Z<0 then Result.Bow:=-Result.Bow;
end;

function SeatStayPoint(const Path: TSeatStayPath; T: Single): TVector3;
var U: Single;
begin
  Result:=Path.Drop+Path.Delta*T;
  U:=Max(0.0,(T-Path.BendAt)/(1-Path.BendAt));
  Result.Z:=Result.Z+Path.Bow*(T-Turn(U));
end;

function SeatStayTangent(const Path: TSeatStayPath; T: Single): TVector3;
var U: Single;
begin
  Result:=Path.Delta;
  U:=Max(0.0,(T-Path.BendAt)/(1-Path.BendAt));
  Result.Z:=Result.Z+Path.Bow*(1-U*(3.10-1.65*U)/(1-Path.BendAt));
  Result:=Result.Normalize;
end;

function SeatStayStation(const Path: TSeatStayPath; Index, Last: Integer): Single;
var Mid: Integer;
begin
  { Even the coarsest mesh samples the exact tyre clearance point.
    Concentrate the extra rings near the joint, leaving the long shaft straight. }
  if Index=0 then Exit(0);
  if Index=1 then Exit(Path.BendAt);
  Mid:=(Last+1) div 2;
  if Index<=Mid then
    Result:=Path.BendAt+(Path.ClearAt-Path.BendAt)*(Index-1)/(Mid-1)
  else
    Result:=Path.ClearAt+(1-Path.ClearAt)*(Index-Mid)/(Last-Mid);
end;

end.

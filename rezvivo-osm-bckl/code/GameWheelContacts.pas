unit GameWheelContacts;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses CastleVectors;

const
  MaxWheelPairs = 4;
  WheelFullRange = 8.0;
  WheelFadeRange = 15.0;

type
  { A small frame-local selection. The points are the visual wheel supports
    already resolved by the simulation. No tire radius or terrain lookup
    belongs here. Retain the closest visible pairs independently of the
    order of local, crossing and remote riders. }
  TWheelContacts = record
  private
    FPairs: array[0..MaxWheelPairs-1] of record
      Center, Span: TVector3;
      DistanceSq: Single;
    end;
    FCount: Integer;
  public
    procedure Add(const Camera, ForwardDir, Front, Rear: TVector3);
    procedure Pack(const View: TMatrix4; out Centers, Axes: TMatrix4);
    property Count: Integer read FCount;
  end;

implementation

uses Math;

procedure TWheelContacts.Add(const Camera, ForwardDir, Front, Rear: TVector3);
var
  Mid, Rel, Span: TVector3;
  D2, L2: Single;
  I, At: Integer;
begin
  Mid := (Front + Rear) * 0.5;
  Rel := Mid - Camera;
  D2 := Rel.LengthSqr;
  if not ((D2 >= 0) and (D2 < Sqr(WheelFadeRange))) then Exit;
  { Keep the support visible even when the camera is inside a wheelbase. }
  if TVector3.DotProduct(Rel, ForwardDir) < -1.32 then Exit;
  if (FCount = MaxWheelPairs) and (D2 >= FPairs[MaxWheelPairs-1].DistanceSq) then Exit;
  Span := (Front - Rear) * 0.5;
  L2 := Span.LengthSqr;
  if not ((L2 >= Sqr(0.25)) and (L2 <= Sqr(0.91))) then Exit;
  At := FCount;
  for I := 0 to FCount - 1 do
  begin
    { A spectator camera can share a local agent with the focus slot. }
    if (FPairs[I].Center - Mid).LengthSqr < 0.000025 then Exit;
    if (At = FCount) and (D2 < FPairs[I].DistanceSq) then At := I;
  end;
  if FCount < MaxWheelPairs then Inc(FCount);
  for I := FCount - 1 downto At + 1 do FPairs[I] := FPairs[I-1];
  FPairs[At].Center := Mid;
  FPairs[At].Span := Span;
  FPairs[At].DistanceSq := D2;
end;

procedure TWheelContacts.Pack(const View: TMatrix4; out Centers, Axes: TMatrix4);
var
  I: Integer;
  C, A: TVector3;
  T, L: Single;
begin
  { Zero weight also terminates the GPU loop. Always clear old slots when
    the selection gets shorter or the rider disappears. }
  Centers := TMatrix4.Zero;
  Axes := TMatrix4.Zero;
  for I := 0 to FCount - 1 do
  begin
    C := View.MultPoint(FPairs[I].Center);
    A := View.MultDirection(FPairs[I].Span);
    L := A.Length;
    if L < 0.0001 then Exit;
    A := A / L;
    T := Min(1.0, (WheelFadeRange - Sqrt(FPairs[I].DistanceSq)) /
      (WheelFadeRange - WheelFullRange));
    Centers.Columns[I] := Vector4(C.X, C.Y, C.Z, T*T*(3 - 2*T));
    Axes.Columns[I] := Vector4(A.X, A.Y, A.Z, L);
  end;
end;

end.

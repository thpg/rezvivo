unit GameBodyShadow;

{$mode objfpc}{$H+}

interface

uses CastleVectors;

const
  BodyShadowSegments = 12;

type
  { World-space occluder. Shares the existing light shader's fixed stride
    with articulated pedestrians, independent of the number of skin bones. }
  TBodyShadow = record
    Part: array[0..BodyShadowSegments-1] of record
      A, B: TVector3;
      Radius: Single;
    end;
    { A quadruped can use the four duplicate knee endpoints to
      describe its curved tail and ears. A zero width keeps the
      ordinary independent capsules. }
    TailBend, EarTip: array[0..1] of TVector3;
    TailMidRadius: Single;
    Center: TVector3;
    Radius, HalfWidth, HalfHeight, FootLevel: Single;
  end;

procedure FinishBodyShadow(var Pose: TBodyShadow; const Center: TVector3; Ground: Single);
procedure EncloseShadowPoint(var Pose: TBodyShadow; const Point: TVector3; R: Single);

implementation

uses Math;

procedure EncloseShadowPoint(var Pose: TBodyShadow; const Point: TVector3; R: Single);
var D: TVector3;
begin
  D:=Point-Pose.Center;
  Pose.Radius:=Max(Pose.Radius,D.Length+R);
  Pose.HalfWidth:=Max(Pose.HalfWidth,Sqrt(Sqr(D.X)+Sqr(D.Z))+R);
  Pose.HalfHeight:=Max(Pose.HalfHeight,Abs(D.Y)+R);
end;

procedure FinishBodyShadow(var Pose: TBodyShadow; const Center: TVector3; Ground: Single);
var I: Integer;
begin
  Pose.Center:=Center;
  Pose.FootLevel:=Ground-Center.Y;
  Pose.Radius:=0;
  Pose.HalfWidth:=0;
  Pose.HalfHeight:=0;
  for I:=0 to High(Pose.Part) do begin
    EncloseShadowPoint(Pose,Pose.Part[I].A,Pose.Part[I].Radius);
    EncloseShadowPoint(Pose,Pose.Part[I].B,Pose.Part[I].Radius);
  end;
end;

end.

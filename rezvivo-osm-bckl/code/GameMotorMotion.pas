unit GameMotorMotion;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
{ Body centre is midway between the axles. RearArm is half the wheelbase.
  The rear axle rolls along its heading; yaw follows travelled distance,
  never elapsed time or a separate rotation around a stationary centre. }
function MotorAcceleration(Length:Single):Single;
function MotorBodyHeading(const Previous,Movement:TVector3;RearArm:Single):TVector3;
function MotorSteeringFeasible(const Heading,Movement:TVector3):Boolean;
function MotorOffsetAfterTravel(Current,Target,Travel,Speed:Single):Single;
implementation
uses Math;
function MotorAcceleration(Length:Single):Single;
begin
  if Length>6 then Result:=1.3 else Result:=2.2;
end;
function MotorOffsetAfterTravel(Current,Target,Travel,Speed:Single):Single;
var Reach:Single;
begin
  { Shared by the published corridor and the accepted motion. No lateral
    translation without forward travel; <=0.15 m/m and <=0.6 m/s. }
  Reach:=Max(0,Travel)*Min(0.15,0.6/Max(4,Speed));
  Result:=Current+EnsureRange(Target-Current,-Reach,Reach);
end;
function MotorBodyHeading(const Previous,Movement:TVector3;RearArm:Single):TVector3;
var Distance,Alpha,Theta,Phi:Double;
begin
  Result:=Previous;Distance:=Sqrt(Sqr(Movement.X)+Sqr(Movement.Z));
  if(Distance<1e-7)or(RearArm<0.01)then Exit;
  Alpha:=ArcTan2(Movement.Z,Movement.X);Theta:=ArcTan2(Previous.Z,Previous.X);
  Phi:=Alpha-Theta;
  while Phi>Pi do Phi:=Phi-2*Pi;
  while Phi< -Pi do Phi:=Phi+2*Pi;
  Phi:=2*ArcTan2(Sin(Phi*0.5)*Exp(-Distance/RearArm),Cos(Phi*0.5));
  Theta:=Alpha-Phi;Result:=Vector3(Cos(Theta),0,Sin(Theta));
end;
function MotorSteeringFeasible(const Heading,Movement:TVector3):Boolean;
var L,C:Single;
begin
  L:=Sqrt(Sqr(Movement.X)+Sqr(Movement.Z));if L<1e-7 then Exit(True);
  C:=(Heading.X*Movement.X+Heading.Z*Movement.Z)/L;
  { With symmetric axles tan(steering)=2*tan(centre-slip-angle).
    A 50 degree front-wheel limit permits at most 30.8 degrees here. }
  Result:=C>=0.858;
end;
end.

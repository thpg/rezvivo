unit GameCameraTracking;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
type
  { Numeric camera anchor, independent from body/bicycle animation. Store this
    state in replay checkpoints; it advances once per simulation camera tick. }
  TCameraTrackingState=record
    Ready:Boolean;
    RawPosition,StagePosition,Position:TVector3;
    StageYaw,Yaw:Single;
  end;
procedure UpdateCameraTracking(var State:TCameraTrackingState;
  const Position,Direction:TVector3;Speed,Dt:Single);
function CameraTrackingDirection(const State:TCameraTrackingState):TVector3;
function ChaseLooksDown(Distance,Side:Single):Boolean;inline;
implementation
uses Math;

{ Zero requests a plan view, also for an offset diagnostic shot. For a
  nonzero distance a close side view has a perfectly good viewing ray. }
function ChaseLooksDown(Distance,Side:Single):Boolean;inline;
begin
  Result:=(Distance=0) or (Sqr(Distance)+Sqr(Side)<Sqr(0.15));
end;
function AngleDelta(A:Single):Single;
begin
  while A>Pi do A:=A-2*Pi;
  while A< -Pi do A:=A+2*Pi;
  Result:=A;
end;
function CameraTrackingDirection(const State:TCameraTrackingState):TVector3;
begin Result:=Vector3(Sin(State.Yaw),0,Cos(State.Yaw)) end;
procedure UpdateCameraTracking(var State:TCameraTrackingState;
  const Position,Direction:TVector3;Speed,Dt:Single);
var RawYaw,A,H,Tau,D1,D2,L1,L2:Single;Right:TVector3;
begin
  if IsNan(Dt)or IsInfinite(Dt)or(Dt<0)then Exit;
  RawYaw:=ArcTan2(Direction.X,Direction.Z);
  if not State.Ready or
    ((Position-State.RawPosition).Length>Max(20,Abs(Speed)*Dt*3+3))then begin
    State.Ready:=True;State.RawPosition:=Position;State.StagePosition:=Position;
    State.Position:=Position;State.StageYaw:=RawYaw;State.Yaw:=RawYaw;Exit;
  end;
  State.RawPosition:=Position;if Dt<=0 then Exit;
  { Exact two-pole response for one time step. Pedalling-frequency yaw is
    attenuated instead of orbiting the lens around every steering correction.
    Large sustained turns tighten the response without a discontinuity. }
  D1:=AngleDelta(State.StageYaw-RawYaw);D2:=AngleDelta(State.Yaw-RawYaw);
  Tau:=0.32-0.17*EnsureRange((Abs(D2)-DegToRad(8))/DegToRad(20),0,1);
  H:=Dt/Tau;A:=Exp(-H);
  State.StageYaw:=AngleDelta(RawYaw+D1*A);
  State.Yaw:=AngleDelta(RawYaw+(D2+D1*H)*A);
  Right:=Vector3(Cos(State.Yaw),0,-Sin(State.Yaw));
  { Filter only transverse movement. Forward travel and terrain height stay
    current: a fast rider must not outrun the camera's tracking distance. }
  L1:=TVector3.DotProduct(State.StagePosition-Position,Right);
  L2:=TVector3.DotProduct(State.Position-Position,Right);
  H:=Dt/0.22;A:=Exp(-H);
  State.StagePosition:=Position+Right*EnsureRange(L1*A,-0.8,0.8);
  State.Position:=Position+Right*EnsureRange((L2+L1*H)*A,-0.8,0.8);
end;
end.

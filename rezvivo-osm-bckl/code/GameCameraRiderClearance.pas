unit GameCameraRiderClearance;
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
interface
uses CastleVectors, GameCameraEncounters;
type
  { The raw tracked camera is independent of this correction. Save only
    the filter state in the replay, never pointers to live actors. }
  TPeopleLensState=record
    Ready:Boolean;
    Shot:Cardinal;
    Chase:Boolean;
    Previous,Velocity:TVector3;
    Lift,Hold:Single;
  end;
  TPeopleLensPath=record
    Origin,Velocity:TVector3;
    Required,Predicted:Single;
    Cut:Boolean;
    procedure Start(var State:TPeopleLensState;const P,InitialVelocity:TVector3;
      Dt:Single;Shot:Cardinal;Chase:Boolean);
    procedure Offer(const Feet,Fwd:TVector3;Speed,Height:Single;OnFoot:Boolean);
    procedure OfferVehicle(const Base,Fwd,Size:TVector3;Speed:Single);
    function Resolve(var State:TPeopleLensState;Dt:Single):Single;
  end;
{ Lens and near plane against a conservative moving rider envelope. This is
  CPU geometry, independent of render meshes, pose LOD and GPU readbacks. }
function CameraCrossesRider(const A,B:TVector3;const Rider:TCameraRider;
  Dt:Single):Boolean;
implementation
uses Math;

function Falloff(Value,FullAt,ZeroAt:Single):Single;inline;
var X:Single;
begin
  X:=EnsureRange((ZeroAt-Value)/(ZeroAt-FullAt),0.0,1.0);
  Result:=X*X*(3-2*X);
end;

procedure TPeopleLensPath.Start(var State:TPeopleLensState;
  const P,InitialVelocity:TVector3;Dt:Single;Shot:Cardinal;Chase:Boolean);
var Delta:TVector3;
begin
  Origin:=P;Required:=0;Predicted:=0;
  Delta:=P-State.Previous;
  Cut:=not State.Ready or (Shot<>State.Shot) or (Chase<>State.Chase) or
    (Delta.LengthSqr>Sqr(Max(2.0,40*Dt))) or (Dt>0.3);
  if Cut then begin
    State:=Default(TPeopleLensState);
    State.Ready:=True; State.Shot:=Shot; State.Chase:=Chase;
    State.Velocity:=InitialVelocity;
  end else if Dt>0.00001 then
    State.Velocity:=State.Velocity+(Delta*(1/Dt)-State.Velocity)*(1-Exp(-Dt*22));
  State.Previous:=P;Velocity:=State.Velocity;
end;

procedure TPeopleLensPath.Offer(const Feet,Fwd:TVector3;Speed,Height:Single;OnFoot:Boolean);
var D,V:TVector3; T,Radius,R2,Top,Lift,Weight,V2,TimeToPass,RangeSq:Single;
begin
  D:=Feet-Origin;
  { Ignore other decks. Height includes headroom above the helmet or head.
    Avoid querying the scene, skeleton or collision engine for these bounds. }
  if (D.Y>0.30)or(D.Y< -Height-0.65)or(Abs(D.X)>28)or(Abs(D.Z)>28) then Exit;
  Radius:=0.66;
  if not OnFoot then Radius:=1.02;
  Top:=D.Y+Height+0.38;
  RangeSq:=Sqr(D.X)+Sqr(D.Z);
  if (RangeSq<Sqr(Radius)) and (Top>Required) then Required:=Top;
  V:=Velocity-Fwd*Speed;
  V2:=Sqr(V.X)+Sqr(V.Z);
  T:=0;
  if V2>0.01 then T:=EnsureRange((D.X*V.X+D.Z*V.Z)/V2,0.0,0.82);
  R2:=Sqr(D.X-V.X*T)+Sqr(D.Z-V.Z*T);
  if R2>Sqr(Radius+0.42) then Exit;
  { Reach full height just before contact. On a slope predict the height
    of the lens relative to the obstacle, without chasing another deck. }
  { T is capped for the lateral miss test. Derive a lower bound for
    arrival from the actual range, or the cap pulls in a slow rider early. }
  TimeToPass:=Max(0.0,(Sqrt(RangeSq)-Radius)/Sqrt(Max(0.01,V2)));
  Weight:=Falloff(Sqrt(R2),Radius,Radius+0.42)*Falloff(TimeToPass,0.12,0.74);
  Lift:=(Top-EnsureRange(V.Y*T,-0.65,0.65))*Weight;
  if Lift>Predicted then Predicted:=Lift;
end;

{ A camera tracking in the neighbouring traffic lane can be overtaken
  itself. Sweep its uncorrected position relative to the footprint of
  the car. A long van must not push the lens up in the adjacent lane. }
procedure TPeopleLensPath.OfferVehicle(const Base,Fwd,Size:TVector3;Speed:Single);
const Horizon=0.86;
var D,V,F,R:TVector3;
    X,Z,VX,VZ,HX,HZ,T,Miss,Roof,Weight,Len:Single;
  function Entry(P,Rate,Half:Single):Single;inline;
  begin
    if (Abs(P)<=Half) or (P*Rate>=0) or (Abs(Rate)<0.001) then Exit(0);
    Result:=(Abs(P)-Half)/Abs(Rate)
  end;
begin
  D:=Origin-Base;
  if (D.Y< -0.3) or (D.Y>Size.Y+0.95) then Exit;
  Len:=Sqr(Fwd.X)+Sqr(Fwd.Z);
  if Len<0.0001 then Exit;
  F:=Vector3(Fwd.X,0,Fwd.Z)/Sqrt(Len);
  R:=Vector3(-F.Z,0,F.X);
  V:=Velocity-Fwd*Speed;
  X:=TVector3.DotProduct(D,R);Z:=TVector3.DotProduct(D,F);
  VX:=TVector3.DotProduct(V,R);VZ:=TVector3.DotProduct(V,F);
  HX:=0.5*Size.X+0.20;HZ:=0.5*Size.Z+0.20;
  Roof:=Size.Y+0.39-D.Y;
  if (Abs(X)<=HX) and (Abs(Z)<=HZ) then Required:=Max(Required,Roof);
  { Keep the falloff continuous when an edge is missed by a few cm.
    Use the later axis entry so both dimensions agree on the time. }
  T:=Min(Horizon,Max(Entry(X,VX,HX),Entry(Z,VZ,HZ)));
  Miss:=Max(Abs(X+VX*T)-HX,Abs(Z+VZ*T)-HZ);
  if Miss>=0.42 then Exit;
  Weight:=Falloff(Miss,0,0.42)*Falloff(T,0.12,Horizon);
  Predicted:=Max(Predicted,(Roof-EnsureRange(V.Y*T,-0.65,0.65))*Weight)
end;

function TPeopleLensPath.Resolve(var State:TPeopleLensState;Dt:Single):Single;
var Goal:Single;
begin
  Goal:=Max(Required,Predicted);
  if Cut then State.Lift:=Goal
  else if Dt>0 then begin
    if Goal>=State.Lift then begin
      State.Lift:=Goal+(State.Lift-Goal)*Exp(-Dt*22);
      State.Hold:=0.10;
    end else if State.Hold>0 then State.Hold:=Max(0.0,State.Hold-Dt)
    else State.Lift:=Goal+(State.Lift-Goal)*Exp(-Dt*3.4);
  end;
  State.Lift:=Max(State.Lift,Required);
  if State.Lift<0.002 then State.Lift:=0;
  Result:=State.Lift;
end;

function CameraCrossesRider(const A,B:TVector3;const Rider:TCameraRider;
  Dt:Single):Boolean;
var F,R,V0,V1,Step:TVector3;Lo,Hi,T0,T1,X,D,H:Single;I:Integer;
begin
  F:=Rider.Direction;F.Y:=0;
  if F.LengthSqr<0.001 then F:=Vector3(0,0,1)else F:=F.Normalize;
  R:=Vector3(-F.Z,0,F.X);
  V0:=A-Rider.Position+F*(Rider.Speed*Max(0,Dt));
  V1:=B-Rider.Position;
  V0:=Vector3(TVector3.DotProduct(V0,R),V0.Y-1.05,TVector3.DotProduct(V0,F));
  V1:=Vector3(TVector3.DotProduct(V1,R),V1.Y-1.05,TVector3.DotProduct(V1,F));
  Step:=V1-V0;Lo:=0;Hi:=1;
  for I:=0 to 2 do begin
    H:=0.7;if I=1 then H:=1.3;
    if I=2 then begin H:=1.25;if Rider.OnFoot then H:=0.7 end;
    X:=V0[I];D:=Step[I];
    if Abs(D)<1e-6 then begin if Abs(X)>H then Exit(False) end
    else begin
      T0:=(-H-X)/D;T1:=(H-X)/D;
      Lo:=Max(Lo,Min(T0,T1));Hi:=Min(Hi,Max(T0,T1));
      if Lo>Hi then Exit(False);
    end;
  end;
  Result:=True;
end;
end.

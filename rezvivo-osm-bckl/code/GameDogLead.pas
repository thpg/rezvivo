unit GameDogLead;

{$mode objfpc}{$H+}

interface

uses CastleVectors, GameDogModels, GameDogMotion;

const
  LeadSteps = 14;

type
  TLeadLine = array[0..LeadSteps] of TVector3;
  TLeadGuide = record
    Origin, Forward: TVector3;
    Angle: Single;
  end;
  TLeadFit = record
    Ring, Nose: TVector3;
    Withers, Crown: Single;
  end;

function ReadLeadFit(const Model: TDogModel; const Rig: TDogRig): TLeadFit;
procedure TrackLead(var Guide: TLeadGuide; const Origin, Forward, Dog: TVector3);
procedure ShapeLead(const Guide: TLeadGuide; const Fit: TLeadFit;
  const Hand, Heading: TVector3; Steps: Integer; out Line: TLeadLine);

implementation

uses Math;

function ReadLeadFit(const Model: TDogModel; const Rig: TDogRig): TLeadFit;
var I: Integer;
begin
  Result.Ring:=DogWeightedPoint(Rig,Model.RingBind,Model.Ring);
  Result.Nose:=DogPoint(Rig[3],Model.Nose);
  Result.Withers:=DogPoint(Rig[1],Vector3(0,Model.Withers,Model.Rest[1].Z)).Y;
  Result.Crown:=Result.Nose.Y;
  with Model.Mesh[ddNear] do
    for I:=Low(Model.Crown) to High(Model.Crown) do
      with Vertices[Model.Crown[I]] do
        Result.Crown:=Max(Result.Crown,DogWeightedPoint(Rig,Palette[Blend],Position).Y);
end;

function Yaw(const A,B: TVector3): Single; inline;
begin
  Result:=ArcTan2(A.Z*B.X-A.X*B.Z,A.X*B.X+A.Z*B.Z);
end;

function FollowAngle(A,Previous: Single): Single; inline;
begin
  if A-Previous>Pi then A:=A-2*Pi
  else if A-Previous< -Pi then A:=A+2*Pi;
  Result:=A;
end;

procedure TrackLead(var Guide: TLeadGuide; const Origin, Forward, Dog: TVector3);
var Angle: Single;
begin
  { Keep the winding in the simulation. A worker can skip any number of
    intermediate frames during a U-turn or start after restoring replay. }
  Angle:=Yaw(Vector3(-Forward.Z,0,Forward.X),Dog-Origin);
  if Abs(Angle)>1.24 then Angle:=FollowAngle(Angle,Guide.Angle);
  Guide.Angle:=Angle;
  Guide.Origin:=Origin;
  Guide.Forward:=Forward;
end;

function Rotate(const Axis: TVector3; Angle: Single): TVector3; inline;
var S,C: Single;
begin
  SinCos(Angle,S,C);
  Result:=Vector3(Axis.X*C+Axis.Z*S,0,Axis.Z*C-Axis.X*S);
end;

procedure ShapeLead(const Guide: TLeadGuide; const Fit: TLeadFit;
  const Hand, Heading: TVector3; Steps: Integer; out Line: TLeadLine);
const Clearance = 0.238;
var
  I: Integer;
  A,B,D,P,Left,First,Last,Departure,Face,Ring: TVector3;
  Span,Turn,Path,LenA,LenB,Arc,FromA,FromB,Run,Across,Lift,Slack,Sag,U,Held,Carry: Single;
  Front,Rise,ForwardSpan: Single;
begin
  Assert((Steps>0) and (Steps<=LeadSteps));
  Ring:=Fit.Ring;
  Line[0]:=Ring;
  Line[Steps]:=Hand;
  D:=Hand-Ring;
  Span:=D.Length;
  Departure:=D;
  Departure.Y:=0;
  Path:=Departure.Length;
  Arc:=0;
  { At the inside of a turn, route the strap along two tangents and an
    arc outside the walker. On an open walk preserve the direct span. }
  if (Guide.Forward.LengthSqr>0.5) and (Abs(Guide.Angle-0.5)>1.15) then
  begin
    A:=Ring-Guide.Origin; A.Y:=0;
    B:=Hand-Guide.Origin; B.Y:=0;
    if (A.LengthSqr>Sqr(Clearance)) and (B.LengthSqr>Sqr(Clearance)) then
    begin
      Turn:=FollowAngle(Yaw(A,B),
        Yaw(Vector3(-Guide.Forward.Z,0,Guide.Forward.X),B)-Guide.Angle);
      LenA:=Sqrt(A.LengthSqr-Sqr(Clearance));
      LenB:=Sqrt(B.LengthSqr-Sqr(Clearance));
      FromA:=ArcTan2(LenA,Clearance);
      FromB:=ArcTan2(LenB,Clearance);
      Arc:=(Abs(Turn)-FromA-FromB)*Clearance;
      if Arc>0 then
      begin
        Turn:=Sign(Turn);
        First:=Rotate(A.Normalize,Turn*FromA)*Clearance;
        Last:=Rotate(B.Normalize,-Turn*FromB)*Clearance;
        Path:=LenA+Arc+LenB;
        Departure:=First-A;
        Span:=Sqrt(Sqr(Path)+Sqr(D.Y));
      end;
    end;
  end;
  Slack:=EnsureRange((1.46-Span)*0.46,0.008,0.245);
  Sag:=Min(Slack,Max(0.022,D.Y*0.268));
  Lift:=Max(0.0,Fit.Withers+0.049-Ring.Y);
  Face:=Fit.Nose-Ring;
  Face.Y:=0;
  Front:=Max(TVector3.DotProduct(Heading,Departure)*0.88,
    TVector3.DotProduct(Face,Departure)/Max(0.05,Face.Length))/Max(0.01,Departure.Length);
  Front:=EnsureRange((Front-0.20)/0.53,0.0,1.0);
  Front:=Sqr(Front)*(3-2*Front);
  { Sliding across the nape is rare. Use the actual posed skull and
    ear tips to set the approach to the ring on these turns. }
  Rise:=Front*Max(0.026,1.10*(Fit.Crown-Ring.Y)+0.041);
  Left:=Vector3(Heading.Z,0,-Heading.X);
  Across:=TVector3.DotProduct(Left,D);
  { Fade through the centre when the dog and the hand line up. }
  Left:=Left*(Slack*0.125*EnsureRange(Across/0.14,-1.0,1.0));
  for I:=1 to Steps-1 do
  begin
    U:=I/Steps;
    Held:=4*U*(1-U);
    if Arc>0 then
    begin
      Run:=U*Path;
      if Run<LenA then P:=A+(First-A)*(Run/LenA)
      else if Run>LenA+Arc then P:=B+(Last-B)*((Path-Run)/LenB)
      else P:=Rotate(First,Turn*(Run-LenA)/Clearance);
      P:=P+Guide.Origin;
      P.Y:=Ring.Y+D.Y*U;
    end else P:=Ring+D*U;
    P:=P+Left*Held;
    Carry:=Max(0.0,1.0-Sqr((U*Abs(Across)+Held*Slack*0.125)/0.38));
    ForwardSpan:=U*Path;
    P.Y:=P.Y-Held*Sag+(1-U)*(Lift*Min(U*10,1.0)*Sqr(Carry)
      +Rise*(1-Sqr(Max(0.0,1.0-ForwardSpan/0.134))));
    Line[I]:=P;
  end;
end;

end.

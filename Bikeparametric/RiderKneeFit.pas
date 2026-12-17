unit RiderKneeFit;

{$mode objfpc}{$H+}

{ With fixed inverse binds, a change in bone length would otherwise be
  concentrated at the next joint. Spread it along each shaft during body
  fitting. The femur uses the existing hip-to-knee pose vector. The shin
  is fitted directly into the rest copy before it is shared by draw paths. }

interface

uses TripoRig;

type
  TFemurFit = record
    Hip,Axis:TTripoVec3;
    RelativeChange:Single;
    Shin:Integer;
  end;

  TShinFit = record
    Knee,Axis:TTripoVec3;
    Change,InvLength:Single;
    Calf,Foot:Integer;
  end;

function ShinFit(const Knee,Ankle:TTripoVec3; FittedLength:Single;
  Calf,Foot:Integer):TShinFit;
function FitShinPoint(const Fit:TShinFit;const Joints:TJointInf;const Weights:TWeightInf;
  var P,N:TTripoVec3):Boolean;

function FemurFit(const Hip,Knee:TTripoVec3; FittedLength:Single; Shin:Integer):TFemurFit;
function FemurFraction(const Fit:TFemurFit;const P:TTripoVec3;
  const Joints:TJointInf;const Weights:TWeightInf):Single;

implementation

uses Math;

function FemurFit(const Hip,Knee:TTripoVec3; FittedLength:Single; Shin:Integer):TFemurFit;
var V:TTripoVec3; L:Single;
begin
  Result:=Default(TFemurFit);
  V:=V3Sub(Knee,Hip);
  L:=V3Len(V);
  if (L<0.1) or (FittedLength<0.1) then Exit;
  Result.Hip:=Hip;
  Result.Axis:=V3Scale(V,1/Sqr(L));
  Result.Shin:=Shin;
  Result.RelativeChange:=(FittedLength-L)/FittedLength;
end;

function Ramp(A,B,X:Single):Single;inline;
begin
  X:=EnsureRange((X-A)/(B-A),0.0,1.0);
  Result:=X*X*(3-2*X);
end;

function ShinFit(const Knee,Ankle:TTripoVec3; FittedLength:Single;
  Calf,Foot:Integer):TShinFit;
var V:TTripoVec3; L:Single;
begin
  Result:=Default(TShinFit);
  V:=V3Sub(Ankle,Knee);L:=V3Len(V);
  if (L<0.1) or (FittedLength<0.1) or (Calf<0) or (Foot<0) or (Calf=Foot) then Exit;
  Result.Knee:=Knee;
  Result.InvLength:=1/L;
  Result.Axis:=V3Scale(V,Result.InvLength);
  Result.Change:=FittedLength-L;
  Result.Calf:=Calf;
  Result.Foot:=Foot;
end;

function FitShinPoint(const Fit:TShinFit;const Joints:TJointInf;const Weights:TWeightInf;
  var P,N:TTripoVec3):Boolean;
const NearKnee=0.18;NearFoot=0.84;
var I:Integer;D,T,Share,CalfWeight,FootWeight,Slope:Single;
begin
  Result:=False;
  if Abs(Fit.Change)<1e-6 then Exit;
  CalfWeight:=0;FootWeight:=0;
  for I:=0 to 3 do
    if Joints[I]=Fit.Calf then CalfWeight:=CalfWeight+Weights[I]
    else if Joints[I]=Fit.Foot then FootWeight:=FootWeight+Weights[I];
  if CalfWeight<=0 then Exit;
  D:=V3Dot(V3Sub(P,Fit.Knee),Fit.Axis)*Fit.InvLength;
  if D<=NearKnee then Exit;
  { The foot joint already contributes its weight times the change in
    length. Give the rest to the shaft, leaving both joint collars rigid.
    This translation goes into the fitted rest copy only, once per profile. }
  Share:=Min(CalfWeight,Ramp(NearKnee,NearFoot,D)-FootWeight);
  if Share<=0 then Exit;
  P:=V3Add(P,V3Scale(Fit.Axis,Share*Fit.Change));
  if D<NearFoot then begin
    { Inverse transpose of the axial stretch of the fitted surface. }
    T:=(D-NearKnee)/(NearFoot-NearKnee);
    Slope:=Fit.Change*Fit.InvLength*6*T*(1-T)/(NearFoot-NearKnee);
    N:=V3Norm(V3Sub(N,V3Scale(Fit.Axis,V3Dot(N,Fit.Axis)*Slope/Max(0.1,1+Slope))));
  end;
  Result:=True;
end;

function FemurFraction(const Fit:TFemurFit;const P:TTripoVec3;
  const Joints:TJointInf;const Weights:TWeightInf):Single;
var I:Integer; Distance,ShinWeight,Envelope:Single;
begin
  Result:=0;
  if (P.Y<=0.33) or (P.Y>=0.802) or (Abs(P.X)<=0.018) or
    (Abs(Fit.RelativeChange)<1e-6) then Exit;
  Distance:=V3Dot(V3Sub(P,Fit.Hip),Fit.Axis);
  ShinWeight:=0;
  for I:=0 to 3 do
    if Joints[I]=Fit.Shin then ShinWeight:=ShinWeight+Weights[I];
  { Keep the hip, ankle, and first centimetres either side of the
    articulation rigid. Length is distributed over the intervening muscle.
    The hip guard must taper off before the steep central part of the
    length ramp, or a long profile applies both gradients at once.
    Cutoffs are in the canonical mesh's rest metres, before skeleton fit. }
  Envelope:=Ramp(0.33,0.405,P.Y)*(1-Ramp(0.73,0.802,P.Y))*Ramp(0.018,0.040,Abs(P.X));
  Result:=Fit.RelativeChange*Envelope*Max(0.0,Ramp(0.21,0.79,Distance)-ShinWeight);
end;

end.

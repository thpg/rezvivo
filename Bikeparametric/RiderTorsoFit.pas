unit RiderTorsoFit;

{$mode objfpc}{$H+}

{ Fit the shared rest surface after authored morphs and garment ease, before
  skeletal scaling. All lengths are in the original RIDER bind frame (m).
  This unit contains no per-pose state or GPU work. }
interface

uses CastleVectors, RiderBodyParameters;

type
  TClothingPanel = (cpDefault, cpOuterwear, cpShorts, cpUpperSkin, cpFrontBinding);
  TTorsoFit = record
    Side, Depth, Hip, Centre, Below, Above: Single;
  end;

function TorsoFit(const Body: TRiderBodyParameters; Fat: Single;
  Tailored, Outerwear: Boolean; TopKind: Integer): TTorsoFit;
procedure FitTorso(const Fit: TTorsoFit; var P, N: TVector3);

procedure FitClothingPanel(Panel: TClothingPanel; Scale: Single;
  const Bind:TVector3; var P:TVector3);

implementation

uses Math;

{ Performance-neutral corrections in the same frame used by the clothing
  generator. They also apply to previously cached garments. }
procedure FitClothingPanel(Panel: TClothingPanel; Scale: Single;
  const Bind:TVector3; var P:TVector3);
var X,Y,Z,W:Single;
  function Ease(A,B,V:Single):Single;inline;
  var T:Single;
  begin
    T:=EnsureRange((V-A)/(B-A),0,1);
    Result:=T*T*(3-2*T);
  end;
begin
  if Scale<=0 then Exit;
  Y:=Bind.Y/Scale;
  case Panel of
    cpUpperSkin:
      if Y<1.023 then begin
        { Keep the hidden front of the abdomen just below the folded
          return. The asymmetric clearance also covers fuller profiles. }
        W:=(1-Ease(0.984,1.023,Y))*Ease(0.93,0.958,Y);
        P.X:=P.X*(1-0.017*W);
        P.Z:=(P.Z+0.019*Scale)*(1-0.066*W)-0.019*Scale;
      end else if (Y>1.368) and (Y<1.53) and (Abs(Bind.X)<0.065*Scale) then begin
        X:=Abs(Bind.X)/Scale;
        Z:=Bind.Z/Scale;
        { A garment's bare panel has a raised central strip to meet the
          neck. Blend it back into the clavicles in the upright pose.
          Leave the neckline at the edge of the garment supported. }
        W:=Ease(1.368,1.452,Y)*(1-Ease(1.456,1.485,Y))*
           (1-Ease(0.018,0.055,X))*Ease(-0.016,0.012,Z);
        P.Z:=P.Z-0.0092*Scale*W;
        { Keep the skin over the clavicles in contact with the straps. }
        W:=Ease(1.358,1.401,Y)*(1-Ease(1.422,1.466,Y))*
           Ease(0.019,0.038,X)*(1-Ease(0.045,0.064,X))*
           Ease(-0.027,0.005,Z);
        P.Z:=P.Z+0.00155*Scale*W;
        { Return the top edge of the bare shoulder inside the nape.
          Do not leave a projecting lip when the head is turned. }
        W:=Ease(1.47,1.492,Y)*(1-Ease(1.51,1.53,Y))*
           (1-Ease(0.048,0.065,X))*(1-Ease(-0.053,-0.012,Z));
        P.Z:=P.Z+0.006*Scale*W;
        P.X:=P.X*(1-0.077*W);
      end;
    cpFrontBinding:
      if (Y>1.348) and (Y<1.484) and (Abs(Bind.X)<0.075*Scale) then begin
        X:=Abs(Bind.X)/Scale;
        Z:=Bind.Z/Scale;
        { Carry the turned edge of an open neckline with the change in
          chest support. Both sides of the binding move together. }
        W:=Ease(1.348,1.398,Y)*(1-Ease(1.444,1.484,Y))*
           (1-Ease(0.046,0.075,X))*Ease(-0.024,0.011,Z);
        P.Z:=P.Z-Scale*W*(0.00525+0.00315*Ease(0.018,0.043,X));
      end;
    cpShorts:
      if (Y>0.79) and (Y<0.948) then begin
        X:=Abs(Bind.X)/Scale;
        Z:=Bind.Z/Scale;
        { Bridge the two adjoining thigh sections with one cloth face.
          Start above the inseam, leaving both leg openings free to bend.
          Both copies of the fly seam use identical X, Y and Z. }
        W:=Ease(0.797,0.844,Y)*(1-Ease(0.881,0.948,Y))*
           Ease(0.014,0.049,Z)*(1-Ease(0.026,0.092,X));
        P.Z:=P.Z+0.69*W*Scale*Max(0,0.094-Z);
      end;
  end;
end;

function TorsoFit(const Body: TRiderBodyParameters; Fat: Single;
  Tailored, Outerwear: Boolean; TopKind: Integer): TTorsoFit;
var Amount: Single;
begin
  { Preserve the individual frame, soft volume and the range of manual
    waist adjustments. Values are applied to the surface, never to the
    pelvis joints, weight, inseam, saddle support or riding physics. }
  Amount:=Body.Sex*(1-0.44*EnsureRange(Fat,0,1))*(1-0.94*Abs(Body.WaistSize));
  if Outerwear then begin
    { Overcoats bridge the hollow above the pelvis. A longer falloff
      avoids a tuck where a hanging coat clears the trouser pockets. }
    Result.Side:=0.056*Amount;
    Result.Depth:=0.015*Amount;
    Result.Hip:=0;
    Result.Centre:=1.026;
    Result.Below:=0.226;
    Result.Above:=0.172;
  end else if Tailored then begin
    { The common lower torso section extends under the elastic. Blend
      through the waistband to the hip with a gradual flare toward the lower ribs.
      Loose fabric hangs farther out than the skin and fitted panels. }
    if TopKind=4 then Amount:=Amount*0.68
    else if TopKind=3 then Amount:=Amount*0.88;
    Result.Side:=0.196*Amount;
    Result.Depth:=0.068*Amount;
    Result.Hip:=0.012*Amount;
    Result.Centre:=1.042;
    Result.Below:=0.157;
    Result.Above:=0.138;
  end else begin
    { The cycling suit follows an already-shaped athletic torso. }
    Result.Side:=0.068*Amount;
    Result.Depth:=0.045*Amount;
    Result.Hip:=0;
    Result.Centre:=1.054;
    Result.Below:=0.168;
    Result.Above:=0.144;
  end;
end;

procedure FitTorso(const Fit: TTorsoFit; var P, N: TVector3);
const AxisZ = -0.019;
var Radius,T,Waist,WaistSlope,Hip,HipSlope,SX,SZ,DX,DZ:Single;
begin
  if (Fit.Side<=0) or (P.Y<=0.786) or (P.Y>=1.198) then Exit;
  Radius:=Fit.Above;
  if P.Y<Fit.Centre then Radius:=Fit.Below;
  T:=(P.Y-Fit.Centre)/Radius;
  Waist:=Max(0,1-T*T);
  WaistSlope:=-4*T*Waist/Radius;
  Waist:=Waist*Waist;
  T:=(P.Y-0.852)/0.066;
  Hip:=Max(0,1-T*T);
  HipSlope:=-4*T*Hip/0.066;
  SX:=1-Fit.Side*Waist+Fit.Hip*Hip*Hip;
  SZ:=1-Fit.Depth*Waist;
  DX:=P.X*(-Fit.Side*WaistSlope+Fit.Hip*HipSlope);
  DZ:=(P.Z-AxisZ)*(-Fit.Depth*WaistSlope);
  { Inverse transpose of the local map. Both slopes vanish at the
    endpoints. No ring of discontinuous normals at a hem or a belt. }
  N.X:=N.X/SX;
  N.Z:=N.Z/SZ;
  N.Y:=N.Y-DX*N.X-DZ*N.Z;
  P.X:=P.X*SX;
  P.Z:=AxisZ+(P.Z-AxisZ)*SZ;
end;

end.

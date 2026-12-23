{ An alternate, reversible shape for the existing eyelids, eyes, cheeks
  and jaw. Distances are in the same 1.80 m bind coordinates as the skin.
  Bake one delta per vertex during preparation. The live pose, facial
  joints, shadows and the GPU's instanced path all receive the same input. }
unit RiderAnimePortrait;
{$mode objfpc}{$H+}
interface

uses CastleVectors,X3DNodes;

procedure AddPortraitDelta(Attr:TFloatVertexAttributeNode;
  const P,Eye,Mouth:TVector3;Scale:Single;Lash:Boolean=False);

const
  PortraitShapePrefix='#define RIDER_PORTRAIT_SHAPE'#10;
  PortraitLidsPrefix=PortraitShapePrefix+'#define RIDER_PORTRAIT_LIDS'#10;
  PortraitEyeFS = {$I RiderAnimeEye.glsl.inc};
  PortraitSkinFS = {$I RiderAnimeSkin.glsl.inc};

implementation
uses Math;

function Rise(const A,B,V:Single):Single;inline;
begin
  Result:=EnsureRange((V-A)/(B-A),0.0,1.0);
  Result:=Result*Result*(3-2*Result);
end;

procedure AddPortraitDelta(Attr:TFloatVertexAttributeNode;
  const P,Eye,Mouth:TVector3;Scale:Single;Lash:Boolean);
var X,DX,DY,Front,Orbit,Jaw,Nose,Lip,LowerFace,Blink,Side,LongFace,Lift:Single;
    V:TVector3;
begin
  V:=TVector3.Zero;Blink:=0;
  if (P.Y>Mouth.Y-0.09)and(P.Y<Eye.Y+0.048)and(P.Z> -0.02)then begin
    Side:=Sign(P.X);
    X:=Abs(P.X);DX:=X-Abs(Eye.X);DY:=P.Y-Eye.Y;
    Front:=Rise(0.024,0.055,P.Z);
    { Keep the outer corners above the inner corners. The orbit stays
      continuous into the cheeks and stops short of the ears and temples. }
    LongFace:=Rise(0.064,0.072,Eye.Y-Mouth.Y);
    Orbit:=Front*(1-Rise(0.013,0.030,Abs(DX)))*
      (1-Rise(0.007,0.035,Abs(DY)));
    { Limit the displacement on the orbital rim. Do not squash the brow
      into a thin line when the eye opens, or animate it on every blink. }
    Lift:=EnsureRange((1.04-0.22*LongFace)*DY,-0.0058,0.0058);
    Blink:=Lift*Orbit*(1-Rise(0.0056,0.014,Abs(DY)));
    V.X:=Side*((0.32-0.034*LongFace)*DX+0.00094)*Orbit;
    V.Y:=(Lift+((0.057-0.030*LongFace)*DX-0.0019))*Orbit;
    { Reduce projection of the nose tip. Preserve the underlying nostril
      loops and the depth gap between the bridge and either cornea. }
    Nose:=(1-Rise(0.007,0.024,X))*Rise(Mouth.Y+0.003,Mouth.Y+0.022,P.Y)*
      (1-Rise(Eye.Y-0.021,Eye.Y+0.010,P.Y))*Rise(0.077,0.112,P.Z);
    V.Z:=-0.009*Nose;
    V.X:=V.X-0.19*P.X*Nose;
    { Taper the jaw without moving the base of the chin, hair, neck or
      helmet straps. Lip seam, teeth and inner mouth use the same field. }
    Jaw:=Rise(Mouth.Y-0.074,Mouth.Y-0.034,P.Y)*
      (1-Rise(Mouth.Y-0.005,Eye.Y-0.021,P.Y))*Rise(-0.02,0.060,P.Z);
    Lip:=Front*(1-Rise(0.023,0.048,X))*(1-Rise(0.009,0.028,Abs(P.Y-Mouth.Y)));
    V.X:=V.X-P.X*(0.075*Jaw+0.105*Lip);
    V.Z:=V.Z-0.0026*Lip;
    { Lift the chin and lip as a single tapered area. Apply the same
      distance at both sides of the seam, including the enamel mesh. }
    LowerFace:=Rise(Mouth.Y-0.080,Mouth.Y-0.038,P.Y)*
      (1-Rise(Mouth.Y+0.009,Eye.Y-0.022,P.Y))*Rise(-0.006,0.070,P.Z);
    V.Y:=V.Y+(0.0052+0.0013*LongFace)*LowerFace;
    { The drawn lash line lives on the lids. Tuck separate filament
      strips under the skin in this style, including in shadow passes. }
    if Lash then V.Z:=V.Z-0.028;
  end;
  Attr.FdValue.Items.Add(V.X/Scale);
  Attr.FdValue.Items.Add(V.Y/Scale);
  Attr.FdValue.Items.Add(V.Z/Scale);
  { Remove only the vertical enlargement while the upper and lower lids
    close. The real blink still comes from the rig, never from a texture. }
  Attr.FdValue.Items.Add(Blink/Scale);
end;

end.

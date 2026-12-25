{ An alternate, reversible shape for the existing eyelids, eyes, cheeks
  and jaw. Distances are in the same 1.80 m bind coordinates as the skin.
  Bake one delta per vertex during preparation. The live pose, facial
  joints, shadows and the GPU's instanced path all receive the same input. }
unit RiderAnimePortrait;
{$mode objfpc}{$H+}
interface

uses CastleVectors,X3DNodes;

function PortraitDelta(const P,Eye,Mouth:TVector3;Lash:Boolean=False):TVector4;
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

function PortraitDelta(const P,Eye,Mouth:TVector3;Lash:Boolean):TVector4;
var X,DX,DY,Front,Orbit,Jaw,Nose,Lip,LowerFace,ExpressionY,Side,LongFace,Lift,Pad,Chin,Helix,Under:Single;
    V:TVector3;
begin
  V:=TVector3.Zero;ExpressionY:=0;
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
    Lift:=EnsureRange((0.96-0.155*LongFace)*DY,-0.0058,0.0058);
    ExpressionY:=Lift*Orbit*(1-Rise(0.0056,0.014,Abs(DY)));
    V.X:=Side*((0.37-0.041*LongFace)*DX+0.00094)*Orbit;
    V.Y:=(Lift+((0.037-0.029*LongFace)*DX-0.0024))*Orbit;
    { Reduce projection of the nose tip. Preserve the underlying nostril
      loops and the depth gap between the bridge and either cornea. }
    Nose:=(1-Rise(0.007,0.024,X))*Rise(Mouth.Y+0.003,Mouth.Y+0.022,P.Y)*
      (1-Rise(Eye.Y-0.021,Eye.Y+0.010,P.Y))*Rise(0.077,0.112,P.Z);
    V.Z:=-0.008*Nose;
    V.X:=V.X-0.19*P.X*Nose;
    { Taper the jaw without moving the base of the chin, hair, neck or
      helmet straps. Lip seam, teeth and inner mouth use the same field. }
    Jaw:=Rise(Mouth.Y-0.074,Mouth.Y-0.034,P.Y)*
      (1-Rise(Mouth.Y-0.005,Eye.Y-0.021,P.Y))*Rise(-0.02,0.060,P.Z);
    Lip:=Front*(1-Rise(0.023,0.048,X))*(1-Rise(0.009,0.028,Abs(P.Y-Mouth.Y)));
    V.X:=V.X-P.X*((0.083-0.032*LongFace)*Jaw+0.038*Lip);
    V.Z:=V.Z-0.0040*Lip;
    { Support the centre of the upper lip. Keeping the two commissures
      a little lower stops the upper edge forming a V when cheering. }
    V.Y:=V.Y+(0.0012+0.0025*LongFace)*Lip*(1-Rise(0.003,0.023,X));
    { The upper lip rolls over the incisors as the jaw opens. Lift just
      the centre while cheering, retaining the resting mouth at idle.
      Lip and eyelid vertices occupy disjoint areas in the rest pose. }
    if P.Y<Mouth.Y+0.022 then
      ExpressionY:=-0.00218*Lip*(1-Rise(0.0013,0.012,X))*
        Rise(Mouth.Y-0.00089,Mouth.Y+0.00013,P.Y);
    { Keep a single curve from the nose through the lips to the chin in
      profile. The front teeth and mouth lining share this displacement. }
    Pad:=Rise(Mouth.Y-0.037,Mouth.Y-0.007,P.Y)*
      (1-Rise(Mouth.Y+0.002,Mouth.Y+0.024,P.Y))*Rise(0.042,0.085,P.Z);
    Chin:=Rise(Mouth.Y-0.065,Mouth.Y-0.029,P.Y)*
      (1-Rise(Mouth.Y-0.008,Mouth.Y+0.014,P.Y))*Rise(0.025,0.084,P.Z);
    V.Z:=V.Z-0.0025*Pad-0.0012*Chin;
    V.X:=V.X-P.X*(0.053-0.036*LongFace)*Chin;
    { Lift the chin and lip as a single tapered area. Apply the same
      distance at both sides of the seam, including the enamel mesh. }
    LowerFace:=Rise(Mouth.Y-0.080,Mouth.Y-0.038,P.Y)*
      (1-Rise(Mouth.Y+0.009,Eye.Y-0.022,P.Y))*Rise(-0.006,0.070,P.Z);
    V.Y:=V.Y+(0.0069+0.0015*LongFace)*LowerFace;
    { Round the lower face in a separate field. Leave the lip line
      and the neck anchors fixed, lifting the point of the chin only. }
    Under:=Rise(Mouth.Y-0.064,Mouth.Y-0.039,P.Y)*
      (1-Rise(Mouth.Y-0.028,Mouth.Y-0.006,P.Y))*
      Rise(0.005,0.067,P.Z)*(1-Rise(0.024,0.055,X));
    V.Y:=V.Y+(0.0058-0.0013*LongFace)*Under;
    V.Z:=V.Z-0.0016*Under;
    V.X:=V.X+P.X*(0.024+0.080*LongFace)*Under;
    { The drawn lash line lives on the lids. Tuck separate filament
      strips under the skin in this style, including in shadow passes. }
    if Lash then V.Z:=V.Z-0.028;
  end;
  { Keep the outer helix rounded as the ear turns into silhouette. }
  if (Abs(P.X)>0.068) and (P.Z<0.015) then begin
    Helix:=Rise(0.068,0.081,Abs(P.X))*Rise(-0.044,-0.021,P.Z)*
      (1-Rise(-0.004,0.015,P.Z))*Rise(0.005,0.023,P.Y-Mouth.Y)*
      (1-Rise(0.062,0.082,P.Y-Mouth.Y));
    V.X:=V.X-Sign(P.X)*Helix*(0.0016+0.0021*Rise(0.047,0.068,P.Y-Mouth.Y));
    V.Y:=V.Y-0.093*(P.Y-Mouth.Y-0.040)*Helix;
  end;
  { The fourth channel is shared by the lip roll and blink correction. }
  Result:=Vector4(V.X,V.Y,V.Z,ExpressionY);
end;

procedure AddPortraitDelta(Attr:TFloatVertexAttributeNode;
  const P,Eye,Mouth:TVector3;Scale:Single;Lash:Boolean);
var V:TVector4;I:Integer;
begin
  V:=PortraitDelta(P,Eye,Mouth,Lash);
  for I:=0 to 3 do Attr.FdValue.Items.Add(V.Data[I]/Scale);
end;

end.

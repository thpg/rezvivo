{ Shared resting section under the elastic. Height-normalised metres.
  A folded return hides the few mm of ease while the pelvis tilts. }
const
  WaistBodyX=0.151;
  WaistBodyZ=0.095;
  WaistAxisZ=-0.019;
  WaistEase=0.0045;

{ Use the same lower-torso contact surface for the visible skin, the
  trousers and the fitted shirt. X, Y, Z are unscaled bind coordinates. }
procedure FitCharacterWaist(var X,Z:Single;Y:Single);
var Radius,Blend:Single;
begin
  if Y>=1.126 then Exit;
  Radius:=Sqrt(Sqr(X/WaistBodyX)+Sqr((Z-WaistAxisZ)/WaistBodyZ));
  if Radius<=0.42 then Exit;
  Blend:=EnsureRange((1.126-Y)/0.086,0,1);Blend:=Blend*Blend*(3-2*Blend);
  Blend:=1+Blend*(1/Radius-1);
  X:=X*Blend;
  Z:=(Z-WaistAxisZ)*Blend+WaistAxisZ;
end;

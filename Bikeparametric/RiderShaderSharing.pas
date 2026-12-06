unit RiderShaderSharing;
{$mode objfpc}{$H+}
interface
uses X3DNodes;
{ Call once after constructing the code and custom field declarations.
  Values (pose, tint, textures) remain private to each effect instance. }
procedure ShareRiderEffect(const Effect:TEffectNode);
implementation
uses CastleEffectSharing;
procedure ShareRiderEffect(const Effect:TEffectNode);
begin
  ShareEffectProgram(Effect, True);
end;
end.

unit RiderShaderSharing;
{$mode objfpc}{$H+}
interface
uses X3DNodes;
const
  { CGE links separate effect objects on desktop and concatenates their
    sources on GLES. The first consumer can be the garment or the skin. }
  RiderBodyProfileGLSL='#ifndef RIDER_BODY_PROFILE_DECLARED'+#10+
    '#define RIDER_BODY_PROFILE_DECLARED'+#10+'uniform vec4 uBodyProfile;'+#10+'#endif'+#10;
  RiderTissueAttributeGLSL='#ifndef RIDER_TISSUE_ATTRIBUTE_DECLARED'+#10+
    '#define RIDER_TISSUE_ATTRIBUTE_DECLARED'+#10+'attribute vec4 riderTissue;'+#10+'#endif'+#10;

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

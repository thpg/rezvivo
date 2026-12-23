unit ActorScreenMaterial;

{$mode objfpc}{$H+}

interface

const
  { The opaque colour buffer shares its alpha channel with emissive masks.
    255 is unmarked, 239..252 belong to the road and 253 protects a
    continuous surface from contact shading (painted features and the
    neck/shoulder overlap). Shadow maps keep regular opacity. }
  PortraitSurfaceTag = '253.';
  ActorSurfaceTag = '254.';
  ActorSurfaceStart =
    #10'uniform bool castle_ScreenEmission;'#10+
    'void PLUG_fragment_end(inout vec4 c){'#10;
  PortraitSkinSurfaceFS = ActorSurfaceStart+
    { The collarbone and the base of the head share one contour. A narrow
      crease at their intersection is not a contact shadow. Use the same
      rest coordinates for both parts, independent of head rotation. }
    '  bool joinSkin=rsPosition.y>1.417 && rsPosition.y<1.538 && abs(rsPosition.x)<.074;'#10+
    '  bool continuous=rsThermal<.5 && (rsAnimeFace>.5 || joinSkin);'#10+
    '  if(castle_ScreenEmission && c.a>.999)c.a=(continuous ? '+PortraitSurfaceTag+' : '+ActorSurfaceTag+')/255.;'#10+
    '}'#10;
  PortraitDetailSurfaceFS = ActorSurfaceStart+
    '  if(castle_ScreenEmission && rsAnimeFace>.5 && c.a>.999)c.a='+PortraitSurfaceTag+'/255.;'#10+
    '}'#10;
  { The painted textile already includes inked seams and folds.
    Do not outline the garment’s individual mesh triangles again. }
  CostumeSurfaceFS = ActorSurfaceStart+
    '  if(castle_ScreenEmission && c.a>.999)c.a=(raDressed() ? '+PortraitSurfaceTag+' : '+ActorSurfaceTag+')/255.;'#10+
    '}'#10;
  ActorSurfaceFS = ActorSurfaceStart+
    '  if(castle_ScreenEmission && c.a>.999)c.a='+ActorSurfaceTag+'/255.;'#10+
    '}'#10;

implementation

end.

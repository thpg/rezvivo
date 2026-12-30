program MenuGraphicsPolicyTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, GameMenuLayout, GameGraphicsOptions, Osm3dRenderProfile;
procedure Check(B:Boolean;const S:String);
begin if not B then raise Exception.Create(S) end;
const Widths:array[0..5]of Integer=(360,480,640,960,1280,1920);
  Heights:array[0..3]of Integer=(400,540,720,1080);
var P:TGraphicsPreset;O:TGraphicsOption;V,Original:TGraphicsValues;
  W,H,AA:Integer;L:TMenuLayout;
begin
  Check(not OfferRenderScale(-50,0,True,True,True),'screen native at tested resolution');
  Check(OfferRenderScale(-50,0,True,True,False),'larger framebuffer fallback');
  Check(OfferRenderScale(-50,0,True,False,True),'raster fallback');
  Check(not OfferRenderScale(-25,0,True,False,False),'redundant full-renderer scale');
  Check(OfferRenderScale(-25,-25,True,True,True),'existing selected scale');
  Check(OfferRenderScale(-25,0,False,False,True),'universal scale');
  Check((ShadowFilterForBackend(1,3)=1) and (ShadowFilterForBackend(4,3)=16) and
    (ShadowFilterForBackend(4,0)=4),'screen and raster shadow choices');
  if not UniversalRenderer then begin
    for W:=0 to 3 do begin
      Check(EffectiveGraphicsValue(goWorldComplexity,W)=3,'full road material');
      Check(EffectiveGraphicsValue(goHair,W)=3,'full hair detail');
      Check(EffectiveGraphicsValue(goVegetationComplexity,W) in [0,3],'vegetation detail tiers');
    end;
    Check(EffectiveGraphicsValue(goSoftening,2)=1,'single enabled softness');
  end;
  for W in Widths do
    for H in Heights do begin
      L:=MenuLayout(W,H,False,True);
      Check((L.PageLeft>=0) and (W-L.PageLeft-24>=300),'unusable page width');
      Check(H-L.HeaderHeight>=190,'header consumed screen');
      Check(L.NavigationWidth<=W,'drawer outside screen');
      Check(MenuInterfaceScale(W,H,96,1,False)>=1,'shrunk desktop text');
    end;
  Check(not MenuLayout(2400,1080,False,False).Compact,'large screen collapsed');
  Check(MenuLayout(2400/MenuInterfaceScale(2400,1080,480,1,True),
    1080/MenuInterfaceScale(2400,1080,480,1,True),True,False).Compact,'high resolution phone mistaken for monitor');
  Check(Abs(MenuInterfaceScale(2400,1080,480,1,True)/
    MenuInterfaceScale(1200,540,240,1,True)-2)<0.001,'physical size changed with resolution');
  Check(Abs(MenuInterfaceScale(2560,1600,320,1,True)/
    MenuInterfaceScale(1280,800,160,1,True)-2)<0.001,'tablet scale changed with resolution');
  for P:=Low(P) to High(P) do begin
    Original:=GraphicsDefaults;Original[goFrameLimit]:=30;Original[goAntialiasing]:=0;
    V:=GraphicsPresetValues(P,Original);
    for O:=Low(O) to High(O) do begin
      Check(ValidGraphicsValue(O,V[O]),'invalid preset '+GraphicsKeys[O]);
      Check(V[O]=EffectiveGraphicsValue(O,V[O]),'capability bypass');
    end;
    Check(V[goFrameLimit]=30,'frame preference lost');
    Check(V[goAntialiasing]=0,'unrequested framebuffer rebuild');
    if (P=gpBalanced) and not UniversalRenderer then
      Check((V[goShadowSize]=0) and (V[goTrees]=2),'middle profile cost');
    if P<=gpLight then begin
      Check((V[goTrees]=0) and (V[goGrass]=0),'costly vegetation in light preset');
      Check((V[goRtxReflections]=0) and (V[goSoftening]=0),'postprocessing in light preset');
    end;
    Check(MatchingGraphicsPreset(V)>=0,'preset not identifiable');
  end;
  for AA:=0 to GraphicsChoiceCount(goAntialiasing)-1 do
    for P:=Low(P) to High(P) do begin
      Original:=GraphicsDefaults;
      Original[goAntialiasing]:=GraphicsChoiceValue(goAntialiasing,AA);
      Original[goUpscaleSmoothing]:=AA mod 2;
      V:=GraphicsPresetValues(P,Original);
      Check(V[goAntialiasing]=EffectiveGraphicsValue(goAntialiasing,Original[goAntialiasing]),'preset lost render scale');
      Check(V[goUpscaleSmoothing]=Original[goUpscaleSmoothing],'preset lost upscaling preference');
    end;
  Writeln('PASS menu layouts, readable text, lightweight presets and preserved pacing');
end.

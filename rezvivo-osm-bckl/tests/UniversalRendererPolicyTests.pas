program UniversalRendererPolicyTests;
{$mode objfpc}{$H+}
uses SysUtils, Osm3dRenderProfile, GameGraphicsOptions, GameGraphicsAutoPolicy;
procedure Check(Value: Boolean; const MessageText: String);
begin if not Value then raise Exception.Create(MessageText) end;
{ The Full renderer intentionally folds a few legacy quality levels.
  Keep asserting exact values for every choice after leaving Universal. }
function FullValue(Option: TGraphicsOption; Value: Integer): Integer;
begin
  if not GraphicsOptionAvailable(Option) then Exit(0);
  Result := Value;
  case Option of
    goWorldComplexity, goHair: Result := 3;
    goSoftening: if Value > 1 then Result := 1;
    goVegetationComplexity: Result := 3 * Ord(Value >= 2);
  end;
end;
var Option: TGraphicsOption; I, V, Tier: Integer;
  Original, Candidate: TGraphicsValues;
begin
  SetRenderProfile(orpUniversal);
  for Option:=Low(Option) to High(Option) do
    for I:=0 to GraphicsChoiceCount(Option)-1 do
    begin
      V:=EffectiveGraphicsValue(Option,GraphicsChoiceValue(Option,I));
      Check(ValidGraphicsValue(Option,V),'invalid effective '+GraphicsKeys[Option]);
      Check(EffectiveGraphicsValue(Option,V)=V,'unstable effective '+GraphicsKeys[Option]);
    end;
  Check(EffectiveGraphicsValue(goTrees,4)>0,'procedural trees disabled');
  Check(EffectiveGraphicsValue(goGrass,1)=1,'procedural grass disabled');
  Check(EffectiveGraphicsValue(goShadowSize,4096)>0,'raster shadows disabled');
  Check(EffectiveGraphicsValue(goRtxReflections,1)=0,'RTX entered Universal renderer');
  Original:=GraphicsDefaults;
  for Option:=Low(Option) to High(Option) do
    Original[Option]:=EffectiveGraphicsValue(Option,Original[Option]);
  for Tier:=0 to 4 do
  begin
    Candidate:=GraphicsAutoCandidate(Tier,Original,4);
    for Option:=Low(Option) to High(Option) do
      Check(Candidate[Option]=EffectiveGraphicsValue(Option,Candidate[Option]),
        'Auto bypassed Universal limit: '+GraphicsKeys[Option]);
    Check(Candidate[goFrameLimit]=Original[goFrameLimit],'Auto changed FPS preference');
    Check(Candidate[goAntialiasing]=Original[goAntialiasing],'Auto changed active framebuffer');
  end;
  SetRenderProfile(orpFull);
  if FullRendererSupported then
    for Option:=Low(Option) to High(Option) do
      for I:=0 to GraphicsChoiceCount(Option)-1 do
      begin
        V:=GraphicsChoiceValue(Option,I);
        Check(EffectiveGraphicsValue(Option,V)=FullValue(Option,V),
          Format('Full profile mismatch for %s input %d expected %d got %d',
            [GraphicsKeys[Option],V,FullValue(Option,V),EffectiveGraphicsValue(Option,V)]));
      end
  else Check(UniversalRenderer,'GLES accepted Full renderer');
  Writeln('PASS Universal renderer: valid capabilities, procedural features, Auto, Full isolation');
end.

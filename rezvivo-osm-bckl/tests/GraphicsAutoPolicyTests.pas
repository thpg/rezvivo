program GraphicsAutoPolicyTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils,Math,GameGraphicsOptions,GameGraphicsAutoPolicy;
procedure Check(OK:Boolean;const Text:string);
begin if not OK then raise Exception.Create(Text);end;
procedure CheckAndroidUpgrade;
const
  Prior: TGraphicsValues = (30,0,0,1,60,0,0,1,0,1,0,0,0,0,0,0,0,1,0,0,0);
  SavedKeys = [Low(TGraphicsOption)..High(TGraphicsOption)] - [goWorldCache];
var Profile, Expected: TGraphicsValues; Key: TGraphicsOption;
begin
  Profile:=Prior;
  Expected:=Prior;
  Expected[goAntialiasing]:=-50;
  UpgradeAndroidGraphicsDefaults(Profile,SavedKeys,0);
  Check(GraphicsChanges(Profile,Expected)=[],'upgrade only the old phone scale');
  Profile:=Prior;
  UpgradeAndroidGraphicsDefaults(Profile,SavedKeys,AndroidGraphicsDefaultsVersion);
  Check(GraphicsChanges(Profile,Prior)=[],'preserve native resolution after upgrade');
  for Key in SavedKeys do begin
    Profile:=Prior;
    UpgradeAndroidGraphicsDefaults(Profile,SavedKeys-[Key],0);
    Check(GraphicsChanges(Profile,Prior)=[],'leave partial profile intact');
    Profile[Key]:=GraphicsChoiceValue(Key,Ord(GraphicsChoiceValue(Key,0)=Prior[Key]));
    if Profile[Key]=Prior[Key] then Continue;
    Expected:=Profile;
    UpgradeAndroidGraphicsDefaults(Profile,SavedKeys,0);
    Check(GraphicsChanges(Profile,Expected)=[],'preserve custom '+GraphicsKeys[Key]);
  end;
end;
var Original,Candidate:TGraphicsValues;Tier,I,Cap,AA:Integer;
    O:TGraphicsOption;Samples:array[0..59]of Double;CopySamples:array[0..59]of Double;
    Score:Double;
begin
  CheckAndroidUpgrade;
  Original:=GraphicsDefaults;
  {$ifdef ANDROID}
  Check(Original[goFrameLimit]=30,'mobile pacing default');
  Check(GraphicsResolutionScale(Original[goAntialiasing])=0.5,'mobile 3D should start at half size');
  Check(Original[goUpscaleSmoothing]=0,'keep the sharper mobile upscaler by default');
  Check((Original[goShadowSize]=0)and(Original[goGrass]=0),'mobile defaults should not add costly layers');
  Check((Original[goRiderComplexity]=0)and(Original[goWorldComplexity]=0),'start at low detail on mobile');
  Check((ResolvedGraphicsValue(Original,goAntialiasing)=-50)and
    (EffectiveGraphicsValue(goAntialiasing,0)=0),'respect both default and explicit full size');
  {$else}
  Check(GraphicsResolutionScale(Original[goAntialiasing])=1,'non-Android default scale changed');
  {$endif}
  for Cap:=0 to GraphicsChoiceCount(goFrameLimit)-1 do
    for AA:=0 to GraphicsChoiceCount(goAntialiasing)-1 do begin
      Original[goFrameLimit]:=GraphicsChoiceValue(goFrameLimit,Cap);
      Original[goAntialiasing]:=GraphicsChoiceValue(goAntialiasing,AA);
      Original[goUpscaleSmoothing]:=AA mod 2;
      for Tier:=-1 to 5 do begin
        Candidate:=GraphicsAutoCandidate(Tier,Original);
        Check(Candidate[goFrameLimit]=Original[goFrameLimit],'Auto changed user frame limit');
        Check(Candidate[goAntialiasing]=EffectiveGraphicsValue(goAntialiasing,Original[goAntialiasing]),'Auto requested unmeasured AA/restart');
        Check(Candidate[goUpscaleSmoothing]=Original[goUpscaleSmoothing],'Auto changed upscaling preference');
        Check(Candidate[goVegetationCache]<=1,'Auto enabled fast cache without spare-CPU measurement');
        Check(Candidate[goVegetationAdaptive]=1,'final profile lacks adaptive protection');
        for O:=Low(O)to High(O)do Check(ValidGraphicsValue(O,Candidate[O]),'invalid graphics profile');
      end;
      if Original[goFrameLimit]>0 then
        Check(AutoTargetFPS(Original)=Original[goFrameLimit],'explicit target was lost')
      else Check(AutoTargetFPS(Original)=60,'VSync/unlimited should use 60 FPS for Auto');
    end;
  Original:=GraphicsDefaults;
  Candidate:=GraphicsAutoCandidate(0,Original);
  Check((Candidate[goGrass]=0)and(Candidate[goTrees]=0)and(Candidate[goShadowSize]=0),'minimum tier is not conservative');
  Candidate:=GraphicsAutoCandidate(1,Original);
  Check((Candidate[goTrees]=0)and(Candidate[goGrass]=0)and(Candidate[goShadowSize]=512)and(Candidate[goShadowFilter]=4)and(Candidate[goShadowDistance]=60),'low profile');
  {$ifdef ANDROID}
  for Tier:=2 to 4 do begin
    Candidate:=GraphicsAutoCandidate(Tier,Original);
    Check((Candidate[goTrees]=1)and(Candidate[goShadowSize]=1024)and
      (Candidate[goShadowFilter]=4)and(Candidate[goShadowDistance]=60),'mobile hardware limits');
  end;
  {$else}
  Candidate:=GraphicsAutoCandidate(2,Original);
  Check((Candidate[goTrees]=2)and(Candidate[goShadowSize]=2048)and(Candidate[goShadowFilter]=4)and(Candidate[goShadowDistance]=100),'medium profile');
  Candidate:=GraphicsAutoCandidate(3,Original);
  Check((Candidate[goTrees]=3)and(Candidate[goShadowSize]=2048)and(Candidate[goShadowFilter]=16)and(Candidate[goShadowDistance]=160),'high profile');
  Candidate:=GraphicsAutoCandidate(4,Original);
  Check((Candidate[goTrees]=4)and(Candidate[goShadowSize]=4096)and(Candidate[goTextures]=Original[goTextures]),'ultra profile');
  {$endif}
  Original[goTextures]:=3;
  Candidate:=GraphicsAutoCandidate(0,Original,4);
  Check(Candidate[goTextures]=EffectiveGraphicsValue(goTextures,3),'slow geometry blurred textures despite spare VRAM');
  Candidate:=GraphicsAutoCandidate(4,Original,0);
  Check(Candidate[goTextures]=0,'exhausted VRAM did not cap textures');
  Candidate:=GraphicsAutoCandidate(0,Original,2);
  Check(Candidate[goTextures]=EffectiveGraphicsValue(goTextures,2),'unknown memory conservative texture cap');
  Original[goTextures]:=0;
  Candidate:=GraphicsAutoCandidate(4,Original,4);
  Check(Candidate[goTextures]=0,'Auto silently raised user texture setting');

  Check(GraphicsAutoMemoryTier(8192,8192,False)=2,'unknown VRAM authorized Ultra');
  Check(GraphicsAutoMemoryTier(-1,8192,True)=2,'negative free space is not unknown');
  Check(GraphicsAutoMemoryTier(0,8192,True)=0,'known exhausted VRAM treated as unknown');
  Check(GraphicsAutoMemoryTier(1000000,512,True)=0,'invalid free exceeds physical VRAM');
  Check(GraphicsAutoMemoryTier(639,0,True)=0,'free-space reserve missing');
  Check(GraphicsAutoMemoryTier(640,0,True)=1,'low memory threshold');
  Check(GraphicsAutoMemoryTier(1024,0,True)=2,'medium memory threshold');
  Check(GraphicsAutoMemoryTier(1792,0,True)=3,'high memory threshold');
  Check(GraphicsAutoMemoryTier(3328,0,True)=4,'ultra memory threshold');
  Check(GraphicsAutoMemoryTier(4000,8192,True)=4,'sufficient large VRAM rejected');
  for I:=1 to 20000 do
    Check(GraphicsAutoMemoryTier(I,8192,True)>=GraphicsAutoMemoryTier(I-1,8192,True),
      'known memory budget is not monotonic');

  for I:=0 to High(Samples)do Samples[I]:=10;
  Check(Abs(GraphicsAutoScore(Samples)-10)<1e-9,'stable frames score');
  Samples[20]:=1000;
  Check(Abs(GraphicsAutoScore(Samples)-10)<1e-9,'single isolated spike changes selected tier');
  Samples[20]:=10;Samples[High(Samples)]:=1000;
  Check(Abs(GraphicsAutoScore(Samples)-10)<1e-9,'single tail spike changes selected tier');
  for I:=0 to High(Samples)do Samples[I]:=10;
  for I:=54 to 59 do Samples[I]:=30;
  Check(GraphicsAutoScore(Samples)>20,'short sustained slow tail hidden by p90');
  for I:=0 to High(Samples)do Samples[I]:=10;
  Samples[10]:=60;Samples[30]:=60;
  Check(GraphicsAutoScore(Samples)>20,'repeated severe stalls hidden by p90');
  for I:=0 to High(Samples)do Samples[I]:=I+1;
  CopySamples:=Samples;Score:=GraphicsAutoScore(Samples);
  Check(Score>=54,'90th percentile lost');
  Check(CompareMem(@Samples[0],@CopySamples[0],SizeOf(Samples)),'scoring reordered input samples');
  Check(IsInfinite(GraphicsAutoScore([])),'empty trial accepted');
  Check(IsInfinite(GraphicsAutoScore([10,10,10,10,10,10,10])),'too-short trial accepted');
  Check(IsInfinite(GraphicsAutoScore([0,-1,NaN,Infinity,0,0,0,0])),'invalid GPU samples accepted');
  Check(GraphicsAutoPass(14,60)and not GraphicsAutoPass(14.2,60),'15 percent headroom missing');
  Check(GraphicsAutoPass(28,30)and not GraphicsAutoPass(29,30),'30 FPS budget wrong');
  Check(not GraphicsAutoPass(Infinity,60)and not GraphicsAutoPass(NaN,60)and
    not GraphicsAutoPass(0,60)and not GraphicsAutoPass(10,0),'invalid timing/target passed');
  Writeln('PASS graphics Auto policy: presets, AA/FPS preservation, VRAM reserve, p90/tails, headroom');
end.

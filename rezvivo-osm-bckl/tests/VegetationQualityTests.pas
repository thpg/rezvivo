program VegetationQualityTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, Osm3dVegetationBudget, Osm3dVegetationQuality,
  GameGraphicsOptions, GrassModel;
procedure Check(OK:Boolean;const MessageText:string);
begin if not OK then raise Exception.Create(MessageText);end;
function GeometryCoverage(Q:Single):Single;
var T:Single;
begin
  T:=EnsureRange((Q-0.35)/0.6,0.0,1.0);
  Result:=T*T*(3-2*T);
end;
var Level,I:Integer;P:TVegetationDetail;Load:TTreeLoadControl;
    Q,PreviousCoverage,NextCoverage,Distance,Gentle,Fast:Single;
    Budget:Int64;Option:TGraphicsOption;
begin
  Check(BranchRangeScale(False,0.42)=1,'sapling keeps tree quality');
  Check(BranchRangeScale(True,1.4)>BranchRangeScale(True,0.55),'higher shrub visible longer');
  Check(BranchRangeScale(True,10)=1,'large shrub range');
  Check(Abs(BranchPreload(0.35,120,165)-87)<0.001,'full 45 metre moving lead');
  Check(BranchPreload(1,120,165)=165,'tree cache unchanged');
  for Option:=Low(TGraphicsOption) to High(TGraphicsOption) do begin
    Check(ValidGraphicsValue(Option,GraphicsDefaults[Option]),'invalid default option');
    for I:=0 to GraphicsChoiceCount(Option)-1 do
      Check(ValidGraphicsValue(Option,GraphicsChoiceValue(Option,I)) and
        (GraphicsChoiceCaption(Option,I)<>''),'invalid graphics choice');
  end;
  Check((LegacyTreeQuality(0)=0) and (LegacyTreeQuality(50)=1) and
    (LegacyTreeQuality(100)=2) and (LegacyTreeQuality(150)=3) and
    (LegacyTreeQuality(300)=4),'old distance migration');
  for Level:=1 to 4 do begin
    P:=VegetationPreset(Level);
    Check((P.TreeFadeStart<P.TreeDistance) and
      (P.TreeDistance<P.TreePreloadDistance),'preload precedes crossfade');
    Check((P.Grass.BladeStart<P.Grass.BladeEnd) and
      (P.Grass.TopStart>P.Grass.BladeEnd) and
      (P.Grass.TopEnd<P.Grass.ViewFade) and
      (P.Grass.ViewFade<P.Grass.ViewEnd),'grass transitions overlap incorrectly');
    Check((P.GrassCacheRadius>P.Grass.ViewEnd+P.GrassRefreshStep+4) and
      (P.GrassCacheRadius<=256),'grass generation fails to cover visible area');
    Check(P.Grass.DensityEnd<P.Grass.BladeEnd,'density changes after geometry disappears');
    Check((GrassLodHeightScale(0.09)>0) and
      (GrassLodHeightScale(0.85)=1),'tall herbs retain full detail range');
    Check(P.TreePreloadDistance-P.TreeDistance>=14*P.TreeFadeSeconds,
      'preload gives enough time at 50 km/h');
    Check(TreeDistanceQuality(P.TreePreloadDistance,P.TreeFadeStart,P.TreeDistance)=0,
      'preloading does not change visible atlas');
    Check(TreeDistanceQuality(P.TreeFadeStart,P.TreeFadeStart,P.TreeDistance)=1,
      'full geometry at inner transition');
    Check(AdvanceTreeQuality(0,1,1/144,P.TreeFadeSeconds,7)=1,'ready foreground trunk remains solid after camera cut');
    Check(AdvanceTreeQuality(0,0,1/30,P.TreeFadeSeconds,3)=0,'never promote a mesh that is not ready');
    Check(AdvanceTreeQuality(0,0.65,1/30,P.TreeFadeSeconds,12)<0.45,'keep partial distant target');
    Check(AdvanceTreeQuality(0,1,1/60,P.TreeFadeSeconds,27)<0.8,'no snap in transition region');
    Q:=0;PreviousCoverage:=0;
    for I:=0 to 2400 do begin
      Distance:=P.TreePreloadDistance-I*14/60;
      Q:=AdvanceTreeQuality(Q,TreeDistanceQuality(Distance,P.TreeFadeStart,P.TreeDistance),
        1/60,P.TreeFadeSeconds,Distance);
      NextCoverage:=GeometryCoverage(Q);
      Check(NextCoverage>=PreviousCoverage-0.00001,'approaching tree never reverts to atlas');
      Check(NextCoverage-PreviousCoverage<0.03,'no one-frame LOD jump');
      PreviousCoverage:=NextCoverage;
    end;
    Check(Q=1,'ready tree reaches full geometry');
    for I:=1 to 180 do Q:=AdvanceTreeQuality(Q,0,1/60,P.TreeFadeSeconds);
    Check(Q=0,'leaving tree returns to batch without a lingering individual draw');
  end;
  SetVegetationQuality(4,0,True);Load:=Default(TTreeLoadControl);
  Gentle:=Load.UploadInterval;
  SetVegetationQuality(4,2,True);Fast:=Load.UploadInterval;
  Check((Fast>0) and (Fast<Gentle*0.5),'cache speed affects an unloaded renderer');
  for I:=1 to 600 do Load.Observe(1/30,60);
  Check(Load.Level>=3,'sustained low FPS slows background cache work');
  Check(Load.UploadInterval>Fast,'overload reduces upload pressure');
  Check((Load.UploadBudgetMS>=0.35) and (Load.UploadBudgetMS<=1.5),
    'bounded GPU admission even under persistent overload');
  Check(VegetationDetail.TreeStableRange,'Ultra keeps its procedural radius');
  Budget:=TreeCacheBudget(128*1024*1024,Int64(6)*1024*1024*1024,Int64(8)*1024*1024*1024);
  Check(Budget=TREE_CACHE_MAX_BYTES,'large VRAM permits at most 512 MiB');
  Check(TreeReturnBudget(128 shl 20,48 shl 20,False)=32 shl 20,'return capped by cache');
  Check(TreeReturnBudget(512 shl 20,250 shl 20,False)=48 shl 20,'bounded return reserve');
  Check(TreeReturnBudget(128 shl 20,112 shl 20,False)=0,'live cache gets priority');
  Check(TreeReturnBudget(512 shl 20,24 shl 20,True)=0,'release for waiting uploads');
  Check(TreeCacheBudget(0,-1,0)<=128*1024*1024,'unknown VRAM uses a conservative cache');
  WriteLn('PASS: vegetation distance transitions, preload, cache rate and VRAM budget');
end.

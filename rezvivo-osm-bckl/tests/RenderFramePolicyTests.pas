program RenderFramePolicyTests;

{$mode objfpc}{$H+}

uses SysUtils, GameGraphicsOptions, GameGraphicsAutoPolicy,
  Osm3dRenderProfile, Osm3dShadowPolicy;

var Checks:Integer;

procedure Check(OK:Boolean;const MessageText:string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(MessageText);
end;

procedure ProfileMatrix;
var Profile:TOsmRenderProfile; Backend,Tier:Integer;
    Input,Candidate,Actual:TGraphicsValues; O:TGraphicsOption; Plan:TShadowPlan;
begin
  for Profile:=Low(Profile) to High(Profile) do begin
    SetRenderProfile(Profile);
    for Backend:=0 to 3 do begin
      Input:=GraphicsDefaults;
      Input[goWorldShadows]:=Backend;
      Input[goRtxReflections]:=1;
      for Tier:=0 to 4 do begin
        Candidate:=GraphicsAutoCandidate(Tier,Input,4);
        Actual:=ResolvedGraphicsProfile(Candidate);
        for O:=Low(O) to High(O) do
          Check(Actual[O]=Candidate[O],'Auto vs ride: '+GraphicsKeys[O]);
        Plan:=GraphicsShadowPlan(Actual,Actual[goShadowSize]>0,True);
        if UniversalRenderer then Check(Plan.Mode in [shOff,shRaster],'desktop pass on Universal');
        if not UniversalRenderer and (Tier=2) and (Backend=3) then
          Check((Plan.Mode=shRayScreen) and (Plan.Filter=16),'screen filter differs at medium');
        if not UniversalRenderer and (Tier=2) and (Backend=1) then
          Check((Plan.Mode=shCachedTrees) and (Plan.Filter=4),'cached trees at medium');
        Check(Input[goWorldShadows]=Backend,'resolving changed the stored backend');
      end;
    end;
  end;
  SetRenderProfile(orpFull);
  Input:=GraphicsDefaults;
  Actual:=Input;
  Inc(Actual[goHair]); Inc(Actual[goGrass]);
  Check(GraphicsChanges(Input,Actual)=[goHair,goGrass],'changed set');
  Check(GraphicsChanges(Actual,Actual)=[],'spurious invalidation');
end;

procedure ShadowModes;
var S:TShadowPlan;
begin
  S:=ShadowPlan(True,False,True,3,2048,16,100);
  Check((S.Mode=shRaster) and not S.World and not S.Reflections,'rider-only shadows');
  S:=ShadowPlan(False,True,True,3,0,16,100);
  Check((S.Mode=shOff) and not S.World and not S.Reflections,'disabled shadows');
  Check(ShadowStatus(shOff,False,False,False,False,False)=ssDisabled,'off');
  Check(ShadowStatus(shRaster,False,True,True,False,True)=ssPreparing,'missing raster work');
  Check(ShadowStatus(shRaster,True,False,False,False,False)=ssReady,'plain raster');
  Check(ShadowStatus(shCachedTrees,True,False,True,False,True)=ssPreparing,'pending tree cache');
  Check(ShadowStatus(shCachedTrees,True,True,False,False,False)=ssReady,'cache requires RTX');
  Check(ShadowStatus(shRayAtlas,True,True,False,True,False)=ssRasterFallback,'atlas fallback');
  Check(ShadowStatus(shRayAtlas,True,True,True,False,False)=ssReady,'ray atlas');
  Check(ShadowStatus(shRayScreen,False,False,True,False,False)=ssPreparing,'no trace submitted');
  Check(ShadowStatus(shRayScreen,False,False,True,False,True)=ssReady,'ray screen');
  Check(ShadowStatus(shRayScreen,False,False,False,True,False)=ssFailed,'failed screen pipeline');
end;

begin
  ProfileMatrix;
  ShadowModes;
  Writeln('PASS render frame policy: ',Checks,' checks');
end.

program SeasonalSunTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, SceneDaylight, Osm3dSceneLighting;
var Checks,I,J:Integer;
    Noon,A,B,Last,Summer,Winter:TVector3;
    Headlights,Weight,Phase:Single;
    Palette:TVector4;
procedure Check(Valid:Boolean; const Text:string);
begin
  if not Valid then raise Exception.Create(Text);
  Inc(Checks);
end;
begin
  Noon:=Vector3(0.40,0.72,-0.55).Normalize;
  SetDaylightHour(12);
  SetWorldSeason(0.25);
  Summer:=SolarDirection(Noon);
  Check((Summer-Noon).Length<0.00001,'summer noon changed');
  SetWorldSeason(0.75);
  Winter:=SolarDirection(Noon);
  Check((Winter.Y>0.36) and (Winter.Y<0.49),'winter elevation');
  Check(Abs(Winter.X*Summer.Z-Winter.Z*Summer.X)<0.00001,'noon azimuth');
  for I:=0 to 95 do begin
    SetDaylightHour(I*0.25);
    SetWorldSeason(0.25);
    A:=SolarDirection(Noon);
    Weight:=SunShadowWeight;Headlights:=VehicleHeadlightPower;
    Palette:=DaylightPalette;
    for J:=0 to 16 do begin
      Phase:=J/16;
      SetWorldSeason(Phase);
      B:=SolarDirection(Noon);
      Check(Abs(B.Length-1)<0.00001,'solar direction normalization');
      Check(Abs(KeyLightDirection(Noon).Length-1)<0.00001,'key light normalization');
      Check(B.Y<=A.Y+0.00001,'sun exceeded summer');
      if A.Y<=0.00001 then Check((A-B).Length<0.00001,'night or horizon moved');
      Check((A.Y*B.Y)>=-1e-10,'horizon swap');
      Check(Abs(SunShadowWeight-Weight)<0.00001,'shadow clock changed');
      Check(Abs(VehicleHeadlightPower-Headlights)<0.00001,'headlights changed');
      Check((DaylightPalette-Palette).Length<0.00001,'phase palette changed');
    end;
  end;
  SetDaylightHour(12);
  SetWorldSeason(0.25);
  StartWorldSeasonTransition(0.75,100);
  Check(DaylightTransitionActive,'season failed to defer ray scene rebuilds');
  Last:=Summer;
  for I:=1 to 108 do begin
    UpdateWorldSeason(100+Round(I*1000/30));
    B:=SolarDirection(Noon);
    Check((B-Last).Length<0.008,'abrupt sun change');
    Check(B.Y<=Last.Y+1e-6,'elevation reversal');
    Check(DaylightTransitionActive=(I<108),'stale transition flag');
    Last:=B;
  end;
  Check((Last-Winter).Length<0.00001,'final winter direction');
  StartWorldSeasonTransition(0.25,5000);
  SetDaylightHour(16,True);
  SetWorldSeason(0.75);
  Check(DaylightTransitionActive,'season ended a clock transition');
  StartWorldSeasonTransition(0.5,5200);
  SetDaylightHour(16,False);
  Check(DaylightTransitionActive,'clock ended a season transition');
  StartWorldSeasonTransition(0.75,5200);
  Check(not DaylightTransitionActive,'cancelled season remained active');
  WriteLn('PASS seasonal sun checks=',Checks);
end.

program WorldSeasonTransitionTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, TreeSeason, Osm3dSceneLighting, Osm3dStudioSettings,
  CastleVectors, X3DFields, X3DNodes, SceneDaylight, Osm3dEffectUtils,
  Osm3dTilePreview, Osm3dGeoMath, Osm3dHeightmap;

var Checks: Integer;
procedure Check(Condition: Boolean; const Reason: string);
begin
  if not Condition then raise Exception.Create(Reason);
  Inc(Checks);
end;

procedure Sample(TimeMS: QWord; Expected: Single);
begin
  UpdateWorldSeason(TimeMS);
  Check(Abs(WorldSeasonPhase-Expected)<0.00001,
    Format('at %d ms expected %.6f got %.6f',[TimeMS,Expected,WorldSeasonPhase]));
  Check(Abs(WorldSnowCover-WinterSnowCover(WorldSeasonPhase))<0.00001,
    'snow and foliage clocks diverged');
end;

type
  TPlane=class
    function SampleHeight(const Box:TLatLonBox;Count:Integer):THeightArray;
  end;

function TPlane.SampleHeight(const Box:TLatLonBox;Count:Integer):THeightArray;
var I:Integer;
begin
  Result:=nil;
  SetLength(Result,Count*Count);
  for I:=0 to High(Result) do Result[I]:=1000+I mod Count;
end;

procedure CheckDistantTerrain;
var Terrain:TOsm3dFarGround;Plane:TPlane;Geo:TLatLon;
    A,B,C:TVector3;Radii:array[0..31] of Single;I:Integer;
begin
  Geo:=TLatLon.Make(46.43,9.78);
  A:=Vector3(-800,0,350);B:=A+Vector3(256,0,0);C:=B+Vector3(0,0,-260);
  Plane:=TPlane.Create;
  try
    Terrain:=TOsm3dFarGround.Create(nil,Geo,1024,3,Length(Radii),3,
      Vector3(0,1,0),@Plane.SampleHeight);
    try
      Terrain.Scene.Translation:=A;
      Terrain.Retarget(Geo,B,@Plane.SampleHeight);
      Check((Terrain.Scene.Translation-A).Length<0.01,'old mountains jumped to new centre');
      Check(Abs(Terrain.ClipMargin-256)<0.01,'lost terrain overlap');
      for I:=0 to High(Radii) do Radii[I]:=1750+I;
      Terrain.SetClip(Radii);
      Check(not Terrain.Animate(0.2),'premature end of terrain motion');
      Check((Terrain.Scene.Translation-(A+B)*0.5).Length<0.01,'centre does not follow height blend');
      Terrain.Retarget(Geo,C,@Plane.SampleHeight);
      Check((Terrain.Scene.Translation-(A+B)*0.5).Length<0.01,'second rebase jumped');
      Check(Terrain.Animate(0.41),'missing end of terrain motion');
      Check((Terrain.Scene.Translation-C).Length<0.01,'new centre missed');
      Check((Terrain.ClipMargin=0) and not Terrain.Animate(0.01),'stale margin or perpetual reclip');
      Terrain.Retarget(Geo,Vector3(6000,0,33),@Plane.SampleHeight);
      Check((Terrain.ClipMargin=0) and (Terrain.Scene.Translation.X=6000),'seek interpolated unrelated heights');
    finally Terrain.Free end;
  finally Plane.Free end;
end;

procedure CheckGroundLight;
const Hours: array[0..4] of Single=(6.0,8.0,12.0,18.0,23.0);
var Effect:TEffectNode;N:TVector3;Sun:TSFVec3f;Surface:TSFVec4f;I:Integer;
begin
  N:=Vector3(0.42,0.84,-0.36).Normalize;
  SetDaylightHour(8);
  Effect:=BuildGroundBlendEffect(0.4,0.6,0.35,0.6,0.7,0.8,100,300,N);
  try
    Sun:=TSFVec3f(Effect.Field('osm3dSunToward'));
    Surface:=TSFVec4f(Effect.Field('rz_surface'));
    Check((Sun<>nil) and (Surface<>nil),'missing terrain lighting fields');
    Check((Sun.Value-KeyLightDirection(N)).Length<0.00001,'initial terrain light');
    SetWorldSeason(0.75);
    for I:=0 to High(Hours) do begin
      SetDaylightHour(Hours[I]);
      Check((Sun.Value-KeyLightDirection(N)).Length<0.00001,'stale distant terrain sun');
      Check(Surface.Value.W=1,'lost snow on distant terrain');
    end;
    SetWorldSeason(0.25);
    Check(Surface.Value.W=0,'distant snow persisted in summer');
  finally Effect.Free end;
  SetDaylightHour(12);
end;

var I: Integer;
begin
  CheckGroundLight;
  CheckDistantTerrain;
  SetWorldSeason(0.5);
  StartWorldSeasonTransition(0.75,100);
  Check(ProceduralVegetationSeason=0.75,'panel target was lost');
  Sample(100,0.5);
  Sample(1000,0.625);
  Check((WorldSnowCover>0) and (WorldSnowCover<1),'missing intermediate snow');
  Sample(1000,0.625);
  Sample(1900,0.75);
  Check(WorldSnowCover=1,'winter without snow');
  StartWorldSeasonTransition(0,2000);
  Sample(2900,0.875);
  Sample(3800,0);
  StartWorldSeasonTransition(0.75,3900);
  Sample(4800,0.875);
  StartWorldSeasonTransition(0.25,4800);
  Sample(4800,0.875);
  Sample(5700,0);
  Sample(7500,0.25);
  StartWorldSeasonTransition(0.75,7600);
  Sample(76000,0.75);
  StartWorldSeasonTransition(0,77000);
  SetWorldSeason(1.25);
  Sample(78000,0.25);
  Check((WorldSnowCover=0) and (ProceduralVegetationSeason=0.25),
    'loading a new world kept the previous transition');
  StartWorldSeasonTransition(0.75,80000);
  for I:=0 to 108 do Sample(80000+Round(I*1000/30),0.25+I/216);
  Check(WorldTreeShadowTarget=0.75,'shadow target lost on completion');
  StartWorldSeasonTransition(0,84000);
  UpdateWorldSeason(84250);
  Check(WorldTreeShadowTarget=0.75,'unsettled click triggered a BVH');
  StartWorldSeasonTransition(0.25,84250);
  UpdateWorldSeason(84550);
  Check(WorldTreeShadowTarget=0.75,'second click did not coalesce');
  UpdateWorldSeason(84700);
  Check(WorldTreeShadowTarget=0.25,'requested shadow season did not publish');
  SetWorldSeason(0.5);
  Check(WorldTreeShadowTarget=0.5,'instant load retained the old shadow target');
  WriteLn('PASS WorldSeasonTransitionTests checks=',Checks);
end.

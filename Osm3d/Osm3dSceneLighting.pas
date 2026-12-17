unit Osm3dSceneLighting;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, CastleVectors, X3DNodes, X3DFields;
type
  TSceneLighting = record
    Enabled: Boolean;
    Tone: Integer;
    Exposure, Sun, Sky, Ground: Single;
    RoadDetail, WaterSpread, WaterReflection:Single;
  end;
const
  ROAD_SCREEN_GLSL = {$I shaders/road_screen.glsl.inc};
  SNOW_SURFACE_GLSL = {$I shaders/snow_surface.glsl.inc};
  SCENE_LIGHTING_GLSL = {$I shaders/scene_lighting.glsl.inc};
{ SetWorldSeason is immediate for loading and offline captures. The ride
  panel starts a transition, sampled once in the visual update, before any
  shadow, colour or reflection pass. All consumers read the same phase. }
procedure SetWorldSeason(Phase: Single);
procedure StartWorldSeasonTransition(Phase: Single; NowMS: QWord);
procedure UpdateWorldSeason(NowMS: QWord);
function WorldSeasonPhase: Single;
function WorldTreeShadowTarget: Single;
function WorldSnowCover: Single;
function SceneLighting: TSceneLighting;
procedure SetSceneLighting(const Value: TSceneLighting);
procedure AttachSceneLighting(Effect: TEffectNode; Lighting:Boolean=True; Surface:Boolean=False);
implementation
uses Math, Osm3dStudioSettings, TreeSeason, SceneDaylight;
type
  TBinding = class
    Owner:TEffectNode;
    Params, Light, Surface: TSFVec4f;
    procedure Gone(const Node: TX3DNode);
    procedure Update;
  end;
var Bindings: TList; Guard: TRTLCriticalSection; Current: TSceneLighting; Snow: Single;
    SeasonPhase: Single = TREE_SUMMER;
    SeasonFrom, ShadowTarget: Single;
    SeasonStart: QWord;
    ChangingSeason: Boolean;
procedure TBinding.Gone(const Node: TX3DNode);
begin
  EnterCriticalSection(Guard);
  try Bindings.Remove(Self); finally LeaveCriticalSection(Guard); end;
  Free;
end;
procedure TBinding.Update;
begin
  if Params<>nil then Params.Send(Vector4(Ord(Current.Enabled), Current.Tone, Current.Exposure, Snow));
  if Light<>nil then Light.Send(Vector4(Current.Sun, Current.Sky, Current.Ground, SeasonPhase));
  if Surface<>nil then Surface.Send(Vector4(Current.RoadDetail,Current.WaterSpread,Current.WaterReflection,Snow));
end;
function WorldSnowCover: Single;
begin
  Result:=Snow;
end;
function WorldSeasonPhase: Single;
begin
  Result:=SeasonPhase;
end;
function WorldTreeShadowTarget: Single;
begin
  if ChangingSeason then Result:=ShadowTarget
  else Result:=ProceduralVegetationSeason;
end;
procedure PublishSeason(Phase: Single);
var I: Integer; NewSnow: Single;
begin
  Phase:=WrapTreeSeason(Phase);
  NewSnow:=WinterSnowCover(Phase);
  SetDaylightSeason(Phase,ChangingSeason);
  EnterCriticalSection(Guard);
  try
    { Summer and autumn can both have zero snow but different ground litter. }
    if (Snow=NewSnow) and (SeasonPhase=Phase) then Exit;
    SeasonPhase:=Phase;
    Snow:=NewSnow;
    for I:=0 to Bindings.Count-1 do TBinding(Bindings[I]).Update;
  finally LeaveCriticalSection(Guard); end;
end;
procedure SetWorldSeason(Phase: Single);
begin
  ProceduralVegetationSeason:=WrapTreeSeason(Phase);
  ChangingSeason:=False;
  PublishSeason(ProceduralVegetationSeason);
end;
procedure StartWorldSeasonTransition(Phase: Single; NowMS: QWord);
begin
  { The panel selects the next season relative to its last request, even
    when rapidly clicked. Resume from what the player actually sees. }
  ShadowTarget:=WorldTreeShadowTarget;
  ProceduralVegetationSeason:=WrapTreeSeason(Phase);
  SeasonFrom:=SeasonPhase;
  SeasonStart:=NowMS;
  ChangingSeason:=SeasonFrom<>ProceduralVegetationSeason;
  SetDaylightSeason(SeasonPhase,ChangingSeason);
end;
procedure UpdateWorldSeason(NowMS: QWord);
const
  QuarterMS=1800;
  ShadowRequestMS=375;
  StepsPerQuarter=QuarterMS*30 div 1000;
var Step,Phase:Single;
begin
  if not ChangingSeason or (NowMS<=SeasonStart) then Exit;
  { Collect the target, not a series of intermediate masks. Coalesce
    adjacent clicks while the visible blend is still near its start. }
  if NowMS-SeasonStart>=ShadowRequestMS then ShadowTarget:=ProceduralVegetationSeason;
  { Elapsed wall time also works in a paused ride and across long frames.
    At most 30 uniform updates per second, independent of tile count. }
  Step:=Round(Min(2.0,(NowMS-SeasonStart)/Double(QuarterMS))*StepsPerQuarter)/
    (4.0*StepsPerQuarter);
  Phase:=AdvanceTreeSeason(SeasonFrom,ProceduralVegetationSeason,Step);
  if (Abs(Phase-ProceduralVegetationSeason)<0.000001) or (Step>=0.5) then
  begin
    Phase:=ProceduralVegetationSeason;
    ChangingSeason:=False;
  end;
  if (Phase<>SeasonPhase) or not ChangingSeason then PublishSeason(Phase);
end;
function SceneLighting: TSceneLighting;
begin
  EnterCriticalSection(Guard);
  try Result := Current; finally LeaveCriticalSection(Guard); end;
end;
procedure SetSceneLighting(const Value: TSceneLighting);
var I: Integer;
begin
  EnterCriticalSection(Guard);
  try
    Current := Value;
    Current.Tone := EnsureRange(Current.Tone, 0, 2);
    Current.Exposure := EnsureRange(Current.Exposure, 0.1, 4.0);
    Current.Sun := EnsureRange(Current.Sun, 0.0, 16.0);
    Current.Sky := EnsureRange(Current.Sky, 0.0, 4.0);
    Current.Ground := EnsureRange(Current.Ground, 0.0, 4.0);
    Current.RoadDetail:=EnsureRange(Current.RoadDetail,0.0,1.5);
    Current.WaterSpread:=EnsureRange(Current.WaterSpread,0.0,1.5);
    Current.WaterReflection:=EnsureRange(Current.WaterReflection,0.0,1.0);
    for I := 0 to Bindings.Count-1 do TBinding(Bindings[I]).Update;
  finally LeaveCriticalSection(Guard); end;
end;
procedure AttachSceneLighting(Effect: TEffectNode; Lighting:Boolean; Surface:Boolean);
var B: TBinding;
begin
  if (Effect.Field('rz_scene') <> nil) or (Effect.Field('rz_surface')<>nil) then Exit;
  EnterCriticalSection(Guard);
  try
    B := TBinding.Create;
    B.Owner:=Effect;
    if Lighting then begin
    B.Params := TSFVec4f.Create(Effect, True, 'rz_scene',
      Vector4(Ord(Current.Enabled), Current.Tone, Current.Exposure, Snow));
    B.Light := TSFVec4f.Create(Effect, True, 'rz_light',
      Vector4(Current.Sun, Current.Sky, Current.Ground, SeasonPhase));
    Effect.AddCustomField(B.Params); Effect.AddCustomField(B.Light);
    end;
    if Surface then begin
      B.Surface:=TSFVec4f.Create(Effect,True,'rz_surface',
        Vector4(Current.RoadDetail,Current.WaterSpread,Current.WaterReflection,Snow));
      Effect.AddCustomField(B.Surface);
    end;
    Effect.AddDestructionNotification(@B.Gone); Bindings.Add(B);
  finally LeaveCriticalSection(Guard); end;
end;
procedure ReleaseBindings;
var B:TBinding;
begin
  while Bindings.Count>0 do begin
    B:=TBinding(Bindings[Bindings.Count-1]);
    Bindings.Delete(Bindings.Count-1);
    B.Owner.RemoveDestructionNotification(@B.Gone);
    B.Free;
  end;
  FreeAndNil(Bindings);
end;
initialization
  InitCriticalSection(Guard); Bindings := TList.Create;
  Current.Enabled := True; Current.Tone := 1;
  Current.Exposure := 0.85; Current.Sun := 8.0;
  Current.Sky := 0.85; Current.Ground := 0.35;
  Current.RoadDetail:=1.0; Current.WaterSpread:=1.5; Current.WaterReflection:=0.5;
finalization
  ReleaseBindings; DoneCriticalSection(Guard);
end.

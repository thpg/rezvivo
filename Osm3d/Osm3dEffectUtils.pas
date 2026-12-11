unit Osm3dEffectUtils;

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses
  X3DNodes;

{ Shared tail for the counter effects: append (not replace) Effect onto
  App's effect list, preserving any existing LOD/atlas/glass effect.

  CRITICAL: TAppearanceNode.SetEffects internally clears FdEffects via
  TMFNode.AssignItems before re-adding. During the clear, each existing
  effect's parent-field count drops to zero, which (KeepExisting=0
  default) triggers destruction. By the time SetEffects re-adds them,
  our array holds dangling pointers → CGE crashes in AddParentField
  with "Self = nil".

  Fix: bump KeepExisting on each existing effect before SetEffects,
  decrement after. KeepExisting > 0 makes RemoveParentField a no-op
  for destruction. }
procedure ChainEffectApp(App: TAppearanceNode; Effect: TEffectNode);
{ Блендинг цвета по расстоянию от камеры: near -> цвет травы, far -> цвет дальней
  земли. Общий для тайлов-заглушек и дальней земли. }
function BuildGroundBlendEffect(GR, GG, GB, FR, FG, FB, NearM, FarM: Single): TEffectNode;

implementation

uses
  SysUtils, X3DFields, CastleVectors, CastleRenderOptions, CastleEffectSharing, Osm3dSceneLighting;

{$IFDEF IAM_LIVE}
uses
  Osm3dIamLive;
{$ENDIF}

procedure ChainEffectApp(App: TAppearanceNode; Effect: TEffectNode);
var
  Existing: array of TEffectNode;
  OldCount, I: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1668);{$ENDIF}
  OldCount := App.FdEffects.Count;
  SetLength(Existing, OldCount + 1);
  for I := 0 to OldCount - 1 do
  begin
    Existing[I] := App.FdEffects[I] as TEffectNode;
    if Existing[I] <> nil then
      Existing[I].KeepExistingBegin;
  end;
  Existing[OldCount] := Effect;
  try
    App.SetEffects(Existing);
  finally
    for I := 0 to OldCount - 1 do
      if Existing[I] <> nil then
        Existing[I].KeepExistingEnd;
  end;
end;


function BuildGroundBlendEffect(GR, GG, GB, FR, FG, FB, NearM, FarM: Single): TEffectNode;
var Eff: TEffectNode; PV, PF: TEffectPartNode; VS, FSrc: string;
begin
  VS := 'varying vec3 osm3dBlendEye;' + LineEnding +
    'void PLUG_vertex_eye_space(const in vec4 vertex_eye, const in vec3 normal_eye)' + LineEnding +
    '{ osm3dBlendEye = vertex_eye.xyz; }' + LineEnding;
  FSrc := 'varying vec3 osm3dBlendEye;' + LineEnding +
    'uniform vec4 rz_surface;' + LineEnding +
    'uniform vec3 osm3dBlendNearColor, osm3dBlendFarColor;' + LineEnding +
    'uniform float osm3dBlendNear, osm3dBlendFar;' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  float t = clamp((length(osm3dBlendEye) - osm3dBlendNear) / max(0.001, osm3dBlendFar - osm3dBlendNear), 0.0, 1.0);' + LineEnding +
    '  fragment_color.rgb = mix(osm3dBlendNearColor, osm3dBlendFarColor, t);' + LineEnding +
    '  fragment_color.rgb=mix(fragment_color.rgb,mix(vec3(.78,.82,.85),vec3(.70,.76,.82),t),rz_surface.w);' + LineEnding +
    '  fragment_color.a = 1.0;' + LineEnding +
    '}' + LineEnding;
  PV := TEffectPartNode.Create; PV.ShaderType := stVertex;   PV.Contents := VS;
  PF := TEffectPartNode.Create; PF.ShaderType := stFragment; PF.Contents := FSrc;
  Eff := TEffectNode.Create; Eff.SetParts([PV, PF]);
  Eff.AddCustomField(TSFVec3f.Create(Eff, True, 'osm3dBlendNearColor', Vector3(GR, GG, GB)));
  Eff.AddCustomField(TSFVec3f.Create(Eff, True, 'osm3dBlendFarColor', Vector3(FR, FG, FB)));
  Eff.AddCustomField(TSFFloat.Create(Eff, True, 'osm3dBlendNear', NearM));
  Eff.AddCustomField(TSFFloat.Create(Eff, True, 'osm3dBlendFar', FarM));
  AttachSceneLighting(Eff,False,True);
  ShareEffectProgram(Eff);
  Result := Eff;
end;

end.

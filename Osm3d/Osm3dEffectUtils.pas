unit Osm3dEffectUtils;

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses
  X3DNodes, CastleVectors;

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
function BuildGroundBlendEffect(GR, GG, GB, FR, FG, FB, NearM, FarM: Single;
  const SunToward: TVector3): TEffectNode;

implementation

uses
  SysUtils, X3DFields, CastleRenderOptions, CastleEffectSharing, Osm3dSceneLighting,
  SceneDaylight, Osm3dGlslLib;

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


function BuildGroundBlendEffect(GR, GG, GB, FR, FG, FB, NearM, FarM: Single;
  const SunToward: TVector3): TEffectNode;
var Eff: TEffectNode; PV, PF: TEffectPartNode; VS, FSrc: string;
    Sun: TVector3;
begin
  { The ring and the temporary tiles use the same local axes as the detailed
    ground. Their smooth normals already follow the current height morph.
    Compute relief per vertex, relative to a horizontal patch, so level
    ground keeps the existing transition colours at all hours. }
  VS := 'varying vec3 osm3dBlendEye;' + LineEnding +
    'varying vec2 osm3dRelief;' + LineEnding +
    'varying vec2 osm3dRockUV;' + LineEnding +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + LineEnding +
    'uniform vec3 osm3dSunToward;' + LineEnding +
    'void PLUG_vertex_object_space(inout vec4 vertex_object, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  vec3 n = normal_object.y < 0. ? -normal_object : normal_object;' + LineEnding +
    '  float slope = dot(n.xz,n.xz);' + LineEnding +
    '  float face = dot(n,osm3dSunToward) - osm3dSunToward.y;' + LineEnding +
    '  osm3dRelief = vec2(clamp(face,-.72,.60),smoothstep(.04,.62,slope));' + LineEnding +
    '}' + LineEnding +
    'void PLUG_vertex_eye_space(const in vec4 vertex_eye, const in vec3 normal_eye)' + LineEnding +
    '{' + LineEnding +
    '  osm3dBlendEye = vertex_eye.xyz;' + LineEnding +
    '  vec3 p = position_eye_to_world_space(vertex_eye).xyz;' + LineEnding +
    '  osm3dRockUV = (p.xz + p.y*vec2(.31,-.23))*(1./96.);' + LineEnding +
    '}' + LineEnding;
  FSrc := 'varying vec3 osm3dBlendEye;' + LineEnding +
    'varying vec2 osm3dRelief;' + LineEnding +
    'varying vec2 osm3dRockUV;' + LineEnding +
    'uniform vec4 rz_surface;' + LineEnding +
    'uniform vec3 osm3dBlendNearColor, osm3dBlendFarColor;' + LineEnding +
    'uniform float osm3dBlendNear, osm3dBlendFar;' + LineEnding +
    'float osm3dRidgeKey(vec2 p) {' + LineEnding +
    '  vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));' + LineEnding +
    '  q+=dot(q,q.yzx+33.33); return fract((q.x+q.y)*q.z);' + LineEnding +
    '}' + LineEnding +
    'float osm3dRidge(vec2 p) {' + LineEnding +
    '  vec2 i=floor(p),f=fract(p); f=f*f*(3.-2.*f);' + LineEnding +
    '  return mix(mix(osm3dRidgeKey(i),osm3dRidgeKey(i+vec2(1.,0.)),f.x),' + LineEnding +
    '             mix(osm3dRidgeKey(i+vec2(0.,1.)),osm3dRidgeKey(i+vec2(1.)),f.x),f.y);' + LineEnding +
    '}' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  float t = clamp((length(osm3dBlendEye) - osm3dBlendNear) / max(0.001, osm3dBlendFar - osm3dBlendNear), 0.0, 1.0);' + LineEnding +
    '  fragment_color.rgb = mix(osm3dBlendNearColor, osm3dBlendFarColor, t);' + LineEnding +
    '  fragment_color.rgb=mix(fragment_color.rgb,mix(vec3(.78,.82,.85),vec3(.70,.76,.82),t),rz_surface.w);' + LineEnding +
    '  float facing = osm3dRelief.x;' + LineEnding +
    '  float rock = osm3dRelief.y;' + LineEnding +
    '  // Break up exposed rock on steep faces. Two bands fixed to the world,' + LineEnding +
    '  // fading before the narrowest features fall below pixel resolution.' + LineEnding +
    '  if(rock>.015 && rz_surface.w>0.) {' + LineEnding +
    '    float reach = 1.-smoothstep(4700.,11800.,length(osm3dBlendEye));' + LineEnding +
    '    vec2 p = osm3dRockUV;' + LineEnding +
    '    float stone = .66*osm3dRidge(p)+.34*osm3dRidge(mat2(2.4,-1.8,1.8,2.4)*p);' + LineEnding +
    '    float bare = smoothstep(.47,.67,stone+.45*rock);' + LineEnding +
    '    rock = mix(rock,bare,rz_surface.w*reach*.73*smoothstep(.015,.38,rock));' + LineEnding +
    '  }' + LineEnding +
    '  vec3 relief = vec3(1.) - rock*vec3(.39,.36,.33)' + LineEnding +
    '      + min(0.,facing)*vec3(.85,.76,.60) + max(0.,facing)*vec3(.53,.47,.39);' + LineEnding +
    '  fragment_color.rgb *= clamp(relief,vec3(.31,.36,.42),vec3(1.19));' + LineEnding +
    '  fragment_color.a = 1.0;' + LineEnding +
    '}' + LineEnding;
  PV := TEffectPartNode.Create; PV.ShaderType := stVertex;   PV.Contents := VS;
  PF := TEffectPartNode.Create; PF.ShaderType := stFragment; PF.Contents := FSrc;
  Eff := TEffectNode.Create;
  Eff.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
  Eff.SetParts([PV, PF]);
  Eff.AddCustomField(TSFVec3f.Create(Eff, True, 'osm3dBlendNearColor', Vector3(GR, GG, GB)));
  Eff.AddCustomField(TSFVec3f.Create(Eff, True, 'osm3dBlendFarColor', Vector3(FR, FG, FB)));
  Eff.AddCustomField(TSFFloat.Create(Eff, True, 'osm3dBlendNear', NearM));
  Eff.AddCustomField(TSFFloat.Create(Eff, True, 'osm3dBlendFar', FarM));
  Sun := SunToward;
  if Sun.LengthSqr < 0.001 then Sun := DEFAULT_SUN_TOWARD;
  Eff.AddCustomField(TSFVec3f.Create(Eff, True, 'osm3dSunToward', Sun));
  BindSolarDirection(Eff, TSFVec3f(Eff.Field('osm3dSunToward')));
  AttachSceneLighting(Eff,False,True);
  ShareEffectProgram(Eff);
  Result := Eff;
end;

end.

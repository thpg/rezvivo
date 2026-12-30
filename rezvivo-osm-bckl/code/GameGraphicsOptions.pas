unit GameGraphicsOptions;

{$I castleconf.inc}
{$I GameBuildFeatures.inc}

interface

uses SysUtils, Osm3dRenderProfile, Osm3dShadowPolicy;

type
  TGraphicsOption = (goFrameLimit, goAntialiasing, goShadowSize,
    goShadowFilter, goShadowDistance, goGrass, goTrees, goTextures,
    goVegetationCache, goVegetationAdaptive,goHair,goSoftening,goWorldShadows,goRtxReflections,goRiderComplexity,goWorldComplexity,goVegetationComplexity,goRenderer,goWorldCache,goUpscaleSmoothing,goNeuralRiders);
  TGraphicsPreset = (gpEconomy, gpLight, gpBalanced, gpHigh);
  TGraphicsValues = array[TGraphicsOption] of Integer;
  TGraphicsOptions = set of TGraphicsOption;
  TGraphicsChangeEvent = procedure(Sender: TObject; Changed: TGraphicsOptions) of object;

const
  GraphicsKeys: array[TGraphicsOption] of String =
    ('fps_limit', 'msaa', 'shadow_size', 'shadow_filter', 'shadow_distance',
     'grass', 'vegetation_quality', 'textures', 'vegetation_cache', 'vegetation_adaptive','hair_quality','cinematic_softening','world_shadow_backend','rtx_reflections','rider_complexity','world_complexity','vegetation_complexity','renderer','world_cache','upscale_smoothing','neural_riders');
  GraphicsTitles: array[TGraphicsOption] of String =
    ('Frame rate limit', 'Anti-aliasing / render scale', 'Shadow map', 'Shadow filtering',
     'Shadow distance', '3D grass', 'Vegetation quality', 'Texture quality:',
     'Vegetation preparation', 'Adapt vegetation to frame rate','Hair quality','Cinematic softness','World shadows','RTX reflections','People','Road material complexity','Vegetation complexity','Renderer','World image cache','Smooth upscaling','Neural riders');
  GraphicsHints: array[TGraphicsOption] of String =
    ('VSync follows your monitor. A lower limit reduces GPU load.',
     'MSAA smooths edges after restarting. Render scale reduces 3D width and height immediately; 50% uses one quarter of the pixels. Interface stays sharp. Restart to change the previous MSAA sample count.',
     'One map for riders, buildings and vegetation. Higher resolution uses more GPU memory.',
     'Hard edges are faster. Softer edges smooth the shadow outline.',
     'Shorter distance reduces the amount of geometry drawn into shadows.',
     'Turn off grass blades to improve performance. The ground stays grass-covered.',
     'Controls detail distance, transition width, grass density and cache size together. Ultra prioritizes smooth transitions.',
     'Texture changes apply to newly loaded scenes.',
     'Gentle reduces loading spikes. Fast prepares vegetation sooner but uses more frame time.',
     'Reduce background work and distant detail when below the frame limit. Ultra keeps the procedural tree range.',
     'Controls hair detail, lighting and motion update rate. Applies immediately.',
     'Soft lens edges and distant scenery. Keeps the central rider area and interface clear. Applies immediately.',
     'Cached trees reuses distant shadows. RTX screen uses one ray-traced shadow for every visible surface, including riders and distant scenery. Other shadow methods are disabled. RTX requires a ray-tracing GPU.',
     'Reflects buildings, trees and terrain in water and windows. Requires RTX world shadows.',
     'Controls spectator density and rider clothing detail.',
     'Full keeps detailed road relief. Lower modes use cached normals and remove parallax. Road layout and markings stay unchanged.',
     'Changes branches, needles, blade geometry and wind at the same distance. LOD distance is controlled separately.',
     'Universal keeps GPU animation and procedural shaders with lighter materials, vegetation and shadows. Takes effect after restarting the game.',
     'Improves performance by reusing distant scenery, but may cause visual artifacts. Uses additional GPU memory. Off by default.',
     'In reduced resolution: off shows large sharp pixels; on smooths edges in the finished image.',
     'Cycling suit for every rider, using selected top and bottom colors. Models are optional and loaded only while enabled. Missing or incompatible models use ordinary riders.');
  GraphicsPresetTitles: array[TGraphicsPreset] of String =
    ('Battery saver', 'Lightweight', 'Balanced', 'High');
  GraphicsPresetHints: array[TGraphicsPreset] of String =
    ('Baked trees and ground cover, simple materials, no dynamic shadows or effects.',
     'Baked vegetation, small hard shadows and light materials.',
     'Procedural vegetation, soft shadows and detailed materials.',
     'Dense vegetation, detailed materials and longer soft shadows.');
  { The world-image cache is available for process-local renderer diagnostics. }
  AndroidGraphicsDefaultsVersion = 1;
  AndroidDefaultScale = -50;
  GraphicsDefaults: TGraphicsValues =
    {$if defined(ANDROID)}
    { Half each 3D dimension on phones. CGE draws the HUD at native size.
      Keep custom profiles, including full resolution, on subsequent loads. }
    (30,AndroidDefaultScale,0,1,60,0,0,1,0,1,0,0,0,0,0,0,0,1,0,0,0);
    {$elseif defined(OpenGLES)}
    (30,0,0,1,60,0,0,1,0,1,0,0,0,0,0,0,0,1,0,0,0);
    {$else}
    (-1, 0, 2048, 16, 160, 1, 2, 3, 1, 1,2,1,1,0,3,3,3,0,0,0,0);
    {$endif}
  GraphicsDisplayOrder: array[TGraphicsOption] of TGraphicsOption =
    (goRenderer,goFrameLimit,goAntialiasing,goWorldCache,goNeuralRiders,goRiderComplexity,goWorldComplexity,goVegetationComplexity,goWorldShadows,goRtxReflections,goShadowSize,goShadowFilter,
     goShadowDistance,goGrass,goTrees,goTextures,
     goVegetationCache,goVegetationAdaptive,goHair,goSoftening,goUpscaleSmoothing);

function GraphicsPresetValues(Preset: TGraphicsPreset; const Original: TGraphicsValues): TGraphicsValues;
function MatchingGraphicsPreset(const Values: TGraphicsValues): Integer;

function GraphicsChoiceCount(Option: TGraphicsOption): Integer;
function GraphicsChoiceValue(Option: TGraphicsOption; Index: Integer): Integer;
function GraphicsChoiceCaption(Option: TGraphicsOption; Index: Integer): String;
function ValidGraphicsValue(Option: TGraphicsOption; Value: Integer): Boolean;
function OfferRenderScale(Choice, Current: Integer; FullRenderer, ScreenShadows, SmallViewport: Boolean): Boolean;
function ShadowFilterForBackend(Filter,Backend:Integer):Integer;
function EffectiveGraphicsValue(Option: TGraphicsOption; Value: Integer): Integer;
{ Resolve capability limits and interdependent choices for a single version of
  the settings. Never store the result back just to query a render option. }
function ResolvedGraphicsValue(const Values:TGraphicsValues; Option:TGraphicsOption):Integer;
function ResolvedGraphicsProfile(const Values:TGraphicsValues):TGraphicsValues;
function GraphicsShadowPlan(const Values:TGraphicsValues; Enabled,World:Boolean):TShadowPlan;
function GraphicsChanges(const Before,After:TGraphicsValues):TGraphicsOptions;
function GraphicsOptionAvailable(Option: TGraphicsOption): Boolean;
{ Negative AA values are a resolution choice, never a multisample count. }
function GraphicsResolutionScale(Antialiasing: Integer): Single;

procedure UpgradeAndroidGraphicsDefaults(var Values: TGraphicsValues;
  const Loaded: TGraphicsOptions; const SavedVersion: Integer);

implementation

uses Math;

procedure UpgradeAndroidGraphicsDefaults(var Values: TGraphicsValues;
  const Loaded: TGraphicsOptions; const SavedVersion: Integer);
const
  { Before 0.8.4 even untouched profiles stored every active graphics key.
    Only upgrade an exact, complete match. A saved version protects a later
    choice of native resolution even when all other options are unchanged. }
  OldDefaults: TGraphicsValues = (30,0,0,1,60,0,0,1,0,1,0,0,0,0,0,0,0,1,0,0,0);
var O: TGraphicsOption;
begin
  if SavedVersion <> 0 then Exit;
  for O := Low(TGraphicsOption) to High(TGraphicsOption) do
    if (O <> goWorldCache) and
       ((not (O in Loaded)) or (Values[O] <> OldDefaults[O])) then Exit;
  Values[goAntialiasing] := AndroidDefaultScale;
end;

function GraphicsOptionAvailable(Option: TGraphicsOption): Boolean;
begin
  Result := True;
  {$ifdef REZVIVO_NO_NEURAL_RIDERS}
  if Option = goNeuralRiders then Result := False;
  {$endif}
end;

function GraphicsResolutionScale(Antialiasing: Integer): Single;
begin
  case Antialiasing of
    -75: Result := 0.75;
    -50: Result := 0.5;
    -33: Result := 1.0 / 3.0;
    -25: Result := 0.25;
  else Result := 1;
  end;
end;

function GraphicsPresetValues(Preset: TGraphicsPreset; const Original: TGraphicsValues): TGraphicsValues;
const
  ShadowSizes: array[TGraphicsPreset] of Integer = (0,512,2048,2048);
  Filters: array[TGraphicsPreset] of Integer = (1,1,4,16);
  Distances: array[TGraphicsPreset] of Integer = (60,60,100,160);
  Trees: array[TGraphicsPreset] of Integer = (0,0,2,3);
  Textures: array[TGraphicsPreset] of Integer = (1,1,2,3);
begin
  Result:=Original; { Preserve frame pacing, MSAA and renderer selection. }
  Result[goShadowSize]:=ShadowSizes[Preset];Result[goShadowFilter]:=Filters[Preset];
  Result[goShadowDistance]:=Distances[Preset];Result[goTrees]:=Trees[Preset];
  Result[goGrass]:=Ord(Preset>=gpBalanced);Result[goTextures]:=Textures[Preset];
  Result[goVegetationCache]:=Ord(Preset>=gpBalanced);Result[goVegetationAdaptive]:=1;
  Result[goHair]:=Ord(Preset);Result[goRiderComplexity]:=Ord(Preset);
  Result[goWorldComplexity]:=Ord(Preset);Result[goVegetationComplexity]:=Ord(Preset);
  Result[goWorldShadows]:=Ord(Preset>=gpBalanced);Result[goRtxReflections]:=0;
  if (Preset=gpBalanced) and not UniversalRenderer then
    Result[goShadowSize]:=0;
  Result[goSoftening]:=0;
  Result:=ResolvedGraphicsProfile(Result);
end;

function MatchingGraphicsPreset(const Values: TGraphicsValues): Integer;
var P: TGraphicsPreset; O: TGraphicsOption; V: TGraphicsValues; Same: Boolean;
begin
  for P:=Low(P) to High(P) do begin
    V:=GraphicsPresetValues(P,Values);Same:=True;
    for O:=Low(O) to High(O) do if V[O]<>Values[O] then Same:=False;
    if Same then Exit(Ord(P));
  end;
  Result:=-1;
end;

function OfferRenderScale(Choice, Current: Integer; FullRenderer, ScreenShadows, SmallViewport: Boolean): Boolean;
begin
  { Keep an existing explicit preference. For a new choice on the full
    renderer, half resolution is the fallback outside the profiled case. }
  Result := (Choice >= 0) or (Choice = Current) or not FullRenderer or
    ((Choice = -50) and not (ScreenShadows and SmallViewport));
end;

function ShadowFilterForBackend(Filter,Backend:Integer):Integer;
begin
  if (Backend=3) and (Filter=4) then Result:=16 else Result:=Filter;
end;

function EffectiveGraphicsValue(Option: TGraphicsOption; Value: Integer): Integer;
begin
  if not GraphicsOptionAvailable(Option) then Exit(0);
  Result := Value;
  if not UniversalRenderer then begin
    case Option of
      goWorldComplexity,goHair: Result:=3;
      goSoftening: Result:=Min(Value,1);
      goVegetationComplexity:
        if Value<=1 then Result:=0 else Result:=3;
    end;
    Exit;
  end;
  case Option of
    goWorldShadows, goRtxReflections, goSoftening, goWorldCache: Result := 0;
    { CGE's EGL backend currently does not request multisample surfaces.
      Do not offer a setting that cannot affect the active Android renderer. }
    goAntialiasing: if Value >= 0 then
      Result := {$ifdef OpenGLES}0{$else}Min(Value, 4){$endif};
    goShadowSize: Result := Min(Value, 1024);
    goShadowFilter: Result := Min(Value, 4);
    goShadowDistance: Result := Min(Value, 60);
    goTrees: Result := Min(Value, 1);
    goTextures, goRiderComplexity, goWorldComplexity,
    goVegetationComplexity, goHair: Result := Min(Value, 1);
  end;
end;

function ResolvedGraphicsValue(const Values:TGraphicsValues; Option:TGraphicsOption):Integer;
begin
  Result:=Values[Option];
  if Option=goShadowFilter then
    Result:=ShadowFilterForBackend(Result,EffectiveGraphicsValue(goWorldShadows,Values[goWorldShadows]));
  Result:=EffectiveGraphicsValue(Option,Result);
end;

function ResolvedGraphicsProfile(const Values:TGraphicsValues):TGraphicsValues;
var O:TGraphicsOption;
begin
  for O:=Low(O) to High(O) do Result[O]:=ResolvedGraphicsValue(Values,O);
end;

function GraphicsShadowPlan(const Values:TGraphicsValues; Enabled,World:Boolean):TShadowPlan;
begin
  Result:=ShadowPlan(Enabled,World,Values[goRtxReflections]<>0,Values[goWorldShadows],
    Values[goShadowSize],Values[goShadowFilter],Values[goShadowDistance]);
end;

function GraphicsChanges(const Before,After:TGraphicsValues):TGraphicsOptions;
var O:TGraphicsOption;
begin
  Result:=[];
  for O:=Low(O) to High(O) do
    if Before[O]<>After[O] then Include(Result,O);
end;

function GraphicsChoiceCount(Option: TGraphicsOption): Integer;
begin
  case Option of
    goFrameLimit: Result := 7;
    goShadowSize: Result := 5;
    goAntialiasing: Result := 8;
    goTextures,goHair,goRiderComplexity,goWorldComplexity,goVegetationComplexity: Result := 4;
    goShadowFilter, goShadowDistance, goVegetationCache,goSoftening: Result := 3;
    goNeuralRiders: if GraphicsOptionAvailable(Option) then Result := 3 else Result := 1;
    goWorldShadows:Result:=4;
    goTrees: Result := 5;
    goGrass, goVegetationAdaptive,goRtxReflections,goWorldCache,goUpscaleSmoothing: Result := 2;
    goRenderer: if FullRendererSupported then Result := 2 else Result := 1;
  end;
end;

function GraphicsChoiceValue(Option: TGraphicsOption; Index: Integer): Integer;
const
  Caps: array[0..6] of Integer = (-1, 30, 60, 90, 120, 144, 0);
  AA: array[0..7] of Integer = (0, 2, 4, 8, -75, -50, -33, -25);
  Sizes: array[0..4] of Integer = (0, 512, 1024, 2048, 4096);
  Filters: array[0..2] of Integer = (1, 4, 16);
  Distances: array[0..2] of Integer = (60, 100, 160);
begin
  if (Index < 0) or (Index >= GraphicsChoiceCount(Option)) then
    Exit(GraphicsDefaults[Option]);
  case Option of
    goFrameLimit: Result := Caps[Index];
    goAntialiasing: Result := AA[Index];
    goShadowSize: Result := Sizes[Index];
    goShadowFilter: Result := Filters[Index];
    goShadowDistance: Result := Distances[Index];
    goRenderer: if FullRendererSupported then Result := Index else Result := 1;
    goNeuralRiders,goTrees, goGrass, goTextures, goVegetationCache, goVegetationAdaptive,goHair,goSoftening,goWorldShadows,goRtxReflections,goRiderComplexity,goWorldComplexity,goVegetationComplexity,goWorldCache,goUpscaleSmoothing: Result := Index;
  end;
end;

function GraphicsChoiceCaption(Option: TGraphicsOption; Index: Integer): String;
const Textures: array[0..3] of String = ('Low', 'Medium', 'High', 'Ultra');
var V: Integer;
begin
  V := GraphicsChoiceValue(Option, Index);
  case Option of
    goNeuralRiders: case V of 0:Result:='Off';1:Result:='Reduced (18k)';else Result:='Dense (73k)';end;
    goRenderer: if V = 0 then Result := 'Full' else Result := 'Universal';
    goFrameLimit:
      if V < 0 then Result := 'VSync'
      else if V = 0 then Result := 'Unlimited' else Result := IntToStr(V);
    goAntialiasing:
      if V < 0 then Result := 'Render ' + IntToStr(-V) + '%'
      else if V = 0 then Result := 'Off' else Result := 'MSAA ' + IntToStr(V) + 'x';
    goShadowSize:
      if V = 0 then Result := 'Off' else Result := IntToStr(V);
    goShadowFilter:
      case V of 1: Result := 'Hard'; 4: Result := 'Soft'; else Result := 'Softer'; end;
    goShadowDistance: Result := IntToStr(V) + ' m';
    goTrees:
      if V = 0 then Result := 'Simplified' else Result := Textures[V-1];
    goVegetationCache:
      case V of 0:Result:='Gentle';1:Result:='Balanced';else Result:='Fast';end;
    goGrass, goVegetationAdaptive,goRtxReflections,goWorldCache,goUpscaleSmoothing:
      if V = 0 then Result := 'Off' else Result := 'On';
    goTextures,goHair: Result := Textures[V];
    goRiderComplexity,goWorldComplexity,goVegetationComplexity:
      case V of 0:Result:='Minimal';1:Result:='Light';2:Result:='Balanced';else Result:='Full';end;
    goSoftening:
      case V of 0:Result:='Off';1:Result:='Subtle';else Result:='Stronger';end;
    goWorldShadows:
      case V of 0:Result:='Raster';1:Result:='Cached trees';2:Result:='RTX (experimental)';else Result:='RTX screen (experimental)';end;
  end;
end;

function ValidGraphicsValue(Option: TGraphicsOption; Value: Integer): Boolean;
var I: Integer;
begin
  for I := 0 to GraphicsChoiceCount(Option)-1 do
    if GraphicsChoiceValue(Option, I) = Value then Exit(True);
  Result := False;
end;

end.

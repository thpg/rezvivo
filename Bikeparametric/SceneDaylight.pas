unit SceneDaylight;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes, X3DFields;
const
  { Channel in the opaque screen target, not material opacity.
    Zero light maps to 255. Reserve 235..254 for wet film, glass/paint,
    pavement, water and actors. Compress only the faint half of the light
    range. The inverse in the screen effect also accepts plain 255. }
  SCREEN_EMISSION_GLSL =
    '#ifndef RZ_SCREEN_EMISSION_GLSL'#10+
    '#define RZ_SCREEN_EMISSION_GLSL'#10+
    'float rzPackLight(float lamp){'#10+
    '    float a=1.-clamp(lamp,0.,1.);'#10+
    '    if(a<=.5)return a;'#10+
    '    return lamp<=.00001 ? 1. : floor(a*213.+21.5)/255.;'#10+
    '}'#10+
    'float rzReadShade(float a){return min(1.,a+max(a-.5,0.)*(42./213.));}'#10+
    '#endif'#10;
  RideHours:array[0..7] of Single=(12,16.5,18,19.5,23,4.75,6,8);
type
  TRideBeam=record
    Origin,Direction:TVector3;
    Power:Single;
  end;
  TRideBeams=array[0..3] of TRideBeam; { player, then three traffic sources }
  TBotHeadlights=array[0..7] of TRideBeam;
function VehicleHeadlightPower:Single;
function BicycleHeadlight(const Position,Direction,Up:TVector3):TRideBeam;
function DaylightHour:Single;
function DaylightTransitionActive:Boolean;
function SunShadowWeight:Single;
{ Warm sunlight, blue hour / night, lamp output, departure from midday. }
function DaylightPalette:TVector4;
function SolarDirection(const NoonToward:TVector3):TVector3;
function KeyLightDirection(const NoonToward:TVector3):TVector3;
procedure SetDaylightHour(Hour:Single; Transitioning:Boolean=False);
{ Match the displayed vegetation phase. Day phase selection and headlight
  timing remain independent of the seasonal solar elevation. }
procedure SetDaylightSeason(Phase:Single; Transitioning:Boolean=False);
procedure BindDaylight(Effect:TEffectNode);
procedure BindWinterKit(Effect:TEffectNode);
{ A scene setting, independent of the buffered pose and the rider's wardrobe. }
procedure BindAnimeMaterial(Effect:TEffectNode;const UniformName:String);
procedure BindAnimePortrait(Effect:TEffectNode);
procedure SetAnimePortraits(Enabled:Boolean);
function AnimePortraitsActive:Boolean;
procedure BindSolarDirection(Owner:TX3DNode;Field:TSFVec3f);
procedure BindOutdoorLight(Light:TDirectionalLightNode;Key:Boolean);
procedure BindLampEmission(Shape:TShapeNode;const Tint:TVector3);
implementation
uses Classes,Math,CastleEffectSharing,CastleRenderOptions,CastleScene;
type
  TBinding=class
    Owner:TX3DNode;
    Palette:TSFVec4f;
    Thermal,Portrait:TSFFloat;
    Direction:TSFVec3f;
    Light:TDirectionalLightNode;
    OriginalDirection,OriginalColor,EmissionTint:TVector3;
    OriginalIntensity:Single;
    Emission:TSFColor;
    IsKey:Boolean;
    procedure Update;
    procedure Gone(const Node:TX3DNode);
  end;
var Bindings:TList;Guard:TRTLCriticalSection;
    Interpolating,SeasonTransition:Boolean;
    SunHeightScale:Single=1;
    WinterKit:Single=0;
    PaintedFaces:Boolean=False;
    HourNow:Single=12;CarLightNow:Single=0; PaletteNow:TVector4;

function Ramp(A,B,X:Single):Single;
begin Result:=EnsureRange((X-A)/(B-A),0,1);Result:=Result*Result*(3-2*Result) end;
function DaylightTransitionActive:Boolean;begin Result:=Interpolating or SeasonTransition end;
function DaylightHour:Single;begin Result:=HourNow end;
function SunShadowWeight:Single;
begin
  { The sun crosses the horizon at 06:00 and 18:00. The sky's night key
    gives colour to the ambient fill, but has no hard solar silhouette. }
  Result:=1-Ramp(5.45,6.0,Abs(HourNow-12));
end;
function DaylightPalette:TVector4;begin Result:=PaletteNow end;

function VehicleHeadlightPower:Single;
begin Result:=CarLightNow end;

function BicycleHeadlight(const Position,Direction,Up:TVector3):TRideBeam;
begin
  Result.Origin:=Position+Direction*0.49+Up*0.95;
  Result.Direction:=Direction;Result.Power:=0.79*PaletteNow.Z;
end;

function SolarDirection(const NoonToward:TVector3):TVector3;
var Base,East:TVector3;Angle,S,C:Single;
begin
  Base:=NoonToward;
  if Base.LengthSqr<0.01 then Base:=Vector3(0.40,0.72,-0.55);
  Base:=Base.Normalize;East:=Vector3(-Base.Z,0,Base.X);
  if East.LengthSqr<0.001 then East:=Vector3(1,0,0) else East:=East.Normalize;
  Angle:=(HourNow-12)*Pi/12;SinCos(Angle,S,C);
  { Keep the authored noon azimuth and the eight existing clock stops.
    Lower the daytime arc in winter while keeping its horizon endpoints.
    Use the original night arc for the independent moon key. }
  if (C>0) and (SunHeightScale<1) then begin
    Base.Y:=Base.Y*SunHeightScale;
    Base:=Base.Normalize;
  end;
  Result:=(Base*C+East*S).Normalize;
end;

function KeyLightDirection(const NoonToward:TVector3):TVector3;
var Sun,Moon:TVector3;Weight:Single;
begin
  Sun:=SolarDirection(NoonToward);
  Moon:=Vector3(-Sun.X*0.78+0.28,0.38+0.35*Abs(Sun.Y),-Sun.Z*0.78+0.16).Normalize;
  Weight:=Ramp(0.0,0.22,-Sun.Y);
  Result:=(Vector3(Sun.X,Max(0.055,Sun.Y),Sun.Z)*(1-Weight)+Moon*Weight).Normalize;
end;

procedure TBinding.Update;
var KeyTint:TVector3;D:Single;
begin
  if Palette<>nil then Palette.Send(PaletteNow);
  if Thermal<>nil then Thermal.Send(WinterKit);
  if Direction<>nil then Direction.Send(KeyLightDirection(OriginalDirection));
  if Emission<>nil then Emission.Send(OriginalColor*(1-PaletteNow.Z)+EmissionTint*PaletteNow.Z);
  if Light=nil then Exit;
  D:=PaletteNow.Y;
  if IsKey then begin
    Light.Direction:=-KeyLightDirection(-OriginalDirection);
    KeyTint:=OriginalColor*(1-PaletteNow.X)+Vector3(1,0.52,0.24)*PaletteNow.X;
    Light.Color:=KeyTint*(1-D)+Vector3(0.47,0.62,0.95)*D;
    Light.Intensity:=OriginalIntensity*(1-0.88*D);
  end else begin
    Light.Color:=OriginalColor*(1-D)+Vector3(0.43,0.55,0.83)*D;
    Light.Intensity:=OriginalIntensity*(1-0.80*D);
  end;
end;

procedure TBinding.Gone(const Node:TX3DNode);
begin
  EnterCriticalSection(Guard);
  try Bindings.Remove(Self) finally LeaveCriticalSection(Guard) end;
  Free;
end;
procedure RegisterBinding(B:TBinding;Owner:TX3DNode);
begin
  B.Owner:=Owner;Owner.AddDestructionNotification(@B.Gone);
  Bindings.Add(B); B.Update;
end;
procedure BindDaylight(Effect:TEffectNode);
var B:TBinding;
begin
  EnterCriticalSection(Guard);
  try
    B:=TBinding.Create;B.Palette:=TSFVec4f.Create(Effect,True,'rz_daylight',PaletteNow);
    Effect.AddCustomField(B.Palette);RegisterBinding(B,Effect);
  finally LeaveCriticalSection(Guard) end;
end;
procedure BindAnimePortrait(Effect:TEffectNode);
begin BindAnimeMaterial(Effect,'rsAnimeFace') end;

procedure BindAnimeMaterial(Effect:TEffectNode;const UniformName:String);
var B:TBinding;
begin
  EnterCriticalSection(Guard);
  try
    B:=TBinding.Create;
    B.Portrait:=TSFFloat.Create(Effect,True,UniformName,Ord(PaintedFaces));
    B.Portrait.InternalRenderPassUniform:=True;
    Effect.AddCustomField(B.Portrait);
    RegisterBinding(B,Effect);
  finally LeaveCriticalSection(Guard) end;
end;

function AnimePortraitsActive:Boolean;
begin Result:=PaintedFaces end;

procedure SetAnimePortraits(Enabled:Boolean);
var I:Integer;B:TBinding;Scene:TCastleScene;
begin
  { Render thread only. No iteration over actors on unchanged frames.
    The same lock publishes the current value to newly prepared actors. }
  if Enabled=PaintedFaces then Exit;
  EnterCriticalSection(Guard);
  try
    PaintedFaces:=Enabled;
    for I:=0 to Bindings.Count-1 do begin
      B:=TBinding(Bindings[I]);
      if B.Portrait=nil then Continue;
      B.Portrait.Send(Ord(Enabled));
      { A paused actor may have its deformed vertices cached even though
        its material values are pass-local. Refresh only on style changes. }
      if B.Owner.Scene is TCastleScene then begin
        Scene:=TCastleScene(B.Owner.Scene);
        if Scene.RenderOptions.CachedAnimationRevision<>0 then
          Inc(Scene.RenderOptions.CachedAnimationRevision);
      end;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure BindWinterKit(Effect:TEffectNode);
var B:TBinding;
begin
  EnterCriticalSection(Guard);
  try
    B:=TBinding.Create;
    B.Thermal:=TSFFloat.Create(Effect,True,'rsWinterKit',WinterKit);
    { Weather belongs to the scene pass. A paused or distant rider may
      reuse a pose packet for minutes while the season continues to change. }
    B.Thermal.InternalRenderPassUniform:=True;
    Effect.AddCustomField(B.Thermal);
    RegisterBinding(B,Effect)
  finally LeaveCriticalSection(Guard) end
end;
procedure BindSolarDirection(Owner:TX3DNode;Field:TSFVec3f);
var B:TBinding;
begin
  EnterCriticalSection(Guard);
  try B:=TBinding.Create;B.Direction:=Field;B.OriginalDirection:=Field.Value;
    RegisterBinding(B,Owner);
  finally LeaveCriticalSection(Guard) end;
end;
procedure BindLampEmission(Shape:TShapeNode;const Tint:TVector3);
var B:TBinding;Mat:TX3DNode;Effect:TEffectNode;Part:TEffectPartNode;
begin
  if (Shape=nil) or not (Shape.Appearance is TAppearanceNode) then Exit;
  Mat:=TAppearanceNode(Shape.Appearance).Material;
  if (Mat=nil) or not (Mat.Field('emissiveColor') is TSFColor) then Exit;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  TAppearanceNode(Shape.Appearance).FdEffects.Add(Effect);
  BindDaylight(Effect);
  Part:=TEffectPartNode.Create;Part.ShaderType:=stFragment;
  Part.Contents:=SCREEN_EMISSION_GLSL+'uniform vec4 rz_daylight; uniform bool castle_ScreenEmission;'+#10+
    'void PLUG_fragment_end(inout vec4 c){if(castle_ScreenEmission)c.a=rzPackLight(rz_daylight.z);}';
  Effect.SetParts([Part]);ShareEffectProgram(Effect);
  EnterCriticalSection(Guard);
  try B:=TBinding.Create;B.Emission:=TSFColor(Mat.Field('emissiveColor'));
    B.OriginalColor:=B.Emission.Value;B.EmissionTint:=Tint;RegisterBinding(B,Mat);
  finally LeaveCriticalSection(Guard) end;
end;
procedure BindOutdoorLight(Light:TDirectionalLightNode;Key:Boolean);
var B:TBinding;
begin
  EnterCriticalSection(Guard);
  try B:=TBinding.Create;B.Light:=Light;B.IsKey:=Key;B.OriginalDirection:=Light.Direction;
    B.OriginalIntensity:=Light.Intensity;B.OriginalColor:=Light.Color;RegisterBinding(B,Light);
  finally LeaveCriticalSection(Guard) end;
end;
procedure SetDaylightSeason(Phase:Single; Transitioning:Boolean);
var I:Integer; B:TBinding; Height:Single;
begin
  { Summer = .25, winter = .75. Cosine has zero slope at both solstices.
    A typical 46 degree summer sun reaches about 25 degrees in winter. }
  Height:=1-0.275*(1-Cos((Phase-0.25)*(2*Pi)));
  EnterCriticalSection(Guard);
  try
    SeasonTransition:=Transitioning;
    if Abs(Height-SunHeightScale)<0.000001 then Exit;
    SunHeightScale:=Height;
    { Same seasonal phase on every rider, including actors created midway
      through a transition. Keep the chosen jersey and bibs all year. }
    WinterKit:=1-Ramp(0.55,0.68,Height);
    for I:=0 to Bindings.Count-1 do begin
      B:=TBinding(Bindings[I]);
      if Assigned(B.Direction) or Assigned(B.Thermal) or (Assigned(B.Light) and B.IsKey) then B.Update;
    end;
  finally LeaveCriticalSection(Guard) end;
end;

procedure SetDaylightHour(Hour:Single; Transitioning:Boolean);
var I:Integer;Distance,Warm,Night,Lamps:Single;
begin
  Hour:=Hour-Floor(Hour/24)*24;
  EnterCriticalSection(Guard);
  try
    Interpolating:=Transitioning;
    if Abs(HourNow-Hour)<0.0001 then Exit;
    HourNow:=Hour;Distance:=Abs(Hour-12);
    Warm:=Ramp(2.6,5.7,Distance)*(1-Ramp(5.95,7.65,Distance));
    CarLightNow:=Ramp(4.25,7.25,Distance);
    Night:=Ramp(5.3,8.55,Distance); Lamps:=Ramp(5.45,7.30,Distance);
    PaletteNow:=Vector4(Warm,Night,Lamps,Ramp(1,5,Distance));
    for I:=0 to Bindings.Count-1 do TBinding(Bindings[I]).Update;
  finally LeaveCriticalSection(Guard) end;
end;
procedure ReleaseDaylight;
var B:TBinding;
begin
  while Bindings.Count>0 do begin
    B:=TBinding(Bindings[Bindings.Count-1]);Bindings.Delete(Bindings.Count-1);
    B.Owner.RemoveDestructionNotification(@B.Gone);B.Free;
  end;
  Bindings.Free;DoneCriticalSection(Guard);
end;
initialization InitCriticalSection(Guard);Bindings:=TList.Create;PaletteNow:=Vector4(0,0,0,0);
finalization ReleaseDaylight;
end.

{ Motion and colour for the optional Trip ride effect.
  The simulation owns time and wheel contacts. Rendering only publishes a
  camera-relative snapshot. No scene nodes, ray casts or readbacks per bike. }
unit GameTrip;

{$I castleconf.inc}
{$modeswitch advancedrecords}

interface

uses CastleVectors, X3DFields, X3DNodes;

const
  TripTrailPoints = 13;
  TripPaletteCount = 6;
  TripFadeSeconds = 1.25;

type
  TTripInput = record
    Watts, Ftp, Cadence, SpeedMps: Single;
    Grounded: Boolean;
    RiderIndex: Integer;
    Contact, Forward: TVector3;
  end;

  TTripPath = array[0..TripTrailPoints-1] of TVector4;

  TTripMotion = record
  private
    FDrift, FBeat, FOrbit, FPalette: Double;
    FStartDirection: TVector3;
    FHaveDirection: Boolean;
    FHistory: array[1..TripTrailPoints-1] of TVector3;
    FCount, FRiderIndex: Integer;
    FEnd: TVector3;
    FFade, FEffort, FSpin, FSpeed: Single;
    procedure Follow(const Position: TVector3);
  public
    procedure Advance(const Input: TTripInput; const RideDt, UiDt: Single; Selected: Boolean);
    function PackTrail(out Points: TTripPath): Integer;
    function Palette(Night: Single): TMatrix4;
    function Sky(const CameraPosition: TVector3): TMatrix4;
    function GardenMotion(Night: Single): TVector4;
    procedure Restore(const State: TTripMotion);
    function Strength: Single;
    property Effort: Single read FEffort;
    property PaletteIndex: Double read FPalette;
    property TrailLength: Integer read FCount;
    property Contact: TVector3 read FEnd;
  end;

  TTripEffect = class
  private
    FView, FProjection, FPalette, FSky: TSFMatrix4f;
    FTrail: TMFVec4f;
    FLastTrail: TTripPath;
    FTrailBounds: TVector2;
  public
    Motion: TTripMotion;
    constructor Create(Shader: TComposedShaderNode);
    procedure Publish(const View, InverseProjection: TMatrix4;
      const CameraPosition: TVector3; Night: Single);
  end;

function TripFragment: String;
function TripTrailBounds(const Points: TTripPath; N: Integer): TVector2;

implementation

uses Math, SysUtils, CastleColors;

const
  { Shadow, foliage, cool light, warm light. Display-referred RGB as in
    the LDR ride framebuffer. Interpolate the four stops independently. }
  Looks: array[0..TripPaletteCount-1, 0..3] of LongWord = (
    ($301360, $F048A0, $47F9EE, $FFAF65),  // orchid
    ($152966, $16CFB3, $CAFA52, $FF7961),  // lagoon
    ($56113F, $FF652D, $70DAFF, $FFD757),  // solar
    ($181760, $6E75FF, $45FFBA, $FF78B8),  // glacier
    ($3F104F, $EB3B62, $F3EF84, $55F3FF),  // supernova
    ($271260, $9957FF, $43D6FF, $FFB35B)   // amethyst
  );
  StepMeters = 1.25;

function TripFragment: String;
const Body: String = {$I GameTrip.glsl.inc};
begin
  Result := '#define TRIP_POINTS ' + IntToStr(TripTrailPoints) + LineEnding + Body;
end;

function Smooth(const X: Single): Single; inline;
begin
  Result := X * X * (3 - 2*X);
end;

function Bound(const Value, Limit: Single): Single; inline;
begin
  if Value > 0 then Result := Min(Value, Limit) else Result := 0;
end;

{ Keep one moving endpoint and uniformly spaced samples. A teleport, a
  missing contact or a new camera target must never draw across the map. }
procedure TTripMotion.Follow(const Position: TVector3);
var
  Delta: TVector3;
  D: Single;
  Steps: Integer;
begin
  if (FCount = 0) or ((Position - FEnd).LengthSqr > Sqr(7.0)) then
  begin
    FEnd := Position;
    FHistory[1] := Position;
    FCount := 1;
    Exit;
  end;
  FEnd := Position;
  Delta := Position - FHistory[1];
  D := Delta.Length;
  { Cap the walk even for coordinates too large to represent a metre. }
  Steps := 0;
  while (D >= StepMeters) and (Steps < High(FHistory)) do
  begin
    Inc(Steps);
    FCount := Min(High(FHistory), FCount + 1);
    Move(FHistory[1], FHistory[2], (FCount-1)*SizeOf(TVector3));
    FHistory[1] := FHistory[1] + Delta * (StepMeters / D);
    Delta := Position - FHistory[1];
    D := Delta.Length;
  end;
end;

procedure TTripMotion.Advance(const Input: TTripInput; const RideDt, UiDt: Single;
  Selected: Boolean);
var
  Dt, FadeStep, Target, Reference, Spin: Single;
  Along: TVector3;
begin
  { Opening/closing the effect also works on a paused replay. The colours
    and the trail use ride time and therefore freeze with the bike. }
  FadeStep := Bound(UiDt, 0.15) / TripFadeSeconds;
  if Selected then FFade := Min(1.0, FFade + FadeStep)
  else FFade := Max(0.0, FFade - FadeStep);
  if not Selected and (FFade = 0) then
  begin
    FCount := 0;
    Exit;
  end;
  if not FHaveDirection then
  begin
    Along := Input.Forward;
    Along.Y := 0;
    if Along.LengthSqr > 0.01 then
    begin
      FStartDirection := Along.Normalize;
      FHaveDirection := True;
    end;
  end;
  if (FRiderIndex <> Input.RiderIndex) or
     (Input.Grounded and (FCount > 0) and
      (TVector3.DotProduct(Input.Contact - FEnd, Input.Forward) < -0.4)) then
    FCount := 0;
  FRiderIndex := Input.RiderIndex;
  if Input.Grounded then Follow(Input.Contact) else FCount := 0;
  Dt := Bound(RideDt, 0.25);
  if Dt = 0 then Exit;
  Reference := Input.Ftp;
  if not ((Reference >= 30) and (Reference <= 1200)) then Reference := 220;
  Target := Bound(Input.Watts / (Reference * 1.30), 1);
  Spin := Bound(Input.Cadence / 125, 1);
  FEffort := FEffort + (Target - FEffort) * (1 - Exp(-Dt * 0.52));
  FSpin := FSpin + (Spin - FSpin) * (1 - Exp(-Dt * 0.76));
  FSpeed := FSpeed + (Bound(Input.SpeedMps / 12, 1) - FSpeed) * (1 - Exp(-Dt * 1.45));
  { No raw pedal-frequency flicker. Revolutions drive the *speed* of
    travelling light. Even coasting has a slowly changing sky. }
  FBeat := Frac(FBeat + Dt * (0.068 + 0.137*FSpin + 0.047*FEffort));
  FDrift := Frac(FDrift + Dt * (0.0030 + 0.0025*FSpin + 0.0016*FEffort));
  FOrbit := Frac(FOrbit + Dt * (0.00052 + 0.00034*FSpeed));
  FPalette := FPalette + Dt * (0.012 + 0.006*FEffort + 0.003*FSpeed);
  if FPalette >= TripPaletteCount then FPalette := FPalette - TripPaletteCount;
end;

function TTripMotion.GardenMotion(Night: Single): TVector4;
begin
  Result := Vector4(FDrift * (2*Pi), FBeat, FEffort, Bound(Night, 1));
end;

procedure TTripMotion.Restore(const State: TTripMotion);
var
  Visible: Single;
begin
  { Rewind simulated motion without rewinding the rider's UI selection. }
  Visible := FFade;
  Self := State;
  FFade := Visible;
end;

function TTripMotion.Strength: Single;
begin
  Result := Smooth(FFade);
end;

function TTripMotion.PackTrail(out Points: TTripPath): Integer;
var
  I: Integer;
  V, Last: TVector3;
  D: Single;
begin
  FillChar(Points, SizeOf(Points), 0);
  Result := 0;
  if FCount = 0 then Exit;
  D := 0;
  Last := TVector3.Zero;
  for I := 1 to FCount do
  begin
    V := FHistory[I] - FEnd;
    if (V - Last).LengthSqr < 0.0001 then Continue;
    D := D + (V - Last).Length;
    Inc(Result);
    Points[Result] := Vector4(V.X, V.Y, V.Z, D);
    Last := V;
  end;
end;

function Colour(const C: LongWord): TVector3; inline;
begin
  Result := Vector3((C shr 16) and 255, (C shr 8) and 255, C and 255) * (1/255);
end;

function TTripMotion.Palette(Night: Single): TMatrix4;
var
  I, A, B: Integer;
  T: Single;
  RGB: TVector3;
begin
  A := Trunc(FPalette);
  B := (A+1) mod TripPaletteCount;
  T := Smooth(Bound((Frac(FPalette) - 0.30) / 0.70, 1));
  for I := 0 to 3 do
  begin
    { Travel around the colour wheel. Straight RGB fades between opposing
      hues would make the leaves and sky grey halfway through a change. }
    RGB := LerpRgbInHsv(T, Colour(Looks[A,I]), Colour(Looks[B,I]));
    Result.Columns[I] := Vector4(RGB.X, RGB.Y, RGB.Z, 0);
  end;
  Result.Data[0,3] := Strength;
  Result.Data[1,3] := FEffort;
  Result.Data[2,3] := FSpeed;
  Result.Data[3,3] := Bound(Night, 1);
end;

function Wrapped(const X: Single): Single; inline;
begin
  { World-space colour waves use integer multiples of 2 pi / 2048. }
  Result := X - 2048 * Floor(X / 2048);
end;

function TTripMotion.Sky(const CameraPosition: TVector3): TMatrix4;
var
  Dir, Side: TVector3;
  A, H: Double;
begin
  if FHaveDirection then Dir := FStartDirection else Dir := Vector3(0,0,-1);
  Side := Vector3(-Dir.Z, 0, Dir.X);
  A := 0.27 + FOrbit * (2*Pi);
  H := 0.145 + 0.054 * Sin(FDrift * (2*Pi));
  Dir := Dir * Cos(A) + Side * Sin(A);
  { Right, up and forward of the ringed planet. Stable in the world
    even during automatic changes of camera. }
  Result.Columns[0] := Vector4(-Dir.Z, 0, Dir.X, FDrift * (2*Pi));
  Result.Columns[1] := Vector4(-Dir.X*Sin(H), Cos(H), -Dir.Z*Sin(H), FBeat);
  Result.Columns[2] := Vector4(Dir.X*Cos(H), Sin(H), Dir.Z*Cos(H), 0);
  Result.Columns[3] := Vector4(Wrapped(CameraPosition.X), Wrapped(CameraPosition.Y),
    Wrapped(CameraPosition.Z), 0);
end;

constructor TTripEffect.Create(Shader: TComposedShaderNode);
  function Matrix(const Name: String): TSFMatrix4f;
  begin
    Result := TSFMatrix4f.Create(Shader, True, Name, TMatrix4.Identity);
    Shader.AddCustomField(Result);
  end;
begin
  inherited Create;
  {$ifdef OpenGLES}
  { TCastleScreenEffects binds screen_depth on unit 1. Alias that unit
    with a highp sampler in Trip without changing any other effect. }
  Shader.AddCustomField(TSFInt32.Create(Shader, True, 'trip_depth', 1));
  {$endif}
  FView := Matrix('trip_view');
  FProjection := Matrix('trip_inverse');
  FPalette := Matrix('trip_palette');
  FSky := Matrix('trip_sky');
  FTrail := TMFVec4f.Create(Shader, True, 'trip_trail', FLastTrail);
  Shader.AddCustomField(FTrail);
end;

{ X bounds the squared distance to the chord. Y bounds the difference
  between a fractional sample index and its projection onto the chord.
  The latter error varies linearly over each segment: checking the two
  endpoints also covers every interior point. Allow another 1.21 m for
  the footprint sampled by wheelLight, whose search radius is 1.20 m. }
function TripTrailBounds(const Points: TTripPath; N: Integer): TVector2;
const Margin = 1.21;
var
  I: Integer;
  V, Chord: TVector3;
  Len2, F, D2, Error: Single;
begin
  Chord := Points[N].XYZ;
  Len2 := Max(0.0001, Chord.LengthSqr);
  D2 := 0;
  Error := 0;
  for I := 1 to N do
  begin
    V := Points[I].XYZ;
    F := TVector3.DotProduct(V, Chord) / Len2;
    Error := Max(Error, Abs(I - N*F));
    V := V - Chord * Bound(F, 1);
    D2 := Max(D2, V.LengthSqr);
  end;
  Result.X := Sqr(Sqrt(D2) + Margin);
  Result.Y := Min(Single(N), Error + Margin * N / Sqrt(Len2));
end;

procedure TTripEffect.Publish(const View, InverseProjection: TMatrix4;
  const CameraPosition: TVector3; Night: Single);
var
  M: TMatrix4;
  P: TVector3;
  Points: TTripPath;
  N: Integer;
  procedure Upload(Field: TSFMatrix4f; const Value: TMatrix4);
  begin
    if not TMatrix4.PerfectlyEquals(Field.Value, Value) then Field.Send(Value);
  end;
begin
  M := View;
  P := CameraPosition - Motion.Contact;
  N := Motion.PackTrail(Points);
  if Motion.TrailLength = 0 then M.Columns[3] := Vector4(0,0,0,-1)
  else M.Columns[3] := Vector4(P.X, P.Y, P.Z, N);
  Upload(FView, M);
  Upload(FProjection, InverseProjection);
  Upload(FPalette, Motion.Palette(Night));
  if (N > 0) and not CompareMem(@FLastTrail, @Points, SizeOf(Points)) then
  begin
    FLastTrail := Points;
    FTrailBounds := TripTrailBounds(Points, N);
    FTrail.Send(Slice(FLastTrail, N+1));
  end;
  M := Motion.Sky(CameraPosition);
  M.Data[2,3] := FTrailBounds.X;
  M.Data[3,3] := FTrailBounds.Y;
  Upload(FSky, M);
end;

end.

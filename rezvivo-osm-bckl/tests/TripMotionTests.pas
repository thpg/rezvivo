{ Console regression tests for Trip. No window, sensors or ride data. }
program TripMotionTests;

{$mode objfpc}{$H+}

uses
  {$ifdef Unix}cthreads,{$endif}
  Math, SysUtils, CastleVectors, GameTrip;

procedure Check(OK: Boolean; const Msg: String);
begin
  if not OK then
    raise Exception.Create('Trip: ' + Msg);
end;

function Sample: TTripInput;
begin
  Result := Default(TTripInput);
  Result.Grounded := True;
  Result.Contact := Vector3(150,0,500);
  Result.Forward := Vector3(0,0,-1);
  Result.Watts := 250;
  Result.Ftp := 250;
  Result.Cadence := 86;
  Result.SpeedMps := 9;
end;

procedure CheckScreenEffectPrecision;
var
  Source: String;
begin
  { CGE adds the screen library before the effect. A default float precision
    anywhere in the effect suppresses the declaration above that library. }
  Source := TripFragment;
  Check((Pos('precision lowp float;', Source) = 0) and
        (Pos('precision mediump float;', Source) = 0) and
        (Pos('precision highp float;', Source) = 0),
        'GLES screen library requires the CGE precision preamble');
  Check(Pos('highp sampler2D trip_depth', Source) > 0, 'mobile depth precision');
  Check(Pos('mediump vec3 lightSky', Source) > 0, 'mobile light precision');
end;

procedure CheckTime;
var
  Run, Coast, Hard, Spin: TTripMotion;
  V, C: TTripInput;
  I: Integer;
  Intensity, Previous: Single;
  P: TMatrix4;
begin
  Run := Default(TTripMotion);
  Coast := Run;
  Hard := Run;
  Spin := Run;
  V := Sample;
  Check((Run.Strength = 0) and (Run.TrailLength = 0),'not off by default');
  for I := 1 to 25 do
  begin
    Previous := Run.Strength;
    Run.Advance(V, 0, 0.05, True);
    Check((Run.Strength >= Previous) and (Run.Strength <= 1),'fade in');
  end;
  Check((Run.Strength > 0.99999) and (Run.Effort = 0) and
    (Run.PaletteIndex = 0), 'fade in on a paused replay');
  Run.Advance(V, 0.10, 0.10, True);
  Check((Run.Effort > 0) and (Run.Effort < 0.10), 'unsmoothed power onset');
  for I := 1 to 30 do
  begin
    Run.Advance(V, 0.10, 0.10, True);
    C := V; C.Watts := 0; C.Cadence := 0; C.SpeedMps := 0;
    Coast.Advance(C, 0.10, 0.10, True);
    C.Cadence := 120;
    Spin.Advance(C, 0.10, 0.10, True);
    C := V; C.Watts := 1700;
    Hard.Advance(C, 0.10, 0.10, True);
  end;
  Check((Run.Effort > 0.6) and (Run.Effort < 0.78) and
    (Hard.Effort > Run.Effort) and (Hard.Effort <= 1), 'effort scaling');
  Check(Hard.PaletteIndex > Coast.PaletteIndex,'coasting should drift slower');
  Check(Spin.Sky(V.Contact).Data[1,3] > Coast.Sky(V.Contact).Data[1,3],
    'cadence should advance the waves');
  Check(Run.Palette(0).Data[2,3] > Coast.Palette(0).Data[2,3], 'speed input');
  P := Run.Palette(0.7);
  Run.Advance(C, 0, 0.14, True);
  Check(TMatrix4.PerfectlyEquals(P, Run.Palette(0.7)), 'colour moved on pause');
  Intensity := Run.Effort;
  for I := 1 to 30 do Run.Advance(V, 0, 0.05, False);
  Check((Run.Strength = 0) and (Run.TrailLength = 0) and
    (Run.Effort = Intensity), 'fade out on pause');
  V.Ftp := 0; V.Watts := 220;
  for I := 1 to 100 do Coast.Advance(V, 0.15, 0.1, True);
  Check(Abs(Coast.Effort - 1/1.30)<0.001, 'missing FTP fallback');
  V.Watts := -1; V.SpeedMps := -5; V.Cadence := -16;
  for I := 1 to 100 do Coast.Advance(V, 0.15, 0.1, True);
  Check((Coast.Effort >= 0) and (Coast.Effort < 0.001), 'invalid sensor values');
end;

procedure CheckPath;
var
  M: TTripMotion;
  V: TTripInput;
  P: TTripPath;
  N,I: Integer;
begin
  M := Default(TTripMotion);
  V := Sample;
  M.Advance(V,0,0.12,True);
  Check(M.PackTrail(P)=0, 'trail invented at standstill');
  for I := 1 to 200 do
  begin
    V.Contact.Z := V.Contact.Z - 0.25;
    V.Contact.Y := 0.07*Sin(I*0.077);
    V.Contact.X := 150+3*Sin(I*0.037);
    M.Advance(V,0.025,0.025,True);
  end;
  N := M.PackTrail(P);
  Check((N>=TripTrailPoints-2) and (N<TripTrailPoints), 'trail size');
  Check((P[N].W > 13) and (P[N].W < 15.01) and (Abs(P[N].X)>1),
    'trail lost bend or length');
  for I := 1 to N do
  begin
    Check((P[I].W > P[I-1].W) and (P[I].W-P[I-1].W <= 1.251),'sample spacing');
    Check(Abs((P[I].XYZ-P[I-1].XYZ).Length-(P[I].W-P[I-1].W))<0.0001,
      'wrong 3D segment length');
  end;
  V.Contact.X := V.Contact.X + 100;
  M.Advance(V,0.1,0.1,True);
  Check(M.PackTrail(P)=0,'streak after teleport');
  V.Contact.Z := V.Contact.Z - 5.5;
  M.Advance(V,0.1,0.1,True);
  Check(M.PackTrail(P)=5,'resampling a large step');
  V.RiderIndex := 1;
  M.Advance(V,0.1,0.1,True);
  Check(M.PackTrail(P)=0,'streak between riders');
  V.Contact.Z := V.Contact.Z - 2;
  M.Advance(V,0.1,0.1,True);
  V.Contact.Z := V.Contact.Z + 1;
  M.Advance(V,0.1,0.1,True);
  Check(M.PackTrail(P)=0,'streak after reverse seek');
  V.Grounded := False;
  M.Advance(V,0.1,0.1,True);
  Check((M.TrailLength=0) and (M.PackTrail(P)=0),'no wheel contact');
end;

{ Reproduce wheelLight's candidate range. Include a short first segment,
  tight switchbacks, changing elevations and a trail ending at its origin. }
procedure CheckTrailBounds;
var
  P:TTripPath;
  Bounds:TVector2;
  Delta,Chord,Q,Offset:TVector3;
  D,A,Len2,F,Center:Single;
  I,J,K,N,First,Last:Integer;
begin
  for K:=0 to 180 do
  begin
    N:=1+K mod High(P);
    P[0]:=TVector4.Zero;
    D:=0;
    for I:=1 to N do
    begin
      A:=I*K*0.008;
      Delta:=Vector3(Sin(A),0.17*Cos(A*1.1),Cos(A)).Normalize;
      if I=1 then Delta:=Delta*(0.012+0.12*(K mod 11)) else Delta:=Delta*1.25;
      D:=D+Delta.Length;
      Q:=P[I-1].XYZ+Delta;
      if (I=N) and (K mod 9=0) then Q:=TVector3.Zero;
      P[I]:=Vector4(Q.X,Q.Y,Q.Z,D);
    end;
    Bounds:=TripTrailBounds(P,N);
    Chord:=P[N].XYZ;
    Len2:=Max(0.0001,Chord.LengthSqr);
    for I:=1 to N do for J:=0 to 40 do
    begin
      Q:=P[I-1].XYZ+(P[I].XYZ-P[I-1].XYZ)*(J/40);
      A:=J*1.522;
      Offset:=Vector3(Cos(A),Sin(J*K*0.07),Sin(A)).Normalize*1.2;
      Q:=Q+Offset;
      F:=EnsureRange(TVector3.DotProduct(Q,Chord)/Len2,0.0,1.0);
      Check((Q-Chord*F).LengthSqr<=Bounds.X,'ribbon escaped capsule');
      Center:=F*N;
      First:=Max(1,Ceil(Center-Bounds.Y));
      Last:=Min(N,1+Floor(Center+Bounds.Y));
      Check((First<=I) and (I<=Last),'missing ribbon at a bend');
    end;
  end;
end;

procedure CheckLongRide;
var
  A,B: TTripMotion;
  V: TTripInput;
  I,J,K,Loops: Integer;
  Prev,Current,S: TMatrix4;
  X: Double;
begin
  A := Default(TTripMotion); B := A;
  V := Sample;
  for I := 1 to 1800 do A.Advance(V,1/30,1/30,True);
  for I := 1 to 7200 do B.Advance(V,1/120,1/120,True);
  Check(Abs(A.PaletteIndex-B.PaletteIndex)<0.0002,'palette depends on FPS');
  Check(Abs(A.Effort-B.Effort)<0.0001,'smoothing depends on FPS');
  S := A.Sky(Vector3(-0.25,2049,2048));
  Check((S.Data[3,0]=2047.75) and (S.Data[3,1]=1) and
    (S.Data[3,2]=0),'position wrap');
  Prev := A.Palette(0.2); Loops := 0;
  for I := 1 to 72000 do
  begin
    X := A.PaletteIndex;
    A.Advance(V,0.1,0.1,True);
    if A.PaletteIndex<X then Inc(Loops);
    Check((A.PaletteIndex>=0) and (A.PaletteIndex<TripPaletteCount),'palette phase');
    Current := A.Palette(0.2);
    for J := 0 to 3 do for K := 0 to 2 do
    begin
      Check((Current.Data[J,K]>=-0.001) and (Current.Data[J,K]<=1.001),'invalid RGB');
      Check(Abs(Current.Data[J,K]-Prev.Data[J,K])<0.023, 'colour discontinuity');
    end;
    Prev := Current;
    if (I mod 60)=0 then
    begin
      S := A.Sky(V.Contact);
      for J := 0 to 2 do Check(Abs(S.Columns[J].XYZ.LengthSqr-1)<0.0001,'sky axis');
      Check(Abs(TVector3.DotProduct(S.Columns[1].XYZ,S.Columns[2].XYZ))<0.0001,'sky rotation');
      Check((S.Data[0,3]>=0) and (S.Data[0,3]<=2*Pi) and (S.Data[1,3]>=0)
        and (S.Data[1,3]<=1),'wrapped animation time');
    end;
  end;
  Check(Loops>18,'long ride did not cycle');
  WriteLn('TRIP_MOTION_OK 2 h, ',Loops,' complete palette cycles, 30 and 120 fps');
end;

begin
  CheckScreenEffectPrecision;
  CheckTime;
  CheckPath;
  CheckTrailBounds;
  CheckLongRide;
end.

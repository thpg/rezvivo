unit GameWorkoutGateMesh;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses CastleVectors;

type
  TGateVectorArray=array of TVector3;
  TGateMesh=record
  private
    FPoints,FBase:TGateVectorArray;
    FSide,FTint:array of Single;
  public
    Indices:array of LongInt;
    procedure Build;
    function Points(const Width:Single):TGateVectorArray;
    function Colors(const Zone:TVector3):TGateVectorArray;
  end;

implementation
uses Math;

{ Coordinates are metres on a five-metre road. Move the two shoulders out
  to span wider roads. Only the connecting beam stretches. Leg cross section,
  chamfers, face plate and type never scale with the lane count. }
function TGateMesh.Points(const Width:Single):TGateVectorArray;
var I:Integer;Shift:Single;
begin
  Result:=Copy(FPoints);
  Shift:=Max(0.0,Width*0.5-2.5);
  for I:=0 to High(Result) do Result[I].X:=FPoints[I].X+FSide[I]*Shift;
end;

function TGateMesh.Colors(const Zone:TVector3):TGateVectorArray;
var I:Integer;
begin
  Result:=Copy(FBase);
  for I:=0 to High(Result) do
    if FTint[I]>0 then Result[I]:=FBase[I]+Zone*FTint[I];
end;

procedure TGateMesh.Build;
const Steps=10;
type
  TSection=record Outside,Inside:TVector3;Side:Integer;end;
  TPaint=record Color:TVector3;Tint:Single;end;
var Sections:array[0..2*Steps+3] of TSection;
    Used,I,J,S,Row,Col:Integer;Angle,X,Y:Single;
    White,Navy,Ink,Trim,Blue,Accent,Light:TPaint;
  function Paint(const Rgb:LongWord;const Tint:Single=0):TPaint;
  begin
    Result.Color:=Vector3((Rgb shr 16)/255,((Rgb shr 8) and $FF)/255,(Rgb and $FF)/255);
    Result.Tint:=Tint;
  end;
  procedure Quad(const A,B,C,D:TVector3;const C0,C1:TPaint;const Side0,Side1:Integer);
  var N,K:Integer;
  begin
    N:=Used*4;K:=Used*6;Inc(Used);
    if Length(FPoints)<N+4 then begin
      SetLength(FPoints,Max(256,N*2));SetLength(FBase,Length(FPoints));
      SetLength(FSide,Length(FPoints));SetLength(FTint,Length(FPoints));
      SetLength(Indices,(Length(FPoints) div 4)*6);
    end;
    FPoints[N]:=A;FPoints[N+1]:=B;FPoints[N+2]:=C;FPoints[N+3]:=D;
    FSide[N]:=Side0;FSide[N+1]:=Side1;FSide[N+2]:=Side1;FSide[N+3]:=Side0;
    FBase[N]:=C0.Color;FBase[N+1]:=C0.Color;FBase[N+2]:=C1.Color;FBase[N+3]:=C1.Color;
    FTint[N]:=C0.Tint;FTint[N+1]:=C0.Tint;FTint[N+2]:=C1.Tint;FTint[N+3]:=C1.Tint;
    Indices[K]:=N;Indices[K+1]:=N+1;Indices[K+2]:=N+2;
    Indices[K+3]:=N;Indices[K+4]:=N+2;Indices[K+5]:=N+3;
  end;
  function Rail(N:Integer;const T,Z:Single):TVector3;
  begin
    Result:=Sections[N].Outside*(1-T)+Sections[N].Inside*T;Result.Z:=Z;
  end;
  procedure Band(const T0,Z0,T1,Z1:Single;const C0,C1:TPaint);
  var N:Integer;
  begin
    for N:=0 to High(Sections)-1 do
      Quad(Rail(N,T0,Z0),Rail(N+1,T0,Z0),Rail(N+1,T1,Z1),Rail(N,T1,Z1),
        C0,C1,Sections[N].Side,Sections[N+1].Side);
  end;
  { Screen-space artwork on the fixed-width centre and on each upright. }
  procedure Stripe(const L,R,B,T,Z,Skew:Single;const C0,C1:TPaint;Side:Integer=0);
  begin
    Quad(Vector3(L,B,Z),Vector3(R,B,Z),Vector3(R+Skew,T,Z),Vector3(L+Skew,T,Z),
      C0,C1,Side,Side);
  end;
  procedure Plate(const W,B,T,Clip,Z:Single;const C0,C1:TPaint);
  begin
    Quad(Vector3(Clip-W,B,Z),Vector3(W-Clip,B,Z),Vector3(W,B+Clip,Z),Vector3(-W,B+Clip,Z),C0,C0,0,0);
    Stripe(-W,W,B+Clip,T-Clip,Z,0,C0,C1);
    Quad(Vector3(-W,T-Clip,Z),Vector3(W,T-Clip,Z),Vector3(W-Clip,T,Z),Vector3(Clip-W,T,Z),C1,C1,0,0);
  end;
begin
  Used:=0;
  White:=Paint($F4FBFF);Navy:=Paint($0D1D35);Ink:=Paint($061022);
  Trim:=Paint($506D92);Blue:=Paint($223D60);
  Accent:=Paint($000000,1);Light:=Paint($3D3D3D,0.76);
  for S:=-1 to 1 do if S<>0 then begin
    if S<0 then J:=0 else J:=High(Sections);
    Sections[J].Outside:=Vector3(S*2.79,-0.48,0);
    Sections[J].Inside:=Vector3(S*2.21,-0.48,0);
    Sections[J].Side:=S;
    for I:=0 to Steps do begin
      J:=J-S;Angle:=I*(Pi/2)/Steps;
      Sections[J].Outside:=Vector3(S*(1.89+0.9*Cos(Angle)),3.62+0.9*Sin(Angle),0);
      Sections[J].Inside:=Vector3(S*(1.71+0.5*Cos(Angle)),2.76+0.5*Sin(Angle),0);
      Sections[J].Side:=S;
    end;
  end;
  { A closed rounded beam with machined edge highlights and a continuous
    coloured inlay. Both the front and return side are visible in a flyby. }
  Band(0,-0.16,0,0.16,Ink,Blue);
  Band(0,0.16,0.08,0.235,Trim,Blue);
  Band(0.08,0.235,0.12,0.235,Blue,Trim);
  Band(0.12,0.235,0.68,0.235,Blue,Ink);
  Band(0.68,0.235,0.72,0.235,Navy,Blue);
  Band(0.72,0.235,0.88,0.235,Accent,Light);
  Band(0.88,0.235,0.91,0.235,White,Light);
  Band(0.91,0.235,1,0.16,Blue,Ink);
  Band(1,0.16,1,-0.16,Navy,Paint($050912,0.36));
  Band(1,-0.16,0.89,-0.235,Ink,Blue);
  Band(0.89,-0.235,0.72,-0.235,Light,Accent);
  Band(0.72,-0.235,0.08,-0.235,Ink,Blue);
  Band(0.08,-0.235,0,-0.16,Blue,Ink);

  for S:=-1 to 1 do if S<>0 then begin
    X:=S*2.555;
    { Recessed foot and three rising chevrons in the zone colour. }
    Stripe(X-0.155,X+0.155,0.06,0.55,0.259,0,Ink,Navy,S);
    Stripe(X-0.155,X+0.155,0.55,0.62,0.259,0,Light,Accent,S);
    for I:=0 to 2 do begin
      Y:=0.92+I*0.23;
      for J:=-1 to 1 do if J<>0 then
        Quad(Vector3(X,Y+0.09,0.265),Vector3(X+J*0.14,Y,0.265),
          Vector3(X+J*0.14,Y+0.10,0.265),Vector3(X,Y+0.19,0.265),
          Accent,Light,S,S);
    end;
    { A small, square racing pattern follows each post, even on a boulevard. }
    for Row:=0 to 5 do for Col:=0 to 2 do if Odd(Row+Col) then begin
      Y:=2.04+Row*0.10;
      Stripe(X-0.15+Col*0.10,X-0.05+Col*0.10,Y,Y+0.10,0.265,0,Trim,White,S);
    end;
  end;
  { A chamfered bezel around a solid split-flap style face. }
  Plate(2.07,3.105,4.635,0.19,0.268,Ink,Trim);
  Plate(2.035,3.14,4.60,0.17,0.293,Blue,Ink);
  Plate(1.975,3.20,4.54,0.15,0.318,Ink,Navy);
  Stripe(0.13,0.18,3.27,4.47,0.344,0.20,Accent,Light);
  Stripe(-1.75,-1.62,4.355,4.46,0.344,0.06,Accent,Light);
  Stripe(-1.56,-1.43,4.355,4.46,0.344,0.06,Accent,Light);
  Stripe(-1.37,0.07,4.385,4.43,0.344,0.03,Accent,Light);
  Stripe(0.505,1.77,3.38,3.435,0.344,0.03,Accent,Light);
  SetLength(FPoints,4*Used);SetLength(FBase,4*Used);
  SetLength(FSide,4*Used);SetLength(FTint,4*Used);SetLength(Indices,6*Used);
end;

end.

unit Osm3dClassicalFacades;

{$mode objfpc}{$H+}

{ Architectural elements for a placed building mesh. All dimensions in
  metres. Large openings use actual silhouettes, not an array of lit rooms. }
interface

uses Math, CastleVectors, Osm3dGeomMesh, Osm3dLandmarkMesh;

function LunetteWalls(const Ring:array of TVector3; Top,Spacing:Single;
  Paint,Trim,Base:Cardinal; Mesh:TMesh):Boolean;
procedure PedimentFront(const M:TPlacedMesh; X,Z,H,W,Rise:Single;Paint,Edge:Cardinal);
procedure Portico(const M:TPlacedMesh; X,Z,Y0,Y1,Span,Depth,Peak:Single;
  Columns:Integer; Wall,Stone,Roof:Cardinal);
procedure Colonnade(const M:TPlacedMesh; X,Z,Y0,Y1,Radius,HalfAngle:Single;
  Columns:Integer; Stone:Cardinal);
procedure Cupola(const M:TPlacedMesh; X,Z,Y0,Radius,Height:Single;
  Ring,Sheet,Cap:Cardinal);

implementation

const
  Up:TVector3=(X:0;Y:1;Z:0);

procedure PedimentFront(const M:TPlacedMesh; X,Z,H,W,Rise:Single;Paint,Edge:Cardinal);
var A,B,C:TVector3;
begin
  if (W<0.5) or (Rise<0.08) then Exit;
  A:=M.P(X-W*0.5,H,Z); B:=M.P(X+W*0.5,H,Z); C:=M.P(X,H+Rise,Z);
  M.Triangle(A,B,C,M.Front,Paint);
  M.Member(A,C,M.Front,0.42,Min(0.35,Rise*0.22),Edge);
  M.Member(B,C,M.Front,0.42,Min(0.35,Rise*0.22),Edge);
end;

{ Raised stone archivolt around a recessed half-round fanlight. }
procedure Lunette(const M:TPlacedMesh; X,Y,R:Single; Trim:Cardinal);
const Sides=14;
var J:Integer; A,B:Single; O:TVector3;
  function At(Angle,Radius,Depth:Single):TVector3;
  begin
    Result:=M.P(X+Cos(Angle)*Radius,Y+Sin(Angle)*Radius,Depth);
  end;
begin
  O:=M.P(X,Y,0.19);
  for J:=0 to Sides-1 do begin
    A:=J*Pi/Sides;B:=(J+1)*Pi/Sides;
    M.Triangle(O,At(A,R,0.19),At(B,R,0.19),M.Front,$49545c);
    M.Face(At(A,R,0.32),At(A,R+0.38,0.32),At(B,R+0.38,0.32),At(B,R,0.32),
      M.Front,Trim);
    M.Face(At(A,R,0.17),At(A,R,0.32),At(B,R,0.32),At(B,R,0.17),
      -Cos((A+B)*0.5)*M.Right-Sin((A+B)*0.5)*Up,$78736b);
  end;
  { The large half-round panes can be read from across the carriageway.
    Use five radial bars, with no subdivisions below the screen footprint. }
  for J:=1 to 5 do begin
    A:=J*Pi/6;
    M.Member(M.P(X,Y,0.244),At(A,R,0.244),M.Front,0.08,0.14,$252c32);
  end;
  M.Box(X-R-0.44,Y-0.23,-0.05,X+R+0.44,Y+0.03,0.41,Trim);
end;

procedure HallFront(const M:TPlacedMesh; W,H,Spacing:Single;Trim,Base:Cardinal);
var I,J,N,K:Integer;Pitch,Axis,Step,U,V,R,HalfDoor:Single;
begin
  M.Box(0,0,-0.11,W,0.56,0.24,Base);
  M.Box(0,H-0.38,-0.12,W,H+0.02,0.93,Trim);
  M.Box(0,H-1.42,-0.12,W,H-1.21,0.32,Trim);
  M.Box(0,H*0.436,-0.07,W,H*0.436+0.10,0.24,Trim);
  if W<9.5 then Exit;
  { Dentils are visible in silhouette as the corner passes the camera. }
  K:=EnsureRange(Round(W/1.76),2,84);
  for I:=0 to K-1 do begin
    U:=W*(I+0.5)/K;
    M.Box(U-0.31,H-1.23,-0.1,U+0.31,H-0.32,0.69,Trim);
  end;
  N:=EnsureRange(Round(W/Spacing),1,12);
  Pitch:=W/N;
  R:=Min(Min(3.35,H*0.193),Pitch*0.177);
  HalfDoor:=Min(1.82,R*0.68);
  for I:=0 to N-1 do begin
    Axis:=(0.5+I)*Pitch;
    Lunette(M,Axis,H*0.64,R,Trim);
    M.Box(Axis-HalfDoor-0.41,0.03,-0.09,Axis+HalfDoor+0.41,H*0.528,0.34,Trim);
    M.Panel(Axis-HalfDoor,0.04,Axis+HalfDoor,H*0.487,0.36,$333a3e);
    M.Panel(Axis-HalfDoor+0.07,H*0.307,Axis+HalfDoor-0.07,H*0.48,0.39,
      $596270,ARCH_CURTAIN,4,2);
    M.Panel(Axis-HalfDoor,H*0.294,Axis+HalfDoor,H*0.314,0.43,$232930);
    M.Box(Axis-0.06,0.04,0.27,Axis+0.06,H*0.487,0.46,$252a31);
    M.Box(Axis-R*0.95,H*0.505,0.07,Axis+R*0.95,H*0.533,0.6,Trim);
    PedimentFront(M,Axis,0.38,H*0.53,1.93*R,H*0.069,$b3afa7,Trim);
    Step:=Min(10.3,Pitch*0.31);
    for J:=-1 to 1 do if J<>0 then begin
      U:=Axis+J*Step; V:=Min(0.87,Pitch*0.049);
      M.Panel(U-V,H*0.126,U+V,H*0.376,0.19,$4d535b,ARCH_CURTAIN,2,3);
      M.Panel(U-V,H*0.54,U+V,H*0.704,0.19,$56606b,ARCH_CURTAIN,2,2);
      M.Panel(U-0.063,H*0.126,U+0.063,H*0.376,0.24,$27292a);
      M.Panel(U-0.063,H*0.54,U+0.063,H*0.704,0.24,$282b2d);
      M.Box(U-V-0.18,H*0.11,-0.04,U+V+0.18,H*0.127,0.33,Trim);
      M.Box(U-V-0.09,H*0.52,-0.04,U+V+0.09,H*0.54,0.31,Trim);
    end;
  end;
end;

function LunetteWalls(const Ring:array of TVector3; Top,Spacing:Single;
  Paint,Trim,Base:Cardinal; Mesh:TMesh):Boolean;
var I,J,K,N,Count:Integer;H,W:Single;D,E:TVector3;Corners:array of Integer;
    M:TPlacedMesh;
begin
  Result:=False;
  N:=Length(Ring);
  if (N<3) or (N>128) or (Mesh=nil) or (Spacing<12) then Exit;
  H:=Top-Ring[0].Y;
  if (H<9) or (H>32) then Exit;
  Count:=0;SetLength(Corners,N);
  for I:=0 to N-1 do begin
    D:=Ring[I]-Ring[(I+N-1) mod N];
    E:=Ring[(I+1) mod N]-Ring[I];
    if (Abs(Ring[I].Y-Ring[0].Y)>0.001) or (D.Length<0.01) then Exit;
    if TVector3.DotProduct(D,E)<0.99966*D.Length*E.Length then begin
      Corners[Count]:=I;
      Inc(Count);
    end;
  end;
  if Count<3 then Exit;
  { Keep the exact surveyed polygon for the shell. Ornament spans
    adjacent collinear edges even when a door split the original wall. }
  for I:=0 to N-1 do begin
    D:=Ring[(I+1) mod N]-Ring[I];
    M.Init(Mesh,Ring[I],TVector3.CrossProduct(D,Up));
    M.Panel(0,0,D.Length,H,0,Paint);
  end;
  for I:=0 to Count-1 do begin
    J:=Corners[I];K:=Corners[(I+1) mod Count];
    D:=Ring[K]-Ring[J];W:=D.Length;
    if W<0.10 then Continue;
    M.Init(Mesh,Ring[J],TVector3.CrossProduct(D,Up));
    { Do not carry a rigid lintel across a bowed wall. }
    J:=(J+1) mod N;
    while (J<>K) and (Abs(TVector3.DotProduct(Ring[J]-M.Origin,M.Front))<0.11) do
      J:=(J+1) mod N;
    if J=K then HallFront(M,W,H,Spacing,Trim,Base);
  end;
  Result:=True;
end;

procedure Shaft(const M:TPlacedMesh; X,Z,Y0,Y1,R:Single; Stone:Cardinal);
begin
  M.Drum(X,Z,Y0,Y0+0.49,R*1.35,R*1.25,8,Stone);
  M.Drum(X,Z,Y0+0.49,Y1-0.62,R,R*0.83,10,Stone,0,1,1,False);
  M.Drum(X,Z,Y1-0.62,Y1,R*0.84,R*1.34,8,Stone);
end;

procedure Portico(const M:TPlacedMesh; X,Z,Y0,Y1,Span,Depth,Peak:Single;
  Columns:Integer; Wall,Stone,Roof:Cardinal);
var I:Integer; R,L,H:Single;
begin
  if (Y1-Y0<3) or (Columns<2) or (Columns>28) or
     (Depth<0.85) or (Span<3) then Exit;
  L:=Span*0.5; R:=Min(0.68,Min(Span/Columns*0.18,Depth*0.38));H:=Y1-1.24;
  M.Box(X-L,Y0-0.24,Z-Depth,X+L,Y0+0.36,Z+R*1.6,$ab9f8c);
  for I:=0 to Columns-1 do
    Shaft(M,X+(2*I/(Columns-1)-1)*(L-1.55*R),Z,Y0+0.36,H,R,Stone);
  M.Box(X-L,H,Z-Depth,X+L,Y1,Z+R*1.65,Stone);
  M.Box(X-L-0.32,Y1-0.36,Z-Depth,X+L+0.32,Y1+0.08,Z+R*2.15,Stone);
  if Peak<=0 then Exit;
  M.Tier(X,Z-Depth*0.5+R,Y1,Y1+Peak,Span+0.4,Depth+2*R,0.14,Max(0.22,Depth-R),Roof);
  PedimentFront(M,X,Z+R*2.13,Y1,Span+0.62,Peak,Wall,Stone);
end;

procedure Colonnade(const M:TPlacedMesh; X,Z,Y0,Y1,Radius,HalfAngle:Single;
  Columns:Integer; Stone:Cardinal);
var A,B,U,V,R:Single; I:Integer;P,Q:TVector3;
begin
  if (Columns<3) or (Columns>36) or (Radius<2) or (Y1-Y0<3) or
     (HalfAngle<0.15) or (HalfAngle>Pi) then Exit;
  R:=Min(0.68,Radius*HalfAngle*0.32/(Columns-1));
  for I:=0 to Columns-1 do begin
    A:=(2*I/(Columns-1)-1)*HalfAngle;
    U:=X+Sin(A)*Radius;V:=Z+Cos(A)*Radius;
    Shaft(M,U,V,Y0,Y1-1.28,R,Stone);
    if I=Columns-1 then Break;
    B:=(2*(I+1)/(Columns-1)-1)*HalfAngle;
    P:=M.P(U,Y1-0.66,V);Q:=M.P(X+Sin(B)*Radius,Y1-0.66,Z+Cos(B)*Radius);
    M.Member(P,Q,Up,1.32,2.1,Stone);
    M.Member(P+0.53*Up,Q+0.53*Up,Up,0.32,2.65,Stone);
    M.Member(P-Up*(Y1-Y0-0.54),Q-Up*(Y1-Y0-0.54),Up,0.72,2.1,$aaa194);
  end;
end;

procedure Cupola(const M:TPlacedMesh; X,Z,Y0,Radius,Height:Single;
  Ring,Sheet,Cap:Cardinal);
const Bands=6; Sides=24;
var J:Integer; A,B,Top:Single;
begin
  if (Radius<1.6) or (Height<2.8) then Exit;
  Top:=Y0+Height*0.32;
  M.Drum(X,Z,Y0,Top,Radius*0.94,Radius*0.94,Sides,Ring,ARCH_ALCOVE,1,1,False);
  M.Drum(X,Z,Top-0.34,Top+0.07,Radius*1.01,Radius*1.01,Sides,Ring);
  for J:=0 to Bands-1 do begin
    A:=1.42*J/Bands; B:=1.42*(J+1)/Bands;
    M.Drum(X,Z,Top+Sin(A)*Height*0.68,Top+Sin(B)*Height*0.68,
      Radius*Cos(A),Radius*Cos(B),Sides,Sheet,0,1,1,False);
  end;
  M.Drum(X,Z,Y0+Height*0.987,Y0+Height*1.16,Radius*0.16,Radius*0.14,12,Ring);
  M.Drum(X,Z,Y0+Height*1.16,Y0+Height*1.29,Radius*0.18,Radius*0.025,12,Cap);
end;

end.

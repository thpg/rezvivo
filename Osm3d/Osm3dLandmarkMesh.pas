unit Osm3dLandmarkMesh;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

{ Authoring primitives for v3 building meshes. Everything below runs once in
  the tile builder. The result is ordinary indexed geometry in a shared mesh.
  Local axes are right, up, out. For quads the order is BL, BR, TR, TL. }
interface

uses Math, CastleVectors, Osm3dGeomMesh, Osm3dArchitecture;

const
  ARCH_LINING = 7;       { panel joints and all-day tunnel fill }
  ARCH_LUMINAIRE = 8;    { RGB24 diffuser, active in full daylight too }
  ARCH_STONE = 9;
  ARCH_ARCADE = 10;
  ARCH_VERTICAL = 11;
  ARCH_RIBBON = 12;
  ARCH_CURTAIN = 13;
  ARCH_RESIDENTIAL = 14;
  ARCH_FINS = 15;
  ARCH_SHOP = 16;        { granite piers and tall glazed shopfronts }
  ARCH_ASHLAR = 17;      { square openings in a coursed base }
  ARCH_ALCOVE = 18;      { narrow arched recesses on low wings }
  ARCH_CLADDING = 19;    { non-luminous cladding, coping and ramp walls }
  ARCH_SOFFIT = 20;      { covered tunnel lining, overhead lamp wash }
  ARCH_FLOOD_WARM = 21;  { dusk architectural wash, warm white }
  ARCH_FLOOD_COOL = 22;  { dusk architectural wash, cool white }
  ARCH_PANEL_LAST = ARCH_FLOOD_COOL;

type
  TPlacedMesh = record
    Mesh:TMesh;
    Origin,Right,Front:TVector3;
    procedure Init(Target:TMesh;const O,Outward:TVector3);
    function P(X,Y,Z:Single):TVector3;inline;
    procedure Face(const A,B,C,D,N:TVector3; Color:Cardinal;
      Style:Integer=0; Cols:Integer=1; Rows:Integer=1);
    procedure Triangle(const A,B,C,N:TVector3; Color:Cardinal);
    procedure Panel(X0,Y0,X1,Y1,Z:Single; Color:Cardinal;
      Style:Integer=0; Cols:Integer=1; Rows:Integer=1);
    { A convex circular segment in the local XZ plane. Width and rise are
      the chord and sagitta, not the total width of the building. A strip
      can be attached to a flat backing at Z. StandOff>0 closes both returns. }
    function BowPoint(X,Z,Y,Width,Rise,U:Single):TVector3;
    procedure Bow(X,Z,Y0,Y1,Width,Rise,StandOff:Single;Segments:Integer;
      Color:Cardinal;Style:Integer=0;Cols:Integer=1;Rows:Integer=1);
    { A closed wing bent in plan. X,Z is the centre of the chord.
      The two curved faces keep the same separation along Front. One
      UV grid per chord segment, separate repeat count for the ends. }
    procedure CurvedWing(X,Z,Y0,Y1,Span,Depth,Rise:Single;Segments:Integer;
      Color:Cardinal;Style:Integer=0;Cols:Integer=1;Rows:Integer=1;
      EndCols:Integer=1);
    { Half-elliptical vault, open only at the supporting roof.
      Z0..Z1 is the ridge axis. End frames follow the ellipse. }
    procedure BarrelVault(X,Y,Z0,Z1,Span,Rise,Rim:Single;
      Segments:Integer;Skin,Frame:Cardinal);
    { Local planar linework for lettering, relief signs and symbols. XY
      pairs are normalized to 0..1. A negative X starts a new stroke.
      Line thickness and shear are in metres, independent of the scale. }
    procedure Stencil(X,Y,Z,W,H,Pen,Shear:Single;Paint:Cardinal;
      const XY:array of Single);
    procedure Box(X0,Y0,Z0,X1,Y1,Z1:Single; Color:Cardinal;Style:Integer=0);
    { Axis-aligned horizontal sections around an arbitrary local centre.
      A zero top width/depth pair makes a point. Open base sits on the floor. }
    procedure Tier(X,Z,Y0,Y1,W0,D0,W1,D1:Single; Color:Cardinal;
      Style:Integer=0; Cols:Integer=1; Rows:Integer=1);
    { Aligned polygonal tiers. The first face looks along Front.
      Bays is the number of openings per face. Caps can be omitted for
      adjoining tiers, or exposed underneath an overhanging cornice. }
    procedure Drum(X,Z,Y0,Y1,R0,R1:Single;Sides:Integer;Color:Cardinal;
      Style:Integer=0;Bays:Integer=1;Rows:Integer=1;
      Cap:Boolean=True;Soffit:Boolean=False);
    { A rectangular section swept between two absolute points.
      Side is the approximate direction of width, perpendicular to length. }
    procedure Member(const A,B,Side:TVector3; Width,Depth:Single;
      Color:Cardinal; Style:Integer=0);
  end;

function PanelUV(Color:Cardinal; Style,Cols,Rows,Corner:Integer):TVector2;

implementation

const
  Up:TVector3=(X:0;Y:1;Z:0);

function PanelUV(Color:Cardinal; Style,Cols,Rows,Corner:Integer):TVector2;
begin
  { In grid materials the low word carries 2 corner bits and two 7-bit
    repeat counts. Decode per vertex before interpolation. RGB, style,
    and counts are identical on all four corners, including the diagonal. }
  if (Style=ARCH_LINING) or (Style in [ARCH_STONE..ARCH_PANEL_LAST]) then
    Result:=Vector2(Color and $FFFFFF,ARCHITECTURE_UV_MARKER-
      (Style shl 16)-(Corner and 3)*16384-EnsureRange(Rows,1,127)*128-
      EnsureRange(Cols,1,127))
  else
    Result:=ArchitectureUV(Color and $FFFFFF,0.68,0,Style);
end;

procedure TPlacedMesh.Init(Target:TMesh;const O,Outward:TVector3);
var L:Single;
begin
  Mesh:=Target;
  Origin:=O;
  L:=Sqrt(Sqr(Outward.X)+Sqr(Outward.Z));
  if L>0.00001 then Front:=Vector3(Outward.X/L,0,Outward.Z/L)
  else Front:=Vector3(0,0,1);
  Right:=Vector3(Front.Z,0,-Front.X);
end;

function TPlacedMesh.P(X,Y,Z:Single):TVector3;
begin
  Result:=Origin+Right*X+Up*Y+Front*Z;
end;

procedure TPlacedMesh.Triangle(const A,B,C,N:TVector3; Color:Cardinal);
var I,J,K:Integer; UV:TVector2; V:TVector3;
begin
  V:=TVector3.CrossProduct(B-A,C-A);
  if V.Length<0.000001 then Exit;
  UV:=ArchitectureUV(Color,0.68,0);
  I:=Mesh.AddVertex(A,N,UV);
  J:=Mesh.AddVertex(B,N,UV);
  K:=Mesh.AddVertex(C,N,UV);
  if TVector3.DotProduct(V,N)>0 then Mesh.AddTriangle(I,J,K)
  else Mesh.AddTriangle(I,K,J);
end;

procedure TPlacedMesh.Face(const A,B,C,D,N:TVector3;Color:Cardinal;
  Style:Integer; Cols:Integer; Rows:Integer);
var I,J,K,L:Integer; U,V:TVector3;
begin
  U:=TVector3.CrossProduct(B-A,C-A);
  V:=TVector3.CrossProduct(C-A,D-A);
  if (U.Length<0.000001) or (V.Length<0.000001) then Exit;
  I:=Mesh.AddVertex(A,N,PanelUV(Color,Style,Cols,Rows,0));
  J:=Mesh.AddVertex(B,N,PanelUV(Color,Style,Cols,Rows,1));
  K:=Mesh.AddVertex(C,N,PanelUV(Color,Style,Cols,Rows,3));
  L:=Mesh.AddVertex(D,N,PanelUV(Color,Style,Cols,Rows,2));
  if TVector3.DotProduct(U,N)>0 then Mesh.AddQuad(I,J,K,L)
  else Mesh.AddQuad(I,L,K,J);
end;

procedure TPlacedMesh.Panel(X0,Y0,X1,Y1,Z:Single; Color:Cardinal;
  Style:Integer; Cols:Integer; Rows:Integer);
begin
  Face(P(X0,Y0,Z),P(X1,Y0,Z),P(X1,Y1,Z),P(X0,Y1,Z),Front,Color,Style,Cols,Rows);
end;

function TPlacedMesh.BowPoint(X,Z,Y,Width,Rise,U:Single):TVector3;
var HalfChord,Sag,Radius,Angle:Single;
begin
  HalfChord:=Max(Width*0.5,0.0);
  Sag:=EnsureRange(Rise,0.0,HalfChord);
  U:=EnsureRange(U,-1.0,1.0);
  if (Sag<0.0001) or (Abs(U)>=1) then Exit(P(X+HalfChord*U,Y,Z));
  Radius:=(Sqr(HalfChord)+Sqr(Sag))/(2*Sag);
  Angle:=U*(2*ArcTan2(Sag,HalfChord));
  Result:=P(X+Radius*Sin(Angle),Y,Z+Sag-2*Radius*Sqr(Sin(Angle*0.5)));
end;

procedure TPlacedMesh.Bow(X,Z,Y0,Y1,Width,Rise,StandOff:Single;Segments:Integer;
  Color:Cardinal;Style,Cols,Rows:Integer);
var I:Integer;A,C,LastV,Step,Top,Base,N:TVector3;
begin
  if (Width<0.001) or (Y1-Y0<0.001) or (Segments<=0) or (StandOff<0) then Exit;
  Segments:=EnsureRange(Segments,2,128);
  Step:=Up*(Y1-Y0);
  Top:=P(X,Y1,Z);Base:=P(X,Y0,Z);
  LastV:=BowPoint(X,Z+StandOff,Y0,Width,Rise,-1);
  if StandOff>0 then begin
    A:=P(X-Width*0.5,Y0,Z);
    Face(A,LastV,LastV+Step,A+Step,-Right,Color);
    Triangle(Base,A,LastV,-Up,Color);
    Triangle(Top,A+Step,LastV+Step,Up,Color);
  end;
  for I:=1 to Segments do begin
    C:=BowPoint(X,Z+StandOff,Y0,Width,Rise,2.0*I/Segments-1);
    N:=TVector3.CrossProduct(C-LastV,Up);
    if N.Length<0.0001 then Continue;
    Face(LastV,C,C+Step,LastV+Step,N.Normalize,Color,Style,Cols,Rows);
    if (Rise>0) or (StandOff>0) then begin
      Triangle(Top,LastV+Step,C+Step,Up,Color);
      Triangle(Base,C,LastV,-Up,Color);
    end;
    LastV:=C;
  end;
  if StandOff>0 then begin
    A:=P(X+Width*0.5,Y0,Z);
    Face(LastV,A,A+Step,LastV+Step,Right,Color);
    Triangle(Base,LastV,A,-Up,Color);
    Triangle(Top,LastV+Step,A+Step,Up,Color);
  end;
end;

procedure TPlacedMesh.CurvedWing(X,Z,Y0,Y1,Span,Depth,Rise:Single;Segments:Integer;
  Color:Cardinal;Style,Cols,Rows,EndCols:Integer);
var I:Integer;A,C,R,T,N,Step,Back:TVector3;
begin
  if (Span<0.01) or (Depth<0.01) or (Y1-Y0<0.01) or (Segments<1) then Exit;
  Segments:=Min(128,Segments);
  Step:=Up*(Y1-Y0);
  Back:=Front*(-Depth);
  A:=BowPoint(X,Z+Depth*0.5,Y0,Span,Rise,-1);
  R:=A+Back;
  Face(R,A,A+Step,R+Step,-Right,Color,Style,EndCols,Rows);
  for I:=1 to Segments do begin
    C:=BowPoint(X,Z+Depth*0.5,Y0,Span,Rise,2.0*I/Segments-1);
    T:=C+Back;
    N:=TVector3.CrossProduct(C-A,Up);
    if N.Length<0.0001 then Continue;
    N:=N.Normalize;
    Face(A,C,C+Step,A+Step,N,Color,Style,Cols,Rows);
    Face(T,R,R+Step,T+Step,-N,Color,Style,Cols,Rows);
    Face(A+Step,C+Step,T+Step,R+Step,Up,Color);
    Face(R,T,C,A,-Up,Color);
    A:=C;R:=T;
  end;
  Face(A,R,R+Step,A+Step,Right,Color,Style,EndCols,Rows);
end;

procedure TPlacedMesh.BarrelVault(X,Y,Z0,Z1,Span,Rise,Rim:Single;
  Segments:Integer;Skin,Frame:Cardinal);
var I,J:Integer; A,T,Z:Single;Normal:TVector3;
  Ends:array[0..1,0..1] of TVector3;
begin
  if (Span<0.01) or (Rise<0.01) or (Z1-Z0<0.01) or (Segments<1) then Exit;
  Segments:=EnsureRange(Segments,4,96);
  Rim:=EnsureRange(Rim,0,Min(Min(Span*0.2,Rise*0.5),(Z1-Z0)*0.45));
  for I:=0 to Segments do begin
    A:=Pi*I/Segments;
    for J:=0 to 1 do begin
      if J=0 then Z:=Z0 else Z:=Z1;
      Ends[J,1]:=P(X+Span*0.5*Cos(A),Y+Rise*Sin(A),Z);
      if I=0 then Continue;
      Triangle(P(X,Y,Z),Ends[J,0],Ends[J,1],Front*(J*2-1),Skin);
      if Rim>0 then Member(Ends[J,0],Ends[J,1],Front,Rim,Rim,Frame);
    end;
    if I>0 then begin
      T:=Pi*(I-0.5)/Segments;
      Normal:=(Right*(Rise*Cos(T))+Up*(0.5*Span*Sin(T))).Normalize;
      Face(Ends[0,0],Ends[1,0],Ends[1,1],Ends[0,1],Normal,Skin);
    end;
    Ends[0,0]:=Ends[0,1];Ends[1,0]:=Ends[1,1];
  end
end;

procedure TPlacedMesh.Stencil(X,Y,Z,W,H,Pen,Shear:Single;Paint:Cardinal;
  const XY:array of Single);
var J:Integer; A,C,D,N,Q:TVector3; HaveA:Boolean;
begin
  if (W<=0) or (H<=0) or (Pen<=0) then Exit;
  A:=Origin;
  HaveA:=False;
  J:=0;
  while J<High(XY) do begin
    if XY[J]<0 then HaveA:=False
    else begin
      C:=P(X+XY[J]*W+XY[J+1]*Shear,Y+XY[J+1]*H,Z);
      if HaveA then begin
        D:=C-A;
        if D.Length>0.0001 then begin
          D:=D.Normalize;
          N:=TVector3.CrossProduct(Front,D)*(Pen*0.5);
          Q:=D*(Pen*0.36);
          Face(A-Q-N,C+Q-N,C+Q+N,A-Q+N,Front,Paint);
        end;
      end;
      A:=C;
      HaveA:=True;
    end;
    Inc(J,2);
  end;
end;

procedure TPlacedMesh.Box(X0,Y0,Z0,X1,Y1,Z1:Single;Color:Cardinal;Style:Integer);
var A,B,C,D,E,F,G,H:TVector3;
begin
  if (X1-X0<0.0001) or (Y1-Y0<0.0001) or (Z1-Z0<0.0001) then Exit;
  A:=P(X0,Y0,Z1); B:=P(X1,Y0,Z1); C:=P(X1,Y1,Z1); D:=P(X0,Y1,Z1);
  E:=P(X0,Y0,Z0); F:=P(X1,Y0,Z0); G:=P(X1,Y1,Z0); H:=P(X0,Y1,Z0);
  Face(A,B,C,D,Front,Color,Style);
  Face(F,E,H,G,-Front,Color,Style);
  Face(B,F,G,C,Right,Color,Style);
  Face(E,A,D,H,-Right,Color,Style);
  Face(D,C,G,H,Up,Color,Style);
  Face(E,F,B,A,-Up,Color,Style);
end;

procedure TPlacedMesh.Tier(X,Z,Y0,Y1,W0,D0,W1,D1:Single; Color:Cardinal;
  Style:Integer; Cols:Integer; Rows:Integer);
var B,T:array[0..3] of TVector3;
    I,J,Count:Integer; N:TVector3; DH:Single;
  procedure Section(K:Integer; SX,SZ:Single);
  begin
    B[K]:=P(X+SX*W0,Y0,Z+SZ*D0);
    T[K]:=P(X+SX*W1,Y1,Z+SZ*D1);
  end;
begin
  DH:=Y1-Y0;
  if (DH<=0.001) or (W0<=0.001) or (D0<=0.001) then Exit;
  Section(0,-0.5, 0.5);Section(1, 0.5, 0.5);
  Section(2, 0.5,-0.5);Section(3,-0.5,-0.5);
  for I:=0 to 3 do begin
    J:=(I+1) mod 4;
    N:=TVector3.CrossProduct(B[J]-B[I],T[I]-B[I]).Normalize;
    if (W1<=0.001) and (D1<=0.001) then Triangle(B[I],B[J],T[I],N,Color)
    else begin
      Count:=Cols;
      if Odd(I) then Count:=Max(1,Round(Cols*D0/W0));
      Face(B[I],B[J],T[J],T[I],N,Color,Style,Count,Rows);
    end;
  end;
  if (W1>0.001) and (D1>0.001) then Face(T[0],T[1],T[2],T[3],Up,Color);
end;

procedure TPlacedMesh.Drum(X,Z,Y0,Y1,R0,R1:Single;Sides:Integer;Color:Cardinal;
  Style:Integer;Bays:Integer;Rows:Integer;Cap,Soffit:Boolean);
var
  I:Integer;
  Angle,Step,Hi,DH:Single;
  Base,Top,A,B,C,D,V,N:TVector3;
begin
  DH:=Y1-Y0;
  if (DH<=0.001) or (R0<=0.001) or (R1<0) or (Sides<3) or (Sides>256) then Exit;
  Step:=2*Pi/Sides;Hi:=(R0-R1)*Cos(0.5*Step);
  Base:=P(X,Y0,Z);Top:=P(X,Y1,Z);
  V:=Front*Cos(-0.5*Step)+Right*Sin(-0.5*Step);
  A:=Base+V*R0;D:=Top+V*R1;
  for I:=0 to Sides-1 do begin
    Angle:=I*Step;
    N:=((Front*Cos(Angle)+Right*Sin(Angle))*DH+Up*Hi).Normalize;
    if I=Sides-1 then Angle:=-0.5*Step else Angle:=(I+0.5)*Step;
    V:=Front*Cos(Angle)+Right*Sin(Angle);
    B:=Base+V*R0;C:=Top+V*R1;
    if R1<=0.001 then Triangle(A,B,Top,N,Color)
    else begin
      Face(A,B,C,D,N,Color,Style,Bays,Rows);
      if Cap then Triangle(Top,C,D,Up,Color)
    end;
    if Soffit then Triangle(Base,A,B,-Up,Color);
    A:=B;D:=C;
  end
end;

procedure TPlacedMesh.Member(const A,B,Side:TVector3;Width,Depth:Single;
  Color:Cardinal;Style:Integer);
var U,V,W,H,L:TVector3;
begin
  if (Width<=0) or (Depth<=0) or ((B-A).Length<0.0001) then Exit;
  L:=(B-A).Normalize;
  V:=TVector3.CrossProduct(L,Side);
  if V.Length<0.0001 then Exit;
  V:=V.Normalize;
  U:=TVector3.CrossProduct(V,L);
  W:=U*(Width*0.5); H:=V*(Depth*0.5);
  Face(A-W+H,B-W+H,B+W+H,A+W+H,V,Color,Style);
  Face(A+W-H,B+W-H,B-W-H,A-W-H,-V,Color,Style);
  Face(A+W+H,B+W+H,B+W-H,A+W-H,U,Color,Style);
  Face(A-W-H,B-W-H,B-W+H,A-W+H,-U,Color,Style);
  Face(A-W-H,A+W-H,A+W+H,A-W+H,-L,Color,Style);
  Face(B-W+H,B+W+H,B+W-H,B-W-H,L,Color,Style);
end;

end.

{ A crossing landing may be trimmed by a curved carriageway or a footpath.
  Fit whole 30 cm paving units to the surviving triangles of one landing.
  Do not join landings by position: two UV frames can share a welded point.
  The original 3 x 0.6 m strip stays in place wherever it fits. }

type
  TLandingFaces=array of Integer;
  TLandingCoverage = array[0..9,0..8] of Single;

procedure AddLandingFace(const A,B,C:TVector2;var Coverage:TLandingCoverage);
type
  TPolygon=array[0..7] of TVector2;
var
  Face,Left,Column,Bottom,Cell:TPolygon;
  Col,Row,I,N,M,X0,X1,Y0,Y1:Integer;
  Area:Double;

  { Clipping a convex triangle by four half planes leaves at most 7 points.
    Measure area so that a diagonal inside a tile contributes on BOTH sides,
    but a missing wedge still disqualifies the tile. }
  function Clip(const Src:TPolygon;Count,Axis:Integer;At,Sign:Single;
    out Dst:TPolygon):Integer;
  var K:Integer;P,Q:TVector2;D,E:Single;
  begin
    Result:=0;
    if Count<3 then Exit;
    P:=Src[Count-1];D:=(P.Data[Axis]-At)*Sign;
    for K:=0 to Count-1 do begin
      Q:=Src[K];E:=(Q.Data[Axis]-At)*Sign;
      if ((D<0) and (E>0)) or ((D>0) and (E<0)) then begin
        Dst[Result]:=P+(Q-P)*(D/(D-E));Inc(Result);
      end;
      if E>=0 then begin Dst[Result]:=Q;Inc(Result) end;
      P:=Q;D:=E;
    end;
  end;

begin
  { Work in columns and half-tile rows. One unit of area is 0.045 m². }
  Face[0]:=A;Face[1]:=B;Face[2]:=C;
  for I:=0 to 2 do begin
    Face[I].X:=(Face[I].X*10+1.50)/0.30;
    Face[I].Y:=(Face[I].Y*10-0.16)/0.15;
  end;
  X0:=Max(0,Floor(Min(Face[0].X,Min(Face[1].X,Face[2].X))));
  X1:=Min(9,Floor(Max(Face[0].X,Max(Face[1].X,Face[2].X))));
  Y0:=Max(0,Floor(Min(Face[0].Y,Min(Face[1].Y,Face[2].Y))));
  Y1:=Min(8,Floor(Max(Face[0].Y,Max(Face[1].Y,Face[2].Y))));
  for Col:=X0 to X1 do begin
    N:=Clip(Face,3,0,Col,1,Left);
    N:=Clip(Left,N,0,Col+1,-1,Column);
    if N<3 then Continue;
    for Row:=Y0 to Y1 do begin
      M:=Clip(Column,N,1,Row,1,Bottom);
      M:=Clip(Bottom,M,1,Row+1,-1,Cell);
      if M<3 then Continue;
      Area:=0;
      for I:=1 to M-2 do
        Area+=((Cell[I].X-Cell[0].X)*(Cell[I+1].Y-Cell[0].Y)-
               (Cell[I].Y-Cell[0].Y)*(Cell[I+1].X-Cell[0].X));
      Coverage[Col,Row]+=Abs(Area)*0.5;
    end;
  end;
end;

function LandingCode(const Coverage:TLandingCoverage):Integer;
var Rows,Depth,Start,Col,J,Run,First,Last,Score,Best:Integer;Full:Boolean;
begin
  { Low two nibbles count the columns cut at the left and right.
    Three bits give a half-tile shift from the original start (row 1).
    Bit 11 selects a single row. Code 0 is the uncut warning strip.
    An empty remnant cannot carry a useful strip, even one tile deep. }
  Best:=-MaxInt;Result:=15;
  for Rows:=2 downto 1 do begin
    Depth:=Rows*2;
    for Start:=0 to 9-Depth do begin
      Run:=0;
      for Col:=0 to 9 do begin
        Full:=True;
        for J:=Start to Start+Depth-1 do
          if Coverage[Col,J]<0.9996 then begin Full:=False;Break end;
        if Full then Inc(Run) else Run:=0;
        if Run<2 then Continue;
        First:=Col+1-Run;Last:=9-Col;
        { Prefer more complete tiles, then proximity to the leading edge
          and the centre of the crossing. }
        Score:=4*Run*Depth-4*Abs(Start-1)-Abs(First-Last)+6*Ord(Depth=4);
        if Score<=Best then Continue;
        Best:=Score;
        Result:=First+16*Last+256*((Start+7) and 7)+2048*Ord(Depth=2);
      end;
    end;
  end;
end;

procedure FitLandingStrips(Comp:TGroundCompositeMesh;const Faces:TLandingFaces;
  Count:Integer;var Coord:TRoadSurfaceFloats);
type
  TRegion=record
    Parent,Slot,Code:Integer;
    Folded:Boolean;
  end;
var
  Regions:array of TRegion;
  Coverage:array of TLandingCoverage;
  Indices:TMeshIndexArray;
  I,J,F,K,R,Prev,V0,V1,V2:Integer;

  function BadEdge(A,B:Integer):Boolean;
  var D:TVector3;UV:TVector2;
  begin
    { Two nearby crossings may share cut vertices with conflicting local
      texture frames. A stretched strip is worse than plain paving. Allow
      small differences from vertex welding and the horizontal projection. }
    D:=Comp.PositionOf(A)-Comp.PositionOf(B);
    UV:=Comp.UVOf(A)-Comp.UVOf(B);
    Result:=Abs(Sqrt(Sqr(D.X)+Sqr(D.Z))-10*UV.Length)>0.15;
  end;

  function Root(N:Integer):Integer;
  begin
    while Regions[N].Parent<>N do begin
      Regions[N].Parent:=Regions[Regions[N].Parent].Parent;
      N:=Regions[N].Parent;
    end;
    Result:=N;
  end;

begin
  if Count=0 then Exit;
  Indices:=Comp.Indices;
  SetLength(Regions,Count);
  { Pavement has no texture-page width. Use its empty slot temporarily
    as the index of the last incident face, then write one constant per
    connected patch. Neither the apron's X/Y nor the landing flag changes. }
  for I:=0 to Count-1 do begin
    Regions[I].Parent:=I;
    for J:=0 to 2 do begin
      K:=Indices[Faces[I]*3+J]*4+2;
      Prev:=Round(-Coord[K])-1;
      if (Prev>=0) and (Prev<I) then Regions[Root(Prev)].Parent:=I;
      Coord[K]:=-(I+1);
    end;
  end;
  { The coverage grid dominates temporary storage. Allocate it only for
    roots, not once for every triangle in the landing. }
  K:=0;
  for I:=0 to Count-1 do
    if Regions[I].Parent=I then begin Regions[I].Slot:=K;Inc(K) end;
  SetLength(Coverage,K);
  for I:=0 to Count-1 do begin
    F:=Faces[I]*3;
    R:=Root(I);
    if Regions[R].Folded then Continue;
    V0:=Indices[F];V1:=Indices[F+1];V2:=Indices[F+2];
    Regions[R].Folded:=BadEdge(V0,V1) or BadEdge(V1,V2) or BadEdge(V2,V0);
    if not Regions[R].Folded then
      AddLandingFace(Comp.UVOf(V0),Comp.UVOf(V1),Comp.UVOf(V2),Coverage[Regions[R].Slot]);
  end;
  for I:=0 to Count-1 do
    if Regions[I].Parent=I then begin
      if Regions[I].Folded then Regions[I].Code:=15
      else Regions[I].Code:=LandingCode(Coverage[Regions[I].Slot]);
    end;
  for I:=0 to Count-1 do begin
    R:=Root(I);
    for J:=0 to 2 do Coord[Indices[Faces[I]*3+J]*4+2]:=-Regions[R].Code;
  end;
end;

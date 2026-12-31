unit Osm3dFacadeBake;

{$mode objfpc}{$H+}

{ Far facades use material maps. The tile
  worker projects the painted elevations and their window assemblies once.
  Sun, night, weather, the view and shadow maps never enter that cache.
  The original wall, glazing and inner returns still close every opening.
  Projecting trim and glass sheets with a proven opaque backing move
  to short-range spatial batches. Curved glass remains curved. }

interface

uses Math, SysUtils, CastleVectors, X3DNodes, Osm3dGroundComposite,
  Osm3dStaticGeometry;

const
  FacadePlaneCount = 24;
  FacadeTrimShape = 'BuildingWindowTrim';
  FacadeTrimKey = 32;  { signed chart tags in screen_shadow.comp }
  FacadeTrimRange = 94.0;
  FacadeCellPixels = 64;
  FacadeSheetPixels = 4 * FacadeCellPixels;
  {$ifdef ANDROID}
  FacadeMaxPixels = 512;
  {$else}
  FacadeMaxPixels = 1024;
  {$endif}

type
  TFacadeTexel = packed record R,G,B,A:Byte end;
  TFacadeTexels = array of TFacadeTexel;
  TFacadePlanes = array[0..FacadePlaneCount-1] of TVector4;
  TFacadeCells = array of Integer;
  TFacadeDraw = record
    Points,Normals:TStaticVec3Array;
    Coordinates:TStaticVec2Array;
    Indices:TStaticIndexArray;
    Material,UV,Info:TStaticFloatArray;
    LowPoint,HighPoint:TVector3;
  end;
  TFacadeDraws = array of TFacadeDraw;
  TFacadeBake = class
  private
    FSpatial:Boolean;
    FGroupEnds:TFacadeCells;
    FPixels:TFacadeTexels;
    FSize,FCharts,FTrimTriangles:Integer;
    FDraws:TFacadeDraws;
    FPlanes,FMapping,FRooms:TFacadePlanes;
    procedure PackGeometry(Mesh:TGroundCompositeMesh; const Source:array of Single;
      const Batch,Location:array of Integer; Count:Integer;
      const Cells:TFacadeCells);
  public
    constructor Create(Mesh:TGroundCompositeMesh; const Source:array of Single;
      HasGlass:Boolean; const Cells:TFacadeCells=nil; HasPanels:Boolean=True);
    function Texture:TPixelTextureNode;
    function Geometry(const Index:Integer; KeepUV:Boolean):TIndexedFaceSetNode;
    property Size:Integer read FSize;
    property Charts:Integer read FCharts;
    property TrimTriangles:Integer read FTrimTriangles;
    property Planes:TFacadePlanes read FPlanes;
    property Mapping:TFacadePlanes read FMapping;
    property Rooms:TFacadePlanes read FRooms;
    property Draws:TFacadeDraws read FDraws;
  end;

{ Only a successfully projected ribbon panel has an opaque, complete
  backing. A curtain panel is the shell itself and must cast a shadow. }
function IsFacadeOverlay(Material:Single;const UV:TVector2):Boolean;inline;
function FacadeShadowTag(Material:Single;const UV:TVector2;Trim:Boolean):Single;inline;

implementation

uses CastleImages, CastleRenderOptions, Osm3dArchitecture, Osm3dLandmarkMesh;

const
  Edge = 12;  { extruded border, safe through the last sampled mip }
  MaxCharts = 128;
  TrimCell = 96;
type
  TChart = record
    Id:Int64;
    Layer,Bowed:Boolean;
    RoomGrid:TVector4;
    Normal,Tangent:TVector3;
    WallArea,WallSum,Distance,MinU,MaxU,MinV,MaxV,ScaleU,ScaleV:Single;
    X,Y,W,H,First,PaneCount,FrontCount,Batch:Integer;
  end;
  TCharts = array of TChart;
  TSample = record
    Depth:Single;
    Pixel:TFacadeTexel;
  end;
  TSamples = array of TSample;

var
  { All standard wall bays use the same normalized apertures as the
    close material. A single patch stands for any repetition count. }
  Bays:array[0..FacadeSheetPixels*FacadeSheetPixels-1] of TFacadeTexel;

function ByteUnit(X:Single):Byte;inline;
begin
  if X<=0 then Exit(0);
  if X>=1 then Exit(255);
  Result:=Round(X*255);
end;

function BayPixel(Style:Integer; X,Y:Single):TVector4;
const
  Width:array[0..9] of Single=(0.235,0.361,0.268,0.479,0.466,0.338,0.268,0.408,0.276,0.143);
  Bottom:array[0..9] of Single=(0.192,0.07,0.192,0.275,0.075,0.19,0.075,0.093,0.158,0.224);
  Top:array[0..9] of Single=(0.834,0.91,0.834,0.872,0.95,0.806,0.95,0.765,0.754,0.721);
  { Regular elevations. Two residential, office, glazed loggia,
    stairwell and lower office. }
  Across:array[10..15] of Single=(0.19238,0.17969,0.363,0.376,0.262,0.388);
  LoY:array[10..15] of Single=(0.22461,0.21094,0.212,0.205,0.151,0.113);
  HiY:array[10..15] of Single=(0.77734,0.78711,0.822,0.83,0.843,0.835);
var
  HW,Lo,Hi,Dx,G,Shade,Reveal,Frame,Arc:Single;
  Window,Stone,Recess,Trim,Shop:Boolean;
begin
  Dx:=Abs(X-0.5);
  if Style<10 then begin
    HW:=Width[Style];Lo:=Bottom[Style];Hi:=Top[Style];
    if Style in [1,9] then begin
      Arc:=Sqrt(Max(0.0,1.0-Sqr(Dx/HW)));
      if Style=1 then Hi:=0.63+0.28*Arc else Hi:=0.606+0.115*Arc;
    end;
  end else begin
    HW:=Across[Style];Lo:=LoY[Style];Hi:=HiY[Style];
  end;
  Stone:=Style in [0,1,2,5,7,8,9];
  Window:=(Dx<HW) and (Y>=Lo) and (Y<Hi);
  Trim:=(Dx<HW+0.046) and (Y>Lo-0.048) and (Y<Hi+0.046);
  Shop:=Style=7;
  Recess:=Dx<0.309;
  G:=0;Frame:=0;Shade:=1;Reveal:=1;
  if Window then begin
    G:=1;Shade:=0;
    if Style=9 then G:=0
    else if Shop then begin
      if Abs(Frac(3*X)-0.5)<0.054 then G:=0.14;
      if (Y>0.548) and (Y<0.579) then G:=G*0.22;
    end else if Style<>4 then begin
      if Dx<0.012 then G:=0.14;
      if (Y>0.649) and (Y<0.673) then G:=G*0.22;
      if (Style>=12) and (Abs(Dx-0.184)<0.009) then G:=G*0.18;
    end;
    if Stone or (Style>=10) then begin
      if Y>=Hi-0.099 then Reveal:=Reveal-0.31;
      if X<0.555-HW then Reveal:=Reveal-0.19;
    end;
    Frame:=(1-G)*Sqr(Reveal);
  end else if Style>=10 then begin
    if (Dx<HW+0.034) and (Y>=Lo-0.025) and (Y<Hi+0.025) then begin
      Frame:=1;Shade:=0;
    end else if Trim then Shade:=0.89;
    if (Dx<HW+0.031) and (Y<Lo-0.026) and (Y>Lo-0.074) then Shade:=Shade*0.82;
    if Style in [12,15] then begin
      if (Y>0.906) and (Y<0.961) then Shade:=Shade*0.81;
      if Dx>0.487 then Shade:=Shade*0.90;
    end else if Style=14 then begin
      if Dx<0.374 then Shade:=Shade*0.754;
    end else if Style=13 then begin
      if Dx<0.424 then Shade:=Shade*0.87;
    end;
  end else begin
    if Stone then begin
      if Trim then Shade:=Shade+0.155;
      if Style in [1,7,8,9] then begin
        if (Frac(7*Y)>0.015) and (Frac(7*Y)<0.087) then Shade:=Shade-0.205;
        if Y<0.115 then Shade:=Shade-0.128;
      end;
      if Shop and (Y>0.771) and (Y<0.928) and (Dx<HW) then Shade:=Shade-0.32;
      if Shop and (Y>0.907) and (Y<0.942) then Shade:=Shade+0.20;
      if (Style=8) and (Y>0.785) and (Y<0.822) and Trim then Shade:=Shade+0.12;
      if (Style=2) and Recess then Shade:=Shade-0.395;
      if (Y>0.935) and (Y<0.994) then Shade:=Shade-0.128;
      if Dx<HW then begin
        if (Y>=Lo-0.058) and (Y<Lo-0.009) then Shade:=Shade+0.177;
        if (Y>=Lo-0.13) and (Y<Lo-0.058) then Shade:=Shade-0.215;
      end;
    end else begin
      Shade:=0.81;
      if Dx<HW then Shade:=Shade+0.16;
      if (Y>0.935) and (Y<0.994) then Shade:=Shade-0.31;
      if (Style=6) and Recess then Shade:=Shade-0.30;
    end;
  end;
  Result:=Vector4(Sqr(Shade)*0.5,Frame,G,G*Reveal);
end;

procedure PrepareBays;
const Tile=FacadeCellPixels div 2; Samples=4;
var I,X,Y,X0,Y0,J,K,RedSum,GreenSum,BlueSum,AlphaSum:Integer; V:TVector4; P:TFacadeTexel;
    Cell:array[0..Tile*Tile-1] of TFacadeTexel;
begin
  for I:=0 to 15 do begin
    for Y:=0 to Tile-1 do for X:=0 to Tile-1 do begin
      V:=Vector4(0,0,0,0);
      for K:=0 to Samples-1 do for J:=0 to Samples-1 do
        V:=V+BayPixel(I,(X+(J+0.5)/Samples)/Tile,(Y+(K+0.5)/Samples)/Tile);
      V:=V*(1.0/(Samples*Samples));
      P.R:=ByteUnit(V.X);P.G:=ByteUnit(V.Y);P.B:=ByteUnit(V.Z);P.A:=ByteUnit(V.W);
      Cell[X+Y*Tile]:=P;
    end;
    X0:=(I mod 4)*FacadeCellPixels;
    Y0:=(I div 4)*FacadeCellPixels;
    { Row means occupy four columns outside the normal filter footprint.
      They stay separate through mip 2. A wall viewed nearly edge-on can
      lose its vertical mullions without losing whole storeys. }
    for Y:=0 to FacadeCellPixels-1 do begin
      K:=((Y+Tile div 2) mod Tile)*Tile;
      RedSum:=0;GreenSum:=0;BlueSum:=0;AlphaSum:=0;
      for X:=0 to Tile-1 do with Cell[K+X] do begin
        Inc(RedSum,R);Inc(GreenSum,G);Inc(BlueSum,B);Inc(AlphaSum,A);
      end;
      P.R:=(RedSum+Tile div 2) div Tile;
      P.G:=(GreenSum+Tile div 2) div Tile;
      P.B:=(BlueSum+Tile div 2) div Tile;
      P.A:=(AlphaSum+Tile div 2) div Tile;
      J:=(Y0+Y)*FacadeSheetPixels+X0;
      for X:=0 to 3 do Bays[J+X]:=P;
      for X:=4 to FacadeCellPixels-1 do Bays[J+X]:=Cell[K+(X+Tile div 2) mod Tile];
    end;
  end;
end;

function Project(const C:TChart; const P:TVector3):TVector3;inline;
begin
  Result.X:=(TVector3.DotProduct(P,C.Tangent)-C.MinU)*C.ScaleU;
  Result.Y:=(P.Y-C.MinV)*C.ScaleV;
  Result.Z:=TVector3.DotProduct(P,C.Normal)-C.Distance;
end;

function LinearByte(C:Integer):Byte;inline;
var X:Single;
begin
  X:=(C and 255)/255;
  { Cubic sRGB approximation used for positive, bounded input. }
  Result:=ByteUnit(X*(X*(X*0.305306011+0.682171111)+0.012522878));
end;

function SurfaceKind(const UV:TVector2):Integer;inline;
begin
  if IsArchitectureUV(UV) then
    Result:=Trunc((-UV.Y+ARCHITECTURE_UV_MARKER+0.25)/65536)
  else Result:=-1;
end;

function IsFacadeOverlay(Material:Single;const UV:TVector2):Boolean;inline;
begin
  Result:=(Material<0) and (SurfaceKind(UV)=ARCH_RIBBON);
end;

const FacadeReliefFinish = 173;  { plain coloured TPlacedMesh faces }

function DecodeGrid(const UV:TVector2):Integer;inline;
begin
  Result:=Round(ARCHITECTURE_UV_MARKER-UV.Y);
end;

{ Keep the existing RTX surface layout. Colour alpha is unused for plain
  architectural pigments. Within one tile a negative chart number names
  the receiver, and the same number minus FacadeTrimKey names its trim. }
function FacadeShadowTag(Material:Single;const UV:TVector2;Trim:Boolean):Single;inline;
begin
  Result:=0;
  if (Material>=0) or (Material< -FacadePlaneCount) then Exit;
  if Trim then begin
    if DecodeGrid(UV)=FacadeReliefFinish then Result:=Material-FacadeTrimKey;
  end else if (SurfaceKind(UV)=ARCH_CURTAIN) or (DecodeGrid(UV)=FacadeReliefFinish) then
    { On a loggia the opaque backing receives the texture. A projecting
      return of the same chart must not cast a second stripe over it. }
    Result:=Material;
end;

{$I Osm3dFacadeLayers.inc}

type
  TBayPaint = record
    Origin,Du,Dv:TVector2;
    Offset:Integer;
  end;

function PanelGrid(const UV:TVector2):TVector2;inline;
var Code:Integer;
begin
  Code:=DecodeGrid(UV);
  Result.X:=((Code shr 14) and 1)*(Code and 127);
  Result.Y:=((Code shr 15) and 1)*((Code shr 7) and 127);
end;

function BayCoat(const Pigment:TFacadeTexel; const Grid:TBayPaint;
  U,V:Single):TFacadeTexel;inline;
const Tile=FacadeCellPixels div 2;
var I,J:Integer; P:TFacadeTexel;
begin
  I:=Floor(Tile*(Grid.Origin.X+U*Grid.Du.X+V*Grid.Dv.X)) and (Tile-1);
  J:=Floor(Tile*(Grid.Origin.Y+U*Grid.Du.Y+V*Grid.Dv.Y)) and (Tile-1);
  P:=Bays[Grid.Offset+I+J*FacadeSheetPixels];
  { Same linear frame colour (.29, .335, .37 sRGB) and coverage as
    bldDistantPanel. Preserve the glass mask for live sky and room light. }
  Result.R:=Min(255,(2*Pigment.R*P.R+17*P.G+127) div 255);
  Result.G:=Min(255,(2*Pigment.G*P.R+23*P.G+127) div 255);
  Result.B:=Min(255,(2*Pigment.B*P.R+29*P.G+127) div 255);
  Result.A:=P.B;
end;

{ Conservative bounds followed by exact centre tests on a 2x2 subgrid.
  Frames are often only 45 mm wide. Integrate linear reflectance, not sRGB,
  so a light mullion survives between two dark fragments. }
procedure RasterTriangle(var Buffer:TSamples; W,H:Integer; const A,B,C:TVector3;
  const Paint:TFacadeTexel; const Grid:TBayPaint);
var
  X0,X1,Y0,Y1,I,J,K:Integer;
  DX,DY,EX,EY,InvDet,U,V,U0,V0,Z:Single;
begin
  DX:=B.X-A.X;DY:=B.Y-A.Y;EX:=C.X-A.X;EY:=C.Y-A.Y;
  InvDet:=DX*EY-DY*EX;
  if Abs(InvDet)<0.00001 then Exit;
  InvDet:=1/InvDet;
  X0:=Max(0,Ceil(2*Min(A.X,Min(B.X,C.X))-0.5));
  X1:=Min(W-1,Floor(2*Max(A.X,Max(B.X,C.X))-0.5));
  Y0:=Max(0,Ceil(2*Min(A.Y,Min(B.Y,C.Y))-0.5));
  Y1:=Min(H-1,Floor(2*Max(A.Y,Max(B.Y,C.Y))-0.5));
  if (X0>X1) or (Y0>Y1) then Exit;
  U0:=(0.5*X0+0.25-A.X)*EY;
  V0:=(0.5*X0+0.25-A.X)*DY;
  for J:=Y0 to Y1 do begin
    U:=(U0-(0.5*J+0.25-A.Y)*EX)*InvDet;
    V:=((0.5*J+0.25-A.Y)*DX-V0)*InvDet;
    K:=J*W+X0;
    for I:=X0 to X1 do begin
      if (U>=-0.0001) and (V>=-0.0001) and (U+V<=1.0001) then begin
        Z:=1+A.Z+U*(B.Z-A.Z)+V*(C.Z-A.Z);
        if Z>Buffer[K].Depth then begin
          Buffer[K].Depth:=Z;
          if Grid.Offset<0 then Buffer[K].Pixel:=Paint
          else Buffer[K].Pixel:=BayCoat(Paint,Grid,U,V);
        end;
      end;
      U:=U+0.5*EY*InvDet;V:=V-0.5*DY*InvDet;Inc(K);
    end;
  end;
end;

function PackChart(var C:TChart; var Skyline:array of Integer;
  const PixelsPerMetre:Integer):Boolean;
const UnitSize=8;
var I,J,Width,Height,Top,BestX,Best:Integer;
begin
  Result:=False;
  C.W:=Ceil((C.MaxU-C.MinU)*PixelsPerMetre);
  C.H:=Ceil((C.MaxV-C.MinV)*PixelsPerMetre);
  Width:=(C.W+2*Edge+UnitSize-1) div UnitSize;
  Height:=(C.H+2*Edge+UnitSize-1) div UnitSize;
  BestX:=-1;Best:=Length(Skyline)+1;
  for I:=0 to Length(Skyline)-Width do begin
    Top:=0;
    for J:=I to I+Width-1 do begin
      Top:=Max(Top,Skyline[J]);
      if Top>=Best then Break;
    end;
    if (Top<Best) and (Top+Height<=Length(Skyline)) then begin
      Best:=Top;BestX:=I;
      if Best=0 then Break;
    end;
  end;
  if BestX<0 then Exit;
  for J:=BestX to BestX+Width-1 do Skyline[J]:=Best+Height;
  C.X:=BestX*UnitSize+Edge;C.Y:=Best*UnitSize+Edge;
  C.ScaleU:=C.W/(C.MaxU-C.MinU);C.ScaleV:=C.H/(C.MaxV-C.MinV);
  Result:=True;
end;

function PaintChart(const C:TChart; Mesh:TGroundCompositeMesh;
  const Next:array of Integer; var Pixels:TFacadeTexels; Size:Integer):Boolean;
var
  Samples:TSamples;
  I,J,T,V,RGB,Pitch,X,Y,Pos,Count:Integer;
  Paint,Under:TFacadeTexel;
  Grid:TBayPaint;
  Style:Integer;
  Angle:Single;
  UV:TVector2;
  Covered:Integer;
  A,B,E:TVector3;
  Sum:array[0..3] of Integer;
begin
  Result:=False;
  Pitch:=C.W*2;
  if C.Layer then Angle:=0.88 else Angle:=0.994;
  SetLength(Samples,Pitch*C.H*2);
  T:=C.First;
  while T>=0 do begin
    V:=Mesh.Indices[T*3];
    if TVector3.DotProduct(C.Normal,Mesh.NormalOf(V))>Angle then begin
      UV:=Mesh.UVOf(V);
      if SurfaceKind(UV)=1 then begin
        Paint.R:=0;Paint.G:=0;Paint.B:=0;Paint.A:=255;
      end else begin
        RGB:=Trunc(UV.X+0.25);
        Paint.R:=LinearByte(RGB shr 16);
        Paint.G:=LinearByte(RGB shr 8);
        Paint.B:=LinearByte(RGB);
        Paint.A:=0;
      end;
      A:=Project(C,Mesh.PositionOf(V));
      B:=Project(C,Mesh.PositionOf(Mesh.Indices[T*3+1]));
      E:=Project(C,Mesh.PositionOf(Mesh.Indices[T*3+2]));
      Grid.Offset:=-1;
      if C.Layer then begin
        { Allow for a concave bow on the back of a curved wing. }
        A.Z:=A.Z+128;B.Z:=B.Z+128;E.Z:=E.Z+128;
        Style:=SurfaceKind(UV);
        if Style in [ARCH_RIBBON,ARCH_CURTAIN,ARCH_RESIDENTIAL] then begin
          Dec(Style,ARCH_STONE);
          Grid.Offset:=((Style mod 4)*4+1)*(FacadeCellPixels div 4)+
            ((Style div 4)*4+1)*(FacadeCellPixels div 4)*FacadeSheetPixels;
          Grid.Origin:=PanelGrid(UV);
          Grid.Du:=PanelGrid(Mesh.UVOf(Mesh.Indices[T*3+1]))-Grid.Origin;
          Grid.Dv:=PanelGrid(Mesh.UVOf(Mesh.Indices[T*3+2]))-Grid.Origin;
        end;
      end;
      RasterTriangle(Samples,Pitch,C.H*2,A,B,E,Paint,Grid);
    end;
    T:=Next[T];
  end;
  { Separate gutters on all sides keep neighbouring houses out of the
    bilinear and trilinear footprints. Tiny coverage gaps around nonplanar
    edges are normalized locally instead of introducing black pixels. }
  Covered:=0;
  for Y:=0 to C.H-1 do for X:=0 to C.W-1 do begin
    FillChar(Sum,SizeOf(Sum),0);
    Count:=0;
    Pos:=2*(Y*Pitch+X);
    for J:=0 to 1 do for I:=Pos+J*Pitch to Pos+J*Pitch+1 do
      if Samples[I].Depth>0 then begin
        Paint:=Samples[I].Pixel;
        Inc(Sum[0],Paint.R);Inc(Sum[1],Paint.G);
        Inc(Sum[2],Paint.B);Inc(Sum[3],Paint.A);
        Inc(Count);
      end;
    if Count>0 then begin
      Under.R:=(Sum[0]+Count div 2) div Count;
      Under.G:=(Sum[1]+Count div 2) div Count;
      Under.B:=(Sum[2]+Count div 2) div Count;
      Under.A:=(Sum[3]+Count div 2) div Count;
      Inc(Covered);
    end else begin
      Under.R:=116;Under.G:=106;Under.B:=90;Under.A:=0;
    end;
    Pixels[(C.Y+Y)*Size+C.X+X]:=Under;
  end;
  if Covered<C.W*C.H div 3 then Exit;
  for Y:=0 to C.H-1 do begin
    Pos:=(C.Y+Y)*Size+C.X;
    for X:=1 to Edge do begin
      Pixels[Pos-X]:=Pixels[Pos];
      Pixels[Pos+C.W-1+X]:=Pixels[Pos+C.W-1];
    end;
  end;
  for Y:=1 to Edge do begin
    Pos:=C.Y*Size+C.X-Edge;
    Move(Pixels[Pos],Pixels[Pos-Y*Size],(C.W+2*Edge)*SizeOf(Under));
    Inc(Pos,(C.H-1)*Size);
    Move(Pixels[Pos],Pixels[Pos+Y*Size],(C.W+2*Edge)*SizeOf(Under));
  end;
  Result:=True;
end;

constructor TFacadeBake.Create(Mesh:TGroundCompositeMesh;
  const Source:array of Single; HasGlass:Boolean;const Cells:TFacadeCells; HasPanels:Boolean);
var
  Items:TCharts;
  Layers:TLayerStrips;
  Next,Owner,Location,Skyline,CellX,CellZ:TFacadeCells;
  I,J,K,T,V,Kind,ChartCount,BatchCount,PPM,Budget,Best:Integer;
  P,Q,R,N:TVector3;
  D,MinU,MaxU,MinV,MaxV,MinD,MaxD,Depth,Error,Nearest,PixelArea:Single;
  UV:TVector2;
  Id:Int64;
  Mapped:Boolean;

  procedure CollectPlanes;
  var I,T,A,B,C,J:Integer; P,Q,R,N:TVector3; D,Span:Single; Key:Int64;
  begin
    SetLength(Items,MaxCharts);
    for T:=0 to Mesh.TriangleCount-1 do begin
      A:=Mesh.Indices[T*3];
      if SurfaceKind(Mesh.UVOf(A))<>1 then Continue;
      Key:=Mesh.OsmIdOf(A);
      if (Key=0) or (Abs(Mesh.NormalOf(A).Y)>0.05) then Continue;
      B:=Mesh.Indices[T*3+1]; C:=Mesh.Indices[T*3+2];
      P:=Mesh.PositionOf(A);Q:=Mesh.PositionOf(B);R:=Mesh.PositionOf(C);
      N:=TVector3.CrossProduct(Q-P,R-P);N.Y:=0;
      if N.LengthSqr<0.0001 then Continue;
      N:=N.Normalize;
      if TVector3.DotProduct(N,Mesh.NormalOf(A))<0 then N:=-N;
      J:=-1;
      for I:=0 to ChartCount-1 do
        if (Items[I].Id=Key) and (TVector3.DotProduct(N,Items[I].Normal)>0.99997) and
           (Abs(TVector3.DotProduct(P,Items[I].Normal)-Items[I].Distance)<0.075) then begin
          J:=I;Break;
        end;
      if J<0 then begin
        if ChartCount=MaxCharts then Continue;
        J:=ChartCount; Inc(ChartCount);
        Items[J].Id:=Key;
        Items[J].Normal:=N;
        Items[J].Tangent:=Vector3(N.Z,0,-N.X);
        Items[J].Distance:=TVector3.DotProduct(P,N);
        Items[J].MinU:=1e30;Items[J].MinV:=1e30;
        Items[J].MaxU:=-1e30;Items[J].MaxV:=-1e30;
        Items[J].First:=-1;
      end;
      with Items[J] do begin
        for I:=0 to 2 do begin
          P:=Mesh.PositionOf(Mesh.Indices[T*3+I]);
          D:=TVector3.DotProduct(P,Tangent);
          MinU:=Min(MinU,D);MaxU:=Max(MaxU,D);
          MinV:=Min(MinV,P.Y);MaxV:=Max(MaxV,P.Y);
        end;
        Inc(PaneCount);
      end;
    end;
    J:=0;
    for I:=0 to ChartCount-1 do with Items[I] do begin
      Span:=Max(MaxU-MinU,MaxV-MinV);
      if (PaneCount<6) or (Span>180) or (MaxU-MinU<1) or (MaxV-MinV<1) then Continue;
      Items[J]:=Items[I];Inc(J);
    end;
    ChartCount:=J;
    SetLength(Items,J);
  end;

  procedure Bounds(const C:TChart);
  var A,B,E:Single;
  begin
    A:=TVector3.DotProduct(P,C.Tangent);
    B:=TVector3.DotProduct(Q,C.Tangent);
    E:=TVector3.DotProduct(R,C.Tangent);
    MinU:=Min(A,Min(B,E));MaxU:=Max(A,Max(B,E));
    MinV:=Min(P.Y,Min(Q.Y,R.Y));MaxV:=Max(P.Y,Max(Q.Y,R.Y));
    A:=TVector3.DotProduct(P,C.Normal)-C.Distance;
    B:=TVector3.DotProduct(Q,C.Normal)-C.Distance;
    E:=TVector3.DotProduct(R,C.Normal)-C.Distance;
    MinD:=Min(A,Min(B,E));MaxD:=Max(A,Max(B,E));
  end;

  procedure ReadTriangle(T:Integer);
  begin
    V:=Mesh.Indices[T*3];
    P:=Mesh.PositionOf(V);
    Q:=Mesh.PositionOf(Mesh.Indices[T*3+1]);
    R:=Mesh.PositionOf(Mesh.Indices[T*3+2]);
    UV:=Mesh.UVOf(V);
    Kind:=SurfaceKind(UV);
    N:=Mesh.NormalOf(V);
  end;

  function IsFrame:Boolean;inline;
  begin
    { Exact, unlit recipe finish of EmitOpening. Never strip a door,
      an awning, a non-planar wall or a panel on an unrelated building. }
    Result:=(Kind=0) and (Abs(UV.Y-ARCHITECTURE_UV_MARKER+166)<0.5);
  end;

  procedure Enlarge(var C:TChart);
  var U0,U1,V0,V1:Single; T:Integer;
  begin
    U0:=C.MinU;U1:=C.MaxU;V0:=C.MinV;V1:=C.MaxV;
    T:=C.First;
    while T>=0 do begin
      ReadTriangle(T);
      if (Kind<>1) and not IsFrame and (TVector3.DotProduct(C.Normal,N)>0.999) then begin
        D:=TVector3.CrossProduct(Q-P,R-P).Length;
        C.WallArea:=C.WallArea+D;
        C.WallSum:=C.WallSum+D*TVector3.DotProduct(C.Normal,P);
      end;
      Bounds(C);
      U0:=Min(MinU,U0);U1:=Max(MaxU,U1);V0:=Min(MinV,V0);V1:=Max(MaxV,V1);
      T:=Next[T];
    end;
    C.MinU:=U0;C.MaxU:=U1;C.MinV:=V0;C.MaxV:=V1;
  end;

  function TrimBatch(const C:TChart):Integer;
  var Mid:TVector3; X,Z,J:Integer;
  begin
    with C do Mid:=Normal*Distance+Tangent*((MinU+MaxU)*0.5);
    X:=Floor(Mid.X/TrimCell);Z:=Floor(Mid.Z/TrimCell);
    J:=0;
    while (J<BatchCount-1) and ((CellX[J]<>X) or (CellZ[J]<>Z)) do Inc(J);
    if J=BatchCount-1 then begin
      CellX[J]:=X;CellZ[J]:=Z;Inc(BatchCount);
    end;
    Result:=J+1;
  end;

  function FitLayer(var C:TChart; var Line:array of Integer; Scale:Integer):Boolean;
  begin
    repeat
      Result:=PackChart(C,Line,Scale);
      Dec(Scale);
    until Result or (Scale<2);
  end;

  { Try placements on a copy of the skyline, without painting pixels.
    A greedy first wall can otherwise leave no space for an identical
    fourth wall, especially beside the 256-square patch on mobile. }
  procedure PlanLayers(out Order:TFacadeCells; out Scale:Integer);
  var I,J,K,L,Score,Best,Placed:Integer;
      Trial:TChart;
      Line:TFacadeCells;
  begin
    SetLength(Order,Length(Layers));
    for I:=0 to High(Layers) do begin
      J:=I;
      while (J>0) and (Layers[Order[J-1]].Priority<Layers[I].Priority) do begin
        Order[J]:=Order[J-1];Dec(J);
      end;
      Order[J]:=I;
    end;
    SetLength(Line,Length(Skyline));
    Best:=-1;
    Scale:=2;
    for K:=5 downto 2 do begin
      Move(Skyline[0],Line[0],Length(Line)*SizeOf(Integer));
      Placed:=FCharts;Score:=0;
      for L:=0 to High(Order) do begin
        I:=Order[L];
        Trial:=Layers[I].Chart;
        if not FitLayer(Trial,Line,K) then Continue;
        Inc(Score,Layers[I].Priority);
        Inc(Placed);
        if Placed>=FacadePlaneCount then Break;
      end;
      if Score>Best then begin Best:=Score;Scale:=K end;
    end;
  end;

  procedure BakeLayers;
  var I,J,F,T,L,Scale:Integer;
      Tag:Single;
      Order:TFacadeCells;
  begin
    if (Length(Layers)=0) or (FCharts>=FacadePlaneCount) then Exit;
    PlanLayers(Order,Scale);
    for L:=0 to High(Order) do begin
      if FCharts>=FacadePlaneCount then Break;
      I:=Order[L];
      with Layers[I] do begin
        { Do not retire a single triangle unless the complete strip has
          been packed, rasterized and assigned to its permanent receiver. }
        for J:=0 to Count-1 do begin
          T:=Faces[J].Tri;
          if (Location[T]<>0) and (not Faces[J].Trim or (Owner[T]=0)) then begin
            Chart.First:=-1;Break;
          end;
          Next[T]:=Chart.First;Chart.First:=T;
        end;
        if Chart.First<0 then Continue;
        if not FitLayer(Chart,Skyline,Scale) then Continue;
        if not PaintChart(Chart,Mesh,Next,FPixels,FSize) then Continue;
        with Chart do begin
          { Keep the lighting lattice independent of gutters, texture
            resolution and skyline placement. Both LODs address one room. }
          FRooms[FCharts]:=RoomGrid;
          Tag:=1;
          if Bowed then Tag:=-Tag;
          FPlanes[FCharts]:=Vector4(Normal.X,Normal.Z,Distance,Tag);
          FMapping[FCharts]:=Vector4(ScaleU,ScaleV,X-MinU*ScaleU,Y-MinV*ScaleV);
        end;
        Inc(FCharts);
        Chart.Batch:=TrimBatch(Chart);
        for F:=0 to Count-1 do begin
          T:=Faces[F].Tri;
          if Location[T]<>0 then Continue;
          Location[T]:=FCharts;
          if Faces[F].Trim then begin
            Owner[T]:=Chart.Batch;
            Inc(FTrimTriangles);
          end;
        end;
      end;
    end;
  end;

  procedure CopyBays;
  var I:Integer;
  begin
    SetLength(FPixels,FSize*FSize);
    for I:=0 to FacadeSheetPixels-1 do
      Move(Bays[I*FacadeSheetPixels],FPixels[I*FSize],FacadeSheetPixels*SizeOf(TFacadeTexel));
  end;

begin
  inherited Create;
  FSize:=FacadeSheetPixels;
  if (Mesh=nil) or (Mesh.VertexCount=0) or (Length(Source)<>4*Mesh.VertexCount) then begin
    CopyBays;Exit;
  end;
  ChartCount:=0;BatchCount:=1;
  if HasGlass then CollectPlanes;
  if HasPanels then CollectLayers(Mesh,Layers,Next);
  if (ChartCount=0) and (Length(Layers)=0) then CopyBays
  else begin
    SetLength(Next,Mesh.TriangleCount);
    SetLength(Owner,Mesh.TriangleCount);
    SetLength(Location,Mesh.TriangleCount);
    SetLength(CellX,FacadePlaneCount);SetLength(CellZ,FacadePlaneCount);
    if ChartCount>0 then for T:=0 to Mesh.TriangleCount-1 do begin
      V:=Mesh.Indices[T*3];
      Kind:=SurfaceKind(Mesh.UVOf(V));
      if not ((Kind=0) or (Kind=1) or (Kind=3)) then Continue;
      Id:=Mesh.OsmIdOf(V);
      Best:=-1; Nearest:=1e30;
      for I:=0 to ChartCount-1 do if Items[I].Id=Id then begin
        ReadTriangle(T);
        Bounds(Items[I]);
        if (MinD< -0.10) or (MaxD>0.44) then Continue;
        D:=TVector3.DotProduct(N,Items[I].Normal);
        if (D<0.994) and not IsFrame then Continue;
        if IsFrame then begin
          if (MinU<Items[I].MinU-0.32) or (MaxU>Items[I].MaxU+0.32) or
             (MinV<Items[I].MinV-0.32) or (MaxV>Items[I].MaxV+0.32) then Continue;
        end else if (MinU<Items[I].MinU-6) or (MaxU>Items[I].MaxU+6) or
                    (MinV<Items[I].MinV-8) or (MaxV>Items[I].MaxV+8) then Continue;
        Error:=Abs((MinD+MaxD)*0.5);
        if Error<Nearest then begin Best:=I; Nearest:=Error end;
      end;
      if Best<0 then Continue;
      Next[T]:=Items[Best].First;
      Items[Best].First:=T;
      if (Kind<>1) and not IsFrame then Inc(Items[Best].FrontCount);
    end;
    PixelArea:=Sqr(Single(FacadeSheetPixels));
    for I:=0 to ChartCount-1 do begin
      Enlarge(Items[I]);
      with Items[I] do if FrontCount>0 then
        PixelArea:=PixelArea+((MaxU-MinU)*12+2*Edge)*((MaxV-MinV)*12+2*Edge);
    end;
    { Reserve nominal three-texel-per-metre coverage for grid panels.
      The packing pass will use any spare space for more detail. }
    for I:=0 to High(Layers) do with Layers[I].Chart do
      PixelArea:=PixelArea+((MaxU-MinU)*3+2*Edge)*((MaxV-MinV)*3+2*Edge);
    while (FSize<FacadeMaxPixels) and (PixelArea>0.65*Sqr(FSize)) do FSize:=FSize*2;
    Budget:=EnsureRange(Floor(12*Sqrt(0.64*Sqr(FSize)/Max(PixelArea,1.0))),4,12);
    CopyBays;
    SetLength(Skyline,FSize div 8);
    for I:=0 to FacadeSheetPixels div 8-1 do Skyline[I]:=FacadeSheetPixels div 8;
    { Spend the budget on high-triangle walls first. Overflow uses the
      unmodified material and full geometry, even in a dense city centre. }
    for K:=0 to ChartCount-1 do begin
      Best:=-1;
      for J:=0 to ChartCount-1 do
        if (Items[J].FrontCount>0) and ((Best<0) or (Items[J].PaneCount>Items[Best].PaneCount)) then Best:=J;
      if (Best<0) or (FCharts=FacadePlaneCount) then Break;
      I:=Best;
      Items[I].FrontCount:=0;
      PPM:=Budget;
      repeat
        Mapped:=PackChart(Items[I],Skyline,PPM);
        Dec(PPM);
      until Mapped or (PPM<4);
      if not Mapped then Continue;
      if not PaintChart(Items[I],Mesh,Next,FPixels,FSize) then Continue;
      with Items[I] do begin
        if WallArea<0.01 then Continue;
        FPlanes[FCharts]:=Vector4(Normal.X,Normal.Z,WallSum/WallArea,0);
        FMapping[FCharts]:=Vector4(ScaleU,ScaleV,X-MinU*ScaleU,Y-MinV*ScaleV);
      end;
      Inc(FCharts);
      Items[I].Batch:=TrimBatch(Items[I]);
      T:=Items[I].First;
      while T>=0 do begin
        ReadTriangle(T);
        Bounds(Items[I]);
        Depth:=MaxD-MinD;
        { A return runs from recessed glass all the way to the opening.
          Keep these sides in the shell, also for oblique views and shadows. }
        if IsFrame and not ((Depth>0.085) and (MinD<0.075) and (MaxD>0.10)) then begin
          Owner[T]:=Items[I].Batch;
          Inc(FTrimTriangles);
        end;
        { Store the plane on the triangle. A return can share vertices
          with a different wall or a nearby opening. }
        Location[T]:=FCharts;
        T:=Next[T];
      end;
    end;
    BakeLayers;
  end;
  PackGeometry(Mesh,Source,Owner,Location,BatchCount,Cells);
end;

procedure TFacadeBake.PackGeometry(Mesh:TGroundCompositeMesh; const Source:array of Single;
  const Batch,Location:array of Integer; Count:Integer;
      const Cells:TFacadeCells);
type
  TVertexUse=record
    Group,Index:Integer;
  end;
var
  Remap:array of TVertexUse;
  VCount,ICount,WriteOffset:array of Integer;
  I,K,T,B,V,A,J,Chart,Key,Cell,Total:Integer;
  P:TVector3;
  U:TVector2;
begin
  FSpatial:=Length(Cells)=Mesh.VertexCount;
  if FSpatial then SetLength(WriteOffset,128*128);
  SetLength(FDraws,Count);
  SetLength(VCount,Count);SetLength(ICount,Count);
  SetLength(Remap,Mesh.VertexCount);
  { A cut face can share vertices with the base. Count exactly, allowing
    duplication at a batch boundary. Never modify the source tile. }
  for T:=0 to Mesh.TriangleCount-1 do begin
    if Length(Batch)=0 then begin B:=0;Chart:=0 end
    else begin B:=Batch[T];Chart:=Location[T] end;
    Key:=Chart*Count+B+1;
    Inc(ICount[B],4);
    if FSpatial and (B=0) then Inc(WriteOffset[Cells[Mesh.Indices[T*3]]],4);
    for J:=0 to 2 do begin
      V:=Mesh.Indices[T*3+J];
      if Remap[V].Group<>Key then begin
        Remap[V].Group:=Key;Inc(VCount[B]);
      end;
    end;
  end;
  { Stable counting sort of the index stream only. Whole houses stay
    together. Keep the artist's surface order inside every building.
    The original arrays, obstacle grid and contact queries retain their IDs. }
  { Boundaries between nonempty cells let the renderer submit closer
    opaque houses first in one multi-draw. Keep every house intact. }
  Total:=0;J:=0;
  if FSpatial then SetLength(FGroupEnds,Length(WriteOffset));
  for I:=0 to High(WriteOffset) do begin
    K:=WriteOffset[I];WriteOffset[I]:=Total;Inc(Total,K);
    if K>0 then begin FGroupEnds[J]:=Total div 4;Inc(J) end;
  end;
  SetLength(FGroupEnds,J);
  for I:=0 to Count-1 do with FDraws[I] do begin
    SetLength(Points,VCount[I]);SetLength(Normals,VCount[I]);
    SetLength(Indices,ICount[I]);SetLength(Material,VCount[I]);
    SetLength(UV,VCount[I]*2);SetLength(Info,VCount[I]*4);
    VCount[I]:=0;ICount[I]:=0;
    LowPoint:=Vector3(1e30,1e30,1e30);HighPoint:=-LowPoint;
  end;
  FillChar(Remap[0],Length(Remap)*SizeOf(TVertexUse),0);
  for T:=0 to Mesh.TriangleCount-1 do begin
    if Length(Batch)=0 then begin B:=0;Chart:=0 end
    else begin B:=Batch[T];Chart:=Location[T] end;
    Key:=Chart*Count+B+1;
    with FDraws[B] do begin
      if FSpatial and (B=0) then begin
        Cell:=Cells[Mesh.Indices[T*3]];
        K:=WriteOffset[Cell];Inc(WriteOffset[Cell],4);
      end else begin
        K:=ICount[B];Inc(ICount[B],4);
      end;
      for J:=0 to 2 do begin
        V:=Mesh.Indices[T*3+J];
        if Remap[V].Group<>Key then begin
          A:=VCount[B];Inc(VCount[B]);
          Remap[V].Group:=Key;Remap[V].Index:=A;
          P:=Mesh.PositionOf(V);Points[A]:=P;
          Normals[A]:=Mesh.NormalOf(V);
          for I:=0 to 2 do begin
            LowPoint.Data[I]:=Min(LowPoint.Data[I],P.Data[I]);
            HighPoint.Data[I]:=Max(HighPoint.Data[I],P.Data[I]);
          end;
          { RGB24 is in bldUV. The otherwise unused palette slot can
            identify a projected wall without widening every vertex. }
          if Chart>0 then Material[A]:=-Chart
          else Material[A]:=Mesh.MatIdOf(V);
          U:=Mesh.UVOf(V);UV[A*2]:=U.X;UV[A*2+1]:=U.Y;
          Move(Source[V*4],Info[A*4],4*SizeOf(Single));
        end else A:=Remap[V].Index;
        Indices[K+J]:=A;
      end;
      Indices[K+3]:=-1;
    end;
  end;
end;

function TFacadeBake.Texture:TPixelTextureNode;
var Image:TRGBAlphaImage; Props:TTexturePropertiesNode;
begin
  Image:=TRGBAlphaImage.Create(FSize,FSize);
  Move(FPixels[0],Image.RawPixels^,Length(FPixels)*SizeOf(TFacadeTexel));
  Result:=TPixelTextureNode.Create;
  Result.FdImage.Value:=Image;
  Result.RepeatS:=False;Result.RepeatT:=False;
  Props:=TTexturePropertiesNode.Create;
  Props.MagnificationFilter:=magLinear;
  Props.MinificationFilter:=minLinearMipmapLinear;
  Props.AnisotropicDegree:=4;
  Result.TextureProperties:=Props;
end;

function TFacadeBake.Geometry(const Index:Integer; KeepUV:Boolean):TIndexedFaceSetNode;
var
  Positions:TCoordinateNode;Norm:TNormalNode;Tex:TTextureCoordinateNode;
  Extra:TStaticFloatArray;
  S:TFacadeDraw;
  procedure Attribute(const Name:string; Components:Integer; var Values:TStaticFloatArray);
  var Attr:TFloatVertexAttributeNode;
  begin
    Attr:=TFloatVertexAttributeNode.Create;
    Attr.NameField:=Name;Attr.NumComponents:=Components;
    ConsumeStaticField(Attr.FdValue,Values);
    Result.FdAttrib.Add(Attr);
  end;
begin
  Result:=nil;
  if (Index<0) or (Index>=Length(FDraws)) or (Length(FDraws[Index].Indices)=0) then Exit;
  { Fields take the numeric buffers of the private, unpublished tile.
    No Castle nodes or OpenGL calls on the tile worker. }
  S:=FDraws[Index];
  Result:=TIndexedFaceSetNode.Create;
  if FSpatial and (Index=0) then begin
    Result.MetadataBoolean['castle.staticIndexRangeCulling']:=True;
    Result.MetadataDouble['castle.staticIndexRangePadding']:=0.20;
    if Length(FGroupEnds)>1 then begin
      Result.MetadataInteger['castle.opaqueGroupEnds']:=FGroupEnds[0];
      TMetadataIntegerNode(Result.FindMetadata('castle.opaqueGroupEnds')).FdValue.Send(FGroupEnds);
    end;
  end;
  Positions:=TCoordinateNode.Create;
  ConsumeStaticField(Positions.FdPoint,S.Points);
  Result.Coord:=Positions;
  if not StaticNormalAliasAvailable then begin
    SetLength(Extra,Length(S.Normals)*3);
    Move(S.Normals[0],Extra[0],Length(Extra)*SizeOf(Single));
  end;
  Norm:=TNormalNode.Create;
  ConsumeStaticField(Norm.FdVector,S.Normals);
  Result.Normal:=Norm;Result.NormalPerVertex:=True;
  Result.Solid:=True;
  if KeepUV then begin
    Tex:=TTextureCoordinateNode.Create;
    SetLength(S.Coordinates,Length(S.UV) div 2);
    Move(S.UV[0],S.Coordinates[0],Length(S.UV)*SizeOf(Single));
    ConsumeStaticField(Tex.FdPoint,S.Coordinates);
    Result.TexCoord:=Tex;
  end;
  ConsumeStaticField(Result.FdCoordIndex,S.Indices);
  Attribute('materialId',1,S.Material);
  Attribute('bldUV',2,S.UV);
  if StaticNormalAliasAvailable then SetStaticNormalAlias(Result,'bldNormal')
  else Attribute('bldNormal',3,Extra);
  Attribute('bldInfo',4,S.Info);
  if Index=0 then begin
    Result.MetadataBoolean['castle.spatialIndexStream']:=True;
    Result.MetadataDouble['castle.staticIndexRangePadding']:=0.25;
  end;
end;

initialization
  PrepareBays;
end.

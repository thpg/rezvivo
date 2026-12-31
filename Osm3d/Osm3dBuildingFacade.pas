unit Osm3dBuildingFacade;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}
{$Q-}{$R-}

interface

uses SysUtils, Math, FGL, CastleVectors, X3DNodes,
  Osm3dGroundComposite, Osm3dStaticGeometry, Osm3dGpuGround, Osm3dFacadeLayout, Osm3dArchitecture,
  Osm3dGeomMesh, Osm3dArchitectureAtlas, Osm3dServiceWall, Osm3dFacadeBake;

const
  { bldInfo.z has the 16-bit house identity, 5-bit tint slot and
    1 additional bit. On regular walls it selects office glazing.
    On an untextured service roof it selects a sheet-metal cover. }
  BUILDING_USE_BIT = 2097152;
  BUILDING_DETAIL_MAX_TRIANGLES = 65536;
  BUILDING_DETAIL_PER_HOUSE = 960;
  { Distance fading remains per component at 45..70 m. Coarser static buckets
    limit CGE LOD traversal, including the four world-shadow passes. }
  BUILDING_DETAIL_CELL = 512.0;
  BUILDING_DETAIL_NEAR = 45.0;
  BUILDING_DETAIL_FAR = 70.0;
  { Existing detail color.w stream: signed roughness within [-1,1]
    (negative for lamps), a mouth with normalized UV in color.rg,
    or the drain tag plus metres from the outlet.
    The shader applies the same material along a whole compact drain. }
  BUILDING_DETAIL_GUARD = 1.125; { metres along panel, height, stable paint group }
  BUILDING_DETAIL_STEP = 1.25; { Tread-local metres, distance from lip and half width in RGB }
  BUILDING_DETAIL_GATE = 1.375; { local metres and packed panel finish }
  BUILDING_DETAIL_DRAIN_MOUTH = 1.5;
  BUILDING_DETAIL_DRAIN = 2.0;

type
  TBuildingFloats = array of Single;
  TBuildingDetailVertex = record
    Position, Normal, Anchor: TVector3;
    Color: TVector3;
    Roughness: Single;
  end;
  TBuildingDetailVertices = array of TBuildingDetailVertex;
  TBuildingDetailIndices = array of LongInt;
  TBuildingDetailSpan = record
    FirstVertex,VertexCount,FirstIndex,IndexCount:Integer;
    Center:TVector3;
    Permanent:Boolean;
  end;
  TBuildingFacadeFrame = record
    Origin, U, V, Normal: TVector3;
    MinUV, MaxUV: TVector2;
    Area: Double;
    House, Material: Integer;
    Authored:Integer; { layout index, -1 = automatic }
    Seed: Single;
    Entrance, RaisedLens: Boolean;
    Frontage:Byte;
    EntranceBay:Integer;
    CanopyDepth,CanopyRise:Single; { metres from wall and above the lamp }
    BalconyFloors:LongWord; { only the slabs actually emitted for this bay }
    function Rectangular: Boolean;
    function Office: Boolean; inline;
    procedure PaneBounds(Bay,Storey:Integer;out Lo, Hi:TVector2);
    function DoorBounds(out Lo, Hi: TVector2): Boolean;
  end;
  TBuildingFacadeFrames = array of TBuildingFacadeFrame;
  TFacadePanel = record
    Center, Normal:TVector3;
    HalfWidth, HalfHeight:Single;
  end;
  TFacadePanels=array of TFacadePanel;
  TBuildingDetailGeometryArray = array of TIndexedFaceSetNode;
  { Immutable numeric streams in draw order. Allocation, partitioning and
    attribute conversion do not require a Castle scene or a GL context. }
  TBuildingDetailBatch = record
    P,N:TStaticVec3Array;
    Colors,Normals,Anchors:TStaticFloatArray;
    Indices:TStaticIndexArray;
    Permanent:Boolean;
    procedure Allocate(VertexCount,IndexCount:Integer);
    procedure PutVertex(Index:Integer; const V:TBuildingDetailVertex);
    function Geometry:TIndexedFaceSetNode;
  end;
  TBuildingFacadeData = class
  private
    FDetailSpans:array of TBuildingDetailSpan;
    FDetailSpanCount:Integer;
    FDetailBatches:array of TBuildingDetailBatch;
    procedure AddDetailSpan(V,VC,I,IC:Integer;const Center:TVector3;Permanent:Boolean);
  public
    { Wall: metres above footing / below eaves, house seed, facade seed.
      Roof: building-local X/Z, house seed, zero. Authored walls: local U/Y,
      house seed, eave height. Authored panes: local UV, pane seed, aspect.
      No world-coordinate hash. }
    Bake:TFacadeBake;
    Info: TBuildingFloats;
    Frames: TBuildingFacadeFrames;
    EntryPads:TEntryPads;
    DetailVertices: TBuildingDetailVertices;
    DetailIndices: TBuildingDetailIndices;
    AuthoredLampPositions:array of TVector3;
    HouseCount: Integer;
    AuthoredBalconies, AuthoredCornices, AuthoredPanes:Integer;
    PhotoTintColors:array of TVector3;
    constructor Create(Mesh: TGroundCompositeMesh; BuildDetails: Boolean;
      Ground:TGpuGroundTile=nil; GroundX:Single=0; GroundZ:Single=0;
      const Layouts:TFacadeLayouts=nil; const Tints:TBuildingTints=nil;
      const Panels:TFacadePanels=nil);
    destructor Destroy;override;
    function TileEntryPads(EastScale:Double):TEntryPads;
    procedure AttachInfo(Geometry: TIndexedFaceSetNode);
    { A sealed tile only needs the partitioned batches. Tools inspecting
      individual vertices can keep the editable source instead. }
    procedure PrepareDetailBatches(ReleaseSource:Boolean=False);
    function DetailGeometry: TIndexedFaceSetNode;
    function DetailGeometries: TBuildingDetailGeometryArray;
  end;

function BuildingStableSeed(Id: Int64): Single;
function BuildingFrameColor(Seed: Single): TVector3;

implementation

uses Osm3dBuildingFrontages, Osm3dLandmarkMesh;

type
  TIdMap = specialize TFPGMap<Int64, Integer>;
  TFaceMap = specialize TFPGMap<string, Integer>;
  TEntryPlan = record
    Left,Right,GroundY,EdgeY,Top,Lift,Run,Bottom,StepH:Single;
    Treads:Integer;
    CutsGrass:Boolean;
  end;
  TMappedEntry = record
    Face:Integer;
    Approach:TEntryPlan
  end;
  TGarageGate = record
    Center,Bottom,Head,HalfWidth:Single;
    Paint:Integer;
    Ramp:TEntryPlan;
  end;
  TGarageGates = array of TGarageGate;
  TServiceFront = record
    Gates:TGarageGates;
    Front:TBuildingFacadeFrame;
    Plan:TEntryPlan;
    LowY,HighY,Score:Single;
  end;
  THouse = record
    ServiceSlot:Integer;
    MinP, MaxP: TVector3;
    Seed: Single;
    DetailTriangles: Integer;
    DetailBudget, PrimaryFace: Integer;
    DrainCount, BestDrain: Integer;
    WallHead, EaveHead: Integer;
    DrainSpan: Single;
    Entrance: Boolean;
    EntranceFace: Integer;
    EntranceScore: Single;
    Approach:TEntryPlan;
    RetryEntrance,HasMappedEntry:Boolean;
    FacadeCount: Integer;
    BaseY, EaveY, RoofBaseY, PlinthTop: Single;
    Authored:Boolean;
    TintSlot:Integer;
  end;
  THouses = array of THouse;

function BuildingStableSeed(Id: Int64): Single;
var H: QWord;
begin
  H := QWord(Id);
  H := (H xor (H shr 30)) * QWord($BF58476D1CE4E5B9);
  H := (H xor (H shr 27)) * QWord($94D049BB133111EB);
  H := H xor (H shr 31);
  Result := 1 + (H mod 65521);
end;

function BuildingFrameColor(Seed: Single): TVector3;
begin
  { Keep identical to bldFrameColor in building_material.glsl. }
  case Trunc(Seed) mod 5 of
    0: Result := Vector3(0.22, 0.19, 0.16);
    1: Result := Vector3(0.34, 0.36, 0.36);
    else Result := Vector3(0.76, 0.75, 0.70);
  end;
end;

function TBuildingFacadeFrame.Rectangular: Boolean;
var A: Double;
begin
  A := (MaxUV.X-MinUV.X) * (MaxUV.Y-MinUV.Y);
  Result := (A > 0.5) and (MaxUV.Y-MinUV.Y >= 0.9) and
    (Abs(Area-A) < Max(0.005, A*0.002)) and ((Authored>=0) or (MinUV.Y >= -0.02));
end;

procedure WindowPaneBounds(Material: Integer; out Lo, Hi: TVector2);
begin
  if (Material=1) or (Material=4) then
  begin Lo:=Vector2(0.3203125,0.2109375); Hi:=Vector2(0.6796875,0.787109375) end
  else
  begin Lo:=Vector2(0.30859375,0.224609375); Hi:=Vector2(0.693359375,0.77734375) end;
end;

function TBuildingFacadeFrame.Office:Boolean;
begin
  Result:=((Frontage and FRONT_OFFICE)<>0) and (Authored<0)
end;

{ Match opening extents in building_material.glsl and reflection.comp.
  A lobby uses a pair of glazed leaves with a transom under the lintel. }
procedure TBuildingFacadeFrame.PaneBounds(Bay,Storey:Integer;out Lo,Hi:TVector2);
begin
  if not Office then WindowPaneBounds(Material,Lo,Hi)
  else if (Storey=0) and Entrance and (Bay=EntranceBay) then begin
    Lo:=Vector2(0.197,0.12);Hi:=Vector2(0.803,0.810)
  end else if Storey=0 then begin
    Lo:=Vector2(0.112,0.113);Hi:=Vector2(0.888,0.835)
  end else begin
    Lo:=Vector2(0.137,0.212);Hi:=Vector2(0.863,0.822)
  end
end;

function TBuildingFacadeFrame.DoorBounds(out Lo, Hi: TVector2): Boolean;
var PaneLo, PaneHi: TVector2; W, Center, HalfWidth: Single;
begin
  Result:=Entrance;
  Lo:=TVector2.Zero; Hi:=TVector2.Zero;
  if not Result then Exit;
  PaneBounds(EntranceBay,0,PaneLo,PaneHi);
  W:=U.Length;
  { Replace a whole ground-floor window, including its painted frame.
    Keep these dimensions identical to the material's doorway mask. }
  Center:=(EntranceBay+0.5)*W;
  HalfWidth:=Max(1.10,(PaneHi.X-PaneLo.X+0.07)*W)*0.5;
  Lo:=Vector2(Center-HalfWidth,0);
  Hi:=Vector2(Center+HalfWidth,
    Min(MaxUV.Y*V.Y-0.30,Max(2.30,(PaneHi.Y+0.025)*V.Y)));
end;

function IsWall(M: Integer): Boolean; inline;
begin
  Result := (M < 6) or (M >= 12);
end;

procedure TBuildingFacadeData.AddDetailSpan(V,VC,I,IC:Integer;const Center:TVector3;Permanent:Boolean);
begin
  if FDetailSpanCount=Length(FDetailSpans) then SetLength(FDetailSpans,Max(64,FDetailSpanCount*2));
  FDetailSpans[FDetailSpanCount].FirstVertex:=V;FDetailSpans[FDetailSpanCount].VertexCount:=VC;
  FDetailSpans[FDetailSpanCount].FirstIndex:=I;FDetailSpans[FDetailSpanCount].IndexCount:=IC;
  FDetailSpans[FDetailSpanCount].Center:=Center;FDetailSpans[FDetailSpanCount].Permanent:=Permanent;
  Inc(FDetailSpanCount);
end;

function TBuildingFacadeData.TileEntryPads(EastScale:Double):TEntryPads;
var I:Integer;
begin
  Result:=EntryPads;
  if (Length(Result)=0) or (EastScale=1) then Exit;
  { The grass clipper works before the final east scaling of the tile. }
  Result:=Copy(EntryPads);
  for I:=0 to High(Result) do with Result[I] do begin
    Origin.X:=Origin.X/EastScale;Across.X:=Across.X/EastScale;Along.X:=Along.X/EastScale;
  end;
end;

constructor TBuildingFacadeData.Create(Mesh: TGroundCompositeMesh; BuildDetails: Boolean;
  Ground:TGpuGroundTile; GroundX:Single; GroundZ:Single; const Layouts:TFacadeLayouts; const Tints:TBuildingTints;
  const Panels:TFacadePanels);
var
  Houses: THouses;
  Mapped:array of TMappedEntry;
  MappedCount:Integer;
  Flags:Byte;
  OriginU:Single;
  Services:array of TServiceFront;
  ServiceCount:Integer;
  AccessHead,AccessNext:array of Integer;
  FacadeScale: array of Single;
  Drained:array of Boolean;
  WallNext:array of Integer;
  Ids: TIdMap;
  Faces: TFaceMap;
  VertexHouse, Cells:TFacadeCells;
  VertexFace:array of Integer;
  I, J, K, H, F, M, A, B, C, N, UCell, VCell, AddedWindows, WindowLimit: Integer;
  Eligible, RemainingBoxes, RemainingHouses, Pass, AuthoredHouses, AuthoredBoxes, RailBoxes: Integer;
  Id: Int64;
  P, P0, E1, E2, TU, TV, O, NN, Rel: TVector3;
  UV0, UV1, UV2, D1, D2: TVector2;
  DoorLo, DoorHi: TVector2;
  Det, Width, Height, FloorHeight, MinX, MaxX, MinY, MaxY: Single;
  Key: string;
  Frame: TBuildingFacadeFrame;
  DV, DI, DVCapacity, DICapacity, BeforeLens: Integer;
  HouseLimit, HasDoor, HasAuthoredGlass, HasPanels, RetryEntries: Boolean;
  TintCount, FrameCount, EntryCount:Integer;
  AtlasMesh:TMesh;
  AtlasRecipe:TArchitectureRecipe;
  AtlasPart:TArchComponent;

  function BuildingCell(const Lo,Hi:TVector3):Integer;
  var X,Z,Bits:Integer;
  begin
    { Morton order of 32 m cells. It remains local across palette groups
      and also keeps a building's roof together with its walls. }
    X:=Floor((Lo.X+Hi.X)/64) and 127;
    Z:=Floor((Lo.Z+Hi.Z)/64) and 127;
    Result:=0;
    for Bits:=0 to 6 do begin
      Result:=Result or ((X and (1 shl Bits)) shl Bits)
        or ((Z and (1 shl Bits)) shl (Bits+1));
    end;
  end;

  procedure NotePorchLens(const Position:TVector3);
  var K:Integer;
  begin
    { A box has separate vertices on each face. Publish one emitter. }
    for K:=High(AuthoredLampPositions) downto 0 do
      if (AuthoredLampPositions[K]-Position).LengthSqr<0.20 then Exit;
    K:=Length(AuthoredLampPositions);SetLength(AuthoredLampPositions,K+1);AuthoredLampPositions[K]:=Position;
  end;

  procedure PrepareAuthoredPanes;
  type TPane=record Parent:Integer; Lo,Hi:TVector2; Identity:Single end;
  var Panes:array of TPane; Count,V,T,A,B,C,PIndex,R,Q,K:Integer;
      UV,Size,Point:TVector2; Kind:Integer; Seed:Single;
      PoolPane:array of Integer;
    function Root(Index:Integer):Integer;
    var Next:Integer;
    begin
      Result:=Index;
      while Panes[Result].Parent<>Result do Result:=Panes[Result].Parent;
      while Index<>Result do begin Next:=Panes[Index].Parent;Panes[Index].Parent:=Result;Index:=Next end;
    end;
    procedure Join(X,Y:Integer);
    begin
      X:=Root(X);Y:=Root(Y);if X<>Y then Panes[Y].Parent:=X;
    end;
  begin
    { VertexFace is no longer needed. Keep VertexHouse for the spatial
      index of the final draw. Glass uses its own pool-sized lookup: the
      global coordinate pool may contain roads, roofs and other objects. }
    Count:=0;
    for V:=0 to Mesh.VertexCount-1 do begin
      VertexFace[V]:=-1;UV:=Mesh.UVOf(V);
      if not IsArchitectureUV(UV) then Continue;
      Kind:=Trunc((-UV.Y+ARCHITECTURE_UV_MARKER+0.25)/65536);
      if (Kind<>1) or (Abs(Mesh.NormalOf(V).Y)>0.65) then Continue;
      VertexFace[V]:=Count;Inc(Count);
    end;
    if Count=0 then Exit;
    SetLength(Panes,Count);SetLength(PoolPane,Mesh.Pool.Count);
    for V:=0 to High(PoolPane) do PoolPane[V]:=-1;
    for V:=0 to Mesh.VertexCount-1 do begin
      K:=VertexFace[V];if K<0 then Continue;
      Panes[K].Parent:=K;Panes[K].Lo:=Vector2(1e30,1e30);Panes[K].Hi:=-Panes[K].Lo;
      PIndex:=Mesh.Verts[V].PoolIdx;Q:=PoolPane[PIndex];
      if Q>=0 then Join(K,Q) else PoolPane[PIndex]:=K;
    end;
    for T:=0 to Mesh.TriangleCount-1 do begin
      A:=VertexFace[Mesh.Indices[T*3]];if A<0 then Continue;
      B:=VertexFace[Mesh.Indices[T*3+1]];C:=VertexFace[Mesh.Indices[T*3+2]];
      if (B>=0) and (C>=0) then begin Join(A,B);Join(A,C) end;
    end;
    for V:=0 to Mesh.VertexCount-1 do begin
      K:=VertexFace[V];if K<0 then Continue;R:=Root(K);
      Point:=Vector2(Info[V*4],Info[V*4+1]);
      Panes[R].Lo.X:=Min(Panes[R].Lo.X,Point.X);Panes[R].Lo.Y:=Min(Panes[R].Lo.Y,Point.Y);
      Panes[R].Hi.X:=Max(Panes[R].Hi.X,Point.X);Panes[R].Hi.Y:=Max(Panes[R].Hi.Y,Point.Y);
      Panes[R].Identity:=Info[V*4+2];
    end;
    for K:=0 to Count-1 do if (Panes[K].Parent=K) and (Panes[K].Hi.X>Panes[K].Lo.X) then Inc(AuthoredPanes);
    for V:=0 to Mesh.VertexCount-1 do begin
      K:=VertexFace[V];if K<0 then Continue;R:=Root(K);Size:=Panes[R].Hi-Panes[R].Lo;
      if (Size.X<0.001) or (Size.Y<0.001) then begin Info[V*4+3]:=0;Continue end;
      Point:=Vector2(Info[V*4],Info[V*4+1])-Panes[R].Lo;
      Seed:=Panes[R].Identity+Round(Panes[R].Lo.X*31+Panes[R].Lo.Y*127);
      Info[V*4]:=Point.X/Size.X;Info[V*4+1]:=Point.Y/Size.Y;
      Info[V*4+2]:=Seed-Floor(Seed/65536)*65536;Info[V*4+3]:=Size.X/Size.Y;
    end;
  end;

  function TintSlotFor(AnId:Int64):Integer;
  var I,J:Integer; C:TVector3; D,Best:Single;
  begin
    Result:=0;
    for I:=0 to High(Tints) do if Tints[I].OsmId=AnId then begin
      C:=Vector3(((Tints[I].Color shr 16) and 255)/255.0,
        ((Tints[I].Color shr 8) and 255)/255.0,(Tints[I].Color and 255)/255.0);
      Best:=1e30;
      for J:=1 to TintCount-1 do begin
        D:=(C-PhotoTintColors[J]).LengthSqr;
        if D<Best then begin Best:=D; Result:=J end;
      end;
      if (Best>0.000001) and (TintCount<32) then begin
        Result:=TintCount; PhotoTintColors[Result]:=C; Inc(TintCount);
      end;
      Exit;
    end;
  end;

  procedure Box(const Facade:TBuildingFacadeFrame; X0,Y0,X1,Y1,Z0,Z1:Single;
    const Col:TVector3; Rough:Single; Permanent:Boolean=False; FrontLift:Single=0); forward;
  function AddAtlasPart(const Facade:TBuildingFacadeFrame; const Part:TArchComponent;
    Permanent:Boolean=False):Boolean; forward;

  procedure AuthoredDetails(LayoutIndex:Integer);
  var L:TFacadeLayout; Face:TBuildingFacadeFrame; Component:TArchComponent;
      I,J,Bay,FloorIndex:Integer; LeftU,RightU,StartU,EndU,Cursor,FH,Base,Top,Y,X,HalfW,Depth,PostX:Single;
      Found:Boolean; Pos,Ax,Low,High:TVector3;
       LocalFaces:array of Integer;Used,Slot,Owner:Integer;
    procedure Cornice(Bottom,Upper,Projection:Single);
    var Panel:TFacadePanel;At,Cut,Restart,Lo,Hi,Center:Single;
    begin
      At:=LeftU;
      repeat
        Cut:=RightU; Restart:=RightU;
        for Panel in Panels do begin
          if (Panel.Center.Y+Panel.HalfHeight<Base+Bottom-0.045) or
             (Panel.Center.Y-Panel.HalfHeight>Base+Upper+0.045) or
             (TVector3.DotProduct(Panel.Normal,Face.Normal)<0.98) or
             (Abs(TVector3.DotProduct(Panel.Center-Pos,Face.Normal))>Projection+0.16) then Continue;
          Center:=TVector3.DotProduct(Panel.Center-Pos,Ax);
          Lo:=Center-Panel.HalfWidth-0.065;Hi:=Center+Panel.HalfWidth+0.065;
          if (Hi<=At+0.0001) or (Lo>=Cut) then Continue;
          Cut:=Lo;Restart:=Hi;
        end;
        if Cut>At+0.06 then
          Box(Face,At,Bottom,Cut,Upper,0.006,Projection,Vector3(0.66,0.61,0.52),0.87,True);
        { Re-scan at the far end of each cut. Overlapping address and
          shop plates then act as one opening, regardless of mesh order. }
        At:=Restart;
      until At>=RightU;
    end;
    function BayFace(AtX:Single):Integer;
    var K,N:Integer;Wall:TBuildingFacadeFrame;X0,X1:Single;
    begin
      Result:=-1;
      for K:=0 to Used-1 do begin
        N:=LocalFaces[K];Wall:=Frames[N];
        X0:=TVector3.DotProduct(Wall.Origin-Pos,Ax);
        X1:=TVector3.DotProduct(Wall.U,Ax);
        if (AtX>=X0+X1*Wall.MinUV.X-0.01) and
           (AtX<=X0+X1*Wall.MaxUV.X+0.01) then Exit(N);
      end;
    end;
  begin
    L:=Layouts[LayoutIndex]; Ax:=L.Axis; Found:=False; LeftU:=1e30; RightU:=-1e30;
    LocalFaces:=nil;
    Base:=1e30; Top:=-1e30; FH:=4; Used:=0;Owner:=-1;
    Pos:=Vector3(L.A.X+GroundX,0,L.A.Y+GroundZ);
    for I:=0 to Length(Frames)-1 do if Frames[I].Authored=LayoutIndex then begin
      Face:=Frames[I];
      if Face.MaxUV.Y-Face.MinUV.Y<0.90 then Continue;
      if Used=Length(LocalFaces) then SetLength(LocalFaces,Max(8,Used*2));
      LocalFaces[Used]:=I;Inc(Used);
      H:=Face.House;
      if Owner<0 then begin Owner:=I;FH:=Face.V.Y end;
      Low:=Face.Origin+Face.U*Face.MinUV.X+Face.V*Face.MinUV.Y;
      High:=Face.Origin+Face.U*Face.MaxUV.X+Face.V*Face.MaxUV.Y;
      LeftU:=Min(LeftU,TVector3.DotProduct(Low-Pos,Ax));
      RightU:=Max(RightU,TVector3.DotProduct(High-Pos,Ax));
      Base:=Min(Base,Low.Y); Top:=Max(Top,High.Y); Found:=True;
    end;
    if not Found then Exit;
    Face:=Frames[Owner];H:=Face.House;
    Face.Origin:=Vector3(Pos.X,Base,Pos.Z); Face.U:=Ax; Face.V:=Vector3(0,FH,0); Face.Normal:=L.Normal;
    { Continuous trim is split only where a plate occupies the same space. }
    for I:=0 to Length(L.Cornices)-1 do begin
      Y:=L.Cornices[I]*FH;
      if (Y<0.20) or (Base+Y>Top+0.02) then Continue;
      if (Houses[H].DetailTriangles+12>Houses[H].DetailBudget) or (DI div 4+12>BUILDING_DETAIL_MAX_TRIANGLES) then Break;
      Depth:=0.22; if Abs(Base+Y-Top)<0.1 then Depth:=0.38;
      Cornice(Y-0.20,Min(Y,Top-Base),Depth);
      Inc(AuthoredCornices);
    end;
    Cursor:=LeftU;
    while Cursor<RightU-0.001 do begin
      L.BayAt(Cursor+0.00002,Bay,StartU,EndU);
      X:=(StartU+EndU)*0.5; HalfW:=(EndU-StartU)*L.BalconyWidth*0.5; Depth:=L.BalconyDepth;
      { The tile owning the bay centre emits the complete balcony. No torn
        railings at a clipped tile edge, and no duplicate neighbour geometry. }
      { The catalogue width is periodic. The last partial bay may end at
        a real corner. Cropping a tile never shortens the measured wall. }
      Slot:=BayFace(X);
      if (Slot>=0) and (X>=LeftU-0.00001) and (X<RightU-0.00001) and
         (X-HalfW>=0.02) and (X+HalfW<=L.LengthM-0.02) then
        for FloorIndex:=1 to 23 do if (L.Bays[Bay].BalconyFloors and (LongWord(1) shl FloorIndex))<>0 then begin
          { The floor datum belongs to the individual shifted bay. The
            slab is just below its door sill, never at window-sill level. }
          Y:=Frames[Slot].Origin.Y-Base+(FloorIndex+0.045)*Frames[Slot].V.Y;
          if (Y<0.14) or (Base+Y+0.85>=Top) then Continue;
          if (Houses[H].DetailTriangles+120>Houses[H].DetailBudget) or (DI div 4+120>BUILDING_DETAIL_MAX_TRIANGLES) then Exit;
          Component:=Default(TArchComponent);Component.Kind:=acBalcony;
          Component.X:=X;Component.Y:=Y-0.14;Component.Z:=0.006;
          Component.W:=HalfW*2;Component.H:=0.98;Component.D:=Depth;
          Component.Count:=1;Component.Color:=$a19987;Component.Roughness:=0.8;
          { A panel guard has the same slab, height and side returns as a
            row of pickets. Keep the actual balconies on dense blocks. }
          if Houses[H].DetailBudget<2550 then Component.Style:=2;
          if AddAtlasPart(Face,Component,True) then begin
            Inc(AuthoredBalconies);
            Frames[Slot].BalconyFloors:=Frames[Slot].BalconyFloors or (LongWord(1) shl FloorIndex);
          end;
        end;
      Cursor:=EndU;
    end;
  end;

  procedure SetInfo(Index: Integer; X, Y, Seed, FaceSeed: Single);
  begin
    Info[Index*4] := X;
    Info[Index*4+1] := Y;
    { Keep the 16-bit identity intact; the high bits select a small uniform
      palette. No extra attribute or per-vertex memory for authored colours. }
    Info[Index*4+2] := Seed+Houses[VertexHouse[Index]].TintSlot*65536;
    Info[Index*4+3] := FaceSeed;
  end;

  procedure ReserveDetail(VertexCount,TriangleCount:Integer);
  begin
    if DV+VertexCount>DVCapacity then begin
      DVCapacity:=Max(DV+VertexCount,Max(256,DVCapacity*2));
      SetLength(DetailVertices,DVCapacity);
    end;
    if DI+TriangleCount*4>DICapacity then begin
      DICapacity:=Max(DI+TriangleCount*4,Max(512,DICapacity*2));
      SetLength(DetailIndices,DICapacity);
    end;
  end;

  procedure Box(const Facade: TBuildingFacadeFrame;
    X0, Y0, X1, Y1, Z0, Z1: Single; const Col: TVector3; Rough: Single;
    Permanent:Boolean;FrontLift:Single);
  var
    Points: array[0..7] of TVector3;
    NX, NY, NZ, Anchor, Axis: TVector3;
    L,H,Cost,StartV,StartI: Integer;
    procedure Quad(Q0, Q1, Q2, Q3: Integer; const Normal: TVector3);
    var Q: array[0..3] of Integer; T,Corner: Integer; WallX,WallY,Radius:Single;
    begin
      Q[0] := Q0; Q[1] := Q1; Q[2] := Q2; Q[3] := Q3;
      for T := 0 to 3 do
      begin
        DetailVertices[DV+T].Position := Points[Q[T]];
        DetailVertices[DV+T].Normal := Normal;
        { Collapse the short axes, preserving a cornice's length or a jamb's
          height. Its ends must not slide inward as the camera moves away. }
        DetailVertices[DV+T].Anchor := Anchor + Axis *
          TVector3.DotProduct(Points[Q[T]]-Anchor,Axis);
        if Permanent then DetailVertices[DV+T].Anchor:=Points[Q[T]];
        if Rough=BUILDING_DETAIL_GATE then begin
          Corner:=Q[T];
          WallX:=0.5*(X1-X0)*(2*(Corner and 1)-1);
          WallY:=(Y0-Col.Y)+(Y1-Y0)*((Corner shr 1) and 1);
          DetailVertices[DV+T].Color:=Vector3(WallX,WallY,Col.Z);
        end else if Rough=BUILDING_DETAIL_STEP then begin
          Corner:=Q[T];
          Radius:=0.5*(X1-X0);WallX:=Radius*(2*(Corner and 1)-1);
          WallY:=(Z1-Z0)*(1-((Corner shr 2) and 1));
          if Abs(Normal.Y)<0.5 then begin
            if Abs(TVector3.DotProduct(Normal,NX))>0.5 then begin
              Radius:=0.5*(Z1-Z0);
              WallX:=Radius-WallY;
            end;
            WallY:=(Y0-Y1)*(1-((Corner shr 1) and 1));
          end;
          DetailVertices[DV+T].Color:=Vector3(WallX,WallY,Radius);
        end else DetailVertices[DV+T].Color := Col;
        DetailVertices[DV+T].Roughness := Rough;
      end;
      DetailIndices[DI] := DV; DetailIndices[DI+1] := DV+1;
      DetailIndices[DI+2] := DV+2; DetailIndices[DI+3] := -1;
      DetailIndices[DI+4] := DV; DetailIndices[DI+5] := DV+2;
      DetailIndices[DI+6] := DV+3; DetailIndices[DI+7] := -1;
      Inc(DV, 4); Inc(DI, 8);
    end;
  begin
    if (X1 <= X0) or (Y1 <= Y0) or (Z1 <= Z0) then Exit;
    H := Facade.House;
    { Every tread backs onto a wall or the previous riser. Its base
      is buried. Keep the two sides, the tread and the exposed riser. }
    if (Rough=BUILDING_DETAIL_STEP) or (Rough=BUILDING_DETAIL_GATE) then Cost:=8 else Cost:=12;
    if (DI div 4 + Cost > BUILDING_DETAIL_MAX_TRIANGLES) or
       (Houses[H].DetailTriangles+Cost > Houses[H].DetailBudget) then Exit;
    StartV:=DV;StartI:=DI;
    ReserveDetail(2*Cost,Cost);
    NX := Facade.U.Normalize; NY := Vector3(0,1,0); NZ := Facade.Normal;
    for L := 0 to 7 do
      Points[L] := Facade.Origin + NX * (X0+(X1-X0)*(L and 1)) +
        NY*(Y0+(Y1-Y0)*((L shr 1) and 1)+FrontLift*((L shr 2) and 1)) +
        NZ*(Z0+(Z1-Z0)*((L shr 2) and 1));
    Anchor := Facade.Origin + NX*((X0+X1)*0.5) + NY*((Y0+Y1)*0.5);
    Axis:=NX;
    if (Y1-Y0>X1-X0) and (Y1-Y0>Z1-Z0) then Axis:=NY
    else if Z1-Z0>X1-X0 then Axis:=NZ;
    if (FrontLift<>0) and not Permanent then begin
      Axis:=(NZ*(Z1-Z0)+NY*FrontLift).Normalize;
      Anchor:=Anchor+NZ*Z0;
    end;
    { U x up points out of the facade. Six consistently outward faces. }
    Quad(4,5,7,6,NZ);
    if Cost=12 then Quad(1,0,2,3,-NZ);
    Quad(0,4,6,2,-NX); Quad(5,1,3,7,NX);
    if FrontLift<>0 then NY:=(NY-NZ*(FrontLift/(Z1-Z0))).Normalize;
    Quad(2,6,7,3,NY);
    if Cost=12 then Quad(0,1,5,4,-NY);
    AddDetailSpan(StartV,DV-StartV,StartI,DI-StartI,Anchor,Permanent);
    Inc(Houses[H].DetailTriangles,Cost);
  end;

  function AddAtlasPart(const Facade:TBuildingFacadeFrame; const Part:TArchComponent;
    Permanent:Boolean):Boolean;
  var Casters:TArchCasters; V:TMeshVertex; I,T,Base,RGB,Bits:Integer;
             Anchor,Axis,Local:TVector3;Along,Style:Single;
  begin
    Result:=False;
    if AtlasMesh=nil then begin
      AtlasMesh:=TMesh.Create;SetLength(AtlasRecipe.Facades,1);
      SetLength(AtlasRecipe.Facades[0].Components,1);
    end;
    AtlasMesh.Clear;
    AtlasRecipe.Facades[0].A:=Facade.Origin;
    AtlasRecipe.Facades[0].B:=Facade.Origin+Facade.U.Normalize;
    AtlasRecipe.Facades[0].Components[0]:=Part;
    EmitArchitecturalParts(AtlasRecipe,Facade.Origin.Y,Facade.Origin.Y+Facade.MaxUV.Y*Facade.V.Y,
      Facade.Origin.Y+Facade.MaxUV.Y*Facade.V.Y,AtlasMesh,Casters);
    T:=AtlasMesh.TriangleCount;
    { Atomic acceptance; never leave a floating half-balcony when the budget
      is exhausted. Existing per-house and per-tile limits are unchanged. }
    if (Houses[Facade.House].DetailTriangles+T>Houses[Facade.House].DetailBudget) or
       (DI div 4+T>BUILDING_DETAIL_MAX_TRIANGLES) then Exit;
    ReserveDetail(AtlasMesh.VertexCount,T);
    Anchor:=Facade.Origin+Facade.U.Normalize*Part.X+Vector3(0,Part.Y+Part.H*0.5,0);
    Axis:=Facade.U.Normalize;if Part.H>Part.W then Axis:=Vector3(0,1,0);
    Base:=DV;
    Style:=Trunc(Houses[Facade.House].Seed) mod 29;
    for I:=0 to AtlasMesh.VertexCount-1 do begin
      V:=AtlasMesh.VertexAt[I];RGB:=Round(V.UV.X);Bits:=Round(-V.UV.Y+ARCHITECTURE_UV_MARKER);
      DetailVertices[DV].Position:=V.Position;DetailVertices[DV].Normal:=V.Normal;
      DetailVertices[DV].Anchor:=Anchor+Axis*TVector3.DotProduct(V.Position-Anchor,Axis);
      if Permanent then DetailVertices[DV].Anchor:=V.Position;
      DetailVertices[DV].Color:=Vector3(((RGB shr 16) and 255)/255,((RGB shr 8) and 255)/255,(RGB and 255)/255);
      DetailVertices[DV].Roughness:=(Bits and 255)/255;
      if (Part.Kind=acBalcony) and (Part.Style=2) and (Abs(V.Normal.Y)<0.05) then begin
        { Solid panels are bounded by the returns of the same steel frame.
          Preserve their exact mesh, including the posts at either end. }
        Local:=V.Position-Anchor;
        Local.Y:=Local.Y+Part.H*0.5;
        if (Local.Y>=0.198) and (Local.Y<=Part.H-0.049) then begin
          if Abs(TVector3.DotProduct(V.Normal,Facade.Normal))>0.8 then
            Along:=TVector3.DotProduct(Local,Facade.U.Normalize)
          else Along:=TVector3.DotProduct(Local,Facade.Normal);
          DetailVertices[DV].Color:=Vector3(Along,Local.Y-0.2,Style);
          DetailVertices[DV].Roughness:=BUILDING_DETAIL_GUARD;
        end;
      end;
      Inc(DV);
    end;
    for I:=0 to T-1 do begin
      DetailIndices[DI]:=Base+AtlasMesh.IndexAt[I*3];DetailIndices[DI+1]:=Base+AtlasMesh.IndexAt[I*3+1];
      DetailIndices[DI+2]:=Base+AtlasMesh.IndexAt[I*3+2];DetailIndices[DI+3]:=-1;Inc(DI,4);
    end;
    AddDetailSpan(Base,AtlasMesh.VertexCount,DI-T*4,T*4,Anchor,Permanent);
    Inc(Houses[Facade.House].DetailTriangles,T);Result:=True;
  end;

  {$I osm3d_facade_drainage.inc}

  {$I osm3d_facade_entrance.inc}
  {$I osm3d_facade_service.inc}

  { Keep in step with the opening masks in building_material.glsl. Upper
    floors above a stairwell or loggia are glazed differently. Never put
    the old narrow jamb and sill across one of those larger windows. }
  function SectionAt(const Face:TBuildingFacadeFrame;Bay:Integer):Integer;
  var Code,Spacing,Centre,Slot:Integer;WallHeight:Single;
  begin
    Result:=0;
    if Face.Office or (Face.Material=1) or (Face.Authored>=0) then Exit;
    WallHeight:=Round((Face.MaxUV.Y-Face.MinUV.Y)*Face.V.Y*100)*0.01;
    if WallHeight<8.4 then Exit;
    Code:=Trunc(Houses[Face.House].Seed);
    Spacing:=5+(Code div 4) mod 4;
    if Face.Entrance then Centre:=Face.EntranceBay else Centre:=2+(Code div 11) mod 3;
    Slot:=((Bay-Centre) mod Spacing+Spacing) mod Spacing;
    if Slot=0 then Result:=1
    else if (WallHeight>=14.0) and
      ((Slot=2) or ((WallHeight>=21.0) and (Spacing>=7) and (Slot=3))) then Result:=2;
  end;

  procedure Recesses(const Face:TBuildingFacadeFrame);
  var Bay,FloorIndex,Floors,HIndex,Required:Integer;
      W,FH,StartX,EndX,Top,Bottom,Y:Single;Trim:TVector3;
  begin
    HIndex:=Face.House;
    if Face.Office or (Height<13.99) or (Face.Material=1) then Exit;
    FH:=Face.V.Y;W:=Face.U.Length;Floors:=Floor(Face.MaxUV.Y+0.001);
    if (Floors<3) or (W<1.6) or (FH<2.1) then Exit;
    Trim:=Vector3(0.56,0.555,0.524);
    Bottom:=FH+0.024;Top:=Face.MaxUV.Y*FH-0.15;
    for Bay:=Ceil(Face.MinUV.X) to Floor(Face.MaxUV.X+0.001)-1 do
      if SectionAt(Face,Bay)=2 then begin
        { Whole stacks or just their shader. The same per-house and per-tile
          budgets apply, with space reserved for the other walls and drains. }
        Required:=(4+Floors-2)*12;
        if (Houses[HIndex].DetailTriangles+Required+36*Houses[HIndex].FacadeCount>
            Houses[HIndex].DetailBudget) or (DI div 4+Required>BUILDING_DETAIL_MAX_TRIANGLES) then Exit;
        StartX:=(Bay+0.056)*W;EndX:=(Bay+0.944)*W;
        Box(Face,StartX,Bottom,StartX+0.11,Top,0.006,0.31,Trim,0.84);
        Box(Face,EndX-0.11,Bottom,EndX,Top,0.006,0.31,Trim,0.84);
        Box(Face,StartX+0.11,Bottom,EndX-0.11,Bottom+0.13,0.006,0.32,Trim,0.83);
        Box(Face,StartX+0.11,Top-0.14,EndX-0.11,Top,0.006,0.32,Trim,0.83);
        for FloorIndex:=2 to Floors-1 do begin
          Y:=FloorIndex*FH;
          Box(Face,StartX+0.11,Y-0.13,EndX-0.11,Y+0.026,0.006,0.28,Trim,0.85);
        end;
      end;
  end;

  procedure WindowDetail(const Facade: TBuildingFacadeFrame; UIndex, VIndex: Integer);
  var L, R, Bottom, Top, W, FH: Single;
      PaneLo, PaneHi: TVector2;
      Col: TVector3;
  begin
    W := Facade.U.Length; FH := Facade.V.Y;
    Facade.PaneBounds(UIndex,VIndex,PaneLo,PaneHi);
    L := (UIndex+PaneLo.X)*W; R := (UIndex+PaneHi.X)*W;
    Bottom := (VIndex+PaneLo.Y)*FH; Top := (VIndex+PaneHi.Y)*FH;
    if Facade.Office then Col:=Vector3(0.245,0.276,0.285)
    else Col:=BuildingFrameColor(Houses[Facade.House].Seed);
    { The window atlas stays in the wall plane; 6 cm projecting jambs give
      the opening a real reveal without a second coplanar pane. }
    Box(Facade,L-0.07,Bottom-0.06,L,Top+0.06,0.006,0.065,Col,0.58);
    Box(Facade,R,Bottom-0.06,R+0.07,Top+0.06,0.006,0.065,Col,0.58);
    Box(Facade,L,Top,R,Top+0.07,0.006,0.065,Col,0.58);
    Box(Facade,L-0.14,Bottom-0.10,R+0.14,Bottom,0.006,0.16,
      Vector3(0.51,0.50,0.46),0.85);
  end;

begin
  inherited Create;
  SetLength(PhotoTintColors,32); TintCount:=1;
  if Mesh=nil then Exit;
  Houses:=nil;
  ServiceCount:=0; Services:=nil;
  HouseCount:=0; FrameCount:=0; HasAuthoredGlass:=False; HasPanels:=False;
  AtlasMesh:=nil;AtlasRecipe:=Default(TArchitectureRecipe);
  Ids:=TIdMap.Create; Faces:=TFaceMap.Create;
  Ids.Sorted:=True; Faces.Sorted:=True;
  try
    SetLength(VertexHouse,Mesh.VertexCount);
    SetLength(VertexFace,Mesh.VertexCount);
    SetLength(Info,Mesh.VertexCount*4);
    for I:=0 to Mesh.VertexCount-1 do
    begin
      VertexFace[I]:=-1; Id:=Mesh.OsmIdOf(I);
      J:=Ids.IndexOf(Id);
      if J<0 then
      begin
        H:=HouseCount; Inc(HouseCount);
        if HouseCount>Length(Houses) then
          SetLength(Houses,Max(64,Length(Houses)*2));
        Houses[H].MinP:=Mesh.PositionOf(I); Houses[H].MaxP:=Houses[H].MinP;
        Houses[H].BaseY:=1e30; Houses[H].EaveY:=-1e30;
        Houses[H].RoofBaseY:=1e30;
        Houses[H].PlinthTop:=-1e30;
        Houses[H].PrimaryFace:=-1;
        Houses[H].EntranceFace:=-1; Houses[H].EntranceScore:=1e30;
        Houses[H].Seed:=BuildingStableSeed(Id);
        Houses[H].TintSlot:=TintSlotFor(Id);
        { Zero identifies generated/non-building geometry: no invented houses. }
        if Id=0 then Houses[H].Seed:=0;
        Ids.Add(Id,H);
      end else H:=Ids.Data[J];
      VertexHouse[I]:=H; P:=Mesh.PositionOf(I);
      { A small roof fitting must not change the height threshold used
        below to choose the number of window bays in the whole house. }
      UV0:=Mesh.UVOf(I);
      if IsArchitectureUV(UV0) and
         (Trunc((-UV0.Y+ARCHITECTURE_UV_MARKER+0.25)/65536)=ARCH_ROOF_VENT) then Continue;
      if not IsWall(Mesh.MatIdOf(I)) and (Mesh.NormalOf(I).Y>0.1) then
        Houses[H].RoofBaseY:=Min(Houses[H].RoofBaseY,P.Y);
      for K:=0 to 2 do
      begin
        Houses[H].MinP.Data[K]:=Min(Houses[H].MinP.Data[K],P.Data[K]);
        Houses[H].MaxP.Data[K]:=Max(Houses[H].MaxP.Data[K],P.Data[K]);
      end;
    end;
    SetLength(Houses,HouseCount);
    { Intrusive 1-based lists in the worker. Include untextured foundations
      and the sloped wall strip below the roof even on existing meshes. }
    if BuildDetails and (Ground<>nil) then SetLength(WallNext,Mesh.TriangleCount);
    for I:=0 to Mesh.TriangleCount-1 do
    begin
      A:=Mesh.Indices[I*3]; B:=Mesh.Indices[I*3+1]; C:=Mesh.Indices[I*3+2];
      M:=Mesh.MatIdOf(A); H:=VertexHouse[A];
      if IsArchitectureUV(Mesh.UVOf(A)) then Continue;
      if not IsWall(M) or (Houses[H].Seed=0) or
        (VertexHouse[B]<>H) or (VertexHouse[C]<>H) or
        (Mesh.MatIdOf(B)<>M) or (Mesh.MatIdOf(C)<>M) then Continue;
      P0:=Mesh.PositionOf(A); E1:=Mesh.PositionOf(B)-P0; E2:=Mesh.PositionOf(C)-P0;
      NN:=TVector3.CrossProduct(E1,E2);
      if NN.Length<0.0001 then Continue;
      NN:=NN.Normalize;
      if Length(WallNext)>0 then
        if Abs(NN.Y)<=0.02 then begin
          WallNext[I]:=Houses[H].WallHead;
          Houses[H].WallHead:=I+1;
        end else begin
          WallNext[I]:=Houses[H].EaveHead;
          Houses[H].EaveHead:=I+1;
        end;
      if Abs(NN.Y)>0.02 then Continue;
      UV0:=Mesh.UVOf(A); UV1:=Mesh.UVOf(B); UV2:=Mesh.UVOf(C);
      if ServiceBand(UV0.Y) then begin NoteServiceWall(H);Continue end;
      { EmitWalls reserves the bottom 0.18 of an atlas row for a skirt.
        A 90 cm skirt looks like a five-metre storey in UV space. Never use
        it to set the base and pitch of balconies, windows or cornices. }
      if (Min(UV0.Y,Min(UV1.Y,UV2.Y))>=0) and
        (Max(UV0.Y,Max(UV1.Y,UV2.Y))<=0.18001) and
        (Max(UV0.Y,Max(UV1.Y,UV2.Y))>0.00001) and
        (Min(UV0.Y,Min(UV1.Y,UV2.Y))<0.00001) then begin
        Houses[H].PlinthTop:=Max(Houses[H].PlinthTop,
          Max(P0.Y,Max(Mesh.PositionOf(B).Y,Mesh.PositionOf(C).Y)));
        VertexFace[A]:=-2; VertexFace[B]:=-2; VertexFace[C]:=-2;
        Continue;
      end;
      Flags:=FrontageCode(UV0.X);
      OriginU:=-FRONT_U_STRIDE*Flags;
      UV0.X-=OriginU;UV1.X-=OriginU;UV2.X-=OriginU;
      D1:=UV1-UV0; D2:=UV2-UV0; Det:=D1.X*D2.Y-D2.X*D1.Y;
      if Abs(Det)<0.00001 then Continue;
      TU:=(E1*D2.Y-E2*D1.Y)/Det; TV:=(E2*D1.X-E1*D2.X)/Det;
      if (TV.Y<2.0) or (TV.Y>6.5) or (Abs(TU.Y)>0.01) or
        (Abs(TV.X)+Abs(TV.Z)>0.01) or (TU.Length<0.8) or (TU.Length>8) then Continue;
      { Frame axes must be right handed, otherwise details would face indoors. }
      if TVector3.DotProduct(TVector3.CrossProduct(TU,TV),NN)<=0 then Continue;
      O:=P0-TU*UV0.X-TV*UV0.Y; Rel:=O-Houses[H].MinP;
      if (Flags and FRONT_ENTRY)<>0 then begin
        { Both halves share the actual entrance node at u=.5. The
          quantized tangents of the surveyed wall can differ slightly. }
        Rel:=O+TU*0.5-Houses[H].MinP;
        Key:=Format('entry/%d/%d/%d/%d/%d',[H,M,Round(Rel.X*16),Round(Rel.Y*16),Round(Rel.Z*16)])
      end else
      Key:=Format('%d/%d/%d/%d/%d/%d/%d/%d', [H,M,Round(Rel.X*8),
        Round(Rel.Y*8),Round(Rel.Z*8),Round(TU.X*32),Round(TU.Z*32),Round(TV.Y*32)]);
      J:=Faces.IndexOf(Key);
      if J<0 then
      begin
        F:=FrameCount; Inc(FrameCount);
        { The game's large-block allocator copies on every resize. Reserve
          geometrically instead of copying all preceding facades per face. }
        if FrameCount>Length(Frames) then
          SetLength(Frames,Max(128,Length(Frames)*2));
        Faces.Add(Key,F);
        Frames[F].Origin:=O; Frames[F].U:=TU; Frames[F].V:=TV; Frames[F].Normal:=NN;
        Frames[F].MinUV:=UV0; Frames[F].MaxUV:=UV0;
        Frames[F].House:=H; Frames[F].Material:=M;
        Frames[F].Frontage:=Flags;
        Frames[F].Authored:=-1;
        for J:=0 to High(Layouts) do
          if (Layouts[J].OsmId=Mesh.OsmIdOf(A)) and
            Layouts[J].Matches(P0+E1*0.333333+E2*0.333333,NN,GroundX,GroundZ) then begin
            Frames[F].Authored:=J; Houses[H].Authored:=True; Break;
          end;
        { Stable under scene-origin translation. Orientation and origin both
          participate, so parallel facades do not repeat the same rooms. }
        Frames[F].Seed:=BuildingStableSeed(Trunc(Houses[H].Seed)*Int64(104729)+
          Round(Rel.X*4)*Int64(8191)+Round(Rel.Z*4)*Int64(131)+
          Round(NN.X*64)*Int64(17)+Round(NN.Z*64));
      end else begin
        F:=Faces.Data[J];
        { Average the two different tangents once, also when the
          triangles are re-ordered by the mesh builder. }
        if ((Flags and FRONT_ENTRY)<>0) and
          (((Frames[F].MaxUV.X<=0.5001) and (Max(UV0.X,Max(UV1.X,UV2.X))>0.5001)) or
           ((Frames[F].MinUV.X>=0.4999) and (Min(UV0.X,Min(UV1.X,UV2.X))<0.4999))) then begin
          Frames[F].U:=(Frames[F].U+TU)*0.5;
          Frames[F].Origin:=O+TU*0.5-Frames[F].U*0.5;
          Frames[F].Normal:=(Frames[F].Normal+NN).Normalize
        end
      end;
      Frames[F].Area:=Frames[F].Area+Abs(Det)*0.5;
      for K:=0 to 2 do
      begin
        N:=Mesh.Indices[I*3+K]; VertexFace[N]:=F; UV0:=Mesh.UVOf(N);
        UV0.X-=OriginU;
        Frames[F].MinUV.X:=Min(Frames[F].MinUV.X,UV0.X);
        Frames[F].MinUV.Y:=Min(Frames[F].MinUV.Y,UV0.Y);
        Frames[F].MaxUV.X:=Max(Frames[F].MaxUV.X,UV0.X);
        Frames[F].MaxUV.Y:=Max(Frames[F].MaxUV.Y,UV0.Y);
      end;
    end;
    SetLength(Frames,FrameCount);
    { One architectural rhythm per house. Quantize to complete windows on a
      complete facade; leave clipped walls, gables and skirts alone. Both the
      material and the trim below consume these same adjusted coordinates. }
    SetLength(FacadeScale,Length(Frames));
    for F:=0 to High(Frames) do begin
      FacadeScale[F]:=1; Frame:=Frames[F]; H:=Frame.House;
      if (Frame.Authored>=0) or ((Frame.Frontage and FRONT_ENTRY)<>0) then Continue;
      if not Frame.Rectangular or (Abs(Frame.MinUV.X)>0.001) or
        (Abs(Frame.MaxUV.X-Round(Frame.MaxUV.X))>0.001) or (Frame.MaxUV.X<1) then Continue;
      Height:=Houses[H].MaxP.Y-Houses[H].MinP.Y;
      Width:=3.10+0.35*(Trunc(Houses[H].Seed) mod 4);
      if Frame.Office then Width:=2.68+0.16*(Trunc(Houses[H].Seed) mod 4)
      else if Height>25 then Width:=Width-0.35;
      N:=Max(1,Round(Frame.MaxUV.X*Frame.U.Length/Width));
      FacadeScale[F]:=N/Frame.MaxUV.X;
      Frames[F].U:=Frame.U/FacadeScale[F];
      Frames[F].MaxUV.X:=N; Frames[F].Area:=Frame.Area*FacadeScale[F];
    end;
    for I:=0 to Mesh.VertexCount-1 do begin
      F:=VertexFace[I];
      if F>=0 then Mesh.Verts[I].UV.X:=(Mesh.Verts[I].UV.X+
        FRONT_U_STRIDE*Frames[F].Frontage)*FacadeScale[F];
    end;
    { Resolve each mapped entrance against the actual surface before
      falling back to one automatically selected doorway. Nearby doors
      on different facades of the same building are independent. }
    MappedCount:=0;Mapped:=nil;
    for F:=0 to High(Frames) do if (Frames[F].Frontage and FRONT_ENTRY)<>0 then begin
      if not Frames[F].Rectangular or (Frames[F].Authored>=0) or
        (Frames[F].U.Length<2.35) or (Frames[F].MaxUV.Y*Frames[F].V.Y<2.55) then Continue;
      H:=Frames[F].House;
      Frames[F].Entrance:=True;Frames[F].EntranceBay:=0;
      if (Ground<>nil) and (Ground.Parts.Count>0) then begin
        if MappedCount=Length(Mapped) then SetLength(Mapped,MappedCount*2+16);
        if not PlanEntrance(Frames[F],Mapped[MappedCount].Approach) then begin
          Frames[F].Entrance:=False;Continue
        end;
        Mapped[MappedCount].Face:=F;Inc(MappedCount)
      end;
      Houses[H].HasMappedEntry:=True
    end;
    { Select one entrance per house independently of the near-detail budget.
      Bit 16 of the facade attribute also tells the material where its door is. }
    Eligible:=0;
    for F:=0 to High(Frames) do
    begin
      H:=Frames[F].House;
      Width:=(Frames[F].MaxUV.X-Frames[F].MinUV.X)*Frames[F].U.Length;
      Height:=(Frames[F].MaxUV.Y-Frames[F].MinUV.Y)*Frames[F].V.Y;
      if Frames[F].Rectangular and ((Frames[F].Authored>=0) or (Frames[F].MinUV.Y<0.02)) then
      begin
        Inc(Houses[H].FacadeCount);
        Houses[H].BaseY:=Min(Houses[H].BaseY,Frames[F].Origin.Y+Frames[F].MinUV.Y*Frames[F].V.Y);
        Houses[H].EaveY:=Max(Houses[H].EaveY,Frames[F].Origin.Y+Frames[F].MaxUV.Y*Frames[F].V.Y);
        if (Width>=2) and (Height>=2.3) then
        begin
          J:=Houses[H].PrimaryFace;
          if J<0 then begin Houses[H].PrimaryFace:=F; Inc(Eligible) end
          else if Width>(Frames[J].MaxUV.X-Frames[J].MinUV.X)*Frames[J].U.Length then
            Houses[H].PrimaryFace:=F;
        end;
      end;
      ConsiderEntrance(F);
    end;
    EntryCount:=0; DV:=0; DI:=0; DVCapacity:=0; DICapacity:=0;
    if BuildDetails and (Ground<>nil) and (Ground.Parts.Count>0) then begin
      { Test the full flight only for the best bay. A wall can pass the
        centre test while one of its outer corners overhangs a road. }
      RetryEntries:=False;
      for H:=0 to High(Houses) do if Houses[H].Entrance then begin
        F:=Houses[H].EntranceFace;
        if PlanEntrance(Frames[F],Houses[H].Approach) then Continue;
        Frames[F].Entrance:=False;Frames[F].EntranceBay:=0;
        Houses[H].Entrance:=False;Houses[H].EntranceFace:=-1;
        Houses[H].EntranceScore:=1e30;
        Houses[H].RetryEntrance:=True;RetryEntries:=True;
      end;
      if RetryEntries then for F:=0 to High(Frames) do
        if Houses[Frames[F].House].RetryEntrance then ConsiderEntrance(F);
      { Resolve access before sending the final door location to the shader.
        Elevated thresholds take priority over flat porch slabs. }
      for J:=0 to MappedCount-1 do
        EntranceSteps(Frames[Mapped[J].Face],Mapped[J].Approach);
      for Pass:=0 to 1 do
        for H:=0 to High(Houses) do if Houses[H].Entrance then begin
          F:=Houses[H].EntranceFace;
          if (Pass=0)<>(Houses[H].Approach.StepH>0.0) then Continue;
          EntranceSteps(Frames[F],Houses[H].Approach);
        end;
      AddServiceSteps;
    end;
    for H:=0 to High(Houses) do
      if Houses[H].FacadeCount=0 then
      begin
        Houses[H].BaseY:=Houses[H].MinP.Y;
        { Architectural walls do not create automatic facade frames. Their
          contact weathering still starts under the roof, not at its ridge. }
        Houses[H].EaveY:=Min(Houses[H].MaxP.Y,Houses[H].RoofBaseY);
      end;
    for I:=0 to Mesh.VertexCount-1 do
    begin
      H:=VertexHouse[I]; P:=Mesh.PositionOf(I); F:=VertexFace[I];
      UV0:=Mesh.UVOf(I);
      if IsArchitectureUV(UV0) then begin
        { Stable local metric coordinates for architectural paint/stone.
          Payload is forwarded directly by the vertex shader. No automatic
          windows, invented entrance or duplicate near-detail geometry. }
        NN:=Mesh.NormalOf(I);Rel:=P-Houses[H].MinP;
        case Trunc((-UV0.Y+ARCHITECTURE_UV_MARKER+0.25)/65536) of
          1:if Abs(NN.Y)<=0.65 then HasAuthoredGlass:=True;
          5:NotePorchLens(P);
          ARCH_RIBBON,ARCH_CURTAIN:if not HasPanels and (Abs(NN.Y)<0.01) and
            ((Round(ARCHITECTURE_UV_MARKER-UV0.Y) and $3fff)>=3*128) then HasPanels:=True;
        end;
        SetInfo(I,Rel.X*NN.Z-Rel.Z*NN.X,Rel.Y,Houses[H].Seed,
          Max(0.0,Houses[H].EaveY-Houses[H].MinP.Y));
      end else if not IsWall(Mesh.MatIdOf(I)) then
        SetInfo(I,P.X-Houses[H].MinP.X,P.Z-Houses[H].MinP.Z,
          Houses[H].Seed+Ord((Houses[H].ServiceSlot>0) and
           (Services[Houses[H].ServiceSlot].HighY-Services[Houses[H].ServiceSlot].LowY<=3.35))*BUILDING_USE_BIT,0)
      else if ServiceBand(UV0.Y) and (Houses[H].ServiceSlot>0) then
        SetServiceInfo(I,Houses[H].ServiceSlot)
      else if F=-2 then
        { A flat flag keeps the same material at the top pixel, including
          multisample centres on the far side of the triangle edge. }
        SetInfo(I,P.Y-Houses[H].PlinthTop,Houses[H].EaveY-P.Y,Houses[H].Seed,-1)
      else if F>=0 then
      begin
        { Foundation and wall share a physical datum: no new horizontal seam.
          Bits 16/17 select entrance/window facade; the low 16 bits stay stable. }
        if Frames[F].Rectangular then
          SetInfo(I,P.Y-(Frames[F].Origin.Y+Frames[F].MinUV.Y*Frames[F].V.Y),
            Frames[F].Origin.Y+Frames[F].MaxUV.Y*Frames[F].V.Y-P.Y,
            Houses[H].Seed+Ord(Frames[F].Office)*BUILDING_USE_BIT,
            Frames[F].Seed+Ord(Frames[F].Entrance)*65536+131072+
              Ord(Frames[F].Authored>=0)*FACADE_AUTHORED_BIT+Frames[F].EntranceBay*524288)
        else
          SetInfo(I,P.Y-Houses[H].BaseY,Houses[H].EaveY-P.Y,Houses[H].Seed,Frames[F].Seed);
      end
      else
        SetInfo(I,P.Y-Houses[H].BaseY,Houses[H].EaveY-P.Y,Houses[H].Seed,0);
    end;
    if not BuildDetails then begin
      if HasAuthoredGlass then PrepareAuthoredPanes;
      Exit;
    end;
    SetLength(Drained,Length(Frames));
    { Dense city tiles can contain thousands of houses. Allocate before emitting
      anything: the first few houses must not exhaust the entire tile budget.
      Small tiles keep full trim; dense ones retain a few larger silhouette cues. }
    RemainingBoxes:=(BUILDING_DETAIL_MAX_TRIANGLES-DI div 4) div 12;
    RailBoxes:=Min(RemainingBoxes div 6,Max(0,RemainingBoxes-Eligible));
    for J:=0 to MappedCount-1 do begin
      F:=Mapped[J].Face;
      if Frames[F].Entrance then StairRails(Frames[F],Mapped[J].Approach,RailBoxes)
    end;
    if RailBoxes>0 then for H:=0 to High(Houses) do if Houses[H].Entrance then
      StairRails(Frames[Houses[H].EntranceFace],Houses[H].Approach,RailBoxes);
    RemainingBoxes:=(BUILDING_DETAIL_MAX_TRIANGLES-DI div 4) div 12;
    RemainingHouses:=Eligible;
    AuthoredHouses:=0;
    for H:=0 to High(Houses) do
      if (Houses[H].PrimaryFace>=0) and Houses[H].Authored then Inc(AuthoredHouses);
    { Reserve access first, then up to half the remaining budget for at
      least one trim element per ordinary building. Share the rest fairly
      among buildings with a measured facade layout. Recomputing the share
      from the full balance each time used to leave only 1/(N+1) for the
      entire neighbourhood around N such buildings. }
    AuthoredBoxes:=RemainingBoxes-Min(RemainingBoxes div 2,Eligible-AuthoredHouses);
    for H:=0 to High(Houses) do
      if (Houses[H].PrimaryFace>=0) and Houses[H].Authored then begin
        N:=Min((8192-Houses[H].DetailTriangles) div 12,AuthoredBoxes div AuthoredHouses);
        Houses[H].DetailBudget:=Houses[H].DetailTriangles+N*12;
        Dec(AuthoredBoxes,N); Dec(RemainingBoxes,N); Dec(RemainingHouses); Dec(AuthoredHouses);
      end;
    for H:=0 to High(Houses) do
      if (Houses[H].PrimaryFace>=0) and not Houses[H].Authored then
      begin
        N:=Max(0,(BUILDING_DETAIL_PER_HOUSE-Houses[H].DetailTriangles) div 12);
        N:=Min(N,RemainingBoxes div Max(1,RemainingHouses));
        Houses[H].DetailBudget:=Houses[H].DetailTriangles+N*12;
        Dec(RemainingBoxes,N); Dec(RemainingHouses);
      end;
    for I:=0 to High(Layouts) do AuthoredDetails(I);
    { A negative key below -1 carries the 23 usable balcony bits in one
      exact float. Reconstruct the eave from the flat height (cm) and keep
      a nine-bit room seed. No extra per-vertex stream on ordinary houses.
      This must precede PrepareAuthoredPanes, which reuses VertexFace. }
    if AuthoredBalconies>0 then for I:=0 to Mesh.VertexCount-1 do begin
      F:=VertexFace[I];
      if (F<0) or (Frames[F].BalconyFloors=0) then Continue;
      Height:=Info[I*4]+Info[I*4+1];
      if (Height<1) or (Height>327) then Continue;
      Info[I*4+1]:=Round(Height*100)*512+(Trunc(Frames[F].Seed) and 511);
      Info[I*4+3]:=-1-Integer(Frames[F].BalconyFloors shr 1);
    end;
    if HasAuthoredGlass then PrepareAuthoredPanes;
    { A shorter entrance wall must get its ground contact BEFORE trim on the
      primary facade consumes the house budget. }
    for F:=0 to High(Frames) do if Frames[F].Entrance then begin
      Frame:=Frames[F];H:=Frame.House;
      if not Frame.DoorBounds(DoorLo,DoorHi) then Continue;
      { Always spend the next available box on the entrance. A long blank
        side, plinth trim or rainwater fittings used to consume its budget. }
      if (Houses[H].DetailTriangles+12>Houses[H].DetailBudget) or
        (DI div 4+12>BUILDING_DETAIL_MAX_TRIANGLES) then Continue;
      if (Houses[H].DetailTriangles+120<=Houses[H].DetailBudget) and
        (DI div 4+120<=BUILDING_DETAIL_MAX_TRIANGLES) then begin
        if Frame.Office then P:=Vector3(0.245,0.276,0.285)
        else P:=BuildingFrameColor(Houses[H].Seed);
        Box(Frame,DoorLo.X-0.07,0,DoorLo.X,DoorHi.Y+0.07,0.006,0.09,P,0.58);
        Box(Frame,DoorHi.X,0,DoorHi.X+0.07,DoorHi.Y+0.07,0.006,0.09,P,0.58);
        Box(Frame,DoorLo.X,DoorHi.Y,DoorHi.X,DoorHi.Y+0.07,0.006,0.09,P,0.58);
        AtlasPart:=Default(TArchComponent);AtlasPart.Kind:=acEntrance;
        AtlasPart.X:=(DoorLo.X+DoorHi.X)*0.5;AtlasPart.Y:=0;AtlasPart.Z:=0.008;
        AtlasPart.W:=DoorHi.X-DoorLo.X+0.57;AtlasPart.H:=DoorHi.Y+0.28;AtlasPart.D:=0.86;
        AtlasPart.Count:=1;AtlasPart.Color:=$646866;AtlasPart.Roughness:=0.65;
        AtlasPart.Style:=Trunc(Houses[H].Seed) mod 2;
        if AddAtlasPart(Frame,AtlasPart) then begin
          Frames[F].CanopyDepth:=AtlasPart.Z+AtlasPart.D;
          if AtlasPart.Style=1 then Frames[F].CanopyRise:=0.26
          else Frames[F].CanopyRise:=0.37;
          Continue;
        end;
      end;
      Frames[F].CanopyDepth:=0.79;
      Frames[F].CanopyRise:=0.26;
      Box(Frame,DoorLo.X-0.28,DoorHi.Y+0.08,DoorHi.X+0.28,DoorHi.Y+0.19,
         0.008,0.79,Vector3(0.35,0.37,0.36),0.65);
    end;
    for Pass:=0 to 1 do
    for F:=0 to High(Frames) do
    begin
      Frame:=Frames[F]; H:=Frame.House;
      if Frame.Authored>=0 then Continue;
      if (Pass=0)<>(Houses[H].PrimaryFace=F) then Continue;
      if Houses[H].DetailTriangles>=Houses[H].DetailBudget then Continue;
      if not Frame.Rectangular then Continue;
      Width:=Frame.U.Length; FloorHeight:=Frame.V.Y;
      MinX:=Frame.MinUV.X*Width; MaxX:=Frame.MaxUV.X*Width;
      MinY:=Frame.MinUV.Y*FloorHeight; MaxY:=Frame.MaxUV.Y*FloorHeight;
      Height:=MaxY-MinY;
      if (MaxX-MinX<2) or (Height<2.3) or (Frame.MinUV.Y>0.02) then Continue;
      HasDoor:=Frame.DoorBounds(DoorLo,DoorHi);
      { Foundation ledge and eaves follow this wall, never bridge a courtyard. }
      Box(Frame,MinX,MaxY-0.13,MaxX,MaxY,0.006,0.14,Vector3(0.65,0.64,0.59),0.87);
      if HasDoor then
      begin
        { The material carries the same fixture at distance. Negative roughness
          marks the diffuser in the shared detail mesh; its magnitude is roughness. }
        Box(Frame,DoorHi.X+0.077,DoorHi.Y-0.335,DoorHi.X+0.323,DoorHi.Y-0.025,
          0.008,0.10,Vector3(0.18,0.20,0.21),0.62);
        BeforeLens:=DI;
        Box(Frame,DoorHi.X+0.108,DoorHi.Y-0.295,DoorHi.X+0.292,DoorHi.Y-0.078,
          0.10,0.15,Vector3(0.75,0.76,0.67),-0.42);
        Frames[F].RaisedLens:=DI>BeforeLens;
        Box(Frame,MinX,MinY+0.06,DoorLo.X-0.07,MinY+0.26,0.006,0.075,Vector3(0.40,0.39,0.36),0.93);
        Box(Frame,DoorHi.X+0.07,MinY+0.06,MaxX,MinY+0.26,0.006,0.075,Vector3(0.40,0.39,0.36),0.93);
      end else
        Box(Frame,MinX,MinY+0.06,MaxX,MinY+0.26,0.006,0.075,Vector3(0.40,0.39,0.36),0.93);
      WallDrain(F);
      Recesses(Frame);
      AddedWindows:=0;
      { Reserve cornices/pipes for every facade before distributing window trim.
        A long first facade must not consume every detail on the visible side. }
      WindowLimit:=Max(0,Min(12,(Houses[Frame.House].DetailBudget-
        Houses[Frame.House].FacadeCount*36-72) div (48*Max(1,Houses[Frame.House].FacadeCount))));
      for VCell:=Max(0,Ceil(Frame.MinUV.Y)) to Min(1,Floor(Frame.MaxUV.Y+0.001)-1) do
        for UCell:=Ceil(Frame.MinUV.X) to Floor(Frame.MaxUV.X+0.001)-1 do
        begin
          if HasDoor and (UCell=Frame.EntranceBay) and (VCell=0) then Continue;
          if (VCell>0) and (SectionAt(Frame,UCell)<>0) then Continue;
          HouseLimit:=Houses[Frame.House].DetailTriangles+48>Houses[Frame.House].DetailBudget;
          if (AddedWindows>=WindowLimit) or HouseLimit or (DI div 4+48>BUILDING_DETAIL_MAX_TRIANGLES) then Break;
          WindowDetail(Frame,UCell,VCell); Inc(AddedWindows);
        end;
      { Occasional small first-floor balconies, restricted to masonry houses.
        Reserve all 5 boxes together: a budget limit cannot leave half a railing. }
      if not Frame.Office and (Frame.Material<>1) and (Height>7) and (Height<22) and (MaxX-MinX>7) and
        ((Trunc(Frame.Seed) mod 9)=0) and (SectionAt(Frame,Ceil(Frame.MinUV.X)+1)=0) and
        (Houses[Frame.House].DetailTriangles+60<=Houses[Frame.House].DetailBudget) and
        (DI div 4+60<=BUILDING_DETAIL_MAX_TRIANGLES) then
      begin
        P:=Vector3((Ceil(Frame.MinUV.X)+1.5)*Width,FloorHeight+0.18*FloorHeight,0);
        { A normal window receives a French guard, not an inaccessible deep
          platform. Prepared balcony doors can request complete balconies. }
        AtlasPart:=Default(TArchComponent);AtlasPart.Kind:=acRailing;
        AtlasPart.X:=P.X;AtlasPart.Y:=P.Y;AtlasPart.Z:=0.008;
        AtlasPart.W:=1.7;AtlasPart.H:=0.9;AtlasPart.D:=0.16;
        AtlasPart.Count:=1;AtlasPart.Color:=$606861;AtlasPart.Roughness:=0.65;
        AtlasPart.Style:=1;AddAtlasPart(Frame,AtlasPart);
      end;
      if DI div 4+12>BUILDING_DETAIL_MAX_TRIANGLES then Break;
    end;
    FinishDrainage;
    SetLength(EntryPads,EntryCount);
    SetLength(DetailVertices,DV); SetLength(DetailIndices,DI);
    SetLength(FDetailSpans,FDetailSpanCount);
  finally
    AtlasMesh.Free;
    Ids.Free; Faces.Free;
  end;
  {$if defined(MSWINDOWS) and not defined(OpenGLES)}
  if Mesh.TriangleCount>=4096 then begin
    SetLength(Cells,Length(Houses));
    for H:=0 to High(Houses) do
      Cells[H]:=BuildingCell(Houses[H].MinP,Houses[H].MaxP);
    for I:=0 to High(VertexHouse) do VertexHouse[I]:=Cells[VertexHouse[I]];
  end else VertexHouse:=nil;
  {$else}
  VertexHouse:=nil;
  {$endif}
  Bake:=TFacadeBake.Create(Mesh,Info,HasAuthoredGlass,VertexHouse,HasPanels);
end;

destructor TBuildingFacadeData.Destroy;
begin
  Bake.Free;
  inherited;
end;

procedure TBuildingFacadeData.AttachInfo(Geometry: TIndexedFaceSetNode);
var A: TFloatVertexAttributeNode;
begin
  A:=TFloatVertexAttributeNode.Create;
  A.NameField:='bldInfo'; A.NumComponents:=4;
  AssignStaticField(A.FdValue,Info); Geometry.FdAttrib.Add(A);
end;

procedure TBuildingDetailBatch.Allocate(VertexCount,IndexCount:Integer);
begin
  SetLength(P,VertexCount);SetLength(N,VertexCount);
  SetLength(Colors,VertexCount*4);
  SetLength(Normals,VertexCount*3);SetLength(Anchors,VertexCount*3);
  SetLength(Indices,IndexCount);
end;

procedure TBuildingDetailBatch.PutVertex(Index:Integer;const V:TBuildingDetailVertex);
var J:Integer;
begin
  P[Index]:=V.Position;N[Index]:=V.Normal;
  for J:=0 to 2 do begin
    Colors[Index*4+J]:=V.Color.Data[J];
    Normals[Index*3+J]:=V.Normal.Data[J];
    Anchors[Index*3+J]:=V.Anchor.Data[J];
  end;
  Colors[Index*4+3]:=V.Roughness;
end;

function TBuildingDetailBatch.Geometry:TIndexedFaceSetNode;
var Coord:TCoordinateNode;Norm:TNormalNode;
    CA,NA,AA:TFloatVertexAttributeNode;
    Data:TBuildingDetailBatch;
begin
  if Length(P)=0 then Exit(nil);
  Data:=Self;
  Coord:=TCoordinateNode.Create;ConsumeStaticField(Coord.FdPoint,Data.P);
  Norm:=TNormalNode.Create;ConsumeStaticField(Norm.FdVector,Data.N);
  CA:=TFloatVertexAttributeNode.Create; CA.NameField:='bldDetailColor'; CA.NumComponents:=4;
  ConsumeStaticField(CA.FdValue,Data.Colors);
  NA:=TFloatVertexAttributeNode.Create; NA.NameField:='bldDetailNormal'; NA.NumComponents:=3;
  ConsumeStaticField(NA.FdValue,Data.Normals);
  AA:=TFloatVertexAttributeNode.Create; AA.NameField:='bldDetailAnchor'; AA.NumComponents:=3;
  ConsumeStaticField(AA.FdValue,Data.Anchors);
  Result:=TIndexedFaceSetNode.Create;Result.Coord:=Coord;Result.Normal:=Norm;
  Result.Solid:=True;Result.NormalPerVertex:=True;
  ConsumeStaticField(Result.FdCoordIndex,Data.Indices);Result.SetAttrib([CA,NA,AA]);
  if Permanent then Result.X3DName:='BuildingStructure';
end;

function TBuildingFacadeData.DetailGeometry:TIndexedFaceSetNode;
var Batch:TBuildingDetailBatch;I:Integer;
begin
  Batch:=Default(TBuildingDetailBatch);
  Batch.Allocate(Length(DetailVertices),Length(DetailIndices));
  for I:=0 to High(DetailVertices) do Batch.PutVertex(I,DetailVertices[I]);
  if Length(DetailIndices)>0 then
    Move(DetailIndices[0],Batch.Indices[0],Length(DetailIndices)*SizeOf(LongInt));
  Result:=Batch.Geometry;
end;

procedure TBuildingFacadeData.PrepareDetailBatches(ReleaseSource:Boolean);
var Cells:TIdMap; Heads,Next,VertexCounts,IndexCounts:array of Integer;
    I,J,C,N,B,AtV,AtI,CX,CZ:Integer; Key:Int64; Center:TVector3; Permanent:Boolean;
    Span:TBuildingDetailSpan;
begin
  if Length(FDetailBatches)>0 then Exit;
  Heads:=nil;VertexCounts:=nil;IndexCounts:=nil;
  N:=FDetailSpanCount;
  if N=0 then Exit;
  Cells:=TIdMap.Create; Cells.Sorted:=True;
  try
    SetLength(Next,N);
    for B:=0 to N-1 do
    begin
      Center:=FDetailSpans[B].Center;
      CX:=Floor(Center.X/BUILDING_DETAIL_CELL);
      CZ:=Floor(Center.Z/BUILDING_DETAIL_CELL);
      Key:=(Int64(CX) shl 32) or Int64(LongWord(CZ));
      Permanent:=FDetailSpans[B].Permanent;
      Key:=Key*2+Ord(Permanent);
      J:=Cells.IndexOf(Key);
      if J<0 then
      begin
        C:=Length(Heads); SetLength(Heads,C+1);SetLength(VertexCounts,C+1);SetLength(IndexCounts,C+1);
        Heads[C]:=-1; Cells.Add(Key,C);
      end else C:=Cells.Data[J];
      Next[B]:=Heads[C]; Heads[C]:=B;
      Inc(VertexCounts[C],FDetailSpans[B].VertexCount);Inc(IndexCounts[C],FDetailSpans[B].IndexCount);
    end;
    SetLength(FDetailBatches,Length(Heads));
    for C:=0 to High(Heads) do
    begin
      FDetailBatches[C].Allocate(VertexCounts[C],IndexCounts[C]);
      FDetailBatches[C].Permanent:=FDetailSpans[Heads[C]].Permanent;
      AtV:=0; AtI:=0; B:=Heads[C];
      while B>=0 do
      begin
        Span:=FDetailSpans[B];
        for I:=0 to Span.VertexCount-1 do
          FDetailBatches[C].PutVertex(AtV+I,DetailVertices[Span.FirstVertex+I]);
        for I:=0 to Span.IndexCount-1 do
        begin
          J:=DetailIndices[Span.FirstIndex+I];
          if J<0 then FDetailBatches[C].Indices[AtI+I]:=-1
          else FDetailBatches[C].Indices[AtI+I]:=J-Span.FirstVertex+AtV;
        end;
        Inc(AtV,Span.VertexCount);Inc(AtI,Span.IndexCount);B:=Next[B];
      end;
    end;
  finally Cells.Free end;
  if ReleaseSource then begin
    DetailVertices:=nil;DetailIndices:=nil;
    FDetailSpans:=nil;FDetailSpanCount:=0;
  end;
end;

function TBuildingFacadeData.DetailGeometries:TBuildingDetailGeometryArray;
var C:Integer;
begin
  PrepareDetailBatches;
  Result:=nil;
  SetLength(Result,Length(FDetailBatches));
  for C:=0 to High(FDetailBatches) do Result[C]:=FDetailBatches[C].Geometry;
end;

end.

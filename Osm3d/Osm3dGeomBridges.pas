unit Osm3dGeomBridges;

{ overflow/range-проверки выключены намеренно (как в смежных модулях геометрии:
  упаковка/арифметика индексов рассчитывает на тот же режим). }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
{$codepage UTF8}

{ Bridges for the ground composite.
    1. BEFORE carving: road segments on bridges are excluded from carving so the
       ground under the bridge isn't cut by the road (the river ditch still is).
    2. AFTER carving: the bridge is built — deck = the same road in the GROUND
       COMPOSITE (same GROUND_MAT_FOR_ROAD[Kind], UV and winding as AppendWayRibbon);
       rails = fence geometry (a concrete fence both sides, full length).
  Bridge position is recomputed from terrain (PlaceBridge), not taken from OSM: a high
  bridge spans flat at Y=max(endHeights) with horizontal extension or a ramp down; a low
  bridge spans at HR+BRIDGE_LOW_CLEAR_M with ramps both sides. So CenterY is per-vertex
  (flat on the span, descending on ramps). }

interface

uses
  Classes,
  SysUtils,
  Math,
  CastleVectors,
  Osm3dGeoMath,           { TLatLon, TLocalProjection, TXZ / TXZArray, TLogProc }
  Osm3dGeomMesh,          { TMesh, TMeshVertex, MakeUV }
  Osm3dOsmData,           { TOSMDataset / TOSMWay / TOSMNode / TOSMTags }
  Osm3dGeomTerrain,       { TTerrainSampler, TBridgeSpanMask }
  Osm3dFitHeightLayer,    { TFitHeightLayer — верхний уровень FIT для настила }
  Osm3dGeomRoads,         { TRoadBuilder, TRoadParams, OsmWayIsBridge, TRoadMeshes }
  Osm3dGeomFences,        { TFenceMeshes, TFenceTileAnchor, FenceUVWidth, fmConcrete }
  Osm3dGroundComposite,   { TGroundCompositeMesh, GROUND_MAT_FOR_ROAD, TGroundMaterialId }
  Osm3dCarveGround,       { CaptureMeshBoundaryInt — пересборка IntRings после клипа }
  Osm3dStudioLog          { LOGGING_ENABLED — общий master-флаг логирования }
  {$IFDEF IAM_LIVE}, Osm3dIamLive{$ENDIF}
,
  Osm3dOsmIndex, Osm3dBridgeDetails;     { shared road index and baked bridge members }

const
  { Высота бетонного парапета над настилом, м. }
  BRIDGE_RAIL_HEIGHT_M = 1.10;
  { Отступ перил от края настила, чтобы парапет стоял НА плите. }
  BRIDGE_RAIL_INSET_M  = 0.15;
  BRIDGE_SLAB_M        = 0.28;
  BRIDGE_ROAD_GAP_M    = 6.10;  { surface to surface, including girders }
  { Мосты короче этого (по проекции) игнорируются — случайный bridge=yes на
    30-см перемычке только засорил бы сцену. }
  BRIDGE_MIN_LEN_M     = 1.0;
  { Deck lift above terrain: avoids vertex-pool welding (eps 1 mm) and z-fight at the seam. }
  BRIDGE_DECK_LIFT_M   = 0.25;
  { Настил заходит на дорогу на столько с каждого конца — закрывает поперечный
    шов на стыке (иначе настил просто упирается в дорогу встык). }
  BRIDGE_DECK_OVERLAP_M = 2.5;
  { Уклон заезда/съезда (наклонной секции), градусы: секция идёт от высоты
    пролёта вниз с этим уклоном до встречи с рельефом. }
  BRIDGE_RAMP_SLOPE_DEG = 6.0;
  { Low/high threshold AND the low-bridge span height above river level HR.
    Both ends within this above HR -> low bridge (span at HR + this). }
  BRIDGE_LOW_CLEAR_M   = 1.0;
  { Шаг маршей вдоль оси (HR, горизонтальный луч, заезд), м. }
  BRIDGE_RAY_STEP_M    = 0.5;
  { Approach turn sharper than this (deg) at an end node = "bridge misses it": that
    end is pulled toward centre and the ramp goes straight along the axis. }
  BRIDGE_SHARP_TURN_DEG = 45.0;
  { Габарит НАД ж/д для теговых мостов, пересекающих железную дорогу. Нормы:
    AREMA — мин. 23 фута (~7.0 м) над головкой рельса; California PUC GO 26-D —
    22'6" мин / 23'4" рек. (~6.9–7.1 м); на электрифицированных линиях больше
    (запас на контактную сеть). 10 м — консервативная «высокая» отметка. }
  BRIDGE_RAIL_CROSS_CLEAR_M = 10.0;
  { ПОПЕРЕЧНЫЙ запас маски пролёта сверх габарита настила, м — участвует лишь
    в max() с полным FIT-коридором (актуален только для настилов шире коридора).
    ПРОДОЛЬНО вырез строго между торцами пролёта (EndM=0 в CollectSpanMask):
    за торцом сразу насыпь подхода, дорога и пятка настила стыкуются на её
    уровне; продольный запас клал за торец полосу DEM — полотно подхода и
    пятка ныряли в вырез, щель на краях моста. }
  BRIDGE_SPAN_MASK_MARGIN_M = 3.0;

type
  TSingleArray = array of Single;
  TDeckTrack = record
    WayId: Int64;
    Offset, Gauge, Drift: Single;
    Nodes:array[0..1] of TXZ; { original axis ends before squaring the deck }
  end;

  TBridgeDeckSection=record
    Positive,Negative:TXZ;
    OpenSide:ShortInt;  { seam with adjacent lane on segment i to i+1 }
    MergeStripe:Boolean;
    { Only a fork on the interior of a through way has two widths
      at one station. The main section spans both lanes on the single
      side. Tip is the shared edge on the dual side of the fork. }
    HasTip:Boolean;
    Tip:TXZ;
    WalkPositive,WalkNegative:Boolean;
  end;
  TBridgeDeckSections=array of TBridgeDeckSection;

  { One parsed bridge ready for geometry. Center = deck centreline in local XZ after
    position recompute; CenterY[i] = deck height at vertex i (lift included); AccumLen[i] =
    run along the 3D centreline for V. Width/Mat/UV* from ParseRoadParams, so the deck
    samples the same atlas cell as the road. }
  TBridgeSpec = record
    WayId:    Int64;
    { Сквозной номер моста (порядковый среди принятых) — для лога и нумерации
      речных табличек при LOGGING_ENABLED. }
    Num:      Integer;
    Center:   TXZArray;
    CenterY:  TSingleArray;
    AccumLen: TSingleArray;
    Width:    Single;
    OneWayLanes: Integer; { zero if the deck is not one-way }
    Mat:      TGroundMaterialId;
    UVScaleY: Single;
    UVMinX:   Single;
    UVMaxX:   Single;
    { id примыкающих дорог за концами (выбранных FindApproach) — по ним
      подрезается полотно ровно под стык с настилом до карвинга; 0 — тупик
      (примыкающей дороги нет, резать нечего). }
    EndNodes:array[0..1] of Int64;
    { A tunnel can be split into OSM ways at a change of name or width.
      An internal section has neither a portal nor an approach trench. }
    TunnelJoint:array[0..1] of Boolean;
    TunnelHeadroom:Single; { zero selects ordinary road clearance }
    ApproachWidth:array[0..1] of Single;
    { Projected roads continuing beyond the abutments, used only while
      resolving clearances. Road ribbon IDs may span several OSM ways. }
    GroundApproach:array[0..1] of TXZArray;
    ApprStartWayId: Int64;
    ApprEndWayId:   Int64;
    { Limits for cutting the connected way, measured back to its OSM node. }
    StartReach, EndReach: Single;
    { Название реки/водотока под мостом (тег name пересекаемого waterway), ''
      если река без имени или пролёт ничего не пересекает. Для речных табличек
      «р. …» у концов моста (Center[0] / Center[High]). }
    RiverName: string;
    { «Одна геометрия» с дорогой (FIT-мост): чейнов-съездов и пяток-перекрытий
      нет, настил начинается ровно в сечении торца way на высоте полотна БЕЗ
      лифта — крайний ряд вершин настила совпадает по XZ и Y со срезом дороги
      и сваривается с ним в пуле композита (стык без щели/бугра по построению).
      Выравнивание дорог прижимает полотно в этом сечении к той же высоте
      (TDeckJoint в Osm3dGeomBuilder). ClipRoadsUnderDecks режет подход в
      том же сечении (полотно не уходит под палубу). }
    WeldJoints: Boolean;
    DryBanks, IsRiver, BankSpan, Overpass, OverRail, SpansChannel: Boolean;
    Sections: TBridgeDeckSections;
    Details: TBridgeDetails;
    Layer: Integer;
    LayerMissing, ExplicitDetails: Boolean;
    { The inner edge of a sidewalk sharing a motor deck. Sign follows
      the sidewalk direction, which can be opposite to the road. }
    CurbSign: Integer;
    MedianWith:Int64; { adjacent road that owns the same edge, zero if none }
    CurbEdge, GuardEdge: TXZArray;
    { Ground walk joining the side at a seam of a named sidewalk. }
    WalkOpening, WalkHeight:array[0..1] of Single;
    { Only a fitted sidewalk projecting past its owner's abutment. }
    WalkApproach:array[0..1] of Int64;
    WalkLift:Single;
    TramGauge: Single;
    SplitBridgeName,BridgeName: string;
    CommonDeck: Boolean;
    SharedLanding:Boolean; { paired tram deck or a fitted bank sidewalk }
    OutlineId:Int64; { closed man_made=bridge sharing both end nodes }
    { For a pair of opposed carriageways the two decks meet along this
      median. BankNode retains the original cross-section of each road. }
    Median, BankNode: array[0..1] of TXZ;
    BankWidth: Double;
    { A through ribbon meeting a multi-lane fork can move inward by
      one whole lane. Its old cross-section is kept in BankNode. }
    JoinedTaper:array[0..1] of Boolean;
    Tracks: array of TDeckTrack;
  end;
  TBridgeSpecArray = array of TBridgeSpec;

  TBridgeBuilder = class
  public
    { Only explicitly photo-grouped parts of the same physical bridge share
      a deck. Unrelated nearby or crossing bridges keep their own heights. }
    class procedure AlignDetailDeckGroups(var Specs:TBridgeSpecArray); static;
    class function LevelDryBanks(Span,EdgeA,EdgeB,RawA,RawB,RoadA,RoadB:Single):Boolean; static;
    class function BankLevels(Span,HalfWidth,Y0,Y1,Top:Single;
      out A,B:Single):Boolean; static;
    class procedure PairCarriageways(var Specs:TBridgeSpecArray); static;
    class procedure ShapeBankDeck(var S:TBridgeSpec); static;
    class procedure AppendPathPassages(const Specs:TBridgeSpecArray;
  const Roads:TRoadCenterlineSegArray;Dataset:TOSMDataset;
  Sampler:TTerrainSampler;Projection:TLocalProjection;
  var Ramps:TTunnelApproachSegArray); static;
    class procedure EmbedTramTracks(var Specs:TBridgeSpecArray); static;
    class procedure JoinWalkways(var Specs:TBridgeSpecArray); static;
    class procedure RemoveFoldedCorners(var C:TXZArray;var Y:TSingleArray;Width:Single); static;
    { Build the slab and its longitudinal fascia in the visual mesh. Works on
      cached composites too; never enters the wheel ground-height index. }
    class function BuildUnderside(Composite:TGroundCompositeMesh;
      const BridgeWayIds:array of Int64;const Offset:TVector3):TMesh; static;
    { Найти в датасете мостовые пути (OsmWayIsBridge + реальный класс дороги)
      и разобрать каждый в TBridgeSpec. Чистая функция — геометрию не пишет.
      AFitLayer (опц.) — второй слой высот: верхний уровень (настил) ставит
      плоскую плиту на приведённую FIT-высоту (там реально ехали), а не на
      рельеф; съезды спускаются к DEM-подходам. nil = настил по рельефу. }
    class function Collect(Dataset: TOSMDataset; Projection: TLocalProjection;
      Sampler: TTerrainSampler; LogProc: TLogProc;
      ARoadIdx: TOsmRoadIndex = nil;
      AFitLayer: TFitHeightLayer = nil;
      const RoadSegs: TRoadCenterlineSegArray = nil): TBridgeSpecArray; static;

    { Маска пролётов мостов (осевые OSM-мостов в мировых XZ + полуширина) для
      строителя террейна: под пролётом земля берётся по чистому DEM / нижнему
      уровню, без насыпи-двойника. Снимается ДО постройки террейна (рельеф не
      нужен — только геометрия way). AMarginM расширяет коридор за габарит
      настила. }
    class function CollectSpanMask(Dataset: TOSMDataset;
      Projection: TLocalProjection;
      AMarginM: Single = BRIDGE_SPAN_MASK_MARGIN_M): TBridgeSpanMask; static;

    { Записать настилы в композит (материал дороги) и бетонные парапеты в меши
      заборов (только при GenerateFences). Меняет Composite (append + TrimArrays)
      и Fences (append вершин + якоря тайлов). }
    class procedure Emit(const Specs: TBridgeSpecArray;
      Composite: TGroundCompositeMesh; var Fences: TFenceMeshes;
      GenerateFences: Boolean; LogProc: TLogProc;
      const RoadSegs: TRoadCenterlineSegArray = nil;
      PaintedSpans:Boolean=False); static;

    { Настил одного спека в композит (дорожный материал/UV/намотка дороги).
      Public для Osm3dGeomTunnels: нижнее полотно туннеля — тот же настил
      по построению, только опущенный под рельеф (перил там нет). }
    class procedure EmitDeck(const Spec: TBridgeSpec;
      Composite: TGroundCompositeMesh); static;

    { Черновая подрезка перед карвингом сохраняет одну ячейку на округление.
      После выравнивания Emit режет остаток по точной кромке настила.
      Здесь режем TMesh + UVMesh и пересобираем IntRings, иначе
      int-карв по старым кольцам снова кладёт асфальт под пролёт.
      Поперечник в сечении посадки: оставляется внешняя (от моста)
      половина; новые треугольники среза остаются в дорожном меше →
      композит земли. Под пролётом после удаления полотна виден landuse/
      terrain (материал контакта). Поперечные дороги (другой OsmId) не
      трогаются. }
    class procedure ClipRoadsUnderDecks(const Specs: TBridgeSpecArray;
      var Roads: TRoadMeshes; LogProc: TLogProc); static;

    { Collect + Emit. Единственная точка входа, которую дёргает билдер. }
    class procedure BuildAll(Dataset: TOSMDataset; Projection: TLocalProjection;
      Sampler: TTerrainSampler; Composite: TGroundCompositeMesh;
      var Fences: TFenceMeshes; GenerateFences: Boolean;
      LogProc: TLogProc; AFitLayer: TFitHeightLayer = nil); static;
  end;

procedure SectionEdges(const Row:TBridgeDeckSection;OpenSide:Integer;
  out Positive,Negative:TXZ);inline;
function BridgeEndFrame(const S:TBridgeSpec;Row:Integer;
  out Mid,Outward:TXZ;out Width:Double):Boolean;

implementation

uses Generics.Collections, Osm3dGeomSurface, Osm3dVehicleData, Osm3dWaterLevel,
  Osm3dBridgeLevels, Osm3dJoinedDecks, Osm3dBridgeMedian, Osm3dRoadSurface, Osm3dBridgeWalkways, Osm3dBridgeTramways, Osm3dLandmarks;

procedure SectionEdges(const Row:TBridgeDeckSection;OpenSide:Integer;
  out Positive,Negative:TXZ);
begin
  Positive:=Row.Positive;Negative:=Row.Negative;
  if Row.HasTip then begin
    if OpenSide>0 then Positive:=Row.Tip
    else if OpenSide<0 then Negative:=Row.Tip
  end
end;

function BridgeEndFrame(const S:TBridgeSpec;Row:Integer;
  out Mid,Outward:TXZ;out Width:Double):Boolean;
var Inner:Integer;L:Double;
begin
  Result:=False;
  if (Length(S.Center)<2) or ((Row<>0) and (Row<>High(S.Center))) then Exit;
  if Length(S.Sections)=Length(S.Center) then with S.Sections[Row] do begin
    Mid.X:=(Positive.X+Negative.X)*0.5;Mid.Z:=(Positive.Z+Negative.Z)*0.5;
    Outward.X:=Negative.Z-Positive.Z;Outward.Z:=Positive.X-Negative.X;
    L:=Hypot(Outward.X,Outward.Z);Width:=L;
    if Row=0 then L:=-L
  end else begin
    Mid:=S.Center[Row];Width:=S.Width;
    if Row=0 then Inner:=1 else Inner:=Row-1;
    Outward.X:=Mid.X-S.Center[Inner].X;Outward.Z:=Mid.Z-S.Center[Inner].Z;
    L:=Hypot(Outward.X,Outward.Z)
  end;
  if Abs(L)<1e-8 then Exit;
  Outward.X/=L;Outward.Z/=L;Result:=True
end;

class function TBridgeBuilder.BuildUnderside(Composite:TGroundCompositeMesh;
  const BridgeWayIds:array of Int64;const Offset:TVector3):TMesh;
var Ways:specialize TDictionary<Int64,Boolean>; I,J,Tri,Id,Base:Integer;
  V:TMeshVertex; A,B,C,N:TVector3;
  procedure Fascia(U,W:Integer);
  var P,Q,Outward,Drop:TVector3; Start:Integer; TexU,TexW:TVector2;
    procedure Put(const Point:TVector3;D:Single);
    begin
      V.Position:=Point;V.Normal:=Outward;V.UV:=Vector2(D,0);
      Result.AddVertex(V)
    end;
  begin
    { Across the strip U changes, along its edge only V changes. End caps
      are welded into a bank or a continuation. Never cover the diagonal. }
    TexU:=Composite.UVOf(U); TexW:=Composite.UVOf(W);
    if (Abs(TexU.X-TexW.X)>0.00001) or (Abs(TexU.Y-TexW.Y)<0.00001) then Exit;
    P:=Composite.PositionOf(U)+Offset;Q:=Composite.PositionOf(W)+Offset;
    Outward:=Vector3(P.Z-Q.Z,0,Q.X-P.X);
    if Outward.LengthSqr<1e-10 then Exit;
    Outward:=Outward.Normalize; Drop:=Vector3(0,BRIDGE_SLAB_M,0);
    Start:=Result.VertexCount;V.OsmId:=Composite.OsmIdOf(U);
    Put(P,TexU.Y);Put(P-Drop,TexU.Y);Put(Q-Drop,TexW.Y);Put(Q,TexW.Y);
    Result.AddQuad(Start,Start+1,Start+2,Start+3)
  end;
begin
  Result:=nil;
  if (Composite=nil) or (Length(BridgeWayIds)=0) then Exit;
  Ways:=specialize TDictionary<Int64,Boolean>.Create;
  try
    for I:=0 to High(BridgeWayIds) do Ways.AddOrSetValue(BridgeWayIds[I],True);
    for Tri:=0 to Composite.TriangleCount-1 do
    begin
      Id:=Composite.Indices[Tri*3];
      if not (Composite.MatIdOf(Id) in [24..29]) or
         not Ways.ContainsKey(Composite.OsmIdOf(Id)) then Continue;
      A:=Composite.PositionOf(Id)+Offset;
      B:=Composite.PositionOf(Composite.Indices[Tri*3+1])+Offset;
      C:=Composite.PositionOf(Composite.Indices[Tri*3+2])+Offset;
      N:=TVector3.CrossProduct(B-A,C-A);
      if (N.Y<=0) or (N.LengthSqr<1e-12) then Continue;
      if Result=nil then Result:=TMesh.Create('bridge_underside');
      Base:=Result.VertexCount;
      for J:=0 to 2 do
      begin
        Id:=Composite.Indices[Tri*3+J]; V:=Default(TMeshVertex);
        V.Position:=Composite.PositionOf(Id)+Offset; V.Position.Y-=BRIDGE_SLAB_M;
        V.Normal:=-Composite.NormalOf(Id);
        V.UV:=Vector2(Composite.UVOf(Id).Y,0); { blank concrete facade strip }
        V.OsmId:=Composite.OsmIdOf(Id);
        Result.AddVertex(V);
      end;
      Result.AddTriangle(Base,Base+2,Base+1);
      { The road surface receives shadows but is excluded from the raster
        caster pass. The light sees the back of this soffit. Close it in
        both directions, reusing the three vertices and the same batch. }
      Result.AddTriangle(Base,Base+1,Base+2);
      for J:=0 to 2 do Fascia(Composite.Indices[Tri*3+J],Composite.Indices[Tri*3+(J+1) mod 3]);
    end;
  finally Ways.Free end;
end;

{ ----------------------------------------------------------------- helpers }

{ Высота рельефа в (X,Z) c защитой от NaN/Inf и от отсутствия сэмплера —
  общий SampleTerrainYXZ в Osm3dGeomTerrain.
  СКОРРЕКТИРОВАННЫЙ сэмплер (SampleAtXZ): маска пролётов уже сделала землю ПОД
  пролётом равной чистому DEM / нижней дороге (воздух под мостом), а НА подходах
  оставила уровень насыпи (FIT). Поэтому:
    • TerrainMin/Max под пролётом = естественный DEM (долина) → воздух;
    • посадка съездов на подходах = уровень насыпи (FIT) → настил стыкуется с
      дорогой на насыпи, а не «съезжает» к сырому DEM.
  Сырой DEM (SampleRawAtXZ) тут НЕ нужен — его роль под пролётом выполняет
  маска в скорректированной поверхности.
  Перпендикуляры/смещённые ломаные — общие PerpAt/OffsetPolyline в Osm3dGeoMath. }

{ Найти примыкающую дорогу за концевым узлом моста и собрать её ломаную НАРУЖУ.
  Из всех дорожных путей (Kind<>rkNone, кроме самого моста), содержащих этот
  узел, берём тот (и направление обхода), чей первый сегмент максимально
  коллинеарен оси моста наружу (axOutDx,axOutDz) — «продолжение той же дороги»
  на стыке/перекрёстке. Appr[0] — сам узел, дальше наружу до MaxArc. Пусто,
  если дороги нет (тупик за мостом). }
procedure FindApproach(Dataset: TOSMDataset; Projection: TLocalProjection;
  SelfWayId, EndNodeId: Int64; axOutDx, axOutDz, MaxArc: Double;
  AIdx: TOsmRoadIndex;
  out Appr: TXZArray; out ApprWayId, NeighborId: Int64);
var
  W, bestWay: TOSMWay;
  rp: TRoadParams;
  p, bestP, bestStep, step, idx, cnt: Integer;
  nd0: TOSMNode;
  q0: TVector3;
  ddx, ddz, dl, bestDot, cum, lastX, lastZ, curX, curZ: Double;
  AdjLst: TRoadAdjArray;

  procedure ConsiderNeighbor(W2: TOSMWay; pp, nstep: Integer);
  var a, b: TOSMNode; pa, pb: TVector3; ex, ez, el, dd: Double;
  begin
    a := Dataset.FindNode(W2.NodeRefs[pp]);
    b := Dataset.FindNode(W2.NodeRefs[pp + nstep]);
    if (a = nil) or (b = nil) then Exit;
    pa := NodePlanePos(Dataset, a, Projection);   { int-first }
    pb := NodePlanePos(Dataset, b, Projection);
    ex := pb.X - pa.X; ez := pb.Z - pa.Z; el := Sqrt(ex*ex + ez*ez);
    if el < 1e-9 then Exit;
    dd := (ex/el)*axOutDx + (ez/el)*axOutDz;
    if dd > bestDot then begin bestDot := dd; bestWay := W2; bestP := pp; bestStep := nstep; end;
  end;

begin
  Appr := nil;
  ApprWayId := 0; NeighborId:=0;
  if (Dataset = nil) or (Dataset.Ways = nil) or (Projection = nil) then Exit;
  bestWay := nil; bestDot := -2.0; bestP := -1; bestStep := 0;

  if AIdx <> nil then
  begin
    { единый индекс (Osm3dOsmIndex): adjacency «узел → дорожные ways» —
      O(степени узла) вместо обхода ВСЕХ ways с ParseRoadParams на каждый
      конец каждого моста (на мостатых блоках это было ~14 с/блок).
      Adjacency уже отфильтрован по Kind<>rkNone, каждое вхождение узла
      (само-петли) — отдельная запись: семантика 1:1 со сканом ниже. }
    if AIdx.AdjOf(EndNodeId, AdjLst) then
      for p := 0 to High(AdjLst) do
      begin
        W := AdjLst[p].Way;
        if (W = nil) or (W.Id = SelfWayId) then Continue;
        if AdjLst[p].Pos > 0 then
          ConsiderNeighbor(W, AdjLst[p].Pos, -1);
        if AdjLst[p].Pos < High(W.NodeRefs) then
          ConsiderNeighbor(W, AdjLst[p].Pos, +1);
      end;
  end
  else
    for W in Dataset.Ways.Values do
    begin
      if W = nil then Continue;
      if W.Id = SelfWayId then Continue;
      rp := TRoadBuilder.ParseRoadParams(W.Tags);
      if rp.Kind = rkNone then Continue;
      for p := 0 to High(W.NodeRefs) do
      begin
        if W.NodeRefs[p] <> EndNodeId then Continue;
        if p > 0                then ConsiderNeighbor(W, p, -1);
        if p < High(W.NodeRefs) then ConsiderNeighbor(W, p, +1);
      end;
    end;

  if (bestWay = nil) or (bestStep = 0) then Exit;
  ApprWayId := bestWay.Id;
  NeighborId:=bestWay.NodeRefs[bestP+bestStep];

  SetLength(Appr, Length(bestWay.NodeRefs));
  cnt := 0; cum := 0.0; lastX := 0.0; lastZ := 0.0;
  idx := bestP; step := bestStep;
  while (idx >= 0) and (idx <= High(bestWay.NodeRefs)) do
  begin
    nd0 := Dataset.FindNode(bestWay.NodeRefs[idx]);
    if nd0 <> nil then
    begin
      q0 := NodePlanePos(Dataset, nd0, Projection);   { int-first }
      curX := q0.X; curZ := q0.Z;
      if cnt = 0 then
      begin
        Appr[cnt].X := curX; Appr[cnt].Z := curZ;
        lastX := curX; lastZ := curZ; Inc(cnt);
      end
      else
      begin
        ddx := curX - lastX; ddz := curZ - lastZ; dl := Sqrt(ddx*ddx + ddz*ddz);
        if dl >= 1e-4 then
        begin
          { Clip inside a sparse OSM segment, not at its far-away next node. }
          if cum + dl > MaxArc then
          begin
            curX := lastX + ddx * (MaxArc - cum) / dl;
            curZ := lastZ + ddz * (MaxArc - cum) / dl;
            dl := MaxArc - cum;
          end;
          cum := cum + dl;
          Appr[cnt].X := curX; Appr[cnt].Z := curZ;
          lastX := curX; lastZ := curZ; Inc(cnt);
          if cum >= MaxArc then Break;
        end;
      end;
    end;
    idx := idx + step;
  end;
  SetLength(Appr, cnt);
  if cnt < 2 then begin Appr := nil; ApprWayId := 0; end;   { дорога фактически кончилась сразу — тупик }
end;

{ A small crossing on a steep trail follows the two stream banks.
  A horizontal deck at the upper bank can otherwise grow a downhill ramp
  for dozens of metres across actual roads. Spread up to half a metre
  of the grade change into each approach via the normal deck joints. }
class function TBridgeBuilder.LevelDryBanks(Span,EdgeA,EdgeB,RawA,RawB,RoadA,RoadB:Single):Boolean;
begin
  { Only restore a low deck if two independent dry approaches and the
    terrain before water blending agree. Preserve hills and uneven banks. }
  Result:=(Span>=BRIDGE_MIN_LEN_M) and (Span<=55) and
    (Min(RawA-EdgeA,RawB-EdgeB)>=0.28) and (Max(RawA-EdgeA,RawB-EdgeB)<=2.8) and
    (Abs(RawA-RawB)<=Min(0.35,Span*0.025)) and (Abs(RoadA-RoadB)<=0.45) and
    (Abs(RoadA-RawA)<=0.24) and (Abs(RoadB-RawB)<=0.24)
end;

class function TBridgeBuilder.BankLevels(Span,HalfWidth,Y0,Y1,Top:Single;
  out A,B:Single):Boolean;
var D,Delta:Single;
begin
  Result:=False; A:=Y0; B:=Y1;
  if (Span<BRIDGE_MIN_LEN_M) or (Span>110.0) or (Top>Max(A,B)+0.4) then Exit;
  D:=Abs(B-A);
  if D<=Min(2.4,Span*0.055) then Exit(True);
  if (Span>16.0) or (HalfWidth>2.6) or (D>Min(2.4,Span*0.32)) then Exit;
  Delta:=Max(0.0,D-Span*0.135)*0.5;
  if Delta>0.52 then Exit;
  Delta:=Delta*Sign(B-A);
  A:=A+Delta; B:=B-Delta;
  Result:=True
end;

{ ----- Пересчёт реальной позиции моста (ДО карвинга) -----------------------
  Вход: COrig — спроецированная осевая (XZ), OrigLen — её длина; ApprStart/
  ApprEnd — ломаные примыкающих дорог за концами (от узла наружу, пусто если
  тупик). Выход: Center (XZ настила) и CenterY (высота на вершину, с подъёмом).

  Заезд/продление идут ВДОЛЬ ломаной примыкающей дороги (повторяя её поворот) и
  садятся на неё. Если дороги нет или поворот в узле круче BRIDGE_SHARP_TURN_DEG
  — этот конец стягивается к центру моста (горизонтальный пролёт укорачивается
  вплоть до 0), а заезд идёт прямо по оси вниз до земли. }
procedure PlaceBridge(const COrig: TXZArray; OrigLen: Single; DeckHalfW: Double;
  Sampler: TTerrainSampler; Projection: TLocalProjection;
  const ApprStart, ApprEnd: TXZArray;
  out Center: TXZArray; out CenterY: TSingleArray;
  BWayId: Int64 = 0; BNum: Integer = 0; BLog: TLogProc = nil;
  AMinClearance: Single = 0.0; AFitLayer: TFitHeightLayer = nil;
  AWeldOut: PBoolean = nil; AWaterCrossing: Boolean = False;
  ABankOut: PBoolean = nil; ADryOut:PBoolean = nil; AOverpass:Boolean=False);
var
  m, i, idx, ns, ne, flatN, totN, finalN, j: Integer;
  vhbS, vhbE, HR, Yspan, fitDeckY, roadY, bankStart, bankEnd: Single;
  haveFitDeck, bankSpan: Boolean;
  riverA,riverB:Single;
  fitP: Double;   { FIT-уровень вершины осевой настила (DeckTargetGeo) }
  rampTan, sharpCos, maxRamp, halfLen, cenX, cenZ, l: Double;
  axSdx, axSdz, axEdx, axEdz: Double;
  sox, soz, soy, eox, eoz, eoy: Double;
  ldx, ldz: Double; dmin, dmax, gt: Single; anyBelow: Boolean;   { только для лога }
  highBridge, startNeedsChain, endNeedsChain, allowExtS, allowExtE: Boolean;
  startReloc, endReloc, haveSO, haveEO: Boolean;
  scXZ, ecXZ, FXZ, FX2: TXZArray;
  scY, ecY, FY, FY2: TSingleArray;
  effS, effE: TXZ;

  function HAt(X, Z: Double): Single;
  begin
    HAt := SampleTerrainYXZ(Sampler, Projection, Single(X), Single(Z));
  end;

  { Высота рельефа под полотном в точке (cx,cz) с продольным направлением
    (dirx,dirz): максимум из трёх замеров — по оси и на обоих краях полотна
    (поперёк оси, на ±DeckHalfW; перпендикуляр (Dz,-Dx) как в PerpAt). Берём
    наибольшую, чтобы край настила не уходил под рельеф там, где земля поперёк
    оси выше, чем под самой осью. При нулевой ширине/направлении — одна точка. }
  function HMaxAcross(cx, cz, dirx, dirz: Double): Single;
  var dl, ox, oz: Double; hL, hR: Single;
  begin
    HMaxAcross := HAt(cx, cz);
    dl := Sqrt(dirx*dirx + dirz*dirz);
    if (dl < 1e-9) or (DeckHalfW <= 0) then Exit;
    ox :=  dirz/dl * DeckHalfW;
    oz := -dirx/dl * DeckHalfW;
    hL := HAt(cx + ox, cz + oz);
    hR := HAt(cx - ox, cz - oz);
    if hL > HMaxAcross then HMaxAcross := hL;
    if hR > HMaxAcross then HMaxAcross := hR;
  end;

  { A river surface is sampled through a 12 m feathered bank. Sampling
    that surface at an abutment makes both banks equal to the river. Use
    unmodified DEM heights there when they agree with the dry approaches. }
  function RiverBanks(out A,B:Single):Boolean;
  var H,Weight,DA,DB,Excess:Single;
  begin
    Result:=False;
    if (Sampler=nil) or (Projection=nil) or (Sampler.WaterLevels=nil) or
       (OrigLen<16) or (OrigLen>110) or (Length(ApprStart)<2) or (Length(ApprEnd)<2) then Exit;
    if not Sampler.WaterLevels.TargetAt(cenX,cenZ,H,Weight) or (Weight<0.98) then Exit;
    A:=Sampler.SampleRawAtXZ(Projection,COrig[0].X,COrig[0].Z);
    B:=Sampler.SampleRawAtXZ(Projection,COrig[m].X,COrig[m].Z);
    if (Min(A,B)<H+0.65) or (Max(A,B)>H+6) or
       (Yspan>Max(A,B)+0.4) then Exit;
    DA:=HAt(COrig[0].X+axSdx*WATER_BANK_BLEND_M,COrig[0].Z+axSdz*WATER_BANK_BLEND_M);
    DB:=HAt(COrig[m].X+axEdx*WATER_BANK_BLEND_M,COrig[m].Z+axEdz*WATER_BANK_BLEND_M);
    if (Abs(DA-A)>=1.15) or (Abs(DB-B)>=1.15) then Exit;
    { Two independent dry soundings. If the measured bank difference
      just exceeds the design grade, share that excess between the two
      landings. Rejecting both would place the deck at water level. }
    Excess:=Max(0.0,Abs(A-B)-0.055*OrigLen);
    if Excess>1.0 then Exit;
    Excess:=0.5*Sign(B-A)*Excess;
    A+=Excess;B-=Excess;
    Result:=True
  end;

  procedure RestoreDryBanks;
  var RA,RB,DA,DB:Single;
  begin
    if (Sampler=nil) or (Projection=nil) or (Sampler.WaterLevels=nil) or
       (OrigLen>55) or (Length(ApprStart)<2) or (Length(ApprEnd)<2) then Exit;
    RA:=Sampler.SampleRawAtXZ(Projection,COrig[0].X,COrig[0].Z);
    RB:=Sampler.SampleRawAtXZ(Projection,COrig[m].X,COrig[m].Z);
    if Min(RA-bankStart,RB-bankEnd)<0.28 then Exit;
    if (Sampler.WaterLevels.Apply(COrig[0].X,COrig[0].Z,RA)>RA-0.25) or
       (Sampler.WaterLevels.Apply(COrig[m].X,COrig[m].Z,RB)>RB-0.25) then Exit;
    DA:=HAt(COrig[0].X+axSdx*WATER_BANK_BLEND_M,COrig[0].Z+axSdz*WATER_BANK_BLEND_M);
    DB:=HAt(COrig[m].X+axEdx*WATER_BANK_BLEND_M,COrig[m].Z+axEdz*WATER_BANK_BLEND_M);
    if not TBridgeBuilder.LevelDryBanks(OrigLen,bankStart,bankEnd,RA,RB,DA,DB) then Exit;
    bankStart:=RA; bankEnd:=RB;
    if ADryOut<>nil then ADryOut^:=True
  end;

  function TerrainMinAlong: Single;
  var ii, tt, st: Integer; aax, aaz, bbx, bbz, sl, ff, px, pz: Double; hh, mn: Single;
  begin
    mn := HAt(COrig[0].X, COrig[0].Z);
    for ii := 0 to High(COrig) - 1 do
    begin
      aax := COrig[ii].X; aaz := COrig[ii].Z;
      bbx := COrig[ii+1].X; bbz := COrig[ii+1].Z;
      sl := Sqrt((bbx-aax)*(bbx-aax) + (bbz-aaz)*(bbz-aaz));
      st := Trunc(sl / BRIDGE_RAY_STEP_M) + 1;
      for tt := 0 to st do
      begin
        ff := tt / st;
        px := aax + (bbx-aax)*ff; pz := aaz + (bbz-aaz)*ff;
        hh := HAt(px, pz);
        if hh < mn then mn := hh;
      end;
    end;
    TerrainMinAlong := mn;
  end;

  { Самая ВЫСОКАЯ земля под всем пролётом (поперёк всей ширины настила). Шагаем
    вдоль осевой как TerrainMinAlong, но берём HMaxAcross (ось + оба края) и
    максимум. Это уровень РОВНОЙ плиты: на нём плита нигде не ниже рельефа —
    ни вдоль, ни поперёк, ни на одном из концов. }
  function TerrainMaxAlong: Single;
  var ii, tt, st: Integer; aax, aaz, bbx, bbz, ddx, ddz, sl, ff, px, pz: Double; hh, mx: Single;
  begin
    mx := HMaxAcross(COrig[0].X, COrig[0].Z, COrig[1].X - COrig[0].X, COrig[1].Z - COrig[0].Z);
    for ii := 0 to High(COrig) - 1 do
    begin
      aax := COrig[ii].X; aaz := COrig[ii].Z;
      bbx := COrig[ii+1].X; bbz := COrig[ii+1].Z;
      ddx := bbx - aax; ddz := bbz - aaz;
      sl := Sqrt(ddx*ddx + ddz*ddz);
      st := Trunc(sl / BRIDGE_RAY_STEP_M) + 1;
      for tt := 0 to st do
      begin
        ff := tt / st;
        px := aax + ddx*ff; pz := aaz + ddz*ff;
        hh := HMaxAcross(px, pz, ddx, ddz);
        if hh > mx then mx := hh;
      end;
    end;
    TerrainMaxAlong := mx;
  end;

  { Уровень настила по ВЕРХНЕМУ уровню FIT над пролётом (там реально ехали):
    медиана DeckTargetGeo по узлам исходной осевой COrig. False — FIT над
    мостом нет (мост не на маршруте) → плита остаётся по рельефу. }
  function FitDeckLevel(out AY: Single): Boolean;
  var
    ii, nfs, a2, b2: Integer;
    dy, vtmp: Double;
    LL: TLatLon;
    samp: array of Single;
  begin
    Result := False; AY := 0;
    if (AFitLayer = nil) or (not AFitLayer.Active) or (Projection = nil) then Exit;
    SetLength(samp, Length(COrig));
    nfs := 0;
    for ii := 0 to High(COrig) do
    begin
      LL := Projection.Unproject(Single(COrig[ii].X), Single(COrig[ii].Z));
      if AFitLayer.DeckTargetGeo(LL, dy) then
      begin
        samp[nfs] := Single(dy);
        Inc(nfs);
      end;
    end;
    if nfs = 0 then Exit;
    { медиана — сортировка вставками (узлов мало) }
    for a2 := 1 to nfs - 1 do
    begin
      vtmp := samp[a2]; b2 := a2 - 1;
      while (b2 >= 0) and (samp[b2] > vtmp) do
      begin samp[b2 + 1] := samp[b2]; Dec(b2); end;
      samp[b2 + 1] := Single(vtmp);
    end;
    AY := samp[nfs div 2];
    Result := True;
  end;

  { Sample just outside the span mask at the road joint. Distance is metric,
    independent of OSM node spacing (the next node may be kilometres away). }
  function ApproachRoadLevel(out AY: Single): Boolean;
  var yS, yE: Single; okS, okE: Boolean;

    function JointLevel(const AP: TXZArray; out Y: Single): Boolean;
    var k: Integer; remaining, dx, dz, len, f: Double;
    begin
      Result := False;
      remaining := BRIDGE_DECK_OVERLAP_M;
      for k := 1 to High(AP) do
      begin
        dx := AP[k].X - AP[k-1].X; dz := AP[k].Z - AP[k-1].Z;
        len := Sqrt(dx*dx + dz*dz);
        if len < 1e-9 then Continue;
        if (len >= remaining) or (k = High(AP)) then
        begin
          f := Min(remaining / len, 1.0);
          Y := HMaxAcross(AP[k-1].X + dx*f, AP[k-1].Z + dz*f, dx, dz);
          Exit(True);
        end;
        remaining := remaining - len;
      end;
    end;

  begin
    AY := 0;
    okS := JointLevel(ApprStart, yS);
    okE := JointLevel(ApprEnd, yE);
    Result := okS or okE;
    if okS and okE then AY := Max(yS, yE)
    else if okS then AY := yS
    else if okE then AY := yE;
  end;

  function ApproachOK(const AP: TXZArray; dx, dz: Double): Boolean;
  var ex, ez, el: Double;
  begin
    ApproachOK := False;
    if Length(AP) < 2 then Exit;
    ex := AP[1].X - AP[0].X; ez := AP[1].Z - AP[0].Z; el := Sqrt(ex*ex + ez*ez);
    if el < 1e-9 then Exit;
    ApproachOK := ((ex/el)*dx + (ez/el)*dz) >= sharpCos;
  end;

  { Search only the remaining ramp budget, including its exact endpoint.
    Refine the first terrain contact to avoid burying the joint by a full step.
    If the budget is exhausted, join the terrain there instead of extrapolating
    an unchecked descending deck underneath the rest of the road. }
  procedure RampHit(sx, sz, dx, dz, y0, limit: Double; out gx, gz, gy: Double);
  var d, lo, hi, mid: Double; k: Integer;
  begin
    lo := 0; d := 0;
    repeat
      d := Min(d + BRIDGE_RAY_STEP_M, limit);
      if y0 - rampTan*d <= HAt(sx + dx*d, sz + dz*d) then
      begin
        hi := d;
        for k := 1 to 12 do
        begin
          mid := (lo + hi) * 0.5;
          if y0 - rampTan*mid <= HAt(sx + dx*mid, sz + dz*mid)
            then hi := mid else lo := mid;
        end;
        d := hi;
        Break;
      end;
      lo := d;
    until d >= limit;
    gx := sx + dx*d; gz := sz + dz*d;
    gy := HAt(gx, gz);
  end;

  procedure FollowChain(const AP: TXZArray; Yspan: Single; allowExtend: Boolean;
    out oXZ: TXZArray; out oY: TSingleArray);
  var
    h, k, np, refine: Integer;
    vc: array of Double;
    tot, dd, limit, lo, hi, mid, ldx, ldz, ll, gx, gz, gy, qx, qz: Double;
    found: Boolean;

    procedure PointAtArc(d: Double; out ax, az: Double);
    var kk: Integer; segL, fr: Double;
    begin
      if d <= 0 then begin ax := AP[0].X; az := AP[0].Z; Exit; end;
      if d >= tot then begin ax := AP[h].X; az := AP[h].Z; Exit; end;
      for kk := 0 to h - 1 do
        if d <= vc[kk+1] then
        begin
          segL := vc[kk+1] - vc[kk];
          if segL < 1e-9 then fr := 0.0 else fr := (d - vc[kk]) / segL;
          ax := AP[kk].X + (AP[kk+1].X - AP[kk].X) * fr;
          az := AP[kk].Z + (AP[kk+1].Z - AP[kk].Z) * fr;
          Exit;
        end;
      ax := AP[h].X; az := AP[h].Z;
    end;

    procedure EmitUpToArc(d: Double; ramp: Boolean);
    var kk, c: Integer; ax, az: Double;
    begin
      oXZ := nil; oY := nil; c := 0;
      SetLength(oXZ, h + 2); SetLength(oY, h + 2);
      for kk := 1 to h do
        if vc[kk] < d - 1e-6 then
        begin
          oXZ[c].X := AP[kk].X; oXZ[c].Z := AP[kk].Z;
          if ramp then oY[c] := Single(Yspan - rampTan*vc[kk]) else oY[c] := Yspan;
          Inc(c);
        end
        else Break;
      PointAtArc(d, ax, az);
      oXZ[c].X := ax; oXZ[c].Z := az;
      if ramp then oY[c] := Single(Yspan - rampTan*d) else oY[c] := Yspan;
      Inc(c);
      SetLength(oXZ, c); SetLength(oY, c);
    end;

  begin
    oXZ := nil; oY := nil; vc := nil;
    h := High(AP);
    if h < 1 then Exit;
    SetLength(vc, h + 1);
    vc[0] := 0.0;
    for k := 1 to h do
      vc[k] := vc[k-1] + Sqrt((AP[k].X-AP[k-1].X)*(AP[k].X-AP[k-1].X) +
                              (AP[k].Z-AP[k-1].Z)*(AP[k].Z-AP[k-1].Z));
    tot := vc[h];
    if tot < 1e-6 then Exit;

    if allowExtend then
    begin
      found := False; dd := BRIDGE_RAY_STEP_M;
      while (dd <= halfLen) and (dd <= tot) do
      begin
        PointAtArc(dd, qx, qz);
        if HAt(qx, qz) >= Yspan then begin found := True; Break; end;
        dd := dd + BRIDGE_RAY_STEP_M;
      end;
      if found then begin EmitUpToArc(dd, False); Exit; end;
    end;

    limit := Min(maxRamp, tot);
    found := False; dd := 0; lo := 0;
    repeat
      dd := Min(dd + BRIDGE_RAY_STEP_M, limit);
      PointAtArc(dd, qx, qz);
      if (Yspan - rampTan*dd) <= HAt(qx, qz) then
      begin
        found := True; hi := dd;
        for refine := 1 to 12 do
        begin
          mid := (lo + hi) * 0.5;
          PointAtArc(mid, qx, qz);
          if Yspan - rampTan*mid <= HAt(qx, qz)
            then hi := mid else lo := mid;
        end;
        dd := hi;
        Break;
      end;
      lo := dd;
    until dd >= limit;
    EmitUpToArc(dd, True);
    if found or (tot >= maxRamp) then
    begin
      PointAtArc(dd, qx, qz);
      oY[High(oY)] := HAt(qx, qz);
      Exit;
    end;

    ldx := AP[h].X - AP[h-1].X; ldz := AP[h].Z - AP[h-1].Z; ll := Sqrt(ldx*ldx + ldz*ldz);
    if ll > 1e-9 then
    begin
      ldx := ldx/ll; ldz := ldz/ll;
      RampHit(AP[h].X, AP[h].Z, ldx, ldz, Yspan - rampTan*tot,
        maxRamp - tot, gx, gz, gy);
      np := Length(oXZ); SetLength(oXZ, np + 1); SetLength(oY, np + 1);
      oXZ[np].X := gx; oXZ[np].Z := gz; oY[np] := Single(gy);
    end;
  end;

  procedure StraightRamp(sx, sz: Double; Yspan: Single; dx, dz: Double;
    out oXZ: TXZArray; out oY: TSingleArray);
  var gx, gz, gy: Double;
  begin
    oXZ := nil; oY := nil;
    RampHit(sx, sz, dx, dz, Yspan, maxRamp, gx, gz, gy);
    SetLength(oXZ, 1); SetLength(oY, 1);
    oXZ[0].X := gx; oXZ[0].Z := gz; oY[0] := Single(gy);
  end;

  { Overlap "foot" of one deck end (start/finish mirror -> one helper). edgeIdx = end
    vertex, innerIdx = neighbour inward (sets the edge direction). Direction follows the
    approach road on a high dead end, else the edge segment. Foot Y = terrain but NOT above
    the slab edge (else a down-ramp onto the bridge). have=False = degenerate, no foot. }
  procedure ComputeFoot(edgeIdx, innerIdx: Integer; const Appr: TXZArray;
    needsChain: Boolean; axdx, axdz: Double; out ox, oz, oy: Double; out have: Boolean);
  var dvx, dvz, dl: Double;
  begin
    have := False;
    if highBridge and (not needsChain) and ApproachOK(Appr, axdx, axdz) then
      begin dvx := Appr[1].X - Appr[0].X; dvz := Appr[1].Z - Appr[0].Z; end
    else
      begin dvx := Center[edgeIdx].X - Center[innerIdx].X;
            dvz := Center[edgeIdx].Z - Center[innerIdx].Z; end;
    dl := Sqrt(dvx*dvx + dvz*dvz);
    if dl <= 1e-9 then Exit;
    ox := Center[edgeIdx].X + (dvx/dl)*BRIDGE_DECK_OVERLAP_M;
    oz := Center[edgeIdx].Z + (dvz/dl)*BRIDGE_DECK_OVERLAP_M;
    oy := HMaxAcross(ox, oz, dvx, dvz);
    { Пятку нельзя поднимать выше края плиты: если рельеф у пятки выше плиты
      (земля поднимается к мосту), пятка на рельефе дала бы съезд ВНИЗ на настил
      («от дороги вверх к настилу» -> «с дороги вниз на настил»). Держим на уровне
      края — настил остаётся РОВНЫМ, кромка уходит в склон (стык под землёй). В
      долине (рельеф НИЖЕ плиты) min ничего не меняет — заезд вверх сохраняется. }
    if oy > CenterY[edgeIdx] then oy := CenterY[edgeIdx];
    have := True;
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1611);{$ENDIF}
  Center := nil; CenterY := nil;
  if AWeldOut <> nil then AWeldOut^ := False;
  if ADryOut<>nil then ADryOut^:=False;
  scXZ := nil; ecXZ := nil; FXZ := nil; scY := nil; ecY := nil; FY := nil; FX2 := nil; FY2 := nil;
  m := High(COrig);
  if m < 1 then
  begin
    Center := Copy(COrig, 0, Length(COrig));
    SetLength(CenterY, Length(COrig));
    for i := 0 to High(COrig) do
      CenterY[i] := HAt(COrig[i].X, COrig[i].Z) + BRIDGE_DECK_LIFT_M;
    Exit;
  end;

  vhbS := HMaxAcross(COrig[0].X, COrig[0].Z, COrig[1].X - COrig[0].X, COrig[1].Z - COrig[0].Z);
  vhbE := HMaxAcross(COrig[m].X, COrig[m].Z, COrig[m].X - COrig[m-1].X, COrig[m].Z - COrig[m-1].Z);
  HR   := TerrainMinAlong;
  rampTan := Tan(BRIDGE_RAMP_SLOPE_DEG * Pi / 180.0);
  if rampTan < 1e-4 then rampTan := 1e-4;
  sharpCos := Cos(BRIDGE_SHARP_TURN_DEG * Pi / 180.0);
  halfLen := 0.5 * OrigLen;
  maxRamp := 3.0 * OrigLen + 100.0;

  cenX := 0.5 * (COrig[0].X + COrig[m].X);
  cenZ := 0.5 * (COrig[0].Z + COrig[m].Z);

  axSdx := COrig[0].X - COrig[1].X; axSdz := COrig[0].Z - COrig[1].Z;
  l := Sqrt(axSdx*axSdx + axSdz*axSdz);
  if l > 1e-9 then begin axSdx := axSdx/l; axSdz := axSdz/l; end else begin axSdx := 0.0; axSdz := 0.0; end;
  axEdx := COrig[m].X - COrig[m-1].X; axEdz := COrig[m].Z - COrig[m-1].Z;
  l := Sqrt(axEdx*axEdx + axEdz*axEdz);
  if l > 1e-9 then begin axEdx := axEdx/l; axEdz := axEdz/l; end else begin axEdx := 0.0; axEdz := 0.0; end;

  highBridge := ((vhbS - HR) > BRIDGE_LOW_CLEAR_M) or ((vhbE - HR) > BRIDGE_LOW_CLEAR_M);

  startNeedsChain := False; endNeedsChain := False;
  allowExtS := False; allowExtE := False;
  { Flat-slab level = highest ground under the whole span (across width), so the slab is
    nowhere below terrain or the ends. An end below the slab gets a ramp: first try extending
    the slab flat until ground rises to meet it, else drop a ramp to ground. allowExtend is
    therefore set on each ramped end. }
  Yspan := TerrainMaxAlong;
  haveFitDeck := FitDeckLevel(fitDeckY);
  { On a short, nearly level water crossing the two mapped bank nodes
    already meet the roads. A raised approach must not continue a slab
    and parapets through the next junction. Keep actual overpasses,
    high embankments, authored details and measured FIT profiles intact. }
  bankSpan := AWaterCrossing and not haveFitDeck and (AMinClearance <= 0)
    and (OrigLen <= 110.0) and (Length(ApprStart)>0) and (Length(ApprEnd)>0)
    and TBridgeBuilder.BankLevels(OrigLen,DeckHalfW,vhbS,vhbE,Yspan,bankStart,bankEnd);
  if AWaterCrossing and not haveFitDeck and (AMinClearance<=0)
     and RiverBanks(riverA,riverB) then begin
    bankSpan:=True;bankStart:=riverA;bankEnd:=riverB
  end else if bankSpan then RestoreDryBanks;
  if ABankOut<>nil then ABankOut^:=bankSpan;
  if not ApproachRoadLevel(roadY) then roadY := Yspan;   { определён для лога и ветки без FIT }
  if haveFitDeck then
  begin
    { Есть FIT над пролётом (в route-only это ТЕКУЩИЙ заезд, без чужих кластеров):
      настил стоит на уровне полотна, где реально ехали (fitDeckY). Не ниже
      рельефа под пролётом (иначе плита в земле). И НЕ поднимаем к подходу roadY:
      если под настилом уже есть просвет (fitDeckY выше рельефа пролёта из-за
      разницы DEM/FIT или двух уровней FIT), подъём к roadY дал бы «мост построен
      ВЫШЕ полотна». Заезд сам догоняет полотно (FollowChain по подходу). }
    if fitDeckY > Yspan then Yspan := fitDeckY;
    { искусственный габарит над ж/д при наличии FIT не применяем — высоту задаёт
      полотно заезда (иначе снова «мост выше насыпи»). }
  end
  else
  begin
    { Без FIT — как раньше: настил на уровень ДОРОГИ на подходах (насыпь за
      пролётом), не на дно DEM-провала под пролётом. }
    if (not bankSpan) and (roadY > Yspan) then Yspan := roadY;
    { Габарит плиты над низшей точкой HR (BRIDGE_RAIL_CROSS_CLEAR_M над ж/д). }
    if (AMinClearance > 0.0) and ((Yspan - HR) < AMinClearance) then
      Yspan := HR + AMinClearance;
  end;
  startNeedsChain := (Yspan - vhbS) > BRIDGE_DECK_LIFT_M;
  endNeedsChain   := (Yspan - vhbE) > BRIDGE_DECK_LIFT_M;
  { FIT-мост: «одна геометрия» с дорогой. Дорога выровнена тем же FIT и сама
    приходит на высоту настила у торца, поэтому чейны-съезды за пролёт и
    пятки-перекрытия не нужны: настил заканчивается ровно на торце way, его
    крайнее сечение — на высоте полотна (без лифта) — совпадает со срезом
    дороги и сваривается с ним в пуле композита. Полотно в сечении стыка
    прижимает к той же высоте выравнивание (TDeckJoint, Osm3dGeomBuilder). }
  { At an interchange the ground approaches and every branch at the same
    node receive a shared grade. A slab extending past that node would
    put the branch UNDER the highway it is meant to join. }
  if haveFitDeck or bankSpan or AOverpass then
  begin
    startNeedsChain := False;
    endNeedsChain   := False;
    if AWeldOut <> nil then AWeldOut^ := haveFitDeck;
  end;
  allowExtS := startNeedsChain;
  allowExtE := endNeedsChain;

  { Диагностика моста — пишется только при общем LOGGING_ENABLED (компайл-тайм
    константа из Osm3dStudioLog: при False весь блок вырезается, без построения
    строк). Assigned(BLog) — на случай стримингового пути с nil-логом. }
  if LOGGING_ENABLED and Assigned(BLog) then
  begin
    BLog(Format('--- BRIDGE #%d way=%d nodes=%d len=%.1fm width=%.1fm high=%s ---',
      [BNum, BWayId, m + 1, OrigLen, DeckHalfW * 2.0, BoolToStr(highBridge, True)]));
    BLog(Format('  levels: vhbS=%.2f vhbE=%.2f HR(min)=%.2f  roadAppr=%.2f fitMed=%.2f haveFit=%s  Yspan=%.2f',
      [vhbS, vhbE, HR, roadY, fitDeckY, BoolToStr(haveFitDeck, True), Yspan]));
    BLog(Format('  decision: startChain=%s(ext=%s) endChain=%s(ext=%s)  rampSlope=%.1f deg',
      [BoolToStr(startNeedsChain, True), BoolToStr(allowExtS, True),
       BoolToStr(endNeedsChain, True), BoolToStr(allowExtE, True),
       BRIDGE_RAMP_SLOPE_DEG]));
    BLog('  span nodes (i: x z terr[across]):');
    for i := 0 to m do
    begin
      if i < m then begin ldx := COrig[i+1].X - COrig[i].X; ldz := COrig[i+1].Z - COrig[i].Z; end
      else           begin ldx := COrig[i].X - COrig[i-1].X; ldz := COrig[i].Z - COrig[i-1].Z; end;
      BLog(Format('    [%d] x=%.1f z=%.1f terr=%.2f',
        [i, COrig[i].X, COrig[i].Z, HMaxAcross(COrig[i].X, COrig[i].Z, ldx, ldz)]));
    end;
    BLog(Format('  apprStart pts=%d (x z terr):', [Length(ApprStart)]));
    for i := 0 to High(ApprStart) do
      BLog(Format('    [%d] x=%.1f z=%.1f terr=%.2f',
        [i, ApprStart[i].X, ApprStart[i].Z, HAt(ApprStart[i].X, ApprStart[i].Z)]));
    BLog(Format('  apprEnd pts=%d (x z terr):', [Length(ApprEnd)]));
    for i := 0 to High(ApprEnd) do
      BLog(Format('    [%d] x=%.1f z=%.1f terr=%.2f',
        [i, ApprEnd[i].X, ApprEnd[i].Z, HAt(ApprEnd[i].X, ApprEnd[i].Z)]));
  end;

  startReloc := False; endReloc := False;
  effS := COrig[0]; effE := COrig[m];

  if startNeedsChain then
  begin
    if ApproachOK(ApprStart, axSdx, axSdz) then
      FollowChain(ApprStart, Yspan, allowExtS, scXZ, scY)
    else
    begin
      startReloc := True; effS.X := cenX; effS.Z := cenZ;
      StraightRamp(cenX, cenZ, Yspan, axSdx, axSdz, scXZ, scY);
    end;
  end;

  if endNeedsChain then
  begin
    if ApproachOK(ApprEnd, axEdx, axEdz) then
      FollowChain(ApprEnd, Yspan, allowExtE, ecXZ, ecY)
    else
    begin
      endReloc := True; effE.X := cenX; effE.Z := cenZ;
      StraightRamp(cenX, cenZ, Yspan, axEdx, axEdz, ecXZ, ecY);
    end;
  end;

  if LOGGING_ENABLED and Assigned(BLog) then
  begin
    if Length(scXZ) > 0 then
      BLog(Format('  startChain: pts=%d reloc=%s Y[outer..inner]=%.2f..%.2f',
        [Length(scXZ), BoolToStr(startReloc, True), scY[High(scY)], scY[0]]))
    else
      BLog(Format('  startChain: pts=0 reloc=%s (flush)', [BoolToStr(startReloc, True)]));
    if Length(ecXZ) > 0 then
      BLog(Format('  endChain:   pts=%d reloc=%s Y[inner..outer]=%.2f..%.2f',
        [Length(ecXZ), BoolToStr(endReloc, True), ecY[0], ecY[High(ecY)]]))
    else
      BLog(Format('  endChain:   pts=0 reloc=%s (flush)', [BoolToStr(endReloc, True)]));
  end;

  if (not startReloc) and (not endReloc) then
  begin
    flatN := m + 1;
    SetLength(FXZ, flatN); SetLength(FY, flatN);
    for i := 0 to m do begin FXZ[i] := COrig[i]; FY[i] := Yspan; end;
  end
  else if startReloc and endReloc then
  begin
    flatN := 1;
    SetLength(FXZ, 1); SetLength(FY, 1);
    FXZ[0] := effS; FY[0] := Yspan;
  end
  else
  begin
    flatN := 2;
    SetLength(FXZ, 2); SetLength(FY, 2);
    FXZ[0] := effS; FY[0] := Yspan;
    FXZ[1] := effE; FY[1] := Yspan;
  end;

  ns := Length(scXZ); ne := Length(ecXZ);
  totN := ns + flatN + ne;
  SetLength(Center, totN); SetLength(CenterY, totN);
  idx := 0;
  for i := ns - 1 downto 0 do begin Center[idx] := scXZ[i]; CenterY[idx] := scY[i]; Inc(idx); end;
  for i := 0 to flatN - 1   do begin Center[idx] := FXZ[i]; CenterY[idx] := FY[i]; Inc(idx); end;
  for i := 0 to ne - 1      do begin Center[idx] := ecXZ[i]; CenterY[idx] := ecY[i]; Inc(idx); end;

  { --- стыковка с дорогой ---
    Подъём над рельефом — на ВСЁ полотно настила, включая обе крайние вершины
    (посадки заездов). Раньше крайние вершины исключались (i=1..totN-2), чтобы
    лежать ровно на дороге без ступеньки, но тогда оба конца настила оставались
    на уровне рельефа и z-fight'или с землёй под мостом (особенно после того, как
    дорогу под пролётом срезаем). Плавный стык с дорогой теперь обеспечивают
    перекрытия (overlap-«пятки» ниже): они добавляются на уровне рельефа и идут
    от дороги вверх к поднятому настилу. Перекрытие закрывает поперечный шов: на
    «глухом» (высоком) конце берём направление вдоль примыкающей дороги (попасть
    в неё), иначе — вдоль крайнего сегмента настила (он уже идёт по дороге). }
  totN := Length(Center);
  { Плита уже на уровне самой высокой земли под пролётом (Yspan = TerrainMaxAlong),
    поэтому НИГДЕ не ниже рельефа — никакого «подтягивания» вершин к земле быть не
    должно (иначе плита перестаёт быть ровной и появляются паразитные съезды).
    Здесь — только общий лифт над рельефом против z-fight; плита остаётся РОВНОЙ. }
  for i := 0 to totN - 1 do
    CenterY[i] := CenterY[i] + BRIDGE_DECK_LIFT_M;

  { Стык «одной геометрией» (FIT-мост): крайние сечения настила — БЕЗ лифта,
    ровно на уровне полотна (совпадают со срезом дороги и свариваются). Лифт
    остаётся только на внутренних вершинах — против z-fight с рельефом. }
  if haveFitDeck and (totN >= 2) then
  begin
    CenterY[0]        := CenterY[0]        - BRIDGE_DECK_LIFT_M;
    CenterY[totN - 1] := CenterY[totN - 1] - BRIDGE_DECK_LIFT_M;
  end;

  haveSO := False; haveEO := False;
  { Пятки-перекрытия — только БЕЗ FIT: на FIT-мосту настил стыкуется с дорогой
    встык «одной геометрией», перекрытие снова дало бы двойную поверхность. }
  if bankSpan and (totN >= 2) then
  begin
    { Use the bank chord while matching decks. ShapeBankDeck evaluates the
      vertical curve once, after the common median has been established. }
    l := 0;
    for i := 0 to totN-1 do
    begin
      if i > 0 then l := l + Hypot(Center[i].X-Center[i-1].X, Center[i].Z-Center[i-1].Z);
      fitP := EnsureRange(l/OrigLen,0.0,1.0);
      CenterY[i] := bankStart + (bankEnd-bankStart)*fitP + 0.06
    end
  end;
  if (totN >= 2) and not (haveFitDeck or bankSpan or AOverpass) then
  begin
    ComputeFoot(0,      1,        ApprStart, startNeedsChain, axSdx, axSdz, sox, soz, soy, haveSO);
    ComputeFoot(totN-1, totN-2,   ApprEnd,   endNeedsChain,   axEdx, axEdz, eox, eoz, eoy, haveEO);
  end;

  if haveSO or haveEO then
  begin
    finalN := totN + Ord(haveSO) + Ord(haveEO);
    SetLength(FX2, finalN); SetLength(FY2, finalN);
    j := 0;
    if haveSO then begin FX2[j].X := sox; FX2[j].Z := soz; FY2[j] := Single(soy); Inc(j); end;
    for i := 0 to totN - 1 do begin FX2[j] := Center[i]; FY2[j] := CenterY[i]; Inc(j); end;
    if haveEO then begin FX2[j].X := eox; FX2[j].Z := eoz; FY2[j] := Single(eoy); Inc(j); end;
    Center := FX2; CenterY := FY2;
  end;

  { FIT-профиль настила. Плоская плита на МЕДИАНЕ FIT пролёта (Yspan=fitMed)
    расходится с реальным профилем заезда: полотно по мосту имеет уклон
    (замер BRIDGE #2: 174.2 → 175.2 на 43 м), и у ВЫСОКОГО торца плита
    оказывалась НИЖЕ дороги-подхода на 0.3–0.5 м — земля (=FIT полотна)
    вылезала БУГРОМ над настилом («бугры в начале моста»). С активным FIT
    каждая вершина осевой садится на СВОЙ верхний FIT-уровень (профиль
    заезда, гладкий). Торцы (i=0 / High: чейнов и пяток на FIT-мосту нет,
    крайние вершины = торцы way) — БЕЗ лифта, ровно на полотне: сечение
    совпадает со срезом дороги («одна геометрия», стык без щели/бугра).
    Вне коридора FIT (DeckTargetGeo=False) вершина сохраняет прежнюю
    высоту (торец уже без лифта — снято выше). }
  if haveFitDeck and (AFitLayer <> nil) and AFitLayer.Active then
    for i := 0 to High(Center) do
      if AFitLayer.DeckTargetGeo(
           Projection.Unproject(Single(Center[i].X), Single(Center[i].Z)),
           fitP) then
      begin
        if (i = 0) or (i = High(Center)) then
          CenterY[i] := Single(fitP)                        { торец на полотне }
        else
          CenterY[i] := Single(fitP) + BRIDGE_DECK_LIFT_M;  { плита с лифтом }
      end;

  if LOGGING_ENABLED and Assigned(BLog) then
  begin
    BLog(Format('  FINAL deck pts=%d (i: x z Y terr dY)  [dY<0 = deck BELOW ground]:',
      [Length(Center)]));
    dmin := 1e9; dmax := -1e9; anyBelow := False;
    for i := 0 to High(Center) do
    begin
      if Length(Center) >= 2 then
      begin
        if i = 0 then
          begin ldx := Center[1].X - Center[0].X; ldz := Center[1].Z - Center[0].Z; end
        else if i = High(Center) then
          begin ldx := Center[i].X - Center[i-1].X; ldz := Center[i].Z - Center[i-1].Z; end
        else
          begin ldx := Center[i+1].X - Center[i-1].X; ldz := Center[i+1].Z - Center[i-1].Z; end;
      end
      else begin ldx := 0.0; ldz := 0.0; end;
      gt := HMaxAcross(Center[i].X, Center[i].Z, ldx, ldz);
      BLog(Format('    [%d] x=%.1f z=%.1f Y=%.2f terr=%.2f dY=%.2f',
        [i, Center[i].X, Center[i].Z, CenterY[i], gt, CenterY[i] - gt]));
      if CenterY[i] < dmin then dmin := CenterY[i];
      if CenterY[i] > dmax then dmax := CenterY[i];
      if CenterY[i] + 1e-3 < gt then anyBelow := True;
    end;
    BLog(Format('  deck Y: min=%.2f max=%.2f drop=%.2f  anyBelowTerrain=%s',
      [dmin, dmax, dmax - dmin, BoolToStr(anyBelow, True)]));
  end;
end;

{ Deck: top layer along the 3D centreline (Center + CenterY), road material and UV.
  Winding/UV match AppendWayRibbon (Right -> UVMinX, Left -> UVMaxX, V = AccumLen/UVScaleY).
  Per-vertex height from CenterY; normal tilts with the along-axis slope. AppendVertex welds
  shared points of adjacent segments, but the lift keeps it out of the ground. }
procedure EmitDeckCore(const Spec: TBridgeSpec; Composite: TGroundCompositeMesh);
var
  L, R: TXZArray;
  halfW, vScale, uPositive,uNegative,inset: Single;
  i: Integer;
  iR0, iL0, iL1, iR1: Integer;
  R0,L0,R1,L1:TXZ;
  N0, N1: TVector3;

  { нормаль настила в вершине idx: перпендикуляр к 3D-касательной вдоль оси и
    горизонтальному поперечнику (настил плоский поперёк ширины). }
  function NrmAt(idx: Integer): TVector3;
  var a, b: Integer; tx, ty, tz, px, pz, rx, ry, rz, l: Double;
  begin
    a := idx - 1; if a < 0 then a := 0;
    b := idx + 1; if b > High(Spec.Center) then b := High(Spec.Center);
    tx := Spec.Center[b].X - Spec.Center[a].X;
    tz := Spec.Center[b].Z - Spec.Center[a].Z;
    ty := Spec.CenterY[b] - Spec.CenterY[a];
    if Length(Spec.Sections)=Length(Spec.Center) then begin
      with Spec.Sections[idx] do begin px:=Positive.X-Negative.X;pz:=Positive.Z-Negative.Z end
    end else PerpAt(Spec.Center,idx,px,pz);
    rx := 0.0*tz - pz*ty;                           { N = cross((px,0,pz),(tx,ty,tz)) }
    ry := pz*tx - px*tz;
    rz := px*ty - 0.0*tx;
    l := Sqrt(rx*rx + ry*ry + rz*rz);
    if l > 1e-9 then begin rx := rx/l; ry := ry/l; rz := rz/l; end
    else begin rx := 0.0; ry := 1.0; rz := 0.0; end;
    if ry < 0 then begin rx := -rx; ry := -ry; rz := -rz; end;     { вверх }
    Result := Vector3(Single(rx), Single(ry), Single(rz));
  end;

  function Mk(const PXZ: TXZ; Yv: Single; const N: TVector3; U, V: Single): TMeshVertex;
  begin
    Result.Position := Vector3(Single(PXZ.X), Yv, Single(PXZ.Z));
    Result.Normal   := N;
    Result.UV       := MakeUV(U, V);
    Result.OsmId    := Spec.WayId;
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1612);{$ENDIF}
  if (Composite = nil) or (Length(Spec.Center) < 2) then Exit;
  if Length(Spec.CenterY) < Length(Spec.Center) then Exit;
  halfW := Spec.Width * 0.5;
  if halfW < 0.05 then halfW := 0.05;
  vScale := Spec.UVScaleY;
  if vScale <= 0 then vScale := 1.0;

  { Знак ДОЛЖЕН совпадать с дорогой (Osm3dGeomRoadJoints: Right = Center +
    (+Dz,-Dx)*halfW, Left = Center + (-Dz,+Dx)*halfW). PerpAt даёт (+Dz,-Dx),
    значит правый край = +halfW, левый = -halfW. Иначе намотка переворачивается
    и при Solid=TRUE (бэкфейс-куллинг) настил смотрит ВНИЗ и не виден. }
  OffsetPolyline(Spec.Center, -halfW, L);   { левый  край -> UVMaxX }
  OffsetPolyline(Spec.Center,  halfW, R);   { правый край -> UVMinX }
  if Length(Spec.Sections)=Length(Spec.Center) then
    for i:=0 to High(Spec.Sections) do begin
      R[i]:=Spec.Sections[i].Positive;L[i]:=Spec.Sections[i].Negative
    end;
  if Length(Spec.CurbEdge)=Length(Spec.Center) then begin
    if Spec.CurbSign>0 then R:=Spec.CurbEdge
    else if Spec.CurbSign<0 then L:=Spec.CurbEdge;
  end;

  if Length(Spec.GuardEdge)=Length(Spec.Center) then begin
    if Spec.CurbSign>0 then L:=Spec.GuardEdge
    else if Spec.CurbSign<0 then R:=Spec.GuardEdge;
  end;

  for i := 0 to High(Spec.Center) - 1 do
  begin
    N0 := NrmAt(i);
    N1 := NrmAt(i+1);
    uPositive:=Spec.UVMinX;uNegative:=Spec.UVMaxX;
    if i<Length(Spec.Sections) then with Spec.Sections[i] do
      if (OpenSide<>0) and not MergeStripe then begin
        inset:=(uNegative-uPositive)*Min(0.18,0.42/Max(1.0,Spec.Width));
        if OpenSide>0 then uPositive+=inset else uNegative-=inset
      end;
    R0:=R[i];R1:=R[i+1];L0:=L[i];L1:=L[i+1];
    if (i+1<Length(Spec.Sections)) and (Spec.Sections[i].OpenSide<>0) then begin
      SectionEdges(Spec.Sections[i],Spec.Sections[i].OpenSide,R0,L0);
      SectionEdges(Spec.Sections[i+1],Spec.Sections[i].OpenSide,R1,L1)
    end;
    iR0 := Composite.AppendVertex(Mk(R0,   Spec.CenterY[i],   N0, uPositive, Spec.AccumLen[i]   / vScale), Spec.Mat);
    iL0 := Composite.AppendVertex(Mk(L0,   Spec.CenterY[i],   N0, uNegative, Spec.AccumLen[i]   / vScale), Spec.Mat);
    iL1 := Composite.AppendVertex(Mk(L1, Spec.CenterY[i+1], N1, uNegative, Spec.AccumLen[i+1] / vScale), Spec.Mat);
    iR1 := Composite.AppendVertex(Mk(R1, Spec.CenterY[i+1], N1, uPositive, Spec.AccumLen[i+1] / vScale), Spec.Mat);
    { тот же веер из двух треугольников, что AddQuad(R0,L0,L1,R1) }
    Composite.AppendTriangle(iR0, iL0, iL1, -1);
    Composite.AppendTriangle(iR0, iL1, iR1, -1);
  end;
end;

{ Один бетонный парапет вдоль ломаной: повторяет вертикальную раскладку
  заборного квада (низ-лево, низ-право, верх-право, верх-лево; горизонтальная
  нормаль; U = пробег / FenceUVWidth, V 0..1). Низ каждой вершины — BaseY[i]
  (высота настила там), верх — BaseY[i] + RailH: стойки вертикальные, поручень
  идёт по уклону настила (горизонталь — ровно, заезд — наклонно). Один квад на
  сегмент (дробление не нужно). }
procedure EmitRailRun(const Pts: TXZArray; const BaseY: TSingleArray;
  RailH: Single; Mat: Integer; Target: TMesh; WayId: Int64;
  const Sec:TBridgeDeckSections;Side:Integer;const Deck:TBridgeSpec);
var
  i: Integer;
  ax, az, bx, bz, dx, dz, segLen: Single;
  nx, nz, invW, uvW, uProg, u0, u1, startT,endT,slope,stationLen: Single;
  N: TVector3;
  baseYa, baseYb, topYa, topYb: Single;
  v00, v10, v11, v01: Integer;
  prevOsm: Int64;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1613);{$ENDIF}
  if (Target = nil) or (Length(Pts) < 2) then Exit;
  if Length(BaseY) < Length(Pts) then Exit;
  uvW := TFenceBuilder.FenceUVWidth(Mat, RailH);
  if uvW < 1e-3 then uvW := 1.0;
  invW := 1.0 / uvW;

  prevOsm := Target.CurrentOsmId;
  Target.CurrentOsmId := WayId;
  try
    uProg := 0.0;
    for i := 0 to High(Pts) - 1 do
    begin
      if (i<Length(Sec)) and ((Sec[i].OpenSide=Side) or
         ((Side>0) and Sec[i].WalkPositive) or
         ((Side<0) and Sec[i].WalkNegative)) then Continue;
      ax := Single(Pts[i].X);   az := Single(Pts[i].Z);
      bx := Single(Pts[i+1].X); bz := Single(Pts[i+1].Z);
      dx := bx - ax; dz := bz - az;
      segLen := Sqrt(dx*dx + dz*dz);
      if segLen < 1e-6 then Continue;       { совпавшие точки — нет продвижения }

      nx := dz / segLen; nz := -dx / segLen;
      N  := Vector3(nx, 0.0, nz);
      startT:=0;endT:=1;
      if (Deck.WalkOpening[0]>0) or (Deck.WalkOpening[1]>0) then begin
        stationLen:=Deck.AccumLen[i+1]-Deck.AccumLen[i];
        if stationLen<1e-6 then Continue;
        if Deck.WalkOpening[0]>0 then
          startT:=Max(0.0,(Deck.WalkOpening[0]-Deck.AccumLen[i])/stationLen);
        if Deck.WalkOpening[1]>0 then
          endT:=Min(1.0,(Deck.AccumLen[High(Pts)]-Deck.WalkOpening[1]-Deck.AccumLen[i])/stationLen);
        if startT>=endT then begin uProg+=segLen;Continue end;
        bx:=ax+dx*endT;bz:=az+dz*endT;
        ax+=dx*startT;az+=dz*startT
      end;
      slope:=BaseY[i+1]-BaseY[i];
      baseYa:=BaseY[i]+startT*slope;topYa:=baseYa+RailH;
      baseYb:=BaseY[i]+endT*slope;topYb:=baseYb+RailH;
      u0:=(uProg+segLen*startT)*invW;
      u1:=(uProg+segLen*endT)*invW;

      { низ-лево, низ-право, верх-право, верх-лево }
      v00 := Target.AddVertex(Vector3(ax, baseYa, az), N, MakeUV(u0, 0.0));
      v10 := Target.AddVertex(Vector3(bx, baseYb, bz), N, MakeUV(u1, 0.0));
      v11 := Target.AddVertex(Vector3(bx, topYb,  bz), N, MakeUV(u1, 1.0));
      v01 := Target.AddVertex(Vector3(ax, topYa,  az), N, MakeUV(u0, 1.0));
      Target.AddQuad(v00, v10, v11, v01);

      uProg := uProg + segLen;
    end;
  finally
    Target.CurrentOsmId := prevOsm;
  end;
end;

{ ----- Точная подрезка дорожного полотна под стык с настилом -----------------
  PlaceBridge уже посчитал ТОЧНЫЕ концы настила. Полотно примыкающей дороги,
  уходящее ПОД настил (под заезд и пролёт), нужно убрать из дорожных мешей ДО
  карвинга: иначе карвинг впечатает дорогу в рельеф под мостом, и она будет
  торчать из-под приподнятого настила. Режем ровно по поперечнику в точке
  внешнего торца настила и оставляем половину со стороны подъезда. Пятка
  настила сохраняет опору у берега. Полотно подходит к ней встык, а высоту
  кромки задаёт TDeckJoint. Режем слайсером (Сазерленд–Ходжман
  в XZ с интерполяцией Position/Normal/UV), а не выбрасыванием целых
  треугольников, поэтому линия среза ровная. Подрезаем ТОЛЬКО треугольники той
  самой примыкающей дороги (по OsmId вершины); поперечные дороги под пролётом
  (другой OsmId) не трогаем. }

type
  { Поперечник среза одного стыка: полуплоскость в XZ. Оставляем точки со
    стороной s(Q) = (Q.X-Px)*OutDx + (Q.Z-Pz)*OutDz >= -EPS (наружу от моста). }
  TDeckClipLine = record
    WayId:        Int64;
    Px, Pz:       Double;
    OutDx, OutDz, Depth, HalfWidth: Double;
    Bank: TXZ;
    BankWidth, FitHalf, Inner: Double;
    Overpass,JoinedTaper,TaperFitted: Boolean;
    Next: Integer;
  end;
  TDeckClipLineArray = array of TDeckClipLine;
  TDeckLineHeads = specialize TDictionary<Int64,Integer>;

const
  DECK_CLIP_EPS = 1.0e-4;        { 0.1 мм: точки ровно на линии относим внутрь }

{ Линейная интерполяция вершины меша вдоль ребра A->B при параметре t∈[0,1].
  Position/UV — линейно, Normal — линейно + ренормировка, OsmId наследуется
  (обе вершины ребра одного пути). }
function LerpMeshVertex(const A, B: TMeshVertex; t: Double): TMeshVertex;
var
  nx, ny, nz, l: Double;
begin
  if t < 0 then t := 0 else if t > 1 then t := 1;
  Result.Position.X := Single(A.Position.X + t*(B.Position.X - A.Position.X));
  Result.Position.Y := Single(A.Position.Y + t*(B.Position.Y - A.Position.Y));
  Result.Position.Z := Single(A.Position.Z + t*(B.Position.Z - A.Position.Z));
  nx := A.Normal.X + t*(B.Normal.X - A.Normal.X);
  ny := A.Normal.Y + t*(B.Normal.Y - A.Normal.Y);
  nz := A.Normal.Z + t*(B.Normal.Z - A.Normal.Z);
  l := Sqrt(nx*nx + ny*ny + nz*nz);
  if l > 1e-9 then
  begin
    Result.Normal.X := Single(nx/l);
    Result.Normal.Y := Single(ny/l);
    Result.Normal.Z := Single(nz/l);
  end
  else
    Result.Normal := A.Normal;
  Result.UV.X := Single(A.UV.X + t*(B.UV.X - A.UV.X));
  Result.UV.Y := Single(A.UV.Y + t*(B.UV.Y - A.UV.Y));
  if A.OsmId <> 0 then Result.OsmId := A.OsmId else Result.OsmId := B.OsmId;
end;

{ Подрезать выпуклый полигон (вершины меша) одной полуплоскостью XZ. Один
  проход Сазерленда–Ходжмана: на каждое ребро cur->next выдаём cur (если внутри)
  и точку пересечения (если ребро пересекает границу). Запись в OutPoly с
  защитой от переполнения буфера (режимы $R- — переполнение молча затёрло бы
  стек). }
procedure ClipPolyHalfPlaneXZ(const InPoly: array of TMeshVertex; InCnt: Integer;
  Px, Pz, Dx, Dz: Double; var OutPoly: array of TMeshVertex; out OutCnt: Integer);
var
  i, j, cap: Integer;
  sCur, sNext, t: Double;
  curIn, nextIn: Boolean;

  procedure PushOut(const V: TMeshVertex);
  begin
    if OutCnt <= cap then begin OutPoly[OutCnt] := V; Inc(OutCnt); end;
  end;

begin
  OutCnt := 0;
  cap := High(OutPoly);
  if InCnt < 2 then Exit;
  for i := 0 to InCnt - 1 do
  begin
    j := i + 1; if j = InCnt then j := 0;
    sCur  := (InPoly[i].Position.X - Px)*Dx + (InPoly[i].Position.Z - Pz)*Dz;
    sNext := (InPoly[j].Position.X - Px)*Dx + (InPoly[j].Position.Z - Pz)*Dz;
    curIn  := sCur  >= -DECK_CLIP_EPS;
    nextIn := sNext >= -DECK_CLIP_EPS;
    if curIn then PushOut(InPoly[i]);
    if curIn <> nextIn then
    begin
      if Abs(sCur - sNext) > 1e-12 then t := sCur / (sCur - sNext) else t := 0.0;
      PushOut(LerpMeshVertex(InPoly[i], InPoly[j], t));
    end;
  end;
end;

{ Only cut the confirmed approach near its join. In particular, a
  parallel street 20 metres away or the return leg of a hairpin has
  nothing to do with this end. Flared and crossing polygons are handled
  after leveling against the final deck footprint in three dimensions. }
function ClipMeshUnderDecks(M: TMesh; var Lines: TDeckClipLineArray;
  ByWay:TDeckLineHeads; HasBankFit,Paint:Boolean): Boolean;
var
  lv: TMeshVertexArray;
  li: TMeshIndexArray;
  remap: array of Integer;
  newV: TMeshVertexArray;
  newI: TMeshIndexArray;
  nv, ni, tcount, t, k, c, lineIndex: Integer;
  i0, i1, i2: Cardinal;
  wid: Int64;
  polyA, polyB: array[0..63] of TMeshVertex;
  fanIdx: array[0..63] of Cardinal;
  aCnt, bCnt: Integer;
  wayHit: Boolean;
  { A split carriageway often widens at the bridge, with its last
    cross-section skew to the deck (the two approaches merge upstream).
    Fit only a complete cross-section centered on the original bank node,
    respecting the recorded approach owner. A close bend, short edge or
    hairpin must never fold an approach triangle underneath itself. }
  procedure FitBankEnds;
  var
    Owner,Matched,EndTriangle:array of Integer;
    Candidate:array of TVector3;
    Valid:array of Boolean;
    T,J,K,A,B,C,U:Integer;
    P,Q,R:TVector3;
    function Area(const X,Y,Z:TVector3):Double;
    begin
      Result:=(Y.X-X.X)*(Z.Z-X.Z)-(Y.Z-X.Z)*(Z.X-X.X)
    end;
    procedure AllocateFit;
    begin
      if Length(Owner)=0 then
      begin
        SetLength(Owner,Length(lv));SetLength(Candidate,Length(lv));
        SetLength(Matched,Length(Lines));SetLength(EndTriangle,Length(Lines))
      end;
    end;
    procedure Consider(const L:TDeckClipLine;I,J:Integer);
    var X,Y:TVector3; DX,DZ,Across,Side,Limit:Double;
    begin
      if (L.BankWidth<=0) or (lv[I].OsmId<>L.WayId) or (lv[J].OsmId<>L.WayId) then Exit;
      X:=lv[I].Position;Y:=lv[J].Position;
      if (Abs(0.5*(X.X+Y.X)-L.Bank.X)>0.08) or
         (Abs(0.5*(X.Z+Y.Z)-L.Bank.Z)>0.08) then Exit;
      DX:=X.X-Y.X;DZ:=X.Z-Y.Z;
      Across:=DX*L.OutDz-DZ*L.OutDx;
      if (Abs(Hypot(DX,DZ)-L.BankWidth)>0.4) or (Abs(Across)<0.82*L.BankWidth) then Exit;
      { Extend only the inner seam by two lattice steps. If opposite
        rings share just one vertex their interiors can cancel where
        the approaches overlap further back at the junction. }
      Side:=Sign(Across)*L.FitHalf;
      if Side*L.Inner>0 then Side+=Sign(Across)*(2/64);
      X.X:=L.Px+L.OutDz*Side; X.Z:=L.Pz-L.OutDx*Side;
      Side:=Sign(Across)*L.FitHalf;
      if Side*L.Inner<0 then Side+=Sign(Across)*(2/64);
      Y.X:=L.Px-L.OutDz*Side; Y.Z:=L.Pz+L.OutDx*Side;
      Limit:=3.4;
      if L.JoinedTaper then Limit:=Min(4.0,0.4*L.BankWidth);
      if (Hypot(X.X-lv[I].Position.X,X.Z-lv[I].Position.Z)>Limit) or
         (Hypot(Y.X-lv[J].Position.X,Y.Z-lv[J].Position.Z)>Limit) then Exit;
      AllocateFit;
      if (Owner[I]<>0) or (Owner[J]<>0) then Exit;
      U:=Length(Valid);SetLength(Valid,U+1);
      Matched[K]:=U+1;EndTriangle[K]:=T;Valid[U]:=True;
      Owner[I]:=U+1; Owner[J]:=U+1;Candidate[I]:=X;Candidate[J]:=Y
    end;
    { Open out the inner verge only on the confirmed approach.
      Merely snapping the last section leaves a triangular gap where
      two strips are narrower than the common deck. Decay the extra
      width along the bank and include it in the same fold check. }
    function TaperLength(const L:TDeckClipLine):Double;inline;
    begin
      Result:=Max(9.0,9.0*Abs(L.FitHalf-0.5*L.BankWidth));
      { Shift a complete lane over at least twelve lane widths. Both
        wheel tracks and paint follow the road UVs of this same strip. }
      if L.JoinedTaper then Result:=Max(Result,4.0*L.BankWidth)
    end;
    procedure Widen(const L:TDeckClipLine;I,Match:Integer);
    var X:TVector3; DX,DZ,Along,Across,Side,Extra,T:Double;
    begin
      Extra:=L.FitHalf-0.5*L.BankWidth;
      if L.Overpass then begin
        if (Abs(Extra)<0.05) and (Hypot(L.Bank.X-L.Px,L.Bank.Z-L.Pz)<0.05) then Exit
      end else if (Extra<=0) or (L.Inner=0) then Exit;
      X:=lv[I].Position;DX:=X.X-L.Px;DZ:=X.Z-L.Pz;
      Along:=DX*L.OutDx+DZ*L.OutDz;
      if Along<0.20 then Exit;
      Across:=DX*L.OutDz-DZ*L.OutDx;
      if L.Overpass then begin
        T:=1.0-Along/TaperLength(L);
        if T<=0 then Exit;
        if L.JoinedTaper then
          Across:=(X.X-L.Bank.X)*L.OutDz-(X.Z-L.Bank.Z)*L.OutDx;
        if Paint and L.JoinedTaper then begin
          if Abs(Across)>0.5*L.BankWidth+0.9 then Exit;
          Side:=EnsureRange(2*Across/L.BankWidth,-1.0,1.0)
        end else begin
          Side:=Sign(Across);
          if Abs(Abs(Across)-0.5*L.BankWidth)>Min(1.0,0.25*L.BankWidth) then Exit;
        end;
        Side:=(Side*Extra-(L.Bank.X-L.Px)*L.OutDz+
          (L.Bank.Z-L.Pz)*L.OutDx)*T*T*(3-2*T)
      end else begin
        if Along>=7.0 then Exit;
        Side:=Sign(L.Inner);Across:=Across*Side;
        if (Across<=0) or (Abs(Across-0.5*L.BankWidth)>Min(2.0,0.35*L.BankWidth)) then Exit;
        T:=Min(1.0,(7.0-Along)/5.0);
        Side:=Side*(Extra+2/64)*T*T*(3-2*T)
      end;
      X.X:=X.X+L.OutDz*Side; X.Z:=X.Z-L.OutDx*Side;
      Owner[I]:=Match;Candidate[I]:=X
    end;
    { Two converging lanes can share a narrower end of a bridge. If the
      approach has no intermediate OSM node for 50 m, moving just its last
      edge pulls the asphalt away from the adjacent ramp well before they
      meet. Sample the taper on the existing ribbon, including a fixed
      full-width section. No shape change for short, flared or skew joins. }
    procedure SampleTaper(const L:TDeckClipLine;Match,Tri:Integer);
    var Rows,Base,EndSide,Side,Near0,Near1,Far0,Far1,Next0,Next1,Row,J,V,F:Integer;
        Limit,S,T,Along,Across:Double;
        Delta:TVector3;
        Index:array[0..3] of Integer;
        Run:array[0..1] of Double;
      procedure Quad(Offset,A,B,C,D:Integer);inline;
      begin
        li[Offset]:=A;li[Offset+1]:=B;li[Offset+2]:=C;
        li[Offset+3]:=A;li[Offset+4]:=C;li[Offset+5]:=D
      end;
    begin
      if not L.Overpass or (L.BankWidth-2*L.FitHalf<0.20) then Exit;
      { AddQuad order A B C / A C D. A-B or C-D is the end row.
        Leave arbitrary triangles and junction fans intact. }
      Base:=3*Tri;
      if (Owner[li[Base]]=Match) and (Owner[li[Base+1]]=Match) then EndSide:=0
      else if (Owner[li[Base+1]]=Match) and (Owner[li[Base+2]]=Match) then begin
        EndSide:=2;Dec(Base,3)
      end else Exit;
      if (Base<0) or (Base+5>=Length(li)) or (li[Base]<>li[Base+3]) or
         (li[Base+2]<>li[Base+4]) then Exit;
      Index[EndSide]:=li[Base];Index[EndSide+1]:=li[Base+1];
      Index[2-EndSide]:=li[Base+2];Index[3-EndSide]:=li[Base+5];
      Limit:=TaperLength(L);
      if L.JoinedTaper then Rows:=EnsureRange(Ceil(Limit/3.5),4,20) else Rows:=4;
      for Side:=0 to 1 do begin
        V:=Index[Side];F:=Index[3-Side];
        if (Owner[V]<>Match) or (Owner[F]<>0) or (lv[F].OsmId<>L.WayId) then Exit;
        Delta:=lv[F].Position-lv[V].Position;
        Along:=Delta.X*L.OutDx+Delta.Z*L.OutDz;
        Across:=Delta.X*L.OutDz-Delta.Z*L.OutDx;
        if (Along<Limit+0.5) or (Abs(Across)>0.26*Along) then Exit;
        Run[Side]:=Along
      end;
      Near0:=Index[0];Near1:=Index[1];Far0:=Index[3];Far1:=Index[2];
      J:=Length(lv);
      SetLength(lv,J+2*Rows);SetLength(Owner,Length(lv));SetLength(Candidate,Length(lv));
      SetLength(li,Length(li)+6*Rows);
      for Row:=1 to Rows do begin
        S:=Row/Rows;T:=(1-S)*(1-S)*(1+2*S);
        Next0:=J;Next1:=J+1;
        for Side:=0 to 1 do begin
          V:=Index[Side];F:=Index[3-Side];
          lv[J]:=LerpMeshVertex(lv[V],lv[F],Limit*S/Run[Side]);
          Owner[J]:=Match;
          Candidate[J]:=lv[J].Position+(Candidate[V]-lv[V].Position)*T;
          Inc(J)
        end;
        Quad(Base,Near0,Near1,Next1,Next0);
        Base:=3*tcount;Inc(tcount,2);
        Near0:=Next0;Near1:=Next1
      end;
      Quad(Base,Near0,Near1,Far1,Far0)
    end;

    function Target(I:Integer):TVector3;
    begin
      if Owner[I]=0 then Exit(lv[I].Position);
      Result:=Candidate[I]
    end;
    { One long approach can run directly between two different
      abutments. Validate every possible subset of fitted corners, since
      a different triangle may still veto a change at the far end. }
    function SafeFit:Boolean;
    var TestP,TestQ,TestR:TVector3;Original:Double;Mask:Integer;
    begin
      Original:=Area(P,Q,R);
      if Original*Area(Target(A),Target(B),Target(C))<=0 then Exit(False);
      if ((Owner[A]=0) or (Owner[B]=0) or (Owner[A]=Owner[B])) and
         ((Owner[A]=0) or (Owner[C]=0) or (Owner[A]=Owner[C])) and
         ((Owner[B]=0) or (Owner[C]=0) or (Owner[B]=Owner[C])) then Exit(True);
      for Mask:=1 to 6 do begin
        TestP:=P;TestQ:=Q;TestR:=R;
        if (Mask and 1)<>0 then TestP:=Target(A);
        if (Mask and 2)<>0 then TestQ:=Target(B);
        if (Mask and 4)<>0 then TestR:=Target(C);
        if Original*Area(TestP,TestQ,TestR)<=0 then Exit(False)
      end;
      Result:=True
    end;
    procedure Reject(I:Integer);
    begin
      if Owner[I]<>0 then Valid[Owner[I]-1]:=False
    end;
  begin
    Owner:=nil;Matched:=nil;EndTriangle:=nil;Candidate:=nil;Valid:=nil;
    for T:=0 to tcount-1 do
    begin
      J:=T*3;
      if not ByWay.TryGetValue(lv[li[J]].OsmId,K) then Continue;
      A:=li[J]; B:=li[J+1]; C:=li[J+2];
      while K>=0 do
      begin
        Consider(Lines[K],A,B); Consider(Lines[K],B,C); Consider(Lines[K],C,A);
        K:=Lines[K].Next
      end
    end;
    { A through-road chart at a preceding junction can end halfway
      along the taper. It has no endpoint on the deck itself. Reuse
      the validated main ribbon and its fold checks for those partial
      runs, including the unmarked margins of the same approach. }
    if Paint then for K:=0 to High(Lines) do
      if Lines[K].TaperFitted then begin
        AllocateFit;
        if Matched[K]<>0 then Continue;
        U:=Length(Valid);SetLength(Valid,U+1);Valid[U]:=True;
        Matched[K]:=U+1;EndTriangle[K]:=-1
      end;
    if Length(Owner)=0 then Exit;
    for J:=0 to High(lv) do
    begin
      if (Owner[J]<>0) or not ByWay.TryGetValue(lv[J].OsmId,K) then Continue;
      while K>=0 do
      begin
        if Matched[K]<>0 then Widen(Lines[K],J,Matched[K]);
        if Owner[J]<>0 then Break;
        K:=Lines[K].Next
      end
    end;
    for K:=0 to High(Matched) do
      if (Matched[K]<>0) and (EndTriangle[K]>=0) then
        SampleTaper(Lines[K],Matched[K],EndTriangle[K]);
    for T:=0 to tcount-1 do
    begin
      A:=li[T*3]; B:=li[T*3+1]; C:=li[T*3+2];
      if (Owner[A] or Owner[B] or Owner[C])=0 then Continue;
      P:=lv[A].Position;Q:=lv[B].Position;R:=lv[C].Position;
      if not SafeFit then begin
        Reject(A);Reject(B);Reject(C)
      end
    end;
    if not Paint then for K:=0 to High(Matched) do
      if Lines[K].JoinedTaper and (Matched[K]>0) and Valid[Matched[K]-1] then
        Lines[K].TaperFitted:=True;
    for J:=0 to High(lv) do
      if (Owner[J]<>0) and Valid[Owner[J]-1] then
    begin
      lv[J].Position:=Candidate[J];
      Result:=True
    end
  end;

  function AtJoin(const L:TDeckClipLine):Boolean;
  var j:Integer; dx,dz,station:Double;
  begin
    Result:=False;
    for j:=0 to aCnt-1 do begin
      dx:=polyA[j].Position.X-L.Px;dz:=polyA[j].Position.Z-L.Pz;
      station:=dx*L.OutDx+dz*L.OutDz;
      if (station< -L.Depth) or (Abs(dx*L.OutDz-dz*L.OutDx)>L.HalfWidth) then Exit(False);
      if station< -DECK_CLIP_EPS then Result:=True
    end
  end;

  function MapOld(idx: Cardinal): Cardinal;
  begin
    if remap[idx] < 0 then
    begin
      if nv >= Length(newV) then SetLength(newV, (nv + 1) * 2);
      newV[nv] := lv[idx];
      remap[idx] := nv;
      Inc(nv);
    end;
    Result := Cardinal(remap[idx]);
  end;

  function PushVert(const V: TMeshVertex): Cardinal;
  begin
    if nv >= Length(newV) then SetLength(newV, (nv + 1) * 2);
    newV[nv] := V;
    Result := Cardinal(nv);
    Inc(nv);
  end;

  procedure PushTri(a, b, cc: Cardinal);
  begin
    if ni + 3 > Length(newI) then SetLength(newI, (ni + 3) * 2);
    newI[ni] := a; newI[ni+1] := b; newI[ni+2] := cc; Inc(ni, 3);
  end;

begin
  Result := False;
  if (M = nil) or (M.TriangleCount = 0) or (Length(Lines) = 0) then Exit;

  lv := M.Vertices;
  li := M.Indices;
  tcount := Length(li) div 3;
  if HasBankFit then FitBankEnds;
  SetLength(remap, Length(lv));
  for t := 0 to High(remap) do remap[t] := -1;
  nv := 0; ni := 0;
  SetLength(newV, Length(lv));
  SetLength(newI, Length(li));

  for t := 0 to tcount - 1 do
  begin
    i0 := li[t*3]; i1 := li[t*3+1]; i2 := li[t*3+2];
    wid := lv[i0].OsmId;
    if wid = 0 then wid := lv[i1].OsmId;
    if wid = 0 then wid := lv[i2].OsmId;

    polyA[0] := lv[i0]; polyA[1] := lv[i1]; polyA[2] := lv[i2];
    aCnt := 3;
    wayHit := False;
    if ByWay.TryGetValue(wid,lineIndex) then
    while lineIndex>=0 do
    begin
      k:=lineIndex;
      lineIndex:=Lines[k].Next;
      if not AtJoin(Lines[k]) then Continue;
      wayHit := True;
      ClipPolyHalfPlaneXZ(polyA, aCnt, Lines[k].Px, Lines[k].Pz,
        Lines[k].OutDx, Lines[k].OutDz, polyB, bCnt);
      for c := 0 to bCnt - 1 do polyA[c] := polyB[c];
      aCnt := bCnt;
      if aCnt < 3 then Break;
    end;
    if not wayHit then
    begin
      PushTri(MapOld(i0), MapOld(i1), MapOld(i2));
      Continue;
    end;

    Result := True;
    if aCnt < 3 then Continue;      { целиком на стороне моста — убран }

    { веер: новые вершины ровно на линии стыка }
    for c := 0 to aCnt - 1 do fanIdx[c] := PushVert(polyA[c]);
    for c := 1 to aCnt - 2 do PushTri(fanIdx[0], fanIdx[c], fanIdx[c+1]);
  end;

  if not Result then Exit;

  M.Clear;
  M.ReserveVertices(nv);
  M.ReserveIndices(ni);
  for t := 0 to nv - 1 do M.AddVertex(newV[t]);
  t := 0;
  while t < ni do
  begin
    M.AddTriangle(Integer(newI[t]), Integer(newI[t+1]), Integer(newI[t+2]));
    Inc(t, 3);
  end;
end;

{ -------------------------------------------------------------- TBridgeBuilder }

{ Водоток под мостом. Имя нужно только для таблички. }
type
  TWatercourse = record
    Name: string;
    Rank: Integer;       { река=3 > канал=2 > ручей=1 > прочее=0 — приоритет }
    Pts:  TXZArray;      { спроецированные узлы }
  end;
  TWatercourseArray = array of TWatercourse;

{ Строгое пересечение отрезков a1a2 и b1b2 в плоскости XZ (касания/коллинеарность
  не считаем — для перекрытия «мост × река» нужен честный крест). }
function SegSegCrossXZ(const a1, a2, b1, b2: TXZ): Boolean;
  function Orient(const p, q, r: TXZ): Double;
  begin
    Orient := (q.X - p.X)*(r.Z - p.Z) - (q.Z - p.Z)*(r.X - p.X);
  end;
var d1, d2, d3, d4: Double;
begin
  d1 := Orient(b1, b2, a1);
  d2 := Orient(b1, b2, a2);
  d3 := Orient(a1, a2, b1);
  d4 := Orient(a1, a2, b2);
  SegSegCrossXZ := (((d1 > 0) and (d2 < 0)) or ((d1 < 0) and (d2 > 0))) and
                   (((d3 > 0) and (d4 < 0)) or ((d3 < 0) and (d4 > 0)));
end;

{ Пересекает ли пролёт C (ломаная) осевую водотока Pts. }
function SpanCrossesWaterway(const C, Pts: TXZArray): Boolean;
var i, j: Integer;
begin
  SpanCrossesWaterway := False;
  for i := 0 to High(C) - 1 do
    for j := 0 to High(Pts) - 1 do
      if SegSegCrossXZ(C[i], C[i+1], Pts[j], Pts[j+1]) then Exit(True);
end;

{ Один раз по датасету: собрать оси водотоков, в том числе безымянных ручьёв в виде
  спроецированных ломаных с приоритетом по типу. }
function CollectWatercourses(Dataset: TOSMDataset;
  Projection: TLocalProjection): TWatercourseArray;
var
  Way: TOSMWay;
  Node: TOSMNode;
  Pr: TVector3;
  wpts: TXZArray;
  nm, wv: string;
  i, pk, rc: Integer;
begin
  Result := nil; rc := 0; wpts := nil;
  if Dataset = nil then Exit;
  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;
    if not Way.Tags.HasKey('waterway') then Continue;
    nm := Trim(Way.Tags.Get('name'));
    if nm = '' then begin
      wv:=Way.Tags.GetLower('waterway');
      if (wv<>'river') and (wv<>'stream') and (wv<>'canal') then Continue
    end;
    if Length(Way.NodeRefs) < 2 then Continue;
    { wpts — переиспользуемый буфер: растим только если этому way нужно больше,
      не ужимаем (Copy ниже всё равно берёт ровно pk) — нет перевыделения на
      каждый way. }
    if Length(Way.NodeRefs) > Length(wpts) then SetLength(wpts, Length(Way.NodeRefs));
    pk := 0;
    for i := 0 to High(Way.NodeRefs) do
    begin
      Node := Dataset.FindNode(Way.NodeRefs[i]);
      if Node = nil then Continue;
      Pr := NodePlanePos(Dataset, Node, Projection);   { int-first }
      wpts[pk].X := Pr.X; wpts[pk].Z := Pr.Z; Inc(pk);
    end;
    if pk < 2 then Continue;
    wv := Way.Tags.GetLower('waterway');
    if rc >= Length(Result) then SetLength(Result, (rc + 1) * 2);
    Result[rc].Name := nm;
    if      wv = 'river'  then Result[rc].Rank := 3
    else if wv = 'canal'  then Result[rc].Rank := 2
    else if wv = 'stream' then Result[rc].Rank := 1
    else                       Result[rc].Rank := 0;
    Result[rc].Pts := Copy(wpts, 0, pk);
    Inc(rc);
  end;
  SetLength(Result, rc);
end;

{ Имя реки под пролётом C: из пересекаемых именованных водотоков берём с
  наибольшим Rank (река важнее канавы); '' — ничего не пересекаем. }
function RiverNameUnderSpan(const Waterways: TWatercourseArray;
  const C: TXZArray; out CrossesChannel,IsRiver:Boolean): string;
var I,BestRank:Integer;
begin
  Result:=''; BestRank:=-1; CrossesChannel:=False; IsRiver:=False;
  for I:=0 to High(Waterways) do
    if ((Waterways[I].Rank>BestRank) and (Waterways[I].Name<>'') or not CrossesChannel)
      and SpanCrossesWaterway(C,Waterways[I].Pts) then
    begin
      if Waterways[I].Rank>0 then CrossesChannel:=True;
      if (Waterways[I].Name<>'') and (Waterways[I].Rank>BestRank) then
      begin
        BestRank:=Waterways[I].Rank; IsRiver:=BestRank=3; Result:=Waterways[I].Name
      end
    end
end;

class function TBridgeBuilder.CollectSpanMask(Dataset: TOSMDataset;
  Projection: TLocalProjection; AMarginM: Single): TBridgeSpanMask;
var
  Way: TOSMWay;
  Params: TRoadParams;
  wv: string;
  halfW: Single;
  nsegVar: Integer;

  { Полуширина коридора маски по OSM-тегу width (если есть) или дефолту типа
    водотока, м. Маска влияет ТОЛЬКО на FIT-поднятые узлы (иначе GroundHeightGeo
    и так отдаёт DEM), поэтому осевые водотоков вне дорог — холостые. }
  function WaterwayHalfW(const ATags: TOSMTags; const AWv: string): Single;
  var w: Single; s: string;
  begin
    s := Trim(ATags.Get('width'));
    w := 0;
    if s <> '' then w := StrToFloatDef(StringReplace(s, ',', '.', [rfReplaceAll]), 0);
    if w > 0.5 then
      Result := w * 0.5
    else if AWv = 'river' then Result := 5.0
    else if AWv = 'canal' then Result := 4.0
    else if AWv = 'stream' then Result := 2.0
    else Result := 1.5;                         { ditch / drain / прочее }
    Result := Result + 1.5;                      { небольшой запас на кромку воды }
  end;

  { Спроецировать узлы way (int-first, без подряд-дубликатов) и добавить его
    сегменты в маску: AHW — поперечная полуширина, AEndM — продольный запас
    за концы сегмента (см. TBridgeMaskSeg в Osm3dGeomTerrain). }
  procedure AddWaySegments(AWay: TOSMWay; AHW, AEndM: Single; AMinorWater: Boolean);
  var
    Node: TOSMNode;
    Pr: TVector3;
    C: TXZArray;
    i, k: Integer;
    lastX, lastZ: Single;
    haveLast: Boolean;
  begin
    if (AWay = nil) or (Length(AWay.NodeRefs) < 2) then Exit;
    SetLength(C, Length(AWay.NodeRefs));
    k := 0; haveLast := False; lastX := 0; lastZ := 0;
    for i := 0 to High(AWay.NodeRefs) do
    begin
      Node := Dataset.FindNode(AWay.NodeRefs[i]);
      if Node = nil then Continue;
      Pr := NodePlanePos(Dataset, Node, Projection);   { int-first }
      if haveLast and (Abs(Pr.X - lastX) < 1e-4) and (Abs(Pr.Z - lastZ) < 1e-4) then
        Continue;
      C[k].X := Pr.X; C[k].Z := Pr.Z;
      lastX := Pr.X; lastZ := Pr.Z; haveLast := True;
      Inc(k);
    end;
    if k < 2 then Exit;
    for i := 0 to k - 2 do
    begin
      if nsegVar >= Length(Result) then SetLength(Result, (nsegVar + 1) * 2);
      Result[nsegVar].AX := Single(C[i].X);   Result[nsegVar].AZ := Single(C[i].Z);
      Result[nsegVar].BX := Single(C[i+1].X); Result[nsegVar].BZ := Single(C[i+1].Z);
      Result[nsegVar].HalfW := AHW;
      Result[nsegVar].EndM  := AEndM;
      Result[nsegVar].MinorWater := AMinorWater;
      Inc(nsegVar);
    end;
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1618);{$ENDIF}
  Result := nil; nsegVar := 0;
  if (Dataset = nil) or (Projection = nil) or (Dataset.Ways = nil) then Exit;

  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;

    { 1. Мостовые пролёты (bridge=yes на реальной дороге). ПОПЕРЁК коридор
      обязан накрыть FIT-насыпь на ВСЮ её ширину (полный коридор слоя
      HALF+FEATHER, иначе сбоку от настила остаётся стена нетронутой
      насыпи). ПРОДОЛЬНО вырез НЕ выходит за торцы пролёта (EndM=0): за
      торцом сразу насыпь подхода — дорога перед мостом и пятка настила
      сэмплируют её уровень и стыкуются заподлицо. Любой продольный запас
      (был 3 м) клал за торец полосу DEM: полотно подхода ныряло по срезу
      вниз, пятка настила за ним — щель на краях моста. }
    if OsmWayIsBridge(Way.Tags) then
    begin
      Params := TRoadBuilder.ParseRoadParams(Way.Tags);
      if Params.Kind <> rkNone then
        AddWaySegments(Way,
          Max(Params.Width * 0.5 + AMarginM,
              FITL_HALF_WIDTH_M + FITL_FEATHER_M + 1.0),
          0.0, False);
    end;

    { 2. Водотоки: где FIT-насыпь легла ПОВЕРХ реки/ручья/канала — вернуть DEM,
      чтобы вода не оказалась под насыпью (osm bridge=yes часто в 1–2 м, шире
      реки его не покрыть). На узлы без FIT-подъёма маска не влияет.
      EndM = HalfW — прежний «стадионный» охват у концов. }
    wv := Way.Tags.GetLower('waterway');
    if ((wv = 'river') or (wv = 'stream') or (wv = 'canal')
       or (wv = 'ditch') or (wv = 'drain')) and
       not TWaterBuilder.Underground(Way.Tags) then
    begin
      halfW := WaterwayHalfW(Way.Tags, wv);
      AddWaySegments(Way, halfW, halfW, TWaterBuilder.MinorWaterway(Way.Tags));
    end;
  end;
  SetLength(Result, nsegVar);
end;

class procedure TBridgeBuilder.RemoveFoldedCorners(var C:TXZArray;
  var Y:TSingleArray;Width:Single);
var I,J,N,Drop:Integer;A,B,D,E:TXZ;X,Z,HalfW:Double;
  function Inverted(const P,Q,R:TXZ):Boolean;inline;
  begin
    Result:=(Q.X-P.X)*(R.Z-P.Z)-(Q.Z-P.Z)*(R.X-P.X)>=0
  end;
begin
  { A ramp interpolated just past a sharp corner can leave two cross
    sections centimetres apart. If the *actual* offset edges cross, remove
    the interior station nearest the middle of the deck. Keep both ends
    and their bearing directions where possible. Never simplify a long
    bend, a steep step, or a short straight interval with valid faces. }
  N:=Length(C);if (N<3) or (Length(Y)<>N) or (Width<=0) then Exit;
  HalfW:=Width*0.5;I:=0;
  while (N>=3) and (I<N-1) do begin
    if (Hypot(C[I+1].X-C[I].X,C[I+1].Z-C[I].Z)>Min(HalfW,1.0)) or
       (Abs(Y[I+1]-Y[I])>0.15) then begin Inc(I);Continue end;
    PerpAt(C,I,X,Z);
    A.X:=C[I].X+X*HalfW;A.Z:=C[I].Z+Z*HalfW;
    B.X:=C[I].X-X*HalfW;B.Z:=C[I].Z-Z*HalfW;
    PerpAt(C,I+1,X,Z);
    D.X:=C[I+1].X-X*HalfW;D.Z:=C[I+1].Z-Z*HalfW;
    E.X:=C[I+1].X+X*HalfW;E.Z:=C[I+1].Z+Z*HalfW;
    if not (Inverted(A,B,D) or Inverted(A,D,E)) then begin Inc(I);Continue end;
    if I<(N-1) div 2 then Drop:=I+1 else Drop:=I;
    for J:=Drop to N-2 do begin C[J]:=C[J+1];Y[J]:=Y[J+1] end;
    Dec(N);SetLength(C,N);SetLength(Y,N);I:=Max(0,Drop-2)
  end
end;

class function TBridgeBuilder.Collect(Dataset: TOSMDataset;
  Projection: TLocalProjection; Sampler: TTerrainSampler;
  LogProc: TLogProc;
  ARoadIdx: TOsmRoadIndex;
  AFitLayer: TFitHeightLayer;
  const RoadSegs: TRoadCenterlineSegArray): TBridgeSpecArray;
type
  TConnection=record Node,Neighbor,Owner:Int64;Next:Integer end;
var
  Connections:array of TConnection;
  StartNeighbor,EndNeighbor:Int64;
  Way: TOSMWay;
  Params: TRoadParams;
  Mat: TGroundMaterialId;
  Node: TOSMNode;
  Pr: TVector3;
  C, CDeck, ApprStart, ApprEnd: TXZArray;
  CDeckY, Acc: TSingleArray;
  i, k, kd, count: Integer;
  startNodeId, endNodeId: Int64;
  apprStartWayId, apprEndWayId: Int64;
  lastX, lastZ: Single;
  ddx, ddz, ddy, total: Single;
  sOdx, sOdz, eOdx, eOdz, ol2: Double;
  haveLast: Boolean;
  Spec: TBridgeSpec;
  Waterways: TWatercourseArray;
  RailLines: array of TXZArray;
  nRail, pk: Integer;
  minClear: Single;
  wpts: TXZArray;
  rv, river, highwayKind: string;
  crossesRoad,overpass,joinsStart,joinsEnd: Boolean;
  dryBanks, isRiver, weldB, landsOnBanks, crossesChannel: Boolean;   { PlaceBridge: FIT-мост состыкован «одной геометрией» }
  nWeld: Integer;

  { BuildAll merges continuations under one ribbon owner. Look up that
    owner by the exact pair of OSM nodes at the joint. Looking up a single
    shared node can pick a side street at a junction. }
  procedure ResolveOwners(var Sp:TBridgeSpecArray);
  var Heads:specialize TDictionary<Int64,Integer>;I,J:Integer;Ribbon:Int64;
    procedure Visit(A,B,WayId:Int64;WidthAtNode:Single);
    var K:Integer;
    begin
      if not Heads.TryGetValue(A,K) then Exit;
      while K>=0 do begin
        if Connections[K].Neighbor=B then with Connections[K] do begin
          if Owner=0 then Owner:=WayId else if Owner<>WayId then Owner:=-1;
          Sp[K div 2].ApproachWidth[K mod 2]:=WidthAtNode
        end;
        K:=Connections[K].Next
      end
    end;
  begin
    if (Length(RoadSegs)=0) or (Length(Sp)=0) then Exit;
    Heads:=specialize TDictionary<Int64,Integer>.Create;
    try
      for I:=0 to 2*Length(Sp)-1 do with Connections[I] do begin
        if (Node=0) or (Neighbor=0) then Continue;
        if not Heads.TryGetValue(Node,J) then J:=-1;
        Next:=J;Heads.AddOrSetValue(Node,I)
      end;
      for I:=0 to High(RoadSegs) do with RoadSegs[I] do
        if not IsBridge and (WayId<>0) then begin
          Ribbon:=RibbonId;
          if Ribbon=0 then Ribbon:=WayId;
          Visit(Traffic.NodeA,Traffic.NodeB,Ribbon,RoadWidthAt(Surface,Width,0));
          Visit(Traffic.NodeB,Traffic.NodeA,Ribbon,RoadWidthAt(Surface,Width,1))
        end;
      for I:=0 to High(Sp) do begin
        if (Sp[I].ApprStartWayId<>0) and (Connections[2*I].Owner>0) then
          Sp[I].ApprStartWayId:=Connections[2*I].Owner;
        if (Sp[I].ApprEndWayId<>0) and (Connections[2*I+1].Owner>0) then
          Sp[I].ApprEndWayId:=Connections[2*I+1].Owner
      end
    finally Heads.Free end
  end;

  function GroundLink(Id:Int64;Foot:Boolean):Boolean;
  var Other:TOSMWay;Kind:TRoadKind;
  begin
    Other:=Dataset.FindWay(Id);
    if (Other=nil) or OsmWayIsBridge(Other.Tags) or OsmWayIsTunnel(Other.Tags) then Exit(False);
    Kind:=TRoadBuilder.ParseRoadParams(Other.Tags).Kind;
    if Foot then Result:=Kind in [rkFootway,rkCycleway]
    else Result:=Kind in [rkMajor,rkSecondary,rkMinor,rkService]
  end;

  function ContinuesOverBridge(Id:Int64):Boolean;
  var Other:TOSMWay;
  begin
    Other:=Dataset.FindWay(Id);
    Result:=(Other<>nil) and OsmWayIsBridge(Other.Tags) and
      (TRoadBuilder.ParseRoadParams(Other.Tags).Kind in [rkMajor,rkSecondary,rkMinor,rkService])
  end;

  function CrossesLowerRoad(const Span:TXZArray;Level:Integer):Boolean;
  var I,J:Integer;A,B:TXZ;LoX,LoZ,HiX,HiZ:Double;
  begin
    Result:=False;
    LoX:=Span[0].X;HiX:=LoX;LoZ:=Span[0].Z;HiZ:=LoZ;
    for J:=1 to High(Span) do begin
      LoX:=Min(LoX,Span[J].X);HiX:=Max(HiX,Span[J].X);
      LoZ:=Min(LoZ,Span[J].Z);HiZ:=Max(HiZ,Span[J].Z)
    end;
    for I:=0 to High(RoadSegs) do with RoadSegs[I] do
      if (Width>=3.0) and ((Traffic.Flags and (TRAFFIC_MOTOR or TRAFFIC_TUNNEL))=TRAFFIC_MOTOR)
        and (not IsBridge or (Traffic.Layer<Level)) and
        (Min(X0,X1)<=HiX) and (Max(X0,X1)>=LoX) and
        (Min(Z0,Z1)<=HiZ) and (Max(Z0,Z1)>=LoZ) then begin
        A.X:=X0;A.Z:=Z0;B.X:=X1;B.Z:=Z1;
        for J:=1 to High(Span) do
          if SegSegCrossXZ(Span[J-1],Span[J],A,B) then Exit(True)
      end
  end;

  function SpanCrossesAnyRail(const Cc: TXZArray): Boolean;
  var rj: Integer;
  begin
    Result := False;
    for rj := 0 to nRail - 1 do
      if SpanCrossesWaterway(Cc, RailLines[rj]) then Exit(True);
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1614);{$ENDIF}
  Result := nil;
  count := 0;
  Connections:=nil;
  nWeld := 0;
  C := nil; CDeck := nil; CDeckY := nil; Acc := nil;   { локальные динмассивы }
  ApprStart := nil; ApprEnd := nil;
  if (Dataset = nil) or (Projection = nil) then Exit;

  { Один проход: именованные водотоки тайла — для подписи реки под мостом. }
  Waterways := CollectWatercourses(Dataset, Projection);

  { ж/д осевые тайла — для подъёма теговых мостов над ж/д до
    BRIDGE_RAIL_CROSS_CLEAR_M (только линейные пути, не платформы/станции). }
  RailLines := nil; nRail := 0; wpts := nil;
  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;
    rv := Way.Tags.GetLower('railway');
    if OsmWayIsBridge(Way.Tags) or OsmWayIsTunnel(Way.Tags) or
      (StrToIntDef(Way.Tags.Get('layer'),0)>0) then Continue;
    if not ((rv = 'rail') or (rv = 'light_rail') or (rv = 'subway')
            or (rv = 'tram') or (rv = 'narrow_gauge') or (rv = 'funicular')
            or (rv = 'monorail') or (rv = 'preserved')) then Continue;
    if Length(Way.NodeRefs) < 2 then Continue;
    if Length(Way.NodeRefs) > Length(wpts) then SetLength(wpts, Length(Way.NodeRefs));
    pk := 0;
    for i := 0 to High(Way.NodeRefs) do
    begin
      Node := Dataset.FindNode(Way.NodeRefs[i]);
      if Node = nil then Continue;
      Pr := NodePlanePos(Dataset, Node, Projection);   { int-first }
      wpts[pk].X := Pr.X; wpts[pk].Z := Pr.Z; Inc(pk);
    end;
    if pk < 2 then Continue;
    if nRail >= Length(RailLines) then SetLength(RailLines, (nRail + 1) * 2);
    RailLines[nRail] := Copy(wpts, 0, pk);
    Inc(nRail);
  end;
  SetLength(RailLines, nRail);

  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;
    if not OsmWayIsBridge(Way.Tags) then Continue;
    Params := TRoadBuilder.ParseRoadParams(Way.Tags);
    if Params.Kind = rkNone then Continue;            { мост не по дороге — пропуск }
    Mat := GROUND_MAT_FOR_ROAD[Params.Kind];
    if Mat = GROUND_MAT_NONE then Continue;
    if Length(Way.NodeRefs) < 2 then Continue;

    { проекция узлов + отбрасывание подряд идущих дубликатов }
    SetLength(C, Length(Way.NodeRefs));
    k := 0;
    haveLast := False;
    lastX := 0; lastZ := 0;
    for i := 0 to High(Way.NodeRefs) do
    begin
      Node := Dataset.FindNode(Way.NodeRefs[i]);
      if Node = nil then Continue;
      Pr := NodePlanePos(Dataset, Node, Projection);   { int-first }
      if haveLast and (Abs(Pr.X - lastX) < 1e-4) and (Abs(Pr.Z - lastZ) < 1e-4) then
        Continue;
      C[k].X := Pr.X; C[k].Z := Pr.Z;
      lastX := Pr.X; lastZ := Pr.Z; haveLast := True;
      Inc(k);
    end;
    SetLength(C, k);
    if k < 2 then Continue;

    { длина исходного пролёта для порога BRIDGE_MIN_LEN_M и для критерия ½ в
      PlaceBridge (фильтр мусорных bridge=yes на микро-перемычках). }
    total := 0.0;
    for i := 1 to k - 1 do
    begin
      ddx := Single(C[i].X - C[i-1].X);
      ddz := Single(C[i].Z - C[i-1].Z);
      total := total + Sqrt(ddx*ddx + ddz*ddz);
    end;
    if total < BRIDGE_MIN_LEN_M then Continue;

    { примыкающие дороги за концами (наружу-направления концов из C) }
    startNodeId := Way.NodeRefs[0];
    endNodeId   := Way.NodeRefs[High(Way.NodeRefs)];
    sOdx := C[0].X - C[1].X; sOdz := C[0].Z - C[1].Z; ol2 := Sqrt(sOdx*sOdx + sOdz*sOdz);
    if ol2 > 1e-9 then begin sOdx := sOdx/ol2; sOdz := sOdz/ol2; end else begin sOdx := 0.0; sOdz := 0.0; end;
    eOdx := C[k-1].X - C[k-2].X; eOdz := C[k-1].Z - C[k-2].Z; ol2 := Sqrt(eOdx*eOdx + eOdz*eOdz);
    if ol2 > 1e-9 then begin eOdx := eOdx/ol2; eOdz := eOdz/ol2; end else begin eOdx := 0.0; eOdz := 0.0; end;
    FindApproach(Dataset, Projection, Way.Id, startNodeId, sOdx, sOdz,
      3.0*total + 100.0, ARoadIdx, ApprStart, apprStartWayId, StartNeighbor);
    FindApproach(Dataset, Projection, Way.Id, endNodeId,   eOdx, eOdz,
      3.0*total + 100.0, ARoadIdx, ApprEnd,   apprEndWayId, EndNeighbor);

    { Мост над ж/д -> высокий габарит (BRIDGE_RAIL_CROSS_CLEAR_M). }
    minClear := 0.0;
    if SpanCrossesAnyRail(C) then
    begin
      minClear := BRIDGE_RAIL_CROSS_CLEAR_M;
      if Assigned(LogProc) then
        LogProc(Format('Osm3dGeomBridges: bridge way=%d crosses railway -> raised to %.1f m clearance',
          [Way.Id, BRIDGE_RAIL_CROSS_CLEAR_M]));
    end;

    { Пересчёт реальной позиции моста по рельефу + стыковка с дорогами. Настил
      по FIT (AFitLayer) — верхний уровень над пролётом; рельеф — сырой DEM. }
    river := RiverNameUnderSpan(Waterways, C, crossesChannel, isRiver);
    weldB := False; landsOnBanks:=False;
    joinsStart:=ContinuesOverBridge(apprStartWayId);
    joinsEnd:=ContinuesOverBridge(apprEndWayId);
    crossesRoad:=(total<=1800.0) and (Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService])
      and CrossesLowerRoad(C,StrToIntDef(Way.Tags.Get('layer'),0));
    highwayKind:=Way.Tags.GetLower('highway');
    overpass:=(Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) and
      (total>=8.0) and (total<=1800.0) and
      (Length(RoadSegs)>0) and (apprStartWayId<>0) and (apprEndWayId<>0) and
      { A separated slip road can cross a culvert, a tunnel or a path
        rather than an exposed motor road. Its mapped ends are still the
        transition onto the real, often curving, approach. }
      { Authored railings and cables are not a vertical profile. A long
        dressed deck must end at the same mapped abutment as a plain one.
        Otherwise the generated ramp can run over the next bridge. }
      ((minClear>0) or crossesRoad or (joinsStart and joinsEnd) or
       ((total>110) and (Way.Tags.Get(BRIDGE_DETAILS_TAG)<>'')) or
       ((not crossesChannel or (total>110)) and (joinsStart or joinsEnd or
         ((Length(highwayKind)>5) and (Copy(highwayKind,Length(highwayKind)-4,5)='_link')))));
    PlaceBridge(C, total, Params.Width * 0.5, Sampler, Projection, ApprStart, ApprEnd,
                CDeck, CDeckY, Way.Id, count, LogProc, minClear, AFitLayer, @weldB,
      crossesChannel and (total<=110.0) and (Way.Tags.Get(BRIDGE_DETAILS_TAG)='')
      and not crossesRoad and not overpass, @landsOnBanks, @dryBanks,overpass);
    if not weldB and (Way.Tags.Get(BRIDGE_DETAILS_TAG)='') then
      RemoveFoldedCorners(CDeck,CDeckY,Params.Width);
    kd := Length(CDeck);
    if (kd < 2) or (Length(CDeckY) < kd) then Continue;

    { накопленная длина вдоль 3D-осевой — для V-развёртки настила. }
    SetLength(Acc, kd);
    Acc[0] := 0.0;
    total := 0.0;
    for i := 1 to kd - 1 do
    begin
      ddx := Single(CDeck[i].X - CDeck[i-1].X);
      ddz := Single(CDeck[i].Z - CDeck[i-1].Z);
      ddy := CDeckY[i] - CDeckY[i-1];
      total := total + Sqrt(ddx*ddx + ddz*ddz + ddy*ddy);
      Acc[i] := total;
    end;

    Spec := Default(TBridgeSpec);
    Spec.WayId    := Way.Id;
    Spec.BridgeName:=Trim(Way.Tags.Get('bridge:name'));
    Spec.Layer := StrToIntDef(Way.Tags.Get('layer'),0);
    Spec.LayerMissing:=Way.Tags.Get('layer')='';
    Spec.ExplicitDetails := Way.Tags.Get(BRIDGE_DETAILS_TAG)<>'';
    if landsOnBanks and Way.Tags.HasKeyValue('oneway','yes') and
       (Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) then
      Spec.SplitBridgeName:=Trim(Way.Tags.Get('name'));
    if (Params.Kind=rkRailway) and Way.Tags.HasKeyValue('railway','tram') then
      Spec.TramGauge := EnsureRange(StrToIntDef(Way.Tags.Get('gauge'),1435),750,1800)*0.001;
    Spec.Num      := count;   { сквозной номер: тот же в логе и на речной табличке }
    Spec.Center   := Copy(CDeck, 0, kd);
    SetLength(Spec.CenterY, kd);
    for i := 0 to kd - 1 do Spec.CenterY[i] := CDeckY[i];
    SetLength(Spec.AccumLen, kd);
    for i := 0 to kd - 1 do Spec.AccumLen[i] := Acc[i];
    Spec.Width    := Params.Width;
    if Params.LanesBackward=0 then Spec.OneWayLanes:=Params.LanesForward;
    Spec.Mat      := Mat;
    Spec.UVScaleY := TRoadBuilder.ClassUVScaleY(Params);
    Spec.UVMinX   := Params.UVMinX;
    Spec.UVMaxX   := Params.UVMaxX;
    Spec.ApprStartWayId := apprStartWayId;
    Spec.ApprEndWayId   := apprEndWayId;
    Spec.StartReach:=Hypot(CDeck[0].X-C[0].X,CDeck[0].Z-C[0].Z);
    Spec.EndReach:=Hypot(CDeck[kd-1].X-C[k-1].X,CDeck[kd-1].Z-C[k-1].Z);
    Spec.WeldJoints     := weldB;
    Spec.Overpass:=overpass and not weldB;Spec.OverRail:=minClear>0;
    Spec.SpansChannel:=Spec.Overpass and crossesChannel;
    Spec.EndNodes[0]:=startNodeId;Spec.EndNodes[1]:=endNodeId;
    { A continuation in the air is not a ground abutment. No clipping
      plane or height pin may be applied to the road underneath it. }
    if Spec.Overpass then begin
      if joinsStart then Spec.ApprStartWayId:=0
      else if GroundLink(apprStartWayId,False) then Spec.GroundApproach[0]:=ApprStart;
      if joinsEnd then Spec.ApprEndWayId:=0
      else if GroundLink(apprEndWayId,False) then Spec.GroundApproach[1]:=ApprEnd
    end;
    if not Spec.Overpass and not weldB and landsOnBanks and
       (Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService,rkFootway,rkCycleway]) then begin
      if GroundLink(apprStartWayId,Params.Kind in [rkFootway,rkCycleway]) then
        Spec.GroundApproach[0]:=ApprStart;
      if GroundLink(apprEndWayId,Params.Kind in [rkFootway,rkCycleway]) then
        Spec.GroundApproach[1]:=ApprEnd
    end;
    Spec.DryBanks:=dryBanks; Spec.IsRiver:=isRiver; Spec.BankSpan:=landsOnBanks;
    if landsOnBanks and (Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) then begin
      Spec.BankWidth:=Params.Width;
    end;
    Spec.BankNode[0]:=C[0]; Spec.BankNode[1]:=C[k-1];
    Spec.Details := ReadBridgeDetails(Way.Tags.Get(BRIDGE_DETAILS_TAG));
    if not Spec.ExplicitDetails then ApplyBridgeCatalogue(Way.Id,Spec.Details);
    if weldB then Inc(nWeld);
    { Имя реки под мостом — по пересечению ИСХОДНОГО пролёта C с водотоками. }
    Spec.RiverName := river;

    if count >= Length(Result) then
      SetLength(Result, (count + 1) * 2);
    if Length(RoadSegs)>0 then begin
      if Length(Connections)<2*Length(Result) then SetLength(Connections,2*Length(Result));
      Connections[2*count].Node:=startNodeId;
      Connections[2*count].Neighbor:=StartNeighbor;
      Connections[2*count+1].Node:=endNodeId;
      Connections[2*count+1].Neighbor:=EndNeighbor
    end;
    Result[count] := Spec;
    Inc(count);
  end;

  SetLength(Result, count);
  ResolveOwners(Result);
  FitElevatedRoads(Result,Sampler,Projection,Dataset);
  IdentifyTramDecks(Result,Dataset);
  EmbedTramTracks(Result);
  PairCarriageways(Result);
  for i:=0 to High(Result) do ShapeBankDeck(Result[i]);
  AlignDetailDeckGroups(Result);
  JoinSurveyedDecks(Result);
  JoinWalkways(Result);
  for i:=0 to High(Result) do if not Result[i].SharedLanding then begin
    Result[i].GroundApproach[0]:=nil;Result[i].GroundApproach[1]:=nil
  end;
  if Assigned(LogProc) then
    LogProc(Format('Osm3dGeomBridges: %d bridge way(s) collected (%d welded to road — «одна геометрия»)',
      [count, nWeld]));
end;

{ The spacing of OSM nodes has no relation to the vertical profile. Keep
  every mapped corner, insert sections no more than 4 m apart and include
  the midpoint on straight spans. Opposing halves use identical stations
  in reverse order. Sidewalks and inset tracks inherit these exact rows. }
class procedure TBridgeBuilder.ShapeBankDeck(var S:TBridgeSpec);
const MaxStep=4.0;
var I,J,K,N,Steps:Integer;Run,Len,Total,T,F,Rise:Double;
    Points:TXZArray;Heights,Distances:TSingleArray;
    StartH,EndH:Single;
  function Sections(D:Double):Integer;
  begin
    Result:=Max(1,Ceil(D/MaxStep));
    if (Length(S.Center)=2) and Odd(Result) then Inc(Result)
  end;
begin
  if not S.BankSpan or S.WeldJoints or S.ExplicitDetails or
    (Length(S.Center)<2) or (Length(S.CenterY)<>Length(S.Center)) then Exit;
  N:=1;Total:=0;
  for I:=1 to High(S.Center) do begin
    Len:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    Total+=Len;Inc(N,Sections(Len))
  end;
  if (Total<0.01) or (Total>111) then Exit;
  StartH:=S.CenterY[0];EndH:=S.CenterY[High(S.CenterY)];
  Rise:=Min(0.20,Total*0.008);
  SetLength(Points,N);SetLength(Heights,N);SetLength(Distances,N);
  Points[0]:=S.Center[0];Heights[0]:=StartH;Distances[0]:=0;K:=0;Run:=0;
  for I:=1 to High(S.Center) do begin
    Len:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    Steps:=Sections(Len);
    for J:=1 to Steps do begin
      Inc(K);T:=J/Steps;
      if J=Steps then Points[K]:=S.Center[I] else begin
        Points[K].X:=S.Center[I-1].X+T*(S.Center[I].X-S.Center[I-1].X);
        Points[K].Z:=S.Center[I-1].Z+T*(S.Center[I].Z-S.Center[I-1].Z)
      end;
      F:=(Run+Len*T)/Total;
      Heights[K]:=(1-F)*StartH+F*EndH+Rise*4*F*(1-F);
      Distances[K]:=Distances[K-1]+Hypot(Len/Steps,Heights[K]-Heights[K-1])
    end;
    Run+=Len
  end;
  S.Center:=Points;S.CenterY:=Heights;S.AccumLen:=Distances
end;

{ The DEM can contain the deck where an independent riverside path runs
  underneath. Feed its low section to the same bank excavation used by
  tunnel entrances. Keep the original route and preserve natural low paths. }
class procedure TBridgeBuilder.AppendPathPassages(const Specs:TBridgeSpecArray;
  const Roads:TRoadCenterlineSegArray;Dataset:TOSMDataset;
  Sampler:TTerrainSampler;Projection:TLocalProjection;
  var Ramps:TTunnelApproachSegArray);
const Headroom=2.35+BRIDGE_SLAB_M;Runout=18.0;
var I,J,K,N:Integer;W:TOSMWay;Ax,Az,Bx,Bz,TX,TZ,L,R,D,U,V,CX,CZ,Half,LengthM:Double;
    FloorH,HA,HB,Edge,OrigH:Single;Seg:TRoadCenterlineSeg;
  procedure AddSection(A,B,Y0,Y1:Single);
  var Index:Integer;
  begin
    Index:=Length(Ramps);SetLength(Ramps,Index+1);
    with Ramps[Index] do begin
      Seg.X0:=CX+TX*A;Seg.Z0:=CZ+TZ*A;Seg.X1:=CX+TX*B;Seg.Z1:=CZ+TZ*B;
      Seg.Width:=Roads[J].Width+0.20;Seg.WayId:=Roads[J].WayId;
      Seg.RibbonId:=Roads[J].RibbonId;
      if Seg.RibbonId=0 then Seg.RibbonId:=Seg.WayId;
      H0:=Y0;H1:=Y1
    end
  end;
begin
  if (Sampler=nil) or (Projection=nil) or (Dataset=nil) then Exit;
  for I:=0 to High(Specs) do with Specs[I] do begin
    if not BankSpan or WeldJoints or ExplicitDetails or
      not (Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then Continue;
    N:=High(Center);if N<1 then Continue;
    Ax:=Center[0].X;Az:=Center[0].Z;Bx:=Center[N].X-Ax;Bz:=Center[N].Z-Az;
    L:=Hypot(Bx,Bz);if L<10 then Continue;
    for J:=0 to High(Roads) do begin
      Seg:=Roads[J];
      if Seg.IsBridge or (Seg.Width<=0) or (Seg.Width>=3) or
        (Min(Seg.X0,Seg.X1)>Max(Ax,Ax+Bx)) or (Max(Seg.X0,Seg.X1)<Min(Ax,Ax+Bx)) or
        (Min(Seg.Z0,Seg.Z1)>Max(Az,Az+Bz)) or (Max(Seg.Z0,Seg.Z1)<Min(Az,Az+Bz)) then Continue;
      TX:=Seg.X1-Seg.X0;TZ:=Seg.Z1-Seg.Z0;R:=Hypot(TX,TZ);
      D:=Bx*TZ-Bz*TX;
      if (R<0.05) or (Abs(D)<0.6*L*R) then Continue;
      U:=((Seg.X0-Ax)*TZ-(Seg.Z0-Az)*TX)/D;
      V:=((Seg.X0-Ax)*Bz-(Seg.Z0-Az)*Bx)/D;
      if (V<0) or (V>=1) or (Min(U,1-U)*L<Seg.Width+1.5) then Continue;
      W:=Dataset.FindWay(Seg.WayId);
      if (W=nil) or not (TRoadBuilder.ClassifyHighway(W.Tags) in [rkFootway,rkCycleway]) then Continue;
      CX:=Ax+U*Bx;CZ:=Az+U*Bz;LengthM:=U*L;
      K:=1;while (K<N) and (AccumLen[K]<LengthM) do Inc(K);
      Edge:=Min(CenterY[K-1],CenterY[K]);FloorH:=Edge-Headroom;
      OrigH:=Sampler.SampleAtXZ(Projection,CX,CZ);
      if (OrigH<=FloorH) or (OrigH>Edge+1.0) then Continue;
      Half:=(0.5*Width+2.25)*L*R/Abs(D);
      TX:=TX/R;TZ:=TZ/R;
      HA:=Sampler.SampleAtXZ(Projection,CX-TX*(Half+Runout),CZ-TZ*(Half+Runout));
      HB:=Sampler.SampleAtXZ(Projection,CX+TX*(Half+Runout),CZ+TZ*(Half+Runout));
      AddSection(-Half-Runout,-Half,HA,FloorH);
      AddSection(-Half,Half,FloorH,FloorH);
      AddSection(Half,Half+Runout,FloorH,HB)
    end
  end
end;

class procedure TBridgeBuilder.AlignDetailDeckGroups(var Specs:TBridgeSpecArray);
var I,J,K,M,Q:Integer;DX,DZ,L2,F,D2,BestD2,H,BestH,Edge,Blend,Run:Double;
  P:TXZ;Group:string;
  procedure Refine(var S:TBridgeSpec);
  var A,B,N,U,V:Integer;C:TXZArray;Y:TSingleArray;T:Double;
    function StepCount(Segment:Integer):Integer;
    var Len:Double; Other:Integer;
    begin
      Len:=Hypot(S.Center[Segment+1].X-S.Center[Segment].X,
                 S.Center[Segment+1].Z-S.Center[Segment].Z);
      { Slightly skewed two-point axes can round up to different counts.
        Use one station count on the paired straight suspension spans. }
      if S.Details.Suspension and (Length(S.Center)=2) then
        for Other:=0 to High(Specs) do with Specs[Other] do
          if Details.Suspension and (Details.DeckGroup=S.Details.DeckGroup) and
             (Length(Center)=2) and (Layer=S.Layer) then
            Len:=Max(Len,Hypot(Center[1].X-Center[0].X,Center[1].Z-Center[0].Z));
      Result:=Max(1,Ceil(Len/5))
    end;
  begin
    if (Length(S.Center)<2) or (Length(S.Sections)>0) then Exit;
    N:=1;
    for A:=0 to High(S.Center)-1 do Inc(N,StepCount(A));
    SetLength(C,N);SetLength(Y,N);U:=0;
    for A:=0 to High(S.Center)-1 do begin
      B:=StepCount(A);
      for V:=0 to B-1 do begin
        T:=V/B;C[U].X:=S.Center[A].X+(S.Center[A+1].X-S.Center[A].X)*T;
        C[U].Z:=S.Center[A].Z+(S.Center[A+1].Z-S.Center[A].Z)*T;
        Y[U]:=S.CenterY[A]+(S.CenterY[A+1]-S.CenterY[A])*T;Inc(U);
      end;
    end;
    C[U]:=S.Center[High(S.Center)];Y[U]:=S.CenterY[High(S.CenterY)];S.Center:=C;S.CenterY:=Y;
    SetLength(S.AccumLen,N);S.AccumLen[0]:=0;
    for A:=1 to N-1 do S.AccumLen[A]:=S.AccumLen[A-1]+Sqrt(Sqr(C[A].X-C[A-1].X)+Sqr(C[A].Z-C[A-1].Z)+Sqr(Y[A]-Y[A-1]));
  end;
  procedure LimitApproachGrade(var S:TBridgeSpec);
  var A,N:Integer;Station:array of Double;Grade,Lo,Hi,Step,StartY,EndY:Double;
  begin
    N:=Length(S.Center);if N<2 then Exit;
    SetLength(Station,N);Station[0]:=0;
    for A:=1 to N-1 do Station[A]:=Station[A-1]+
      Hypot(S.Center[A].X-S.Center[A-1].X,S.Center[A].Z-S.Center[A-1].Z);
    if Station[N-1]<0.001 then Exit;
    StartY:=S.CenterY[0];EndY:=S.CenterY[N-1];
    Grade:=Max(Tan(BRIDGE_RAMP_SLOPE_DEG*Pi/180),Abs(EndY-StartY)/Station[N-1]);
    { Different OSM bridge halves often end at different stations. A fixed
      20 m blend or the projection distance gate can otherwise turn several
      metres of DEM disagreement into a steep step. Keep both ground joints
      fixed, and constrain the shared profile by the same grade as ramps. }
    for A:=1 to N-2 do begin
      Lo:=Max(StartY-Grade*Station[A],EndY-Grade*(Station[N-1]-Station[A]));
      Hi:=Min(StartY+Grade*Station[A],EndY+Grade*(Station[N-1]-Station[A]));
      S.CenterY[A]:=EnsureRange(Double(S.CenterY[A]),Lo,Max(Lo,Hi));
    end;
    for A:=1 to N-2 do begin
      Step:=Grade*(Station[A]-Station[A-1]);
      S.CenterY[A]:=EnsureRange(Double(S.CenterY[A]),S.CenterY[A-1]-Step,S.CenterY[A-1]+Step);
    end;
    for A:=N-2 downto 1 do begin
      Step:=Grade*(Station[A+1]-Station[A]);
      S.CenterY[A]:=EnsureRange(Double(S.CenterY[A]),S.CenterY[A+1]-Step,S.CenterY[A+1]+Step);
    end;
  end;
begin
  { Straight OSM decks may have only their two endpoints. Insert bounded
    stations before blending; otherwise every vertex is a preserved joint. }
  for I:=0 to High(Specs) do if Specs[I].Details.DeckGroup<>'' then Refine(Specs[I]);
  for I:=0 to High(Specs) do begin
    Group:=Specs[I].Details.DeckGroup;if Group='' then Continue;
    M:=I;
    for J:=0 to High(Specs) do if (Specs[J].Details.DeckGroup=Group) and
      ((Specs[J].Width>Specs[M].Width) or ((Specs[J].Width=Specs[M].Width) and (Specs[J].WayId<Specs[M].WayId))) then M:=J;
    if (M=I) or (Length(Specs[M].Center)<2) then Continue;
    for K:=0 to High(Specs[I].Center) do begin
      P:=Specs[I].Center[K];BestD2:=1e100;BestH:=Specs[I].CenterY[K];
      for Q:=0 to High(Specs[M].Center)-1 do begin
        DX:=Specs[M].Center[Q+1].X-Specs[M].Center[Q].X;
        DZ:=Specs[M].Center[Q+1].Z-Specs[M].Center[Q].Z;L2:=DX*DX+DZ*DZ;if L2<1e-8 then Continue;
        F:=EnsureRange(((P.X-Specs[M].Center[Q].X)*DX+(P.Z-Specs[M].Center[Q].Z)*DZ)/L2,0.0,1.0);
        D2:=Sqr(P.X-Specs[M].Center[Q].X-DX*F)+Sqr(P.Z-Specs[M].Center[Q].Z-DZ*F);
        if D2<BestD2 then begin
          BestD2:=D2;BestH:=Specs[M].CenterY[Q]+F*(Specs[M].CenterY[Q+1]-Specs[M].CenterY[Q]);
        end;
      end;
      if BestD2>Sqr((Specs[I].Width+Specs[M].Width)*0.5+20) then Continue;
      { Ground joints stay fixed; the approach smoothly meets the common deck.
        The central bridge cross-section is horizontal, sidewalks raised 16 cm. }
      Edge:=Min(Hypot(P.X-Specs[I].Center[0].X,P.Z-Specs[I].Center[0].Z),
        Hypot(P.X-Specs[I].Center[High(Specs[I].Center)].X,P.Z-Specs[I].Center[High(Specs[I].Center)].Z));
      Blend:=EnsureRange(Edge/20,0.0,1.0);Blend:=Blend*Blend*(3-2*Blend);
      H:=BestH+Specs[I].Details.DeckOffset-Specs[M].Details.DeckOffset;
      Specs[I].CenterY[K]+=Blend*(H-Specs[I].CenterY[K]);
    end;
    LimitApproachGrade(Specs[I]);
    Run:=0;SetLength(Specs[I].AccumLen,Length(Specs[I].Center));
    for K:=0 to High(Specs[I].Center) do begin
      if K>0 then Run+=Sqrt(Sqr(Specs[I].Center[K].X-Specs[I].Center[K-1].X)+
        Sqr(Specs[I].Center[K].Z-Specs[I].Center[K-1].Z)+Sqr(Specs[I].CenterY[K]-Specs[I].CenterY[K-1]));
      Specs[I].AccumLen[K]:=Run;
    end;
  end;
end;

const
  WALK_CURB_M = 0.14;

{ Some OSM ways trace the sidewalk centre on the edge of the marked road.
  A full-width independent ribbon there puts a parapet into the traffic
  lane. Only pair unambiguous, nearly straight spans on the same layer. }
{ One short bridge can be mapped as two opposite one-way roads with a
  lane-based nominal width. Resolve their common edge only if both were
  identified as bank spans, agree on name, length, layer and waterway,
  and are straight, nearly level and have unambiguous opposite axes. }
class procedure TBridgeBuilder.PairCarriageways(var Specs:TBridgeSpecArray);
var
  Mate:array of Integer;
  I,J,A,B,K:Integer;
  DX,DZ,L,W,Gap0,Gap1,Shift0,Shift1:Double;
  Edge:array[0..1] of TXZ;
  Heights:array[0..1] of Single;
  Trams:TMedianPair;
  WithTrams,RemoveTrams:Boolean;
  function Straight(const S:TBridgeSpec):Boolean;
  var U:Integer;X,Z,D:Double;
  begin
    Result:=False;
    if (S.SplitBridgeName='') or (S.RiverName='') or S.ExplicitDetails or
      S.WeldJoints or S.CommonDeck or (Length(S.Tracks)>0) or
      (Length(S.Center)<2) or (Length(S.CenterY)<>Length(S.Center)) then Exit;
    U:=High(S.Center);X:=S.Center[U].X-S.Center[0].X;Z:=S.Center[U].Z-S.Center[0].Z;
    D:=Hypot(X,Z);if (D<10) or (D>110) then Exit;
    for U:=1 to High(S.Center)-1 do
      if Abs((S.Center[U].X-S.Center[0].X)*Z-(S.Center[U].Z-S.Center[0].Z)*X)>0.20*D then Exit;
    Result:=True
  end;
  function Pair(const P,Q:TBridgeSpec):Boolean;
  var M,N:Integer;X,Z:Double;
  begin
    Result:=False;
    if (P.SplitBridgeName<>Q.SplitBridgeName) or (P.Layer<>Q.Layer) or
       (P.RiverName<>Q.RiverName) or (P.Mat<>Q.Mat) or
       (Abs(P.Width-Q.Width)>0.3) or not Straight(Q) then Exit;
    M:=High(P.Center);N:=High(Q.Center);
    if (Abs(P.CenterY[0]-Q.CenterY[N])>0.35) or (Abs(P.CenterY[M]-Q.CenterY[0])>0.35) then Exit;
    DX:=P.Center[M].X-P.Center[0].X; DZ:=P.Center[M].Z-P.Center[0].Z;
    L:=Hypot(DX,DZ); DX:=DX/L; DZ:=DZ/L;
    X:=Q.Center[N].X-P.Center[0].X; Z:=Q.Center[N].Z-P.Center[0].Z;
    Gap0:=X*DZ-Z*DX; Shift0:=X*DX+Z*DZ;
    X:=Q.Center[0].X-P.Center[M].X; Z:=Q.Center[0].Z-P.Center[M].Z;
    Gap1:=X*DZ-Z*DX; Shift1:=X*DX+Z*DZ;
    W:=Abs(Gap0+Gap1)*0.5;
    if (Abs(Gap1-Gap0)>0.35) or (W<=4.0) then Exit;
    WithTrams:=False;
    if Abs(W-0.5*(P.Width+Q.Width))<1.7 then
      Exit(Max(Abs(Shift0),Abs(Shift1))<1.6);
    { A wide median is normally a gap between independent slabs. Require
      both mapped, through tram axes and the same outline on all four ways. }
    if (Max(Abs(Shift0),Abs(Shift1))>2.5) or (P.Width+2>W) or (Q.Width+2>W) then Exit;
    WithTrams:=MedianTracks(Specs,P,Q,(Gap0+Gap1)*0.5,Trams);
    Result:=WithTrams
  end;
  procedure JoinHalf(var S:TBridgeSpec; Reverse:Boolean);
  var N,U,T,Slot:Integer;Side,Wide,F,G:Double;
  begin
    Side:=Sign(Gap0);
    Wide:=W;
    if WithTrams then begin
      { Extend just the inner shoulder up to the median. Preserve the
        outside lane edge and each track's measured lateral drift. }
      Wide:=0.5*(W+S.Width);Slot:=Ord(Reverse);T:=Trams.Track[Slot];
      F:=Trams.First[Slot];G:=Trams.Last[Slot];
      if Reverse then begin F:=Trams.Last[Slot];G:=Trams.First[Slot] end;
      SetLength(S.Tracks,1);
      with S.Tracks[0] do begin
        WayId:=Specs[T].WayId;Gauge:=Specs[T].TramGauge;
        Nodes:=Specs[T].BankNode;
        Offset:=Side*(0.5*Wide-F);Drift:=Side*(F-G)
      end;
      Specs[T].TramGauge:=-1;RemoveTrams:=True
    end;
    if Side>0 then S.Details.PositiveRail:=brNone else S.Details.NegativeRail:=brNone;
    if Reverse then Side:=-Side;
    S.BankNode[0]:=S.Center[0]; S.BankNode[1]:=S.Center[High(S.Center)];
    S.BankWidth:=S.Width;
    S.CommonDeck:=True; S.Width:=Wide;
    S.SharedLanding:=WithTrams;
    SetLength(S.Center,2);SetLength(S.CenterY,2);SetLength(S.AccumLen,2);
    for N:=0 to 1 do
    begin
      U:=N; if Reverse then U:=1-N;
      S.Median[N]:=Edge[U];
      S.Center[N].X:=Edge[U].X-Side*DZ*0.5*Wide;
      S.Center[N].Z:=Edge[U].Z+Side*DX*0.5*Wide;
      S.CenterY[N]:=Heights[U]
    end;
    S.StartReach+=1.0; S.EndReach+=1.0;
    S.AccumLen[0]:=0;S.AccumLen[1]:=Sqrt(Sqr(L)+Sqr(Heights[1]-Heights[0]))
  end;
begin
  RemoveTrams:=False;
  SetLength(Mate,Length(Specs));
  for I:=0 to High(Specs) do
  begin
    Mate[I]:=-1;
    if not Straight(Specs[I]) then Continue;
    for J:=0 to High(Specs) do
      if (I<>J) and Pair(Specs[I],Specs[J]) then begin
        if Mate[I]>=0 then begin Mate[I]:=-1;Break end;
        Mate[I]:=J
      end
  end;
  for I:=0 to High(Specs) do
  begin
    J:=Mate[I];
    if (J<0) or (Mate[J]<>I) or (Specs[I].WayId>=Specs[J].WayId) then Continue;
    if not Pair(Specs[I],Specs[J]) then Continue;
    for K:=0 to 1 do
    begin
      A:=K*High(Specs[I].Center);B:=(1-K)*High(Specs[J].Center);
      Edge[K].X:=(Specs[I].Center[A].X+Specs[J].Center[B].X)*0.5;
      Edge[K].Z:=(Specs[I].Center[A].Z+Specs[J].Center[B].Z)*0.5;
      Heights[K]:=(Specs[I].CenterY[A]+Specs[J].CenterY[B])*0.5
    end;
    DX:=Edge[1].X-Edge[0].X;DZ:=Edge[1].Z-Edge[0].Z;
    L:=Hypot(DX,DZ); DX:=DX/L; DZ:=DZ/L;
    JoinHalf(Specs[I],False);JoinHalf(Specs[J],True)
  end;
  if RemoveTrams then RemoveEmbeddedTrams(Specs)
end;

{ Parallel OSM tram axes can be rails set into the same carriageway.
  A track inside one unambiguous motor deck has no slab or parapets of
  its own. Preserve independent bridges, crossing rails and authored data. }
class procedure TBridgeBuilder.EmbedTramTracks(var Specs:TBridgeSpecArray);
var
  I, J, Found: Integer;
  D, Offset: Single;
  function Matches(const T, R:TBridgeSpec; out Lateral:Single):Boolean;
  var
    A, B, K: Integer;
    DX,DZ,L,F,S,U,V,MinV,MaxV,Limit,Dist: Double;
    Origin: TXZ;
    function Along(const P:TXZ):Double; inline;
    begin Result:=(P.X-Origin.X)*DX+(P.Z-Origin.Z)*DZ end;
    function Across(const P:TXZ):Double; inline;
    begin Result:=(P.X-Origin.X)*DZ-(P.Z-Origin.Z)*DX end;
  begin
    Result:=False;
    if R.ExplicitDetails or (T.Layer<>R.Layer) or
      not (R.Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then Exit;
    A:=High(T.Center); B:=High(R.Center);
    if (A<1) or (B<1) or (Length(T.CenterY)<=A) or (Length(R.CenterY)<=B) then Exit;
    Origin:=R.Center[0];
    DX:=R.Center[B].X-Origin.X; DZ:=R.Center[B].Z-Origin.Z;
    L:=Hypot(DX,DZ); if L<4 then Exit;
    DX:=DX/L; DZ:=DZ/L;
    U:=Along(T.Center[0]); V:=Along(T.Center[A]); Limit:=Min(2.0,L*0.10);
    if (Abs(Min(U,V))>Limit) or (Abs(Max(U,V)-L)>Limit) then Exit;
    for K:=1 to B-1 do
      if Abs(Across(R.Center[K]))>0.20 then Exit;
    MinV:=1e10; MaxV:=-1e10; F:=U;
    for K:=0 to A do
    begin
      S:=Along(T.Center[K]);
      if (K>0) and ((S-F)*(V-U)<=0) then Exit;
      F:=S;
      if Abs(T.CenterY[K]-R.CenterY[0]-(R.CenterY[B]-R.CenterY[0])*S/L)>0.65 then Exit;
      Dist:=Across(T.Center[K]); MinV:=Min(MinV,Dist); MaxV:=Max(MaxV,Dist)
    end;
    if (MaxV-MinV>Min(0.65,0.022*L)) or (Max(Abs(MinV),Abs(MaxV))+0.5*T.TramGauge+0.25>0.5*R.Width) then Exit;
    Lateral:=0.5*(MinV+MaxV); Result:=True
  end;
begin
  for I:=0 to High(Specs) do
  begin
    Found:=-1; Offset:=0;
    if (Specs[I].TramGauge>0) and not Specs[I].ExplicitDetails then
      for J:=0 to High(Specs) do
        if Matches(Specs[I],Specs[J],D) then
        begin
          if Found>=0 then begin Found:=-1; Break end;
          Found:=J; Offset:=D
        end;
    if Found>=0 then
    begin
      with Specs[Found] do
      begin
        SetLength(Tracks,Length(Tracks)+1);
        Tracks[High(Tracks)].WayId:=Specs[I].WayId;
        Tracks[High(Tracks)].Offset:=Offset;
        Tracks[High(Tracks)].Gauge:=Specs[I].TramGauge
      end;
      Specs[I].TramGauge:=-1
    end
  end;
  RemoveEmbeddedTrams(Specs)
end;

{ One continuous carriageway between two chains. Keep the outside edges
  (pylons, curbs) fixed. Both inner ribbons end at the same vertices rather
  than overlapping at one end and filling a slit at the other. Only pair
  coplanar simple decks in a declared group, never an interchange. }
procedure ShareSuspensionMedian(var A,B:TBridgeSpec);
var
  I,J,N,D:Integer; P,Q,OuterA,OuterB:TXZArray; Mid:TXZ;
begin
  N:=Length(A.Center);
  if (N<2) or (N<>Length(B.Center)) or (N<>Length(A.CenterY)) or
     (N<>Length(B.CenterY)) or (A.WayId=0) or (B.WayId=0) or
     (A.Layer<>B.Layer) or (A.Width<4) or (B.Width<4) or
     (Length(A.Sections)<>0) or (Length(B.Sections)<>0) or
     (Length(A.Tracks)<>0) or (Length(B.Tracks)<>0) or
     (Abs(A.Details.Side)<>1) or (Abs(B.Details.Side)<>1) then Exit;
  D:=A.Details.Side;
  OffsetPolyline(A.Center,-D*A.Width*0.5,P);
  OffsetPolyline(B.Center,-B.Details.Side*B.Width*0.5,Q);
  for I:=0 to N-1 do begin
    if D=B.Details.Side then J:=N-1-I else J:=I;
    if (Hypot(P[I].X-Q[J].X,P[I].Z-Q[J].Z)>1.35) or
       (Abs(A.CenterY[I]-B.CenterY[J])>0.04) then Exit;
  end;
  OffsetPolyline(A.Center,D*A.Width*0.5,OuterA);
  OffsetPolyline(B.Center,B.Details.Side*B.Width*0.5,OuterB);
  SetLength(A.Sections,N); SetLength(B.Sections,N);
  for I:=0 to N-1 do begin
    if D=B.Details.Side then J:=N-1-I else J:=I;
    Mid.X:=(P[I].X+Q[J].X)*0.5;Mid.Z:=(P[I].Z+Q[J].Z)*0.5;
    with A.Sections[I] do
      if D<0 then begin Positive:=Mid;Negative:=OuterA[I] end
      else begin Negative:=Mid;Positive:=OuterA[I] end;
    with B.Sections[J] do
      if B.Details.Side<0 then begin Positive:=Mid;Negative:=OuterB[J] end
      else begin Negative:=Mid;Positive:=OuterB[J] end;
    if (A.Width>B.Width) or ((A.Width=B.Width) and (A.WayId<B.WayId)) then
      B.CenterY[J]:=A.CenterY[I]
    else A.CenterY[I]:=B.CenterY[J];
  end;
  A.MedianWith:=B.WayId;B.MedianWith:=A.WayId;
end;

class procedure TBridgeBuilder.JoinWalkways(var Specs:TBridgeSpecArray);
type
  TPair = record Road,Side,Direction:Integer; Width:Double end;
var
  Pairs:array of TPair;
  I,J,K,A,N:Integer;
  P:TPair;
  Lip,C:TXZArray;
  function Eligible(const S:TBridgeSpec):Boolean;
  begin
    Result:=(Length(S.Center)>=2) and (Length(S.Center)=Length(S.CenterY)) and
      (S.Width>0) and not S.WeldJoints and not S.ExplicitDetails and
      (S.Details.DeckGroup='') and (S.CurbSign=0);
  end;
  function SuspendedWalk(const S:TBridgeSpec):Boolean;
  begin
    Result:=(S.Details.DeckGroup<>'') and (S.Details.DeckOffset>0) and
      not S.Details.Suspension and (S.Width>0) and (S.Width<=12) and
      (S.CurbSign=0) and (Length(S.Center)>=2) and (Length(S.Sections)=0) and
      (Length(S.Center)=Length(S.CenterY));
  end;
  function Fits(const W,R:TBridgeSpec;out Match:TPair;OnSpan:Boolean):Boolean;
  var L,T,D,MinD,MaxD,DX,DZ,StartT,EndT,H,Prev,EndLimit:Double;
      Q,B:Integer;Origin:TXZ;
    function Along(const X:TXZ):Double;inline;
    begin Result:=(X.X-Origin.X)*DX+(X.Z-Origin.Z)*DZ end;
    function Across(const X:TXZ):Double;inline;
    begin Result:=(X.X-Origin.X)*DZ-(X.Z-Origin.Z)*DX end;
  begin
    Result:=False;
    if (W.Layer<>R.Layer) or (R.Width<4) then Exit;
    if OnSpan then begin
      if (W.Details.DeckGroup<>R.Details.DeckGroup) or not R.Details.Suspension or
         (R.Details.DeckOffset<>0) or (Abs(R.Details.Side)<>1) or
         (Length(R.Center)<2) or (Length(R.Center)<>Length(R.CenterY)) or
         ((Length(R.Sections)>0) and (R.MedianWith=0)) then Exit
    end else if not Eligible(R) then Exit;
    B:=High(R.Center);Origin:=R.Center[0];
    DX:=R.Center[B].X-Origin.X; DZ:=R.Center[B].Z-Origin.Z;
    L:=Hypot(DX,DZ); if L<8 then Exit;
    DX:=DX/L; DZ:=DZ/L;
    StartT:=Along(W.Center[0]); EndT:=Along(W.Center[High(W.Center)]);
    { The ordinary footbridge solver can extend the walking deck quite
      far up the bank. Compare the mapped abutments before those ramps. }
    if OnSpan then begin
      if W.StartReach>0.001 then StartT:=Along(W.BankNode[0]);
      if W.EndReach>0.001 then EndT:=Along(W.BankNode[1])
    end;
    if (Abs(Min(StartT,EndT))>Min(3.0,0.18*L)) or
       (Abs(Max(StartT,EndT)-L)>Min(3.0,0.18*L)) then Exit;
    if EndT>StartT then Match.Direction:=1 else Match.Direction:=-1;
    if Across(W.Center[0])>0 then Match.Side:=1 else Match.Side:=-1;
    MinD:=1e20; MaxD:=-1e20; Prev:=StartT;
    for Q:=0 to High(W.Center) do begin
      T:=Along(W.Center[Q]); D:=Across(W.Center[Q])*Match.Side;
      if (Q>0) and ((T-Prev)*Match.Direction<=0) then Exit;
      Prev:=T;
      if OnSpan and ((T< -0.02) or (T>L+0.02)) then Continue;
      H:=R.CenterY[0]+EnsureRange(T/L,0.0,1.0)*(R.CenterY[B]-R.CenterY[0]);
      if not OnSpan and (Abs(W.CenterY[Q]-H)>0.65) then Exit;
      MinD:=Min(MinD,D); MaxD:=Max(MaxD,D)
    end;
    EndLimit:=1.8;
    if OnSpan then begin
      { An explicitly raised pavement belongs to the deck, including
        its ends. The raster at a river bank measures terrain below it.
        A detached or shorter footbridge must not become a sidewalk. }
      if (MinD>MaxD) or (Match.Side<>R.Details.Side) or
         (MinD<R.Width*0.5+0.35) or (MaxD>R.Width*0.5+W.Width+3.8) or
         (Abs(Min(StartT,EndT))>EndLimit) or (Abs(Max(StartT,EndT)-L)>EndLimit) then Exit;
      for Q:=1 to B-1 do if Abs(Across(R.Center[Q]))>0.45 then Exit;
      Match.Width:=LookupSpanPavement(R.WayId);
      if Match.Width<=0 then Match.Width:=Max(W.Width,0.5*(MinD+MaxD+W.Width-R.Width));
      Exit(True);
    end;
    if R.CommonDeck and (R.OutlineId>0) and (Length(R.Tracks)>0) and
      (R.BridgeName<>'') and (R.BridgeName=W.BridgeName) then EndLimit:=2.5;
    if (MaxD-MinD>0.40) and not (R.CommonDeck and (R.RiverName<>'') and
       (W.RiverName=R.RiverName) and (MaxD-MinD<=0.75) and
       (Abs(Min(StartT,EndT))<1.8) and (Abs(Max(StartT,EndT)-L)<1.8)) then Exit;
    if MaxD>(R.Width+W.Width)*0.5-0.025 then
    begin
      { An inset tramway or paired carriageways also need a shoulder up to
        the parallel sidewalk. Require matching banks and the same river. }
      if not (R.CommonDeck or (Length(R.Tracks)>0)) or (R.RiverName='') or
        (W.RiverName<>R.RiverName) or (MaxD>(R.Width+W.Width)*0.5+4.0) or
        (Abs(Min(StartT,EndT))>EndLimit) or (Abs(Max(StartT,EndT)-L)>EndLimit) then Exit
    end;
    Match.Width:=MinD+(W.Width-R.Width)*0.5;
    if Match.Width<0.95 then Exit;
    Prev:=0;
    for Q:=1 to B do begin
      T:=Along(R.Center[Q]);
      if (T<=Prev) or (Abs(Across(R.Center[Q]))>0.20) or
         (Abs(R.CenterY[Q]-R.CenterY[0]-(R.CenterY[B]-R.CenterY[0])*T/L)>0.25) then Exit;
      Prev:=T
    end;
    Result:=True
  end;
  { A diverging footbridge remains independent. If a nearly parallel
    intermediate corner only grazes the street, move that station a few
    centimetres outward. Do not move its ends, change height or remove rails. }
  procedure ClearCorner(var W:TBridgeSpec;const R:TBridgeSpec);
  var U,V:Integer;DX,DZ,L,X,Z,T,D,Gap,PX,PZ,Offset,H:Double;Moved:Boolean;
  begin
    if (W.Layer<>R.Layer) or (Length(W.Center)<3) then Exit;
    Moved:=False;
    for U:=1 to High(W.Center)-1 do begin
      PerpAt(W.Center,U,PX,PZ);
      for V:=0 to High(R.Center)-1 do begin
        X:=W.Center[U].X-R.Center[V].X;Z:=W.Center[U].Z-R.Center[V].Z;
        DX:=R.Center[V+1].X-R.Center[V].X;DZ:=R.Center[V+1].Z-R.Center[V].Z;
        L:=Hypot(DX,DZ);if L<0.001 then Continue;
        DX:=DX/L;DZ:=DZ/L;
        if Abs(PX*DZ-PZ*DX)<0.99 then Continue;
        T:=X*DX+Z*DZ;if (T<0) or (T>L) then Continue;
        D:=X*DZ-Z*DX;
        Gap:=Abs(D)-(W.Width+R.Width)*0.5;
        if (Gap< -0.12) or (Gap>=0) then Continue;
        H:=R.CenterY[V]+(R.CenterY[V+1]-R.CenterY[V])*T/L;
        if Abs(W.CenterY[U]-H)>1.5 then Continue;
        Offset:=(0.02-Gap)*Sign(D);
        W.Center[U].X+=DZ*Offset; W.Center[U].Z-=DX*Offset;
        Moved:=True;Break
      end
    end;
    if Moved then begin
      SetLength(W.AccumLen,Length(W.Center));W.AccumLen[0]:=0;
      for U:=1 to High(W.Center) do W.AccumLen[U]:=W.AccumLen[U-1]+Sqrt(
        Sqr(W.Center[U].X-W.Center[U-1].X)+Sqr(W.Center[U].Z-W.Center[U-1].Z)+
        Sqr(W.CenterY[U]-W.CenterY[U-1]))
    end
  end;
  procedure OpenSide(var S:TBridgeSpec;Side:Integer);
  begin
    if Side>0 then S.Details.PositiveRail:=brNone else S.Details.NegativeRail:=brNone
  end;
begin
  for I:=0 to High(Specs)-1 do
    if Specs[I].Details.Suspension and (Specs[I].Details.DeckGroup<>'') then
      for J:=I+1 to High(Specs) do
        if Specs[J].Details.Suspension and
           (Specs[I].Details.DeckGroup=Specs[J].Details.DeckGroup) then
          ShareSuspensionMedian(Specs[I],Specs[J]);
  JoinNamedWalkways(Specs,WALK_CURB_M);
  SetLength(Pairs,Length(Specs));
  for I:=0 to High(Specs) do begin
    Pairs[I].Road:=-1;
    if not (Specs[I].Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) or
       (not SuspendedWalk(Specs[I]) and ((Specs[I].Width>4) or not Eligible(Specs[I]))) then Continue;
    for J:=0 to High(Specs) do
      if (Specs[J].Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) and
          Fits(Specs[I],Specs[J],P,SuspendedWalk(Specs[I])) then begin
        if Pairs[I].Road>=0 then begin Pairs[I].Road:=-1;Break end;
        P.Road:=J;Pairs[I]:=P
      end
  end;
  for I:=0 to High(Pairs) do begin
    P:=Pairs[I]; J:=P.Road;
    if J<0 then begin
      if Eligible(Specs[I]) and (Specs[I].Width<=4) and
         (Specs[I].Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) then
        for A:=0 to High(Specs) do
          if (Specs[A].Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) and
             Eligible(Specs[A]) then ClearCorner(Specs[I],Specs[A]);
      Continue
    end;
    { Likewise, two competing paths on the same side are ambiguous. }
    K:=0;
    while K<Length(Pairs) do begin
      if (K<>I) and (Pairs[K].Road=J) and (Pairs[K].Side=P.Side) then Break;
      Inc(K)
    end;
    if K<Length(Pairs) then Continue;
    OffsetPolyline(Specs[J].Center,P.Side*Specs[J].Width*0.5,Lip);
    OffsetPolyline(Specs[J].Center,P.Side*(Specs[J].Width+P.Width)*0.5,C);
    N:=Length(C);
    with Specs[I] do begin
      { An OSM footway is often drawn down the middle of a much
        wider riverside pavement. Carry the fitted width to a dry
        landing instead of dropping straight back to path width.
        No new surface is made for a separate, unpaired footbridge. }
      SharedLanding:=Specs[J].SharedLanding or (Details.DeckOffset>0) or (BankSpan and (P.Width>Width+0.50)
        and Specs[J].BankSpan and not Overpass and not Specs[J].Overpass);
      Width:=P.Width;CurbSign:=-P.Side*P.Direction;
      if Details.DeckOffset>0 then begin StartReach:=3;EndReach:=3 end
      else begin StartReach+=3;EndReach+=3 end;
      SetLength(Center,N);SetLength(CurbEdge,N);SetLength(CenterY,N);SetLength(AccumLen,N);
      AccumLen[0]:=0;
      for K:=0 to N-1 do begin
        if P.Direction>0 then A:=K else A:=N-1-K;
        Center[K]:=C[A];CurbEdge[K]:=Lip[A];
        CenterY[K]:=Specs[J].CenterY[A]+IfThen(Details.DeckOffset>0,Details.DeckOffset,WALK_CURB_M);
        if K>0 then AccumLen[K]:=AccumLen[K-1]+Sqrt(Sqr(Center[K].X-Center[K-1].X)+
          Sqr(Center[K].Z-Center[K-1].Z)+Sqr(CenterY[K]-CenterY[K-1]));
      end;
    end;
    OpenSide(Specs[J],P.Side);OpenSide(Specs[I],Specs[I].CurbSign)
  end;
end;

class procedure TBridgeBuilder.EmitDeck(const Spec: TBridgeSpec;
  Composite: TGroundCompositeMesh);
var Track:TBridgeSpec; I,J,K:Integer;Dist,F:Double;
begin
  EmitDeckCore(Spec, Composite);
  if Length(Spec.Tracks)=0 then Exit;
  { Just the two rail heads, flush with the road. Sample a narrow strip
    of the railway texture, excluding ballast and ties. }
  Track:=Default(TBridgeSpec);
  Track.Mat:=GROUND_MAT_ROAD_RAILWAY;
  Track.UVScaleY:=ROAD_UV_SCALE_Y_RAILWAY;
  Track.UVMinX:=RAIL_U_MIN; Track.UVMaxX:=RAIL_U_MAX;
  Track.AccumLen:=Spec.AccumLen;
  SetLength(Track.CenterY,Length(Spec.CenterY));
  for I:=0 to High(Spec.CenterY) do Track.CenterY[I]:=Spec.CenterY[I]+0.012;
  for I:=0 to High(Spec.Tracks) do
    for J:=0 to 1 do
    begin
      Track.WayId:=Spec.Tracks[I].WayId;
      Track.Width:=(Spec.Tracks[I].Gauge+RAIL_HEAD_M)*(RAIL_U_MAX-RAIL_U_MIN)/RAIL_U_PITCH;
      OffsetPolyline(Spec.Center,Spec.Tracks[I].Offset+
        (J-0.5)*(Spec.Tracks[I].Gauge+RAIL_HEAD_M),Track.Center);
      if Spec.Tracks[I].Drift<>0 then begin
        { The tram axis is straight in plan. Use horizontal distance,
          independent of the camber and arc length of the road profile. }
        K:=High(Spec.Center);
        Dist:=Max(0.01,Hypot(Spec.Center[K].X-Spec.Center[0].X,Spec.Center[K].Z-Spec.Center[0].Z));
        for K:=1 to High(Track.Center) do begin
          F:=Spec.Tracks[I].Drift/Dist;
          Track.Center[K].X+=F*(Spec.Center[K].Z-Spec.Center[0].Z);
          Track.Center[K].Z-=F*(Spec.Center[K].X-Spec.Center[0].X)
        end
      end;
      EmitDeckCore(Track,Composite)
    end;
end;

{ OSM may map the two road halves and sidewalks as separated axes. Their
  confirmed shared deck must cover the narrow spaces between those ribbons. }
procedure EmitSharedDeckSeams(const Specs:TBridgeSpecArray;Composite:TGroundCompositeMesh);
var I,J,K,LowerPart,Material:Integer;P0,P1,Q0,Q1,N,Facing:TVector3;Idx:array[0..3]of Integer;
  Vertex:TMeshVertex;
  function Edges(A,B,AtIndex:Integer;out P,R:TVector3):Boolean;
  var S,Q:Integer;F,DX,DZ,L2,D2,Best,Gap,Len,BX,BZ,BY,UX,UZ:Double;
  begin
    Result:=False;P:=Vector3(Specs[A].Center[AtIndex].X,Specs[A].CenterY[AtIndex],Specs[A].Center[AtIndex].Z);
    Best:=1e100;BX:=0;BZ:=0;BY:=0;UX:=0;UZ:=0;
    for S:=0 to High(Specs[B].Center)-1 do begin
      DX:=Specs[B].Center[S+1].X-Specs[B].Center[S].X;DZ:=Specs[B].Center[S+1].Z-Specs[B].Center[S].Z;
      L2:=DX*DX+DZ*DZ;if L2<1e-8 then Continue;
      F:=((P.X-Specs[B].Center[S].X)*DX+(P.Z-Specs[B].Center[S].Z)*DZ)/L2;
      if (F<0) or (F>1) then Continue;
      D2:=Sqr(P.X-Specs[B].Center[S].X-DX*F)+Sqr(P.Z-Specs[B].Center[S].Z-DZ*F);
      if D2<Best then begin
        Best:=D2;BX:=Specs[B].Center[S].X+DX*F;BZ:=Specs[B].Center[S].Z+DZ*F;
        BY:=Specs[B].CenterY[S]+(Specs[B].CenterY[S+1]-Specs[B].CenterY[S])*F;UX:=DX;UZ:=DZ;
      end;
    end;
    Len:=Sqrt(Best);Gap:=Len-(Specs[A].Width+Specs[B].Width)*0.5;
    if (Gap< -2) or (Gap>6) or (Abs(P.Y-BY)>0.5) or
      ((Gap<0.015) and (Abs(P.Y-BY)<0.025)) then Exit;
    S:=Min(AtIndex+1,High(Specs[A].Center));Q:=Max(AtIndex-1,0);
    DX:=Specs[A].Center[S].X-Specs[A].Center[Q].X;DZ:=Specs[A].Center[S].Z-Specs[A].Center[Q].Z;
    if Abs(DX*UX+DZ*UZ)<0.97*Hypot(DX,DZ)*Hypot(UX,UZ) then Exit;
    DX:=(BX-P.X)/Len;DZ:=(BZ-P.Z)/Len;
    R:=Vector3(BX-DX*Specs[B].Width*0.5,BY,BZ-DZ*Specs[B].Width*0.5);
    P.X+=DX*Specs[A].Width*0.5;P.Z+=DZ*Specs[A].Width*0.5;
    if Gap<0.015 then begin
      { Raised overlapping sidewalks still need their vertical curb face;
        otherwise one sees water through the open side of the upper ribbon. }
      if P.Y<R.Y then begin P.X:=R.X;P.Z:=R.Z end
      else begin R.X:=P.X;R.Z:=P.Z end;
    end;
    Result:=True;
  end;
  procedure DrawSeam;
  var V:Integer;
  begin
    N:=TVector3.CrossProduct(Q0-P0,P1-P0);if N.Length<0.00001 then Exit;
    Material:=GROUND_MAT_ASPHALT;
    if Abs(N.Y)<0.00001 then begin
      LowerPart:=I;if P0.Y>Q0.Y then LowerPart:=J;
      Facing:=Vector3(Specs[LowerPart].Center[0].X-P0.X,0,Specs[LowerPart].Center[0].Z-P0.Z);
      if I=J then Facing:=-Facing;
      if TVector3.DotProduct(N,Facing)<0 then N:=-N;
      Material:=GROUND_MAT_PAVEMENT;
    end else if N.Y<0 then N:=-N;
    N:=N.Normalize;
    Vertex.Normal:=N;Vertex.OsmId:=Specs[I].WayId;
    for V:=0 to 3 do begin
      case V of 0:Vertex.Position:=P0;1:Vertex.Position:=Q0;2:Vertex.Position:=Q1;3:Vertex.Position:=P1 end;
      if I=J then Vertex.UV:=MakeUV(Specs[I].AccumLen[K+Ord(V>=2)],Vertex.Position.Y)
      else Vertex.UV:=MakeUV(Vertex.Position.X,Vertex.Position.Z);
      Idx[V]:=Composite.AppendVertex(Vertex,Material);
    end;
    if TVector3.DotProduct(TVector3.CrossProduct(Q0-P0,P1-P0),N)>0 then begin
      Composite.AppendTriangle(Idx[0],Idx[1],Idx[2]);Composite.AppendTriangle(Idx[0],Idx[2],Idx[3]);
    end else begin
      Composite.AppendTriangle(Idx[0],Idx[2],Idx[1]);Composite.AppendTriangle(Idx[0],Idx[3],Idx[2]);
    end;
  end;
begin
  for I:=0 to High(Specs) do if Specs[I].CurbSign<>0 then begin
    J:=I;
    for K:=0 to High(Specs[I].CurbEdge)-1 do begin
      with Specs[I] do begin
        P0:=Vector3(CurbEdge[K].X,CenterY[K],CurbEdge[K].Z);
        P1:=Vector3(CurbEdge[K+1].X,CenterY[K+1],CurbEdge[K+1].Z)
      end;
      Q0:=P0;Q1:=P1;
      with Specs[I].Details do begin
        Q0.Y-=IfThen(DeckOffset>0,DeckOffset,WALK_CURB_M);
        Q1.Y-=IfThen(DeckOffset>0,DeckOffset,WALK_CURB_M)
      end;
      DrawSeam
    end
  end;
  for I:=0 to High(Specs)-1 do if (Specs[I].Details.DeckGroup<>'') and (Specs[I].CurbSign=0) then
    for J:=I+1 to High(Specs) do if (Specs[J].Details.DeckGroup=Specs[I].Details.DeckGroup) and
      (Specs[J].CurbSign=0) and ((Specs[I].MedianWith=0) or (Specs[I].MedianWith<>Specs[J].WayId)) then
      for K:=0 to High(Specs[I].Center)-1 do begin
        if not Edges(I,J,K,P0,Q0) or not Edges(I,J,K+1,P1,Q1) then Continue;
        DrawSeam;
      end;
end;

{$I osm3d_bridge_surfaces.inc}

{ A mapped railing is often a freestanding barrier=fence in OSM. Only
  accept an uninterrupted, full-span row beside an already attached walk.
  Both the curb and fence may run in either direction. Keep their stations
  so a flare at a bank is supported by the slab, not hovering over water. }
procedure AttachWalkRail(var S:TBridgeSpec;var F:TFenceMeshes;
  AnchorCount:Integer;var Claimed:array of Boolean);
type
  TGuardPoint=record T,D:Double; First,Second:Integer end;
var
  Mesh:TMesh; Origin:TXZ; DX,DZ,L:Double;
  I,J,K,Q,Match,N,Count,Step,Row,Vertex:Integer;
  A:TFenceTileAnchor; V,W,Normal:TVector3;
  Axis,Width,NextT,Span,Fraction,Distance:Double;
  Guard:array of TGuardPoint;
  Deck:TBridgeSpec;
  function Along(const X,Z:Double):Double;inline;
  begin Result:=(X-Origin.X)*DX+(Z-Origin.Z)*DZ end;
  function Across(const P:TVector3):Double;inline;
  begin Result:=((P.Z-Origin.Z)*DX-(P.X-Origin.X)*DZ)*S.CurbSign end;
  function Fits(const Anchor:TFenceTileAnchor):Boolean;
  var B:Integer;P0,P1,Last:TVector3;T0,T1,D,Lo,Hi,Central,EndMargin,H:Double;
      Dir:Integer;
  begin
    Result:=False;
    if (Anchor.Material<>Ord(fmMetal)) or (Anchor.VertStart<0) or
      (Anchor.VertEnd>Mesh.VertexCount) or (Anchor.VertEnd-Anchor.VertStart<4) or
      ((Anchor.VertEnd-Anchor.VertStart) mod 4<>0) or
      (Abs(Anchor.AnchorX-Origin.X)>L+16) or (Abs(Anchor.AnchorZ-Origin.Z)>L+16) then Exit;
    P0:=Mesh.VertexAt[Anchor.VertStart].Position;
    P1:=Mesh.VertexAt[Anchor.VertEnd-3].Position;
    T0:=Along(P0.X,P0.Z);T1:=Along(P1.X,P1.Z); EndMargin:=Min(2.4,L*0.1);
    if (Abs(Min(T0,T1))>EndMargin) or (Abs(Max(T0,T1)-L)>EndMargin) then Exit;
    Dir:=Sign(T1-T0);Lo:=1e10;Hi:=-1e10;Central:=1e10;
    B:=Anchor.VertStart;Last:=P0;
    while B<Anchor.VertEnd do begin
      P0:=Mesh.VertexAt[B].Position;P1:=Mesh.VertexAt[B+1].Position;
      if (P0-Last).LengthSqr>0.0001 then Exit;
      H:=Mesh.VertexAt[B+3].Position.Y-P0.Y;
      if (H<0.55) or (H>1.8) then Exit;
      T0:=Along(P0.X,P0.Z);T1:=Along(P1.X,P1.Z);
      if (T1-T0)*Dir<0.04 then Exit;
      D:=Across(P0);Lo:=Min(Lo,D);Hi:=Max(Hi,D);
      if (T0>=L*0.2) and (T0<=L*0.8) then Central:=Min(Central,D);
      Last:=P1;Inc(B,4)
    end;
    D:=Across(Last);Lo:=Min(Lo,D);Hi:=Max(Hi,D);
    Result:=(Lo>=Max(0.9,S.Width-0.8)) and (Lo<=S.Width+2.7) and
      (Hi-Lo<=4.2) and (Hi<=12.0) and ((Central>1e9) or (Central-Lo<1.6))
  end;
  procedure SetPost(Index:Integer;X,Z,Y:Single);
  var B,Top:Integer;P:TVector3;H:Single;
  begin
    if Index<0 then Exit;
    B:=A.VertStart+Index; Top:=B+3-2*(Index mod 4);
    H:=Mesh.VertexAt[Top].Position.Y-Mesh.VertexAt[B].Position.Y;
    P:=Vector3(X,Y,Z); Mesh.SetVertexPosition(B,P);
    P.Y:=Y+H; Mesh.SetVertexPosition(Top,P)
  end;
  function Station(Index:Integer):Double;inline;
  begin Result:=Along(S.CurbEdge[Index].X,S.CurbEdge[Index].Z) end;
  function Interp(const P,R:TXZ):TXZ;inline;
  begin
    Result.X:=P.X+Fraction*(R.X-P.X); Result.Z:=P.Z+Fraction*(R.Z-P.Z)
  end;
begin
  N:=High(S.CurbEdge);Mesh:=F.Fences[Ord(fmMetal)];
  if (Mesh=nil) or (N<1) or (S.CurbSign=0) or S.ExplicitDetails or S.WeldJoints or
    (N<>High(S.CenterY)) or (N<>High(S.Center)) then Exit;
  Origin:=S.CurbEdge[0];DX:=S.CurbEdge[N].X-Origin.X;DZ:=S.CurbEdge[N].Z-Origin.Z;
  L:=Hypot(DX,DZ);if L<8 then Exit;DX:=DX/L;DZ:=DZ/L;
  Match:=-1;
  for I:=0 to AnchorCount-1 do
    if not Claimed[I] and Fits(F.TileAnchors[I]) then begin
      if Match>=0 then Exit;
      Match:=I
    end;
  if Match<0 then Exit;
  A:=F.TileAnchors[Match];Count:=(A.VertEnd-A.VertStart) div 4;
  SetLength(Guard,Count+1);V:=Mesh.VertexAt[A.VertStart].Position;
  Step:=1; if Along(V.X,V.Z)>0.5*L then Step:=-1;
  for I:=0 to Count do begin
    if Step>0 then Q:=I else Q:=Count-I;
    with Guard[I] do begin
      First:=Q*4;Second:=Q*4-3;
      if Q=0 then Second:=-1;
      if Q=Count then begin First:=Second;Second:=-1 end;
      V:=Mesh.VertexAt[A.VertStart+First].Position;
      T:=Along(V.X,V.Z); D:=Across(V);
      if I=0 then T:=0 else if I=Count then T:=L;
      if (I>0) and (T-Guard[I-1].T<0.02) then Exit
    end
  end;
  { Merge the two ordered lists, without changing the source arrays.
    Re-use the exact curb Y and interpolate only between deck stations. }
  Deck:=S;Deck.Center:=nil;Deck.CenterY:=nil;Deck.CurbEdge:=nil;Deck.AccumLen:=nil;
  K:=N+Count+2;
  SetLength(Deck.Center,K);SetLength(Deck.CenterY,K);SetLength(Deck.CurbEdge,K);
  SetLength(Deck.GuardEdge,K);SetLength(Deck.AccumLen,K);
  I:=0;J:=0;Row:=0;Distance:=0;
  while (I<=N) or (J<=Count) do begin
    NextT:=1e20; if I<=N then NextT:=Station(I);
    Axis:=NextT; if J<=Count then Axis:=Min(Axis,Guard[J].T);
    if Abs(Axis-NextT)<0.002 then Axis:=NextT;
    K:=EnsureRange(I,1,N); Span:=Station(K)-Station(K-1);
    Fraction:=EnsureRange((Axis-Station(K-1))/Span,0.0,1.0);
    Deck.Center[Row]:=Interp(S.Center[K-1],S.Center[K]);
    Deck.CurbEdge[Row]:=Interp(S.CurbEdge[K-1],S.CurbEdge[K]);
    Deck.CenterY[Row]:=S.CenterY[K-1]+Fraction*(S.CenterY[K]-S.CenterY[K-1]);
    if Row>0 then Deck.AccumLen[Row]:=Deck.AccumLen[Row-1]+Hypot(Axis-Distance,
      Deck.CenterY[Row]-Deck.CenterY[Row-1]);
    Distance:=Axis;
    Q:=EnsureRange(J,1,Count);
    Fraction:=EnsureRange((Axis-Guard[Q-1].T)/(Guard[Q].T-Guard[Q-1].T),0.0,1.0);
    Width:=Guard[Q-1].D+Fraction*(Guard[Q].D-Guard[Q-1].D);
    Deck.GuardEdge[Row].X:=Origin.X+Axis*DX-S.CurbSign*DZ*(Width+BRIDGE_RAIL_INSET_M);
    Deck.GuardEdge[Row].Z:=Origin.Z+Axis*DZ+S.CurbSign*DX*(Width+BRIDGE_RAIL_INSET_M);
    if (J<=Count) and (Abs(Axis-Guard[J].T)<0.002) then begin
      V:=Vector3(Origin.X+Axis*DX-S.CurbSign*DZ*Width,Deck.CenterY[Row],
                 Origin.Z+Axis*DZ+S.CurbSign*DX*Width);
      SetPost(Guard[J].First,V.X,V.Z,V.Y);SetPost(Guard[J].Second,V.X,V.Z,V.Y);Inc(J)
    end;
    if NextT=Axis then Inc(I);
    Inc(Row)
  end;
  SetLength(Deck.Center,Row);SetLength(Deck.CenterY,Row);SetLength(Deck.CurbEdge,Row);
  SetLength(Deck.GuardEdge,Row);SetLength(Deck.AccumLen,Row);
  Vertex:=A.VertStart;
  while Vertex<A.VertEnd do begin
    V:=Mesh.VertexAt[Vertex].Position;W:=Mesh.VertexAt[Vertex+1].Position;
    Normal:=Vector3(W.Z-V.Z,0,V.X-W.X).Normalize;
    for K:=0 to 3 do Mesh.SetVertexNormal(Vertex+K,Normal);
    Inc(Vertex,4)
  end;
  Deck.Details.NegativeRail:=brNone;Deck.Details.PositiveRail:=brNone;
  S:=Deck;Claimed[Match]:=True
end;


class procedure TBridgeBuilder.Emit(const Specs: TBridgeSpecArray;
  Composite: TGroundCompositeMesh; var Fences: TFenceMeshes;
  GenerateFences: Boolean; LogProc: TLogProc;
  const RoadSegs: TRoadCenterlineSegArray;PaintedSpans:Boolean);
var
  s, concMat, i, an, preVert, preTri, vEnd, tEnd, vspan, decks, rails: Integer;
  preComposVerts, preComposTris: Integer;
  halfW, railOff: Single;
  insetX,insetZ,scale:Double;
  RailL, RailR: TXZArray;
  RailMesh: TMesh;
  RailKind: TBridgeRail;
  sumX, sumZ: Single;
  Deck:TBridgeSpec;
  GuardCount:Integer;
  Inner:TBridgeInnerSides;
  Claimed,HasGuard:array of Boolean;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1615);{$ENDIF}
  if (Composite = nil) or (Length(Specs) = 0) then Exit;
  Composite.BeginSurfaceDetails;
  concMat := Ord(fmConcrete);
  decks := 0;
  rails := 0;
  preComposVerts := Composite.VertexCount;   { измерить ВКЛАД дек, а не итог композита }
  preComposTris  := Composite.TriangleCount;

  GuardCount:=Length(Fences.TileAnchors);SetLength(Claimed,GuardCount);
  SetLength(HasGuard,Length(Specs));
  for s := 0 to High(Specs) do
  begin
    Deck:=Specs[s];
    if GenerateFences and (Deck.CurbSign<>0) then
      AttachWalkRail(Deck,Fences,GuardCount,Claimed);
    EmitDeck(Deck, Composite);
    Inc(decks);
    HasGuard[s]:=Length(Deck.GuardEdge)>0;
  end;

  { Finish the position-welded deck surfaces first. Vertical curb faces
    must never supply an asphalt normal, even if they share its exact edge. }
  EmitBridgeMedians(Specs,Composite,Inner);
  if GenerateFences then for s:=0 to High(Specs) do
  begin
    if HasGuard[s] then Continue;
    Deck:=Specs[s];

    { бетонный меш заборов уже есть, когда GenerateFences построил палитру;
      на всякий случай создаём его, если nil }
    halfW   := Specs[s].Width * 0.5;
    railOff := halfW - BRIDGE_RAIL_INSET_M;
    if railOff < 0.05 then railOff := halfW;     { очень узкий настил: перила по краю }

    OffsetPolyline(Specs[s].Center,  railOff, RailL);
    OffsetPolyline(Specs[s].Center, -railOff, RailR);
    if Length(Deck.Sections)=Length(Deck.Center) then
      for i:=0 to High(Deck.Sections) do with Deck.Sections[i] do begin
        insetX:=Negative.X-Positive.X;insetZ:=Negative.Z-Positive.Z;
        scale:=BRIDGE_RAIL_INSET_M/Max(0.5,Hypot(insetX,insetZ));
        RailL[i].X:=Positive.X+scale*insetX;RailL[i].Z:=Positive.Z+scale*insetZ;
        RailR[i].X:=Negative.X-scale*insetX;RailR[i].Z:=Negative.Z-scale*insetZ
      end;

    for RailKind:=brConcrete to brMetal do begin
    if RailKind=brMetal then concMat:=Ord(fmMetal) else concMat:=Ord(fmConcrete);
    if (Specs[s].Details.PositiveRail<>RailKind) and
       (Specs[s].Details.NegativeRail<>RailKind) and
       not ((RailKind=brConcrete) and Specs[s].Details.Suspension and not PaintedSpans) then Continue;
    if Fences.Fences[concMat]=nil then Fences.Fences[concMat]:=TMesh.Create;
    RailMesh:=Fences.Fences[concMat];
    preVert := RailMesh.VertexCount;
    preTri  := RailMesh.TriangleCount;

    if (Inner[s]<>1) and (Specs[s].Details.PositiveRail=RailKind) then
      EmitRailRun(RailL, Specs[s].CenterY, BRIDGE_RAIL_HEIGHT_M, concMat, RailMesh, Specs[s].WayId,
        Deck.Sections,1,Deck);
    if (Inner[s]<>-1) and (Specs[s].Details.NegativeRail=RailKind) then
      EmitRailRun(RailR, Specs[s].CenterY, BRIDGE_RAIL_HEIGHT_M, concMat, RailMesh, Specs[s].WayId,
        Deck.Sections,-1,Deck);
    RailMesh.CurrentOsmId:=Specs[s].WayId;
    if (RailKind=brConcrete) and not PaintedSpans then
      EmitBridgeDetails(Specs[s].Details,Specs[s].Center,Specs[s].CenterY,Specs[s].Width,RailMesh);
    RailMesh.CurrentOsmId:=0;

    vEnd  := RailMesh.VertexCount;
    tEnd  := RailMesh.TriangleCount;
    vspan := vEnd - preVert;
    if vspan <= 0 then Continue;
    Inc(rails);

    { один якорь на мост (оба парапета имеют общий центр -> один тайл),
      раскладка как у TFenceBuilder.BuildAll / зданий }
    sumX := 0; sumZ := 0;
    for i := preVert to vEnd - 1 do
    begin
      sumX := sumX + RailMesh.VertexAt[i].Position.X;
      sumZ := sumZ + RailMesh.VertexAt[i].Position.Z;
    end;
    sumX := sumX / vspan;
    sumZ := sumZ / vspan;

    an := Length(Fences.TileAnchors);
    SetLength(Fences.TileAnchors, an + 1);
    Fences.TileAnchors[an].Material  := concMat;
    Fences.TileAnchors[an].AnchorX   := sumX;
    Fences.TileAnchors[an].AnchorZ   := sumZ;
    Fences.TileAnchors[an].TriStart  := preTri;
    Fences.TileAnchors[an].TriEnd    := tEnd;
    Fences.TileAnchors[an].VertStart := preVert;
    Fences.TileAnchors[an].VertEnd   := vEnd;
    end;
  end;

  { настил дописан в композит — вернуть массивы к точной длине для тайлера }
  CutBridgeFootprints(Composite,preComposTris,RoadSegs,Specs);
  EmitSharedDeckSeams(Specs,Composite);
  Composite.TrimArrays;

  if Assigned(LogProc) then
    LogProc(Format('Osm3dGeomBridges: %d deck(s) добавили +%d верш / +%d тре, ' +
      '%d пар парапетов (в меш заборов); грунт-композит теперь %d верш / %d тре',
      [decks, Composite.VertexCount - preComposVerts,
       Composite.TriangleCount - preComposTris, rails,
       Composite.VertexCount, Composite.TriangleCount]));
end;

{ Carve one approach instead of leaving wedges of terrain and open
  ballast between the merged strips. The rail-head layer still wins over
  the approach. A disconnected end or elevated continuation gets no fill. }
procedure AppendLanding(const S:TBridgeSpec;E:Integer;var Roads:TRoadMeshes);
var Dir,Mid:TXZ; W,H,Side,Start,Along,Reach,Outer,EndHalf:Double;
  Edges:TRibbonEdgePointArray;Link:TXZArray;K:TRoadKind;Owner:Int64;
  I,N:Integer;Foot:Boolean;
  function Ahead(const P:TXZ):Double;
  begin Result:=(P.X-Mid.X)*Dir.X+(P.Z-Mid.Z)*Dir.Z end;
  function Across(const P:TXZ):Double;
  begin Result:=(P.X-Mid.X)*Dir.Z-(P.Z-Mid.Z)*Dir.X end;
  procedure Row(T,A,B:Double);
  begin
    with Edges[N] do begin
      Right.X:=Mid.X+T*Dir.X+B*Dir.Z;
      Right.Z:=Mid.Z+T*Dir.Z-B*Dir.X;
      Left.X:=Mid.X+T*Dir.X+A*Dir.Z;
      Left.Z:=Mid.Z+T*Dir.Z-A*Dir.X;
      AccumLen:=T
    end;
    Inc(N)
  end;
begin
  Link:=S.GroundApproach[E];
  if (Length(Link)<2) or S.WeldJoints or S.Overpass or S.ExplicitDetails then Exit;
  if E=0 then Owner:=S.ApprStartWayId else Owner:=S.ApprEndWayId;
  if (Owner<=0) or not BridgeEndFrame(S,E*High(S.Center),Mid,Dir,W) then Exit;
  K:=rkMajor;
  while (K<=rkCycleway) and (GROUND_MAT_FOR_ROAD[K]<>S.Mat) do Inc(K);
  if K>rkCycleway then Exit;
  Foot:=K in [rkFootway,rkCycleway];
  H:=0.5*W;
  Start:=Ahead(Link[0]);
  if (Abs(Start)>3.0) or (Abs(Across(Link[0]))>H+0.20) then Exit;
  SetLength(Edges,3);N:=0;
  Row(-1/32,-H,H);
  if Foot then begin
    { A footpath may turn along the embankment at the very first node.
      Keep a pavement landing across the full width of its parapet. }
    Reach:=EnsureRange(Max(0.0,Start)+1.4*W,2.0,5.75);
    if Length(S.CurbEdge)<>Length(S.Center) then Exit;
    Side:=Sign(Across(S.CurbEdge[E*High(S.Center)]));
    { The carriageway tapers on its way to the intersection. Extend
      the lower-priority pedestrian strip into that taper. Its edge is
      then carved against the motor surface, never against open water. }
    if Side>0 then Row(Reach,-H,H+0.62*Reach)
    else Row(Reach,-H-0.62*Reach,H)
  end else begin
    if not S.CommonDeck or (S.OutlineId=0) or (Length(S.Tracks)=0) then Exit;
    Side:=Sign(Across(S.Median[E]));
    if Side=0 then Exit;
    I:=1;
    while (I<High(Link)) and (Ahead(Link[I])<0.7*W) and
      (Ahead(Link[I+1])>Ahead(Link[I])) do Inc(I);
    Along:=Ahead(Link[I]);
    if (Along-Start<0.25) or (Along<0.5) then Exit;
    Reach:=Min(Along,W);
    if Start>0.05 then Row(Start,-H,H);
    EndHalf:=0.5*S.ApproachWidth[E];
    if EndHalf<0.5 then EndHalf:=0.5*S.BankWidth;
    Outer:=Across(Link[0])+(Across(Link[I])-Across(Link[0]))*
      (Reach-Start)/(Along-Start)-Side*EndHalf;
    Outer:=EnsureRange(Outer*Side,-H,0.0)*Side;
    if Side<0 then Row(Reach,-H,Outer)
    else Row(Reach,Outer,H)
  end;
  SetLength(Edges,N);
  TRoadBuilder.AddJunctionStrip(Roads,K,Edges,Owner,S.UVScaleY,S.UVMinX,S.UVMaxX)
end;

class procedure TBridgeBuilder.ClipRoadsUnderDecks(const Specs: TBridgeSpecArray;
  var Roads: TRoadMeshes; LogProc: TLogProc);
var
  Lines: TDeckClipLineArray;
  ByWay:TDeckLineHeads;
  HasBankFit:Boolean;
  nLines, s, kd, meshes, ringN, Head: Integer;
  RoadKind: TRoadKind;
  C: TXZArray;

  { Поперечник в точке стыка: полуплоскость «наружу» от моста (оставить
    дорогу на стороне Out, убрать полотно, ушедшее на заезд/пролёт). }
  procedure AddLine(WayId: Int64; Reach: Double; EndIndex: Integer);
  var
    Width,X0,Z0,RawDx,RawDz:Double;
    Mid,Outward:TXZ;
    j: Integer;
  begin
    if WayId = 0 then Exit;
    if not BridgeEndFrame(Specs[s],EndIndex*(kd-1),Mid,Outward,Width) then Exit;
    X0:=Mid.X;Z0:=Mid.Z;RawDx:=Outward.X;RawDz:=Outward.Z;
    { не дублировать ту же (way, точка) }
    for j := 0 to nLines - 1 do
      if (Lines[j].WayId = WayId) and
         (Sqr(Lines[j].Px - X0) + Sqr(Lines[j].Pz - Z0) < 0.01) then
        Exit;
    if nLines >= Length(Lines) then SetLength(Lines, (nLines + 1) * 2);
    Lines[nLines].Depth := Max(Reach,BRIDGE_DECK_OVERLAP_M)+Width;
    Lines[nLines].HalfWidth := 0.5*Width+0.1;
    Lines[nLines].WayId := WayId;
    if (Specs[s].BankWidth>0) and not Specs[s].WeldJoints then
    begin
      HasBankFit:=True;
      Lines[nLines].Bank:=Specs[s].BankNode[EndIndex];
      Lines[nLines].BankWidth:=Specs[s].BankWidth;
      if Specs[s].CommonDeck then
        Lines[nLines].Inner:=(Specs[s].Median[EndIndex].X-X0)*RawDz-
          (Specs[s].Median[EndIndex].Z-Z0)*RawDx
      else Lines[nLines].Inner:=0;
      Lines[nLines].FitHalf:=Width*0.5
    end else if Specs[s].Overpass and (Specs[s].ApproachWidth[EndIndex]>0) then
    begin
      { Fit the approach on the same cross-section as the actual deck.
        Even a small directional difference otherwise leaves triangular
        slivers of grass. Retain the width of the connecting road for
        validation and the transition away from the support. }
      HasBankFit:=True;
      Lines[nLines].Overpass:=True;
      Lines[nLines].JoinedTaper:=Specs[s].JoinedTaper[EndIndex];
      if Lines[nLines].JoinedTaper then Lines[nLines].Bank:=Specs[s].BankNode[EndIndex]
      else Lines[nLines].Bank:=Specs[s].Center[EndIndex*(kd-1)];
      Lines[nLines].BankWidth:=Specs[s].ApproachWidth[EndIndex];
      Lines[nLines].FitHalf:=Width*0.5
    end;
    { The integer carve rounds to a 1/64 m grid. Leave one cell for
      CutBridgeFootprints to trim against the actual floating-point edge.
      A first cut exactly on the line can round away from the support. }
    Lines[nLines].Px := X0-RawDx/64;
    Lines[nLines].Pz := Z0-RawDz/64;
    Lines[nLines].OutDx := RawDx; Lines[nLines].OutDz := RawDz;
    Inc(nLines);
  end;

  { IntRings карва строились ДО клипа — без пересборки асфальт снова
    попадёт под палубу через LayerFromBag. Кольца = граница clipped UVMesh. }
  procedure RebuildIntRings(var Bag: TLatRingBag; UV: TMesh);
  var
    L: TIntCaptureLayer;
    I, RN: Integer;
  begin
    Bag.Rings := nil;
    Bag.N := 0;
    if (UV = nil) or (UV.TriangleCount = 0) then Exit;
    L.Mesh := UV;
    L.MatId := 0;
    L.ZIndex := 0;
    L.UVMode := iumNone;
    L.InvUV := 0;
    L.Rings := nil;
    RN := CaptureMeshBoundaryInt(L,True);
    if RN <= 0 then Exit;
    SetLength(Bag.Rings, RN);
    for I := 0 to RN - 1 do
      Bag.Rings[I] := L.Rings[I];
    Bag.N := RN;
  end;

  { Только half-plane на стыке (Сазерленд–Ходжман → новые вершины на линии).
    Elevated-corridor wipe снят: резал поперечку и «съедал» целые треугольники.
    Int-first: клип UVMesh + пересборка IntRings. }
  function ClipKind(M: TMesh; UV: TMesh; var Bag: TLatRingBag; Paint:Boolean=False): Integer;
  var
    Hit: Boolean;
  begin
    Result := 0;
    Hit := False;
    if nLines <= 0 then Exit;
    if (UV <> nil) and (UV.TriangleCount > 0) then
      if ClipMeshUnderDecks(UV, Lines, ByWay, HasBankFit, Paint) then
        Hit := True;
    if (M <> nil) and (M.TriangleCount > 0) then
      if ClipMeshUnderDecks(M, Lines, ByWay, HasBankFit, Paint) then
        Hit := True;
    if not Hit then Exit;
    Result := 1;
    if UV <> nil then
      RebuildIntRings(Bag, UV)
    else if M <> nil then
      RebuildIntRings(Bag, M);
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1617);{$ENDIF}
  if Length(Specs) = 0 then Exit;
  Lines := nil; nLines := 0; HasBankFit:=False;

  for s := 0 to High(Specs) do
  begin
    C := Specs[s].Center;
    kd := Length(C);
    if kd < 2 then Continue;
    { A connected approach ends on the OUTSIDE edge of the support.
      The last 2.5 m still cover the bank, but no longer share asphalt
      with the approach. A dead end has no approach id and is skipped. }
    AddLine(Specs[s].ApprStartWayId, Specs[s].StartReach, 0);
    AddLine(Specs[s].ApprEndWayId, Specs[s].EndReach, 1);
  end;

  if nLines > 0 then
    SetLength(Lines, nLines);

  { Lookup the small set of relevant ends by owner once per face.
    Preserve the original order when one road links successive bridges. }
  ByWay:=TDeckLineHeads.Create;
  try
    for s:=nLines-1 downto 0 do
    begin
      if not ByWay.TryGetValue(Lines[s].WayId,Head) then Head:=-1;
      Lines[s].Next:=Head;
      ByWay.AddOrSetValue(Lines[s].WayId,s)
    end;
  meshes := 0; ringN := 0;
  Inc(meshes, ClipKind(Roads.Major,     Roads.UVMesh[rkMajor],     Roads.IntRings[rkMajor]));
  Inc(meshes, ClipKind(Roads.Secondary, Roads.UVMesh[rkSecondary], Roads.IntRings[rkSecondary]));
  Inc(meshes, ClipKind(Roads.Minor,     Roads.UVMesh[rkMinor],     Roads.IntRings[rkMinor]));
  Inc(meshes, ClipKind(Roads.Service,   Roads.UVMesh[rkService],   Roads.IntRings[rkService]));
  Inc(meshes, ClipKind(Roads.Footway,   Roads.UVMesh[rkFootway],   Roads.IntRings[rkFootway]));
  Inc(meshes, ClipKind(Roads.Cycleway,  Roads.UVMesh[rkCycleway],  Roads.IntRings[rkCycleway]));
  Inc(meshes, ClipKind(Roads.Railway,   Roads.UVMesh[rkRailway],   Roads.IntRings[rkRailway]));
  Inc(meshes, ClipKind(Roads.DirtPath,  Roads.UVMesh[rkDirtPath],  Roads.IntRings[rkDirtPath]));
  Inc(meshes, ClipKind(Roads.SandPath,  Roads.UVMesh[rkSandPath],  Roads.IntRings[rkSandPath]));
  { Common pavement must obey the same bridge seam as its source ribbon. }
  for RoadKind:=Low(TRoadKind) to High(TRoadKind) do
  begin
    Inc(meshes,ClipKind(nil,Roads.JunctionUV[RoadKind],Roads.JunctionRings[RoadKind],True));
    Inc(meshes,ClipKind(nil,Roads.ThroughUV[RoadKind],Roads.ThroughRings[RoadKind],True))
  end;
  if AlignTramEnds(Specs,Roads.UVMesh[rkRailway]) then
    RebuildIntRings(Roads.IntRings[rkRailway],Roads.UVMesh[rkRailway]);
  for s:=0 to High(Specs) do if Specs[s].SharedLanding then begin
    AppendLanding(Specs[s],0,Roads);
    AppendLanding(Specs[s],1,Roads)
  end;
  ringN := Roads.IntRings[rkMajor].N + Roads.IntRings[rkSecondary].N +
    Roads.IntRings[rkMinor].N + Roads.IntRings[rkService].N +
    Roads.IntRings[rkFootway].N + Roads.IntRings[rkCycleway].N;

  if Assigned(LogProc) then
    LogProc(Format('Osm3dGeomBridges: road clip half-plane junctions=%d, ' +
      '%d class mesh(es) re-sliced (int rings bag N~%d); ' +
      'разрез стыка, поперечка не трогается',
      [nLines, meshes, ringN]));
  finally ByWay.Free end;
end;

class procedure TBridgeBuilder.BuildAll(Dataset: TOSMDataset;
  Projection: TLocalProjection; Sampler: TTerrainSampler;
  Composite: TGroundCompositeMesh; var Fences: TFenceMeshes;
  GenerateFences: Boolean; LogProc: TLogProc; AFitLayer: TFitHeightLayer);
var
  Specs: TBridgeSpecArray;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1616);{$ENDIF}
  if (Dataset = nil) or (Projection = nil) or (Composite = nil) then Exit;
  Specs := Collect(Dataset, Projection, Sampler, LogProc, nil, AFitLayer);
  if Length(Specs) = 0 then Exit;
  Emit(Specs, Composite, Fences, GenerateFences, LogProc);
end;

end.

unit Osm3dGeomTunnels;

{ overflow/range-проверки выключены намеренно (как в смежных модулях геометрии:
  упаковка/арифметика индексов рассчитывает на тот же режим). }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
{$codepage UTF8}

{ Tunnels for the ground composite — «мост наоборот» (образец: Osm3dGeomBridges).
    1. Tunnel ways are excluded from the road meshes (TRoadBuilder.BuildAll,
       OsmWayIsTunnel) — the carve only cuts what is in the meshes, so the
       hillside ABOVE the bore stays un-cut (мост: земля под настилом;
       туннель: склон над трубой).
    2. AFTER the carve this builder emits:
       • НИЖНЕЕ ПОЛОТНО — тот же настил, что у моста (TBridgeBuilder.EmitDeck,
         дорожный материал/UV/намотка), только ОПУЩЕННЫЙ под рельеф, а не
         поднятый над ним;
       • БЕТОННАЯ ОБДЕЛКА — боковые стены, торцевые стены обоих порталов и
         потолок — дописывается в массив стен ЗДАНИЙ (Buildings.Walls) палитрой
         «бетон» (TUNNEL_WALL_PALETTE), UV прижаты к глухой полосе фасада —
         приём cooling tower из Osm3dGeomBuildings. Перил нет — стены вместо
         них.
  Высота полотна — ВСЕГДА ниже композита земли: потолок трубы (полотно +
  TUNNEL_CLEAR_HEIGHT_M) удерживается под рельефом с запасом TUNNEL_COVER_M,
  допустимое заглубление растёт от порталов по пандусу TUNNEL_RAMP_SLOPE_DEG
  (на торцах 0 — шов с дорогой). Базовый профиль: с активным FIT-слоем —
  повертексно RoadTargetGeo (уровень, где реально ехали), без FIT — ровный
  забой на min-рельефе вдоль пути минус CLEAR+COVER+TUNNEL_BORE_DIG_M; оба
  профиля затем режутся сверху ограничением заглубления. Оба конца получают
  пятку-перекрытие на примыкающую дорогу — закрывает поперечный шов. }

interface

uses
  Classes,
  SysUtils,
  Math,
  CastleVectors,
  Osm3dGeoMath,           { TLatLon, TLocalProjection, TXZ / TXZArray, TLogProc }
  Osm3dGeomMesh,          { TMesh, TMeshVertex, MakeUV }
  Osm3dOsmData,           { TOSMDataset / TOSMWay / TOSMNode, NodePlanePos }
  Osm3dGeomTerrain,       { TTerrainSampler }
  Osm3dFitHeightLayer,    { TFitHeightLayer — нижний уровень FIT (дорога в трубе) }
  Osm3dGeomRoads,         { TRoadBuilder, TRoadParams, OsmWayIsTunnel }
  Osm3dGroundComposite,   { TGroundCompositeMesh, GROUND_MAT_FOR_ROAD, TGroundMaterialId }
  Osm3dGeomBridges,       { TBridgeSpec / TBridgeSpecArray / TBridgeBuilder.EmitDeck }
  Osm3dGeomFences, Osm3dJunctionGrades, Osm3dGroundSurfaceQuery,
  Osm3dGeomBuildings      { TBuildingMeshes, TBuildingTileAnchor }
  ;

const
  { Туннели короче этого (по проекции) игнорируются — случайный tunnel=yes на
    перемычке-проходе только засорил бы сцену. }
  TUNNEL_MIN_LEN_M        = 1.0;
  { Габарит трубы над полотном (низ потолка), м. }
  TUNNEL_CLEAR_HEIGHT_M   = 5.0;
  { Стены продлены НИЖЕ полотна — закрывают шов «стена/настил». }
  TUNNEL_WALL_BELOW_M     = 0.30;
  { Вылет торцевой стенки за габарит трубы (обрамление портала), м. }
  TUNNEL_PORTAL_FLANGE_M  = 0.60;
  { Верх торцевой стенки над потолком, м. }
  TUNNEL_PORTAL_TOP_M     = 0.80;
  { Боковые крылья оголовка за габарит трубы: закрывают фронт вырезанного
    земляного вала на всю ширину траншеи (BLEND выравнивания ~6 м + запас). }
  TUNNEL_PORTAL_WING_M    = 7.0;
  { Возвышение оголовка/козырька над рельефом у портала, м. }
  TUNNEL_PORTAL_CAP_H_M   = 0.30;
  { The concrete headwall is at the front of the cap. There is no
    rectangular cut beyond the face that would need a long canopy. }
  PORTAL_COPING_M         = 0.18;
  PORTAL_SLAB_M           = 10.5;
  { Полотно заходит на дорогу за торцами — закрывает поперечный шов. }
  TUNNEL_DECK_OVERLAP_M   = 2.5;
  { Микролифт пятки-перекрытия над дорогой — против z-fight на шве. }
  TUNNEL_DECK_LIFT_M      = 0.03;
  { Опускание забоя под минимальный рельеф вдоль пути (режим без FIT), м. }
  TUNNEL_BORE_DIG_M       = 0.5;
  { Запас грунта над потолком трубы: полотно заглубляется так, чтобы потолок
    (полотно + CLEAR) оставался ниже композита земли хотя бы на эту толщину. }
  TUNNEL_COVER_M          = 1.0;
  { Глубина заложения полотна под композитом: потолок трубы (полотно+CLEAR)
    + запас грунта (COVER) + докопка. На эту глубину ныряет и подходная
    траншея (съезд до портала по пандусу TUNNEL_RAMP_SLOPE_DEG). }
  TUNNEL_DECK_DEPTH_M     = TUNNEL_CLEAR_HEIGHT_M + TUNNEL_COVER_M
                          + TUNNEL_BORE_DIG_M;
  { Уклон внутреннего съезда от портала в забой (режим без FIT), градусы. }
  TUNNEL_RAMP_SLOPE_DEG   = 8.0;
  { Палитра стен зданий «бетон» (Osm3dGeomBuildings: concrete/plaster → 2). }
  TUNNEL_WALL_PALETTE     = 2;

type
  TTunnelBuilder = class
  public
    { Найти в датасете туннельные пути (OsmWayIsTunnel + реальный класс дороги)
      и разобрать каждый в TBridgeSpec — запись ОБЩАЯ с мостами (настил =
      нижнее полотно туннеля), поэтому эмит полотна переиспользует
      TBridgeBuilder.EmitDeck. Чистая функция — геометрию не пишет.
      AFitLayer (опц.) — полотно на уровне, где реально ехали (RoadTargetGeo);
      nil / вне покрытия = забой по рельефу.
      AApproachSegs (out) — подходные съезды с ЯВНЫМ профилем высот: по ним
      LevelRoadsInComposite тянет траншею, и полотно ныряет под композит
      ДО портала (а не за ним, внутри трубы).
      APortalTerr (out) — рельеф у торцов каждого spec'а [2i]=начало,
      [2i+1]=конец (по Spec.Num): высота оголовков/козырьков порталов. }
    class function Collect(Dataset: TOSMDataset; Projection: TLocalProjection;
      Sampler: TTerrainSampler; LogProc: TLogProc;
      AFitLayer: TFitHeightLayer;
      out AApproachSegs: TTunnelApproachSegArray;
      out APortalTerr: TSingleArray;
      const SurfaceRoads:TRoadCenterlineSegArray=nil;
      const Passages:TSurfacePassages=nil): TBridgeSpecArray; static;

    { Записать нижние полотна в композит (TBridgeBuilder.EmitDeck) и бетонные
      трубы (стены/торцы/потолок) в Buildings.Walls[TUNNEL_WALL_PALETTE]
      (+ якоря тайлов). Меняет Composite (append + TrimArrays) и Buildings
      (append вершин + TileAnchors). ДО труб — хирургия проёмов: из
      композита вырезаются крутые треугольники подъёма у порталов (иначе
      земляной вал закрывает устье), края выреза закрывает оголовок с
      козырьком. APortalTerr — рельеф у торцов (из Collect, [2i]/[2i+1] по
      Spec.Num; nil/короткий = фолбэк над потолком). }
    class procedure Emit(const Specs: TBridgeSpecArray;
      Composite: TGroundCompositeMesh; var Buildings: TBuildingMeshes;
      const APortalTerr: TSingleArray;
      LogProc: TLogProc;const Fences:TFenceMeshes;var Surface:TGroundSurfaceQuery;
      const Roads:TRoadCenterlineSegArray=nil;const Grades:TJunctionGrades=nil;
      Sampler:TTerrainSampler=nil;Projection:TLocalProjection=nil); static;
  end;

implementation

uses Osm3dTunnelArchitecture,Osm3dTunnelGallery, Osm3dBridgeForks,Osm3dTunnelClearance,Osm3dDrivewayTunnels,Osm3dGaragePortals;

function Clearance(const S:TBridgeSpec):Single;inline;
begin
  if S.TunnelHeadroom>0 then Result:=S.TunnelHeadroom else Result:=TUNNEL_CLEAR_HEIGHT_M
end;

{ ----------------------------------------------------------------- helpers }

{ Сэмплинг высоты рельефа — общий SampleTerrainYXZ в Osm3dGeomTerrain
  (тот же скорректированный сэмплер с NaN-защитой, что у мостов); перпендикуляры
  и смещённые ломаные — общие PerpAt/OffsetPolyline в Osm3dGeoMath. }

{ Квад с гарантированной намоткой ПОД заданную нормаль: порядок вершин
  разворачивается, если геометрическая нормаль смотрит против N. UV прижаты
  к глухой полосе бетонного фасада (V=0), U — пробег (как cooling tower).
  Меши зданий MakeWindingMatchNormals для нас не вызывают (трубы дописаны
  после их билда) — поэтому намотку держим сами. }
procedure AddQuadN(Target: TMesh; const P0, P1, P2, P3: TVector3;
  const N: TVector3; U0, U1: Single);
var
  cx, cy, cz, d: Double;
  v0, v1, v2, v3: Integer;
begin
  cx := (P1.Y - P0.Y) * (P2.Z - P0.Z) - (P1.Z - P0.Z) * (P2.Y - P0.Y);
  cy := (P1.Z - P0.Z) * (P2.X - P0.X) - (P1.X - P0.X) * (P2.Z - P0.Z);
  cz := (P1.X - P0.X) * (P2.Y - P0.Y) - (P1.Y - P0.Y) * (P2.X - P0.X);
  d := cx * N.X + cy * N.Y + cz * N.Z;
  if d >= 0 then
  begin
    v0 := Target.AddVertex(P0, N, MakeUV(U0, 0.0));
    v1 := Target.AddVertex(P1, N, MakeUV(U1, 0.0));
    v2 := Target.AddVertex(P2, N, MakeUV(U1, 0.0));
    v3 := Target.AddVertex(P3, N, MakeUV(U0, 0.0));
    Target.AddQuad(v0, v1, v2, v3);
  end
  else
  begin
    v0 := Target.AddVertex(P0, N, MakeUV(U0, 0.0));
    v3 := Target.AddVertex(P3, N, MakeUV(U0, 0.0));
    v2 := Target.AddVertex(P2, N, MakeUV(U1, 0.0));
    v1 := Target.AddVertex(P1, N, MakeUV(U1, 0.0));
    Target.AddQuad(v0, v3, v2, v1);
  end;
end;

function PortalTop(CeilingY,TerrainY:Single;HasTerrain,Driveway:Boolean):Single;inline;
begin
  if Driveway then Result:=CeilingY+0.32 else Result:=CeilingY+TUNNEL_PORTAL_TOP_M;
  if HasTerrain then Result:=Max(Result,TerrainY+TUNNEL_PORTAL_CAP_H_M)
end;

{ ------------------------------------------------------ бетонная обделка }

{ Одна труба: боковые стены от (полотно − TUNNEL_WALL_BELOW_M) до (полотно +
  TUNNEL_CLEAR_HEIGHT_M), потолок между верхами стен, торцевые стены на обоих
  концах. Нормали — ВНУТРЬ трубы (стены/потолок видны из проезда), у
  торцевых — НАРУЖУ (фасад портала).
  Оголовок портала (terrP = рельеф у торца, из Collect): ПОЛНАЯ стена через
  всю ширину траншеи от полотна до (рельеф + TUNNEL_PORTAL_CAP_H_M) с
  проёмом = сечение трубы — закрывает фронт вырезанного хирургией земляного
  вала (CarvePortalOpenings); сверху — горизонтальный козырёк над вырезом
  (от подхода до глубины бура) с бортиками. Один якорь на трубу — как у
  зданий/заборов. }
procedure EmitTube(const Spec: TBridgeSpec; var Buildings: TBuildingMeshes;
  terrS, terrE: Single; hasTerr: Boolean; wingS, wingE: Single;
  const AllTubes:TBridgeSpecArray;TubeIndex:Integer;const Gallery:TGalleryLink;
  const Roads:TRoadCenterlineSegArray;const Grades:TJunctionGrades;
  Sampler:TTerrainSampler;Projection:TLocalProjection;var Medians:TMedianEdges;
  Surface:TGroundSurfaceQuery);
var
  L, R: TXZArray;
  i, hi, preVert, preTri, vEnd, tEnd, vspan, an: Integer;
  halfW: Single;
  yB0, yB1, yT0, yT1: Single;
  u0, u1: Single;
  WallMesh: TMesh;
  prevOsm: Int64;
  NL, NR, ND, NOut: TVector3;
  px, pz, ox, oz, dl: Double;
  sumX, sumZ: Single;
  pLO, pRO: TVector3;
  Dressed:Boolean;
  Style:TTunnelStyle;

  procedure EmitPortal(idx, innerIdx: Integer; terrP: Single; wingP: Single);
  var
    Lx, Lz, Rx, Rz: Double;
    yBv, yTv, yTop: Single;
    cfx, cfz, cbx, cbz, wing: Double;
    NUp, NSide: TVector3;
  begin
    { направление НАРУЖУ из трубы через торец idx }
    ox := Spec.Center[idx].X - Spec.Center[innerIdx].X;
    oz := Spec.Center[idx].Z - Spec.Center[innerIdx].Z;
    dl := Sqrt(ox*ox + oz*oz);
    if dl < 1e-9 then Exit;
    ox := ox/dl; oz := oz/dl;
    NOut := Vector3(Single(ox), 0.0, Single(oz));
    { перпендикуляр торца (как у стен) и внешние грани крыльев }
    Lx := L[idx].X; Lz := L[idx].Z;
    Rx := R[idx].X; Rz := R[idx].Z;
    wing := wingP;
    pLO := Vector3(Single(Lx - px * wing), 0.0, Single(Lz - pz * wing));
    pRO := Vector3(Single(Rx + px * wing), 0.0, Single(Rz + pz * wing));
    yBv := Spec.CenterY[idx] - TUNNEL_WALL_BELOW_M;
    yTv := Spec.CenterY[idx] + Clearance(Spec);
    yTop:=PortalTop(yTv,terrP,hasTerr,Spec.TunnelHeadroom>0);
    if Dressed then begin
      DressPortal(WallMesh,Vector3(Single(Spec.Center[idx].X),Spec.CenterY[idx],
        Single(Spec.Center[idx].Z)),NOut,halfW,wingP,Clearance(Spec),yTop,Style);
      RetainingWalls(WallMesh,AllTubes,TubeIndex,Ord(idx<>0),yTop,wingP,PORTAL_SLAB_M,Style,
        Roads,Grades,Sampler,Projection,Medians,Surface);
    end;
    { левое крыло: от внешней грани до стены трубы, ВСЯ высота }
    AddQuadN(WallMesh,
      Vector3(pLO.X, yBv, pLO.Z), Vector3(Single(Lx), yBv, Single(Lz)),
      Vector3(Single(Lx), yTop, Single(Lz)), Vector3(pLO.X, yTop, pLO.Z),
      NOut, 0.0, 1.0);
    { правое крыло }
    AddQuadN(WallMesh,
      Vector3(Single(Rx), yBv, Single(Rz)), Vector3(pRO.X, yBv, pRO.Z),
      Vector3(pRO.X, yTop, pRO.Z), Vector3(Single(Rx), yTop, Single(Rz)),
      NOut, 0.0, 1.0);
    { перемычка над проездом — во всю ширину сечения }
    AddQuadN(WallMesh,
      Vector3(Single(Lx), yTv, Single(Lz)), Vector3(Single(Rx), yTv, Single(Rz)),
      Vector3(Single(Rx), yTop, Single(Rz)), Vector3(Single(Lx), yTop, Single(Lz)),
      NOut, 0.0, 1.0);
    cfx := Spec.Center[idx].X + ox * PORTAL_COPING_M;
    cfz := Spec.Center[idx].Z + oz * PORTAL_COPING_M;
    cbx := Spec.Center[idx].X - ox * PORTAL_SLAB_M;
    cbz := Spec.Center[idx].Z - oz * PORTAL_SLAB_M;
    { The apron must cover the opening as well as its lateral wings. Previously
      a narrow cap (wing only) left sky gaps along both sides of the portal. }
    wing := halfW + wingP;
    NUp := Vector3(0.0, 1.0, 0.0);
    AddQuadN(WallMesh,
      Vector3(Single(cfx - px * wing), yTop, Single(cfz - pz * wing)),
      Vector3(Single(cfx + px * wing), yTop, Single(cfz + pz * wing)),
      Vector3(Single(cbx + px * wing), yTop, Single(cbz + pz * wing)),
      Vector3(Single(cbx - px * wing), yTop, Single(cbz - pz * wing)),
      NUp, 0.0, 1.0);
    { Front edge of the projecting coping. Keep it proud of the wall,
      so it never produces coincident triangles on the two wings. }
    AddQuadN(WallMesh,
      Vector3(Single(cfx-px*wing),yTop-0.26,Single(cfz-pz*wing)),
      Vector3(Single(cfx+px*wing),yTop-0.26,Single(cfz+pz*wing)),
      Vector3(Single(cfx+px*wing),yTop,Single(cfz+pz*wing)),
      Vector3(Single(cfx-px*wing),yTop,Single(cfz-pz*wing)),NOut,0,1);
    { бортик левый }
    NSide := Vector3(Single(-px), 0.0, Single(-pz));
    AddQuadN(WallMesh,
      Vector3(Single(cbx - px * wing), yBv, Single(cbz - pz * wing)),
      Vector3(Single(cfx - px * wing), yBv, Single(cfz - pz * wing)),
      Vector3(Single(cfx - px * wing), yTop, Single(cfz - pz * wing)),
      Vector3(Single(cbx - px * wing), yTop, Single(cbz - pz * wing)),
      NSide, 0.0, 1.0);
    { бортик правый }
    NSide := Vector3(Single(px), 0.0, Single(pz));
    AddQuadN(WallMesh,
      Vector3(Single(cfx + px * wing), yBv, Single(cfz + pz * wing)),
      Vector3(Single(cbx + px * wing), yBv, Single(cbz + pz * wing)),
      Vector3(Single(cbx + px * wing), yTop, Single(cbz + pz * wing)),
      Vector3(Single(cfx + px * wing), yTop, Single(cfz + pz * wing)),
      NSide, 0.0, 1.0);
    { бортик задний (внутрь бура) }
    NSide := Vector3(Single(-ox), 0.0, Single(-oz));
    AddQuadN(WallMesh,
      Vector3(Single(cbx - px * wing), Max(yTv+0.15,yTop-0.8), Single(cbz - pz * wing)),
      Vector3(Single(cbx + px * wing), Max(yTv+0.15,yTop-0.8), Single(cbz + pz * wing)),
      Vector3(Single(cbx + px * wing), yTop, Single(cbz + pz * wing)),
      Vector3(Single(cbx - px * wing), yTop, Single(cbz - pz * wing)),
      NSide, 0.0, 1.0);
  end;

begin
  if Length(Spec.Center) < 2 then Exit;
  if Length(Spec.CenterY) < Length(Spec.Center) then Exit;
  halfW := Spec.Width * 0.5;
  if halfW < 0.8 then halfW := 0.8;    { узкая дорожка — минимальный габарит трубы }

  WallMesh := Buildings.Walls[TUNNEL_WALL_PALETTE];
  if WallMesh = nil then
  begin
    WallMesh := TMesh.Create;
    Buildings.Walls[TUNNEL_WALL_PALETTE] := WallMesh;
  end;

  TunnelEdges(Spec,L,R);

  preVert := WallMesh.VertexCount;
  preTri  := WallMesh.TriangleCount;
  prevOsm := WallMesh.CurrentOsmId;
  WallMesh.CurrentOsmId := Spec.WayId;
  try
    hi := High(Spec.Center);
    Dressed:=MotorTunnel(Spec,Style);
    if Dressed then begin
      EmitLining(WallMesh,Spec,L,R,Clearance(Spec),Style,Gallery.Side);
      EmitTunnelGallery(WallMesh,Gallery,Spec,Clearance(Spec),Style.Spacing);
    end
    else for i := 0 to hi - 1 do
    begin
      yB0 := Spec.CenterY[i]   - TUNNEL_WALL_BELOW_M;
      yB1 := Spec.CenterY[i+1] - TUNNEL_WALL_BELOW_M;
      yT0 := Spec.CenterY[i]   + Clearance(Spec);
      yT1 := Spec.CenterY[i+1] + Clearance(Spec);
      u0 := Spec.AccumLen[i]   / 4.0;
      u1 := Spec.AccumLen[i+1] / 4.0;
      { нормали стен — горизонтально внутрь трубы }
      NL := Vector3(Single(R[i].X - L[i].X), 0.0, Single(R[i].Z - L[i].Z));
      NR := Vector3(Single(L[i].X - R[i].X), 0.0, Single(L[i].Z - R[i].Z));
      ND := Vector3(0.0, -1.0, 0.0);
      { левая стена }
      AddQuadN(WallMesh,
        Vector3(Single(L[i].X),   yB0, Single(L[i].Z)),
        Vector3(Single(L[i+1].X), yB1, Single(L[i+1].Z)),
        Vector3(Single(L[i+1].X), yT1, Single(L[i+1].Z)),
        Vector3(Single(L[i].X),   yT0, Single(L[i].Z)),
        NL, u0, u1);
      { правая стена }
      AddQuadN(WallMesh,
        Vector3(Single(R[i].X),   yB0, Single(R[i].Z)),
        Vector3(Single(R[i+1].X), yB1, Single(R[i+1].Z)),
        Vector3(Single(R[i+1].X), yT1, Single(R[i+1].Z)),
        Vector3(Single(R[i].X),   yT0, Single(R[i].Z)),
        NR, u0, u1);
      { потолок — нормаль вниз, в проезд }
      AddQuadN(WallMesh,
        Vector3(Single(L[i].X),   yT0, Single(L[i].Z)),
        Vector3(Single(L[i+1].X), yT1, Single(L[i+1].Z)),
        Vector3(Single(R[i+1].X), yT1, Single(R[i+1].Z)),
        Vector3(Single(R[i].X),   yT0, Single(R[i].Z)),
        ND, u0, u1);
    end;

    { оголовки обоих порталов (перпендикуляр торца — из PerpAt; рельеф
      торца — из Collect, фолбэк — над потолком) }
    if not Spec.TunnelJoint[0] then begin
      PerpAt(Spec.Center, 0,  px, pz);
      EmitPortal(0, 1, terrS, wingS)
    end;
    if not Spec.TunnelJoint[1] then begin
      PerpAt(Spec.Center, hi, px, pz);
      EmitPortal(hi, hi - 1, terrE, wingE)
    end;
  finally
    WallMesh.CurrentOsmId := prevOsm;
  end;

  { один якорь на трубу (центроид добавленных вершин), раскладка как у
    зданий/заборов — крышного диапазона нет (потолок живёт в стенах). }
  vEnd  := WallMesh.VertexCount;
  tEnd  := WallMesh.TriangleCount;
  vspan := vEnd - preVert;
  if vspan <= 0 then Exit;
  sumX := 0; sumZ := 0;
  for i := preVert to vEnd - 1 do
  begin
    sumX := sumX + WallMesh.VertexAt[i].Position.X;
    sumZ := sumZ + WallMesh.VertexAt[i].Position.Z;
  end;
  an := Length(Buildings.TileAnchors);
  SetLength(Buildings.TileAnchors, an + 1);
  Buildings.TileAnchors[an].Palette        := TUNNEL_WALL_PALETTE;
  Buildings.TileAnchors[an].AnchorX        := sumX / vspan;
  Buildings.TileAnchors[an].AnchorZ        := sumZ / vspan;
  Buildings.TileAnchors[an].WallsTriStart  := preTri;
  Buildings.TileAnchors[an].WallsTriEnd    := tEnd;
  Buildings.TileAnchors[an].WallsVertStart := preVert;
  Buildings.TileAnchors[an].WallsVertEnd   := vEnd;
  Buildings.TileAnchors[an].RoofsTriStart  := 0;
  Buildings.TileAnchors[an].RoofsTriEnd    := 0;
  Buildings.TileAnchors[an].RoofsVertStart := 0;
  Buildings.TileAnchors[an].RoofsVertEnd   := 0;
  Buildings.TileAnchors[an].NoShadowCast   := True;
end;

{ ------------------------------------------------------------- TTunnelBuilder }

class function TTunnelBuilder.Collect(Dataset: TOSMDataset;
  Projection: TLocalProjection; Sampler: TTerrainSampler; LogProc: TLogProc;
  AFitLayer: TFitHeightLayer;
  out AApproachSegs: TTunnelApproachSegArray;
  out APortalTerr: TSingleArray;
  const SurfaceRoads:TRoadCenterlineSegArray;
  const Passages:TSurfacePassages): TBridgeSpecArray;
var
  Way: TOSMWay;
  Params: TRoadParams;
  Mat: TGroundMaterialId;
  Node: TOSMNode;
  Pr: TVector3;
  C: TXZArray;
  CDeckY, FitY: TSingleArray;
  FitOk, Measured: array of Boolean;
  i, k, count, f0, l0: Integer;
  nApp: Integer;
  lastX, lastZ: Single;
  ddx, ddz, total: Single;
  haveLast, anyFit: Boolean;
  Ybore, teS, teE, rampTan, yR, terr: Single;
  LL: TLatLon;
  dy: Double;
  Spec: TBridgeSpec;
  nFit: Integer;

  { The terrain cut, road overlap, tunnel lining and visible headwall
    must use the same portal set. Build these only after matching ways.
    Preserve the original way id on every deck for the traffic graph. }
  procedure AddPortals(var S:TBridgeSpec;HasFit:Boolean);
  var E,J,P,Step,First,N,CountOut:Integer;
      X,Z,D,DX,DZ,H,Run,Lip:Double;
      Pos:TXZArray;Y:TSingleArray;Rows:TBridgeDeckSections;
  begin
    N:=Length(S.Center);First:=Ord(not S.TunnelJoint[0]);
    CountOut:=N+First+Ord(not S.TunnelJoint[1]);
    SetLength(Pos,CountOut);SetLength(Y,CountOut);
    Rows:=nil;
    if Length(S.Sections)=N then SetLength(Rows,CountOut);
    for J:=0 to N-1 do begin
      Pos[First+J]:=S.Center[J];Y[First+J]:=S.CenterY[J];
      if Length(Rows)>0 then Rows[First+J]:=S.Sections[J]
    end;
    for E:=0 to 1 do if not S.TunnelJoint[E] then begin
      J:=E*(CountOut-1);Step:=1-2*E;P:=J+Step;
      X:=Pos[P].X;Z:=Pos[P].Z;H:=Y[P];
      DX:=X-Pos[P+Step].X;DZ:=Z-Pos[P+Step].Z;
      D:=Max(1e-9,Hypot(DX,DZ));DX/=D;DZ/=D;
      if S.TunnelHeadroom>0 then Lip:=0.22 else Lip:=TUNNEL_DECK_OVERLAP_M;
      Run:=Max(0.5,APortalTerr[2*S.Num+E]-H)/rampTan+Lip;
      if nApp>=Length(AApproachSegs) then SetLength(AApproachSegs,nApp+16);
      with AApproachSegs[nApp] do begin
        Seg.WayId:=S.WayId;Seg.Width:=S.Width;
        if E=0 then begin
          Seg.X0:=X+DX*Run;Seg.Z0:=Z+DZ*Run;Seg.X1:=X;Seg.Z1:=Z;
          H0:=SampleTerrainYXZ(Sampler,Projection,Seg.X0,Seg.Z0);H1:=H;
          if not HasFit then Seg.Traffic.NodeB:=S.EndNodes[E]
        end else begin
          Seg.X0:=X;Seg.Z0:=Z;Seg.X1:=X+DX*Run;Seg.Z1:=Z+DZ*Run;
          H0:=H;H1:=SampleTerrainYXZ(Sampler,Projection,Seg.X1,Seg.Z1);
          if not HasFit then Seg.Traffic.NodeA:=S.EndNodes[E]
        end
      end;
      Inc(nApp);
      DX*=Lip;DZ*=Lip;
      Pos[J].X:=X+DX;Pos[J].Z:=Z+DZ;Y[J]:=H+TUNNEL_DECK_LIFT_M;
      if Length(Rows)>0 then begin
        Rows[J]:=Rows[P];
        Rows[J].Positive.X+=DX;Rows[J].Positive.Z+=DZ;
        Rows[J].Negative.X+=DX;Rows[J].Negative.Z+=DZ
      end
    end;
    S.Center:=Pos;S.CenterY:=Y;S.Sections:=Rows;
    SetLength(S.AccumLen,CountOut);S.AccumLen[0]:=0;
    for J:=1 to CountOut-1 do
      S.AccumLen[J]:=S.AccumLen[J-1]+Sqrt(Sqr(Pos[J].X-Pos[J-1].X)+
        Sqr(Pos[J].Z-Pos[J-1].Z)+Sqr(Y[J]-Y[J-1]))
  end;

  { Рельеф под полотном в (cx,cz) с поперечником (dirx,dirz): максимум по оси
    и обоим краям — зеркало HMaxAcross мостов: забой и габарит торцов меряем
    по самому высокому краю, чтобы стена не ушла под склон. }
  function HMaxAcross(cx, cz, dirx, dirz, halfW: Double): Single;
  var dl, ox, oz: Double; hL, hR: Single;
  begin
    Result := SampleTerrainYXZ(Sampler, Projection, Single(cx), Single(cz));
    dl := Sqrt(dirx*dirx + dirz*dirz);
    if (dl < 1e-9) or (halfW <= 0) then Exit;
    ox :=  dirz/dl * halfW;
    oz := -dirx/dl * halfW;
    hL := SampleTerrainYXZ(Sampler, Projection, Single(cx + ox), Single(cz + oz));
    hR := SampleTerrainYXZ(Sampler, Projection, Single(cx - ox), Single(cz - oz));
    if hL > Result then Result := hL;
    if hR > Result then Result := hR;
  end;

  { Рельеф НАД трубой в (cx,cz) с поперечником: МИНИМУМ по оси и краям —
    контроль заглубления полотна: потолок трубы не должен всплывать над
    самым низким местом композита над буром. }
  function HMinAcross(cx, cz, dirx, dirz, halfW: Double): Single;
  var dl, ox, oz: Double; hL, hR: Single;
  begin
    Result := SampleTerrainYXZ(Sampler, Projection, Single(cx), Single(cz));
    dl := Sqrt(dirx*dirx + dirz*dirz);
    if (dl < 1e-9) or (halfW <= 0) then Exit;
    ox :=  dirz/dl * halfW;
    oz := -dirx/dl * halfW;
    hL := SampleTerrainYXZ(Sampler, Projection, Single(cx + ox), Single(cz + oz));
    hR := SampleTerrainYXZ(Sampler, Projection, Single(cx - ox), Single(cz - oz));
    if hL < Result then Result := hL;
    if hR < Result then Result := hR;
  end;

begin
  Result := nil;
  count := 0;
  nFit := 0;
  nApp := 0;  AApproachSegs := nil;  APortalTerr := nil;
  C := nil; CDeckY := nil; FitY := nil;
  FitOk := nil; Measured := nil;
  rampTan:=Max(1e-4,Tan(TUNNEL_RAMP_SLOPE_DEG*Pi/180.0));
  if (Dataset = nil) or (Projection = nil) or (Dataset.Ways = nil) then Exit;

  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;
    if not OsmWayIsTunnel(Way.Tags) or IsSurfacePassage(Way.Id,Passages) then Continue;
    Params := TRoadBuilder.ParseRoadParams(Way.Tags);
    { Только автомобильные дороги: метро/жд (rkRailway: subway/tram/rail/...),
      пешеходные подземные переходы (rkFootway), вело- (rkCycleway) и
      грунтовые дорожки не строим; building_passage — проезд сквозь здание
      в уровне земли, а не бур — тоже мимо }
    if not (Params.Kind in [rkMajor, rkSecondary, rkMinor, rkService]) then Continue;
    if Way.Tags.GetLower('tunnel') = 'building_passage' then Continue;
    Mat := GROUND_MAT_FOR_ROAD[Params.Kind];
    if Mat = GROUND_MAT_NONE then Continue;
    if Length(Way.NodeRefs) < 2 then Continue;

    { проекция узлов + отбрасывание подряд идущих дубликатов }
    Spec:=Default(TBridgeSpec);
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
      if k=0 then Spec.EndNodes[0]:=Way.NodeRefs[i];
      Spec.EndNodes[1]:=Way.NodeRefs[i];
      C[k].X := Pr.X; C[k].Z := Pr.Z;
      lastX := Pr.X; lastZ := Pr.Z; haveLast := True;
      Inc(k);
    end;
    SetLength(C, k);
    if k < 2 then Continue;

    { длина пути + пробег от начала (для съездов и V-развёртки) }
    total := 0.0;
    for i := 1 to k - 1 do
    begin
      ddx := Single(C[i].X - C[i-1].X);
      ddz := Single(C[i].Z - C[i-1].Z);
      total := total + Sqrt(ddx*ddx + ddz*ddz);
    end;
    if total < TUNNEL_MIN_LEN_M then Continue;

    { FIT-профиль полотна (уровень, где реально ехали): нижний уровень слоя —
      дорога в трубе, пока рельеф сверху остаётся сырым холмом. }
    SetLength(FitY, k);
    SetLength(FitOk, k);
    anyFit := False;
    if (AFitLayer <> nil) and AFitLayer.Active then
      for i := 0 to k - 1 do
      begin
        LL := Projection.Unproject(Single(C[i].X), Single(C[i].Z));
        FitOk[i] := AFitLayer.RoadTargetGeo(LL, dy);
        if FitOk[i] then
        begin
          FitY[i] := Single(dy);
          anyFit := True;
        end;
      end;

    { Габариты земли на торцах — всегда (база забоя и подходных съездов). }
    teS := HMaxAcross(C[0].X, C[0].Z, C[1].X - C[0].X, C[1].Z - C[0].Z,
      Params.Width * 0.5);
    teE := HMaxAcross(C[k-1].X, C[k-1].Z, C[k-1].X - C[k-2].X, C[k-1].Z - C[k-2].Z,
      Params.Width * 0.5);

    SetLength(CDeckY, k);
    if anyFit then
    begin
      { пропуски заполняем ближайшим валидным: голова — первым, хвост —
        последним, середина — вперёд по ходу. }
      f0 := 0; while (f0 < k) and not FitOk[f0] do Inc(f0);
      l0 := k - 1; while (l0 >= 0) and not FitOk[l0] do Dec(l0);
      for i := 0 to f0 do FitY[i] := FitY[f0];
      for i := k - 1 downto l0 do FitY[i] := FitY[l0];
      for i := f0 + 1 to l0 - 1 do
        if not FitOk[i] then FitY[i] := FitY[i - 1];
      for i := 0 to k - 1 do CDeckY[i] := FitY[i];
      Inc(nFit);
    end
    else
    begin
      { Без FIT: ровный забой — нижний из портальных габаритов минус глубина
        заложения трубы; локальные впадины рельефа над буром дожмет
        cap-проход ниже. Съезд наружу — подходная траншея (AApproachSegs),
        внутри трубы пандуса больше нет. }
      Ybore := teS; if teE < Ybore then Ybore := teE;
      Ybore := Ybore - TUNNEL_DECK_DEPTH_M;
      for i := 0 to k - 1 do CDeckY[i] := Ybore;
    end;

    { Полотно — НИЖЕ композита земли: потолок трубы (полотно + CLEAR) не
      должен всплывать над рельефом. Режем на полную глубину заложения от
      самого портала — ныряние делает подходная траншея СНАРУЖИ (см. ниже),
      поэтому и у торца полотно уже на глубине. Режет оба режима:
      FIT-профиль в трубе обычно держится у поверхности (GPS/баро под
      землёй не ныряет), без этого реза труба лежала бы на уровне дороги. }
    for i := 0 to k - 1 do
    begin
      if i = 0 then
        terr := teS
      else if i = k - 1 then
        terr := teE
      else
        terr := HMinAcross(C[i].X, C[i].Z, C[i+1].X - C[i-1].X, C[i+1].Z - C[i-1].Z,
          Params.Width * 0.5);
      yR := terr - TUNNEL_DECK_DEPTH_M;
      if CDeckY[i] > yR then CDeckY[i] := yR;
    end;

    Spec.WayId := Way.Id;
    Spec.Num := count;
    Spec.Center := Copy(C,0,k);
    Spec.CenterY := Copy(CDeckY,0,k);
    Spec.Width    := Params.Width;
    Spec.Mat      := Mat;
    Spec.UVScaleY := TRoadBuilder.ClassUVScaleY(Params);
    Spec.UVMinX   := Params.UVMinX;
    Spec.UVMaxX   := Params.UVMaxX;
    Spec.ApprStartWayId := 0;   { подрезки подходов у туннелей нет }
    Spec.ApprEndWayId   := 0;
    Spec.RiverName      := '';
    Spec.WeldJoints     := False;

    if count >= Length(Result) then begin
      SetLength(Result,(count+1)*2);
      SetLength(Measured,Length(Result))
    end;
    Measured[count]:=anyFit;
    Result[count] := Spec;
    if Length(APortalTerr) < (count + 1) * 2 then
      SetLength(APortalTerr, (count + 1) * 2 * 2);
    APortalTerr[count * 2]     := teS;
    APortalTerr[count * 2 + 1] := teE;
    Inc(count);
  end;

  SetLength(Result, count);
  JoinTunnelRoads(Result);
  for i:=0 to count-1 do begin
    if not Measured[i] then FitDrivewayTunnel(Result[i],Dataset.FindWay(Result[i].WayId),Dataset,
      SurfaceRoads,Sampler,Projection);
    AddPortals(Result[i],Measured[i])
  end;
  SetLength(AApproachSegs, nApp);
  SetLength(APortalTerr, count * 2);
  if Assigned(LogProc) then
    LogProc(Format('Osm3dGeomTunnels: %d tunnel way(s) collected (%d with FIT profile), %d approach ramp(s)',
      [count, nFit, nApp]));
end;

{ The fence builder drapes its vertical pairs against the ground. Above
  a portal the slab, not the excavated approach, supports a surface rail.
  The stone and concrete retaining walls stay down in the cutting. }
procedure SupportSurfaceRails(const Specs:TBridgeSpecArray;
  const Terrain,Wings:TSingleArray;const Fences:TFenceMeshes);
type
  TCap=record X,Z,UX,UZ,HalfWidth,Y,MinX,MinZ,MaxX,MaxZ:Single end;
var Caps:array of TCap; N,S,E,I,J,T,F,K:Integer;M:TMesh;
    D,MidX,MidZ,HX,HZ,TY:Single;HasTerrain:Boolean;
  procedure Seat(A,B:Integer);
  var P,Q:TVector3;R,DX,DZ,U:Single;C:Integer;
  begin
    P:=M.Vertices[A].Position;R:=P.Y;
    for C:=0 to N-1 do with Caps[C] do begin
      if (P.X<MinX) or (P.X>MaxX) or (P.Z<MinZ) or (P.Z>MaxZ) or (R>=Y) then Continue;
      DX:=P.X-X;DZ:=P.Z-Z;U:=DX*UX+DZ*UZ;
      if (U>=-PORTAL_COPING_M) and (U<=PORTAL_SLAB_M) and
         (Abs(DX*UZ-DZ*UX)<=HalfWidth) then R:=Y
    end;
    if R<=P.Y then Exit;
    Q:=M.Vertices[B].Position;
    if (Q.X<>P.X) or (Q.Z<>P.Z) or (Q.Y<P.Y) then Exit;
    Q.Y+=R-P.Y;P.Y:=R;
    M.SetVertexPosition(A,P);M.SetVertexPosition(B,Q)
  end;
begin
  N:=0;SetLength(Caps,2*Length(Specs));
  for S:=0 to High(Specs) do for E:=0 to 1 do begin
    if Specs[S].TunnelJoint[E] or (Length(Specs[S].Center)<2) then Continue;
    I:=E*High(Specs[S].Center);J:=I+1-2*E;
    if I>High(Specs[S].CenterY) then Continue;
    T:=Specs[S].Num*2+E;HasTerrain:=(T>=0) and (T<Length(Terrain));
    if HasTerrain then TY:=Terrain[T] else TY:=0;
    with Caps[N] do begin
      X:=Specs[S].Center[I].X;Z:=Specs[S].Center[I].Z;
      UX:=Specs[S].Center[J].X-X;UZ:=Specs[S].Center[J].Z-Z;
      D:=Hypot(UX,UZ);if D<0.001 then Continue;
      UX/=D;UZ/=D;HalfWidth:=0.5*Specs[S].Width+Wings[S*2+E];
      Y:=PortalTop(Specs[S].CenterY[I]+Clearance(Specs[S]),TY,HasTerrain,Specs[S].TunnelHeadroom>0);
      D:=(PORTAL_SLAB_M-PORTAL_COPING_M)*0.5;
      MidX:=X+UX*D;MidZ:=Z+UZ*D;
      HX:=Abs(UX)*(D+PORTAL_COPING_M)+Abs(UZ)*HalfWidth;
      HZ:=Abs(UZ)*(D+PORTAL_COPING_M)+Abs(UX)*HalfWidth;
      MinX:=MidX-HX;MinZ:=MidZ-HZ;MaxX:=MidX+HX;MaxZ:=MidZ+HZ
    end;
    Inc(N)
  end;
  if N=0 then Exit;
  for F:=0 to High(Fences.Fences) do begin
    if F in [Ord(fmConcrete),Ord(fmStone)] then Continue;
    M:=Fences.Fences[F];if M=nil then Continue;
    { Only the original fence ribbons and gates use this packing.
      Bridge supports, parapets and street furniture have other layouts. }
    for K:=0 to High(Fences.TileAnchors) do with Fences.TileAnchors[K] do begin
      if (Material<>F) or (VertStart<0) or (VertEnd>M.VertexCount) then Continue;
      I:=VertStart;
      while I+3<VertEnd do begin
        Seat(I,I+3);Seat(I+1,I+2);Inc(I,4)
      end
    end
  end
end;

class procedure TTunnelBuilder.Emit(const Specs: TBridgeSpecArray;
  Composite: TGroundCompositeMesh; var Buildings: TBuildingMeshes;
  const APortalTerr: TSingleArray;
  LogProc: TLogProc;const Fences:TFenceMeshes;var Surface:TGroundSurfaceQuery;
  const Roads:TRoadCenterlineSegArray;const Grades:TJunctionGrades;
  Sampler:TTerrainSampler;Projection:TLocalProjection);
var
  s, decks, tubes, preWallVerts, preWallTris: Integer;
  Medians:TMedianEdges;
  Galleries:TGalleryLinks;
  Cuts:TBridgeSpecArray;
  preComposVerts, preComposTris: Integer;
  hasTerr: Boolean;
  tS, tE: Single;
  WingLim: TSingleArray;   { [2s]/[2s+1]: ширина крыла оголовка с учётом соседей }
  s2, e, idx, i2: Integer;
  Px, Pz, qx, qz, dx, dz, bl2, bt, bd, d, best: Single;
begin
  if (Composite = nil) or (Length(Specs) = 0) then Exit;
  decks := 0;
  tubes := 0;
  i2:=OpenGaragePortals(Specs,Buildings,Fences);
  if Assigned(LogProc) and (i2>0) then LogProc(Format('  garage entrances in walls: %d',[i2]));
  preComposVerts := Composite.VertexCount;
  preComposTris  := Composite.TriangleCount;
  if Buildings.Walls[TUNNEL_WALL_PALETTE] <> nil then
  begin
    preWallVerts := Buildings.Walls[TUNNEL_WALL_PALETTE].VertexCount;
    preWallTris  := Buildings.Walls[TUNNEL_WALL_PALETTE].TriangleCount;
  end
  else
  begin
    preWallVerts := 0;
    preWallTris  := 0;
  end;

  { Лимиты крыльев оголовков: крыло не должно перекрывать проём СОСЕДНЕГО
    бура (двухпутные туннели идут рядом). Лимит = зазор до ближайшей чужой
    осевой минус её и своя полуширина, минус 0.3 м; не уже фланца. }
  SetLength(WingLim, Length(Specs) * 2);
  SetLength(Medians,Length(Specs)*4);
  for s := 0 to High(Specs) do
    for e := 0 to 1 do
    begin
      if e = 0 then idx := 0 else idx := High(Specs[s].Center);
      Px := Single(Specs[s].Center[idx].X);
      Pz := Single(Specs[s].Center[idx].Z);
      if Specs[s].TunnelHeadroom>0 then best:=TUNNEL_PORTAL_FLANGE_M
      else best := TUNNEL_PORTAL_WING_M;
      for s2 := 0 to High(Specs) do
        if s2 <> s then
          for i2 := 0 to High(Specs[s2].Center) - 1 do
          begin
            dx := Single(Specs[s2].Center[i2+1].X - Specs[s2].Center[i2].X);
            dz := Single(Specs[s2].Center[i2+1].Z - Specs[s2].Center[i2].Z);
            bl2 := dx*dx + dz*dz;
            if bl2 < 1e-9 then bt := 0
            else bt := ((Px - Single(Specs[s2].Center[i2].X))*dx
                      + (Pz - Single(Specs[s2].Center[i2].Z))*dz) / bl2;
            if bt < 0 then bt := 0 else if bt > 1 then bt := 1;
            qx := Single(Specs[s2].Center[i2].X) + bt*dx;
            qz := Single(Specs[s2].Center[i2].Z) + bt*dz;
            bd := Sqrt((Px-qx)*(Px-qx) + (Pz-qz)*(Pz-qz));
            d := bd - Specs[s2].Width*0.5 - Specs[s].Width*0.5 - 0.3;
            if d < best then best := d;
          end;
      if best < TUNNEL_PORTAL_FLANGE_M then best := TUNNEL_PORTAL_FLANGE_M;
      WingLim[s*2+e] := best;
    end;

  SupportSurfaceRails(Specs,APortalTerr,WingLim,Fences);
  { Preserve roads on top. Cut the exact inner volume BEFORE emitting
    the road slabs, headwalls and lining for the tunnel itself. }
  PlanTunnelGalleries(Specs,Galleries,Cuts);
  i2:=ClearTunnelRoads(Cuts,Composite,TUNNEL_CLEAR_HEIGHT_M);
  if Assigned(LogProc) then
    LogProc(Format('Osm3dGeomTunnels: %d intersecting ground triangles trimmed',[i2]));

  for s := 0 to High(Specs) do
  begin
    TBridgeBuilder.EmitDeck(Specs[s], Composite);   { нижнее полотно }
    Inc(decks);
  end;
  { Index the finished pavement once, after clipping all mouths and
    writing all decks. Other generation passes reuse this same index. }
  Composite.TrimArrays;
  if (Surface=nil) and (Length(Roads)>0) then
    Surface:=TGroundSurfaceQuery.Create(Composite);
  for s:=0 to High(Specs) do
  begin
    hasTerr := (APortalTerr <> nil)
      and (Specs[s].Num >= 0) and (Specs[s].Num * 2 + 1 < Length(APortalTerr));
    if hasTerr then
    begin
      tS := APortalTerr[Specs[s].Num * 2];
      tE := APortalTerr[Specs[s].Num * 2 + 1];
    end
    else
    begin
      tS := 0; tE := 0;
    end;
    EmitTube(Specs[s], Buildings, tS, tE, hasTerr,
      WingLim[s*2], WingLim[s*2+1],Specs,s,Galleries[s],Roads,Grades,Sampler,Projection,Medians,Surface);   { бетонная обделка }
    Inc(tubes);
  end;

  if Assigned(LogProc) then
  begin
    if Buildings.Walls[TUNNEL_WALL_PALETTE] <> nil then
      LogProc(Format('Osm3dGeomTunnels: %d deck(s) +%d верш / +%d тре в композит; ' +
        '%d tube(s) +%d верш / +%d тре в Walls[бетон] (всего %d верш / %d тре)',
        [decks, Composite.VertexCount - preComposVerts,
         Composite.TriangleCount - preComposTris, tubes,
         Buildings.Walls[TUNNEL_WALL_PALETTE].VertexCount - preWallVerts,
         Buildings.Walls[TUNNEL_WALL_PALETTE].TriangleCount - preWallTris,
         Buildings.Walls[TUNNEL_WALL_PALETTE].VertexCount,
         Buildings.Walls[TUNNEL_WALL_PALETTE].TriangleCount]))
    else
      LogProc(Format('Osm3dGeomTunnels: %d deck(s) +%d верш / +%d тре в композит; обделка не вышла',
        [decks, Composite.VertexCount - preComposVerts,
         Composite.TriangleCount - preComposTris]));
  end;
end;

end.

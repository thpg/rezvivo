unit Osm3dGeomRoads;

{ overflow/range-проверки выключены намеренно: хеши/упаковка битов рассчитывают на заворот }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$codepage UTF8}
{ Suppress FPC false-positives on dynamic arrays / managed types that
FPC reports as 'not initialized' — these are zeroed by the runtime. }
{$WARN 5091 OFF}
{$modeswitch advancedrecords}

interface

uses
  Classes,
  SysUtils,
  Math,
  CastleVectors,
  Osm3dOsmData, Osm3dRoadSurface, Osm3dVehicleData, Osm3dRoadTraffic,
  Osm3dOsmTagUtils, Osm3dRoadWidth,
  Osm3dGeoMath,
  Osm3dHeightmap,
  Osm3dGeomTerrain, Osm3dSidewalkClearance, Osm3dRailGrades,
  Osm3dGeomRoadJoints,
  Osm3dGeomMesh,
  Generics.Collections,
  X3DNodes,
  Osm3dGeomUtils
  {$IFDEF IAM_LIVE}, Osm3dIamLive{$ENDIF}
,
  Osm3dCarveGround;

const

  { Косинус порога разворота «туда-обратно» внутри полилинии (~170°):
    круче — полилиния режется на две ленты (см. AppendWayRibbon). }
  ROAD_SPLIT_REVERSAL_COS = -0.985;
  { Квадрат порога сегмента-«перелёта» (32 км): битый узел OSM с
    координатами за десятки/сотни км от трассы — полилиния режется на
    месте прыжка, каждая связная часть рисуется своей лентой. Иначе лента
    превращается в гигантский треугольник через всю карту, а её int-кольцо
    тащит в карв точки в сотнях км (краш/ханги нодера, 21.07.26 Москва). }
  ROAD_RUNAWAY_SEG_M2 = 32768.0 * 32768.0;
  { Vertical priority step between road classes — 5 mm per level.
    Lower-priority road types get lower lift and are overdrawn by
    higher-priority types when their ribbons overlap at intersections.
    Mirrors streets-gl ZIndexMap ordering (DirtRoadway=13 … AsphaltRoadway=20). }
  ROAD_LIFT_STEP = 0.005;

  { UV scale along the road (metres per V tile), per material/kind (streets-gl uvScaleY). }
  ROAD_UV_SCALE_Y_ASPHALT    = 12.0;
  ROAD_UV_SCALE_Y_CONCRETE   = 12.0;
  ROAD_UV_SCALE_Y_COBBLE     = 6.0;
  ROAD_UV_SCALE_Y_WOOD       = 4.0;
  ROAD_UV_SCALE_Y_FOOTWAY    = 10.0;
  ROAD_UV_SCALE_Y_CYCLEWAY   = 8.0;
  ROAD_UV_SCALE_Y_RAILWAY    = 5.6;  { ten ties, 56 cm pitch }
  { The mapped gauge measures between the inner faces. The centre
    separation includes one head. These UVs also include the flangeway. }
  RAIL_HEAD_M = 0.065;
  RAIL_U_MIN = 118.0/512.0;
  RAIL_U_MAX = 145.0/512.0;
  RAIL_U_PITCH = 1.0-RAIL_U_MIN-RAIL_U_MAX;
  ROAD_UV_SCALE_Y_DIRT       = 6.0;
  ROAD_UV_SCALE_Y_SAND       = 6.0;


type
  { Road surface material (streets-gl pathMaterial). Drives atlas-slot selection at composite-append. }
  TPathMaterial = (
    pmNone,
    pmAsphalt,
    pmConcrete,
    pmCobblestone,
    pmWood,
    pmDirt,
    pmSand
  );

  { Coarse road class — kept ONLY for ZIndex priority and per-class
    output mesh bucketing. Width and material come from TRoadParams. }
  TRoadKind = (
    rkNone,
    rkMajor,        { motorway/trunk/primary + link variants }
    rkSecondary,    { secondary/tertiary + link variants }
    rkMinor,        { residential/unclassified/living_street/road }
    rkService,      { service/busway/raceway }
    rkFootway,      { footway/pedestrian/steps/corridor; path+paved }
    rkCycleway,     { cycleway }
    rkRailway,      { railway=rail/light_rail/tram/subway/... }
    { Unpaved paths — separate kind so ZIndex/lift puts them under
      asphalt at intersections. Material is forced to dirt/sand. }
    rkDirtPath,
    rkSandPath
  );

  { Per-way road params from ParseRoadParams. Kind = coarse class (ZIndex + bucket); Material =
    surface; IsMarked = lane markings visible; Width = final metres (width=* / lanes / default /
    class defaults); LanesForward/Backward = lane counts; UVMinX/UVMaxX = horizontal slice of the
    multi-lane atlas cell this road samples (getRoadUV) so markings don't stretch with width — set
    to 0..1 for non-roadway kinds. }
  TRoadParams = record
    Kind:          TRoadKind;
    Material:      TPathMaterial;
    SurfaceKind:   Integer; { ROAD_SURFACE_*; persistent material detail within a mesh bucket }
    IsMarked:      Boolean;
    EdgeOnly:      Boolean;
    Width:         Single;
    Layout:        TRoadLaneLayout;
    LanesForward:  Integer;
    LanesBackward: Integer;
    UVMinX:        Single;
    UVMaxX:        Single;
  end;

  { Kept only until the terrain has been draped. Steps and ground must
    share the same sides, including the turns between two risers. }
  TStairRibbon = record
    Way:TOSMWay;
    Edges:TRibbonEdgePointArray;
  end;
  TStairRibbons = array of TStairRibbon;

  TRoadMeshes = record
    StairRibbons:TStairRibbons;
    RailRibbons:TRailRibbons;
    Major:     TMesh;
    Secondary: TMesh;
    Minor:     TMesh;
    Service:   TMesh;
    Footway:   TMesh;
    Cycleway:  TMesh;
    Railway:   TMesh;
    DirtPath:  TMesh;
    SandPath:  TMesh;
    { int-first вход карва: контур ленты кольцом от источника (джойнты уже
      в Edges), UV-квады (Y=0) — источник аналитической UV для bary-lookup.
      Сам меш ленты на int-пути не строится; перекрёстки покрывает winding
      перекрывающихся колец одного материала. }
    IntRings:  array[TRoadKind] of TLatRingBag;
    UVMesh:    array[TRoadKind] of TMesh;
    JunctionRings: array[TRoadKind] of TLatRingBag;
    JunctionUV: array[TRoadKind] of TMesh;
    WalkLandingFirst: array[TRoadKind] of Integer; { one-based triangle index, 0 if absent }
    ThroughRings:array[TRoadKind] of TLatRingBag;
    ThroughUV:array[TRoadKind] of TMesh;
    { No shoulder mesh: the sandy strip beside roads is produced in the ground composite shader
      from a road-distance field, not as separate geometry. }
  end;

  { Road centerline segment: one node-to-node piece in local XZ + width + way id. BuildAll emits
    these alongside the ribbons; the assembler tiles them into a lightweight layer the route snapper
    reads back. Railways and junk-width ways are skipped (a route never snaps to them). Bridge ways
    ARE emitted (IsBridge=True) so the snapper's road field has no hole over a span — but they exist
    ONLY for that layer: leveling and the proximity map skip them (ground under a deck stays
    untouched), and the ribbon/carve path never sees them at all. }
  { Отсортированные id узлов-развязок (степень прохождения дорожных way
    по узлу >= 3: пересечения и Т-контакты; продолжения end-to-end и изломы
    одиночной дороги — НЕ развязки). Скругление в этих узлах подавляется. }
  TRoadJunctionIdArray = array of Int64;
  TRibbonEnd = record
    { A footpath can meet the end plane of a street. Two contiguous
      roundabout arcs instead share the same transverse end section. }
    ThroughArc:Boolean;
    Gain:ShortInt;             { +1 at U=0 / -1 at U=1, on the narrower arc }
    Anchor:TVector2;
    NodeId:Int64;
    Normal:TVector2;
    HalfWidth:Single;
  end;
  TRibbonEnds=array[0..1] of TRibbonEnd;
  PRibbonEnds=^TRibbonEnds;
  PPathEdges=^TRibbonEdgePointArray;

  TRoadCenterlineSeg = record
    X0, Z0: Single;
    X1, Z1: Single;
    Width:  Single;
    WayId:  Int64;
    RibbonId: Int64; { geometry owner for merged ribbons, never serialized as a traffic way }
    { Мостовой сегмент (OsmWayIsBridge/tunnel): существует ТОЛЬКО ради
      снап-слоя маршрута. LevelRoadsInComposite / BuildRoadProximityMap
      такие сегменты пропускают. Флаг копируется в TTileRoadSeg + сайдкар
      O3RS v2 (BRIDGE_SNAP), чтобы снаппер предпочитал настил дороге под
      пролётом. }
    IsBridge: Boolean;
    { Generation-only. A single straight, paved surface path with no
      explicit longitudinal profile. Never stored in the tile or sidecar. }
    CanGradeLink: Boolean;
    Surface: TRoadSurfaceProfile;
    Traffic: TTrafficRoadInfo;
  end;
  TRoadCenterlineSegArray = array of TRoadCenterlineSeg;
  TSurfacePassages = array of Int64;

  { Подходной съезд туннеля (Osm3dGeomTunnels): синтетический сегмент с
    ЯВНЫМИ высотами концов — LevelRoadsInComposite тянет по нему выемку
    (траншею) от рельефа до глубины забоя, чтобы полотно ныряло под
    композит ДО портала, а не за ним. В fit-fade/тайловый снап не идёт —
    только в выравнивание композита отдельным параметром. }
  TTunnelApproachSeg = record
    Seg:    TRoadCenterlineSeg;
    H0, H1: Single;   { высоты оси на концах (H0 у X0/Z0, H1 у X1/Z1) }
  end;
  TTunnelApproachSegArray = array of TTunnelApproachSeg;

  TRoadBuilder = class
  public
    { Streets-gl-style classification — returns complete params for a
      single OSM way's tags. Width and material reflect the actual OSM
      data, not just the highway class. }
    class function ParseRoadParams(const Tags: TOSMTags): TRoadParams;
    class procedure AddJunctionStrip(var Roads:TRoadMeshes;Kind:TRoadKind;
      const Edges:TRibbonEdgePointArray;Owner:Int64;Scale,U0,U1:Single);static;

    { Delegate to ParseRoadParams; referenced by name from other modules (road-mask, road-graph,
      shadow builder, ...). ClassWidth returns the final width incl. all lanes/width parsing. }
    class function ClassifyHighway(const Tags: TOSMTags): TRoadKind;
    class function ClassWidth(const Tags: TOSMTags): Single;
    class function ClassLift(Kind: TRoadKind): Single;
    class function ClassUVScaleY(const Params: TRoadParams): Single;

    class procedure AppendWayRibbon(Way: TOSMWay; Dataset: TOSMDataset;
      HM: THeightmap; Projection: TLocalProjection;
      Width, Lift, UVScaleY: Single;
      UVMinX, UVMaxX: Single;
      Target: TMesh;
      Sampler: TTerrainSampler = nil;
      Progress: PClipperProgress = nil;
      ABag: PLatRingBag = nil;
      AUVMesh: TMesh = nil;
      const AJunctionIds: TRoadJunctionIdArray = nil;
      ARawForCarve: Boolean = False;
      const AChainRefs: TRoadJunctionIdArray = nil;
      Clearance:TSidewalkClearance = nil; RibbonEnds:PRibbonEnds=nil;
      SharedEdges:PPathEdges=nil; FitTextureEdges:Boolean=False);

    class function BuildAll(Dataset: TOSMDataset; HM: THeightmap;
      Projection: TLocalProjection;
      out ASegs: TRoadCenterlineSegArray;
      Sampler: TTerrainSampler = nil;
      LogProc: TLogProc = nil;
      ACarveRaw: Boolean = False;
      AIntRings: Boolean = False;
      const Passages:TSurfacePassages=nil): TRoadMeshes;
  end;


function OsmWayHasSteps(Tags:TOSMTags):Boolean;

{ True when a way carries a bridge=* tag with a truthy value (anything other
  than empty / no / false / 0). Single source of truth shared by:
    • TRoadBuilder.BuildAll — a bridge ribbon is NOT emitted into the road
      meshes, so it is never carved into the ground composite and never
      leveled; the deck is built separately (Osm3dGeomBridges) and the
      polygons UNDER the bridge stay un-cut by the road.
    • Osm3dRoadDistField — no sandy halo is rasterised under a bridge.
    • Osm3dGeomBridges — selects the ways it turns into decks + parapets. }
function IsSurfacePassage(Id:Int64;const Passages:TSurfacePassages):Boolean;
function OsmWayIsBridge(Tags: TOSMTags): Boolean;

{ True when a way carries a tunnel=* tag with a truthy value (anything other
  than empty / no / false / 0). Mirrors OsmWayIsBridge:
    • TRoadBuilder.BuildAll — a tunnel ribbon is NOT emitted into the road
      meshes (like a bridge one): never carved into the ground composite and
      never leveled — the hillside above the bore stays un-cut; the tube
      (lower deck + concrete shell) is built separately (Osm3dGeomTunnels).
    • Osm3dRoadDistField — no sandy halo is rasterised over a tunnel.
    • Osm3dGeomTunnels — selects the ways it turns into tubes. }
function OsmWayIsTunnel(Tags: TOSMTags): Boolean;

type
  TRoadDescriptor = record
    Name:        string;
    TexturePath: string;       { '' = no texture → fallback to flat colour }
    NormalPath:  string;       { '' = no normal map }
  end;

  TRoadTextures = class
  public
    class function GetDescriptor(Kind: TRoadKind): TRoadDescriptor;

    { Create a diffuse texture for a road kind. Returns nil if
      the path is empty or the PNG is not found on disk. The caller
      is responsible for freeing it or attaching it to a Shape. }
    class function CreateForKind(Kind: TRoadKind): TImageTextureNode;
    class function CreateNormalForKind(Kind: TRoadKind): TImageTextureNode;
  end;

const
  ROAD_TEX_DIR = SURFACES_TEX_DIR;   { = SURFACES_TEX_DIR (single source of truth) }

  ROAD_DESCRIPTORS: array[TRoadKind] of TRoadDescriptor = (
    { rkNone     } (Name:'none';
                    TexturePath:'';
                    NormalPath:''),

                    { rkMajor    } (Name:'major';
                                    TexturePath:'';
                                    NormalPath: ''),

                    { rkSecondary} (Name:'secondary';
                                    TexturePath:'';
                                    NormalPath: ''),

    { rkMinor    } (Name:'minor';
                    TexturePath:'';
                    NormalPath: ''),

    { rkService  } (Name:'service';
                    TexturePath:'';
                    NormalPath: ''),

    { rkFootway  } (Name:'footway';
                    TexturePath:ROAD_TEX_DIR+'pavement_diffuse.png';
                    NormalPath: ROAD_TEX_DIR+'pavement_normal.png'),

    { rkCycleway } (Name:'cycleway';
                    TexturePath:'';
                    NormalPath: ''),

    { rkRailway  } (Name:'railway';
                    TexturePath:'';
                    NormalPath:''),

    { rkDirtPath — unpaved track / path / footway. Uses dirt_road
      diffuse with alpha edges so the ribbon fades into surrounding
      terrain (streets-gl DirtRoad). }
    { rkDirtPath } (Name:'dirt_path';
                    TexturePath:ROAD_TEX_DIR+'dirt_road_diffuse.png';
                    NormalPath: ROAD_TEX_DIR+'dirt_road_normal.png'),

    { rkSandPath — desert-style sand path; falls back to the dirt
      atlas slot when no dedicated sand_road PNG is present. }
    { rkSandPath } (Name:'sand_path';
                    TexturePath:ROAD_TEX_DIR+'sand_road_diffuse.png';
                    NormalPath: ROAD_TEX_DIR+'sand_road_normal.png')
  );

function GroundSidewalk(Tags:TOSMTags):Boolean;

implementation

uses Osm3dPedestrianLevels, Osm3dRoadJunctions, Osm3dRoadMarkings, Osm3dWorkerPool, Osm3dMeasuredRoadHeight;

{ Streets-gl materialTable from getPathParamsFromTags.ts:3-21. }
function ParseSurfaceMaterial(const Surface: string): TPathMaterial;
var S: string;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(305);{$ENDIF}
  S := LowerCase(Surface);
  if (S = 'asphalt') or (S = 'paved') then Exit(pmAsphalt);
  if (S = 'concrete') or (S = 'concrete:plates') or
     (S = 'concrete:lanes') then Exit(pmConcrete);
  if (S = 'paving_stones') or (S = 'sett') or
     (S = 'cobblestone')   or (S = 'pebblestone') then Exit(pmCobblestone);
  if S = 'wood' then Exit(pmWood);
  if S = 'sand' then Exit(pmSand);
  if (S = 'unpaved')   or (S = 'ground')      or (S = 'dirt') or
     (S = 'gravel')    or (S = 'fine_gravel') or
     (S = 'compacted') or (S = 'grass')       or
     (S = 'earth') then Exit(pmDirt);
  Result := pmNone;
end;

{ Streets-gl highwayTable entry as a function with case. }
procedure HighwayDefaults(const Highway: string;
  out HighwayKnown: Boolean;
  out Kind: TRoadKind;
  out DefaultMarked: Boolean;
  out DefaultMaterial: TPathMaterial);
var V: string;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(306);{$ENDIF}
  HighwayKnown    := True;
  Kind            := rkNone;
  DefaultMarked   := True;
  DefaultMaterial := pmAsphalt;

  V := LowerCase(Highway);

  if (V = 'motorway') or (V = 'trunk') or (V = 'primary') then begin
    Kind := rkMajor; Exit;
  end;
  if (V = 'motorway_link') or (V = 'trunk_link') or (V = 'primary_link') then begin
    Kind := rkMajor; Exit;
  end;
  if (V = 'secondary') or (V = 'tertiary') then begin
    Kind := rkSecondary; Exit;
  end;
  if (V = 'secondary_link') or (V = 'tertiary_link') then begin
    Kind := rkSecondary; Exit;
  end;
  if (V = 'residential') or (V = 'unclassified') or (V = 'road') then begin
    Kind := rkMinor; Exit;
  end;
  if V = 'living_street' then begin
    Kind := rkMinor; DefaultMarked := False; Exit;
  end;
  if V = 'service' then begin
    Kind := rkService; DefaultMarked := False; Exit;
  end;
  if V = 'busway' then begin
    Kind := rkService; Exit;
  end;
  if V = 'raceway' then begin
    Kind := rkService; DefaultMarked := False; Exit;
  end;
  if V = 'track' then begin
    Kind := rkDirtPath; DefaultMarked := False; DefaultMaterial := pmDirt; Exit;
  end;
  if V = 'cycleway' then begin
    Kind := rkCycleway; DefaultMaterial := pmDirt; Exit;
  end;
  if (V = 'footway') or (V = 'steps') or (V = 'corridor') then begin
    Kind := rkFootway; DefaultMaterial := pmDirt; Exit;
  end;
  if V = 'pedestrian' then begin
    Kind := rkFootway; DefaultMaterial := pmDirt; Exit;
  end;
  if (V = 'path') or (V = 'bridleway') then begin
    Kind := rkFootway; DefaultMaterial := pmDirt; Exit;
  end;

  HighwayKnown := False;
end;

{ getRoadUV: the roadway atlas cell is a multi-lane sheet (double-yellow centre at u=0.5); we
  sample only the slice matching this road's lane count, so lane markings keep constant pixel
  width and the centre line lands on the centreline. LANE_MARK_WIDTH insets to avoid bilinear
  bleed at the edges. }
procedure GetRoadUV(LanesForward, LanesBackward: Integer;
  out UVMinX, UVMaxX: Single);
const
  TEX_LANES        = 4;   { lanes across the full texture (2 fwd + 2 bwd), per the authored sheet }
  LANE_WIDTH       = 1.0 / TEX_LANES;
  LANE_MARK_WIDTH  = LANE_WIDTH * 0.05;
var
  Fwd, Bwd: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(310);{$ENDIF}
  Fwd := LanesForward;
  Bwd := LanesBackward;
  { Clamp to lanes-per-SIDE (= TEX_LANES div 2) so the UV slice can never run
    off the cell edge into a neighbour material, even for many-laned ways. }
  if Fwd > TEX_LANES div 2 then Fwd := TEX_LANES div 2;
  if Bwd > TEX_LANES div 2 then Bwd := TEX_LANES div 2;
  if Fwd < 0 then Fwd := 0;
  if Bwd < 0 then Bwd := 0;

  { Forward lanes left of u=0.5, backward right (U increases across the road right kerb -> left,
    matching the InTri UV emission in EmitRibbonSegmentToTerrain). }
  UVMinX := -Fwd * LANE_WIDTH + 0.5 + LANE_MARK_WIDTH;
  UVMaxX :=  Bwd * LANE_WIDTH + 0.5 - LANE_MARK_WIDTH;
end;

function AtStreetLevel(Tags:TOSMTags):Boolean;
begin
  Result:=(not Tags.HasKey('layer')or Tags.HasKeyValue('layer','0'))and
    (not Tags.HasKey('level')or Tags.HasKeyValue('level','0'))and
    not Tags.HasKeyValue('indoor','yes')and not Tags.HasKeyValue('covered','yes')and
    not OsmWayIsBridge(Tags)and not OsmWayIsTunnel(Tags);
end;

function GroundSidewalk(Tags:TOSMTags):Boolean;
begin
  Result:=Tags.HasKeyValue('highway','footway')and Tags.HasKeyValue('footway','sidewalk')and
    not Tags.HasKeyValue('area','yes')and not Tags.HasKey('rezvivo:road_markings')and
    not Tags.HasKey('sport')and AtStreetLevel(Tags);
end;

class function TRoadBuilder.ParseRoadParams(
  const Tags: TOSMTags): TRoadParams;
var
  RailwayTag, HighwayTag, SurfaceTag: string;
  HighwayKnown: Boolean;
  DefMarked:   Boolean;
  DefMaterial: TPathMaterial;
  SurfaceMat:  TPathMaterial;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1106);{$ENDIF}
  Result := Default(TRoadParams);
  Result.Kind          := rkNone;
  Result.Material      := pmNone;
  Result.IsMarked      := False;
  Result.Width         := 0;
  Result.LanesForward  := 0;
  Result.LanesBackward := 0;
  { UV range default = full atlas cell — used for non-asphalt-roadway
    classes (footway / cycleway / dirt / sand / railway) where the
    texture is a generic tile, not a multi-lane sheet. Overwritten
    below for asphalt/concrete/cobblestone/wood roadways via GetRoadUV. }
  Result.UVMinX        := 0.0;
  Result.UVMaxX        := 1.0;

  { Railway short-circuit — never carries highway-style lane counts. }
  RailwayTag := Tags.GetLower('railway');
  if (RailwayTag = 'rail')     or (RailwayTag = 'light_rail') or
     (RailwayTag = 'tram')     or (RailwayTag = 'subway')     or
     (RailwayTag = 'narrow_gauge') or (RailwayTag = 'monorail') then
  begin
    Result.Kind          := rkRailway;
    Result.Material      := pmNone;
    Result.IsMarked      := False;
    { The rail centres are 249 texels apart on the 512 px ballast.
      Reserve the head width outside the mapped inner gauge. }
    Result.Width:=(EnsureRange(StrToIntDef(Tags.Get('gauge'),1435),600,2000)*0.001+
      RAIL_HEAD_M)/RAIL_U_PITCH;
    Result.LanesForward  := 1;
    Result.LanesBackward := 0;
    Exit;
  end;

  HighwayTag := Tags.GetLower('highway');
  if HighwayTag = '' then Exit;

  HighwayDefaults(HighwayTag, HighwayKnown, Result.Kind,
                  DefMarked, DefMaterial);
  if not HighwayKnown then
  begin
    Result.Kind := rkNone;
    Exit;
  end;

  { Surface tag override — streets-gl getPathParamsFromTags.ts:153.
    materialTable[tags.surface] ?? highwayParams.defaultMaterial — surface
    wins if recognised. }
  SurfaceTag := Tags.GetLower('surface');
  SurfaceMat := ParseSurfaceMaterial(SurfaceTag);
  if (SurfaceTag='')and (Result.Kind=rkFootway)and GroundSidewalk(Tags)then
    SurfaceMat:=pmConcrete;
  if SurfaceMat <> pmNone then
    Result.Material := SurfaceMat
  else
    Result.Material := DefMaterial;

  { Keep the existing buckets/UVs and photo-authored widths. The serialized
    profile distinguishes natural soil from loose and compacted aggregate. }
  case Result.Material of
    pmAsphalt: Result.SurfaceKind:=ROAD_SURFACE_ASPHALT;
    pmConcrete: Result.SurfaceKind:=ROAD_SURFACE_CONCRETE;
    pmSand: Result.SurfaceKind:=ROAD_SURFACE_SAND;
    pmDirt: begin
      Result.SurfaceKind:=ROAD_SURFACE_DIRT;
      if SurfaceTag='gravel' then Result.SurfaceKind:=ROAD_SURFACE_GRAVEL
      else if SurfaceTag='fine_gravel' then Result.SurfaceKind:=ROAD_SURFACE_FINE_GRAVEL
      else if SurfaceTag='compacted' then Result.SurfaceKind:=ROAD_SURFACE_COMPACTED
      else if ((SurfaceTag='') or (SurfaceTag='unpaved')) and (HighwayTag='track') and
        (Tags.GetLower('tracktype')='grade2') then Result.SurfaceKind:=ROAD_SURFACE_COMPACTED
      else if (SurfaceTag='') and ((HighwayTag='footway') or
        (HighwayTag='pedestrian') or (HighwayTag='corridor') or
        (HighwayTag='steps') or (HighwayTag='cycleway')) then
        Result.SurfaceKind:=ROAD_SURFACE_OTHER;
    end;
    else Result.SurfaceKind:=ROAD_SURFACE_OTHER;
  end;

  if (Result.Kind=rkFootway) and (Result.Material=pmWood) then
    Result.SurfaceKind:=ROAD_SURFACE_WOOD;
  if ((Result.Kind in [rkFootway,rkCycleway]) and (SurfaceTag='paving_stones')) or
     ((Result.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) and
     (Result.Material=pmCobblestone) and (SurfaceTag<>'pebblestone')) then
    Result.SurfaceKind:=ROAD_SURFACE_PAVERS;

  { Highway=path with surface=asphalt/concrete: keep rkFootway but
    promote material to pavement so it renders smooth.
    Highway=path/footway/cycleway with surface=sand: re-route to
    rkSandPath so ZIndex stacks correctly. }
  if (Result.Kind = rkFootway) and (Result.Material = pmSand) then
    Result.Kind := rkSandPath;

  { Track and similar unpaved highways: align bucket with material. }
  if Result.Kind = rkDirtPath then
  begin
    if Result.Material = pmSand then Result.Kind := rkSandPath
    else if Result.Material in [pmNone, pmDirt] then
      Result.Material := pmDirt
    else
      { Surface promotion: highway=track surface=asphalt → keep dirt
        bucket for ZIndex but show material as asphalt? streets-gl
        does this — defaultMaterial is dirt but surface override wins.
        For consistency with streets-gl ZIndexMap, we promote bucket
        to Service so asphalt-on-track sits at AsphaltRoadway height. }
      Result.Kind := rkService;
  end
  else if (Result.Kind in [rkMajor, rkSecondary, rkMinor, rkService])
       and (Result.Material in [pmDirt, pmSand]) then
  begin
    if Result.Material = pmSand then Result.Kind := rkSandPath
    else Result.Kind := rkDirtPath;
  end;

  Result.Width := ResolveRoadWidth(Tags, Result.LanesForward,
    Result.LanesBackward, Result.Layout);
  Result.IsMarked := DefMarked and (Result.Material = pmAsphalt) and
    (Result.Kind in [rkMajor, rkSecondary, rkMinor, rkService]);
  if Tags.GetLower('rezvivo:road_markings')='none' then Result.IsMarked:=False
  else if (Result.Material in [pmAsphalt,pmConcrete]) and
    (Tags.GetLower('rezvivo:road_markings')='edge') then begin
    Result.IsMarked:=True; Result.EdgeOnly:=True;
  end else if (Result.Material in [pmAsphalt,pmConcrete]) and
    (Tags.GetLower('rezvivo:road_markings')='lanes') then Result.IsMarked:=True;

  { Streets-gl getRoadUV — pick the horizontal slice of the road atlas
    cell that corresponds to this road's lane count. Only applies to
    asphalt-style ROADWAYS (major / secondary / minor / service) whose
    atlas cell is authored as a 16-lane sheet. For dirt / sand / wood /
    footway / cycleway / railway the cell is a generic tile, so we
    leave the default UVMinX..UVMaxX = 0..1 set at the top. }
  if (Result.Kind in [rkMajor, rkSecondary, rkMinor, rkService])
     and (Result.Material in [pmAsphalt, pmConcrete, pmCobblestone]) then
    GetRoadUV(Result.LanesForward, Result.LanesBackward,
              Result.UVMinX, Result.UVMaxX);
end;

class function TRoadBuilder.ClassifyHighway(
  const Tags: TOSMTags): TRoadKind;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1107);{$ENDIF}
  Result := ParseRoadParams(Tags).Kind;
end;

class function TRoadBuilder.ClassWidth(const Tags: TOSMTags): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1108);{$ENDIF}
  Result := ParseRoadParams(Tags).Width;
end;

class function TRoadBuilder.ClassLift(Kind: TRoadKind): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1109);{$ENDIF}
  case Kind of
    rkRailway:   Result := RAILWAY_LIFT_M;
    rkDirtPath:  Result := ROAD_LIFT_M;                       { level 0 }
    rkSandPath:  Result := ROAD_LIFT_M + ROAD_LIFT_STEP;      { 1 }
    rkFootway:   Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 2;  { 2 }
    rkCycleway:  Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 3;  { 3 }
    rkService:   Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 4;  { 4 }
    rkMinor:     Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 5;  { 5 }
    rkSecondary: Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 6;  { 6 }
    rkMajor:     Result := ROAD_LIFT_M + ROAD_LIFT_STEP * 7;  { 7 }
  else
    Result := ROAD_LIFT_M;
  end;
end;

class function TRoadBuilder.ClassUVScaleY(
  const Params: TRoadParams): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1110);{$ENDIF}
  case Params.Kind of
    rkRailway:  Exit(ROAD_UV_SCALE_Y_RAILWAY);
    rkFootway:  Exit(ROAD_UV_SCALE_Y_FOOTWAY);
    rkCycleway: Exit(ROAD_UV_SCALE_Y_CYCLEWAY);
    rkDirtPath: Exit(ROAD_UV_SCALE_Y_DIRT);
    rkSandPath: Exit(ROAD_UV_SCALE_Y_SAND);
  end;
  case Params.Material of
    pmConcrete:    Result := ROAD_UV_SCALE_Y_CONCRETE;
    pmCobblestone: Result := ROAD_UV_SCALE_Y_COBBLE;
    pmWood:        Result := ROAD_UV_SCALE_Y_WOOD;
    pmDirt:        Result := ROAD_UV_SCALE_Y_DIRT;
    pmSand:        Result := ROAD_UV_SCALE_Y_SAND;
  else
    Result := ROAD_UV_SCALE_Y_ASPHALT;
  end;
end;

procedure SortInt64(var A: array of Int64);
  procedure QS(L, R: Integer);
  var
    I, J: Integer;
    P, T: Int64;
  begin
    while L < R do
    begin
      I := L; J := R; P := A[(L + R) shr 1];
      repeat
        while A[I] < P do Inc(I);
        while A[J] > P do Dec(J);
        if I <= J then
        begin
          T := A[I]; A[I] := A[J]; A[J] := T;
          Inc(I); Dec(J);
        end;
      until I > J;
      if J - L < R - I then
      begin
        if L < J then QS(L, J);
        L := I;
      end
      else
      begin
        if I < R then QS(I, R);
        R := J;
      end;
    end;
  end;
begin
  if Length(A) > 1 then QS(0, High(A));
end;

{ quicksort индексов Ord по Int64-ключам Keys[Ord[i]]; равные ключи
  упорядочиваются по значению Ord, т.е. вывод совпадает со стабильной
  сортировкой вставками над первоначальным порядком Ord }
procedure SortOrdByInt64(const Keys: array of Int64; var Ord: array of Integer);
  procedure QS(L, R: Integer);
  var
    I, J, T, PO: Integer;
    P: Int64;
  begin
    while L < R do
    begin
      I := L; J := R; PO := Ord[(L + R) shr 1]; P := Keys[PO];
      repeat
        while (Keys[Ord[I]] < P)
           or ((Keys[Ord[I]] = P) and (Ord[I] < PO)) do Inc(I);
        while (Keys[Ord[J]] > P)
           or ((Keys[Ord[J]] = P) and (Ord[J] > PO)) do Dec(J);
        if I <= J then
        begin
          T := Ord[I]; Ord[I] := Ord[J]; Ord[J] := T;
          Inc(I); Dec(J);
        end;
      until I > J;
      if J - L < R - I then
      begin
        if L < J then QS(L, J);
        L := I;
      end
      else
      begin
        if I < R then QS(I, R);
        R := J;
      end;
    end;
  end;
begin
  if Length(Ord) > 1 then QS(0, High(Ord));
end;

type
  TEdgeStations=array of record R,L:Single end;

{ A bevel or a round join sweeps the outside edge while the centre and
  the inside corner stay put. Constant centreline V at that join collapses
  the whole fan onto a texture row. Bound the texture distance along each
  edge instead. Approach the nominal station from both directions so the
  correction stays local and does not depend on the OSM way direction.
  Both passes obey the same slope bounds, as does their mean. }
procedure FitPathStations(const Edges:TRibbonEdgePointArray;out Stations:TEdgeStations);
const
  MinScale=0.84;
  MaxScale=1.28;
var
  I,N:Integer;
  BackR,BackL:Single;
  function Advance(const A,B:TXZ;Last,Goal:Single):Single;inline;
  var D:Single;
  begin
    D:=Sqrt(Sqr(B.X-A.X)+Sqr(B.Z-A.Z));
    Result:=EnsureRange(Goal,Last+MinScale*D,Last+MaxScale*D);
  end;
begin
  Stations:=nil;
  N:=High(Edges);
  I:=1;
  while (I<=N) and (Edges[I].AccumLen>Edges[I-1].AccumLen) do Inc(I);
  if I>N then Exit;
  SetLength(Stations,N+1);
  Stations[0].R:=Edges[0].AccumLen;Stations[0].L:=Edges[0].AccumLen;
  for I:=1 to N do begin
    Stations[I].R:=Advance(Edges[I-1].Right,Edges[I].Right,Stations[I-1].R,Edges[I].AccumLen);
    Stations[I].L:=Advance(Edges[I-1].Left,Edges[I].Left,Stations[I-1].L,Edges[I].AccumLen);
  end;
  BackR:=-Edges[N].AccumLen;BackL:=BackR;
  for I:=N downto 0 do begin
    if I<N then begin
      BackR:=Advance(Edges[I+1].Right,Edges[I].Right,BackR,-Edges[I].AccumLen);
      BackL:=Advance(Edges[I+1].Left,Edges[I].Left,BackL,-Edges[I].AccumLen);
    end;
    Stations[I].R:=(Stations[I].R-BackR)*0.5;
    Stations[I].L:=(Stations[I].L-BackL)*0.5;
  end;
end;

procedure EmitRibbonFootprint(const Edges:TRibbonEdgePointArray;
  var Bag:TLatRingBag; AUVMesh:TMesh; OsmId:Int64;
  UVScaleY,UVMinX,UVMaxX:Single; FitTextureEdges:Boolean;
  StationOrigin:Single=0;StationRate:Single=0);
var
  Stations:TEdgeStations;
  LeftV0,LeftV1:Single;
  J, n2, a, b, c, d: Integer;
  Ring: array of TScatterPoint;
  up: TVector3;
  V0, V1: Single;
  UseUV: Boolean;
begin
  n2 := Length(Edges);
  SetLength(Ring, n2 * 2);
  for J := 0 to n2 - 1 do
  begin
    Ring[J].X := Edges[J].Right.X;
    Ring[J].Z := Edges[J].Right.Z;
    Ring[n2 * 2 - 1 - J].X := Edges[J].Left.X;
    Ring[n2 * 2 - 1 - J].Z := Edges[J].Left.Z;
  end;
  BagAddRingWorld(Bag, Ring, True);
  if AUVMesh <> nil then
  begin
    up := Vector3(0, 1, 0);
    UseUV := UVScaleY > 0;
    AUVMesh.CurrentOsmId := OsmId;
    Stations:=nil;
    if FitTextureEdges and UseUV then FitPathStations(Edges,Stations);
    for J := 0 to n2 - 2 do
    begin
      if Stations<>nil then begin
        V0:=Stations[J].R/UVScaleY;LeftV0:=Stations[J].L/UVScaleY;
        V1:=Stations[J+1].R/UVScaleY;LeftV1:=Stations[J+1].L/UVScaleY;
      end else if UseUV then
      begin
        if StationRate<>0 then begin
          V0:=(StationOrigin+StationRate*Edges[J].AccumLen)/UVScaleY;
          V1:=(StationOrigin+StationRate*Edges[J+1].AccumLen)/UVScaleY
        end else begin
          V0 := Edges[J    ].AccumLen / UVScaleY;
          V1 := Edges[J + 1].AccumLen / UVScaleY
        end;
        LeftV0:=V0;LeftV1:=V1;
      end
      else
      begin
        V0 := 0; V1 := 0; LeftV0:=0; LeftV1:=0;
      end;
      a := AUVMesh.AddVertex(Vector3(Edges[J  ].Right.X, 0, Edges[J  ].Right.Z),
        up, Vector2(UVMinX, V0));
      b := AUVMesh.AddVertex(Vector3(Edges[J  ].Left.X,  0, Edges[J  ].Left.Z),
        up, Vector2(UVMaxX, LeftV0));
      c := AUVMesh.AddVertex(Vector3(Edges[J+1].Left.X,  0, Edges[J+1].Left.Z),
        up, Vector2(UVMaxX, LeftV1));
      d := AUVMesh.AddVertex(Vector3(Edges[J+1].Right.X, 0, Edges[J+1].Right.Z),
        up, Vector2(UVMinX, V1));
      AUVMesh.AddQuad(a, b, c, d);
    end;
    AUVMesh.CurrentOsmId := 0;
  end;
end;

class procedure TRoadBuilder.AddJunctionStrip(var Roads:TRoadMeshes;Kind:TRoadKind;
  const Edges:TRibbonEdgePointArray;Owner:Int64;Scale,U0,U1:Single);
begin
  if (Length(Edges)<2) or (Kind=rkNone) or (Owner=0) then Exit;
  if Roads.JunctionUV[Kind]=nil then Roads.JunctionUV[Kind]:=TMesh.Create('junction_uv');
  if Kind in [rkMajor,rkSecondary,rkMinor,rkService] then begin
    U0+=ROAD_JUNCTION_UV_SHIFT;U1+=ROAD_JUNCTION_UV_SHIFT
  end;
  if (Kind in [rkFootway,rkCycleway]) and (Roads.WalkLandingFirst[Kind]=0) then
    Roads.WalkLandingFirst[Kind]:=Roads.JunctionUV[Kind].TriangleCount+1;
  EmitRibbonFootprint(Edges,Roads.JunctionRings[Kind],Roads.JunctionUV[Kind],
    Owner,Scale,U0,U1,Kind in [rkFootway,rkCycleway])
end;

function RingHalfWidth(const Ends:TRibbonEnds;Node:Int64;X,Z,Half:Single):Single;
var K:Integer;Blend:Single;
begin
  Result:=Half;
  for K:=0 to 1 do with Ends[K] do if ThroughArc then begin
    if NodeId=Node then Exit(HalfWidth);
    if Gain=0 then Continue;
    Blend:=LaneGainBlend(Hypot(X-Anchor.X,Z-Anchor.Y));
    Result:=Max(Result,Half+(HalfWidth-Half)*Blend)
  end
end;

class procedure TRoadBuilder.AppendWayRibbon(Way: TOSMWay;
  Dataset: TOSMDataset; HM: THeightmap; Projection: TLocalProjection;
  Width, Lift, UVScaleY: Single;
  UVMinX, UVMaxX: Single;
  Target: TMesh;
  Sampler: TTerrainSampler;
  Progress: PClipperProgress;
  ABag: PLatRingBag;
  AUVMesh: TMesh;
  const AJunctionIds: TRoadJunctionIdArray;
  ARawForCarve: Boolean;
  const AChainRefs: TRoadJunctionIdArray;
  Clearance:TSidewalkClearance;RibbonEnds:PRibbonEnds;
  SharedEdges:PPathEdges; FitTextureEdges:Boolean);
var
  N, I: Integer;
  Node: TOSMNode;
  PCenter: TVector3;
  HalfW: Single;
  HalfWidths: TRibbonWidthArray;
  WidthOffset:Integer;
  Center: TRibbonVertexArray;
  SpV1x, SpV1z, SpV2x, SpV2z, SpL1, SpL2: Single;
  Edges: TRibbonEdgePointArray;
  Stats: TPolylineStats;
  NoFillet: TBoolArray;
  Refs: array of Int64;
  SubRefs: TRoadJunctionIdArray;   { типизированный срез для рекурсии резки }
  lo, hi, mid: Integer;

  procedure MeetRoadEnd(const Cap:TRibbonEnd;Endpoint,Adjacent,NodeIndex:Integer);
  var E:TRibbonEdgePoint;NX,NZ,TX,TZ,D,W,L,CX,CZ,DR,DL,Limit:Double;
  begin
    if (Cap.HalfWidth<=0) or (Cap.NodeId<>Refs[NodeIndex]) then Exit;
    E:=Edges[Endpoint];CX:=Center[NodeIndex].X;CZ:=Center[NodeIndex].Z;
    if Cap.ThroughArc then begin
      NX:=Cap.Normal.Y*Cap.HalfWidth;NZ:=-Cap.Normal.X*Cap.HalfWidth;
      if (E.Right.X-E.Left.X)*NX+(E.Right.Z-E.Left.Z)*NZ<0 then begin
        NX:=-NX;NZ:=-NZ
      end;
      E.Right.X:=CX+NX;E.Right.Z:=CZ+NZ;
      E.Left.X:=CX-NX;E.Left.Z:=CZ-NZ;
      Edges[Endpoint]:=E;
      Exit
    end;
    { Project the two ends of the transverse edge onto the end plane of
      the wider street. Move along the walking direction, leaving the
      centre line, texture station and the motor surface untouched. }
    TX:=E.Right.Z-E.Left.Z;TZ:=E.Left.X-E.Right.X;
    W:=Hypot(TX,TZ);
    if W<0.10 then Exit;
    TX:=TX/W;TZ:=TZ/W;
    NX:=Cap.Normal.X;NZ:=Cap.Normal.Y;
    D:=TX*NX+TZ*NZ;
    if Abs(D)<0.866 then Exit;
    DR:=((CX-E.Right.X)*NX+(CZ-E.Right.Z)*NZ)/D;
    DL:=((CX-E.Left.X)*NX+(CZ-E.Left.Z)*NZ)/D;
    L:=Abs(Edges[Adjacent].AccumLen-E.AccumLen);
    Limit:=Min(0.75,0.42*L);
    if (Abs(DR)>Limit) or (Abs(DL)>Limit) then Exit;
    E.Right.X:=E.Right.X+DR*TX;E.Right.Z:=E.Right.Z+DR*TZ;
    E.Left.X:=E.Left.X+DL*TX;E.Left.Z:=E.Left.Z+DL*TZ;
    if (Hypot(E.Right.X-CX,E.Right.Z-CZ)>Cap.HalfWidth-0.02) or
       (Hypot(E.Left.X-CX,E.Left.Z-CZ)>Cap.HalfWidth-0.02) then Exit;
    Edges[Endpoint]:=E;
  end;

  { Edge-based flat-quad fallback (no terrain sampler). Mirrors
    EmitRibbonSegmentToTerrain's UV convention (Right → UVMinX,
    Left → UVMaxX, V = AccumLen / UVScaleY), but emits flat quads
    at Y = Lift instead of clipping against the terrain mesh. Used
    when Sampler is nil. }
  procedure EmitFlatQuadsFromEdges;
  var
    J: Integer;
    R0, L0, R1, L1: TVector3;
    A1, A2: Single;
    V0, V1: Single;
    Vi: array[0..3] of Integer;
    HMValid: Boolean;
    UseUV: Boolean;
    Norm: TVector3;

    function SampleEdgeY(X, Z: Single): Single;
    begin
      {$IFDEF IAM_LIVE}IamLiveTrack(312);{$ENDIF}
      if HMValid then
        Result := THeightmapSampler.SampleBilinear(HM,
                    Projection.Unproject(X, Z)) + Lift
      else
        Result := Lift;
    end;

  begin
    {$IFDEF IAM_LIVE}IamLiveTrack(311);{$ENDIF}
    HMValid := HM <> nil;
    UseUV := UVScaleY > 0;
    Norm := Vector3(0, 1, 0);
    for J := 0 to High(Edges) - 1 do
    begin
      R0.X := Edges[J    ].Right.X; R0.Z := Edges[J    ].Right.Z;
      L0.X := Edges[J    ].Left.X;  L0.Z := Edges[J    ].Left.Z;
      R1.X := Edges[J + 1].Right.X; R1.Z := Edges[J + 1].Right.Z;
      L1.X := Edges[J + 1].Left.X;  L1.Z := Edges[J + 1].Left.Z;
      R0.Y := SampleEdgeY(R0.X, R0.Z);
      L0.Y := SampleEdgeY(L0.X, L0.Z);
      R1.Y := SampleEdgeY(R1.X, R1.Z);
      L1.Y := SampleEdgeY(L1.X, L1.Z);

      if UseUV then
      begin
        V0 := Edges[J    ].AccumLen / UVScaleY;
        V1 := Edges[J + 1].AccumLen / UVScaleY;
      end
      else
      begin
        V0 := 0; V1 := 0;
      end;

      { Защита от вывернутого треугольника квада (см.
        EmitRibbonSegmentToTerrain): при локальном заступе кромки назад
        один из двух треугольников меняет знак площади и торчит из
        полотна. Меньшинственный по знаку — НЕ эмитим (обмен сторон
        запрещён: он перекручивает ленту и рвёт кромочную линию). }
      A1 := (L0.X - R0.X) * (L1.Z - R0.Z) - (L0.Z - R0.Z) * (L1.X - R0.X);
      A2 := (L1.X - R0.X) * (R1.Z - R0.Z) - (L1.Z - R0.Z) * (R1.X - R0.X);
      if ((A1 > 0) and (A2 < 0)) or ((A1 < 0) and (A2 > 0)) then
      begin
        if Abs(A1) >= Abs(A2) then A2 := 0 else A1 := 0;
      end;
      if (Abs(A1) <= 1e-3) and (Abs(A2) <= 1e-3) then Continue;

      Vi[0] := Target.AddVertex(R0, Norm, Vector2(UVMinX, V0));
      Vi[1] := Target.AddVertex(L0, Norm, Vector2(UVMaxX, V0));
      Vi[2] := Target.AddVertex(L1, Norm, Vector2(UVMaxX, V1));
      Vi[3] := Target.AddVertex(R1, Norm, Vector2(UVMinX, V1));
      if (Abs(A1) > 1e-3) and (Abs(A2) > 1e-3) then
        Target.AddQuad(Vi[0], Vi[1], Vi[2], Vi[3])
      else if Abs(A1) > 1e-3 then
        Target.AddTriangle(Vi[0], Vi[1], Vi[2])
      else
        Target.AddTriangle(Vi[0], Vi[2], Vi[3]);
    end;
  end;

begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1111);{$ENDIF}
  if (Way = nil) or (Target = nil) then Exit;
  if AChainRefs <> nil then
    Refs := AChainRefs
  else
    Refs := Way.NodeRefs;
  N := Length(Refs);
  if N < 2 then Exit;
  HalfW := Width * 0.5;
  WidthOffset:=0;
  if Way.HasPhotoProfile then begin
    while (WidthOffset<Length(Way.NodeRefs)) and (Way.NodeRefs[WidthOffset]<>Refs[0]) do Inc(WidthOffset);
    SetLength(HalfWidths,N);
    for I:=0 to N-1 do begin
      HalfWidths[I]:=WayNodeWidth(Way,WidthOffset+I,Width)*0.5;
      HalfW:=Max(HalfW,HalfWidths[I]);
    end;
  end;

  { Tag the ribbon's vertices with the OSM way id (both emitters go through AddVertex, which stamps
    CurrentOsmId; the id survives the terrain clip since it copies whole vertex records). Reset in
    the finally so the next way isn't mistagged. }
  Target.CurrentOsmId := Way.Id;
  try

  { Load centerline from OSM nodes. AccumLen is computed for the raw
    polyline; SubdivideSmoothRuns refreshes it on the subdivided
    output. }
  SetLength(Center, N);
  for I := 0 to N - 1 do
  begin
    Node := Dataset.FindNode(Refs[I]);
    if Node = nil then Exit;
    PCenter := NodePlanePos(Dataset, Node, Projection);   { int-first }
    Center[I].X := PCenter.X;
    Center[I].Z := PCenter.Z;
  end;
  ComputeRibbonAccumLen(Center);
  if (RibbonEnds<>nil) and (RibbonEnds^[0].ThroughArc or
    RibbonEnds^[1].ThroughArc) and not Way.HasPhotoProfile then begin
    SetLength(HalfWidths,N);
    for I:=0 to N-1 do
      HalfWidths[I]:=RingHalfWidth(RibbonEnds^,Refs[I],Center[I].X,Center[I].Z,Width*0.5);
    HalfW:=Max(HalfW,Max(HalfWidths[0],HalfWidths[N-1]))
  end;

  { Битый узел OSM (координаты за десятки/сотни км от трассы): режем
    полилинию на сегментах-«перелётах» — иначе лента станет гигантским
    треугольником через всю карту, а её кольцо взорвёт карв. Рекурсия как
    у разворота «туда-обратно» ниже. }
  for I := 1 to N - 1 do
  begin
    SpV1x := Center[I].X - Center[I - 1].X;
    SpV1z := Center[I].Z - Center[I - 1].Z;
    if SpV1x * SpV1x + SpV1z * SpV1z > ROAD_RUNAWAY_SEG_M2 then
    begin
      SetLength(SubRefs, I);
      Move(Refs[0], SubRefs[0], I * SizeOf(Int64));
      AppendWayRibbon(Way, Dataset, HM, Projection, Width, Lift, UVScaleY,
        UVMinX, UVMaxX, Target, Sampler, Progress, ABag, AUVMesh,
        AJunctionIds, ARawForCarve, SubRefs, Clearance,RibbonEnds,nil,FitTextureEdges);
      SetLength(SubRefs, N - I);
      Move(Refs[I], SubRefs[0], (N - I) * SizeOf(Int64));
      AppendWayRibbon(Way, Dataset, HM, Projection, Width, Lift, UVScaleY,
        UVMinX, UVMaxX, Target, Sampler, Progress, ABag, AUVMesh,
        AJunctionIds, ARawForCarve, SubRefs, Clearance,RibbonEnds,nil,FitTextureEdges);
      Exit;
    end;
  end;

  { Разворот «туда-обратно» внутри одной полилинии: OSM-way легально может
    вернуться по собственным узлам (тупик-«леденец», парковочная петля,
    криво оцифрованный трек). Лента при таком развороте (~180°) складывается
    вдвое и рендерится «языком» с острым кончиком, торчащим из дороги
    (наблюдалось: w390178595, плечо 142 м через реку). Фаска такой угол
    осознанно пропускает (гард tan-взрыва), поэтому лечим ДО конвейера:
    режем полилинию на месте разворота на две независимые ленты — каждая
    рисуется чисто, а их наложение по общей трассе визуально корректно. }
  for I := 1 to N - 2 do
  begin
    SpV1x := Center[I].X - Center[I - 1].X;
    SpV1z := Center[I].Z - Center[I - 1].Z;
    SpV2x := Center[I + 1].X - Center[I].X;
    SpV2z := Center[I + 1].Z - Center[I].Z;
    SpL1 := Sqrt(SpV1x * SpV1x + SpV1z * SpV1z);
    SpL2 := Sqrt(SpV2x * SpV2x + SpV2z * SpV2z);
    if (SpL1 < 1e-6) or (SpL2 < 1e-6) then Continue;
    if (SpV1x * SpV2x + SpV1z * SpV2z) / (SpL1 * SpL2)
       <= ROAD_SPLIT_REVERSAL_COS then
    begin
      SetLength(SubRefs, I + 1);
      Move(Refs[0], SubRefs[0], (I + 1) * SizeOf(Int64));
      AppendWayRibbon(Way, Dataset, HM, Projection, Width, Lift, UVScaleY,
        UVMinX, UVMaxX, Target, Sampler, Progress, ABag, AUVMesh,
        AJunctionIds, ARawForCarve, SubRefs, Clearance,RibbonEnds,nil,FitTextureEdges);
      SetLength(SubRefs, N - I);
      Move(Refs[I], SubRefs[0], (N - I) * SizeOf(Int64));
      AppendWayRibbon(Way, Dataset, HM, Projection, Width, Lift, UVScaleY,
        UVMinX, UVMaxX, Target, Sampler, Progress, ABag, AUVMesh,
        AJunctionIds, ARawForCarve, SubRefs, Clearance,RibbonEnds,nil,FitTextureEdges);
      Exit;
    end;
  end;

  { маска запрета скругления: узлы-развязки — бинпоиск в отсортированном
    списке; выделяется только при наличии развязок на этом way }
  NoFillet := nil;
  if AJunctionIds <> nil then
    for I := 0 to N - 1 do
    begin
      lo := 0; hi := High(AJunctionIds);
      while lo <= hi do
      begin
        mid := (lo + hi) shr 1;
        if AJunctionIds[mid] < Refs[I] then lo := mid + 1
        else if AJunctionIds[mid] > Refs[I] then hi := mid - 1
        else
        begin
          if NoFillet = nil then SetLength(NoFillet, N);
          NoFillet[I] := True;
          Break;
        end;
      end;
    end;

  { Pipeline: classify centerline -> fillet sharp corners INWARD with inscribed tangent arcs +
    shoulder the gentle bends -> centripetal Catmull-Rom through gentle nodes -> build edge-points
    with mitre/bevel/round joints, then route to ProjectRibbonFromEdges (terrain-clipped) or
    EmitFlatQuadsFromEdges (no-sampler fallback). Smoothing + joint logic lives in Osm3dGeomRoadJoints. }
  BuildSmoothRibbonEdges(Center, HalfW, Edges, Stats,
    CR_DEFAULT_CHORD_ERR_M, NoFillet, HalfWidths);

  if Length(Edges) < 2 then Exit;
  if Clearance<>nil then Clearance.Fit(Edges,Width,Way.Id);
  if RibbonEnds<>nil then begin
    MeetRoadEnd(RibbonEnds^[0],0,1,0);
    MeetRoadEnd(RibbonEnds^[1],High(Edges),High(Edges)-1,N-1);
  end;

  { int-first вход карва: контур ленты (джойнты уже разрешены в Edges)
    уходит кольцом от источника — мимо квантованного треугольного супа,
    порождавшего самопересечения на веерах джойнтов («невырезанное под
    дорогой», торчащие треугольники). UV-квады тех же Edges (Y=0, без
    сэмплера) складываются в лёгкий UV-меш материала — источник
    аналитической развёртки от центрлайна для bary-lookup. Сам меш ленты
    не строится: перекрёстки покрывает winding перекрывающихся колец. }
  if (SharedEdges<>nil) and (OsmWayHasSteps(Way.Tags) or
    Way.Tags.HasKeyValue('railway','rail') or
    (NoFillet<>nil) or Way.Tags.HasKeyValue('junction','roundabout') or
    Way.Tags.HasKeyValue('junction','circular')) then SharedEdges^:=Edges;
  if ARawForCarve and (ABag <> nil) then
  begin
    EmitRibbonFootprint(Edges,ABag^,AUVMesh,Target.CurrentOsmId,UVScaleY,UVMinX,UVMaxX,FitTextureEdges);
    Exit;
  end;

  { Carve path (ARawForCarve): force flat quads even with a Sampler — the carve re-clips and
    DrapeComposite re-heights anyway, so the terrain pre-clip is duplicated work. UV convention and
    joint-resolved Edges are identical, so shape/joints are unchanged. }
  if (Sampler <> nil) and (not ARawForCarve) then
    TTerrainClipper.ProjectRibbonFromEdges(Edges,
      Sampler, Projection, Lift, UVScaleY, UVMinX, UVMaxX,
      Target, Progress)
  else
    EmitFlatQuadsFromEdges;

  finally
    Target.CurrentOsmId := 0;
  end;
end;

{ Store contiguous ranges of road jobs separately. A worker owns the
  ribbons, UV triangles, rings and travel segments for one range. A shared
  atomic cursor per road combined with per-thread output used to reorder
  intersections and change the clipped mesh on repeated OSM builds. }
type
  TRoadSource = record
    Way:TOSMWay;
    Params:TRoadParams;
  end;
  TRoadJob = record
    Way:    TOSMWay;
    Params: TRoadParams;
    { склейка продолжений: узел, где сходятся РОВНО два конца way одного
      класса/ширины почти без излома (< ~30°), соединяет их в одну
      логическую дорогу — сквозной AccumLen (непрерывная разметка/UV),
      один владелец, скругление в узле склейки снова законно. nil =
      использовать Way.NodeRefs. }
    Sidewalk,HasSteps,Ring,Link:Boolean;
    Clearance:TSidewalkClearance;
    RibbonEnds:TRibbonEnds;
    { Retain the edge pairs at interior path junctions until the merge.
      Each worker writes only its own job. No edge data is copied. }
    SharedEdges:TRibbonEdgePointArray;
    ChainRefs: array of Int64;
    { Rendering can join ways and reverse the ribbon. Keep the original
      direction, endpoint rules, speed and owner of each graph edge. }
    Sources:array of TRoadSource;
  end;
  TRoadJobs = array of TRoadJob;
  PRoadJobs = ^TRoadJobs;

  TRoadWorker = class
  private
    FJobs:       PRoadJobs;
    FDataset:    TOSMDataset;
    FHM:         THeightmap;
    FProjection: TLocalProjection;
    FSampler:    TTerrainSampler;
    FLeftHand: Boolean;
    FJunctionIds: TRoadJunctionIdArray;
    FMeshes:     TRoadMeshes;       { owned only by this batch }
    FSegs:       TRoadCenterlineSegArray;
    FSegCnt:     Integer;
    FCarveRaw:   Boolean;
    procedure PushSeg(const APA, APB: TVector3; AWidth: Single; AWayId: Int64);
  public
    procedure Execute(First,Stop: Integer);
    constructor Create(AJobs: PRoadJobs;
      ADataset: TOSMDataset; AHM: THeightmap; AProj: TLocalProjection;
      ASampler: TTerrainSampler; ACarveRaw,ALeftHand: Boolean;
      const AJunctionIds: TRoadJunctionIdArray);
    destructor Destroy; override;
    property Meshes:      TRoadMeshes read FMeshes;
    property Segs:        TRoadCenterlineSegArray read FSegs;
    property SegCnt:      Integer read FSegCnt;
  end;
  TRoadBatches = array of TRoadWorker;
  PRoadBatches = ^TRoadBatches;

procedure BuildRoadBatch(Ctx:Pointer; Batch,First,Stop:Integer);
begin
  PRoadBatches(Ctx)^[Batch].Execute(First,Stop);
end;

{ Kind -> the matching field of a TRoadMeshes record (the fields are named, not
  an array). Returns the class instance, so callers both read its counts and
  AppendMesh into it. }
function RoadMeshField(const M: TRoadMeshes; K: TRoadKind): TMesh;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1452);{$ENDIF}
  case K of
    rkMajor:     Result := M.Major;
    rkSecondary: Result := M.Secondary;
    rkMinor:     Result := M.Minor;
    rkService:   Result := M.Service;
    rkFootway:   Result := M.Footway;
    rkCycleway:  Result := M.Cycleway;
    rkRailway:   Result := M.Railway;
    rkDirtPath:  Result := M.DirtPath;
    rkSandPath:  Result := M.SandPath;
  else
    Result := nil;
  end;
end;

constructor TRoadWorker.Create(AJobs: PRoadJobs;
  ADataset: TOSMDataset; AHM: THeightmap; AProj: TLocalProjection;
  ASampler: TTerrainSampler; ACarveRaw,ALeftHand: Boolean;
  const AJunctionIds: TRoadJunctionIdArray);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1453);{$ENDIF}
  inherited Create;
  FJobs       := AJobs;
  FDataset    := ADataset;
  FHM         := AHM;
  FProjection := AProj;
  FSampler    := ASampler;
  FLeftHand   := ALeftHand;
  FCarveRaw   := ACarveRaw;
  FJunctionIds := AJunctionIds;
  FSegCnt     := 0;
  SetLength(FSegs, 64);
  FMeshes.Major     := TMesh.Create('roads_major_mt');
  FMeshes.Secondary := TMesh.Create('roads_secondary_mt');
  FMeshes.Minor     := TMesh.Create('roads_minor_mt');
  FMeshes.Service   := TMesh.Create('roads_service_mt');
  FMeshes.Footway   := TMesh.Create('roads_footway_mt');
  FMeshes.Cycleway  := TMesh.Create('roads_cycleway_mt');
  FMeshes.Railway   := TMesh.Create('roads_railway_mt');
  FMeshes.DirtPath  := TMesh.Create('roads_dirt_path_mt');
  FMeshes.SandPath  := TMesh.Create('roads_sand_path_mt');
  begin
    { UV-меши int-пути: по одному на класс (rkNone остаётся nil) }
    FMeshes.UVMesh[rkMajor]     := TMesh.Create('roads_uv_major_mt');
    FMeshes.UVMesh[rkSecondary] := TMesh.Create('roads_uv_secondary_mt');
    FMeshes.UVMesh[rkMinor]     := TMesh.Create('roads_uv_minor_mt');
    FMeshes.UVMesh[rkService]   := TMesh.Create('roads_uv_service_mt');
    FMeshes.UVMesh[rkFootway]   := TMesh.Create('roads_uv_footway_mt');
    FMeshes.UVMesh[rkCycleway]  := TMesh.Create('roads_uv_cycleway_mt');
    FMeshes.UVMesh[rkRailway]   := TMesh.Create('roads_uv_railway_mt');
    FMeshes.UVMesh[rkDirtPath]  := TMesh.Create('roads_uv_dirt_mt');
    FMeshes.UVMesh[rkSandPath]  := TMesh.Create('roads_uv_sand_mt');
  end;
end;

destructor TRoadWorker.Destroy;
var
  KK: TRoadKind;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1454);{$ENDIF}
  FMeshes.Major.Free;     FMeshes.Secondary.Free;
  FMeshes.Minor.Free;     FMeshes.Service.Free;
  FMeshes.Footway.Free;   FMeshes.Cycleway.Free;
  FMeshes.Railway.Free;
  FMeshes.DirtPath.Free;  FMeshes.SandPath.Free;
  for KK := Low(TRoadKind) to High(TRoadKind) do
    FMeshes.UVMesh[KK].Free;
  inherited;
end;

procedure TRoadWorker.PushSeg(const APA, APB: TVector3;
  AWidth: Single; AWayId: Int64);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1455);{$ENDIF}
  if FSegCnt >= Length(FSegs) then SetLength(FSegs, Length(FSegs) * 2);
  FSegs[FSegCnt].X0 := APA.X;  FSegs[FSegCnt].Z0 := APA.Z;
  FSegs[FSegCnt].X1 := APB.X;  FSegs[FSegCnt].Z1 := APB.Z;
  FSegs[FSegCnt].Width := AWidth;
  FSegs[FSegCnt].WayId := AWayId;
  FSegs[FSegCnt].IsBridge := False;   { мостовые эмитит только AppendBridgeSegs (BuildAll) }
  Inc(FSegCnt);
end;

procedure TRoadWorker.Execute(First,Stop: Integer);
var
  Idx,SourceIndex: Integer;
  Job: TRoadJob;
  Target:TMesh;

  procedure AppendTravelWay(Way:TOSMWay; const Params:TRoadParams);
  var NI:Integer; Traffic:TTrafficRoadInfo;WA,WB:Single;
    SegRefs: array of Int64;
    NA,NB:TOSMNode; PA,PB:TVector3;
    function NodeWidth(NodeIndex:Integer;const P:TVector3):Single;
    begin
      Result:=WayNodeWidth(Way,NodeIndex,Params.Width);
      if Job.RibbonEnds[0].ThroughArc or Job.RibbonEnds[1].ThroughArc then
        Result:=2*RingHalfWidth(Job.RibbonEnds,SegRefs[NodeIndex],P.X,P.Z,Result*0.5)
    end;
  begin
    if (Params.Kind <> rkRailway) and (Params.Width >= 0.5)
       and (Way <> nil) then
    begin
      Traffic:=ParseRoadTraffic(Way.Tags,Params.LanesForward,Params.LanesBackward,FLeftHand);
      { The only tunnels admitted to the surface jobs are successfully
        opened through-drives. Their street and courtyard share one level. }
      if (Traffic.Flags and TRAFFIC_TUNNEL)<>0 then begin
        Traffic.Flags:=Traffic.Flags and not TRAFFIC_TUNNEL;
        Traffic.Layer:=0
      end;
      SegRefs := Way.NodeRefs;
      for NI := 0 to High(SegRefs) - 1 do
      begin
        NA := FDataset.FindNode(SegRefs[NI]);
        NB := FDataset.FindNode(SegRefs[NI + 1]);
        if (NA = nil) or (NB = nil) or (NA=NB) then Continue;
        PA := NodePlanePos(FDataset, NA, FProjection);   { int-first }
        PB := NodePlanePos(FDataset, NB, FProjection);
        WA:=NodeWidth(NI,PA);WB:=NodeWidth(NI+1,PB);
        PushSeg(PA, PB, Max(WA,WB), Way.Id);
        FSegs[FSegCnt-1].RibbonId:=Job.Way.Id;
        FSegs[FSegCnt-1].CanGradeLink:=(Length(SegRefs)=2) and
          (Params.Kind in [rkCycleway,rkFootway]) and not Job.HasSteps and
          (Params.SurfaceKind in [ROAD_SURFACE_ASPHALT,ROAD_SURFACE_CONCRETE]) and
          not Way.HasPhotoProfile and AtStreetLevel(Way.Tags) and
          not Way.Tags.HasKey('incline') and not Way.Tags.HasKey('ele') and
          not Way.Tags.HasKey(MEASURED_ROAD_HEIGHT_TAG);
        FSegs[FSegCnt-1].Traffic:=Traffic;
        SetTrafficEndpoints(FSegs[FSegCnt-1].Traffic,NA,NB,0,0);
        with FSegs[FSegCnt-1].Surface do
        begin
          if Way.HasPhotoProfile or Job.RibbonEnds[0].ThroughArc or
            Job.RibbonEnds[1].ThroughArc then begin
            WidthStart:=WA;WidthEnd:=WB
          end;
          Layout := Params.Layout;
          ForwardLanes := Params.LanesForward;
          BackwardLanes := Params.LanesBackward;
          UVMin := Params.UVMinX; UVMax := Params.UVMaxX;
          UVScale := TRoadBuilder.ClassUVScaleY(Params);
          Marked := Ord(Params.IsMarked);
          if Params.EdgeOnly then Marked:=Marked+ROAD_STYLE_EDGE_ONLY;
          Asphalt:=Params.SurfaceKind;
          Condition := RoadConditionFromSmoothness(Way.Tags.GetLower('smoothness'));
        end;
      end;
    end;
  end;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1456);{$ENDIF}
  for Idx:=First to Stop-1 do
  begin
    Job    := FJobs^[Idx];
    Target := RoadMeshField(FMeshes, Job.Params.Kind);
    if Target <> nil then
    begin
      { int-путь единственный: мешки колец и UV-меши передаются всегда;
        AppendWayRibbon сам гейтится по ARawForCarve+ABag }
      TRoadBuilder.AppendWayRibbon(Job.Way, FDataset, FHM, FProjection,
        Job.Params.Width, TRoadBuilder.ClassLift(Job.Params.Kind),
        TRoadBuilder.ClassUVScaleY(Job.Params),
        Job.Params.UVMinX, Job.Params.UVMaxX,
        Target, FSampler, nil,
        @FMeshes.IntRings[Job.Params.Kind],
        FMeshes.UVMesh[Job.Params.Kind],
        FJunctionIds,
        FCarveRaw,
        Job.ChainRefs,Job.Clearance,@Job.RibbonEnds,@Job.SharedEdges,
        (Job.Params.Kind in [rkFootway,rkCycleway]) and
        (Job.Params.SurfaceKind in [ROAD_SURFACE_OTHER,ROAD_SURFACE_PAVERS]) and not Job.HasSteps);
      FJobs^[Idx].SharedEdges:=Job.SharedEdges;

      if Length(Job.Sources)=0 then
        AppendTravelWay(Job.Way,Job.Params)
      else
        for SourceIndex:=0 to High(Job.Sources) do
          AppendTravelWay(Job.Sources[SourceIndex].Way,Job.Sources[SourceIndex].Params);
    end;
  end;
end;

procedure BuildRoadJunctionPatches(const Jobs:TRoadJobs; Dataset:TOSMDataset;
  Projection:TLocalProjection; const Ids:TRoadJunctionIdArray;
  var Roads:TRoadMeshes; LogProc:TLogProc);
type
  TArm = record
    Geometry:TJunctionArm;
    Job:Integer;
    Station,Sign,Angle:Single;
  end;
  TArms = array of TArm;
  TLinkChart=record
    Windows:TRibbonWindows;
    Mouths:TEntryStrips;
  end;
  TNode = record
    Center:TVector2;
    Arms:TArms;
    DriveDegree:Integer;
  end;
const
  Driving=[rkMajor,rkSecondary,rkMinor,rkService];
var Nodes:array of TNode; Refs:TRoadJunctionIdArray;
  J,I,K,At,Side,A,B,C,Owner,Count,Accepted,MaterialCount,Scan,NextScan:Integer;
  P,Q,Prev,Delta:TVector3; Node,NextNode:TOSMNode; Station,Len,U,V,Sideways:Single;
  Tmp:TArm; Selected:TJunctionArms; Outline:TJunctionOutline;
  Params:TRoadParams; Kind:TRoadKind; Mesh:TMesh; SameSurface,Valid:Boolean;
  Axis,Perp,Center,D:TVector2;
  Reach,MinAcross,MaxAcross:Single;
  FitPathWidth:Boolean;
  Entries:TEntryStrips;
  Links:array of TLinkChart;
  RingGroup:array of Integer;
  Phases:TRingArcs;
  procedure RingPhases;
  var G,N:Integer;Idx:array of Integer;Arcs:TRingArcs;
      R:TRoadJunctionIdArray;
  begin
    N:=0;Arcs:=nil;Idx:=nil;
    for G:=0 to High(Jobs) do if Jobs[G].Ring and (Length(Jobs[G].SharedEdges)>=2) then begin
      R:=Jobs[G].ChainRefs;if R=nil then R:=Jobs[G].Way.NodeRefs;
      if (Length(R)<2) or not (Jobs[G].Params.Kind in Driving) or Jobs[G].Way.HasPhotoProfile then Continue;
      if Length(Arcs)=N then begin SetLength(Arcs,2*N+8);SetLength(Idx,Length(Arcs)) end;
      Arcs[N].Node[0]:=R[0];Arcs[N].Node[1]:=R[High(R)];
      Arcs[N].LengthM:=Jobs[G].SharedEdges[High(Jobs[G].SharedEdges)].AccumLen;
      Idx[N]:=G;Inc(N)
    end;
    if N=0 then Exit;
    SetLength(Arcs,N);FitRingStations(Arcs);
    SetLength(Phases,Length(Jobs));
    for G:=0 to N-1 do Phases[Idx[G]]:=Arcs[G]
  end;
  function Root(G:Integer):Integer;
  begin
    Result:=G;
    while RingGroup[Result]<>Result do begin
      RingGroup[Result]:=RingGroup[RingGroup[Result]];
      Result:=RingGroup[Result]
    end
  end;
  procedure JoinGroups;
  var G,H,R,S:Integer;
  begin
    { Only mouths on this ring may touch its white line. A second ring
      in the same tile, including a nearby twin, is independent. }
    SetLength(RingGroup,Length(Jobs));
    for G:=0 to High(Jobs) do RingGroup[G]:=G;
    for G:=0 to High(Nodes) do begin
      R:=-1;
      for H:=0 to High(Nodes[G].Arms) do with Nodes[G].Arms[H] do
        if Jobs[Job].Ring then begin
          S:=Root(Job);
          if R<0 then R:=S else if R<>S then begin
            RingGroup[Max(R,S)]:=Min(R,S);R:=Min(R,S)
          end
        end
    end
  end;
  function JunctionIndex(Id:Int64):Integer;
  var L,R,M:Integer;
  begin
    L:=0;R:=High(Ids);Result:=-1;
    while L<=R do begin M:=(L+R) div 2;
      if Ids[M]<Id then L:=M+1 else if Ids[M]>Id then R:=M-1
      else Exit(M);
    end;
  end;
  function JunctionMaterial(const P:TRoadParams):TPathMaterial;
  begin
    Result:=P.Material;
    { A paved pedestrian crossing must keep its full rounded footprint
      even when the approach switches between blocks and plain paving.
      Use the winning way's own surface for the connecting patch. }
    if (P.Kind=rkFootway) and (P.Material<>pmConcrete) and
      (P.SurfaceKind<>ROAD_SURFACE_WOOD) and
      (RoadUnpavedKind(P.SurfaceKind)=0) then Result:=pmAsphalt;
  end;
  function BranchReach(const Arm,Branch:TJunctionArm):Single;
  var Along,Across:Single;
  begin
    Along:=Arm.Direction.X*Branch.Direction.X+Arm.Direction.Y*Branch.Direction.Y;
    Across:=Abs(Arm.Direction.X*Branch.Direction.Y-Arm.Direction.Y*Branch.Direction.X);
    if (Along>0) and (Across>0.05) then
      Result:=(Arm.HalfWidth*Along+Branch.HalfWidth)/Across+0.1
    else Result:=0;
  end;
  { At a mixed junction a straight polygon can extend outside the
    smoothed through path. Keep the existing path if it already wins.
    Where another strip competes for the same ground, give priority to
    a slice of the source strip, including its original UV stations. }
  function UseThroughPath:Boolean;
  var
    Main,Incoming,Outgoing,Middle,Index,First,Last:Integer;
    Edges,Slice:TRibbonEdgePointArray;
    LowerOnly:Boolean;
    Best,Dist,StartS,EndS:Single;
    function Extent(ArmIndex:Integer):Single;
    var T:Integer;Arm:TJunctionArm;
    begin
      Arm:=Nodes[At].Arms[ArmIndex].Geometry;Result:=Max(1,Arm.HalfWidth);
      for T:=0 to High(Nodes[At].Arms) do if Nodes[At].Arms[T].Job<>Main then
        Result:=Max(Result,BranchReach(Arm,Nodes[At].Arms[T].Geometry));
      Result:=Min(Result,0.9*Arm.Available);
    end;
    function AtLength(A,B:Integer;S:Single):TRibbonEdgePoint;
    var T,D:Single;
    begin
      Result:=Edges[A];D:=Edges[B].AccumLen-Result.AccumLen;
      if Abs(D)<1e-5 then Exit;
      T:=EnsureRange((S-Result.AccumLen)/D,0,1);
      Result.Right.X+=T*(Edges[B].Right.X-Result.Right.X);
      Result.Right.Z+=T*(Edges[B].Right.Z-Result.Right.Z);
      Result.Left.X+=T*(Edges[B].Left.X-Result.Left.X);
      Result.Left.Z+=T*(Edges[B].Left.Z-Result.Left.Z);
      Result.AccumLen:=S;
    end;
  begin
    Result:=False;
    if SameSurface or not (Kind in [rkCycleway,rkFootway]) then Exit;
    Main:=Nodes[At].Arms[Owner].Job;Edges:=Jobs[Main].SharedEdges;
    if Length(Edges)<3 then Exit;
    Incoming:=-1;Outgoing:=-1;LowerOnly:=Kind=rkCycleway;
    for Index:=0 to High(Nodes[At].Arms) do
      with Nodes[At].Arms[Index] do
        if Job=Main then begin
          if Sign<0 then begin
            if Incoming>=0 then Exit;
            Incoming:=Index;
          end else begin
            if Outgoing>=0 then Exit;
            Outgoing:=Index;
          end;
        end else if not (Jobs[Job].Params.Kind in [rkFootway,rkDirtPath,rkSandPath]) then
          LowerOnly:=False;
    if (Incoming<0) or (Outgoing<0) then Exit;
    { Cycleways already sit above foot, sand and dirt layers. }
    if LowerOnly and (MaterialCount=2) then Exit(True);
    { Both arms must refer to the same interior station, not the seam
      of a closed route or two visits of a self-intersecting path. }
    if Abs(Nodes[At].Arms[Incoming].Station-Nodes[At].Arms[Outgoing].Station)>0.01 then Exit;
    Middle:=-1;Best:=Sqr(0.03);
    for Index:=1 to High(Edges)-1 do with Edges[Index] do begin
      Dist:=Sqr((Right.X+Left.X)*0.5-Center.X)+Sqr((Right.Z+Left.Z)*0.5-Center.Y);
      if Dist<Best then begin Best:=Dist;Middle:=Index end;
    end;
    if Middle<0 then Exit;
    StartS:=Max(Edges[0].AccumLen,Edges[Middle].AccumLen-Extent(Incoming));
    EndS:=Min(Edges[High(Edges)].AccumLen,Edges[Middle].AccumLen+Extent(Outgoing));
    First:=Middle-1;Last:=Middle+1;
    while (First>0) and (Edges[First].AccumLen>StartS) do Dec(First);
    while (Last<High(Edges)) and (Edges[Last].AccumLen<EndS) do Inc(Last);
    Slice:=Copy(Edges,First,Last-First+1);
    Slice[0]:=AtLength(First,First+1,StartS);
    Slice[High(Slice)]:=AtLength(Last,Last-1,EndS);
    if Roads.JunctionUV[Kind]=nil then Roads.JunctionUV[Kind]:=TMesh.Create('junction_uv');
    EmitRibbonFootprint(Slice,Roads.JunctionRings[Kind],Roads.JunctionUV[Kind],
      Jobs[Main].Way.Id,TRoadBuilder.ClassUVScaleY(Params),Params.UVMinX,Params.UVMaxX,
      (Params.SurfaceKind in [ROAD_SURFACE_OTHER,ROAD_SURFACE_PAVERS]) and not Jobs[Main].HasSteps);
    Inc(Accepted);Result:=True;
  end;
  procedure PlainStrip(Job:Integer;const Strip:TRibbonEdgePointArray);
  var K:TRoadKind;P:TRoadParams;Origin,Rate:Single;
  begin
    P:=Jobs[Job].Params;K:=P.Kind;
    Origin:=0;Rate:=0;
    if Job<Length(Phases) then begin Origin:=Phases[Job].Origin;Rate:=Phases[Job].Rate end;
    if Roads.JunctionUV[K]=nil then Roads.JunctionUV[K]:=TMesh.Create('junction_uv');
    EmitRibbonFootprint(Strip,Roads.JunctionRings[K],Roads.JunctionUV[K],
      Jobs[Job].Way.Id,TRoadBuilder.ClassUVScaleY(P),P.UVMinX+ROAD_JUNCTION_UV_SHIFT,
      P.UVMaxX+ROAD_JUNCTION_UV_SHIFT,False,Origin,Rate)
  end;

  function AddVertex(const Point:TVector2):Integer;forward;
  procedure EmitReturn(BranchArm:Integer;const Corner:TEntryCorner);
  var G,Base,Last,Next,JobId:Integer;
  begin
    if Length(Corner.Outline)<4 then Exit;
    JobId:=Nodes[At].Arms[BranchArm].Job;
    Params:=Jobs[JobId].Params;Kind:=Params.Kind;Owner:=BranchArm;
    Mesh:=Roads.JunctionUV[Kind];Mesh.CurrentOsmId:=Jobs[JobId].Way.Id;
    BagAddRingWorld(Roads.JunctionRings[Kind],Corner.Outline,True);
    Axis:=Nodes[At].Arms[Owner].Geometry.Direction*Nodes[At].Arms[Owner].Sign;
    Perp:=Vector2(-Axis.Y,Axis.X);FitPathWidth:=False;
    Base:=AddVertex(Center);
    Last:=AddVertex(Vector2(Corner.Outline[1].X,Corner.Outline[1].Z));
    for G:=2 to High(Corner.Outline) do begin
      Next:=AddVertex(Vector2(Corner.Outline[G].X,Corner.Outline[G].Z));
      Mesh.AddTriangle(Base,Next,Last);Last:=Next
    end;
    Mesh.CurrentOsmId:=0
  end;

  procedure QueueLink(G:Integer;const Strip:TRibbonEdgePointArray;
    const Mouth:TEntryStrip);
  var I:Integer;
  begin
    if Length(Links)=0 then SetLength(Links,Length(Jobs));
    with Links[G] do begin
      I:=Length(Windows);SetLength(Windows,I+1);
      Windows[I]:=Strip;
      I:=Length(Mouths);
      if (I=0) or (Pointer(Mouths[I-1].Edges)<>Pointer(Mouth.Edges)) then begin
        SetLength(Mouths,I+1);Mouths[I]:=Mouth
      end
    end
  end;

  function OpenEntries:Boolean;
  var G,H,R,N:Integer;Through:array[0..1] of Integer;
      IsRing:Boolean;
      Main:array[0..1] of TRibbonEdgePointArray;
      Cut,SinA,CosA,Room:Single;Strip,RingPart:TRibbonEdgePointArray;Arc,Branch:TJunctionArm;
      Inlet:TEntryStrip;
  begin
    Result:=False;N:=0;IsRing:=False;
    if not (Kind in Driving) or not SameSurface then Exit;
    for G:=0 to Count-1 do with Nodes[At].Arms[G] do begin
      if (Length(Jobs[Job].SharedEdges)<2) or Jobs[Job].Way.HasPhotoProfile then Exit;
      if Jobs[Job].Ring then begin
        if N=2 then Exit;
        Through[N]:=G;Inc(N);IsRing:=True
      end
    end;
    { Single slip road against a continuous carriageway. Only treat a
      three-arm node as a split if the two main arms agree. A T junction
      formed by the end of a main road still needs the ordinary patch. }
    if not IsRing then begin
      if Count<>3 then Exit;
      for G:=0 to Count-1 do with Nodes[At].Arms[G] do
        if not Jobs[Job].Link then begin
          if N=2 then Exit;
          Through[N]:=G;Inc(N)
        end;
      if N<>2 then Exit;
      Arc:=Nodes[At].Arms[Through[0]].Geometry;
      Branch:=Nodes[At].Arms[Through[1]].Geometry;
      if (Arc.Direction.X*Branch.Direction.X+Arc.Direction.Y*Branch.Direction.Y> -0.92) or
         (Abs(Arc.HalfWidth-Branch.HalfWidth)>0.25) then Exit;
      for H:=0 to 1 do with Nodes[At].Arms[Through[H]] do begin
        Main[H]:=RoadMouth(Jobs[Job].SharedEdges,Center,Sign>0,Min(36.0,Geometry.Available));
        if Length(Main[H])<2 then Exit
      end
    end else if N<>2 then Exit;
    N:=Length(Entries);
    for G:=0 to Count-1 do with Nodes[At].Arms[G] do begin
      if (G=Through[0]) or (G=Through[1]) then Continue;
      Branch:=Geometry;Cut:=1;Inlet:=Default(TEntryStrip);
      Inlet.ArcJob:=Nodes[At].Arms[Through[0]].Job;
      Strip:=RoadMouth(Jobs[Job].SharedEdges,Center,Sign>0,Min(28.0,Branch.Available));
      for H:=0 to 1 do begin
        Arc:=Nodes[At].Arms[Through[H]].Geometry;
        CosA:=Arc.Direction.X*Branch.Direction.X+Arc.Direction.Y*Branch.Direction.Y;
        SinA:=Abs(Arc.Direction.X*Branch.Direction.Y-Arc.Direction.Y*Branch.Direction.X);
        Cut:=Max(Cut,(Arc.HalfWidth+Branch.HalfWidth*Max(CosA,0.0))/Max(0.18,SinA)+0.9);
        if (Abs(CosA)>0.97) or ((Through[H]<>(G+1) mod Count) and
           (G<>(Through[H]+1) mod Count)) then Continue;
        if IsRing then begin
          with Nodes[At].Arms[Through[H]] do
            RingPart:=RoadMouth(Jobs[Job].SharedEdges,Center,Sign>0,28.0)
        end else RingPart:=Main[H];
        Room:=1.35*Min(Arc.HalfWidth,Branch.HalfWidth);
        if EntryCorner(RingPart,Strip,Center,Arc.Direction,Branch.Direction,Room,Inlet.Corners[H]) then
          Cut:=Max(Cut,Inlet.Corners[H].Cut)
      end;
      Strip:=RoadMouth(Jobs[Job].SharedEdges,Center,Sign>0,Min(28.0,Cut));
      if Length(Strip)<2 then begin SetLength(Entries,N);Exit end;
      R:=Length(Entries);SetLength(Entries,R+1);
      Inlet.Edges:=Strip;Inlet.HalfWidth:=Branch.HalfWidth;
      Entries[R]:=Inlet
    end;
    R:=N;
    for G:=0 to Count-1 do with Nodes[At].Arms[G] do
      if (G<>Through[0]) and (G<>Through[1]) then begin
        PlainStrip(Job,Entries[R].Edges);
        for H:=0 to 1 do EmitReturn(G,Entries[R].Corners[H]);
        Inc(R)
      end;
    if not IsRing then begin
      { Clip only the local mouth. Never reassert a highway marking
        across a later signalised junction on the same OSM way. }
      for H:=0 to 1 do QueueLink(Nodes[At].Arms[Through[H]].Job,Main[H],Entries[N]);
      SetLength(Entries,N)
    end;
    Inc(Accepted);Result:=True
  end;

  procedure MarkThrough(G:Integer;const Strip:TRibbonEdgePointArray;
    const Mouths:TEntryStrips);
  var H:Integer;P:TRoadParams;K:TRoadKind;Span,Origin,Rate:Single;Runs:TMarkingRuns;
  begin
    P:=Jobs[G].Params;K:=P.Kind;
    Runs:=ThroughMarkings(Strip,Mouths);
    if Length(Runs)=0 then Exit;
    if Roads.ThroughUV[K]=nil then Roads.ThroughUV[K]:=TMesh.Create('through_uv');
    Span:=P.UVMaxX-P.UVMinX;
    Origin:=0;Rate:=0;
    if G<Length(Phases) then begin Origin:=Phases[G].Origin;Rate:=Phases[G].Rate end;
    { The original, curved strip owns the through road. Its unmarked
      margin fills the short gaps in a verge at the entry mouths. }
    if (Length(Runs)>1) or (Runs[0].R>0) or (Runs[0].L<1) then PlainStrip(G,Strip);
    if Jobs[G].Ring then
      CarryThroughLanes(Runs,Strip[0].AccumLen,Strip[High(Strip)].AccumLen,
        P.Layout.Edge,P.Layout.Count,Jobs[G].RibbonEnds[0].Gain,Jobs[G].RibbonEnds[1].Gain);
    for H:=0 to High(Runs) do with Runs[H] do
      EmitRibbonFootprint(Edges,Roads.ThroughRings[K],Roads.ThroughUV[K],
        Jobs[G].Way.Id,TRoadBuilder.ClassUVScaleY(P),
        P.UVMinX+Span*R,P.UVMinX+Span*L,False,Origin,Rate)
  end;

  procedure LinkStripes;
  var G,H:Integer;Combined:TRibbonWindows;
  begin
    for G:=0 to High(Links) do if Length(Links[G].Windows)>0 then begin
      Combined:=MergeRoadWindows(Links[G].Windows);
      for H:=0 to High(Combined) do MarkThrough(G,Combined[H],Links[G].Mouths)
    end
  end;

  procedure RingStripes;
  var G,H,Used,Group:Integer;Local:TEntryStrips;
  begin
    RingPhases;
    if Length(Phases)=0 then Exit;
    JoinGroups;
    for G:=0 to High(Jobs) do if Jobs[G].Ring and (Length(Jobs[G].SharedEdges)>1) then begin
      if not (Jobs[G].Params.Kind in Driving) or Jobs[G].Way.HasPhotoProfile then Continue;
      Used:=0;Group:=Root(G);
      SetLength(Local,Length(Entries));
      for H:=0 to High(Entries) do if Root(Entries[H].ArcJob)=Group then begin
        Local[Used]:=Entries[H];Inc(Used)
      end;
      SetLength(Local,Used);MarkThrough(G,Jobs[G].SharedEdges,Local)
    end
  end;

  function AddVertex(const Point:TVector2):Integer;
  var W:TVector2;
  begin
    W:=Point-Center;
    Sideways:=W.X*Perp.X+W.Y*Perp.Y;
    if FitPathWidth then
      U:=ROAD_JUNCTION_UV_SHIFT+(Sideways-MinAcross)/(MaxAcross-MinAcross)
    else begin
      U:=Params.UVMinX+(Params.UVMaxX-Params.UVMinX)*(0.5+Sideways/(2*Nodes[At].Arms[Owner].Geometry.HalfWidth));
      if SameSurface and (JunctionMaterial(Params) in [pmAsphalt,pmConcrete]) then
        U:=EnsureRange(U,-2,3)+ROAD_JUNCTION_UV_SHIFT;
    end;
    V:=(Nodes[At].Arms[Owner].Station+W.X*Axis.X+W.Y*Axis.Y)/TRoadBuilder.ClassUVScaleY(Params);
    Result:=Mesh.AddVertex(Vector3(Point.X,0,Point.Y),Vector3(0,1,0),Vector2(U,V));
  end;
begin
  if (Projection=nil) or (Length(Ids)=0) then Exit;
  SetLength(Nodes,Length(Ids));Accepted:=0;Entries:=nil;Links:=nil;
  { The same mapped node can be both a crossing and a sample on the
    driveway. Count only driving arms for the carriageway fillet. Work from
    the joined chains, just as when collecting the arms below. }
  for J:=0 to High(Jobs) do if Jobs[J].Params.Kind in Driving then begin
    Refs:=Jobs[J].ChainRefs;if Refs=nil then Refs:=Jobs[J].Way.NodeRefs;
    for I:=0 to High(Refs) do begin
      At:=JunctionIndex(Refs[I]);
      if At>=0 then Inc(Nodes[At].DriveDegree,Ord(I>0)+Ord(I<High(Refs)));
    end;
  end;
  for J:=0 to High(Jobs) do begin
    if Jobs[J].Params.Kind=rkRailway then Continue;
    Refs:=Jobs[J].ChainRefs;if Refs=nil then Refs:=Jobs[J].Way.NodeRefs;
    Station:=0;Prev:=Vector3(0,0,0);
    for I:=0 to High(Refs) do begin
      Node:=Dataset.FindNode(Refs[I]);if Node=nil then Continue;
      P:=NodePlanePos(Dataset,Node,Projection);
      if I>0 then Station+=Hypot(P.X-Prev.X,P.Z-Prev.Z);Prev:=P;
      At:=JunctionIndex(Refs[I]);
      if At<0 then Continue;
      if (Nodes[At].DriveDegree>0) and
         ((Nodes[At].DriveDegree<3) or not (Jobs[J].Params.Kind in Driving)) then Continue;
      Nodes[At].Center:=Vector2(P.X,P.Z);
      for Side:=-1 to 1 do begin
        if Side=0 then Continue;K:=I+Side;
        if (K<0) or (K>High(Refs)) then Continue;
        NextNode:=Dataset.FindNode(Refs[K]);if NextNode=nil then Continue;
        Q:=NodePlanePos(Dataset,NextNode,Projection);Delta:=Q-P;Len:=Hypot(Delta.X,Delta.Z);
        if (Len<0.15) or (Len>32768) then Continue;
        Count:=Length(Nodes[At].Arms);SetLength(Nodes[At].Arms,Count+1);
        with Nodes[At].Arms[Count] do begin
          Geometry.Direction:=Vector2(Delta.X/Len,Delta.Z/Len);
          Geometry.Available:=Len;
          Geometry.HalfWidth:=WayNodeWidth(Jobs[J].Way,I,Jobs[J].Params.Width)*0.5;
          if Jobs[J].Ring and ((I=0) or (I=High(Refs))) then
            with Jobs[J].RibbonEnds[Ord(I<>0)] do
              if ThroughArc and (NodeId=Refs[I]) then Geometry.HalfWidth:=HalfWidth;
          Job:=J;Sign:=Side;Angle:=ArcTan2(Delta.Z,Delta.X);
        end;
        { Photo width/elevation profiles insert sampling nodes. Those are not
          road ends: permit the shoulder to span a straight run, stopping at
          a real junction or a meaningful turn, never at an arbitrary sample. }
        Scan:=K;D:=Nodes[At].Arms[Count].Geometry.Direction;
        while Nodes[At].Arms[Count].Geometry.Available<Max(20,Jobs[J].Params.Width*4) do begin
          A:=JunctionIndex(Refs[Scan]);
          if (A>=0) and ((Nodes[A].DriveDegree<>2) or
             not (Jobs[J].Params.Kind in Driving)) then Break;
          NextScan:=Scan+Side;
          if (NextScan<0) or (NextScan>High(Refs)) then Break;
          NextNode:=Dataset.FindNode(Refs[NextScan]);if NextNode=nil then Break;
          Q:=NodePlanePos(Dataset,NextNode,Projection);Delta:=Q-P;Reach:=Hypot(Delta.X,Delta.Z);
          if (Reach<=Nodes[At].Arms[Count].Geometry.Available) or
            ((Delta.X*D.X+Delta.Z*D.Y)<Reach*0.985) then Break;
          Nodes[At].Arms[Count].Geometry.Available:=Reach;Scan:=NextScan;
        end;
        Nodes[At].Arms[Count].Station:=Station;
      end;
    end;
  end;
  for At:=0 to High(Nodes) do begin
    Count:=Length(Nodes[At].Arms);if Count<3 then Continue;
    { Deterministic geometry, independent of dictionary and worker order. }
    for I:=1 to Count-1 do begin
      Tmp:=Nodes[At].Arms[I];J:=I-1;
      while (J>=0) and (Nodes[At].Arms[J].Angle>Tmp.Angle) do begin
        Nodes[At].Arms[J+1]:=Nodes[At].Arms[J];Dec(J);
      end;Nodes[At].Arms[J+1]:=Tmp;
    end;
    Owner:=0;
    for I:=1 to Count-1 do
      if (Nodes[At].Arms[I].Geometry.HalfWidth>Nodes[At].Arms[Owner].Geometry.HalfWidth+0.01) or
         ((Abs(Nodes[At].Arms[I].Geometry.HalfWidth-Nodes[At].Arms[Owner].Geometry.HalfWidth)<=0.01) and
          (Jobs[Nodes[At].Arms[I].Job].Way.Id<Jobs[Nodes[At].Arms[Owner].Job].Way.Id)) then Owner:=I;
    Params:=Jobs[Nodes[At].Arms[Owner].Job].Params;Kind:=Params.Kind;
    SameSurface:=True;MaterialCount:=0;SetLength(Selected,Count);
    for I:=0 to Count-1 do
      if JunctionMaterial(Jobs[Nodes[At].Arms[I].Job].Params)=JunctionMaterial(Params) then begin
        { Coincident arms cannot form a second corner. }
        if (MaterialCount>0) and
           (Abs(Nodes[At].Arms[I].Geometry.Direction.X-Selected[MaterialCount-1].Direction.X)+
            Abs(Nodes[At].Arms[I].Geometry.Direction.Y-Selected[MaterialCount-1].Direction.Y)<0.01) then Continue;
        Selected[MaterialCount]:=Nodes[At].Arms[I].Geometry;Inc(MaterialCount);
      end else SameSurface:=False;
    if MaterialCount<2 then Continue;
    Center:=Nodes[At].Center;
    if OpenEntries then Continue;
    if UseThroughPath then Continue;
    if not SameSurface then
      for I:=0 to MaterialCount-1 do
        for J:=0 to Count-1 do
          if JunctionMaterial(Jobs[Nodes[At].Arms[J].Job].Params)<>JunctionMaterial(Params) then
            Selected[I].MinCut:=Max(Selected[I].MinCut,
              BranchReach(Selected[I],Nodes[At].Arms[J].Geometry));
    SetLength(Selected,MaterialCount);
    Outline:=RoundedJunction(Center,Selected,SameSurface);if Length(Outline)<3 then Continue;
    { Do not emit inverted fans for nearly coincident/degenerate arms. }
    Valid:=True;
    for I:=0 to High(Outline) do begin J:=(I+1) mod Length(Outline);
      if (Outline[I].X-Center.X)*(Outline[J].Z-Center.Y)-
         (Outline[I].Z-Center.Y)*(Outline[J].X-Center.X)<-0.001 then Valid:=False;
    end;
    if not Valid then Continue;
    BagAddRingWorld(Roads.JunctionRings[Kind],Outline,True);
    if Roads.JunctionUV[Kind]=nil then Roads.JunctionUV[Kind]:=TMesh.Create('junction_uv');
    Mesh:=Roads.JunctionUV[Kind];Mesh.CurrentOsmId:=Jobs[Nodes[At].Arms[Owner].Job].Way.Id;
    Axis:=Nodes[At].Arms[Owner].Geometry.Direction*Nodes[At].Arms[Owner].Sign;
    Perp:=Vector2(-Axis.Y,Axis.X);
    { A plain path atlas clamps across the road. Fit the full junction
      width before carving, otherwise a T junction samples just the last
      column of the atlas on its entire side arm. Keep the road station
      along the tangent and use the shared, unmarked junction chart.
      Unpaved paths use U to measure distance to the verge. Their shared
      interior is not a verge, including at the tip of a tight fork. }
    FitPathWidth:=(Kind in [rkCycleway,rkFootway,rkDirtPath,rkSandPath]) and
      not Params.IsMarked and ((Params.SurfaceKind in [ROAD_SURFACE_OTHER,ROAD_SURFACE_PAVERS]) or
      (SameSurface and (RoadUnpavedKind(Params.SurfaceKind)>0)));
    if FitPathWidth then begin
      MaxAcross:=Nodes[At].Arms[Owner].Geometry.HalfWidth;
      MinAcross:=-MaxAcross;
      for I:=0 to High(Outline) do begin
        Sideways:=(Outline[I].X-Center.X)*Perp.X+(Outline[I].Z-Center.Y)*Perp.Y;
        MinAcross:=Min(MinAcross,Sideways);MaxAcross:=Max(MaxAcross,Sideways);
      end;
      { Guard one lattice step on either side of the final rounded cut. }
      MinAcross-=1.0/64;MaxAcross+=1.0/64;
    end;
    A:=AddVertex(Center);
    B:=AddVertex(Vector2(Outline[High(Outline)].X,Outline[High(Outline)].Z));
    for I:=0 to High(Outline) do begin
      D:=Vector2(Outline[I].X,Outline[I].Z);C:=AddVertex(D);
      Mesh.AddTriangle(A,C,B);B:=C;
    end;
    Mesh.CurrentOsmId:=0;Inc(Accepted);
  end;
  RingStripes;
  LinkStripes;
  if Assigned(LogProc) then LogProc(Format('  roads: %d shared junction footprints (%d mapped nodes)',[Accepted,Length(Ids)]));
end;

{ The index belongs to this BuildAll call. Jobs share only read access.
  Index the same centre lines that feed the snapper, including joined ways. }
procedure IndexSidewalkContext(Index:TSidewalkClearance;var Jobs:TRoadJobs;
  Dataset:TOSMDataset;Projection:TLocalProjection);
var
  I,K:Integer;
  W:TOSMWay;
  R:TOSMRelation;
  T:TOSMNode;
  P:TVector3;

  procedure AddChain(const Refs:array of Int64;Width:Double;Street:Boolean;
    Owner:Int64;Way:TOSMWay;Carves:Boolean=False);
  var J:Integer;A,B:TOSMNode;PA,PB:TVector3;Radius:Double;
  begin
    A:=nil;
    for J:=0 to High(Refs) do begin
      B:=Dataset.FindNode(Refs[J]);
      if B<>nil then begin
        PB:=NodePlanePos(Dataset,B,Projection);
        if A<>nil then begin
          Radius:=Width*0.5;
          if (Way<>nil)and Way.HasPhotoProfile then
            Radius:=0.5*Max(WayNodeWidth(Way,J-1,Width),WayNodeWidth(Way,J,Width));
          Index.Add(PA,PB,Radius,Street,Owner,Carves);
        end;
        PA:=PB;
      end;
      A:=B;
    end;
  end;

  function Obstacle(Tags:TOSMTags):Boolean;
  begin
    Result:=Tags.HasKey('barrier')or Tags.HasKey('building')or
      Tags.HasKey('building:part')or Tags.HasKey('natural')or
      Tags.HasKey('waterway')or Tags.HasKey('water')or
      Tags.HasKey('area:highway')or Tags.HasKey('amenity')or
      Tags.HasKey('leisure')or Tags.HasKey('railway')or
      Tags.HasKey('man_made')or Tags.HasKey('power')or
      Tags.HasKey('parking')or Tags.HasKey('sport')or
      Tags.HasKey('entrance')or Tags.HasKey('public_transport')or
      Tags.HasKeyValue('area','yes');
  end;

  procedure IndexJob(var Job:TRoadJob);
  var Road,Drive:Boolean;
  begin
    Drive:=(Job.Params.Kind=rkService)and AtStreetLevel(Job.Way.Tags);
    Road:=(Job.Params.Kind in [rkMajor,rkSecondary,rkMinor])and
      (Job.Params.Width>=3.0)and (Job.Params.Width<=19.0)and
      AtStreetLevel(Job.Way.Tags)and not Job.Way.HasPhotoProfile;
    if Job.ChainRefs<>nil then
      AddChain(Job.ChainRefs,Job.Params.Width,Road,Job.Way.Id,Job.Way,Drive)
    else
      AddChain(Job.Way.NodeRefs,Job.Params.Width,Road,Job.Way.Id,Job.Way,Drive);
    if Job.Sidewalk then Job.Clearance:=Index;
  end;

begin
  for I:=0 to High(Jobs)do IndexJob(Jobs[I]);
  for W in Dataset.Ways.Values do
    if (W<>nil)and Obstacle(W.Tags)then AddChain(W.NodeRefs,0.3,False,0,nil);
  for R in Dataset.Relations.Values do
    if (R<>nil)and R.Tags.HasKeyValue('type','multipolygon')and Obstacle(R.Tags)then
      for K:=0 to High(R.Members) do if R.Members[K].Kind=omkWay then begin
        W:=Dataset.FindWay(R.Members[K].Ref);
        if W<>nil then AddChain(W.NodeRefs,0.3,False,0,nil);
      end;
  for T in Dataset.Nodes.Values do
    if (T<>nil)and (T.Tags.Count>0)and (Obstacle(T.Tags)or T.Tags.HasKey('highway'))then begin
      P:=NodePlanePos(Dataset,T,Projection);
      Index.Add(P,P,0.45,False);
    end;
end;

class function TRoadBuilder.BuildAll(Dataset: TOSMDataset; HM: THeightmap;
  Projection: TLocalProjection;
  out ASegs: TRoadCenterlineSegArray;
  Sampler: TTerrainSampler;
  LogProc: TLogProc;
  ACarveRaw: Boolean;
  AIntRings: Boolean;
  const Passages:TSurfacePassages): TRoadMeshes;
var
  Way: TOSMWay;
  Params: TRoadParams;
  Jobs: TRoadJobs;
  JobCount,StairCount,RailCount: Integer;
  Batches: TRoadBatches;
  Clearance:TSidewalkClearance;
  NumBatches, W, j: Integer;
  LeftHand: Boolean;
  ErrMsg: string;
  TStart: TDateTime;
  K: TRoadKind;
  vsum, isum, segTotal, segPos: Integer;
  KINDS: array[0..8] of TRoadKind;
  M, SrcM: TMesh;
  JunctAll: array of Int64;
  JunctionIds: TRoadJunctionIdArray;
  JunctN, JI, JJ, JK: Integer;
  EndN: array of Int64;
  EndOrd: array of Integer;
  Conn: array of Integer;             { конец (job*2+end) -> связанный конец }
  ChainUsed: array of Boolean;
  ChainCount: Integer;
  { Мостовые и туннельные way (OsmWayIsBridge / OsmWayIsTunnel): в jobs не
    идут (лента/кольца/выравнивание их не видят), но их осевые сегменты нужны
    снап-слою маршрута — копятся здесь и доклеиваются в ASegs после воркеров
    (AppendBridgeSegs). }
  BridgeWays:   array of TOSMWay;
  BridgeWidths: array of Single;
  BridgeN:      Integer;

  { Осевые сегменты мостовых way -> ASegs с IsBridge=True. Без них у
    снаппера дырка над каждым мостом: середина пролёта проецируется на
    подъездные сегменты только клампнутыми торцами и режется узким торцевым
    гейтом — точки длинного моста принципиально не снапятся. Сегменты
    существуют ТОЛЬКО для снап-слоя: DistributeRoadSegments копирует их в
    тайловый RoadSegs без флага (формат тайла/сайдкара не меняется), а
    LevelRoadsInComposite / BuildRoadProximityMap флагованные пропускают.
    Сериально: мостов на блок единицы, FindNode дёшев. }
  procedure AppendBridgeSegs;
  var
    bi, ni, bn, b0: Integer;
    BRefs: array of Int64;
    BNA, BNB: TOSMNode;
    BPA, BPB: TVector3;
    BParams: TRoadParams;
  begin
    if BridgeN = 0 then Exit;
    b0 := Length(ASegs);
    bn := b0;
    for bi := 0 to BridgeN - 1 do
    begin
      BRefs := BridgeWays[bi].NodeRefs;
      BParams := ParseRoadParams(BridgeWays[bi].Tags);
      for ni := 0 to High(BRefs) - 1 do
      begin
        BNA := Dataset.FindNode(BRefs[ni]);
        BNB := Dataset.FindNode(BRefs[ni + 1]);
        if (BNA = nil) or (BNB = nil) then Continue;
        BPA := NodePlanePos(Dataset, BNA, Projection);   { int-first }
        BPB := NodePlanePos(Dataset, BNB, Projection);
        if bn >= Length(ASegs) then SetLength(ASegs, bn * 2 + 16);
        ASegs[bn].X0 := BPA.X;  ASegs[bn].Z0 := BPA.Z;
        ASegs[bn].X1 := BPB.X;  ASegs[bn].Z1 := BPB.Z;
        ASegs[bn].Width    := BridgeWidths[bi];
        ASegs[bn].WayId    := BridgeWays[bi].Id;
        ASegs[bn].IsBridge := True;
        ASegs[bn].Traffic:=ParseRoadTraffic(BridgeWays[bi].Tags,BParams.LanesForward,
          BParams.LanesBackward,DatasetLeftHandTraffic(Dataset));
        SetTrafficEndpoints(ASegs[bn].Traffic,BNA,BNB,0,0);
        with ASegs[bn].Surface do
        begin
          Layout:=BParams.Layout;
          ForwardLanes:=BParams.LanesForward; BackwardLanes:=BParams.LanesBackward;
          UVMin:=BParams.UVMinX; UVMax:=BParams.UVMaxX;
          UVScale:=ClassUVScaleY(BParams); Marked:=Ord(BParams.IsMarked);
          if BParams.EdgeOnly then Marked:=Marked+ROAD_STYLE_EDGE_ONLY;
          Asphalt:=BParams.SurfaceKind;
          Condition:=RoadConditionFromSmoothness(BridgeWays[bi].Tags.GetLower('smoothness'));
        end;
        Inc(bn);
      end;
    end;
    SetLength(ASegs, bn);
    if Assigned(LogProc) and (bn > b0) then
      LogProc(Format('  roads: +%d bridge centerline segs for the route snapper (%d bridge ways)',
        [bn - b0, BridgeN]));
  end;

  function EndDir(AJob, AEnd: Integer; out DX, DZ: Single): Boolean;
  var
    RefsL: array of Int64;
    NA2, NB2: TOSMNode;
    PA2, PB2: TVector3;
    L2: Single;
  begin
    Result := False;
    RefsL := Jobs[AJob].Way.NodeRefs;
    if Length(RefsL) < 2 then Exit;
    { направление ИЗ полилинии НАРУЖУ через конец AEnd }
    if AEnd = 0 then
    begin
      NA2 := Dataset.FindNode(RefsL[1]);
      NB2 := Dataset.FindNode(RefsL[0]);
    end
    else
    begin
      NA2 := Dataset.FindNode(RefsL[High(RefsL) - 1]);
      NB2 := Dataset.FindNode(RefsL[High(RefsL)]);
    end;
    if (NA2 = nil) or (NB2 = nil) then Exit;
    PA2 := NodePlanePos(Dataset, NA2, Projection);   { int-first }
    PB2 := NodePlanePos(Dataset, NB2, Projection);
    DX := PB2.X - PA2.X; DZ := PB2.Z - PA2.Z;
    L2 := Sqrt(DX * DX + DZ * DZ);
    if L2 < 1e-6 then Exit;
    DX := DX / L2; DZ := DZ / L2;
    Result := True;
  end;

  function CompatParams(ja, jb: Integer): Boolean;
  begin
    { An almost tangent exit is not a continuation of the ring. }
    if (Jobs[ja].Ring<>Jobs[jb].Ring) or (Jobs[ja].Link<>Jobs[jb].Link) then Exit(False);
    if Jobs[ja].HasSteps or Jobs[jb].HasSteps then Exit(False);
    if (Jobs[ja].Params.Kind=rkRailway) and
      ((Jobs[ja].Way.Tags.GetLower('railway')<>Jobs[jb].Way.Tags.GetLower('railway')) or
       (Jobs[ja].Way.Tags.Get('electrified')<>Jobs[jb].Way.Tags.Get('electrified')) or
       (Jobs[ja].Way.Tags.Get('layer')<>Jobs[jb].Way.Tags.Get('layer'))) then Exit(False);
    if Jobs[ja].Way.HasPhotoProfile or Jobs[jb].Way.HasPhotoProfile then Exit(False);
    with Jobs[ja].Params do
      Result := (Kind = Jobs[jb].Params.Kind)
        and (Jobs[ja].Sidewalk=Jobs[jb].Sidewalk)
        and (Material = Jobs[jb].Params.Material)
        and ((SurfaceKind=ROAD_SURFACE_PAVERS)=(Jobs[jb].Params.SurfaceKind=ROAD_SURFACE_PAVERS))
        and (IsMarked = Jobs[jb].Params.IsMarked)
        and (EdgeOnly = Jobs[jb].Params.EdgeOnly)
        and (Abs(Width - Jobs[jb].Params.Width) <= 0.01)
        and (Abs(UVMinX - Jobs[jb].Params.UVMinX) <= 0.001)
        and (Abs(UVMaxX - Jobs[jb].Params.UVMaxX) <= 0.001);
  end;

  { жадное спаривание концов группы одного узла: лучшая встречность
    первой, каждый конец не более чем в одной паре, порог ~30° }
  procedure MatchFootwayEnd(First,Second:Integer);
  var W,R,Lo,Hi,Mid:Integer;Id:Int64;X,Z,PX,PZ:Single;
  begin
    if Jobs[First div 2].Params.Kind=rkFootway then begin W:=First;R:=Second end
    else begin W:=Second;R:=First end;
    if (Jobs[W div 2].Params.Kind<>rkFootway) or
       not (Jobs[R div 2].Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) or
       (Jobs[W div 2].Params.Width>=Jobs[R div 2].Params.Width) then Exit;
    if (Jobs[W div 2].Way.Tags.Get('layer')<>Jobs[R div 2].Way.Tags.Get('layer')) or
       Jobs[W div 2].Way.Tags.HasKey('bridge') or Jobs[R div 2].Way.Tags.HasKey('bridge') or
       Jobs[W div 2].Way.Tags.HasKey('tunnel') or Jobs[R div 2].Way.Tags.HasKey('tunnel') then Exit;
    { Only a degree-two meeting of unlike ribbons. Crossing an existing
      through road is a different case even if exactly two ways end here. }
    Id:=EndN[W];Lo:=0;Hi:=High(JunctionIds);
    while Lo<=Hi do begin
      Mid:=(Lo+Hi) shr 1;
      if JunctionIds[Mid]=Id then Exit;
      if JunctionIds[Mid]<Id then Lo:=Mid+1 else Hi:=Mid-1;
    end;
    if not EndDir(R div 2,R and 1,X,Z) or not EndDir(W div 2,W and 1,PX,PZ) or
       (X*PX+Z*PZ> -0.866) then Exit;
    with Jobs[W div 2].RibbonEnds[W and 1] do begin
      NodeId:=Id;Normal:=Vector2(X,Z); HalfWidth:=Jobs[R div 2].Params.Width*0.5;
    end;
  end;

  procedure MatchRingSections(Lo,Hi:Integer);
  var I,E,A,B:Integer; AX,AZ,BX,BZ,D:Single;Cap:TRibbonEnd;
    procedure GainAt(Narrow,Wide:Integer);
    var Base,Extra:^TRoadJob;Tags:TOSMTags;Traffic:TTrafficRoadInfo;
      Turn:string;Side:ShortInt;Anchor:TVector3;N:TOSMNode;Left,Backward:Boolean;
    begin
      Base:=@Jobs[Narrow div 2];Extra:=@Jobs[Wide div 2];
      if (Base^.Params.Layout.Count<2) or
        (Extra^.Params.Layout.Count<>Base^.Params.Layout.Count+1) or
        (Base^.Params.Width>=Extra^.Params.Width-0.8) or
        (Base^.Params.Layout.Custom<>0) or (Extra^.Params.Layout.Custom<>0) then Exit;
      Tags:=Extra^.Way.Tags;
      Turn:=Tags.GetLower('turn:lanes');
      if Turn='' then Turn:=Tags.GetLower('turn:lanes:forward');
      if Turn='' then Turn:=Tags.GetLower('turn:lanes:backward');
      if Turn='' then Exit;
      Traffic:=ParseRoadTraffic(Tags,Extra^.Params.LanesForward,
        Extra^.Params.LanesBackward,LeftHand);
      if (Traffic.Flags and (TRAFFIC_FORWARD or TRAFFIC_BACKWARD))=
        (TRAFFIC_FORWARD or TRAFFIC_BACKWARD) then Exit;
      Left:=(Traffic.Flags and TRAFFIC_LEFT_HAND)<>0;
      if Left then begin
        if Copy(Turn,1,5)<>'left|' then Exit
      end else if Copy(Turn,Length(Turn)-5,6)<>'|right' then Exit;
      Traffic:=ParseRoadTraffic(Base^.Way.Tags,Base^.Params.LanesForward,
        Base^.Params.LanesBackward,LeftHand);
      Backward:=(Traffic.Flags and TRAFFIC_BACKWARD)<>0;
      if Backward and ((Traffic.Flags and TRAFFIC_FORWARD)<>0) then Exit;
      { Edge.Right is the U=0 edge in the XZ ribbon convention.
        In world coordinates TrafficRight is (-dZ,dX), toward U=1. }
      if Left xor Backward then Side:=1 else Side:=-1;
      N:=Dataset.FindNode(Cap.NodeId);if N=nil then Exit;
      Anchor:=NodePlanePos(Dataset,N,Projection);
      Base^.RibbonEnds[Narrow and 1].Gain:=Side;
      Base^.RibbonEnds[Narrow and 1].Anchor:=Vector2(Anchor.X,Anchor.Z)
    end;
  begin
    A:=-1;B:=-1;
    for I:=Lo to Hi-1 do begin
      E:=EndOrd[I];
      if not Jobs[E div 2].Ring then Continue;
      if A<0 then A:=E else if B<0 then B:=E else Exit
    end;
    { Compatible arcs have a single continuous ribbon. With a lane gain
      or drop two independent perpendicular caps would leave a triangular
      hole. Agree on a common bisector and taper to the same width. }
    if (B<0) or (A div 2=B div 2) or (Conn[A]>=0) or (Conn[B]>=0) then Exit;
    if Jobs[A div 2].Way.HasPhotoProfile or Jobs[B div 2].Way.HasPhotoProfile or
       (Jobs[A div 2].Params.Kind<>Jobs[B div 2].Params.Kind) then Exit;
    if not EndDir(A div 2,A and 1,AX,AZ) or not EndDir(B div 2,B and 1,BX,BZ) or
      (AX*BX+AZ*BZ> -0.75) then Exit;
    D:=Hypot(AX-BX,AZ-BZ);
    Cap:=Default(TRibbonEnd);Cap.ThroughArc:=True;Cap.NodeId:=EndN[A];
    Cap.Normal:=Vector2((AX-BX)/D,(AZ-BZ)/D);
    Cap.HalfWidth:=(Jobs[A div 2].Params.Width+Jobs[B div 2].Params.Width)*0.25;
    Jobs[A div 2].RibbonEnds[A and 1]:=Cap;
    Jobs[B div 2].RibbonEnds[B and 1]:=Cap;
    GainAt(A,B);GainAt(B,A);
    { A tangential slip road may be wider than the lane section it
      joins. Its perpendicular cap must fit inside the receiving arc,
      otherwise it cuts a rectangular bite into the centre island. }
    for I:=Lo to Hi-1 do begin
      E:=EndOrd[I];
      if Jobs[E div 2].Ring or (Conn[E]>=0) or Jobs[E div 2].Way.HasPhotoProfile or
         not (Jobs[E div 2].Params.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) or
         not EndDir(E div 2,E and 1,AX,AZ) then Continue;
      D:=Abs(AX*Cap.Normal.X+AZ*Cap.Normal.Y);
      if (D<0.7) or (D*Jobs[E div 2].Params.Width*0.5<Cap.HalfWidth-0.1) then Continue;
      Jobs[E div 2].RibbonEnds[E and 1]:=Cap;
      Jobs[E div 2].RibbonEnds[E and 1].HalfWidth:=Cap.HalfWidth-0.16
    end
  end;

  procedure GreedyPairEnds(AGrpLo, AGrpHi: Integer);
  const
    COS_MERGE = 0.866;
  var
    qa, qb, oa, ob, bestA, bestB: Integer;
    ax, az, bx, bz, c, bestC: Single;
  begin
    repeat
      bestA := -1; bestB := -1; bestC := COS_MERGE;
      for qa := AGrpLo to AGrpHi - 2 do
      begin
        oa := EndOrd[qa];
        if Conn[oa] >= 0 then Continue;
        if not EndDir(oa div 2, oa and 1, ax, az) then Continue;
        for qb := qa + 1 to AGrpHi - 1 do
        begin
          ob := EndOrd[qb];
          if Conn[ob] >= 0 then Continue;
          if (oa div 2) = (ob div 2) then Continue;   { замкнутый way }
          if not CompatParams(oa div 2, ob div 2) then Continue;
          if not EndDir(ob div 2, ob and 1, bx, bz) then Continue;
          c := ax * (-bx) + az * (-bz);
          if c > bestC then
          begin
            bestC := c; bestA := oa; bestB := ob;
          end;
        end;
      end;
      if bestA < 0 then Break;
      Conn[bestA] := bestB;
      Conn[bestB] := bestA;
    until False;
  end;

  procedure BuildChainFrom(AStart, AEnterEnd: Integer);
  var
    cur, enterE, exitE, other, q, rn, SourceCount: Integer;
    RefsL: array of Int64;
    Acc: array of Int64;
    FirstEnd:TRibbonEnd;
  begin
    FirstEnd:=Jobs[AStart].RibbonEnds[AEnterEnd];
    if AEnterEnd=1 then FirstEnd.Gain:=-FirstEnd.Gain;
    Acc := nil; rn := 0; SourceCount:=0;
    cur := AStart; enterE := AEnterEnd;
    repeat
      ChainUsed[cur] := True;
      if SourceCount>=Length(Jobs[AStart].Sources) then
        SetLength(Jobs[AStart].Sources,SourceCount*2+4);
      Jobs[AStart].Sources[SourceCount].Way:=Jobs[cur].Way;
      Jobs[AStart].Sources[SourceCount].Params:=Jobs[cur].Params;
      Inc(SourceCount);
      RefsL := Jobs[cur].Way.NodeRefs;
      if enterE = 0 then
        for q := 0 to High(RefsL) do
        begin
          if (rn > 0) and (Acc[rn-1] = RefsL[q]) then Continue;
          if rn >= Length(Acc) then SetLength(Acc, rn * 2 + 16);
          Acc[rn] := RefsL[q]; Inc(rn);
        end
      else
        for q := High(RefsL) downto 0 do
        begin
          if (rn > 0) and (Acc[rn-1] = RefsL[q]) then Continue;
          if rn >= Length(Acc) then SetLength(Acc, rn * 2 + 16);
          Acc[rn] := RefsL[q]; Inc(rn);
        end;
      exitE := 1 - enterE;
      other := Conn[cur * 2 + exitE];
      if other < 0 then Break;
      cur := other div 2;
      enterE := other and 1;
      if ChainUsed[cur] then Break;             { кольцо замкнулось }
    until False;
    SetLength(Jobs[AStart].Sources,SourceCount);
    Jobs[AStart].ChainRefs := Copy(Acc, 0, rn);
    if other<0 then begin
      Jobs[AStart].RibbonEnds[1]:=Jobs[cur].RibbonEnds[exitE];
      if exitE=0 then with Jobs[AStart].RibbonEnds[1] do Gain:=-Gain;
      Jobs[AStart].RibbonEnds[0]:=FirstEnd;
    end;
    Inc(ChainCount);
  end;
begin
  LeftHand:=DatasetLeftHandTraffic(Dataset);
  JunctAll := nil; JunctN := 0;
  ChainCount := 0;
  StairCount:=0;Result.StairRibbons:=nil;
  RailCount:=0;Result.RailRibbons:=nil;
  BridgeWays := nil; BridgeWidths := nil; BridgeN := 0;
  {$IFDEF IAM_LIVE}IamLiveTrack(1112);{$ENDIF}
  Result.Major     := TMesh.Create('roads_major');
  Result.Secondary := TMesh.Create('roads_secondary');
  Result.Minor     := TMesh.Create('roads_minor');
  Result.Service   := TMesh.Create('roads_service');
  Result.Footway   := TMesh.Create('roads_footway');
  Result.Cycleway  := TMesh.Create('roads_cycleway');
  Result.Railway   := TMesh.Create('roads_railway');
  Result.DirtPath  := TMesh.Create('roads_dirt_path');
  Result.SandPath  := TMesh.Create('roads_sand_path');
  for K := Low(TRoadKind) to High(TRoadKind) do
  begin
    Result.JunctionRings[K]:=Default(TLatRingBag);
    Result.JunctionUV[K]:=nil;Result.WalkLandingFirst[K]:=0;
    Result.ThroughUV[K]:=nil;Result.ThroughRings[K]:=Default(TLatRingBag);
    Result.IntRings[K].Rings := nil;
    Result.IntRings[K].N := 0;
    if K <> rkNone then
      Result.UVMesh[K] := TMesh.Create('roads_uv')
    else
      Result.UVMesh[K] := nil;
  end;

  { collect road ways into jobs — ParseRoadParams once per way here (the old
    serial path parsed it twice: once to count, once to build) }
  JobCount := 0;
  SetLength(Jobs, 256);
  for Way in Dataset.Ways.Values do
  begin
    if Way = nil then Continue;
    if Length(Way.NodeRefs) < 2 then Continue;   { way без геометрии: ниже NodeRefs[0]/[High] }
    { area=yes highways are plazas/yards, not linear roads — the landuse
      builder fills them as a surface (TLanduseBuilder.ClassifyTags). A
      ribbon here would just trace the polygon outline (a paved ring around
      an empty middle), so skip them and let landuse own the fill. }
    if Way.Tags.HasKey('area') and (Way.Tags.GetLower('area') = 'yes') then
      Continue;
    Params := ParseRoadParams(Way.Tags);
    if Params.Kind = rkNone then Continue;
    { Entry flights inside an underpass are built from the upper landing
      downwards. Draping them here would also pull the terrain up the steps. }
    if (Params.Kind=rkFootway) and (IndoorWalkLevel(Way.Tags)<>wlOutdoor) then Continue;
    { Bridge ways are excluded from the road meshes entirely: the carve only
      cuts what is in the meshes, so the polygons UNDER the bridge stay un-cut
      and the leveling pass (which works off AInput.RoadSegments, also fed from
      here) never touches them. The horizontal deck + concrete parapets are
      built separately by Osm3dGeomBridges after the composite is carved.
      Tunnel ways — точно так же: земля НАД трубой остаётся некарвленной
      (склон не прорезается полотном), нижнее полотно и бетонная обделка
      строятся отдельно (Osm3dGeomTunnels).
      НО: осевые сегменты моста/туннеля нужны снап-слою маршрута — way копится и
      после воркеров эмитится в ASegs с IsBridge=True (AppendBridgeSegs).
      Фильтры те же, что у PushSeg: рельсы и мусорная ширина мимо. }
    if OsmWayIsBridge(Way.Tags) or
       (OsmWayIsTunnel(Way.Tags) and not IsSurfacePassage(Way.Id,Passages)) then
    begin
      if (Params.Kind <> rkRailway) and (Params.Width >= 0.5) then
      begin
        if BridgeN >= Length(BridgeWays) then
        begin
          SetLength(BridgeWays,   BridgeN * 2 + 16);
          SetLength(BridgeWidths, BridgeN * 2 + 16);
        end;
        BridgeWays[BridgeN]   := Way;
        BridgeWidths[BridgeN] := Params.Width;
        Inc(BridgeN);
      end;
      Continue;
    end;
    if JobCount >= Length(Jobs) then SetLength(Jobs, Length(Jobs) * 2);
    if Params.Kind=rkRailway then Inc(RailCount);
    Jobs[JobCount].Way    := Way;
    Jobs[JobCount].Ring:=Way.Tags.HasKeyValue('junction','roundabout') or
      Way.Tags.HasKeyValue('junction','circular');
    Jobs[JobCount].Link:=Pos('_link',Way.Tags.GetLower('highway'))>0;
    Jobs[JobCount].Params := Params;
    Jobs[JobCount].HasSteps:=OsmWayHasSteps(Way.Tags);
    if Jobs[JobCount].HasSteps then Inc(StairCount);
    Jobs[JobCount].Sidewalk:=(Params.Kind=rkFootway) and not Way.HasPhotoProfile and
      (Params.Material in [pmAsphalt,pmConcrete,pmCobblestone]) and
      not Way.IsClosed and GroundSidewalk(Way.Tags);
    Inc(JobCount);
    { вклады узлов для набора развязок: конец way +1, интерьер +2
      (way проходит через узел). Развязка = суммарная степень >= 3. }
    for JI := 0 to High(Way.NodeRefs) do
    begin
      if JunctN >= Length(JunctAll) then
        SetLength(JunctAll, JunctN * 2 + 1024);
      JunctAll[JunctN] := Way.NodeRefs[JI];
      Inc(JunctN);
      if (JI > 0) and (JI < High(Way.NodeRefs)) then
      begin
        if JunctN >= Length(JunctAll) then
          SetLength(JunctAll, JunctN * 2 + 1024);
        JunctAll[JunctN] := Way.NodeRefs[JI];
        Inc(JunctN);
      end;
    end;
  end;
  SetLength(Jobs, JobCount);

  { набор развязок: сортировка вкладов, узлы со степенью >= 3 }
  JunctionIds := nil;
  if JunctN > 1 then
  begin
    SetLength(JunctAll, JunctN);
    SortInt64(JunctAll);
    JI := 0; JK := 0;
    while JI < JunctN do
    begin
      JJ := JI;
      while (JJ < JunctN) and (JunctAll[JJ] = JunctAll[JI]) do Inc(JJ);
      if JJ - JI >= 3 then
      begin
        if JK >= Length(JunctionIds) then
          SetLength(JunctionIds, JK * 2 + 64);
        JunctionIds[JK] := JunctAll[JI];
        Inc(JK);
      end;
      JI := JJ;
    end;
    SetLength(JunctionIds, JK);

    { ── склейка продолжений: way кончается на узле, другой way того же
      класса продолжается с него почти прямо (сплит одной дороги в OSM).
      Условия: на узле РОВНО два конца way и суммарная степень 2 (никто
      не проходит насквозь и не примыкает третьим), параметры совместимы,
      излом < ~30°. Склейка даёт сквозной AccumLen и одного владельца. ── }
    SetLength(EndN, JobCount * 2);
    SetLength(EndOrd, JobCount * 2);
    for JI := 0 to JobCount - 1 do
    begin
      EndN[JI*2]   := Jobs[JI].Way.NodeRefs[0];
      EndN[JI*2+1] := Jobs[JI].Way.NodeRefs[High(Jobs[JI].Way.NodeRefs)];
      EndOrd[JI*2] := JI*2; EndOrd[JI*2+1] := JI*2+1;
    end;
    { сортировка индексов по узлу (quicksort; тай-брейк по индексу даёт
      тот же порядок, что давали стабильные вставки) }
    SortOrdByInt64(EndN, EndOrd);
    SetLength(Conn, JobCount * 2);
    for JI := 0 to JobCount * 2 - 1 do Conn[JI] := -1;
    JI := 0;
    while JI < JobCount * 2 do
    begin
      JJ := JI;
      while (JJ < JobCount * 2)
            and (EndN[EndOrd[JJ]] = EndN[EndOrd[JI]]) do Inc(JJ);
      { продолжение законно и ВНУТРИ развязки: узел с пересечением/
        примыканиями может содержать пару концов одной дороги — жадное
        спаривание совместимых концов по лучшей встречности; X-узел,
        где обе дороги разрезаны, склеивает обе сквозные }
      if JJ-JI=2 then MatchFootwayEnd(EndOrd[JI],EndOrd[JI+1]);
      if JJ - JI >= 2 then begin
        GreedyPairEnds(JI, JJ);
        MatchRingSections(JI,JJ)
      end;
      JI := JJ;
    end;
    { сборка цепочек: старт со свободного конца; кольца — отдельно }
    SetLength(ChainUsed, JobCount);
    for JI := 0 to JobCount - 1 do ChainUsed[JI] := False;
    for JI := 0 to JobCount - 1 do
      if (not ChainUsed[JI])
         and ((Conn[JI*2] >= 0) or (Conn[JI*2+1] >= 0)) then
      begin
        if (Conn[JI*2] >= 0) and (Conn[JI*2+1] >= 0) then Continue;
        if Conn[JI*2] < 0 then
          BuildChainFrom(JI, 0)
        else
          BuildChainFrom(JI, 1);
      end;
    for JI := 0 to JobCount - 1 do
      if (not ChainUsed[JI]) and (Conn[JI*2] >= 0) then
        BuildChainFrom(JI, 0);      { кольцо: рвём в произвольном месте }
    { сжатие: звенья, поглощённые цепочками, выбрасываются }
    JJ := 0;
    for JI := 0 to JobCount - 1 do
      if not (ChainUsed[JI] and (Jobs[JI].ChainRefs = nil)) then
      begin
        if JJ <> JI then Jobs[JJ] := Jobs[JI];
        Inc(JJ);
      end;
    if JJ <> JobCount then
    begin
      if LogProc <> nil then
        LogProc(Format('  roads: continuation chains merged %d ways into %d chains',
          [JobCount - JJ + ChainCount, ChainCount]));
      JobCount := JJ;
      SetLength(Jobs, JobCount);
    end;
  end;

  SetLength(ASegs, 0);
  if JobCount = 0 then
  begin
    { блок может состоять из ОДНОГО моста (пролёт через реку, подъезды в
      соседних блоках) — снап-сегменты моста нужны и без ленточных jobs }
    AppendBridgeSegs;
    if Assigned(LogProc) then
      LogProc(Format('road centerline segments: %d', [Length(ASegs)]));
    Exit;
  end;

  NumBatches:=OrderedBatchCount(JobCount);
  if Assigned(LogProc) and ACarveRaw then
    LogProc('  roads: raw flat-quad mode (carve re-clips + drapes; pre-clip skipped)');
  TStart  := Now;
  ErrMsg  := '';

  SetLength(Batches,NumBatches);
  Clearance:=nil;
  try
    for J:=0 to JobCount-1 do if Jobs[J].Sidewalk then begin
      Clearance:=TSidewalkClearance.Create;
      IndexSidewalkContext(Clearance,Jobs,Dataset,Projection);
      Break;
    end;
    for W:=0 to NumBatches-1 do
      Batches[W]:=TRoadWorker.Create(@Jobs,Dataset,HM,Projection,
        Sampler,ACarveRaw,LeftHand,JunctionIds);
    { Any helper can take any range. The pool joins all helpers, including
      on an exception. Only this caller appends results, in source order. }
    try
      ParallelOrderedBatches(JobCount,@BuildRoadBatch,@Batches);
    except
      on E:Exception do ErrMsg:=E.ClassName+': '+E.Message;
    end;

    { Reserve space for each class before concatenation. }
    KINDS[0] := rkMajor;     KINDS[1] := rkSecondary; KINDS[2] := rkMinor;
    KINDS[3] := rkService;   KINDS[4] := rkFootway;   KINDS[5] := rkCycleway;
    KINDS[6] := rkRailway;   KINDS[7] := rkDirtPath;  KINDS[8] := rkSandPath;
    for j := 0 to High(KINDS) do
    begin
      K := KINDS[j];
      M := RoadMeshField(Result, K);
      if M = nil then Continue;
      vsum := 0; isum := 0;
      for W := 0 to NumBatches - 1 do
      begin
        SrcM := RoadMeshField(Batches[W].Meshes, K);
        Inc(vsum, SrcM.VertexCount);
        Inc(isum, SrcM.TriangleCount);
      end;
      if vsum > 0 then
      begin
        M.ReserveVertices(vsum);
        M.ReserveIndices(isum * 3);
        for W := 0 to NumBatches - 1 do
        begin
          SrcM := RoadMeshField(Batches[W].Meshes, K);
          if SrcM.VertexCount > 0 then M.AppendMesh(SrcM);
        end;
      end;
      { int-first: слияние колец и UV-мешей в порядке исходных дорог }
      for W := 0 to NumBatches - 1 do
      begin
        BagAppend(Result.IntRings[K], Batches[W].Meshes.IntRings[K]);
        if (Batches[W].Meshes.UVMesh[K] <> nil)
           and (Batches[W].Meshes.UVMesh[K].VertexCount > 0)
           and (Result.UVMesh[K] <> nil) then
          Result.UVMesh[K].AppendMesh(Batches[W].Meshes.UVMesh[K]);
      end;
    end;

    { concatenate ordered centerline segments into ASegs }
    segTotal := 0;
    for W := 0 to NumBatches - 1 do Inc(segTotal, Batches[W].SegCnt);
    SetLength(ASegs, segTotal);
    segPos := 0;
    for W := 0 to NumBatches - 1 do
      for j := 0 to Batches[W].SegCnt - 1 do
      begin
        ASegs[segPos] := Batches[W].Segs[j];
        Inc(segPos);
      end;

    if Assigned(LogProc) then
      LogProc(Format('road centerline segments: %d (%d jobs, %d batches, %0.1f s)',
        [segTotal, JobCount, NumBatches, (Now - TStart) * 86400]));

    { осевые мостов — только в снап-слой (IsBridge=True) }
    AppendBridgeSegs;
  finally
    for W := 0 to NumBatches - 1 do
      Batches[W].Free;
    Clearance.Free;
  end;

  if (ErrMsg='') and (RailCount>0) then begin
    SetLength(Result.RailRibbons,RailCount);
    RailCount:=0;
    for J:=0 to JobCount-1 do
      if (Jobs[J].Params.Kind=rkRailway) and (Length(Jobs[J].SharedEdges)>=2) and
         Jobs[J].Way.Tags.HasKeyValue('railway','rail') and
         (StrToIntDef(Jobs[J].Way.Tags.Get('layer'),0)=0) and
         not Jobs[J].Way.HasPhotoProfile then begin
        with Result.RailRibbons[RailCount] do begin
          WayId:=Jobs[J].Way.Id;Edges:=Jobs[J].SharedEdges;
          Overhead:=Jobs[J].Way.Tags.HasKeyValue('electrified','contact_line')
        end;
        Inc(RailCount)
      end;
    SetLength(Result.RailRibbons,RailCount)
  end;
  if (ErrMsg='') and (StairCount>0) then begin
    SetLength(Result.StairRibbons,StairCount);
    StairCount:=0;
    for J:=0 to JobCount-1 do
      if Jobs[J].HasSteps and (Length(Jobs[J].SharedEdges)>=2) then begin
        Result.StairRibbons[StairCount].Way:=Jobs[J].Way;
        Result.StairRibbons[StairCount].Edges:=Jobs[J].SharedEdges;
        Inc(StairCount);
      end;
    SetLength(Result.StairRibbons,StairCount);
  end;
  if (ErrMsg='') and ACarveRaw then
    try
      BuildRoadJunctionPatches(Jobs,Dataset,Projection,JunctionIds,Result,LogProc);
    except on E:Exception do ErrMsg:=E.ClassName+': '+E.Message end;
  if ErrMsg <> '' then
  begin
    Result.Major.Free;     Result.Secondary.Free;
    Result.Minor.Free;     Result.Service.Free;
    Result.Footway.Free;   Result.Cycleway.Free;
    Result.Railway.Free;
    Result.DirtPath.Free;  Result.SandPath.Free;
    for K := Low(TRoadKind) to High(TRoadKind) do begin
      Result.UVMesh[K].Free;
      Result.JunctionUV[K].Free;Result.ThroughUV[K].Free;
    end;
    SetLength(ASegs, 0);
    raise Exception.Create('Road worker error: ' + ErrMsg);
  end;
end;

function OsmWayHasSteps(Tags:TOSMTags):Boolean;
var OverrideValue:String;
begin
  OverrideValue:=Tags.GetLower('rezvivo:steps');
  Result:=(OverrideValue='yes') or
    ((OverrideValue<>'no') and (Tags.GetLower('highway')='steps'));
end;

function IsSurfacePassage(Id:Int64;const Passages:TSurfacePassages):Boolean;
var Way:Int64;
begin
  for Way in Passages do if Way=Id then Exit(True);
  Result:=False
end;

function OsmWayIsBridge(Tags: TOSMTags): Boolean;
var V: string;
begin
  Result := False;
  if Tags = nil then Exit;
  V := Tags.GetLower('bridge');
  { bridge=yes / viaduct / aqueduct / boardwalk / ... are all bridges; only
    the explicit negatives (and the absent tag) are not. }
  Result := (V <> '') and (V <> 'no') and (V <> 'false') and (V <> '0');
end;

function OsmWayIsTunnel(Tags: TOSMTags): Boolean;
var V: string;
begin
  Result := False;
  if Tags = nil then Exit;
  V := Tags.GetLower('tunnel');
  { tunnel=yes / culvert / building_passage / ... are all tunnels; only
    the explicit negatives (and the absent tag) are not. }
  Result := (V <> '') and (V <> 'no') and (V <> 'false') and (V <> '0');
end;

{ for CreateImageTexture — shared loader }

class function TRoadTextures.GetDescriptor(Kind: TRoadKind): TRoadDescriptor;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1116);{$ENDIF}
  Result := ROAD_DESCRIPTORS[Kind];
end;

class function TRoadTextures.CreateForKind(Kind: TRoadKind): TImageTextureNode;
var
  Desc: TRoadDescriptor;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1117);{$ENDIF}
  Result := nil;
  Desc := ROAD_DESCRIPTORS[Kind];
  if Desc.TexturePath = '' then Exit;
  if not FileExists(Desc.TexturePath) then Exit;
  Result := TSurfaceTextures.CreateImageTexture(Desc.TexturePath, True);
end;

class function TRoadTextures.CreateNormalForKind(Kind: TRoadKind): TImageTextureNode;
var
  Desc: TRoadDescriptor;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1118);{$ENDIF}
  Result := nil;
  Desc := ROAD_DESCRIPTORS[Kind];
  if Desc.NormalPath = '' then Exit;
  if not FileExists(Desc.NormalPath) then Exit;
  Result := TSurfaceTextures.CreateImageTexture(Desc.NormalPath, True);
end;

end.

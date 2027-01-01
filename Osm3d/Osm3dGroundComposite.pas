unit Osm3dGroundComposite;

{ overflow/range-проверки выключены намеренно: хеши/упаковка битов рассчитывают на заворот }
{$Q-}{$R-}

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
{$codepage UTF8}

interface

uses Osm3dStaticGeometry, Osm3dSceneLighting,
  Classes,
  SysUtils,
  CastleImages,
  CastleVectors,
  CastleColors,              { TCastleColor — used by the PBR-set channel combiners }
  CastleRenderOptions,
  X3DNodes,
  Osm3dCompositeAtlas,   { TCompositeAtlasBase / TAtlasLayout / ATLAS_CELL_GUTTER }
  Osm3dImageCodecLock,   { EnterImageCodec/Leave — Vampyre не потокобезопасен }
  Osm3dGeoMath,
  Osm3dGeomSurface,
  Osm3dGeomRoads,
  Osm3dGeomMesh,
  Osm3dCompositeShader,      { TCompositeShader / TCompositeShaderClass — «шейдер композита» }
  Osm3dWaterShader,          { TWaterCompositeShader — первый шейдер композита (вода) }
  PBRTextureUnit             { TPBRTextureProcessor.FindTextures — cgbookcase set autodetect }
  {$IFDEF IAM_LIVE}, Osm3dIamLive{$ENDIF}
;

type
  { 0..255 (uint8 per-vertex would fit; we currently use ~32 entries).
    MaterialId 0 is the "no texture" sentinel — the shader skips the
    atlas sample and uses the flat fallback colour. }
  TGroundMaterialId = Integer;

const
  { Slot 0 has two names: GROUND_MAT_NONE is the "skip this kind"
    sentinel in the lookup tables; GROUND_MAT_TERRAIN tags the
    heightmap terrain mesh (grass diffuse, UV 25 m, ZIndex 0). }
  GROUND_MAT_NONE          = 0;
  GROUND_MAT_TERRAIN       = 0;

  { Landuse slots 1..22. }
  GROUND_MAT_GRASS         = 1;
  GROUND_MAT_FOREST_FLOOR  = 2;
  GROUND_MAT_SAND          = 3;
  GROUND_MAT_SOIL          = 4;
  GROUND_MAT_FARMLAND0     = 5;
  GROUND_MAT_FARMLAND1     = 6;
  GROUND_MAT_FARMLAND2     = 7;
  GROUND_MAT_MANIC_GRASS   = 8;
  GROUND_MAT_GARDEN        = 9;
  GROUND_MAT_ROCK          = 10;
  GROUND_MAT_GRAVEL        = 11;
  GROUND_MAT_PAVEMENT      = 12;
  GROUND_MAT_ASPHALT       = 13;
  GROUND_MAT_COBBLESTONE   = 14;
  GROUND_MAT_PITCH_GENERIC = 15;
  GROUND_MAT_PITCH_FOOT    = 16;
  GROUND_MAT_PITCH_BASKET  = 17;
  GROUND_MAT_PITCH_TENNIS  = 18;
  GROUND_MAT_HELIPAD       = 19;
  GROUND_MAT_WATER         = 20;
  GROUND_MAT_CONSTRUCTION  = 21;
  GROUND_MAT_SANDY_SOIL    = 22;   { streets-gl ShrubberySoil — sandy/dry around shrubs }
  GROUND_MAT_ROAD_SAND     = 23;   { streets-gl SandRoadway — sand_road with alpha edges }

  { Asphalt block 24..30 — contiguous so the shader's "matId >= 24"
    fast-path recognises any road material.
    Unpaved block 31 — dirt + sand paths, 1.7× wider than nominal
    (streets-gl widthScale trick) with alpha-edged textures. }
  GROUND_MAT_ROAD_MAJOR    = 24;
  GROUND_MAT_ROAD_SECOND   = 25;
  GROUND_MAT_ROAD_MINOR    = 26;
  GROUND_MAT_ROAD_SERVICE  = 27;
  GROUND_MAT_ROAD_FOOTWAY  = 28;
  GROUND_MAT_ROAD_CYCLEWAY = 29;
  GROUND_MAT_ROAD_RAILWAY  = 30;
  GROUND_MAT_ROAD_DIRT     = 31;

  GROUND_MAT_COUNT         = 32;

  { Shader uses fract() U tiling for landuse, clamp() U tiling for road
    (U spans [0,1] across road width). }
  GROUND_MAT_ROAD_FIRST    = GROUND_MAT_ROAD_MAJOR;

  { Atlas cell apron (gutter), px/side. Each cell's texture fills the interior
    [G..TilePixels-G); the G-px ring is filled with the cell's OWN wrapped content so mip averaging
    at the boundary stays seamless instead of bleeding the neighbour cell. The shader samples only
    the interior via u_ground_cell_inset (= G/TilePixels), which MUST match this gutter. Alias of the
    atlas-base constant. }
  GROUND_CELL_GUTTER       = ATLAS_CELL_GUTTER;

  { Procedural species IDs keep the previous material mixtures. Shared grass editor atlases: 0 meadow, 1 broadleaf, 2 dry, 3 blue flowers,
    4 lawn, 5 tall dry grass, 6 short grass, 7 pink flowers. }
  GRASS_KIND_COUNT = 8;

type
  { Species and tuft density per square metre. Each GPU tuft produces its
    own blades; Frequency is independent of the geometry LOD. }
  TGrassKind = record
    Kind: Integer;
    Frequency: Single;
  end;

  { Хэш-рандомизация выборки текстуры в FS — прячет видимую периодичность
    тайлинга. Поверхность делится на блоки BlockTiles×BlockTiles тайлов
    (тайл = один повтор UVScale). Для каждого блока по ХЭШУ его индекса
    берётся ПОСТОЯННЫЙ на весь блок сдвиг+поворот UV (не пошумовой
    пиксельный рандом — двигается блок целиком). BlockTiles<=0 = выкл.
    Только landuse/terrain (дороги пропускаются: их UV ориентированный).
    На запечённый атлас НЕ влияет — это только трансформация сэмплинга. }
  TGroundTexRandom = record
    BlockTiles: Single;   { размер блока в МИРОВЫХ единицах (метры): сетка привязана
                          к vGroundObjPos.xz, не к UV. <=0 = выкл }
    Shift:      Single;   { амплитуда случайного сдвига UV, в долях тайла (0..~1) }
    Rotate:     Single;   { амплитуда случайного поворота, радианы (макс |угол|) }
  end;

  TGroundMaterialDesc = record
    Name:         string;
    TexturePath:  string;       { '' = fall back to FallbackColor }
    NormalPath:   string;       { '' = neutral (128,128,255) cell }
    MaskPath:     string;       { '' = no mask. When set, the PNG's R channel
                                  is baked into the mask atlas as per-texel
                                  roughness (G/B unused in these assets).
                                  Maskless cells are solid-filled with the
                                  constant Roughness below, so the shader can
                                  always read roughness from the mask atlas. }
    UVScale:      Single;       { metres per atlas-tile repeat }
    FallbackColor: TVector3;
    { Multiplicative tint baked into this material's DIFFUSE cell at build time; (1,1,1) =
      unchanged. Lets two materials share one diffuse PNG at different brightness (e.g. landuse grass
      darker than base terrain). Diffuse only — the normal atlas is never tinted. }
    BlendColor:   TVector3;
    { PBR LUTs. Roughness=1 perfectly diffuse, 0 mirror. Metallic=1 metal. }
    Roughness:    Single;
    Metallic:     Single;
    { Layer order — mirror of streets-gl ZIndexMap
      (Tile3DProjectedGeometry.ts). Vertex Y is biased by
      ZIndex×Z_BIAS_PER_LEVEL (default 2 mm) inside the composite shape
      so higher-zIndex sits on top — fixes z-fighting between pitches
      and the grass they're inside, between asphalt areas and parking, etc. }
    ZIndex:       Integer;
    { Optional cgbookcase-style PBR set folder, relative to SURFACES_TEX_DIR
      (e.g. 'FourLaneRoadWet02_MR_4K'). When non-empty, the three Build*Image
      passes auto-detect BaseColor / Normal(DirectX) / Roughness / Height / AO
      in that folder via TPBRTextureProcessor.FindTextures and OVERRIDE
      TexturePath/NormalPath/MaskPath. Channels are normalised into the fixed
      atlas layout at bake time: Normal flipped DirectX->OpenGL, Height packed
      into normal.alpha, Roughness->mask.R, Metallic(const)->mask.G,
      AO->mask.B. '' = classic 3-map path (TexturePath/NormalPath/MaskPath). }
    SetFolder:     string;
    { Анимированный «шейдер композита» для этого материала
      (Osm3dCompositeShader). nil = статичная поверхность: материал
      запекается в общий ground-композит и рисуется его обычным выводом.
      Иначе материал ВЫНИМАЕТСЯ в отдельный shape и рисуется эффектом этого
      класса (как вода); класс задаёт и вертикальный подъём вынутого меша
      (MeshLift). Внимание: при инициализации этого поля в GROUND_MATERIALS
      строка ОБЯЗАНА перечислить и все предыдущие поля (SetFolder) —
      FPC требует инициализировать все поля до последнего
      заданного. }
    ShaderClass: TCompositeShaderClass;
    { Виды травы для процедурной шейдерной травы (Osm3dRenderGrass). Пусто =
      трава на этом материале не сажается. Несколько видов с разной частотой:
      травинки распределяются по ячейкам атласа пропорционально Frequency, а
      сумма Frequency задаёт плотность (травинок/м^2) травы на материале.
      ВНИМАНИЕ (FPC): чтобы задать это поле в GROUND_MATERIALS, строка обязана
      перечислить и все предыдущие поля — включая SetFolder/ShaderClass. }
    Grasses: array of TGrassKind;
    { Хэш-рандомизация выборки текстуры (см. TGroundTexRandom). Трейлинг-поле:
      строки, где оно не задано, получают нули => BlockTiles=0 => выключено.
      Чтобы задать его в GROUND_MATERIALS, строка обязана перечислить и все
      предыдущие поля (SetFolder/ShaderClass/Grasses) — требование FPC. }
    TexRandom: TGroundTexRandom;
  end;

const
  { ZIndex mirrors streets-gl Tile3DProjectedGeometry.ZIndexMap
    (Water=0, Grass=1, Sand=2, Rock=3, ManicuredGrass=4, Garden=5,
     Construction=6, Farmland=7, Waterway=8, Pitch=9, ShrubberySoil=10,
     Railway=11, RailwayOverlay=12, DirtRoadway=13, SandRoadway=14,
     RoadwayArea=15, Footway=16, AsphaltFootway=17, FootwayArea=18,
     Cycleway=19, AsphaltRoadway=20, ConcreteRoadway=21, WoodRoadway=22,
     CobblestoneRoadway=23, AsphaltArea=24, ConcreteArea=25,
     CobblestoneArea=26, Runway=27, Rail=28, Helipad=29). }
  {$WARN 3177 OFF}  { у большинства строк ShaderClass намеренно оставлен по умолчанию (nil) }
  GROUND_MATERIALS: array[0..GROUND_MAT_COUNT - 1] of TGroundMaterialDesc = (
  { 0 terrain: low natural cover with scattered tall herbs }
    (Name:'terrain'; TexturePath:'procedural-grass/short-top.png';
      NormalPath:'';MaskPath:'';UVScale:4;FallbackColor:(X:0.30;Y:0.45;Z:0.20);
      BlendColor:(X:1;Y:1;Z:1);Roughness:0.97;Metallic:0;ZIndex:0;
      SetFolder:'';ShaderClass:nil;Grasses:((Kind:6;Frequency:1.0))),
    { 1 meadow } (Name:'grass';TexturePath:'procedural-grass/meadow-top.png';
      NormalPath:'';MaskPath:'';UVScale:4;FallbackColor:(X:0.30;Y:0.45;Z:0.20);
      BlendColor:(X:1;Y:1;Z:1);Roughness:0.97;Metallic:0;ZIndex:1;
      SetFolder:'';ShaderClass:nil;Grasses:((Kind:0;Frequency:1.0))),
    { 2 woodland and scrub undergrowth }
                         (Name:'forest_floor'; TexturePath:'procedural-grass/broadleaf-top.png';
                          NormalPath:''; MaskPath:'';
                          UVScale:4; FallbackColor:(X:0.25; Y:0.38; Z:0.18);
                          BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.98; Metallic:0.0; ZIndex:10;
                          SetFolder:''; ShaderClass:nil;
                          Grasses:((Kind:1;Frequency:1.0))),
    { 3  sand           } (Name:'sand';            TexturePath:'sand_diffuse.png';
                            NormalPath:'sand_normal.png';
                            MaskPath:'sand_mask.png';
                            UVScale:12; FallbackColor:(X:0.85; Y:0.80; Z:0.60);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.98; Metallic:0.0; ZIndex: 2),
    { 4  soil           } (Name:'soil';            TexturePath:'soil_diffuse.png';
                            NormalPath:'soil_normal.png';
                            MaskPath:'soil_mask.png';
                            UVScale:25; FallbackColor:(X:0.45; Y:0.32; Z:0.22);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.97; Metallic:0.0; ZIndex: 6;
                            SetFolder:''; ShaderClass:nil; Grasses:nil;
                            TexRandom:(BlockTiles:4.0; Shift:0.5; Rotate:0.5)),
    { 5  farmland0      } (Name:'farmland0';       TexturePath:'farmland0_diffuse.png';
                            NormalPath:'farmland0_normal.png';
                            MaskPath:'farmland_mask.png';
                            UVScale:50; FallbackColor:(X:0.65; Y:0.58; Z:0.35);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.96; Metallic:0.0; ZIndex: 7),
    { 6  farmland1      } (Name:'farmland1';       TexturePath:'farmland1_diffuse.png';
                            NormalPath:'farmland1_normal.png';
                            MaskPath:'farmland_mask.png';
                            UVScale:50; FallbackColor:(X:0.60; Y:0.50; Z:0.30);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.96; Metallic:0.0; ZIndex: 7),
    { 7  farmland2      } (Name:'farmland2';       TexturePath:'farmland2_diffuse.png';
                            NormalPath:'farmland2_normal.png';
                            MaskPath:'farmland_mask.png';
                            UVScale:50; FallbackColor:(X:0.55; Y:0.45; Z:0.25);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.96; Metallic:0.0; ZIndex: 7),
    { 8  manicured grass} (Name:'manic_grass';     TexturePath:'procedural-grass/lawn-top.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:4; FallbackColor:(X:0.45; Y:0.65; Z:0.35);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.97; Metallic:0.0; ZIndex: 4;
                            SetFolder:''; ShaderClass:nil;
                            Grasses:((Kind:4;Frequency:1.0))),
    { 9  garden         } (Name:'garden';          TexturePath:'procedural-grass/pink-flowers-top.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:4; FallbackColor:(X:0.40; Y:0.60; Z:0.30);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.97; Metallic:0.0; ZIndex: 5;
                            SetFolder:''; ShaderClass:nil;
                            Grasses:((Kind:7;Frequency:1.0))),
    {10  rock           } (Name:'rock';            TexturePath:'rock_diffuse.png';
                            NormalPath:'rock_normal.png';
                            MaskPath:'rock_mask.png';
                            UVScale:32; FallbackColor:(X:0.55; Y:0.52; Z:0.48);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.85; Metallic:0.0; ZIndex: 3),
    {11  gravel         } (Name:'gravel';          TexturePath:'gravel_diffuse.png';
                            NormalPath:'gravel_normal.png';
                            MaskPath:'gravel_mask.png';
                            UVScale:8;  FallbackColor:(X:0.60; Y:0.58; Z:0.55);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.90; Metallic:0.0; ZIndex: 15),
    {12  pavement_area  } (Name:'pavement_area';   TexturePath:'pavement_diffuse.png';
                            NormalPath:'pavement_normal.png';
                            MaskPath:'pavement_mask.png';
                            UVScale:10; FallbackColor:(X:0.70; Y:0.70; Z:0.70);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.88; Metallic:0.0; ZIndex: 18),
    {13  asphalt_area   } (Name:'asphalt_area';    TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:20; FallbackColor:(X:0.25; Y:0.25; Z:0.25);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.85; Metallic:0.0; ZIndex: 24),
    {14  cobblestone    } (Name:'cobblestone';     TexturePath:'cobblestone_diffuse.png';
                            NormalPath:'cobblestone_normal.png';
                            MaskPath:'';
                            UVScale:6;  FallbackColor:(X:0.50; Y:0.48; Z:0.45);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.87; Metallic:0.0; ZIndex: 26),
    { Short sports turf is in the surface atlas, including its chalk lines.
      The grass canopy is opaque at intermediate LODs, even with no visible
      blades. It must not be generated for a marked or generic pitch. }
    {15  pitch_generic  } (Name:'pitch_generic';   TexturePath:'pitch_generic_diffuse.png';
                            NormalPath:'pitch_generic_normal.png';
                            MaskPath:'';
                            UVScale:30; FallbackColor:(X:0.55; Y:0.50; Z:0.40);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.92; Metallic:0.0; ZIndex: 9),
    {16  pitch_football } (Name:'pitch_football';  TexturePath:'football_pitch_diffuse.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.30; Y:0.55; Z:0.30);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.95; Metallic:0.0; ZIndex: 9),
    {17  pitch_basket   } (Name:'pitch_basket';    TexturePath:'basketball_pitch_diffuse.png';
                            NormalPath:'basketball_pitch_normal.png';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.70; Y:0.50; Z:0.30);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.90; Metallic:0.0; ZIndex: 9),
    {18  pitch_tennis   } (Name:'pitch_tennis';    TexturePath:'tennis_pitch_diffuse.png';
                            NormalPath:'tennis_pitch_normal.png';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.40; Y:0.60; Z:0.40);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.92; Metallic:0.0; ZIndex: 9),
    {19  helipad        } (Name:'helipad';         TexturePath:'helipad_diffuse.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.40; Y:0.40; Z:0.40);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.75; Metallic:0.1; ZIndex: 29),
    {20  water          } (Name:'water';           TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.15; Y:0.30; Z:0.45);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.05; Metallic:0.0; ZIndex: 8;
                            SetFolder:'';
                            ShaderClass: TWaterCompositeShader),
    {21  construction   } (Name:'construction';    TexturePath:'soil_diffuse.png';
                            NormalPath:'soil_normal.png';
                            MaskPath:'soil_mask.png';
                            UVScale:25; FallbackColor:(X:0.55; Y:0.50; Z:0.45);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.97; Metallic:0.0; ZIndex: 6),
    {22  sandy_soil     } (Name:'sandy_soil';      TexturePath:'sandy_soil_diffuse.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:15; FallbackColor:(X:0.62; Y:0.55; Z:0.38);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.95; Metallic:0.0; ZIndex: 10),
    {23  road sand      } (Name:'road_sand';       TexturePath:'sand_road_diffuse.png';
                            NormalPath:'sand_road_normal.png';
                            MaskPath:'sand_road_mask.png';
                            UVScale:4;  FallbackColor:(X:0.85; Y:0.75; Z:0.55);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.97; Metallic:0.0; ZIndex: 14),

    {24  road major     } (Name:'road_major';      TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:8;  FallbackColor:(X:0.20; Y:0.20; Z:0.22);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.78; Metallic:0.0; ZIndex: 20;
                            SetFolder:''),
    {25  road secondary } (Name:'road_secondary';  TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:8;  FallbackColor:(X:0.22; Y:0.22; Z:0.24);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.80; Metallic:0.0; ZIndex: 20;
                            SetFolder:''),
    {26  road minor     } (Name:'road_minor';      TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.25; Y:0.25; Z:0.27);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.83; Metallic:0.0; ZIndex: 20;
                            SetFolder:''),
    {27  road service   } (Name:'road_service';    TexturePath:'';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:1;  FallbackColor:(X:0.28; Y:0.28; Z:0.30);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.85; Metallic:0.0; ZIndex: 20;
                            SetFolder:''),
    {28  road footway   } (Name:'road_footway';    TexturePath:'pavement_diffuse.png';
                            NormalPath:'pavement_normal.png';
                            MaskPath:'pavement_mask.png';
                            UVScale:4;  FallbackColor:(X:0.65; Y:0.65; Z:0.65);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.88; Metallic:0.0; ZIndex: 17; SetFolder:''),
    {29  road cycleway  } (Name:'road_cycleway';   TexturePath:'cycleway_diffuse.png';
                            NormalPath:'';
                            MaskPath:'';
                            UVScale:4;  FallbackColor:(X:0.30; Y:0.30; Z:0.40);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.84; Metallic:0.0; ZIndex: 19),
    {30  road railway   } (Name:'road_railway';    TexturePath:'railway_diffuse.png';
                            NormalPath:'railway_normal.png';
                            MaskPath:'railway_mask.png';
                            UVScale:4;  FallbackColor:(X:0.30; Y:0.25; Z:0.20);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.65; Metallic:0.5; ZIndex: 11),
    {31  road dirt      } (Name:'road_dirt';       TexturePath:'dirt_road_diffuse.png';
                            NormalPath:'dirt_road_normal.png';
                            MaskPath:'dirt_road_mask.png';
                            UVScale:4;  FallbackColor:(X:0.45; Y:0.35; Z:0.25);
                            BlendColor:(X:1.0; Y:1.0; Z:1.0); Roughness:0.95; Metallic:0.0; ZIndex: 13)
  );
  {$WARN 3177 ON}

  { TLanduseKind → MaterialId. Mirrors the AddSurfaceShape calls in
    Osm3dSceneAssembler.Assemble. }
  GROUND_MAT_FOR_LANDUSE: array[TLanduseKind] of TGroundMaterialId = (
    { lkNone            } GROUND_MAT_NONE,
    { lkForest          } GROUND_MAT_FOREST_FLOOR,
    { lkGrass           } GROUND_MAT_GRASS,
    { lkWater           } GROUND_MAT_WATER,
    { lkSand            } GROUND_MAT_SAND,
    { lkParking         } GROUND_MAT_ASPHALT,
    { lkConstruction    } GROUND_MAT_CONSTRUCTION,
    { lkFarmland0       } GROUND_MAT_FARMLAND0,
    { lkFarmland1       } GROUND_MAT_FARMLAND1,
    { lkFarmland2       } GROUND_MAT_FARMLAND2,
    { lkIndustrial      } GROUND_MAT_GRAVEL,
    { lkCemetery        } GROUND_MAT_MANIC_GRASS,
    { lkScrub           } GROUND_MAT_FOREST_FLOOR,
    { lkManicuredGrass  } GROUND_MAT_MANIC_GRASS,
    { lkGarden          } GROUND_MAT_GARDEN,
    { lkRock            } GROUND_MAT_ROCK,
    { lkGravel          } GROUND_MAT_GRAVEL,
    { lkPavementArea    } GROUND_MAT_PAVEMENT,
    { lkAsphaltArea     } GROUND_MAT_ASPHALT,
    { lkCobblestone     } GROUND_MAT_COBBLESTONE,
    { lkPitchGeneric    } GROUND_MAT_PITCH_GENERIC,
    { lkPitchFootball   } GROUND_MAT_PITCH_FOOT,
    { lkPitchBasketball } GROUND_MAT_PITCH_BASKET,
    { lkPitchTennis     } GROUND_MAT_PITCH_TENNIS,
    { lkHelipad         } GROUND_MAT_HELIPAD
  );

  { TRoadKind → MaterialId. Both rkDirtPath and rkSandPath use the dirt
    atlas slot for now — sand_road slot exists for future split. }
  GROUND_MAT_FOR_ROAD: array[TRoadKind] of TGroundMaterialId = (
    { rkNone      } GROUND_MAT_NONE,
    { rkMajor     } GROUND_MAT_ROAD_MAJOR,
    { rkSecondary } GROUND_MAT_ROAD_SECOND,
    { rkMinor     } GROUND_MAT_ROAD_MINOR,
    { rkService   } GROUND_MAT_ROAD_SERVICE,
    { rkFootway   } GROUND_MAT_ROAD_FOOTWAY,
    { rkCycleway  } GROUND_MAT_ROAD_CYCLEWAY,
    { rkRailway   } GROUND_MAT_ROAD_RAILWAY,
    { rkDirtPath  } GROUND_MAT_ROAD_DIRT,
    { rkSandPath  } GROUND_MAT_ROAD_SAND
  );

type
  { Atlas image is GridCols × TilePixels wide and GridRows × TilePixels
    tall. Material N → cell (col = N mod GridCols, row = N div GridCols).
    Shader receives GridCols/GridRows as uniforms.
    Псевдоним общего layout-записи базы атласов — состав полей прежний. }
  TGroundAtlasLayout = TAtlasLayout;

  { Texture node uses RepeatS/T = False — the shader tiles via fract(uv) within one cell.
    Subclass of TCompositeAtlasBase (cells/gutter/nodes/SaveToCache live in the base). Ground
    specifics here: UVScale/Roughness/Metallic/ZIndex LUTs from GROUND_MATERIALS, BlendColor baked
    into the diffuse cell (TintCellDiffuseRGB), and normal/mask auto-built before cache write. }
  TGroundAtlas = class(TCompositeAtlasBase)
  private
    FUVScales:   array[0..GROUND_MAT_COUNT - 1] of Single;
    FFillColors: array[0..GROUND_MAT_COUNT - 1] of TVector3;
    FRoughness:  array[0..GROUND_MAT_COUNT - 1] of Single;
    FMetallic:   array[0..GROUND_MAT_COUNT - 1] of Single;
    FZIndex:     array[0..GROUND_MAT_COUNT - 1] of Integer;
    FTexRandom:  array[0..GROUND_MAT_COUNT - 1] of TVector3;   { x=block y=shift z=rot }

    procedure FillCellSolid(MatId: TGroundMaterialId; const Color: TVector3);

    { Neutral tangent-space normal (128,128,255) → (0,0,1). }
    procedure FillNormalCellNeutral(MatId: TGroundMaterialId);

    { Multiply the RGB of one DIFFUSE atlas cell by C in place (alpha kept).
      No-op when C is (1,1,1). Diffuse atlas only — never the normal atlas. }
    procedure TintCellDiffuseRGB(MatId: TGroundMaterialId; const C: TVector3);

    { cgbookcase-set channel combiners (in-memory, no temp PNG). LoadSetRGBA: load as RGBA (nil if
      missing). BuildNormalHeightImage: flip DirectX->OpenGL green, pack Height into alpha (1.0 if
      none); nil if normal missing. BuildMaskSetImage: R=Roughness, G=const metallic, B=AO (1.0 if
      none), A=255; nil if both roughness and AO missing. Callers own and free the result. }
    function LoadSetRGBA(const APath: string): TRGBAlphaImage;
    { Flatten the same overhead bake used by the distant grass renderer onto
      its dark grass background in linear color. Ground must stay opaque. }
    function FillGrassTopCell(MatId: Integer; const APath: string): Boolean;
    { Return a NEW image rotated 90 deg clockwise (dims swapped); frees Src.
      On failure returns Src unchanged. }
    function Rotated90CW(Src: TRGBAlphaImage): TRGBAlphaImage;
    function BuildNormalHeightImage(const ANormalPath, AHeightPath: string): TRGBAlphaImage;
    function BuildMaskSetImage(const ARoughPath, AAOPath: string;
      AMetalByte: Byte): TRGBAlphaImage;
    { Dump a cgbookcase set's FindTextures resolution to the log: folder path,
      whether the folder exists, and each map path with file-exists status.
      Reveals naming/path mismatches and which maps (Height/AO) are absent. }
    procedure LogSetReport(AMatId: Integer; const AMatName, ASetFolder: string;
      const ASet: TPBRTextureSet; LogProc: TLogProc);
  protected
    function LogPrefix: string; override;
    function CacheFileName(Ch: TAtlasChannel): string; override;
    { Ground строит атлас сам (не через MaterialCount/MaterialInfo), поэтому
      и сигнатуру кэша считает по GROUND_MATERIALS. }
    function BuildSignature: string; override;
  public
    constructor Create(const ALayout: TGroundAtlasLayout); reintroduce;

    procedure BuildImage(LogProc: TLogProc = nil); override;
    procedure BuildNormalImage(LogProc: TLogProc = nil); override;
    procedure BuildMaskImage(LogProc: TLogProc = nil); override;

    { Write the built diffuse/normal/mask images to PNGs in ACacheDir, remember their file:// URLs,
      then FREE the in-memory images. Call after BuildImage; missing normal/mask channels are
      auto-built first. The PNGs become the source of truth (CGE's URL texture cache dedups nodes
      built from them) so compositing is amortised and ~64 MB RAM is reclaimed. Returns False on save
      failure (URLs stay empty, in-memory images kept, so the CreateTextureNode fallback still works). }
    function SaveToCache(const ACacheDir: string;
      LogProc: TLogProc = nil): Boolean; override;

    function UVScale(MatId: TGroundMaterialId): Single; inline;
    function FallbackColor(MatId: TGroundMaterialId): TVector3; inline;
    function Roughness(MatId: TGroundMaterialId): Single; inline;
    function Metallic(MatId: TGroundMaterialId): Single; inline;
    function ZIndex(MatId: TGroundMaterialId): Integer; inline;
    function TexRandom(MatId: TGroundMaterialId): TVector3; inline;
  end;

{ 8 cols × 4 rows × 512 px = 4096×2048 atlas. 8 cols matches
  GROUND_MAT_COUNT=32 so ids land predictably (row 0 base landuse,
  row 1 farmland/pavement, row 2 pitches/extras, row 3 roads). }
function DefaultGroundAtlasLayout: TGroundAtlasLayout;

type
  TMaterialIdArray   = array of TGroundMaterialId;

  { Shared (position+normal) vertex pool with INEXACT (proximity) welding
    via a spatial hash grid. Add() returns the index of an existing entry
    within tolerance, else appends a new one. Position and normal are
    material-independent, so a road-edge and a ground-edge vertex at the
    same point collapse to ONE pool entry — moving that entry moves both,
    which is what makes road leveling auto-follow with no seam. Plain
    integer arrays only (no generics). }
  TPoolVertex = record
    Position: TVector3;
    Normal:   TVector3;
  end;
  TPoolVertexArray = array of TPoolVertex;

  TVertexPool = class
  private
    FEntries:   TPoolVertexArray;
    FCount:     Integer;
    FPosEpsSq:  Single;
    FPosEps:    Single;          { weld radius (cell is a multiple of this) }
    FNrmMinDot: Single;
    FInvCell:   Single;          { 1/cell; cell = PosEps * POOL_CELL_MULT (>= eps),
                                   so the eps-box usually lands in one cell and the
                                   neighbour search shrinks from 27 to ~1-3 cells }
    { int-путь: точная карта решётки key=(latX<<32|latZ) -> индекс пула.
      Позиции int-карва канонические (кратные 1/64 м, Y=0 до drape) —
      целочисленный probe вместо eps-бокса с дистанциями. Ленивая
      инициализация первым AddLat; обычный Add продолжает работать. }
    FLatHead:   array of Integer;
    FLatNext:   array of Integer;
    FLatKey:    array of Int64;
    FLatMask:   Integer;
    FLatCount:  Integer;         { only AddLat entries, not ordinary Add vertices }
    FMask:      Integer;         { FBuckets-1, FBuckets — power of two }
    FHashHead:  array of Integer;
    FChainNext: array of Integer;
    FSpatialDirty: Boolean;
    function BucketOf(cx, cy, cz: Integer): Integer;
    procedure RebuildSpatialHash(ABuckets: Integer);
    procedure EnsureSpatialHash;
    procedure Rehash;   { double bucket count + re-link when load high }
  public
    constructor Create(APosEps: Single = 1e-3; ANrmMinDot: Single = 0.999;
                       AExpectedCount: Integer = 1 shl 16);
    function Add(const Pos, Nrm: TVector3): Integer;
    function AddLat(const Pos, Nrm: TVector3; AKey: Int64): Integer;
    property Count: Integer read FCount;
    { Direct access to the entry array for hot read loops (node build);
      valid for indices [0..Count-1]. }
    property Entries: TPoolVertexArray read FEntries;
    { Raw bulk-append of Other's entries (no hashing/dedup) — used to concat
      independently-welded sub-pools. Returns the index offset (old Count) to
      add to Other's pool indices. Spatial hashing is rebuilt lazily if a
      later geometry stage calls Add/AddLat after concatenation or leveling. }
    function AbsorbRaw(Other: TVertexPool): Integer;
    function PositionOf(I: Integer): TVector3; inline;
    function NormalOf(I: Integer): TVector3; inline;
    procedure SetPosition(I: Integer; const P: TVector3); inline;  { for leveling }
    procedure SetNormal(I: Integer; const N: TVector3); inline;
  end;

  { A composite vertex: an index into the shared pool plus the
    material-dependent attributes (UV, OsmId). matId rides the parallel
    FMaterialIds. No position/normal here — they live in the pool. }
  TCompositeVertex = record
    PoolIdx: Integer;
    UV:      TVector2;
    OsmId:   Int64;
  end;
  TCompositeVertexArray = array of TCompositeVertex;
  TTriTileKeyArray = array of Int64;

  { Merged pooled mesh + parallel materialId array.
    All 3 vertices of any triangle share the same matId (never mixed
    inside a triangle), so the FS recovers the exact int via
    floor(materialId + 0.5). Position/normal are shared through FPool;
    use the accessors (PositionOf/NormalOf) — there is no inline vertex. }
  { Signed metres from the vegetation side of the actual shoulder.
    Parallel to the original mesh vertices, tile preparation lifetime only. }
  TVergeDistances = array of Single;
  { Triangle masks belong only to the transient mesh in the tile worker.
    Bits 0..2 are the AB/BC/CA edges touching an unpaved footway.
    Bits 3..5 are the same three edges touching water. }
  TGrassEdgeMasks = array of Byte;
  TGrassMargins = record
    Distances: TVergeDistances;
    GrassEdges: TGrassEdgeMasks;
  end;
  TTileVerges = array of TGrassMargins;
  { Worker-side footprint of a solid landing above the terrain. Units are
    metres, relative to the tile. The two axes include their full lengths. }
  TEntryPad = record
    Origin, Across, Along:TVector3;
  end;
  TEntryPads = array of TEntryPad;

  TGroundCompositeMesh = class
  private
    FPool:        TVertexPool;            { shared (position, normal) }
    FVerts:       TCompositeVertexArray;  { (PoolIdx, UV, OsmId) }
    FVertCount:   Integer;
    FMaterialIds: TMaterialIdArray;       { parallel to FVerts }
    FIndices:     TMeshIndexArray;        { -> FVerts }
    FIndexCount:  Integer;
    FTriTileKeys: TTriTileKeyArray;        { per-triangle packed tile key (TX<<32|TY) }
  public
    { Non-serialized tile preparation data, indexed by original pool vertex.
      Keep the contact when geometry simplification removes a collinear ring. }
    CurbFoot: array of Boolean;
    { ANrmMinDot controls vertex welding: -1.0 = position-only (default;
      ground height-field — coincident road/terrain verts share one entry).
      Pass a value near 1.0 (e.g. 0.999) for hard-surface meshes like
      buildings so coincident verts with DIFFERENT normals (perpendicular
      walls at a corner, wall/roof at the eaves) stay separate and keep
      their hard edges. }
    constructor Create(const AName: string = 'ground_composite';
                       ANrmMinDot: Single = -1.0);
    destructor Destroy; override;

    { Pool + per-composite-vertex streams. After Finalize the arrays are
      trimmed to exact length, so consumers iterate [0..VertexCount-1] /
      [0..TriangleCount*3-1]. }
    property Pool:        TVertexPool          read FPool;
    { точная int-склейка пула после конката параллельных полос weld:
      дубли позиций решётки (вершины на стыках полос, попавшие в оба
      пер-полосных пула) сводятся к первому вхождению переписыванием
      PoolIdx у композитных вершин. Осиротевшие записи пула остаются
      (безвредны: далее индексируются только живые). O(pool + verts). }
    procedure WeldPoolExactLat;
    property Verts:       TCompositeVertexArray read FVerts;
    property MaterialIds: TMaterialIdArray      read FMaterialIds;
    property Indices:     TMeshIndexArray       read FIndices;
    { Per-triangle tile key (TX high 32, TY low), parallel to the triangles.
      Filled by the carve via the builder's Append; preserved by SetTriangle
      (in-place re-fan) and inherited by the T-junction AppendTriangle pieces.
      -1 = untagged. The scene tiler bins by this — no re-projection. }
    property TriTileKeys: TTriTileKeyArray       read FTriTileKeys;
    { Resolve only paired slivers between two unpaved road surfaces. When
      rebuilding a cache tile, keep its CPU contact source in sync by index. }
    function LevelDirtJoins(ContactMesh:TMesh=nil):Integer;
    { Protect road heights at shared path corners and settle paired ground slivers. }
    function LevelPathCorners(ContactMesh:TMesh=nil):Integer;
    function RepairPathUV(ContactMesh:TMesh=nil):Integer;
    function RecoverClampedRoadCells:Integer;
    function TriTileKeyOf(ATri: Integer): Int64; inline;

    function VertexCount:   Integer; inline;
    function TriangleCount: Integer; inline;

    { Per-composite-vertex accessors (resolve position/normal via the pool). }
    function PositionOf(I: Integer): TVector3; inline;
    function NormalOf(I: Integer): TVector3; inline;
    function UVOf(I: Integer): TVector2; inline;
    function OsmIdOf(I: Integer): Int64; inline;
    function MatIdOf(I: Integer): TGroundMaterialId; inline;

    { Low-level append for TSceneTiler when slicing into spatial tiles.
      AppendVertex pools (pos,normal) then appends a composite vertex.
      Sequence: ReserveForSlice -> AppendVertex/AppendTriangle -> TrimArrays. }
    procedure ReserveForSlice(AVertCount, ATriCount: Integer);
    { After levelling, weld only vertices that also agree in normal. }
    procedure BeginSurfaceDetails;
    procedure ReserveDetail(ExtraVertices,ExtraTris,ExtraPool:Integer);
    function  AddCompVert(APoolIdx: Integer; const AUV: TVector2;
                AOsmId: Int64; AMatId: TGroundMaterialId): Integer;
    function  AppendVertex(const V: TMeshVertex;
                AMatId: TGroundMaterialId): Integer;
    procedure AppendTriangle(I0, I1, I2: Integer; ATileKey: Int64 = -1); inline;
    { Удалить треугольники по маске (False = выкинуть): уплотняет индексы
      и per-triangle ключи; вершины не трогает (осиротевшие безвредны).
      Хирургия порталов туннелей (Osm3dGeomTunnels). }
    procedure KeepTriangles(const AKeep: array of Boolean);
    { Overwrite an existing triangle's three vertex indices (T-junction fix
      re-triangulates a triangle in place, then appends the extra pieces). }
    procedure SetTriangle(ATri, I0, I1, I2: Integer); inline;
    { Fold pool indices together (boundary stitch): every compVert's PoolIdx is
      replaced by ARemap[PoolIdx]. ARemap must be one-level (ARemap[ARemap[i]] =
      ARemap[i]) and must never map the two verts of any triangle to the same
      index (else that triangle degenerates). }
    procedure RemapPoolIndices(const ARemap: array of Integer);

    { Raw concat: append Src's pool entries, composite verts and triangles
      into self with the proper index offsets, WITHOUT re-welding. Used to
      merge per-strip sub-composites built in parallel. Cross-strip coincident
      positions stay unwelded here and are closed later by StitchBoundaryGaps. }
    procedure AppendRawComposite(Src: TGroundCompositeMesh);
    { Empty destination, known totals of the parallel build strips.
      Reserve only raw storage, without a redundant weld hash table. }
    procedure ReserveForRawMerge(AVertCount,ATriCount,APoolCount:Integer);

    procedure TrimArrays;
  end;

  { Builder collects (mesh, matId) and finalises a composite.
    Usage:
      B := TGroundCompositeBuilder.Create;
      B.LogProc := MyLogger;  // optional, per-Append diagnostic
      try
        B.Append(LanduseMesh, GROUND_MAT_GRASS, []);
        B.Append(RoadMajorMesh, GROUND_MAT_ROAD_MAJOR, []);
        Composite := B.Finalize;
      finally
        B.Free;
      end; }
  TGroundCompositeBuilder = class
  private
    FComposite: TGroundCompositeMesh;
    FFinalized: Boolean;
    FLogProc:   TLogProc;

    FAppendedMeshes: Integer;
    FAppendedVerts:  Integer;
    FAppendedTris:   Integer;

    { compVert dedup: merges verts identical in (poolIdx, uv, osmid, matId)
      so within-material coincidence collapses; cross-material verts share a
      pool position but stay separate compVerts (different matId/uv). }
    FVHashHead:  array of Integer;
    FVChainNext: array of Integer;   { parallel to FComposite.FVerts }
    FVMask:      Integer;
    function VertDedup(APoolIdx: Integer; const AUV: TVector2;
               AOsmId: Int64; AMatId: TGroundMaterialId): Integer;
  public
    { ANrmMinDot forwarded to the composite mesh's vertex pool (see
      TGroundCompositeMesh.Create). -1.0 = position-only weld (ground);
      ~0.999 for hard-surface meshes (buildings). }
    constructor Create(const AName: string = 'ground_composite';
                       ANrmMinDot: Single = -1.0);
    destructor Destroy; override;

    { Per-Append diagnostic. Default nil = no per-Append log; the
      Finalize summary is independent (one-shot LogProc parameter). }
    property LogProc: TLogProc read FLogProc write FLogProc;

    { Source is not modified or freed. No-op on nil / empty. }
    { 2-arg: untagged append (buildings/fences — no per-triangle tile key). }
    procedure Append(Source: TMesh; MaterialId: TGroundMaterialId); overload;
    { 3-arg: carve append — ASrcTriKeys[i] is triangle i's packed tile key
      (len must equal Source.TriangleCount, else treated as untagged). }
    procedure Append(Source: TMesh; MaterialId: TGroundMaterialId;
                     const ASrcTriKeys: array of Int64); overload;
    { Per-vertex overrides resolve mixed-material source batches before weld. }
    procedure Append(Source:TMesh; MaterialId:TGroundMaterialId;
                     const ASrcTriKeys:array of Int64;const Overrides:TMaterialIdArray); overload;

    { Strip-filtered append for the parallel weld: welds only the triangles
      whose centroid Z falls in [zLo, zHi), lazily welding just the vertices
      those triangles use. Each strip gets its own builder (own pool), so this
      runs on a worker thread with no shared mutable state. }
    procedure AppendStrip(Source: TMesh; MaterialId: TGroundMaterialId;
                          const ASrcTriKeys: array of Int64;
                          zLo, zHi: Single);
    { int-путь: пул через точную int-карту решётки (AddLat) вместо
      eps-бокса — позиции карва канонические. Остальная механика
      (VertDedup, ключи тайлов) прежняя. }
    procedure AppendStripInt(Source: TMesh;
      MaterialId: TGroundMaterialId; const ASrcTriKeys: array of Int64;
      zLo, zHi: Single);

    { Transfers composite ownership to caller. After this the builder
      is exhausted — further Append raises. ALogProc is one-shot summary,
      independent of the LogProc property. }
    function Finalize(ALogProc: TLogProc = nil): TGroundCompositeMesh;

    property AppendedMeshes: Integer read FAppendedMeshes;
    property AppendedVerts:  Integer read FAppendedVerts;
    property AppendedTris:   Integer read FAppendedTris;
  end;


{ Vertex/fragment effect — port of streets-gl. Тела в implementation:
  генерируются в рантайме, т.к. U_GROUND_MAT_COUNT подставляется из
  константы GROUND_MAT_COUNT через IntToStr (не может остаться const-строкой). }
function GROUND_COMPOSITE_VS: string;
function GROUND_COMPOSITE_FS: string;

const


  { Shadow-mask overlay
 A lightweight SECOND effect layered on the composite appearance (the
 shared ground effect renders the lit material first, untouched). Its
 plug darkens the already-lit colour where the top-down coverage mask
 says shadow — transparent (operates on the real material), single
 (mask is a union), terrain-following (sampled at the fragment XZ). }
  { GLES packs both vertex effects into a single translation unit.
    Desktop GL can compile each effect separately. Each unit must see
    the origin before its first use, exactly once, in either plug order. }
  GROUND_ORIGIN_VS =
    '#ifndef RZ_GROUND_ORIGIN_VS' + #10 +
    '#define RZ_GROUND_ORIGIN_VS' + #10 +
    'uniform vec3 gc_ground_origin;' + #10 +
    '#endif' + #10;

  SHADOW_MASK_VS =
    GROUND_ORIGIN_VS +
    'varying vec3 vSMPos;' + #10 +
    'void PLUG_vertex_object_space(' + #10 +
    '  const in vec4 vertex_object, const in vec3 normal_object)' + #10 +
    '{' + #10 +
    '    vSMPos = vertex_object.xyz + gc_ground_origin;' + #10 +
    '}' + #10;

  { TREE mask unpack -- injected into SHADOW_MASK_FS at @TREE_UNPACK@ by
    BuildShadowMaskEffect per ShadowMaskBitsTree. Returns the DARKNESS channel;
    the sway-weight channel is baked in the mask and read by the wind pass. }
  TREE_UNPACK_R4x2 =
    '/* R4x2: 1 byte/texel, darkness = low nibble, sway = high nibble. */' + #10 +
    'float gc_unpackMaskTree(ivec2 L) {' + #10 +
    '    int lr = int(gc_shadow_texels);' + #10 +
    '    ivec2 c = clamp(L, ivec2(0), ivec2(lr - 1));' + #10 +
    '    int li = c.y * lr + c.x;' + #10 +
    '    int td = int(gc_shadow_texdim_tree);' + #10 +
    '    ivec2 bc = ivec2(li - (li / td) * td, li / td);' + #10 +
    '    int b = int(texelFetch(gc_shadow_mask_tree, bc, 0).r * 255.0 + 0.5);' + #10 +
    '    int dark = b - (b / 16) * 16;' + #10 +
    '    return float(dark) / 15.0;' + #10 +
    '}' + #10 +
    '/* sway-weight = high nibble */' + #10 +
    'float gc_unpackTreeMoti(ivec2 L) {' + #10 +
    '    int lr = int(gc_shadow_texels);' + #10 +
    '    ivec2 c = clamp(L, ivec2(0), ivec2(lr - 1));' + #10 +
    '    int li = c.y * lr + c.x;' + #10 +
    '    int td = int(gc_shadow_texdim_tree);' + #10 +
    '    ivec2 bc = ivec2(li - (li / td) * td, li / td);' + #10 +
    '    int b = int(texelFetch(gc_shadow_mask_tree, bc, 0).r * 255.0 + 0.5);' + #10 +
    '    return float(b / 16) / 15.0;' + #10 +
    '}';
  TREE_UNPACK_R8x2 =
    '/* R8x2: 2 bytes/texel, darkness byte at 2*li, sway byte at 2*li+1. */' + #10 +
    'float gc_unpackMaskTree(ivec2 L) {' + #10 +
    '    int lr = int(gc_shadow_texels);' + #10 +
    '    ivec2 c = clamp(L, ivec2(0), ivec2(lr - 1));' + #10 +
    '    int li = c.y * lr + c.x;' + #10 +
    '    int td = int(gc_shadow_texdim_tree);' + #10 +
    '    ivec2 bc = ivec2(li - (li / td) * td, li / td);' + #10 +
    '    return texelFetch(gc_shadow_mask_tree, bc, 0).r;' + #10 +
    '}' + #10 +
    '/* sway-weight = byte at 2*li+1 */' + #10 +
    'float gc_unpackTreeMoti(ivec2 L) {' + #10 +
    '    int lr = int(gc_shadow_texels);' + #10 +
    '    ivec2 c = clamp(L, ivec2(0), ivec2(lr - 1));' + #10 +
    '    int li = c.y * lr + c.x;' + #10 +
    '    int td = int(gc_shadow_texdim_tree);' + #10 +
    '    ivec2 bc = ivec2(li - (li / td) * td, li / td);' + #10 +
    '    return texelFetch(gc_shadow_mask_tree, bc, 0).a;' + #10 +
    '}';

  SHADOW_MASK_FS =
    'void gc_setStaticShadow(float coverage);' + #10 +
    'float gc_staticShadowWeight();' + #10 +
    'uniform sampler2D gc_shadow_mask;' + #10 +
    'uniform vec2      gc_shadow_origin;' + #10 +
    'uniform vec2      gc_shadow_size;' + #10 +
    'uniform float     gc_shadow_texels;' + #10 +
    'uniform float     gc_shadow_texdim;' + #10 +
    'uniform sampler2D gc_shadow_mask_tree;' + #10 +
    'uniform float     gc_shadow_texdim_tree;' + #10 +
    'varying vec3      vSMPos;' + #10 +
    { BuildShadowMaskEffect injects the shared wind direction and time
      plus a prototype. The ground material defines windBend. }
    '@WIND_FUNCS@' + #10 +
    '/* leaf-flutter noise -- same n2 as the canopy shader */' + #10 +
    'float n2w(vec2 p) { return 0.5*sin(p.x*1.7 + p.y*2.3) + 0.5*sin(p.x*3.1 - p.y*1.3); }' + #10 +
    '/* shadow-wind tunables in world metres (mirror canopy BOIL/LEAN, m-scaled) */' + #10 +
    'const float WIND_SH_BOIL = 0.6;' + #10 +
    'const float WIND_SH_LEAN = 1.5;' + #10 +
    'const float WIND_SH_FREQ = 0.3;' + #10 +
    '/* Unpack one LOGICAL texel of the packed coverage mask. Row-packed:' + #10 +
    '   @N@ texels/byte along X, @BITS@ bits each; @LEVELS@ levels, max @MAXVAL@.' + #10 +
    '   Constants baked at build time (BuildShadowMaskEffect) -> no branches.' + #10 +
    '   texelFetch reads the raw byte (needs a LINEAR R8 mask, not sRGB). */' + #10 +
    'float gc_unpackMask(ivec2 L) {' + #10 +
    '    int lr = int(gc_shadow_texels);' + #10 +
    '    ivec2 c = clamp(L, ivec2(0), ivec2(lr - 1));' + #10 +
    '    int li = c.y * lr + c.x;' + #10 +
    '    int bi = li / @N@;' + #10 +
    '    int sub = li - bi * @N@;' + #10 +
    '    int td = int(gc_shadow_texdim);' + #10 +
    '    ivec2 bc = ivec2(bi - (bi / td) * td, bi / td);' + #10 +
    '    int pmByte = int(texelFetch(gc_shadow_mask, bc, 0).r * 255.0 + 0.5);' + #10 +
    '    int divisor = int(pow(2.0, float(sub * @BITS@)) + 0.5);' + #10 +
    '    int shifted = pmByte / divisor;' + #10 +
    '    int val = shifted - (shifted / @LEVELS@) * @LEVELS@;' + #10 +
    '    return float(val) / @MAXVAL@.0;' + #10 +
    '}' + #10 +
    '@TREE_UNPACK@' + #10 +
    'void PLUG_main_texture_apply(' + #10 +
    '  inout vec4 fragment_color, const in vec3 normal)' + #10 +
    '{' + #10 +
    '    if (gc_staticShadowWeight() <= 0.0) return;' + #10 +
    '    vec2 uv = (vSMPos.xz - gc_shadow_origin) / gc_shadow_size;' + #10 +
    '    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) return;' + #10 +
    '    /* TWO masks: buildings (crisp straight AA) + trees (soft rounded AA),' + #10 +
    '       unioned. Each samples its own texture via its own unpack. */' + #10 +
    '    float _ts = max(gc_shadow_texels, 1.0);' + #10 +
    '    /* ---- BUILDINGS: 3x3 Sobel plane fit -> straight edges ---- */' + #10 +
    '    vec2  _t  = uv * _ts;' + #10 +
    '    ivec2 _c  = ivec2(floor(_t));' + #10 +
    '    float _n0 = gc_unpackMask(_c + ivec2(-1,-1));' + #10 +
    '    float _n1 = gc_unpackMask(_c + ivec2( 0,-1));' + #10 +
    '    float _n2 = gc_unpackMask(_c + ivec2( 1,-1));' + #10 +
    '    float _n3 = gc_unpackMask(_c + ivec2(-1, 0));' + #10 +
    '    float _n4 = gc_unpackMask(_c + ivec2( 0, 0));' + #10 +
    '    float _n5 = gc_unpackMask(_c + ivec2( 1, 0));' + #10 +
    '    float _n6 = gc_unpackMask(_c + ivec2(-1, 1));' + #10 +
    '    float _n7 = gc_unpackMask(_c + ivec2( 0, 1));' + #10 +
    '    float _n8 = gc_unpackMask(_c + ivec2( 1, 1));' + #10 +
    '    float _gx = ((_n2 + 2.0*_n5 + _n8) - (_n0 + 2.0*_n3 + _n6)) * 0.125;' + #10 +
    '    float _gy = ((_n6 + 2.0*_n7 + _n8) - (_n0 + 2.0*_n1 + _n2)) * 0.125;' + #10 +
    '    vec2  _o  = _t - (vec2(_c) + 0.5);' + #10 +
    '    float _vp = _n4 + _gx * _o.x + _gy * _o.y;' + #10 +
    '    float _gm  = max(length(vec2(_gx, _gy)), 1e-5);' + #10 +
    '    float _tpp = max(length(fwidth(_t)), 1e-5);' + #10 +
    '    /* soft plane-fit coverage keeps the length gradient (255->102 -> not a solid' + #10 +
    '       block); crisp silhouette via analytic AA on the LOW outer contour (0.12) only,' + #10 +
    '       so the gentle interior fade is preserved, not thresholded. */' + #10 +
    '    float sB = clamp(_vp, 0.0, 1.0) * smoothstep(-0.7, 0.7, ((_vp - 0.12) / _gm) / _tpp);' + #10 +
    '    /* ---- TREES: wind-warped soft coverage (mirrors the canopy UV sway) ---- */' + #10 +
    '    float _moti = clamp(gc_unpackTreeMoti(ivec2(floor(uv * _ts))), 0.0, 1.0);' + #10 +
    '    _moti = sqrt(_moti);   /* medium strength = geometric mean of swayW..1 */' + #10 +
    '    float _resp = windBend(vSMPos.xz);' + #10 +
    '    vec2  _flow = vec2(n2w(vSMPos.xz * WIND_SH_FREQ + vec2( uWindTime*1.7,  uWindTime*1.1)),' + #10 +
    '                       n2w(vSMPos.xz * WIND_SH_FREQ + vec2(-uWindTime*1.3,  uWindTime*1.9)));' + #10 +
    '    /* per-fragment flutter (high-freq -> trees decorrelate, no giant-shadow sync)' + #10 +
    '       + small directional lean. Metres, scaled by resp*sway. */' + #10 +
    '    vec2  _shiftM = (_flow * WIND_SH_BOIL + uWindDir * WIND_SH_LEAN) * (_resp * _moti);' + #10 +
    '    vec2  _wuv = uv + _shiftM / gc_shadow_size;' + #10 +
    '    vec2  _tt = _wuv * _ts - 0.5;' + #10 +
    '    vec2  _fl = floor(_tt);' + #10 +
    '    vec2  _fr = _tt - _fl;' + #10 +
    '    _fr = _fr * _fr * (3.0 - 2.0 * _fr);' + #10 +
    '    ivec2 _tb = ivec2(_fl);' + #10 +
    '    float _r00 = gc_unpackMaskTree(_tb);' + #10 +
    '    float _r10 = gc_unpackMaskTree(_tb + ivec2(1, 0));' + #10 +
    '    float _r01 = gc_unpackMaskTree(_tb + ivec2(0, 1));' + #10 +
    '    float _r11 = gc_unpackMaskTree(_tb + ivec2(1, 1));' + #10 +
    '    float _vt = clamp(mix(mix(_r00, _r10, _fr.x), mix(_r01, _r11, _fr.x), _fr.y), 0.0, 1.0);' + #10 +
    '    /* SOFT coverage direct -> full gradient kept. Darkness now = leaf alpha, so the' + #10 +
    '       interior is itself dappled/gradual (not a flat blob); edge fades via the blur.' + #10 +
    '       Rounded from the bilinear contours. */' + #10 +
    '    float sT = _vt;' + #10 +
    '    /* union of the two shadow contributions */' + #10 +
    '    float s = max(sB, sT);' + #10 +
    '    if (s <= 0.001) return;' + #10 +
    '    gc_setStaticShadow(s);' + #10 +
    '}' + #10;

{ Общий построитель merged-IFS с тремя кастомными per-vertex атрибутами
  (materialId / UV / Normal), которые читает соответствующий composite-VS.
  Раньше дословно копировался в BuildBuildingIFS и BuildFenceIFS —
  различались только имена UV/Normal-атрибутов и флаг Solid. nil для
  пустого композита. }
function BuildCompositeIFS(Composite: TGroundCompositeMesh;
  const AUVAttrName, ANormalAttrName: string;
  ASolid: Boolean; AKeepStandardUV: Boolean = True; AllowNormalAlias:Boolean=False): TIndexedFaceSetNode;

{ Пер-вид масштабы UV ландюза из GROUND_MATERIALS через GROUND_MAT_FOR_LANDUSE —
  ЕДИНЫЙ источник истины: тот же UVScale видит терраин-карв (usmPlanar), так
  что виды на одном материале (например terrain и grass на одной текстуре)
  тайлятся одинаково по построению. Слот 0 (GROUND_MAT_NONE) и выход за
  диапазон дают 0 — UV не строится. Замечание: прежняя локальная таблица в
  Osm3dGeomSurface глушила нулём UV у water/industrial/cemetery — теперь и
  они берут материальный масштаб (при шейдерной воде бассейн всё равно
  накрыт анимированной водой). Вытянутые площадки (Stretch) форсируются в 1
  на стороне GeomSurface — инвариант OMBB-развёртки живёт там. }
function LanduseUVScalesFromMaterials: TLanduseUVScales;

{ Positive list for people beside the carriageway. Pedestrian paving can
  support a standing spectator, never a seated or crouching spectator. }
function IsVergeGround(Material:Integer;AllowFootway:Boolean):Boolean;

implementation

uses SceneDaylight, Osm3dStudioSettings, Osm3dRtxMaterials, Osm3dRiderShadow, Osm3dRoadMaterial, Osm3dRockMaterial, Math, GrassModel;

function IsVergeGround(Material:Integer;AllowFootway:Boolean):Boolean;
begin
  Result:=(Material in [GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
    GROUND_MAT_SAND,GROUND_MAT_SOIL,GROUND_MAT_MANIC_GRASS,GROUND_MAT_GARDEN,
    GROUND_MAT_GRAVEL,GROUND_MAT_SANDY_SOIL]) or
    (AllowFootway and (Material in [GROUND_MAT_PAVEMENT,GROUND_MAT_ROAD_FOOTWAY]));
end;

{ Vertex effect — port of streets-gl. U_GROUND_MAT_COUNT генерируется
  из константы GROUND_MAT_COUNT (была зашита строкой — расходилась бы
  при смене размера таблицы материалов). }
function GROUND_COMPOSITE_VS: string;
begin
  Result :=
    '#define U_GROUND_MAT_COUNT ' + IntToStr(GROUND_MAT_COUNT) + #10 +
    '' + #10 +
    'attribute vec4 roadCoord, roadStyle;' + #10 +
    'varying vec4 vRoadCoord, vRoadStyle;' + #10 +
    '#ifndef RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
    '#define RZ_MATERIAL_ID_ATTRIBUTE' + #10 +
    'attribute float materialId;' + #10 +
    '#endif' + #10 +
    { Custom vertex attribute for ground UV. We do NOT use the standard
      castle_MultiTexCoord0 channel here, because CGE does not auto-bind
      it when the appearance carries TUnlitMaterialNode with no texture
      — the per-vertex TexCoord then arrives at the shader as (0,0) for
      every fragment regardless of what TTextureCoordinateNode holds.
      Routing UV through a TFloatVertexAttributeNode (NumComponents=2,
      NameField='groundUV') in BuildIndexedFaceSet sidesteps CGE's
      texcoord generation entirely. }
    'attribute vec2  groundUV;' + #10 +
    { Custom vertex attribute for the per-vertex normal, for the SAME
      reason as groundUV: with TUnlitMaterialNode CGE does no lighting, so
      it does not upload the geometry normal stream — normal_object then
      arrives constant and every fragment gets the same N·L, leaving slopes
      unshaded (flat ground colour). Routing the mesh normal through a
      TFloatVertexAttributeNode (NumComponents=3, NameField='groundNormal')
      in BuildIndexedFaceSet delivers it reliably. }
    GROUND_ORIGIN_VS +
    'attribute vec3  groundNormal;' + #10 +
    'uniform vec4 gc_ground_origin_low; /* XYZ: Double-origin residual, W: tile-local placement enabled */' + #10 +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + #10 +
    'vec3 direction_world_to_eye_space(vec3 direction_world);' + #10 +
    '' + #10 +
    'varying float vGroundMaterialId;' + #10 +
    'varying vec4 vDirtReach;' + #10 +
    'varying vec2  vGroundUV;' + #10 +
    'varying vec3  vGroundObjPos;' + #10 +
    'varying vec3  vGroundLocalPos;' + #10 +
    'varying vec3  vGroundNormalOS;' + #10 +
    '' + #10 +
    'void PLUG_vertex_object_space(' + #10 +
    '  inout vec4 vertex_object,' + #10 +
    '  const in vec3 normal_object)' + #10 +
    '{' + #10 +
    '    vRoadCoord = roadCoord; vRoadStyle = roadStyle;' + #10 +
    '    // Keep side distances separate across triangles with different bank ids.' + #10 +
    '#if defined(GC_BEACH_ROAD) || defined(GC_DUNE)' + #10 +
    '    vBeachDist=beachDist;' + #10 +
    '#endif' + #10 +
    '    vDirtReach=vec4(0.);' + #10 +
    '    // The width channel of a clipped crossing landing holds whole-tile' + #10 +
    '    // trims, a shift in 15 cm steps and an optional single paving row.' + #10 +
    '    if(roadCoord.z<-.5 && abs(materialId-12.)<.1){' + #10 +
    '        float code=-roadCoord.z;' + #10 +
    '        float left=mod(code,16.),right=mod(floor(code/16.),16.);' + #10 +
    '        float row=mod(floor(code/256.),8.);' + #10 +
    '        vDirtReach=.15*vec4(left-right,row==7. ? -1. : row,-left-right,-floor(code/2048.));' + #10 +
    '        vRoadCoord.z=0.;' + #10 +
    '    }' + #10 +
    '    if(roadCoord.z< -100. && abs(materialId-13.)<.1){' + #10 +
    '        vDirtReach=vec4(roadCoord.z+2048.,roadCoord.w,1.,0.);' + #10 +
    '        vRoadCoord.zw=vec2(16.,-1.);' + #10 +
    '    }' + #10 +
    '    if(roadStyle.z>=1024. && roadCoord.z>0.){' + #10 +
    '        if(mod(floor(roadStyle.z/512.),2.)>.5){' + #10 +
    '            // Decode PackedBanks before rasterization. A missing bank' + #10 +
    '            // stays almost 16 metres away, even when both words are zero.' + #10 +
    '            vec2 words=max(roadStyle.xy,vec2(0.));' + #10 +
    '            vRoadStyle.xy=floor(words/262144.);' + #10 +
    '            vec2 pair=mod(words,262144.);' + #10 +
    '            vDirtReach=(vec4(511.)-vec4(mod(pair,512.),floor(pair/512.)))/32.;' + #10 +
    '        }else{' + #10 +
    '            vRoadStyle.xy=floor(roadStyle.xy+.5);' + #10 +
    '            vec2 reach=(roadStyle.xy-vRoadStyle.xy)*64.;' + #10 +
    '            float inset=reach.x<-.5 ? max(0.,roadCoord.z*.5-abs(roadCoord.y)) : 0.;' + #10 +
    '            vDirtReach=vec4(max(reach,vec2(0)),roadCoord.w-floor(roadCoord.w+.5),inset);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    // On asphalt, a roadside code is categorical. Keep the two coverages' + #10 +
    '    // separate. Interpolating code 30 (kerb) towards zero (no soil)' + #10 +
    '    // previously sampled almost every cell of the land-use atlas.' + #10 +
    '    if(materialId>=23.5 && materialId<29.5 && roadStyle.z<1024. && roadCoord.w>.5){' + #10 +
    '        vec2 code=floor((roadStyle.xy-floor(roadStyle.xy+.5))*64.+.5);' + #10 +
    '        vec2 raised=step(vec2(29.5),code);' + #10 +
    '        vDirtReach=vec4(raised,step(vec2(.5),code)-raised);' + #10 +
    '        if(code.x<0. && materialId<27.5){' + #10 +
    '            vRoadStyle.x=floor(roadStyle.x+.5);' + #10 +
    '            vDirtReach.xz=vec2((vRoadStyle.x-roadStyle.x)*128.,-1.);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    // No exposed bank on a tunnel deck. Reuse its spare channel for' + #10 +
    '    // the pitch in metres, restoring the original seed before shading.' + #10 +
    '    if(roadStyle.w< -65535.5 && materialId>=23.5 && materialId<27.5){' + #10 +
    '        vDirtReach=vec4(-.05*floor(-roadStyle.w/65536.),0.,0.,0.);' + #10 +
    '        vRoadStyle.w=mod(-roadStyle.w,65536.);' + #10 +
    '    }' + #10 +
    '    vGroundMaterialId = materialId;' + #10 +
    '    vGroundObjPos     = vertex_object.xyz + gc_ground_origin;' + #10 +
    '    vGroundLocalPos   = vertex_object.xyz;' + #10 +
    '    vGroundNormalOS   = groundNormal;' + #10 +
    '    vGroundUV         = groundUV;' + #10 +
    '}' + #10 +
    'void PLUG_vertex_eye_space(inout vec4 vertex_eye, const in vec3 normal_eye)' + #10 +
    '{' + #10 +
    '    if (gc_ground_origin_low.w > 0.5) {' + #10 +
    '        /* Subtract the camera BEFORE rotation: composing Single model/view' + #10 +
    '           matrices at 300 km otherwise opens a different gap at each tile. */' + #10 +
    '        vec3 cameraWorld = position_eye_to_world_space(vec4(0.0,0.0,0.0,1.0)).xyz;' + #10 +
    '        vec3 relative = (gc_ground_origin - cameraWorld) +' + #10 +
    '                        (vGroundLocalPos + gc_ground_origin_low.xyz);' + #10 +
    '        vertex_eye = vec4(direction_world_to_eye_space(relative), 1.0);' + #10 +
    '    }' + #10 +
    '}' + #10;
end;

{ Fragment effect — port of streets-gl shading.frag }
function GROUND_COMPOSITE_FS: string;
begin
  Result :=
    {$ifdef ANDROID}
    '#define RZ_MOBILE_GROUND' + #10 +
    {$endif}
    SCREEN_EMISSION_GLSL + SCENE_LIGHTING_GLSL + SNOW_SURFACE_GLSL + ROAD_SCREEN_GLSL +
    '#ifndef RZ_DAYLIGHT_UNIFORM' + #10 +
    '#define RZ_DAYLIGHT_UNIFORM' + #10 +
    'uniform vec4 rz_daylight;' + #10 +
    '#endif' + #10 +
    '#ifndef RZ_EMISSION_UNIFORM' + #10 +
    '#define RZ_EMISSION_UNIFORM' + #10 +
    'uniform bool castle_ScreenEmission;' + #10 +
    '#endif' + #10 +
    'float gc_pavement=-1.;' + #10 +
    'float gc_snowRelight=0.0,gc_snowSpark=0.0,gc_snowCover=0.0;' + #10 +
    'vec3 gc_scene_direct=vec3(0),gc_scene_indirect=vec3(0); bool gc_scene_valid=false;' + #10 +
    'bool gc_grass_display_active=false; vec3 gc_grass_display;' + #10 +
    StringReplace(RIDER_SHADOW_GLSL,'PLUG_fragment_modify','gc_grass_applyShadow',[rfReplaceAll]) +
    StringReplace(StringReplace(RTX_MATERIAL_GLSL,'rz','gp',[rfReplaceAll]),'gp_capture','rz_ground_capture',[rfReplaceAll]) +
    RoadMaterialSamplingGLSL + ({$I shaders/road_puddles.glsl.inc}) + WaterFilmGLSL + GrassSurfaceGLSL +
    'float gp_mask=0.0;vec3 gp_normal=vec3(0,1,0);vec4 gp_request=vec4(0);' + #10 +
    '#define U_GROUND_MAT_COUNT ' + IntToStr(GROUND_MAT_COUNT) + #10 +
    '#define MAT_TERRAIN        0' + #10 +
    '#define MAT_SANDY_SOIL    22' + #10 +
    '#define MAT_ROAD_SAND     23' + #10 +
    '#define MAT_ROAD_MAJOR    24' + #10 +
    '#define MAT_ROAD_DIRT     31' + #10 +
    '#define PI                3.141592653589793' + #10 +
    '/* Scene exposure applied before Reinhard. The base SUN_INTENSITY=8 +' + #10 +
    '   Reinhard combo under-exposes real-photo ground albedos (grass/asphalt' + #10 +
    '   read as dark midtones), so the composite looked far darker than the' + #10 +
    '   instanced vegetation even though both share the same lighting model.' + #10 +
    '   This is the single brightness knob for ALL ground materials: raise to' + #10 +
    '   brighten grass/roads, lower if highlights clip. ~1.6 dim .. ~2.6 bright. */' + #10 +
    'uniform float u_ground_exposure;        /* was #define 2.0; tune in AttachLUTUniforms */' + #10 +
    '' + #10 +
    'varying float vGroundMaterialId;' + #10 +
    'varying vec4 vDirtReach;' + #10 +
    'varying vec2  vGroundUV;' + #10 +
    'varying vec3  vGroundObjPos;' + #10 +
    'varying vec3  vGroundLocalPos;' + #10 +
    'varying vec3  vGroundNormalOS;' + #10 +
    '' + #10 +
    '/* LOD parameters. Values come from Pascal TSFFloat on the effect,' + #10 +
    '   populated from GlobalLODConfig. Distance-based discard + normal-map' + #10 +
    '   cutoff. Terrain (matId=0) and water (matId=20) are NEVER culled —' + #10 +
    '   gaps would show sky underneath. */' + #10 +
    'uniform float u_lod_near_base;' + #10 +
    'uniform float u_lod_height_ref;' + #10 +
    'uniform float u_lod_ground_ref_y;' + #10 +
    '' + #10 +
    '/* From castle-shader:/EyeWorldSpace.glsl, attached via' + #10 +
    '   TEffectNode.SetShaderLibraries. Engine passes the view-inverse' + #10 +
    '   uniforms automatically. */' + #10 +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + #10 +
    '' + #10 +
    '/* Saved in PLUG_fragment_eye_space, used in PLUG_main_texture_apply. */' + #10 +
    'vec3 gLodVertexWorld;' + #10 +
    'vec3 gLodCamWorld;' + #10 +
    'vec3 gLodToCamera;' + #10 +
    '' + #10 +
    'void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)' + #10 +
    '{' + #10 +
    '    gLodVertexWorld = position_eye_to_world_space(vertex_eye).xyz;' + #10 +
    '    gc_riderPosition = gLodVertexWorld;' + #10 +
    '    /* Camera sits at the origin in eye space, so (0,0,0,1) back to' + #10 +
    '       world space yields the camera world position. */' + #10 +
    '    gLodCamWorld = position_eye_to_world_space(vec4(0.0, 0.0, 0.0, 1.0)).xyz;' + #10 +
    '    gLodToCamera = position_eye_to_world_space(vec4(-vertex_eye.xyz,0.0)).xyz;' + #10 +
    '    gc_riderRelativePosition = -gLodToCamera;' + #10 +
    '}' + #10 +
    '' + #10 +
    'uniform sampler2D u_ground_atlas;' + #10 +
    'uniform sampler2D u_ground_normal_atlas;' + #10 +
    'uniform sampler2D u_ground_mask_atlas;' + #10 +
    'uniform int       u_ground_grid_cols;' + #10 +
    'uniform int       u_ground_grid_rows;' + #10 +
    { Cell apron inset (gutter_px / tile_px). The tiled UV is mapped into
      [ins, 1-ins] of each cell so sampling never reaches the outer gutter
      ring (which exists only to keep mip averaging tile-correct at the cell
      border). Must match GROUND_CELL_GUTTER. }
    'uniform float     u_ground_cell_inset;' + #10 +
    'uniform float     u_ground_uv_scale[U_GROUND_MAT_COUNT];' + #10 +
    'uniform vec3      u_ground_fallback_rgb[U_GROUND_MAT_COUNT];' + #10 +
    'uniform float     u_ground_roughness[U_GROUND_MAT_COUNT];' + #10 +
    'uniform float     u_ground_metallic[U_GROUND_MAT_COUNT];' + #10 +
    'uniform vec3      u_ground_rnd[U_GROUND_MAT_COUNT]; /* per-mat: x=block size(world units) y=shift(tile-frac) z=rot(rad); x<=0 off */' + #10 +
    'uniform vec4      gc_ground_grid_origin[U_GROUND_MAT_COUNT]; /* integer cell XY + fractional cell ZW, split on CPU in double precision */' + #10 +
    'uniform vec3 gc_ground_origin;' + #10 +
    'uniform vec4 gc_ground_origin_low;' + #10 +
    'uniform float     u_ground_tint_amount;' + #10 +
    '' + #10 +
    '/* Road-halo uniforms — streets-gl sandy edge along roads. Port of' + #10 +
    '   TerrainUsage + terrain.frag heightblend.' + #10 +
    '   u_road_dist_field   : R-channel grayscale, 1.0 inside road, fading' + #10 +
    '                         to 0 over halo radius beyond.' + #10 +
    '   u_road_field_origin : world XZ of texel (0,0).' + #10 +
    '   u_road_field_size   : world XZ extent the raster covers.' + #10 +
    '   u_road_halo_strength: max heightblend opacity at peak (1.0 = fully' + #10 +
    '                         replace grass with sandy_soil).' + #10 +
    '   u_road_field_present: 0/1 — 0 when no roads (1×1 zero texture). */' + #10 +
    'uniform sampler2D u_road_dist_field;' + #10 +
    'uniform vec2      u_road_field_origin;' + #10 +
    'uniform vec2      u_road_field_size;' + #10 +
    'uniform float     u_road_halo_strength;' + #10 +
    'uniform int       u_road_field_present;' + #10 +
    '' + #10 +
    '/* Sun parameters. Streets-gl reads these from a uniform block built' + #10 +
    '   in the engine; we hard-code noon-with-warm-tint values close to' + #10 +
    '   streets-gl''s "Noon" preset.' + #10 +
    '   SUN_INTENSITY=8: Cook-Torrance + /π division needs roughly 8×' + #10 +
    '   albedo to lift dark asphalt into visible mid-grey. Streets-gl gets' + #10 +
    '   this implicitly via HDR sunColor from atmosphere LUT (typical' + #10 +
    '   noon 5-10 linear) × CSM intensity (≈3) = 15-30 total. Our 8.0 hits' + #10 +
    '   asphalt at sRGB ≈ 0.47 (#777) and grass at sRGB ≈ 0.49 (G channel).' + #10 +
    '   Reinhard tone map before sRGB so bright specular compresses. */' + #10 +
    'const vec3  SUN_COLOR      = vec3(1.000, 0.970, 0.920);' + #10 +
    'const float SUN_INTENSITY  = 8.0;' + #10 +
    'uniform float u_ground_ambient;         /* was const 0.45; flat fill, normal-independent */' + #10 +
    'uniform float u_ground_normal_strength; /* normal-map relief multiplier (1=raw) */' + #10 +
    '#ifndef RZ_WORLD_COMPLEXITY_UNIFORM' + #10 +
    '#define RZ_WORLD_COMPLEXITY_UNIFORM' + #10 +
    'uniform float rz_complexity;' + #10 +
    '#endif' + #10 +
    'uniform float u_ground_spec_boost;      /* specular strength multiplier (1=physical, >1 = wetter/shinier) */' + #10 +
    '/* Direction TOWARD the sun in world space. Default used only when' + #10 +
    '   the application has not set the uniform. */' + #10 +
    '#ifndef GC_SUN_DIR_UNIFORM' + #10 + '#define GC_SUN_DIR_UNIFORM' + #10 + 'uniform vec3 gc_SunDirToward;' + #10 + '#endif' + #10 +
    '/* Keep the complete mip/aniso footprint inside its material cell.' + #10 +
    '   The fixed eight-texel apron only protects the nearest mip levels. */' + #10 +
    'vec2 gcAtlasSafeUV(vec2 uv,vec2 gx,vec2 gy) {' + #10 +
    '    vec2 cell=vec2(1.0/float(u_ground_grid_cols),1.0/float(u_ground_grid_rows));' + #10 +
    '    vec2 origin=floor(uv/cell)*cell;' + #10 +
    '    /* A mip texel is square within the cell even for a grazing ray.' + #10 +
    '       Per-component gradients alone miss the cross-axis mip footprint. */' + #10 +
    '    float footprint=max(length(gx/cell),length(gy/cell));' + #10 +
    '    vec2 guard=cell*min(.49,max(u_ground_cell_inset,1.5*footprint));' + #10 +
    '    return clamp(uv,origin+guard,origin+cell-guard);' + #10 +
    '}' + #10 +
    RockMaterialGLSL +
    {$I shaders/ground_headland.glsl.inc}
    '' + #10 +
    '/* gc_ prefix avoids collision with CGE''s built-in LINEARtoSRGB /' + #10 +
    '   SRGBtoLINEAR injected when gamma correction is on. */' + #10 +
    'vec3 gc_SRGBtoLINEAR(vec3 srgbIn) { return pow(srgbIn, vec3(2.2)); }' + #10 +
    'vec3 gc_LINEARtoSRGB(vec3 linIn)  { return pow(linIn, vec3(1.0/2.2)); }' + #10 +
    '/* The same canopy display color for flat ground and rock transitions.' + #10 +
    '   Albedo already includes atlas variation, tint and the road halo.' + #10 +
    '   Footprint is supplied from unconditional derivatives in the caller. */' + #10 +
    'vec3 gcGrassDisplayColor(vec3 albedoLin,vec2 localXZ,float footprint,float bare) {' + #10 +
    '    vec3 lit=albedoLin*(vec3(0.55,0.64,0.50)' + #10 +
    '        +vec3(1.0,0.96,0.9)*(2.55*0.68))*0.55;' + #10 +
    '    vec2 phase=mod(mod(gc_ground_origin.xz,256.0)+gc_ground_origin_low.xz,256.0);' + #10 +
    '    vec3 displayColor=gc_LINEARtoSRGB(lit/(lit+vec3(1.0)));' + #10 +
    '    // The dry canopy colour follows the turf. Exposed mineral soil' + #10 +
    '    // retains the same value variation but little of the straw tint.' + #10 +
    '    vec3 turf=vec3(1.);' + #10 +
    '    if(rz_scene.w<1.){' + #10 +
    '        turf=gcGrassSurface(localXZ+phase,footprint);' + #10 +
    '        turf=mix(turf,vec3(dot(turf,vec3(.24,.63,.13))),.82*bare);' + #10 +
    '    }' + #10 +
    '    if(rz_scene.w>0.){' + #10 +
    '        // Summer moisture patches colour the blades and soil, never the snow on top.' + #10 +
    '        float grain=1.;' + #10 +
    '        if(footprint<.45)grain+=.035*(gcGrassNoise((localXZ+phase)*4.,1023u)-.5)*(1.-smoothstep(.10,.45,footprint));' + #10 +
    '        if(rz_scene.w>=1.)return displayColor*grain;' + #10 +
    '        return displayColor*mix(turf,vec3(grain),rz_scene.w);' + #10 +
    '    }' + #10 +
    '    return displayColor*turf;' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* streets-gl/shading.frag:99 — Fresnel-Schlick. */' + #10 +
    'vec3 specularReflection(vec3 F0, vec3 F90, float VdotH) {' + #10 +
    '    return F0 + (F90 - F0) * pow(clamp(1.0 - VdotH, 0.0, 1.0), 5.0);' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* streets-gl/shading.frag:102 — GGX visibility (Smith G/4NdotLNdotV). */' + #10 +
    'float visibilityOcclusion(float alphaRoughness, float NdotL, float NdotV) {' + #10 +
    '    float alpha2 = alphaRoughness * alphaRoughness;' + #10 +
    '    float GGXV = NdotL * sqrt(NdotV * NdotV * (1.0 - alpha2) + alpha2);' + #10 +
    '    float GGXL = NdotV * sqrt(NdotL * NdotL * (1.0 - alpha2) + alpha2);' + #10 +
    '    float GGX  = GGXV + GGXL;' + #10 +
    '    if (GGX > 0.0) return 0.5 / GGX;' + #10 +
    '    return 0.0;' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* streets-gl/shading.frag:118 — GGX microfacet distribution D. */' + #10 +
    'float microfacetDistribution(float alphaRoughness, float NdotH) {' + #10 +
    '    float alpha2 = alphaRoughness * alphaRoughness;' + #10 +
    '    float f = (NdotH * alpha2 - NdotH) * NdotH + 1.0;' + #10 +
    '    return alpha2 / (PI * f * f);' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* Хэш индекса блока для рандомизации выборки грунта. Без sin (устойчивее' + #10 +
    '   к средним координатам): Dave Hoskins hash13/hash23. Вход — целый bidx. */' + #10 +
    'float gc_hash13(vec2 p) {' + #10 +
    '    vec3 p3 = fract(vec3(p.xyx) * 0.1031);' + #10 +
    '    p3 += dot(p3, p3.yzx + 33.33);' + #10 +
    '    return fract((p3.x + p3.y) * p3.z);' + #10 +
    '}' + #10 +
    'vec2 gc_hash23(vec2 p) {' + #10 +
    '    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));' + #10 +
    '    p3 += dot(p3, p3.yzx + 33.33);' + #10 +
    '    return fract((p3.xx + p3.yz) * p3.zy);' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* Один угловой тап рандомизации: хэш индекса блока -> поворот R и сдвиг' + #10 +
    '   off в UV. Главный путь вызывает его 4 раза для углов дуальной сетки' + #10 +
    '   2x2 и блендит выборки (бесшовность, iq-стиль). amp = (сдвиг, поворот). */' + #10 +
    'void gc_rndBlockTap(vec2 bidx, vec2 amp, out mat2 R, out vec2 off)' + #10 +
    '{' + #10 +
    '    vec2 hsh  = gc_hash23(bidx);' + #10 +
    '    float ha  = gc_hash13(bidx + vec2(19.19, 7.77));' + #10 +
    '    float ang = (ha * 2.0 - 1.0) * amp.y;' + #10 +
    '    float cs = cos(ang);' + #10 +
    '    float sn = sin(ang);' + #10 +
    '    R = mat2(cs, sn, -sn, cs);' + #10 +
    '    off = (hsh * 2.0 - 1.0) * amp.x;' + #10 +
    '}' + #10 +
    '' + #10 +

    '/* Sample sandy_soil atlas cell at current world-XZ tiling. Port of' + #10 +
    '   terrain.frag:172 — used to blend grass/terrain with sandy-soil' + #10 +
    '   on road halo. */' + #10 +
    'vec3 sampleSandySoilAlbedoLinear(vec3 worldPos)' + #10 +
    '{' + #10 +
    '    int sandyMat = MAT_SANDY_SOIL;' + #10 +
    '    float colsF = float(u_ground_grid_cols);' + #10 +
    '    float rowsF = float(u_ground_grid_rows);' + #10 +
    '    int col = sandyMat - (sandyMat/u_ground_grid_cols)*u_ground_grid_cols;' + #10 +
    '    int row = sandyMat / u_ground_grid_cols;' + #10 +
    '    vec2 cellOrigin = vec2(float(col)/colsF, float(row)/rowsF);' + #10 +
    '    vec2 cellSpan   = vec2(1.0/colsF, 1.0/rowsF);' + #10 +
    '' + #10 +
    '    float scl = u_ground_uv_scale[sandyMat];' + #10 +
    '    vec2 baseUV = worldPos.xz / max(scl, 0.001);' + #10 +
    '    vec2 tiledUV = clamp(fract(baseUV), vec2(0.001), vec2(0.999));' + #10 +
    '    float gins = u_ground_cell_inset;' + #10 +
    '    float gspan = 1.0 - 2.0 * gins;' + #10 +
    '    vec2 atlasUV = cellOrigin + (vec2(gins) + tiledUV * gspan) * cellSpan;' + #10 +
    '' + #10 +
    '    /* Same textureGrad trick as the main path so mip selection does' + #10 +
    '       not collapse at fract() integer crossings (grads scaled by the' + #10 +
    '       interior span to match the apron inset). */' + #10 +
    '    vec2 gradX = dFdx(baseUV) * cellSpan * gspan;' + #10 +
    '    vec2 gradY = dFdy(baseUV) * cellSpan * gspan;' + #10 +
    '    vec3 srgb  = textureGrad(u_ground_atlas, gcAtlasSafeUV(atlasUV,gradX,gradY), gradX, gradY).rgb;' + #10 +
    '    return gc_SRGBtoLINEAR(srgb);' + #10 +
    '}' + #10 +
    '' + #10 +
    '/* Road-halo heightblend opacity for sandy_soil over base albedo.' + #10 +
    '   Port of terrain.frag:122-148, collapsed to a single R8 texture' + #10 +
    '   instead of the per-tile JFA usage map streets-gl maintains. */' + #10 +
    'float sampleRoadHaloFactor(vec3 worldPos)' + #10 +
    '{' + #10 +
    '    if (u_road_field_present == 0) return 0.0;' + #10 +
    '    vec2 sz = max(u_road_field_size, vec2(1.0));' + #10 +
    '    vec2 uv = (worldPos.xz - u_road_field_origin) / sz;' + #10 +
    '    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0)' + #10 +
    '        return 0.0;' + #10 +
    '    float v = texture2D(u_road_dist_field, uv).r;' + #10 +
    '    return clamp(v * u_road_halo_strength, 0.0, 1.0);' + #10 +
    '}' + #10 +
    '' + #10 +
    {$I shaders/ground_unpaved_blend.glsl.inc} +
    {$I shaders/ground_rail_quay.glsl.inc} +
    {$I shaders/ground_wood.glsl.inc} +
    {$I shaders/ground_water_bank.glsl.inc} +
    {$I shaders/ground_paw_marks.glsl.inc} +
    'uniform float gc_water_color_replaced, gp_probe;' + #10 +
    'bool gp_openWater=false;' + #10 +
    {$ifdef ANDROID}
    {$I shaders/ground_mobile.glsl.inc} +
    {$else}
    'void PLUG_main_texture_apply(inout vec4 fragment_color, const in vec3 normal)' + #10 +
    '{' + #10 +
    '    // The style word is a perspective-interpolated float. Recover the' + #10 +
    '    // integer before testing flags, as in rp_sample. A dirt ribbon' + #10 +
    '    // with condition zero can otherwise alternate 1024 and 1023.99994.' + #10 +
    '    // Keep raw attributes for fractional verge/material data on land.' + #10 +
    '    float roadBits=floor(vRoadStyle.z+.5);' + #10 +
    '    float tubePitch=vGroundMaterialId>23.5 && vGroundMaterialId<27.5' + #10 +
    '        ? -vDirtReach.x : 0.;' + #10 +
    '    float gp_pixel=max(length(dFdx(vRoadCoord.xy)),length(dFdy(vRoadCoord.xy)));' + #10 +
    '    gp_pixel*=rz_ground_capture>.5 ? .5 : 1.0;' + #10 +
    '    float filmRange2=dot(gLodToCamera,gLodToCamera);' + #10 +
    '    bool testFilm=(gp_probe>.5 && castle_ScreenEmission) || gp_available>.5 || rz_ground_capture>.5;' + #10 +
    '    if(testFilm && tubePitch<1. && roadBits>=0. && roadBits<1024. && (gp_probe<.5 || filmRange2<784.)){' + #10 +
    '        if(rz_scene.w<1.)gp_mask=(1.-rz_scene.w)*gpPuddleMask(vRoadCoord,vRoadStyle,gp_pixel);' + #10 +
    '        if(rz_scene.w>0. && vRoadCoord.w>=0. && vGroundUV.x > -8.)' + #10 +
    '            gp_mask+=.82*rz_scene.w*snowThaw(vRoadCoord.xyz,gp_pixel);' + #10 +
    '        gp_mask*=smoothstep(.985,.998,normalize(vGroundNormalOS).y);' + #10 +
    '        if(gp_probe>.5)gp_mask*=1.-smoothstep(484.,784.,filmRange2);' + #10 +
    '        if(gp_mask>.001){gp_normal=gpWaterFilmNormal(vRoadCoord.xy,gp_pixel,normalize(vGroundNormalOS));gp_request=vec4(gp_normal*.5+.5,1);}' + #10 +
    '    }' + #10 +
    '    if(rz_ground_capture>.5){fragment_color=gp_request;return;}' + #10 +
    '    int matId = int(floor(vGroundMaterialId + 0.5));' + #10 +
    '    if (matId < 0) matId = 0;' + #10 +
    '    if (matId >= U_GROUND_MAT_COUNT) matId = 0;' + #10 +
    '    // Water owns color; shared position/capture/shadow plugs still execute.' + #10 +
    '    if(matId==20 && gc_water_color_replaced>.5){' + #10 +
    '        gp_openWater=rz_scene.w<=.55;fragment_color=vec4(0,0,0,1);return;' + #10 +
    '    }' + #10 +
    '    bool isTerrain      = (matId == MAT_TERRAIN);' + #10 +
    '    bool isGrassBase    = isTerrain || matId==1 || matId==2 || matId==8 || matId==9;' + #10 +
    '#ifndef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '    gc_grass_display_active=isGrassBase || matId==10;' + #10 +
    '#endif' + #10 +
    '    bool isRoadOriented = (matId >= 24) || (matId == MAT_ROAD_SAND);' + #10 +
    '' + #10 +
    '    /* ── LOD distance gate. Horizontal distance only — Y ignored.' + #10 +
    '       hScale grows the cutoff with camera altitude above local ground' + #10 +
    '       so flyovers keep distant features visible. ALL composite' + #10 +
    '       materials are culled past farDist (including terrain and water);' + #10 +
    '       the huge far-terrain mesh (rendered separately, flat-colour)' + #10 +
    '       fills the gap on the horizon. */' + #10 +
    '    float lodDist  = length(gLodToCamera.xz);' + #10 +
    '    float camAboveGround = max(0.0, gLodCamWorld.y - u_lod_ground_ref_y);' + #10 +
    '    float hScale   = 1.0 + camAboveGround / u_lod_height_ref;' + #10 +
    '    float detailRange = rz_complexity>2.5 ? 1.0 : (rz_complexity>1.5 ? 0.55 : 0.25);' + #10 +
    '    float nearDist = u_lod_near_base * hScale * detailRange;' + #10 +
    '    /* discard-LOD удалён: дальний срез — TLODNode уровня D */' + #10 +
    '    bool useNormalMap = rz_complexity>0.5 && lodDist < nearDist;' + #10 +
    '#ifdef DIAG_LODGATE' + #10 +
    '    fragment_color = vec4(useNormalMap ? vec3(0.0,1.0,0.0) : vec3(1.0,0.0,0.0), 1.0); return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '/* ── Diagnostic modes ──' + #10 +
    '   Uncomment ONE to visualise what the GPU receives per fragment:' + #10 +
    '     DIAG_SHOW_UV          R=fract(baseUV.x), G=fract(baseUV.y)' + #10 +
    '                           Roads: R varies smoothly across width,' + #10 +
    '                           G cycles 0..1 along length.' + #10 +
    '     DIAG_SHOW_MATID       R=matId/31' + #10 +
    '     DIAG_SHOW_ATLASUV     RG=atlasUV (which atlas pixel is sampled)' + #10 +
    '     DIAG_RAW_ALBEDO       Raw atlas RGB (skip PBR + tone mapping)' + #10 +
    '     DIAG_LODGATE          green = normal ON here, red = OFF' + #10 +
    '     DIAG_NRMSAMPLE        raw NORMAL atlas RGB (uniform grey-blue = no map)' + #10 +
    '     DIAG_HEIGHT           NORMAL atlas alpha = packed Height (flat = none)' + #10 +
    '     DIAG_AO               MASK atlas blue = packed AO (all white = none)' + #10 +
    '     DIAG_WORLDN           final world normal (uniform colour = no relief)' + #10 +
    '     DIAG_SUN              N.L term — BLACK everywhere = sun not lighting ground' + #10 +
    '     DIAG_SUNDIR           sun dir L as RGB (grey~0.5 = zero/unset, green = up/OK)' + #10 +
    '     DIAG_ROUGH            roughness (mask.r): BLACK=shiny/low, WHITE=matte (no shine)' + #10 +
    '     DIAG_RND              R=1 где рандомизация активна (rndOn), G=matId/31' + #10 +
    '                           (трава~0.03, terrain=0, питчи 15..18 ~0.48..0.58) */' + #10 +
    '// #define DIAG_SHOW_UV       1' + #10 +
    '// #define DIAG_SHOW_MATID    1' + #10 +
    '// #define DIAG_SHOW_ATLASUV  1' + #10 +
    '// #define DIAG_RAW_ALBEDO    1' + #10 +
    '// #define DIAG_LODGATE       1' + #10 +
    '// #define DIAG_NRMSAMPLE     1' + #10 +
    '// #define DIAG_HEIGHT        1' + #10 +
    '// #define DIAG_AO            1' + #10 +
    '// #define DIAG_WORLDN        1' + #10 +
    '// #define DIAG_SUN           1' + #10 +
    '// #define DIAG_SUNDIR        1' + #10 +
    '// #define DIAG_ROUGH         1' + #10 +
    '// #define DIAG_RND           1' + #10 +
    '' + #10 +
    '    /* Atlas cell coords for this matId. */' + #10 +
    '    float colsF = float(u_ground_grid_cols);' + #10 +
    '    float rowsF = float(u_ground_grid_rows);' + #10 +
    '    int col = matId - (matId/u_ground_grid_cols)*u_ground_grid_cols;' + #10 +
    '    int row = matId / u_ground_grid_cols;' + #10 +
    '    vec2 cellOrigin = vec2(float(col)/colsF, float(row)/rowsF);' + #10 +
    '    vec2 cellSpan   = vec2(1.0/colsF, 1.0/rowsF);' + #10 +
    '' + #10 +
    '#ifdef DIAG_SHOW_MATID' + #10 +
    '    fragment_color.rgb = vec3(float(matId)/31.0, 0.0, 0.0);' + #10 +
    '    fragment_color.a   = 1.0;' + #10 +
    '    return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '    /* Unified base UV — SINGLE source of truth for ALL fragments' + #10 +
    '       (regular AND shadow). Branch on matId only:' + #10 +
    '         terrain (matId==0): derive from world XZ.' + #10 +
    '         everything else   : vGroundUV, pre-baked on CPU.' + #10 +
    '       Roads: vGroundUV holds (UVMinX..UVMaxX, V/UVScale) from GetRoadUV.' + #10 +
    '       Landuse: worldXZ / UVScale.' + #10 +
    '       Shadow vertices: barycentric-interpolated UV inherited from the' + #10 +
    '       ground triangle under each shadow vertex (Osm3dGeomShadows) —' + #10 +
    '       a shadow on a road carries the same lane-slice UV the road' + #10 +
    '       there carries. Shadowing applied below by reducing direct sun' + #10 +
    '       sharply while keeping most ambient, avoiding the flat-grey-' + #10 +
    '       overlay look of final-colour multiply. */' + #10 +
    '    vec2 baseUV;' + #10 +
    '    if (isGrassBase) {' + #10 +
    '        /* Match the four-metre overhead bake, including its north/south' + #10 +
    '           orientation. Existing tiles may still carry the old forest UV.' + #10 +
    '           Interpolate local metres; keep the large origin out of UVs. */' + #10 +
    '        vec2 phase=mod(mod(gc_ground_origin.xz,4.0)+gc_ground_origin_low.xz,4.0);' + #10 +
    '        baseUV=(vGroundLocalPos.xz+phase)*vec2(0.25,-0.25);' + #10 +
    '    } else {' + #10 +
    '        baseUV = vGroundUV;' + #10 +
    { Decode the junction tag for atlas fallback too. Keep vGroundUV intact:
      the implicit footway-curb branch below still needs the shared-area tag. }
    '        if(matId>=24 && matId<=29 && baseUV.x < -8.0) baseUV.x+=16.0;' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    /* Хэш-рандомизация блока (см. TGroundTexRandom) с БЛЕНДОМ ШВОВ' + #10 +
    '       (iq-стиль). Сетка блоков привязана к МИРОВОЙ координате' + #10 +
    '       vGroundObjPos.xz, НЕ к UV (хэш от UV проявлял геометрию landuse).' + #10 +
    '       Фрагмент лежит между 4 ЦЕНТРАМИ блоков (дуальная сетка со сдвигом' + #10 +
    '       0.5); каждый угол даёт свой поворот+сдвиг UV, выборки блендятся' + #10 +
    '       билинейными весами, заострёнными так, что бленд живёт только в' + #10 +
    '       полосе ~1/3 блока вокруг шва, а в центре блока выборка чистая' + #10 +
    '       (вес угла ровно 1). Сумма весов = 1 по построению. Двигается блок' + #10 +
    '       целиком, не пиксельный шум. Дороги пропускаем (rndOn=0, 1 тап).' + #10 +
    '       Производные берём от ИСХОДНОГО (гладкого) baseUV и поворачиваем' + #10 +
    '       матрицей соответствующего угла — |grad| сохраняется, mip стабилен' + #10 +
    '       (та же дисциплина pre-fract производных). fract() ниже держит' + #10 +
    '       выборку внутри ячейки атласа при любом сдвиге. */' + #10 +
    '    vec2 rnd_dUVdx = dFdx(baseUV);' + #10 +
    '    vec2 rnd_dUVdy = dFdy(baseUV);' + #10 +
    '    vec2 rndLocalDx = dFdx(vGroundLocalPos.xz);' + #10 +
    '    vec2 rndLocalDy = dFdy(vGroundLocalPos.xz);' + #10 +
    '    mat2 rndR  = mat2(1.0, 0.0, 0.0, 1.0);' + #10 +
    '    mat2 rndR1 = rndR;' + #10 +
    '    mat2 rndR2 = rndR;' + #10 +
    '    mat2 rndR3 = rndR;' + #10 +
    '    vec2 rndUV1 = baseUV;' + #10 +
    '    vec2 rndUV2 = baseUV;' + #10 +
    '    vec2 rndUV3 = baseUV;' + #10 +
    '    vec4 rndW = vec4(1.0, 0.0, 0.0, 0.0);' + #10 +
    '    bool proceduralRoad=vRoadCoord.w < -1.5 || (rp_mode>0.5 && vRoadCoord.z>0.05);' + #10 +
    '    float rndOn = 0.0;' + #10 +
    '    if (rz_complexity>0.5 && !isRoadOriented && !proceduralRoad) {' + #10 +
    '        vec3 rp = u_ground_rnd[matId];' + #10 +
    '        if (rp.x > 0.0001) {' + #10 +
    '            rndOn = 1.0;' + #10 +
    '            /* Interpolate only tile-local metres. Rotating absolute UV at' + #10 +
    '               hundreds of km loses texels and exposes triangle/tile edges.' + #10 +
    '               Hash the global integer cell, sample around its centre. */' + #10 +
    '            vec4 gridOrigin = gc_ground_grid_origin[matId];' + #10 +
    '            vec2 rndGP = vGroundLocalPos.xz / rp.x + gridOrigin.zw - 0.5;' + #10 +
    '            vec2 rndCell = floor(rndGP);' + #10 +
    '            vec2 rndFC = rndCell + gridOrigin.xy;' + #10 +
    '            vec2 rndFR = rndGP - rndCell;' + #10 +
    '            float rndScale = max(u_ground_uv_scale[matId], 0.001);' + #10 +
    '            float rndRepeat = rp.x / rndScale;' + #10 +
    '            vec2 rndLocalUV = (rndFR + 0.5) * rndRepeat;' + #10 +
    '            rnd_dUVdx = rndLocalDx / rndScale;' + #10 +
    '            rnd_dUVdy = rndLocalDy / rndScale;' + #10 +
    '            /* заострение: полоса бленда ~1/3 блока вокруг шва */' + #10 +
    '            vec2 rndS = clamp((rndFR - 0.5) * 3.0 + 0.5, 0.0, 1.0);' + #10 +
    '            rndS = rndS * rndS * (3.0 - 2.0 * rndS);' + #10 +
    '            rndW = vec4((1.0 - rndS.x) * (1.0 - rndS.y),' + #10 +
    '                        rndS.x * (1.0 - rndS.y),' + #10 +
    '                        (1.0 - rndS.x) * rndS.y,' + #10 +
    '                        rndS.x * rndS.y);' + #10 +
    '            mat2 rndTR;' + #10 +
    '            vec2 rndTO;' + #10 +
    '            vec2 rndUV0=baseUV;' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.x>0.0){' + #10 +
    '            gc_rndBlockTap(rndFC,                  rp.yz, rndTR, rndTO);' + #10 +
    '            rndR = rndTR;' + #10 +
    '            rndUV0 = rndTR * rndLocalUV + rndTO;' + #10 +
    '            }' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.y>0.0){' + #10 +
    '            gc_rndBlockTap(rndFC + vec2(1.0, 0.0), rp.yz, rndTR, rndTO);' + #10 +
    '            rndR1 = rndTR;' + #10 +
    '            rndUV1 = rndTR * (rndLocalUV - vec2(rndRepeat, 0.0)) + rndTO;' + #10 +
    '            }' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.z>0.0){' + #10 +
    '            gc_rndBlockTap(rndFC + vec2(0.0, 1.0), rp.yz, rndTR, rndTO);' + #10 +
    '            rndR2 = rndTR;' + #10 +
    '            rndUV2 = rndTR * (rndLocalUV - vec2(0.0, rndRepeat)) + rndTO;' + #10 +
    '            }' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.w>0.0){' + #10 +
    '            gc_rndBlockTap(rndFC + vec2(1.0, 1.0), rp.yz, rndTR, rndTO);' + #10 +
    '            rndR3 = rndTR;' + #10 +
    '            rndUV3 = rndTR * (rndLocalUV - vec2(rndRepeat)) + rndTO;' + #10 +
    '            }' + #10 +
    '            baseUV = rndUV0;' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    /* Tiled UV inside the cell. Roads: U already in [UVMinX..UVMaxX]' + #10 +
    '       so no fract on x. The clamp keeps us 1 sub-cell-pixel inside the' + #10 +
    '       cell at mip 0 so linear filter never taps outside; combined with' + #10 +
    '       internal cell padding from the atlas baker this also handles' + #10 +
    '       mip levels ≥1 with negligible cross-cell bleed. */' + #10 +
    '    vec2 tiledUV;' + #10 +
    '    if (isRoadOriented) {' + #10 +
    '        tiledUV.x = clamp(baseUV.x, 0.001, 0.999);' + #10 +
    '        tiledUV.y = clamp(fract(baseUV.y), 0.001, 0.999);' + #10 +
    '    } else {' + #10 +
    '        tiledUV = clamp(fract(baseUV), vec2(0.001), vec2(0.999));' + #10 +
    '    }' + #10 +
    '    float gins = u_ground_cell_inset;' + #10 +
    '    float gspan = 1.0 - 2.0 * gins;' + #10 +
    '' + #10 +
    '    /* Pre-fract derivatives in atlas-UV space. Computed up here (not at' + #10 +
    '       the diffuse tap) so the textureGrad taps below pick the right mip.' + #10 +
    '       dFdy(baseUV) is smooth across fract() integer crossings, so the GPU' + #10 +
    '       picks the correct mip via textureGrad instead of collapsing the' + #10 +
    '       cell to its mean colour. Scaled by gspan to match the apron inset. */' + #10 +
    '    /* rndR-повёрнутые производные исходного baseUV: ортонормированный' + #10 +
    '       поворот сохраняет |grad| => выбор mip не меняется, а разрыв поля' + #10 +
    '       baseUV на границе блока в dFdx не попадает (нет спайка mip). */' + #10 +
    '    vec2 gradX = (rndR * rnd_dUVdx) * cellSpan * gspan;' + #10 +
    '    vec2 gradY = (rndR * rnd_dUVdy) * cellSpan * gspan;' + #10 +
    '' + #10 +
    '    /* Geometric TBN, built above the texture taps. Same cotangent construction as' + #10 +
    '       the former post-tap block; reused for normal mapping below so it is' + #10 +
    '       built exactly once. Derivatives are unconditional (uniform control' + #10 +
    '       flow) to stay well-defined across the LOD boundary. */' + #10 +
    '    vec3 dp1  = -dFdx(gLodToCamera);' + #10 +
    '    vec3 dp2  = -dFdy(gLodToCamera);' + #10 +
    '    vec2 tangentUV = vRoadCoord.w < -1.5 ? vRoadCoord.xy : (isTerrain ? vGroundLocalPos.xz : vGroundUV);' + #10 +
    '    vec2 duv1 = dFdx(tangentUV);' + #10 +
    '    vec2 duv2 = dFdy(tangentUV);' + #10 +
    '    vec3 Ngeo = normalize(vGroundNormalOS);' + #10 +
    '    if (vRoadCoord.w < -1.5) Ngeo=normalize(cross(dp1,dp2));' + #10 +
    '    vec3 rockPhase=mod(mod(gc_ground_origin,4096.0)+gc_ground_origin_low.xyz,4096.0);' + #10 +
    '    vec3 rockPosition=vGroundLocalPos+rockPhase;' + #10 +
    '    float rockFootprint=max(length(dp1),length(dp2));' + #10 +
    '    float rockWeight=0.0;' + #10 +
    '    if (matId==10) rockWeight=1.0;' + #10 +
    '    else if (isGrassBase || matId==3 || matId==4 || matId==22)' + #10 +
    '        rockWeight=gcSlopeRockMask(rockPosition.xz,vGroundNormalOS.y);' + #10 +
    '    // The normal/mask/PBR result contributes nothing to purely grassy ground.' + #10 +
    '    // Keep every nonzero rock blend on the full path, including its fringe.' + #10 +
    '#ifdef GC_DUNE' + #10 +
    '    float dune=0.;' + #10 +
    '    if(isGrassBase && vBeachDist<3.6){' + #10 +
    '        // Wind-blown sand spreads farther into turf than up a rock face.' + #10 +
    '        vec2 st=rockPosition.xz;' + #10 +
    '        float drift=gcVergeNoise(st,.25,3319u)-.5;' + #10 +
    '        float tuft=gcVergeNoise(st,1.,3343u)-.5;' + #10 +
    '        float grain=0.;' + #10 +
    '        if(rockFootprint<.37)' + #10 +
    '            grain=(gcVergeNoise(st,4.,3361u)-.5)*(1.-smoothstep(.068,.37,rockFootprint));' + #10 +
    '        float reach=1.42+1.53*drift+.88*tuft+.53*grain-.73*rockWeight;' + #10 +
    '        float aa=min(.43,.58*rockFootprint);' + #10 +
    '        dune=1.-smoothstep(max(.16,reach-.72-aa),max(.44,reach+.52+aa),vBeachDist);' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
    '    bool flatGrass=isGrassBase && !proceduralRoad && rockWeight==0.0;' + #10 +
    '#ifdef GC_DUNE' + #10 +
    '    if(dune>0.)flatGrass=false;' + #10 +
    '#endif' + #10 +
    '#if defined(DIAG_WORLDN) || defined(DIAG_SUN) || defined(DIAG_SUNDIR) || defined(DIAG_ROUGH)' + #10 +
    '    flatGrass=false;' + #10 +
    '#endif' + #10 +
    '    vec3 Tgeo=vec3(0.0), Bgeo=vec3(0.0);' + #10 +
    '    float tbnDet=0.0;' + #10 +
    '    if (!flatGrass) {' + #10 +
    '        tbnDet=duv1.x*duv2.y-duv1.y*duv2.x;' + #10 +
    '        // Test UV rank relative to the gradients, not their pixel size.' + #10 +
    '        // An absolute determinant cutoff rotated normal maps near the' + #10 +
    '        // rear camera and drew a moving line across the ground.' + #10 +
    '        float uvLengthProduct=dot(duv1,duv1)*dot(duv2,duv2);' + #10 +
    '        if (uvLengthProduct>0.0 && tbnDet*tbnDet>1e-12*uvLengthProduct) {' + #10 +
    '            float invDet = 1.0/tbnDet;' + #10 +
    '            Tgeo = (dp1*duv2.y - dp2*duv1.y)*invDet;' + #10 +
    '            Bgeo = (dp2*duv1.x - dp1*duv2.x)*invDet;' + #10 +
    '        } else {' + #10 +
    '            Tgeo = dp1 - dot(dp1,Ngeo)*Ngeo;' + #10 +
    '            Bgeo = cross(Ngeo, Tgeo);' + #10 +
    '        }' + #10 +
    '        Tgeo = normalize(Tgeo - dot(Tgeo,Ngeo)*Ngeo);' + #10 +
    '        float roadHandedness=proceduralRoad && dot(cross(Ngeo,Tgeo),Bgeo)<0.0 ? -1.0 : 1.0;' + #10 +
    '        Bgeo = normalize(cross(Ngeo, Tgeo))*roadHandedness;' + #10 +
    '    }' + #10 +
    '    // Footway U spans its width; use the existing metric tangent before normalization.' + #10 +
    '    vec3 sidewalkCurb=vec3(0.0,0.0,1.0), sidewalkConcrete=vec3(0.0);' + #10 +
    '    // The fractional part below half a profile id marks a shared surface.' + #10 +
    '    bool junction=roadBits>=1024. && mod(floor(roadBits/512.),2.)>.5;' + #10 +
    '    float roadJoin=junction ? 1. : (roadBits>=1024. ? smoothstep(.006,.21,abs(vDirtReach.z))' + #10 +
    '        : smoothstep(.009,.17,vRoadCoord.w-floor(vRoadCoord.w+.5)));' + #10 +
    '    float walkEdge=100.;' + #10 +
    { Negative U marks the shared junction footprint (ROAD_JUNCTION_UV_SHIFT).
      It has no ribbon edge: the implicit sidewalk curb must not fill it. }
    '    if (matId==28 && roadBits>=0. && roadBits<1024. && vGroundUV.x > -8.0 && rp_mode>0.5 && abs(tbnDet)>1e-12 && mod(floor(roadBits/256.0),2.0)<0.5) {' + #10 +
    '    float sidewalkWidth=length(dp1*duv2.y-dp2*duv1.y)/max(abs(tbnDet),1e-12);' + #10 +
    '    vec2 sidewalkFootprint=vec2(max(abs(duv1.y),abs(duv2.y))*10.0,' + #10 +
    '      max(abs(duv1.x),abs(duv2.x))*sidewalkWidth)*0.5;' + #10 +
    '      float edge=max(0.0,min(vGroundUV.x,1.0-vGroundUV.x))*sidewalkWidth;' + #10 +
    '      if(vRoadCoord.w>=0.)walkEdge=edge;' + #10 +
    '      sidewalkCurb=rp_sidewalkCurb(vGroundUV.y*10.0,edge,sidewalkFootprint,sidewalkConcrete);' + #10 +
    '      sidewalkCurb.x*=1.-roadJoin;' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    vec2 atlasUV = cellOrigin + (vec2(gins) + tiledUV * gspan) * cellSpan;' + #10 +
    '' + #10 +
    '    /* Атлас-UV и производные угловых тапов 1..3 (бленд швов): тот же' + #10 +
    '       fract+clamp+cell-mapping, что у главного (tap0) пути выше. Дороги' + #10 +
    '       сюда не попадают (rndOn=0). Поворот производных матрицей своего' + #10 +
    '       угла: |grad| сохраняется, mip у всех тапов одинаковый. */' + #10 +
    '    vec2 rndAUV1 = atlasUV;' + #10 +
    '    vec2 rndGX1 = gradX;' + #10 +
    '    vec2 rndGY1 = gradY;' + #10 +
    '    vec2 rndAUV2 = atlasUV;' + #10 +
    '    vec2 rndGX2 = gradX;' + #10 +
    '    vec2 rndGY2 = gradY;' + #10 +
    '    vec2 rndAUV3 = atlasUV;' + #10 +
    '    vec2 rndGX3 = gradX;' + #10 +
    '    vec2 rndGY3 = gradY;' + #10 +
    '    if (rndOn > 0.5) {' + #10 +
    '        vec2 rndT = clamp(fract(rndUV1), vec2(0.001), vec2(0.999));' + #10 +
    '        rndAUV1 = cellOrigin + (vec2(gins) + rndT * gspan) * cellSpan;' + #10 +
    '        rndGX1 = (rndR1 * rnd_dUVdx) * cellSpan * gspan;' + #10 +
    '        rndGY1 = (rndR1 * rnd_dUVdy) * cellSpan * gspan;' + #10 +
    '        rndT = clamp(fract(rndUV2), vec2(0.001), vec2(0.999));' + #10 +
    '        rndAUV2 = cellOrigin + (vec2(gins) + rndT * gspan) * cellSpan;' + #10 +
    '        rndGX2 = (rndR2 * rnd_dUVdx) * cellSpan * gspan;' + #10 +
    '        rndGY2 = (rndR2 * rnd_dUVdy) * cellSpan * gspan;' + #10 +
    '        rndT = clamp(fract(rndUV3), vec2(0.001), vec2(0.999));' + #10 +
    '        rndAUV3 = cellOrigin + (vec2(gins) + rndT * gspan) * cellSpan;' + #10 +
    '        rndGX3 = (rndR3 * rnd_dUVdx) * cellSpan * gspan;' + #10 +
    '        rndGY3 = (rndR3 * rnd_dUVdy) * cellSpan * gspan;' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    atlasUV=gcAtlasSafeUV(atlasUV,gradX,gradY);' + #10 +
    '    if(rndOn>.5){' + #10 +
    '      rndAUV1=gcAtlasSafeUV(rndAUV1,rndGX1,rndGY1);' + #10 +
    '      rndAUV2=gcAtlasSafeUV(rndAUV2,rndGX2,rndGY2);' + #10 +
    '      rndAUV3=gcAtlasSafeUV(rndAUV3,rndGX3,rndGY3);' + #10 +
    '    }' + #10 +
    '#ifdef DIAG_RND' + #10 +
    '    fragment_color = vec4(rndOn, float(matId)/31.0, 0.0, 1.0); return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '#ifdef DIAG_SHOW_UV' + #10 +
    '    fragment_color.rgb = vec3(fract(baseUV.x), fract(baseUV.y), 0.0);' + #10 +
    '    fragment_color.a   = 1.0;' + #10 +
    '    return;' + #10 +
    '#endif' + #10 +
    '#ifdef DIAG_SHOW_ATLASUV' + #10 +
    '    fragment_color.rgb = vec3(atlasUV.x, atlasUV.y, 0.0);' + #10 +
    '    fragment_color.a   = 1.0;' + #10 +
    '    return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '    /* Explicit LOD via pre-fract derivatives. textureGrad(...dPdx,dPdy)' + #10 +
    '       tells the GPU to pick mip from the gradients we hand it, NOT' + #10 +
    '       from atlasUV auto-derivatives. The latter would be wrong:' + #10 +
    '       fract(baseUV) flips ~1→0 at integer crossings, producing a -1' + #10 +
    '       spike in dFdy(tiledUV.y); GPU takes max(|dFdx|,|dFdy|) → picks' + #10 +
    '       an aggressive mip → cell averages to mean colour, lane markings' + #10 +
    '       vanish. Pre-fract dFdy(baseUV) is smooth (per-pixel UV change' + #10 +
    '       in tile units), × cellSpan converts to atlas-UV-space.' + #10 +
    '       Scaled by gspan to match the apron inset (interior span). */' + #10 +
    '    /* gradX/gradY computed above (hoisted for the textureGrad taps). */' + #10 +
    '    vec2 roadDx=dFdx(vRoadCoord.xy), roadDy=dFdy(vRoadCoord.xy);' + #10 +
    '    vec4 roadColor=vec4(0.0), roadNormal=vec4(0.5,0.5,1.0,0.0);' + #10 +
    '    vec4 diffSample;' + #10 +
    '    bool roadSetts=matId>=24 && matId<=27 && roadBits==-3.;' + #10 +
    '    bool pathPavers=(matId==28 || matId==29) && roadBits==-2.;' + #10 +
    '    if(roadSetts){' + #10 +
    '      diffSample=vec4(gcRoadSetts(rockPosition.xz,vRoadCoord.xy,max(length(rndLocalDx),length(rndLocalDy))),1.);' + #10 +
    '    }else if(pathPavers){' + #10 +
    '      float lip=min(min(vRoadStyle.x,vRoadStyle.y),min(vRoadCoord.x,vRoadCoord.y));' + #10 +
    '      diffSample=vec4(gcPathPavers(rockPosition.xz,max(length(rndLocalDx),length(rndLocalDy)),lip),1.);' + #10 +
    '    }else if (proceduralRoad) {' + #10 +
    '      vec3 roadView=normalize(gLodToCamera);' + #10 +
    '      vec3 roadViewTS=vec3(dot(roadView,Tgeo),dot(roadView,Bgeo),dot(roadView,Ngeo));' + #10 +
    '      float seam=(matId>=24 && matId<=27 && vRoadCoord.w>=0.) ? roadJoin : 0.;' + #10 +
    '      vec2 median=(matId>=24 && matId<=27 && roadBits<1024. && vDirtReach.z<0.)' + #10 +
    '          ? vec2(vDirtReach.x/max(.01,-vDirtReach.z)-32.,smoothstep(.88,.999,-vDirtReach.z))' + #10 +
    '          : vec2(0.);' + #10 +
    '      rp_sample(vRoadCoord,vRoadStyle,roadDx,roadDy,roadViewTS,median,' + #10 +
    '                seam,rockPosition.xz,rndLocalDx,rndLocalDy,roadColor,roadNormal);' + #10 +
    '      // Area parking uses the bank interpolator only on plain asphalt.' + #10 +
    '      // Reject a boundary triangle mixing two unrelated coordinate frames.' + #10 +
    '      if(matId==13 && vDirtReach.z>.9999){' + #10 +
    '        vec2 uv=vDirtReach.xy;' + #10 +
    '        vec2 gu=dFdx(uv),gv=dFdy(uv);' + #10 +
    '        float a=dot(roadDx,roadDx),b=dot(roadDy,roadDy);' + #10 +
    '        vec2 fp=max(vec2(.0001),.5*(abs(gu)+abs(gv)));' + #10 +
    '        float pixel=max(fp.x,fp.y);' + #10 +
    '        if(pixel<.42 && abs(dot(gu,gu)-a)<a*.12+1.e-6' + #10 +
    '           && abs(dot(gv,gv)-b)<b*.12+1.e-6' + #10 +
    '           && abs(dot(gu,gv)-dot(roadDx,roadDy))<(a+b)*.065+1.e-6){' + #10 +
    '          float x=mod(uv.x,2.8)-1.4;' + #10 +
    '          float z=abs(mod(uv.y+5.75,11.5)-5.75);' + #10 +
    '          float line=rp_cover(x,.047,fp.x)*rp_cover(z,2.55,fp.y);' + #10 +
    '          float cap=rp_cover(z-2.50,.047,fp.y)*rp_cover(x,.285,fp.x);' + #10 +
    '          line=max(line,cap)*(1.-smoothstep(.17,.42,pixel));' + #10 +
    '          if(line>.001){' + #10 +
    '            float wear=.55+.26*rp_noise(uv*vec2(.65,1.37));' + #10 +
    '            if(pixel<.048){' + #10 +
    '              float chips=rp_noise(uv*vec2(46.,61.));' + #10 +
    '              float rim=smoothstep(.031,.049,min(abs(x),abs(z-2.50)));' + #10 +
    '              float reveal=smoothstep(.19,.467,chips-.19*rim);' + #10 +
    '              wear*=1.-(1.-reveal)*.89*(1.-smoothstep(.005,.048,pixel));' + #10 +
    '            }' + #10 +
    '            line*=wear*(1.-roadNormal.w);' + #10 +
    '            roadColor.rgb=mix(roadColor.rgb,vec3(.554,.537,.483),line);' + #10 +
    '            roadColor.a=mix(roadColor.a,.67,line);' + #10 +
    '            roadNormal.xy=mix(roadNormal.xy,vec2(.5),line*.19);' + #10 +
    '          }' + #10 +
    '        }' + #10 +
    '      }' + #10 +
    '      // Neither road frame is continuous over a turn. Fade their ruts' + #10 +
    '      // into a world-space patch of the same aggregate at the junction.' + #10 +
    '      if(roadBits>=1024. && roadJoin>.001){' + #10 +
    '        float kind=floor(roadBits/1024.);' + #10 +
    '        vec2 st=rockPosition.xz;' + #10 +
    '        float pixel=max(length(rndLocalDx),length(rndLocalDy));' + #10 +
    '        float broad=gcVergeNoise(st,.25,4111u)-.5;' + #10 +
    '        float patches=gcVergeNoise(st,1.,8137u)-.5;' + #10 +
    '        float coarse=pixel<.16 ? gcVergeNoise(st,8.,8081u)-.5 : 0.;' + #10 +
    '        bool soil=kind<1.5, mixed=vDirtReach.z<0.;' + #10 +
    '        vec3 base=mixed ? vec3(.362,.318,.259) : rp_unpavedBase(kind);' + #10 +
    '        float grain=0.;' + #10 +
    '        if(pixel<.021)grain=(1.-smoothstep(.006,.021,pixel))*(gcVergeNoise(st,64.,1321u)-.5);' + #10 +
    '        float grade=mixed ? .42 : (soil ? 0. : 1.);' + #10 +
    '        float loose=mix(.11,.33,grade);' + #10 +
    '        float tint=1.-grade*.083+broad*.23+patches*.095;' + #10 +
    '        tint+=coarse*mix(.17,.31,grade)*(1.-smoothstep(.038,.16,pixel))+grain*loose;' + #10 +
    '        roadColor=mix(roadColor,vec4(base*tint,.96),roadJoin);' + #10 +
    '        roadNormal=mix(roadNormal,vec4(.5,.5,1.,0.),roadJoin);' + #10 +
    '      }' + #10 +
    '      if(roadBits>=1024.)roadColor.rgb=gcTrailSurface(roadColor.rgb,rockPosition.xz,rndLocalDx,rndLocalDy,' + #10 +
    '          max(length(rndLocalDx),length(rndLocalDy)),floor(roadBits/1024.),vRoadCoord.xyz,roadJoin);' + #10 +
    '      diffSample=vec4(roadColor.rgb,1.0);' + #10 +
    '    } else {diffSample=vec4(0);if(GC_SKIP_ZERO==0 || rndW.x>0.0)diffSample = textureGrad(u_ground_atlas,atlasUV,gradX,gradY);}' + #10 +
    '    if (rndOn > 0.5) {' + #10 +
    '        diffSample *= rndW.x;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.y>0.0)diffSample += textureGrad(u_ground_atlas, rndAUV1, rndGX1, rndGY1) * rndW.y;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.z>0.0)diffSample += textureGrad(u_ground_atlas, rndAUV2, rndGX2, rndGY2) * rndW.z;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.w>0.0)diffSample += textureGrad(u_ground_atlas, rndAUV3, rndGX3, rndGY3) * rndW.w;' + #10 +
    '    }' + #10 +
    '    // At world overview scale, a pixel covers a whole repeated cell.' + #10 +
    '    // Global atlas mips then mix neighbouring MATERIALS and make bands.' + #10 +
    '    // Converge to this cell average before reaching those mip levels.' + #10 +
    '    float atlasFar=proceduralRoad ? 0.0 : smoothstep(0.12,0.50,max(length(rnd_dUVdx),length(rnd_dUVdy)));' + #10 +
    '    diffSample.rgb=mix(diffSample.rgb,u_ground_fallback_rgb[matId],atlasFar);' + #10 +
    '    /* LOD-1: skip normal atlas tap beyond near threshold. Flat normal' + #10 +
    '       (0.5,0.5,1) unpacks to (0,0,0); useNormalMap branch uses' + #10 +
    '       vGroundNormalOS instead. */' + #10 +
    '    vec3 nrmSample = vec3(0.5, 0.5, 1.0);' + #10 +
    '    if (useNormalMap && !flatGrass && !pathPavers && !roadSetts) {' + #10 +
    '        if (proceduralRoad) {' + #10 +
    '          vec2 n=roadNormal.xy*2.0-1.0;' + #10 +
    '          nrmSample=vec3(roadNormal.xy,sqrt(max(0.0,1.0-dot(n,n)))*0.5+0.5);' + #10 +
    '        } else {nrmSample=vec3(0);if(GC_SKIP_ZERO==0 || rndW.x>0.0)nrmSample = textureGrad(u_ground_normal_atlas, atlasUV, gradX, gradY).rgb;}' + #10 +
    '        if (rndOn > 0.5) {' + #10 +
    '            nrmSample *= rndW.x;' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.y>0.0)nrmSample += textureGrad(u_ground_normal_atlas, rndAUV1, rndGX1, rndGY1).rgb * rndW.y;' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.z>0.0)nrmSample += textureGrad(u_ground_normal_atlas, rndAUV2, rndGX2, rndGY2).rgb * rndW.z;' + #10 +
    '            if(GC_SKIP_ZERO==0 || rndW.w>0.0)nrmSample += textureGrad(u_ground_normal_atlas, rndAUV3, rndGX3, rndGY3).rgb * rndW.w;' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    if(matId==28 && roadBits==-1.)' + #10 +
    '        gcTimber(vRoadCoord.xy,roadDx,roadDy,floor(vRoadStyle.w+.5),diffSample.rgb,nrmSample);' + #10 +
    '    diffSample.rgb=mix(diffSample.rgb,sidewalkConcrete,sidewalkCurb.x);' + #10 +
    '    if (useNormalMap && sidewalkCurb.x>0.0) {' + #10 +
    '      float slope=sidewalkCurb.y*(1.0-2.0*step(0.5,vGroundUV.x));' + #10 +
    '      vec3 curbNormal=normalize(vec3(slope,0.0,1.0))*0.5+0.5;' + #10 +
    '      nrmSample=mix(nrmSample,curbNormal,sidewalkCurb.x);' + #10 +
    '    }' + #10 +
    '    float railTop=0.;' + #10 +
    '    if(matId==30)railTop=gcTrackBed(vGroundUV,duv1,duv2,rockPosition.xz,rockFootprint,diffSample.rgb,nrmSample);' + #10 +
    '    vec3 pavingContact=vec3(100.,100.,-1.);' + #10 +
    '    bool retaining=matId==12 && abs(Ngeo.y)<.055 && !proceduralRoad;' + #10 +
    '    if(retaining){' + #10 +
    '        float horizontal=abs(Ngeo.x)>abs(Ngeo.z) ? rockPosition.z : rockPosition.x;' + #10 +
    '        diffSample.rgb=gcQuayStone(diffSample.rgb,vec2(horizontal,vGroundUV.y*10.),rockFootprint,nrmSample);' + #10 +
    '    }else if(matId==12 && !proceduralRoad){' + #10 +
    '        pavingContact=gcPavingContact(vRoadCoord.xy,vRoadStyle);' + #10 +
    '        diffSample.rgb=gcPavedArea(diffSample.rgb,rockPosition.xz,vGroundUV*10.,max(length(rndLocalDx),length(rndLocalDy)),pavingContact);' + #10 +
    '        if(vRoadCoord.w<-.125){'+ #10 +
    '            vec2 metres=vGroundUV*10.;'+ #10 +
    '            float pixel=max(.00025,max(length(rndLocalDx),length(rndLocalDy)));'+ #10 +
    '            metres.y-=vDirtReach.y;'+ #10 +
    '            vec2 border=vec2(1.50,.30)+vDirtReach.zw-abs(metres-vec2(vDirtReach.x,.61+vDirtReach.w));'+ #10 +
    '            float zone=smoothstep(-pixel,pixel,min(border.x,border.y));'+ #10 +
    '            if(zone>.0){'+ #10 +
    '                float stain=gcVergeNoise(rockPosition.xz,3.8,9087u);'+ #10 +
    '                vec2 page=vec2(metres.x,metres.y-.31);'+ #10 +
    '                vec2 seam=abs(fract(page/.3+.5)-.5)*.30;'+ #10 +
    '                float split=(1.-smoothstep(.001,.0035+pixel,min(seam.x,seam.y)))'+ #10 +
    '                    *(1.-smoothstep(.004,.042,pixel));'+ #10 +
    '                vec2 block=floor(page/.3);'+ #10 +
    '                float hue=gcVergeNoise(block,1.,9257u)-.5;'+ #10 +
    '                vec3 tint=vec3(.693,.523,.195)+.36*(diffSample.rgb-.45)+.104*(stain-.52);'+ #10 +
    '                tint+=hue*vec3(.09,.08,.08);'+ #10 +
    '                float mud=1.-smoothstep(.032,.16,min(border.x,border.y));'+ #10 +
    '                mud*=.06+.19*stain;'+ #10 +
    '                if(pixel<.064){'+ #10 +
    '                    float chips=gcVergeNoise(rockPosition.xz,55.,5393u);'+ #10 +
    '                    mud+=smoothstep(.78,.97,chips)*.41*(1.-smoothstep(.006,.064,pixel));'+ #10 +
    '                }'+ #10 +
    '                tint=mix(tint,diffSample.rgb*.72,mud);'+ #10 +
    '                if(pixel<.047){'+ #10 +
    '                    vec2 q=fract(page/.06)-.5;'+ #10 +
    '                    float r=length(q);'+ #10 +
    '                    float lod=1.-smoothstep(.005,.047,pixel);'+ #10 +
    '                    float dotTop=(1.-smoothstep(.13,.25,r))*lod;'+ #10 +
    '                    float lip=smoothstep(.12,.21,r)*(1.-smoothstep(.22,.31,r))*lod;'+ #10 +
    '                    tint*=1.+.085*dotTop-.115*lip;'+ #10 +
    '                    if(useNormalMap){'+ #10 +
    '                        vec3 stud=normalize(vec3(q*3.1*lip,1.))*.5+.5;'+ #10 +
    '                        nrmSample=mix(nrmSample,stud,zone*.86);'+ #10 +
    '                    }'+ #10 +
    '                }'+ #10 +
    '                diffSample.rgb=mix(diffSample.rgb,tint*(1.-.39*split),zone);'+ #10 +
    '            }'+ #10 +
    '        }'+ #10 +
    '    }' + #10 +
    '    if (matId==15 || matId==16) {' + #10 +
    '        // Keep the source mowing bands and subpixel coverage of chalk.' + #10 +
    '        // Convert the yellow-green fill to short turf under the same sun' + #10 +
    '        // as the surrounding lawn. Never suggest lines on an unknown use.' + #10 +
    '        float chalk=matId==16 ? smoothstep(.124,.275,diffSample.b) : 0.;' + #10 +
    '        float wear=gcVergeNoise(rockPosition.xz,3.8,853u)-.5;' + #10 +
    '        vec3 turf=diffSample.rgb*vec3(.62,.79,.78)+vec3(.004,.003,.051);' + #10 +
    '        turf+=wear*vec3(.026,.017,.007);' + #10 +
    '        diffSample.rgb=mix(turf,vec3(.56,.59,.51),chalk*.81);' + #10 +
    '    }' + #10 +
    '    vec3 albedoLin  = gc_SRGBtoLINEAR(diffSample.rgb);' + #10 +
    '    float landBlend=0.;vec3 landAlbedo=vec3(0),landNormal=vec3(.5,.5,1);vec4 landMask=vec4(1);' + #10 +
    '    bool landGrass=false;' + #10 +
    '    float vergePixel=max(length(rndLocalDx),length(rndLocalDy));' + #10 +
    '    int land=-1;' + #10 +
    '    float kerbCover=0., bankCover=1.;' + #10 +
    '    float vergeEdge=100.;' + #10 +
    '    bool unpaved=proceduralRoad && roadBits>=1024.;' + #10 +
    '    if(unpaved){' + #10 +
    '      vec2 phase=mod(mod(gc_ground_origin.xz,256.)+gc_ground_origin_low.xz,256.);' + #10 +
    '      vergeEdge=rp_unpavedEdge(vRoadCoord,vDirtReach,junction);' + #10 +
    '      landBlend=1.-rp_unpavedCoverage(vRoadCoord,vergeEdge,vGroundLocalPos.xz+phase,vergePixel);' + #10 +
    '      bool first=junction ? min(vDirtReach.x,vDirtReach.z)<min(vDirtReach.y,vDirtReach.w) : vRoadCoord.y<0.;' + #10 +
    '      land=int(clamp(floor((first ? vRoadStyle.x : vRoadStyle.y)+.5),0.,22.));' + #10 +
    '    }else if(proceduralRoad || matId==11){' + #10 +
    '      if(matId==13 || matId==11){' + #10 +
    '        vec2 ids=floor((vRoadStyle.zw-floor(vRoadStyle.zw+.5))*64.+.5)-1.;' + #10 +
    '        vec2 d=mix(vec2(100.),vRoadStyle.xy,step(vec2(0.),ids));' + #10 +
    '        bool first=d.x<d.y;vergeEdge=min(d.x,d.y);land=int(first ? ids.x : ids.y);' + #10 +
    '      }else if(tubePitch<1. && vRoadCoord.w>.5 && vGroundUV.x > -8.){' + #10 +
    '        float lanes=vRoadCoord.y<0. ? vRoadStyle.x : vRoadStyle.y;' + #10 +
    '        vec2 cover=vRoadCoord.y<0. ? vDirtReach.xz : vDirtReach.yw;' + #10 +
    '        if(cover.y<0.)cover=vec2(0.);' + #10 +
    '        kerbCover=cover.x;' + #10 +
    '        bankCover=cover.y;' + #10 +
    '        if(bankCover>.01){' + #10 +
    '            float id=((lanes-floor(lanes+.5))*64.-30.*kerbCover)/bankCover;' + #10 +
    '            land=int(clamp(floor(id+.5)-1.,0.,22.));' + #10 +
    '            // Mixed soil never turns into water, a sports pitch or rail.' + #10 +
    '            if(land==10 || (land>11 && land<21))land=0;' + #10 +
    '        }else if(kerbCover>.001)land=29;' + #10 +
    '        if(land>=0 || (matId>=24 && matId<=27))vergeEdge=vRoadCoord.z*.5-abs(vRoadCoord.y);' + #10 +
    '      }' + #10 +
    '    }' + #10 +
    '    bool sealed=land>22;' + #10 +
    '    if(sealed)land=-1;' + #10 +
    '    // Keep scattered items in world coordinates across the paved lip.' + #10 +
    '    // No loose soil or weeds on the road and no spill into paint or crossings.' + #10 +
    '    float stoneEdge=kerbCover>.001 ? vergeEdge : min(walkEdge,min(pavingContact.x,pavingContact.y));' + #10 +
    '    if(stoneEdge>=0. && stoneEdge<.51 && vergePixel<.09 && rz_scene.w<1.){' + #10 +
    '        float drift=gcVergeNoise(rockPosition.xz,1.,373u);' + #10 +
    '        float deposits=1.-smoothstep(.052,.15+.36*drift,stoneEdge);' + #10 +
    '        if(walkEdge<.33)' + #10 +
    '            albedoLin=gcWalkRim(albedoLin,rockPosition.xz,walkEdge,rndLocalDx,rndLocalDy,vergePixel,drift);' + #10 +
    '        gcRoadEye=normalize(gLodToCamera);' + #10 +
    '        vec4 item=gcRoadScatter(rockPosition.xz,rndLocalDx,rndLocalDy,vergePixel,deposits*(.24+.76*drift));' + #10 +
    '        if(item.a>.002){' + #10 +
    '            albedoLin=mix(albedoLin,gc_SRGBtoLINEAR(item.rgb/item.a),item.a);' + #10 +
    '            roadColor.a=mix(roadColor.a,.89,item.a);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    // Narrow grime and contact shade at a sealed gutter. Keep line paint' + #10 +
    '    // visible and keep grass, rocks and sand off a raised stone.' + #10 +
    '    if(kerbCover>.001 && vergeEdge<.35 && vergeEdge>-.025){' + #10 +
    '        float silt=gcVergeNoise(rockPosition.xz,2.,73u);' + #10 +
    '        float gutter=(1.-smoothstep(.012,.094+.16*silt,vergeEdge))*(1.-smoothstep(.06,.27,vergePixel));' + #10 +
    '        albedoLin*=vec3(1.)-vec3(.31,.34,.38)*(gutter*kerbCover);' + #10 +
    '    }' + #10 +
    '    // One sediment / scatter evaluation per fragment, including the land' + #10 +
    '    // side of the boundary. Do not run the atlas for an opaque snow cover.' + #10 +
    '    // Take derivatives for all lanes in the quad before any edge branch.' + #10 +
    '    // The grass carries distance to the road. On the paving, use distance' + #10 +
    '    // to the chosen side, including tapers and joins of different widths.' + #10 +
    '    float grassAcross=length(vec2(dFdx(vRoadStyle.x),dFdy(vRoadStyle.x)));' + #10 +
    '    float roadEdge=unpaved ? vergeEdge : vRoadCoord.z*.5-abs(vRoadCoord.y);' + #10 +
    '    float roadAcross=length(vec2(dFdx(roadEdge),dFdy(roadEdge)));' + #10 +
    '    bool grassBank=land==0 || land==1 || land==2 || land==8 || land==9;' + #10 +
    '    bool dirtBank=unpaved && grassBank;' + #10 +
    '    bool grassLip=!unpaved && grassBank;' + #10 +
    '    float shoulder=1.-smoothstep(.12,.38,vergePixel);' + #10 +
    '    float wear=0.,landBare=0.;' + #10 +
    '    if(flatGrass && vRoadStyle.y>.5 && vRoadStyle.x<1.18 && rz_scene.w<1.){' + #10 +
    '        shoulder=gcBankCoverage(vergePixel,grassAcross);' + #10 +
    '        if(shoulder>.001){' + #10 +
    '            vec2 patchP=mod(rockPosition.xz,256.);' + #10 +
    '            float growth=gcVergeGrowthFiltered(patchP,vRoadStyle.x,vergePixel,grassAcross);' + #10 +
    '            wear=1.-growth;' + #10 +
    '        }' + #10 +
    '    }else if(dirtBank && landBlend>0. && (rz_scene.w<1. || landBlend<1.)){' + #10 +
    '        // Keep a resolved shoulder at grazing angles on both meshes.' + #10 +
    '        float fieldDistance=matId==28 ? 4.-16.*(vRoadStyle.z-roadBits) : 0.;' + #10 +
    '        if(fieldDistance<1.18)shoulder=gcBankCoverage(vergePixel,roadAcross);' + #10 +
    '        if(shoulder>.001)' + #10 +
    '            landBare=shoulder*(1.-gcTrailMargin(rockPosition.xz,vergeEdge,vergePixel,roadAcross,matId==28,fieldDistance));' + #10 +
    '    }else if(grassLip && matId>=24 && matId<=29 && vergeEdge<.82 && rz_scene.w<1.)' + #10 +
    '        shoulder=gcBankCoverage(vergePixel,roadAcross);' + #10 +
    '    bool worn=wear>.001;' + #10 +
    '    // The dirt mask includes clipped joins. Only conventional shoulders' + #10 +
    '    // require the signed-distance guard.' + #10 +
    '    if(worn || landBare>0. || (!dirtBank && !sealed && vergeEdge<.82 && vergeEdge>-.025 && shoulder>.001)){' + #10 +
    '        vec3 earth=albedoLin;' + #10 +
    '        float blend=landBlend,rough=roadColor.a;' + #10 +
    '        gcRoadEye=normalize(gLodToCamera);' + #10 +
    '        // Only hard gutters have a road tangent on both sides.' + #10 +
    '        // Never rotate the sediment pattern at a road / turf boundary.' + #10 +
    '        bool soil=worn || dirtBank;' + #10 +
    '        float slope=dot(Ngeo.xz,Ngeo.xz);' + #10 +
    '        float side=soil ? 0. : dot(Ngeo.xz,normalize(Tgeo.xz+vec2(1e-8)))*sign(vRoadCoord.y);' + #10 +
    '        gcRoadDownhill=vec2(clamp(side*16.,-1.,1.),1.-smoothstep(.0001,.004,slope));' + #10 +
    '        // At a grass/dirt boundary the road already has a coverage mask.' + #10 +
    '        // Sample the continuous exposed bed there, including its litter,' + #10 +
    '        // and use the mask just once, after both materials are lit.' + #10 +
    '        gcRoadVerge(rockPosition.xz,rndLocalDx,rndLocalDy,soil ? 0. : max(0.,vergeEdge),vergePixel,' + #10 +
    '                    dirtBank ? 1. : shoulder,soil || matId==11,worn || land>=0,unpaved,' + #10 +
    '                    worn ? vRoadStyle.xz : vec2(dirtBank ? 0. : 100.,0.),' + #10 +
    '                    gc_SunDirToward,blend,earth,rough);' + #10 +
    '        if(worn)albedoLin=mix(albedoLin,earth,wear);' + #10 +
    '        else if(dirtBank)landAlbedo=earth;' + #10 +
    '        else{' + #10 +
    '            landBlend=land>=0 ? blend*bankCover : 0.;' + #10 +
    '            albedoLin=mix(earth,albedoLin,kerbCover);' + #10 +
    '            roadColor.a=mix(rough,roadColor.a,kerbCover);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    // On paved roads the transition now extends OUT into the actual soil.' + #10 +
    '    // A separate band of opaque green on the gravel would duplicate it.' + #10 +
    '    if(grassLip)landBlend=0.;' + #10 +
    '    if(landBlend>0.){' + #10 +
    '        landGrass=grassBank;' + #10 +
    '        // The grass terrain starts with exposed soil. Carry the very same' + #10 +
    '        // sediment through the irregular dirt shoulder, then fade to the' + #10 +
    '        // distant land texture at the same footprint as the outer wear.' + #10 +
    '        if(landBare<1.){' + #10 +
    '            vec3 surface;' + #10 +
    '            gcRoadLand(land,vGroundLocalPos.xz,rndLocalDx,rndLocalDy,surface,landNormal,landMask);' + #10 +
    '            if(land==12)surface=gcPavedArea(surface,rockPosition.xz,rockPosition.xz,vergePixel,vec3(100.,100.,-1.));' + #10 +
    '            landAlbedo=mix(gc_SRGBtoLINEAR(surface),landAlbedo,landBare);' + #10 +
    '        }' + #10 +
    '        landAlbedo=mix(landAlbedo,gc_SRGBtoLINEAR(u_ground_fallback_rgb[land]),clamp(u_ground_tint_amount,0.,1.));' + #10 +
    '        if(land!=20 && land!=19 && (land<15 || land>18)){' + #10 +
    '          float halo=sampleRoadHaloFactor(vGroundObjPos);if(halo>.001)landAlbedo=mix(landAlbedo,sampleSandySoilAlbedoLinear(vGroundObjPos),halo);}' + #10 +
    '        // Both sides of a road / gravel boundary use the same grains.' + #10 +
    '        // Keep the matching land normal and roughness across the join.' + #10 +
    '        if(land==11 && !unpaved)landAlbedo=mix(albedoLin,landAlbedo,smoothstep(.12,.38,vergePixel));' + #10 +
    '        if(landGrass)gc_road_land_display.a=landBlend;' + #10 +
    '    }' + #10 +
    '#ifdef DIAG_NRMSAMPLE' + #10 +
    '    fragment_color = vec4(textureGrad(u_ground_normal_atlas, atlasUV, gradX, gradY).rgb, 1.0); return;' + #10 +
    '#endif' + #10 +
    '#ifdef DIAG_HEIGHT' + #10 +
    '    fragment_color = vec4(vec3(textureGrad(u_ground_normal_atlas, atlasUV, gradX, gradY).a), 1.0); return;' + #10 +
    '#endif' + #10 +
    '#ifdef DIAG_AO' + #10 +
    '    fragment_color = vec4(vec3(textureGrad(u_ground_mask_atlas, atlasUV, gradX, gradY).b), 1.0); return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '// #define DIAG_RAW_ALBEDO 1' + #10 +
    '#ifdef DIAG_RAW_ALBEDO' + #10 +
    '    fragment_color.rgb = diffSample.rgb;' + #10 +
    '    fragment_color.a   = 1.0;' + #10 +
    '    return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '    /* Sand/dirt road alpha cutout removed: the ground diffuse atlas is now' + #10 +
    '       fully opaque (grass is baked under the feathered road borders at' + #10 +
    '       atlas-build time), so the old screen-door / hard-alpha discards never' + #10 +
    '       fired. Dropping the discard keeps the ground shader early-Z friendly. */' + #10 +
    '' + #10 +
    '    /* Per-material tinting (linear; fallbacks are authored in sRGB-ish' + #10 +
    '       space — small approximation). */' + #10 +
    '    vec3 fallbackLin = gc_SRGBtoLINEAR(u_ground_fallback_rgb[matId]);' + #10 +
    '    albedoLin = mix(albedoLin, fallbackLin,' + #10 +
    '                    clamp(u_ground_tint_amount, 0.0, 1.0));' + #10 +
    '' + #10 +
    '' + #10 +
    '    /* Streets-gl road halo (terrain.frag:170-175). Applied ONLY to' + #10 +
    '       non-road ground so the road itself is never tinted (sits on top' + #10 +
    '       via ZIndex), water/pitches are preserved. Eligible: 0 (terrain)' + #10 +
    '       and 1..22 (landuse) except water (20), helipad (19),' + #10 +
    '       pitches (15..18). */' + #10 +
    '    bool haloEligible = (!isRoadOriented) &&' + #10 +
    '                        (matId < MAT_ROAD_SAND) &&' + #10 +
    '                        (matId != 20) && (matId != 19) &&' + #10 +
    '                        (matId < 15 || matId > 18);' + #10 +
    '    if (haloEligible) {' + #10 +
    '        float halo = sampleRoadHaloFactor(vGroundObjPos);' + #10 +
    '        if (halo > 0.001) {' + #10 +
    '            vec3 sandyLin = sampleSandySoilAlbedoLinear(vGroundObjPos);' + #10 +
    '            albedoLin = mix(albedoLin, sandyLin, halo);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    float grassFootprint=max(length(rndLocalDx),length(rndLocalDy));' + #10 +
    '    if(landBlend>0. && !landGrass)albedoLin=mix(albedoLin,landAlbedo,landBlend);' + #10 +
    '    // Terrain grass uses the canopy display transform, gravel uses scene' + #10 +
    '    // lighting. Cross-fade both lighting responses over the same sediment.' + #10 +
    '    // Sharing albedo alone leaves a conspicuous straight exposure seam.' + #10 +
    '    if(grassLip && vergeEdge<.37 && shoulder>.001){' + #10 +
    '        float fingers=vergePixel<.2 ? mix(gcVergeNoise(rockPosition.xz,4.,737u),.5,' + #10 +
    '            smoothstep(.053,.20,vergePixel)) : .5;' + #10 +
    '        float reach=.115+.25*fingers;' + #10 +
    '        gc_road_land_display.a=(1.-smoothstep(.014,reach,vergeEdge))*shoulder;' + #10 +
    '        landAlbedo=albedoLin*vec3(1.86,1.8,1.71);' + #10 +
    '        landBare=1.;' + #10 +
    '    }' + #10 +
    '#ifdef GC_BEACH_ROAD' + #10 +
    '    // A coastal sand track has no snow-plough windrow. Its pair of' + #10 +
    '    // compacted strips continues just onto the connected pavement.' + #10 +
    '    bool beachTrack=matId>=23 && matId<=27 && (matId==23 || vBeachDist<5.4);' + #10 +
    '    float beachFall=0.,beachCrust=0.,beachTread=0.,beachSide=0.,beachSnow=0.;' + #10 +
    '    if(beachTrack){' + #10 +
    '        beachFall=gcVergeNoise(rockPosition.xz,.5,1889u)-.5;' + #10 +
    '        beachCrust=gcVergeNoise(rockPosition.xz,2.,1831u)-.5;' + #10 +
    '        beachSide=abs(vGroundUV.x-.5)*2.;' + #10 +
    '        float line=beachSide-.46+.057*beachFall+.027*beachCrust;' + #10 +
    '        beachTread=(1.-smoothstep(.043,.13+.24*vergePixel,abs(line)))*' + #10 +
    '                    (1.-smoothstep(.17,.57,vergePixel));' + #10 +
    '        beachSnow=matId==23 ? 1.-smoothstep(gc_tide+3.4,gc_tide+7.,vGroundObjPos.y)*smoothstep(.05,1.9,vBeachDist)' + #10 +
    '            : 1.-smoothstep(.05,3.8,vBeachDist);' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
    '    float snow=0.;' + #10 +
    '    vec3 snowAlbedo=vec3(0.);' + #10 +
    '    if(tubePitch<1. && rz_scene.w>0.){' + #10 +
    '        // Use the display footprint along the boundary to keep a ploughed' + #10 +
    '        // edge crisp even when the camera looks almost parallel to the road.' + #10 +
    '        vec2 snowPoint=rockPosition.xz;' + #10 +
    '        vec3 field=snowDriftField(snowPoint);' + #10 +
    '        float drift=.5+.5*field.x;' + #10 +
    '        vec3 roll=snowGroundRolling(snowPoint,field,grassFootprint);' + #10 +
    '        float accumulation=clamp(.5+.43*field.x+.14*roll.z,0.,1.);' + #10 +
    '        snowAlbedo=mix(vec3(.588,.718,.858),vec3(.99,1.,1.02),accumulation);' + #10 +
    '        snow=rz_scene.w*smoothstep(.23,.77,Ngeo.y)*(1.-.84*railTop);' + #10 +
    '        vec2 bankSlope=vec2(0.);' + #10 +
    '        bool curbFace=vRoadCoord.w < -1.5;' + #10 +
    '        bool landing=matId==12 && vRoadCoord.w<-.125;'+ #10 +
    '        bool cleared=!curbFace && (isRoadOriented || proceduralRoad || landing);'+ #10 +
    '        bool besideRoad=isGrassBase && vRoadStyle.y>.5 && !cleared;' + #10 +
    '        float edge=99.;' + #10 +
    '        if(cleared){' + #10 +
    '            if(vRoadCoord.z>.05 && vRoadCoord.w>=0. && vGroundUV.x > -8.)' + #10 +
    '                edge=vRoadCoord.z*.5-abs(vRoadCoord.y);' + #10 +
    '            if(landing)edge=1.65-abs(vGroundUV.x)*10.;'+ #10 +
    '            else if(unpaved)edge=vergeEdge;'+ #10 +
    '            else if(matId==11 || matId==13)edge=min(edge,vergeEdge);' + #10 +
    '        }else if(besideRoad)edge=-vRoadStyle.x;' + #10 +
    '        vec2 dEdge=vec2(dFdx(edge),dFdy(edge));' + #10 +
    '        float across=length(dEdge);' + #10 +
    '        float cover=.018;' + #10 +
    '        float rubble=0.;' + #10 +
    '#ifdef GC_BEACH_ROAD' + #10 +
    '        float ploughed=1.-beachSnow;' + #10 +
    '#else' + #10 +
    '        const float ploughed=1.;' + #10 +
    '#endif' + #10 +
    '        if(abs(edge)<1.50 && (cleared || besideRoad) && ploughed>.001){' + #10 +
    '            float det=rndLocalDx.x*rndLocalDy.y-rndLocalDx.y*rndLocalDy.x;' + #10 +
    '            vec2 unitEdge=dEdge.x*rndLocalDy-dEdge.y*rndLocalDx;' + #10 +
    '            unitEdge=vec2(unitEdge.y,-unitEdge.x)*sign(det);' + #10 +
    '            float gradient=length(unitEdge);' + #10 +
    '            unitEdge/=max(gradient,1.e-7);' + #10 +
    '            // Slivers and road corners are not always signed-distance fields.' + #10 +
    '            float valid=smoothstep(.04,.76,gradient/max(abs(det),1.e-10));' + #10 +
    '            float fringe=1.-smoothstep(.12,1.11,abs(edge+.12));' + #10 +
    '            float smallPixel=min(grassFootprint,sqrt(abs(det))*1.6);' + #10 +
    '            vec3 debris=vec3(0.);' + #10 +
    '            if(fringe>0. && grassFootprint<.26)' + #10 +
    '                debris=snowDebris(snowPoint,mix(smallPixel,grassFootprint,.35));' + #10 +
    '            rubble=fringe*debris.z;' + #10 +
    '            float noisyEdge=edge-.098*rubble*smoothstep(.0,.13,abs(edge));' + #10 +
    '            vec4 bank=snowPlough(snowPoint,noisyEdge,drift,grassFootprint,across);' + #10 +
    '            // At a clipped verge the distance can be constant on one triangle.' + #10 +
    '            // Only the directed ridge needs a reliable cross-road gradient.' + #10 +
    '            // Keep the world-space granules continuous through both sides.' + #10 +
    '            // Loose dirt has a churned apron on the road side of the bank.' + #10 +
    '            // Its clipped strips do not carry a crossfall direction.' + #10 +
    '            float rimSlope=unpaved ? 0. : valid*smoothstep(.022,.105,abs(edge));' + #10 +
    '            bankSlope=.77*bank.z*rimSlope*unitEdge+fringe*debris.xy*1.52;' + #10 +
    '            float soiled=bank.w*clamp(1.-1.14*rubble,.0,2.38)*ploughed;' + #10 +
    '            snowAlbedo*=vec3(1.)-soiled*vec3(.87,.98,1.16);' + #10 +
    '            snowAlbedo*=1.+ploughed*clamp(.155*rubble,-.33,.16);' + #10 +
    '            if(cleared){' + #10 +
    '                float rim=unpaved ? 1. : 1.-roadJoin;' + #10 +
    '                float wet=(1.-bank.x)*bank.y*rz_scene.w*rim*ploughed;' + #10 +
    '                bankSlope*=rim;' + #10 +
    '                albedoLin*=1.-.57*wet;' + #10 +
    '                roadColor.a=mix(roadColor.a,.36,wet);' + #10 +
    '                cover=mix(cover,1.,bank.x*rim);' + #10 +
    '            }' + #10 +
    '        }' + #10 +
    '        if(curbFace)snow*=.84;' + #10 +
    '        else if(cleared){' + #10 +
    '            // Compressed snow leaves a darker, smoother melt film on' + #10 +
    '            // exposed pavement. Keep the aggregate, joints and lane paint.' + #10 +
    '            float damp=rz_scene.w*(1.-landBlend)*(1.-cover)*smoothstep(.2,.8,drift);' + #10 +
    '            if(!unpaved) {' + #10 +
    '                albedoLin*=mix(vec3(1.),vec3(.72,.76,.81),.41*rz_scene.w+.59*damp);' + #10 +
    '                roadColor.a=mix(roadColor.a,min(roadColor.a,.57),.48*damp);' + #10 +
    '            }' + #10 +
    '#ifdef GC_BEACH_ROAD' + #10 +
    '            if(beachSnow>0.){' + #10 +
    '                float shoulderDrift=smoothstep(.55,.95,beachSide+.19*beachFall+.11*beachCrust);' + #10 +
    '                float churn=clamp(.65+.13*drift+.19*beachFall+.16*beachCrust-.46*beachTread,.14,.95);' + #10 +
    '                cover=mix(cover,mix(churn,1.,shoulderDrift),beachSnow);' + #10 +
    '                snowAlbedo*=1.-beachSnow*(1.-shoulderDrift)*(.078+.17*beachTread);' + #10 +
    '                bankSlope*=1.-beachSnow;' + #10 +
    '            }' + #10 +
    '#endif' + #10 +
    '            snow*=max(landBlend,cover);' + #10 +
    '            gp_mask*=1.-snow;' + #10 +
    '        }' + #10 +
    '        if(matId==20)snowAlbedo=vec3(.36,.56,.66);' + #10 +
    '        else if(snow>.04){' + #10 +
    '            float depth=smoothstep(.54,.92,snow*(.76+.24*drift));' + #10 +
    '            vec3 shape=snowRelief(snowPoint,grassFootprint,depth,true,field);' + #10 +
    '            if(snow>.18 && grassFootprint<.046 && gc_paw_marks[0].w>.5)' + #10 +
    '                shape+=smoothstep(.18,.67,snow)*gcSnowPaws(vGroundLocalPos,grassFootprint);' + #10 +
    '            vec3 n=snowNormal(Ngeo,shape.xy+roll.xy+bankSlope);' + #10 +
    '            snowAlbedo*=vec3(1.)-shape.z*vec3(1.,.88,.72);' + #10 +
    '            if(pavingContact.x<.42)' + #10 +
    '                snowAlbedo*=gcPavingSnow(snowPoint,grassFootprint,pavingContact.x,drift);' + #10 +
    '            vec3 light=normalize(gc_SunDirToward);' + #10 +
    '            float daylight=(1.-smoothstep(.01,.14,rz_daylight.y))*smoothstep(.027,.135,light.y);' + #10 +
    '            gc_snowCover=snow*daylight;' + #10 +
    '            gc_snowRelight=gc_snowCover*(max(dot(n,light),0.)-max(dot(Ngeo,light),0.));' + #10 +
    '            gc_snowSpark=snow*snowGlint(snowPoint,grassFootprint,n,light,normalize(gLodToCamera),daylight);' + #10 +
    '        }' + #10 +
    '        // Snow must have one exposure on both sides of the clearing line.' + #10 +
    '        // In display-space grass mode keep the uncovered road in the PBR' + #10 +
    '        // pass. Composite snow once, through the ground shadow hook.' + #10 +
    '#ifndef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '        // A gravel shoulder can be an independent land polygon (no road' + #10 +
    '        // coordinates). Include every snow-covered PBR base except ice.' + #10 +
    '        if(!gc_grass_display_active && snow>0. && matId!=20){' + #10 +
    '            // Mix snow with soil in linear light just as on the field.' + #10 +
    '            // Only snow over the uncovered road needs a separate layer.' + #10 +
    '            float bank=gc_road_land_display.a;' + #10 +
    '            float opacity=bank+(1.-bank)*snow;' + #10 +
    '            vec3 coverRGB=vec3(0.);' + #10 +
    '            if(bank<1. || snow>=1.)coverRGB=gcGrassDisplayColor(snowAlbedo,vGroundLocalPos.xz,grassFootprint,0.);' + #10 +
    '            if(bank>0. && snow<1.){' + #10 +
    '                vec3 soil=gcGrassDisplayColor(mix(landAlbedo,snowAlbedo,snow),vGroundLocalPos.xz,grassFootprint,landBare);' + #10 +
    '                coverRGB=mix(coverRGB,soil,bank/max(.0001,opacity));' + #10 +
    '            }' + #10 +
    '            gc_road_land_display=vec4(coverRGB,opacity);' + #10 +
    '        }else' + #10 +
    '#endif' + #10 +
    '        {' + #10 +
    '            albedoLin=mix(albedoLin,snowAlbedo,snow);' + #10 +
    '            if(gc_road_land_display.a>0.)gc_road_land_display.rgb=gcGrassDisplayColor(' + #10 +
    '                mix(landAlbedo,snowAlbedo,rz_scene.w),vGroundLocalPos.xz,grassFootprint,landBare);' + #10 +
    '        }' + #10 +
    '    }' + #10 +
    '    if(gc_road_land_display.a>0. && rz_scene.w==0.)gc_road_land_display.rgb=gcGrassDisplayColor(landAlbedo,vGroundLocalPos.xz,grassFootprint,landBare);' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '    // Native lighting applies the surface response in its shadowed sun pass.' + #10 +
    '    if(snow>.04)gc_road_land_display.a=0.;' + #10 +
    '#endif' + #10 +
    '    if (flatGrass) {' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '        if(snow>.04){fragment_color=vec4(albedoLin,1.);return;}' + #10 +
    '#endif' + #10 +
    '        fragment_color=vec4(gcGrassDisplayColor(albedoLin,vGroundLocalPos.xz,grassFootprint,wear*shoulder),1.0);' + #10 +
    '        gc_grass_display=fragment_color.rgb;' + #10 +
    '        // Shadow collection and display-space output still use the usual hooks.' + #10 +
    '        return;' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    /* TBN from screen-space derivatives. Skipped in far LOD' + #10 +
    '       (useNormalMap=false) since nrmSample is flat default and result' + #10 +
    '       simplifies to worldN = vGroundNormalOS. Saves 4 derivatives +' + #10 +
    '       3×3 mul per far fragment.' + #10 +
    '' + #10 +
    '       CRITICAL: dFdx/dFdy calls are hoisted OUT of the useNormalMap' + #10 +
    '       branch. Otherwise, fragments straddling the nearDist boundary' + #10 +
    '       within a single 2×2 quad take different branches → the' + #10 +
    '       derivative ops execute under non-uniform control flow → GLSL' + #10 +
    '       leaves the result undefined (NVIDIA returns NaN/junk in' + #10 +
    '       practice). NaN T/B → corrupt worldN → dot(N,L)<0 → black' + #10 +
    '       fragments. Exactly the symptom of a black ring along the' + #10 +
    '       LOD boundary around the camera. Computing derivatives' + #10 +
    '       unconditionally is well-defined and costs ~nothing on far' + #10 +
    '       fragments (results are simply discarded). */' + #10 +
    '    /* worldN reuses the geometric TBN built above the texture taps;' + #10 +
    '       nrmSample was read at atlasUV. */' + #10 +
    '    vec3 worldN;' + #10 +
    '    if (useNormalMap) {' + #10 +
    '        vec3 nrmTS = nrmSample * 2.0 - 1.0;' + #10 +
    '        /* НОРМАЛЬ ЗА блочным поворотом НЕ вращаем (было transpose(rndR)):' + #10 +
    '           матрица применялась ПОСЛЕ выборки и переживала любой mip; DC-смещение' + #10 +
    '           среднего xy карты нормалей наклонялось у каждого блока по-своему =>' + #10 +
    '           разный средний N·L => блоки темнее/светлее с любого ракурса.' + #10 +
    '           Цена отказа — направления бампов не следуют за поворотом diffuse —' + #10 +
    '           для изотропных материалов неразличима и усредняется на mip-уровнях. */' + #10 +
    '        nrmTS.xy *= u_ground_normal_strength;' + #10 +
    '        mat3 TBN = mat3(Tgeo, Bgeo, Ngeo);' + #10 +
    '        worldN = normalize(TBN * nrmTS);' + #10 +
    '    } else {' + #10 +
    '        worldN = normalize(Ngeo);' + #10 +
    '    }' + #10 +
    '#ifdef DIAG_WORLDN' + #10 +
    '    fragment_color = vec4(worldN * 0.5 + 0.5, 1.0); return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '    /* PBR setup (streets-gl shading.frag:337-355). */' + #10 +
    '    /* Roughness from the mask atlas R channel (textureGrad: same atlas' + #10 +
    '       UV + gradients as diffuse/normal). Maskless materials carry their' + #10 +
    '       constant Roughness baked into the cell, so this is uniform-free.' + #10 +
    '       u_ground_roughness[] is left attached but no longer read here. */' + #10 +
    '    vec4 maskSample;' + #10 +
    '    if (pathPavers || roadSetts) maskSample=vec4(.88,0.,1.,1.);' + #10 +
    '    else if (proceduralRoad) maskSample=vec4(roadColor.a,0.0,roadNormal.z,1.0);' + #10 +
    '    else {maskSample=vec4(0);if(GC_SKIP_ZERO==0 || rndW.x>0.0)maskSample=textureGrad(u_ground_mask_atlas,atlasUV,gradX,gradY);}' + #10 +
    '    if (rndOn > 0.5) {' + #10 +
    '        maskSample *= rndW.x;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.y>0.0)maskSample += textureGrad(u_ground_mask_atlas, rndAUV1, rndGX1, rndGY1) * rndW.y;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.z>0.0)maskSample += textureGrad(u_ground_mask_atlas, rndAUV2, rndGX2, rndGY2) * rndW.z;' + #10 +
    '        if(GC_SKIP_ZERO==0 || rndW.w>0.0)maskSample += textureGrad(u_ground_mask_atlas, rndAUV3, rndGX3, rndGY3) * rndW.w;' + #10 +
    '    }' + #10 +
    '    maskSample=mix(maskSample,vec4(u_ground_roughness[matId],u_ground_metallic[matId],1.0,1.0),atlasFar);' + #10 +
    '    if(matId==30)maskSample.r=mix(.89,.38,railTop);' + #10 +
    '    if(retaining)maskSample.r=.86;' + #10 +
    '    maskSample.r=mix(maskSample.r,0.9,sidewalkCurb.x);' + #10 +
    '    maskSample.b=mix(maskSample.b,sidewalkCurb.z,sidewalkCurb.x);' + #10 +
    '    vec3 grassAlbedoLin=albedoLin;' + #10 +
    '    if(landBlend>0. && !landGrass){' + #10 +
    '      vec3 landN=landNormal*2.-1.;landN.xy*=u_ground_normal_strength;' + #10 +
    '      vec3 landT=normalize(vec3(Ngeo.y,-Ngeo.x,0.));' + #10 +
    '      landN=useNormalMap ? normalize(mat3(landT,cross(Ngeo,landT),Ngeo)*landN) : Ngeo;' + #10 +
    '      worldN=normalize(mix(worldN,landN,landBlend));maskSample=mix(maskSample,landMask,landBlend);' + #10 +
    '    }' + #10 +
    '    if (rockWeight>0.001) {' + #10 +
    '        vec3 rockAlbedo,rockNormal; vec2 rockSurface;' + #10 +
    '#ifdef GC_COASTAL_SAND' + #10 +
    '        gcHeadland(rockPosition,Ngeo,rockFootprint,dp1,dp2,rockAlbedo,rockNormal,rockSurface);' + #10 +
    '#else' + #10 +
    '        gcRockMaterial(rockPosition,Ngeo,normalize(gLodToCamera),rockFootprint,' + #10 +
    '            length(gLodToCamera),dp1,dp2,rockAlbedo,rockNormal,rockSurface);' + #10 +
    '#endif' + #10 +
    '        float blendRock=isGrassBase ? 1.0 : rockWeight;' + #10 +
    '        albedoLin=mix(albedoLin,mix(gc_SRGBtoLINEAR(rockAlbedo),snowAlbedo,snow),blendRock);' + #10 +
    '        worldN=normalize(mix(worldN,rockNormal,blendRock));' + #10 +
    '        maskSample=mix(maskSample,vec4(rockSurface.x,0.0,rockSurface.y,1.0),blendRock);' + #10 +
    '    }' + #10 +
    {$I shaders/ground_coastal_sand.glsl.inc}
    '    float perceptualRoughness = mix(clamp(maskSample.r, 0.04, 1.0),.94,snow);' + #10 +
    '    // Stones smaller than a pixel are a rough layer, not isolated' + #10 +
    '    // polished facets. Use the same footprint on both sides of a verge.' + #10 +
    '    float gravel=(1.-snow)*(1.-rockWeight)*' + #10 +
    '        mix(matId==11 ? 1. : 0.,land==11 ? 1. : 0.,landBlend);' + #10 +
    '    if(gravel>.001){' + #10 +
    '      float unresolved=smoothstep(.014,.092,vergePixel);' + #10 +
    '      worldN=normalize(mix(worldN,Ngeo,gravel*(.14+.66*unresolved)));' + #10 +
    '      perceptualRoughness=mix(perceptualRoughness,' + #10 +
    '          max(perceptualRoughness,.82+.12*unresolved),gravel);' + #10 +
    '    }' + #10 +
    '    // The daylight post pass knows the actual lamp visibility. Convey only' + #10 +
    '    // the worn asphalt response through the existing opaque screen channel.' + #10 +
    '    // The painterly pass also needs a pavement ID at noon. Skip the' + #10 +
    '    // gloss calculation when there are no active lamps.' + #10 +
    '    if(castle_ScreenEmission && snow<.20 && !unpaved && vRoadCoord.w>=-1.5 &&' + #10 +
    '       (matId==13 || (matId>=24 && matId<=27))) {' + #10 +
    '      if(rz_daylight.z<=.001)gc_pavement=landBlend<.5 ? 0. : -1.;' + #10 +
    '      else {' + #10 +
    '        float polished=1.-smoothstep(.59,.96,perceptualRoughness);' + #10 +
    '        float detail=1.-smoothstep(.022,.14,vergePixel);' + #10 +
    '        float relief=clamp(dot(nrmSample.xy-vec2(.5),vec2(4.3,3.8)),-.24,.24);' + #10 +
    '        float gloss=clamp(.19+.28*polished+relief*detail,.055,.59);' + #10 +
    '        gc_pavement=mix(gloss,.99,gp_mask)*(1.-landBlend)*(1.-smoothstep(.03,.20,snow));' + #10 +
    '      }' + #10 +
    '    }' + #10 +
    '#ifdef DIAG_ROUGH' + #10 +
    '    fragment_color = vec4(vec3(perceptualRoughness), 1.0); return;' + #10 +
    '#endif' + #10 +
    '    /* Ambient occlusion baked into mask.b (1.0 = none, so legacy mats are' + #10 +
    '       unaffected — their cells carry B=255). */' + #10 +
    '    float ao                  = maskSample.b;' + #10 +
    '    float metallic = matId==30 ? .63*railTop*(1.-snow) : clamp(u_ground_metallic [matId],0.,1.);' + #10 +
    '    float reflectanceF0       = 0.04;  /* dielectric default */' + #10 +
    '    vec3  F0           = mix(vec3(reflectanceF0), albedoLin, metallic);' + #10 +
    '    vec3  diffuseColor = albedoLin * (vec3(1.0) - F0) * (1.0 - metallic);' + #10 +
    '    float alphaRough   = perceptualRoughness * perceptualRoughness;' + #10 +
    '    float reflMax      = max(max(F0.r, F0.g), F0.b);' + #10 +
    '    vec3  F90          = vec3(clamp(reflMax * 50.0, 0.0, 1.0));' + #10 +
    '' + #10 +
    '    /* Directional sun via Cook-Torrance GGX (shading.frag:130). */' + #10 +
    '    vec3  L = normalize(gc_SunDirToward);' + #10 +
    '    vec3  V = normalize(gLodToCamera); /* real view (was const VIEW_DIR) */' + #10 +
    '    vec3  H = normalize(L + V);' + #10 +
    '    float NdotL = clamp(dot(worldN, L), 0.0, 1.0);' + #10 +
    '    float NdotV = clamp(dot(worldN, V), 0.0, 1.0);' + #10 +
    '    float NdotH = clamp(dot(worldN, H), 0.0, 1.0);' + #10 +
    '    float VdotH = clamp(dot(V,      H), 0.0, 1.0);' + #10 +
    '#ifdef DIAG_SUN' + #10 +
    '    fragment_color = vec4(vec3(NdotL), 1.0); return;' + #10 +
    '#endif' + #10 +
    '#ifdef DIAG_SUNDIR' + #10 +
    '    fragment_color = vec4(L * 0.5 + 0.5, 1.0); return;' + #10 +
    '#endif' + #10 +
    '' + #10 +
    '    vec3 directLight = vec3(0.0);' + #10 +
    '    if (NdotL > 0.0 || NdotV > 0.0 || gravel>.001) {' + #10 +
    '        vec3  F   = specularReflection(F0, F90, VdotH);' + #10 +
    '        float lightCos=NdotL,eyeCos=NdotV,halfCos=NdotH;' + #10 +
    '        float visibility=1.;' + #10 +
    '        if(gravel>.001){' + #10 +
    '          // A pixel looking across a bed of stones integrates the' + #10 +
    '          // reflection of multiple facets. Preserve resolved diffuse relief.' + #10 +
    '          float nl=dot(Ngeo,L),nv=dot(Ngeo,V);' + #10 +
    '          float horizon=max(0.,min(nl,nv));' + #10 +
    '          float average=gravel*max(1.-smoothstep(.0,.4,horizon),' + #10 +
    '                                    smoothstep(.015,.085,vergePixel));' + #10 +
    '          lightCos=max(0.,mix(dot(worldN,L),nl,average));' + #10 +
    '          eyeCos=max(0.,mix(dot(worldN,V),nv,average));' + #10 +
    '          halfCos=mix(NdotH,max(0.,dot(Ngeo,H)),average);' + #10 +
    '          visibility=mix(1.,horizon/(horizon+.19),gravel);' + #10 +
    '        }' + #10 +
    '        float Vis = visibilityOcclusion(alphaRough, lightCos, eyeCos);' + #10 +
    '        float D   = microfacetDistribution(alphaRough, halfCos);' + #10 +
    '        vec3 diffuseContrib = (vec3(1.)-F)*diffuseColor/PI;' + #10 +
    '        vec3 specContrib = F*Vis*D*u_ground_spec_boost;' + #10 +
    '        directLight = (NdotL*diffuseContrib+lightCos*visibility*specContrib)' + #10 +
    '                    * SUN_COLOR * SUN_INTENSITY;' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    /* Ambient (streets-gl shading.frag:407 — 0.3 × diffuse). */' + #10 +
    '    vec3 ambient = diffuseColor * u_ground_ambient * ao;' + #10 +
    '' + #10 +
    '    /* Ground fragments are not darkened here — building shadows are' + #10 +
    '       applied by the separate per-chunk shadow-mask overlay effect' + #10 +
    '       (SHADOW_MASK_FS), which samples the top-down coverage mask. */' + #10 +
    '    vec3 colorLin = directLight + ambient;' + #10 +
    '' + #10 +
    '    /* Scene exposure — lifts the whole composite uniformly (preserves' + #10 +
    '       material contrast) so grass/roads sit at a daylight level matching' + #10 +
    '       the instanced vegetation; Reinhard below still tames the bright end. */' + #10 +
    '    colorLin *= u_ground_exposure;' + #10 +
    '    // Water owns its animated lighting in fragment_modify. The late' + #10 +
    '    // ground resolve must not replace its waves/reflections with dry albedo.' + #10 +
    '#if defined(GC_COASTAL_SAND) && !defined(GC_GRASS_NATIVE_LIGHTING)' + #10 +
    '    // Sand and rock use the same light and shadow solve on both sides' + #10 +
    '    // of the mesh seam. Only the remaining turf uses canopy display RGB.' + #10 +
    '    bool mixCoast=isGrassBase && rockWeight>0. && snow<.001 && rz_scene.x>.5;' + #10 +
    '    if(mixCoast)gc_grass_display_active=false;' + #10 +
    '#endif' + #10 +
    '    if(rz_scene.x>.5 && !gc_grass_display_active && matId!=20){' + #10 +
    '      gc_scene_direct=directLight*(rzSceneSun()/(SUN_COLOR*SUN_INTENSITY));' + #10 +
    '      gc_scene_indirect=diffuseColor*rzSceneSky(worldN)*ao;gc_scene_valid=true;' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '      if(snow>.04)gc_scene_valid=false;' + #10 +
    '#endif' + #10 +
    '    }' + #10 +
    '' + #10 +
    '    if(tubePitch>1.){' + #10 +
    '        // -2 is a covered lane. Its baked lamp wash survives night grading.' + #10 +
    '        gc_pavement=-2.;' + #10 +
    '        // Two ceiling rails, tied to the exact stations of EmitLining.' + #10 +
    '        // Fade to their mean irradiance once individual pools are subpixel.' + #10 +
    '        float ds=(fract((vRoadCoord.x-1.7)/tubePitch+.5)-.5)*tubePitch;' + #10 +
    '        float side=.5*vRoadCoord.z-min(1.76,.21*vRoadCoord.z);' + #10 +
    '        vec2 dt=vec2(side+vRoadCoord.y,side-vRoadCoord.y);' + #10 +
    '        vec2 lamp=1./(1.+.117*ds*ds+.221*dt*dt);' + #10 +
    '        vec2 mean=1./(1.+.008*tubePitch*tubePitch+.221*dt*dt);' + #10 +
    '        float wash=dot(mix(lamp,mean,smoothstep(.12,.45,gp_pixel/tubePitch)),vec2(1.));' + #10 +
    '        colorLin=diffuseColor*ao*(vec3(.51,.443,.354)+vec3(.85,.669,.419)*wash);' + #10 +
    '        // A small spread of the luminaire glints on rough asphalt.' + #10 +
    '        colorLin+=vec3(.012,.0095,.007)*(.6+wash);' + #10 +
    '        gc_scene_valid=rz_scene.x>.5;' + #10 +
    '        gc_scene_direct=vec3(0.);' + #10 +
    '        gc_scene_indirect=colorLin;' + #10 +
    '    }' + #10 +
    '    /* Reinhard tone map. */' + #10 +
    '    vec3 colorTM = colorLin / (colorLin + vec3(1.0));' + #10 +
    '' + #10 +
    '    /* Linear → sRGB. */' + #10 +
    '    fragment_color.rgb = gc_LINEARtoSRGB(colorTM);' + #10 +
    '    if (isGrassBase' + #10 +
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '        && snow<=.04' + #10 +
    '#endif' + #10 +
    '    ) {' + #10 +
    '        vec3 grassRGB=gcGrassDisplayColor(grassAlbedoLin,vGroundLocalPos.xz,grassFootprint,0.);' + #10 +
    '#if defined(GC_COASTAL_SAND) && !defined(GC_GRASS_NATIVE_LIGHTING)' + #10 +
    '        if(mixCoast)gc_road_land_display=vec4(grassRGB,1.-rockWeight);' + #10 +
    '#endif' + #10 +
    '        fragment_color.rgb=mix(grassRGB,fragment_color.rgb,rockWeight);' + #10 +
    '    }' + #10 +
    '    if (isGrassBase || matId==10) gc_grass_display=fragment_color.rgb;' + #10 +
    '    fragment_color.a   = 1.0;' + #10 +
    '}' + #10 +
    {$endif}
    'void PLUG_fragment_modify(inout vec4 color) {' + #10 +
    '    if (!gc_grass_display_active && !gc_scene_valid) gc_grass_applyShadow(color);' + #10 +
    '}' + #10 +
    'void PLUG_fragment_end(inout vec4 color) {' + #10 +
    '    if(rz_ground_capture>.5){color=gp_request;return;}' + #10 +
    '    // Sample the atlas once after static and moving coverage have accumulated.' + #10 +
    '    float sunVisibility=1.;' + #10 +
    '    if(gc_scene_valid || gc_snowCover>0. || gc_grass_display_active || gc_road_land_display.a>0.)' + #10 +
    '        sunVisibility-=gc_shadowCoverage();' + #10 +
    '    // The canopy already has display-space lighting. Its base and the' + #10 +
    '    // grass at the road margin must receive the same skylight as the blades.' + #10 +
    '    if(gc_grass_display_active)' + #10 +
    '        color.rgb=gcTurfShade(gc_grass_display,1.-sunVisibility);' + #10 +
    '    if(gc_scene_valid)color.rgb=rzSceneDisplay(gc_scene_direct*sunVisibility+gc_scene_indirect);' + #10 +
    '    if(gc_road_land_display.a>0.){' + #10 +
    '      vec3 land=gcTurfShade(gc_road_land_display.rgb,1.-sunVisibility);' + #10 +
    '      color.rgb=mix(color.rgb,land,gc_road_land_display.a);' + #10 +
    '    }' + #10 +
    '#ifndef GC_GRASS_NATIVE_LIGHTING' + #10 +
    '    if(gc_snowCover>0.){' + #10 +
    '        float sun=sunVisibility*clamp(rz_light.x*.25,0.,1.);' + #10 +
    '        // Winter skylight is blue in occluded areas. Keep the sky' + #10 +
    '        // contribution when the bank faces away from the sun.' + #10 +
    '        vec3 skyFill=mix(vec3(.90,.976,1.135),vec3(1.055,1.05,1.063),sunVisibility);' + #10 +
    '        color.rgb*=mix(vec3(1.),skyFill,gc_snowCover);' + #10 +
    '        float exposure=gc_snowRelight*sun;' + #10 +
    '        float fill=exposure/(1.+abs(exposure)*2.65);' + #10 +
    '        color.rgb*=1.+mix(vec3(1.34,1.13,.77),vec3(.95,.91,.77),step(0.,fill))*fill;' + #10 +
    '        color.rgb=mix(color.rgb,vec3(1.,.985,.95),min(.86,gc_snowSpark*2.4)*sun);' + #10 +
    '    }' + #10 +
    '#endif' + #10 +
    '    vec2 bankDx=dFdx(vGroundLocalPos.xz), bankDy=dFdy(vGroundLocalPos.xz);' + #10 +
    '    if(vRoadStyle.w < -6.42 && vRoadCoord.z==0. && rz_scene.w<.56){' + #10 +
    '        float pixel=max(length(bankDx),length(bankDy));' + #10 +
    '        vec2 phase=mod(mod(gc_ground_origin.xz,4096.)+gc_ground_origin_low.xz,4096.);' + #10 +
    '        float alignment=smoothstep(.04,.65,length(vRoadCoord.xy));' + #10 +
    '        color.rgb=gcWaterBank(color.rgb,vGroundLocalPos.xz+phase,max(0.,8.+vRoadStyle.w),' + #10 +
    '            alignment,abs(vGroundMaterialId-20.)<.5,pixel,normalize(gc_SunDirToward),1.-gc_shadowCoverage());' + #10 +
    '    }' + #10 +
    '    if(gc_pavement>=0.)color.a=rzPackRoad(gc_pavement);' + #10 +
    '    if(castle_ScreenEmission){' + #10 +
    '        if(gc_pavement< -1.5)color.a=rzPackLight(.91);' + #10 +
    '        else if(gp_openWater)color.a=235./255.;' + #10 +
    '        else if(gp_probe>.5 && gp_mask>.36 && dot(gLodToCamera,gLodToCamera)<784.)' + #10 +
    '            color.a=236./255.;' + #10 +
    '    }' + #10 +
    '    if(gp_mask>.001)color.rgb=mix(color.rgb,gpWaterFilm(color.rgb,gp_normal,normalize(gLodToCamera),normalize(gc_SunDirToward)),gp_mask);' + #10 +
    '}' + #10;
  Result:=Result+#10+
    '#ifdef GC_GRASS_NATIVE_LIGHTING' + #10 +
    'vec3 direction_world_to_eye_space(vec3 d);' + #10 +
    'void PLUG_light_scale(inout float scale,const in vec3 normal_eye,const in vec3 light_dir){' + #10 +
    '    float sun=smoothstep(.985,.998,dot(normalize(light_dir),normalize(direction_world_to_eye_space(gc_SunDirToward))));' + #10 +
    '    scale*=1.+sun*(gc_snowRelight+gc_snowSpark*3.);' + #10 +
    '}' + #10 +
    '#endif' + #10;
  if GetEnvironmentVariable('REZVIVO_LEGACY_ZERO_WEIGHTS')='1' then
    Result := '#define GC_SKIP_ZERO 0'+#10+Result
  else Result := '#define GC_SKIP_ZERO 1'+#10+Result;
end;


{ PNG loading helpers (shared by diffuse + normal atlas paths) }

{ Per-pixel copy from any TCastleImage descendant into a fresh
  TRGBAlphaImage. Fallback for sources that TRGBAlphaImage.Assign
  rejects (e.g. 16-bit PNGs decoded as TRGBAlphaFloatImage). About
  200 ns per pixel — fine for ~32 startup tiles. }

{ PNG-лоадер ячейки: общий AtlasLoadPngForTile из Osm3dCompositeAtlas
  (бывшие CopyViaColors / LoadPngForTile перенесены туда). }

function DefaultGroundAtlasLayout: TGroundAtlasLayout;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(478);{$ENDIF}
  Result.GridCols   := 8;
  Result.GridRows   := 4;
  Result.TilePixels := DEF_GROUND_ATLAS_TILE_PIXELS;
end;

function BuildCompositeIFS(Composite: TGroundCompositeMesh;
  const AUVAttrName, ANormalAttrName: string;
  ASolid, AKeepStandardUV, AllowNormalAlias: Boolean): TIndexedFaceSetNode;
var
  EntRef: TPoolVertexArray;
  VtRef:  TCompositeVertexArray;
  IRef:   TMeshIndexArray;
  MRef:   TMaterialIdArray;
  VC, TriCount, I, TriIdx: Integer;
  Positions: TStaticVec3Array;
  Normals:   TStaticVec3Array;
  UVs:       TStaticVec2Array;
  CoordIdx:  TStaticIndexArray;
  MatIdValues:  TStaticFloatArray;
  UVValues:     TStaticFloatArray;
  NormalValues: TStaticFloatArray;
  PE: ^TPoolVertex;
  UVI: TVector2;
  CoordNode: TCoordinateNode;
  NormalNode: TNormalNode;
  TexCoordNode: TTextureCoordinateNode;
  MatIdAttr, UVAttr, NormalAttr: TFloatVertexAttributeNode;
begin
  Result := nil;
  if (Composite = nil) or (Composite.VertexCount = 0) or
     (Composite.TriangleCount = 0) then Exit;

  EntRef   := Composite.Pool.Entries;
  VtRef    := Composite.Verts;
  IRef     := Composite.Indices;
  MRef     := Composite.MaterialIds;
  VC       := Composite.VertexCount;
  TriCount := Composite.TriangleCount;

  Positions := nil; Normals := nil; UVs := nil; CoordIdx := nil;
  MatIdValues := nil; UVValues := nil; NormalValues := nil;
  SetLength(Positions,    VC);
  SetLength(Normals,      VC);
  if AKeepStandardUV then SetLength(UVs, VC);
  SetLength(MatIdValues,  VC);
  SetLength(UVValues,     VC * 2);
  AllowNormalAlias:=AllowNormalAlias and StaticNormalAliasAvailable and (ANormalAttrName<>'');
  if not AllowNormalAlias then SetLength(NormalValues, VC * 3);
  SetLength(CoordIdx,     TriCount * 4);

  for I := 0 to VC - 1 do
  begin
    PE  := @EntRef[VtRef[I].PoolIdx];
    UVI := VtRef[I].UV;
    Positions[I]   := PE^.Position;
    Normals[I]     := PE^.Normal;
    if AKeepStandardUV then UVs[I] := UVI;
    MatIdValues[I] := MRef[I];
    UVValues[I * 2]     := UVI.X;
    UVValues[I * 2 + 1] := UVI.Y;
    if not AllowNormalAlias then begin
      NormalValues[I * 3]     := PE^.Normal.X;
      NormalValues[I * 3 + 1] := PE^.Normal.Y;
      NormalValues[I * 3 + 2] := PE^.Normal.Z;
    end;
  end;

  for TriIdx := 0 to TriCount - 1 do
  begin
    CoordIdx[TriIdx * 4    ] := LongInt(IRef[TriIdx * 3    ]);
    CoordIdx[TriIdx * 4 + 1] := LongInt(IRef[TriIdx * 3 + 1]);
    CoordIdx[TriIdx * 4 + 2] := LongInt(IRef[TriIdx * 3 + 2]);
    CoordIdx[TriIdx * 4 + 3] := -1;
  end;

  CoordNode := TCoordinateNode.Create;
  ConsumeStaticField(CoordNode.FdPoint, Positions);
  NormalNode := TNormalNode.Create;
  ConsumeStaticField(NormalNode.FdVector, Normals);
  TexCoordNode := nil;
  if AKeepStandardUV then
  begin
    TexCoordNode := TTextureCoordinateNode.Create;
    ConsumeStaticField(TexCoordNode.FdPoint, UVs);
  end;

  Result := TIndexedFaceSetNode.Create;
  Result.Coord           := CoordNode;
  Result.Normal          := NormalNode;
  Result.NormalPerVertex := True;
  Result.Solid           := ASolid;
  Result.TexCoord        := TexCoordNode;
  ConsumeStaticField(Result.FdCoordIndex, CoordIdx);

  MatIdAttr := TFloatVertexAttributeNode.Create;
  MatIdAttr.NameField     := 'materialId';
  MatIdAttr.NumComponents := 1;
  ConsumeStaticField(MatIdAttr.FdValue, MatIdValues);

  UVAttr := TFloatVertexAttributeNode.Create;
  UVAttr.NameField     := AUVAttrName;
  UVAttr.NumComponents := 2;
  ConsumeStaticField(UVAttr.FdValue, UVValues);

  if AllowNormalAlias then begin
    Result.SetAttrib([MatIdAttr,UVAttr]);
    SetStaticNormalAlias(Result,ANormalAttrName);
  end else begin
    NormalAttr := TFloatVertexAttributeNode.Create;
    NormalAttr.NameField     := ANormalAttrName;
    NormalAttr.NumComponents := 3;
    ConsumeStaticField(NormalAttr.FdValue, NormalValues);
    Result.SetAttrib([MatIdAttr, UVAttr, NormalAttr]);
  end;
end;

constructor TGroundAtlas.Create(const ALayout: TGroundAtlasLayout);
var
  I: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1162);{$ENDIF}
  inherited Create(ALayout, [acDiffuse, acNormal, acMask]);
  for I := 0 to GROUND_MAT_COUNT - 1 do
  begin
    FUVScales[I]   := GROUND_MATERIALS[I].UVScale;
    FFillColors[I] := GROUND_MATERIALS[I].FallbackColor;
    FRoughness[I]  := GROUND_MATERIALS[I].Roughness;
    FMetallic[I]   := GROUND_MATERIALS[I].Metallic;
    FZIndex[I]     := GROUND_MATERIALS[I].ZIndex;
    FTexRandom[I].X := GROUND_MATERIALS[I].TexRandom.BlockTiles;
    FTexRandom[I].Y := GROUND_MATERIALS[I].TexRandom.Shift;
    FTexRandom[I].Z := GROUND_MATERIALS[I].TexRandom.Rotate;
  end;
end;

function TGroundAtlas.LogPrefix: string;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1499);{$ENDIF}
  Result := 'GroundAtlas';
end;

function TGroundAtlas.CacheFileName(Ch: TAtlasChannel): string;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1500);{$ENDIF}
  { Имена прежнего SaveToCache — существующие дисковые кэши валидны. }
  case Ch of
    acDiffuse: Result := 'ground_atlas.png';
    acNormal:  Result := 'ground_atlas_n.png';
    acMask:    Result := 'ground_atlas_m.png';
  else
    Result := 'ground_atlas_unknown.png';
  end;
end;

function TGroundAtlas.BuildSignature: string;
var i: Integer;
begin
  { GRASS_TOP tracks how FillGrassTopCell composites the overhead views.
    They can also change when the blade atlas is regenerated in place. }
  Result := Format('GROUND;GRASS_TOP=6;GRASS_MODEL=%d;L=%dx%dx%d;N=%d',
    [GRASS_MODEL_VERSION, Layout.GridCols, Layout.GridRows,
     Layout.TilePixels, GROUND_MAT_COUNT]);
  for i := 0 to GROUND_MAT_COUNT - 1 do
    with GROUND_MATERIALS[i] do
      Result := Result + Format('|%s,%s,%s,%s,%s,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f',
        [Name, TexturePath, NormalPath, MaskPath, SetFolder,
         BlendColor.X, BlendColor.Y, BlendColor.Z,
         UVScale, Roughness, Metallic]);
end;

procedure TGroundAtlas.FillCellSolid(MatId: TGroundMaterialId;
  const Color: TVector3);
var
  C: TVector4Byte;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(481);{$ENDIF}
  C.X := Round(Color.X * 255);
  C.Y := Round(Color.Y * 255);
  C.Z := Round(Color.Z * 255);
  C.W := 255;
  inherited FillCellSolid(acDiffuse, MatId, C);
end;

{ Neutral cell on the normal channel: (R=128, G=128, B=255) → (0,0,1). }
procedure TGroundAtlas.FillNormalCellNeutral(MatId: TGroundMaterialId);
var
  C: TVector4Byte;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(482);{$ENDIF}
  C.X := 128; C.Y := 128; C.Z := 255; C.W := 255;
  inherited FillCellSolid(acNormal, MatId, C);
end;

procedure TGroundAtlas.TintCellDiffuseRGB(MatId: TGroundMaterialId;
  const C: TVector3);
var
  Img: TRGBAlphaImage;
  X0, Y0, x, y, TP, r, g, b: Integer;
  P: PVector4Byte;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1501);{$ENDIF}
  Img := ChannelImage(acDiffuse);
  if Img = nil then Exit;
  { (1,1,1) → no tint, skip the per-texel loop entirely. }
  if (Abs(C.X - 1.0) < 1e-4) and (Abs(C.Y - 1.0) < 1e-4)
     and (Abs(C.Z - 1.0) < 1e-4) then Exit;

  TP := Layout.TilePixels;
  X0 := CellRectX(MatId);
  Y0 := CellRectY(MatId);
  for y := Y0 to Y0 + TP - 1 do
    for x := X0 to X0 + TP - 1 do
    begin
      P := PVector4Byte(Img.PixelPtr(x, y));
      r := Round(P^.X * C.X);  if r > 255 then r := 255 else if r < 0 then r := 0;
      g := Round(P^.Y * C.Y);  if g > 255 then g := 255 else if g < 0 then g := 0;
      b := Round(P^.Z * C.Z);  if b > 255 then b := 255 else if b < 0 then b := 0;
      P^.X := Byte(r);  P^.Y := Byte(g);  P^.Z := Byte(b);
      { P^.W (alpha) left as-is }
    end;
end;

function TGroundAtlas.LoadSetRGBA(const APath: string): TRGBAlphaImage;
var
  Img: TCastleImage;
begin
  Result := nil;
  if (APath = '') or (not FileExists(APath)) then Exit;
  Img := nil;
  try
    { Декод под общим замком: проходы грунтового атласа идут в параллельных
      воркерах BuildChannelsParallel (см. Osm3dImageCodecLock). }
    EnterImageCodec;
    try
      Img := LoadImage(APath);
    finally
      LeaveImageCodec;
    end;
  except
    Img := nil;
  end;
  if Img = nil then Exit;
  if Img is TRGBAlphaImage then
    Result := TRGBAlphaImage(Img)
  else
  begin
    { Быстрый Assign умеет не всё: 16-битные grayscale PNG (Roughness /
      Height / AO из PBR-наборов вроде Grass_2k) грузятся как
      TGrayscaleFloatImage и дают EImageAssignmentError. Неподдерживаемые
      классы уходят СРАЗУ во всеядный попиксельный AtlasCopyViaColors —
      без выброса исключения (отладчик не останавливается на first-chance);
      поддерживаемые — быстрым путём, с тем же фолбэком на всякий случай.
      Серые карты промоутятся репликацией (v,v,v,1) — маскостроителю,
      читающему R-канал, этого ровно достаточно. }
    if (Img is TRGBImage) or (Img is TGrayscaleImage) or
       (Img is TGrayscaleAlphaImage) or (Img is TRGBFloatImage) then
    begin
      Result := TRGBAlphaImage.Create(Img.Width, Img.Height);
      try
        Result.Assign(Img);
      except
        FreeAndNil(Result);
      end;
    end;
    if Result = nil then
      try
        Result := AtlasCopyViaColors(Img);
      except
        Result := nil;                 { совсем экзотика — канал пропустим }
      end;
    Img.Free;
  end;

  { Horizontal (landscape) source (Height < Width) -> rotate 90 deg so the
    texture runs along the road / tiles square in the atlas cell. Done once
    here so every channel of the set (BaseColor / Normal / Height / Roughness /
    AO) is turned the same way and stays aligned. 90 deg CW:
    dst(dx,dy) = src(dy, Hs-1-dx); to flip to CCW use src(Ws-1-dy, dx). }
  if (Result <> nil) and (Result.Height < Result.Width) then
    Result := Rotated90CW(Result);
end;

function TGroundAtlas.Rotated90CW(Src: TRGBAlphaImage): TRGBAlphaImage;
var
  Ws, Hs, dx, dy: Integer;
begin
  Result := Src;
  if Src = nil then Exit;
  Ws := Integer(Src.Width);
  Hs := Integer(Src.Height);
  Result := TRGBAlphaImage.Create(Hs, Ws);   { dims swapped }
  try
    for dy := 0 to Ws - 1 do
      for dx := 0 to Hs - 1 do
        Result.Colors[dx, dy, 0] := Src.Colors[dy, Hs - 1 - dx, 0];
  except
    FreeAndNil(Result);
    Result := Src;                            { rotation failed -> keep original }
    Exit;
  end;
  Src.Free;                                   { rotated copy replaces the source }
end;

function TGroundAtlas.BuildNormalHeightImage(
  const ANormalPath, AHeightPath: string): TRGBAlphaImage;
var
  N, Hh: TRGBAlphaImage;
  X, Y:  Integer;
  NC, HC: TCastleColor;
  hv:    Single;
begin
  Result := nil;
  N := LoadSetRGBA(ANormalPath);
  if N = nil then Exit;
  Hh := LoadSetRGBA(AHeightPath);     { may be nil — then alpha stays neutral }
  try
    for Y := 0 to Integer(N.Height) - 1 do
      for X := 0 to Integer(N.Width) - 1 do
      begin
        NC := N.Colors[X, Y, 0];
        NC.Y := 1.0 - NC.Y;           { DirectX -> OpenGL green flip }
        if Hh <> nil then
        begin
          HC := Hh.Colors[
            Trunc(X / Integer(N.Width)  * Integer(Hh.Width  - 1)),
            Trunc(Y / Integer(N.Height) * Integer(Hh.Height - 1)), 0];
          hv := (HC.X + HC.Y + HC.Z) / 3.0;
        end
        else
          hv := 0.5;                  { no height -> NEUTRAL: packed Height alpha
                                        defaults to 0.5 (mid-grey) when a set
                                        has no Height map. }
        N.Colors[X, Y, 0] := Vector4(NC.X, NC.Y, NC.Z, hv);
      end;
    Result := N;
    N := nil;                         { ownership handed to caller }
  finally
    if Hh <> nil then Hh.Free;
    if N <> nil then N.Free;          { only reached on an exception path }
  end;
end;

function TGroundAtlas.BuildMaskSetImage(const ARoughPath, AAOPath: string;
  AMetalByte: Byte): TRGBAlphaImage;
var
  R, A, Base: TRGBAlphaImage;
  X, Y, BW, BH: Integer;
  RC, AC: TCastleColor;
  rv, av, mv: Single;
begin
  Result := nil;
  R := LoadSetRGBA(ARoughPath);       { may be nil }
  A := LoadSetRGBA(AAOPath);          { may be nil }
  try
    if R <> nil then
    begin
      BW := Integer(R.Width); BH := Integer(R.Height);
    end
    else if A <> nil then
    begin
      BW := Integer(A.Width); BH := Integer(A.Height);
    end
    else
      Exit;                           { nothing to pack }

    Base := TRGBAlphaImage.Create(BW, BH);
    mv := AMetalByte / 255.0;
    for Y := 0 to BH - 1 do
      for X := 0 to BW - 1 do
      begin
        if R <> nil then
        begin
          RC := R.Colors[X, Y, 0];
          rv := RC.X;                 { roughness is grayscale — R channel }
        end
        else
          rv := 1.0;
        if A <> nil then
        begin
          AC := A.Colors[
            Trunc(X / BW * Integer(A.Width  - 1)),
            Trunc(Y / BH * Integer(A.Height - 1)), 0];
          av := (AC.X + AC.Y + AC.Z) / 3.0;
        end
        else
          av := 1.0;                  { no AO -> 1.0 (no occlusion) }
        Base.Colors[X, Y, 0] := Vector4(rv, mv, av, 1.0);
      end;
    Result := Base;
  finally
    if R <> nil then R.Free;
    if A <> nil then A.Free;
  end;
end;

procedure TGroundAtlas.LogSetReport(AMatId: Integer;
  const AMatName, ASetFolder: string; const ASet: TPBRTextureSet;
  LogProc: TLogProc);

  function Line(const ALabel, APath: string): string;
  var W, H: Integer; Img: TCastleImage; Dim: string;
  begin
    if APath = '' then
    begin
      Result := Format('      %-10s = (none)', [ALabel]);
      Exit;
    end;
    if not FileExists(APath) then
    begin
      Result := Format('      %-10s = %s  [MISSING FILE]', [ALabel, APath]);
      Exit;
    end;
    { probe dimensions (cheap enough at startup) + portrait/landscape flag }
    Dim := '';
    Img := nil;
    try
      EnterImageCodec;
      try
        Img := LoadImage(APath);
      finally
        LeaveImageCodec;
      end;
      if Img <> nil then
      begin
        W := Integer(Img.Width); H := Integer(Img.Height);
        if H < W then
          Dim := Format(' %dx%d (landscape->ROTATED 90)', [W, H])
        else if H > W then
          Dim := Format(' %dx%d (portrait)', [W, H])
        else
          Dim := Format(' %dx%d', [W, H]);
      end;
    except
      Dim := ' [LOAD FAILED]';
    end;
    if Img <> nil then Img.Free;
    Result := Format('      %-10s = %s  [exists]%s', [ALabel, APath, Dim]);
  end;

var
  Folder: string;
  SR:     TSearchRec;
  AnyFile: Boolean;
begin
  if not Assigned(LogProc) then Exit;
  Folder := SURFACES_TEX_DIR + ASetFolder;
  LogProc(Format('  GroundAtlas SET mat %d "%s": folder="%s" dirExists=%s',
    [AMatId, AMatName, Folder, BoolToStr(DirectoryExists(Folder), True)]));

  { Raw directory listing — the actual filenames on disk, so naming/extension
    mismatches against FindTextures are visible right here in the log. }
  LogProc('      RAW files on disk:');
  AnyFile := False;
  if FindFirst(IncludeTrailingPathDelimiter(Folder) + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then
      begin
        LogProc(Format('        %s  (%d bytes)', [SR.Name, SR.Size]));
        AnyFile := True;
      end;
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  if not AnyFile then
    LogProc('        <no files — folder empty or path wrong>');

  LogProc('      FindTextures matched:');
  LogProc(Line('BaseColor', ASet.BaseColor));
  LogProc(Line('Normal',    ASet.Normal));
  LogProc(Line('Roughness', ASet.Roughness));
  LogProc(Line('Height',    ASet.Height));
  LogProc(Line('AO',        ASet.AO));
  LogProc(Line('Mask',      ASet.Mask));
  if (ASet.Height = '') then
    LogProc('      -> Height NOT matched: normal.alpha=0.5 (neutral).');
  if (ASet.AO = '') then
    LogProc('      -> AO NOT matched: mask.b=255 (no ambient occlusion).');
  if (ASet.Normal = '') then
    LogProc('      -> Normal NOT matched: cell stays flat (no normal mapping).');
  if (ASet.Roughness = '') then
    LogProc('      -> Roughness NOT matched: mask.R=const (no per-texel gloss).');
end;

function TGroundAtlas.FillGrassTopCell(MatId: Integer; const APath: string): Boolean;
var
  Img: TRGBAlphaImage;
  P: PVector4Byte;
  I, Kind: Integer;
  Alpha: Single;
  Background: TVector3;
  Red, Green, Blue, Weight: Double;
  Linear: array[0..255] of Single;
begin
  Result := False;
  if Pos('procedural-grass/', APath) = 0 then Exit;
  Kind := -1;
  for I := 0 to GRASS_SPECIES_COUNT-1 do
    if ExtractFileName(APath) = GrassName(I)+'-top.png' then begin Kind := I; Break; end;
  if Kind < 0 then Exit;
  Img := LoadSetRGBA(APath);
  if Img = nil then Exit;
  try
    for I := 0 to 255 do Linear[I] := Power(I/255.0, 2.2);
    { Derive the background from this bake, so editor color changes also
      affect the base. Alpha-weighted linear color excludes transparent black. }
    Red := 0; Green := 0; Blue := 0; Weight := 0;
    P := PVector4Byte(Img.RawPixels);
    for I := 0 to Img.Width*Img.Height-1 do
    begin
      Alpha := P^.W/255.0;
      Red := Red+Linear[P^.X]*Alpha;
      Green := Green+Linear[P^.Y]*Alpha;
      Blue := Blue+Linear[P^.Z]*Alpha;
      Weight := Weight+Alpha;
      Inc(P);
    end;
    if Weight <= 0.0001 then Exit;
    Background := Vector3(Red/Weight*0.5, Green/Weight*0.5, Blue/Weight*0.5);
    P := PVector4Byte(Img.RawPixels);
    for I := 0 to Img.Width*Img.Height-1 do
    begin
      Alpha := P^.W/255.0;
      P^.X := Round(255*Power(Linear[P^.X]*Alpha+Background.X*(1-Alpha),1/2.2));
      P^.Y := Round(255*Power(Linear[P^.Y]*Alpha+Background.Y*(1-Alpha),1/2.2));
      P^.Z := Round(255*Power(Linear[P^.Z]*Alpha+Background.Z*(1-Alpha),1/2.2));
      P^.W := 255;
      Inc(P);
    end;
    Result := FillCellFromImage(acDiffuse, MatId, Img);
  finally Img.Free; end;
end;

procedure TGroundAtlas.BuildImage(LogProc: TLogProc);
var
  MatId:   TGroundMaterialId;
  Desc:    TGroundMaterialDesc;
  PNGPath: string;
  Loaded:  Boolean;
  Loadeds: Integer;
  Img:     TRGBAlphaImage;
  P:       PVector4Byte;
  pxi:     Integer;
  PbrSet:  TPBRTextureSet;
  DiffImg: TRGBAlphaImage;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(484);{$ENDIF}
  Loadeds := 0;
  for MatId := 0 to GROUND_MAT_COUNT - 1 do
  begin
    Desc := GROUND_MATERIALS[MatId];

    { Solid-fill first so empty/missing slots still have valid pixels. }
    FillCellSolid(MatId, Desc.FallbackColor);

    { cgbookcase set folder: load BaseColor through LoadSetRGBA so the same
      portrait->90deg rotation as the other channels is applied, then blit it.
      Falls back to the legacy TexturePath if the set has no BaseColor. }
    if Desc.SetFolder <> '' then
    begin
      PbrSet := TPBRTextureProcessor.FindTextures(SURFACES_TEX_DIR + Desc.SetFolder);
      LogSetReport(MatId, Desc.Name, Desc.SetFolder, PbrSet, LogProc);
      if PbrSet.BaseColor <> '' then
      begin
        DiffImg := LoadSetRGBA(PbrSet.BaseColor);
        if DiffImg <> nil then
        begin
          Loaded := FillCellFromImage(acDiffuse, MatId, DiffImg);
          DiffImg.Free;
        end
        else
          Loaded := False;
        if Loaded then
        begin
          TintCellDiffuseRGB(MatId, Desc.BlendColor);
          Inc(Loadeds);
        end
        else if Assigned(LogProc) then
          LogProc(Format('  GroundAtlas: set %s BaseColor unreadable (mat %d "%s") -> fallback colour',
            [Desc.SetFolder, MatId, Desc.Name]));
        Continue;
      end;
    end;

    if Desc.TexturePath = '' then Continue;
    PNGPath := SURFACES_TEX_DIR + Desc.TexturePath;

    { Sand/dirt road diffuse PNGs have alpha-feathered cutout borders. Lay an
      opaque grass base into the cell first, then alpha-blend the road over it,
      so the feathered edges fade into grass instead of showing through (the
      diffuse atlas is forced fully opaque after the loop). }
    if (MatId = GROUND_MAT_ROAD_SAND) or (MatId = GROUND_MAT_ROAD_DIRT) then
    begin
      FillGrassTopCell(MatId, SURFACES_TEX_DIR + GROUND_MATERIALS[GROUND_MAT_TERRAIN].TexturePath);
      Loaded := BlendCellInteriorFromPNG(acDiffuse, MatId, PNGPath);
    end
    else if Pos('procedural-grass/', Desc.TexturePath) = 1 then
      Loaded := FillGrassTopCell(MatId, PNGPath)
    else
      Loaded := FillCellFromPNG(acDiffuse, MatId, PNGPath);

    if Loaded then
    begin
      { bake the material's blend tint into its diffuse cell }
      TintCellDiffuseRGB(MatId, Desc.BlendColor);
      Inc(Loadeds);
    end
    else if Assigned(LogProc) then
      LogProc(Format('  GroundAtlas: missing %s (mat %d "%s") -> fallback colour',
        [PNGPath, MatId, Desc.Name]));
  end;

  { Ground is fully opaque. The sand/dirt road PNGs were the only source of
    sub-255 alpha (their feathered cutout borders); with grass now backing
    them, clear the whole diffuse alpha to 255 so nothing shows through and the
    renderer can treat the atlas as opaque — no per-fragment alpha test/blend. }
  Img := ChannelImage(acDiffuse);
  if Img <> nil then
  begin
    P := PVector4Byte(Img.RawPixels);
    for pxi := 0 to Img.Width * Img.Height - 1 do
    begin
      P^.W := 255;
      Inc(P);
    end;
  end;

  if Assigned(LogProc) and (Img <> nil) then
    LogProc(Format('  GroundAtlas: %dx%d cells (%dx%d px), %d PNG loaded',
      [Layout.GridCols, Layout.GridRows,
       Img.Width, Img.Height, Loadeds]));
end;

procedure TGroundAtlas.BuildNormalImage(LogProc: TLogProc);
var
  MatId:   TGroundMaterialId;
  Desc:    TGroundMaterialDesc;
  PNGPath: string;
  Loaded:  Boolean;
  Loadeds: Integer;
  PbrSet:  TPBRTextureSet;
  NHImg:   TRGBAlphaImage;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(485);{$ENDIF}
  EnsureChannelImage(acNormal);

  Loadeds := 0;
  for MatId := 0 to GROUND_MAT_COUNT - 1 do
  begin
    Desc := GROUND_MATERIALS[MatId];

    { Neutral fill first so every cell has valid data even on missing PNG. }
    FillNormalCellNeutral(MatId);

    { cgbookcase set: build a DirectX->OpenGL normal with Height packed into
      alpha, in memory, and blit it into the cell. }
    if Desc.SetFolder <> '' then
    begin
      PbrSet := TPBRTextureProcessor.FindTextures(SURFACES_TEX_DIR + Desc.SetFolder);
      NHImg  := BuildNormalHeightImage(PbrSet.Normal, PbrSet.Height);
      if NHImg <> nil then
      begin
        Loaded := FillCellFromImage(acNormal, MatId, NHImg);
        if Assigned(LogProc) then
          LogProc(Format('  GroundAtlas normal mat %d "%s": normal=%s height=%s -> %dx%d packed',
            [MatId, Desc.Name,
             BoolToStr(PbrSet.Normal <> '', 'yes', 'NO'),
             BoolToStr(PbrSet.Height <> '', 'yes(alpha)', 'NO(alpha=0.5)'),
             NHImg.Width, NHImg.Height]));
        NHImg.Free;
      end
      else
        Loaded := False;
      if Loaded then
        Inc(Loadeds)
      else if Assigned(LogProc) then
        LogProc(Format('  GroundAtlas normal: set %s has no usable normal (mat %d "%s") -> neutral flat',
          [Desc.SetFolder, MatId, Desc.Name]));
      Continue;
    end;

    if Desc.NormalPath = '' then Continue;

    PNGPath := SURFACES_TEX_DIR + Desc.NormalPath;
    Loaded  := FillCellFromPNG(acNormal, MatId, PNGPath);
    if Loaded then
      Inc(Loadeds)
    else if Assigned(LogProc) then
      LogProc(Format('  GroundAtlas normal: missing %s (mat %d "%s") -> neutral flat',
        [PNGPath, MatId, Desc.Name]));
  end;

  if Assigned(LogProc) then
    LogProc(Format('  GroundAtlas normal: %dx%d cells, %d normal PNG loaded',
      [Layout.GridCols, Layout.GridRows, Loadeds]));
end;

{ Mask atlas. R = per-texel ROUGHNESS, G = metallic (documentation; the
  shader reads metallic from u_ground_metallic[]), B = AMBIENT OCCLUSION
  (1.0/255 = no occlusion, so legacy maskless materials are unaffected).
  Classic materials: cells WITH a MaskPath take roughness from the PNG R;
  maskless cells are solid-filled with the constant Roughness. cgbookcase
  set materials: Roughness->R, constant metallic->G, AO->B are repacked into
  one in-memory image and blitted. Built like the normal atlas (same node
  types) so CGE samples it raw (no sRGB decode). }
procedure TGroundAtlas.BuildMaskImage(LogProc: TLogProc);
var
  MatId:   TGroundMaterialId;
  Desc:    TGroundMaterialDesc;
  PNGPath: string;
  Loaded:  Boolean;
  Loadeds: Integer;
  RI, MI: Integer;
  C: TVector4Byte;
  PbrSet:  TPBRTextureSet;
  MImg:    TRGBAlphaImage;
  MaskImg: TRGBAlphaImage;
  PP:      PVector4Byte;
  X0, Y0, TP, xx, yy: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1325);{$ENDIF}
  EnsureChannelImage(acMask);

  Loadeds := 0;
  for MatId := 0 to GROUND_MAT_COUNT - 1 do
  begin
    Desc := GROUND_MATERIALS[MatId];

    { Constant fill first (R=roughness, G=metallic, B=255=no AO). Guarantees
      valid roughness/AO for maskless materials and on a missing-map fallback. }
    RI := Round(Desc.Roughness * 255.0);
    if RI < 0 then RI := 0 else if RI > 255 then RI := 255;
    MI := Round(Desc.Metallic * 255.0);
    if MI < 0 then MI := 0 else if MI > 255 then MI := 255;
    C.X := RI; C.Y := MI; C.Z := 255; C.W := 255;
    inherited FillCellSolid(acMask, MatId, C);

    { cgbookcase set: repack Roughness/Metallic/AO into one cell. }
    if Desc.SetFolder <> '' then
    begin
      PbrSet := TPBRTextureProcessor.FindTextures(SURFACES_TEX_DIR + Desc.SetFolder);
      MImg   := BuildMaskSetImage(PbrSet.Roughness, PbrSet.AO, Byte(MI));
      if MImg <> nil then
      begin
        if FillCellFromImage(acMask, MatId, MImg) then Inc(Loadeds);
        if Assigned(LogProc) then
          LogProc(Format('  GroundAtlas mask  mat %d "%s": roughness=%s AO=%s -> %dx%d packed (R=rough,G=metal,B=AO)',
            [MatId, Desc.Name,
             BoolToStr(PbrSet.Roughness <> '', 'yes', 'NO(R=const)'),
             BoolToStr(PbrSet.AO <> '', 'yes(B)', 'NO(B=255,no AO)'),
             MImg.Width, MImg.Height]));
        MImg.Free;
      end
      else if Assigned(LogProc) then
        LogProc(Format('  GroundAtlas mask: set %s has no roughness/AO (mat %d "%s") -> constant',
          [Desc.SetFolder, MatId, Desc.Name]));
      Continue;
    end;

    if Desc.MaskPath = '' then Continue;

    PNGPath := SURFACES_TEX_DIR + Desc.MaskPath;
    Loaded  := FillCellFromPNG(acMask, MatId, PNGPath);
    if Loaded then
    begin
      { Classic mask PNGs authored only R (roughness); their B is 0. The PNG
        blit overwrote the whole cell, so restore B=255 (= no AO) — otherwise
        the shader's ambient *= mask.b would zero ambient and render these
        materials almost black. R (roughness) from the PNG is kept. }
      MaskImg := ChannelImage(acMask);
      if MaskImg <> nil then
      begin
        X0 := CellRectX(MatId);
        Y0 := CellRectY(MatId);
        TP := Layout.TilePixels;
        for yy := 0 to TP - 1 do
        begin
          PP := PVector4Byte(MaskImg.PixelPtr(X0, Y0 + yy));
          for xx := 0 to TP - 1 do
          begin
            PP^.Z := 255;
            Inc(PP);
          end;
        end;
      end;
      Inc(Loadeds);
    end
    else if Assigned(LogProc) then
      LogProc(Format('  GroundAtlas mask: missing %s (mat %d "%s") -> constant roughness',
        [PNGPath, MatId, Desc.Name]));
  end;

  if Assigned(LogProc) then
    LogProc(Format('  GroundAtlas mask: %dx%d cells, %d mask PNG loaded',
      [Layout.GridCols, Layout.GridRows, Loadeds]));
end;

function TGroundAtlas.SaveToCache(const ACacheDir: string;
  LogProc: TLogProc): Boolean;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(486);{$ENDIF}
  { Legacy-контракт этого атласа: достроить недостающие normal/mask
    перед записью (база требует, чтобы все заявленные каналы были
    построены). Diffuse база проверит сама. }
  if Image <> nil then
  begin
    if ChannelImage(acNormal) = nil then
      BuildNormalImage(LogProc);   { ensure both channels exist before write }
    if ChannelImage(acMask) = nil then
      BuildMaskImage(LogProc);     { ensure the mask/roughness atlas too }
  end;
  Result := inherited SaveToCache(ACacheDir, LogProc);
end;

function TGroundAtlas.UVScale(MatId: TGroundMaterialId): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(488);{$ENDIF}
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
    Result := 1
  else
    Result := FUVScales[MatId];
end;

function TGroundAtlas.FallbackColor(MatId: TGroundMaterialId): TVector3;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(489);{$ENDIF}
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
  begin
    Result.X := 0.5; Result.Y := 0.5; Result.Z := 0.5;
  end
  else
    Result := FFillColors[MatId];
end;

function TGroundAtlas.Roughness(MatId: TGroundMaterialId): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(490);{$ENDIF}
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
    Result := 0.90
  else
    Result := FRoughness[MatId];
end;

function TGroundAtlas.Metallic(MatId: TGroundMaterialId): Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(491);{$ENDIF}
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
    Result := 0.0
  else
    Result := FMetallic[MatId];
end;

function TGroundAtlas.ZIndex(MatId: TGroundMaterialId): Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(492);{$ENDIF}
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
    Result := 0
  else
    Result := FZIndex[MatId];
end;

function TGroundAtlas.TexRandom(MatId: TGroundMaterialId): TVector3;
begin
  if (MatId < 0) or (MatId >= GROUND_MAT_COUNT) then
  begin
    Result.X := 0.0; Result.Y := 0.0; Result.Z := 0.0;
  end
  else
    Result := FTexRandom[MatId];
end;

constructor TGroundCompositeMesh.Create(const AName: string;
  ANrmMinDot: Single);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1502);{$ENDIF}
  inherited Create;
  { NrmMinDot = -1.0 => position-only weld: any two coincident verts merge
    regardless of normal. That is what guarantees leveling auto-follow — a
    road-edge and the ground-edge at the same point become ONE pool entry,
    so moving it moves both. Safe here because the ground composite is a
    height field (no opposed/back-facing coincidences); shading normals are
    recomputed in the leveling pass. }
  { 1 mm weld tolerance — position-only. INTENTIONALLY fine: a coarse 0.1 m
    weld collapses every finely-tessellated triangle whose two close verts fall
    within it (road ribbons, InsertCollinearNodes noding), turning them into
    zero-area = invisible see-through holes (this is NOT visible in the topology
    audit, since a collapsed tri is not an "open edge"). At 1 mm only truly
    coincident verts merge, so the ribbon stays connected (its shared verts are
    at distance 0) while thin triangles keep their area. The cross-layer
    boundary verts the carve emits up to ~0.1 m apart are deliberately left
    UN-welded here and closed afterwards by StitchBoundaryGaps, a second weld
    restricted to open-edge endpoints (which a coarse base weld cannot be). }
  FPool := TVertexPool.Create(1e-3, ANrmMinDot, 1 shl 16);
  FVertCount  := 0;
  FIndexCount := 0;
  SetLength(FVerts,        0);
  SetLength(FMaterialIds,  0);
  SetLength(FIndices,      0);
end;

destructor TGroundCompositeMesh.Destroy;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1503);{$ENDIF}
  FPool.Free;
  SetLength(FVerts,        0);
  SetLength(FMaterialIds,  0);
  SetLength(FIndices,      0);
  inherited Destroy;
end;

function TGroundCompositeMesh.VertexCount: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1504);{$ENDIF}
  Result := FVertCount;
end;

function TGroundCompositeMesh.TriangleCount: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1505);{$ENDIF}
  Result := FIndexCount div 3;
end;

function TGroundCompositeMesh.PositionOf(I: Integer): TVector3;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1506);{$ENDIF}
  Result := FPool.PositionOf(FVerts[I].PoolIdx);
end;

function TGroundCompositeMesh.NormalOf(I: Integer): TVector3;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1507);{$ENDIF}
  Result := FPool.NormalOf(FVerts[I].PoolIdx);
end;

function TGroundCompositeMesh.UVOf(I: Integer): TVector2;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1508);{$ENDIF}
  Result := FVerts[I].UV;
end;

function TGroundCompositeMesh.OsmIdOf(I: Integer): Int64;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1509);{$ENDIF}
  Result := FVerts[I].OsmId;
end;

function TGroundCompositeMesh.MatIdOf(I: Integer): TGroundMaterialId;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1510);{$ENDIF}
  Result := FMaterialIds[I];
end;

{ Small, known additions to a finalized carve must not trigger the usual
  exponential growth of three potentially very large arrays. }
procedure TGroundCompositeMesh.BeginSurfaceDetails;
begin
  { The terrain and streets share control points until their final Y
    and normals are known. From now on an abutment, curb or cutting
    can meet a road at a sharp edge. Keep hard edges even if a later
    clipping pass inserts the road vertex again after the wall. }
  FPool.FNrmMinDot:=Max(FPool.FNrmMinDot,0.999);
end;

procedure TGroundCompositeMesh.ReserveDetail(ExtraVertices,ExtraTris,ExtraPool:Integer);
var N:Integer;
begin
  N:=FVertCount+ExtraVertices;
  if N>Length(FVerts) then begin
    SetLength(FVerts,N+2048);SetLength(FMaterialIds,N+2048)
  end;
  N:=TriangleCount+ExtraTris;
  if 3*N>Length(FIndices) then SetLength(FIndices,3*(N+1024));
  if N>Length(FTriTileKeys) then SetLength(FTriTileKeys,N+1024);
  N:=FPool.FCount+ExtraPool;
  if N>Length(FPool.FEntries) then begin
    SetLength(FPool.FEntries,N+1024);
    { Add and AddLat use one hash link per allocated entry. A raw merge
      rebuilds them on demand, a live pool must extend both arrays. }
    if not FPool.FSpatialDirty then SetLength(FPool.FChainNext,N+1024);
  end
end;

procedure TGroundCompositeMesh.ReserveForSlice(AVertCount, ATriCount: Integer);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1511);{$ENDIF}
  { Always precedes any append; recreate sized to this slice's upper bound.
    Carving and leveling have finished: preserve hard surface normals now. }
  FPool.Free;
  { These are copies of finalized geometry, including vertical stair risers
    and bridge sides. Never weld across a hard normal at this stage. }
  FPool := TVertexPool.Create(1e-3, 0.999, AVertCount);
  if Length(FVerts)       < AVertCount     then SetLength(FVerts,       AVertCount);
  if Length(FMaterialIds) < AVertCount     then SetLength(FMaterialIds, AVertCount);
  if Length(FIndices)     < ATriCount * 3  then SetLength(FIndices,     ATriCount * 3);
  if Length(FTriTileKeys) < ATriCount      then SetLength(FTriTileKeys, ATriCount);
end;

function TGroundCompositeMesh.AddCompVert(APoolIdx: Integer; const AUV: TVector2;
  AOsmId: Int64; AMatId: TGroundMaterialId): Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1512);{$ENDIF}
  if FVertCount >= Length(FVerts) then
  begin
    SetLength(FVerts,       (FVertCount + 1) * 2);
    SetLength(FMaterialIds, Length(FVerts));
  end;
  Result := FVertCount;
  FVerts[Result].PoolIdx := APoolIdx;
  FVerts[Result].UV      := AUV;
  FVerts[Result].OsmId   := AOsmId;
  FMaterialIds[Result]   := AMatId;
  Inc(FVertCount);
end;

function TGroundCompositeMesh.AppendVertex(const V: TMeshVertex;
  AMatId: TGroundMaterialId): Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1513);{$ENDIF}
  { Tiler path: pool (pos,normal), then append a composite vertex. No
    compVert dedup here — the tiler maps each source compVert to one tile
    compVert exactly once; the pool still re-welds coincident positions. }
  Result := AddCompVert(FPool.Add(V.Position, V.Normal), V.UV, V.OsmId, AMatId);
end;

procedure TGroundCompositeMesh.AppendTriangle(I0, I1, I2: Integer; ATileKey: Int64);
var ti: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1514);{$ENDIF}
  if FIndexCount + 3 > Length(FIndices) then
    SetLength(FIndices, (FIndexCount + 3) * 2);
  FIndices[FIndexCount]     := Cardinal(I0);
  FIndices[FIndexCount + 1] := Cardinal(I1);
  FIndices[FIndexCount + 2] := Cardinal(I2);
  Inc(FIndexCount, 3);
  ti := (FIndexCount div 3) - 1;          { 0-based index of the triangle just added }
  if ti >= Length(FTriTileKeys) then
    SetLength(FTriTileKeys, (ti + 1) * 2 + 16);
  FTriTileKeys[ti] := ATileKey;
end;

procedure TGroundCompositeMesh.SetTriangle(ATri, I0, I1, I2: Integer);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1515);{$ENDIF}
  FIndices[ATri * 3]     := Cardinal(I0);
  FIndices[ATri * 3 + 1] := Cardinal(I1);
  FIndices[ATri * 3 + 2] := Cardinal(I2);
end;

{ Older carves can contain a full cell on the wrong side of a road
  coincident with a grid line. Recognise only the complete square, with
  every U clamped to the same edge and a continuous grass surface already
  present at all of its corners. Reuse those vertices on the working mesh.
  The source tile, welded positions, topology and collision heights stay put. }
{ A legacy mesh may already contain the two sides of an inside bend at
  different stations. A single tilted sliver here also tilts the connected
  fan on the verge. Limit the cross-slope of the whole patch together.
  All changes are local to the unpublished composite and its contact copy. }
function RelaxDirtBend(Comp:TGroundCompositeMesh;Apex:Integer;ContactMesh:TMesh;PathTip:Integer=-1;Shoulder:Integer=-1):Integer;
const
  Land=[GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
        GROUND_MAT_SAND,GROUND_MAT_SOIL,GROUND_MAT_MANIC_GRASS];
  Radius=0.55;
  Walk=[GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY];
  MaxChange=0.04;
type
  TSample=record Pool:Integer;Delta:Single end;
  TLimit=record
    SA,SB,SC:Integer;
    U,V,W,Bias,Allowance,Factor:Single;
  end;
var
  Slots:array of Integer;
  Samples:array of TSample;
  Limits:array of TLimit;
  N,M,I,J,K,Pass,L,R,T,Tip:Integer;
  Center,P:TVector3;
  Peak,Error,F:Single;
  HasLand,SteepLand,SteepWalk,OnPath,Joined:Boolean;
  Material:TGroundMaterialId;
  PathWay:Int64;
  Grade:Single;

  procedure Constraint(IA,IB,IC:Integer;Surface:TGroundMaterialId);
  var X,Y,Z,D,Normal:TVector3;AB,BC,CA,Along,W2:Single;Swap,A,B,C:Integer;
  begin
    A:=IA;B:=IB;C:=IC;
    X:=Comp.FPool.PositionOf(A);Y:=Comp.FPool.PositionOf(B);Z:=Comp.FPool.PositionOf(C);
    AB:=Sqr(X.X-Y.X)+Sqr(X.Z-Y.Z);
    BC:=Sqr(Y.X-Z.X)+Sqr(Y.Z-Z.Z);
    CA:=Sqr(Z.X-X.X)+Sqr(Z.Z-X.Z);
    if (AB>BC) and (AB>=CA) then begin
      Swap:=C;C:=A;A:=Swap;D:=Z;Z:=X;X:=D;BC:=AB;
    end else if CA>BC then begin
      Swap:=B;B:=A;A:=Swap;D:=Y;Y:=X;X:=D;BC:=CA;
    end;
    if BC<1e-8 then Exit;
    { Project the opposing vertex X onto the longest side YZ. The
      residual relative to its sampled terrain normal is linear in all
      three height corrections, even for an almost collinear triangle. }
    Along:=((X.X-Y.X)*(Z.X-Y.X)+(X.Z-Y.Z)*(Z.Z-Y.Z))/BC;
    D:=(X-Y)-(Z-Y)*Along;
    Normal:=Comp.FPool.NormalOf(A);
    if Normal.Y<0.92 then Exit;
    if M=Length(Limits) then SetLength(Limits,2*M+32);
    Limits[M].SA:=Slots[A];Limits[M].SB:=Slots[B];Limits[M].SC:=Slots[C];
    with Limits[M] do begin
      U:=Ord(SA<>0);V:=(Along-1)*Ord(SB<>0);W:=-Along*Ord(SC<>0);
      W2:=U*U+V*V+W*W;
      if W2<0.1 then Exit;
      Bias:=D.Y+(Normal.X*D.X+Normal.Z*D.Z)/Normal.Y;
      Allowance:=Grade*Sqrt(Sqr(D.X)+Sqr(D.Z))+0.00004;
      Factor:=1.6/W2;
    end;
    { Require a real fold in both the path and the neighbouring soil.
      Never adjust a sound junction solely on the basis of its grade. }
    if OnPath and (Abs(Limits[M].Bias)>0.88*Sqrt(Sqr(D.X)+Sqr(D.Z))) then begin
      if Surface in Walk then SteepWalk:=True;
      if Surface in Land then SteepLand:=True;
    end;
    Inc(M);
  end;

  function Excess(const Bound:TLimit):Single;inline;
  begin
    with Bound do begin
      Result:=Bias+Samples[SA].Delta*U+Samples[SB].Delta*V+Samples[SC].Delta*W;
      Result:=Result-EnsureRange(Result,-Allowance,Allowance);
    end;
  end;

begin
  Result:=0;N:=0;M:=0;HasLand:=False;
  OnPath:=PathTip>=0;Joined:=False;PathWay:=0;SteepLand:=False;SteepWalk:=False;
  if OnPath then begin
    Center:=Comp.FPool.PositionOf(Shoulder);Tip:=PathTip;Grade:=0.24;
  end else begin
    Center:=Comp.PositionOf(Apex);Tip:=Comp.FVerts[Apex].PoolIdx;Grade:=0.20;
  end;
  SetLength(Slots,Comp.FPool.Count);SetLength(Samples,32);
  { Slot zero is fixed, including every point outside this same-way patch. }
  if OnPath then begin
    for I:=0 to Comp.FVertCount-1 do
      if (Comp.FVerts[I].PoolIdx=Tip) and (Comp.FMaterialIds[I] in Walk) then begin
        PathWay:=Comp.FVerts[I].OsmId;Break;
      end;
    if (PathWay<=0) or (Comp.FPool.NormalOf(Tip).Y<0.92) then Exit;
    N:=1;Slots[Tip]:=N;Samples[N].Pool:=Tip;
  end;
  for I:=0 to Comp.FVertCount-1 do begin
    if (Comp.FVerts[I].OsmId<>Comp.FVerts[Apex].OsmId) or (Comp.FMaterialIds[I]<>Comp.FMaterialIds[Apex]) then Continue;
    K:=Comp.FVerts[I].PoolIdx;
    if Slots[K]<>0 then Continue;
    if OnPath and (K=Comp.FVerts[Apex].PoolIdx) then Continue;
    P:=Comp.FPool.PositionOf(K);
    if Sqr(P.X-Center.X)+Sqr(P.Z-Center.Z)>Sqr(Radius) then Continue;
    if (Abs(P.Y-Center.Y)>0.18) or (Comp.FPool.NormalOf(K).Y<0.94) then Exit;
    Inc(N);
    if N>=Length(Samples) then SetLength(Samples,2*N+16);
    Slots[K]:=N;Samples[N].Pool:=K;
  end;
  if (N<3) or (OnPath and (Slots[Shoulder]=0)) then Exit;
  for I:=0 to Comp.FIndexCount div 3-1 do begin
    J:=I*3;
    L:=Comp.FVerts[Comp.FIndices[J]].PoolIdx;R:=Comp.FVerts[Comp.FIndices[J+1]].PoolIdx;T:=Comp.FVerts[Comp.FIndices[J+2]].PoolIdx;
    if (Slots[L]=0) and (Slots[R]=0) and (Slots[T]=0) then Continue;
    Material:=Comp.FMaterialIds[Comp.FIndices[J]];
    if Material in Land then begin
      if (L=Tip) or (R=Tip) or (T=Tip) then HasLand:=True;
    end else if OnPath and (Material in Walk) then begin
      if (L=Comp.FVerts[Apex].PoolIdx) or (R=Comp.FVerts[Apex].PoolIdx) or
         (T=Comp.FVerts[Apex].PoolIdx) then Joined:=True;
      for K:=J to J+2 do
        if (Comp.FVerts[Comp.FIndices[K]].OsmId<>PathWay) or
          ((Slots[Comp.FVerts[Comp.FIndices[K]].PoolIdx]<>0) and
           (Comp.FVerts[Comp.FIndices[K]].PoolIdx<>Tip)) then Exit;
    end else for K:=J to J+2 do
      if (Comp.FMaterialIds[Comp.FIndices[K]]<>Comp.FMaterialIds[Apex]) or
        (OnPath and (Comp.FVerts[Comp.FIndices[K]].PoolIdx=Tip)) or
        (Comp.FVerts[Comp.FIndices[K]].OsmId<>Comp.FVerts[Apex].OsmId) then Exit;
    Constraint(L,R,T,Material);
  end;
  if not HasLand or (M<3) then Exit;
  if OnPath and not (Joined and SteepLand and SteepWalk) then Exit;
  { Project onto the admissible height intervals with bounded relaxation.
    A patch that cannot satisfy its fixed neighbours stays untouched. }
  for Pass:=1 to 48 do begin
    Peak:=0;
    for I:=0 to M-1 do with Limits[I] do begin
      Error:=Excess(Limits[I]);Peak:=Max(Peak,Abs(Error));
      F:=Error*Factor;
      Samples[SA].Delta:=Samples[SA].Delta-U*F;
      Samples[SB].Delta:=Samples[SB].Delta-V*F;
      Samples[SC].Delta:=Samples[SC].Delta-W*F;
    end;
    if Peak<0.00001 then Break;
  end;
  for I:=0 to M-1 do
    if Abs(Excess(Limits[I]))>0.00015+Limits[I].Allowance then Exit;
  for I:=1 to N do
    if OnPath and (Samples[I].Pool=Tip) then begin
      if Abs(Samples[I].Delta)>0.10 then Exit;
    end else if Abs(Samples[I].Delta)>MaxChange then Exit;
  for I:=1 to N do begin
    K:=Samples[I].Pool;P:=Comp.FPool.PositionOf(K);
    if P.Y=P.Y+Samples[I].Delta then Continue;
    P.Y:=P.Y+Samples[I].Delta;Comp.FPool.SetPosition(K,P);Inc(Result);
  end;
  if ContactMesh<>nil then for I:=0 to Comp.FVertCount-1 do begin
    K:=Comp.FVerts[I].PoolIdx;
    if Slots[K]=0 then Continue;
    P:=ContactMesh.VertexAt[I].Position;P.Y:=Comp.FPool.PositionOf(K).Y;
    ContactMesh.SetVertexPosition(I,P);
  end;
end;

function TGroundCompositeMesh.LevelDirtJoins(ContactMesh:TMesh):Integer;
const
  Unpaved=[GROUND_MAT_ROAD_SAND,GROUND_MAT_ROAD_DIRT];
  Mixed=-1;
  Protected=-2;
type
  TLink=record
    Owner,Mate:Integer;  { 1-based composite vertex and pool index respectively }
    Leveled:Boolean;
  end;
  TStrip=record A,B,C:Integer end;
var
  Lookup:array of Integer;
  Links:array of TLink;
  Strips,Cuts:array of TStrip;
  Seen:array of Integer;
  Count,FixedFolds,N,Used,I,J,A,B,C,U,V:Integer;
  Face:array[0..2] of Integer;
  Point:array[0..2] of TVector3;
  P:TVector3;

  { One narrow edge can be intentional. Require two different steep
    edges of the same dirt way meeting at a common high or low point. }
  procedure CheckTip(L,R:Integer);
  var Slot,Prev:Integer;Y:Single;
  begin
    Slot:=FVerts[L].PoolIdx;
    Prev:=Seen[Slot];
    if Prev<0 then Exit;
    if Prev=0 then begin Seen[Slot]:=R+1;Exit end;
    Dec(Prev);
    if (FVerts[R].PoolIdx=FVerts[Prev].PoolIdx) or (FVerts[Prev].OsmId<>FVerts[R].OsmId) then Exit;
    Y:=PositionOf(L).Y;
    if (Y-PositionOf(Prev).Y)*(Y-PositionOf(R).Y)<=0 then Exit;
    Seen[Slot]:=-1;
    Inc(FixedFolds,RelaxDirtBend(Self,L,ContactMesh));
  end;

  procedure Pair(L,R:Integer);inline;
  begin
    if Lookup[L]=0 then begin
      Inc(Used);Lookup[L]:=Used;Links[Used].Mate:=R+1;
    end else if Links[Lookup[L]].Mate<>R+1 then Links[Lookup[L]].Mate:=Mixed;
  end;

  { Ignore unreferenced vertices left by old triangulations. Only live
    faces can mark a connection to another way or to a hard surface. }
  procedure Attach(Vertex:Integer);
  var Slot,Prev:Integer;
  begin
    Slot:=Lookup[FVerts[Vertex].PoolIdx];
    if Slot=0 then Exit;
    if FMaterialIds[Vertex] in Unpaved then begin
      Prev:=Links[Slot].Owner;
      if FVerts[Vertex].OsmId=0 then Links[Slot].Owner:=Protected
      else if Prev=0 then Links[Slot].Owner:=Vertex+1
      else if (Prev>0) and (FVerts[Vertex].OsmId<>FVerts[Prev-1].OsmId) then Links[Slot].Owner:=Mixed;
    end else if FMaterialIds[Vertex] in [GROUND_MAT_WATER,GROUND_MAT_PAVEMENT..GROUND_MAT_COBBLESTONE,
      GROUND_MAT_ROAD_FIRST..GROUND_MAT_ROAD_RAILWAY] then Links[Slot].Owner:=Protected;
  end;

  { A cut a lattice step away from a junction can sample two different
    road grades on the two banks of the same thin strip. At grazing sun
    angles the resulting near-vertical face casts a stripe across the road. }
  procedure Edge(X,Y,Z:Integer);
  var H,D2:Single;L,R:Integer;
  begin
    H:=Abs(Point[X].Y-Point[Y].Y);
    if H<0.006 then Exit;
    D2:=Sqr(Point[X].X-Point[Y].X)+Sqr(Point[X].Z-Point[Y].Z);
    if (H>=0.012) and (H<=0.055) and (D2>=Sqr(0.008)) and (D2<=Sqr(0.080)) and
       (Sqr(H)>Sqr(0.56)*D2) and
       (Min(Abs(FVerts[Face[X]].UV.X),Abs(1-FVerts[Face[X]].UV.X))<=0.075) and
       (Abs(FVerts[Face[X]].UV.X-FVerts[Face[Y]].UV.X)<=0.035) and
       (Sqr(Point[X].X-Point[Z].X)+Sqr(Point[X].Z-Point[Z].Z)>Sqr(0.46)) and
       (NormalOf(Face[X]).Y>0.95) and (NormalOf(Face[Y]).Y>0.95) then begin
      if Count=Length(Cuts) then SetLength(Cuts,2*Count+8);
      Cuts[Count].A:=Face[X];Cuts[Count].B:=Face[Y];Inc(Count);
    end;
    if (D2<Sqr(0.001)) or (D2>Sqr(0.045)) or (Sqr(H)<Sqr(0.42)*D2) or
       (Abs(FVerts[Face[X]].UV.X-FVerts[Face[Y]].UV.X)>0.025) or
       (Sqr(Point[X].X-Point[Z].X)+Sqr(Point[X].Z-Point[Z].Z)<Sqr(0.25)) then Exit;
    L:=FVerts[Face[X]].PoolIdx;R:=FVerts[Face[Y]].PoolIdx;
    if (FPool.NormalOf(L).Y<0.9) or (FPool.NormalOf(R).Y<0.9) then Exit;
    if N=Length(Strips) then SetLength(Strips,2*N+16);
    Strips[N].A:=L;Strips[N].B:=R;Strips[N].C:=FVerts[Face[Z]].PoolIdx;
    Inc(N);
  end;

  function Endpoints(K:Integer;out Anchor,FreeEnd:Integer):Boolean;
  var L:Integer;
  begin
    Result:=False;
    L:=Links[Lookup[K]].Mate-1;
    if (L<0) or (Links[Lookup[L]].Mate<>K+1) then Exit;
    { Keep large steps in the adjacency test so that a competing edge
      protects the endpoint, but never move the step itself. }
    if Abs(FPool.PositionOf(L).Y-FPool.PositionOf(K).Y)>0.04 then Exit;
    if (Links[Lookup[K]].Owner=Mixed) and (Links[Lookup[L]].Owner>0) then
    begin Anchor:=K;FreeEnd:=L end
    else if (Links[Lookup[L]].Owner=Mixed) and (Links[Lookup[K]].Owner>0) then
    begin Anchor:=L;FreeEnd:=K end
    else Exit;
    Result:=True;
  end;

  procedure MatchGrade(Anchor,FreeEnd:Integer);
  var Fixed,Target,Normal:TVector3;
  begin
    if Links[Lookup[FreeEnd]].Leveled then Exit;
    Fixed:=FPool.PositionOf(Anchor);
    Normal:=FPool.NormalOf(Anchor);
    Target:=FPool.PositionOf(FreeEnd);
    { Keep the welded junction fixed. Continue its smooth sampled grade
      a few millimetres out instead of changing the incoming road profile. }
    Target.Y:=Fixed.Y-((Target.X-Fixed.X)*Normal.X+(Target.Z-Fixed.Z)*Normal.Z)/Normal.Y;
    FPool.SetPosition(FreeEnd,Target);
    Links[Lookup[FreeEnd]].Leveled:=True;
    Inc(Result);
  end;
begin
  Result:=0;N:=0;Count:=0;FixedFolds:=0;
  if (ContactMesh<>nil) and (ContactMesh.VertexCount<>FVertCount) then
    raise EArgumentException.Create('Ground contact source does not match composite');
  for I:=0 to FIndexCount div 3-1 do begin
    A:=FIndices[3*I];
    if not (FMaterialIds[A] in Unpaved) or (FVerts[A].OsmId=0) then Continue;
    B:=FIndices[3*I+1]; C:=FIndices[3*I+2];
    if (FVerts[A].OsmId<>FVerts[B].OsmId) or (FVerts[A].OsmId<>FVerts[C].OsmId) then Continue;
    Face[0]:=A;Face[1]:=B;Face[2]:=C;
    for J:=0 to 2 do Point[J]:=PositionOf(Face[J]);
    Edge(0,1,2);Edge(1,2,0);Edge(2,0,1);
  end;
  if Count>=2 then begin
    SetLength(Seen,FPool.Count);
    for I:=0 to Count-1 do begin
      CheckTip(Cuts[I].A,Cuts[I].B);CheckTip(Cuts[I].B,Cuts[I].A);
    end;
    Result:=FixedFolds;
  end;
  if N<2 then Exit;
  { Index the few candidate edges only, with slot zero for untouched
    vertices. Most tiles do not allocate this table at all. }
  SetLength(Lookup,FPool.Count);SetLength(Links,2*N+1);Used:=0;
  for I:=0 to N-1 do begin
    Pair(Strips[I].A,Strips[I].B);Pair(Strips[I].B,Strips[I].A);
  end;
  if Used<4 then Exit;
  for I:=0 to FIndexCount div 3-1 do begin
    A:=FIndices[3*I];
    if not (FMaterialIds[A] in [GROUND_MAT_WATER,GROUND_MAT_PAVEMENT..GROUND_MAT_COBBLESTONE,
      GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_DIRT]) then Continue;
    Attach(A);Attach(FIndices[3*I+1]);Attach(FIndices[3*I+2]);
  end;
  { Both ends of the long side need matching short edges. Do not disturb
    an isolated corner, a single way, a real grade or an attached curb. }
  for I:=0 to N-1 do
    if Endpoints(Strips[I].A,A,B) and Endpoints(Strips[I].C,U,V) and
       (FVerts[Links[Lookup[B]].Owner-1].OsmId=FVerts[Links[Lookup[V]].Owner-1].OsmId) then begin
      MatchGrade(A,B);MatchGrade(U,V);
    end;
  if (Result=FixedFolds) or (ContactMesh=nil) then Exit;
  { The caller owns an unpublished tile. The rendering and contact arrays
    have the same indices, including UV splits at the verge. No file write. }
  for I:=0 to FVertCount-1 do begin
    J:=FVerts[I].PoolIdx;
    if not Links[Lookup[J]].Leveled then Continue;
    P:=ContactMesh.VertexAt[I].Position;
    P.Y:=FPool.PositionOf(J).Y;
    ContactMesh.SetVertexPosition(I,P);
  end;
end;

function TGroundCompositeMesh.LevelPathCorners(ContactMesh:TMesh):Integer;
const
  Land=[GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
        GROUND_MAT_SAND,GROUND_MAT_SOIL,GROUND_MAT_MANIC_GRASS];
  Road=[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE];
  Walk=[GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY];
  InRoad=1; StepEnd=2; SharedStep=InRoad or StepEnd;
  InDirt=4; Flare=8; SideStep=16;
  Dirt=[GROUND_MAT_ROAD_SAND,GROUND_MAT_ROAD_DIRT];
  { Distances in metres. Only a narrow cut (at most three lattice
    steps) can justify adjusting the adjoining walking surface. }
  MaxNear=0.35;
  MaxCut=0.045;
type
  TMark=record
    RoadVertex,PathVertex,TipBase:Integer; { 1-based, zero absent, negative protected }
    FirstWedge,Count:Integer;
    Moved:Boolean;
  end;
  TWedge=record
    Anchor,Tip,FarEnd:Integer;
    Radius2,Cross,Height,Offset:Single;
  end;
var
  Kind:array of Byte;
  Marks:array of TMark;
  W:array of TWedge;
  SlotOf:array of Integer;
  I,J,A,B,C,N,Used:Integer;
  Shared,DirtStep:Boolean;
  DirtCount:Integer;
  V:TVector3;

  procedure Claim(var Owner:Integer; Vertex:Integer);inline;
  begin
    if Owner<0 then Exit;
    if (FVerts[Vertex].OsmId<=0) or
       ((Owner>0) and (FVerts[Owner-1].OsmId<>FVerts[Vertex].OsmId)) then Owner:=-1
    else Owner:=Vertex+1;
  end;

  { Mark only a step that actually has a path edge. A short ramp on the
    footway alone never calls for a correction. }
  procedure CheckSide(U,V:Integer);inline;
  var L,R:Integer; P,Q:TVector3; DY,D2:Single;
  begin
    L:=FVerts[U].PoolIdx; R:=FVerts[V].PoolIdx;
    P:=FPool.PositionOf(L); Q:=FPool.PositionOf(R);
    DY:=Abs(P.Y-Q.Y);
    if (DY<0.045) or (DY>0.20) then Exit;
    D2:=Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z);
    if (DY>=0.075) and (D2<=Sqr(0.55)) and (Sqr(DY)>Sqr(0.28)*D2) then begin
      Kind[L]:=Kind[L] or SideStep; Kind[R]:=Kind[R] or SideStep;
      if ((Kind[L] or Kind[R]) and Flare)<>0 then DirtStep:=True;
    end;
    if (D2>Sqr(MaxNear)) or (Sqr(DY)<Sqr(0.35)*D2) then Exit;
    Kind[L]:=Kind[L] or StepEnd; Kind[R]:=Kind[R] or StepEnd;
    if ((Kind[L] and SharedStep)=SharedStep) or ((Kind[R] and SharedStep)=SharedStep) then Shared:=True;
  end;

  procedure MarkDirt(Vertex:Integer);inline;
  var Slot:Integer;
  begin
    Slot:=FVerts[Vertex].PoolIdx;
    Kind[Slot]:=Kind[Slot] or InDirt;
    if (FVerts[Vertex].UV.X< -0.035) or (FVerts[Vertex].UV.X>1.035) then begin
      Kind[Slot]:=Kind[Slot] or Flare;
      if (Kind[Slot] and SideStep)<>0 then DirtStep:=True;
    end;
  end;

  procedure DirtCorner(K,P,Q:Integer);
  var J,Fixed:Integer;
  begin
    if ((Kind[K] and (Flare or SideStep))<>(Flare or SideStep)) or
       ((Kind[K] and InRoad)<>0) then Exit;
    if (Kind[Q] and SideStep)<>0 then begin J:=P;P:=Q;Q:=J end;
    if ((Kind[P] and SideStep)=0) or ((Kind[P] and (InDirt or InRoad))<>0)
      or ((Kind[Q] and InDirt)=0) then Exit;
    { Only a flared dirt corner actually sharing a welded footpath.
      Fixed is the common vertex, P is the next footpath vertex and Q
      locates the dirt bank on the other side of the soil triangle. }
    Fixed:=-1;
    for J:=0 to FVertCount-1 do
      if (FVerts[J].PoolIdx=K) and (FMaterialIds[J] in Dirt) then begin Fixed:=J;Break end;
    if (Fixed<0) or (FVerts[Fixed].OsmId<=0) then Exit;
    Inc(Result,RelaxDirtBend(Self,Fixed,ContactMesh,P,Q));
  end;

  procedure MarkRoad(Vertex:Integer);inline;
  var Slot:Integer;
  begin
    Slot:=FVerts[Vertex].PoolIdx;
    Kind[Slot]:=Kind[Slot] or InRoad;
    if (Kind[Slot] and SharedStep)=SharedStep then Shared:=True;
  end;

  procedure Attach(Vertex:Integer);
  var Slot:Integer;
  begin
    Slot:=FVerts[Vertex].PoolIdx;
    if SlotOf[Slot]=0 then Exit;
    with Marks[SlotOf[Slot]] do begin
      if FMaterialIds[Vertex] in Road then Claim(RoadVertex,Vertex)
      else if FMaterialIds[Vertex] in Walk then begin
        if (Kind[Slot] and StepEnd)=0 then PathVertex:=-1 else Claim(PathVertex,Vertex);
      end
      else if not (FMaterialIds[Vertex] in Land) then RoadVertex:=-1;
    end;
  end;

  function SameWay(L,R:Integer):Boolean;inline;
  begin
    Result:=(L>0) and (R>0) and (FVerts[L-1].OsmId=FVerts[R-1].OsmId);
  end;

  { A road and a footpath can assign different heights within one lattice
    step at the corner of the cut. Only collect steep, thin soil triangles
    at an actual welded junction. Never move a carriageway vertex. }
  procedure Collect(K,P,Q:Integer);
  var Origin,NearPoint,FarPoint:TVector3;
      X,Z,U,D,R2,L2,Side,Along,H,DY:Single;
  begin
    if (Kind[P] and InRoad)<>0 then Exit;
    Origin:=FPool.PositionOf(K); NearPoint:=FPool.PositionOf(P);
    X:=NearPoint.X-Origin.X; Z:=NearPoint.Z-Origin.Z;
    R2:=X*X+Z*Z;
    if (R2<Sqr(0.001)) or (R2>Sqr(MaxNear)) then Exit;
    FarPoint:=FPool.PositionOf(Q);
    U:=FarPoint.X-Origin.X; D:=FarPoint.Z-Origin.Z;
    L2:=U*U+D*D;
    if (L2<Sqr(0.75)) or (Sqr(FarPoint.Y-Origin.Y)>Sqr(0.32)*L2) then Exit;
    Side:=U*Z-D*X;
    if (Sqr(Side)>Sqr(0.08)*L2) or (Sqr(Side)<Sqr(0.001)*L2) then Exit;
    { Continue the slope of the long edge to the tip's projection.
      Behind the anchor, use road height without extrapolating. }
    Along:=Max(0.0,(U*X+D*Z)/L2);
    H:=Origin.Y+(FarPoint.Y-Origin.Y)*Along;
    DY:=H-NearPoint.Y;
    if (Abs(DY)<0.05) or (Abs(DY)>0.18) or (Sqr(DY)*L2<Sqr(1.5*Side)) then Exit;
    if N=Length(W) then SetLength(W,2*N+8);
    W[N].Anchor:=K; W[N].Tip:=P; W[N].FarEnd:=Q;
    W[N].Radius2:=R2; W[N].Cross:=Side;
    W[N].Height:=H; W[N].Offset:=DY; Inc(N);
  end;

  procedure Candidate(K,P,Q:Integer);inline;
  begin
    if (Kind[K] and SharedStep)<>SharedStep then Exit;
    Collect(K,P,Q); Collect(K,Q,P);
  end;

  { The two faces must corroborate each other, on opposite sides of a
    common edge. Either a walk ends between two fixed road vertices, or
    one strip of soil and one tip of the walk meet a single fixed corner. }
  function Allowed(const Edge:TWedge):Boolean;
  var K,P,Q:TMark;
  begin
    K:=Marks[SlotOf[Edge.Anchor]];
    P:=Marks[SlotOf[Edge.Tip]];
    Q:=Marks[SlotOf[Edge.FarEnd]];
    Result:=(K.RoadVertex>0) and (K.PathVertex>0) and (P.RoadVertex=0) and
      ((P.PathVertex=0) or SameWay(K.PathVertex,P.PathVertex)) and
      (Q.RoadVertex>=0) and (Q.PathVertex>=0) and
      (P.TipBase>0) and (Q.TipBase=0);
  end;

  function Match(const L,R:TWedge):Boolean;
  begin
    Result:=False;
    if (L.Cross*R.Cross>=0) or (Abs(L.Offset-R.Offset)>0.03) or
       (Min(L.Radius2,R.Radius2)>Sqr(MaxCut)) then Exit;
    if not Allowed(L) or not Allowed(R) then Exit;
    if L.Tip=R.Tip then
      Result:=(L.Anchor<>R.Anchor) and (Marks[SlotOf[L.Tip]].PathVertex>0) and
        SameWay(Marks[SlotOf[L.Anchor]].RoadVertex,Marks[SlotOf[R.Anchor]].RoadVertex)
    else Result:=(L.Anchor=R.Anchor) and
      ((Marks[SlotOf[L.Tip]].PathVertex>0) xor (Marks[SlotOf[R.Tip]].PathVertex>0));
  end;

  procedure IndexPoint(K:Integer);inline;
  begin
    if SlotOf[K]=0 then begin Inc(Used); SlotOf[K]:=Used end;
  end;

  procedure MoveTip(P:Integer; Y:Single);
  var T:TVector3;
  begin
    T:=FPool.PositionOf(P); T.Y:=Y;
    FPool.SetPosition(P,T);
    Marks[SlotOf[P]].Moved:=True;
    Inc(Result);
  end;

begin
  Result:=0; Shared:=False; DirtStep:=False; N:=0;
  if (ContactMesh<>nil) and (ContactMesh.VertexCount<>FVertCount) then
    raise EArgumentException.Create('Ground contact source does not match composite');
  SetLength(Kind,FPool.Count);
  for I:=0 to FIndexCount div 3-1 do begin
    A:=FIndices[3*I];
    if FMaterialIds[A] in Dirt then begin
      MarkDirt(A);MarkDirt(FIndices[3*I+1]);MarkDirt(FIndices[3*I+2]);
      Continue;
    end;
    if not (FMaterialIds[A] in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_CYCLEWAY]) then Continue;
    B:=FIndices[3*I+1]; C:=FIndices[3*I+2];
    if FMaterialIds[A] in Walk then begin
      CheckSide(A,B); CheckSide(B,C); CheckSide(C,A);
    end else begin
      MarkRoad(A); MarkRoad(B); MarkRoad(C);
    end;
  end;
  if not (Shared or DirtStep) then Exit;
  for I:=0 to FIndexCount div 3-1 do begin
    A:=FIndices[3*I];
    if not (FMaterialIds[A] in Land) then Continue;
    A:=FVerts[A].PoolIdx;
    B:=FVerts[FIndices[3*I+1]].PoolIdx;
    C:=FVerts[FIndices[3*I+2]].PoolIdx;
    if DirtStep and (((Kind[A] or Kind[B] or Kind[C]) and Flare)<>0) then begin
      DirtCorner(A,B,C);DirtCorner(B,C,A);DirtCorner(C,A,B);
    end;
    if Shared then begin Candidate(A,B,C); Candidate(B,C,A); Candidate(C,A,B) end;
  end;
  DirtCount:=Result;
  if N<2 then Exit;
  { Resolve ownership for the sparse set of possible corners. Preserve
    larger fans and tips proposed by two different edges, regardless
    of the order in which the triangles were stored. }
  SetLength(SlotOf,FPool.Count); SetLength(Marks,3*N+1); Used:=0;
  for I:=0 to N-1 do begin
    IndexPoint(W[I].Anchor); IndexPoint(W[I].Tip); IndexPoint(W[I].FarEnd);
    with Marks[SlotOf[W[I].FarEnd]] do begin
      if Count=0 then FirstWedge:=I;
      Inc(Count);
    end;
    with Marks[SlotOf[W[I].Tip]] do begin
      if TipBase=0 then TipBase:=W[I].FarEnd+1
      else if TipBase<>W[I].FarEnd+1 then TipBase:=-1;
    end;
  end;
  for I:=0 to FIndexCount div 3-1 do begin
    A:=FIndices[3*I];
    if FMaterialIds[A] in Land then Continue;
    Attach(A); Attach(FIndices[3*I+1]); Attach(FIndices[3*I+2]);
  end;
  for I:=0 to N-1 do begin
    A:=SlotOf[W[I].FarEnd];
    if Marks[A].Count<>2 then Continue;
    J:=Marks[A].FirstWedge;
    if (J=I) or not Match(W[I],W[J]) then Continue;
    B:=W[I].Tip; C:=W[J].Tip;
    if B=C then MoveTip(B,(W[I].Height+W[J].Height)*0.5)
    else begin MoveTip(B,W[I].Height); MoveTip(C,W[J].Height) end;
  end;
  if (Result=DirtCount) or (ContactMesh=nil) then Exit;
  for I:=0 to FVertCount-1 do begin
    J:=FVerts[I].PoolIdx;
    if not Marks[SlotOf[J]].Moved then Continue;
    V:=ContactMesh.VertexAt[I].Position;
    V.Y:=FPool.PositionOf(J).Y;
    ContactMesh.SetVertexPosition(I,V);
  end;
end;

{ A bent outer sidewalk edge can have three points on the same border
  (U=0 or U=1). An ear of the triangulation then samples one texel column
  over the whole wedge. Use the other diagonal of a convex pair, preserving
  the outline, all vertices, the tile owner and the UV at every station. }
function TGroundCompositeMesh.RepairPathUV(ContactMesh:TMesh):Integer;
const Neighbours=12; { the carver emits the faces of one cut cell together }
var T,I,K,J,A,B,C,D,Mat:Integer;Border:Single;Contact:TMeshIndexArray;Found:Boolean;
  function Cross(const U,V:TVector3):Single;inline;
  begin Result:=U.X*V.Z-U.Z*V.X end;
  function UVArea(L,M,N:Integer):Single;inline;
  var U,V:TVector2;
  begin
    U:=FVerts[M].UV-FVerts[L].UV;
    V:=FVerts[N].UV-FVerts[L].UV;
    Result:=U.X*V.Y-U.Y*V.X;
  end;
  function OnEdge(V:Integer):Boolean;inline;
  begin
    Result:=(FMaterialIds[V]=Mat) and (FVerts[V].OsmId=FVerts[A].OsmId)
      and (Abs(FVerts[V].UV.X-Border)<0.0025);
  end;
  function SafeFlip:Boolean;
  var P,Q,R,S,AB,CD:TVector3;Den,Along,Across,U0,U1,U2:Single;
  begin
    Result:=False;
    if (FVerts[D].OsmId<>FVerts[A].OsmId) or (FMaterialIds[D]<>Mat)
      or (Abs(FVerts[D].UV.X-Border)<0.045)
      or (FVerts[D].UV.X< -0.02) or (FVerts[D].UV.X>1.02)
      or (TriTileKeyOf(I)<>TriTileKeyOf(T)) then Exit;
    U0:=UVArea(B,A,D);U1:=UVArea(C,A,D);U2:=UVArea(D,B,C);
    if (Abs(U0)<0.0001) or (U0*U1<=0) or (U0*U2<=0)
      or (Min(Abs(U1),Abs(U2))<Max(Abs(U0)*0.035,4*Abs(UVArea(A,B,C)))) then Exit;
    P:=PositionOf(A);Q:=PositionOf(B);R:=PositionOf(C);S:=PositionOf(D);
    AB:=Q-P;CD:=S-R;Den:=Cross(AB,CD);
    if Abs(Den)<0.003 then Exit;
    Along:=Cross(R-P,CD)/Den;Across:=Cross(R-P,AB)/Den;
    if (Along<0.015) or (Along>0.985) or (Across<0.004) or (Across>0.996) then Exit;
    { On a convex quad the greatest height change is at the intersection
      of the two diagonals. Never bridge a curb, gutter or grade break. }
    Result:=Abs((P.Y-R.Y)+Along*AB.Y-Across*CD.Y)<0.003;
  end;
begin
  Result:=0;
  if ContactMesh<>nil then begin
    if (ContactMesh.VertexCount<>FVertCount) or (ContactMesh.TriangleCount<>TriangleCount) then
      raise EArgumentException.Create('Path texture repair requires matching contact geometry');
    Contact:=ContactMesh.Indices;
  end else Contact:=nil;
  for T:=0 to TriangleCount-1 do begin
    A:=FIndices[3*T];Mat:=FMaterialIds[A];
    if not (Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_DIRT])
      or (FVerts[A].OsmId<=0) then Continue;
    Border:=Ord(FVerts[A].UV.X>0.5);
    if not OnEdge(A) or not OnEdge(FIndices[3*T+1]) or not OnEdge(FIndices[3*T+2]) then Continue;
    { The common diagonal joins the extreme stations. Only accept the
      opposite winding and the same vertex indices, never a UV seam. }
    for K:=0 to 2 do begin
      A:=FIndices[3*T+K];B:=FIndices[3*T+(K+1) mod 3];C:=FIndices[3*T+(K+2) mod 3];
      if (FVerts[C].UV.Y-FVerts[A].UV.Y)*(FVerts[C].UV.Y-FVerts[B].UV.Y)>=0 then Continue;
      for I:=Max(0,T-Neighbours) to Min(TriangleCount-1,T+Neighbours) do begin
        Found:=False;
        for J:=0 to 2 do if (FIndices[3*I+J]=Cardinal(B)) and
          (FIndices[3*I+(J+1) mod 3]=Cardinal(A)) then begin
          Found:=True;D:=FIndices[3*I+(J+2) mod 3];
          if SafeFlip then begin
            SetTriangle(T,C,A,D);SetTriangle(I,D,B,C);
            if Contact<>nil then begin
              Contact[T*3]:=C;Contact[T*3+1]:=A;Contact[T*3+2]:=D;
              Contact[I*3]:=D;Contact[I*3+1]:=B;Contact[I*3+2]:=C;
            end;
            Inc(Result);
          end;
          Break;
        end;
        if Found then Break;
      end;
      Break;
    end;
  end;
end;

function TGroundCompositeMesh.RecoverClampedRoadCells:Integer;
const Margin=0.063; { four lattice units, including a possible corner sliver }
var Banks,Refs:array of Integer;
    T,I,J,K,V,U,First,Mat,Land,Found,Side,Count:Integer;
    Faces:array[0..8] of Integer;
    X0,X1,Z0,Z1,W,H,Area:Single;
    A,B,C,P:TVector3;

  procedure IndexBanks;
  var N,S:Integer;
  begin
    SetLength(Banks,FPool.Count);
    for N:=0 to FVertCount-1 do
      if FMaterialIds[N] in [GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
        GROUND_MAT_MANIC_GRASS,GROUND_MAT_GARDEN] then begin
        S:=FVerts[N].PoolIdx;
        if Banks[S]=0 then Banks[S]:=N+1
        else if (Banks[S]>0) and (FMaterialIds[Banks[S]-1]<>FMaterialIds[N]) then Banks[S]:=-1;
      end;
  end;

  function Clamped(N:Integer):Boolean;inline;
  begin
    Result:=(FMaterialIds[N]=Mat) and (FVerts[N].OsmId=FVerts[First].OsmId)
      and (Abs(FVerts[N].UV.X-Side)<0.019);
  end;

  function Area2(const L,M,N:TVector3):Single;inline;
  begin
    Result:=Abs((M.X-L.X)*(N.Z-L.Z)-(M.Z-L.Z)*(N.X-L.X));
  end;

begin
  Result:=0; Banks:=nil; Refs:=nil;
  for T:=0 to TriangleCount-1 do begin
    First:=FIndices[T*3];Mat:=FMaterialIds[First];
    if not (Mat in [GROUND_MAT_ROAD_DIRT,GROUND_MAT_ROAD_SAND,GROUND_MAT_ROAD_FOOTWAY]) then Continue;
    if FVerts[First].OsmId<=0 then Continue;
    Side:=Ord(FVerts[First].UV.X>0.5);
    if not Clamped(First) or not Clamped(FIndices[T*3+1]) or not Clamped(FIndices[T*3+2]) then Continue;
    A:=PositionOf(First);B:=PositionOf(FIndices[T*3+1]);C:=PositionOf(FIndices[T*3+2]);
    X0:=Min(A.X,Min(B.X,C.X));X1:=Max(A.X,Max(B.X,C.X));
    Z0:=Min(A.Z,Min(B.Z,C.Z));Z1:=Max(A.Z,Max(B.Z,C.Z));
    W:=X1-X0; H:=Z1-Z0;
    if (W<1.0) or (Abs(W-H)>Margin) or (Area2(A,B,C)<0.97*W*H) then Continue;
    if Banks=nil then IndexBanks;
    Land:=Banks[FVerts[First].PoolIdx]-1;
    if Land<0 then Continue;
    { The cell faces are emitted together by the carver. Never change a
      single skew triangle, an island with mixed banks or an open deck. }
    Count:=0; Area:=0;
    for J:=Max(0,T-4) to Min(TriangleCount-1,T+4) do begin
      Found:=0;
      for K:=J*3 to J*3+2 do begin
        V:=FIndices[K];if not Clamped(V) then Break;
        P:=PositionOf(V);
        if (Min(Abs(P.X-X0),Abs(P.X-X1))>Margin) or
           (Min(Abs(P.Z-Z0),Abs(P.Z-Z1))>Margin) then Break;
        U:=Banks[FVerts[V].PoolIdx]-1;
        if (U<0) or (FMaterialIds[U]<>FMaterialIds[Land]) then Break;
        Inc(Found);
      end;
      if Found<>3 then Continue;
      Area+=Area2(PositionOf(FIndices[J*3]),PositionOf(FIndices[J*3+1]),PositionOf(FIndices[J*3+2]));
      Faces[Count]:=J;Inc(Count);
    end;
    if (Count<2) or (Abs(Area-2*W*H)>0.01*W*H) then Continue;
    if Refs=nil then begin
      SetLength(Refs,FVertCount);
      for I:=0 to FIndexCount-1 do Inc(Refs[FIndices[I]]);
    end;
    for J:=0 to Count-1 do
      for K:=Faces[J]*3 to Faces[J]*3+2 do begin
        V:=FIndices[K];U:=Banks[FVerts[V].PoolIdx]-1;FIndices[K]:=U;
        Dec(Refs[V]);
        { The verge pass also sees unused vertices. Keep a road vertex
          unchanged if the genuine strip still references it. }
        if Refs[V]=0 then begin FVerts[V]:=FVerts[U];FMaterialIds[V]:=FMaterialIds[U] end;
      end;
    Inc(Result);
  end;
end;

function TGroundCompositeMesh.TriTileKeyOf(ATri: Integer): Int64;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1516);{$ENDIF}
  if (ATri >= 0) and (ATri * 3 + 2 < FIndexCount)
     and (ATri < Length(FTriTileKeys)) then
    Result := FTriTileKeys[ATri]
  else
    Result := -1;
end;

procedure TGroundCompositeMesh.RemapPoolIndices(const ARemap: array of Integer);
var I: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1517);{$ENDIF}
  for I := 0 to FVertCount - 1 do
    FVerts[I].PoolIdx := ARemap[FVerts[I].PoolIdx];
end;

procedure TGroundCompositeMesh.ReserveForRawMerge(AVertCount,ATriCount,APoolCount:Integer);
begin
  if (FVertCount<>0) or (FIndexCount<>0) or (FPool.Count<>0) then
    raise Exception.Create('Raw merge reservation requires an empty composite');
  SetLength(FVerts,AVertCount);SetLength(FMaterialIds,AVertCount);
  SetLength(FIndices,ATriCount*3);SetLength(FTriTileKeys,ATriCount);
  SetLength(FPool.FEntries,APoolCount);
  { The first source can be empty, followed directly by an ordinary Add. }
  FPool.FSpatialDirty:=True;
end;

procedure TGroundCompositeMesh.AppendRawComposite(Src: TGroundCompositeMesh);
var
  poolOff, vOff, i, nTri: Integer;
begin
  if (Src = nil) or (Src.FVertCount = 0) then Exit;
  poolOff := FPool.AbsorbRaw(Src.FPool);
  vOff    := FVertCount;

  { composite verts (+ parallel material ids) }
  if Length(FVerts) < FVertCount + Src.FVertCount then
  begin
    SetLength(FVerts,       Max(FVertCount + Src.FVertCount, Length(FVerts)*2));
    SetLength(FMaterialIds, Length(FVerts));
  end;
  { composite verts: bulk-copy whole records, then offset PoolIdx only if the
    pool actually shifted (poolOff = 0 for the first sub-composite). }
  Move(Src.FVerts[0], FVerts[FVertCount], Src.FVertCount * SizeOf(FVerts[0]));
  Move(Src.FMaterialIds[0], FMaterialIds[FVertCount], Src.FVertCount * SizeOf(FMaterialIds[0]));
  if poolOff <> 0 then
    for i := 0 to Src.FVertCount - 1 do
      Inc(FVerts[FVertCount + i].PoolIdx, poolOff);
  Inc(FVertCount, Src.FVertCount);

  { triangles: bulk-copy indices, then offset to the new vert range; tile keys
    are a plain copy. }
  if Length(FIndices) < FIndexCount + Src.FIndexCount then
    SetLength(FIndices, Max(FIndexCount + Src.FIndexCount, Length(FIndices)*2));
  nTri := Src.FIndexCount div 3;
  if Length(FTriTileKeys) < (FIndexCount div 3) + nTri then
    SetLength(FTriTileKeys, Max((FIndexCount div 3) + nTri, Length(FTriTileKeys)*2));
  if Src.FIndexCount > 0 then
  begin
    Move(Src.FIndices[0], FIndices[FIndexCount], Src.FIndexCount * SizeOf(FIndices[0]));
    if vOff <> 0 then
      for i := 0 to Src.FIndexCount - 1 do
        FIndices[FIndexCount + i] := Cardinal(Integer(FIndices[FIndexCount + i]) + vOff);
  end;
  if nTri > 0 then
    Move(Src.FTriTileKeys[0], FTriTileKeys[FIndexCount div 3], nTri * SizeOf(FTriTileKeys[0]));
  Inc(FIndexCount, Src.FIndexCount);
end;

procedure TGroundCompositeMesh.TrimArrays;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1518);{$ENDIF}
  SetLength(FVerts,       FVertCount);
  SetLength(FMaterialIds, FVertCount);
  SetLength(FIndices,     FIndexCount);
  SetLength(FTriTileKeys, FIndexCount div 3);
end;

procedure TGroundCompositeMesh.KeepTriangles(const AKeep: array of Boolean);
var
  T, W: Integer;
begin
  { Уплотнение индексов и per-triangle ключей по маске (False = удалить).
    Вершины не трогаем — осиротевшие записи безвредны (индексируются только
    живые). Используется хирургией порталов туннелей: вырезает крутые
    треугольники подъёма композита, закрывающие устье. }
  W := 0;
  for T := 0 to (FIndexCount div 3) - 1 do
    if (T > High(AKeep)) or AKeep[T] then
    begin
      if W <> T then
      begin
        FIndices[W*3]   := FIndices[T*3];
        FIndices[W*3+1] := FIndices[T*3+1];
        FIndices[W*3+2] := FIndices[T*3+2];
        if T < Length(FTriTileKeys) then
          FTriTileKeys[W] := FTriTileKeys[T];
      end;
      Inc(W);
    end;
  FIndexCount := W * 3;
  SetLength(FIndices,     FIndexCount);
  SetLength(FTriTileKeys, W);
end;

constructor TGroundCompositeBuilder.Create(const AName: string;
  ANrmMinDot: Single);
var
  I: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1519);{$ENDIF}
  inherited Create;
  FComposite := TGroundCompositeMesh.Create(AName, ANrmMinDot);
  FFinalized := False;
  FLogProc   := nil;
  FAppendedMeshes := 0;
  FAppendedVerts  := 0;
  FAppendedTris   := 0;

  { 1<<20 buckets (~4 MB of Int32) — short chains even at several million
    compVerts. FVChainNext grows lazily with the composite vertex count. }
  FVMask := (1 shl 20) - 1;
  SetLength(FVHashHead, 1 shl 20);
  for I := 0 to High(FVHashHead) do FVHashHead[I] := -1;
  SetLength(FVChainNext, 0);
end;

destructor TGroundCompositeBuilder.Destroy;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1167);{$ENDIF}
  { After Finalize ownership is with the caller and FComposite is nil. }
  if not FFinalized then
    FComposite.Free;
  inherited Destroy;
end;

{ Compact per-source log line. The previous version walked every vertex
  to compute a UV bbox + zero-UV count — for a 17M-vertex composite that
  cost ~2 s of repeated reads. UV diagnosis lives in the final composite
  summary; per-mesh name annotation here is enough for the timeline. }
procedure LogSourceMeshUVStats(Source: TMesh;
  MaterialId: TGroundMaterialId; LogProc: TLogProc);
var
  N: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(501);{$ENDIF}
  if (Source = nil) or not Assigned(LogProc) then Exit;
  N := Source.VertexCount;
  if N = 0 then
  begin
    LogProc(Format('  composite Append: name=%-22s matId=%2d (EMPTY mesh)',
      [Source.Name, MaterialId]));
    Exit;
  end;

  LogProc(Format('  composite Append: name=%-22s matId=%2d  verts=%6d tris=%6d',
    [Source.Name, MaterialId, N, Source.TriangleCount]));
end;

{$push}{$Q-}{$R-}
procedure TGroundCompositeMesh.WeldPoolExactLat;
var
  Map: array of Integer;      { хэш: слот -> индекс пула-канона }
  Keys: array of Int64;
  Remap: array of Integer;
  mask, slot, i, n: Integer;
  k: Int64;
  h: QWord;
  changed: Boolean;
begin
  n := FPool.Count;
  if n = 0 then Exit;
  mask := 1;
  while mask < n * 2 do mask := mask * 2;
  Dec(mask);
  SetLength(Map, mask + 1);
  SetLength(Keys, mask + 1);
  for slot := 0 to mask do Map[slot] := -1;
  SetLength(Remap, n);
  changed := False;
  for i := 0 to n - 1 do
  begin
    k := (Int64(Round(FPool.FEntries[i].Position.X * 64.0)) shl 32)
      or Int64(Cardinal(Round(FPool.FEntries[i].Position.Z * 64.0)));
    {$push}{$Q-}{$R-}
    h := QWord(k) * QWord($9E3779B97F4A7C15);
    {$pop}
    slot := Integer(LongWord(h shr 40)) and mask;
    while (Map[slot] >= 0) and (Keys[slot] <> k) do
      slot := (slot + 1) and mask;
    if Map[slot] < 0 then
    begin
      Map[slot] := i;
      Keys[slot] := k;
      Remap[i] := i;
    end
    else
    begin
      Remap[i] := Map[slot];
      changed := True;
    end;
  end;
  if not changed then Exit;
  for i := 0 to FVertCount - 1 do
    FVerts[i].PoolIdx := Remap[FVerts[i].PoolIdx];
end;

function TGroundCompositeBuilder.VertDedup(APoolIdx: Integer; const AUV: TVector2;
  AOsmId: Int64; AMatId: TGroundMaterialId): Integer;
var
  qu, qv: Int64;
  h:      QWord;
  bkt, j: Integer;
  LV: TCompositeVertexArray;
  LM: TMaterialIdArray;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1520);{$ENDIF}
  qu := Round(AUV.X * 1000000.0);
  qv := Round(AUV.Y * 1000000.0);

  { hash on (poolIdx, uv); matId excluded from the hash (verts differing
    only in matId — the cross-material boundary case — collide into one
    bucket and are separated by the equality test below; correct, just a
    couple extra chain steps there). }
  h := QWord($cbf29ce484222325);
  h := (h xor QWord(LongWord(APoolIdx))) * QWord($100000001b3);
  h := (h xor QWord(qu))                 * QWord($100000001b3);
  h := (h xor QWord(qv))                 * QWord($100000001b3);
  h := (h xor QWord(AOsmId))             * QWord($100000001b3);
  bkt := Integer(LongWord(h xor (h shr 32)) and LongWord(FVMask));

  { хойст ссылок: FComposite.FVerts/FMaterialIds в цикле цепочки — две
    косвенности и refcount на обращение; локальные ссылки берутся один раз }
  LV := FComposite.FVerts;
  LM := FComposite.FMaterialIds;
  j := FVHashHead[bkt];
  while j <> -1 do
  begin
    if (LV[j].PoolIdx = APoolIdx)
       and (Round(LV[j].UV.X * 1000000.0) = qu)
       and (Round(LV[j].UV.Y * 1000000.0) = qv)
       and (LV[j].OsmId = AOsmId)
       and (LM[j] = AMatId) then
      Exit(j);
    j := FVChainNext[j];
  end;

  Result := FComposite.AddCompVert(APoolIdx, AUV, AOsmId, AMatId);
  if Result >= Length(FVChainNext) then
    SetLength(FVChainNext, (Result + 1) * 2);
  FVChainNext[Result] := FVHashHead[bkt];
  FVHashHead[bkt]     := Result;
end;
{$pop}

procedure TGroundCompositeBuilder.Append(Source: TMesh;
  MaterialId: TGroundMaterialId);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1521);{$ENDIF}
  Append(Source, MaterialId, []);
end;

procedure TGroundCompositeBuilder.Append(Source: TMesh;
  MaterialId: TGroundMaterialId; const ASrcTriKeys: array of Int64);
begin
  Append(Source,MaterialId,ASrcTriKeys,nil)
end;

procedure TGroundCompositeBuilder.Append(Source:TMesh; MaterialId:TGroundMaterialId;
  const ASrcTriKeys:array of Int64;const Overrides:TMaterialIdArray);
var
  Remap: array of Integer;
  Mat:TGroundMaterialId;
  SrcV:  TMeshVertexArray;
  SrcI:  TMeshIndexArray;
  I, SV, ST: Integer;
  HasKeys: Boolean;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1522);{$ENDIF}
  if FFinalized then
    raise EInvalidOperation.Create('TGroundCompositeBuilder.Append: already finalised');
  if (Source = nil) or (Source.VertexCount = 0) or
     (Source.TriangleCount = 0) then
  begin
    if Assigned(FLogProc) and (Source <> nil) then
      LogSourceMeshUVStats(Source, MaterialId, FLogProc);
    Exit;
  end;

  if Assigned(FLogProc) then
    LogSourceMeshUVStats(Source, MaterialId, FLogProc);

  SV := Source.VertexCount;
  ST := Source.TriangleCount;
  SrcV := Source.Vertices;     { trimmed snapshots — index locally, no getter churn }
  SrcI := Source.Indices;

  { Two-level dedup. Level 1: pool (pos+normal, proximity) -> poolIdx,
    welding coincident positions ACROSS materials. Level 2: VertDedup
    (poolIdx+uv+osmid+matId, exact) -> compVert. Together this subsumes the
    old per-mesh TMesh.Deduplicate weld and adds cross-material position
    sharing in one pass. }
  SetLength(Remap, SV);
  if (Length(Overrides)>0) and (Length(Overrides)<>SV) then
    raise EArgumentException.Create('Material count differs from vertex count');
  Mat:=MaterialId;
  for I := 0 to SV - 1 do begin
    if Length(Overrides)>0 then Mat:=Overrides[I];
    Remap[I] := VertDedup(FComposite.FPool.Add(SrcV[I].Position, SrcV[I].Normal),
                          SrcV[I].UV, SrcV[I].OsmId, Mat)
  end;

  HasKeys := Length(ASrcTriKeys) = ST;
  for I := 0 to ST - 1 do
    if HasKeys then
      FComposite.AppendTriangle(Remap[SrcI[I * 3]], Remap[SrcI[I * 3 + 1]],
                                Remap[SrcI[I * 3 + 2]], ASrcTriKeys[I])
    else
      FComposite.AppendTriangle(Remap[SrcI[I * 3]], Remap[SrcI[I * 3 + 1]],
                                Remap[SrcI[I * 3 + 2]]);

  Inc(FAppendedMeshes);
  Inc(FAppendedVerts, SV);   { input verts (pre-dedup); stored count is FVertCount }
  Inc(FAppendedTris,  ST);
end;

procedure TGroundCompositeBuilder.AppendStripInt(Source: TMesh;
  MaterialId: TGroundMaterialId; const ASrcTriKeys: array of Int64;
  zLo, zHi: Single);
var
  Remap:   array of Integer;
  SrcV:    TMeshVertexArray;
  SrcI:    TMeshIndexArray;
  I, SV, ST, a, b, c: Integer;
  cz:      Single;
  HasKeys: Boolean;

  function LatIdx(const V: TMeshVertex): Integer;
  var
    kx, kz: Int64;
  begin
    kx := Round(V.Position.X * 64.0);
    kz := Round(V.Position.Z * 64.0);
    Result := FComposite.FPool.AddLat(V.Position, V.Normal,
      (kx shl 32) or Int64(Cardinal(kz)));
  end;

begin
  if FFinalized then
    raise EInvalidOperation.Create('TGroundCompositeBuilder.AppendStripInt: already finalised');
  if (Source = nil) or (Source.VertexCount = 0) or
     (Source.TriangleCount = 0) then Exit;
  SV := Source.VertexCount;
  ST := Source.TriangleCount;
  SrcV := Source.Vertices;
  SrcI := Source.Indices;
  HasKeys := Length(ASrcTriKeys) = ST;
  SetLength(Remap, SV);
  for I := 0 to SV - 1 do Remap[I] := -1;
  for I := 0 to ST - 1 do
  begin
    a := Integer(SrcI[I * 3]);
    b := Integer(SrcI[I * 3 + 1]);
    c := Integer(SrcI[I * 3 + 2]);
    cz := (SrcV[a].Position.Z + SrcV[b].Position.Z + SrcV[c].Position.Z) * Single(1.0 / 3.0);
    if (cz < zLo) or (cz >= zHi) then Continue;
    if Remap[a] < 0 then
      Remap[a] := VertDedup(LatIdx(SrcV[a]), SrcV[a].UV, SrcV[a].OsmId, MaterialId);
    if Remap[b] < 0 then
      Remap[b] := VertDedup(LatIdx(SrcV[b]), SrcV[b].UV, SrcV[b].OsmId, MaterialId);
    if Remap[c] < 0 then
      Remap[c] := VertDedup(LatIdx(SrcV[c]), SrcV[c].UV, SrcV[c].OsmId, MaterialId);
    if HasKeys then
      FComposite.AppendTriangle(Remap[a], Remap[b], Remap[c], ASrcTriKeys[I])
    else
      FComposite.AppendTriangle(Remap[a], Remap[b], Remap[c]);
  end;
  Inc(FAppendedMeshes);
end;

procedure TGroundCompositeBuilder.AppendStrip(Source: TMesh;
  MaterialId: TGroundMaterialId; const ASrcTriKeys: array of Int64;
  zLo, zHi: Single);
var
  Remap:   array of Integer;
  SrcV:    TMeshVertexArray;
  SrcI:    TMeshIndexArray;
  I, SV, ST, a, b, c: Integer;
  cz:      Single;
  HasKeys: Boolean;
begin
  if FFinalized then
    raise EInvalidOperation.Create('TGroundCompositeBuilder.AppendStrip: already finalised');
  if (Source = nil) or (Source.VertexCount = 0) or
     (Source.TriangleCount = 0) then Exit;

  SV := Source.VertexCount;
  ST := Source.TriangleCount;
  SrcV := Source.Vertices;
  SrcI := Source.Indices;
  HasKeys := Length(ASrcTriKeys) = ST;

  { Lazy per-vertex weld: only vertices used by an in-strip triangle are
    pooled, so a vertex shared with a neighbouring strip is welded once per
    strip (the unwelded twin pair is the seam StitchBoundaryGaps closes). }
  SetLength(Remap, SV);
  for I := 0 to SV - 1 do Remap[I] := -1;

  for I := 0 to ST - 1 do
  begin
    a := Integer(SrcI[I * 3]);
    b := Integer(SrcI[I * 3 + 1]);
    c := Integer(SrcI[I * 3 + 2]);
    cz := (SrcV[a].Position.Z + SrcV[b].Position.Z + SrcV[c].Position.Z) * Single(1.0 / 3.0);
    if (cz < zLo) or (cz >= zHi) then Continue;

    if Remap[a] < 0 then
      Remap[a] := VertDedup(FComposite.FPool.Add(SrcV[a].Position, SrcV[a].Normal),
                            SrcV[a].UV, SrcV[a].OsmId, MaterialId);
    if Remap[b] < 0 then
      Remap[b] := VertDedup(FComposite.FPool.Add(SrcV[b].Position, SrcV[b].Normal),
                            SrcV[b].UV, SrcV[b].OsmId, MaterialId);
    if Remap[c] < 0 then
      Remap[c] := VertDedup(FComposite.FPool.Add(SrcV[c].Position, SrcV[c].Normal),
                            SrcV[c].UV, SrcV[c].OsmId, MaterialId);

    if HasKeys then
      FComposite.AppendTriangle(Remap[a], Remap[b], Remap[c], ASrcTriKeys[I])
    else
      FComposite.AppendTriangle(Remap[a], Remap[b], Remap[c]);
  end;

  Inc(FAppendedMeshes);
end;

function TGroundCompositeBuilder.Finalize(
  ALogProc: TLogProc): TGroundCompositeMesh;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1523);{$ENDIF}
  if FFinalized then
    raise EInvalidOperation.Create('TGroundCompositeBuilder.Finalize: already finalised');

  FComposite.TrimArrays;

  { Sanity: parallel matId array must equal compVert count — explicit assert
    so a caller bug can't turn into silent shader corruption. }
  Assert(Length(FComposite.FMaterialIds) = FComposite.FVertCount,
    Format('GroundComposite: materialIds (%d) != compVerts (%d)',
      [Length(FComposite.FMaterialIds), FComposite.FVertCount]));

  if Assigned(ALogProc) then
    ALogProc(Format('  GroundComposite: merged %d meshes -> %d compVerts, %d pool entries, %d tris',
      [FAppendedMeshes, FComposite.FVertCount, FComposite.FPool.Count,
       FComposite.TriangleCount]));

  Result := FComposite;
  FComposite := nil;
  FFinalized := True;
end;

constructor TVertexPool.Create(APosEps, ANrmMinDot: Single; AExpectedCount: Integer);
const
  POOL_CELL_MULT = 16.0;   { grid cell = 16 * weld radius }
var
  Buckets, I: Integer;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1524);{$ENDIF}
  inherited Create;
  FCount     := 0;
  FPosEpsSq  := APosEps * APosEps;
  FPosEps    := APosEps;
  FNrmMinDot := ANrmMinDot;
  { Grid cell = POOL_CELL_MULT * weld radius. Larger cells make the 2*eps weld
    box land in a single cell almost always, so Add searches ~1 cell instead of
    a fixed 3x3x3 (27). The weld test still uses FPosEpsSq, so the welded result
    is identical — only the spatial-hash bucketing changes. 16x keeps cells far
    below the composite's non-coincident vertex spacing, so chains stay short. }
  FInvCell   := 1.0 / (APosEps * POOL_CELL_MULT);

  { buckets = next power of two >= 2*expected, clamped [4K .. 16M] }
  Buckets := 1 shl 12;
  while (Int64(Buckets) < Int64(AExpectedCount) * 2) and (Buckets < (1 shl 24)) do
    Buckets := Buckets shl 1;
  FMask := Buckets - 1;

  SetLength(FHashHead, Buckets);
  for I := 0 to Buckets - 1 do FHashHead[I] := -1;
  SetLength(FEntries,   0);
  SetLength(FChainNext, 0);
end;

{$push}{$Q-}{$R-}
function TVertexPool.BucketOf(cx, cy, cz: Integer): Integer;
var
  h: QWord;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1525);{$ENDIF}
  h := QWord($cbf29ce484222325);
  h := (h xor QWord(LongWord(cx))) * QWord($100000001b3);
  h := (h xor QWord(LongWord(cy))) * QWord($100000001b3);
  h := (h xor QWord(LongWord(cz))) * QWord($100000001b3);
  Result := Integer(LongWord(h xor (h shr 32)) and LongWord(FMask));
end;
{$pop}

procedure TVertexPool.RebuildSpatialHash(ABuckets: Integer);
var
  I, bkt, cx, cy, cz: Integer;
begin
  SetLength(FHashHead, ABuckets);
  SetLength(FChainNext, Length(FEntries));
  FMask := ABuckets - 1;
  for I := 0 to ABuckets - 1 do FHashHead[I] := -1;
  for I := 0 to FCount - 1 do
  begin
    cx := Trunc(FEntries[I].Position.X * FInvCell);
    cy := Trunc(FEntries[I].Position.Y * FInvCell);
    cz := Trunc(FEntries[I].Position.Z * FInvCell);
    bkt := BucketOf(cx, cy, cz);
    FChainNext[I] := FHashHead[bkt];
    FHashHead[bkt] := I;
  end;
  FSpatialDirty := False;
end;

procedure TVertexPool.EnsureSpatialHash;
var Buckets: Integer;
begin
  if not FSpatialDirty then Exit;
  Buckets := FMask + 1;
  while Int64(FCount) * 4 > Int64(Buckets) * 3 do
  begin
    if Buckets > MaxInt div 2 then
      raise EOutOfMemory.Create('Vertex pool hash capacity exceeded');
    Buckets := Buckets * 2;
  end;
  RebuildSpatialHash(Buckets);
end;

procedure TVertexPool.Rehash;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1526);{$ENDIF}
  if FMask + 1 > MaxInt div 2 then
    raise EOutOfMemory.Create('Vertex pool hash capacity exceeded');
  RebuildSpatialHash((FMask + 1) * 2);
end;

function TVertexPool.Add(const Pos, Nrm: TVector3): Integer;
var
  cx, cy, cz, qx, qy, qz, bkt, j: Integer;
  cxLo, cxHi, cyLo, cyHi, czLo, czHi: Integer;
  homeBkt: Integer;
  ddx, ddy, ddz, distSq, ndot: Single;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1527);{$ENDIF}
  EnsureSpatialHash;
  { Home cell (for insertion) and the exact range of cells the weld box
    [Pos-eps, Pos+eps] touches (for the match search). Trunc is monotonic, so a
    vertex within eps of Pos — hence inside that box, and hashed into its own
    home cell — necessarily falls inside this range; no match is missed. With a
    cell >> eps the range is a single cell almost always, replacing the fixed
    3x3x3 (27-cell) scan. }
  cx := Trunc(Pos.X * FInvCell);
  cy := Trunc(Pos.Y * FInvCell);
  cz := Trunc(Pos.Z * FInvCell);
  cxLo := Trunc((Pos.X - FPosEps) * FInvCell);  cxHi := Trunc((Pos.X + FPosEps) * FInvCell);
  cyLo := Trunc((Pos.Y - FPosEps) * FInvCell);  cyHi := Trunc((Pos.Y + FPosEps) * FInvCell);
  czLo := Trunc((Pos.Z - FPosEps) * FInvCell);  czHi := Trunc((Pos.Z + FPosEps) * FInvCell);

  { home-cell bucket computed once, reused for the search of the home cell and
    for the final insert (recomputed only if Rehash below changes FMask) }
  homeBkt := BucketOf(cx, cy, cz);

  for qx := cxLo to cxHi do
    for qy := cyLo to cyHi do
      for qz := czLo to czHi do
      begin
        if (qx = cx) and (qy = cy) and (qz = cz) then bkt := homeBkt
        else bkt := BucketOf(qx, qy, qz);
        j := FHashHead[bkt];
        while j <> -1 do
        begin
          ddx := FEntries[j].Position.X - Pos.X;
          ddy := FEntries[j].Position.Y - Pos.Y;
          ddz := FEntries[j].Position.Z - Pos.Z;
          distSq := ddx*ddx + ddy*ddy + ddz*ddz;
          if distSq <= FPosEpsSq then
          begin
            if FNrmMinDot <= -1.0 then
              Exit(j)                 { position-only mode }
            else
            begin
              ndot := FEntries[j].Normal.X * Nrm.X +
                      FEntries[j].Normal.Y * Nrm.Y +
                      FEntries[j].Normal.Z * Nrm.Z;
              if ndot >= FNrmMinDot then Exit(j);
            end;
          end;
          j := FChainNext[j];
        end;
      end;

  { no match -> append, link into home bucket }
  if FCount >= Length(FEntries) then
  begin
    SetLength(FEntries,   (FCount + 1) * 2);
    SetLength(FChainNext, Length(FEntries));
  end;
  { keep load factor < 0.75 — double buckets + re-link before inserting,
    so a composite that outgrows its initial estimate stays fast. }
  if Int64(FCount) + 1 > (Int64(FMask + 1) * 3) div 4 then
  begin
    Rehash;
    homeBkt := BucketOf(cx, cy, cz);   { FMask changed -> recompute home bucket }
  end;
  Result := FCount;
  FEntries[Result].Position := Pos;
  FEntries[Result].Normal   := Nrm;
  bkt := homeBkt;
  FChainNext[Result] := FHashHead[bkt];
  FHashHead[bkt]     := Result;
  Inc(FCount);
end;

function TVertexPool.AddLat(const Pos, Nrm: TVector3; AKey: Int64): Integer;
var
  h: QWord;
  bkt, j, q, NextJ, cx, cy, cz, hb: Integer;
  OldHeads: array of Integer;
begin
  EnsureSpatialHash;
  if FLatHead = nil then
  begin
    FLatMask := 1023;
    SetLength(FLatHead, FLatMask + 1);
    for q := 0 to FLatMask do FLatHead[q] := -1;
    SetLength(FLatNext, Length(FEntries));
    SetLength(FLatKey,  Length(FEntries));
  end;
  {$push}{$Q-}{$R-}
  h := QWord(AKey) * QWord($9E3779B97F4A7C15);
  {$pop}
  bkt := Integer(LongWord(h shr 40) and LongWord(FLatMask));
  j := FLatHead[bkt];
  while j <> -1 do
  begin
    if FLatKey[j] = AKey then Exit(j);
    j := FLatNext[j];
  end;
  { промах: вставка в записи + ОБА хэша (пространственный остаётся живым
    для стежка и прочих потребителей пула) }
  if FCount >= Length(FEntries) then
  begin
    SetLength(FEntries,   (FCount + 1) * 2);
    SetLength(FChainNext, Length(FEntries));
  end;
  { Ordinary Add may have grown FEntries since the previous AddLat. }
  if Length(FLatNext) < Length(FEntries) then
  begin
    SetLength(FLatNext,   Length(FEntries));
    SetLength(FLatKey,    Length(FEntries));
  end;
  if Int64(FLatCount) + 1 > (Int64(FLatMask + 1) * 3) div 4 then
  begin
    if FLatMask + 1 > MaxInt div 2 then
      raise EOutOfMemory.Create('Vertex pool lattice hash capacity exceeded');
    { Only members of the old lattice chains have keys. Ordinary vertices
      must never be reinserted with the default zero in FLatKey. }
    OldHeads := FLatHead;
    FLatHead := nil;
    FLatMask := (FLatMask + 1) * 2 - 1;
    SetLength(FLatHead, FLatMask + 1);
    for q := 0 to FLatMask do FLatHead[q] := -1;
    for q := 0 to High(OldHeads) do
    begin
      j := OldHeads[q];
      while j <> -1 do
      begin
        NextJ := FLatNext[j];
        {$push}{$Q-}{$R-}
        h := QWord(FLatKey[j]) * QWord($9E3779B97F4A7C15);
        {$pop}
        hb := Integer(LongWord(h shr 40) and LongWord(FLatMask));
        FLatNext[j] := FLatHead[hb];
        FLatHead[hb] := j;
        j := NextJ;
      end;
    end;
    {$push}{$Q-}{$R-}
  h := QWord(AKey) * QWord($9E3779B97F4A7C15);
  {$pop}
    bkt := Integer(LongWord(h shr 40) and LongWord(FLatMask));
  end;
  if Int64(FCount) + 1 > (Int64(FMask + 1) * 3) div 4 then
    Rehash;
  Result := FCount;
  FEntries[Result].Position := Pos;
  FEntries[Result].Normal   := Nrm;
  FLatKey[Result] := AKey;
  FLatNext[Result] := FLatHead[bkt];
  FLatHead[bkt] := Result;
  cx := Trunc(Pos.X * FInvCell);
  cy := Trunc(Pos.Y * FInvCell);
  cz := Trunc(Pos.Z * FInvCell);
  hb := BucketOf(cx, cy, cz);
  FChainNext[Result] := FHashHead[hb];
  FHashHead[hb] := Result;
  Inc(FLatCount);
  Inc(FCount);
end;

function TVertexPool.AbsorbRaw(Other: TVertexPool): Integer;
var
  off: Integer;
begin
  Result := FCount;
  if (Other = nil) or (Other.FCount = 0) then Exit;
  off := FCount;
  if Length(FEntries) < off + Other.FCount then
    SetLength(FEntries, Max(off + Other.FCount, Length(FEntries)*2));
  Move(Other.FEntries[0], FEntries[off], Other.FCount * SizeOf(FEntries[0]));
  Inc(FCount, Other.FCount);
  FSpatialDirty := True;
end;

function TVertexPool.PositionOf(I: Integer): TVector3;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1528);{$ENDIF}
  Result := FEntries[I].Position;
end;

function TVertexPool.NormalOf(I: Integer): TVector3;
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1529);{$ENDIF}
  Result := FEntries[I].Normal;
end;

procedure TVertexPool.SetPosition(I: Integer; const P: TVector3);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1530);{$ENDIF}
  FEntries[I].Position := P;
  FSpatialDirty := True;
end;

procedure TVertexPool.SetNormal(I: Integer; const N: TVector3);
begin
  {$IFDEF IAM_LIVE}IamLiveTrack(1531);{$ENDIF}
  FEntries[I].Normal := N;
end;


function LanduseUVScalesFromMaterials: TLanduseUVScales;
var
  K:     TLanduseMeshKind;
  MatId: TGroundMaterialId;
begin
  for K := Low(TLanduseMeshKind) to High(TLanduseMeshKind) do
  begin
    MatId := GROUND_MAT_FOR_LANDUSE[K];
    if (MatId <= GROUND_MAT_NONE) or (MatId >= GROUND_MAT_COUNT) then
      Result[K] := 0
    else
      Result[K] := GROUND_MATERIALS[MatId].UVScale;
  end;
end;

end.

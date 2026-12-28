# REZVIVO: кэш 3D-тайлов O3DTBIN1

Это **бинарные массивы с независимым сжатием разделов**, не XML или JSON в архиве.
Расширение `.o3dt`. Формат реализован в `Osm3d/Osm3dTileBinary.pas`.
Файлы размещаются в `o3dt/v3/<generator hash>/PX<edge>Z<zoom>/.../<quadkey>.o3dt`.
Географическая сетка и ключ версии генератора остались прежними.

## Использование и совместимость

По умолчанию игра и OSM3D Studio записывают сжатый бинарный кэш. Старый X3D
читается автоматически. После успешной загрузки старый тайл переводится в бинарный
на рабочем потоке. Только после атомарной публикации нового файла удаляются
соответствующие `.x3d` и `.x3d.roads`. При ошибке конвертации исходник остаётся.
Полной конвертации всего кэша при запуске нет. Авторские X3D в Dream World —
ресурсы мира, эта миграция кэша их не изменяет.

Общая настройка игры и студии — `tile-cache-format.cfg` в **корне кэша**, одна
строка: `binary` (по умолчанию) или `x3d`. Применяется при следующем создании
карты; для однозначной проверки перезапустите приложение. Запись другим форматом
заменяет старый файл этого тайла. Чтение поддерживает оба формата в любом режиме.
Для временного теста переменная окружения `REZVIVO_TILE_CACHE_FORMAT` имеет приоритет.

```powershell
python tile_cache.py format x3d
python tile_cache.py format binary
python tile_cache.py info o3dt/v3/.../tile.o3dt
python tile_cache.py verify o3dt/v3/.../tile.o3dt
python tile_cache.py dump o3dt/v3/.../tile.o3dt --layer TREE --limit 30
python tile_cache.py dump o3dt/v3/.../tile.o3dt --layer ROAD --limit 10
python tile_cache.py dump o3dt/v3/.../tile.o3dt --layer MESH --index 1 --limit 12
python tile_cache.py extract o3dt/v3/.../tile.o3dt --index 1 --output mesh.bin
```

Python 3.9+, только стандартная библиотека. `info` показывает размеры разделов,
состав и геометрию; `verify` проверяет все разделы, CRC32, размеры и индексы;
`dump` переводит выбранные данные в JSON для анализа (`--limit 0` — все элементы);
`extract` выгружает **распакованный** раздел. `--index` — индекс в каталоге,
не номер меша. `format --root PATH` задаёт настройку другого корня кэша.
Эти `.md` и `.py` автоматически устанавливаются/обновляются в корне кэша
при создании карты. Исходники: `Osm3d/cache-tools/`; после правок разработчик
запускает `python embed.py` для обновления встроенной копии в приложениях.

## Общие правила

- Все числа little-endian, `u32/i32/u64/i64` — целые указанной разрядности,
  `f32/f64` — IEEE754. Никаких указателей, Pascal Boolean, padding или терминаторов.
- `string` = длина **в байтах** `u32`, затем UTF-8 без нулевого байта.
- Векторы — подряд X,Y,Z или X,Y (для карт это X,Z). Координаты локальные в метрах.
- Массив = явно указанное количество, затем плотные записи фиксированного размера.
  Переменные списки используют общие массивы точек/ширин и смещения в **элементах**.
- Сжатие zlib/DEFLATE, уровень записи 1. Если сжатие увеличивает раздел, он хранится
  без сжатия. Точность исходных чисел не меняется и не округляется до десятичных строк.
- Производные тени, GPU-буферы и прочие временные данные не сохраняются.
- Материалы и POI имеют имена перечислений, поэтому смена порядковых номеров
  перечислений не меняет смысл старого кэша. Тип дерева — существующий GPU type + 1;
  ноль означает старую запись без явно заданного процедурного типа.
- Игра проверяет каталог, размеры, CRC32 и индексы. Неисправный файл — промах кэша
  с возможностью чтения оставшегося X3D или повторного построения тайла.
- Лимиты v1: 65 536 разделов, 512 МиБ на распакованный раздел, 4 ГиБ на весь
  распакованный тайл, 1 МиБ на строку. Текущая реализация Pascal требует
  little-endian CPU; инструмент Python учитывает порядок байтов хоста.

## Заголовок — 32 байта

| Смещение | Тип | Значение |
|---:|---|---|
| 0 | 8 bytes | ASCII `O3DTBIN1` |
| 8 | u32 | версия 1 |
| 12 | u32 | маркер `0x01020304` |
| 16 | u32 | количество записей каталога |
| 20 | u32 | резерв 0 |
| 24 | u64 | смещение каталога, 32 |

Сразу далее каталог по 40 байт на раздел (`struct '<4sIQQQII'`):

| Поле | Тип | Смысл |
|---|---|---|
| kind | 4 bytes | `META`, `MESH`, `TREE`, `POIS`, `ROAD`, `BULD`, `MODL`, `MHOL` |
| flags | u32 | 0: без сжатия, 1: zlib |
| offset | u64 | абсолютное смещение данных |
| packed_size | u64 | размер в файле |
| raw_size | u64 | размер после распаковки |
| crc32 | u32 | CRC32 **распакованных** данных, совместим с `zlib.crc32` |
| reserved | u32 | 0 |

Разделы идут сразу за каталогом, непрерывно в порядке записей. `MESH` повторяется
для каждого меша. Остальные обязательные разделы присутствуют по одному, в том
числе с нулевым количеством элементов. Неизвестные дополнительные разделы
пропускаются читателем v1. При несовместимом изменении схемы нужна новая версия.

## META: метаданные

`zone:u32, north:u32 (0/1), tx:u32, ty:u32`, затем шесть `f64`:
`origin_lat, origin_lon, bbox_min_lat, bbox_min_lon, bbox_max_lat, bbox_max_lon`,
затем `generator_hash:string`. Фиксированная часть — 64 байта.
Пустая граница имеет служебное значение `(1e9, 1e9, -1e9, -1e9)`.

## MESH: геометрия

Необязательный слой `BCOL` хранит принятые цвета стен независимо от материала:
`version:u32 = 1`, `count:u32` (0..8192), затем `osm_id:i64, rgb:u32` по 12 байт.
ID уникальны и ненулевые; совпадают с OsmId геометрии здания. Цвет —
`0x00RRGGBB`. В текстовом кэше соответствует `O3DBuildingTints data="..."`
с массивом `{osm_id: string, color: "#RRGGBB"}`. Слой читается вместе с мешами,
при загрузке только дорог пропускается. Старые файлы без него сохраняют свой цвет.
Рендер объединяет цвета в палитру до 31 оттенка на композит (излишние сопоставляет
ближайшему); слот упакован в старший разряд seed, без нового атрибута вершины.

Необязательный слой `FACA` хранит принятую раскладку фасадов по фотографиям.
Он загружается вместе с `MESH`; загрузке только маршрута этот слой не нужен.
Старые файлы без `FACA` используют обычную процедурную раскладку.

Внутри `FACA`: `version:u32 = 1`, `count:u32` (1..4096), затем для каждого
фасада заголовок `<q4d6f2I` (72 байта): OSM ID, start lat/lon, end lat/lon,
локальные start X/Z и end X/Z, глубина балкона, ширина балкона в долях оконного
модуля, число модулей, число карнизов. Далее модули `<ffI>`: ширина в метрах,
сдвиг окна в долях этажа, битовая маска этажей балконов. Бит 0 запрещён,
биты 1..23 — этажи над первым наземным этажом. Последний массив — положения
карнизов `f32` в долях этажа, строго возрастающие. Не более 32 элементов
каждого массива. Повтор модулей начинается от start; наружная нормаль —
векторное произведение start→end на вертикаль. Это типизированные массивы,
а не вложенный JSON. В текстовом кэше им соответствует `O3DFacades` с
экранированным JSON в атрибуте `data`.

### Массивы MESH

`name:string, material_enum_name:string`, затем восемь `u32`:
`flags, vertex_count, pool_count, index_count, material_count, water_count,
osm_count, border_count`.

`flags & 1`: Solid (односторонняя геометрия), `flags & 2`: есть массив pool_indices.
Далее массивы **именно в этом порядке**:

| Массив | Элементы | Запись |
|---|---:|---|
| position_normal | pool_count | X,Y,Z,NX,NY,NZ: 6 × f32 = 24 байта |
| pool_indices | vertex_count, только при flags & 2 | u32 |
| UV | vertex_count | U,V: 2 × f32 |
| triangle_indices | index_count | u32; тройки индексов, без X3D-разделителя -1 |
| material_ids | material_count | i32 |
| water_scale | water_count | f32 |
| osm_ids | osm_count | i64 |
| border_indices | border_count | u32 |

Для вершины i берём позицию/нормаль из `position_normal[pool_indices[i]]` либо
`position_normal[i]`, если индексов пула нет. UV и дополнительные атрибуты
остаются индивидуальными. Пул используется у композита, объединяет только
**побитно одинаковые позиции и нормали** — не сглаживает рёбра и не округляет их.
Количество material/water/osm равно нулю или vertex_count. При отсутствии osm
его значения равны 0. Triangle/border indices адресуют итоговые вершины, не пул.

## TREE: деревья и кусты

`count:u32`, затем **один массив по 40 байт на экземпляр** (`'<6fIIii'`):
`x,y,z,scale,rotation,seed:f32`, `flags:u32` (bit 0 — куст),
`type_plus_one:u32`, `lat_e7:i32`, `lon_e7:i32`.
Поворот в радианах. E7 — широта/долгота × 10^7. Отдельных текстовых объектов нет.

## POIS: точки интереса

`kind_count:u32`, далее kind_count строк с именами перечисления TPOIKindExt.
Затем `count:u32` и массив по 20 байт (`'<I4f'`):
`kind_index:u32`, `x,y,z,rotation:f32`.
Далее опционально `count` значений `height:f32` (0 — стандартная высота модели,
0.3..20 — высота фонаря в метрах). Старые файлы без массива высот читаются с 0.
Типы фонарей дописаны в словарь POI; существующие типы и 20-байтовые записи не меняются.

## ROAD: оси дорог и параметры покрытия

Три `u32`: `segment_count, point_count, lane_width_count`.
Далее массив сегментов по **76 байт** (`'<IIfqIii3fiiiiifII'`):

| Поля в порядке записи | Типы |
|---|---|
| point0, point1 | 2 × u32 |
| width | f32 |
| way_id | i64 |
| flags (bit 0 — мост/туннель для привязки) | u32 |
| forward_lanes, backward_lanes | 2 × i32 |
| uv_min, uv_max, uv_scale | 3 × f32 |
| marked, surface, condition, both_ways, custom | 5 × i32 |
| edge | f32 |
| lane_offset, lane_count | 2 × u32 |

После записей: `point_count` пар X,Z (`2 × f32`), затем `lane_width_count`
значений ширины полос (`f32`). Сегмент адресует две точки и диапазон ширин,
lane_count ≤ 32. Surface: 0 неизвестно, 1 асфальт, 2 прочее, 3 бетон.
Condition: 0 не задано, 1 новое … 5 разрушенное. UVScale=0 — старый профиль.

## BULD: контуры зданий для обхода препятствий

`building_count:u32, point_count:u32`, затем building_count записей по 16 байт
(`'<ffII'`): `base_y:f32, max_y:f32, first_point:u32, point_count:u32`.
Затем общий массив пар X,Z (`2 × f32`). Y контура не используется и восстанавливается
нулём, границы AABB вычисляются заново. TileKey — временный владелец в индексе,
в файл не записывается.

## MODL: внешние GLB/X3D

`file_count:u32`, далее file_count строк — относительные имена ресурсов.
Затем `count:u32` и массив по 44 байта (`'<I10f'`): `file_index:u32`,
`position:3f32, rotation:4f32 (ось XYZ + угол), scale:3f32`.
Файлы моделей не встраиваются в кэш; путь трактуется так же, как в X3D.

## MHOL: люки

`count:u32`, затем массив по 32 байта (`'<7fi'`):
`position:3f32, normal:3f32, rotation:f32, kind:i32` (0…8).

## Частичное чтение и кэш маршрута

Для дорог читаются только каталог + META + ROAD. Для препятствий — META + BULD.
Меши, растительность и модели при этом не распаковываются. Для проверки кэша
притягивания достаточно CRC32 и размеров META/ROAD из каталога; полное чтение
дорог всё равно проверяет их CRC. Изменение геометрии без изменения осей дорог
не заставляет повторно притягивать маршрут. Подготовка обхода зданий использует
актуальный BULD отдельно. Пространство кэша привязки — `route-snap-v7`.

## RWID ? ?????????? ?????? ?????? (???????????? ??????)

`u32 count`, ????? `count` ??? `f32 width_start_m, f32 width_end_m` ? ???????
??????? `ROAD`. ?????????? ????????? ? ?????? ????????? `ROAD`. ???? `0,0` ????????
??????? ?????????? ??????; ????? ??? ?????? ? ????????? 0,5?60 ?, ???????
??????????????? ????? ????????. `ROAD.width` ?????? ???????? ?????? ??? ???????.
?????? ????????? ??????????; ???????????, ???? ? ????? ??? ?????????? ????????.
???????? ????????? ??? ????? `ROAD`, ?????????? ?? ??????? ? ????????.
????????? ??? ???? ???????????? ???????? ???????? `RWID`. ?????? ????? ????????
??? ?????????. `tile_cache.py dump ... --layer RWID` ?????????? ???????.

? ????????? ???????? ???? ?????????? ??????? ???????????? ??? `O3DRoad` ?
`widths="start end"`; ??????? ???? ??-???????? ????????????. ??????? ???????
`O3RS` ?????? 3 ?????? ?? ?? ??? `f32` ????? ????? ????? (37 ???? ?? ???????).
?????? 1 ? 2 ???????? ??-???????? ??????????????.


## Motor traffic and parked vehicles (optional, binary v1)

`TRAF`: uint32 count, then count packed 40-byte records (`<qqIiHH3f`).
The count/order exactly matches `ROAD`: OSM node A/B int64, flags uint32,
layer int32, forward/backward lanes uint16, speed limit m/s and absolute Y0/Y1 float32.
Flags: known=1, motor=2, forward=4, backward=8, left-hand=16, signal A/B=32/64,
stop A/B=128/256, bridge=512, tunnel=1024, roundabout=2048, valid heights=4096,
no bus=8192, no heavy goods=16384, give way at A=32768, give way at B=65536,
priority=131072, traffic rules valid=262144. Bits 19 and above are reserved.
Zero/missing metadata never authorizes motor traffic.
Layer is ordering, never an invented elevation. Conditional unresolved access is excluded.

`CARS`: uint32 count, then count 48-byte records (`<6f4Iq`): local X, absolute Y,
local Z, yaw/pitch/roll radians, model/color/seed/flags uint32, source OSM id int64
(negative for relation). Front +Z, ground contact Y=0. Flags: roadside=1.
Stable IDs 0-9: compact, coupe, hatchback, minivan, offroad, pickup, sedan, sport, SUV, wagon.
IDs 10-19: citybus, postvan, taxi, garbage truck, towtruck, road service truck, school bus,
ambulance, fire truck, police sedan. Authored paints/decals are retained; color is reserved
for a tintable catalogue. Unknown future IDs must not authorize new traffic classes.

X3D stores `O3DVehicle` (model/color/seed/flags/source, six floats in v) and
`O3DTraffic` (index/a/b/flags/layer/forward/backward, speed/Y0/Y1 in v).
Traffic records follow all ROAD geometry records. Existing tiles and photo/mesh layers
remain readable without these optional layers; adding traffic must not regenerate photo edits.


### Vehicle catalogue and runtime integration

Vehicle resources are in `resources/vehicles/passenger_pack` and
`resources/vehicles/civil_service_pack`; the game copies the same trees into
`data/Osm3d/resources/vehicles`. Each GLB is one vehicle, in metres, with its
wheels on Y=0 and its front towards +Z. Preserve the `ATTRIBUTION.txt` and
`extraction-manifest.json` files with both packs. Source: Comrade1280,
Sketchfab Generic Passenger Car Pack and Generic Civil Service Vehicles Pack,
CC BY 4.0. Paint and service decals are part of the authored materials.

Parking generation uses explicit OSM surface parking polygons, individual
parking spaces and tagged parallel roadside parking. It checks full footprints,
polygon holes, building obstacles, water, slope and spacing. Placement is seeded
by OSM IDs and position, independent of tile clipping. Each tile owns cars by
centre position. Underground/multistorey parking and unresolved conditional
access are excluded. Special vehicles can be placed explicitly by model ID;
random parked vehicles are passenger cars/taxis.

Legacy photo-refined tiles can be enriched from the existing HTTP OSM cache.
This only adds road traffic metadata and placements in memory; it does not
rebuild or overwrite meshes, facade knowledge, buildings or vegetation, and
never downloads OSM solely for enrichment. Traffic heights are read from the
finished ground surface. After FIT terrain correction, placement/contact heights
are refreshed. A bridge/tunnel without a reliable deck height is excluded from
motor movement rather than projected onto the ground below it.

Native ambient movement uses the existing shared lane/contact manager. Directed
road connectivity comes from OSM node IDs, access, one-way flags, speed and lane
counts. Cars obey the available carriageway width, use curved junction paths,
yield through shared junction reservations and interact with cyclists, walkers
and parked cars by physical footprints. Current scope is ambient traffic, not
complete traffic-law simulation: OSM turn-restriction relations and scheduled
bus routes are not implemented. The current traffic-light model has one shared
visual phase, which the movement controller follows.

The moving pool holds at most 24 vehicles around all local avatars (20 with
one avatar). This is local ambient traffic, with no background simulation of
cars elsewhere on the map. New cars are selected 90-750 m away, normally outside
the actual camera frustum including a full-vehicle margin. A visible entry is
allowed only beyond 450 m when the whole projected vehicle OBB occupies at most
5 physical pixels in BOTH dimensions. This is necessary for an oncoming stream
on a long straight visible to the horizon; camera yaw alone must not empty it.
The projection includes the effective field of view and render rectangle.
Successful entries are spaced by at least 0.55 s; failed searches retry after 0.2 s.

Retire a car beyond 420 m only when unseen AND moving away from every nearby
focus, or retire any car beyond 800 m from its NEAREST local avatar. Approaching
cars retain enough lifetime to reach the riders from the distant entry shell.
Removing a car unregisters its physical contact, drops its path and releases its
reusable render slot. A second avatar protects traffic in its own neighbourhood.
Spawning favours the least-populated avatar neighbourhood, paths passing near
that avatar, and the less-populated direction on the nearby road. Sample along
long segments, not just at their midpoint; keep a smaller allowance for crossing
streets. The focus includes actual rider travel heading. Near a junction, select
the road using distance AND heading so a perpendicular centreline directly under
a rider does not replace their own carriageway. This must not depend on camera
orientation. Legacy/test callers without direction hints retain nearest-road
selection. Road queries cover 900 m; off-screen global journeys are not retained.

OSM projection has East = -X and North = +Z. The shared geometric right vector
is therefore (-forward.Z, 0, forward.X), not its opposite. Motor lane centres,
path offset planning, movement, and roadside parking all use this same frame;
left-hand driving mirrors the lane selection. Verify direction using projected
latitude/longitude, not a fixture that repeats the implementation's sign.

A curved junction carries its turning-speed limit only on the curve segments.
Its final point restores the NEXT road's speed limit, otherwise segment sampling
limits the whole following straight to turn speed. Use curvature radius derived
from the tangent trim distance and the turn angle, rather than treating the trim
distance as radius at every angle. A stopped car must retain its body heading:
zero translation cannot rotate the full body towards the following path tangent.

Road paths continue before their artificial planning endpoint and discard the
consumed prefix. Lateral manoeuvres are planned in the road tangent frame,
while actual body rotation and movement remain subject to swept contacts.
Do not replace the tangent with the transient steering yaw: that reverses an
in-progress bypass and can wedge a bus or truck beside a parked car.

The catalogue is prepared once, scene-local templates share geometry across
placements, and spawning adds transforms rather than reading a GLB. This is
scene-graph sharing, not a claim of one GPU draw call for all vehicles. Dream
Worlds without motor roads do not initialize this pool. Static cars follow the
POI rendering switch. FIT seeks discard transient motor traffic and repopulate
it near the restored rider; vehicle state is not part of the FIT replay.

Web prepared-tile export includes CARS/O3DVehicle placements, their GLBs, external
textures and attribution. Native moving traffic is not yet part of that separate
web renderer. Wheels currently retain the authored static geometry; wheel spin
and suspension animation are not implemented.


Runtime texture preparation is reproducible with
`python cache-tools/prepare_vehicle_assets.py --source ORIGINAL_PACKS --output NEW_PACKS`
(Pillow and numpy). Color/emissive maps are capped at 1024 px and normal/data
maps at 512 px. Color filtering uses linear light and premultiplied alpha;
resized tangent normals are renormalized. The script verifies identical GLB
binary geometry and preserves material semantics, updates content hashes and
retains source manifests and attribution. It refuses to overwrite its source
or a nonempty output folder. The full original packs should be retained outside
the distributed runtime assets.

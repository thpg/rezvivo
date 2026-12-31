unit Osm3dBuildingObstacleIndex;

{ ═══════════════════════════════════════════════════════════════════════════
  BUILDING_OBSTACLE (runtime spatial index)

  Purpose: prevent cinematic camera / rider from going through buildings
  WITHOUT mesh colliders or per-frame full polygon scans (FPS-safe).

  Data source: TBuildingShadowCaster footprints (foundation polygons) already
  built with buildings (Osm3dGeomBuildings). KeepGroundUnder casters (courtyards,
  building=roof) are skipped to keep the space underneath accessible.

  Structure:
    • flat array of obstacles (footprint XZ ring + BaseY/MaxY + AABB)
    • uniform grid (cell size CELL_M) mapping cell → list of obstacle indices
    • query O(1) cell lookup + O(k) PointInPolygonXZ, k usually 0..3

  Lifecycle (see callers marked BUILDING_OBSTACLE):
    1) SplitInputToTiles  — store obstacles on TTileModel (serialised to cache)
    2) Mount/Activate tile — AddTile into session world index
    3) Unmount tile       — RemoveTile
    4) Game camera/rider  — TryQuery / TryPushOut / ResolveCamera

  Mark every integration site with:  // BUILDING_OBSTACLE
  ═══════════════════════════════════════════════════════════════════════════ }

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses
  Classes, SysUtils, Math,
  CastleVectors, Osm3dDetourTypes,
  Osm3dGeomBuildings,   { TBuildingShadowCaster / TBuildingShadowCasters }
  Osm3dGeoMath;         { PointInPolygonXZ }

const
  { BUILDING_OBSTACLE: grid cell size in world metres. }
  BUILDING_OBSTACLE_CELL_M = 16.0;
  { Push margin outside footprint (m) so rider/camera don't stick to wall. }
  BUILDING_OBSTACLE_MARGIN_M = 0.35;
  { A bicycle's swept half-width is up to 0.432 m. Allow for lean,
    heading error and the contact skin on both sides of a detour.
    Apply the same clearance when placing route endpoints. }
  BUILDING_ROUTE_CLEARANCE_M = 0.60;
  BUILDING_ROUTE_MAX_SPAN_M = 160.0;
  { Soft lift above MaxY when camera is deep inside building volume. }
  BUILDING_OBSTACLE_LIFT_MARGIN_M = 0.6;

type
  TIntegerDynArray = array of Integer;

  { Compact obstacle used at runtime (and stored on TTileModel).
    Footprint XZ is tile-local on disk / on TTileModel; world-space after
    offset at mount (see OffsetObstaclesXZ). }
  TBuildingObstacle = record
    Footprint: array of TVector3;  { CCW XZ, Y unused }
    BaseY:     Single;
    MaxY:      Single;
    MinX, MaxX, MinZ, MaxZ: Single;  { AABB for cheap reject }
    TileKey:   Int64;              { owning tile (for RemoveTile) }
  end;
  TBuildingObstacleArray = array of TBuildingObstacle;

  { Flat tile-local chains are immutable after construction. Offsets into
    FObs are assigned at publication, so removing one tile never rehashes
    the footprints of its neighbours. }
  TObstacleLink=record
    X,Z,Index,Next:Integer;
  end;
  TPreparedObstacleGrid=record
    Key:Int64;
    Obstacles:TBuildingObstacleArray;
    MinX,MinZ,MaxX,MaxZ:Integer;
    Heads:TIntegerDynArray;
    Links:array of TObstacleLink;
  end;
  TMountedObstacleGrid=record
    Base:Integer;
    Grid:TPreparedObstacleGrid;
  end;
  TObstacleCursor=record
    Page,Link:Integer;
  end;

  { Session-wide index: all loaded tiles' buildings. }
  TBuildingObstacleIndex = class
  private
    FObs: array of TBuildingObstacle;
    FCount: Integer;
    FPages:array of TMountedObstacleGrid;
    class procedure WorldToCell(WX,WZ:Single;out CX,CZ:Integer);static;inline;
    function NextInCell(CX,CZ:Integer;var Cursor:TObstacleCursor;out Idx:Integer):Boolean;
    function FindObstacleAt(WX, WZ: Single; out ObsIdx: Integer;
      Clearance: Single = 0; MinDeckY: Single = UNKNOWN_DECK_Y): Boolean;
  public
    class function Prepare(const Arr:TBuildingObstacleArray;ATileKey:Int64):TPreparedObstacleGrid;static;
    procedure Adopt(const Prepared:TPreparedObstacleGrid);

    procedure Clear;

    { Add all casters for one tile. Skips KeepGroundUnder / bad footprints.
      TileKey identifies the tile for later RemoveTile. }
    procedure AddFromCasters(const Casters: TBuildingShadowCasters;
      ATileKey: Int64);

    { Add pre-built obstacles (e.g. from TTileModel after load + world offset). }
    procedure AddObstacles(const Arr: TBuildingObstacleArray; ATileKey: Int64);

    { Remove every obstacle registered under ATileKey. }
    procedure RemoveTile(ATileKey: Int64);
    procedure RemoveTiles(const TileKeys: array of Int64);

    { True if (WX,WZ) is inside a solid building footprint.
      BaseY/MaxY = foundation top / roof apex. }
    function TryQuery(WX, WZ: Single;
      out ABaseY, AMaxY: Single): Boolean;

    { If point is inside a building, push XZ to nearest edge + margin.
      Clearance > 0 also moves exterior points too close to a wall.
      Returns True if a push was applied (X,Z updated). Y untouched. }
    function TryPushOutXZ(var WX, WZ: Single;
      out ABaseY, AMaxY: Single; Clearance: Single = 0; MinDeckY: Single = UNKNOWN_DECK_Y): Boolean;
    { Swept oriented body box; HalfSize=(width/2,height/2,length/2).
      From/Target are foot/tyre positions. Slides along contacted walls. }
    function ConstrainBoxMove(const From,Forward,HalfSize:TVector3;
      var Target:TVector3):Boolean;

    { Bounded local visibility graph for the route preparation worker.
      Never called by the riding loop. }
    function FindDetour(const Start, Target: TVector3;
      out Points: TDetourPoints; MinDeckY: Single = UNKNOWN_DECK_Y): TDetourResult;
    function SnapshotNear(WX, WZ, Radius: Single): TBuildingObstacleArray;

    { Camera: if inside building XZ, push out; if cam Y is below MaxY+margin
      and still near footprint, soft-lift Y. Returns True if cam was moved. }
    function ResolveCamera(var Cam: TVector3): Boolean;

    property Count: Integer read FCount;
  end;

{ BUILDING_OBSTACLE: convert casters → obstacle array (for TTileModel storage).
  Coordinates stay in the same frame as the caster footprints (chunk-local
  before RebaseTileToConventional; tile-local after). }
function CastersToObstacles(const Casters: TBuildingShadowCasters): TBuildingObstacleArray;

{ BUILDING_OBSTACLE: copy obstacles and shift XZ by (OX,OZ) — tile-local → world. }
function OffsetObstaclesXZ(const Arr: TBuildingObstacleArray;
  OX, OZ: Single; ScaleX: Double = 1): TBuildingObstacleArray;

{ BUILDING_OBSTACLE: recompute AABB after footprint mutation. }
procedure RebuildObstacleAABB(var O: TBuildingObstacle);

{ BUILDING_OBSTACLE: stable tile key (same scheme as SplitInputToTiles TileKey64). }
function BuildingObstacleTileKey(Zone: Byte; North: Boolean;
  TX, TY: Integer): Int64;

implementation

uses Osm3dGroundOpenings, Osm3dBuildingContact;

function BuildingObstacleTileKey(Zone: Byte; North: Boolean;
  TX, TY: Integer): Int64;
begin
  Result := (Int64(Zone) shl 56)
         or (Int64(Ord(North)) shl 55)
         or (Int64(TX and $FFFFFF) shl 24)
         or  Int64(TY and $FFFFFF);
end;

procedure RebuildObstacleAABB(var O: TBuildingObstacle);
var
  J: Integer;
begin
  { BUILDING_OBSTACLE }
  O.MinX :=  1e30; O.MaxX := -1e30;
  O.MinZ :=  1e30; O.MaxZ := -1e30;
  for J := 0 to High(O.Footprint) do
  begin
    if O.Footprint[J].X < O.MinX then O.MinX := O.Footprint[J].X;
    if O.Footprint[J].X > O.MaxX then O.MaxX := O.Footprint[J].X;
    if O.Footprint[J].Z < O.MinZ then O.MinZ := O.Footprint[J].Z;
    if O.Footprint[J].Z > O.MaxZ then O.MaxZ := O.Footprint[J].Z;
  end;
end;

function CastersToObstacles(const Casters: TBuildingShadowCasters): TBuildingObstacleArray;
var
  I, N, OutN, K: Integer;
  O: TBuildingObstacle;
  Pieces: TBuildingGroundOpenings;
  procedure AppendPiece(const Footprint: array of TVector3);
  var V:Integer;
  begin
    if Length(Footprint)<3 then Exit;
    O:=Default(TBuildingObstacle);
    SetLength(O.Footprint,Length(Footprint));
    for V:=0 to High(Footprint) do O.Footprint[V]:=Vector3(Footprint[V].X,0,Footprint[V].Z);
    RebuildObstacleAABB(O);
    O.BaseY:=Casters[I].BaseY;O.MaxY:=Casters[I].MaxY;
    if O.MaxY<O.BaseY+1 then O.MaxY:=O.BaseY+3;
    if OutN=Length(Result) then SetLength(Result,Max(OutN+1,OutN*2));
    Result[OutN]:=O;Inc(OutN);
  end;
begin
  { BUILDING_OBSTACLE }
  SetLength(Result, Length(Casters));
  OutN := 0;
  for I := 0 to High(Casters) do
  begin
    if Casters[I].KeepGroundUnder then Continue;
    N := Length(Casters[I].Footprint);
    if N < 3 then Continue;
    if Length(Casters[I].GroundOpenings)>0 then
    begin
      Pieces:=SubtractBuildingGroundOpenings(Casters[I].Footprint,Casters[I].GroundOpenings);
      for K:=0 to High(Pieces) do AppendPiece(Pieces[K]);
      Continue;
    end;
    AppendPiece(Casters[I].Footprint);
  end;
  SetLength(Result, OutN);
end;

function OffsetObstaclesXZ(const Arr: TBuildingObstacleArray;
  OX, OZ: Single; ScaleX: Double): TBuildingObstacleArray;
var
  I, J: Integer;
begin
  { BUILDING_OBSTACLE }
  SetLength(Result, Length(Arr));
  for I := 0 to High(Arr) do
  begin
    Result[I] := Arr[I];
    SetLength(Result[I].Footprint, Length(Arr[I].Footprint));
    for J := 0 to High(Arr[I].Footprint) do
    begin
      Result[I].Footprint[J].X := Arr[I].Footprint[J].X * ScaleX + OX;
      Result[I].Footprint[J].Y := 0;
      Result[I].Footprint[J].Z := Arr[I].Footprint[J].Z + OZ;
    end;
    Result[I].MinX := Arr[I].MinX * ScaleX + OX;
    Result[I].MaxX := Arr[I].MaxX * ScaleX + OX;
    Result[I].MinZ := Arr[I].MinZ + OZ;
    Result[I].MaxZ := Arr[I].MaxZ + OZ;
  end;
end;

procedure TBuildingObstacleIndex.Clear;
begin
  FPages:=nil;
  FObs:=nil;
  FCount:=0;
end;

class procedure TBuildingObstacleIndex.WorldToCell(WX,WZ:Single;out CX,CZ:Integer);
begin
  CX:=Floor(WX/BUILDING_OBSTACLE_CELL_M);
  CZ:=Floor(WZ/BUILDING_OBSTACLE_CELL_M);
end;

function ObstacleBucket(X,Z,Mask:Integer):Integer;inline;
begin
  Result:=Integer(((Int64(X)*73856093) xor (Int64(Z)*19349663)) and Mask);
end;

class function TBuildingObstacleIndex.Prepare(const Arr:TBuildingObstacleArray;
  ATileKey:Int64):TPreparedObstacleGrid;
const MaxPageLinks=1024*1024;
var I,X,Z,X0,X1,Z0,Z1,H,N,Mask:Integer;
    CellWidth,CellHeight:Int64;
begin
  Result:=Default(TPreparedObstacleGrid);
  if Length(Arr)=0 then Exit;
  Result.Key:=ATileKey;
  Result.Obstacles:=Arr;
  Result.MinX:=High(Integer);Result.MinZ:=High(Integer);
  Result.MaxX:=Low(Integer);Result.MaxZ:=Low(Integer);
  N:=0;
  for I:=0 to High(Arr) do begin
    WorldToCell(Arr[I].MinX,Arr[I].MinZ,X0,Z0);
    WorldToCell(Arr[I].MaxX,Arr[I].MaxZ,X1,Z1);
    Result.MinX:=Min(Result.MinX,X0);Result.MinZ:=Min(Result.MinZ,Z0);
    Result.MaxX:=Max(Result.MaxX,X1);Result.MaxZ:=Max(Result.MaxZ,Z1);
    { A country-scale footprint, or bad bounds in an old cache, must
      never allocate a world-size grid. Only that page falls back to
      testing its small list of boxes in the original order. }
    CellWidth:=Int64(X1)-X0+1;
    CellHeight:=Int64(Z1)-Z0+1;
    if (CellWidth<=0) or (CellHeight<=0) then Continue;
    if (CellWidth>MaxPageLinks) or (CellHeight>MaxPageLinks) or
       (CellWidth*CellHeight>MaxPageLinks-N) then Exit;
    Inc(N,CellWidth*CellHeight);
  end;
  Mask:=7;
  while Mask<N do Mask:=Mask*2+1;
  SetLength(Result.Heads,Mask+1);
  SetLength(Result.Links,N);
  { Prepending in reverse order preserves the original first-hit and
    equal-distance tie rules, including overlapping buildings. }
  N:=0;
  for I:=High(Arr) downto 0 do begin
    WorldToCell(Arr[I].MinX,Arr[I].MinZ,X0,Z0);
    WorldToCell(Arr[I].MaxX,Arr[I].MaxZ,X1,Z1);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
      H:=ObstacleBucket(X,Z,Mask);
      Result.Links[N].X:=X;Result.Links[N].Z:=Z;
      Result.Links[N].Index:=I;Result.Links[N].Next:=Result.Heads[H];
      Inc(N);Result.Heads[H]:=N;
    end;
  end;
end;

procedure TBuildingObstacleIndex.Adopt(const Prepared:TPreparedObstacleGrid);
var I,Page,Start,N:Integer;
    Joined:TPreparedObstacleGrid;
begin
  if Length(Prepared.Obstacles)=0 then Exit;
  Page:=Length(FPages);SetLength(FPages,Page+1);
  FPages[Page].Base:=FCount;
  FPages[Page].Grid:=Prepared;
  N:=FCount+Length(Prepared.Obstacles);
  if N>Length(FObs) then SetLength(FObs,Max(N,Length(FObs)+Length(FObs) div 2));
  for I:=0 to High(Prepared.Obstacles) do begin
    FObs[FCount]:=Prepared.Obstacles[I];
    FObs[FCount].TileKey:=Prepared.Key;
    Inc(FCount);
  end;
  { Only the cell chains need to survive along with the session array. }
  FPages[Page].Grid.Obstacles:=nil;
  { The editor and procedural sources may append one rectangle at a
    time. Combine adjacent runs of the same tile in powers of two.
    Normal publication of one prepared page per tile does no rehash. }
  Start:=Page;
  while (Start>0) and (FPages[Start-1].Grid.Key=Prepared.Key) and
        (FPages[Start].Base-FPages[Start-1].Base<=FCount-FPages[Start].Base) do
    Dec(Start);
  if Start<>Page then begin
    I:=FPages[Start].Base;
    Joined:=Prepare(Copy(FObs,I,FCount-I),Prepared.Key);
    Joined.Obstacles:=nil;
    FPages[Start].Grid:=Joined;
    SetLength(FPages,Start+1);
  end;
end;

procedure TBuildingObstacleIndex.AddObstacles(const Arr:TBuildingObstacleArray;
  ATileKey:Int64);
begin
  Adopt(Prepare(Arr,ATileKey));
end;

function TBuildingObstacleIndex.NextInCell(CX,CZ:Integer;var Cursor:TObstacleCursor;
  out Idx:Integer):Boolean;
var I,Limit:Integer;
begin
  while Cursor.Page<Length(FPages) do begin
    with FPages[Cursor.Page].Grid do begin
      if Length(Heads)=0 then begin
        Idx:=FPages[Cursor.Page].Base+Cursor.Link;
        Inc(Cursor.Link);
        if Cursor.Page+1<Length(FPages) then Limit:=FPages[Cursor.Page+1].Base
        else Limit:=FCount;
        if Idx+1>=Limit then begin Inc(Cursor.Page);Cursor.Link:=0 end;
        Exit(True);
      end;
      if Cursor.Link=0 then begin
        if (CX>=MinX) and (CX<=MaxX) and (CZ>=MinZ) and (CZ<=MaxZ) then
          Cursor.Link:=Heads[ObstacleBucket(CX,CZ,High(Heads))];
      end;
      while Cursor.Link>0 do begin
        I:=Cursor.Link-1;
        Cursor.Link:=Links[I].Next;
        if (Links[I].X=CX) and (Links[I].Z=CZ) then begin
          Idx:=FPages[Cursor.Page].Base+Links[I].Index;
          if Cursor.Link=0 then Inc(Cursor.Page);
          Exit(True);
        end;
      end;
    end;
    Inc(Cursor.Page);
  end;
  Result:=False;
end;

procedure TBuildingObstacleIndex.AddFromCasters(
  const Casters: TBuildingShadowCasters; ATileKey: Int64);
begin
  { BUILDING_OBSTACLE }
  AddObstacles(CastersToObstacles(Casters), ATileKey);
end;

procedure TBuildingObstacleIndex.RemoveTile(ATileKey: Int64);
begin
  RemoveTiles([ATileKey]);
end;

procedure TBuildingObstacleIndex.RemoveTiles(const TileKeys:array of Int64);
var I,J,K,First,Last,Pages,NewN:Integer;Remove:Boolean;
begin
  if (FCount=0) or (Length(TileKeys)=0) then Exit;
  Pages:=0;NewN:=0;
  for I:=0 to High(FPages) do begin
    Remove:=False;
    for K:=0 to High(TileKeys) do
      if FPages[I].Grid.Key=TileKeys[K] then begin Remove:=True;Break end;
    if Remove then Continue;
    First:=FPages[I].Base;
    if I<High(FPages) then Last:=FPages[I+1].Base else Last:=FCount;
    if Pages<>I then FPages[Pages]:=FPages[I];
    FPages[Pages].Base:=NewN;Inc(Pages);
    if First<>NewN then
      for J:=First to Last-1 do FObs[NewN+J-First]:=FObs[J];
    Inc(NewN,Last-First);
  end;
  if NewN=FCount then Exit;
  FCount:=NewN;
  SetLength(FPages,Pages);
  SetLength(FObs,FCount);
end;

function PointEdgeDist2(const V, E0, E1: TVector3): Single;
var T, DX, DZ, Len2: Single;
begin
  DX:=E1.X-E0.X; DZ:=E1.Z-E0.Z; Len2:=Sqr(DX)+Sqr(DZ);
  if Len2<1e-8 then Exit(Sqr(V.X-E0.X)+Sqr(V.Z-E0.Z));
  T:=EnsureRange(((V.X-E0.X)*DX+(V.Z-E0.Z)*DZ)/Len2,0.0,1.0);
  Result:=Sqr(V.X-E0.X-T*DX)+Sqr(V.Z-E0.Z-T*DZ);
end;

function TBuildingObstacleIndex.FindObstacleAt(WX, WZ: Single;
  out ObsIdx: Integer; Clearance, MinDeckY: Single): Boolean;
var
  CX, CZ, X0, X1, Z0, Z1, J, Idx: Integer;
  Cursor:TObstacleCursor;
  P: TVector3;
  Blocked: Boolean;
begin
  Result := False;
  ObsIdx := -1;
  if FCount = 0 then Exit;
  { The nearest wall may belong to the neighbouring spatial cell. }
  WorldToCell(WX-Clearance, WZ-Clearance, X0, Z0);
  WorldToCell(WX+Clearance, WZ+Clearance, X1, Z1);
  P := Vector3(WX, 0, WZ);
  for CZ:=Z0 to Z1 do for CX:=X0 to X1 do begin
    Cursor:=Default(TObstacleCursor);
    while NextInCell(CX,CZ,Cursor,Idx) do
    with FObs[Idx] do
    begin
      if MaxY+BUILDING_ROUTE_CLEARANCE_M<MinDeckY then Continue;
      if (WX < MinX-Clearance) or (WX > MaxX+Clearance) or
         (WZ < MinZ-Clearance) or (WZ > MaxZ+Clearance) then
        Continue;
      Blocked:=PointInPolygonXZ(P, Footprint);
      if (not Blocked) and (Clearance>0) then
        for J:=0 to High(Footprint) do
          if PointEdgeDist2(P,Footprint[J],Footprint[(J+1) mod Length(Footprint)])<Sqr(Clearance) then
          begin Blocked:=True; Break end;
      if Blocked then
      begin
        ObsIdx := Idx;
        Exit(True);
      end;
    end;
  end;
end;

function TBuildingObstacleIndex.TryQuery(WX, WZ: Single;
  out ABaseY, AMaxY: Single): Boolean;
var
  Idx: Integer;
begin
  { BUILDING_OBSTACLE }
  Result := FindObstacleAt(WX, WZ, Idx);
  if Result then
  begin
    ABaseY := FObs[Idx].BaseY;
    AMaxY  := FObs[Idx].MaxY;
  end
  else
  begin
    ABaseY := 0;
    AMaxY  := 0;
  end;
end;

function ClosestEdgePush(const PX, PZ: Single;
  const Poly: array of TVector3; Margin: Single;
  out OutX, OutZ: Single): Boolean;
var
  N, I, J: Integer;
  Ax, Az, Bx, Bz, ABx, ABz, APx, APz, Len2, T, Qx, Qz, Dx, Dz, Dist, Best: Single;
  Nx, Nz, NLen: Single;
  Inside: Boolean;
  Area: Double;
begin
  { BUILDING_OBSTACLE: nearest point on polygon edges + outward push. }
  Result := False;
  N := Length(Poly);
  if N < 3 then Exit;
  Inside:=PointInPolygonXZ(Vector3(PX,0,PZ),Poly);
  Area:=0;
  for I:=0 to N-1 do
  begin
    J:=(I+1) mod N;
    Area:=Area+(Double(Poly[I].X)-Poly[0].X)*(Double(Poly[J].Z)-Poly[0].Z)
      -(Double(Poly[J].X)-Poly[0].X)*(Double(Poly[I].Z)-Poly[0].Z);
  end;
  Best := 1e30;
  OutX := PX;
  OutZ := PZ;
  for I := 0 to N - 1 do
  begin
    J := (I + 1) mod N;
    Ax := Poly[I].X; Az := Poly[I].Z;
    Bx := Poly[J].X; Bz := Poly[J].Z;
    ABx := Bx - Ax; ABz := Bz - Az;
    Len2 := ABx * ABx + ABz * ABz;
    if Len2 < 1e-8 then Continue;
    APx := PX - Ax; APz := PZ - Az;
    T := (APx * ABx + APz * ABz) / Len2;
    if T < 0 then T := 0 else if T > 1 then T := 1;
    Qx := Ax + T * ABx;
    Qz := Az + T * ABz;
    Dx := PX - Qx;
    Dz := PZ - Qz;
    Dist := Sqrt(Dx * Dx + Dz * Dz);
    if Dist < Best then
    begin
      Best := Dist;
      { Outward normal, including points exactly on a wall, for either winding. }
      Nx := ABz;
      Nz := -ABx;
      if Area<0 then begin Nx:=-Nx; Nz:=-Nz end;
      NLen := Sqrt(Nx * Nx + Nz * Nz);
      if NLen > 1e-6 then
      begin
        Nx := Nx / NLen;
        Nz := Nz / NLen;
      end
      else
      begin
        Nx := 0;
        Nz := 0;
      end;
      { If almost on edge, use normal; else push from closest point outward }
      if Dist < 1e-4 then
      begin
        OutX := Qx + Nx * Margin;
        OutZ := Qz + Nz * Margin;
      end
      else
      begin
        { Interior points cross the wall; exterior points stay on their side. }
        if Inside then begin Dx:=-Dx; Dz:=-Dz end;
        OutX := Qx + (Dx / Dist) * Margin;
        OutZ := Qz + (Dz / Dist) * Margin;
      end;
      Result := True;
    end;
  end;
end;

function TBuildingObstacleIndex.TryPushOutXZ(var WX, WZ: Single;
  out ABaseY, AMaxY: Single; Clearance, MinDeckY: Single): Boolean;
var
  Idx: Integer;
  NX, NZ: Single;
  Guard: Integer;
begin
  { BUILDING_OBSTACLE: up to 3 pushes if nested/overlapping footprints. }
  Result := False;
  ABaseY := 0;
  AMaxY := 0;
  for Guard := 0 to 2 do
  begin
    if not FindObstacleAt(WX, WZ, Idx, Clearance, MinDeckY) then Break;
    ABaseY := FObs[Idx].BaseY;
    AMaxY  := FObs[Idx].MaxY;
    if ClosestEdgePush(WX, WZ, FObs[Idx].Footprint,
         Max(BUILDING_OBSTACLE_MARGIN_M,Clearance+0.05), NX, NZ) then
    begin
      WX := NX;
      WZ := NZ;
      Result := True;
    end
    else
      Break;
  end;
end;


function TBuildingObstacleIndex.ConstrainBoxMove(const From,Forward,HalfSize:TVector3;
  var Target:TVector3):Boolean;
var P,Move,Dir,Normal,Correction,Original:TVector3; Pass:Integer;
  HalfX,HalfZ,Width,Long,HitT,Along,T:Double;
  function Scan(Depenetrate:Boolean):Boolean;
  var X0,X1,Z0,Z1,CX,CZ,OX,OZ,Idx,J:Integer; Cursor:TObstacleCursor;
    QueryMinX,QueryMaxX,QueryMinZ,QueryMaxZ,Fraction,Best:Double; Push,N:TVector3;
  begin
    Result:=False;HitT:=1;Best:=1e30;
    QueryMinX:=P.X-HalfX;QueryMaxX:=P.X+HalfX;QueryMinZ:=P.Z-HalfZ;QueryMaxZ:=P.Z+HalfZ;
    if not Depenetrate then begin
      QueryMinX:=Min(QueryMinX,P.X+Move.X-HalfX);QueryMaxX:=Max(QueryMaxX,P.X+Move.X+HalfX);
      QueryMinZ:=Min(QueryMinZ,P.Z+Move.Z-HalfZ);QueryMaxZ:=Max(QueryMaxZ,P.Z+Move.Z+HalfZ);
    end;
    WorldToCell(QueryMinX,QueryMinZ,X0,Z0);WorldToCell(QueryMaxX,QueryMaxZ,X1,Z1);
    for CZ:=Z0 to Z1 do for CX:=X0 to X1 do begin
      Cursor:=Default(TObstacleCursor);
      while NextInCell(CX,CZ,Cursor,Idx) do
      with FObs[Idx] do begin
        if (Self.FObs[Idx].MaxX<QueryMinX) or (Self.FObs[Idx].MinX>QueryMaxX) or
          (Self.FObs[Idx].MaxZ<QueryMinZ) or (Self.FObs[Idx].MinZ>QueryMaxZ) then Continue;
        { BaseY is the TOP of a level foundation, often several metres
          above the street on a slope. It is not an opening underneath
          the house. Solid ground footprints include their foundations;
          actual passages were already subtracted by CastersToObstacles. }
        if Min(From.Y,Target.Y)>=MaxY-0.001 then Continue;
        { A building spanning cells is visited exactly once, without a
          temporary set or allocating a candidate array every physics step. }
        WorldToCell(Self.FObs[Idx].MinX,Self.FObs[Idx].MinZ,OX,OZ);
        if (CX<>Max(X0,OX)) or (CZ<>Max(Z0,OZ)) then Continue;
        if Depenetrate then begin
          if PushBuildingBox(P,Dir,Width,Long,Footprint,Push) and
             (Push.LengthSqr<Best) then begin
            Best:=Push.LengthSqr;Correction:=Push;Result:=True;
          end;
        end else
          for J:=0 to High(Footprint) do
            if SweepBuildingEdge(P,Move,Dir,Footprint[J],
              Footprint[(J+1) mod Length(Footprint)],Width,Long,Fraction,N) and
              (Fraction<=HitT) then begin
              HitT:=Fraction;Normal:=N;Result:=True;
            end;
      end;
    end;
  end;
begin
  Result:=False;if FCount=0 then Exit;
  Original:=Target;P:=From;Move:=Target-From;Move.Y:=0;
  Dir:=Vector3(Forward.X,0,Forward.Z);
  if Dir.LengthSqr<1e-12 then Dir:=Vector3(0,0,1) else Dir:=Dir.Normalize;
  Width:=Max(0.01,HalfSize.X);Long:=Max(0.01,HalfSize.Z);
  HalfX:=Abs(Dir.X)*Long+Abs(Dir.Z)*Width;
  HalfZ:=Abs(Dir.Z)*Long+Abs(Dir.X)*Width;
  for Pass:=0 to 3 do begin
    if not Scan(True) then Break;
    P:=P+Correction;Result:=True;
  end;
  for Pass:=0 to 2 do begin
    if Move.LengthSqr<1e-12 then Break;
    if not Scan(False) then begin P:=P+Move;Move:=Vector3(0,0,0);Break end;
    Result:=True;
    Along:=-(Double(Move.X)*Normal.X+Double(Move.Z)*Normal.Z);
    T:=Max(0,HitT-BuildingContactSkin/Max(1e-9,Along));
    P:=P+Move*T;Move:=Move*(1-T);
    Along:=Double(Move.X)*Normal.X+Double(Move.Z)*Normal.Z;
    if Along<0 then Move:=Move-Normal*Along;
  end;
  if Result then begin Target.X:=P.X;Target.Z:=P.Z end
  else Target:=Original;
end;

function TBuildingObstacleIndex.SnapshotNear(WX, WZ, Radius: Single): TBuildingObstacleArray;
var I,N: Integer;
begin
  Result:=nil; N:=0;
  Radius:=EnsureRange(Radius,1.0,200.0);
  for I:=0 to FCount-1 do
    with FObs[I] do
      if (MaxX>=WX-Radius) and (MinX<=WX+Radius) and
         (MaxZ>=WZ-Radius) and (MinZ<=WZ+Radius) then
      begin
        if N=Length(Result) then SetLength(Result,Max(16,N*2));
        Result[N]:=FObs[I]; Inc(N);
      end;
  SetLength(Result,N);
end;

function TBuildingObstacleIndex.FindDetour(const Start, Target: TVector3;
  out Points: TDetourPoints; MinDeckY: Single): TDetourResult;
const
  MaxNodes = 1024;
  MaxObstacles = 256;
  Clearance = BUILDING_ROUTE_CLEARANCE_M;
  CornerMargin = 1.5;
var
  Ids: array[0..MaxObstacles-1] of Integer;
  Nodes: array[0..MaxNodes-1] of TVector3;
  Dist: array[0..MaxNodes-1] of Single;
  Prev: array[0..MaxNodes-1] of Integer;
  Done: array[0..MaxNodes-1] of Boolean;
  NC, OC, X0, X1, Z0, Z1, X, Z, I, J, K, Idx, Best, P, PointCount: Integer;
  Cursor:TObstacleCursor;
  Seen: Boolean;
  A, B, C, N1, N2, Q: TVector3;
  Area: Double;
  L, DotN, D, BestD: Single;

  function Cross2(const U, V, W: TVector3): Double;
  begin
    Result := (Double(V.X)-U.X)*(Double(W.Z)-U.Z)
      -(Double(V.Z)-U.Z)*(Double(W.X)-U.X);
  end;

  function ClearLine(const U, V: TVector3): Boolean;
  var O, E, F: Integer; E0,E1: TVector3; C0,C1,C2,C3: Double;
  begin
    Result:=False;
    for O:=0 to OC-1 do
    with FObs[Ids[O]] do
    begin
      if (Min(U.X,V.X)>MaxX+Clearance) or (Max(U.X,V.X)<MinX-Clearance)
        or (Min(U.Z,V.Z)>MaxZ+Clearance) or (Max(U.Z,V.Z)<MinZ-Clearance) then Continue;
      if PointInPolygonXZ(U,Footprint) or PointInPolygonXZ(V,Footprint) then Exit;
      for E:=0 to High(Footprint) do
      begin
        F:=(E+1) mod Length(Footprint); E0:=Footprint[E]; E1:=Footprint[F];
        C0:=Cross2(U,V,E0); C1:=Cross2(U,V,E1);
        C2:=Cross2(E0,E1,U); C3:=Cross2(E0,E1,V);
        if (C0*C1<0) and (C2*C3<0) then Exit;
        if Min(Min(PointEdgeDist2(U,E0,E1),PointEdgeDist2(V,E0,E1)),
          Min(PointEdgeDist2(E0,U,V),PointEdgeDist2(E1,U,V)))<Sqr(Clearance) then Exit;
      end;
    end;
    Result:=True;
  end;

begin
  Points:=nil;
  Result:=drUnavailable;
  if Sqr(Target.X-Start.X)+Sqr(Target.Z-Start.Z)>Sqr(BUILDING_ROUTE_MAX_SPAN_M) then Exit;
  OC:=0;
  WorldToCell(Min(Start.X,Target.X)-12,Min(Start.Z,Target.Z)-12,X0,Z0);
  WorldToCell(Max(Start.X,Target.X)+12,Max(Start.Z,Target.Z)+12,X1,Z1);
  for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
    Cursor:=Default(TObstacleCursor);
    while NextInCell(X,Z,Cursor,Idx) do
      begin
        { Filter before taking up space in the bounded visibility graph.
          A building below a flyover is still solid for the road below. }
        if FObs[Idx].MaxY+Clearance<MinDeckY then Continue;
        Seen:=False;
        for J:=0 to OC-1 do if Ids[J]=Idx then begin Seen:=True; Break end;
        if Seen then Continue;
        if OC=MaxObstacles then Exit;
        Ids[OC]:=Idx; Inc(OC);
      end;
  end;
  { A clear path requires testing all cells in the search rectangle. }
  if ClearLine(Start,Target) then Exit(drClear);
  { The destination needs the same wall clearance as every graph edge.
    A point just outside a footprint can still be unreachable; let route
    preparation skip it, exactly like a point inside the building. }
  if not ClearLine(Target,Target) then Exit(drTargetBlocked);
  { Only a confirmed obstruction can use the local last resort. An
    overlong or incomplete search above remains drUnavailable. }
  Result:=drNoPassage;
  Nodes[0]:=Start; Nodes[1]:=Target; NC:=2;
  for I:=0 to OC-1 do
  with FObs[Ids[I]] do
  begin
    Area:=0;
    for J:=0 to High(Footprint) do
    begin
      K:=(J+1) mod Length(Footprint);
      Area:=Area+(Double(Footprint[J].X)-Footprint[0].X)*(Double(Footprint[K].Z)-Footprint[0].Z)
        -(Double(Footprint[K].X)-Footprint[0].X)*(Double(Footprint[J].Z)-Footprint[0].Z);
    end;
    for J:=0 to High(Footprint) do
    begin
      A:=Footprint[(J+Length(Footprint)-1) mod Length(Footprint)];
      B:=Footprint[J]; C:=Footprint[(J+1) mod Length(Footprint)];
      N1:=Vector3(B.Z-A.Z,0,A.X-B.X); L:=N1.Length;
      if L<0.001 then Continue; N1:=N1/L;
      N2:=Vector3(C.Z-B.Z,0,B.X-C.X); L:=N2.Length;
      if L<0.001 then Continue; N2:=N2/L;
      if Area<0 then begin N1:=-N1; N2:=-N2 end;
      Q:=N1+N2; DotN:=Q.X*N1.X+Q.Z*N1.Z;
      if DotN<0.15 then Continue;
      Q:=B+Q*(CornerMargin/DotN); Q.Y:=Start.Y;
      if not ClearLine(Q,Q) then Continue;
      if NC=MaxNodes then Exit;
      Nodes[NC]:=Q; Inc(NC);
    end;
  end;
  for I:=0 to NC-1 do begin Dist[I]:=1e30; Prev[I]:=-1; Done[I]:=False end;
  Dist[0]:=0;
  for K:=0 to NC-1 do
  begin
    Best:=-1; BestD:=1e30;
    for I:=0 to NC-1 do if (not Done[I]) and (Dist[I]<BestD) then
      begin Best:=I; BestD:=Dist[I] end;
    if Best<0 then Exit;
    if Best=1 then Break;
    Done[Best]:=True;
    for I:=1 to NC-1 do if not Done[I] then
    begin
      D:=BestD+Sqrt(Sqr(Nodes[I].X-Nodes[Best].X)+Sqr(Nodes[I].Z-Nodes[Best].Z));
      if (D<Dist[I]) and ClearLine(Nodes[Best],Nodes[I]) then
        begin Dist[I]:=D; Prev[I]:=Best end;
    end;
  end;
  if Prev[1]<0 then Exit;
  PointCount:=0; P:=1;
  while P<>0 do begin Inc(PointCount); P:=Prev[P]; if P<0 then Exit end;
  SetLength(Points,PointCount); P:=1;
  for I:=PointCount-1 downto 0 do begin Points[I]:=Nodes[P]; P:=Prev[P] end;
  Result:=drFound;
end;

function TBuildingObstacleIndex.ResolveCamera(var Cam: TVector3): Boolean;
var
  X, Z, BaseY, MaxY: Single;
  Pushed: Boolean;
begin
  { BUILDING_OBSTACLE: camera push-out + soft roof lift. }
  Result := False;
  X := Cam.X;
  Z := Cam.Z;
  Pushed := TryPushOutXZ(X, Z, BaseY, MaxY);
  if Pushed then
  begin
    Cam.X := X;
    Cam.Z := Z;
    Result := True;
  end;
  { If still over a building (push failed / deep inside) or after push still
    under roof height when near previous footprint — lift above MaxY. }
  if TryQuery(Cam.X, Cam.Z, BaseY, MaxY) then
  begin
    if Cam.Y < MaxY + BUILDING_OBSTACLE_LIFT_MARGIN_M then
    begin
      Cam.Y := MaxY + BUILDING_OBSTACLE_LIFT_MARGIN_M;
      Result := True;
    end;
  end
  else if Pushed and (Cam.Y < MaxY + BUILDING_OBSTACLE_LIFT_MARGIN_M) then
  begin
    { Just exited footprint but camera was below roof — soft lift once. }
    if Cam.Y < MaxY then
    begin
      Cam.Y := MaxY + BUILDING_OBSTACLE_LIFT_MARGIN_M * 0.5;
      Result := True;
    end;
  end;
end;

end.

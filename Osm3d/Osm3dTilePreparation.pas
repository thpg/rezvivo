unit Osm3dTilePreparation;

{$I castleconf.inc}
{$modeswitch advancedrecords}

interface

uses CastleVectors, Osm3dGeoMath, Osm3dGeoTileGrid, Osm3dTileX3D,
  Osm3dBuildingObstacleIndex, Osm3dGroundComposite, Osm3dRoadCurbs, Osm3dRenderGrass, Osm3dVergeObjects;

const
  { Must agree for index construction and every ground query. }
  GroundGridN = 64;

type
  { A face can belong to a different tile from the one containing the
    contact point. Keep bounds in the same world frame as wheel patches.
    There are no scene/mesh references in this small spatial index. }
  TGroundRect = record
    MinX, MinZ, MaxX, MaxZ: Single;
    class function Box(X0,Z0,X1,Z1:Single):TGroundRect; static; inline;
    function Touches(const B:TGroundRect):Boolean; inline;
    procedure Include(const B:TGroundRect);
  end;
  TGroundLink = record
    Key:Int64;
    Bounds:TGroundRect;
  end;
  TGroundCoverage = record
    Nominal, Surface:TGroundRect;
    Links:array of TGroundLink;
    procedure Init(const TileRect:TGroundRect);
    procedure Link(Key:Int64;const Bounds:TGroundRect);
    procedure Unlink(Key:Int64);
    function Next(const Query:TGroundRect;Start:Integer):Integer; inline;
  end;

  { A numeric snapshot, produced by the scene thread. Curbs consists of
    reference-counted arrays and remains read-only until publication.
    A nil model means an already resident or unaddressable tile. }
  TTileCpuInput = record
    Model:TTileModel;
    CenterX,CenterZ:Single;
    ScaleX:Double;
    CpuFieldRequired:Boolean;
    Curbs:TCurbMesh;
  end;
  TTileCpuInputs = array of TTileCpuInput;

  TGroundPositionArray = array of TVector3;
  TGroundIndexArray = array of Cardinal;
  TGroundMaterialArray = array of SmallInt;
  TGroundBinArray = array of array of Integer;
  TPreparedTileGround = record
    HasMarineWater, GroundHasField: Boolean;
    GroundCurbFirst: Integer;
    GroundMinX, GroundMaxX, GroundMinZ, GroundMaxZ: Single;
    GroundVertices: TGroundPositionArray;
    GroundIndices: TGroundIndexArray;
    GroundMaterials:TGroundMaterialArray;
    GroundBin: TGroundBinArray;
  end;
  { Numeric side-products belong to one exclusively job-owned tile model.
    Mesh array getters may trim capacity; no other worker may read the model.
    These products are not serialized and contain no live scene. }
  TPreparedTileCpu = record
    Ready, GroundWasCpu, GrassPrepared: Boolean;
    JobSerial: QWord;
    Model: TTileModel;
    TileId: TGeoTileId;
    ModelGenHash: string;
    Origin: TLatLon;
    CenterX, CenterZ: Single;
    ScaleX: Double;
    Ground: TPreparedTileGround;
    Grass: TPreparedGrassSources;
    VergeObjects: TVergeObjectIndex;
    Buildings:TPreparedObstacleGrid;
  end;
  TPreparedTileCpuArray = array of TPreparedTileCpu;

{ Numeric-only extraction. Callers own Model/Curbs for the duration. }
function PrepareTileGround(AModel: TTileModel; const Curbs: TCurbMesh;
  ScaleX: Double; CpuFieldRequired: Boolean): TPreparedTileGround;
function PrepareTileGrass(Model: TTileModel; CenterX,CenterZ: Single;
  ScaleX: Double; const Rules: TGrassSourceRules;const Verges:TTileVerges=nil;
  const Pads:TEntryPads=nil): TPreparedGrassSources;
function PreparedTileCpuMatches(const Data:TPreparedTileCpu; Model:TTileModel;
  const TileId:TGeoTileId; Serial:QWord;const Origin:TLatLon;
  CenterX,CenterZ:Single;ScaleX:Double):Boolean;
function PrepareTileCpu(Model:TTileModel;const Curbs:TCurbMesh;Serial:QWord;
  const Origin:TLatLon;CenterX,CenterZ:Single;ScaleX:Double;
  CpuFieldRequired,WithGrass:Boolean;const Rules:TGrassSourceRules):TPreparedTileCpu;

implementation

uses Math, Osm3dManholeData, Osm3dGrassCover, Osm3dGeomMesh, Osm3dSceneMaterials, Osm3dGpuGround, Osm3dWaterProfile;

class function TGroundRect.Box(X0,Z0,X1,Z1:Single):TGroundRect;
begin
  Result.MinX:=X0; Result.MinZ:=Z0; Result.MaxX:=X1; Result.MaxZ:=Z1;
end;

function TGroundRect.Touches(const B:TGroundRect):Boolean;
begin
  Result:=(MinX<=B.MaxX) and (MaxX>=B.MinX) and (MinZ<=B.MaxZ) and (MaxZ>=B.MinZ);
end;

procedure TGroundRect.Include(const B:TGroundRect);
begin
  MinX:=Min(MinX,B.MinX); MinZ:=Min(MinZ,B.MinZ);
  MaxX:=Max(MaxX,B.MaxX); MaxZ:=Max(MaxZ,B.MaxZ);
end;

procedure TGroundCoverage.Init(const TileRect:TGroundRect);
begin
  Nominal:=TileRect;
  Surface:=TileRect;
  Links:=nil;
end;

procedure TGroundCoverage.Link(Key:Int64;const Bounds:TGroundRect);
const WeldMargin=1.0; { maintain the previous tolerance on clipped seams }
var I:Integer; Area:TGroundRect;
begin
  Area:=TGroundRect.Box(Bounds.MinX-WeldMargin,Bounds.MinZ-WeldMargin,
                        Bounds.MaxX+WeldMargin,Bounds.MaxZ+WeldMargin);
  if not Nominal.Touches(Area) then Exit;
  for I:=0 to High(Links) do if Links[I].Key=Key then begin
    Links[I].Bounds:=Area;
    Exit;
  end;
  I:=Length(Links);
  SetLength(Links,I+1);
  Links[I].Key:=Key;
  Links[I].Bounds:=Area;
end;

procedure TGroundCoverage.Unlink(Key:Int64);
var I:Integer;
begin
  for I:=0 to High(Links) do if Links[I].Key=Key then begin
    Links[I]:=Links[High(Links)];
    SetLength(Links,Length(Links)-1);
    Exit;
  end;
end;

function TGroundCoverage.Next(const Query:TGroundRect;Start:Integer):Integer;
var I:Integer;
begin
  for I:=Start to High(Links) do
    if Links[I].Bounds.Touches(Query) then Exit(I);
  Result:=-1;
end;

function PrepareTileGrass(Model:TTileModel;CenterX,CenterZ:Single;
  ScaleX:Double;const Rules:TGrassSourceRules;const Verges:TTileVerges;
  const Pads:TEntryPads):TPreparedGrassSources;
var I,N,LegacyMaterial:Integer;Rec:TTileMeshRec;Local:Boolean;
    X,Z,L:Single;SX:Double;Trees:TGrassTrees;Pos,Axis:TVector3;K,B:Integer;
begin
  Result:=nil;if Model=nil then Exit;
  Local:=Length(Pads)>0;
  for I:=0 to Model.RoadSegCount-1 do if Model.RoadSegs[I].IsBridge then begin Local:=True;Break end;
  if not Local then
    for I:=0 to High(Model.Manholes) do if HasGrassSurround(Model.Manholes[I]) then begin Local:=True;Break end;
  if Local then begin X:=0;Z:=0;SX:=1 end
  else begin X:=CenterX;Z:=CenterZ;SX:=ScaleX end;
  SetLength(Result,Model.MeshCount);N:=0;
  for I:=0 to Model.MeshCount-1 do begin
    Rec:=Model.Meshes[I];
    if(Rec.Mesh=nil)or(Rec.Mesh.TriangleCount=0)then Continue;
    if(Rec.Material=smkSurface)and(Length(Rec.MatIds)=Rec.Mesh.VertexCount)then begin
      if I<Length(Verges) then
        Result[N]:=PrepareGrassTileSource(Rec.Mesh,Rec.MatIds,X,Z,
          SX,Rules,GROUND_MAT_GRASS,Verges[I].Distances,Verges[I].GrassEdges)
      else
        Result[N]:=PrepareGrassTileSource(Rec.Mesh,Rec.MatIds,X,Z,
          SX,Rules,GROUND_MAT_GRASS);
    end else if Rec.Material in[smkGrass,smkForest,smkScrub]then begin
      if Rec.Material=smkGrass then LegacyMaterial:=GROUND_MAT_GRASS
      else LegacyMaterial:=GROUND_MAT_FOREST_FLOOR;
      Result[N]:=PrepareGrassTileSource(Rec.Mesh,[],X,Z,SX,Rules,LegacyMaterial);
    end else Continue;
    if Local then PrepareGrassAtStructures(Result[N],Model,Rec,CenterX,CenterZ,ScaleX,Pads)
    else if Length(Result[N].Parapets)>0 then
      ClipGrassAtStructures(Result[N],Model,Rec,CenterX,CenterZ,ScaleX);
    Inc(N);
  end;
  SetLength(Result,N);
  if N>0 then begin
    Trees:=GrassTrees(Model,CenterX,CenterZ,ScaleX);
    { Walking beyond a landing presses a short irregular patch into the
      turf. Reuse the low-growth/soil field, leaving the mapping untouched. }
    B:=Length(Trees);
    SetLength(Trees,B+2*Length(Pads));
    for K:=0 to High(Pads) do with Pads[K] do begin
      Pos:=Origin+Across*0.5+Along;
      Axis:=Along;Axis.Y:=0;L:=Max(0.01,Axis.Length);Axis:=Axis*(1/L);
      Pos.X:=Pos.X*ScaleX+CenterX;Pos.Z:=Pos.Z+CenterZ;
      Trees[B+K*2]:=Vector4(Pos.X,Pos.Y,Pos.Z,1.53);
      Trees[B+K*2+1]:=Vector4(Pos.X+Axis.X*0.87,Pos.Y,Pos.Z+Axis.Z*0.87,1.26);
    end;
    for I:=0 to N-1 do Result[I].Trees:=Trees;
  end;
end;
function PreparedTileCpuMatches(const Data:TPreparedTileCpu;Model:TTileModel;
  const TileId:TGeoTileId;Serial:QWord;const Origin:TLatLon;
  CenterX,CenterZ:Single;ScaleX:Double):Boolean;
begin
  Result:=Data.Ready and(Model<>nil)and(Data.Model=Model)and
    (Data.JobSerial=Serial)and(Serial<>0)and Data.TileId.Equals(TileId)and
    (Data.Origin.Lat=Origin.Lat)and(Data.Origin.Lon=Origin.Lon)and
    (Data.CenterX=CenterX)and(Data.CenterZ=CenterZ)and(Data.ScaleX=ScaleX);
  if Result then Result:=Model.TileId.Equals(TileId)and(Data.ModelGenHash=Model.GenHash);
end;
function PrepareTileCpu(Model:TTileModel;const Curbs:TCurbMesh;Serial:QWord;
  const Origin:TLatLon;CenterX,CenterZ:Single;ScaleX:Double;
  CpuFieldRequired,WithGrass:Boolean;const Rules:TGrassSourceRules):TPreparedTileCpu;
begin
  Result:=Default(TPreparedTileCpu);if Model=nil then Exit;
  Result.JobSerial:=Serial;Result.Model:=Model;Result.TileId:=Model.TileId;
  Result.ModelGenHash:=Model.GenHash;Result.Origin:=Origin;
  Result.CenterX:=CenterX;Result.CenterZ:=CenterZ;Result.ScaleX:=ScaleX;
  Result.GroundWasCpu:=CpuFieldRequired;
  Result.Buildings:=TBuildingObstacleIndex.Prepare(
    OffsetObstaclesXZ(Model.BuildingObstacles,CenterX,CenterZ,ScaleX),Model.TileId.ToKey);
  Result.VergeObjects:=BuildVergeObjects(Model,CenterX,CenterZ,ScaleX);
  Result.Ground:=PrepareTileGround(Model,Curbs,ScaleX,CpuFieldRequired);
  if WithGrass then Result.Grass:=PrepareTileGrass(Model,CenterX,CenterZ,ScaleX,Rules,Curbs.Verges,Curbs.EntryPads);
  Result.GrassPrepared:=WithGrass;Result.Ready:=True;
end;

function PrepareTileGround(AModel: TTileModel; const Curbs: TCurbMesh;
  ScaleX: Double; CpuFieldRequired: Boolean): TPreparedTileGround;
const
  GROUND_MESH_KINDS = [smkTerrain, smkGrass, smkSurface, smkSand,
                       smkFarmland, smkForest];
var
  MeshI, T, K, GX, GZ, N, Idx: Integer;
  Source:TTileMeshRec;
  Msh: TMesh;
  A, B, C: TVector3;
  MinX, MaxX, MinZ, MaxZ: Single;
  HaveAny: Boolean;
  CellW, CellH: Single;
  TriCount, OutTri, VertexCount, OutVertex: Integer;
  TMinX, TMaxX, TMinZ, TMaxZ: Single;
  Gx0, Gx1, Gz0, Gz1: Integer;
  BinCount: array of Integer;   { фактическое число индексов в ячейке; Length() — ёмкость }
  Idxs: TMeshIndexArray;
  Verts: TMeshVertexArray;
  Kx: Double;
begin
  Result := Default(TPreparedTileGround);
  if AModel = nil then Exit;

  { 1) Tile-local XZ bounds + общее число треугольников терраина. }
  Result.HasMarineWater:=TileHasMarineWater(AModel);
  if not CpuFieldRequired then begin Result.GroundHasField:=True;Exit;end;
  Kx := ScaleX;
  HaveAny := False;
  MinX := 0; MaxX := 0; MinZ := 0; MaxZ := 0;
  TriCount := 0;
  VertexCount := 0;
  for MeshI := 0 to AModel.MeshCount - 1 do
  begin
    if not (AModel.Meshes[MeshI].Material in GROUND_MESH_KINDS) then Continue;
    Msh := AModel.Meshes[MeshI].Mesh;
    if Msh = nil then Continue;
    Inc(TriCount, Msh.TriangleCount);
    Inc(VertexCount, Msh.VertexCount);
    Verts := Msh.Vertices;
    for K := 0 to Msh.VertexCount - 1 do
    begin
      A := Verts[K].Position;
      A.X := A.X * Kx;
      if not HaveAny then
      begin
        MinX := A.X; MaxX := A.X; MinZ := A.Z; MaxZ := A.Z;
        HaveAny := True;
      end
      else
      begin
        if A.X < MinX then MinX := A.X;
        if A.X > MaxX then MaxX := A.X;
        if A.Z < MinZ then MinZ := A.Z;
        if A.Z > MaxZ then MaxZ := A.Z;
      end;
    end;
  end;
  if (not HaveAny) or (TriCount = 0)
     or (MaxX - MinX < 1.0) or (MaxZ - MinZ < 1.0) then Exit;

  { Preserve source indices: adjacent triangles share their positions.
    The triangle sequence and all coordinates remain unchanged. }
  SetLength(Result.GroundVertices, VertexCount + Length(Curbs.Positions));
  SetLength(Result.GroundIndices, TriCount * 3 + Length(Curbs.Indices));
  SetLength(Result.GroundMaterials,TriCount+Length(Curbs.Indices) div 3);
  for K:=0 to High(Result.GroundMaterials)do Result.GroundMaterials[K]:=-1;
  OutTri := 0;
  OutVertex := 0;
  for MeshI := 0 to AModel.MeshCount - 1 do
  begin
    Source:=AModel.Meshes[MeshI];
    if not (Source.Material in GROUND_MESH_KINDS) then Continue;
    Msh := Source.Mesh;
    if Msh = nil then Continue;
    Idxs := Msh.Indices;
    Verts := Msh.Vertices;
    for K := 0 to Msh.VertexCount - 1 do
    begin
      A := Verts[K].Position; A.X := A.X * Kx;
      Result.GroundVertices[OutVertex + K] := A;
    end;
    for K := 0 to Msh.TriangleCount * 3 - 1 do
      Result.GroundIndices[OutTri * 3 + K] := OutVertex + Idxs[K];
    if Length(Source.MatIds)=Msh.VertexCount then
      for K:=0 to Msh.TriangleCount-1 do
        if (Source.MatIds[Idxs[K*3]]=Source.MatIds[Idxs[K*3+1]])and
          (Source.MatIds[Idxs[K*3]]=Source.MatIds[Idxs[K*3+2]])then
          Result.GroundMaterials[OutTri+K]:=Source.MatIds[Idxs[K*3]];
    Inc(OutVertex, Msh.VertexCount);
    Inc(OutTri, Msh.TriangleCount);
  end;
  Result.GroundCurbFirst := OutTri;
  for K := 0 to High(Curbs.Positions) do
  begin
    A := Curbs.Positions[K];
    Result.GroundVertices[OutVertex + K] := A;
    MinX:=Min(MinX,A.X); MaxX:=Max(MaxX,A.X);
    MinZ:=Min(MinZ,A.Z); MaxZ:=Max(MaxZ,A.Z);
  end;
  for K := 0 to High(Curbs.Indices) do
    Result.GroundIndices[OutTri * 3 + K] := OutVertex + Curbs.Indices[K];
  TriCount := OutTri + Length(Curbs.Indices) div 3;
  for K:=OutTri to TriCount-1 do Result.GroundMaterials[K]:=GROUND_CONTACT_CURB;

  { 3) Bin-сетка GroundGridN x GroundGridN: треугольник попадает во все
       ячейки, которые пересекает его XZ-AABB. GroundYAt перебирает
       только треугольники своей ячейки. }
  N := GroundGridN;
  SetLength(Result.GroundBin, N * N);
  SetLength(BinCount, N * N);   { нули — ячейки пусты }
  CellW := (MaxX - MinX) / N;
  CellH := (MaxZ - MinZ) / N;
  if CellW <= 0 then CellW := 1.0;
  if CellH <= 0 then CellH := 1.0;

  for T := 0 to TriCount - 1 do
  begin
    A := Result.GroundVertices[Result.GroundIndices[T * 3    ]];
    B := Result.GroundVertices[Result.GroundIndices[T * 3 + 1]];
    C := Result.GroundVertices[Result.GroundIndices[T * 3 + 2]];
    TMinX := A.X; if B.X < TMinX then TMinX := B.X; if C.X < TMinX then TMinX := C.X;
    TMaxX := A.X; if B.X > TMaxX then TMaxX := B.X; if C.X > TMaxX then TMaxX := C.X;
    TMinZ := A.Z; if B.Z < TMinZ then TMinZ := B.Z; if C.Z < TMinZ then TMinZ := C.Z;
    TMaxZ := A.Z; if B.Z > TMaxZ then TMaxZ := B.Z; if C.Z > TMaxZ then TMaxZ := C.Z;

    Gx0 := Trunc((TMinX - MinX) / CellW);
    Gx1 := Trunc((TMaxX - MinX) / CellW);
    Gz0 := Trunc((TMinZ - MinZ) / CellH);
    Gz1 := Trunc((TMaxZ - MinZ) / CellH);
    if Gx0 < 0 then Gx0 := 0; if Gx1 > N - 1 then Gx1 := N - 1;
    if Gz0 < 0 then Gz0 := 0; if Gz1 > N - 1 then Gz1 := N - 1;

    for GZ := Gz0 to Gz1 do
      for GX := Gx0 to Gx1 do
      begin
        Idx := GZ * N + GX;
        { Capacity-doubling — не SetLength на каждый треугольник (O(n^2)
          реаллокаций на ячейку). Length() ячейки здесь — ёмкость,
          BinCount — фактическое число индексов. }
        if BinCount[Idx] >= Length(Result.GroundBin[Idx]) then
          SetLength(Result.GroundBin[Idx], BinCount[Idx] * 2 + 16);
        Result.GroundBin[Idx][BinCount[Idx]] := T;
        Inc(BinCount[Idx]);
      end;
  end;

  { Обрезать ёмкости до фактических счётчиков — GroundYAt итерирует Length(). }
  for Idx := 0 to N * N - 1 do
    if Length(Result.GroundBin[Idx]) <> BinCount[Idx] then
      SetLength(Result.GroundBin[Idx], BinCount[Idx]);

  Result.GroundMinX := MinX;
  Result.GroundMaxX := MaxX;
  Result.GroundMinZ := MinZ;
  Result.GroundMaxZ := MaxZ;
  Result.GroundHasField := True;
end;

end.

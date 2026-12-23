{ If a route has a real road under it but the coarse terrain intersects
  the pavement, cut only that terrain in memory. An independent upper road,
  a bridge and a roof with clearance must never be treated as a slope. }
function TDreamWorld.CutCrossingTerrain(const InvalidPoint: TVector3; Cancel: TThread): Boolean;
const
  Clearance = 0.08;
  MaxPasses = 8;
type
  TKind = (Ignored, Road, Terrain);
  THeights = specialize TDictionary<TVector3, Single>;
var
  Kind: array of TKind;
  Levels, Updates: THeights;
  Key: TVector3;
  I, J, K, L, T, B, Pass, Start, Last, BX, BZ: Integer;
  R: TTileMeshRec;
  Layer: TKind;
  Paved: TTriangle3;

  function Classify(const M: TDreamMaterial): TKind;
  begin
    Result := Ignored;
    if not M.Walkable or M.Water or (M.BuildingMaterial >= 0) or
      (M.FenceMaterial >= 0) then Exit;
    case M.GroundMaterial of
      GROUND_MAT_ASPHALT, GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_CYCLEWAY:
        Result := Road;
      -1, GROUND_MAT_GRASS, GROUND_MAT_SAND, GROUND_MAT_SOIL, GROUND_MAT_ROCK,
      GROUND_MAT_GRAVEL, GROUND_MAT_SANDY_SOIL:
        if not M.CastShadow then Result := Terrain;
    end;
  end;

  function TriangleAt(Index: Integer): TTriangle3; inline;
  begin
    with FTriangles[Index] do Result := Triangle3(A, B, C);
  end;

  function RoadMatchesRoute(Index: Integer): Boolean;
  var
    A: TTriangle3;
    P: TVector3;
    Dist: Single;
  begin
    A := TriangleAt(Index);
    Result := A.IsValid and TryTriangleRayCollision(P, Dist, A, A.Plane,
      InvalidPoint + Vector3(0, 0.1, 0), Vector3(0, -1, 0)) and
      (Abs(P.Y - InvalidPoint.Y) < 0.08);
  end;

  function SurfaceCrosses(const A, B: TTriangle3): Boolean;
  var K: Integer;
  begin
    if not (A.IsValid and B.IsValid) then Exit(False);
    for K := 0 to 2 do
      if IsTriangleSegmentCollision(A, B.Data[K], B.Data[(K + 1) mod 3]) or
         IsTriangleSegmentCollision(B, A.Data[K], A.Data[(K + 1) mod 3]) then Exit(True);
    Result := False;
  end;

  procedure CollectCut(Surface: Integer; const RoadTri: TTriangle3);
  var
    Original, A: TTriangle3;
    K: Integer;
    Top, Limit, Y, Existing: Single;
    V: TVector3;
  begin
    Original := TriangleAt(Surface);
    A := Original;
    Top := Min(RoadTri.Data[0].Y, Min(RoadTri.Data[1].Y, RoadTri.Data[2].Y));
    if Max(A.Data[0].Y, Max(A.Data[1].Y, A.Data[2].Y)) < Top - 0.035 then Exit;
    for K := 0 to 2 do
    begin
      if Levels.TryGetValue(Original.Data[K], Y) then A.Data[K].Y := Y;
      A.Data[K].Y := A.Data[K].Y + 0.035;
    end;
    if not SurfaceCrosses(A, RoadTri) then Exit;
    Limit := Top - Clearance;
    for K := 0 to 2 do
    begin
      V := Original.Data[K];
      if (A.Data[K].Y - 0.035 > Limit) and
         (not Updates.TryGetValue(V, Existing) or (Existing > Limit)) then
        Updates.AddOrSetValue(V, Limit);
    end;
  end;

  procedure MoveRootsWithTerrain(TileIndex: Integer);
  var
    Tree: TTileTreeRec;
    P: TVector3;
    IX, IZ, Index, Q: Integer;
    U, V, OldY, NewY, Target: Double;
    Found: Boolean;

    function AdjustedY(const Vertex: TVector3): Single; inline;
    begin
      if not Levels.TryGetValue(Vertex, Result) then Result := Vertex.Y;
    end;

  begin
    { FBins still holds the original surface here. Move a plant only if
      its own supporting triangle drops. Do not snap raised planters or
      vegetation on another storey to an unrelated level below. }
    for Index := 0 to Tiles[TileIndex].Model.TreeCount - 1 do
    begin
      if Index mod 512 = 0 then CheckCancel(Cancel);
      Tree := Tiles[TileIndex].Model.Trees[Index];
      P := Vector3(Tree.X, Tree.Y, Tree.Z) + Tiles[TileIndex].Offset;
      IX := Floor((P.X - FMinX) / FCellX);
      IZ := Floor((P.Z - FMinZ) / FCellZ);
      if (IX < 0) or (IX >= FGridX) or (IZ < 0) or (IZ >= FGridZ) then Continue;
      Found := False;
      Target := -1e30;
      for Q in FBins[IZ * FGridX + IX] do
        if Kind[Q] = Terrain then
        with FTriangles[Q] do
        begin
          if not DreamSurfaceWeights(A, B, C, P.X, P.Z, U, V) then Continue;
          OldY := U * A.Y + V * B.Y + (1 - U - V) * C.Y;
          if Abs(OldY - P.Y) > 0.08 then Continue;
          NewY := U * AdjustedY(A) + V * AdjustedY(B) + (1 - U - V) * AdjustedY(C);
          { Preserve a buried base. An overlapping unchanged face still
            supports the plant if two pieces meet under its centre. }
          if NewY < OldY - 0.0001 then NewY := NewY + Min(0.0, P.Y - OldY)
          else NewY := P.Y;
          Target := Max(Target, NewY);
          Found := True;
        end;
      if Found and (Target < P.Y - 0.0001) then
      begin
        Tree.Y := Target - Tiles[TileIndex].Offset.Y;
        Tiles[TileIndex].Model.SetTree(Index, Tree);
      end;
    end;
  end;

  procedure ApplyCut(Mesh: TMesh; const Offset: TVector3);
  var
    V: TMeshVertexArray;
    Idx: TMeshIndexArray;
    Changed, Recompute: array of Boolean;
    Normals: array of TVector3;
    I, J, A, B, C: Integer;
    P, N: TVector3;
    Y: Single;
    Dirty: Boolean;
  begin
    Dirty := False;
    V := Mesh.Vertices;
    SetLength(Changed, Length(V));
    for I := 0 to High(V) do
    begin
      P := V[I].Position;
      if not Levels.TryGetValue(P + Offset, Y) then Continue;
      P.Y := Y - Offset.Y;
      Mesh.SetVertexPosition(I, P);
      Changed[I] := True;
      Dirty := True;
    end;
    if not Dirty then Exit;
    { Recompute only the normals touched by changed faces. UVs, per-corner
      attributes, unrelated authored normals and connectivity stay intact. }
    Idx := Mesh.Indices;
    SetLength(Recompute, Length(V));
    SetLength(Normals, Length(V));
    for I := 0 to Mesh.TriangleCount - 1 do
    begin
      J := 3 * I;
      A := Idx[J]; B := Idx[J + 1]; C := Idx[J + 2];
      if Changed[A] or Changed[B] or Changed[C] then
      begin
        Recompute[A] := True; Recompute[B] := True; Recompute[C] := True;
      end;
      N := TVector3.CrossProduct(V[B].Position - V[A].Position, V[C].Position - V[A].Position);
      if N.Y < 0 then N := -N;
      Normals[A] := Normals[A] + N;
      Normals[B] := Normals[B] + N;
      Normals[C] := Normals[C] + N;
    end;
    for I := 0 to High(V) do
      if Recompute[I] and (Normals[I].LengthSqr > 1e-12) then
        Mesh.SetVertexNormal(I, Normals[I].Normalize);
  end;

begin
  Result := False;
  BX := Floor((InvalidPoint.X - FMinX) / FCellX);
  BZ := Floor((InvalidPoint.Z - FMinZ) / FCellZ);
  if (BX < 0) or (BX >= FGridX) or (BZ < 0) or (BZ >= FGridZ) then Exit;
  B := BZ * FGridX + BX;
  { Index order is the one used by BuildGround. Select the pavement mesh
    under the reported point, never a support on a different level. }
  SetLength(Kind, Length(FTriangles));
  Last := 0;
  for I := 0 to High(Tiles) do
    for J := 0 to Tiles[I].Model.MeshCount - 1 do
    begin
      R := Tiles[I].Model.Meshes[J];
      if not Material(R.Name).Walkable then Continue;
      Layer := Classify(Material(R.Name));
      Start := Last;
      Inc(Last, R.Mesh.TriangleCount);
      if Layer = Road then
      begin
        Layer := Ignored;
        for K in FBins[B] do
          if (K >= Start) and (K < Last) and RoadMatchesRoute(K) then
          begin
            Layer := Road;
            Break;
          end;
      end;
      for K := Start to Last - 1 do Kind[K] := Layer;
    end;

  Levels := THeights.Create;
  Updates := THeights.Create;
  try
    { Follow the intersection outwards from exposed edges. Never flatten
      an elevated surface on the strength of a projected overlap alone. }
    for Pass := 1 to MaxPasses do
    begin
      Updates.Clear;
      for B := 0 to High(FBins) do
      begin
        if B mod 1024 = 0 then CheckCancel(Cancel);
        for T in FBins[B] do
          if Kind[T] = Road then
          begin
            Paved := TriangleAt(T);
            for L in FBins[B] do
              if Kind[L] = Terrain then CollectCut(L, Paved);
          end;
      end;
      if Updates.Count = 0 then Break;
      for Key in Updates.Keys do Levels.AddOrSetValue(Key, Updates[Key]);
    end;
    if Levels.Count = 0 then Exit;
    for I := 0 to High(Tiles) do MoveRootsWithTerrain(I);
    for I := 0 to High(Tiles) do
      for J := 0 to Tiles[I].Model.MeshCount - 1 do
      begin
        CheckCancel(Cancel);
        R := Tiles[I].Model.Meshes[J];
        if Classify(Material(R.Name)) = Terrain then ApplyCut(R.Mesh, Tiles[I].Offset);
      end;
    Result := True;
  finally
    Updates.Free;
    Levels.Free;
  end;
end;

{ Evaluate finishes on material families, independently of the course.
  Older exports split a continuous outcrop into light and dark face groups.
  The bands now follow rock strata in world space, across those boundaries. }
function DreamStoneKind(const Name, MeshName: string): TDreamStone;
var Sediment, Masonry: Boolean;
begin
  Result := dsPlain;
  Sediment := (Name = 'sandstone') or (Name = 'sandstone_light') or (Name = 'sandstone_dark');
  Masonry := (Name = 'stone') or (Name = 'stone_light') or (Name = 'stone_dark') or (Name = 'concrete');
  if not (Sediment or Masonry) then Exit;
  if (Pos('_rails', MeshName) > 0) or (Pos('parapet', MeshName) > 0) then Exit(dsParapet);
  if (Pos('pier', MeshName) > 0) or (Pos('foundation', MeshName) > 0) or
    (Pos('_structure', MeshName) > 0) or (Name = 'concrete') then Exit(dsDressed);
  if Sediment then Result := dsStrata;
end;

{ A ribbon with two vertical faces and an upper cap. Validate every
  connection before changing anything. Imported arbitrary geometry is left
  alone. Stored coordinates run along each panel and from its foot to crest
  so that joints follow the real curve and grade of the road. }
function PrepareDreamParapet(Mesh: TMesh): Boolean;
const
  Pattern: array [0..5] of Integer = (0,1,2,0,2,3);
  Along: array [0..11] of Single = (0,1,1,0, 1,0,0,1, 0,1,1,0);
  Up: array [0..11] of Single = (0,0,1,1, 0,0,1,1, 1,1,1,1);
var
  I, J, K: Integer;
  V: TMeshVertexArray;
  Index: TMeshIndexArray;
  Normal, Across: TVector3;
begin
  Result := False;
  if (Mesh.VertexCount = 0) or (Mesh.VertexCount mod 12 <> 0) or
    (Mesh.TriangleCount <> Mesh.VertexCount div 2) then Exit;
  V := Mesh.Vertices;
  Index := Mesh.Indices;
  for I := 0 to High(Index) do
    if Integer(Index[I]) <> I div 6 * 4 + Pattern[I mod 6] then Exit;
  for K := 0 to Length(V) div 12 - 1 do
  begin
    I := K * 12;
    if ((V[I+3].Position - V[I+8].Position).LengthSqr > 1e-6) or
       ((V[I+2].Position - V[I+9].Position).LengthSqr > 1e-6) or
       ((V[I+7].Position - V[I+10].Position).LengthSqr > 1e-6) or
       ((V[I+6].Position - V[I+11].Position).LengthSqr > 1e-6) or
       (V[I+3].Position.Y < V[I].Position.Y + 0.1) or
       (V[I+7].Position.Y < V[I+4].Position.Y + 0.1) or
       (Abs(V[I+8].Normal.Y) < 0.80) or (Abs(V[I].Normal.Y) > 0.10) or
       (Abs(V[I+4].Normal.Y) > 0.10) then Exit;
  end;
  for K := 0 to Length(V) div 12 - 1 do
  begin
    I := K * 12;
    Across := V[I+8].Position + V[I+9].Position - V[I+10].Position - V[I+11].Position;
    for J := 0 to 11 do
    begin
      Normal := V[I+J].Normal;
      case J of
        0..3: if TVector3.DotProduct(Normal, Across) < 0 then Normal := -Normal;
        4..7: if TVector3.DotProduct(Normal, Across) > 0 then Normal := -Normal;
        else if Normal.Y < 0 then Normal := -Normal;
      end;
      Mesh.SetVertexNormal(I+J, Normal);
      Mesh.SetVertexUV(I+J, Vector2(Along[J], Up[J]));
    end;
  end;
  Mesh.MakeWindingMatchNormals;
  Result := True;
end;

{ Some terrain exporters label entire grid cells beside the road as
  gravel. This leaves large rectangular patches under bridges and on
  slopes. Only continue a stone surface when *every* verge triangle is
  broader than a road and its entire perimeter joins that same surface.
  Missing data or a real strip of gravel keeps the original rendering. }
procedure ResolveCoarseVerge(var Tile: TDreamTile; J: Integer; Cancel: TThread);
const MinBreadth = 6.0; { minimum triangle altitude in horizontal metres }
type
  TEdge = packed record A, B: TVector3 end;
  TEdgeMap = specialize TDictionary<TEdge, Byte>;
var
  Edges: TEdgeMap;
  Mesh: TMesh;
  V: TMeshVertexArray;
  Idx: TMeshIndexArray;
  L, K, Pending: Integer;
  A, B, C: TVector3;
  M: TDreamMaterial;

  function Edge(const P, Q: TVector3): TEdge; inline;
  begin
    if (P.X < Q.X) or ((P.X = Q.X) and ((P.Z < Q.Z) or
      ((P.Z = Q.Z) and (P.Y < Q.Y)))) then
    begin Result.A := P; Result.B := Q end
    else begin Result.A := Q; Result.B := P end;
  end;

  function AddEdge(const E: TEdge): Boolean;
  var Count: Byte;
  begin
    if not Edges.TryGetValue(E, Count) then
    begin Edges.Add(E, 1); Inc(Pending) end
    else begin
      if Count <> 1 then Exit(False);
      Edges[E] := 2;
      Dec(Pending);
    end;
    Result := True;
  end;

  procedure MatchEdge(const E: TEdge); inline;
  var Count: Byte;
  begin
    if Edges.TryGetValue(E, Count) and (Count = 1) then
    begin Edges.Remove(E); Dec(Pending) end;
  end;

  function Broad(const P, Q, R: TVector3): Boolean;
  var Longest, Area2: Double;
  begin
    Longest := Max(Sqr(P.X-Q.X) + Sqr(P.Z-Q.Z),
      Max(Sqr(R.X-Q.X) + Sqr(R.Z-Q.Z), Sqr(P.X-R.X) + Sqr(P.Z-R.Z)));
    Area2 := (Q.X-P.X)*(R.Z-P.Z) - (R.X-P.X)*(Q.Z-P.Z);
    Result := (Longest > 0) and (Sqr(Area2) >= Sqr(MinBreadth)*Longest);
  end;

  procedure ReadTriangle;
  begin
    if (K and 1023) = 0 then CheckCancel(Cancel);
    A := V[Idx[3*K]].Position;
    B := V[Idx[3*K+1]].Position;
    C := V[Idx[3*K+2]].Position;
  end;

begin
  M := Tile.SurfaceMaterials[J];
  if (M.GroundMaterial <> GROUND_MAT_GRAVEL) or not M.Walkable or M.Water or
     (M.GrassMaterial >= 0) or (M.GrassKind >= 0) or (M.BuildingMaterial >= 0) or
     (M.FenceMaterial >= 0) or (Pos('verge', LowerCase(Tile.Model.Meshes[J].Name)) = 0) then Exit;
  Edges := TEdgeMap.Create;
  try
    Mesh := Tile.Model.Meshes[J].Mesh;
    V := Mesh.Vertices;
    Idx := Mesh.Indices;
    Pending := 0;
    for K := 0 to Mesh.TriangleCount-1 do
    begin
      ReadTriangle;
      if not Broad(A, B, C) or not AddEdge(Edge(A, B)) or
        not AddEdge(Edge(B, C)) or not AddEdge(Edge(C, A)) then Exit;
    end;
    if Pending = 0 then Exit;
    for L := 0 to High(Tile.SurfaceMaterials) do
    begin
      M := Tile.SurfaceMaterials[L];
      if (M.Stone <> dsStrata) or not M.Walkable then Continue;
      Mesh := Tile.Model.Meshes[L].Mesh;
      V := Mesh.Vertices;
      Idx := Mesh.Indices;
      for K := 0 to Mesh.TriangleCount-1 do
      begin
        ReadTriangle;
        MatchEdge(Edge(A, B));
        MatchEdge(Edge(B, C));
        MatchEdge(Edge(C, A));
        if Pending = 0 then
        begin
          with Tile.SurfaceMaterials[J] do
          begin
            GroundMaterial := -1;
            Stone := dsStrata;
            Color := M.Color;
            Roughness := M.Roughness;
            Metallic := M.Metallic;
          end;
          Exit;
        end;
      end;
    end;
  finally Edges.Free end;
end;

procedure TDreamWorld.PrepareStone(Cancel: TThread);
type TNormalMap = specialize TDictionary<TVector3, TVector3>;
var
  Normals: TNormalMap;
  Pass, I, J, K: Integer;
  R: TTileMeshRec;
  M: TDreamMaterial;
  V: TMeshVertexArray;
  P, N: TVector3;
begin
  for I := 0 to High(Tiles) do
  begin
    SetLength(Tiles[I].SurfaceMaterials, Tiles[I].Model.MeshCount);
    for J := 0 to Tiles[I].Model.MeshCount - 1 do
    begin
      CheckCancel(Cancel);
      R := Tiles[I].Model.Meshes[J];
      M := Material(R.Name);
      if (M.Stone = dsParapet) and not PrepareDreamParapet(R.Mesh) then M.Stone := dsDressed;
      Tiles[I].SurfaceMaterials[J] := M;
    end;
    for J := 0 to Tiles[I].Model.MeshCount - 1 do ResolveCoarseVerge(Tiles[I], J, Cancel);
  end;
  { Only the normal is shared. No change to the contact surface, route,
    triangle count, collision geometry or authored cliffs with hard edges. }
  Normals := TNormalMap.Create;
  try
    for Pass := 0 to 1 do
      for I := 0 to High(Tiles) do
      begin
        for J := 0 to Tiles[I].Model.MeshCount - 1 do
        begin
          CheckCancel(Cancel);
          M := Tiles[I].SurfaceMaterials[J];
          if (M.Stone <> dsStrata) or not M.Walkable then Continue;
          R := Tiles[I].Model.Meshes[J];
          V := R.Mesh.Vertices;
          for K := 0 to High(V) do
          begin
            if (K and 4095) = 0 then CheckCancel(Cancel);
            P := V[K].Position + Tiles[I].Offset;
            if not Normals.TryGetValue(P, N) then N := TVector3.Zero;
            if Pass = 0 then Normals.AddOrSetValue(P, N + V[K].Normal)
            else if N.LengthSqr > 1e-8 then R.Mesh.SetVertexNormal(K, N.Normalize);
          end;
        end;
      end;
  finally Normals.Free end;
end;

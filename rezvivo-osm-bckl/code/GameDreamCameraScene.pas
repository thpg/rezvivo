unit GameDreamCameraScene;
{$mode objfpc}{$H+}
interface

uses Classes, CastleScene, CastleVectors, CastleTransform, CastleTriangles,
  X3DNodes, CastleBoxes, Osm3dDreamWorld, Osm3dGeomMesh;

{ A merged landscape can enclose the entire circuit. Its enclosing box can
  reject a ray but cannot be used as a contact. Keep one read-only index for
  the chase camera, independent of GPU upload order, LOD and GL context. }
type
  TDreamCameraTree = class
  private
    type
      TSource = record
        Vertices: TMeshVertexArray;
        Indices: TMeshIndexArray;
        Offset: TVector3;
      end;
      TFace = record
        Source, FirstIndex: Integer;
      end;
      TBranch = record
        Bounds: TBox3D;
        First, Count: Integer; { Count=0 denotes children First and First+1 }
      end;
    var
      FSources: array of TSource;
      FFaces: array of TFace;
      FBranches: array of TBranch;
    function FacePoints(const Face: TFace): TTriangle3; inline;
    procedure Compile(N: Integer; Cancel: TThread);
    function Intersect(const RayStartLocal, RayDirLocal: TVector3; var Best: Single): Boolean;
  end;

  TDreamCameraScene = class(TCastleScene)
  private
    FSurface: TDreamCameraTree;
    FModels: array of record
      Tree: TDreamCameraTree;
      Inverse: array of TMatrix4;
    end;
    procedure ClearGeometry;
  protected
    function LocalRayCollision(const RayOrigin, RayDirection: TVector3;
      const TrianglesToIgnoreFunc: TTriangleIgnoreFunc): TRayCollision; override;
  public
    destructor Destroy; override;
    function IndexModelGroup(Group: TTransformNode; Cancel: TThread): Boolean;
    procedure BuildCameraSurface(AWorld: TDreamWorld; Cancel: TThread);
  end;

implementation
uses SysUtils, Osm3dTileX3D, X3DFields;

type TThreadAccess = class(TThread);

function TDreamCameraTree.FacePoints(const Face: TFace): TTriangle3;
var I: Integer;
begin
  with FSources[Face.Source] do
    for I := 0 to 2 do
      Result.Data[I] := Vertices[Indices[Face.FirstIndex + I]].Position + Offset;
end;

procedure TDreamCameraTree.Compile(N: Integer; Cancel: TThread);
const LeafSize = 12;
var
  Centers: array of TVector3;
  Nodes, I, J, K: Integer;
  Tri: TTriangle3;

  procedure CheckCancel;
  begin
    if (Cancel <> nil) and TThreadAccess(Cancel).Terminated then
      raise EAbort.Create('Cancelled');
  end;

  procedure Partition(Node, First, Limit, Depth: Integer);
  var
    Box: TBox3D;
    Axis, I, Mid, Child: Integer;
    Pivot: Single;
    Tmp: TVector3;
    Ref: TFace;
    T: TTriangle3;
  begin
    CheckCancel;
    Box := TBox3D.Empty;
    if Limit - First <= LeafSize then
    begin
      for I := First to Limit - 1 do
      begin
        T := FacePoints(FFaces[I]);
        Box.Include(T.Data[0]);
        Box.Include(T.Data[1]);
        Box.Include(T.Data[2]);
      end;
      FBranches[Node].Bounds := Box;
      FBranches[Node].First := First;
      FBranches[Node].Count := Limit - First;
      Exit;
    end;

    Mid := First;
    if Depth < 32 then
    begin
      for I := First to Limit - 1 do Box.Include(Centers[I]);
      Tmp := Box.Data[1] - Box.Data[0];
      Axis := 0;
      if Tmp.Y > Tmp.X then Axis := 1;
      if Tmp.Z > Tmp.Data[Axis] then Axis := 2;
      Pivot := Box.Data[0].Data[Axis] + 0.5 * Tmp.Data[Axis];
      for I := First to Limit - 1 do
        if Centers[I].Data[Axis] < Pivot then
        begin
          Tmp := Centers[I]; Centers[I] := Centers[Mid]; Centers[Mid] := Tmp;
          Ref := FFaces[I]; FFaces[I] := FFaces[Mid]; FFaces[Mid] := Ref;
          Inc(Mid);
        end;
    end;
    { Coincident centers or a pathological distribution must still terminate. }
    if (Mid = First) or (Mid = Limit) then Mid := First + (Limit - First) div 2;
    Child := Nodes;
    Inc(Nodes, 2);
    if Nodes > Length(FBranches) then SetLength(FBranches, 2 * Nodes);
    FBranches[Node].Count := 0;
    FBranches[Node].First := Child;
    Partition(Child, First, Mid, Depth + 1);
    Partition(Child + 1, Mid, Limit, Depth + 1);
    Box := FBranches[Child].Bounds;
    Box.Include(FBranches[Child + 1].Bounds);
    FBranches[Node].Bounds := Box;
  end;

begin
  SetLength(FFaces, N);
  SetLength(Centers, N);
  K := 0;
  for I := 0 to High(FSources) do
    for J := 0 to Length(FSources[I].Indices) div 3 - 1 do
    begin
      if (K and 4095) = 0 then CheckCancel;
      FFaces[K].Source := I;
      FFaces[K].FirstIndex := J * 3;
      Tri := FacePoints(FFaces[K]);
      Centers[K] := (Tri.Data[0] + Tri.Data[1] + Tri.Data[2]) * (1.0 / 3.0);
      Inc(K);
    end;
  Nodes := 1;
  SetLength(FBranches, 1 + 3 * N div LeafSize);
  Partition(0, 0, N, 0);
  SetLength(FBranches, Nodes);
end;

function TDreamCameraTree.Intersect(const RayStartLocal, RayDirLocal: TVector3; var Best: Single): Boolean;
var Found: Boolean;

  procedure Visit(Index: Integer);
  var
    I: Integer;
    T: TTriangle3;
    Dist: Single;
    P: TVector3;
  begin
    with FBranches[Index] do
    begin
      if not Bounds.TryRayEntrance(P, Dist, RayStartLocal, RayDirLocal) or (Dist >= Best) then Exit;
      if Count = 0 then
      begin
        Visit(First);
        Visit(First + 1);
        Exit;
      end;
      for I := First to First + Count - 1 do
      begin
        T := FacePoints(FFaces[I]);
        { As in CGE, use a normalised plane. A tiny imported triangle
          scaled up to metres must not fail the parallel-ray tolerance. }
        if T.IsValid and TryTriangleRayCollision(P, Dist, T, T.NormalizedPlane, RayStartLocal, RayDirLocal)
          and (Dist < Best) then
        begin
          Best := Dist;
          Found := True;
        end;
      end;
    end;
  end;

begin
  Found := False;
  if Length(FBranches) > 0 then Visit(0);
  Result := Found;
end;

procedure TDreamCameraScene.ClearGeometry;
var I: Integer;
begin
  FreeAndNil(FSurface);
  for I := 0 to High(FModels) do FModels[I].Tree.Free;
  FModels := nil;
end;

destructor TDreamCameraScene.Destroy;
begin
  ClearGeometry;
  inherited;
end;

procedure TDreamCameraScene.BuildCameraSurface(AWorld: TDreamWorld; Cancel: TThread);
var
  I, J, N, S: Integer;
  R: TTileMeshRec;
begin
  ClearGeometry;
  FSurface := TDreamCameraTree.Create;
  N := 0;
  S := 0;
  for I := 0 to High(AWorld.Tiles) do
    for J := 0 to AWorld.Tiles[I].Model.MeshCount - 1 do
    begin
      if (Cancel <> nil) and TThreadAccess(Cancel).Terminated then raise EAbort.Create('Cancelled');
      R := AWorld.Tiles[I].Model.Meshes[J];
      if AWorld.Material(R.Name).Water or (R.Mesh.TriangleCount = 0) then Continue;
      if S = Length(FSurface.FSources) then SetLength(FSurface.FSources, S * 2 + 8);
      { Keep the existing immutable arrays alive with the visual. Never
        dereference the world or its tile objects during navigation. }
      FSurface.FSources[S].Vertices := R.Mesh.Vertices;
      FSurface.FSources[S].Indices := R.Mesh.Indices;
      FSurface.FSources[S].Offset := AWorld.Tiles[I].Offset;
      Inc(N, R.Mesh.TriangleCount);
      Inc(S);
    end;
  if N = 0 then Exit;
  SetLength(FSurface.FSources, S);
  FSurface.Compile(N, Cancel);
end;

type
  TModelReader = class
    Vertices: TMeshVertexArray;
    Indices: TMeshIndexArray;
    Failed: Boolean;
    function Visit(Node: TX3DNode; Stack: TX3DGraphTraverseStateStack;
      ParentInfo: PTraversingInfo; var IntoChildren: Boolean): Pointer;
  end;

function TModelReader.Visit(Node: TX3DNode; Stack: TX3DGraphTraverseStateStack;
  ParentInfo: PTraversingInfo; var IntoChildren: Boolean): Pointer;
var
  Geo: TIndexedTriangleSetNode;
  Points: TMFVec3f;
  M: TMatrix4;
  I, K, Start, Base: Integer;
begin
  Result := nil;
  if Failed then Exit;
  Failed := True;
  if not (TShapeNode(Node).Geometry is TIndexedTriangleSetNode) then Exit;
  Geo := TIndexedTriangleSetNode(TShapeNode(Node).Geometry);
  if not (Geo.Coord is TCoordinateNode) or (Geo.FdIndex.Count mod 3 <> 0) then Exit;
  Points := TCoordinateNode(Geo.Coord).FdPoint;
  M := Stack.Top.Transformation.Transform;
  Base := Length(Vertices);
  Start := Length(Indices);
  SetLength(Vertices, Base + Points.Count);
  SetLength(Indices, Start + Geo.FdIndex.Count);
  for I := 0 to Points.Count - 1 do
    Vertices[Base + I].Position := M.MultPoint(Points.Items[I]);
  for I := 0 to Geo.FdIndex.Count - 1 do
  begin
    K := Geo.FdIndex.Items[I];
    if (K < 0) or (K >= Points.Count) then Exit;
    Indices[Start + I] := Base + K;
  end;
  Failed := False;
end;

function TDreamCameraScene.IndexModelGroup(Group: TTransformNode; Cancel: TThread): Boolean;
var
  Input: TModelReader;
  Model: TX3DNode;
  Placement: TTransformNode;
  I, N: Integer;
  Mat: TTransformation;
begin
  Result := False;
  if (Group = nil) or (Group.FdChildren.Count = 0) then Exit;
  Model := nil;
  for I := 0 to Group.FdChildren.Count - 1 do
  begin
    if not (Group.FdChildren[I] is TTransformNode) then Exit;
    Placement := TTransformNode(Group.FdChildren[I]);
    if (Placement.FdChildren.Count <> 1) or (Placement.Scale.X = 0) or
      (Placement.Scale.Y = 0) or (Placement.Scale.Z = 0) then Exit;
    if Model = nil then Model := Placement.FdChildren[0]
    else if Model <> Placement.FdChildren[0] then Exit;
  end;
  if Model = nil then Exit;

  { One local mesh for every distinct imported asset. Only the ray changes
    space per placement. Unfamiliar primitives use CGE's exact collision. }
  Input := TModelReader.Create;
  try
    Model.Traverse(TShapeNode, @Input.Visit);
    if Input.Failed or (Length(Input.Indices) = 0) then Exit;
    N := Length(FModels);
    SetLength(FModels, N + 1);
    FModels[N].Tree := TDreamCameraTree.Create;
    with FModels[N].Tree do
    begin
      SetLength(FSources, 1);
      FSources[0].Vertices := Input.Vertices;
      FSources[0].Indices := Input.Indices;
      Compile(Length(Input.Indices) div 3, Cancel);
    end;
    SetLength(FModels[N].Inverse, Group.FdChildren.Count);
    for I := 0 to Group.FdChildren.Count - 1 do
    begin
      Placement := TTransformNode(Group.FdChildren[I]);
      Mat.Init;
      Mat.Multiply(Group.Center, Group.Rotation, Group.Scale,
        Group.ScaleOrientation, Group.Translation);
      Mat.Multiply(Placement.Center, Placement.Rotation, Placement.Scale,
        Placement.ScaleOrientation, Placement.Translation);
      FModels[N].Inverse[I] := Mat.InverseTransform;
    end;
    Result := True;
  finally Input.Free end;
end;

function TDreamCameraScene.LocalRayCollision(const RayOrigin, RayDirection: TVector3;
  const TrianglesToIgnoreFunc: TTriangleIgnoreFunc): TRayCollision;
var
  Best: Single;
  I, J: Integer;
  RayStartLocal, RayDirLocal: TVector3;
  Found: Boolean;
  NewNode: PRayCollisionNode;
begin
  { Keep the nearest existing hit on model instances and other children.
    The ray parameter, not a length, is required for unnormalised rays. }
  Result := inherited LocalRayCollision(RayOrigin, RayDirection, TrianglesToIgnoreFunc);
  if not CheckPickable then Exit;
  if Result = nil then Best := 1.0e30 else Best := Result.Distance;
  Found := (FSurface <> nil) and FSurface.Intersect(RayOrigin, RayDirection, Best);
  for I := 0 to High(FModels) do
    for J := 0 to High(FModels[I].Inverse) do
    begin
      RayStartLocal := FModels[I].Inverse[J].MultPoint(RayOrigin);
      RayDirLocal := FModels[I].Inverse[J].MultDirection(RayDirection);
      if FModels[I].Tree.Intersect(RayStartLocal, RayDirLocal, Best) then Found := True;
    end;
  if not Found then Exit;
  FreeAndNil(Result);
  Result := TRayCollision.Create;
  Result.Distance := Best;
  NewNode := PRayCollisionNode(Result.Add);
  NewNode^.Item := Self;
  NewNode^.Point := RayOrigin + RayDirection * Best;
  NewNode^.Triangle := nil;
  NewNode^.RayOrigin := RayOrigin;
  NewNode^.RayDirection := RayDirection;
end;

end.

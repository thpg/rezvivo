program DreamSurfaceTests;
{$mode objfpc}{$H+}
uses SysUtils, Classes, Math, CastleVectors, CastleTransform, CastleTriangles, X3DNodes, Generics.Collections,
  GameDreamCameraScene, Osm3dDreamWorld, Osm3dGeomMesh, Osm3dGroundComposite;

var Checks: Integer;

procedure Check(Ok: Boolean; const Msg: string);
begin
  Inc(Checks);
  if not Ok then raise Exception.Create(Msg);
end;

function Cast(Scene: TDreamCameraScene; const Origin, Direction: TVector3): Single;
var Hit: TRayCollision;
begin
  Hit := Scene.InternalRayCollision(Origin, Direction);
  if Hit = nil then Exit(-1);
  try
    Result := Hit.Distance;
    Check(Result >= 0, 'Negative ray parameter');
  finally Hit.Free end;
end;

procedure CheckCamera;
var
  Scene: TDreamCameraScene;
  Course: TDreamWorld;
  Mesh: TMesh;
  I: Integer;
  D: Single;
  P, Offset: TVector3;
begin
  Course := TDreamWorld.Create('data/dream-worlds/castle-island/world.json');
  Scene := TDreamCameraScene.Create(nil);
  try
    Scene.Collides := False;
    Scene.Pickable := True;
    Offset := Course.Tiles[0].Offset;
    { Two separated faces with the same enclosing box across a clear lane.
      Repeated centers exercise degenerate splits. The nearer face comes last. }
    Mesh := TMesh.Create;
    Course.Tiles[0].Model.AddMesh('camera-obstacles',
      Course.Tiles[0].Model.Meshes[0].Material, Mesh, False);
    for I := 0 to 47 do
    begin
      P := Vector3((I mod 2) * 4 - 2, 3000, 7 - (I div 24) * 4) - Offset;
      Mesh.AddVertex(P + Vector3(-1, -1, 0));
      Mesh.AddVertex(P + Vector3(1, -1, 0));
      Mesh.AddVertex(P + Vector3(0, 1, 0));
      Mesh.AddTriangle(3 * I, 3 * I + 1, 3 * I + 2);
    end;
    Scene.BuildCameraSurface(Course, nil);
    FreeAndNil(Course);
    D := Cast(Scene, Vector3(259.8314514, 2, 20.9857025), Vector3(0, 0.0333576, -0.9994435));
    Check((D < 0) or (D > 9), 'The terrain box obstructs the island start');
    D := Cast(Scene, Vector3(261.6702576, 2, 34.17791), Vector3(-0.1695995, 0.0418302, -0.9846249));
    Check((D < 0) or (D > 9), 'The terrain box obstructs the first turn');
    D := Cast(Scene, Vector3(261.6702576, 2, 34.17791), Vector3(0, -2, 0));
    Check(Abs(D - 0.5) < 0.002, 'Missed real road directly below the target');
    Check(Cast(Scene, Vector3(0, 3000, 0), Vector3(0, 0, 1)) < 0, 'False hit between walls');
    D := Cast(Scene, Vector3(2, 3000, 0), Vector3(0, 0, 2));
    Check(Abs(D - 1.5) < 0.0001, 'Wrong nearest hit or normalized ray parameter');
    D := Cast(Scene, Vector3(-2, 3000, 5), Vector3(0, 0, -1));
    Check(Abs(D - 2) < 0.0001, 'Ray starting between walls missed a back face');
    Scene.Pickable := False;
    Check(Cast(Scene, Vector3(2, 3000, 0), Vector3(0, 0, 1)) < 0, 'Picking disabled');
  finally
    Scene.Free;
    Course.Free;
  end;
end;

procedure CheckModels;
var
  Scene: TDreamCameraScene;
  Root, Model, First, Second: TTransformNode;
  Shape: TShapeNode;
  Geo: TIndexedTriangleSetNode;
  Points: TCoordinateNode;
  D: Single;
begin
  Scene := TDreamCameraScene.Create(nil);
  try
    Scene.Collides := False;
    Scene.Pickable := True;
    Root := TTransformNode.Create;
    try
      Root.Translation := Vector3(10, -5, 6);
      First := TTransformNode.Create;
      Second := TTransformNode.Create;
      Root.AddChildren(First);
      Root.AddChildren(Second);
      First.Translation := Vector3(0, 0, 2);
      First.Scale := Vector3(50, 25, 30);
      Second.Translation := Vector3(6, 0, 3);
      Second.Scale := Vector3(80, 60, 25);
      Second.Rotation := Vector4(0, 1, 0, Pi * 0.5);
      Model := TTransformNode.Create;
      Model.Translation := Vector3(0, 0, 0.1);
      First.AddChildren(Model);
      Second.AddChildren(Model);
      Shape := TShapeNode.Create;
      Model.AddChildren(Shape);
      Geo := TIndexedTriangleSetNode.Create;
      Shape.Geometry := Geo;
      Points := TCoordinateNode.Create;
      Geo.Coord := Points;
      Points.SetPoint([Vector3(-0.002, -0.002, 0), Vector3(0.002, -0.002, 0), Vector3(0, 0.002, 0)]);
      Geo.SetIndex([0, 1, 2]);
      Check(Scene.IndexModelGroup(Root, nil), 'Static indexed model skipped');
      Shape.Geometry := TBoxNode.Create;
      Check(not Scene.IndexModelGroup(Root, nil), 'Unsupported primitive bypasses CGE');
    finally Root.Free end;
    D := Cast(Scene, Vector3(10, -5, 3), Vector3(0, 0, 2));
    Check(Abs(D - 4.0) < 0.0001, 'Small scaled face or model offset');
    D := Cast(Scene, Vector3(15, -5, 9), Vector3(1, 0, 0));
    Check(Abs(D - 3.5) < 0.0001, 'Rotated instance or shared mesh');
    Check(Cast(Scene, Vector3(13, -5, 0), Vector3(0, 0, 1)) < 0, 'Gap between instances');
    Check(Cast(Scene, Vector3(10.09, -5, 3), Vector3(0, 0, 2)) < 0, 'Box of a small face');
  finally Scene.Free end;
end;

procedure CheckStone(Course: TDreamWorld);
type TNormalMap = specialize TDictionary<TVector3, TVector3>;
var
  I, J, K, Caps, Joints, Shared: Integer;
  V: TMeshVertexArray;
  Idx: TMeshIndexArray;
  P, N, Tint: TVector3;
  Normals: TNormalMap;
  Triangle: TTriangle3;
  Mesh: TMesh;
begin
  Caps := 0;
  Joints := 0;
  Shared := 0;
  Tint := TVector3.Zero;
  Normals := TNormalMap.Create;
  try
    for I := 0 to High(Course.Tiles) do
      for J := 0 to Course.Tiles[I].Model.MeshCount - 1 do
      begin
        Mesh := Course.Tiles[I].Model.Meshes[J].Mesh;
        case Course.Tiles[I].SurfaceMaterials[J].Stone of
          dsStrata:
            if Course.Material(Course.Tiles[I].Model.Meshes[J].Name).Walkable then
            begin
              P := Course.Tiles[I].SurfaceMaterials[J].Color;
              if Tint.LengthSqr = 0 then Tint := P;
              Check((P - Tint).LengthSqr < 0.00001, 'Face tint splits continuous rock');
              V := Mesh.Vertices;
              for K := 0 to High(V) do
              begin
                P := V[K].Position + Course.Tiles[I].Offset;
                if Normals.TryGetValue(P, N) then
                begin
                  Inc(Shared);
                  Check((V[K].Normal-N).LengthSqr < 0.00001, 'Terrain lighting seam');
                end else Normals.Add(P, V[K].Normal);
              end;
            end;
          dsParapet:
            begin
              V := Mesh.Vertices;
              Idx := Mesh.Indices;
              for K := 0 to Mesh.TriangleCount - 1 do
              begin
                Triangle := Triangle3(V[Idx[K*3]].Position, V[Idx[K*3+1]].Position, V[Idx[K*3+2]].Position);
                N := V[Idx[K*3]].Normal;
                Check(TVector3.DotProduct(N, Triangle.Normal) > 0.7, 'Parapet faces inward');
                if Abs(N.Y) > 0.8 then
                begin
                  Check((N.Y > 0.8) and (V[Idx[K*3]].UV.Y = 1), 'Parapet cap faces down');
                  Inc(Caps);
                end;
              end;
              for K := 0 to Mesh.VertexCount div 12 - 1 do
              begin
                P := V[K*12].Position - V[K*12+5].Position;
                Check(TVector3.DotProduct(P, V[K*12].Normal)>0, 'Parapet inside-out');
                Check(TVector3.DotProduct(P, V[K*12+5].Normal)<0, 'Opposite face inside-out');
                Inc(Joints);
              end;
            end;
        end;
      end;
    Check((Caps = Joints*2) and (Joints > 0), 'Missing barrier panels');
    if Course.Id = 'red-canyon' then Check(Shared > 0, 'No shared sandstone');
    Writeln(Course.Id, ' shared vertices ', Shared, ', panels ', Joints);
  finally Normals.Free end;
end;

procedure CheckVerge(Course: TDreamWorld);
var I, J, Count: Integer;
    Original, Display: TDreamMaterial;
begin
  Count := 0;
  for I := 0 to High(Course.Tiles) do
    for J := 0 to Course.Tiles[I].Model.MeshCount - 1 do
    begin
      Original := Course.Material(Course.Tiles[I].Model.Meshes[J].Name);
      Display := Course.Tiles[I].SurfaceMaterials[J];
      Check((Original.Walkable = Display.Walkable) and (Original.Water = Display.Water) and
        (Original.CastShadow = Display.CastShadow), 'Changed physical or casting properties');
      if Original.GroundMaterial = Display.GroundMaterial then Continue;
      Check((Original.GroundMaterial = GROUND_MAT_GRAVEL) and (Display.GroundMaterial = -1)
        and (Display.Stone = dsStrata), 'Unrelated surface replaced');
      Inc(Count, Course.Tiles[I].Model.Meshes[J].Mesh.TriangleCount);
    end;
  if Course.Id = 'red-canyon' then Check(Count = 984, 'Missing grid transitions')
  else Check(Count = 0, 'Unrelated verge changed');
  Writeln(Course.Id, ' visual verge triangles ', Count);
end;

procedure CheckPlantSupport(Course: TDreamWorld);
var
  I, J: Integer;
  P: TVector3;
  Ground: Single;
begin
  for I := 0 to High(Course.Tiles) do
    for J := 0 to Course.Tiles[I].Model.TreeCount - 1 do
    begin
      with Course.Tiles[I].Model.Trees[J] do P := Vector3(X, Y, Z) + Course.Tiles[I].Offset;
      Check(Course.GroundNearYAt(P.X, P.Z, P.Y, Ground), 'Missing plant support');
      if Course.Id = 'red-canyon' then
        Check(P.Y - Ground < 0.002, Format('Floating plant %d on a road cut', [J]))
      else if Course.Id = 'neon-district' then
        Check(Abs(P.Y - Ground - 0.55) < 0.002, 'Raised planter moved');
    end;
end;

procedure CheckVergeOnly(const Name: string);
var Course: TDreamWorld;
begin
  Course := TDreamWorld.Create('data/dream-worlds/' + Name + '/world.json');
  try CheckVerge(Course) finally Course.Free end;
end;

procedure CheckRoute(const Name: string; VerifyFullWidth: Boolean);
var
  Course: TDreamWorld;
  I, J: Integer;
  D, P, Point: TVector3;
  Y, Delta, Worst: Single;
begin
  Course := TDreamWorld.Create('data/dream-worlds/' + Name + '/world.json');
  try
    CheckVerge(Course);
    if Name<>'neon-district' then CheckStone(Course);
    if Name <> 'forest-mountain' then CheckPlantSupport(Course);
    Worst := 0;
    for I := 0 to High(Course.Points) - 1 do
    begin
      P := Course.Points[I];
      D := Course.Points[I + 1] - P;
      for J := -4 to 4 do
      begin
        if not VerifyFullWidth and (J <> 0) then Continue;
        { Stay just inside the road edge, including the bridge ramps. }
        Point := P + D * 0.5 + Vector3(-D.Z, 0, D.X).Normalize * (Course.Width * 0.12 * J);
        if not VerifyFullWidth then Point := P;
        Check(Course.GroundNearYAt(Point.X, Point.Z, Point.Y, Y), Name + ' missing surface');
        Delta := Abs(Y - Point.Y);
        Worst := Max(Worst, Delta);
        if VerifyFullWidth then Check(Delta < 0.08, Format('%s mismatch %d/%d (%f)', [Name,I,J,Delta]))
        else Check(Delta <= 0.20, Name + ' wrong deck');
      end;
    end;
    WriteLn(Name, ' max deviation (m) ', Worst:0:5);
  finally Course.Free end;
end;

begin
  SetExceptionMask(GetExceptionMask + [exInvalidOp, exDenormalized, exZeroDivide,
    exOverflow, exUnderflow, exPrecision]);
  CheckCamera;
  CheckModels;
  CheckVergeOnly('castle-island');
  CheckVergeOnly('demo-world');
  CheckVergeOnly('krylatskoye-island');
  CheckVergeOnly('lighthouse-island');
  CheckRoute('red-canyon', True);
  CheckRoute('neon-district', False);
  CheckRoute('forest-mountain', False);
  WriteLn('PASS DreamSurfaceTests ', Checks);
end.

unit Osm3dParkedLod;
{$mode objfpc}{$H+}
{ Distant parked cars. The small immutable catalogue is derived from the
  shipped rigged models by cache-tools/prepare_parked_lod.py. It contains
  no geographic information, transforms or per-tile colour variants. }
interface

uses Classes, X3DNodes, Osm3dVehicleData;

const
  ParkedDetailDistance = 104.0;
  ParkedMeshUrl = 'castle-data:/Osm3d/resources/vehicles/passenger_pack/parked.lod.bin';

type
  TParkedVertex = packed record
    X, Y, Z: SmallInt;                 { millimetres, local to the rig }
    NX, NY, NZ: ShortInt;
    R, G, B, Roughness, Metallic, Paint, Reserved: Byte;
  end;
  TParkedMesh = record
    Vertices: array of TParkedVertex;
    Indices: array of Word;
  end;
  TParkedMeshes = array[0..VEHICLE_PASSENGER_COUNT-1] of TParkedMesh;

function ReadParkedMeshes(Stream: TStream; out Meshes: TParkedMeshes): Boolean;
procedure LoadParkedMeshes(out Meshes: TParkedMeshes);
function BuildParkedShell(const Mesh: TParkedMesh): TShapeNode;

implementation

uses SysUtils, Math, CastleVectors, CastleDownload, CastleLog, Osm3dVehicleMaterial;

var Linear: array[Byte] of Single;

procedure PrepareColorTable;
var
  I: Integer;
  Value: Double;
begin
  { Textures are sRGB; physical vertex colors are linear. }
  for I := Low(Linear) to High(Linear) do
  begin
    Value := I / 255;
    if Value <= 0.04045 then Linear[I] := Value / 12.92
    else Linear[I] := Power((Value+0.055)/1.055,2.4);
  end;
end;

function ReadParkedMeshes(Stream: TStream; out Meshes: TParkedMeshes): Boolean;
type
  THeader = packed record
    Magic: array[0..3] of AnsiChar;
    Version, Count: Word;
  end;
  TModelHeader = packed record
    Id, Vertices, Triangles: Word;
  end;
var
  Header: THeader;
  Model: TModelHeader;
  Candidate: TParkedMeshes;
  I, K, N2: Integer;
  V: TParkedVertex;
  Extra: Byte;
begin
  Result := False;
  Meshes := Default(TParkedMeshes);
  if Stream = nil then Exit;
  try
    Stream.ReadBuffer(Header,SizeOf(Header));
    if (Header.Magic <> 'RVPL') or (Header.Version <> 1) or
       (Header.Count <> Length(Candidate)) then Exit;
    for I := Low(Candidate) to High(Candidate) do
    begin
      Stream.ReadBuffer(Model,SizeOf(Model));
      if (Model.Id <> I) or not InRange(Model.Vertices,3,1024) or
         not InRange(Model.Triangles,1,1024) then Exit;
      SetLength(Candidate[I].Vertices,Model.Vertices);
      SetLength(Candidate[I].Indices,3*Model.Triangles);
      Stream.ReadBuffer(Candidate[I].Vertices[0],Model.Vertices*SizeOf(V));
      Stream.ReadBuffer(Candidate[I].Indices[0],3*Model.Triangles*SizeOf(Word));
      for K := 0 to High(Candidate[I].Vertices) do
      begin
        V := Candidate[I].Vertices[K];
        N2 := Sqr(Integer(V.NX))+Sqr(Integer(V.NY))+Sqr(Integer(V.NZ));
        if not InRange(N2,15625,16641) or not InRange(V.X,-3000,3000) or
           not InRange(V.Y,-100,4000) or not InRange(V.Z,-6000,6000) or
           (V.Paint > 1) or (V.Reserved <> 0) then Exit;
      end;
      for K := 0 to High(Candidate[I].Indices) do
        if Candidate[I].Indices[K] >= Model.Vertices then Exit;
    end;
    if Stream.Read(Extra,1) <> 0 then Exit;
  except
    on E: EStreamError do Exit;
  end;
  Meshes := Candidate;
  Result := True;
end;

procedure LoadParkedMeshes(out Meshes: TParkedMeshes);
var
  S: TStream;
begin
  Meshes := Default(TParkedMeshes);
  try
    S := Download(ParkedMeshUrl);
    try
      if not ReadParkedMeshes(S,Meshes) then
        WritelnWarning('Parking','Invalid distant meshes. Using the full models.');
    finally
      S.Free;
    end;
  except
    on E: Exception do WritelnWarning('Parking','Using the full models. '+E.Message);
  end;
end;

function BuildParkedShell(const Mesh: TParkedMesh): TShapeNode;
var
  Points, Normals, Colors: array of TVector3;
  Surface: array of Single;
  Indices: array of Integer;
  V: TParkedVertex;
  I, Count: Integer;
  Geo: TIndexedTriangleSetNode;
  Coord: TCoordinateNode;
  Normal: TNormalNode;
  Color: TColorNode;
  Attr: TFloatVertexAttributeNode;
  App: TAppearanceNode;
  Mat: TPhysicalMaterialNode;
begin
  Result := nil;
  Count := Length(Mesh.Vertices);
  if Count = 0 then Exit;
  SetLength(Points,Count);
  SetLength(Normals,Count);
  SetLength(Colors,Count);
  SetLength(Surface,3*Count);
  for I := 0 to Count-1 do
  begin
    V := Mesh.Vertices[I];
    Points[I] := Vector3(V.X*0.001,V.Y*0.001,V.Z*0.001);
    Normals[I] := Vector3(V.NX/127,V.NY/127,V.NZ/127);
    Colors[I] := Vector3(Linear[V.R],Linear[V.G],Linear[V.B]);
    Surface[I*3] := V.Roughness/255;
    Surface[I*3+1] := V.Metallic/255;
    Surface[I*3+2] := V.Paint;
  end;
  SetLength(Indices,Length(Mesh.Indices));
  for I := 0 to High(Indices) do Indices[I] := Mesh.Indices[I];
  Result := TShapeNode.Create;
  try
    Result.X3DName := 'ParkedShell';
    Geo := TIndexedTriangleSetNode.Create;
    Result.Geometry := Geo;
    Geo.NormalPerVertex := True;
    Geo.ColorPerVertex := True;
    Geo.Solid := True;
    Coord := TCoordinateNode.Create;
    Geo.Coord := Coord;
    Coord.SetPoint(Points);
    Normal := TNormalNode.Create;
    Geo.Normal := Normal;
    Normal.SetVector(Normals);
    Color := TColorNode.Create;
    Geo.Color := Color;
    Color.SetColor(Colors);
    Attr := TFloatVertexAttributeNode.Create;
    Geo.FdAttrib.Add(Attr);
    Attr.NameField := 'parkedSurface';
    Attr.NumComponents := 3;
    Attr.SetValue(Surface);
    Geo.SetIndex(Indices);
    App := TAppearanceNode.Create;
    Result.Appearance := App;
    App.MetadataBoolean['rezvivo.parkedShell'] := True;
    Mat := TPhysicalMaterialNode.Create;
    App.Material := Mat;
    Mat.BaseColor := Vector3(1,1,1);
    Mat.Metallic := 0.4;
    Mat.Roughness := 0.55;
    PrepareVehicleMaterials(Result,False,False);
  except
    Result.Free;
    raise;
  end;
end;

initialization
  PrepareColorTable;
end.

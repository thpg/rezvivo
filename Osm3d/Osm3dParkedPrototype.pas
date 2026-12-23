unit Osm3dParkedPrototype;
{$mode objfpc}{$H+}
interface
uses X3DNodes;

{ Immutable parked vehicles do not need the wheel joint hierarchy. Returns
  nil for an unfamiliar asset so that it keeps its original X3D path. }
function StaticPassengerRig(Root: TGroupNode): TGroupNode;

implementation
uses Math, CastleVectors, X3DFields;

type
  TPart = record
    Source: TShapeNode;
    UVSet: String;
    Positions, Normals: array of TVector3;
    UV: array of TVector2;
    Indices: array of LongInt;
  end;
  TCollector = class
    Parts: array of TPart;
    Unsupported: Boolean;
    function Visit(Node: TX3DNode; Stack: TX3DGraphTraverseStateStack;
      ParentInfo: PTraversingInfo; var IntoChildren: Boolean): Pointer;
  end;

function TCollector.Visit(Node: TX3DNode; Stack: TX3DGraphTraverseStateStack;
  ParentInfo: PTraversingInfo; var IntoChildren: Boolean): Pointer;
var
  Shape:TShapeNode;
  Mesh:TIndexedTriangleSetNode;
  Tex:TMultiTextureCoordinateNode;
  P,N:TMFVec3f; T:TMFVec2f;
  M:TMatrix4;
  X,Y,Z:TVector3;
  Size2,Limit:Single;
  I,K,Offset,Start:Integer;
begin
  Result:=nil;
  if Unsupported then Exit;
  Unsupported:=True;
  Shape:=TShapeNode(Node);
  if not (Shape.Geometry is TIndexedTriangleSetNode) or
    not (Shape.Appearance is TAppearanceNode) then Exit;
  Mesh:=TIndexedTriangleSetNode(Shape.Geometry);
  if not (Mesh.Coord is TCoordinateNode) or not (Mesh.Normal is TNormalNode) or
    not Mesh.NormalPerVertex or not Mesh.Ccw or (Mesh.Color<>nil) or
    (Mesh.Tangent<>nil) or (Mesh.FdAttrib.Count<>0) or
    not (Mesh.TexCoord is TMultiTextureCoordinateNode) then Exit;
  Tex:=TMultiTextureCoordinateNode(Mesh.TexCoord);
  if (Tex.FdTexCoord.Count<>1) or not (Tex.FdTexCoord[0] is TTextureCoordinateNode) then Exit;
  P:=TCoordinateNode(Mesh.Coord).FdPoint;
  N:=TNormalNode(Mesh.Normal).FdVector;
  T:=TTextureCoordinateNode(Tex.FdTexCoord[0]).FdPoint;
  if (P.Count=0) or (P.Count<>N.Count) or (P.Count<>T.Count) or
     (Mesh.FdIndex.Count mod 3<>0) then Exit;

  { Only rotations, translations and positive uniform scales. In particular
    never reconstruct normals from triangle faces or weld a texture seam. }
  M:=Stack.Top.Transformation.Transform;
  X:=M.MultDirection(Vector3(1,0,0)); Y:=M.MultDirection(Vector3(0,1,0));
  Z:=M.MultDirection(Vector3(0,0,1));
  Size2:=X.LengthSqr; Limit:=Size2*0.00002;
  if (Size2<=0) or (Abs(Y.LengthSqr-Size2)>Limit) or (Abs(Z.LengthSqr-Size2)>Limit) or
    (Abs(TVector3.DotProduct(X,Y))>Limit) or (Abs(TVector3.DotProduct(Y,Z))>Limit) or
    (Abs(TVector3.DotProduct(X,Z))>Limit) or (M.Determinant<=0) then Exit;

  K:=0;
  while (K<Length(Parts)) and ((Parts[K].Source.Appearance<>Shape.Appearance) or
     (Parts[K].UVSet<>TTextureCoordinateNode(Tex.FdTexCoord[0]).Mapping) or
    (TIndexedTriangleSetNode(Parts[K].Source.Geometry).Solid<>Mesh.Solid)) do Inc(K);
  if K=Length(Parts) then begin
    SetLength(Parts,K+1);
    Parts[K].Source:=Shape;
    Parts[K].UVSet:=TTextureCoordinateNode(Tex.FdTexCoord[0]).Mapping;
  end;
  with Parts[K] do begin
    Offset:=Length(Positions); Start:=Length(Indices);
    SetLength(Positions,Offset+P.Count); SetLength(Normals,Length(Positions));
    SetLength(UV,Length(Positions)); SetLength(Indices,Start+Mesh.FdIndex.Count);
    for I:=0 to P.Count-1 do begin
      Positions[Offset+I]:=M.MultPoint(P.Items[I]);
      Normals[Offset+I]:=M.MultDirection(N.Items[I]).Normalize;
      UV[Offset+I]:=T.Items[I];
    end;
    for I:=0 to Mesh.FdIndex.Count-1 do
      Indices[Start+I]:=Offset+Mesh.FdIndex.Items[I];
  end;
  Unsupported:=False;
end;

function StaticPassengerRig(Root:TGroupNode):TGroupNode;
var
  Collector:TCollector;
  Rig,Body:TGroupNode;
  Shape:TShapeNode;
  Mesh:TIndexedTriangleSetNode;
  Coord:TCoordinateNode; Norm:TNormalNode;
  Tex:TMultiTextureCoordinateNode; Channel:TTextureCoordinateNode;
  K:Integer;
begin
  Result:=nil;
  Collector:=TCollector.Create;
  try
    Root.Traverse(TShapeNode,@Collector.Visit);
    if Collector.Unsupported or (Length(Collector.Parts)=0) then Exit;
    Result:=TGroupNode.Create;
    try
      Rig:=TGroupNode.Create('RV_VehicleRig');Result.AddChildren(Rig);
      Body:=TGroupNode.Create('RV_BodyGeometry');Rig.AddChildren(Body);
      for K:=0 to High(Collector.Parts) do with Collector.Parts[K] do begin
        Shape:=TShapeNode.Create(Source.X3DName);
        Body.AddChildren(Shape);
        Shape.Appearance:=Source.Appearance;
        Mesh:=TIndexedTriangleSetNode.Create;Shape.Geometry:=Mesh;
        Mesh.Solid:=TIndexedTriangleSetNode(Source.Geometry).Solid;
        Mesh.NormalPerVertex:=True;
        Coord:=TCoordinateNode.Create;Mesh.Coord:=Coord;Coord.SetPoint(Positions);
        Norm:=TNormalNode.Create;Mesh.Normal:=Norm;Norm.SetVector(Normals);
        Tex:=TMultiTextureCoordinateNode.Create;Mesh.TexCoord:=Tex;
        Channel:=TTextureCoordinateNode.Create;Tex.FdTexCoord.Add(Channel);
        Channel.Mapping:=UVSet;
        Channel.SetPoint(UV);
        Mesh.SetIndex(Indices);
      end;
    except Result.Free; raise end;
  finally Collector.Free end;
end;
end.

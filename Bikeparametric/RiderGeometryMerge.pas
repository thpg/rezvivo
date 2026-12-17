unit RiderGeometryMerge;
{$mode objfpc}{$H+}
{ Exact concatenation, not simplification: one shared appearance and skin,
  unchanged index order, UV resolution and every deformation attribute. }
interface
uses X3DNodes;
function RiderMergeCompatible(const A,B:TShapeNode):Boolean;
procedure RiderMergeGeometry(const A,B:TShapeNode;const Destination:TShapeNode);
function RiderUpdateMergedGeometry(const A,B,Destination:TShapeNode):Boolean;
implementation
uses SysUtils,CastleVectors,CastleBoxes,X3DFields;

function SameUv(const A,B:TAbstractTextureCoordinateNode):Boolean;
var I:Integer;
begin
  if(A=nil)or(B=nil)then Exit(A=B);
  if A.ClassType<>B.ClassType then Exit(False);
  if A is TTextureCoordinateNode then Exit(TTextureCoordinateNode(A).Mapping=TTextureCoordinateNode(B).Mapping);
  if not(A is TMultiTextureCoordinateNode)then Exit(False);
  if TMultiTextureCoordinateNode(A).FdTexCoord.Count<>TMultiTextureCoordinateNode(B).FdTexCoord.Count then Exit(False);
  for I:=0 to TMultiTextureCoordinateNode(A).FdTexCoord.Count-1 do
    if not SameUv(TAbstractTextureCoordinateNode(TMultiTextureCoordinateNode(A).FdTexCoord[I]),
      TAbstractTextureCoordinateNode(TMultiTextureCoordinateNode(B).FdTexCoord[I]))then Exit(False);
  Result:=True;
end;
function RiderMergeCompatible(const A,B:TShapeNode):Boolean;
var X,Y:TIndexedTriangleSetNode;I:Integer;P,Q:TFloatVertexAttributeNode;
begin
  Result:=False;
  if(A=nil)or(B=nil)or(A.Appearance=nil)or(A.Appearance<>B.Appearance)or
    not(A.Geometry is TIndexedTriangleSetNode)or not(B.Geometry is TIndexedTriangleSetNode)then Exit;
  X:=TIndexedTriangleSetNode(A.Geometry);Y:=TIndexedTriangleSetNode(B.Geometry);
  if not(X.Coord is TCoordinateNode)or not(Y.Coord is TCoordinateNode)or
    not(X.Normal is TNormalNode)or not(Y.Normal is TNormalNode)or
    (A.Shading<>B.Shading)or(A.Collision<>B.Collision)or
    (X.CCW<>Y.CCW)or(X.Solid<>Y.Solid)or not X.NormalPerVertex or not Y.NormalPerVertex or
    not X.ColorPerVertex or not Y.ColorPerVertex or((X.Tangent=nil)<>(Y.Tangent=nil))or
    (X.Color<>nil)or(Y.Color<>nil)or not SameUv(X.TexCoord,Y.TexCoord)or
    (X.FdAttrib.Count<>Y.FdAttrib.Count)then Exit;
  for I:=0 to X.FdAttrib.Count-1 do begin
    if not(X.FdAttrib[I]is TFloatVertexAttributeNode)or not(Y.FdAttrib[I]is TFloatVertexAttributeNode)then Exit;
    P:=TFloatVertexAttributeNode(X.FdAttrib[I]);Q:=TFloatVertexAttributeNode(Y.FdAttrib[I]);
    if(P.NameField<>Q.NameField)or(P.NumComponents<>Q.NumComponents)then Exit;
  end;
  Result:=(X.FdSkinWeights0.Count=TCoordinateNode(X.Coord).FdPoint.Count)and
    (Y.FdSkinWeights0.Count=TCoordinateNode(Y.Coord).FdPoint.Count)and
    (X.FdSkinJoints0.Count=X.FdSkinWeights0.Count*4)and(Y.FdSkinJoints0.Count=Y.FdSkinWeights0.Count*4);
end;

function MergeUv(const A,B:TAbstractTextureCoordinateNode):TAbstractTextureCoordinateNode;
var I:Integer;T:TTextureCoordinateNode;M:TMultiTextureCoordinateNode;
begin
  Result:=nil;if A=nil then Exit;
  if A is TTextureCoordinateNode then begin
    T:=TTextureCoordinateNode.Create;T.Mapping:=TTextureCoordinateNode(A).Mapping;
    T.FdPoint.Items.Assign(TTextureCoordinateNode(A).FdPoint.Items);
    T.FdPoint.Items.AddRange(TTextureCoordinateNode(B).FdPoint.Items);Result:=T;
  end else begin
    M:=TMultiTextureCoordinateNode.Create;
    for I:=0 to TMultiTextureCoordinateNode(A).FdTexCoord.Count-1 do M.FdTexCoord.Add(
      MergeUv(TAbstractTextureCoordinateNode(TMultiTextureCoordinateNode(A).FdTexCoord[I]),
      TAbstractTextureCoordinateNode(TMultiTextureCoordinateNode(B).FdTexCoord[I])));
    Result:=M;
  end;
end;

procedure BuildMergedGeometry(const A,B:TShapeNode;const Destination:TShapeNode;Reuse:Boolean);
var S:array[0..1]of TIndexedTriangleSetNode;D:TIndexedTriangleSetNode;
  I,J,K,N,Offset:Integer;C:TCoordinateNode;Normal:TNormalNode;
  Attr,Source:TFloatVertexAttributeNode;
  Bounds,PartBounds:TBox3D;Position:TVector3;
begin
  if not RiderMergeCompatible(A,B)then raise EArgumentException.Create('Incompatible rider parts');
  S[0]:=TIndexedTriangleSetNode(A.Geometry);S[1]:=TIndexedTriangleSetNode(B.Geometry);
  if Reuse then begin
    D:=TIndexedTriangleSetNode(Destination.Geometry);C:=TCoordinateNode(D.Coord);Normal:=TNormalNode(D.Normal);
    C.FdPoint.Items.Clear;Normal.FdVector.Items.Clear;
    if D.Tangent<>nil then D.Tangent.FdVector.Items.Clear;
    D.FdSkinWeights0.Items.Clear;D.FdSkinJoints0.Items.Clear;D.FdIndex.Items.Clear;
    for J:=0 to D.FdAttrib.Count-1 do TFloatVertexAttributeNode(D.FdAttrib[J]).FdValue.Items.Clear;
  end else begin
  D:=TIndexedTriangleSetNode.Create;C:=TCoordinateNode.Create;Normal:=TNormalNode.Create;
  D.Coord:=C;D.Normal:=Normal;D.CCW:=S[0].CCW;D.Solid:=S[0].Solid;
  if S[0].Tangent<>nil then D.Tangent:=TTangentNode.Create;
  D.TexCoord:=MergeUv(S[0].TexCoord,S[1].TexCoord);
  for J:=0 to S[0].FdAttrib.Count-1 do begin
    Source:=TFloatVertexAttributeNode(S[0].FdAttrib[J]);Attr:=TFloatVertexAttributeNode.Create;
    Attr.NameField:=Source.NameField;Attr.NumComponents:=Source.NumComponents;D.FdAttrib.Add(Attr);
  end;
  end;
  Offset:=0;Bounds:=TBox3D.Empty;
  for I:=0 to 1 do begin
    if I=0 then PartBounds:=A.BBox else PartBounds:=B.BBox;
    Bounds.Include(PartBounds);
    N:=TCoordinateNode(S[I].Coord).FdPoint.Count;
    for J:=0 to N-1 do begin
      if S[I].InternalOriginalCoords<>nil then Position:=S[I].InternalOriginalCoords[J]
      else Position:=TCoordinateNode(S[I].Coord).FdPoint.Items[J];
      C.FdPoint.Items.Add(Position);
      { Preserve authored skinned bounds. A source without explicit bounds
        uses its actual geometry, as it did before concatenation. }
      if PartBounds.IsEmpty then Bounds.Include(Position);
      if S[I].InternalOriginalNormals<>nil then Normal.FdVector.Items.Add(S[I].InternalOriginalNormals[J])
      else Normal.FdVector.Items.Add(TNormalNode(S[I].Normal).FdVector.Items[J]);
      if D.Tangent<>nil then begin
        if S[I].InternalOriginalTangents<>nil then D.Tangent.FdVector.Items.Add(S[I].InternalOriginalTangents[J])
        else D.Tangent.FdVector.Items.Add(S[I].Tangent.FdVector.Items[J]);
      end;
      D.FdSkinWeights0.Items.Add(S[I].FdSkinWeights0.Items[J]);
      for K:=0 to 3 do D.FdSkinJoints0.Items.Add(S[I].FdSkinJoints0.Items[J*4+K]);
    end;
    for J:=0 to S[I].FdIndex.Count-1 do D.FdIndex.Items.Add(S[I].FdIndex.Items[J]+Offset);
    for J:=0 to S[I].FdAttrib.Count-1 do begin
      Source:=TFloatVertexAttributeNode(S[I].FdAttrib[J]);Attr:=TFloatVertexAttributeNode(D.FdAttrib[J]);
      Attr.FdValue.Items.AddRange(Source.FdValue.Items);
    end;
    Inc(Offset,N);
  end;
  { TSFNode.Send does not fast-compare node values in CGE. Even assigning
    the same Appearance emits chEverything and destroys the TShape bindings
    retained by shared actors. A numeric refit must leave the graph intact. }
  if Destination.Appearance<>A.Appearance then Destination.Appearance:=A.Appearance;
  if Destination.Shading<>A.Shading then Destination.Shading:=A.Shading;
  if Destination.Collision<>A.Collision then Destination.Collision:=A.Collision;
  Destination.BBox:=Bounds;
  if Reuse then begin
    if D.InternalOriginalCoords<>nil then D.InternalOriginalCoords.Assign(C.FdPoint.Items);
    if D.InternalOriginalNormals<>nil then D.InternalOriginalNormals.Assign(Normal.FdVector.Items);
    if(D.Tangent<>nil)and(D.InternalOriginalTangents<>nil)then D.InternalOriginalTangents.Assign(D.Tangent.FdVector.Items);
    C.FdPoint.Changed;Normal.FdVector.Changed;
    if D.Tangent<>nil then D.Tangent.FdVector.Changed;
    for J:=0 to D.FdAttrib.Count-1 do TFloatVertexAttributeNode(D.FdAttrib[J]).FdValue.Changed;
    { The merged attributes also need a new GPU buffer after refitting. }
    if D.FdAttrib.Count>0 then D.FdAttrib.Changed;
    { Indices, UV and weights are unchanged by profile fitting. }
  end else Destination.Geometry:=D;
end;
procedure RiderMergeGeometry(const A,B:TShapeNode;const Destination:TShapeNode);
begin BuildMergedGeometry(A,B,Destination,False) end;
function RiderUpdateMergedGeometry(const A,B,Destination:TShapeNode):Boolean;
var D,X,Y:TIndexedTriangleSetNode;I,N:Integer;P,Q:TFloatVertexAttributeNode;
begin
  Result:=False;
  if not RiderMergeCompatible(A,B)or not(Destination.Geometry is TIndexedTriangleSetNode)then Exit;
  D:=TIndexedTriangleSetNode(Destination.Geometry);X:=TIndexedTriangleSetNode(A.Geometry);Y:=TIndexedTriangleSetNode(B.Geometry);
  N:=TCoordinateNode(X.Coord).FdPoint.Count+TCoordinateNode(Y.Coord).FdPoint.Count;
  if not(D.Coord is TCoordinateNode)or not(D.Normal is TNormalNode)or
    (TCoordinateNode(D.Coord).FdPoint.Count<>N)or(TNormalNode(D.Normal).FdVector.Count<>N)or
    (D.FdIndex.Count<>X.FdIndex.Count+Y.FdIndex.Count)or((D.Tangent=nil)<>(X.Tangent=nil))or
    (D.FdAttrib.Count<>X.FdAttrib.Count)or not SameUv(D.TexCoord,X.TexCoord)then Exit;
  for I:=0 to D.FdAttrib.Count-1 do begin
    if not(D.FdAttrib[I]is TFloatVertexAttributeNode)then Exit;
    P:=TFloatVertexAttributeNode(D.FdAttrib[I]);Q:=TFloatVertexAttributeNode(X.FdAttrib[I]);
    if(P.NameField<>Q.NameField)or(P.NumComponents<>Q.NumComponents)or(P.FdValue.Count<>N*P.NumComponents)then Exit;
  end;
  BuildMergedGeometry(A,B,Destination,True);Result:=True;
end;
end.

program CharacterProfileGeometryTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, X3DNodes, CharacterProfileGeometry, CastleRenderInstanceGeometry;

procedure Check(Condition:Boolean;const MessageText:string);
begin
  if not Condition then raise Exception.Create(MessageText)
end;

procedure TestStreamSharing;
var
  Root:TX3DRootNode;
  Shape:TShapeNode;
  G:TIndexedTriangleSetNode;
  C:TCoordinateNode;
  N:TNormalNode;
  Attr:TFloatVertexAttributeNode;
  First,Same,Fit,Tint:ICharacterProfileGeometry;
  V,W,Y:TCastleRenderVertexData;
begin
  Root:=TX3DRootNode.Create;
  try
    Shape:=TShapeNode.Create;Root.AddChildren(Shape);
    G:=TIndexedTriangleSetNode.Create;Shape.Geometry:=G;
    C:=TCoordinateNode.Create;G.Coord:=C;
    C.SetPoint([Vector3(-1,-1,0),Vector3(1,-1,0),Vector3(0,1,0)]);
    G.SetIndex([0,1,2]);G.NormalPerVertex:=True;
    N:=TNormalNode.Create;G.Normal:=N;
    N.SetVector([Vector3(0,0,1),Vector3(0,0,1),Vector3(0,0,1)]);
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='mask';Attr.NumComponents:=1;
    Attr.FdValue.Count:=3;Attr.FdValue.Items[0]:=1;Attr.FdValue.Items[1]:=0;Attr.FdValue.Items[2]:=0;
    G.SetAttrib([Attr]);
    First:=CaptureCharacterProfile(Root);
    Same:=CaptureCharacterProfile(Root,First);
    V:=First.Retain(G).Data;
    Check((Same.Resolve(G)=V) and (Same.ByteSize=0),'equal fit duplicated');
    Check(First.ByteSize=3*(SizeOf(TVector3)*2+SizeOf(Single)),'base stream accounting');
    C.FdPoint.Items[2]:=Vector3(0,2,0);
    Fit:=CaptureCharacterProfile(Root,First);W:=Fit.Retain(G).Data;
    Check((V<>W) and (Pointer(V.Positions)<>Pointer(W.Positions)) and
      (V.Positions[2].Y=1) and (W.Positions[2].Y=2),'changed fit lost');
    Check((Pointer(V.Normals)=Pointer(W.Normals)) and
      (Pointer(V.Attributes[0].Values)=Pointer(W.Attributes[0].Values)) and
      (Fit.ByteSize=3*SizeOf(TVector3)),'unchanged streams duplicated');
    Attr.FdValue.Items[2]:=0.25;
    Tint:=CaptureCharacterProfile(Root,Fit);Y:=Tint.Retain(G).Data;
    Check((Pointer(Y.Positions)=Pointer(W.Positions)) and
      (Y.Attributes[0].Values[2]=0.25) and (W.Attributes[0].Values[2]=0) and
      (Tint.ByteSize=3*SizeOf(Single)),'attribute sharing or isolation');
    Same:=nil;First:=nil;Fit:=nil;
    Check((Y.Normals[0].Z=1) and (Y.Positions[2].Y=2),'base profile owned child storage');
    Tint:=nil
  finally Root.Free end
end;
begin
  TestStreamSharing;
  Writeln('PASS CharacterProfileGeometryTests')
end.

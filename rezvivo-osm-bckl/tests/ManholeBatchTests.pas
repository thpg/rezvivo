program ManholeBatchTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, X3DNodes, Osm3dManholeData, Osm3dManholeRender;

procedure Check(Ok:Boolean;const MessageText:string);
begin
  if not Ok then raise Exception.Create(MessageText);
end;

const Scale=0.57;
var
  Points:TManholeArray;
  Batch:TPreparedManholes;
  Shape:TShapeNode;
  Mesh:TIndexedFaceSetNode;
  I,A,B,C:Integer;
  Edge1,Edge2,N,T:TVector3;
  V:TCoordinateNode;
  Norm:TNormalNode;
  UV:TTextureCoordinateNode;
begin
  Check(BuildManholeNode(nil,Scale)=nil,'Empty cover batch created a shape');
  SetLength(Points,2);
  Points[0].Kind:=-1;
  Points[1].Kind:=MANHOLE_COUNT;
  Check(BuildManholeNode(Points,Scale)=nil,'Invalid cover index accepted');
  SetLength(Points,4);
  Points[2].Kind:=0;
  Points[2].Position:=Vector3(10,2,0);
  Points[2].Normal:=Vector3(0,1,0);
  Points[3].Kind:=5;
  Points[3].Position:=Vector3(15,4,0);
  Points[3].Rotation:=0.7;
  Points[3].Normal:=Vector3(0.1,1,-0.5).Normalize;
  Batch:=TPreparedManholes.Create(Points,Scale);
  Shape:=nil;
  try
    Shape:=Batch.Consume as TShapeNode;
    Check(Batch.Consume=nil,'Consumed twice');
    Mesh:=Shape.Geometry as TIndexedFaceSetNode;
    Check(Mesh.MetadataBoolean['castle.staticMeshWorker'],'Missing worker flag');
    V:=Mesh.Coord as TCoordinateNode;
    Norm:=Mesh.Normal as TNormalNode;
    UV:=Mesh.TexCoord as TTextureCoordinateNode;
    Check((V.FdPoint.Count=28) and (Norm.FdVector.Count=28) and
      (UV.FdPoint.Count=28) and (Mesh.InternalTangent.Count=28),'Missing vertex attributes');
    Check(Abs(V.FdPoint.Items[0].X-(10+MANHOLE_SIZES[0].X*0.5)*Scale)<0.00001,'Wrong cover scale');
    Check(Mesh.FdCoordIndex.Count=24*4,'Wrong triangle count');
    for I:=0 to 27 do begin
      N:=Norm.FdVector.Items[I];
      T:=Mesh.InternalTangent[I].XYZ;
      Check((Mesh.InternalTangent[I].W=1) and (Abs(T.Length-1)<0.00001) and
        (Abs(TVector3.DotProduct(N,T))<0.00001),'Invalid tangent frame');
      Check(Shape.BBox.Contains(V.FdPoint.Items[I]),'Missing vertex in bounds');
    end;
    for I:=0 to 23 do begin
      A:=Mesh.FdCoordIndex.Items[4*I];
      B:=Mesh.FdCoordIndex.Items[4*I+1];
      C:=Mesh.FdCoordIndex.Items[4*I+2];
      Check((Mesh.FdCoordIndex.Items[4*I+3]=-1) and (B+1=C) and
        (((I<22) and (A=0) and (C=I+2)) or
         ((I>=22) and (A=24) and (C=I+4))),'Unexpected triangle fan');
      Edge1:=V.FdPoint.Items[B]-V.FdPoint.Items[A];
      Edge2:=V.FdPoint.Items[C]-V.FdPoint.Items[A];
      Check(TVector3.DotProduct(TVector3.CrossProduct(Edge1,Edge2),Norm.FdVector.Items[A])>0,
        'Reversed or degenerate cover');
    end;
  finally
    Shape.Free;
    Batch.Free;
  end;
  WriteLn('PASS manhole batch, winding, scaled tangent frames and bounds');
end.

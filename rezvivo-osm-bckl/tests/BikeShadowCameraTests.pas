program BikeShadowCameraTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,Math,CastleVectors,CastleScene,X3DNodes,BikeParametric;

procedure Check(Condition:Boolean;const Message:string);
begin
  if not Condition then raise Exception.Create(Message);
end;

var Owner:TComponent;Bike:TBikeInstance;Scene:TCastleScene;
  Shape:TShapeNode;Mesh:TIndexedFaceSetNode;Coord:TCoordinateNode;
  Revision,ShapeHash:QWord;Flat,Normal,P:TVector3;FlatHeight:Single;I:Integer;
begin
  Owner:=TComponent.Create(nil);
  Bike:=TBikeInstance.Create(Owner);
  try
    Bike.Build(RoadBikeComponents,DefaultBikeColors,nil);
    Scene:=Bike.CapsuleShadowSceneForPreparation;
    Shape:=TShapeNode(Scene.RootNode.FdChildren[0]);
    Check(Shape.X3DName='CapsuleContactShadow','Expected the bicycle shadow receiver');
    Mesh:=TIndexedFaceSetNode(Shape.Geometry);
    Coord:=TCoordinateNode(Mesh.Coord);
    Scene.Exists:=True;
    Bike.ShadowGroundNormal:=Vector3(0,1,0);
    Flat:=Coord.FdPoint.Items[0];
    FlatHeight:=Scene.BoundingBox.Size.Y;
    Revision:=Scene.InternalResourceRevision;ShapeHash:=Scene.InternalAllLodShapesHash;
    for I:=1 to 90 do begin
      Normal:=Vector3(I/450,1,-I/700).Normalize;
      Bike.ShadowGroundNormal:=Normal;
      P:=Coord.FdPoint.Items[0];
      Check(Abs(TVector3.DotProduct(Normal,P-Coord.FdPoint.Items[2]))<0.0001,
        'Receiver must follow the changing slope');
    end;
    Check(Abs(P.Y-Flat.Y)>0.01,'Projected shadow geometry moved');
    Check(Scene.BoundingBox.Size.Y>FlatHeight+0.01,'Culling bounds follow the tilted receiver');
    Check(Scene.InternalResourceRevision=Revision,'Sloping road invalidated camera warmup for the bicycle shadow');
    Check(Scene.InternalAllLodShapesHash=ShapeHash,'Receiver topology changed during the ride');
    Coord.SetPoint([P,Flat,Normal]);
    Check(Scene.InternalResourceRevision<>Revision,'Real coordinate layout changes still invalidate preparation');
    Writeln('PASS animated shadow geometry follows the road without invalidating camera preparation');
  finally
    Bike.Free;Owner.Free;
  end;
end.

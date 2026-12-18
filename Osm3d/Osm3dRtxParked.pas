unit Osm3dRtxParked;
{$mode objfpc}{$H+}
interface
uses Generics.Collections, CastleShapes, CastleVectors, CastleTransform, X3DNodes,
  Osm3dVehicleData;
type
  TRtxParkedCar = class
    Owner:TShapeTreeTransform;
    Model,Color:Integer;
    Parts:specialize TList<TShape>;
    Complete:Boolean;
    Triangles:QWord;
    constructor Create(AOwner:TShapeTreeTransform;AModel,AColor:Integer);
    destructor Destroy;override;
    function PlacementMatrix:TMatrix4;
    function PartMatrix(Shape:TShape):TMatrix4;
  end;
  TRtxParkedTile = class
  private
    FHandled:specialize TDictionary<TShape,Byte>;
  public
    Cars:specialize TObjectList<TRtxParkedCar>;
    Prototype:array[0..VEHICLE_MODEL_COUNT-1]of TRtxParkedCar;
    NextModel,NextPart:Integer;
    ModelOpen:Boolean;
    constructor Create(Shapes:TShapeList;KeepPlacements:Boolean=False);
    destructor Destroy;override;
    function Contains(Shape:TShape):Boolean;
  end;
implementation
uses Osm3dWorldVisibility;

constructor TRtxParkedCar.Create(AOwner:TShapeTreeTransform;AModel,AColor:Integer);
begin
  inherited Create;
  Owner:=AOwner;Model:=AModel;Color:=AColor;Complete:=True;
  Parts:=specialize TList<TShape>.Create;
end;

destructor TRtxParkedCar.Destroy;
begin Parts.Free;inherited end;

function TRtxParkedCar.PlacementMatrix:TMatrix4;
var T:TTransformation;
begin
  T:=Owner.TransformState.Transformation;
  Owner.TransformFunctionality.ApplyTransform(T);
  Result:=T.Transform;
end;

function TRtxParkedCar.PartMatrix(Shape:TShape):TMatrix4;
var T:TTransformation;
  procedure ApplyPath(Tree:TShapeTree);
  begin
    if Tree=Owner then Exit;
    ApplyPath(Tree.ParentShapeTree);
    if Tree is TShapeTreeTransform then
      TShapeTreeTransform(Tree).TransformFunctionality.ApplyTransform(T);
  end;
begin
  { Bake precisely the authored transforms below the placement. Subtracting
    a large world translation from transformed vertices would lose precision. }
  T:=IdentityTransformation;ApplyPath(Shape.ParentShapeTree);Result:=T.Transform;
end;

constructor TRtxParkedTile.Create(Shapes:TShapeList;KeepPlacements:Boolean);
var ByOwner:specialize TDictionary<TShapeTreeTransform,TRtxParkedCar>;
  Shape:TShape;Tree:TShapeTree;Owner:TShapeTreeTransform;Node:TAbstractChildNode;
  Car:TRtxParkedCar;Model:Integer;
begin
  inherited Create;
  Cars:=specialize TObjectList<TRtxParkedCar>.Create(True);
  FHandled:=specialize TDictionary<TShape,Byte>.Create;
  ByOwner:=specialize TDictionary<TShapeTreeTransform,TRtxParkedCar>.Create;
  try
    for Shape in Shapes do begin
      if (Shape.State.Appearance=nil) or
         (Shape.State.Appearance.MetadataString['castle.occlusionCategory']<>'parked_vehicle') then Continue;
      { A translucent contact patch must not enter the acceleration structure. }
      if Shape.State.Appearance.MetadataBoolean['rezvivo.contactOnly'] then
      begin
        FHandled.Add(Shape,0);
        Continue
      end;
      Tree:=Shape.ParentShapeTree;
      while Tree<>nil do begin
        if Tree is TShapeTreeTransform then begin
          Owner:=TShapeTreeTransform(Tree);
          if Owner.TransformNode is TAbstractChildNode then begin
            Node:=TAbstractChildNode(Owner.TransformNode);
            Model:=Node.MetadataInteger['rezvivo.parkedModel']-1;
            if (Model>=0) and (Model<VEHICLE_MODEL_COUNT) then begin
              if not ByOwner.TryGetValue(Owner,Car) then begin
                Car:=TRtxParkedCar.Create(Owner,Model,Node.MetadataInteger['rezvivo.parkedColor']);
                Cars.Add(Car);ByOwner.Add(Owner,Car);
              end;
              Car.Parts.Add(Shape);
              { An explicitly hidden model part must still disqualify an
                incomplete prototype. Layer visibility can change per view. }
              if (Shape.Node=nil) or (Shape.State.Skin<>nil) or
                (not Shape.Node.Visible and not (KeepPlacements and HiddenByWorldLayer(Shape.Node))) then
                Car.Complete:=False
              else Inc(Car.Triangles,Shape.TrianglesCount);
              Break;
            end;
          end;
        end;
        Tree:=Tree.ParentShapeTree;
      end;
    end;
    for Car in Cars do begin
      Car.Complete:=Car.Complete and (Car.Triangles>0) and (Car.Triangles<High(Cardinal) div 3);
      if not Car.Complete then Continue;
      if Prototype[Car.Model]=nil then Prototype[Car.Model]:=Car;
      for Shape in Car.Parts do FHandled.Add(Shape,0);
    end;
  finally ByOwner.Free end;
end;

destructor TRtxParkedTile.Destroy;
begin FHandled.Free;Cars.Free;inherited end;

function TRtxParkedTile.Contains(Shape:TShape):Boolean;
begin Result:=(FHandled.Count<>0) and FHandled.ContainsKey(Shape) end;
end.

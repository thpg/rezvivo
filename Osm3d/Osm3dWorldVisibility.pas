unit Osm3dWorldVisibility;
{$mode objfpc}{$H+}
interface

uses X3DNodes,CastleSceneCore;

type
  TWorldRenderLayer = (wrlTrees, wrlGrass, wrlBuildings, wrlOther, wrlGround, wrlVehicles);

function WorldLayerVisible(const Layer: TWorldRenderLayer): Boolean;
function SetWorldLayerVisible(const Layer: TWorldRenderLayer; const Value: Boolean): Boolean;
function WorldGeometryHidden: Boolean;
function HiddenByWorldLayer(const S:TAbstractShapeNode):Boolean;
procedure ApplyWorldVisibility(Root: TX3DNode; ForPreparation: Boolean = False);
procedure ApplyMountedVisibility(Scene:TCastleSceneCore);
procedure MarkWorldBuilding(Root: TX3DNode);
function WorldLayerQuality(const Layer: TWorldRenderLayer): Integer;
procedure SetWorldLayerQuality(const Layer: TWorldRenderLayer; const Value: Integer);
function WorldLayerRenderDistance(const Layer:TWorldRenderLayer): Single;

implementation

uses SysUtils, Math, CastleShapes, Generics.Collections, Osm3dStudioSettings;

const
  BuildingKey = 'rezvivo.render.building';
  HiddenKey = 'rezvivo.render.hiddenByLayer';
var
  BuildingsVisible: Boolean = True;
  OtherVisible: Boolean = True;
  GroundVisible: Boolean = True;
  VehiclesVisible: Boolean = True;
  Quality: array[TWorldRenderLayer] of Integer = (4,4,4,4,4,4);

type
  TVisibilityVisitor = class
    ForPreparation: Boolean;
    procedure Apply(Node: TX3DNode);
    procedure MarkBuilding(Node: TX3DNode);
  end;

function WorldLayerVisible(const Layer: TWorldRenderLayer): Boolean;
begin
  case Layer of
    wrlTrees: Result := RenderTreesActive;
    wrlGrass: Result := RenderGrassActive;
    wrlBuildings: Result := BuildingsVisible;
    wrlOther: Result := OtherVisible;
    wrlGround: Result := GroundVisible;
    wrlVehicles: Result := VehiclesVisible;
  end;
end;

function SetWorldLayerVisible(const Layer: TWorldRenderLayer; const Value: Boolean): Boolean;
begin
  Result := WorldLayerVisible(Layer) <> Value;
  if Value and(Quality[Layer]=0)then Quality[Layer]:=4;
  case Layer of
    wrlTrees: RenderTreesActive := Value;
    wrlGrass: RenderGrassActive := Value;
    wrlBuildings: BuildingsVisible := Value;
    wrlOther: OtherVisible := Value;
    wrlGround: GroundVisible := Value;
    wrlVehicles: VehiclesVisible := Value;
  end;
end;

function WorldGeometryHidden: Boolean;
begin
  Result := not BuildingsVisible or not OtherVisible or not GroundVisible or
    not VehiclesVisible or (Quality[wrlBuildings]<4) or (Quality[wrlOther]<4) or
    (Quality[wrlVehicles]<4);
end;

function WorldLayerQuality(const Layer:TWorldRenderLayer):Integer;
begin if WorldLayerVisible(Layer) then Result:=Quality[Layer] else Result:=0 end;

procedure SetWorldLayerQuality(const Layer:TWorldRenderLayer;const Value:Integer);
begin
  Quality[Layer]:=EnsureRange(Value,0,4);
  SetWorldLayerVisible(Layer,Value>0);
end;

function WorldLayerRenderDistance(const Layer:TWorldRenderLayer):Single;
const Buildings:array[0..4]of Single=(0,250,500,1000,0);
      Objects:array[0..4]of Single=(0,90,180,360,0);
      Vehicles:array[0..4]of Single=(0,100,200,400,0);
begin
  case Layer of
    wrlBuildings:Result:=Buildings[Quality[Layer]];
    wrlOther:Result:=Objects[Quality[Layer]];
    wrlVehicles:Result:=Vehicles[Quality[Layer]];
    else Result:=0;
  end;
end;

function HiddenByWorldLayer(const S:TAbstractShapeNode):Boolean;
begin
  Result:=(S<>nil) and S.MetadataBoolean[HiddenKey];
end;

procedure TVisibilityVisitor.Apply(Node: TX3DNode);
var S: TAbstractShapeNode; Name,Category: String; Wanted: Boolean;Layer:TWorldRenderLayer;
begin
  S := TAbstractShapeNode(Node);
  Name := S.X3DName;
  Category:='';
  if(S is TShapeNode)and(TShapeNode(S).Appearance<>nil)then
    Category:=TShapeNode(S).Appearance.MetadataString['castle.occlusionCategory'];
  if Pos('WorldCaster_', Name) = 1 then Delete(Name, 1, Length('WorldCaster_'));
  if(Category='parked_vehicle')or(Category='moving_vehicle')then Layer:=wrlVehicles
  else if S.MetadataBoolean[BuildingKey] or
     (Pos('AtlasBuilding', Name) = 1) or
     (Name = 'BuildingNearDetails') or (Name = 'ArchitectureFallback') then
    Layer := wrlBuildings
  else if (Name = 'GroundComposite') or (Name = 'DreamGround') or
          (Name = 'DreamGroundCaster') then
    Layer := wrlGround
  else
    Layer := wrlOther;
  Wanted:=ForPreparation or WorldLayerVisible(Layer);
  S.InternalRenderDistance:=0;
  if not ForPreparation then begin
    S.InternalRenderDistance:=WorldLayerRenderDistance(Layer);
    if Name='BuildingNearDetails' then begin
      case Quality[wrlBuildings] of
        0,1:Wanted:=False;
        2:S.InternalRenderDistance:=30;
        3:S.InternalRenderDistance:=65;
      end;
    end;
  end;
  { Visible affects CGE rendering and RTX source enumeration, but
    leaves collision geometry and the light rig intact. Only restore shapes
    hidden by us: invisible contact helpers must never become visible. }
  if not Wanted and S.Visible then
  begin
    S.MetadataBoolean[HiddenKey] := True;
    { Parked geometry is immutable. Its layer is a render filter, already
      observed by the viewport and RTX. Sending an X3D change here used to
      invalidate every static mesh, including roads and buildings. }
    if Category='parked_vehicle' then S.FdVisible.Value:=False
    else S.Visible := False;
  end else if Wanted and S.MetadataBoolean[HiddenKey] then
  begin
    S.MetadataBoolean[HiddenKey] := False;
    if Category='parked_vehicle' then S.FdVisible.Value:=True
    else S.Visible := True;
  end;
end;

procedure TVisibilityVisitor.MarkBuilding(Node: TX3DNode);
begin
  TAbstractShapeNode(Node).MetadataBoolean[BuildingKey] := True;
end;

procedure ApplyWorldVisibility(Root: TX3DNode; ForPreparation:Boolean);
var Visitor: TVisibilityVisitor;
begin
  if Root = nil then Exit;
  Visitor := TVisibilityVisitor.Create;
  try
    Visitor.ForPreparation:=ForPreparation;
    { Only on a toggle or a newly mounted tile, never in the render loop. }
    Root.EnumerateNodes(TAbstractShapeNode, @Visitor.Apply, False);
  finally Visitor.Free; end;
end;

procedure ApplyMountedVisibility(Scene:TCastleSceneCore);
type TSeen=specialize TDictionary<TAbstractShapeNode,Byte>;
var Sh:TShape;Nodes:TSeen;Node:TAbstractShapeNode;Visitor:TVisibilityVisitor;
begin
  if Scene=nil then Exit;
  if Scene.Shapes=nil then begin ApplyWorldVisibility(Scene.RootNode);Exit end;
  { A mounted scene already has the flat CGE traversal. Include hidden
    shapes and both LOD branches. Many placements share the same X3D
    nodes. Gather once before changing visibility, which can invalidate
    the traversal. No borrowed pointers survive a scene change. }
  Nodes:=TSeen.Create;
  try
    for Sh in Scene.Shapes.TraverseList(False,False)do begin
      Node:=Sh.Node;
      if Node<>nil then Nodes.TryAdd(Node,0);
    end;
    Visitor:=TVisibilityVisitor.Create;
    try
      for Node in Nodes.Keys do Visitor.Apply(Node);
    finally Visitor.Free end;
  finally Nodes.Free end;
end;

procedure MarkWorldBuilding(Root: TX3DNode);
var Visitor: TVisibilityVisitor;
begin
  if Root = nil then Exit;
  Visitor := TVisibilityVisitor.Create;
  try Root.EnumerateNodes(TAbstractShapeNode, @Visitor.MarkBuilding, False);
  finally Visitor.Free; end;
end;

end.

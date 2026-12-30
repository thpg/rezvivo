unit Osm3dWorldVisibility;
{$mode objfpc}{$H+}
interface

uses X3DNodes,CastleSceneCore;

type
  TWorldRenderLayer = (wrlTrees, wrlGrass, wrlBuildings, wrlOther, wrlGround, wrlVehicles);

function WorldLayerVisible(const Layer: TWorldRenderLayer): Boolean;
function SetWorldLayerVisible(const Layer: TWorldRenderLayer; const Value: Boolean): Boolean;
function WorldGeometryHidden: Boolean;
function WorldShapeLayer(const S:TAbstractShapeNode):TWorldRenderLayer;
function WorldLayerRevision:QWord;
function HiddenByWorldLayer(const S:TAbstractShapeNode):Boolean;
procedure ApplyWorldVisibility(Root: TX3DNode; ForPreparation: Boolean = False);
procedure ApplyMountedVisibility(Scene:TCastleSceneCore);
procedure MarkWorldBuilding(Root: TX3DNode);
procedure MarkWorldFoliage(Shape:TAbstractShapeNode;GroundCover:Boolean);
function WorldLayerQuality(const Layer: TWorldRenderLayer): Integer;
procedure SetWorldLayerQuality(const Layer: TWorldRenderLayer; const Value: Integer);
function WorldLayerRenderDistance(const Layer:TWorldRenderLayer): Single;

implementation

uses SysUtils, Math, CastleShapes, Generics.Collections, Osm3dStudioSettings;

const
  BuildingKey = 'rezvivo.render.building';
  FoliageKey = 'rezvivo.render.foliage';
  HiddenKey = 'rezvivo.render.hiddenByLayer';
var
  BuildingsVisible: Boolean = True;
  OtherVisible: Boolean = True;
  GroundVisible: Boolean = True;
  VehiclesVisible: Boolean = True;
  { On phones, keep the skyline and the first 30 m of facade details.
    Motor traffic still runs outside its 100 m drawing range. }
  Quality: array[TWorldRenderLayer] of Integer =
    {$ifdef ANDROID}(4,4,2,4,4,1){$else}(4,4,4,4,4,4){$endif};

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

procedure MarkWorldFoliage(Shape:TAbstractShapeNode;GroundCover:Boolean);
begin
  if GroundCover then Shape.MetadataString[FoliageKey]:='grass'
  else Shape.MetadataString[FoliageKey]:='tree';
end;

function ShapeLayer(const S:TAbstractShapeNode; out Name,Category:String):TWorldRenderLayer;
begin
  Name := S.X3DName;
  Category:='';
  if(S is TShapeNode)and(TShapeNode(S).Appearance<>nil)then
    Category:=TShapeNode(S).Appearance.MetadataString['castle.occlusionCategory'];
  if Pos('WorldCaster_', Name) = 1 then Delete(Name, 1, Length('WorldCaster_'));
  if(Category='parked_vehicle')or(Category='moving_vehicle')then Result:=wrlVehicles
  else if S.MetadataString[FoliageKey]='tree' then Result:=wrlTrees
  else if S.MetadataString[FoliageKey]='grass' then Result:=wrlGrass
  else if S.MetadataBoolean[BuildingKey] or
     (Pos('AtlasBuilding', Name) = 1) or
     (Name = 'BuildingNearDetails') or (Name = 'ArchitectureFallback') then
    Result := wrlBuildings
  else if (Pos('DreamCaster_cape_cliff',Name)=1) or
          (Name = 'GroundComposite') or (Name = 'DreamGround') or
          (Name = 'DreamGroundCaster') then
    Result := wrlGround
  else
    Result := wrlOther;
end;

function WorldShapeLayer(const S:TAbstractShapeNode):TWorldRenderLayer;
var Name,Category:String;
begin
  Result:=ShapeLayer(S,Name,Category);
end;

function WorldLayerRevision:QWord;
begin
  Result:=(QWord(Ord(WorldLayerVisible(wrlBuildings))) shl 6) xor
    (QWord(Ord(WorldLayerVisible(wrlOther))) shl 7) xor
    (QWord(Ord(WorldLayerVisible(wrlGround))) shl 8) xor
    (QWord(WorldLayerQuality(wrlBuildings)) shl 9) xor
    (QWord(WorldLayerQuality(wrlOther)) shl 12) xor
    (QWord(Ord(WorldLayerVisible(wrlTrees))) shl 15) xor
    (QWord(Ord(WorldLayerVisible(wrlGrass))) shl 16);
end;

procedure TVisibilityVisitor.Apply(Node: TX3DNode);
var S: TAbstractShapeNode; Name,Category: String; Wanted: Boolean;Layer:TWorldRenderLayer;
begin
  S := TAbstractShapeNode(Node);
  Layer:=ShapeLayer(S,Name,Category);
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
    { Layer filtering changes the drawing of immutable geometry. Sending
      X3D change notifications for it would invalidate the entire tile.
      Raster and older ray paths key their cache on WorldLayerRevision. }
    if (Layer<>wrlVehicles) or (Category='parked_vehicle') then S.FdVisible.Value:=False
    else S.Visible := False;
  end else if Wanted and S.MetadataBoolean[HiddenKey] then
  begin
    S.MetadataBoolean[HiddenKey] := False;
    if (Layer<>wrlVehicles) or (Category='parked_vehicle') then S.FdVisible.Value:=True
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

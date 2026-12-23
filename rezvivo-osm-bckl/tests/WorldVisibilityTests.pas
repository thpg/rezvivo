program WorldVisibilityTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleScene, CastleShapes, X3DNodes, Osm3dWorldVisibility;

procedure Check(Ok:Boolean;const Message:string);
begin if not Ok then raise Exception.Create(Message);end;

var Scene:TCastleScene;Root:TX3DRootNode;Building,Ground,Helper,Imported,Tunnel,Car:TShapeNode;
    LampMat:TMaterialNode; LampApp:TAppearanceNode;
    Light:TDirectionalLightNode;BaseCollision,I:Integer;RayRevision,FullRevision:QWord;
function Shape(const Name:string):TShapeNode;
begin
  Result:=TShapeNode.Create;Result.X3DName:=Name;Result.Geometry:=TBoxNode.Create;
  Root.AddChildren(Result);
end;
function VisibleCount:Integer;
var S:TShape;
begin
  Result:=0;
  { Like CGE's render path: the shape-tree filter only covers parents. }
  for S in Scene.Shapes.TraverseList(True,True,False) do
    if (S.Node=nil) or S.Node.Visible then Inc(Result);
end;
function CollisionCount:Integer;
begin Result:=Scene.Shapes.TraverseList(True,False,True).Count;end;
begin
  Scene:=TCastleScene.Create(nil);
  try
    Root:=TX3DRootNode.Create;
    Building:=Shape('AtlasBuildingComposite');Ground:=Shape('GroundComposite');
    Tunnel:=Shape('TunnelComposite');
    Imported:=Shape('imported-model');MarkWorldBuilding(Imported);
    Helper:=Shape('contact-helper');Helper.Visible:=False;
    Light:=TDirectionalLightNode.Create;Root.AddChildren(Light);
    LampApp:=TAppearanceNode.Create;LampMat:=TMaterialNode.Create;
    LampApp.Material:=LampMat;Building.Appearance:=LampApp;
    Scene.Load(Root,True);BaseCollision:=CollisionCount;
    RayRevision:=Scene.InternalRayGeometryRevision;FullRevision:=Scene.InternalFixedLodSnapshotRevision;
    Light.Intensity:=0.6;
    Check(Scene.InternalRayGeometryRevision=RayRevision,'view light invalidated ray geometry');
    Check(Scene.InternalFixedLodSnapshotRevision<>FullRevision,'ordinary snapshot did not observe light change');
    Light.FdIntensity.InternalSnapshotDependency:=True;
    Light.Intensity:=0.7;
    Check(Scene.InternalRayGeometryRevision<>RayRevision,'explicit light dependency was discarded');
    Light.FdIntensity.InternalSnapshotDependency:=False;
    RayRevision:=Scene.InternalRayGeometryRevision;
    LampMat.EmissiveColor:=LampMat.DiffuseColor;
    Check(Scene.InternalRayGeometryRevision=RayRevision,'lamp emission invalidated ray mesh');
    LampMat.DiffuseColor:=LampMat.DiffuseColor*0.5;
    Check(Scene.InternalRayGeometryRevision<>RayRevision,'ray diffuse color was discarded');
    RayRevision:=Scene.InternalRayGeometryRevision;
    TBoxNode(Ground.Geometry).Size:=TBoxNode(Building.Geometry).Size*2;
    Check(Scene.InternalRayGeometryRevision<>RayRevision,'changed mesh retained ray snapshot');
    Check(VisibleCount=4,'baseline visibility');
    Check((WorldShapeLayer(Building)=wrlBuildings) and (WorldShapeLayer(Imported)=wrlBuildings),
      'building layer missing on imported or procedural house');
    Check((WorldShapeLayer(Ground)=wrlGround) and (WorldShapeLayer(Tunnel)=wrlOther),
      'ground and street objects must stay independently selectable');
    RayRevision:=Scene.InternalRayGeometryRevision;
    FullRevision:=WorldLayerRevision;
    for I:=1 to 3 do begin
      SetWorldLayerVisible(wrlBuildings,False);ApplyWorldVisibility(Root);
      Check((VisibleCount=2)and Ground.Visible and Tunnel.Visible,'houses must not hide roads/tunnels');
      Check(not Building.Visible and not Imported.Visible,'both procedural and imported buildings hidden');
      Check(CollisionCount=BaseCollision,'hidden buildings lost collision geometry');
      Check((WorldLayerRevision<>FullRevision) and (Scene.InternalRayGeometryRevision=RayRevision),
        'layer visibility must change the raster cache key while preserving static geometry');
      Check(HiddenByWorldLayer(Building) and not HiddenByWorldLayer(Helper),
        'user visibility must stay distinct from invisible contact helpers');
      Check(Light.IsOn and Scene.Visible and Scene.Collides,'world light/physics changed');
      SetWorldLayerVisible(wrlOther,False);ApplyWorldVisibility(Root);
      Check((VisibleCount=1)and Ground.Visible and not Tunnel.Visible,'other must preserve the surface composite');
      SetWorldLayerVisible(wrlGround,False);ApplyWorldVisibility(Root);
      Check(VisibleCount=0,'remaining world geometry still visible');
      SetWorldLayerVisible(wrlBuildings,True);ApplyWorldVisibility(Root);
      Check((VisibleCount=2)and not Ground.Visible,'building toggle changed other layer');
      SetWorldLayerVisible(wrlOther,True);ApplyWorldVisibility(Root);
      Check((VisibleCount=3)and Tunnel.Visible and not Ground.Visible,'other restored the ground layer');
      SetWorldLayerVisible(wrlGround,True);ApplyWorldVisibility(Root);
      Check(VisibleCount=4,'restore did not restore original visible shapes');
      Check((WorldLayerRevision=FullRevision) and (Scene.InternalRayGeometryRevision=RayRevision),
        'layer round trip must preserve shape and cache identities');
      Check(not Helper.Visible,'invisible contact helper became visible');
      Check(CollisionCount=BaseCollision,'collision set changed after round trip');
    end;
    SetWorldLayerVisible(wrlBuildings,False);
    SetWorldLayerVisible(wrlGround,False);
    { New tile arrives while the layer is disabled. }
    Scene.Free;Scene:=TCastleScene.Create(nil);
    Root:=TX3DRootNode.Create;
    Building:=Shape('AtlasBuilding_1');Ground:=Shape('GroundComposite');Tunnel:=Shape('RoadFurniture');
    LampApp:=TAppearanceNode.Create;LampMat:=TMaterialNode.Create;
    LampApp.Material:=LampMat;Building.Appearance:=LampApp;
    Scene.Load(Root,True);ApplyWorldVisibility(Root);
    Check(not Building.Visible and not Ground.Visible and Tunnel.Visible,'new tile ignored independent ground/other visibility');
    SetWorldLayerVisible(wrlBuildings,True);ApplyWorldVisibility(Root);
    Check(Building.Visible and not Ground.Visible,'new tile could not restore houses independently');
    SetWorldLayerVisible(wrlGround,True);ApplyWorldVisibility(Root);
    Check(Ground.Visible,'new tile could not restore its composite');
    Car:=Shape('parked-body');Car.Appearance:=TAppearanceNode.Create;
    Car.Appearance.MetadataString['castle.occlusionCategory']:='parked_vehicle';
    for I:=0 to 4 do begin
      SetWorldLayerQuality(wrlVehicles,I);ApplyWorldVisibility(Root);
      Check(Car.Visible=(I>0),'vehicle quality visibility');
      Check(Tunnel.Visible,'vehicle quality changed unrelated other');
      Check(Car.InternalRenderDistance=WorldLayerRenderDistance(wrlVehicles),'vehicle distance not applied');
    end;
    SetWorldLayerQuality(wrlBuildings,0);SetWorldLayerQuality(wrlVehicles,0);ApplyWorldVisibility(Root);
    Check(not Building.Visible and not Car.Visible,'quality0 did not hide categories');
    ApplyWorldVisibility(Root,True);
    Check(Building.Visible and Car.Visible,'preparation did not expose disabled categories');
    Check((Building.InternalRenderDistance=0)and(Car.InternalRenderDistance=0),'preparation retained quality distance');
    ApplyWorldVisibility(Root);
    Check(not Building.Visible and not Car.Visible,'preparation restore lost saved off state');
    SetWorldLayerQuality(wrlBuildings,4);SetWorldLayerQuality(wrlVehicles,4);ApplyWorldVisibility(Root);
    Check(Building.Visible and Car.Visible,'quality4 failed to recover');
    Check((Building.InternalRenderDistance=0)and(Car.InternalRenderDistance=0),'quality4 must be unlimited');
    Writeln('PASS: render/shadow visibility, collision and lights, restore, streamed tiles');
  finally Scene.Free;end;
end.

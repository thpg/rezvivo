program RiderJerseyPrintTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, X3DNodes, X3DFields, RiderFabricShader;
var Checks:Integer;
procedure Check(Value:Boolean;const Reason:String);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(Reason);
end;

function Panel(Root:TX3DRootNode;const Name,MaterialName:String;
  Visible:Boolean):TShapeNode;
var App:TAppearanceNode; M:TPhysicalMaterialNode; G:TIndexedTriangleSetNode;
    C:TCoordinateNode;
begin
  C:=TCoordinateNode.Create;
  C.FdPoint.Items.Add(Vector3(-0.2,1.3,0.07));
  C.FdPoint.Items.Add(Vector3(0.2,1.3,0.07));
  C.FdPoint.Items.Add(Vector3(0.0,1.4,0.07));
  G:=TIndexedTriangleSetNode.Create; G.Coord:=C;
  G.FdIndex.Items.Add(0); G.FdIndex.Items.Add(1); G.FdIndex.Items.Add(2);
  M:=TPhysicalMaterialNode.Create; M.X3DName:=MaterialName;
  M.BaseTexture:=TImageTextureNode.Create;
  App:=TAppearanceNode.Create; App.Material:=M;
  Result:=TShapeNode.Create; Result.X3DName:=Name;
  Result.Geometry:=G; Result.Appearance:=App;
  Result.Visible:=Visible;
  Root.AddChildren(Result);
end;

procedure CheckPrint(UseChest,UseBack,HasCarrier:Boolean);
var Root:TX3DRootNode;Chest,Back,Jersey:TShapeNode;Fabric:TRiderFabric;
    Effect:TEffectNode;I:Integer;
  procedure CheckImage(const FieldName:string;Sh:TShapeNode;Enabled:Boolean);
  var F:TX3DField;
  begin
    F:=Effect.Field(FieldName);
    if Enabled then
      Check((F is TSFNode) and
        (TSFNode(F).Value=TPhysicalMaterialNode(Sh.Appearance.Material).BaseTexture),
        'custom texture on wrong panel: '+FieldName)
    else Check(F=nil,'disabled print sampled: '+FieldName);
  end;
begin
  Root:=TX3DRootNode.Create;
  try
    Chest:=Panel(Root,'KitLogoChest_Primitive0','KitLogoChest',UseChest);
    Jersey:=nil;
    if HasCarrier then
      Jersey:=Panel(Root,'Body_Upper_Primitive1','Part_Jersey - woven',True);
    Back:=Panel(Root,'KitLogoBack_Primitive0','KitLogoBack',UseBack);
    Fabric:=TRiderFabric.Create(Root,1.8);
    try
      Check(Chest.Visible=(UseChest and not HasCarrier),'floating chest overlay');
      Check(Back.Visible=(UseBack and not HasCarrier),'floating back overlay');
      if Jersey=nil then Exit;
    Check(Fabric.AtlasTexture.Generation<>nil,'missing kit atlas');
      Effect:=nil;
      for I:=0 to Jersey.Appearance.FdEffects.Count-1 do
        if Jersey.Appearance.FdEffects[I].X3DName='RiderProceduralFabric' then
          Effect:=TEffectNode(Jersey.Appearance.FdEffects[I]);
      Check(Effect<>nil,'missing jersey effect');
      CheckImage('rfChestPrint',Chest,UseChest);
      CheckImage('rfBackPrint',Back,UseBack);
    finally Fabric.Free end;
  finally Root.Free end;
end;

procedure CheckHidden;
var Root:TX3DRootNode;Sh:TShapeNode;Fabric:TRiderFabric;
begin
  Root:=TX3DRootNode.Create;
  try
    Sh:=Panel(Root,'KitLogoBack_Primitive0','Part_Jersey',True);
    Sh.Appearance.X3DName:='AvatarHiddenBase';
    Fabric:=TRiderFabric.Create(Root,1.8);
    try
      Check(Fabric.AtlasTexture.Generation=nil,'hidden donor atlas');
      Fabric.SetBodySeed(357);
      Fabric.RecalculateGarment(True);
      Check(Fabric.AtlasTexture.Generation=nil,'re-baked hidden atlas');
      Check(Sh.Appearance.FdEffects.Count=0,'hidden donor effect');
    finally Fabric.Free end;
  finally Root.Free end;
end;

procedure CheckFabricScale(IslandOffset:Single);
var Root:TX3DRootNode;Sh:TShapeNode;Fabric:TRiderFabric;
    Geo:TIndexedTriangleSetNode;C:TCoordinateNode;UV:TTextureCoordinateNode;
    A:TFloatVertexAttributeNode;I:Integer;Found:Boolean;
begin
  Root:=TX3DRootNode.Create;
  try
    Sh:=Panel(Root,'Body_Upper','Part_Jersey',True);
    Geo:=TIndexedTriangleSetNode(Sh.Geometry);C:=TCoordinateNode(Geo.Coord);
    C.FdPoint.Items.Add(Vector3(0,1.2,0.07));
    Geo.FdIndex.Items.Add(1);Geo.FdIndex.Items.Add(0);Geo.FdIndex.Items.Add(3);
    UV:=TTextureCoordinateNode.Create;Geo.TexCoord:=UV;
    UV.FdPoint.Items.Add(Vector2(0,0));
    UV.FdPoint.Items.Add(Vector2(1.6,0));
    UV.FdPoint.Items.Add(Vector2(0.8,0.4));
    UV.FdPoint.Items.Add(Vector2(0.8+IslandOffset,-0.4));
    Fabric:=TRiderFabric.Create(Root,1.8);
    try
      Found:=False;
      for I:=0 to Geo.FdAttrib.Count-1 do begin
        A:=TFloatVertexAttributeNode(Geo.FdAttrib[I]);
        if A.NameField<>'riderFabricUV' then Continue;
        Found:=True;
        Check(Abs(A.FdValue.Items[2]-0.4)<0.00001,'weave repeat changed at a UV wrap');
      end;
      Check(Found,'no fabric UV');
    finally Fabric.Free end;
  finally Root.Free end;
end;

procedure CheckClosure(HasFront:Boolean);
var Root:TX3DRootNode;Tape,Chain,Shoe,Tab,Sh:TShapeNode;Fabric:TRiderFabric;
  function Strip(const Material:string;Y0,Y1:Single):TShapeNode;
  var C:TCoordinateNode;
  begin
    Result:=Panel(Root,'Strip',Material,True);
    C:=TCoordinateNode(TIndexedTriangleSetNode(Result.Geometry).Coord);
    C.FdPoint.Items[0]:=Vector3(-0.003,Y0,0.12);
    C.FdPoint.Items[1]:=Vector3(0.003,Y0,0.12);
    C.FdPoint.Items[2]:=Vector3(0.0,Y1,0.025);
  end;
begin
  Root:=TX3DRootNode.Create;
  try
    Tape:=Strip('Part_JerseyBinding - knitted edge',1.0,1.48);
    Chain:=Strip('Zipper hardware',1.01,1.47);
    Shoe:=Strip('Zipper hardware',0.033,0.105);
    Tab:=Strip('Zipper hardware',1.42,1.44);
    Sh:=Panel(Root,'Body_Upper_Primitive1','Part_Jersey - woven',True);
    if not HasFront then Sh.Appearance.X3DName:='AvatarHiddenBase';
    Fabric:=TRiderFabric.Create(Root,1.8);
    try
      Check(Tape.Visible=not HasFront,'detached or missing jersey binding');
      Check(Chain.Visible=not HasFront,'detached or missing jersey teeth');
      Check(Shoe.Visible and Tab.Visible,'unrelated hardware hidden');
    finally Fabric.Free end;
  finally Root.Free end;
end;

var ChestOn,BackOn,Carrier:Boolean;
begin
  CheckClosure(False);CheckClosure(True);
  CheckFabricScale(0);
  CheckFabricScale(4);
  CheckHidden;
  for ChestOn:=False to True do for BackOn:=False to True do
    for Carrier:=False to True do CheckPrint(ChestOn,BackOn,Carrier);
  WriteLn('PASS jersey prints ',Checks);
end.

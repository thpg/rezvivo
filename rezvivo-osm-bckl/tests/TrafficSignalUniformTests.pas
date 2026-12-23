program TrafficSignalUniformTests;
{$mode objfpc}{$H+}{$R+}{$Q+}

{ CPU-only: the production assembler, X3D event dispatch and native triangle
  traversal are exercised without a window or GL context. Live shader pixels
  remain a separate check. }
uses Classes, SysUtils, Math, CastleVectors, CastleTriangles, CastleShapes,
  CastleScene, X3DNodes, X3DFields,
  Osm3dSignalPriority, Osm3dVehicleData, Osm3dAccessoryAtlas, Osm3dSceneAssembler, Osm3dGeomMesh, Osm3dGeomPOI,
  Osm3dTileX3D, Osm3dStreamingMap, Osm3dStudioSettings;

type
  TNativeTriangle = packed record
    Position, Normal: TTriangle3;
    Color: TVector3;
  end;
  TNativeTriangles = array of TNativeTriangle;
  TCollector = class
    Data: TNativeTriangles;
    procedure Add(Shape: TObject; const Position, Normal: TTriangle3;
      const TexCoord: TTriangle4; const Face: TFaceIndex);
    procedure Capture(Scene: TCastleScene);
  end;

var Checks: Integer = 0;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  Inc(Checks);
  if not Condition then raise Exception.Create(MessageText);
end;

procedure TCollector.Add(Shape: TObject; const Position, Normal: TTriangle3;
  const TexCoord: TTriangle4; const Face: TFaceIndex);
var N: Integer;
begin
  N := Length(Data); SetLength(Data, N+1);
  Data[N].Position := Position; Data[N].Normal := Normal;
  Data[N].Color := Vector3(0.48, 0.46, 0.43);
  if TShape(Shape).State.MaterialInfo <> nil then
    Data[N].Color := TShape(Shape).State.MaterialInfo.MainColor;
end;

procedure TCollector.Capture(Scene: TCastleScene);
var Shapes: TShapeList; I: Integer;
begin
  Data := nil;
  Shapes := Scene.Shapes.TraverseList(True, True, False);
  for I := 0 to Shapes.Count-1 do Shapes[I].LocalTriangulate(@Add);
end;

function SameSingle(const A, B: Single): Boolean;
begin Result := CompareMem(@A, @B, SizeOf(Single)) end;

function ShaderUV(const Base: TVector2; const Cells: TVector4): TVector2;
begin
  { Exact branch/endpoint selection in TRAFFIC_SIGNAL_UV_VS. }
  if Base.X > 0.3 then
    if Base.X > 0.5 then Result.X := Cells.W else Result.X := Cells.Z
  else
    if Base.X > 0.1 then Result.X := Cells.Y else Result.X := Cells.X;
  Result.Y := Base.Y;
end;

procedure GeometryMatches(Shape: TShapeNode; Expected: TMesh;
  const Context: string; CheckUV: Boolean);
var Geo: TIndexedFaceSetNode; C: TCoordinateNode; N: TNormalNode;
    UV: TTextureCoordinateNode; Vert: TMeshVertexArray; Idx: TMeshIndexArray;
    I: Integer; Actual3: TVector3; Actual2: TVector2;
begin
  Check(Shape <> nil, Context+' missing shape');
  Check(Shape.Geometry is TIndexedFaceSetNode, Context+' missing IFS');
  Geo := TIndexedFaceSetNode(Shape.Geometry);
  C := TCoordinateNode(Geo.Coord); N := TNormalNode(Geo.Normal);
  Vert := Expected.Vertices; Idx := Expected.Indices;
  Check(C.FdPoint.Count = Length(Vert), Context+' vertex count');
  Check(N.FdVector.Count = Length(Vert), Context+' normal count');
  Check(Geo.FdCoordIndex.Count = (Length(Idx) div 3)*4, Context+' index count');
  for I := 0 to High(Vert) do
  begin
    Actual3 := C.FdPoint.Items[I];
    Check(CompareMem(@Actual3, @Vert[I].Position, SizeOf(TVector3)),
      Context+' position '+IntToStr(I));
    Actual3 := N.FdVector.Items[I];
    Check(CompareMem(@Actual3, @Vert[I].Normal, SizeOf(TVector3)),
      Context+' normal '+IntToStr(I));
  end;
  for I := 0 to High(Idx) do
    Check(Geo.FdCoordIndex.Items[I div 3*4 + I mod 3] = LongInt(Idx[I]), Context+' index');
  if CheckUV then
  begin
    UV := TTextureCoordinateNode(Geo.TexCoord);
    Check(UV.FdPoint.Count = Length(Vert), Context+' UV count');
    for I := 0 to High(Vert) do
    begin
      Actual2 := UV.FdPoint.Items[I];
      Check(CompareMem(@Actual2, @Vert[I].UV, SizeOf(TVector2)), Context+' UV');
    end;
  end;
end;

function NamedShape(G: TGroupNode; const Name: string): TShapeNode;
var I: Integer;
begin
  Result := nil;
  for I := 0 to G.FdChildren.Count-1 do
    if (G.FdChildren[I] is TShapeNode) and (G.FdChildren[I].X3DName = Name) then
      Exit(TShapeNode(G.FdChildren[I]));
end;

procedure ExerciseScene(Node: TAbstractChildNode; Field: TSFVec4f;
  Head: TShapeNode; const LegacyHeads: array of TMesh; ExpectedTriangles: Integer);
var Scene: TCastleScene; Root: TX3DRootNode; Before: QWord;
    Base, Now: TCollector; Geo: TIndexedFaceSetNode; Attr: TFloatVertexAttributeNode;
    BaseUV, ActualUV: TVector2; Cells, CurrentCells: TVector4; V: TMeshVertexArray;
    Shapes: TShapeList; ShapeCount, I, P, Cycle: Integer;
begin
  Check(Field <> nil, 'phase field missing');
  Check(not Field.InternalSnapshotDependency, 'phase is snapshot dependency');
  Geo := TIndexedFaceSetNode(Head.Geometry);
  Check(Geo.FdAttrib.Count = 1, 'unexpected signal attributes');
  Attr := TFloatVertexAttributeNode(Geo.FdAttrib[0]);
  Check(Attr.NameField = 'signalBaseUV', 'baseUV attribute name');
  Check(Attr.NumComponents = 4, 'UV and exact node id');
  for P := 0 to 2 do
  begin
    GeometryMatches(Head, LegacyHeads[P], 'legacy phase '+IntToStr(P), False);
    Cells := TrafficSignalCells(P); V := LegacyHeads[P].Vertices;
    Check(Attr.FdValue.Count = Length(V)*4, 'attribute size');
    for I := 0 to High(V) do
    begin
      BaseUV := Vector2(Attr.FdValue.Items[I*4], Attr.FdValue.Items[I*4+1]);
      ActualUV := ShaderUV(BaseUV, Cells);
      Check(SameSingle(ActualUV.X, V[I].UV.X), 'U differs from legacy phase');
      Check(SameSingle(ActualUV.Y, V[I].UV.Y), 'V differs from legacy phase');
    end;
  end;

  Scene := TCastleScene.Create(nil); Base := TCollector.Create; Now := TCollector.Create;
  try
    Root := TX3DRootNode.Create; Root.AddChildren(Node); Scene.Load(Root, True);
    Base.Capture(Scene);
    Check(Length(Base.Data) = ExpectedTriangles, 'native triangle count');
    Shapes := Scene.Shapes.TraverseList(True, True, False); ShapeCount := Shapes.Count;
    Before := Scene.InternalSnapshotRevision;
    for Cycle := 0 to 29 do
    begin
      P := Cycle mod 3; Cells := TrafficSignalCells(P); Field.Send(Cells);
      Check(Scene.InternalSnapshotRevision = Before, 'phase invalidates snapshot');
      CurrentCells := Field.Value;
      Check(CompareMem(@CurrentCells, @Cells, SizeOf(TVector4)), 'uniform value');
      Check(Scene.Shapes.TraverseList(True, True, False) = Shapes, 'shape list replaced');
      Check(Shapes.Count = ShapeCount, 'active shape count changed');
      Now.Capture(Scene);
      Check(Length(Now.Data) = Length(Base.Data), 'native triangle count changed');
      if Length(Base.Data) > 0 then
        Check(CompareMem(@Base.Data[0], @Now.Data[0], Length(Base.Data)*SizeOf(TNativeTriangle)),
          'native positions/normals/material payload changed');
    end;
    GeometryMatches(Head, LegacyHeads[0], 'unchanged source geometry', True);
  finally Now.Free; Base.Free; Scene.Free end;
end;

procedure TestInstance;
var Atlas: TAccessoryAtlas; Node: TGroupNode; Field: TSFVec4f;
    Legacy: array[0..2] of TMesh; Pole, Caps: TMesh; Cells: TVector4;
    P: Integer;
begin
  Atlas := TAccessoryAtlas.Create; Pole := nil; Caps := nil;
  for P := 0 to 2 do Legacy[P] := nil;
  try
    Node := TGroupNode(BuildTrafficSignalNode(Atlas, Field));
    Check(Node.FdChildren.Count = 3, 'instance: poles, caps, ONE head');
    Pole := TPOIBuilderExt.BuildTrafficSignalPoleMesh;
    Caps := TPOIBuilderExt.BuildTrafficSignalBoxCapsMesh;
    GeometryMatches(TShapeNode(Node.FdChildren[0]), Pole, 'pole', False);
    GeometryMatches(TShapeNode(Node.FdChildren[1]), Caps, 'caps', False);
    for P := 0 to 2 do
    begin
      Cells := TrafficSignalCells(P);
      Legacy[P] := TPOIBuilderExt.BuildTrafficSignalBoxSidesMeshXZ(Cells.X, Cells.Y, Cells.Z, Cells.W);
    end;
    ExerciseScene(Node, Field, TShapeNode(Node.FdChildren[2]), Legacy,
      Pole.TriangleCount + Caps.TriangleCount + Legacy[0].TriangleCount);
  finally
    for P := 0 to 2 do Legacy[P].Free;
    Pole.Free; Caps.Free; Atlas.Free;
  end;
end;

procedure TestCachedBatch;
const Kx = 0.731;
var M, Loaded: TTileModel; Cache: TMemoryStream; Atlas: TAccessoryAtlas;
    Node: TGroupNode; Field: TSFVec4f; Count, I, P: Integer;
    Legacy: array[0..2] of TMesh; Plain, Pole, Caps, Template, Steel, Struts: TMesh;
    Seg:TTileRoadSeg; Keys:TFloatVertexAttributeNode; U:TVector4;
    Poi: TTilePOIRec; At: TVector3; Cells: TVector4; SignalShape: TShapeNode;
begin
  M := TTileModel.Create; Loaded := nil; Cache := TMemoryStream.Create;
  Atlas := TAccessoryAtlas.Create; Plain := TMesh.Create('expected plain');
  Steel := TMesh.Create('expected steel');
  Pole := nil; Caps := nil;
  for P := 0 to 2 do Legacy[P] := TMesh.Create('expected legacy phase');
  try
    M.AddPOI(pkxTrafficSignal, Vector3(0, 0, 0), 0);
    M.AddPOI(pkxTrafficSignal, Vector3(13.5, 2.2, -9.3), Pi*0.75);
    M.AddPOI(pkxTrafficSignal, Vector3(-30, 1.1, 17), -Pi*0.5);
    M.AddPOI(pkxBench, Vector3(8.3, 0.1, 6.4), Pi*0.3);
    M.AddPOI(pkxHydrant, Vector3(-2.1, 4.5, 19), -Pi*0.1);
    { Existing tile files contain POI records, not animated head graph nodes.
      Exercise that same load -> runtime assembly path without regeneration. }
    TTileX3D.SaveStream(Cache, M); Cache.Position := 0;
    Loaded := TTileX3D.LoadStream(Cache);
    Check(Loaded.POICount = M.POICount, 'cached POI count');
    Seg:=Default(TTileRoadSeg); Seg.X0:=-22; Seg.Width:=7;
    Seg.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_SIGNAL_B;
    Seg.Traffic.NodeB:=Int64($1234ABCDEF);
    Loaded.AddRoadSeg(Seg);
    Node := TGroupNode(BuildPoiBatchNode(Loaded, Kx, Atlas, Field, Count));
    Check(Count = M.POICount, 'batch instance count');
    Check(Node.FdChildren.Count = 3, 'one plain, one metal and one signal batch');
    SignalShape := NamedShape(Node, 'OsmPoiSignalBatch');
    Keys:=TFloatVertexAttributeNode(TIndexedFaceSetNode(SignalShape.Geometry).FdAttrib[0]);
    Check((Keys.FdValue.Items[2]=$ABCDF0) and (Keys.FdValue.Items[3]=$1234),'exact 48-bit signal key');
    Check(Keys.FdValue.Items[Keys.FdValue.Count-2]=0,'unrelated signal in same draw');
    RequestSignalPriority(Seg.Traffic.NodeB,SignalGreenX,SignalGreenZ);
    SyncTrafficSignalPriority(Field);
    U:=TSFVec4f(TEffectNode(Field.ParentNode).Field('signalKeys')).Value;
    Check((U.X=$ABCDF0) and (U.Y=$1234) and (U.Z=0),'shader receives mapped node');
    ResetSignalPriority;
    SyncTrafficSignalPriority(Field);
    Pole := TPOIBuilderExt.BuildTrafficSignalPoleMesh;
    Caps := TPOIBuilderExt.BuildTrafficSignalBoxCapsMesh; Pole.AppendMesh(Caps);
    for I := 0 to Loaded.POICount-1 do
    begin
      Poi := Loaded.POIs[I]; At := Vector3(Poi.Position.X*Kx, Poi.Position.Y, Poi.Position.Z);
      if Poi.Kind = pkxTrafficSignal then
      begin
        TPOIBuilderExt.AppendInstance(Plain, Pole, At, Poi.Rotation);
        for P := 0 to 2 do
        begin
          Cells := TrafficSignalCells(P);
          Template := TPOIBuilderExt.BuildTrafficSignalBoxSidesMeshXZ(Cells.X, Cells.Y, Cells.Z, Cells.W);
          try TPOIBuilderExt.AppendInstance(Legacy[P], Template, At, Poi.Rotation)
          finally Template.Free end;
        end;
      end else if Poi.Kind = pkxBench then
      begin
        { Timber and steel share the instance transform but use different materials. }
        Template := TMesh.Create('seat');
        Struts := TMesh.Create('supports');
        try
          TPOIBuilderExt.AppendBench(Template, TVector3.Zero, Struts);
          TPOIBuilderExt.AppendInstance(Plain, Template, At, Poi.Rotation);
          TPOIBuilderExt.AppendInstance(Steel, Struts, At, Poi.Rotation);
        finally Struts.Free; Template.Free end;
      end else
      begin
        Template := TPOIBuilderExt.BuildKindMesh(Poi.Kind);
        try TPOIBuilderExt.AppendInstance(Plain, Template, At, Poi.Rotation)
        finally Template.Free end;
      end;
    end;
    GeometryMatches(NamedShape(Node, 'OsmPoiBatch'), Plain, 'cached other POI / poles / caps', False);
    GeometryMatches(NamedShape(Node, 'OsmStreetLampBatch'), Steel, 'bench supports', False);
    ExerciseScene(Node, Field, SignalShape, Legacy,
      Plain.TriangleCount + Steel.TriangleCount + Legacy[0].TriangleCount);
  finally
    for P := 0 to 2 do Legacy[P].Free;
    Pole.Free; Caps.Free; Plain.Free; Steel.Free; Atlas.Free; Cache.Free; Loaded.Free; M.Free;
  end;
end;

procedure TestClock;
const ExpectedPrimary: array[0..2] of Integer = (2, 1, 0);
      ExpectedCross: array[0..2] of Integer = (0, 0, 2);
      Durations: array[0..2] of Single = (5, 1.5, 5);
var Phase, P, Cycle: Integer; Elapsed: Single; Cells: TVector4;
begin
  Phase := 0; Elapsed := 0;
  for Cycle := 0 to 29 do
  begin
    P := Cycle mod 3; Check(Phase = P, 'phase order'); Cells := TrafficSignalCells(P);
    Check(SameSingle(Cells.X, TAccessoryAtlas.CellUMin(ExpectedCross[P])), 'cross min');
    Check(SameSingle(Cells.Y, TAccessoryAtlas.CellUMax(ExpectedCross[P])), 'cross max');
    Check(SameSingle(Cells.Z, TAccessoryAtlas.CellUMin(ExpectedPrimary[P])), 'main min');
    Check(SameSingle(Cells.W, TAccessoryAtlas.CellUMax(ExpectedPrimary[P])), 'main max');
    Check(not AdvanceTrafficSignalCycle(Phase, Elapsed, Durations[P]-0.125), 'early switch');
    Check(AdvanceTrafficSignalCycle(Phase, Elapsed, 0.125), 'boundary not switched');
    Check(Elapsed = 0, 'legacy reset semantics');
  end;
  Check(AdvanceTrafficSignalCycle(Phase, Elapsed, 50), 'long-frame switch');
  Check((Phase = 1) and (Elapsed = 0), 'long-frame semantics changed');
end;

procedure TestLocalCycle;
const Node=Int64(12345678901);
var A,B:TVector3; Rev:QWord; Cells:TVector4;
begin
  A:=Vector3(0,0,1);B:=Vector3(1,0,0);
  ResetSignalPriority;
  AdvanceWorldTrafficSignals(6.7);
  Check(TrafficSignalAllows(B,Node),'initial cross traffic');
  RequestSignalPriority(Node,SignalGreenZ,WorldTrafficSignalPhase);
  Rev:=SignalPriorityRevision;
  RequestSignalPriority(Node,SignalGreenZ,WorldTrafficSignalPhase);
  Check(SignalPriorityRevision=Rev,'hold resends uniforms');
  Check(LocalSignalPhase(Node,0)=SignalAmberX,'cross amber');
  Check(TrafficSignalAllows(B,Node+1),'other junction disturbed');
  Check(not TrafficSignalAllows(A,Node) and not TrafficSignalAllows(B,Node),'amber entry');
  AdvanceWorldTrafficSignals(1.51);
  Cells:=TrafficSignalCells(LocalSignalPhase(Node,0));
  Check((Cells.X=Cells.Z) and (Cells.X=TAccessoryAtlas.CellUMin(Ord(asTrafficRed))),'both red');
  RequestSignalPriority(Node,SignalGreenZ,WorldTrafficSignalPhase);
  AdvanceWorldTrafficSignals(1.21);
  Check(TrafficSignalAllows(A,Node) and not TrafficSignalAllows(B,Node),'rider green');
  RequestSignalPriority(Node+1,SignalGreenX,WorldTrafficSignalPhase);
  Check(TrafficSignalAllows(B,Node+1) and not TrafficSignalAllows(A,Node+1),'independent second');
  RequestSignalPriority(Node,SignalGreenX,WorldTrafficSignalPhase);
  Check(TrafficSignalAllows(A,Node),'do not switch under rider');
  AdvanceWorldTrafficSignals(1.0);
  Check(LocalSignalPhase(Node,0)=SignalAmberZ,'retiring priority clears');
  AdvanceWorldTrafficSignals(1.6);AdvanceWorldTrafficSignals(1.3);
  Check(PriorityNode(0)=0,'resume shared clock');
  ResetSignalPriority;
end;

procedure TestRealSwitchStillInvalidates;
var Scene: TCastleScene; Root: TX3DRootNode; Switch: TSwitchNode;
    Shape: TShapeNode; I: Integer; Before: QWord;
begin
  Scene := TCastleScene.Create(nil);
  try
    Root := TX3DRootNode.Create; Switch := TSwitchNode.Create;
    for I := 0 to 1 do
    begin
      Shape := TShapeNode.Create; Shape.Geometry := TBoxNode.Create;
      Switch.FdChildren.Add(Shape);
    end;
    Switch.WhichChoice := 0; Root.AddChildren(Switch); Scene.Load(Root, True);
    Before := Scene.InternalSnapshotRevision; Switch.FdWhichChoice.Send(1);
    Check(Scene.InternalSnapshotRevision > Before, 'real Switch invalidation lost');
  finally Scene.Free end;
end;

begin
  RenderTrafficSignalsActive := True;
  TestClock; TestInstance; TestCachedBatch; TestLocalCycle; TestRealSwitchStillInvalidates;
  Writeln('PASS: ', Checks, ' checks; exact three-phase UV, clock, cached POI assembly,');
  Writeln('immutable native triangles/materials, chNone phase updates, real Switch invalidation.');
end.

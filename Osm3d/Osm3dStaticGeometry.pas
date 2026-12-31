unit Osm3dStaticGeometry;

{$mode objfpc}{$H+}

interface

uses Generics.Collections, CastleVectors, X3DFields, X3DNodes;

type
  TStaticVec3Array = specialize TArray<TVector3>;
  TStaticVec2Array = specialize TArray<TVector2>;
  TStaticFloatArray = specialize TArray<Single>;
  TStaticIndexArray = specialize TArray<LongInt>;

  { Hold references to numeric storage only, never scene or GPU objects.
    Capture during the shared-node detachment walk. After the unique graph
    has been destroyed a tile worker can release the last references. }
  TStaticTileStorage = class
  private
    type
      TBlock = record
        XYZ:TStaticVec3Array;
        UV:TStaticVec2Array;
        Attr:TStaticFloatArray;
        Index:TStaticIndexArray;
      end;
    var
      FBlocks:array of TBlock;
      FCount:Integer;
      FBytes:QWord;
    function Reserve(const Bytes:QWord):Boolean;
  public
    procedure Capture(const Node:TX3DNode);
    property Bytes:QWord read FBytes;
  end;

  { Main thread only. Pinning each branch prevents root destruction
    from recursively freeing the entire tile in a single frame.
    Only the numeric storage is passed to the assembler afterwards. }
  TStaticTileRetirement = class
  private
    FBranches:array of TX3DNode;
    FCount,FNext:Integer;
    FStorage:TStaticTileStorage;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Capture(const Node:TX3DNode);
    { Returns True when all branches have been released. A zero budget
      drains everything during shutdown. TakeStorage is valid after True. }
    function Drain(const Seconds:Double):Boolean;
    function TakeStorage:TStaticTileStorage;
  end;

{ Populate fields of NEW, unpublished nodes without event dispatch or the
  geometric growth used by SetValue/Send. Never use on a mounted scene. }
procedure AssignStaticField(Field: TMFVec3f; const Values: array of TVector3); overload;
procedure AssignStaticField(Field: TMFVec2f; const Values: array of TVector2); overload;
procedure AssignStaticField(Field: TMFFloat; const Values: array of Single); overload;
procedure AssignStaticField(Field: TMFInt32; const Values: array of LongInt); overload;

{ Transfer private numeric buffers to new, unpublished nodes. }
procedure ConsumeStaticField(Field: TMFVec3f; var Values: TStaticVec3Array); overload;
procedure ConsumeStaticField(Field: TMFVec2f; var Values: TStaticVec2Array); overload;
procedure ConsumeStaticField(Field: TMFFloat; var Values: TStaticFloatArray); overload;
procedure ConsumeStaticField(Field: TMFInt32; var Values: TStaticIndexArray); overload;

{ Call on a completed, private tile graph before Scene.Load publishes it.
  Material selection must already be final: lit geometry needs CGE normals. }
procedure CompactTileGeometry(Root: TX3DNode);

{ Render-only meshes with a standard Normal node. Other engines/targets
  continue to receive a separate FloatVertexAttribute stream. }
function StaticNormalAliasAvailable:Boolean;inline;
procedure SetStaticNormalAlias(Geo:TIndexedFaceSetNode;const Name:string);

implementation

uses CastleInternalGeometryArrays, CastleTimeUtils;

constructor TStaticTileRetirement.Create;
begin
  inherited Create;
  FStorage:=TStaticTileStorage.Create;
end;

destructor TStaticTileRetirement.Destroy;
begin
  Drain(0);
  FStorage.Free;
  inherited;
end;

procedure TStaticTileRetirement.Capture(const Node:TX3DNode);
begin
  { The caller frees roots explicitly. Hold only reference-counted children,
    in parent-first traversal order. Never pin a cache-owned shared node. }
  if (Node is TAbstractShapeNode) or
     ((Node is TAbstractGroupingNode) and not (Node is TX3DRootNode)) then begin
    if FCount=Length(FBranches) then SetLength(FBranches,64+FCount*2);
    Node.KeepExistingBegin;
    FBranches[FCount]:=Node;
    Inc(FCount);
  end else FStorage.Capture(Node);
end;

function TStaticTileRetirement.Drain(const Seconds:Double):Boolean;
var Started:TTimerResult; Node:TX3DNode;
begin
  if Seconds>0 then Started:=Timer;
  while FNext<FCount do begin
    Node:=FBranches[FNext];
    FBranches[FNext]:=nil;
    Inc(FNext);
    Node.KeepExistingEnd;
    Node.FreeIfUnused;
    if (Seconds>0) and (Started.ElapsedTime>=Seconds) then Break;
  end;
  Result:=FNext=FCount;
end;

function TStaticTileRetirement.TakeStorage:TStaticTileStorage;
begin
  Assert(FNext=FCount);
  Result:=FStorage;
  FStorage:=nil;
end;

function TStaticTileStorage.Reserve(const Bytes:QWord):Boolean;
const
  {$ifdef ANDROID} Limit=96*1024*1024; {$else} Limit=512*1024*1024; {$endif}
begin
  Result:=(Bytes>=128*1024) and (Bytes<=Limit-FBytes);
  if not Result then Exit;
  if FCount=Length(FBlocks) then SetLength(FBlocks,32+2*FCount);
  Inc(FCount);
  Inc(FBytes,Bytes);
end;

procedure TStaticTileStorage.Capture(const Node:TX3DNode);
  procedure Indices(const Field:TMFInt32);
  begin
    with Field.Items do
      if not Assigned(OnNotify) and Reserve(QWord(Capacity)*SizeOf(LongInt)) then
        FBlocks[FCount-1].Index:=InternalStaticArray;
  end;
  procedure Vectors(const Field:TMFVec3f);
  begin
    with Field.Items do
      if not Assigned(OnNotify) and Reserve(QWord(Capacity)*SizeOf(TVector3)) then
        FBlocks[FCount-1].XYZ:=InternalStaticArray;
  end;
begin
  { InternalStaticArray shares the FPC dynamic array and prevents an
    unnecessary element move on list destruction. Never copy a stream
    with notification handlers, or allocate a buffer for an implicit field. }
  if Node is TIndexedFaceSetNode then Indices(TIndexedFaceSetNode(Node).FdCoordIndex)
  else if Node is TIndexedTriangleSetNode then Indices(TIndexedTriangleSetNode(Node).FdIndex)
  else if Node is TCoordinateNode then Vectors(TCoordinateNode(Node).FdPoint)
  else if Node is TNormalNode then Vectors(TNormalNode(Node).FdVector)
  else if Node is TTextureCoordinateNode then begin
    with TTextureCoordinateNode(Node).FdPoint.Items do
      if not Assigned(OnNotify) and Reserve(QWord(Capacity)*SizeOf(TVector2)) then
        FBlocks[FCount-1].UV:=InternalStaticArray;
  end else if Node is TFloatVertexAttributeNode then begin
    with TFloatVertexAttributeNode(Node).FdValue.Items do
      if not Assigned(OnNotify) and Reserve(QWord(Capacity)*SizeOf(Single)) then
        FBlocks[FCount-1].Attr:=InternalStaticArray;
  end;
end;

function StaticNormalAliasAvailable:Boolean;
begin
  {$if defined(WINDOWS) and declared(CastleNormalAttributeKey)}
  Result:=True;
  {$else}
  Result:=False;
  {$endif}
end;

procedure SetStaticNormalAlias(Geo:TIndexedFaceSetNode;const Name:string);
begin
  {$if defined(WINDOWS) and declared(CastleNormalAttributeKey)}
  Geo.MetadataString[CastleNormalAttributeKey]:=Name;
  {$endif}
end;

procedure AssignStaticField(Field: TMFVec3f; const Values: array of TVector3);
begin
  Field.Items.Capacity := Length(Values);
  Field.Items.Count := Length(Values);
  if Length(Values) <> 0 then Move(Values[0], Field.Items.L^, Length(Values)*SizeOf(TVector3));
end;

procedure AssignStaticField(Field: TMFVec2f; const Values: array of TVector2);
begin
  Field.Items.Capacity := Length(Values);
  Field.Items.Count := Length(Values);
  if Length(Values) <> 0 then Move(Values[0], Field.Items.L^, Length(Values)*SizeOf(TVector2));
end;

procedure AssignStaticField(Field: TMFFloat; const Values: array of Single);
begin
  Field.Items.Capacity := Length(Values);
  Field.Items.Count := Length(Values);
  if Length(Values) <> 0 then Move(Values[0], Field.Items.L^, Length(Values)*SizeOf(Single));
end;

procedure AssignStaticField(Field: TMFInt32; const Values: array of LongInt);
begin
  Field.Items.Capacity := Length(Values);
  Field.Items.Count := Length(Values);
  if Length(Values) <> 0 then Move(Values[0], Field.Items.L^, Length(Values)*SizeOf(LongInt));
end;

procedure ConsumeStaticField(Field: TMFVec3f; var Values: TStaticVec3Array);
begin
  if Field.Items.InternalAdoptArray(Values) then Exit;
  AssignStaticField(Field, Values);
  Values := nil;
end;

procedure ConsumeStaticField(Field: TMFVec2f; var Values: TStaticVec2Array);
begin
  if Field.Items.InternalAdoptArray(Values) then Exit;
  AssignStaticField(Field, Values);
  Values := nil;
end;

procedure ConsumeStaticField(Field: TMFFloat; var Values: TStaticFloatArray);
begin
  if Field.Items.InternalAdoptArray(Values) then Exit;
  AssignStaticField(Field, Values);
  Values := nil;
end;

procedure ConsumeStaticField(Field: TMFInt32; var Values: TStaticIndexArray);
begin
  if Field.Items.InternalAdoptArray(Values) then Exit;
  AssignStaticField(Field, Values);
  Values := nil;
end;

type
  TGeometryCompactor = class
    procedure Visit(Node: TX3DNode);
  end;

procedure TGeometryCompactor.Visit(Node: TX3DNode);
var
  Shape: TShapeNode;
  Geo: TIndexedFaceSetNode;
  Attr: TFloatVertexAttributeNode;
  I: Integer;
  CustomUV: Boolean;
begin
  if Node is TShapeNode then
  begin
    Shape := TShapeNode(Node);
    if (Shape.Geometry is TIndexedFaceSetNode) and
       (Shape.Appearance is TAppearanceNode) and
       (TAppearanceNode(Shape.Appearance).Material is TUnlitMaterialNode) then
    begin
      Geo := TIndexedFaceSetNode(Shape.Geometry);
      CustomUV := False;
      for I := 0 to Geo.FdAttrib.Count - 1 do
        if Geo.FdAttrib[I] is TFloatVertexAttributeNode then
        begin
          Attr := TFloatVertexAttributeNode(Geo.FdAttrib[I]);
          CustomUV := CustomUV or (Attr.NameField = 'groundUV') or
            (Attr.NameField = 'bldUV') or (Attr.NameField = 'fncUV') or
            (Attr.NameField = 'pltUV');
        end;
      { Keep standard normals even on unlit shapes: CGE otherwise generates
        face normals and expands indexed geometry into a triangle soup.
        Only the unused standard UV stream may be removed here. }
      if CustomUV then Geo.TexCoord := nil;
    end;
  end;

  { Generics.Collections.SetCapacity is not a no-op on an exact-size
    shared array. Calling it after a prepared mesh was attached could
    copy every vertex and index again on the render thread. }
  if Node is TCoordinateNode then
    with TCoordinateNode(Node).FdPoint.Items do begin if Capacity>Count then Capacity:=Count end
  else if Node is TNormalNode then
    with TNormalNode(Node).FdVector.Items do begin if Capacity>Count then Capacity:=Count end
  else if Node is TTextureCoordinateNode then
    with TTextureCoordinateNode(Node).FdPoint.Items do begin if Capacity>Count then Capacity:=Count end
  else if Node is TFloatVertexAttributeNode then
    with TFloatVertexAttributeNode(Node).FdValue.Items do begin if Capacity>Count then Capacity:=Count end
  else if Node is TIndexedFaceSetNode then
    with TIndexedFaceSetNode(Node) do
    begin
      with FdCoordIndex.Items do if Capacity>Count then Capacity:=Count;
      with FdNormalIndex.Items do if Capacity>Count then Capacity:=Count;
      with FdTexCoordIndex.Items do if Capacity>Count then Capacity:=Count;
      with FdColorIndex.Items do if Capacity>Count then Capacity:=Count;
    end;
end;

procedure CompactTileGeometry(Root: TX3DNode);
var C: TGeometryCompactor;
begin
  if Root = nil then Exit;
  C := TGeometryCompactor.Create;
  try
    { Do not visit shared appearances or LOD aliases. The caller owns this
      newly built shape and its geometry; all material choices are final. }
    C.Visit(Root);
    if (Root is TShapeNode) and (TShapeNode(Root).Geometry <> nil) then
      TShapeNode(Root).Geometry.EnumerateNodes(@C.Visit, False);
  finally C.Free end;
end;

end.

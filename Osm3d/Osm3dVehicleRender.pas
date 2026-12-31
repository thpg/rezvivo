unit Osm3dVehicleRender;
{$mode objfpc}{$H+}
interface
uses CastleVectors,X3DNodes,Osm3dVehicleData,Osm3dVehicleRig,Osm3dParkedLod;
type
  { The authored scene graph is parsed once. Each render scene owns a private
    template, shared by its instances; no file is opened when a car spawns. }
  TVehicleCatalogue=class
  private
    FRoot:TGroupNode;
    FParkedRigs:array[0..VEHICLE_PASSENGER_COUNT-1] of TGroupNode;
    FTemplates:array[0..VEHICLE_MODEL_COUNT-1]of TGroupNode;
    FParked:TParkedMeshes;
    FRigs:array[0..VEHICLE_MODEL_COUNT-1]of TVehicleRigDefinition;
  public
    constructor Create;
    destructor Destroy;override;
    function Template(ModelId,ColorId:LongWord;Dynamic:Boolean=False):TGroupNode;
    function ParkedShell(ModelId:LongWord):TShapeNode;
    function Rig(ModelId:LongWord):TVehicleRigDefinition;
  end;
  { Created, stepped and adopted on the scene thread. A detached batch
    can be prepared while another thread processes the numerical terrain. }
  TVehicleBatchBuilder=class
    function Advance(BudgetSeconds:Double):Boolean;virtual;abstract;
    function Take(const Source:TTileVehicles;Scale:Single):TAbstractChildNode;virtual;abstract;
  end;
  TVehicleBatchBuilders=array of TVehicleBatchBuilder;
function NewVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TVehicleBatchBuilder;
function AcquireVehicleCatalogue:TVehicleCatalogue;
procedure ReleaseVehicleCatalogue(var Catalogue:TVehicleCatalogue);
function BuildVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TAbstractChildNode;
function VehicleRotation(const Car:TTileVehicle):TVector4;
implementation
uses SysUtils,Math,Generics.Collections,CastleTimeUtils,X3DLoad,Osm3dVehicleMaterial,Osm3dParkedContact,Osm3dVehicleDetail,Osm3dParkedPrototype;
var SharedCatalogue:TVehicleCatalogue;SharedUsers:Integer;CatalogueLock:TRTLCriticalSection;
function AcquireVehicleCatalogue:TVehicleCatalogue;
begin
  EnterCriticalSection(CatalogueLock);
  try
    if SharedCatalogue=nil then SharedCatalogue:=TVehicleCatalogue.Create;
    Inc(SharedUsers);Result:=SharedCatalogue;
  finally LeaveCriticalSection(CatalogueLock)end;
end;
procedure ReleaseVehicleCatalogue(var Catalogue:TVehicleCatalogue);
begin
  if Catalogue=nil then Exit;
  EnterCriticalSection(CatalogueLock);
  try
    Catalogue:=nil;Dec(SharedUsers);
    if SharedUsers=0 then FreeAndNil(SharedCatalogue);
  finally LeaveCriticalSection(CatalogueLock)end;
end;
constructor TVehicleCatalogue.Create;
var I:Integer;
begin
  inherited Create;FRoot:=TGroupNode.Create;FRoot.KeepExistingBegin;
  LoadParkedMeshes(FParked);
  for I:=0 to VEHICLE_MODEL_COUNT-1 do begin
    FTemplates[I]:=TGroupNode.Create;FRoot.AddChildren(FTemplates[I]);
    { Preserve original winding, tangents, UV channels, glass and wheel
      subtrees. Flattening triangles by smoothed normals corrupts some of
      the authored service-vehicle faces and is unnecessary for instances. }
    FTemplates[I].AddChildren(LoadNode(VehicleAsset(I)));
    FRigs[I]:=ReadVehicleRig(ChangeFileExt(VehicleAsset(I),'.wheels.json'));
  end;
  for I:=0 to High(FParkedRigs) do begin
    FParkedRigs[I]:=StaticPassengerRig(FTemplates[I]);
    if FParkedRigs[I]<>nil then FRoot.AddChildren(FParkedRigs[I]);
  end;
end;
destructor TVehicleCatalogue.Destroy;
begin
  if FRoot<>nil then begin FRoot.KeepExistingEnd;FRoot.FreeIfUnused end;
  inherited;
end;
function TVehicleCatalogue.Template(ModelId,ColorId:LongWord;Dynamic:Boolean):TGroupNode;
begin
  { Every node, including materials, carries a CGE Scene pointer. Copy once
    per scene, then USE-share inside that scene. GPU textures are URL-cached.
    Colour is an inherited numerical group effect, never another mesh. }
  if not Dynamic and (ModelId<VEHICLE_PASSENGER_COUNT) and
    (FParkedRigs[ModelId]<>nil) then
    Result:=FParkedRigs[ModelId].DeepCopy as TGroupNode
  else
    Result:=FTemplates[ModelId mod VEHICLE_MODEL_COUNT].DeepCopy as TGroupNode;
  AttachVehicleDetail(Result,ModelId mod VEHICLE_MODEL_COUNT,Dynamic);
  PrepareVehicleMaterials(Result,Dynamic,(ModelId mod VEHICLE_MODEL_COUNT)<VEHICLE_PASSENGER_COUNT);
end;
function TVehicleCatalogue.ParkedShell(ModelId:LongWord):TShapeNode;
begin
  if ModelId>=VEHICLE_PASSENGER_COUNT then Exit(nil);
  Result:=BuildParkedShell(FParked[ModelId]);
end;
function TVehicleCatalogue.Rig(ModelId:LongWord):TVehicleRigDefinition;
begin Result:=FRigs[ModelId mod VEHICLE_MODEL_COUNT] end;
function VehicleRotation(const Car:TTileVehicle):TVector4;
var CX,SX,CY,SY,CZ,SZ,X,Y,Z,W,L:Single;
begin
  SinCos(Car.Pitch*0.5,SX,CX);SinCos(Car.Yaw*0.5,SY,CY);SinCos(Car.Roll*0.5,SZ,CZ);
  X:=CY*SX*CZ+SY*CX*SZ;Y:=SY*CX*CZ-CY*SX*SZ;
  Z:=CY*CX*SZ-SY*SX*CZ;W:=CY*CX*CZ+SY*SX*SZ;
  L:=Sqrt(X*X+Y*Y+Z*Z);if L<1e-6 then Result:=Vector4(0,1,0,0)
  else Result:=Vector4(X/L,Y/L,Z/L,2*ArcTan2(L,W));
end;
type
  TParkedCellKey = packed record
    X, Y, Z: Integer;
  end;
  TParkedCell = record
    Lo, Hi: TVector3;
    Level: TLODNode;
    Detail: TGroupNode;
    Distant: TTransformNode;
    Shade: TParkingShade;
  end;
  TParkedIndex = specialize TDictionary<TParkedCellKey, Integer>;

  TParkedBatchBuilder=class(TVehicleBatchBuilder)
  private
    Cars:TTileVehicles;
    EastScale:Single;
    NextCar,NextCell:Integer;
    Catalogue:TVehicleCatalogue;
    Details:array[0..VEHICLE_MODEL_COUNT-1] of TGroupNode;
    Shells:array[0..VEHICLE_MODEL_COUNT-1] of TShapeNode;
    Index:TParkedIndex;
    Cells:array of TParkedCell;
    G:TGroupNode;
  public
    constructor Create(const Source:TTileVehicles;Scale:Single);
    destructor Destroy;override;
    function Advance(BudgetSeconds:Double):Boolean;override;
    function Take(const Source:TTileVehicles;Scale:Single):TAbstractChildNode;override;
  end;

constructor TParkedBatchBuilder.Create(const Source:TTileVehicles;Scale:Single);
begin
  inherited Create;
  Cars:=Source;
  EastScale:=Scale;
end;

destructor TParkedBatchBuilder.Destroy;
begin
  Index.Free;
  G.Free;
  ReleaseVehicleCatalogue(Catalogue);
  inherited;
end;

function TParkedBatchBuilder.Advance(BudgetSeconds:Double):Boolean;
const
  ParkedCellWidth = 36.0;
  ParkedCellHeight = 12.0;
var
  Started:TTimerResult;
  Tone:TEffectNode;
  Parent:TGroupNode;
  X, Proxy: TTransformNode;
  Car: TTileVehicle;
  I, M, Color, CellIndex: Integer;
  Center: TVector3;

  function CellFor(const P: TVector3): Integer;
  var
    Key: TParkedCellKey;
  begin
    Key.X := Floor(P.X / ParkedCellWidth);
    Key.Y := Floor(P.Y / ParkedCellHeight);
    Key.Z := Floor(P.Z / ParkedCellWidth);
    if not Index.TryGetValue(Key,Result) then
    begin
      Result := Index.Count;
      Index.Add(Key,Result);
      with Cells[Result] do
      begin
        Lo := P;
        Hi := P;
        Level := TLODNode.Create;
        G.AddChildren(Level);
        { Ray tracing and vehicle queries use only the detailed branch.
          The distant branch has no second set of parked model identities. }
        Detail := TGroupNode.Create;
        Level.AddChildren(Detail);
        Distant := TTransformNode.Create;
        Level.AddChildren(Distant);
        Distant.MetadataBoolean['castle.occlusionWholeObject'] := True;
        Distant.MetadataString['castle.occlusionCategory'] := 'parked_vehicle';
      end;
    end else
      with Cells[Result] do
      begin
        Lo := Vector3(Min(Lo.X,P.X),Min(Lo.Y,P.Y),Min(Lo.Z,P.Z));
        Hi := Vector3(Max(Hi.X,P.X),Max(Hi.Y,P.Y),Max(Hi.Z,P.Z));
      end;
  end;

begin
  if Length(Cars)=0 then Exit(True);
  if BudgetSeconds>0 then Started:=Timer;
  if G=nil then begin
    Catalogue:=AcquireVehicleCatalogue;
    G:=TGroupNode.Create;
    Index:=TParkedIndex.Create;
    SetLength(Cells,Length(Cars));
  end;
  { A template deep copy is indivisible. Check the clock before the
    next placement, even when the previous placement opened a new model. }
  while NextCar<Length(Cars) do begin
    if (BudgetSeconds>0) and (TimerSeconds(Timer,Started)>=BudgetSeconds) then Exit(False);
    I:=NextCar;Inc(NextCar);
    Car:=Cars[I];
    if Car.ModelId>=VEHICLE_MODEL_COUNT then Continue;
    M := Car.ModelId;
    Color := Car.ColorId mod VEHICLE_COLOR_COUNT;
    Car.Position.X := Car.Position.X*EastScale;
    Parent := G;
    if Details[M]=nil then
    begin
      Details[M] := Catalogue.Template(M,Color);
      Shells[M] := Catalogue.ParkedShell(M);
    end;
    if Shells[M]<>nil then
    begin
      CellIndex := CellFor(Car.Position);
      Parent := Cells[CellIndex].Detail;
      Cells[CellIndex].Shade.Add(Car,Catalogue.Rig(M));
    end;
    X := TTransformNode.Create;
    Parent.AddChildren(X);
    X.Translation := Car.Position;
    X.Rotation := VehicleRotation(Car);
    X.MetadataBoolean['castle.occlusionWholeObject'] := True;
    X.MetadataBoolean['castle.occlusionWholeObjectCluster'] := True;
    X.MetadataString['castle.occlusionCategory'] := 'parked_vehicle';
    X.MetadataInteger['rezvivo.parkedModel'] := M+1;
    X.MetadataInteger['rezvivo.parkedColor'] := Color;
    Tone := CreateVehicleToneEffect(Color,Car.Seed);
    X.AddChildren(Tone);
    X.AddChildren(Details[M]);
    if Shells[M]<>nil then
    begin
      { A single shell per model in the tile. The rigid batcher streams
        only the transform and the tone, with one occlusion query per
        visible cell instead of a separate query per distant car. }
      Proxy := TTransformNode.Create;
      Cells[CellIndex].Distant.AddChildren(Proxy);
      Proxy.Translation := X.Translation;
      Proxy.Rotation := X.Rotation;
      Proxy.AddChildren(Tone);
      Proxy.AddChildren(Shells[M]);
    end;
  end;
  while NextCell<Index.Count do begin
    if (BudgetSeconds>0) and (TimerSeconds(Timer,Started)>=BudgetSeconds) then Exit(False);
    with Cells[NextCell] do begin
      Detail.AddChildren(Shade.MakeShape);
      Center:=(Lo+Hi)*0.5;
      Level.FdCenter.Send(Center+Vector3(0,0.75,0));
      Level.FdRange.Send([ParkedDetailDistance+(Hi-Center).Length]);
    end;
    Inc(NextCell);
  end;
  Result:=True;
end;

function TParkedBatchBuilder.Take(const Source:TTileVehicles;Scale:Single):TAbstractChildNode;
begin
  { The same immutable placement array must still belong to this tile.
    If the scale changed, the caller falls back to the synchronous path. }
  if (Pointer(Cars)<>Pointer(Source)) or (Length(Cars)<>Length(Source)) or
    (EastScale<>Scale) then Exit(nil);
  Advance(0);
  Result:=G;G:=nil;Cars:=nil;
end;

function NewVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TVehicleBatchBuilder;
begin
  Result:=TParkedBatchBuilder.Create(Cars,EastScale);
end;

function BuildVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TAbstractChildNode;
var Builder:TVehicleBatchBuilder;
begin
  if Length(Cars)=0 then Exit(nil);
  Builder:=NewVehicleBatch(Cars,EastScale);
  try Result:=Builder.Take(Cars,EastScale) finally Builder.Free end;
end;
initialization
  InitCriticalSection(CatalogueLock);
finalization
  DoneCriticalSection(CatalogueLock);
end.

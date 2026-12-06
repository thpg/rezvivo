unit Osm3dVehicleRender;
{$mode objfpc}{$H+}
interface
uses CastleVectors,X3DNodes,Osm3dVehicleData,Osm3dVehicleRig;
type
  { The authored scene graph is parsed once. Each render scene owns a private
    template, shared by its instances; no file is opened when a car spawns. }
  TVehicleCatalogue=class
  private
    FRoot:TGroupNode;
    FTemplates:array[0..VEHICLE_MODEL_COUNT-1]of TGroupNode;
    FRigs:array[0..VEHICLE_MODEL_COUNT-1]of TVehicleRigDefinition;
  public
    constructor Create;
    destructor Destroy;override;
    function Template(ModelId,ColorId:LongWord;Dynamic:Boolean=False):TGroupNode;
    function Rig(ModelId:LongWord):TVehicleRigDefinition;
  end;
function AcquireVehicleCatalogue:TVehicleCatalogue;
procedure ReleaseVehicleCatalogue(var Catalogue:TVehicleCatalogue);
function BuildVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TAbstractChildNode;
function VehicleRotation(const Car:TTileVehicle):TVector4;
implementation
uses SysUtils,Math,X3DLoad,Osm3dVehicleMaterial;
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
  for I:=0 to VEHICLE_MODEL_COUNT-1 do begin
    FTemplates[I]:=TGroupNode.Create;FRoot.AddChildren(FTemplates[I]);
    { Preserve original winding, tangents, UV channels, glass and wheel
      subtrees. Flattening triangles by smoothed normals corrupts some of
      the authored service-vehicle faces and is unnecessary for instances. }
    FTemplates[I].AddChildren(LoadNode(VehicleAsset(I)));
    FRigs[I]:=ReadVehicleRig(ChangeFileExt(VehicleAsset(I),'.wheels.json'));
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
  Result:=FTemplates[ModelId mod VEHICLE_MODEL_COUNT].DeepCopy as TGroupNode;
  PrepareVehicleMaterials(Result,Dynamic,(ModelId mod VEHICLE_MODEL_COUNT)<VEHICLE_PASSENGER_COUNT);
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
function BuildVehicleBatch(const Cars:TTileVehicles;EastScale:Single):TAbstractChildNode;
var Catalogue:TVehicleCatalogue;Templates:array[0..VEHICLE_MODEL_COUNT-1]of TGroupNode;
  Tones:array[0..VEHICLE_COLOR_COUNT-1]of TEffectNode;
  I,M:Integer;Car:TTileVehicle;G:TGroupNode;X:TTransformNode;
begin
  Result:=nil;if Length(Cars)=0 then Exit;Catalogue:=AcquireVehicleCatalogue;G:=nil;
  FillChar(Templates,SizeOf(Templates),0);
  FillChar(Tones,SizeOf(Tones),0);
  try
    G:=TGroupNode.Create;
    for I:=0 to High(Cars)do begin
      Car:=Cars[I];if Car.ModelId>=VEHICLE_MODEL_COUNT then Continue;
      M:=Car.ModelId;Car.Position.X:=Car.Position.X*EastScale;
      X:=TTransformNode.Create;X.Translation:=Car.Position;X.Rotation:=VehicleRotation(Car);
      { One parked vehicle is one visibility object, even though its shared
        model contains many independent wheel/body/glass/light meshes. }
      X.MetadataBoolean['castle.occlusionWholeObject']:=True;
      X.MetadataBoolean['castle.occlusionWholeObjectCluster']:=True;
      X.MetadataString['castle.occlusionCategory']:='parked_vehicle';
      X.MetadataInteger['rezvivo.parkedModel']:=M+1;
      X.MetadataInteger['rezvivo.parkedColor']:=Car.ColorId mod VEHICLE_COLOR_COUNT;
      G.AddChildren(X);
      if Tones[Car.ColorId mod VEHICLE_COLOR_COUNT]=nil then
        Tones[Car.ColorId mod VEHICLE_COLOR_COUNT]:=CreateVehicleToneEffect(Car.ColorId);
      X.AddChildren(Tones[Car.ColorId mod VEHICLE_COLOR_COUNT]);
      { Parking lots store transforms rather than full copies of every car's
        vertices, retaining individual bounds for frustum culling. }
      if Templates[M]=nil then Templates[M]:=Catalogue.Template(M,Car.ColorId);
      X.AddChildren(Templates[M]);
    end;
    Result:=G;G:=nil;
  finally G.Free;ReleaseVehicleCatalogue(Catalogue)end;
end;
initialization
  InitCriticalSection(CatalogueLock);
finalization
  DoneCriticalSection(CatalogueLock);
end.

unit GameRiderWardrobe;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses Classes, SysUtils, fpjson, RiderTripo, RiderHeadAppearance,
  CastleUIControls, CastleControls, CastleVectors, GameMenuTheme;
const
  WardrobeBuildRevision='wardrobe-v30';
  { The package key names an outfit. Also expire generated user meshes
    on a change of tailoring without changing the address of every pack. }
  WardrobeLocalCut='cut-31';
  WinterFitRevision='winter-fit-1';
  CollarFitRevision='collar-fit-1';
  WardrobeSlots:array[0..4]of string=('top','bottom','outer','feet','head');
type TWardrobePresets=array[0..4]of string;
{ Finite material schemas for loading-time preparation. No user preference
  writes. Outer garments hide tops, so both groups must be represented. }
function WardrobeShaderVariantCount:Integer;
function WardrobeShaderVariant(Index:Integer):TWardrobePresets;
{ Offline asset builder, always uses the current wardrobe generator. }
function GenerateAuthoredWardrobe(const Path:string):string;
function WardrobeSelection(Slot:Integer;RiderIndex:Integer=0):string;
procedure SelectWardrobe(const Slot,Preset:string;RiderIndex:Integer=0);
function WardrobeRiderPath(const BasePath:string;RiderIndex:Integer=0):string;
{ Explicit selections for NPCs; never read or modify the user's outfit. }
function WardrobeRiderPathFor(const BasePath:string;const Presets:array of string;
  BareHands:Boolean=False):string;
function WardrobeHeadwear(RiderIndex:Integer=0):TRiderHeadwear;
procedure WardrobeState(Rider:TTripoRiderScene;Result:TJSONObject;RiderIndex:Integer=0);
type
  TGameWardrobePanel=class(TCastleUserInterface)
  private
    FTitle:TCastleLabel;
    FLabels:array[0..4]of TCastleLabel;
    FChoices:array[0..4]of TMenuButton;
    FPrev,FNext:array[0..4]of TMenuButton;
    FColors:array[0..4]of TMenuButton;
    FOnChange,FOnColorClick:TNotifyEvent;
    procedure Click(Sender:TObject);
    procedure ClickColor(Sender:TObject);
  public
    ProfileIndex:Integer;
    constructor Create(AOwner:TComponent);override;
    procedure Resize;override;
    procedure Refresh;
    procedure SetColor(Slot:Integer;const C:TVector4);
    property OnChange:TNotifyEvent read FOnChange write FOnChange;
    property OnColorClick:TNotifyEvent read FOnColorClick write FOnColorClick;
  end;
implementation
uses Math, SyncObjs, md5, jsonparser, UiTranslations, GameUserData,
  GameRouteLibraryData, GltfCore, AvatarGlbIO, AvatarWardrobe, AvatarWardrobeGeometry, AvatarClothMotion, X3DNodes,
  RiderHair, RiderOcclusion, RiderBodyParameters, RiderBodyMorph, RiderTorsoFit, RiderGarmentState, RiderRuntimeAudit,
  GameWardrobeLod,GameWardrobePrebake,CharacterRestSupport;
const
  SlotTitles:array[0..4]of string=('Top','Bottom','Outer layer','Footwear','Headwear');
  OptionCount:array[0..4]of Integer=(5,5,5,4,4);
  Options:array[0..4,0..4]of string=(
    ('','tshirt','sweatshirt','tank_top','crop_top'),('','trousers','jeans','shorts','short_skirt'),
    ('','jacket','coat','loose_jacket','raincoat'),
    ('','sneakers','boots','loafers',''),('','beanie','cap','bucket',''));
  Titles:array[0..4,0..4]of string=(
    ('Cycling jersey','T-shirt','Sweatshirt','Sleeveless top','Crop top'),
    ('Cycling shorts','Trousers','Jeans','Casual shorts','Short skirt'),
    ('None','Jacket','Coat','Loose jacket','Raincoat'),
    ('Cycling shoes','Sneakers','Boots','Loafers',''),
    ('Use head editor','Beanie','Baseball cap','Bucket hat',''));
var BuildLock:TCriticalSection;

function WardrobeShaderVariantCount:Integer;
begin Result:=OptionCount[0]+OptionCount[2]-1 end;

function WardrobeShaderVariant(Index:Integer):TWardrobePresets;
var I,N:Integer;
begin
  if(Index<0)or(Index>=WardrobeShaderVariantCount)then
    raise EArgumentOutOfRangeException.Create('Wardrobe shader variant');
  for I:=0 to High(Result)do Result[I]:='';
  if Index=0 then Exit;
  N:=Index;
  if Index<OptionCount[0]then Result[0]:=Options[0,Index]
  else begin N:=Index-OptionCount[0]+1;Result[2]:=Options[2,N]end;
  for I:=1 to High(Result)do
    if I<>2 then Result[I]:=Options[I,1+(N-1)mod(OptionCount[I]-1)];
  { Head-cloth from the ordinary head editor is another material schema. }
  if Result[2]<>''then Result[4]:='';
end;

function OptionIndex(Slot:Integer;const Preset:string):Integer;
begin
  for Result:=0 to OptionCount[Slot]-1 do if Options[Slot,Result]=Preset then Exit;
  Result:=-1;
end;
function WardrobeSelection(Slot:Integer;RiderIndex:Integer):string;
begin
  Result:=RiderPreference('avatar_clothing_'+WardrobeSlots[Slot],'',RiderIndex);
  if OptionIndex(Slot,Result)<0 then Result:='';
end;
procedure SelectWardrobe(const Slot,Preset:string;RiderIndex:Integer);
var I:Integer;
begin
  for I:=0 to High(WardrobeSlots)do if Slot=WardrobeSlots[I]then begin
    if OptionIndex(I,Preset)<0 then raise EArgumentException.Create('Unknown clothing preset for '+Slot);
    SetRiderPreference('avatar_clothing_'+Slot,Preset,RiderIndex);Exit;
  end;
  raise EArgumentException.Create('Unknown clothing slot: '+Slot);
end;
function WardrobeHeadwear(RiderIndex:Integer):TRiderHeadwear;
begin
  if WardrobeSelection(4,RiderIndex)<>''then Result:=rhwNone
  else Result:=ParseHeadwear(RiderPreference('rider_headwear','helmet',RiderIndex));
end;

function WardrobeRiderPath(const BasePath:string;RiderIndex:Integer):string;
var Presets:array[0..4]of string;I:Integer;
begin
  for I:=0 to High(Presets)do Presets[I]:=WardrobeSelection(I,RiderIndex);
  Result:=WardrobeRiderPathFor(BasePath,Presets);
end;

function WardrobeRiderPathFor(const BasePath:string;const Presets:array of string;
  BareHands:Boolean):string;
var O:TJSONObject;A:TJSONArray;I:Integer;Preset,Key,Dir:string;Info:TSearchRec;
    WinterFit:Boolean;
begin
  Result:=BasePath;O:=TJSONObject.Create;WinterFit:=False;
  try
    A:=TJSONArray.Create;O.Add('items',A);
    for I:=0 to High(WardrobeSlots)do begin
      Preset:='';if I<=High(Presets)then Preset:=Presets[I];
      if (Preset='beanie') or (Preset='jacket') or (Preset='boots') then WinterFit:=True;
      if Preset<>''then A.Add(TJSONObject.Create(['slot',WardrobeSlots[I],'preset',Preset]));
    end;
    if((A.Count=0)and not BareHands)or(BasePath='')then Exit;
    if BareHands then O.Add('bareHands',True);
    O.Add('base',BasePath);Key:=WardrobeBuildRevision+'|'+WardrobeLocalCut+'|'+O.AsJSON;
    { Unchanged outfits can keep their cached meshes. Boots also bring
      updated distance meshes for the tucked jeans. }
    if WinterFit then Key:=Key+'|'+WinterFitRevision;
    if BareHands then Key:=Key+'|'+BarePalmRevision
    else if (Length(Presets)>0) and (Presets[0]<>'') and
            ((Length(Presets)<=2) or (Presets[2]='')) then
      Key:=Key+'|'+CollarFitRevision;
    if FindFirst(BasePath,faAnyFile,Info)=0 then begin
      Key:=Key+'|'+IntToStr(Info.Time)+'|'+IntToStr(Info.Size);FindClose(Info);
    end;
    Dir:=UserDataDir+'wardrobe'+PathDelim;ForceDirectories(Dir);
    Result:=Dir+'wardrobe-'+MD5Print(MD5String(Key))+'.wardrobe';
    if not FileExists(Result)then WriteAccountJSON(Result,O);
  finally O.Free end;
end;

function PrepareWardrobeCore(const Path:string;AllowBundled:Boolean):string;
var Doc:TGlbDoc;O,Item,P:TJSONObject;Items,Existing:TJSONArray;I:Integer;Temp:string;
  HasOuter,HasTop:Boolean;Footwear:string;
begin
  Result:=Path;
  if not SameText(ExtractFileExt(Path),'.wardrobe')then Exit;
  Result:=ChangeFileExt(Path,'.glb');
  if FileExists(Result)then Exit;
  BuildLock.Enter;
  try
    if FileExists(Result)then Exit;
    Temp:=Result+'.'+IntToHex(GetProcessID,8)+'.tmp';
    O:=ReadAccountJSON(Path);Doc:=TGlbDoc.Create;
    try
      if AllowBundled and RestorePrebakedWardrobe(O,WardrobeBuildRevision,Temp) then begin
        if not RenameFile(Temp,Result) and not FileExists(Result) then
          raise EWriteError.Create('Cannot store prepared clothing');
        Exit;
      end;
      if(O=nil)or not Doc.LoadFromFile(O.Get('base',''))then raise EReadError.Create('Cannot load clothing base');
      Existing:=WardrobeItems(Doc);
      for I:=0 to CountOf(Existing)-1 do begin
        P:=TJSONObject.Create(['action','update','id',ObjAt(Existing,I).Get('id',''),'enabled',False]);
        try ChangeWardrobe(Doc,P) finally P.Free end;
      end;
      Items:=ArrOf(O,'items');
      HasOuter:=False;HasTop:=False;Footwear:='';
      for I:=0 to CountOf(Items)-1 do begin
        Item:=ObjAt(Items,I);
        if Item.Get('slot','')='outer'then HasOuter:=True;
        if Item.Get('slot','')='top'then HasTop:=True;
        if Item.Get('slot','')='feet'then Footwear:=Item.Get('preset','');
      end;
      for I:=0 to CountOf(Items)-1 do begin
        Item:=ObjAt(Items,I);
        { The jacket replaces the top. Keep its selection in the profile,
          without generating a second, entirely hidden garment underneath. }
        if HasOuter and(Item.Get('slot','')='top')then Continue;
        P:=TJSONObject.Create(['action','add','preset',Item.Get('preset','')]);
        if Item.Get('slot','')='bottom'then P.Add('footwear',Footwear);
        try ChangeWardrobe(Doc,P) finally P.Free end;
      end;
      { Ordinary pedestrians have bare hands, not skin-coloured cycling
        gloves. Keep this explicit in the cached definition; the user's
        cycling wardrobe retains its original equipment by default. }
      if O.Get('bareHands',False)then begin
        P:=TJSONObject.Create(['action','options','bareHands',True]);
        try ChangeWardrobe(Doc,P) finally P.Free end;
      end else if HasTop and not HasOuter then
        FitGlovedTop(Doc);
      AttachWardrobeLod(Doc);
      Doc.SaveToFile(Temp);
      if not RenameFile(Temp,Result) and not FileExists(Result) then
        raise EWriteError.Create('Cannot store clothing cache');
    finally
      Doc.Free;O.Free;
      if FileExists(Temp) then DeleteFile(Temp);
    end;
  finally BuildLock.Leave end;
end;

function PrepareWardrobe(const Path:string):string;
begin Result:=PrepareWardrobeCore(Path,True) end;

function GenerateAuthoredWardrobe(const Path:string):string;
begin Result:=PrepareWardrobeCore(Path,False) end;

type
  TWardrobeTint=record
    Material:TPhysicalMaterialNode;
    Name:string;
    Original:TVector3;
    RelativeTone:Single;
    Slot:Integer;
    Enabled:Boolean;
  end;
  TWardrobeSimulation=class
    Motion:TClothSimulationState;
    TintEnabled:array of Boolean;
  end;
  TWardrobeAppearance=class(TRiderAppearanceAddon)
    function SupportsGpuLocomotion:Boolean;override;
    function ExportDetachedMotion(State:TObject;out Value:TVector4):Boolean;override;
    procedure ImportDetachedMotion(State:TObject;const Value:TVector4);override;
  public
    Motion:TAvatarClothMotion;
    procedure CaptureSimulation(var State:TObject);override;
    procedure RestoreSimulation(const State:TObject);override;
  public
    Rider:TTripoRiderScene;
    SeatFirst,SeatCount,LegFirst,LegCount:Integer;
    Cover:TForearmCover;
    Tints:array of TWardrobeTint;
    procedure BindColors(Doc:TGlbDoc);
    procedure ApplyColor(Slot:Integer;const Color:TVector3;Enabled:Boolean);
    procedure ClothColorChanged(Slot:TClothSlot;const Color:TVector3;Enabled:Boolean);override;
    procedure HeadwearColorChanged(const Color:TVector3;Enabled:Boolean);override;
    procedure RefreshBody;override;
    procedure ColorState(O:TJSONObject);
    function DisplayTopColor(out Color:TVector3):Boolean;override;
    function DisplayBottomColor(out Color:TVector3):Boolean;override;
    destructor Destroy;override;
    procedure Update(Dt,Speed:Single);override;
  end;
procedure TWardrobeAppearance.CaptureSimulation(var State:TObject);
var S:TWardrobeSimulation;I:Integer;
begin
  if State=nil then State:=TWardrobeSimulation.Create;
  if not(State is TWardrobeSimulation)then raise EInvalidOperation.Create('Invalid wardrobe state');
  S:=TWardrobeSimulation(State);Motion.CaptureSimulation(S.Motion);
  SetLength(S.TintEnabled,Length(Tints));
  for I:=0 to High(Tints)do S.TintEnabled[I]:=Tints[I].Enabled;
end;
procedure TWardrobeAppearance.RestoreSimulation(const State:TObject);
var S:TWardrobeSimulation;I:Integer;
begin
  if not(State is TWardrobeSimulation)then raise EInvalidOperation.Create('Invalid wardrobe state');
  S:=TWardrobeSimulation(State);
  if Length(S.TintEnabled)<>Length(Tints)then raise EInvalidOperation.Create('Wardrobe tint definition changed');
  Motion.RestoreSimulation(S.Motion);
  { Numeric material colours are restored by the render packet. Keep the
    controller flags in the same actor snapshot as the cloth simulation. }
  for I:=0 to High(Tints)do Tints[I].Enabled:=S.TintEnabled[I];
end;

function TWardrobeAppearance.SupportsGpuLocomotion:Boolean;
begin Result:=(Motion<>nil)and not Motion.UsesHemPhysics end;
function TWardrobeAppearance.ExportDetachedMotion(State:TObject;out Value:TVector4):Boolean;
var S:TWardrobeSimulation;
begin
  Value:=TVector4.Zero;
  Result:=SupportsGpuLocomotion and(State is TWardrobeSimulation);
  if not Result then Exit;
  S:=TWardrobeSimulation(State);
  Value:=Vector4(S.Motion.Time,S.Motion.Drive,S.Motion.Velocity,S.Motion.LastSpeed);
end;
procedure TWardrobeAppearance.ImportDetachedMotion(State:TObject;const Value:TVector4);
var S:TWardrobeSimulation;
begin
  if not(State is TWardrobeSimulation)then raise EInvalidOperation.Create('Invalid wardrobe state');
  S:=TWardrobeSimulation(State);
  S.Motion.Time:=Value.X;S.Motion.Drive:=Value.Y;
  S.Motion.Velocity:=Value.Z;S.Motion.LastSpeed:=Value.W;
end;
destructor TWardrobeAppearance.Destroy;
begin Motion.Free;inherited end;
procedure TWardrobeAppearance.RefreshBody;
begin
  if Motion<>nil then Motion.RefreshSurfaceBindings;
  BindRestSupport(Rider.Rig,SeatFirst,SeatCount,LegFirst,LegCount,Cover);
end;
procedure TWardrobeAppearance.Update(Dt,Speed:Single);
var World:TMatrix4;Wind,A,B:TVector3;Query:TRiderJointQuery;
  I:Integer;Side:string;Valid:Boolean;Fat,Muscle,Lean,Build:Single;
  Stamp:TCharacterCpuStamp;
begin
  BeginCharacterCpu(Stamp);
  if Motion.UsesHemPhysics then begin
    World:=Rider.AppearanceWorldTransform;
    Wind:=RiderWindWorld;
    if Assigned(RiderWindSampler)then Wind:=RiderWindSampler(World.MultPoint(Vector3(0,1,0)));
    Motion.SetFrame(Rider.Scene.Transform,World,Wind);
    Query:=Rider.OcclusionJointQuery;if not Assigned(Query)then Query:=@Rider.PosedJointParent;
    Motion.SkinQuery:=Rider.ClothingSkinQuery;
    RiderBodyShapeWeights(Rider.BodyParameters,Fat,Muscle,Lean);
    Build:=EnsureRange(1+0.18*Max(0,Fat)+0.09*Max(0,Muscle),0.88,1.27);
    for I:=0 to 3 do begin
      if I mod 2=0 then Side:='R_'else Side:='L_';
      A:=TVector3.Zero;B:=TVector3.Zero;
      if I<2 then Valid:=Query(Side+'Thigh',A)and Query(Side+'Calf',B)
      else Valid:=Query(Side+'Calf',A)and Query(Side+'Foot',B);
      Motion.SetLegContact(I,A,B,Valid,Build);
    end;
  end;
  EndCharacterCpu(ccWardrobeContacts,Stamp);
  Motion.Update(Dt,Speed,Rider.Scene.Translation);
end;

procedure TWardrobeAppearance.BindColors(Doc:TGlbDoc);
var Items,Materials:TJSONArray;Item:TJSONObject;I,J,Slot,N:Integer;
  Mat:TPhysicalMaterialNode;App:TAppearanceNode;Name:string;Reference,Lum:Single;
begin
  Items:=WardrobeItems(Doc);
  for I:=0 to CountOf(Items)-1 do begin
    Item:=ObjAt(Items,I);
    if not Item.Get('enabled',False)then Continue;
    Slot:=0;
    while(Slot<=High(WardrobeSlots))and(WardrobeSlots[Slot]<>Item.Get('slot',''))do Inc(Slot);
    if Slot>High(WardrobeSlots)then Continue;
    if Item.Get('preset','')='beanie' then KnitCap:=True;
    Materials:=ArrOf(Item,'tintMaterials');
    if Materials=nil then Materials:=ArrOf(Item,'materials');
    Reference:=0;
    for J:=0 to CountOf(Materials)-1 do begin
      Name:=ObjAt(ArrOf(Doc.Root,'materials'),Materials.Integers[J]).Get('name','');
      { CGE preserves the glTF material name on its Appearance node. }
      App:=Rider.Scene.RootNode.FindNode(TAppearanceNode,Name,[fnNilOnMissing])as TAppearanceNode;
      if(App=nil)or not(App.Material is TPhysicalMaterialNode)then Continue;
      Mat:=TPhysicalMaterialNode(App.Material);
      Lum:=0.2126*Mat.BaseColor.X+0.7152*Mat.BaseColor.Y+0.0722*Mat.BaseColor.Z;
      if Reference=0 then Reference:=Max(0.00001,Lum);
      N:=Length(Tints);SetLength(Tints,N+1);
      Tints[N].Material:=Mat;Tints[N].Original:=Mat.BaseColor;
      Tints[N].Name:=Name;
      Tints[N].Slot:=Slot;Tints[N].RelativeTone:=Lum/Reference;
    end;
  end;
end;

procedure TWardrobeAppearance.ApplyColor(Slot:Integer;const Color:TVector3;Enabled:Boolean);
var I:Integer;
begin
  { Only material uniforms change. Do not regenerate clothing, textures or
    shader programs on a palette click. Soles, buttons and trim keep theirs. }
  for I:=0 to High(Tints)do if Tints[I].Slot=Slot then begin
    Tints[I].Enabled:=Enabled;
    if Enabled then Tints[I].Material.BaseColor:=Color*Tints[I].RelativeTone
    else Tints[I].Material.BaseColor:=Tints[I].Original;
  end;
end;
procedure TWardrobeAppearance.ClothColorChanged(Slot:TClothSlot;
  const Color:TVector3;Enabled:Boolean);
begin
  case Slot of
    csJersey:begin ApplyColor(0,Color,Enabled);ApplyColor(2,Color,Enabled) end;
    csShorts:ApplyColor(1,Color,Enabled);
    csBoots:ApplyColor(3,Color,Enabled);
  end;
end;
procedure TWardrobeAppearance.HeadwearColorChanged(const Color:TVector3;Enabled:Boolean);
begin ApplyColor(4,Color,Enabled) end;
function TWardrobeAppearance.DisplayBottomColor(out Color:TVector3):Boolean;
var I:Integer;
begin
 for I:=0 to High(Tints)do if Tints[I].Slot=1 then begin Color:=Tints[I].Material.BaseColor;Exit(True)end;
 Result:=False;
end;
function TWardrobeAppearance.DisplayTopColor(out Color:TVector3):Boolean;
var I,Slot:Integer;
begin
  { Enabled outer clothing covers the top. Read the actual live material,
    including an undyed preset's native colour. No mesh/texture rebuilding. }
  for Slot:=2 downto 0 do if Slot<>1 then
    for I:=0 to High(Tints)do if Tints[I].Slot=Slot then begin
      Color:=Tints[I].Material.BaseColor;Exit(True);
    end;
  Color:=TVector3.Zero;Result:=False;
end;

procedure TWardrobeAppearance.ColorState(O:TJSONObject);
var A:TJSONArray;I:Integer;C:TVector3;
begin
  A:=TJSONArray.Create;O.Add('colors',A);
  for I:=0 to High(Tints)do begin
    C:=Tints[I].Material.BaseColor;
    A.Add(TJSONObject.Create(['slot',WardrobeSlots[Tints[I].Slot],
      'material',Tints[I].Name,'enabled',Tints[I].Enabled,
      'color',TJSONArray.Create([C.X,C.Y,C.Z])]));
  end;
end;

procedure BindGarmentBodies(Rider:TTripoRiderScene;Doc:TGlbDoc;Appearance:TWardrobeAppearance);
var Meshes,Nodes,Items,Prims,Origins,Maps,BaseMeshes:TJSONArray;Item,Prim,Attrs:TJSONObject;
  M,I,J,N,K,C,First,Count,Skin,TopKind,PrimitiveTopKind,SkirtPanel:Integer;UsesSkin,FitSurface,Outerwear,Bottom:Boolean;Source,Garment:TShapeNode;
  TopScale:Single;Preset:string;Panel:TClothingPanel;Bare:Boolean;
  RawMap:TWardrobeFloats;SourceMap,AnatomicalTemplate:TRiderMorphVectors;
begin
  if Rider.BodyMorph=nil then Exit;
  Meshes:=ArrOf(Doc.Root,'meshes');Nodes:=ArrOf(Doc.Root,'nodes');
  Items:=WardrobeItems(Doc);Skin:=Doc.MainSkinIndex;First:=0;TopScale:=WardrobeBindScale(Doc);
  { A wardrobe can contain both cuts. Only the active accessor decides
    whether the existing standing correction is present. }
  BaseMeshes:=ArrOf(WardrobeData(Doc),'baseMeshes');
  for I:=0 to CountOf(BaseMeshes)-1 do begin
    Item:=ObjAt(BaseMeshes,I);
    K:=IntOf(Item,'standingNeckPosition',-1);
    if K<0 then Continue;
    M:=IntOf(Item,'mesh',-1);
    if (M<0) or (M>=CountOf(Meshes)) then Continue;
    Prim:=ObjAt(ArrOf(ObjAt(Meshes,M),'primitives'),0);
    if IntOf(ObjOf(Prim,'attributes'),'POSITION',-1)=K then
      Rider.BodyMorph.BindStandingNeck;
  end;
  { Match the rig loader's mesh/primitive order. Clothing follows the same
    sex, build and weight morph as its donor without rebuilding a GLB. }
  for M:=0 to CountOf(Meshes)-1 do begin
    UsesSkin:=False;
    for I:=0 to CountOf(Nodes)-1 do
      if(IntOf(ObjAt(Nodes,I),'mesh',-1)=M)and(IntOf(ObjAt(Nodes,I),'skin',-1)=Skin)then UsesSkin:=True;
    if not UsesSkin then Continue;
    Origins:=nil;Maps:=nil;FitSurface:=False;Outerwear:=False;TopKind:=0;
    Bottom:=False;SkirtPanel:=-1;Preset:='';
    for I:=0 to CountOf(Items)-1 do begin
      Item:=ObjAt(Items,I);N:=Item.Get('node',-1);
      if IntOf(ObjAt(Nodes,N),'mesh',-1)=M then begin
        Origins:=ArrOf(Item,'sourceShapes');
        Maps:=ArrOf(Item,'sourceMaps');
        Outerwear:=Item.Get('slot','')='outer';
        Bottom:=Item.Get('slot','')='bottom';SkirtPanel:=Item.Get('skirtPrimitive',-1);
        FitSurface:=Outerwear or(Item.Get('preset','')='jeans')or Item.Get('surfaceFit',False);
        Preset:=Item.Get('preset','');
        if Outerwear then Appearance.Cover:=fcOuterwear
        else if (Preset='sweatshirt') and (Appearance.Cover=fcSkin) then
          Appearance.Cover:=fcSweatshirt;
        if Preset='tank_top'then TopKind:=1 else if Preset='crop_top'then TopKind:=2
        else if Preset='tshirt'then TopKind:=3 else if Preset='sweatshirt'then TopKind:=4;
      end;
    end;
    Prims:=ArrOf(ObjAt(Meshes,M),'primitives');
    for J:=0 to CountOf(Prims)-1 do begin
      Prim:=ObjAt(Prims,J);Attrs:=ObjOf(Prim,'attributes');
      if(Attrs=nil)or(Attrs.Find('JOINTS_0')=nil)then Continue;
      Count:=IntOf(ObjAt(ArrOf(Doc.Root,'accessors'),IntOf(Attrs,'POSITION',-1)),'count',0);
      { Use the main sewn panel, or the fitted lining under a free hem. }
      if Bottom and (J<>SkirtPanel) then begin
        Bare:=(ObjOf(Prim,'extras')<>nil) and ObjOf(Prim,'extras').Get('wardrobeBareBody',False);
        if Bare and (Count>Appearance.LegCount) then begin
          Appearance.LegFirst:=First;Appearance.LegCount:=Count;
        end else if not Bare and (Count>Appearance.SeatCount) then begin
          Appearance.SeatFirst:=First;Appearance.SeatCount:=Count;
        end;
      end;
      if(J<CountOf(Origins))and(Origins.Strings[J]<>'')then begin
        SourceMap:=nil;
        if(J<CountOf(Maps))and(Maps.Integers[J]>=0)then begin
          RawMap:=WardrobeReadAcc(Doc,Maps.Integers[J],C);
          if C<>3 then raise EReadError.Create('Invalid garment source map');
          SetLength(SourceMap,Length(RawMap)div 3);
          for K:=0 to High(SourceMap)do SourceMap[K]:=Vector3(RawMap[K*3],RawMap[K*3+1],RawMap[K*3+2]);
        end;
        Source:=Rider.Scene.RootNode.FindNode(TShapeNode,Origins.Strings[J],[fnNilOnMissing])as TShapeNode;
        Garment:=Rider.Scene.RootNode.FindNode(TShapeNode,
          ObjAt(Meshes,M).Get('name','')+'_Primitive'+IntToStr(J),[fnNilOnMissing])as TShapeNode;
        if(Source<>nil)and(Garment<>nil)and
          (Source.Geometry is TAbstractComposedGeometryNode)and(Garment.Geometry is TAbstractComposedGeometryNode)then
          Rider.BodyMorph.BindGarment(TAbstractComposedGeometryNode(Source.Geometry),
            TAbstractComposedGeometryNode(Garment.Geometry),First,Rider.Rig,SourceMap);
      end else if FitSurface then begin
        Garment:=Rider.Scene.RootNode.FindNode(TShapeNode,
          ObjAt(Meshes,M).Get('name','')+'_Primitive'+IntToStr(J),[fnNilOnMissing])as TShapeNode;
        if(Garment<>nil)and(Garment.Geometry is TAbstractComposedGeometryNode)then begin
          SourceMap:=nil;
          N:=IntOf(ObjOf(Prim,'extras'),'wardrobeAnatomicalMap',-1);
          if N>=0 then begin
            if AnatomicalTemplate=nil then begin
              RawMap:=WardrobeReadAcc(Doc,IntOf(ObjOf(ObjOf(ObjOf(ObjOf(Doc.Root,'extras'),
                'wardrobeBareBody'),'primitive'),'attributes'),'POSITION',-1),C);
              if C<>3 then raise EReadError.Create('Invalid anatomical wardrobe template');
              SetLength(AnatomicalTemplate,Length(RawMap)div 3);
              for K:=0 to High(AnatomicalTemplate)do
                AnatomicalTemplate[K]:=Vector3(RawMap[K*3],RawMap[K*3+1],RawMap[K*3+2]);
            end;
            RawMap:=WardrobeReadAcc(Doc,N,C);
            if(C<>3)or(Length(RawMap)<>Count*3)then raise EReadError.Create('Invalid anatomical garment map');
            SetLength(SourceMap,Count);
            for K:=0 to High(SourceMap)do SourceMap[K]:=Vector3(RawMap[K*3],RawMap[K*3+1],RawMap[K*3+2]);
          end;
          PrimitiveTopKind:=0;
          Bare:=(ObjOf(Prim,'extras')<>nil)and ObjOf(Prim,'extras').Get('wardrobeBareBody',False);
          Panel:=cpDefault;
          if Outerwear then Panel:=cpOuterwear
          else if Bare and (TopKind>0) then Panel:=cpUpperSkin
          else if not Bare and (Preset='shorts') then Panel:=cpShorts;
          if(ObjOf(Prim,'extras')<>nil)and ObjOf(Prim,'extras').Get('wardrobeAnatomicalFit',False)then
            PrimitiveTopKind:=TopKind;
          Rider.BodyMorph.BindGarmentSurface(TAbstractComposedGeometryNode(Garment.Geometry),First,Rider.Rig,
            (ObjOf(Prim,'extras')<>nil)and(ObjOf(Prim,'extras').Get('wardrobeBareBody',False)or
              ObjOf(Prim,'extras').Get('wardrobeAnatomicalFit',False)),AnatomicalTemplate,SourceMap,
              PrimitiveTopKind,TopScale,Panel);
        end;
      end;
      Inc(First,Count);
    end;
  end;
end;

function CreateWardrobeAppearance(Rider:TTripoRiderScene;const Path:string):TRiderAppearanceAddon;
var A:TWardrobeAppearance;Doc:TGlbDoc;
begin
  Result:=nil;
  if not FileExists(ChangeFileExt(Path,'.wardrobe'))then Exit;
  A:=TWardrobeAppearance.Create;Doc:=TGlbDoc.Create;
  try
    A.Rider:=Rider;
    if not Doc.LoadFromFile(Path)then raise EReadError.Create('Cannot load clothing animation data');
    BindGarmentBodies(Rider,Doc,A);
    A.BindColors(Doc);
    { Keep the full editor mesh solver disabled during gameplay. The small
      hem cage uses the already solved joint query in both animation paths;
      all rendered vertices and final contact remain on the GPU. }
    A.Motion:=TAvatarClothMotion.Create(Rider.Scene.RootNode,Doc,Rider.Rig,False);
    Result:=A;A:=nil;
  finally Doc.Free;A.Free end;
end;
procedure WardrobeState(Rider:TTripoRiderScene;Result:TJSONObject;RiderIndex:Integer);
var O:TJSONObject;I:Integer;
begin
  O:=TJSONObject.Create;Result.Add('clothing',O);
  for I:=0 to High(WardrobeSlots)do O.Add(WardrobeSlots[I],WardrobeSelection(I,RiderIndex));
  if(Rider<>nil)and(Rider.Garment<>nil)then O.Add('garment',WriteRiderGarment(Rider.Garment.Garment));
  if(Rider<>nil)and(Rider.AppearanceAddon is TWardrobeAppearance)then
  begin
    O.Add('surfaces',TWardrobeAppearance(Rider.AppearanceAddon).Motion.SurfaceCount);
    if TWardrobeAppearance(Rider.AppearanceAddon).Motion.UsesHemPhysics then
      O.Add('animation','gpu_skin_hem_physics')else O.Add('animation','gpu_skin_flutter');
    TWardrobeAppearance(Rider.AppearanceAddon).Motion.State(O);
    TWardrobeAppearance(Rider.AppearanceAddon).ColorState(O);
  end;
end;

constructor TGameWardrobePanel.Create(AOwner:TComponent);
const ColorSlots:array[0..4]of Integer=(0,1,0,3,9);
var I:Integer;
begin
  inherited;WidthFraction:=1;
  FTitle:=TMenuLabel.Create(Self);BindUiText(FTitle,'Clothing');FTitle.FontSize:=16;InsertFront(FTitle);
  for I:=0 to High(FLabels)do begin
    FLabels[I]:=TMenuLabel.Create(Self);BindUiText(FLabels[I],SlotTitles[I]);FLabels[I].Color:=MenuMuted;InsertFront(FLabels[I]);
    FChoices[I]:=TMenuButton.Create(Self);FChoices[I].Name:='Clothing_'+WardrobeSlots[I];
    FChoices[I].AutoSize:=False;FChoices[I].AutoIcon:=False;FChoices[I].Tag:=I*2+1;
    FChoices[I].OnClick:=@Click;InsertFront(FChoices[I]);
    FPrev[I]:=TMenuButton.Create(Self);FPrev[I].Name:='ClothingPrev_'+WardrobeSlots[I];
    FPrev[I].Caption:='‹';FPrev[I].AutoSize:=False;FPrev[I].AutoIcon:=False;
    FPrev[I].Tag:=I*2;FPrev[I].OnClick:=@Click;InsertFront(FPrev[I]);
    FNext[I]:=TMenuButton.Create(Self);FNext[I].Name:='ClothingNext_'+WardrobeSlots[I];
    FNext[I].Caption:='›';FNext[I].AutoSize:=False;FNext[I].AutoIcon:=False;
    FNext[I].Tag:=I*2+1;FNext[I].OnClick:=@Click;InsertFront(FNext[I]);
    FColors[I]:=TMenuButton.Create(Self);FColors[I].Name:='ClothingColor_'+WardrobeSlots[I];
    BindUiText(FColors[I],'Color');FColors[I].AutoSize:=False;FColors[I].AutoIcon:=False;
    FColors[I].CustomBackground:=True;FColors[I].Tag:=ColorSlots[I];
    FColors[I].OnClick:=@ClickColor;InsertFront(FColors[I]);
  end;
  Refresh;
end;
procedure TGameWardrobePanel.Refresh;
var I:Integer;
begin
  for I:=0 to High(FLabels)do BindUiText(FChoices[I],Titles[I,OptionIndex(I,WardrobeSelection(I,ProfileIndex))]);
  FColors[0].Enabled:=WardrobeSelection(2,ProfileIndex)='';
  FColors[2].Enabled:=WardrobeSelection(2,ProfileIndex)<>'';
  Resize;
end;
procedure TGameWardrobePanel.SetColor(Slot:Integer;const C:TVector4);
begin
  FColors[Slot].CustomColorNormal:=C;FColors[Slot].CustomColorFocused:=C;
  FColors[Slot].CustomColorPressed:=C;FColors[Slot].CustomTextColorUse:=True;
  if C.X*0.2126+C.Y*0.7152+C.Z*0.0722>0.55 then
    FColors[Slot].CustomTextColor:=Vector4(0.04,0.06,0.08,1)
  else FColors[Slot].CustomTextColor:=Vector4(1,1,1,1);
end;
procedure TGameWardrobePanel.ClickColor(Sender:TObject);
begin if Assigned(FOnColorClick)then FOnColorClick(Sender) end;
procedure TGameWardrobePanel.Resize;
var I:Integer;S,W,Y:Single;
begin
  inherited;if FTitle=nil then Exit;S:=Max(0.65,Min(1,UIScale));W:=EffectiveWidth;
  Height:=338/S;FTitle.Anchor(hpLeft,6);FTitle.Anchor(vpTop,-6/S);FTitle.FontSize:=16/S;
  for I:=0 to High(FLabels)do if FChoices[I]<>nil then begin
    Y:=(34+I*60)/S;FLabels[I].FontSize:=12/S;FLabels[I].Anchor(hpLeft,6);FLabels[I].Anchor(vpTop,-Y);
    FChoices[I].Width:=Max(50,W-148/S);FChoices[I].Height:=32/S;FChoices[I].FontSize:=14/S;
    FChoices[I].Anchor(hpLeft,40/S);FChoices[I].Anchor(vpTop,-(Y+20/S));
    FPrev[I].Width:=30/S;FPrev[I].Height:=32/S;FPrev[I].FontSize:=18/S;
    FPrev[I].Anchor(hpLeft,6/S);FPrev[I].Anchor(vpTop,-(Y+20/S));
    FNext[I].Width:=30/S;FNext[I].Height:=32/S;FNext[I].FontSize:=18/S;
    FNext[I].Anchor(hpRight,-72/S);FNext[I].Anchor(vpTop,-(Y+20/S));
    FColors[I].Width:=60/S;FColors[I].Height:=32/S;FColors[I].FontSize:=12/S;
    FColors[I].Anchor(hpRight,-6/S);FColors[I].Anchor(vpTop,-(Y+20/S));
  end;
end;
procedure TGameWardrobePanel.Click(Sender:TObject);
var Slot,Index:Integer;
begin
  Slot:=TComponent(Sender).Tag div 2;Index:=OptionIndex(Slot,WardrobeSelection(Slot,ProfileIndex));
  if Odd(TComponent(Sender).Tag)then Inc(Index)else Dec(Index);
  Index:=(Index+OptionCount[Slot])mod OptionCount[Slot];
  SelectWardrobe(WardrobeSlots[Slot],Options[Slot,Index],ProfileIndex);Refresh;
  if Assigned(FOnChange)then FOnChange(Self);
end;
initialization
  BuildLock:=TCriticalSection.Create;
  RiderAssetResolver:=@PrepareWardrobe;RiderAppearanceFactory:=@CreateWardrobeAppearance;
finalization
  RiderAssetResolver:=nil;RiderAppearanceFactory:=nil;BuildLock.Free;
end.

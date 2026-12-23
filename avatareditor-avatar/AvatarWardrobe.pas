unit AvatarWardrobe;
{$mode objfpc}{$H+}{$codepage utf8}
interface
uses SysUtils, Classes, Math, fpjson, AvatarGlbIO;
type TWardrobeFloats = array of Single;

function WardrobeReadAcc(Doc:TGlbDoc;Index:Integer;out Components:Integer):TWardrobeFloats;
function WardrobeData(Doc: TGlbDoc; CreateMissing: Boolean = False): TJSONObject;
function WardrobeItems(Doc: TGlbDoc): TJSONArray;
function WardrobeItem(Doc: TGlbDoc; const Id: string): TJSONObject;
{ Finish a generated top whose wearer keeps cycling gloves. }
procedure FitGlovedTop(Doc:TGlbDoc);
procedure ChangeWardrobe(Doc: TGlbDoc; Params: TJSONObject);
function WardrobeColor(const Hex: string): TVec3;
procedure RebuildGarmentNormals(Doc:TGlbDoc;Mesh:TJSONObject);

implementation
uses GltfCore, RiderEquipment, AvatarWardrobeGeometry;
type
  TFloats = TWardrobeFloats;
  TBodyPoint = record
    P: TVec3;
    J, W: array[0..3] of Single;
  end;
  TBodyPoints = array of TBodyPoint;
  TNormalSum = class
    X,Y,Z: Single;
  end;
  TWeldNormals = class(TStringList)
  public
    destructor Destroy; override;
  end;

destructor TWeldNormals.Destroy;
var I: Integer;
begin for I:=0 to Count-1 do Objects[I].Free;inherited end;

function PositionKey(const P:TFloats;Index:Integer):string;
begin
  Result:=IntToStr(Round(P[Index*3]*100000))+','+IntToStr(Round(P[Index*3+1]*100000))+','+
    IntToStr(Round(P[Index*3+2]*100000));
end;

function ObjectChild(O: TJSONObject; const Key: string): TJSONObject;
begin
  Result := ObjOf(O, Key);
  if Result = nil then begin Result := TJSONObject.Create; O.Add(Key, Result) end;
end;

function MaterialColor(const Hex: string): TVec3;
  function Linear(C: Double): Double;
  begin
    if C<=0.04045 then Result:=C/12.92 else Result:=Power((C+0.055)/1.055,2.4);
  end;
begin
  Result:=WardrobeColor(Hex);
  Result:=V3(Linear(Result.X),Linear(Result.Y),Linear(Result.Z));
end;

function ArrayChild(O: TJSONObject; const Key: string): TJSONArray;
begin
  Result := ArrOf(O, Key);
  if Result = nil then begin Result := TJSONArray.Create; O.Add(Key, Result) end;
end;

procedure Put(O: TJSONObject; const Key: string; V: TJSONData);
begin O.Delete(Key); O.Add(Key, V) end;

function WardrobeData(Doc: TGlbDoc; CreateMissing: Boolean): TJSONObject;
begin
  Result := nil;
  if (Doc = nil) or (Doc.Root = nil) then Exit;
  if CreateMissing then begin
    Result := ObjectChild(ObjectChild(Doc.Root, 'extras'), 'avatarWardrobe');
    if not HasKey(Result, 'version') then Result.Add('version', 1);
    ArrayChild(Result, 'items');
  end else Result := ObjOf(ObjOf(Doc.Root, 'extras'), 'avatarWardrobe');
end;

function WardrobeItems(Doc: TGlbDoc): TJSONArray;
begin Result := ArrOf(WardrobeData(Doc), 'items') end;

function WardrobeItem(Doc: TGlbDoc; const Id: string): TJSONObject;
var A: TJSONArray; I: Integer;
begin
  A := WardrobeItems(Doc); Result := nil;
  for I := 0 to CountOf(A)-1 do
    if StrOf(ObjAt(A,I),'id','') = Id then Exit(ObjAt(A,I));
end;

function WardrobeColor(const Hex: string): TVec3;
var S: string; V: LongInt;
begin
  S := Trim(Hex);
  if (Length(S)>0) and (S[1]='#') then Delete(S,1,1);
  if (Length(S)<>6) or not TryStrToInt('$'+S,V) or (V<0) or (V>$ffffff) then
    raise EArgumentException.Create('Color must be #RRGGBB');
  Result := V3(((V shr 16) and 255)/255, ((V shr 8) and 255)/255, (V and 255)/255);
end;

function ReadAcc(Doc: TGlbDoc; Index: Integer; out Components: Integer): TFloats;
var A,B: TJSONObject; C,CT,Step,Start,I,K,Off: Integer; F: Single;
  U: LongWord; Normalized: Boolean;
begin
  Result := nil; Components := 0;
  A := ObjAt(ArrOf(Doc.Root,'accessors'),Index);
  B := ObjAt(ArrOf(Doc.Root,'bufferViews'),IntOf(A,'bufferView',-1));
  if (A=nil) or (B=nil) or HasKey(A,'sparse') then
    raise EReadError.Create('Clothing requires dense GLB accessors');
  CT := IntOf(A,'componentType',0); Components := TypeCount(StrOf(A,'type',''));
  C := IntOf(A,'count',0); Normalized := A.Get('normalized',False);
  if (C<=0) or (C>2000000) or (Components<=0) or
    ((CT<>5121) and (CT<>5123) and (CT<>5125) and (CT<>5126)) then
    raise EReadError.Create('Unsupported clothing accessor');
  Step := IntOf(B,'byteStride',Components*CompSize(CT));
  Start := IntOf(B,'byteOffset',0)+IntOf(A,'byteOffset',0);
  if (Step<Components*CompSize(CT)) or (Start<0) or
    (Int64(Start)+Int64(C-1)*Step+Components*CompSize(CT)>Length(Doc.Bin)) or
    (Int64(Start)+Int64(C-1)*Step+Components*CompSize(CT)>
      Int64(IntOf(B,'byteOffset',0))+IntOf(B,'byteLength',0)) then
    raise EReadError.Create('Clothing accessor exceeds buffer');
  SetLength(Result,C*Components);
  for I:=0 to C-1 do for K:=0 to Components-1 do begin
    Off:=Start+I*Step+K*CompSize(CT); F:=0;
    case CT of
      5121: begin F:=Doc.Bin[Off]; if Normalized then F:=F/255 end;
      5123: begin F:=Doc.Bin[Off]+256*Doc.Bin[Off+1];if Normalized then F:=F/65535 end;
      5125: begin U:=U32(Doc.Bin,Off);F:=U end;
      5126: Move(Doc.Bin[Off],F,4);
    end;
    if IsNan(F) or IsInfinite(F) then raise EReadError.Create('Non-finite clothing vertex');
    Result[I*Components+K]:=F;
  end;
end;

function WardrobeReadAcc(Doc:TGlbDoc;Index:Integer;out Components:Integer):TWardrobeFloats;
begin Result:=ReadAcc(Doc,Index,Components) end;

function AddAcc(Doc: TGlbDoc; const Values: TFloats; Components: Integer;
  const Kind: string; IntegerValues: Boolean=False): Integer;
var V,A: TJSONObject; Bytes: TBytes; I,K,Offset,View: Integer; W: Word;
  Lo,Hi: TJSONArray; MinV,MaxV: Single;
begin
  if Length(Values)=0 then raise EArgumentException.Create('Empty clothing geometry');
  if IntegerValues then begin
    SetLength(Bytes,Length(Values)*2);
    for I:=0 to High(Values) do begin W:=Round(Values[I]); Move(W,Bytes[I*2],2) end;
  end else begin
    SetLength(Bytes,Length(Values)*4); Move(Values[0],Bytes[0],Length(Bytes));
  end;
  Offset:=Doc.AppendBytes(Bytes[0],Length(Bytes));
  V:=TJSONObject.Create(['buffer',0,'byteOffset',Offset,'byteLength',Length(Bytes)]);
  V.Add('target',34962); View:=ArrayChild(Doc.Root,'bufferViews').Count;
  ArrayChild(Doc.Root,'bufferViews').Add(V);
  A:=TJSONObject.Create(['bufferView',View,'count',Length(Values) div Components,'type',Kind]);
  if IntegerValues then A.Add('componentType',5123) else A.Add('componentType',5126);
  if Kind='VEC3' then begin
    Lo:=TJSONArray.Create; Hi:=TJSONArray.Create;
    for K:=0 to 2 do begin
      MinV:=Values[K];MaxV:=MinV;
      for I:=0 to Length(Values) div 3-1 do begin
        MinV:=Min(MinV,Values[I*3+K]);MaxV:=Max(MaxV,Values[I*3+K]);
      end;
      Lo.Add(MinV);Hi.Add(MaxV);
    end;
    A.Add('min',Lo);A.Add('max',Hi);
  end;
  Result:=ArrayChild(Doc.Root,'accessors').Count;ArrayChild(Doc.Root,'accessors').Add(A);
end;

procedure CaptureBase(Doc: TGlbDoc);
var Base,Meshes,Nodes,Refs: TJSONArray; I,J: Integer; O: TJSONObject;
begin
  O:=WardrobeData(Doc,True);
  if HasKey(O,'baseMeshes') then Exit;
  Base:=TJSONArray.Create;O.Add('baseMeshes',Base);
  Meshes:=ArrOf(Doc.Root,'meshes');Nodes:=ArrOf(Doc.Root,'nodes');
  for I:=0 to CountOf(Meshes)-1 do begin
    O:=TJSONObject.Create(['mesh',I]);
    O.Add('primitives',ArrOf(ObjAt(Meshes,I),'primitives').Clone);
    Refs:=TJSONArray.Create;O.Add('nodes',Refs);
    for J:=0 to CountOf(Nodes)-1 do
      if IntOf(ObjAt(Nodes,J),'mesh',-1)=I then Refs.Add(J);
    Base.Add(O);
  end;
end;

function BaseRegion(Doc: TGlbDoc; Mesh: Integer): string;
var N: string;
begin
  N:=LowerCase(StrOf(ObjAt(ArrOf(Doc.Root,'meshes'),Mesh),'name',''));
  if Pos('body_upper',N)>0 then Exit('top');
  if Pos('body_lower',N)>0 then Exit('bottom');
  if Pos('kitlogo',N)>0 then Exit('logo');
  if Pos('cycling shoes',N)>0 then Exit('feet');
  if N='fingerless gloves' then Exit('gloves');
  if Pos('hands - articulated',N)=1 then Exit('digits');
  if Pos('head_neck',N)>0 then Exit('head');
  Result:='';
end;

function BuildWeldNormals(Doc:TGlbDoc;Base:TJSONArray;const Region:string):TWeldNormals;
var I,J,K,C,Idx:Integer;Prims:TJSONArray;Attr:TJSONObject;P,N,Indices:TFloats;
  Key:string;Sum:TNormalSum;Used:array of Boolean;
begin
  Result:=TWeldNormals.Create;Result.Sorted:=True;
  try
    for I:=0 to Base.Count-1 do if BaseRegion(Doc,ObjAt(Base,I).Get('mesh',-1))=Region then begin
      Prims:=ArrOf(ObjAt(Base,I),'primitives');
      for J:=0 to Prims.Count-1 do begin
        Attr:=ObjOf(ObjAt(Prims,J),'attributes');P:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
        N:=ReadAcc(Doc,IntOf(Attr,'NORMAL',-1),C);
        if Length(P)<>Length(N) then raise EReadError.Create('Invalid clothing normals');
        Indices:=ReadAcc(Doc,IntOf(ObjAt(Prims,J),'indices',-1),C);
        Used:=nil;SetLength(Used,Length(P)div 3);
        for K:=0 to High(Indices)do begin
          Idx:=Round(Indices[K]);
          if(Idx<0)or(Idx>=Length(Used))then raise EReadError.Create('Invalid clothing vertex index');
          Used[Idx]:=True;
        end;
        for K:=0 to Length(P) div 3-1 do begin
          { Unreferenced vertices retained for the body corrective atlas
            include the former bottom cap. Its downward normals must not
            contaminate the actual cloth edge. }
          if not Used[K]then Continue;
          Key:=PositionKey(P,K);Idx:=Result.IndexOf(Key);
          if Idx<0 then begin Sum:=TNormalSum.Create;Result.AddObject(Key,Sum) end
          else Sum:=TNormalSum(Result.Objects[Idx]);
          Sum.X:=Sum.X+N[K*3];Sum.Y:=Sum.Y+N[K*3+1];Sum.Z:=Sum.Z+N[K*3+2];
        end;
      end;
    end;
  except Result.Free;raise end;
end;

procedure RebuildGarmentNormals(Doc:TGlbDoc;Mesh:TJSONObject);
var Sums:TWeldNormals;Prims:TJSONArray;P:TJSONObject;Positions,Indices,Normals:TFloats;
  I,J,K,C,A,B,D,Index:Integer;U,V,N:TVec3;Sum:TNormalSum;Key:string;L:Single;
begin
  Sums:=TWeldNormals.Create;Sums.Sorted:=True;Prims:=ArrOf(Mesh,'primitives');
  try
    for I:=0 to CountOf(Prims)-1 do begin
      P:=ObjAt(Prims,I);Positions:=ReadAcc(Doc,IntOf(ObjOf(P,'attributes'),'POSITION',-1),C);
      Indices:=ReadAcc(Doc,IntOf(P,'indices',-1),C);
      for J:=0 to Length(Indices)div 3-1 do begin
        A:=Round(Indices[J*3])*3;B:=Round(Indices[J*3+1])*3;D:=Round(Indices[J*3+2])*3;
        U:=V3(Positions[B]-Positions[A],Positions[B+1]-Positions[A+1],Positions[B+2]-Positions[A+2]);
        V:=V3(Positions[D]-Positions[A],Positions[D+1]-Positions[A+1],Positions[D+2]-Positions[A+2]);
        N:=V3(U.Y*V.Z-U.Z*V.Y,U.Z*V.X-U.X*V.Z,U.X*V.Y-U.Y*V.X);
        for K:=0 to 2 do begin
          Key:=PositionKey(Positions,Round(Indices[J*3+K]));Index:=Sums.IndexOf(Key);
          if Index<0 then begin Sum:=TNormalSum.Create;Sums.AddObject(Key,Sum) end
          else Sum:=TNormalSum(Sums.Objects[Index]);
          Sum.X:=Sum.X+N.X;Sum.Y:=Sum.Y+N.Y;Sum.Z:=Sum.Z+N.Z;
        end;
      end;
    end;
    for I:=0 to CountOf(Prims)-1 do begin
      P:=ObjOf(ObjAt(Prims,I),'attributes');Positions:=ReadAcc(Doc,IntOf(P,'POSITION',-1),C);
      Normals:=ReadAcc(Doc,IntOf(P,'NORMAL',-1),C);
      for J:=0 to Length(Positions)div 3-1 do begin
        Index:=Sums.IndexOf(PositionKey(Positions,J));if Index<0 then Continue;
        Sum:=TNormalSum(Sums.Objects[Index]);L:=Sqrt(Sqr(Sum.X)+Sqr(Sum.Y)+Sqr(Sum.Z));
        if L<1e-10 then Continue;
        Normals[J*3]:=Sum.X/L;Normals[J*3+1]:=Sum.Y/L;Normals[J*3+2]:=Sum.Z/L;
      end;
      Put(P,'NORMAL',TJSONIntegerNumber.Create(AddAcc(Doc,Normals,3,'VEC3')));
    end;
  finally Sums.Free end;
end;

function AnatomicalHands(Doc:TGlbDoc):TJSONObject;
begin
  Result:=ObjOf(ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody'),'hands');
end;

procedure SyncVisibility(Doc: TGlbDoc);
var Items,Base,Prims,Visible,Roots: TJSONArray; O,P,Mesh,N: TJSONObject;
  I,J,NodeI,MeshI,HiddenMaterial: Integer; Top,LongSleeve,Bottom,Outer,Head,Feet,Active,Hide,BareHands,JoinedHands: Boolean; Region: string;
begin
  Items:=WardrobeItems(Doc);Top:=False;Bottom:=False;LongSleeve:=False;
  Outer:=False;Head:=False;Feet:=False;
  for I:=0 to CountOf(Items)-1 do if ObjAt(Items,I).Get('enabled',False) then begin
    Region:=ObjAt(Items,I).Get('slot','');
    Outer:=Outer or (Region='outer');Head:=Head or (Region='head');Feet:=Feet or (Region='feet');
  end;
  O:=WardrobeData(Doc);BareHands:=O.Get('bareHands',False);HiddenMaterial:=O.Get('hiddenMaterial',-1);
  if HiddenMaterial<0 then begin
    HiddenMaterial:=ArrayChild(Doc.Root,'materials').Count;
    N:=TJSONObject.Create(['name','AvatarHiddenBase','alphaMode','MASK','alphaCutoff',0.5]);
    N.Add('pbrMetallicRoughness',TJSONObject.Create(['baseColorFactor',TJSONArray.Create([0,0,0,0]),
      'metallicFactor',0.0,'roughnessFactor',1.0]));
    ArrayChild(Doc.Root,'materials').Add(N);O.Add('hiddenMaterial',HiddenMaterial);
  end;
  Roots:=ArrayChild(ObjAt(ArrOf(Doc.Root,'scenes'),IntOf(Doc.Root,'scene',0)),'nodes');
  for I:=0 to CountOf(Items)-1 do begin
    O:=ObjAt(Items,I);Active:=O.Get('enabled',False);NodeI:=O.Get('node',-1);
    for J:=Roots.Count-1 downto 0 do if Roots.Integers[J]=NodeI then Roots.Delete(J);
    if Active and not (Outer and (O.Get('slot','')='top')) then begin
      Roots.Add(NodeI);
      if (O.Get('slot','')='top') or (O.Get('slot','')='outer') then begin
        Top:=True;LongSleeve:=LongSleeve or O.Get('coversArms',False);
      end;
      Bottom:=Bottom or (O.Get('slot','')='bottom');
    end;
  end;
  Base:=ArrOf(WardrobeData(Doc),'baseMeshes');
  JoinedHands:=AnatomicalHands(Doc)<>nil;
  for I:=0 to CountOf(Base)-1 do begin
    O:=ObjAt(Base,I);MeshI:=O.Get('mesh',-1);Region:=BaseRegion(Doc,MeshI);
    if Region='' then Continue;
    if (Region='digits') and not JoinedHands and (ArrOf(O,'bareDigits')=nil) then Continue;
    Mesh:=ObjAt(ArrOf(Doc.Root,'meshes'),MeshI);Prims:=ArrOf(O,'primitives');
    if (Region='digits') and BareHands and not JoinedHands then Prims:=ArrOf(O,'bareDigits');
    Visible:=TJSONArray.Create;
    for J:=0 to CountOf(Prims)-1 do begin
      P:=ObjAt(Prims,J);Hide:=False;
      if (Region='top') and Top then
        Hide:=LongSleeve or (Pos('skin',LowerCase(StrOf(ObjAt(ArrOf(Doc.Root,'materials'),IntOf(P,'material',-1)),'name','')))=0);
      { The bib leg bands share the jersey material for colour, but belong
        to the lower garment. Replacing the top must not cut holes in them. }
      if Region='bottom' then Hide:=Bottom;
      if (Region='logo') and Top then Hide:=True;
      if (Region='feet') and Feet then Hide:=True;
      if BareHands and ((Region='gloves') or (JoinedHands and (Region='digits'))) then Hide:=True;
      N:=TJSONObject(P.Clone);
      if (Region='head') and (J=0) and Top and
        (IntOf(O,'standingNeckPosition',-1)>=0) then
        Put(ObjOf(N,'attributes'),'POSITION',TJSONIntegerNumber.Create(IntOf(O,'standingNeckPosition',-1)));
      if Hide then Put(N,'material',TJSONIntegerNumber.Create(HiddenMaterial));
      Visible.Add(N);
    end;
    { Keep every original primitive and its index: pose corrective atlases
      address those exact shape names and vertex counts. Alpha masking hides
      the underlying kit without invalidating the rig or exported GLB. }
    if Visible.Count>0 then Put(Mesh,'primitives',Visible) else Visible.Free;
  end;
  O:=WardrobeData(Doc);N:=RiderEquipmentInfo(Doc.Root,'helmet',True);
  if Head then begin
    if not HasKey(O,'helmetBeforeHat') then O.Add('helmetBeforeHat',N.Get('enabled',True));
    Put(N,'enabled',TJSONBoolean.Create(False));
  end else if HasKey(O,'helmetBeforeHat') then begin
    Put(N,'enabled',O.Find('helmetBeforeHat').Clone);O.Delete('helmetBeforeHat');
  end;
  Doc.RefreshHierarchy;
end;

procedure FitGlovedTop(Doc:TGlbDoc);
begin
  { Fit the shoulder and collar weights once, after cutting the top.
    Gloves retain the original forearm weights and palm geometry. }
  FitBareSkinJoins(Doc,False);
  SyncVisibility(Doc);
end;

function NewMaterial(Doc: TGlbDoc; const Id,Hex: string): Integer;
var M: TJSONObject; C: TVec3;
begin
  C:=MaterialColor(Hex);
  M:=TJSONObject.Create(['name','AvatarCloth_'+Id,'doubleSided',True]);
  M.Add('pbrMetallicRoughness',TJSONObject.Create([
    'baseColorFactor',TJSONArray.Create([C.X,C.Y,C.Z,1.0]),'metallicFactor',0.0,'roughnessFactor',0.86]));
  Result:=ArrayChild(Doc.Root,'materials').Count;ArrayChild(Doc.Root,'materials').Add(M);
end;

function MakeItem(Doc: TGlbDoc; const Name,Slot,Preset: string; Mesh: TJSONObject;
  Materials: TJSONArray): TJSONObject;
var A,Prims: TJSONArray; I,MeshI,NodeI: Integer; Id: string; N,Acc: TJSONObject;
  MinY,MaxY: Double;
begin
  MeshI:=ArrayChild(Doc.Root,'meshes').Count;
  NodeI:=ArrayChild(Doc.Root,'nodes').Count;Id:='garment_'+IntToStr(NodeI);
  Put(Mesh,'name',TJSONString.Create('AvatarCloth_'+Id));
  ArrayChild(Doc.Root,'meshes').Add(Mesh);
  N:=TJSONObject.Create(['name','AvatarCloth_'+Id,'mesh',MeshI,'skin',Doc.MainSkinIndex]);
  ArrayChild(Doc.Root,'nodes').Add(N);
  Result:=TJSONObject.Create(['id',Id,'name',Name,'slot',Slot,'preset',Preset,
    'enabled',True,'node',NodeI,'stiffness',0.4,'flutter',0.65,'wind',1.5,
    'color','#b8cbd1','coversArms',Preset='sweatshirt']);
  Result.Add('cloth',(Slot<>'head') and (Slot<>'feet'));
  Result.Add('materials',Materials);
  for I:=0 to Materials.Count-1 do
    Put(ObjAt(ArrOf(Doc.Root,'materials'),Materials.Integers[I]),'name',
      TJSONString.Create('AvatarCloth_'+Id+'_'+IntToStr(I)));
  MinY:=1e20;MaxY:=-1e20;Prims:=ArrOf(Mesh,'primitives');
  for I:=0 to CountOf(Prims)-1 do begin
    Acc:=ObjAt(ArrOf(Doc.Root,'accessors'),IntOf(ObjOf(ObjAt(Prims,I),'attributes'),'POSITION',-1));
    MinY:=Min(MinY,ArrFloat(ArrOf(Acc,'min'),1,0));MaxY:=Max(MaxY,ArrFloat(ArrOf(Acc,'max'),1,1));
  end;
  Result.Add('pinTop',MaxY);Result.Add('pinBottom',MinY);
  A:=WardrobeItems(Doc);
  for I:=0 to A.Count-1 do if ObjAt(A,I).Get('slot','')=Slot then
    Put(ObjAt(A,I),'enabled',TJSONBoolean.Create(False));
  A.Add(Result);
end;

procedure EnsureBareHands(Doc:TGlbDoc);
var Items,Base,Prims,OutPrims,Mats,Origins:TJSONArray;
  I,J,MatI:Integer;M,Q,Item,SkinMat,Hands:TJSONObject;Origin:string;
begin
  Items:=WardrobeItems(Doc);
  for I:=0 to CountOf(Items)-1 do
    if ObjAt(Items,I).Get('preset','')='bare_hands'then Exit;
  Base:=ArrOf(WardrobeData(Doc),'baseMeshes');
  M:=TJSONObject.Create;OutPrims:=TJSONArray.Create;M.Add('primitives',OutPrims);
  Mats:=TJSONArray.Create;Origins:=TJSONArray.Create;
  try
    MatI:=ArrayChild(Doc.Root,'materials').Count;
    SkinMat:=TJSONObject.Create(['name','Part_Skin - wardrobe palms','doubleSided',False]);
    SkinMat.Add('pbrMetallicRoughness',TJSONObject.Create([
      'baseColorFactor',TJSONArray.Create([0.62,0.39,0.25,1.0]),
      'metallicFactor',0.0,'roughnessFactor',0.92]));
    ArrayChild(Doc.Root,'materials').Add(SkinMat);Mats.Add(MatI);
    Hands:=AnatomicalHands(Doc);
    if Hands<>nil then begin
      { Both hands are one continuous skin primitive. The palm, digits and
        nail mask use existing bones and the same pass as exposed skin. }
      Q:=TJSONObject(Hands.Clone);
      Put(Q,'material',TJSONIntegerNumber.Create(MatI));
      OutPrims.Add(Q);Origins.Add('');
    end else begin
      { Older models have only the fingerless glove and trimmed digits. }
      for I:=0 to CountOf(Base)-1 do
        if BaseRegion(Doc,ObjAt(Base,I).Get('mesh',-1))='gloves'then begin
          Prims:=ArrOf(ObjAt(Base,I),'primitives');
          Origin:=StrOf(ObjAt(ArrOf(Doc.Root,'meshes'),ObjAt(Base,I).Get('mesh',-1)),'name','');
          for J:=0 to CountOf(Prims)-1 do begin
            Q:=TJSONObject(ObjAt(Prims,J).Clone);Q.Delete('targets');
            Put(Q,'material',TJSONIntegerNumber.Create(MatI));OutPrims.Add(Q);
            Origins.Add(Origin+'_Primitive'+IntToStr(J));
          end;
        end;
      if OutPrims.Count=0 then raise EReadError.Create('Bare hands need the palm donor surface');
      for I:=0 to CountOf(Base)-1 do if BaseRegion(Doc,ObjAt(Base,I).Get('mesh',-1))='digits' then
        Put(ObjAt(Base,I),'bareDigits',BareDigitPrimitives(Doc,ArrOf(ObjAt(Base,I),'primitives')));
    end;
    FitBareSkinJoins(Doc);
    if Hands=nil then ShapeBareHandPalms(Doc,M);
    Item:=MakeItem(Doc,'Bare hands','hands','bare_hands',M,Mats);M:=nil;Mats:=nil;
    Item.Add('sourceShapes',Origins);Origins:=nil;
    Item.Add('tintMaterials',TJSONArray.Create);
    { Keep the shared skin tint/material path. This is not cloth and must
      not inherit the glove colour, weave, padding or garment flutter. }
    if Hands<>nil then Put(SkinMat,'name',TJSONString.Create('Part_Skin - wardrobe hands'))
    else Put(SkinMat,'name',TJSONString.Create('Part_Skin - wardrobe palms'));
  finally M.Free;Mats.Free;Origins.Free end;
end;

procedure AddAccessory(Doc:TGlbDoc;const Preset:string);
var Mesh,Item:TJSONObject;Mats:TJSONArray;Name,Slot,Hex:string;
begin
  Slot:='head';Hex:='#7d4740';
  if Preset='beanie' then Name:='Шапка с отворотом'
  else if Preset='cap' then begin Name:='Бейсболка';Hex:='#36516b' end
  else if Preset='bucket' then begin Name:='Панама';Hex:='#b4a382' end
  else begin
    Slot:='feet';
    if Preset='sneakers' then begin Name:='Повседневные кроссовки';Hex:='#eee9df' end
    else if Preset='boots' then begin Name:='Кожаные ботинки';Hex:='#73513d' end
    else if Preset='loafers' then begin Name:='Лоферы';Hex:='#3f3531' end
    else raise EArgumentException.Create('Unknown clothing preset: '+Preset);
  end;
  CaptureBase(Doc);Mesh:=nil;Mats:=nil;
  try
    BuildWardrobeAccessory(Doc,Preset,Hex,Mesh,Mats);
    Item:=MakeItem(Doc,Name,Slot,Preset,Mesh,Mats);Mesh:=nil;Mats:=nil;
    Put(Item,'color',TJSONString.Create(Hex));
    Item.Add('tintMaterials',TJSONArray.Create([ArrOf(Item,'materials').Integers[0]]));
    SyncVisibility(Doc);
  finally Mesh.Free;Mats.Free end;
end;

procedure RemoveDonorPockets(Doc:TGlbDoc;Prim:TJSONObject;const P:TFloats;Scale:Single;
  CollarBase:PSingle=nil);
var Idx,OutIdx:TFloats;Parent:array of Integer;Lo,Hi:array of TVec3;
  I,A,B,C,N,Count:Integer;Weld:TStringList;Key:string;Keep:Boolean;
  function Root(V:Integer):Integer;
  var Next:Integer;
  begin
    Result:=V;while Parent[Result]<>Result do Result:=Parent[Result];
    while Parent[V]<>V do begin Next:=Parent[V];Parent[V]:=Result;V:=Next end;
  end;
begin
  if CollarBase<>nil then CollarBase^:=0;
  N:=Length(P)div 3;SetLength(Parent,N);SetLength(Lo,N);SetLength(Hi,N);
  Weld:=TStringList.Create;Weld.Sorted:=True;
  try
    for I:=0 to N-1 do begin
      Parent[I]:=I;Key:=PositionKey(P,I);A:=Weld.IndexOf(Key);
      if A<0 then Weld.AddObject(Key,TObject(PtrInt(I)))else Parent[I]:=PtrInt(Weld.Objects[A]);
      Lo[I]:=V3(1e10,1e10,1e10);Hi[I]:=V3(-1e10,-1e10,-1e10);
    end;
    Idx:=ReadAcc(Doc,IntOf(Prim,'indices',-1),C);
    I:=0;while I+2<Length(Idx)do begin
      A:=Root(Round(Idx[I]));B:=Root(Round(Idx[I+1]));Parent[B]:=A;
      B:=Root(Round(Idx[I+2]));Parent[B]:=Root(A);Inc(I,3);
    end;
    for I:=0 to High(Idx)do begin
      B:=Round(Idx[I]);A:=Root(B);
      Lo[A].X:=Min(Lo[A].X,P[B*3]);Hi[A].X:=Max(Hi[A].X,P[B*3]);
      Lo[A].Y:=Min(Lo[A].Y,P[B*3+1]);Hi[A].Y:=Max(Hi[A].Y,P[B*3+1]);
      Lo[A].Z:=Min(Lo[A].Z,P[B*3+2]);Hi[A].Z:=Max(Hi[A].Z,P[B*3+2]);
    end;
    if CollarBase<>nil then for A:=0 to N-1 do
      if(Lo[A].Y>1.30*Scale)and(Hi[A].Y-Lo[A].Y<0.10*Scale)and
        (Hi[A].X-Lo[A].X>0.08*Scale)and
        (Max(Abs(Lo[A].X),Abs(Hi[A].X))<0.075*Scale)then
          CollarBase^:=Lo[A].Y;
    SetLength(OutIdx,Length(Idx));Count:=0;I:=0;
    while I+2<Length(Idx)do begin
      A:=Root(Round(Idx[I]));
      Keep:=not((Hi[A].Y<1.22*Scale)and(Lo[A].Y>0.999*Scale)and(Hi[A].Z<-0.064*Scale));
      if Keep then begin
        OutIdx[Count]:=Idx[I];OutIdx[Count+1]:=Idx[I+1];OutIdx[Count+2]:=Idx[I+2];Inc(Count,3);
      end;
      Inc(I,3);
    end;
    if(Count>0)and(Count<Length(Idx))then begin
      SetLength(OutIdx,Count);Put(Prim,'indices',TJSONIntegerNumber.Create(AddAcc(Doc,OutIdx,1,'SCALAR',True)));
    end;
  finally Weld.Free end;
end;

function AddSummerBareBody(Doc:TGlbDoc;const Preset:string;Material:Integer;
  Prims,Origins,SourceMaps:TJSONArray):Boolean;
var Meta,Prim,Attr,OutAttr,Q:TJSONObject;P,N,J,W,UV,Idx,OutP,OutN,OutJ,OutW,OutUV,OutIdx,FitMap:TFloats;
  Map:array of Integer;C,I,K,V,D,Count:Integer;S,GarmentHem:Single;Top,Keep:Boolean;Point:TVec3;
  Frame:TGarmentFrame;
  procedure FitBareKnee(Source,Dest:Integer;Y:Single);
  var Side,K:Integer;Offset,Z,Front,Span,Share,T:Single;
  begin
    Side:=Ord(P[Source*3]>0);Offset:=Y-Frame.Knee[Side].Y/S;
    if Abs(Offset)>=0.134 then Exit;
    { Keep the patella attached to the femur and spread its rotation
      across several rows. On the other side the popliteal crease
      closes earlier. Retain the donor at both ends of this band. }
    Z:=(P[Source*3+2]-Frame.Knee[Side].Z)/S;
    Front:=EnsureRange((Z+0.055)/0.082,0,1);Front:=Front*Front*(3-2*Front);
    Span:=0.069+0.044*Front;
    Share:=EnsureRange(0.5+(Offset-0.008+0.023*Front)/(2*Span),0,1);
    Share:=Share*Share*(3-2*Share);
    T:=EnsureRange((0.134-Abs(Offset))/0.048,0,1);T:=T*T*(3-2*T);
    Share:=Share*T;
    for K:=Dest*4 to Dest*4+3 do begin
      if (OutW[K]>0.02) and (Round(OutJ[K])<>Frame.ThighJoint[Side]) and
        (Round(OutJ[K])<>Frame.CalfJoint[Side]) then Exit;
      if Round(OutJ[K])=Frame.ThighJoint[Side] then Share:=Share+(1-T)*OutW[K];
    end;
    OutJ[Dest*4]:=Frame.ThighJoint[Side];OutJ[Dest*4+1]:=Frame.CalfJoint[Side];
    Share:=EnsureRange(Share,0,1);
    OutW[Dest*4]:=Share;OutW[Dest*4+1]:=1-Share;
    OutW[Dest*4+2]:=0;OutW[Dest*4+3]:=0;
  end;
  function Vertex(Source:Integer):Integer;
  var H:Integer;Y,X,Z,Radius,Blend:Single;
  begin
    if Map[Source]>=0 then Exit(Map[Source]);
    Result:=Count;Inc(Count);Map[Source]:=Result;
    FitMap[Result*3]:=Source;FitMap[Result*3+1]:=Source;FitMap[Result*3+2]:=0;
    for H:=0 to 2 do begin OutP[Result*3+H]:=P[Source*3+H];OutN[Result*3+H]:=N[Source*3+H]end;
    { Match the entire section under the elastic, including the small
      of the back. A one-sided clamp left the garment hovering there.
      Retain the natural section higher on the torso. }
    Y:=P[Source*3+1]/S;
    if Top and (Y<1.126) then begin
      X:=P[Source*3]/S;Z:=P[Source*3+2]/S;
      FitCharacterWaist(X,Z,Y);
      { The concealed end of the torso shares the waistband frame.
        Hip flexion otherwise brings a strip of abdomen through the fly. }
      if Y<0.982 then begin
        { Keep the whole belt contour, including the triangles that
          straddle it. Tuck the hidden end deeper into the seat so that
          a raised thigh cannot push through the front of the shorts. }
        Blend:=EnsureRange((0.982-Y)/0.028,0,1);
        Blend:=Blend*Blend*(3-2*Blend);
        X:=X*(1-0.25*Blend);Z:=(Z+0.019)*(1-0.54*Blend)-0.019;
      end;
      OutP[Result*3]:=S*X;OutP[Result*3+2]:=S*Z;
    end;
    if Top and (Y>1.25) and ((Preset='crop_top') or (Preset='tank_top')) then begin
      { Taper the concealed skin below the binding, retaining the exact
        shoulder contour and its weights on the visible side of the cut. }
      Blend:=GarmentCutMask(Preset,V3(P[Source*3],P[Source*3+1],P[Source*3+2]),Frame);
      Blend:=EnsureRange((Blend-0.002)/0.029,0,1);
      Blend:=S*0.008*Blend*Blend*(3-2*Blend)*EnsureRange((Y-1.25)/0.06,0,1);
      for H:=0 to 2 do OutP[Result*3+H]:=OutP[Result*3+H]-OutN[Result*3+H]*Blend;
    end;
    if not Top and (Y>GarmentHem-0.026) then begin
      { Keep the visible thigh full up to the shorts cuff. Only taper
        the overlap underneath it. The skirt lining needs extra clearance
        at the front for the cycling donor. }
      if Preset='shorts' then
        Blend:=EnsureRange((Y-GarmentHem+0.011)/0.040,0,1)
      else Blend:=EnsureRange((Y-(GarmentHem-0.026))/0.052,0,1);
      Blend:=Blend*Blend*(3-2*Blend);
      X:=OutP[Result*3]/S;Z:=OutP[Result*3+2]/S;
      Radius:=0.110;if X<0 then Radius:=-Radius;
      OutP[Result*3]:=(Radius+(X-Radius)*(1-0.22*Blend))*S;
      if Preset='shorts' then Blend:=Blend*0.78;
      OutP[Result*3+2]:=(-0.018+(Z+0.018)*(1-0.29*Blend)-0.008*Blend)*S;
      OutP[Result*3+1]:=Min(Y,GarmentHem+0.026)*S;
    end;
    for H:=0 to 3 do begin OutJ[Result*4+H]:=J[Source*4+H];OutW[Result*4+H]:=W[Source*4+H]end;
    if not Top then FitBareKnee(Source,Result,Y);
    if Top and (Y<1.007) then begin
      Blend:=EnsureRange((Y-0.894)/0.110,0,1);
      Blend:=0.82*Blend*Blend*(3-2*Blend);
      OutJ[Result*4]:=Frame.PelvisJoint;OutJ[Result*4+1]:=Frame.WaistJoint;
      OutW[Result*4]:=1-Blend;OutW[Result*4+1]:=Blend;
      OutW[Result*4+2]:=0;OutW[Result*4+3]:=0;
    end;
    for H:=0 to 1 do OutUV[Result*2+H]:=UV[Source*2+H];
  end;
begin
  Result:=False;Meta:=ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody');
  Prim:=ObjOf(Meta,'primitive');Attr:=ObjOf(Prim,'attributes');if Attr=nil then Exit;
  InitGarmentFrame(Doc,Frame);S:=Frame.Scale;
  Top:=(Preset='crop_top')or(Preset='tank_top')or(Preset='tshirt')or(Preset='sweatshirt');
  if not Top and(Meta.Get('coverage','')='upper')then Exit;
  GarmentHem:=1.005;
  if not Top then begin if Preset='shorts' then GarmentHem:=ShortsHem else GarmentHem:=LinerHem-0.004 end;
  if Preset='tank_top'then GarmentHem:=TankHem else if Preset='crop_top'then GarmentHem:=CropHem;
  P:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);N:=ReadAcc(Doc,IntOf(Attr,'NORMAL',-1),C);
  J:=ReadAcc(Doc,IntOf(Attr,'JOINTS_0',-1),C);W:=ReadAcc(Doc,IntOf(Attr,'WEIGHTS_0',-1),C);
  UV:=ReadAcc(Doc,IntOf(Attr,'TEXCOORD_0',-1),C);Idx:=ReadAcc(Doc,IntOf(Prim,'indices',-1),C);
  SetLength(Map,Length(P)div 3);for I:=0 to High(Map)do Map[I]:=-1;
  SetLength(OutP,Length(P));SetLength(OutN,Length(N));SetLength(OutJ,Length(J));SetLength(OutW,Length(W));
  SetLength(OutUV,Length(UV));SetLength(OutIdx,Length(Idx));Count:=0;D:=0;
  SetLength(FitMap,Length(P));
  for I:=0 to Length(Idx)div 3-1 do begin
    Keep:=False;
    for K:=0 to 2 do begin
      V:=Round(Idx[I*3+K]);Point:=V3(P[V*3],P[V*3+1],P[V*3+2]);
      if Top then Keep:=Keep or((Point.Y>0.925*S)and
        ((GarmentCutMask(Preset,Point,Frame)<0.020+
            0.020*EnsureRange((Point.Y/S-1.28)/0.07,0.0,1.0))or
         (Point.Y<(GarmentHem+0.065)*S)))
      else Keep:=Keep or(Point.Y<(GarmentHem+0.019)*S);
    end;
    { Do not let a torso triangle crossing the selection plane reintroduce
      the other clothing slot or its hidden geometry. }
    for K:=0 to 2 do begin
      V:=Round(Idx[I*3+K]);
      if Top then Keep:=Keep and(P[V*3+1]>0.915*S)
      else Keep:=Keep and(P[V*3+1]<0.92*S);
    end;
    if not Keep then Continue;
    for K:=0 to 2 do begin OutIdx[D]:=Vertex(Round(Idx[I*3+K]));Inc(D)end;
  end;
  if D=0 then Exit;
  SetLength(OutP,Count*3);SetLength(OutN,Count*3);SetLength(OutJ,Count*4);SetLength(OutW,Count*4);
  SetLength(OutUV,Count*2);SetLength(OutIdx,D);
  SetLength(FitMap,Count*3);
  OutAttr:=TJSONObject.Create;Q:=TJSONObject.Create(['attributes',OutAttr,'material',Material]);
  OutAttr.Add('POSITION',AddAcc(Doc,OutP,3,'VEC3'));OutAttr.Add('NORMAL',AddAcc(Doc,OutN,3,'VEC3'));
  OutAttr.Add('JOINTS_0',AddAcc(Doc,OutJ,4,'VEC4',True));OutAttr.Add('WEIGHTS_0',AddAcc(Doc,OutW,4,'VEC4'));
  OutAttr.Add('TEXCOORD_0',AddAcc(Doc,OutUV,2,'VEC2'));Q.Add('indices',AddAcc(Doc,OutIdx,1,'SCALAR',True));
  Q.Add('extras',TJSONObject.Create(['wardrobeBareBody',True,
    'wardrobeAnatomicalMap',AddAcc(Doc,FitMap,3,'VEC3')]));Prims.Add(Q);Origins.Add('');SourceMaps.Add(-1);
  Result:=True;
end;

{$I ../Bikeparametric/CharacterTopEase.inc}

procedure AddAnatomicalTop(Doc:TGlbDoc;Prims:TJSONArray;Material:Integer;const Preset:string);
var Source,Q,A:TJSONObject;P,N:TFloats;I,C,Kind:Integer;S,Ease:Single;Point,Direction:TVec3;
begin
  Source:=ObjOf(ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody'),'primitive');
  Q:=TJSONObject(Source.Clone);
  try
    A:=ObjOf(Q,'attributes');S:=WardrobeBindScale(Doc);
    P:=ReadAcc(Doc,IntOf(A,'POSITION',-1),C);N:=ReadAcc(Doc,IntOf(A,'NORMAL',-1),C);
    { The cut and exposed skin share an anatomical rest surface and joint
      weights. Ease is applied once here, not by shrinking the body to fit
      the cycling jersey. The GPU adds pose-dependent folds afterwards. }
    Kind:=1;
    if Preset='tshirt'then Kind:=3 else if Preset='sweatshirt'then Kind:=4;
    for I:=0 to Length(P)div 3-1 do begin
      Point:=V3(P[I*3],P[I*3+1],P[I*3+2]);
      Direction:=GarmentClearanceDirection(Point,V3(N[I*3],N[I*3+1],N[I*3+2]),S);
      Ease:=S*CharacterTopEase(Kind,Point.Y/S);
      { A ribbed cuff contracts to the wrist. The neckband follows the
        neck closely while retaining the ease over the shoulder. }
      if Kind<3 then begin
        Ease:=Ease*(1-0.79*EnsureRange((Point.Y/S-1.30)/0.092,0,1));
        { Keep the turned edge of the binding above the trapezius.
          A close armhole still uses the original narrow allowance. }
        Ease:=Ease+0.0026*S*EnsureRange((Point.Y/S-1.368)/0.052,0,1)*
          EnsureRange((0.115-Abs(Point.X)/S)/0.035,0,1);
      end;
      if Kind=4 then
        Ease:=Ease*(1-0.72*EnsureRange((Abs(Point.X)/S-0.563)/0.07,0.0,1.0));
      if Kind>=3 then
        Ease:=Ease*(1-0.63*EnsureRange((Point.Y/S-1.397)/0.045,0.0,1.0)*
          EnsureRange((0.155-Abs(Point.X)/S)/0.05,0.0,1.0));
      P[I*3]:=Point.X+Direction.X*Ease;
      P[I*3+1]:=Point.Y+Direction.Y*Ease;
      P[I*3+2]:=Point.Z+Direction.Z*Ease;
    end;
    Put(A,'POSITION',TJSONIntegerNumber.Create(AddAcc(Doc,P,3,'VEC3')));
    Put(Q,'material',TJSONIntegerNumber.Create(Material));
    Put(ObjectChild(Q,'extras'),'wardrobeAnatomicalFit',TJSONBoolean.Create(True));
    Prims.Add(Q);Q:=nil;
  finally Q.Free end;
end;

procedure AddSummerPreset(Doc:TGlbDoc;const Preset:string);
var Base,Prims,OutPrims,Mats,Origins,ClothPrims,SourceMaps:TJSONArray;
  B,P,Q,M,ClothMesh,Item,Attr,SkinMat:TJSONObject;
  I,J,K,L,C,MatI,SkinI,SkirtI,Count,V,Index:Integer;
  Positions,Normals,Indices,Kept,Inner:TFloats;S,Cut,MinY,MaxY,Y,Blend,Rho:Single;
  Slot,Region,MaterialName,Origin,Id,Hex,Name:string;
  IsTop,Keep,Donor,BareBody:Boolean;Point,Normal:TVec3;
  Frame:TGarmentFrame;Centre:TVec3;Side:Integer;
begin
  IsTop:=(Preset='crop_top')or(Preset='tank_top')or(Preset='tshirt')or(Preset='sweatshirt');
  Slot:='bottom';Hex:='#304b6a';Name:='Short skirt';
  if IsTop then begin Slot:='top';Hex:='#b8cbd1';Name:='Sleeveless top' end;
  if Preset='crop_top'then Name:='Crop top';if Preset='shorts'then Name:='Casual shorts';
  if Preset='tshirt'then Name:='T-shirt';
  if Preset='sweatshirt'then begin Name:='Sweatshirt';Hex:='#bda58a' end;
  CaptureBase(Doc);Base:=ArrOf(WardrobeData(Doc),'baseMeshes');InitGarmentFrame(Doc,Frame);S:=Frame.Scale;
  Id:='garment_'+IntToStr(Doc.NodeCount);MatI:=NewMaterial(Doc,Id,Hex);
  SkinI:=ArrayChild(Doc.Root,'materials').Count;
  SkinMat:=TJSONObject.Create(['name','Part_Skin - wardrobe '+Id,'doubleSided',False]);
  SkinMat.Add('pbrMetallicRoughness',TJSONObject.Create(['baseColorFactor',TJSONArray.Create([0.62,0.39,0.25,1.0]),
    'metallicFactor',0.0,'roughnessFactor',0.92]));ArrayChild(Doc.Root,'materials').Add(SkinMat);
  M:=TJSONObject.Create;OutPrims:=TJSONArray.Create;M.Add('primitives',OutPrims);
  ClothMesh:=TJSONObject.Create;ClothPrims:=TJSONArray.Create;ClothMesh.Add('primitives',ClothPrims);
  Mats:=TJSONArray.Create([MatI]);Origins:=TJSONArray.Create;SourceMaps:=TJSONArray.Create;SkirtI:=-1;
  try
    BareBody:=AddSummerBareBody(Doc,Preset,SkinI,OutPrims,Origins,SourceMaps);
    if BareBody and IsTop then AddAnatomicalTop(Doc,ClothPrims,MatI,Preset);
    if not BareBody then for I:=0 to Base.Count-1 do begin
      B:=ObjAt(Base,I);Region:=BaseRegion(Doc,B.Get('mesh',-1));if Region<>Slot then Continue;
      Prims:=ArrOf(B,'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        P:=ObjAt(Prims,J);MaterialName:=LowerCase(StrOf(ObjAt(ArrOf(Doc.Root,'materials'),IntOf(P,'material',-1)),'name',''));
        if IsTop then begin
          Donor:=(Pos('jersey',MaterialName)>0)or(Pos('sleeves',MaterialName)>0);
          if not Donor or(Pos('binding',MaterialName)>0)or(Pos('zipper',MaterialName)>0)then Continue;
        end;
        Attr:=ObjOf(P,'attributes');Positions:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
        Normals:=ReadAcc(Doc,IntOf(Attr,'NORMAL',-1),C);if Length(Positions)<>Length(Normals)then Continue;
        Origin:=StrOf(ObjAt(ArrOf(Doc.Root,'meshes'),B.Get('mesh',-1)),'name','')+'_Primitive'+IntToStr(J);
        Q:=TJSONObject(P.Clone);Q.Delete('targets');if IsTop then RemoveDonorPockets(Doc,Q,Positions,S);
        Indices:=ReadAcc(Doc,IntOf(Q,'indices',-1),C);SetLength(Kept,Length(Indices));Count:=0;
        for K:=0 to Length(Indices)div 3-1 do begin
          Keep:=False;
          for L:=0 to 2 do begin
            V:=Round(Indices[K*3+L]);Point:=V3(Positions[V*3],Positions[V*3+1],Positions[V*3+2]);
            if IsTop then Keep:=Keep or(SummerGarmentMask(Preset,Point,S)<0.018)
            else begin Cut:=0.87;if Preset='shorts'then Cut:=0.80;Keep:=Keep or(Point.Y<Cut*S)end;
          end;
          if Keep then begin for L:=0 to 2 do Kept[Count+L]:=Indices[K*3+L];Inc(Count,3)end;
        end;
        if(Count>0)and not BareBody then begin
          if Preset='shorts'then begin
            { The old exposed-leg donor includes the thick cycling bib cuff.
              Taper that hidden underlap inside the independently cut shorts
              on the same hip/knee axis used to construct their two legs. }
            Inner:=Copy(Positions);
            for V:=0 to Length(Inner)div 3-1 do begin
              Y:=Inner[V*3+1]/S;if(Y<0.725)or(Y>0.89)then Continue;
              Side:=Ord(Inner[V*3]>0);
              Blend:=EnsureRange((Inner[V*3+1]-Frame.Knee[Side].Y)/
                Max(0.01,Frame.Hip[Side].Y-Frame.Knee[Side].Y),0.0,1.0);
              Centre:=V3Add(Frame.Knee[Side],V3Scale(V3Sub(Frame.Hip[Side],Frame.Knee[Side]),Blend));
              Point:=V3(Inner[V*3]-Centre.X,0,Inner[V*3+2]-Centre.Z);
              Rho:=Sqrt(Sqr(Point.X/(0.062*S))+Sqr(Point.Z/(0.077*S)));
              if Rho<=1 then Continue;
              Blend:=EnsureRange((Y-0.725)/0.047,0.0,1.0);Blend:=1-Blend*Blend*(3-2*Blend)*(1-1/Rho);
              Inner[V*3]:=Centre.X+Point.X*Blend;Inner[V*3+2]:=Centre.Z+Point.Z*Blend;
            end;
            Put(ObjOf(Q,'attributes'),'POSITION',TJSONIntegerNumber.Create(AddAcc(Doc,Inner,3,'VEC3')));
          end;
          SetLength(Kept,Count);Put(Q,'indices',TJSONIntegerNumber.Create(AddAcc(Doc,Kept,1,'SCALAR',True)));
          Put(Q,'material',TJSONIntegerNumber.Create(SkinI));OutPrims.Add(Q);Origins.Add(Origin);SourceMaps.Add(-1);
        end else Q.Free;
        if IsTop then begin
          Q:=TJSONObject(P.Clone);Q.Delete('targets');RemoveDonorPockets(Doc,Q,Positions,S);
          { The garment's own cut is smooth. Exposed skin retains donor
            vertex IDs and PSD attributes, with overlap under its hem. }
          for K:=0 to Length(Positions)div 3-1 do begin
            Point:=V3(Positions[K*3],Positions[K*3+1],Positions[K*3+2]);
            Normal:=GarmentClearanceDirection(Point,V3(Normals[K*3],Normals[K*3+1],Normals[K*3+2]),S);
            Positions[K*3]:=Positions[K*3]+Normal.X*0.004*S;
            Positions[K*3+1]:=Positions[K*3+1]+Normal.Y*0.004*S;
            Positions[K*3+2]:=Positions[K*3+2]+Normal.Z*0.004*S;
          end;
          Attr:=ObjOf(Q,'attributes');Attr.Delete('TANGENT');Index:=AddAcc(Doc,Positions,3,'VEC3');
          Put(Attr,'POSITION',TJSONIntegerNumber.Create(Index));Put(Q,'material',TJSONIntegerNumber.Create(MatI));ClothPrims.Add(Q);
          Put(ObjectChild(Q,'extras'),'wardrobeSource',TJSONString.Create(Origin));
        end;
      end;
    end;
    if not IsTop then BuildLegPanels(Doc,ClothMesh,MatI,True,Preset='short_skirt');
    if Preset='short_skirt'then begin
      { Opaque fitted shorts under the skirt. The outer skirt spans both
        legs and is driven by their posed GPU contact envelopes. }
      { Separate Appearance: only the skirt gets the contact shader;
        sharing its material with the liner would share their effects. }
      SkirtI:=NewMaterial(Doc,Id+'_skirt',Hex);Mats.Add(SkirtI);
      BuildShortSkirt(Doc,ClothMesh,SkirtI);
    end else if IsTop then CutSummerGarment(Doc,ClothMesh,Preset);
    { The bind UV may split across an arm, a leg or the clothing pattern.
      Weld normals on the sewn surface before attaching exposed skin. }
    RebuildGarmentNormals(Doc,ClothMesh);
    ClothPrims:=ArrOf(ClothMesh,'primitives');
    MinY:=1e20;MaxY:=-1e20;
    for I:=0 to CountOf(ClothPrims)-1 do begin
      OutPrims.Add(ClothPrims[I].Clone);
      Origins.Add(StrOf(ObjOf(ObjAt(ClothPrims,I),'extras'),'wardrobeSource',''));
      SourceMaps.Add(IntOf(ObjOf(ObjAt(ClothPrims,I),'extras'),'wardrobeMap',-1));
      Attr:=ObjAt(ArrOf(Doc.Root,'accessors'),IntOf(ObjOf(ObjAt(ClothPrims,I),'attributes'),'POSITION',-1));
      MinY:=Min(MinY,ArrFloat(ArrOf(Attr,'min'),1,0));MaxY:=Max(MaxY,ArrFloat(ArrOf(Attr,'max'),1,1));
    end;
    Item:=MakeItem(Doc,Name,Slot,Preset,M,Mats);M:=nil;Mats:=nil;
    Item.Add('sourceShapes',Origins);Origins:=nil;
    Item.Add('sourceMaps',SourceMaps);SourceMaps:=nil;
    Item.Add('surfaceFit',True);Item.Add('tintMaterials',TJSONArray.Create([MatI]));
    if BareBody and IsTop then Put(Item,'coversArms',TJSONBoolean.Create(True));
    if SkirtI>=0 then ArrOf(Item,'tintMaterials').Add(SkirtI);
    Put(Item,'pinTop',TJSONFloatNumber.Create(MaxY));Put(Item,'pinBottom',TJSONFloatNumber.Create(MinY));
    Put(Item,'flutter',TJSONFloatNumber.Create(0.18));Put(Item,'stiffness',TJSONFloatNumber.Create(0.75));
    if Preset='short_skirt'then Item.Add('skirtPrimitive',OutPrims.Count-1);
    Put(Item,'color',TJSONString.Create(Hex));SyncVisibility(Doc);
  finally M.Free;ClothMesh.Free;Mats.Free;Origins.Free;SourceMaps.Free end;
end;

procedure AddPreset(Doc: TGlbDoc; const Preset,Footwear: string);
var Base,Prims,OutPrims,Mats,Origins: TJSONArray; I,J,K,C,MatI,Index,TailIndex: Integer;
  B,P,Attr,Q,M,Item: TJSONObject; Positions,Normals: TFloats;
  Slot,Name,Region,Id,Hex,BaseSlot: string; Clearance,Scale,BindScale,Pin,YMin,YMax,NormalLength,CollarBase: Single;
  Weld:TWeldNormals;Sum:TNormalSum;
  Loose,Trousers,CasualTop:Boolean;Point,Normal:TVec3;MaterialName:string;
  GarmentFrame:TGarmentFrame;
begin
  if(Preset='crop_top')or(Preset='tank_top')or(Preset='short_skirt')or(Preset='shorts')then begin
    AddSummerPreset(Doc,Preset);Exit;
  end;
  if((Preset='tshirt')or(Preset='sweatshirt'))and
    (ObjOf(ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody'),'primitive')<>nil)then begin
    AddSummerPreset(Doc,Preset);Exit;
  end;
  Slot:='top';Hex:='#b8cbd1';
  if Preset='tshirt' then Name:='Свободная футболка'
  else if Preset='sweatshirt' then begin Name:='Свитшот';Hex:='#bda58a' end
  else if Preset='trousers' then begin Name:='Повседневные брюки';Slot:='bottom';Hex:='#304b6a' end
  else if Preset='jacket' then begin Name:='Повседневная куртка';Slot:='outer';Hex:='#52634f' end
  else if Preset='coat' then begin Name:='Пальто';Slot:='outer';Hex:='#8f6d4e' end
  else if Preset='jeans' then begin Name:='Свободные джинсы';Slot:='bottom';Hex:='#345577' end
  else if Preset='loose_jacket' then begin Name:='Свободная куртка';Slot:='outer';Hex:='#65765a' end
  else if Preset='raincoat' then begin Name:='Свободный плащ';Slot:='outer';Hex:='#b99f78' end
  else begin AddAccessory(Doc,Preset);Exit end;
  Trousers:=(Preset='jeans')or(Preset='trousers');
  CasualTop:=(Preset='tshirt')or(Preset='sweatshirt');
  Loose:=Trousers or (Preset='loose_jacket') or (Preset='raincoat');
  BaseSlot:=Slot;if Slot='outer' then BaseSlot:='top';
  CaptureBase(Doc);Base:=ArrOf(WardrobeData(Doc),'baseMeshes');
  { A common attachment field across material splits keeps sewn boundaries
    coincident. Per-primitive bounds would open gaps at shoulders and cuffs. }
  YMin:=1e20;YMax:=-1e20;
  for I:=0 to Base.Count-1 do begin
    B:=ObjAt(Base,I);if BaseRegion(Doc,B.Get('mesh',-1))<>BaseSlot then Continue;
    Prims:=ArrOf(B,'primitives');
    for J:=0 to CountOf(Prims)-1 do begin
      Attr:=ObjOf(ObjAt(Prims,J),'attributes');Positions:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
      for K:=0 to Length(Positions) div 3-1 do begin
        YMin:=Min(YMin,Positions[K*3+1]);YMax:=Max(YMax,Positions[K*3+1]);
      end;
    end;
  end;
  Id:='garment_'+IntToStr(Doc.NodeCount);MatI:=NewMaterial(Doc,Id,Hex);
  M:=TJSONObject.Create;OutPrims:=TJSONArray.Create;M.Add('primitives',OutPrims);
  Mats:=TJSONArray.Create([MatI]);Origins:=TJSONArray.Create;Scale:=Max(0.1,Doc.MeshExtentY/1.8);Weld:=nil;
  BindScale:=WardrobeBindScale(Doc);
  if Slot='outer'then InitGarmentFrame(Doc,GarmentFrame);
  try
    { A split at a material/UV boundary is still one sewn surface. Use the
      same clearance direction on both sides for every preset, including
      fitted shirts and trousers, not only loose outerwear. }
    if Trousers then BuildLegPanels(Doc,M,MatI,False,False,Footwear)
    else begin
    Weld:=BuildWeldNormals(Doc,Base,BaseSlot);
    for I:=0 to Base.Count-1 do begin
      B:=ObjAt(Base,I);Region:=BaseRegion(Doc,B.Get('mesh',-1));
      if Region<>BaseSlot then Continue;
      Prims:=ArrOf(B,'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        P:=ObjAt(Prims,J);
        MaterialName:=LowerCase(StrOf(ObjAt(ArrOf(Doc.Root,'materials'),IntOf(P,'material',-1)),'name',''));
        { Sew outerwear independently of the bicycle jersey's small hardware. }
        if((Slot='outer')or CasualTop)and((Pos('zipper',MaterialName)>0)or(Pos('binding',MaterialName)>0))then Continue;
        if (Preset='tshirt') and
          (Pos('skin',LowerCase(StrOf(ObjAt(ArrOf(Doc.Root,'materials'),IntOf(P,'material',-1)),'name','')))>0) then Continue;
        Attr:=ObjOf(P,'attributes');Positions:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
        if C<>3 then raise EReadError.Create('Expected VEC3 positions');
        Normals:=ReadAcc(Doc,IntOf(Attr,'NORMAL',-1),C);
        if Length(Normals)<>Length(Positions) then raise EReadError.Create('Invalid normal count');
        Q:=TJSONObject(P.Clone);Q.Delete('targets');OutPrims.Add(Q);
        CollarBase:=0;
        if CasualTop and(Pos('jerseyside',MaterialName)>0)then
          RemoveDonorPockets(Doc,Q,Positions,BindScale,@CollarBase)
        else if(Slot='outer')or CasualTop then RemoveDonorPockets(Doc,Q,Positions,BindScale);
        for K:=0 to Length(Positions) div 3-1 do begin
          Index:=Weld.IndexOf(PositionKey(Positions,K));
          if Index>=0 then begin
            Sum:=TNormalSum(Weld.Objects[Index]);
            NormalLength:=Sqrt(Sqr(Sum.X)+Sqr(Sum.Y)+Sqr(Sum.Z));
            if NormalLength>1e-6 then begin
              Normals[K*3]:=Sum.X/NormalLength;Normals[K*3+1]:=Sum.Y/NormalLength;Normals[K*3+2]:=Sum.Z/NormalLength;
            end;
          end;
          Pin:=EnsureRange((YMax-Positions[K*3+1])/Max(0.01,YMax-YMin),0.0,1.0);
          if Slot='outer'then begin
            Point:=V3(Positions[K*3],Positions[K*3+1],Positions[K*3+2]);
            Normal:=V3(Normals[K*3],Normals[K*3+1],Normals[K*3+2]);
            TailorOuterPoint(GarmentFrame,Preset,Point,Normal);
            Positions[K*3]:=Point.X;Positions[K*3+1]:=Point.Y;Positions[K*3+2]:=Point.Z;
            Continue;
          end;
          Clearance:=Scale*(0.008+0.023*Pin);
          Point:=V3(Positions[K*3],Positions[K*3+1],Positions[K*3+2]);
          Normal:=V3(Normals[K*3],Normals[K*3+1],Normals[K*3+2]);
          if BaseSlot='top'then Normal:=GarmentClearanceDirection(Point,Normal,BindScale);
          { Fold the 48 mm cycling stand into a low knit neck band. Keep
            its sewn edge and the original vertex/skin correspondence. }
          if(CollarBase>0)and(Abs(Point.X)<0.075*BindScale)then
            Positions[K*3+1]:=Point.Y-0.76*Max(0,Point.Y-CollarBase-0.006*BindScale);
          Positions[K*3]:=Positions[K*3]+Normal.X*Clearance;
          Positions[K*3+1]:=Positions[K*3+1]+Normal.Y*Clearance;
          Positions[K*3+2]:=Positions[K*3+2]+Normal.Z*Clearance;
        end;
        Attr:=ObjOf(Q,'attributes');
        Attr.Delete('TANGENT');Index:=AddAcc(Doc,Positions,3,'VEC3');
        Put(Attr,'POSITION',TJSONIntegerNumber.Create(Index));
        if Weld<>nil then Put(Attr,'NORMAL',TJSONIntegerNumber.Create(AddAcc(Doc,Normals,3,'VEC3')));
        Put(Q,'material',TJSONIntegerNumber.Create(MatI));
        Origins.Add(StrOf(ObjAt(ArrOf(Doc.Root,'meshes'),B.Get('mesh',-1)),'name','')+'_Primitive'+IntToStr(J));
      end;
    end;
    end;
    if OutPrims.Count=0 then raise EReadError.Create('This avatar has no separated upper/lower body. Import a fitted GLB garment instead.');
    TailIndex:=-1;
    if Slot='outer'then begin
      TrimOuterwearJoin(Doc,Preset,M);
      { The cut has its own topology, so bind its body proportions by
        surface proximity, just like the independently sewn hem. }
      Origins.Clear;
      OutPrims:=ArrOf(M,'primitives');
      TailorOuterWeights(Doc,M);
      TailIndex:=OutPrims.Count;AddOuterwearPanels(Doc,Preset,M,MatI);
    end;
    if Slot='outer' then AddOuterwearDetails(Doc,Preset,M,Mats);
    if Trousers then AddJeansDetails(Doc,M,Mats,Preset='jeans');
    if(BaseSlot='top')or Trousers then RebuildGarmentNormals(Doc,M);
    Item:=MakeItem(Doc,Name,Slot,Preset,M,Mats);M:=nil;Mats:=nil;
    Item.Add('sourceShapes',Origins);Origins:=nil;
    if Trousers then begin
      Item.Add('surfaceFit',True);
      Item.Add('tintMaterials',TJSONArray.Create([ArrOf(Item,'materials').Integers[0]]));
    end;
    if TailIndex>=0 then Item.Add('tailPrimitive',TailIndex);
    if Slot='outer' then begin
      Item.Add('tintMaterials',TJSONArray.Create([ArrOf(Item,'materials').Integers[0]]));
      Put(Item,'coversArms',TJSONBoolean.Create(True));
      Put(Item,'flutter',TJSONFloatNumber.Create(0.8));
      Put(Item,'stiffness',TJSONFloatNumber.Create(0.55));
    end;
    if Loose then begin
      Item.Add('simulation',True);Item.Add('density',350.0);
      if Trousers then begin
        { Dense denim uses cached pose folds by default. The editor may
          explicitly enable its full mesh solver for loose custom fabrics. }
        Put(Item,'simulation',TJSONBoolean.Create(False));
        Put(Item,'stiffness',TJSONFloatNumber.Create(0.86));
        Put(Item,'flutter',TJSONFloatNumber.Create(0.45));Put(Item,'density',TJSONFloatNumber.Create(420));
      end else if Preset='raincoat' then begin
        Put(Item,'stiffness',TJSONFloatNumber.Create(0.4));
        Put(Item,'flutter',TJSONFloatNumber.Create(0.95));Put(Item,'density',TJSONFloatNumber.Create(190));
      end;
    end;
    Put(Item,'color',TJSONString.Create(Hex));SyncVisibility(Doc);
  finally Weld.Free;M.Free;Mats.Free;Origins.Free end;
end;

procedure ReadBody(Doc: TGlbDoc; const Slot: string; out Body: TBodyPoints;
  out Lo,Hi: TVec3);
var Base,A: TJSONArray; B,P,Attr: TJSONObject; I,J,K,L,C,N,Count: Integer;
  Pos,Joints,Weights: TFloats; Cut: Single;
begin
  Body:=nil;Count:=0;Base:=ArrOf(WardrobeData(Doc),'baseMeshes');
  Lo:=V3(1e20,1e20,1e20);Hi:=V3(-1e20,-1e20,-1e20);
  for I:=0 to CountOf(Base)-1 do begin
    B:=ObjAt(Base,I);
    if BaseRegion(Doc,B.Get('mesh',-1))<>Slot then Continue;
    A:=ArrOf(B,'primitives');
    for J:=0 to CountOf(A)-1 do begin
      P:=ObjAt(A,J);Attr:=ObjOf(P,'attributes');
      if not HasKey(Attr,'JOINTS_0') then Continue;
      Pos:=ReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);N:=Length(Pos) div 3;
      Joints:=ReadAcc(Doc,IntOf(Attr,'JOINTS_0',-1),C);
      Weights:=ReadAcc(Doc,IntOf(Attr,'WEIGHTS_0',-1),C);
      if (Length(Joints)<>N*4) or (Length(Weights)<>N*4) then raise EReadError.Create('Invalid body skin');
      SetLength(Body,Count+N);
      for K:=0 to N-1 do begin
        Body[Count+K].P:=V3(Pos[K*3],Pos[K*3+1],Pos[K*3+2]);
        Lo.X:=Min(Lo.X,Pos[K*3]);Hi.X:=Max(Hi.X,Pos[K*3]);
        Lo.Y:=Min(Lo.Y,Pos[K*3+1]);Hi.Y:=Max(Hi.Y,Pos[K*3+1]);
        Lo.Z:=Min(Lo.Z,Pos[K*3+2]);Hi.Z:=Max(Hi.Z,Pos[K*3+2]);
        for L:=0 to 3 do begin Body[Count+K].J[L]:=Joints[K*4+L];Body[Count+K].W[L]:=Weights[K*4+L] end;
      end;
      Inc(Count,N);
    end;
  end;
  if (Slot='head') and (Count>0) then begin
    Cut:=Lo.Y+0.63*(Hi.Y-Lo.Y);N:=0;
    Lo:=V3(1e20,1e20,1e20);Hi:=V3(-1e20,-1e20,-1e20);
    for K:=0 to Count-1 do if Body[K].P.Y>=Cut then begin
      Body[N]:=Body[K];Inc(N);
      Lo.X:=Min(Lo.X,Body[K].P.X);Hi.X:=Max(Hi.X,Body[K].P.X);
      Lo.Y:=Min(Lo.Y,Body[K].P.Y);Hi.Y:=Max(Hi.Y,Body[K].P.Y);
      Lo.Z:=Min(Lo.Z,Body[K].P.Z);Hi.Z:=Max(Hi.Z,Body[K].P.Z);
    end;
    Count:=N;SetLength(Body,Count);
  end;
  if Count=0 then raise EReadError.Create('Avatar has no body region for automatic clothing binding');
end;

procedure ReadGarmentGeometry(Src: TGlbDoc; MeshIndex: Integer; Prim: TJSONObject;
  out Positions,Normals: TFloats);
var Attr: TJSONObject; I,C,NodeI: Integer; World,Inv: TMat4; P,N: TVec3; Len: Double;
begin
  NodeI:=-1;
  for I:=0 to Src.NodeCount-1 do if IntOf(Src.NodeObj(I),'mesh',-1)=MeshIndex then begin
    if NodeI>=0 then raise EReadError.Create('Apply clothing mesh instances before import');
    NodeI:=I;
  end;
  if NodeI<0 then raise EReadError.Create('Clothing contains an unattached mesh');
  World:=Src.NodeWorldMatrix(NodeI);
  if not M4InvertAffine(World,Inv) then raise EReadError.Create('Clothing has a zero scale');
  Attr:=ObjOf(Prim,'attributes');Positions:=ReadAcc(Src,IntOf(Attr,'POSITION',-1),C);
  if C<>3 then raise EReadError.Create('Clothing needs VEC3 positions');
  Normals:=ReadAcc(Src,IntOf(Attr,'NORMAL',-1),C);
  if (C<>3) or (Length(Normals)<>Length(Positions)) then raise EReadError.Create('Clothing needs vertex normals');
  for I:=0 to Length(Positions) div 3-1 do begin
    P:=M4MulPoint(World,V3(Positions[I*3],Positions[I*3+1],Positions[I*3+2]));
    Positions[I*3]:=P.X;Positions[I*3+1]:=P.Y;Positions[I*3+2]:=P.Z;
    N:=V3(Normals[I*3],Normals[I*3+1],Normals[I*3+2]);
    P:=V3(Inv[0]*N.X+Inv[1]*N.Y+Inv[2]*N.Z,
      Inv[4]*N.X+Inv[5]*N.Y+Inv[6]*N.Z,Inv[8]*N.X+Inv[9]*N.Y+Inv[10]*N.Z);
    Len:=Max(V3Len(P),1e-8);Normals[I*3]:=P.X/Len;Normals[I*3+1]:=P.Y/Len;Normals[I*3+2]:=P.Z/Len;
  end;
end;

procedure ImportClothing(Doc: TGlbDoc; const Path,Slot,Name: string);
var Src: TGlbDoc; Body: TBodyPoints; Lo,Hi,SLo,SHi,Pnt,D: TVec3;
  SrcMeshes,Prims,OutPrims,Mats: TJSONArray;
  Prim,Attr,NewP,NewAttr,M,Item: TJSONObject;
  I,J,K,L,N,Best,MI,MatI,Idx: Integer;
  Positions,Normals,Js,Ws: TFloats; Dist,BestDist,Len,Total: Double;
  Region,Id,Key: string; Scale: TVec3;
begin
  if (Slot<>'top') and (Slot<>'bottom') and (Slot<>'outer') and (Slot<>'head') and (Slot<>'feet') then
    raise EArgumentException.Create('Slot must be top, bottom, outer, head or feet');
  CaptureBase(Doc);Region:=Slot;if Region='outer' then Region:='top';
  ReadBody(Doc,Region,Body,Lo,Hi);Src:=TGlbDoc.Create;M:=nil;Mats:=nil;
  try
    if not Src.LoadFromFile(Path) then raise EReadError.Create('Cannot load clothing GLB');
    if CountOf(ArrOf(Src.Root,'extensionsRequired'))>0 then raise EReadError.Create('Import requires an uncompressed standard GLB');
    SrcMeshes:=ArrOf(Src.Root,'meshes');SLo:=V3(1e20,1e20,1e20);SHi:=V3(-1e20,-1e20,-1e20);
    N:=0;
    for I:=0 to CountOf(SrcMeshes)-1 do begin
      Prims:=ArrOf(ObjAt(SrcMeshes,I),'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        Prim:=ObjAt(Prims,J);
        if IntOf(Prim,'mode',4)<>4 then raise EReadError.Create('Only triangle clothing meshes are supported');
        ReadGarmentGeometry(Src,I,Prim,Positions,Normals);
        Inc(N,Length(Positions) div 3);
        for K:=0 to Length(Positions) div 3-1 do begin
          SLo.X:=Min(SLo.X,Positions[K*3]);SHi.X:=Max(SHi.X,Positions[K*3]);
          SLo.Y:=Min(SLo.Y,Positions[K*3+1]);SHi.Y:=Max(SHi.Y,Positions[K*3+1]);
          SLo.Z:=Min(SLo.Z,Positions[K*3+2]);SHi.Z:=Max(SHi.Z,Positions[K*3+2]);
        end;
      end;
    end;
    if (N=0) or (N>50000) then raise EReadError.Create('Import clothing with 1 to 50000 vertices');
    Scale:=V3((Hi.X-Lo.X+0.02)/Max(0.001,SHi.X-SLo.X),
      (Hi.Y-Lo.Y)/Max(0.001,SHi.Y-SLo.Y),(Hi.Z-Lo.Z+0.025)/Max(0.001,SHi.Z-SLo.Z));
    if Region='top' then Scale.X:=Scale.Y;
    if Region='feet' then begin
      Scale.Y:=Min(Scale.X,Scale.Z);Scale.X:=Scale.Y;Scale.Z:=Scale.Y;
    end;
    if Region='head' then begin
      Scale.Y:=Scale.X;Scale.Z:=Scale.X;Lo.Y:=Lo.Y+0.015;
    end;
    Id:='garment_'+IntToStr(Doc.NodeCount);M:=TJSONObject.Create;OutPrims:=TJSONArray.Create;
    M.Add('primitives',OutPrims);Mats:=TJSONArray.Create;
    for I:=0 to CountOf(SrcMeshes)-1 do begin
      Prims:=ArrOf(ObjAt(SrcMeshes,I),'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        Prim:=ObjAt(Prims,J);Attr:=ObjOf(Prim,'attributes');
        ReadGarmentGeometry(Src,I,Prim,Positions,Normals);N:=Length(Positions) div 3;
        SetLength(Js,N*4);SetLength(Ws,N*4);
        for K:=0 to N-1 do begin
          Pnt:=V3((Positions[K*3]-(SLo.X+SHi.X)*0.5)*Scale.X+(Lo.X+Hi.X)*0.5,
            (Positions[K*3+1]-SLo.Y)*Scale.Y+Lo.Y,
            (Positions[K*3+2]-SLo.Z)*Scale.Z+Lo.Z-0.0125);
          Best:=0;BestDist:=1e30;
          for L:=0 to High(Body) do begin
            D:=V3Sub(Pnt,Body[L].P);Dist:=Sqr(D.X)+Sqr(D.Y)+Sqr(D.Z);
            if Dist<BestDist then begin BestDist:=Dist;Best:=L end;
          end;
          Positions[K*3]:=Pnt.X;Positions[K*3+1]:=Pnt.Y;Positions[K*3+2]:=Pnt.Z;
          Total:=0;for L:=0 to 3 do Total:=Total+Body[Best].W[L];
          if Total<1e-8 then raise EReadError.Create('Body has unweighted vertices');
          for L:=0 to 3 do begin Js[K*4+L]:=Body[Best].J[L];Ws[K*4+L]:=Body[Best].W[L]/Total end;
          Normals[K*3]:=Normals[K*3]/Scale.X;Normals[K*3+1]:=Normals[K*3+1]/Scale.Y;Normals[K*3+2]:=Normals[K*3+2]/Scale.Z;
          Len:=Sqrt(Sqr(Normals[K*3])+Sqr(Normals[K*3+1])+Sqr(Normals[K*3+2]));
          for L:=0 to 2 do Normals[K*3+L]:=Normals[K*3+L]/Max(Len,1e-8);
        end;
        NewP:=TJSONObject.Create;NewAttr:=TJSONObject.Create;NewP.Add('attributes',NewAttr);OutPrims.Add(NewP);
        NewAttr.Add('POSITION',AddAcc(Doc,Positions,3,'VEC3'));NewAttr.Add('NORMAL',AddAcc(Doc,Normals,3,'VEC3'));
        NewAttr.Add('JOINTS_0',AddAcc(Doc,Js,4,'VEC4',True));NewAttr.Add('WEIGHTS_0',AddAcc(Doc,Ws,4,'VEC4'));
        for L:=0 to Attr.Count-1 do begin
          Key:=Attr.Names[L];
          if (Key='TEXCOORD_0') or (Key='TEXCOORD_1') then begin
            Idx:=Doc.CloneAccessorFrom(Src,Attr.Items[L].AsInteger);NewAttr.Add(Key,Idx);
          end;
        end;
        if HasKey(Prim,'indices') then NewP.Add('indices',Doc.CloneAccessorFrom(Src,Prim.Get('indices',-1)));
        MI:=IntOf(Prim,'material',-1);
        if MI>=0 then MatI:=Doc.CloneMaterialFrom(Src,MI) else MatI:=NewMaterial(Doc,Id,'#b8cbd1');
        ObjAt(ArrOf(Doc.Root,'materials'),MatI).Delete('extensions');
        Put(ObjAt(ArrOf(Doc.Root,'materials'),MatI),'name',TJSONString.Create('AvatarCloth_'+Id+'_'+IntToStr(J)));
        Put(ObjAt(ArrOf(Doc.Root,'materials'),MatI),'doubleSided',TJSONBoolean.Create(True));
        Mats.Add(MatI);NewP.Add('material',MatI);
      end;
    end;
    Item:=MakeItem(Doc,Name,Slot,'import',M,Mats);M:=nil;Mats:=nil;
    Item.Add('source',ExtractFileName(Path));SyncVisibility(Doc);
  finally Src.Free;M.Free;Mats.Free end;
end;

procedure ChangeWardrobe(Doc: TGlbDoc; Params: TJSONObject);
var Action,Id,Key: string; Item,O,Pbr: TJSONObject; A: TJSONArray;
  I: Integer; V: Double; Color: TVec3;
begin
  if (Doc=nil) or (Doc.Root=nil) then raise EArgumentException.Create('Open an avatar first');
  Action:=Params.Get('action','list');
  if Action='list' then Exit;
  if Action='options' then begin
    CaptureBase(Doc);O:=WardrobeData(Doc);
    if HasKey(Params,'bareHands')then begin
      if Params.Get('bareHands',False)then EnsureBareHands(Doc);
      Put(O,'bareHands',TJSONBoolean.Create(Params.Get('bareHands',False)));
      A:=WardrobeItems(Doc);
      for I:=0 to CountOf(A)-1 do if ObjAt(A,I).Get('preset','')='bare_hands'then
        Put(ObjAt(A,I),'enabled',TJSONBoolean.Create(Params.Get('bareHands',False)));
    end;
    SyncVisibility(Doc);Exit;
  end;
  if Action='add' then begin AddPreset(Doc,Params.Get('preset','tshirt'),Params.Get('footwear',''));Exit end;
  if Action='import' then begin
    ImportClothing(Doc,Params.Get('path',''),Params.Get('slot','top'),
      Params.Get('name',ChangeFileExt(ExtractFileName(Params.Get('path','')),'')));Exit;
  end;
  Id:=Params.Get('id','');Item:=WardrobeItem(Doc,Id);
  if Item=nil then raise EArgumentException.Create('Unknown garment: '+Id);
  if Action='remove' then begin
    Put(Item,'enabled',TJSONBoolean.Create(False));SyncVisibility(Doc);
    A:=WardrobeItems(Doc);
    for I:=A.Count-1 downto 0 do if ObjAt(A,I)=Item then A.Delete(I);
    Exit;
  end;
  if Action<>'update' then raise EArgumentException.Create('Unknown wardrobe action: '+Action);
  for I:=0 to Params.Count-1 do begin
    Key:=Params.Names[I];
    if (Key='stiffness') or (Key='flutter') or (Key='wind') or (Key='density') then begin
      V:=Params.Items[I].AsFloat;
      if IsNan(V) or IsInfinite(V) or (V<0) or
        ((Key='density') and ((V<80) or (V>900))) or
        ((Key='wind') and (V>20)) or
        (((Key='stiffness') or (Key='flutter')) and (V>1)) then
        raise EArgumentException.Create('Invalid '+Key);
    end;
    if Key='color' then WardrobeColor(Params.Items[I].AsString);
  end;
  for I:=0 to Params.Count-1 do begin
    Key:=Params.Names[I];
    if (Key='name') or (Key='enabled') or (Key='stiffness') or
      (Key='flutter') or (Key='wind') or (Key='coversArms') or (Key='color') or
      (Key='simulation') or (Key='density') then
      Put(Item,Key,Params.Items[I].Clone);
  end;
  if Item.Get('enabled',False) then begin
    A:=WardrobeItems(Doc);
    for I:=0 to CountOf(A)-1 do if (ObjAt(A,I)<>Item) and
      (ObjAt(A,I).Get('slot','')=Item.Get('slot','')) then
        Put(ObjAt(A,I),'enabled',TJSONBoolean.Create(False));
  end;
  if HasKey(Params,'color') then begin
    Color:=MaterialColor(Item.Get('color','#b8cbd1'));A:=ArrOf(Item,'tintMaterials');
    if A=nil then A:=ArrOf(Item,'materials');
    for I:=0 to CountOf(A)-1 do begin
      O:=ObjAt(ArrOf(Doc.Root,'materials'),A.Integers[I]);Pbr:=ObjectChild(O,'pbrMetallicRoughness');
      Put(Pbr,'baseColorFactor',TJSONArray.Create([Color.X,Color.Y,Color.Z,1.0]));
    end;
  end;
  SyncVisibility(Doc);
end;
end.

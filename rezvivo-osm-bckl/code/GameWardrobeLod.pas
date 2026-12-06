unit GameWardrobeLod;
{$mode objfpc}{$H+}
interface
uses AvatarGlbIO;
{ Called under the wardrobe build lock, once per cached outfit. The catalogue
  contains source-vertex maps, never replacement attributes or shaders. }
procedure AttachWardrobeLod(Doc:TGlbDoc);
implementation
uses SysUtils,Classes,fpjson,jsonparser,md5,GltfCore,AvatarWardrobe,
  CastleDownload,CastleLog;
var Catalogue:TJSONObject;CatalogueBytes:TBytes;CatalogueTried,WarningLogged:Boolean;

function LoadCatalogue:Boolean;
var S:TStream;D:TJSONData;
begin
  if not CatalogueTried then begin
    CatalogueTried:=True;D:=nil;
    try
      S:=Download('castle-data:/avatars/wardrobe-lod.json');
      try D:=GetJSON(S) finally S.Free end;
      if not(D is TJSONObject)then raise EReadError.Create('Invalid wardrobe LOD catalogue');
      if(TJSONObject(D).Get('version',0)<>1)or
        (TJSONObject(D).Get('position_hash','')<>'f32-normal-zero-v1')or
        (ArrOf(TJSONObject(D),'parts')=nil)then
        raise EReadError.Create('Unsupported wardrobe LOD catalogue');
      S:=Download('castle-data:/avatars/wardrobe-lod.bin');
      try
        if(S.Size<=0)or(S.Size>16*1024*1024)then raise EReadError.Create('Invalid wardrobe LOD size');
        SetLength(CatalogueBytes,S.Size);S.ReadBuffer(CatalogueBytes[0],Length(CatalogueBytes));
      finally S.Free end;
      Catalogue:=TJSONObject(D);D:=nil;
    finally D.Free end;
  end;
  Result:=Catalogue<>nil;
end;

function FindPart(Doc:TGlbDoc;Prim:TJSONObject;const Preset:string;Ordinal:Integer):TJSONObject;
var Pos,Raw:TWardrobeFloats;Ix:array of Cardinal;A:TJSONArray;
  Attr,P:TJSONObject;I,C,N:Integer;Bits:Cardinal;PH,IH:string;
begin
  Result:=nil;Attr:=ObjOf(Prim,'attributes');
  if not HasKey(Attr,'JOINTS_0')then Exit;
  Pos:=WardrobeReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
  if(C<>3)or(Length(Pos)=0)then Exit;
  N:=Length(Pos)div 3;
  for I:=0 to High(Pos)do begin
    Move(Pos[I],Bits,4);
    { Signed zero/denormals are immaterial at symmetry planes. Every other
      float must match exactly; changing garment topology falls back safely. }
    if(Bits and $7f800000)=0 then Pos[I]:=0;
  end;
  PH:=MD5Print(MD5Buffer(Pos[0],Length(Pos)*SizeOf(Single)));
  Raw:=WardrobeReadAcc(Doc,IntOf(Prim,'indices',-1),C);
  if(C<>1)or(Length(Raw)=0)then Exit;
  SetLength(Ix,Length(Raw));
  for I:=0 to High(Ix)do begin
    if(Raw[I]<0)or(Raw[I]>=N)or(Frac(Raw[I])<>0)then Exit;
    Ix[I]:=Trunc(Raw[I]);
  end;
  IH:=MD5Print(MD5Buffer(Ix[0],Length(Ix)*4));
  A:=ArrOf(Catalogue,'parts');
  for I:=0 to A.Count-1 do begin
    P:=ObjAt(A,I);
    if(StrOf(P,'preset','')=Preset)and(IntOf(P,'primitive',-1)=Ordinal)and
      (IntOf(P,'source_vertices',0)=N)and(IntOf(P,'source_indices',0)=Length(Ix))and
      (StrOf(P,'position_md5','')=PH)and(StrOf(P,'index_md5','')=IH)then Exit(P);
  end;
end;

procedure AppendPart(Data:TMemoryStream;Shapes:TJSONArray;P:TJSONObject;const Name:string);
var Levels,NewLevels:TJSONArray;S,L,NewLevel:TJSONObject;I,J,V,N,Offset,Bytes:Integer;
begin
  Levels:=ArrOf(P,'levels');
  if CountOf(Levels)<>2 then raise EReadError.Create('Invalid wardrobe LOD levels');
  { Validate both levels before adding anything to the generated document. }
  for I:=0 to 1 do begin
    L:=ObjAt(Levels,I);V:=IntOf(L,'vertices',0);N:=IntOf(L,'indices',0);
    Offset:=IntOf(L,'offset',-1);
    if(V<=0)or(V>IntOf(P,'source_vertices',0))or(N<3)or(N mod 3<>0)or
      (N>IntOf(P,'source_indices',0))or(Offset<0)or
      (Int64(Offset)+(Int64(V)+N)*4>Length(CatalogueBytes))then
      raise EReadError.Create('Invalid wardrobe LOD range');
    for J:=0 to V-1 do
      if U32(CatalogueBytes,Offset+J*4)>=Cardinal(IntOf(P,'source_vertices',0))then
        raise EReadError.Create('Invalid wardrobe LOD source vertex');
    for J:=0 to N-1 do
      if U32(CatalogueBytes,Offset+(V+J)*4)>=Cardinal(V)then
        raise EReadError.Create('Invalid wardrobe LOD index');
  end;
  S:=TJSONObject.Create(['name',Name,'source_vertices',P.Get('source_vertices',0),
    'source_indices',P.Get('source_indices',0)]);
  Shapes.Add(S);NewLevels:=TJSONArray.Create;S.Add('levels',NewLevels);
  for I:=0 to 1 do begin
    L:=ObjAt(Levels,I);Bytes:=(L.Get('vertices',0)+L.Get('indices',0))*4;
    NewLevel:=TJSONObject(L.Clone);NewLevel.Integers['offset']:=Data.Size;NewLevels.Add(NewLevel);
    Data.WriteBuffer(CatalogueBytes[L.Get('offset',0)],Bytes);
  end;
end;

procedure AttachCore(Doc:TGlbDoc);
var Extra,OldInfo,Info,View,Item,Mesh,P:TJSONObject;
  Shapes,Items,Prims,Views:TJSONArray;Data:TMemoryStream;
  I,J,K,N,OldCount,Offset,Bytes:Integer;Name:string;
begin
  if not LoadCatalogue then Exit;
  Extra:=ObjOf(Doc.Root,'extras');if Extra=nil then Exit;
  OldInfo:=ObjOf(Extra,'riderLod');
  Views:=ArrOf(Doc.Root,'bufferViews');if Views=nil then Exit;
  Info:=nil;Data:=TMemoryStream.Create;
  try
    if OldInfo<>nil then begin
      if OldInfo.Get('version',0)<>1 then Exit;
      View:=ObjAt(Views,OldInfo.Get('bufferView',-1));
      Offset:=IntOf(View,'byteOffset',0);Bytes:=IntOf(View,'byteLength',-1);
      if(View=nil)or(IntOf(View,'buffer',-1)<>0)or(Offset<0)or(Bytes<0)or
        (Int64(Offset)+Bytes>Length(Doc.Bin))then Exit;
      if Bytes>0 then Data.WriteBuffer(Doc.Bin[Offset],Bytes);
      Info:=TJSONObject(OldInfo.Clone);
    end else Info:=TJSONObject.Create(['version',1,'shapes',TJSONArray.Create]);
    Shapes:=ArrOf(Info,'shapes');if Shapes=nil then Exit;OldCount:=Shapes.Count;
    Items:=WardrobeItems(Doc);
    for I:=0 to CountOf(Items)-1 do begin
      Item:=ObjAt(Items,I);if(Item=nil)or not Item.Get('enabled',False)then Continue;
      N:=IntOf(ObjAt(ArrOf(Doc.Root,'nodes'),Item.Get('node',-1)),'mesh',-1);
      Mesh:=ObjAt(ArrOf(Doc.Root,'meshes'),N);Prims:=ArrOf(Mesh,'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        if Shapes.Count>=256 then Break;
        Name:=StrOf(Mesh,'name','');if Name=''then Continue;
        if Prims.Count>1 then Name:=Name+'_Primitive'+IntToStr(J);
        K:=0;while(K<Shapes.Count)and(StrOf(ObjAt(Shapes,K),'name','')<>Name)do Inc(K);
        if K<Shapes.Count then Continue;
        P:=FindPart(Doc,ObjAt(Prims,J),Item.Get('preset',''),J);
        if P<>nil then AppendPart(Data,Shapes,P,Name);
      end;
    end;
    if Shapes.Count=OldCount then Exit;
    { AppendBytes may resize Doc.Bin: the separate stream owns this source. }
    Offset:=Doc.AppendBytes(Data.Memory^,Data.Size);
    N:=Views.Count;Views.Add(TJSONObject.Create(['buffer',0,'byteOffset',Offset,'byteLength',Data.Size]));
    Info.Integers['bufferView']:=N;
    if Extra.Find('riderLod')<>nil then Extra.Delete('riderLod');
    Extra.Add('riderLod',Info);Info:=nil;
  finally Info.Free;Data.Free end;
end;

procedure AttachWardrobeLod(Doc:TGlbDoc);
begin
  try AttachCore(Doc)
  except
    on E:EOutOfMemory do raise;
    on E:Exception do if not WarningLogged then begin
      WarningLogged:=True;
      WritelnLog('Wardrobe LOD','Full detail fallback: '+E.Message);
    end;
  end;
end;
finalization
  Catalogue.Free;
end.

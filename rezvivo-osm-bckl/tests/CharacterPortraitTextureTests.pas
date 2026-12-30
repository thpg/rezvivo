program CharacterPortraitTextureTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleFilesUtils, CastleUriUtils, CastleImages, X3DNodes, X3DLoad,
  CharacterPortraitTexture;
type
  TLook = class
    Portrait: TPhysicalMaterialNode;
    procedure Material(Node: TX3DNode);
    function Image(Root: TX3DNode): TAbstractTexture2DNode;
  end;

procedure Check(Condition: Boolean; const Why: String);
begin
  if not Condition then raise Exception.Create(Why);
end;

procedure TLook.Material(Node: TX3DNode);
begin
  if not (TAppearanceNode(Node).Material is TPhysicalMaterialNode) then Exit;
  if Pos('anatomicalportrait',LowerCase(Node.X3DName+' '+TAppearanceNode(Node).Material.X3DName)) <> 0 then
    Portrait := TPhysicalMaterialNode(TAppearanceNode(Node).Material);
end;

function TLook.Image(Root: TX3DNode): TAbstractTexture2DNode;
begin
  Portrait := nil;
  Root.EnumerateNodes(TAppearanceNode, @Material, False);
  Check(Portrait <> nil,'portrait');
  Result := Portrait.FdBaseTexture.Value as TAbstractTexture2DNode;
end;

function TestShape: TX3DNode;
var App: TAppearanceNode; M: TPhysicalMaterialNode; P: TPixelTextureNode;
begin
  App := TAppearanceNode.Create;
  M := TPhysicalMaterialNode.Create('Head_AnatomicalPortrait - CC0');
  App.Material := M;
  P := TPixelTextureNode.Create;
  P.FdImage.Value := LoadImage('castle-data:/avatars/portrait-cc0.png');
  P.FdImage.Value.FlipVertical;
  P.RepeatS := False;
  M.BaseTexture := P;
  Result := App;
end;

var
  Cache: TCharacterPortraitCache;
  Look: TLook;
  Template,A,B,C,Original: TX3DNode;
  P,Q: TAbstractTexture2DNode;
  Old,Local: TCastleImage;
  RepeatS,RepeatT: Boolean;
begin
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
  Look := TLook.Create;
  Cache := TCharacterPortraitCache.Create;
  if ParamCount > 0 then Template := LoadNode(FilenameToUriSafe(ExpandFileName(ParamStr(1))))
  else Template := TestShape;
  Original := Template.DeepCopy;
  C := Template.DeepCopy;
  Cache.Apply(Template);
  A := Template.DeepCopy; B := Template.DeepCopy;
  try
    P := Look.Image(Original);
    Old := TPixelTextureNode(P).FdImage.Value;
    RepeatS:=P.RepeatS; RepeatT:=P.RepeatT;
    Local:=TPixelTextureNode(Look.Image(C)).FdImage.Value;
    PByte(Local.RawPixels)^:=PByte(Local.RawPixels)^ xor 1;
    Cache.Apply(C);
    P:=Look.Image(A); Q:=Look.Image(B);
    Check((P is TImageTextureNode) and (Q is TImageTextureNode),'matched portraits');
    Check((P.RepeatS=RepeatS) and (P.RepeatT=RepeatT),'wrapping');
    Check(P<>Q,'mutable texture nodes');
    Check(Look.Image(C) is TPixelTextureNode,'changed one byte');
    Check((P.TextureImage<>nil) and (P.TextureImage=Q.TextureImage),'shared pixel data');
    Check(CompareMem(Old.RawPixels, TCastleImage(P.TextureImage).RawPixels, Old.Size),'source pixels');
    FreeAndNil(Cache);
    Local:=Old.MakeCopy;
    PByte(Local.RawPixels)^:=PByte(Local.RawPixels)^ xor 1;
    SetCharacterImage(TImageTextureNode(P), Local);
    Check(P.TextureImage<>Q.TextureImage,'separate after painting');
    Check(P.TextureUsedFullUrl='','private painted texture');
    Check(CompareMem(Old.RawPixels, TCastleImage(Q.TextureImage).RawPixels, Old.Size),'unpainted peer');
    FreeAndNil(A);
    Q.IsTextureLoaded:=False;
    Check(CompareMem(Old.RawPixels, TCastleImage(Q.TextureImage).RawPixels, Old.Size),'reload');
    WriteLn('PASS portrait sharing, independent paint, wrapping, owner lifetime and reload');
  finally
    A.Free; B.Free; C.Free; Template.Free; Original.Free;
    Cache.Free; Look.Free;
  end;
end.

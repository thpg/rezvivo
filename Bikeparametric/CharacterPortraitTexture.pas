unit CharacterPortraitTexture;

{$mode objfpc}{$H+}

{ Share the optional CC0 portrait via the engine image and GL caches.
  Each actor keeps its own texture node and sampler. Imported/custom
  portraits are eligible only if the decoded pixels match exactly. }

interface

uses Classes, SysUtils, X3DNodes, CastleImages;

type
  TCharacterPortraitCache = class
  private
    FTemplate: TImageTextureNode;
    FChecked: Boolean;
    FCandidates: array of TPhysicalMaterialNode;
    procedure Collect(Node: TX3DNode);
    function Match(P: TPixelTextureNode): Boolean;
  public
    procedure Apply(Root: TX3DNode);
    destructor Destroy; override;
  end;

procedure SetCharacterImage(Node: TImageTextureNode; Image: TCastleImage);

implementation

uses CastleUriUtils;

const
  PortraitUrl = 'castle-data:/avatars/portrait-cc0.png';

type
  TCharacterPortraitNode = class(TImageTextureNode)
  public
    procedure UseLocalPixels;
  end;

procedure TCharacterPortraitNode.UseLocalPixels;
begin
  { LoadFromImage('') deliberately retains the last URL. A painted copy must
    never identify itself as the original when the renderer reloads it. }
  FTextureUsedFullUrl := '';
  FdUrl.Items.Clear;
end;

procedure SetCharacterImage(Node: TImageTextureNode; Image: TCastleImage);
begin
  if Node is TCharacterPortraitNode then
    TCharacterPortraitNode(Node).UseLocalPixels;
  Node.LoadFromImage(Image, True, '');
end;

procedure TCharacterPortraitCache.Collect(Node: TX3DNode);
var M: TPhysicalMaterialNode;
begin
  if not (TAppearanceNode(Node).Material is TPhysicalMaterialNode) then Exit;
  M := TPhysicalMaterialNode(TAppearanceNode(Node).Material);
  if (Pos('anatomicalportrait', LowerCase(Node.X3DName+' '+M.X3DName)) = 0) or
     not (M.FdBaseTexture.Value is TPixelTextureNode) then Exit;
  SetLength(FCandidates, Length(FCandidates)+1);
  FCandidates[High(FCandidates)] := M;
end;

function TCharacterPortraitCache.Match(P: TPixelTextureNode): Boolean;
var A, B: TCastleImage;
begin
  Result := False;
  A := P.FdImage.Value;
  if (A = nil) or (A.Width <> 2048) or (A.Height <> 2048) or
     (A.Depth <> 1) or (A.RawPixels = nil) then Exit;
  if not FChecked then
  begin
    FChecked := True;
    if UriExists(PortraitUrl) <> ueFile then Exit;
    FTemplate := TImageTextureNode.Create;
    FTemplate.FlipVertically := True;
    FTemplate.SetUrl([PortraitUrl]);
    if not (FTemplate.TextureImage is TCastleImage) then
      FreeAndNil(FTemplate);
  end;
  if FTemplate = nil then Exit;
  B := TCastleImage(FTemplate.TextureImage);
  Result := (A.ClassType = B.ClassType) and (A.Width = B.Width) and
    (A.Height = B.Height) and (A.Depth = B.Depth) and (A.Size = B.Size) and
    (B.RawPixels <> nil) and CompareMem(A.RawPixels, B.RawPixels, A.Size);
end;

procedure TCharacterPortraitCache.Apply(Root: TX3DNode);
var M: TPhysicalMaterialNode; P: TPixelTextureNode; T: TCharacterPortraitNode;
begin
  if Root = nil then Exit;
  { Walk first. Replacing the base texture can destroy the last reference
    to the old node, so never modify children from the traversal callback. }
  try
    Root.EnumerateNodes(TAppearanceNode, @Collect, False);
    for M in FCandidates do
    begin
      if not (M.FdBaseTexture.Value is TPixelTextureNode) then Continue;
      P := TPixelTextureNode(M.FdBaseTexture.Value);
      if not Match(P) then Continue;
      T := TCharacterPortraitNode.Create(P.X3DName);
      try
        T.RepeatS := P.RepeatS;
        T.RepeatT := P.RepeatT;
        T.FdTextureProperties.AssignValue(P.FdTextureProperties);
        T.FlipVertically := True;
        T.SetUrl([PortraitUrl]);
        M.BaseTexture := T;
      finally
        T.FreeIfUnused;
      end;
    end;
  finally
    FCandidates := nil;
  end;
end;

destructor TCharacterPortraitCache.Destroy;
begin
  FTemplate.Free;
  inherited;
end;

end.

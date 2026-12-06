unit RiderCorrectiveData;

{$mode objfpc}{$H+}

{ Storage only, shared by the editor and renderer. Atlas data is indexed by
  mesh vertex, not by the serialized GLB size. Node/contact/material edits
  and JSON formatting do not invalidate it. }
interface

uses Classes, SysUtils, fpjson;

function OpenRiderCorrectiveData(const ModelPath: string;
  out Metadata: TJSONObject): TMemoryStream;
{ Shared bounded GLB reader for authored per-vertex data blocks. The returned
  stream has an independent cursor, but its contents/Memory are read-only. }
function OpenRiderEmbeddedData(const ModelPath, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
function ReadRiderExtra(const ModelPath, Key:string):TJSONObject;
procedure EmbedRiderCorrectiveData(Root: TJSONObject; var Bin: TBytes;
  const SourcePath: string);

implementation

uses jsonparser, GltfCore, CharacterAssetLibrary;

const AtlasKey = 'riderPoseAtlas';

function ReadRiderExtra(const ModelPath,Key:string):TJSONObject;
begin
  Result := CharacterExtra(ModelPath, Key);
end;

function ReadMetadata(const Path: string): TJSONObject;
var S: TStringList; D: TJSONData;
begin
  S := TStringList.Create;
  try
    S.LoadFromFile(Path);
    D := GetJSON(S.Text);
  finally S.Free end;
  if not (D is TJSONObject) then
  begin
    D.Free;
    raise EReadError.Create('Invalid avatar corrective metadata');
  end;
  Result := TJSONObject(D);
end;

function OpenSidecar(const ModelPath: string;
  out Metadata: TJSONObject): TMemoryStream;
begin
  Result := nil;
  Metadata := nil;
  if not FileExists(ChangeFileExt(ModelPath, '.pose.json')) then Exit;
  Metadata := ReadMetadata(ChangeFileExt(ModelPath, '.pose.json'));
  try
    Result := TMemoryStream.Create;
    Result.LoadFromFile(ChangeFileExt(ModelPath, '.pose.bin'));
  except
    FreeAndNil(Result);
    FreeAndNil(Metadata);
    raise;
  end;
end;

function OpenRiderEmbeddedData(const ModelPath, Key: string;
  out Metadata: TJSONObject): TMemoryStream;
var Legacy: TJSONObject;
begin
  Result := CharacterDataReader(ModelPath, Key, Metadata);
  if (Result = nil) and (Key = AtlasKey) then begin
    { Old sidecars are valid only for a model that explicitly requests them. }
    Legacy := CharacterExtra(ModelPath, 'poseCorrectives');
    try
      if Legacy <> nil then Result := OpenSidecar(ModelPath, Metadata);
    finally Legacy.Free end;
  end;
end;

function OpenRiderCorrectiveData(const ModelPath: string;
  out Metadata: TJSONObject): TMemoryStream;
begin
  Result := OpenRiderEmbeddedData(ModelPath, AtlasKey, Metadata);
end;

procedure EmbedRiderCorrectiveData(Root: TJSONObject; var Bin: TBytes;
  const SourcePath: string);
var
  Extras, Metadata, View, Buffer: TJSONObject;
  Views, Buffers: TJSONArray;
  Data: TMemoryStream;
  Offset, N: Integer;
begin
  Extras := ObjOf(Root, 'extras');
  if (Extras = nil) or (ObjOf(Extras, AtlasKey) <> nil) or
     (ObjOf(Extras, 'poseCorrectives') = nil) then Exit;
  Data := OpenSidecar(SourcePath, Metadata);
  if Data = nil then Exit;
  try
    if (Data.Size <= 0) or (Data.Size > High(Integer) - Length(Bin) - 4) then
      raise EReadError.Create('Invalid avatar corrective data size');
    Views := ArrOf(Root, 'bufferViews');
    Buffers := ArrOf(Root, 'buffers');
    Buffer := ObjAt(Buffers, 0);
    if (Views = nil) or (Buffer = nil) then
      raise EReadError.Create('Missing avatar GLB buffers');
    Offset := (Length(Bin) + 3) and not 3;
    N := Data.Size;
    SetLength(Bin, Offset + N);
    Move(Data.Memory^, Bin[Offset], N);
    View := TJSONObject.Create;
    View.Add('buffer', 0); View.Add('byteOffset', Offset); View.Add('byteLength', N);
    Metadata.Delete('glb_bytes');
    Metadata.Add('bufferView', Views.Count);
    Views.Add(View);
    Buffer.Delete('byteLength'); Buffer.Add('byteLength', Length(Bin));
    Extras.Add(AtlasKey, Metadata); Metadata := nil;
  finally
    Metadata.Free; Data.Free;
  end;
end;

end.

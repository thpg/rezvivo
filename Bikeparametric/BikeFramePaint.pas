{ Two-colour graphics are ordinary diffuse textures, shared by content identity.
  No extra geometry, shader permutations, overlays or per-frame CPU work.
  Four recent CPU palettes are retained; scene nodes own independent copies,
  and CGE shares their GPU texture by the immutable internal URL. }
unit BikeFramePaint;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes;
const BikeFramePaintTextureName='BikeFramePaintTexture';
function BikeFramePaintUV(Tube:Integer;Along,Circumference:Single):TVector2;
function CreateBikeFramePaintTexture(const Primary,Accent:TVector3;
  Enabled:Boolean;Pattern:Integer):TImageTextureNode;
procedure UpdateBikeFramePaintTexture(Texture:TImageTextureNode;
  const Primary,Accent:TVector3;Enabled:Boolean;Pattern:Integer);
implementation
uses Classes,SysUtils,Math,CastleImages;
{$I BikeFramePaintData.inc}
const Width=1024;Height=1024;CacheSize=4;
  RowStart:array[0..10]of Integer=(0,256,384,512,576,608,656,704,832,960,992);
  RowHeight:array[0..10]of Integer=(256,128,128,64,32,48,48,128,128,32,32);
type TPaletteEntry=record Key:string;Image:TRGBImage;Age:QWord end;
var Masks:array[0..2]of TGrayscaleImage;
    Cache:array[0..CacheSize-1]of TPaletteEntry;Clock:QWord;

function BikeFramePaintUV(Tube:Integer;Along,Circumference:Single):TVector2;
begin
  Tube:=EnsureRange(Tube,0,10);
  Result:=Vector2((2+Along*(Width-4))/Width,
    (RowStart[Tube]+2+Circumference*(RowHeight[Tube]-4))/Height);
end;

procedure LoadMask(Pattern:Integer;const Data:array of Byte);
var Stream:TMemoryStream;
begin
  if Masks[Pattern]<>nil then Exit;
  Stream:=TMemoryStream.Create;
  try
    Stream.WriteBuffer(Data[0],Length(Data));Stream.Position:=0;
    Masks[Pattern]:=TGrayscaleImage(LoadImage(Stream,'image/png',[TGrayscaleImage]));
  finally Stream.Free end;
end;

function ColorByte(V:Single):Byte;
begin
  if IsNan(V)or IsInfinite(V)then V:=0;
  Result:=EnsureRange(Round(EnsureRange(V,0,1)*255),0,255);
end;

function PaletteKey(const P,A:TVector3Byte;Pattern:Integer):String;
begin
  Result:='castle-internal:/bike/paint-v2/'+IntToStr(Pattern)+'/'+
    IntToHex(P.X,2)+IntToHex(P.Y,2)+IntToHex(P.Z,2)+'-'+
    IntToHex(A.X,2)+IntToHex(A.Y,2)+IntToHex(A.Z,2);
end;

function PaletteImage(const Key:string;const P,A:TVector3Byte;Pattern:Integer):TRGBImage;
var I,Slot,X,Y:Integer;Oldest:QWord;M:Byte;Pixel:TVector3Byte;
begin
  Inc(Clock);Slot:=0;Oldest:=High(QWord);
  for I:=0 to High(Cache)do begin
    if Cache[I].Key=Key then begin Cache[I].Age:=Clock;Exit(Cache[I].Image)end;
    if Cache[I].Age<Oldest then begin Oldest:=Cache[I].Age;Slot:=I end;
  end;
  if Pattern<0 then begin
    Result:=TRGBImage.Create(2,2);
    for Y:=0 to 1 do for X:=0 to 1 do Result.PixelPtr(X,Y)^:=P;
  end else begin
    case Pattern of
      0:LoadMask(0,BikePaintMask0);
      1:LoadMask(1,BikePaintMask1);
      2:LoadMask(2,BikePaintMask2);
    end;
    Result:=TRGBImage.Create(Width,Height);
    for Y:=0 to Height-1 do for X:=0 to Width-1 do begin
      M:=Masks[Pattern].PixelPtr(X,Y)^;
      Pixel:=Vector3Byte((Integer(P.X)*(255-M)+Integer(A.X)*M+127)div 255,
        (Integer(P.Y)*(255-M)+Integer(A.Y)*M+127)div 255,
        (Integer(P.Z)*(255-M)+Integer(A.Z)*M+127)div 255);
      Result.PixelPtr(X,Y)^:=Pixel;
    end;
  end;
  FreeAndNil(Cache[Slot].Image);
  Cache[Slot].Image:=Result;Cache[Slot].Key:=Key;Cache[Slot].Age:=Clock;
end;

procedure UpdateBikeFramePaintTexture(Texture:TImageTextureNode;
  const Primary,Accent:TVector3;Enabled:Boolean;Pattern:Integer);
var P,A:TVector3Byte;Key:String;
begin
  P:=Vector3Byte(ColorByte(Primary.X),ColorByte(Primary.Y),ColorByte(Primary.Z));
  A:=Vector3Byte(ColorByte(Accent.X),ColorByte(Accent.Y),ColorByte(Accent.Z));
  Pattern:=EnsureRange(Pattern,0,2);
  if not Enabled then begin Pattern:=-1;A:=P end;
  Key:=PaletteKey(P,A,Pattern);
  if(Texture.FdUrl.Items.Count=1)and(Texture.FdUrl.Items[0]=Key)then Exit;
  Texture.LoadFromImage(PaletteImage(Key,P,A,Pattern),False,Key);
end;

function CreateBikeFramePaintTexture(const Primary,Accent:TVector3;
  Enabled:Boolean;Pattern:Integer):TImageTextureNode;
var Props:TTexturePropertiesNode;
begin
  Result:=TImageTextureNode.Create;Result.X3DName:=BikeFramePaintTextureName;
  try
    Props:=TTexturePropertiesNode.Create;
    Props.GenerateMipMaps:=True;
    Props.FdMinificationFilter.Value:='AVG_PIXEL_AVG_MIPMAP';
    Props.FdMagnificationFilter.Value:='AVG_PIXEL';
    Result.FdTextureProperties.Value:=Props;Result.RepeatS:=False;Result.RepeatT:=False;
    UpdateBikeFramePaintTexture(Result,Primary,Accent,Enabled,Pattern);
  except Result.Free;raise end;
end;

procedure ReleaseCache;
var I:Integer;
begin
  for I:=0 to High(Cache)do FreeAndNil(Cache[I].Image);
  for I:=0 to High(Masks)do FreeAndNil(Masks[I]);
end;
finalization
  ReleaseCache;
end.

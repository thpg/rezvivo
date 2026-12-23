unit GameScreenshotPng;
{$mode objfpc}{$H+}

interface

uses Classes, CastleImages;

{ The caller owns an RGB readback from CGE. Each encoder uses its own
  buffers and writer. No window, GL context or shared image services here.
  When both outputs are requested, the file and reply use one PNG. }
procedure EncodeScreenshotPng(Image: TRGBImage; const FileName: String;
  InlinePng: TMemoryStream = nil);

implementation

uses SysUtils, FPImage, FPWritePNG, ZStream;

type
  TTopDownImage = class(TFPCompactImgRGB8Bit)
    procedure InitRows(Image: TRGBImage);
  end;

procedure TTopDownImage.InitRows(Image: TRGBImage);
var
  Y: Integer;
  Src, Dest: PByte;
  Pitch: SizeInt;
begin
  Pitch:=SizeInt(Width)*SizeOf(TFPCompactImgRGB8BitValue);
  Src:=PByte(Image.RawPixels)+(Height-1)*Pitch;
  Dest:=PByte(FData);
  for Y:=0 to Height-1 do
  begin
    Move(Src^,Dest^,Pitch);
    Inc(Dest,Pitch);
    Dec(Src,Pitch);
  end;
end;

procedure EncodeScreenshotPng(Image: TRGBImage; const FileName: String;
  InlinePng: TMemoryStream);
var
  Writer: TFPWriterPNG;
  Pixels: TTopDownImage;
  Output: TFileStream;
begin
  if (InlinePng=nil) and (FileName='') then Exit;
  Pixels:=TTopDownImage.Create(Image.Width,Image.Height);
  try
    Pixels.InitRows(Image);
    Writer:=TFPWriterPNG.Create;
    try
      Writer.UseAlpha:=False;
      Writer.WordSized:=False;
      Writer.CompressionLevel:=clFastest;
      if InlinePng<>nil then
      begin
        InlinePng.Size:=0;
        Pixels.SaveToStream(InlinePng,Writer);
        InlinePng.Position:=0;
      end;
      if FileName<>'' then
      begin
        Output:=TFileStream.Create(FileName,fmCreate);
        try
          if InlinePng=nil then
            Pixels.SaveToStream(Output,Writer)
          else begin
            Output.CopyFrom(InlinePng,InlinePng.Size);
            InlinePng.Position:=0;
          end;
        finally Output.Free end;
      end;
    finally Writer.Free end;
  finally Pixels.Free end;
end;

end.

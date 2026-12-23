program ScreenshotPngTests;

{$mode objfpc}{$H+}

uses
  Classes, SysUtils, CastleImages, GameScreenshotPng, fpjson, McpRegistry;

type
  TProbe = class(TMcpReplyJob)
    procedure Finish(Reply: TJSONObject); override;
    destructor Destroy; override;
  end;

var
  Finished, Released, Checks: Integer;

procedure Check(Ok: Boolean; const Reason: String);
begin
  if not Ok then raise Exception.Create(Reason);
  Inc(Checks);
end;

procedure TProbe.Finish(Reply: TJSONObject);
begin
  Inc(Finished);
  Reply.Add('ok',True);
end;

destructor TProbe.Destroy;
begin
  Inc(Released);
  inherited;
end;

procedure RoundTrip(W,H: Integer);
var
  Frame: TRGBImage;
  Image: TCastleImage;
  Png: TMemoryStream;
  P: PByte;
  I: SizeInt;
begin
  Frame:=TRGBImage.Create(W,H);
  try
    P:=Frame.RawPixels;
    for I:=0 to W*H*3-1 do
      P[I]:=(I*37+(I div W)*3+(I div 233)*7) and 255;
    Png:=TMemoryStream.Create;
    try
      EncodeScreenshotPng(Frame,'',Png);
      Check((Png.Size>40) and (Png.Position=0),'missing PNG data');
      Image:=LoadImage(Png,'image/png',[TRGBImage]);
      try
        Check((Image.Width=W) and (Image.Height=H),'resolution changed');
        Check(CompareMem(Image.RawPixels,P,W*H*3),'RGB channel, row size or orientation changed');
      finally Image.Free end;
    finally Png.Free end;
  finally Frame.Free end;
end;

var
  R: TMcpCommandResult;
  Direct: TJSONObject;
begin
  RoundTrip(1,1);
  RoundTrip(3,7);
  RoundTrip(257,61);
  RoundTrip(1920,1066);
  R:=TMcpCommandResult.Create;
  try
    CompleteMcpReply(R,TProbe.Create);
    Check((Finished=0) and (Released=0),'job ran on capture');
    R.Finish;
    R.Finish;
    Check(R.Get('ok',False) and (Finished=1) and (Released=1),'job completion count');
  finally R.Free end;
  R:=TMcpCommandResult.Create;
  try CompleteMcpReply(R,TProbe.Create) finally R.Free end;
  Check((Finished=1) and (Released=2),'discarded reply leaked work');
  Direct:=TJSONObject.Create;
  try
    CompleteMcpReply(Direct,TProbe.Create);
    Check(Direct.Get('ok',False) and (Finished=2) and (Released=3),'direct command must be synchronous');
  finally Direct.Free end;
  Writeln('PASS ',Checks,' screenshot RGB and reply ownership checks');
end.

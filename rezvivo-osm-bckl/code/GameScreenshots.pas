unit GameScreenshots;
{$mode objfpc}{$H+}{$codepage UTF8}

interface

uses Classes, CastleUIControls;

{ Window-owned shortcut and non-modal feedback, shared by menus and rides. }
function CreateGameScreenshotControl(AOwner: TComponent): TCastleUserInterface;

implementation

uses SysUtils, CastleKeysMouse, CastleNotifications, CastleImages, GameScreenshotPng,
  AppRuntimePaths, UiTranslations, DebugLog;

type
  TScreenshotWriter = class(TThread)
  protected
    procedure Execute; override;
  public
    Image: TRGBImage;
    FileName, Error: String;
    destructor Destroy; override;
  end;

  TGameScreenshotControl = class(TCastleUserInterface)
  private
    FSaving: Boolean;
    FNotification: TCastleNotifications;
    FWriter: TScreenshotWriter;
    procedure FinishSave;
    procedure ReportError(const MessageText: String);
    procedure SaveScreenshot;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    function Press(const Event: TInputPressRelease): Boolean; override;
  end;

procedure TScreenshotWriter.Execute;
begin
  if Image=nil then Exit;
  try
    EncodeScreenshotPng(Image,FileName);
  except
    on E: Exception do Error:=E.Message;
  end;
end;

destructor TScreenshotWriter.Destroy;
begin
  { TThread.Destroy joins an unfinished encoder before releasing its input.
    The worker never calls Synchronize and never refers to the control. }
  inherited;
  Image.Free;
end;

destructor TGameScreenshotControl.Destroy;
begin
  FreeAndNil(FWriter);
  inherited;
end;

procedure TGameScreenshotControl.ReportError(const MessageText: String);
begin
  FNotification.Timeout:=8;
  FNotification.Show(Format(UiText('Could not save screenshot: %s'),[MessageText]));
  Logger.Warning('[Screenshot] '+MessageText);
end;

procedure TGameScreenshotControl.FinishSave;
begin
  if (FWriter=nil) or not FWriter.Finished then Exit;
  try
    if FWriter.Error<>'' then
      ReportError(FWriter.Error)
    else begin
      FNotification.Timeout:=4;
      FNotification.Show(Format(UiText('Screenshot saved: %s'),[FWriter.FileName]));
      Logger.Info('[Screenshot] '+FWriter.FileName);
    end;
  finally FreeAndNil(FWriter) end;
end;

procedure TGameScreenshotControl.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  FinishSave;
end;

constructor TGameScreenshotControl.Create(AOwner: TComponent);
begin
  inherited;
  Name := 'ScreenshotShortcut';
  FullSize := True;
  KeepInFront := True;
  FNotification := TCastleNotifications.Create(Self);
  FNotification.Name := 'ScreenshotNotification';
  FNotification.CapturesEvents := False;
  FNotification.Anchor(hpMiddle);
  FNotification.Anchor(vpTop, -120);
  FNotification.TextAlignment := hpMiddle;
  FNotification.FontSize := 18;
  FNotification.MaxMessages := 3;
  FNotification.Timeout := 4;
  InsertFront(FNotification);
end;

procedure TGameScreenshotControl.SaveScreenshot;
var
  Directory, BaseName, FileName: String;
  Suffix: Integer;
begin
  if FSaving or (Container = nil) then Exit;
  FinishSave;
  if FWriter<>nil then Exit; { at most one full-resolution readback in flight }
  FSaving := True;
  try
    { Hide the previous notification before CGE redraws the captured frame. }
    FNotification.Clear;
    try
      Directory := IncludeTrailingPathDelimiter(AppDirectory + 'screenshots');
      if not ForceDirectories(Directory) then
        raise Exception.Create(Directory);
      BaseName := Directory + 'REZVIVO_' + FormatDateTime('yyyy-mm-dd_hh-nn-ss-zzz', Now);
      FileName := BaseName + '.png';
      Suffix := 0;
      while FileExists(FileName) do
      begin
        Inc(Suffix);
        FileName := BaseName + '_' + IntToStr(Suffix) + '.png';
      end;
      { Same CGE capture as MCP: redraw with the current GL context, then
        read the complete back buffer, including the current interface. }
      FWriter:=TScreenshotWriter.Create(True);
      FWriter.FreeOnTerminate:=False;
      FWriter.FileName:=FileName;
      FWriter.Image:=Container.SaveScreen;
      FWriter.Start;
    except
      on E: Exception do begin
        FreeAndNil(FWriter);
        ReportError(E.Message);
      end;
    end;
  finally
    FSaving := False;
  end;
end;

function TGameScreenshotControl.Press(const Event: TInputPressRelease): Boolean;
begin
  if Event.IsKey(keyF5, []) then
  begin
    { Holding F5 must not fill the disk with repeated captures. }
    if not Event.KeyRepeated then SaveScreenshot;
    Exit(True);
  end;
  Result := inherited Press(Event);
end;

function CreateGameScreenshotControl(AOwner: TComponent): TCastleUserInterface;
begin
  Result := TGameScreenshotControl.Create(AOwner);
end;

end.

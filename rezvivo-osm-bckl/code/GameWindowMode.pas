unit GameWindowMode;
{$mode objfpc}{$H+}

interface

uses Classes, CastleWindow, CastleUIControls
  {$ifdef MSWINDOWS}, Windows{$endif};

{ Keep desktop window mode independent of menu/view lifetime. On Windows
  resize the existing native window: CGE FullScreen recreates its GL context. }
procedure PrepareGameWindowMode(const Window: TCastleWindow);
function CreateGameWindowModeControl(AOwner: TComponent): TCastleUserInterface;
function GameFullScreenAvailable: Boolean;
function GameFullScreenActive: Boolean;
procedure ToggleGameFullScreen;
{ Synchronous setter for other native window layouts (training focus). }
procedure SetGameFullScreen(const Value: Boolean);
{$ifdef MSWINDOWS}
function GameNativeWindowHandle(const Window: TCastleWindow): HWND;
{$endif}

implementation

uses CastleKeysMouse, DebugLog {$ifdef MSWINDOWS}, MultiMon{$endif};

type
  TGameWindowModeControl = class(TCastleUserInterface)
  private
    FFullScreen, FPending, FRequested: Boolean;
    {$ifdef MSWINDOWS}
    FPlacement: TWindowPlacement;
    FStyle, FExStyle: PtrInt;
    {$endif}
    procedure Apply(const Value: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function PreviewPress(const Event: TInputPressRelease): Boolean; override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
  end;

var
  WindowMode: TGameWindowModeControl;
  InitialFullScreen: Boolean = False;

{$ifdef MSWINDOWS}
type
  TWindowLookup = record Target: TCastleWindow; Handle: HWND; end;
  PWindowLookup = ^TWindowLookup;

function FindEngineWindow(W: HWND; Param: LPARAM): BOOL; stdcall;
begin
  Result := True;
  if GetWindowLongPtr(W, GWLP_USERDATA) = PtrInt(PWindowLookup(Param)^.Target) then
  begin
    PWindowLookup(Param)^.Handle := W;
    Result := False;
  end;
end;

function GameNativeWindowHandle(const Window: TCastleWindow): HWND;
var Lookup: TWindowLookup;
begin
  Result := 0;
  if (Window = nil) or Window.Closed then Exit;
  Lookup.Target := Window;
  Lookup.Handle := 0;
  EnumThreadWindows(GetCurrentThreadId, @FindEngineWindow, LPARAM(@Lookup));
  Result := Lookup.Handle;
end;
{$endif}

function GameFullScreenAvailable: Boolean;
begin
  {$if defined(ANDROID) or defined(IOS) or defined(WASI)}
  { Mobile owns its native surface; Web already has a browser API button. }
  Result := False;
  {$else}
  Result := Application.MainWindow <> nil;
  {$endif}
end;

function GameFullScreenActive: Boolean;
begin
  if WindowMode <> nil then Result := WindowMode.FFullScreen
  else Result := InitialFullScreen;
end;

procedure PrepareGameWindowMode(const Window: TCastleWindow);
begin
  {$ifdef MSWINDOWS}
  { Translate --fullscreen before the first context is opened, retaining a
    normal window placement for a subsequent Alt+Enter back to windowed. }
  InitialFullScreen := Window.FullScreen;
  Window.FullScreen := False;
  {$endif}
end;

constructor TGameWindowModeControl.Create(AOwner: TComponent);
begin
  inherited;
  Name := 'WindowModeShortcut';
  FullSize := True;
  KeepInFront := True;
  FRequested := InitialFullScreen;
  FPending := InitialFullScreen;
  {$ifndef MSWINDOWS}
  if GameFullScreenAvailable then FFullScreen := Application.MainWindow.FullScreen;
  {$endif}
end;

destructor TGameWindowModeControl.Destroy;
begin
  if WindowMode = Self then WindowMode := nil;
  inherited;
end;

procedure TGameWindowModeControl.Apply(const Value: Boolean);
var Window: TCastleWindow;
{$ifdef MSWINDOWS}
    Handle: HWND;
    Monitor: TMonitorInfo;
    WasVisible: Boolean;
{$endif}
begin
  if not GameFullScreenAvailable then Exit;
  Window := Application.MainWindow;
  if Window.Closed or (Value = FFullScreen) then Exit;
  {$ifdef MSWINDOWS}
  Handle := GameNativeWindowHandle(Window);
  if Handle = 0 then Exit;
  if Value then
  begin
    FillChar(FPlacement, SizeOf(FPlacement), 0);
    FPlacement.length := SizeOf(FPlacement);
    Monitor.cbSize := SizeOf(Monitor);
    if not GetWindowPlacement(Handle, @FPlacement) or
       not GetMonitorInfo(MonitorFromWindow(Handle, MONITOR_DEFAULTTONEAREST), @Monitor) then Exit;
    FStyle := GetWindowLongPtr(Handle, GWL_STYLE);
    FExStyle := GetWindowLongPtr(Handle, GWL_EXSTYLE);
    WasVisible := IsWindowVisible(Handle);
    { A hidden automation window may still report SW_SHOWNORMAL in its
      placement. Restoring that verbatim would show it and take focus. }
    if not WasVisible then FPlacement.showCmd := SW_HIDE;
    if WasVisible and (IsZoomed(Handle) or IsIconic(Handle)) then ShowWindow(Handle, SW_RESTORE);
    SetWindowLongPtr(Handle, GWL_STYLE,
      (FStyle and not (WS_OVERLAPPEDWINDOW or WS_MAXIMIZE or WS_MINIMIZE)) or WS_POPUP);
    if not SetWindowPos(Handle, 0, Monitor.rcMonitor.Left, Monitor.rcMonitor.Top,
      Monitor.rcMonitor.Right-Monitor.rcMonitor.Left,
      Monitor.rcMonitor.Bottom-Monitor.rcMonitor.Top,
      SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED) then
    begin
      SetWindowLongPtr(Handle, GWL_STYLE, FStyle);
      SetWindowPlacement(Handle, @FPlacement);
      SetWindowPos(Handle, 0, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
      Logger.Warning('[WindowMode] Could not enter full screen');
      Exit;
    end;
  end else
  begin
    SetWindowLongPtr(Handle, GWL_STYLE, FStyle);
    SetWindowLongPtr(Handle, GWL_EXSTYLE, FExStyle);
    SetWindowPlacement(Handle, @FPlacement);
    SetWindowPos(Handle, 0, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
  end;
  {$else}
  Window.FullScreen := Value;
  {$endif}
  FFullScreen := Value;
  if Value then Logger.Info('[WindowMode] Full screen')
  else Logger.Info('[WindowMode] Windowed');
end;

procedure SetGameFullScreen(const Value: Boolean);
begin
  if WindowMode = nil then Exit;
  WindowMode.FPending := False;
  WindowMode.Apply(Value);
end;

procedure ToggleGameFullScreen;
begin
  if (WindowMode = nil) or not GameFullScreenAvailable then Exit;
  { Resize on Update, after the button/key event has finished dispatching. }
  if WindowMode.FPending then WindowMode.FRequested := not WindowMode.FRequested
  else WindowMode.FRequested := not WindowMode.FFullScreen;
  WindowMode.FPending := True;
end;

function TGameWindowModeControl.PreviewPress(const Event: TInputPressRelease): Boolean;
begin
  if GameFullScreenAvailable and Event.IsKey(keyEnter, [mkAlt]) then
  begin
    if not Event.KeyRepeated then ToggleGameFullScreen;
    Exit(True);
  end;
  Result := inherited;
end;

procedure TGameWindowModeControl.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  if FPending then
  begin
    FPending := False;
    Apply(FRequested);
  end;
end;

function CreateGameWindowModeControl(AOwner: TComponent): TCastleUserInterface;
begin
  WindowMode := TGameWindowModeControl.Create(AOwner);
  Result := WindowMode;
end;

end.

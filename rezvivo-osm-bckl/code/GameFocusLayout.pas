unit GameFocusLayout;

{$mode objfpc}{$H+}{$codepage UTF8}

interface

uses CastleControls, CastleUIControls;

const
  FocusWorkoutHeight = 424;

type
  { All positions use one coordinate system shared by the Windows floating
    window, the in-ride dashboard and phones that cannot resize the window. }
  TFocusLayout = record
    Scale, X, Y, W, WorkoutX, WorkoutY, WorkoutWidth: Single;
    Landscape: Boolean;
  end;

function FocusLayout(Width, Height, UIScale: Single): TFocusLayout;
procedure PositionFocusButtons(const Layout: TFocusLayout;
  MenuButton, AssistantButton, RightButton: TCastleButton);

implementation

uses Math, GameTrainingWindow;

function FocusLayout(Width, Height, UIScale: Single): TFocusLayout;
var S, W, H: Single;
begin
  Width := Max(1, Width);
  Height := Max(1, Height);
  S := TrainingFocusScale(UIScale);
  {$ifdef ANDROID}
  S := Min(S, 1);
  {$endif}
  Result.Landscape := (Width / Height > 1.15) and (Height * S < 620);
  if Result.Landscape then
    S := Max(S, Max(730 / Width, 448 / Height))
  else
    S := Max(S, Max(352 / Width, 660 / Height));
  W := Width * S;
  H := Height * S;
  Result.Scale := S;
  if Result.Landscape then begin
    Result.W := Min(460, (W - 34) / 2);
    Result.X := (W - 2 * Result.W - 10) / 2;
    Result.Y := (H - 216) / 2;
    Result.WorkoutX := Result.X + Result.W + 10;
    Result.WorkoutY := (H - FocusWorkoutHeight) / 2;
  end else begin
    Result.W := Min(560, W - 20);
    Result.X := (W - Result.W) / 2;
    Result.Y := (H - 640) / 2;
    Result.WorkoutX := Result.X;
    Result.WorkoutY := Result.Y + 216;
  end;
  Result.WorkoutWidth := Result.W;
end;

procedure PositionFocusButtons(const Layout: TFocusLayout;
  MenuButton, AssistantButton, RightButton: TCastleButton);
  procedure Put(B: TCastleButton; Left, Top, Width, Height: Single);
  begin
    B.Width := Width / Layout.Scale;
    B.Height := Height / Layout.Scale;
    B.FontSize := 13 / Layout.Scale;
    B.Anchor(hpLeft, (Layout.X + Left) / Layout.Scale);
    B.Anchor(vpTop, -(Layout.Y + Top) / Layout.Scale);
  end;
begin
  Put(MenuButton, 0, 0, 100, 38);
  Put(RightButton, Layout.W - 208, 0, 208, 38);
  Put(AssistantButton, Layout.W - 136, 44, 136, 34);
end;

end.

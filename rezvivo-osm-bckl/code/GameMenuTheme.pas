unit GameMenuTheme;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses UiTranslations, Classes, SysUtils, CastleUIControls, CastleControls, CastleColors, CastleFonts, CastleVectors, CastleRectangles;

const
  MenuBackground: TCastleColor = (X:0.957; Y:0.969; Z:0.980; W:1);
  MenuSurface: TCastleColor = (X:1.000; Y:1.000; Z:1.000; W:1);
  MenuBorder: TCastleColor = (X:0.852; Y:0.890; Z:0.925; W:1);
  MenuText: TCastleColor = (X:0.067; Y:0.161; Z:0.247; W:1);
  MenuMuted: TCastleColor = (X:0.322; Y:0.404; Z:0.482; W:1);
  MenuAccent: TCastleColor = (X:0.008; Y:0.424; Z:0.463; W:1);
  MenuInset: TCastleColor = (X:0.925; Y:0.952; Z:0.969; W:1);
  MenuSelected: TCastleColor = (X:0.852; Y:0.942; Z:0.944; W:1);
  MenuLime: TCastleColor = (X:0.847; Y:0.992; Z:0.345; W:1);
  MenuNight: TCastleColor = (X:0.030; Y:0.138; Z:0.199; W:1);
  MenuSuccess: TCastleColor = (X:0.000; Y:0.427; Z:0.263; W:1);
  MenuWarning: TCastleColor = (X:0.529; Y:0.329; Z:0.000; W:1);
  MenuError: TCastleColor = (X:0.686; Y:0.133; Z:0.192; W:1);

type
  TMenuButtonStyle = (mbSecondary, mbPrimary, mbDanger, mbGhost, mbStart, mbNight, mbWhite);
  TMenuLabel = class(TCastleLabel)
  public
    constructor Create(AOwner:TComponent); override;
  end;
  TMenuEdit = class(TCastleEdit)
  public
    constructor Create(AOwner:TComponent); override;
    procedure Render;override;
  end;
  TMenuScrollView=class(TCastleScrollView)
  private
    FUpdatedBounds:TFloatRectangle;
  public
    constructor Create(AOwner:TComponent);override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    procedure RenderOverChildren;override;
  end;
  TMenuPanel = class(TCastleRectangleControl)
  public
    Radius:Single;
    Stroke:TCastleColor;
    constructor Create(AOwner:TComponent); override;
    procedure Render; override;
  end;
  TMenuGlyphKind=(mgHome,mgWorld,mgMountain,mgTraining,mgHistory,mgSettings,
    mgArrow,mgBicycle,mgCalendar,mgAssistant,mgTrainer,mgPower,mgCadence,
    mgHeart,mgSteering,mgFullscreen,mgWindow,mgUser,mgGroup,mgRoute,mgSun,
    mgPlay,mgNext,mgInfo,mgSignal,mgKeys,mgLogout,mgCheck,mgLoop,mgBack,mgFavorite,mgPlus,
    mgSound,mgDownload,mgLink,mgScreen,mgClose,mgFinish,mgClock);
  TMenuGlyph=class(TCastleUserInterface)
  public
    Kind:TMenuGlyphKind;
    Color:TCastleColor;
    constructor Create(AOwner:TComponent); override;
    procedure Render; override;
  end;
  { Keep the engine button's events, toggle, keyboard and disabled semantics.
    Only its appearance changes; compact controls retain their original size. }
  TMenuButton = class(TCastleButton)
  private
    FLastCaption: String;
    FGeneratedIconUrl: String;
    FAutoIcon: Boolean;
    FStyle:TMenuButtonStyle;
    procedure SetStyle(const Value:TMenuButtonStyle);
    procedure SyncIcon;
  public
    procedure DoClick; override;
    constructor Create(AOwner: TComponent); override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    procedure Render; override;
  published
    property Style:TMenuButtonStyle read FStyle write SetStyle default mbSecondary;
    property AutoIcon: Boolean read FAutoIcon write FAutoIcon default True;
  end;

  { A toolbar that wraps its existing controls without replacing their events. }
  TMenuFlow = class(TCastleUserInterface)
  private
    FSpacing: Single;
    FArranging: Boolean;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Arrange;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    property Spacing: Single read FSpacing write FSpacing;
  end;

function MenuHeading:TCastleAbstractFont;
function MenuFont(const Bold:Boolean=False):TCastleAbstractFont;
procedure DrawMenuPanel(const R:TFloatRectangle;const Radius:Single;const Color:TCastleColor);
procedure StyleMenuButton(const B: TCastleButton);
procedure StyleMenuButtons(const Root: TCastleUserInterface);
procedure StyleMenuFields(const Root:TCastleUserInterface);
procedure SelectMenuButton(const B: TCastleButton; const Selected: Boolean);
function MenuEllipsis(const Text: String; const Font: TCastleAbstractFont;
  const PixelWidth: Single): String;
function MenuSummary(const Text: String; const Font: TCastleAbstractFont;
  const PixelWidth: Single; const MaxLines: Integer): String;

implementation
uses Math, CastleGLUtils, CastleImages, CastleRenderOptions, CastleComponentSerialize
  {$ifndef CASTLE_DESIGN_MODE}, GameAudio{$endif};

var FontOwner:TComponent;
    RegularFont,BoldFont,HeadingFont:TCastleFont;

function MenuHeading:TCastleAbstractFont;
begin
  if HeadingFont=nil then begin
    if FontOwner=nil then FontOwner:=TComponent.Create(nil);
    HeadingFont:=TCastleFont.Create(FontOwner);
    HeadingFont.OptimalSize:=76;
    HeadingFont.LoadCharacters:='АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюяіІїЇєЄґҐ'+
      'éèêëÉÈôöÖüÜßÁáíñàçâåÅėąšž…–—−·°×«»„“”';
    HeadingFont.Url:='castle-data:/menu/fonts/Montserrat-Bold.ttf';
    HeadingFont.Size:=20;
  end;
  Result:=HeadingFont;
end;

function MenuFont(const Bold:Boolean):TCastleAbstractFont;
  function Load(const Url:String):TCastleFont;
  var I:Integer;Latin:UnicodeString;
  begin
    Result:=TCastleFont.Create(FontOwner);
    Result.OptimalSize:=48;
    Latin:='';for I:=$00A0 to $017F do Latin:=Latin+WideChar(I);
    Result.LoadCharacters:=UTF8Encode(Latin)+'АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюяіІїЇєЄґҐ' +
      '←→↑↓×−–—…·°²³©✓✕☆★⚙‹›♥Δ•‘’“”';
    Result.Url:='castle-data:/menu/fonts/'+Url;
    { Loading synchronizes Size with OptimalSize; keep the UI's base size
      independent of the higher-resolution glyph atlas. }
    Result.Size:=20;
  end;
begin
  if FontOwner=nil then FontOwner:=TComponent.Create(nil);
  if Bold then begin
    if BoldFont=nil then BoldFont:=Load('DejaVuSans-Bold.ttf');Result:=BoldFont;
  end else begin
    if RegularFont=nil then RegularFont:=Load('DejaVuSans.ttf');Result:=RegularFont;
  end;
end;

constructor TMenuLabel.Create(AOwner:TComponent);
begin inherited;CustomFont:=MenuFont;Color:=MenuText;Outline:=0;end;

constructor TMenuEdit.Create(AOwner:TComponent);
begin
  inherited;CustomFont:=MenuFont;BackgroundColor:=MenuSurface;
  FocusedColor:=MenuText;UnfocusedColor:=MenuText;PlaceholderColor:=MenuMuted;
  Frame:=False;PaddingHorizontal:=12;PaddingVertical:=9;
  Border.AllSides:=1;BorderColor:=MenuBorder;
  { CGE defaults to hardware keyboard input. Touch devices need this both
    to focus the field and to open the Android keyboard service. }
  AutoOnScreenKeyboard:=True;
end;

procedure TMenuEdit.Render;
begin
  inherited;
  if Focused and Enabled then DrawRectangleOutline(RenderRect,MenuAccent,Max(1,UIScale));
end;

procedure StyleMenuFields(const Root:TCastleUserInterface);
var I:Integer;E:TCastleEdit;
begin
  if Root is TCastleEdit then begin
    E:=TCastleEdit(Root);E.CustomFont:=MenuFont;E.BackgroundColor:=MenuSurface;
    E.FocusedColor:=MenuText;E.UnfocusedColor:=MenuText;E.PlaceholderColor:=MenuMuted;
    E.Frame:=False;E.Border.AllSides:=1;E.BorderColor:=MenuBorder;
    E.AutoOnScreenKeyboard:=True;
  end;
  for I:=0 to Root.ControlsCount-1 do StyleMenuFields(Root.Controls[I]);
end;

procedure DrawMenuPanel(const R:TFloatRectangle;const Radius:Single;const Color:TCastleColor);
var P:array[0..35]of TVector2;I,J,K:Integer;A,X,Y,Rad:Single;
begin
  if(Color.W<=0)or(R.Width<=0)or(R.Height<=0)then Exit;
  Rad:=Min(Radius,Min(R.Width,R.Height)*0.5);
  if Rad<0.5 then begin DrawRectangle(R,Color);Exit;end;
  K:=0;
  for I:=0 to 3 do begin
    case I of
      0:begin X:=R.Right-Rad;Y:=R.Top-Rad;end;
      1:begin X:=R.Left+Rad;Y:=R.Top-Rad;end;
      2:begin X:=R.Left+Rad;Y:=R.Bottom+Rad;end;
      else begin X:=R.Right-Rad;Y:=R.Bottom+Rad;end;
    end;
    for J:=0 to 8 do begin
      A:=(I+J/8)*Pi*0.5;P[K]:=Vector2(X+Cos(A)*Rad,Y+Sin(A)*Rad);Inc(K);
    end;
  end;
  DrawPrimitive2D(pmTriangleFan,P,Color);
end;

constructor TMenuScrollView.Create(AOwner:TComponent);
var Img:TRGBAlphaImage;
begin
  inherited;ScrollBarWidth:=6;
  Img:=TRGBAlphaImage.Create(1,1);Img.Clear(Vector4Byte(255,255,255,255));ScrollbarFrame.Image:=Img;
  ScrollbarFrame.Color:=MenuInset;
  Img:=TRGBAlphaImage.Create(1,1);Img.Clear(Vector4Byte(255,255,255,255));ScrollbarSlider.Image:=Img;
  ScrollbarSlider.Color:=MenuMuted;
end;

procedure TMenuScrollView.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  FUpdatedBounds:=RenderRect;
end;

procedure TMenuScrollView.RenderOverChildren;
var Bounds:TFloatRectangle;
begin
  { CGE calculates scrollbar coordinates in Update. A resize or nested page
    can move the viewport again before Render. Hide the stale slider for that
    frame, so it cannot cross a card in the middle of the screen. }
  Bounds:=RenderRect;
  if (Abs(Bounds.Right-FUpdatedBounds.Right)<0.5)and
     (Abs(Bounds.Bottom-FUpdatedBounds.Bottom)<0.5)and
     (Abs(Bounds.Height-FUpdatedBounds.Height)<0.5)then inherited;
end;

constructor TMenuPanel.Create(AOwner:TComponent);
begin inherited;Radius:=12;Color:=MenuSurface;Stroke:=MenuBorder;end;
procedure TMenuPanel.Render;
begin
  if Stroke.W>0 then begin
    DrawMenuPanel(RenderRect,Radius*UIScale,Stroke);
    DrawMenuPanel(RenderRect.Grow(-Max(1,UIScale)),Max(0,Radius*UIScale-1),Color);
  end else DrawMenuPanel(RenderRect,Radius*UIScale,Color);
end;

constructor TMenuGlyph.Create(AOwner:TComponent);
begin inherited;Width:=24;Height:=24;Color:=MenuMuted;end;
procedure TMenuGlyph.Render;
var R:TFloatRectangle;P:array of TVector2;I:Integer;A:Single;
  procedure Circle(const X,Y,Rad:Single);
  begin
    DrawCircleOutline(Vector2(R.Left+X*R.Width/24,R.Bottom+(24-Y)*R.Height/24),
      R.Width*Rad/24,R.Height*Rad/24,Color,Max(1.3,1.5*UIScale));
  end;
  procedure Line(const XY:array of Single);
  var J:Integer;
  begin
    SetLength(P,Length(XY)div 2);
    for J:=0 to High(P)do P[J]:=Vector2(R.Left+XY[J*2]*R.Width/24,R.Bottom+(24-XY[J*2+1])*R.Height/24);
    DrawPrimitive2D(pmLineStrip,P,Color,bsSrcAlpha,bdOneMinusSrcAlpha,False,Max(1.4,1.6*UIScale));
  end;
begin
  R:=RenderRect;
  case Kind of
    mgUser:begin Circle(12,7,4);Line([4,21,4.5,17.5,7,15,10,14,14,14,17,15,19.5,17.5,20,21]);end;
    mgGroup:begin Circle(9,7,3.8);Line([2,21,2.5,17,6,14,12,14,15.5,17,16,21]);
      Line([16,4,18,5,19,7,18,10,16,11]);Line([18,14,21,16,22,20]);end;
    mgRoute:begin Circle(5,5,2.5);Circle(19,19,2.5);
      Line([8,5,17,5,19,6,20,8.5,19,11,17,12,7,12,5,13,4,15.5,5,18,7,19,16,19]);end;
    mgSun:begin Circle(12,12,5);for I:=0 to 7 do begin
      A:=I*Pi/4;Line([12+Cos(A)*8,12+Sin(A)*8,12+Cos(A)*11,12+Sin(A)*11]);end;end;
    mgPlay:DrawPrimitive2D(pmTriangles,[Vector2(R.Left+R.Width*0.23,R.Bottom+R.Height*0.06),
      Vector2(R.Left+R.Width*0.91,R.Bottom+R.Height*0.50),
      Vector2(R.Left+R.Width*0.23,R.Bottom+R.Height*0.94)],Color);
    mgClose:begin Line([5,5,19,19]);Line([19,5,5,19]);end;
    mgClock:begin Circle(12,13,8);Line([10,2,14,2]);Line([12,2,12,5]);Line([12,13,16,9]);end;
    mgFinish:begin Line([5,21,5,4,10,3,15,5,20,4,20,14,15,15,10,13,5,14]);end;
    mgNext:Line([9,5,16,12,9,19]);
    mgBack:Line([15,5,8,12,15,19]);
    mgInfo:begin Circle(12,12,9.5);Line([11,11,12.5,11,12.5,17]);Line([12,6,12,8]);end;
    mgSignal:begin Circle(12,12,2);Line([7,7,5.5,10,5.5,14,7,17]);Line([17,7,18.5,10,18.5,14,17,17]);
      Line([4,4,2,8,1.5,12,2,16,4,20]);Line([20,4,22,8,22.5,12,22,16,20,20]);end;
    mgSound:begin Line([2,9,6,9,12,4,12,20,6,15,2,15,2,9]);
      Line([15,8,17,10,17,14,15,16]);Line([18,5,21,9,21,15,18,19]);end;
    mgDownload:begin Line([12,3,12,15]);Line([6,10,12,16,18,10]);
      Line([3,14,3,19,4,20,20,20,21,19,21,14]);end;
    mgLink:begin Line([9,10,15,4,17,3,20,4,21,7,20,9,15,14,12,14]);
      Line([15,14,9,20,7,21,4,20,3,17,4,15,9,10,12,10]);end;
    mgScreen:begin Line([3,4,21,4,22,5,22,16,21,17,3,17,2,16,2,5,3,4]);
      Line([12,17,12,21]);Line([7,21,17,21]);end;
    mgKeys:begin Line([2,5,22,5,22,19,2,19,2,5]);Line([8,16,16,16]);
      for I:=0 to 3 do begin Line([5+I*4.4,8,6.3+I*4.4,8]);Line([5+I*4.4,12,6.3+I*4.4,12]);end;end;
    mgLogout:begin Line([10,3,4,3,4,21,10,21]);Line([10,12,22,12]);Line([17,7,22,12,17,17]);end;
    mgLoop:begin Line([3,12,3,9,5,6,8,5,19,5,16,2]);Line([19,5,16,9]);
      Line([21,12,21,15,19,18,16,19,5,19,8,22]);Line([5,19,8,15]);end;
    mgCheck:Line([3,12,9,18,21,5]);
    mgHome:begin Line([3,10,12,3,21,10]);Line([5,9,5,21,10,21,10,14,14,14,14,21,19,21,19,9]);end;
    mgWorld:begin
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),R.Width*0.40,R.Height*0.40,Color,1.5*UIScale);
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),R.Width*0.17,R.Height*0.40,Color,1.5*UIScale);
      Line([3,9,21,9]);Line([3,15,21,15]);
    end;
    mgMountain:begin Line([2,20,10,5,18,20,2,20]);Line([15,14,18,9,23,20,18,20]);Line([7,11,10,13,12,10]);end;
    mgTraining:begin Line([3,21,3,3]);Line([3,21,22,21]);Line([7,17,7,13,10,13,10,17]);Line([13,17,13,9,16,9,16,17]);Line([19,17,19,5,22,5,22,17]);end;
    mgCalendar:begin
      Line([3,5,21,5,21,21,3,21,3,5]);Line([3,10,21,10]);
      Line([7,2,7,7]);Line([17,2,17,7]);Line([7,14,10,17,17,12]);
    end;
    mgHistory:begin
      DrawCircleOutline(Vector2(R.Left+R.Width*0.52,R.Bottom+R.Height*0.50),R.Width*0.37,R.Height*0.37,Color,1.5*UIScale);
      Line([12,6,12,12,17,15]);Line([2,3,2,9,8,9]);
    end;
    mgSettings:begin
      for I:=0 to 7 do begin A:=I*Pi/4;Line([12+7*Cos(A),12+7*Sin(A),12+10*Cos(A),12+10*Sin(A)]);end;
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),R.Width*0.30,R.Height*0.30,Color,1.5*UIScale);
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),R.Width*0.11,R.Height*0.11,Color,1.5*UIScale);
    end;
    mgBicycle:begin
      DrawCircleOutline(Vector2(R.Left+R.Width*0.24,R.Bottom+R.Height*0.27),R.Width*0.20,R.Height*0.20,Color,1.5*UIScale);
      DrawCircleOutline(Vector2(R.Left+R.Width*0.80,R.Bottom+R.Height*0.27),R.Width*0.20,R.Height*0.20,Color,1.5*UIScale);
      Line([6,17,10,8,15,17,6,17,16,9,19,17]);Line([8,7,12,7]);Line([16,4,18,4,19,6]);Line([17,5,19,17]);
    end;
    mgArrow:begin Line([4,12,20,12]);Line([14,6,20,12,14,18]);end;
    mgAssistant:begin
      Line([4,3,20,3,22,5,22,15,20,17,10,17,4,22,4,17,2,15,2,5,4,3]);
      Line([6,8,18,8]);Line([6,12,14,12]);
    end;
    mgTrainer:begin
      DrawCircleOutline(Vector2(R.Left+R.Width*0.38,R.Bottom+R.Height*0.52),
        R.Width*0.23,R.Height*0.23,Color,1.6*UIScale);
      Line([9,12,15,5,20,21]);Line([9,12,5,21]);
      Line([2,21,8,21]);Line([17,21,23,21]);Line([15,5,20,5]);
    end;
    mgPower:Line([14,2,5,13,11,13,9,22,20,9,13,9,14,2]);
    mgCadence:begin
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),
        R.Width*0.27,R.Height*0.27,Color,1.6*UIScale);
      DrawCircleOutline(Vector2(R.Left+R.Width/2,R.Bottom+R.Height/2),
        R.Width*0.07,R.Height*0.07,Color,1.6*UIScale);
      Line([12,12,18,4,22,4]);Line([12,12,6,20,2,20]);
    end;
    mgPlus:begin Line([12,3,12,21]);Line([3,12,21,12]);end;
    mgHeart,mgFavorite:begin
      Line([12,21,4,14,2,9,3,5,6,3,9,3,12,6,15,3,18,3,21,5,
        22,9,20,14,12,21]);
      if Kind=mgHeart then Line([4,11,8,11,10,8,13,15,15,11,20,11]);
    end;
    mgSteering:begin
      Line([3,4,3,9,8,9,12,12,16,9,21,9,21,4]);
      Line([12,12,12,21]);Line([9,21,15,21]);
      Line([1,4,5,4]);Line([19,4,23,4]);
    end;
    mgFullscreen:begin
      Line([9,3,3,3,3,9]);Line([15,3,21,3,21,9]);
      Line([3,15,3,21,9,21]);Line([15,21,21,21,21,15]);
    end;
    mgWindow:begin
      Line([8,8,8,3,21,3,21,16,16,16]);
      Line([3,8,16,8,16,21,3,21,3,8]);Line([3,12,16,12]);
    end;
  end;
end;

procedure StyleMenuButton(const B:TCastleButton);
begin
  B.CustomBackground:=True;
  B.CustomFont:=MenuFont;
  B.CustomColorNormal:=MenuInset;
  B.CustomColorFocused:=Vector4(0.843,0.902,0.937,1);
  B.CustomColorPressed:=MenuSelected;
  B.CustomColorDisabled:=Vector4(0.929,0.945,0.957,1);
  B.CustomTextColorUse:=True;B.CustomTextColor:=MenuText;
  B.TintDisabled:=Vector4(0.72,0.76,0.80,1);
  B.PaddingHorizontal:=16;B.PaddingVertical:=10;B.Border.AllSides:=0;
end;

procedure TMenuButton.SetStyle(const Value:TMenuButtonStyle);
begin
  FStyle:=Value;StyleMenuButton(Self);
  case Value of
    mbStart:begin
      CustomColorNormal:=MenuLime;CustomColorFocused:=Vector4(0.91,1,0.54,1);
      CustomColorPressed:=Vector4(0.74,0.9,0.23,1);CustomTextColor:=MenuText;
      CustomFont:=MenuFont(True);
    end;
    mbNight:begin
      CustomColorNormal:=MenuNight;CustomColorFocused:=Vector4(0.07,0.25,0.32,1);
      CustomColorPressed:=MenuAccent;CustomTextColor:=White;CustomFont:=MenuFont(True);
    end;
    mbWhite:begin
      CustomColorNormal:=MenuSurface;CustomColorFocused:=MenuInset;
      CustomColorPressed:=MenuSelected;
    end;
    mbPrimary:begin
      CustomColorNormal:=MenuAccent;CustomColorFocused:=Vector4(0.0,0.49,0.57,1);
      CustomColorPressed:=Vector4(0.0,0.35,0.43,1);CustomTextColor:=White;
    end;
    mbDanger:begin
      CustomColorNormal:=Vector4(1,0.929,0.937,1);CustomColorFocused:=Vector4(0.98,0.86,0.88,1);
      CustomColorPressed:=Vector4(0.95,0.79,0.82,1);CustomTextColor:=MenuError;
    end;
    mbGhost:begin
      CustomColorNormal:=Vector4(0,0,0,0);CustomColorFocused:=MenuInset;
      CustomColorPressed:=MenuSelected;CustomTextColor:=MenuMuted;
    end;
  end;
end;

procedure StyleMenuButtons(const Root: TCastleUserInterface);
var I: Integer;
begin
  if Root is TCastleButton then StyleMenuButton(TCastleButton(Root));
  for I := 0 to Root.ControlsCount - 1 do StyleMenuButtons(Root.Controls[I]);
end;

procedure SelectMenuButton(const B:TCastleButton;const Selected:Boolean);
begin
  if B=nil then Exit;
  if B is TMenuButton then TMenuButton(B).Style:=mbGhost else StyleMenuButton(B);
  B.Toggle:=True;B.Pressed:=Selected;
  if Selected then B.CustomTextColor:=MenuAccent;
end;

function MenuEllipsis(const Text: String; const Font: TCastleAbstractFont;
  const PixelWidth: Single): String;
var S: UnicodeString;
begin
  Result := Text;
  if (Font = nil) or (PixelWidth <= 0) or (Font.TextWidth(Text) <= PixelWidth) then Exit;
  S := UTF8Decode(Text);
  repeat
    SetLength(S, Max(0, Length(S)-1));
    Result := UTF8Encode(S) + '…';
  until (S = '') or (Font.TextWidth(Result) <= PixelWidth);
end;

constructor TMenuFlow.Create(AOwner: TComponent);
begin
  inherited;
  FSpacing := 8;
  WidthFraction := 1;
  Height := 44;
end;

function MenuSummary(const Text: String; const Font: TCastleAbstractFont;
  const PixelWidth: Single; const MaxLines: Integer): String;
var Lines: TStringList; I: Integer;
begin
  Result := Text;
  if (Font = nil) or (PixelWidth <= 0) or (MaxLines < 1) then Exit;
  Lines := TStringList.Create;
  try
    Font.BreakLines(Text, Lines, PixelWidth);
    if Lines.Count > MaxLines then
    begin
      while Lines.Count > MaxLines do Lines.Delete(Lines.Count-1);
      Lines[MaxLines-1] := MenuEllipsis(TrimRight(Lines[MaxLines-1]) + '…', Font,
        PixelWidth);
    end;
    Result := '';
    for I := 0 to Lines.Count-1 do
    begin
      if I > 0 then Result := Result + LineEnding;
      Result := Result + Lines[I];
    end;
  finally
    Lines.Free;
  end;
end;

procedure TMenuFlow.Arrange;
var I: Integer; X, Y, RowH, W, H, Available: Single; C: TCastleUserInterface;
begin
  if FArranging or (EffectiveWidth <= 0) then Exit;
  FArranging := True;
  try
    X := 0; Y := 0; RowH := 0; Available := EffectiveWidth;
    for I := 0 to ControlsCount-1 do
    begin
      C := Controls[I];
      if not C.Exists then Continue;
      W := C.EffectiveWidth; H := C.EffectiveHeight;
      if (X > 0) and (X + W > Available) then
      begin X := 0; Y := Y + RowH + FSpacing; RowH := 0; end;
      C.Anchor(hpLeft, X);
      C.Anchor(vpTop, -Y);
      X := X + W + FSpacing;
      RowH := Max(RowH, H);
    end;
    Height := Y + RowH;
  finally
    FArranging := False;
  end;
end;

procedure TMenuFlow.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  Arrange;
end;

procedure TMenuButton.DoClick;
begin
  {$ifndef CASTLE_DESIGN_MODE}PlayMenuClick;{$endif}
  inherited;
end;

constructor TMenuButton.Create(AOwner: TComponent);
var EmptyImage:TRGBAlphaImage;
begin
  inherited;
  StyleMenuButton(Self);
  {$ifdef ANDROID}
  { A swipe may start over a menu button. Hand it to the enclosing scroll view. }
  EnableParentDragging:=True;
  {$endif}
  { Suppress the engine's square solid background. The button keeps its
    native caption, image, focus, input and accessibility behavior. }
  EmptyImage:=TRGBAlphaImage.Create(1,1);EmptyImage.Clear(Vector4Byte(0,0,0,0));
  CustomBackgroundNormal.Image:=EmptyImage;
  FAutoIcon := True;
  FLastCaption := #1;
end;

procedure TMenuButton.SyncIcon;
var S, IconName: String;
begin
  if FLastCaption = Caption then Exit;
  FLastCaption := Caption;
  if not FAutoIcon then Exit;
  if not Image.Empty then Exit; { caller supplied an image }
  if (Caption = '') or (Pos('←', Caption) > 0) or
    ((not AutoSize) and (Width < 110)) then Exit;
  S := UTF8Encode(WideLowerCase(UTF8Decode(BoundUiSource(Self))));
  IconName := '';
  if (Pos('сохран', S)>0) or (Pos('save', S)>0) or (Pos('примен', S)>0) then IconName := 'save'
  else if (Pos('назад', S)>0) or (Pos('back', S)>0) or (Pos('←', S)>0) then IconName := 'back'
  else if (Pos('удал', S)>0) or (Pos('delete', S)>0) or (Pos('очист', S)>0) then IconName := 'delete'
  else if (Pos('отмен', S)>0) or (Pos('закры', S)>0) or (Pos('cancel', S)>0) then IconName := 'close'
  else if (Pos('вый', S)>0) or (Pos('выход', S)>0) or (Pos('quit', S)>0) or (Pos('sign out', S)>0) then IconName := 'logout'
  else if (Pos('войти', S)>0) or (Pos('sign in', S)>0) or (Pos('login', S)>0) then IconName := 'login'
  else if (Pos('ехат', S)>0) or (Pos('start', S)>0) or (Pos('ride', S)>0) then IconName := 'ride'
  else if (Pos('отключ', S)>0) or (Pos('disconnect', S)>0) then IconName := 'disconnect'
  else if (Pos('подключ', S)>0) or (Pos('connect', S)>0) then IconName := 'connect'
  else if (Pos('scan', S)>0) or (Pos('скан', S)>0) or (Pos('найти', S)>0) or (Pos('поиск', S)>0) or (Pos('search', S)>0) then IconName := 'search'
  else if (Pos('созда', S)>0) or (Pos('create', S)>0) then IconName := 'create'
  else if (Pos('добав', S)>0) or (Pos('import', S)>0) then IconName := 'import'
  else if (Pos('синх', S)>0) or (Pos('повтор', S)>0) or (Pos('обнов', S)>0) then IconName := 'refresh'
  else if (Pos('карт', S)>0) or (Pos('map', S)>0) or (Pos('глобус', S)>0) then IconName := 'library'
  else if (Pos('откры', S)>0) or (Pos('выбрать', S)>0) or (Pos('open', S)>0) or (Pos('pick', S)>0) then IconName := 'folder'
  else if (Pos('измен', S)>0) or (Pos('edit', S)>0) then IconName := 'edit'
  else if (Pos('подел', S)>0) or (Pos('сообщ', S)>0) then IconName := 'share'
  else if (Pos('любим', S)>0) then IconName := 'favorite'
  else if (Pos('ключ', S)>0) or (Pos('код', S)>0) then IconName := 'key';
  if IconName = '' then Exit;
  { A fixed-size selector must not grow or push its caption outside the cell. }
  if (not AutoSize) and (Font <> nil) and
    (Font.TextWidth(Caption) / Max(0.01, UIScale) + 54 > Width) then Exit;
  FGeneratedIconUrl:='castle-data:/menu/icons/actions/' + IconName + '.png';
  Image.Url := FGeneratedIconUrl;
  ImageScale := 20 / 128;
  ImageMargin := 8;
end;

procedure TMenuButton.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  SyncIcon;
  inherited;
end;

procedure TMenuButton.Render;
var C,Edge,SavedText:TCastleColor;R:TFloatRectangle;Radius:Single;
begin
  R:=RenderRect;Radius:=Min(11*UIScale,Min(R.Width,R.Height)*0.25);
  if not Enabled then C:=CustomColorDisabled
  else if Pressed then C:=CustomColorPressed
  else if Focused then C:=CustomColorFocused else C:=CustomColorNormal;
  if C.W>0 then begin
    Edge:=MenuBorder;
    if FStyle=mbNight then Edge:=Vector4(0.41,0.54,0.59,1)
    else if(FStyle in [mbPrimary,mbStart])or((Caption='')and(FStyle<>mbWhite))then Edge:=C
    else if Focused or(Toggle and Pressed)then Edge:=Vector4(0.28,0.57,0.64,C.W);
    Edge.W:=C.W;
    DrawMenuPanel(R,Radius,Edge);
    DrawMenuPanel(R.Grow(-Max(1,UIScale)),Max(0,Radius-1),C);
  end;
  SavedText:=CustomTextColor;
  if not Enabled then CustomTextColor:=MenuMuted;
  { Only our monochrome action icons follow the button ink. Images provided
    by a caller (thumbnails, appearance samples) retain their own colors. }
  if(FGeneratedIconUrl<>'')and(Image.Url=FGeneratedIconUrl)then Image.Color:=CustomTextColor;
  try inherited;finally if not Enabled then CustomTextColor:=SavedText;end;
end;

initialization
  RegisterSerializableComponent(TMenuButton, 'Menu Button');
finalization
  FreeAndNil(FontOwner);
end.

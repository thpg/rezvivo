{ Layout helpers shared by the shell, launch screen and route catalogue.
  Sizes are in UI units, positions start at the top left. }
unit GameMenuKit;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,CastleColors,CastleVectors,
  CastleRectangles,GameMenuTheme;
type
  TMenuActionLayout=(alInline,alStack,alOption,alRow,alIcon);
  TMenuAction=class(TMenuButton)
  private
    FMark:TMenuPanel;
    FIcon,FArrow:TMenuGlyph;
    FText,FDetail:TMenuLabel;
    FLayout:TMenuActionLayout;
    FTitle,FHint:String;
    FIconColor,FIconBase:TCastleColor;
    FEmphasize,FChevron:Boolean;
    FLastScale,FLastWidth,FLastHeight,FLastSize:Single;
  public
    constructor Create(AOwner:TComponent);override;
    procedure Define(Symbol:TMenuGlyphKind;const Value:String;Mode:TMenuActionLayout=alInline;
      Strong:Boolean=False;const Hint:String='';Chevron:Boolean=False);
    procedure Tint(const Ink,Base:TCastleColor);
    procedure Arrange;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    property Glyph:TMenuGlyph read FIcon;
    property TitleLabel:TMenuLabel read FText;
    property SubLabel:TMenuLabel read FDetail;
  end;

  { One texture per illustration source in the menu. The atlas is shared
    between all cards, even when the list is rebuilt or filtered. }
  TCoverSource=(csIsland,csWorlds,csRoad);
  TMenuIllustrations=class(TComponent)
  private
    FTextures:array[TCoverSource]of TCastleImageControl;
  public
    function Texture(Source:TCoverSource):TCastleImageControl;
  end;
  TCoverKind=(ckTile,ckHero,ckPortrait,ckLandscape);
  TMenuCover=class(TCastleUserInterface)
  public
    Illustrations:TMenuIllustrations;
    WorldId:String;
    Kind:TCoverKind;
    Radius,CaptionTop:Single;
    procedure Render;override;
  end;

procedure Place(C:TCastleUserInterface;X,Y,W,H:Single);
procedure AtTop(C:TCastleUserInterface;X,Y:Single);
procedure AtMiddle(C:TCastleUserInterface;X:Single;OffsetY:Single=0);
function NewText(P:TCastleUserInterface;const S:String;Size:Single;
  Strong:Boolean=False):TMenuLabel;
function NewAction(P:TCastleUserInterface;const Id:String;Symbol:TMenuGlyphKind;
  const S:String;Clicked:TNotifyEvent;Style:TMenuButtonStyle=mbGhost;Index:Integer=0):TMenuAction;
function NewButton(P:TCastleUserInterface;const Id,Text:String;Clicked:TNotifyEvent;
  Style:TMenuButtonStyle=mbWhite;Index:Integer=0):TMenuButton;
function NewPanel(P:TCastleUserInterface;Radius:Single=14):TMenuPanel;
function NewSymbol(P:TCastleUserInterface;Symbol:TMenuGlyphKind;const Ink:TCastleColor):TMenuGlyph;
procedure FitText(L:TCastleLabel;const S:String;Limit:Single);
procedure FitButton(B:TCastleButton;const S:String;Padding:Single=16);

implementation
uses Math,CastleImages,CastleGLImages,CastleGLShaders,CastleRenderContext,CastleGLUtils,
  CastleApplicationProperties;

procedure AtTop(C:TCastleUserInterface;X,Y:Single);
begin C.Anchor(hpLeft,X);C.Anchor(vpTop,-Y) end;

procedure AtMiddle(C:TCastleUserInterface;X,OffsetY:Single);
begin C.Anchor(hpLeft,X);C.Anchor(vpMiddle,OffsetY) end;

procedure Place(C:TCastleUserInterface;X,Y,W,H:Single);
begin C.Width:=Max(1,W);C.Height:=Max(1,H);AtTop(C,X,Y) end;

function NewText(P:TCastleUserInterface;const S:String;Size:Single;Strong:Boolean):TMenuLabel;
begin
  Result:=TMenuLabel.Create(P);
  Result.CapturesEvents:=False;
  if Strong then Result.CustomFont:=MenuFont(True);
  Result.FontSize:=Size;Result.Caption:=S;
  P.InsertFront(Result);
end;

function NewAction(P:TCastleUserInterface;const Id:String;Symbol:TMenuGlyphKind;const S:String;
  Clicked:TNotifyEvent;Style:TMenuButtonStyle;Index:Integer):TMenuAction;
begin
  Result:=TMenuAction.Create(P);Result.Name:=Id;Result.Caption:='';Result.Tag:=Index;
  Result.Style:=Style;Result.OnClick:=Clicked;
  P.InsertFront(Result);
  Result.Define(Symbol,S);
end;

function NewButton(P:TCastleUserInterface;const Id,Text:String;Clicked:TNotifyEvent;
  Style:TMenuButtonStyle;Index:Integer):TMenuButton;
begin
  Result:=TMenuButton.Create(P);Result.Name:=Id;Result.Tag:=Index;
  Result.AutoIcon:=False;Result.AutoSize:=False;Result.Style:=Style;
  Result.Height:=46;Result.FontSize:=15;Result.Caption:=Text;Result.OnClick:=Clicked;
  P.InsertFront(Result);
end;

function NewPanel(P:TCastleUserInterface;Radius:Single):TMenuPanel;
begin
  Result:=TMenuPanel.Create(P);Result.Radius:=Radius;
  P.InsertFront(Result);
end;

function NewSymbol(P:TCastleUserInterface;Symbol:TMenuGlyphKind;const Ink:TCastleColor):TMenuGlyph;
begin
  Result:=TMenuGlyph.Create(P);Result.Kind:=Symbol;
  Result.CapturesEvents:=False;Result.Color:=Ink;P.InsertFront(Result);
end;

procedure FitText(L:TCastleLabel;const S:String;Limit:Single);
begin L.Caption:=MenuEllipsis(S,L.Font,Max(1,Limit)*L.UIScale) end;

procedure FitButton(B:TCastleButton;const S:String;Padding:Single);
begin B.Caption:=MenuEllipsis(S,B.Font,Max(1,B.Width-Padding)*B.UIScale) end;

constructor TMenuAction.Create(AOwner:TComponent);
begin
  inherited;
  AutoSize:=False;AutoIcon:=False;Width:=140;Height:=46;FontSize:=15;
  FMark:=NewPanel(Self,12);FMark.CapturesEvents:=False;FMark.Stroke:=Vector4(0,0,0,0);
  FIcon:=NewSymbol(Self,mgHome,MenuMuted);
  FArrow:=NewSymbol(Self,mgNext,MenuMuted);
  FText:=NewText(Self,'',15);FDetail:=NewText(Self,'',13);
end;

procedure TMenuAction.Define(Symbol:TMenuGlyphKind;const Value:String;
  Mode:TMenuActionLayout;Strong:Boolean;const Hint:String;Chevron:Boolean);
begin
  { CGE initializes Caption from Name. These actions draw their own labels. }
  if Caption<>''then Caption:='';
  FTitle:=Value;FHint:=Hint;FIcon.Kind:=Symbol;FLayout:=Mode;FEmphasize:=Strong;
  FChevron:=Chevron;
  if Mode=alIcon then Tooltip:=Value else Tooltip:='';
  Arrange;
end;

procedure TMenuAction.Tint(const Ink,Base:TCastleColor);
begin
  FIconColor:=Ink;FIconBase:=Base;Arrange;
end;

procedure TMenuAction.Arrange;
var I,G,X,W,T,Padding,Offset:Single;
begin
  FLastScale:=UIScale;FLastWidth:=Width;FLastHeight:=Height;FLastSize:=FontSize;
  I:=Min(26,Min(Width-4,Height-4));I:=Max(1,Min(I,FontSize*1.35));
  G:=Min(9,Width*0.058);
  FMark.Exists:=(FIconBase.W>0)and(FLayout in [alOption,alRow,alIcon])and(Width>=48)and
    ((FLayout<>alRow)or(Width>=288));
  FIcon.Color:=CustomTextColor;
  if FIconColor.W>0 then FIcon.Color:=FIconColor;
  FArrow.Color:=FIcon.Color;
  FText.Color:=CustomTextColor;
  FText.CustomFont:=MenuFont(FEmphasize);
  FText.FontSize:=FontSize;
  FText.Exists:=(FLayout<>alIcon)and(FTitle<>'');
  FDetail.Exists:=(FLayout in [alOption,alRow])and(FHint<>'');
  FArrow.Exists:=FChevron;
  FIcon.Width:=I;FIcon.Height:=I;
  FArrow.Width:=16;FArrow.Height:=16;AtMiddle(FArrow,Width-25);
  Offset:=0;if FChevron then Offset:=21;
  case FLayout of
    alStack:begin
      FIcon.Width:=Min(21,Height*0.42);FIcon.Height:=FIcon.Width;
      FIcon.Anchor(hpMiddle);FIcon.Anchor(vpMiddle,FontSize*0.74);
      { During a scale change the label receives its new UIScale after
        the button. Measure and normalize using the same control. }
      T:=FText.Font.TextWidth(FTitle)/Max(0.01,FText.UIScale);
      if T>Width-3 then begin
        { Below 260 logical units the boosted scale is already applied.
          Keep full navigation labels with a physical floor of 10 pixels. }
        FText.FontSize:=Max(10.0/Max(1.0,UIScale),FontSize*(Width-4)/T);
      end;
      FitText(FText,FTitle,Width-3);
      FText.Anchor(hpMiddle);FText.Anchor(vpMiddle,-FIcon.Height*0.62);
    end;
    alOption,alRow:begin
      Padding:=EnsureRange(Width*0.064,8.0,22.0);
      if FMark.Exists then begin
        T:=Min(48,Height-14);Place(FMark,Padding,(Height-T)*0.5,T,T);
        FMark.Color:=FIconBase;I:=Min(26,T-6);
        FIcon.Width:=I;FIcon.Height:=I;
        AtMiddle(FIcon,Padding+(T-I)*0.5);X:=Padding+T+G+3;
      end else begin
        AtMiddle(FIcon,Padding);X:=Padding+I+G;
      end;
      W:=Width-X-Offset-Padding*0.7;
      FDetail.FontSize:=Max(10,FontSize*0.82);FDetail.Color:=MenuMuted;
      FitText(FDetail,FHint,W);FitText(FText,FTitle,W);
      if FLayout=alRow then begin
        AtMiddle(FDetail,X,-FontSize*0.82);
        AtMiddle(FText,X,IfThen(FDetail.Exists,FontSize*0.75,0));
      end else begin
        AtMiddle(FDetail,X,FontSize*0.75);AtMiddle(FText,X,-FontSize*0.72);
      end;
    end;
    alIcon:begin
      FIcon.Width:=Min(Min(Width,Height)-5,23);FIcon.Height:=FIcon.Width;
      FIcon.Anchor(hpMiddle);FIcon.Anchor(vpMiddle);
      if FMark.Exists then begin
        T:=Min(38,Min(Height,Width));FMark.Color:=FIconBase;FMark.Radius:=T/2;
        Place(FMark,(Width-T)/2,(Height-T)/2,T,T);
      end;
    end;
    else begin
      W:=Width-Offset-I-G-7;
      FitText(FText,FTitle,W);
      T:=FText.Font.TextWidth(FText.Caption)/Max(0.01,UIScale);
      X:=Max(1,(Width-I-G-T-Offset)*0.5);
      AtMiddle(FIcon,X);AtMiddle(FText,X+I+G);
      if FChevron then AtMiddle(FArrow,Width-X-16);
    end;
  end;
end;

procedure TMenuAction.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if(FLastScale<>UIScale)or(FLastHeight<>Height)or(FLastWidth<>Width)or
    (FLastSize<>FontSize)then Arrange;
end;

function TMenuIllustrations.Texture(Source:TCoverSource):TCastleImageControl;
const Names:array[TCoverSource]of String=('island.png','worlds.png','real.png');
begin
  if FTextures[Source]=nil then begin
    FTextures[Source]:=TCastleImageControl.Create(Self);
    FTextures[Source].Url:='castle-data:/menu/illustrations/'+Names[Source];
  end;
  Result:=FTextures[Source];
end;

const
  { Clip and grade in one pass. No screen readback or separate gradient texture.
    Work in screen coordinates so the contrast behind a label stays consistent
    when cropping either the single cover or a cell of the atlas. }
  CoverFS='#ifdef GL_ES'+LineEnding+'precision highp float;'+LineEnding+'#endif'+LineEnding+
    'varying vec2 tex_coord_frag; uniform sampler2D image_texture;'+
    'uniform vec4 rect; uniform vec3 panel;'+
    'void main(){ vec2 p=gl_FragCoord.xy-rect.xy; vec2 size=rect.zw;'+
    'vec2 d=abs(p-0.5*size)-0.5*size+vec2(panel.x);'+
    'float a=clamp(0.5+panel.x-length(max(d,vec2(0.0))),0.0,1.0);'+
    'vec2 t=p/size; vec3 c=texture2D(image_texture,tex_coord_frag).rgb;'+
    'vec3 ink=vec3(0.028,0.135,0.196);'+
    'if(panel.y>2.5) { float k=.13+.87*smoothstep(.37,.88,t.x);'+
    'k*=.44+.56*smoothstep(.04,.31,t.y); c=mix(ink*.72,c,k); }'+
    'else if(panel.y>1.5) c=mix(ink,c,smoothstep(panel.z,panel.z+0.20,t.y));'+
    'else if(panel.y>0.5) { float k=0.10+0.90*smoothstep(0.04,0.70,t.x);'+
    'k*=0.84+0.16*smoothstep(0.0,0.40,t.y); c=mix(ink*0.72,c,k); }'+
    'gl_FragColor=vec4(c,a); }';

var CoverShader:TGLSLProgram;

procedure ReleaseCoverProgram;
begin FreeAndNil(CoverShader) end;

procedure TMenuCover.Render;
const Worlds:array[0..5]of String=('lighthouse-island','forest-mountain',
  'red-canyon','castle-island','neon-district','demo-world');
var I:Integer;S:TCoverSource;Ratio,AnchorX,ArtHeight:Single;
    Image:TDrawableImage;D,Src:TFloatRectangle;P:TGLSLProgram;
begin
  D:=RenderRect;
  if (Illustrations=nil)or(D.Width<1)or(D.Height<1)then Exit;
  S:=csRoad;
  if WorldId='krylatskoye-island'then S:=csIsland;
  for I:=0 to High(Worlds)do if WorldId=Worlds[I]then begin S:=csWorlds;Break end;
  Image:=Illustrations.Texture(S).DrawableImage;
  if Image=nil then begin DrawMenuPanel(D,Radius*UIScale,MenuNight);Exit end;
  Src:=FloatRectangle(0,0,Image.Width,Image.Height);
  if S=csWorlds then
    Src:=FloatRectangle((I mod 2)*Image.Width/2+3,(2-I div 2)*Image.Height/3+3,
      Image.Width/2-6,Image.Height/3-6);
  Ratio:=D.Width/D.Height;ArtHeight:=1;
  if Kind=ckPortrait then begin
    { Keep the route information in the dark part of the gradient,
      also on short screens and below a recovery banner. }
    if CaptionTop<108 then
      ArtHeight:=EnsureRange((CaptionTop+14)*UIScale/D.Height,0.23,0.50)
    else ArtHeight:=EnsureRange((CaptionTop+25)*UIScale/D.Height,0.38,0.535);
    Ratio:=Ratio/ArtHeight;
  end;
  if Src.Width>Src.Height*Ratio then begin
    if S=csIsland then AnchorX:=0.79
    else if Kind=ckPortrait then AnchorX:=0.72
    else AnchorX:=0.5;
    Src.Left:=Src.Left+(Src.Width-Src.Height*Ratio)*AnchorX;
    Src.Width:=Src.Height*Ratio;
  end else begin
    Src.Bottom:=Src.Bottom+(Src.Height-Src.Width/Ratio)*0.46;
    Src.Height:=Src.Width/Ratio;
  end;
  if Kind=ckPortrait then begin
    Src.Bottom:=Src.Bottom+Src.Height-Src.Height/ArtHeight;
    Src.Height:=Src.Height/ArtHeight;
  end;
  if CoverShader=nil then begin
    P:=TGLSLProgram.Create;
    try
      P.Name:='MenuCover';
      P.AttachVertexShader({$I image.vs.inc});
      P.AttachFragmentShader(CoverFS);P.Link;CoverShader:=P;P:=nil;
    finally P.Free end;
  end;
  TDrawableImage.BatchingFlush;
  RenderContext.CurrentProgram:=CoverShader;
  CoverShader.Uniform('rect').SetValue(Vector4(D.Left,D.Bottom,D.Width,D.Height));
  CoverShader.Uniform('panel').SetValue(Vector3(Radius*UIScale,Ord(Kind),1-ArtHeight));
  Image.Alpha:=acBlending;
  Image.CustomShader:=CoverShader;
  try
    Image.Draw(D,Src);
    TDrawableImage.BatchingFlush;
  finally Image.CustomShader:=nil end;
end;

initialization
  ApplicationProperties.OnGLContextClose.Add(@ReleaseCoverProgram);
end.

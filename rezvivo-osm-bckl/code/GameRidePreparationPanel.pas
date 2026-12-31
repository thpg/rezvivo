unit GameRidePreparationPanel;

{$I castleconf.inc}
{$codepage UTF8}

interface

uses Classes, CastleColors, GameMenuTheme, GameRidePreparation;

type
  TRidePreparationPanel=class(TMenuPanel)
  private
    FIcon,FClock:TMenuGlyph;
    FTitle,FStage,FCounter,FPercent,FTime:TMenuLabel;
    FStartTick,FSeconds:QWord;
    FProgress:TRideLoadProgress;
    FLayoutWidth,FLayoutHeight,FLayoutScale:Single;
    FHasLayout:Boolean;
    function NewLabel(const AName:string;const AColor:TCastleColor;Bold:Boolean):TMenuLabel;
  public
    constructor Create(AOwner:TComponent);override;
    procedure HideProgress;
    procedure ShowProgress(const P:TRideLoadProgress);
    procedure Render;override;
  end;

implementation

uses Math, SysUtils, CastleUIControls, CastleVectors, CastleRectangles, UiTranslations;

function TRidePreparationPanel.NewLabel(const AName:string;const AColor:TCastleColor;
  Bold:Boolean):TMenuLabel;
begin
  Result:=TMenuLabel.Create(Self);
  Result.Name:=AName;
  Result.CustomFont:=MenuFont(Bold);
  Result.Color:=AColor;
  InsertFront(Result);
end;

constructor TRidePreparationPanel.Create(AOwner:TComponent);
begin
  inherited;
  Name:='RidePreparation';
  Exists:=False;
  Anchor(hpMiddle);
  Anchor(vpMiddle);
  Radius:=20;
  Color:=MenuNight;
  Stroke:=Vector4(0.13,0.36,0.42,1);
  FIcon:=TMenuGlyph.Create(Self);
  FIcon.Kind:=mgBicycle;
  FIcon.Color:=MenuLime;
  InsertFront(FIcon);
  FClock:=TMenuGlyph.Create(Self);
  FClock.Kind:=mgClock;
  FClock.Color:=Vector4(0.61,0.78,0.82,1);
  InsertFront(FClock);
  FTime:=NewLabel('RidePreparationTime',FClock.Color,False);
  FTitle:=NewLabel('RidePreparationTitle',Vector4(0.78,0.90,0.93,1),False);
  FCounter:=NewLabel('RidePreparationCount',FTitle.Color,True);
  FStage:=NewLabel('RidePreparationStage',MenuSurface,True);
  FPercent:=NewLabel('RidePreparationPercent',MenuLime,True);
end;

procedure TRidePreparationPanel.HideProgress;
begin
  Exists:=False;
  FHasLayout:=False;
end;

procedure TRidePreparationPanel.ShowProgress(const P:TRideLoadProgress);
const
  StageText:array[TRideLoadStage] of string=('Rider and bicycle','Riders',
    'Pedestrian outfits','Spectators','Cars','Character shaders','Scenery shaders',
    'Finishing graphics');
var
  W,H,S,Pad,RightInset:Single;
  Seconds:QWord;

  procedure Fit(L:TMenuLabel;Size,Space:Single);
  var Actual:Single;
  begin
    L.FontSize:=Size;
    Actual:=L.Font.TextWidth(L.Caption)/Max(0.01,UIScale);
    if Actual>Space then L.FontSize:=Max(1,Trunc(Size*Space/Actual));
  end;

begin
  if Parent=nil then Exit;
  Exists:=True;
  if not FHasLayout then FStartTick:=GetTickCount64;
  Seconds:=(GetTickCount64-FStartTick) div 1000;
  W:=Parent.EffectiveWidth;
  H:=Parent.EffectiveHeight;
  if FHasLayout and (FSeconds=Seconds) and (FLayoutWidth=W) and (FLayoutHeight=H) and (FLayoutScale=UIScale)
    and (FProgress.Stage=P.Stage) and (FProgress.Completed=P.Completed)
    and (FProgress.Total=P.Total) and (FProgress.Percent=P.Percent) then Exit;
  FSeconds:=Seconds;
  FLayoutWidth:=W;FLayoutHeight:=H;FLayoutScale:=UIScale;
  FHasLayout:=True;
  FProgress:=P;
  Width:=Min(580,Max(1,W-24));
  S:=Min(1,Min(Width/460,Max(1,H-16)/166));
  Height:=166*S;
  Pad:=26*S;
  Radius:=20*S;

  FIcon.Width:=34*S;FIcon.Height:=34*S;
  FIcon.Anchor(hpLeft,Pad);FIcon.Anchor(vpMiddle,46*S);
  FCounter.Exists:=P.Total>1;
  FCounter.Caption:=IntToStr(P.Completed)+' / '+IntToStr(P.Total);
  FCounter.FontSize:=19*S;
  FCounter.Anchor(hpRight,-Pad);FCounter.Anchor(vpMiddle,46*S);
  FTitle.Caption:=UiText('Preparing the ride…');
  FTitle.Anchor(hpLeft,Pad+46*S);FTitle.Anchor(vpMiddle,46*S);
  RightInset:=Pad;
  if FCounter.Exists then RightInset:=RightInset+96*S;
  FTime.Caption:=Format('%d:%.2d',[FSeconds div 60,FSeconds mod 60]);
  FTime.FontSize:=18*S;
  FTime.Anchor(hpRight,-RightInset);
  FTime.Anchor(vpMiddle,46*S);
  FClock.Width:=20*S;FClock.Height:=20*S;
  FClock.Anchor(hpRight,-RightInset-57*S);
  FClock.Anchor(vpMiddle,46*S);
  Fit(FTitle,21*S,Width-Pad-RightInset-138*S);

  FPercent.Caption:=IntToStr(P.Percent)+'%';
  FPercent.FontSize:=44*S;
  FPercent.Anchor(hpRight,-Pad);FPercent.Anchor(vpMiddle,-10*S);
  FStage.Caption:=UiText(StageText[P.Stage]);
  FStage.Anchor(hpLeft,Pad);FStage.Anchor(vpMiddle,-10*S);
  Fit(FStage,31*S,Width-2*Pad-138*S);
end;

procedure TRidePreparationPanel.Render;
var R,Track:TFloatRectangle;S:Single;
begin
  R:=RenderRect;
  S:=R.Height/166;
  DrawMenuPanel(FloatRectangle(R.Left-2*S,R.Bottom-5*S,R.Width+4*S,R.Height+5*S),
    22*S,Vector4(0,0.03,0.06,0.24));
  inherited;
  Track:=FloatRectangle(R.Left+26*S,R.Bottom+23*S,R.Width-52*S,12*S);
  DrawMenuPanel(Track,6*S,Vector4(0.13,0.30,0.36,1));
  Track.Width:=Track.Width*FProgress.Percent/100;
  DrawMenuPanel(Track,6*S,MenuLime);
end;

end.

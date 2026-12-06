unit GameColorDialog;
{$mode objfpc}{$H+}
{$codepage UTF8}
interface
uses Classes, CastleVectors, CastleControls, CastleUIControls, CastleKeysMouse,
  GameMenuTheme, GameMenuDialog;
type
  { A small generated texture, not a per-frame shader or native OS dialog.
    The same mouse/touch interaction is used on desktop and mobile. }
  TColorPlane = class(TCastleImageControl)
  private
    FHsv:TVector3;
    FHueOnly,FDragging:Boolean;
    FFinger:TFingerIndex;
    FMarker:TCastleRectangleControl;
    FOnPick:TNotifyEvent;
    procedure RebuildImage;
    procedure PlaceMarker;
    procedure Pick(const P:TVector2);
  public
    constructor Create(AOwner:TComponent);override;
    procedure Configure(HueOnly:Boolean);
    procedure SetHsv(const Value:TVector3);
    procedure CancelDrag;
    procedure Resize;override;
    function Press(const Event:TInputPressRelease):Boolean;override;
    function Release(const Event:TInputPressRelease):Boolean;override;
    function Motion(const Event:TInputMotion):Boolean;override;
    property Hsv:TVector3 read FHsv;
    property OnPick:TNotifyEvent read FOnPick write FOnPick;
  end;

  TMenuColorDialog = class(TMenuDialog)
  private
    FSV,FHue:TColorPlane;
    FPreview:TCastleRectangleControl;
    FFields:TMenuFlow;
    FHex:TMenuEdit;
    FRgb:array[0..2]of TMenuEdit;
    FApply:TMenuButton;
    FError:TMenuLabel;
    FColor:TVector3;
    FChanging:Boolean;
    FOnApply:TNotifyEvent;
    procedure Picked(Sender:TObject);
    procedure Edited(Sender:TObject);
    procedure ApplyClicked(Sender:TObject);
    procedure CloseClicked(Sender:TObject);
    procedure SyncFields;
    procedure LayoutPalette;
  public
    constructor Create(AOwner:TComponent);override;
    procedure Open(AContainer:TCastleContainer;const Initial:TVector3;const Caption:String);
    procedure Cancel;
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    property SelectedColor:TVector3 read FColor;
    property OnApply:TNotifyEvent read FOnApply write FOnApply;
  end;
implementation
uses SysUtils,Math,CastleColors,CastleImages,UiTranslations;

constructor TColorPlane.Create(AOwner:TComponent);
var Inner:TCastleRectangleControl;
begin
  inherited;Stretch:=True;
  FMarker:=TCastleRectangleControl.Create(Self);FMarker.Color:=Black;
  FMarker.Width:=12;FMarker.Height:=12;FMarker.CapturesEvents:=False;
  Inner:=TCastleRectangleControl.Create(Self);Inner.Color:=White;
  Inner.Width:=8;Inner.Height:=8;Inner.Anchor(hpMiddle);Inner.Anchor(vpMiddle);
  Inner.CapturesEvents:=False;FMarker.InsertFront(Inner);InsertFront(FMarker);
end;

procedure TColorPlane.Configure(HueOnly:Boolean);
begin FHueOnly:=HueOnly;RebuildImage;PlaceMarker end;

procedure TColorPlane.RebuildImage;
var Img:TRGBImage;X,Y,W,H:Integer;C:TVector3;
begin
  if FHueOnly then begin W:=256;H:=1 end else begin W:=128;H:=128 end;
  Img:=TRGBImage.Create(W,H);
  for Y:=0 to H-1 do for X:=0 to W-1 do begin
    if FHueOnly then C:=HsvToRgb(Vector3(6*X/(W-1),1,1))
    else C:=HsvToRgb(Vector3(FHsv.X,X/(W-1),Y/(H-1)));
    Img.PixelPtr(X,Y)^:=Vector3Byte(Round(C.X*255),Round(C.Y*255),Round(C.Z*255));
  end;
  Image:=Img; { ImageControl owns and releases the previous texture. }
end;

procedure TColorPlane.PlaceMarker;
var X,Y:Single;
begin
  if FMarker=nil then Exit;
  if FHueOnly then begin X:=FHsv.X/6;Y:=0.5 end else begin X:=FHsv.Y;Y:=FHsv.Z end;
  FMarker.Anchor(hpLeft,EnsureRange(X*EffectiveWidth,6.0,Max(6.0,EffectiveWidth-6))-6);
  FMarker.Anchor(vpBottom,EnsureRange(Y*EffectiveHeight,6.0,Max(6.0,EffectiveHeight-6))-6);
end;

procedure TColorPlane.SetHsv(const Value:TVector3);
var ChangedHue:Boolean;
begin
  ChangedHue:=Abs(FHsv.X-Value.X)>0.0001;FHsv:=Value;
  if ChangedHue and not FHueOnly then RebuildImage;
  PlaceMarker;
end;

procedure TColorPlane.Pick(const P:TVector2);
var Q:TVector2;
begin
  if (EffectiveWidth<=0)or(EffectiveHeight<=0)then Exit;
  Q:=ContainerToLocalPosition(P,True);
  if FHueOnly then FHsv.X:=6*EnsureRange(Q.X/EffectiveWidth,0.0,1.0)
  else begin FHsv.Y:=EnsureRange(Q.X/EffectiveWidth,0.0,1.0);
    FHsv.Z:=EnsureRange(Q.Y/EffectiveHeight,0.0,1.0) end;
  PlaceMarker;if Assigned(FOnPick)then FOnPick(Self);
end;

procedure TColorPlane.CancelDrag;
begin FDragging:=False end;
procedure TColorPlane.Resize;
begin inherited;PlaceMarker end;
function TColorPlane.Press(const Event:TInputPressRelease):Boolean;
var P:TVector2;
begin
  Result:=inherited;
  if Result then Exit;
  P:=ContainerToLocalPosition(Event.Position,True);
  if(P.X<0)or(P.Y<0)or(P.X>=EffectiveWidth)or(P.Y>=EffectiveHeight)then Exit;
  if Event.IsMouseButton(buttonLeft)then begin
    FDragging:=True;FFinger:=Event.FingerIndex;Pick(Event.Position);Result:=True;
  end;
end;
function TColorPlane.Release(const Event:TInputPressRelease):Boolean;
begin
  Result:=inherited;
  if FDragging and(Event.FingerIndex=FFinger)and Event.IsMouseButton(buttonLeft)then begin
    Pick(Event.Position);FDragging:=False;Result:=True;
  end;
end;
function TColorPlane.Motion(const Event:TInputMotion):Boolean;
begin
  Result:=inherited;
  if FDragging and(Event.FingerIndex=FFinger)then begin Pick(Event.Position);Result:=True end;
end;

constructor TMenuColorDialog.Create(AOwner:TComponent);
var Row:TCastleUserInterface;Label_:TMenuLabel;I:Integer;
  function Field(const Caption,ControlName:String;W:Single):TMenuEdit;
  begin
    Row:=TCastleUserInterface.Create(Self);Row.Width:=W;Row.Height:=70;FFields.InsertFront(Row);
    Label_:=TMenuLabel.Create(Self);Label_.Caption:=Caption;Label_.FontSize:=14;
    Label_.Anchor(hpLeft);Label_.Anchor(vpTop);Row.InsertFront(Label_);
    Result:=TMenuEdit.Create(Self);Result.Name:=ControlName;Result.Width:=W;Result.Height:=40;
    Result.FontSize:=17;Result.Anchor(vpBottom);Result.OnChange:=@Edited;Row.InsertFront(Result);
  end;
begin
  inherited;Name:='CustomColorDialog';Exists:=False;PreferredWidth:=520;PreferredHeight:=620;
  CloseButton.Name:='ColorCancel';BindUiText(CloseButton,'Cancel');CloseButton.OnClick:=@CloseClicked;
  FPreview:=TCastleRectangleControl.Create(Self);FPreview.Height:=36;FPreview.WidthFraction:=1;
  Content.InsertFront(FPreview);
  FSV:=TColorPlane.Create(Self);FSV.Name:='ColorSaturationValue';FSV.Height:=210;
  FSV.Configure(False);FSV.OnPick:=@Picked;Content.InsertFront(FSV);
  FHue:=TColorPlane.Create(Self);FHue.Name:='ColorHue';FHue.Height:=40;
  FHue.Configure(True);FHue.OnPick:=@Picked;Content.InsertFront(FHue);
  FFields:=TMenuFlow.Create(Self);FFields.Spacing:=8;Content.InsertFront(FFields);
  FHex:=Field('HEX','ColorHex',132);FHex.MaxLength:=7;
  FHex.AllowedChars:=['#','0'..'9','a'..'f','A'..'F'];
  for I:=0 to 2 do begin
    FRgb[I]:=Field(Copy('RGB',I+1,1),'Color'+Copy('RGB',I+1,1),76);
    FRgb[I].MaxLength:=3;FRgb[I].AllowedChars:=['0'..'9'];
  end;
  FError:=TMenuLabel.Create(Self);FError.FontSize:=14;FError.Exists:=False;
  BindUiText(FError,'Enter #RRGGBB or RGB values from 0 to 255');Content.InsertFront(FError);
  FApply:=TMenuButton.Create(Self);FApply.Name:='ColorApply';FApply.Style:=mbPrimary;
  FApply.MinHeight:=44;FApply.FontSize:=17;FApply.OnClick:=@ApplyClicked;
  BindUiText(FApply,'Apply');Content.InsertFront(FApply);
end;

procedure TMenuColorDialog.LayoutPalette;
var W:Single;
begin
  if(FSV=nil)or(Content.EffectiveWidth<=0)then Exit;
  W:=Content.EffectiveWidth;FSV.Width:=W;FHue.Width:=W;FApply.Width:=W;
  FSV.Height:=Min(210,Max(140,W*0.60));
  { A child size change does not call Resize (that event is for the container).
    Reposition the handles against the arranged palette, not its initial width. }
  FSV.SetHsv(FSV.Hsv);FHue.SetHsv(FHue.Hsv);
end;
procedure TMenuColorDialog.Resize;
begin inherited;LayoutPalette end;
procedure TMenuColorDialog.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin inherited;LayoutPalette end;

procedure TMenuColorDialog.SyncFields;
begin
  FChanging:=True;
  try
    FHex.Text:='#'+IntToHex(Round(FColor.X*255),2)+IntToHex(Round(FColor.Y*255),2)+IntToHex(Round(FColor.Z*255),2);
    FRgb[0].Text:=IntToStr(Round(FColor.X*255));FRgb[1].Text:=IntToStr(Round(FColor.Y*255));
    FRgb[2].Text:=IntToStr(Round(FColor.Z*255));FPreview.Color:=Vector4(FColor,1);
    FError.Exists:=False;FApply.Enabled:=True;
  finally FChanging:=False end;
end;

procedure TMenuColorDialog.Open(AContainer:TCastleContainer;const Initial:TVector3;const Caption:String);
var H:TVector3;
begin
  Cancel;FColor:=Initial;H:=RgbToHsv(FColor);FSV.SetHsv(H);FHue.SetHsv(H);SyncFields;
  Title.Caption:=UiText('Custom color')+' — '+Caption;
  Show(AContainer);LayoutPalette;Arrange;
end;
procedure TMenuColorDialog.Cancel;
var I:Integer;
begin
  FSV.CancelDrag;FHue.CancelDrag;
  FHex.Focused:=False;for I:=0 to 2 do FRgb[I].Focused:=False;
  Exists:=False;
end;
procedure TMenuColorDialog.CloseClicked(Sender:TObject);
begin Cancel end;
procedure TMenuColorDialog.ApplyClicked(Sender:TObject);
begin
  if not FApply.Enabled then Exit;
  Cancel;if Assigned(FOnApply)then FOnApply(Self);
end;
procedure TMenuColorDialog.Picked(Sender:TObject);
var H:TVector3;
begin
  H:=FSV.Hsv;
  if Sender=FHue then H.X:=FHue.Hsv.X;
  FSV.SetHsv(H);FHue.SetHsv(H);FColor:=HsvToRgb(H);SyncFields;
end;
procedure TMenuColorDialog.Edited(Sender:TObject);
var S:String;V:LongInt;I:Integer;C,H:TVector3;Valid:Boolean;
begin
  if FChanging then Exit;Valid:=True;
  if Sender=FHex then begin
    S:=Trim(FHex.Text);if Copy(S,1,1)='#'then Delete(S,1,1);
    Valid:=(Length(S)=6)and TryStrToInt('$'+S,V);
    if Valid then C:=Vector3((V shr 16)/255.0,((V shr 8) and 255)/255.0,(V and 255)/255.0);
  end else begin
    C:=Vector3(0,0,0);
    for I:=0 to 2 do begin
      if not TryStrToInt(FRgb[I].Text,V)then begin Valid:=False;Break end;
      if(V<0)or(V>255)then begin Valid:=False;Break end;
      case I of 0:C.X:=V/255.0;1:C.Y:=V/255.0;2:C.Z:=V/255.0 end;
    end;
  end;
  FApply.Enabled:=Valid;FError.Exists:=not Valid;
  if not Valid then Exit;
  FColor:=C;H:=RgbToHsv(C);FSV.SetHsv(H);FHue.SetHsv(H);SyncFields;
end;
end.

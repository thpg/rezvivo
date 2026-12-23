{ Non-blocking modal actions shared by the ride, compact timer and main menu.
  A confirmation owns its controls, not the underlying ride. The real action
  runs only after removing the modal from input dispatch. }
unit GameMenuSheets;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes, CastleUIControls, CastleControls, CastleKeysMouse, GameMenuTheme,
  GameMenuDialog, GameUiNavigation;
type
  TMenuSheet=class(TMenuDialog)
  private
    FKeys:TUiKeyboardNavigation;
    FAccept:TNotifyEvent;
    FDismissing:Boolean;
    procedure ClickClose(Sender:TObject);
    procedure ClickAccept(Sender:TObject);
  public
    constructor Create(AOwner:TComponent);override;
    function AddText(const AText:String;Emphasize:Boolean=False):TMenuLabel;
    function AddAction(const AName,AText:String;Click:TNotifyEvent;
      AStyle:TMenuButtonStyle=mbSecondary;ATag:Integer=0):TMenuButton;
    procedure Open(AContainer:TCastleContainer;const Heading:String);
    procedure Dismiss;
    function PreviewPress(const Event:TInputPressRelease):Boolean;override;
    procedure RenderOverChildren;override;
  end;

procedure ConfirmMenuAction(AOwner:TComponent;AContainer:TCastleContainer;
  const ATitle,Subject,Details,Action:String;OnAccept:TNotifyEvent;
  Index:Integer=0;Danger:Boolean=True;const ControlName:String='ConfirmFinish');

implementation
uses Math,SysUtils,CastleApplicationProperties,UiTranslations;

constructor TMenuSheet.Create(AOwner:TComponent);
begin
  inherited;
  PreferredWidth:=520;
  Title.CustomFont:=MenuFont(True);
  Title.FontSize:=20;
  CloseButton.Name:='DismissSheet';
  CloseButton.AutoIcon:=False;
  CloseButton.OnClick:=@ClickClose;
  FKeys:=TUiKeyboardNavigation.Create(Self);
  FKeys.Exists:=False;
  InsertFront(FKeys);
end;

function TMenuSheet.AddText(const AText:String;Emphasize:Boolean):TMenuLabel;
begin
  Result:=TMenuLabel.Create(Self);
  Result.Caption:=AText;
  Result.CapturesEvents:=False;
  if Emphasize then begin Result.CustomFont:=MenuFont(True);Result.FontSize:=17 end
  else begin Result.Color:=MenuMuted;Result.FontSize:=16 end;
  Content.InsertFront(Result);
end;

function TMenuSheet.AddAction(const AName,AText:String;Click:TNotifyEvent;
  AStyle:TMenuButtonStyle;ATag:Integer):TMenuButton;
begin
  Result:=TMenuButton.Create(Self);Result.Name:=AName;
  Result.AutoIcon:=False;Result.AutoSize:=False;Result.Style:=AStyle;
  Result.FontSize:=16;Result.Height:=48;Result.WidthFraction:=1;
  Result.Tag:=ATag;Result.Caption:=AText;Result.OnClick:=Click;
  Content.InsertFront(Result);
end;

function TMenuSheet.PreviewPress(const Event:TInputPressRelease):Boolean;
begin
  if(FKeys<>nil)and FKeys.Handle(Event,Self)then Exit(True);
  Result:=inherited;
end;

procedure TMenuSheet.RenderOverChildren;
begin
  inherited;
  FKeys.Render;
end;

procedure TMenuSheet.Open(AContainer:TCastleContainer;const Heading:String);
begin
  Title.Caption:=Heading;Show(AContainer);
  PreferredHeight:=Max(188,Scroll.Border.Top+Content.Height+22);
  Arrange;
end;

procedure TMenuSheet.Dismiss;
begin
  if FDismissing then Exit;
  FDismissing:=True;
  FKeys.Clear;Exists:=False;
  if Parent<>nil then Parent.RemoveControl(Self)
  else if Container<>nil then Container.Controls.Remove(Self);
  if Owner<>nil then Owner.RemoveComponent(Self);
  ApplicationProperties.FreeDelayed(Self);
end;

procedure TMenuSheet.ClickClose(Sender:TObject);
begin Dismiss end;

procedure TMenuSheet.ClickAccept(Sender:TObject);
var Handler:TNotifyEvent;
begin
  if FDismissing then Exit;
  Handler:=FAccept;
  Dismiss;
  if Assigned(Handler)then Handler(Self);
end;

procedure ConfirmMenuAction(AOwner:TComponent;AContainer:TCastleContainer;
  const ATitle,Subject,Details,Action:String;OnAccept:TNotifyEvent;
  Index:Integer;Danger:Boolean;const ControlName:String);
var D:TMenuSheet;B:TMenuButton;
begin
  if (AContainer=nil)or not Assigned(OnAccept)then Exit;
  D:=TMenuSheet.Create(AOwner);D.Tag:=Index;
  D.FAccept:=OnAccept;
  D.Title.Caption:=ATitle;
  BindUiText(D.CloseButton,'Cancel');
  D.CloseButton.Name:='CancelFinish';
  if Subject<>''then D.AddText(Subject,True);
  if Details<>''then D.AddText(Details);
  B:=D.AddAction(ControlName,Action,@D.ClickAccept,mbPrimary);
  if Danger then B.Style:=mbDanger;
  D.PreferredHeight:=312;
  D.Show(AContainer);
  D.PreferredHeight:=Max(210,D.Scroll.Border.Top+D.Content.Height+22);
  D.Arrange;
end;
end.

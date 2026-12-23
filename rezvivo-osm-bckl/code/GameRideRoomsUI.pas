unit GameRideRoomsUI;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,CastleUIControls,CastleControls,CastleKeysMouse,GameMenuTheme,GameUiNavigation,GameMenuDialog,GameMenuRoutes;
type
  TViewRideRooms=class(TCastleView)
  private
    FKeyboard:TUiKeyboardNavigation;
    FDialog:TMenuDialog;
    FRoute:TMenuRoute;
    FCode:TCastleEdit;
    FStatus, FSource,FCodeLabel:TCastleLabel;
    FCreate,FJoin,FRide,FLeave,FSignIn,FCopy:TMenuButton;
    procedure RefreshSource;
    procedure ClickCreate(Sender:TObject);
    procedure ClickJoin(Sender:TObject);
    procedure ClickRide(Sender:TObject);
    procedure ClickLeave(Sender:TObject);
    procedure ClickSignIn(Sender:TObject);
    procedure ClickClose(Sender:TObject);
    procedure ClickCopy(Sender:TObject);
  public
    SourceKind,SourceFile,SourceTitle:string;
    OnRide,OnSignIn,OnRoomChanged:TNotifyEvent;
    procedure Start;override;
    procedure Stop;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    function PreviewPress(const Event:TInputPressRelease):Boolean;override;
    function Press(const Event:TInputPressRelease):Boolean;override;
  end;
implementation
uses SysUtils,CastleVectors,GameRideRooms,UiTranslations,VeloSiteAPI,GameClientUpdate,GameReadyRoutes,GameUserData;
procedure TViewRideRooms.Start;
var L:TCastleLabel;
  function Button(const Name,Key:string;Handler:TNotifyEvent):TMenuButton;
  begin
    Result:=TMenuButton.Create(FreeAtStop);Result.Name:=Name;Result.AutoIcon:=False;
    Result.AutoSize:=False;Result.FontSize:=16;Result.Height:=46;Result.WidthFraction:=1;
    BindUiText(Result,Key);Result.Style:=mbWhite;
    Result.OnClick:=Handler;FDialog.Content.InsertFront(Result);
  end;
begin
  inherited;
  FDialog:=TMenuDialog.Create(FreeAtStop);InsertFront(FDialog);
  BindUiText(FDialog.Title,'Ride with a friend');
  FDialog.CloseButton.Name:='RoomClose';FDialog.CloseButton.OnClick:=@ClickClose;
  FSource:=TMenuLabel.Create(FreeAtStop);FSource.FontSize:=17;FDialog.Content.InsertFront(FSource);
  FDialog.PreferredWidth:=544;
  RefreshSource;
  FCreate:=Button('RoomCreate','Create room',@ClickCreate);
  L:=TMenuLabel.Create(FreeAtStop);BindUiText(L,'Room code');L.FontSize:=15;FDialog.Content.InsertFront(L);
  FCodeLabel:=L;
  FCode:=TMenuEdit.Create(FreeAtStop);FCode.Name:='RoomCode';FCode.Text:='';FCode.Width:=310;FCode.Height:=44;FCode.FontSize:=20;
  FDialog.Content.InsertFront(FCode);
  FJoin:=Button('RoomJoin','Join room',@ClickJoin);
  FStatus:=TMenuLabel.Create(FreeAtStop);FStatus.Name:='RoomStatus';FStatus.FontSize:=18;FDialog.Content.InsertFront(FStatus);
  FRide:=Button('RoomRide','Ride together',@ClickRide);FRide.Style:=mbPrimary;
  FCopy:=Button('RoomCopy','Copy code',@ClickCopy);
  FLeave:=Button('RoomLeave','Leave room',@ClickLeave);
  FSignIn:=Button('RoomSignIn','Sign in',@ClickSignIn);
  FSignIn.Style:=mbPrimary;FCreate.Style:=mbPrimary;
  FKeyboard:=TUiKeyboardNavigation.Create(FreeAtStop);InsertFront(FKeyboard);
end;
procedure TViewRideRooms.RefreshSource;
begin
  FreeAndNil(FRoute);
  if SourceKind='dream'then begin
    FRoute:=TMenuRoute.Create(rmkDream,SourceTitle,SourceFile);
    FRoute.Request(False);FSource.Caption:=UiText('Game world');
  end else FSource.Caption:=UiText('Route')+UiSeparator+SourceTitle;
end;
procedure TViewRideRooms.Stop;
begin FreeAndNil(FRoute);if FKeyboard<>nil then FKeyboard.Clear;inherited;FKeyboard:=nil;FDialog:=nil;end;
procedure TViewRideRooms.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var RoomActive,Busy,Authorized,Automatic:Boolean;S:string;I:TRideRoomInfo;
begin
  inherited;RideRooms.Update;RoomActive:=RideRooms.Active;Busy:=RideRooms.Busy;
  Authorized:=VeloSite.IsAuthorized;I:=RideRooms.Info;
  if RoomActive and (I.Kind='dream')and(I.WorldId<>'')and
    ((SourceKind<>'dream')or (SourceTitle<>I.WorldId))then begin
    SourceKind:='dream';SourceTitle:=I.WorldId;
    SourceFile:=MenuRoutePath(rmkDream,SourceTitle);RefreshSource;
  end else if RoomActive and (I.Kind='real')and(I.RouteFile<>'')and
    ((SourceKind<>'real')or(SourceFile<>I.RouteFile))then begin
    SourceKind:='real';SourceFile:=I.RouteFile;
    SourceTitle:=ReadyRoutes.Title(SourceFile);RefreshSource;
  end;
  if Assigned(FRoute)and FRoute.Poll then FSource.Caption:=UiText('Game world')+UiSeparator+FRoute.Caption;
  Automatic:=I.SessionToken<>'';
  FCreate.Enabled:=Authorized and not Busy and not RoomActive and(SourceFile<>'');
  FJoin.Enabled:=Authorized and not Busy and not RoomActive;
  FCopy.Exists:=RoomActive and not Automatic;FCopy.Enabled:=not Busy;
  FCode.Enabled:=not Busy and not RoomActive;
  FRide.Exists:=RoomActive;FRide.Enabled:=not Busy;FLeave.Enabled:=not Busy;
  FSignIn.Exists:=not Authorized and not Automatic and not Busy;
  FCode.Exists:=not Automatic and Authorized and not RoomActive;
  FCodeLabel.Exists:=FCode.Exists;FJoin.Exists:=FCode.Exists;FCreate.Exists:=FCode.Exists;
  FLeave.Exists:=RoomActive and not Automatic;
  FSource.Exists:=not Automatic;
  if FSignIn.Exists then FDialog.PreferredHeight:=264
  else if RoomActive then FDialog.PreferredHeight:=406
  else FDialog.PreferredHeight:=454;
  if Busy then S:=UiText('Connecting to room...')
  else if RideRooms.ErrorText<>''then S:=UiText(RideRooms.ErrorText)
  else if Automatic then begin
    S:=UiText('Shared route room')+#10+ReadyRoutes.Title(I.RouteFile)+#10+UiText('Smart-trainer riders on this route join automatically.');
    if RideRooms.RelayError<>''then S:=S+#10+UiText('Connection lost. Reconnecting...');
  end else if RoomActive then begin
    S:=UiText('Room code')+': '+I.Code+#10+UiText('Share this code with your friend.');
    if RideRooms.RelayError<>''then S:=S+#10+UiText('Connection lost. Reconnecting...');
    if FCode.Text<>''then FCode.Text:='';
  end else if not Authorized then S:=UiText('Sign in to ride with a friend.')
  else S:=UiText('Create a room for the selected world, or enter your friend''s code.');
  if S<>FStatus.Caption then FStatus.Caption:=S;
end;
procedure TViewRideRooms.ClickCreate(Sender:TObject);
begin if ClientCanUseOnlineServices then RideRooms.CreateRoom(SourceKind,SourceFile);end;
procedure TViewRideRooms.ClickCopy(Sender:TObject);
begin if RideRooms.Active then Clipboard.AsText:=RideRooms.Info.Code;end;
procedure TViewRideRooms.ClickJoin(Sender:TObject);
begin if ClientCanUseOnlineServices then RideRooms.Join(FCode.Text);end;
procedure TViewRideRooms.ClickRide(Sender:TObject);
begin
  if not RideRooms.Active or RideRooms.Busy then Exit;
  if not ClientCanUseOnlineServices then Exit;
  Container.PopView(Self);if Assigned(OnRide)then OnRide(Self);
end;
procedure TViewRideRooms.ClickLeave(Sender:TObject);
begin RideRooms.Leave;if Assigned(OnRoomChanged)then OnRoomChanged(Self);end;
procedure TViewRideRooms.ClickSignIn(Sender:TObject);
begin Container.PopView(Self);if Assigned(OnSignIn)then OnSignIn(Self);end;
procedure TViewRideRooms.ClickClose(Sender:TObject);
begin RideRooms.Cancel;Container.PopView(Self);end;
function TViewRideRooms.PreviewPress(const Event:TInputPressRelease):Boolean;
begin Result:=inherited;if not Result and(FKeyboard<>nil)then Result:=FKeyboard.Handle(Event,Self);end;
function TViewRideRooms.Press(const Event:TInputPressRelease):Boolean;
begin Result:=inherited;if not Result and Event.IsKey(keyEscape)then ClickClose(nil);Result:=True;end;
end.

unit GameViewConnectors;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses GameMenuTheme,GameMenuKit, Classes, SysUtils, CastleUIControls, CastleControls, GameMenuTile,
  GameRouteLibraryData;
type
  TConnectorsPage=class(TMenuEmbeddedPage)
  private
    FScroll:TMenuScrollView;
    FBody:TMenuPanel;
    FStatus,FProgress,FUpload,FError,FTitle,FIntro,FNote,FKeyLabel:TMenuLabel;
    FLogged,FBusy:Boolean;
    FKey:TCastleEdit;
    FConnect,FSync,FDisconnect,FHelp,FLogin:TMenuButton;
    FTask:TRouteTask;
    FUserId:Int64;
    FPoll:Single;
    FConnected:Boolean;
    procedure ClickSignIn(Sender:TObject);
    procedure AskDisconnect(Sender:TObject);
    procedure ClickConnect(Sender:TObject);
    procedure ClickSync(Sender:TObject);
    procedure ClickDisconnect(Sender:TObject);
    procedure ClickSettings(Sender:TObject);
    procedure Request(const Method,Path,Body:String);
    procedure Refresh;
    procedure ApplyState;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure Resize;override;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;
implementation
uses Math,GameViewMenu,GameAccountChange,GameRideHistory,GameMenuSheets,
  GameWorkoutSchedule,UiTranslations,fpjson,CastleOpenDocument,VeloSiteAPI;

constructor TConnectorsPage.Create(AOwner:TComponent);
begin
  inherited;FullSize:=True;
  FScroll:=TMenuScrollView.Create(Self);
  FScroll.FullSize:=True;FScroll.ScrollArea.AutoSizeToChildren:=False;InsertFront(FScroll);
  FBody:=NewPanel(FScroll.ScrollArea,18);
  FTitle:=NewText(FBody,'Intervals.icu',23,True);FTitle.CustomFont:=MenuHeading;
  FIntro:=NewText(FBody,'',16);FIntro.Color:=MenuMuted;
  BindUiText(FIntro,'Connect Intervals.icu for routes, training schedule and smart-trainer uploads.');
  FStatus:=NewText(FBody,'',16,True);
  FKeyLabel:=NewText(FBody,'',15,True);BindUiText(FKeyLabel,'Personal API key');
  FKey:=TMenuEdit.Create(FBody);FKey.Name:='ConnectorApiKey';FKey.Text:='';
  FKey.PasswordChar:='*';FKey.FontSize:=16;FBody.InsertFront(FKey);
  FLogin:=NewButton(FBody,'ServiceSignIn','',@ClickSignIn,mbPrimary);
  FConnect:=NewButton(FBody,'ConnectIntervals','',@ClickConnect,mbPrimary);
  FSync:=NewButton(FBody,'SyncIntervals','',@ClickSync,mbPrimary);
  FDisconnect:=NewButton(FBody,'DisconnectIntervals','',@AskDisconnect,mbDanger);
  FHelp:=NewButton(FBody,'IntervalsHelp','',@ClickSettings,mbWhite);
  FUpload:=NewText(FBody,'',15);FUpload.Name:='IntervalsUploadStatus';FUpload.Caption:='';
  FProgress:=NewText(FBody,'',15);
  FError:=NewText(FBody,'',15);FError.Color:=MenuError;
  FNote:=NewText(FBody,'',14);FNote.Color:=MenuMuted;
end;

procedure TConnectorsPage.ClickSignIn(Sender:TObject);
var Blocked:String;
begin
  Blocked:=RideHistoryForRider(0).AccountChangeError(False);
  if Blocked=''then Blocked:=RiderAccountChangeError(0);
  if Blocked<>''then begin FError.Caption:=UiText(Blocked);Resize;Exit end;
  ViewMenu.OpenLocalRiderLogin(0);
end;

procedure TConnectorsPage.AskDisconnect(Sender:TObject);
begin
  if not FConnected then Exit;
  ConfirmMenuAction(Self,Container,UiText('Disconnect'), 'Intervals.icu',
    UiText('Disconnecting does not remove imported routes.'),UiText('Disconnect'),
    @ClickDisconnect,0,True,'ConfirmDisconnect');
end;

procedure TConnectorsPage.Resize;
var Pad,W,Y,BW:Single;Small:Boolean;
  procedure Line(L:TMenuLabel;Gap:Single);
  begin
    L.Exists:=L.Caption<>'';
    if not L.Exists then Exit;
    L.MaxWidth:=W;AtTop(L,Pad,Y);Y:=Y+L.EffectiveHeight+Gap;
  end;
  procedure Pair(A,B:TMenuButton;const LeftTitle,RightTitle:String);
  begin
    Place(A,Pad,Y,BW,46);FitButton(A,UiText(LeftTitle));
    if B<>nil then begin
      if Small then begin Y:=Y+54;Place(B,Pad,Y,BW,46)end
      else Place(B,Pad+BW+10,Y,BW,46);
      FitButton(B,UiText(RightTitle));
    end;
    Y:=Y+62;
  end;
begin
  inherited;
  if FBusy or(FNote=nil)or(EffectiveWidth<=0)then Exit;
  FBusy:=True;
  try
    FScroll.ScrollArea.Width:=Max(1,EffectiveWidth-10);
    FBody.Width:=Min(900,FScroll.ScrollArea.Width);AtTop(FBody,0,2);
    Pad:=IfThen(FBody.Width<405,14,24);W:=Max(1,FBody.Width-2*Pad);
    Small:=W<440;Y:=Pad;
    BW:=IfThen(Small,W,Min(244,(W-10)*0.5));
    Line(FTitle,10);Line(FIntro,20);Line(FStatus,18);
    FLogin.Exists:=not FLogged;
    FKey.Exists:=FLogged and not FConnected;
    FKeyLabel.Exists:=FKey.Exists;FConnect.Exists:=FKey.Exists;FHelp.Exists:=FKey.Exists;
    FSync.Exists:=FLogged and FConnected;FDisconnect.Exists:=FSync.Exists;
    FNote.Exists:=FLogged;
    if FLogin.Exists then Pair(FLogin,nil,'Sign in','')
    else if FKey.Exists then begin
      Line(FKeyLabel,8);
      FKey.Width:=Min(498,W);AtTop(FKey,Pad,Y);Y:=Y+FKey.EffectiveHeight+12;
      Pair(FConnect,FHelp,'Connect','Where to get the key');
    end else Pair(FSync,FDisconnect,'Synchronize','Disconnect');
    Line(FError,14);Line(FUpload,12);Line(FProgress,12);
    if FLogged then begin
      FNote.Caption:=UiText('Import starts with your latest rides and continues in the background.')+
        ' '+UiText('Files without GPS are skipped. Disconnecting does not remove imported routes.');
      Line(FNote,0);
    end;
    FBody.Height:=Y+Pad;FScroll.ScrollArea.Height:=FBody.Height+16;
  finally FBusy:=False end;
end;

destructor TConnectorsPage.Destroy;
begin RouteDetach(FTask);inherited;end;

procedure TConnectorsPage.PageShown;
begin
  inherited;RouteDetach(FTask);FScroll.Scroll:=0;
  FUserId:=VeloSite.CachedProfile.Id;FLogged:=(FUserId>0)and VeloSite.IsAuthorized;
  FConnected:=False;FKey.Text:='';FError.Caption:='';FProgress.Caption:='';FUpload.Caption:='';
  if FLogged then FStatus.Caption:=UiText('Loading...')else
    FStatus.Caption:=UiText('Sign in to REZVIVO to connect a service.');
  FPoll:=0;Resize;
  if FLogged then Refresh;
end;
procedure TConnectorsPage.PageHidden;
begin inherited;RouteDetach(FTask);FKey.Text:='';end;
procedure TConnectorsPage.Request(const Method,Path,Body:String);
begin
  if FTask<>nil then Exit;
  if(FUserId<=0)or(not VeloSite.IsAuthorized)then begin BindUiText(FStatus, 'Sign in to REZVIVO to connect a service.');Exit;end;
  FTask:=TRouteTask.Create(FUserId,Method,Path,Body);FTask.Start;
  FConnect.Enabled:=False;FSync.Enabled:=False;FDisconnect.Enabled:=False;
end;
procedure TConnectorsPage.Refresh;
begin Request('GET','/connectors','');end;
procedure TConnectorsPage.ClickConnect(Sender:TObject);
var O:TJSONObject;
begin
  if Trim(FKey.Text)=''then begin FError.Caption:=UiText('Enter the key from Settings → Developer Settings on Intervals.icu');Resize;Exit end;
  O:=TJSONObject.Create(['api_key',Trim(FKey.Text)]);
  try FError.Caption:='';Request('POST','/connectors/intervals/key',O.AsJSON);finally O.Free;end;
  FKey.Text:='';FStatus.Caption:=UiText('Checking key…');Resize;
end;
procedure TConnectorsPage.ClickSync(Sender:TObject);
begin FError.Caption:='';Request('POST','/connectors/intervals/sync','{}');end;
procedure TConnectorsPage.ClickDisconnect(Sender:TObject);
begin FError.Caption:='';Request('DELETE','/connectors/intervals','{}');end;
procedure TConnectorsPage.ClickSettings(Sender:TObject);
begin OpenDocument('https://intervals.icu/settings');end;
procedure TConnectorsPage.ApplyState;
var O,S,J:TJSONObject;A:TJSONArray;D:TJSONData;Text,Stage:String;
begin
  if not(FTask.Response is TJSONObject)then Exit;
  O:=TJSONObject(FTask.Response);D:=O.Find('items');if not(D is TJSONArray)then Exit;A:=TJSONArray(D);if A.Count=0 then Exit;
  S:=TJSONObject(A[0]);FConnected:=S.Get('connected',False);
  FConnect.Exists:=not FConnected;FKey.Exists:=not FConnected;FSync.Exists:=FConnected;FDisconnect.Exists:=FConnected;
  if FConnected then FStatus.Caption:=UiText('Connected · ')+S.Get('name','Intervals') else BindUiText(FStatus, 'Intervals is not connected');
  BindUiText(FUpload,'Completed smart-trainer rides upload automatically. Simulations are excluded.');
  if FConnected and(S.Find('can_upload')<>nil)and not S.Get('can_upload',False)then
    BindUiText(FUpload,'Upload permission is missing. Reconnect Intervals.icu.');
  D:=S.Find('upload_job');
  if FConnected and(D is TJSONObject)then begin
    J:=TJSONObject(D);Stage:=J.Get('status','');
    if Stage='done'then begin
      if J.Get('processed',Int64(0))>0 then Text:=UiText('Last ride uploaded to Intervals.icu')
      else Text:=UiText('Ride upload cancelled');
    end else if Stage='failed'then Text:=UiText('Ride upload failed. Reconnect Intervals.icu to retry.')
    else if Stage='cancelled'then Text:=UiText('Ride upload cancelled')
    else Text:=UiText('Ride queued for Intervals.icu. Upload runs in the background.');
    FUpload.Caption:=FUpload.Caption+LineEnding+Text;
  end;
  FProgress.Caption:='';D:=S.Find('job');
  if D is TJSONObject then begin J:=TJSONObject(D);Stage:=J.Get('status','');
    if Stage='done'then Text:=UiText('Import completed') else if Stage='failed'then Text:=UiText('Import stopped') else
    if Stage='retry'then Text:=UiText('Waiting to retry') else if Stage='cancelled'then Text:=UiText('Import cancelled') else Text:=UiText('Import in progress');
    FProgress.Caption:=Text+UiText(' · Imported: ')+IntToStr(J.Get('processed',Int64(0)))+
      UiText(', skipped: ')+IntToStr(J.Get('skipped',Int64(0)));
    if J.Get('error','')<>''then FProgress.Caption:=FProgress.Caption+LineEnding+J.Get('error','');
    FSync.Enabled:=(Stage='done')or(Stage='failed')or(Stage='cancelled');
  end;
end;
procedure TConnectorsPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var WasRead:Boolean;
begin
  inherited;
  if(FUserId<>VeloSite.CachedProfile.Id)or(FLogged<>((FUserId>0)and VeloSite.IsAuthorized))then PageShown;
  if not FLogged then Exit;
  if(FTask<>nil)and FTask.Done then
  begin
    FConnect.Enabled:=True;FSync.Enabled:=True;FDisconnect.Enabled:=True;
    WasRead:=FTask.Method='GET';
    if FTask.ErrorText<>''then FError.Caption:=FTask.ErrorText else if WasRead then ApplyState;
    if not WasRead and(FTask.ErrorText='')then WorkoutSchedule.ConnectionChanged;
    FreeAndNil(FTask);FPoll:=0;Resize;if not WasRead then Refresh;
  end;
  FPoll:=FPoll+SecondsPassed;if FPoll>5 then begin FPoll:=0;Refresh;end;
end;
end.

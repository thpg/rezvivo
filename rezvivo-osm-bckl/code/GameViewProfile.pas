{ Each local rider has a separate form and asynchronous sync state.
  Interface and rendering preferences live in GameViewSettings. }
unit GameViewProfile;

{$mode objfpc}{$H+}
{$codepage UTF8}

interface

uses GameMenuTheme,GameMenuKit,
  Classes, SysUtils, SyncObjs,
  CastleUIControls, CastleControls,
  CastleVectors, CastleColors,
  VeloSiteAPI,
  GameMenuTile, GameViewConnectors, GameTrainingZonesUI;

type
  TProfileTab = (ptMain, ptConnections, ptRider);
  TProfileAsyncAction = (paaIdle, paaPatch, paaLogout, paaRefresh, paaImportZones);
  TProfileAsyncState  = (pasIdle, pasRunning, pasSucceeded, pasFailed);

  TProfilePatchData = record
    Nickname: String;
    Weight:   Single;
    FtpW:     Integer;
    ZonesJSON: String;
  end;

  TProfileThread = class(TThread)
  private
    FApi: TVeloSiteAPI;
    FProfileIndex: Integer;
    FAction:       TProfileAsyncAction;
    FPatch:        TProfilePatchData;
    FLock:         TCriticalSection;
    FState:        TProfileAsyncState;
    FErrorMessage: String;
    FAccountToken:QWord;
  protected
    procedure Execute; override;
  public
    property State:  TProfileAsyncState  read FState;
    property Action: TProfileAsyncAction read FAction;

    constructor Create(AAction: TProfileAsyncAction; AProfileIndex: Integer = 0);
    destructor  Destroy; override;
    procedure Start;reintroduce;

    procedure SetPatchData(const APatch: TProfilePatchData);
    function  TakeError: String;
  end;

  TProfilePage = class(TMenuEmbeddedPage)
  private
    FProfileIndex:Integer;
    FActiveTab:TProfileTab;
    FLoaded,FProfileDirty,FZonesExpanded,FReflow:Boolean;
    FAutoSaveDelay:Single;
    FOwnerKey,FImportNickname,FImportWeight:String;
    FInitialNickname,FInitialWeight,FInitialFtp:String;
    FBackground:TProfileThread;
    FHeading:TMenuLabel;
    FBack:TMenuAction;
    FTabs:array[TProfileTab]of TMenuAction;
    FScroll:TMenuScrollView;
    FProfileSection,FRiderSection:TMenuPanel;
    FConnectionsPage:TConnectorsPage;
    FLabelStatus,FLabelPlan,FLabelHint,FLabelRiderHint:TMenuLabel;
    FNameLabel,FWeightLabel,FFtpLabel,FGenderLabel,FGenderHint:TMenuLabel;
    FEditNickname,FEditWeight,FEditFtp:TMenuEdit;
    FButtonSave,FButtonLogout,FButtonGotoLogin,FEvents:TMenuButton;
    FButtonRiderSave,FButtonImportZones,FZonesToggle:TMenuButton;
    FBtnGenderMale,FBtnGenderFemale:TMenuButton;
    FZonesEditor:TTrainingZonesEditor;
    function GetProfileTab:String;
    procedure ClickTab(Sender:TObject);
    procedure ClickBack(Sender:TObject);
    procedure SelectTab(ATab:TProfileTab);
    procedure LayoutProfile;
    procedure ToggleZones(Sender:TObject);
    procedure ClickGender(Sender:TObject);
    procedure UpdateGenderButtons;
    procedure ProfileEdited(Sender:TObject);
    procedure ClickSave(Sender:TObject);
    procedure AskImportZones(Sender:TObject);
    procedure ClickImportZones(Sender:TObject);
    procedure ClickLogout(Sender:TObject);
    procedure ClickGotoLogin(Sender:TObject);
    procedure ClickEvents(Sender:TObject);
    procedure BuildForm;
    procedure RefreshFromCache;
    procedure SetHint(const AText:String;AIsError:Boolean);
    procedure HandleAsyncCompletion;
    procedure SetProfileIndex(Value:Integer);
  public
    property ProfileIndex:Integer read FProfileIndex write SetProfileIndex;
    property TabName:String read GetProfileTab;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure ShowConnections;
    procedure ShowAccount;
    procedure ShowRider;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;

implementation

uses UiTranslations, Math,StrUtils,GameMenuSheets,
  GameViewMenu, GameViewLogin,
  AppSettings, GameLocalization, GameUserData,GameRouteLibraryData,GameAccountChange,GameRideHistory;

{ ══════════════════════════════════════════════════════════════════
  TProfileThread
  ══════════════════════════════════════════════════════════════════ }

constructor TProfileThread.Create(AAction: TProfileAsyncAction; AProfileIndex: Integer);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FProfileIndex := AProfileIndex;
  FApi := RiderApi(AProfileIndex);
  FAction := AAction;
  FLock := TCriticalSection.Create;
  FState := pasIdle;
end;

destructor TProfileThread.Destroy;
begin
  if not Suspended then WaitFor;
  EndAccountChange(FAccountToken);
  FLock.Free;
  inherited;
end;

procedure TProfileThread.SetPatchData(const APatch: TProfilePatchData);
begin
  FPatch := APatch;
end;

procedure TProfileThread.Start;
begin
  try
    if FAction=paaLogout then FAccountToken:=BeginAccountChange(FProfileIndex);
    inherited Start;
    if Suspended then raise EThread.Create('Could not start account request');
  except on E:Exception do begin
    EndAccountChange(FAccountToken);FAccountToken:=0;
    FErrorMessage:=E.Message;FState:=pasFailed;
  end;end;
end;

procedure TProfileThread.Execute;
begin
  try
  FLock.Enter;
  try FState := pasRunning;
  finally FLock.Leave; end;

  try
    case FAction of
      paaPatch:
        begin
          FApi.PatchProfile(FPatch.Nickname, FPatch.Weight, FPatch.FtpW, FPatch.ZonesJSON);
          FApi.RefreshProfile;
        end;
      paaImportZones:
        begin
          FApi.ImportTrainingZones;
          FApi.RefreshProfile;
        end;
      paaLogout:
        FApi.Logout;
      paaRefresh:
        FApi.RefreshProfile;
    end;
    FLock.Enter;
    try FState := pasSucceeded;
    finally FLock.Leave; end;
  except
    on E: Exception do
    begin
      FLock.Enter;
      try
        FErrorMessage := E.Message;
        FState := pasFailed;
      finally FLock.Leave; end;
    end;
  end;
  finally EndAccountChange(FAccountToken);FAccountToken:=0;end;
end;

function TProfileThread.TakeError: String;
begin
  FLock.Enter;
  try Result := FErrorMessage;
  finally FLock.Leave; end;
end;

{ ══════════════════════════════════════════════════════════════════
  TProfilePage
  ══════════════════════════════════════════════════════════════════ }

procedure TProfilePage.SetProfileIndex(Value:Integer);
begin
  if(Value<0)or(Value>=LocalRiderCount)then raise ERangeError.Create('Invalid rider');
  if FLoaded and(Value<>FProfileIndex)then
    raise EInvalidOperation.Create('Profile form belongs to another rider');
  FProfileIndex:=Value;
end;

const
  TabNames:array[TProfileTab]of String=('ProfileTabMain','ProfileTabConnections','ProfileTabRider');
  TabKeys:array[TProfileTab]of String=('Account','Connections','Rider settings');
  TabSymbols:array[TProfileTab]of TMenuGlyphKind=(mgUser,mgLink,mgBicycle);

constructor TProfilePage.Create(AOwner:TComponent);
var Tab:TProfileTab;
begin
  inherited;
  FullSize:=True;
  FHeading:=NewText(Self,'',30,True);FHeading.CustomFont:=MenuHeading;
  FBack:=NewAction(Self,'ProfileBack',mgBack,UiText('Back'),@ClickBack,mbWhite);
  for Tab:=Low(Tab)to High(Tab)do
    FTabs[Tab]:=NewAction(Self,TabNames[Tab],TabSymbols[Tab],UiText(TabKeys[Tab]),
      @ClickTab,mbWhite,Ord(Tab));
  FScroll:=TMenuScrollView.Create(Self);
  FScroll.FullSize:=True;FScroll.ScrollArea.AutoSizeToChildren:=False;InsertFront(FScroll);
end;

destructor TProfilePage.Destroy;
begin
  DetachBackgroundThread(FBackground);FBackground:=nil;
  inherited;
end;

function TProfilePage.GetProfileTab:String;
begin
  case FActiveTab of
    ptRider:Result:='rider';
    ptConnections:Result:='connectors';
    else Result:='profile';
  end;
end;

procedure TProfilePage.BuildForm;
  function Field(Parent:TMenuPanel;const Id:String):TMenuEdit;
  begin
    Result:=TMenuEdit.Create(Parent);Result.Name:=Id;Result.FontSize:=17;
    Result.OnChange:=@ProfileEdited;Parent.InsertFront(Result);
  end;
  function LabelFor(Parent:TMenuPanel;const Key:String):TMenuLabel;
  begin
    Result:=NewText(Parent,'',16,True);
    BindUiText(Result,Key);
  end;
  function Button(Parent:TMenuPanel;const Id,Key:String;Event:TNotifyEvent;
    Style:TMenuButtonStyle=mbWhite;Index:Integer=0):TMenuButton;
  begin
    Result:=NewButton(Parent,Id,'',Event,Style,Index);
    BindUiText(Result,Key);
  end;
begin
  FProfileSection:=NewPanel(FScroll.ScrollArea,18);
  FLabelStatus:=NewText(FProfileSection,'',18,True);FLabelStatus.Color:=MenuSuccess;
  FLabelPlan:=NewText(FProfileSection,'',15);FLabelPlan.Color:=MenuMuted;
  FNameLabel:=LabelFor(FProfileSection,'Nickname:');
  FEditNickname:=Field(FProfileSection,'ProfileNickname');
  FButtonSave:=Button(FProfileSection,'ProfileSave','Save',@ClickSave,mbPrimary);
  FButtonLogout:=Button(FProfileSection,'ProfileSignOut','Sign out of account',@ClickLogout,mbDanger);
  FButtonGotoLogin:=Button(FProfileSection,'ProfileSignIn','Sign in to sync',@ClickGotoLogin);
  FLabelHint:=NewText(FProfileSection,'',15);FLabelHint.Color:=MenuMuted;
  FEvents:=Button(FProfileSection,'AccountEvents','Events',@ClickEvents,mbWhite);

  FRiderSection:=NewPanel(FScroll.ScrollArea,18);
  FWeightLabel:=LabelFor(FRiderSection,'Weight (kg):');
  FEditWeight:=Field(FRiderSection,'ProfileWeight');
  FFtpLabel:=LabelFor(FRiderSection,'FTP (W):');
  FEditFtp:=Field(FRiderSection,'ProfileFtp');
  FGenderLabel:=LabelFor(FRiderSection,'Gender');
  FBtnGenderMale:=Button(FRiderSection,'GenderMale','Male',@ClickGender);
  FBtnGenderFemale:=Button(FRiderSection,'GenderFemale','Female',@ClickGender,mbWhite,1);
  FGenderHint:=NewText(FRiderSection,'',14);FGenderHint.Color:=MenuMuted;
  BindUiText(FGenderHint,'Used for the rider model in Bike fit and races. Saved locally.');
  FZonesToggle:=Button(FRiderSection,'ProfileZones','Training zones',@ToggleZones);
  FZonesEditor:=TTrainingZonesEditor.Create(FRiderSection);
  FZonesEditor.Name:='ProfileTrainingZones';FZonesEditor.Exists:=False;
  FZonesEditor.OnEdited:=@ProfileEdited;FRiderSection.InsertFront(FZonesEditor);
  FButtonImportZones:=Button(FRiderSection,'ProfileImportZones','Import zones and FTP',@AskImportZones);
  FButtonRiderSave:=Button(FRiderSection,'ProfileSaveRider','Save',@ClickSave,mbPrimary);
  FLabelRiderHint:=NewText(FRiderSection,'',15);FLabelRiderHint.Color:=MenuMuted;
end;

procedure TProfilePage.ClickBack(Sender:TObject);
begin ViewMenu.MenuBack end;

procedure TProfilePage.ClickTab(Sender:TObject);
begin SelectTab(TProfileTab(TComponent(Sender).Tag)) end;

procedure TProfilePage.ShowAccount;
begin SelectTab(ptMain) end;
procedure TProfilePage.ShowRider;
begin SelectTab(ptRider) end;
procedure TProfilePage.ShowConnections;
begin SelectTab(ptConnections) end;

procedure TProfilePage.SelectTab(ATab:TProfileTab);
begin
  { The sync service uses the main account. Other riders have their own
    sign-in and zone imports, but cannot edit the primary rider's key. }
  if(ATab=ptConnections)and(FProfileIndex<>0)then ATab:=ptMain;
  if Assigned(FConnectionsPage)and FConnectionsPage.Exists and(ATab<>ptConnections)then begin
    FConnectionsPage.PageHidden;
    FConnectionsPage.Exists:=False;
  end;
  if FActiveTab<>ATab then FScroll.Scroll:=0;
  FActiveTab:=ATab;
  FScroll.Exists:=ATab<>ptConnections;
  FProfileSection.Exists:=ATab=ptMain;
  FRiderSection.Exists:=ATab=ptRider;
  if ATab=ptConnections then begin
    if FConnectionsPage=nil then begin
      FConnectionsPage:=TConnectorsPage.Create(Self);
      FConnectionsPage.Name:='ProfileConnections';
      FConnectionsPage.Exists:=False;
      InsertFront(FConnectionsPage);
    end;
    if not FConnectionsPage.Exists then begin
      FConnectionsPage.Exists:=True;FConnectionsPage.PageShown;
    end;
  end;
  Resize;
end;

procedure TProfilePage.PageShown;
begin
  inherited;
  if FProfileSection=nil then BuildForm;
  HandleAsyncCompletion;
  if not FLoaded or (FOwnerKey<>RiderDataDir(FProfileIndex))or
     (not FProfileDirty and not Assigned(FBackground))then RefreshFromCache;
  FScroll.Scroll:=0;SelectTab(ptMain);
  if RiderApi(FProfileIndex).IsAuthorized and not Assigned(FBackground)then begin
    SetHint(T('Loading profile...'),False);
    FBackground:=TProfileThread.Create(paaRefresh,FProfileIndex);FBackground.Start;
  end;
end;

procedure TProfilePage.PageHidden;
begin
  if FProfileDirty then ClickSave(nil);
  if Assigned(FConnectionsPage)and FConnectionsPage.Exists then begin
    FConnectionsPage.PageHidden;FConnectionsPage.Exists:=False;
  end;
  inherited;
end;

procedure TProfilePage.RefreshFromCache;
var P:TVeloSiteProfile;E:TVeloSiteEntitlements;Logged:Boolean;
begin
  P:=EffectiveRiderProfile(FProfileIndex);
  E:=RiderApi(FProfileIndex).CachedEntitlements;
  Logged:=RiderApi(FProfileIndex).IsAuthorized;
  FOwnerKey:=RiderDataDir(FProfileIndex);
  FButtonLogout.Exists:=Logged;FButtonLogout.Enabled:=True;
  FButtonGotoLogin.Exists:=not Logged;FButtonImportZones.Exists:=Logged;
  FButtonImportZones.Enabled:=True;FButtonSave.Enabled:=True;FButtonRiderSave.Enabled:=True;
  FEvents.Exists:=FProfileIndex=0;
  if not Logged then FLabelStatus.Caption:=T('Local profile — no account required')
  else if P.Email<>''then FLabelStatus.Caption:=T('Signed in as ')+P.Email
  else FLabelStatus.Caption:=T('Signed in (profile not loaded yet)');
  if not E.HasAccess then FLabelPlan.Caption:=T('Free plan')
  else if E.Source<>''then FLabelPlan.Caption:=T('Subscription active (')+E.Source+')'
  else FLabelPlan.Caption:=T('Subscription active');
  FEditNickname.Text:=P.Nickname;
  if P.WeightKg>0 then FEditWeight.Text:=FormatFloat('0.0',P.WeightKg)else FEditWeight.Text:='';
  if P.FtpW>0 then FEditFtp.Text:=IntToStr(P.FtpW)else FEditFtp.Text:='';
  FInitialNickname:=FEditNickname.Text;FInitialWeight:=FEditWeight.Text;FInitialFtp:=FEditFtp.Text;
  FZonesEditor.Load(P.TrainingZonesJSON,FEditFtp);
  FZonesEditor.Exists:=FZonesExpanded;
  UpdateGenderButtons;
  FLabelHint.Caption:='';FLabelRiderHint.Caption:=T('Changes are saved automatically on this computer.');
  FLabelRiderHint.Color:=MenuMuted;
  FProfileDirty:=False;FLoaded:=True;
  Resize;
end;

procedure TProfilePage.LayoutProfile;
var W,Gap,Y,X,Pad,BodyW,CW,BW,DH,HeaderH,RowW:Single;
    Tab:TProfileTab;B:TMenuButton;Small,Short:Boolean;
    LabelText,NameText:String;
  procedure Line(L:TMenuLabel;const After:Single);
  begin
    L.Exists:=L.Caption<>'';
    if not L.Exists then Exit;
    L.MaxWidth:=CW;AtTop(L,Pad,Y);Y:=Y+L.EffectiveHeight+After;
  end;
  procedure Section(Host:TMenuPanel);
  begin
    Place(Host,0,2,BodyW,Y+Pad);
    FScroll.ScrollArea.Height:=Host.Height+18;
  end;
begin
  W:=Max(1,EffectiveWidth);
  Short:=EffectiveHeight<425;
  HeaderH:=IfThen(Short,55,IfThen(W<680,68,82));
  BW:=Min(120,Max(80,W*0.24));
  Place(FBack,W-BW,(HeaderH-44)*0.5,BW,44);FBack.Define(mgBack,T('Back'));
  NameText:=EffectiveRiderProfile(FProfileIndex).Nickname;
  if (LocalRiderCount>1)then LabelText:=T('Rider')+' '+IntToStr(FProfileIndex+1)
  else LabelText:=T('Profile');
  if NameText<>''then LabelText:=LabelText+UiSeparator+NameText;
  FHeading.FontSize:=IfThen(W<450,21,IfThen(Short,24,30));
  FitText(FHeading,LabelText,W-BW-10);AtTop(FHeading,0,(HeaderH-FHeading.EffectiveHeight)/2);
  Gap:=IfThen(W<480,4,10);X:=0;
  if FProfileIndex=0 then BW:=Min(210,(W-2*Gap)/3)
  else BW:=Min(210,(W-Gap)/2);
  for Tab:=Low(Tab)to High(Tab)do begin
    FTabs[Tab].Exists:=(Tab<>ptConnections)or(FProfileIndex=0);
    if not FTabs[Tab].Exists then Continue;
    LabelText:=T(TabKeys[Tab]);
    if BW<164 then case Tab of
      ptMain:LabelText:=T('Account');
      ptRider:LabelText:=T('Rider');
      ptConnections:LabelText:=T('Services');
    end;
    SelectMenuButton(FTabs[Tab],Tab=FActiveTab);
    FTabs[Tab].FontSize:=IfThen(BW<95,11,IfThen(BW<164,13,15));
    if BW<164 then begin
      Place(FTabs[Tab],X,HeaderH,BW,54);
      FTabs[Tab].Define(TabSymbols[Tab],LabelText,alStack,Tab=FActiveTab);
    end else begin
      Place(FTabs[Tab],X,HeaderH,BW,46);
      FTabs[Tab].Define(TabSymbols[Tab],LabelText,alInline,Tab=FActiveTab);
    end;
    X:=X+BW+Gap;
  end;
  HeaderH:=HeaderH+FTabs[ptMain].Height+IfThen(Short,6,14);
  if FConnectionsPage<>nil then FConnectionsPage.Border.Top:=HeaderH;
  if FActiveTab=ptConnections then Exit;
  FScroll.Border.Top:=HeaderH;
  BodyW:=Min(900,Max(1,W-10));FScroll.ScrollArea.Width:=Max(1,W-10);
  Pad:=IfThen(BodyW<405,14,24);
  CW:=Max(1,BodyW-2*Pad);Y:=Pad;
  Small:=CW<438;
  if FActiveTab=ptMain then begin
    FLabelStatus.FontSize:=IfThen(Small,16,19);
    Line(FLabelStatus,8);Line(FLabelPlan,26);
    Line(FNameLabel,8);
    FEditNickname.Width:=Min(500,CW);AtTop(FEditNickname,Pad,Y);
    Y:=Y+FEditNickname.EffectiveHeight+18;
    if FButtonLogout.Exists then B:=FButtonLogout else B:=FButtonGotoLogin;
    if Small then begin
      Place(FButtonSave,Pad,Y,CW,46);Y:=Y+56;
      Place(B,Pad,Y,CW,46);
    end else begin
      Place(FButtonSave,Pad,Y,174,46);
      Place(B,Pad+186,Y,Min(280,CW-186),46);
    end;
    B.FontSize:=IfThen(CW<240,13,15);
    Y:=Y+60;Line(FLabelHint,12);
    if FEvents.Exists then begin Place(FEvents,Pad,Y,Min(174,CW),44);Y:=Y+44 end;
    Section(FProfileSection);
  end else begin
    RowW:=Min(250,(CW-12)/2);
    FWeightLabel.FontSize:=IfThen(RowW<120,13,16);
    FFtpLabel.FontSize:=FWeightLabel.FontSize;
    FWeightLabel.MaxWidth:=RowW;FFtpLabel.MaxWidth:=RowW;
    AtTop(FWeightLabel,Pad,Y);AtTop(FFtpLabel,Pad+RowW+12,Y);
    Y:=Y+Max(FWeightLabel.EffectiveHeight,FFtpLabel.EffectiveHeight)+8;
    FEditWeight.Width:=RowW;FEditFtp.Width:=RowW;
    AtTop(FEditWeight,Pad,Y);AtTop(FEditFtp,Pad+RowW+12,Y);
    Y:=Y+FEditWeight.EffectiveHeight+20;
    Line(FGenderLabel,8);
    FBtnGenderMale.FontSize:=IfThen(RowW<98,13,15);
    FBtnGenderFemale.FontSize:=FBtnGenderMale.FontSize;
    Place(FBtnGenderMale,Pad,Y,RowW,44);
    Place(FBtnGenderFemale,Pad+RowW+12,Y,RowW,44);
    Y:=Y+52;Line(FGenderHint,20);
    Place(FZonesToggle,Pad,Y,Min(258,CW),46);
    FitButton(FZonesToggle,IfThen(FZonesExpanded,T('Hide training zones'),T('Training zones')));
    Y:=Y+56;
    if FZonesEditor.Exists then begin
      FZonesEditor.Width:=CW;FZonesEditor.Arrange;AtTop(FZonesEditor,Pad,Y);
      DH:=FZonesEditor.EffectiveHeight;
      Y:=Y+DH+12;
    end;
    if FButtonImportZones.Exists then begin
      Place(FButtonImportZones,Pad,Y,Min(360,CW),46);
      FitButton(FButtonImportZones,T('Import zones and FTP'));
      Y:=Y+56;
    end;
    Place(FButtonRiderSave,Pad,Y,Min(180,CW),46);
    Y:=Y+58;Line(FLabelRiderHint,0);
    Section(FRiderSection);
  end;
end;

procedure TProfilePage.Resize;
begin
  inherited;
  if FReflow or not FLoaded or (EffectiveWidth<=0)or(EffectiveHeight<=0)then Exit;
  FReflow:=True;
  try LayoutProfile finally FReflow:=False end;
end;

procedure TProfilePage.ToggleZones(Sender:TObject);
begin
  FZonesExpanded:=not FZonesExpanded;
  FZonesEditor.Exists:=FZonesExpanded;Resize;
end;

procedure TProfilePage.AskImportZones(Sender:TObject);
begin
  if (FBackground<>nil)or not RiderApi(FProfileIndex).IsAuthorized then Exit;
  ConfirmMenuAction(Self,Container,T('Import zones and FTP'),LocalRider(FProfileIndex).DisplayName,
    T('Replace the current training zones and FTP with the values from Intervals.icu?'),
    T('Replace'),@ClickImportZones,FProfileIndex,False,'ConfirmZoneImport');
end;

procedure TProfilePage.SetHint(const AText: String; AIsError: Boolean);
  procedure ApplyTo(ALabel: TCastleLabel);
  begin
    if ALabel = nil then Exit;
    ALabel.Caption := AText;
    if AIsError then ALabel.Color := MenuError
    else ALabel.Color := MenuSuccess;
  end;
begin
  ApplyTo(FLabelHint);
  ApplyTo(FLabelRiderHint);
  Resize;
end;

procedure TProfilePage.ClickEvents(Sender:TObject);
begin ViewMenu.OpenTab('events');end;

procedure TProfilePage.ClickGotoLogin(Sender: TObject);
var Blocked:String;
begin
  Blocked:=RideHistoryForRider(FProfileIndex).AccountChangeError(False);
  if Blocked=''then Blocked:=RiderAccountChangeError(FProfileIndex);
  if Blocked<>''then begin SetHint(UiText(Blocked),True);Exit;end;
  { Логин остаётся полноэкранным вью; после успешного входа он сам
    возвращается на ViewMenu. }
  ViewLogin.ProfileIndex := FProfileIndex;
  ViewMenu.OpenChildView(ViewLogin);
end;

procedure TProfilePage.ClickSave(Sender: TObject);
var
  Patch: TProfilePatchData;
  W: Single;
  FtpV: Integer;
  FS: TFormatSettings;
begin
  if not FLoaded or (FOwnerKey<>RiderDataDir(FProfileIndex))then Exit;

  Patch.Nickname := Trim(FEditNickname.Text);
  Patch.Weight := 0;
  Patch.FtpW := 0;
  Patch.ZonesJSON := '';
  if Assigned(FZonesEditor) then
    try
      Patch.ZonesJSON := FZonesEditor.ReadChanges;
    except
      on E: Exception do begin
        SelectTab(ptRider);
        SetHint(E.Message,True);
        Exit;
      end;
    end;

  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  if Trim(FEditWeight.Text) <> '' then
  begin
    if not TryStrToFloat(StringReplace(Trim(FEditWeight.Text), ',', '.', []),
      W, FS) then
    begin
      SelectTab(ptRider);
      SetHint(T('Weight: invalid number'), True);
      Exit;
    end;
    if (W < 30) or (W > 250) then
    begin
      SelectTab(ptRider);
      SetHint(T('Weight must be between 30 and 250 kg'), True);
      Exit;
    end;
    Patch.Weight := W;
  end;
  if Trim(FEditFtp.Text) <> '' then
  begin
    if not TryStrToInt(Trim(FEditFtp.Text), FtpV) then
    begin
      SelectTab(ptRider);
      SetHint(T('FTP must be an integer'), True);
      Exit;
    end;
    if (FtpV < 50) or (FtpV > 700) then
    begin
      SelectTab(ptRider);
      SetHint(T('FTP must be between 50 and 700 W'), True);
      Exit;
    end;
    Patch.FtpW := FtpV;
  end;

  try SaveLocalRider(Patch.Nickname,Patch.Weight,Patch.FtpW,Patch.ZonesJSON,FProfileIndex);
  except on E:Exception do begin SetHint(E.Message,True);Exit;end;end;
  FInitialNickname:=FEditNickname.Text;FInitialWeight:=FEditWeight.Text;FInitialFtp:=FEditFtp.Text;
  FProfileDirty:=Assigned(FBackground);
  SetHint(T('Saved locally'), False);
  if not RiderApi(FProfileIndex).IsAuthorized or Assigned(FBackground)then Exit;
  FButtonSave.Enabled := False;
  FButtonRiderSave.Enabled := False;
  FButtonImportZones.Enabled := False;
  FBackground := TProfileThread.Create(paaPatch, FProfileIndex);
  FBackground.SetPatchData(Patch);
  FBackground.Start;
end;

procedure TProfilePage.ClickImportZones(Sender: TObject);
begin
  if Assigned(FBackground) or not RiderApi(FProfileIndex).IsAuthorized then Exit;
  SetHint(UiText('Loading zones and FTP from Intervals.icu…'),False);
  FImportNickname := FEditNickname.Text;
  FImportWeight := FEditWeight.Text;
  FButtonSave.Enabled := False;
  FButtonRiderSave.Enabled := False;
  FButtonImportZones.Enabled := False;
  FBackground := TProfileThread.Create(paaImportZones, FProfileIndex);
  FBackground.Start;
end;

procedure TProfilePage.ClickLogout(Sender: TObject);
var Blocked:String;
begin
  Blocked:=RideHistoryForRider(FProfileIndex).AccountChangeError(False);
  if Blocked=''then Blocked:=RiderAccountChangeError(FProfileIndex);
  if Blocked<>''then begin SetHint(UiText(Blocked),True);Exit;end;
  if Assigned(FBackground) then Exit;
  SetHint(T('Signing out...'), False);
  FButtonLogout.Enabled := False;
  FBackground := TProfileThread.Create(paaLogout, FProfileIndex);
  FBackground.Start;
end;

procedure TProfilePage.HandleAsyncCompletion;
var
  Action: TProfileAsyncAction;
  Err: String;
begin
  if not Assigned(FBackground) then Exit;
  if FBackground.State in [pasIdle, pasRunning] then Exit;

  Action := FBackground.Action;

  if FBackground.State = pasFailed then
  begin
    Err := FBackground.TakeError;
    FreeAndNil(FBackground);
    case Action of
      paaPatch, paaImportZones:
        begin
          SetHint(T('Saved locally. Sync failed: ') + Err, True);
          if Assigned(FButtonSave) then FButtonSave.Enabled := True;
          if Assigned(FButtonRiderSave) then FButtonRiderSave.Enabled := True;
          if Assigned(FButtonImportZones) then FButtonImportZones.Enabled := True;
        end;
      paaLogout:
        begin
          SetHint(T('Sign out failed: ') + Err, True);
          if Assigned(FButtonLogout) then FButtonLogout.Enabled := True;
        end;
      paaRefresh:
        SetHint(T('Failed to refresh profile: ') + Err, True);
    end;
    Exit;
  end;

  FreeAndNil(FBackground);

  case Action of
    paaPatch, paaImportZones:
      begin
        if(Action=paaPatch)and FProfileDirty then Exit;
        if Action=paaImportZones then AcceptServerRider(FProfileIndex);
        RefreshFromCache;
        if Action=paaImportZones then begin
          FEditNickname.Text := FImportNickname;
          FEditWeight.Text := FImportWeight;
        end;
        SetHint(T('Saved'), False);
      end;
    paaLogout:
      begin
        RefreshFromCache;
        SetHint(T('You have signed out.'), False);
      end;
    paaRefresh:
      begin
        { Do not discard a draft typed while the current profile was loading. }
        if FProfileDirty then Exit;
        if Assigned(FEditNickname) and
          ((FEditNickname.Text<>FInitialNickname) or (FEditWeight.Text<>FInitialWeight) or
           (FEditFtp.Text<>FInitialFtp)) then Exit;
        if Assigned(FZonesEditor) then
          try
            if FZonesEditor.ReadChanges<>'' then Exit;
          except Exit; end;
        RefreshFromCache;
      end;
  end;
end;

procedure TProfilePage.ProfileEdited(Sender:TObject);
begin
  FProfileDirty:=True;FAutoSaveDelay:=1.2;
  if Sender=FZonesEditor then Resize;
end;

procedure TProfilePage.Update(const SecondsPassed: Single;
  var HandleInput: Boolean);
begin
  inherited;
  HandleAsyncCompletion;
  if FProfileDirty then begin
    FAutoSaveDelay:=FAutoSaveDelay-SecondsPassed;
    if FAutoSaveDelay<=0 then begin FAutoSaveDelay:=2;ClickSave(nil);end;
  end;
end;

procedure TProfilePage.ClickGender(Sender: TObject);
begin
  if (Sender as TCastleButton).Tag = 1 then
    RiderSettings(FProfileIndex).SetGender('female')
  else
    RiderSettings(FProfileIndex).SetGender('male');
  SelectAvatarBodySex(Ord(RiderSettings(FProfileIndex).GetGender='female'),FProfileIndex);
  UpdateGenderButtons;
end;

procedure TProfilePage.UpdateGenderButtons;

  procedure StyleSelected(B: TCastleButton; Selected: Boolean);
  begin
    SelectMenuButton(B, Selected);
  end;

var
  Female: Boolean;
begin
  Female := SameText(RiderSettings(FProfileIndex).GetGender, 'female');
  StyleSelected(FBtnGenderMale, not Female);
  StyleSelected(FBtnGenderFemale, Female);
end;

end.

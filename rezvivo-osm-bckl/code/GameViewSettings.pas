{ Standalone preferences. Visiting the overview must not refresh an account,
  create a benchmark scene or scan the on-disk map cache. }
unit GameViewSettings;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,CastleUIControls,CastleControls,GameMenuTheme,GameMenuTile,
  GameMenuKit,GameAudioUI,GameInputUI,GameCacheUI,GameGraphicsUI;
type
  TSettingsSection=(ssOverview,ssGraphics,ssSound,ssControls,ssStorage);
  TSettingsEntry=(seLanguage,seGraphics,seSound,seControls,seSensors,seServices,
    seAssistant,seStorage,seAbout);
  TSettingsPage=class(TMenuEmbeddedPage)
  private
    FSection:TSettingsSection;
    FScroll:TMenuScrollView;
    FMain,FDetail:TCastleUserInterface;
    FHeading,FScaleTitle,FScaleHint:TMenuLabel;
    FGroup:array[0..3]of TMenuLabel;
    FScale:TMenuPanel;
    FSizes:array[0..2]of TMenuButton;
    FItems:array[TSettingsEntry]of TMenuAction;
    FBack:TMenuAction;
    FGraphics:TGraphicsPanel;
    FPreview:TGraphicsPreview;
    FAudio:TAudioPanel;
    FKeys:TInputPanel;
    FStorage:TDiskCachePanel;
    FDirect,FBusy,FExpanded:Boolean;
    FDelay,FSavedScroll:Single;
    FLanguage,FStatus:String;
    procedure ChooseSize(Sender:TObject);
    procedure ClickItem(Sender:TObject);
    procedure ClickBack(Sender:TObject);
    procedure ChooseLanguage;
    procedure ClickLanguage(Sender:TObject);
    procedure UpdateOverview;
    procedure LayoutOverview(const W:Single);
    procedure LayoutSection;
    procedure HideSection;
  public
    constructor Create(AOwner:TComponent);override;
    procedure PageShown;override;
    procedure PageHidden;override;
    function HandleBack:Boolean;override;
    procedure OpenSection(Section:TSettingsSection;Direct:Boolean=False);
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
  end;

implementation
uses Math,SysUtils,CastleVectors,GameLocalization,UiTranslations,GameMenuSheets,
  GameGraphicsOptions,AppSettings,GameUserData,GameBuildInfo,GameClientUpdate,
  GameRideCommands,GameViewMenu,GameRideMenuStatus;
const
  Names:array[TSettingsEntry]of String=('ChooseLanguage','SettingsGraphics',
    'SettingsSound','SettingsControls','SettingsDevices','SettingsServices',
    'SettingsAssistant','SettingsStorage','SettingsAbout');
  Symbols:array[TSettingsEntry]of TMenuGlyphKind=(mgWorld,mgScreen,mgSound,
    mgKeys,mgSignal,mgLink,mgAssistant,mgDownload,mgInfo);
  Titles:array[TSettingsEntry]of String=('Language','Graphics','Sound','Controls',
    'Trainer and sensors','Connections','Assistant','Maps and downloads','About REZVIVO');
  GroupTitles:array[0..3]of String=('Interface','During a ride','Equipment and services','On this device');

constructor TSettingsPage.Create(AOwner:TComponent);
var E:TSettingsEntry;I:Integer;
begin
  inherited;
  FullSize:=True;
  FHeading:=NewText(Self,'',30,True);FHeading.CustomFont:=MenuHeading;
  FBack:=NewAction(Self,'SettingsBack',mgBack,'',@ClickBack,mbWhite);
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;
  FScroll.ScrollArea.AutoSizeToChildren:=False;InsertFront(FScroll);
  FMain:=TCastleUserInterface.Create(Self);FScroll.ScrollArea.InsertFront(FMain);
  for I:=0 to High(FGroup)do FGroup[I]:=NewText(FMain,'',17,True);
  FScale:=NewPanel(FMain);
  FScaleTitle:=NewText(FScale,'',16,True);
  FScaleHint:=NewText(FScale,'',14);FScaleHint.Color:=MenuMuted;
  for I:=0 to High(FSizes)do begin
    FSizes[I]:=NewButton(FScale,'InterfaceScale'+IntToStr(100+I*25),
      IntToStr(100+I*25)+'%',@ChooseSize,mbWhite,100+I*25);
    FSizes[I].FontSize:=14;
  end;
  for E:=Low(E)to High(E)do begin
    FItems[E]:=NewAction(FMain,Names[E],Symbols[E],'',@ClickItem,mbWhite,Ord(E));
    FItems[E].Tint(MenuAccent,Vector4(0.89,0.958,0.95,1));
  end;
end;

function LanguageMenuName(const Index: Integer): String;
begin
  { The bundled UI font covers Latin and Cyrillic. Keep other choices
    readable instead of drawing a row of missing-glyph question marks. }
  case SupportedLanguages[Index].Code of
    'ja': Result := 'Japanese';
    'ko': Result := 'Korean';
    'zh-Hans': Result := 'Chinese (Simplified)';
    'zh-Hant': Result := 'Chinese (Traditional)';
    'ar': Result := 'Arabic';
  else
    Result := SupportedLanguages[Index].NativeName;
  end;
end;

function LocalLanguageName:String;
var I:Integer;Code:String;
begin
  Code:=Settings.GetLanguage;
  if Code=''then Code:=CurrentAppliedLanguage;
  Result:=Code;
  for I:=Low(SupportedLanguages)to High(SupportedLanguages)do
    if SupportedLanguages[I].Code=Code then begin Result:=LanguageMenuName(I);Break end;
  if Settings.GetLanguage=''then Result:=UiText('Auto')+UiSeparator+Result;
end;

procedure TSettingsPage.ChooseLanguage;
var D:TMenuSheet;I:Integer;B:TMenuButton;Code:String;
begin
  D:=TMenuSheet.Create(Self);
  D.AddText(UiText('Auto uses your profile language or English when signed out.'));
  Code:=Settings.GetLanguage;
  B:=D.AddAction('LanguageAuto',UiText('Auto'),@ClickLanguage,mbWhite,-1);
  if Code=''then B.Style:=mbPrimary;
  for I:=Low(SupportedLanguages)to High(SupportedLanguages)do begin
    B:=D.AddAction('Language'+IntToStr(I),LanguageMenuName(I),@ClickLanguage,mbWhite,I);
    if SupportedLanguages[I].Code=Code then B.Style:=mbPrimary;
  end;
  D.Open(Container,UiText('Choose language'));
end;

procedure TSettingsPage.ClickLanguage(Sender:TObject);
var I:Integer;
begin
  I:=TComponent(Sender).Tag;
  TMenuSheet(TComponent(Sender).Owner).Dismiss;
  if I<0 then SetUserLanguage('')else SetUserLanguage(SupportedLanguages[I].Code);
  Resize;
end;

procedure TSettingsPage.ChooseSize(Sender:TObject);
begin
  UserPreferences.Integers['interface_scale']:=TComponent(Sender).Tag;
  SaveUserPreferences;
  ApplyUserInterfaceScale(Container);
  Resize;
end;

procedure TSettingsPage.UpdateOverview;
var E:TSettingsEntry;I,Level:Integer;Hint,Caption:String;
begin
  FLanguage:=CurrentAppliedLanguage;
  FStatus:=DeviceCaption(RideMenuStatus);
  FScaleHint.Caption:=UiText('Power')+UiSeparator+'235 '+UiText('W');
  for I:=0 to High(FSizes)do
    SelectMenuButton(FSizes[I],FSizes[I].Tag=UserPreferences.Get('interface_scale',100));
  for E:=Low(E)to High(E)do begin
    Caption:=UiText(Titles[E]);
    case E of
      seLanguage:begin
        if(Caption<>'Language')and(FItems[E].Width>=215)then Caption:=Caption+' / Language';
        Hint:=LocalLanguageName;
      end;
      seGraphics:begin
        Level:=MatchingGraphicsPreset(Settings.GraphicsSnapshot);
        if Level<0 then Hint:=UiText('Custom settings')
        else Hint:=UiText(GraphicsPresetTitles[TGraphicsPreset(Level)]);
      end;
      seSound:Hint:=UiText('Master volume')+UiSeparator+IntToStr(Settings.AudioMaster)+'%';
      seControls:Hint:=UiText('Ride and workout shortcuts');
      seSensors:Hint:=FStatus;
      seServices:Hint:=UiText('Calendar and syncing');
      seAssistant:Hint:=UiText('Help with the game');
      seStorage:Hint:=UiText('Saved map tiles and elevation data');
      seAbout:Hint:=ClientVersion;
    end;
    if FItems[E].Width<288 then case E of
      seStorage:Hint:=UiText('Map cache');
      seControls:Hint:=UiText('Shortcuts');
      seServices:Hint:=UiText('Synchronization');
      seSound:Hint:=IntToStr(Settings.AudioMaster)+'%';
    end;
    FItems[E].Define(Symbols[E],Caption,alRow,True,Hint,True);
  end;
end;

procedure TSettingsPage.LayoutOverview(const W:Single);
var Narrow,Stack:Boolean;X,Y,Gap,CW,BW,Pad,Limit,RH:Single;E:TSettingsEntry;I:Integer;
  procedure GroupTitle(Index:Integer);
  begin
    FGroup[Index].FontSize:=IfThen(W<420,15,17);
    FitText(FGroup[Index],UiText(GroupTitles[Index]),CW-2);
    AtTop(FGroup[Index],X+1,Y);Y:=Y+31;
  end;
  procedure AddItem(Item:TSettingsEntry);
  begin
    Place(FItems[Item],X,Y,CW,RH);
    Y:=Y+RH+10;
  end;
begin
  Narrow:=W<900;Stack:=W<442;
  Gap:=EnsureRange(W*0.04,18.0,56.0);
  CW:=IfThen(Narrow,W,(W-Gap)*0.5);
  RH:=IfThen(EffectiveHeight<500,58,70);
  for E:=Low(E)to High(E)do FItems[E].FontSize:=IfThen(CW<242,13,IfThen(CW<350,14,15.5));
  X:=0;Y:=4;GroupTitle(0);
  Pad:=IfThen(W<360,10,16);
  Place(FScale,X,Y,CW,IfThen(Stack,92,RH+6));
  BW:=Min(70,(CW-2*Pad-12)/3);
  Limit:=CW-2*Pad;
  if Stack then begin
    FScaleTitle.FontSize:=15;AtTop(FScaleTitle,Pad,10);
    FScaleHint.Exists:=False;
  end else begin
    FScaleTitle.FontSize:=16;AtMiddle(FScaleTitle,Pad,12);
    FScaleHint.Exists:=True;AtMiddle(FScaleHint,Pad,-13);
    Limit:=Limit-3*BW-21;
  end;
  FitText(FScaleTitle,UiText('Interface size'),Limit);
  if Stack and (FScaleTitle.Caption<>UiText('Interface size'))then
    FitText(FScaleTitle,UiText('Size'),Limit);
  for I:=0 to High(FSizes)do
    Place(FSizes[I],IfThen(Stack,Pad,CW-Pad-3*BW-12)+I*(BW+6),
      IfThen(Stack,37,(FScale.Height-44)*0.5),BW,44);
  Y:=Y+FScale.Height+10;
  AddItem(seLanguage);Y:=Y+10;
  GroupTitle(1);AddItem(seGraphics);AddItem(seSound);AddItem(seControls);
  if Narrow then Y:=Y+10 else begin X:=CW+Gap;Y:=4 end;
  GroupTitle(2);AddItem(seSensors);AddItem(seServices);AddItem(seAssistant);
  Y:=Y+10;GroupTitle(3);AddItem(seStorage);AddItem(seAbout);
  Place(FMain,0,0,W,Y+16);
  FScroll.ScrollArea.Height:=Y+16;
  UpdateOverview;
end;

procedure TSettingsPage.LayoutSection;
var W,H,L,BW:Single;
begin
  W:=EffectiveWidth;H:=EffectiveHeight;
  L:=IfThen(H<520,56,IfThen(W<680,68,88));
  FHeading.FontSize:=IfThen(W<390,21,IfThen(W<680,24,32));
  if W<263 then begin BW:=44;FHeading.FontSize:=18 end
  else BW:=Min(130,Max(86,W*0.25));
  Place(FBack,W-BW,(L-44)*0.5,BW,44);
  if W<263 then FBack.Define(mgBack,UiText('Back'),alIcon)
  else FBack.Define(mgBack,UiText('Back'));
  FitText(FHeading,UiText('Settings'),W-BW-10);
  AtTop(FHeading,0,(L-FHeading.EffectiveHeight)*0.5);
  FScroll.Border.Top:=L;FScroll.Border.Right:=0;
  FExpanded:=(FSection=ssGraphics)and(FPreview<>nil)and FPreview.Expanded;
  if FSection=ssGraphics then begin
    if not FExpanded then begin
      if W>570 then Place(FPreview,W-BW-238,(L-44)*0.5,220,46)
      else begin
        Place(FPreview,0,L,W,46);FScroll.Border.Top:=L+54;
      end;
    end else if(W>=950)and(RenderRect.Width>=900)then begin
      BW:=Min(720,W*0.44);
      Place(FPreview,W-BW,L,BW,H-L-12);
      FScroll.Border.Right:=BW+18;
    end else begin
      BW:=Min(300,Max(150,(H-L)*0.40));
      Place(FPreview,0,L,W,BW);FScroll.Border.Top:=L+BW+12;
    end;
  end;
  W:=Max(1,W-FScroll.Border.Right-9);FScroll.ScrollArea.Width:=W;
  if FSection=ssOverview then LayoutOverview(W)
  else if FDetail<>nil then begin
    FDetail.Width:=W;AtTop(FDetail,0,4);
    FScroll.ScrollArea.Height:=FDetail.EffectiveHeight+22;
  end;
end;

procedure TSettingsPage.Resize;
begin
  inherited;
  if FBusy or(FMain=nil)or(FItems[seAbout]=nil)or
    (EffectiveWidth<=0)or(EffectiveHeight<=0)then Exit;
  FBusy:=True;
  try LayoutSection finally FBusy:=False end;
end;

procedure TSettingsPage.HideSection;
begin
  if FSection=ssOverview then FSavedScroll:=FScroll.Scroll;
  if FKeys<>nil then FKeys.CancelBinding(nil);
  if FStorage<>nil then FStorage.SetActive(False);
  if FPreview<>nil then begin FPreview.Exists:=False;FPreview.Collapse end;
  if FDetail<>nil then FDetail.Exists:=False;
  FDetail:=nil;
end;

procedure TSettingsPage.OpenSection(Section:TSettingsSection;Direct:Boolean);
begin
  HideSection;
  FSection:=Section;FDirect:=Direct;
  FMain.Exists:=Section=ssOverview;
  case Section of
    ssGraphics:begin
      if FGraphics=nil then begin
        FPreview:=TGraphicsPreview.Create(Self);
        InsertFront(FPreview);
        FGraphics:=TGraphicsPanel.Create(Self);
        FGraphics.Preview:=FPreview;
        FScroll.ScrollArea.InsertFront(FGraphics);
      end;
      FPreview.Exists:=True;FGraphics.Refresh;
      FDetail:=FGraphics;
    end;
    ssSound:begin
      if FAudio=nil then begin
        FAudio:=TAudioPanel.Create(Self);FScroll.ScrollArea.InsertFront(FAudio);
      end;
      FDetail:=FAudio;
    end;
    ssControls:begin
      if FKeys=nil then begin
        FKeys:=TInputPanel.Create(Self);FScroll.ScrollArea.InsertFront(FKeys);
      end;
      FDetail:=FKeys;
    end;
    ssStorage:begin
      if FStorage=nil then begin
        FStorage:=TDiskCachePanel.Create(Self);FScroll.ScrollArea.InsertFront(FStorage);
      end;
      FStorage.SetActive(True);FDetail:=FStorage;
    end;
    ssOverview:;
  end;
  if FDetail<>nil then FDetail.Exists:=True;
  Resize;
  if FSection=ssOverview then FScroll.Scroll:=FSavedScroll
  else FScroll.Scroll:=0;
end;

procedure TSettingsPage.ClickItem(Sender:TObject);
begin
  case TSettingsEntry(TComponent(Sender).Tag)of
    seLanguage:ChooseLanguage;
    seGraphics:OpenSection(ssGraphics);
    seSound:OpenSection(ssSound);
    seControls:OpenSection(ssControls);
    seStorage:OpenSection(ssStorage);
    seSensors:ViewMenu.FromSettings('devices');
    seServices:ViewMenu.FromSettings('connectors');
    seAssistant:ViewMenu.OpenTab('assistant');
    seAbout:ShowClientUpdates(Sender);
  end;
end;

procedure TSettingsPage.ClickBack(Sender:TObject);
begin ViewMenu.MenuBack end;

function TSettingsPage.HandleBack:Boolean;
begin
  if (FSection=ssGraphics)and FPreview.Expanded then begin
    FPreview.Collapse;Resize;Exit(True);
  end;
  Result:=(FSection<>ssOverview)and not FDirect;
  if Result then OpenSection(ssOverview);
end;

procedure TSettingsPage.PageShown;
begin
  OpenSection(ssOverview);
end;

procedure TSettingsPage.PageHidden;
begin HideSection end;

procedure TSettingsPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var Status:String;
begin
  inherited;
  if FSection=ssOverview then begin
    if FLanguage<>CurrentAppliedLanguage then Resize;
    FDelay:=FDelay-SecondsPassed;
    if FDelay>0 then Exit;
    FDelay:=0.5;
    Status:=DeviceCaption(RideMenuStatus);
    if FStatus<>Status then UpdateOverview;
  end else if FDetail<>nil then begin
    if(FSection=ssGraphics)and(FExpanded<>FPreview.Expanded)then Resize;
    FScroll.ScrollArea.Height:=FDetail.EffectiveHeight+22;
  end;
end;

end.

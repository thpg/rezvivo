unit GameViewTraining;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTheme,GameMenuTile,
  WorkoutFile,WorkoutLibrary,GameWorkoutPreview,GameWorkoutSuggest;
type
  TTrainingPage=class(TMenuEmbeddedPage)
  private
    FSearch,FBasePower:TCastleEdit;
    FToolbar,FPowerBar,FHeaderActions:TMenuFlow;
    FPageTitle:TCastleLabel;
    FOwnerKey:String;
    FReferenceFtp:Integer;
    FTop:Single;
    FScroll:TCastleScrollView;
    FContent:TCastleUserInterface;
    FContentOwner:TComponent;
    FItems:TList;
    FLocal:TWorkoutFileList;
    FSelected:TWorkoutFile;
    FDetails:TCastleRectangleControl;
    FDetailsContent:TCastleUserInterface;
    FDetailsScroll:TCastleScrollView;
    FDetailsTitle:TCastleLabel;
    FDetailsPreview:TWorkoutPreview;
    FDetailsDescription:TCastleLabel;
    FDetailsActions:TMenuFlow;
    procedure LayoutDetails;
  private
    FQuickFields:array[0..4]of TCastleEdit;
    FQuickLabels:array[0..4]of TCastleLabel;
    FQuickCard,FQuickViz:TMenuPanel;
    FQuickDuration,FQuickNote:TCastleLabel;
    FQuickPreview:TWorkoutPreview;
    FTarget:TMenuButton;
    FTimed:TCastleCheckbox;
    FStatus:TCastleLabel;
    FFilter,FLimit,FDuration:Integer;
    FDurationButton:TMenuButton;
    procedure ClickDuration(Sender:TObject);
  private
    FPickerBar:TMenuFlow;
    FPickerButton:TMenuButton;
    FPickerMinutes:Integer;
    FPickerGoal:TWorkoutGoal;
    procedure ClickPicker(Sender:TObject);
    procedure ClickSchedule(Sender:TObject);
    procedure ClickNew(Sender:TObject);
    procedure ClickNewChoice(Sender:TObject);
    procedure ClickPlan(Sender:TObject);
    function ValidPower:Boolean;
    procedure ClickPickerChoice(Sender:TObject);
    procedure ClickRepeat(Sender:TObject);
  private
    FWidth,FScale,FSearchDelay,FBarHeight:Single;
    FRebuild:Boolean;
    procedure LoadItems;
    procedure BuildList;
    procedure Layout;
    procedure SearchChanged(Sender:TObject);
    procedure ClickFilter(Sender:TObject);
    procedure ClickStart(Sender:TObject);
    procedure ClickDetails(Sender:TObject);
    procedure ClickFavorite(Sender:TObject);
    procedure ClickMore(Sender:TObject);
    procedure ClickImport(Sender:TObject);
    procedure ClickQuick(Sender:TObject);
    procedure ClickQuickStart(Sender:TObject);
    procedure ClickQuickSave(Sender:TObject);
    procedure ClickEdit(Sender:TObject);
    procedure ClickClose(Sender:TObject);
    procedure ClickPower(Sender:TObject);
    procedure ClickRider(Sender:TObject);
    function ReferencePower:Double;
    function MakeQuick(Save:Boolean=True):TWorkoutFile;
    procedure QuickChanged(Sender:TObject);
    procedure ShowTarget(Sender:TObject);
    procedure ApplyTarget(Sender:TObject);
    function NewDetails(const Title:String):TCastleUserInterface;
    procedure AddCard(Plan:TWorkoutFile;Index,Column,Row:Integer;CardW,S:Single;const Reason:String='');
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    function HandleBack:Boolean;override;
    procedure ShowIntervals;
    procedure ImportFile(const FileName:String);
    procedure RefreshLibrary;
    function KeyboardRoot:TCastleUserInterface;
  end;
var ViewTraining:TTrainingPage;
implementation
uses GameMenuKit,GameMenuSheets,CastleMessages,Math,fpjson,CastleColors,CastleVectors,CastleWindow,CastleURIUtils,CastleApplicationProperties,
  UiTranslations,GameUserData,GameViewMenu,GameViewWorkoutEditor,VeloSiteAPI,GameFilePicker;

function LowerUtf(const S:String):String;
begin Result:=UTF8Encode(UnicodeLowerCase(UTF8Decode(S)));end;
function Btn(O:TComponent;P:TCastleUserInterface;const N,T:String;Click:TNotifyEvent):TMenuButton;
begin Result:=TMenuButton.Create(O);Result.Name:=N;Result.AutoIcon:=False;BindUiText(Result,T);
  Result.FontSize:=16;Result.OnClick:=Click;P.InsertFront(Result);end;
function Lbl(O:TComponent;P:TCastleUserInterface;const T:String;X,Y,Z:Single):TCastleLabel;
begin Result:=TMenuLabel.Create(O);BindUiText(Result,T);Result.Color:=MenuText;
  Result.FontSize:=Z;Result.Anchor(hpLeft,X);Result.Anchor(vpTop,-Y);P.InsertFront(Result);end;

constructor TTrainingPage.Create(AOwner:TComponent);
var B:TMenuButton;I:Integer;P:TCastleUserInterface;
const Filters:array[0..3]of String=('All','Intervals','Favorites','Mine');
  Minutes:array[0..3]of Integer=(20,30,45,60);
  Goals:array[TWorkoutGoal]of String=('Easy','Steady','Intervals');
begin
  inherited;FullSize:=True;FLimit:=40;FFilter:=0;FItems:=TList.Create;FLocal:=TWorkoutFileList.Create(True);
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;InsertFront(FScroll);
  FScroll.ScrollArea.AutoSizeToChildren:=False;P:=FScroll.ScrollArea;
  FPageTitle:=Lbl(Self,P,'Workouts',0,16,30);FPageTitle.CustomFont:=MenuHeading;
  FHeaderActions:=TMenuFlow.Create(Self);P.InsertFront(FHeaderActions);
  FSearch:=TMenuEdit.Create(Self);FSearch.Name:='WorkoutSearch';FSearch.Text:='';BindUiText(FSearch,'Search workouts','Placeholder');
  FSearch.OnChange:=@SearchChanged;P.InsertFront(FSearch);
  FToolbar:=TMenuFlow.Create(Self);FToolbar.Spacing:=8;P.InsertFront(FToolbar);
  for I:=0 to 3 do begin B:=Btn(FToolbar,FToolbar,'WorkoutFilter'+IntToStr(I),Filters[I],@ClickFilter);B.Tag:=I end;
  Btn(FHeaderActions,FHeaderActions,'WorkoutSchedule','Schedule',@ClickSchedule);
  Btn(FHeaderActions,FHeaderActions,'WorkoutPowerOptions','Load settings',@ClickPower);
  Btn(FHeaderActions,FHeaderActions,'NewWorkoutMenu','Create',@ClickNew);
  FDurationButton:=Btn(FToolbar,FToolbar,'WorkoutDuration','Any duration',@ClickDuration);
  FPickerButton:=Btn(FToolbar,FToolbar,'SuggestWorkout','Help me choose',@ClickPicker);
  FPickerMinutes:=30;FPickerGoal:=wgIntervals;
  FPickerBar:=TMenuFlow.Create(Self);FPickerBar.Exists:=False;P.InsertFront(FPickerBar);
  for I:=0 to 3 do begin
    B:=Btn(FPickerBar,FPickerBar,'SuggestMinutes'+IntToStr(Minutes[I]),IntToStr(Minutes[I])+' min',@ClickPickerChoice);
    B.Tag:=Minutes[I];
  end;
  for I:=Ord(Low(TWorkoutGoal))to Ord(High(TWorkoutGoal))do begin
    B:=Btn(FPickerBar,FPickerBar,'SuggestGoal'+IntToStr(I),Goals[TWorkoutGoal(I)],@ClickPickerChoice);B.Tag:=-I-1;
  end;
  FPowerBar:=TMenuFlow.Create(Self);FPowerBar.Spacing:=10;FPowerBar.Exists:=False;P.InsertFront(FPowerBar);
  FTimed:=TCastleCheckbox.Create(FPowerBar);FTimed.Name:='WorkoutTimedOnly';BindUiText(FTimed,'Time only · no power targets');FTimed.FontSize:=15;
  FTimed.OnChange:=@SearchChanged;FPowerBar.InsertFront(FTimed);
  Lbl(FPowerBar,FPowerBar,'Power at 100%, W',0,0,15);
  FBasePower:=TMenuEdit.Create(FPowerBar);FBasePower.Name:='WorkoutBasePower';FBasePower.Width:=88;
  FBasePower.MaxLength:=4;FBasePower.AllowedChars:=['0'..'9'];FBasePower.Height:=44;FBasePower.FontSize:=15;FBasePower.OnChange:=@SearchChanged;FPowerBar.InsertFront(FBasePower);
  Btn(FPowerBar,FPowerBar,'WorkoutRiderSettings','Rider settings',@ClickRider);
  FStatus:=Lbl(Self,P,'',0,0,14);FStatus.Color:=MenuMuted;
  FContent:=TCastleUserInterface.Create(Self);P.InsertFront(FContent);
end;

procedure TTrainingPage.ClickSchedule(Sender:TObject);
begin ViewMenu.OpenRelated('schedule') end;

procedure TTrainingPage.ClickNew(Sender:TObject);
var D:TMenuSheet;
begin
  D:=TMenuSheet.Create(Self);
  D.AddAction('CreateIntervals',UiText('Create intervals'),@ClickNewChoice,mbPrimary,1);
  D.AddAction('ImportWorkout',UiText('Import ZWO'),@ClickNewChoice,mbWhite,2);
  if UserPreference('last_workout')<>''then
    D.AddAction('RepeatLastWorkout',UiText('Repeat last workout'),@ClickNewChoice,mbWhite,3);
  D.AddAction('TrainingEvents',UiText('Events'),@ClickNewChoice,mbWhite,4);
  D.Open(Container,UiText('Workouts'));
end;

procedure TTrainingPage.ClickNewChoice(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  case K of
    1:ClickQuick(nil);
    2:ClickImport(nil);
    3:ClickRepeat(nil);
    4:ViewMenu.OpenTab('events');
  end;
end;
destructor TTrainingPage.Destroy;
begin FSelected.Free;FItems.Free;FLocal.Free;inherited;end;
procedure TTrainingPage.LoadItems;
var I,J:Integer;W:TWorkoutFile;Recent:TJSONArray;K:Integer;
begin
  FContent.ClearControls;FreeAndNil(FContentOwner);FItems.Clear;FLocal.Clear;
  LoadLocalWorkoutFiles(UserDataDir+'workouts',FLocal);
  for I:=0 to FLocal.Count-1 do FItems.Add(FLocal[I]);
  if WorkoutLib<>nil then for I:=0 to WorkoutLib.Categories.Count-1 do
    for J:=0 to WorkoutLib.Categories[I].Workouts.Count-1 do FItems.Add(WorkoutLib.Categories[I].Workouts[J]);
  K:=0;for I:=0 to FItems.Count-1 do if Pos('/00-quick-start/',TWorkoutFile(FItems[I]).Url)>0 then begin
    W:=TWorkoutFile(FItems[I]);FItems.Delete(I);FItems.Insert(K,W);Inc(K);
  end;
  if UserPreferences.Find('recent_workouts')is TJSONArray then begin
    Recent:=UserPreferences.Arrays['recent_workouts'];
    for K:=Recent.Count-1 downto 0 do for I:=0 to FItems.Count-1 do
      if TWorkoutFile(FItems[I]).Url=Recent.Strings[K]then begin
        W:=TWorkoutFile(FItems[I]);FItems.Delete(I);FItems.Insert(0,W);Break;
      end;
  end;
end;
procedure TTrainingPage.PageShown;
var P:TVeloSiteProfile;
begin
  inherited;
  if (FOwnerKey<>'')and(FOwnerKey<>RiderDataDir(0))then begin
    FOwnerKey:='';ClickClose(nil);
    FSearch.Text:='';FFilter:=0;FDuration:=0;FPickerBar.Exists:=False;
  end;
  LoadItems;P:=EffectiveRiderProfile;
  if (FOwnerKey='')or(FReferenceFtp<>P.FtpW)then begin
    FReferenceFtp:=P.FtpW;
    if P.FtpW>0 then FBasePower.Text:=IntToStr(P.FtpW)else FBasePower.Text:='';
    FTimed.Checked:=P.FtpW<=0;
  end;
  FOwnerKey:=RiderDataDir(0);
  FRebuild:=True;FSearchDelay:=0;Layout;
end;

procedure TTrainingPage.PageHidden;
const Keys:array[0..4]of String=('interval_repeats','interval_work','interval_rest','interval_on','interval_off');
var I:Integer;
begin
  inherited;
  if (FQuickFields[0]<>nil)and(FOwnerKey=RiderDataDir(0))then begin
    for I:=0 to 4 do UserPreferences.Strings[Keys[I]]:=FQuickFields[I].Text;
    SaveUserPreferences;
  end;
end;

procedure TTrainingPage.Resize;
begin inherited;Layout;FRebuild:=True end;

procedure TTrainingPage.Layout;
var S,Top,X,RowW,FontPt,Gap:Single;I:Integer;B:TMenuButton;Small,Inline,Wide:Boolean;
  procedure SizeFlow(Flow:TMenuFlow;TextSize:Single);
  var J:Integer;Button:TCastleButton;
  begin
    Flow.Spacing:=Gap;
    for J:=0 to Flow.ControlsCount-1 do if Flow.Controls[J]is TCastleButton then begin
      Button:=TCastleButton(Flow.Controls[J]);
      Button.AutoSize:=False;Button.FontSize:=TextSize;
      Button.Height:=44;
      Button.Width:=Min(Flow.Width,Button.Font.TextWidth(Button.Caption)/UIScale+IfThen(Small,18,26));
    end;
    Flow.Arrange;
  end;
begin
  if(FContent=nil)or(EffectiveWidth<85)or(FDetails<>nil)then begin LayoutDetails;Exit end;
  S:=Max(0.65,Min(1,UIScale));
  RowW:=Max(1,EffectiveWidth-10);Inline:=RowW>=772;Wide:=RowW>=1050;Small:=RowW<575;
  FScroll.ScrollArea.Width:=RowW;
  FSearch.Enabled:=not FPickerBar.Exists;FDurationButton.Enabled:=not FPickerBar.Exists;
  FPageTitle.FontSize:=IfThen(Small,24,32);
  Top:=IfThen(Small,13,22);
  AtTop(FPageTitle,0,Top+IfThen(Inline,4,0));
  Gap:=IfThen(Small,5,8);FontPt:=IfThen(Small,12,14);
  if Inline then X:=Max(300,RowW-471)else begin X:=0;Top:=Top+IfThen(Small,38,48)end;
  FHeaderActions.Width:=RowW-X;AtTop(FHeaderActions,X,Top);
  SizeFlow(FHeaderActions,FontPt);
  Top:=Top+FHeaderActions.Height+IfThen(Small,8,16);
  FToolbar.Width:=RowW-IfThen(Wide,261,0);AtTop(FToolbar,0,Top);
  SizeFlow(FToolbar,FontPt);
  if Wide then Place(FSearch,RowW-250,Top,250,44);
  Top:=Top+FToolbar.Height+Gap;
  if not Wide then begin Place(FSearch,0,Top,RowW,44);Top:=Top+44+Gap end;
  FSearch.FontSize:=15;
  if FPickerBar.Exists then begin
    for I:=0 to 3 do begin
      B:=FToolbar.FindComponent('WorkoutFilter'+IntToStr(I))as TMenuButton;
      B.Style:=mbWhite;
    end;
    FPickerBar.Width:=RowW;AtTop(FPickerBar,0,Top);
    SizeFlow(FPickerBar,FontPt);Top:=Top+FPickerBar.Height+10;
  end;
  if FPowerBar.Exists then begin
    FPowerBar.Width:=RowW;AtTop(FPowerBar,0,Top);
    FBasePower.Enabled:=not FTimed.Checked;
    SizeFlow(FPowerBar,FontPt);Top:=Top+FPowerBar.Height+10;
  end;
  FStatus.FontSize:=IfThen(Small,12,14);FStatus.MaxWidth:=RowW;
  AtTop(FStatus,0,Top+4);
  Top:=Top+Max(33,FStatus.EffectiveHeight+16);
  FTop:=Top;AtTop(FContent,0,Top);
  FScroll.ScrollArea.Height:=Max(EffectiveHeight,FContent.Height+FTop+10);
  FWidth:=EffectiveWidth;FScale:=S;FBarHeight:=FToolbar.Height+FPowerBar.Height+FHeaderActions.Height;
end;

procedure TTrainingPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if FOwnerKey<>RiderDataDir(0)then PageShown;
  if FDetails<>nil then Exit;
  if(Abs(FBarHeight-FToolbar.Height-FPowerBar.Height-FHeaderActions.Height)>0.1)or
    (Abs(FWidth-EffectiveWidth)>1)or(Abs(FScale-Max(0.65,Min(1,UIScale)))>0.001)then begin Layout;FRebuild:=True end;
  FSearchDelay:=Max(0,FSearchDelay-SecondsPassed);
  if FRebuild and(FSearchDelay<=0)then begin FRebuild:=False;BuildList;Layout end;
end;

procedure TTrainingPage.SearchChanged(Sender:TObject);
begin
  if Sender=FSearch then begin FPickerBar.Exists:=False;FScroll.Scroll:=0 end;
  if Sender=FTimed then begin
    FBasePower.Enabled:=not FTimed.Checked;
    if FTimed.Checked or(ReferencePower>0)then FStatus.Color:=MenuMuted;
  end;
  Layout;FLimit:=40;FSearchDelay:=0.18;FRebuild:=True;
end;
procedure TTrainingPage.ClickFilter(Sender:TObject);
begin FScroll.Scroll:=0;FPickerBar.Exists:=False;FFilter:=TComponent(Sender).Tag;FLimit:=40;Layout;FRebuild:=True;end;
procedure TTrainingPage.ClickPicker(Sender:TObject);
begin FPickerBar.Exists:=not FPickerBar.Exists;Layout;FRebuild:=True;end;
procedure TTrainingPage.ClickPickerChoice(Sender:TObject);
var N:Integer;
begin
  N:=TComponent(Sender).Tag;
  if N>0 then FPickerMinutes:=N else FPickerGoal:=TWorkoutGoal(-N-1);
  FRebuild:=True;
end;
procedure TTrainingPage.ClickRepeat(Sender:TObject);
var I:Integer;
begin
  for I:=0 to FItems.Count-1 do
    if TWorkoutFile(FItems[I]).Url=UserPreferences.Get('last_workout','')then begin
      ViewMenu.StartWorkout(TWorkoutFile(FItems[I]),ReferencePower);Exit;
    end;
end;
procedure TTrainingPage.ShowIntervals;
begin FPickerBar.Exists:=False;FFilter:=1;Layout;FRebuild:=True;end;
function TTrainingPage.KeyboardRoot:TCastleUserInterface;
begin Result:=FDetails;end;
procedure TTrainingPage.ClickMore(Sender:TObject);
begin Inc(FLimit,40);FRebuild:=True;end;
procedure TTrainingPage.AddCard(Plan:TWorkoutFile;Index,Column,Row:Integer;CardW,S:Single;const Reason:String);
var Card:TMenuPanel;B:TMenuButton;Preview:TWorkoutPreview;L:TCastleLabel;
    Badge:TMenuPanel;Category,Description,Title,Suffix:String;Sep:Integer;Margin,W,BW:Single;Fav:TMenuAction;
begin
  Card:=TMenuPanel.Create(FContentOwner);Card.Radius:=17;
  Place(Card,Column*(CardW+16/S),Row*320/S,CardW,304/S);FContent.InsertFront(Card);
  Margin:=Min(18,CardW*0.055)/S;W:=CardW-2*Margin;
  Badge:=NewPanel(Card,8);Badge.Color:=MenuSelected;Badge.Stroke.W:=0;
  Category:=UiText(StringReplace(Plan.Category,'00-quick-start','Quick start',[]));
  if Reason<>''then Category:=Reason;
  L:=NewText(Badge,'',12/S);L.Color:=MenuAccent;
  FitText(L,FormatWorkoutDuration(Plan.TotalDuration)+UiSectionSeparator+Category,W-60/S);
  Place(Badge,Margin,16/S,Min(W-44/S,L.Font.TextWidth(L.Caption)/UIScale+18/S),28/S);
  AtMiddle(L,9/S);
  Fav:=NewAction(Card,'FavoriteWorkout'+IntToStr(Index),mgFavorite,'',@ClickFavorite,mbGhost,Index);
  Place(Fav,CardW-54/S,8/S,44/S,44/S);
  if WorkoutFavorite(Plan.Url)then begin
    Fav.CustomColorNormal:=MenuSelected;Fav.CustomTextColor:=MenuAccent;
    Fav.Define(mgFavorite,UiText('Remove from favorites'),alIcon);
  end else Fav.Define(mgFavorite,UiText('Add to favorites'),alIcon);
  B:=NewButton(Card,'WorkoutDetails'+IntToStr(Index),'',@ClickDetails,mbGhost,Index);
  B.CustomTextColor:=MenuText;B.CustomFont:=MenuHeading;
  B.FontSize:=IfThen(W<260,16,18)/S;B.PaddingHorizontal:=0;B.Alignment:=hpLeft;
  Place(B,Margin,47/S,W,42/S);
  Title:=UiText(Plan.Name);
  if FLocal.IndexOf(Plan)<0 then begin
    Sep:=Pos(UiSeparator,Title);
    if Sep>0 then begin
      Suffix:=Trim(Copy(Title,Sep+Length(UiSeparator),MaxInt));
      if (Suffix<>'')and(Suffix[1]in['0'..'9'])and(Length(Suffix)<13)then Title:=Copy(Title,1,Sep-1);
    end;
  end;
  B.Caption:=MenuEllipsis(Title,B.Font,(W-2)*UIScale);
  if B.Caption<>Title then B.Tooltip:=UiText(Plan.Name);
  L:=NewText(Card,'',13/S);L.Color:=MenuMuted;AtTop(L,Margin,91/S);
  Description:=StringReplace(UiText(Plan.Description),#10,' ',[rfReplaceAll]);
  Description:=StringReplace(Description,#13,' ',[rfReplaceAll]);
  if Description=''then Description:=UiText('Workout details');
  L.Caption:=MenuSummary(Description,L.Font,W*UIScale,2);
  Preview:=TWorkoutPreview.Create(Card);Preview.LoadWorkout(Plan);
  Preview.FtpWatts:=Round(ReferencePower);
  Place(Preview,Margin,126/S,W,54/S);Card.InsertFront(Preview);
  BW:=(W-8/S)*0.5;
  B:=NewButton(Card,'PlanWorkout'+IntToStr(Index),UiText('Select for start'),@ClickPlan,mbWhite,Index);
  B.FontSize:=13/S;Place(B,Margin,190/S,W,44/S);B.Exists:=not ViewMenu.SessionUnderneath;
  B:=NewButton(Card,'TrainingOnlyWorkout'+IntToStr(Index),UiText('Timer'),@ClickStart,mbWhite,Index);
  B.Tooltip:=UiText('Start timer without 3D');B.FontSize:=14/S;B.Exists:=not ViewMenu.SessionUnderneath;
  Place(B,Margin,244/S,BW,45/S);
  B:=NewButton(Card,'StartWorkout'+IntToStr(Index),UiText('Start in 3D'),@ClickStart,mbPrimary,Index);
  B.FontSize:=14/S;B.CustomFont:=MenuFont(True);
  if ViewMenu.SessionUnderneath then begin
    Place(B,Margin,217/S,W,46/S);FitButton(B,UiText('Start intervals'));
  end else begin
    Place(B,Margin+BW+8/S,244/S,BW,45/S);FitButton(B,UiText('Start in 3D'));
  end;
end;

procedure TTrainingPage.ClickPlan(Sender:TObject);
var I:Integer;W:TWorkoutFile;
begin
  if not ValidPower then Exit;
  I:=TComponent(Sender).Tag;
  if I<0 then W:=FSelected else if I<FItems.Count then W:=TWorkoutFile(FItems[I])else Exit;
  if W<>nil then begin
    ViewMenu.QueueWorkout(W,ReferencePower);
    if FDetails<>nil then ClickClose(nil);
  end;
end;

function TTrainingPage.ValidPower:Boolean;
begin
  Result:=FTimed.Checked or(ReferencePower>0);
  if not Result then ShowTarget(nil);
end;

procedure TTrainingPage.ShowTarget(Sender:TObject);
var D:TMenuSheet;Edit:TMenuEdit;L:TMenuLabel;
begin
  D:=TMenuSheet.Create(Self);
  D.AddText(UiText('Power at 100%, W'),True);
  Edit:=TMenuEdit.Create(D);
  Edit.Name:='WorkoutTargetInput';Edit.Text:=FBasePower.Text;
  Edit.FontSize:=18;Edit.Height:=46;Edit.MaxLength:=4;Edit.AllowedChars:=['0'..'9'];
  D.Content.InsertFront(Edit);
  L:=D.AddText(UiText('Enter a power between 30 and 1000 W or choose time only.'));
  L.Name:='TargetHint';
  D.AddAction('UseTarget',UiText('Use power targets'),@ApplyTarget,mbPrimary,1);
  D.AddAction('UseTimer',UiText('Time only · no power targets'),@ApplyTarget,mbWhite);
  D.Open(Container,UiText('Load settings'));
end;

procedure TTrainingPage.ApplyTarget(Sender:TObject);
var D:TMenuSheet;N:Integer;Base:String;
begin
  D:=TMenuSheet(TComponent(Sender).Owner);
  if FOwnerKey<>RiderDataDir(0)then begin D.Dismiss;Exit end;
  if TComponent(Sender).Tag=1 then begin
    Base:=Trim((D.FindComponent('WorkoutTargetInput')as TMenuEdit).Text);
    if not TryStrToInt(Base,N)or(N<30)or(N>1000)then begin
      (D.FindComponent('TargetHint')as TMenuLabel).Color:=MenuError;
      Exit;
    end;
    FBasePower.Text:=IntToStr(N);
  end;
  FTimed.Checked:=TComponent(Sender).Tag=0;
  FBasePower.Enabled:=not FTimed.Checked;
  D.Dismiss;
  FRebuild:=True;
  if FDetailsPreview<>nil then FDetailsPreview.FtpWatts:=Round(ReferencePower);
  if FQuickFields[0]<>nil then QuickChanged(nil);
  Layout;
end;

procedure TTrainingPage.BuildList;
var I,J,N,Total,Columns:Integer;W:TWorkoutFile;S,CardW,H,AvailableW:Single;Match,Intervals:Boolean;Query:String;B:TMenuButton;
  Suggestions:TWorkoutSuggestions;
const Reasons:array[TWorkoutGoal]of String=('Easy effort','Steady effort','Work and recovery');
begin
  if FScroll.EffectiveWidth<100 then Exit;FContent.ClearControls;FreeAndNil(FContentOwner);FContentOwner:=TComponent.Create(Self);
  S:=Max(0.65,Min(1,UIScale));
  AvailableW:=FScroll.ScrollArea.Width;
  Columns:=EnsureRange(Floor((AvailableW*S+16)/286),1,4);
  CardW:=(AvailableW-(Columns-1)*16/S)/Columns;N:=0;Total:=0;Query:=LowerUtf(Trim(FSearch.Text));
  FPickerButton.Style:=mbWhite;
  if FPickerBar.Exists then FPickerButton.CustomColorNormal:=MenuSelected;
  if FPickerBar.Exists then begin
    Suggestions:=SuggestWorkouts(FItems,FPickerMinutes,FPickerGoal);
    for I:=0 to High(Suggestions)do begin
      J:=Suggestions[I].Index;
      AddCard(TWorkoutFile(FItems[J]),J,N mod Columns,N div Columns,CardW,S,UiText(Reasons[FPickerGoal]));Inc(N);
    end;
    for I:=0 to FPickerBar.ControlsCount-1 do begin
      B:=FPickerBar.Controls[I]as TMenuButton;
      B.Style:=mbWhite;
      if(B.Tag=FPickerMinutes)or(B.Tag=-Ord(FPickerGoal)-1)then begin
        B.CustomColorNormal:=MenuSelected;B.CustomTextColor:=MenuAccent;
      end;
    end;
    H:=Ceil(N/Columns)*320/S;
    if N=0 then Lbl(FContentOwner,FContent,'No matching workouts',12,12,18/S);
    FContent.Width:=AvailableW;FContent.Height:=Max(100,H);FScroll.ScrollArea.Height:=Max(EffectiveHeight,FContent.Height+FTop+10);
    FStatus.Caption:=Format(UiText('Closest to %d min · based on duration and effort'),[FPickerMinutes]);
    Exit;
  end;
  for I:=0 to FItems.Count-1 do begin
    W:=TWorkoutFile(FItems[I]);Intervals:=False;
    for J:=0 to W.Segments.Count-1 do if W.Segments[J].Kind=wskInterval then begin Intervals:=True;Break;end;
    Match:=(Query='')or(Pos(Query,LowerUtf(UiText(W.Name)+' '+UiText(W.Description)+' '+UiText(W.Category)))>0);
    case FDuration of
      1:Match:=Match and(W.TotalDuration<=1800);
      2:Match:=Match and(W.TotalDuration>1800)and(W.TotalDuration<=3600);
      3:Match:=Match and(W.TotalDuration>3600);
    end;
    case FFilter of 1:Match:=Match and Intervals;2:Match:=Match and WorkoutFavorite(W.Url);3:Match:=Match and(FLocal.IndexOf(W)>=0);end;
    if not Match then Continue;Inc(Total);if N>=FLimit then Continue;
    AddCard(W,I,N mod Columns,N div Columns,CardW,S);Inc(N);
  end;
  H:=Ceil(N/Columns)*320/S;
  if Total>N then begin B:=Btn(FContentOwner,FContent,'MoreWorkouts','Show more',@ClickMore);B.Anchor(vpTop,-H);H:=H+52/S;end;
  if N=0 then Lbl(FContentOwner,FContent,'No matching workouts',12,12,18/S);
  FContent.Width:=AvailableW;FContent.Height:=Max(100,H);FScroll.ScrollArea.Height:=Max(EffectiveHeight,FContent.Height+FTop+10);
  FStatus.Color:=MenuMuted;
  if FTimed.Checked then FStatus.Caption:=UiText('Time only · no power targets')
  else if ReferencePower>0 then FStatus.Caption:=UiText('Power at 100%: ')+IntToStr(Round(ReferencePower))+UiText(' W')
  else begin FStatus.Color:=MenuError;FStatus.Caption:=UiText('Enter a power between 30 and 1000 W or choose time only.') end;
  for I:=0 to 3 do begin
    B:=FToolbar.FindComponent('WorkoutFilter'+IntToStr(I))as TMenuButton;
    B.Style:=mbWhite;
    if I=FFilter then begin B.CustomColorNormal:=MenuSelected;B.CustomTextColor:=MenuAccent end;
  end;
end;
function TTrainingPage.ReferencePower:Double;
var P:Integer;
begin Result:=0;if FTimed.Checked then Exit;if TryStrToInt(Trim(FBasePower.Text),P)and(P>=30)and(P<=1000)then Result:=P;end;
procedure TTrainingPage.ClickStart(Sender:TObject);
var W:TWorkoutFile;I:Integer;
begin if not ValidPower then Exit;I:=TComponent(Sender).Tag;if I<0 then W:=FSelected else if I<FItems.Count then W:=TWorkoutFile(FItems[I])else Exit;
  if W<>nil then ViewMenu.StartWorkout(W,ReferencePower,Pos('TrainingOnly',TComponent(Sender).Name)=1);end;
procedure TTrainingPage.ClickFavorite(Sender:TObject);
var I:Integer;
begin I:=TComponent(Sender).Tag;if(I>=0)and(I<FItems.Count)then ToggleWorkoutFavorite(TWorkoutFile(FItems[I]).Url);FRebuild:=True;end;
procedure TTrainingPage.ClickPower(Sender:TObject);
begin FPowerBar.Exists:=not FPowerBar.Exists;Layout;FRebuild:=True;end;
procedure TTrainingPage.ClickRider(Sender:TObject);
begin ViewMenu.OpenRelated('rider');end;
function TTrainingPage.NewDetails(const Title:String):TCastleUserInterface;
var B:TMenuButton;S:Single;Scroll:TCastleScrollView;
begin
  ClickClose(nil);S:=Max(0.65,Min(1,UIScale));FDetails:=TCastleRectangleControl.Create(Self);FDetails.FullSize:=True;
  FDetails.Color:=MenuBackground;InsertFront(FDetails);
  B:=Btn(FDetails,FDetails,'WorkoutDetailsBack','Back',@ClickClose);B.Anchor(hpLeft,12/S);B.Anchor(vpTop,-12/S);
  FDetailsTitle:=Lbl(FDetails,FDetails,Title,140/S,18/S,21/S);
  Scroll:=TMenuScrollView.Create(FDetails);Scroll.ScrollArea.AutoSizeToChildren:=False;FDetailsScroll:=Scroll;Scroll.FullSize:=True;Scroll.Border.Top:=70/S;
  Scroll.Border.Bottom:=14/S;Scroll.Border.Left:=16/S;Scroll.Border.Right:=16/S;FDetails.InsertFront(Scroll);
  FDetailsContent:=TCastleUserInterface.Create(FDetails);FDetailsContent.Width:=Max(200,EffectiveWidth-48/S);
  FDetailsContent.Height:=760/S;Scroll.ScrollArea.InsertFront(FDetailsContent);Scroll.ScrollArea.Height:=FDetailsContent.Height;Result:=FDetailsContent;
  FDetailsActions:=TMenuFlow.Create(FDetails);FDetailsContent.InsertFront(FDetailsActions);
end;
procedure TTrainingPage.LayoutDetails;
var S,W,Y,ColumnsWidth,EditWidth,TopY:Single;I:Integer;B:TCastleButton;
begin
  if FDetailsActions=nil then Exit;
  S:=Max(0.65,Min(1,UIScale));
  B:=FDetails.FindComponent('WorkoutDetailsBack')as TCastleButton;
  B.FontSize:=15/S;B.Anchor(hpLeft);B.Anchor(vpTop,-10/S);
  B.MinHeight:=44/S;B.PaddingHorizontal:=13;
  FDetailsTitle.CustomFont:=MenuHeading;
  FDetailsTitle.FontSize:=IfThen(EffectiveWidth<510,17,25)/S;
  FDetailsTitle.Anchor(hpLeft,B.EffectiveWidth+14/S);FDetailsTitle.Anchor(vpTop,-18/S);
  FDetailsTitle.MaxWidth:=Max(100,EffectiveWidth-B.EffectiveWidth-24/S);
  FDetailsScroll.Border.Top:=Max(66/S,FDetailsTitle.EffectiveHeight+32/S);
  FDetailsScroll.Border.Left:=0;FDetailsScroll.Border.Right:=0;
  W:=Max(190,Min(992/S,EffectiveWidth-10/S));
  FDetailsContent.Width:=W;FDetailsScroll.ScrollArea.Width:=Max(W,EffectiveWidth-10/S);
  if FQuickFields[0]<>nil then begin
    if W*S>=688 then begin
      ColumnsWidth:=Min(438/S,W*0.49);
      Place(FQuickCard,0,0,ColumnsWidth,302/S);
      Place(FQuickViz,ColumnsWidth+14/S,0,W-ColumnsWidth-14/S,302/S);
      Y:=320/S;
    end else begin
      ColumnsWidth:=W;
      Place(FQuickCard,0,0,W,IfThen(EffectiveHeight*S<656,274,298)/S);
      Place(FQuickViz,0,FQuickCard.Height+10/S,W,IfThen(EffectiveHeight*S<656,148,192)/S);
      Y:=FQuickCard.Height+22/S+FQuickViz.Height;
    end;
    EditWidth:=Min(124/S,ColumnsWidth*0.30);
    TopY:=14/S;
    for I:=0 to 4 do begin
      FQuickLabels[I].FontSize:=IfThen(W*S<430,14,16)/S;
      FQuickLabels[I].MaxWidth:=ColumnsWidth-EditWidth-42/S;
      AtTop(FQuickLabels[I],16/S,TopY+(44/S-FQuickLabels[I].EffectiveHeight)/2);
      FQuickFields[I].FontSize:=17/S;
      Place(FQuickFields[I],ColumnsWidth-EditWidth-16/S,TopY,EditWidth,44/S);
      TopY:=TopY+IfThen((W*S<688)and(EffectiveHeight*S<656),51,56)/S;
    end;
    FQuickDuration.FontSize:=20/S;
    FQuickDuration.MaxWidth:=FQuickViz.Width-32/S;
    AtTop(FQuickDuration,16/S,14/S);
    FQuickNote.FontSize:=13/S;FQuickNote.MaxWidth:=FQuickViz.Width-32/S;
    AtTop(FQuickNote,16/S,46/S);
    TopY:=58/S+FQuickNote.EffectiveHeight;
    Place(FQuickPreview,12/S,TopY,FQuickViz.Width-24/S,FQuickViz.Height-TopY-14/S);
  end else if FDetailsPreview<>nil then begin
    FDetailsPreview.Width:=W-16/S;FDetailsPreview.Height:=IfThen(W*S<500,136,198)/S;
    FDetailsPreview.Anchor(vpTop,-55/S);Y:=FDetailsPreview.Height+72/S;
  end else Exit;
  for I:=0 to FDetailsActions.ControlsCount-1 do begin
    B:=FDetailsActions.Controls[I]as TCastleButton;
    B.FontSize:=IfThen(W*S<500,13,16)/S;B.MinHeight:=46/S;
    B.PaddingHorizontal:=IfThen(W*S<500,9,16);
  end;
  if FTarget<>nil then begin
    if FTimed.Checked then FTarget.Caption:=UiText('Timed intervals')
    else if ReferencePower>0 then FTarget.Caption:=Format(UiText('Base: %d W'),[Round(ReferencePower)])
    else FTarget.Caption:=UiText('Load settings');
  end;
  FDetailsActions.Width:=W;FDetailsActions.Spacing:=10/S;
  if W*S<545 then begin
    for I:=0 to FDetailsActions.ControlsCount-1 do begin
      B:=FDetailsActions.Controls[I]as TCastleButton;
      B.AutoSize:=False;B.Width:=(W-10/S)*0.5;B.Height:=46/S;
      B.PaddingHorizontal:=4/S;
      if B.Name='TrainingOnlyQuickIntervals'then B.Caption:=UiText('Timer');
      if B.Name='TrainingOnlyDetailedWorkout'then B.Caption:=UiText('Timer');
      if (B=FTarget)and FTimed.Checked then B.Caption:=UiText('Time only');
      if (B.Name='SaveQuickIntervals')then B.Caption:=UiText('Save');
      if (B.Name='EditSelectedWorkout')then B.Caption:=UiText('Edit a copy');
      if B.Font.TextWidth(B.Caption)>(B.Width-10/S)*UIScale then B.FontSize:=12/S;
    end;
  end else for I:=0 to FDetailsActions.ControlsCount-1 do begin
    B:=FDetailsActions.Controls[I]as TCastleButton;B.AutoSize:=True;
    if (B.Name='TrainingOnlyQuickIntervals')or(B.Name='TrainingOnlyDetailedWorkout')then
      B.Caption:=UiText('Start timer without 3D');
    if B.Name='SaveQuickIntervals'then B.Caption:=UiText('Save template');
  end;
  AtTop(FDetailsActions,0,Y);FDetailsActions.Arrange;
  Y:=Y+FDetailsActions.Height+16/S;
  if FDetailsDescription<>nil then begin
    FDetailsDescription.MaxWidth:=W-12/S;FDetailsDescription.FontSize:=16/S;
    AtTop(FDetailsDescription,0,Y);Y:=Y+FDetailsDescription.EffectiveHeight+26/S;
  end;
  FDetailsContent.Height:=Max(Y,250/S);FDetailsScroll.ScrollArea.Height:=FDetailsContent.Height;
end;
procedure TTrainingPage.ClickDetails(Sender:TObject);
var I:Integer;CopyPlan:TWorkoutFile;Panel:TCastleUserInterface;P:TWorkoutPreview;B:TMenuButton;S:Single;
begin
  I:=TComponent(Sender).Tag;if(I<0)or(I>=FItems.Count)then Exit;CopyPlan:=TWorkoutFile(FItems[I]).Clone;
  Panel:=NewDetails(CopyPlan.Name);FSelected:=CopyPlan;S:=Max(0.65,Min(1,UIScale));
  Lbl(FDetails,Panel,FormatWorkoutDuration(FSelected.TotalDuration),8,8,20/S);
  P:=TWorkoutPreview.Create(FDetails);FDetailsPreview:=P;P.LoadWorkout(FSelected);P.Width:=Panel.Width-20;P.Height:=180/S;
  P.FtpWatts:=Round(ReferencePower);
  P.Anchor(hpLeft,8);P.Anchor(vpTop,-55/S);Panel.InsertFront(P);
  B:=Btn(FDetails,FDetailsActions,'StartDetailedWorkout','Start in 3D',@ClickStart);B.Tag:=-1;
  B.Style:=mbPrimary;
  if ViewMenu.SessionUnderneath then BindUiText(B,'Start intervals')
  else begin
    B:=Btn(FDetails,FDetailsActions,'TrainingOnlyDetailedWorkout','Start timer without 3D',@ClickStart);B.Tag:=-1;
    B:=Btn(FDetails,FDetailsActions,'PlanDetailedWorkout','Select for start',@ClickPlan);B.Tag:=-1;
  end;
  B:=Btn(FDetails,FDetailsActions,'EditSelectedWorkout','Edit a copy',@ClickEdit);B.Anchor(hpLeft,260/S);B.Anchor(vpTop,-254/S);
  FTarget:=Btn(FDetails,FDetailsActions,'WorkoutTarget','Load settings',@ShowTarget);
  FDetailsDescription:=Lbl(FDetails,Panel,FSelected.Description,8,320/S,16/S);LayoutDetails;
end;
procedure TTrainingPage.ClickClose(Sender:TObject);
var Old:TCastleRectangleControl;
begin
  PageHidden;FillChar(FQuickFields,SizeOf(FQuickFields),0);
  if FDetailsPreview<>nil then FDetailsPreview.LoadWorkout(nil);
  if FQuickPreview<>nil then FQuickPreview.LoadWorkout(nil);
  FillChar(FQuickLabels,SizeOf(FQuickLabels),0);FQuickCard:=nil;FQuickViz:=nil;
  FQuickDuration:=nil;FQuickNote:=nil;FQuickPreview:=nil;FTarget:=nil;
  Old:=FDetails;FDetails:=nil;
  if Old<>nil then begin Old.Exists:=False;RemoveControl(Old);ApplicationProperties.FreeDelayed(Old);end;
  FreeAndNil(FSelected);FDetailsContent:=nil;FDetailsScroll:=nil;FDetailsTitle:=nil;
  FDetailsPreview:=nil;FDetailsDescription:=nil;FDetailsActions:=nil;FRebuild:=True;Layout;
end;
function TTrainingPage.HandleBack:Boolean;
begin Result:=FDetails<>nil;if Result then ClickClose(nil);end;
procedure TTrainingPage.ClickEdit(Sender:TObject);
begin if FSelected<>nil then begin ViewWorkoutEditor.SetWorkout(FSelected);ViewMenu.OpenChildView(ViewWorkoutEditor);end;end;
procedure TTrainingPage.ClickImport(Sender:TObject);
begin PickGameFile(Self,UiText('Import workout'),'ZWO|*.zwo',@ImportFile);end;
procedure TTrainingPage.ImportFile(const FileName:String);
var W:TWorkoutFile;Dest:String;
begin
  W:=TWorkoutFile.Create;
  try
    if not W.LoadFromUrl(FilenameToURISafe(FileName))then raise Exception.Create(UiText('Could not read this workout'));
    Dest:=UserDataDir+'workouts'+PathDelim+ExtractFileName(FileName);ForceDirectories(ExtractFileDir(Dest));
    if FileExists(Dest)then Dest:=ChangeFileExt(Dest,'')+'-'+FormatDateTime('yyyymmdd-hhnnss-zzz',Now)+'.zwo';
    if not W.SaveToUrl(FilenameToURISafe(Dest))then raise Exception.Create(UiText('Could not save this workout'));
    LoadItems;FFilter:=3;FSearch.Text:='';FRebuild:=True;
  finally W.Free;end;
end;
procedure TTrainingPage.ClickQuick(Sender:TObject);
const Captions:array[0..4]of String=('Repeats','Work, seconds','Recovery, seconds','Work, %','Recovery, %');
      Keys:array[0..4]of String=('interval_repeats','interval_work','interval_rest','interval_on','interval_off');
      Defaults:array[0..4]of String=('6','120','120','100','50');
var Panel:TCastleUserInterface;I:Integer;B:TMenuButton;
begin
  Panel:=NewDetails(UiText('Create intervals'));
  FQuickCard:=NewPanel(Panel,16);
  for I:=0 to 4 do begin
    FQuickLabels[I]:=NewText(FQuickCard,UiText(Captions[I]),16);
    FQuickFields[I]:=TMenuEdit.Create(FDetails);FQuickFields[I].Name:='IntervalValue'+IntToStr(I);
    FQuickFields[I].AllowedChars:=['0'..'9'];FQuickFields[I].MaxLength:=4;
    FQuickFields[I].Text:=UserPreference(Keys[I],Defaults[I]);
    FQuickFields[I].OnChange:=@QuickChanged;
    FQuickCard.InsertFront(FQuickFields[I]);
  end;
  FQuickViz:=NewPanel(Panel,16);
  FQuickDuration:=NewText(FQuickViz,'',20,True);FQuickDuration.CustomFont:=MenuHeading;
  FQuickDuration.Name:='IntervalsDuration';
  FQuickNote:=NewText(FQuickViz,'',13);FQuickNote.Color:=MenuMuted;
  FQuickPreview:=TWorkoutPreview.Create(FDetails);FQuickViz.InsertFront(FQuickPreview);
  B:=Btn(FDetails,FDetailsActions,'StartQuickIntervals','Start in 3D',@ClickQuickStart);
  B.Style:=mbPrimary;
  if ViewMenu.SessionUnderneath then BindUiText(B,'Start intervals')
  else Btn(FDetails,FDetailsActions,'TrainingOnlyQuickIntervals','Start timer without 3D',@ClickQuickStart);
  Btn(FDetails,FDetailsActions,'SaveQuickIntervals','Save template',@ClickQuickSave);
  FTarget:=Btn(FDetails,FDetailsActions,'WorkoutTarget','Load settings',@ShowTarget);
  QuickChanged(nil);
end;

procedure TTrainingPage.QuickChanged(Sender:TObject);
var I:Integer;
begin
  if FQuickPreview=nil then Exit;
  FQuickPreview.LoadWorkout(nil);
  FreeAndNil(FSelected);
  FSelected:=MakeQuick(False);
  FQuickPreview.FtpWatts:=Round(ReferencePower);
  FQuickPreview.LoadWorkout(FSelected);
  if FSelected<>nil then begin
    FQuickDuration.Caption:=FormatWorkoutDuration(FSelected.TotalDuration);
    FQuickDuration.Color:=MenuAccent;
    FQuickNote.Caption:=UiText('Includes 5 min warmup and 3 min cooldown');
  end else begin
    FQuickDuration.Caption:=UiText('Check the interval values');
    FQuickDuration.Color:=MenuError;
    FQuickNote.Caption:=UiText('1–100 repeats, 1–7200 seconds per step, 1–300% power.');
  end;
  for I:=0 to FDetailsActions.ControlsCount-1 do
    if FDetailsActions.Controls[I]<>FTarget then
      TCastleButton(FDetailsActions.Controls[I]).Enabled:=FSelected<>nil;
  LayoutDetails;
end;

function TTrainingPage.MakeQuick(Save:Boolean):TWorkoutFile;
var N,Work,Rest,OnPct,OffPct,I:Integer;S:TWorkoutSegment;Dest:String;
begin
  Result:=nil;
  if not TryStrToInt(FQuickFields[0].Text,N)or(N<1)or(N>100)or
    not TryStrToInt(FQuickFields[1].Text,Work)or(Work<1)or(Work>7200)or
    not TryStrToInt(FQuickFields[2].Text,Rest)or(Rest<1)or(Rest>7200)or
    not TryStrToInt(FQuickFields[3].Text,OnPct)or(OnPct<1)or(OnPct>300)or
    not TryStrToInt(FQuickFields[4].Text,OffPct)or(OffPct<1)or(OffPct>300)then begin
    if Save then raise Exception.Create(UiText('Check the interval values'));
    Exit;
  end;
  Result:=TWorkoutFile.Create;
  try
    Result.Name:=Format(UiText('Intervals %d × %s / %s'),[N,FormatWorkoutDuration(Work),FormatWorkoutDuration(Rest)]);Result.Category:=UiText('My workouts');
    S:=Result.AddSegment(wskWarmup);S.Duration:=300;S.PowerLow:=0.35;S.PowerHigh:=OffPct/100;
    for I:=1 to N do begin
      S:=Result.AddSegment(wskInterval);S.Duration:=Work;S.PowerLow:=OnPct/100;S.PowerHigh:=S.PowerLow;S.RepeatGroup:=1;S.IsOnPart:=True;
      S:=Result.AddSegment(wskInterval);S.Duration:=Rest;S.PowerLow:=OffPct/100;S.PowerHigh:=S.PowerLow;S.RepeatGroup:=1;S.IsOnPart:=False;
    end;
    S:=Result.AddSegment(wskCooldown);S.Duration:=180;S.PowerLow:=OffPct/100;S.PowerHigh:=0.3;
    if not Save then Exit;
    Dest:=UserDataDir+'workouts'+PathDelim+'intervals-'+FormatDateTime('yyyymmdd-hhnnss-zzz',Now)+'.zwo';ForceDirectories(ExtractFileDir(Dest));
    if not Result.SaveToUrl(FilenameToURISafe(Dest))then raise Exception.Create(UiText('Could not save this workout'));
  except FreeAndNil(Result);raise;end;
end;
procedure TTrainingPage.ClickQuickStart(Sender:TObject);
var W:TWorkoutFile;
begin if not ValidPower then Exit;try W:=MakeQuick;try PageHidden;ViewMenu.StartWorkout(W,ReferencePower,Pos('TrainingOnly',TComponent(Sender).Name)=1);finally W.Free;end;
  except on E:Exception do Lbl(FDetails,FDetailsContent,E.Message,8,430,16);end;end;
procedure TTrainingPage.ClickQuickSave(Sender:TObject);
var W:TWorkoutFile;
begin try W:=MakeQuick;W.Free;PageHidden;ClickClose(nil);FFilter:=3;LoadItems;FRebuild:=True;
  except on E:Exception do Lbl(FDetails,FDetailsContent,E.Message,8,430,16);end;end;
procedure TTrainingPage.ClickDuration(Sender:TObject);
const Captions:array[0..3]of String=('Any duration','Up to 30 min','30–60 min','Over 60 min');
begin FPickerBar.Exists:=False;FDuration:=(FDuration+1)mod 4;BindUiText(FDurationButton,Captions[FDuration]);FLimit:=40;Layout;FRebuild:=True;end;

procedure TTrainingPage.RefreshLibrary;
begin LoadItems;FRebuild:=True;end;

end.

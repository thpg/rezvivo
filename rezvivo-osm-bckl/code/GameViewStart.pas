unit GameViewStart;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,fpjson,CastleUIControls,CastleControls,GameMenuTile,GameMenuTheme;
type
  TStartPage=class(TMenuEmbeddedPage)
  private
    FEyebrow,FTitle,FHint:TCastleLabel;
    FCards:array[1..2]of TMenuPanel;
    FCardTitles,FCardHints:array[1..2]of TCastleLabel;
    FCardIcons,FCardArrows:array[1..2]of TMenuGlyph;
    FButtons:array[0..3]of TMenuButton;
    FRecovery:TJSONObject;
    FContinue,FFinishSaved:TMenuButton;
    FTodayOnly:TMenuButton;
    FTodayKey,FTodayName,FScheduleLanguage:String;
    FScheduleRevision:QWord;
    FLocalRidersTitle,FLocalRidersHint:TCastleLabel;
    FLocalRidersMinus,FLocalRidersPlus:TMenuButton;
    FLocalAccounts,FLocalSignIn:array[0..7]of TMenuButton;
    FLocalRidersSignature:String;
    FLocalRidersPoll,FRequiredHeight:Single;
    procedure ClickRiderCount(Sender:TObject);
    procedure ClickRiderAccount(Sender:TObject);
    procedure ClickRiderSignIn(Sender:TObject);
    procedure UpdateToday;
    procedure ClickTodayOnly(Sender:TObject);
    procedure ClickContinue(Sender:TObject);
    procedure ClickFinishSaved(Sender:TObject);
    procedure ClickAction(Sender:TObject);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure RefreshLocalRiders;
    property RequiredHeight:Single read FRequiredHeight;
    procedure PageShown;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    procedure Resize;override;
  end;
  THistoryPage=class(TMenuEmbeddedPage)
  private
    FProfileIndex:Integer;
    FOwnerKey,FHistorySignature:String;
    FHistoryPoll:Single;
    procedure SetProfileIndex(Value:Integer);
    procedure ClickRider(Sender:TObject);
    function CheckOwner:Boolean;
  private
    FScroll:TCastleScrollView;
    FContent:TCastleUserInterface;
    FOwner:TComponent;
    FItems:TJSONArray;
    FDetails:TJSONObject;
    FLastWidth:Single;
    procedure Build;
    procedure ClickItem(Sender:TObject);
    procedure ClickRepeat(Sender:TObject);
    procedure ClickBack(Sender:TObject);
    procedure ClickExport(Sender:TObject);
    procedure ClickExportFit(Sender:TObject);
    procedure ClickContinue(Sender:TObject);
    procedure ClickFinishSaved(Sender:TObject);
  public
    property ProfileIndex:Integer read FProfileIndex write SetProfileIndex;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure PageShown;override;
    procedure ShowResult;
    procedure Resize;override;
    function HandleBack:Boolean;override;
  end;
implementation
uses GameRiderPalette,GameTravelUI, Math,CastleVectors,CastleColors,CastleWindow,CastleURIUtils,CastleApplicationProperties,UiTranslations,
  CastleMessages,
  GameViewMenu,GameUserData,GameRideHistory,WorkoutFile,GameSensorLog,FitFile,
  RideUploadQueue,VeloSiteAPI,GameWorkoutSchedule,GameViewSchedule;

constructor TStartPage.Create(AOwner:TComponent);
var I:Integer;
const Captions:array[0..3]of String=('Just ride','Intervals','Choose a route','Repeat last workout');
      Names:array[0..3]of String=('QuickRide','QuickIntervals','ChooseRoute','RepeatWorkout');
begin
  inherited;FullSize:=True;
  FEyebrow:=TMenuLabel.Create(Self);BindTravelText(FEyebrow, 'YOUR NEXT RIDE');FEyebrow.Color:=MenuMuted;InsertFront(FEyebrow);
  FTitle:=TMenuLabel.Create(Self);BindTravelText(FTitle, 'Where will you ride today?');FTitle.CustomFont:=MenuFont(True);InsertFront(FTitle);
  FHint:=TMenuLabel.Create(Self);BindTravelText(FHint, 'A ride, a workout, a new route. Start with what feels right.');FHint.Color:=MenuMuted;InsertFront(FHint);
  for I:=0 to 3 do begin
    FButtons[I]:=TMenuButton.Create(Self);FButtons[I].Name:=Names[I];FButtons[I].AutoSize:=False;
    FButtons[I].AutoIcon:=False;FButtons[I].Tag:=I;if I in [0,3]then BindTravelText(FButtons[I],Captions[I]);
    FButtons[I].OnClick:=@ClickAction;
    if I in [1,2]then begin
      FCards[I]:=TMenuPanel.Create(Self);InsertFront(FCards[I]);
      FCardIcons[I]:=TMenuGlyph.Create(Self);FCardIcons[I].Color:=MenuAccent;
      if I=1 then FCardIcons[I].Kind:=mgTraining else FCardIcons[I].Kind:=mgWorld;
      FCards[I].InsertFront(FCardIcons[I]);
      FCardArrows[I]:=TMenuGlyph.Create(Self);FCardArrows[I].Kind:=mgArrow;FCards[I].InsertFront(FCardArrows[I]);
      FCardTitles[I]:=TMenuLabel.Create(Self);BindUiText(FCardTitles[I],Captions[I]);FCardTitles[I].CustomFont:=MenuFont(True);FCards[I].InsertFront(FCardTitles[I]);
      FCardHints[I]:=TMenuLabel.Create(Self);FCardHints[I].Color:=MenuMuted;
      if I=1 then BindUiText(FCardHints[I],'Ready workouts or your own')else BindUiText(FCardHints[I],'Real roads and dream worlds');
      FCards[I].InsertFront(FCardHints[I]);
      FButtons[I].Caption:='';FButtons[I].FullSize:=True;FButtons[I].CustomColorNormal:=Vector4(0,0,0,0);
      FButtons[I].CustomColorFocused:=Vector4(0.4,0.8,0.9,0.06);FButtons[I].CustomColorPressed:=Vector4(0.4,0.8,0.9,0.12);
      FCards[I].InsertFront(FButtons[I]);
    end else InsertFront(FButtons[I]);
  end;
  FTodayOnly:=TMenuButton.Create(Self);FTodayOnly.Name:='TodayWorkoutOnly';
  FTodayOnly.AutoSize:=False;FTodayOnly.AutoIcon:=False;FTodayOnly.Style:=mbGhost;
  BindUiText(FTodayOnly,'Workout only');FTodayOnly.OnClick:=@ClickTodayOnly;
  FTodayOnly.Exists:=False;FCards[1].InsertFront(FTodayOnly);
  FButtons[0].Style:=mbPrimary;
  FButtons[3].Style:=mbGhost;
  FContinue:=TMenuButton.Create(Self);FContinue.Name:='ContinueSavedRide';FContinue.AutoSize:=False;
  BindUiText(FContinue,'Continue saved ride');FContinue.OnClick:=@ClickContinue;InsertFront(FContinue);
  FFinishSaved:=TMenuButton.Create(Self);FFinishSaved.Name:='FinishSavedRide';FFinishSaved.AutoSize:=False;
  BindUiText(FFinishSaved,'Finish saved ride');FFinishSaved.OnClick:=@ClickFinishSaved;InsertFront(FFinishSaved);
  FContinue.Exists:=False;FFinishSaved.Exists:=False;
  FLocalRidersTitle:=TMenuLabel.Create(Self);FLocalRidersTitle.Color:=MenuText;InsertFront(FLocalRidersTitle);
  FLocalRidersHint:=TMenuLabel.Create(Self);FLocalRidersHint.Color:=MenuMuted;InsertFront(FLocalRidersHint);
  FLocalRidersMinus:=TMenuButton.Create(Self);FLocalRidersMinus.Name:='LocalRidersDecrease';
  FLocalRidersMinus.AutoSize:=False;FLocalRidersMinus.AutoIcon:=False;FLocalRidersMinus.Caption:='-';
  FLocalRidersMinus.Tag:=-1;FLocalRidersMinus.OnClick:=@ClickRiderCount;InsertFront(FLocalRidersMinus);
  FLocalRidersPlus:=TMenuButton.Create(Self);FLocalRidersPlus.Name:='LocalRidersIncrease';
  FLocalRidersPlus.AutoSize:=False;FLocalRidersPlus.AutoIcon:=False;FLocalRidersPlus.Caption:='+';
  FLocalRidersPlus.Tag:=1;FLocalRidersPlus.OnClick:=@ClickRiderCount;InsertFront(FLocalRidersPlus);
  for I:=0 to High(FLocalAccounts)do begin
    FLocalAccounts[I]:=TMenuButton.Create(Self);FLocalAccounts[I].AutoSize:=False;FLocalAccounts[I].AutoIcon:=False;
    FLocalAccounts[I].Name:='LocalRiderAccount'+IntToStr(I+1);FLocalAccounts[I].Tag:=I;
    FLocalAccounts[I].Style:=mbGhost;FLocalAccounts[I].OnClick:=@ClickRiderAccount;InsertFront(FLocalAccounts[I]);
    FLocalSignIn[I]:=TMenuButton.Create(Self);FLocalSignIn[I].AutoSize:=False;FLocalSignIn[I].AutoIcon:=False;
    FLocalSignIn[I].Name:='LocalRiderSignIn'+IntToStr(I+1);FLocalSignIn[I].Tag:=I;
    FLocalSignIn[I].OnClick:=@ClickRiderSignIn;BindUiText(FLocalSignIn[I],'Sign in');InsertFront(FLocalSignIn[I]);
  end;
  RefreshLocalRiders;
end;
destructor TStartPage.Destroy;
begin FRecovery.Free;inherited;end;
procedure TStartPage.ClickContinue(Sender:TObject);
begin
  try if FRecovery<>nil then ViewMenu.ResumeActivity(FRecovery);
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Continue saved ride')+': '+E.Message);end;
end;
procedure TStartPage.ClickFinishSaved(Sender:TObject);
begin
  try RideHistory.CompleteSaved(FRecovery);UploadQueue.Scan;PageShown;
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Could not finish saved ride')+': '+E.Message);end;
end;
procedure TStartPage.PageShown;
begin
  inherited;FreeAndNil(FRecovery);
  if not ViewMenu.SessionUnderneath then FRecovery:=RideHistory.LatestUnfinished;
  FContinue.Exists:=FRecovery<>nil;FFinishSaved.Exists:=FRecovery<>nil;
  WorkoutSchedule.Tick;UpdateToday;
  FButtons[3].Exists:=UserPreference('last_workout')<>'';RefreshLocalRiders;Resize;
end;
procedure TStartPage.ClickTodayOnly(Sender:TObject);
begin StartScheduledWorkout(FTodayKey,True);end;
procedure TStartPage.UpdateToday;
var E:TJSONObject;
begin
  FScheduleRevision:=WorkoutSchedule.Revision;FScheduleLanguage:=UiLanguage;E:=WorkoutSchedule.Today;
  FTodayKey:='';
  if E<>nil then begin
    FTodayKey:=WorkoutSchedule.EventKey(E);
    BindUiText(FCardTitles[1],'Today''s workout');
    FTodayName:=E.Get('name','');
    if E.Get('duration',0)>0 then FTodayName:=FTodayName+' · '+FormatWorkoutDuration(E.Get('duration',0));
  end else begin
    BindUiText(FCardTitles[1],'Intervals');BindUiText(FCardHints[1],'Ready workouts or your own');
  end;
  FTodayOnly.Exists:=E<>nil;Resize;
end;
procedure TStartPage.RefreshLocalRiders;
var I,Count:Integer;Editable:Boolean;Sig:String;
begin
  Count:=LocalRiderCount;Editable:=ViewMenu.LocalRidersEditable;
  Sig:=IntToStr(Count)+'|'+BoolToStr(Editable,True)+'|'+UiLanguage;
  for I:=0 to Count-1 do begin
    Sig:=Sig+'|'+LocalRider(I).DisplayName+'|'+BoolToStr(RiderApi(I).IsAuthorized,True);
    if Count>1 then Sig:=Sig+'|'+RiderPaletteSignature(I);
  end;
  if Sig=FLocalRidersSignature then Exit;
  FLocalRidersSignature:=Sig;
  FLocalRidersTitle.Caption:=UiText('Local riders')+': '+IntToStr(Count);
  if Editable then FLocalRidersHint.Caption:=UiText('Each rider has their own avatar, bicycle and account.')
  else FLocalRidersHint.Caption:=UiText('Finish the ride to change local riders.');
  FLocalRidersMinus.Enabled:=Editable and(Count>1);
  FLocalRidersPlus.Enabled:=Editable and(Count<MaxLocalRiders);
  for I:=0 to High(FLocalAccounts)do begin
    FLocalAccounts[I].Exists:=I<Count;FLocalSignIn[I].Exists:=False;
    if I>=Count then Continue;
    FLocalAccounts[I].Caption:=IntToStr(I+1)+'. '+LocalRider(I).DisplayName+'  |  '+UiText('Profile');
    FLocalSignIn[I].Exists:=not RiderApi(I).IsAuthorized;
    if Count>1 then begin
      ApplyRiderMenuButtonPalette(FLocalAccounts[I],I);
      ApplyRiderMenuButtonPalette(FLocalSignIn[I],I);
    end else begin
      FLocalAccounts[I].Style:=mbGhost;FLocalSignIn[I].Style:=mbSecondary;
    end;
  end;
  Resize;
end;

procedure TStartPage.ClickRiderCount(Sender:TObject);
begin
  if not ViewMenu.LocalRidersEditable then Exit;
  SetLocalRiderCount(EnsureRange(LocalRiderCount+TComponent(Sender).Tag,1,MaxLocalRiders));
  ViewMenu.LocalRidersChanged;
end;

procedure TStartPage.ClickRiderAccount(Sender:TObject);
begin ViewMenu.OpenLocalRiderProfile(TComponent(Sender).Tag) end;
procedure TStartPage.ClickRiderSignIn(Sender:TObject);
begin ViewMenu.OpenLocalRiderLogin(TComponent(Sender).Tag) end;

procedure TStartPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if(FScheduleRevision<>WorkoutSchedule.Revision)or(FScheduleLanguage<>UiLanguage)then UpdateToday;
  FLocalRidersPoll:=FLocalRidersPoll+SecondsPassed;
  if FLocalRidersPoll>=1 then begin FLocalRidersPoll:=0;RefreshLocalRiders end;
end;
procedure TStartPage.Resize;
var S,W,Top,TitleY,HintY,ButtonY,CardY,CardW,CardH,RidersY,AccountWidth:Single;I:Integer;Compact,ShortLayout:Boolean;
begin
  inherited;if FButtons[3]=nil then Exit;S:=Max(0.65,Min(1,UIScale));
  Compact:=(Container<>nil) and ((Container.UnscaledWidth<1180) or (Container.UnscaledHeight<690));
  ShortLayout:=Compact and (Container.UnscaledHeight<560);
  W:=Min(580/S,Max(360/S,(EffectiveWidth-48/S)*0.51));
  W:=Min(W,EffectiveWidth-48/S);Top:=Max(24/S,Min(96/S,EffectiveHeight*0.12));
  if EffectiveHeight<720/S then Top:=24/S;
  if Compact and ((EffectiveWidth<700/S) or ShortLayout) then W:=EffectiveWidth-48/S;
  FEyebrow.Exists:=not Compact;
  FEyebrow.FontSize:=12/S;FEyebrow.Anchor(hpLeft,24/S);FEyebrow.Anchor(vpTop,-Top);
  TitleY:=Top+38/S;if Compact then TitleY:=12/S;
  FTitle.FontSize:=Min(52/S,W*0.115);FTitle.MaxWidth:=W;
  if Compact then FTitle.FontSize:=32/S;if ShortLayout then FTitle.FontSize:=28/S;
  FTitle.Anchor(hpLeft,24/S);FTitle.Anchor(vpTop,-TitleY);
  HintY:=TitleY+FTitle.EffectiveHeight+IfThen(Compact,10,24)/S;
  FHint.FontSize:=16/S;FHint.MaxWidth:=W-8/S;FHint.Anchor(hpLeft,24/S);FHint.Anchor(vpTop,-HintY);
  FHint.Exists:=not (ShortLayout and (FContinue.Exists or FButtons[3].Exists));
  ButtonY:=HintY+FHint.EffectiveHeight+IfThen(Compact,14,28)/S;
  if not FHint.Exists then ButtonY:=HintY;
  if(FContinue<>nil)and FContinue.Exists then begin
    FContinue.Width:=(W-12/S)/2;FContinue.Height:=44/S;FContinue.FontSize:=15/S;
    FContinue.Anchor(hpLeft,24/S);FContinue.Anchor(vpTop,-ButtonY);
    FFinishSaved.Width:=FContinue.Width;FFinishSaved.Height:=44/S;FFinishSaved.FontSize:=15/S;
    FFinishSaved.Anchor(hpLeft,24/S+FContinue.Width+12/S);FFinishSaved.Anchor(vpTop,-ButtonY);
    ButtonY:=ButtonY+60/S;
  end;
  FButtons[0].Width:=Min(244/S,W);FButtons[0].Height:=54/S;FButtons[0].FontSize:=18/S;
  FButtons[0].Anchor(hpLeft,24/S);FButtons[0].Anchor(vpTop,-ButtonY);
  CardY:=ButtonY+IfThen(Compact,66,88)/S;CardW:=(W-16/S)/2;CardH:=IfThen(Compact,132,168)/S;
  if ShortLayout and (EffectiveWidth>660/S) then begin
    CardY:=ButtonY;CardW:=(W-24/S)/3;
    CardH:=Min(112/S,Max(76/S,EffectiveHeight-ButtonY-8/S-IfThen(FButtons[3].Exists,48,0)/S));
    FButtons[0].Width:=CardW;FButtons[0].Height:=CardH;
  end;
  for I:=1 to 2 do begin
    FCards[I].Width:=CardW;FCards[I].Height:=CardH;
    FCards[I].Anchor(hpLeft,24/S+(I-1)*(CardW+16/S));FCards[I].Anchor(vpTop,-CardY);
    if ShortLayout and (EffectiveWidth>660/S) then begin
      FCards[I].Height:=CardH;FCards[I].Anchor(hpLeft,24/S+I*(CardW+12/S));
    end;
    FCardIcons[I].Width:=26/S;FCardIcons[I].Height:=26/S;
    FCardIcons[I].Anchor(hpLeft,18/S);FCardIcons[I].Anchor(vpTop,-IfThen(Compact,12,20)/S);
    FCardArrows[I].Width:=20/S;FCardArrows[I].Height:=20/S;
    FCardArrows[I].Anchor(hpRight,-16/S);FCardArrows[I].Anchor(vpTop,-23/S);
    FCardTitles[I].FontSize:=16/S;FCardTitles[I].MaxWidth:=CardW-32/S;
    FCardTitles[I].Anchor(hpLeft,18/S);FCardTitles[I].Anchor(vpTop,-IfThen(Compact,48,66)/S);
    FCardHints[I].Exists:=CardH>=100/S;
    FCardHints[I].FontSize:=13/S;FCardHints[I].MaxWidth:=CardW-36/S;
    FCardHints[I].Anchor(hpLeft,18/S);FCardHints[I].Anchor(vpTop,-(IfThen(Compact,48,66)/S+FCardTitles[I].EffectiveHeight+10/S));
  end;
  if FTodayOnly<>nil then begin
    FTodayOnly.Width:=CardW-20/S;FTodayOnly.Height:=32/S;FTodayOnly.FontSize:=13/S;
    FTodayOnly.Anchor(hpLeft,10/S);FTodayOnly.Anchor(vpBottom,4/S);
    FButtons[1].Border.Bottom:=0;
    if FTodayOnly.Exists then begin
      FButtons[1].Border.Bottom:=38/S;
      FCardTitles[1].FontSize:=14/S;FCardHints[1].FontSize:=12/S;
      FCardHints[1].Caption:=MenuSummary(FTodayName,FCardHints[1].Font,CardW-36/S,2);
      FCardTitles[1].Anchor(vpTop,-44/S);
      FCardHints[1].Anchor(vpTop,-(44/S+FCardTitles[1].EffectiveHeight+8/S));
    end;
  end;
  FButtons[3].Width:=W;FButtons[3].Height:=44/S;FButtons[3].FontSize:=14/S;
  FButtons[3].Anchor(hpLeft,24/S);FButtons[3].Anchor(vpTop,-(CardY+CardH+8/S));
  if FLocalSignIn[High(FLocalSignIn)]=nil then Exit;
  RidersY:=CardY+CardH+24/S;
  if FButtons[3].Exists then RidersY:=RidersY+44/S;
  FLocalRidersTitle.FontSize:=18/S;FLocalRidersTitle.MaxWidth:=Max(40,W-100/S);
  FLocalRidersTitle.Anchor(hpLeft,24/S);FLocalRidersTitle.Anchor(vpTop,-RidersY);
  FLocalRidersMinus.Width:=40/S;FLocalRidersMinus.Height:=34/S;FLocalRidersMinus.FontSize:=18/S;
  FLocalRidersMinus.Anchor(hpLeft,24/S+W-88/S);FLocalRidersMinus.Anchor(vpTop,-(RidersY-4/S));
  FLocalRidersPlus.Width:=40/S;FLocalRidersPlus.Height:=34/S;FLocalRidersPlus.FontSize:=18/S;
  FLocalRidersPlus.Anchor(hpLeft,24/S+W-40/S);FLocalRidersPlus.Anchor(vpTop,-(RidersY-4/S));
  FLocalRidersHint.FontSize:=13/S;FLocalRidersHint.MaxWidth:=W;
  FLocalRidersHint.Anchor(hpLeft,24/S);FLocalRidersHint.Anchor(vpTop,-(RidersY+36/S));
  RidersY:=RidersY+36/S+FLocalRidersHint.EffectiveHeight+8/S;
  for I:=0 to LocalRiderCount-1 do begin
    AccountWidth:=W;if FLocalSignIn[I].Exists then AccountWidth:=Max(40,W-104/S);
    FLocalAccounts[I].Width:=AccountWidth;FLocalAccounts[I].Height:=40/S;FLocalAccounts[I].FontSize:=14/S;
    FLocalAccounts[I].Anchor(hpLeft,24/S);FLocalAccounts[I].Anchor(vpTop,-RidersY);
    FLocalSignIn[I].Width:=96/S;FLocalSignIn[I].Height:=40/S;FLocalSignIn[I].FontSize:=14/S;
    FLocalSignIn[I].Anchor(hpLeft,24/S+W-96/S);FLocalSignIn[I].Anchor(vpTop,-RidersY);
    RidersY:=RidersY+46/S;
  end;
  FRequiredHeight:=RidersY+20/S;
end;
procedure TStartPage.ClickAction(Sender:TObject);
begin case TComponent(Sender).Tag of
  0:ViewMenu.QuickRide;1:if FTodayKey<>''then StartScheduledWorkout(FTodayKey,False)else ViewMenu.OpenTab('intervals');2:ViewMenu.OpenTab('routes');3:ViewMenu.RepeatWorkout;
end;end;

procedure THistoryPage.SetProfileIndex(Value:Integer);
begin
  if(Value<0)or(Value>=LocalRiderCount)then raise ERangeError.Create('Invalid rider');
  if Value=FProfileIndex then Exit;
  FProfileIndex:=Value;FreeAndNil(FDetails);FHistorySignature:='';
  if FContent<>nil then PageShown;
end;
procedure THistoryPage.ClickRider(Sender:TObject);
begin ProfileIndex:=TComponent(Sender).Tag;end;
function THistoryPage.CheckOwner:Boolean;
begin
  Result:=(FProfileIndex<LocalRiderCount)and(FOwnerKey=RiderDataDir(FProfileIndex));
  if Result and(FDetails<>nil)then Result:=FDetails.Get('account','')=FOwnerKey;
  if not Result then begin FreeAndNil(FDetails);PageShown end;
end;
procedure THistoryPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var Sig:String;I:Integer;
begin
  inherited;FHistoryPoll:=FHistoryPoll+SecondsPassed;
  if FHistoryPoll<0.5 then Exit;FHistoryPoll:=0;
  if not CheckOwner then Exit;
  Sig:=IntToStr(LocalRiderCount)+FOwnerKey+UiLanguage;
  for I:=0 to LocalRiderCount-1 do begin
    Sig:=Sig+'|'+LocalRider(I).DisplayName;
    if LocalRiderCount>1 then Sig:=Sig+'|'+RiderPaletteSignature(I);
  end;
  if Sig<>FHistorySignature then begin FHistorySignature:=Sig;Build end;
end;

constructor THistoryPage.Create(AOwner:TComponent);
var Bg:TCastleRectangleControl;
begin
  inherited;FullSize:=True;Bg:=TCastleRectangleControl.Create(Self);Bg.FullSize:=True;
  Bg.Color:=MenuBackground;InsertBack(Bg);
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;FScroll.Border.AllSides:=16;InsertFront(FScroll);
  FContent:=TCastleUserInterface.Create(Self);FScroll.ScrollArea.InsertFront(FContent);
end;
destructor THistoryPage.Destroy;
begin FItems.Free;FDetails.Free;inherited;end;
procedure THistoryPage.PageShown;
var I:Integer;
begin
  inherited;
  if FProfileIndex>=LocalRiderCount then FProfileIndex:=0;
  if FOwnerKey<>RiderDataDir(FProfileIndex)then FreeAndNil(FDetails);
  FOwnerKey:=RiderDataDir(FProfileIndex);
  FreeAndNil(FItems);FItems:=RideHistoryForRider(FProfileIndex).List;
  RideUploadQueueForRider(FProfileIndex).Scan;
  for I:=FItems.Count-1 downto 0 do
    if(FItems.Items[I]is TJSONObject)and(FItems.Objects[I].Get('account','')<>FOwnerKey)then FItems.Delete(I);
  Build;
end;
procedure THistoryPage.ShowResult;
begin
  FOwnerKey:=RiderDataDir(FProfileIndex);FreeAndNil(FDetails);
  if(RideHistoryForRider(FProfileIndex).LastResult<>nil)and
    (RideHistoryForRider(FProfileIndex).LastResult.Get('account','')=FOwnerKey)then
    FDetails:=RideHistoryForRider(FProfileIndex).LastResult.Clone as TJSONObject;
  Build;
end;
procedure THistoryPage.Resize;
begin inherited;if(FContent<>nil)and(Abs(FLastWidth-EffectiveWidth)>1)then Build;end;
procedure THistoryPage.Build;
var S,Y,W:Single;I,J:Integer;Selector:TMenuFlow;Journal,SyncText:String;Queue:TQueueItemArray;O:TJSONObject;B:TMenuButton;L:TCastleLabel;FS:TFormatSettings;
  procedure Text(const Value:String;Size:Single);
  begin L:=TMenuLabel.Create(FOwner);L.Caption:=Value;L.Color:=MenuText;L.FontSize:=Size/S;L.MaxWidth:=W;
    L.Anchor(hpLeft,8);L.Anchor(vpTop,-Y);FContent.InsertFront(L);Y:=Y+Max(38/S,L.EffectiveHeight+16/S);end;
  function Action(const Name,Caption:String;Click:TNotifyEvent):TMenuButton;
  begin Result:=TMenuButton.Create(FOwner);Result.Name:=Name;BindUiText(Result,Caption);Result.FontSize:=17/S;
    Result.Anchor(hpLeft,8);Result.Anchor(vpTop,-Y);Result.OnClick:=Click;FContent.InsertFront(Result);Y:=Y+58/S;end;
begin
  if FScroll.EffectiveWidth<100 then Exit;FLastWidth:=EffectiveWidth;FContent.ClearControls;
  if FOwner<>nil then ApplicationProperties.FreeDelayed(FOwner);FOwner:=TComponent.Create(Self);
  S:=Max(0.65,Min(1,UIScale));W:=FScroll.EffectiveWidth-32/S;Y:=8/S;
  FS:=DefaultFormatSettings;FS.DecimalSeparator:='.';
  Text(UiText('Rider'),18);
  Selector:=TMenuFlow.Create(FOwner);Selector.Width:=W;Selector.Spacing:=8/S;
  Selector.Anchor(hpLeft,8);Selector.Anchor(vpTop,-Y);FContent.InsertFront(Selector);
  for I:=0 to LocalRiderCount-1 do begin
    B:=TMenuButton.Create(FOwner);B.Name:='HistoryRider'+IntToStr(I);B.Tag:=I;
    B.FontSize:=15/S;B.Caption:=Format(UiText('Rider %d'),[I+1])+': '+LocalRider(I).DisplayName;
    B.Caption:=MenuEllipsis(B.Caption,B.Font,W-32/S);
    B.OnClick:=@ClickRider;Selector.InsertFront(B);SelectMenuButton(B,I=FProfileIndex);
    if LocalRiderCount>1 then ApplyRiderMenuButtonPalette(B,I,I=FProfileIndex);
  end;
  Selector.Arrange;Y:=Y+Selector.Height+16/S;
  if FDetails<>nil then begin
    O:=FDetails;Text(O.Get('title',''),25);Text(O.Get('workout',''),20);
    Text(Format(UiText('%s · %.1f km · %.0f m ascent'),[FormatWorkoutDuration(O.Get('seconds',0.0)),O.Get('distance_m',0.0)/1000,O.Get('gain_m',0.0)]),20);
    if O.Get('has_power',False)then begin
      Text(Format(UiText('Average power: %.0f W'),[O.Get('avg_power',0.0)]),20);
      Text(FormatFloat('0.0',O.Get('work_j',0.0)/1000,FS)+' '+UiText('kJ this ride'),20);
      if O.Get('has_ftp',False)then Text('TSS '+FormatFloat('0.0',O.Get('tss',0.0),FS),20);
    end;
    if O.Get('save_error','')<>'' then Text(UiText('Could not save: ')+O.Get('save_error',''),16)
    else Text(UiText('Saved on this computer'),16);
    if not O.Get('complete',False)then Text(UiText('Recovered unfinished ride'),16);
    Journal:=O.Get('journal','');
    if Journal<>''then begin
      SyncText:=UiText('Sync pending');
      if not RiderApi(FProfileIndex).IsAuthorized then SyncText:=UiText('Sign in to upload this ride');
      Queue:=RideUploadQueueForRider(FProfileIndex).Snapshot;
      for J:=0 to High(Queue)do if SameFileName(Queue[J].CsvPath,Journal)then
        case Queue[J].Status of
          usUploading:SyncText:=UiText('Syncing…');usDone:SyncText:=UiText('Synced');
          usFailedQuota,usFailedClient,usFailedServer:SyncText:=UiText('Sync needs attention');
        end;
      if not FileExists(Journal)and FileExists(ChangeFileExt(Journal,'.fit'))then SyncText:=UiText('Synced');
      Text(SyncText,16);
    end;
    if RideHistoryForRider(FProfileIndex).CanResume(O)then begin
      Action('ContinueActivity','Continue saved ride',@ClickContinue);
      Action('FinishSavedActivity','Finish saved ride',@ClickFinishSaved);
    end else if (Journal<>'')and((O.Get('save_error','')<>'')or FileExists(Journal+'.active'))then
      Action('RetrySavedActivity','Finish saved ride',@ClickFinishSaved);
    Action('RepeatActivity','Repeat for everyone',@ClickRepeat);
    if(Journal<>'')and(FileExists(Journal)or FileExists(ChangeFileExt(Journal,'.fit')))then
      Action('ExportActivityFit','Export FIT',@ClickExportFit);
    Action('ExportActivity','Export result',@ClickExport);
    Action('BackToActivities','All rides',@ClickBack);
  end else begin
    Text(UiText('My rides'),28);
    if(FItems=nil)or(FItems.Count=0)then Text(UiText('Your completed rides will appear here'),18)
    else for I:=0 to FItems.Count-1 do begin
      O:=FItems.Objects[I];B:=Action('Activity'+IntToStr(I),O.Get('date','')+'  ·  '+O.Get('title','')+'  ·  '+FormatWorkoutDuration(O.Get('seconds',0.0)),@ClickItem);
      B.Tag:=I;B.AutoSize:=False;B.Width:=W;B.Height:=46/S;B.Caption:=MenuEllipsis(B.Caption,B.Font,W-32/S);
    end;
  end;
  FContent.Width:=W;FContent.Height:=Max(100,Y);FScroll.ScrollArea.Height:=FContent.Height;
end;
procedure THistoryPage.ClickItem(Sender:TObject);
var I:Integer;
begin if not CheckOwner then Exit;I:=TComponent(Sender).Tag;if(I<0)or(FItems=nil)or(I>=FItems.Count)then Exit;
  FreeAndNil(FDetails);FDetails:=FItems.Objects[I].Clone as TJSONObject;Build;end;
procedure THistoryPage.ClickBack(Sender:TObject);
begin FreeAndNil(FDetails);Build;end;
function THistoryPage.HandleBack:Boolean;
begin Result:=FDetails<>nil;if Result then ClickBack(nil);end;
procedure THistoryPage.ClickRepeat(Sender:TObject);
begin if CheckOwner and(FDetails<>nil)then ViewMenu.RepeatActivity(FDetails);end;
procedure THistoryPage.ClickContinue(Sender:TObject);
begin
  if not CheckOwner then Exit;
  try if FDetails<>nil then ViewMenu.ResumeActivity(FDetails,FProfileIndex);
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Continue saved ride')+': '+E.Message);end;
end;
procedure THistoryPage.ClickFinishSaved(Sender:TObject);
begin
  if not CheckOwner then Exit;
  try RideHistoryForRider(FProfileIndex).CompleteSaved(FDetails);RideUploadQueueForRider(FProfileIndex).Scan;FreeAndNil(FDetails);PageShown;
  except on E:Exception do MessageOK(Application.MainWindow,
    UiText('Could not finish saved ride')+': '+E.Message);end;
end;
procedure THistoryPage.ClickExport(Sender:TObject);
var Url,Text:String;F:TFileStream;
begin
  if not CheckOwner or(FDetails=nil)then Exit;Url:='ride-result.json';
  if not Application.MainWindow.FileDialog(UiText('Export result'),Url,False,'JSON|*.json')then Exit;
  Text:=FDetails.FormatJSON;F:=TFileStream.Create(URIToFilenameSafe(Url),fmCreate);
  try if Text<>''then F.WriteBuffer(Text[1],Length(Text));finally F.Free;end;
end;
procedure THistoryPage.ClickExportFit(Sender:TObject);
var Url,Journal,FitPath:String;Records:TSensorSessionRecordArray;Writer:TFitFileWriter;Src,Dst:TFileStream;
begin
  if not CheckOwner or(FDetails=nil)then Exit;Journal:=FDetails.Get('journal','');FitPath:=ChangeFileExt(Journal,'.fit');
  Url:='ride.fit';
  if not Application.MainWindow.FileDialog(UiText('Export FIT'),Url,False,'FIT|*.fit')then Exit;
  try
    Url:=URIToFilenameSafe(Url);
    if Url=''then raise Exception.Create(UiText('Choose a local file'));
    if (Journal<>'')and SameFileName(ExpandFileName(Journal),ExpandFileName(Url))then
      raise Exception.Create(UiText('Choose a different file name'));
    { A retained journal is authoritative: an older cached FIT may predate
      pause / interval export. Synced rides may only retain their FIT. }
    if FileExists(Journal)then begin
      Records:=TSensorLog.LoadSession(Journal);
      Writer:=TFitFileWriter.Create;
      try
        if not Writer.SaveToFile(Records,Url)then raise Exception.Create(Writer.ErrorText);
      finally Writer.Free;end;
    end else if FileExists(FitPath)then begin
      if not SameFileName(ExpandFileName(FitPath),ExpandFileName(Url))then begin
        Src:=TFileStream.Create(FitPath,fmOpenRead or fmShareDenyNone);
        try Dst:=TFileStream.Create(Url,fmCreate);try Dst.CopyFrom(Src,0);finally Dst.Free;end;finally Src.Free;end;
      end;
    end else raise Exception.Create(UiText('The ride file is missing'));
    if Sender is TMenuButton then BindUiText(TMenuButton(Sender),'FIT saved');
  except
    on E:Exception do MessageOK(Application.MainWindow,
      UiText('Could not export FIT')+': '+E.Message);
  end;
end;

end.

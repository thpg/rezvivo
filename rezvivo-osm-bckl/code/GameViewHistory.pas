{ Personal ride list and post-ride summary. Values come from the selected
  rider's journal. An unrecorded attempt exists only in this process. }
unit GameViewHistory;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,fpjson,CastleUIControls,CastleControls,GameMenuTile,
  GameMenuTheme,GameMenuKit,GameMenuRoutes,GameRideSeries;
type
  THistoryPage=class(TMenuEmbeddedPage)
  private
    FProfileIndex:Integer;
    FOwnerKey,FHistorySignature,FFinishId:String;
    FShowingResult:Boolean;
    FHistoryPoll:Single;
    procedure FinishSaved(Sender:TObject);
    procedure ClickDevices(Sender:TObject);
    procedure ClickStart(Sender:TObject);
    procedure SetProfileIndex(Value:Integer);
    procedure ClickRider(Sender:TObject);
    function CheckOwner:Boolean;
  private
    FScroll:TCastleScrollView;
    FContent:TCastleUserInterface;
    FOwner:TComponent;
    FItems:TJSONArray;
    FDetails:TJSONObject;
    FLastWidth,FLastScale:Single;
    FCount:Integer;
    FBuilding:Boolean;
    FSync:String;
    FRoute:TMenuRoute;
    FOutline:TRouteDrawing;
    FChartReader:TRideChartReader;
    FChart:TRideChartWindow;
    FChartPath:string;
    FDisplayed:TRideMetrics;
    FChartY:Single;
    FJumpToCharts:Boolean;
    procedure SelectChart(const Path:string);
    procedure ClickCharts(Sender:TObject);

    function SyncCaption:String;
    procedure ReadOutline(O:TJSONObject);
    procedure ClickMore(Sender:TObject);
    procedure ClickWorkouts(Sender:TObject);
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
uses Math,StrUtils,CastleVectors,CastleColors,CastleWindow,CastleURIUtils,
  CastleApplicationProperties,CastleMessages,UiTranslations,GameMenuSheets,
  GameViewTrainingOnly,GameRiderPalette,GameViewMenu,GameUserData,GameRideHistory,
  WorkoutFile,GameSensorLog,FitFile,RideUploadQueue,VeloSiteAPI,GameRideChartPanel;

procedure THistoryPage.SelectChart(const Path:string);
begin
  if FChartPath=Path then Exit;
  if FChartReader<>nil then begin
    FChartReader.Abandon;
    FChartReader:=nil;
  end;
  FreeAndNil(FChart);
  FChartPath:=Path;
  FJumpToCharts:=False;
  if Path<>'' then FChartReader:=TRideChartReader.Create(Path);
end;

procedure THistoryPage.ClickCharts(Sender:TObject);
begin
  if CheckOwner then FJumpToCharts:=True;
end;


procedure THistoryPage.SetProfileIndex(Value:Integer);
begin
  if(Value<0)or(Value>=LocalRiderCount)then raise ERangeError.Create('Invalid rider');
  if Value=FProfileIndex then Exit;
  FProfileIndex:=Value;FreeAndNil(FDetails);FHistorySignature:='';
  if FContent<>nil then PageShown;
end;
procedure THistoryPage.ClickRider(Sender:TObject);
begin
  ProfileIndex:=TComponent(Sender).Tag;
  if FShowingResult then ShowResult;
end;
function THistoryPage.CheckOwner:Boolean;
begin
  Result:=(FProfileIndex<LocalRiderCount)and(FOwnerKey=RiderDataDir(FProfileIndex));
  if Result and(FDetails<>nil)then Result:=(FDetails.Get('account','')=FOwnerKey)and
    (FDetails.Get('rider_key',LocalRider(FProfileIndex).Key)=LocalRider(FProfileIndex).Key);
  if not Result then begin FreeAndNil(FDetails);PageShown end;
end;
procedure THistoryPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
var Sig:String;I:Integer;Series:TActivitySeries;
begin
  inherited;
  if (FChartReader<>nil) and FChartReader.Finished then begin
    Series:=FChartReader.Take;
    FreeAndNil(FChartReader);
    if Series<>nil then FChart:=TRideChartWindow.Create(Series);
    Build;
  end;
  if (FChart<>nil) and (FChart.Active<>FDisplayed) then Build;
  if FJumpToCharts and (FChartReader=nil) then begin
    FJumpToCharts:=False;
    if FChart<>nil then FScroll.Scroll:=Max(0,FChartY-8);
  end;
  if (FRoute<>nil)and(FDetails<>nil)and FRoute.Poll then Build;
  FHistoryPoll:=FHistoryPoll+SecondsPassed;
  if FHistoryPoll<0.5 then Exit;FHistoryPoll:=0;
  if not CheckOwner then Exit;
  Sig:=IntToStr(LocalRiderCount)+FOwnerKey+UiLanguage;
  for I:=0 to LocalRiderCount-1 do begin
    Sig:=Sig+'|'+LocalRider(I).DisplayName;
    if LocalRiderCount>1 then Sig:=Sig+'|'+RiderPaletteSignature(I);
  end;
  if(Sig<>FHistorySignature)or(FSync<>SyncCaption)then begin FSync:=SyncCaption;FHistorySignature:=Sig;Build end;
end;

constructor THistoryPage.Create(AOwner:TComponent);
var Bg:TCastleRectangleControl;
begin
  inherited;FullSize:=True;Bg:=TCastleRectangleControl.Create(Self);Bg.FullSize:=True;
  Bg.Color:=MenuBackground;InsertBack(Bg);
  FCount:=20;FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;FScroll.ScrollArea.AutoSizeToChildren:=False;InsertFront(FScroll);
  FContent:=TCastleUserInterface.Create(Self);FContent.Anchor(vpTop);FScroll.ScrollArea.InsertFront(FContent);
end;
destructor THistoryPage.Destroy;
begin SelectChart('');FRoute.Free;FItems.Free;FDetails.Free;inherited;end;
procedure THistoryPage.PageShown;
var I:Integer;
begin
  inherited;
  if FProfileIndex>=LocalRiderCount then FProfileIndex:=0;
  if FOwnerKey<>RiderDataDir(FProfileIndex)then begin
    FreeAndNil(FDetails);FShowingResult:=False;FFinishId:='';FCount:=20;FScroll.Scroll:=0;
  end;
  FOwnerKey:=RiderDataDir(FProfileIndex);
  FreeAndNil(FItems);FItems:=RideHistoryForRider(FProfileIndex).List;
  RideUploadQueueForRider(FProfileIndex).Scan;
  for I:=FItems.Count-1 downto 0 do
    if not(FItems.Items[I]is TJSONObject)or(FItems.Objects[I].Get('account','')<>FOwnerKey)or
      (FItems.Objects[I].Get('rider_key',LocalRider(FProfileIndex).Key)<>LocalRider(FProfileIndex).Key)then FItems.Delete(I);
  Build;
end;
procedure THistoryPage.ShowResult;
begin
  SelectChart('');
  FScroll.Scroll:=0;FOwnerKey:=RiderDataDir(FProfileIndex);FreeAndNil(FDetails);FShowingResult:=True;
  if(RideHistoryForRider(FProfileIndex).DisplayResult<>nil)and
    (RideHistoryForRider(FProfileIndex).DisplayResult.Get('account','')=FOwnerKey)and
    (RideHistoryForRider(FProfileIndex).DisplayResult.Get('rider_key','')=LocalRider(FProfileIndex).Key)then
    FDetails:=RideHistoryForRider(FProfileIndex).DisplayResult.Clone as TJSONObject;
  Build;
end;
procedure THistoryPage.Resize;
begin
  inherited;
  if(FContent<>nil)and((Abs(FLastWidth-EffectiveWidth)>1)or(Abs(FLastScale-UIScale)>0.001))then Build;
end;

function ActivityHeading(O:TJSONObject):String;
begin
  if O.Get('world','')=TrainingOnlyWorld then begin
    Result:=O.Get('workout','');
    if Result=''then Result:=UiText('Timer');
  end else Result:=O.Get('title','');
  if Result=''then Result:=UiText('Ride');
end;

function ActivityDate(O:TJSONObject):String;
var S:String;
begin
  S:=O.Get('date','');
  if(UiLanguage='ru')and(Length(S)>=16)and(S[5]='-')and(S[8]='-')then
    Result:=Copy(S,9,2)+'.'+Copy(S,6,2)+'.'+Copy(S,1,4)+UiSeparator+Copy(S,12,5)
  else Result:=S;
end;

function THistoryPage.SyncCaption:String;
var Journal:String;Q:TQueueItemArray;I:Integer;
begin
  Result:='';
  if (FDetails=nil)or FDetails.Get('ui_unrecorded',False)or
    not FDetails.Get('complete',False)or(FDetails.Get('save_error','')<>'')then Exit;
  Journal:=FDetails.Get('journal','');
  if Journal=''then Exit;
  if RideUploadConfirmed(Journal)then Exit(UiText('Synced'));
  if not RiderApi(FProfileIndex).IsAuthorized then Exit(UiText('Sign in to upload this ride'));
  Result:=UiText('Sync pending');
  Q:=RideUploadQueueForRider(FProfileIndex).Snapshot;
  for I:=0 to High(Q)do if SameFileName(Q[I].CsvPath,Journal)then begin
    case Q[I].Status of
      usUploading:Result:=UiText('Syncing…');
      usDone:Result:=UiText('Synced');
      usFailedQuota,usFailedClient,usFailedServer:Result:=UiText('Sync needs attention');
    end;
    Break;
  end;
end;

procedure THistoryPage.ReadOutline(O:TJSONObject);
var Id:string;Kind:TRideMapKind;
begin
  if(O=nil)or O.Get('ui_unrecorded',False)then Exit;
  Id:=O.Get('world','');
  if Id=TrainingOnlyWorld then Exit;
  if Id<>''then Kind:=rmkDream
  else begin Id:=O.Get('route','');Kind:=rmkReal end;
  if Id=''then Exit;
  if (FRoute=nil)or(FRoute.Kind<>Kind)or(FRoute.Id<>Id)then begin
    FreeAndNil(FRoute);
    FRoute:=MenuRouteFor(Kind,Id,False);
  end;
end;

procedure THistoryPage.Build;
var
  W,H,X,Y,MaxW,Pad,ContentWidth,TX,TY,CW,HeadingWidth,RowY,MarginX:Single;
  I,J,Columns,VisibleCount,Row,Cell:Integer;
  Caption,Detail,Title,Journal,Tip,NameText:String;
  A:TMenuAction;O:TJSONObject;B:TMenuButton;L:TMenuLabel;
  Body,Report,Head:TMenuPanel;
  Charts:TRideChartPanel;
  Selector:TMenuFlow;
  Graphic:TMenuGlyph;
  Data:array[0..5]of record Title,Value:String end;
  Compact,NoData,CanResume,HasPower,Timer,ShowMap,Problem:Boolean;
  function Number(const Pattern:String;V:Double):String;
  begin
    Result:=FormatFloat(Pattern,V);
    if UiLanguage='ru'then Result:=StringReplace(Result,'.',',',[]);
  end;
  procedure Metric(const Key,Value:String);
  begin
    Data[VisibleCount].Title:=UiText(Key);Data[VisibleCount].Value:=Value;
    Inc(VisibleCount);
  end;
  procedure Action(const Id,LabelKey:String;Click:TNotifyEvent;Style:TMenuButtonStyle=mbWhite);
  var Caption:String;BtnW:Single;
  begin
    B:=NewButton(Body,Id,'',Click,Style);
    B.FontSize:=IfThen(W<320,13,15);B.Height:=46;
    Caption:=UiText(LabelKey);
    BtnW:=Min(W,Max(124,B.Font.TextWidth(Caption)/Max(UIScale,0.01)+34));
    if W<465 then BtnW:=W;
    if(X>0)and(X+BtnW>W+0.1)then begin X:=0;Y:=Y+56 end;
    Place(B,X,Y,BtnW,46);FitButton(B,Caption);
    X:=X+BtnW+10;
  end;
  procedure Banner(const Text:String;Warning:Boolean);
  var P:TMenuPanel;Mark:TMenuGlyph;
  begin
    if Text=''then Exit;
    P:=NewPanel(Body,12);P.Stroke.W:=0;
    L:=NewText(P,Text,IfThen(W<390,14,15));L.MaxWidth:=Max(40,W-58);
    if Warning then begin
      P.Color:=Vector4(1,0.95,0.865,1);L.Color:=MenuWarning;Mark:=NewSymbol(P,mgInfo,MenuWarning);
    end else begin
      P.Color:=Vector4(0.879,0.959,0.928,1);L.Color:=MenuSuccess;Mark:=NewSymbol(P,mgCheck,MenuSuccess);
    end;
    Place(P,0,Y,W,Max(48,L.EffectiveHeight+26));
    Mark.Width:=19;Mark.Height:=19;AtMiddle(Mark,14);AtMiddle(L,44);
    Y:=Y+P.Height+14;
  end;
begin
  if FBuilding or(FScroll=nil)or(FContent=nil)or(EffectiveWidth<108)then Exit;
  FBuilding:=True;
  try
    FLastWidth:=EffectiveWidth;FLastScale:=UIScale;
    FOutline:=nil;FContent.ClearControls;
    if FOwner<>nil then ApplicationProperties.FreeDelayed(FOwner);
    FOwner:=TComponent.Create(Self);
    MaxW:=Max(1,EffectiveWidth-10);W:=Min(MaxW,988);
    FScroll.ScrollArea.Width:=MaxW;FContent.Width:=MaxW;
    Body:=TMenuPanel.Create(FOwner);Body.Color:=Vector4(0,0,0,0);Body.Stroke:=Vector4(0,0,0,0);
    FContent.InsertFront(Body);
    MarginX:=(MaxW-W)*0.5;Compact:=W<560;
    Pad:=IfThen(W<380,14,IfThen(Compact,18,24));
    ContentWidth:=W-2*Pad;
    Y:=IfThen(EffectiveHeight<465,7,IfThen(Compact,12,24));
    if FShowingResult then Title:=UiText('Ride results')else Title:=UiText('My rides');
    L:=NewText(Body,'',IfThen(Compact,22,32),True);L.CustomFont:=MenuHeading;
    HeadingWidth:=W;
    if (FDetails<>nil)or (FItems=nil)or(FItems.Count=0)then begin
      if FDetails<>nil then
        A:=NewAction(Body,'BackToActivities',mgHistory,UiText('History'),@ClickBack,mbWhite)
      else A:=NewAction(Body,'EmptyHistoryStart',mgHome,UiText('Start'),@ClickStart,mbWhite);
      if W<349 then begin
        A.Define(A.Glyph.Kind,IfThen(FDetails<>nil,UiText('History'),UiText('Start')),alIcon);
        A.Width:=44;
      end else A.Width:=122;
      Place(A,W-A.Width,Y,A.Width,44);HeadingWidth:=W-A.Width-10;
    end;
    FitText(L,Title,HeadingWidth);AtTop(L,0,Y+(44-L.EffectiveHeight)*0.5);
    Y:=Y+IfThen(Compact,56,66);

    if LocalRiderCount>1 then begin
      Selector:=TMenuFlow.Create(Body);Selector.Width:=W;Selector.Spacing:=8;
      AtTop(Selector,0,Y);Body.InsertFront(Selector);
      for I:=0 to LocalRiderCount-1 do begin
        B:=NewButton(Selector,'HistoryRider'+IntToStr(I),'',@ClickRider,mbWhite,I);
        SelectMenuButton(B,I=FProfileIndex);ApplyRiderMenuButtonPalette(B,I,I=FProfileIndex);
        Caption:=Format(UiText('Rider %d'),[I+1]);
        NameText:=EffectiveRiderProfile(I).Nickname;
        if NameText<>''then Caption:=Caption+UiSeparator+NameText;
        B.Width:=Min(W,Min(270,Max(118,B.Font.TextWidth(Caption)/UIScale+28)));
        FitButton(B,Caption);
      end;
      Selector.Arrange;Y:=Y+Selector.Height+14;
    end;

    if FDetails<>nil then begin
      O:=FDetails;
      NoData:=O.Get('ui_unrecorded',False);Timer:=O.Get('world','')=TrainingOnlyWorld;
      Problem:=O.Get('save_error','')<>'';
      CanResume:=not NoData and RideHistoryForRider(FProfileIndex).CanResume(O);
      Journal:=O.Get('journal','');HasPower:=O.Get('has_power',False);
      if not NoData and (Journal<>'') and
         SameFileName(ExtractFileDir(ExpandFileName(Journal)),ExcludeTrailingPathDelimiter(ExpandFileName(RiderSessionDir(FProfileIndex)))) and
         (FileExists(Journal) or FileExists(ChangeFileExt(Journal,'.fit'))) then
        SelectChart(Journal)
      else SelectChart('');
      ReadOutline(O);
      ShowMap:=not NoData and not Timer and (FRoute<>nil)and
        (Length(FRoute.Data.Track)>1)and(W>=496);
      Head:=NewPanel(Body,17);TX:=Pad;TY:=Pad;
      CW:=ContentWidth;if ShowMap then CW:=CW-172;
      if Timer then Graphic:=NewSymbol(Head,mgTraining,MenuAccent)
      else Graphic:=NewSymbol(Head,mgBicycle,MenuAccent);
      Place(Graphic,TX,TY,23,23);
      L:=NewText(Head,'',14,True);L.Color:=MenuAccent;
      if NoData then begin Detail:=UiText('Not recorded');L.Color:=MenuWarning end
      else if CanResume then Detail:=UiText('Unfinished ride')
      else if Timer then Detail:=UiText('Timer')else Detail:=UiText('Ride');
      FitText(L,Detail,CW-32);AtTop(L,TX+32,TY+3);TY:=TY+34;
      L:=NewText(Head,'',IfThen(Compact,18,23),True);L.CustomFont:=MenuHeading;
      L.Caption:=MenuSummary(ActivityHeading(O),L.Font,CW*UIScale,2);
      AtTop(L,TX,TY);TY:=TY+L.EffectiveHeight;
      Detail:=ActivityDate(O);
      if not Timer and(O.Get('workout','')<>'')then Detail:=Detail+UiSeparator+O.Get('workout','');
      if Detail<>''then begin
        L:=NewText(Head,Detail,15);L.Color:=MenuMuted;L.MaxWidth:=CW;
        AtTop(L,TX,TY+9);TY:=TY+9+L.EffectiveHeight;
      end;
      Place(Head,0,Y,W,TY+Pad);
      if ShowMap then begin
        FOutline:=TRouteDrawing.Create(Head);FOutline.Track:=FRoute.Data.Track;
        FOutline.CapturesEvents:=False;Head.InsertFront(FOutline);
        Place(FOutline,W-Pad-154,12,154,Head.Height-24);
      end;
      Y:=Y+Head.Height+14;

      Report:=NewPanel(Body,17);TY:=Pad;
      NameText:=EffectiveRiderProfile(FProfileIndex).Nickname;
      if NameText=''then NameText:=Format(UiText('Rider %d'),[FProfileIndex+1]);
      L:=NewText(Report,'',16,True);FitText(L,NameText,ContentWidth);AtTop(L,Pad,TY);
      TY:=TY+L.EffectiveHeight+16;
      VisibleCount:=0;
      if NoData then Metric('Time',FormatWorkoutDuration(O.Get('ride_time_seconds',0.0)))
      else begin
        Metric('Time',FormatWorkoutDuration(O.Get('seconds',0.0)));
        if not Timer or(O.Get('distance_m',0.0)>0)then begin
          if O.Get('distance_m',0.0)<1000 then Metric('Distance',Format(UiText('%.0f m'),[O.Get('distance_m',0.0)]))
          else Metric('Distance',RouteDistance(O.Get('distance_m',0.0)));
        end;
        if Timer and not HasPower then Metric('Power',UiText('Not measured'));
        if not Timer then Metric('Ascent',Format(UiText('%.0f m'),[O.Get('gain_m',0.0)]));
        if HasPower then begin
          Metric('Average power',Number('0',O.Get('avg_power',0.0))+UiText(' W'));
          Metric('Work',Number('0.0',O.Get('work_j',0.0)/1000)+' '+UiText('kJ'));
          if O.Get('has_ftp',False)then Metric('TSS',Number('0.0',O.Get('tss',0.0)));
        end;
      end;
      Columns:=Max(1,Min(VisibleCount,Floor(ContentWidth/142)));
      if (VisibleCount=6)and(Columns in [4,5])then Columns:=3;
      if (VisibleCount=4)and(Columns=3)then Columns:=2;
      CW:=ContentWidth/Columns;RowY:=TY;
      for J:=0 to VisibleCount-1 do begin
        Row:=J div Columns;Cell:=J mod Columns;
        TX:=Pad+Cell*CW;RowY:=TY+Row*68;
        L:=NewText(Report,'',13);L.Color:=MenuMuted;
        FitText(L,Data[J].Title,CW-6);AtTop(L,TX,RowY);
        L:=NewText(Report,'',IfThen(CW<163,19,23),True);L.CustomFont:=MenuHeading;
        FitText(L,Data[J].Value,CW-6);AtTop(L,TX,RowY+21);
      end;
      Place(Report,0,Y,W,RowY+49+Pad);Y:=Y+Report.Height+14;
      if NoData then
        Banner(UiText('This ride was not added to history. Connect a trainer or power meter to record your next ride.'),True)
      else begin
        if HasPower and(O.Get('power_seconds',O.Get('seconds',0.0))+0.2<O.Get('seconds',0.0))then
          Banner(UiText('Power was recorded for part of the ride. Average power uses measured time.'),True);
        if Problem then Banner(UiText('Could not save: ')+O.Get('save_error',''),True)
        else if not O.Get('complete',False)then Banner(UiText('Recovered unfinished ride'),True)
        else begin
          Tip:=UiText('Saved on this computer');
          FSync:=SyncCaption;
          if FSync<>''then Tip:=Tip+UiSeparator+FSync;
          Banner(Tip,False);
        end;
      end;
      X:=0;
      if NoData then begin
        Action('ResultStart','Back to start',@ClickStart,mbPrimary);
        Action('ResultDevices','Connect devices',@ClickDevices);
      end else begin
        if CanResume then begin
          Action('ContinueActivity','Continue saved ride',@ClickContinue,mbPrimary);
          Action('FinishSavedActivity','Finish saved ride',@ClickFinishSaved,mbDanger);
        end else if(Journal<>'')and(Problem or FileExists(Journal+'.active'))then
          Action('RetrySavedActivity','Finish saved ride',@ClickFinishSaved,mbDanger);
        if LocalRiderCount>1 then Caption:='Repeat for everyone'
        else if CanResume then Caption:='Restart from the beginning'
        else if Timer then Caption:='Repeat workout'else Caption:='Repeat ride';
        if not ViewMenu.SessionUnderneath then begin
          if not CanResume and not Problem then
            Action('RepeatActivity',Caption,@ClickRepeat,mbPrimary)
          else Action('RepeatActivity',Caption,@ClickRepeat);
        end;
        if (FChart<>nil) or (FChartReader<>nil) then Action('ShowCharts','Ride charts',@ClickCharts);
        if(Journal<>'')and(FileExists(Journal)or FileExists(ChangeFileExt(Journal,'.fit')))then
          Action('ExportActivityFit','Export FIT',@ClickExportFit);
        Action('ExportActivity','Export JSON',@ClickExport);
        if FShowingResult then Action('ResultStart','Back to start',@ClickStart);
      end;
      Y:=Y+62;
      FChartY:=Y;
      if FChart<>nil then begin
        FDisplayed:=FChart.Active;
        Charts:=TRideChartPanel.Create(Body);
        Body.InsertFront(Charts);
        Charts.Setup(FChart,FScroll,W);
        Place(Charts,0,Y,W,Charts.Height);
        Y:=Y+Charts.Height+10;
      end else if FChartReader<>nil then
        Banner(UiText('Loading…'),False)
      else if FChartPath<>'' then
        Banner(UiText('No recorded samples'),False);
    end else begin
      SelectChart('');
      FreeAndNil(FRoute);
      if(FItems=nil)or(FItems.Count=0)then begin
        Head:=NewPanel(Body,17);
        Graphic:=NewSymbol(Head,mgHistory,MenuAccent);
        Place(Graphic,Pad,Pad,36,36);
        L:=NewText(Head,UiText('Your completed rides will appear here'),IfThen(Compact,18,23),True);
        L.MaxWidth:=ContentWidth;AtTop(L,Pad,Pad+54);
        TY:=Pad+54+L.EffectiveHeight+12;
        L:=NewText(Head,UiText('Connect a trainer or power meter to save rides. Keyboard rides are not recorded.'),16);
        L.Color:=MenuMuted;L.MaxWidth:=ContentWidth;AtTop(L,Pad,TY);TY:=TY+L.EffectiveHeight+Pad;
        Place(Head,0,Y,W,TY);Y:=Y+Head.Height+14;
        X:=0;Action('HistoryDevices','Connect devices',@ClickDevices,mbPrimary);
        Action('HistoryTimer','Workouts',@ClickWorkouts);Y:=Y+60;
      end else begin
        for I:=0 to Min(FItems.Count,FCount)-1 do begin
          O:=FItems.Objects[I];Title:=ActivityHeading(O);
          Detail:=ActivityDate(O)+UiSeparator+FormatWorkoutDuration(O.Get('seconds',0.0));
          if not Compact and(O.Get('distance_m',0.0)>0)then Detail:=Detail+UiSeparator+RouteDistance(O.Get('distance_m',0.0));
          A:=NewAction(Body,'Activity'+IntToStr(I),mgBicycle,'',@ClickItem,mbWhite,I);
          Place(A,0,Y,W,IfThen(W<310,66,74));A.FontSize:=IfThen(W<310,13,16);
          if not O.Get('complete',False)then begin
            A.Define(mgPlay,Title,alRow,True,UiText('Unfinished ride')+UiSeparator+FormatWorkoutDuration(O.Get('seconds',0.0)),True);
            A.Tint(MenuWarning,Vector4(1,0.95,0.865,1));
          end else begin
            if O.Get('world','')=TrainingOnlyWorld then A.Define(mgTraining,Title,alRow,True,Detail,True)
            else A.Define(mgBicycle,Title,alRow,True,Detail,True);
            A.Tint(MenuAccent,MenuSelected);
          end;
          Y:=Y+A.Height+10;
        end;
        if FItems.Count>FCount then begin X:=0;Action('HistoryMore','Show more',@ClickMore);Y:=Y+58 end;
      end;
    end;
    H:=Y+16;Place(Body,MarginX,0,W,H);
    FContent.Height:=H;FScroll.ScrollArea.Height:=H;
  finally FBuilding:=False end;
end;

procedure THistoryPage.ClickWorkouts(Sender:TObject);
begin ViewMenu.OpenTab('training') end;

procedure THistoryPage.ClickMore(Sender:TObject);
begin Inc(FCount,20);Build end;

procedure THistoryPage.ClickItem(Sender:TObject);
var I:Integer;
begin if not CheckOwner then Exit;I:=TComponent(Sender).Tag;if(I<0)or(FItems=nil)or(I>=FItems.Count)then Exit;
  FShowingResult:=False;FreeAndNil(FDetails);FDetails:=FItems.Objects[I].Clone as TJSONObject;
  FScroll.Scroll:=0;Build;end;
procedure THistoryPage.ClickBack(Sender:TObject);
begin FShowingResult:=False;FreeAndNil(FDetails);FScroll.Scroll:=0;Build;end;
procedure THistoryPage.ClickDevices(Sender:TObject);
begin ViewMenu.OpenRelated('devices')end;
procedure THistoryPage.ClickStart(Sender:TObject);
begin ViewMenu.OpenTab('home')end;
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
  if not CheckOwner or (FDetails=nil)then Exit;
  FFinishId:=FDetails.Get('id','');
  ConfirmMenuAction(Self,Container,UiText('Finish saved ride?'),
    LocalRider(FProfileIndex).DisplayName+UiSeparator+FDetails.Get('title',''),
    UiText('The result will stay in history. This ride cannot be resumed after finishing.'),
    UiText('Finish ride'),@FinishSaved,FProfileIndex);
end;
procedure THistoryPage.FinishSaved(Sender:TObject);
begin
  if not Exists or not CheckOwner or(FDetails=nil)or(TComponent(Sender).Tag<>FProfileIndex)or
    (FFinishId='')or(FDetails.Get('id','')<>FFinishId)then Exit;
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

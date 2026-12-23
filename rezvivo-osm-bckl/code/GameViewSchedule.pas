unit GameViewSchedule;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTile,
  GameMenuTheme,WorkoutFile;
type
  TSchedulePage=class(TMenuEmbeddedPage)
  private
    FScroll:TMenuScrollView;
    FContent:TCastleUserInterface;
    FOwner:TComponent;
    FPlan:TWorkoutFile;
    FKey,FDay,FError,FLanguage:String;
    FRevision:QWord;
    FWidth,FScale:Single;
    FOffset:Integer;
    FPlanKey:String;
    FPlanRevision:QWord;
    FBuilding:Boolean;
    procedure ClickSelect(Sender:TObject);
    procedure ClickWorkouts(Sender:TObject);
    procedure Build;
    procedure ClickEvent(Sender:TObject);
    procedure ClickStart(Sender:TObject);
    procedure ClickConnect(Sender:TObject);
    procedure ClickRefresh(Sender:TObject);
    procedure ClickWeek(Sender:TObject);
    procedure ClickBack(Sender:TObject);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure PageShown;override;
    procedure Resize;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    function HandleBack:Boolean;override;
  end;
procedure StartScheduledWorkout(const Key:String;TrainingOnly:Boolean);
implementation
uses Math,DateUtils,fpjson,GameMenuKit,CastleVectors,CastleApplicationProperties,CastleWindow,CastleMessages,
  GameViewMenu,GameWorkoutSchedule,GameWorkoutPreview,GameUserData,VeloSiteAPI,UiTranslations;
type TScheduleEventButton=class(TMenuAction)
public
  EventKey:String;
end;

procedure StartScheduledWorkout(const Key:String;TrainingOnly:Boolean);
var W:TWorkoutFile;
begin
  W:=nil;
  try
    WorkoutSchedule.Tick;
    W:=WorkoutSchedule.LoadWorkout(WorkoutSchedule.Find(Key));
    if W=nil then begin
      MessageOK(Application.MainWindow,UiText('This calendar entry has no supported timed cycling workout.'));Exit;
    end;
    ViewMenu.StartWorkout(W,EffectiveRiderProfile.FtpW,TrainingOnly);
  except on E:Exception do MessageOK(Application.MainWindow,UiText('Could not start the scheduled workout')+': '+E.Message);end;
  W.Free;
end;
constructor TSchedulePage.Create(AOwner:TComponent);
begin
  inherited;FullSize:=True;
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;
  FScroll.ScrollArea.AutoSizeToChildren:=False;InsertFront(FScroll);
  FContent:=TCastleUserInterface.Create(Self);FContent.Anchor(vpTop);FScroll.ScrollArea.InsertFront(FContent);
end;
destructor TSchedulePage.Destroy;
begin FPlan.Free;inherited;end;
procedure TSchedulePage.PageShown;
begin inherited;WorkoutSchedule.Tick;FDay:=ScheduleDay(Date);Build;end;
procedure TSchedulePage.Resize;
begin inherited;if(FContent<>nil)and((Abs(FWidth-EffectiveWidth)>1)or(Abs(FScale-UIScale)>0.001))then Build;end;
procedure TSchedulePage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if FDay<>ScheduleDay(Date)then begin FDay:=ScheduleDay(Date);FOffset:=0;FKey:='';Build;end;
  if(FRevision<>WorkoutSchedule.Revision)or(FLanguage<>UiLanguage)then Build;
end;
function TSchedulePage.HandleBack:Boolean;
begin Result:=FKey<>'';if Result then begin FKey:='';FError:='';FScroll.Scroll:=0;Build;end;end;
procedure TSchedulePage.ClickBack(Sender:TObject);
begin HandleBack;end;
procedure TSchedulePage.ClickConnect(Sender:TObject);
begin ViewMenu.OpenRelated('connectors')end;
procedure TSchedulePage.ClickWorkouts(Sender:TObject);
begin ViewMenu.OpenTab('training')end;
procedure TSchedulePage.ClickSelect(Sender:TObject);
begin
  if(FPlan<>nil)and(FPlan.ScheduleUserId=WorkoutSchedule.UserId)and
    (WorkoutSchedule.Find(FKey)<>nil)and not ViewMenu.SessionUnderneath then
    ViewMenu.QueueWorkout(FPlan,EffectiveRiderProfile.FtpW);
end;
procedure TSchedulePage.ClickRefresh(Sender:TObject);
begin WorkoutSchedule.Refresh;Build;end;
procedure TSchedulePage.ClickWeek(Sender:TObject);
begin
  if TComponent(Sender).Tag=0 then FOffset:=0 else FOffset:=EnsureRange(FOffset+TComponent(Sender).Tag,-7,28);
  Build;
end;
procedure TSchedulePage.ClickEvent(Sender:TObject);
begin
  FKey:=TScheduleEventButton(Sender).EventKey;FError:='';FScroll.Scroll:=0;Build;
end;
procedure TSchedulePage.ClickStart(Sender:TObject);
begin StartScheduledWorkout(FKey,TComponent(Sender).Tag=1);end;
procedure TSchedulePage.Build;
var W,Y,X,Pad,Inner,TopY,NextY,SlotW:Single;
    L:TCastleLabel;B:TMenuButton;Flow:TMenuFlow;Preview:TWorkoutPreview;
    Panel,Root:TMenuPanel;A:TJSONArray;E:TJSONObject;
    I,J,Count:Integer;Day,Caption,Summary,Note,CacheKey:String;
    Small,Today,Done:Boolean;Entry:TScheduleEventButton;Glyph:TMenuGlyph;
    Nav:TMenuAction;

  procedure Text(const Value:String;Size:Single;Muted:Boolean=False);
  begin
    L:=NewText(Root,Value,Size,Size>=18);L.MaxWidth:=W;
    if Size>=18 then L.CustomFont:=MenuHeading;
    if Muted then L.Color:=MenuMuted;
    AtTop(L,0,Y);Y:=Y+Max(26,L.EffectiveHeight+10);
  end;

  procedure BeginActions;
  begin
    Flow:=TMenuFlow.Create(Root);Flow.WidthFraction:=0;Flow.Width:=W;Flow.Spacing:=9;
    AtTop(Flow,0,Y);Root.InsertFront(Flow);
  end;

  function Action(const Id,LabelText:String;Click:TNotifyEvent):TMenuButton;
  begin
    Result:=TMenuButton.Create(Flow);Result.Name:=Id;
    Result.FontSize:=IfThen(Small,13,15);Result.MinHeight:=44;
    Result.PaddingHorizontal:=IfThen(Small,11,15);
    Result.Style:=mbWhite;Result.AutoIcon:=False;
    BindUiText(Result,LabelText);Result.OnClick:=Click;Flow.InsertFront(Result);
  end;

  procedure EndActions;
  begin Flow.Arrange;Y:=Y+Flow.EffectiveHeight+16 end;

  procedure AddWeekButton(const Id,LabelText:String;Delta:Integer;Mark:TMenuGlyphKind);
  begin
    Nav:=NewAction(Root,Id,Mark,UiText(LabelText),@ClickWeek,mbWhite,Delta);
    Nav.Enabled:=((Delta>=0)or(FOffset>-7))and((Delta<=0)or(FOffset<28));
    Nav.FontSize:=14;
    if (W<530)and(Delta<>0)then begin
      Place(Nav,X,Y,46,46);Nav.Define(Mark,UiText(LabelText),alIcon);
    end else begin
      if W<530 then SlotW:=W-108 else SlotW:=(W-16)/3;
      Place(Nav,X,Y,SlotW,46);
      Nav.Define(Mark,UiText(LabelText),alInline,Delta=0);
    end;
    X:=X+Nav.Width+8;
  end;

begin
  if FBuilding or(FScroll.EffectiveWidth<100)then Exit;
  FBuilding:=True;
  try
    FWidth:=EffectiveWidth;FScale:=UIScale;FRevision:=WorkoutSchedule.Revision;
    FLanguage:=UiLanguage;FDay:=ScheduleDay(Date);
    FContent.ClearControls;
    if FOwner<>nil then ApplicationProperties.FreeDelayed(FOwner);
    FOwner:=TComponent.Create(Self);
    FContent.Width:=Max(1,EffectiveWidth-10);FScroll.ScrollArea.Width:=FContent.Width;
    W:=Min(FContent.Width,990);Small:=W<560;
    Root:=TMenuPanel.Create(FOwner);Root.Color:=Vector4(0,0,0,0);Root.Stroke:=Vector4(0,0,0,0);
    FContent.InsertFront(Root);
    Place(Root,(FContent.Width-W)*0.5,0,W,1);
    Y:=IfThen(Small,12,22);Pad:=IfThen(Small,14,20);Inner:=W-2*Pad;
    E:=WorkoutSchedule.Find(FKey);
    if(FKey<>'')and(E=nil)then begin
      FKey:='';FError:=UiText('This workout was removed or moved. The schedule has been refreshed.');
    end;
    if E<>nil then begin
      Nav:=NewAction(Root,'ScheduleBack',mgBack,UiText('Back to schedule'),@ClickBack,mbWhite);
      Place(Nav,0,Y,Min(W,221),44);Y:=Y+16+44;
      Panel:=NewPanel(Root,16);
      TopY:=Pad;
      Done:=WorkoutSchedule.Completed(E);
      Caption:=E.Get('date','');
      if Done then Caption:=Caption+UiSectionSeparator+UiText('Completed');
      L:=NewText(Panel,Caption,14,True);L.Color:=MenuAccent;AtTop(L,Pad,TopY);
      TopY:=TopY+30;
      L:=NewText(Panel,E.Get('name',''),IfThen(Small,20,25),True);L.CustomFont:=MenuHeading;
      L.MaxWidth:=Inner;AtTop(L,Pad,TopY);TopY:=TopY+L.EffectiveHeight+10;

      { A geometry change must not rewrite this workout on disk. }
      CacheKey:=IntToStr(WorkoutSchedule.UserId)+'|'+FKey;
      if (CacheKey<>FPlanKey)or(FPlanRevision<>FRevision)then begin
        FreeAndNil(FPlan);FPlanKey:=CacheKey;FPlanRevision:=FRevision;
        try FPlan:=WorkoutSchedule.LoadWorkout(E)
        except on Err:Exception do begin FPlanKey:='';FError:=Err.Message end end;
      end;
      if FPlan<>nil then begin
        Summary:=FormatWorkoutDuration(FPlan.TotalDuration)+UiSectionSeparator+'TSS '+FormatFloat('0',FPlan.TSS);
        if EffectiveRiderProfile.FtpW>0 then
          Summary:=Summary+UiSectionSeparator+Format(UiText('Base: %d W'),[Round(EffectiveRiderProfile.FtpW)]);
        L:=NewText(Panel,Summary,15);L.Color:=MenuMuted;L.MaxWidth:=Inner;AtTop(L,Pad,TopY);
        TopY:=TopY+L.EffectiveHeight+12;
        Preview:=TWorkoutPreview.Create(Panel);
        Preview.FtpWatts:=Round(EffectiveRiderProfile.FtpW);Preview.LoadWorkout(FPlan);
        Panel.InsertFront(Preview);Place(Preview,Pad,TopY,Inner,IfThen(Small,115,142));
        TopY:=TopY+Preview.Height;
      end else begin
        L:=NewText(Panel,UiText('This calendar entry has no supported timed cycling workout.'),15);
        L.Color:=MenuMuted;L.MaxWidth:=Inner;AtTop(L,Pad,TopY);TopY:=TopY+L.EffectiveHeight;
      end;
      Place(Panel,0,Y,W,TopY+Pad);Y:=Y+Panel.Height+14;
      if FPlan<>nil then begin
        BeginActions;
        if ViewMenu.SessionUnderneath then B:=Action('ScheduleStartRide','Start intervals',@ClickStart)
        else B:=Action('ScheduleStartRide','Start in 3D',@ClickStart);
        B.Style:=mbPrimary;
        if not ViewMenu.SessionUnderneath then begin
          B:=Action('ScheduleStartOnly','Timer',@ClickStart);B.Tag:=1;
          B.Tooltip:=UiText('Start timer without 3D');
          Action('ScheduleSelect','Select for start',@ClickSelect);
        end;
        EndActions;
      end;
      if E.Get('description','')<>''then Text(E.Get('description',''),15,True);
      if FError<>''then Text(FError,14,True);
    end else begin
      Text(UiText('Training schedule'),IfThen(Small,22,32));
      Text(WorkoutSchedule.Status,14,True);
      if FError<>''then Text(FError,14);
      BeginActions;
      B:=Action('ScheduleRefresh','Sync now',@ClickRefresh);
      B.Enabled:=(WorkoutSchedule.UserId>0)and not WorkoutSchedule.Busy;
      B:=Action('ScheduleConnect','Intervals.icu connection',@ClickConnect);
      if not WorkoutSchedule.Connected then B.Style:=mbPrimary;
      EndActions;
      A:=WorkoutSchedule.Items;
      if WorkoutSchedule.Connected or ((A<>nil)and(A.Count>0))then begin
        X:=0;
        AddWeekButton('SchedulePrevious','Previous week',-7,mgBack);
        AddWeekButton('ScheduleToday','Today',0,mgCalendar);
        AddWeekButton('ScheduleNext','Next week',7,mgNext);
        Y:=Y+58;
        for J:=0 to 6 do begin
          Day:=ScheduleDay(Date+FOffset+J);Today:=Day=FDay;
          Caption:=FormatDateTime('dd.mm.yyyy',Date+FOffset+J);
          if Today then Caption:=UiText('Today')+UiSectionSeparator+Caption;
          Panel:=NewPanel(Root,15);
          if Today then Panel.Stroke:=MenuAccent;
          L:=NewText(Panel,Caption,IfThen(Small,14,16),True);
          if Today then L.Color:=MenuAccent;
          TopY:=IfThen(Small,12,18);AtTop(L,Pad,TopY);
          NextY:=TopY+L.EffectiveHeight+10;
          if Small then begin X:=Pad;SlotW:=Inner;TopY:=NextY end
          else begin X:=245;SlotW:=W-X-Pad;NextY:=TopY end;
          Count:=0;
          if A<>nil then for I:=0 to A.Count-1 do if A.Items[I]is TJSONObject then begin
            E:=A.Objects[I];if E.Get('date','')<>Day then Continue;
            Inc(Count);Note:='';Done:=WorkoutSchedule.Completed(E);
            if E.Get('duration',0)>0 then Note:=FormatWorkoutDuration(E.Get('duration',0));
            if Done then begin
              if Note<>''then Note:=Note+UiSectionSeparator;
              Note:=Note+UiText('Completed');
            end;
            Entry:=TScheduleEventButton.Create(Panel);Entry.EventKey:=WorkoutSchedule.EventKey(E);
            Entry.Name:='ScheduleEvent'+IntToStr(E.Get('id',Int64(0)));
            Entry.Caption:='';Entry.FontSize:=IfThen(Small,14,15);Entry.Style:=mbSecondary;
            Entry.OnClick:=@ClickEvent;Panel.InsertFront(Entry);
            Place(Entry,X,NextY,SlotW,60);
            if Done then begin
              Entry.Tint(MenuSuccess,MenuSelected);
              Entry.Define(mgCheck,E.Get('name',''),alRow,True,Note,True);
            end else begin
              Entry.Tint(MenuAccent,MenuSelected);
              Entry.Define(mgTraining,E.Get('name',''),alRow,True,Note,True);
            end;
            NextY:=NextY+Entry.Height+7;
          end;
          if Count=0 then begin
            L:=NewText(Panel,UiText('No workouts planned'),14);L.Color:=MenuMuted;
            AtTop(L,X,NextY);L.MaxWidth:=SlotW;NextY:=NextY+L.EffectiveHeight+4;
          end else NextY:=NextY-7;
          Place(Panel,0,Y,W,NextY+IfThen(Small,12,18));Y:=Y+Panel.Height+10;
        end;
        Text(UiText('Planned cycling workouts. Changes are made in Intervals.icu.'),14,True);
      end else begin
        Panel:=NewPanel(Root,16);Glyph:=NewSymbol(Panel,mgCalendar,MenuAccent);
        Place(Glyph,Pad,Pad,24,24);
        L:=NewText(Panel,UiText('Planned cycling workouts. Changes are made in Intervals.icu.'),15);
        L.MaxWidth:=Inner-36;AtTop(L,Pad+36,Pad);L.Color:=MenuMuted;
        Place(Panel,0,Y,W,Max(28,L.EffectiveHeight)+2*Pad);Y:=Y+Panel.Height+16;
        Nav:=NewAction(Root,'ScheduleLibrary',mgTraining,UiText('Workouts'),@ClickWorkouts,mbWhite);
        Place(Nav,0,Y,Min(234,W),46);Y:=Y+60;
      end;
    end;
    Root.Height:=Y+14;
    FContent.Height:=Root.Height;FScroll.ScrollArea.Height:=Root.Height;
  finally FBuilding:=False end;
end;
end.

unit GameViewCatalog;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleUIControls,CastleControls,GameMenuTheme,GameMenuKit,
  GameMenuRoutes,GameMenuTile,GameMenuSheets;
const RoutePageSize=12;
type
  TCatalogFilter=(cfAll,cfReal,cfWorlds,cfFavorites,cfMine,cfOffline);
  { Shared by the start page and catalog. Background track reads and offline
    checks can complete after the user has already opened the sheet. }
  TRouteDetailsSheet=class(TMenuSheet)
  private
    FRouteName,FDataLine,FHeightLabel,FDescription,FOffline:TMenuLabel;
    FPath,FAltitude:TRouteDrawing;
    FLaunch,FSelect:TMenuButton;
    FKey:String;
  public
    procedure Build(Card:TMenuRoute;Click:TNotifyEvent=nil);
    procedure RefreshDetails(Card:TMenuRoute);
  end;

  TRouteCard=class(TMenuPanel)
  private
    FCover:TMenuCover;
    FBadge,FGrid:TMenuPanel;
    FPath:TRouteDrawing;
    FType,FName,FCondition,FStats:TMenuLabel;
    FPreview,FSelect:TMenuButton;
    FFavorite,FRide:TMenuAction;
  public
    Item:TMenuRoute;
    procedure Initialize(Index:Integer;Click:TNotifyEvent);
    procedure Arrange(X,Y,W,H:Single;Chosen:Boolean);
  end;

  TCatalogPage=class(TMenuEmbeddedPage)
  private
    FScroll:TMenuScrollView;
    FHeading,FStatus:TMenuLabel;
    FAdd,FExplore:TMenuAction;
    FSearch:TMenuEdit;
    FFilter:TCatalogFilter;
    FFilterButtons:array[TCatalogFilter]of TMenuButton;
    FItems,FFound:TList;
    FCards:array[0..RoutePageSize-1]of TRouteCard;
    FPrevious,FNext:TMenuAction;
    FSection:Integer;
    FGeneration:Cardinal;
    FOwnerKey,FLanguage,FQuery,FSelectedId,FDialogKey:String;
    FSelectedWorld,FWorking,FReflow:Boolean;
    FNextRead:Integer;
    FSheet:TRouteDetailsSheet;
    FDialogItem:TMenuRoute;
    procedure Reset;
    procedure Scan;
    procedure SelectFilter(Sender:TObject);
    procedure Search(Sender:TObject);
    procedure ApplyFilters;
    procedure ClickPage(Sender:TObject);
    procedure ClickAdd(Sender:TObject);
    procedure ClickNewRoute(Sender:TObject);
    procedure ClickExplore(Sender:TObject);
    procedure ClickCard(Sender:TObject);
    procedure ClickDetail(Sender:TObject);
    procedure Choose(Card:TMenuRoute;Start:Boolean);
    procedure OpenDetails(Card:TMenuRoute);
    procedure Pump;
  protected
    procedure Notification(AComponent:TComponent;Operation:TOperation);override;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure PageShown;override;
    procedure PageHidden;override;
    procedure Update(const SecondsPassed:Single;var HandleInput:Boolean);override;
    procedure Resize;override;
    function HandleBack:Boolean;override;
  end;

implementation
uses Math,CastleColors,CastleVectors,CastleURIUtils,UiTranslations,GameViewMenu,GameUserData,
  GameReadyRoutes,GameViewMapEditor,GameFilePicker,GameTravel,AppSettings;

const FilterKeys:array[TCatalogFilter]of String=('All','Real roads','Game worlds','Favorites','Mine','Offline');
      FilterNames:array[TCatalogFilter]of String=('AllRoutes','RealRoads','GameWorlds','FavoriteRoutes','MyRoutes','OfflineRoutes');

procedure TRouteDetailsSheet.Build(Card:TMenuRoute;Click:TNotifyEvent);
begin
  FKey:=Card.Key;
  if Assigned(Click)then begin
    FLaunch:=AddAction('RideThisRoute',UiText('Start ride'),Click,mbPrimary,1);
    FSelect:=AddAction('UseThisRoute',UiText('Select for start'),Click,mbWhite,2);
  end;
  FRouteName:=AddText('',True);FRouteName.Name:='RouteDetailTitle';
  FDataLine:=AddText('');FDataLine.Name:='RouteDetailMetrics';
  FPath:=TRouteDrawing.Create(Self);FPath.WidthFraction:=1;FPath.Height:=136;
  Content.InsertFront(FPath);
  FHeightLabel:=AddText(UiText('Elevation profile'),True);
  FAltitude:=TRouteDrawing.Create(Self);FAltitude.ShowProfile:=True;
  FAltitude.WidthFraction:=1;FAltitude.Height:=68;Content.InsertFront(FAltitude);
  FDescription:=AddText('');
  FOffline:=AddText('');FOffline.Name:='OfflineState';
  if Assigned(Click)then
    if Card.Kind=rmkReal then
      AddAction('InspectRoad',UiText('Map and offline preparation'),Click,mbWhite,3)
    else AddAction('InspectWorld',UiText('3D world preview'),Click,mbWhite,3);
  RefreshDetails(Card);
end;

procedure TRouteDetailsSheet.RefreshDetails(Card:TMenuRoute);
begin
  if (Card=nil)or(Card.Key<>FKey)then begin Dismiss;Exit end;
  FRouteName.Caption:=Card.Caption;FDataLine.Caption:=Card.Metrics;
  FPath.Track:=Card.Data.Track;FPath.Exists:=Length(FPath.Track)>1;
  FHeightLabel.Exists:=FPath.Exists and Card.Data.HasAltitude;
  FAltitude.Track:=Card.Data.Track;FAltitude.Exists:=FHeightLabel.Exists;
  FDescription.Caption:=Card.Data.Description;FDescription.Exists:=FDescription.Caption<>'';
  FOffline.Caption:=Card.Availability;
  if FLaunch<>nil then begin
    FLaunch.Enabled:=FPath.Exists and Card.CanRide;
    FSelect.Enabled:=FLaunch.Enabled;
  end;
  if Container<>nil then begin
    Arrange;
    PreferredHeight:=Max(188,Scroll.Border.Top+Content.Height+22);
    Arrange;
  end;
end;

procedure TRouteCard.Initialize(Index:Integer;Click:TNotifyEvent);
var S:String;
begin
  S:=IntToStr(Index+1);
  Radius:=17;
  FGrid:=NewPanel(Self,14);FGrid.Color:=Vector4(0.876,0.948,0.942,1);FGrid.Stroke.W:=0;
  FPath:=TRouteDrawing.Create(Self);FGrid.InsertFront(FPath);
  FCover:=TMenuCover.Create(Self);FCover.Illustrations:=ViewMenu.Art;FCover.Kind:=ckTile;FCover.Radius:=14;
  InsertFront(FCover);
  FBadge:=NewPanel(Self,8);FBadge.Stroke.W:=0;
  FType:=NewText(FBadge,'',12);AtMiddle(FType,10);
  FName:=NewText(Self,'',17,True);FName.CustomFont:=MenuHeading;
  FCondition:=NewText(Self,'',13);FCondition.Color:=MenuMuted;
  FStats:=NewText(Self,'',14);
  FPreview:=NewButton(Self,'RouteInfo'+S,'',Click,mbGhost,Index*10);
  FPreview.CustomColorFocused:=Vector4(0,0.3,0.34,0.045);
  FPreview.CustomColorPressed:=Vector4(0,0.3,0.34,0.12);
  FFavorite:=NewAction(Self,'RouteFavorite'+S,mgFavorite,'',Click,mbWhite,Index*10+1);
  FSelect:=NewButton(Self,'RouteSelect'+S,'',Click,mbWhite,Index*10+2);
  FRide:=NewAction(Self,'RouteStart'+S,mgPlay,'',Click,mbPrimary,Index*10+3);
  Exists:=False;
end;

procedure TRouteCard.Arrange(X,Y,W,H:Single;Chosen:Boolean);
var T,G,BW,Available:Single;S:String;
begin
  Place(Self,X,Y,W,H);
  G:=EnsureRange(W*0.047,10.0,17.0);
  T:=H-171;
  FCover.Exists:=Item.Kind=rmkDream;FGrid.Exists:=not FCover.Exists;
  if FCover.Exists then begin FCover.WorldId:=Item.ArtId;Place(FCover,1,1,W-2,T)end
  else begin
    Place(FGrid,1,1,W-2,T);
    FPath.Track:=Item.Data.Track;Place(FPath,W*0.12,12,W*0.76,T-24);
  end;
  FType.Caption:=Item.Source;
  Place(FBadge,12,14,Min(W-85,FType.Font.TextWidth(FType.Caption)/Max(0.01,UIScale)+20),28);
  FitText(FType,Item.Source,FBadge.Width-20);
  Place(FFavorite,W-55,10,44,44);
  if Item.Favorite then begin
    FFavorite.CustomTextColor:=MenuAccent;FFavorite.CustomColorNormal:=MenuLime;
    FFavorite.Define(mgFavorite,UiText('Remove from favorites'),alIcon);
  end else begin
    FFavorite.CustomTextColor:=MenuMuted;FFavorite.CustomColorNormal:=MenuSurface;
    FFavorite.Define(mgFavorite,UiText('Add to favorites'),alIcon);
  end;
  Available:=W-2*G;
  FName.FontSize:=IfThen(W<277,15,17);
  FitText(FName,Item.Caption,Available);AtTop(FName,G,T+15);
  S:=Item.Availability;
  if (Item.Kind=rmkReal)and(ReadyRoutes.Version(Item.FileName)>0)then
    S:=S+UiSeparator+'v'+IntToStr(ReadyRoutes.Version(Item.FileName));
  FitText(FCondition,S,Available);AtTop(FCondition,G,T+43);
  if Item.Checked and Item.Offline.Ready then FCondition.Color:=MenuSuccess else FCondition.Color:=MenuMuted;
  FStats.FontSize:=IfThen(W<304,12,13.5);
  FitText(FStats,Item.Metrics,Available);AtTop(FStats,G,T+73);
  Place(FPreview,1,1,W-2,H-69);
  if FName.Caption<>Item.Caption then FPreview.Tooltip:=Item.Caption else FPreview.Tooltip:='';
  BW:=(Available-9)*0.5;
  Place(FSelect,G,H-60,BW,46);Place(FRide,G+BW+9,H-60,BW,46);
  FSelect.Enabled:=Item.CanRide;FRide.Enabled:=Item.CanRide;
  FSelect.FontSize:=IfThen(W<277,13,14);
  FSelect.Style:=mbWhite;
  if Chosen then begin
    FSelect.CustomColorNormal:=MenuSelected;FSelect.CustomTextColor:=MenuAccent;
    FitButton(FSelect,String('✓ ')+UiText('Selected'));
  end else FitButton(FSelect,UiText('Select'));
  FRide.FontSize:=14;FRide.Define(mgPlay,UiText('Ride'),alInline,True);
end;

constructor TCatalogPage.Create(AOwner:TComponent);
var I:Integer;K:TCatalogFilter;P:TCastleUserInterface;
begin
  inherited;FullSize:=True;
  FItems:=TList.Create;FFound:=TList.Create;
  FScroll:=TMenuScrollView.Create(Self);FScroll.FullSize:=True;InsertFront(FScroll);
  P:=FScroll.ScrollArea;P.AutoSizeToChildren:=False;
  FHeading:=NewText(P,'',30,True);FHeading.CustomFont:=MenuHeading;
  FExplore:=NewAction(P,'ExploreMap',mgWorld,'',@ClickExplore,mbSecondary);
  FAdd:=NewAction(P,'AddRoute',mgPlus,'',@ClickAdd,mbWhite);
  for K:=Low(TCatalogFilter)to High(TCatalogFilter)do
    FFilterButtons[K]:=NewButton(P,FilterNames[K],'',@SelectFilter,mbWhite,Ord(K));
  FSearch:=TMenuEdit.Create(P);FSearch.Name:='RouteSearch';FSearch.Text:='';
  FSearch.FontSize:=15;FSearch.OnChange:=@Search;
  BindUiText(FSearch,'Find a route','Placeholder');P.InsertFront(FSearch);
  FStatus:=NewText(P,'',15);FStatus.Color:=MenuMuted;
  for I:=0 to High(FCards)do begin
    FCards[I]:=TRouteCard.Create(Self);
    FCards[I].Initialize(I,@ClickCard);P.InsertFront(FCards[I]);
  end;
  FPrevious:=NewAction(P,'PreviousRoutes',mgBack,'',@ClickPage,mbWhite,-1);
  FNext:=NewAction(P,'NextRoutes',mgNext,'',@ClickPage,mbWhite,1);
end;

procedure TCatalogPage.Reset;
var I:Integer;
begin
  FFound.Clear;FNextRead:=0;FDialogItem:=nil;
  for I:=0 to High(FCards)do begin
    FCards[I].Item:=nil;FCards[I].Exists:=False;
  end;
  for I:=0 to FItems.Count-1 do TObject(FItems[I]).Free;
  FItems.Clear;
end;

destructor TCatalogPage.Destroy;
begin Reset;FreeAndNil(FFound);FreeAndNil(FItems);inherited end;

procedure TCatalogPage.Scan;
var K:TRideMapKind;I,J:Integer;C:TMenuRoute;
begin
  Reset;
  FGeneration:=ReadyRoutes.Generation;FOwnerKey:=RiderDataDir(0);FLanguage:=UiLanguage;
  LastRideMap(K,FSelectedId);FSelectedWorld:=K=rmkDream;
  if not FSelectedWorld then FSelectedId:=ReadyRoutes.ResolveFile(FSelectedId);
  if (Settings.TravelMode<>travelBicycle)or Settings.ExploreBicycle then FSelectedId:='';
  CollectMenuRoutes(FItems,UserRoutesDir);
  J:=-1;
  for I:=0 to FItems.Count-1 do begin
    C:=TMenuRoute(FItems[I]);
    if (C.Id=FSelectedId)and((C.Kind=rmkDream)=FSelectedWorld)then J:=I;
  end;
  if J>0 then FItems.Move(J,0);
  { Keep the first real route next to the first world on mixed lists. }
  for I:=1 to FItems.Count-1 do
    if TMenuRoute(FItems[I]).Kind<>TMenuRoute(FItems[0]).Kind then begin FItems.Move(I,1);Break end;
  FWorking:=FItems.Count>0;
  ApplyFilters;
end;

procedure TCatalogPage.PageShown;
begin inherited;Scan end;

procedure TCatalogPage.PageHidden;
begin
  if FSheet<>nil then begin FSheet.Dismiss;FSheet:=nil end;
  Reset;inherited;
end;

procedure TCatalogPage.Notification(AComponent:TComponent;Operation:TOperation);
begin
  if(Operation=opRemove)and(AComponent=FSheet)then begin FSheet:=nil;FDialogItem:=nil end;
  inherited;
end;

function TCatalogPage.HandleBack:Boolean;
begin
  Result:=True;
  if FSearch.Text<>''then FSearch.Text:=''
  else if FFilter<>cfAll then SelectFilter(FFilterButtons[cfAll])
  else Result:=False;
end;

function LowerText(const Value:String):String;
begin Result:=UTF8Encode(UnicodeLowerCase(UTF8Decode(Trim(Value)))) end;

procedure TCatalogPage.ApplyFilters;
var I:Integer;C:TMenuRoute;
begin
  FFound.Clear;
  for I:=0 to FItems.Count-1 do begin
    C:=TMenuRoute(FItems[I]);
    case FFilter of
      cfReal:if C.Kind<>rmkReal then Continue;
      cfWorlds:if C.Kind<>rmkDream then Continue;
      cfFavorites:if not C.Favorite then Continue;
      cfMine:if (C.Kind<>rmkReal)or(ReadyRoutes.Version(C.FileName)>0)then Continue;
      cfOffline:if not C.Offline.Ready then Continue;
    end;
    if(FQuery<>'')and(Pos(FQuery,LowerText(C.Caption+' '+C.Data.Description))=0)then Continue;
    FFound.Add(C);
  end;
  FSection:=EnsureRange(FSection,0,Max(0,(FFound.Count-1)div RoutePageSize));
  Resize;
end;

procedure TCatalogPage.SelectFilter(Sender:TObject);
begin
  FFilter:=TCatalogFilter(TComponent(Sender).Tag);
  FScroll.Scroll:=0;FSection:=0;FNextRead:=0;FWorking:=True;
  ApplyFilters;
end;

procedure TCatalogPage.Search(Sender:TObject);
begin
  if FNext=nil then Exit;
  FQuery:=LowerText(FSearch.Text);FSection:=0;FNextRead:=0;FWorking:=True;
  FScroll.Scroll:=0;ApplyFilters;
end;

procedure TCatalogPage.ClickPage(Sender:TObject);
begin
  FSection:=FSection+TComponent(Sender).Tag;
  FScroll.Scroll:=0;FNextRead:=0;FWorking:=True;ApplyFilters;
end;

procedure TCatalogPage.ClickAdd(Sender:TObject);
var D:TMenuSheet;
begin
  D:=TMenuSheet.Create(Self);
  D.AddAction('ImportRoute',UiText('Choose FIT or GPX file'),@ClickNewRoute,mbPrimary,0);
  D.AddAction('CreateRoute',UiText('Draw on map'),@ClickNewRoute,mbWhite,1);
  D.AddAction('CloudRoutes',UiText('Route library'),@ClickNewRoute,mbWhite,2);
  D.AddAction('RouteTools',UiText('Real road tools'),@ClickNewRoute,mbWhite,3);
  D.AddAction('WorldTools',UiText('3D world preview'),@ClickNewRoute,mbWhite,4);
  D.Open(Container,UiText('Add a route'));
end;

procedure TCatalogPage.ClickNewRoute(Sender:TObject);
var K:Integer;
begin
  K:=TComponent(Sender).Tag;TMenuSheet(TComponent(Sender).Owner).Dismiss;
  if K<>0 then begin
    Settings.ExploreBicycle:=False;
    if Settings.TravelMode<>travelBicycle then ViewMenu.SelectTravelMode(travelBicycle);
  end;
  case K of
    0:PickGameFile(Self,UiText('Add a route file (FIT or GPX)'),'FIT / GPX|*.fit;*.gpx',@ViewMenu.AcceptFile);
    1:ViewMenu.OpenTab('route-create');
    2:ViewMenu.OpenTab('route-library');
    3:ViewMenu.OpenTab('routes');
    4:ViewMenu.OpenTab('dream');
  end;
end;

procedure TCatalogPage.ClickExplore(Sender:TObject);
begin
  if Settings.TravelMode=travelBicycle then Settings.ExploreBicycle:=True;
  ViewMenu.ClearWorkoutChoice;
  ViewMenu.OpenTab('routes');
end;

procedure TCatalogPage.ClickCard(Sender:TObject);
var TagValue:Integer;C:TMenuRoute;
begin
  if FOwnerKey<>RiderDataDir(0)then begin Scan;Exit end;
  TagValue:=TComponent(Sender).Tag;
  C:=FCards[TagValue div 10].Item;if C=nil then Exit;
  case TagValue mod 10 of
    0:OpenDetails(C);
    1:begin C.Favorite:=not C.Favorite;ApplyFilters end;
    2:Choose(C,False);
    3:Choose(C,True);
  end;
end;

procedure TCatalogPage.Choose(Card:TMenuRoute;Start:Boolean);
begin
  if not Card.CanRide then begin OpenDetails(Card);Exit end;
  if Settings.TravelMode<>travelBicycle then ViewMenu.SelectTravelMode(travelBicycle);
  Settings.ExploreBicycle:=False;
  RememberRideMap(Card.Kind,Card.Id);
  if Start then ViewMenu.QuickRide else ViewMenu.OpenTab('home');
end;

procedure TCatalogPage.OpenDetails(Card:TMenuRoute);
begin
  FSheet:=TRouteDetailsSheet.Create(Self);FSheet.FreeNotification(Self);
  FDialogItem:=Card;Card.Request(True);FWorking:=True;
  FDialogKey:=Card.Key;
  FSheet.Build(Card,@ClickDetail);
  FSheet.Open(Container,UiText('About route'));
end;

procedure TCatalogPage.ClickDetail(Sender:TObject);
var K:Integer;C:TMenuRoute;Path:String;
begin
  K:=TComponent(Sender).Tag;C:=FDialogItem;
  TMenuSheet(TComponent(Sender).Owner).Dismiss;FSheet:=nil;FDialogItem:=nil;
  if(C=nil)or(C.Key<>FDialogKey)or(FOwnerKey<>RiderDataDir(0))then Exit;
  case K of
    1,2:Choose(C,K=1);
    3:if C.Kind=rmkReal then begin Path:=C.FileName;ViewMenu.OpenCloudRoute(Path)end
      else begin
        RememberRideMap(C.Kind,C.Id);ViewMenu.OpenTab('dream');
      end;
  end;
end;

procedure TCatalogPage.Pump;
var I,Count:Integer;C:TMenuRoute;Ready,Changed,OldWorking:Boolean;
  procedure StartRead(Item:TMenuRoute;Check:Boolean);
  begin
    if (Item=nil)or Item.Busy or(Count>=2)then Exit;
    if Item.NeedsRead or(Check and not Item.Checked and Item.CanRide)then begin
      Item.Request(Check);
      if Item.Busy then Inc(Count);
    end;
  end;
begin
  if not FWorking then Exit;
  Count:=0;Changed:=False;OldWorking:=FWorking;
  for I:=0 to FItems.Count-1 do begin
    C:=TMenuRoute(FItems[I]);if not C.Busy then Continue;
    Ready:=C.Poll;
    if C.Busy then Inc(Count);
    if not Ready then Continue;
    if (FFilter=cfOffline)and not C.Checked then StartRead(C,True);
    Changed:=True;
    if (FSheet<>nil)and(FDialogItem=C)then FSheet.RefreshDetails(C);
  end;
  { Prioritise the visible cards. An ordinary visit does not read every
    personal GPX or audit the entire tile cache. Offline is opt-in. }
  for I:=0 to High(FCards)do
    if FCards[I].Exists then StartRead(FCards[I].Item,False);
  while (Count<2)and(FNextRead<FItems.Count)do begin
    C:=TMenuRoute(FItems[FNextRead]);Inc(FNextRead);
    if(FFilter=cfOffline)or(C.Kind=rmkDream)then StartRead(C,FFilter=cfOffline);
  end;
  FWorking:=(Count>0)or(FNextRead<FItems.Count);
  if Changed or(FWorking<>OldWorking)then ApplyFilters;
end;

procedure TCatalogPage.Update(const SecondsPassed:Single;var HandleInput:Boolean);
begin
  inherited;
  if not Exists then Exit;
  if (FOwnerKey<>RiderDataDir(0))or(FLanguage<>UiLanguage)or(FGeneration<>ReadyRoutes.Generation)then begin
    if FSheet<>nil then begin
      if FOwnerKey=RiderDataDir(0)then begin Pump;Exit end;
      FSheet.Dismiss;FSheet:=nil;
    end;
    if FOwnerKey<>RiderDataDir(0)then begin FSearch.Text:='';FFilter:=cfAll end;
    Scan;
  end;
  Pump;
end;

procedure TCatalogPage.Resize;
var W,H,Space,BW,Gap,X,Y,CW,CH,FontSize,RowWidth:Single;
    K:TCatalogFilter;B:TMenuButton;I,J,Count,Cols,Rows:Integer;
    C:TMenuRoute;Small,Narrow,SideSearch:Boolean;
begin
  inherited;
  if FReflow or(FNext=nil)or(EffectiveWidth<=0)or(EffectiveHeight<=0)then Exit;
  FReflow:=True;
  try
    W:=Max(1,EffectiveWidth-9);H:=EffectiveHeight;
    FScroll.ScrollArea.Width:=W;
    Small:=H<425;Narrow:=W<690;
    Gap:=EnsureRange(W*0.015,10.0,20.0);
    Space:=IfThen(Small,8,IfThen(Narrow,14,24));
    Y:=Space;
    FHeading.FontSize:=IfThen(Narrow,24,32);
    FHeading.Caption:=UiText('Routes');AtTop(FHeading,1,Y+IfThen(Narrow,0,5));
    if Narrow then begin
      if not Small then Y:=Y+40;
      FHeading.Exists:=not Small;BW:=(W-8)/2;X:=0;
    end else begin
      FHeading.Exists:=True;BW:=Min((W-225)/2,218);X:=W-2*BW-8;
    end;
    Place(FExplore,X,Y,BW,45);Place(FAdd,X+BW+8,Y,BW,45);
    FExplore.FontSize:=IfThen(BW<192,12,14);FAdd.FontSize:=FExplore.FontSize;
    if BW<192 then begin
      FExplore.Define(mgWorld,UiText('Free ride'));FAdd.Define(mgPlus,UiText('Add'));
    end else begin
      FExplore.Define(mgWorld,UiText('Free exploration'));FAdd.Define(mgPlus,UiText('Add a route'));
    end;
    Y:=Y+45+IfThen(Small,6,IfThen(Narrow,10,19));X:=0;
    FontSize:=IfThen(W<640,12,14);
    SideSearch:=W>=850;
    RowWidth:=W;if SideSearch then RowWidth:=W-206;
    for K:=Low(TCatalogFilter)to High(TCatalogFilter)do begin
      B:=FFilterButtons[K];B.Style:=mbWhite;B.FontSize:=FontSize;
      B.Caption:=UiText(FilterKeys[K]);
      BW:=B.Font.TextWidth(B.Caption)/Max(0.01,UIScale)+IfThen(Narrow,17,24);
      if (X>0)and(X+BW>RowWidth)then begin Y:=Y+49;X:=0 end;
      Place(B,X,Y,BW,43);X:=X+BW+6;
      if K=FFilter then begin
        B.CustomColorNormal:=MenuSelected;B.CustomTextColor:=MenuAccent;
      end;
    end;
    if SideSearch then begin BW:=Min(262,W-X-9);Place(FSearch,W-BW,Y,BW,43) end
    else begin
      if W-X<190 then begin X:=0;Y:=Y+49 end;
      Place(FSearch,X,Y,W-X,43);
    end;
    Y:=Y+43+IfThen(Small,6,Gap);
    Cols:=EnsureRange(Floor((W+Gap)/(270+Gap)),1,4);
    if Cols=1 then CW:=W else CW:=(W-Gap*(Cols-1))/Cols;
    CH:=EnsureRange(CW*0.52+171,277.0,359.0);
    if Narrow or(H<673)then CH:=Min(CH,283);
    Count:=Min(RoutePageSize,Max(0,FFound.Count-FSection*RoutePageSize));
    FStatus.Exists:=(Count=0)or((FFilter=cfOffline)and FWorking);
    if FStatus.Exists then begin
      if FWorking then FStatus.Caption:=UiText('Checking files…')
      else FStatus.Caption:=UiText('No matches. Change filters or add a route.');
      FStatus.MaxWidth:=W;AtTop(FStatus,0,Y);Y:=Y+Max(36,FStatus.EffectiveHeight+9);
    end;
    for I:=0 to High(FCards)do begin
      FCards[I].Exists:=I<Count;
      if I>=Count then begin FCards[I].Item:=nil;Continue end;
      J:=FSection*RoutePageSize+I;C:=TMenuRoute(FFound[J]);FCards[I].Item:=C;
      FCards[I].Arrange((I mod Cols)*(CW+Gap),Y+(I div Cols)*(CH+Gap),CW,CH,
        (C.Id=FSelectedId)and((C.Kind=rmkDream)=FSelectedWorld));
    end;
    Rows:=(Count+Cols-1)div Cols;
    Y:=Y+Rows*(CH+Gap);
    FPrevious.Exists:=FFound.Count>RoutePageSize;FNext.Exists:=FPrevious.Exists;
    if FPrevious.Exists then begin
      FPrevious.Enabled:=FSection>0;
      FNext.Enabled:=(FSection+1)*RoutePageSize<FFound.Count;
      BW:=Min(222,(W-8)*0.5);Place(FPrevious,0,Y,BW,46);Place(FNext,W-BW,Y,BW,46);
      FPrevious.Define(mgBack,UiText('Previous'));FNext.Define(mgNext,UiText('Next'));Y:=Y+54;
    end;
    FScroll.ScrollArea.Height:=Max(H,Y+8);
  finally FReflow:=False end;
end;
end.

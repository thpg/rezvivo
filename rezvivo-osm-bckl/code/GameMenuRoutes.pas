{ Lightweight descriptions for Start and Routes. A card never constructs a
  scene, opens a streaming session or downloads anything. Reuse the game's
  file parsers, departure trimming and disk checks. }
unit GameMenuRoutes;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,CastleVectors,CastleUIControls,GameUserData,
  GameOfflineReadiness,Osm3dMapUtils;

type
  TMenuTrack=array of TVector3;
  TCardData=record
    Name,Description:String;
    Distance,Ascent:Double;
    Closed,Invalid,HasAltitude:Boolean;
    Track:TMenuTrack;
  end;
  TCardReader=class(TThread)
  private
    FFile,FLanguage:String;
    FData:TCardData;
    FRoute:TRouteLatLonArray;
    FWorld,FCheck:Boolean;
    procedure ReadWorld;
    procedure ReadRoad;
  protected
    procedure Execute;override;
  public
    constructor Create(const Path,Language:String;World,Check:Boolean);
  end;
  TMenuRoute=class
  private
    FReader:TCardReader;
    FCheck:TOfflineReadinessTask;
    FChecked,FCheckRequested,FRead:Boolean;
    function GetFavorite:Boolean;
    procedure SetFavorite(Value:Boolean);
  public
    Kind:TRideMapKind;
    Id,FileName,Key:String;
    Data:TCardData;
    Offline:TOfflineReadiness;
    constructor Create(AKind:TRideMapKind;const Value,Path:String);
    destructor Destroy;override;
    function Poll:Boolean;
    function Busy:Boolean;
    function NeedsRead:Boolean;
    procedure Request(CheckStorage:Boolean);
    function Metrics:String;
    function Caption:String;
    function Source:String;
    function Availability:String;
    function ArtId:String;
    function CanRide:Boolean;
    property Favorite:Boolean read GetFavorite write SetFavorite;
    property Loaded:Boolean read FRead;
    property Checked:Boolean read FChecked;
  end;
  TRouteDrawing=class(TCastleUserInterface)
  public
    Track:TMenuTrack;
    ShowProfile:Boolean;
    procedure Render;override;
  end;

function MenuRoutePath(Kind:TRideMapKind;const Id:String):String;
function MenuRouteFor(Kind:TRideMapKind;const Id:String;CheckOffline:Boolean):TMenuRoute;
function CurrentMenuRoute:TMenuRoute;
procedure CollectMenuRoutes(Items:TList;const RouteDirectory:String);
function RouteDistance(Meters:Double):String;
function RouteAscent(Meters:Double):String;

implementation
uses Math,fpjson,jsonparser,CastleURIUtils,CastleColors,CastleRectangles,CastleGLUtils,
  CastleRenderOptions,UiTranslations,GameReadyRoutes,GameMenuTheme,GameRideStart,GameRouteLibraryData,
  FitFile,GpxFile,Osm3dDreamWorld,Osm3dStudioSettings;

const MaxDrawingPoints=256;

function RouteDistance(Meters:Double):String;
begin
  Result:=Format(UiText('%.1f km'),[Meters/1000]);
  if UiLanguage='ru'then Result:=StringReplace(Result,'.',',',[]);
end;
function RouteAscent(Meters:Double):String;
begin Result:=Format(UiText('%.0f m ascent'),[Meters]) end;

constructor TCardReader.Create(const Path,Language:String;World,Check:Boolean);
begin
  inherited Create(True);FFile:=Path;FLanguage:=Language;
  FWorld:=World;FCheck:=Check;Start;
end;

procedure TCardReader.ReadWorld;
var F:TFileStream;J,P:TJSONData;R:TJSONObject;Points,A:TJSONArray;I,N:Integer;
begin
  F:=TFileStream.Create(FFile,fmOpenRead or fmShareDenyNone);
  try J:=GetJSON(F) finally F.Free end;
  try
    if not(J is TJSONObject)then Exit;
    FData.Name:=DreamWorldText(TJSONObject(J),'title',FLanguage,'');
    FData.Description:=DreamWorldText(TJSONObject(J),'description',FLanguage,'');
    P:=TJSONObject(J).Find('route');
    if not(P is TJSONObject)then Exit;
    R:=TJSONObject(P);
    FData.Distance:=R.Get('length_m',0.0);
    FData.Closed:=R.Get('closed',False);
    FData.HasAltitude:=R.Find('ascent_m')<>nil;
    FData.Ascent:=R.Get('ascent_m',0.0);
    P:=R.Find('points');if not(P is TJSONArray)then Exit;
    Points:=TJSONArray(P);N:=Min(MaxDrawingPoints,Points.Count);
    if N<2 then Exit;
    if not FData.HasAltitude then begin
      for I:=1 to Points.Count-1 do
        FData.Ascent:=FData.Ascent+Max(0.0,Points.Arrays[I].Floats[1]-Points.Arrays[I-1].Floats[1]);
      FData.HasAltitude:=True;
    end;
    SetLength(FData.Track,N);
    for I:=0 to N-1 do begin
      A:=Points.Arrays[Round(I*(Points.Count-1.0)/(N-1))];
      FData.Track[I]:=Vector3(A.Floats[0],A.Floats[1],-A.Floats[2]);
    end;
    FData.Invalid:=FData.Distance<=0;
  finally J.Free end;
end;

procedure TCardReader.ReadRoad;
var Fit:TFitFile;Ride:TPreparedRideRoute;I,J,N:Integer;
    Alt,Scale,X,Y:Double;
begin
  Fit:=NewRouteParserForFile(FFile);
  try
    if not Fit.LoadFromFile(FFile)or Terminated or(Length(Fit.RouteLatLon)<2)then Exit;
    Ride:=PrepareRideRoute(Fit);N:=Min(MaxDrawingPoints,Length(Ride.Route));if N<2 then Exit;
    FData.Distance:=TRouteSrc.TotalLengthMeters(Ride.Route);
    FData.HasAltitude:=Length(Fit.RouteAltM)=Length(Fit.RouteLatLon);
    if FData.HasAltitude then
      for I:=Ride.FirstFix+1 to High(Fit.RouteAltM)do
        FData.Ascent:=FData.Ascent+Max(0.0,Fit.RouteAltM[I]-Fit.RouteAltM[I-1]);
    Scale:=Cos(Ride.Route[0].Lat*Pi/180);
    SetLength(FData.Track,N);
    for I:=0 to N-1 do begin
      J:=Round(I*(Length(Ride.Route)-1.0)/(N-1));
      Alt:=0;if FData.HasAltitude then Alt:=Fit.RouteAltM[J+Ride.FirstFix];
      X:=Ride.Route[J].Lon-Ride.Route[0].Lon;
      if Abs(X)>180 then X:=X-360*Sign(X);
      Y:=Ride.Route[J].Lat-Ride.Route[0].Lat;
      FData.Track[I]:=Vector3(X*Scale*111320,Alt,Y*111320);
    end;
    FData.Closed:=(FData.Distance>150)and
      (Sqr(FData.Track[N-1].X)+Sqr(FData.Track[N-1].Z)<Sqr(40.0));
    if FCheck then FRoute:=Ride.Route;
    FData.Invalid:=FData.Distance<=0;
  finally Fit.Free end;
end;

procedure TCardReader.Execute;
begin
  FData.Invalid:=True;
  try
    if FWorld then ReadWorld else ReadRoad;
  except
    on Exception do FData.Invalid:=True;
  end;
end;

constructor TMenuRoute.Create(AKind:TRideMapKind;const Value,Path:String);
var Stable,Hash:String;
begin
  inherited Create;
  Kind:=AKind;Id:=Value;FileName:=Path;
  if Kind=rmkDream then begin Key:='world/'+Value;Data.Name:=Value end
  else begin
    Key:='file/'+Value;
    if ReadyRoutes.Identity(Path,Stable,Hash)then Key:='ready/'+Stable;
    if Path<>''then Data.Name:=ReadyRoutes.Title(Path)else Data.Name:=ReadyRoutes.Title(Value);
  end;
  if not FileExists(Path)then begin FRead:=True;Data.Invalid:=True end;
end;

destructor TMenuRoute.Destroy;
begin
  if FReader<>nil then begin FReader.Terminate;DetachBackgroundThread(FReader) end;
  if FCheck<>nil then FCheck.Abandon;
  inherited;
end;

function TMenuRoute.Busy:Boolean;
begin Result:=(FReader<>nil)or(FCheck<>nil) end;

function TMenuRoute.NeedsRead:Boolean;
begin Result:=not FRead and not Busy end;

procedure TMenuRoute.Request(CheckStorage:Boolean);
begin
  FCheckRequested:=FCheckRequested or CheckStorage;
  if Busy or(FRead and(Data.Invalid or FChecked or not FCheckRequested))then Exit;
  if FRead and(Kind=rmkDream)then begin
    FCheck:=TOfflineReadinessTask.CreateDream(FileName);Exit;
  end;
  FReader:=TCardReader.Create(FileName,UiLanguage,Kind=rmkDream,FCheckRequested);
end;

function TMenuRoute.Poll:Boolean;
var Name:String;
begin
  Result:=False;
  if (FReader<>nil)and FReader.Finished then begin
    Name:=Data.Name;Data:=FReader.FData;
    if Data.Name=''then Data.Name:=Name;
    if (Kind=rmkReal) and not Data.Invalid then
      ReadyRoutes.ApplyCardDetails(FileName,Data.Distance,Data.Ascent,Data.Description);
    Result:=True;FRead:=True;
    if not Data.Invalid and FCheckRequested and(Kind=rmkReal)and(Length(FReader.FRoute)>1)then
      FCheck:=TOfflineReadinessTask.CreateRoute(TStudioSettings.Defaults,FReader.FRoute,FileName);
    FreeAndNil(FReader);
    if FCheckRequested and(FCheck=nil)then Request(True);
  end;
  if FCheck<>nil then begin
    Offline:=FCheck.Snapshot;
    if Offline.Done and FCheck.Finished then begin
      FChecked:=True;FCheck.Abandon;FCheck:=nil;Result:=True;
    end;
  end;
end;

function TMenuRoute.Caption:String;
begin
  Result:=Data.Name;
  if not FRead and(Kind=rmkDream)then Result:=UiText('Game world');
end;

function TMenuRoute.Source:String;
begin
  if Kind=rmkDream then Exit(UiText('Game world'));
  Result:=UiText('Real road');
end;

function TMenuRoute.Metrics:String;
begin
  if not FRead then Exit(UiText('Reading track…'));
  if Data.Invalid then Exit(UiText('Track unavailable'));
  Result:=RouteDistance(Data.Distance);
  if Data.HasAltitude then Result:=Result+UiGroupSeparator+RouteAscent(Data.Ascent);
  if Data.Closed then Result:=Result+UiGroupSeparator+UiText('Loop');
end;

function TMenuRoute.ArtId:String;
begin if Kind=rmkDream then Result:=Id else Result:='' end;

function TMenuRoute.Availability:String;
begin
  if Data.Invalid then Exit(UiText('Track unavailable'));
  if FChecked then begin
    if Offline.Ready then Exit(UiText('Available offline'));
    if Offline.ErrorText<>''then Exit(UiText('Could not verify files'));
    if Kind=rmkDream then Exit(UiText('World files missing'));
    Exit(UiText('May need internet'));
  end;
  if FCheckRequested then Exit(UiText('Checking files…'));
  if Kind=rmkReal then Exit(UiText('Track on device'));
  Result:=UiText('Installed');
end;

function TMenuRoute.CanRide:Boolean;
begin
  Result:=not Data.Invalid and not((Kind=rmkDream)and FChecked and
    (Offline.ErrorText='')and not Offline.Ready);
end;

function TMenuRoute.GetFavorite:Boolean;
var A:TJSONData;I:Integer;
begin
  Result:=False;A:=UserPreferences.Find('favorite_routes');
  if A is TJSONArray then
    for I:=0 to A.Count-1 do if A.Items[I].AsString=Key then Exit(True);
end;

procedure TMenuRoute.SetFavorite(Value:Boolean);
var O:TJSONObject;A:TJSONArray;I:Integer;
begin
  if Favorite=Value then Exit;
  O:=UserPreferences;
  if not(O.Find('favorite_routes')is TJSONArray)then begin
    if O.Find('favorite_routes')<>nil then O.Delete('favorite_routes');
    O.Add('favorite_routes',TJSONArray.Create);
  end;
  A:=O.Arrays['favorite_routes'];
  if Value then A.Add(Key)
  else for I:=A.Count-1 downto 0 do if A.Strings[I]=Key then A.Delete(I);
  SaveUserPreferences;
end;

function MenuRoutePath(Kind:TRideMapKind;const Id:String):String;
var Path:String;L:TStringList;I:Integer;
begin
  if Id=''then Exit('');
  if Kind=rmkReal then Path:=ReadyRoutes.ResolveFile(Id)
  else begin
    Path:='';
    L:=DreamWorldFiles(URIToFilenameSafe('castle-data:/dream-worlds/'));
    try
      for I:=0 to L.Count-1 do if SameText(ExtractFileName(ExtractFileDir(L[I])),Id)then begin
        Path:=L[I];Break;
      end;
    finally L.Free end;
  end;
  Result:=Path;
end;

function MenuRouteFor(Kind:TRideMapKind;const Id:String;CheckOffline:Boolean):TMenuRoute;
begin
  Result:=TMenuRoute.Create(Kind,Id,MenuRoutePath(Kind,Id));
  Result.Request(CheckOffline);
end;

function CurrentMenuRoute:TMenuRoute;
var Kind:TRideMapKind;Id:String;
begin
  LastRideMap(Kind,Id);
  Result:=MenuRouteFor(Kind,Id,True);
end;

procedure CollectMenuRoutes(Items:TList;const RouteDirectory:String);
var L,Files:TStringList;I,J:Integer;Id,Path:String;R:TSearchRec;Card:TMenuRoute;
begin
  L:=DreamWorldFiles(URIToFilenameSafe('castle-data:/dream-worlds/'));
  try
    for I:=0 to L.Count-1 do begin
      Id:=ExtractFileName(ExtractFileDir(L[I]));
      Card:=TMenuRoute.Create(rmkDream,Id,L[I]);
      if Id=DefaultDreamWorldId then Items.Insert(0,Card)else Items.Add(Card);
    end;
    L.Clear;ReadyRoutes.AppendFiles(L);
    J:=Items.Count;
    for I:=0 to L.Count-1 do Items.Insert(J+I,TMenuRoute.Create(rmkReal,L[I],L[I]));
    Files:=TStringList.Create;
    try
      if FindFirst(RouteDirectory+'*',faAnyFile,R)=0 then
        try
          repeat
            if (R.Attr and faDirectory)<>0 then Continue;
            if not(SameText(ExtractFileExt(R.Name),'.fit')or SameText(ExtractFileExt(R.Name),'.gpx'))then Continue;
            Path:=RouteDirectory+R.Name;
            if L.IndexOf(Path)<0 then Files.Add(Path);
          until FindNext(R)<>0;
        finally SysUtils.FindClose(R) end;
      Files.Sort;
      for I:=0 to Files.Count-1 do Items.Add(TMenuRoute.Create(rmkReal,Files[I],Files[I]));
    finally Files.Free end;
  finally L.Free end;
end;

procedure TRouteDrawing.Render;
var R:TFloatRectangle;A:array of TVector2;I,N:Integer;
    MinX,MinY,MaxX,MaxY,X,Y,ScaleX,ScaleY,S:Single;
begin
  N:=Length(Track);if N<2 then Exit;
  S:=UIScale;R:=RenderRect.Grow(-7*S);
  if(R.Width<2)or(R.Height<2)then Exit;
  SetLength(A,N);
  MinX:=MaxSingle;MinY:=MaxSingle;MaxX:=-MaxSingle;MaxY:=-MaxSingle;
  for I:=0 to N-1 do begin
    if ShowProfile then begin
      if I=0 then X:=0 else
        X:=A[I-1].X+Hypot(Track[I].X-Track[I-1].X,Track[I].Z-Track[I-1].Z);
      Y:=Track[I].Y;
    end else begin X:=Track[I].X;Y:=Track[I].Z end;
    A[I]:=Vector2(X,Y);
    MinX:=Min(X,MinX);MinY:=Min(Y,MinY);MaxX:=Max(X,MaxX);MaxY:=Max(Y,MaxY);
  end;
  ScaleX:=R.Width/Max(MaxX-MinX,0.001);ScaleY:=R.Height/Max(MaxY-MinY,1.0);
  if not ShowProfile then begin ScaleX:=Min(ScaleX,ScaleY);ScaleY:=ScaleX end;
  for I:=0 to N-1 do begin
    A[I].X:=R.Left+R.Width*0.5+(A[I].X-(MinX+MaxX)*0.5)*ScaleX;
    A[I].Y:=R.Bottom+R.Height*0.5+(A[I].Y-(MinY+MaxY)*0.5)*ScaleY;
  end;
  DrawPrimitive2D(pmLineStrip,A,MenuAccent,bsSrcAlpha,bdOneMinusSrcAlpha,False,Max(1.7,2.4*S));
  DrawCircleOutline(A[0],4*S,4*S,MenuText,2*S);
  if not ShowProfile and(Hypot(A[0].X-A[N-1].X,A[0].Y-A[N-1].Y)>9*S)then
    DrawCircleOutline(A[N-1],4*S,4*S,MenuError,2*S);
end;
end.

program RideStartTests;
{$mode objfpc}{$H+}
uses {$ifdef MSWINDOWS}Windows, ShellApi,{$endif} SysUtils, Math, FitFile, GpxFile, GameRideStart, Osm3dGeoMath;

procedure Check(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise Exception.Create(Msg);
end;

procedure Track(const Name: string; const X, T: array of Double; Expected: Integer;
  Recover: Boolean = False; Odometer: Boolean = False);
var P: TFitGeoAltArray; I, Start: Integer; Repair: Boolean;
begin
  SetLength(P, Length(X));
  for I := 0 to High(P) do
  begin
    P[I].Lat := 59 + X[I]/111195;
    P[I].Lon := 60;
    if Length(T)>0 then P[I].TimeSec := T[I];
  end;
  if Odometer then for I:=1 to High(P) do
    P[I].DistanceM:=P[I-1].DistanceM+Abs(X[I]-X[I-1]);
  Start := FindRideStart(P,Repair);
  Check(Repair=Recover,Name+': incorrect GPS reacquisition decision');
  Check(FindRideStart(P)=Start,Name+': start decisions diverged');
  Check(Start=Expected, Format('%s: expected %d, got %d',[Name,Expected,Start]));
  Writeln('PASS ',Name,' first=',Start);
end;

procedure ReadRecording(const Path: string);
var F: TFitFile; R: TPreparedRideRoute; P: TFitGeoAltArray; I: Integer;
begin
  F := NewRouteParserForFile(Path);
  try
    Check(F.LoadFromFile(Path),'load '+Path);
    R := PrepareRideRoute(F);
    P := F.ToGeoAltPoints;
    Check((Length(R.Route)=Length(P)-R.FirstFix) and (Length(R.Route)=Length(R.Points)),'parallel arrays');
    for I := 0 to High(R.Points) do
      Check((R.Route[I].Lat=P[I+R.FirstFix].Lat) and (R.Route[I].Lon=P[I+R.FirstFix].Lon) and
        (R.Points[I].SourceIndex=P[I+R.FirstFix].SourceIndex) and
        (R.Points[I].TimeSec=P[I+R.FirstFix].TimeSec) and
        (R.Points[I].AltM=P[I+R.FirstFix].AltM),'geometry and altitude reference alignment');
    if R.FirstFix>0 then
    begin
      if F.RouteStartUTC<>0 then Check(Abs((R.StartUTC-F.RouteStartUTC)*86400-R.Points[0].TimeSec)<0.01,'UTC alignment');
    end else Check(R.StartUTC=F.RouteStartUTC,'unchanged clock');
    if Length(R.Points)>0 then
      Writeln(ExtractFileName(Path),': fixes=',Length(P),' skipped=',R.FirstFix,' kept=',Length(R.Points),
        ' time_s=',(R.Points[0].TimeSec-P[0].TimeSec):0:0,' odometer_m=',(R.Points[0].DistanceM-P[0].DistanceM):0:2,
        ' from_origin_m=',F.RouteLatLon[0].DistanceTo(R.Route[0]):0:2,
        ' recover_departure=',R.RecoverDeparture);
  finally F.Free end;
end;

var I: Integer;
  {$ifdef MSWINDOWS} Args: PPWideChar; ArgCount: LongInt; {$endif}
begin
  {$ifdef MSWINDOWS}
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteFileSystemCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  {$endif}
  Track('slow roll without a pause',[0,0.15,0.3,0.45,0.6,1,3,7,26,80],[0,1,2,3,4,5,7,9,15,30],0);
  Track('sparse but coherent fixes',[0,2,4,6,8,14,35,80],[0,10,20,30,40,60,90,120],0);
  Track('repeated excursions without clock',[0,22,1,21,0.5,-10,-80],[],4);
  Track('clean immediate departure',[0,4,12,30,80],[],0);
  Track('slow clean departure',[0,1,2,3,4,5,6,9,15,33,80],[0,3,6,9,12,15,18,21,25,31,38],0);
  Track('stationary, then ride',[0,0,0,0,5,18,36],[0,5,10,28,29,33,38],3);
  Track('long pause then retrace',[0,10,25,43,41,20,5,1,-3,-35,-81],[0,4,10,20,75,83,88,90,92,104,115],7);
  Track('clean hairpin, no pause',[0,10,25,43,41,20,5,1,-3,-35,-81],[0,4,10,20,21,29,34,36,38,50,61],0);
  Track('wandering without timestamps',[0,8,1,7,0.5,-5,-20,-85],[],4);
  Track('short recording without departure',[0,4,0,5,0],[],0);
  Track('frozen GPS then coherent open departure',[0,0,0,3143,3146,3149,3152,3300],
    [0,400,813,896,897,898,899,930],3);
  Track('paused again after recovering GPS',[0,0,0,3143,3143,3143,3147,3152,3300],
    [0,400,813,896,901,911,912,913,930],5);
  Track('frozen GPS with corroborating return',[0,0,0,3143,3146,3149,3152,3300,3],
    [0,400,813,896,897,898,899,930,1900],2,True);
  Track('one errant fix returns immediately',[0,0,0,3143,2,6,9,15,80],
    [0,400,813,896,897,898,899,901,919],2);
  Track('long but plausible sample interval',[0,0,0,400,404,411,416,420],
    [0,1,80,150,151,152,153,154],2);
  Track('odometer supports sparse segment',[0,0,0,400,404,411,416,420],
    [0,1,80,90,91,92,93,94],2,False,True);
  Track('no clock keeps sparse track',[0,0,0,400,404,411,416,420],[],2);
  Track('later return to start',[0,18,80,25,2,2,45,95],[0,4,20,36,42,83,95,108],0);
  {$ifdef MSWINDOWS}
  Args:=CommandLineToArgvW(GetCommandLineW,@ArgCount);
  try
    for I:=1 to ArgCount-1 do ReadRecording(UTF8Encode(UnicodeString(Args[I])));
  finally LocalFree(HLOCAL(Args)) end;
  {$else}
  for I:=1 to ParamCount do ReadRecording(ParamStr(I));
  {$endif}
end.

{ Shared sensor and recording status. Reading the menu must never start a
  scan, actively poll a trainer or use a stale power reading as a launch gate. }
unit GameRideMenuStatus;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,CastleUIControls;
type
  TMenuSignal=(msNone,msOther,msHeartOnly,msStale,msPower,msSimulation);
  TRideMenuStatus=record
    Signal:TMenuSignal;
    Watts:Integer;
    Trainer,Fresh:Boolean;
  end;
function MenuRiderName(Index:Integer):String;
function RideMenuStatus(Index:Integer=0):TRideMenuStatus;
function DeviceCaption(const Status:TRideMenuStatus;Short:Boolean=False):String;
function RecordingCaption(const Status:TRideMenuStatus;TimerOnly:Boolean):String;
function SessionClock(Index:Integer):String;
procedure AskRideFinish(AOwner:TComponent;AContainer:TCastleContainer;
  Index:Integer;Everyone:Boolean;Callback:TNotifyEvent);

implementation
uses Math,SysUtils,GameDeviceService,GameDeviceTypes,GameDeviceSensor,
  GameActivityAccounting,GameUserData,GameRideHistory,WorkoutFile,UiTranslations,GameMenuSheets;
function MenuRiderName(Index:Integer):String;
begin
  Result:=Trim(EffectiveRiderProfile(Index).Nickname);
  if Result=''then
    if (LocalRiderCount=1)and not RiderApi(Index).IsAuthorized then Result:=UiText('Guest')
    else Result:=Format(UiText('Rider %d'),[Index+1]);
end;

function RideMenuStatus(Index:Integer):TRideMenuStatus;
var D:TGameDeviceService;P:TMeasuredPower;
begin
  Result:=Default(TRideMenuStatus);
  if(DeviceService=nil)or(Index<0)or(Index>=LocalRiderCount)then Exit;
  D:=DeviceService.ForRider(Index);if D=nil then Exit;
  Result.Trainer:=D.HasControlDevice;
  if D.Power<>nil then begin
    P:=MeasuredPower(D.Power.HasData,D.Power.DataAgeSec,D.Power.Instant);
    Result.Fresh:=P.Valid and(D.Power.DataAgeSec<3);
    if Result.Fresh then Result.Watts:=Round(P.Watts);
  end;
  if D.IsSimulationActive then Result.Signal:=msSimulation
  else if Result.Fresh then Result.Signal:=msPower
  else if (D.Power<>nil)or Result.Trainer then Result.Signal:=msStale
  else if D.HasSensor(skHeartRate)and(D.HR.DataAgeSec<3)then Result.Signal:=msHeartOnly
  else if D.HasAnySensor then Result.Signal:=msOther;
end;

function DeviceCaption(const Status:TRideMenuStatus;Short:Boolean):String;
begin
  case Status.Signal of
    msSimulation:if Short then Result:=UiText('Simulation')else Result:=UiText('Devices: simulation');
    msPower:begin
      Result:=IntToStr(Status.Watts)+UiText(' W');
      if not Short then Result:=UiText('Power')+UiSeparator+Result;
    end;
    msHeartOnly:Result:=UiText('Heart rate only');
    msOther:Result:=UiText('No power meter');
    msStale:Result:=UiText('No signal');
    else if Short then Result:=UiText('Sensors')else Result:=UiText('Connect trainer');
  end;
end;

function RecordingCaption(const Status:TRideMenuStatus;TimerOnly:Boolean):String;
begin
  if Status.Signal=msSimulation then Exit(UiText('Data from FIT simulation'));
  if Status.Fresh then begin
    if Status.Trainer then Result:=UiText('Trainer control')else Result:=UiText('Power meter');
    Exit(Result+UiSeparator+UiText('Recording available'));
  end;
  if TimerOnly then Exit(UiText('Timer without measured power'));
  if Status.Signal=msStale then Exit(UiText('Waiting for power · Check devices'));
  {$ifdef ANDROID}
  Result:=UiText('Touch controls · Not recorded');
  {$else}
  Result:=UiText('Keys W and S · Not recorded');
  {$endif}
end;

function SessionClock(Index:Integer):String;
begin Result:=FormatWorkoutDuration(RideHistoryForRider(Index).RideTime) end;

procedure AskRideFinish(AOwner:TComponent;AContainer:TCastleContainer;
  Index:Integer;Everyone:Boolean;Callback:TNotifyEvent);
var Title,Subject,Body,Action:String;
begin
  if(Index<0)or(Index>=LocalRiderCount)then Exit;
  Subject:=MenuRiderName(Index)+UiSeparator+SessionClock(Index);
  Title:=UiText('Finish this ride?');Action:=UiText('Finish ride');
  if Everyone and(LocalRiderCount>1)then begin
    Title:=UiText('Finish for everyone?');Action:=UiText('Finish for everyone');
    Subject:=UiText('All local riders')+UiSeparator+SessionClock(Index);
    Body:=UiText('All active riders on this screen will stop. Their results are kept separately.');
  end else begin
    if not Everyone and(LocalRiderCount>1)then begin
      Action:=UiText('Finish for this rider');
      Body:=UiText('The other riders will continue.')+' ';
    end else Body:='';
    if RideHistoryForRider(Index).HasRecordedTime then
      Body:=Body+UiText('Open results and finish recording.')
    else Body:=Body+UiText('No recorded time yet. Finishing now will not add a ride to history.');
  end;
  ConfirmMenuAction(AOwner,AContainer,Title,Subject,Body,Action,Callback,Index);
end;
end.

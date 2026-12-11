unit GameAudio;
{$mode objfpc}{$H+}
interface
uses Classes,fpjson,CastleSoundEngine,GameAudioOptions,GameAudioCues,
  GameWorkoutPlayer,GamePhysicsCommon,Osm3dSoundscape,CastleVectors,
  GameVehicleAudio,GameVehicleAudioState;
type
  TGameAudio=class(TComponent)
  private
    FLoops:array[TEnvironmentSound]of TCastlePlayingSound;
    FCrickets:TCastlePlayingSound;
    FCricketDuration,FCricketTarget,FCricketLevel:Single;
    FEffects:array[0..4]of TCastleSound;
    FVoices:array[0..9]of TCastlePlayingSound;
    FVoiceGroups:array[0..9]of TAudioOption;
    FVoiceGains:array[0..9]of Single;
    FTargets,FLevels:TEnvironmentMix;
    FLoopDuration:array[TEnvironmentSound]of Single;
    FEffectDuration:array[0..4]of Single;
    FVolumes:TAudioValues;
    FRevision:Cardinal;
    FClock:TWorkoutAudioClock;
    FContacts:array[0..1]of TWheelAudioContact;
    FLastTick,FLastClick:QWord;
    FDuck:Single;
    FMenuOpen,FRiding:Boolean;
    FCounts:array[0..4]of Integer;
    FVehicleAudio:TGameVehicleAudio;
    function LoadSound(const AssetName:string;Stream:Boolean):TCastleSound;
    function SafeDuration(Sound:TCastleSound):Single;
    procedure PlayEffect(Index:Integer;Level:Single=1);
    procedure Update(Sender:TObject);
    function Gain(Group:TAudioOption):Single;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure MenuClick;
    procedure StopRide;
    procedure ResetContacts;
    procedure SetEnvironment(const Mix:TEnvironmentMix;Speed:Single);
    procedure SetVehicles(const Cars:TVehicleAudioFrame;const Listener:TVector3);
    procedure StepRide(State:TPhysicsState;Player:TWorkoutPlayer;Advancing,MenuOpen:Boolean);
    function Diagnostics:TJSONObject;
  end;
var GameSound:TGameAudio;
procedure PlayMenuClick;
implementation
uses SysUtils,Math,SceneDaylight,CastleApplicationProperties,CastleLog,AppSettings;
const
  AmbienceNames:array[TEnvironmentSound]of string=('city','forest','sea','highway','wind');
  EffectNames:array[0..4]of string=('click','countdown','interval-start','wheel-front','wheel-rear');

function TGameAudio.LoadSound(const AssetName:string;Stream:Boolean):TCastleSound;
begin
  Result:=TCastleSound.Create(Self);Result.Stream:=Stream;
  if Stream then Result.Url:='castle-data:/audio/'+AssetName+'.ogg'
  else Result.Url:='castle-data:/audio/'+AssetName+'.wav';
end;

constructor TGameAudio.Create(AOwner:TComponent);
var K:TEnvironmentSound;I:Integer;
begin
  inherited;FClock:=TWorkoutAudioClock.Create;FVolumes:=AudioDefaults;
  FRevision:=High(Cardinal);FLastTick:=GetTickCount64;
  for K:=Low(K)to High(K)do begin
    FLoops[K]:=TCastlePlayingSound.Create(Self);
    { City/highway recordings contained vehicles unrelated to the scene.
      Traffic now comes exclusively from the active vehicle emitters. }
    if not(K in[esCity,esHighway])then begin
      FLoops[K].Sound:=LoadSound(AmbienceNames[K],True);
      FLoopDuration[K]:=SafeDuration(FLoops[K].Sound);
    end;
    FLoops[K].Loop:=True;FLoops[K].Volume:=0;
  end;
  FCrickets:=TCastlePlayingSound.Create(Self);FCrickets.Sound:=LoadSound('crickets',True);
  FCrickets.Loop:=True;FCrickets.Volume:=0;FCricketDuration:=SafeDuration(FCrickets.Sound);
  for I:=0 to High(FEffects)do begin
    FEffects[I]:=LoadSound(EffectNames[I],False);FEffectDuration[I]:=SafeDuration(FEffects[I]);
  end;
  for I:=0 to High(FVoices)do FVoices[I]:=TCastlePlayingSound.Create(Self);
  FVehicleAudio:=TGameVehicleAudio.Create(Self);
  ApplicationProperties.OnUpdate.Add(@Update);
end;

function TGameAudio.SafeDuration(Sound:TCastleSound):Single;
begin
  try Result:=Sound.Duration;
  except on E:Exception do begin
    Result:=-1;WritelnLog('Audio',Sound.Url+': '+E.Message);
  end;end;
end;

destructor TGameAudio.Destroy;
begin
  ApplicationProperties.OnUpdate.Remove(@Update);StopRide;FClock.Free;
  inherited;
end;

function TGameAudio.Gain(Group:TAudioOption):Single;
begin Result:=FVolumes[aoMaster]*FVolumes[Group]/10000;end;

procedure TGameAudio.Update(Sender:TObject);
var NowTick:QWord;Dt,A,AmbienceGain:Single;K:TEnvironmentSound;O:TAudioOption;I:Integer;
  procedure MixLoop(Voice:TCastlePlayingSound;Duration,Target:Single;var Level:Single);
  var Volume:Single;
  begin
    if not FRiding then Target:=0;
    Level:=Level+(Target-Level)*A;Volume:=Level*AmbienceGain;
    Voice.Volume:=Volume;
    if Volume<0.001 then Voice.Stop
    else if not Voice.Playing and(Duration>0)then SoundEngine.Play(Voice);
  end;
begin
  NowTick:=GetTickCount64;Dt:=Min(0.15,(NowTick-FLastTick)*0.001);FLastTick:=NowTick;
  if FRevision<>Settings.AudioRevision then begin
    for O:=Low(O)to High(O)do FVolumes[O]:=Settings.GetAudioOption(Ord(O));
    FRevision:=Settings.AudioRevision;
  end;
  FDuck:=Max(0,FDuck-Dt);A:=1-Exp(-Dt/1.5);
  AmbienceGain:=Gain(aoAmbience);
  if FMenuOpen then AmbienceGain:=AmbienceGain*0.4;
  if FDuck>0 then AmbienceGain:=AmbienceGain*0.45;
  for K:=Low(K)to High(K)do MixLoop(FLoops[K],FLoopDuration[K],FTargets[K],FLevels[K]);
  MixLoop(FCrickets,FCricketDuration,FCricketTarget,FCricketLevel);
  for I:=0 to High(FVoices)do
    if FVoices[I].Playing then FVoices[I].Volume:=FVoiceGains[I]*Gain(FVoiceGroups[I]);
  if FVehicleAudio<>nil then FVehicleAudio.Update(Dt,AmbienceGain,FRiding);
end;

procedure TGameAudio.PlayEffect(Index:Integer;Level:Single);
var I:Integer;Group:TAudioOption;
begin
  if(Index<0)or(Index>High(FEffects))then Exit;
  if Index=0 then Group:=aoMenu else if Index<=2 then Group:=aoWorkout else Group:=aoEffects;
  if FRevision<>Settings.AudioRevision then Update(nil);
  if(Self.Gain(Group)<=0)or(FEffectDuration[Index]<=0)then Exit;
  I:=3;
  if Index<=2 then I:=Index
  else begin
    while(I<High(FVoices))and FVoices[I].Playing do Inc(I);
  end;
  FVoices[I].Stop;FVoices[I].Sound:=FEffects[Index];
  FVoiceGroups[I]:=Group;FVoiceGains[I]:=Level;
  FVoices[I].Volume:=Level*Self.Gain(Group);
  SoundEngine.Play(FVoices[I]);Inc(FCounts[Index]);
  if Index in[1,2]then FDuck:=0.9;
end;

procedure TGameAudio.MenuClick;
var T:QWord;
begin
  T:=GetTickCount64;if T-FLastClick<45 then Exit;FLastClick:=T;PlayEffect(0,0.55);
end;
procedure PlayMenuClick;
begin if GameSound<>nil then GameSound.MenuClick;end;

procedure TGameAudio.ResetContacts;
begin FillChar(FContacts,SizeOf(FContacts),0);FClock.Reset;end;

procedure TGameAudio.StopRide;
var K:TEnvironmentSound;I:Integer;
begin
  FRiding:=False;FTargets:=Default(TEnvironmentMix);FLevels:=FTargets;
  FCricketTarget:=0;FCricketLevel:=0;if FCrickets<>nil then FCrickets.Stop;
  for K:=Low(K)to High(K)do if FLoops[K]<>nil then FLoops[K].Stop;
  for I:=1 to High(FVoices)do if FVoices[I]<>nil then FVoices[I].Stop;
  if FVehicleAudio<>nil then FVehicleAudio.Stop;
  ResetContacts;FDuck:=0;
end;

procedure TGameAudio.SetEnvironment(const Mix:TEnvironmentMix;Speed:Single);
begin
  FTargets:=Mix;
  FTargets[esCity]:=0;
  FTargets[esHighway]:=0;
  NatureLevels(Mix,DaylightHour,FTargets[esForest],FCricketTarget);
  FTargets[esWind]:=(0.16+EnsureRange(Speed/25,0.0,0.35))*(1-0.65*Mix[esForest])*(1-0.45*Mix[esCity]);
end;

procedure TGameAudio.SetVehicles(const Cars:TVehicleAudioFrame;const Listener:TVector3);
begin FVehicleAudio.SetFrame(Cars,Listener) end;

procedure TGameAudio.StepRide(State:TPhysicsState;Player:TWorkoutPlayer;Advancing,MenuOpen:Boolean);
var Cue:TWorkoutAudioCue;Impact,Grade:Single;
begin
  FRiding:=State<>nil;FMenuOpen:=MenuOpen;
  Cue:=FClock.Step(Player,Advancing);
  case Cue of wacCount:PlayEffect(1);wacStart:PlayEffect(2);end;
  if not FRiding or not Advancing then begin FillChar(FContacts,SizeOf(FContacts),0);Exit;end;
  Grade:=Tan(DegToRad(State.CurrentGroundPitch));
  Impact:=WheelAudioImpact(FContacts[0],State.FrontGroundPoint,State.FrontGroundPointValid,State.CurrentSpeed,Grade);
  if Impact>0 then PlayEffect(3,Impact);
  Impact:=WheelAudioImpact(FContacts[1],State.RearGroundPoint,State.RearGroundPointValid,State.CurrentSpeed,Grade);
  if Impact>0 then PlayEffect(4,Impact);
end;

function TGameAudio.Diagnostics:TJSONObject;
var A,B,C,D:TJSONObject;K:TEnvironmentSound;I:Integer;
begin
  Result:=TJSONObject.Create;Result.Add('device_open',SoundEngine.IsContextOpenSuccess);Result.Add('riding',FRiding);
  Result.Add('device_info',SoundEngine.Information);
  Result.Add('vehicles',FVehicleAudio.Diagnostics);
  A:=TJSONObject.Create;B:=TJSONObject.Create;C:=TJSONObject.Create;D:=TJSONObject.Create;
  Result.Add('target',A);Result.Add('volume',B);Result.Add('events',C);Result.Add('duration',D);
  for K:=Low(K)to High(K)do begin
    A.Add(AmbienceNames[K],FTargets[K]);B.Add(AmbienceNames[K],FLoops[K].Volume);
    D.Add(AmbienceNames[K],FLoopDuration[K]);
  end;
  A.Add('crickets',FCricketTarget);B.Add('crickets',FCrickets.Volume);D.Add('crickets',FCricketDuration);
  for I:=0 to High(FCounts)do begin C.Add(EffectNames[I],FCounts[I]);D.Add(EffectNames[I],FEffectDuration[I]);end;
end;
end.

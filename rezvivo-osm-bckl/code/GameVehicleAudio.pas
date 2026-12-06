unit GameVehicleAudio;
{$mode objfpc}{$H+}
interface
uses Classes,CastleVectors,CastleTransform,CastleBehaviors,CastleSoundEngine,
  GameVehicleAudioState,fpjson;
type
  TGameVehicleAudio=class(TComponent)
  private
    type
      TEmitter=record
        Anchor:TCastleTransform;
        Source:TCastleSoundSource;
        Engine,Rolling:TCastlePlayingSoundSource;
        Id:QWord;
      end;
    var
      FState:TVehicleAudioState;
      FEmitters:array[0..VehicleAudioVoiceCount-1]of TEmitter;
      FSounds:array[TVehicleSoundKind]of TCastleSound;
      FDurations:array[TVehicleSoundKind]of Single;
      FRolling:TCastleSound;
      FRollingDuration:Single;
      FFrame:TVehicleAudioFrame;
      FListener:TVector3;
      FFrameAge:Single;
      FDurationsPending:Boolean;
      FDurationRetry:Single;
      function LoadSound(const AssetName:string;ReferenceDistance,MaxDistance:Single;
        out Duration:Single):TCastleSound;
      procedure RefreshDurations(Dt:Single);
      procedure PlayLayer(Voice:TCastlePlayingSoundSource;Source:TCastleSoundSource;
        Sound:TCastleSound;Duration,Volume,Pitch:Single;Seed:LongWord);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure SetFrame(const Cars:TVehicleAudioFrame;const Listener:TVector3);
    procedure Update(Dt,Gain:Single;Riding:Boolean);
    procedure Stop;
    function Diagnostics:TJSONObject;
  end;
implementation
uses SysUtils,Math,CastleLog;

constructor TGameVehicleAudio.Create(AOwner:TComponent);
var K:TVehicleSoundKind;I:Integer;P:TVehicleSoundProfile;
begin
  inherited;FState:=TVehicleAudioState.Create;
  for K:=Low(K)to High(K)do begin
    P:=VehicleSoundProfile(K);FSounds[K]:=LoadSound(P.Asset,P.ReferenceDistance,P.Range,FDurations[K]);
  end;
  FRolling:=LoadSound('tyres',6,180,FRollingDuration);
  for I:=0 to High(FEmitters)do with FEmitters[I]do begin
    { Audio-only anchors are deliberately outside the render/physics tree.
      Positions and the behavior update are supplied once per audio frame. }
    Anchor:=TCastleTransform.Create(Self);
    Source:=TCastleSoundSource.Create(Self);Source.Spatial:=True;Anchor.AddBehavior(Source);
    Engine:=TCastlePlayingSoundSource.Create(Self);Engine.Loop:=True;
    Rolling:=TCastlePlayingSoundSource.Create(Self);Rolling.Loop:=True;
  end;
end;

function TGameVehicleAudio.LoadSound(const AssetName:string;ReferenceDistance,MaxDistance:Single;
  out Duration:Single):TCastleSound;
begin
  Result:=TCastleSound.Create(Self);Result.Stream:=False;
  Result.ReferenceDistance:=ReferenceDistance;Result.MaxDistance:=MaxDistance;
  Result.Priority:=0.35;Duration:=0;
  try
    Result.Url:='castle-data:/audio/vehicles/'+AssetName+'.wav';Duration:=Result.Duration;
  except on E:Exception do WritelnLog('Vehicle audio',AssetName+': '+E.Message);end;
  if Duration<=0 then FDurationsPending:=True;
end;

procedure TGameVehicleAudio.RefreshDurations(Dt:Single);
var K:TVehicleSoundKind;
begin
  if not FDurationsPending then Exit;
  FDurationRetry:=FDurationRetry-Dt;
  if FDurationRetry>0 then Exit;
  FDurationRetry:=1;
  if not SoundEngine.IsContextOpenSuccess then Exit;
  { CGE restores the existing buffers when the audio context is reopened.
    Duration was -1 if the context was unavailable at construction. Reading
    it does not reload the file; never reopen the shared engine here. }
  FDurationsPending:=False;
  for K:=Low(K)to High(K)do begin
    if FDurations[K]<=0 then FDurations[K]:=FSounds[K].Duration;
    if FDurations[K]<=0 then FDurationsPending:=True;
  end;
  if FRollingDuration<=0 then FRollingDuration:=FRolling.Duration;
  if FRollingDuration<=0 then FDurationsPending:=True;
end;

destructor TGameVehicleAudio.Destroy;
begin Stop;FState.Free;inherited end;

procedure TGameVehicleAudio.SetFrame(const Cars:TVehicleAudioFrame;const Listener:TVector3);
begin
  if not VehicleSoundFinitePosition(Listener)then begin Stop;Exit end;
  FFrame:=Cars;FListener:=Listener;FFrameAge:=0;
end;

procedure TGameVehicleAudio.PlayLayer(Voice:TCastlePlayingSoundSource;Source:TCastleSoundSource;
  Sound:TCastleSound;Duration,Volume,Pitch:Single;Seed:LongWord);
var RemoveMe:TRemoveType;
begin
  Voice.Volume:=Volume;
  if(Volume<0.0001)or(Duration<=0)then begin Voice.Stop;Exit end;
  Voice.Pitch:=Pitch;
  if not Voice.Playing then begin
    Voice.Sound:=Sound;Voice.InitialOffset:=Duration*((Seed mod 997)/997);
    Source.Play(Voice);
    { A reused voice starts at the new car, without a one-frame Doppler
      impulse from its previous owner's position. }
    RemoveMe:=rtNone;Source.Update(0,RemoveMe);
  end;
end;

procedure TGameVehicleAudio.Update(Dt,Gain:Single;Riding:Boolean);
var I:Integer;V:TVehicleAudioVoice;RemoveMe:TRemoveType;
begin
  if not Riding then begin Stop;Exit end;
  if IsNan(Dt)or IsInfinite(Dt)then Dt:=0;
  Dt:=EnsureRange(Dt,0.0,0.15);
  if IsNan(Gain)or IsInfinite(Gain)then Gain:=0;
  Gain:=EnsureRange(Gain,0.0,1.0);
  RefreshDurations(Dt);
  FFrameAge:=FFrameAge+Dt;
  if FFrameAge>0.5 then FFrame:=Default(TVehicleAudioFrame);
  FState.Update(FFrame,FListener,Dt);
  for I:=0 to High(FEmitters)do begin
    V:=FState.Voices[I];
    with FEmitters[I]do begin
      if Id<>V.Id then begin Engine.Stop;Rolling.Stop;Id:=V.Id end;
      if Id=0 then Continue;
      Anchor.Translation:=V.Position;
      PlayLayer(Engine,Source,FSounds[V.Kind],FDurations[V.Kind],V.EngineGain*Gain,V.Pitch,V.Seed);
      PlayLayer(Rolling,Source,FRolling,FRollingDuration,V.RollingGain*Gain,
        EnsureRange(0.80+V.Speed*0.016,0.8,1.45),V.Seed xor $9317);
      RemoveMe:=rtNone;Source.Update(Dt,RemoveMe);
    end;
  end;
end;

procedure TGameVehicleAudio.Stop;
var I:Integer;
begin
  FFrame:=Default(TVehicleAudioFrame);FFrameAge:=0;
  if FState<>nil then FState.Clear;
  for I:=0 to High(FEmitters)do with FEmitters[I]do begin
    if Engine<>nil then Engine.Stop;if Rolling<>nil then Rolling.Stop;Id:=0;
  end;
end;

function TGameVehicleAudio.Diagnostics:TJSONObject;
var I,Playing:Integer;Rows:TJSONArray;Row,D:TJSONObject;V:TVehicleAudioVoice;K:TVehicleSoundKind;
begin
  Result:=TJSONObject.Create;Rows:=TJSONArray.Create;D:=TJSONObject.Create;Playing:=0;
  Result.Add('voice_budget',VehicleAudioVoiceCount);Result.Add('frame_age',FFrameAge);
  Result.Add('listener_x',FListener.X);Result.Add('listener_y',FListener.Y);Result.Add('listener_z',FListener.Z);
  Result.Add('voices',Rows);Result.Add('duration',D);
  for K:=Low(K)to High(K)do D.Add(VehicleSoundProfile(K).Asset,FDurations[K]);
  D.Add('tyres',FRollingDuration);
  for I:=0 to High(FEmitters)do begin
    V:=FState.Voices[I];if V.Id=0 then Continue;
    Row:=TJSONObject.Create;Rows.Add(Row);Row.Add('id',Int64(V.Id));Row.Add('model',V.ModelId);
    Row.Add('asset',VehicleSoundProfile(V.Kind).Asset);Row.Add('selected',V.Selected);
    Row.Add('x',V.Position.X);Row.Add('y',V.Position.Y);Row.Add('z',V.Position.Z);
    Row.Add('distance',V.Distance);Row.Add('speed',V.Speed);Row.Add('gear',V.Gear);
    Row.Add('pitch',V.Pitch);Row.Add('engine_gain',FEmitters[I].Engine.Volume);
    Row.Add('rolling_gain',FEmitters[I].Rolling.Volume);
    Row.Add('engine_playing',FEmitters[I].Engine.Playing);Row.Add('rolling_playing',FEmitters[I].Rolling.Playing);
    if FEmitters[I].Engine.InternalSource<>nil then begin
      Row.Add('engine_spatial',FEmitters[I].Engine.InternalSource.Spatial);
      Row.Add('source_x',FEmitters[I].Engine.InternalSource.Position.X);
      Row.Add('source_y',FEmitters[I].Engine.InternalSource.Position.Y);
      Row.Add('source_z',FEmitters[I].Engine.InternalSource.Position.Z);
    end;
    if FEmitters[I].Engine.Playing then Inc(Playing);
    if FEmitters[I].Rolling.Playing then Inc(Playing);
  end;
  Result.Add('playing_sources',Playing);
end;
end.

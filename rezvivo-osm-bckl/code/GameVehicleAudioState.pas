unit GameVehicleAudioState;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
const
  VehicleAudioInputCount=24;
  VehicleAudioVoiceCount=6;
type
  TVehicleSoundKind=(vskSmall,vskPassenger,vskSport,vskUtility,vskBus,vskTruck);
  TVehicleSoundProfile=record
    Asset:string;
    Pitch,EngineLevel,RollingLevel,ReferenceDistance,Range,GearSpan:Single;
  end;
  TVehicleAudioItem=record
    { A spawn identity, never the reusable visual/lane slot. Zero is inactive. }
    Id:QWord;
    ModelId:Integer;
    Seed:LongWord;
    Position:TVector3;
    Speed:Single;
  end;
  TVehicleAudioFrame=array[0..VehicleAudioInputCount-1]of TVehicleAudioItem;
  TVehicleAudioVoice=record
    Id:QWord;
    ModelId:Integer;
    Seed:LongWord;
    Kind:TVehicleSoundKind;
    Position:TVector3;
    Speed,Acceleration,Pitch,EngineGain,RollingGain,Fade,Distance,ShiftWait:Single;
    Gear:Integer;
    Selected:Boolean;
  end;
  TVehicleAudioVoices=array[0..VehicleAudioVoiceCount-1]of TVehicleAudioVoice;
  TVehicleAudioState=class
  private
    FVoices:TVehicleAudioVoices;
    procedure Advance(var Voice:TVehicleAudioVoice;const Item:TVehicleAudioItem;
      Distance,Dt:Single;Fresh:Boolean);
  public
    procedure Clear;
    procedure Update(const Cars:TVehicleAudioFrame;const Listener:TVector3;Dt:Single);
    property Voices:TVehicleAudioVoices read FVoices;
  end;
function VehicleSoundKind(ModelId:Integer):TVehicleSoundKind;
function VehicleSoundProfile(Kind:TVehicleSoundKind):TVehicleSoundProfile;
function VehicleSoundModelPitch(ModelId:Integer):Single;
function VehicleSoundDistanceFade(Distance,Range:Single):Single;
function VehicleSoundEstimatedGain(Distance:Single;const Profile:TVehicleSoundProfile):Single;
function VehicleSoundFinitePosition(const Position:TVector3):Boolean;
implementation
uses Math;
const
  Profiles:array[TVehicleSoundKind]of TVehicleSoundProfile=(
    (Asset:'engine-small';Pitch:1.05;EngineLevel:0.42;RollingLevel:0.28;ReferenceDistance:5;Range:110;GearSpan:7),
    (Asset:'engine-car';Pitch:1.00;EngineLevel:0.46;RollingLevel:0.32;ReferenceDistance:6;Range:125;GearSpan:8),
    (Asset:'engine-sport';Pitch:0.94;EngineLevel:0.56;RollingLevel:0.34;ReferenceDistance:7;Range:145;GearSpan:10),
    (Asset:'engine-utility';Pitch:0.94;EngineLevel:0.52;RollingLevel:0.36;ReferenceDistance:7;Range:140;GearSpan:7),
    (Asset:'engine-bus';Pitch:0.94;EngineLevel:0.60;RollingLevel:0.42;ReferenceDistance:9;Range:180;GearSpan:6),
    (Asset:'engine-truck';Pitch:0.88;EngineLevel:0.64;RollingLevel:0.44;ReferenceDistance:9;Range:180;GearSpan:5.5));
  ModelPitch:array[0..19]of Single=(1.04,1.03,1.08,0.97,0.94,0.92,1.0,1.0,0.96,0.98,
    1.0,1.04,0.99,0.88,1.02,0.95,1.05,1.07,0.90,1.02);

function VehicleSoundKind(ModelId:Integer):TVehicleSoundKind;
begin
  case ModelId of
    0,2:Result:=vskSmall;
    7:Result:=vskSport;
    3,4,5,8,11,17:Result:=vskUtility;
    10,16:Result:=vskBus;
    13,14,15,18:Result:=vskTruck;
    else Result:=vskPassenger;
  end;
end;

function VehicleSoundProfile(Kind:TVehicleSoundKind):TVehicleSoundProfile;
begin Result:=Profiles[Kind] end;

function VehicleSoundModelPitch(ModelId:Integer):Single;
begin
  if(ModelId>=Low(ModelPitch))and(ModelId<=High(ModelPitch))then Result:=ModelPitch[ModelId]
  else Result:=1;
end;

function VehicleSoundFinitePosition(const Position:TVector3):Boolean;
begin
  Result:=not(IsNan(Position.X)or IsInfinite(Position.X)or
    IsNan(Position.Y)or IsInfinite(Position.Y)or IsNan(Position.Z)or IsInfinite(Position.Z));
end;

function VehicleSoundDistanceFade(Distance,Range:Single):Single;
var X:Single;
begin
  X:=EnsureRange((Distance-Range*0.65)/Max(1,Range*0.35),0.0,1.0);
  Result:=1-X*X*(3-2*X);
end;

function VehicleSoundEstimatedGain(Distance:Single;const Profile:TVehicleSoundProfile):Single;
begin
  { Ranking only. Actual inverse-distance attenuation belongs to the audio
    backend, not another multiplication into the playing source volume. }
  Result:=Profile.EngineLevel*Profile.ReferenceDistance/Max(Profile.ReferenceDistance,Distance)*
    VehicleSoundDistanceFade(Distance,Profile.Range);
end;

procedure TVehicleAudioState.Clear;
begin FVoices:=Default(TVehicleAudioVoices) end;

procedure TVehicleAudioState.Advance(var Voice:TVehicleAudioVoice;const Item:TVehicleAudioItem;
  Distance,Dt:Single;Fresh:Boolean);
var P:TVehicleSoundProfile;Speed,Acceleration,Load,Rpm,TargetPitch,A,Fade:Single;
begin
  P:=VehicleSoundProfile(VehicleSoundKind(Item.ModelId));Speed:=Max(0,Item.Speed);
  if Fresh then begin
    Voice:=Default(TVehicleAudioVoice);Voice.Id:=Item.Id;Voice.Seed:=Item.Seed;
    Voice.ModelId:=Item.ModelId;Voice.Kind:=VehicleSoundKind(Item.ModelId);
    Voice.Speed:=Speed;Voice.Gear:=EnsureRange(1+Trunc(Speed/P.GearSpan),1,6);
  end;
  Voice.Selected:=True;Voice.Position:=Item.Position;Voice.Distance:=Distance;
  Acceleration:=0;if Dt>0.0001 then Acceleration:=EnsureRange((Speed-Voice.Speed)/Dt,-5.0,3.0);
  A:=1-Exp(-Dt/0.30);Voice.Acceleration:=Voice.Acceleration+(Acceleration-Voice.Acceleration)*A;
  Voice.Speed:=Speed;Voice.ShiftWait:=Max(0,Voice.ShiftWait-Dt);
  { Audio gearing has hysteresis: cruising near a threshold cannot hunt
    between two engine pitches. It never feeds back into vehicle physics. }
  if Voice.ShiftWait=0 then begin
    if(Voice.Gear<6)and(Speed>Voice.Gear*P.GearSpan+1.5)then begin Inc(Voice.Gear);Voice.ShiftWait:=0.7 end
    else if(Voice.Gear>1)and(Speed<(Voice.Gear-1)*P.GearSpan-1.5)then begin Dec(Voice.Gear);Voice.ShiftWait:=0.7 end;
  end;
  if Speed<0.3 then Voice.Gear:=1;
  Rpm:=EnsureRange((Speed-(Voice.Gear-1)*P.GearSpan)/P.GearSpan,0.0,1.3);
  Load:=EnsureRange(0.20+Speed*0.012+Voice.Acceleration*0.16,0.12,1.0);
  TargetPitch:=P.Pitch*VehicleSoundModelPitch(Item.ModelId)*
    (0.97+(Item.Seed mod 601)*0.0001)*(0.82+Rpm*0.43+Load*0.10);
  if Fresh then Voice.Pitch:=TargetPitch
  else Voice.Pitch:=Voice.Pitch+(TargetPitch-Voice.Pitch)*(1-Exp(-Dt/0.16));
  Voice.Fade:=Min(1,Voice.Fade+Dt/0.30);
  Fade:=Voice.Fade*VehicleSoundDistanceFade(Distance,P.Range);
  Voice.EngineGain:=P.EngineLevel*(0.32+0.68*Load)*Fade;
  Voice.RollingGain:=P.RollingLevel*Sqr(EnsureRange((Speed-1.5)/22,0.0,1.0))*Fade;
end;

procedure TVehicleAudioState.Update(const Cars:TVehicleAudioFrame;const Listener:TVector3;Dt:Single);
var Scores,Distances:array[0..VehicleAudioInputCount-1]of Single;
  Selected:array[0..VehicleAudioInputCount-1]of Boolean;
  I,J,K,Best,Slot:Integer;Score,PreviousFade:Single;
  P:TVehicleSoundProfile;Found:Boolean;
begin
  if not VehicleSoundFinitePosition(Listener)then begin Clear;Exit end;
  if IsNan(Dt)or IsInfinite(Dt)then Dt:=0;
  Dt:=EnsureRange(Dt,0.0,0.15);FillChar(Selected,SizeOf(Selected),0);
  for I:=0 to High(Cars)do begin
    Scores[I]:=0;Distances[I]:=0;if Cars[I].Id=0 then Continue;
    if IsNan(Cars[I].Speed)or IsInfinite(Cars[I].Speed)then Continue;
    if not VehicleSoundFinitePosition(Cars[I].Position)then Continue;
    Distances[I]:=(Cars[I].Position-Listener).Length;
    if IsNan(Distances[I])or IsInfinite(Distances[I])then Continue;
    P:=VehicleSoundProfile(VehicleSoundKind(Cars[I].ModelId));
    Scores[I]:=VehicleSoundEstimatedGain(Distances[I],P);
    for J:=0 to High(FVoices)do if FVoices[J].Id=Cars[I].Id then begin
      Scores[I]:=Scores[I]*1.18;Break;
    end;
  end;
  for K:=0 to High(FVoices)do begin
    Best:=-1;Score:=0.002;
    for I:=0 to High(Cars)do if not Selected[I]and(Scores[I]>Score)then begin Best:=I;Score:=Scores[I] end;
    if Best<0 then Break;Selected[Best]:=True;
  end;
  for J:=0 to High(FVoices)do begin
    FVoices[J].Selected:=False;if FVoices[J].Id=0 then Continue;Found:=False;
    for I:=0 to High(Cars)do if Selected[I]and(Cars[I].Id=FVoices[J].Id)then begin
      Advance(FVoices[J],Cars[I],Distances[I],Dt,False);Found:=True;Break;
    end;
    if not Found then begin
      { Despawn/replacement releases in 0.15 s at the old position. Never
        drag a playing sound to a newly spawned car that reused this slot. }
      PreviousFade:=Max(0.00001,FVoices[J].Fade);
      FVoices[J].Fade:=Max(0,FVoices[J].Fade-Dt/0.15);
      FVoices[J].EngineGain:=FVoices[J].EngineGain*FVoices[J].Fade/PreviousFade;
      FVoices[J].RollingGain:=FVoices[J].RollingGain*FVoices[J].Fade/PreviousFade;
      if FVoices[J].Fade<0.0001 then FVoices[J]:=Default(TVehicleAudioVoice);
    end;
  end;
  for I:=0 to High(Cars)do if Selected[I]then begin
    Found:=False;Slot:=-1;
    for J:=0 to High(FVoices)do begin
      if FVoices[J].Id=Cars[I].Id then Found:=True;
      if(FVoices[J].Id=0)and(Slot<0)then Slot:=J;
    end;
    if not Found and(Slot>=0)then Advance(FVoices[Slot],Cars[I],Distances[I],Dt,True);
  end;
end;
end.

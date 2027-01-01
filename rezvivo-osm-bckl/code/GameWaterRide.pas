unit GameWaterRide;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors;

type
  { False means no resident contact information. It must not be interpreted
    as either open sea or dry ground during a streaming hand-off. }
  TRideSurfaceQuery = function(X,Z,ReferenceY:Single;out Height:Single;
    out Water:Boolean):Boolean of object;

  TWaterRide = record
  private
    FSeen,FSampled,FWet,FOnWater,FStartAfloat:Boolean;
    FStart,FPrevious:TVector3;
    FElapsed,FRunTime,FUnknown,FLevel,FWakeLength:Single;
  public
    procedure Reset;
    procedure Update(const Position,Forward:TVector3;Seconds:Single;Frozen:Boolean;
      Query:TRideSurfaceQuery);
    property OnWater:Boolean read FOnWater;
    property Level:Single read FLevel;
    property WakeLength:Single read FWakeLength;
  end;

implementation

uses Math;

procedure TWaterRide.Reset;
begin
  Self:=Default(TWaterRide);
end;

function HorizontalSq(const A,B:TVector3):Single;inline;
begin
  Result:=Sqr(A.X-B.X)+Sqr(A.Z-B.Z);
end;

procedure TWaterRide.Update(const Position,Forward:TVector3;Seconds:Single;Frozen:Boolean;
  Query:TRideSurfaceQuery);
const
  { Distance is displacement from the shoreline. A stationary turn or
    riding in a small circle must never add up to a water crossing. }
  EntryM=4.5;
  ExitM=0.85;
var
  Delta2,Time,Height,LengthXZ:Single;
  Water,FirstContact:Boolean;
  Along,Across:TVector3;
  function OpenAt(const Offset:TVector3):Boolean;
  var Y:Single;Wet:Boolean;
  begin
    Result:=Query(Position.X+Offset.X,Position.Z+Offset.Z,Height,Y,Wet)
      and Wet and (Abs(Y-Height)<0.65);
  end;
begin
  if Frozen or not Assigned(Query) then begin Reset;Exit end;
  FElapsed:=FElapsed+Max(0.0,Seconds);
  Delta2:=HorizontalSq(Position,FPrevious);
  if FSampled then begin
    { Sparse CPU contacts on a road. Track a bank more closely and
      invalidate continuity on a seek, including between parallel decks. }
    if (Delta2>Sqr(9.0)) or (Abs(Position.Y-FPrevious.Y)>1.65) then Reset
    else if (Abs(Position.Y-FPrevious.Y)<0.32) then begin
      if FWet or FOnWater or not FSeen then begin
        if (Delta2<Sqr(0.39)) and (FElapsed<0.124) then Exit
      end else if (Delta2<Sqr(1.05)) and (FElapsed<0.31) then Exit;
    end;
  end;
  Time:=FElapsed;
  FElapsed:=0;
  FPrevious:=Position;
  FSampled:=True;
  if not Query(Position.X,Position.Z,Position.Y,Height,Water) then begin
    FUnknown:=FUnknown+Time;
    if FUnknown>0.62 then Reset;
    Exit;
  end;
  { Keep the actual support level authoritative if a bridge or a tunnel
    is still present in the wheel patch during a change of resident tile. }
  if Water and (Abs(Height-Position.Y)>0.65) then begin
    Water:=False;Height:=Position.Y;
  end;
  FirstContact:=not FSeen;
  if FirstContact or (FWet<>Water) or ((FUnknown>0) and not FOnWater) then begin
    FStart:=Position;
    FStartAfloat:=FirstContact or (FUnknown>0);
    FRunTime:=0;
  end else FRunTime:=FRunTime+Time;
  FUnknown:=0;
  FSeen:=True;
  FWet:=Water;
  if not Water then begin
    if FOnWater and ((HorizontalSq(Position,FStart)>=Sqr(ExitM)) or
       (Abs(Height-FLevel)>0.42) or (FRunTime>=0.21)) then FOnWater:=False;
    Exit;
  end;
  FLevel:=Height;
  if FOnWater then begin
    FWakeLength:=Min(8.0,FWakeLength+Sqrt(Delta2));
    Exit;
  end;
  Delta2:=HorizontalSq(Position,FStart);
  if Delta2<Sqr(EntryM) then begin
    { A saved ride may start in open water. Confirm room in both
      directions before launching without a measured approach. }
    if not FStartAfloat then Exit;
    Along:=Forward;
  end else Along:=Position-FStart;
  LengthXZ:=Hypot(Along.X,Along.Z);
  if LengthXZ<0.0001 then Exit;
  Along:=Vector3(Along.X/LengthXZ,0,Along.Z/LengthXZ);
  Across:=Vector3(-Along.Z,0,Along.X);
  { A narrow stream fails either the forward or the transverse chord
    even when crossed obliquely. The approach must be continuous. }
  if not OpenAt(Along*4.25) or not OpenAt(Along*(-4.25)) or
     not OpenAt(Across*2.35) or not OpenAt(Across*(-2.35)) then Exit;
  { Corners keep an oblique, narrow channel and disconnected wet patches
    from passing the two axial tests. A seek into a large body of water
    can restore the craft on the first frame, even when paused. }
  if not OpenAt(Along*2.6+Across*1.75) or
     not OpenAt(Along*2.6-Across*1.75) or
     not OpenAt(Along*(-2.6)+Across*1.75) or
     not OpenAt(Along*(-2.6)-Across*1.75) then Exit;
  FWakeLength:=0;
  FOnWater:=True;
end;

end.

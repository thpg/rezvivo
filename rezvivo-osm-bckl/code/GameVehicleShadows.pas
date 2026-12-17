unit GameVehicleShadows;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

{ The screen pass sees the same visible cars and road planes as the colour
  pass. Keep this independent of the motion planner and terrain provider. }
interface

uses CastleVectors, Osm3dVehicleRig;

const
  MaxVehicleShadows = 4;
  VehicleShadowRange = 78.0;
  VehicleShadowFade = 52.0;

type
  TVehicleShadowData = array[0..5*MaxVehicleShadows-1] of TVector4;
  TVehicleShadows = record
  private
    FSlots: array[0..MaxVehicleShadows-1] of record
      Center, Forward, Right, HalfSize: TVector3;
      Axles,Extra: TVector4;
      D2: Single;
    end;
    FCount: Integer;
  public
    procedure Clear;inline;
    procedure Add(const Camera, Position, Direction, Size:TVector3;
      Height, Pitch, Roll:Single; const Rig:TVehicleRigDefinition);
    procedure Pack(const View:TMatrix4; out Data:TVehicleShadowData);
    property Count:Integer read FCount;
  end;

implementation
uses Math, GameVehicleWheelContacts;

procedure TVehicleShadows.Clear;
begin
  FCount:=0;
end;

procedure TVehicleShadows.Add(const Camera, Position, Direction, Size:TVector3;
  Height, Pitch, Roll:Single; const Rig:TVehicleRigDefinition);
var
  Road:TVehicleRoadFrame;
  P,F,R:TVector3;
  DistanceSq,Track,LengthSq,Front,Rear:Single;
  BackTrack,Third,ExtraTrack,Radius,X,Z:Single;
  I,Slot:Integer;
  procedure JoinPair(var Axis,HalfTrack:Single);inline;
  begin
    { The art may differ by a few millimetres between left and right.
      Project the mean of both hubs, never the outermost wheel. }
    if HalfTrack<=0 then begin Axis:=Z; HalfTrack:=X end
    else begin Axis:=(Axis+Z)*0.5; HalfTrack:=(HalfTrack+X)*0.5 end;
  end;
begin
  P:=Position+Vector3(0,Height,0);
  DistanceSq:=(P-Camera).LengthSqr;
  if not ((DistanceSq>=0)and(DistanceSq<Sqr(VehicleShadowRange))and
    (Size.X>0.4)and(Size.Y>0.4)and(Size.Z>0.8)) then Exit;
  if (FCount=MaxVehicleShadows)and(DistanceSq>=FSlots[MaxVehicleShadows-1].D2)then Exit;
  LengthSq:=Sqr(Direction.X)+Sqr(Direction.Z);
  if not (LengthSq>0.0001) then Exit;
  Slot:=FCount;
  for I:=0 to FCount-1 do begin
    if (P-FSlots[I].Center).LengthSqr<0.0001 then Exit;
    if (Slot=FCount)and(DistanceSq<FSlots[I].D2)then Slot:=I;
  end;
  if FCount<MaxVehicleShadows then Inc(FCount);
  for I:=FCount-1 downto Slot+1 do FSlots[I]:=FSlots[I-1];
  F:=Vector3(Direction.X,0,Direction.Z)*(1/Sqrt(LengthSq));
  R:=Vector3(F.Z,0,-F.X);
  Road.SetAngles(Pitch,Roll);
  { Keep each distinct symmetric pair. A tandem rear bogie and dual tyres
    both have six contact patches. RearZ in the rig is the steering centre,
    which need not coincide with any of the contact patches. }
  Track:=0; BackTrack:=0; ExtraTrack:=0; Third:=0;
  Front:=Rig.FrontZ; Rear:=Rig.RearZ; Radius:=Rig.MaxRadius;
  for I:=0 to Rig.Count-1 do begin
    X:=Abs(Rig.Wheels[I].Pivot.X);
    Z:=Rig.Wheels[I].Pivot.Z;
    if Abs(Z-Rig.FrontZ)<0.07 then JoinPair(Front,Track)
    else if (BackTrack>0)and((Abs(Rear-Z)>0.07)or(Abs(BackTrack-X)>0.07))then
      JoinPair(Third,ExtraTrack)
    else JoinPair(Rear,BackTrack);
  end;
  if (Track<=0)or(BackTrack<=0)or(Front-Rear<0.35)then begin
    Track:=Size.X*0.41;
    BackTrack:=Track; ExtraTrack:=0;
    Front:=Size.Z*0.31; Rear:=-Front;
  end;
  if Radius<=0 then Radius:=0.30;
  with FSlots[Slot]do begin
    D2:=DistanceSq;
    Center:=P;
    Forward:=F*Road.Forward.Z+Vector3(0,Road.Forward.Y,0);
    Right:=R*Road.Right.X+F*Road.Right.Z+Vector3(0,Road.Right.Y,0);
    HalfSize:=Size*0.5;
    Axles:=Vector4(Front,Rear,Track,Size.Y);
    Extra:=Vector4(BackTrack,Third,ExtraTrack,Radius);
  end;
end;

procedure TVehicleShadows.Pack(const View:TMatrix4;out Data:TVehicleShadowData);
var I,J:Integer; P,F,R:TVector3; T:Single;
begin
  Data:=Default(TVehicleShadowData);
  for I:=0 to FCount-1 do with FSlots[I]do begin
    P:=View.MultPoint(Center);
    F:=View.MultDirection(Forward);
    R:=View.MultDirection(Right);
    T:=Min(1.0,(VehicleShadowRange-Sqrt(D2))/(VehicleShadowRange-VehicleShadowFade));
    J:=I*5;
    Data[J]:=Vector4(P.X,P.Y,P.Z,T*T*(3-2*T));
    Data[J+1]:=Vector4(F.X,F.Y,F.Z,HalfSize.Z);
    Data[J+2]:=Vector4(R.X,R.Y,R.Z,HalfSize.X);
    Data[J+3]:=Axles;
    Data[J+4]:=Extra;
  end;
end;
end.

program DogFootfallTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, GameSpectatorBehavior,
  GameDogModels, GameDogMotion, GameDogBehavior;

type
  TSupports = record
    Anchor: array[0..3] of TVector3;
    Loaded: array[0..3] of Boolean;
  end;

var
  Poses,Contacts,Flights: Integer;
  MaxDrift: Single;

procedure Check(OK: Boolean; const Msg: String);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure Measure(const Model: TDogModel; const Dog: TDogState; var Supports: TSupports);
var
  Pose: TDogPose;
  I,J,Count: Integer;
  World,Ankle,Tip,Axis: TVector3;
  Error: Single;
begin
  PoseDog(Model,Dog.Motion,Pose);
  Inc(Poses);
  Count:=0;
  for I:=0 to 3 do
  begin
    J:=DogFirstLeg+I*DogLegBones+3;
    Check(Pose.Stance[I]=Dog.Pressed[I],'print and animated contact disagree');
    Check(Pose.Paw[I].X*Model.Rest[J].X>0,'paw crossed the midline');
    Check(Pose.Paw[I].Y-Model.Rest[J].Y>=-0.0001,'paw under ground');
    Ankle:=DogPoint(Pose.Bones[J-1],Model.Rest[J]);
    Check((Ankle-Pose.Paw[I]).Length<0.003,'carpus detached from paw');
    if Pose.Stance[I] then
    begin
      Inc(Count);
      World:=Dog.Position+Dog.Forward*Pose.Paw[I].Z-DogRight(Dog.Forward)*Pose.Paw[I].X;
      if Supports.Loaded[I] then
      begin
        Error:=(World-Supports.Anchor[I]).Length;
        MaxDrift:=Max(MaxDrift,Error);
        Check(Error<0.00010,'drift between planting and push-off');
      end else begin
        Inc(Contacts);
        Supports.Anchor[I]:=World;
        Check(PlantedPaw(Model,Dog.Motion,DogStride(Model,Dog.Motion.Speed,Dog.Motion.TurnRate),
          I,False,Tip,Axis),'missing touchdown');
        Ankle:=(Pose.Paw[I]+DogPoint(Pose.Bones[J],Model.Rest[J+1]))*0.5;
        Ankle.Y:=0;
        Check((Tip-Ankle).Length<0.00001,'track offset from dynamic landing');
      end;
    end;
    Supports.Loaded[I]:=Pose.Stance[I];
  end;
  if Count=0 then
  begin
    Check(Dog.Motion.Speed>1.65*Sqrt(Model.Withers/0.56),'flight during walk');
    Inc(Flights);
  end;
  for I:=0 to 1 do begin
    Check(Pose.Paw[I].Z-Pose.Paw[I+2].Z>0.087,'hind paw overtook front');
    Check((Pose.Paw[2*I]-Pose.Paw[2*I+1]).Length>0.059,'paired paws overlapped');
  end;
end;

procedure Walk(const Model: TDogModel; Breed: TDogBreed; Serial: Integer; Dt: Single);
var
  F,P: TVector3;
  Dog: TDogState;
  Supports: TSupports;
  I: Integer;
  T,Speed,A,Angle,Width: Single;
begin
  Supports:=Default(TSupports);
  P:=TVector3.Zero;
  StartCompanion(Dog,Serial,0,Breed,P,Vector3(0,0,1),0.84);
  for I:=0 to Round(20/Dt) do
  begin
    T:=I*Dt;
    Speed:=(0.71+(Serial mod 4)*0.34)*EnsureRange(Min(T/0.73,Max((5.6-T)/0.38,(T-7.5)/0.52)),0,1);
    A:=EnsureRange((T-5.8)/1.01,0,1);
    Angle:=Pi*0.973*Sqr(A)*(3-2*A)*(1-2*Ord(Odd(Serial)));
    Angle:=Angle+Sin(Max(0.0,T-10.0)*2.1)*0.58;
    Width:=0.86-0.8*EnsureRange(Min((T-12.5)/1.2,(16.1-T)/1.2),0,1);
    F:=Vector3(Sin(Angle),0,Cos(Angle));
    P:=P+F*(Dt*Speed);
    WalkCompanion(Dog,Model,P,F,Speed,Width,0,0,Dt);
    Measure(Model,Dog,Supports);
  end;
end;

procedure Sprint(const Model: TDogModel; Breed: TDogBreed; Serial: Integer; Dt: Single);
var
  Dog: TDogState;
  Supports: TSupports;
  Trail: TDogTrail;
  Riders: TSpectatorPassers;
  T,Z,Speed,Travel: Single;
  I: Integer;
begin
  Supports:=Default(TSupports);
  Trail:=Default(TDogTrail);
  Trail.Side:=1;
  for I:=0 to TrailSamples-1 do
  begin
    Z:=I*StationStep;
    Check(AddDogStation(Trail,Vector3(-3.75-2.25*Sqr(Max(0,1-Z/9.3))-0.46*Sin(Z/3.3),0,Z)),
      'invalid test verge');
  end;
  StartLooseDog(Dog,Serial,Breed,Trail,5.75);
  SetLength(Riders,1);
  Riders[0].Id:=1;
  Riders[0].Forward:=Vector3(0,0,1);
  Speed:=5.4+(Serial mod 5)*1.13;
  Travel:=-25;
  T:=0;
  while (T<46) and (Dog.Action<>daHome) do
  begin
    if ((Serial mod 3)=2) and (Dog.Station>=12) then Speed:=0;
    Travel:=Travel+Dt*Speed;
    if Frac(T/0.08)<Dt/0.08 then
    begin
      Riders[0].Position:=Vector3(-2.39,0,Travel);
      Riders[0].Speed:=Speed;
    end;
    StepLooseDog(Dog,Model,Trail,Riders,Dt);
    Measure(Model,Dog,Supports);
    T:=T+Dt;
  end;
  Check(Dog.Action=daHome,'pursuit did not finish');
end;

var
  Path: String;
  Source: TStream;
  Dogs: TDogCatalogue;
  Breed: TDogBreed;
  Serial: Integer;
begin
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Dogs:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    for Breed:=Low(Breed) to High(Breed) do
      for Serial:=1 to 9 do begin
        Walk(Dogs.Models[Breed],Breed,Serial,1/60);
        if Breed<>dbCorgi then Sprint(Dogs.Models[Breed],Breed,Serial,1/50);
      end;
    Check((Flights>0) and (Contacts>1000),'did not exercise flight and touchdown');
    Writeln('PASS changing gaits ',Poses,' poses, ',Contacts,' contacts, max drift ',MaxDrift:0:7,' m');
  finally Dogs.Free end;
end.

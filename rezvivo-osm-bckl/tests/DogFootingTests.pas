program DogFootingTests;
{$mode objfpc}{$H+}
uses SysUtils, Classes, Math, CastleVectors, GameSpectatorBehavior,
  GameDogModels, GameDogMotion, GameDogBehavior, GameDogFooting;
type
  TEdge=class
    Profile,Calls:Integer;
    Rise:Single;
    function Level(X,Z:Single):Single;
    function Query(X,Z,Reference:Single; Allow:Boolean;out Y:Single;out Ready:Boolean):Boolean;
  end;
var Source:TStream; Pack:TDogCatalogue; Edge:TEdge; B:TDogBreed;
    Profile,Depth,RoundId,Steps,Bad,Supports,Sniffs:Integer;
    Worst,Shift,Gap,LowestBend,Rotation:Single;
    Path:String;
procedure Check(Value:Boolean; const MessageText:String);
begin
  if not Value then raise Exception.Create(MessageText);
end;
function TEdge.Level(X,Z:Single):Single;
var S:Single;
begin
  S:=Z;
  case Profile of
    0:Exit(0);
    1:Exit(0.081*Z+0.134*X);
    3:S:=0.707*(Z+X);
    4:S:=0.707*(Z-X);
    5:S:=X;
    6:S:=-X;
    7:S:=X+0.13*Sin(4.0*Z);
    8:S:=0.117-Abs(Z);
  end;
  if S>=0 then Result:=Rise else Result:=0;
end;
function TEdge.Query(X,Z,Reference:Single; Allow:Boolean;out Y:Single;out Ready:Boolean):Boolean;
begin
  Inc(Calls);
  Ready:=True;
  Y:=Level(X,Z);
  Result:=Y<>0; { low level simulates a carriageway }
end;
procedure Probe(const Model:TDogModel;Serial:Integer);
const Dt=1/60;
var Dog:TDogState; Pose:TDogPose; I,K,R:Integer;
    S:TDogStride; Speed,GroundY,Pitch,Bank,SampleZ,Body,Error,Jump:Single;
    Dir,V,Toe,Pad,World,Foot,Test:TVector3;
    Old:array[0..3]of Single;
    Fore:array[0..1]of Single; Stamp,Axis,Joint,Root:TVector3;
    Prior:array[0..3,0..3]of TVector3;
    L:Integer;
begin
  FillChar(Old,SizeOf(Old),0);
  FillChar(Prior,SizeOf(Prior),0);
  FillChar(Fore,SizeOf(Fore),0);
  Dog:=Default(TDogState);
  Dog.Breed:=B;
  Dir:=Vector3(0,0,1);
  Dog.Forward:=Dir;
  Dog.Motion.Phase:=Frac(0.2175*Serial);
  Speed:=0.74+0.22*(Serial mod 6);
  if (B<>dbCorgi) and (Serial>=12) then Speed:=3.92+0.52*(Serial mod 6);
  Dog.Motion.Speed:=Speed;
  S:=DogStride(Model,Speed);
  SampleZ:=-1.24;
  GroundY:=Edge.Level(0,SampleZ);
  Dog.Position:=Vector3(0,GroundY,SampleZ);
  for I:=0 to Ceil(2.48/(Dt*Speed)) do
  begin

    V:=Dog.Position;
    Dog.Position.Z:=Dog.Position.Z+Speed*Dt;
    Dog.Motion.Clock:=I*Dt;
    Dog.Motion.Phase:=Frac(Dog.Motion.Phase+Dt*S.Rate);
    if I mod 5=0 then
    begin
      SampleZ:=V.Z;
      GroundY:=Edge.Level(0,SampleZ);
      Pitch:=EnsureRange((Edge.Level(0,SampleZ+0.37)-GroundY)/0.37,-0.28,0.28);
      Bank:=EnsureRange((Edge.Level(0.25,SampleZ)-GroundY)/0.25,-0.28,0.28);
    end;
    Body:=V.Y+(GroundY+Pitch*(V.Z-SampleZ)-V.Y)*Min(1.0,Dt*23);
    GroundDog(Dog,Model,Body+Pitch*Speed*Dt,Pitch,Bank);
    AdvanceSteps(Model,Dog.Motion,S,V,Dog.Position,Dir,Dir,Dt);
    FitDogFooting(Dog.Footing,Model,Dog.Motion,S,Dog.Position,Dir,@Edge.Query,Dt);
    PoseDog(Model,Dog.Motion,Pose);
    Inc(Steps);
    for K:=0 to 3 do
    begin
      R:=DogFirstLeg+DogLegBones*K+3;
      Foot:=Pose.Paw[K];
      Toe:=DogPoint(Pose.Bones[R],Model.Rest[R+1]);
      Pad:=(Foot+Toe)*0.5;
      Pad.Y:=Pad.Y-(Model.Rest[R].Y+Model.Rest[R+1].Y)*0.5;
      World:=Dog.Position+Pad;
      Error:=World.Y-Edge.Level(World.X,World.Z);
      Test:=DogPoint(Pose.Bones[R-1],Model.Rest[R]);
      { The solver may adapt the elbow and pastern to the elevation.
        An inverse branch switch can leave the pad in the right place
        but reverse the entire joint between two consecutive poses. }
      Root:=DogPoint(Pose.Bones[R-3],Model.Rest[R-3]);
      Joint:=DogPoint(Pose.Bones[R-2],Model.Rest[R-2]);
      LowestBend:=Min(LowestBend,Root.Y-Joint.Y);
      for L:=0 to 3 do begin
        Axis:=Pose.Bones[R-3+L].Y;
        if I>0 then Rotation:=Max(Rotation,(Prior[K,L]-Axis).LengthSqr);
        Prior[K,L]:=Axis;
      end;
      Jump:=0;
      if I>0 then Jump:=Abs(World.Y-Old[K]);
      Old[K]:=World.Y;
      if K<=1 then Fore[K]:=World.Z
      else Gap:=Min(Gap,Fore[K-2]-World.Z);
      Check((Test-Foot).Length<0.003,'carpal joint separated');
      if Pose.Stance[K] then
      begin
        Check(Abs(Error)<0.001,'pad height differs from the step under the paw');
        Check(PlantedPaw(Model,Dog.Motion,S,K,False,Stamp,Axis),'missing snowy contact');
        Check((Stamp-Pad).Length<0.0001,'print not centred below the pad');
        Inc(Supports);
      end else if Error< -0.01 then Inc(Bad);
      Shift:=Max(Shift,Jump);
    end;
  end;
end;

procedure LowerHead(const M:TDogModel; Z:Single);
const Dt=1/60;
var Dog:TDogState; Pose:TDogPose; I:Integer;
    S:TDogStride; G,Pitch,Bank,Clearance:Single;
    Dir,V,Nose:TVector3;
begin
  Dog:=Default(TDogState);
  Dog.Breed:=B;
  Dir:=Vector3(0,0,1);
  Dog.Forward:=Dir;
  G:=Edge.Level(0,Z);
  Dog.Position:=Vector3(0,G,Z);
  Pitch:=EnsureRange((Edge.Level(0,Z+0.37)-G)/0.37,-0.28,0.28);
  Bank:=EnsureRange((Edge.Level(0.25,Z)-G)/0.25,-0.28,0.28);
  S:=DogStride(M,0);

  for I:=0 to 118 do
  begin
    V:=Dog.Position;
    Dog.Motion.Clock:=I*Dt;
    Dog.Motion.Sniff:=Min(1.0,I*Dt*1.52);
    Dog.Motion.Look:=0.39*Sin(I*Dt*2.9);
    GroundDog(Dog,M,G,Pitch,Bank);
    AdvanceSteps(M,Dog.Motion,S,V,Dog.Position,Dir,Dir,Dt);
    FitDogFooting(Dog.Footing,M,Dog.Motion,S,Dog.Position,Dir,@Edge.Query,Dt);
    PoseDog(M,Dog.Motion,Pose);
    Nose:=Dog.Position+Pose.Nose;
    Clearance:=Nose.Y-Edge.Level(Nose.X,Nose.Z);
    Inc(Sniffs);
    Worst:=Min(Worst,Clearance);
    if (I=66) and (Profile=0) then Check(Clearance<0.08,'head stopped lowering on flat ground');
  end;
end;

var CallsAfterWalk:Integer;
begin
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Pack:=TDogCatalogue.Create(Source) finally Source.Free end;
  Edge:=TEdge.Create;
  Worst:=10;
  Gap:=10;
  LowestBend:=10;
  try
    for B:=Low(B) to High(B) do
    for Profile:=0 to 8 do
    for Depth:=-2 to 2 do
    if ((Profile<2) and (Depth=0))or((Profile>=2) and (Depth<>0))then
    begin
      Edge.Profile:=Profile;
      Edge.Rise:=0.065*Depth;
      for RoundId:=0 to 17 do Probe(Pack.Models[B],RoundId)
    end;
    CallsAfterWalk:=Edge.Calls;
    Check(CallsAfterWalk<Steps,'too many surface probes during gait');
    Check(Shift<0.075,'abrupt vertical change in paw position');
    Check(Gap>0.067,'hind paw overtook a forepaw');
    Check(Bad=0,'intersection during paw swing');
    Check(LowestBend>=0,'joint moved above shoulder or hip');
    Check(Rotation<2,'joint turned more than 90 degrees in one step');
    for B:=Low(B) to High(B) do
    for Profile:=0 to 8 do
    for Depth:=-1 to 1 do
    if ((Profile<2) and (Depth=0))or((Profile>=2) and (Depth<>0))then
    begin
      Edge.Profile:=Profile;
      Edge.Rise:=0.13*Depth;
      for RoundId:=-40 to 25 do if RoundId mod 3=0 then LowerHead(Pack.Models[B],RoundId*0.02);
    end;
    Check(Worst>0.022,'muzzle through the edge');
    Check((Edge.Calls-CallsAfterWalk)*3<Sniffs,'excessive queries at rest');
    Writeln('PASS poses=',Steps,' stance=',Supports,' swing errors >10mm=',Bad,
      ' max vertical step=',Shift:0:5,' min gap=',Gap:0:5,' joint drop=',LowestBend:0:5,' turn=',RadToDeg(ArcCos(1-Rotation*0.5)):0:2,' queries=',CallsAfterWalk,
      ' sniffing=',Sniffs,' minimum nose clearance=',Worst:0:5);
  finally Edge.Free;Pack.Free end;
end.

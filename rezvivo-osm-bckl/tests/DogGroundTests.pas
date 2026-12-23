program DogGroundTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, GameDogModels, GameDogMotion,
  GameDogBehavior, Osm3dSnowPrints;

var Checks,Poses: Integer; MaxError,MaxSlip,MaxNose: Double;

procedure Check(OK: Boolean; const Msg: String);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg);
end;

procedure CheckPlane(const M: TDogModel; Dz,Dx,Translation,Turn: Single);
const Dt = 1/120;
var
  Dog: TDogState;
  Pose: TDogPose;
  I,K,Joint: Integer;
  Steps: array[0..3] of TVector3;
  Planted: array[0..3] of Boolean;
  Error,Speed,S,C: Single;
  Paw,World,Foot,Next,Stamp,Axis,Target: TVector3;
  Touch: Boolean;
begin
  Dog:=Default(TDogState);
  Dog.Motion.Phase:=0.137;
  Speed:=Max(Translation,Abs(Turn)*M.Withers*0.43);
  Dog.Motion.PivotFraction:=1-Translation/Speed;
  Dog.Motion.Speed:=Speed;
  Dog.Motion.TurnRate:=Turn;
  FillChar(Planted,SizeOf(Planted),0);
  FillChar(Steps,SizeOf(Steps),0);
  for I:=0 to 480 do
  begin
    Dog.Motion.Clock:=I*Dt;
    Dog.Motion.Phase:=Frac(Dog.Motion.Phase+DogStride(M,Speed,Turn).Rate*Dt);
    SinCos(I*Dt*Turn,S,C);
    Dog.Forward:=Vector3(S,0,C);
    Dog.Position:=Dog.Position+Dog.Forward*(Translation*Dt);
    GroundDog(Dog,M,Dog.Position.Z*Dz+Dog.Position.X*Dx,Dz,Dx);
    PoseDog(M,Dog.Motion,Pose);
    Inc(Poses);
    for K:=0 to 3 do
    begin
      Joint:=DogFirstLeg+DogLegBones*K+3;
      Paw:=Pose.Paw[K];
      Foot:=DogPoint(Pose.Bones[Joint],M.Rest[Joint]);
      Touch:=PlantedPaw(M,Dog.Motion,DogStride(M,Speed,Turn),K,Planted[K],Stamp,Axis);
      Check(Touch=Pose.Stance[K],'stamp at wrong phase');
      if Touch and not Planted[K] then begin
        Target:=(DogPoint(Pose.Bones[Joint],M.Rest[Joint+1])+Foot)*0.5;
        Check((Abs(Target.X-Stamp.X)<0.00001) and (Abs(Target.Z-Stamp.Z)<0.00001),
          'contact at different point from animated toes');
        Check(Abs(Stamp.Y-Stamp.X*Dx-Stamp.Z*Dz)<0.00001,'contact grade');
        Check((Pose.Bones[Joint].Z-Axis).Length<0.00001,'contact direction');
      end;
      Check((Foot-Paw).Length<0.00001,'pad does not follow ankle target');
      Next:=DogPoint(Pose.Bones[Joint-1],M.Rest[Joint]);
      Check((Next-Paw).Length<0.003,'carpus detached from paw');
      World:=Dog.Position+Dog.Forward*Paw.Z-DogRight(Dog.Forward)*Paw.X;
      World.Y:=World.Y+Paw.Y-M.Rest[Joint].Y;
      Error:=World.Y-World.Z*Dz-World.X*Dx;
      Check(Error>=-0.0001,'pad below support plane');
      if Pose.Stance[K] then
      begin
        MaxError:=Max(MaxError,Abs(Error));
        Check(Abs(Error)<0.0001,'floating support point');
        if Planted[K] then
        begin
          Error:=(World-Steps[K]).Length/Dt;
          MaxSlip:=Max(MaxSlip,Error);
          Check(Error<0.018,'sliding paw in steady turn');
        end;
      end;
      Steps[K]:=World;
      Planted[K]:=Pose.Stance[K];
    end;
  end;
end;

procedure CheckStampBudget;
var Marks:TSnowPrintList;I,J,XSlot,ZSlot:Integer;Rev:QWord;H:Single;
  function Cell(U,Low,High:Single):Integer;
  begin
    Result:=EnsureRange(Floor((U-Low)*16/(High-Low)),0,15);
  end;
  procedure Populate;
  var K:Integer;
  begin
    Marks.BeginFrame(Vector3(-8192,165,420));
    Marks.Offer(Vector4(-8192,165,445,0),0.045);
    Check(Marks.Count=0,'outside snow print distance');
    for K:=72 downto 1 do Marks.Offer(Vector4(-8192+K*0.1,165,420,Pi-K*0.155),0.036);
    Marks.Publish;
  end;
begin
  ClearSnowPrints;
  Populate;
  Check((Marks.Count=SnowPrintLimit) and (SnowPrintRows[0].W=SnowPrintLimit),'stamp capacity');
  for I:=SnowPrintFirst to SnowPrintFirst+SnowPrintLimit-1 do with SnowPrintRows[I] do begin
    for J:=-1 to 1 do begin
      XSlot:=Cell(X+0.048*J,SnowPrintRows[0].X,SnowPrintRows[1].X);
      ZSlot:=Cell(Z-0.048*J,SnowPrintRows[0].Z,SnowPrintRows[1].Z);
      Check((Round(SnowPrintRows[2+XSlot div 4].Data[XSlot mod 4]) and
        Round(SnowPrintRows[6+ZSlot div 4].Data[ZSlot mod 4]) and
        (1 shl (I-SnowPrintFirst)))<>0,'partial stamp culled at a cell border');
    end;
    Check((X<=-8192+SnowPrintLimit*0.1+0.001) and (X>=-8192+0.099),'closest stamp selection');
    Check((X>SnowPrintRows[0].X) and (X<SnowPrintRows[1].X),'stamp bounds');
    H:=Pi-Round((X+8192)*10)*0.155;
    Check((Floor(W)=36) and (System.Abs((Frac(W)-0.5)*(Pi/0.45)-H)<0.00005),'stamp packing');
  end;
  Rev:=SnowPrintRevision;
  Populate;
  Check(Rev=SnowPrintRevision,'repeated upload of stationary tracks');
  Marks.BeginFrame(TVector3.Zero);Marks.Publish;
  Check((SnowPrintRows[0].W=0) and (SnowPrintRevision>Rev),'stale marks');
end;

procedure CheckSniff(const M: TDogModel);
var
  Dog: TDogState;
  Pose: TDogPose;
  I,J: Integer;
  P: TVector3;
  Height: Single;
begin
  for J:=-1 to 1 do for I:=0 to 80 do begin
    Dog:=Default(TDogState);
    Dog.Motion.Sniff:=1;
    Dog.Motion.Clock:=I*0.078;
    Dog.Motion.Look:=Sin(I*0.09)*0.46;
    GroundDog(Dog,M,0,0.12*J,-0.072*J);
    PoseDog(M,Dog.Motion,Pose);
    Inc(Poses);
    P:=Pose.Nose;
    Height:=P.Y-Dog.Motion.Pitch*P.Z-Dog.Motion.Bank*P.X;
    MaxNose:=Max(MaxNose,Height);
    Check((Height>0.036) and (Height<0.10),'sniff outside surface reach');
  end;
  for I:=0 to 2 do begin
    Dog:=Default(TDogState);
    Dog.Motion.Clock:=1.81+(I-1)*0.18;
    PoseDog(M,Dog.Motion,Pose);
    Height:=(Pose.Bones[DogUpperLid].Offset-Pose.Bones[DogLowerLid].Offset).Length;
    if I=1 then Check(Height>M.EyeRadius,'missing blink')
    else Check(Height<1e-5,'eyelids have not reopened');
  end;
end;

procedure Run(const M: TDogModel);
var Scale: Single;
begin
  Scale:=1;
  if M.Withers<0.36 then Scale:=0.70;
  CheckPlane(M,0.14,-0.104,1.15*Scale,0);
  CheckPlane(M,-0.182,0.102,6.38*Scale,0);
  CheckPlane(M,0.203,0,1.79*Scale,0);
  CheckPlane(M,0,0,1.20*Scale,1.9);
  CheckPlane(M,0,0,1.20*Scale,-1.9);
  CheckPlane(M,0,0,0,3.6);
  CheckPlane(M,0,0,0,-3.6);
  CheckSniff(M);
end;

var C: TDogCatalogue; Source: TStream; Path: String; B: TDogBreed;
begin
  CheckStampBudget;
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try C:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    for B:=Low(B) to High(B) do Run(C.Models[B]);
  finally C.Free end;
  Writeln('PASS dog contacts ',Poses,' poses, ',Checks,' checks. Height ',MaxError:0:7,
    ', maximum slip ',MaxSlip:0:5,', muzzle ',MaxNose:0:4);
end.

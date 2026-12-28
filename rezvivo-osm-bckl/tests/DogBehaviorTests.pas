program DogBehaviorTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, GameSpectatorBehavior,
  GameDogModels, GameDogMotion, GameDogBehavior, GameDogRoute, GameDogLead;

var Checks, Runs: Integer; MinSide,MaxStop,MaxLead: Single;

procedure Check(OK: Boolean; const Msg: String);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg);
end;

function Center(D: Single): TVector3;
begin
  Result:=Vector3(128*(1-Cos(D/128)),0.028*D,128*Sin(D/128));
end;

function ForwardAt(D: Single): TVector3;
begin
  Result:=Vector3(Sin(D/128),0,Cos(D/128));
end;

procedure MakeTrail(out Trail: TDogTrail; Side: Integer);
var I: Integer; D: Single; P: TVector3;
begin
  Trail:=Default(TDogTrail);
  Trail.Side:=Side;
  for I:=0 to TrailSamples-1 do begin
    D:=I*StationStep;
    P:=Center(D)+DogRight(ForwardAt(D))*((3.75+2.25*Sqr(Max(0,1-D/9.3)))*Side);
    Check(AddDogStation(Trail,P),'valid verge rejected');
  end;
  Check(not AddDogStation(Trail,P),'overran buffer');
end;

procedure CheckChase(C: TDogCatalogue; Breed: TDogBreed; Side,Kind: Integer; Dt: Single);
var
  Dog,Before,Saved: TDogState; Trail: TDogTrail; Riders: TSpectatorPassers;
  T,Dist,Speed,Travel,Yaw,Gap,StartStop,Sprint: Single;
  Started,Returning,Turned,Stopped,Alongside,Behind: Boolean;
  Home: TVector3;
  procedure Step;
  begin
    StepLooseDog(Dog,C.Models[Breed],Trail,Riders,Dt);
  end;
begin
  Inc(Runs);
  MakeTrail(Trail,Side);
  StartLooseDog(Dog,3,Breed,Trail,5.75);
  Home:=Dog.Position;
  SetLength(Riders,3);
  Riders[0].Id:=0;
  Riders[1].Id:=141;
  Riders[2].Id:=2;
  Started:=False;Returning:=False;Turned:=False;Stopped:=False;
  Alongside:=False;Behind:=False;
  T:=0;Dist:=-25;Speed:=7.4;StartStop:=0;Sprint:=0;
  if Kind=2 then Speed:=16;
  while T<52 do begin
    T:=T+Dt;
    Dist:=Dist+Speed*Dt;
    Riders[1].Position:=Center(Dist)+DogRight(ForwardAt(Dist))*(Side*2.15);
    Riders[1].Forward:=ForwardAt(Dist);
    Riders[1].Speed:=Speed;
    Riders[2].Position:=Center(Dist)+DogRight(ForwardAt(Dist))*(Side*3.13);
    Riders[2].Forward:=-Riders[1].Forward;
    Riders[2].Speed:=Speed;
    if Started and not Stopped and (Dog.Station>=9) and (Kind=1) then begin
      Stopped:=True;
      Speed:=0;
      StartStop:=T;
    end;
    Before:=Dog;
    Step;
    Saved:=Dog;
    Dog:=Before;
    Step;
    Check(CompareMem(@Dog,@Saved,SizeOf(Dog)),'replay diverged');
    Travel:=(Dog.Position-Before.Position).Length;
    Yaw:=TVector3.DotProduct(Dog.Forward,Before.Forward);
    Check(Travel<12.5*Dt,'discontinuous motion');
    Check(Yaw>Cos(4.21*Dt)-0.0001,'abrupt heading flip');
    Check((Dog.Station>=0) and (Dog.Station<=Trail.Distance[Trail.Count-1]),'past surveyed route');
    Check((Dog.Motion.Phase>=0) and (Dog.Motion.Phase<=1),'bad phase');
    Check((Dog.Action<>daRunning) or (Dog.Target=141),'switched to oncoming bicycle');
    if Dog.Action=daRunning then begin
      Started:=True;
      Gap:=TVector3.DotProduct(Riders[1].Position-Dog.Position,Riders[1].Forward);
      if (Gap>0.85) and (Gap<4.2) then Behind:=True;
      if (Dog.Station>6) and (Abs(Gap)<1.21) then Alongside:=True;
      if Abs(Gap)<1.6 then begin
        Travel:=Abs(TVector3.DotProduct(Riders[1].Position-Dog.Position,DogRight(Riders[1].Forward)));
        MinSide:=Min(MinSide,Travel);
        Check(Travel>1.1,'cut across rider');
      end;
      Sprint:=Max(Sprint,Dog.Speed);
    end;
    if Dog.Action=daTurning then begin
      if Stopped and not Turned then MaxStop:=Max(MaxStop,T-StartStop);
      Turned:=True;
      Check(Dog.Speed<0.1,'turned at speed');
    end;
    if Dog.Action=daReturning then Returning:=True;
    if Dog.Action=daHome then Break;
  end;
  Check(Started and Turned and Returning and (Dog.Action=daHome),'incomplete pursuit');
  Check((Home-Dog.Position).Length<0.003,'failed to return home');
  if Kind=1 then Check(Stopped and (MaxStop<2.1),'ignored braking');
  if Kind=0 then begin
    Check(Behind and Alongside,'missing side or rear run');
    Check(Sprint>7.5,'no sprint');
  end;
end;

procedure CheckNoPursuit(C: TDogCatalogue);
var Dog: TDogState; Trail: TDogTrail; R: TSpectatorPassers; I: Integer;
begin
  MakeTrail(Trail,1);
  StartLooseDog(Dog,1,dbShepherd,Trail,5);
  SetLength(R,3);
  R[0].Id:=0;R[0].Speed:=8;R[0].Forward:=ForwardAt(0);
  R[1].Id:=987;R[1].Speed:=0;R[1].Forward:=ForwardAt(0);
  R[2].Id:=1;R[2].Speed:=8;R[2].Forward:=-ForwardAt(0);
  for I:=1 to 120 do StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/30);
  Check((Dog.Action=daWaiting) and (Dog.Station=0),'chased walker, stopped or oncoming rider');
  R[2].Forward:=ForwardAt(0);R[2].Position.Y:=5;
  for I:=1 to 30 do StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/30);
  Check(Dog.Action=daWaiting,'chased cyclist on a bridge');
  Trail.Count:=2;
  Check(not AddDogStation(Trail,Trail.Points[1]+Vector3(0,0.8,1)),'cliff');
  Check(not AddDogStation(Trail,Trail.Points[1]+Vector3(0,0,-1)),'reversal');
  Check(not AddDogStation(Trail,Trail.Points[1]),'duplicate point');
end;

procedure CheckPassingSpace(const Model: TDogModel; Breed: TDogBreed;
  Side,Kind: Integer; Pace,Radius: Single);
const Dt=0.02;
var Dog:TDogState; Trail:TDogTrail; Riders:TSpectatorPassers;
  T,Z,Travel,Speed,Travel2,Speed2:Single;
  I,J:Integer;
  Edge:Single;
  Turned:Boolean;
  function AtStation(D,Offset:Single):TVector3;
  begin
    Result:=Vector3(Radius*(1-Cos(D/Radius)),0,Radius*Sin(D/Radius))+
      DogRight(Vector3(Sin(D/Radius),0,Cos(D/Radius)))*(Offset*Side);
  end;
  procedure Sample(N:Integer; D,Rate,Outer:Single);
  begin
    Riders[N].Id:=N+1;
    Riders[N].Position:=AtStation(D,Outer);
    Riders[N].Forward:=Vector3(Sin(D/Radius),0,Cos(D/Radius))*Sign(Rate);
    Riders[N].Speed:=Abs(Rate);
  end;
  procedure Clearance(D,Outer:Single);
  var F,P,V:TVector3; K:Integer;
  begin
    F:=Vector3(Sin(D/Radius),0,Cos(D/Radius));
    P:=AtStation(D,Outer);
    if (P-Dog.Position).LengthSqr>16 then Exit;
    for K:=0 to 8 do begin
      V:=Dog.Position+Dog.Forward*Model.Withers*(-0.55+K*0.18)-P;
      V:=V-F*EnsureRange(TVector3.DotProduct(V,F),-0.91,0.91);
      Check(V.Length>0.52,'turned through a rider on the verge');
    end;
  end;
begin
  Trail:=Default(TDogTrail);
  Trail.Side:=Side;
  for I:=0 to TrailSamples-1 do begin
    Z:=I*StationStep;
    Check(AddDogStation(Trail,AtStation(Z,3.72+2.25*Sqr(Max(0.0,1.0-Z/9.3)))),'invalid passing verge');
  end;
  StartLooseDog(Dog,3,Breed,Trail,5.75);
  if Kind=5 then SetLength(Riders,65) else SetLength(Riders,2);
  if Radius<20 then Edge:=3.47 else Edge:=3.18;
  Speed:=Pace; Travel:=-25; T:=0; Turned:=False;
  for I:=0 to 1140 do begin
    T:=T+Dt;
    if (Kind in [1,3]) and (Dog.Station>=12) then Speed:=0;
    Travel:=Travel+Dt*Speed;
    case Kind of
      0,1,5:begin Travel2:=Travel-9; Speed2:=Speed end;
      2:begin Travel2:=Travel-28; Speed2:=Speed end;
      3:begin Travel2:=13.486; Speed2:=0 end;
      else begin Speed2:=-Pace*0.96; Travel2:=79+Speed2*T end;
    end;
    { Perception is sampled less frequently than the simulated motion. }
    if I mod 4=0 then begin
      Sample(0,Travel,Speed,Edge);
      Sample(1,Travel2,Speed2,3.50);
      for J:=2 to High(Riders) do Sample(J,Travel-2.85*J,Speed,3.25);
    end;
    StepLooseDog(Dog,Model,Trail,Riders,Dt);
    if Dog.Action=daTurning then Turned:=True;
    if Dog.Action=daReturning then Check(Turned,'missed turn');
    Clearance(Travel,Edge);
    Clearance(Travel2,3.50);
    for J:=2 to High(Riders) do Clearance(Travel-2.85*J,3.25);
    if Dog.Action=daHome then Break;
  end;
  Check(Turned,'turn postponed indefinitely');
end;

procedure CheckGroupAndLoss(C: TDogCatalogue);
var Dog:TDogState; Trail:TDogTrail; R:TSpectatorPassers; I:Integer;
begin
  MakeTrail(Trail,1);
  StartLooseDog(Dog,9,dbCollie,Trail,6);
  SetLength(R,3);
  for I:=0 to 2 do with R[I] do begin
    Id:=6+I;
    Speed:=7;
    Forward:=ForwardAt(0);
    Position:=Center(-1.7-I*0.9)+DogRight(Forward)*2.1;
  end;
  R[1].Id:=1;
  StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/60);
  Check(Dog.Target=1,'player overlooked in a nearby group');
  for I:=1 to 25 do begin
    R[1].Position:=Center(-2+I*0.12)+DogRight(R[1].Forward)*1.6;
    StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/60);
  end;
  Check((Dog.Action=daRunning) and (Dog.Target=1),'no response to passing group');
  R[1].Id:=0;
  for I:=1 to 8 do StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/60);
  Check((Dog.Action=daRunning) and (Dog.Target=1),'changed target on a short dropout');
  for I:=1 to 400 do StepLooseDog(Dog,C.Models[Dog.Breed],Trail,R,1/60);
  Check((Dog.Action=daHome) and (Dog.Target=0),'stuck after dismount or departure');
end;

procedure CheckWalkTurn(C:TDogCatalogue;Breed:TDogBreed;Kind,Side,Serial:Integer;Width:Single);
const Dt=1/60;
var Dog:TDogState; Area:TDogVicinity; F,P,V,Old,Post:TVector3;
  T,U,Heading,Speed,Room,Height:Single;I:Integer;
  LastRing:TVector3;
  procedure CheckStrap;
  var
    Pose:TDogPose;
    Hand,Ring,Left,Head:TVector3;
    Line:TLeadLine;
    J:Integer;
    Angle,Blend,Distance:Single;
  begin
    PoseDog(C.Models[Breed],Dog.Motion,Pose);
    PlaceDog(Pose.Bones,Dog.Position,Dog.Forward);
    Ring:=DogWeightedPoint(Pose.Bones,C.Models[Breed].RingBind,C.Models[Breed].Ring);
    Angle:=T*5.6;
    Hand:=P+F*(0.17+0.07*Sin(Angle))+DogRight(F)*0.29+Vector3(0,0.92+0.02*Cos(Angle),0);
    ShapeLead(Dog.Guide,ReadLeadFit(C.Models[Breed],Pose.Bones),Hand,Dog.Forward,LeadSteps,Line);
    Check((Line[0]-Ring).Length<0.0001,'loose collar joint');
    Check((Line[LeadSteps]-Hand).Length<0.0001,'loose hand joint');
    if I>230 then Check(Abs(Ring.Y-LastRing.Y)<0.055,'abrupt neck lift');
    LastRing:=Ring;
    for J:=1 to LeadSteps do begin
      Left:=Line[J-1]-P; Left.Y:=0;
      Head:=Line[J]-Line[J-1]; Head.Y:=0;
      Blend:=EnsureRange(-TVector3.DotProduct(Left,Head)/Max(1e-10,Head.LengthSqr),0,1);
      Distance:=(Left+Head*Blend).Length;
      Check(Distance>0.205,'leash passed through the walker');
    end;
  end;
  function AxisDistance(const Point:TVector3):Single;
  var D:TVector3;
  begin
    D:=Point-Dog.Position;
    Result:=(D-Dog.Forward*EnsureRange(TVector3.DotProduct(D,Dog.Forward),
      -0.5*Height,0.82*Height)).Length;
  end;
begin
  Height:=C.Models[Breed].Withers;
  LastRing:=TVector3.Zero;
  P:=TVector3.Zero;
  Post:=Vector3(-0.18-Width,0,1.79*6);
  Area:=Default(TDogVicinity);
  if Kind=2 then begin
    SetLength(Area.Objects,1);
    Area.Objects[0]:=Vector4(Post.X,Post.Y,Post.Z,0.18);
  end;
  StartCompanion(Dog,Serial,0,Breed,P,ForwardAt(0),0.84);
  for I:=1 to 600 do begin
    T:=I*Dt;
    U:=EnsureRange((T-5)/0.425,0,1);
    Heading:=Pi*0.5*Side*Sqr(U)*(3-2*U);
    Speed:=1.79;
    case Kind of
      1:begin
        Heading:=Heading*1.95;
        Speed:=Speed*EnsureRange(Max((4.9-T)/0.38,(T-5.725)/0.48),0,1);
      end;
      2:Heading:=0;
      3:Heading:=Sin(Max(0.0,T-5)*Pi/0.975)*Side*0.945;
    end;
    F:=Vector3(Sin(Heading),0,Cos(Heading));
    P:=P+F*(Dt*Speed);
    if Kind=2 then Room:=HandlerClearance(Area,P,F,DogRight(F),0.94)
    else Room:=Width;
    Old:=Dog.Position;
    WalkCompanion(Dog,C.Models[Breed],P,F,Speed,Room,P.Y,0,Dt);
    if I<230 then Continue;
    CheckStrap;
    Check(AxisDistance(P)>0.31,'cut through handler while rounding corner');
    if Kind=2 then Check(AxisDistance(Post)>0.36,'walked through post on lead');
    V:=Dog.Position-Old;
    Check(Abs(TVector3.DotProduct(V,DogRight(Dog.Forward)))<0.00005,'pulled sideways by lead');
    Check((Dog.Position-P).Length<1.29,'taut lead reached recovery limit');
  end;
end;

procedure CheckSteadyWalk(C: TDogCatalogue; Breed: TDogBreed; Step,Speed,Width: Single;
  VaryStep: Boolean = False);
var Dog: TDogState; P,F,Prev: TVector3;
    Rate,LastRate,T,Dt: Single; I: Integer;
begin
  { The handler never changes course. The dog can sniff or change sides
    within the walking space, but must not reverse sharply on each step. }
  P:=TVector3.Zero;
  F:=Vector3(0,0,1);
  StartCompanion(Dog,1,3,Breed,P,F,Width);
  LastRate:=0;
  T:=0;
  I:=0;
  while T<9 do begin
    Inc(I);
    Dt:=Step;
    if VaryStep and Odd(I) then Dt:=Step*3;
    T:=T+Dt;
    Prev:=Dog.Forward;
    P:=P+F*(Dt*Speed);
    WalkCompanion(Dog,C.Models[Breed],P,F,Speed,Width,0,0,Dt);
    Rate:=ArcTan2(TVector3.DotProduct(Dog.Forward,DogRight(Prev)),
      TVector3.DotProduct(Dog.Forward,Prev))/Dt;
    if T>1 then begin
      Check((Rate*LastRate>=0) or (Min(Abs(Rate),Abs(LastRate))<0.25),
        'alternating steering on a straight walk');
      if not VaryStep then
        Check(Abs(Rate-LastRate)<12*Dt,'abrupt steering at a walking limit');
    end;
    LastRate:=Rate;
  end;
end;

procedure CheckLeash(C: TDogCatalogue; Breed: TDogBreed; Dt: Single);
var Dog: TDogState; F,P,E: TVector3; L,Speed,T,Width: Single;
begin
  T:=0;
  P:=TVector3.Zero;
  StartCompanion(Dog,18,3,Breed,P,ForwardAt(0),0.84);
  while T<24 do
  begin
    T:=T+Dt;
    F:=DogHeading(Vector3(Sin(0.7*T)*0.7,0,1));
    Width:=0.84;
    if (T>8) and (T<18) then Width:=0.28;
    Speed:=1.5;
    if (T>11) and (T<16) then Speed:=0;
    P:=P+F*(Dt*Speed);
    if (T>=21) and (T-Dt<21) then P:=P+F*5;
    E:=Dog.Position;
    WalkCompanion(Dog,C.Models[Breed],P,F,Speed,Width,P.Y,0,Dt);
    L:=(P-Dog.Position).Length;
    MaxLead:=Max(MaxLead,L);
    Check(L<=1.291,'leash stretched');
    Check(L>0.38,'stepped through owner');
    Check((Dog.Motion.Speed>=0) and (Dog.Motion.Speed<3.7),'walk speed spike');
    if (T>=21) and (T-Dt<21) then
      Check(Dog.LeadPull=0,'previous lead pull survived relocation')
    else Check((Dog.Position-E).Length<Dt*4.2,'discontinuous walk');
    if (T>13) and (T<16) then Check(Dog.Speed<0.08,'walk continued after stop');
    Check(Dog.Action=daWalking,'left owner');
  end;
end;

procedure ContactChecks(C:TDogCatalogue;Breed:TDogBreed);
const Dt=1/60;
var Contacts:TDogContacts;Region:TDogVicinity;I:Integer;Other:TDogBreed;
    P,Q,F,Hold:TVector3;Dog:TDogState;Trail:TDogTrail;Riders:TSpectatorPassers;
    Station,Before:Single;
  function Clear(const A,B:TVector3):Boolean;
  begin
    Result:=DogStepClear(Contacts,C.Models[Breed],A,F,B,F);
  end;
begin
  F:=Vector3(0,0,1);P:=Vector3(0,0,0);
  Contacts:=Default(TDogContacts);Region:=Default(TDogVicinity);
  Contacts.Nearby:=@Region;
  SetLength(Region.Objects,1);
  Region.Objects[0]:=Vector4(0,0,1.8,0.12);
  Check(not Clear(P,F*3.6),'long step crossed fence');
  Check(Clear(F*3.6,F*3.7),'obstacle behind');
  Check(not Clear(F*1.6,F*0.1),'a retreat cannot go through a fence with the nose');
  Check(Clear(F*1.1,F*0.1),'retreat from contact');
  Region.Objects[0].Y:=3;
  Check(Clear(P,F*3.6),'a fence on a bridge stopped a dog below');
  Region.Objects:=nil;
  Contacts.Count:=1;
  for Other:=Low(Other) to High(Other) do begin
    DogBody(C.Models[Other],F*2,-F,Contacts.Others[0].Body);
    Check(not Clear(P,F*4),'head-on step passed dog');
    Check(Clear(P+Vector3(0.82,0,0),F*4+Vector3(0.82,0,0)),'open path beside dog');
    DogBody(C.Models[Other],F*2,Vector3(1,0,0),Contacts.Others[0].Body);
    Check(not Clear(P,F*4),'crossing step passed dog');
    Check(not Clear(F*2,F*2),'overlapping companion spawn');
    DogBody(C.Models[Other],Vector3(0,3,2),-F,Contacts.Others[0].Body);
    Check(Clear(P,F*4),'dogs on separate grades must not collide');
  end;

  DogBody(C.Models[dbLabrador],Vector3(0.6,0,2),F,Contacts.Others[0].Body);
  Check(Clear(P,F*4),'clear lane beside unaccompanied dog');
  Contacts.Others[0].OnLead:=True;
  Contacts.Others[0].Handler:=Vector3(-0.6,0,2);
  Check(not Clear(P,F*4),'runner crossed the lead');
  Contacts.Others[0].OnLead:=False;
  Contacts.Count:=0;
  SetLength(Region.Objects,19);
  for I:=0 to High(Region.Objects) do Region.Objects[I]:=Vector4((I-9)*0.25,0,3.8,0.14);
  StartCompanion(Dog,1,7,Breed,P,F,0.85);
  for I:=1 to 360 do begin
    P:=P+F*(Dt*1.2);
    WalkCompanion(Dog,C.Models[Breed],P,F,1.2,0.85,0,0,Dt,nil,@Contacts);
    if Dog.Blocked then Break;
  end;
  Check(Dog.Blocked and (Dog.Position.Z+C.Models[Breed].Nose.Z<3.8),'handler dog crossed fence');
  Hold:=Dog.Position;
  for I:=1 to 120 do begin
    WalkCompanion(Dog,C.Models[Breed],P,F,0,0.85,0,0,Dt,nil,@Contacts);
    Check(Dog.Blocked and (Dog.Speed=0) and (Dog.Motion.Speed=0) and
      ((Dog.Position-Hold).LengthSqr=0),'handler dog shuffled through fence while stopped');
  end;
  Region.Objects:=nil;
  WalkCompanion(Dog,C.Models[Breed],P,F,0,0.85,0,0,Dt,nil,@Contacts);
  Check(not Dog.Blocked,'owner must be released when fence clears');
  for I:=1 to 80 do begin
    P:=P+F*(Dt*1.2);
    WalkCompanion(Dog,C.Models[Breed],P,F,1.2,0.85,0,0,Dt,nil,@Contacts);
  end;
  Check(Dog.Position.Z>Hold.Z+0.9,'companion did not resume');
  Trail:=Default(TDogTrail);Trail.Side:=1;
  for I:=0 to TrailSamples-1 do Check(AddDogStation(Trail,F*(I*StationStep)),'straight trail');
  StartLooseDog(Dog,2,Breed,Trail,8);
  Dog.Action:=daRunning;Dog.Target:=1;Dog.Forward:=F;
  SetLength(Riders,1);
  Riders[0].Id:=1;Riders[0].Speed:=8;Riders[0].Forward:=F;
  Riders[0].Position:=Vector3(3,0,10);
  Contacts.Count:=1;
  DogBody(C.Models[dbShepherd],F*4,-F,Contacts.Others[0].Body);
  repeat
    Before:=Dog.Station;
    StepLooseDog(Dog,C.Models[Breed],Trail,Riders,Dt,nil,@Contacts);
  until Dog.Blocked or (Dog.Station>=4) or (Dog.Elapsed>3) or (Dog.Action<>daRunning);
  Check(Dog.Blocked and (Dog.Station=Before) and (Dog.Speed=0),'runner stepped through a waiting dog');
  Station:=Dog.Station;Q:=Dog.Position;
  for I:=1 to 45 do begin
    StepLooseDog(Dog,C.Models[Breed],Trail,Riders,Dt,nil,@Contacts);
    Check(Dog.Blocked and (Dog.Station=Station) and (Dog.Motion.Speed=0) and
      ((Dog.Position-Q).LengthSqr=0),'runner wobbled at contact');
  end;
  for I:=1 to 30 do StepLooseDog(Dog,C.Models[Breed],Trail,Riders,Dt);
  Check(not Dog.Blocked and (Dog.Station>Station+0.3),'runner remained stopped without contacts');
end;

var C: TDogCatalogue; Source: TStream; Path: String;
    D: TDogBreed; I,K,Side: Integer; Dt: Single;
begin
  MinSide:=100;
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try C:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    for D:=Low(D) to High(D) do ContactChecks(C,D);
    Writeln('PASS swept contacts, 16 breed pairs, waiting, resuming and stationary paws');
    CheckNoPursuit(C);
    CheckGroupAndLoss(C);
    for D:=Low(D) to High(D) do begin
      CheckSteadyWalk(C,D,1/60,1.32,0.88,True);
      CheckSteadyWalk(C,D,1/60,0.49,0.64,True);
    end;
    for D:=dbShepherd to dbCollie do
      for Side:=-1 to 1 do if Side<>0 then begin
        for K:=0 to 4 do for I:=0 to 3 do
          CheckPassingSpace(C.Models[D],D,Side,K,4.4+I*3.1,36);
        CheckPassingSpace(C.Models[D],D,Side,3,3.75,19);
        CheckPassingSpace(C.Models[D],D,Side,5,7.5,178);
      end;
    for D:=Low(D) to High(D) do
      for I:=1 to 4 do for K:=0 to 3 do for Side:=-1 to 1 do if Side<>0 then begin
        CheckWalkTurn(C,D,K,Side,I,0.043);
        CheckWalkTurn(C,D,K,Side,I+5,0.897);
      end;
    for I:=0 to 2 do begin
      case I of
        0: Dt:=1/120;
        1: Dt:=1/60;
        else Dt:=1/30;
      end;
      for D:=Low(D) to High(D) do begin
        CheckSteadyWalk(C,D,Dt,1.32,0.88);
        CheckSteadyWalk(C,D,Dt,0.49,0.81);
        CheckSteadyWalk(C,D,Dt,1.13,0.30);
        CheckLeash(C,D,Dt);
        if D=dbCorgi then Continue;
        for K:=0 to 2 do for Side:=-1 to 1 do if Side<>0 then CheckChase(C,D,Side,K,Dt);
      end;
    end;
  finally C.Free end;
  Writeln('PASS dog behavior ',Runs,' chases, ',Checks,' checks. separation ',MinSide:0:2,
    ' max stop ',MaxStop:0:2,' max lead ',MaxLead:0:2);
end.

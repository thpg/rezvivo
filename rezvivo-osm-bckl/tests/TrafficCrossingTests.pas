program TrafficCrossingTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,GamePhysicsCommon,GameTrafficCollision;
type TActor=record Tag:TObject;H:Integer;P,D:TVector3;V,Goal,HalfL,HalfW,Height,Travel,Along:Single;Kind:TTrafficParticipantKind;RoadHalf:Single;RoadShift:TVector3;NotReady,SignalControlled:Boolean;
  Priority:Integer;
 end;
 TFixture=class
 M:TLaneManager;A:array of TActor;Steps,LimitedSteps:Integer;Curve,PublishSpeed:Boolean;
 constructor Create;destructor Destroy;override;
 procedure Add(const P,D:TVector3;K:TTrafficParticipantKind;L,W,H,Speed:Single);
 procedure Tick(Dt:Single);
 procedure Safe;
 end;
var Checks,I:Integer;
procedure Check(B:Boolean;const Msg:string);begin Inc(Checks);if not B then raise Exception.Create(Msg)end;
procedure CurvePoint(S:Single;out P,D:TVector3);
var T:Single;
begin
 if S<0 then begin P:=Vector3(S-10,0,0);D:=Vector3(1,0,0)end
 else if S<Pi*5 then begin T:=S/10;P:=Vector3(-10+10*Sin(T),0,10-10*Cos(T));D:=Vector3(Cos(T),0,Sin(T))end
 else begin P:=Vector3(0,0,10+S-Pi*5);D:=Vector3(0,0,1)end;
end;
constructor TFixture.Create;begin inherited;M:=TLaneManager.Create;M.SetRoad(20,1000) end;
destructor TFixture.Destroy;var I:Integer;begin M.Free;for I:=0 to High(A)do A[I].Tag.Free;inherited end;
procedure TFixture.Add(const P,D:TVector3;K:TTrafficParticipantKind;L,W,H,Speed:Single);
var N:Integer;
begin N:=Length(A);SetLength(A,N+1);A[N].Tag:=TObject.Create;A[N].P:=P;A[N].D:=D;
 A[N].H:=M.RegisterRider(A[N].Tag);A[N].Kind:=K;A[N].HalfL:=L;A[N].HalfW:=W;A[N].Height:=H;
 A[N].Goal:=Speed;A[N].V:=Speed;M.SetParticipantShape(A[N].H,K,L,W,H);
end;
procedure TFixture.Safe;
var I,J:Integer;D:TVector3;C:Double;
begin for I:=0 to High(A)do for J:=I+1 to High(A)do begin
 D:=A[I].P-A[J].P;if M.HeightSeparated(A[I].H,A[J].H,-D.Y)then Continue;
 C:=TrafficBoxClearance(D.X,D.Z,ArcTan2(A[I].D.Z,A[I].D.X),ArcTan2(A[J].D.Z,A[J].D.X),A[I].HalfL,A[I].HalfW,A[J].HalfL,A[J].HalfW);
 Check(C>=-0.0001,'SAT penetration actors '+IntToStr(I)+'/'+IntToStr(J)+' clearance='+FloatToStr(C));end end;
procedure TFixture.Tick(Dt:Single);
var I,J:Integer;Intent:TTrafficIntent;Move,Allowed,Point,Dir:TVector3;Limit:Single;
begin
 for I:=0 to High(A)do begin
  M.SetRiderPose(A[I].H,A[I].P,A[I].D,20,0,A[I].V);
  Intent:=Default(TTrafficIntent);
  if A[I].Kind<>tpkParkedVehicle then begin Intent.Ready:=(A[I].Goal>0)and not A[I].NotReady;Intent.SignalControlled:=A[I].SignalControlled;Intent.Count:=41;
   Intent.Priority:=A[I].Priority;
   if PublishSpeed then Intent.DesiredSpeed:=A[I].Goal;
   for J:=0 to 40 do begin Intent.Points[J].Distance:=-20+J*2;if Curve then begin CurvePoint(A[I].Along+Intent.Points[J].Distance,Point,Dir);Intent.Points[J].Position:=Point end
    else Intent.Points[J].Position:=A[I].P+A[I].D*Intent.Points[J].Distance end;
  end;
  for J:=0 to Intent.Count-1 do begin Intent.Points[J].RoadHalfWidth:=A[I].RoadHalf;Intent.Points[J].RoadCenter:=Intent.Points[J].Position+A[I].RoadShift end;
  M.SetTrafficIntent(A[I].H,Intent);
 end;
 M.Update(Dt);
 for I:=0 to High(A)do if (A[I].Goal>0)and not A[I].NotReady then begin
  Limit:=Min(A[I].Goal,M.TrafficLimit(A[I].H));
  if Limit>A[I].V then A[I].V:=Min(Limit,A[I].V+2*Dt)else A[I].V:=Max(Limit,A[I].V-4.5*Dt);
  Move:=A[I].D*(A[I].V*Dt);
  if Curve then begin CurvePoint(A[I].Along+A[I].V*Dt,Point,Dir);Move:=Point-A[I].P;
   A[I].D:=M.ConstrainHeading(A[I].Tag,A[I].P,A[I].D,Dir,True)end;
  Allowed:=M.ConstrainMovement(A[I].Tag,A[I].P,Move,True);
  A[I].P:=A[I].P+Allowed;A[I].Travel:=A[I].Travel+Allowed.Length;A[I].Along:=A[I].Along+Allowed.Length;
  if Allowed.Length+0.0001<Move.Length then begin
    Inc(LimitedSteps);
    A[I].V:=Allowed.Length/Dt;
  end;
  M.SetRiderPose(A[I].H,A[I].P,A[I].D,20,0,A[I].V);
 end;
 Safe;Inc(Steps);
end;
{ The rider re-enters the road from the right edge. The two paths cross
  at an angle on a tight curve, but the trailing car is on the same road.
  The car and bicycle sample their common axis at different intervals. }
procedure SharedBend;
const Width=7.5; Edge=3.22; Side=1.875;
var F:TFixture;Bike,Car,K,Turn,Order,Offset,Mode,Branch:Integer;
    Radius,Gap,Target,BikeSpeed:Single;
  procedure Publish(A:Integer;IsBike:Boolean);
  var T:TTrafficIntent;I:Integer;S,Station,Angle,Blend,Shift,Step:Single;
      P,D,C,Right:TVector3;
  begin
    T:=Default(TTrafficIntent);T.Ready:=True;T.Count:=30;
    if IsBike then begin
      Step:=2.45;T.DesiredSpeed:=7;T.PlannedOffset:=Target;
    end else begin
      Step:=3;T.DesiredSpeed:=2.55;
    end;
    for I:=0 to T.Count-1 do begin
      S:=(I-5)*Step;
      Station:=S;
      if not IsBike then Station:=Station-Gap;
      Angle:=Turn*EnsureRange(Station/Radius,-0.75,0.75);
      D:=Vector3(Cos(Angle),0,Sin(Angle));
      Right:=Vector3(-D.Z,0,D.X);
      C:=Vector3(Turn*Radius*D.Z,0,Turn*Radius*(1-D.X))+
        D*(Station-Turn*Angle*Radius);
      { Preserve the same local intersection but join from a side road
        or leave on a separate arm outside the crossing. }
      if not IsBike then begin
        if Branch=1 then C.X:=C.X+Max(0.0,1.5-Station)*0.75;
        if Branch=2 then C.X:=C.X+Max(0.0,Station-6.0)*0.75;
      end;
      if IsBike then begin
        Blend:=EnsureRange(S/(10.0+BikeSpeed*0.65),0,1);
        Shift:=Edge+(Target-Edge)*Sqr(Blend)*(3-2*Blend);
      end else Shift:=Side;
      P:=C+Right*Shift;
      T.Points[I].Position:=P;T.Points[I].Distance:=S;
      T.Points[I].RoadHalfWidth:=Width*0.5;
      T.Points[I].RoadCenter:=C;
      if (Branch=3) and not IsBike and (Station<1.5) then
        T.Points[I].RoadHalfWidth:=0;
      if I=5 then
        F.M.SetRiderPose(F.A[A].H,P,D,Width,IfThen(IsBike,Edge,0),F.A[A].V);
    end;
    F.M.SetTrafficIntent(F.A[A].H,T);
  end;
var X:TLaneReplayState;
begin

 for Order:=0 to 1 do for Turn:=-1 to 1 do for K:=0 to 2 do
 for Offset:=0 to 1 do for Mode:=0 to 1 do for Branch:=0 to 3 do begin
   if (Branch>0) and ((Turn<>1) or (K<>1) or (Offset<>0) or (Mode<>1)) then Continue;
   F:=TFixture.Create;try
     BikeSpeed:=Mode*3.0;Gap:=9.5+K;Radius:=5+K*2;Target:=-1.12+Offset*1.49;
     Bike:=Order;Car:=1-Order;
     if Car=0 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.18,0.97,1.55,2.55);
     F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,1.10,0.45,1.75,BikeSpeed);
     if Car=1 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.18,0.97,1.55,2.55);
     Publish(Bike,True);Publish(Car,False);
     F.M.ResolveCrossings;
     X:=F.M.CaptureReplay;
     if Branch=0 then begin
       Check(not X[Bike].CrossingSeen and not X[Car].CrossingSeen,
         'same-road lane change scheduled as a junction');
       Check((F.M.JunctionLimit(Bike)>20) and (F.M.JunctionLimit(Car)>20),
         'lane change must leave following to the traffic predictor');
     end else begin
       Check(X[Bike].CrossingSeen and X[Car].CrossingSeen,
         'side road, fork or incomplete approach lost junction '+IntToStr(Branch));
       Check(Min(F.M.JunctionLimit(Bike),F.M.JunctionLimit(Car))<20,
         'conflicting approach must be held');
     end;
   finally F.Free end;
 end;
 Writeln('PASS same-road bends and distinct approach/departure in both registration orders');
end;
procedure Pack(FPS:Integer;ReverseOrder:Boolean);
var F:TFixture;I,N,Car:Integer;
begin F:=TFixture.Create;try
 if not ReverseOrder then F.Add(Vector3(-22,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,6);
 for I:=0 to 2 do F.Add(Vector3(0,0,-14-I*4),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,4);
 if ReverseOrder then begin F.Add(Vector3(-22,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,6);Car:=3 end else Car:=0;
 for N:=1 to FPS*35 do F.Tick(1/FPS);
 for I:=0 to High(F.A)do Check(F.A[I].Travel>45,'pack progress FPS='+IntToStr(FPS)+' actor='+IntToStr(I)+' distance='+FloatToStr(F.A[I].Travel));
 Writeln('PASS pack FPS=',FPS,' reversed=',ReverseOrder,' car=',Car);
 finally F.Free end end;
procedure Mutual;
var F:TFixture;I:Integer;
begin F:=TFixture.Create;try
 F.Add(Vector3(-2.6,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,0);
 F.Add(Vector3(0,0,-1.5),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,0);
 F.A[0].Goal:=3;F.A[1].Goal:=3;F.Safe;
 for I:=1 to 30*20 do F.Tick(1/30);
 for I:=0 to 1 do Writeln('mutual actor=',I,' x=',F.A[I].P.X:0:6,' z=',F.A[I].P.Z:0:6,' travel=',F.A[I].Travel:0:6,' traffic=',F.M.TrafficLimit(F.A[I].H):0:6,' junction=',F.M.JunctionLimit(F.A[I].H):0:6);
 Check((F.A[0].Travel>15)and(F.A[1].Travel>15),'stopped mutual projection remains deadlocked');
 Writeln('PASS stopped mutual projection');finally F.Free end end;
procedure MultiWay(Count,FPS:Integer;ReverseOrder:Boolean);
var F:TFixture;K,I,J,Index,Round:Integer;P,D:TVector3;
begin F:=TFixture.Create;try
 for K:=0 to Count-1 do begin
  Index:=K;if ReverseOrder then Index:=Count-1-K;
  case Index of
   0:begin P:=Vector3(-22,0,2);D:=Vector3(1,0,0)end;
   1:begin P:=Vector3(-2,0,-22);D:=Vector3(0,0,1)end;
   2:begin P:=Vector3(22,0,-2);D:=Vector3(-1,0,0)end;
   else begin P:=Vector3(2,0,22);D:=Vector3(0,0,-1)end;
  end;
  F.Add(P,D,tpkVehicle,2.2,0.85,1.5,5);
 end;
 for Round:=1 to 3 do begin
  if Round>1 then for I:=0 to High(F.A)do begin
   D:=F.A[I].D;F.A[I].P:=Vector3(-D.X*22-D.Z*2,0,-D.Z*22+D.X*2);
   F.A[I].Travel:=0;F.A[I].V:=5;
  end;
  for J:=1 to FPS*45 do F.Tick(1/FPS);
  for I:=0 to High(F.A)do Check(F.A[I].Travel>55,'multiway progress count='+IntToStr(Count)+' round='+IntToStr(Round)+' actor='+IntToStr(I)+' distance='+FloatToStr(F.A[I].Travel));
 end;
 Writeln('PASS multiway count=',Count,' FPS=',FPS,' reversed=',ReverseOrder);
 finally F.Free end end;
procedure Independent;
var F:TFixture;I:Integer;
begin F:=TFixture.Create;try
 F.Add(Vector3(-15,0,2),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,5);
 F.Add(Vector3(15,0,-2),Vector3(-1,0,0),tpkVehicle,2.2,0.85,1.5,5);
 F.Add(Vector3(-15,0,7),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,5);
 F.Add(Vector3(0,6,-15),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,4);
 for I:=1 to 30*8 do F.Tick(1/30);
 for I:=0 to High(F.A)do Check(F.A[I].Travel>30,'parallel/headon/deck unnecessary hold');
 Writeln('PASS separated headon, parallel, deck');finally F.Free end end;
procedure BlockedExit;
var F:TFixture;I:Integer;
begin F:=TFixture.Create;try
 F.Add(Vector3(-15,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,4);
 F.Add(Vector3(0,0,-15),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,4);
 F.Add(Vector3(6,0,0),Vector3(1,0,0),tpkParkedVehicle,2.2,0.85,1.5,0);
 for I:=1 to 30*3 do F.Tick(1/30);
 Check(F.A[0].P.X < -3.0,'blocked exit admitted front into conflict');
 F.A[2].Goal:=5;
 for I:=1 to 30*25 do F.Tick(1/30);
 Check((F.A[0].Travel>45)and(F.A[1].Travel>45),'blocked exit did not resume');
 Writeln('PASS blocked exit and release');finally F.Free end end;
procedure LongTail;
var F:TFixture;I:Integer;
begin F:=TFixture.Create;try
 F.Add(Vector3(-12,0,0),Vector3(1,0,0),tpkVehicle,6,1.25,3.5,4);
 F.Add(Vector3(0,0,-19),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,4);
 for I:=1 to 30*30 do F.Tick(1/30);
 Check((F.A[0].Travel>50)and(F.A[1].Travel>50),'long bus tail progress');
 Writeln('PASS long bus/truck rear clearance');finally F.Free end end;
procedure Convoy(FPS:Integer);
var F:TFixture;I,J:Integer;P,D:TVector3;
begin F:=TFixture.Create;try F.Curve:=True;
 for I:=0 to 3 do begin CurvePoint(-20-I*10,P,D);F.Add(P,D,tpkVehicle,2.2,0.85,1.5,5);F.A[I].Along:=-20-I*10 end;
 for J:=1 to FPS*28 do F.Tick(1/FPS);
 for I:=0 to 3 do Check(F.A[I].Travel>100,'shared L-curve convoy held actor='+IntToStr(I)+' distance='+FloatToStr(F.A[I].Travel));
 Writeln('PASS smooth L-curve convoy FPS=',FPS);
 finally F.Free end end;
procedure RoadEdgeStop;
var F:TFixture;I,K,L,Angle:Integer;D:TVector3;Theta,HalfL,HalfW,FrontX:Single;
begin for L:=0 to 1 do for Angle:=0 to 2 do for K:=-1 to 1 do if K<>0 then begin
 Theta:=DegToRad(30+Angle*30);D:=Vector3(Sin(Theta),0,Cos(Theta));HalfL:=2.2;HalfW:=0.85;
 if L=1 then begin HalfL:=6;HalfW:=1.25 end;
 F:=TFixture.Create;try
 F.Add(D*(-45),D,tpkVehicle,HalfL,HalfW,3.5,4);
 F.Add(Vector3(K*3,0,K*3*D.Z/D.X),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,0);
 F.A[0].RoadHalf:=3;F.A[1].RoadHalf:=5;F.A[1].RoadShift:=Vector3(-K*3,0,0);
 for I:=1 to 30*20 do F.Tick(1/30);
 FrontX:=F.A[0].P.X+HalfL*Abs(D.X)+HalfW*Abs(D.Z);
 Check(FrontX<=-5.55,'car nose entered full road before admission angle='+IntToStr(30+Angle*30)+' lane='+IntToStr(K)+' frontX='+FloatToStr(FrontX));
 F.A[1].Goal:=4;
 for I:=1 to 30*45 do F.Tick(1/30);
 Check((F.A[0].Travel>70)and(F.A[1].Travel>70),'road-edge admission did not resume');
 Writeln('PASS full-road stop/release length=',HalfL*2:0:1,' angle=',30+Angle*30,' rider lateral=',K*3);
 finally F.Free end end end;
procedure Compression;
var M:TLaneManager;H,J:Integer;T:TObject;P:TTrafficIntent;R:TLaneReplayState;
begin M:=TLaneManager.Create;T:=TObject.Create;try H:=M.RegisterRider(T);
 P:=Default(TTrafficIntent);P.Count:=5;P.Ready:=True;
 for J:=0 to 4 do begin P.Points[J].Position:=Vector3(J*2,0,0);P.Points[J].Distance:=-4+J*2 end;
 M.SetTrafficIntent(H,P);R:=M.CaptureReplay;
 Check((R[H].Intent.Count=2)and R[H].Intent.Ready,'straight intent canonical endpoints');
 Check((R[H].Intent.Points[0].Distance=-4)and(R[H].Intent.Points[1].Distance=4),'signed endpoints retained');
 P.Points[2].Position.Y:=0.2;M.SetTrafficIntent(H,P);R:=M.CaptureReplay;
 Check(R[H].Intent.Count=5,'elevation crest must survive compression');
 P.Points[2].Position.Y:=0;P.Points[2].Position.Z:=1;M.SetTrafficIntent(H,P);R:=M.CaptureReplay;
 Check(R[H].Intent.Count=5,'planar bend must survive compression');
 P.Points[2].Position.Z:=0;P.Points[2].Distance:=0.1;M.SetTrafficIntent(H,P);R:=M.CaptureReplay;
 Check(R[H].Intent.Count>=3,'nonlinear signed arc mapping must survive compression');
 Writeln('PASS intent straight reduction, bend, crest, signed arc mapping');
 finally M.Free;T.Free end end;
procedure PriorityRules;
var F:TFixture;Rev,Mode,A,B,I,J:Integer;Intent:TTrafficIntent;
begin
 for Rev:=0 to 1 do for Mode:=0 to 2 do begin
  F:=TFixture.Create;try
   if Rev=0 then begin A:=0;B:=1 end else begin A:=1;B:=0 end;
   for I:=0 to 1 do if I=A then
    F.Add(Vector3(-12,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,4)
   else F.Add(Vector3(0,0,12),Vector3(0,0,-1),tpkVehicle,2.2,0.85,1.5,4);
   for I:=0 to 1 do begin
    F.M.SetRiderPose(F.A[I].H,F.A[I].P,F.A[I].D,8,0,4);
    Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.Count:=2;
    Intent.ApproachDirection:=F.A[I].D;
    if (Mode=1)and(I=A)then Intent.Priority:=1;
    if (Mode=2)and(I=B)then Intent.Priority:=-1;
    for J:=0 to 1 do begin
     Intent.Points[J].Distance:=-15+J*75;
     Intent.Points[J].Position:=F.A[I].P+F.A[I].D*Intent.Points[J].Distance;
     Intent.Points[J].RoadCenter:=Intent.Points[J].Position;
     Intent.Points[J].RoadHalfWidth:=4;
    end;
    F.M.SetTrafficIntent(F.A[I].H,Intent);
   end;
   F.M.Update(0.05);
   if Mode=0 then begin
    Check(F.M.JunctionLimit(F.A[B].H)>20,'right-hand approach must be admitted');
    Check(F.M.JunctionLimit(F.A[A].H)<20,'left approach must yield to right');
   end else begin
    Check(F.M.JunctionLimit(F.A[A].H)>20,'explicit priority must override right');
    Check(F.M.JunctionLimit(F.A[B].H)<20,'lower priority must yield');
   end;
  finally F.Free end;
 end;
 Writeln('PASS right-hand, priority, yield in both registration orders');
end;

procedure ManeuverRules;
var F:TFixture;Mode,I:Integer;Intent:TTrafficIntent;OutDir,Turn:TVector3;
begin
 for Mode:=0 to 3 do begin F:=TFixture.Create;try
  if Mode=3 then begin
   F.Add(Vector3(-8,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,5);
   F.Add(Vector3(0,0,60),Vector3(0,0,-1),tpkVehicle,2.2,0.85,1.5,3);
  end else begin
   F.Add(Vector3(-12,0,2),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,4);
   F.Add(Vector3(12,0,-2),Vector3(-1,0,0),tpkVehicle,2.2,0.85,1.5,4);
  end;
  for I:=0 to 1 do begin
   F.M.SetRiderPose(F.A[I].H,F.A[I].P,F.A[I].D,4,0,F.A[I].V);
   Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.Count:=3;Intent.ApproachDirection:=F.A[I].D;
   OutDir:=F.A[I].D;
   if Mode<3 then begin
    if I=0 then begin if Mode=0 then OutDir:=Vector3(0,0,-1)else OutDir:=Vector3(0,0,1)end
    else if Mode=2 then OutDir:=Vector3(0,0,-1);
   end;
   Turn:=F.A[I].P+F.A[I].D*12;
   if Mode=3 then Turn:=Vector3(0,0,0);
   Intent.Points[0].Distance:=-15;Intent.Points[0].Position:=F.A[I].P-F.A[I].D*15;
   Intent.Points[1].Distance:=(Turn-F.A[I].P).Length;Intent.Points[1].Position:=Turn;
   Intent.Points[2].Distance:=Intent.Points[1].Distance+45;Intent.Points[2].Position:=Turn+OutDir*45;
   F.M.SetTrafficIntent(F.A[I].H,Intent);
  end;
  F.M.Update(0.05);
  if Mode=0 then begin
   Check(F.M.JunctionLimit(F.A[1].H)>20,'opposing straight beats left turn');
   Check(F.M.JunctionLimit(F.A[0].H)<20,'left turn yields to opposing straight');
  end else begin
   Check(F.M.JunctionLimit(F.A[0].H)>20,'compatible or time-separated actor A held mode='+IntToStr(Mode));
   Check(F.M.JunctionLimit(F.A[1].H)>20,'compatible or time-separated actor B held mode='+IntToStr(Mode));
  end;
 finally F.Free end end;
 Writeln('PASS opposing left/straight, straight/right, right/right, distant arrival');
end;

procedure ExactTailRelease;
var F:TFixture;Phase,I,J:Integer;Intent:TTrafficIntent;
begin F:=TFixture.Create;try
 F.Add(Vector3(3,0,0),Vector3(1,0,0),tpkVehicle,6,1.25,3.5,4);
 F.Add(Vector3(0,0,-10),Vector3(0,0,1),tpkVehicle,2.2,0.85,1.5,4);
 for Phase:=0 to 1 do begin
  if Phase=1 then F.A[0].P.X:=10;
  for I:=0 to 1 do begin
   F.M.SetRiderPose(F.A[I].H,F.A[I].P,F.A[I].D,8,0,4);
   Intent:=Default(TTrafficIntent);Intent.Ready:=True;Intent.Count:=2;Intent.ApproachDirection:=F.A[I].D;
   for J:=0 to 1 do begin Intent.Points[J].Distance:=-15+J*75;Intent.Points[J].Position:=F.A[I].P+F.A[I].D*Intent.Points[J].Distance end;
   F.M.SetTrafficIntent(F.A[I].H,Intent);
  end;
  F.M.Update(0.05);
  if Phase=0 then Check(F.M.JunctionLimit(F.A[1].H)<20,'front passed but bus rear still blocks crossing')
  else Check(F.M.JunctionLimit(F.A[1].H)>20,'cleared bus rear must release crossing');
 end;
 Writeln('PASS no premature bus tail release and prompt cleared release');
 finally F.Free end end;

procedure OccupiedReadyLoss(ReverseOrder:Boolean);
var F:TFixture;N:Integer;Before:Single;Snapshot:TLaneReplayState;
begin F:=TFixture.Create;try
 F.Add(Vector3(-0.5,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,0);
 F.Add(Vector3(0,0,-6),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,0);
 F.Add(Vector3(10,0,0),Vector3(1,0,0),tpkParkedVehicle,2.2,0.85,1.5,0);
 if ReverseOrder then begin
  for N:=0 to High(F.A)do F.M.UnregisterRider(F.A[N].H);
  for N:=High(F.A)downto 0 do begin F.A[N].H:=F.M.RegisterRider(F.A[N].Tag);
   F.M.SetParticipantShape(F.A[N].H,F.A[N].Kind,F.A[N].HalfL,F.A[N].HalfW,F.A[N].Height)end;
 end;
 F.A[0].RoadHalf:=3;F.A[1].RoadHalf:=5;
 F.A[0].Goal:=3;F.A[1].Goal:=3;F.A[0].NotReady:=True;F.A[0].SignalControlled:=True;
 F.Safe;Before:=F.A[0].Travel;
 for N:=1 to 30*3 do F.Tick(1/30);
 Check(Abs(F.A[0].Travel-Before)<0.001,'red/not-ready vehicle escaped through signal');
 Snapshot:=F.M.CaptureReplay;
 Check(Snapshot[F.A[0].H].CrossingOccupied,'fixture body not geometrically inside crossing');
 Check(not Snapshot[F.A[0].H].CrossingGranted,'fixture retained a grant during lost readiness');
 F.A[0].NotReady:=False;
 for N:=1 to 30*25 do F.Tick(1/30);
 Check((F.A[0].Travel>3)and(F.A[1].Travel>20),'occupied lost readiness did not recover car='+FloatToStr(F.A[0].Travel)+' rider='+FloatToStr(F.A[1].Travel));
 Writeln('PASS occupied body readiness loss and release reversed=',ReverseOrder);
 finally F.Free end end;
procedure JoiningTurn;
var F:TFixture;Mode,Reverse,A,B,I:Integer;P:TTrafficIntent;X,Y,Gap:Single;First,Second:Boolean;
  procedure Point(N:Integer;S:Single;V:TVector3);
  begin
    P.Points[N].Distance:=S;P.Points[N].Position:=V;
    P.Points[N].RoadCenter:=V;P.Points[N].RoadHalfWidth:=3.2;
    P.Count:=N+1
  end;
begin
  for Reverse:=0 to 1 do for Mode:=0 to 4 do
  begin
    F:=TFixture.Create;
    try
      Gap:=1.1;Y:=0;X:=0;
      if Mode=1 then Gap:=3.2;
      if Mode=2 then Y:=6;
      if Mode=3 then X:=12;
      if Mode=4 then Gap:=0.6;
      A:=Reverse;B:=1-A;
      for I:=0 to 1 do
        if I=A then F.Add(Vector3(-15+X,0,0),Vector3(1,0,0),tpkVehicle,2.2,0.88,1.6,4)
        else F.Add(Vector3(0,Y,-15-Gap),Vector3(0,0,1),tpkVehicle,2.1,0.92,1.6,4);
      for I:=0 to 1 do
      begin
        F.M.SetRiderPose(F.A[I].H,F.A[I].P,F.A[I].D,6.4,0,4);
        P:=Default(TTrafficIntent);P.Ready:=True;P.ApproachDirection:=F.A[I].D;
        if I=A then
        begin
          Point(0,-15,Vector3(-30+X,0,0));Point(1,60,Vector3(45+X,0,0))
        end else begin
          Point(0,-15,Vector3(0,Y,-30-Gap));Point(1,12,Vector3(0,Y,-3-Gap));
          Point(2,15,Vector3(1,Y,-Gap));
          if Mode=4 then Point(3,57,Vector3(40,Y,-12))
          else Point(3,57,Vector3(43,Y,-Gap))
        end;
        F.M.SetTrafficIntent(F.A[I].H,P)
      end;
      F.M.Update(0.05);
      First:=F.M.JunctionLimit(F.A[A].H)>20;Second:=F.M.JunctionLimit(F.A[B].H)>20;
      case Mode of
        0,4:Check(First xor Second,'turning bodies admitted together without line crossing');
        1,2:Check(First and Second,'separate arcs or different levels reserved as a turn');
        3:Check(First and not Second,'car already in the turn must clear first')
      end
    finally F.Free end
  end;
  Writeln('PASS body clearance on joining turns in either registration order')
end;

{ Eight stopped cars at the end of a queue behind a blocked turn.
  Only longitudinal distances are taken from the traffic snapshot.
  The crossing streams are synthetic. Test both a typical approach and
  the logged case where the front car is past the planning margin but
  still outside the conflicting lane. }
procedure QueueRelease(Full:Boolean);
type TStream=(EmptyRoad,Walkers,TwoCars,WalkersTwoCars,WalkersFourCars,MainRoad);
const
  Positions:array[0..7] of Single=(9.067,13.867,18.667,23.827,29.187,34.757,39.777,44.787);
  Rates:array[0..5] of Integer=(10,20,30,60,120,144);
var
  Stream:TStream;
  Wide,Reversed:Boolean;
  RateIndex,N:Integer;

  procedure Run(FPS:Integer);
  var
    F:TFixture;
    Cars:array[0..7] of Integer;
    J,K,Frame:Integer;
    FirstMove,Time:Single;
    Done:Boolean;
    Replay:TLaneReplayState;

    procedure Cross(X,Z,V:Single;Walking:Boolean);
    var H:Integer;P,D:TVector3;
    begin
      H:=Length(F.A);
      P:=Vector3(X,0,Z);
      D:=Vector3(0,0,Sign(V));
      if Walking then F.Add(P,D,tpkPedestrian,0.31,0.32,1.79,Abs(V))
      else F.Add(P,D,tpkVehicle,2.14,0.875,1.58,Abs(V));
      F.A[H].Priority:=Ord(Stream=MainRoad);
      F.A[H].RoadHalf:=3.25;
      { 9.067 - 2.14 (front) - 0.65 (margin) - 7.427 = -1.15 m. }
      if Wide then F.A[H].RoadHalf:=7.427;
      F.A[H].RoadShift:=Vector3(-X,0,0);
    end;

    procedure OtherTraffic;
    begin
      if Stream in [Walkers,WalkersTwoCars,WalkersFourCars,MainRoad] then begin
        Cross(-3.85,-1.7,-1.1,True);
        Cross(-4.82,-2.8,-0.9,True);
      end;
      if Stream>=TwoCars then begin
        Cross(1.625,11.7,-3.9,False);
        Cross(-1.625,-49.2,5.7,False);
      end;
      if Stream>=WalkersFourCars then begin
        Cross(-1.625,-17.5,4.2,False);
        Cross(1.625,39.4,-5.7,False);
      end;
      if Stream=MainRoad then begin
        Cross(-1.625,-68,6.1,False);
        Cross(1.625,57,-5.1,False);
        Cross(-3.85,13,-1.3,True);
      end;
    end;

  begin
    F:=TFixture.Create;
    try
      F.PublishSpeed:=True;
      FirstMove:=-1;
      if Reversed then OtherTraffic;
      for J:=0 to High(Cars) do begin
        if Reversed then K:=High(Cars)-J else K:=J;
        Cars[K]:=Length(F.A);
        F.Add(Vector3(Positions[K],0,-1.62),Vector3(-1,0,0),tpkVehicle,2.14,0.875,1.58,0);
        F.A[Cars[K]].Goal:=8.33;
        F.A[Cars[K]].RoadHalf:=3.25;
        F.A[Cars[K]].RoadShift:=Vector3(0,0,1.62);
      end;
      if not Reversed then OtherTraffic;
      F.Safe;
      for Frame:=1 to FPS*26 do begin
        F.Tick(1/FPS);
        if (Frame=1) and Wide and (Stream<>EmptyRoad) then begin
          Replay:=F.M.CaptureReplay;
          Check(Abs(Replay[Cars[0]].CrossingEntry+1.15)<0.02,'queue fixture lost the signed entry');
        end;
        Time:=Frame/FPS;
        if (FirstMove<0) and (F.A[Cars[0]].Travel>=0.25) then FirstMove:=Time;
        Done:=True;
        for K:=0 to High(Cars) do if F.A[Cars[K]].P.X>=-7 then Done:=False;
        if Done then Break;
      end;
      Check(Done,'queue still blocked after cross traffic cleared');
      Check((FirstMove>=0) and (FirstMove<16),'late release of leading car');
      if Stream=EmptyRoad then Check(FirstMove<1,'stalled on clear approach');
      if Stream=Walkers then Check(FirstMove<4,'stalled after pedestrians cleared');
      Check(F.LimitedSteps=0,'physical contact in queue');
      Check(F.M.RecoveryCount=0,'unexpected queue recovery');
      Inc(N);
    finally
      F.Free;
    end;
  end;

begin
  N:=0;
  for Stream:=Low(TStream) to High(TStream) do
    for RateIndex:=Low(Rates) to High(Rates) do
      if Full or ((Rates[RateIndex]=30) and (Stream in [EmptyRoad,Walkers,MainRoad])) then
        for Wide:=False to True do
          for Reversed:=False to True do Run(Rates[RateIndex]);
  WriteLn('PASS eight-car queue release scenarios=',N);
end;

{ An adjacent faster vehicle turns into a service road across a rider
  continuing along the kerb. Same widths as the last Garden Ring approach. }
procedure LeavingAvenue;
const Width=17.1; Lane=7.68; CarLane=4.8; Radius=13;
var F:TFixture;Bike,Car,Order,Variant,I:Integer; Gap,Run,Speed:Single;
    X:TLaneReplayState;U0,V0,V1,Cap,Dist,MinBike,Drop:Single;Tick:Integer;
  procedure Publish(A:Integer;IsBike:Boolean);
  var T:TTrafficIntent;K:Integer;S,U,Bend,After,Offset:Single;P,D,Center:TVector3;
  begin
    T:=Default(TTrafficIntent);T.Ready:=True;T.Count:=61;
    T.DesiredSpeed:=F.A[A].V;
    if IsBike then begin
      T.RouteKey:=42;T.RouteStation:=100;
      T.PlannedOffset:=Lane;Offset:=Lane
    end else begin
      T.ApproachDirection:=Vector3(1,0,0);Offset:=CarLane;
    end;
    for K:=0 to T.Count-1 do begin
      S:=(K-10)*1.5;
      U:=S+U0;
      if not IsBike then U:=S-Gap+V0;
      D:=Vector3(1,0,0);P:=Vector3(U,0,Offset);
      if not IsBike and (U>Run) then begin
        Bend:=Min(0.65,(U-Run)/Radius);
        After:=U-Run-Bend*Radius;
        D:=Vector3(Cos(Bend),0,Sin(Bend));
        P:=Vector3(Run+Radius*D.Z,0,Offset+Radius*(1-D.X))+D*After;
      end;
      Center:=P-Vector3(-D.Z,0,D.X)*Offset;
      if (Variant=2) and not IsBike then Center.Z:=Center.Z-4;
      T.Points[K].Position:=P;T.Points[K].Distance:=S;
      T.Points[K].RoadHalfWidth:=Width*0.5;
      T.Points[K].RoadCenter:=Center;
      if K=10 then begin
        F.A[A].P:=P;F.A[A].D:=D;
        F.M.SetRiderPose(F.A[A].H,P,D,Width,IfThen(IsBike,Lane,0),F.A[A].V);
      end;
    end;
    F.M.SetTrafficIntent(F.A[A].H,T);
  end;
begin
  for Order:=0 to 1 do for Variant:=0 to 4 do for I:=0 to 2 do begin
    if (I>0) and (Variant<>0) then Continue;
    Gap:=4+I*3;Run:=32;Speed:=11.5;
    case Variant of
      1:Gap:=-6;
      3:begin Gap:=4;Run:=4;Speed:=12.5 end;
      4:begin Gap:=0;Run:=40 end;
    end;
    Bike:=Order;Car:=1-Order;
    F:=TFixture.Create;try
      F.M.SetRoad(Width,3000);
      if Car=0 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.18,0.97,1.55,Speed);
      F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,1.10,0.45,1.75,8.5);
      if Car=1 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.18,0.97,1.55,Speed);
      U0:=0;V0:=0;
      Publish(Bike,True);Publish(Car,False);
      F.M.Update(1/60);
      X:=F.M.CaptureReplay;
      Check(X[Bike].CrossingSeen and X[Car].CrossingSeen,'turn across cycle lane not detected');
      if (Variant=0) or (Variant=4) then begin
        Check(X[Bike].CrossingGranted and not X[Car].CrossingGranted,'car cuts off bicycle');
        Check((X[Car].CrossingEntry>Run+Gap-6) and (X[Car].CrossingEntry<Run+Gap+1),
          'car reserved whole avenue instead of turn');
      end else Check(not X[Bike].CrossingGranted and X[Car].CrossingGranted,
        'took priority from vehicle ahead, already committed or on independent approach');
      if (Variant=0) or (Variant=4) then begin
        MinBike:=100; Drop:=0;
        { Follow both actors until the vehicle has actually entered the turn. }
        for Tick:=1 to 540 do begin
          V1:=F.A[Car].V; Cap:=F.M.JunctionLimit(Car);
          V1:=Min(Cap,Min(Speed,V1+1.6/60));
          Dist:=Min(F.A[Bike].V,F.M.TrafficLimit(Bike));
          Drop:=Max(Drop,F.A[Car].V-V1);
          F.A[Car].V:=V1;
          MinBike:=Min(Dist,MinBike);
          V0:=V0+V1/60;U0:=U0+Dist/60;
          Publish(Bike,True);Publish(Car,False);F.M.Update(1/60);F.Safe;
        end;
        Check(MinBike>8.0,'bicycle stopped for turning car from behind');
        Check(Drop<0.08,'unstable stop line at turn');
        Check((U0>72) and (V0>Run+Gap+4) and (F.M.JunctionLimit(Car)>20),
          'turn did not reopen after bicycle cleared');
      end;
    finally F.Free end;
  end;
  Writeln('PASS adjacent car turning across a through bicycle, in both registration orders');
end;


{ At the end of the broad avenue the slip has its own centreline
  and higher priority. The car cannot move through the bicycle ahead. }
procedure StoppedExit(Order,FPS:Integer;Gap,Across,Angle:Single);
var F:TFixture;Bike,Car,J:Integer;P,D:TVector3;MaxHold,Held:Integer;
begin
  F:=TFixture.Create;
  try
    Bike:=Order;Car:=1-Order;
    F.M.SetRoad(17.1,3000);F.PublishSpeed:=True;
    P:=Vector3(-Gap,0,7.10-Across);D:=Vector3(Cos(DegToRad(Angle)),0,Sin(DegToRad(Angle)));
    if Car=0 then F.Add(P,D,tpkVehicle,1.63,0.81,1.7,6);
    F.Add(Vector3(0,0,7.10),Vector3(1,0,0),tpkRider,1.10,0.45,1.75,7.6);
    if Car=1 then F.Add(P,D,tpkVehicle,1.63,0.81,1.7,6);
    F.A[Car].RoadHalf:=1.875;F.A[Bike].RoadHalf:=8.55;
    F.A[Bike].RoadShift:=Vector3(0,0,-7.10);F.A[Car].V:=0.04;F.A[Bike].V:=0.0;
    F.A[Car].Priority:=1;
    Held:=0;MaxHold:=0;
    for J:=1 to 6*FPS do begin
      F.Tick(1/FPS);
      if (F.A[Bike].V<0.15) and (F.A[Car].V<0.15) then Inc(Held) else Held:=0;
      MaxHold:=Max(MaxHold,Held);
    end;
    Check(MaxHold<FPS div 2,'straight bicycle and following car waited for each other');
    Check((F.A[Bike].Travel>26) and (F.A[Car].Travel>8),'queue did not restart on slip road');
  finally F.Free end;
end;
procedure StoppedAvenue;
var Order:Integer;
begin
  for Order:=0 to 1 do begin
    StoppedExit(Order,30,4.27,0.76,17.65);
    StoppedExit(Order,60,4.87,1.18,18.58);
    StoppedExit(Order,144,4.27,1.6,19.51);
  end;
end;
{ An exit lane has its own centreline before it splits from the avenue.
  A vehicle already following in the same strip cannot go through the
  bicycle. The two predicted lines meet at the start of the exit curve. }
procedure FollowingOnFork;
const Lane=7.53;
var F:TFixture;Bike,Car,Order,Variant,I:Integer;Gap,Across:Single;R:TLaneReplayState;
  procedure Publish(A:Integer;IsBike:Boolean);
  var T:TTrafficIntent;S,Station,Bend,After,Offset:Single;P,D:TVector3;K:Integer;
  begin
    T:=Default(TTrafficIntent);T.Ready:=True;T.Count:=61;
    T.DesiredSpeed:=F.A[A].V;
    if IsBike then begin
      T.RouteKey:=42;T.RouteStation:=100;
      T.PlannedOffset:=Lane;Offset:=Lane
    end else begin
      T.Priority:=1;Offset:=0;
      T.SignalControlled:=Variant=3;
    end;
    for K:=0 to T.Count-1 do begin
      S:=(K-10)*1.5;Station:=S;
      D:=Vector3(1,0,0);P:=Vector3(S,0,Lane);
      if not IsBike then begin
        Station:=S-Gap;
        P:=Vector3(Station,0,Lane-Across);
        if Station>7 then begin
          Bend:=Min(0.7,(Station-7)/8);
          After:=Station-7-Bend*8;
          D:=Vector3(Cos(Bend),0,Sin(Bend));
          P:=Vector3(7+8*D.Z,0,Lane-Across+8*(1-D.X))+D*After;
        end;
        if (Variant=4) and (Station<5) and (S>0) then
          P.Z:=P.Z-3*Sqr(Sin(Pi*S/(Gap+5)));
      end;
      T.Points[K].Position:=P;T.Points[K].Distance:=S;
      T.Points[K].RoadHalfWidth:=IfThen(IsBike,8.55,1.875);
      T.Points[K].RoadCenter:=P-Vector3(-D.Z,0,D.X)*Offset;
      if K=10 then begin
        F.A[A].P:=P;F.A[A].D:=D;
        F.M.SetRiderPose(F.A[A].H,P,D,T.Points[K].RoadHalfWidth*2,Offset,F.A[A].V);
      end;
    end;
    F.M.SetTrafficIntent(F.A[A].H,T);
  end;
begin
  for Order:=0 to 1 do for Variant:=0 to 4 do for I:=1 to 2 do begin
    Gap:=10.81;Across:=0.69;
    case Variant of
      0:if I=2 then Gap:=7.1;
      1:Gap:=-4;
      2:Across:=3.1;
    end;
    Bike:=Order;Car:=1-Order;
    F:=TFixture.Create;
    try
      F.M.SetRoad(17.1,3000);
      if Car=0 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.305,1.034,1.7,7);
      F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,1.1,0.45,1.75,5.47);
      if Car=1 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.305,1.034,1.7,7);
      Publish(Bike,True);Publish(Car,False);
      F.M.Update(1/(30*I));R:=F.M.CaptureReplay;
      F.Safe;
      if Variant=0 then begin
        Check(not R[Bike].CrossingSeen,'a follower on the same approach claimed junction priority');
        Check(F.M.TrafficLimit(Bike)>=5.47,'braked for a vehicle following in the same lane');
        Check(F.M.TrafficLimit(Car)<7,'following car ceased to keep distance');
      end else Check(R[Bike].CrossingSeen and R[Car].CrossingSeen,
        'lost real crossing or signal, variant '+IntToStr(Variant));
    finally F.Free end;
  end;
  Writeln('PASS bicycle leading a follower on an exit lane, independent approaches retained');
end;


{ The side road approaches a wide avenue at about 41 degrees. Contact
  would only happen if the car accelerated past its assigned stop line. }
procedure YieldingSlipRoad;
var F:TFixture;Bike,Car,J,Order,FPS,Variant:Integer;P,D:TVector3;
  MinV,StartV:Single;R:TLaneReplayState;Held:Boolean;
begin
  for Order:=0 to 1 do for FPS in [30,60,144] do for Variant:=0 to 1 do begin
    F:=TFixture.Create;
    Bike:=Order;Car:=1-Order;
    try
      F.M.SetRoad(19.32,3000);F.PublishSpeed:=True;
      P:=Vector3(5,0,4.04);D:=Vector3(0.755,0,-0.655).Normalize;
      if Car=0 then F.Add(P,D,tpkVehicle,1.63,0.805,1.7,9);
      F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,1.10,0.45,1.75,9);
      if Car=1 then F.Add(P,D,tpkVehicle,1.63,0.805,1.7,9);
      F.A[Car].RoadHalf:=1.87;F.A[Bike].RoadHalf:=9.66;
      F.A[Bike].RoadShift:=Vector3(0,0,-8.4);
      F.A[Bike].Priority:=2;StartV:=1.6;F.A[Bike].V:=StartV;
      F.A[Car].V:=0;
      if Variant=1 then begin
        F.A[Car].P:=P+D*3.4;F.A[Car].V:=2.5;
        F.A[Car].Priority:=3
      end;
      MinV:=100;Held:=False;
      for J:=1 to 9*FPS do begin
        F.Tick(1/FPS);
        if J=1 then begin
          R:=F.M.CaptureReplay;
          Check(R[Bike].CrossingSeen and R[Car].CrossingSeen,'missing slip road crossing');
          if Variant=0 then Check(R[Bike].CrossingGranted and not R[Car].CrossingGranted,
            'the through bicycle should have priority')
          else Check(not R[Bike].CrossingGranted and R[Car].CrossingGranted,
            'a car already entering the crossing must keep priority')
        end;
        if (F.A[Car].V<0.25) and (F.M.JunctionLimit(Car)<0.25) then Held:=True;
        MinV:=Min(MinV,F.A[Bike].V)
      end;
      if Variant=0 then begin
        Check(Held,'the car must wait at the assigned stop line');
        Check(MinV>=StartV-0.05,'the preview braked for a car waiting outside the riding line')
      end;
      Check((F.A[Bike].Travel>16) and (F.A[Car].Travel>6),'slip road did not clear')
    finally F.Free end
  end
end;

{ An exit lane bends right across the bicycle's line. The queued car
  has a higher road priority but its nose is still well upstream. }
procedure LeadingAtExit;
const Gap=30.10; Lateral=2.41; Lane=7.1; Scale=0.035;
var F:TFixture;Bike,Car,Order,I,Variant:Integer;R:TLaneReplayState;
  procedure Publish(A:Integer;Cyclist:Boolean);
  var T:TTrafficIntent;S,Station,Bend,After,Z,AtX,Speed:Single;
      P,D:TVector3;K:Integer;
  begin
    T:=Default(TTrafficIntent);T.Count:=61;T.Ready:=True;
    if Cyclist then begin
      T.RouteKey:=42;T.RouteStation:=90;T.PlannedOffset:=Lane;T.DesiredSpeed:=4.4;
      Speed:=0;
      if Variant=3 then Speed:=3;
      if Variant=4 then T.Ready:=False;
    end else begin
      T.Priority:=3;T.DesiredSpeed:=13;Speed:=0;
      T.SignalControlled:=Variant=1;
      if Variant=2 then Speed:=15;
    end;
    for K:=0 to T.Count-1 do begin
      S:=(K-10)*1.5;Station:=S;
      D:=Vector3(1,0,0);AtX:=Station;Z:=Lane;
      if not Cyclist then begin
        Station:=S-Gap;AtX:=Station;Z:=Lane-Lateral;
        if Station>0 then begin
          Bend:=Min(1.0,Station/5);After:=Station-Bend*5;
          D:=Vector3(Cos(Bend),0,Sin(Bend));
          AtX:=5*D.Z+D.X*After;Z:=Z+5*(1-D.X)+D.Z*After;
        end;
      end;
      P:=Vector3(AtX,AtX*Scale,Z);
      T.Points[K].Position:=P;T.Points[K].Distance:=S;
      T.Points[K].RoadHalfWidth:=IfThen(Cyclist,8.55,1.875);
      T.Points[K].RoadCenter:=P;
      if Cyclist then T.Points[K].RoadCenter.Z:=0;
      if K=10 then begin
        F.A[A].P:=P;F.A[A].D:=D;
        F.M.SetRiderPose(F.A[A].H,P,D,T.Points[K].RoadHalfWidth*2,
          IfThen(Cyclist,Lane,0),Speed);
      end;
    end;
    F.M.SetTrafficIntent(F.A[A].H,T);
  end;
begin
  for Order:=0 to 1 do for Variant:=0 to 5 do begin
    Bike:=Order;Car:=1-Order;F:=TFixture.Create;
    try
      F.M.SetRoad(17.1,3000);
      if Car=0 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.1,0.92,1.55,0);
      F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkRider,1.1,0.45,1.75,0);
      if Car=1 then F.Add(Vector3(0,0,0),Vector3(1,0,0),tpkVehicle,2.1,0.92,1.55,0);
      if Variant=5 then begin
        F.Add(Vector3(9,0.315,Lane),Vector3(1,0,0),tpkParkedVehicle,2.1,0.91,1.6,0);
        F.M.SetRiderPose(F.A[2].H,F.A[2].P,F.A[2].D,17.1,Lane,0);
      end;
      for I:=1 to 5 do begin
        Publish(Bike,True);Publish(Car,False);
        F.M.Update(1/60);R:=F.M.CaptureReplay;
        Check(R[Bike].CrossingSeen and R[Car].CrossingSeen,'missed leaving slip road');
        if Variant in [2,4,5] then begin
          Check(not R[Bike].CrossingGranted,'released into a committed car or blocked exit');
          Continue
        end;
        Check(R[Bike].CrossingGranted and (F.M.TrafficLimit(Bike)>3.1),
          'bicycle yielding to the queue behind it, case '+IntToStr(Variant));
        Check((not R[Car].CrossingGranted) or (F.M.JunctionLimit(Car)>20),
          'inconsistent independent crossing');
      end;
    finally F.Free end;
  end;
  Writeln('PASS exit lane behind a powered bicycle, both registration orders');
end;

procedure Cost;
var F:TFixture;I,J:Integer;T:QWord;WithIntents,WithoutIntents:Double;Empty:TTrafficIntent;
begin F:=TFixture.Create;try
 for I:=0 to 23 do F.Add(Vector3(-40+(I mod 6)*12,0,(I div 6)*12),Vector3(1,0,0),tpkVehicle,2.2,0.85,1.5,0);
 for I:=0 to 7 do F.Add(Vector3(60+I*4,0,-40),Vector3(0,0,1),tpkRider,0.9,0.3,1.75,0);
 for I:=0 to 99 do F.Add(Vector3(-60+(I mod 10)*12,0,60+(I div 10)*8),Vector3(1,0,0),tpkParkedVehicle,2.2,0.85,1.5,0);
 for I:=0 to 31 do F.A[I].Goal:=5;
 F.Tick(0);T:=GetTickCount64;
 for J:=1 to 300 do F.M.Update(1/60);
 WithIntents:=(GetTickCount64-T)/300;
 Empty:=Default(TTrafficIntent);for I:=0 to High(F.A)do F.M.SetTrafficIntent(F.A[I].H,Empty);
 F.M.Update(1/60);T:=GetTickCount64;for J:=1 to 300 do F.M.Update(1/60);
 WithoutIntents:=(GetTickCount64-T)/300;
 Writeln('COST Manager.Update only 24cars8riders100parked with_intents_ms=',WithIntents:0:4,
  ' no_intents_ms=',WithoutIntents:0:4,' scheduler_delta_ms=',WithIntents-WithoutIntents:0:4);
 finally F.Free end end;
begin
 try
 if (ParamStr(1)='')or(ParamStr(1)='pack')then begin Pack(10,False);Pack(30,False);Pack(144,False);Pack(30,True)end;
 if (ParamStr(1)='')or(ParamStr(1)='mutual')then Mutual;
 if (ParamStr(1)='')or(ParamStr(1)='independent')then Independent;
 if (ParamStr(1)='')or(ParamStr(1)='blocked')then BlockedExit;
 if (ParamStr(1)='')or(ParamStr(1)='tail')then LongTail;
 if (ParamStr(1)='')or(ParamStr(1)='multi')then for I:=0 to 1 do begin MultiWay(3,30,I=1);MultiWay(4,10,I=1);MultiWay(4,30,I=1);MultiWay(4,144,I=1)end;
 if (ParamStr(1)='')or(ParamStr(1)='convoy')then begin Convoy(10);Convoy(30);Convoy(144)end;
 if (ParamStr(1)='')or(ParamStr(1)='roadedge')then RoadEdgeStop;
 if (ParamStr(1)='')or(ParamStr(1)='compression')then Compression;
 if (ParamStr(1)='')or(ParamStr(1)='sharedbend')then SharedBend;
 if (ParamStr(1)='')or(ParamStr(1)='sliproad')then YieldingSlipRoad;
 if (ParamStr(1)='')or(ParamStr(1)='lead')then LeadingAtExit;
 if (ParamStr(1)='')or(ParamStr(1)='turnoff')then begin LeavingAvenue;StoppedAvenue;FollowingOnFork end;
 if (ParamStr(1)='')or(ParamStr(1)='rules')then begin JoiningTurn;PriorityRules;ManeuverRules;ExactTailRelease end;
 if (ParamStr(1)='')or(ParamStr(1)='occupied')then begin OccupiedReadyLoss(False);OccupiedReadyLoss(True)end;
 if (ParamStr(1)='')or(ParamStr(1)='queue')then QueueRelease(ParamStr(1)='queue');
 if (ParamStr(1)='')or(ParamStr(1)='cost')then Cost;
 Writeln('PASS TrafficCrossingTests checks=',Checks);
 except on E:Exception do begin Writeln('FAIL ',E.Message);Halt(1)end end;
end.

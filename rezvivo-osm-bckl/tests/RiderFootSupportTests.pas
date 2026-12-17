program RiderFootSupportTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,RiderFootSupport;
type
  TSurface=class
    Calls:Integer;
    Lost,Kerb:Boolean;
    Edge,Deck,Width,Grade:Single;
    function Height(X,Z,ReferenceY:Single;out Y:Single):Boolean;
  end;
var A,B:TSurface;Patch:TFootPatch;Checks:Integer;D,X,Y,Z,P:TVector3;

function TSurface.Height(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Inc(Calls);Y:=Deck+X*Grade;
  Result:=not Lost;
  if Kerb and (X>=Edge)and(X<=Edge+Width)then Y:=Y+0.15;
end;

procedure Check(OK:Boolean;const Info:string);
begin
  Inc(Checks);if not OK then raise Exception.Create(Info)
end;

function Fit(M:TSurface;Epoch:QWord=1):Boolean;
begin
  Result:=Patch.Fit(P,X,Y,Z,@M.Height,Epoch,D);
end;

function WorldAtShoe:TVector3;
begin Result:=P+X*D.X+Y*D.Y+Z*D.Z end;

procedure Frame(Angle:Single);
begin
  X:=Vector3(Cos(Angle),Sin(Angle),0);
  Y:=Vector3(-X.Y,X.X,0);
  Z:=Vector3(0,0,1);
end;

procedure Launch;
var I,Side,Spin:Integer;R,L,Arm:TVector3;Phase,A:Single;
begin
  for I:=-180 to 180 do
  for Side:=0 to 1 do
  for Spin:=-1 to 1 do if Spin<>0 then begin
    R:=Vector3(0.165*Cos(DegToRad(I)),0.165*Sin(DegToRad(I)),0.12);
    L:=-R;
    Check(LaunchCrankPhase(R,L,Side,1-Side,Spin,Phase),'initial contact phase');
    Check((Phase>=0)and(Phase<1),'normalized initial phase');
    if Side=0 then Arm:=R else Arm:=L;
    A:=ArcTan2(Arm.Y,Arm.X)+Spin*Phase*2*Pi;
    Check((Abs(Sin(A)-0.5)<2e-6)and(Cos(A)>0.86),'launch pedal is forward and up');
  end;
  Check(not LaunchCrankPhase(R,L,0,0,-1,Phase),'pedalling');
  Check(not LaunchCrankPhase(R,L,1,1,-1,Phase),'straddling');
  Check(not LaunchCrankPhase(R,L,1,0.2,-1,Phase),'transferring');
  Check(not LaunchCrankPhase(R,L,1,0,0,Phase),'no drive');
  Check(not LaunchCrankPhase(R,TVector3.Zero,1,0,-1,Phase),'no arm');
end;

procedure Cache;
var I,C:Integer;
begin
  Frame(0);P:=Vector3(0,0.076,0);A.Deck:=0;B.Deck:=0.01;
  Check(Fit(A),'initial hit');
  Check(Abs(WorldAtShoe.Y)<0.00001,'shoe over flat ground');
  C:=A.Calls;
  for I:=1 to 20000 do
  begin
    P.Y:=0.076+Sin(I*0.17)*0.004;
    Check(Fit(A),'stationary reuse');
    Check(Abs(WorldAtShoe.Y)<0.00001,'movement in Y should preserve support')
  end;
  Check(A.Calls=C,'stationary calls');
  P.X:=0.03;P.Z:=0.03;
  Check(Fit(A)and(A.Calls=C),'diagonal within 5 cm');
  P.X:=0.04;P.Z:=0.04;
  Check(Fit(A)and(A.Calls>C),'diagonal outside 5 cm');
  C:=A.Calls;A.Deck:=0.03;
  Check(Fit(A,2)and(A.Calls>C),'reload');
  Check(Abs(WorldAtShoe.Y-0.03)<0.00001,'reloaded level');
  Check(Fit(B,2)and(B.Calls>0),'different source');
  Check(Abs(WorldAtShoe.Y-0.01)<0.00001,'new source height');
  A.Lost:=True;
  Check(not Fit(A,3),'missing patch');
  Check(D.LengthSqr=0,'miss retained previous displacement');
  A.Lost:=False;
  Check(Fit(A,3),'retry');
  A.Deck:=1.6;
  Check(not Fit(A,4),'overhead floor');
  Check(not Patch.Fit(P,X,Y,Z,nil,4,D),'disconnected');
  A.Deck:=0;
end;

procedure Edge;
var I,C:Integer;Q:TVector3;Height:Single;
begin
  Patch.Clear;A.Kerb:=True;A.Edge:=0;A.Width:=0.16;
  for I:=-280 to 380 do
  begin
    Frame(0.155*Cos(I/40));
    P:=Vector3(I*0.001,0.075,0);
    C:=A.Calls;
    Check(Fit(A),'kerb support');
    Check(A.Calls-C<=69,'bounded shoe search');
    Q:=WorldAtShoe;
    Check(A.Height(Q.X,Q.Z,0,Height),'reference query');
    Check((Q.Y>=Height-0.0001)and(Q.Y<=Height+0.0001),
      Format('unloaded toe at %.3f, y %.5f vs %.5f',[Q.X,Q.Y,Height]));
    Check(Abs(Q.X-P.X)<0.151,'large step');
    Check(Abs(Q.Z-P.Z)<0.0001,'unrequested lateral movement');
    C:=A.Calls;Check(Fit(A)and(A.Calls=C),'unchanged curb probe');
  end;
  A.Kerb:=False;
end;

begin
  A:=TSurface.Create;B:=TSurface.Create;
  try
    Launch;Cache;Edge;
    Writeln('RIDER_FOOT_SUPPORT_OK checks=',Checks);
  finally A.Free;B.Free end;
end.

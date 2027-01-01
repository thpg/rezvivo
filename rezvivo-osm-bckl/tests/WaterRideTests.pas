program WaterRideTests;

{$mode objfpc}{$H+}

uses SysUtils,Math,CastleVectors,GameWaterRide;

type
  TChannel=class
    LowX,HighX,HalfWidth,Slope:Single;
    Missing,Bridge:Boolean;
    Calls:Integer;
    function Contact(X,Z,ReferenceY:Single;out Height:Single;out Water:Boolean):Boolean;
  end;

function TChannel.Contact(X,Z,ReferenceY:Single;out Height:Single;out Water:Boolean):Boolean;
begin
  Inc(Calls);
  Water:=(X>=LowX) and (X<=HighX) and (Abs(Z-Slope*X)<HalfWidth);
  Height:=0;
  if Bridge and (ReferenceY>1) and (Abs(Z)<4) then begin
    Height:=4;Water:=False;
  end;
  Result:=not Missing;
end;

var Channel:TChannel;Ride,Saved:TWaterRide;I,J:Integer;Checks:Integer;

procedure Check(Valid:Boolean;const MessageText:string);
begin
  Inc(Checks);
  if not Valid then raise Exception.Create(MessageText);
end;

procedure Step(X:Single;Z:Single=0;Y:Single=0;Seconds:Single=0.05;Ice:Boolean=False);
begin
  Ride.Update(Vector3(X,Y,Z),Vector3(1,0,0),Seconds,Ice,@Channel.Contact);
end;

procedure ChannelTests;
var X:Single;
begin
  Channel.LowX:=0;Channel.HighX:=100;Channel.HalfWidth:=50;
  for I:=-200 to -1 do Step(I*0.1);
  Check(not Ride.OnWater,'land');
  Check(Channel.Calls<48,'dry road must not query every frame');
  for I:=0 to 40 do begin
    Step(I*0.1);
    Check(not Ride.OnWater,'shoreline or slow approach');
  end;
  for I:=41 to 64 do Step(I*0.1);
  Check(Ride.OnWater,'launch beyond the bank');
  Saved:=Ride;
  for I:=1 to 12 do Step(6.4,0,0,0);
  Check(Ride.OnWater,'paused');
  Channel.Missing:=True;
  for I:=1 to 6 do Step(6.4+I*0.1);
  Check(Ride.OnWater,'short tile handover');
  for I:=1 to 23 do Step(7+I*0.1);
  Check(not Ride.OnWater,'stale water');
  Channel.Missing:=False;Ride:=Saved;
  for I:=1 to 28 do Step(6.4-I*0.25);
  Check(Ride.OnWater,'do not toggle on the first dry contact');
  for I:=29 to 33 do Step(6.4-I*0.25);
  Check(not Ride.OnWater,'back on shore');
  Ride:=Saved;
  Step(7,0,0,0,True);
  Check(not Ride.OnWater,'ice switch while paused');
  Step(22,0,0,0);
  Check(Ride.OnWater,'resume in open water while paused');
  Step(22,0,4);
  Check(not Ride.OnWater,'last support is an elevated deck');
  for I:=1 to 25 do Step(22+I*0.25,0,4);
  Check(not Ride.OnWater,'no launch above a missing deck');
  Step(22,0,0);
  Check(Ride.OnWater,'open water after changing level');
  Step(1,0,4);
  Check(not Ride.OnWater,'seek resets wet distance');
  Channel.Bridge:=True;
  for I:=1 to 200 do begin
    Step(I*0.44,0,4);
    Check(not Ride.OnWater,'bridge deck');
  end;
  Channel.Bridge:=False;
  for J:=0 to 2 do begin
    Channel.HighX:=0.8+J*2;
    Ride.Reset;
    for I:=-20 to 90 do begin
      Step(I*0.09);
      Check(not Ride.OnWater,'puddle or short crossing');
    end;
  end;
  Channel.HighX:=100;Channel.HalfWidth:=2.25;
  for J:=0 to 2 do begin
    Channel.Slope:=0.05*J;Ride.Reset;
    for I:=-1 to 220 do begin
      X:=I*0.18;Step(X,X*Channel.Slope);
      Check(not Ride.OnWater,'riding along a narrow stream');
    end;
  end;
  Channel.HalfWidth:=50;Channel.Slope:=0;
  Ride.Reset;
  Step(-1);
  for I:=1 to 125 do begin
    X:=2.75+0.20*Cos(I*0.12);
    Ride.Update(Vector3(X,0,0.2*Sin(I*0.12)),Vector3(0,0,1),0.05,False,@Channel.Contact);
    Check(not Ride.OnWater,'turning near the bank must not count as a crossing');
  end;
  for J:=1 to 3 do begin
    Ride.Reset;
    for I:=-48 to 90 do Step(I*0.11*J,0,0,0.016*J);
    Check(Ride.OnWater,'normal speeds at different frame rates');
    for I:=91 to 950 do Step(I*0.11*J,0,0,0.016*J);
    Check(not Ride.OnWater,'leave the second bank');
  end;
  Ride:=Saved;Ride.Update(Vector3(0,0,0),Vector3(1,0,0),0.01,False,nil);
  Check(not Ride.OnWater,'world detached');
end;

begin
  Channel:=TChannel.Create;
  try ChannelTests finally Channel.Free end;
  WriteLn(Checks,' water ride checks passed');
end.

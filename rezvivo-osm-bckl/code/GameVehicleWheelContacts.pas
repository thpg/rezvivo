unit GameVehicleWheelContacts;

{ Wheel tracks belong to one visible vehicle. No map objects or scene graph
  nodes are retained here. The body springs follow the road plane, while
  each tyre remains on its current support, including on the trailing arc. }
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
interface
uses CastleVectors,Osm3dVehicleRig,Osm3dWheelProfile;

type
  TVehicleRoadFrame=record
    Right,Up,Forward:TVector3;
    procedure SetAngles(Pitch,Roll:Single);
    function Rotate(const P:TVector3):TVector3;inline;
  end;

  TVehicleWheelContact=record
    Track:TWheelTrack;
    Run:TWheelRun;
    Leader:Integer;
    Foot,Tangent:TVector3;
    SteerSin,SteerCos,Scale:Single;
    function Fit(const Wheel:TVehicleWheelDefinition;const Frame:TVehicleRoadFrame;
      const Position,Direction,Right:TVector3;Height:Single;out Offset:Single):Boolean;
  end;
  TVehicleWheelContacts=record
    Wheels:array of TVehicleWheelContact;
    procedure Clear;
    procedure Prepare(const Rig:TVehicleRigDefinition);
    function Sample(I:Integer;const Surface:TWheelSurface;
      const Rig:TVehicleRigDefinition;const Frame:TVehicleRoadFrame;
      const Position,Direction,Right,Local:TVector3;Steer:Single;Straight:Boolean;
      out Y:Single;var Queries:Integer):Boolean;
  end;

implementation
uses Math;

procedure TVehicleRoadFrame.SetAngles(Pitch,Roll:Single);
var SP,CP,SR,CR:Single;
begin
  { Same order as VehicleRotation. Parent supplies world yaw. }
  SinCos(Pitch,SP,CP);SinCos(Roll,SR,CR);
  Right:=Vector3(CR,SR*CP,SR*SP);
  Up:=Vector3(-SR,CR*CP,CR*SP);
  Forward:=Vector3(0,-SP,CP);
end;

function TVehicleRoadFrame.Rotate(const P:TVector3):TVector3;
begin Result:=Right*P.X+Up*P.Y+Forward*P.Z end;

procedure TVehicleWheelContacts.Clear;
begin Wheels:=nil end;

procedure TVehicleWheelContacts.Prepare(const Rig:TVehicleRigDefinition);
var I,J:Integer;X,Best:Single;
begin
  if Length(Wheels)=Rig.Count then Exit;
  SetLength(Wheels,Rig.Count);
  for I:=0 to Rig.Count-1 do begin
    Wheels[I].Leader:=-1;
    Best:=WheelPointRadius;
    for J:=0 to Rig.Count-1 do begin
      if(Rig.Wheels[J].Pivot.Z<Rig.FrontZ-0.1)or
        (Rig.Wheels[J].Pivot.Z<Rig.Wheels[I].Pivot.Z+0.3)then Continue;
      X:=Abs(Rig.Wheels[J].Pivot.X-Rig.Wheels[I].Pivot.X);
      if X>Best then Continue;
      Best:=X;Wheels[I].Leader:=J;
    end;
  end;
end;

function TVehicleWheelContacts.Sample(I:Integer;const Surface:TWheelSurface;
  const Rig:TVehicleRigDefinition;const Frame:TVehicleRoadFrame;
  const Position,Direction,Right,Local:TVector3;Steer:Single;Straight:Boolean;
  out Y:Single;var Queries:Integer):Boolean;
var Front:PWheelTrack;P,D,Axle:TVector3;T:TWheelTouch;Advance:Single;N:QWord;
begin
  with Wheels[I]do begin
    Front:=nil;
    if Straight and(Leader>=0)then Front:=@Wheels[Leader].Track;
    SinCos(Steer,SteerSin,SteerCos);
    Axle:=Frame.Right*SteerCos-Frame.Forward*SteerSin;
    { A banked wheel still rolls in its own plane. Its along-track
      section has full horizontal radius and a shorter vertical radius. }
    Scale:=Sqrt(Max(0.01,1-Sqr(Axle.Y)));
    Tangent:=Vector3(-Axle.Z/Scale,0,Axle.X/Scale);
    Foot:=Local;
    P:=Position+Right*Local.X+Direction*Local.Z;
    D:=Right*Tangent.X+Direction*Tangent.Z;
    N:=Track.Stats.Sweeps;
    Result:=Track.Scan(Surface,P,D,Rig.Wheels[I].Radius,Front,Run);
    Inc(Queries,Integer(Track.Stats.Sweeps-N));
    Advance:=TVector3.DotProduct(Frame.Up,Tangent)*Rig.Wheels[I].Pivot.Y;
    Result:=Result and Run.Support(Advance,T,Scale)and(Abs(T.AxleY-Position.Y)<3);
    if Result then Y:=T.AxleY-Frame.Up.Y*Rig.Wheels[I].Pivot.Y
    else Run.Profile:=nil;
  end;
end;

function TVehicleWheelContact.Fit(const Wheel:TVehicleWheelDefinition;
  const Frame:TVehicleRoadFrame;const Position,Direction,Right:TVector3;
  Height:Single;out Offset:Single):Boolean;
var Hub,Axle,P,D:TVector3;Along,U,H,Need,Gain:Single;I:Integer;T:TWheelTouch;
begin
  Result:=False;
  if Run.Profile=nil then Exit;
  Hub:=Frame.Rotate(Wheel.Pivot);
  Axle:=Frame.Right*SteerCos-Frame.Forward*SteerSin;
  Scale:=Sqrt(Max(0.01,1-Sqr(Axle.Y)));
  if (Run.Mesh<>nil)and(Run.Mesh^.Count>0)then begin
    Foot:=Hub-Frame.Up*Wheel.Pivot.Y;
    Tangent:=Vector3(-Axle.Z/Scale,0,Axle.X/Scale);
    P:=Position+Right*Foot.X+Direction*Foot.Z;
    P.Y:=P.Y+Height+Foot.Y;
    D:=Right*Tangent.X+Direction*Tangent.Z;
    Track.AlignDisc(Run,P,D,Axle.Y/Scale);
  end;
  Along:=TVector3.DotProduct(Hub-Foot,Tangent);
  U:=TVector3.DotProduct(Frame.Up,Tangent);
  H:=Position.Y+Height+Hub.Y;Offset:=0;
  { Travel along the suspension changes both hub height and its position
    on a step. Re-evaluate the same cached section, never the map. }
  for I:=0 to 3 do begin
    if not Run.Support(Along+U*Offset,T,Scale)then Exit;
    Need:=T.AxleY-(H+Frame.Up.Y*Offset);
    if Abs(Need)<0.00005 then Break;
    Gain:=Max(0.25,Frame.Up.Y-U*T.Grade);
    Offset:=EnsureRange(Offset+Need/Gain,-0.16,0.16);
    if Abs(U)<0.00001 then Break;
  end;
  Result:=True;
end;
end.

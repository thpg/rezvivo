program RiderPedalContactTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils,Math,CastleVectors,TripoRig,RiderTripo;

var Checks:Integer;
procedure Check(Value,Expected:Single;const Where:string);
begin
  Inc(Checks);
  if Abs(Value-Expected)>0.00001 then
    raise Exception.CreateFmt('%s got %.8f, expected %.8f',[Where,Value,Expected]);
end;

procedure Sweep(const RigForward,RollAxis:TTripoVec3;Yaw:Single);
var Rig:TMatrix4;Axis:TVector2;Delta:TTripoVec4;
    Angle,Lean,Free,Goal:Single;K,L,J:Integer;
begin
  for L:=-3 to 2 do begin
    Lean:=L*0.17;
    Rig:=TranslationMatrix(Vector3(-0.15,0.44,0.02))*
      RotationMatrix(Vector4(0,0,1,Lean))*RotationMatrix(Vector4(0,1,0,Yaw));
    for K:=-16 to 16 do begin
      Angle:=K*0.071;
      Delta:=QuatFromAxisAngle(RollAxis.X,RollAxis.Y,RollAxis.Z,Angle);
      for J:=0 to 4 do begin
        Free:=0.25*J;
        Axis:=RiderSoleAxis(Rig,RigForward,Delta,Free);
        Goal:=(Angle+Lean)*(1-Free);
        Check(Axis.X,Cos(Goal),'forward');
        Check(Axis.Y,Sin(Goal),'up');
        Check(Axis.Length,1,'unit');
      end;
    end;
  end;
end;

begin
  Sweep(V3(1,0,0),V3(0,0,1),0);
  Sweep(V3(0,0,1),V3(-1,0,0),Pi/2);
  WriteLn('PASS pedal direction in both rig conventions, ',Checks,' checks');
end.

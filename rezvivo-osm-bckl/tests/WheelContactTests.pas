program WheelContactTests;
{$mode objfpc}{$H+}

uses SysUtils, Math, CastleVectors, GameWheelContacts;

var
  Contacts: TWheelContacts;
  Centers, Axes, View: TMatrix4;
  C, A, F, R: TVector3;
  D: Single;
  I, J, Checks: Integer;

procedure Check(OK: Boolean; const Msg: string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg);
end;

procedure Add(const P, Offset: TVector3);
begin
  Contacts.Add(TVector3.Zero, Vector3(0,0,-1), P+Offset, P-Offset);
end;

begin
  Contacts := Default(TWheelContacts);
  C := Vector3(0,0,-2);
  A := Vector3(0.5,0,0);
  Add(C,TVector3.Zero);
  Add(C,A*2);
  Add(-C,A);
  Add(Vector3(0,0,-WheelFadeRange),A);
  Add(Vector3(99,0,0),A);
  Check(Contacts.Count=0,'invalid, far or facing away');
  Add(C,A);
  Add(C,-A);
  Check(Contacts.Count=1,'deduplication');
  Add(Vector3(0,0,-11.5),A);
  Add(Vector3(0,0,-12),A);
  Contacts.Pack(TMatrix4.Identity,Centers,Axes);
  Check(Centers.Columns[0].W=1,'close pair must not fade');
  Check(Abs(Centers.Columns[1].W-0.5)<1e-5,'halfway fade');
  Check(Centers.Columns[2].W<0.5,'fade order');
  Check(Centers.Columns[3].W=0,'trailing slots');
  for I:=10 downto 1 do Add(Vector3(0,0,-I),A);
  Check(Contacts.Count=4,'budget');
  Contacts.Pack(TMatrix4.Identity,Centers,Axes);
  for I:=0 to 3 do
    Check(Abs(Centers.Columns[I].Z+I+1)<0.00001,'nearest four and visible');
  View:=TMatrix4.Identity;
  View.Columns[0]:=Vector4(0,0,-1,0);
  View.Columns[2]:=Vector4(1,0,0,0);
  View.Columns[3]:=Vector4(2,-1,0,1);
  for I:=0 to 23 do
    for J:=-6 to 6 do
    begin
      Contacts:=Default(TWheelContacts);
      D:=I*Pi/12;
      A:=Vector3(0.51*Cos(D),0.017*J,0.51*Sin(D));
      C:=Vector3(-3,J*0.09,-I*0.17);
      Add(C,A);
      Contacts.Pack(View,Centers,Axes);
      with Centers.Columns[0] do C:=Vector3(X,Y,Z);
      with Axes.Columns[0] do A:=Vector3(X,Y,Z)*W;
      F:=Vector3(-3+0.51*Cos(D),J*0.107,-I*0.17+0.51*Sin(D));
      R:=Vector3(-3-0.51*Cos(D),J*0.073,-I*0.17-0.51*Sin(D));
      Check((View.MultPoint(F)-(C+A)).Length<0.00001,'front support');
      Check((View.MultPoint(R)-(C-A)).Length<0.00001,'rear support');
    end;
  Contacts:=Default(TWheelContacts);
  Contacts.Pack(View,Centers,Axes);
  Check(TMatrix4.PerfectlyEquals(Centers,TMatrix4.Zero),'stale centre');
  Check(TMatrix4.PerfectlyEquals(Axes,TMatrix4.Zero),'stale axis');
  WriteLn('PASS ', Checks, ' wheel contact checks');
end.

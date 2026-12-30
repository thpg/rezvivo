unit Osm3dSignalArm;
{$mode objfpc}{$H+}
{ Extra approach head over wide, signal-controlled lanes. Keep pole, head
  and node identity in the ordinary static tile batches. }
interface

uses CastleVectors, Osm3dGeomMesh;

type
  TSignalArm=record
    Reach:TVector3;   { curb to the overhead head in render space }
  end;
  PSignalArm=^TSignalArm;

function PlanSignalArm(DX,DZ,Offset,EastScale,Width:Single;Flags:LongWord):TSignalArm;
procedure AppendSignalArm(Metal,Faces:TMesh;const Base:TVector3;
  const Arm:TSignalArm;const Cells:TVector4);

implementation
uses Math,Osm3dStreetLamps,Osm3dVehicleData;

function PlanSignalArm(DX,DZ,Offset,EastScale,Width:Single;Flags:LongWord):TSignalArm;
var R:TVector3;Span:Single;
begin
  Result:=Default(TSignalArm);
  if (Width<11.5) or (EastScale<=0) or (Abs(Offset)<Width*0.5) or
    ((Flags and (TRAFFIC_BRIDGE or TRAFFIC_TUNNEL or TRAFFIC_ROUNDABOUT))<>0) then Exit;
  { ModelX is scaled only once, on insertion. Never project through the
    centreline into a competing arm from the opposite verge. }
  R:=Vector3(DZ*EastScale,0,-DX)*Offset;
  Span:=Min(6.6,R.Length-1.6);
  if Span>3.5 then Result.Reach:=VecNormalize(R)*Span
end;

procedure AppendSignalArm(Metal,Faces:TMesh;const Base:TVector3;
  const Arm:TSignalArm;const Cells:TVector4);
const HH=0.56; HW=0.215; HD=0.135;
var H,Up,R,N,Root,Tip:TVector3;U0,U1:Single;
  procedure Panel(const Normal,Right,Top:TVector3;D:Single;Lens:Boolean);
  var P:TVector3;B:Integer;
  begin
    P:=H+Normal*D;
    if Lens then begin
      { The source atlas has red at V=0. Same node id and U band as
        the corresponding axis on the lower four-sided head. }
      B:=Faces.AddVertex(P-Right-Top,Normal,Vector2(U0,1));
      Faces.AddVertex(P+Right-Top,Normal,Vector2(U1,1));
      Faces.AddVertex(P+Right+Top,Normal,Vector2(U1,0));
      Faces.AddVertex(P-Right+Top,Normal,Vector2(U0,0));
      Faces.AddQuad(B,B+1,B+2,B+3)
    end else begin
      B:=Metal.AddVertex(P-Right-Top,Normal);
      Metal.AddVertex(P+Right-Top,Normal);
      Metal.AddVertex(P+Right+Top,Normal);
      Metal.AddVertex(P-Right+Top,Normal);
      Metal.AddQuad(B,B+1,B+2,B+3)
    end
  end;
begin
  if (Faces=nil) or (Metal=nil) or (Arm.Reach.LengthSqr<1) then Exit;
  Up:=Vector3(0,1,0);
  R:=VecNormalize(Arm.Reach);
  N:=Vector3(-R.Z,0,R.X);
  H:=Base+Arm.Reach+Up*6.15;
  Root:=Base+Up*5.25;
  Tip:=H-Up*0.48;
  AppendPostTube(Metal,[Base+Up*4.08,Root+Up*0.15],0.070,0.062);
  AppendPostTube(Metal,[Root,Tip],0.065,0.042);
  AppendPostTube(Metal,[Root-Up*0.58,Root+(Tip-Root)*0.27],0.033,0.03,6);
  AppendPostTube(Metal,[Root-Up*0.12,Root+Up*0.11],0.083,0.083);
  if Abs(N.Z)>=Abs(N.X) then begin U0:=Cells.Z;U1:=Cells.W end
  else begin U0:=Cells.X;U1:=Cells.Y end;
  Panel(N,R*HW,Up*HH,HD,True);
  Panel(-N,-R*HW,Up*HH,HD,True);
  Panel(R,-N*HD,Up*HH,HW,False);
  Panel(-R,N*HD,Up*HH,HW,False);
  Panel(Up,R*HW,-N*HD,HH,False);
  Panel(-Up,R*HW,N*HD,HH,False);
end;

end.

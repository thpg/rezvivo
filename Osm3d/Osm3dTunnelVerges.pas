unit Osm3dTunnelVerges;
{$mode objfpc}{$H+}

{ An upper street can run along the outside of an open cut. The terrain
  under its verge follows the deep road, so it cannot define the visible
  top of the cut. Build a short cross section from the actual edge of the
  nominated upper pavement to the back of the retaining wall. }
interface

uses CastleVectors, Osm3dGroundSurfaceQuery, Osm3dLandmarkMesh;

type
  TUpperVerge = record
    Outer,Outward,Back,Kerb:TVector3;
    RoadY:Single;
    Valid:Boolean;
  end;

function UpperVerge(Query:TGroundSurfaceQuery;const Ways:array of Int64;
  const Outer,Outward:TVector3;RoadY:Single):TUpperVerge;
procedure EmitUpperVerge(var Mesh:TPlacedMesh;const A,B:TUpperVerge);

procedure EmitVergeRun(var Mesh:TPlacedMesh;Query:TGroundSurfaceQuery;
  const Ways:array of Int64;const A,B:TUpperVerge);

implementation

uses Math, Osm3dGroundComposite;

const
  Up:TVector3=(X:0;Y:1;Z:0);

function UpperVerge(Query:TGroundSurfaceQuery;const Ways:array of Int64;
  const Outer,Outward:TVector3;RoadY:Single):TUpperVerge;
const
  Step=0.25;
  Reach=9.0;
var
  I:Integer;
  L,R,T,Upper:Single;
  Hit:TSurfaceHit;

  function Sample(S:Single):Boolean;
  var P:TVector3;
  begin
    P:=Outer+Outward*S;
    Result:=Query.Sample(P.X,P.Z,Hit);
  end;

  function Street:Boolean;
  var K:Integer;
  begin
    if (Hit.Owner<=0) or not (Hit.MaterialId in
      [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then Exit(False);
    for K:=0 to High(Ways) do if Ways[K]=Hit.Owner then Exit(True);
    Result:=False;
  end;

begin
  Result:=Default(TUpperVerge);
  Result.Outer:=Outer;Result.Outward:=Outward;Result.RoadY:=RoadY;
  if (Length(Ways)=0) or (Query=nil) or (Outer.Y-RoadY<0.6) then Exit;
  R:=0;
  repeat
    R:=R+Step;
    if R>Reach then Exit;
    if not Sample(R) then Continue;
    if Street then Break;
    { Never bridge an intervening road, path, rail line or water. }
    if Hit.MaterialId in [GROUND_MAT_WATER,GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_DIRT] then Exit;
  until False;
  L:=R-Step;
  for I:=1 to 7 do begin
    T:=(L+R)*0.5;
    if Sample(T) and Street then R:=T else L:=T;
  end;
  if (R<0.085) or not Sample(R+0.02) or not Street then Exit;
  Upper:=Hit.Position.Y;
  if (Upper<RoadY+0.4) or (Upper<Outer.Y-4) or (Upper>Outer.Y+1.6) or
     not Sample(R+0.54) or not Street or (Abs(Hit.Position.Y-Upper)>0.20) then Exit;
  { A slight crossfall drains towards the street. Keep the kerb face in
    the wall batch, entirely outside the motor tube and its cycle route. }
  Result.Kerb:=Outer+Outward*(R+0.012);
  Result.Kerb.Y:=Upper+0.12;
  Result.Back:=Outer-Outward*0.012;
  Result.Back.Y:=Result.Kerb.Y+Min(0.10,R*0.02);
  Result.Valid:=True;
end;

function Compatible(const A,B:TUpperVerge):Boolean;
var Back,Front:TVector3;Len:Single;
  function Advances(const N:TVector3):Boolean;
  var U,V:Single;
  begin
    { Project both edges on the tangent perpendicular to the search
      direction. A near-right-angle return is legitimate, a folded
      quad is not. Strip tests the actual edge between the endpoints. }
    U:=Back.X*N.Z-Back.Z*N.X;
    V:=Front.X*N.Z-Front.Z*N.X;
    Result:=(Abs(U)>=0.20*Len) and (U*V>=0.15*Sqr(U)) and (U*V<=2.4*Sqr(U))
  end;
begin
  Result:=False;
  if not (A.Valid and B.Valid) then Exit;
  Back:=B.Back-A.Back;Back.Y:=0;Len:=Back.Length;
  if Len<0.002 then Exit;
  Front:=B.Kerb-A.Kerb;
  Result:=(Abs(Front.Y)<=0.19*Len+0.08) and
    (TVector3.DotProduct(A.Outward,B.Outward)>0.92) and
    Advances(A.Outward) and Advances(B.Outward)
end;

procedure EmitUpperVerge(var Mesh:TPlacedMesh;const A,B:TUpperVerge);
var N,F:TVector3;Len:Single;
begin
  if not Compatible(A,B) then Exit;
  Len:=(B.Back-A.Back).Length;
  { The vertical kerb must turn with the actual pavement return. }
  N:=Vector3(B.Kerb.Z-A.Kerb.Z,0,A.Kerb.X-B.Kerb.X).Normalize;
  if TVector3.DotProduct(N,A.Outward)<0 then N:=-N;
  F:=Up*0.30;
  Mesh.Face(A.Back,B.Back,B.Kerb,A.Kerb,Up,$a19b92,ARCH_CLADDING,
    Max(1,Round(Len/1.45)),Max(1,Round((A.Kerb-A.Back).Length/1.45)));
  Mesh.Face(A.Kerb,B.Kerb,B.Kerb-F,A.Kerb-F,N,$79776f);
end;

procedure EmitVergeRun(var Mesh:TPlacedMesh;Query:TGroundSurfaceQuery;
  const Ways:array of Int64;const A,B:TUpperVerge);
const
  EdgeError=0.045;
  MinRun=0.007;

  procedure CloseEnd(const P:TUpperVerge;const Toward:TVector3);
  var F:TVector3;
  begin
    if not P.Valid then Exit;
    F:=Up*Max(0.30,P.Back.Y-P.RoadY+0.12);
    Mesh.Face(P.Back,P.Kerb,P.Kerb-F,P.Back-F,Toward,$807b74);
  end;

  procedure Strip(const L,R:TUpperVerge;Remain:Integer);
  var C:TUpperVerge;Span,N,Mid,Err:TVector3;Run:Single;
  begin
    Span:=R.Outer-L.Outer;Span.Y:=0;Run:=Span.Length;
    if Run<0.0001 then Exit;
    if (Remain=0) or (Run<MinRun) then begin
      { At a sharp return the remaining uncertainty is below one
        centimetre. End the solid kerb at an incompatible height. }
      if L.Valid and R.Valid and Compatible(L,R) then EmitUpperVerge(Mesh,L,R)
      else begin
        Span:=Span/Run;
        CloseEnd(L,Span);CloseEnd(R,-Span)
      end;
      Exit
    end;
    N:=L.Outward+R.Outward;
    if N.LengthSqr<1 then Exit;
    Mid:=(L.Outer+R.Outer)*0.5;
    C:=UpperVerge(Query,Ways,Mid,N.Normalize,(L.RoadY+R.RoadY)*0.5);
    if not (L.Valid or C.Valid or R.Valid) then Exit;
    if L.Valid and C.Valid and R.Valid and Compatible(L,R) then begin
      Err:=C.Kerb-(L.Kerb+R.Kerb)*0.5;
      if Err.LengthSqr<=Sqr(EdgeError) then begin
        EmitUpperVerge(Mesh,L,R);
        Exit
      end
    end;
    Strip(L,C,Remain-1);
    Strip(C,R,Remain-1);
  end;

begin
  if (Query=nil) or (Length(Ways)=0) or (A.Outward.LengthSqr<0.5) or
     (B.Outward.LengthSqr<0.5) then Exit;
  { Subdivide only the stretches where the edge is curved or changes
    street. Straight spans keep the same two faces as a plain verge. }
  Strip(A,B,11)
end;


end.

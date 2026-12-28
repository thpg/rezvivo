unit Osm3dWalkFittings;
{$mode objfpc}{$H+}

{ Handrails and tread edges share the street furniture atlas and mesh.
  Keep their construction out of the walkable surface and the traffic graph. }
interface

uses CastleVectors,Osm3dGeomMesh;

type
  TWalkPart=record
    Id:Int64;
    A,B,C,D:TVector3;
    Radius:Single;
    Cell:Integer;
    Caps:Boolean
  end;
  PWalkFittings=^TWalkFittings;
  TWalkFittings=record
    Items:array of TWalkPart;
    Count:Integer
  end;

procedure WalkBar(var Plan:TWalkFittings;Id:Int64;const A,B:TVector3;Radius:Single;Caps:Boolean=False);
procedure WallHandrail(var Plan:TWalkFittings;Id:Int64;const A,B,OA,OB:TVector3);
procedure StairEdge(var Plan:TWalkFittings;Id:Int64;const A,B,NextA,NextB:TVector3;
  Mark:Boolean);
procedure EmitWalkFittings(var Plan:TWalkFittings;var Mesh:TMesh);

implementation

uses Math,Osm3dRoadFurniture;

procedure Add(var Plan:TWalkFittings;const Part:TWalkPart);
begin
  if Length(Plan.Items)=Plan.Count then SetLength(Plan.Items,2*Plan.Count+64);
  Plan.Items[Plan.Count]:=Part;Inc(Plan.Count)
end;

procedure WalkBar(var Plan:TWalkFittings;Id:Int64;const A,B:TVector3;Radius:Single;Caps:Boolean=False);
var Part:TWalkPart;
begin
  if (B-A).LengthSqr<0.0004 then Exit;
  Part:=Default(TWalkPart);Part.Id:=Id;Part.A:=A;Part.B:=B;
  Part.Radius:=Radius;Part.Caps:=Caps;Add(Plan,Part)
end;

procedure WallHandrail(var Plan:TWalkFittings;Id:Int64;const A,B,OA,OB:TVector3);
var P,Q,R,S,T,U:TVector3;I,N:Integer;K:Single;
begin
  P:=A+(A-OA)*0.68;P.Y:=A.Y+0.89;
  Q:=B+(B-OB)*0.68;Q.Y:=B.Y+0.89;
  if (Q-P).LengthSqr<0.0004 then Exit;
  WalkBar(Plan,Id,P,Q,0.024,True);
  N:=Max(1,Ceil((Q-P).Length/1.65));
  for I:=1 to N do begin
    K:=(I-0.5)/N;
    R:=P+(Q-P)*K;S:=A+(B-A)*K;T:=OA+(OB-OA)*K;
    U:=R;U.Y-=0.20;
    S+= (T-S)*0.20;S.Y:=U.Y;
    WalkBar(Plan,Id,R,U,0.013);
    WalkBar(Plan,Id,U,S,0.013)
  end
end;

procedure StairEdge(var Plan:TWalkFittings;Id:Int64;const A,B,NextA,NextB:TVector3;
  Mark:Boolean);
var Part:TWalkPart;D,E:TVector3;Band:Single;
begin
  D:=NextA-A;E:=NextB-B;D.Y:=0;E.Y:=0;
  if (D.LengthSqr<0.004) or (E.LengthSqr<0.004) or ((B-A).LengthSqr<0.16) then Exit;
  Part:=Default(TWalkPart);Part.Id:=Id;
  if Mark then begin Band:=0.058;Part.Cell:=SIGN_YELLOW end
  else begin Band:=0.028;Part.Cell:=SIGN_METAL end;
  { A narrow raised nosing at the front of a real tread. }
  Part.A:=A+(B-A)*0.036;Part.B:=B+(A-B)*0.036;
  Part.A.Y+=0.008;Part.B.Y+=0.008;
  Part.C:=Part.B+E.Normalize*Band;Part.D:=Part.A+D.Normalize*Band;
  Add(Plan,Part)
end;

procedure EmitWalkFittings(var Plan:TWalkFittings;var Mesh:TMesh);
const Up:TVector3=(X:0;Y:1;Z:0);
var I,J:Integer;Old:Int64;UV:TVector2;
begin
  if Plan.Count=0 then Exit;
  if Mesh=nil then Mesh:=TMesh.Create('road_furniture');
  Old:=Mesh.CurrentOsmId;
  try
    for I:=0 to Plan.Count-1 do with Plan.Items[I] do begin
      Mesh.CurrentOsmId:=Id;
      if Radius>0 then begin
        FurnitureTube(Mesh,A,B,Radius,IfThen(Radius>=0.02,6,4),Caps);
        Continue
      end;
      J:=Mesh.VertexCount;UV:=RoadFurnitureUV(Cell,0.5,0.5);
      Mesh.AddVertex(A,Up,UV);Mesh.AddVertex(B,Up,UV);
      Mesh.AddVertex(C,Up,UV);Mesh.AddVertex(D,Up,UV);
      if TVector3.CrossProduct(B-A,C-A).Y>0 then Mesh.AddQuad(J,J+1,J+2,J+3)
      else Mesh.AddQuad(J,J+3,J+2,J+1)
    end
  finally
    Mesh.CurrentOsmId:=Old;
    Plan.Items:=nil;Plan.Count:=0
  end
end;
end.

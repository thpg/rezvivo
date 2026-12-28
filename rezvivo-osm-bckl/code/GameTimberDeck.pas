unit GameTimberDeck;
{$mode objfpc}{$H+}

interface

uses Osm3dGeomMesh;

type
  TTimberCoordinates = array of Single;

{ One set of metric coordinates per top vertex. Recover the board dimensions
  once on the loading worker. Also works on legacy decks with world UVs. }
procedure BuildTimberCoordinates(const Mesh:TMesh; out Data:TTimberCoordinates);

implementation

uses Math, CastleVectors;

procedure BuildTimberCoordinates(const Mesh:TMesh; out Data:TTimberCoordinates);
var
  Tri,K,J,V:Integer;
  Indices:TMeshIndexArray;
  A,B,C,P:TVector3;
  X,Z,W,L:Single;
begin
  Data:=nil;
  SetLength(Data,Mesh.VertexCount*4);
  Indices:=Mesh.Indices;
  for Tri:=0 to Mesh.TriangleCount-1 do begin
    J:=3*Tri;
    if (Mesh.VertexAt[Indices[J]].Normal.Y<0.98) or
       (Mesh.VertexAt[Indices[J+1]].Normal.Y<0.98) or
       (Mesh.VertexAt[Indices[J+2]].Normal.Y<0.98) then Continue;
    A:=Mesh.VertexAt[Indices[J]].Position;
    B:=Mesh.VertexAt[Indices[J+1]].Position;
    C:=Mesh.VertexAt[Indices[J+2]].Position;
    { Each diagonal triangle of an axis-aligned deck board spans the full
      rectangle. Neighbouring boards have separate UVs at shared corners. }
    X:=Min(A.X,Min(B.X,C.X));
    Z:=Min(A.Z,Min(B.Z,C.Z));
    W:=Max(A.X,Max(B.X,C.X))-X;
    L:=Max(A.Z,Max(B.Z,C.Z))-Z;
    if (W<0.09) or (W>0.60) or (L<0.12) or (L>7.5) then Continue;
    for K:=J to J+2 do begin
      V:=Indices[K];
      P:=Mesh.VertexAt[V].Position;
      Data[4*V]:=P.X-X;
      Data[4*V+1]:=P.Z-Z;
      Data[4*V+2]:=W;
      Data[4*V+3]:=L;
    end;
  end;
end;

end.

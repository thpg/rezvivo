unit GameWristWatch;
{$mode objfpc}{$H+}
interface
uses Classes,CastleScene;
function CreateWristWatch(Owner:TComponent):TCastleScene;

implementation
uses Math,CastleVectors,X3DNodes;

{ One instance source for the whole population. Local +Y follows the
  forearm towards the hand and +Z is the back of the hand. All dimensions
  below are in millimetres. No texture, per-wearer scene or animation. }
function CreateWristWatch(Owner:TComponent):TCastleScene;
const Steps=20;
var Root:TX3DRootNode;Shape:TShapeNode;Mat:TMaterialNode;
    Mesh:TIndexedTriangleSetNode;Coord:TCoordinateNode;Color:TColorNode;
    Points,Colors:array[0..Steps*9+8]of TVector3;
    Indices:array[0..Steps*15+11]of Integer;
    N,M,I:Integer;A,B:Single;Strap,Edge,Glass:TVector3;
  procedure Vertex(const P,C:TVector3);
  begin Points[N]:=P*0.001;Colors[N]:=C;Inc(N) end;
  procedure Tri(I,J,K:Integer);
  begin Indices[M]:=I;Indices[M+1]:=J;Indices[M+2]:=K;Inc(M,3) end;
  procedure Quad(const P,Q,R,S,C:TVector3);
  var K:Integer;
  begin
    K:=N;Vertex(P,C);Vertex(Q,C);Vertex(R,C);Vertex(S,C);
    Tri(K,K+1,K+2);Tri(K,K+2,K+3);
  end;
  function Band(T,Y:Single):TVector3;
  begin Result:=Vector3(28.0*Sin(T),Y,24.5*Cos(T)) end;
  function Bezel(T,Radius,H:Single):TVector3;
  begin Result:=Vector3(Radius*Cos(T),Radius*Sin(T),H) end;
  procedure Hand(X,Y,H,W:Single;const C:TVector3);
  var S,T,V:TVector3;
  begin
    S:=Vector3(0,0,H);T:=Vector3(X,Y,H);
    V:=Vector3(Y,-X,0).Normalize*W;
    Quad(S-V,S+V,T+V,T-V,C);
  end;
begin
  N:=0;M:=0;
  Strap:=Vector3(0.071,0.091,0.112);Edge:=Vector3(0.205,0.224,0.244);Glass:=Vector3(0.033,0.058,0.081);
  for I:=0 to Steps-1 do begin
    A:=I*(2*Pi/Steps);B:=(I+1)*(2*Pi/Steps);
    Quad(Band(A,-10),Band(B,-10),Band(B,10),Band(A,10),Strap);
    Quad(Bezel(A,19,19),Bezel(B,19,19),Bezel(B,18.3,28),Bezel(A,18.3,28),Edge);
  end;
  Vertex(Vector3(0,0,28.25),Glass);
  for I:=0 to Steps-1 do Vertex(Bezel(I*2*Pi/Steps,18.25,28.25),Glass);
  for I:=0 to Steps-1 do Tri(Steps*8,Steps*8+1+I,Steps*8+1+(I+1) mod Steps);
  Hand(-8,5,28.55,1.35,Vector3(0.88,0.91,0.95));
  Hand(12,7,28.70,0.91,Vector3(0.97,0.71,0.29));
  Result:=TCastleScene.Create(Owner);
  try
    Root:=TX3DRootNode.Create;Shape:=TShapeNode.Create;
    Coord:=TCoordinateNode.Create;Color:=TColorNode.Create;
    Coord.SetPoint(Slice(Points,N));Color.SetColor(Slice(Colors,N));
    Mesh:=TIndexedTriangleSetNode.Create;
    Mesh.Coord:=Coord;Mesh.Color:=Color;Mesh.ColorPerVertex:=True;
    Mesh.Solid:=False;Mesh.SetIndex(Slice(Indices,M));
    Mat:=TMaterialNode.Create;Mat.DiffuseColor:=Vector3(1,1,1);
    Shape.Appearance:=TAppearanceNode.Create;Shape.Appearance.Material:=Mat;
    Shape.Geometry:=Mesh;Root.AddChildren(Shape);
    Result.Load(Root,True);
    Result.Collides:=False;Result.Pickable:=False;Result.ProcessEvents:=False;
  except Result.Free;raise end;
end;
end.

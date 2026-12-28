program RoadFacetTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGroundComposite,Osm3dRoadFacets;
var Tests:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Tests);
  if not Value then raise Exception.Create(Why);
end;
function Fixed(Ctx:Pointer;P:Integer):Boolean;
begin Result:=P<PInteger(Ctx)^ end;
function Area(const A,B,C:TVector3):Double;
begin Result:=(B.Z-A.Z)*(C.X-A.X)-(B.X-A.X)*(C.Z-A.Z) end;
procedure Panel(Mode:Integer);
var G:TGroundCompositeMesh;A,B,C,D,E,F,I,J,Id,Altered,Swaps,Pin:Integer;
    Altitude,Sum,Peak:Double;U,V,T,N:TVector3;Original:array of TVector3;
    function Corner(X,Y,Z:Single;Way:Int64;Shift:Single=0):Integer;
    begin
      Result:=G.AddCompVert(G.Pool.Add(Vector3(X,Y,Z),Vector3(0,1,0)),Vector2(Shift+Z/6,X/4),Way,25);
    end;
begin
  G:=TGroundCompositeMesh.Create;
  try
    Altitude:=0.012;
    if Mode=4 then Altitude:=0.00015;
    if Mode=7 then Altitude:=0.32;
    A:=Corner(0,42,0,9);
    B:=Corner(5,42.2,0,9);
    C:=Corner(2,42.08+Altitude,-0.015625,9);
    Id:=9;
    if Mode=1 then Id:=10;
    D:=Corner(2,42.08,2,Id);
    E:=B;F:=A;
    if Mode in [1,2] then begin
      E:=Corner(5,42.2,0,Id,-16*Ord(Mode=2));
      F:=Corner(0,42,0,Id,-16*Ord(Mode=2));
    end;
    G.AppendTriangle(A,B,C,42);
    if not (Mode in [5,6,7]) then G.AppendTriangle(E,F,D,42+Ord(Mode=3));
    Pin:=0;
    if Mode in [5,7] then Pin:=2;
    if Mode=6 then Pin:=4;
    SetLength(Original,G.Pool.Count);
    for I:=0 to High(Original) do Original[I]:=G.Pool.PositionOf(I);
    Swaps:=TriangulateRoadGrades(G,Altered,@Fixed,@Pin);
    Check(Swaps=Ord(Mode=0),'unexpected diagonal, case '+IntToStr(Mode));
    Check((Altered>0)=(Mode in [1,2,3,5,7]),'height solver, case '+IntToStr(Mode));
    Check(G.TriangleCount=2-Ord(Mode in [5,6,7]),'changed triangle budget');
    Check(G.Pool.Count=Length(Original),'extra vertices');
    Sum:=0;Peak:=0;
    for I:=0 to G.TriangleCount-1 do begin
      U:=G.PositionOf(G.Indices[3*I]);
      V:=G.PositionOf(G.Indices[3*I+1]);
      T:=G.PositionOf(G.Indices[3*I+2]);
      N:=TVector3.CrossProduct(V-U,T-U);
      Check(N.Y>0,'flipped winding');
      Peak:=Max(Peak,Hypot(N.X,N.Z)/N.Y);
      Sum+=Area(U,V,T);
      for J:=0 to 2 do
        Check(G.OsmIdOf(G.Indices[3*I+J])=9+Ord((I=1)and(Mode=1)),'mixed material owner');
    end;
    Check(Abs(Sum-(0.078125+10*Ord(G.TriangleCount=2)))<0.00001,'coverage');
    if Mode<6 then Check(Peak<0.16,'vertical needle, case '+IntToStr(Mode));
    for I:=0 to High(Original) do begin
      U:=G.Pool.PositionOf(I);V:=Original[I];
      Check((U.X=V.X) and (U.Z=V.Z),'footprint');
      if (I<Pin) or (Altered=0) then Check(U.Y=V.Y,'fixed bank');
      Check(Abs(U.Y-V.Y)<0.0451,'height change limit');
    end;
    if Mode in [1,2,3] then begin
      { An unconstrained edge and its tip share only the residual. The
        weighted orthogonal projection must conserve their mean grade. }
      Sum:=0;
      for I:=0 to High(Original) do
        Sum+=G.Pool.PositionOf(I).Y-Original[I].Y;
      Check(Abs(Sum)<0.00001,'unbalanced projection');
      Check(Abs((G.Pool.PositionOf(0).Y-Original[0].Y)*2-
                (G.Pool.PositionOf(1).Y-Original[1].Y)*3)<0.00002,
        'unbalanced chord weights');
    end;
    if Mode<7 then begin
      Check(TriangulateRoadGrades(G,Altered,@Fixed,@Pin)=0,'unstable diagonal');
      Check(Altered=0,'height drift on repeated build');
    end;
  finally G.Free end;
end;
var Mode:Integer;
begin
  for Mode:=0 to 7 do Panel(Mode);
  WriteLn('PASS road facets ',Tests);
end.

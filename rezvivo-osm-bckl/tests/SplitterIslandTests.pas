program SplitterIslandTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGroundComposite, Osm3dGeomRoads,
     Osm3dRoadSurface, Osm3dVehicleData, Osm3dSplitterIslands;
var Tests:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Tests);
  if not Value then raise Exception.Create(Why)
end;
function Plane(X,Z:Double):Double;
begin Result:=23+0.035*X-0.027*Z end;
function Area(const A,B,C:TVector3):Double;
begin Result:=(B.Z-A.Z)*(C.X-A.X)-(B.X-A.X)*(C.Z-A.Z) end;

{ A wedge cut out of sloping asphalt. Every road vertex, including
  the new nose, must extend the same plane within float precision. }
procedure Wedge(Mode:Integer);
var G:TGroundCompositeMesh;R:TRoadCenterlineSegArray;
    X,Z:array[0..5] of Single;
    I,J,K,L,N,M,PoolN,Walls,Bare,Matches,Cnt,Shaped,Bottom:Integer;
    Id:Int64;Key:Int64;A,B,C:TVector3;H,D,Total,Expected,Rise:Double;
    LabelS:string;
    function Corner(P,Mat:Integer;Way:Int64):Integer;
    begin
      Result:=G.AddCompVert(G.Pool.Add(Vector3(X[P],Plane(X[P],Z[P]),Z[P]),Vector3(0,1,0)),
        Vector2(X[P]/6,Z[P]/4),Way,Mat)
    end;
    function Pool(T,S:Integer):Integer;
    begin Result:=G.Verts[G.Indices[3*T+S]].PoolIdx end;
    function SumArea:Double;
    var T:Integer;
    begin
      Result:=0;
      for T:=0 to G.TriangleCount-1 do begin
        A:=G.PositionOf(G.Indices[3*T]);B:=G.PositionOf(G.Indices[3*T+1]);
        C:=G.PositionOf(G.Indices[3*T+2]);D:=Area(A,B,C);
        Check(D>0,'flipped or degenerate triangle'+LabelS);Result+=D
      end
    end;
begin
  LabelS:=' in case '+IntToStr(Mode);
  G:=TGroundCompositeMesh.Create;
  try
    H:=4;
    if Mode=1 then H:=8;
    if Mode=10 then H:=2;
    if Mode=11 then H:=16;
    X[0]:=0;Z[0]:=0;X[1]:=0;Z[1]:=H;X[2]:=H;Z[2]:=0;
    if Mode=12 then begin X[2]:=0.6;Z[1]:=11 end;
    X[3]:=-3;Z[3]:=H*0.5;X[4]:=H;Z[4]:=H;X[5]:=H*0.5;Z[5]:=-3;
    M:=GROUND_MAT_TERRAIN;Id:=0;
    if Mode=2 then M:=GROUND_MAT_PAVEMENT;
    if Mode=3 then Id:=246;
    G.AppendTriangle(Corner(0,M,Id),Corner(1,M,Id),Corner(2,M,Id),42);
    SetLength(R,3);
    for I:=0 to 2 do begin
      J:=(I+1) mod 3;Id:=50+I;
      R[I].WayId:=Id;R[I].X0:=X[I];R[I].Z0:=Z[I];R[I].X1:=X[J];R[I].Z1:=Z[J];
      R[I].Traffic.Flags:=TRAFFIC_MOTOR;
      if ((Mode<>4) and (I=0)) or (Mode=5) then
        R[I].Traffic.Flags:=R[I].Traffic.Flags or TRAFFIC_ROUNDABOUT;
      R[I].Surface.Asphalt:=ROAD_SURFACE_ASPHALT;
      M:=25;Key:=42;
      if I=2 then case Mode of
        6: M:=GROUND_MAT_ROAD_FOOTWAY;
        7: Continue;
        8: R[I].IsBridge:=True;
        9: R[I].Surface.Asphalt:=ROAD_SURFACE_CONCRETE;
        13: R[I].Traffic.Flags:=0;
        14: Key:=43
      end;
      if Mode=15 then Key:=43;
      G.AppendTriangle(Corner(J,M,Id),Corner(I,M,Id),Corner(3+I,M,Id),Key)
    end;
    Expected:=SumArea;PoolN:=G.Pool.Count;N:=G.TriangleCount;Bottom:=G.VertexCount;
    Shaped:=BuildSplitterIslands(G,R);
    Check(Shaped=Ord(Mode in [0,1]),'eligibility'+LabelS);
    Total:=SumArea;
    Check(Abs(Total-Expected)<0.0005,'area changed'+LabelS);
    if Shaped=0 then begin
      Check((N=G.TriangleCount) and (PoolN=G.Pool.Count) and
        (Bottom=G.VertexCount),'rejected input changed'+LabelS);Exit
    end;
    Walls:=0;Bare:=0;Rise:=0;
    for I:=0 to G.TriangleCount-1 do begin
      Check(G.TriTileKeyOf(I)=42,'tile key');
      for J:=0 to 2 do begin
        K:=G.Indices[3*I+J];A:=G.PositionOf(K);M:=G.MatIdOf(K);
        D:=A.Y-Plane(A.X,A.Z);
        if M=25 then begin
          Check(Abs(D)<0.00015,'new vertex changed road grade');
          Check((G.OsmIdOf(K)>=50) and (G.OsmIdOf(K)<=52),'road owner')
        end else begin
          Check(((Mode=0) and (M=GROUND_MAT_PAVEMENT)) or
                ((Mode=1) and (M=GROUND_MAT_GRASS)),'interior finish');
          Check(G.OsmIdOf(K)=0,'synthetic polygon claimed an OSM id');
          Rise:=Max(Rise,D);Inc(Bare)
        end;
        Matches:=0;
        for L:=0 to G.TriangleCount-1 do for Cnt:=0 to 2 do
          if (Pool(I,J)=Pool(L,(Cnt+1) mod 3)) and
             (Pool(I,(J+1) mod 3)=Pool(L,Cnt)) then Inc(Matches);
        Check(Matches<=1,'nonmanifold edge');
        if Matches=0 then Inc(Walls)
      end
    end;
    Check(Walls=6,'split or orphaned edge inside island');
    Check((Bare>=90) and (Rise>0.065) and (Rise<0.15),'infill level or tessellation');
    Check(BuildSplitterIslands(G,R)=0,'second pass changed shape')
  finally G.Free end
end;
var Mode:Integer;
begin
  for Mode:=0 to 15 do Wedge(Mode);
  WriteLn('PASS SplitterIslandTests ',Tests)
end.

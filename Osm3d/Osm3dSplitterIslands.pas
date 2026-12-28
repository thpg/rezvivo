unit Osm3dSplitterIslands;

{$mode objfpc}{$H+}

{ Shape the splitter between a roundabout, an entry and an exit during
  assembly of the OSM road mesh. Split the already graded edges
  without changing their profile before deriving the final normals. Require a
  completely enclosed, untagged patch. No island is inferred from proximity
  alone. The visible curb and wheel contacts then use the normal boundary. }
interface

uses Osm3dGroundComposite, Osm3dGeomRoads;

function BuildSplitterIslands(G:TGroundCompositeMesh;
  const Roads:TRoadCenterlineSegArray):Integer;

implementation

uses Math, Generics.Collections, CastleVectors, Osm3dGenerationProgress, Osm3dVehicleData, Osm3dRoadSurface;

const
  MaxEdges=80;
  MaxFaces=144;
  MinArea=2.6;
  MaxArea=86.0;
  MaxPerimeter=43.0;
  Snap=0.055;
type
  TIndices=array of Integer;
  TEdge=record
    A,B,C,Tri:Integer; { roadway vertices in the soil loop's order }
    Ring:Boolean
  end;
  TEdges=array of TEdge;
  TPoint=record
    P:TVector2;
    Pool,Cut:Integer;
    Ratio,S,Y:Single
  end;
  TCorner=record
    Tip:Integer;
    Before,After:Single;
    Curve:TIndices
  end;
  TPiece=record A,B,C,Edge:Integer end;
  TPlanner=object
    G:TGroundCompositeMesh;
    E:TEdges;
    P:array of TPoint;
    Tris:array of TPiece;
    Inner:TIndices;
    Corner:array[0..2] of TCorner;
    Perimeter,Sign,Area2:Double;
    N,Mat:Integer;
    function Add(const V:TVector2;Edge:Integer=-1;T:Single=0):Integer;
    function At(S:Double):Integer;
    function Measure:Boolean;
    function RoundTips:Boolean;
    function FillTip(const Arc:TIndices;Edge:Integer):Boolean;
    function Plan:Boolean;
    procedure Apply(const Old:TIndices;Key:Int64);
  end;

function Cross(const A,B:TVector2):Double;inline;
begin
  Result:=Double(A.X)*B.Y-Double(A.Y)*B.X
end;
function Dot(const A,B:TVector2):Double;inline;
begin
  Result:=Double(A.X)*B.X+Double(A.Y)*B.Y
end;
function Len(const A:TVector2):Double;inline;
begin
  Result:=Sqrt(Dot(A,A))
end;
procedure Push(var L:TIndices;K:Integer);inline;
var J:Integer;
begin
  J:=Length(L);SetLength(L,J+1);L[J]:=K
end;
function TPlanner.Add(const V:TVector2;Edge:Integer;T:Single):Integer;
begin
  Result:=Length(P);SetLength(P,Result+1);
  P[Result].P:=V;P[Result].Pool:=-1;P[Result].Cut:=Edge;P[Result].Ratio:=T
end;

function TPlanner.At(S:Double):Integer;
var J,K:Integer;D,F:Double;
begin
  if S<0 then S+=Perimeter;
  if S>=Perimeter then S-=Perimeter;
  J:=N-1;while (J>0) and (P[J].S>S) do Dec(J);
  K:=(J+1) mod N;
  if K=0 then D:=Perimeter-P[J].S else D:=P[K].S-P[J].S;
  if S-P[J].S<Snap then Exit(J);
  if P[J].S+D-S<Snap then Exit(K);
  F:=(S-P[J].S)/D;
  Result:=Add(P[J].P+(P[K].P-P[J].P)*Single(F),J,F);
  P[Result].S:=S;P[Result].Y:=P[J].Y*(1-F)+P[K].Y*F
end;

function TPlanner.Measure:Boolean;
var J,K,C:Integer;U,V:TVector2;D,Angle,R,HalfAngle,Gap:Double;
    HasRing,Branch:Boolean;
begin
  Result:=False;N:=Length(E);
  if (N<3) or (N>MaxEdges) then Exit;
  Perimeter:=0;Area2:=0;HasRing:=False;Branch:=False;
  SetLength(P,N);
  for J:=0 to N-1 do begin
    with G.PositionOf(E[J].A) do begin P[J].P:=Vector2(X,Z);P[J].Y:=Y end;
    P[J].Pool:=G.Verts[E[J].A].PoolIdx;P[J].Cut:=-1;
    if E[J].Ring then HasRing:=True else Branch:=True;
    if G.TriTileKeyOf(E[J].Tri)<>G.TriTileKeyOf(E[0].Tri) then Exit
  end;
  if not (HasRing and Branch) then Exit;
  for J:=0 to N-1 do begin
    K:=(J+1) mod N;
    D:=Len(P[J].P-P[K].P);if D<0.012 then Exit;
    P[J].S:=Perimeter;Perimeter+=D;
    Area2+=Cross(P[J].P-P[0].P,P[K].P-P[0].P)
  end;
  if (Perimeter>MaxPerimeter) or (Abs(Area2)<2*MinArea) or
     (Abs(Area2)>2*MaxArea) or (Abs(Area2)<0.054*Sqr(Perimeter)) then Exit;
  Sign:=1;if Area2<0 then Sign:=-1;
  Area2:=Abs(Area2);
  { A small paved splitter has a tighter nose than a planted one.
    Accommodate gentle bends between the three prominent corners. }
  Mat:=GROUND_MAT_PAVEMENT;
  if Area2>32 then Mat:=GROUND_MAT_GRASS;
  R:=EnsureRange(0.33+0.091*Sqrt(Area2*0.5),0.44,0.93);
  C:=0;
  for J:=0 to N-1 do begin
    { The integer carve sometimes takes a single 1/64 m step across
      a long edge. Measure the direction beyond the step. Keep the
      original sample for the matching triangles on both sides. }
    K:=(J+N-1) mod N;
    while Len(P[K].P-P[J].P)<0.12 do K:=(K+N-1) mod N;
    U:=P[K].P-P[J].P;
    K:=(J+1) mod N;
    while Len(P[K].P-P[J].P)<0.12 do K:=(K+1) mod N;
    V:=P[K].P-P[J].P;
    Angle:=ArcTan2(Sign*Cross(V,U),-Dot(U,V));
    if Abs(Angle)<0.47 then Continue;
    if (Angle<0.87) or (Angle>2.76) or (C=3) then Exit;
    HalfAngle:=0.5*Angle;
    D:=R*Tan(HalfAngle);
    Corner[C].Tip:=J;
    Corner[C].Before:=P[J].S-D;Corner[C].After:=P[J].S+D;Inc(C)
  end;
  if C<>3 then Exit;
  for J:=0 to 2 do begin
    Gap:=Corner[(J+1) mod 3].Before-Corner[J].After;
    if J=2 then Gap+=Perimeter;
    if Gap<0.26 then Exit
  end;
  Result:=True
end;

procedure Between(const P:array of TPoint;N,A,B:Integer;var OutList:TIndices);
var J:Integer;
begin
  if P[A].Cut<0 then J:=A else J:=P[A].Cut;
  if (P[A].Cut>=0) and (P[A].Cut=P[B].Cut) and (P[A].S<P[B].S) then Exit;
  repeat
    J:=(J+1) mod N;
    if J=B then Exit;
    Push(OutList,J)
  until J=P[B].Cut
end;

function TPlanner.RoundTips:Boolean;
var J,K,A,B,D,M,Steps:Integer;O,X,Y:TVector2;
    W,T,F0,F1,F2,Angle,LA,LB:Double;
begin
  Result:=False;
  for J:=0 to 2 do with Corner[J] do begin
    A:=At(Before);B:=At(After);
    O:=P[Tip].P;X:=P[A].P-O;Y:=P[B].P-O;
    LA:=Len(X);LB:=Len(Y);
    if (LA<0.24) or (LB<0.24) or (Sign*Cross(Y,X)<0.035) then Exit;
    Angle:=ArcTan2(Sign*Cross(Y,X),-Dot(X,Y));
    if (Angle<0.83) or (Angle>2.77) or
       (Min(LA,LB)/Tan(Angle*0.5)<0.33) then Exit;
    { Rational quadratic with the original apex as control point. Use
      one sequence for the apron cut, the island and the curb contact. }
    Steps:=Ceil(Angle/0.314);
    W:=Cos(Angle*0.5);SetLength(Curve,Steps+1);Curve[0]:=A;Curve[Steps]:=B;
    for K:=1 to Steps-1 do begin
      T:=K/Steps;F0:=Sqr(1-T);F1:=2*T*(1-T)*W;F2:=Sqr(T);
      Curve[K]:=Add(O+(X*Single(F0)+Y*Single(F2))/Single(F0+F1+F2));
      P[Curve[K]].Y:=(P[A].Y*F0+P[Tip].Y*F1+P[B].Y*F2)/(F0+F1+F2)
    end
  end;
  Inner:=nil;
  for J:=0 to 2 do with Corner[J] do begin
    K:=(J+1) mod 3;
    for A in Curve do Push(Inner,A);
    Between(P,N,Curve[High(Curve)],Corner[K].Curve[0],Inner)
  end;
  M:=Length(Inner);
  for J:=0 to M-1 do begin
    A:=Inner[(J+M-1) mod M];B:=Inner[J];D:=Inner[(J+1) mod M];
    X:=P[B].P-P[A].P;Y:=P[D].P-P[B].P;
    if (Len(X)<0.04) or (Dot(X,Y)<0.79*Len(X)*Len(Y)) then Exit
  end;
  Result:=True
end;

{ A cap is bounded by the original road edges and a concave arc. Keep
  even collinear perimeter samples so there can be no hanging vertices. }
function TPlanner.FillTip(const Arc:TIndices;Edge:Integer):Boolean;
var L:TIndices;J,K,H,I,A,B,C,U,V,Best:Integer;
    Quality,Score,Ar:Double;O,X,Y,D:TVector2;
begin
  Result:=False;L:=nil;Push(L,Arc[0]);
  Between(P,N,Arc[0],Arc[High(Arc)],L);
  for K:=High(Arc) downto 1 do Push(L,Arc[K]);
  H:=Length(L);
  while H>2 do begin
    Quality:=0;Best:=-1;
    for J:=0 to H-1 do begin
      A:=L[(J+H-1) mod H];B:=L[J];C:=L[(J+1) mod H];
      O:=P[A].P;X:=P[B].P-O;Y:=P[C].P-O;
      Ar:=Sign*Cross(X,Y);if Ar<0.000035 then Continue;
      Score:=Ar/(Dot(X,X)+Dot(Y,Y)+Dot(X-Y,X-Y));
      if Score<=Quality then Continue;
      K:=0;
      while K<H do begin
        I:=L[K];
        if (I<>A) and (I<>B) and (I<>C) then begin
          D:=P[I].P-O;
          if (Sign*Cross(X,D)>= -1e-6) and (Sign*Cross(D,Y)>= -1e-6) and
             (Sign*Cross(Y-X,D-X)>= -1e-6) then Break
        end;
        Inc(K)
      end;
      if K>=H then begin Quality:=Score;Best:=J end
    end;
    if Best<0 then Exit;
    U:=Length(Tris);SetLength(Tris,U+1);
    Tris[U].A:=L[(Best+H-1) mod H];Tris[U].B:=L[Best];
    Tris[U].C:=L[(Best+1) mod H];Tris[U].Edge:=Edge;
    Dec(H);for V:=Best to H-1 do L[V]:=L[V+1]
  end;
  Result:=True
end;

function TPlanner.Plan:Boolean;
var I,J,T,F,M:Integer;Centroid,X,Y:TVector2;Total,Ar,H,D,Sum,Rise:Double;
    Inset:TIndices;
begin
  Result:=False;
  if not Measure or not RoundTips then Exit;
  Centroid:=Vector2(0,0);Total:=0;
  for I:=0 to N-1 do begin
    X:=P[I].P-P[0].P;Y:=P[(I+1) mod N].P-P[0].P;
    Centroid+= (X+Y)*Single(Cross(X,Y)*Sign/(Area2*3))
  end;
  Centroid+=P[0].P;M:=Add(Centroid);
  F:=Length(Inner);SetLength(Inset,F);
  H:=0;Sum:=0;
  for I:=0 to F-1 do begin
    X:=P[Inner[I]].P-Centroid;Y:=P[Inner[(I+1) mod F]].P-Centroid;
    if Sign*Cross(X,Y)<0.40*Len(Y-X) then Exit;
    D:=0.5*Len(Y-X);
    H+=D*(P[Inner[I]].Y+P[Inner[(I+1) mod F]].Y);Sum+=2*D
  end;
  { Finish the surface just below the rim. The rise lies inside
    the curb footprint, whose full height is 15 centimetres. }
  if Mat=GROUND_MAT_PAVEMENT then Rise:=0.119 else Rise:=0.077;
  P[M].Y:=H/Sum+Rise;
  for I:=0 to F-1 do begin
    T:=Inner[I];X:=Centroid-P[T].P;
    D:=0.188/Len(X);
    Inset[I]:=Add(P[T].P+X*Single(D));
    P[Inset[I]].Y:=(P[T].Y+Rise)*(1-D)+P[M].Y*D
  end;
  SetLength(Tris,3*F);
  for I:=0 to F-1 do begin
    J:=(I+1) mod F;
    with Tris[3*I] do begin A:=Inner[I];B:=Inner[J];C:=Inset[J];Edge:=-1 end;
    with Tris[3*I+1] do begin A:=Inner[I];B:=Inset[J];C:=Inset[I];Edge:=-1 end;
    with Tris[3*I+2] do begin A:=Inset[I];B:=Inset[J];C:=M;Edge:=-1 end
  end;
  for I:=0 to 2 do begin
    T:=Corner[I].Tip;
    if E[T].Ring then T:=(T+N-1) mod N;
    if not FillTip(Corner[I].Curve,T) then Exit
  end;
  for I:=0 to High(Tris) do with Tris[I] do begin
    Ar:=Sign*Cross(P[B].P-P[A].P,P[C].P-P[A].P);
    if Ar<=0 then Exit;
    Total+=Ar
  end;
  Result:=Abs(Total-Area2)<0.0015+0.0004*Perimeter
end;

procedure TPlanner.Apply(const Old:TIndices;Key:Int64);
var VPool:TVertexPool;I,J,U,V,W,F,Index:Integer;
    Interior:TIndices;
  function CompVertex(Id,FromEdge:Integer):Integer;
  var UV:TVector2;Origin:Integer;Offset:TVector2;
  begin
    if FromEdge<0 then begin
      if Interior[Id]=0 then
        Interior[Id]:=G.AddCompVert(P[Id].Pool,P[Id].P*0.25,0,Mat)+1;
      Exit(Interior[Id]-1)
    end;
    { The small apron at the old tip is part of the unmarked mouth.
      Give it a nonsingular local UV frame, even when the adjoining
      triangle is very thin. The aggregate itself uses world metres. }
    Origin:=E[FromEdge].A;Offset:=P[Id].P-P[FromEdge].P;
    UV:=Vector2(ROAD_JUNCTION_UV_SHIFT+0.25+Offset.X*0.048,
      G.UVOf(Origin).Y+Offset.Y*0.10);
    Result:=G.AddCompVert(P[Id].Pool,UV,G.OsmIdOf(Origin),G.MatIdOf(Origin))
  end;
  procedure SplitRoad(Edge:Integer);
  var I,J,K,Last,Cut,A,B,C:Integer;Rate,Next:Single;UV:TVector2;
  begin
    A:=E[Edge].A;B:=E[Edge].B;C:=E[Edge].C;
    Rate:=0;Last:=A;
    repeat
      Next:=1;Cut:=-1;
      for I:=N to High(P) do
        if (P[I].Cut=Edge) and (P[I].Ratio>Rate) and (P[I].Ratio<Next) then begin
          Next:=P[I].Ratio;Cut:=I
        end;
      if Cut<0 then Break;
      UV:=G.UVOf(A)*(1-Next)+G.UVOf(B)*Next;
      K:=G.AddCompVert(P[Cut].Pool,UV,G.OsmIdOf(A),G.MatIdOf(A));
      { A shallow bend can have one road triangle tangent to two
        consecutive borders. The second cut belongs to the piece
        still carrying that border, with its new opposite vertex. }
      if Last=A then for J:=Edge+1 to N-1 do
        if (E[J].Tri=E[Edge].Tri) and (E[J].B=A) then begin
          E[J].Tri:=G.TriangleCount;E[J].C:=K
        end;
      G.AppendTriangle(K,Last,C,Key);
      Last:=K;Rate:=Next
    until False;
    if Last<>A then begin
      G.SetTriangle(E[Edge].Tri,B,Last,C);
      for J:=Edge+1 to N-1 do
        if (E[J].Tri=E[Edge].Tri) and (E[J].A=B) then E[J].C:=Last
    end
  end;
begin
  { The composite can contain millions of vertices. Do not double its
    storage or build a map-wide weld hash for a few dozen new points. }
  G.ReserveDetail(3*Length(Tris)+6,Length(Tris)+6,Length(P));
  VPool:=TVertexPool.Create(0.0001,-1,Length(P));
  try
    for J:=N to High(P) do P[J].Pool:=G.Pool.Count+
      VPool.Add(Vector3(P[J].P.X,P[J].Y,P[J].P.Y),Vector3(0,1,0));
    G.Pool.AbsorbRaw(VPool)
  finally VPool.Free end;
  for I:=0 to N-1 do SplitRoad(I);
  SetLength(Interior,Length(P));
  for Index:=0 to High(Tris) do begin
    F:=Tris[Index].Edge;
    U:=CompVertex(Tris[Index].A,F);V:=CompVertex(Tris[Index].B,F);W:=CompVertex(Tris[Index].C,F);
    if Index<Length(Old) then G.SetTriangle(Old[Index],U,V,W)
    else G.AppendTriangle(U,V,W,Key)
  end
end;

type
  TKind=(Bare,Ribbon,Circle);
  TFace=record
    Tri:Integer;
    Next:array[0..2] of Integer;
    Kind:TKind;
    Seen:Boolean
  end;

function BuildSplitterIslands(G:TGroundCompositeMesh;
  const Roads:TRoadCenterlineSegArray):Integer;
type TLookup=specialize TDictionary<Int64,Boolean>;
var
  ID:TLookup;
  RoadsInRing:TLookup;
  Edges:TEdges;
  Head,Front:TIndices;
  F:array of TFace;
  Ready:array of record Planner:TPlanner;Old:TIndices;Key:Int64 end;
  MinX,MinZ,MaxX,MaxZ:Single;
  GX,GZ,H,B:Integer;
  Grid:array of Boolean;
  I,J,T,V,A,L,FaceCount:Integer;
  Tag:TKind;
  Source:Int64;
  Allowed:Boolean;
  P:TVector3;

  function Vertex(Tri,K:Integer):Integer;inline;
  begin Result:=G.Indices[3*Tri+K] end;
  function Pool(Tri,K:Integer):Integer;inline;
  begin Result:=G.Verts[G.Indices[3*Tri+K]].PoolIdx end;

  { Find the other face on the same welded edge. A map cut or a
    walking route does not count as a closing side of the island. }
  function Across(Self,Start,Finish:Integer;out Match:Integer):Integer;
  var Link,Index,K:Integer;
  begin
    Result:=-1;Link:=Head[Finish]-1;
    while Link>=0 do begin
      Index:=Link div 3;K:=Link mod 3;Link:=F[Index].Next[K]-1;
      if (Self<>Index) and (Pool(F[Index].Tri,(K+1) mod 3)=Start) then begin
        if Result>=0 then Exit(-1);
        Result:=Index;Match:=K
      end
    end
  end;

  procedure TryComponent(Root:Integer);
  var First,Last,Cur,Tri,K,Side,Near,Next,Node,Count,Pass,Index,Match:Integer;
      Valid:Boolean;Boundary:TEdge;Old:TIndices;Planner:TPlanner;Key:Int64;
    procedure Visit(Face:Integer);inline;
    begin
      if F[Face].Seen then Exit;
      F[Face].Seen:=True;Front[Last]:=Face;Inc(Last)
    end;
  begin
    First:=0;Last:=0;Count:=0;Valid:=True;
    Key:=G.TriTileKeyOf(F[Root].Tri);Visit(Root);
    while First<Last do begin
      Cur:=Front[First];Inc(First);Tri:=F[Cur].Tri;
      if (Last>MaxFaces) or (G.TriTileKeyOf(Tri)<>Key) then Valid:=False;
      for K:=0 to 2 do begin
        Side:=(K+1) mod 3;
        Near:=Across(Cur,Pool(Tri,K),Pool(Tri,Side),Match);
        if Near<0 then begin Valid:=False;Continue end;
        if F[Near].Kind=Bare then Visit(Near)
        else if Valid then begin
          if (Count=MaxEdges) or (G.TriTileKeyOf(F[Near].Tri)<>Key) then begin Valid:=False;Continue end;
          with Edges[Count] do begin
            Tri:=F[Near].Tri;Ring:=F[Near].Kind=Circle;
            A:=Vertex(Tri,(Match+1) mod 3);B:=Vertex(Tri,Match);
            C:=Vertex(Tri,(Match+2) mod 3)
          end;
          Inc(Count)
        end
      end
    end;
    if not Valid or (Count<3) then Exit;
    { Order one closed loop. Reject multiple loops and pinches. }
    for Pass:=1 to Count do begin
      Node:=G.Verts[Edges[Pass-1].B].PoolIdx;
      Next:=-1;
      for Index:=0 to Count-1 do if G.Verts[Edges[Index].A].PoolIdx=Node then begin
        if Next>=0 then Exit;
        Next:=Index
      end;
      if Pass=Count then begin if Next<>0 then Exit;Break end;
      if Next<Pass then Exit;
      Boundary:=Edges[Next];Edges[Next]:=Edges[Pass];Edges[Pass]:=Boundary
    end;
    Planner:=Default(TPlanner);Planner.G:=G;Planner.E:=Copy(Edges,0,Count);
    if not Planner.Plan or (Length(Planner.Tris)<Last) then Exit;
    SetLength(Old,Last);
    for Pass:=0 to Last-1 do Old[Pass]:=F[Front[Pass]].Tri;
    SetLength(Ready,Result+1);
    Ready[Result].Planner:=Planner;
    Ready[Result].Old:=Old;
    Ready[Result].Key:=Key;
    Inc(Result)
  end;

begin
  Result:=0;
  if (G=nil) or (G.TriangleCount=0) then Exit;
  RoadsInRing:=TLookup.Create;
  ID:=TLookup.Create;
  try
    MinX:=1e30;MaxX:=-MinX;MinZ:=MinX;MaxZ:=MaxX;
    for I:=0 to High(Roads) do with Roads[I] do begin
      if (Traffic.Flags and TRAFFIC_ROUNDABOUT)=0 then Continue;
      if IsBridge or (WayId<=0) then Continue;
      RoadsInRing.AddOrSetValue(WayId,True);
      MinX:=Min(MinX,Min(X0,X1));MaxX:=Max(MaxX,Max(X0,X1));
      MinZ:=Min(MinZ,Min(Z0,Z1));MaxZ:=Max(MaxZ,Max(Z0,Z1))
    end;
    if RoadsInRing.Count=0 then Exit;
    for I:=0 to High(Roads) do with Roads[I] do begin
      Allowed:=(not IsBridge) and
        ((Traffic.Flags and TRAFFIC_MOTOR)<>0) and
        (Surface.Asphalt in [ROAD_SURFACE_UNKNOWN,ROAD_SURFACE_ASPHALT]);
      ID.AddOrSetValue(WayId,Allowed)
    end;
    MinX-=38;MinZ-=38;MaxX+=38;MaxZ+=38;
    { A city tile may contain several distant roundabouts. Keep
      adjacency only in the cells close to the circulating roads. }
    if (MaxX-MinX>196560) or (MaxZ-MinZ>196560) then Exit;
    GX:=Trunc((MaxX-MinX)/48)+1;GZ:=Trunc((MaxZ-MinZ)/48)+1;
    SetLength(Grid,GX*GZ);
    for I:=0 to High(Roads) do with Roads[I] do begin
      if ((Traffic.Flags and TRAFFIC_ROUNDABOUT)=0) or IsBridge or (WayId<=0) then Continue;
      for B:=Max(0,Trunc((Min(Z0,Z1)-38-MinZ)/48)) to Min(GZ-1,Trunc((Max(Z0,Z1)+38-MinZ)/48)) do
        for H:=Max(0,Trunc((Min(X0,X1)-38-MinX)/48)) to Min(GX-1,Trunc((Max(X0,X1)+38-MinX)/48)) do
          Grid[B*GX+H]:=True
    end;
    SetLength(Head,G.Pool.Count);FaceCount:=0;
    for T:=0 to G.TriangleCount-1 do begin
      if T and 65535=0 then CheckGenerationCancelled;
      V:=Vertex(T,0);
      case G.MatIdOf(V) of
        GROUND_MAT_TERRAIN:if G.OsmIdOf(V)<>0 then Continue;
        GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE: ;
        else Continue
      end;
      P:=G.PositionOf(V);
      if (P.X<MinX) or (P.X>MaxX) or (P.Z<MinZ) or (P.Z>MaxZ) then Continue;
      if not Grid[GX*Trunc((P.Z-MinZ)/48)+Trunc((P.X-MinX)/48)] then Continue;
      Tag:=Bare;
      if G.MatIdOf(V)<>GROUND_MAT_TERRAIN then begin
        Source:=G.OsmIdOf(V);
        if not ID.TryGetValue(Source,Allowed) or not Allowed then Continue;
        if RoadsInRing.ContainsKey(Source) then Tag:=Circle else Tag:=Ribbon
      end;
      if FaceCount=Length(F) then SetLength(F,Max(256,2*FaceCount));
      F[FaceCount].Tri:=T;F[FaceCount].Kind:=Tag;
      for J:=0 to 2 do begin
        A:=Pool(T,J);F[FaceCount].Next[J]:=Head[A];Head[A]:=3*FaceCount+J+1
      end;
      Inc(FaceCount)
    end;
    SetLength(Front,FaceCount);SetLength(Edges,MaxEdges);
    { Start only from a shared edge of the circulating carriageway. }
    for I:=0 to FaceCount-1 do if F[I].Kind=Circle then begin
      T:=F[I].Tri;
      for J:=0 to 2 do begin
        V:=Across(I,Pool(T,J),Pool(T,(J+1) mod 3),L);
        if (V>=0) and (F[V].Kind=Bare) and not F[V].Seen then TryComponent(V)
      end
    end
  finally ID.Free;RoadsInRing.Free end;
  { Keep the welded-edge index immutable until every search is done.
    A very narrow separation may reuse a road triangle from another
    island. Skip it if its original edge was split by that plan. }
  Head:=nil;Front:=nil;F:=nil;
  Result:=0;
  for I:=0 to High(Ready) do begin
    Allowed:=True;
    for J:=0 to High(Ready[I].Planner.E) do with Ready[I].Planner.E[J] do begin
      if ((Vertex(Tri,0)<>A) or (Vertex(Tri,1)<>C) or (Vertex(Tri,2)<>B)) and
         ((Vertex(Tri,1)<>A) or (Vertex(Tri,2)<>C) or (Vertex(Tri,0)<>B)) and
         ((Vertex(Tri,2)<>A) or (Vertex(Tri,0)<>C) or (Vertex(Tri,1)<>B)) then
      begin Allowed:=False;Break end
    end;
    if not Allowed then Continue;
    Ready[I].Planner.Apply(Ready[I].Old,Ready[I].Key);
    Inc(Result)
  end;
  if Result>0 then G.TrimArrays
end;

end.

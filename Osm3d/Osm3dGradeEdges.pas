unit Osm3dGradeEdges;

{$mode objfpc}{$H+}

{ A lattice key describes an XZ location, not a level. Two roads with a
  common cut line can continue on opposite sides of a retaining wall.
  Resolve these edges before road tessellation, using the same profile
  as the road graph. No endpoint or lane is moved in plan. }
interface

uses CastleVectors, Osm3dGroundComposite, Osm3dGeomRoads, Osm3dJunctionGrades;

type
  TGradeSeam = record
    A,B,C,D:Integer;    { pool indices on either side of one cut }
    Owner,Tile:Int64;
  end;
  TGradeSeams = array of TGradeSeam;

function SeparateGradeEdges(G:TGroundCompositeMesh;const Roads:TRoadCenterlineSegArray;
  const Grades:TJunctionGrades;out Seams:TGradeSeams):Integer;
procedure CloseGradeEdges(G:TGroundCompositeMesh;const Seams:TGradeSeams);

implementation

uses Math, Generics.Collections, Osm3dGeomMesh, Osm3dRoadSurface;

type
  TWayIndex=specialize TDictionary<Int64,Integer>;
  TOriginIndex=specialize TDictionary<Integer,Integer>;

function SeparateGradeEdges(G:TGroundCompositeMesh;const Roads:TRoadCenterlineSegArray;
  const Grades:TJunctionGrades;out Seams:TGradeSeams):Integer;
var
  ByWay,Edges:TWayIndex;
  Original:TOriginIndex;
  Link:array of Integer;
  Touched:array of Boolean;
  I,J,V,F,S,K,FromIndex,ToIndex,BaseCount,Limit,Count:Integer;
  Owner:Int64;
  P,Q:TVector3;
  D,MinD,DX,DZ,L2,L,T,U,H,Half,Anchor,Influence,Blend,Y,Target:Single;
  A,B:Integer;

  function Source(Id:Integer):Integer;inline;
  begin
    if (Id<BaseCount) or not Original.TryGetValue(Id,Result) then Result:=Id;
  end;

  procedure Pair(First,Second:Integer);
  var X,Z,Slot,Temp:Integer;Key:Int64;
  begin
    if (First<BaseCount) and (Second<BaseCount) and
       not Touched[First] and not Touched[Second] then Exit;
    X:=Source(First);Z:=Source(Second);
    if (X=Z) or (X>=BaseCount) or (Z>=BaseCount) then Exit;
    if X>Z then begin
      Temp:=X;X:=Z;Z:=Temp;Temp:=First;First:=Second;Second:=Temp;
    end;
    Key:=(Int64(X) shl 32) or Z;
    if Edges.TryGetValue(Key,Slot) then begin
      Seams[Slot].C:=First;Seams[Slot].D:=Second;
    end else begin
      if Count>=Length(Seams) then SetLength(Seams,Count*2+32);
      Edges.Add(Key,Count);
      with Seams[Count] do begin
        A:=First;B:=Second;C:=First;D:=Second;
        Owner:=G.OsmIdOf(G.Indices[3*F]);
        Tile:=G.TriTileKeyOf(F);
      end;
      Inc(Count);
    end;
  end;

begin
  Result:=0;Seams:=nil;
  if (G=nil) or (Length(Grades)=0) or (G.TriangleCount=0) then Exit;
  Limit:=Min(High(Roads),High(Grades));
  ByWay:=TWayIndex.Create;
  Edges:=TWayIndex.Create;
  Original:=TOriginIndex.Create;
  try
    SetLength(Link,Limit+1);
    for I:=0 to Limit do begin
      K:=High(Grades[I]);
      if (K<1) or Roads[I].IsBridge or (Roads[I].Width<6) then Continue;
      if not (Grades[I][0].Abutment or Grades[I][K].Abutment or
              (Grades[I][0].PortalMix>0.2) or (Grades[I][K].PortalMix>0.2)) then Continue;
      Owner:=Roads[I].WayId;
      if not ByWay.TryGetValue(Owner,J) then J:=-1;
      Link[I]:=J;
      ByWay.AddOrSetValue(Owner,I);
    end;
    if ByWay.Count=0 then Exit;
    BaseCount:=G.Pool.Count;
    for V:=0 to G.VertexCount-1 do begin
      if not (G.MatIdOf(V) in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then Continue;
      Owner:=G.OsmIdOf(V);
      if not ByWay.TryGetValue(Owner,S) then Continue;
      FromIndex:=G.Verts[V].PoolIdx;
      P:=G.Pool.PositionOf(FromIndex);
      MinD:=1e30;Target:=P.Y;
      while S>=0 do begin
        I:=S;S:=Link[I];
        DX:=Roads[I].X1-Roads[I].X0;
        DZ:=Roads[I].Z1-Roads[I].Z0;
        L2:=DX*DX+DZ*DZ;
        if L2<0.0001 then Continue;
        U:=((P.X-Roads[I].X0)*DX+(P.Z-Roads[I].Z0)*DZ)/L2;
        L:=Sqrt(L2);
        if (U*L< -0.15) or ((U-1)*L>0.15) then Continue;
        T:=EnsureRange(U,0.0,1.0);
        D:=Sqr(P.X-Roads[I].X0-T*DX)+Sqr(P.Z-Roads[I].Z0-T*DZ);
        Half:=0.5*RoadWidthAt(Roads[I].Surface,Roads[I].Width,T);
        if (D>=MinD) or (D>Sqr(Half+0.54)) then Continue;
        K:=High(Grades[I]);
        J:=Min(K-1,Trunc(T*K));H:=T*K-J;
        Influence:=Grades[I][J].PortalMix*(1-H)+Grades[I][J+1].PortalMix*H;
        Anchor:=1e30;
        if Grades[I][0].Abutment then Anchor:=T*L;
        if Grades[I][K].Abutment then Anchor:=Min(Anchor,(1-T)*L);
        Influence:=Max(Influence,EnsureRange((36-Anchor)/12,0.0,1.0));
        if Influence<=0.01 then Continue;
        Y:=JunctionHeight(Grades,I,T,P.Y);
        { Preserve joined intersections and the sub-decimetre transition
          to a real adjacent lane on the same level. }
        Blend:=EnsureRange((Abs(Y-P.Y)-0.07)/0.28,0.0,1.0);
        Target:=P.Y+(Y-P.Y)*Influence*Blend*Blend*(3-2*Blend);
        MinD:=D;
      end;
      if Abs(Target-P.Y)<0.012 then Continue;
      Q:=P;Q.Y:=Target;
      ToIndex:=G.Pool.Add(Q,G.Pool.NormalOf(FromIndex));
      if ToIndex=FromIndex then Continue;
      if Length(Touched)=0 then SetLength(Touched,BaseCount);
      Touched[FromIndex]:=True;
      Original.AddOrSetValue(ToIndex,FromIndex);
      G.Verts[V].PoolIdx:=ToIndex;
      Inc(Result);
    end;
    if Result=0 then Exit;
    { Only a shared edge with different vertical profiles needs closure.
      Do not skirt triangle diagonals or the free edge of a map tile. }
    Count:=0;
    for F:=0 to G.TriangleCount-1 do begin
      A:=G.Verts[G.Indices[3*F+2]].PoolIdx;
      for K:=0 to 2 do begin
        B:=G.Verts[G.Indices[3*F+K]].PoolIdx;
        Pair(A,B);A:=B;
      end;
    end;
    I:=0;
    for K:=0 to Count-1 do
      if (Seams[K].A<>Seams[K].C) or (Seams[K].B<>Seams[K].D) then begin
        Seams[I]:=Seams[K];Inc(I);
      end;
    SetLength(Seams,I);
  finally
    Original.Free;Edges.Free;ByWay.Free;
  end;
end;

procedure CloseGradeEdges(G:TGroundCompositeMesh;const Seams:TGradeSeams);
var I:Integer;
  procedure Join(const P,Q,R:TVector3);
  var N:TVector3;A,B,C:Integer;
    function WallPoint(const Point:TVector3):Integer;
    var V:TMeshVertex;
    begin
      V:=MakeVertex2(Point,N);
      V.OsmId:=Seams[I].Owner;
      V.UV:=MakeUV((Point.X*N.Z-Point.Z*N.X)*0.25,Point.Y*0.25);
      Result:=G.AppendVertex(V,GROUND_MAT_ROCK);
    end;
  begin
    N:=TVector3.CrossProduct(Q-P,R-P);
    if N.Length<0.00001 then Exit;
    N:=N.Normalize;
    A:=WallPoint(P);B:=WallPoint(Q);C:=WallPoint(R);
    G.AppendTriangle(A,B,C,Seams[I].Tile);
  end;
begin
  if Length(Seams)=0 then Exit;
  G.BeginSurfaceDetails;
  G.ReserveDetail(6*Length(Seams),2*Length(Seams),6*Length(Seams));
  for I:=0 to High(Seams) do with Seams[I] do begin
    Join(G.Pool.PositionOf(A),G.Pool.PositionOf(B),G.Pool.PositionOf(D));
    Join(G.Pool.PositionOf(A),G.Pool.PositionOf(D),G.Pool.PositionOf(C));
  end;
end;

end.

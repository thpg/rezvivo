{ Worker-side shoreline. Use actual shared edges of the welded composite,
  including meshes restored from cache. A water vertex, a tile cut, a road
  passing above a stream or a coincident but overlapping face is not a bank.
  No extra draw, geometry, serialized attribute or per-frame CPU search.
  Natural land and water have free roadStyle.w and roadCoord.xy. Store
  distance in metres minus 8 (default zero is far), plus a unit direction
  towards dry land. Opposing directions cancel in narrow coves. }
procedure BakeWaterBanks(Comp:TGroundCompositeMesh;const Wet:array of Boolean;
  var Coord,Style:TRoadSurfaceFloats;var GrassEdges:TGrassEdgeMasks);
const
  FarEdge=8.0;
  Natural=[GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
    GROUND_MAT_SAND,GROUND_MAT_SOIL,GROUND_MAT_MANIC_GRASS,GROUND_MAT_GARDEN,
    GROUND_MAT_ROCK,GROUND_MAT_SANDY_SOIL];
type
  TLandEdges=specialize TDictionary<QWord,Integer>;
  TBank=record X,Z,D:Single end; { D=0 means unknown, D=1 means on the edge }
var
  Edges:TLandEdges;
  Marks:array of TBank;
  Idx:TMeshIndexArray;
  I,T,A,B,C,U,V,W:Integer;
  K:Single;

  function Key(L,R:Integer):QWord;inline;
  begin
    Result:=(QWord(Min(L,R)) shl 32) or LongWord(Max(L,R));
  end;

  function Eligible(J:Integer):Boolean;inline;
  begin
    Result:=(Comp.OsmIdOf(J)<>ROAD_CURB_OWNER) and (Comp.OsmIdOf(J)<>ROAD_BUMP_OWNER);
  end;

  procedure EdgePoint(J:Integer;NX,NZ:Single);inline;
  begin
    with Marks[J] do begin
      if D<>1 then begin D:=1;X:=0;Z:=0 end;
      X:=X+NX;Z:=Z+NZ;
    end;
  end;

  procedure Offer(J:Integer;D1,NX,NZ:Single);inline;
  begin
    if (D1>=FarEdge) or ((Marks[J].D>0) and (Marks[J].D<=1+D1)) then Exit;
    Marks[J].D:=1+D1;Marks[J].X:=NX;Marks[J].Z:=NZ;
  end;

  procedure Match(L,R,Water:Integer);
  var Land,Edge,Face,Corner:Integer; P,Q,F,G:TVector3; DX,DZ,L2,NX,NZ,Side:Single;
    procedure Opposite(J:Integer;const O:TVector3);
    var X,Z,S:Single;
    begin
      X:=O.X-P.X;Z:=O.Z-P.Z;
      S:=EnsureRange((X*DX+Z*DZ)/L2,0,1);
      Offer(J,Sqrt(Sqr(X-S*DX)+Sqr(Z-S*DZ)),NX,NZ);
    end;
  begin
    if not Edges.TryGetValue(Key(L,R),Edge) then Exit;
    Face:=Edge div 3; Corner:=Edge mod 3;
    Land:=Comp.Verts[Idx[3*Face+(Corner+2) mod 3]].PoolIdx;
    P:=Comp.Pool.PositionOf(L);Q:=Comp.Pool.PositionOf(R);
    F:=Comp.Pool.PositionOf(Land);G:=Comp.Pool.PositionOf(Water);
    DX:=Q.X-P.X;DZ:=Q.Z-P.Z;L2:=DX*DX+DZ*DZ;
    if L2<0.000001 then Exit;
    Side:=(F.Z-P.Z)*DX-(F.X-P.X)*DZ;
    if Side*((G.Z-P.Z)*DX-(G.X-P.X)*DZ)>=0 then Exit;
    Side:=Sign(Side)/Sqrt(L2);
    NX:=-DZ*Side;NZ:=DX*Side;
    if Length(Marks)=0 then SetLength(Marks,Comp.Pool.Count);
    { The grass carpet and its live blades must uncover this exact edge,
      including on a tile with no roads. A single wet point is insufficient. }
    if Length(GrassEdges)=0 then SetLength(GrassEdges,Comp.TriangleCount);
    GrassEdges[Face]:=GrassEdges[Face] or (8 shl Corner);
    EdgePoint(L,NX,NZ);EdgePoint(R,NX,NZ);
    Opposite(Land,F);Opposite(Water,G);
  end;
begin
  Idx:=Comp.Indices;
  Edges:=TLandEdges.Create;
  try
    for T:=0 to Comp.TriangleCount-1 do begin
      A:=Idx[3*T];
      if not (Comp.MatIdOf(A) in Natural) then Continue;
      B:=Idx[3*T+1]; C:=Idx[3*T+2];
      U:=Comp.Verts[A].PoolIdx;V:=Comp.Verts[B].PoolIdx;
      if not (Wet[U] or Wet[V]) then Continue;
      W:=Comp.Verts[C].PoolIdx;
      if not (Eligible(A) and Eligible(B) and Eligible(C)) then Continue;
      if Wet[U] and Wet[V] then Edges.AddOrSetValue(Key(U,V),3*T);
      if Wet[V] and Wet[W] then Edges.AddOrSetValue(Key(V,W),3*T+1);
      if Wet[W] and Wet[U] then Edges.AddOrSetValue(Key(W,U),3*T+2);
    end;
    if Edges.Count=0 then Exit;
    for T:=0 to Comp.TriangleCount-1 do begin
      A:=Idx[3*T];
      if Comp.MatIdOf(A)<>GROUND_MAT_WATER then Continue;
      U:=Comp.Verts[A].PoolIdx;V:=Comp.Verts[Idx[3*T+1]].PoolIdx;
      W:=Comp.Verts[Idx[3*T+2]].PoolIdx;
      Match(U,V,W);Match(V,W,U);Match(W,U,V);
    end;
  finally Edges.Free end;
  if Length(Marks)=0 then Exit;
  for I:=0 to Comp.VertexCount-1 do begin
    U:=Comp.Verts[I].PoolIdx;
    if (Marks[U].D=0) or not (Comp.MatIdOf(I) in Natural+[GROUND_MAT_WATER]) or
       not Eligible(I) then Continue;
    K:=1/Max(0.001,Sqrt(Sqr(Marks[U].X)+Sqr(Marks[U].Z)));
    Coord[I*4]:=K*Marks[U].X;Coord[I*4+1]:=K*Marks[U].Z;
    Style[I*4+3]:=Marks[U].D-(1+FarEdge);
  end;
end;

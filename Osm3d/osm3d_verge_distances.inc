{ Prepare a shared distance on the finished mesh. At an obtuse curb
  the grass worker also needs a conservative bound for blade roots.
  Only contact with a road or gravel in the same vertex pool qualifies.
  An elevated road, a tile cut and an internal lawn diagonal are not borders.
  Distance at the vertex opposite a contact edge is its perpendicular height,
  so a long, shallow triangle has the same profile as a finely split one.
  Also propagate through thin slivers, without a tile-sized distance texture. }
function BakeVergeDistances(Comp:TGroundCompositeMesh;
  var Coord,Style:TRoadSurfaceFloats;out GrassEdges:TGrassEdgeMasks):TVergeDistances;
const FarLand=64.0; Margin=1.25;
  GrassMats=[GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
    GROUND_MAT_MANIC_GRASS,GROUND_MAT_GARDEN];
var
  HasTrail,HasShore:Boolean;
  Dist:TVergeDistances;
  RootCut:TVergeDistances; { optional, stores Margin minus the conservative root limit }
  Idx:TMeshIndexArray;
  Marked,Wet:array of Boolean;
  CurbInfluence:array of Byte; { 0..255, seed and propagate with the closest edge }
  Frontier:array of Integer;
  I,J,K,N,A,B,C,M,U,V,W,Pass,Count:Integer;
  P,Q,R:TVector3; DX,DZ,L2,F,D:Single;

  { Never infer an edge by joining two individually marked vertices.
    That would cut straight across the grass between two paths at a fork.
    The original mesh triangles retain their order, followed by any curbs. }
  procedure MatchPathMargins;
  type TEdges=specialize TDictionary<QWord,Byte>;
  var Edges:TEdges;Tri,I0,A0,B0,C0:Integer;Mask:Byte;
    function Key(L,R:Integer):QWord;inline;
    begin
      Result:=(QWord(Min(L,R)) shl 32) or LongWord(Max(L,R));
    end;
    procedure Corners;
    begin
      A0:=Comp.Verts[I0].PoolIdx;
      B0:=Comp.Verts[Idx[Tri*3+1]].PoolIdx;
      C0:=Comp.Verts[Idx[Tri*3+2]].PoolIdx;
    end;
  begin
    Idx:=Comp.Indices;
    Edges:=TEdges.Create;
    try
      for Tri:=0 to Comp.TriangleCount-1 do begin
        I0:=Idx[Tri*3];
        if (Comp.MatIdOf(I0)<>GROUND_MAT_ROAD_FOOTWAY) or
           (Style[4*I0+2]<ROAD_STYLE_UNPAVED) then Continue;
        Corners;
        Edges.AddOrSetValue(Key(A0,B0),1);
        Edges.AddOrSetValue(Key(B0,C0),1);
        Edges.AddOrSetValue(Key(C0,A0),1);
      end;
      for Tri:=0 to Comp.TriangleCount-1 do begin
        I0:=Idx[Tri*3];
        if not (Comp.MatIdOf(I0) in GrassMats) then Continue;
        Corners;
        Mask:=Ord(Edges.ContainsKey(Key(A0,B0))) or
             (Ord(Edges.ContainsKey(Key(B0,C0))) shl 1) or
             (Ord(Edges.ContainsKey(Key(C0,A0))) shl 2);
        if Mask=0 then Continue;
        if Length(GrassEdges)=0 then SetLength(GrassEdges,Comp.TriangleCount);
        GrassEdges[Tri]:=GrassEdges[Tri] or Mask;
      end;
    finally Edges.Free end;
  end;

  { A fan can meet the water at just one vertex. Continue the same
    distances through ALL grass copies of the welded point, including
    faces without a complete water edge. Keep these out of the road
    colour channel. A real road or curb can still be closer. }
  procedure MergeBankRoots;
  var V:Integer;
  begin
    if not HasShore then Exit;
    if Length(Result)=0 then begin
      SetLength(Result,Comp.VertexCount);
      for V:=0 to High(Result) do Result[V]:=FarLand;
    end;
    for V:=0 to High(Result) do
      if (Style[4*V+3]<0) and (Comp.MatIdOf(V) in GrassMats) then
        Result[V]:=Min(Result[V],Style[4*V+3]+(8.0-0.055));
  end;

  procedure Extend(A,B,C:Integer);inline;
  var DA,DB,Along,Limit:Single;Weight:Integer;
  begin
    if Marked[C] or (Min(Dist[A],Dist[B])>=Margin) then Exit;
    P:=Comp.Pool.PositionOf(A);Q:=Comp.Pool.PositionOf(B);R:=Comp.Pool.PositionOf(C);
    if Marked[A] and Marked[B] then begin
      DX:=Q.X-P.X; DZ:=Q.Z-P.Z; L2:=Sqr(DX)+Sqr(DZ);
      Along:=((R.X-P.X)*DX+(R.Z-P.Z)*DZ)/Max(0.000001,L2);
      F:=EnsureRange(Along,0,1);
      D:=Sqrt(Sqr(R.X-P.X-F*DX)+Sqr(R.Z-P.Z-F*DZ))+Dist[A]+F*(Dist[B]-Dist[A]);
      Weight:=Round(CurbInfluence[A]+F*(Integer(CurbInfluence[B])-CurbInfluence[A]));
      { On an obtuse triangle, linear interpolation of distances to the
        endpoints grows faster than a metre per metre. Bound the root
        clearance by the perpendicular, independent of the colour blend.
        A distant third vertex must recover its normal coverage. }
      if (Along<>F) and (CurbInfluence[A]=255) and (CurbInfluence[B]=255) and
         (L2>0.0001) and (D<2*Margin) then begin
        Limit:=Max(D-Margin,
          Abs((R.X-P.X)*DZ-(R.Z-P.Z)*DX)/Sqrt(L2)-ROAD_CURB_WIDTH);
        if Limit<Margin then begin
          if Length(RootCut)=0 then SetLength(RootCut,Length(Dist));
          RootCut[C]:=Max(RootCut[C],Margin-Limit);
        end;
      end;
    end else begin
      DA:=Dist[A]+Sqrt(Sqr(R.X-P.X)+Sqr(R.Z-P.Z));
      DB:=Dist[B]+Sqrt(Sqr(R.X-Q.X)+Sqr(R.Z-Q.Z));
      if DA<=DB then begin D:=DA;Weight:=CurbInfluence[A] end
      else begin D:=DB;Weight:=CurbInfluence[B] end;
    end;
    if D<Dist[C] then begin Dist[C]:=D;CurbInfluence[C]:=Weight end;
  end;
begin
  Result:=nil;GrassEdges:=nil;HasTrail:=False;Wet:=nil;Frontier:=nil;
  if Comp.TriangleCount=0 then Exit;
  SetLength(Marked,Comp.Pool.Count);Count:=0;
  for I:=0 to Comp.VertexCount-1 do begin
    M:=Comp.MatIdOf(I);
    if M=GROUND_MAT_WATER then begin
      if Length(Wet)=0 then SetLength(Wet,Comp.Pool.Count);
      Wet[Comp.Verts[I].PoolIdx]:=True;
      Continue;
    end;
    if (M=GROUND_MAT_ROAD_FOOTWAY) and (Style[I*4+2]>=ROAD_STYLE_UNPAVED) then HasTrail:=True;
    if not (M in [GROUND_MAT_GRAVEL,GROUND_MAT_ASPHALT,23..27,29,31]) or
       (Comp.OsmIdOf(I)=ROAD_CURB_OWNER) or (Comp.OsmIdOf(I)=ROAD_BUMP_OWNER) then Continue;
    Marked[Comp.Verts[I].PoolIdx]:=True;Inc(Count);
  end;
  if Length(Wet)>0 then begin
    BakeWaterBanks(Comp,Wet,Coord,Style,GrassEdges);
    Wet:=nil;
  end;
  HasShore:=Length(GrassEdges)>0;
  if HasTrail then MatchPathMargins;
  if Count=0 then begin MergeBankRoots;Exit end;
  SetLength(Dist,Comp.Pool.Count);
  SetLength(CurbInfluence,Comp.Pool.Count);
  for I:=0 to High(Dist) do begin
    if not Marked[I] then Dist[I]:=FarLand
    else if (I<Length(Comp.CurbFoot)) and Comp.CurbFoot[I] then begin
      Dist[I]:=-ROAD_CURB_WIDTH;CurbInfluence[I]:=255;
    end;
  end;
  Idx:=Comp.Indices;N:=0;
  for I:=0 to Comp.TriangleCount-1 do begin
    K:=3*I;A:=Idx[K];
    if not (Comp.MatIdOf(A) in GrassMats) then Continue;
    B:=Idx[K+1];C:=Idx[K+2];
    U:=Comp.Verts[A].PoolIdx;V:=Comp.Verts[B].PoolIdx;W:=Comp.Verts[C].PoolIdx;
    if Marked[U] or Marked[V] or Marked[W] then begin
      Extend(U,V,W);Extend(V,W,U);Extend(W,U,V);
    end else begin
      if N=Length(Frontier) then SetLength(Frontier,Max(128,N*2));
      Frontier[N]:=K;Inc(N);
    end;
  end;
  { A second ring avoids a sudden rebound on the far side of a narrow
    triangle. Only walk the grass triangles. Never cross a material gap. }
  for Pass:=0 to 1 do
    for J:=0 to N-1 do begin
      if Pass=0 then K:=Frontier[J] else K:=Frontier[N-1-J];
      U:=Comp.Verts[Idx[K]].PoolIdx;V:=Comp.Verts[Idx[K+1]].PoolIdx;W:=Comp.Verts[Idx[K+2]].PoolIdx;
      if Min(Dist[U],Min(Dist[V],Dist[W]))>=Margin then Continue;
      Extend(U,V,W);Extend(V,W,U);Extend(W,U,V);
    end;
  SetLength(Result,Comp.VertexCount);
  for I:=0 to Comp.VertexCount-1 do
    if Comp.MatIdOf(I) in GrassMats then begin
      D:=Dist[Comp.Verts[I].PoolIdx];
      Result[I]:=D;Style[I*4]:=D;Style[I*4+1]:=1;
      if (Length(RootCut)>0) and (RootCut[Comp.Verts[I].PoolIdx]>0) then
        Result[I]:=Min(D,Margin-RootCut[Comp.Verts[I].PoolIdx]);
      { z is unused for these land materials. Keep x in metres, shared
        with live grass, without adding a mesh attribute or tile payload. }
      Style[I*4+2]:=CurbInfluence[Comp.Verts[I].PoolIdx]*(1/255);
    end else begin
      Result[I]:=FarLand;
      { A trail normally meets intact grass. Where it opens onto a road
        the shared vertex is already on worn soil. Copy the very same
        distance to the trail, using a quarter of the rounded style word.
        No extra varying or change to the trail edge / blade masks. }
      if HasTrail and (Comp.MatIdOf(I)=GROUND_MAT_ROAD_FOOTWAY) and
         (Style[I*4+2]>=ROAD_STYLE_UNPAVED) then begin
        D:=Dist[Comp.Verts[I].PoolIdx];
        if D<4 then Style[I*4+2]+=(4-Max(0.0,D))/16;
      end;
    end;
  MergeBankRoots;
end;

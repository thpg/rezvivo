{ Asphalt, concrete and gravel areas have no across-road UV.
  Find shared physical edges once during tile preparation. Distances to
  opposite-facing boundaries are interpolated separately, so a triangle
  spanning a whole strip does not fill its centre with shoulder material. }
procedure PrepareAreaBorders(Comp:TGroundCompositeMesh; Target:Integer; var Style,Coord:TRoadSurfaceFloats);
const CellSize=8; FarEdge=16;
type
  TEdge=record A,B:TVector3; Material,Side,Corner:Integer; Internal,TouchesLand:Boolean end;
  TLink=record Edge,Next:Integer end;
var
  Points:TBorderPoints;
  Matches:array of Integer;
  ByEnds,Grid:specialize TDictionary<QWord,Integer>;
  Edges:array of TEdge;Links:array of TLink;
  Indices:TMeshIndexArray; EdgeCount,LinkCount,I,J,Tri,Mat,A,B,C,E,K,Steps,X,Z,Side:Integer;
  First,Last,S,Count:Integer; Edge:TEdge; P,Q,R,D:TVector3;
  Dist:array[0..3] of Single; Land:array[0..3] of Integer;LastSide:Integer;
  Key,Previous:QWord; Along,Squared,Cross:Single;
  function PairKey(X,Y:Integer):QWord; inline;
  begin Result:=(QWord(LongWord(X)) shl 32) or LongWord(Y) end;
  function EndKey(U,V:Integer):QWord; inline;
  begin if U<V then Result:=PairKey(U,V) else Result:=PairKey(V,U) end;
  function IsTarget(V:Integer):Boolean; inline;
  begin
    if Target=ROAD_STYLE_JUNCTION then
      Result:=(Style[V*4+2]>=ROAD_STYLE_UNPAVED) and
        ((Round(Style[V*4+2]) and ROAD_STYLE_JUNCTION)<>0) and
        (Style[V*4]>=0) and IsRibbonMaterial(Comp.MatIdOf(V))
    else if Target=ROAD_STYLE_PAVERS then
      Result:=(Comp.MatIdOf(V) in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) and
        (Style[V*4+2]=ROAD_STYLE_PAVERS)
    else Result:=Comp.MatIdOf(V)=Target;
  end;
  function IsSource(M:Integer):Boolean; inline;
  begin Result:=IsLooseLand(M) and (M<>Target) end;
  function PackedBanks(S:Integer):Single;
  { 5-bit material and two 9-bit distances per existing float. Codes
    are exact integers before interpolation. Zero means no nearby bank.
    Keep the closest material within each pair of perpendicular banks. }
  var M,A,B:Integer;
  begin
    if Dist[S]<=Dist[S+2] then M:=Land[S] else M:=Land[S+2];
    A:=Max(0,511-Round(Sqrt(Dist[S])*32));
    B:=Max(0,511-Round(Sqrt(Dist[S+2])*32));
    Result:=(Max(0,M)*512+B)*512+A;
  end;
  procedure AssignMarginChannels;
  { Both ends of a long diagonal at a junction can touch earth in unrelated
    places. Interpolating a common zero there paints a stripe across paving.
    Each end of an interior chord must use a different distance channel.
    A fork can have further banks at the mouth of a side road. Four
    channels preserve these without a strip through the junction. }
  const AllChannels=15;
  var
    Heads:array of Integer;
    Used,Blocked:array of Byte;
    N,U,V,W,H,Ch,Bit,Available,Reuse:Integer;
    Line,Toward:TVector3;
    Height:Single;
    procedure ReadCorners(Idx:Integer);
    var Base,Corner:Integer;
    begin
      Corner:=Edges[Idx].Corner mod 3;Base:=Edges[Idx].Corner-Corner;
      U:=Matches[Indices[Base+Corner]];
      V:=Matches[Indices[Base+(Corner+1) mod 3]];
      W:=Indices[Base+(Corner+2) mod 3];
    end;
    procedure Connect(Src,Dst:Integer); inline;
    begin
      Inc(LinkCount);
      Links[LinkCount].Next:=Heads[Src];Links[LinkCount].Edge:=Dst;
      Heads[Src]:=LinkCount;
    end;
    procedure Mark(Id,Mask:Integer);
    var L,Neighbor:Integer;
    begin
      if (Used[Id] and Mask)<>0 then Exit;
      Used[Id]:=Used[Id] or Mask;
      L:=Heads[Id];
      while L<>0 do begin
        Neighbor:=Links[L].Edge;
        Blocked[Neighbor]:=Blocked[Neighbor] or Mask;
        L:=Links[L].Next;
      end;
    end;
    procedure LimitDistance(Idx,Channel:Integer; Distance:Single); inline;
    var Offset:Integer;
    begin
      Offset:=Idx*4+(Channel and 1);
      if Channel<2 then Style[Offset]:=Min(Style[Offset],Distance)
      else Coord[Offset]:=Min(Coord[Offset],Distance);
    end;
  begin
    SetLength(Heads,Length(Points)+1);
    SetLength(Used,Length(Heads));SetLength(Blocked,Length(Heads));
    SetLength(Links,EdgeCount*2+1);
    for N:=0 to EdgeCount-1 do
      if not Edges[N].TouchesLand then begin
        ReadCorners(N);Connect(U,V);Connect(V,U);
      end;
    for N:=0 to EdgeCount-1 do begin
      if not Edges[N].TouchesLand then Continue;
      ReadCorners(N);H:=Matches[W];
      Available:=AllChannels and not (Blocked[U] or Blocked[V] or Used[H]);
      { On a very crowded fan omit this bit of weathering rather than
        extending it across the path. Keep a continuous channel if possible. }
      if Available=0 then begin
        Edges[N].TouchesLand:=False;
        Continue;
      end;
      { Keep opposite banks separate across a wide triangle even if
        its third corner stops just short of touching land. }
      if (Target=ROAD_STYLE_JUNCTION) and ((Available and (1 shl Edges[N].Side))<>0) then
        Available:=1 shl Edges[N].Side;
      Reuse:=Available and (Used[U] or Used[V]);
      if Reuse<>0 then Available:=Reuse;
      Ch:=0;while (Available and (1 shl Ch))=0 do Inc(Ch);
      Bit:=1 shl Ch;Mark(U,Bit);Mark(V,Bit);
      if H<>0 then Blocked[H]:=Blocked[H] or Bit;
      if Target=ROAD_STYLE_JUNCTION then begin
        Edges[N].Side:=Ch;
        Continue;
      end;
      { Opposite altitude gives the fade a metric scale. Clamp thin slivers
        so a few millimetres of pavement cannot darken an adjoining face. }
      Line:=Edges[N].B-Edges[N].A;Toward:=Comp.PositionOf(W)-Edges[N].A;
      Height:=Abs(Line.X*Toward.Z-Line.Z*Toward.X)/
        Sqrt(Max(1e-8,Sqr(Line.X)+Sqr(Line.Z)));
      LimitDistance(W,Ch,Max(0.7,Height));
    end;
    if Target=ROAD_STYLE_JUNCTION then Exit;
    for N:=0 to Comp.VertexCount-1 do begin
      if (Matches[N]=0) or not IsTarget(N) then Continue;
      for Ch:=0 to 3 do
        if (Used[Matches[N]] and (1 shl Ch))<>0 then LimitDistance(N,Ch,0);
    end;
  end;
begin
  Count:=0;
  for I:=0 to Comp.VertexCount-1 do
    if IsTarget(I) then Inc(Count);
  if Count=0 then Exit;
  AllocateBorderPoints(Points,Count);
  SetLength(Matches,Comp.VertexCount);
  for I:=0 to Comp.VertexCount-1 do
    if IsTarget(I) then
      Matches[I]:=ReserveBorderPoint(Points,Comp.PositionOf(I))+1;
  Count:=0;
  for I:=0 to Comp.VertexCount-1 do begin
    Mat:=Comp.MatIdOf(I);
    if not IsSource(Mat) then Continue;
    P:=Comp.PositionOf(I);S:=BorderSlot(Points,BorderKey(P));
    if not Points[S].Active then Continue;
    Matches[I]:=S+1;
    { Keep the first height at equal priority, favour gravel at shared points. }
    if Points[S].Priority>=Ord(Mat=GROUND_MAT_GRAVEL) then Continue;
    Inc(Count);
    Points[S].Priority:=Ord(Mat=GROUND_MAT_GRAVEL);
    Points[S].Material:=Mat;
    Points[S].Y:=P.Y;
  end;
  if Count=0 then Exit;
  { Cache both hits and misses per vertex. A vertex can occur in many
    source triangles and has exactly one final height test. }
  for I:=0 to Comp.VertexCount-1 do
    if Matches[I]<>0 then begin
      S:=Matches[I]-1;
      if (Points[S].Priority<0) or (Abs(Comp.PositionOf(I).Y-Points[S].Y)>=0.16) then
        Matches[I]:=0;
    end;
  ByEnds:=specialize TDictionary<QWord,Integer>.Create;
  Grid:=specialize TDictionary<QWord,Integer>.Create;
  try
    Indices:=Comp.Indices;EdgeCount:=0;LinkCount:=0;
    for Tri:=0 to Comp.TriangleCount-1 do begin
      if not IsTarget(Indices[Tri*3]) then Continue;
      for J:=0 to 2 do begin
        A:=Indices[Tri*3+J];B:=Indices[Tri*3+(J+1) mod 3];C:=Indices[Tri*3+(J+2) mod 3];
        First:=Matches[A];Last:=Matches[B];
        if (First=0) or (Last=0) or (First=Last) then Continue;
        Key:=EndKey(First,Last);
        if ByEnds.TryGetValue(Key,E) then begin Edges[E].Internal:=True;Continue end;
        if EdgeCount=Length(Edges) then SetLength(Edges,Max(64,EdgeCount*2));
        E:=EdgeCount;Inc(EdgeCount);ByEnds.Add(Key,E);
        P:=Comp.PositionOf(A);Q:=Comp.PositionOf(B);
        Edges[E].Corner:=Tri*3+J;
        Edges[E].A:=P;Edges[E].B:=Q;Edges[E].Material:=Points[First-1].Material;
        R:=Comp.PositionOf(C)-P;D:=Q-P;Cross:=D.X*R.Z-D.Z*R.X;
        if Target<>ROAD_STYLE_JUNCTION then Edges[E].Side:=Ord((D.Z-0.43*D.X)*Cross>=0)
        else if Abs(D.Z)>=Abs(D.X) then Edges[E].Side:=Ord(D.Z*Cross<0)
        else Edges[E].Side:=2+Ord(D.X*Cross>0);
      end;
    end;
    if EdgeCount=0 then Exit;
    { Only a real, coincident land edge can contribute. Interior diagonals,
      disconnected levels, standalone quads and arbitrary tile cuts cannot. }
    for Tri:=0 to Comp.TriangleCount-1 do begin
      Mat:=Comp.MatIdOf(Indices[Tri*3]);if not IsSource(Mat) then Continue;
      for J:=0 to 2 do begin
        First:=Matches[Indices[Tri*3+J]];if First=0 then Continue;
        Last:=Matches[Indices[Tri*3+(J+1) mod 3]];if Last=0 then Continue;
        if ByEnds.TryGetValue(EndKey(First,Last),E) and not Edges[E].Internal then begin
          Edges[E].Material:=Mat;Edges[E].TouchesLand:=True;
        end;
      end;
    end;
    if Target=ROAD_STYLE_PAVERS then begin AssignMarginChannels;Exit end;
    LastSide:=1;
    if Target=ROAD_STYLE_JUNCTION then begin
      AssignMarginChannels;
      LastSide:=3;
      LinkCount:=0; { reuse the temporary adjacency links for the spatial grid }
    end;
    for E:=0 to EdgeCount-1 do begin
      if not Edges[E].TouchesLand then Continue;
      Edge:=Edges[E];D:=Edge.B-Edge.A;
      Steps:=Max(1,Ceil(Max(Abs(D.X),Abs(D.Z))/(CellSize*0.5)));
      Previous:=0;
      for J:=0 to Steps do begin
        P:=Edge.A+D*(J/Steps);Key:=PairKey(Floor(P.X/CellSize),Floor(P.Z/CellSize));
        if (J>0) and (Key=Previous) then Continue;
        Previous:=Key;
        if not Grid.TryGetValue(Key,K) then K:=-1;
        if LinkCount=Length(Links) then SetLength(Links,Max(64,LinkCount*2));
        Links[LinkCount].Next:=K;Links[LinkCount].Edge:=E;Grid.AddOrSetValue(Key,LinkCount);Inc(LinkCount);
      end;
    end;
    if Grid.Count=0 then Exit;
    for I:=0 to Comp.VertexCount-1 do begin
      if not IsTarget(I) then Continue;
      P:=Comp.PositionOf(I);
      for Side:=0 to LastSide do begin Dist[Side]:=FarEdge*FarEdge;Land[Side]:=-1 end;
      for X:=Floor(P.X/CellSize)-1 to Floor(P.X/CellSize)+1 do
        for Z:=Floor(P.Z/CellSize)-1 to Floor(P.Z/CellSize)+1 do
          if Grid.TryGetValue(PairKey(X,Z),K) then while K>=0 do begin
            Edge:=Edges[Links[K].Edge];K:=Links[K].Next;D:=Edge.B-Edge.A;R:=P-Edge.A;
            Along:=EnsureRange((R.X*D.X+R.Z*D.Z)/Max(0.00001,D.X*D.X+D.Z*D.Z),0,1);
            R:=R-D*Along;Squared:=R.X*R.X+R.Z*R.Z;Side:=Edge.Side;
            if (Squared<Dist[Side]) and (Sqr(R.Y)<0.04+0.36*Squared) then begin
              Dist[Side]:=Squared;Land[Side]:=Edge.Material;
            end;
          end;
      if Target=ROAD_STYLE_JUNCTION then begin
        Style[I*4]:=PackedBanks(0);Style[I*4+1]:=PackedBanks(1);
      end else for Side:=0 to 1 do begin
        Style[I*4+Side]:=Sqrt(Dist[Side]);
        Style[I*4+2+Side]+=(Land[Side]+1)/64;
      end;
    end;
  finally Grid.Free;ByEnds.Free end;
end;

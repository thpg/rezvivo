{ Asphalt areas and authored gravel shoulders have no across-road UV.
  Find shared physical edges once during tile preparation. Distances to
  opposite-facing boundaries are interpolated separately, so a triangle
  spanning a whole strip does not fill its centre with shoulder material. }
procedure PrepareAreaBorders(Comp:TGroundCompositeMesh; Target:Integer; var Style:TRoadSurfaceFloats);
const CellSize=8; FarEdge=16;
type
  TContact=record Id,Mat:Integer; Y:Single end;
  TEdge=record A,B:TVector3; Material,Side:Integer; Internal,TouchesLand:Boolean end;
  TLink=record Edge,Next:Integer end;
var
  Contacts:specialize TDictionary<QWord,TContact>;
  ByEnds,Grid:specialize TDictionary<QWord,Integer>;
  Edges:array of TEdge;Links:array of TLink;
  Indices:TMeshIndexArray; EdgeCount,LinkCount,I,J,Tri,Mat,A,B,C,E,K,Steps,X,Z,Side:Integer;
  First,Last,AtVertex:TContact; Edge:TEdge; P,Q,R,D:TVector3;
  Dist:array[0..1] of Single; Land:array[0..1] of Integer;
  Key,Previous:QWord; Along,Squared,Cross:Single;
  function PairKey(X,Y:Integer):QWord; inline;
  begin Result:=(QWord(LongWord(X)) shl 32) or LongWord(Y) end;
  function PositionKey(const V:TVector3):QWord; inline;
  begin Result:=PairKey(Round(V.X*100),Round(V.Z*100)) end;
  function EndKey(U,V:Integer):QWord; inline;
  begin if U<V then Result:=PairKey(U,V) else Result:=PairKey(V,U) end;
  function IsSource(M:Integer):Boolean; inline;
  begin Result:=IsLooseLand(M) and (M<>Target) end;
  function Contact(const V:TVector3;out Hit:TContact):Boolean; inline;
  begin Result:=Contacts.TryGetValue(PositionKey(V),Hit) and (Abs(V.Y-Hit.Y)<0.16) end;
begin
  Contacts:=specialize TDictionary<QWord,TContact>.Create;
  ByEnds:=specialize TDictionary<QWord,Integer>.Create;
  Grid:=specialize TDictionary<QWord,Integer>.Create;
  try
    for I:=0 to Comp.VertexCount-1 do begin
      Mat:=Comp.MatIdOf(I);if not IsSource(Mat) then Continue;
      P:=Comp.PositionOf(I);Key:=PositionKey(P);
      if Contacts.TryGetValue(Key,AtVertex) then begin
        if (Mat<>GROUND_MAT_GRAVEL) or (AtVertex.Mat=Mat) then Continue;
      end else AtVertex.Id:=Contacts.Count;
      AtVertex.Mat:=Mat;AtVertex.Y:=P.Y;Contacts.AddOrSetValue(Key,AtVertex);
    end;
    if Contacts.Count=0 then Exit;
    Indices:=Comp.Indices;EdgeCount:=0;LinkCount:=0;
    for Tri:=0 to Comp.TriangleCount-1 do begin
      if Comp.MatIdOf(Indices[Tri*3])<>Target then Continue;
      for J:=0 to 2 do begin
        A:=Indices[Tri*3+J];B:=Indices[Tri*3+(J+1) mod 3];C:=Indices[Tri*3+(J+2) mod 3];
        P:=Comp.PositionOf(A);Q:=Comp.PositionOf(B);
        if not Contact(P,First) or not Contact(Q,Last) or (First.Id=Last.Id) then Continue;
        Key:=EndKey(First.Id,Last.Id);
        if ByEnds.TryGetValue(Key,E) then begin Edges[E].Internal:=True;Continue end;
        if EdgeCount=Length(Edges) then SetLength(Edges,Max(64,EdgeCount*2));
        E:=EdgeCount;Inc(EdgeCount);ByEnds.Add(Key,E);
        Edges[E].A:=P;Edges[E].B:=Q;Edges[E].Material:=First.Mat;
        R:=Comp.PositionOf(C)-P;D:=Q-P;Cross:=D.X*R.Z-D.Z*R.X;
        Edges[E].Side:=Ord((D.Z-0.43*D.X)*Cross>=0);
      end;
    end;
    if EdgeCount=0 then Exit;
    { Only a real, coincident land edge can contribute. Interior diagonals,
      disconnected levels, standalone quads and arbitrary tile cuts cannot. }
    for Tri:=0 to Comp.TriangleCount-1 do begin
      Mat:=Comp.MatIdOf(Indices[Tri*3]);if not IsSource(Mat) then Continue;
      for J:=0 to 2 do begin
        P:=Comp.PositionOf(Indices[Tri*3+J]);Q:=Comp.PositionOf(Indices[Tri*3+(J+1) mod 3]);
        if not Contact(P,First) or not Contact(Q,Last) then Continue;
        if ByEnds.TryGetValue(EndKey(First.Id,Last.Id),E) and not Edges[E].Internal then begin
          Edges[E].Material:=Mat;Edges[E].TouchesLand:=True;
        end;
      end;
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
      if Comp.MatIdOf(I)<>Target then Continue;
      P:=Comp.PositionOf(I);
      for Side:=0 to 1 do begin Dist[Side]:=FarEdge*FarEdge;Land[Side]:=-1 end;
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
      for Side:=0 to 1 do begin
        Style[I*4+Side]:=Sqrt(Dist[Side]);
        Style[I*4+2+Side]+=(Land[Side]+1)/64;
      end;
    end;
  finally Grid.Free;ByEnds.Free;Contacts.Free end;
end;

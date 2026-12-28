{ The composite already knows the final, banked terrain and every deck
  vertex. Use the actual emitted triangles before the tile split. Removing
  only the part intersecting the deck keeps rivers and lower streets intact.
  Original triangles retain their winding, UVs, OSM id and tile ownership. }
type
  TDeckPatch = record
    P: array[0..2] of TVector3;
    X0,X1,Z0,Z1,Y0,Y1: Single;
    GX,GZ,Orientation: Double;
    Last: Integer;
    Path: Boolean;
  end;
  TBankTriangle = array[0..2] of TMeshVertex;
  TBankPieces = array of TBankTriangle;
  { A triangle clipped by five planes has at most eight corners. Leave
    room for coincident intersection points on plane boundaries. }
  TBankPolygon = array[0..15] of TMeshVertex;

function DeckCross(const A,B,C:TVector3):Double;inline;
begin
  Result:=(Double(B.X)-A.X)*(Double(C.Z)-A.Z)-
          (Double(B.Z)-A.Z)*(Double(C.X)-A.X);
end;

function DeckPatchAt(const M:TGroundCompositeMesh;T:Integer;out D:TDeckPatch):Boolean;
var I:Integer;A,B,C:TVector3;Det:Double;
begin
  for I:=0 to 2 do D.P[I]:=M.PositionOf(M.Indices[3*T+I]);
  A:=D.P[0]; B:=D.P[1]; C:=D.P[2];
  Det:=DeckCross(A,B,C);
  if Abs(Det)<1e-7 then Exit(False);
  D.GX:=((Double(B.Y)-A.Y)*(Double(C.Z)-A.Z)-(Double(C.Y)-A.Y)*(Double(B.Z)-A.Z))/Det;
  D.GZ:=((Double(B.X)-A.X)*(Double(C.Y)-A.Y)-(Double(C.X)-A.X)*(Double(B.Y)-A.Y))/Det;
  if Det>0 then D.Orientation:=1 else D.Orientation:=-1;
  D.X0:=Min(A.X,Min(B.X,C.X)); D.X1:=Max(A.X,Max(B.X,C.X));
  D.Z0:=Min(A.Z,Min(B.Z,C.Z)); D.Z1:=Max(A.Z,Max(B.Z,C.Z));
  D.Y0:=Min(A.Y,Min(B.Y,C.Y)); D.Y1:=Max(A.Y,Max(B.Y,C.Y));
  D.Path:=M.MatIdOf(M.Indices[3*T])>=GROUND_MAT_ROAD_FOOTWAY;
  D.Last:=-1;
  Result:=True;
end;

function CutBankPiece(const D:TDeckPatch;const A:TBankTriangle;Low,HighY:Double;
  var Pieces:TBankPieces;var N:Integer):Boolean;
var
  Curr,Rest,Outside:TBankPolygon;
  I,J,Plane,Count,NR,NO,Start:Integer;
  F,G,Area:Double; V:TMeshVertex;
  function Distance(const P:TVector3):Double;inline;
  var H:Double;
  begin
    if Plane<3 then Exit(D.Orientation*DeckCross(D.P[Plane],D.P[(Plane+1) mod 3],P));
    H:=(Double(P.Y)-D.P[0].Y)-(Double(P.X)-D.P[0].X)*D.GX-(Double(P.Z)-D.P[0].Z)*D.GZ;
    if Plane=3 then Result:=H-Low else Result:=HighY-H
  end;
  procedure EmitOutside;
  var K:Integer;
  begin
    for K:=2 to NO-1 do begin
      if Abs(DeckCross(Outside[0].Position,Outside[K-1].Position,Outside[K].Position))<1e-7 then Continue;
      if N=Length(Pieces) then SetLength(Pieces,Max(16,N*2));
      Pieces[N][0]:=Outside[0];Pieces[N][1]:=Outside[K-1];Pieces[N][2]:=Outside[K];Inc(N)
    end
  end;
begin
  { Intersect a triangle with three vertical planes and a height band.
    Save the outside fragments tentatively. If any plane misses, discard
    all splits, including those which would only touch an edge. }
  Start:=N;Result:=False;Count:=3;
  for I:=0 to 2 do Curr[I]:=A[I];
  for Plane:=0 to 4 do begin
    NR:=0;NO:=0;J:=Count-1;F:=Distance(Curr[J].Position);
    for I:=0 to Count-1 do begin
      G:=Distance(Curr[I].Position);
      if (F<0)<>(G<0) then begin
        V:=LerpMeshVertex(Curr[J],Curr[I],F/(F-G));
        Rest[NR]:=V;Inc(NR);Outside[NO]:=V;Inc(NO)
      end;
      if G<0 then begin Outside[NO]:=Curr[I];Inc(NO) end
      else begin Rest[NR]:=Curr[I];Inc(NR) end;
      J:=I;F:=G
    end;
    if NR<3 then begin N:=Start;Exit end;
    EmitOutside;
    Count:=NR;for I:=0 to NR-1 do Curr[I]:=Rest[I]
  end;
  Area:=0;
  for I:=2 to Count-1 do Area:=Area+Abs(DeckCross(Curr[0].Position,Curr[I-1].Position,Curr[I].Position));
  Result:=Area>1e-7;
  if not Result then N:=Start
end;

procedure CutBridgeFootprints(C:TGroundCompositeMesh;FirstDeck:Integer;
  const Segs:TRoadCenterlineSegArray;const Specs:TBridgeSpecArray);
const Cell=24;
type
  TStrip=record Count:Integer; Id:array of Integer; MinX,MaxX:Single end;
  TProtectedWays=specialize TDictionary<Int64,Byte>;
  TCurbEnd=record
    Edge,Tile,Owner:Int64;
    Top,Base,Tip,Inside:TVector3;
  end;
var
  Decks:array of TDeckPatch; Rows:array of TStrip;
  Keep:array of Boolean;Protected,RoadEdges:TProtectedWays;
  Before:array[0..2] of TVector3;
  CurbEnd:array[0..2] of Boolean;
  Lips:array of TCurbEnd;
  LipCount:Integer;
  Current,Next,Tmp:TBankPieces;
  I,J,K,T,R,R0,R1,ID,RowBase,H,N,NNext,ND:Integer;
  X0,X1,Y0,Y1,Z0,Z1,LowY,HighY:Single;
  M:TGroundMaterialId;V:TVector3;
  Ind:array[0..2]of Integer;
  Key,Way:Int64; Changed,AnyChanged:Boolean;
  { Interpolation in the old bank triangle is correct for UVs, but not
    for height at a joint. The freshly cut vertex must land on the deck
    end even if neither original vertex touched the end section. }
  function PinEnd(var P:TVector3):Boolean;
  var S,E,A:Integer;W,X,Z,Y:Double;Mid,D:TXZ;Walking:Boolean;
  begin
    Result:=False;
    if M<GROUND_MAT_ROAD_SAND then Exit;
    for S:=0 to High(Specs) do with Specs[S] do begin
      if Length(Center)<2 then Continue;
      Walking:=Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY];
      if Walking and (M<GROUND_MAT_ROAD_FOOTWAY) then Continue;
      for E:=0 to 1 do begin
        A:=E*High(Center);
        Y:=CenterY[A];
        if Abs(P.Y-Y)>1.25 then Continue;
        if (Abs(P.X-Center[A].X)>Width+4) or (Abs(P.Z-Center[A].Z)>Width+4) then Continue;
        if not BridgeEndFrame(Specs[S],A,Mid,D,W) then Continue;
        X:=P.X-Mid.X;Z:=P.Z-Mid.Z;
        if (Abs(X*D.X+Z*D.Z)>0.003) or (Abs(X*D.Z-Z*D.X)>W*0.5+0.002) then Continue;
        Result:=Walking and (CurbSign<>0) and (Length(CurbEdge)=Length(Center)) and
          (Y>P.Y+0.002) and (Sqr(P.X-CurbEdge[A].X)+Sqr(P.Z-CurbEdge[A].Z)<Sqr(0.06));
        P.Y:=Y;Exit
      end
    end
  end;
  { The clipped walk can be pinned a curb height above a shared
    approach edge. Complete just the exposed taper. Use the original
    pool pair, since the two surfaces need not be cut at the same
    station. A nearby lane below a bridge never shares this edge. }
  function EdgeKey(A,B:Integer):Int64;inline;
  var U,V:Integer;
  begin
    U:=C.Verts[A].PoolIdx;V:=C.Verts[B].PoolIdx;
    Result:=(Int64(Min(U,V)) shl 32) or Cardinal(Max(U,V))
  end;
  procedure CollectLip(Raised,EndAt:Integer);
  var F,U,V:Integer;A,B,P,Q:TVector3;L:Double;
  begin
    P:=Before[Raised];Q:=Before[EndAt];
    if (Abs(Current[J][EndAt].Position.Y-Q.Y)>0.002) or
       (Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z)<Sqr(0.01)) then Exit;
    for F:=0 to 2 do begin
      U:=C.Indices[3*T+F];V:=C.Indices[3*T+(F+1) mod 3];
      A:=C.PositionOf(U);B:=C.PositionOf(V);
      L:=Hypot(B.X-A.X,B.Z-A.Z);
      if (L<0.01) or (Abs(DeckCross(A,B,P))>0.0006*L) or
         (Abs(DeckCross(A,B,Q))>0.0006*L) then Continue;
      if Length(Lips)<=LipCount then SetLength(Lips,Max(8,LipCount*2));
      with Lips[LipCount] do begin
        Edge:=EdgeKey(U,V);Tile:=Key;Owner:=Way;
        Top:=Current[J][Raised].Position;Base:=P;
        Tip:=Current[J][EndAt].Position;Inside:=Current[J][3-Raised-EndAt].Position
      end;
      Inc(LipCount);Exit
    end
  end;
  procedure EmitLip(const Lip:TCurbEnd);
  var A,B,D:Integer;V:TMeshVertex;Nrm:TVector3;Reverse:Boolean;
  begin
    if not RoadEdges.ContainsKey(Lip.Edge) then Exit;
    Nrm:=TVector3.CrossProduct(Lip.Base-Lip.Top,Lip.Tip-Lip.Top);
    if Nrm.Length<0.00001 then Exit;
    Reverse:=TVector3.DotProduct(Nrm,Lip.Inside-Lip.Top)>0;
    if Reverse then Nrm:=-Nrm;
    V.Normal:=Nrm.Normalize;V.OsmId:=Lip.Owner;
    V.Position:=Lip.Top;V.UV:=MakeUV(0,V.Position.Y);A:=C.AppendVertex(V,GROUND_MAT_PAVEMENT);
    V.Position:=Lip.Base;V.UV:=MakeUV(0,V.Position.Y);B:=C.AppendVertex(V,GROUND_MAT_PAVEMENT);
    V.Position:=Lip.Tip;V.UV:=MakeUV((Lip.Tip-Lip.Base).Length,V.Position.Y);
    D:=C.AppendVertex(V,GROUND_MAT_PAVEMENT);
    if Reverse then C.AppendTriangle(A,D,B,Lip.Tile) else C.AppendTriangle(A,B,D,Lip.Tile)
  end;
  function Row(Z:Single):Integer;inline;
  begin Result:=Floor(Z/Cell)-RowBase end;
  procedure ReadOriginal;
  var B,S:Integer;
  begin
    N:=1;
    for B:=0 to 2 do begin
      S:=C.Indices[3*T+B];
      Current[0][B].Position:=C.PositionOf(S);Current[0][B].Normal:=C.NormalOf(S);
      Current[0][B].UV:=C.UVOf(S);Current[0][B].OsmId:=Way
    end
  end;
  procedure Clip(const D:TDeckPatch);
  var B:Integer;DidCut:Boolean;
  begin
    if (D.X1<X0) or (D.X0>X1) or (D.Z1<Z0) or (D.Z0>Z1) then Exit;
    if M<GROUND_MAT_ROAD_SAND then begin
      LowY:=-0.045;HighY:=1e6
    end else begin
      { A footbridge must not remove the carriageway below. }
      if D.Path and (M<GROUND_MAT_ROAD_FOOTWAY) then Exit;
      if M>=GROUND_MAT_ROAD_FOOTWAY then begin LowY:=-0.75;HighY:=0.75 end
      else begin LowY:=-1.25;HighY:=1.25 end
    end;
    if (Y1<D.Y0+LowY) or (Y0>D.Y1+HighY) then Exit;
    if N<0 then ReadOriginal;
    NNext:=0; DidCut:=False;
    for B:=0 to N-1 do
      if CutBankPiece(D,Current[B],LowY,HighY,Next,NNext) then DidCut:=True
      else begin
        if NNext=Length(Next) then SetLength(Next,Max(16,NNext*2));
        Next[NNext]:=Current[B];Inc(NNext)
      end;
    if DidCut then begin
      Tmp:=Current;Current:=Next;Next:=Tmp;Tmp:=nil;N:=NNext;Changed:=True
    end
  end;
begin
  if (FirstDeck<=0) or (FirstDeck>=C.TriangleCount) then Exit;
  ND:=0;SetLength(Decks,C.TriangleCount-FirstDeck);
  R0:=High(Integer);R1:=Low(Integer);
  for I:=FirstDeck to C.TriangleCount-1 do
    if DeckPatchAt(C,I,Decks[ND]) then begin
      R0:=Min(R0,Floor(Decks[ND].Z0/Cell)); R1:=Max(R1,Floor(Decks[ND].Z1/Cell)); Inc(ND)
    end;
  if ND=0 then Exit;
  RowBase:=R0;SetLength(Rows,R1-R0+1);
  for I:=0 to ND-1 do
    for R:=Row(Decks[I].Z0) to Row(Decks[I].Z1) do with Rows[R] do begin
      if Count=0 then begin MinX:=Decks[I].X0;MaxX:=Decks[I].X1 end;
      MinX:=Min(MinX,Decks[I].X0);MaxX:=Max(MaxX,Decks[I].X1);
      if Count=Length(Id) then SetLength(Id,Max(8,Count*2));
      Id[Count]:=I;Inc(Count)
    end;
  Protected:=TProtectedWays.Create;RoadEdges:=nil;LipCount:=0;
  try
    RoadEdges:=TProtectedWays.Create;
    for I:=0 to High(Segs) do if (Segs[I].WayId<>0) and
      ((Segs[I].Traffic.Layer<0) or ((Segs[I].Traffic.Flags and TRAFFIC_TUNNEL)<>0)) then
       Protected.AddOrSetValue(Segs[I].WayId,1);
    SetLength(Current,16);SetLength(Next,16);
    SetLength(Keep,FirstDeck);FillChar(Keep[0],FirstDeck,1);AnyChanged:=False;
    for T:=0 to FirstDeck-1 do begin
      H:=C.Indices[T*3];M:=C.MatIdOf(H);
      if (M=GROUND_MAT_WATER) or (M=GROUND_MAT_ROAD_RAILWAY) then Continue;
      { A quay face has zero area in plan. Clipping it as a horizontal
        bank and dropping collapsed triangles removes its entire wall. }
      if (M=GROUND_MAT_PAVEMENT) and (Abs(C.NormalOf(H).Y)<0.001) and
         (Abs(DeckCross(C.PositionOf(H),C.PositionOf(C.Indices[T*3+1]),
          C.PositionOf(C.Indices[T*3+2])))<1e-7) then Continue;
      V:=C.PositionOf(H);X0:=V.X;X1:=X0;Z0:=V.Z;Z1:=Z0;Y0:=V.Y;Y1:=Y0;
      for J:=1 to 2 do begin
        V:=C.PositionOf(C.Indices[T*3+J]);
        X0:=Min(X0,V.X);X1:=Max(X1,V.X);Z0:=Min(Z0,V.Z);Z1:=Max(Z1,V.Z);
        Y0:=Min(Y0,V.Y);Y1:=Max(Y1,V.Y)
      end;
      R0:=Max(0,Row(Z0));R1:=Min(High(Rows),Row(Z1));
      if R0>R1 then Continue;
      Way:=C.OsmIdOf(H);
      if (M>=GROUND_MAT_ROAD_SAND) and Protected.ContainsKey(Way) then Continue;
      N:=-1;Changed:=False;
      for R:=R0 to R1 do begin
        if (Rows[R].Count=0) or (X1<Rows[R].MinX) or (X0>Rows[R].MaxX) then Continue;
        for K:=0 to Rows[R].Count-1 do begin
          ID:=Rows[R].Id[K];
          if Decks[ID].Last=T then Continue;
          Decks[ID].Last:=T;Clip(Decks[ID]);
          if N=0 then Break
        end;
        if N=0 then Break
      end;
      if (N>0) and (M in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then
        for K:=0 to 2 do
          RoadEdges.AddOrSetValue(EdgeKey(C.Indices[3*T+K],C.Indices[3*T+(K+1) mod 3]),1);
      if not Changed then Continue;
      Keep[T]:=False;AnyChanged:=True;Key:=C.TriTileKeyOf(T);
      for J:=0 to N-1 do begin
        for K:=0 to 2 do begin
          Before[K]:=Current[J][K].Position;
          CurbEnd[K]:=PinEnd(Current[J][K].Position);
          Ind[K]:=C.AppendVertex(Current[J][K],M)
        end;
        { Welding within a millimetre can collapse a thin clipping remnant. }
        if Abs(DeckCross(C.PositionOf(Ind[0]),C.PositionOf(Ind[1]),C.PositionOf(Ind[2])))>1e-7 then
        begin
          C.AppendTriangle(Ind[0],Ind[1],Ind[2],Key);
          for K:=0 to 2 do if CurbEnd[K] then begin
            CollectLip(K,(K+1) mod 3);
            CollectLip(K,(K+2) mod 3)
          end
        end
      end
    end;
    for I:=0 to LipCount-1 do EmitLip(Lips[I]);
    if AnyChanged then C.KeepTriangles(Keep)
  finally RoadEdges.Free;Protected.Free end
end;

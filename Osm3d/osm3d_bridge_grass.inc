{ Remove grass within blade reach of a bridge or utility cover. At an
  approach, the road mesh often extends several metres past the mapped
  endpoints. Derive the footprint from actual triangles including those
  extensions. Reuse the grass spatial index on the much smaller deck set. }
procedure ClipGrassAtStructures(var Source:TPreparedGrassSource;Model:TTileModel;
  const Rec:TTileMeshRec;OffX,OffZ:Single;ScaleX:Double;const Pads:TEntryPads);
const Above=0.22;Below=1.60;
type
  TOwners=specialize TDictionary<Int64,Byte>;
  TPoint=record P:TVector3;Up:Single end;
  TPolygon=array[0..9] of TPoint;
var
  Owners:TOwners;Deck:TGrassSource;V:TMeshVertexArray;Idx:TMeshIndexArray;
  S:TTileRoadSeg;Seen:TGrassTriangleIds;Parts,Next,Extra,Tmp:TGrassTriangles;
  I,J,K,N,M,X0,X1,Z0,Z1,X,Z,A,B,C,Kept,Added:Integer;
  Lo,Hi:TVector3;T:TGrassTriangle;

  function World(K:Integer):TVector3;
  begin
    Result:=V[K].Position;
    Result.X:=Result.X*ScaleX+OffX;Result.Z:=Result.Z+OffZ;
  end;
  procedure Push(var Arr:TGrassTriangles;var Count:Integer;const Face:TGrassTriangle);
  begin
    if Count=Length(Arr) then SetLength(Arr,Max(8,Count*2));
    Arr[Count]:=Face;Inc(Count);
  end;
  procedure Rectangle(P,U,W:TVector3);
  var Face:TGrassTriangle;
  begin
    P.X:=P.X*ScaleX+OffX;P.Z:=P.Z+OffZ;
    U.X:=U.X*ScaleX;W.X:=W.X*ScaleX;
    if Abs(U.X*W.Z-W.X*U.Z)<0.00001 then Exit;
    Face:=Default(TGrassTriangle);
    Face.A:=P;Face.B:=P+U;Face.C:=P+U+W;Push(Deck.Triangles,N,Face);
    Face.B:=P+W;Push(Deck.Triangles,N,Face);
  end;
  procedure AddSurround(const Lid:TManhole);
  const Margin=0.035; { allow for grass leaning over the concrete }
  var U,W:TVector3;
  begin
    { The other kinds are embedded only in paved surfaces. Use the same
      tilted axes and physical dimensions as the rendered concrete. }
    if not HasGrassSurround(Lid) or (Lid.Normal.Y<0.7) then Exit;
    ManholeAxes(Lid,U,W);
    U:=U*(0.5*MANHOLE_SIZES[Lid.Kind].X+Margin);
    W:=W*(0.5*MANHOLE_SIZES[Lid.Kind].Y+Margin);
    Rectangle(Lid.Position-U-W,U*2,W*2);
  end;
  procedure Subtract(const Grass,Cover:TGrassTriangle);
  var Poly,Rest,Cut:TPolygon;Left,Pos,Neg,Plane,F,H,Before:Integer;
    U,W,Normal,Origin,Dir:TVector3;Side,D1,D2,L:Single;CrossPoint:TPoint;OutFace:TGrassTriangle;
  begin
    Normal:=TVector3.CrossProduct(Cover.B-Cover.A,Cover.C-Cover.A);
    if Normal.Y>0 then Side:=-1 else Side:=1;
    Normal:=Normal*(1/Normal.Y);
    Poly[0].P:=Grass.A;Poly[1].P:=Grass.B;Poly[2].P:=Grass.C;
    Poly[0].Up:=Grass.UpA;Poly[1].Up:=Grass.UpB;Poly[2].Up:=Grass.UpC;
    Left:=3;Before:=M;
    { The intersection stays convex. Emit each outside strip once, with
      both height and normal/distance interpolated on the original face. }
    for Plane:=0 to 4 do begin
      case Plane of
        0:begin Origin:=Cover.A;W:=Cover.B end;
        1:begin Origin:=Cover.B;W:=Cover.C end;
        2:begin Origin:=Cover.C;W:=Cover.A end;
        3:begin Origin:=Cover.A;Origin.Y:=Origin.Y-Below;Dir:=Normal end;
        4:begin Origin:=Cover.A;Origin.Y:=Origin.Y+Above;Dir:=-Normal end;
      end;
      if Plane<3 then begin
        U:=W-Origin;Dir:=Vector3(-U.Z,0,U.X)*(Side/Hypot(U.X,U.Z));
      end;
      Pos:=0;Neg:=0;H:=Left-1;
      D1:=TVector3.DotProduct(Poly[H].P-Origin,Dir);
      if Abs(D1)<0.0001 then D1:=0;
      for F:=0 to Left-1 do begin
        D2:=TVector3.DotProduct(Poly[F].P-Origin,Dir);
        if Abs(D2)<0.0001 then D2:=0;
        if D1*D2<0 then begin
          L:=D1/(D1-D2);
          CrossPoint.P:=Poly[H].P+(Poly[F].P-Poly[H].P)*L;
          CrossPoint.Up:=Poly[H].Up+(Poly[F].Up-Poly[H].Up)*L;
          Cut[Pos]:=CrossPoint;Inc(Pos);Rest[Neg]:=CrossPoint;Inc(Neg);
        end;
        if D2>=0 then begin Cut[Pos]:=Poly[F];Inc(Pos) end;
        if D2<=0 then begin Rest[Neg]:=Poly[F];Inc(Neg) end;
        H:=F;D1:=D2;
      end;
      if Pos<3 then begin M:=Before;Push(Next,M,Grass);Exit end;
      for F:=2 to Neg-1 do begin
        OutFace.Material:=Grass.Material;
        OutFace.A:=Rest[0].P;OutFace.B:=Rest[F-1].P;OutFace.C:=Rest[F].P;
        OutFace.UpA:=Rest[0].Up;OutFace.UpB:=Rest[F-1].Up;OutFace.UpC:=Rest[F].Up;
        { Single-precision intersections of shared deck diagonals can
          leave a sub-millimetre strip. It has no room for a grass root,
          and its unstable plane would give the worker a bogus slope. }
        U:=OutFace.B-OutFace.A;W:=OutFace.C-OutFace.A;
        if Sqr(U.X*W.Z-U.Z*W.X)>0.000001*Max(0.000001,
             Max(U.LengthSqr,Max(W.LengthSqr,(U-W).LengthSqr))) then
          Push(Next,M,OutFace);
      end;
      Left:=Pos;for F:=0 to Pos-1 do Poly[F]:=Cut[F];
    end;
  end;
  procedure Apply(Id:Integer);
  var F:Integer;D:TGrassTriangle;
  begin
    if (N=0) or (Seen[Id]=I+1) then Exit;
    Seen[Id]:=I+1;D:=Deck.Triangles[Id];
    if (Min(D.A.X,Min(D.B.X,D.C.X))>=Hi.X) or (Max(D.A.X,Max(D.B.X,D.C.X))<=Lo.X)
    or (Min(D.A.Z,Min(D.B.Z,D.C.Z))>=Hi.Z) or (Max(D.A.Z,Max(D.B.Z,D.C.Z))<=Lo.Z)
    or (Min(D.A.Y,Min(D.B.Y,D.C.Y))>Hi.Y+Below) or (Max(D.A.Y,Max(D.B.Y,D.C.Y))<Lo.Y-Above)
      then Exit;
    M:=0;
    for F:=0 to N-1 do Subtract(Parts[F],D);
    Tmp:=Parts;Parts:=Next;Next:=Tmp;Tmp:=nil;N:=M;
  end;
begin
  if (Model=nil) or (Rec.Mesh=nil) or (Length(Source.Triangles)=0) then Exit;
  Owners:=TOwners.Create;Deck:=nil;
  try
    for I:=0 to Model.RoadSegCount-1 do begin
      S:=Model.RoadSegs[I];
      if S.IsBridge and (S.WayId<>0) then Owners.AddOrSetValue(S.WayId,1);
    end;
    if (Owners.Count=0) and (Length(Model.Manholes)=0) and (Length(Pads)=0) and
       (Length(Source.Parapets)=0) then Exit;
    V:=Rec.Mesh.Vertices;Idx:=Rec.Mesh.Indices;Deck:=TGrassSource.Create;N:=0;
    for I:=0 to High(Model.Manholes) do AddSurround(Model.Manholes[I]);
    for I:=0 to High(Pads) do with Pads[I] do Rectangle(Origin,Across,Along);
    for I:=0 to High(Source.Parapets) do with Source.Parapets[I] do Rectangle(Origin,Across,Along);
    Source.Parapets:=nil;
    T:=Default(TGrassTriangle);
    if (Owners.Count>0) and (Length(Rec.MatIds)=Rec.Mesh.VertexCount) then
    for I:=0 to Rec.Mesh.TriangleCount-1 do begin
      A:=Idx[3*I];
      if not (Rec.MatIds[A] in [GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_CYCLEWAY,
        GROUND_MAT_ROAD_DIRT]) or not Owners.ContainsKey(V[A].OsmId) then Continue;
      B:=Idx[3*I+1];C:=Idx[3*I+2];
      T.A:=World(A);T.B:=World(B);T.C:=World(C);
      if Abs(TVector3.CrossProduct(T.B-T.A,T.C-T.A).Y)>0.00001 then Push(Deck.Triangles,N,T);
    end;
    if N=0 then Exit;
    SetLength(Deck.Triangles,N);SetLength(Seen,N);
    if not EnsureGrassSpatialIndex(Deck,nil) then Exit;
    Added:=0;Kept:=0;
    with Deck.Spatial do
      for I:=0 to High(Source.Triangles) do begin
        T:=Source.Triangles[I];Lo:=T.A;Hi:=Lo;Fold(T.B,Lo,Hi);Fold(T.C,Lo,Hi);
        X0:=Max(0,Floor(Lo.X/Step)-MinX);X1:=Min(Width-1,Floor(Hi.X/Step)-MinX);
        Z0:=Max(0,Floor(Lo.Z/Step)-MinZ);Z1:=Min(Height-1,Floor(Hi.Z/Step)-MinZ);
        if ((X0>X1) or (Z0>Z1)) and (Length(LargeIds)=0) then begin
          if Kept<>I then Source.Triangles[Kept]:=T;
          Inc(Kept);Continue;
        end;
        N:=0;Push(Parts,N,T);
        for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
          K:=Z*Width+X;
          for J:=Offsets[K] to Offsets[K+1]-1 do Apply(TriangleIds[J]);
        end;
        for J:=0 to High(LargeIds) do Apply(LargeIds[J]);
        if N=0 then Continue;
        Source.Triangles[Kept]:=Parts[0];Inc(Kept);
        for J:=1 to N-1 do Push(Extra,Added,Parts[J]);
      end;
    SetLength(Source.Triangles,Kept+Added);
    for J:=0 to Added-1 do Source.Triangles[Kept+J]:=Extra[J];
  finally Deck.Free;Owners.Free end;
end;

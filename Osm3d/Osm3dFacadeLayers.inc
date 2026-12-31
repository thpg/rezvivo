{ Layered grid walls. A strip is a continuous row of matching rectangular
  panels, possibly following a shallow bow. Work in a single chord chart
  but test the distance to the actual section, not the chord. A coloured
  plane behind a loggia may be its support. A strip of free-standing glass
  is itself the receiver for projecting mullions and spandrels. }
type
  TSection = record
    A,B:TVector3;
    Start,Finish,Depth,Slope:Single;
    Triangle:Integer;
  end;
  TLayerFace = record
    Tri:Integer;
    Trim:Boolean;
  end;
  TLayerStrip = record
    Chart:TChart;
    Kind,Color,Columns,Rows,Count,Priority:Integer;
    Sections:array of TSection;
    Faces:array of TLayerFace;
  end;
  TLayerStrips = array of TLayerStrip;

{ An equal bounding box is insufficient: two copies of the same
  triangle, or two triangles sharing a side, do not close a rectangle.
  Check the four corners and the common diagonal before moving glass. }
function FullRectangle(A,B:Integer):Boolean;inline;
begin
  Result:=((A or B)=15) and ((A and B) in [6,9]);
end;

function BackingCorners(Mesh:TGroundCompositeMesh; T:Integer;
  const Tangent:TVector3; X0,X1,Y0,Y1:Single):Integer;
var J,K:Integer; P:TVector3; U:Single;
begin
  Result:=0;
  for J:=0 to 2 do begin
    P:=Mesh.PositionOf(Mesh.Indices[T*3+J]);
    U:=TVector3.DotProduct(P,Tangent);
    if Abs(U-X0)<0.003 then K:=0 else if Abs(U-X1)<0.003 then K:=1 else Exit(0);
    if Abs(P.Y-Y1)<0.003 then Inc(K,2) else if Abs(P.Y-Y0)>=0.003 then Exit(0);
    Result:=Result or (1 shl K);
  end;
end;

function ReadSection(Mesh:TGroundCompositeMesh; Tri:Integer; out Sec:TSection;
  out Id:Int64; out Kind,RGB,Columns,Rows:Integer; out Top:Single):Boolean;
var I,V,Code,Bits,Mask,First,Second,J:Integer; UV:TVector2; P:array[0..3] of TVector3;
    Up,N:TVector3;
begin
  Result:=False;
  V:=Mesh.Indices[3*Tri];
  UV:=Mesh.UVOf(V);
  Kind:=SurfaceKind(UV);
  if (Kind<>ARCH_CURTAIN) and (Kind<>ARCH_RIBBON) then Exit;
  Bits:=DecodeGrid(UV) and $3fff;
  Rows:=Bits shr 7;Columns:=Bits and 127;
  if (Columns=0) or (Rows<3) then Exit;
  Id:=Mesh.OsmIdOf(V);
  if Id=0 then Exit;
  RGB:=Round(UV.X);
  FillChar(P,SizeOf(P),0);
  Mask:=0;First:=0;Second:=0;
  for I:=0 to 5 do begin
    V:=Mesh.Indices[Tri*3+I];
    UV:=Mesh.UVOf(V);
    if (Mesh.OsmIdOf(V)<>Id) or (SurfaceKind(UV)<>Kind) or
       (Round(UV.X)<>RGB) then Exit;
    Code:=DecodeGrid(UV);
    if (Code and $3fff)<>Bits then Exit;
    J:=(Code shr 14) and 3;
    if ((Mask and (1 shl J))<>0) and
       ((P[J]-Mesh.PositionOf(V)).LengthSqr>0.00001) then Exit;
    if I<3 then First:=First or (1 shl J) else Second:=Second or (1 shl J);
    Mask:=Mask or (1 shl J);
    P[J]:=Mesh.PositionOf(V);
  end;
  if not FullRectangle(First,Second) then Exit;
  Up:=Vector3(0,P[2].Y-P[0].Y,0);
  if (Up.Y<6) or (Up.Y>180) or (Abs(P[0].Y-P[1].Y)>0.01) or
     ((P[0]+Up-P[2]).LengthSqr>0.0001) or
     ((P[1]+Up-P[3]).LengthSqr>0.0001) or ((P[1]-P[0]).LengthSqr<1) then Exit;
  N:=TVector3.CrossProduct(P[1]-P[0],Up).Normalize;
  if TVector3.DotProduct(N,Mesh.NormalOf(V))<0.999 then Exit;
  Sec.A:=P[0];Sec.B:=P[1];Sec.Triangle:=Tri;
  Top:=P[3].Y;
  Result:=True;
end;

{ Segment order can be reversed on the rear elevation and the two
  elevations may alternate in the index stream. Never merge across a
  corner, a floor change, a gap or a house boundary. }
procedure AppendSection(var Strips:TLayerStrips; const Sec:TSection;
  Id:Int64; Style,RGB,Cols,Floors:Integer; Top:Single);
var I,J,L,At:Integer; V:TVector3;
begin
  V:=(Sec.B-Sec.A).Normalize;
  for I:=High(Strips) downto 0 do with Strips[I] do begin
    if (Chart.Id<>Id) or (Strips[I].Kind<>Style) or (Color<>RGB) or
       (Strips[I].Rows<>Floors) or (Abs(Chart.MaxV-Top)>0.01) then Continue;
    L:=Length(Sections);
    if (Sections[L-1].B-Sec.A).LengthSqr<0.0001 then begin At:=L;J:=L-1 end
    else if (Sections[0].A-Sec.B).LengthSqr<0.0001 then begin At:=0;J:=0 end
    else Continue;
    if TVector3.DotProduct((Sections[J].B-Sections[J].A).Normalize,V)<0.96 then Continue;
    SetLength(Sections,L+1);
    if At=0 then Move(Sections[0],Sections[1],L*SizeOf(TSection));
    Sections[At]:=Sec;
    Inc(Strips[I].Columns,Cols);
    Exit;
  end;
  L:=Length(Strips);
  if L>=MaxCharts*2 then Exit;
  SetLength(Strips,L+1);
  Strips[L].Kind:=Style;Strips[L].Columns:=Cols;Strips[L].Rows:=Floors;
  with Strips[L] do begin
    Color:=RGB;
    Chart.Id:=Id;Chart.MinV:=Sec.A.Y;Chart.MaxV:=Top;
    SetLength(Sections,1);Sections[0]:=Sec;
  end;
end;

function SetupChord(var S:TLayerStrip):Boolean;
var I:Integer; D:TVector3;
begin
  Result:=False;
  with S.Chart do begin
    D:=S.Sections[High(S.Sections)].B-S.Sections[0].A;
    D.Y:=0;
    if (D.LengthSqr<1) or (D.LengthSqr>180*180) then Exit;
    Tangent:=D.Normalize;
    Normal:=Vector3(-Tangent.Z,0,Tangent.X);
    Distance:=TVector3.DotProduct(Normal,S.Sections[0].A);
    MinU:=TVector3.DotProduct(Tangent,S.Sections[0].A);
    MaxU:=TVector3.DotProduct(Tangent,S.Sections[High(S.Sections)].B);
    First:=-1;
    for I:=0 to High(S.Sections) do with S.Sections[I] do begin
      Start:=TVector3.DotProduct(Tangent,A);
      Finish:=TVector3.DotProduct(Tangent,B);
      if Finish-Start<0.9*(B-A).Length then Exit;
      Depth:=TVector3.DotProduct(Normal,A)-Distance;
      Slope:=TVector3.DotProduct(Normal,B-A)/(Finish-Start);
    end;
  end;
  Result:=True;
end;

function LayerDepth(const S:TLayerStrip; U:Single):Single;
var A,B,K:Integer;
begin
  A:=0;B:=High(S.Sections);
  while A<B do begin
    K:=(A+B) div 2;
    if U>S.Sections[K].Finish then A:=K+1 else B:=K;
  end;
  with S.Sections[A] do Result:=Depth+Slope*(U-Start);
end;

procedure AddLayerFace(var S:TLayerStrip; T:Integer; NearOnly:Boolean);
begin
  if S.Count=Length(S.Faces) then SetLength(S.Faces,Max(16,2*S.Count));
  S.Faces[S.Count].Tri:=T;
  S.Faces[S.Count].Trim:=NearOnly;
  Inc(S.Count);
end;

{ A tall end post can run deeper than the glazing box. Its returns are
  part of the near detail only if both ends of the vertical edge meet
  the same painted front. Test after gathering fronts, in either order. }
function MeetsPost(Mesh:TGroundCompositeMesh; const S:TLayerStrip;
  Side:Integer):Boolean;
var I,J,F,V,A:Integer;
    P,Edge:TVector3;
    Lo,Hi,D,Front:Single;
    Bottom,Top:Boolean;
begin
  Result:=False;
  Front:=-1e30;Lo:=1e30;Hi:=-1e30;
  A:=Mesh.Indices[Side*3];
  for J:=0 to 2 do begin
    P:=Mesh.PositionOf(Mesh.Indices[Side*3+J]);
    Lo:=Min(Lo,P.Y);Hi:=Max(Hi,P.Y);
    D:=TVector3.DotProduct(P,S.Chart.Normal);
    if D>Front then begin Edge:=P;Front:=D end;
  end;
  Bottom:=False;Top:=False;
  for I:=0 to S.Count-1 do begin
    if not S.Faces[I].Trim then Continue;
    F:=S.Faces[I].Tri*3;V:=Mesh.Indices[F];
    if (Mesh.UVOf(V).X<>Mesh.UVOf(A).X) or
       (TVector3.DotProduct(Mesh.NormalOf(V),S.Chart.Normal)<0.999) then Continue;
    for J:=0 to 2 do begin
      P:=Mesh.PositionOf(Mesh.Indices[F+J]);
      if (Abs(P.X-Edge.X)>0.002) or (Abs(P.Z-Edge.Z)>0.002) then Continue;
      if Abs(P.Y-Lo)<0.002 then Bottom:=True;
      if Abs(P.Y-Hi)<0.002 then Top:=True;
    end;
    if Bottom and Top then Exit(True);
  end;
end;

function MatchLayers(Mesh:TGroundCompositeMesh; var S:TLayerStrip; Head:Integer;
  const Next:array of Integer):Boolean;
var I,J,T,V,Kind,Supports,Ribs:Integer;
    P,N:TVector3;
    U,D,X0,X1,Y0,Y1,D0,D1,Facing,Area,Relief,SupportDepth:Single;
    Front,Narrow,Support,Backing:Boolean;
    Extent:TChart;
    Corners,Other:Integer;
    Limits:TVector4;
    Returns:TFacadeCells;
    ReturnCount:Integer;
begin
  Result:=False;
  ReturnCount:=0;Returns:=nil;
  if not SetupChord(S) then Exit;
  Backing:=S.Kind=ARCH_RIBBON;
  if Backing and (Length(S.Sections)<>1) then Exit;
  Supports:=0;Ribs:=0;SupportDepth:=0;Relief:=0;
  Extent:=S.Chart;
  Limits:=Vector4(0,0,0,0);Corners:=0;
  while Head>=0 do begin
    T:=Head;Head:=Next[T];V:=Mesh.Indices[T*3];
    if Mesh.OsmIdOf(V)<>S.Chart.Id then Continue;
    Kind:=SurfaceKind(Mesh.UVOf(V));
    if (Kind<>0) and not (Backing and (Kind=ARCH_RESIDENTIAL)) then Continue;
    { Only the opaque unlit finish produced by TPlacedMesh.Face.
      Ignore lights, glazed doors, awnings and unrelated wall finishes. }
    if (Kind=0) and (DecodeGrid(Mesh.UVOf(V))<>FacadeReliefFinish) then Continue;
    X0:=1e30;X1:=-1e30;Y0:=1e30;Y1:=-1e30;
    D0:=1e30;D1:=-1e30;
    with S.Chart do begin
      for J:=0 to 2 do begin
        P:=Mesh.PositionOf(Mesh.Indices[T*3+J]);
        U:=TVector3.DotProduct(P,Tangent);
        X0:=Min(X0,U);X1:=Max(X1,U);
        Y0:=Min(Y0,P.Y);Y1:=Max(Y1,P.Y);
        D:=TVector3.DotProduct(P,Normal)-Distance-LayerDepth(S,U);
        D0:=Min(D0,D);D1:=Max(D1,D);
      end;
      if (X0<MinU-0.64) or (X1>MaxU+0.64) or (Y0<MinV-0.24) or (Y1>MaxV+0.24) or
         (D0< -1.05) or (D1>0.72) then Continue;
      N:=Mesh.NormalOf(V);
      Facing:=TVector3.DotProduct(N,Normal);
      Front:=Facing>0.88;
      Narrow:=(X1-X0<1.6) or (Y1-Y0<1.6);
      if Backing then begin
        { Do not leave an isolated shadow caster behind the projected trim. }
        if (Kind=0) and (Abs(Facing)<0.01) and (Abs(N.Y)<0.01) and
           (D0<= -0.18) and (D1>0.005) and (D1<=0.32) and (X1-X0<0.015) and
           (Abs(Y0-MinV)<=0.18) and (Abs(Y1-MaxV)<=0.18) and
           (((X0>=MinU-0.30) and (X1<=MinU+0.02)) or
            ((X0>=MaxU-0.02) and (X1<=MaxU+0.30))) then begin
          if ReturnCount=Length(Returns) then SetLength(Returns,Max(8,ReturnCount*2));
          Returns[ReturnCount]:=T;Inc(ReturnCount);
          Continue;
        end;
        if D0< -0.75 then Continue;
        { Require a complete, parallel, slightly larger opaque rectangle.
          The two triangles for the support must span both dimensions.
          Keep the support, the ends of the box and any underlying wall. }
        Support:=(Kind=0) and (Facing>0.9999) and (D1-D0<0.005) and
          (D1< -0.01) and (D0> -0.36) and (X0<=MinU+0.002) and (X1>=MaxU-0.002) and
          (Y0<=MinV+0.002) and (Y1>=MaxV-0.002);
        if Support then begin
          Other:=BackingCorners(Mesh,T,Tangent,X0,X1,Y0,Y1);
          if Supports=0 then begin
            Corners:=Other;
            Limits:=Vector4(X0,X1,Y0,Y1);
          end else if not FullRectangle(Corners,Other) or
            (Abs(D0-SupportDepth)>0.005) or (Abs(Limits.X-X0)>0.003) or
            (Abs(Limits.Y-X1)>0.003) or (Abs(Limits.Z-Y0)>0.003) or
            (Abs(Limits.W-Y1)>0.003) then Exit;
          SupportDepth:=D0;
          Inc(Supports);
        end;
        if not (Support or ((Facing>0.999) and (D1-D0<0.01) and (D1< -0.36)) or
           ((Kind=0) and Narrow and (D1> -0.16) and (D0> -0.18))) then Continue;
        AddLayerFace(S,T,not Support and (D0> -0.18) and Narrow);
        if Front then begin
          Extent.MinU:=Min(Extent.MinU,X0);Extent.MaxU:=Max(Extent.MaxU,X1);
          Extent.MinV:=Min(Extent.MinV,Y0);Extent.MaxV:=Max(Extent.MaxV,Y1);
        end;
      end else begin
        { Only short closed reliefs on the glazing. Slab tops that run
          through the entire building and caps above the roof stay put. }
        if not Narrow or (D0< -0.42) then Continue;
        if Front and (D0>0.01) and (X1-X0>0.03) and (Y1-Y0>0.03) then begin
          Inc(Ribs);
          Relief:=Relief+(X1-X0)*(Y1-Y0)*0.5;
        end;
        AddLayerFace(S,T,True);
      end;
    end;
  end;
  if Backing then begin
    if Supports<>2 then Exit;
    for I:=0 to ReturnCount-1 do
      if MeetsPost(Mesh,S,Returns[I]) then AddLayerFace(S,Returns[I],True);
  end else if Ribs<2 then Exit;
  with S.Chart do begin
    Area:=(MaxU-MinU)*(MaxV-MinV);
    Extent.RoomGrid:=Vector4(S.Columns/(MaxU-MinU),S.Rows/(MaxV-MinV),MinU,MinV);
  end;
  Extent.Layer:=True;
  Extent.Bowed:=Length(S.Sections)>1;
  S.Chart:=Extent;
  for I:=0 to High(S.Sections) do begin
    T:=S.Sections[I].Triangle;
    AddLayerFace(S,T,Backing);AddLayerFace(S,T+1,Backing);
  end;
  { Rank by the area of conflicting surfaces, not by building size. }
  if Backing then Relief:=Area;
  S.Priority:=Round(Min(Area,Relief))+Ribs;
  Result:=True;
end;

{ Only index the relevant building IDs. Next is scratch space shared with
  the ordinary window pass, so a second per-triangle list is unnecessary. }
procedure CollectLayers(Mesh:TGroundCompositeMesh; var Strips:TLayerStrips;
  var Next:TFacadeCells);
const Slots=256;
var Heads:array[0..Slots-1] of Integer;
    Id:Int64; Sec:TSection; I,J,T,V,K,Kind,RGB,Columns,Rows:Integer;
    Top:Single;
begin
  T:=0;
  while T+1<Mesh.TriangleCount do begin
    if ReadSection(Mesh,T,Sec,Id,Kind,RGB,Columns,Rows,Top) then begin
      AppendSection(Strips,Sec,Id,Kind,RGB,Columns,Rows,Top);
      Inc(T);
    end;
    Inc(T);
  end;
  if Length(Strips)=0 then Exit;
  SetLength(Next,Mesh.TriangleCount);
  for I:=0 to High(Heads) do Heads[I]:=-2;
  for I:=0 to High(Strips) do Heads[Strips[I].Chart.Id and (Slots-1)]:=-1;
  for T:=0 to Mesh.TriangleCount-1 do begin
    V:=Mesh.Indices[T*3];K:=Mesh.OsmIdOf(V) and (Slots-1);
    if (Heads[K]< -1) or not IsArchitectureUV(Mesh.UVOf(V)) then Continue;
    Next[T]:=Heads[K];Heads[K]:=T;
  end;
  J:=0;
  for I:=0 to High(Strips) do begin
    K:=Strips[I].Chart.Id and (Slots-1);
    if not MatchLayers(Mesh,Strips[I],Heads[K],Next) then Continue;
    if I<>J then Strips[J]:=Strips[I];
    Inc(J);
  end;
  SetLength(Strips,J);
end;

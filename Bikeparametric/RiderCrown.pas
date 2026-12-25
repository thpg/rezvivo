unit RiderCrown;
{$mode objfpc}{$H+}
{ Local refinement of the silhouette at the closest LOD. The original index
  space stays intact for body profiles, correctives, attachments and LODs. }
interface

uses CastleVectors, X3DNodes;

type
  TCrownPoint=record
    Position,Normal:TVector3;
    Height:Single; { metres above the head pivot, or negative outside the crown }
  end;
  TCrownEdge=record
    A,B:Integer;
    Rise:Single;
  end;
  TCrownEdges=array of TCrownEdge;
  TCrownIndices=array of LongWord;

procedure CrownTopology(const Points:array of TCrownPoint;
  const Indices:array of LongWord;const Threshold:Single;
  out Edges:TCrownEdges;out Refined:TCrownIndices);
procedure BuildScalp(const G:TIndexedTriangleSetNode;out Edges:TCrownEdges);
procedure FitScalp(const G:TIndexedTriangleSetNode;const Edges:TCrownEdges);

implementation

uses Math;

procedure CrownTopology(const Points:array of TCrownPoint;
  const Indices:array of LongWord;const Threshold:Single;
  out Edges:TCrownEdges;out Refined:TCrownIndices);
var
  First,Next:array of Integer;
  NV,NI,NewV,NewI,I,A,B,C,U,V,W:Integer;

  function Midpoint(L,R:Integer):Integer;
  var P,Q:^TCrownPoint;H:Single;J:Integer;
  begin
    Result:=-1;
    if R<L then begin J:=L;L:=R;R:=J end;
    P:=@Points[L];Q:=@Points[R];
    if (P^.Height<0) or (Q^.Height<0) or (P^.Height+Q^.Height<0.204) then Exit;
    { Sag of the cubic Hermite arc at the middle of a smooth edge. }
    H:=TVector3.DotProduct(Q^.Position-P^.Position,Q^.Normal-P^.Normal)*0.125;
    if H<Threshold then Exit;
    J:=First[L];
    while J<>0 do begin
      if Edges[J-1].B=R then Exit(NV+J-1);
      J:=Next[J-1];
    end;
    if NewV=Length(Edges) then begin
      SetLength(Edges,NewV+128);SetLength(Next,NewV+128);
    end;
    Edges[NewV].A:=L;Edges[NewV].B:=R;Edges[NewV].Rise:=Min(H,0.002);
    Result:=NV+NewV;
    Next[NewV]:=First[L];Inc(NewV);First[L]:=NewV;
  end;

  procedure Tri(X,Y,Z:Integer); inline;
  begin
    Refined[NewI]:=X;Refined[NewI+1]:=Y;Refined[NewI+2]:=Z;
    Inc(NewI,3);
  end;

  procedure Pair(X,Y,Z,P,Q:Integer);
  var PX,PY,PZ:TVector3;
  begin
    Tri(P,Y,Q);
    PX:=Points[X].Position;PY:=Points[Y].Position;PZ:=Points[Z].Position;
    if ((PX+PY)*0.5-PZ).LengthSqr<((PY+PZ)*0.5-PX).LengthSqr then begin
      Tri(X,P,Z);Tri(P,Q,Z);
    end else begin
      Tri(X,P,Q);Tri(X,Q,Z);
    end;
  end;

begin
  Edges:=nil;Refined:=nil;
  NV:=Length(Points);NI:=Length(Indices);
  if (NI=0) or (NI mod 3<>0) or (NV>8192) or (NI>49152) then Exit;
  SetLength(First,NV);SetLength(Refined,NI+1536);
  NewV:=0;NewI:=0;
  for I:=0 to NI div 3-1 do begin
    A:=Indices[3*I];B:=Indices[3*I+1];C:=Indices[3*I+2];
    if (Cardinal(A)>=Cardinal(NV)) or (Cardinal(B)>=Cardinal(NV)) or
       (Cardinal(C)>=Cardinal(NV)) then begin Edges:=nil;Refined:=nil;Exit end;
    U:=Midpoint(A,B); V:=Midpoint(B,C); W:=Midpoint(C,A);
    if NewI+12>Length(Refined) then SetLength(Refined,NewI+1536);
    case Ord(U>=0)+2*Ord(V>=0)+4*Ord(W>=0) of
      0:Tri(A,B,C);
      1:begin Tri(A,U,C);Tri(U,B,C) end;
      2:begin Tri(B,V,A);Tri(V,C,A) end;
      4:begin Tri(C,W,B);Tri(W,A,B) end;
      3:Pair(A,B,C,U,V);
      6:Pair(B,C,A,V,W);
      5:Pair(C,A,B,W,U);
      7:begin Tri(A,U,W);Tri(U,B,V);Tri(W,V,C);Tri(U,V,W) end;
    end;
  end;
  SetLength(Edges,NewV);SetLength(Refined,NewI);
end;

procedure FitScalp(const G:TIndexedTriangleSetNode;const Edges:TCrownEdges);
var C:TCoordinateNode;N:TNormalNode;P,U:TVector3;I,J:Integer;
begin
  C:=TCoordinateNode(G.Coord);N:=TNormalNode(G.Normal);
  J:=C.FdPoint.Count-Length(Edges);
  for I:=0 to High(Edges) do with Edges[I] do begin
    U:=(N.FdVector.Items[A]+N.FdVector.Items[B]).Normalize;
    P:=(C.FdPoint.Items[A]+C.FdPoint.Items[B])*0.5+U*Rise;
    C.FdPoint.Items[J]:=P;N.FdVector.Items[J]:=U;
    if G.InternalOriginalCoords<>nil then G.InternalOriginalCoords[J]:=P;
    if G.InternalOriginalNormals<>nil then G.InternalOriginalNormals[J]:=U;
    Inc(J);
  end;
  C.FdPoint.Changed;N.FdVector.Changed;
end;

procedure BuildScalp(const G:TIndexedTriangleSetNode;out Edges:TCrownEdges);
var
  C:TCoordinateNode;N:TNormalNode;UV:TTextureCoordinateNode;T:TX3DNode;
  Points:array of TCrownPoint;Indices,Refined:TCrownIndices;
  Attr,Rest,Span,Surface:TFloatVertexAttributeNode;
  NV,NI,I,J,K,D,L,R,FromV,Joint:Integer;Y:Single;
begin
  Edges:=nil;
  if not (G.Coord is TCoordinateNode) or not (G.Normal is TNormalNode) or
     (G.Color<>nil) or (G.Tangent<>nil) or not G.NormalPerVertex or
     (G.InternalOriginalCoords<>nil) or (G.InternalOriginalNormals<>nil) then Exit;
  C:=TCoordinateNode(G.Coord);N:=TNormalNode(G.Normal);
  NV:=C.FdPoint.Count;NI:=G.FdIndex.Count;
  if (NV=0) or (NV>8192) or (NI>49152) or (N.FdVector.Count<>NV) or
    (G.FdSkinWeights0.Count<>NV) or (G.FdSkinJoints0.Count<>NV*4) then Exit;
  T:=G.TexCoord;
  if T is TMultiTextureCoordinateNode then begin
    if TMultiTextureCoordinateNode(T).FdTexCoord.Count<>1 then Exit;
    T:=TMultiTextureCoordinateNode(T).FdTexCoord[0];
  end;
  if not (T is TTextureCoordinateNode) then Exit;
  UV:=TTextureCoordinateNode(T);
  if UV.FdPoint.Count<>NV then Exit;
  Rest:=nil;Span:=nil;Surface:=nil;
  for I:=0 to G.FdAttrib.Count-1 do begin
    if not (G.FdAttrib[I] is TFloatVertexAttributeNode) then Exit;
    Attr:=TFloatVertexAttributeNode(G.FdAttrib[I]);
    if (Attr.NumComponents<1) or (Attr.NumComponents>4) or
       (Attr.FdValue.Count<>NV*Attr.NumComponents) then Exit;
    if Attr.NameField='riderSkinRest' then Rest:=Attr
    else if Attr.NameField='riderPsdSpan' then Span:=Attr
    else if Attr.NameField='riderSurfaceDelta' then Surface:=Attr
    else if (Attr.NameField<>'riderCentre') and (Attr.NameField<>'riderTissue') and
       (Attr.NameField<>'riderContactRest') and (Attr.NameField<>'riderGradient0') and
       (Attr.NameField<>'riderGradient1') and (Attr.NameField<>'riderGradient2') then Exit;
  end;
  if (Rest=nil) or (Rest.NumComponents<>4) or (Span=nil) or
     (Span.NumComponents<>3) or (Surface=nil) or (Surface.NumComponents<>4) then Exit;
  { The canonical 1.80 m head pivot is at 1.58 m. Leave temples and active
    brow vertices alone. Splitting a brow edge would need a new pose span. }
  SetLength(Points,NV);Joint:=-1;
  for I:=0 to NV-1 do begin
    Points[I].Height:=-1;
    Y:=Rest.FdValue.Items[4*I+1];
    if (Y<1.656) or (G.FdSkinWeights0.Items[I].X<>1) or
       (Span.FdValue.Items[3*I+1]>1) or
       ((Span.FdValue.Items[3*I+1]<>0) and (Y<1.698)) or
       (Surface.FdValue.Items[4*I]<>0) or (Surface.FdValue.Items[4*I+1]<>0) or
       (Surface.FdValue.Items[4*I+2]<>0) or (Surface.FdValue.Items[4*I+3]<>0) then Continue;
    if Joint<0 then Joint:=G.FdSkinJoints0.Items[I*4];
    if G.FdSkinJoints0.Items[I*4]<>Joint then Continue;
    Points[I].Height:=Y-1.58;
    Points[I].Position:=C.FdPoint.Items[I];Points[I].Normal:=N.FdVector.Items[I];
  end;
  SetLength(Indices,NI);
  for I:=0 to NI-1 do Indices[I]:=G.FdIndex.Items[I];
  CrownTopology(Points,Indices,0.00043,Edges,Refined);
  if Length(Edges)=0 then Exit;

  { Append only. Existing LOD maps and rig indices must remain unchanged.
    A span is a lookup into the pose atlas, never a float to interpolate. }
  UV.FdPoint.Items.Count:=NV+Length(Edges);
  G.FdSkinWeights0.Items.Count:=NV+Length(Edges);
  G.FdSkinJoints0.Items.Count:=4*(NV+Length(Edges));
  for J:=0 to G.FdAttrib.Count-1 do begin
    Attr:=TFloatVertexAttributeNode(G.FdAttrib[J]);
    Attr.FdValue.Items.Count:=(NV+Length(Edges))*Attr.NumComponents;
  end;
  for I:=0 to High(Edges) do begin
    L:=Edges[I].A;R:=Edges[I].B;
    UV.FdPoint.Items[NV+I]:=(UV.FdPoint.Items[L]+UV.FdPoint.Items[R])*0.5;
    G.FdSkinWeights0.Items[NV+I]:=G.FdSkinWeights0.Items[L];
    for J:=0 to 3 do G.FdSkinJoints0.Items[(NV+I)*4+J]:=G.FdSkinJoints0.Items[L*4+J];
    if Points[L].Height>Points[R].Height then FromV:=L else FromV:=R;
    for J:=0 to G.FdAttrib.Count-1 do begin
      Attr:=TFloatVertexAttributeNode(G.FdAttrib[J]);D:=Attr.NumComponents;
      if Attr=Span then
        for K:=0 to D-1 do Attr.FdValue.Items[(NV+I)*D+K]:=Attr.FdValue.Items[FromV*D+K]
      else
        for K:=0 to D-1 do Attr.FdValue.Items[(NV+I)*D+K]:=
          (Attr.FdValue.Items[L*D+K]+Attr.FdValue.Items[R*D+K])*0.5;
    end;
  end;
  C.FdPoint.Items.Count:=NV+Length(Edges);N.FdVector.Items.Count:=C.FdPoint.Count;
  G.FdIndex.Items.Count:=Length(Refined);
  for I:=0 to High(Refined) do G.FdIndex.Items[I]:=Refined[I];
  FitScalp(G,Edges);
  G.FdIndex.Changed;
end;
end.

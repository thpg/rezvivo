program HairShadowGeometryTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Math, CastleVectors, X3DNodes, RiderHairData;

var Checks,MeshCount,Fibres:Integer;WorstGap:Single;
procedure Check(Value:Boolean;const MessageText:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(MessageText);
end;

{ Check the actual geometry sent to CGE, including the portrait refinement.
  With the extra curvature switched off (helmet) the new triangles must
  tile the original surface. A missing or overlapping triangle changes
  its area. All silhouette detail belongs to the nearest level. }
procedure CheckCrown(H:TRiderHairData;L:Integer);
var G:TIndexedTriangleSetNode;C:TCoordinateNode;B:TFloatVertexAttributeNode;
  NV,NI,I,J,K,T,Extra:Integer; Area,Original:Double;P:TVector3;
  Splits:Integer;
  function SplitEdge(A,D:Integer):Boolean;
  var U,V:THairVertex; M:TVector3; Q:Integer;
  begin
    Result:=False;
    U:=H.Scalp[L].Vertices[A]; V:=H.Scalp[L].Vertices[D];
    if (U.Bind.X<>-1) or (V.Bind.X<>-1) or (U.Rest.Y+V.Rest.Y<0.204) or
       (TVector3.DotProduct(V.Position-U.Position,V.Normal-U.Normal)<0.00052*8) then Exit;
    M:=(U.Position+V.Position)*0.5;
    for Q:=NV to C.FdPoint.Count-1 do
      if (C.FdPoint.Items[Q]-M).Length<1e-7 then Exit(True);
    Check(False,'Missing midpoint on a long crown edge');
  end;
  function TwiceArea(const A,B,C:TVector3):Single;
  begin
    Result:=TVector3.CrossProduct(B-A,C-A).Length;
  end;
begin
  NV:=Length(H.Scalp[L].Vertices); NI:=Length(H.Scalp[L].Indices);
  G:=H.ScalpGeometry(L);
  try
    C:=G.Coord as TCoordinateNode;
    Extra:=C.FdPoint.Count-NV;
    if L>0 then begin
      Check((Extra=0) and (G.FdIndex.Count=NI),'Distant scalp was subdivided');
      Exit;
    end;
    Check((Extra>0) and (Extra<240),'Unexpected portrait vertex budget');
    { An open edge belongs to one triangle. The centre seam has two
      coincident vertices with separate indices. Count the uses of each
      split in the source triangles instead of assuming a closed mesh. }
    Splits:=0;
    for T:=0 to NI div 3-1 do with H.Scalp[L] do begin
      I:=Indices[3*T]; J:=Indices[3*T+1]; K:=Indices[3*T+2];
      if SplitEdge(I,J) then Inc(Splits);
      if SplitEdge(J,K) then Inc(Splits);
      if SplitEdge(K,I) then Inc(Splits);
    end;
    Check(G.FdIndex.Count=NI+3*Splits,'Crown edges were split inconsistently');
    Check(Splits>1.8*Extra,'Adjacent triangles did not share midpoints');
    B:=G.FdAttrib[0] as TFloatVertexAttributeNode;
    Check((B.NameField='riderHairBind') and
      (B.FdValue.Count=C.FdPoint.Count*4),'Scalp binding layout');
    for I:=NV to C.FdPoint.Count-1 do begin
      P:=C.FdPoint.Items[I];
      Check((B.FdValue.Items[4*I]=-1) and (P.Y>0.098),'Refined a lock or the nape');
      Check((B.FdValue.Items[4*I+1]>0.0004) and
        (B.FdValue.Items[4*I+1]<0.0021),'Unbounded crown displacement');
    end;
    Original:=0; Area:=0;
    for T:=0 to NI div 3-1 do with H.Scalp[L] do
      Original:=Original+TwiceArea(Vertices[Indices[3*T]].Position,
        Vertices[Indices[3*T+1]].Position,Vertices[Indices[3*T+2]].Position);
    for T:=0 to G.FdIndex.Count div 3-1 do begin
      I:=G.FdIndex.Items[3*T]; J:=G.FdIndex.Items[3*T+1]; K:=G.FdIndex.Items[3*T+2];
      Check((I>=0) and (J>=0) and (K>=0) and
        (Max(I,Max(J,K))<C.FdPoint.Count),'Crown index outside buffer');
      Check((B.FdValue.Items[4*I]=B.FdValue.Items[4*J]) and
        (B.FdValue.Items[4*I]=B.FdValue.Items[4*K]),'Triangle joined to a lock');
      Area:=Area+TwiceArea(C.FdPoint.Items[I],C.FdPoint.Items[J],C.FdPoint.Items[K]);
    end;
    WriteLn('Crown vertices added=',Extra,' area error=',Abs(Original-Area):0:10);
    Check(Abs(Original-Area)<Original*1e-6,'Changed surface under helmet');
  finally G.Free end;
end;

procedure Test(const Path:string);
var
  H:TRiderHairData;
  S:TFileStream;
  I,L:Integer;
  procedure CompareSource(const M:THairMesh;const Style:string);
  var
    N,K:LongWord;
    T:array of LongWord;
    A,B,J,X,Guide,Seg:Integer;
    Source:array of THairVertex;
    FromHelmet:TVector3;
    Gap,Weight:Single;
    TempleClearance:array[Boolean]of Single;
    DenseCore,Fringe:Boolean;
  begin
    S.ReadBuffer(N,SizeOf(N));
    S.ReadBuffer(K,SizeOf(K));
    { Scalp LOD 0..2 append procedural locks after the complete source
      mesh. Test the original triangles below, and isolate the new ones
      so no triangle can bridge the scalp and a collapsing lock. }
    if (Style='') and (L<=2) and (N>0) then begin
      Check((Length(M.Vertices)>N) and (Length(M.Indices)>K) and
        (Length(M.Indices) mod 3=0),'Missing procedural locks');
      for J:=Integer(N) to High(M.Vertices) do with M.Vertices[J] do begin
        Check(Bind.X=-2,'Invalid lock binding');
        Check((Bind.Y>=0) and (Bind.Y<=1) and (Bind.Z>=0) and
          (Bind.Z<=3) and (Bind.W>=0) and (Bind.W<=1),'Invalid lock coordinates');
        Check((Normal.Length>0.99) and (Normal.Length<1.01),'Invalid lock normal');
      end;
      for J:=Integer(K) to High(M.Indices) do
        Check((M.Indices[J]>=N) and (M.Indices[J]<Length(M.Vertices)),
          'Lock index outside appended vertices');
    end else
      Check((Length(M.Vertices)=N) and (Length(M.Indices)=K),'Visual mesh size changed');
    if (Style='') and (N>0) then begin
      SetLength(Source,N);
      S.ReadBuffer(Source[0],N*SizeOf(THairVertex));
      TempleClearance[False]:=0;TempleClearance[True]:=0;
      for J:=0 to Integer(N)-1 do with M.Vertices[J] do begin
        Check((Rest-Source[J].Rest).Length<1E-7,'Hairline anchor moved');
        Gap:=TVector3.DotProduct(Position-Source[J].Position,Normal);
        Check((Gap>=-1E-7) and (Gap<=0.0040),'Scalp displaced too far');
        if (Abs(Rest.X)>0.054) and (Abs(Rest.Y-0.10)<0.020) and
           (Abs(Rest.Z-0.065)<0.025) then
          TempleClearance[Rest.X>0]:=Max(TempleClearance[Rest.X>0],Gap);
        if Rest.Y<0.050 then Check(Abs(Gap)<1E-7,'Nape moved with the temple');
      end;
      if L=0 then
        Check(Min(TempleClearance[False],TempleClearance[True])>0.0025,
          'Insufficient temple clearance on the close-up mesh');
    end else if N>0 then begin
      SetLength(Source,N);
      S.ReadBuffer(Source[0],N*SizeOf(THairVertex));
      for J:=0 to Integer(N)-1 do with M.Vertices[J] do begin
        if Abs(Bind.Z-0.58)>0.001 then begin
          Check(CompareMem(@Source[J],@M.Vertices[J],SizeOf(THairVertex)),
            'Re-fitting flyaways changed a solid lock or a strand clump');
          Continue;
        end;
        Inc(Fibres);
        Check(((Position+HelmetDelta)-(Source[J].Position+Source[J].HelmetDelta)).Length<1E-6,
          'Flyaway has lost its helmet fit');
        Guide:=Round(Bind.X) div HairGuidePoints;
        Seg:=Min(Trunc(Bind.Y),HairGuidePoints-2);Weight:=Bind.Y-Seg;
        with H.Styles[I].Guides[Guide] do
          FromHelmet:=Helmet[Seg]*(1-Weight)+Helmet[Seg+1]*Weight;
        Gap:=(FromHelmet+HelmetDelta-M.Vertices[J].Rest).Length;
        WorstGap:=Max(WorstGap,Gap);
        Check(Gap<0.002,'Loose fibre bends away from hair mass');
      end;
    end;
    SetLength(T,K);
    if K>0 then S.ReadBuffer(T[0],K*SizeOf(LongWord));
    A:=0;
    B:=M.OpaqueTriangles*3;
    Check((B>=0) and (B<=Length(T)),'Invalid opaque range');
    for J:=0 to Length(T) div 3-1 do begin
      if (A<M.OpaqueTriangles*3) and CompareMem(@T[3*J],@M.Indices[A],12) then Inc(A,3)
      else begin
        Check((B+3<=Length(T)) and CompareMem(@T[3*J],@M.Indices[B],12),'Lost or reordered visual triangle');
        Inc(B,3);
      end;
    end;
    Check((A=3*M.OpaqueTriangles) and (B=Length(T)),'Unexpected extra triangles');
    if Style='' then Exit;
    Inc(MeshCount);
    for J:=0 to Length(T) div 3-1 do begin
      DenseCore:=True;
      Fringe:=False;
      for X:=0 to 2 do with M.Vertices[M.Indices[J*3+X]] do begin
        if (Bind.Z>=0.5) and not ((Style='ponytail') and (Bind.X>=12*HairGuidePoints)) then begin
          DenseCore:=False;
          if (Position.Z>=0.055) and (Position.Y<0.145) then Fringe:=True;
        end;
      end;
      if DenseCore then Check(J<M.OpaqueTriangles,'Solid braid or tail does not cast a shadow');
      if Fringe then Check(J>=M.OpaqueTriangles,'Fringe projected onto forehead');
    end;
    if (Style='ponytail') or (Pos('braid',Style)>0) or (Style='dreadlocks') then
      Check(M.OpaqueTriangles>0,'Missing opaque hair');
  end;
begin
  H:=TRiderHairData.Create(Path);
  try
    S:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
    try
      S.Seek(24,soBeginning); { shipped RZHR version 2 }
      for L:=0 to HairLodCount-1 do CompareSource(H.Scalp[L],'');
      for L:=0 to HairLodCount-1 do CheckCrown(H,L);
      for I:=0 to High(H.Styles) do begin
        S.Seek(16+SizeOf(THairGuides),soCurrent);
        for L:=0 to HairLodCount-1 do CompareSource(H.Styles[I].Mesh[L],H.Styles[I].Id);
      end;
      Check(S.Position=S.Size,'Incomplete groom data');
    finally S.Free end;
  finally H.Free end;
end;
var Root:string;
begin
  Root:=ParamStr(1);
  if Root='' then Root:='data/avatars/hair';
  Root:=IncludeTrailingPathDelimiter(Root);
  Test(Root+'FEM-groom.hair');
  Test(Root+'MEN-groom.hair');
  Check(Fibres>0,'Missing fine fibres');
  WriteLn('Flyaway vertices=',Fibres,' greatest gap from packed curve (mm)=',WorstGap*1000:0:3);
  WriteLn('PASS ',MeshCount,' hair meshes, ',Checks,' checks');
end.

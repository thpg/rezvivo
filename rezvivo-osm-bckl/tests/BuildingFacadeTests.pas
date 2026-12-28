program BuildingFacadeTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, Math, CastleVectors, X3DNodes, Osm3dGeomMesh,
  Osm3dGroundComposite, Osm3dBuildingFacade, Osm3dBuildingComposite,
  Osm3dTileBinary, Osm3dTileX3D, Osm3dSceneMaterials, Osm3dGpuGround,
  Osm3dRoadCurbs, Osm3dServiceWall, Osm3dArchitecture, Osm3dFacadeLayout,
  Osm3dBuildingFrontages, Osm3dGeomBuildings, Osm3dOsmData;
var Checks: Integer = 0;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  Inc(Checks);
  if not Condition then raise Exception.Create(MessageText);
end;

procedure Wall(Mesh: TGroundCompositeMesh; Id: Int64; const Origin,U: TVector3;
  Width, Height, FloorCount: Single; TriangleOnly: Boolean = False);
var Vert: TMeshVertex; I,Base: Integer; N: TVector3;
begin
  Base:=Mesh.VertexCount; N:=TVector3.CrossProduct(U,Vector3(0,1,0)).Normalize;
  for I:=0 to 3 do
  begin
    Vert.Position:=Origin;
    if (I=1) or (I=2) then Vert.Position:=Vert.Position+U*Width;
    if I>=2 then Vert.Position.Y:=Vert.Position.Y+Height;
    Vert.Normal:=N; Vert.OsmId:=Id;
    Vert.UV:=Vector2(0,0);
    if (I=1) or (I=2) then Vert.UV.X:=Width/4;
    if I>=2 then Vert.UV.Y:=FloorCount;
    Mesh.AppendVertex(Vert,0);
  end;
  Mesh.AppendTriangle(Base,Base+1,Base+2);
  if not TriangleOnly then Mesh.AppendTriangle(Base,Base+2,Base+3);
end;

function House(Id: Int64; const Offset: TVector3; Count: Integer = 1): TGroundCompositeMesh;
var I: Integer; P: TVector3;
begin
  Result:=TGroundCompositeMesh.Create('test-buildings',0.999);
  for I:=0 to Count-1 do
  begin
    P:=Offset+Vector3(I*24,0,0);
    Wall(Result,Id+I,P,Vector3(1,0,0),16,9,3);
    Wall(Result,Id+I,P+Vector3(16,0,0),Vector3(0,0,-1),12,9,3);
    Wall(Result,Id+I,P+Vector3(16,0,-12),Vector3(-1,0,0),16,9,3);
    Wall(Result,Id+I,P+Vector3(0,0,-12),Vector3(0,0,1),12,9,3);
  end;
  Result.TrimArrays;
end;

procedure TestStableBuildings;
var M0,M1: TGroundCompositeMesh; D0,D1: TBuildingFacadeData;
    I,J,Entrances: Integer; Offset,Delta,N: TVector3;
    A,B,C: Integer; Geo:TIndexedFaceSetNode;
begin
  Offset:=Vector3(12345,811,-23456);
  M0:=House(78123456789,Vector3(0,0,0)); M1:=House(78123456789,Offset);
  D0:=TBuildingFacadeData.Create(M0,True); D1:=TBuildingFacadeData.Create(M1,True);
  try
    Check(D0.HouseCount=1,'house identity');
    Check(Length(D0.Frames)=4,'four whole facades');
    Check(Length(D0.Info)=M0.VertexCount*4,'one packed attribute per vertex');
    Check(Length(D0.DetailVertices)>0,'near architecture generated');
    Check(Length(D0.DetailIndices) div 4<=BUILDING_DETAIL_PER_HOUSE,'per-house budget');
    Check(Length(D0.Info)=Length(D1.Info),'translation preserves topology');
    for I:=0 to High(D0.Info) do
      Check(Abs(D0.Info[I]-D1.Info[I])<0.001,'translation preserves facade seeds and height');
    Check(D0.Frames[0].Seed<>D0.Frames[2].Seed,'opposite parallel facades have distinct rooms');
    Entrances:=0;
    for I:=0 to High(D0.Frames) do if D0.Frames[I].Entrance then Inc(Entrances);
    Check(Entrances=1,'one consistent entrance per house');
    Check((Trunc(D0.Info[3]) div 65536) mod 2=1,'door flag reaches the material');
    for I:=0 to High(D0.Frames) do Check(D0.Frames[I].Rectangular,'full wall recognition');
    Check(Length(D0.DetailVertices)=Length(D1.DetailVertices),'translation preserves details');
    for I:=0 to High(D0.DetailVertices) do
    begin
      Delta:=D1.DetailVertices[I].Position-D0.DetailVertices[I].Position-Offset;
      Check(Delta.Length<0.004,'stable translated detail geometry');
      Check(Abs(D0.DetailVertices[I].Normal.Length-1)<0.0001,'unit detail normals');
      Check(D0.DetailVertices[I].Position.Y<=9.001,'details below roof');
      Check(D0.DetailVertices[I].Position.Y>=-0.001,'details above foundation');
    end;
    for I:=0 to Length(D0.DetailIndices) div 4-1 do
    begin
      A:=D0.DetailIndices[I*4]; B:=D0.DetailIndices[I*4+1]; C:=D0.DetailIndices[I*4+2];
      Check(D0.DetailIndices[I*4+3]=-1,'IFS triangle terminator');
      N:=TVector3.CrossProduct(D0.DetailVertices[B].Position-D0.DetailVertices[A].Position,
        D0.DetailVertices[C].Position-D0.DetailVertices[A].Position);
      Check(TVector3.DotProduct(N,D0.DetailVertices[A].Normal)>0.000001,'outward triangle winding');
      N:=TVector3.CrossProduct(D0.DetailVertices[B].Anchor-D0.DetailVertices[A].Anchor,
        D0.DetailVertices[C].Anchor-D0.DetailVertices[A].Anchor);
      Check(N.Length<0.0001,'far triangles collapse to a line without sliding component ends');
    end;
    Geo:=BuildCompositeIFS(M0,'bldUV','bldNormal',True,False);
    D0.AttachInfo(Geo);
    Check(Geo.FdAttrib.Count=4,'metadata attached alongside the existing streams');
    Geo.Free;
    Geo:=D0.DetailGeometry;
    Check(Geo<>nil,'detail X3D geometry');
    Check(Geo.FdAttrib.Count=3,'only color, normal and anchor detail streams');
    Geo.Free;
    for J:=0 to 4 do
    begin
      N:=BuildingFrameColor(J);
      Check((N.X>0) and (N.X<1),'frame color palette');
    end;
  finally D0.Free; D1.Free; M0.Free; M1.Free end;
end;

procedure TestDoorOpening;
var M:TGroundCompositeMesh; D:TBuildingFacadeData; F:TBuildingFacadeFrame;
    Lo,Hi:TVector2; I,J,K:Integer; P,MinP,MaxP:TVector3;
begin
  M:=House(99122,Vector3(0,0,0)); D:=TBuildingFacadeData.Create(M,True);
  try
    for I:=0 to High(D.Frames) do
    begin
      F:=D.Frames[I];
      if not F.DoorBounds(Lo,Hi) then Continue;
      Check(Hi.X-Lo.X>=1.10,'entrance has usable full width');
      Check((F.CanopyDepth>=0.789) and (F.CanopyDepth<=0.87),'entrance canopy for shadow');
      Check((F.CanopyRise>=0.259) and (F.CanopyRise<=0.371),'canopy is above diffuser');
      Check(Abs(Lo.Y)<0.001,'entrance reaches the footing');
      Check(Hi.Y>=2.30,'entrance has adult height');
      Check((Lo.X<0.30859375*F.U.Length) and (Hi.X>0.693359375*F.U.Length) and
        (Hi.Y>0.77734375*F.V.Y),'entrance fully replaces the first window');
      Check(Hi.X<F.U.Length,'entrance leaves the neighbouring window intact');
      { Test actual indexed triangles: the component atlas also contains
        pipes and shaped canopies, not just consecutive 24-vertex boxes. }
      for J:=0 to Length(D.DetailIndices) div 4-1 do
      begin
        MinP:=Vector3(1e30,1e30,1e30); MaxP:=-MinP;
        for K:=0 to 2 do
        begin
          P:=D.DetailVertices[D.DetailIndices[J*4+K]].Position-F.Origin;
          P:=Vector3(TVector3.DotProduct(P,F.U.Normalize),P.Y,
                     TVector3.DotProduct(P,F.Normal));
          MinP.X:=Min(MinP.X,P.X); MinP.Y:=Min(MinP.Y,P.Y); MinP.Z:=Min(MinP.Z,P.Z);
          MaxP.X:=Max(MaxP.X,P.X); MaxP.Y:=Max(MaxP.Y,P.Y); MaxP.Z:=Max(MaxP.Z,P.Z);
        end;
        if (MinP.Z<0.002) or (MinP.Z>0.8) then Continue;
        Check(not ((MaxP.X>Lo.X+0.001) and (MinP.X<Hi.X-0.001) and
          (MaxP.Y>Lo.Y+0.001) and (MinP.Y<Hi.Y-0.001)),
          'no old window sill or plinth crosses the doorway');
      end;
    end;
  finally D.Free; M.Free end;
end;

procedure TestDrainage;
const Count=1200;
var
  M,G:TGroundCompositeMesh;Ground:TGpuGroundTile;Geo:TIndexedFaceSetNode;
  D:TBuildingFacadeData;V:TMeshVertex;P,Q,A,B,C:TVector3;
  I,J,K,First,Index,PipeTriangles,Mouths:Integer;Id:Int64;
  Lowest,Highest:array[0..Count-1]of Single;
  Drop,Overhang,Ceiling:Single;
  procedure Skirt(const Origin,Along,Outward:TVector3);
  var SV:TMeshVertex;N,Bas:Integer;
  begin
    SV:=Default(TMeshVertex);SV.Normal:=Outward;SV.OsmId:=Id;
    Bas:=M.VertexCount;
    for N:=0 to 3 do begin
      SV.Position:=Origin+Vector3(0,9,0);
      if (N=1)or(N=2)then SV.Position:=SV.Position+Along*16;
      if N>=2 then SV.Position:=SV.Position+Outward*Overhang-Vector3(0,Drop,0);
      M.AppendVertex(SV,0);
    end;
    M.AppendTriangle(Bas,Bas+1,Bas+2);M.AppendTriangle(Bas,Bas+2,Bas+3);
  end;
begin
  M:=TGroundCompositeMesh.Create('drainage',0.999);
  G:=TGroundCompositeMesh.Create('outlet surface',0.999);
  Ground:=TGpuGroundTile.Create;Geo:=nil;D:=nil;
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    for J:=0 to 3 do begin
      V.Position:=Vector3(-50+1100*(J and 1),0,-50+900*(J shr 1));
      G.AppendVertex(V,0);
    end;
    G.AppendTriangle(0,2,1);G.AppendTriangle(1,2,3);
    Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);
    Ground.Add(Geo,2);
    for I:=0 to Count-1 do begin
      Lowest[I]:=1000;Highest[I]:=-1000;
      P:=Vector3((I mod 40)*24,0.48,(I div 40)*24);
      Id:=19690+I;
      if I mod 10=2 then P.Y:=4.18;
      { Most of the primary budget goes to steps. Interleaved short
        outbuildings leave a surplus without contributing long walls. }
      if Odd(I)then begin
        Wall(M,Id,P,Vector3(1,0,0),3.7,3,1);
        Continue;
      end;
      Wall(M,Id,P,Vector3(1,0,0),16,9,3);
      Wall(M,Id,P+Vector3(16,0,0),Vector3(0,0,-1),12,9,3);
      Wall(M,Id,P+Vector3(16,0,-12),Vector3(-1,0,0),16,9,3);
      Wall(M,Id,P+Vector3(0,0,-12),Vector3(0,0,1),12,9,3);
      if (I mod 10=4)or(I mod 10=6)then begin
        Drop:=0.20;Overhang:=0.40;
        if I mod 10=6 then begin Drop:=0.10;Overhang:=0.30 end;
        Skirt(P,Vector3(1,0,0),Vector3(0,0,1));
        Skirt(P+Vector3(16,0,-12),Vector3(-1,0,0),Vector3(0,0,-1));
      end;
      { A raised wing has no plinth. The rest are grounded. }
      if I mod 10=0 then
        { A lower point on a different wall must not support this wing. }
        Wall(M,Id,P-Vector3(0,0.60,6),Vector3(1,0,0),5,0.6,0)
      else begin
        Q:=Vector3(0,P.Y+0.12,0);
        Wall(M,Id,P-Q,Vector3(1,0,0),16,Q.Y,0);
        Wall(M,Id,P-Q+Vector3(16,0,-12),Vector3(-1,0,0),16,Q.Y,0);
      end;
      First:=M.VertexCount;V.OsmId:=Id;
      for J:=0 to 2 do begin
        case J of
          0:V.Position:=P+Vector3(0,9,0);
          1:V.Position:=P+Vector3(16,9,0);
          2:V.Position:=P+Vector3(8,11,-6);
        end;
        M.AppendVertex(V,MaterialIdForBuilding(0,True));
      end;
      M.AppendTriangle(First,First+1,First+2);
    end;
    M.TrimArrays;
    D:=TBuildingFacadeData.Create(M,True,Ground);
    Check(Length(D.DetailIndices)div 4<=BUILDING_DETAIL_MAX_TRIANGLES,'full tile drain limit');
    PipeTriangles:=0;Mouths:=0;
    for I:=0 to Length(D.DetailIndices)div 4-1 do begin
      First:=D.DetailIndices[I*4];
      if D.DetailVertices[First].Roughness=BUILDING_DETAIL_DRAIN_MOUTH then begin
        for K:=0 to 2 do begin
          J:=D.DetailIndices[I*4+K];
          Q:=D.DetailVertices[J].Color;
          Check(D.DetailVertices[J].Roughness=BUILDING_DETAIL_DRAIN_MOUTH,'outlet UV grouped');
          Check(Abs(Sqr(2*Q.X-1)+Sqr(2*Q.Y-1)-1)<0.006,'normalized aperture');
        end;
        A:=D.DetailVertices[First].Position;
        B:=D.DetailVertices[D.DetailIndices[I*4+1]].Position;
        C:=D.DetailVertices[D.DetailIndices[I*4+2]].Position;
        Check((A.Y<0.25)and(B.Y<0.25)and(C.Y<0.25),'opening stays at ground level');
        Check(TVector3.DotProduct(TVector3.CrossProduct(B-A,C-A).Normalize,
          D.DetailVertices[First].Normal)>0.999,'interior visible from below');
        Inc(Mouths);
      end;
      if D.DetailVertices[First].Roughness<BUILDING_DETAIL_DRAIN then Continue;
      A:=D.DetailVertices[First].Position;
      B:=D.DetailVertices[D.DetailIndices[I*4+1]].Position;
      C:=D.DetailVertices[D.DetailIndices[I*4+2]].Position;
      Check(TVector3.DotProduct(TVector3.CrossProduct(B-A,C-A),
        D.DetailVertices[First].Normal)>0,'drain winding');
      Inc(PipeTriangles);
      for K:=0 to 2 do begin
        J:=D.DetailIndices[I*4+K];P:=D.DetailVertices[J].Position;
        Q:=D.DetailVertices[J].Anchor;
        Check(Abs(P.Y-Q.Y)<0.0002,'LOD keeps pipe height');
        if P.Y<0.25 then Check(D.DetailVertices[J].Roughness=BUILDING_DETAIL_DRAIN,
          'uninterrupted outlet seam')
        else if P.Y<0.50 then Check(Abs(D.DetailVertices[J].Roughness-BUILDING_DETAIL_DRAIN-0.26961)<0.0001,
          'bend seam at one distance around the stem')
        else Check(Abs(D.DetailVertices[J].Roughness-BUILDING_DETAIL_DRAIN-P.Y+0.1094)<0.1,
          'socket spacing follows height above ground');
        Check((P-Q).Length<0.31,'pipe anchor on wall');
        Check(Abs(D.DetailVertices[J].Normal.Length-1)<0.0001,'unit drainage normal');
        Index:=Floor((Q.Z+14)/24)*40+Floor((Q.X+1)/24);
        Check((Index>=0)and(Index<Count),'drainage house index');
        if ((Index mod 10=4)or(Index mod 10=6))and(P.Y>8)then begin
          if Index mod 10=4 then Drop:=0.5 else Drop:=1/3;
          Ceiling:=9.48-Abs(P.Z-Q.Z)*Drop;
          Check((P.Y<=Ceiling+0.0002)and(P.Y>=Ceiling-0.004),
            'pipe cut under actual roof plane');
        end;
        Lowest[Index]:=Min(Lowest[Index],P.Y);Highest[Index]:=Max(Highest[Index],P.Y);
      end;
    end;
    for I:=0 to Count-1 do
      if Odd(I)or(I mod 10=0)then Check(Lowest[I]>500,'short and elevated walls excluded')
      else begin
        Check(Abs(Lowest[I]-0.167656)<0.001,'spout above pavement under a raised doorway');
        if I mod 10=2 then Check(Abs(Highest[I]-13.139)<0.001,'downhill basement still reaches the local floor')
        else if (I mod 10=4)or(I mod 10=6)then Check(Highest[I]>9.47,'under sloped roof')
        else Check(Abs(Highest[I]-9.439)<0.001,'drain starts at eave');
      end;
    Check(PipeTriangles>=12*480,'unused slots redistributed to complete drains');
    Check((Mouths>=4)and(Mouths mod 4=0),'complete hexagonal opening');
  finally D.Free;Ground.Free;Geo.Free;G.Free;M.Free end;
end;


procedure TestExclusions;
var M:TGroundCompositeMesh; D:TBuildingFacadeData;
begin
  M:=TGroundCompositeMesh.Create('no-windows',0.999);
  try
    Wall(M,37,Vector3(0,0,0),Vector3(1,0,0),16,9,0);
    D:=TBuildingFacadeData.Create(M,True);
    try Check(Length(D.DetailVertices)=0,'windowless walls remain undecorated') finally D.Free end;
  finally M.Free end;
  M:=TGroundCompositeMesh.Create('foundation',0.999);
  try
    Wall(M,37,Vector3(0,-0.45,0),Vector3(1,0,0),16,0.45,0.15);
    D:=TBuildingFacadeData.Create(M,True);
    try Check(Length(D.DetailVertices)=0,'no windows on foundation skirt') finally D.Free end;
  finally M.Free end;
  M:=TGroundCompositeMesh.Create('gable',0.999);
  try
    Wall(M,37,Vector3(0,0,0),Vector3(1,0,0),16,9,3,True);
    D:=TBuildingFacadeData.Create(M,True);
    try Check(Length(D.DetailVertices)=0,'no rectangular trim across triangular gables') finally D.Free end;
  finally M.Free end;
  M:=House(0,Vector3(0,0,0));
  D:=TBuildingFacadeData.Create(M,True);
  try Check(Length(D.DetailVertices)=0,'unidentified/tunnel geometry has no invented details')
  finally D.Free; M.Free end;
  M:=House(42,Vector3(0,0,0));
  D:=TBuildingFacadeData.Create(M,False);
  try
    Check(Length(D.DetailVertices)=0,'explicit material-only path');
    Check(Length(D.Info)>0,'material-only path retains weathering metadata');
  finally D.Free; M.Free end;
end;

procedure TestBudget;
var M:TGroundCompositeMesh; D:TBuildingFacadeData; Seen:array of Boolean;
    I,H:Integer;
begin
  M:=House(718273123,Vector3(0,0,0),1200);
  D:=TBuildingFacadeData.Create(M,True);
  try
    Check(D.HouseCount=1200,'merged houses retain identities');
    Check(Length(D.DetailIndices) div 4<=BUILDING_DETAIL_MAX_TRIANGLES,'hard tile geometry limit');
    Check(Length(D.DetailIndices) div 4>40000,'dense-city budget exercised');
    SetLength(Seen,1200);
    for I:=0 to Length(D.DetailVertices) div 24-1 do
    begin
      H:=Floor(D.DetailVertices[I*24].Anchor.X/24);
      if (H>=0) and (H<Length(Seen)) then Seen[H]:=True;
    end;
    for H:=0 to High(Seen) do Check(Seen[H],'details distributed across the whole city tile');
    Check(Length(D.Info)=M.VertexCount*4,'all houses retain material data after detail budget');
    Check(BuildingStableSeed(718273123)<>BuildingStableSeed(718273124),'different OSM identities');
    Check(BuildingStableSeed(718273123)=BuildingStableSeed(718273123),'deterministic identity');
  finally D.Free; M.Free end;
end;

procedure TestSpatialGroups;
var M:TGroundCompositeMesh; D:TBuildingFacadeData;
    Parts:TBuildingDetailGeometryArray; I,J,Tris:Integer;
    Shape:TShapeNode; Group:TCollisionNode; LOD:TLODNode;
    Coord:TCoordinateNode; Center:TVector3; Radius:Single;
begin
  M:=House(718273123,Vector3(-500,7,-300),40);
  D:=TBuildingFacadeData.Create(M,True);
  try
    Parts:=D.DetailGeometries; Tris:=0;
    Check(Length(Parts)>1,'near geometry divided into spatial cells');
    for I:=0 to High(Parts) do
    begin
      Inc(Tris,Parts[I].FdCoordIndex.Count div 4);
      Coord:=Parts[I].Coord as TCoordinateNode;
      for J:=0 to Parts[I].FdCoordIndex.Count-1 do
        Check(Parts[I].FdCoordIndex.Items[J]<Coord.FdPoint.Count,'cell indices rebased');
      Shape:=TShapeNode.Create; Shape.Geometry:=Parts[I];
      Group:=BuildingDetailGroup(Shape);
      Check(not Group.Enabled,'visual architecture excluded from collisions');
      LOD:=Group.FdChildren[0] as TLODNode;
      Center:=LOD.FdCenter.Value; Radius:=LOD.FdRange.Items[0]-BUILDING_DETAIL_FAR;
      for J:=0 to Coord.FdPoint.Count-1 do
        Check((Coord.FdPoint.Items[J]-Center).Length<=Radius+0.01,'LOD sphere encloses every trim');
      Check(LOD.FdChildren.Count=2,'outside cell uses empty LOD');
      Group.Free;
    end;
    Check(Tris=Length(D.DetailIndices) div 4,'spatial split preserves every triangle exactly once');
  finally D.Free; M.Free end;
end;

procedure TestExistingCache(const Path: string);
var Model: TTileModel; Builder:TGroundCompositeBuilder; M:TGroundCompositeMesh;
    Rec:TTileMeshRec; D:TBuildingFacadeData; I,Rectangles:Integer;
begin
  Model:=TTileBinary.LoadFile(Path,[tblMeshes]);
  Builder:=TGroundCompositeBuilder.Create('cached-building-test',0.999); M:=nil; D:=nil;
  try
    for I:=0 to Model.MeshCount-1 do
    begin
      Rec:=Model.Meshes[I];
      if (Rec.Material>=smkBuildingWall0) and (Rec.Material<=smkBuildingWall9) then
        Builder.Append(Rec.Mesh,MaterialIdForBuilding(Ord(Rec.Material)-Ord(smkBuildingWall0),False));
    end;
    M:=Builder.Finalize(nil); D:=TBuildingFacadeData.Create(M,True);
    Check(D.HouseCount>0,'cached houses found');
    Check(Length(D.DetailIndices) div 4<=BUILDING_DETAIL_MAX_TRIANGLES,'real tile respects budget');
    Rectangles:=0;
    for I:=0 to High(D.Frames) do if D.Frames[I].Rectangular then Inc(Rectangles);
    if Rectangles>0 then
      Check(Length(D.DetailVertices)>0,'existing binary cache accepts near details without rebuilding')
    else
      Check(Length(D.DetailVertices)=0,'cached windowless buildings remain undecorated');
    WriteLn('CACHE ',ExtractFileName(Path),': houses=',D.HouseCount,
      ', rectangular facades=',Rectangles,'/',Length(D.Frames),
      ', detail triangles=',Length(D.DetailIndices) div 4,
      ', metadata bytes=',Length(D.Info)*SizeOf(Single));
  finally D.Free; M.Free; Builder.Free; Model.Free end;
end;

procedure TestGarageGrade;
const N=6; Span=20.28;
var G,M:TGroundCompositeMesh;Ground:TGpuGroundTile;Geo:TIndexedFaceSetNode;
  D:TBuildingFacadeData;I,Variant,Fronts:Integer;V:TMeshVertex;X,Datum:Single;
begin
  for Variant:=0 to 1 do begin
    G:=TGroundCompositeMesh.Create('court',1);
    M:=TGroundCompositeMesh.Create('garage',1);Ground:=TGpuGroundTile.Create;
    D:=nil;Geo:=nil;
    try
      Wall(M,222,TVector3.Zero,Vector3(1,0,0),Span,3.8,0);
      Wall(M,222,Vector3(0,-1.2,0),Vector3(1,0,0),Span,1.2,0.18);
      for I:=0 to 3 do begin
        M.Verts[I].UV.X:=M.Verts[I].UV.X*4;
        M.Verts[I].UV.Y:=-ServiceCode(SERVICE_ROW,Span);
        V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
        X:=-2+26*(I and 1);
        V.Position:=Vector3(X,X*0.04-0.94,-1+7*(I shr 1));
        if Variant=0 then G.AppendVertex(V,GROUND_MAT_PAVEMENT)
        else G.AppendVertex(V,GROUND_MAT_WATER);
      end;
      G.AppendTriangle(0,2,1);G.AppendTriangle(1,2,3);
      Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);
      Ground.Add(Geo,G.TriangleCount);
      D:=TBuildingFacadeData.Create(M,True,Ground);
      Fronts:=0;
      for I:=0 to High(D.DetailVertices) do with D.DetailVertices[I] do begin
        if Abs(Roughness-1.375)>0.001 then Continue;
        if Normal.Z<0.99 then Continue;
        Inc(Fronts);Datum:=Position.X*0.04-0.94;
        if Color.Y<0.1 then
          Check((Position.Y<=Datum) and (Position.Y>Datum-0.28),'gate clear of ground')
        else Check((Position.Y>Datum+2.10) and (Position.Y<Datum+2.72),'gate too high');
      end;
      if Variant=0 then Check(Fronts=4*N,'missing stepped gates on sloping garage row')
      else Check(Fronts=0,'garage face in water');
    finally D.Free;Ground.Free;Geo.Free;G.Free;M.Free end;
  end;
end;

procedure TestServiceFront;
var M,G:TGroundCompositeMesh; D:TBuildingFacadeData; Ground:TGpuGroundTile;
    Geo:TIndexedFaceSetNode;I,J,Code,Variant:Integer;
    Height:Single;
  procedure Strip(L,R,Z0,Z1:Single;Surface:Integer);
  var I,K:Integer;V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);K:=G.VertexCount;
    for I:=0 to 3 do begin
      V.Position:=Vector3(L+(R-L)*(I and 1),0,Z0+(Z1-Z0)*(I shr 1));
      if Variant=3 then V.Position.Y:=-0.11+0.15*V.Position.Z;
      G.AppendVertex(V,Surface);
    end;
    G.AppendTriangle(K,K+2,K+1);G.AppendTriangle(K+1,K+2,K+3);
  end;
begin
  Check(ServiceCode(2,1.5)=0,'bay too narrow');
  Check(ServiceCode(1,150)=0,'long utility wall overflow');
  Check(not ServiceBand(-1000001),'architecture band conflict');
  for Variant:=0 to 4 do begin
    G:=TGroundCompositeMesh.Create('yard',0.999);Ground:=TGpuGroundTile.Create;
    M:=TGroundCompositeMesh.Create('utility',0.999);
    D:=nil;Geo:=nil;
    try
      Height:=0.03;
      if Variant=3 then Height:=0.83;
      if Variant=4 then Height:=0.32;
      for J:=0 to 1 do begin
        Wall(M,99921,Vector3(J*12,Height,-J*8),Vector3(1-2*J,0,0),12,3,0);
        if Variant<4 then Code:=ServiceCode(SERVICE_ROW,12)
        else Code:=ServiceCode(SERVICE_HOUSE,12);
        for I:=J*4 to J*4+3 do begin
          M.Verts[I].UV.X:=M.Verts[I].UV.X*4;
          M.Verts[I].UV.Y:=-Code;
        end;
      end;
      if Variant=2 then Strip(-2,14,-4,5,GROUND_MAT_WATER)
      else Strip(-2,14,-4,5,GROUND_MAT_GRASS);
      if Variant=1 then Strip(-2,14,-14,-7,GROUND_MAT_ASPHALT)
      else Strip(-2,14,-14,-7,GROUND_MAT_ROAD_MAJOR);
      Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);
      Ground.Add(Geo,G.TriangleCount);
      D:=TBuildingFacadeData.Create(M,True,Ground);
      Check(Length(D.Frames)=0,'utility encoded as glazed facade');
      for I:=0 to M.VertexCount-1 do begin
        Check(Abs(D.Info[I*4]+D.Info[I*4+1]-3)<0.001,'utility story height');
        Check((Round(D.Info[I*4+3]) and not SERVICE_DOOR)=Code,'utility dimensions');
        Check(((Round(D.Info[I*4+3]) and SERVICE_DOOR)<>0)=
          (((Variant in [0,4]) and (I<4)) or ((Variant=1) and (I>=4))),
          Format('utility opening variant %d vertex %d',[Variant,I]));
      end;
      Check((Length(D.DetailVertices)>0)=(Variant in [0,1,4]),'opening needs a threshold');
    finally D.Free;Ground.Free;Geo.Free;G.Free;M.Free end;
  end;
end;

procedure TestApproach;
var M,G:TGroundCompositeMesh; D:TBuildingFacadeData; Ground:TGpuGroundTile;
    Geo:TIndexedFaceSetNode;Lo,Hi:TVector2; I,Entry,Variant:Integer; P:TVector3;
    MinZ,MaxZ:Single;
  procedure Strip(L,R,Z0,Z1:Single;Surface:Integer);
  var I,K:Integer;V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);K:=G.VertexCount;
    for I:=0 to 3 do begin
      V.Position:=Vector3(L+(R-L)*(I and 1),0,Z0+(Z1-Z0)*(I shr 1));
      if Variant=3 then V.Position.Y:=-0.11+0.15*V.Position.Z;
      G.AppendVertex(V,Surface);
    end;
    G.AppendTriangle(K,K+2,K+1);G.AppendTriangle(K+1,K+2,K+3);
  end;
begin
  for Variant:=0 to 3 do begin
    G:=TGroundCompositeMesh.Create('ground',0.999);Ground:=TGpuGroundTile.Create;
    M:=TGroundCompositeMesh.Create('tall',0.999);
    Wall(M,99921,TVector3.Zero,Vector3(1,0,0),24,30,10);
    if Variant=0 then begin
      Strip(-3,7,-4,6,GROUND_MAT_WATER);
      Strip(7,17,-4,1.9,GROUND_MAT_GRASS);
      Strip(7,17,1.9,6,GROUND_MAT_ROAD_FOOTWAY);
      Strip(17,30,-4,6,GROUND_MAT_ROAD_MAJOR);
    end else if Variant=1 then Strip(-3,30,-4,6,GROUND_MAT_WATER)
    else if Variant=2 then Strip(-3,30,-4,6,GROUND_MAT_ROAD_MAJOR)
    else Strip(-3,30,-4,6,GROUND_MAT_GRASS);
    Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);
    Ground.Add(Geo,G.TriangleCount);
    D:=TBuildingFacadeData.Create(M,True,Ground);
    try
      Entry:=-1;
      for I:=0 to High(D.Frames) do if D.Frames[I].Entrance then begin
        Check(Entry<0,'one entrance');Entry:=I;
      end;
      if Variant=0 then begin
        Check(Entry>=0,'accessible entrance on a tall wall');
        Check(D.Frames[Entry].DoorBounds(Lo,Hi),'visible entrance');
        Check((Lo.X>7)and(Hi.X<17),'door opens towards a footway');
        Check((Trunc(D.Info[3]) div 524288)=Floor(Lo.X/D.Frames[Entry].U.Length),
          'door bay matches the shader');
        MinZ:=1e6;MaxZ:=-1e6;
        for I:=0 to High(D.DetailVertices) do begin
          P:=D.DetailVertices[I].Position;
          if TVector3.Equals(P,D.DetailVertices[I].Anchor)and(P.Y<0.08)then begin
            MinZ:=Min(MinZ,P.Z);MaxZ:=Max(MaxZ,P.Z);
            Check((P.X>7)and(P.X<17),'landing crosses neither water nor carriageway');
          end;
        end;
        Check((MinZ<0.1)and(MaxZ>=1.9)and(MaxZ<2.6),'short level approach reaches the footway');
      end else if Variant=3 then begin
        Check(Entry>=0,'slope lost a viable threshold');
        Check(Length(D.EntryPads)=1,'missing grass exclusion for the inclined landing');
        Check((D.EntryPads[0].Along.Z>0.9) and (D.EntryPads[0].Along.Y>0.06),
          'entrance footprint does not follow the hill');
        Check(Abs(D.TileEntryPads(1.12)[0].Origin.X*1.12-D.EntryPads[0].Origin.X)<0.001,
          'grass footprint applies east scaling twice');
        MinZ:=1e6;MaxZ:=-1e6;
        for I:=0 to High(D.DetailVertices) do begin
          P:=D.DetailVertices[I].Position;
          if D.DetailVertices[I].Roughness=BUILDING_DETAIL_STEP then begin
            Check((D.DetailVertices[I].Color.Z>0.0) and
              (Abs(D.DetailVertices[I].Color.X)<=D.DetailVertices[I].Color.Z+0.001),
              'landing material uses local metric coordinates');
          end;
          if TVector3.Equals(P,D.DetailVertices[I].Anchor) and (P.Y<0.24) and
             (D.DetailVertices[I].Normal.Y>0.85) then begin
            MinZ:=Min(MinZ,P.Z);MaxZ:=Max(MaxZ,P.Z);
            Check((P.Y>-0.108+0.15*P.Z) and (P.Y<0.09+0.15*P.Z),
              'landing floats above or vanishes under the rising verge');
          end;
        end;
        Check((MinZ<0.1) and (MaxZ>0.85),'sloping lawn lost the entrance landing');
      end else Check(Entry=-1,'do not build into water or across motor lanes');
    finally D.Free;M.Free;Ground.Free;Geo.Free;G.Free end;
  end;
end;

procedure TestMeasuredBalcony;
var M:TGroundCompositeMesh;D:TBuildingFacadeData;Layouts:TFacadeLayouts;
    I,J,Pass,K,PlateEnds:Integer;V:TBuildingDetailVertex;Levels:array[1..2] of Boolean;
    Panels:TFacadePanels;
begin
  SetLength(Layouts,1);
  with Layouts[0] do begin
    OsmId:=6742;A:=Vector2(0,0);B:=Vector2(10.03,0);
    SetLength(Bays,1);Bays[0].Width:=4;Bays[0].BalconyFloors:=6;
    BalconyWidth:=0.75;BalconyDepth:=0.92;
    SetLength(Cornices,1);Cornices[0]:=1;
  end;
  for Pass:=0 to 1 do begin
    M:=TGroundCompositeMesh.Create('bay-and-skirt',0.999);
    { The 90 cm foundation has 0.18 UV height and must never be treated
      as a building with five-metre storeys. The last bay ends at a corner. }
    for J:=0 to 1 do
      if J=Pass then
        Wall(M,6742,Vector3(0,9.1,0),Vector3(1,0,0),10.03,0.9,0.18)
      else begin
        for I:=0 to 1 do Wall(M,6742,Vector3(4*I,10,0),Vector3(1,0,0),4,12,3);
        Wall(M,6742,Vector3(8,10,0),Vector3(1,0,0),2.03,12,3);
      end;
    SetLength(Panels,2);
    for I:=0 to 1 do with Panels[I] do begin
      Center:=Vector3(3+2*Abs(Pass-I),13.85,0.05);
      Normal:=Vector3(0,0,1);HalfWidth:=1.06;HalfHeight:=0.30;
    end;
    D:=TBuildingFacadeData.Create(M,True,nil,0,0,Layouts,nil,Panels);
    try
      Check(D.AuthoredBalconies=4,'balcony spans a corner or a storey is missing');
      FillChar(Levels,SizeOf(Levels),0);
      for V in D.DetailVertices do begin
        Check(V.Position.X<10.05,'balcony extends past measured wall');
        if (V.Position.Z<0.90) or (V.Normal.Y<0.99) then Continue;
        for I:=1 to 2 do if Abs(V.Position.Y-(10+4*(I+0.045)))<0.01 then Levels[I]:=True;
      end;
      Check(Levels[1] and Levels[2],'slab crosses glazed opening or moved with foundation');
      K:=0;
      for I:=0 to M.VertexCount-1 do if D.Info[I*4+3]< -1.5 then begin
        Check(D.Info[I*4+3]= -4,'balcony openings on wrong storeys');
        Check(Floor(D.Info[I*4+1]/512)=1200,'packed height drift');
        Check(M.PositionOf(I).X<8.01,'balcony door beyond last full bay');
        Inc(K);
      end;
      Check(K=8,'missing exit or exit outside real balcony');
      PlateEnds:=0;
      for I:=0 to Length(D.DetailIndices)div 4-1 do begin
        V:=D.DetailVertices[D.DetailIndices[I*4]];
        if (Abs(V.Roughness-0.87)>0.001) or (V.Position.Y>14.005) then Continue;
        for J:=0 to 2 do begin
          K:=D.DetailIndices[I*4+J];
          if V.Position.X<3 then
            Check(D.DetailVertices[K].Position.X<1.90,'cornice intersects the left plate')
          else Check(D.DetailVertices[K].Position.X>6.10,'cornice intersects the right plate');
        end;
        PlateEnds:=PlateEnds or (1 shl Ord(V.Position.X>3));
      end;
      Check(PlateEnds=3,'neighbouring signs deleted the entire cornice');
    finally D.Free;M.Free end;
  end;
end;

procedure TestDenseEntrances;
const Total=1200;
var M,G:TGroundCompositeMesh;D:TBuildingFacadeData;Ground:TGpuGroundTile;
    Geo:TIndexedFaceSetNode;V:TMeshVertex;I,K,Row,Column:Integer;P:TVector3;
    Steps:array[0..Total-1] of Integer;Seen:array[0..Total-1] of Boolean;
begin
  G:=TGroundCompositeMesh.Create('ground',0.999);Ground:=TGpuGroundTile.Create;
  V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
  for I:=0 to 3 do begin
    V.Position:=Vector3(-10+660*(I and 1),0,-10+500*(I shr 1));
    G.AppendVertex(V,0);
  end;
  G.AppendTriangle(0,2,1);G.AppendTriangle(1,2,3);
  Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);Ground.Add(Geo,G.TriangleCount);
  M:=TGroundCompositeMesh.Create('raised-entrances',0.999);
  FillChar(Steps,SizeOf(Steps),0);FillChar(Seen,SizeOf(Seen),0);
  for I:=0 to Total-1 do
    Wall(M,990000+I,Vector3((I mod 40)*16,0.804,(I div 40)*16),Vector3(1,0,0),12,8,2);
  D:=TBuildingFacadeData.Create(M,True,Ground);
  try
    Check(Length(D.DetailIndices)div 4<=BUILDING_DETAIL_MAX_TRIANGLES,'dense steps bypassed the tile cap');
    for I:=0 to High(D.Frames) do if D.Frames[I].Entrance then Seen[D.Frames[I].House]:=True;
    for I:=0 to High(D.DetailVertices) do with D.DetailVertices[I] do
      if (Roughness=BUILDING_DETAIL_STEP) and (Normal.Y>0.9) then begin
        P:=Position;Column:=Floor(P.X/16);Row:=Floor(P.Z/16);K:=Column+40*Row;
        Check((K>=0) and (K<Total),'stair outside footprint');
        Check(TVector3.Equals(P,Anchor),'necessary steps disappear with trim');
        Steps[K]:=Steps[K] or (1 shl Round(P.Y*5/0.804));
      end;
    for I:=0 to Total-1 do begin
      Check(Seen[I],'valid door discarded on a dense tile');
      Check(Steps[I]=$3e,'incomplete flight at a raised entrance');
    end;
  finally D.Free;M.Free;Ground.Free;Geo.Free;G.Free end;
end;

procedure TestEntrancesOnGround;
var M,G:TGroundCompositeMesh; D:TBuildingFacadeData; Ground:TGpuGroundTile;
    Geo:TIndexedFaceSetNode; V:TMeshVertex; I,J,N,Rails:Integer; MinY,MaxY,Y:Single;
    Parts:TBuildingDetailGeometryArray;
begin
  G:=TGroundCompositeMesh.Create('ground',0.999); Ground:=TGpuGroundTile.Create;
  V:=Default(TMeshVertex); V.Normal:=Vector3(0,1,0);
  for I:=0 to 3 do begin
    V.Position:=Vector3(-50+100*(I and 1),0,-50+100*(I shr 1));
    G.AppendVertex(V,0);
  end;
  G.AppendTriangle(0,2,1);G.AppendTriangle(1,2,3);
  Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);Ground.Add(Geo,2);
  M:=House(99122,Vector3(0,0.60,0));D:=TBuildingFacadeData.Create(M,True,Ground);
  try
    Check(Ground.SampleGeometry(1,1,0.6,False,Y) and (Abs(Y)<0.001),'same ground index samples doorway');
    N:=0;MinY:=1e9;MaxY:=-1e9;
    for I:=0 to High(D.DetailVertices) do
      if TVector3.Equals(D.DetailVertices[I].Position,D.DetailVertices[I].Anchor) then begin
        Inc(N);MinY:=Min(MinY,D.DetailVertices[I].Position.Y);MaxY:=Max(MaxY,D.DetailVertices[I].Position.Y);
      end;
    Check(N>0,'raised entrance has persistent steps');
    Rails:=0;
    for I:=0 to High(D.DetailVertices) do with D.DetailVertices[I] do
      if (Abs(Roughness-0.44)<0.001) and (Normal.Y>0.5) and (Normal.Y<0.98) then begin
        Check((Position.Y>0.37) and (Position.Y<1.56),'handrail slope or height');
        Inc(Rails);
      end;
    Check(Rails=16,'two descending rails on each side of the entrance');
    Check(MinY<0,'steps embedded in ground');Check(Abs(MaxY-0.60)<0.001,'landing meets doorway threshold');
    Parts:=D.DetailGeometries;N:=0;
    for I:=0 to High(Parts) do begin
      if Parts[I].X3DName='BuildingStructure' then Inc(N);
      for J:=0 to Parts[I].FdCoordIndex.Count-1 do
        Check(Parts[I].FdCoordIndex.Items[J]<(Parts[I].Coord as TCoordinateNode).FdPoint.Count,'step batch indices');
      Parts[I].Free;
    end;
    Check(N>0,'steps have independent persistent LOD batches');
  finally D.Free;M.Free;Ground.Free;Geo.Free;G.Free end;
end;

procedure TestCrossingCurbs;
var M:TGroundCompositeMesh; Model:TTileModel; C:TCurbMesh; V:TMeshVertex;
    Seg:TTileRoadSeg; I,J,K,Count:Integer; Center:TVector3; MinX,MaxX:Single;
begin
  for J:=0 to 1 do begin
    M:=TGroundCompositeMesh.Create('intersection',0.999);Model:=TTileModel.Create;
    SetLength(Model.BuildingObstacles,3);
    for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
      MinX:=-1;MaxX:=1;MinZ:=10;MaxZ:=12;
    end;
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=101;
    V.Position:=Vector3(-12,0,0);M.AppendVertex(V,24);
    V.Position:=Vector3(12,0,0);M.AppendVertex(V,24);
    V.Position:=Vector3(0,0,-4);M.AppendVertex(V,24);M.AppendTriangle(0,1,2);
    V.OsmId:=0;
    V.Position:=Vector3(-12,0,0);M.AppendVertex(V,0);
    V.Position:=Vector3(12,0,0);M.AppendVertex(V,0);
    V.Position:=Vector3(0,0,5);M.AppendVertex(V,0);M.AppendTriangle(4,3,5);
    V.OsmId:=102;
    V.Position:=Vector3(-3,J*3,-10);M.AppendVertex(V,25);
    V.Position:=Vector3(3,J*3,-10);M.AppendVertex(V,25);
    V.Position:=Vector3(3,J*3,10);M.AppendVertex(V,25);
    V.Position:=Vector3(-3,J*3,10);M.AppendVertex(V,25);
    M.AppendTriangle(6,8,7);M.AppendTriangle(6,9,8);
    Seg:=Default(TTileRoadSeg);Seg.WayId:=102;Seg.X0:=0;Seg.X1:=0;
    Seg.Z0:=-10;Seg.Z1:=10;Seg.Width:=6;Seg.IsBridge:=J=1;Model.AddRoadSeg(Seg);
    C:=Default(TCurbMesh);
    try
      Count:=AppendUrbanRoadCurbs(M,Model,Vector3(0,0,0),1,C);
      Check(Count>0,'outside intersection curb remains');
      Count:=0;
      for I:=0 to Length(C.Indices) div 3-1 do begin
        Center:=(C.Positions[C.Indices[I*3]]+C.Positions[C.Indices[I*3+1]]+C.Positions[C.Indices[I*3+2]])/3;
        MinX:=1e9;MaxX:=-1e9;
        for K:=0 to 2 do begin
          MinX:=Min(MinX,C.Positions[C.Indices[I*3+K]].X);
          MaxX:=Max(MaxX,C.Positions[C.Indices[I*3+K]].X);
        end;
        if (MinX<2.7) and (MaxX> -2.7) and (Center.Y>0.01) then Inc(Count);
      end;
      if J=0 then Check(Count=0,'no raised curb inside crossing road')
      else Check(Count>0,'bridge above does not clip ground curb');
    finally Model.Free;M.Free end;
  end;
end;

procedure TestNarrowTerrainCurbs;
var M:TGroundCompositeMesh; Model:TTileModel; C:TCurbMesh;
    I,J,Mat,Count:Integer; Gap:Single;
  procedure Quad(X0,X1,Z0,Z1:Single; Material:Integer; Owner:Int64);
  var V:TMeshVertex; First,K:Integer;
  begin
    First:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Owner;
    for K:=0 to 3 do begin
      V.Position:=Vector3(X0+(X1-X0)*(K and 1),0,Z0+(Z1-Z0)*(K shr 1));
      M.AppendVertex(V,Material);
    end;
    M.AppendTriangle(First,First+2,First+1);M.AppendTriangle(First+1,First+2,First+3);
  end;
begin
  for J:=0 to 2 do begin
    M:=TGroundCompositeMesh.Create('narrow-terrain',0.999);Model:=TTileModel.Create;
    try
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=-1;MaxX:=1;MinZ:=10;MaxZ:=12;
      end;
      Gap:=0.4;if J=1 then Gap:=1.2;
      Mat:=0;if J=2 then Mat:=8;
      Quad(-5,5,-8,0,24,101);Quad(-5,5,0,Gap,Mat,0);Quad(-5,5,Gap,Gap+8,24,102);
      Quad(5,13,0,Gap,24,103);
      C:=Default(TCurbMesh);Count:=AppendUrbanRoadCurbs(M,Model,Vector3(0,0,0),1,C);
      if J=0 then Check(Count=0,'no overlapping curbs on narrow anonymous terrain sliver')
      else if J=1 then Check(Count>0,'wide terrain median retains curbs')
      else Check(Count>0,'explicit mapped island retains curbs');
    finally Model.Free;M.Free end;
  end;
end;

procedure TestAuthoredWeatherCoordinates;
var M:array[0..1] of TGroundCompositeMesh;D:array[0..1] of TBuildingFacadeData;
    V:TMeshVertex;I,J:Integer;Offset:TVector3;UV:TVector2;
begin
  UV:=ArchitectureUV($D0C8B8,0.8,0);
  for J:=0 to 1 do begin
    M[J]:=TGroundCompositeMesh.Create('authored-wall',0.999);
    Offset:=Vector3(J*310000,J*180,J*-270000);
    for I:=0 to 3 do begin
      V:=Default(TMeshVertex);V.OsmId:=78123456789;V.UV:=UV;
      V.Position:=Offset+Vector3((I and 1)*16,(I shr 1)*9,0);
      V.Normal:=Vector3(0,0,1);M[J].AppendVertex(V,0);
    end;
    M[J].AppendTriangle(0,1,2);M[J].AppendTriangle(1,3,2);M[J].TrimArrays;
    D[J]:=TBuildingFacadeData.Create(M[J],False);
    Check(Abs(D[J].Info[3]-9)<0.001,'wall-only authored mesh keeps its eave fallback');
    D[J].Free;
    { A pitched roof must not move wall contact shading to the ridge. }
    V.UV:=Vector2(0,0);V.Normal:=Vector3(0,0.8,-0.6);
    V.Position:=Offset+Vector3(0,9,0);M[J].AppendVertex(V,6);
    V.Position:=Offset+Vector3(16,9,0);M[J].AppendVertex(V,6);
    V.Position:=Offset+Vector3(8,13,6);M[J].AppendVertex(V,6);
    M[J].AppendTriangle(4,5,6);M[J].TrimArrays;
    D[J]:=TBuildingFacadeData.Create(M[J],False);
  end;
  try
    for I:=0 to 3 do begin
      Check(TVector2.Equals(M[0].UVOf(I),UV),'authored packed material is not overwritten');
      Check(Abs(D[0].Info[I*4+3]-9)<0.001,'authored material gets eave height, not ridge height');
      Check(Abs(D[0].Info[I*4+1]-(I shr 1)*9)<0.001,'authored base-relative height');
      Check(D[0].Info[I*4+2]>0,'authored house identity is retained');
    end;
    for I:=0 to High(D[0].Info) do
      Check(Abs(D[0].Info[I]-D[1].Info[I])<0.001,'authored weather stable 310 km from origin');
  finally for J:=0 to 1 do begin D[J].Free;M[J].Free end end;
end;

procedure TestAuthoredPlinth;
var M:TGroundCompositeMesh;D:TBuildingFacadeData;V:TMeshVertex;
  I,K:Integer;Base,Drop:Single;
begin
  Base:=183.5;
  for K:=0 to 1 do begin
    Drop:=0.27+K*2.6;
    M:=TGroundCompositeMesh.Create('authored-wall-plinth',0.999);
    try
      V:=Default(TMeshVertex);V.OsmId:=7845321;V.Normal:=Vector3(0,0,1);
      V.UV:=ArchitectureUV($7AC0AD,0.84,0);
      for I:=0 to 3 do begin
        V.Position:=Vector3((I and 1)*12,Base+(I shr 1)*10,0);
        M.AppendVertex(V,0);
      end;
      M.AppendTriangle(0,1,2);M.AppendTriangle(1,3,2);
      for I:=0 to 3 do begin
        V.Position:=Vector3((I and 1)*12,Base-(1-(I shr 1))*Drop,0);
        V.UV:=Vector2((I and 1)*3,(I shr 1)*Min(0.18,Drop/3));
        M.AppendVertex(V,0);
      end;
      M.AppendTriangle(4,5,6);M.AppendTriangle(5,7,6);M.TrimArrays;
      D:=TBuildingFacadeData.Create(M,True);
      try
        for I:=4 to 7 do begin
          Check(Abs(D.Info[I*4]-(M.PositionOf(I).Y-Base))<0.0001,'foundation relative to wall contact');
          Check(D.Info[I*4+3]=-1,'foundation uses one material on both triangles');
        end;
        Check(Length(D.DetailVertices)=0,'no automatic windows on authored plinth');
        Check(IsArchitectureUV(M.UVOf(0)),'authored finish retained');
      finally D.Free end;
    finally M.Free end;
  end;
end;

procedure TestAuthoredWindowPanes;
const Corner:array[0..5]of Integer=(0,1,2,0,2,3);
var M:array[0..1]of TGroundCompositeMesh;D:array[0..1]of TBuildingFacadeData;
    V:TMeshVertex;UV:TVector2;I,J,W,C:Integer;Offset:TVector3;
begin
  UV:=ArchitectureUV($506070,0.13,0,1);
  for J:=0 to 1 do begin
    M[J]:=TGroundCompositeMesh.Create('authored-panes',0.999);Offset:=Vector3(J*310000,J*180,J*-270000);
    for W:=0 to 1 do begin
      for I:=0 to 5 do begin
        C:=Corner[I];V:=Default(TMeshVertex);V.OsmId:=78123456789;V.Normal:=Vector3(0,0,1);V.UV:=UV;
        V.Position:=Offset+Vector3(W*4,0,0);
        if C in [1,2] then V.Position.X:=V.Position.X+1.5;
        if C in [2,3] then V.Position.Y:=V.Position.Y+2;
        M[J].AppendVertex(V,0);
      end;
      M[J].AppendTriangle(W*6,W*6+1,W*6+2);M[J].AppendTriangle(W*6+3,W*6+4,W*6+5);
    end;
    M[J].TrimArrays;D[J]:=TBuildingFacadeData.Create(M[J],False);
  end;
  try
    Check(D[0].AuthoredPanes=2,'duplicated fan vertices join into two independent panes');
    for I:=0 to 11 do begin
      C:=Corner[I mod 6];
      Check(Abs(D[0].Info[I*4]-Ord(C in [1,2]))<0.001,'pane-local horizontal UV');
      Check(Abs(D[0].Info[I*4+1]-Ord(C in [2,3]))<0.001,'pane-local vertical UV');
      Check(Abs(D[0].Info[I*4+3]-0.75)<0.001,'non-square pane aspect');
      Check(TVector2.Equals(M[0].UVOf(I),UV),'pane paint/material payload preserved');
    end;
    Check(D[0].Info[2]<>D[0].Info[6*4+2],'separate windows have stable separate identities');
    for I:=0 to High(D[0].Info) do
      Check(Abs(D[0].Info[I]-D[1].Info[I])<0.001,'pane layout stable 310 km from origin');
  finally for J:=0 to 1 do begin D[J].Free;M[J].Free end end;
end;

procedure TestUtilityAccess;
{ Two possible faces in reverse submission orders. A narrow alley
  is not an approach even if a path passes beyond the next shed. }
var M,G:TGroundCompositeMesh;D:TBuildingFacadeData;Ground:TGpuGroundTile;
    Geo:TIndexedFaceSetNode;Variant,I,J,K:Integer;V:TMeshVertex;Block:Boolean;
  procedure Plane(A,B:Single;Surface:Integer);
  var N,F:Integer;
  begin
    F:=G.VertexCount;
    for N:=0 to 3 do begin
      V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
      V.Position:=Vector3(-10+22*(N and 1),0,A+(B-A)*(N shr 1));
      G.AppendVertex(V,Surface)
    end;
    G.AppendTriangle(F,F+2,F+1);G.AppendTriangle(F+1,F+2,F+3)
  end;
begin
  for Variant:=0 to 3 do begin
    Block:=Variant>=2;
    M:=TGroundCompositeMesh.Create('utility-access',1);
    G:=TGroundCompositeMesh.Create('yard',1);
    Ground:=TGpuGroundTile.Create;D:=nil;Geo:=nil;
    try
      Plane(-10,3.8,GROUND_MAT_GRAVEL);Plane(3.8,7.0,GROUND_MAT_ROAD_FOOTWAY);
      Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);
      Ground.Add(Geo,G.TriangleCount);
      for K:=0 to 1 do begin
        J:=K xor (Variant and 1);
        Wall(M,34125,Vector3(J*4,0.01,-J*3),Vector3(1-2*J,0,0),4,2.7,0);
        for I:=K*4 to K*4+3 do begin
          M.Verts[I].UV.X:=M.Verts[I].UV.X*4;
          M.Verts[I].UV.Y:=-ServiceCode(SERVICE_HOUSE,4)
        end
      end;
      if Block then begin
        Wall(M,34126,Vector3(4,0,1.12),Vector3(-1,0,0),4,2.7,0);
        Wall(M,34126,Vector3(0,0,3.32),Vector3(1,0,0),4,2.7,0);
      end;
      D:=TBuildingFacadeData.Create(M,True,Ground);
      for I:=0 to 7 do
        Check(((Round(D.Info[I*4+3]) and SERVICE_DOOR)<>0)=
          ((M.NormalOf(I).Z<0)=Block),'door should face nearest unblocked footway')
    finally D.Free;Ground.Free;Geo.Free;G.Free;M.Free end
  end
end;

procedure TestUtilityMaterials;
var W:TOSMWay;P:TRoofParams;Faces:TRoofGeometry;Wall:TWallParams;
    I,Sides,Rows:Integer;UV:TVector2;E:TMeshVertex;M:TMesh;
    Builder:TGroundCompositeBuilder;ResultMesh:TGroundCompositeMesh;
    Mats:TMaterialIdArray;
begin
  W:=TOSMWay.Create(100);
  M:=TMesh.Create('utility');
  Builder:=TGroundCompositeBuilder.Create('test mixed roofs',0.999);
  ResultMesh:=nil;
  try
    W.Tags.Add('roof:material','tar_paper');
    P:=MakeRoofParams(13,0,W.Tags);
    SetLength(P.Footprint,5);
    P.Footprint[0]:=Vector3(10,13,10);P.Footprint[1]:=Vector3(20,13,10.03);
    P.Footprint[2]:=Vector3(30,13,10);P.Footprint[3]:=Vector3(30,13,0);
    P.Footprint[4]:=Vector3(10,13,0);
    FillOMBBInRoofParams(P,P.Footprint);
    Faces:=TRoofBuilder.BuildFlat(P);
    Check(Faces.Valid and (Faces.VertexCount>=6),'utility roof geometry');
    for I:=0 to Faces.VertexCount-1 do begin
      Check(BitumenDeckUV(Faces.Vertices[I].UV,UV),'tagged roofing felt');
      Check((Abs(UV.X)<3) and (Abs(UV.Y)<3),'bounded local roof coordinates')
    end;
    P.Tags:=nil;
    Faces:=TRoofBuilder.BuildFlat(P);
    Check(not BitumenDeckUV(Faces.Vertices[0].UV,UV),'untagged roof reclassified');
    Check(not BitumenDeckUV(Vector2(6400,-8191),UV),'shifted legacy coordinates');
    Wall:=Default(TWallParams);Wall.BaseY:=0;Wall.EaveY:=13;
    Wall.Footprint:=P.Footprint;Wall.Service:=SERVICE_SIDING;
    Wall.NoWindows:=True;Wall.Levels:=4;Wall.LevelHeightM:=3;
    Wall.TargetWindowWM:=3;Wall.FoundationBottomY:=-0.2;
    TWallsBuilder.BuildWalls(Wall,M);
    Sides:=0;
    for I:=0 to M.VertexCount-1 do begin
      E:=M.VertexAt[I];
      if ServiceBand(E.UV.Y) then begin
        Check((-Round(E.UV.Y) and 15)=SERVICE_SIDING,'service coating lost');
        Inc(Sides)
      end
    end;
    Check(Sides=20,'cladding omitted at almost straight survey point');
    ApplyRoofGeometryToMesh(Faces,M,False);
    SetLength(Mats,M.VertexCount);
    Rows:=M.VertexCount-Faces.VertexCount;
    for I:=0 to High(Mats) do
      if I<Rows then Mats[I]:=3 else Mats[I]:=6;
    Builder.Append(M,3,[],Mats);ResultMesh:=Builder.Finalize;
    Sides:=0;Rows:=0;
    for I:=0 to ResultMesh.VertexCount-1 do begin
      case ResultMesh.MatIdOf(I) of
        3:Inc(Sides);
        6:Inc(Rows);
        else Check(False,'bad material assignment')
      end
    end;
    Check((Rows>=4) and (Sides>=16),'roof merged into wall palette')
  finally ResultMesh.Free;Builder.Free;M.Free;W.Free end
end;

procedure TestFrontageRules;
var W:TOSMWay;Line,Doors:TFrontageSites;Half:TEntryWidths;
begin
  W:=TOSMWay.Create(51);
  try
    W.Tags.Add('building','service');W.Tags.Add('building:material','vinyl');
    Check(ServiceKind(W.Tags)=SERVICE_SIDING,'cladding from explicit vinyl tag');
    Check((ServiceCode(ServiceKind(W.Tags),12.5) and 15)=8,'cladding band');
    Check(ServiceSpan(ServiceCode(SERVICE_SIDING or SERVICE_DOOR,12.5))=12.5,'cladding span');
    Check(ServiceCode(SERVICE_NONE,10)=0,'unassigned service style');
    Check(ServiceCode(SERVICE_DOOR,10)=0,'orphaned service door');
    W.Tags.Add('building:part','yes');
    Check(ServiceKind(W.Tags)=SERVICE_NONE,'service part must keep its own shell')
  finally W.Free end;
  W:=TOSMWay.Create(52);
  try
    W.Tags.Add('building','office'); W.Tags.Add('entrance','main');
    Check(StreetEntry(W.Tags) and OfficeFront(W.Tags),'main commercial door');
    W.Tags.Add('level','1');
    Check(not StreetEntry(W.Tags),'upper floor door');
  finally W.Free end;
  W:=TOSMWay.Create(53);
  try
    W.Tags.Add('building','apartments'); W.Tags.Add('entrance','yes');
    W.Tags.Add('access','no');
    Check(not StreetEntry(W.Tags) and not OfficeFront(W.Tags),'closed residential door')
  finally W.Free end;
  SetLength(Line,5);SetLength(Doors,2);
  Line[0]:=Vector3(0,0,0);Line[1]:=Vector3(5,0,0);Line[2]:=Vector3(8,0,0);
  Line[3]:=Vector3(13,0,0);Line[4]:=Vector3(8,0,-12);
  Doors[0]:=Line[0];Doors[1]:=Vector3(0,0,10);
  Check(Length(PlanEntryBays(Line,Doors))=0,'no spanning corners or unattached nodes');
  Doors[0]:=Line[1];Doors[1]:=Line[2];Half:=PlanEntryBays(Line,Doors);
  Check((Length(Half)=5) and (Abs(Half[1]+Half[2]-3)<0.001),'two close openings fit in edge');
  Line[2].X:=7;Doors[1]:=Line[2];Half:=PlanEntryBays(Line,Doors);
  Check((Length(Half)=0) or ((Half[1]=0) and (Half[2]=0)),'overlapping entries');
end;

procedure TestMappedDoor(Style,Surface:Integer;Reverse,Interleave:Boolean);
var
  P:TWallParams;WallMesh:TMesh;V:TMeshVertex;I,J,K,N,Count,EntryFrames,StepVertices,Rail1,Rail2:Integer;
  M,G:TGroundCompositeMesh;Ground:TGpuGroundTile;Geo:TIndexedFaceSetNode;
  D:TBuildingFacadeData;Frame:TBuildingFacadeFrame;Lo,Hi,L0,H0:TVector2;
  Center:TVector3;IsOffice,Safe:Boolean;Q:array[0..6] of TVector3;
begin
  IsOffice:=Style<>0;Safe:=Surface=GROUND_MAT_PAVEMENT;
  P:=Default(TWallParams);P.Frontage:=Style;
  P.Levels:=6;P.BaseY:=0.62;P.EaveY:=24.62;P.LevelHeightM:=4;
  P.TargetWindowWM:=3;P.FoundationBottomY:=-0.08;
  Q[0]:=Vector3(0,0,0);Q[1]:=Vector3(5,0,0.023);
  Q[2]:=Vector3(12,0,0);Q[3]:=Vector3(17,0,0);Q[4]:=Vector3(24,0,0);
  Q[5]:=Vector3(24,0,-12);Q[6]:=Vector3(0,0,-12);
  SetLength(P.Footprint,7);
  for I:=0 to 6 do begin
    if Reverse then J:=6-I else J:=I;
    P.Footprint[I]:=Q[J]
  end;
  SetLength(P.Entries,2);P.Entries[0]:=Q[1];P.Entries[1]:=Q[3];
  WallMesh:=TMesh.Create;M:=TGroundCompositeMesh.Create('offices',0.999);
  G:=TGroundCompositeMesh.Create('approach',1);Ground:=TGpuGroundTile.Create;
  D:=nil;Geo:=nil;
  try
    TWallsBuilder.BuildWalls(P,WallMesh);
    Count:=0;
    for I:=0 to WallMesh.VertexCount-1 do begin
      V:=WallMesh.VertexAt[I];V.OsmId:=400001;
      if (FrontageCode(V.UV.X) and FRONT_ENTRY)<>0 then Inc(Count);
      M.AppendVertex(V,0);
    end;
    Check(Count=16,'two mapped doors retain the survey node in each half');
    N:=WallMesh.TriangleCount;
    for I:=0 to N-1 do begin
      if Interleave then K:=(I mod 2)*(N div 2)+(I div 2) else K:=I;
      K:=3*K;
      M.AppendTriangle(WallMesh.Indices[K],WallMesh.Indices[K+1],WallMesh.Indices[K+2])
    end;
    M.TrimArrays;
    for I:=0 to 3 do begin
      V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
      V.Position:=Vector3(-10+50*(I and 1),0,-20+40*(I shr 1));
      G.AppendVertex(V,Surface)
    end;
    G.AppendTriangle(0,2,1);G.AppendTriangle(1,2,3);
    Geo:=BuildCompositeIFS(G,'gcUV','gcNormal',True,False);Ground.Add(Geo,G.TriangleCount);
    D:=TBuildingFacadeData.Create(M,True,Ground);
    Count:=0;EntryFrames:=0;
    for Frame in D.Frames do begin
      if Frame.Entrance then Inc(Count);
      if (Frame.Frontage and FRONT_ENTRY)=0 then Continue;
      Inc(EntryFrames);
      Check(Frame.Rectangular and (Frame.Office=IsOffice),'shared entrance panel');
      Check(Frame.Entrance=Safe,'no front stairs above a carriageway or water');
      Center:=Frame.Origin+Frame.U*0.5;
      Check((Min(Abs(Center.X-5),Abs(Center.X-17))<0.003) and
        (Abs(Center.Z)<0.025),'preserve mapped entrance');
      if Safe then begin
        Check(Frame.DoorBounds(Lo,Hi),'door bounds');
        Check(Abs(Lo.X+Hi.X-Frame.U.Length)<0.001,'opening centred on mapped node');
        Check(((Hi.X-Lo.X)>2)=IsOffice,'double door width');
        Frame.PaneBounds(0,1,L0,H0);
        Check(((H0.X-L0.X)>0.70)=IsOffice,'office size on upper floor')
      end
    end;
    Check((EntryFrames=2) and (Count=2*Ord(Safe)),'extra or missing doors');
    StepVertices:=0;Rail1:=0;Rail2:=0;
    for I:=0 to High(D.DetailVertices) do with D.DetailVertices[I] do begin
      if Abs(Roughness-BUILDING_DETAIL_STEP)<0.001 then Inc(StepVertices);
      if (Abs(Roughness-0.44)<0.001) and (Abs(Position.Z)>0.7) and (Position.Y<1.6) then begin
        if Abs(Position.X-5)<1.5 then Inc(Rail1);
        if Abs(Position.X-17)<1.5 then Inc(Rail2)
      end
    end;
    if Safe then Check((Rail1>0) and (Rail2>0),'rails at both independent flights');
    Check((StepVertices>0)=Safe,'permanent stairs only on safe ground');
    for I:=0 to M.VertexCount-1 do begin
      Check(Abs(M.UVOf(I).X)<24,'packed wall hint leaked to texture');
      if Safe and IsOffice and (M.UVOf(I).Y>0.2) then
        Check((Trunc(D.Info[I*4+2]) and BUILDING_USE_BIT)<>0,'office bit lost')
    end;
    Check((Length(D.DetailIndices) div 4)<=BUILDING_DETAIL_MAX_TRIANGLES,'entry detail cap');
  finally D.Free;Ground.Free;Geo.Free;G.Free;M.Free;WallMesh.Free end
end;

var Arg:Integer;
begin
  try
    TestUtilityAccess;TestUtilityMaterials;TestFrontageRules;
    TestMappedDoor(FRONT_OFFICE,GROUND_MAT_PAVEMENT,False,True);
    TestMappedDoor(0,GROUND_MAT_PAVEMENT,True,False);
    TestMappedDoor(FRONT_OFFICE,GROUND_MAT_WATER,False,False);
    TestMappedDoor(0,GROUND_MAT_ROAD_MAJOR,False,True);
    TestStableBuildings; TestDoorOpening; TestDrainage; TestExclusions; TestBudget; TestSpatialGroups;
    TestGarageGrade; TestServiceFront; TestApproach; TestEntrancesOnGround; TestDenseEntrances; TestMeasuredBalcony; TestCrossingCurbs; TestNarrowTerrainCurbs;TestAuthoredWeatherCoordinates;TestAuthoredPlinth;TestAuthoredWindowPanes;
    for Arg:=1 to ParamCount do TestExistingCache(ParamStr(Arg));
    WriteLn('PASS: ',Checks,' building facade checks');
  except on E:Exception do begin WriteLn('FAIL: ',E.Message); Halt(1) end end;
end.

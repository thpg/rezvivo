program MixedPathJunctionTests;
{$mode objfpc}{$H+}
{ Build a complete ground mesh from OSM objects. No cached tile, mesh
  patch, material binding, graphics context or network is involved. }
uses {$ifdef UNIX}cthreads,{$endif} SysUtils,Math,CastleVectors,
  Osm3dGeoMath,Osm3dGeoTileGrid,Osm3dHeightmap,Osm3dOsmData,
  Osm3dChunk,Osm3dGeomBuilder,Osm3dStudioSettings,Osm3dSceneAssembler,
  Osm3dGeomVegetation,Osm3dGroundComposite,Osm3dRoadSurface,Osm3dGeomFences,
  Osm3dGeomMesh,Osm3dCarveGround,Osm3dGeomRoads,Osm3dCarveLattice,Osm3dCarveCell,
  Osm3dGeomSurface,Osm3dWorkerPool;

procedure Check(OK:Boolean;const Msg:string);
begin
  if not OK then raise Exception.Create(Msg);
end;

{ A junction wedge shares a vertex with a through strip. Building its
  diagonals first used to consume the collinear end of the left edge.
  Area alone cannot detect this. The ground inherits the missing paving. }
procedure CheckConstrainedEdge(Scale:Integer; Mirror:Boolean);
const Size=344;
var
  Items:TCarveItemArray;
  South,North:TLatticePointArray;
  Tris:TCarveTriArray;
  A,B:TLatticePoint;
  I:Integer;
  Shared,PathSide:Integer;
  Area,Part:Int64;
  function Pt(X,Z:Integer):TLatticePoint;
  begin
    if Mirror then X:=Size-X;
    Result.X:=X*Scale;Result.Z:=Z*Scale;
  end;
  function IsShared(const U,V:TLatticePoint):Boolean;
  begin
    Result:=(LatSame(U,A) and LatSame(V,B)) or (LatSame(U,B) and LatSame(V,A));
  end;
begin
  A:=Pt(176,0);B:=Pt(42,Size);
  if Mirror then begin
    South:=[Pt(327,0),Pt(212,0),A];
    North:=[Pt(194,Size),B];
  end else begin
    South:=[A,Pt(212,0),Pt(327,0)];
    North:=[B,Pt(194,Size)];
  end;
  SetLength(Items,2);
  Items[0].MatId:=GROUND_MAT_ROAD_FOOTWAY;
  Items[1].MatId:=GROUND_MAT_ROAD_FOOTWAY;
  Items[0].Tag:=1;Items[1].Tag:=2;
  SetLength(Items[0].Rings,1);SetLength(Items[1].Rings,1);
  Items[0].Rings[0]:=[Pt(212,0),Pt(226,21),Pt(313,37)];
  Items[1].Rings[0]:=[Pt(327,0),Pt(313,37),Pt(312,38),Pt(194,Size),B,A];
  Tris:=CarveCell(0,0,Scale*Size,Scale*Size,nil,nil,North,South,
    Items,Length(Items),0,0);
  Shared:=0;PathSide:=0;Area:=0;
  for I:=0 to High(Tris) do with Tris[I] do begin
    Part:=Tri2Area(A,B,C);
    Check(Part>0,'non-positive cell triangle');
    Inc(Area,Part);
    if IsShared(A,B) or IsShared(B,C) or IsShared(C,A) then begin
      Inc(Shared);
      if MatId=GROUND_MAT_ROAD_FOOTWAY then Inc(PathSide);
    end;
  end;
  Check((Shared=2) and (PathSide=1),'lost a collinear endpoint of the walking path');
  Check(Area=2*Int64(Size)*Size*Scale*Scale,'cell coverage changed');
end;

type TPathFixture=(pfBend,pfLoop,pfTight,pfConnector,pfAtlasBend,pfUnpavedFork,pfOffset);

procedure CheckGuideWinding;
var
  L:TIntCaptureLayer;
  Mesh:TMesh;
  I,J,K:Integer;
  Area2:Int64;
  function Point(X,Z:Single):Integer;
  begin Result:=Mesh.AddVertex(Vector3(X,0,Z),Vector3(0,1,0),Vector2(0,0)) end;
begin
  L:=Default(TIntCaptureLayer);
  Mesh:=TMesh.Create('guide');
  try
    L.Mesh:=Mesh;
    Mesh.AddQuad(Point(0,0),Point(2,0),Point(2,3),Point(0,3));
    KeepPathSections(L,Mesh);
    Check(Length(L.Rings)=0,'straight path gained a redundant cut');
    Mesh.AddQuad(Point(0,3),Point(2,3),Point(3,5),Point(1,6));
    KeepPathSections(L,Mesh);
    Check(Length(L.Rings)>0,'turn lost cross sections');
    Area2:=0;
    for I:=0 to High(L.Rings) do for J:=0 to High(L.Rings[I]) do begin
      K:=(J+1) mod Length(L.Rings[I]);
      Area2+=Int64(L.Rings[I][J].X)*L.Rings[I][K].Z-Int64(L.Rings[I][J].Z)*L.Rings[I][K].X;
    end;
    Check(Area2=0,'a guide fills or cuts the surface after deck trimming');
  finally Mesh.Free end;
end;

procedure CheckBend(const Kind,Branch:string;Direction:Integer;Reverse:Boolean;
  Fixture:TPathFixture=pfBend);
var
  Grid:TGeoTileGrid;Box:TLatLonBox;HM:THeightmap;
  DS:TOSMDataset;Proj:TLocalProjection;Way:TOSMWay;Chunk:TOsm3dChunkData;
  Builder:TGeometryBuilder;Settings:TStudioSettings;Scene:TSceneInput;
  Trees:TForestBuildResult;Mesh:TGroundCompositeMesh;
  X,Z,I,N,Other,Hidden,Joins,Printed,Seams,Seen,Ends:Integer;
  First:array of Integer;
  P:TVector3;UV,Prev:TVector2;
  Worst,Overhang:Single;
  procedure Node(Id:Integer;East,South:Double);
  begin
    { Keep the short outside arc off the grid lines. }
    if Fixture=pfAtlasBend then begin East+=0.9;South-=0.54 end;
    DS.AddNode(TOSMNode.Create(Id,Proj.Unproject(East,South*Direction)));
  end;
  procedure CheckOwner;
  var J,K,Owner,BranchCount:Integer;C,V:TVector3;
  begin
    Owner:=0;BranchCount:=0;
    for J:=0 to Mesh.TriangleCount-1 do begin
      C:=TVector3.Zero;
      for K:=0 to 2 do begin
        V:=Mesh.PositionOf(Mesh.Indices[J*3+K]);
        C:=C+V;
      end;
      C:=C*(1/3);
      if Mesh.OsmIdOf(Mesh.Indices[J*3])=300 then begin
        Check(Sqr(C.X)+Sqr(C.Z)>Sqr(3.2),'connector cuts into through lane');
        Inc(BranchCount);
      end;
      if Sqr(C.X)+Sqr(C.Z)<Sqr(2.5) then begin
        Check(Mesh.OsmIdOf(Mesh.Indices[J*3])=100,'through lane lost ownership');
        Inc(Owner);
      end;
    end;
    Check((Owner>0) and (BranchCount>0),'missing lane or connector');
  end;
  procedure CheckPaintTags;
  var J,V,K:Integer;Hidden:Boolean;
  begin
    for J:=0 to Mesh.TriangleCount-1 do begin
      V:=J*3;
      if not (Mesh.MatIdOf(Mesh.Indices[V]) in
        [GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_FOOTWAY]) then Continue;
      Hidden:=Mesh.UVOf(Mesh.Indices[V]).X<ROAD_JUNCTION_UV_SHIFT*0.5;
      for K:=1 to 2 do
        Check(Hidden=(Mesh.UVOf(Mesh.Indices[V+K]).X<ROAD_JUNCTION_UV_SHIFT*0.5),
          'one triangle mixes painted and unpainted coordinates');
    end;
  end;
  procedure CheckOffset;
  var
    J,V,K:Integer;Q:array[0..2]of TVector3;W:array[0..2]of TVector2;
    D,E:TVector3;F,G:TVector2;
    Area,Atlas,Lost,Total:Double;
  begin
    { At short S bends one edge turns around a stationary corner.
      A whole outer triangle used to collapse onto a single texel row.
      Check both coordinates on the generated faces, including the
      reverse direction and the mirrored centre line. }
    Lost:=0;Total:=0;
    for J:=0 to Mesh.TriangleCount-1 do begin
      V:=J*3;
      if Mesh.OsmIdOf(Mesh.Indices[V])<>100 then Continue;
      for K:=0 to 2 do begin
        Q[K]:=Mesh.PositionOf(Mesh.Indices[V+K]);
        W[K]:=Mesh.UVOf(Mesh.Indices[V+K]);
        if W[K].X<ROAD_JUNCTION_UV_SHIFT*0.5 then W[K].X-=ROAD_JUNCTION_UV_SHIFT;
      end;
      if Abs(Q[0].Z+Q[1].Z+Q[2].Z)>12 then Continue;
      D:=Q[1]-Q[0];E:=Q[2]-Q[0];F:=W[1]-W[0];G:=W[2]-W[0];
      Area:=0.5*Abs(D.X*E.Z-E.X*D.Z);
      if Area<=0.0001 then Continue;
      Atlas:=0.5*Abs(F.X*G.Y-F.Y*G.X)*2.2;
      if Kind='footway' then Atlas*=10 else Atlas*=8;
      Total+=Area;
      if Atlas<Area*0.12 then Lost+=Area;
    end;
    WriteLn('offset ',Kind,' ',Direction,' ',Reverse,' area=',Total:0:5,' collapsed=',Lost:0:5);
    Check(Total>8,'missing elbow geometry');
    Check(Lost<0.08,'texture flattened along a tight offset');
  end;
  procedure CheckUnpavedFork;
  var J,K,V,Tagged:Integer;A,B,C,Mid:TVector3;U:Single;BadArea,Area:Double;
  begin
    Tagged:=0;BadArea:=0;
    for J:=0 to Mesh.TriangleCount-1 do begin
      V:=J*3;
      if Mesh.MatIdOf(Mesh.Indices[V])<>GROUND_MAT_ROAD_FOOTWAY then Continue;
      A:=Mesh.PositionOf(Mesh.Indices[V]);B:=Mesh.PositionOf(Mesh.Indices[V+1]);
      C:=Mesh.PositionOf(Mesh.Indices[V+2]);Mid:=(A+B+C)*(1/3);
      if Sqr(Mid.X)+Sqr(Mid.Z)>Sqr(4.0) then Continue;
      Area:=0.5*Abs((B.X-A.X)*(C.Z-A.Z)-(B.Z-A.Z)*(C.X-A.X));
      if Area<0.0001 then Continue;
      if Mesh.UVOf(Mesh.Indices[V]).X<ROAD_JUNCTION_UV_SHIFT*0.5 then Inc(Tagged);
      for K:=0 to 2 do begin
        U:=Mesh.UVOf(Mesh.Indices[V+K]).X;
        if U<ROAD_JUNCTION_UV_SHIFT*0.5 then U-=ROAD_JUNCTION_UV_SHIFT;
        if (U< -0.035) or (U>1.035) then begin BadArea+=Area;Break end;
      end;
    end;
    WriteLn('fork ',Branch,' tagged=',Tagged,' outside=',BadArea:0:5);
    Check(Tagged>0,'an unpaved fork is shaded as a bank');
    Check(BadArea<0.005,'bank extends across an unpaved branch');
  end;
  procedure CheckAtlas;
  var
    J,K,V,SeenFaces,Collapsed:Integer;
    UMin,UMax:Single;
    A,B,C,P:TVector3;
    UV:TVector2;
    Area,FailedArea:Double;
  begin
    SeenFaces:=0;Collapsed:=0;FailedArea:=0;
    for J:=0 to Mesh.TriangleCount-1 do begin
      V:=J*3;
      if not (Mesh.MatIdOf(Mesh.Indices[V]) in
        [GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_FOOTWAY]) then Continue;
      A:=Mesh.PositionOf(Mesh.Indices[V]);B:=Mesh.PositionOf(Mesh.Indices[V+1]);
      C:=Mesh.PositionOf(Mesh.Indices[V+2]);P:=(A+B+C)*(1/3);
      if Sqr(P.X)+Sqr(P.Z)>Sqr(9.0) then Continue;
      Area:=0.5*Abs((B.X-A.X)*(C.Z-A.Z)-(B.Z-A.Z)*(C.X-A.X));
      if Area<0.0001 then Continue;
      UMin:=1;UMax:=0;
      for K:=0 to 2 do begin
        UV:=Mesh.UVOf(Mesh.Indices[V+K]);
        if UV.X<ROAD_JUNCTION_UV_SHIFT*0.5 then UV.X-=ROAD_JUNCTION_UV_SHIFT;
        UMin:=Min(UMin,UV.X);UMax:=Max(UMax,UV.X);
      end;
      Inc(SeenFaces);
      if (UMin>=0.999) or (UMax<=0.001) then begin
        Inc(Collapsed);FailedArea+=Area;
      end;
    end;
    WriteLn('atlas faces=',SeenFaces,' collapsed=',Collapsed,' area=',FailedArea:0:5);
    Check(SeenFaces>10,'missing atlas junction');
    Check(FailedArea<0.005,'texture compressed into one column on a curved path');
  end;
  procedure CheckLoopStation;
  var A,B,J,K,ShortEdges:Integer;U,V:TVector2;D:TVector3;
  begin
    ShortEdges:=0;
    for J:=0 to Mesh.TriangleCount-1 do
      for K:=0 to 2 do begin
        A:=Mesh.Indices[3*J+K];B:=Mesh.Indices[3*J+(K+1) mod 3];
        if (Mesh.OsmIdOf(A)<>100) or (Mesh.OsmIdOf(B)<>100) then Continue;
        D:=Mesh.PositionOf(A);
        if (Abs(D.X)>7) or (Abs(D.Z)>6) then Continue;
        D:=D-Mesh.PositionOf(B);
        if Sqr(D.X)+Sqr(D.Z)>16 then Continue;
        U:=Mesh.UVOf(A);V:=Mesh.UVOf(B);
        Inc(ShortEdges);
        Check(Abs(U.Y-V.Y)<2,'short edge interpolates around the whole loop');
      end;
    Check(ShortEdges>12,'no geometry at the closed path junction');
    WriteLn('loop edges=',ShortEdges);
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);Chunk:=TOsm3dChunkData.Create;
  Builder:=nil;Scene:=Default(TSceneInput);
  try
    HM:=THeightmap.Create(256,256,Box);Chunk.SetHeightmap(HM);
    DS:=TOSMDataset.Create;Chunk.SetDataset(DS);
    Chunk.Origin:=Box.Center;Chunk.Box:=Box;Chunk.SessionOrigin:=Box.Center;
    for Z:=0 to 255 do for X:=0 to 255 do HM[X,Z]:=20;

    Way:=TOSMWay.Create(100);
    if Fixture=pfOffset then begin
      Node(1,4.5,9.5);Node(2,0.84,0.38);Node(3,0.64,0.18);Node(4,0.36,0.05);
      Node(5,0.17,0.02);Node(7,-0.23,0.02);Node(8,-0.53,0.00);
      Node(9,-0.78,-0.15);Node(10,-0.99,-0.37);Node(11,-5.2,-11);
      if Reverse then Way.NodeRefs:=[11,10,9,8,7,5,4,3,2,1]
      else Way.NodeRefs:=[1,2,3,4,5,7,8,9,10,11];
      Way.Tags.Add('width','2.2');Way.Tags.Add('surface','paving_stones');
    end else if Fixture=pfUnpavedFork then begin
      Node(1,36,-4.5);Node(3,0,0);Node(5,11.5,-8);Node(6,-13,-5.8);
      if Reverse then Way.NodeRefs:=[5,3,1] else Way.NodeRefs:=[1,3,5];
      Way.Tags.Add('width','1.2');Way.Tags.Add('surface',Branch);
    end else if Fixture=pfAtlasBend then begin
      Node(1,-39,-32);Node(2,-17,-14);Node(3,-8,-7.6);Node(4,0,0);
      Node(5,54,-7);Way.NodeRefs:=[1,2,3,4,5];Way.Tags.Add('width','2.5');
    end else if Fixture=pfLoop then begin
      Node(3,0,0);Node(1,-38,4.6);Node(2,-46,50);
      Node(4,4,52);Node(5,1.03,12.53);Node(6,14,-0.19);
      Way.NodeRefs:=[3,1,2,4,5,3];Way.Tags.Add('width','2.5');
    end else begin
      Node(1,-72,-19);Node(2,-10,-2.5);Node(3,0,0);
      if Fixture in [pfTight,pfConnector] then begin
        Node(4,7,0.75);Node(5,19,-1);Node(6,3,-12);
      end else begin
        Node(4,7,0.75);Node(5,70,2.1);Node(6,1.3,-32);
      end;
      if Reverse then Way.NodeRefs:=[5,4,3,2,1] else Way.NodeRefs:=[1,2,3,4,5];
      Way.Tags.Add('width','7');
    end;
    Way.Tags.Add('highway',Kind);
    if (Branch<>'') and (Fixture<>pfUnpavedFork) then begin
      Way.Tags.Add('surface','asphalt');Way.Tags.Add('rezvivo:road_markings','edge');
    end;
    if Fixture=pfOffset then
      Check(TRoadBuilder.ParseRoadParams(Way.Tags).SurfaceKind=ROAD_SURFACE_PAVERS,
        'explicit paving stones lost during OSM import');
    DS.AddWay(Way);
    if not (Fixture in [pfAtlasBend,pfOffset]) then begin
      Way:=TOSMWay.Create(200);Way.NodeRefs:=[3,6];
      if Fixture=pfUnpavedFork then begin
        Way.Tags.Add('highway',Kind);Way.Tags.Add('surface',Branch);Way.Tags.Add('width','1.2');
      end else if Branch='' then begin
        Way.Tags.Add('highway','cycleway');Way.Tags.Add('width','2.5');
      end else begin
        Way.Tags.Add('highway','footway');Way.Tags.Add('surface',Branch);
        Way.Tags.Add('width','2');
      end;
      DS.AddWay(Way);
    end;
    if Fixture=pfConnector then begin
      Node(7,-2.5,23);
      Way:=TOSMWay.Create(300);Way.NodeRefs:=[3,7];
      Way.Tags.Add('highway','cycleway');Way.Tags.Add('surface','asphalt');
      Way.Tags.Add('width','2.5');DS.AddWay(Way);
    end;
    Settings:=TStudioSettings.Defaults;
    Settings.HeightmapZoom:=15;Settings.TerrainGridStepMeters:=2;Settings.TerrainSubdiv:=1;
    Settings.GenerateBuildings:=False;Settings.GenerateTrees:=False;Settings.GenerateFences:=False;
    Settings.GeneratePOI:=False;Settings.GenerateLabels:=False;Settings.GeneratePlates:=False;
    Settings.GenerateLanduse:=False;Settings.GenerateFarTerrain:=False;Settings.GenerateGroundShadows:=False;
    Settings.GenerateRoads:=True;Settings.GenerateWaterways:=False;Settings.UseGroundComposition:=True;
    Builder:=TGeometryBuilder.Create(Chunk,Settings,nil);
    Check(Builder.Build(Scene,Trees),'OSM geometry build failed');
    Mesh:=Scene.GroundComposite;
    Check(Mesh<>nil,'missing ground mesh');
    CheckPaintTags;
    if Fixture=pfUnpavedFork then begin CheckUnpavedFork;Exit end;
    if Fixture=pfAtlasBend then begin CheckAtlas;Exit end;
    if Fixture=pfOffset then begin CheckOffset;Exit end;
    if Fixture=pfLoop then begin
      CheckLoopStation;
      if Branch='' then CheckAtlas;
      Exit;
    end;
    if Fixture=pfConnector then CheckOwner;
    SetLength(First,Mesh.Pool.Count);
    Hidden:=0;Seen:=0;Joins:=0;Seams:=0;Ends:=0;Worst:=0;Printed:=0;Overhang:=0;
    for I:=0 to Mesh.VertexCount-1 do begin
      if Mesh.OsmIdOf(I)<>100 then Continue;
      P:=Mesh.PositionOf(I);UV:=Mesh.UVOf(I);
      if (Abs(P.X)>9) or (Abs(P.Z)>6) then Continue;
      if UV.X<ROAD_JUNCTION_UV_SHIFT*0.5 then begin Inc(Hidden);Continue end;
      Inc(Seen);
      Overhang:=Max(Overhang,(Abs(UV.X-0.5)-0.5)*7.0);
      if (Abs(P.X)<4.5) and (Abs(P.Z)<4.5) then Inc(Ends);
      N:=Mesh.Verts[I].PoolIdx;
      Other:=First[N]-1;
      if Other<0 then begin First[N]:=I+1;Continue end;
      Inc(Joins);Prev:=Mesh.UVOf(Other);
      Worst:=Max(Worst,Abs(Prev.X-UV.X)*7);
      if (Abs(Prev.X-UV.X)*7>0.025) or (Abs(Prev.Y-UV.Y)>0.01) then begin
        Inc(Seams);
        if Printed=0 then WriteLn('point ',P.X:0:2,' ',P.Z:0:2,' u ',UV.X:0:3,' vs ',Prev.X:0:3);
        Inc(Printed);
      end;
    end;
    WriteLn(Kind,' ',Branch,' ',Direction,' ',Reverse,' vertices=',Seen,
      ' middle=',Ends,' shared=',Joins,' seams=',Seams,' worst=',Worst:0:4,' hidden=',Hidden,' overhang=',Overhang:0:4);
    Check(Seen>8,'missing through path');
    if Branch='asphalt' then Check(Hidden>0,'interior paint at a paved fork')
    else begin
      Check((Hidden=0) and (Ends>2),'mixed junction lost its edge markings');
      Check(Seams=0,'misaligned texture coordinates at a mixed junction');
      { Two steps of the 1/64 m lattice allow for edge quantization. }
      Check(Overhang<=2.0/64.0,'pavement protrudes past the curved ribbon');
    end;
  finally
    Scene.Terrain.Free;Scene.FarTerrain.Free;Scene.WaterRivers.Free;
    Scene.RoadMajor.Free;Scene.RoadSecondary.Free;Scene.RoadMinor.Free;Scene.RoadService.Free;
    Scene.RoadFootway.Free;Scene.RoadCycleway.Free;Scene.RoadRailway.Free;Scene.RoadDirtPath.Free;Scene.RoadSandPath.Free;
    for I:=0 to High(Scene.BuildingWalls) do begin Scene.BuildingWalls[I].Free;Scene.BuildingRoofs[I].Free end;
    for I:=Low(Scene.Fences) to High(Scene.Fences) do Scene.Fences[I].Free;
    Scene.Plates.Free;Scene.RoadFurniture.Free;Scene.Landuse.FreeAll;Scene.POI.Free;Scene.LabelsRoot.Free;
    Scene.GroundComposite.Free;Scene.GroundAtlas.Free;Scene.RoadDistField.Free;
    Builder.Free;Chunk.Free;Proj.Free;Grid.Free;
  end;
end;

{ Use more roads and grass polygons than output slots. The road centre
  lines, their rings and the patches under them must keep source order
  when helpers join, leave, or the caller drains everything alone. }
procedure CheckBatchOrder;
const Count=257;
var
  DS:TOSMDataset;Proj:TLocalProjection;Way:TOSMWay;
  Idx,Base,X,Z:Integer;
  FirstWays:array[0..Count-1] of Int64;
  FirstRoad,FirstLand:TLatRingBag;
  Scales:TLanduseUVScales;
  procedure Node(Id,East,South:Integer);
  begin
    DS.AddNode(TOSMNode.Create(Id,Proj.Unproject(East,South)));
  end;
  procedure Match(const Ref,Actual:TLatRingBag);
  var I,N:Integer;
  begin
    Check((Ref.N>=Count) and (Actual.N=Ref.N),'ordered contour count');
    for I:=0 to Ref.N-1 do begin
      N:=Length(Ref.Rings[I]);
      Check((N>=3) and (Length(Actual.Rings[I])=N),'ordered contour length');
      Check(CompareMem(@Ref.Rings[I][0],@Actual.Rings[I][0],N*SizeOf(TLatticePoint)),
        'worker timing changed contour order');
    end;
  end;
  procedure Run(Threads:Integer; Save:Boolean);
  var I:Integer;K:TRoadKind;Roads:TRoadMeshes;Land:TLanduseMeshes;
      Segs:TRoadCenterlineSegArray;
  begin
    PoolSetMaxThreadsOverride(Threads);
    Roads:=TRoadBuilder.BuildAll(DS,nil,Proj,Segs,nil,nil,True,True);
    try
      Check(Length(Segs)=Count,'missing centre lines in a batch');
      for I:=0 to High(Segs) do
        if Save then FirstWays[I]:=Segs[I].WayId
        else Check(FirstWays[I]=Segs[I].WayId,'worker timing changed a road id');
      if Save then FirstRoad:=Roads.IntRings[rkFootway]
      else Match(FirstRoad,Roads.IntRings[rkFootway]);
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;
      Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind) to High(TRoadKind) do begin
        Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free;
      end;
    end;
    Land:=TLanduseBuilder.BuildAll(DS,nil,Proj,Scales,nil,nil,True,True);
    try
      if Save then FirstLand:=Land.IntRings[lkGrass]
      else Match(FirstLand,Land.IntRings[lkGrass]);
    finally Land.FreeAll end;
  end;
begin
  DS:=TOSMDataset.Create;Proj:=TLocalProjection.Create(TLatLon.Make(55.76,37.42));
  try
    Scales:=Default(TLanduseUVScales);
    for Idx:=1 to Count do begin
      Base:=Idx*10;X:=(Idx mod 17)*24-200;Z:=(Idx div 17)*20-160;
      Node(Base,X,Z);Node(Base+1,X+15,Z);
      Node(Base+2,X,Z+3);Node(Base+3,X+15,Z+3);
      Node(Base+4,X+15,Z+12);Node(Base+5,X,Z+12);
      Way:=TOSMWay.Create(Base);Way.NodeRefs:=[Base,Base+1];
      Way.Tags.Add('highway','footway');DS.AddWay(Way);
      Way:=TOSMWay.Create(Base+1);Way.NodeRefs:=[Base+2,Base+3,Base+4,Base+5,Base+2];
      Way.Tags.Add('natural','grassland');DS.AddWay(Way);
    end;
    Check(OrderedBatchCount(0)=0,'empty batch');
    PoolSetCpuOverride(0);
    Run(1,True);Run(8,False);Run(2,False);Run(16,False);
    PoolSetCpuOverride(1);Run(8,False);
    WriteLn('PASS stable OSM order of ',Count,' roads and land polygons');
  finally
    PoolSetMaxThreadsOverride(0);PoolSetCpuOverride(-1);
    DS.Free;Proj.Free;
  end;
end;

begin
  CheckBatchOrder;
  CheckGuideWinding;
  CheckConstrainedEdge(1,False);CheckConstrainedEdge(1,True);
  CheckConstrainedEdge(2,False);CheckConstrainedEdge(2,True);
  CheckBend('footway','',1,False,pfOffset);
  CheckBend('footway','',-1,True,pfOffset);
  CheckBend('cycleway','',-1,False,pfOffset);
  CheckBend('cycleway','',1,True,pfOffset);
  CheckBend('path','ground',1,False,pfUnpavedFork);
  CheckBend('path','gravel',-1,True,pfUnpavedFork);
  CheckBend('cycleway','dirt',1,False);
  CheckBend('cycleway','dirt',-1,True);
  CheckBend('footway','dirt',1,True);
  CheckBend('cycleway','asphalt',1,False);
  CheckBend('cycleway','dirt',1,False,pfLoop);
  CheckBend('cycleway','dirt',1,False,pfTight);
  CheckBend('cycleway','dirt',-1,True,pfTight);
  CheckBend('footway','dirt',1,False,pfTight);
  CheckBend('cycleway','dirt',1,False,pfConnector);
  CheckBend('cycleway','dirt',-1,True,pfConnector);
  CheckBend('cycleway','',1,False,pfLoop);
  CheckBend('cycleway','',-1,False,pfLoop);
  CheckBend('cycleway','',1,False,pfAtlasBend);
  CheckBend('cycleway','',-1,False,pfAtlasBend);
  CheckBend('footway','',1,False,pfAtlasBend);
  CheckBend('footway','',-1,False,pfAtlasBend);
  WriteLn('PASS MixedPathJunctionTests');
end.

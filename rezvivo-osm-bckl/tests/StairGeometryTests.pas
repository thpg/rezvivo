program StairGeometryTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,fpjson,jsonparser,Osm3dGeoMath,Osm3dOsmData,
  Osm3dHeightmap,Osm3dGeomTerrain,Osm3dGeomSteps,Osm3dGroundComposite,Osm3dGeomMesh,
  Osm3dEnvironmentLayout,Osm3dKnowledgeProperties,Osm3dGeomRoads,Osm3dRoadSurface,Osm3dWalkFittings;
var D:TOSMDataset;W:TOSMWay;P:TLocalProjection;H:THeightmap;S:TTerrainSampler;
  C,Copied:TGroundCompositeMesh;I,J,Run,Tops,Risers:Integer;A,B,V,N:TVector3;
  Q:TJSONData;T:string;MV:TMeshVertex;UA,UB,UC:TVector2;
procedure Check(B:Boolean;const Text:string);
begin if not B then raise Exception.Create(Text) end;
procedure CheckLevelledBase(Automatic,Descending:Boolean);
var R:TStairRibbons;G:TGroundCompositeMesh;F,J,K:Integer;
  Plan:TWalkFittings;
  Blocks:array[0..31] of Integer;A,B,C:TVector3;H,Slope:Single;Expected:Integer;
  function Corner(X,Z,U:Single):Integer;
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=W.Id;
    V.Position:=Vector3(X,116+(Z-2)*Slope,Z);V.UV:=Vector2(U,(Z-2)/10);
    Result:=G.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
  end;
begin
  { The road is levelled well above the input heightmap. Four steps
    must use the final ramp, including a cut in the middle of a face. }
  Plan:=Default(TWalkFittings);
  R:=nil;SetLength(R,1);R[0].Way:=W;SetLength(R[0].Edges,2);
  for K:=0 to 1 do with R[0].Edges[K] do begin
    Left.X:=-6.5;Right.X:=-5;Left.Z:=2+K*16;Right.Z:=Left.Z;AccumLen:=K*16;
  end;
  if Automatic then begin
    W.Tags.Add('step_count','0');Slope:=0.32;Expected:=32;
    if Descending then Slope:=-Slope
  end else begin Slope:=0.05;Expected:=4 end;
  G:=TGroundCompositeMesh.Create('ramp');
  try
    Blocks[0]:=Corner(-6.5,2,0);Blocks[1]:=Corner(-6.5,18,0);
    Blocks[2]:=Corner(-5,18,1);Blocks[3]:=Corner(-5,2,1);
    G.AppendTriangle(Blocks[0],Blocks[1],Blocks[2]);G.AppendTriangle(Blocks[0],Blocks[2],Blocks[3]);
    Check(AppendStairWays(D,P,S,G,R,@Plan)=1,'missing levelled stairway');
    Check(Plan.Count>4,'missing outside stair rails');
    for I:=0 to Plan.Count-1 do with Plan.Items[I] do begin
      Check((A.Y>98) and (B.Y>98) and (A.Y<140) and (B.Y<140),'rail left the profile');
      if Radius>0 then Check((A-B).Length<3,'handrail includes unused guide storage')
    end;
    FillChar(Blocks,SizeOf(Blocks),0);
    for F:=2 to G.TriangleCount-1 do begin
      J:=F*3;
      A:=G.PositionOf(G.Indices[J]);B:=G.PositionOf(G.Indices[J+1]);C:=G.PositionOf(G.Indices[J+2]);
      if TVector3.CrossProduct(B-A,C-A).Y<0.0001 then Continue;
      K:=Floor(((A.Z+B.Z+C.Z)/3-2)*Expected/16);
      Check(InRange(K,0,Expected-1),'outside the flight');Inc(Blocks[K]);
      H:=116+Slope*16/Expected*(K+Ord(not Descending));
      Check(InRange(A.Y-H,0.006,0.012),'tread floats above or intersects the levelled ramp');
    end;
    for K:=0 to Expected-1 do Check(Blocks[K]=2,'a tread was dropped during draping');
  finally G.Free end;
end;
begin
 D:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(59.75,60.18));
 H:=THeightmap.Create(8,8,TLatLonBox.Make(59.75,60.18,59.7502,60.1802));
 try
  for I:=0 to 7 do for J:=0 to 7 do H[I,J]:=100+J;
  D.AddNode(TOSMNode.Create(1,TLatLon.Make(59.75002,60.1801)));
  D.AddNode(TOSMNode.Create(2,TLatLon.Make(59.75018,60.1801)));
  W:=TOSMWay.Create(1);W.NodeRefs:=[1,2];W.Tags.Add('highway','steps');W.Tags.Add('handrail','yes');W.Tags.Add('step_count','24');W.Tags.Add('width','4');D.AddWay(W);
  S:=TTerrainSampler.Create(H,P,1,13);
  try
   for Run:=0 to 1 do begin
    C:=TGroundCompositeMesh.Create('test');try
     Check(AppendStairWays(D,P,S,C)=1,'stair not generated');Tops:=0;Risers:=0;
     Check(C.TriangleCount=192,'unexpected geometry budget');
     for I:=0 to C.TriangleCount-1 do begin
      A:=C.PositionOf(C.Indices[I*3]);B:=C.PositionOf(C.Indices[I*3+1]);V:=C.PositionOf(C.Indices[I*3+2]);
      N:=TVector3.CrossProduct(B-A,V-A);Check(N.Length>1e-8,'degenerate face');
      UA:=C.UVOf(C.Indices[I*3]);UB:=C.UVOf(C.Indices[I*3+1])-UA;UC:=C.UVOf(C.Indices[I*3+2])-UA;
      Check(Abs(UB.X*UC.Y-UB.Y*UC.X)>1e-8,'singular stair UV causes unstable procedural normals');
      N:=N.Normalize;Check(TVector3.DotProduct(N,C.NormalOf(C.Indices[I*3]))>0.99,
        Format('normal mismatch triangle=%d n=%.2f,%.2f,%.2f stored=%.2f,%.2f,%.2f',[I,N.X,N.Y,N.Z,C.NormalOf(C.Indices[I*3]).X,C.NormalOf(C.Indices[I*3]).Y,C.NormalOf(C.Indices[I*3]).Z]));
      if N.Y>0.99 then begin Inc(Tops);Check(Abs(A.Y-B.Y)<1e-5,'tilted tread');Check(Abs(A.Y-V.Y)<1e-5,'tilted tread') end
      else if Abs(N.Z)>0.99 then Inc(Risers);
      Check(C.OsmIdOf(C.Indices[I*3])=1,'source id lost');
     end;
     Check(Tops=48,'tread count');Check(Risers=48,'riser count');
     Copied:=TGroundCompositeMesh.Create('slice');try
      Copied.ReserveForSlice(C.VertexCount,C.TriangleCount);
      for I:=0 to C.VertexCount-1 do begin
       MV.Position:=C.PositionOf(I);MV.Normal:=C.NormalOf(I);
       MV.UV:=C.UVOf(I);MV.OsmId:=C.OsmIdOf(I);
       J:=Copied.AppendVertex(MV,C.MatIdOf(I));
       Check(TVector3.DotProduct(Copied.NormalOf(J),MV.Normal)>0.99,'slice collapsed a hard stair edge');
      end;
     finally Copied.Free end;
    finally C.Free end;
    W.NodeRefs:=[2,1];
   end;
   { Sparse OSM stairs may turn by more than the tread width. Projecting
     across the first edge alone then sends the far corners outside the
     atlas. Verify both directions, including risers and side faces. }
   D.AddNode(TOSMNode.Create(3,TLatLon.Make(59.750075,60.180045)));
   D.AddNode(TOSMNode.Create(4,TLatLon.Make(59.750125,60.180155)));
   W.Tags.Add('width','1.5');W.Tags.Add('step_count','4');
   for Run:=0 to 1 do begin
    if Run=0 then W.NodeRefs:=[1,3,4,2] else W.NodeRefs:=[2,4,3,1];
    C:=TGroundCompositeMesh.Create('bend');
    try
     Check(AppendStairWays(D,P,S,C)=1,'missing stair bend');
     Check(C.TriangleCount>32,'long tread skipped intermediate ribbon sections');
     Tops:=0;Risers:=0;
     for I:=0 to C.VertexCount-1 do
      Check(InRange(C.UVOf(I).X,-0.0001,1.0001),'stair UV outside atlas at bend');
     for I:=0 to C.TriangleCount-1 do begin
      UA:=C.UVOf(C.Indices[I*3]);UB:=C.UVOf(C.Indices[I*3+1])-UA;UC:=C.UVOf(C.Indices[I*3+2])-UA;
      Check(Abs(UB.X*UC.Y-UB.Y*UC.X)>1e-8,'collapsed UV at stair bend');
      A:=C.PositionOf(C.Indices[I*3]);B:=C.PositionOf(C.Indices[I*3+1]);V:=C.PositionOf(C.Indices[I*3+2]);
      N:=TVector3.CrossProduct(B-A,V-A);
      Check(N.Length>1e-8,'zero area at curved step');
      if C.NormalOf(C.Indices[I*3]).Y>0.99 then begin
       Inc(Tops);Check(N.Y>0,'inverted tread');
       Check(Max(Abs(UB.X),Abs(UC.X))>0.999,'tread lost full width');
       Check((Abs(A.Y-B.Y)<1e-5) and (Abs(A.Y-V.Y)<1e-5),'kink tilted a tread');
      end else if Max(Abs(UB.X),Abs(UC.X))>0.999 then Inc(Risers);
     end;
     Check(Tops>8,'missing bends between four steps');
     Check(Risers=8,'extra riser at an intermediate bend');
    finally C.Free end;
   end;
   CheckLevelledBase(False,False);
   CheckLevelledBase(True,False);
   CheckLevelledBase(True,True);
   W.Tags.Add('surface','wood');
   Check(TRoadBuilder.ParseRoadParams(W.Tags).SurfaceKind=ROAD_SURFACE_WOOD,'wooden steps lost OSM surface');
   Check(RoadUnpavedKind(ROAD_SURFACE_WOOD)=0,'timber treated as a dirt verge');
   W.Tags.Add('surface','concrete');
   Check(TRoadBuilder.ParseRoadParams(W.Tags).SurfaceKind=ROAD_SURFACE_CONCRETE,'concrete stairs became wood');
   W.Tags.Add('rezvivo:steps','no');Check(not IsStairWay(W),'explicit off ignored');
   C:=TGroundCompositeMesh.Create('disabled');try Check(AppendStairWays(D,P,S,C)=0,'disabled stairs still emitted') finally C.Free end;
   W.Tags.Add('highway','footway');W.Tags.Add('rezvivo:steps','yes');Check(IsStairWay(W),'sidewalk option ignored');
   W.NodeRefs:=[1,1];C:=TGroundCompositeMesh.Create('degenerate');try Check(AppendStairWays(D,P,S,C)=0,'zero length way') finally C.Free end;
  finally S.Free end;
  Check(KnowledgePropertyIndex('sidewalk.steps')>=0,'authoring option missing');
  Q:=GetJSON('{"version":1,"boundary":[[60,59],[60.0001,59],[60.0001,59.0001],[60,59.0001]],"features":[{"id":"s","kind":"steps","points":[[60.00002,59.00002],[60.00002,59.00008]],"width_m":4,"step_count":24}]}');
  try T:=CanonicalEnvironmentLayout(Q,'terrain');Check(Pos('step_count',T)>0,'authoring count lost') finally Q.Free end;
 finally H.Free;P.Free;D.Free end;
 Writeln('PASS stairs: levelled base, materials, bends, uphill, downhill, winding, normals, flat treads, budget, source ID, disable, sidewalk option, degenerate way, authoring');
end.

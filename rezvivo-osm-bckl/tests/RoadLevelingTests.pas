program RoadLevelingTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeomBuilder,Osm3dGeoMath,
  Osm3dHeightmap,Osm3dGeomTerrain,Osm3dGeomRoads,Osm3dGeomFences,
  Osm3dGroundComposite,Osm3dGeomMesh,Osm3dRoadNormals,Osm3dGradeEdges;
var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
procedure RampLighting;
var
  G:TGroundCompositeMesh;
  R:TRoadNormalFlags;
  S:TGradeSeams;
  K,I:Integer;
  P:TVector3;
  Vtx:TMeshVertex;
  procedure Vertex(X,Y,Z:Single;Mat:TGroundMaterialId);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z);
    V.Normal:=Vector3(1,0,0);G.AppendVertex(V,Mat)
  end;
begin
  G:=TGroundCompositeMesh.Create;
  try
    G.ReserveForRawMerge(8,4,8);
    { Test ordinary appends even if none of the reserved submeshes contributed. }
    { A sloping road with two UV islands and a rock wall sharing
      the same positions. Include a reversed triangle and a degenerate. }
    Vertex(0,0,0,GROUND_MAT_ROAD_MAJOR);
    Vertex(0,1,10,GROUND_MAT_ROAD_MAJOR);
    Vertex(5,1,10,GROUND_MAT_ROAD_MAJOR);
    G.ReserveDetail(400,200,600);
    Vertex(0,0,0,GROUND_MAT_ROAD_MAJOR);
    Vertex(5,1,10,GROUND_MAT_ROAD_MAJOR);
    Vertex(5,0,0,GROUND_MAT_ROAD_MAJOR);
    G.AppendTriangle(0,1,2);G.AppendTriangle(3,5,4);G.AppendTriangle(0,0,0);
    Vertex(0,4,0,GROUND_MAT_TERRAIN);Vertex(0,5,10,GROUND_MAT_TERRAIN);
    Vertex(0,0,0,GROUND_MAT_TERRAIN);
    G.AppendTriangle(6,7,8);
    BuildRoadNormals(G,R);
    for I:=0 to 5 do begin
      Check(R[G.Verts[I].PoolIdx],'asphalt has a mesh normal');
      Check((G.NormalOf(I)-Vector3(0,1,-0.1).Normalize).Length<0.0001,'follow only the ramp slope');
    end;
    Check(not R[G.Verts[6].PoolIdx],'upper street uses terrain fallback');
    Check(G.NormalOf(6).X=1,'leave untouched pools alone');
    P:=G.NormalOf(0);
    BuildRoadNormals(G,R);
    Check((P-G.NormalOf(0)).Length<0.00001,'repeat is stable');
    SetLength(S,1);S[0].A:=G.Verts[0].PoolIdx;S[0].B:=G.Verts[1].PoolIdx;
    S[0].C:=G.Verts[6].PoolIdx;S[0].D:=G.Verts[7].PoolIdx;
    S[0].Owner:=15;S[0].Tile:=30;
    K:=G.VertexCount;
    CloseGradeEdges(G,S);
    Check(G.VertexCount=K+6,'two side triangles emitted');
    for I:=K to G.VertexCount-1 do
      Check(Abs(G.NormalOf(I).X)>0.999,'wall retains its own normal');
    Check((P-G.NormalOf(0)).Length<0.00001,'wall cannot shade ramp as a vertical face');
    { Bridge cutters reinsert vertices after walls/restitching. }
    Vtx:=Default(TMeshVertex);Vtx.Position:=G.PositionOf(0);Vtx.Normal:=P;
    G.BeginSurfaceDetails;
    I:=G.AppendVertex(Vtx,GROUND_MAT_ROAD_MAJOR);
    Check(G.Verts[I].PoolIdx=G.Verts[0].PoolIdx,'cut asphalt rejoins the ramp');
    Vtx.Normal:=G.NormalOf(K);
    I:=G.AppendVertex(Vtx,GROUND_MAT_ROCK);
    Check(G.Verts[I].PoolIdx=G.Verts[K].PoolIdx,'wall still joins the vertical face');
  finally G.Free end;
end;

procedure ProjectedRoadLight;
var G:TGroundCompositeMesh;R:TRoadNormalFlags;V:TMeshVertex;N:TVector3;
  procedure At(X,Y,Z:Single);
  begin
    V.Position:=Vector3(X,Y,Z);G.AppendVertex(V,GROUND_MAT_ROAD_MAJOR)
  end;
begin
  { Equal widths in plan. A steep triangle has a larger spatial area
    but should contribute the same weight as the level triangle. }
  G:=TGroundCompositeMesh.Create;
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    At(0,0,0);At(0,0,1);At(1,0,0);At(0,-1.5,-1);
    G.AppendTriangle(0,1,2);G.AppendTriangle(0,2,3);
    BuildRoadNormals(G,R);
    N:=Vector3(0,1,-1.5).Normalize;
    Check((G.NormalOf(0)-(N+Vector3(0,1,0)).Normalize).Length<0.0001,
      'thin steep edge weighted by its area in plan');
    Check((G.NormalOf(3)-N).Length<0.0001,'retain the actual slope at an unshared edge')
  finally G.Free end
end;

procedure Pavement(WithRamp:Boolean; Overlap:Boolean=False);
var HM:THeightmap;P:TLocalProjection;Sampler:TTerrainSampler;
  M:TGroundCompositeMesh;Segs:TRoadCenterlineSegArray;Ramps:TTunnelApproachSegArray;
  Fences:TFenceMeshes;V:TMeshVertex;I,J,K,N,Base:Integer;X,Z,H,Spacing:Single;
begin
  P:=TLocalProjection.Create(TLatLon.Make(55,37));
  HM:=THeightmap.Create(128,128,TLatLonBox.Make(54.999,36.999,55.001,37.001));
  try
    for I:=0 to 127 do for J:=0 to 127 do HM[I,J]:=100+I*0.08+J*0.012;
    Sampler:=TTerrainSampler.Create(HM,P,1,17);M:=TGroundCompositeMesh.Create;
    try
      SetLength(Segs,2);
      if Overlap then Spacing:=8 else Spacing:=13;
      for I:=0 to 1 do begin
        Segs[I].WayId:=I+1;Segs[I].X0:=I*Spacing;Segs[I].X1:=I*Spacing;
        Segs[I].Z0:=-70;Segs[I].Z1:=70;Segs[I].Width:=10;
      end;
      if WithRamp then begin
        SetLength(Ramps,1);Ramps[0].Seg:=Segs[0];Ramps[0].Seg.WayId:=10;
        Ramps[0].Seg.Z0:=-50;Ramps[0].Seg.Z1:=50;
        Ramps[0].H0:=Sampler.SampleAtXZ(P,0,-50);
        Ramps[0].H1:=Ramps[0].H0-6;
      end;
      Fences:=Default(TFenceMeshes);V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
      for I:=0 to 1 do for J:=0 to 8 do for K:=0 to 8 do begin
        X:=I*Spacing+(K-4)*1.0;Z:=-40+J*10;V.Position:=Vector3(X,0,Z);V.OsmId:=I+1;
        M.AppendVertex(V,GROUND_MAT_ROAD_MAJOR);
      end;
      Check(LevelRoadsInComposite(M,Segs,Ramps,Fences,Sampler,P,nil,nil,nil),'leveling did not run');
      for I:=0 to 1 do for J:=0 to 8 do begin
        Base:=(I*9+J)*9;H:=M.PositionOf(Base+4).Y;
        if Overlap then Check(Abs(H-M.PositionOf(J*9+4).Y)<0.005,
          'overlapping carriageways disagree at shared surface');
        for K:=0 to 8 do begin
          N:=Base+K;
          Check(Abs(M.PositionOf(N).Y-H)<0.005,'pavement has transverse hump');
          Check(Abs(M.NormalOf(N).X)<0.005,'normal disagrees with flat cross section');
          if WithRamp and (I=1) then
            Check(Abs(M.PositionOf(N).Y-Sampler.SampleAtXZ(P,13,-40+J*10))<0.01,
              'parallel surface road was lowered into tunnel trench');
        end;
        if WithRamp and (I=0) then
          Check(Abs(H-(Ramps[0].H0-6*(10+J*10)/100))<0.005,'ramp floor profile lost');
      end;
    finally M.Free;Sampler.Free end;
  finally HM.Free;P.Free end;
end;
procedure JoinedBranch;
var HM:THeightmap;P:TLocalProjection;Sampler:TTerrainSampler;
  M:TGroundCompositeMesh;Segs:TRoadCenterlineSegArray;Fences:TFenceMeshes;
  V:TMeshVertex;I,J:Integer;Previous,H:Single;
begin
  P:=TLocalProjection.Create(TLatLon.Make(55,37));
  HM:=THeightmap.Create(128,128,TLatLonBox.Make(54.999,36.999,55.001,37.001));
  try
    for I:=0 to 127 do for J:=0 to 127 do HM[I,J]:=100+I*0.08;
    Sampler:=TTerrainSampler.Create(HM,P,1,17);M:=TGroundCompositeMesh.Create;
    try
      SetLength(Segs,4);
      Segs[0].WayId:=1;Segs[0].Z0:=-70;Segs[0].Z1:=0;Segs[0].Width:=10;
      Segs[1]:=Segs[0];Segs[1].Z0:=0;Segs[1].Z1:=70;
      Segs[2].WayId:=2;Segs[2].X0:=8;Segs[2].X1:=8;
      Segs[2].Z0:=-70;Segs[2].Z1:=70;Segs[2].Width:=14;
      Segs[3].WayId:=3;Segs[3].X0:=-40;Segs[3].Width:=4;
      Fences:=Default(TFenceMeshes);V:=Default(TMeshVertex);
      V.Normal:=Vector3(0,1,0);V.OsmId:=3;
      for I:=0 to 40 do begin
        V.Position:=Vector3(I-40,0,0);M.AppendVertex(V,GROUND_MAT_ROAD_MAJOR);
      end;
      Check(LevelRoadsInComposite(M,Segs,nil,Fences,Sampler,P,nil,nil,nil),'junction leveling did not run');
      Previous:=M.PositionOf(0).Y;
      for I:=1 to 40 do begin
        H:=M.PositionOf(I).Y;
        Check(Abs(H-Previous)<0.15,'branch jumps when joining leveled carriageway');Previous:=H;
      end;
    finally M.Free;Sampler.Free end;
  finally HM.Free;P.Free end;
end;
procedure EndingNeighbour(Departing:Boolean=False);
var HM:THeightmap;P:TLocalProjection;Sampler:TTerrainSampler;
  M:TGroundCompositeMesh;Segs:TRoadCenterlineSegArray;Fences:TFenceMeshes;
  V:TMeshVertex;I,J:Integer;Previous,H:Single;
begin
  P:=TLocalProjection.Create(TLatLon.Make(55,37));
  HM:=THeightmap.Create(128,128,TLatLonBox.Make(54.999,36.999,55.001,37.001));
  try
    for I:=0 to 127 do for J:=0 to 127 do HM[I,J]:=100+I*0.08;
    Sampler:=TTerrainSampler.Create(HM,P,1,17);M:=TGroundCompositeMesh.Create;
    try
      SetLength(Segs,2);
      Segs[0].WayId:=1;Segs[0].Z0:=-70;Segs[0].Z1:=70;Segs[0].Width:=10;
      Segs[1].WayId:=2;Segs[1].X0:=8;Segs[1].X1:=8;
      Segs[1].Z0:=-20;Segs[1].Z1:=20;Segs[1].Width:=12;
      if Departing then begin
        Segs[1].X0:=6;Segs[1].X1:=15;
        Segs[1].Z0:=-70;Segs[1].Z1:=70;
      end;
      Fences:=Default(TFenceMeshes);V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=1;
      for I:=0 to 80 do begin
        V.Position:=Vector3(0,0,I-40);M.AppendVertex(V,GROUND_MAT_ROAD_MAJOR);
      end;
      Check(LevelRoadsInComposite(M,Segs,nil,Fences,Sampler,P,nil,nil,nil),'ending neighbour leveling did not run');
      Previous:=M.PositionOf(0).Y;
      for I:=1 to 80 do begin
        H:=M.PositionOf(I).Y;
        { The generated transition must stay within the existing 12% road
          approach limit; the former abrupt switch exceeded 60%. }
        Check(Abs(H-Previous)<0.12,Format('continuing road steps at end of neighbouring carriageway: z=%d delta=%.5f',[I-40,H-Previous]));Previous:=H;
      end;
    finally M.Free;Sampler.Free end;
  finally HM.Free;P.Free end;
end;
procedure BendOnGrade;
const N=48;
var HM:THeightmap;P:TLocalProjection;Sampler:TTerrainSampler;
  M:TGroundCompositeMesh;Segs:TRoadCenterlineSegArray;Fences:TFenceMeshes;
  V:TMeshVertex;I,J,K,S,Variant,Side:Integer;
  H,Peak,Previous:Single;
  Baseline:array[-N..N] of Single;
begin
  P:=TLocalProjection.Create(TLatLon.Make(55,37));
  HM:=THeightmap.Create(128,128,TLatLonBox.Make(54.999,36.999,55.001,37.001));
  try
    for I:=0 to 127 do for J:=0 to 127 do HM[I,J]:=100+I*0.085;
    Sampler:=TTerrainSampler.Create(HM,P,1,17);
    try
      SetLength(Segs,2);Fences:=Default(TFenceMeshes);
      for Side:=-1 to 1 do if Side<>0 then for Variant:=0 to 7 do begin
        M:=TGroundCompositeMesh.Create;
        try
          for I:=0 to 1 do begin
            K:=I xor (Variant and 1);
            Segs[K]:=Default(TRoadCenterlineSeg);
            Segs[K].WayId:=73;Segs[K].Width:=3.5;S:=2*I-1;
            if (Variant and (2 shl I))=0 then begin
              Segs[K].X0:=S*40;Segs[K].Z0:=Side*10;
            end else begin
              Segs[K].X1:=S*40;Segs[K].Z1:=Side*10;
            end;
          end;
          V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=73;
          { Cross the bisector on the inside shoulder at 1/64 m intervals.
            Each side alone projects onto a different station on the grade. }
          for I:=-N to N do begin
            V.Position:=Vector3(I/64,0,Side*1.75);
            M.AppendVertex(V,GROUND_MAT_ROAD_DIRT);
          end;
          Check(LevelRoadsInComposite(M,Segs,nil,Fences,Sampler,P,nil,nil,nil),'bend was not leveled');
          Peak:=0;Previous:=0;
          for I:=-N to N do begin
            H:=M.PositionOf(N+I).Y;
            if I>-N then Peak:=Max(Peak,Abs(H-Previous));
            Previous:=H;
            if Variant=0 then Baseline[I]:=H
            else Check(Abs(Baseline[I]-H)<0.00015,'bend depends on segment order or direction');
          end;
          Writeln('Bend side=',Side,' order=',Variant,' max_mm=',Peak*1000:0:3);
          Check(Peak<0.0045,'height step across inside of bend');
          Check(Abs(M.PositionOf(2*N).Y-M.PositionOf(0).Y)>0.05,'flattened road grade');
        finally M.Free end;
      end;
    finally Sampler.Free end;
  finally HM.Free;P.Free end;
end;
{ The same two flat, wide roads sit on opposite sides of a sharp DEM
  transition. Only an unmeasured, connected, paved link may redistribute
  that rise over the free span. }
procedure ShortLink;
const N=56;
type TProfile=array[0..N] of Single;
var HM:THeightmap;P:TLocalProjection;Sampler:TTerrainSampler;
    Segs:TRoadCenterlineSegArray;Fences:TFenceMeshes;
    I,J:Integer;Base,Graded,Other:TProfile;PeakBefore,PeakAfter:Single;

  procedure Arm(Index,Side,Dir:Integer);
  begin
    with Segs[Index] do begin
      Width:=6; WayId:=20+Side;
      X0:=10*Side;X1:=X0;Z0:=0;Z1:=40*Dir;
      Traffic.NodeA:=10+Side;Traffic.NodeB:=80+Index;
    end;
  end;

  procedure Measure(Mode:Integer;out Values:TProfile);
  var M:TGroundCompositeMesh;V:TMeshVertex;K:Integer;X:Single;
  begin
    with Segs[4] do begin
      WayId:=5;Width:=2.5;X0:=-10;X1:=10;Z0:=0;Z1:=0;
      CanGradeLink:=Mode<>0;Traffic.NodeA:=9;Traffic.NodeB:=11;
      if Mode=2 then begin X1:=-10;X0:=10;Traffic.NodeA:=11;Traffic.NodeB:=9 end;
      if Mode=3 then Traffic.NodeB:=63;
      if Mode=4 then Traffic.Layer:=1 else Traffic.Layer:=0;
    end;
    M:=TGroundCompositeMesh.Create;
    try
      V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
      for K:=0 to N do begin
        X:=-7+K*0.25;
        V.OsmId:=5;
        if K=0 then V.OsmId:=19 else if K=N then V.OsmId:=21;
        V.Position:=Vector3(X,0,0);M.AppendVertex(V,GROUND_MAT_ROAD_CYCLEWAY);
      end;
      V.OsmId:=19;V.Position:=Vector3(-10,0,0);M.AppendVertex(V,GROUND_MAT_ROAD_CYCLEWAY);
      V.OsmId:=21;V.Position:=Vector3(10,0,0);M.AppendVertex(V,GROUND_MAT_ROAD_CYCLEWAY);
      Check(LevelRoadsInComposite(M,Segs,nil,Fences,Sampler,P,nil,nil,nil),'link leveling skipped');
      for K:=0 to N do Values[K]:=M.PositionOf(K).Y;
      if Mode=1 then begin
        Check(Abs(M.NormalOf(N div 2).X+(Values[N div 2+4]-Values[N div 2-4])*0.5)<0.03,
          'link normal does not follow adjusted profile');
      end;
    finally M.Free end;
  end;

begin
  P:=TLocalProjection.Create(TLatLon.Make(55,37));
  { 128 pixels at z17, latitude 55. Align the DEM transition with X=0. }
  HM:=THeightmap.Create(128,128,TLatLonBox.Make(54.999606,36.999313,55.000394,37.000687));
  try
    for I:=0 to 127 do for J:=0 to 127 do HM[I,J]:=102+1.6*Tanh((I-63.5)*0.45);
    Sampler:=TTerrainSampler.Create(HM,P,1,17);
    try
      Fences:=Default(TFenceMeshes);SetLength(Segs,5);
      Arm(0,-1,-1);Arm(1,-1,1);Arm(2,1,-1);Arm(3,1,1);
      Measure(0,Base);Measure(1,Graded);
      PeakBefore:=0;PeakAfter:=0;
      for I:=1 to N do begin
        PeakBefore:=Max(PeakBefore,Abs(Base[I]-Base[I-1])*4);
        PeakAfter:=Max(PeakAfter,Abs(Graded[I]-Graded[I-1])*4);
      end;
      Writeln('Short link peak before=',PeakBefore:0:4,' after=',PeakAfter:0:4);
      Check((Base[0]=Graded[0]) and (Base[N]=Graded[N]) and
        (Abs(Base[N]-Base[0])>2.5),'moved the major road');
      Check((PeakBefore>0.4) and (PeakAfter<0.31),'short link concentrates its rise');
      Measure(2,Other);
      for I:=0 to N do Check(Abs(Graded[I]-Other[I])<0.0001,'link depends on OSM direction');
      for J:=3 to 4 do begin
        Measure(J,Other);
        for I:=0 to N do Check(Other[I]=Base[I],'unconnected path graded as a link');
      end;
    finally Sampler.Free end;
  finally HM.Free;P.Free end;
end;

begin
  RampLighting;ProjectedRoadLight;
  ShortLink;
  BendOnGrade;
  Pavement(False);Pavement(True);Pavement(False,True);JoinedBranch;EndingNeighbour;EndingNeighbour(True);
  WriteLn('RoadLevelingTests: ',Checks,' checks passed');
end.

program GenerationProgressTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeomMesh, Osm3dGroundComposite,
  Osm3dGroundSurfaceQuery, Osm3dGenerationProgress, Osm3dWorkerPool,
  Osm3dGeomManholes, Osm3dManholeData, Osm3dOsmData, Osm3dGeoMath,
  Osm3dGeomCrossings, Osm3dGeomRoads, Osm3dRoadCurbs, Osm3dRoadSurface;
type
  TCounter = class
    Last, Calls: Integer;
    procedure Notify(const Stage: string; Completed, Total: Int64);
  end;
  TSurfaceCounter = class
    BaseBuilds, AdditionBuilds: Integer;
    AdditionWork: Int64;
    CancelAddition: PBoolean;
    procedure Notify(const Stage: string; Completed, Total: Int64);
  end;
procedure Check(OK: Boolean; const Msg: string);
begin if not OK then raise Exception.Create(Msg) end;
procedure TCounter.Notify(const Stage: string; Completed, Total: Int64);
begin
  Check(Stage = 'ranges', 'wrong stage');
  Check((Completed >= Last) and (Completed <= Total), 'invalid completion count');
  Last := Completed; Inc(Calls);
end;
procedure TSurfaceCounter.Notify(const Stage: string; Completed, Total: Int64);
begin
  if (Stage='Surface additions') and (CancelAddition<>nil) and
     (Completed>0) and (Completed<Total) then CancelAddition^:=True;
  if (Total<=0) or (Completed<>Total) then Exit;
  if Stage='Surface index' then Inc(BaseBuilds);
  if Stage='Surface additions' then begin
    Inc(AdditionBuilds);AdditionWork:=Total;
  end;
end;
procedure RangeWork(Ctx: Pointer; A, B: Integer);
var I: Integer;
begin for I := A to B-1 do PInteger(Ctx)[I] := I*3 end;
procedure TestParallelProgress;
var Counter: TCounter; Values: array of Integer; I: Integer;
begin
  Counter := TCounter.Create;
  try
    SetLength(Values, 20000);
    GenerationProgressContext.Notify := @Counter.Notify;
    PoolSetCpuOverride(0); PoolSetMaxThreadsOverride(4);
    GenerationParallelFor('ranges', Length(Values), @RangeWork, @Values[0], 100);
    Check((Counter.Last = Length(Values)) and (Counter.Calls > 2), 'missing work progress');
    for I := 0 to High(Values) do Check(Values[I] = I*3, 'lost parallel work');
  finally
    GenerationProgressContext := Default(TGenerationProgressContext);
    PoolSetCpuOverride(-1); PoolSetMaxThreadsOverride(0); Counter.Free;
  end;
end;

{ Slow independent oracle: visit every triangle in original order. }
function BruteSample(G: TGroundCompositeMesh; X,Z: Single; out Hit: TSurfaceHit): Boolean;
var T,I0,I1,I2: Integer; A,B,C: TVector3; D,U,V,W,Y: Single;
begin
  Result := False; Hit := Default(TSurfaceHit); Hit.Position := Vector3(X,-1e20,Z);
  for T := 0 to G.TriangleCount-1 do
  begin
    I0:=G.Indices[T*3]; I1:=G.Indices[T*3+1]; I2:=G.Indices[T*3+2];
    A:=G.PositionOf(I0); B:=G.PositionOf(I1); C:=G.PositionOf(I2);
    D:=(B.Z-C.Z)*(A.X-C.X)+(C.X-B.X)*(A.Z-C.Z);
    if Abs(D)<1e-8 then Continue;
    U:=((B.Z-C.Z)*(X-C.X)+(C.X-B.X)*(Z-C.Z))/D;
    V:=((C.Z-A.Z)*(X-C.X)+(A.X-C.X)*(Z-C.Z))/D; W:=1-U-V;
    if Min(U,Min(V,W))< -0.00001 then Continue;
    Y:=A.Y*U+B.Y*V+C.Y*W; if Y<Hit.Position.Y then Continue;
    Hit.Position.Y:=Y; Hit.MaterialId:=G.MatIdOf(I0); Hit.Owner:=G.OsmIdOf(I0);
    Hit.UV:=G.UVOf(I0)*U+G.UVOf(I1)*V+G.UVOf(I2)*W;
    Hit.Normal:=TVector3.CrossProduct(B-A,C-A).Normalize;
    if Hit.Normal.Y<0 then Hit.Normal:=-Hit.Normal;
    Result:=True;
  end;
end;

procedure TestSurfaceQuery;
var G: TGroundCompositeMesh; Q: TGroundSurfaceQuery; A,B: TSurfaceHit;
  X,Z,I,Mat: Integer; PX,PZ: Single; FA,FB,Cancel,Raised: Boolean;
  Counter: TSurfaceCounter; Bytes: Int64;
  function Vertex(X,Y,Z: Single; MaterialId: Integer): Integer;
  var V: TMeshVertex;
  begin
    V:=Default(TMeshVertex); V.Position:=Vector3(X,Y,Z);
    V.Normal:=Vector3(0,1,0); V.UV:=Vector2(X/12,Z/8); V.OsmId:=MaterialId;
    Result:=G.AppendVertex(V,MaterialId);
  end;
  procedure Triangle(const A,B,C: TVector3; MaterialId: Integer);
  var IA,IB,IC: Integer;
  begin
    IA:=Vertex(A.X,A.Y,A.Z,MaterialId); IB:=Vertex(B.X,B.Y,B.Z,MaterialId);
    IC:=Vertex(C.X,C.Y,C.Z,MaterialId); G.AppendTriangle(IA,IB,IC);
  end;
begin
  G:=TGroundCompositeMesh.Create; Q:=nil; Counter:=TSurfaceCounter.Create;
  try
    GenerationProgressContext.Notify:=@Counter.Notify;
    for Z:=-32 to 31 do for X:=-32 to 31 do
    begin
      PX:=X*0.5; PZ:=Z*0.5;
      if X<0 then Mat:=13 else Mat:=12;
      Triangle(Vector3(PX,0,PZ),Vector3(PX,0,PZ+0.5),Vector3(PX+0.5,0,PZ),Mat);
      Triangle(Vector3(PX+0.5,0,PZ),Vector3(PX,0,PZ+0.5),Vector3(PX+0.5,0,PZ+0.5),Mat);
    end;
    Triangle(Vector3(-120,-1,-120),Vector3(120,-1,120),Vector3(-120,-1,120),20);
    { Different index levels and equal-height winners. }
    Triangle(Vector3(-120,1,-120),Vector3(120,1,120),Vector3(-120,1,120),13);
    Triangle(Vector3(-4,1,-4),Vector3(4,1,4),Vector3(-4,1,4),12);
    Triangle(Vector3(0,0,0),Vector3(0,1,0),Vector3(0,2,0),13);
    { Clipping can leave a distant unused vertex. Its bounds must be ignored. }
    Vertex(-1750000,0,250000,13);
    Triangle(Vector3(-1750000,0,250000),Vector3(-1749999,0,250000),
      Vector3(-1750000,0,250001),13);
    Q:=TGroundSurfaceQuery.Create(G);
    Check(Q.IndexBytes<256*1024, 'unused vertex inflated index');
    RandSeed:=731;
    for I:=0 to 2047 do
    begin
      if I<256 then begin PX:=(I mod 16-8)*4; PZ:=(I div 16-8)*4 end
      else begin PX:=(Random*2-1)*132; PZ:=(Random*2-1)*132 end;
      FA:=Q.Sample(PX,PZ,A); FB:=BruteSample(G,PX,PZ,B);
      Check(FA=FB,'hit differs from full scan');
      if not FA then Continue;
      Check(CompareMem(@A.Position,@B.Position,SizeOf(A.Position)),'height changed');
      Check(CompareMem(@A.Normal,@B.Normal,SizeOf(A.Normal)),'normal changed');
      Check(CompareMem(@A.UV,@B.UV,SizeOf(A.UV)),'UV changed');
      Check((A.MaterialId=B.MaterialId)and(A.Owner=B.Owner),'surface winner changed');
    end;
    { An appended overlay is invisible to the crossing pass until explicitly
      published, then must win against the older surface, including ties. }
    Triangle(Vector3(-4,3,-4),Vector3(4,3,4),Vector3(-4,3,4),12);
    Check(Q.Sample(-1,1,A) and (A.Position.Y=1),'snapshot changed while appending');
    Q.IncludeAppended;
    Check(Q.Sample(-1,1,A) and (A.Position.Y=3),'new hump was not indexed');
    Check((Counter.BaseBuilds=1) and (Counter.AdditionWork=2),'old triangles reindexed');
    Bytes:=Q.IndexBytes;Q.IncludeAppended;
    Check((Q.IndexBytes=Bytes) and (Counter.AdditionBuilds=1),'no-op update did work');
    Triangle(Vector3(-120,3,-120),Vector3(120,3,120),Vector3(-120,3,120),13);
    Q.IncludeAppended;
    Check(Q.Sample(-1,1,A) and (A.MaterialId=13),'equal-height append lost priority');
    for I:=0 to 1023 do begin
      PX:=(Random*2-1)*132;PZ:=(Random*2-1)*132;
      FA:=Q.Sample(PX,PZ,A,True);FB:=BruteSample(G,PX,PZ,B);
      Check(FA=FB,'incremental hit differs from full scan');
      if FA then begin
        Check(CompareMem(@A.Position,@B.Position,SizeOf(A.Position)),'incremental height changed');
        Check(CompareMem(@A.Normal,@B.Normal,SizeOf(A.Normal)),'incremental normal changed');
        Check(CompareMem(@A.UV,@B.UV,SizeOf(A.UV)),'incremental UV changed');
        Check((A.MaterialId=B.MaterialId)and(A.Owner=B.Owner),'incremental winner changed');
      end;
    end;
    { Cancellation after allocating/filling part of an added index must leave
      the original query intact and allow a clean retry. }
    Triangle(Vector3(-4,4,-4),Vector3(4,4,4),Vector3(-4,4,4),12);
    Cancel:=False;Raised:=False;Bytes:=Q.IndexBytes;
    Counter.CancelAddition:=@Cancel;GenerationProgressContext.Cancel:=@Cancel;
    try Q.IncludeAppended except on E:EAbort do Raised:=True end;
    Check(Raised,'incremental indexing ignored cancellation');
    Check((Q.IndexBytes=Bytes) and Q.Sample(-1,1,A) and (A.Position.Y=3),
      'cancelled append damaged original index');
    Counter.CancelAddition:=nil;Cancel:=False;Q.IncludeAppended;
    Check(Q.Sample(-1,1,A) and (A.Position.Y=4),'append retry failed');
    Check(Counter.BaseBuilds=1,'base index rebuilt');
    FreeAndNil(Q); Cancel:=True; Raised:=False;
    GenerationProgressContext.Cancel:=@Cancel;
    try Q:=TGroundSurfaceQuery.Create(G);
    except on E:EAbort do Raised:=True end;
    Check(Raised,'surface indexing ignored cancellation');
  finally
    GenerationProgressContext:=Default(TGenerationProgressContext);
    Q.Free; G.Free; Counter.Free;
  end;
end;
procedure TestManholeBounds;
var G: TGroundCompositeMesh; Data: TOSMDataset; Proj: TLocalProjection;
  Way: TOSMWay; Before,After: TManholeArray; I,OriginIndex: Integer;
  Query:TGroundSurfaceQuery;
  function Vertex(X,Z: Single): Integer;
  var V: TMeshVertex;
  begin
    V:=Default(TMeshVertex); V.Position:=Vector3(X,0,Z);
    V.Normal:=Vector3(0,1,0); V.UV:=Vector2(X/12,Z/8);
    Result:=G.AppendVertex(V,13);
  end;
  procedure Triangle(AX,AZ,BX,BZ,CX,CZ: Single);
  var A,B,C: Integer;
  begin
    A:=Vertex(AX,AZ); B:=Vertex(BX,BZ); C:=Vertex(CX,CZ);
    G.AppendTriangle(A,B,C);
  end;
begin
  for OriginIndex:=0 to 1 do
  begin
    G:=TGroundCompositeMesh.Create; Data:=TOSMDataset.Create;Query:=nil;
    if OriginIndex=0 then Proj:=TLocalProjection.Create(TLatLon.Make(55.75,37.62))
    else Proj:=TLocalProjection.Create(TLatLon.Make(-33.9,-70.6));
    try
      Triangle(-128,-128,128,-128,-128,128);
      Triangle(128,-128,128,128,-128,128);
      Data.AddNode(TOSMNode.Create(1,Proj.Unproject(-140,-140)));
      Data.AddNode(TOSMNode.Create(2,Proj.Unproject(140,-140)));
      Data.AddNode(TOSMNode.Create(3,Proj.Unproject(140,140)));
      Data.AddNode(TOSMNode.Create(4,Proj.Unproject(-140,140)));
      Way:=TOSMWay.Create(99); Way.Tags.Add('landuse','residential');
      SetLength(Way.NodeRefs,5);
      for I:=0 to 3 do Way.NodeRefs[I]:=I+1;
      Way.NodeRefs[4]:=1; Data.AddWay(Way);
      Before:=BuildManholes(Data,Proj,G,Query);
      Check(Length(Before)>0,'empty manhole test');
      Check(Length(Before)<=136,'dense asphalt manhole grid: '+IntToStr(Length(Before)));
      Triangle(-1750000,250000,-1749999,250000,-1750000,250001);
      After:=BuildManholes(Data,Proj,G,Query);
      Check(Length(Before)=Length(After),'distant geometry changed placements');
      for I:=0 to High(Before) do
        Check(CompareMem(@Before[I],@After[I],SizeOf(TManhole)), 'placement order or values changed');
    finally Query.Free;G.Free; Data.Free; Proj.Free end;
  end;
end;
procedure TestSharedCrossingIndex(const Highway:string; Width:Single;
  Controlled,ExpectBumps:Boolean);
var G:TGroundCompositeMesh;Data:TOSMDataset;Proj:TLocalProjection;
  Query,Fresh:TGroundSurfaceQuery;Counter:TSurfaceCounter;
  W:TOSMWay;N:TOSMNode;Roads:TRoadCenterlineSegArray;Stats:TCrossingStats;
  Furniture:TMesh;SharedCovers,FreshCovers:TManholeArray;I,BeforeTris:Integer;
  V:TMeshVertex;Hit:TSurfaceHit;
const X:array[0..3]of Single=(-128,128,128,-128);
      Z:array[0..3]of Single=(-128,-128,128,128);
begin
  G:=TGroundCompositeMesh.Create;Data:=TOSMDataset.Create;
  Proj:=TLocalProjection.Create(TLatLon.Make(55.75,37.62));
  Query:=nil;Fresh:=nil;Furniture:=nil;Counter:=TSurfaceCounter.Create;
  try
    for I:=0 to 3 do begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X[I],0,Z[I]);
      V.Normal:=Vector3(0,1,0);V.UV:=Vector2(X[I]/12,Z[I]/8);V.OsmId:=101;
      G.AppendVertex(V,13);
      Data.AddNode(TOSMNode.Create(I+1,Proj.Unproject(X[I],Z[I])));
    end;
    G.AppendTriangle(0,2,1);G.AppendTriangle(0,3,2);
    W:=TOSMWay.Create(99);W.Tags.Add('landuse','residential');
    SetLength(W.NodeRefs,5);for I:=0 to 3 do W.NodeRefs[I]:=I+1;
    W.NodeRefs[4]:=1;Data.AddWay(W);
    W:=TOSMWay.Create(101);W.Tags.Add('highway',Highway);Data.AddWay(W);
    N:=TOSMNode.Create(10,Proj.Unproject(0,0));N.Tags.Add('highway','crossing');
    if Controlled then N.Tags.Add('crossing','traffic_signals');
    Data.AddNode(N);
    SetLength(Roads,1);Roads[0].X0:=-120;Roads[0].X1:=120;
    Roads[0].Width:=Width;Roads[0].WayId:=101;
    GenerationProgressContext.Notify:=@Counter.Notify;BeforeTris:=G.TriangleCount;
    Furniture:=BuildCrossings(Data,Proj,Roads,G,Stats,Query);
    if not ExpectBumps then begin
      Check((Stats.Crossings=1) and (Stats.Bumps=0),'zebra without humps on '+Highway);
      Check(G.TriangleCount=BeforeTris,'unrequested speed bumps in the road surface');
      Exit;
    end;
    Check((Stats.Crossings=1) and (Stats.Bumps=2),'crossing fixture produced no bumps');
    for I:=BeforeTris*3 to G.TriangleCount*3-1 do begin
      Check(G.OsmIdOf(G.Indices[I])=ROAD_BUMP_OWNER,'bump lost its surface owner');
      Check(InRange(G.UVOf(G.Indices[I]).X,ROAD_JUNCTION_UV_SHIFT,ROAD_JUNCTION_UV_SHIFT+1),
        'bump inherited lane markings or a foreign UV chart');
    end;
    Check(Query.Sample(5,0,Hit) and (Hit.Owner=101),'crossing snapshot includes own bumps');
    SharedCovers:=BuildManholes(Data,Proj,G,Query);
    Check(Query.Sample(5,0,Hit) and (Hit.Owner=ROAD_BUMP_OWNER),'manholes cannot see bumps');
    Check((Counter.BaseBuilds=1) and (Counter.AdditionBuilds=1),'surface index built twice');
    Check(Counter.AdditionWork=Int64(G.TriangleCount-BeforeTris)*2,'addition indexed old ground');
    GenerationProgressContext.Notify:=nil;
    FreshCovers:=BuildManholes(Data,Proj,G,Fresh);
    Check((Length(SharedCovers)>0) and (Length(SharedCovers)=Length(FreshCovers)),
      'shared index changed cover count');
    for I:=0 to High(SharedCovers) do
      Check(CompareMem(@SharedCovers[I],@FreshCovers[I],SizeOf(TManhole)),
        'shared index changed cover placement');
    for I:=0 to 1000 do begin
      Query.Sample((I-500)/50,0,Hit,True);
      Check(Hit.Position.Y>=0,'invalid crossing height');
    end;
  finally
    GenerationProgressContext:=Default(TGenerationProgressContext);
    Counter.Free;Fresh.Free;Query.Free;Furniture.Free;G.Free;Data.Free;Proj.Free;
  end;
end;
begin
  TestParallelProgress; TestSurfaceQuery; TestManholeBounds;
  TestSharedCrossingIndex('residential',7,False,True);
  TestSharedCrossingIndex('primary',17.1,False,False);
  TestSharedCrossingIndex('primary',7,False,False);
  TestSharedCrossingIndex('residential',12,False,False);
  TestSharedCrossingIndex('residential',7,True,False);
  WriteLn('PASS: parallel progress, shared surface index, additions, crossings/manholes, sparse areas, cancellation');
end.

{ Included by the standalone test build in Osm3dRenderGrass, so private worker
  data can be checked without exposing test controls in the application API. }
procedure CheckGrassWorldFrame;
const
  CenterX = -14760.0;
  CenterZ = 317149.75;
  Scales: array[0..2] of Double = (1.0, 1.09417428370521, 0.913931185271228);
var
  Mesh: TMesh;
  Materials: TTileMatIdArray;
  WorldMesh: TPreparedGrassSource;
  Rules:TGrassSourceRules;
  Renderer: TGrassRenderer;
  Job: TGrassJob;
  Patches: TGrassResult;
  P: TGrassPatch;
  I, J, S, RootCount: Integer;
  V: TMeshVertex;
  LeftX, RightX, RX, RZ: Single;
  Bits: LongWord;
  procedure Check(Value: Boolean; const MessageText: string);
  begin
    if not Value then raise Exception.Create(MessageText);
  end;
  procedure Quad(X0, X1: Single; Material: Integer);
  var First, K: Integer;
  begin
    First := Mesh.VertexCount;
    V := Default(TMeshVertex);
    V.Position := Vector3(X0, 180, -20); Mesh.AddVertex(V);
    V.Position := Vector3(X1, 180, -20); Mesh.AddVertex(V);
    V.Position := Vector3(X1, 180, 20); Mesh.AddVertex(V);
    V.Position := Vector3(X0, 180, 20); Mesh.AddVertex(V);
    Mesh.AddTriangle(First, First+1, First+2);
    Mesh.AddTriangle(First, First+2, First+3);
    SetLength(Materials, Mesh.VertexCount);
    for K := First to First+3 do Materials[K] := Material;
  end;
begin
  Rules:=CaptureGrassSourceRules;
  Mesh := TMesh.Create('latitude-frame-road');
  try
    Quad(100, 140, GROUND_MAT_TERRAIN);
    Quad(140, 150, GROUND_MAT_ROAD_MAJOR);
    Quad(150, 190, GROUND_MAT_FOREST_FLOOR);
    for S := Low(Scales) to High(Scales) do
    begin
      WorldMesh := PrepareGrassTileSource(Mesh, Materials, CenterX, CenterZ, Scales[S], Rules, GROUND_MAT_GRASS);
      Renderer := TGrassRenderer.Create(nil);
      Job := nil; Patches := nil;
      try
        Check(Length(WorldMesh.Triangles) = 4, 'asphalt included in grass extraction');
        Check(WorldMesh.Triangles[2].Material = GROUND_MAT_FOREST_FLOOR, 'forest/scrub material lost during extraction');
        Check(Abs(WorldMesh.Triangles[0].A.X-(100*Scales[S]+CenterX))<0.001,
          'grass does not use rendered ground latitude scale');
        Renderer.AdoptSource(WorldMesh, CenterX, CenterZ);
        Job := TGrassJob.Create;
        Job.Source := TGrassSource(Renderer.FSources[0]);
        InterlockedIncrement(Job.Source.References);
        Job.CameraX := 145*Scales[S]+CenterX; Job.CameraZ := CenterZ;
        Patches := BuildPatches(Job, nil);
        LeftX := 140*Scales[S]+CenterX; RightX := 150*Scales[S]+CenterX;
        RootCount := 0;
        for I := 0 to High(Patches.Patches) do
        begin
          P := Patches.Patches[I];
          for J := 0 to 1023 do
          begin
            Bits := GrassHash(LongWord(Round(P.Seed))+LongWord(J)*$9e3779b9);
            RX := ((J mod 32)+0.02+0.96*(Bits and 255)/255)/32-0.5;
            RZ := ((J div 32)+0.02+0.96*((Bits shr 8)and 255)/255)/32-0.5;
            if not GrassPointInside(P,RX,RZ) then Continue;
            Check((P.Base.X+RX <= LeftX+0.001) or (P.Base.X+RX >= RightX-0.001),
              'grass enters scaled road far from scene origin');
            Inc(RootCount);
          end;
        end;
        Check(RootCount > 2000000, 'scaled road test has insufficient grass coverage');
      finally
        Patches.Free; Job.Free; Renderer.Free;
      end;
      WorldMesh := PrepareGrassTileSource(Mesh, [], CenterX, CenterZ, Scales[S], Rules, GROUND_MAT_GRASS);
      Check(Length(WorldMesh.Triangles) = 6, 'legacy grass triangles lost');
      Check(Abs(WorldMesh.Triangles[0].A.X-(100*Scales[S]+CenterX))<0.001,
        'legacy grass has wrong world X');
      Check(Abs(WorldMesh.Triangles[0].A.Z-(CenterZ-20))<0.001,
        'legacy grass has wrong world Z');
      for I := 0 to High(WorldMesh.Triangles) do
        Check(WorldMesh.Triangles[I].Material = GROUND_MAT_GRASS, 'legacy grass material changed');
      WorldMesh := PrepareGrassTileSource(Mesh, [], CenterX, CenterZ, Scales[S], Rules, GROUND_MAT_FOREST_FLOOR);
      Check(Length(WorldMesh.Triangles) = 6, 'legacy undergrowth triangles lost');
      for I := 0 to High(WorldMesh.Triangles) do
        Check(WorldMesh.Triangles[I].Material = GROUND_MAT_FOREST_FLOOR, 'legacy forest/scrub became meadow');
    end;
    Check(Mesh.Vertices[0].Position.X = 100, 'source mesh modified during extraction');
  finally Mesh.Free; end;
  Writeln('PASS grass/road world alignment: scale 1, north, south, 317 km offset, legacy meshes');
end;

procedure CheckGrassRockNormals;
var Source:TGrassSource;Job:TGrassJob;ResultPatches:TGrassResult;
    I:Integer;P:TGrassPatch;
  function UpAt(const V:TVector3):Single;
  begin Result:=0.70-0.035*V.X+0.02*V.Z;end;
begin
  Source:=TGrassSource.Create;Job:=TGrassJob.Create;Job.Source:=Source;
  ResultPatches:=nil;
  try
    SetLength(Source.Triangles,2);
    with Source.Triangles[0]do begin
      A:=Vector3(-4,-3.2,-4);B:=Vector3(4,3.2,-4);C:=Vector3(4,3.2,4);
    end;
    with Source.Triangles[1]do begin
      A:=Source.Triangles[0].A;B:=Source.Triangles[0].C;C:=Vector3(-4,-3.2,4);
    end;
    for I:=0 to 1 do with Source.Triangles[I]do begin
      Material:=GROUND_MAT_TERRAIN;UpA:=UpAt(A);UpB:=UpAt(B);UpC:=UpAt(C);
    end;
    ResultPatches:=BuildPatches(Job,nil);
    if Length(ResultPatches.Patches)<64 then raise Exception.Create('Rock transition lost its grass surface');
    for I:=0 to High(ResultPatches.Patches)do begin
      P:=ResultPatches.Patches[I];
      if Abs(P.Reserved-UpAt(Vector3(P.Base.X,P.Base.Y,P.Base.Z)))>0.00001 then
        raise Exception.Create('Grass rock mask differs from the interpolated terrain normal');
      if (Abs(P.Pad0+0.035)>0.00001)or(Abs(P.Pad1-0.02)>0.00001)then
        raise Exception.Create('Grass normal gradient changes across a triangle seam');
    end;
    FreeAndNil(ResultPatches);
    for I:=0 to 1 do with Source.Triangles[I]do begin UpA:=0.3;UpB:=0.3;UpC:=0.3;end;
    ResultPatches:=BuildPatches(Job,nil);
    if Length(ResultPatches.Patches)<>0 then raise Exception.Create('Fully exposed rock still allocates grass patches');
  finally ResultPatches.Free;Job.Free;end;
  Writeln('PASS rock slopes: smooth normal interpolation, shared edges, no grass on exposed cliffs');
end;

procedure CheckGrassHabitats;
var X,Z,K:Integer;P,Q:TGrassPatch;LowValue,HighValue,V:Single;
begin
  LowValue:=1;HighValue:=0;
  for K:=0 to GRASS_SPECIES_COUNT-1 do
    for Z:=-24 to 24 do for X:=-24 to 24 do begin
      P:=WholeGrassPatch(X-317000,Z+419000,K);
      Q:=WholeGrassPatch(X-316999,Z+419000,K);
      if (Round(P.Kind)<>K)or(Round(Q.Kind)<>K)then
        raise Exception.Create('Habitat modulation selected a different atlas family');
      if Abs(P.Kind-Q.Kind)>0.055 then
        raise Exception.Create('Habitat has a discontinuity at a patch/tile boundary');
      V:=(P.Kind-K)*2.5;LowValue:=Min(LowValue,V);HighValue:=Max(HighValue,V);
      if (V<0)or(V>1.00001)then raise Exception.Create('Invalid compact habitat variation');
    end;
  if HighValue-LowValue<0.4 then raise Exception.Create('Grass communities lost spatial variation');
  Writeln('PASS habitats: 8 stable atlas families, smooth communities, 317 km offset, 64-byte descriptors');
end;

procedure CheckGrassSpatialIndex;
const BaseX=-317440;BaseZ=419840;Side=128;
  EdgeOffsets:array[0..6]of Single=(-64.125,-64,-63.875,-0.125,0,63.875,64.125);
var Source:TGrassSource;Job:TGrassJob;A,B:TGrassResult;Ids:TGrassTriangleIds;
    X,Z,I,J,N,Step,Roots:Integer;X0,X1,Z0,Z1:Single;Start,FullTime,IndexTime:QWord;
    P:TGrassPatch;IndexPointer:Pointer;RX,RZ:Single;
  procedure Check(OK:Boolean;const Text:string);
  begin if not OK then raise Exception.Create(Text);end;
  procedure Quad(AX,AZ,BX,BZ:Single);
  begin
    with Source.Triangles[N] do begin
      A:=Vector3(BaseX+AX,180+0.1*AX+0.2*AZ,BaseZ+AZ);
      B:=Vector3(BaseX+BX,180+0.1*BX+0.2*AZ,BaseZ+AZ);
      C:=Vector3(BaseX+BX,180+0.1*BX+0.2*BZ,BaseZ+BZ);
      Material:=GROUND_MAT_TERRAIN;
    end;
    with Source.Triangles[N+1] do begin
      A:=Source.Triangles[N].A;B:=Source.Triangles[N].C;
      C:=Vector3(BaseX+AX,180+0.1*AX+0.2*BZ,BaseZ+BZ);
      Material:=GROUND_MAT_TERRAIN;
    end;
    Inc(N,2);
  end;
begin
  Source:=TGrassSource.Create;Job:=TGrassJob.Create;Job.Source:=Source;
  A:=nil;B:=nil;
  try
    SetLength(Source.Triangles,Side*Side*2+2);N:=0;
    for Z:=0 to Side-1 do for X:=0 to Side-1 do begin
      X0:=(X-Side div 2)*16;X1:=X0+16;Z0:=(Z-Side div 2)*16;Z1:=Z0+16;
      if X0=0 then X0:=2;if X1=0 then X1:=-2;
      Quad(X0,Z0,X1,Z1);
    end;
    { A far, kilometre-spanning face must not replicate IDs over a million
      buckets or force the useful grid to become kilometre-sized itself. }
    Quad(-1000000,100000,1000000,100010);
    Job.Radius:=48;FullTime:=0;IndexTime:=0;IndexPointer:=nil;
    for Step:=Low(EdgeOffsets) to High(EdgeOffsets) do begin
      Job.CameraX:=BaseX+EdgeOffsets[Step];Job.CameraZ:=BaseZ-EdgeOffsets[High(EdgeOffsets)-Step];
      Start:=GetTickCount64;A:=BuildPatches(Job,nil,False);Inc(FullTime,GetTickCount64-Start);
      Start:=GetTickCount64;B:=BuildPatches(Job,nil,True);Inc(IndexTime,GetTickCount64-Start);
      Check(Length(A.Patches)=Length(B.Patches),'spatial grass index loses boundary patches');
      Check((Length(A.Patches)=0)or CompareMem(@A.Patches[0],@B.Patches[0],Length(A.Patches)*SizeOf(TGrassPatch)),
        'spatial index changes patch order, roots or road clipping');
      Check(Length(A.Cells)=Length(B.Cells),'spatial index changes render cells');
      for I:=0 to High(A.Cells) do
        Check((A.Cells[I].First=B.Cells[I].First)and(A.Cells[I].Count=B.Cells[I].Count)and
          (A.Cells[I].Kind=B.Cells[I].Kind),'spatial index changes cell ranges');
      Check(B.VisitedTriangles<Length(Source.Triangles) div 16,'spatial query still visits the whole tile');
      Check(Source.Spatial.Step=GRASS_INDEX_CELL,'far giant triangle enlarged useful grid cells');
      Check(Length(Source.Spatial.LargeIds)=2,'giant triangles should be stored exactly once');
      Check(B.IndexBytes<Int64(Length(Source.Triangles))*24,'spatial index memory is not bounded');
      if IndexPointer=nil then IndexPointer:=Pointer(Source.Spatial.TriangleIds)
      else Check(IndexPointer=Pointer(Source.Spatial.TriangleIds),'moving camera rebuilds immutable index');
      Ids:=GrassSpatialCandidates(Source,Floor(Job.CameraX)-48,Floor(Job.CameraZ)-48,
        Floor(Job.CameraX)+48,Floor(Job.CameraZ)+48,nil);
      for I:=1 to High(Ids) do Check(Ids[I]>Ids[I-1],'duplicate or reordered triangle IDs');
      Roots:=0;
      for I:=0 to High(B.Patches) do begin
        P:=B.Patches[I];
        for J:=0 to 15 do begin
          RX:=((J mod 4)+0.5)/4-0.5;RZ:=((J div 4)+0.5)/4-0.5;
          if not GrassPointInside(P,RX,RZ)then Continue;
          Check((P.Base.X+RX<=BaseX-2)or(P.Base.X+RX>=BaseX+2),'indexed grass enters road gap');
          Inc(Roots);
        end;
      end;
      Check(Roots>10000,'indexed road-cutout check did not sample enough roots');
      FreeAndNil(A);FreeAndNil(B);
    end;
    Writeln('PASS grass spatial index: ',Length(Source.Triangles),' triangles, full/indexed identical at 7 edges; CPU full=',FullTime,' ms indexed=',IndexTime,' ms (includes first build)');
  finally A.Free;B.Free;Job.Free;end;
end;

procedure CheckGrassMotionPrefetch;
var Renderer:TGrassRenderer;Job:TGrassJob;A,B:TGrassResult;
    Motion:TMotionPrefetch;Centre,Offset:TVector3;I:Integer;Ahead,Behind:Single;
  procedure Check(Value:Boolean;const Why:string);
  begin if not Value then raise Exception.Create(Why);end;
begin
  Renderer:=TGrassRenderer.Create(nil);Job:=TGrassJob.Create;
  Job.Source:=TGrassSource.Create;A:=nil;B:=nil;
  try
    SetLength(Job.Source.Triangles,2);
    with Job.Source.Triangles[0] do begin
      A:=Vector3(-500,0,-500);B:=Vector3(500,0,-500);C:=Vector3(500,0,500);
      Material:=GROUND_MAT_GRASS;
    end;
    with Job.Source.Triangles[1] do begin
      A:=Vector3(-500,0,-500);B:=Vector3(500,0,500);C:=Vector3(-500,0,500);
      Material:=GROUND_MAT_GRASS;
    end;
    Job.Radius:=164;Motion.Reset;Centre:=Vector3(0,0,0);
    for I:=0 to 60 do begin
      Centre:=Vector3(I*0.7,0,0);Motion.Observe(Centre,Vector3(1,0,0),1000+I*50,1);
    end;
    Offset:=Motion.CacheOffset(164,130,16,2);
    Job.CameraX:=Centre.X;A:=BuildPatches(Job,TGrassWorker(Renderer.FWorker));
    Job.CameraX:=Centre.X+Offset.X;B:=BuildPatches(Job,TGrassWorker(Renderer.FWorker));
    Check(Abs(Length(A.Patches)-Length(B.Patches))<300,'motion multiplied grass geometry');
    Ahead:=-1e30;Behind:=1e30;
    for I:=0 to High(B.Patches) do begin
      Ahead:=Max(Ahead,B.Patches[I].Base.X-Centre.X);
      Behind:=Min(Behind,B.Patches[I].Base.X-Centre.X);
    end;
    Check(Ahead>175,'production worker did not preload ahead');
    Check(Behind< -130,'production worker dropped visible grass behind');
    FreeAndNil(B);InterlockedIncrement(Renderer.FGeneration);
    Check(TGrassWorker(Renderer.FWorker).Obsolete(Job),'view-cut generation did not cancel worker');
    B:=BuildPatches(Job,TGrassWorker(Renderer.FWorker));
    Check((Length(B.Patches)=0) and (B.Generation<>Renderer.FGeneration),
      'obsolete production job generated a usable upload');
    Writeln('PASS predictive grass worker: unchanged patch budget, forward coverage, generation cancellation');
  finally A.Free;B.Free;Job.Free;Renderer.Free end;
end;

procedure RunGrassSurfaceTests;
var Source:TGrassSource;Job:TGrassJob;A,B:TGrassResult;P:TGrassPatch;
    I,J,X,Z,N,InsideCount,CellId,RootId,ReadyCount,OriginalPatch:Integer;Seed,Bits:LongWord;RX,RZ,Y:Single;
    Seen:array of LongWord;RootPatchSources:array of Integer;InitialAcceptedRoots:Boolean;
    Renderer:TGrassRenderer;Mesh:TMesh;V:TMeshVertex;
  procedure Check(Value:Boolean;const MessageText:string);
  begin if not Value then raise Exception.Create(MessageText);end;
  procedure Quad(First:Integer;X0,Z0,X1,Z1:Single);
  begin
    with Source.Triangles[First]do begin A:=Vector3(X0,0.1*X0+0.2*Z0,Z0);B:=Vector3(X1,0.1*X1+0.2*Z0,Z0);C:=Vector3(X1,0.1*X1+0.2*Z1,Z1);Material:=GROUND_MAT_TERRAIN;end;
    with Source.Triangles[First+1]do begin A:=Source.Triangles[First].A;B:=Source.Triangles[First].C;C:=Vector3(X0,0.1*X0+0.2*Z1,Z1);Material:=GROUND_MAT_TERRAIN;end;
  end;
begin
  CheckGrassMotionPrefetch;
  CheckGrassWorldFrame;
  CheckGrassRockNormals;
  CheckGrassHabitats;
  CheckGrassSpatialIndex;
  Check(SizeOf(TGrassPatch)=64,'compact descriptor size');
  Check(GrassMatDensity(GROUND_MAT_TERRAIN)>0,'terrain ground cover disabled');
  Check(CaptureGrassSourceRules.CompositeAllowed[GROUND_MAT_FOREST_FLOOR],'forest and scrub undergrowth disabled');
  Check(GrassMatDensity(GROUND_MAT_ROAD_MAJOR)=0,'grass on asphalt');
  Check(PickKind(GROUND_MAT_GRASS,0)=0,'zero hash incorrectly selects lawn in a meadow');
  Source:=TGrassSource.Create;Job:=TGrassJob.Create;Job.Source:=Source;Source.Id:=1;
  A:=nil;B:=nil;
  try
    SetLength(Source.Triangles,2);Quad(0,-1000,-1000,1000,1000);
    A:=BuildPatches(Job,nil);
    Check((Length(A.Patches)>76000)and(Length(A.Patches)<84000),'160 m camera-bounded generation for 4 square kilometres');
    Check(Length(A.Cells)<Sqr(2*RADIUS div CELL),'empty spatial bins retained');
    SetLength(Seen,Sqr(2*RADIUS));
    for I:=0 to High(A.Patches)do begin
      P:=A.Patches[I];Check(Round(P.Kind)=6,'terrain must use low ground cover with herbs');
      Check(Abs(P.Base.Y-0.1*P.Base.X-0.2*P.Base.Z)<0.001,'incorrect source plane');
      X:=Floor(P.Base.X)+RADIUS;Z:=Floor(P.Base.Z)+RADIUS;
      if(X>=0)and(X<2*RADIUS)and(Z>=0)and(Z<2*RADIUS)then Seen[Z*2*RADIUS+X]:=Round(P.Seed)+1;
    end;
    Job.CameraX:=6;Job.CameraZ:=-3;B:=BuildPatches(Job,nil);N:=0;
    for I:=0 to High(B.Patches)do begin
      P:=B.Patches[I];X:=Floor(P.Base.X)+RADIUS;Z:=Floor(P.Base.Z)+RADIUS;
      if(X>=0)and(X<2*RADIUS)and(Z>=0)and(Z<2*RADIUS)and(Seen[Z*2*RADIUS+X]>0)then begin
        Check(Seen[Z*2*RADIUS+X]=Round(P.Seed)+1,'plants shift when camera moves');Inc(N);
      end;
    end;
    Check(N>70000,'camera overlap test missing');A.Free;A:=nil;B.Free;B:=nil;
    Job.Radius:=252;A:=BuildPatches(Job,nil);
    Check((A.Radius=252) and (Length(A.Patches)>190000),'Ultra preload neighbourhood missing');
    for I:=0 to High(A.Patches) do
      Check(Sqr(A.Patches[I].Base.X-Job.CameraX)+Sqr(A.Patches[I].Base.Z-Job.CameraZ)<=Sqr(250)+0.01,
        'grass cache exceeds its selected radius');
    Job.Radius:=124;B:=BuildPatches(Job,nil);
    Check((B.Radius=124) and (Length(B.Patches)<Length(A.Patches) div 3),'low quality still builds Ultra cache');
    A.Free;A:=nil;B.Free;B:=nil;Job.Radius:=0;
    SetLength(Source.Triangles,4);Quad(0,-20,-20,-2,20);Quad(2,2,-20,20,20);Job.CameraX:=0;Job.CameraZ:=0;
    A:=BuildPatches(Job,nil);InsideCount:=0;
    for I:=0 to High(A.Patches)do begin
      P:=A.Patches[I];Seed:=Round(P.Seed);
      for J:=0 to 1023 do begin
        Bits:=GrassHash(Seed+LongWord(J)*$9e3779b9);
        RX:=((J mod 32)+0.02+0.96*(Bits and 255)/255)/32-0.5;
        RZ:=((J div 32)+0.02+0.96*((Bits shr 8)and 255)/255)/32-0.5;
        if not GrassPointInside(P,RX,RZ)then Continue;
        Check(Abs(P.Base.X+RX)>=1.9999,'blade root crosses road cutout');
        Y:=P.Base.Y+P.SlopeX*RX+P.SlopeZ*RZ;
        Check(Abs(Y-0.1*(P.Base.X+RX)-0.2*(P.Base.Z+RZ))<0.001,'blade root floats above slope');Inc(InsideCount);
      end;
    end;
    Check(InsideCount>1400000,'carpet is sparse');
    for I:=0 to 7 do Job.Profiles[I]:=DefaultGrassProfile(I);
    Job.RootRadius:=44;InitialAcceptedRoots:=VegetationAcceptedRoots;
    try
      VegetationAcceptedRoots:=False;B:=BuildPatches(Job,nil);
      Check(not B.RootsRequested,'accepted roots requested while OFF');
      Check((Length(B.Roots)=0)and(Length(B.Heads)=0)and(Length(B.RootPatches)=0),
        'accepted-root OFF retained roots/heads/table');
      for I:=0 to High(B.Cells)do Check(not B.Cells[I].RootReady,'accepted cell published while OFF');
      Check(Length(B.Patches)=Length(A.Patches),'root OFF changed legacy patch count');
      Check(CompareMem(@A.Patches[0],@B.Patches[0],Length(A.Patches)*SizeOf(TGrassPatch)),
        'root OFF changed legacy patch geometry');
      B.Free;B:=nil;
      VegetationAcceptedRoots:=True;B:=BuildPatches(Job,nil);
    finally VegetationAcceptedRoots:=InitialAcceptedRoots end;
    ReadyCount:=0;
    Check(Length(A.Patches)=Length(B.Patches),'accepted roots changed source coverage');
    Check(CompareMem(@A.Patches[0],@B.Patches[0],Length(A.Patches)*SizeOf(TGrassPatch)),
      'accepted roots changed source planes/normals/seed/material');
    Check(Int64(Length(B.Roots))+Length(B.Heads)<=2*1024*1024,'accepted roots exceeded live cap');
    Check(QWord(Length(B.Roots))=B.RootCandidates-B.RootRejected,'accepted root statistics');
    Check((Length(B.RootPatches)>0)and(Length(B.RootPatches)<=Length(B.Patches)),
      'accepted table patch count');
    { Independently resolve each exact descriptor in original order. Only the
      lookup address changes; the source-cell contract below stays the same. }
    SetLength(RootPatchSources,Length(B.RootPatches));OriginalPatch:=0;
    for I:=0 to High(B.RootPatches)do begin
      while OriginalPatch<Length(B.Patches)do begin
        if CompareMem(@B.RootPatches[I],@B.Patches[OriginalPatch],SizeOf(TGrassPatch))then Break;
        Inc(OriginalPatch);
      end;
      Check(OriginalPatch<Length(B.Patches),'compact table changed planes/normals/seed/material or source order');
      RootPatchSources[I]:=OriginalPatch;Inc(OriginalPatch);
    end;
    for CellId:=0 to High(B.Cells)do if B.Cells[CellId].RootReady then begin
      Inc(ReadyCount);
      with B.Cells[CellId]do begin
        for RootId:=RootFirst to RootFirst+RootCount-1 do begin
          Check(B.Roots[RootId].Patch<LongWord(Length(RootPatchSources)),'root outside compact table');
          OriginalPatch:=RootPatchSources[B.Roots[RootId].Patch];
          Check((OriginalPatch>=First)and(OriginalPatch<First+Count),'root lost source patch');
          Check(((GrassHash(B.Roots[RootId].Blade xor $68bc21eb)and 3)=0)=(RootId<RootFirst+StableCount),'stable sparse prefix');
        end;
        for RootId:=HeadFirst to HeadFirst+HeadCount-1 do begin
          Check(B.Heads[RootId].Patch<LongWord(Length(RootPatchSources)),'head outside compact table');
          OriginalPatch:=RootPatchSources[B.Heads[RootId].Patch];
          Check((OriginalPatch>=First)and(OriginalPatch<First+Count),'head lost source patch');
          Check(((B.Heads[RootId].Blade<2)and(Job.Profiles[Kind].Weeds>0))=(RootId<HeadFirst+WeedCount),'weed prefix');
        end;
      end;
    end;
    Check(ReadyCount>0,'accepted backend never admitted cells');
    Writeln('PASS accepted-root worker: ',Length(B.Roots),' roots, ',Length(B.Heads),' heads; ',ReadyCount,
      ' cells; ',Length(B.RootPatches),'/',Length(B.Patches),' referenced patches; stable blade/weed prefixes, bounded memory, unchanged planes and coverage');
    Writeln('PASS 4 km2 source: quality radii, stable roots, road cutout, slope, low grass with herbs');
  finally A.Free;B.Free;Job.Free;end;
  { Exercise cancellation and source lifetime while the worker owns a job. }
  for I:=1 to 50 do begin
    Renderer:=TGrassRenderer.Create(nil);
    try
      Mesh:=TMesh.Create('grass-lifetime');V:=Default(TMeshVertex);
      V.Position:=Vector3(-100,0,-100);Mesh.AddVertex(V);V.Position:=Vector3(100,0,-100);Mesh.AddVertex(V);V.Position:=Vector3(0,0,100);Mesh.AddVertex(V);Mesh.AddTriangle(0,1,2);
      Renderer.EnqueueTile(Mesh,[],0,0);Renderer.Schedule(Vector3(0,1,0));Renderer.ClearTiles;
    finally Renderer.Free;end;
  end;
  Writeln('PASS 50 unload/shutdown cycles with worker jobs');
end;

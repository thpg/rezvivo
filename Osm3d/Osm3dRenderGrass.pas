unit Osm3dRenderGrass;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses {$IFDEF MSWINDOWS}Windows,{$ENDIF}Classes,SysUtils,Math,SyncObjs,CastleVectors,CastleBoxes,CastleFrustum,
  CastleTransform,CastleRenderContext,{$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif},Osm3dGeomMesh,Osm3dGroundComposite,Osm3dTileX3D,Osm3dGrassCover,GrassModel,GrassRenderer,Osm3dRiderShadow,Osm3dMotionPrefetch,Osm3dCameraPrefetch,
  Osm3dTripFlora,Osm3dTripGarden;
type
  TGrassTriangle=packed record
    A,B,C:TVector3;Material:Integer;
    UpA,UpB,UpC:Single;
  end;
  TGrassTriangles=array of TGrassTriangle;
  { CPU-only, owned until AdoptSource. No renderer, scene or GL references. }
  TPreparedGrassSource=record
    HadTriangles:Boolean; { preserve source-ID allocation, including density-zero legacy meshes }
    Triangles:TGrassTriangles;
    Trees:TGrassTrees;
    Parapets:TEntryPads; { tile-space cutouts used only during grass preparation }
    Bounds:TBox3D;
  end;
  TPreparedGrassSources=array of TPreparedGrassSource;
  TGrassSourceRules=record
    DensityAllowed,CompositeAllowed:array of Boolean;
  end;
  TGrassDrawRun=record
    Buffer:Cardinal;
    PatchTexture,RootBuffer,HeadBuffer:Cardinal;
    RootFirst,RootCount,StableCount,HeadFirst,HeadCount,WeedCount:Integer;
    Accepted:Boolean;
    First,Count,Kind,Order,Signature:Integer;
    Depth,Distance:Single;
    Distant:Boolean;
  end;
  { Keep compact surfaces. Generate metre patches only around the camera. }
  TGrassRenderer=class(TCastleTransform)
  private
    FSources,FJobs,FResults:TList;
    FLock:TCriticalSection;
    FEvent:PRTLEvent;
    FWorker:TThread;
    FRenderer:TGrassPatchRenderer;
    FGarden:TTripGarden;
    FShadowBinding:TGroundShadowGLBinding;
    FBox:TBox3D;
    FNextId:Int64;
    FSun:TVector3;
    FDrawn,FDrawCalls:Integer;
    FCullDistance:Single;
    FError:string;
    FContextHooked:Boolean;
    FMotion:TMotionPrefetch;
    FPrefetchOffset:TVector3;
    FGeneration:LongInt;
    FLastPrepareFrame:Int64;
    FPrepareFrames,FPrepareSkipped:QWord;
    FDrawRuns:array of TGrassDrawRun;
    FDrawRunCount:Integer;
    FRenderView:TMatrix4;
    FRenderCameraId:PtrUInt;
    FLastDrainFrame:Int64;
    FFuture:TCameraPrefetchRequest;
    FHaveFuture:Boolean;
    FFutureWanted,FFutureReady:Integer;
    FLiveCenter:TVector3;
    function PrepareFutureView(const Request:TCameraPrefetchRequest;out FollowReady:Boolean):Boolean;
    procedure EnsureRenderer;
    procedure RenderAfterOpaque(const Transformation:TTransformation;
      const PassParams:TRenderOnePassParams);
    procedure ContextClose(Sender:TObject);
    procedure AddSource(Mesh:TMesh;const TriMat:array of Integer;CX,CZ:Single);
    procedure RebuildBox;
    procedure Schedule(const Camera:TVector3);
    procedure Drain;
    function PopJob:TObject;
    procedure PushResult(Obj:TObject);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure LocalRender(const Params:TRenderParams);override;
    procedure PreparePrograms;
    function LocalBoundingBox:TBox3D;override;
    procedure AddTile(Grass:TMesh;const TriMat:array of Integer;ACenterX,ACenterZ:Single);
    procedure EnqueueTile(Grass:TMesh;const TriMat:array of Integer;ACenterX,ACenterZ:Single);
    procedure AdoptSource(var Prepared:TPreparedGrassSource;CX,CZ:Single);
    procedure RemoveTile(ACenterX,ACenterZ:Single);
    procedure ClearTiles;
    class procedure CleanupSharedGL;
    function PatchCount:Integer;
    function DiagString:string;
    property ErrorMessage:string read FError;
    function OverlapReport:string;
    function MemoryBytesGPU:Int64;
    property SunRayDirection:TVector3 read FSun write FSun;
    property CullDistance:Single read FCullDistance write FCullDistance;
  end;
procedure SetGrassSunDir(const ADir:TVector3);
function GrassMatDensity(MatId:Integer):Single;
function CaptureGrassSourceRules:TGrassSourceRules;
function SameGrassSourceRules(const A,B:TGrassSourceRules):Boolean;
function PrepareGrassSource(Mesh:TMesh;const TriMat:array of Integer;
  const Rules:TGrassSourceRules):TPreparedGrassSource;
function PrepareGrassTileSource(Mesh:TMesh;const MatIds:array of Integer;
  OffX,OffZ:Single;ScaleX:Double;const Rules:TGrassSourceRules;
  LegacyMaterial:Integer;const Verges:TVergeDistances=nil;
  const GrassEdges:TGrassEdgeMasks=nil):TPreparedGrassSource;
procedure PrepareGrassAtStructures(var Source:TPreparedGrassSource;Model:TTileModel;
  const Rec:TTileMeshRec;OffX,OffZ:Single;ScaleX:Double;const Pads:TEntryPads=nil);
procedure ClipGrassAtStructures(var Source:TPreparedGrassSource;Model:TTileModel;
  const Rec:TTileMeshRec;OffX,OffZ:Single;ScaleX:Double;const Pads:TEntryPads=nil);
implementation
uses Generics.Collections,Osm3dSubwayGraph,Osm3dManholeData,Osm3dGroundContacts,Osm3dSceneLighting, Osm3dRtxMaterials,CastleUriUtils,CastleLog,CastleApplicationProperties,Osm3dGlslLib,Osm3dWind,
  Osm3dGpuAccount,Osm3dRenderInstanced,Osm3dStudioSettings,Osm3dVegetationQuality,TreeMath,CastleTimeUtils,VegetationRenderOptions,GrassRoots
  {$ifndef OpenGLES},GL,GLExt{$endif}
  {$IFDEF TILE_MEM_PROFILE},Osm3dMemCensus{$ENDIF};
const CELL=GRASS_RENDER_CELL;RADIUS=160;
  GRASS_INDEX_CELL=64;
  GRASS_INDEX_MAX_CELLS=65536;
  GRASS_INDEX_MAX_TRI_CELLS=16;
type
  TGrassCell=record
    First,Count,Kind:Integer;Box:TBox3D;
    RootReady:Boolean;
    RootFirst,RootCount,StableCount,HeadFirst,HeadCount,WeedCount:Integer;
  end;
  TGrassCells=array of TGrassCell;
  TGrassTriangleIds=array of Integer;
  TGrassSpatialIndex=record
    Ready:Boolean;
    TriangleCount,MinX,MinZ,Width,Height:Integer;
    Step:Single;
    Offsets,TriangleIds,LargeIds:TGrassTriangleIds;
  end;
  TGrassRegion=class
    LastX,LastZ:Single;
    Valid:Boolean;
    Buffer:GLuint;
    RootBuffer,HeadBuffer,PatchTexture:GLuint;
    RootBytes:Int64;
    RootPatchCount:Integer;
    RootRetryAt:QWord;
    RootUploadAttempts:Integer;
    Profiles:TGrassProfiles;
    RootCandidates,RootRejected:QWord;
    PatchCount:Integer;
    CacheRadius:Integer;
    VisitedTriangles:Integer;
    IndexBytes:Int64;
    BufferCapacity:NativeInt;
    Cells:TGrassCells;
    GardenReady,WinterOnly:Boolean;
    Sites:TTripSites;
    procedure CopyFrom(Other:TGrassRegion);
    procedure Swap(Other:TGrassRegion);
    procedure FreeAcceptedGPU;
    procedure FreeGPU;
  end;
  TGrassSource=class(TGrassRegion)
    References:LongInt;
    Id:Int64;
    CenterX,CenterZ:Single;
    Pending,FuturePending,FollowPending:Boolean;
    Future,Follow:TGrassRegion;
    Box:TBox3D;
    Triangles:TGrassTriangles;
    Trees:TGrassTrees;
    { The worker and both regions share one immutable source/index. }
    Spatial:TGrassSpatialIndex;
    constructor Create;
    destructor Destroy;override;
    procedure Release;
  end;
  TGrassJob=class
    Source:TGrassSource;
    CameraX,CameraZ:Single;
    Radius:Integer;
    RootRadius:Single;
    Profiles:TGrassProfiles;
    Generation:LongInt;
    Future,Follow:Boolean;
    Planting:TTripBuild;
    destructor Destroy;override;
  end;
  TGrassResult=class
    Id:Int64;
    CameraX,CameraZ:Single;
    Radius:Integer;
    Generation:LongInt;
    Future,Follow:Boolean;
    VisitedTriangles:Integer;
    IndexBytes:Int64;
    Patches,RootPatches:TGrassPatches;
    Roots,Heads:GrassRoots.TGrassRoots;
    Profiles:TGrassProfiles;
    RootCandidates,RootRejected:QWord;
    RootsRequested:Boolean;
    Planting:TTripBuild;
    Sites:TTripSites;
    Cells:TGrassCells;
    Error:string;
  end;
  TGrassWorker=class(TThread)
    Owner:TGrassRenderer;
    constructor Create(AOwner:TGrassRenderer);
    procedure Execute;override;
    function Obsolete(Job:TGrassJob):Boolean;
  end;
var SunDirection:TVector3;
procedure SetGrassSunDir(const ADir:TVector3);
begin SunDirection:=ADir;end;
function GrassMatDensity(MatId:Integer):Single;
var I:Integer;
begin
  { Explicit species for authored worlds; ordinary OSM material IDs stay intact. }
  if(MatId>=GROUND_MAT_COUNT)and(MatId<GROUND_MAT_COUNT+GRASS_SPECIES_COUNT)then Exit(1);
  Result:=0;if(MatId<0)or(MatId>=GROUND_MAT_COUNT)then Exit;
  for I:=0 to High(GROUND_MATERIALS[MatId].Grasses) do Result:=Result+GROUND_MATERIALS[MatId].Grasses[I].Frequency;
end;
function CaptureGrassSourceRules:TGrassSourceRules;
var I:Integer;
begin
  Result:=Default(TGrassSourceRules);
  SetLength(Result.DensityAllowed,GROUND_MAT_COUNT+GRASS_SPECIES_COUNT);
  SetLength(Result.CompositeAllowed,GROUND_MAT_COUNT);
  for I:=0 to High(Result.DensityAllowed) do
    Result.DensityAllowed[I]:=GrassMatDensity(I)>0;
  for I:=0 to High(Result.CompositeAllowed) do
    Result.CompositeAllowed[I]:=((I=GROUND_MAT_TERRAIN)or(I=GROUND_MAT_FOREST_FLOOR)or
      (I=GROUND_MAT_GRASS)or(I=GROUND_MAT_MANIC_GRASS)or(I=GROUND_MAT_GARDEN))
      and Result.DensityAllowed[I];
end;
function SameGrassSourceRules(const A,B:TGrassSourceRules):Boolean;
begin
  Result:=(Length(A.DensityAllowed)=Length(B.DensityAllowed))and
    (Length(A.CompositeAllowed)=Length(B.CompositeAllowed));
  if not Result then Exit;
  if Length(A.DensityAllowed)>0 then
    Result:=CompareMem(@A.DensityAllowed[0],@B.DensityAllowed[0],Length(A.DensityAllowed)*SizeOf(Boolean));
  if Result and(Length(A.CompositeAllowed)>0)then
    Result:=CompareMem(@A.CompositeAllowed[0],@B.CompositeAllowed[0],Length(A.CompositeAllowed)*SizeOf(Boolean));
end;
function RuleAllows(const Mask:array of Boolean;Material:Integer):Boolean;inline;
begin Result:=(Material>=0)and(Material<Length(Mask))and Mask[Material];end;
function GrassNormalUp(const N:TVector3):Single;inline;
begin if N.LengthSqr>0.000001 then Result:=Abs(N.Y)/N.Length else Result:=0;end;
procedure GrassBoundsPoint(const P:TVector3;var Lo,Hi:TVector3);inline;
begin
  Lo.X:=Min(Lo.X,P.X);Lo.Y:=Min(Lo.Y,P.Y);Lo.Z:=Min(Lo.Z,P.Z);
  Hi.X:=Max(Hi.X,P.X);Hi.Y:=Max(Hi.Y,P.Y);Hi.Z:=Max(Hi.Z,P.Z);
end;
function PrepareGrassSource(Mesh:TMesh;const TriMat:array of Integer;
  const Rules:TGrassSourceRules):TPreparedGrassSource;
var Verts:TMeshVertexArray;Indices:TMeshIndexArray;I,N,M:Integer;Lo,Hi:TVector3;
begin
  Result:=Default(TPreparedGrassSource);Result.Bounds:=TBox3D.Empty;
  if(Mesh=nil)or(Mesh.TriangleCount=0)then Exit;
  Result.HadTriangles:=True;
  Verts:=Mesh.Vertices;Indices:=Mesh.Indices;N:=0;
  for I:=0 to Mesh.TriangleCount-1 do begin
    if I<=High(TriMat)then M:=TriMat[I]else M:=GROUND_MAT_GRASS;
    if RuleAllows(Rules.DensityAllowed,M)then Inc(N);
  end;
  SetLength(Result.Triangles,N);if N=0 then Exit;N:=0;
  Lo:=Vector3(1e30,1e30,1e30);Hi:=Vector3(-1e30,-1e30,-1e30);
  for I:=0 to Mesh.TriangleCount-1 do begin
    if I<=High(TriMat)then M:=TriMat[I]else M:=GROUND_MAT_GRASS;
    if not RuleAllows(Rules.DensityAllowed,M)then Continue;
    with Result.Triangles[N]do begin
      A:=Verts[Indices[I*3]].Position;B:=Verts[Indices[I*3+1]].Position;C:=Verts[Indices[I*3+2]].Position;
      UpA:=GrassNormalUp(Verts[Indices[I*3]].Normal);
      UpB:=GrassNormalUp(Verts[Indices[I*3+1]].Normal);
      UpC:=GrassNormalUp(Verts[Indices[I*3+2]].Normal);
      Material:=M;GrassBoundsPoint(A,Lo,Hi);GrassBoundsPoint(B,Lo,Hi);GrassBoundsPoint(C,Lo,Hi);
    end;Inc(N);
  end;
  Result.Bounds:=Box3D(Lo-Vector3(1.5,0.1,1.5),Hi+Vector3(1.5,1.6,1.5));
end;
function PrepareGrassTileSource(Mesh:TMesh;const MatIds:array of Integer;
  OffX,OffZ:Single;ScaleX:Double;const Rules:TGrassSourceRules;
  LegacyMaterial:Integer;const Verges:TVergeDistances;
  const GrassEdges:TGrassEdgeMasks):TPreparedGrassSource;
var Verts:TMeshVertexArray;Indices:TMeshIndexArray;I,N,A,B,C,M:Integer;
    Lo,Hi:TVector3;Legacy:Boolean;CapCount:Integer;
  { Only the raised concrete cap at a stair opening. The subway
    generator emits each half as a pair of triangles, followed by
    the outer face under the back edge. Use positions and
    normals rather than an OSM tag or the order of the openings. }
  procedure PortalCap(K:Integer);
  const Margin=0.035;
  var U,W,P,Q:TVector3;L,R:Single;Back,Side:Integer;
  begin
    if (K+8>=Length(Indices)) or (A<>Indices[K+3]) or
       (Verts[A].OsmId=0) or (Verts[A].Normal.Y<0.9999) then Exit;
    Back:=Indices[K+6];
    if (MatIds[Back]<>GROUND_MAT_PAVEMENT) or
       (Verts[Back].OsmId<>Verts[A].OsmId) or
       (Abs(Verts[Back].Normal.Y)>0.01) then Exit;
    P:=Verts[A].Position;
    if C=Indices[K+4] then begin
      U:=Verts[B].Position-P;W:=Verts[C].Position-Verts[B].Position;
      Side:=Indices[K+5];
    end else if B=Indices[K+5] then begin
      U:=Verts[C].Position-P;W:=Verts[B].Position-Verts[C].Position;
      Side:=Indices[K+4];
    end else Exit;
    if (Abs(U.Y)>0.002) or (Abs(W.Y)>0.002) or
       (Abs(W.LengthSqr-Sqr(ParapetWidth))>0.001) or
       ((Verts[Side].Position-P-W).LengthSqr>0.00001) then Exit;
    L:=U.Length;R:=W.Length;
    Q:=Verts[Back].Position-P;
    if (L<0.6) or (Abs(TVector3.DotProduct(U,W))>0.005*L*R) or
       (TVector3.DotProduct(W,Verts[Back].Normal)<0.999*R) or
       (Abs(TVector3.DotProduct(Q-W,Verts[Back].Normal))>0.003) then Exit;
    { The terrain cut can coincide with the inner face of the lintel.
      Exclude the wall thickness plus blade lean, not a strip of road. }
    if CapCount=Length(Result.Parapets) then
      SetLength(Result.Parapets,Max(4,CapCount*2));
    with Result.Parapets[CapCount] do begin
      Origin:=P-U*(Margin/L)-W*(Margin/R);
      Across:=U*(1+2*Margin/L);
      Along:=W*(1+2*Margin/R);
    end;
    Inc(CapCount);
  end;
  function EdgeMask(Bits:Byte):Byte;inline;
  begin Result:=(Bits or (Bits shr 3)) and 7 end;
  { One signed distance plane per real path or shore edge. If two meet,
    partition just that grass triangle along the angle bisector. An
    island surrounded on all three sides meets at its incenter. The
    original slope and world area are preserved without new GPU fields. }
  procedure MarginFace(Bits:Byte);
  var Mask:Byte;P,Q,R,Centre:TVector3;AB,BC,CA,Total:Single;
    function Side(const U,V:TVector3):Single;
    begin Result:=Hypot(U.X-V.X,U.Z-V.Z) end;
    procedure Emit(const U,V:TVector3;Width:Single;Shore:Boolean);
    var Height:Single;
    begin
      if Width<0.00001 then Exit;
      Height:=Abs((Centre.X-U.X)*(V.Z-U.Z)-(Centre.Z-U.Z)*(V.X-U.X))/Width;
      if Height<0.00001 then Exit;
      with Result.Triangles[N] do begin
        A:=U;B:=V;C:=Centre;Material:=M;
        { A narrow footpath has a soft fringe. Leave the wet margin bare
          right at the water, then restore patchy growth in about a metre. }
        if Shore then begin
          UpA:=-1.945;UpB:=UpA;UpC:=UpA-Height;
        end else begin
          UpA:=-2.335;UpB:=UpA;UpC:=UpA-1.72*Height;
        end;
      end;
      Inc(N);
    end;
  begin
    P:=Result.Triangles[N].A;Q:=Result.Triangles[N].B;R:=Result.Triangles[N].C;
    Mask:=EdgeMask(Bits);
    AB:=0;BC:=0;CA:=0;
    if Mask and 1<>0 then AB:=Side(P,Q);
    if Mask and 2<>0 then BC:=Side(Q,R);
    if Mask and 4<>0 then CA:=Side(R,P);
    Total:=AB+BC+CA;
    if Total<0.00001 then begin Inc(N);Exit end;
    case Mask of
      1:Centre:=R;
      2:Centre:=P;
      4:Centre:=Q;
      else Centre:=P+((Q-P)*CA+(R-P)*AB)*(1/Total);
    end;
    if AB>0 then Emit(P,Q,AB,(Bits and 8)<>0);
    if BC>0 then Emit(Q,R,BC,(Bits and 16)<>0);
    if CA>0 then Emit(R,P,CA,(Bits and 32)<>0);
  end;
  function Accept(T:Integer):Boolean;
  begin
    A:=Indices[T*3];B:=Indices[T*3+1];C:=Indices[T*3+2];
    if Legacy then begin M:=LegacyMaterial;Exit(RuleAllows(Rules.DensityAllowed,M));end;
    M:=MatIds[A];
    Result:=RuleAllows(Rules.CompositeAllowed,M)and
      RuleAllows(Rules.CompositeAllowed,MatIds[B])and RuleAllows(Rules.CompositeAllowed,MatIds[C]);
  end;
  function WorldPoint(Index:Integer):TVector3;
  begin
    Result:=Verts[Index].Position;
    Result.X:=Result.X*ScaleX+OffX;Result.Z:=Result.Z+OffZ;
  end;
begin
  Result:=Default(TPreparedGrassSource);Result.Bounds:=TBox3D.Empty;
  if(Mesh=nil)or(Mesh.TriangleCount=0)then Exit;
  Verts:=Mesh.Vertices;Indices:=Mesh.Indices;Legacy:=Length(MatIds)=0;
  if not Legacy and(Length(MatIds)<>Length(Verts))then
    raise EArgumentException.Create('Grass source material/vertex count mismatch');
  N:=0;CapCount:=0;
  for I:=0 to Mesh.TriangleCount-1 do
    if Accept(I) then begin
      Inc(N);
      if (I<Length(GrassEdges)) and (EdgeMask(GrassEdges[I]) in [3,5,6,7]) then Inc(N,2);
    end else if not Legacy and (M=GROUND_MAT_PAVEMENT) then PortalCap(I*3);
  SetLength(Result.Parapets,CapCount);
  Result.HadTriangles:=Legacy or(N>0);
  SetLength(Result.Triangles,N);if N=0 then Exit;N:=0;
  Lo:=Vector3(1e30,1e30,1e30);Hi:=Vector3(-1e30,-1e30,-1e30);
  for I:=0 to Mesh.TriangleCount-1 do if Accept(I)then begin
    Result.Triangles[N].A:=WorldPoint(A);Result.Triangles[N].B:=WorldPoint(B);Result.Triangles[N].C:=WorldPoint(C);
    Result.Triangles[N].UpA:=GrassNormalUp(Verts[A].Normal);
    Result.Triangles[N].UpB:=GrassNormalUp(Verts[B].Normal);
    Result.Triangles[N].UpC:=GrassNormalUp(Verts[C].Normal);
    { On a gentle face gcSlopeRockMask is identically zero. Use the
      same affine slot to carry the signed distance instead. Negative
      values below -1 are reserved for this encoding. All three vertices
      switch together, never interpolate distance against a slope. }
    { Share each single bank distance with its neighbours. Corners
      between several genuine shoreline or trail edges still need the
      bisector split, otherwise three wet endpoints erase the interior. }
    if not ((I<Length(GrassEdges)) and ((GrassEdges[I] and 56)<>0) and
       (EdgeMask(GrassEdges[I]) in [3,5,6,7])) and (Length(Verges)>=Length(Verts)) and
       (Min(Verges[A],Min(Verges[B],Verges[C]))<1.25) and
       (Min(Result.Triangles[N].UpA,Min(Result.Triangles[N].UpB,Result.Triangles[N].UpC))>=0.88) then begin
      Result.Triangles[N].UpA:=-2-Verges[A];Result.Triangles[N].UpB:=-2-Verges[B];
      Result.Triangles[N].UpC:=-2-Verges[C];
    end;
    Result.Triangles[N].Material:=M;
    with Result.Triangles[N]do begin GrassBoundsPoint(A,Lo,Hi);GrassBoundsPoint(B,Lo,Hi);GrassBoundsPoint(C,Lo,Hi);end;
    if (I<Length(GrassEdges)) and (GrassEdges[I]<>0) and
       (Min(Result.Triangles[N].UpA,Min(Result.Triangles[N].UpB,Result.Triangles[N].UpC))>=0.88) then
      MarginFace(GrassEdges[I])
    else Inc(N);
  end;
  if N<>Length(Result.Triangles) then SetLength(Result.Triangles,N);
  Result.Bounds:=Box3D(Lo-Vector3(1.5,0.1,1.5),Hi+Vector3(1.5,1.6,1.5));
end;
{ Keep the boolean operation in tile space. At 317 km adding the world
  offset first rounds a local intersection to a 31 mm step. Translate the
  completed source only once, with the same projection as the ground. }
procedure PrepareGrassAtStructures(var Source:TPreparedGrassSource;Model:TTileModel;
  const Rec:TTileMeshRec;OffX,OffZ:Single;ScaleX:Double;const Pads:TEntryPads);
var I:Integer;Lo,Hi:TVector3;
  procedure Project(var P:TVector3);inline;
  begin
    P.X:=P.X*ScaleX+OffX;P.Z:=P.Z+OffZ;
    GrassBoundsPoint(P,Lo,Hi);
  end;
begin
  ClipGrassAtStructures(Source,Model,Rec,0,0,1,Pads);
  if Length(Source.Triangles)=0 then begin Source.Bounds:=TBox3D.Empty;Exit end;
  Lo:=Vector3(1e30,1e30,1e30);Hi:=Vector3(-1e30,-1e30,-1e30);
  for I:=0 to High(Source.Triangles) do with Source.Triangles[I] do begin
    Project(A);Project(B);Project(C);
  end;
  Source.Bounds:=Box3D(Lo-Vector3(1.5,0.1,1.5),Hi+Vector3(1.5,1.6,1.5));
end;
function PickKind(Mat:Integer;Seed:LongWord):Integer;
var I:Integer;V:Single;
begin
  if(Mat>=GROUND_MAT_COUNT)and(Mat<GROUND_MAT_COUNT+GRASS_SPECIES_COUNT)then Exit(Mat-GROUND_MAT_COUNT);
  Result:=4;V:=GrassMatDensity(Mat);if V<=0 then Exit;
  V:=V*(GrassHash(Seed)and $ffff)/65536;
  for I:=0 to High(GROUND_MATERIALS[Mat].Grasses) do begin
    Result:=GROUND_MATERIALS[Mat].Grasses[I].Kind;V:=V-GROUND_MATERIALS[Mat].Grasses[I].Frequency;if V<0 then Exit;
  end;
end;
procedure Fold(const P:TVector3;var Lo,Hi:TVector3);
begin Lo.X:=Min(Lo.X,P.X);Lo.Y:=Min(Lo.Y,P.Y);Lo.Z:=Min(Lo.Z,P.Z);Hi.X:=Max(Hi.X,P.X);Hi.Y:=Max(Hi.Y,P.Y);Hi.Z:=Max(Hi.Z,P.Z);end;
function DistanceSq(const B:TBox3D;const P:TVector3):Single;
begin Result:=Sqr(Max(0,Max(B.Data[0].X-P.X,P.X-B.Data[1].X)))+Sqr(Max(0,Max(B.Data[0].Z-P.Z,P.Z-B.Data[1].Z)));end;
constructor TGrassSource.Create;
begin inherited Create;References:=1;Box:=TBox3D.Empty;Future:=TGrassRegion.Create;Follow:=TGrassRegion.Create;end;
destructor TGrassSource.Destroy;
begin Follow.Free;Future.Free;inherited end;
procedure TGrassSource.Release;
begin if InterlockedDecrement(References)=0 then Free;end;
procedure TGrassRegion.FreeAcceptedGPU;
begin
  if RootBuffer<>0 then AccDeleteBuffers(1,@RootBuffer);RootBuffer:=0;
  if HeadBuffer<>0 then AccDeleteBuffers(1,@HeadBuffer);HeadBuffer:=0;
  if PatchTexture<>0 then glDeleteTextures(1,@PatchTexture);PatchTexture:=0;
  RootBytes:=0;RootPatchCount:=0;
end;
procedure TGrassRegion.FreeGPU;
begin
  if Buffer<>0 then AccDeleteBuffers(1,@Buffer);Buffer:=0;
  FreeAcceptedGPU;RootRetryAt:=0;RootUploadAttempts:=0;
  BufferCapacity:=0;PatchCount:=0;Cells:=nil;Valid:=False;
  Sites:=nil;GardenReady:=False;WinterOnly:=False;
end;
procedure TGrassRegion.CopyFrom(Other:TGrassRegion);
begin
  LastX:=Other.LastX;LastZ:=Other.LastZ;Valid:=Other.Valid;
  Buffer:=Other.Buffer;RootBuffer:=Other.RootBuffer;HeadBuffer:=Other.HeadBuffer;
  PatchTexture:=Other.PatchTexture;RootBytes:=Other.RootBytes;RootPatchCount:=Other.RootPatchCount;
  RootRetryAt:=Other.RootRetryAt;RootUploadAttempts:=Other.RootUploadAttempts;Profiles:=Other.Profiles;
  RootCandidates:=Other.RootCandidates;RootRejected:=Other.RootRejected;PatchCount:=Other.PatchCount;
  CacheRadius:=Other.CacheRadius;VisitedTriangles:=Other.VisitedTriangles;IndexBytes:=Other.IndexBytes;
  BufferCapacity:=Other.BufferCapacity;Cells:=Other.Cells;
  Sites:=Other.Sites;GardenReady:=Other.GardenReady;WinterOnly:=Other.WinterOnly;
end;
procedure TGrassRegion.Swap(Other:TGrassRegion);
var Temp:TGrassRegion;
begin
  Temp:=TGrassRegion.Create;
  try Temp.CopyFrom(Self);CopyFrom(Other);Other.CopyFrom(Temp) finally Temp.Free end;
end;
destructor TGrassJob.Destroy;
begin Source.Release;inherited Destroy;end;
{ Square/triangle SAT also accepts small triangles wholly inside a metre cell. }
function PatchIntersects(const P:TGrassPatch):Boolean;
var A:array[0..2]of TTreeVec3;I,J:Integer;NX,NZ,D0,D1,D2,R:Single;
begin
  A[0]:=Vec(P.AX,0,P.AZ);A[1]:=Vec(P.BX,0,P.BZ);A[2]:=Vec(P.CX,0,P.CZ);Result:=False;
  for I:=0 to 2 do begin
    J:=(I+1)mod 3;NX:=A[J].Z-A[I].Z;NZ:=A[I].X-A[J].X;R:=0.5*(Abs(NX)+Abs(NZ));
    D0:=NX*A[0].X+NZ*A[0].Z;D1:=NX*A[1].X+NZ*A[1].Z;D2:=NX*A[2].X+NZ*A[2].Z;
    if(Min(D0,Min(D1,D2))>R)or(Max(D0,Max(D1,D2))< -R)then Exit;
  end;Result:=True;
end;
function EnsureGrassSpatialIndex(Source:TGrassSource;Worker:TGrassWorker):Boolean;
var Index:TGrassSpatialIndex;Counts,Fills:TGrassTriangleIds;LargeFlags:array of Byte;
    I,X,Z,X0,X1,Z0,Z1,C,Links,TotalLinks,LargeCount,CellCount,N,SmallCount:Integer;
    MaxLinks:Int64;Lo,Hi:TVector3;T:TGrassTriangle;
  procedure Bounds(const Triangle:TGrassTriangle);
  begin
    X0:=Floor(Min(Triangle.A.X,Min(Triangle.B.X,Triangle.C.X))/Index.Step)-Index.MinX;
    X1:=Floor(Max(Triangle.A.X,Max(Triangle.B.X,Triangle.C.X))/Index.Step)-Index.MinX;
    Z0:=Floor(Min(Triangle.A.Z,Min(Triangle.B.Z,Triangle.C.Z))/Index.Step)-Index.MinZ;
    Z1:=Floor(Max(Triangle.A.Z,Max(Triangle.B.Z,Triangle.C.Z))/Index.Step)-Index.MinZ;
  end;
begin
  N:=Length(Source.Triangles);
  if Source.Spatial.Ready and (Source.Spatial.TriangleCount=N) then Exit(True);
  Result:=False;Index:=Default(TGrassSpatialIndex);Index.TriangleCount:=N;
  if N=0 then begin Index.Ready:=True;Source.Spatial:=Index;Exit(True);end;
  Lo:=Vector3(1e30,0,1e30);Hi:=Vector3(-1e30,0,-1e30);
  Index.Step:=GRASS_INDEX_CELL;SmallCount:=0;SetLength(LargeFlags,(N+7) div 8);
  for I:=0 to N-1 do begin
    if (Worker<>nil) and Worker.Terminated then Exit;
    T:=Source.Triangles[I];Bounds(T);
    if Int64(X1-X0+1)*(Z1-Z0+1)>GRASS_INDEX_MAX_TRI_CELLS then begin
      LargeFlags[I shr 3]:=LargeFlags[I shr 3] or (1 shl (I and 7));Continue;
    end;
    Inc(SmallCount);Fold(T.A,Lo,Hi);Fold(T.B,Lo,Hi);Fold(T.C,Lo,Hi);
  end;
  { A sea-sized or very long triangle must neither duplicate its ID into
    thousands of buckets nor enlarge/coarsen the index of ordinary faces. }
  if SmallCount=0 then begin
    SetLength(Index.LargeIds,N);
    for I:=0 to N-1 do begin
      if (Worker<>nil) and Worker.Terminated then Exit;
      Index.LargeIds[I]:=I;
    end;
    Index.Ready:=True;Source.Spatial:=Index;Exit(True);
  end;
  repeat
    Index.MinX:=Floor(Lo.X/Index.Step);Index.MinZ:=Floor(Lo.Z/Index.Step);
    Index.Width:=Floor(Hi.X/Index.Step)-Index.MinX+1;
    Index.Height:=Floor(Hi.Z/Index.Step)-Index.MinZ+1;
    if Int64(Index.Width)*Index.Height<=GRASS_INDEX_MAX_CELLS then Break;
    Index.Step:=Index.Step*2;
  until False;
  CellCount:=Index.Width*Index.Height;
  SetLength(Counts,CellCount);
  { At most four references per triangle on average, capped at 32 MiB for
    links (or one per triangle for exceptionally huge sources). Giant
    triangles live once in LargeIds instead of filling the whole grid. }
  MaxLinks:=Max(Int64(N),Min(Int64(N)*4,Int64(8)*1024*1024));
  TotalLinks:=0;LargeCount:=0;
  for I:=0 to N-1 do begin
    if (Worker<>nil) and Worker.Terminated then Exit;
    Links:=0;
    if (LargeFlags[I shr 3] and (1 shl (I and 7)))=0 then begin
      Bounds(Source.Triangles[I]);Links:=(X1-X0+1)*(Z1-Z0+1);
    end;
    if (Links=0) or (Int64(TotalLinks)+Links>MaxLinks) then begin
      LargeFlags[I shr 3]:=LargeFlags[I shr 3] or (1 shl (I and 7));
      if LargeCount=Length(Index.LargeIds) then SetLength(Index.LargeIds,Min(N,Max(32,LargeCount*2)));
      Index.LargeIds[LargeCount]:=I;Inc(LargeCount);Continue;
    end;
    Inc(TotalLinks,Links);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do Inc(Counts[Z*Index.Width+X]);
  end;
  SetLength(Index.LargeIds,LargeCount);SetLength(Index.Offsets,CellCount+1);
  SetLength(Fills,CellCount);SetLength(Index.TriangleIds,TotalLinks);C:=0;
  for I:=0 to CellCount-1 do begin Index.Offsets[I]:=C;Fills[I]:=C;Inc(C,Counts[I]);end;
  Index.Offsets[CellCount]:=C;
  for I:=0 to N-1 do begin
    if (Worker<>nil) and Worker.Terminated then Exit;
    if (LargeFlags[I shr 3] and (1 shl (I and 7)))<>0 then Continue;
    Bounds(Source.Triangles[I]);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
      C:=Z*Index.Width+X;Index.TriangleIds[Fills[C]]:=I;Inc(Fills[C]);
    end;
  end;
  Index.Ready:=True;Source.Spatial:=Index;Result:=True;
end;

{$I osm3d_bridge_grass.inc}

function GrassSpatialCandidates(Source:TGrassSource;QueryMinX,QueryMinZ,QueryMaxX,QueryMaxZ:Integer;
  Worker:TGrassWorker):TGrassTriangleIds;
var Seen:array of Byte;X,Z,X0,X1,Z0,Z1,C,J,N:Integer;
  procedure Add(Id:Integer);
  var Mask:Byte;
  begin
    Mask:=1 shl (Id and 7);
    if (Seen[Id shr 3] and Mask)<>0 then Exit;
    Seen[Id shr 3]:=Seen[Id shr 3] or Mask;
    if N=Length(Result) then SetLength(Result,Max(256,N*2));
    Result[N]:=Id;Inc(N);
  end;
  procedure Sort(L,R:Integer);
  var A,B,P,T:Integer;
  begin
    A:=L;B:=R;P:=Result[(L+R) div 2];
    repeat
      while Result[A]<P do Inc(A);while Result[B]>P do Dec(B);
      if A<=B then begin T:=Result[A];Result[A]:=Result[B];Result[B]:=T;Inc(A);Dec(B);end;
    until A>B;
    if L<B then Sort(L,B);if A<R then Sort(A,R);
  end;
begin
  Result:=nil;N:=0;
  if not EnsureGrassSpatialIndex(Source,Worker) then Exit;
  if Source.Spatial.TriangleCount=0 then Exit;
  SetLength(Seen,(Source.Spatial.TriangleCount+7) div 8);
  with Source.Spatial do begin
    X0:=Max(0,Floor(QueryMinX/Step)-MinX);
    X1:=Min(Width-1,Floor(QueryMaxX/Step)-MinX);
    Z0:=Max(0,Floor(QueryMinZ/Step)-MinZ);
    Z1:=Min(Height-1,Floor(QueryMaxZ/Step)-MinZ);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
      if (Worker<>nil) and Worker.Terminated then Exit;
      C:=Z*Width+X;
      for J:=Offsets[C] to Offsets[C+1]-1 do Add(TriangleIds[J]);
    end;
    for J:=0 to High(LargeIds) do begin
      if (Worker<>nil) and Worker.Terminated then Exit;
      Add(LargeIds[J]);
    end;
  end;
  SetLength(Result,N);
  { Identical triangle order preserves patch order, random roots and depth
    ordering on material seams; querying adjacent buckets never duplicates. }
  if N>1 then Sort(0,N-1);
end;

procedure BuildAcceptedRoots(R:TGrassResult;Job:TGrassJob;Worker:TGrassWorker);
const MaxEntries=2*1024*1024; { at most 16 MiB per source, never the far cache }
var Order:array of Integer;Selections:array of TGrassRootSelection;
    I,J,K,C,Count,N,H,Phase,Grid:Integer;Near:TVector3;
  function Key(Index:Integer):Double;
  begin Result:=DistanceSq(R.Cells[Order[Index]].Box,Near);end;
  procedure Sort(L,U:Integer);
  var A,B,T:Integer;P:Double;
  begin
    A:=L;B:=U;P:=Key((L+U)div 2);
    repeat while Key(A)<P do Inc(A);while Key(B)>P do Dec(B);
      if A<=B then begin T:=Order[A];Order[A]:=Order[B];Order[B]:=T;Inc(A);Dec(B) end;
    until A>B;
    if L<B then Sort(L,B);if A<U then Sort(A,U);
  end;
  procedure Append(var Items:GrassRoots.TGrassRoots;var Used:Integer;Patch,Blade:Integer);
  begin
    if Used=Length(Items)then SetLength(Items,Min(MaxEntries,Max(1024,Used*2)));
    Items[Used].Patch:=Patch;Items[Used].Blade:=Blade;Inc(Used);
  end;
begin
  R.Profiles:=Job.Profiles;
  R.RootsRequested:=VegetationAcceptedRoots and(Job.RootRadius>0);
  if not R.RootsRequested then Exit;
  Near:=Vector3(Job.CameraX,0,Job.CameraZ);N:=0;H:=0;Count:=0;
  SetLength(Order,Length(R.Cells));
  for C:=0 to High(R.Cells)do if DistanceSq(R.Cells[C].Box,Near)<=Sqr(Job.RootRadius)then begin Order[Count]:=C;Inc(Count) end;
  SetLength(Order,Count);if Count>1 then Sort(0,Count-1);
  for I:=0 to Count-1 do begin
    if(Worker<>nil)and Worker.Obsolete(Job)then Exit;
    C:=Order[I];Grid:=16;if R.Cells[C].Kind in[4,6]then Grid:=32;
    { Reject whole cells only from this optional cache. Their original draw
      stays available, including new near cells while a worker catches up. }
    if Int64(N)+H+Int64(R.Cells[C].Count)*(Grid*Grid+Grid)>MaxEntries then Continue;
    SetLength(Selections,R.Cells[C].Count);
    for J:=0 to High(Selections)do begin
      K:=R.Cells[C].First+J;
      Selections[J]:=SelectGrassRoots(R.Patches[K],Job.Profiles[R.Cells[C].Kind],Grid);
      Inc(R.RootCandidates,Selections[J].Candidates);Inc(R.RootRejected,Selections[J].Rejected);
    end;
    R.Cells[C].RootFirst:=N;R.Cells[C].HeadFirst:=H;
    for Phase:=0 to 1 do begin
      for J:=0 to High(Selections)do begin
        if Phase=0 then begin
          for K:=0 to Selections[J].StableCount-1 do Append(R.Roots,N,R.Cells[C].First+J,Selections[J].Blades[K]);
        end else begin
          for K:=Selections[J].StableCount to High(Selections[J].Blades)do Append(R.Roots,N,R.Cells[C].First+J,Selections[J].Blades[K]);
        end;
      end;
      if Phase=0 then R.Cells[C].StableCount:=N-R.Cells[C].RootFirst;
    end;
    for Phase:=0 to 1 do begin
      for J:=0 to High(Selections)do for K:=0 to High(Selections[J].Heads)do
        if Ord(not((Selections[J].Heads[K]<2)and(Job.Profiles[R.Cells[C].Kind].Weeds>0)))=Phase then
          Append(R.Heads,H,R.Cells[C].First+J,Selections[J].Heads[K]);
      if Phase=0 then R.Cells[C].WeedCount:=H-R.Cells[C].HeadFirst;
    end;
    R.Cells[C].RootCount:=N-R.Cells[C].RootFirst;R.Cells[C].HeadCount:=H-R.Cells[C].HeadFirst;
    R.Cells[C].RootReady:=True;
  end;
  SetLength(R.Roots,N);SetLength(R.Heads,H);
  { The far patch window is much larger than the accepted near population.
    Keep its original VBO for fallback; upload only descriptors referenced by
    roots/heads to the optional texture table. This does not change seeds. }
  if not CompactGrassRootPatches(R.Patches,R.Roots,R.Heads,R.RootPatches)then begin
    R.RootsRequested:=False;R.Roots:=nil;R.Heads:=nil;
    for I:=0 to High(R.Cells)do R.Cells[I].RootReady:=False;
  end;
end;
function BuildPatches(Job:TGrassJob;Worker:TGrassWorker;UseSpatialIndex:Boolean=True):TGrassResult;
var I,Selected,X,Z,X0,X1,Z0,Z1,MinX,MinZ,N,K,C,Dest,Grid,BuildRadius:Integer;
    T:TGrassTriangle;CrossV,Lo,Hi:TVector3;SlopeX,SlopeZ,UpX,UpZ:Single;P:TGrassPatch;
    Raw:TGrassPatches;CellId:array of Integer;
    Counts,Offsets,Fills:array of Integer;
    CandidateIds:TGrassTriangleIds;
    Meadow:TTripMeadow;
    Cover:TGrassCover;RowSize:Integer;
    SkipGrass:Boolean;
begin
  Result:=TGrassResult.Create;Result.Id:=Job.Source.Id;Result.CameraX:=Job.CameraX;Result.CameraZ:=Job.CameraZ;
  Result.Generation:=Job.Generation;
  Result.Future:=Job.Future;Result.Follow:=Job.Follow;
  try
  BuildRadius:=Job.Radius;if BuildRadius<=0 then BuildRadius:=RADIUS;
  BuildRadius:=EnsureRange(Ceil(BuildRadius/CELL)*CELL,CELL,256);
  Result.Radius:=BuildRadius;Grid:=2*BuildRadius div CELL;
  N:=0;MinX:=Floor(Job.CameraX/CELL)*CELL-BuildRadius;MinZ:=Floor(Job.CameraZ/CELL)*CELL-BuildRadius;
  Result.Planting:=Job.Planting;Result.Profiles:=Job.Profiles;
  SkipGrass:=Job.Planting in [tbFlowersOnly,tbSnow];
  if Job.Planting<>tbNone then Meadow.Start(MinX,MinZ,Grid*CELL);
  if SkipGrass then P:=Default(TGrassPatch);
  RowSize:=Grid*CELL+1;
  if not SkipGrass then begin
    Cover:=BuildGrassCover(Job.Source.Trees,MinX,MinZ,Grid*CELL);
    SetLength(Counts,Grid*Grid*8);SetLength(Offsets,Length(Counts));SetLength(Fills,Length(Counts));
  end;
  if UseSpatialIndex then CandidateIds:=GrassSpatialCandidates(Job.Source,
    MinX,MinZ,MinX+Grid*CELL-1,MinZ+Grid*CELL-1,Worker)
  else begin
    SetLength(CandidateIds,Length(Job.Source.Triangles));
    for I:=0 to High(CandidateIds) do CandidateIds[I]:=I;
  end;
  Result.VisitedTriangles:=Length(CandidateIds);
  with Job.Source.Spatial do
    Result.IndexBytes:=Int64(Length(Offsets)+Length(TriangleIds)+Length(LargeIds))*SizeOf(Integer);
  for Selected:=0 to High(CandidateIds)do begin
    I:=CandidateIds[Selected];
    if (Worker<>nil) and Worker.Obsolete(Job) then Exit;T:=Job.Source.Triangles[I];
    X0:=Max(MinX,Floor(Min(T.A.X,Min(T.B.X,T.C.X))));X1:=Min(MinX+GRID*CELL-1,Floor(Max(T.A.X,Max(T.B.X,T.C.X))));
    Z0:=Max(MinZ,Floor(Min(T.A.Z,Min(T.B.Z,T.C.Z))));Z1:=Min(MinZ+GRID*CELL-1,Floor(Max(T.A.Z,Max(T.B.Z,T.C.Z))));
    if(X0>X1)or(Z0>Z1)then Continue;
    CrossV:=TVector3.CrossProduct(T.B-T.A,T.C-T.A);if Abs(CrossV.Y)<1e-7 then Continue;
    SlopeX:=-CrossV.X/CrossV.Y;SlopeZ:=-CrossV.Z/CrossV.Y;if(Abs(SlopeX)>4)or(Abs(SlopeZ)>4)then Continue;
    if (T.UpA=0)and(T.UpB=0)and(T.UpC=0) then begin
      T.UpA:=Abs(CrossV.Y)/CrossV.Length;T.UpB:=T.UpA;T.UpC:=T.UpA;
    end;
    { Same interpolated normal Y as the ground fragment shader. Reuse three
      spare patch floats, retaining the 64-byte GPU descriptor. }
    if (T.UpA>=0) and (Max(T.UpA,Max(T.UpB,T.UpC))<=0.44) then Continue;
    UpX:=((T.UpC-T.UpA)*(T.B.Z-T.A.Z)-(T.UpB-T.UpA)*(T.C.Z-T.A.Z))/CrossV.Y;
    UpZ:=((T.UpB-T.UpA)*(T.C.X-T.A.X)-(T.UpC-T.UpA)*(T.B.X-T.A.X))/CrossV.Y;
    for Z:=Z0 to Z1 do begin
      if (Worker<>nil) and Worker.Obsolete(Job) then Exit;
      for X:=X0 to X1 do begin
        if Sqr(X+0.5-Job.CameraX)+Sqr(Z+0.5-Job.CameraZ)>Sqr(BuildRadius-2)then Continue;
        { A garden-only build just needs the surface. Avoid generating
          a blade species, cell seed and habitat noise for each square. }
        if SkipGrass then begin
          P.Base.X:=X+0.5;P.Base.Z:=Z+0.5;
        end else P:=WholeGrassPatch(X,Z,PickKind(T.Material,GrassCellSeed(X,Z)));
        P.Base.Y:=T.A.Y+(P.Base.X-T.A.X)*SlopeX+(P.Base.Z-T.A.Z)*SlopeZ;P.SlopeX:=SlopeX;P.SlopeZ:=SlopeZ;
        P.Reserved:=T.UpA+(P.Base.X-T.A.X)*UpX+(P.Base.Z-T.A.Z)*UpZ;P.Pad0:=UpX;P.Pad1:=UpZ;
        P.AX:=T.A.X-P.Base.X;P.AZ:=T.A.Z-P.Base.Z;P.BX:=T.B.X-P.Base.X;P.BZ:=T.B.Z-P.Base.Z;P.CX:=T.C.X-P.Base.X;P.CZ:=T.C.Z-P.Base.Z;
        if Job.Planting<>tbNone then Meadow.Cover(P,X,Z);
        if SkipGrass or not PatchIntersects(P)then Continue;
        if Length(Cover)>0 then
          SetGrassCover(P,GrassCornerWeights(Cover,RowSize,(Z-MinZ)*RowSize+X-MinX,P));
        if N=Length(Raw)then begin SetLength(Raw,Max(2048,N*2));SetLength(CellId,Length(Raw));end;
        C:=(((Z-MinZ)div CELL)*GRID+(X-MinX)div CELL)*8+Round(P.Kind);Raw[N]:=P;CellId[N]:=C;Inc(Counts[C]);Inc(N);
      end;
    end;
  end;
  if Job.Planting<>tbNone then Result.Sites:=Meadow.Finish;
  if SkipGrass then Exit;
  K:=0;SetLength(Result.Cells,GRID*GRID*8);
  for C:=0 to GRID*GRID*8-1 do begin Offsets[C]:=K;Fills[C]:=K;Inc(K,Counts[C]);Result.Cells[C].First:=Offsets[C];Result.Cells[C].Count:=Counts[C];Result.Cells[C].Kind:=C mod 8;Result.Cells[C].Box:=TBox3D.Empty;end;
  SetLength(Result.Patches,N);
  for I:=0 to N-1 do begin C:=CellId[I];Dest:=Fills[C];Inc(Fills[C]);Result.Patches[Dest]:=Raw[I];end;
  for C:=0 to GRID*GRID*8-1 do if Counts[C]>0 then begin
    Lo:=Vector3(1e30,1e30,1e30);Hi:=Vector3(-1e30,-1e30,-1e30);
    for I:=Offsets[C]to Offsets[C]+Counts[C]-1 do begin
      P:=Result.Patches[I];SlopeX:=0.5*(Abs(P.SlopeX)+Abs(P.SlopeZ));
      Fold(Vector3(P.Base.X-1.5,P.Base.Y-SlopeX-0.02,P.Base.Z-1.5),Lo,Hi);
      Fold(Vector3(P.Base.X+1.5,P.Base.Y+SlopeX+1.6,P.Base.Z+1.5),Lo,Hi);
    end;Result.Cells[C].Box:=Box3D(Lo,Hi);
  end;
  N:=0;for C:=0 to High(Result.Cells)do if Result.Cells[C].Count>0 then begin Result.Cells[N]:=Result.Cells[C];Inc(N);end;SetLength(Result.Cells,N);
  BuildAcceptedRoots(Result,Job,Worker);
  except Result.Free;raise;end;
end;
constructor TGrassWorker.Create(AOwner:TGrassRenderer);
begin Owner:=AOwner;FreeOnTerminate:=False;inherited Create(False);end;
function TGrassWorker.Obsolete(Job:TGrassJob):Boolean;
begin Result:=Terminated or (Job.Generation<>InterlockedCompareExchange(Owner.FGeneration,0,0));end;
procedure TGrassWorker.Execute;
var Job:TGrassJob;Res:TGrassResult;
begin
  while not Terminated do begin
    RTLEventWaitFor(Owner.FEvent);if Terminated then Break;
    repeat
      Job:=TGrassJob(Owner.PopJob);if Job=nil then Break;Res:=nil;
      try
        try Res:=BuildPatches(Job,Self);
        except on E:Exception do begin Res:=TGrassResult.Create;Res.Id:=Job.Source.Id;Res.CameraX:=Job.CameraX;Res.CameraZ:=Job.CameraZ;Res.Generation:=Job.Generation;Res.Error:=E.Message;end;end;
        Res.Future:=Job.Future;Res.Follow:=Job.Follow;
        if Terminated then Res.Free else Owner.PushResult(Res);
      finally Job.Free;end;
    until Terminated;
  end;
end;
constructor TGrassRenderer.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);
  FLastPrepareFrame:=-1;
  FLastDrainFrame:=-1;
  RegisterCameraPrefetch(@PrepareFutureView);
  { Visual blades never participate in navigation or contact queries. }
  Collides:=False;Pickable:=False;
  FSources:=TList.Create;FJobs:=TList.Create;FResults:=TList.Create;
  FLock:=SyncObjs.TCriticalSection.Create;FEvent:=RTLEventCreate;FBox:=TBox3D.Empty;FCullDistance:=GRASS_VIEW_END;
  FWorker:=TGrassWorker.Create(Self);
  {$IFDEF TILE_MEM_PROFILE}MemProbeAdd(Self,'grass',mkVRAM,@MemoryBytesGPU);{$ENDIF}
end;
destructor TGrassRenderer.Destroy;
begin
  UnregisterCameraPrefetch(@PrepareFutureView);
  {$IFDEF TILE_MEM_PROFILE}MemProbeRemove(Self);{$ENDIF}
  if FContextHooked then ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  if FWorker<>nil then begin
    FWorker.Terminate;RTLEventSetEvent(FEvent);
    {$IFDEF MSWINDOWS}
    { Worker only uses the locked CPU queues; it never synchronizes with the
      UI. A pumping TThread.WaitFor can reenter a half-destroyed Dream/OSM
      scene. Join the native thread before releasing either queue or GL data. }
    if FWorker.Handle<>0 then Windows.WaitForSingleObject(FWorker.Handle,INFINITE);
    {$ELSE}
    FWorker.WaitFor;
    {$ENDIF}
    FreeAndNil(FWorker);
  end;
  ClearTiles;FreeAndNil(FGarden);FreeAndNil(FShadowBinding);FreeAndNil(FRenderer);FSources.Free;FJobs.Free;FResults.Free;FLock.Free;RTLEventDestroy(FEvent);inherited Destroy;
end;
procedure TGrassRenderer.ContextClose(Sender:TObject);
var I:Integer;S:TGrassSource;
begin
  FLastPrepareFrame:=-1;
  FLastDrainFrame:=-1;InterlockedIncrement(FGeneration);
  for I:=0 to FSources.Count-1 do begin S:=TGrassSource(FSources[I]);S.FreeGPU;S.Future.FreeGPU;S.Follow.FreeGPU;end;
  FreeAndNil(FGarden);FreeAndNil(FShadowBinding);FreeAndNil(FRenderer);
end;
function TGrassRenderer.PopJob:TObject;
var I,Best:Integer;Near,Distance:Single;Job:TGrassJob;
begin
  Result:=nil;FLock.Acquire;
  try
    Best:=-1;Near:=MaxSingle;
    for I:=0 to FJobs.Count-1 do begin
      Job:=TGrassJob(FJobs[I]);Distance:=DistanceSq(Job.Source.Box,Vector3(Job.CameraX,0,Job.CameraZ));
      if Job.Future then begin if Job.Follow then Distance:=Distance+5e11 else Distance:=Distance+1e12 end;
      if Distance<Near then begin Near:=Distance;Best:=I end;
    end;
    if Best>=0 then begin Result:=TObject(FJobs[Best]);FJobs.Delete(Best) end;
  finally FLock.Release end;
end;
procedure TGrassRenderer.PushResult(Obj:TObject);
begin FLock.Acquire;try FResults.Add(Obj);finally FLock.Release;end;end;
procedure TGrassRenderer.AddSource(Mesh:TMesh;const TriMat:array of Integer;CX,CZ:Single);
var Prepared:TPreparedGrassSource;
begin
  Prepared:=PrepareGrassSource(Mesh,TriMat,CaptureGrassSourceRules);
  AdoptSource(Prepared,CX,CZ);
end;
procedure TGrassRenderer.AdoptSource(var Prepared:TPreparedGrassSource;CX,CZ:Single);
var Source:TGrassSource;
begin
  if not Prepared.HadTriangles then Exit;
  Inc(FNextId);
  if Length(Prepared.Triangles)=0 then begin Prepared:=Default(TPreparedGrassSource);Exit;end;
  Source:=TGrassSource.Create;
  try
    Source.Id:=FNextId;Source.CenterX:=CX;Source.CenterZ:=CZ;
    Source.Box:=Prepared.Bounds;
    Source.Triangles:=Prepared.Triangles;Prepared.Triangles:=nil;
    Source.Trees:=Prepared.Trees;
    FSources.Add(Source);Source:=nil;Prepared:=Default(TPreparedGrassSource);RebuildBox;
  finally if Source<>nil then Source.Release;end;
end;
procedure TGrassRenderer.AddTile(Grass:TMesh;const TriMat:array of Integer;ACenterX,ACenterZ:Single);
begin AddSource(Grass,TriMat,ACenterX,ACenterZ);end;
procedure TGrassRenderer.EnqueueTile(Grass:TMesh;const TriMat:array of Integer;ACenterX,ACenterZ:Single);
begin try AddSource(Grass,TriMat,ACenterX,ACenterZ);finally Grass.Free;end;end;
procedure TGrassRenderer.RebuildBox;
var I:Integer;Lo,Hi:TVector3;S:TGrassSource;
begin
  FBox:=TBox3D.Empty;if FSources.Count=0 then Exit;Lo:=Vector3(1e30,1e30,1e30);Hi:=Vector3(-1e30,-1e30,-1e30);
  for I:=0 to FSources.Count-1 do begin S:=TGrassSource(FSources[I]);Fold(S.Box.Data[0],Lo,Hi);Fold(S.Box.Data[1],Lo,Hi);end;FBox:=Box3D(Lo,Hi);
end;
function TGrassRenderer.LocalBoundingBox:TBox3D;
begin Result:=FBox;end;
function TripBuildForView(CameraId:PtrUInt):TTripBuild;
begin
  if not TripGardenActive(CameraId) then Exit(tbNone);
  if WorldSnowCover>=0.95 then Exit(tbSnow);
  Result:=tbTogether;
end;

procedure TGrassRenderer.Schedule(const Camera:TVector3);
var I,K,TargetRadius:Integer;S:TGrassSource;Job:TGrassJob;Centre:TVector3;Profiles:TGrassProfiles;RootRadius:Single;NowTicks:QWord;Request:TCameraPrefetchRequest;
    Planting:TTripBuild;ReuseGrass:Boolean;
begin
  NowTicks:=GetTickCount64;
  Planting:=TripBuildForView(FRenderCameraId);
  if FRenderer<>nil then Profiles:=FRenderer.Profiles else
    for K:=0 to GRASS_SPECIES_COUNT-1 do Profiles[K]:=DefaultGrassProfile(K);
  TargetRadius:=Round(VegetationDetail.GrassCacheRadius);
  { Shift the existing circle, retaining a complete visible disc plus the
    refresh step and the grid's asymmetric cell rounding. No added patches. }
  FPrefetchOffset:=FMotion.CacheOffset(TargetRadius,VegetationDetail.Grass.ViewEnd,
    VegetationDetail.GrassRefreshStep+CELL+4,2);
  Centre:=Camera+FPrefetchOffset;
  FLiveCenter:=Centre;
  if FHaveFuture and not ReadCameraPrefetch(FRenderCameraId,Request)then FHaveFuture:=False;
  RootRadius:=Min(TargetRadius,VegetationDetail.Grass.BladeEnd+
    VegetationDetail.GrassRefreshStep+CELL*2+FPrefetchOffset.Length);
  { Queued work follows the latest camera. An in-flight worker owns its
    snapshot and is never modified by the render thread. }
  FLock.Acquire;
  try
    for I:=FJobs.Count-1 downto 0 do begin
      Job:=TGrassJob(FJobs[I]);
      if Job.Future then begin
        if not FHaveFuture then begin
          if Job.Follow then Job.Source.FollowPending:=False else Job.Source.FuturePending:=False;
          FJobs.Delete(I);Job.Free;
        end;
        Continue;
      end;
      if Job.Planting=tbFlowersOnly then Continue;
      Job.Planting:=Planting;
      Job.CameraX:=Centre.X;Job.CameraZ:=Centre.Z;
      Job.Radius:=TargetRadius;Job.Generation:=FGeneration;
      Job.Profiles:=Profiles;Job.RootRadius:=RootRadius;
      if Job.Source.RootRetryAt>NowTicks then Job.RootRadius:=0;
      if DistanceSq(Job.Source.Box,Centre)>Sqr(TargetRadius+8) then begin
        Job.Source.Pending:=False;FJobs.Delete(I);Job.Free;
      end;
    end;
  finally FLock.Release end;
  for I:=0 to FSources.Count-1 do begin
    S:=TGrassSource(FSources[I]);
    { Promotion only swaps handles/metadata. No new generation or upload at a cut. }
    if S.Future.Valid and CompareMem(@S.Future.Profiles,@Profiles,SizeOf(Profiles))and
      (Sqrt(Sqr(S.Future.LastX-Centre.X)+Sqr(S.Future.LastZ-Centre.Z))+TargetRadius<=S.Future.CacheRadius+1)and
      (not S.Valid or(Sqrt(Sqr(S.LastX-Centre.X)+Sqr(S.LastZ-Centre.Z))+TargetRadius>S.CacheRadius))then begin
      S.Swap(S.Future);CountCameraPrefetch(cpGrass,0,0,1);
    end;
    if S.Follow.Valid and CompareMem(@S.Follow.Profiles,@Profiles,SizeOf(Profiles))and
      (Sqrt(Sqr(S.Follow.LastX-Centre.X)+Sqr(S.Follow.LastZ-Centre.Z))+TargetRadius<=S.Follow.CacheRadius+1)and
      (not S.Valid or(Sqrt(Sqr(S.LastX-Centre.X)+Sqr(S.LastZ-Centre.Z))+TargetRadius>S.CacheRadius))then begin
      S.Swap(S.Follow);CountCameraPrefetch(cpGrass,0,0,1);
    end;
    if not FHaveFuture and not S.FuturePending then S.Future.FreeGPU;
    if not FHaveFuture and not S.FollowPending then S.Follow.FreeGPU;
    if DistanceSq(S.Box,Centre)>Sqr(TargetRadius+8)then begin if not S.Pending then begin S.FreeGPU;S.Valid:=False;end;Continue;end;
    if S.Pending then Continue;
    ReuseGrass:=S.Valid and (not S.WinterOnly or (Planting=tbSnow)) and
       (S.CacheRadius>=TargetRadius) and CompareMem(@S.Profiles,@Profiles,SizeOf(Profiles)) and
       (Sqrt(Sqr(S.LastX-Centre.X)+Sqr(S.LastZ-Centre.Z))<S.CacheRadius-TargetRadius+VegetationDetail.GrassRefreshStep) and
       not(VegetationAcceptedRoots and(RootRadius>0)and(S.RootRetryAt<>0)and(S.RootRetryAt<=NowTicks));
    if ReuseGrass and ((Planting=tbNone) or S.GardenReady) then Continue;
    Job:=TGrassJob.Create;Job.Source:=S;InterlockedIncrement(S.References);Job.CameraX:=Centre.X;Job.CameraZ:=Centre.Z;S.Pending:=True;
    Job.Radius:=TargetRadius;Job.Generation:=FGeneration;
    Job.Planting:=Planting;
    if ReuseGrass then begin
      { The rider enabled Trip. Preserve the active grass VBO and its
        accepted blades. Only fill the missing planting locations. }
      Job.Planting:=tbFlowersOnly;
      Job.CameraX:=S.LastX;Job.CameraZ:=S.LastZ;Job.Radius:=S.CacheRadius;
    end;
    Job.Profiles:=Profiles;Job.RootRadius:=RootRadius;
    if S.RootRetryAt>NowTicks then Job.RootRadius:=0;
    FLock.Acquire;try FJobs.Add(Job);finally FLock.Release;end;RTLEventSetEvent(FEvent);
  end;
end;
procedure UploadGrassPatchTable(const Table:TGrassPatches;Rows:Integer);
const States:array[0..3]of GLenum=(GL_UNPACK_ALIGNMENT,GL_UNPACK_ROW_LENGTH,
  GL_UNPACK_SKIP_PIXELS,GL_UNPACK_SKIP_ROWS);
var I:Integer;OldPBO:GLint;Old:array[0..3]of GLint;
    {$ifndef OpenGLES}OldSwap:GLint;{$endif}
begin
  { This pointer refers to CPU memory. A caller's PBO or pixel-store row/skip
    state must not reinterpret it as an offset or read outside the table. }
  glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING,@OldPBO);
  for I:=0 to High(States)do glGetIntegerv(States[I],@Old[I]);
  {$ifndef OpenGLES}glGetIntegerv(GL_UNPACK_SWAP_BYTES,@OldSwap);{$endif}
  try
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,0);
    glPixelStorei(GL_UNPACK_ALIGNMENT,1);
    for I:=1 to High(States)do glPixelStorei(States[I],0);
    {$ifndef OpenGLES}glPixelStorei(GL_UNPACK_SWAP_BYTES,GL_FALSE);{$endif}
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA32F,1024,Rows,0,GL_RGBA,GL_FLOAT,@Table[0]);
  finally
    for I:=0 to High(States)do glPixelStorei(States[I],Old[I]);
    {$ifndef OpenGLES}glPixelStorei(GL_UNPACK_SWAP_BYTES,OldSwap);{$endif}
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,OldPBO);
  end;
end;
procedure UploadGrassAccepted(S:TGrassRegion;R:TGrassResult);
var Table:TGrassPatches;NewTexture:GLuint;TableRows,I:Integer;
    MaxSize:GLint;ErrorCode:GLenum;RootBytes:Int64;DelayMS:QWord;
  procedure CheckUpload(const Operation:string);
  var Code:GLenum;
  begin
    Code:=glGetError();
    if Code<>GL_NO_ERROR then
      raise Exception.CreateFmt('Grass %s failed (GL $%x)',[Operation,Code]);
  end;
  procedure UploadRoots(var Buffer:GLuint;const Roots:GrassRoots.TGrassRoots);
  begin
    if Length(Roots)=0 then begin if Buffer<>0 then AccDeleteBuffers(1,@Buffer);Buffer:=0;Exit end;
    if Buffer=0 then AccGenBuffers(1,@Buffer);
    CheckUpload('root buffer creation');
    if Buffer=0 then raise Exception.Create('Grass root buffer name is zero');
    glBindBuffer(GL_ARRAY_BUFFER,Buffer);
    glBufferData(GL_ARRAY_BUFFER,Length(Roots)*SizeOf(TGrassRoot),@Roots[0],GL_STREAM_DRAW);
    CheckUpload('root buffer upload');
  end;
begin
  if not R.RootsRequested then begin S.FreeAcceptedGPU;Exit end;
  NewTexture:=0;
  try
    try
      { Clear inherited errors only for an actual upload, with a hard bound
        even when a context has failed. Never poll GL on idle frames. }
      ErrorCode:=GL_NO_ERROR;
      for I:=0 to 15 do begin ErrorCode:=glGetError();if ErrorCode=GL_NO_ERROR then Break end;
      if ErrorCode<>GL_NO_ERROR then raise Exception.Create('Grass upload GL error state did not clear');
      RootBytes:=Int64(Length(R.Roots)+Length(R.Heads))*SizeOf(TGrassRoot);
      if RootBytes=0 then S.FreeAcceptedGPU else begin
        TableRows:=(Length(R.RootPatches)+255)div 256;
        glGetIntegerv(GL_MAX_TEXTURE_SIZE,@MaxSize);CheckUpload('table capability query');
        if(MaxSize<1024)or(TableRows>MaxSize)or(TableRows<1)then
          raise Exception.Create('Grass patch table exceeds texture size limit');
        UploadRoots(S.RootBuffer,R.Roots);UploadRoots(S.HeadBuffer,R.Heads);
        SetLength(Table,TableRows*256);
        System.Move(R.RootPatches[0],Table[0],Length(R.RootPatches)*SizeOf(TGrassPatch));
        glGenTextures(1,@NewTexture);CheckUpload('table texture creation');
        if NewTexture=0 then raise Exception.Create('Grass table texture name is zero');
        glActiveTexture(GL_TEXTURE2);glBindTexture(GL_TEXTURE_2D,NewTexture);
        UploadGrassPatchTable(Table,TableRows);CheckUpload('table upload');
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
        CheckUpload('table texture parameters');
        { Only a complete root/head/table tuple can select DrawAccepted. GL
          retains old storage still referenced by previously queued draws. }
        if S.PatchTexture<>0 then glDeleteTextures(1,@S.PatchTexture);
        S.PatchTexture:=NewTexture;NewTexture:=0;
        S.RootPatchCount:=Length(R.RootPatches);
        S.RootBytes:=RootBytes+Int64(TableRows)*1024*16;
        Inc(VegetationRootUploads);Inc(VegetationRootUploadBytes,S.RootBytes);
      end;
      S.RootRetryAt:=0;S.RootUploadAttempts:=0;
    finally
      if NewTexture<>0 then glDeleteTextures(1,@NewTexture);
      glActiveTexture(GL_TEXTURE0);
    end;
  except on E:Exception do begin
    { Patch planes already reside in the original VBO. Keep drawing those
      while this optional acceleration is unavailable, without lost grass. }
    S.FreeAcceptedGPU;
    S.RootUploadAttempts:=Min(7,S.RootUploadAttempts+1);
    DelayMS:=Min(30000,500 shl(S.RootUploadAttempts-1));
    S.RootRetryAt:=GetTickCount64+DelayMS;
    WritelnLog('Grass',E.Message+'; accepted roots retry in '+IntToStr(DelayMS)+' ms');
  end;end;
end;
procedure TGrassRenderer.Drain;
var J,Processed,PreviousRadius:Integer;R:TGrassResult;S:TGrassRegion;Source:TGrassSource;Started:QWord;Bytes:NativeInt;
begin
  if FLastDrainFrame=TFramesPerSecond.RenderFrameId then Exit;
  FLastDrainFrame:=TFramesPerSecond.RenderFrameId;
  Started:=GetTickCount64;Processed:=0;
  { A batch completed by the CPU worker must not become an unbounded burst
    of GL allocations. Leave the rest queued for subsequent frames. }
  while (Processed<VegetationDetail.GrassUploadCount) and
    ((Processed=0) or (GetTickCount64-Started<QWord(VegetationDetail.GrassUploadMS))) do begin
    R:=nil;
    FLock.Acquire;
    try
      if FResults.Count>0 then begin R:=TGrassResult(FResults[0]);FResults.Delete(0);end;
    finally FLock.Release;end;
    if R=nil then Break;
    Inc(Processed);
    try
      for J:=0 to FSources.Count-1 do begin
        Source:=TGrassSource(FSources[J]);if Source.Id<>R.Id then Continue;
        if R.Future then begin
          if R.Follow then begin S:=Source.Follow;Source.FollowPending:=False end
          else begin S:=Source.Future;Source.FuturePending:=False end;
        end
        else begin S:=Source;Source.Pending:=False end;
        if R.Generation<>FGeneration then Break;
        if not R.Future and S.Valid and
          (Sqrt(Sqr(R.CameraX-FLiveCenter.X)+Sqr(R.CameraZ-FLiveCenter.Z))>R.Radius-VegetationDetail.Grass.ViewEnd)then Break;
        if R.Error<>'' then begin
          FError:=R.Error;WritelnLog('Grass',R.Error);S.Valid:=True;
          S.LastX:=R.CameraX;S.LastZ:=R.CameraZ;Break;
        end;
        if R.Planting=tbFlowersOnly then begin
          if S.Valid and (R.CameraX=S.LastX) and (R.CameraZ=S.LastZ) and (R.Radius=S.CacheRadius) then begin
            S.Sites:=R.Sites;S.GardenReady:=True;
          end;
          Break;
        end;
        S.Cells:=R.Cells;S.PatchCount:=Length(R.Patches);S.Valid:=True;
        PreviousRadius:=S.CacheRadius;
        S.CacheRadius:=R.Radius;
        S.VisitedTriangles:=R.VisitedTriangles;S.IndexBytes:=R.IndexBytes;
        S.Profiles:=R.Profiles;S.RootCandidates:=R.RootCandidates;S.RootRejected:=R.RootRejected;
        S.LastX:=R.CameraX;S.LastZ:=R.CameraZ;
        if S.PatchCount=0 then S.FreeGPU else begin
          Bytes:=NativeInt(S.PatchCount)*SizeOf(TGrassPatch);
          if S.Buffer=0 then AccGenBuffers(1,@S.Buffer);
          { Preserve capacity while riding, but return memory when a lower
            quality radius makes the payload at least 25% smaller. }
          if (R.Radius<PreviousRadius) and (Int64(Bytes)*4<Int64(S.BufferCapacity)*3) then
            S.BufferCapacity:=(Bytes+4095) and not NativeInt(4095)
          else S.BufferCapacity:=Max(S.BufferCapacity,(Bytes+4095) and not NativeInt(4095));
          glBindBuffer(GL_ARRAY_BUFFER,S.Buffer);
          { Orphan storage so an older draw can finish without a CPU wait;
            retain the buffer object and capacity instead of delete/gen. }
          glBufferData(GL_ARRAY_BUFFER,S.BufferCapacity,nil,GL_STREAM_DRAW);
          glBufferSubData(GL_ARRAY_BUFFER,0,Bytes,@R.Patches[0]);
          UploadGrassAccepted(S,R);
          glBindBuffer(GL_ARRAY_BUFFER,0);
        end;
        S.Sites:=R.Sites;S.GardenReady:=R.Planting<>tbNone;S.WinterOnly:=R.Planting=tbSnow;
        S.Valid:=True;
        if R.Future then CountCameraPrefetch(cpGrass,0,1,0);
        Break;
      end;
    finally R.Free;end;
  end;
end;
procedure TGrassRenderer.RemoveTile(ACenterX,ACenterZ:Single);
var I:Integer;S:TGrassSource;
begin
  for I:=FSources.Count-1 downto 0 do begin S:=TGrassSource(FSources[I]);if(Abs(S.CenterX-ACenterX)<0.5)and(Abs(S.CenterZ-ACenterZ)<0.5)then begin S.FreeGPU;S.Future.FreeGPU;S.Follow.FreeGPU;FSources.Delete(I);S.Release;end;end;RebuildBox;
end;
procedure TGrassRenderer.ClearTiles;
var I:Integer;S:TGrassSource;
begin
  InterlockedIncrement(FGeneration);FMotion.Reset;FPrefetchOffset:=TVector3.Zero;
  FLastPrepareFrame:=-1;
  for I:=0 to FSources.Count-1 do begin S:=TGrassSource(FSources[I]);S.FreeGPU;S.Future.FreeGPU;S.Follow.FreeGPU;S.Release;end;FSources.Clear;FBox:=TBox3D.Empty;
  FLock.Acquire;try
    for I:=0 to FJobs.Count-1 do TObject(FJobs[I]).Free;FJobs.Clear;
    for I:=0 to FResults.Count-1 do TObject(FResults[I]).Free;FResults.Clear;
  finally FLock.Release;end;
end;
class procedure TGrassRenderer.CleanupSharedGL;
begin { All resources are owned by renderer instances. }end;
function TGrassRenderer.MemoryBytesGPU:Int64;
var I:Integer;
begin Result:=0;for I:=0 to FSources.Count-1 do begin
  Inc(Result,Int64(TGrassSource(FSources[I]).BufferCapacity)+TGrassSource(FSources[I]).RootBytes);
  Inc(Result,Int64(TGrassSource(FSources[I]).Future.BufferCapacity)+TGrassSource(FSources[I]).Future.RootBytes);
  Inc(Result,Int64(TGrassSource(FSources[I]).Follow.BufferCapacity)+TGrassSource(FSources[I]).Follow.RootBytes);
end;if FGarden<>nil then Inc(Result,FGarden.MemoryBytes);
  if FRenderer<>nil then Inc(Result,GRASS_BAKE_SIZE*GRASS_BAKE_SIZE*GRASS_ATLAS_LAYERS*4*4 div 3);end;
function TGrassRenderer.PatchCount:Integer;
var I:Integer;
begin
  Result:=0;
  for I:=0 to FSources.Count-1 do Inc(Result,TGrassSource(FSources[I]).PatchCount);
end;

function TGrassRenderer.DiagString:string;
var I,N,T,Visited:Integer;Submitted,IndexBytes,RootsBytes,RootPatches,RootTableBytes:Int64;Candidates,Rejected:QWord;
begin N:=PatchCount;T:=0;Visited:=0;IndexBytes:=0;for I:=0 to FSources.Count-1 do begin Inc(T,Length(TGrassSource(FSources[I]).Triangles));Inc(Visited,TGrassSource(FSources[I]).VisitedTriangles);Inc(IndexBytes,TGrassSource(FSources[I]).IndexBytes);end;
  RootsBytes:=0;RootPatches:=0;RootTableBytes:=0;Candidates:=0;Rejected:=0;
  for I:=0 to FSources.Count-1 do begin
    Inc(RootsBytes,TGrassSource(FSources[I]).RootBytes);
    Inc(RootPatches,TGrassSource(FSources[I]).RootPatchCount);
    Inc(RootTableBytes,((Int64(TGrassSource(FSources[I]).RootPatchCount)+255)div 256)*16384);
    Inc(Candidates,TGrassSource(FSources[I]).RootCandidates);Inc(Rejected,TGrassSource(FSources[I]).RootRejected);
  end;
  Submitted:=0;if (FRenderer<>nil) and (FDrawCalls>0) then Submitted:=FRenderer.Triangles;
  Result:=Format('surfaces=%d triangles=%d patches=%d GPU=%.2f MiB drawn=%d calls=%d submitted_triangles=%d blades-to=%.0fm cache-radius=%.0fm indexed_triangles=%d index=%.2f MiB prefetch_m=%.1f motion_mps=%.1f prepare_frames=%d prepare_skipped=%d roots_bytes=%d root_patches=%d root_table_bytes=%d root_candidates=%d root_rejected=%d root_uploads=%d root_upload_bytes=%d profile_uploads=%d profile_hits=%d error=%s',[FSources.Count,T,N,MemoryBytesGPU/1048576,FDrawn,FDrawCalls,Submitted,VegetationDetail.Grass.BladeEnd,VegetationDetail.GrassCacheRadius,Visited,IndexBytes/1048576,FPrefetchOffset.Length,FMotion.Speed,FPrepareFrames,FPrepareSkipped,RootsBytes,RootPatches,RootTableBytes,Candidates,Rejected,VegetationRootUploads,VegetationRootUploadBytes,VegetationGrassProfileUploads,VegetationGrassProfileHits,FError]);end;
function TGrassRenderer.OverlapReport:string;
begin Result:='grass: global 1m cells, roots clipped to source triangles';end;
procedure TGrassRenderer.LocalRender(const Params:TRenderParams);
begin
  FDrawn:=0;FDrawCalls:=0;FDrawRunCount:=0;
  if RtxReflectionCaptureActive or not CheckVisible or not RenderGrassActive then Exit;
  if (WorldSnowCover>=0.95) and not TripGardenActive(PtrUInt(Params.RenderingCamera.Camera)) then Exit;
  if Params.RenderingCamera.Target in [rtShadowMap,rtVarianceShadowMap] then Exit;
  { LocalRender collects the world's shapes; their ground pixels do not exist
    yet. Draw at the start of the blending stage, after all opaque geometry
    but before water/shadow catchers. The canopy can then blend with actual
    soil rather than the background. Live blades share the soil depth. }
  FRenderView:=Params.RenderingCamera.Matrix;
  FRenderCameraId:=PtrUInt(Params.RenderingCamera.Camera);
  Params.AddRenderEvent(@RenderAfterOpaque);
end;

procedure TGrassRenderer.EnsureRenderer;
var Dir:string;
begin
  if not FContextHooked then begin ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);FContextHooked:=True end;
  if FRenderer<>nil then Exit;
  FRenderer:=TGrassPatchRenderer.Create;
  try
    Dir:=URIToFilenameSafe('castle-data:/procedural-trees/');
    FRenderer.Initialize(Dir+'shaders',GroundRiderShadowGLSL);
    FShadowBinding:=TGroundShadowGLBinding.Create(FRenderer.ProgramHandle);
    FGarden:=TTripGarden.Create;
    FRenderer.LoadProfiles(Dir+'grass-atlases/profiles.json');FRenderer.LoadAtlas(Dir+'grass-atlases');
  except FreeAndNil(FGarden);FreeAndNil(FShadowBinding);FreeAndNil(FRenderer);raise end;
end;

procedure TGrassRenderer.PreparePrograms;
begin
  EnsureRenderer;
end;

function TGrassRenderer.PrepareFutureView(const Request:TCameraPrefetchRequest;out FollowReady:Boolean):Boolean;
var Profiles:TGrassProfiles;
  function PrepareCorridor(const R:TCameraPrefetchRequest;IsFollow:Boolean):Boolean;
  var I,TargetRadius:Integer;S:TGrassSource;Job:TGrassJob;P,Lo,Hi,Centre:TVector3;
    Spread,RootRadius:Single;
  function Covers(R:TGrassRegion):Boolean;
  begin
    Result:=R.Valid and (not R.WinterOnly or (WorldSnowCover>=0.95)) and
      (R.GardenReady or not TripGardenActive(Request.Owner)) and
      CompareMem(@R.Profiles,@Profiles,SizeOf(Profiles))and
      (Sqrt(Sqr(R.LastX-Centre.X)+Sqr(R.LastZ-Centre.Z))+VegetationDetail.Grass.ViewEnd+Spread+8<=R.CacheRadius);
  end;
begin
  Result:=True;
  Lo:=Vector3(MaxSingle,0,MaxSingle);Hi:=Vector3(-MaxSingle,0,-MaxSingle);
  for I:=0 to High(R.Views)do begin
    P:=WorldInverseTransform.MultPoint(R.Views[I].Position);
    Lo.X:=Min(Lo.X,P.X);Lo.Z:=Min(Lo.Z,P.Z);Hi.X:=Max(Hi.X,P.X);Hi.Z:=Max(Hi.Z,P.Z);
  end;
  Centre:=(Lo+Hi)*0.5;
  { Stable metre-grid centre and a safety margin absorb small forecast changes. }
  Centre.X:=Round(Centre.X/8)*8;Centre.Z:=Round(Centre.Z/8)*8;
  Spread:=0;
  for I:=0 to High(R.Views)do begin
    P:=WorldInverseTransform.MultPoint(R.Views[I].Position);P.Y:=0;
    Spread:=Max(Spread,(P-Centre).Length);
  end;
  TargetRadius:=Ceil(VegetationDetail.GrassCacheRadius+Spread+16);
  RootRadius:=Min(TargetRadius,VegetationDetail.Grass.BladeEnd+Spread+VegetationDetail.GrassRefreshStep+CELL*2+16);
  for I:=0 to FSources.Count-1 do begin
    S:=TGrassSource(FSources[I]);
    if DistanceSq(S.Box,Centre)>Sqr(TargetRadius+8)then Continue;
    Inc(FFutureWanted);
    if Covers(S)or Covers(S.Future)or Covers(S.Follow)then begin Inc(FFutureReady);Continue end;
    Result:=False;
    if(IsFollow and S.FollowPending)or(not IsFollow and S.FuturePending)then Continue;
    Job:=TGrassJob.Create;Job.Source:=S;InterlockedIncrement(S.References);
    Job.CameraX:=Centre.X;Job.CameraZ:=Centre.Z;Job.Radius:=TargetRadius;
    Job.RootRadius:=RootRadius;Job.Profiles:=Profiles;Job.Generation:=FGeneration;Job.Future:=True;Job.Follow:=IsFollow;
    Job.Planting:=TripBuildForView(Request.Owner);
    if IsFollow then S.FollowPending:=True else S.FuturePending:=True;
    FLock.Acquire;
    try
      { At most one region per corridor and source; old jobs remain useful and
        are never restarted just because the rider swayed a few centimetres. }
      FJobs.Add(Job);
    finally FLock.Release end;
    CountCameraPrefetch(cpGrass,1,0,0);RTLEventSetEvent(FEvent);
  end;
  end;
begin
  Result:=True;FollowReady:=Request.HasFollow;
  FFutureWanted:=0;FFutureReady:=0;
  if not ExistsInRoot or not RenderGrassActive or ((WorldSnowCover>=0.95) and not TripGardenActive(Request.Owner)) or(World=nil)or
    (PtrUInt(World.MainCamera)<>Request.Owner)or(FSources.Count=0)then Exit;
  FHaveFuture:=True;FFuture:=Request;
  EnsureRenderer;Profiles:=FRenderer.Profiles;
  { Two small reusable regions, not a huge circle bridging unrelated shots. }
  if Request.HasFollow then FollowReady:=PrepareCorridor(CameraPrefetchCorridor(Request,True),True);
  Result:=PrepareCorridor(CameraPrefetchCorridor(Request,False),False);
  Drain;
  if FError<>'' then begin Result:=False;FollowReady:=False end;
end;

procedure TGrassRenderer.RenderAfterOpaque(const Transformation:TTransformation;
  const PassParams:TRenderOnePassParams);
type TDrawRun=record
    First,Count,Kind,Signature:Integer;
    Depth,Distance:Single;
  end;
var Camera,WorldCamera,Sun,HalfSize,ViewCenter:TVector3;Projection,View,Model,ViewModel:TMatrix4;P,V,M:TTreeMat4;Frustum:TFrustum;
    PrepareFrame,RootsMatch:Boolean;
    I,C:Integer;S:TGrassSource;B:TBox3D;D,BladeDistance,NearestDepth:Single;Dir:string;WasCull,WasBlend,WasDepth,OldMask:GLboolean;
    OldProgram,OldVAO,OldBuffer,OldActive,OldTexture,OldShadowTexture,OldPatchTexture,OldDepthFunc:GLint;
    NearRun,FarRun:TDrawRun;
    CurrentProfiles:TGrassProfiles;
  procedure Flush(var Run:TDrawRun;Distant:Boolean);
  begin
    if Run.Count=0 then Exit;
    if FDrawRunCount=Length(FDrawRuns) then SetLength(FDrawRuns,Max(64,FDrawRunCount*2));
    FDrawRuns[FDrawRunCount]:=Default(TGrassDrawRun);
    with FDrawRuns[FDrawRunCount] do begin
      Accepted:=False;
      Buffer:=S.Buffer;First:=Run.First;Count:=Run.Count;Kind:=Run.Kind;
      Depth:=Run.Depth;Distance:=Run.Distance;Order:=FDrawRunCount;
    end;
    FDrawRuns[FDrawRunCount].Distant:=Distant;Inc(FDrawRunCount);Run.Count:=0;
  end;
  function RunKey(Index:Integer):Int64;
  begin Result:=Int64(Floor(Max(0,FDrawRuns[Index].Distance)/16))*$100000000+Cardinal(FDrawRuns[Index].Order);end;
  procedure SortRuns(L,R:Integer);
  var A,B:Integer;Pivot:Int64;Swap:TGrassDrawRun;
  begin
    A:=L;B:=R;Pivot:=RunKey((L+R)div 2);
    repeat
      while RunKey(A)<Pivot do Inc(A);while RunKey(B)>Pivot do Dec(B);
      if A<=B then begin Swap:=FDrawRuns[A];FDrawRuns[A]:=FDrawRuns[B];FDrawRuns[B]:=Swap;Inc(A);Dec(B) end;
    until A>B;
    if L<B then SortRuns(L,B);if A<R then SortRuns(A,R);
  end;
  procedure MergeAccepted;
  var Src,Dst:Integer;A,B:^TGrassDrawRun;
  begin
    Dst:=-1;
    for Src:=0 to FDrawRunCount-1 do begin
      B:=@FDrawRuns[Src];
      if B^.Accepted and (Dst>=0) then begin
        A:=@FDrawRuns[Dst];
        if A^.Accepted and (A^.Signature=B^.Signature) and (A^.Kind=B^.Kind) and
           (A^.PatchTexture=B^.PatchTexture) and (A^.RootBuffer=B^.RootBuffer) and
           (A^.HeadBuffer=B^.HeadBuffer) and
           ((A^.RootCount=0) or (B^.RootCount=0) or (A^.RootFirst+A^.RootCount=B^.RootFirst)) and
           ((A^.HeadCount=0) or (B^.HeadCount=0) or (A^.HeadFirst+A^.HeadCount=B^.HeadFirst)) then begin
          if A^.RootCount=0 then A^.RootFirst:=B^.RootFirst;
          if A^.HeadCount=0 then A^.HeadFirst:=B^.HeadFirst;
          Inc(A^.RootCount,B^.RootCount);Inc(A^.HeadCount,B^.HeadCount);
          A^.StableCount:=A^.RootCount;A^.WeedCount:=A^.HeadCount;
          Continue;
        end;
      end;
      Inc(Dst);
      if Src<>Dst then FDrawRuns[Dst]:=B^;
    end;
    FDrawRunCount:=Dst+1;
  end;
  procedure Queue(var Run:TDrawRun;Distant:Boolean;Depth,Distance:Single);
  var Signature:Integer;
  begin
    Signature:=FRenderer.DrawSignature(Distant,S.Cells[C].Kind,Depth,Distance);
    if Signature<0 then Exit;
    if not Distant and VegetationAcceptedRoots and RootsMatch and
      S.Cells[C].RootReady and(S.PatchTexture<>0)then begin
      Flush(Run,Distant);
      if FDrawRunCount=Length(FDrawRuns)then SetLength(FDrawRuns,Max(64,FDrawRunCount*2));
      FDrawRuns[FDrawRunCount]:=Default(TGrassDrawRun);
      with FDrawRuns[FDrawRunCount] do begin
        Accepted:=True;Order:=FDrawRunCount;Kind:=S.Cells[C].Kind;
        PatchTexture:=S.PatchTexture;RootBuffer:=S.RootBuffer;HeadBuffer:=S.HeadBuffer;
        RootFirst:=S.Cells[C].RootFirst;RootCount:=S.Cells[C].RootCount;StableCount:=S.Cells[C].StableCount;
        HeadFirst:=S.Cells[C].HeadFirst;HeadCount:=S.Cells[C].HeadCount;
        WeedCount:=S.Cells[C].WeedCount;
      end;
      FDrawRuns[FDrawRunCount].Signature:=Signature;
      with FDrawRuns[FDrawRunCount] do begin
        if (Signature div 15) mod 2<>0 then RootCount:=StableCount;
        if Signature mod 5=1 then begin RootCount:=0;HeadCount:=WeedCount end;
      end;
      FDrawRuns[FDrawRunCount].Depth:=Depth;FDrawRuns[FDrawRunCount].Distance:=Distance;
      Inc(FDrawRunCount);Exit;
    end;
    { Only contiguous instance ranges with identical geometry/LOD may share
      a draw. Keep the fine culling cells and their original roots. }
    if (Run.Count>0) and (Run.Signature=Signature) and
       (Run.First+Run.Count=S.Cells[C].First) then begin
      Inc(Run.Count,S.Cells[C].Count);
      Run.Depth:=Min(Run.Depth,Depth);Run.Distance:=Min(Run.Distance,Distance);
    end else begin
      Flush(Run,Distant);
      Run.First:=S.Cells[C].First;Run.Count:=S.Cells[C].Count;
      Run.Kind:=S.Cells[C].Kind;Run.Signature:=Signature;
      Run.Depth:=Depth;Run.Distance:=Distance;
    end;
  end;
begin
  { Custom events also run in the opaque, stencil receiver and depth-only
    passes. Grass has its own lighting/shadow binding: render it once. }
  if not PassParams.UsingBlending or
     not(False in PassParams.FilterShadowVolumesReceivers) or
     PassParams.OnlyDepth or PassParams.OnlyShadowCatchers then Exit;
  FDrawn:=0;FDrawCalls:=0;FDrawRunCount:=0;
  View:=FRenderView;WorldCamera:=CameraWorldPosFromView(View);
  Camera:=WorldInverseTransform.MultPoint(WorldCamera);
  PrepareFrame:=FLastPrepareFrame<>TFramesPerSecond.RenderFrameId;
  if PrepareFrame then begin
    { Cache slabs and RTX depth may render this object several times. Keep
      one upload budget per displayed frame and identical buffers in every
      pass; completed worker results wait for the next frame. }
    WindObserveCamera(WorldCamera,FRenderCameraId);
    FMotion.Observe(Camera,
      WorldInverseTransform.MultDirection(Vector3(-View.Data[0,2],-View.Data[1,2],-View.Data[2,2])),
      GetTickCount64,FRenderCameraId);
    Schedule(Camera);
  end else Inc(FPrepareSkipped);
  if FSources.Count=0 then Exit;
  {$ifndef OpenGLES}if (FRenderer=nil) and not Load_GL_version_3_3_CORE then Exit;{$endif}
  if not FContextHooked then begin ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);FContextHooked:=True;end;
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_VERTEX_ARRAY_BINDING,@OldVAO);
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);glGetIntegerv(GL_ACTIVE_TEXTURE,@OldActive);
  glActiveTexture(GL_TEXTURE1);glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldShadowTexture);
  glActiveTexture(GL_TEXTURE2);glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldPatchTexture);
  glActiveTexture(GL_TEXTURE0);glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY,@OldTexture);
  glGetIntegerv(GL_DEPTH_FUNC,@OldDepthFunc);glGetBooleanv(GL_DEPTH_WRITEMASK,@OldMask);
  WasCull:=glIsEnabled(GL_CULL_FACE);WasBlend:=glIsEnabled(GL_BLEND);WasDepth:=glIsEnabled(GL_DEPTH_TEST);
  try
  EnsureRenderer;
  if PrepareFrame then begin
    Drain;FLastPrepareFrame:=TFramesPerSecond.RenderFrameId;Inc(FPrepareFrames);
  end;
  FRenderer.LodSettings:=VegetationDetail.Grass;
  FCullDistance:=VegetationDetail.Grass.ViewEnd;
  Projection:=RenderContext.ProjectionMatrix;Model:=WorldTransform;Frustum.Init(Projection*View*Model);
  ViewModel:=View*Model;FRenderer.AdaptiveDetail:=GrassBladeLodActive;
  System.Move(Projection,P,SizeOf(P));System.Move(View,V,SizeOf(V));System.Move(Model,M,SizeOf(M));Sun:=SunDirection;if FSun.Length>0.001 then Sun:=FSun;
  if TripGardenActive(FRenderCameraId) then begin
    FGarden.BeginView(Camera,Frustum,FCullDistance);
    for I:=0 to FSources.Count-1 do begin
      S:=TGrassSource(FSources[I]);
      if S.Valid and S.GardenReady then FGarden.Collect(S.Sites);
    end;
    FGarden.Draw(Projection*ViewModel,WorldInverseTransform,Sun,WorldSnowCover);
  end;
  if WorldSnowCover>=0.95 then Exit;
  FRenderer.BeginFrame(P,V,M,Vec(Camera.X,Camera.Y,Camera.Z),Vec(Sun.X,Sun.Y,Sun.Z),VegetationWindNow,VegetationWindBaseSpeed/3);
  FRenderer.SetSeason(WorldSeasonPhase);
  if (GrassContactFrame.Camera=FRenderCameraId) and (GrassContactFrame.Count>0) then
    FRenderer.SetGroundContacts(GrassContactFrame.Count,@GrassContactFrame.Rows[0]);
  FShadowBinding.Bind(1);glActiveTexture(GL_TEXTURE0);
  CurrentProfiles:=FRenderer.Profiles;
    for I:=0 to FSources.Count-1 do begin
      S:=TGrassSource(FSources[I]);if S.Buffer=0 then Continue;if not Frustum.Box3DCollisionPossibleSimple(S.Box)then Continue;
      RootsMatch:=CompareMem(@S.Profiles,@CurrentProfiles,SizeOf(S.Profiles));
      NearRun:=Default(TDrawRun);FarRun:=Default(TDrawRun);
      for C:=0 to High(S.Cells)do begin
        if S.Cells[C].Count=0 then Continue;B:=S.Cells[C].Box;D:=DistanceSq(B,Camera);
        if(D>Sqr(FCullDistance))or not Frustum.Box3DCollisionPossibleSimple(B)then Continue;
        BladeDistance:=D;
        if GrassBladeLodActive then
          BladeDistance:=BladeDistance+Sqr(Max(0,Max(B.Data[0].Y-Camera.Y,Camera.Y-B.Data[1].Y)));
        if BladeDistance<Sqr(FRenderer.BladeDistance(S.Cells[C].Kind))then begin
          { Closest depth of the whole cell, including its height. Conservative
            at oblique views and for cameras inside/above the grass. }
          HalfSize:=(B.Data[1]-B.Data[0])*0.5;ViewCenter:=ViewModel.MultPoint((B.Data[1]+B.Data[0])*0.5);
          NearestDepth:=-ViewCenter.Z-Abs(ViewModel.Data[0,2])*HalfSize.X-
            Abs(ViewModel.Data[1,2])*HalfSize.Y-Abs(ViewModel.Data[2,2])*HalfSize.Z;
          Queue(NearRun,False,NearestDepth,Sqrt(BladeDistance));
        end;
        Queue(FarRun,True,Sqrt(D),Sqrt(BladeDistance));Inc(FDrawn,S.Cells[C].Count);
      end;
      Flush(NearRun,False);Flush(FarRun,True);
    end;
     { Sort already coalesced ranges, never split them into per-patch draws. }
     if VegetationDepthOrder and (FDrawRunCount>1) then SortRuns(0,FDrawRunCount-1);
     if VegetationAcceptedRoots and (FDrawRunCount>1) then MergeAccepted;
     { Draw the canopy carpet first: it must never cover the live blades.
       Each group still uses its original coalesced ranges and depth test.
       A fraction of a blade cannot supply a full depth sample to the
       fullscreen light and contact reconstruction. Keep the soil depth. }
     for I:=0 to FDrawRunCount-1 do with FDrawRuns[I] do if Distant then
       Inc(FDrawCalls,FRenderer.Draw(Buffer,First,Count,True,Kind,Depth,False,Distance));
     glDepthMask(GL_FALSE);
     for I:=FDrawRunCount-1 downto 0 do with FDrawRuns[I] do if not Distant then begin
       if Accepted then begin
         Inc(FDrawCalls,FRenderer.DrawAccepted(PatchTexture,RootBuffer,HeadBuffer,1024,RootFirst,RootCount,StableCount,HeadFirst,HeadCount,WeedCount,Kind,Depth,Distance));
       end else Inc(FDrawCalls,FRenderer.Draw(Buffer,First,Count,False,Kind,Depth,False,Distance));
     end;
  finally
    if FRenderer<>nil then FRenderer.EndFrame;
    glUseProgram(OldProgram);glBindVertexArray(OldVAO);glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);
    glActiveTexture(GL_TEXTURE1);glBindTexture(GL_TEXTURE_2D,OldShadowTexture);
    glActiveTexture(GL_TEXTURE2);glBindTexture(GL_TEXTURE_2D,OldPatchTexture);
    glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D_ARRAY,OldTexture);glActiveTexture(OldActive);
    glDepthFunc(OldDepthFunc);glDepthMask(OldMask);
    if WasCull<>0 then glEnable(GL_CULL_FACE)else glDisable(GL_CULL_FACE);
    if WasBlend<>0 then glEnable(GL_BLEND)else glDisable(GL_BLEND);
    if WasDepth<>0 then glEnable(GL_DEPTH_TEST)else glDisable(GL_DEPTH_TEST);
  end;
end;
initialization SunDirection:=DEFAULT_SUN_RAY_DIR;
end.

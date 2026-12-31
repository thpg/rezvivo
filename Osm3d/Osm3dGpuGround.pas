unit Osm3dGpuGround;
{$ifdef ANDROID}{$define OpenGLES}{$endif}

{$mode objfpc}{$H+}{$Q-}{$R-}

interface

uses CastleShaderPreparation, Osm3dWheelProfile, Classes, SysUtils, Math, CastleVectors, CastleUtils, CastleScene, CastleShapes,
  {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif}, X3DNodes, Generics.Collections, Osm3dGpuTimer, Osm3dStaticGeometry;

const
  GROUND_CONTACT_CURB=-2; { known solid curb, not an unknown atlas material }
type
  TGpuGroundMode = (ggCpu, ggCompare, ggGpu);
  TGroundUInts = array of Cardinal;
  TGroundFloats = array of Single;
  TGroundResult = record
    Height,Lowest:Single;
    Triangle,LowTriangle:Cardinal;
  end;
  { Numeric CSR index only: safe to construct/free on a tile worker. No X3D
    ownership, GL handles, or context-close callbacks. Adopted after handoff. }
  TPreparedGroundIndex = class
  public
    Bins:TGroundUInts;
    MinX,MinZ,InvX,InvZ:Single;
    VertexCount,TriangleCount,FirstCurb:Cardinal;
    BinCount:Integer;
    constructor Create(const Positions:array of TVector3;
      const Indices:array of LongInt;CurbStart:Cardinal);
    constructor CreateRaw(PositionData,IndexData:Pointer;
      PositionCount,IndexCount:Integer;CurbStart:Cardinal);
  end;
  TGpuGroundPart = class
  private
    { Worker-only view. Dynamic array references keep numeric streams alive
      without copying them or borrowing pointers into transient storage. }
    FPositions:TStaticVec3Array;
    FIndices:TStaticIndexArray;
    FMaterials:TStaticFloatArray;
    procedure UseIndex(Prepared:TPreparedGroundIndex);
  public
    Geometry: TIndexedFaceSetNode; { borrowed, owned by the assembled tile }
    SurfaceMaterial: TFloatVertexAttributeNode; { borrowed, resolved once }
    Shape: TShape;                { resolved on the render thread }
    Bins: TGroundUInts;           { CSR headers then triangle IDs; upload once }
    MinX, MinZ, InvX, InvZ: Single;
    VertexCount, TriangleCount, FirstCurb: Cardinal;
    BinCount: Integer;
    Buffer: GLuint;
    BufferBytes,UploadedBytes: Int64;
    FirstBufferMissFrame: QWord;
    procedure Build(const Geo:TIndexedFaceSetNode; CurbStart:Cardinal;
      Prepared:TPreparedGroundIndex=nil);
    function SampleTriangle(T:Cardinal;LX,LZ:Single;out Y:Single):Boolean;
    function TriangleMaterial(T:Cardinal):Integer;
    procedure CloseGpu;
    destructor Destroy; override;
  end;
  TGpuGroundTile = class
  private
    PrepareFrame:QWord;
    PrepareResult:Boolean;
  public
    Parts: specialize TObjectList<TGpuGroundPart>;
    Scene: TCastleScene; { borrowed }
    SceneReady:Boolean;
    constructor Create;
    destructor Destroy; override;
    { CPU samples only. Keep this view local to the preparation task. }
    procedure AddPrepared(Prepared:TPreparedGroundIndex;
      const Positions:TStaticVec3Array;const Indices:TStaticIndexArray;
      const Materials:TStaticFloatArray);
    procedure Add(const Geo:TIndexedFaceSetNode; CurbStart:Cardinal;
      Prepared:TPreparedGroundIndex=nil);
    { Worker-side access to the SAME indexed triangles, before any GL upload.
      Also used by the GPU failure fallback; no duplicate surface index. }
    procedure CollectWheelFaces(var Patch:TWheelPatch;const Local:TVector3;Curbs:Boolean);
    function SampleGeometry(LX,LZ,ReferenceY:Single; Curbs:Boolean; out Y:Single;
      MaterialId:PInteger=nil):Boolean;
    procedure CloseGpu;
  end;
  TGpuGroundPatch = class
  public
    Tile: TGpuGroundTile;
    X,Z,ReferenceY:Single;
    Curbs,Ready,Pending:Boolean;
    Used,ReadyFrame,LastFrame:QWord;
    Heights:TGroundFloats;
    Triangles:TGroundUInts;
  end;
  TGroundDemand = record
    Tile: TGpuGroundTile;
    LastFrame: QWord;
    X,Z: Integer;
    ReferenceY: Single;
    Samples,Frames: Byte;
    Curbs: Boolean;
  end;
  TGpuGroundJob = record
    Buffer:GLuint;
    Timer:TGpuTimestampPair;
    Fence:GLsync;
    Patch:TGpuGroundPatch;
  end;
  TOsmGpuGround = class
  private
    FTiles:specialize TList<TGpuGroundTile>;
    FPatches:specialize TObjectList<TGpuGroundPatch>;
    FJobs:array[0..2]of TGpuGroundJob;
    FDemand:array[0..511] of TGroundDemand;
    FDeferred:QWord;
    FReadback:array of TGroundResult;
    FProgram:GLuint;
    FUniforms:array[0..7]of GLint;
    FError,FStage:string;
    FClock,FFrame,FHits,FMisses,FSubmitted,FCompleted,FCompared,FRenderCalls:QWord;
    FErrorMax,FErrorSum,FRenderMs:Double;
    FGpuMs,FGpuMaxMs,FRenderTotalMs,FRenderMaxMs:Double;
    FOver2cm:QWord;
    FPreparedShapes:QWord;
    FBinBudget:Int64;
    FPrepareMs,FPrepareMaxMs:Double;
    FReadbackMs,FUnpackMs,FSelectionMs,FDispatchMs,FRestoreMs:Double;
    FEdges,FEdgeMisses:QWord;
    FFallbackCalls,FFallbackHits:QWord;
    FFallbackMs,FFallbackMaxMs:Double;
    function RepeatedContact(Tile:TGpuGroundTile; LX,LZ,ReferenceY:Single; Curbs:Boolean):Boolean;
    procedure ContextClose(Sender:TObject);
    procedure EnsureProgram;
    function PrepareTile(Tile:TGpuGroundTile;var PrepareBudget:Integer):Boolean;
    function SampleFallback(Tile:TGpuGroundTile; LX,LZ,ReferenceY:Single;
      Curbs:Boolean; out Y:Single):Boolean;
    function ResolveEdge(P:TGpuGroundPatch;X,Z:Integer;
      LX,LZ,ReferenceY:Single;out Y:Single):Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    procedure PrepareProgram;
    procedure AddTile(Tile:TGpuGroundTile; Scene:TCastleScene);
    procedure RemoveTile(Tile:TGpuGroundTile);
    function Sample(Tile:TGpuGroundTile; LX,LZ,ReferenceY:Single;
      Curbs:Boolean; out Y:Single;AllowFallback:Boolean=True):Boolean;
    procedure Compare(const CpuY,GpuY:Single);
    procedure Render;
    function Info:string;
  end;

var GpuGroundMode:TGpuGroundMode=ggGpu;
function GpuGroundModeName:string;

implementation

uses AppRuntimePaths, CastleApplicationProperties, CastleInternalRenderer, CastleLog, CastleTimeUtils,
  CastleRenderContext, CastleGLShaders, CastleComputeProgramCache;

const
  MaxBinN=512;
  PatchN=256;
  PatchSize=4.0;
  PatchStep=PatchSize/PatchN;
  MaxPatches=32;
  NoHeight=1.0e30;

constructor TPreparedGroundIndex.Create(const Positions:array of TVector3;
  const Indices:array of LongInt;CurbStart:Cardinal);
begin
  if (Length(Positions)=0)or(Length(Indices)=0)then
    raise Exception.Create('GPU ground: empty geometry');
  CreateRaw(@Positions[0],@Indices[0],Length(Positions),Length(Indices),CurbStart);
end;

constructor TPreparedGroundIndex.CreateRaw(PositionData,IndexData:Pointer;
  PositionCount,IndexCount:Integer;CurbStart:Cardinal);
var Positions:PVector3Array;Indices:PInt32Array;
    Counts,Cursor:TGroundUInts;
    I,J,K,X,Z,X0,X1,Z0,Z1,Count:Integer; A,B,C:TVector3;
    MaxX,MaxZ:Single;
  procedure Bounds(T:Integer);
  begin
    A:=Positions^[Indices^[T*4]];
    B:=Positions^[Indices^[T*4+1]];
    C:=Positions^[Indices^[T*4+2]];
    X0:=EnsureRange(Floor((Min(A.X,Min(B.X,C.X))-MinX)*InvX),0,BinCount-1);
    X1:=EnsureRange(Floor((Max(A.X,Max(B.X,C.X))-MinX)*InvX),0,BinCount-1);
    Z0:=EnsureRange(Floor((Min(A.Z,Min(B.Z,C.Z))-MinZ)*InvZ),0,BinCount-1);
    Z1:=EnsureRange(Floor((Max(A.Z,Max(B.Z,C.Z))-MinZ)*InvZ),0,BinCount-1);
  end;
begin
  inherited Create;
  Positions:=PVector3Array(PositionData);Indices:=PInt32Array(IndexData);
  FirstCurb:=CurbStart;VertexCount:=PositionCount;
  if (PositionCount<=0)or(IndexCount<0)or(IndexCount mod 4<>0)or
     (PositionData=nil)or((IndexCount>0)and(IndexData=nil))then
    raise Exception.Create('GPU ground: triangle layout');
  TriangleCount:=IndexCount div 4;
  { Bin size affects only candidate selection, never contact precision.
    Small mesh parts no longer allocate 2 MiB of empty headers each. }
  BinCount:=32;
  while (BinCount<MaxBinN) and (Int64(BinCount)*BinCount<Int64(TriangleCount)*2) do
    BinCount:=BinCount*2;
  A:=Positions^[0];MinX:=A.X;MaxX:=A.X;MinZ:=A.Z;MaxZ:=A.Z;
  for I:=1 to VertexCount-1 do begin
    A:=Positions^[I];MinX:=Min(MinX,A.X);MaxX:=Max(MaxX,A.X);
    MinZ:=Min(MinZ,A.Z);MaxZ:=Max(MaxZ,A.Z);
  end;
  InvX:=BinCount/Max(0.01,MaxX-MinX);InvZ:=BinCount/Max(0.01,MaxZ-MinZ);
  SetLength(Counts,BinCount*BinCount);
  for I:=0 to TriangleCount-1 do begin
    if Indices^[I*4+3]<>-1 then raise Exception.Create('GPU ground: non-triangle');
    for J:=0 to 2 do if (Indices^[I*4+J]<0) or
      (Cardinal(Indices^[I*4+J])>=VertexCount) then raise Exception.Create('GPU ground: invalid index');
    Bounds(I);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do Inc(Counts[Z*BinCount+X]);
  end;
  Count:=BinCount*BinCount*2;
  for I:=0 to High(Counts) do Inc(Count,Counts[I]);
  SetLength(Bins,Count);SetLength(Cursor,Length(Counts));K:=BinCount*BinCount*2;
  for I:=0 to High(Counts) do begin
    Bins[I*2]:=K;Bins[I*2+1]:=Counts[I];Cursor[I]:=K;Inc(K,Counts[I]);
  end;
  for I:=0 to TriangleCount-1 do begin
    Bounds(I);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
      K:=Z*BinCount+X;Bins[Cursor[K]]:=I;Inc(Cursor[K]);
    end;
  end;
end;

procedure TGpuGroundPart.UseIndex(Prepared:TPreparedGroundIndex);
begin
  FirstCurb:=Prepared.FirstCurb;
  VertexCount:=Prepared.VertexCount;TriangleCount:=Prepared.TriangleCount;
  Bins:=Prepared.Bins;MinX:=Prepared.MinX;MinZ:=Prepared.MinZ;
  InvX:=Prepared.InvX;InvZ:=Prepared.InvZ;BinCount:=Prepared.BinCount;
  BufferBytes:=Int64(Length(Bins))*4;
end;

procedure TGpuGroundPart.Build(const Geo:TIndexedFaceSetNode; CurbStart:Cardinal;
  Prepared:TPreparedGroundIndex);
var I:Integer;Coord:TCoordinateNode;Owned:TPreparedGroundIndex;
begin
  Geometry:=Geo;FirstCurb:=CurbStart;SurfaceMaterial:=nil;
  for I:=0 to Geo.FdAttrib.Count-1 do
    if (Geo.FdAttrib[I] is TFloatVertexAttributeNode) and
      (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField='materialId')then
      SurfaceMaterial:=TFloatVertexAttributeNode(Geo.FdAttrib[I]);
  if not(Geo.Coord is TCoordinateNode)then raise Exception.Create('GPU ground: coordinate type');
  Coord:=TCoordinateNode(Geo.Coord);Owned:=nil;
  try
    if Prepared=nil then begin
      Owned:=TPreparedGroundIndex.CreateRaw(Coord.FdPoint.Items.L,Geo.FdCoordIndex.Items.L,
        Coord.FdPoint.Count,Geo.FdCoordIndex.Count,CurbStart);
      Prepared:=Owned;
    end;
    if (Prepared.VertexCount<>Cardinal(Coord.FdPoint.Count))or
       (Int64(Prepared.TriangleCount)*4<>Geo.FdCoordIndex.Count)or
       (Prepared.FirstCurb<>CurbStart)then
      raise Exception.Create('GPU ground: prepared geometry mismatch');
    UseIndex(Prepared);
  finally Owned.Free end;
end;

function TGpuGroundPart.SampleTriangle(T:Cardinal;LX,LZ:Single;out Y:Single):Boolean;
var Coord:TCoordinateNode;A,B,C:TVector3;D,W0,W1,W2,Tol:Single;
begin
  Result:=False;Y:=0;
  if T>=TriangleCount then Exit;
  if Geometry=nil then begin
    A:=FPositions[FIndices[T*4]];
    B:=FPositions[FIndices[T*4+1]];
    C:=FPositions[FIndices[T*4+2]];
  end else begin
    Coord:=TCoordinateNode(Geometry.Coord);
    A:=Coord.FdPoint.Items[Geometry.FdCoordIndex.Items[T*4]];
    B:=Coord.FdPoint.Items[Geometry.FdCoordIndex.Items[T*4+1]];
    C:=Coord.FdPoint.Items[Geometry.FdCoordIndex.Items[T*4+2]];
  end;
  D:=(B.Z-C.Z)*(A.X-C.X)+(C.X-B.X)*(A.Z-C.Z);
  if Abs(D)<1e-9 then Exit;
  W0:=((B.Z-C.Z)*(LX-C.X)+(C.X-B.X)*(LZ-C.Z))/D;
  W1:=((C.Z-A.Z)*(LX-C.X)+(A.X-C.X)*(LZ-C.Z))/D;W2:=1-W0-W1;
  if T>=FirstCurb then Tol:=0.00001 else Tol:=0.001;
  if Min(W0,Min(W1,W2))< -Tol then Exit;
  Y:=A.Y*W0+B.Y*W1+C.Y*W2;Result:=True;
end;

function TGpuGroundPart.TriangleMaterial(T:Cardinal):Integer;
var I,V,M,N:Integer;
begin
  Result:=-1;
  if(T>=FirstCurb)and(T<TriangleCount)then Exit(GROUND_CONTACT_CURB);
  if T>=TriangleCount then Exit;
  if (Geometry<>nil) and ((SurfaceMaterial=nil) or (SurfaceMaterial.NumComponents<>1)) then Exit;
  M:=-1;
  for I:=0 to 2 do begin
    if Geometry=nil then begin
      V:=FIndices[T*4+I];
      if (V<0) or (V>=Length(FMaterials)) then Exit;
      N:=Round(FMaterials[V]);
    end else begin
      V:=Geometry.FdCoordIndex.Items[T*4+I];
      if(V<0)or(V>=SurfaceMaterial.FdValue.Count)then Exit;
      N:=Round(SurfaceMaterial.FdValue.Items[V]);
    end;
    if I=0 then M:=N else if N<>M then Exit;
  end;
  Result:=M;
end;

procedure TGpuGroundPart.CloseGpu;
begin
  if Buffer<>0 then glDeleteBuffers(1,@Buffer);
  Buffer:=0;UploadedBytes:=0;Shape:=nil;FirstBufferMissFrame:=0;
end;
destructor TGpuGroundPart.Destroy;
begin CloseGpu;inherited end;
constructor TGpuGroundTile.Create;
begin inherited;Parts:=specialize TObjectList<TGpuGroundPart>.Create(True) end;
destructor TGpuGroundTile.Destroy;
begin Parts.Free;inherited end;
procedure TGpuGroundTile.Add(const Geo:TIndexedFaceSetNode; CurbStart:Cardinal;
  Prepared:TPreparedGroundIndex);
var P:TGpuGroundPart;
begin
  P:=TGpuGroundPart.Create;
  try P.Build(Geo,CurbStart,Prepared);Parts.Add(P) except P.Free;raise end;
end;
procedure TGpuGroundTile.AddPrepared(Prepared:TPreparedGroundIndex;
  const Positions:TStaticVec3Array;const Indices:TStaticIndexArray;
  const Materials:TStaticFloatArray);
var P:TGpuGroundPart;
begin
  if (Prepared=nil) or (Length(Positions)<>Prepared.VertexCount) or
     (Length(Indices)<>Int64(Prepared.TriangleCount)*4) or
     ((Length(Materials)<>0) and (Length(Materials)<>Length(Positions))) then
    raise EArgumentException.Create('Ground contact view: prepared stream mismatch');
  if (Prepared.TriangleCount=0) or (Length(Prepared.Bins)=0) then Exit;
  P:=TGpuGroundPart.Create;
  try
    P.UseIndex(Prepared);
    P.FPositions:=Positions; P.FIndices:=Indices; P.FMaterials:=Materials;
    Parts.Add(P);
  except P.Free;raise end;
end;

procedure TGpuGroundTile.CloseGpu;
var P:TGpuGroundPart;
begin PrepareFrame:=0;PrepareResult:=False;for P in Parts do P.CloseGpu end;

constructor TOsmGpuGround.Create;
begin
  inherited;FTiles:=specialize TList<TGpuGroundTile>.Create;
  FPatches:=specialize TObjectList<TGpuGroundPatch>.Create(True);
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;
destructor TOsmGpuGround.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  ContextClose(nil);FPatches.Free;FTiles.Free;inherited;
end;
procedure TOsmGpuGround.PrepareProgram;
begin
  {$ifndef OpenGLES}
  if (GpuGroundMode<>ggCpu) and Assigned(glDispatchCompute) and Assigned(glFenceSync) then
    EnsureProgram;
  {$endif}
end;
procedure TOsmGpuGround.ContextClose(Sender:TObject);
var I:Integer;T:TGpuGroundTile;
begin
  for I:=0 to High(FJobs) do begin
    if FJobs[I].Fence<>nil then glDeleteSync(FJobs[I].Fence);
    if FJobs[I].Buffer<>0 then glDeleteBuffers(1,@FJobs[I].Buffer);
    GpuTimestampFree(FJobs[I].Timer);
    FillChar(FJobs[I],SizeOf(FJobs[I]),0);
  end;
  for T in FTiles do T.CloseGpu;
  FPatches.Clear;FReadback:=nil;
  FillChar(FDemand,SizeOf(FDemand),0);
  FProgram:=0;FError:=''; { program belongs to the context library }
end;
procedure TOsmGpuGround.AddTile(Tile:TGpuGroundTile; Scene:TCastleScene);
begin Tile.Scene:=Scene;FTiles.Add(Tile) end;
procedure TOsmGpuGround.RemoveTile(Tile:TGpuGroundTile);
var I,J:Integer;
begin
  for I:=FPatches.Count-1 downto 0 do if FPatches[I].Tile=Tile then begin
    for J:=0 to High(FJobs) do if FJobs[J].Patch=FPatches[I] then begin
      { GL retains queued resource references until the dispatch has finished. }
      if FJobs[J].Fence<>nil then glDeleteSync(FJobs[J].Fence);
      if FJobs[J].Buffer<>0 then glDeleteBuffers(1,@FJobs[J].Buffer);
      GpuTimestampFree(FJobs[J].Timer);
      FillChar(FJobs[J],SizeOf(FJobs[J]),0);
    end;
    FPatches.Delete(I);
  end;
  for I:=0 to High(FDemand) do if FDemand[I].Tile=Tile then FDemand[I].Tile:=nil;
  FTiles.Remove(Tile);
end;

function TOsmGpuGround.SampleFallback(Tile:TGpuGroundTile; LX,LZ,ReferenceY:Single;
  Curbs:Boolean; out Y:Single):Boolean;
var T0:TTimerResult;Ms:Double;
begin
  T0:=Timer;Inc(FFallbackCalls);
  { A queued GPU patch is a cache miss, not missing terrain. Keep moving on
    the tile's existing indexed triangles while that patch is produced.
    This neither waits for GL nor builds/copies a second collision mesh. }
  Result:=Tile.SampleGeometry(LX,LZ,ReferenceY,Curbs,Y);
  if Result then Inc(FFallbackHits);
  Ms:=T0.ElapsedTime*1000;FFallbackMs:=FFallbackMs+Ms;
  FFallbackMaxMs:=Max(FFallbackMaxMs,Ms);
end;

procedure TGpuGroundTile.CollectWheelFaces(var Patch:TWheelPatch;
  const Local:TVector3;Curbs:Boolean);
var P:TGpuGroundPart;X,Z,X0,X1,Z0,Z1,H,K,T,J:Integer;
    Coord:TCoordinateNode;A,B,C:TVector3;
begin
  { Borrow the exact same CPU positions and CSR bins as SampleGeometry.
    No GPU dispatch, readback or per-frame triangle mesh construction. }
  for P in Parts do begin
    if Length(P.Bins)=0 then P.Build(P.Geometry,P.FirstCurb);
    X0:=Max(0,Floor((Local.X+Patch.MinX-P.MinX)*P.InvX));
    X1:=Min(P.BinCount-1,Floor((Local.X+Patch.MaxX-P.MinX)*P.InvX));
    Z0:=Max(0,Floor((Local.Z+Patch.MinZ-P.MinZ)*P.InvZ));
    Z1:=Min(P.BinCount-1,Floor((Local.Z+Patch.MaxZ-P.MinZ)*P.InvZ));
    if(X1<X0)or(Z1<Z0)then Continue;
    Coord:=TCoordinateNode(P.Geometry.Coord);
    for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
      H:=(Z*P.BinCount+X)*2;
      for K:=0 to Integer(P.Bins[H+1])-1 do begin
        T:=P.Bins[P.Bins[H]+K];
        if (Cardinal(T)>=P.FirstCurb)and not Curbs then Continue;
        J:=T*4;
        A:=Coord.FdPoint.Items[P.Geometry.FdCoordIndex.Items[J]];
        B:=Coord.FdPoint.Items[P.Geometry.FdCoordIndex.Items[J+1]];
        C:=Coord.FdPoint.Items[P.Geometry.FdCoordIndex.Items[J+2]];
        Patch.AddFace(A,B,C,Local);
      end;
    end;
  end;
end;

function TGpuGroundTile.SampleGeometry(LX,LZ,ReferenceY:Single;
  Curbs:Boolean; out Y:Single;MaterialId:PInteger):Boolean;
var P,LowPart,HighPart:TGpuGroundPart;X,Z,H,K,T,LowTri,HighTri:Integer;V,Lowest,Highest:Single;
begin
  { A failed/unsupported GPU must not remove wheel contact. Read the existing
    scene coordinates, reconstructing just the spatial index when necessary. }
  Y:=0;Lowest:=NoHeight;Highest:=-NoHeight;
  LowPart:=nil;HighPart:=nil;LowTri:=0;HighTri:=0;
  if MaterialId<>nil then MaterialId^:=-1;
  for P in Parts do begin
    if Length(P.Bins)=0 then P.Build(P.Geometry,P.FirstCurb);
    X:=Floor((LX-P.MinX)*P.InvX);Z:=Floor((LZ-P.MinZ)*P.InvZ);
    if(X<0)or(Z<0)or(X>=P.BinCount)or(Z>=P.BinCount)then Continue;
    H:=(Z*P.BinCount+X)*2;
    for K:=0 to Integer(P.Bins[H+1])-1 do begin
      T:=P.Bins[P.Bins[H]+K];
      if(Cardinal(T)>=P.FirstCurb)and not Curbs then Continue;
      if not P.SampleTriangle(T,LX,LZ,V)then Continue;
      if V<Lowest then begin Lowest:=V;LowPart:=P;LowTri:=T end;
      if (V<=ReferenceY+0.75)and(V>Highest)then begin Highest:=V;HighPart:=P;HighTri:=T end;
    end;
  end;
  Result:=Lowest<1e19;
  if Result then begin
    if Highest> -1e19 then begin Y:=Highest;P:=HighPart;T:=HighTri end
    else begin Y:=Lowest;P:=LowPart;T:=LowTri end;
    { Classify the selected support surface, never search through water for
      an otherwise convenient patch of ground underneath it. }
    if MaterialId<>nil then MaterialId^:=P.TriangleMaterial(T);
  end;
end;

function TOsmGpuGround.ResolveEdge(P:TGpuGroundPatch;X,Z:Integer;
  LX,LZ,ReferenceY:Single;out Y:Single):Boolean;
var Seen:array[0..24]of Cardinal;N,I,XX,ZZ:Integer;Id,T:Cardinal;
    Part:TGpuGroundPart;V,Lowest,Highest:Single;Duplicate:Boolean;
begin
  Inc(FEdges);N:=0;FillChar(Seen,SizeOf(Seen),0);Lowest:=NoHeight;Highest:=-NoHeight;Y:=0;
  { GPU already found the surfaces. Only check their exact edge containment;
    coordinates are borrowed from the rendered scene, never copied. }
  for ZZ:=Max(0,Z-2)to Min(PatchN-1,Z+2)do
    for XX:=Max(0,X-2)to Min(PatchN-1,X+2)do begin
      Id:=P.Triangles[ZZ*PatchN+XX];if Id=High(Cardinal)then Continue;
      Duplicate:=False;
      for I:=0 to N-1 do if Seen[I]=Id then begin Duplicate:=True;Break end;
      if Duplicate then Continue;Seen[N]:=Id;Inc(N);T:=Id;
      for Part in P.Tile.Parts do begin
        if T<Part.TriangleCount then begin
          if Part.SampleTriangle(T,LX,LZ,V)then begin
            Lowest:=Min(Lowest,V);
            if V<=ReferenceY+0.75 then Highest:=Max(Highest,V);
          end;
          Break;
        end;
        Dec(T,Part.TriangleCount);
      end;
    end;
  Result:=Lowest<1e19;
  if Result then begin
    if Highest> -1e19 then Y:=Highest else Y:=Lowest;
  end else Inc(FEdgeMisses);
end;

{ A patch costs 65,536 contact samples and a 1 MiB readback. Once the
  cache fills, track demand in a bounded table before evicting anything.
  A collision only delays admission. The exact triangle index still
  answers the request synchronously, including the bridge floor and curb. }
function TOsmGpuGround.RepeatedContact(Tile:TGpuGroundTile;
  LX,LZ,ReferenceY:Single; Curbs:Boolean):Boolean;
const MinSamples=24; MinFrames=3;
var X,Z,Slot:Integer; D:^TGroundDemand;
begin
  X:=Floor(LX*0.5); Z:=Floor(LZ*0.5);
  Slot:=(X*73856093 xor Z*19349663 xor Integer(PtrUInt(Tile) shr 5) xor
    (Ord(Curbs)*317)) and High(FDemand);
  D:=@FDemand[Slot];
  if (D^.Tile<>Tile) or (D^.X<>X) or (D^.Z<>Z) or (D^.Curbs<>Curbs) or
     (D^.LastFrame+8<FFrame) or (Abs(D^.ReferenceY-ReferenceY)>=0.25) then
  begin
    D^.Tile:=Tile; D^.X:=X; D^.Z:=Z; D^.Curbs:=Curbs;
    D^.ReferenceY:=ReferenceY; D^.Samples:=1; D^.Frames:=1;
    D^.LastFrame:=FFrame;
    Exit(False)
  end;
  if D^.Samples<MinSamples then Inc(D^.Samples);
  if (D^.LastFrame<>FFrame) and (D^.Frames<MinFrames) then Inc(D^.Frames);
  D^.LastFrame:=FFrame;
  Result:=(D^.Samples=MinSamples) and (D^.Frames=MinFrames)
end;

function TOsmGpuGround.Sample(Tile:TGpuGroundTile; LX,LZ,ReferenceY:Single;
  Curbs:Boolean; out Y:Single;AllowFallback:Boolean):Boolean;
var P,Best:TGpuGroundPatch; I,X,Z,Old:Integer; DX,DZ,V00,V10,V01,V11:Single;
  function Fallback:Boolean;
  begin
    Result:=False;
    if AllowFallback then Result:=SampleFallback(Tile,LX,LZ,ReferenceY,Curbs,Y);
  end;
begin
  Result:=False;Y:=0;Inc(FClock);Best:=nil;
  if (Tile=nil)or(Tile.Parts.Count=0) then Exit;
  if FError<>'' then Exit(Fallback);
  for P in FPatches do
    if (P.Tile=Tile)and(P.Curbs=Curbs)and
       ((Abs(P.ReferenceY-ReferenceY)<0.25)or((P.ReferenceY>1e19)and(ReferenceY>1e19)))and
       (LX>=P.X+0.25)and(LX<P.X+PatchSize-0.25)and
       (LZ>=P.Z+0.25)and(LZ<P.Z+PatchSize-0.25) then begin Best:=P;Break end;
  if Best=nil then begin
    if FPatches.Count>=MaxPatches then begin
      { Explicit GPU-only probes must still get a slot immediately. }
      if AllowFallback and not RepeatedContact(Tile,LX,LZ,ReferenceY,Curbs) then
      begin
        Inc(FDeferred);Inc(FMisses);Exit(Fallback)
      end;
      Old:=-1;
      { Keep queued requests until they have a result. Startup can probe 80
        route points in one Update; evicting unsent requests starves them all. }
      for I:=0 to FPatches.Count-1 do
        if FPatches[I].Ready and (FPatches[I].ReadyFrame<FFrame) and
           (not AllowFallback or (FPatches[I].LastFrame+3<FFrame)) then
        if (Old<0)or(FPatches[I].Used<FPatches[Old].Used) then Old:=I;
      if Old<0 then begin
        Inc(FMisses);Exit(Fallback);
      end;
      FPatches.Delete(Old);
    end;
    Best:=TGpuGroundPatch.Create;Best.Tile:=Tile;Best.ReferenceY:=ReferenceY;Best.Curbs:=Curbs;
    Best.X:=Floor(LX/2)*2-1;Best.Z:=Floor(LZ/2)*2-1;FPatches.Add(Best);
  end;
  Best.Used:=FClock;Best.LastFrame:=FFrame;
  if not Best.Ready then begin
    Inc(FMisses);Exit(Fallback);
  end;
  DX:=(LX-Best.X)/PatchStep-0.5;DZ:=(LZ-Best.Z)/PatchStep-0.5;
  X:=EnsureRange(Floor(DX),0,PatchN-2);Z:=EnsureRange(Floor(DZ),0,PatchN-2);
  DX:=EnsureRange(DX-X,0.0,1.0);DZ:=EnsureRange(DZ-Z,0.0,1.0);
  V00:=Best.Heights[Z*PatchN+X];V10:=Best.Heights[Z*PatchN+X+1];
  V01:=Best.Heights[(Z+1)*PatchN+X];V11:=Best.Heights[(Z+1)*PatchN+X+1];
  { Interpolate smooth pavement; never smear a 15cm curb into a ramp. }
  if Max(Max(V00,V10),Max(V01,V11))-Min(Min(V00,V10),Min(V01,V11))<0.04 then
    Y:=(V00*(1-DX)+V10*DX)*(1-DZ)+(V01*(1-DX)+V11*DX)*DZ
  else if not ResolveEdge(Best,X,Z,LX,LZ,ReferenceY,Y)then begin
    { A nearby pixel is not proof of contact across a sharp edge or a hole. }
    Inc(FMisses);Exit(Fallback);
  end;
  Result:=Abs(Y)<1e19;
  if Result then Inc(FHits) else begin
    Inc(FMisses);Result:=Fallback;
  end;
end;
procedure TOsmGpuGround.Compare(const CpuY,GpuY:Single);
var D:Double;
begin
  D:=Abs(CpuY-GpuY);Inc(FCompared);FErrorSum:=FErrorSum+D;FErrorMax:=Max(FErrorMax,D);
  if D>0.02 then Inc(FOver2cm);
end;

{$ifdef OpenGLES}
{ GLES 3.0 is the universal baseline. Contact queries retain the same CPU
  surface index; animation and materials continue to run on the GPU. }
procedure TOsmGpuGround.EnsureProgram;
begin FError:='Compute ground queries require desktop OpenGL 4.3'; end;
function TOsmGpuGround.PrepareTile(Tile:TGpuGroundTile;var PrepareBudget:Integer):Boolean;
begin Result:=False end;
procedure TOsmGpuGround.Render;
begin FRenderMs:=0 end;
{$else}
procedure TOsmGpuGround.EnsureProgram;
const Names:array[0..7]of PChar=('uPatch','uCurbs','uBounds','uStride',
    'uFirstCurb','uTriangleBase','uInit','uBinCount');
var Source:AnsiString;I:Integer;
begin
  if FProgram<>0 then Exit;
  if not Assigned(glDispatchCompute) or not Assigned(glFenceSync) then
    raise Exception.Create('OpenGL compute/sync unavailable');
  Source:={$I shaders/gpu_ground.glsl.inc};
  FProgram:=AcquireComputeProgram(Source,'ground contact queries');
  for I:=0 to High(FUniforms)do FUniforms[I]:=glGetUniformLocation(FProgram,Names[I]);
end;

function TOsmGpuGround.PrepareTile(Tile:TGpuGroundTile;var PrepareBudget:Integer):Boolean;
var P:TGpuGroundPart;Sh:TShape;VB,IB:GLuint;Stride,VC,IC:Cardinal;
    Started:TTimerResult;Ms:Double;AllReady,Deferred:Boolean;

  function AdvanceBins:Boolean;
  var Amount:Int64;
  begin
    if (P.Buffer<>0) and (P.UploadedBytes=P.BufferBytes) then Exit(True);
    if FBinBudget=0 then Exit(False);
    FStage:='upload bins';
    if P.Buffer=0 then begin
      if Length(P.Bins)=0 then P.Build(P.Geometry,P.FirstCurb);
      if (P.BufferBytes<=0) or (P.BufferBytes<>Int64(Length(P.Bins))*SizeOf(Cardinal)) then
        raise Exception.Create('GPU ground: invalid surface index size');
      glGenBuffers(1,@P.Buffer);
      glBindBuffer(GL_SHADER_STORAGE_BUFFER,P.Buffer);
      glBufferData(GL_SHADER_STORAGE_BUFFER,P.BufferBytes,nil,GL_STATIC_DRAW);
    end else glBindBuffer(GL_SHADER_STORAGE_BUFFER,P.Buffer);
    Amount:=Min(FBinBudget,P.BufferBytes-P.UploadedBytes);
    glBufferSubData(GL_SHADER_STORAGE_BUFFER,P.UploadedBytes,Amount,
      @P.Bins[P.UploadedBytes div SizeOf(Cardinal)]);
    Inc(P.UploadedBytes,Amount);Dec(FBinBudget,Amount);
    Result:=P.UploadedBytes=P.BufferBytes;
  end;

begin
  FStage:='prepare scene';
  if Tile.PrepareFrame=FFrame then Exit(Tile.PrepareResult);
  Tile.PrepareFrame:=FFrame;Tile.PrepareResult:=False;
  Result:=False;if not Tile.SceneReady or(Tile.Scene=nil)or(Tile.Scene.Shapes=nil) then Exit;
  AllReady:=True;
  for P in Tile.Parts do begin
    FStage:='find shape';
    { Scene mount/ChangedAll may replace TShape without replacing its X3D node.
      Resolve the borrowed renderer object anew before each dispatch. }
    P.Shape:=nil;
    for Sh in Tile.Scene.Shapes.TraverseList(False,False) do
      if Sh.Geometry=P.Geometry then begin P.Shape:=Sh;Break end;
    FStage:='shape buffers';
    if not(P.Shape is TX3DRendererShape) then begin AllReady:=False;Continue end;
    { Stream the spatial index alongside the scene VBO. Both must be
      complete before dispatch. CPU wheel contacts continue using Bins. }
    if not AdvanceBins then AllReady:=False;
    FStage:='shape buffers';
    if not TX3DRendererShape(P.Shape).SurfaceQueryBuffers(VB,IB,Stride,VC,IC) then begin
      { The normal world render follows this query pass. Give it two frames to
        prepare visible surfaces, avoiding two array builds in their first frame.
        Focus or culled surfaces still receive bounded demand preparation. }
      if P.FirstBufferMissFrame=0 then P.FirstBufferMissFrame:=FFrame;
      if (FFrame-P.FirstBufferMissFrame<2)or(PrepareBudget=0) then begin
        AllReady:=False;Continue;
      end;
      { Focus does not draw the world. Prepare only requested surface parts,
        in the scene's existing cache, at most one cold shape per frame. }
      Dec(PrepareBudget);Started:=Timer;
      if not TX3DRendererShape(P.Shape).PrepareSurfaceQueryBuffers(Tile.Scene.RenderOptions,Deferred) then
      begin
        if not Deferred then
          raise Exception.Create('GPU ground: unsupported surface buffer layout');
        AllReady:=False;
        Continue;
      end;
      Ms:=Started.ElapsedTime*1000;Inc(FPreparedShapes);
      FPrepareMs:=FPrepareMs+Ms;FPrepareMaxMs:=Max(FPrepareMaxMs,Ms);
      if Ms>100 then WritelnLog('GPU ground','Surface VBO preparation %.1f ms: %s',[Ms,P.Shape.NiceName]);
      if not TX3DRendererShape(P.Shape).SurfaceQueryBuffers(VB,IB,Stride,VC,IC) then Exit;
    end;
    P.FirstBufferMissFrame:=0;
    if(VC<>P.VertexCount)or(IC<>P.TriangleCount*3) then
      raise Exception.Create('GPU ground: renderer changed topology');
  end;
  Result:=AllReady and(Tile.Parts.Count>0);
  Tile.PrepareResult:=Result;
end;

procedure TOsmGpuGround.Render;
var I,J,K,Slot,Init,PrepareBudget:Integer;P:TGpuGroundPatch;Part:TGpuGroundPart;
    Status:GLenum;OldProgram:TGLSLProgram;HasWork:Boolean;
    VB,IB:GLuint;Stride,VC,IC,TriangleBase:Cardinal;GpuNs:QWord;T0,Leaf:TTimerResult;
begin
  Inc(FFrame);
  FRenderMs:=0;
  if(FError<>'')or(FPatches.Count=0)then Exit;
  HasWork:=False;
  for P in FPatches do if not P.Ready then begin HasWork:=True;Break end;
  if not HasWork then Exit;
  if not Assigned(glDispatchCompute)or not Assigned(glFenceSync) then begin
    FError:='OpenGL 4.3 compute required';Exit;
  end;
  T0:=Timer;
  { Called before scene rendering. All custom renderers restore the CGE
    program; reading its CPU cache avoids a driver-thread round trip.
    SSBO slots 0..3 are exclusively owned by this pass in REZVIVO/CGE. }
  OldProgram:=RenderContext.CurrentProgram;
  try
    try
      FStage:='program';EnsureProgram;PrepareBudget:=1;
      FBinBudget:=4*1024*1024; { shared across all requested tiles and parts }
      for I:=0 to High(FJobs) do if FJobs[I].Fence<>nil then begin
        Status:=glClientWaitSync(FJobs[I].Fence,0,0); { never wait on GPU }
        if(Status=GL_ALREADY_SIGNALED)or(Status=GL_CONDITION_SATISFIED)then begin
          P:=FJobs[I].Patch;SetLength(FReadback,PatchN*PatchN);
          Leaf:=Timer;
          glBindBuffer(GL_SHADER_STORAGE_BUFFER,FJobs[I].Buffer);
          glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,Length(FReadback)*SizeOf(TGroundResult),@FReadback[0]);
          FReadbackMs:=FReadbackMs+Leaf.ElapsedTime*1000;Leaf:=Timer;
          SetLength(P.Heights,PatchN*PatchN);
          SetLength(P.Triangles,PatchN*PatchN);
          for K:=0 to High(P.Heights) do
            if FReadback[K].Height> -1e19 then begin
              P.Heights[K]:=FReadback[K].Height;P.Triangles[K]:=FReadback[K].Triangle;
            end else begin
              P.Heights[K]:=FReadback[K].Lowest;P.Triangles[K]:=FReadback[K].LowTriangle;
            end;
          FUnpackMs:=FUnpackMs+Leaf.ElapsedTime*1000;
          P.Ready:=True;P.ReadyFrame:=FFrame;P.Pending:=False;Inc(FCompleted);
          if GpuTimestampRead(FJobs[I].Timer,GpuNs) then
          begin FGpuMs:=FGpuMs+GpuNs/1e6;FGpuMaxMs:=Max(FGpuMaxMs,GpuNs/1e6) end;
          glDeleteSync(FJobs[I].Fence);FJobs[I].Fence:=nil;FJobs[I].Patch:=nil;
        end else if Status=GL_WAIT_FAILED then raise Exception.Create('GPU ground fence failed');
      end;
      { At most two patches per frame; static terrain caches survive movement. }
      for J:=0 to 1 do begin
        Slot:=-1;for I:=0 to High(FJobs)do if FJobs[I].Fence=nil then begin Slot:=I;Break end;
        if Slot<0 then Break;
        P:=nil;
        Leaf:=Timer;
        for I:=0 to FPatches.Count-1 do
          if not FPatches[I].Ready and not FPatches[I].Pending and
             ((P=nil)or(FPatches[I].Used<P.Used)) then
            { One tile awaiting VBO preparation must not block other tiles. }
            if PrepareTile(FPatches[I].Tile,PrepareBudget)then P:=FPatches[I];
        FSelectionMs:=FSelectionMs+Leaf.ElapsedTime*1000;
        if P=nil then Break;
        Leaf:=Timer;
        if FJobs[Slot].Buffer=0 then begin
          glGenBuffers(1,@FJobs[Slot].Buffer);glBindBuffer(GL_SHADER_STORAGE_BUFFER,FJobs[Slot].Buffer);
          glBufferData(GL_SHADER_STORAGE_BUFFER,PatchN*PatchN*SizeOf(TGroundResult),nil,GL_STREAM_READ);
        end;
        FStage:='dispatch uniforms';
        glUseProgram(FProgram);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,3,FJobs[Slot].Buffer);
        glUniform4f(FUniforms[0],P.X,P.Z,PatchStep,P.ReferenceY);
        glUniform1i(FUniforms[1],Ord(P.Curbs));Init:=1;TriangleBase:=0;
        GpuTimestampBegin(FJobs[Slot].Timer);
        try
        for Part in P.Tile.Parts do begin
          if not TX3DRendererShape(Part.Shape).SurfaceQueryBuffers(VB,IB,Stride,VC,IC) then
            raise Exception.Create('GPU ground: buffers invalidated during dispatch');
          glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,VB);
          glBindBufferBase(GL_SHADER_STORAGE_BUFFER,1,IB);
          glBindBufferBase(GL_SHADER_STORAGE_BUFFER,2,Part.Buffer);
          glUniform4f(FUniforms[2],Part.MinX,Part.MinZ,Part.InvX,Part.InvZ);
          glUniform1ui(FUniforms[7],Part.BinCount);
          glUniform1ui(FUniforms[3],Stride div 4);glUniform1ui(FUniforms[4],Part.FirstCurb);
          glUniform1ui(FUniforms[5],TriangleBase);Inc(TriangleBase,Part.TriangleCount);
          glUniform1i(FUniforms[6],Init);glDispatchCompute(PatchN div 8,PatchN div 8,1);
          glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);Init:=0;
        end;
        finally GpuTimestampEnd(FJobs[Slot].Timer) end;
        glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
        FJobs[Slot].Fence:=glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);FJobs[Slot].Patch:=P;
        if FJobs[Slot].Fence=nil then raise Exception.Create('GPU ground fence allocation failed');
        P.Pending:=True;Inc(FSubmitted);
        FDispatchMs:=FDispatchMs+Leaf.ElapsedTime*1000;
      end;
    except
      on E:EShaderPreparationRequired do raise;
      on E:Exception do begin
      FError:=FStage+': '+E.Message+' at 0x'+HexStr(PtrUInt(ExceptAddr),16);
      WritelnWarning('GPU ground',FError);
    end end;
  finally
    Leaf:=Timer;
    InternalSetCurrentProgram(OldProgram);
    for I:=0 to 3 do glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,0);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,0);
    FRestoreMs:=FRestoreMs+Leaf.ElapsedTime*1000;
    FRenderMs:=T0.ElapsedTime*1000;Inc(FRenderCalls);
    FRenderTotalMs:=FRenderTotalMs+FRenderMs;FRenderMaxMs:=Max(FRenderMaxMs,FRenderMs);
  end;
end;
{$endif}

function TOsmGpuGround.Info:string;
var T:TGpuGroundTile;P:TGpuGroundPart;C:TGpuGroundPatch;Cpu,Gpu:Int64;
begin
  Cpu:=Length(FReadback)*SizeOf(TGroundResult);Gpu:=0;
  for T in FTiles do for P in T.Parts do begin
    Inc(Cpu,Int64(Length(P.Bins))*4);if P.Buffer<>0 then Inc(Gpu,P.BufferBytes);
  end;
  for C in FPatches do Inc(Cpu,(Length(C.Heights)+Length(C.Triangles))*4);
  Result:=Format('mode=%s tiles=%d patches=%d hits=%d misses=%d submitted=%d completed=%d cpu_bytes=%d gpu_index_bytes=%d compared=%d mean_error_m=%.6f max_error_m=%.6f over_2cm=%d edges=%d edge_misses=%d render_ms=%.3f render_mean_ms=%.3f render_max_ms=%.3f gpu_mean_ms=%.3f gpu_max_ms=%.3f prepared_shapes=%d prepare_total_ms=%.3f prepare_max_ms=%.3f error=%s',
    [GpuGroundModeName,FTiles.Count,FPatches.Count,FHits,FMisses,FSubmitted,FCompleted,Cpu,Gpu,FCompared,
    FErrorSum/Max(1,FCompared),FErrorMax,FOver2cm,FEdges,FEdgeMisses,FRenderMs,FRenderTotalMs/Max(1,FRenderCalls),FRenderMaxMs,FGpuMs/Max(1,FCompleted),FGpuMaxMs,FPreparedShapes,FPrepareMs,FPrepareMaxMs,FError]);
  Result:=Result+Format(' fallback_calls=%d fallback_hits=%d fallback_mean_ms=%.6f fallback_max_ms=%.3f',
    [FFallbackCalls,FFallbackHits,FFallbackMs/Max(1,FFallbackCalls),FFallbackMaxMs]);
  Result:=Result+Format(' patch_deferred=%d',[FDeferred]);
  Result:=Result+Format(' readback_total_ms=%.3f unpack_total_ms=%.3f selection_total_ms=%.3f dispatch_total_ms=%.3f restore_total_ms=%.3f',
    [FReadbackMs,FUnpackMs,FSelectionMs,FDispatchMs,FRestoreMs]);
end;
function GpuGroundModeName:string;
const Names:array[TGpuGroundMode]of string=('cpu','compare','gpu');
begin Result:=Names[GpuGroundMode] end;
procedure ReadMode;
var I:Integer;S:string;
begin
  S:=LowerCase(GetEnvironmentVariable('REZVIVO_GPU_GROUND'));
  for I:=1 to AppParamCount do begin
    if AppParamStr(I)='--gpu-ground' then S:='gpu';
    if AppParamStr(I)='--gpu-ground-compare' then S:='compare';
    if AppParamStr(I)='--cpu-ground' then S:='cpu';
  end;
  if(S='gpu')or(S='1')then GpuGroundMode:=ggGpu
  else if S='compare' then GpuGroundMode:=ggCompare
  else if S='cpu' then GpuGroundMode:=ggCpu;
end;
initialization ReadMode;
  {$ifdef OpenGLES}GpuGroundMode:=ggCpu;{$endif}
end.

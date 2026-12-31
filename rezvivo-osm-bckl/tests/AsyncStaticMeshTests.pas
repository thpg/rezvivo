program AsyncStaticMeshTests;
{$mode objfpc}{$H+}
{$if defined(WINDOWS) and not defined(OpenGLES)}
uses SysUtils,CastleVectors,X3DNodes,CastleInternalStaticMesh,
  CastleInternalGeometryArrays,CastleInternalMeshIndexRanges,Osm3dStaticGeometry;

const N=49152;

procedure Check(OK:Boolean;const Why:string);
begin
  if not OK then raise Exception.Create(Why);
end;

function Mesh(Corrupt:Boolean=False;Count:Integer=N):TIndexedFaceSetNode;
var P,V:TStaticVec3Array;Indices:TStaticIndexArray;
    UV:TStaticVec2Array;Values:TStaticFloatArray;
    Tex:TTextureCoordinateNode;Attr:TFloatVertexAttributeNode;
    C:TCoordinateNode;Norm:TNormalNode;I,K:Integer;
begin
  SetLength(P,Count);SetLength(V,Count);SetLength(Indices,Count div 3*4);
  SetLength(UV,Count);SetLength(Values,Count);
  for I:=0 to Count-1 do begin
    UV[I]:=Vector2(I mod 13,1+I mod 19);
    Values[I]:=I+1;
    P[I]:=Vector3(I mod 191,1+I mod 7,I div 191);
    V[I]:=Vector3(0,1,0);
    K:=I div 3*4;
    Indices[K+I mod 3]:=I;Indices[K+3]:=-1;
  end;
  if Corrupt then Indices[2]:=Count;
  C:=TCoordinateNode.Create;ConsumeStaticField(C.FdPoint,P);
  Norm:=TNormalNode.Create;ConsumeStaticField(Norm.FdVector,V);
  Result:=TIndexedFaceSetNode.Create;
  Result.Coord:=C;Result.Normal:=Norm;Result.NormalPerVertex:=True;
  Tex:=TTextureCoordinateNode.Create;ConsumeStaticField(Tex.FdPoint,UV);
  Result.TexCoord:=Tex;
  Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='CheckValue';
  Attr.NumComponents:=1;ConsumeStaticField(Attr.FdValue,Values);
  Result.FdAttrib.Add(Attr);
  ConsumeStaticField(Result.FdCoordIndex,Indices);
  Result.MetadataBoolean['castle.staticIndexRangeCulling']:=True;
end;

var
  G:TIndexedFaceSetNode;
  Job:TStaticMeshJob;
  A:TGeometryArrays;
  R:TStaticMeshIndexRanges;
  I:Integer;
  T:QWord;
  S:TStaticMeshState;

procedure Collect(Expected:TStaticMeshState;WithTangents:Boolean=False);
var J:Integer;Attr:TGeometryAttrib;
begin
  T:=GetTickCount64;
  repeat
    S:=PrepareStaticMesh(Job,G,1,True,A,R,WithTangents);
    if S=smsPending then Sleep(1);
    Check(GetTickCount64-T<10000,'Mesh collection timed out');
  until S<>smsPending;
  Check((S=Expected) and (Job=nil),'Bad completion state');
  if Expected=smsReady then begin
    Check((A<>nil) and (A.Count=N) and (A.IndexesCount=N),'Unexpected shape');
    Check((R<>nil) and (R.IndexCount=N),'Lost spatial bounds');
    Attr:=A.Attribs.Find('CheckValue');Check(Attr<>nil,'Lost attribute');
    for J:=0 to N-1 do begin
      Check((A.Position(J)^.X=J mod 191) and (A.Position(J)^.Y=1+J mod 7) and
        (A.Position(J)^.Z=J div 191),'Corrupt position');
      Check(A.Normal(J)^.Y=1,'Corrupt normal');
      Check((A.TexCoord2D(0,J)^.X=J mod 13) and
        (A.TexCoord2D(0,J)^.Y=1+J mod 19),'Corrupt UV');
      Check(A.GLSLAttributeFloat(Attr,J)^=J+1,'Corrupt attribute');
      Check(A.Indexes[J]=J,'Lost index ordering');
      if WithTangents then
        Check((A.Tangent(J)^.X=1) and (A.Tangent(J)^.Y=0) and
              (A.Tangent(J)^.Z=0) and (A.Tangent(J)^.W=1-2*(J mod 2)),
              'Changed tangent or handedness');
    end;
    FreeAndNil(A);FreeAndNil(R);
  end else Check((A=nil) and (R=nil),'Partial data exposed');
end;

type
  TObservedShape=class(TShapeNode)
  public
    destructor Destroy;override;
  end;

var Released:Integer;

destructor TObservedShape.Destroy;
begin
  Inc(Released);
  inherited;
end;

procedure CheckRetiringGraph(Shutdown:Boolean);
var
  Hold:TStaticTileRetirement;
  Storage:TStaticTileStorage;
  Root:TX3DRootNode;
  Group:TGroupNode;
  Leaf,Other:TObservedShape;
  Geo:TIndexedFaceSetNode;
begin
  Released:=0;
  Hold:=TStaticTileRetirement.Create;
  Root:=TX3DRootNode.Create;
  Group:=TGroupNode.Create;
  Root.AddChildren(Group);
  Leaf:=TObservedShape.Create;
  Other:=TObservedShape.Create;
  Geo:=Mesh;
  Leaf.Geometry:=Geo;
  Other.Geometry:=Geo;
  Leaf.KeepExistingBegin;
  Group.AddChildren(Leaf);
  Group.AddChildren(Other);
  Root.AddChildren(Other);
  Hold.Capture(Root);
  Hold.Capture(Group);
  Hold.Capture(Leaf);
  Hold.Capture(Geo);
  Hold.Capture(Other);
  FreeAndNil(Root);
  Check(Released=0,'A pending child was lost with its parent');
  if not Shutdown then begin
    while not Hold.Drain(0.00001) do ;
    Storage:=Hold.TakeStorage;
    Check(Storage.Bytes=QWord(N div 3)*4*SizeOf(LongInt),'Lost retirement snapshot');
    Storage.Free;
  end;
  Hold.Free;
  Check((Released=1) and (Leaf.Geometry=Geo) and (Geo.FdCoordIndex.Count=N div 3*4),
    'Unbalanced retirement of a shared child');
  Leaf.KeepExistingEnd;
  Leaf.FreeIfUnused;
  Check(Released=2,'Leaked retired child');
end;

procedure CheckTileStorage;
var
  Hold:TStaticTileStorage;
  Pos:TStaticVec3Array;
  Small:TCoordinateNode;
  SmallPoints:TStaticVec3Array;
begin
  Hold:=TStaticTileStorage.Create;
  try
    Small:=TCoordinateNode.Create;
    SetLength(SmallPoints,1000);
    ConsumeStaticField(Small.FdPoint,SmallPoints);
    Hold.Capture(Small);
    Small.Free;
    Check(Hold.Bytes=0,'A small field should not delay reclamation');
    G:=Mesh;
    try
      Hold.Capture(G);
      Hold.Capture(G.Coord);
      Hold.Capture(G.Normal);
      Hold.Capture(G.TexCoord);
      Hold.Capture(G.FdAttrib[0]);
      Check(Hold.Bytes=QWord(N)*(2*SizeOf(TVector3)+SizeOf(TVector2)+SizeOf(Single))+
        QWord(N div 3)*4*SizeOf(LongInt),'Unexpected storage in tile retirement slot');
      Check(PrepareStaticMesh(Job,G,1,True,A,R)=smsPending,'Retiring mesh not queued');
      Pos:=TCoordinateNode(G.Coord).FdPoint.Items.InternalStaticArray;
    finally FreeAndNil(G) end;
  finally Hold.Free end;
  Check((Length(Pos)=N) and (Pos[321].X=321 mod 191),'Releasing a tile changed a live snapshot');
  Pos:=nil;
  Collect(smsReady);
end;

procedure CheckSnapshot;
var Tangent:TTangentNode;J:Integer;Groups:TOpaqueGroupEnds;
begin
  G:=Mesh;
  Check(PrepareStaticMesh(Job,G,1,True,A,R,True)=smsUnsupported,
    'Missing tangent must use the regular generator');
  Check((Job=nil) and (A=nil) and (R=nil),'Unsupported layout retained data');
  G.MetadataInteger['castle.opaqueGroupEnds']:=N div 6;
  TMetadataIntegerNode(G.FindMetadata('castle.opaqueGroupEnds')).FdValue.Send([N div 6,N div 3]);
  Groups:=OpaqueMeshGroups(G);
  Check((Length(Groups)=2) and (Groups[0]=N div 6) and (Groups[1]=N div 3),
    'Lost opaque batch boundaries');
  Tangent:=TTangentNode.Create;
  Tangent.FdVector.Items.Count:=N;
  for J:=0 to N-1 do Tangent.FdVector.Items[J]:=Vector4(1,0,0,1-2*(J mod 2));
  G.Tangent:=Tangent;
  Check(PrepareStaticMesh(Job,G,1,True,A,R,True)=smsPending,'Tangent mesh not queued');
  FreeAndNil(G);
  Collect(smsReady,True);
end;

{ A quick pan must not spend a transfer slot or wait for a medium mesh.
  Test a warm item held beyond the normal expiry and cache invalidation
  while other jobs are queued. }
const Medium=N div 2;
var Early,ShortJob:TStaticMeshJob;
procedure PrefetchMedium;
var M:TIndexedFaceSetNode;J:Integer;
begin
  M:=Mesh(False,Medium);
  try
    Check(CanPrefetchStaticMesh(M),'Missed medium mesh');
    Check(PrepareStaticMesh(ShortJob,M,1,True,A,R)=smsUnsupported,'Medium mesh would be hidden');
    for J:=1 to 5 do begin
      Check(PrepareStaticMesh(ShortJob,M,1,True,A,R,False,True)=smsPending,'Prefetch rejected');
      Check((ShortJob<>nil) and ShortJob.Prefetched,'Wrong queue');
      CancelStaticMesh(ShortJob);
    end;
    Check(PrepareStaticMesh(Early,M,1,True,A,R,False,True)=smsPending,'Early mesh missing');
    Check((Early<>nil) and Early.Prefetched,'Prefetch not registered');
    Check(PrepareStaticMesh(Early,M,1,True,A,R,False,True)=smsPending,'Duplicate consumed mesh');
    Check((A=nil) and (R=nil),'Partial prefetch');
    T:=GetTickCount64;
    while not Early.Ready do begin
      Check(GetTickCount64-T<10000,'Early mesh timeout');
      Sleep(1);
    end;
  finally M.Free end;
end;

procedure CollectMedium;
var J:Integer;M:TIndexedFaceSetNode;
begin
  Check(PrepareStaticMesh(Early,nil,1,True,A,R)=smsReady,'Prefetched data expired early');
  try
    Check((Early=nil) and (A.Count=Medium) and (A.IndexesCount=Medium) and
      (R<>nil) and (R.IndexCount=Medium),'Incomplete prefetched data');
    for J:=0 to Medium-1 do
      Check((A.Position(J)^.X=J mod 191) and (A.Indexes[J]=J),'Prefetched data changed');
  finally FreeAndNil(A);FreeAndNil(R) end;
  M:=Mesh(False,Medium);
  try
    Check(PrepareStaticMesh(ShortJob,M,1,True,A,R,False,True)=smsPending,'Changed UV setup');
    T:=GetTickCount64;
    while not ShortJob.Ready do begin
      Check(GetTickCount64-T<10000,'UV timeout');
      Sleep(1);
    end;
    Check(PrepareStaticMesh(ShortJob,M,0,True,A,R)=smsUnsupported,'Reused wrong UV layout');
    Check((ShortJob=nil) and (A=nil) and (R=nil),'Bad UV fallback');
  finally M.Free end;
end;

begin
  CheckRetiringGraph(True);
  CheckRetiringGraph(False);
  CheckTileStorage;
  CheckSnapshot;
  { The shape and even its scene can vanish before the worker runs. }
  G:=Mesh;
  Check(PrepareStaticMesh(Job,G,1,True,A,R)=smsPending,'Not queued');
  FreeAndNil(G);
  Collect(smsReady);
  for I:=1 to 25 do begin
    G:=Mesh;
    Check(PrepareStaticMesh(Job,G,1,True,A,R)=smsPending,'Cancellation queue failed');
    FreeAndNil(G);
    CancelStaticMesh(Job);CancelStaticMesh(Job);
  end;
  G:=Mesh(True);
  Collect(smsUnsupported);
  G.Free;
  G:=Mesh;
  Check(PrepareStaticMesh(Job,G,1,True,A,R)=smsPending,'Not queued for expiry');
  T:=GetTickCount64;
  while not Job.Ready do begin
    Check(GetTickCount64-T<10000,'Worker did not finish');
    Sleep(1);
  end;
  PrefetchMedium;
  Sleep(4000);
  CollectMedium;
  { A result nobody claimed can be recycled. Resubmission must never
    block the render thread or silently fall back to synchronous packing. }
  Collect(smsReady);
  G.Free;
  WriteLn('PASS early submit, first-frame fallback, retained results, graph retirement, release, cancellation, tangents, invalid indices, bounds and stale result');
end.
{$else}
begin WriteLn('SKIP desktop worker');end.
{$endif}

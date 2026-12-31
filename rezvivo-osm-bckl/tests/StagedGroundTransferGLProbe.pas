program StagedGroundTransferGLProbe;
{$mode objfpc}{$H+}
{ Hidden GL test for staged transfers and the static mesh worker. Run under
  McpHarness.GPULock. No game profiles, maps, networking or sensor access. }
uses Osm3dOSHeap, SysUtils, CastleWindow, CastleViewport, CastleScene, CastleCameras,
  CastleVectors, CastleGL, CastleInternalRenderer, CastleSceneInternalShape,
  CastleShapes, CastleTransform, CastleRectangles, CastleRenderContext, X3DNodes, Osm3dStreamingMap;

const Vertices = 1536000; { > 2 frames at 16 MiB per render frame }
var W: TCastleWindow; V: TCastleViewport; Cam: TCastleCamera;
    A,B: TCastleScene; Checks: Integer; BufferBase: Int64;

procedure Check(OK: Boolean; const Msg: String);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg);
end;

function MakeTile(N: Integer; Y: Single; Staged: Boolean): TCastleScene;
var Root: TX3DRootNode; Shape: TShapeNode; Face: TIndexedFaceSetNode;
    Points: TCoordinateNode; Normals: TNormalNode; I: Integer;
    Buffer: array of TVector3; Indices: array of LongInt;
begin
  SetLength(Buffer,N);
  SetLength(Indices,N div 3*4);
  for I:=0 to N div 3-1 do
  begin
    Buffer[3*I]:=Vector3(-1,Y,-1);
    Buffer[3*I+1]:=Vector3(0,Y,1);
    Buffer[3*I+2]:=Vector3(1,Y,-1);
    Indices[4*I]:=3*I;
    Indices[4*I+1]:=3*I+1;
    Indices[4*I+2]:=3*I+2;
    Indices[4*I+3]:=-1;
  end;
  Root:=TX3DRootNode.Create;
  Shape:=TShapeNode.Create; Root.AddChildren(Shape);
  Face:=TIndexedFaceSetNode.Create; Shape.Geometry:=Face;
  Points:=TCoordinateNode.Create; Points.SetPoint(Buffer); Face.Coord:=Points;
  Face.SetCoordIndex(Indices);
  for I:=0 to High(Buffer) do Buffer[I]:=Vector3(0,1,0);
  Normals:=TNormalNode.Create; Normals.SetVector(Buffer); Face.Normal:=Normals;
  if Staged then Face.MetadataBoolean['castle.stagedGroundUpload']:=True;
  Result:=TCastleScene.Create(W);
  Result.Exists:=not Staged;
  Result.Load(Root,True);
  V.Items.Add(Result);
end;

function Ground(S: TCastleScene): TX3DRendererShape;
begin
  Result:=TX3DRendererShape(S.Shapes.TraverseList(False,False)[0]);
end;

procedure Frame;
begin
  W.Container.Fps.InternalUpdateBegin;
  W.Container.Fps.InternalRenderBegin;
  try
    W.Container.RenderControl(V,Rectangle(0,0,160,120));
  finally
    W.Container.Fps.InternalRenderEnd;
  end;
  Check(glGetError()=GL_NO_ERROR,'GL error while advancing an unrelated draw');
end;

procedure Start(S: TCastleScene; ExpectSlot: Boolean);
var Deferred: Boolean; P: TX3DRendererShape; VB,IB,Stride,VC,IC: Cardinal;
    Deadline,Topology: QWord;
begin
  P:=Ground(S);
  Topology:=P.DeformedQueryTopology;
  Deadline:=GetTickCount64+8000;
  repeat
    Check(not P.PrepareSurfaceQueryBuffers(S.RenderOptions,Deferred),'partial transfer exposed');
    Check(Deferred,'must retry on a subsequent frame');
    Check(not P.SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'incomplete buffer exposed to contacts');
    if not ExpectSlot then begin
      { The numeric worker can get ahead, GL still owns only one transfer. }
      Check(not P.GroundBuffersUploaded,'second transfer completed before its turn');
      if Topology<>0 then Check(P.DeformedQueryTopology=Topology,'second transfer started early');
      Exit;
    end;
    { An empty cache receives an identity on the first request. The identity
      changes again when the first GPU slice is actually submitted. }
    {$if defined(FPC) and defined(WINDOWS) and not defined(OpenGLES) and not defined(GLIndexesShort)}
    if Topology=0 then Topology:=P.DeformedQueryTopology
    else if P.DeformedQueryTopology<>Topology then Break;
    {$else}
    Break;
    {$endif}
    Check(GetTickCount64<Deadline,'worker did not produce the mesh');
    Sleep(1);
    Frame;
  until False;
  Check(not P.GroundBuffersUploaded,'partial transfer reported as complete');
  Check(Int64(GetOSLargeBytes)-BufferBase>=Vertices*12,'missing intermediate vertex buffer');
end;

procedure AwaitRetirement;
var Deadline: QWord;
begin
  { Freeing the upload buffers is asynchronous. Catch retained data after
    both operations without demanding it in the final transfer frame. }
  Deadline:=GetTickCount64+8000;
  while (Int64(GetOSLargeBytes)-BufferBase>=1024*1024) and
        (GetTickCount64<Deadline) do Sleep(2);
  Check(Int64(GetOSLargeBytes)-BufferBase<1024*1024,'staging data retained');
end;

procedure Readback(S: TCastleScene; Y: Single);
var VB,IB,Stride,VC,IC: Cardinal; Previous: GLint; Last: TVector3;
begin
  Check(Ground(S).SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'missing surface after transfer');
  Check((VC=Vertices) and (IC=Vertices),'counts changed');
  glGetIntegerv(GL_COPY_READ_BUFFER_BINDING,@Previous);
  try
    glBindBuffer(GL_COPY_READ_BUFFER,VB);
    glGetBufferSubData(GL_COPY_READ_BUFFER,(VC-1)*Stride,SizeOf(Last),@Last);
    Check((Last.X=1) and (Last.Y=Y) and (Last.Z=-1),'last vertex mismatch');
  finally
    glBindBuffer(GL_COPY_READ_BUFFER,Previous);
  end;
  Check(glGetError()=GL_NO_ERROR,'GL error on readback');
  {$if defined(FPC) and defined(WINDOWS) and not defined(OpenGLES) and not defined(GLIndexesShort)}
  Check(Ground(S).GroundBuffersUploaded,'incomplete worker upload after readback');
  {$endif}
end;

procedure FinishHidden(S: TCastleScene; Y: Single);
var I: Integer; VB,IB,Stride,VC,IC: Cardinal;
begin
  for I:=1 to 12 do begin
    Frame;
    if Ground(S).SurfaceQueryBuffers(VB,IB,Stride,VC,IC) then Break;
  end;
  Check(Ground(S).SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'off-camera upload did not finish');
  Readback(S,Y);
end;

procedure RetireScenes;
var Holder:TDetachedTileBatch; Count:Integer;
begin
  Holder:=TDetachedTileBatch.Create;
  try
    V.Items.Remove(A);
    V.Items.Remove(B);
    Holder.AdoptScene(A); A:=nil;
    Holder.AdoptScene(B); B:=nil;
    Check(not Holder.DrainFrame,'both scenes destroyed during one update');
    W.Close(False);
    W.Open;
    Count:=0;
    while not Holder.DrainFrame do begin
      Inc(Count);
      Check(Count<10,'lost retirement cursor after context change');
      Frame;
    end;
    Check(glGetError()=GL_NO_ERROR,'GL error on retirement');
  finally Holder.Free end;
end;

begin
  W:=TCastleWindow.Create(nil);
  try
    W.Visible:=False; W.Width:=160; W.Height:=120;
    V:=TCastleViewport.Create(W); V.FullSize:=True; W.Controls.InsertFront(V);
    Cam:=TCastleCamera.Create(W); V.Items.Add(Cam); V.Camera:=Cam;
    Cam.SetView(Vector3(0,5,0),Vector3(0,-1,0),Vector3(0,0,-1));
    W.Open;
    MakeTile(3,0,False); { advances the renderer without showing A or B }
    A:=MakeTile(Vertices,1,True);
    B:=MakeTile(Vertices,2,True);
    Frame;
    BufferBase:=GetOSLargeBytes;
    Start(A,True);
    Frame;
    Start(B,False);
    FinishHidden(A,1);
    Frame;
    Start(B,True);
    Ground(B).Cache.InvalidateVertexData([]);
    Check(not Ground(B).GroundBuffersUploaded,'invalidated transfer still renderable');
    AwaitRetirement;
    Frame; Start(B,True);
    V.Items.Remove(B); FreeAndNil(B);
    Frame;
    B:=MakeTile(Vertices,3,True);
    Start(B,True);
    W.Close(False); W.Open;
    Frame;
    BufferBase:=GetOSLargeBytes;
    Start(A,True); FinishHidden(A,1);
    AwaitRetirement;
    Frame; Start(B,True); FinishHidden(B,3);
    AwaitRetirement;
    RetireScenes;
    W.Close;
  finally
    W.Free;
  end;
  WriteLn('PASS StagedGroundTransferGLProbe checks=',Checks);
end.

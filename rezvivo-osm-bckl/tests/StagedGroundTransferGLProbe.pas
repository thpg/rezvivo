program StagedGroundTransferGLProbe;
{$mode objfpc}{$H+}
{ Hidden native GL test for cge-staged-ground-transfer.patch. Run under
  McpHarness.GPULock. No game profiles, maps, networking or sensor access. }
uses Osm3dOSHeap, SysUtils, CastleWindow, CastleViewport, CastleScene, CastleCameras,
  CastleVectors, CastleGL, CastleInternalRenderer, CastleSceneInternalShape,
  CastleShapes, CastleTransform, CastleRectangles, CastleRenderContext, X3DNodes;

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
var Deferred: Boolean; Bytes: Int64; P: TX3DRendererShape; VB,IB,Stride,VC,IC: Cardinal;
begin
  P:=Ground(S);
  Bytes:=GetOSLargeBytes;
  Check(not P.PrepareSurfaceQueryBuffers(S.RenderOptions,Deferred),'partial transfer exposed');
  Check(Deferred,'must retry on a subsequent frame');
  if ExpectSlot then
  begin
    BufferBase:=Bytes;
    Check(Int64(GetOSLargeBytes)-Bytes>=Vertices*12,'missing intermediate vertex buffer');
  end else
    Check(Int64(GetOSLargeBytes)-Bytes<1024*1024,'second staging buffer allocated before its turn');
  Check(not P.SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'incomplete buffer accepted as a contact surface');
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
  Check(Int64(GetOSLargeBytes)-BufferBase<1024*1024,'staging data retained after upload');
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
    Start(A,True);
    Frame;
    Start(B,False);
    FinishHidden(A,1);
    Frame;
    Start(B,True);
    Ground(B).Cache.InvalidateVertexData([]);
    Check(Int64(GetOSLargeBytes)-BufferBase<1024*1024,
      'invalidation retained the pending arrays');
    Frame; Start(B,True);
    V.Items.Remove(B); FreeAndNil(B);
    Frame;
    B:=MakeTile(Vertices,3,True);
    Start(B,True);
    W.Close(False); W.Open;
    Frame; Start(A,True); FinishHidden(A,1);
    Frame; Start(B,True); FinishHidden(B,3);
    W.Close;
  finally
    W.Free;
  end;
  WriteLn('PASS StagedGroundTransferGLProbe checks=',Checks);
end.

program SurfaceQueryPreparationProbe;
{$mode objfpc}{$H+}
{ Run under McpHarness.GPULock. A hidden real GL context exercises the native
  geometry cache, material upgrade and Focus ground compute without world draw. }
uses SysUtils, Math, CastleWindow, CastleViewport, CastleScene, CastleCameras,
  CastleVectors, CastleImages, CastleGL, CastleGLShaders, CastleLog,
  CastleApplicationProperties, CastleInternalRenderer, CastleSceneInternalShape, CastleShapes,
  CastleTransform, CastleProjection, CastleRenderContext, CastleRenderOptions, X3DNodes, X3DFields,
  Osm3dGpuGround;
var Window:TCastleWindow; Viewport:TCastleViewport; Camera:TCastleCamera;
  LeftScene,GroundScene:TCastleScene;RightSwitch:TSwitchNode;
  Geometry,GroundA,GroundB:TIndexedFaceSetNode; Appearance:TAppearanceNode;
  Tint:TSFVec3f; OutputDir:string; Ground:TOsmGpuGround; Tile:TGpuGroundTile;
  Shape,Other:TX3DRendererShape; NativeCache:TShapeCache; NativeProgram:TObject;
  VB,IB,Stride,VC,IC,FirstVB,FirstIB:Cardinal; Cycle,I:Integer; H:Single;

procedure Check(Condition:Boolean;const MessageText:string);
begin if not Condition then raise Exception.Create(MessageText) end;

function PrepareImmediate(S:TX3DRendererShape):Boolean;
var Deferred:Boolean;
begin
  Result:=S.PrepareSurfaceQueryBuffers(LeftScene.RenderOptions,Deferred);
  Check(not Deferred,'A non-staged quad must fit the current render pass');
end;

function Quad(X,Y:Single):TIndexedFaceSetNode;
var Coord:TCoordinateNode; Normal:TNormalNode; UV:TTextureCoordinateNode;
begin
  Result:=TIndexedFaceSetNode.Create;Result.Solid:=False;
  Coord:=TCoordinateNode.Create;
  Coord.SetPoint([Vector3(X-0.8,Y,-0.8),Vector3(X+0.8,Y,-0.8),
    Vector3(X+0.8,Y,0.8),Vector3(X-0.8,Y,0.8)]);
  Result.Coord:=Coord;Result.SetCoordIndex([0,2,1,-1,0,3,2,-1]);
  Normal:=TNormalNode.Create;
  Normal.SetVector([Vector3(0,1,0),Vector3(0,1,0),Vector3(0,1,0),Vector3(0,1,0)]);
  Result.Normal:=Normal;
  UV:=TTextureCoordinateNode.Create;
  UV.SetPoint([Vector2(0,0),Vector2(1,0),Vector2(1,1),Vector2(0,1)]);
  Result.TexCoord:=UV;
end;

function MakeAppearance:TAppearanceNode;
var Material:TUnlitMaterialNode; Tex:TPixelTextureNode; Pixels:TRGBImage;
  Effect:TEffectNode; Part:TEffectPartNode; X,Y:Integer;
begin
  Result:=TAppearanceNode.Create;Material:=TUnlitMaterialNode.Create;
  Material.EmissiveColor:=Vector3(1,1,1);Result.Material:=Material;
  Pixels:=TRGBImage.Create(8,8);
  for Y:=0 to 7 do for X:=0 to 7 do
    if X<4 then PVector3Byte(Pixels.PixelPtr(X,Y))^:=Vector3Byte(255,0,0)
    else PVector3Byte(Pixels.PixelPtr(X,Y))^:=Vector3Byte(0,0,255);
  Tex:=TPixelTextureNode.Create;Tex.FdImage.Value:=Pixels;Result.Texture:=Tex;
  Effect:=TEffectNode.Create;Effect.Language:=slGLSL;
  Part:=TEffectPartNode.Create;Part.ShaderType:=stFragment;
  Part.Contents:='uniform vec3 surface_probe_tint;'+LineEnding+
    'void PLUG_fragment_modify(inout vec4 fragment_color)'+LineEnding+
    '{ fragment_color.rgb *= surface_probe_tint; }';
  Effect.SetParts([Part]);Tint:=TSFVec3f.Create(Effect,True,'surface_probe_tint',Vector3(0.5,1,1));
  Effect.AddCustomField(Tint);Result.FdEffects.Add(Effect);
end;

function MakeScene:TCastleScene;
var Root:TX3DRootNode; Placement:TTransformNode; Node:TShapeNode;
begin
  Root:=TX3DRootNode.Create;Placement:=TTransformNode.Create;
  Placement.Translation:=Vector3(-1,0,0);Root.AddChildren(Placement);
  Node:=TShapeNode.Create;Node.X3DName:='SurfaceLeft';Node.Geometry:=Geometry;Node.Appearance:=Appearance;
  Placement.AddChildren(Node);
  RightSwitch:=TSwitchNode.Create;RightSwitch.WhichChoice:=-1;Root.AddChildren(RightSwitch);
  Placement:=TTransformNode.Create;Placement.Translation:=Vector3(1,0,0);RightSwitch.AddChildren(Placement);
  { DEF/USE the shape itself: the native sharing key includes ShapeNode. }
  Placement.AddChildren(Node);Result:=TCastleScene.Create(Window);
  Result.Exists:=False;Result.Load(Root,True);Viewport.Items.Add(Result);
end;

function RendererShape(Scene:TCastleScene;Index:Integer=0):TX3DRendererShape;
begin Result:=TX3DRendererShape(Scene.Shapes.TraverseList(False,False)[Index]) end;

function ProgramOf(S:TX3DRendererShape):TObject;
var Pass:TTotalRenderingPass;
begin
  Result:=nil;
  for Pass:=Low(Pass) to High(Pass) do if S.ProgramCache[Pass]<>nil then
    Exit(S.ProgramCache[Pass].ShaderProgram);
end;

procedure ReadBuffers(S:TX3DRendererShape;const ExpectedY:Single);
var OldArray,OldElement:GLint; Position:TVector3; Indexes:array[0..5]of Cardinal;
begin
  Check(S.SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'Surface buffers unavailable');
  Check((VC=4)and(IC=6)and(Stride>=12),'Unexpected coordinate/index layout');
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldArray);
  glGetIntegerv(GL_ELEMENT_ARRAY_BUFFER_BINDING,@OldElement);
  try
    glBindBuffer(GL_ARRAY_BUFFER,VB);glGetBufferSubData(GL_ARRAY_BUFFER,0,SizeOf(Position),@Position);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,IB);glGetBufferSubData(GL_ELEMENT_ARRAY_BUFFER,0,SizeOf(Indexes),@Indexes);
    Check(Abs(Position.Y-ExpectedY)<0.00001,'Native vertex order/height changed');
    Check((Indexes[0]=0)and(Indexes[1]=2)and(Indexes[2]=1)and
      (Indexes[3]=0)and(Indexes[4]=3)and(Indexes[5]=2),'Native index order changed');
  finally
    RenderContext.BindBuffer[btArray]:=OldArray;
    RenderContext.BindBuffer[btElementArray]:=OldElement;
  end;
end;

procedure Capture(const Name:string;Both:Boolean;Red,Blue:Byte);
var Image:TRGBImage; Pixel:TVector3Byte;
  procedure At(X:Integer;R,G,B:Byte);
  begin
    Pixel:=PVector3Byte(Image.PixelPtr(X,Image.Height div 2))^;
    Check((Abs(Pixel.X-R)<=10)and(Abs(Pixel.Y-G)<=10)and(Abs(Pixel.Z-B)<=10),
      Format('%s x=%d expected=%d,%d,%d actual=%d,%d,%d',
      [Name,X,R,G,B,Pixel.X,Pixel.Y,Pixel.Z]));
  end;
begin
  Image:=Window.SaveScreen;
  try
    SaveImage(Image,OutputDir+Name+'.png');At(96,Red,0,0);At(160,0,0,Blue);
    if Both then begin At(352,Red,0,0);At(416,0,0,Blue) end
    else begin At(352,0,0,0);At(416,0,0,0) end;
  finally Image.Free end;
end;

procedure GroundComputeWithoutDraw;
var Root:TX3DRootNode; Node:TShapeNode; J:Integer; ReadyA,ReadyB:Boolean;
begin
  GroundA:=Quad(0,0.75);GroundB:=Quad(4,1.25);
  Root:=TX3DRootNode.Create;
  Node:=TShapeNode.Create;Node.Geometry:=GroundA;Root.AddChildren(Node);
  Node:=TShapeNode.Create;Node.Geometry:=GroundB;Root.AddChildren(Node);
  GroundScene:=TCastleScene.Create(Window);GroundScene.Exists:=False;
  GroundScene.Load(Root,True);Viewport.Items.Add(GroundScene);
  Tile:=TGpuGroundTile.Create;Tile.Add(GroundA,High(Cardinal));Tile.Add(GroundB,High(Cardinal));
  Tile.SceneReady:=True;Ground:=TOsmGpuGround.Create;Ground.AddTile(Tile,GroundScene);
  for J:=0 to 1 do begin
    Check(not Ground.Sample(Tile,0,0,1,False,H,False),'Cold GPU query must be pending');
    Check(not Ground.Sample(Tile,4,0,2,False,H,False),'Second cold GPU query must be pending');
    Ground.Render;glFinish;
    Check(RendererShape(GroundScene,0).Cache=nil,'First frame did duplicate world preparation');
    Ground.Render;glFinish;
    Check(RendererShape(GroundScene,0).Cache=nil,'Second frame did duplicate world preparation');
    Ground.Render;glFinish;
    Check(RendererShape(GroundScene,0).Cache<>nil,'First cold shape not prepared');
    Check(RendererShape(GroundScene,1).Cache=nil,'Exceeded one new surface per frame');
    for I:=1 to 5 do begin Ground.Render;glFinish end;
    ReadyA:=Ground.Sample(Tile,0,0,1,False,H,False);
    Check(ReadyA and(Abs(H-0.75)<0.001),'Focus GPU sample A failed: '+Ground.Info);
    ReadyB:=Ground.Sample(Tile,4,0,2,False,H,False);
    Check(ReadyB and(Abs(H-1.25)<0.001),'Focus GPU sample B failed: '+Ground.Info);
    Check(ProgramOf(RendererShape(GroundScene,0))=nil,'Focus compiled a world material');
    Check(ProgramOf(RendererShape(GroundScene,1))=nil,'Focus compiled a second world material');
    Writeln('focus_cycle=',J,' ',Ground.Info);
    if J=0 then begin
      LeftScene.Exists:=False;Window.Close(False);
      Check(RendererShape(GroundScene,0).Cache=nil,'Context close retained surface cache');
      Window.Open;
    end;
  end;
  Ground.RemoveTile(Tile);FreeAndNil(Ground);FreeAndNil(Tile);
  FreeAndNil(GroundScene);
end;

procedure VisibleWorldDoesNotPrepareTwice;
begin
  Tile:=TGpuGroundTile.Create;Tile.Add(Geometry,High(Cardinal));Tile.SceneReady:=True;
  Ground:=TOsmGpuGround.Create;Ground.AddTile(Tile,LeftScene);
  Check(not Ground.Sample(Tile,0,0,1,False,H,False),'Cold visible GPU query must be pending');
  Ground.Render;
  Check(RendererShape(LeftScene).Cache=nil,'Query prepared before the first world draw');
  LeftScene.Exists:=True;Capture('visible-first-draw',False,128,255);
  for I:=0 to 4 do begin Ground.Render;glFinish end;
  Check(Ground.Sample(Tile,0,0,1,False,H,False)and(Abs(H-0.75)<0.001),
    'Normally drawn surface query failed: '+Ground.Info);
  Check(Pos('prepared_shapes=0 ',Ground.Info)>0,'Normal draw was preceded by redundant query preparation');
  Writeln('visible_world ',Ground.Info);
  Ground.RemoveTile(Tile);FreeAndNil(Ground);FreeAndNil(Tile);
  LeftScene.Exists:=False;Window.Close(False);Window.Open;
end;

begin
  if ParamCount<>1 then raise Exception.Create('Usage: SurfaceQueryPreparationProbe OUTPUT_DIRECTORY');
  OutputDir:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  ForceDirectories(OutputDir);ApplicationProperties.ApplicationName:='REZVIVOSurfaceQueryProbe';
  LogFileName:=OutputDir+'probe.log';InitializeLog;
  Window:=TCastleWindow.Create(nil);
  try
    try
    Window.Visible:=False;Window.Width:=512;Window.Height:=256;
    Viewport:=TCastleViewport.Create(Window);Viewport.FullSize:=True;
    Viewport.BackgroundColor:=Vector4(0,0,0,1);Window.Controls.InsertFront(Viewport);
    Camera:=TCastleCamera.Create(Window);Viewport.Items.Add(Camera);Viewport.Camera:=Camera;
    Camera.ProjectionType:=ptOrthographic;Camera.Orthographic.Width:=4;
    Camera.Orthographic.Height:=2;Camera.Orthographic.Origin:=Vector2(0.5,0.5);
    Camera.SetView(Vector3(0,5,0),Vector3(0,-1,0),Vector3(0,0,-1));
    Appearance:=MakeAppearance;Geometry:=Quad(0,0.75);
    LeftScene:=MakeScene;
    Window.Open;
    VisibleWorldDoesNotPrepareTwice;
    for Cycle:=0 to 2 do begin
      Shape:=RendererShape(LeftScene);Other:=RendererShape(LeftScene,1);
      Check(Shape.Cache=nil,'Cold scene already prepared');Check(Other.Cache=nil,'Cold peer already prepared');
      Check(not Shape.SurfaceQueryBuffers(VB,IB,Stride,VC,IC),'Cold query unexpectedly ready');
      Check(PrepareImmediate(Shape),'Cold preparation failed');
      ReadBuffers(Shape,0.75);FirstVB:=VB;FirstIB:=IB;NativeCache:=Shape.Cache;
      Check(ProgramOf(Shape)=nil,'Geometry-only query compiled world shader');
      for I:=0 to 4 do begin
        Check(PrepareImmediate(Shape),'Hot query failed');
        ReadBuffers(Shape,0.75);Check((VB=FirstVB)and(IB=FirstIB)and(Shape.Cache=NativeCache),'Hot query replaced cache/VBO');
      end;
      Tint.Send(Vector3(0.5,1,1));LeftScene.Exists:=True;
      Capture(IntToStr(Cycle)+'-01-full-material',False,128,255);
      Check(ProgramOf(Shape)<>nil,'Normal render did not create Effect shader');NativeProgram:=ProgramOf(Shape);
      ReadBuffers(Shape,0.75);Check((VB=FirstVB)and(IB=FirstIB)and(Shape.Cache=NativeCache),'Normal draw replaced native cache');
      { Scene resource warming includes inactive Switch choices. Release only
        the second reference using the native lifecycle API; the first shape's
        full cache must remain intact when the peer acquires it again. }
      TGLShape(Other).GLContextClose;
      Check(Other.Cache=nil,'Peer did not release its cache reference');
      Check(PrepareImmediate(Other),'Shared warm preparation failed');
      Check(Other.Cache=NativeCache,'Fixture failed to exercise native cache sharing');
      ReadBuffers(Other,0.75);Check((VB=FirstVB)and(IB=FirstIB),'Shared query replaced VBO');
      { Pair the explicit per-shape context-close with its normal texture prep. }
      TGLShape(Other).PrepareResources;
      RightSwitch.WhichChoice:=0;Capture(IntToStr(Cycle)+'-02-shared-material',True,128,255);
      for I:=0 to 4 do Check(PrepareImmediate(Shape),'Warm material query failed');
      Check(ProgramOf(Shape)=NativeProgram,'Warm material shader replaced');
      Tint.Send(Vector3(1,1,0.5));Capture(IntToStr(Cycle)+'-03-effect-update',True,255,128);
      Check(glGetError()=GL_NO_ERROR,'OpenGL error after material/query transition');
      LeftScene.Exists:=False;RightSwitch.WhichChoice:=-1;Window.Close(False);
      Check(Shape.Cache=nil,'Context close retained cache');Check(Other.Cache=nil,'Context close retained shared cache');
      Window.Open;
    end;
    GroundComputeWithoutDraw;
    Check(glGetError()=GL_NO_ERROR,'OpenGL error after Focus compute');
    Writeln('PASS: cold_query hot_query shared_cache full_texture_effect context_reopen focus_compute budget_one');
    except on E:Exception do begin Writeln('ORIGINAL FAILURE: ',E.ClassName,': ',E.Message);raise end end;
  finally Ground.Free;Tile.Free;Window.Free end;
end.

unit GameRiderShaderWarmup;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}

interface

uses Classes, CastleViewport, CastleTransform, CastleScene, CastleShapes, CastleGLImages,
  {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif}, fpjson, X3DNodes,
  CastleRenderInstance, RiderTripo, CharacterGpuProgramPreparation;

type
  { A loading-time draw, not a second scene/model. Reuses the exact viewport,
    lights, meshes and shader programs that the ride will use. No pixels are
    read back and no warmup work is performed after the company is ready. }
  TRiderShaderWarmup = class
  private
    FColor, FDepth: TGLRenderToTexture;
    FDepthTexture: TGLTextureId;
    FSelection: TCastleTransformList;
    FModel: TCastleTransform;
    FCamera: TRenderingCamera;
    FPass: Integer;
    FCompute:TCharacterProgramPreparation;
    FShapeCursor,FSliceSize,FRetryCursor:Integer;
    {$if defined(MSWINDOWS) and not defined(OpenGLES)}
    FParallelLinks:Boolean;
    {$endif}
    FWaiting, FAllSubmitted:Boolean;
    FDriverConfigured:Boolean;
    FPacketKey:string;
    FWarmedPackets:TStringList;
    FSteps, FDraws: Integer;
    FConsidered, FReused, FDeferred, FPendingVisits: QWord;
    FFallbackKeys: TStringList;
    FTotalMs, FMaxMs: QWord;
    procedure ContextClose(Sender: TObject);
    procedure ConfigureDriver;
    procedure EnsureBuffers;
    function StepSlice(Viewport: TCastleViewport; Actor, Model: TCastleTransform;
      RiderScene: TCastleScene; InstanceSource: TCastleTransform): Boolean;
    function WarmupShapeFilter(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
  public
    constructor Create;
    procedure StartCompute(Character:TCharacterInstance);
    function PrepareCompute(Character:TCharacterInstance):Boolean;
    destructor Destroy; override;
    { A detached actor is attached only for this call. A live actor keeps its
      parent and pose; neither form updates the world or advances animation. }
    function Step(Viewport: TCastleViewport; Actor, Model: TCastleTransform;
      RiderScene: TCastleScene;InstanceSource:TCastleTransform=nil): Boolean;
    procedure Finish;
    property DriverBusy:Boolean read FWaiting;
    { Colour and depth, with and without instancing. }
    const RenderPassCount=4;
    function CompletedPasses:Integer;
    function Diagnostics: TJSONObject;
  end;

implementation

uses SysUtils, Math, CastleVectors, CastleBoxes, CastleRectangles, CastleProjection,
  CastleGLUtils, CastleRenderContext, CastleApplicationProperties, CastleInternalResourceWarmup,
  {$ifdef MSWINDOWS}CastleGLVersion, CastleInternalRenderer,{$endif} CastleTimeUtils, FreezeDiagLog, RiderLod, CastleInstanceParameters, CastleInstanceBatches, MD5;

const
  BufferSize = 32;
  {$ifdef MSWINDOWS}
  NewVariantsPerStep = 16;
  SliceBudgetMs = 10;
  {$else}
  NewVariantsPerStep = 4;
  SliceBudgetMs = 3;
  {$endif}

function TRiderShaderWarmup.WarmupShapeFilter(const Shape:TAbstractShapeNode;
  const Params:TRenderParams):Boolean;
begin
  Result:=not RiderShapePermanentlyHidden(Shape);
end;

constructor TRiderShaderWarmup.Create;
begin
  inherited;
  FSelection := TCastleTransformList.Create(False);
  FCamera := TRenderingCamera.Create;
  FFallbackKeys := NewResourceWarmupKeys;
  FWarmedPackets:=NewResourceWarmupKeys;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;

destructor TRiderShaderWarmup.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  ContextClose(nil);
  FCamera.Free;
  FSelection.Free;
  FFallbackKeys.Free;
  FWarmedPackets.Free;
  inherited;
end;

procedure TRiderShaderWarmup.ContextClose(Sender: TObject);
begin
  FCompute.Reset;
  FDriverConfigured:=False;
  FWaiting:=False;
  FAllSubmitted:=False;
  FreeAndNil(FDepth);
  FreeAndNil(FColor);
  if FDepthTexture <> 0 then glDeleteTextures(1, @FDepthTexture);
  FDepthTexture := 0;
  FModel := nil;
  FSelection.Clear;
  FFallbackKeys.Clear;
  FWarmedPackets.Clear;
end;

function TRiderShaderWarmup.PrepareCompute(Character:TCharacterInstance):Boolean;
begin
  FreezeDiagSetLocation('Shader warmup: compute '+FCompute.StageName);
  Result:=FCompute.Advance(Character);
end;

procedure TRiderShaderWarmup.ConfigureDriver;
begin
  if FDriverConfigured then Exit;
  FDriverConfigured:=True;
  {$if defined(MSWINDOWS) and not defined(OpenGLES)}
  { On NVIDIA the default thread hint may still serialize glLinkProgram.
    Set a bounded hint only for the native source-cache path. All GL calls
    and program verification stay on the context thread. }
  FParallelLinks:=(GLVersion<>nil) and (GLVersion.VendorType=gvNvidia) and
    GL_ARB_parallel_shader_compile and Assigned(glMaxShaderCompilerThreadsARB) and
    (TThread.ProcessorCount>2) and (GetEnvironmentVariable('REZVIVO_SHADER_CACHE')='0') and
    (GetEnvironmentVariable('REZVIVO_PARALLEL_SHADER_COMPILE')<>'0');
  if FParallelLinks then
    glMaxShaderCompilerThreadsARB(Min(6,Integer(TThread.ProcessorCount)-1));
  {$endif}
end;

procedure TRiderShaderWarmup.StartCompute(Character:TCharacterInstance);
begin
  if FDriverConfigured or (Character=nil) then Exit;
  ConfigureDriver;
  {$if defined(MSWINDOWS) and not defined(OpenGLES)}
  { The first draw can consume seconds of driver work. Queue compute now,
    before shadows and terrain. PrepareCompute still verifies every stage. }
  if FParallelLinks then PrepareCompute(Character);
  {$endif}
end;

procedure TRiderShaderWarmup.EnsureBuffers;
var Samples, PreviousTexture: GLint;
begin
  if FColor <> nil then Exit;
  ConfigureDriver;
  try
  FColor := TGLRenderToTexture.Create(BufferSize, BufferSize);
  FColor.Buffer := tbNone;
  FColor.Stencil := False;
  { Match the actual color pass, including sample-dependent driver variants. }
  glGetIntegerv(GL_SAMPLES, @Samples);
  if (Samples > 1) and GLFeatures.FBOMultiSampling then FColor.MultiSampling := Samples;
  FColor.GLContextOpen;

  glGetIntegerv(GL_TEXTURE_BINDING_2D, @PreviousTexture);
  glGenTextures(1, @FDepthTexture);
  glBindTexture(GL_TEXTURE_2D, FDepthTexture);
  try
    glTexImage2D(GL_TEXTURE_2D, 0, GL_DEPTH_COMPONENT24, BufferSize, BufferSize,
      0, GL_DEPTH_COMPONENT, GL_UNSIGNED_INT, nil);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
  finally glBindTexture(GL_TEXTURE_2D, PreviousTexture) end;
  FDepth := TGLRenderToTexture.Create(BufferSize, BufferSize);
  FDepth.Buffer := tbDepth;
  FDepth.Stencil := False;
  FDepth.SetTexture(FDepthTexture, GL_TEXTURE_2D);
  FDepth.GLContextOpen;
  except
    ContextClose(nil);
    raise;
  end;
end;

function TRiderShaderWarmup.Step(Viewport: TCastleViewport;
  Actor, Model: TCastleTransform; RiderScene: TCastleScene;InstanceSource:TCastleTransform): Boolean;
var Started:TTimerResult; I:Integer;
begin
  {$if defined(MSWINDOWS) and not defined(OpenGLES)}
  if FWaiting and FAllSubmitted and (FRetryCursor<0) and (FModel=Model) and
     (RendererCache<>nil) and RendererCache.WarmupLinksRunning then Exit(False);
  {$endif}
  Started:=Timer;
  { Group short cached steps into one loading update, with a hard
    iteration limit. Pending driver work yields immediately. }
  for I:=1 to 12 do begin
    FWaiting:=False;
    Result:=StepSlice(Viewport, Actor, Model, RiderScene, InstanceSource);
    if Result or FWaiting or (TimerSeconds(Timer,Started)>=0.012) then Exit;
  end;
end;

function TRiderShaderWarmup.StepSlice(Viewport: TCastleViewport;
  Actor, Model: TCastleTransform; RiderScene: TCastleScene;InstanceSource:TCastleTransform): Boolean;
var
  Target: TGLRenderToTexture;
  Box: TBox3D;
  Center, Size: TVector3;
  Extent: Single;
  OldProjection: TMatrix4;
  OldViewport: TRectangle;
  OldScissor: array[0..3] of GLint;
  OldDelta: TVector2Integer;
  OldOcclusion, OldMultisample, HadScissor: Boolean;
  OldModelVisible, OldModelExists, OldActorVisible, OldActorExists,TemporaryAttach:Boolean;
  OldInstancing:Boolean;
  OldShapeFilter: TRenderShapeFilter;
  Started,OriginalPoseRevision: QWord;
  SliceStart, WorkStart: TTimerResult;
  WarmStats: TResourceWarmupStats;
  OldProgram,OldVAO,OldBuffer,OldActive:GLint;
  OldTextures,OldArrays:array[0..7]of GLint;
  I:Integer;
  LocationPrefix:string;
  Source:ICastleRenderInstanceSource;Packet:ICastleRenderInstance;
  Parameters:ICastleInstanceParameters;
  ShapeIdentity:array of PtrUInt;
begin
  Result := True;
  if (Viewport = nil) or (Actor = nil) or (Model = nil) or
     (GLFeatures = nil) or not GLFeatures.Framebuffer then Exit;
  TemporaryAttach:=Actor.Parent=nil;
  Started := GetTickCount64;
  WorkStart:=Timer;
  if FModel <> Model then
  begin
    FModel := Model;
    FPass := 0;
    FShapeCursor:=0;FRetryCursor:=-1;FSliceSize:=16;FPacketKey:='';
    FFallbackKeys.Clear;
    FSelection.Clear;
    FSelection.Add(Model);
    if(InstanceSource<>nil)and Supports(InstanceSource,ICastleRenderInstanceSource,Source)then begin
      Packet:=Source.InstancePacket;
      if (Packet<>nil) and Supports(Packet,ICastleInstanceParameters,Parameters)and
        (Parameters.ParameterLayout<>nil)then begin
        SetLength(ShapeIdentity,Source.InstanceShapeCount);
        for I:=0 to High(ShapeIdentity)do ShapeIdentity[I]:=PtrUInt(Source.InstanceShape(I));
        if Length(ShapeIdentity)>0 then begin
          { Definitions own scene/layout/shape lifetimes. This warmup object
            belongs to the same population; it never outlives its assets. }
          FPacketKey:=IntToStr(PtrUInt(RiderScene))+':'+IntToStr(PtrUInt(Parameters.ParameterLayout))+':'+
            MD5Print(MD5Buffer(ShapeIdentity[0],Length(ShapeIdentity)*SizeOf(PtrUInt)));
          if FWarmedPackets.IndexOf(FPacketKey)>=0 then FPass:=RenderPassCount;
        end;
      end;
    end;
  end;
  if FPass >= RenderPassCount then Exit;
  LocationPrefix:='Shader warmup '+Model.Name+': ';
  FreezeDiagSetLocation(LocationPrefix+'save state');

  OldViewport := RenderContext.Viewport;
  OldProjection := RenderContext.ProjectionMatrix;
  OldDelta := RenderContext.ViewportDelta;
  HadScissor := glIsEnabled(GL_SCISSOR_TEST) <> 0;
  glGetIntegerv(GL_SCISSOR_BOX, @OldScissor[0]);
  OldOcclusion := Viewport.OcclusionCulling;
  OldInstancing:=UseCharacterInstancing;
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_VERTEX_ARRAY_BINDING,@OldVAO);
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);glGetIntegerv(GL_ACTIVE_TEXTURE,@OldActive);
  for I:=0 to High(OldTextures)do begin
    glActiveTexture(GL_TEXTURE0+I);glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldTextures[I]);
    glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY,@OldArrays[I]);
  end;
  glActiveTexture(OldActive);
    {$ifndef OpenGLES}  OldMultisample := glIsEnabled(GL_MULTISAMPLE) <> 0;{$endif}
  OldShapeFilter := nil;
  OriginalPoseRevision:=0;
  if RiderScene <> nil then
  begin
    OriginalPoseRevision:=RiderScene.RenderOptions.CachedAnimationRevision;
    { Warm the near face/hair as well as the distant rider. The camera LOD
      filter otherwise hides the mouth and defers its first draw to the ride.
      Bypassing it also keeps this synthetic camera out of the LOD history. }
    OldShapeFilter := RiderScene.OnRenderShapeFilter;
    RiderScene.OnRenderShapeFilter := @WarmupShapeFilter;
  end;
  { Runtime culling deliberately hides detached actors. A hidden model must
    still warm all its programs; otherwise FVisited stays zero and both
    passes falsely report completion, deferring links to first appearance. }
  OldModelVisible:=Model.Visible;OldModelExists:=Model.Exists;
  OldActorVisible:=Actor.Visible;OldActorExists:=Actor.Exists;
  Model.Visible:=True;Model.Exists:=True;Actor.Visible:=True;Actor.Exists:=True;
  if TemporaryAttach then Viewport.Items.Add(Actor);
  try
    { A visible group can later shrink to one CPU-posed actor and take the
      ordinary draw fallback. Warm both executable families, not only the
      singleton instancing deliberately enabled by resource preparation. }
    if FPass>=2 then UseCharacterInstancing:=False;
    FreezeDiagSetLocation(LocationPrefix+'create framebuffers');
    EnsureBuffers;
    Box := Model.WorldBoundingBox;
    if Box.IsEmpty then Exit;
    Center := Box.Center;
    Size := Box.Size;
    Extent := Max(1, Max(Size.X, Max(Size.Y, Size.Z)));
    FCamera.FromViewVectors(Center + Vector3(Extent, Extent * 0.6, Extent),
      Vector3(-1, -0.6, -1).Normalize, Vector3(0, 1, 0),
      OrthoProjectionMatrix(FloatRectangle(-Extent, -Extent, Extent * 2, Extent * 2), 0.01, Extent * 6));
    if FPass mod 2 = 0 then begin Target := FColor; FCamera.Target := rtScreen end
    else begin Target := FDepth; FCamera.Target := rtShadowMap end;
    { Capture through both vertex programs; a reused pose would leave the
      depth program's transform-feedback path uncompiled until the ride. }
    { Use a separate key for synthetic draws. Zero in a live scene means
      recapture every frame. Incrementing that zero permanently freezes
      the local CPU rider in the last pose seen during preparation. }
    if RiderScene<>nil then
      RiderScene.RenderOptions.CachedAnimationRevision:=High(QWord)-QWord(FSteps);
    Viewport.OcclusionCulling := False;
    { Ignore clipping only for this offscreen draw. FinalScissor includes
      parent scroll/viewport clips: restoring that intersection through
      ScissorEnable would install it as a persistent GLOBAL clip after the
      menu closes. Leave CGE's scissor stack untouched, just like a shadow
      atlas pass. InternalRenderSubset does not render UI. }
    glDisable(GL_SCISSOR_TEST);
    RenderContext.ViewportDelta := Vector2Integer(0, 0);
    {$ifndef OpenGLES}    if (FPass mod 2 = 0) and OldMultisample then glEnable(GL_MULTISAMPLE){$endif}
    {$ifndef OpenGLES}    else glDisable(GL_MULTISAMPLE);{$endif}
    FreezeDiagSetLocation(LocationPrefix+'begin offscreen target');
    Target.RenderBegin;
    try
      RenderContext.Viewport := Rectangle(0, 0, BufferSize, BufferSize);
      RenderContext.ProjectionMatrix := FCamera.Projection;
      repeat
        { The sliced traversal includes native LOD children and prepares the
          selected geometry and textures before drawing it. This applies to
          ordinary local models as well as shared instance packets. }
        SliceStart:=Timer;
        BeginResourceWarmup(IntToStr(FPass)+':ms'+IntToStr(Target.MultiSampling),
          NewVariantsPerStep,FFallbackKeys,FShapeCursor,FSliceSize,SliceBudgetMs
          {$if defined(MSWINDOWS) and not defined(OpenGLES)},False,FParallelLinks{$endif});
        try
          { Slice BEFORE collection/compilation. The draw budget is checked
            after linking and cannot bound an entire cold packet by itself.
            A warm/hidden slice may advance within this short CPU budget;
            an atomic cold driver link ends the step, without a GPU wait. }
          FreezeDiagSetLocation(LocationPrefix+'draw resource variants');
          Viewport.InternalRenderSubset(FCamera, FSelection, nil);
        finally WarmStats:=EndResourceWarmup end;
        Inc(FDraws,WarmStats.Draws);Inc(FConsidered,WarmStats.Considered);
        Inc(FReused,WarmStats.Reused);Inc(FDeferred,WarmStats.Deferred);
        {$if defined(MSWINDOWS) and not defined(OpenGLES)}
        FWaiting:=WarmStats.PendingLinks<>0;
        Inc(FPendingVisits,WarmStats.PendingLinks);
        {$endif}
        if (WarmStats.Draws>0) or FWaiting then glFlush;
        if WarmStats.Invalidated<>0 then begin
          FShapeCursor:=0;FRetryCursor:=-1;FSliceSize:=1;FPass:=0;FAllSubmitted:=False;Break;
        end;
        {$if defined(MSWINDOWS) and not defined(OpenGLES)}
        if FWaiting then begin
          { Independent shapes can submit their links while this range is
            pending. Always revisit the first incomplete range, including
            any draws that did not fit this time slice. Only a sweep with
            no deferred work may complete the pass. }
          if FRetryCursor<0 then begin FRetryCursor:=FShapeCursor;FAllSubmitted:=True end;
          if WarmStats.Deferred<>WarmStats.PendingLinks then FAllSubmitted:=False;
        end else
        {$endif}
        if WarmStats.Deferred<>0 then begin
          FSliceSize:=Max(1,FSliceSize div 2);
          Break;
        end;
        Inc(FShapeCursor,FSliceSize);
        if FWaiting then FSliceSize:=Max(FSliceSize,16)
        else if TimerSeconds(Timer,SliceStart)<0.002 then FSliceSize:=Min(64,FSliceSize*2);
        if Cardinal(FShapeCursor)>=WarmStats.SceneShapeCount then begin
          if FRetryCursor>=0 then begin
            FShapeCursor:=FRetryCursor;
            FRetryCursor:=-1;
            FWaiting:=True;
          end else begin
            FShapeCursor:=0;
            Inc(FPass);
          end;
          Break;
        end;
        if FWaiting then Break;
      until TimerSeconds(Timer,WorkStart)*1000>=SliceBudgetMs;
      { The warmup and the first visible draw use the same GL command queue.
        Ordering already guarantees readiness; a CPU wait after every tiny
        batch serialized all characters and stalled the loading UI. }
    finally
      FreezeDiagSetLocation(LocationPrefix+'end offscreen target');
      Target.RenderEnd;
    end;
    Result := FPass >= RenderPassCount;
    if Result and(FPacketKey<>'')then FWarmedPackets.Add(FPacketKey);
    Inc(FSteps);
  finally
    FreezeDiagSetLocation(LocationPrefix+'restore state');
    UseCharacterInstancing:=OldInstancing;
    if TemporaryAttach then Viewport.Items.Remove(Actor);
    Model.Visible:=OldModelVisible;Model.Exists:=OldModelExists;
    Actor.Visible:=OldActorVisible;Actor.Exists:=OldActorExists;
    if RiderScene<>nil then begin
      RiderScene.RenderOptions.CachedAnimationRevision:=OriginalPoseRevision;
      RiderScene.OnRenderShapeFilter:=OldShapeFilter;
    end;
    Viewport.OcclusionCulling := OldOcclusion;
    RenderContext.ProjectionMatrix := OldProjection;
    RenderContext.ViewportDelta := OldDelta;
    RenderContext.Viewport := OldViewport;
    glScissor(OldScissor[0], OldScissor[1], OldScissor[2], OldScissor[3]);
    if HadScissor then glEnable(GL_SCISSOR_TEST)
    else glDisable(GL_SCISSOR_TEST);
    {$ifndef OpenGLES}    if OldMultisample then glEnable(GL_MULTISAMPLE) else glDisable(GL_MULTISAMPLE);{$endif}
    glUseProgram(OldProgram);glBindVertexArray(OldVAO);glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);
    { The GL snapshot can contain an unmanaged program/VAO. Raw restoration
      must not leave CGE believing the last warmup mesh is still bound. }
    RenderContext.InvalidateProgramAndVaoBindings;
    for I:=0 to High(OldTextures)do begin
      glActiveTexture(GL_TEXTURE0+I);glBindTexture(GL_TEXTURE_2D,OldTextures[I]);
      glBindTexture(GL_TEXTURE_2D_ARRAY,OldArrays[I]);
    end;
    glActiveTexture(OldActive);
    FTotalMs := FTotalMs + GetTickCount64 - Started;
    FMaxMs := Max(FMaxMs, GetTickCount64 - Started);
    FreezeDiagSetLocation(LocationPrefix+'returned');
  end;
end;

procedure TRiderShaderWarmup.Finish;
begin
  ContextClose(nil);
end;

function TRiderShaderWarmup.CompletedPasses:Integer;
begin
  if FModel=nil then Result:=0 else Result:=FPass;
end;

function TRiderShaderWarmup.Diagnostics: TJSONObject;
begin
  Result := TJSONObject.Create(['steps', FSteps, 'draws', FDraws,
    'total_ms', Int64(FTotalMs), 'max_step_ms', Int64(FMaxMs),
    'shapes_considered', Int64(FConsidered), 'shared_variants_reused', Int64(FReused),
    'variants_deferred', Int64(FDeferred),'pending_link_visits',Int64(FPendingVisits)]);
end;

end.

unit GameCameraWarmup;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}
interface
uses Classes,CastleViewport,CastleTransform,CastleScene,CastleGLImages,
  CastleVectors,Osm3dCameraPrefetch,{$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif},fpjson,X3DNodes;
type
  TCameraScenePrepared=function(Scene:TCastleScene):Boolean of object;
  TSceneWarmupProgress=record
    Identity,Revision,ResourceRevision,EnvironmentRevision,Alive,Seen,FollowSeen,LastAttempt:QWord;
    Invalidations:Cardinal;
    Name:string;
    Pass:Integer;
    ShapeCursor,SliceSize,ShapeCount:Integer;
  end;
  { Post-render preparation. Does not update the world, render custom world
    caches, reparent live actors or change the primary viewing camera. }
  TCameraWarmup=class
  private
    FColor,FDepth:TGLRenderToTexture;
    FDepthTexture:TGLTextureId;
    FSelection:TCastleTransformList;
    FCamera:TRenderingCamera;
    FKeys:TStringList;
    FSerial,FVisit,FSceneInvalidations:QWord;
    FEnvironmentValid:Boolean;
    FInvalidatePending,FRenderConfigValid,FHeadlightOn:Boolean;
    FHeadlight:PtrUInt;
    FHeadlightMode:Integer;
    FSamples:Cardinal;
    FOwner:PtrUInt;
    FProgress:array of TSceneWarmupProgress;
    FCursor,FPass,FSceneCount:Integer;
    FLastFrame:Int64;
    FNextStepAt,FNextWorldAt,FNextResourcesAt:QWord;
    FWorldRequest,FResourceRequest:TCameraPrefetchRequest;
    FFollowWorldReady,FFollowResourcesReady:Boolean;
    FScenePrepared:TCameraScenePrepared;
    FResourcesInvalidated:TNotifyEvent;
    FDelegated,FDelegatedTiles:Integer;
    FWorldReady,FResourcesReady,FActorsReady:Boolean;
    FSteps,FDraws,FReused,FSkipped,FInterruptedSlices:QWord;
    FLastMS,FMaxMS,FWorldMS,FResourcesMS,FTotalMS:Double;
    FError:string;
    FSelectedScene:string;
    FSelectedIdentity,FSelectedRevision,FSelectedResourceRevision:QWord;
    FConsidered,FDeferred:Cardinal;
    FProjection:TMatrix4;
    procedure ContextClose(Sender:TObject);
    procedure EnsureBuffers;
    function WarmupShapeFilter(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
    function PrepareScenes(Viewport:TCastleViewport;const Request:TCameraPrefetchRequest;out FollowReady:Boolean):Boolean;
  public
    property ScenePrepared:TCameraScenePrepared read FScenePrepared write FScenePrepared;
    property ResourcesInvalidated:TNotifyEvent read FResourcesInvalidated write FResourcesInvalidated;
    constructor Create;
    destructor Destroy;override;
    procedure InvalidateResources;
    procedure Step(Viewport:TCastleViewport;ActorsReady:Boolean);
    function Ready(const Request:TCameraPrefetchRequest):Boolean;
    function Diagnostics:TJSONObject;
  end;
implementation
uses SysUtils,Math,CastleFrustum,CastleBoxes,CastleShapes,CastleRectangles,
  CastleProjection,CastleGLUtils,CastleRenderContext,CastleApplicationProperties,
  CastleInternalResourceWarmup,CastleTimeUtils,CastleLog,Osm3dProfiler,FreezeDiagLog,RiderLod,
  CastleShaderPreparation,CastleRenderOptions,GameBotShadow;
const WarmSize=32;ScenesPerStep=1;VariantsPerStep=32;
  InitialShapeSlice=64;MaxShapeSlice=256;ResourceBudgetMS=8;
type TSceneWarmAccess=class(TCastleScene);

function TCameraWarmup.WarmupShapeFilter(const Shape:TAbstractShapeNode;
  const Params:TRenderParams):Boolean;
begin
  { Compile all camera LODs, but never draw the wardrobe's deformation donors. }
  Result:=not RiderShapePermanentlyHidden(Shape);
end;

function OwnSceneBounds(Scene:TCastleScene):TBox3D;
var WasExisting:Boolean;
begin
  WasExisting:=Scene.Exists;
  try
    if not WasExisting then Scene.Exists:=True;
    Result:=TSceneWarmAccess(Scene).LocalBoundingBoxNoChildren.Transform(Scene.WorldTransform);
  finally
    if not WasExisting then Scene.Exists:=False;
  end;
end;
constructor TCameraWarmup.Create;
begin
  inherited;FLastFrame:=-1;
  FSelection:=TCastleTransformList.Create(False);FCamera:=TRenderingCamera.Create;
  FKeys:=NewResourceWarmupKeys;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;
destructor TCameraWarmup.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);ContextClose(nil);
  FSelection.Free;FCamera.Free;FKeys.Free;inherited;
end;
procedure TCameraWarmup.ContextClose(Sender:TObject);
begin
  FreeAndNil(FDepth);FreeAndNil(FColor);
  if FDepthTexture<>0 then glDeleteTextures(1,@FDepthTexture);FDepthTexture:=0;
  FSerial:=0;FCursor:=0;FPass:=0;FResourcesReady:=False;
  SetLength(FProgress,0);FVisit:=0;
  FEnvironmentValid:=False;FOwner:=0;
  FInvalidatePending:=False;FRenderConfigValid:=False;
  FWorldReady:=False;FActorsReady:=False;
  FLastFrame:=-1;FKeys.Clear;FSelection.Clear;
  FNextStepAt:=0;FNextWorldAt:=0;FNextResourcesAt:=0;
  FFollowWorldReady:=False;FFollowResourcesReady:=False;
  SetCameraFollowPrefetchReady(0,0,False);
  SetCameraPrefetchReady(0,0,False);
end;
procedure TCameraWarmup.InvalidateResources;
begin
  { Settings can change outside rendering. Defer GL resource disposal until
    Step has the active context, but revoke the ready certificate at once. }
  if not FInvalidatePending and Assigned(FResourcesInvalidated)then FResourcesInvalidated(Self);
  FInvalidatePending:=True;FResourcesReady:=False;
  SetCameraFollowPrefetchReady(0,0,False);
  SetCameraPrefetchReady(0,0,False);
end;
procedure TCameraWarmup.EnsureBuffers;
var Samples,OldTexture:GLint;
begin
  if FColor<>nil then Exit;
  try
  FColor:=TGLRenderToTexture.Create(WarmSize,WarmSize);FColor.Buffer:=tbNone;FColor.Stencil:=False;
  glGetIntegerv(GL_SAMPLES,@Samples);
  if(Samples>1)and GLFeatures.FBOMultiSampling then FColor.MultiSampling:=Samples;
  FColor.GLContextOpen;
  glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldTexture);glGenTextures(1,@FDepthTexture);
  try
    glBindTexture(GL_TEXTURE_2D,FDepthTexture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_DEPTH_COMPONENT24,WarmSize,WarmSize,0,GL_DEPTH_COMPONENT,GL_UNSIGNED_INT,nil);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
  finally glBindTexture(GL_TEXTURE_2D,OldTexture) end;
  FDepth:=TGLRenderToTexture.Create(WarmSize,WarmSize);FDepth.Buffer:=tbDepth;FDepth.Stencil:=False;
  FDepth.SetTexture(FDepthTexture,GL_TEXTURE_2D);FDepth.GLContextOpen;
  except
    ContextClose(nil);
    raise;
  end;
end;

function TCameraWarmup.PrepareScenes(Viewport:TCastleViewport;const Request:TCameraPrefetchRequest;out FollowReady:Boolean):Boolean;
var Frusta:array[0..CameraPrefetchMaxViews-1]of TFrustum;Vw:TCameraPrefetchView;
    SelectionFollow:Boolean;
    Count,I,J,N,Prepared,SliceStart,SliceCount,NextSlice:Integer;SelectionAttempt:QWord;
    EnvironmentChanged:Boolean;
    SliceStarted:TTimerResult;SliceMS:Double;
    Box,B:TBox3D;Center,Size:TVector3;Extent:Single;
    Scene:TCastleScene;Target:TGLRenderToTexture;Stats:TResourceWarmupStats;
    Filters:array[0..ScenesPerStep-1]of TRenderShapeFilter;
    Visible,Exists:array[0..ScenesPerStep-1]of Boolean;
  function ProgressIndex(const AScene:TCastleScene;Delegated:Boolean=False):Integer;
  var K:Integer;Id,Revision,Resources:QWord;
  begin
    Id:=AScene.InternalSnapshotIdentity;
    { All LOD levels are warmed, so changing the current camera LOD must not
      restart a partially visited scene. Switch/visibility/tree edits must. }
    if Delegated then begin Revision:=0;Resources:=0 end
    else begin
      Revision:=AScene.InternalAllLodShapesHash;
      { The depth proxy writes coordinates on every animated pose. This
        bumps CGE's resource revision even though its single material and
        program are immutable. Restart on activation or a graph change,
        never between the two warm-up passes of the same active proxy. }
      if AScene is TBotShadow then Resources:=Ord(TBotShadow(AScene).Active)
      else Resources:=AScene.InternalResourceRevision;
    end;
    for K:=0 to High(FProgress)do
      if FProgress[K].Identity=Id then begin
        Result:=K;
        if (FProgress[K].Revision<>Revision) or
          (FProgress[K].ResourceRevision<>Resources) then begin
          if not Delegated and(FProgress[K].FollowSeen<>0)then SetCameraFollowPrefetchReady(0,0,False);
          FProgress[K].Revision:=Revision;FProgress[K].Pass:=0;
          FProgress[K].ResourceRevision:=Resources;
          FProgress[K].ShapeCursor:=0;FProgress[K].ShapeCount:=0;
          FProgress[K].SliceSize:=InitialShapeSlice;
          Inc(FProgress[K].Invalidations);
          Inc(FSceneInvalidations);
        end;
        FProgress[K].Alive:=FVisit;
        Exit;
      end;
    Result:=Length(FProgress);SetLength(FProgress,Result+1);
    FProgress[Result].Identity:=Id;FProgress[Result].Revision:=Revision;
    FProgress[Result].ResourceRevision:=Resources;
    FProgress[Result].Name:=AScene.ClassName+':'+AScene.Name;
    if AScene.RootNode<>nil then FProgress[Result].Name:=FProgress[Result].Name+':'+AScene.RootNode.X3DName;
    FProgress[Result].Pass:=0;FProgress[Result].Alive:=FVisit;
    FProgress[Result].ShapeCursor:=0;FProgress[Result].SliceSize:=InitialShapeSlice;
    FProgress[Result].ShapeCount:=0;
  end;
  procedure UpdateReady;
  var K:Integer;
  begin
    FCursor:=0;FResourcesReady:=True;FollowReady:=Request.HasFollow;
    for K:=0 to High(FProgress)do begin
      if(FProgress[K].Seen=FVisit)then begin
        if FProgress[K].Pass=2 then Inc(FCursor)else FResourcesReady:=False;
      end;
      if(FProgress[K].FollowSeen=FVisit)and(FProgress[K].Pass<>2)then FollowReady:=False;
    end;
    Result:=FResourcesReady;
  end;
  procedure Visit(T:TCastleTransform);
  var K,L,P:Integer;Candidate,FollowCandidate,Delegated:Boolean;Bounds:TBox3D;Env:QWord;
  begin
    { Front-layer helpers are camera-independent overlays, not world
      geometry. In particular a disabled physics debug sphere must not
      acquire resources because a future camera happens to cover it.
      Keep hidden WORLD actors eligible: their visibility is managed by
      the current camera and they may be needed at the requested view. }
    if T.RenderLayer=rlFront then Exit;
    { A streamed scene may be attached before main publishes its loaded graph.
      Do not read bounds, enable, or traverse that graph until the map has
      published it on the main thread. This also excludes failed mounts. }
    if(T is TProfiledScene)and not TProfiledScene(T).MountReadyForRender then Exit;
    if T is TCastleScene then begin
      Delegated:=Assigned(FScenePrepared)and FScenePrepared(TCastleScene(T));
      P:=ProgressIndex(TCastleScene(T),Delegated);
      if Delegated then begin
        { The owner has prepared the permitted shader variants. Streaming
          tiles still require the map's world readiness check. Continue
          into child scenes, which can have independent resources. }
        if T is TProfiledScene then Inc(FDelegatedTiles);
        FProgress[P].Pass:=2;Inc(FDelegated);
        Candidate:=True;FollowCandidate:=Request.HasFollow;
      end else begin
        Env:=TCastleScene(T).InternalWarmupEnvironmentRevision;
        if Env<>FProgress[P].EnvironmentRevision then begin
          if(Env<>0)or(FProgress[P].EnvironmentRevision<>0)then EnvironmentChanged:=True;
          FProgress[P].EnvironmentRevision:=Env;
        end;
        Bounds:=OwnSceneBounds(TCastleScene(T));Candidate:=False;FollowCandidate:=False;
        if not Bounds.IsEmpty then for L:=0 to CameraPrefetchTotalViews(Request)-1 do
          if Frusta[L].Box3DCollisionPossibleSimple(Bounds)then begin
            if L<CameraPrefetchViewCount then Candidate:=True else FollowCandidate:=True;
          end;
      end;
      if Candidate then begin FProgress[P].Seen:=FVisit;Inc(Count) end;
      if FollowCandidate then FProgress[P].FollowSeen:=FVisit;
      if Candidate or FollowCandidate then begin
        if FProgress[P].Pass<2 then begin
          { Finish an already started scene before starting another one.
            A changing neighbour must not restart the whole roster. }
          if (FollowCandidate and not SelectionFollow)or
            ((FollowCandidate=SelectionFollow)and((FProgress[P].Pass>FPass)or
            ((FProgress[P].Pass=FPass)and(FProgress[P].LastAttempt<SelectionAttempt))))then begin
            SelectionFollow:=FollowCandidate;
            FPass:=FProgress[P].Pass;FSelection.Clear;
            SelectionAttempt:=FProgress[P].LastAttempt;
          end;
          if(FollowCandidate=SelectionFollow)and(FProgress[P].Pass=FPass)and(FSelection.Count<ScenesPerStep)then
            FSelection.Add(T);
        end;
      end;
    end;
    for K:=0 to T.Count-1 do Visit(T.Items[K]);
  end;
begin
  Result:=False;FollowReady:=False;SelectionFollow:=False;FDelegated:=0;FDelegatedTiles:=0;FSelection.Clear;Count:=0;Prepared:=0;FPass:=-1;Inc(FVisit);
  FSelectedScene:='';FSelectedIdentity:=0;FSelectedRevision:=0;
  FConsidered:=0;FDeferred:=0;
  SelectionAttempt:=High(QWord);
  EnvironmentChanged:=False;
  try
  for I:=0 to CameraPrefetchTotalViews(Request)-1 do begin
    Vw:=CameraPrefetchView(Request,I);
    Frusta[I].Init(Request.Projection*LookDirMatrix(Vw.Position,Vw.Direction,Vw.Up));
  end;
  Visit(Viewport.Items);
  FSceneCount:=Count;
  { Projection, framing and a new shot do not unload GPU resources. Retain
    progress for live scenes outside this request; only current candidates
    participate in readiness. Never retain a scene pointer across frames. }
  I:=0;
  while I<Length(FProgress)do
    if FProgress[I].Alive<>FVisit then begin
      if FProgress[I].EnvironmentRevision<>0 then EnvironmentChanged:=True;
      FProgress[I]:=FProgress[High(FProgress)];
      SetLength(FProgress,Length(FProgress)-1);
    end else Inc(I);
  if FEnvironmentValid and EnvironmentChanged then begin
    for I:=0 to High(FProgress)do begin
      FProgress[I].Pass:=0;FProgress[I].ShapeCursor:=0;
      FProgress[I].ShapeCount:=0;FProgress[I].SliceSize:=InitialShapeSlice;
    end;
    FSelection.Clear;FResourcesReady:=False;FollowReady:=False;
    SetCameraFollowPrefetchReady(0,0,False);
    if Assigned(FResourcesInvalidated)then FResourcesInvalidated(Self);
    Exit(False);
  end;
  FEnvironmentValid:=True;
  UpdateReady;
  if FResourcesReady and(not Request.HasFollow or FollowReady)then begin FPass:=0;Exit(True) end;
  N:=FSelection.Count;
  if N=0 then Exit(FResourcesReady);
  Assert(N=1); { one independent scene cursor per warmup scope }
  J:=ProgressIndex(TCastleScene(FSelection[0]));
  SliceStart:=FProgress[J].ShapeCursor;SliceCount:=FProgress[J].SliceSize;
  FreezeDiagSetLocation('Camera warmup: create framebuffers');
  EnsureBuffers;Box:=TBox3D.Empty;
  for I:=0 to N-1 do begin
    Scene:=TCastleScene(FSelection[I]);B:=OwnSceneBounds(Scene);
    J:=ProgressIndex(Scene);FProgress[J].LastAttempt:=FVisit;
    FSelectedScene:=FProgress[J].Name;FSelectedIdentity:=FProgress[J].Identity;
    FSelectedRevision:=FProgress[J].Revision;
    FSelectedResourceRevision:=FProgress[J].ResourceRevision;
    if Box.IsEmpty then Box:=B else Box.Include(B);
    Filters[I]:=Scene.OnRenderShapeFilter;Visible[I]:=Scene.Visible;Exists[I]:=Scene.Exists;
    Inc(Prepared);
    Scene.OnRenderShapeFilter:=@WarmupShapeFilter;Scene.Visible:=True;Scene.Exists:=True;
  end;
    Center:=Box.Center;Size:=Box.Size;Extent:=Max(1,Max(Size.X,Max(Size.Y,Size.Z)));
    { A small orthographic resource pass covers the whole selected geometry,
      including surfaces occluded in the current view. Same material programs. }
    FCamera.FromViewVectors(Center+Vector3(Extent,Extent*0.6,Extent),
      Vector3(-1,-0.6,-1).Normalize,Vector3(0,1,0),
      OrthoProjectionMatrix(FloatRectangle(-Extent,-Extent,Extent*2,Extent*2),0.01,Extent*6));
    if FPass=0 then begin Target:=FColor;FCamera.Target:=rtScreen end
    else begin Target:=FDepth;FCamera.Target:=rtShadowMap end;
    FreezeDiagSetLocation('Camera warmup: begin offscreen target');
    Target.RenderBegin;
    try
      RenderContext.Viewport:=Rectangle(0,0,WarmSize,WarmSize);
      RenderContext.ProjectionMatrix:=FCamera.Projection;
      { Limit shapes before texture/array/VBO/program preparation, not only
        the final draw. A scene-wide pass previously revisited thousands of
        known variants and caused repeated half-second stalls. }
      SliceStarted:=Timer;
      BeginResourceWarmup(IntToStr(FPass)+':ms'+IntToStr(Target.MultiSampling),
        VariantsPerStep,FKeys,SliceStart,SliceCount,ResourceBudgetMS,True);
      try
        FreezeDiagSetLocation('Camera warmup: draw resources '+FSelectedScene);
        Viewport.InternalRenderSubset(FCamera,FSelection,nil,True,True);
      finally Stats:=EndResourceWarmup end;
      SliceMS:=TimerSeconds(Timer,SliceStarted)*1000;
      FConsidered:=Stats.Considered;FDeferred:=Stats.Deferred;
      Inc(FDraws,Stats.Draws);Inc(FReused,Stats.Reused);
      Inc(FInterruptedSlices,Stats.Invalidated);
      CountCameraPrefetch(cpResources,Stats.Deferred,Stats.Draws,Stats.Reused);
      Scene:=TCastleScene(FSelection[0]);J:=ProgressIndex(Scene);
      { Do not certify a replaced scene using the old traversal's ordinal. }
      if (FProgress[J].Revision=FSelectedRevision) and
        (FProgress[J].ResourceRevision=FSelectedResourceRevision) and (FProgress[J].Pass=FPass) then begin
        FProgress[J].ShapeCount:=Stats.SceneShapeCount;
        NextSlice:=SliceCount;
        if Stats.BudgetExpired then
          NextSlice:=Max(1,Min(SliceCount div 2,
            Trunc(SliceCount*ResourceBudgetMS/Max(1.0,SliceMS))))
        else if (Stats.Deferred=0) and (SliceMS<ResourceBudgetMS*0.5) then
          NextSlice:=Min(MaxShapeSlice,SliceCount*2);
        FProgress[J].SliceSize:=NextSlice;
        if Stats.Deferred=0 then begin
          FProgress[J].ShapeCursor:=Min(FProgress[J].ShapeCount,SliceStart+SliceCount);
          if FProgress[J].ShapeCursor>=FProgress[J].ShapeCount then begin
            FProgress[J].Pass:=FPass+1;FProgress[J].ShapeCursor:=0;
          end;
        end;
      end;
      if Stats.Draws>0 then glFlush;
    finally
      FreezeDiagSetLocation('Camera warmup: end offscreen target');
      Target.RenderEnd;
    end;
    UpdateReady;
  finally
    for I:=Prepared-1 downto 0 do begin
      Scene:=TCastleScene(FSelection[I]);Scene.OnRenderShapeFilter:=Filters[I];
      Scene.Visible:=Visible[I];Scene.Exists:=Exists[I];
    end;
    { No scene/shape pointer survives a frame or tile eviction. }
    FSelection.Clear;
  end;
end;

function SamePreparedCorridor(const A,B:TCameraPrefetchRequest;Follow:Boolean):Boolean;
var I:Integer;X,Y:TCameraPrefetchView;
begin
  Result:=False;
  if(A.Owner<>B.Owner)or(A.Owner=0)or(Follow and(not A.HasFollow or not B.HasFollow))or
    ((not Follow)and(A.RearLiftTransition<>B.RearLiftTransition))or
    not CompareMem(@A.Projection,@B.Projection,SizeOf(A.Projection))then Exit;
  for I:=0 to CameraPrefetchViewCount-1 do begin
    if Follow then begin X:=A.FollowViews[I];Y:=B.FollowViews[I] end
    else begin X:=A.Views[I];Y:=B.Views[I] end;
    if((X.Position-Y.Position).Length>4)or(TVector3.DotProduct(X.Direction,Y.Direction)<0.99)then Exit;
  end;
  Result:=True;
end;

procedure TCameraWarmup.Step(Viewport:TCastleViewport;ActorsReady:Boolean);
var R:TCameraPrefetchRequest;OldViewport:TRectangle;OldProjection:TMatrix4;OldDelta:TVector2Integer;
    OldScissor:array[0..3]of GLint;HadScissor,OldOcclusion:Boolean;
    OldProgram,OldVAO,OldBuffer,OldActive:GLint;
    Textures,Arrays:array[0..7]of GLint;I:Integer;Started,PartStarted:TTimerResult;
    Tick:QWord;WorldDue,ResourcesDue:Boolean;
    Headlight:TAbstractLightNode;HeadlightOn:Boolean;
    {$ifndef OpenGLES}OldMultisample:Boolean;{$endif}
begin
  if(Viewport=nil)or(Viewport.Camera=nil)or not Viewport.Exists or
    not ReadCameraPrefetch(PtrUInt(Viewport.Camera),R)then Exit;
  if(GLFeatures=nil)or not GLFeatures.Framebuffer then Exit;
  Headlight:=Viewport.Items.InternalHeadlight;
  HeadlightOn:=(Headlight<>nil) and Headlight.IsOn;
  if FRenderConfigValid and
    ((FHeadlight<>PtrUInt(Headlight)) or (FHeadlightOn<>HeadlightOn) or
     (FHeadlightMode<>Ord(Viewport.Items.UseHeadlight)) or
     (FSamples<>GLFeatures.CurrentMultiSampling)) then InvalidateResources;
  if FInvalidatePending then ContextClose(nil);
  FHeadlight:=PtrUInt(Headlight);FHeadlightOn:=HeadlightOn;
  FHeadlightMode:=Ord(Viewport.Items.UseHeadlight);FSamples:=GLFeatures.CurrentMultiSampling;
  FRenderConfigValid:=True;
  if FLastFrame=TFramesPerSecond.RenderFrameId then Exit;
  FLastFrame:=TFramesPerSecond.RenderFrameId;FActorsReady:=ActorsReady;
  if FOwner<>R.Owner then begin
    SetLength(FProgress,0);FEnvironmentValid:=False;FOwner:=R.Owner;
  end;
  if(FSerial<>R.Serial)or not CompareMem(@FProjection,@R.Projection,SizeOf(FProjection))then begin
    FSerial:=R.Serial;FCursor:=0;FPass:=0;FResourcesReady:=False;FError:='';FProjection:=R.Projection;
    SetCameraPrefetchReady(R.Owner,R.Serial,False);
  end;
  if not ActorsReady then begin
    SetCameraPrefetchReady(R.Owner,R.Serial,False);
    SetCameraFollowPrefetchReady(R.Owner,R.Serial,False);
  end;
  { Preparation is speculative work, not a second render on every frame.
    Budget unfinished work by its
    measured wall cost. A new moving request must not bypass this budget.
    No GL queries or scene walks on the frames between preparation steps. }
  Tick:=GetTickCount64;
  WorldDue:=Tick>=FNextWorldAt;ResourcesDue:=Tick>=FNextResourcesAt;
  if not WorldDue and not ResourcesDue then begin Inc(FSkipped);Exit end;
  Started:=Timer;OldViewport:=RenderContext.Viewport;OldProjection:=RenderContext.ProjectionMatrix;
  OldDelta:=RenderContext.ViewportDelta;OldOcclusion:=Viewport.OcclusionCulling;
  HadScissor:=glIsEnabled(GL_SCISSOR_TEST)<>0;glGetIntegerv(GL_SCISSOR_BOX,@OldScissor[0]);
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_VERTEX_ARRAY_BINDING,@OldVAO);
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);glGetIntegerv(GL_ACTIVE_TEXTURE,@OldActive);
  for I:=0 to High(Textures)do begin
    glActiveTexture(GL_TEXTURE0+I);glGetIntegerv(GL_TEXTURE_BINDING_2D,@Textures[I]);
    glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY,@Arrays[I]);
  end;
  glActiveTexture(GL_TEXTURE0);
  {$ifndef OpenGLES}OldMultisample:=glIsEnabled(GL_MULTISAMPLE)<>0;{$endif}
  try
    glDisable(GL_SCISSOR_TEST);Viewport.OcclusionCulling:=False;RenderContext.ViewportDelta:=Vector2Integer(0,0);
    try
      FWorldMS:=0;FResourcesMS:=0;
      if WorldDue then begin
        PartStarted:=Timer;
        FreezeDiagSetLocation('Camera warmup: prepare world');
        FWorldReady:=PrepareCameraPrefetch(R.Owner,FFollowWorldReady);FWorldRequest:=R;
        FWorldMS:=TimerSeconds(Timer,PartStarted)*1000;
        FNextWorldAt:=GetTickCount64+QWord(EnsureRange(Round(FWorldMS*24),25,5000));
      end;
      if ResourcesDue then begin
        PartStarted:=Timer;
        FreezeDiagSetLocation('Camera warmup: prepare scenes');
        FResourcesReady:=PrepareScenes(Viewport,R,FFollowResourcesReady);FResourceRequest:=R;
        FResourcesMS:=TimerSeconds(Timer,PartStarted)*1000;
        FNextResourcesAt:=GetTickCount64+QWord(EnsureRange(Round(FResourcesMS*49),16,5000));
      end;
      SetCameraPrefetchReady(R.Owner,R.Serial,FWorldReady and FResourcesReady and ActorsReady and
        SamePreparedCorridor(FWorldRequest,R,False)and SamePreparedCorridor(FResourceRequest,R,False));
      { Extending an unprepared tail does not erase previously prepared return
        coverage. Resource/context/config changes revoke it explicitly. }
      if FFollowWorldReady and FFollowResourcesReady and ActorsReady and
        SamePreparedCorridor(FWorldRequest,R,True)and SamePreparedCorridor(FResourceRequest,R,True)then
        SetCameraFollowPrefetchReady(R.Owner,R.Serial,True);
    except on E:Exception do begin
      if E is EShaderPreparationRequired then raise;
      SetCameraPrefetchReady(R.Owner,R.Serial,False);
      SetCameraFollowPrefetchReady(R.Owner,R.Serial,False);
      if FError<>E.Message then begin FError:=E.Message;WriteLnLog('Camera warmup',FError) end;
    end end;
  finally
    FreezeDiagSetLocation('Camera warmup: restore state');
    Viewport.OcclusionCulling:=OldOcclusion;
    RenderContext.ProjectionMatrix:=OldProjection;RenderContext.ViewportDelta:=OldDelta;RenderContext.Viewport:=OldViewport;
    glScissor(OldScissor[0],OldScissor[1],OldScissor[2],OldScissor[3]);
    if HadScissor then glEnable(GL_SCISSOR_TEST)else glDisable(GL_SCISSOR_TEST);
    {$ifndef OpenGLES}if OldMultisample then glEnable(GL_MULTISAMPLE)else glDisable(GL_MULTISAMPLE);{$endif}
    glUseProgram(OldProgram);glBindVertexArray(OldVAO);glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);
    RenderContext.InvalidateProgramAndVaoBindings;
    for I:=0 to High(Textures)do begin
      glActiveTexture(GL_TEXTURE0+I);glBindTexture(GL_TEXTURE_2D,Textures[I]);glBindTexture(GL_TEXTURE_2D_ARRAY,Arrays[I]);
    end;glActiveTexture(OldActive);
    Inc(FSteps);FLastMS:=TimerSeconds(Timer,Started)*1000;FMaxMS:=Max(FMaxMS,FLastMS);
    FTotalMS:=FTotalMS+FLastMS;
    FNextStepAt:=Min(FNextWorldAt,FNextResourcesAt);
    FreezeDiagSetLocation('Camera warmup: returned');
  end;
end;
function TCameraWarmup.Ready(const Request:TCameraPrefetchRequest):Boolean;
begin
  if GetEnvironmentVariable('REZVIVO_CAMERA_PREFETCH')='0' then Exit(True);
  if Request.FollowOnly then Result:=CameraFollowPrefetchReady(Request)
  else Result:=CameraPrefetchReady(Request.Owner,Request.Serial);
end;
function TCameraWarmup.Diagnostics:TJSONObject;
var Pending:TJSONArray;I:Integer;R:TCameraPrefetchRequest;HaveRequest:Boolean;
begin
  HaveRequest:=ReadCameraPrefetch(FOwner,R);
  Result:=TJSONObject.Create(['serial',Int64(FSerial),'world_ready',FWorldReady,
    'world_pending',CameraPrefetchPendingHandlers,
    'follow_world_ready',FFollowWorldReady,'follow_resources_ready',FFollowResourcesReady,
    'follow_ready',HaveRequest and CameraFollowPrefetchReady(R),
    'delegated_scenes',FDelegated,'delegated_tiles',FDelegatedTiles,
    'actors_ready',FActorsReady,'resources_ready',FResourcesReady,'scenes',FSceneCount,
    'scene_cursor',FCursor,'pass',FPass,'steps',Int64(FSteps),'draws',Int64(FDraws),
    'reused',Int64(FReused),'last_ms',FLastMS,'max_ms',FMaxMS,
    'world_ms',FWorldMS,'resources_ms',FResourcesMS,
    'total_ms',FTotalMS,'skipped_frames',Int64(FSkipped),
    'scene_invalidations',Int64(FSceneInvalidations),
    'interrupted_slices',Int64(FInterruptedSlices),
    'selected_scene',FSelectedScene,'selected_identity',Int64(FSelectedIdentity),
    'selected_revision',Int64(FSelectedRevision),'considered',Int64(FConsidered),
    'deferred',Int64(FDeferred),
    'due_in_ms',Int64(FNextStepAt)-Int64(GetTickCount64),'error',FError]);
  Pending:=TJSONArray.Create;
  for I:=0 to High(FProgress)do if ((FProgress[I].Seen=FVisit)or(FProgress[I].FollowSeen=FVisit)) and (FProgress[I].Pass<2) then
    Pending.Add(TJSONObject.Create(['id',Int64(FProgress[I].Identity),
      'name',FProgress[I].Name,'revision',Int64(FProgress[I].Revision),
      'for_follow',FProgress[I].FollowSeen=FVisit,
      'resource_revision',Int64(FProgress[I].ResourceRevision),
      'pass',FProgress[I].Pass,'shape_cursor',FProgress[I].ShapeCursor,
      'shape_count',FProgress[I].ShapeCount,'slice_size',FProgress[I].SliceSize,
      'invalidations',Int64(FProgress[I].Invalidations)]));
  Result.Add('pending_scenes',Pending);
end;
end.

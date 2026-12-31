unit Osm3dSceneViewport;

{$I castleconf.inc}

interface

uses Classes, CastleViewport, CastleTransform, CastleTimeUtils,
  CastleInternalShapesRenderer, Osm3dRtxShadow;

type
  { One camera pass. This sequence is common to a live world and a cached
    world. The subclass chooses a colour/depth source; only this class
    may move actors from the main colour pass to the final lit pass. }
  TOsmSceneViewport = class abstract(TCastleViewport)
  private
    {$ifndef OpenGLES}
    FAutoPoseRanges,FDensePoseBatch:Boolean;
    {$endif}
    FScreenStats:TRenderStatistics;
    FScreenFrames:QWord;
    procedure RenderWorldColour(const Params:TRenderParams;UseCache:Boolean);
  protected
    FRtx:TRtxShadow;
    FNativePosePrograms,FUseSharedActorPoses,FRidersCollected:Boolean;
    FScreenRiders:TCastleTransformList;
    FRiderCollector,FDeferredBlending:TShapesCollector;
    procedure RenderBaseScene(const Params:TRenderParams);
    procedure RenderFromView3D(const Params:TRenderParams);override;
    function BeginScreenFrame(const Params:TRenderParams;out Started:TTimerResult):Boolean;virtual;abstract;
    function PrepareLighting(const Params:TRenderParams;UseCache:Boolean):Boolean;virtual;abstract;
    procedure DrawWorldColour(const Params:TRenderParams;UseCache:Boolean);virtual;abstract;
    procedure DrawScreenDepth(const Params:TRenderParams);virtual;abstract;
    procedure SaveWorldShadows(const Params:TRenderParams);virtual;abstract;
    procedure DrawScreenForeground(const Params:TRenderParams);virtual;abstract;
    procedure EndScreenFrame(const Started:TTimerResult);virtual;abstract;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    { CGE also uses the viewport for auxiliary and shadow passes.
      Publish only completed camera frames for the in-game diagnostics. }
    property ScreenStatistics:TRenderStatistics read FScreenStats;
    property ScreenFrames:QWord read FScreenFrames;
    property Rtx:TRtxShadow read FRtx write FRtx;
    property NativePosePrograms:Boolean read FNativePosePrograms write FNativePosePrograms;
  end;

implementation

uses SysUtils, CastleRenderOptions, CastleRendererInternalShader,
  CastleInternalResourceWarmup, CastleInstanceDeformation,
  Osm3dRiderShadow, Osm3dRtxScreenState, RiderScreenLighting;

type
  TPosePolicy=record
    Exclusive, Cache, Required, ExportRanges, Pool:Boolean;
  end;

procedure SavePosePolicy(out Policy:TPosePolicy);
begin
  Policy.Exclusive:=RtxScreenExclusive;
  Policy.Cache:=UseCachedRiderMeshes;
  Policy.Required:=RequireDeformedMeshBuffers;
  Policy.ExportRanges:=ExportInstancePoseRanges;
  Policy.Pool:=UseCharacterDeformationCache;
end;

procedure RestorePosePolicy(const Policy:TPosePolicy);
begin
  RtxScreenExclusive:=Policy.Exclusive;
  UseCachedRiderMeshes:=Policy.Cache;
  RequireDeformedMeshBuffers:=Policy.Required;
  ExportInstancePoseRanges:=Policy.ExportRanges;
  UseCharacterDeformationCache:=Policy.Pool;
end;

constructor TOsmSceneViewport.Create(AOwner:TComponent);
begin
  inherited;
  FUseSharedActorPoses:=GetEnvironmentVariable('REZVIVO_RTX_CHARACTER_INSTANCES')<>'0';
  {$ifndef OpenGLES}
  FAutoPoseRanges:=GetEnvironmentVariable('REZVIVO_RTX_CHARACTER_INSTANCES')='';
  {$endif}
  FDeferredBlending:=TShapesCollector.Create(True);
  FRiderCollector:=TShapesCollector.Create(True);
  FScreenRiders:=TCastleTransformList.Create(False);
end;

destructor TOsmSceneViewport.Destroy;
begin
  FDeferredBlending.Free;
  FRiderCollector.Free;
  FScreenRiders.Free;
  inherited;
end;

procedure TOsmSceneViewport.RenderBaseScene(const Params:TRenderParams);
begin
  { Depth-only and partial cache draws must not re-enter the camera pipeline. }
  inherited RenderFromView3D(Params);
end;

procedure TOsmSceneViewport.RenderWorldColour(const Params:TRenderParams;UseCache:Boolean);
var Collector,Saved:TShapesCollector;Hidden:Integer;
begin
  { Blended objects write no receiver depth. If composited before the
    screen shadow they inherit shadows from the wall or road behind them.
    Keep the order identical as the last visible rider leaves the view. }
  if not RtxScreenExclusive then begin
    DrawWorldColour(Params,UseCache);
    Exit;
  end;
  Collector:=TShapesCollector(Params.Collector);
  Saved:=Collector.DeferredBlending;
  Hidden:=0;
  try
    { CollectRiderScreenReceivers emits only visible roots. They must stay
      visible in both depth variants, but receive colour exactly once. }
    while Hidden<FScreenRiders.Count do begin
      FScreenRiders[Hidden].Visible:=False;
      Inc(Hidden);
    end;
    Collector.DeferredBlending:=FDeferredBlending;
    DrawWorldColour(Params,UseCache);
  finally
    Collector.DeferredBlending:=Saved;
    while Hidden>0 do begin
      Dec(Hidden);
      FScreenRiders[Hidden].Visible:=True;
    end;
  end;
end;

procedure TOsmSceneViewport.RenderFromView3D(const Params:TRenderParams);
var Saved:TPosePolicy; SavedOcclusion,UseCache,Deferred:Boolean;
    Started:TTimerResult;
begin
  if Params.RenderingCamera.Target<>rtScreen then begin
    RenderBaseScene(Params);
    Exit;
  end;
  SavePosePolicy(Saved);
  SavedOcclusion:=OcclusionCulling;
  try
    RtxScreenExclusive:=(FRtx<>nil) and FRtx.ScreenShadows and not FRtx.ReflectionOnly;
    if RtxScreenExclusive or FNativePosePrograms then begin
      UseCachedRiderMeshes:=True;
      RequireDeformedMeshBuffers:=True;
      ExportInstancePoseRanges:=FUseSharedActorPoses;
      {$ifndef OpenGLES}
      { Both paths are compiled during resource warmup. Keep the same
        selection for depth, colour and ray input throughout this frame.
        Only the native screen pass exports ranges to the ray collector. }
      if FAutoPoseRanges and RtxScreenExclusive and not ResourceWarmupActive and FRtx.ScreenReady then begin
        FDensePoseBatch:=FRtx.PreferSharedPoseRanges(FDensePoseBatch);
        ExportInstancePoseRanges:=FDensePoseBatch;
      end;
      {$endif}
      if ExportInstancePoseRanges then UseCharacterDeformationCache:=True;
    end;
    if ResourceWarmupActive then begin
      { A tiny material probe must not resize targets or change history. }
      SyncScreenShadowReceivers;
      RenderBaseScene(Params);
      Exit;
    end;

    UseCache:=BeginScreenFrame(Params,Started);
    try
      FRidersCollected:=False;
      FScreenRiders.Clear;
      FDeferredBlending.Clear;
      ClearRtxScreenShadow;
      SyncScreenShadowReceivers;
      Deferred:=PrepareLighting(Params,UseCache);
      if (FRtx<>nil) and not Deferred then FRtx.RenderScreenShadows(Params,@DrawScreenDepth);
      SyncScreenShadowReceivers;
      if RtxScreenExclusive and RiderScreenLightingEnabled and FRtx.ScreenReady then
        CollectRiderScreenReceivers(FRtx.DynamicCasters,FScreenRiders);
      RenderWorldColour(Params,UseCache);
      if Deferred then begin
        FRtx.RenderScreenShadows(Params,@DrawScreenDepth);
        SaveWorldShadows(Params);
      end;
      if RtxScreenExclusive then begin
        FRtx.CompositeScreenShadows;
        DrawScreenForeground(Params);
      end;
      FScreenStats:=Params.Statistics;
      Inc(FScreenFrames);
    finally
      FRidersCollected:=False;
      FRiderCollector.Clear;
      ClearRtxScreenShadow;
      EndScreenFrame(Started);
    end;
  finally
    RestorePosePolicy(Saved);
    OcclusionCulling:=SavedOcclusion;
    SyncScreenShadowReceivers;
  end;
end;

end.

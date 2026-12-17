unit GamePerformanceProbe;
{$ifdef ANDROID}{$define OpenGLES}{$endif}

{$mode objfpc}{$H+}

interface

uses Classes, fpjson, CastleUIControls, CastleTimeUtils, CastleGLUtils,
  Osm3dGpuTimer, Osm3dGpuPipelineStats, GameFrameStatistics, GameShaderInvocationAudit;

type
  { Explicit MCP measurement only. No file IO, waits or GPU readbacks that
    wait for completion. BeforeRender precedes all drawing; this topmost
    control's Render closes the query after the world's and HUD's rendering.
    GPU timestamps measure elapsed time, including possible GPU idle time
    while the CPU prepares rendering. Results are assigned to the window in
    which their asynchronous read completes, not necessarily their draw window. }
  TGamePerformanceProbe = class(TCastleUserInterface)
  private
    FTimer: TAsyncGpuTimer;
    FPipeline:TAsyncPipelineStats;
    FShaders:TShaderInvocationAudit;
    FMemory: TGLMemoryInfo;
    FWall, FCPU, FCore, FSubmit, FGPU: TFrameSamples;
    FLast, FBegin: TTimerResult;
    FHaveLast, FReset: Boolean;
    FStarted, FMemoryTick: QWord;
    FFreeKiB, FTotalKiB: Int64;
    FStartCaptures,FStartCacheDraws:QWord;
    procedure ReadMemory;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure BeforeRender;override;
    procedure Render;override;
    procedure Snapshot(Dest:TJSONObject; Reset:Boolean);
    procedure ExportFrameTimes(Dest:TJSONObject);
    procedure EnablePipelineCounters;
    procedure EnableShaderCounters(Frames,Stride:Integer);
  end;

implementation

uses SysUtils, Math, {$ifdef OpenGLES}CastleGLES{$else}CastleGL{$endif}, GameViewPlay, RiderRuntimeAudit, CastleRendererInternalShader,
  CastleStaticInstancePackets, CastleSceneInternalShape, CastleInstanceBatches,
  CastleInstanceParameterCompute, CastleInstanceParameters, GameVehicleTraffic,
  CastleInternalShapesRenderer;

constructor TGamePerformanceProbe.Create(AOwner:TComponent);
begin
  inherited;
  Name:='PerformanceProbe';
  FTimer:=TAsyncGpuTimer.Create;
  FWall:=TFrameSamples.Create;FCPU:=TFrameSamples.Create;
  FCore:=TFrameSamples.Create;
  FSubmit:=TFrameSamples.Create;FGPU:=TFrameSamples.Create;
  FFreeKiB:=-1;FTotalKiB:=-1;FReset:=True;
  RiderRuntimeAuditActive:=True;ResetRiderRuntimeAudit;
  ProfileSharedEffects:=True;
  SharedEffectCalls:=0;SharedEffectFields:=0;SharedEffectUploads:=0;
  SharedDeformationSkips:=0;
  SharedEffectSeconds:=0;DynamicUniformSeconds:=0;
  RenderShapeSeconds:=0;MeshBeginSeconds:=0;MeshAttributesSeconds:=0;
  MeshPoseSeconds:=0;MeshDrawSeconds:=0;MeshEndSeconds:=0;
  MeshShaderSeconds:=0;MeshTextureSeconds:=0;
  NativeSkinUniformSeconds:=0;LightUniformSeconds:=0;OtherUniformSeconds:=0;
  SharedUploadSeconds:=0;
  CollectShapesSeconds:=0;CollectedSortSeconds:=0;InstanceBuildSeconds:=0;
  CollectedFilterSeconds:=0;ShapeRenderEventsSeconds:=0;ShapePassPrefixSeconds:=0;
  CollectedFilterCalls:=0;CollectedFilterInputShapes:=0;CollectedFilterAcceptedShapes:=0;
  VehiclePublishSeconds:=0;VehicleTransformFlushSeconds:=0;
  InstancePrepareSeconds:=0;InstancePrepareCalls:=0;ShapePassBeginSeconds:=0;
  ShapeDrawLoopSeconds:=0;ShapePassCleanupSeconds:=0;
  InstanceBuildClearSeconds:=0;InstanceBuildReserveSeconds:=0;InstanceBuildLimitSeconds:=0;
  InstanceBuildPlanSeconds:=0;InstanceBuildProcessSeconds:=0;InstanceBuildPruneSeconds:=0;
  InstanceExpandSeconds:=0;InstanceExpandCalls:=0;
  InstanceBindingBuildSeconds:=0;InstanceBindingBuildCalls:=0;
  InstancePlanEvictions:=0;InstanceGroupEvictions:=0;
  CharacterPreparedBatchHits:=0;CharacterPreparedBatchMisses:=0;
  InstanceParameterTemplateBuilds:=0;InstanceParameterTemplateEvictions:=0;
  InstanceTextureUsageHits:=0;InstanceTextureUsageParses:=0;
  InstanceBindingMemoHits:=0;InstanceBindingMemoMisses:=0;
  InstanceBindingNegativeHits:=0;InstanceBindingRejectedCalls:=0;InstanceBindingRejectedSeconds:=0;
  CharacterSingletonBypasses:=0;
  StaticInstanceAccepted:=0;StaticInstanceBatchesDrawn:=0;StaticInstanceFallbacks:=0;
  StaticInstanceBuildSeconds:=0;StaticInstanceDrawSeconds:=0;StaticInstanceReleaseSeconds:=0;
  StaticFrustumRunBuilds:=0;StaticFrustumGroupTests:=0;StaticFrustumSkippedShapes:=0;StaticEarlyHiddenParts:=0;
  FStartCaptures:=CachedMeshCaptures;FStartCacheDraws:=CachedMeshDraws;
end;

destructor TGamePerformanceProbe.Destroy;
begin
  RiderRuntimeAuditActive:=False;ResetRiderRuntimeAudit;
  ProfileSharedEffects:=False;
  FShaders.Free;FPipeline.Free;FTimer.Free;FMemory.Free;
  FWall.Free;FCPU.Free;FCore.Free;FSubmit.Free;FGPU.Free;
  inherited;
end;

procedure TGamePerformanceProbe.EnablePipelineCounters;
begin
  if FShaders<>nil then raise Exception.Create('Choose pipeline or shader counters, not both');
  if FPipeline=nil then FPipeline:=TAsyncPipelineStats.Create;
end;

procedure TGamePerformanceProbe.EnableShaderCounters(Frames,Stride:Integer);
begin
  if FPipeline<>nil then raise Exception.Create('Choose pipeline or shader counters, not both');
  if FShaders=nil then FShaders:=TShaderInvocationAudit.Create(Frames,Stride);
end;

procedure TGamePerformanceProbe.ReadMemory;
begin
  if GetTickCount64-FMemoryTick<1000 then Exit;
  FMemoryTick:=GetTickCount64;
  if FMemory=nil then FMemory:=TGLMemoryInfo.Create else FMemory.Refresh;
  if FMemory.TotalAvailableMemory>0 then begin
    FTotalKiB:=FMemory.DedicatedVideoMemory;
    FFreeKiB:=FMemory.CurrentAvailableVideoMemory;
  end {$ifndef OpenGLES}else if GL_ATI_meminfo then
    FFreeKiB:=Min(FMemory.TextureFreeMemory,FMemory.VboFreeMemory){$endif};
end;

procedure TGamePerformanceProbe.BeforeRender;
var Ns:QWord;
begin
  inherited;
  if FReset then begin
    FTimer.Reset;FHaveLast:=False;FReset:=False;FStarted:=GetTickCount64;
  end;
  while FTimer.ReadSample(Ns) do FGPU.Add(Ns/1000000.0);
  ReadMemory;
  FBegin:=Timer;FTimer.BeginSample;
  if FPipeline<>nil then FPipeline.BeginFrame;
  if FShaders<>nil then FShaders.BeginFrame;
end;

procedure TGamePerformanceProbe.Render;
var Now:TTimerResult;
begin
  inherited;
  if FShaders<>nil then FShaders.EndFrame;
  if FPipeline<>nil then FPipeline.EndFrame;
  FTimer.EndSample;Now:=Timer;
  FSubmit.Add(TimerSeconds(Now,FBegin)*1000);
  if FHaveLast then FWall.Add(TimerSeconds(Now,FLast)*1000);
  FLast:=Now;FHaveLast:=True;
  if (ViewPlay<>nil) and ViewPlay.SessionAlive then
  begin
    FCPU.Add(ViewPlay.FrameLastUpdateMs);
    FCore.Add(ViewPlay.FrameLastCoreUpdateMs);
  end;
end;

procedure AddSummary(Dest:TJSONObject;const Key:string;S:TFrameSamples);
var V:TFrameSummary;O:TJSONObject;
begin
  V:=S.Summary;O:=TJSONObject.Create;Dest.Add(Key,O);
  O.Add('samples',V.Count);O.Add('seen',Int64(V.Seen));
  O.Add('overwritten',Int64(V.Seen-QWord(V.Count)));
  O.Add('rejected',Int64(V.Rejected));
  if V.Count=0 then Exit;
  O.Add('over_33_3_ms',V.Over33Ms);O.Add('over_50_ms',V.Over50Ms);
  O.Add('mean_ms',V.MeanMs);O.Add('median_ms',V.MedianMs);
  O.Add('p95_ms',V.P95Ms);O.Add('p99_ms',V.P99Ms);O.Add('max_ms',V.MaxMs);
  O.Add('fps',V.FPS);O.Add('low_1_percent_fps',V.Low1FPS);
end;

procedure TGamePerformanceProbe.ExportFrameTimes(Dest:TJSONObject);
var I:Integer;Times:TJSONArray;
begin
  Times:=TJSONArray.Create;
  Dest.Add('frame_us',Times);
  for I:=0 to FWall.Count-1 do Times.Add(Round(FWall.Sample(I)*1000))
end;

procedure TGamePerformanceProbe.Snapshot(Dest:TJSONObject;Reset:Boolean);
var Work,Pipeline:TJSONObject;
begin
  if FShaders<>nil then begin
    Pipeline:=TJSONObject.Create;Dest.Add('shaders',Pipeline);FShaders.Snapshot(Pipeline);
  end;
  if FPipeline<>nil then begin
    Pipeline:=TJSONObject.Create;Dest.Add('pipeline',Pipeline);
    FPipeline.Snapshot(Pipeline,Reset);
  end;
  Work:=TJSONObject.Create;Dest.Add('runtime_work',Work);
  SnapshotRiderRuntimeAudit(Work,Reset);
  Work.Add('shared_effect_calls',Int64(SharedEffectCalls));
  Work.Add('shared_effect_fields',Int64(SharedEffectFields));
  Work.Add('shared_effect_uploads',Int64(SharedEffectUploads));
  Work.Add('deformation_effects_skipped',Int64(SharedDeformationSkips));
  Work.Add('shared_effect_ms',SharedEffectSeconds*1000);
  Work.Add('dynamic_uniform_ms',DynamicUniformSeconds*1000);
  Work.Add('render_shape_ms',RenderShapeSeconds*1000);
  Work.Add('mesh_begin_ms',MeshBeginSeconds*1000);
  Work.Add('mesh_attributes_ms',MeshAttributesSeconds*1000);
  Work.Add('mesh_pose_ms',MeshPoseSeconds*1000);
  Work.Add('mesh_draw_ms',MeshDrawSeconds*1000);
  Work.Add('mesh_end_ms',MeshEndSeconds*1000);
  Work.Add('mesh_shader_ms',MeshShaderSeconds*1000);
  Work.Add('mesh_texture_ms',MeshTextureSeconds*1000);
  Work.Add('native_skin_uniform_ms',NativeSkinUniformSeconds*1000);
  Work.Add('light_uniform_ms',LightUniformSeconds*1000);
  Work.Add('other_uniform_ms',OtherUniformSeconds*1000);
  Work.Add('shared_upload_ms',SharedUploadSeconds*1000);
  Work.Add('collect_shapes_ms',CollectShapesSeconds*1000);
  Work.Add('collected_sort_ms',CollectedSortSeconds*1000);
  Work.Add('collected_filter_ms',CollectedFilterSeconds*1000);
  Work.Add('collected_filter_calls',CollectedFilterCalls);
  Work.Add('collected_filter_input_shapes',CollectedFilterInputShapes);
  Work.Add('collected_filter_accepted_shapes',CollectedFilterAcceptedShapes);
  Work.Add('shape_render_events_ms',ShapeRenderEventsSeconds*1000);
  Work.Add('shape_pass_prefix_ms',ShapePassPrefixSeconds*1000);
  Work.Add('vehicle_publish_ms',VehiclePublishSeconds*1000);
  Work.Add('vehicle_transform_flush_ms',VehicleTransformFlushSeconds*1000);
  Work.Add('instance_build_ms',InstanceBuildSeconds*1000);
  Work.Add('instance_build_clear_ms',InstanceBuildClearSeconds*1000);
  Work.Add('instance_build_reserve_ms',InstanceBuildReserveSeconds*1000);
  Work.Add('instance_build_limit_ms',InstanceBuildLimitSeconds*1000);
  Work.Add('instance_build_plan_ms',InstanceBuildPlanSeconds*1000);
  Work.Add('instance_build_process_ms',InstanceBuildProcessSeconds*1000);
  Work.Add('instance_build_prune_ms',InstanceBuildPruneSeconds*1000);
  Work.Add('instance_expand_ms',InstanceExpandSeconds*1000);
  Work.Add('instance_expand_calls',Int64(InstanceExpandCalls));
  Work.Add('instance_binding_build_ms',InstanceBindingBuildSeconds*1000);
  Work.Add('instance_binding_build_calls',Int64(InstanceBindingBuildCalls));
  Work.Add('instance_plan_evictions',Int64(InstancePlanEvictions));
  Work.Add('instance_group_evictions',Int64(InstanceGroupEvictions));
  Work.Add('instance_prepared_hits',Int64(CharacterPreparedBatchHits));
  Work.Add('instance_prepared_misses',Int64(CharacterPreparedBatchMisses));
  Work.Add('instance_parameter_template_builds',Int64(InstanceParameterTemplateBuilds));
  Work.Add('instance_parameter_template_evictions',Int64(InstanceParameterTemplateEvictions));
  Work.Add('instance_texture_usage_hits',Int64(InstanceTextureUsageHits));
  Work.Add('instance_texture_usage_parses',Int64(InstanceTextureUsageParses));
  Work.Add('instance_binding_memo_hits',Int64(InstanceBindingMemoHits));
  Work.Add('instance_binding_memo_misses',Int64(InstanceBindingMemoMisses));
  Work.Add('instance_binding_negative_hits',Int64(InstanceBindingNegativeHits));
  Work.Add('instance_binding_rejected_calls',Int64(InstanceBindingRejectedCalls));
  Work.Add('instance_binding_rejected_ms',InstanceBindingRejectedSeconds*1000);
  Work.Add('instance_prepare_ms',InstancePrepareSeconds*1000);
  Work.Add('instance_prepare_calls',Int64(InstancePrepareCalls));
  Work.Add('shape_pass_begin_ms',ShapePassBeginSeconds*1000);
  Work.Add('shape_draw_loop_ms',ShapeDrawLoopSeconds*1000);
  Work.Add('shape_pass_cleanup_ms',ShapePassCleanupSeconds*1000);
  Work.Add('cpu_singletons_direct',Int64(CharacterSingletonBypasses));
  Work.Add('static_instances_accepted',Int64(StaticInstanceAccepted));
  Work.Add('static_instance_draw_batches',Int64(StaticInstanceBatchesDrawn));
  Work.Add('static_instance_fallbacks',Int64(StaticInstanceFallbacks));
  Work.Add('static_instance_build_ms',StaticInstanceBuildSeconds*1000);
  Work.Add('static_instance_draw_ms',StaticInstanceDrawSeconds*1000);
  Work.Add('static_instance_release_ms',StaticInstanceReleaseSeconds*1000);
  Work.Add('static_frustum_run_builds',Int64(StaticFrustumRunBuilds));
  Work.Add('static_frustum_group_tests',Int64(StaticFrustumGroupTests));
  Work.Add('static_frustum_skipped_shapes',Int64(StaticFrustumSkippedShapes));
  Work.Add('static_early_hidden_parts',Int64(StaticEarlyHiddenParts));
  if Reset then begin
    SharedEffectCalls:=0;SharedEffectFields:=0;SharedEffectUploads:=0;
    SharedDeformationSkips:=0;
    SharedEffectSeconds:=0;DynamicUniformSeconds:=0;
    RenderShapeSeconds:=0;MeshBeginSeconds:=0;MeshAttributesSeconds:=0;
    MeshPoseSeconds:=0;MeshDrawSeconds:=0;MeshEndSeconds:=0;
    MeshShaderSeconds:=0;MeshTextureSeconds:=0;
    NativeSkinUniformSeconds:=0;LightUniformSeconds:=0;OtherUniformSeconds:=0;
    SharedUploadSeconds:=0;
    CollectShapesSeconds:=0;CollectedSortSeconds:=0;InstanceBuildSeconds:=0;
    CollectedFilterSeconds:=0;ShapeRenderEventsSeconds:=0;ShapePassPrefixSeconds:=0;
    CollectedFilterCalls:=0;CollectedFilterInputShapes:=0;CollectedFilterAcceptedShapes:=0;
    VehiclePublishSeconds:=0;VehicleTransformFlushSeconds:=0;
    InstancePrepareSeconds:=0;InstancePrepareCalls:=0;ShapePassBeginSeconds:=0;
    ShapeDrawLoopSeconds:=0;ShapePassCleanupSeconds:=0;
    InstanceBuildClearSeconds:=0;InstanceBuildReserveSeconds:=0;InstanceBuildLimitSeconds:=0;
    InstanceBuildPlanSeconds:=0;InstanceBuildProcessSeconds:=0;InstanceBuildPruneSeconds:=0;
    InstanceExpandSeconds:=0;InstanceExpandCalls:=0;
    InstanceBindingBuildSeconds:=0;InstanceBindingBuildCalls:=0;
    InstancePlanEvictions:=0;InstanceGroupEvictions:=0;
    CharacterPreparedBatchHits:=0;CharacterPreparedBatchMisses:=0;
    InstanceParameterTemplateBuilds:=0;InstanceParameterTemplateEvictions:=0;
    InstanceTextureUsageHits:=0;InstanceTextureUsageParses:=0;
    InstanceBindingMemoHits:=0;InstanceBindingMemoMisses:=0;
    InstanceBindingNegativeHits:=0;InstanceBindingRejectedCalls:=0;InstanceBindingRejectedSeconds:=0;
    CharacterSingletonBypasses:=0;
    StaticInstanceAccepted:=0;StaticInstanceBatchesDrawn:=0;StaticInstanceFallbacks:=0;
    StaticInstanceBuildSeconds:=0;StaticInstanceDrawSeconds:=0;StaticInstanceReleaseSeconds:=0;
    StaticFrustumRunBuilds:=0;StaticFrustumGroupTests:=0;StaticFrustumSkippedShapes:=0;StaticEarlyHiddenParts:=0;
  end;
  Work.Add('cached_pose_captures',Int64(CachedMeshCaptures-FStartCaptures));
  Work.Add('cached_pose_draws',Int64(CachedMeshDraws-FStartCacheDraws));
  if Reset then begin FStartCaptures:=CachedMeshCaptures;FStartCacheDraws:=CachedMeshDraws end;
  Dest.Add('window_ms',Int64(GetTickCount64-FStarted));
  Dest.Add('capacity',FrameSampleCapacity);
  AddSummary(Dest,'frame',FWall);AddSummary(Dest,'update',FCPU);
  AddSummary(Dest,'update_core',FCore);
  AddSummary(Dest,'render_submit',FSubmit);AddSummary(Dest,'gpu',FGPU);
  Dest.Add('vram_free_kib',FFreeKiB);Dest.Add('vram_total_kib',FTotalKiB);
  Dest.Add('width',Container.PixelsWidth);Dest.Add('height',Container.PixelsHeight);
  if Reset then begin
    { A reporting boundary must not discard the previous frame end or pending
      GPU queries. In particular, the first slow frame after each boundary
      still belongs to the new wall-time sample window. }
    FWall.Clear;FCPU.Clear;FCore.Clear;FSubmit.Clear;FGPU.Clear;
    FStarted:=GetTickCount64;
  end;
end;

end.

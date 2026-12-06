unit RiderRuntimeAudit;

{$mode objfpc}{$H+}

interface

uses fpjson,CastleTimeUtils;

type
  TRiderWork = (rwViewUpdate, rwRiderList, rwDistanceCull, rwProfileDisplay,
    rwBikeFrame, rwAppearance, rwGpuFrame, rwNativePose, rwSpineFK, rwLimbIK,
    rwBodyFrameSend, rwInactiveBodyFrameSend, rwBotShadowPose,
    rwActorResidentHit,rwActorRestore,rwActorReadClose,rwActorPublish,rwPreparedPose,rwNativePalette);
  TCharacterCpuWork=(ccBindProfile,ccRestoreFrame,ccRestoreSimulation,
    ccRestoreExtension,ccViewFeedback,ccEnsureSkin,ccCaptureSimulation,
    ccCaptureExtension,ccPublish,ccCaptureFlush,ccCaptureValues,ccCaptureShapes,
    ccRestoreValues,ccRestoreDispatch,ccCapturePalettes,ccFinalizePose,
    ccGaitPose,ccGaitAppearance,ccGaitSkin,ccAppearanceLod,ccAppearanceAddon,
    ccAppearanceOcclusion,ccAppearanceBody,ccAppearanceFabric,ccAppearanceFace,
    ccAppearanceHair,ccAppearancePrepare,ccWardrobeContacts,ccClothPose,
    ccClothHem,ccClothUpload,ccCollectViews,ccCollectVisibility,
    ccCollectTemplate,ccLodSelection,ccCollectParameters);
  TCharacterCpuStamp=record
    Active:Boolean;
    Started:TTimerResult;
  end;

var
  RiderRuntimeAuditActive: Boolean = False;

{ Explicit performance captures only; no timers, allocations or file I/O
  in the per-frame counters. Shared totals include all rider instances. }
procedure CountRiderWork(const Work: TRiderWork); inline;
procedure BeginCharacterCpu(out Stamp:TCharacterCpuStamp);inline;
procedure EndCharacterCpu(const Work:TCharacterCpuWork;const Stamp:TCharacterCpuStamp);inline;
procedure ResetRiderRuntimeAudit;
procedure SnapshotRiderRuntimeAudit(Dest: TJSONObject; Reset: Boolean);

implementation

uses CharacterResourceDiagnostics;

const
  WorkNames: array[TRiderWork] of string = ('view_update','rider_list',
    'distance_cull','profile_display','bike_frame','appearance','gpu_frame',
    'native_pose','spine_fk','limb_ik','body_frame_send','inactive_body_frame_send',
    'bot_shadow_pose','actor_resident_hit','actor_restore','actor_read_close','actor_publish',
    'prepared_pose','native_palette');
  CpuNames:array[TCharacterCpuWork]of string=('bind_profile','restore_frame',
    'restore_simulation','restore_extension','view_feedback','ensure_skin',
    'capture_simulation','capture_extension','publish_frame','capture_flush',
    'capture_values','capture_shapes','restore_values','restore_dispatch','capture_palettes','finalize_pose',
    'gait_pose','gait_appearance','gait_skin','appearance_lod','appearance_addon',
    'appearance_occlusion','appearance_body','appearance_fabric','appearance_face',
    'appearance_hair','appearance_prepare','wardrobe_contacts','cloth_pose',
    'cloth_hem','cloth_upload','collect_views','collect_visibility',
    'collect_template','lod_selection','collect_parameters');
var
  Counts: array[TRiderWork] of QWord;
  CpuCalls:array[TCharacterCpuWork]of QWord;
  CpuSeconds,CpuMaxSeconds:array[TCharacterCpuWork]of Double;

procedure CountRiderWork(const Work: TRiderWork);
begin
  if RiderRuntimeAuditActive then Inc(Counts[Work]);
end;

procedure BeginCharacterCpu(out Stamp:TCharacterCpuStamp);
begin
  Stamp.Active:=RiderRuntimeAuditActive;
  if Stamp.Active then Stamp.Started:=Timer;
end;
procedure EndCharacterCpu(const Work:TCharacterCpuWork;const Stamp:TCharacterCpuStamp);
var Seconds:Double;
begin
  if not Stamp.Active then Exit;
  Seconds:=TimerSeconds(Timer,Stamp.Started);
  Inc(CpuCalls[Work]);CpuSeconds[Work]:=CpuSeconds[Work]+Seconds;
  if Seconds>CpuMaxSeconds[Work]then CpuMaxSeconds[Work]:=Seconds;
end;

procedure ResetRiderRuntimeAudit;
begin
  FillChar(Counts, SizeOf(Counts), 0);
  FillChar(CpuCalls,SizeOf(CpuCalls),0);
  FillChar(CpuSeconds,SizeOf(CpuSeconds),0);
  FillChar(CpuMaxSeconds,SizeOf(CpuMaxSeconds),0);
end;

procedure SnapshotRiderRuntimeAudit(Dest: TJSONObject; Reset: Boolean);
var Work: TRiderWork; Cpu:TCharacterCpuWork;Resources,Timings,Item:TJSONObject;
begin
  Resources:=TJSONObject.Create;Dest.Add('character_resources',Resources);
  SnapshotCharacterResources(Resources);
  for Work := Low(TRiderWork) to High(TRiderWork) do
    Dest.Add(WorkNames[Work], Int64(Counts[Work]));
  { Inclusive nested timings: publish_frame contains capture_* and
    restore_frame contains restore_values/restore_dispatch. Do not sum twice. }
  Timings:=TJSONObject.Create;Dest.Add('character_cpu',Timings);
  for Cpu:=Low(TCharacterCpuWork)to High(TCharacterCpuWork)do begin
    Item:=TJSONObject.Create;Timings.Add(CpuNames[Cpu],Item);
    Item.Add('calls',Int64(CpuCalls[Cpu]));
    Item.Add('total_ms',CpuSeconds[Cpu]*1000);
    Item.Add('max_ms',CpuMaxSeconds[Cpu]*1000);
  end;
  if Reset then ResetRiderRuntimeAudit;
end;

end.

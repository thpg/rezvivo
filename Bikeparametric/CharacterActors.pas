unit CharacterActors;
{$mode objfpc}{$H+}

{ One prepared evaluator per geometry topology. Every actor owns numeric
  simulation state and immutable render packets, not a scene or rig clone.
  Evaluation is serial on the scene thread. Rendering never runs evaluation. }
interface
uses Classes,SysUtils,CastleVectors,RiderPosePreparation,RiderHair,RiderFrameWorkers,CharacterRender,CharacterArchetypes,RiderTripo,
  CharacterStateExtension,CharacterProfileGeometry,RiderBodyParameters,CharacterGpuLocomotion,
  RiderOcclusion,CharacterGpuController,AvatarGait;
type
  TCharacterDefinition=class;
  TCharacterActor=class;
  TCharacterPreparedProfile=class
  private
    Fit:TCharacterFitState;
    ExtensionFit:TObject;
    Initial:TCharacterRenderInstance;
    InitialState:TCharacterSimulationState;
    InitialExtension:TObject;
    Geometry:ICharacterProfileGeometry;
    Gpu:TCharacterGpuLocomotion;
    GaitScale:Single;
    Users:Integer;
  public
    destructor Destroy;override;
  end;
  ICharacterDefinition=interface
    ['{98B52611-54AE-45F5-BF32-AB03493012E1}']
    function Definition:TCharacterDefinition;
  end;
  TCharacterDefinition=class(TInterfacedObject,ICharacterDefinition)
  private
    FEvaluator:TCharacterInstance;
    FAsset:ICharacterRenderAsset;
    FProfiles:array of TCharacterPreparedProfile;
    FBoundProfile:TCharacterPreparedProfile;
    FExtension:TCharacterStateExtension;
    FResources:TObject;
    FEvaluating:TCharacterActor;
    FResidentActor:TCharacterActor;
    function CaptureProfile:TCharacterPreparedProfile;
    procedure BindProfile(Profile:TCharacterPreparedProfile);
    procedure RestoreInitial(Profile:TCharacterPreparedProfile);
    function PrepareProfile(const Body:TRiderBodyParameters):TCharacterPreparedProfile;
    function GetProfileCount:Integer;
  public
    { Takes ownership, including a failed initialization. Finish topology
      first; colors, phases and activity remain instance parameters. }
    constructor Create(Evaluator:TCharacterInstance;Extension:TCharacterStateExtension=nil);
    destructor Destroy;override;
    function Definition:TCharacterDefinition;
    function Instantiate(Owner:TComponent;Activity:TCharacterActivity):TCharacterActor;overload;
    function Instantiate(Owner:TComponent;Activity:TCharacterActivity;
      const Body:TRiderBodyParameters):TCharacterActor;overload;
    property ProfileCount:Integer read GetProfileCount;
    { Borrowed resource handle. Mutations require an actor evaluation scope;
      never retain an acquired mutable evaluator across scope boundaries. }
    property Evaluator:TCharacterInstance read FEvaluator;
    property Asset:ICharacterRenderAsset read FAsset;
    property Extension:TCharacterStateExtension read FExtension;
  end;
  TCharacterActor=class(TCharacterPopulationInstance)
  private
    FDefinition:ICharacterDefinition;
    FProfile:TCharacterPreparedProfile;
    FSimulation:TCharacterSimulationState;
    FPendingSimulation:TCharacterSimulationState;
    FExtensionState,FPendingExtension:TObject;
    FEvaluating,FWriteEvaluation:Boolean;
    FGpuEvaluation:Boolean;
    FLastGaitSpeed,FLastGaitFacing,FLastGaitSlope:Single;
    FDetached:TCharacterGpuController;
    FBreathPhase:Double;
    FBreathLoad:Single;
    FHasWorldSun:Boolean;
    FWorldSun,FPublishedCyclingSun:TVector3;
    FCyclingSunParent:TMatrix4;
    FCyclingSunPublication:QWord;
    FOcclusionJointQuery:TRiderJointQuery;
    FClothingSkinQuery:TRiderSkinQuery;
    FFutureHair:TFutureHair;
    FGaitModifier:TCharacterGaitModifier;
    procedure BindEvaluationQueries;
    procedure Initialize(const Source:ICharacterDefinition;Profile:TCharacterPreparedProfile);
    function BeginEvaluationMode(Writable:Boolean):TCharacterInstance;
    function AcquireEvaluationMode(Writable:Boolean):TCharacterInstance;
  public
    destructor Destroy;override;
    { Scope all evaluator changes, including cycling IK, between these calls.
      An exception may cancel the scope; the published frame stays intact. }
    function BeginEvaluation:TCharacterInstance;
    { Compatibility boundary for commands and queries from existing activity
      controllers. Switching actors commits the prior packet. Call Flush before
      any render pass; it publishes parameters without advancing simulation. }
    function AcquireEvaluation:TCharacterInstance;
    { Queries may restore the actor but never publish a new pose. A query
      inside a write scope keeps that scope writable. }
    function ReadEvaluation:TCharacterInstance;
    { Owner queries belong to this actor, never to the shared definition.
      Internal callbacks can inspect an already active pose without acquiring
      the evaluator again or publishing another actor's unfinished frame. }
    procedure SetPoseQueries(const JointQuery:TRiderJointQuery;
      const SkinQuery:TRiderSkinQuery);
    function ActiveEvaluation:TCharacterInstance;
    procedure EndEvaluation;
    procedure CommitIfEvaluating;
    procedure CancelEvaluation;
    procedure SetBodyParameters(const Body:TRiderBodyParameters);
    procedure SetWorldSunDirection(const SunDirection:TVector3);
    procedure RefreshCyclingSun;
    function CyclingTransitionPose(out Pose:TRiderPose):Boolean;
    procedure AnimateLocomotion(Dt,Speed,Facing,Slope:Single;
      Phase:Single=-1;Detail:Boolean=True;PreparedPose:TCharacterGaitModifier=nil;PreparedJoints:TPreparedGaitJoints=nil);
    { Unseen seated cycling advances numeric state without restoring the rig. }
    function TryAdvanceHiddenCyclingPose(Dt:Single;const Current:TRiderPose;
      out Pose:TRiderPose):Boolean;
    property PreparedProfile:TCharacterPreparedProfile read FProfile;
    property Simulation:TCharacterSimulationState read FSimulation;
    property Definition:ICharacterDefinition read FDefinition;
    property BreathPhase:Double read FBreathPhase write FBreathPhase;
    property BreathLoad:Single read FBreathLoad write FBreathLoad;
    property GaitModifier:TCharacterGaitModifier read FGaitModifier write FGaitModifier;
  end;
  TCharacterDefinitions=class
  private
    type TEntry=record Key:string;Value:ICharacterDefinition;Used:QWord end;
    var FEntries:array of TEntry;FClock:QWord;FCapacity:Integer;
  public
    constructor Create(Capacity:Integer=16);
    function Acquire(const Key:string):ICharacterDefinition;
    procedure Publish(const Key:string;const Value:ICharacterDefinition);
    procedure Clear;
  end;
procedure FlushCharacterParameters;
function PreparedCharacterDefinitions:TCharacterDefinitions;
var
  UseCharacterGpuLocomotion:Boolean=True;
  CharacterGpuEvaluations,CharacterCpuEvaluations,CharacterDetachedEvaluations:QWord;
implementation
uses RiderRuntimeAudit,AvatarGaitComputeGL,CastleInstanceParameters,
  CastleRendererInternalShader,CastleInstanceBatches,CastleLog,Math,RiderMotion;
type
  TCharacterResources=class
    Evaluator:TCharacterInstance;
    Extension:TCharacterStateExtension;
    destructor Destroy;override;
  end;
var PendingActors:TFPList;Definitions:TCharacterDefinitions;
function PreparedCharacterDefinitions:TCharacterDefinitions;
begin
  if Definitions=nil then Definitions:=TCharacterDefinitions.Create;
  Result:=Definitions;
end;
destructor TCharacterResources.Destroy;
begin Extension.Free;Evaluator.Free;inherited end;
procedure FlushCharacterParameters;
begin
  while(PendingActors<>nil)and(PendingActors.Count>0)do
    TCharacterActor(PendingActors[PendingActors.Count-1]).EndEvaluation;
end;

constructor TCharacterDefinition.Create(Evaluator:TCharacterInstance;Extension:TCharacterStateExtension);
var R:TCharacterResources;
begin
  inherited Create;
  FEvaluator:=Evaluator;
  FExtension:=Extension;
  R:=TCharacterResources.Create;FResources:=R;
  R.Evaluator:=Evaluator;R.Extension:=Extension;
  if(Evaluator=nil)or not Evaluator.Loaded then
    raise EArgumentException.Create('Character definition requires a prepared evaluator');
  Evaluator.OcclusionJointQuery:=nil;Evaluator.ClothingSkinQuery:=nil;
  Evaluator.EnsureNativeSkinReady;
  FAsset:=Evaluator.CreateRenderAsset(FResources);
  FResources:=nil;
  FEvaluator:=Evaluator;
  if FExtension<>nil then FExtension.SetDeferredPublication(True);
  SetLength(FProfiles,1);FProfiles[0]:=CaptureProfile;FBoundProfile:=FProfiles[0];
end;
destructor TCharacterPreparedProfile.Destroy;
begin
  Gpu.Free;
  Initial.Free;InitialState.Free;InitialExtension.Free;
  Fit.Free;ExtensionFit.Free;Geometry:=nil;inherited;
end;
destructor TCharacterDefinition.Destroy;
var I:Integer;
begin
  for I:=0 to High(FProfiles)do FProfiles[I].Free;
  FResources.Free;FEvaluator:=nil;FAsset:=nil;
  inherited;
end;
function TCharacterDefinition.GetProfileCount:Integer;
begin Result:=Length(FProfiles) end;
function TCharacterDefinition.CaptureProfile:TCharacterPreparedProfile;
begin
  Result:=TCharacterPreparedProfile.Create;
  try
    FEvaluator.EnsureNativeSkinReady;
    if FExtension<>nil then FExtension.PrepareForPublication;
    Result.Fit:=TCharacterFitState.Create;FEvaluator.CaptureFit(Result.Fit);
    Result.GaitScale:=AvatarGaitScale(FEvaluator.Rig);
    if(Length(FProfiles)>0)and(FProfiles[0]<>nil)then
      Result.Geometry:=CaptureCharacterProfile(FEvaluator.Scene.RootNode,FProfiles[0].Geometry)
    else Result.Geometry:=CaptureCharacterProfile(FEvaluator.Scene.RootNode);
    Result.InitialState:=TCharacterSimulationState.Create;
    FEvaluator.CaptureSimulation(Result.InitialState);
    if FExtension<>nil then begin
      FExtension.CaptureProfile(Result.ExtensionFit);
      FExtension.CaptureState(Result.InitialExtension);
    end;
    Result.Initial:=TCharacterRenderInstance.Create(nil);
    Result.Initial.Bind(FAsset);Result.Initial.BindGeometryProfile(Result.Geometry);Result.Initial.Publish;
  except Result.Free;raise end;
end;
procedure TCharacterDefinition.BindProfile(Profile:TCharacterPreparedProfile);
begin
  if FBoundProfile=Profile then Exit;
  FResidentActor:=nil;
  FEvaluator.RestoreFit(Profile.Fit);
  if FExtension<>nil then FExtension.RestoreProfile(Profile.ExtensionFit);
  FBoundProfile:=Profile;
end;
procedure TCharacterDefinition.RestoreInitial(Profile:TCharacterPreparedProfile);
begin
  FResidentActor:=nil;
  BindProfile(Profile);
  Profile.Initial.CurrentFrame.RestoreEvaluator;
  FEvaluator.RestoreSimulation(Profile.InitialState);
  if FExtension<>nil then FExtension.RestoreState(Profile.InitialExtension);
end;
function TCharacterDefinition.PrepareProfile(const Body:TRiderBodyParameters):TCharacterPreparedProfile;
var I,J:Integer;P:TRiderBodyParameters;Previous:TCharacterPreparedProfile;
begin
  P:=NormalizeRiderBody(Body);
  for I:=0 to High(FProfiles)do
    if SameRiderBody(FProfiles[I].Fit.BodyParameters,P)then Exit(FProfiles[I]);
  { Legacy authored models have a distinct resource key and fixed body. }
  if not FEvaluator.HasParametricBody then Exit(FProfiles[0]);
  if FEvaluating<>nil then FEvaluating.EndEvaluation;
  Previous:=FBoundProfile;
  try
    RestoreInitial(FProfiles[0]);FBoundProfile:=nil;
    FEvaluator.ApplyBodyParameters(P);
    if FExtension<>nil then FExtension.PrepareProfile;
    FEvaluator.EnsureNativeSkinReady;
    Result:=CaptureProfile;
    I:=Length(FProfiles);SetLength(FProfiles,I+1);FProfiles[I]:=Result;
    FBoundProfile:=Result;
  except
    FBoundProfile:=nil;
    if Previous<>nil then RestoreInitial(Previous);
    raise;
  end;
  { Keep live profiles and the canonical one. Slider edits must not retain
    an unbounded history of complete fitted streams. Retained draw packets
    own their geometry generation even after a cold profile is evicted. }
  I:=1;
  while(Length(FProfiles)>32)and(I<Length(FProfiles)-1)do
    if FProfiles[I].Users=0 then begin
      FProfiles[I].Free;
      for J:=I to High(FProfiles)-1 do FProfiles[J]:=FProfiles[J+1];
      SetLength(FProfiles,Length(FProfiles)-1);
    end else Inc(I);
end;
function TCharacterDefinition.Definition:TCharacterDefinition;
begin Result:=Self end;
function TCharacterDefinition.Instantiate(Owner:TComponent;Activity:TCharacterActivity):TCharacterActor;
begin Result:=Instantiate(Owner,Activity,FProfiles[0].Fit.BodyParameters) end;
function TCharacterDefinition.Instantiate(Owner:TComponent;Activity:TCharacterActivity;
  const Body:TRiderBodyParameters):TCharacterActor;
var P:TCharacterPreparedProfile;
begin
  P:=PrepareProfile(Body);
  Result:=TCharacterActor.Create(Owner);
  try Result.Activity:=Activity;Result.Initialize(Self,P);
  except Result.Free;raise end;
end;
procedure TCharacterActor.Initialize(const Source:ICharacterDefinition;Profile:TCharacterPreparedProfile);
var D:TCharacterDefinition;
begin
  FDefinition:=Source;D:=Source.Definition;FProfile:=Profile;Inc(FProfile.Users);
  if FutureFramesEnabled then FFutureHair:=TFutureHair.Create;
  if D.FEvaluating<>nil then D.FEvaluating.EndEvaluation;
  FSimulation:=TCharacterSimulationState.Create;
  FPendingSimulation:=TCharacterSimulationState.Create;
  Bind(D.Asset);BindGeometryProfile(FProfile.Geometry);
  D.RestoreInitial(FProfile);
  D.Evaluator.CaptureSimulation(FSimulation);
  if D.Extension<>nil then D.Extension.CaptureState(FExtensionState);
  Publish;
  D.FResidentActor:=Self;
end;
destructor TCharacterActor.Destroy;
begin
  CancelEvaluation;
  FreeAndNil(FFutureHair);
  FreeAndNil(FDetached);
  if(FDefinition<>nil)and(FDefinition.Definition.FResidentActor=Self)then
    FDefinition.Definition.FResidentActor:=nil;
  FSimulation.Free;
  FPendingSimulation.Free;
  FExtensionState.Free;FPendingExtension.Free;
  { The base holds the asset until collected packets and frame pool release it. }
  if FProfile<>nil then Dec(FProfile.Users);FProfile:=nil;
  FDefinition:=nil;
  inherited;
end;
function TCharacterActor.BeginEvaluation:TCharacterInstance;
begin Result:=BeginEvaluationMode(True) end;
procedure TCharacterActor.SetPoseQueries(const JointQuery:TRiderJointQuery;
  const SkinQuery:TRiderSkinQuery);
begin
  FOcclusionJointQuery:=JointQuery;FClothingSkinQuery:=SkinQuery;
  if FEvaluating then BindEvaluationQueries;
end;
procedure TCharacterActor.BindEvaluationQueries;
begin
  FDefinition.Definition.Evaluator.OcclusionJointQuery:=FOcclusionJointQuery;
  FDefinition.Definition.Evaluator.ClothingSkinQuery:=FClothingSkinQuery;
end;
function TCharacterActor.ActiveEvaluation:TCharacterInstance;
begin
  if FEvaluating then Result:=FDefinition.Definition.Evaluator else Result:=nil;
end;
function TCharacterActor.BeginEvaluationMode(Writable:Boolean):TCharacterInstance;
var D:TCharacterDefinition;Stamp:TCharacterCpuStamp;
begin
  if FDefinition=nil then raise EInvalidOperation.Create('Character actor is unbound');
  D:=FDefinition.Definition;
  if D.FEvaluating<>nil then raise EInvalidOperation.Create('Character evaluator is busy');
  D.FEvaluating:=Self;FEvaluating:=True;FWriteEvaluation:=Writable;Result:=D.Evaluator;
  Result.BindFutureHair(FFutureHair);
  if PendingActors=nil then PendingActors:=TFPList.Create;
  PendingActors.Add(Self);
  try
    { Restore and same-phase CPU repair can update clothing and hair. Bind the
      current owner before either can invoke a query from the previous rider. }
    BindEvaluationQueries;
    { A CPU bootstrap packet is already exact. Read-only users such as the
      ordinary shadow proxy must not discard its freshly prepared controller
      before the next supported draw/update can activate GPU animation.
      A write invalidates this seed; a query of a published GPU pose must
      first synchronize the live numerical history. }
    if(FDetached<>nil)and(Writable or(CurrentFrame.GpuProducer<>nil))then begin
      if CurrentFrame.GpuProducer<>nil then
        FDetached.Synchronize(FSimulation,FBreathPhase,FBreathLoad);
      FreeAndNil(FDetached);
    end;
    { Bootstrap intent belongs to one completed publication. A later cycling
      or other CPU write must not inherit a distant walker's pending request. }
    if Writable then SetGpuPublication(nil,nil);
    if(D.FResidentActor<>Self)or(D.FBoundProfile<>FProfile)then begin
      CountRiderWork(rwActorRestore);
      BeginCharacterCpu(Stamp);D.BindProfile(FProfile);EndCharacterCpu(ccBindProfile,Stamp);
      BeginCharacterCpu(Stamp);CurrentFrame.RestoreEvaluator;EndCharacterCpu(ccRestoreFrame,Stamp);
      BeginCharacterCpu(Stamp);Result.RestoreSimulation(FSimulation);EndCharacterCpu(ccRestoreSimulation,Stamp);
      if D.Extension<>nil then begin
        BeginCharacterCpu(Stamp);D.Extension.RestoreState(FExtensionState);EndCharacterCpu(ccRestoreExtension,Stamp);
      end;
    end else CountRiderWork(rwActorResidentHit);
    BeginCharacterCpu(Stamp);CurrentFrame.ApplyViewFeedback;EndCharacterCpu(ccViewFeedback,Stamp);
    if HasWorldTransform then Result.SetEvaluationParentWorld(WorldTransform)
    else Result.SetEvaluationParentWorld(Transform);
    { An explicit CPU query requires exact limb contacts, even for a distant
      GPU actor. Re-evaluate this phase without advancing simulation. Publish
      it once so subsequent queries reuse a complete CPU packet. }
    if not FGpuEvaluation and(CurrentFrame.GpuProducer<>nil)then begin
      if D.Extension<>nil then D.Extension.SetNativePose(True);
      Result.AnimateLocomotion(0,FLastGaitSpeed,FLastGaitFacing,FLastGaitSlope,
        FSimulation.GaitPhase,True,FBreathPhase,FBreathLoad);
      Result.RepublishGpuAppearance(FSimulation);
      SetGpuPublication(nil,nil);FWriteEvaluation:=True;
    end;
  except CancelEvaluation;raise end;
end;
function TCharacterActor.AcquireEvaluation:TCharacterInstance;
begin Result:=AcquireEvaluationMode(True) end;
function TCharacterActor.ReadEvaluation:TCharacterInstance;
begin Result:=AcquireEvaluationMode(False) end;
function TCharacterActor.AcquireEvaluationMode(Writable:Boolean):TCharacterInstance;
var D:TCharacterDefinition;
begin
  if FDefinition=nil then raise EInvalidOperation.Create('Character actor is unbound');
  D:=FDefinition.Definition;
  if(D.FEvaluating<>nil)and(D.FEvaluating<>Self)then D.FEvaluating.EndEvaluation;
  if not FEvaluating then Result:=BeginEvaluationMode(Writable) else begin
    if Writable and not FWriteEvaluation then begin
      { Only a cold CPU-bootstrap controller can survive a read scope.
        Invalidate it before the caller changes its source state. }
      FreeAndNil(FDetached);
      SetGpuPublication(nil,nil);
    end;
    FWriteEvaluation:=FWriteEvaluation or Writable;
    Result:=D.Evaluator;
    if HasWorldTransform then Result.SetEvaluationParentWorld(WorldTransform)
    else Result.SetEvaluationParentWorld(Transform);
  end;
end;
procedure TCharacterActor.EndEvaluation;
var D:TCharacterDefinition; Previous:TCharacterSimulationState;OldExtension:TObject;
  Completed,SkinReady,ApplyCyclingSun:Boolean;Stamp:TCharacterCpuStamp;
  SunParent:TMatrix4;
begin
  if not FEvaluating then raise EInvalidOperation.Create('Character evaluation has not started');
  D:=FDefinition.Definition;Completed:=False;
  try
    if FWriteEvaluation then begin
      CountRiderWork(rwActorPublish);
      ApplyCyclingSun:=(Activity=caCycling) and FHasWorldSun;
      if ApplyCyclingSun then begin
        if HasWorldTransform then SunParent:=WorldTransform else SunParent:=Transform;
        D.Evaluator.SetEvaluationParentWorld(SunParent);
        D.Evaluator.SetWorldSunDirection(FWorldSun);
      end;
      if(D.Extension<>nil)and not FGpuEvaluation then begin
        BeginCharacterCpu(Stamp);SkinReady:=D.Extension.BeginPublication;EndCharacterCpu(ccFinalizePose,Stamp);
        try
          if not SkinReady then begin
            BeginCharacterCpu(Stamp);D.Evaluator.EnsureNativeSkinReady;EndCharacterCpu(ccEnsureSkin,Stamp);
          end;
          BeginCharacterCpu(Stamp);D.Evaluator.CaptureMotionState(FPendingSimulation);EndCharacterCpu(ccCaptureSimulation,Stamp);
        finally
          BeginCharacterCpu(Stamp);D.Extension.PrepareForPublication;EndCharacterCpu(ccFinalizePose,Stamp);
        end;
        BeginCharacterCpu(Stamp);D.Evaluator.CaptureAppearanceState(FPendingSimulation);EndCharacterCpu(ccCaptureSimulation,Stamp);
      end else begin
        BeginCharacterCpu(Stamp);D.Evaluator.EnsureNativeSkinReady;EndCharacterCpu(ccEnsureSkin,Stamp);
        BeginCharacterCpu(Stamp);D.Evaluator.CaptureSimulation(FPendingSimulation);EndCharacterCpu(ccCaptureSimulation,Stamp);
      end;
      if D.Extension<>nil then begin
        BeginCharacterCpu(Stamp);D.Extension.CaptureState(FPendingExtension);EndCharacterCpu(ccCaptureExtension,Stamp);
      end;
      BeginCharacterCpu(Stamp);Publish;EndCharacterCpu(ccPublish,Stamp);
      if ApplyCyclingSun then begin
        FPublishedCyclingSun:=FWorldSun;
        FCyclingSunParent:=SunParent;
        FCyclingSunPublication:=PublishedFrames;
      end;
      Previous:=FSimulation;FSimulation:=FPendingSimulation;FPendingSimulation:=Previous;
      OldExtension:=FExtensionState;FExtensionState:=FPendingExtension;FPendingExtension:=OldExtension;
    end else CountRiderWork(rwActorReadClose);
    Completed:=True;
  finally
    CancelEvaluation;
    if Completed then D.FResidentActor:=Self;
  end;
end;
procedure TCharacterActor.CancelEvaluation;
begin
  if not FEvaluating then Exit;
  FDefinition.Definition.Evaluator.BindFutureHair(nil);
  FDefinition.Definition.Evaluator.OcclusionJointQuery:=nil;
  FDefinition.Definition.Evaluator.ClothingSkinQuery:=nil;
  try
    FDefinition.Definition.Evaluator.ClearEvaluationParentWorld;
  finally
    FDefinition.Definition.FResidentActor:=nil;
    FDefinition.Definition.FEvaluating:=nil;FEvaluating:=False;FWriteEvaluation:=False;
    PendingActors.Remove(Self);
  end;
end;
procedure TCharacterActor.CommitIfEvaluating;
begin if FEvaluating then EndEvaluation end;
procedure TCharacterActor.SetBodyParameters(const Body:TRiderBodyParameters);
var D:TCharacterDefinition;P,Old:TCharacterPreparedProfile;C:TCharacterInstance;
begin
  CommitIfEvaluating;D:=FDefinition.Definition;
  if SameRiderBody(FProfile.Fit.BodyParameters,NormalizeRiderBody(Body))then Exit;
  if CurrentFrame.GpuProducer<>nil then begin ReadEvaluation;CommitIfEvaluating end;
  P:=D.PrepareProfile(Body);if P=FProfile then Exit;
  FreeAndNil(FDetached);
  if D.FEvaluating<>nil then D.FEvaluating.EndEvaluation;
  Old:=FProfile;Inc(P.Users);
  try
    D.BindProfile(P);C:=D.Evaluator;
    FProfile:=P;BindGeometryProfile(P.Geometry);
    { Appearance queries may re-enter this actor through its bicycle. Reserve
      the evaluator before restoring inputs: such queries must see this new
      fit, not reacquire and restore the previous profile/frame mid-update. }
    D.FResidentActor:=nil;D.FEvaluating:=Self;FEvaluating:=True;FWriteEvaluation:=True;
    if PendingActors=nil then PendingActors:=TFPList.Create;
    PendingActors.Add(Self);
    BindEvaluationQueries;
    if HasWorldTransform then C.SetEvaluationParentWorld(WorldTransform)
    else C.SetEvaluationParentWorld(Transform);
    { Keep the live pose, garment, hair, breathing and face state. Only the
      immutable anatomy and fitted shader constants change. No time advances. }
    CurrentFrame.RestoreEvaluator;C.RestoreSimulation(FSimulation);
    if D.Extension<>nil then begin
      D.Extension.RestoreState(FExtensionState);
      D.Extension.PrepareProfile;
      D.Extension.SetNativePose(Activity<>caCycling);
    end;
    C.PublishFit(P.Fit);C.EnsureNativeSkinReady;
    C.UpdateAppearance(0,0,FSimulation.AppearanceEffort,FSimulation.AppearancePhase,
      FSimulation.AppearanceBreathPhase,FSimulation.AppearanceBreathLoad,Activity<>caCycling);
    EndEvaluation;
    Dec(Old.Users);
  except
    CancelEvaluation;Dec(P.Users);FProfile:=Old;BindGeometryProfile(Old.Geometry);raise;
  end;
end;
procedure TCharacterActor.SetWorldSunDirection(const SunDirection:TVector3);
begin
  FWorldSun:=SunDirection;FHasWorldSun:=SunDirection.LengthSqr>1e-12;
  if not FHasWorldSun then FCyclingSunPublication:=0;
end;

procedure TCharacterActor.RefreshCyclingSun;
var ParentMatrix,ModelWorld,Inverse:TMatrix4;LocalRay:TVector3;D:TCharacterDefinition;
  PriorPublication:QWord;
begin
  if not FHasWorldSun or (FEvaluating and FWriteEvaluation) then Exit;
  if HasWorldTransform then ParentMatrix:=WorldTransform else ParentMatrix:=Transform;
  { A directional light depends on the linear transform. Translation alone
    does not invalidate the light in the current immutable packet. }
  if (FCyclingSunPublication<>0) and (FCyclingSunPublication=PublishedFrames) and
     TVector3.PerfectlyEquals(FWorldSun,FPublishedCyclingSun) and
     CompareMem(@ParentMatrix.Data[0,0],@FCyclingSunParent.Data[0,0],3*SizeOf(TVector4)) then Exit;
  D:=FDefinition.Definition;
  if (FCyclingSunPublication<>0) and not D.Evaluator.Scene.RenderOptions.ReceiveGlobalLights then begin
    ModelWorld:=ParentMatrix*InstanceModelTransform;
    if not ModelWorld.TryInverse(Inverse) then Exit;
    LocalRay:=Inverse.MultDirection(FWorldSun);
    if LocalRay.LengthSqr<1e-12 then Exit;
    if FEvaluating then CommitIfEvaluating;
    PriorPublication:=PublishedFrames;
    if PublishLightDirection(D.Evaluator.WorldSunField,LocalRay.Normalize) then begin
      FPublishedCyclingSun:=FWorldSun;
      FCyclingSunParent:=ParentMatrix;
      FCyclingSunPublication:=PublishedFrames;
      if (PublishedFrames<>PriorPublication) and (D.FResidentActor=Self) then D.FResidentActor:=nil;
      Exit;
    end;
  end;
  AcquireEvaluation;
end;

function TCharacterActor.CyclingTransitionPose(out Pose:TRiderPose):Boolean;
var C:TCharacterInstance;
begin
  C:=ActiveEvaluation;
  if C<>nil then begin
    Result:=C.PoseAnimating;
    if Result then Pose:=C.CurrentPose;
  end else begin
    Result:=FSimulation.PoseAnimating;
    if Result then Pose:=FSimulation.Pose;
  end;
end;

function TCharacterActor.TryAdvanceHiddenCyclingPose(Dt:Single;const Current:TRiderPose;
  out Pose:TRiderPose):Boolean;
var D:TCharacterDefinition;
begin
  CommitIfEvaluating;
  Result:=False;
  if(CurrentFrame=nil)or(CurrentFrame.GpuProducer<>nil)or
    FSimulation.FileClipPlaying or FSimulation.FileClipBlending or
    FSimulation.Fabric.AdjustActive or(Current.Motion.Standing>0)or
    (FSimulation.Pose.Motion.Standing>0)or
    (FSimulation.PoseAnimating and(FSimulation.PoseTo.Motion.Standing>0))then Exit;
  if FSimulation.PoseAnimating then
    AdvanceRiderPoseClock(FSimulation.Pose,FSimulation.PoseFrom,FSimulation.PoseTo,
      FSimulation.PoseElapsed,FSimulation.PoseDur,Dt,FSimulation.PoseAnimating)
  else begin FSimulation.Pose:=Current;FSimulation.HasPose:=True end;
  Pose:=FSimulation.Pose;
  D:=FDefinition.Definition;
  if D.FResidentActor=Self then D.FResidentActor:=nil;
  Result:=True;
end;

procedure TCharacterActor.AnimateLocomotion(Dt,Speed,Facing,Slope:Single;Phase:Single;Detail:Boolean;PreparedPose:TCharacterGaitModifier;PreparedJoints:TPreparedGaitJoints);
var C:TCharacterInstance;D:TCharacterDefinition;
  L:TInstanceParameterLayout;Reason:string;UseGpu,EligibleGpu:Boolean;
  ParentWorld:TMatrix4;
  TravelDirection,RunBlend,Effort:Single;
begin
  CommitIfEvaluating;
  D:=FDefinition.Definition;
  if not Detail and(Activity in[caWalking,caRunning])and(CurrentFrame.GpuProducer=nil)then begin
    { Invisible actors need clocks, not a mutable rig and a new render packet.
      A live GPU pose takes the existing synchronization path once on entry;
      later hidden ticks never restore/capture the shared evaluator. The next
      visible evaluation restores these clocks with the last complete pose. }
    FreeAndNil(FDetached);SetGpuPublication(nil,nil);
    Dt:=EnsureRange(Dt,0,0.1);TravelDirection:=1;if Speed<0 then TravelDirection:=-1;
    Speed:=EnsureRange(Abs(Speed),0,8);
    RunBlend:=EnsureRange((Speed/Max(FProfile.GaitScale,0.1)-2.0)/1.1,0,1);
    RunBlend:=RunBlend*RunBlend*(3-2*RunBlend);
    if Phase>=0 then FSimulation.GaitPhase:=Frac(Phase)
    else FSimulation.GaitPhase:=AdvanceGaitPhase(FSimulation.GaitPhase,Dt,TravelDirection*Speed,FProfile.GaitScale,RunBlend);
    if FSimulation.GaitPhase<0 then FSimulation.GaitPhase:=FSimulation.GaitPhase+1;
    Effort:=EnsureRange(0.15+Speed*0.18,0.15,1.2);
    AdvanceRiderBreathing(FBreathLoad,FBreathPhase,Dt,Effort);
    FSimulation.GaitDynamics:=Default(TGaitDynamicsState);
    FLastGaitSpeed:=TravelDirection*Speed;FLastGaitFacing:=Facing;FLastGaitSlope:=Slope;
    if D.FResidentActor=Self then D.FResidentActor:=nil;
    Exit;
  end;
  L:=D.Asset.Asset.ParameterLayout;
  EligibleGpu:=UseCharacterGpuLocomotion and UseCharacterInstancing and Detail and
    not Assigned(FGaitModifier) and
    (Activity in[caWalking,caRunning])and(LastCameraDistance>=36)and
    (L<>nil)and not L.GpuRejected and not RequireDeformedMeshBuffers and
    (CpuAnimationPoseConsumers=0);
  if EligibleGpu then EligibleGpu:=TAvatarGaitComputeGL.Supported(Reason);
  UseGpu:=EligibleGpu and GpuRenderReady;
  if UseGpu and(FDetached<>nil)and FDetached.CanAdvance(CurrentFrame,FSimulation)then begin
    if HasWorldTransform then ParentWorld:=WorldTransform else ParentWorld:=Transform;
    FDetached.Advance(FSimulation,CurrentFrame,Dt,Speed,Facing,Slope,Phase,ParentWorld);
    FDetached.Publish(Self,FSimulation,ParentWorld,FHasWorldSun,FWorldSun);
    FLastGaitSpeed:=Speed;FLastGaitFacing:=Facing;FLastGaitSlope:=Slope;
    if D.FResidentActor=Self then D.FResidentActor:=nil;
    Inc(CharacterGpuEvaluations);Inc(CharacterDetachedEvaluations);
    Exit;
  end;
  { A complete CPU publication establishes the immutable appearance template.
    The following supported draw activates the detached numeric path. }
  FGpuEvaluation:=False;
  try
    { A sibling actor may still own a deferred write on this definition.
      Acquire commits that writer before restoring this actor's state. }
    C:=AcquireEvaluation;
    try
      if D.Extension<>nil then D.Extension.SetNativePose(True);
      if EligibleGpu then EligibleGpu:=C.SupportsGpuLocomotion;
      SetGpuPublication(nil,nil,EligibleGpu);
      C.AnimateLocomotion(Dt,Speed,Facing,Slope,Phase,Detail,FBreathPhase,FBreathLoad,FGaitModifier,PreparedPose,PreparedJoints);
      Inc(CharacterCpuEvaluations);
      FLastGaitSpeed:=Speed;FLastGaitFacing:=Facing;FLastGaitSlope:=Slope;
      { Update lighting inside this same evaluation. Acquiring an evaluator
        after GPU publication would unnecessarily request a complete CPU pose. }
      if Detail then begin
        if FHasWorldSun then C.SetWorldSunDirection(FWorldSun);
        if C.Scene.RenderOptions.CachedAnimationRevision<>0 then
          Inc(C.Scene.RenderOptions.CachedAnimationRevision);
      end;
      EndEvaluation;
      if EligibleGpu and C.SupportsGpuLocomotion then begin
        try
          if FProfile.Gpu=nil then FProfile.Gpu:=TCharacterGpuLocomotion.Create(C,L);
          FDetached:=TCharacterGpuController.Create(C,CurrentFrame,FProfile.Gpu,
            FSimulation,FBreathPhase,FBreathLoad);
        except on E:Exception do begin
          if not((E is EInstanceBatchUnsupported)or(E is EArgumentException)or(E is EInvalidOperation))then raise;
          L.RejectGpu;WritelnLog('GPU characters','Using CPU gait: '+E.Message);
        end end;
      end;
    finally CancelEvaluation end;
  finally FGpuEvaluation:=False end;
end;
constructor TCharacterDefinitions.Create(Capacity:Integer);
begin inherited Create;FCapacity:=Capacity;if FCapacity<1 then FCapacity:=1 end;
function TCharacterDefinitions.Acquire(const Key:string):ICharacterDefinition;
var I:Integer;
begin
  Result:=nil;if Key='' then Exit;
  for I:=0 to High(FEntries)do if FEntries[I].Key=Key then begin
    Inc(FClock);FEntries[I].Used:=FClock;Exit(FEntries[I].Value);
  end;
end;
procedure TCharacterDefinitions.Publish(const Key:string;const Value:ICharacterDefinition);
var I,J:Integer;
begin
  if(Key='')or(Value=nil)then raise EArgumentException.Create('Invalid character definition');
  I:=0;while(I<Length(FEntries))and(FEntries[I].Key<>Key)do Inc(I);
  if I=Length(FEntries)then begin
    if I<FCapacity then SetLength(FEntries,I+1)
    else begin I:=0;for J:=1 to High(FEntries)do if FEntries[J].Used<FEntries[I].Used then I:=J end;
  end;
  FEntries[I].Key:=Key;FEntries[I].Value:=Value;
  Inc(FClock);FEntries[I].Used:=FClock;
end;
procedure TCharacterDefinitions.Clear;
begin FEntries:=nil end;
initialization
  UseCharacterGpuLocomotion:=GetEnvironmentVariable('REZVIVO_GPU_LOCOMOTION')<>'0';
finalization
  Definitions.Free;
  PendingActors.Free;
end.

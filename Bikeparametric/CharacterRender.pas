unit CharacterRender;
{$mode objfpc}{$H+}

{ A prepared character graph is an asset, not an actor. Actors retain small
  immutable frame packets. The same packet is consumed by every render pass;
  collecting or drawing a shadow never advances simulation.

  The producer evaluates the existing pose/cloth code on the asset's evaluator
  and calls Publish. No graph, geometry, shader or controller is cloned by
  TCharacterRenderInstance. Body fitting and wardrobe topology are asset work:
  body profiles provide immutable fitted streams; wardrobe topology changes
  require a new prepared asset generation. }
interface

uses Classes, SysUtils, CastleVectors, CastleBoxes, CastleScene, CastleTransform,
  CastleShapes, CastleSceneInternalShape, CastleRenderInstance, X3DNodes,
  X3DFields, CharacterRenderView, CharacterProfileGeometry, CastleInstanceParameters, RiderFrameWorkers;

type
  TCharacterRenderAsset = class;
  TCharacterRenderFrame = class;

  ICharacterRenderAsset = interface
    ['{42920621-AC93-4EA9-8B47-98DCCBC8EE0D}']
    function Asset: TCharacterRenderAsset;
  end;

  { Ownership of Owner passes to the asset. Scene is owned by Owner (or is
    Owner itself). Geometry/topology/material resources stay unchanged after
    construction; pose nodes, effect numbers and registered palettes may move.
    All operations use the scene thread, like CGE resource management. }
  TCharacterRenderAsset = class(TInterfacedObject, ICharacterRenderAsset)
  private
    FOwner: TObject;
    FScene: TCastleScene;
    FBounds: TBox3D;
    FSources: array of TObject;
    FParameterSources: array of TObject;
    FSourceLookup:array of Integer;
    FSourceMask:PtrUInt;
    FNumericFields, FPaletteTextures, FJointLists: TFPList;
    FViewSources: array of TObject;
    FViewClasses: array of TCharacterRenderViewClass;
    FSealed: Boolean;
    FParameterLayout:TInstanceParameterLayout;
    FFieldIndices,FGeometryIndices,FOtherIndices:array of Integer;
    FEvaluatorInputs:array of record
      Index:Integer;
      Kind:(eiField,eiMatrices,eiTexture);
    end;
    FParameterValueIndices,FOwnedParameterEntries:array of Integer;
    FOwnedParameter:array of Boolean;
    FParameterErrorLogged:Boolean;
    FSelectedTemplates:array of TCastleInstanceTemplate;
    procedure SealBindings;
    function ViewClass(Source: TObject): TCharacterRenderViewClass;
    procedure AddEffect(Node: TX3DNode);
    procedure AddSource(Source: TObject);
    procedure BindShape(const Shape: TShape);
    procedure BindPoseNode(Node: TX3DNode);
    function SourceIndex(Source: TObject): Integer;
  public
    constructor Create(Owner: TObject; Scene: TCastleScene;
      const ConservativeBounds: TBox3D);
    destructor Destroy; override;
    function Asset: TCharacterRenderAsset;
    procedure AdoptOwner(Owner:TObject);
    procedure RegisterView(Source: TObject; View: TCharacterRenderViewClass);
    { Exact ordered shape rosters are shared by all actors of this asset.
      The returned template is borrowed; retain the asset or a frame packet
      while a render collector uses it. It contains no actor/camera state. }
    function SelectTemplate(const Shapes:array of TGLShape):TCastleInstanceTemplate;
    property Scene: TCastleScene read FScene;
    property Bounds: TBox3D read FBounds;
    property ParameterLayout:TInstanceParameterLayout read FParameterLayout;
  end;

  TCharacterShapeValue=class
    Transform:TMatrix4;
  end;

  TCharacterRenderFrame = class(TInterfacedObject, ICastleRenderInstance, ICastleInstanceParameters,
    ICastleInstanceGpuParameters,ICastleRenderInstancePrepare,ICastleRenderInstanceFeedback,
    ICastleInstanceStaticTransforms,ICastleInstanceSparseParameters,ICastleInstanceResidentIdentity)
  private
    FAsset: ICharacterRenderAsset;
    FCaches:ICastleRenderInstanceCaches;
    FGeometryProfile:ICharacterProfileGeometry;
    FValues: array of TObject;
    FValueActive:array of Boolean;
    FPaletteIndices,FViewIndices:array of Integer;
    FPaletteDirty,FPaletteReplace:array of Boolean;
    FShapes: array of TGLShape;
    FModelTransform: TMatrix4;
    FModelTranslation,FModelScale:TVector3;
    FModelRotation:TVector4;
    FRevision,FUniformRevision: QWord;
    FOverrideGeneration,FResourceRevision:QWord;
    FParameters:TInstanceParameterVectors;
    FParameterDirty:array of Boolean;
    FHasPackedParameters:Boolean;
    FParametersMaterialized:Boolean;
    FPatches:array of TInstanceParameterPatch;
    FPatchCount:Integer;
    FParametersValid,FParametersPrepared:Boolean;
    FInstancedSkin,FOrdinarySkin:Boolean;
    FGpuProducer:ICastleInstanceGpuProducer;
    FGpuInput:IInterface;
    FCpuFallback:ICastleRenderInstance;
    FGpuBootstrapRequested:Boolean;
    FCompact:Boolean;
    FBaseKeep:ICastleRenderInstance;
    FBase:TCharacterRenderFrame;
    FParameterTask,FCompareTask:TRiderFrameTask;
    FChangedFields:array of Integer;
    FChangeCount:Integer;

    FOwnedPacked,FPackWithCache:Boolean;
    function ViewAt(Index:Integer):TCharacterRenderView;
    procedure CompareFields;
    procedure PackOwnedParameters;
    procedure ScheduleParameters;
    procedure PackParameters;
    procedure MarkParameterPatch(Index:Integer);
    procedure MaterializeParameters;
    procedure Capture(Previous: TCharacterRenderFrame);
    procedure PrepareViews;
  public
    constructor Create(const Asset: ICharacterRenderAsset;const Caches:ICastleRenderInstanceCaches;
      const Compact:Boolean=False);
    destructor Destroy; override;
    function ResolveValue(const Source: TObject): TObject;
    function PoseRevision:QWord;
    function UniformRevision:QWord;
    function ResidentIdentity:IInterface;
    function ResourceRevision:QWord;
    function ParameterLayout:TInstanceParameterLayout;
    function ParameterValues:PVector4;
    function ParameterRevision:QWord;
    function ParameterTemplate:ICastleInstanceParameters;
    function ParameterPatches(out Count:Integer):PInstanceParameterPatch;
    function GpuProducer:ICastleInstanceGpuProducer;
    function GpuInput:IInterface;
    function CpuFallback:ICastleRenderInstance;
    function GpuBootstrapRequested:Boolean;
    procedure PrepareOrdinaryRender;
    procedure InstanceShapeRendered(const Source:TObject;const Instanced:Boolean);
    function ResolveCache(const Source:TObject;const CacheClass:TCastleRenderInstanceCacheClass):TCastleRenderInstanceCache;
    function ShapeTransform(const Source:TObject;const Default:TMatrix4):TMatrix4;
    function StaticShapeTransform(const Source:TObject;out LocalMatrix:TMatrix4):Boolean;
    { Before evaluating the next pose, publish this actor's last camera
      feedback to its evaluator. No world or mesh data is copied. }
    procedure ApplyViewFeedback;
    { Restore evaluated outputs before restoring the matching simulation
      records. No simulation time advances, and no geometry is copied. }
    procedure RestoreEvaluator;
    { Numeric GPU publication retains the immutable appearance packet. Only
      explicitly changed fields have local storage; palettes and fitted
      resources are never copied out of an evaluator. }
    procedure SetVector(const Source:TObject;const Value:TVector4);
    procedure SetVectors(const Source:TObject;const Values:array of TVector4);
    procedure SetShapeTransform(const Source:TObject;const Value:TMatrix4);
    procedure SetHeadView(const HeadDelta,HairMatrix:TMatrix4);
    function ViewValue(const ViewClass:TCharacterRenderViewClass):TCharacterRenderView;
    property Compact:Boolean read FCompact;
    property Revision: QWord read FRevision;
  end;

  { Spatial actor. Independent placement and lifetime; no scene graph or mesh.
    A pool reuses packet storage only when no render collector retains it. }
  TCharacterRenderInstance = class(TCastleTransform,ICastleRenderInstanceSource)
  private
    type TFrameSlot = record
      Keep: ICastleRenderInstance;
      Frame: TCharacterRenderFrame;
    end;
    TUniformOverride = record
      Index: Integer;
      Value: TX3DField;
    end;
    var
      FAsset: ICharacterRenderAsset;
      FCaches:ICastleRenderInstanceCaches;
      FGeometryProfile:ICharacterProfileGeometry;
      FFrames: array of TFrameSlot;
      FCurrent: ICastleRenderInstance;
      FFrame: TCharacterRenderFrame;
      FPublishes: QWord;
      FOverrideGeneration,FResourceRevision:QWord;
      FOverrides: array of TUniformOverride;
      FPendingGpuProducer:ICastleInstanceGpuProducer;
      FPendingGpuInput:IInterface;
      FPendingGpuBootstrap:Boolean;
      FLastCpuFrame:ICastleRenderInstance;
      FGpuRenderReady:Boolean;
      FLastCameraDistance:Single;
      FPendingCompactSlot:Integer;
      FSelectedTemplateScratch:array of TGLShape;
    function GetGpuRenderReady:Boolean;
    function BeginCompactFrame(const Base:TCharacterRenderFrame;
      const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
      const Model:TMatrix4;const ModelTranslation:TVector3;const ModelRotation:TVector4):TCharacterRenderFrame;
    procedure CommitCompactFrame;
  protected
    procedure LocalRender(const Params: TRenderParams); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Bind(const Asset: ICharacterRenderAsset);
    procedure BindGeometryProfile(const Profile:ICharacterProfileGeometry);
    function InstancePacket:ICastleRenderInstance;
    function InstanceScene:TObject;
    function InstanceShapeCount:Integer;
    function InstanceShape(Index:Integer):TObject;
    function InstanceModelTransform:TMatrix4;
    { Instance parameters are copied, never sent to the shared graph. Names
      must already exist in the prepared shader interface; no shader variants
      or geometry are created by changing them. }
    procedure SetUniformValue(const UniformName: String; const Value: TX3DField);
    procedure ClearUniformOverrides;
    { Call once after evaluating this character. Retained packets stay frozen
      even when another instance evaluates the same scene before rendering. }
    procedure Publish;
    function BeginGpuFrame(const Base:TCharacterRenderFrame;
      const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
      const Model:TMatrix4;const ModelTranslation:TVector3;const ModelRotation:TVector4):TCharacterRenderFrame;
    procedure CommitGpuFrame;
    function PublishLightDirection(Source:TSFVec3f;const LocalDirection:TVector3):Boolean;
    procedure SetGpuPublication(const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
      const BootstrapRequested:Boolean=False);
    procedure PrepareResources(const Options: TPrepareResourcesOptions;
      const Params: TPrepareParams); override;
    function LocalBoundingBox: TBox3D; override;
    property PublishedFrames: QWord read FPublishes;
    property CurrentFrame: TCharacterRenderFrame read FFrame;
    property GpuRenderReady:Boolean read GetGpuRenderReady;
    property LastCameraDistance:Single read FLastCameraDistance;
  end;

var
  { Cumulative diagnostics: a normal GPU draw must never materialize the
    actor's complete parameter vector on the CPU. Scene-thread only. }
  CharacterCpuParameterMaterializations:QWord=0;

  { Diagnostic A/B switch; the uncached path remains the exact packing oracle. }
  UseCharacterParameterCache:Boolean=True;

implementation

uses SceneDaylight, RiderRuntimeAudit,CastleRendererInternalShader,CastleImages, CastleInternalShapesRenderer, CastleInternalRenderer,
  CastleRenderOptions, RiderShaderSharing,CastleLog,RiderFace,RiderHair,CastleInternalResourceWarmup;

function TCharacterRenderAsset.SelectTemplate(const Shapes:array of TGLShape):TCastleInstanceTemplate;
var I,J:Integer;Equal:Boolean;
begin
  for I:=0 to High(FSelectedTemplates)do begin
    if FSelectedTemplates[I].Count<>Length(Shapes)then Continue;
    Equal:=True;
    for J:=0 to High(Shapes)do if FSelectedTemplates[I][J]<>Shapes[J]then begin Equal:=False;Break end;
    if Equal then Exit(FSelectedTemplates[I]);
  end;
  { Never evict: already collected/frozen packets may still borrow a template.
    The packet retains this asset, so the cache needs no owning back-reference.
    Unusual custom filters with unbounded combinations retain the old path. }
  if Length(FSelectedTemplates)>=64 then Exit(nil);
  Result:=TCastleInstanceTemplate.Create(Shapes);
  I:=Length(FSelectedTemplates);SetLength(FSelectedTemplates,I+1);FSelectedTemplates[I]:=Result;
end;

constructor TCharacterRenderAsset.Create(Owner: TObject; Scene: TCastleScene;
  const ConservativeBounds: TBox3D);
begin
  inherited Create;
  if Scene=nil then
    raise EArgumentException.Create('Character asset requires a prepared scene');
  FScene:=Scene; FBounds:=ConservativeBounds;
  FNumericFields:=TFPList.Create; FPaletteTextures:=TFPList.Create;
  FJointLists:=TFPList.Create;
  FScene.Shapes.Traverse(@BindShape,False,False,False);
  FScene.RootNode.EnumerateNodes(TTransformNode,@BindPoseNode,False);
  FScene.RootNode.EnumerateNodes(TMatrixTransformNode,@BindPoseNode,False);
  FScene.RootNode.EnumerateNodes(TSwitchNode,@BindPoseNode,False);
  FScene.RootNode.EnumerateNodes(TAbstractLightNode,@BindPoseNode,False);
  { Transfer ownership only when construction succeeds. }
  FOwner:=Owner;
end;

destructor TCharacterRenderAsset.Destroy;
var I:Integer;
begin
  { Unregister template context callbacks before destroying the scene/shapes. }
  for I:=0 to High(FSelectedTemplates)do FSelectedTemplates[I].Free;
  FParameterLayout.Free;
  FNumericFields.Free; FPaletteTextures.Free; FJointLists.Free;
  FOwner.Free;
  inherited;
end;

function TCharacterRenderAsset.Asset: TCharacterRenderAsset;
begin Result:=Self end;
procedure TCharacterRenderAsset.AdoptOwner(Owner:TObject);
begin
  if(Owner=nil)or(FOwner<>nil)then raise EArgumentException.Create('Character asset owner already set');
  FOwner:=Owner;
end;

function TCharacterRenderAsset.ViewClass(Source: TObject): TCharacterRenderViewClass;
var I: Integer;
begin
  for I:=0 to High(FViewSources) do
    if FViewSources[I]=Source then Exit(FViewClasses[I]);
  Result:=nil;
end;

procedure TCharacterRenderAsset.RegisterView(Source: TObject; View: TCharacterRenderViewClass);
var I: Integer;
begin
  if FSealed then raise EInvalidOperation.Create('Character asset bindings are sealed');
  if (Source=nil) or (View=nil) then Exit;
  if ViewClass(Source)<>nil then Exit;
  I:=Length(FViewSources); SetLength(FViewSources,I+1); SetLength(FViewClasses,I+1);
  FViewSources[I]:=Source; FViewClasses[I]:=View; AddSource(Source);
end;

procedure TCharacterRenderAsset.AddSource(Source: TObject);
var I,J,N: Integer;
begin
  if Source=nil then Exit;
  N:=Length(FSources); I:=0;
  while (I<N) and (PtrUInt(FSources[I])<PtrUInt(Source)) do Inc(I);
  if (I<N) and (FSources[I]=Source) then Exit;
  SetLength(FSources,N+1);
  for J:=N downto I+1 do FSources[J]:=FSources[J-1];
  FSources[I]:=Source;
  { Frame snapshots keep their address-sorted lookup, but GPU offsets must
    not depend on heap allocation order. First registration follows graph
    traversal and gives equivalent assets the same rewritten shader code.
    Both arrays borrow the same scene-owned objects. }
  SetLength(FParameterSources,N+1);FParameterSources[N]:=Source;
end;

procedure TCharacterRenderAsset.SealBindings;
var I,Capacity,N,G:Integer;Slot,Address:PtrUInt;S:TObject;
begin
  if FSealed then Exit;
  Capacity:=8;while Capacity<Length(FSources)*2 do Capacity:=Capacity*2;
  SetLength(FSourceLookup,Capacity);FSourceMask:=Capacity-1;
  SetLength(FEvaluatorInputs,Length(FSources));N:=0;
  for I:=0 to High(FSources)do begin
    Address:=PtrUInt(FSources[I]);Slot:=((Address shr 4)xor(Address shr 16))and FSourceMask;
    while FSourceLookup[Slot]<>0 do Slot:=(Slot+1)and FSourceMask;
    FSourceLookup[Slot]:=I+1;
    S:=FSources[I];
    if S is TX3DField then FEvaluatorInputs[N].Kind:=eiField
    else if S is TMatrix4List then FEvaluatorInputs[N].Kind:=eiMatrices
    else if S is TPixelTextureNode then FEvaluatorInputs[N].Kind:=eiTexture
    else Continue;
    FEvaluatorInputs[N].Index:=I;Inc(N);
  end;
  SetLength(FEvaluatorInputs,N);
  SetLength(FFieldIndices,Length(FSources));SetLength(FOtherIndices,Length(FSources));
  SetLength(FGeometryIndices,Length(FSources));
  N:=0;G:=0;Slot:=0;
  for I:=0 to High(FSources)do
    if FSources[I] is TX3DField then begin FFieldIndices[N]:=I;Inc(N) end
    else if (FSources[I] is TShape) or (FSources[I] is TMatrix4List) then begin
      FGeometryIndices[G]:=I;Inc(G);
    end else begin FOtherIndices[Slot]:=I;Inc(Slot) end;
  SetLength(FGeometryIndices,G);
  SetLength(FFieldIndices,N);SetLength(FOtherIndices,Slot);
  FSealed:=True;
end;

function TCharacterRenderAsset.SourceIndex(Source: TObject): Integer;
var L,H,M: Integer;Slot,Address:PtrUInt;
begin
  { A sealed asset never changes its bindings. Resolve thousands of uniform
    fields per crowd draw without repeating pointer binary searches. Slots
    hold indices, not additional references to scene resources. }
  if FSealed then begin
    Address:=PtrUInt(Source);Slot:=((Address shr 4)xor(Address shr 16))and FSourceMask;
    while FSourceLookup[Slot]<>0 do begin
      M:=FSourceLookup[Slot]-1;
      if FSources[M]=Source then Exit(M);
      Slot:=(Slot+1)and FSourceMask;
    end;
    Exit(-1);
  end;
  L:=0; H:=High(FSources);
  while L<=H do begin
    M:=L+(H-L)div 2;
    if FSources[M]=Source then Exit(M);
    if PtrUInt(FSources[M])<PtrUInt(Source) then L:=M+1 else H:=M-1;
  end;
  Result:=-1;
end;

procedure TCharacterRenderAsset.AddEffect(Node: TX3DNode);
var E: TEffectNode; F: TX3DField; I: Integer; N: TX3DNode;
begin
  if not(Node is TEffectNode) then Exit;
  E:=TEffectNode(Node);
  if E.InternalSharedCodeKey='' then ShareRiderEffect(E);
  if E.InternalSharedCodeKey='' then
    raise EArgumentException.Create('Character effect needs retained shared uniforms');
  if E.InterfaceDeclarations=nil then Exit;
  for I:=0 to E.InterfaceDeclarations.Count-1 do begin
    F:=E.InterfaceDeclarations[I].Field;
    if (F=nil) or F.InternalRenderPassUniform then Continue;
    if F is TSFNode then begin
      N:=TSFNode(F).Value;
      { Generated floating palettes (hem etc.) are dynamic. Authored image
        atlases and baked dye textures belong to this asset generation. }
      if (N is TPixelTextureNode) and
         (TPixelTextureNode(N).FdImage.Value is TRGBAlphaFloatImage) then begin
        AddSource(N);
        if FPaletteTextures.IndexOf(N)<0 then FPaletteTextures.Add(N);
      end;
    end else if not(F is TMFNode) then begin
      AddSource(F);
      if FNumericFields.IndexOf(F)<0 then FNumericFields.Add(F);
    end;
  end;
end;

procedure TCharacterRenderAsset.BindPoseNode(Node:TX3DNode);
var T:TTransformNode;I:Integer;
begin
  if Node is TTransformNode then begin
    T:=TTransformNode(Node);
    AddSource(T.FdTranslation);AddSource(T.FdRotation);AddSource(T.FdScale);
    AddSource(T.FdCenter);AddSource(T.FdScaleOrientation);
  end else if Node is TMatrixTransformNode then
    AddSource(TMatrixTransformNode(Node).FdMatrix)
  else if Node is TSwitchNode then AddSource(TSwitchNode(Node).FdWhichChoice)
  else if Node is TAbstractLightNode then begin
    AddSource(TAbstractLightNode(Node).FdColor);
    AddSource(TAbstractLightNode(Node).FdIntensity);
    AddSource(TAbstractLightNode(Node).FdAmbientIntensity);
    AddSource(TAbstractLightNode(Node).FdOn);
    for I:=0 to TAbstractLightNode(Node).FdEffects.Count-1 do
      AddEffect(TAbstractLightNode(Node).FdEffects[I]);
    if Node is TDirectionalLightNode then AddSource(TDirectionalLightNode(Node).FdDirection);
  end;
end;

procedure TCharacterRenderAsset.BindShape(const Shape: TShape);
var I: Integer; Skin: TSkinNode; N: TObject; Mat:TX3DNode;
begin
  AddSource(Shape);
  if Shape.State.Appearance<>nil then begin
    Mat:=Shape.State.Appearance.Material;
    if Mat is TPhysicalMaterialNode then begin
      AddSource(TPhysicalMaterialNode(Mat).FdBaseColor);
      AddSource(TPhysicalMaterialNode(Mat).FdEmissiveColor);
      AddSource(TPhysicalMaterialNode(Mat).FdMetallic);
      AddSource(TPhysicalMaterialNode(Mat).FdRoughness);
    end else if Mat is TUnlitMaterialNode then
      AddSource(TUnlitMaterialNode(Mat).FdEmissiveColor);
  end;
  if Shape.State.Appearance<>nil then
    for I:=0 to Shape.State.Appearance.FdEffects.Count-1 do
      AddEffect(Shape.State.Appearance.FdEffects[I]);
  if Shape.State.Effects<>nil then
    for I:=0 to Shape.State.Effects.Count-1 do AddEffect(Shape.State.Effects[I]);
  Skin:=Shape.State.Skin;
  if Skin=nil then Exit;
  if Skin.InternalMeshCalculation=mcCpu then
    raise EArgumentException.Create('Shared character assets require GPU skinning');
  N:=Skin.InternalJointMatrix;
  if N<>nil then begin
    AddSource(N); if FJointLists.IndexOf(N)<0 then FJointLists.Add(N);
  end;
  N:=Skin.InternalJointTexture;
  if N<>nil then begin
    AddSource(N); if FPaletteTextures.IndexOf(N)<0 then FPaletteTextures.Add(N);
  end;
end;

constructor TCharacterRenderFrame.Create(const Asset: ICharacterRenderAsset;const Caches:ICastleRenderInstanceCaches;
  const Compact:Boolean);
var I: Integer; S: TObject; P: TPixelTextureNode; V: TCharacterRenderViewClass;
begin
  inherited Create;
  FAsset:=Asset;FCaches:=Caches;FAsset.Asset.SealBindings;FCompact:=Compact;
  SetLength(FValues,Length(FAsset.Asset.FSources));
  SetLength(FParameterDirty,Length(FValues));
  if Compact then SetLength(FValueActive,Length(FValues));
  SetLength(FPaletteDirty,Length(FValues));SetLength(FPaletteReplace,Length(FValues));
  for I:=0 to High(FValues) do begin
    S:=FAsset.Asset.FSources[I];
    if Compact then begin
      V:=FAsset.Asset.ViewClass(S);
      if V<>nil then begin
        FValues[I]:=V.Create;
        SetLength(FViewIndices,Length(FViewIndices)+1);
        FViewIndices[High(FViewIndices)]:=I;
      end;
      Continue;
    end;
    if S is TX3DField then
      FValues[I]:=TX3DFieldClass(S.ClassType).CreateUndefined(nil,False,TX3DField(S).X3DName)
    else if S is TShape then FValues[I]:=TCharacterShapeValue.Create
    else if S is TMatrix4List then FValues[I]:=TMatrix4List.Create
    else if S is TPixelTextureNode then begin
      P:=TPixelTextureNode.Create;
      P.KeepExistingBegin;
      P.FdTextureProperties.AssignValue(TPixelTextureNode(S).FdTextureProperties);
      P.RepeatS:=TPixelTextureNode(S).RepeatS;
      P.RepeatT:=TPixelTextureNode(S).RepeatT;
      FValues[I]:=P;
      SetLength(FPaletteIndices,Length(FPaletteIndices)+1);
      FPaletteIndices[High(FPaletteIndices)]:=I;
    end else begin
      V:=FAsset.Asset.ViewClass(S);
      if V=nil then raise EArgumentException.Create('Unsupported character packet value');
      FValues[I]:=V.Create;
      SetLength(FViewIndices,Length(FViewIndices)+1);
      FViewIndices[High(FViewIndices)]:=I;
    end;
  end;
end;

procedure TCharacterRenderFrame.PackOwnedParameters;
var A:TCharacterRenderAsset;L:TInstanceParameterLayout;I,E,K:Integer;
begin
  A:=FAsset.Asset;L:=A.FParameterLayout;
  FOwnedPacked:=False;
  for I:=0 to High(A.FOwnedParameterEntries) do begin
    E:=A.FOwnedParameterEntries[I];K:=A.FParameterValueIndices[E];
    if FPackWithCache and FHasPackedParameters and not FParameterDirty[K] then Continue;
    if not L.PackInto(E,FValues[K],@FParameters[0],Length(FParameters)) then Exit;
  end;
  FOwnedPacked:=True;
end;

procedure TCharacterRenderFrame.ScheduleParameters;
begin
  { A sealed snapshot may be used immediately by shadows. Its changed fields
    are already known here. PackParameters writes them in the existing pass
    without issuing a worker that would have to be joined by the first draw. }
  if FutureFramesEnabled or not RiderFrameWorkersEnabled or not FHasPackedParameters or FCompact or
     (Length(FAsset.Asset.FOwnedParameterEntries)=0) then Exit;
  if FParameterTask=nil then FParameterTask:=TRiderFrameTask.Create;
  FPackWithCache:=UseCharacterParameterCache;
  FParameterTask.Submit(fwParameters,@PackOwnedParameters);
end;

procedure TCharacterRenderFrame.PackParameters;
var I,K,N:Integer;L:TInstanceParameterLayout;V:TObject;E:TInstanceParameterEntry;
begin
  FParametersPrepared:=True;FParametersValid:=False;L:=FAsset.Asset.FParameterLayout;
  if L=nil then begin
    L:=TInstanceParameterLayout.Create;
    FAsset.Asset.FParameterLayout:=L;
    for I:=0 to High(FAsset.Asset.FParameterSources) do L.AddSource(FAsset.Asset.FParameterSources[I]);
    SetLength(FAsset.Asset.FParameterValueIndices,L.Count);
    SetLength(FAsset.Asset.FOwnedParameter,L.Count);
    SetLength(FAsset.Asset.FOwnedParameterEntries,L.Count);
    N:=0;
    for I:=0 to L.Count-1 do begin
      V:=L.Entries[I].Source;K:=FAsset.Asset.SourceIndex(V);
      FAsset.Asset.FParameterValueIndices[I]:=K;
      if (K>=0) and ((V is TX3DField) or (V is TMatrix4List)) then begin
        FAsset.Asset.FOwnedParameter[I]:=True;
        FAsset.Asset.FOwnedParameterEntries[N]:=I;Inc(N);
      end;
    end;
    SetLength(FAsset.Asset.FOwnedParameterEntries,N);
  end;
  if L.Stride=0 then Exit;
  if FParameterTask<>nil then FParameterTask.Finish;
  SetLength(FParameters,L.Stride);
  for I:=0 to L.Count-1 do begin
    if FOwnedPacked and FAsset.Asset.FOwnedParameter[I] then Continue;
    K:=FAsset.Asset.FParameterValueIndices[I];
    { A reusable CPU packet keeps its own packed values. Capture marks exact
      changes against that same packet, not against the last displayed actor.
      Unseen publications may therefore be skipped without losing a change. }
    if UseCharacterParameterCache and not FCompact and FHasPackedParameters and(K>=0)and
      not FParameterDirty[K] then Continue;
    E:=L.Entries[I];
    if(K>=0)and not FCompact and not(FValues[K] is TCharacterRenderView)then
      V:=FValues[K] else V:=ResolveValue(E.Source);
    if not L.PackInto(I,V,@FParameters[0],Length(FParameters)) then begin
      if not FAsset.Asset.FParameterErrorLogged then begin
        FAsset.Asset.FParameterErrorLogged:=True;
        WritelnLog('Character instances',Format('Packet layout mismatch: %s source=%s resolved=%s rows=%d size=%dx%d',
          [E.Name,E.Source.ClassName,V.ClassName,E.ElementCount,E.Width,E.Height]));
      end;
      Exit;
    end;
  end;
  FParametersValid:=True;
  FParametersMaterialized:=True;
  FHasPackedParameters:=True;
  if Length(FParameterDirty)>0 then FillChar(FParameterDirty[0],Length(FParameterDirty),0);
end;

function TCharacterRenderFrame.ParameterLayout:TInstanceParameterLayout;
begin
  if not FParametersPrepared then PackParameters;
  if FParametersValid then Result:=FAsset.Asset.FParameterLayout else Result:=nil;
end;
function TCharacterRenderFrame.ParameterValues:PVector4;
begin
  if not FParametersPrepared then PackParameters;
  if FCompact and (FGpuProducer=nil) and (FPatchCount=0) and (FBase<>nil) then
    Exit(FBase.ParameterValues);
  if FCompact and FParametersValid and not FParametersMaterialized then MaterializeParameters;
  if FParametersValid and(Length(FParameters)>0)then Result:=@FParameters[0] else Result:=nil;
end;
function TCharacterRenderFrame.ParameterTemplate:ICastleInstanceParameters;
begin
  { The GPU animation cache retains templates between draws. A change of
    world light must not give it ownership of a frozen actor's geometry. }
  if FCompact and(FGpuProducer<>nil)and(FBase<>nil) then Result:=FBase else Result:=nil;
end;
function TCharacterRenderFrame.ParameterPatches(out Count:Integer):PInstanceParameterPatch;
begin
  Count:=FPatchCount;
  if Count>0 then Result:=@FPatches[0]else Result:=nil;
end;
procedure TCharacterRenderFrame.MarkParameterPatch(Index:Integer);
var I,Offset,Count:Integer;L:TInstanceParameterLayout;
begin
  if not FCompact or(Index<0)then Exit;
  L:=FAsset.Asset.ParameterLayout;
  Offset:=L.Entries[Index].Vec4Offset;
  if Index+1<L.Count then Count:=L.Entries[Index+1].Vec4Offset-Offset else Count:=L.Stride-Offset;
  for I:=0 to FPatchCount-1 do if FPatches[I].Offset=Offset then Exit;
  if FPatchCount=Length(FPatches)then SetLength(FPatches,Length(FPatches)*2+8);
  FPatches[FPatchCount].Offset:=Offset;FPatches[FPatchCount].Count:=Count;
  FPatches[FPatchCount].Values:=@FParameters[Offset];Inc(FPatchCount);
end;
procedure TCharacterRenderFrame.MaterializeParameters;
var Saved:TInstanceParameterVectors;I,N,At:Integer;L:TInstanceParameterLayout;
begin
  { Explicit diagnostics/ordinary consumers can request the full CPU vector.
    Instanced draws use the retained template plus these sparse patches. }
  if FBase=nil then raise EInvalidOperation.Create('Missing GPU parameter template');
  Inc(CharacterCpuParameterMaterializations);
  N:=0;for I:=0 to FPatchCount-1 do Inc(N,FPatches[I].Count);
  SetLength(Saved,N);At:=0;
  for I:=0 to FPatchCount-1 do begin
    Move(FPatches[I].Values^,Saved[At],FPatches[I].Count*SizeOf(TVector4));Inc(At,FPatches[I].Count);
  end;
  L:=FAsset.Asset.ParameterLayout;
  Move(FBase.ParameterValues^,FParameters[0],L.Stride*SizeOf(TVector4));At:=0;
  for I:=0 to FPatchCount-1 do begin
    Move(Saved[At],FPatches[I].Values^,FPatches[I].Count*SizeOf(TVector4));Inc(At,FPatches[I].Count);
  end;
  FParametersMaterialized:=True;
end;
function TCharacterRenderFrame.ParameterRevision:QWord;
begin Result:=FUniformRevision end;
function TCharacterRenderFrame.GpuProducer:ICastleInstanceGpuProducer;
begin Result:=FGpuProducer end;
function TCharacterRenderFrame.GpuInput:IInterface;
begin Result:=FGpuInput end;
function TCharacterRenderFrame.CpuFallback:ICastleRenderInstance;
begin Result:=FCpuFallback end;
function TCharacterRenderFrame.GpuBootstrapRequested:Boolean;
begin Result:=FGpuBootstrapRequested end;

destructor TCharacterRenderFrame.Destroy;
var I: Integer;
begin
  FCompareTask.Free;FParameterTask.Free;
  for I:=0 to High(FValues) do
    if FValues[I] is TPixelTextureNode then begin
      TTextureResources.Unprepare(TPixelTextureNode(FValues[I]));
      TPixelTextureNode(FValues[I]).KeepExistingEnd;
      TPixelTextureNode(FValues[I]).FreeIfUnused;
    end else FValues[I].Free;
  { Release the graph only after its field/texture users. }
  FCaches:=nil;FGeometryProfile:=nil;FBase:=nil;FBaseKeep:=nil;FAsset:=nil;
  inherited;
end;

procedure CopyCharacterMatrixList(Dest,Source:TMatrix4List);
begin
  if Dest=Source then Exit;
  if Assigned(Dest.OnNotify)then begin Dest.Assign(Source);Exit end;
  Dest.Count:=Source.Count;
  if Source.Count<>0 then Move(Source.L^,Dest.L^,PtrUInt(Source.Count)*SizeOf(TMatrix4));
end;

procedure TCharacterRenderFrame.CompareFields;
var A:TCharacterRenderAsset;J,I:Integer;
begin
  A:=FAsset.Asset;FChangeCount:=0;
  for J:=0 to High(A.FFieldIndices) do begin
    I:=A.FFieldIndices[J];
    if (FRevision=0) or not SharedUniformValuesEqual(TX3DField(FValues[I]),TX3DField(A.FSources[I])) then begin
      FChangedFields[FChangeCount]:=I;Inc(FChangeCount);
    end;
  end;
end;

procedure TCharacterRenderFrame.Capture(Previous: TCharacterRenderFrame);
var A: TCharacterRenderAsset; I,J: Integer; S,D: TObject;
  SourceImage, DestImage: TCastleImage; P: TPixelTextureNode;
  SameLayout: Boolean;
  Shapes: TShapeList; Shape: TShape;Stamp,PaletteStamp:TCharacterCpuStamp;
begin
  if FParameterTask<>nil then FParameterTask.Finish;
  FOwnedPacked:=False;
  FInstancedSkin:=False;FOrdinarySkin:=False;
  A:=FAsset.Asset;
  BeginCharacterCpu(Stamp);A.Scene.InternalFlushTransformations;EndCharacterCpu(ccCaptureFlush,Stamp);
  { The evaluator is exclusively acquired. Resolve the traversal before
    opening the read-only interval. During comparison the caller only copies
    already-flushed transforms. No event, texture callback or field write
    runs until the job has joined. }
  Shapes:=A.Scene.Shapes.TraverseList(True,True,False);
  SetLength(FChangedFields,Length(A.FFieldIndices));
  if FutureFramesEnabled then CompareFields
  else begin
    if FCompareTask=nil then FCompareTask:=TRiderFrameTask.Create;
    FCompareTask.Submit(fwCapture,@CompareFields);
  end;
  try
    BeginCharacterCpu(Stamp);
    FModelTransform:=A.Scene.Transform;
    FModelTranslation:=A.Scene.Translation;FModelScale:=A.Scene.Scale;
    FModelRotation:=A.Scene.Rotation;
    SetLength(FShapes,Shapes.Count);
    for I:=0 to Shapes.Count-1 do begin
      Shape:=Shapes[I];
      FShapes[I]:=TGLShape(Shape);
    end;
    for J:=0 to High(A.FGeometryIndices) do begin
      I:=A.FGeometryIndices[J];S:=A.FSources[I];D:=FValues[I];
      if D is TCharacterShapeValue then
        TCharacterShapeValue(D).Transform:=TShape(S).State.Transformation.Transform
      else if D is TMatrix4List then begin
        if(TMatrix4List(D).Count<>TMatrix4List(S).Count)or
          ((TMatrix4List(S).Count>0)and not CompareMem(TMatrix4List(D).L,
            TMatrix4List(S).L,PtrUInt(TMatrix4List(S).Count)*SizeOf(TMatrix4)))then begin
          CopyCharacterMatrixList(TMatrix4List(D),TMatrix4List(S));
          FParameterDirty[I]:=True;
        end;
      end;
    end;
    EndCharacterCpu(ccCaptureShapes,Stamp);
  finally
    if FCompareTask<>nil then FCompareTask.Finish;
  end;
  BeginCharacterCpu(Stamp);
  for J:=0 to FChangeCount-1 do begin
    I:=FChangedFields[J];TX3DField(FValues[I]).AssignValue(TX3DField(A.FSources[I]));
    FParameterDirty[I]:=True;
  end;
  for J:=0 to High(A.FOtherIndices) do begin
    I:=A.FOtherIndices[J];S:=A.FSources[I];D:=FValues[I];
    if D is TCharacterRenderView then begin
      if Previous<>nil then
        TCharacterRenderView(D).InheritHistory(Previous.ViewAt(I));
      TCharacterRenderView(D).CapturePose(S);
    end else if D is TPixelTextureNode then begin
      BeginCharacterCpu(PaletteStamp);
      try
      P:=TPixelTextureNode(D);
      P.RepeatS:=TPixelTextureNode(S).RepeatS;
      P.RepeatT:=TPixelTextureNode(S).RepeatT;
      SourceImage:=TPixelTextureNode(S).FdImage.Value;
      if SourceImage=nil then raise EInvalidOperation.Create('Character palette is absent');
      DestImage:=P.FdImage.Value;
      SameLayout:=(DestImage<>nil) and (DestImage.ClassType=SourceImage.ClassType) and
        (DestImage.Width=SourceImage.Width) and (DestImage.Height=SourceImage.Height);
      if SameLayout and CompareMem(SourceImage.RawPixels,DestImage.RawPixels,SourceImage.Size)then
        Continue;
      if not SameLayout then begin
        P.FdImage.Value:=SourceImage.MakeCopy;
        FPaletteReplace[I]:=True;
      end else begin
        Move(SourceImage.RawPixels^,DestImage.RawPixels^,SourceImage.Size);
      end;
      { Publication keeps exact CPU pixels. Individual GL palettes are only
        needed if an ordinary draw is actually selected; atlas draws already
        transfer these values together. Never upload both paths eagerly. }
      FPaletteDirty[I]:=True;
      FParameterDirty[I]:=True;
      finally EndCharacterCpu(ccCapturePalettes,PaletteStamp) end;
    end;
  end;
  EndCharacterCpu(ccCaptureValues,Stamp);
  Inc(FRevision);
  FUniformRevision:=NextRenderInstanceUniformRevision;
end;

function TCharacterRenderFrame.PoseRevision:QWord;
begin
  { Instance draws use this revision instead of the scene's revision.
    The same paused packet can be rendered with either facial shape.
    Keep revision zero for meshes using the per-frame fallback. }
  Result:=FRevision shl 1;
  if (FRevision<>0) and AnimePortraitsActive then Inc(Result);
end;
procedure TCharacterRenderFrame.InstanceShapeRendered(const Source:TObject;
  const Instanced:Boolean);
begin
  if not(Source is TShape)then Exit;
  if(TShape(Source).State.Skin=nil)or(TShape(Source).State.Skin.FdJoints.Count<=1)then Exit;
  if Instanced then FInstancedSkin:=True else FOrdinarySkin:=True;
end;

function TCharacterRenderInstance.GetGpuRenderReady:Boolean;
begin
  { Every publication starts without draw feedback. In particular a changed
    light or render mode can reject instancing without invalidating a compiled
    shader. The next update must then publish a current complete CPU pose. }
  Result:=FGpuRenderReady and(FFrame<>nil)and FFrame.FInstancedSkin and
    not FFrame.FOrdinarySkin and(FFrame.FOverrideGeneration=FOverrideGeneration);
end;

function TCharacterRenderFrame.UniformRevision:QWord;
begin Result:=FUniformRevision end;
function TCharacterRenderFrame.ResidentIdentity:IInterface;
begin Result:=FCaches end;
function TCharacterRenderFrame.ResourceRevision:QWord;
begin Result:=FResourceRevision end;
function TCharacterRenderFrame.ResolveCache(const Source:TObject;
  const CacheClass:TCastleRenderInstanceCacheClass):TCastleRenderInstanceCache;
begin Result:=FCaches.Resolve(Source,CacheClass) end;
function TCharacterRenderFrame.ResolveValue(const Source: TObject): TObject;
var I: Integer;
begin
  if(FGeometryProfile<>nil)and(Source is TAbstractComposedGeometryNode)then begin
    Result:=FGeometryProfile.Resolve(Source);if Result<>Source then Exit;
  end;
  I:=FAsset.Asset.SourceIndex(Source);
  if(I>=0)and(FValues[I]<>nil)and(not FCompact or FValueActive[I]or(FValues[I] is TCharacterRenderView))then Result:=FValues[I]
  else if FBase<>nil then Exit(FBase.ResolveValue(Source)) else Result:=Source;
  if Result is TCharacterRenderView then Result:=ViewAt(I).RenderValue;
end;

function TCharacterRenderFrame.ShapeTransform(const Source:TObject;const Default:TMatrix4):TMatrix4;
var I:Integer;
begin
  I:=FAsset.Asset.SourceIndex(Source);
  if(I>=0)and(FValues[I] is TCharacterShapeValue)and(not FCompact or FValueActive[I])then
    Result:=TCharacterShapeValue(FValues[I]).Transform
  else if FBase<>nil then Result:=FBase.ShapeTransform(Source,Default)
  else Result:=Default;
end;

function TCharacterRenderFrame.StaticShapeTransform(const Source:TObject;out LocalMatrix:TMatrix4):Boolean;
var I:Integer;
begin
  Result:=False;
  if not FCompact or(FGpuProducer=nil)or(FBase=nil)or not(Source is TShape)then Exit;
  I:=FAsset.Asset.SourceIndex(Source);
  if(I<0)or FValueActive[I]then Exit;
  { The retained appearance frame is immutable. A head/hair transform override
    deliberately opts out until its full follow matrix is supplied on GPU. }
  LocalMatrix:=FBase.ShapeTransform(Source,TShape(Source).State.Transformation.Transform);
  Result:=True;
end;

procedure TCharacterRenderFrame.ApplyViewFeedback;
var I: Integer;
begin
  for I:=0 to High(FViewIndices) do
    ViewAt(FViewIndices[I]).ApplyFeedback(
      FAsset.Asset.FSources[FViewIndices[I]]);
end;

procedure TCharacterRenderFrame.RestoreEvaluator;
var I,J:Integer;A:TCharacterRenderAsset;S,D:TObject;Image,Target:TCastleImage;Scene:TCastleScene;Stamp:TCharacterCpuStamp;
begin
  if FBase<>nil then FBase.RestoreEvaluator;
  Scene:=FAsset.Asset.Scene;
  Scene.BeginChangesSchedule;
  try
  BeginCharacterCpu(Stamp);
  A:=FAsset.Asset;
  for J:=0 to High(A.FEvaluatorInputs)do begin
    I:=A.FEvaluatorInputs[J].Index;
    if FCompact and not FValueActive[I]then Continue;
    S:=FValues[I];if S=nil then Continue;
    D:=A.FSources[I];
    case A.FEvaluatorInputs[J].Kind of
    eiField:if not SharedUniformValuesEqual(TX3DField(D),TX3DField(S))then TX3DField(D).Send(TX3DField(S));
    eiMatrices:CopyCharacterMatrixList(TMatrix4List(D),TMatrix4List(S));
    eiTexture:begin
      { A skipped appearance tick still owns its previous hem/skin palette.
        Restore CPU pixels as well as controller state. Only packet textures
        are rendered, so the evaluator never needs a GPU upload here. }
      Image:=TPixelTextureNode(S).FdImage.Value;
      Target:=TPixelTextureNode(D).FdImage.Value;
      if(Image<>nil)and(Target<>nil)and(Image.ClassType=Target.ClassType)and
        (Image.Width=Target.Width)and(Image.Height=Target.Height)then
        Move(Image.RawPixels^,Target.RawPixels^,Image.Size)
      else if Image<>nil then TPixelTextureNode(D).FdImage.Value:=Image.MakeCopy;
    end;
    end;
  end;
  FAsset.Asset.Scene.Translation:=FModelTranslation;
  FAsset.Asset.Scene.Rotation:=FModelRotation;
  FAsset.Asset.Scene.Scale:=FModelScale;
  EndCharacterCpu(ccRestoreValues,Stamp);
  finally
    BeginCharacterCpu(Stamp);Scene.EndChangesSchedule;EndCharacterCpu(ccRestoreDispatch,Stamp);
  end;
end;

procedure TCharacterRenderFrame.PrepareOrdinaryRender;
var I,J:Integer;P:TPixelTextureNode;Pixels:TCastleImage;
  CachedImage:TEncodedImage;Resource:TTextureResource;
begin
  if FCompact and(FGpuProducer=nil)and(FBase<>nil) then begin
    FBase.PrepareOrdinaryRender;
    Exit;
  end;
  for I:=0 to High(FPaletteIndices)do begin
    J:=FPaletteIndices[I];P:=TPixelTextureNode(FValues[J]);
    if FPaletteDirty[J]then begin
      Pixels:=P.FdImage.Value;
      if not FPaletteReplace[J]and(Pixels is TRGBAlphaFloatImage)and P.IsTextureLoaded then begin
        CachedImage:=P.TextureImage;
        if(CachedImage<>Pixels)and(CachedImage is TRGBAlphaFloatImage)and
          (CachedImage.Size=Pixels.Size)then
          Move(Pixels.RawPixels^,CachedImage.RawPixels^,Pixels.Size);
        Resource:=TTextureResources.Get(P);
        if Resource<>nil then
          Resource.UpdateTextureContentsRgbaFloat(Pixels.Width,Pixels.Height,Pixels.RawPixels);
      end else begin
        P.IsTextureLoaded:=False;TTextureResources.Unprepare(P);
      end;
    end;
    { Prepare also restores resources after context loss, even when this
      immutable packet has not changed since the previous frame. }
    TTextureResources.Prepare(FAsset.Asset.Scene.RenderOptions,P);
    FPaletteDirty[J]:=False;FPaletteReplace[J]:=False;
  end;
  PrepareViews;
end;

function TCharacterRenderFrame.ViewAt(Index:Integer):TCharacterRenderView;
begin
  { A lighting-only packet retains the complete frozen pose, including the
    face, hair and their LOD feedback. GPU poses own their animated views. }
  if FCompact and(FGpuProducer=nil)and(FBase<>nil) then
    Result:=TCharacterRenderView(FBase.FValues[Index])
  else Result:=TCharacterRenderView(FValues[Index]);
end;

procedure TCharacterRenderFrame.PrepareViews;
var I:Integer;
begin
  for I:=0 to High(FViewIndices) do
    ViewAt(FViewIndices[I]).PrepareRender(FAsset.Asset.Scene.RenderOptions);
end;

constructor TCharacterRenderInstance.Create(AOwner: TComponent);
begin inherited; Collides:=False; Pickable:=False;FPendingCompactSlot:=-1 end;

destructor TCharacterRenderInstance.Destroy;
begin
  ClearUniformOverrides;
  FPendingGpuInput:=nil;FPendingGpuProducer:=nil;FLastCpuFrame:=nil;
  FFrame:=nil; FCurrent:=nil; FFrames:=nil; FCaches:=nil;FGeometryProfile:=nil;FAsset:=nil;
  inherited;
end;

procedure TCharacterRenderInstance.Bind(const Asset: ICharacterRenderAsset);
begin
  ClearUniformOverrides;
  FPendingGpuInput:=nil;FPendingGpuProducer:=nil;FLastCpuFrame:=nil;
  FGpuRenderReady:=False;FLastCameraDistance:=0;
  FPendingGpuBootstrap:=False;
  FFrame:=nil; FCurrent:=nil; FFrames:=nil; FGeometryProfile:=nil; FAsset:=Asset;
  FCaches:=TCastleRenderInstanceCaches.Create;
  FResourceRevision:=NextRenderInstanceUniformRevision;
  VisibleChangeHere([vcVisibleGeometry]);
end;

procedure TCharacterRenderInstance.BindGeometryProfile(const Profile:ICharacterProfileGeometry);
begin
  if FGeometryProfile<>Profile then FResourceRevision:=NextRenderInstanceUniformRevision;
  FGeometryProfile:=Profile;
end;

function TCharacterRenderInstance.InstancePacket:ICastleRenderInstance;
begin Result:=FCurrent end;
function TCharacterRenderInstance.InstanceScene:TObject;
begin if FAsset=nil then Result:=nil else Result:=FAsset.Asset.Scene end;
function TCharacterRenderInstance.InstanceShapeCount:Integer;
begin if FFrame=nil then Result:=0 else Result:=Length(FFrame.FShapes) end;
function TCharacterRenderInstance.InstanceShape(Index:Integer):TObject;
begin Result:=FFrame.FShapes[Index] end;
function TCharacterRenderInstance.InstanceModelTransform:TMatrix4;
begin if FFrame=nil then Result:=TMatrix4.Identity else Result:=FFrame.FModelTransform end;

procedure TCharacterRenderInstance.ClearUniformOverrides;
var I: Integer;
begin
  for I:=0 to High(FOverrides) do FOverrides[I].Value.Free;
  FOverrides:=nil;
  Inc(FOverrideGeneration);
  FResourceRevision:=NextRenderInstanceUniformRevision;
end;

procedure TCharacterRenderInstance.SetUniformValue(const UniformName: String; const Value: TX3DField);
var I,J,N: Integer; Source: TObject; Found: Boolean;
begin
  if (FAsset=nil) or (Value=nil) then
    raise EArgumentException.Create('A uniform needs a bound character and value');
  Found:=False;
  { Validate all matching declarations before changing any override. }
  for I:=0 to High(FAsset.Asset.FSources) do begin
    Source:=FAsset.Asset.FSources[I];
    if (Source is TX3DField) and (TX3DField(Source).X3DName=UniformName) then begin
      Found:=True;
      if Source.ClassType<>Value.ClassType then
        raise EArgumentException.Create('Character uniform type mismatch: '+UniformName);
    end;
  end;
  if not Found then raise EArgumentException.Create('Unknown character uniform: '+UniformName);
  Inc(FOverrideGeneration);
  FResourceRevision:=NextRenderInstanceUniformRevision;
  for I:=0 to High(FAsset.Asset.FSources) do begin
    Source:=FAsset.Asset.FSources[I];
    if not(Source is TX3DField) or (TX3DField(Source).X3DName<>UniformName) then Continue;
    J:=0;
    while (J<Length(FOverrides)) and (FOverrides[J].Index<>I) do Inc(J);
    if J=Length(FOverrides) then begin
      N:=Length(FOverrides); SetLength(FOverrides,N+1);
      FOverrides[J].Index:=I;
      FOverrides[J].Value:=TX3DFieldClass(Value.ClassType).CreateUndefined(nil,False,UniformName);
    end;
    FOverrides[J].Value.AssignValue(Value);
  end;
end;

procedure TCharacterRenderInstance.Publish;
var I,J: Integer;NewFrame:TCharacterRenderFrame;Keep:ICastleRenderInstance;
begin
  if FAsset=nil then raise EInvalidOperation.Create('Character render asset is unbound');
  I:=0;
  while (I<Length(FFrames)) and ((FFrames[I].Frame.RefCount<>1)or FFrames[I].Frame.FCompact) do Inc(I);
  if I=Length(FFrames) then begin
    NewFrame:=TCharacterRenderFrame.Create(FAsset,FCaches);Keep:=NewFrame;
    SetLength(FFrames,I+1);
    FFrames[I].Frame:=NewFrame;
    FFrames[I].Keep:=Keep;
  end;
  FFrames[I].Frame.FGeometryProfile:=FGeometryProfile;
  FFrames[I].Frame.FResourceRevision:=FResourceRevision;
  FFrames[I].Frame.Capture(FFrame);
  for J:=0 to High(FOverrides) do begin
    if not SharedUniformValuesEqual(TX3DField(FFrames[I].Frame.FValues[FOverrides[J].Index]),
      FOverrides[J].Value)then begin
      TX3DField(FFrames[I].Frame.FValues[FOverrides[J].Index]).AssignValue(FOverrides[J].Value);
      FFrames[I].Frame.FParameterDirty[FOverrides[J].Index]:=True;
    end;
  end;
  FFrames[I].Frame.FParametersPrepared:=False;
  FFrames[I].Frame.FParametersValid:=False;
  FFrames[I].Frame.FGpuProducer:=FPendingGpuProducer;
  FFrames[I].Frame.FGpuInput:=FPendingGpuInput;
  FFrames[I].Frame.FGpuBootstrapRequested:=FPendingGpuBootstrap;
  FFrames[I].Frame.FOverrideGeneration:=FOverrideGeneration;
  if FPendingGpuProducer<>nil then FFrames[I].Frame.FCpuFallback:=FLastCpuFrame
  else FFrames[I].Frame.FCpuFallback:=nil;
  FFrame:=FFrames[I].Frame; FCurrent:=FFrames[I].Keep;
  if FPendingGpuProducer=nil then FLastCpuFrame:=FCurrent;
  Inc(FPublishes);
  FFrame.FRevision:=FPublishes;
  FFrame.ScheduleParameters;
  VisibleChangeHere([vcVisibleGeometry]);
end;

function TCharacterRenderInstance.BeginGpuFrame(const Base:TCharacterRenderFrame;
  const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
  const Model:TMatrix4;const ModelTranslation:TVector3;const ModelRotation:TVector4):TCharacterRenderFrame;
begin
  if(Base=nil)or Base.FCompact or(Producer=nil)or(Input=nil)then
    raise EArgumentException.Create('A GPU frame requires a sealed CPU appearance packet and numeric input');
  Result:=BeginCompactFrame(Base,Producer,Input,Model,ModelTranslation,ModelRotation);
end;

function TCharacterRenderInstance.BeginCompactFrame(const Base:TCharacterRenderFrame;
  const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
  const Model:TMatrix4;const ModelTranslation:TVector3;const ModelRotation:TVector4):TCharacterRenderFrame;
var I,J,K:Integer;L:TInstanceParameterLayout;P:TCharacterRenderFrame;
begin
  L:=Base.ParameterLayout;
  if(L=nil)or(Base.FAsset<>FAsset)then raise EInvalidOperation.Create('Compact frame asset/layout mismatch');
  I:=0;
  while(I<Length(FFrames))and((FFrames[I].Frame.RefCount<>1)or not FFrames[I].Frame.FCompact)do Inc(I);
  if I=Length(FFrames)then begin
    SetLength(FFrames,I+1);
    FFrames[I].Frame:=TCharacterRenderFrame.Create(FAsset,FCaches,True);
    FFrames[I].Keep:=FFrames[I].Frame;
  end;
  P:=FFrames[I].Frame;FPendingCompactSlot:=I;
  { Reused packets must not retain an override from an earlier appearance. }
  if(P.FBase<>Base)or(P.FOverrideGeneration<>FOverrideGeneration)then
    for J:=0 to High(P.FValues)do if not(P.FValues[J] is TCharacterRenderView)then FreeAndNil(P.FValues[J]);
  P.FOverrideGeneration:=FOverrideGeneration;
  P.FResourceRevision:=FResourceRevision;
  if Length(P.FValueActive)>0 then FillChar(P.FValueActive[0],Length(P.FValueActive)*SizeOf(Boolean),0);
  P.FBase:=Base;P.FBaseKeep:=Base;
  P.FGeometryProfile:=FGeometryProfile;
  P.FShapes:=Base.FShapes;
  P.FModelTransform:=Model;P.FModelTranslation:=ModelTranslation;
  P.FModelRotation:=ModelRotation;P.FModelScale:=Vector3(1,1,1);
  P.FInstancedSkin:=False;P.FOrdinarySkin:=False;
  P.FGpuProducer:=Producer;P.FGpuInput:=Input;P.FGpuBootstrapRequested:=False;
  if Producer<>nil then P.FCpuFallback:=Base else P.FCpuFallback:=nil;
  if Producer<>nil then for J:=0 to High(P.FViewIndices)do begin
    K:=P.FViewIndices[J];
    if FFrame<>nil then TCharacterRenderView(P.FValues[K]).InheritHistory(FFrame.ViewAt(K))
    else TCharacterRenderView(P.FValues[K]).InheritHistory(TCharacterRenderView(Base.FValues[K]));
  end;
  SetLength(P.FParameters,L.Stride);
  P.FPatchCount:=0;P.FParametersMaterialized:=False;
  P.FParametersPrepared:=True;P.FParametersValid:=True;
  for J:=0 to High(FOverrides)do begin
    K:=FOverrides[J].Index;
    if P.FValues[K]=nil then P.FValues[K]:=TX3DFieldClass(FOverrides[J].Value.ClassType).CreateUndefined(nil,False,FOverrides[J].Value.X3DName);
    TX3DField(P.FValues[K]).AssignValue(FOverrides[J].Value);
    P.FValueActive[K]:=True;
    K:=L.Find(FAsset.Asset.FSources[K]);
    if K>=0 then begin
      if not L.PackInto(K,P.FValues[FOverrides[J].Index],@P.FParameters[0],Length(P.FParameters))then
        raise EInvalidOperation.Create('Numeric packet override layout mismatch');
      P.MarkParameterPatch(K);
    end;
  end;
  Result:=P;
end;

function TCharacterRenderInstance.PublishLightDirection(Source:TSFVec3f;const LocalDirection:TVector3):Boolean;
var Base,P:TCharacterRenderFrame;Prior:TObject;I:Integer;
begin
  Result:=False;
  if (FFrame=nil) or (Source=nil) or (FFrame.FGpuProducer<>nil) or
     (FFrame.FOverrideGeneration<>FOverrideGeneration) then Exit;
  for I:=0 to High(FOverrides) do
    if FAsset.Asset.FSources[FOverrides[I].Index]=Source then Exit(True);
  Base:=FFrame;
  if Base.FCompact then Base:=Base.FBase;
  if (Base=nil) or (Base.ParameterLayout=nil) then Exit;
  Prior:=FFrame.ResolveValue(Source);
  if (Prior=Source) or not (Prior is TSFVec3f) then Exit;
  if (TSFVec3f(Prior).Value-LocalDirection).LengthSqr>1e-8 then begin
    P:=BeginCompactFrame(Base,nil,nil,Base.FModelTransform,Base.FModelTranslation,Base.FModelRotation);
    P.FModelScale:=Base.FModelScale;
    P.SetVector(Source,Vector4(LocalDirection,0));
    CommitCompactFrame;
  end;
  Result:=True;
end;

procedure TCharacterRenderInstance.CommitGpuFrame;
begin
  CommitCompactFrame;
end;

procedure TCharacterRenderInstance.CommitCompactFrame;
begin
  if FPendingCompactSlot<0 then raise EInvalidOperation.Create('No compact frame to publish');
  FFrame:=FFrames[FPendingCompactSlot].Frame;FCurrent:=FFrames[FPendingCompactSlot].Keep;
  FPendingCompactSlot:=-1;Inc(FPublishes);
  if FFrame.FGpuProducer=nil then FFrame.FRevision:=FFrame.FBase.FRevision
  else FFrame.FRevision:=FPublishes;
  FFrame.FUniformRevision:=NextRenderInstanceUniformRevision;
  VisibleChangeHere([vcVisibleGeometry]);
end;

procedure TCharacterRenderFrame.SetVector(const Source:TObject;const Value:TVector4);
var I,K:Integer;F:TX3DField;L:TInstanceParameterLayout;
begin
  if (FParameterTask<>nil) and FParameterTask.Pending then ParameterLayout;
  I:=FAsset.Asset.SourceIndex(Source);if I<0 then Exit;
  if not(Source is TX3DField)then raise EArgumentException.Create('Numeric packet source is not a field');
  if FValues[I]=nil then FValues[I]:=TX3DFieldClass(Source.ClassType).CreateUndefined(nil,False,TX3DField(Source).X3DName);
  F:=TX3DField(FValues[I]);
  if FCompact then FValueActive[I]:=True;
  if F is TSFFloat then TSFFloat(F).Value:=Value.X
  else if F is TSFVec2f then TSFVec2f(F).Value:=Vector2(Value.X,Value.Y)
  else if F is TSFVec3f then TSFVec3f(F).Value:=Vector3(Value.X,Value.Y,Value.Z)
  else if F is TSFVec4f then TSFVec4f(F).Value:=Value
  else raise EArgumentException.Create('Unsupported numeric packet scalar: '+F.ClassName);
  L:=ParameterLayout;K:=L.Find(Source);
  if(K>=0)and not L.PackInto(K,F,@FParameters[0],Length(FParameters))then
    raise EInvalidOperation.Create('Numeric packet scalar layout mismatch');
  MarkParameterPatch(K);
end;

procedure TCharacterRenderFrame.SetVectors(const Source:TObject;const Values:array of TVector4);
var I,J,K:Integer;F:TX3DField;L:TInstanceParameterLayout;
begin
  if (FParameterTask<>nil) and FParameterTask.Pending then ParameterLayout;
  I:=FAsset.Asset.SourceIndex(Source);if I<0 then Exit;
  if FValues[I]=nil then FValues[I]:=TX3DFieldClass(Source.ClassType).CreateUndefined(nil,False,TX3DField(Source).X3DName);
  F:=TX3DField(FValues[I]);
  if FCompact then FValueActive[I]:=True;
  if F is TMFVec4f then begin
    TMFVec4f(F).Items.Count:=Length(Values);
    for J:=0 to High(Values)do TMFVec4f(F).Items[J]:=Values[J];
  end else if F is TMFVec3f then begin
    TMFVec3f(F).Items.Count:=Length(Values);
    for J:=0 to High(Values)do TMFVec3f(F).Items[J]:=Vector3(Values[J].X,Values[J].Y,Values[J].Z);
  end else raise EArgumentException.Create('Unsupported numeric packet array: '+F.ClassName);
  L:=ParameterLayout;K:=L.Find(Source);
  if(K>=0)and not L.PackInto(K,F,@FParameters[0],Length(FParameters))then
    raise EInvalidOperation.Create('Numeric packet array layout mismatch');
  MarkParameterPatch(K);
end;

procedure TCharacterRenderFrame.SetShapeTransform(const Source:TObject;const Value:TMatrix4);
var I:Integer;
begin
  I:=FAsset.Asset.SourceIndex(Source);if I<0 then Exit;
  if FValues[I]=nil then FValues[I]:=TCharacterShapeValue.Create;
  if not(FValues[I] is TCharacterShapeValue)then raise EArgumentException.Create('Packet transform is not a shape');
  TCharacterShapeValue(FValues[I]).Transform:=Value;
  if FCompact then FValueActive[I]:=True;
end;

function TCharacterRenderFrame.ViewValue(const ViewClass:TCharacterRenderViewClass):TCharacterRenderView;
var I,J:Integer;
begin
  for I:=0 to High(FViewIndices)do begin
    J:=FViewIndices[I];
    if FValues[J].InheritsFrom(ViewClass)then Exit(ViewAt(J));
  end;
  Result:=nil;
end;

procedure TCharacterRenderFrame.SetHeadView(const HeadDelta,HairMatrix:TMatrix4);
var V:TCharacterRenderView;
begin
  V:=ViewValue(TRiderFaceView);if V<>nil then TRiderFaceView(V).State.HeadDelta:=HeadDelta;
  V:=ViewValue(TRiderHairView);if V<>nil then TRiderHairView(V).Matrix:=HairMatrix;
end;

procedure TCharacterRenderInstance.SetGpuPublication(const Producer:ICastleInstanceGpuProducer;const Input:IInterface;
  const BootstrapRequested:Boolean);
begin
  FPendingGpuProducer:=Producer;FPendingGpuInput:=Input;
  FPendingGpuBootstrap:=BootstrapRequested;
end;

function TCharacterRenderInstance.LocalBoundingBox: TBox3D;
begin
  if FFrame=nil then Exit(TBox3D.Empty);
  Result:=FAsset.Asset.Bounds.Transform(FFrame.FModelTransform);
  if Count<>0 then Result.Include(inherited LocalBoundingBox);
end;

procedure TCharacterRenderInstance.PrepareResources(const Options: TPrepareResourcesOptions;
  const Params: TPrepareParams);
begin
  inherited;
  if FAsset<>nil then FAsset.Asset.Scene.PrepareResources(Options,Params);
end;

procedure TCharacterRenderInstance.LocalRender(const Params: TRenderParams);
var I,SelectedCount,FirstShape,PastLastShape: Integer; S: TGLShape; M: TMatrix4;
  Scene: TCastleScene; SavedInstance: ICastleRenderInstance;
  SavedTransform: PTransformation; Model: TTransformation;
  L:TInstanceParameterLayout;Ready,Found:Boolean;
  SelectedTemplate:TCastleInstanceTemplate;
  CollectStamp:TCharacterCpuStamp;
begin
  inherited;
  if not CheckVisible or (FFrame=nil) then Exit;
  if(Params.RenderingCamera.Target in[rtShadowMap,rtVarianceShadowMap])and not CastShadows then Exit;
  if Params.InternalPass=0 then Inc(Params.Statistics.ScenesVisible);
  if (Params.Frustum<>nil) and
    not Params.Frustum^.Box3DCollisionPossibleSimple(LocalBoundingBox) then Exit;
  if Params.InternalPass=0 then Inc(Params.Statistics.ScenesRendered);
  Scene:=FAsset.Asset.Scene;
  BeginCharacterCpu(CollectStamp);
  FFrame.PrepareViews;
  EndCharacterCpu(ccCollectViews,CollectStamp);
  SavedInstance:=Params.InstanceValues; SavedTransform:=Params.Transformation;
  Model:=Params.Transformation^;
  Model.MultiplyMatrix(FFrame.FModelTransform);
  BeginCharacterCpu(CollectStamp);
  L:=FFrame.ParameterLayout;
  EndCharacterCpu(ccCollectParameters,CollectStamp);
  Ready:=(L<>nil)and not L.GpuRejected and not RequireDeformedMeshBuffers and
    (CpuAnimationPoseConsumers=0);Found:=False;
  if(Params.RenderingCamera.Target=rtScreen)and not ResourceWarmupActive then
    FLastCameraDistance:=(Model.Transform.MultPoint(TVector3.Zero)-Params.RenderingCamera.View.Translation).Length;
  Params.InstanceValues:=FCurrent; Params.Transformation:=@Model;
  try
  SelectedCount:=0;
  SetLength(FSelectedTemplateScratch,Length(FFrame.FShapes));
  FirstShape:=0;PastLastShape:=Length(FFrame.FShapes);
  { A program is linked before the renderer's draw-budget check. Slice the
    source roster before collection/batch construction to bound cold links. }
  if ResourceWarmupActive then ResourceWarmupShapeRange(Length(FFrame.FShapes),FirstShape,PastLastShape);
  BeginCharacterCpu(CollectStamp);
  for I:=FirstShape to PastLastShape-1 do begin
    S:=FFrame.FShapes[I];
    if not Scene.InternalInstanceShapeVisible(S,Params) then Continue;
    if(S.State.Skin<>nil)and(S.State.Skin.FdJoints.Count>1)then begin
      Found:=True;
      if(L=nil)or not L.GpuShapeReady(S)then Ready:=False;
    end;
    FSelectedTemplateScratch[SelectedCount]:=S;Inc(SelectedCount);
  end;
  EndCharacterCpu(ccCollectVisibility,CollectStamp);
  BeginCharacterCpu(CollectStamp);
  if SelectedCount>0 then begin
    SelectedTemplate:=nil;
    if not ResourceWarmupActive then
      SelectedTemplate:=FAsset.Asset.SelectTemplate(Slice(FSelectedTemplateScratch,SelectedCount));
    { Warmup singletons are not real camera selections. Filling the 64-entry
      retained template cache with them would disable it for normal draws.
      The ordinary per-shape collector still builds the same instance batch. }
    M:=Model.Transform;
    if SelectedTemplate<>nil then begin
      { FCurrent retains the asset and its template even after actor removal. }
      Scene.InternalCollectInstanceTemplate(SelectedTemplate,Params,M);
    end else
      for I:=0 to SelectedCount-1 do begin
        S:=FSelectedTemplateScratch[I];S.PrepareResources;
        Scene.InternalCollectInstanceShape(S,Params,M);
      end;
  end;
  EndCharacterCpu(ccCollectTemplate,CollectStamp);
  finally
    if(Params.RenderingCamera.Target=rtScreen)and not ResourceWarmupActive then FGpuRenderReady:=Ready and Found;
    Params.Transformation:=SavedTransform; Params.InstanceValues:=SavedInstance;
  end;
end;

initialization
  UseCharacterParameterCache:=GetEnvironmentVariable('REZVIVO_CHARACTER_PARAMETER_CACHE')<>'0';
end.

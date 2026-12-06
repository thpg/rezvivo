unit CharacterGpuController;
{$mode objfpc}{$H+}

{ Detached numerical actor state. The graph is read once, when appearance or
  fit changes. Regular publication never restores or modifies that graph. }
interface
uses Classes,SysUtils,Math,CastleVectors,CastleRenderInstance,CastleInstanceParameters,
  CharacterRender,CharacterGpuLocomotion,RiderTripo,RiderHair,RiderHairPhysics,
  AvatarGait,RiderBodyDeformation,CharacterMotionComputeGL;
type
  TCharacterGpuController=class
  private
    type
      TChannel=(chBreath,chGarment,chDrape,chLimb,chFace,chMouth,chBodyFrame,
        chBodyDynamics,chHairDetail,chHairGuides,chCloth);
      TBinding=record Source:TObject;Channel:TChannel;Initial:TVector4 end;
      TFollow=record Source:TObject;Local:TMatrix4 end;
    var
      FBaseKeep:ICastleRenderInstance;
      FBase:TCharacterRenderFrame;
      FGpu:TCharacterGpuLocomotion;
      FBindings:array of TBinding;
      FFollow:array of TFollow;
      FHair:TRiderHairDetachedController;
      FHairInput:IInterface;
      FMotion:ICharacterMotionState;
      FMotionInput:IInterface;
      FHairRestInverse:TMatrix4;
      FKeyDirection:TObject;
      FHeight:Single;
      FAddon:TRiderAppearanceAddon;
      FHasCloth:Boolean;
      FSetup:ICharacterGpuGaitSetup;
      FBodyFrame:TBodyComputeFrame;
      FHead,FHairMatrix,FModel:TMatrix4;
      FTranslation:TVector3;
      FRotation:TVector4;
  public
    constructor Create(C:TCharacterInstance;Base:TCharacterRenderFrame;Gpu:TCharacterGpuLocomotion;
      State:TCharacterSimulationState;BreathPhase:Double;BreathLoad:Single);
    destructor Destroy;override;
    function CanAdvance(Previous:TCharacterRenderFrame;State:TCharacterSimulationState):Boolean;
    procedure Advance(State:TCharacterSimulationState;Previous:TCharacterRenderFrame;
      Dt,Speed,Facing,Slope,Phase:Single;
      const ParentWorld:TMatrix4);
    procedure Publish(Actor:TCharacterRenderInstance;State:TCharacterSimulationState;
      const ParentWorld:TMatrix4;HasSun:Boolean;const Sun:TVector3);
    procedure Synchronize(State:TCharacterSimulationState;var BreathPhase:Double;var BreathLoad:Single);
  end;
implementation
uses X3DNodes,X3DFields,CastleShapes,CastleSceneInternalShape,TripoRig,RiderFace,
  RiderFabricShader,RiderGarmentState,RiderHairData,RiderMotion,BikeSeatSurface;

function FromTripo(const M:TTripoMat4):TMatrix4;overload;
begin Move(M,Result,SizeOf(Result)) end;
function FromTripo(const V:TTripoVec3):TVector3;overload;
begin Result:=Vector3(V.X,V.Y,V.Z) end;

constructor TCharacterGpuController.Create(C:TCharacterInstance;Base:TCharacterRenderFrame;Gpu:TCharacterGpuLocomotion;
  State:TCharacterSimulationState;BreathPhase:Double;BreathLoad:Single);
var L:TInstanceParameterLayout;I,N:Integer;E:TInstanceParameterEntry;B:TBinding;
  Head,Inverse:TMatrix4;Hair:TRiderHair;Nodes:TFPList;Shapes:TShapeList;S:TShape;V:TObject;
  Profile:TCharacterMotionProfile;Initial:TCharacterMotionState;
begin
  inherited Create;
  if(C=nil)or(Base=nil)or(State=nil)or Base.Compact or(Gpu=nil)or not C.SupportsGpuLocomotion then
    raise EArgumentException.Create('Detached GPU actor needs a complete supported appearance packet');
  FBase:=Base;FBaseKeep:=Base;FGpu:=Gpu;
  FHeight:=C.BodyParameters.HeightCm;
  FAddon:=C.AppearanceAddon;
  Profile:=Default(TCharacterMotionProfile);Initial:=Default(TCharacterMotionState);
  Profile.Composition:=C.BodyParameters.Composition;
  Profile.UseDynamics:=State.Correctives.Body.UseDynamics;
  Profile.DynamicCount:=Length(State.Correctives.Body.DynamicValues);
  Profile.GarmentAdjusted:=State.Fabric.Garment.Adjusted;
  Profile.GarmentEase:=State.Fabric.Garment.Ease;
  Profile.GarmentLengthEase:=State.Fabric.Garment.LengthEase;
  Initial.Dynamics:=State.GaitDynamics;
  Initial.BreathPhase:=BreathPhase;Initial.BreathLoad:=BreathLoad;
  Initial.FabricBlend:=State.Fabric.GarmentBlend;Initial.HemPull:=State.Fabric.HemPull;
  Initial.StartHemPull:=State.Fabric.StartHemPull;Initial.AdjustTime:=State.Fabric.AdjustTime;
  Initial.AdjustActive:=State.Fabric.AdjustActive;
  Initial.SkinTime:=State.Skin.Time;Initial.LimbEffort:=State.Skin.LimbEffort;
  Initial.LimbLast:=State.Skin.LimbLast.Y;
  if FAddon<>nil then begin
    FHasCloth:=FAddon.ExportDetachedMotion(State.Addon,Initial.Cloth);
    if not FHasCloth then raise EInvalidOperation.Create('Wardrobe has no GPU motion state');
  end;
  Profile.ClothEnabled:=FHasCloth;
  FMotion:=CreateMotionState(Profile,Initial);
  { Defines the packed post buffer layout. GPU motion overwrites these rows
    before the body/garment solver. No per-frame CPU dynamics are generated. }
  FBodyFrame.Frame:=State.Correctives.Body.Frame;
  FBodyFrame.Dynamics:=Copy(State.Correctives.Body.DynamicValues);
  C.ExportGpuFollow(Head,FHairRestInverse,Hair,FKeyDirection);
  if not Head.TryInverse(Inverse)then raise EInvalidOperation.Create('Singular head follow basis');
  if Hair<>nil then FHair:=Hair.CreateDetachedController;
  Nodes:=TFPList.Create;
  try
    C.CollectGpuHeadShapes(Nodes);
    Shapes:=C.Scene.Shapes.TraverseList(True,True,False);
    for I:=0 to Shapes.Count-1 do begin
      S:=Shapes[I];
      if S.State.SkinnedAnimatedShape or(Nodes.IndexOf(S.State.ShapeNode)<0)then Continue;
      N:=Length(FFollow);SetLength(FFollow,N+1);FFollow[N].Source:=S;
      FFollow[N].Local:=Inverse*Base.ShapeTransform(S,S.State.Transformation.Transform);
    end;
  finally Nodes.Free end;
  L:=Base.ParameterLayout;
  if L=nil then raise EInvalidOperation.Create('Missing detached actor parameter layout');
  for I:=0 to L.Count-1 do begin
    E:=L.Entries[I];B.Source:=E.Source;B.Initial:=TVector4.Zero;
    if E.Name='riderSurfaceAmount'then begin
      if(C.Garment<>nil)and C.Garment.OwnsBreathField(E.Source)then B.Channel:=chBreath else B.Channel:=chMouth;
    end else if E.Name='rfGarment'then B.Channel:=chGarment
    else if E.Name='rfDrape'then B.Channel:=chDrape
    else if E.Name='rsLimbRelief'then B.Channel:=chLimb
    else if E.Name='rsFace'then B.Channel:=chFace
    else if E.Name='uBodyFrame'then B.Channel:=chBodyFrame
    else if E.Name='uBodyDynamics'then B.Channel:=chBodyDynamics
    else if E.Name='rhDetail'then B.Channel:=chHairDetail
    else if E.Name='rhGuides'then B.Channel:=chHairGuides
    else if E.Name='acMotion'then B.Channel:=chCloth
    else Continue;
    V:=Base.ResolveValue(E.Source);
    if V is TSFVec4f then B.Initial:=TSFVec4f(V).Value
    else if V is TSFVec2f then B.Initial:=Vector4(TSFVec2f(V).Value.X,TSFVec2f(V).Value.Y,0,0);
    N:=Length(FBindings);SetLength(FBindings,N+1);FBindings[N]:=B;
  end;
end;

destructor TCharacterGpuController.Destroy;
begin FHairInput:=nil;FMotionInput:=nil;FMotion:=nil;FHair.Free;FBase:=nil;FBaseKeep:=nil;inherited end;

function TCharacterGpuController.CanAdvance(Previous:TCharacterRenderFrame;State:TCharacterSimulationState):Boolean;
var V:TRiderFaceView;
begin
  Result:=(Previous<>nil)and not State.FileClipPlaying and not State.Face.WasActive;
  if Result and(FHair<>nil)then Result:=FHair.CanSubmitGpu;
  if Result then Result:=MotionGpuCanSubmit(FMotion);
  if not Result then Exit;
  V:=TRiderFaceView(Previous.ViewValue(TRiderFaceView));
  if V<>nil then Result:=(V.State.Visibility=0)and(V.State.TargetVisibility=0);
end;

procedure TCharacterGpuController.Advance(State:TCharacterSimulationState;Previous:TCharacterRenderFrame;
  Dt,Speed,Facing,Slope,Phase:Single;
  const ParentWorld:TMatrix4);
var P:TGaitPrepared;Direction,Effort,Yaw,Radius:Single;
  A:TGaitAxialFrame;HV:TRiderHairView;FV:TRiderFaceView;
  Wind,TorsoA,TorsoB:TVector3;
begin
  Dt:=EnsureRange(Dt,0,0.1);Direction:=1;if Speed<0 then Direction:=-1;
  Speed:=EnsureRange(Abs(Speed),0,8);
  FSetup:=FGpu.PrepareNumericSetup(Speed,Slope);P:=FSetup.PreparedValue;
  State.GaitPhase:=AdvanceGaitPhase(State.GaitPhase,Dt,Direction*Speed,P.Scale,P.RunBlend);
  if Phase>=0 then State.GaitPhase:=Frac(Phase);
  if State.GaitPhase<0 then State.GaitPhase:=State.GaitPhase+1;
  CalculateGaitBodyFrame(P,State.GaitPhase,Speed,P.RunBlend,P.GroundSlope,State.GaitFrame);
  State.GaitFrame.VerticalVelocity:=State.GaitFrame.VerticalVelocity*Direction;
  A:=CalculateGaitAxialFrame(FGpu.AxialProfile,P,State.GaitPhase);FHead:=FromTripo(A.HeadSkin);
  Yaw:=ArcTan2(State.GaitFrame.Forward.X,State.GaitFrame.Forward.Z)-Facing;
  FRotation:=Vector4(0,1,0,-Yaw);
  FTranslation:=RotatePointAroundAxis(FRotation,FromTripo(State.GaitFrame.Offset));
  FModel:=TranslationMatrix(FTranslation)*RotationMatrix(FRotation);
  Effort:=EnsureRange(0.15+Speed*0.18,0.15,1.2);
  FMotionInput:=CreateMotionInput(FMotion,State.GaitFrame,Dt,Speed,Effort);
  State.AppearanceEffort:=Effort;State.AppearancePhase:=State.GaitPhase;
  State.Skin.DetailActive:=False;
  FV:=TRiderFaceView(Previous.ViewValue(TRiderFaceView));
  if FV<>nil then State.Face.View:=FV.State;
  State.Face.View.HeadDelta:=FHead;
  FHairMatrix:=TMatrix4.Identity;
  if FHair<>nil then begin
    HV:=TRiderHairView(Previous.ViewValue(TRiderHairView));
    if HV<>nil then State.Hair.View:=HV.State;
    FHairMatrix:=FHair.RootMatrix(FHead*FHairRestInverse);
    Wind:=RiderWindWorld;
    if Assigned(RiderWindSampler)then Wind:=RiderWindSampler((ParentWorld*FModel*FHairMatrix).MultPoint(Vector3(0,0.04,-0.02)));
    TorsoA:=FromTripo(A.Chest);TorsoB:=FromTripo(A.Waist);Radius:=-1;
    if(State.HairStyle in[rhsLongBraid,rhsDoubleBraids,rhsDreadlocks])and A.HasChest and A.HasWaist then begin
      TorsoA:=FModel.MultPoint(TorsoA);TorsoB:=FModel.MultPoint(TorsoB);Radius:=0.19*FHeight/180;
    end;
    FHairInput:=FHair.CreateGpuInput(FModel,FHairMatrix,ParentWorld,Wind,Dt,Speed,
      State.Hair.View.ScreenPixels,State.Hair.View.Lod,TorsoA,TorsoB,Radius);
    State.Hair.Detail:=FHair.Detail;
  end;
end;

procedure TCharacterGpuController.Publish(Actor:TCharacterRenderInstance;State:TCharacterSimulationState;
  const ParentWorld:TMatrix4;HasSun:Boolean;const Sun:TVector3);
var Input:IInterface;Frame:TCharacterRenderFrame;I:Integer;B:TBinding;V:TVector4;Inverse:TMatrix4;Ray:TVector3;
begin
  Input:=FGpu.Input(FSetup,State.GaitPhase,FBodyFrame,State.Correctives.FaceValue,FHairInput,FMotionInput);
  Frame:=Actor.BeginGpuFrame(FBase,FGpu.Producer,Input,FModel,FTranslation,FRotation);
  Frame.SetHeadView(FHead,FHairMatrix);
  for I:=0 to High(FFollow)do Frame.SetShapeTransform(FFollow[I].Source,FHead*FFollow[I].Local);
  for I:=0 to High(FBindings)do begin
    B:=FBindings[I];V:=TVector4.Zero;
    case B.Channel of
      chBreath,chGarment,chDrape,chLimb,chBodyFrame,chBodyDynamics,chCloth:Continue;
      chFace,chMouth:;
      chHairDetail:if FHair<>nil then V.X:=FHair.Detail;
      chHairGuides:Continue; { Written directly by the GPU history solver. }
    end;
    Frame.SetVector(B.Source,V);
  end;
  if HasSun and(FKeyDirection<>nil)and(ParentWorld*FModel).TryInverse(Inverse)then begin
    Ray:=Inverse.MultDirection(Sun);
    if Ray.LengthSqr>1e-12 then begin Ray:=Ray.Normalize;Frame.SetVector(FKeyDirection,Vector4(Ray.X,Ray.Y,Ray.Z,0)) end;
  end;
  Actor.CommitGpuFrame;
end;

procedure TCharacterGpuController.Synchronize(State:TCharacterSimulationState;var BreathPhase:Double;var BreathLoad:Single);
var Numeric:TCharacterMotionState;
begin
  if FMotion<>nil then begin
    SyncMotionState(FMotion,Numeric);
    State.GaitDynamics:=Numeric.Dynamics;
    BreathPhase:=Numeric.BreathPhase;BreathLoad:=Numeric.BreathLoad;
    State.AppearanceBreathPhase:=BreathPhase;State.AppearanceBreathLoad:=BreathLoad;
    State.Fabric.GarmentBlend:=Numeric.FabricBlend;State.Fabric.HemPull:=Numeric.HemPull;
    State.Fabric.StartHemPull:=Numeric.StartHemPull;State.Fabric.AdjustTime:=Numeric.AdjustTime;
    State.Fabric.AdjustActive:=Numeric.AdjustActive;
    State.Fabric.LastGarment:=Vector4(GarmentSmooth(Numeric.FabricBlend),Numeric.HemPull,
      State.Fabric.Garment.Ease,State.Fabric.Garment.LengthEase);
    State.Skin.Time:=Numeric.SkinTime;State.Skin.LimbEffort:=Numeric.LimbEffort;
    State.Skin.LimbLast.Y:=Numeric.LimbLast;
    if FHasCloth then FAddon.ImportDetachedMotion(State.Addon,Numeric.Cloth);
  end;
  if FHair<>nil then FHair.SyncState(State.Hair);
end;
end.

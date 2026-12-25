unit RiderFace;
{$mode objfpc}{$H+}
interface
uses Classes, X3DNodes,X3DFields,CastleVectors,CastleScene,CastleTransform,TripoRig,fpjson,
  CastleRenderInstance,CharacterRenderView;
const
  RiderFaceJointCount=15;
  RiderFaceNames:array[0..RiderFaceJointCount-1]of String=(
    'Face_Jaw','Face_LipUpper','Face_LipLower','Face_CornerL','Face_CornerR',
    'Face_CheekL','Face_CheekR','Face_BrowL','Face_BrowR',
    'Face_UpperLidL','Face_LowerLidL','Face_UpperLidR','Face_LowerLidR','Face_EyeL','Face_EyeR');
type
  TRiderFaceViewState=record
    HeadDelta:TMatrix4;
    Visibility,TargetVisibility,Distance,Facing,Pixels:Single;
    LastSeen:QWord;
  end;
  TRiderFaceView=class(TCharacterRenderView)
    State:TRiderFaceViewState;
    procedure CapturePose(Source:TObject);override;
    procedure InheritHistory(Previous:TCharacterRenderView);override;
    procedure ApplyFeedback(Source:TObject);override;
  end;
  TRiderFaceReplay=record
    Valid,Manual:Boolean;
    Visibility:Single;
    Requested:TVector3;
    RequestedGaze:TVector2;
    RequestedConvergence:Single;
  end;
  TFaceSimulationState = record
    View:TRiderFaceViewState;
    OverrideExpression,WasActive,Suspended,Gpu:Boolean;
    CyclingSeed:Cardinal;
    RelaxLips:Single;
    Requested,Controls,EyeControls:TVector3;
    RequestedGaze:TVector2;
    RequestedConvergence,Convergence:Single;
    Revision:QWord;
    Matrices:array[0..RiderFaceJointCount-1]of TMatrix4;
    MatrixCount:Integer;
  end;

  TRiderFace=class
  private
    FScene:TCastleScene;
    FPreviousFilter:TRenderShapeFilter;
    FRig:TTripoRig;
    FNodes:array[0..RiderFaceJointCount-1]of TTransformNode;
    FRestT:array[0..RiderFaceJointCount-1]of TVector3;
    FRestR:array[0..RiderFaceJointCount-1]of TVector4;
    FParentInv:array[0..RiderFaceJointCount-1]of TMatrix4;
    FFirst,FCount:Integer;
    FScale,FVisibility,FTargetVisibility,FDistance,FFacing,FPixels:Single;
    FRestPivot:array[0..RiderFaceJointCount-1]of TTripoVec3;
    FHeadDelta:TMatrix4;
    FValid,FGpu,FOverride,FWasActive,FSuspended:Boolean;
    FCyclingSeed:Cardinal;
    FRelaxLips:Single;
    FRequested,FControls,FEyeControls:TVector3;
    FRequestedGaze:TVector2;
    FRequestedConvergence,FConvergence:Single;
    FMatrices:TMatrix4List;
    FPalette:TMFMatrix4f;
    FActive:TSFFloat;
    FEvaluations,FUploads:QWord;
    FRevision:QWord;
    FHeadShape:TAbstractShapeNode;
    FLastSeen:QWord;
    function FilterShape(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
    function FilterShapeCore(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
    function CaptureView:TRiderFaceViewState;
    procedure RestoreView(const S:TRiderFaceViewState);
    procedure ResetNodes;
    procedure Evaluate;
    procedure SetGpu(Value:Boolean);
  public
    procedure CaptureSimulation(var State:TFaceSimulationState);
    procedure RestoreSimulation(const State:TFaceSimulationState);
    constructor Create(Scene:TCastleScene;Rig:TTripoRig;Height:Single;const JointNodes:array of TTransformNode);
    destructor Destroy;override;
    procedure Update(Dt,Effort:Single;BreathPhase:Double;BreathLoad:Single;FaceTime:Double=0;
      OnFoot:Boolean=False; Drink:Single=0; Glance:Single=0);
    procedure Follow(const HeadDelta:TMatrix4);
    procedure AttachGpu(Effect:TEffectNode);
    procedure DetachGpu;
    function ShaderSource:String;
    function PreparedDelta(Joint:Integer):TMatrix4;
    procedure SetExpression(Manual:Boolean;Jaw,Smile,Strain:Single;GazeYaw:Single=0;GazePitch:Single=0;Convergence:Single=0);
    function CaptureReplay:TRiderFaceReplay;
    procedure RestoreReplay(const Saved:TRiderFaceReplay);
    procedure DebugJson(Result:TJSONObject);
    function RecentlyRenderedFar(const MinDistance:Single):Boolean;
    function NeedsNativeFacialPose:Boolean;
    property Valid:Boolean read FValid;
    property Visibility:Single read FVisibility;
    property Revision:QWord read FRevision;
    property Gpu:Boolean read FGpu write SetGpu;
    property Suspended:Boolean read FSuspended write FSuspended;
    property CyclingSeed:Cardinal read FCyclingSeed write FCyclingSeed;
    property RelaxLips:Single read FRelaxLips;
    property Controls:TVector3 read FControls;
    property EyeControls:TVector3 read FEyeControls;
    function GeometricEyes:Boolean;
  end;
function RiderFaceVisibility(Distance,Facing,Pixels:Single):Single;
function RiderFaceStrain(Effort:Single):Single;
function RiderFaceBlink(Time:Double):Single;
implementation
uses Math,SysUtils,CastleRenderOptions,CastleRenderContext,CastleQuaternions,RiderCyclingExpression;
function TRiderFace.NeedsNativeFacialPose:Boolean;
begin
  { The far compute gait currently owns neutral facial joints. Preserve the
    exact CPU facial pose throughout its visibility fade and reactivation. }
  Result:=FValid and ((FVisibility>0)or(FTargetVisibility>0)or FWasActive);
end;
function TRiderFace.RecentlyRenderedFar(const MinDistance:Single):Boolean;
begin
  { Uses the existing head draw sample, independent of face orientation/LOD. }
  Result:=(FLastSeen<>0) and (GetTickCount64-FLastSeen<300) and (FDistance>=MinDistance);
end;
function Ramp(A,B,X:Single):Single;
begin Result:=EnsureRange((X-A)/(B-A),0,1);Result:=Result*Result*(3-2*Result) end;
function RiderFaceBlink(Time:Double):Single;
const
  { Uneven intervals, including a light second blink. Keeping the clock
    absolute lets the same glance survive a seek, LOD change or replay. }
  Centre:array[0..6] of Single=(1.85,5.08,9.94,10.32,14.61,18.16,23.04);
  Amplitude:array[0..6] of Single=(1,0.96,1,0.71,1,0.95,1);
var T,D:Double;I:Integer;
begin
  T:=Time-26.8*Floor(Time/26.8);
  for I:=Low(Centre) to High(Centre) do begin
    D:=T-Centre[I];
    if D< -0.084 then Break;
    if D<0.152 then begin
      { Fast downstroke, a short hold and a slower release. }
      if D<0 then Result:=Ramp(-0.084,-0.006,D)
      else Result:=1-Ramp(0.010,0.152,D);
      Exit(Result*Amplitude[I]);
    end;
  end;
  Result:=0;
end;

function FocusOffset(Time:Double):TVector2;
const
  { Changes of fixation in radians. A gaze can settle for several
    strides without locking the iris to the exact centre of the eye. }
  Horizontal:array[0..11] of Single=(0,-0.013,0.007,0.017,-0.005,0.006,
    0.024,0.008,-0.018,-0.022,0.007,-0.004);
  Vertical:array[0..11] of Single=(0,0.003,0.009,-0.002,0,0.006,
    -0.004,-0.002,0.006,0.010,-0.004,0.002);
  Hold:array[0..11] of Single=(0.33,0.08,0.51,0.12,0.24,0.07,
    0.39,0.15,0.06,0.22,0.45,0.10);
var K,N:Integer;S,T:Single;
begin
  T:=Time-8.16*Floor(Time/8.16);
  K:=Min(High(Horizontal),Trunc(T/0.68));
  N:=(K+1) mod Length(Horizontal);
  S:=Ramp(0.68*K+Hold[K],0.68*K+Hold[K]+0.081,T);
  Result:=Vector2(Horizontal[K]+(Horizontal[N]-Horizontal[K])*S,
    Vertical[K]+(Vertical[N]-Vertical[K])*S);
end;
function TRiderFace.GeometricEyes:Boolean;
begin Result:=FValid and(FCount=RiderFaceJointCount) end;
function RiderFaceVisibility(Distance,Facing,Pixels:Single):Single;
begin Result:=(1-Ramp(7,16,Distance))*Ramp(-0.40,-0.05,Facing)*Ramp(18,55,Pixels) end;
function RiderFaceStrain(Effort:Single):Single;
begin
  { Effort is relative to FTP. Make threshold work
    readable at FTP, while recovery and easy spinning stay relaxed. }
  Result:=Ramp(0.55,1.50,Effort);
end;
constructor TRiderFace.Create(Scene:TCastleScene;Rig:TTripoRig;Height:Single;const JointNodes:array of TTransformNode);
var I,C,R,J,Idx:Integer;B:TTripoMat4;
begin
  inherited Create;FScene:=Scene;FRig:=Rig;FScale:=Height/1.8;FHeadDelta:=TMatrix4.Identity;
  FCount:=9;if Rig.JointIndexByName(RiderFaceNames[9])>=0 then FCount:=RiderFaceJointCount;
  FMatrices:=TMatrix4List.Create;for I:=0 to FCount-1 do FMatrices.Add(TMatrix4.Identity);
  FFirst:=Rig.JointIndexByName(RiderFaceNames[0]);FValid:=FFirst>=0;
  for I:=0 to FCount-1 do begin
    if Rig.JointIndexByName(RiderFaceNames[I])<>FFirst+I then FValid:=False;
    Idx:=Rig.JointIndexByName(RiderFaceNames[I]);
    if(Idx>=0)and(Idx<Length(JointNodes))and(JointNodes[Idx]<>nil)then begin
      FNodes[I]:=JointNodes[Idx];FRestT[I]:=FNodes[I].Translation;FRestR[I]:=FNodes[I].Rotation;
    end else FValid:=False;
    if Rig.JointIndexByName(RiderFaceNames[I])>=0 then begin
      J:=Rig.JointParent[Rig.JointIndexByName(RiderFaceNames[I])];
      FParentInv[I]:=TMatrix4.Identity;
      if J>=0 then for C:=0 to 3 do for R:=0 to 3 do FParentInv[I].Data[C,R]:=Rig.NativeInvBind[J][C*4+R];
    end;
  end;
  if FValid then begin
    for I:=0 to FCount-1 do begin
      B:=Mat4Inverse(Rig.NativeInvBind[FFirst+I]);FRestPivot[I]:=V3(B[12],B[13],B[14]);
    end;
    FPreviousFilter:=Scene.OnRenderShapeFilter;Scene.OnRenderShapeFilter:=@FilterShape;
  end;
end;
destructor TRiderFace.Destroy;
begin
  if(FScene<>nil)and(TMethod(FScene.OnRenderShapeFilter).Data=Pointer(Self))then
    FScene.OnRenderShapeFilter:=FPreviousFilter;
  FMatrices.Free;inherited;
end;
function TRiderFace.CaptureView:TRiderFaceViewState;
begin
  Result.HeadDelta:=FHeadDelta;Result.Visibility:=FVisibility;
  Result.TargetVisibility:=FTargetVisibility;Result.Distance:=FDistance;
  Result.Facing:=FFacing;Result.Pixels:=FPixels;Result.LastSeen:=FLastSeen;
end;
procedure TRiderFace.RestoreView(const S:TRiderFaceViewState);
begin
  FHeadDelta:=S.HeadDelta;FVisibility:=S.Visibility;
  FTargetVisibility:=S.TargetVisibility;FDistance:=S.Distance;
  FFacing:=S.Facing;FPixels:=S.Pixels;FLastSeen:=S.LastSeen;
end;
procedure TRiderFaceView.CapturePose(Source:TObject);
begin
  State.HeadDelta:=TRiderFace(Source).FHeadDelta;
  State.Visibility:=TRiderFace(Source).FVisibility;
end;
procedure TRiderFaceView.InheritHistory(Previous:TCharacterRenderView);
begin State:=TRiderFaceView(Previous).State end;
procedure TRiderFaceView.ApplyFeedback(Source:TObject);
begin TRiderFace(Source).RestoreView(State) end;
function TRiderFace.FilterShape(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
var V:TObject;Saved:TRiderFaceViewState;
begin
  if Assigned(FPreviousFilter) and not FPreviousFilter(Shape,Params) then Exit(False);
  if not FValid or (Params.RenderingCamera.Target in [rtShadowMap,rtVarianceShadowMap]) then Exit(True);
  if (Shape<>FHeadShape) and (Pos('Face_OralCavity',Shape.X3DName)<>1) and
     ((FHeadShape<>nil) or (Pos('Head_Neck',Shape.X3DName)=0)) then Exit(True);
  V:=ResolveInstanceValue(Params.InstanceValues,Self);
  if V=Self then Exit(FilterShapeCore(Shape,Params));
  if not(V is TRiderFaceView)then raise EInvalidOperation.Create('Invalid character face view');
  Saved:=CaptureView;RestoreView(TRiderFaceView(V).State);
  try Result:=FilterShapeCore(Shape,Params);
  finally TRiderFaceView(V).State:=CaptureView;RestoreView(Saved) end;
end;
function TRiderFace.FilterShapeCore(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
var M:TMatrix4;P,F:TVector3;Clip:TVector4;
begin
  Result:=True;
  if Pos('Face_OralCavity',Shape.X3DName)=1 then Exit(FVisibility>0);
  if FHeadShape=nil then begin
    if Pos('Head_Neck',Shape.X3DName)=0 then Exit;FHeadShape:=Shape;
  end;
  if Shape<>FHeadShape then Exit;
  M:=Params.RenderingCamera.Matrix*Params.Transformation^.Transform*FHeadDelta;
  P:=M.MultPoint(Vector3(0,1.65*FScale,0.045*FScale));FDistance:=P.Length;
  F:=M.MultDirection(Vector3(0,0,1)).Normalize;
  FFacing:=TVector3.DotProduct(F,-P.Normalize);
  Clip:=Params.RenderingCamera.Projection*Vector4(P.X,P.Y,P.Z,1);
  FPixels:=0.19*FScale*0.5*Abs(Params.RenderingCamera.Projection.Data[1,1])*
    RenderContext.Viewport.Height/Max(Abs(Clip.W),0.1);
  FTargetVisibility:=RiderFaceVisibility(FDistance,FFacing,FPixels);
  if(Clip.W<=0)or(Abs(Clip.X)>Clip.W*1.15)or(Abs(Clip.Y)>Clip.W*1.15)then FTargetVisibility:=0;
  FLastSeen:=GetTickCount64;
end;
procedure TRiderFace.Follow(const HeadDelta:TMatrix4);
begin FHeadDelta:=HeadDelta end;
procedure TRiderFace.ResetNodes;
var I:Integer;
begin
  if not FValid then Exit;
  for I:=0 to FCount-1 do begin
    FNodes[I].Translation:=FRestT[I];FNodes[I].Rotation:=FRestR[I];
  end;
end;
procedure TRiderFace.SetGpu(Value:Boolean);
begin
  if FGpu=Value then Exit;FGpu:=Value;ResetNodes;
  if FValid then Evaluate;
end;
procedure TRiderFace.AttachGpu(Effect:TEffectNode);
begin
  DetachGpu;if not FValid then Exit;
  FPalette:=TMFMatrix4f.Create(Effect,True,'uRiderFaceDelta',[]);FPalette.Items.Assign(FMatrices);
  Effect.AddCustomField(FPalette);
  FActive:=TSFFloat.Create(Effect,True,'uRiderFaceActive',Ord(FVisibility>0));Effect.AddCustomField(FActive);
end;
procedure TRiderFace.DetachGpu;
begin FPalette:=nil;FActive:=nil end;
function TRiderFace.PreparedDelta(Joint:Integer):TMatrix4;
begin
  if not FValid or(FVisibility<=0)or(Joint<FFirst)or(Joint>=FFirst+FCount)then
    Result:=TMatrix4.Identity
  else Result:=FMatrices[Joint-FFirst];
end;
function TRiderFace.ShaderSource:String;
begin
  if not FValid then Exit('mat4 riderFaceDelta(int j){return mat4(1.0);}'+#10);
  Result:='uniform mat4 uRiderFaceDelta['+IntToStr(FCount)+'];uniform float uRiderFaceActive;'+#10+
    'mat4 riderFaceDelta(int j){if(uRiderFaceActive<0.5 || j<'+IntToStr(FFirst)+
    ' || j>='+IntToStr(FFirst+FCount)+')return mat4(1.0);return uRiderFaceDelta[j-'+IntToStr(FFirst)+'];}'+#10;
end;
procedure TRiderFace.Evaluate;
var I,C,R:Integer;Shift:array[0..RiderFaceJointCount-1]of TVector3;
  A,BrowAngle,LidAngle,Smile,Strain,Sign,Yaw,Cheer:Single;Jaw,D,Turn:TTripoMat4;Pivot:TTripoVec3;M:TMatrix4;Q,Rotation:TQuaternion;
begin
  Inc(FRevision);
  if not FValid then Exit;
  Inc(FEvaluations);A:=DegToRad(16)*FControls.X;Smile:=FControls.Y;Strain:=FControls.Z;
  for I:=0 to RiderFaceJointCount-1 do Shift[I]:=TVector3.Zero;
  { Opening the jaw lifts the upper lip during a cheer. A relaxed
    smile at cruising power should still keep both lips together.
    Let the commissures relax as the jaw opens. This preserves a soft
    upper arch instead of turning a shout into an exaggerated V. }
  Cheer:=EnsureRange((FControls.X-0.058)/0.28,0.0,1.0);
  Cheer:=Cheer*Cheer*(3-2*Cheer);
  Shift[1]:=Vector3(0,(-0.00022+0.0105*Cheer)*Smile-0.0010*Strain,0.0002*Smile-0.0008*Strain)*FScale;
  Shift[2]:=Vector3(0,(0.0010-0.0040*Cheer)*Smile+0.0020*Strain,0.0008*Smile-0.0008*Strain)*FScale;
  for I:=0 to 1 do begin
    Sign:=1-2*I;
    Shift[3+I]:=Vector3(Sign*(0.0071*Smile+0.0005*Strain),(0.0053-0.0012*Cheer)*Smile-0.0060*Strain,-0.0015*Smile-0.0012*Strain)*FScale;
    Shift[5+I]:=Vector3(Sign*(0.001*Smile-0.0008*Strain),0.0052*Smile+0.0035*Strain,0.0022*Smile+0.0015*Strain)*FScale;
    Shift[7+I]:=Vector3(-Sign*0.0025*Strain,0.0019*Smile-0.0060*Strain,0.0010*Strain)*FScale;
  end;
  Pivot:=FRestPivot[0];
  Jaw:=Mat4FromQuat(TripoRig.QuatFromAxisAngle(1,0,0,A));
  D:=Mat4Identity;D[12]:=-Pivot.X;D[13]:=-Pivot.Y;D[14]:=-Pivot.Z;
  Jaw:=Mat4Mul(Jaw,D);Jaw[12]:=Jaw[12]+Pivot.X;Jaw[13]:=Jaw[13]+Pivot.Y;Jaw[14]:=Jaw[14]+Pivot.Z;
  for I:=0 to FCount-1 do begin
    D:=Mat4Identity;D[12]:=Shift[I].X;D[13]:=Shift[I].Y;D[14]:=Shift[I].Z;
    if I in [0,2]then D:=Mat4Mul(Jaw,D);
    BrowAngle:=0;LidAngle:=0;Rotation:=CastleQuaternions.QuatFromAxisAngle(Vector3(1,0,0),0,True);
    if I in [7,8]then begin
      { Corrugation lowers the inner brow more than the outer end. The
        mirrored rotations use the same bind-space pivots in CPU and GPU. }
      BrowAngle:=DegToRad(12*Strain-6*Smile)*(15-2*I);Pivot:=FRestPivot[I];
      Turn:=Mat4FromQuat(TripoRig.QuatFromAxisAngle(0,0,1,BrowAngle));
      Turn[12]:=Pivot.X-(Turn[0]*Pivot.X+Turn[4]*Pivot.Y+Turn[8]*Pivot.Z);
      Turn[13]:=Pivot.Y-(Turn[1]*Pivot.X+Turn[5]*Pivot.Y+Turn[9]*Pivot.Z);
      Turn[14]:=Pivot.Z-(Turn[2]*Pivot.X+Turn[6]*Pivot.Y+Turn[10]*Pivot.Z);
      D:=Mat4Mul(D,Turn);
    end;
    if I in [9..14]then begin
      if I in [9,11]then LidAngle:=DegToRad(37)*(FEyeControls.X+
        (1-FEyeControls.X)*(Strain*0.265-(0.061*FVisibility+Smile*0.036)*(1-Strain)));
      { A small lower-lid rise follows the cheek. The lid still reaches
        exactly the same endpoint at full closure. }
      if I in [10,12]then LidAngle:=-DegToRad(12)*(FEyeControls.X+
        (1-FEyeControls.X)*(Strain*0.60+Smile*(1-Strain)*0.156));
      if I<13 then begin
        Turn:=Mat4FromQuat(TripoRig.QuatFromAxisAngle(1,0,0,LidAngle));
        Rotation:=CastleQuaternions.QuatFromAxisAngle(Vector3(1,0,0),LidAngle,True);
      end else begin
        Yaw:=FEyeControls.Y;
        if I=13 then Yaw:=Yaw-FConvergence else Yaw:=Yaw+FConvergence;
        Turn:=Mat4Mul(Mat4FromQuat(TripoRig.QuatFromAxisAngle(0,1,0,Yaw)),
          Mat4FromQuat(TripoRig.QuatFromAxisAngle(1,0,0,FEyeControls.Z)));
        Rotation:=CastleQuaternions.QuatFromAxisAngle(Vector3(0,1,0),Yaw,True)*
          CastleQuaternions.QuatFromAxisAngle(Vector3(1,0,0),FEyeControls.Z,True);
      end;
      Pivot:=FRestPivot[I];
      Turn[12]:=Pivot.X-(Turn[0]*Pivot.X+Turn[4]*Pivot.Y+Turn[8]*Pivot.Z);
      Turn[13]:=Pivot.Y-(Turn[1]*Pivot.X+Turn[5]*Pivot.Y+Turn[9]*Pivot.Z);
      Turn[14]:=Pivot.Z-(Turn[2]*Pivot.X+Turn[6]*Pivot.Y+Turn[10]*Pivot.Z);
      D:=Mat4Mul(D,Turn);
    end;
    for C:=0 to 3 do for R:=0 to 3 do M.Data[C,R]:=D[C*4+R];FMatrices[I]:=M;
    if not FGpu then begin
      Q:=CastleQuaternions.QuatFromAxisAngle(FRestR[I]);
      FNodes[I].Translation:=FRestT[I]+FParentInv[I].MultDirection(Shift[I]);
      if I=0 then Q:=Q*CastleQuaternions.QuatFromAxisAngle(Vector3(1,0,0),A,True);
      if I in [7,8]then Q:=Q*CastleQuaternions.QuatFromAxisAngle(Vector3(0,0,1),BrowAngle,True);
      if I in [9..14]then Q:=Q*Rotation;
      FNodes[I].Rotation:=Q.ToAxisAngle;
    end;
  end;
  if FGpu and(FPalette<>nil)then begin FPalette.Send(FMatrices);Inc(FUploads) end;
end;
procedure TRiderFace.Update(Dt,Effort:Single;BreathPhase:Double;BreathLoad:Single;FaceTime:Double;
  OnFoot:Boolean; Drink,Glance:Single);
var Target,EyeTarget:TVector3;Jaw,Load,Strain,Step,Convergence,PreviousRelax:Single;Active,Reactivated:Boolean;
  Ride:TCyclingExpression;Fixation:TVector2;
begin
  if not FValid or FSuspended then Exit;
  if (FLastSeen<>0)and(GetTickCount64-FLastSeen>300)then FTargetVisibility:=0;
  if(FTargetVisibility=0)and(FVisibility=0)and not FWasActive then Exit;
  Step:=1-Exp(-Max(Dt,0)/0.12);if Dt=0 then Step:=1;
  FVisibility:=FVisibility+(FTargetVisibility-FVisibility)*Step;
  if FVisibility<0.001 then FVisibility:=0;
  Active:=FVisibility>0;
  Reactivated:=Active and not FWasActive;
  if not Active and not FWasActive then Exit;
  if FActive<>nil then if Active<>FWasActive then FActive.Send(Ord(Active));
  FWasActive:=Active;
  PreviousRelax:=FRelaxLips; FRelaxLips:=0;
  if not Active then begin Inc(FRevision);FControls:=TVector3.Zero;FEyeControls:=TVector3.Zero;FConvergence:=0;ResetNodes;Exit end;
  if FOverride then Target:=FRequested
  else begin
    Load:=EnsureRange((BreathLoad-0.20)/1.15,0,1);
    Jaw:=Load*(0.25+0.23*(0.5+0.5*Sin(BreathPhase*2*Pi)));
    if OnFoot then Target:=Vector3(Jaw,0,RiderFaceStrain(Effort))
    else begin
      { Power falls faster than ventilation after a sprint. Keep the
        exhale until the existing breathing envelope has recovered.
        Both inputs are in FTP units and already part of each replay. }
      Strain:=RiderFaceStrain(Max(Effort,BreathLoad));
      Ride:=SampleCyclingExpression(FCyclingSeed,FaceTime,Jaw,Strain);
      Target:=Vector3(Ride.Jaw,Ride.Smile,Ride.Strain);
      FRelaxLips:=Ride.RelaxLips*FVisibility;
      FaceTime:=Ride.EyeTime;
    end;
  end;
  { Expressions follow the existing smoothed breathing/load, visibility alone
    fades at the camera boundary. No independent clock that breaks rewind. }
  { A manually reconstructed sprint has the same lip support as an
    automatic one. This never changes a spectator's expression. }
  if FOverride and not OnFoot then
    FRelaxLips:=FVisibility*Ramp(0.15,0.37,Target.Z)*(1-Ramp(0.30,0.53,Target.Y));
  if Drink>0 then begin
    { Release the breathing expression while the nozzle is between the
      lips. Preserve the ordinary blink and the smoothed visibility. }
    Target.X:=Target.X+(0.31-Target.X)*Drink;
    Target.Y:=Target.Y*(1-Drink);
    Target.Z:=Target.Z*(1-Drink*0.8);
    FRelaxLips:=FRelaxLips*(1-Drink);
  end;
  Target:=Target*FVisibility;
  EyeTarget:=TVector3.Zero;Convergence:=0;
  if GeometricEyes then begin
    Fixation:=Vector2(0,0);
    if not FOverride or (OnFoot and (FRequestedConvergence<0.01)) then
      Fixation:=FocusOffset(FaceTime);
    EyeTarget:=Vector3(RiderFaceBlink(FaceTime),
      FRequestedGaze.X+Fixation.X+0.011*Sin(FaceTime*0.31)*Sin(FaceTime*0.73),
      FRequestedGaze.Y+Fixation.Y+0.005*Sin(FaceTime*0.43));
    { The upper lid follows a downward gaze. Preserve a full blink and
      keep an eye looking straight ahead entirely open. }
    EyeTarget.X:=EyeTarget.X+(1-EyeTarget.X)*Max(0,FRequestedGaze.Y)*0.70;
    if Glance>0 then begin
      EyeTarget.Y:=EyeTarget.Y-0.048*Glance;
      EyeTarget.Z:=EyeTarget.Z+0.155*Glance;
      EyeTarget.X:=EyeTarget.X+(1-EyeTarget.X)*0.12*Glance;
    end;
    EyeTarget:=EyeTarget*FVisibility;Convergence:=FRequestedConvergence*FVisibility;
  end;
  if not Reactivated and (PreviousRelax=FRelaxLips) and (Convergence=FConvergence) and((Target-FControls).LengthSqr<1e-12)and((EyeTarget-FEyeControls).LengthSqr<1e-12)then begin
    { CPU body posing resets joint nodes each frame. Reapply a held facial
      expression there; the GPU palette can remain unchanged. }
    if not FGpu then Evaluate;
    Exit;
  end;
  FControls:=Target;FEyeControls:=EyeTarget;FConvergence:=Convergence;Evaluate;
end;
procedure TRiderFace.SetExpression(Manual:Boolean;Jaw,Smile,Strain:Single;GazeYaw:Single;GazePitch:Single;Convergence:Single);
begin
  FOverride:=Manual;FRequested:=Vector3(EnsureRange(Jaw,0,1),EnsureRange(Smile,0,1),EnsureRange(Strain,0,1));
  FRequestedConvergence:=EnsureRange(Convergence,0,0.14);
  FRequestedGaze:=Vector2(EnsureRange(GazeYaw,-0.33,0.33),EnsureRange(GazePitch,-0.22,0.32));
end;
function TRiderFace.CaptureReplay:TRiderFaceReplay;
begin
  Result.Valid:=FValid;Result.Manual:=FOverride;Result.Visibility:=FVisibility;Result.Requested:=FRequested;Result.RequestedGaze:=FRequestedGaze;
  Result.RequestedConvergence:=FRequestedConvergence;
end;
procedure TRiderFace.RestoreReplay(const Saved:TRiderFaceReplay);
begin
  if not Saved.Valid then Exit;
  FOverride:=Saved.Manual;FRequested:=Saved.Requested;FRequestedGaze:=Saved.RequestedGaze;
  FRequestedConvergence:=Saved.RequestedConvergence;
  FVisibility:=Saved.Visibility;FTargetVisibility:=Saved.Visibility;FLastSeen:=GetTickCount64;
end;
procedure TRiderFace.DebugJson(Result:TJSONObject);
var Q:TQuaternion;
begin
  Result.Add('valid',FValid);Result.Add('gpu',FGpu);Result.Add('visibility',FVisibility);
  Result.Add('target_visibility',FTargetVisibility);Result.Add('distance_m',FDistance);
  Result.Add('facing',FFacing);Result.Add('pixels',FPixels);Result.Add('evaluations',Int64(FEvaluations));
  Result.Add('uploads',Int64(FUploads));Result.Add('jaw',FControls.X);Result.Add('smile',FControls.Y);
  Result.Add('strain',FControls.Z);Result.Add('manual',FOverride);Result.Add('joints',FCount);
  Result.Add('relaxed_lips',FRelaxLips);
  Result.Add('geometric_eyes',GeometricEyes);Result.Add('blink',FEyeControls.X);
  if FValid then begin
    Q:=CastleQuaternions.QuatFromAxisAngle(FRestR[0]).Conjugate*
      CastleQuaternions.QuatFromAxisAngle(FNodes[0].Rotation);
    Result.Add('native_jaw_deg',RadToDeg(2*ArcCos(EnsureRange(Abs(Q.Data.Real),0,1))));
  end;
end;

procedure TRiderFace.CaptureSimulation(var State:TFaceSimulationState);
var I:Integer;
begin
  State.Gpu:=FGpu;
  State.OverrideExpression:=FOverride;
  State.CyclingSeed:=FCyclingSeed; State.RelaxLips:=FRelaxLips;
  State.WasActive:=FWasActive;
  State.Suspended:=FSuspended;
  State.Requested:=FRequested;State.RequestedGaze:=FRequestedGaze;
  State.RequestedConvergence:=FRequestedConvergence;State.Convergence:=FConvergence;
  State.Controls:=FControls;
  State.EyeControls:=FEyeControls;
  State.Revision:=FRevision;
  State.View:=CaptureView;
  State.MatrixCount:=FMatrices.Count;
  for I:=0 to FMatrices.Count-1 do State.Matrices[I]:=FMatrices[I];
end;

procedure TRiderFace.RestoreSimulation(const State:TFaceSimulationState);
var I:Integer;
begin
  { Pose-node values were restored with the packet. Do not reset them here. }
  FGpu:=State.Gpu;
  FOverride:=State.OverrideExpression;
  FCyclingSeed:=State.CyclingSeed; FRelaxLips:=State.RelaxLips;
  FWasActive:=State.WasActive;
  FSuspended:=State.Suspended;
  FRequested:=State.Requested;FRequestedGaze:=State.RequestedGaze;
  FRequestedConvergence:=State.RequestedConvergence;FConvergence:=State.Convergence;
  FControls:=State.Controls;
  FEyeControls:=State.EyeControls;
  FRevision:=State.Revision;
  RestoreView(State.View);
  FMatrices.Count:=State.MatrixCount;
  for I:=0 to FMatrices.Count-1 do FMatrices[I]:=State.Matrices[I];
end;
end.

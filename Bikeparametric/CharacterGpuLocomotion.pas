unit CharacterGpuLocomotion;
{$mode objfpc}{$H+}

{ Cold, fitted profile -> immutable numerical gait inputs. No scene references
  cross into the GPU producer. The CPU packet remains a complete fallback. }
interface
uses SysUtils,CastleInstanceParameters,AvatarGait,AvatarGaitCompute,
  CharacterGpuPoseBinding,CharacterGpuPostBinding,RiderTripo,CastleVectors,RiderBodyDeformation,TripoRig;
type
  ICharacterGpuGaitSetup=interface
    ['{C7875EAF-F1E7-4F9F-94A1-2DF309E0E30F}']
    function Instance:TObject;
    function PreparedValue:TGaitPrepared;
  end;
  TCharacterGpuLocomotion=class
  private
    type TGaitRowsCache=record
      Valid:Boolean;
      Prepared:TGaitPrepared;
      Rows:TAvatarComputeRows;
      Base:LongWord;
      Setup:ICharacterGpuGaitSetup;
    end;
    var FGaitRows:array[0..7]of TGaitRowsCache;
    FNextGaitRows:Integer;
    FProducer:ICharacterGpuPoseProducer;
    FPost:ICharacterGpuPostProducer;
    FPostProfile:ICharacterGpuPostProfile;
    FActor:TAvatarComputeActor;
    FCopies,FMotionCopies:TCharacterGpuPoseCopies;
    FStride:Integer;
    FSource:TCharacterInstance;
    FTemplate:TAvatarComputeRows;
    FTemplateBase:LongWord;
    FSetupRig:TTripoRig;
    FGaitScale:Single;
    FAxialProfile:TGaitAxialProfile;
    FHairDestination,FHairSource:Integer;
  public
    constructor Create(C:TCharacterInstance;Layout:TInstanceParameterLayout);
    destructor Destroy;override;
    function PrepareNumericSetup(Speed,GroundSlope:Single):ICharacterGpuGaitSetup;
    { Cold setup only: evaluator must contain this profile's fitted rig. }
    function PrepareSetup(C:TCharacterInstance;const Prepared:TGaitPrepared):ICharacterGpuGaitSetup;overload;
    function PrepareSetup(const Prepared:TGaitPrepared):ICharacterGpuGaitSetup;overload;
    { Hot numeric-only input. No evaluator, node access, restore or field sends. }
    function Input(const Setup:ICharacterGpuGaitSetup;Phase:Single;
      const BodyFrame:TBodyComputeFrame;const Face:TVector4;const HairInput:IInterface=nil;const MotionInput:IInterface=nil):IInterface;overload;
    function Input(C:TCharacterInstance;const Prepared:TGaitPrepared):IInterface;overload;
    function Producer:ICastleInstanceGpuProducer;
    { Shared cold profile data. Callers must not mutate AxialProfile.Nodes. }
    property GaitScale:Single read FGaitScale;
    property AxialProfile:TGaitAxialProfile read FAxialProfile;
  end;
implementation
uses Math,X3DNodes,X3DFields,
  CharacterPoseComputePost;
type
  TCharacterGpuGaitSetup=class(TInterfacedObject,ICharacterGpuGaitSetup)
    Owner:ICharacterGpuPoseProducer;
    Rows:TAvatarComputeRows;
    Base:LongWord;
    Prepared:TGaitPrepared;
    Inputs:array[0..3]of IInterface;
    function Instance:TObject;
    function PreparedValue:TGaitPrepared;
  end;
function TCharacterGpuGaitSetup.Instance:TObject;
begin Result:=Self end;
function TCharacterGpuGaitSetup.PreparedValue:TGaitPrepared;
begin Result:=Prepared end;
var NextGeneration:QWord=0;
function FromCge(const M:TMatrix4):TTripoMat4;
begin Move(M,Result,SizeOf(Result)) end;

constructor TCharacterGpuLocomotion.Create(C:TCharacterInstance;Layout:TInstanceParameterLayout);
var R:TTripoRig;Skin:TSkinNode;Map:TAvatarComputeIndices;
  IBM:array of TTripoMat4;Rows:TAvatarComputeRows;
  I,J,K,Count,PsdCount:Integer;JointBase,OrderBase,PaletteBase:LongWord;
  Basis,Raw,Expected:TTripoMat4;E:TInstanceParameterEntry;
  Body:TBodyComputeProfile;PostLayout:TCharacterPosePostLayout;Psd:string;
  HasPalette,HasBody,HasPsd:Boolean;
  InitialPrepared:TGaitPrepared;
  procedure Check(Ok:Boolean;const MessageText:string);
  begin if not Ok then raise EInstanceBatchUnsupported.Create('GPU gait: '+MessageText) end;
  procedure CopyRows(Dst,Src,N,SrcStep,DstStep,Component:Integer;Source:TCharacterGpuPoseSource);
  var At:Integer;
  begin
    if N<=0 then Exit;
    At:=Length(FCopies);SetLength(FCopies,At+1);
    FCopies[At].DestinationOffset:=Dst;FCopies[At].SourceOffset:=Src;
    FCopies[At].Count:=N;FCopies[At].SourceStride:=SrcStep;
    FCopies[At].DestinationStride:=DstStep;FCopies[At].Component:=Component;
    FCopies[At].Source:=Source;
  end;
  procedure MotionCopy(Dst,Src,N,Component,Mask:Integer);
  var At:Integer;
  begin
    At:=Length(FMotionCopies);SetLength(FMotionCopies,At+1);
    FMotionCopies[At].DestinationOffset:=Dst;
    FMotionCopies[At].SourceOffset:=PostLayout.TotalRows+192+Src;
    FMotionCopies[At].Count:=N;FMotionCopies[At].SourceStride:=1;
    FMotionCopies[At].DestinationStride:=1;FMotionCopies[At].Component:=Component;
    FMotionCopies[At].DestinationMask:=Mask;FMotionCopies[At].Source:=gpsPost;
  end;
  procedure MatrixCopies(Dst:Integer);
  var Col:Integer;
  begin
    for Col:=0 to 3 do CopyRows(Dst+Col,1+Col,Count,6,4,0,gpsPose);
    HasPalette:=True;
  end;
begin
  inherited Create;
  FSource:=C;FHairDestination:=-1;
  Check((Layout<>nil)and(C<>nil)and C.SupportsGpuLocomotion,'unsupported asset');
  C.EnsureNativeSkinReady;R:=C.Rig;Skin:=C.SkinNode;
  FGaitScale:=AvatarGaitScale(R);
  FAxialProfile:=CaptureGaitAxialProfile(R);
  { SetupOnly gait preparation reads exactly these fitted skeleton arrays.
    No mesh, pose scratch, scene or evaluator is needed for speed changes. }
  FSetupRig:=TTripoRig.Create;
  FSetupRig.JointCount:=R.JointCount;
  FSetupRig.JointName:=Copy(R.JointName);
  FSetupRig.BindWorld:=Copy(R.BindWorld);
  FSetupRig.BindLocal:=Copy(R.BindLocal);
  FSetupRig.NativeInvBind:=Copy(R.NativeInvBind);
  Check(Skin<>nil,'missing native palette');Count:=Skin.FdJoints.Count;
  Check((Count>0)and(Count<=AvatarPoseComputeMaxJoints),'palette size');
  Check(Skin.InternalJointMatrix.Count=Count,'native palette not prepared');
  SetLength(Map,Count);SetLength(IBM,Count);
  for I:=0 to Count-1 do begin
    Map[I]:=-1;
    for J:=0 to R.JointCount-1 do
      if C.JointNodeByName(R.JointName[J])=Skin.FdJoints[I]then begin Map[I]:=J;Break end;
    Check(Map[I]>=0,'native joint not in rig');
    { Body/PSD authoring uses rig indices. Reordered imported palettes need a
      separate remapping of those authored indices, so retain CPU for them. }
    Check(Map[I]=I,'nonidentity rig/native order');
    IBM[I]:=FromCge(Skin.FdInverseBindMatrices.Items[I]);
  end;
  Raw:=Mat4Mul(R.WorldPose[Map[0]],IBM[0]);
  Basis:=Mat4Mul(FromCge(Skin.InternalJointMatrix[0]),Mat4Inverse(Raw));
  for I:=0 to Count-1 do begin
    Expected:=Mat4Mul(Mat4Mul(Basis,R.WorldPose[Map[I]]),IBM[I]);
    Raw:=FromCge(Skin.InternalJointMatrix[I]);
    for J:=0 to 15 do Check(Abs(Expected[J]-Raw[J])<0.00005,'inconsistent palette basis');
  end;
  PackAvatarComputeRig(R,Rows,JointBase,OrderBase);
  PackAvatarComputePalette(Map,IBM,R.JointCount,Rows,PaletteBase);
  FActor:=AvatarComputeIdentityActor;
  FActor.Rig[0]:=JointBase;FActor.Rig[1]:=R.JointCount;
  FActor.Rig[2]:=OrderBase;FActor.Rig[3]:=PaletteBase;
  FActor.Ops[1]:=AvatarPoseComputeGaitMode;FActor.Ops[3]:=Count;
  FActor.PaletteLeft:=Basis;
  C.Correctives.ExportComputeBodyProfile(Body);
  Check(Body.JointCount=Count,'body palette mismatch');
  Psd:=C.Correctives.ComputeWeightsSource(PsdCount);
  PostLayout:=CharacterPosePostLayout(Body,PsdCount);
  Inc(NextGeneration);
  FPost:=CreateCharacterGpuPostProducer(Psd,PsdCount,NextGeneration);
  FPostProfile:=FPost.CreateProfile(Body);
  FProducer:=CreateCharacterGpuPoseProducer(Rows,NextGeneration,FPost);
  FStride:=Layout.Stride;HasPalette:=False;HasBody:=False;HasPsd:=PsdCount=0;
  for I:=0 to Layout.Count-1 do begin
    E:=Layout.Entries[I];
    if E.Name='uBodyFrame'then MotionCopy(E.Vec4Offset,0,1,0,0)
    else if E.Name='uBodyDynamics'then begin
      Check(E.ElementCount<=17,'motion dynamics layout');MotionCopy(E.Vec4Offset,2,E.ElementCount,0,0);
    end else if E.Name='riderSurfaceAmount'then begin
      if(C.Garment<>nil)and C.Garment.OwnsBreathField(E.Source)then MotionCopy(E.Vec4Offset,19,1,1,0)
      else MotionCopy(E.Vec4Offset,1,1,1,0);
    end else if E.Name='rfGarment'then MotionCopy(E.Vec4Offset,20,1,0,0)
    else if E.Name='rfDrape'then MotionCopy(E.Vec4Offset,21,1,0,7)
    else if E.Name='rsLimbRelief'then MotionCopy(E.Vec4Offset,22,1,0,2)
    else if E.Name='rsFace'then MotionCopy(E.Vec4Offset,1,1,0,0)
    else if E.Name='acMotion'then MotionCopy(E.Vec4Offset,23,1,0,0);
    if(E.Source is TMatrix4List)and(E.ElementCount>1)then begin
      Check(E.ElementCount=Count,'secondary native palette size');
      for J:=0 to Count-1 do begin
        Raw:=FromCge(TMatrix4List(E.Source)[J]);Expected:=FromCge(Skin.InternalJointMatrix[J]);
        for K:=0 to 15 do Check(Abs(Raw[K]-Expected[K])<0.00005,'secondary native palette differs');
      end;
      MatrixCopies(E.Vec4Offset);
    end else if E.Source=Skin.InternalJointTexture then begin
      Check((E.Kind=ipFloatTexture)and(E.Width=4)and(E.Height=Count),'native texture layout');
      MatrixCopies(E.Vec4Offset);
    end else if E.Name='uGskSkin'then begin
      Check((E.Kind=ipMat4)and(E.ElementCount=Count),'skin field layout');MatrixCopies(E.Vec4Offset);
    end else if E.Name='uGskSkinQuat'then begin
      Check((E.Kind=ipVec4)and(E.ElementCount=Count),'quaternion field layout');
      CopyRows(E.Vec4Offset,5,Count,6,1,0,gpsPose);
    end else if E.Name='uGskAngles'then begin
      Check((E.Kind=ipVec3)and(E.ElementCount=Count),'Euler field layout');
      CopyRows(E.Vec4Offset,6,Count,6,1,0,gpsPose);
    end else if E.Name='uRiderPsdAngles'then begin
      Check((E.Kind=ipFloat)and(E.ElementCount=Count*3),'PSD Euler layout');
      for J:=0 to 2 do CopyRows(E.Vec4Offset+J,6,Count,6,3,J+1,gpsPose);
    end else if E.Name='uBodyPrepared'then begin
      Check((E.Kind=ipVec4)and(E.ElementCount=PostLayout.BodyRows),'body field layout');
      CopyRows(E.Vec4Offset,0,E.ElementCount,1,1,0,gpsPost);HasBody:=True;
    end else if E.Name='uRiderPreparedPsd'then begin
      Check((E.Kind=ipFloat)and(E.ElementCount=PsdCount),'PSD weight layout');
      for J:=0 to 3 do if J<PsdCount then
        CopyRows(E.Vec4Offset+J,PostLayout.BodyRows,(PsdCount-J+3)div 4,1,4,J+1,gpsPost);
      HasPsd:=True;
    end else if E.Name='rhGuides'then begin
      Check((E.Kind=ipVec3)and(E.ElementCount=192),'hair guide layout');
      FHairDestination:=E.Vec4Offset;FHairSource:=PostLayout.TotalRows;
    end else if E.Name='rfStretch'then begin
      Check((E.Kind=ipVec4)and(E.ElementCount=9),'garment field layout');
      CopyRows(E.Vec4Offset,PostLayout.GarmentOffset,9,1,1,0,gpsPost);
    end;
  end;
  Check(HasPalette and HasBody and HasPsd,'incomplete pose/body/PSD bindings');
  PrepareAvatarGaitSetup(R,0,False,InitialPrepared,0,0);
  PackAvatarComputeGait(R,InitialPrepared,0,False,0,0,FTemplate,FTemplateBase);
end;

destructor TCharacterGpuLocomotion.Destroy;
begin FSetupRig.Free;inherited Destroy end;

function TCharacterGpuLocomotion.PrepareNumericSetup(Speed,GroundSlope:Single):ICharacterGpuGaitSetup;
var Blend:Single;Prepared:TGaitPrepared;
begin
  if IsNan(Speed)or IsInfinite(Speed)or IsNan(GroundSlope)or IsInfinite(GroundSlope)then
    raise EArgumentException.Create('Non-finite GPU gait setup input');
  Speed:=EnsureRange(Abs(Speed),0,8);
  Blend:=EnsureRange((Speed/Max(FGaitScale,0.1)-2)/1.1,0,1);
  Blend:=Blend*Blend*(3-2*Blend);
  PrepareAvatarGaitSetup(FSetupRig,Speed,Speed>2.5,Prepared,Blend,GroundSlope);
  Result:=PrepareSetup(Prepared);
end;

function TCharacterGpuLocomotion.PrepareSetup(C:TCharacterInstance;const Prepared:TGaitPrepared):ICharacterGpuGaitSetup;
begin
  if(C=nil)or(C<>FSource)then raise EArgumentException.Create('GPU gait setup belongs to another evaluator');
  Result:=PrepareSetup(Prepared);
end;
function TCharacterGpuLocomotion.PrepareSetup(const Prepared:TGaitPrepared):ICharacterGpuGaitSetup;
var I:Integer;S:TCharacterGpuGaitSetup;
begin
  { Joint mapping, sole geometry and hand-grip metadata belong to this fitted
    profile. Phase is separate; do not rebuild identical gait inputs for each
    actor/frame. Exact byte comparison permits no quantization of animation. }
  I:=0;
  while(I<Length(FGaitRows))and(not FGaitRows[I].Valid or
    not CompareMem(@FGaitRows[I].Prepared,@Prepared,SizeOf(Prepared)))do Inc(I);
  if I=Length(FGaitRows)then begin
    I:=FNextGaitRows;FNextGaitRows:=(FNextGaitRows+1)mod Length(FGaitRows);
    FGaitRows[I].Valid:=False;FGaitRows[I].Rows:=nil;FGaitRows[I].Setup:=nil;
    RepackAvatarComputeGait(FTemplate,FTemplateBase,Prepared,FGaitRows[I].Rows,FGaitRows[I].Base);
    FGaitRows[I].Prepared:=Prepared;FGaitRows[I].Valid:=True;
  end;
  if FGaitRows[I].Setup=nil then begin
    S:=TCharacterGpuGaitSetup.Create;
    S.Owner:=FProducer;S.Rows:=FGaitRows[I].Rows;S.Base:=FGaitRows[I].Base;S.Prepared:=Prepared;
    FGaitRows[I].Setup:=S;
  end;
  Result:=FGaitRows[I].Setup;
end;
function TCharacterGpuLocomotion.Input(const Setup:ICharacterGpuGaitSetup;Phase:Single;
  const BodyFrame:TBodyComputeFrame;const Face:TVector4;const HairInput:IInterface;const MotionInput:IInterface):IInterface;
var S:TCharacterGpuGaitSetup;A:TAvatarComputeActor;PostInput:IInterface;O:TObject;
  Copies:TCharacterGpuPoseCopies;N,I,Variant:Integer;
begin
  if Setup=nil then raise EArgumentException.Create('Missing GPU gait setup');
  O:=Setup.Instance;
  if not(O is TCharacterGpuGaitSetup)then raise EArgumentException.Create('Unsupported GPU gait setup');
  S:=TCharacterGpuGaitSetup(O);
  if S.Owner<>FProducer then raise EArgumentException.Create('GPU gait setup belongs to another profile');
  if IsNan(Phase)or IsInfinite(Phase)then raise EArgumentException.Create('Non-finite GPU gait phase');
  A:=FActor;A.Ops[0]:=S.Base;A.ModelOffset[3]:=Phase;
  PostInput:=FPost.CreateInput(FPostProfile,BodyFrame,Face,HairInput,MotionInput);
  Variant:=Ord(MotionInput<>nil)+2*Ord(HairInput<>nil);
  if S.Inputs[Variant]=nil then begin
  Copies:=Copy(FCopies);
  if MotionInput<>nil then begin
    N:=Length(Copies);SetLength(Copies,N+Length(FMotionCopies));
    for I:=0 to High(FMotionCopies)do Copies[N+I]:=FMotionCopies[I];
  end;
  if HairInput<>nil then begin
    if FHairDestination<0 then raise EArgumentException.Create('Hair input has no guide binding');
    N:=Length(Copies);SetLength(Copies,N+1);
    Copies[N].DestinationOffset:=FHairDestination;Copies[N].SourceOffset:=FHairSource;
    Copies[N].Count:=192;Copies[N].SourceStride:=1;Copies[N].DestinationStride:=1;
    Copies[N].Component:=0;Copies[N].Source:=gpsPost;
  end;
  S.Inputs[Variant]:=FProducer.PrepareInput(A,Copies,FStride,S.Rows);
  end;
  Result:=FProducer.CreatePreparedInput(S.Inputs[Variant],A,PostInput);
end;
function TCharacterGpuLocomotion.Input(C:TCharacterInstance;const Prepared:TGaitPrepared):IInterface;
var Frame:TBodyComputeFrame;Setup:ICharacterGpuGaitSetup;
begin
  Setup:=PrepareSetup(C,Prepared);
  C.Correctives.Body.ExportComputeFrame(Frame);
  Result:=Input(Setup,C.GaitPhase,Frame,C.Correctives.ComputeFaceShape);
end;
function TCharacterGpuLocomotion.Producer:ICastleInstanceGpuProducer;
begin Result:=FProducer end;
end.


{ Immutable actor inputs -> one pose dispatch and one atlas scatter per group.
  No scene mutation, per-actor dispatch, readback, or ownership of target atlas. }
unit CharacterGpuPoseBinding;
{$mode objfpc}{$H+}
{$if defined(ANDROID) or defined(OpenGLES) or defined(WASI) or defined(CASTLE_WEBASSEMBLY)}
 {$define CHARACTER_NO_COMPUTE}
{$endif}
interface
uses SysUtils, CastleInstanceParameters, AvatarGaitCompute, AvatarGaitComputeGL;
type
  TCharacterGpuPoseSource = (gpsPose, gpsPost);
  TCharacterGpuPoseCopy = record
    DestinationOffset, SourceOffset, Count, SourceStride, DestinationStride: Cardinal;
    Component: Cardinal; { 0 whole vec4; 1..4 select xyzw into scalar vec4.x }
    Source: TCharacterGpuPoseSource;
    DestinationMask:Cardinal; { 0 replaces whole row; bit0..3 replace selected xyzw }
  end;
  TCharacterGpuPoseCopies = array of TCharacterGpuPoseCopy;
  TCharacterGpuRowOffsets = array of Integer;
  { Optional numerical body/PSD pass. Output bases are per actor. Implementor
    retains no borrowed arrays; Inputs are immutable actor-specific post data.
    Must publish SSBO writes before returning, never perform readback. }
  ICharacterGpuPosePostPass = interface
    ['{DA4D0642-34AF-49D5-90E1-C5D5FF77F687}']
    procedure Update(PoseOutputBuffer: Cardinal;
      const Actors: array of TAvatarComputeActor; const Inputs: array of IInterface;
      out OutputBuffer: Cardinal; out ActorBaseRows: TCharacterGpuRowOffsets;
      out OutputRows: Integer);
  end;
  ICharacterGpuPoseProducer = interface(ICastleInstanceGpuProducer)
    ['{C75B069F-B201-4116-B615-67958F2397D2}']
    { Stride is the complete packed packet span. Zero copy strides mean one.
      PreparedRows, when nonempty, are appended to the shared rig pool and
      Actor.Ops[0] addresses them relatively (gait mode only). All data is copied
      now, not borrowed. Source offsets are relative to that actor's pose/post
      output base. Palette output: root row0, then six rows per palette joint
      (skin columns0..3, quaternion4, Euler5); gait frame follows palette. }
    function CreateInput(const Actor: TAvatarComputeActor;
      const Operations: array of TAvatarComputeOperation;
      const Copies: array of TCharacterGpuPoseCopy; ParameterStride: Integer;
      const PreparedRows: TAvatarComputeRows = nil;
      const PostInput: IInterface = nil): IInterface;
    function RigGeneration: QWord;
    function PrepareInput(const Actor:TAvatarComputeActor;
      const Copies:array of TCharacterGpuPoseCopy;ParameterStride:Integer;
      const PreparedRows:TAvatarComputeRows):IInterface;
    function CreatePreparedInput(const Prepared:IInterface;const Actor:TAvatarComputeActor;
      const PostInput:IInterface):IInterface;
  end;
function CreateCharacterGpuPoseProducer(const RigRows: TAvatarComputeRows;
  Generation: QWord; const PostPass: ICharacterGpuPosePostPass = nil): ICharacterGpuPoseProducer;
function CharacterPoseScatterShaderSource: AnsiString;
implementation
uses Classes, Math, CastleApplicationProperties, CastleRenderContext, CastleComputeProgramCache
  {$ifndef CHARACTER_NO_COMPUTE}, CastleGL{$endif};
type
  ICharacterGpuPoseInput = interface
    ['{2DF5C5F8-4E63-42D9-AF8F-03C184F4BFF9}']
    function Instance: TObject;
  end;
  TCharacterGpuPoseInput = class(TInterfacedObject,ICharacterGpuPoseInput)
  public
    Owner: ICastleInstanceGpuProducer;
    Generation: QWord;
    Actor: TAvatarComputeActor;
    Operations: TAvatarComputeOperations;
    Copies: TCharacterGpuPoseCopies;
    Prepared: TAvatarComputeRows;
    Post: IInterface;
    ParameterStride: Integer;
    function Instance: TObject;
  end;
  TScatter = packed record
    Range: array[0..3] of Cardinal; { dst, src, count, source stride }
    Step: array[0..3] of Cardinal;  { destination stride, source selector, component,0 }
  end;
  TScatterArray = array of TScatter;
  TCharacterGpuPoseProducer = class(TInterfacedObject,
    ICastleInstanceGpuProducer,ICharacterGpuPoseProducer)
  private
    FRig: TAvatarComputeRows;
    FRigPool:TAvatarComputeRows;
    FPreparedPools:array of TAvatarComputeRows;
    FPreparedBases:array of Integer;
    FGeneration: QWord;
    FPostPass: ICharacterGpuPosePostPass;
    FCompute: TAvatarGaitComputeGL;
    FContext: TObject;
    FProgram, FScatterBuffer: Cardinal;
    FCountLocation: Integer;
    FRigUploaded, FHadPrepared: Boolean;
    procedure ContextClose(Sender: TObject);
    procedure EnsureProgram;
    procedure Scatter(TextureId: Cardinal; const Values: TScatterArray;
      PostBuffer: Cardinal);
  public
    constructor Create(const RigRows: TAvatarComputeRows; Generation: QWord;
      const PostPass: ICharacterGpuPosePostPass);
    destructor Destroy; override;
    function CreateInput(const Actor: TAvatarComputeActor;
      const Operations: array of TAvatarComputeOperation;
      const Copies: array of TCharacterGpuPoseCopy; ParameterStride: Integer;
      const PreparedRows: TAvatarComputeRows = nil;
      const PostInput: IInterface = nil): IInterface;
    function RigGeneration: QWord;
    function PrepareInput(const Actor:TAvatarComputeActor;
      const Copies:array of TCharacterGpuPoseCopy;ParameterStride:Integer;
      const PreparedRows:TAvatarComputeRows):IInterface;
    function CreatePreparedInput(const Prepared:IInterface;const Actor:TAvatarComputeActor;
      const PostInput:IInterface):IInterface;
    procedure UpdateAtlas(TextureId: Cardinal; const Inputs: array of IInterface;
      const BaseRows: array of Integer);
  end;

function Step(Value: Cardinal): Cardinal;
begin if Value=0 then Result:=1 else Result:=Value end;
function CopiesOverlap(const A,B: TCharacterGpuPoseCopy): Boolean;
  function GcdExtended(U,V: Int64; out X,Y: Int64): Int64;
  var P,Q: Int64;
  begin
    if V=0 then begin X:=1;Y:=0;Exit(U) end;
    Result:=GcdExtended(V,U mod V,P,Q); X:=Q; Y:=P-(U div V)*Q;
  end;
var SA,SB,G,X,Y,D,Period,T,First,Low,LastA,LastB,Upper: Int64;
begin
  SA:=Step(A.DestinationStride); SB:=Step(B.DestinationStride);
  LastA:=Int64(A.DestinationOffset)+Int64(A.Count-1)*SA;
  LastB:=Int64(B.DestinationOffset)+Int64(B.Count-1)*SB;
  Low:=Max(Int64(A.DestinationOffset),Int64(B.DestinationOffset)); Upper:=Min(LastA,LastB);
  if Low>Upper then Exit(False);
  if A.Count=1 then Exit((Int64(A.DestinationOffset)-B.DestinationOffset) mod SB=0);
  if B.Count=1 then Exit((Int64(B.DestinationOffset)-A.DestinationOffset) mod SA=0);
  G:=GcdExtended(SA,SB,X,Y); D:=Int64(B.DestinationOffset)-A.DestinationOffset;
  if D mod G<>0 then Exit(False);
  Period:=SB div G; T:=((D div G)*X) mod Period; if T<0 then Inc(T,Period);
  First:=Int64(A.DestinationOffset)+SA*T; Period:=SA*Period;
  if First<Low then Inc(First,((Low-First+Period-1) div Period)*Period);
  Result:=First<=Upper;
end;
function PoseRowCount(const A: TAvatarComputeActor): Integer;
var N: QWord;
begin
  N:=1+QWord(A.Ops[3])*AvatarPoseOutputJointRows;
  if A.Ops[1]=AvatarPoseComputeGaitMode then Inc(N,AvatarPoseGaitFrameRows);
  if N>High(Integer) then raise EInstanceBatchUnsupported.Create('Pose output size overflow');
  Result:=N;
end;
function TCharacterGpuPoseInput.Instance: TObject;
begin Result:=Self end;
constructor TCharacterGpuPoseProducer.Create(const RigRows: TAvatarComputeRows;
  Generation: QWord; const PostPass: ICharacterGpuPosePostPass);
var I,J: Integer;
begin
  inherited Create;
  if (Length(RigRows)=0) or (Generation=0) then
    raise EArgumentException.Create('GPU pose requires immutable rig rows and a nonzero generation');
  for I:=0 to High(RigRows) do for J:=0 to 3 do
    if IsNan(RigRows[I][J]) or IsInfinite(RigRows[I][J]) then
      raise EArgumentException.Create('Nonfinite GPU rig rows');
  SetLength(FRig,Length(RigRows)); Move(RigRows[0],FRig[0],Length(RigRows)*SizeOf(TAvatarComputeVec4));
  FGeneration:=Generation; FPostPass:=PostPass;
  FCompute:=TAvatarGaitComputeGL.Create;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;
destructor TCharacterGpuPoseProducer.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  ContextClose(nil); FCompute.Free; inherited;
end;
function TCharacterGpuPoseProducer.RigGeneration: QWord;
begin Result:=FGeneration end;
function TCharacterGpuPoseProducer.PrepareInput(const Actor:TAvatarComputeActor;
  const Copies:array of TCharacterGpuPoseCopy;ParameterStride:Integer;
  const PreparedRows:TAvatarComputeRows):IInterface;
begin Result:=CreateInput(Actor,[],Copies,ParameterStride,PreparedRows,nil) end;
function TCharacterGpuPoseProducer.CreatePreparedInput(const Prepared:IInterface;
  const Actor:TAvatarComputeActor;const PostInput:IInterface):IInterface;
var View:ICharacterGpuPoseInput;Source,V:TCharacterGpuPoseInput;J:Integer;
begin
  if not Supports(Prepared,ICharacterGpuPoseInput,View)then
    raise EInstanceBatchUnsupported.Create('Missing immutable GPU setup');
  Source:=TCharacterGpuPoseInput(View.Instance);
  if(Source.Owner<>(Self as ICastleInstanceGpuProducer))or(Source.Generation<>FGeneration)or
    not CompareMem(@Source.Actor.Rig,@Actor.Rig,SizeOf(Actor.Rig))or
    not CompareMem(@Source.Actor.Ops,@Actor.Ops,SizeOf(Actor.Ops))then
    raise EInstanceBatchUnsupported.Create('GPU setup actor layout changed');
  for J:=0 to 3 do if IsNan(Actor.ModelOffset[J])or IsInfinite(Actor.ModelOffset[J])then
    raise EInstanceBatchUnsupported.Create('Nonfinite prepared GPU actor');
  for J:=0 to 15 do
    if IsNan(Actor.PaletteLeft[J])or IsInfinite(Actor.PaletteLeft[J])or
      IsNan(Actor.JointSceneBasis[J])or IsInfinite(Actor.JointSceneBasis[J])then
      raise EInstanceBatchUnsupported.Create('Nonfinite prepared GPU actor matrix');
  V:=TCharacterGpuPoseInput.Create;Result:=V;
  V.Owner:=Source.Owner;V.Generation:=Source.Generation;V.ParameterStride:=Source.ParameterStride;
  V.Actor:=Actor;V.Post:=PostInput;
  V.Copies:=Source.Copies;V.Prepared:=Source.Prepared;
end;
function TCharacterGpuPoseProducer.CreateInput(const Actor: TAvatarComputeActor;
  const Operations: array of TAvatarComputeOperation;
  const Copies: array of TCharacterGpuPoseCopy; ParameterStride: Integer;
  const PreparedRows: TAvatarComputeRows; const PostInput: IInterface): IInterface;
var V: TCharacterGpuPoseInput; I,J: Integer; C: TCharacterGpuPoseCopy; Last: QWord;
begin
  if (ParameterStride<=0) or (Length(Copies)=0) then
    raise EInstanceBatchUnsupported.Create('Empty GPU pose mapping');
  if (Length(PreparedRows)>0) and (Actor.Ops[1]<>AvatarPoseComputeGaitMode) then
    raise EInstanceBatchUnsupported.Create('Prepared rows require gait mode');
  if (Actor.Rig[1]=0) or (Actor.Rig[1]>AvatarPoseComputeMaxJoints) or
    (QWord(Actor.Rig[0])+QWord(Actor.Rig[1])*AvatarPoseRigJointRows>QWord(Length(FRig))) or
    (QWord(Actor.Rig[2])+Actor.Rig[1]>QWord(Length(FRig))) or
    (QWord(Actor.Rig[3])+QWord(Actor.Ops[3])*AvatarPosePaletteRows>QWord(Length(FRig))) then
    raise EInstanceBatchUnsupported.Create('Actor rig must address its immutable producer prefix');
  if (Length(PreparedRows)>0) and
    (QWord(Actor.Ops[0])+AvatarPoseGaitFixedRows+Actor.Rig[1]>QWord(Length(PreparedRows))) then
    raise EInstanceBatchUnsupported.Create('Actor prepared range outside immutable snapshot');
  for J:=0 to 3 do if IsNan(Actor.ModelOffset[J]) or IsInfinite(Actor.ModelOffset[J]) then
    raise EInstanceBatchUnsupported.Create('Nonfinite GPU actor offset/phase');
  for J:=0 to 15 do
    if IsNan(Actor.PaletteLeft[J]) or IsInfinite(Actor.PaletteLeft[J]) or
      IsNan(Actor.JointSceneBasis[J]) or IsInfinite(Actor.JointSceneBasis[J]) then
      raise EInstanceBatchUnsupported.Create('Nonfinite GPU actor matrices');
  for I:=0 to High(Operations) do for J:=0 to 3 do
    if IsNan(Operations[I].A[J]) or IsInfinite(Operations[I].A[J]) or
      IsNan(Operations[I].B[J]) or IsInfinite(Operations[I].B[J]) then
      raise EInstanceBatchUnsupported.Create('Nonfinite GPU operations');
  for I:=0 to High(Copies) do begin
    C:=Copies[I];
    if C.Count=0 then raise EInstanceBatchUnsupported.Create('Empty GPU pose copy');
    if C.Component>4 then raise EInstanceBatchUnsupported.Create('GPU pose component outside xyzw');
    if C.DestinationMask>15 then raise EInstanceBatchUnsupported.Create('GPU pose destination mask outside xyzw');
    Last:=QWord(C.DestinationOffset)+QWord(C.Count-1)*Step(C.DestinationStride);
    if Last>=QWord(ParameterStride) then raise EInstanceBatchUnsupported.Create('GPU pose destination outside packet');
    if C.Source=gpsPose then begin
      Last:=QWord(C.SourceOffset)+QWord(C.Count-1)*Step(C.SourceStride);
      if Last>=QWord(PoseRowCount(Actor)) then raise EInstanceBatchUnsupported.Create('GPU pose source outside actor output');
    end else if FPostPass=nil then raise EInstanceBatchUnsupported.Create('GPU post mapping without post pass');
  end;
  for I:=0 to High(Copies) do for J:=0 to I-1 do
    if CopiesOverlap(Copies[I],Copies[J]) then
      raise EInstanceBatchUnsupported.Create('Overlapping GPU pose destination mappings');
  for I:=0 to High(PreparedRows) do for J:=0 to 3 do
    if IsNan(PreparedRows[I][J]) or IsInfinite(PreparedRows[I][J]) then
      raise EInstanceBatchUnsupported.Create('Nonfinite GPU prepared rows');
  V:=TCharacterGpuPoseInput.Create;
  Result:=V;
  V.Owner:=Self as ICastleInstanceGpuProducer; V.Generation:=FGeneration; V.Actor:=Actor;
  V.ParameterStride:=ParameterStride; V.Post:=PostInput;
  SetLength(V.Operations,Length(Operations));
  for I:=0 to High(Operations) do V.Operations[I]:=Operations[I];
  SetLength(V.Copies,Length(Copies)); for I:=0 to High(Copies) do V.Copies[I]:=Copies[I];
  SetLength(V.Prepared,Length(PreparedRows));
  if Length(PreparedRows)>0 then Move(PreparedRows[0],V.Prepared[0],Length(PreparedRows)*SizeOf(TAvatarComputeVec4));
end;
procedure TCharacterGpuPoseProducer.ContextClose(Sender: TObject);
begin
  if (Sender<>nil) and (FContext<>nil) and (FContext<>RenderContext) then Exit;
  {$ifndef CHARACTER_NO_COMPUTE}
  if (FContext<>nil) and (FContext=RenderContext) then begin
    { FProgram is borrowed from the context-owned compute library. }
    if FScatterBuffer<>0 then glDeleteBuffers(1,@FScatterBuffer);
  end;
  {$endif}
  FProgram:=0; FScatterBuffer:=0; FContext:=nil; FRigUploaded:=False; FHadPrepared:=False;
end;
function CharacterPoseScatterShaderSource: AnsiString;
const SourceText: AnsiString =
  '#version 430 core'#10+
  'layout(local_size_x=64) in;'#10+
  'layout(std430,binding=0) readonly buffer Pose { vec4 poseRows[]; };'#10+
  'struct Copy { uvec4 range; uvec4 step; };'#10+
  'layout(std430,binding=1) readonly buffer Copies { Copy copies[]; };'#10+
  'layout(std430,binding=2) readonly buffer Post { vec4 postRows[]; };'#10+
  'layout(rgba32f,binding=0) uniform image2D targetAtlas;'#10+
  'uniform uint copyCount;'#10+
  'void main() { uint id=gl_GlobalInvocationID.x; if(id>=copyCount)return; Copy c=copies[id];'#10+
  ' for(uint i=0u;i<c.range.z;++i) { uint dst=c.range.x+i*c.step.x, src=c.range.y+i*c.range.w;'#10+
  ' vec4 v; if(c.step.y==0u)v=poseRows[src]; else v=postRows[src];'#10+
  ' if(c.step.z!=0u)v=vec4(v[int(c.step.z-1u)],0.0,0.0,0.0);'#10+
  ' ivec2 p=ivec2(int(dst%1024u),int(dst/1024u)); if(c.step.w!=0u){vec4 old=imageLoad(targetAtlas,p);for(uint k=0u;k<4u;k++)if((c.step.w&(1u<<k))==0u)v[int(k)]=old[int(k)];}'#10+
  ' imageStore(targetAtlas,p,v); } }';
begin
  Result := SourceText;
end;

procedure TCharacterGpuPoseProducer.EnsureProgram;
{$ifndef CHARACTER_NO_COMPUTE}
var Reason: String;
{$endif}
begin
  {$ifdef CHARACTER_NO_COMPUTE}
  raise EInstanceBatchUnsupported.Create('GPU pose binding requires desktop GL4.3');
  {$else}
  if not TAvatarGaitComputeGL.Supported(Reason) then raise EInstanceBatchUnsupported.Create(Reason);
  if not Assigned(glBindImageTexture) then raise EInstanceBatchUnsupported.Create('Image store unavailable');
  if (FContext<>nil) and (FContext<>RenderContext) then
    raise EInstanceBatchUnsupported.Create('GPU pose producer used in another GL context');
  if FProgram<>0 then Exit;
  FContext:=RenderContext;
  FProgram:=AcquireComputeProgram(CharacterPoseScatterShaderSource,'character pose scatter');
  FCountLocation:=glGetUniformLocation(FProgram,'copyCount');
  if FCountLocation<0 then begin
    FProgram:=0;
    raise EInstanceBatchUnsupported.Create('Pose scatter copyCount missing');
  end;
  {$endif}
end;
procedure TCharacterGpuPoseProducer.Scatter(TextureId: Cardinal;
  const Values: TScatterArray; PostBuffer: Cardinal);
{$ifndef CHARACTER_NO_COMPUTE}
var I,OldProgram,OldBuffer,Width,Height,OldTexture,Format,Groups,MaxGroups: Integer;
  Bindings: array[0..2] of Integer; Starts,Sizes: array[0..2] of Int64;
  ImageState: array[0..5] of Integer;
begin
  if Length(Values)=0 then Exit;
  glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldTexture);
  try
    glBindTexture(GL_TEXTURE_2D,TextureId);
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_WIDTH,@Width);
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_HEIGHT,@Height);
    glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_INTERNAL_FORMAT,@Format);
  finally glBindTexture(GL_TEXTURE_2D,OldTexture) end;
  if (TextureId=0) or (Width<>InstanceParameterTextureWidth) or (Height<=0) or (Format<>GL_RGBA32F) then
    raise EInstanceBatchUnsupported.Create('Pose target must be allocated RGBA32F width1024');
  for I:=0 to High(Values) do
    if QWord(Values[I].Range[0])+QWord(Values[I].Range[2]-1)*Values[I].Step[0]>=QWord(Width)*QWord(Height) then
      raise EInstanceBatchUnsupported.Create('Pose scatter outside atlas');
  Groups:=(Length(Values)+63) div 64;
  glGetIntegeri_v(GL_MAX_COMPUTE_WORK_GROUP_COUNT,0,@MaxGroups);
  if Groups>MaxGroups then raise EInstanceBatchUnsupported.Create('Pose scatter group limit');
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram); glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  for I:=0 to 2 do begin
    glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,I,@Bindings[I]);
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,I,@Starts[I]);
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,I,@Sizes[I]);
  end;
  glGetIntegeri_v(GL_IMAGE_BINDING_NAME,0,@ImageState[0]);
  glGetIntegeri_v(GL_IMAGE_BINDING_LEVEL,0,@ImageState[1]);
  glGetIntegeri_v(GL_IMAGE_BINDING_LAYERED,0,@ImageState[2]);
  glGetIntegeri_v(GL_IMAGE_BINDING_LAYER,0,@ImageState[3]);
  glGetIntegeri_v(GL_IMAGE_BINDING_ACCESS,0,@ImageState[4]);
  glGetIntegeri_v(GL_IMAGE_BINDING_FORMAT,0,@ImageState[5]);
  try
    if FScatterBuffer=0 then glGenBuffers(1,@FScatterBuffer);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,FScatterBuffer);
    glBufferData(GL_SHADER_STORAGE_BUFFER,Length(Values)*SizeOf(TScatter),@Values[0],GL_STREAM_DRAW);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,FCompute.OutputBuffer);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER,1,FScatterBuffer);
    if PostBuffer=0 then PostBuffer:=FCompute.OutputBuffer;
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER,2,PostBuffer);
    glBindImageTexture(0,TextureId,0,GL_FALSE,0,GL_READ_WRITE,GL_RGBA32F);
    glUseProgram(FProgram); glUniform1ui(FCountLocation,Length(Values));
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);
    glDispatchCompute(Groups,1,1);
    glMemoryBarrier(GL_SHADER_IMAGE_ACCESS_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT or GL_TEXTURE_UPDATE_BARRIER_BIT);
  finally
    if ImageState[0]<>0 then glBindImageTexture(0,ImageState[0],ImageState[1],Ord(ImageState[2]<>0),
      ImageState[3],ImageState[4],ImageState[5])
    else glBindImageTexture(0,0,0,GL_FALSE,0,GL_READ_ONLY,GL_RGBA32F);
    for I:=0 to 2 do
      if (Bindings[I]<>0) and (Sizes[I]>0) then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,I,Bindings[I],Starts[I],Sizes[I])
      else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,Bindings[I]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer); glUseProgram(OldProgram);
  end;
end;
{$else}begin raise EInstanceBatchUnsupported.Create('GPU pose scatter unavailable') end;{$endif}

procedure TCharacterGpuPoseProducer.UpdateAtlas(TextureId: Cardinal;
  const Inputs: array of IInterface; const BaseRows: array of Integer);
var Views: array of ICharacterGpuPoseInput; Actors: TAvatarComputeActors;
  Operations: TAvatarComputeOperations; RigRows: TAvatarComputeRows;
  PostInputs: array of IInterface; PostBases: TCharacterGpuRowOffsets;
  Copies: TScatterArray; Input: TCharacterGpuPoseInput; Generic: ICastleInstanceGpuProducer;
  I,J,N,OpBase,PreparedBase,OutputRows,PostRows,SourceBase,PoolIndex,CopyCount,CopyAt: Integer;
  C: TCharacterGpuPoseCopy; Last: QWord; PostBuffer: Cardinal; HasPrepared: Boolean;
begin
  if Length(Inputs)<>Length(BaseRows) then raise EInstanceBatchUnsupported.Create('GPU input/base count mismatch');
  if Length(Inputs)=0 then Exit;
  EnsureProgram; Generic:=Self as ICastleInstanceGpuProducer;
  SetLength(Views,Length(Inputs)); SetLength(Actors,Length(Inputs)); SetLength(PostInputs,Length(Inputs));
  RigRows:=nil; Operations:=nil; Copies:=nil; OutputRows:=0; HasPrepared:=False;
  if(Length(FRigPool)=0)or(Length(FPreparedPools)>256)then begin
    FRigPool:=Copy(FRig);FPreparedPools:=nil;FPreparedBases:=nil;FRigUploaded:=False;
  end;
  CopyCount:=0;
  for I:=0 to High(Inputs) do begin
    if not Supports(Inputs[I],ICharacterGpuPoseInput,Views[I]) then
      raise EInstanceBatchUnsupported.Create('Foreign GPU pose input');
    if not (Views[I].Instance is TCharacterGpuPoseInput) then raise EInstanceBatchUnsupported.Create('Invalid GPU pose input class');
    Input:=TCharacterGpuPoseInput(Views[I].Instance);
    Inc(CopyCount,Length(Input.Copies));
    if (Input.Owner<>Generic) or (Input.Generation<>FGeneration) then
      raise EInstanceBatchUnsupported.Create('Stale GPU pose producer/generation');
    if (BaseRows[I]<0) or (QWord(BaseRows[I])+QWord(Input.ParameterStride)>High(Integer)) then
      raise EInstanceBatchUnsupported.Create('GPU packet base overflow');
    Actors[I]:=Input.Actor; Actors[I].Ops[2]:=OutputRows;
    N:=PoseRowCount(Actors[I]);
    if N>High(Integer)-OutputRows then raise EInstanceBatchUnsupported.Create('GPU pose group output overflow');
    Inc(OutputRows,N); PostInputs[I]:=Input.Post;
    if Length(Input.Prepared)>0 then begin
      PoolIndex:=0;
      while(PoolIndex<Length(FPreparedPools))and
        (Pointer(FPreparedPools[PoolIndex])<>Pointer(Input.Prepared))do Inc(PoolIndex);
      if PoolIndex=Length(FPreparedPools)then begin
        PreparedBase:=Length(FRigPool);
        if Length(Input.Prepared)>High(Integer)-PreparedBase then raise EInstanceBatchUnsupported.Create('GPU prepared pool overflow');
        SetLength(FRigPool,PreparedBase+Length(Input.Prepared));
        Move(Input.Prepared[0],FRigPool[PreparedBase],Length(Input.Prepared)*SizeOf(TAvatarComputeVec4));
        SetLength(FPreparedPools,PoolIndex+1);SetLength(FPreparedBases,PoolIndex+1);
        FPreparedPools[PoolIndex]:=Input.Prepared;FPreparedBases[PoolIndex]:=PreparedBase;
        FRigUploaded:=False;
      end;
      PreparedBase:=FPreparedBases[PoolIndex];
      if QWord(Actors[I].Ops[0])+QWord(PreparedBase)>High(Cardinal) then raise EInstanceBatchUnsupported.Create('GPU prepared offset overflow');
      Inc(Actors[I].Ops[0],PreparedBase);
    end;
    if Actors[I].Ops[1]<>AvatarPoseComputeGaitMode then begin
      OpBase:=Length(Operations);
      if Length(Input.Operations)>High(Integer)-OpBase then raise EInstanceBatchUnsupported.Create('GPU operation pool overflow');
      SetLength(Operations,OpBase+Length(Input.Operations));
      for J:=0 to High(Input.Operations) do Operations[OpBase+J]:=Input.Operations[J];
      if QWord(Actors[I].Ops[0])+Actors[I].Ops[1]>QWord(Length(Input.Operations)) then
        raise EInstanceBatchUnsupported.Create('GPU input operation range');
      Inc(Actors[I].Ops[0],OpBase);
    end;
  end;
  try
    if not FRigUploaded then FCompute.UploadRig(FRigPool);
    FRigUploaded:=True;
    FCompute.Dispatch(Actors,Operations,OutputRows);
    PostBuffer:=0; PostRows:=0;
    if FPostPass<>nil then begin
      FPostPass.Update(FCompute.OutputBuffer,Actors,PostInputs,PostBuffer,PostBases,PostRows);
      if (PostBuffer=0) or (PostRows<=0) or (Length(PostBases)<>Length(Actors)) then
        raise EInstanceBatchUnsupported.Create('GPU post pass output invalid');
    end;
    SetLength(Copies,CopyCount);CopyAt:=0;
    for I:=0 to High(Views) do begin
      Input:=TCharacterGpuPoseInput(Views[I].Instance);
      for J:=0 to High(Input.Copies) do begin
        C:=Input.Copies[J]; SourceBase:=Actors[I].Ops[2];
        if C.Source=gpsPost then begin
          SourceBase:=PostBases[I];
          if SourceBase<0 then raise EInstanceBatchUnsupported.Create('GPU post base invalid');
          Last:=QWord(SourceBase)+C.SourceOffset+QWord(C.Count-1)*Step(C.SourceStride);
          if Last>=QWord(PostRows) then raise EInstanceBatchUnsupported.Create('GPU post source range');
        end;
        N:=CopyAt;Inc(CopyAt);
        Copies[N].Range[0]:=Cardinal(BaseRows[I])+C.DestinationOffset;
        Copies[N].Range[1]:=Cardinal(SourceBase)+C.SourceOffset;
        Copies[N].Range[2]:=C.Count; Copies[N].Range[3]:=Step(C.SourceStride);
        Copies[N].Step[0]:=Step(C.DestinationStride); Copies[N].Step[1]:=Ord(C.Source);
        Copies[N].Step[2]:=C.Component; Copies[N].Step[3]:=C.DestinationMask;
      end;
    end;
    Scatter(TextureId,Copies,PostBuffer);
  except
    on E:EInstanceBatchUnsupported do raise;
    on E:Exception do raise EInstanceBatchUnsupported.Create('GPU pose atlas: '+E.Message);
  end;
end;
function CreateCharacterGpuPoseProducer(const RigRows: TAvatarComputeRows;
  Generation: QWord; const PostPass: ICharacterGpuPosePostPass): ICharacterGpuPoseProducer;
begin Result:=TCharacterGpuPoseProducer.Create(RigRows,Generation,PostPass) end;
end.

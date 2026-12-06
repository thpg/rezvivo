unit CharacterGpuPostBinding;
{$mode objfpc}{$H+}
{$if defined(ANDROID) or defined(OpenGLES) or defined(WASI) or defined(CASTLE_WEBASSEMBLY)}
 {$define CHARACTER_NO_COMPUTE}
{$endif}
interface
uses SysUtils,CastleVectors,AvatarGaitCompute,AvatarGaitComputeGL,
  CharacterGpuPoseBinding,CharacterPoseComputePost,RiderBodyDeformation;
type
  ICharacterGpuPostProfile=interface
    ['{43FA9324-8C54-4D45-AB8A-649A868E36FC}']
    function Instance:TObject;
  end;
  ICharacterGpuPostProducer=interface(ICharacterGpuPosePostPass)
    ['{292B675C-194F-47AB-B81B-F4CCF88BCDF6}']
    function CreateProfile(const Data:TBodyComputeProfile):ICharacterGpuPostProfile;
    function CreateInput(const Profile:ICharacterGpuPostProfile;
      const Frame:TBodyComputeFrame;const Face:TVector4;const HairInput:IInterface=nil;const MotionInput:IInterface=nil):IInterface;
    function Generation:QWord;
  end;
{ One model's authored PSD source per producer; numeric body profiles may vary.
  Inputs/profiles retain the producer and their immutable numerical data.
  No scene, evaluator field, texture or borrowed input-array references. }
function CreateCharacterGpuPostProducer(const AuthoredPsdWeights:string;
  PsdControlCount:Integer;Generation:QWord):ICharacterGpuPostProducer;
implementation
uses Classes,Math,CastleApplicationProperties,CastleRenderContext,RiderHairData,RiderHairComputeGL,CharacterMotionComputeGL,CastleComputeProgramCache
  {$ifndef CHARACTER_NO_COMPUTE},CastleGL{$endif};
type
  IPostInput=interface
    ['{718E7270-31B5-4B0B-865F-D77F567DB4EB}']
    function Instance:TObject;
  end;
  TPostProfile=class(TInterfacedObject,ICharacterGpuPostProfile)
    Owner:ICharacterGpuPostProducer;
    Identity:TObject;
    Id:QWord;
    Rows:TAvatarComputeRows;
    Layout:TCharacterPosePostLayout;
    JointCount:Integer;
    function Instance:TObject;
  end;
  TPostInput=class(TInterfacedObject,IPostInput)
    Owner:ICharacterGpuPostProducer;
    Identity:TObject;
    Profile:ICharacterGpuPostProfile;
    Hair,Motion:IInterface;
    Rows:TAvatarComputeRows;
    function Instance:TObject;
  end;
  TPostActors=array of TCharacterPosePostActor;
  TPostProducer=class(TInterfacedObject,ICharacterGpuPosePostPass,ICharacterGpuPostProducer)
  private
    FSource:string;FControlCount:Integer;FGeneration,FNextProfile:QWord;
    FProgram:Cardinal;FContext:TObject;FActorLocation:Integer;
    FBuffers:array[0..3]of Cardinal;FCapacity:array[0..3]of Int64;
    FProfileIds:array of QWord;FProfileRows:TAvatarComputeRows;FProfileUploaded:Boolean;
    procedure ContextClose(Sender:TObject);
    procedure EnsureProgram;
    procedure Upload(Index:Integer;Data:Pointer;Bytes:Int64);
  public
    constructor Create(const Source:string;Count:Integer;Generation:QWord);
    destructor Destroy;override;
    function CreateProfile(const Data:TBodyComputeProfile):ICharacterGpuPostProfile;
    function CreateInput(const Profile:ICharacterGpuPostProfile;
      const Frame:TBodyComputeFrame;const Face:TVector4;const HairInput:IInterface=nil;const MotionInput:IInterface=nil):IInterface;
    function Generation:QWord;
    procedure Update(PoseOutputBuffer:Cardinal;const Actors:array of TAvatarComputeActor;
      const Inputs:array of IInterface;out OutputBuffer:Cardinal;
      out ActorBaseRows:TCharacterGpuRowOffsets;out OutputRows:Integer);
  end;
function TPostProfile.Instance:TObject;
begin Result:=Self end;
function TPostInput.Instance:TObject;
begin Result:=Self end;
constructor TPostProducer.Create(const Source:string;Count:Integer;Generation:QWord);
begin
  inherited Create;
  if(Count<0)or(Generation=0)then raise EArgumentException.Create('Post producer metadata invalid');
  if(Count>0)and(Source='')then raise EArgumentException.Create('Post PSD source missing');
  FSource:=Source;FControlCount:=Count;FGeneration:=Generation;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;
destructor TPostProducer.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);ContextClose(nil);inherited;
end;
function TPostProducer.Generation:QWord;
begin Result:=FGeneration end;
function TPostProducer.CreateProfile(const Data:TBodyComputeProfile):ICharacterGpuPostProfile;
var P:TPostProfile;Base:LongWord;
begin
  P:=TPostProfile.Create;Result:=P;
  P.Owner:=Self;P.Identity:=Self;Inc(FNextProfile);P.Id:=FNextProfile;
  P.JointCount:=Data.JointCount;P.Layout:=CharacterPosePostLayout(Data,FControlCount);
  PackCharacterPosePostProfile(Data,P.Rows,Base);
end;
function TPostProducer.CreateInput(const Profile:ICharacterGpuPostProfile;
  const Frame:TBodyComputeFrame;const Face:TVector4;const HairInput:IInterface;const MotionInput:IInterface):IInterface;
var P:TPostProfile;Input:TPostInput;Base:LongWord;
begin
  if(Profile=nil)or not(Profile.Instance is TPostProfile)then
    raise EArgumentException.Create('Post profile unsupported');
  P:=TPostProfile(Profile.Instance);
  if P.Identity<>Self then raise EArgumentException.Create('Post profile generation/owner mismatch');
  Input:=TPostInput.Create;Result:=Input;Input.Owner:=Self;Input.Identity:=Self;Input.Profile:=Profile;Input.Hair:=HairInput;Input.Motion:=MotionInput;
  if MotionInput=nil then PackCharacterPosePostFrame(Frame,Face,Input.Rows,Base)
  else begin
    SetLength(Input.Rows,2+MotionDynamicCount(MotionInput));
    for Base:=0 to 3 do Input.Rows[1][Base]:=Face.Data[Base];
  end;
end;
procedure TPostProducer.ContextClose(Sender:TObject);
{$ifndef CHARACTER_NO_COMPUTE}var I:Integer;{$endif}
begin
  {$ifndef CHARACTER_NO_COMPUTE}
  if(Sender<>nil)and(FContext<>nil)and(FContext<>RenderContext)then Exit;
  if(FContext<>nil)and(FContext=RenderContext)then begin
    for I:=0 to 3 do if FBuffers[I]<>0 then glDeleteBuffers(1,@FBuffers[I]);
    { FProgram belongs to the context library, not this numeric body profile. }
  end;
  {$endif}
  FillChar(FBuffers,SizeOf(FBuffers),0);FillChar(FCapacity,SizeOf(FCapacity),0);
  FProgram:=0;FContext:=nil;FProfileUploaded:=False;
end;
procedure TPostProducer.EnsureProgram;
{$ifndef CHARACTER_NO_COMPUTE}var Reason:string;{$endif}
begin
  {$ifdef CHARACTER_NO_COMPUTE}
  raise EInvalidOperation.Create('GPU character post requires desktop OpenGL4.3');
  {$else}
  if not TAvatarGaitComputeGL.Supported(Reason)then raise EInvalidOperation.Create(Reason);
  if(FContext<>nil)and(FContext<>RenderContext)then raise EInvalidOperation.Create('GPU post context mismatch');
  if FProgram<>0 then Exit;
  if SizeOf(TCharacterPosePostActor)<>32 then raise EInvalidOperation.Create('GPU post ABI mismatch');
  FContext:=RenderContext;
  FProgram:=AcquireComputeProgram(CharacterPosePostShaderSource(FSource),'character pose post');
  FActorLocation:=glGetUniformLocation(FProgram,'actorCount');
  if FActorLocation<0 then begin FProgram:=0;raise EInvalidOperation.Create('Post actorCount uniform missing') end;
  {$endif}
end;
procedure TPostProducer.Upload(Index:Integer;Data:Pointer;Bytes:Int64);
{$ifndef CHARACTER_NO_COMPUTE}var Saved:Integer;{$endif}
begin
  {$ifndef CHARACTER_NO_COMPUTE}
  if FBuffers[Index]=0 then glGenBuffers(1,@FBuffers[Index]);
  glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@Saved);glBindBuffer(GL_SHADER_STORAGE_BUFFER,FBuffers[Index]);
  try
    if Bytes>FCapacity[Index]then begin glBufferData(GL_SHADER_STORAGE_BUFFER,Bytes,nil,GL_DYNAMIC_DRAW);FCapacity[Index]:=Bytes end;
    if(Bytes>0)and(Data<>nil)then glBufferSubData(GL_SHADER_STORAGE_BUFFER,0,Bytes,Data);
  finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,Saved) end;
  {$endif}
end;
procedure TPostProducer.Update(PoseOutputBuffer:Cardinal;const Actors:array of TAvatarComputeActor;
  const Inputs:array of IInterface;out OutputBuffer:Cardinal;
  out ActorBaseRows:TCharacterGpuRowOffsets;out OutputRows:Integer);
var I,J,N,At,RowsCount:Integer;View:IPostInput;Input:TPostInput;P:TPostProfile;
  Profiles:array of TPostProfile;ProfileIndex:array of Integer;Bases:array of Integer;
  InputViews:array of IPostInput;Frames:TAvatarComputeRows;PostActors:TPostActors;
  Changed:Boolean;HairInputs,MotionInputs:array of IInterface;HairBases,MotionBases,FrameBases:array of Integer;
  {$ifndef CHARACTER_NO_COMPUTE}
  OldProgram,OldBuffer,MaxGroups:Integer;Bindings:array[0..4]of Integer;
  Starts,Sizes:array[0..4]of Int64;
  {$endif}
begin
  OutputBuffer:=0;OutputRows:=0;ActorBaseRows:=nil;
  if Length(Inputs)<>Length(Actors)then raise EArgumentException.Create('Post batch input count mismatch');
  if Length(Actors)=0 then Exit;
  if PoseOutputBuffer=0 then raise EArgumentException.Create('Post pose buffer missing');
  EnsureProgram;SetLength(ActorBaseRows,Length(Actors));SetLength(PostActors,Length(Actors));
  SetLength(InputViews,Length(Actors));SetLength(ProfileIndex,Length(Actors));
  for I:=0 to High(Actors)do begin
    if not Supports(Inputs[I],IPostInput,View)then raise EArgumentException.Create('Post actor input missing');
    InputViews[I]:=View;Input:=TPostInput(View.Instance);
    if Input.Identity<>Self then raise EArgumentException.Create('Post actor owner/generation mismatch');
    P:=TPostProfile(Input.Profile.Instance);
    if Actors[I].Ops[3]<>LongWord(P.JointCount)then raise EArgumentException.Create('Post palette/profile order count mismatch');
    J:=0;while(J<Length(Profiles))and(Profiles[J]<>P)do Inc(J);
    if J=Length(Profiles)then begin N:=Length(Profiles);SetLength(Profiles,N+1);Profiles[N]:=P end;
    ProfileIndex[I]:=J;
  end;
  SetLength(Bases,Length(Profiles));RowsCount:=0;Changed:=Length(FProfileIds)<>Length(Profiles);
  for I:=0 to High(Profiles)do begin
    Bases[I]:=RowsCount;Inc(RowsCount,Length(Profiles[I].Rows));
    if not Changed then Changed:=FProfileIds[I]<>Profiles[I].Id;
  end;
  if Changed then begin
    SetLength(FProfileRows,RowsCount);SetLength(FProfileIds,Length(Profiles));
    for I:=0 to High(Profiles)do begin
      FProfileIds[I]:=Profiles[I].Id;
      if Length(Profiles[I].Rows)>0 then Move(Profiles[I].Rows[0],FProfileRows[Bases[I]],Length(Profiles[I].Rows)*16);
    end;
    FProfileUploaded:=False;
  end;
  SetLength(HairInputs,Length(Actors));SetLength(HairBases,Length(Actors));
  SetLength(MotionInputs,Length(Actors));SetLength(MotionBases,Length(Actors));SetLength(FrameBases,Length(Actors));
  for I:=0 to High(Actors)do begin
    Input:=TPostInput(InputViews[I].Instance);P:=Profiles[ProfileIndex[I]];
    At:=Length(Frames);SetLength(Frames,At+Length(Input.Rows));
    if Length(Input.Rows)>0 then Move(Input.Rows[0],Frames[At],Length(Input.Rows)*16);
    PostActors[I].Data[0]:=Bases[ProfileIndex[I]];PostActors[I].Data[1]:=At;
    PostActors[I].Data[2]:=Actors[I].Ops[2];PostActors[I].Data[3]:=Actors[I].Ops[3];
    ActorBaseRows[I]:=OutputRows;PostActors[I].OutputRange[0]:=OutputRows;
    PostActors[I].OutputRange[1]:=P.Layout.BodyRows;PostActors[I].OutputRange[2]:=FControlCount;
    PostActors[I].OutputRange[3]:=0;
    if P.Layout.TotalRows>High(Integer)-OutputRows then raise EArgumentException.Create('Post output size overflow');
    HairInputs[I]:=Input.Hair;HairBases[I]:=OutputRows+P.Layout.TotalRows;
    MotionInputs[I]:=Input.Motion;MotionBases[I]:=OutputRows+P.Layout.TotalRows+HairPointCount;FrameBases[I]:=At;
    Inc(OutputRows,P.Layout.TotalRows);
    if(Input.Hair<>nil)or(Input.Motion<>nil)then Inc(OutputRows,HairPointCount);
    if Input.Motion<>nil then Inc(OutputRows,CharacterMotionOutputRows);
  end;
  {$ifndef CHARACTER_NO_COMPUTE}
  glGetIntegeri_v(GL_MAX_COMPUTE_WORK_GROUP_COUNT,0,@MaxGroups);
  if(Length(Actors)+31)div 32>MaxGroups then raise EArgumentException.Create('Post batch too large');
  if not FProfileUploaded then begin Upload(0,@FProfileRows[0],Int64(Length(FProfileRows))*16);FProfileUploaded:=True end;
  Upload(1,@Frames[0],Int64(Length(Frames))*16);Upload(2,@PostActors[0],Int64(Length(PostActors))*SizeOf(TCharacterPosePostActor));
  Upload(3,nil,Int64(OutputRows)*16);
  DispatchMotionGpu(MotionInputs,MotionBases,FrameBases,FBuffers[3],FBuffers[1]);
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  for I:=0 to 4 do begin
    glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,I,@Bindings[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,I,@Starts[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,I,@Sizes[I]);
  end;
  try
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);glUseProgram(FProgram);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,FBuffers[0]);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,1,FBuffers[1]);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER,2,PoseOutputBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,3,FBuffers[2]);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,4,FBuffers[3]);
    glUniform1ui(FActorLocation,Length(Actors));glDispatchCompute((Length(Actors)+31)div 32,1,1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT);
    OutputBuffer:=FBuffers[3];
  finally
    for I:=0 to 4 do if(Bindings[I]<>0)and(Sizes[I]>0)then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,I,Bindings[I],Starts[I],Sizes[I])
      else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,Bindings[I]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);glUseProgram(OldProgram);
  end;
  {$endif}
  DispatchHairGpu(HairInputs,HairBases,OutputBuffer);
end;
function CreateCharacterGpuPostProducer(const AuthoredPsdWeights:string;
  PsdControlCount:Integer;Generation:QWord):ICharacterGpuPostProducer;
begin Result:=TPostProducer.Create(AuthoredPsdWeights,PsdControlCount,Generation) end;
end.

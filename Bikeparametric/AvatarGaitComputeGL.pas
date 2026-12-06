unit AvatarGaitComputeGL;
{$mode objfpc}{$H+}
{$if defined(ANDROID) or defined(OpenGLES) or defined(WASI) or defined(CASTLE_WEBASSEMBLY)}
 {$define AVATAR_NO_COMPUTE}
{$endif}
interface
uses Classes,SysUtils,AvatarGaitCompute;
type
  TAvatarComputeActors=array of TAvatarComputeActor;
  TAvatarComputeOperations=array of TAvatarComputeOperation;
  TAvatarComputeDispatchStats=record
    Dispatches,Actors,InputBytes:QWord;
  end;
  { One GL-context owner. Create without GL is allowed; upload/dispatch requires
    its current desktop GL4.3 context. Context close invalidates every handle.
    Caller must re-upload immutable rows after recreation. No implicit readback. }
  TAvatarGaitComputeGL=class
  private
    FProgram:Cardinal;
    FBuffers:array[0..3]of Cardinal;
    FCapacity:array[0..3]of Int64;
    FContext:TObject;
    FActorCountLocation:Integer;
    FRigRowCount,FOutputRowCount:Integer;
    FStats:TAvatarComputeDispatchStats;
    function GetOutputBuffer:Cardinal;
    procedure ContextClose(Sender:TObject);
    procedure EnsureProgram;
    procedure UploadBuffer(Index:Integer;Data:Pointer;Bytes:Int64);
  public
    constructor Create;
    destructor Destroy;override;
    class function Supported(out Reason:string):Boolean;
    procedure UploadRig(const Rows:TAvatarComputeRows);
    { Actor output bases must be sorted and non-overlapping. }
    procedure Dispatch(const Actors:array of TAvatarComputeActor;
      const Operations:array of TAvatarComputeOperation;OutputRows:Integer);
    { GPU copy only, e.g. destination texture buffer/PBO. Caller owns destination. }
    procedure CopyOutputToBuffer(Destination:Cardinal;DestinationByteOffset:Int64=0);
    { Explicit blocking diagnostic API; NEVER called by production Dispatch. }
    procedure ReadOutputDiagnostic(out Rows:TAvatarComputeRows);
    property OutputBuffer:Cardinal read GetOutputBuffer;
    property OutputRowCount:Integer read FOutputRowCount;
    property Stats:TAvatarComputeDispatchStats read FStats;
  end;
implementation
uses CastleApplicationProperties,CastleRenderContext,CastleComputeProgramCache
  {$ifndef AVATAR_NO_COMPUTE},CastleGL{$endif};
constructor TAvatarGaitComputeGL.Create;
begin
  inherited Create;
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;
destructor TAvatarGaitComputeGL.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  ContextClose(nil);inherited;
end;
class function TAvatarGaitComputeGL.Supported(out Reason:string):Boolean;
{$ifndef AVATAR_NO_COMPUTE}var Major,Minor:Integer;{$endif}
begin
  Result:=False;Reason:='Avatar pose requires desktop OpenGL 4.3';
  {$ifndef AVATAR_NO_COMPUTE}
  if(RenderContext=nil)or not Assigned(glDispatchCompute)or
    not Assigned(glBindBufferBase)or not Assigned(glGetInteger64i_v)or
    not Assigned(glMemoryBarrier)or not Assigned(glCopyBufferSubData)then Exit;
  glGetIntegerv(GL_MAJOR_VERSION,@Major);glGetIntegerv(GL_MINOR_VERSION,@Minor);
  if(Major<4)or((Major=4)and(Minor<3))then Exit;
  Result:=True;Reason:='';
  {$endif}
end;
function TAvatarGaitComputeGL.GetOutputBuffer:Cardinal;
begin Result:=FBuffers[3] end;
procedure TAvatarGaitComputeGL.ContextClose(Sender:TObject);
{$ifndef AVATAR_NO_COMPUTE}var I:Integer;{$endif}
begin
  {$ifndef AVATAR_NO_COMPUTE}
  if(Sender<>nil)and(FContext<>nil)and(FContext<>RenderContext)then Exit;
  { Never delete names in an unrelated context. Its context destruction frees
    abandoned native objects; correct usage destroys this owner while current. }
  if(FContext<>nil)and(FContext=RenderContext)then begin
    for I:=0 to 3 do if FBuffers[I]<>0 then glDeleteBuffers(1,@FBuffers[I]);
    { The context library owns the program; this profile owns only buffers. }
  end;
  {$endif}
  FillChar(FBuffers,SizeOf(FBuffers),0);FillChar(FCapacity,SizeOf(FCapacity),0);
  FProgram:=0;FContext:=nil;FRigRowCount:=0;FOutputRowCount:=0;
end;
procedure TAvatarGaitComputeGL.EnsureProgram;
{$ifndef AVATAR_NO_COMPUTE}
var Reason:string;
{$endif}
begin
  {$ifdef AVATAR_NO_COMPUTE}
  raise EInvalidOperation.Create('Avatar compute not supported on this backend');
  {$else}
  if not Supported(Reason)then raise EInvalidOperation.Create(Reason);
  if(FContext<>nil)and(FContext<>RenderContext)then
    raise EInvalidOperation.Create('Avatar compute owner used in another GL context');
  if FProgram<>0 then Exit;
  if(SizeOf(TAvatarComputeActor)<>176)or(SizeOf(TAvatarComputeOperation)<>48)or
    (SizeOf(TAvatarComputeVec4)<>16)then
    raise EInvalidOperation.Create('Avatar compute ABI layout mismatch');
  FContext:=RenderContext;
  FProgram:=AcquireComputeProgram(AvatarGaitComputeShaderSource,'character gait');
  FActorCountLocation:=glGetUniformLocation(FProgram,'actorCount');
  if FActorCountLocation<0 then begin
    FProgram:=0;
    raise EInvalidOperation.Create('Avatar compute actorCount missing');
  end;
  {$endif}
end;
procedure TAvatarGaitComputeGL.UploadBuffer(Index:Integer;Data:Pointer;Bytes:Int64);
{$ifndef AVATAR_NO_COMPUTE}var Saved:Integer;{$endif}
begin
  {$ifndef AVATAR_NO_COMPUTE}
  if FBuffers[Index]=0 then glGenBuffers(1,@FBuffers[Index]);
  glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@Saved);
  glBindBuffer(GL_SHADER_STORAGE_BUFFER,FBuffers[Index]);
  try
    if Bytes>FCapacity[Index]then begin
      glBufferData(GL_SHADER_STORAGE_BUFFER,Bytes,nil,GL_DYNAMIC_DRAW);
      FCapacity[Index]:=Bytes;
    end;
    if(Bytes>0)and(Data<>nil)then glBufferSubData(GL_SHADER_STORAGE_BUFFER,0,Bytes,Data);
  finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,Saved) end;
  {$endif}
end;
procedure TAvatarGaitComputeGL.UploadRig(const Rows:TAvatarComputeRows);
begin
  EnsureProgram;
  if Length(Rows)=0 then raise EArgumentException.Create('Empty avatar compute rig rows');
  UploadBuffer(0,@Rows[0],Int64(Length(Rows))*16);FRigRowCount:=Length(Rows);
  Inc(FStats.InputBytes,QWord(Length(Rows))*16);
end;
procedure TAvatarGaitComputeGL.Dispatch(const Actors:array of TAvatarComputeActor;
  const Operations:array of TAvatarComputeOperation;OutputRows:Integer);
{$ifndef AVATAR_NO_COMPUTE}
var I,OldProgram,OldBuffer,MaxGroups,Groups:Integer;A:TAvatarComputeActor;
  Bindings:array[0..3]of Integer;Starts,Sizes:array[0..3]of Int64;
  Need,PreviousEnd:QWord;
{$endif}
begin
  EnsureProgram;
  {$ifndef AVATAR_NO_COMPUTE}
  if Length(Actors)=0 then begin FOutputRowCount:=0;Exit end;
  if(FRigRowCount=0)or(OutputRows<=0)then raise EArgumentException.Create('Avatar compute inputs absent');
  PreviousEnd:=0;
  for I:=0 to High(Actors)do begin
    A:=Actors[I];
    if(A.Rig[1]=0)or(A.Rig[1]>AvatarPoseComputeMaxJoints)or
      (QWord(A.Rig[0])+QWord(A.Rig[1])*AvatarPoseRigJointRows>QWord(FRigRowCount))or
      (QWord(A.Rig[2])+A.Rig[1]>QWord(FRigRowCount))or
      (QWord(A.Rig[3])+QWord(A.Ops[3])*AvatarPosePaletteRows>QWord(FRigRowCount))then
      raise EArgumentException.Create('Avatar compute rig/palette range invalid');
    Need:=QWord(A.Ops[2])+1+QWord(A.Ops[3])*AvatarPoseOutputJointRows;
    if A.Ops[1]=AvatarPoseComputeGaitMode then begin
      Inc(Need,AvatarPoseGaitFrameRows);
      if(QWord(A.Ops[0])+AvatarPoseGaitFixedRows+A.Rig[1]>QWord(FRigRowCount))or
        not(A.ModelOffset[3]>=0)or not(A.ModelOffset[3]<1)then
        raise EArgumentException.Create('Avatar compute gait range/phase invalid');
    end else if QWord(A.Ops[0])+A.Ops[1]>QWord(Length(Operations))then
      raise EArgumentException.Create('Avatar compute operation range invalid');
    if(Need>QWord(OutputRows))or(QWord(A.Ops[2])<PreviousEnd)then
      raise EArgumentException.Create('Avatar compute output range invalid/overlapping');
    PreviousEnd:=Need;
  end;
  Groups:=(Length(Actors)+31)div 32;
  glGetIntegeri_v(GL_MAX_COMPUTE_WORK_GROUP_COUNT,0,@MaxGroups);
  if Groups>MaxGroups then raise EArgumentException.Create('Avatar compute batch too large');
  UploadBuffer(1,@Actors[0],Int64(Length(Actors))*SizeOf(TAvatarComputeActor));
  if Length(Operations)>0 then UploadBuffer(2,@Operations[0],Int64(Length(Operations))*SizeOf(TAvatarComputeOperation))
  else UploadBuffer(2,nil,16);
  UploadBuffer(3,nil,Int64(OutputRows)*16);
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  for I:=0 to 3 do begin
    glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,I,@Bindings[I]);
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,I,@Starts[I]);
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,I,@Sizes[I]);
  end;
  try
    glUseProgram(FProgram);
    for I:=0 to 3 do glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,FBuffers[I]);
    glUniform1ui(FActorCountLocation,Length(Actors));glDispatchCompute(Groups,1,1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT or
      GL_BUFFER_UPDATE_BARRIER_BIT or GL_VERTEX_ATTRIB_ARRAY_BARRIER_BIT);
    FOutputRowCount:=OutputRows;Inc(FStats.Dispatches);Inc(FStats.Actors,Length(Actors));
    Inc(FStats.InputBytes,QWord(Length(Actors))*SizeOf(TAvatarComputeActor)+QWord(Length(Operations))*SizeOf(TAvatarComputeOperation));
  finally
    for I:=0 to 3 do
      if(Bindings[I]<>0)and(Sizes[I]>0)then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,I,Bindings[I],Starts[I],Sizes[I])
      else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,Bindings[I]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);glUseProgram(OldProgram);
  end;
  {$endif}
end;
procedure TAvatarGaitComputeGL.CopyOutputToBuffer(Destination:Cardinal;DestinationByteOffset:Int64);
{$ifndef AVATAR_NO_COMPUTE}var OldRead,OldWrite:Integer;{$endif}
begin
  EnsureProgram;
  {$ifndef AVATAR_NO_COMPUTE}
  if(Destination=0)or(Destination=FBuffers[3])or(DestinationByteOffset<0)then
    raise EArgumentException.Create('Avatar compute output destination invalid');
  if FOutputRowCount=0 then Exit;
  glGetIntegerv(GL_COPY_READ_BUFFER_BINDING,@OldRead);glGetIntegerv(GL_COPY_WRITE_BUFFER_BINDING,@OldWrite);
  try
    glBindBuffer(GL_COPY_READ_BUFFER,FBuffers[3]);glBindBuffer(GL_COPY_WRITE_BUFFER,Destination);
    glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,0,DestinationByteOffset,Int64(FOutputRowCount)*16);
    glMemoryBarrier(GL_TEXTURE_FETCH_BARRIER_BIT or GL_VERTEX_ATTRIB_ARRAY_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT);
  finally glBindBuffer(GL_COPY_READ_BUFFER,OldRead);glBindBuffer(GL_COPY_WRITE_BUFFER,OldWrite) end;
  {$endif}
end;
procedure TAvatarGaitComputeGL.ReadOutputDiagnostic(out Rows:TAvatarComputeRows);
{$ifndef AVATAR_NO_COMPUTE}var Saved:Integer;{$endif}
begin
  EnsureProgram;SetLength(Rows,FOutputRowCount);
  {$ifndef AVATAR_NO_COMPUTE}
  if FOutputRowCount=0 then Exit;
  if not Assigned(glGetBufferSubData)then raise EInvalidOperation.Create('Avatar diagnostic readback unavailable');
  glGetIntegerv(GL_COPY_READ_BUFFER_BINDING,@Saved);glBindBuffer(GL_COPY_READ_BUFFER,FBuffers[3]);
  try glGetBufferSubData(GL_COPY_READ_BUFFER,0,Int64(FOutputRowCount)*16,@Rows[0])
  finally glBindBuffer(GL_COPY_READ_BUFFER,Saved) end;
  {$endif}
end;
end.

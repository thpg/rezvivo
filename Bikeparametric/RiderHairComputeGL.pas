unit RiderHairComputeGL;
{$mode objfpc}{$H+}
{$if defined(ANDROID) or defined(OpenGLES) or defined(WASI) or defined(CASTLE_WEBASSEMBLY)}
 {$define HAIR_NO_COMPUTE}
{$endif}
interface
uses Classes,SysUtils,Math,CastleVectors,AvatarGaitCompute,RiderHairData,RiderHairPhysics;
const HairGpuInputRows=13;HairGpuHeaderRows=9;
  HairGpuStateRows=HairGpuHeaderRows+HairPointCount*3;
  HairGpuProfileRows=HairPointCount*3;
type
  IHairGpuState=interface
    ['{63544C7D-C627-4077-A12A-3A2D8552D3FD}']
    function Instance:TObject;
  end;
  IHairGpuInput=interface
    ['{831AF2D5-A823-4CBD-9FEA-B821B4DBEC62}']
    function Instance:TObject;
  end;
function CreateHairGpuState(const Profile:THairPhysicsProfile;
  const State:THairMotionState;TickAccum,Detail:Single):IHairGpuState;
{ Rows[0] is owned by the provider. Remaining rows use the documented shader
  input ABI; all rows copied into an immutable draw packet. }
function CreateHairGpuInput(const State:IHairGpuState;const Rows:TAvatarComputeRows):IInterface;
procedure DispatchHairGpu(const Inputs:array of IInterface;
  const OutputBases:array of Integer;OutputBuffer:Cardinal);
{ Explicit history transition/diagnostic only. Never called by dispatch. }
procedure ReadHairGpuState(const State:IHairGpuState;out Motion:THairMotionState;
  out TickAccum,Detail:Single);
procedure ReadHairGpuTorso(const State:IHairGpuState;out A,B:TVector3;out Radius:Single);
procedure ResetHairGpuTorso(const State:IHairGpuState;const A,B:TVector3;Radius:Single);
procedure ResetHairGpuState(const State:IHairGpuState;const Motion:THairMotionState;
  TickAccum,Detail:Single);
function HairGpuCanSubmit(const State:IHairGpuState):Boolean;
function PrepareHairGpuProgram(Wait:Boolean=True):Boolean;
implementation
uses CastleComputeProgramCache,CastleLog,CastleApplicationProperties,CastleRenderContext
 {$ifndef HAIR_NO_COMPUTE},CastleGL,CastleGLVersion{$endif};
type
  THairManager=class;
  THairPending=record
    Serial:Cardinal;Rows:TAvatarComputeRows;InputObject:TObject;
  end;
  THairState=class(TInterfacedObject,IHairGpuState)
    Manager:THairManager;Slot:Integer;Serial:Cardinal;Dirty:Boolean;
    Seed:TAvatarComputeRows;Profile:THairPhysicsProfile;
    Pending:array of THairPending;
    Submitted:Cardinal;
    function Instance:TObject;
    destructor Destroy;override;
  end;
  THairInput=class(TInterfacedObject,IHairGpuInput)
    State:IHairGpuState;Rows:TAvatarComputeRows;Serial:Cardinal;
    CacheSlot:Integer;Cached,RecoveredOnly:Boolean;
    constructor Create;
    destructor Destroy;override;
    function Instance:TObject;
  end;
  THairManager=class
    States,RetainedInputs:TList;Closing:Boolean;Failed:string;Profiles:TAvatarComputeRows;ProfilesDirty:Boolean;
    ProgramId,ProfileBuffer,StateBuffer,InputBuffer,CacheBuffer:Cardinal;
    CacheBytes:Int64;CacheSeed:TAvatarComputeRows;
    StateBytes:Int64;Context:TObject;ActorLocation:Integer;
    constructor Create;
    destructor Destroy;override;
    procedure ContextClose(Sender:TObject);
    function Ensure(Wait:Boolean=True):Boolean;
    procedure RecoverState(S:THairState);
    procedure ReadState(S:THairState;Capture:Boolean=True);
    procedure DispatchAll(const Inputs:array of IInterface;const Bases:array of Integer;OutputBuffer:Cardinal);
    procedure Dispatch(const Inputs:array of IInterface;const Bases:array of Integer;OutputBuffer:Cardinal);
  end;
var Manager:THairManager=nil;
function HairShader:AnsiString;forward;
function THairState.Instance:TObject;begin Result:=Self end;
function THairInput.Instance:TObject;begin Result:=Self end;
constructor THairInput.Create;
begin inherited Create;CacheSlot:=-1 end;
destructor THairInput.Destroy;
var S:THairState;I:Integer;
begin
  if State<>nil then begin
    S:=THairState(State.Instance);
    for I:=0 to High(S.Pending)do if S.Pending[I].InputObject=Self then S.Pending[I].InputObject:=nil;
    if S.Manager<>nil then if(CacheSlot>=0)and(CacheSlot<S.Manager.RetainedInputs.Count)and
      (S.Manager.RetainedInputs[CacheSlot]=Pointer(Self))then S.Manager.RetainedInputs[CacheSlot]:=nil;
  end;
  inherited;
end;
destructor THairState.Destroy;
begin if Manager<>nil then Manager.States[Slot]:=nil;inherited end;
constructor THairManager.Create;
begin inherited Create;States:=TList.Create;RetainedInputs:=TList.Create;ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose) end;
destructor THairManager.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);ContextClose(nil);
  for I:=0 to States.Count-1 do if States[I]<>nil then THairState(States[I]).Manager:=nil;
  RetainedInputs.Free;States.Free;inherited;
end;
procedure THairManager.RecoverState(S:THairState);
var Motion:THairMotionState;Physics:TRiderHairPhysics;Rows:TAvatarComputeRows;
  I,J,C,R,Lod,Quality:Integer;Committed:Cardinal;TickAccum,Detail,Dt,Pixels,NewDetail:Single;
  Frame:TMatrix4;Gravity,Wind,Travel,A,B:TVector3;Radius:Single;
  {$ifndef HAIR_NO_COMPUTE}OldBuffer,BufferSize:Integer;{$endif}
begin
  {$ifndef HAIR_NO_COMPUTE}
  if not S.Dirty then begin
    if(StateBuffer=0)or(Context=nil)or(Context<>RenderContext)then
      raise EInvalidOperation.Create('Cannot recover committed GPU history after unsaved context loss');
    glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
    try
      glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
      glGetBufferParameteriv(GL_SHADER_STORAGE_BUFFER,GL_BUFFER_SIZE,@BufferSize);
      if Int64(BufferSize)<Int64(S.Slot+1)*HairGpuStateRows*16 then
        raise EInvalidOperation.Create('Committed GPU history buffer is incomplete');
      glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
      glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(S.Slot)*HairGpuStateRows*16,HairGpuStateRows*16,@S.Seed[0]);
      if glGetError()<>GL_NO_ERROR then raise EInvalidOperation.Create('Cannot read committed GPU history');
    finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
  end;
  {$else}
  if not S.Dirty then raise EInvalidOperation.Create('Committed GPU history unavailable');
  {$endif}

  Move(S.Seed[8][0],Committed,4);
  Motion:=Default(THairMotionState);Motion.Valid:=S.Seed[0][0]<>0;
  Motion.Time:=S.Seed[0][1];Motion.Remainder:=S.Seed[0][2];Motion.LastSpeed:=S.Seed[0][3];
  Motion.StepSeconds:=S.Seed[1][0];Motion.DetailLevel:=Round(S.Seed[1][1]);
  TickAccum:=S.Seed[1][2];Detail:=S.Seed[1][3];
  for C:=0 to 3 do for R:=0 to 3 do Motion.Frame.Data[C,R]:=S.Seed[2+C][R];
  for I:=0 to HairPointCount-1 do for C:=0 to 2 do begin
    Motion.Position[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3][C];
    Motion.Previous[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3+1][C];
    Motion.Velocity[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3+2][C];
  end;
  for C:=0 to 2 do begin A.Data[C]:=S.Seed[6][C];B.Data[C]:=S.Seed[7][C]end;Radius:=S.Seed[6][3];
  Physics:=TRiderHairPhysics.Create;
  try
    Physics.ImportProfile(S.Profile);Physics.Restore(Motion);Physics.SetTorso(A,B,Radius);
    for J:=0 to High(S.Pending)do if Integer(S.Pending[J].Serial-Committed)>0 then begin
      Rows:=S.Pending[J].Rows;Dt:=Rows[1][0];Lod:=Round(Rows[1][3]);
      if Rows[2][3]<>0 then begin
        for C:=0 to 2 do begin A.Data[C]:=Rows[3][C];B.Data[C]:=Rows[4][C]end;
        Radius:=Rows[3][3];Physics.SetTorso(A,B,Radius);
      end;
      if Rows[1][2]>0 then begin
        Quality:=EnsureRange(Round(Rows[2][0]),0,3);
        case Quality of 0:Pixels:=Rows[1][2]*0.40;1:Pixels:=Rows[1][2]*0.65;
          2:Pixels:=Rows[1][2];else Pixels:=Rows[1][2]*1.5 end;
        NewDetail:=EnsureRange((Pixels-30)/100,0,1);if Quality=0 then NewDetail:=0;
        if Abs(NewDetail-Detail)>0.025 then Detail:=NewDetail;
      end;
      if(Dt>0)and(Rows[2][1]<>0)and(Rows[2][2]<>0)then begin
        Physics.SetDetail(Lod);TickAccum:=TickAccum+Dt;
        if(Lod<2)or(TickAccum>=1/30)then begin
          for C:=0 to 3 do for R:=0 to 3 do Frame.Data[C,R]:=Rows[8+C][R];
          for C:=0 to 2 do begin Gravity.Data[C]:=Rows[5][C];Wind.Data[C]:=Rows[6][C];Travel.Data[C]:=Rows[7][C]end;
          Physics.Advance(TickAccum,Frame,Gravity,Wind,Travel,Rows[1][1]);TickAccum:=0;
        end;
      end;
      Committed:=S.Pending[J].Serial;
    end;
    Motion:=Physics.State;
  finally Physics.Free end;
  for J:=0 to High(S.Pending)do if S.Pending[J].InputObject<>nil then
    if not THairInput(S.Pending[J].InputObject).Cached then THairInput(S.Pending[J].InputObject).RecoveredOnly:=True;
  S.Pending:=nil;
  ResetHairGpuState(S as IHairGpuState,Motion,TickAccum,Detail);
  ResetHairGpuTorso(S as IHairGpuState,A,B,Radius);
end;
procedure THairManager.ReadState(S:THairState;Capture:Boolean);
{$ifndef HAIR_NO_COMPUTE}var OldBuffer:Integer;SavedBinding:Boolean;Scratch:Cardinal;V:THairInput;Inputs:array of IInterface;Bases:array of Integer;{$endif}
begin
  if Failed<>'' then begin RecoverState(S);Exit end;
 {$ifndef HAIR_NO_COMPUTE}
  if Length(S.Pending)>0 then begin
    Scratch:=0;SavedBinding:=False;
    try
      try
        Ensure;
        glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);SavedBinding:=True;
        glGenBuffers(1,@Scratch);glBindBuffer(GL_SHADER_STORAGE_BUFFER,Scratch);
        glBufferData(GL_SHADER_STORAGE_BUFFER,HairPointCount*16,nil,GL_STREAM_DRAW);
        if glGetError()<>GL_NO_ERROR then raise EInvalidOperation.Create('GPU recovery scratch allocation failed');
        SetLength(Inputs,1);SetLength(Bases,1);V:=THairInput.Create;V.State:=S as IHairGpuState;
        V.Serial:=S.Pending[High(S.Pending)].Serial;V.Rows:=S.Pending[High(S.Pending)].Rows;Inputs[0]:=V;Bases[0]:=0;
        DispatchAll(Inputs,Bases,Scratch);
      finally
        if SavedBinding then glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);
        if Scratch<>0 then glDeleteBuffers(1,@Scratch);
      end;
    except
      on E:Exception do begin
        if Failed='' then begin Failed:=E.ClassName+': '+E.Message;WritelnLog('GPU state recovery',Failed)end;
        RecoverState(S);
      end;
    end;
  end;
  if not Capture or(S.Dirty)or(StateBuffer=0)or(Context<>RenderContext)then Exit;
  glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  try glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(S.Slot)*HairGpuStateRows*16,HairGpuStateRows*16,@S.Seed[0]);
  finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
 {$endif}
end;
procedure THairManager.ContextClose(Sender:TObject);
var I:Integer;S:THairState;
 {$ifndef HAIR_NO_COMPUTE}OldBuffer:Integer;AllStates:TAvatarComputeRows;{$endif}
begin
 {$ifndef HAIR_NO_COMPUTE}
  if(Sender<>nil)and(Context<>nil)and(Context<>RenderContext)then Exit;
  if(Context<>nil)and(Context=RenderContext)then begin
    Closing:=True;
    try
      for I:=0 to States.Count-1 do if States[I]<>nil then ReadState(THairState(States[I]),False);
      glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
      try
        if(Failed='')and(StateBuffer<>0)and(StateBytes>0)and(States.Count>0)then begin
          SetLength(AllStates,Min(Int64(States.Count)*HairGpuStateRows,StateBytes div 16));
          glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
          glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
          glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,Int64(Length(AllStates))*16,@AllStates[0]);
          for I:=0 to States.Count-1 do if States[I]<>nil then begin
            S:=THairState(States[I]);
            if not S.Dirty then begin
              if Int64(I+1)*HairGpuStateRows>Length(AllStates)then raise EInvalidOperation.Create('Committed GPU state exceeds allocated slab');
              Move(AllStates[I*HairGpuStateRows],S.Seed[0],HairGpuStateRows*16);
            end;
          end;
        end;
        if(CacheBuffer<>0)and(CacheBytes>0)then begin
          SetLength(CacheSeed,CacheBytes div 16);glBindBuffer(GL_SHADER_STORAGE_BUFFER,CacheBuffer);
          glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,CacheBytes,@CacheSeed[0]);
        end;
      finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
    finally Closing:=False end;

    if ProfileBuffer<>0 then glDeleteBuffers(1,@ProfileBuffer);
    if StateBuffer<>0 then glDeleteBuffers(1,@StateBuffer);
    if InputBuffer<>0 then glDeleteBuffers(1,@InputBuffer);
    if CacheBuffer<>0 then glDeleteBuffers(1,@CacheBuffer);
  end;
 {$endif}
  ProgramId:=0;ProfileBuffer:=0;StateBuffer:=0;InputBuffer:=0;CacheBuffer:=0;CacheBytes:=0;StateBytes:=0;Context:=nil;ProfilesDirty:=True;Failed:='';
  for I:=0 to States.Count-1 do if States[I]<>nil then begin S:=THairState(States[I]);S.Dirty:=True end;
end;
function PrepareHairGpuProgram(Wait:Boolean):Boolean;
begin
  if Manager=nil then Manager:=THairManager.Create;
  Result:=Manager.Ensure(Wait);
end;

function THairManager.Ensure(Wait:Boolean):Boolean;
{$ifndef HAIR_NO_COMPUTE}var Source:AnsiString;{$endif}
begin
 {$ifdef HAIR_NO_COMPUTE}
  raise EInvalidOperation.Create('Hair compute requires desktop GL4.3');
 {$else}
  if(Context<>nil)and(Context<>RenderContext)then raise EInvalidOperation.Create('Hair compute context mismatch');
  if ProgramId<>0 then Exit(True);
  if(RenderContext=nil)or(GLVersion=nil)or not GLVersion.AtLeast(4,3)then raise EInvalidOperation.Create('Hair compute requires desktop GL4.3');
  Source:=HairShader;
  if not Wait and not PrepareComputeProgram(Source,'RiderHairComputeGL') then Exit(False);
  ProgramId:=AcquireComputeProgram(Source,'RiderHairComputeGL');
  Context:=RenderContext;
  ActorLocation:=glGetUniformLocation(ProgramId,'actorCount');
  glGenBuffers(1,@ProfileBuffer);glGenBuffers(1,@StateBuffer);
  glGenBuffers(1,@InputBuffer);glGenBuffers(1,@CacheBuffer);
  Result:=True;
 {$endif}
end;
procedure THairManager.DispatchAll(const Inputs:array of IInterface;const Bases:array of Integer;OutputBuffer:Cardinal);
var Commands:array of array of IInterface;Wave:array of IInterface;
  I,J,N,Round,MaxRounds:Integer;View:IHairGpuInput;V,Cmd:THairInput;S:THairState;
begin
  if Failed<>'' then raise EInvalidOperation.Create('GPU state disabled after failure: '+Failed);
  try
  if Length(Inputs)<>Length(Bases)then raise EArgumentException.Create('Hair output count mismatch');
  SetLength(Commands,Length(Inputs));MaxRounds:=1;
  for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
    if not Supports(Inputs[I],IHairGpuInput,View)then raise EArgumentException.Create('Invalid hair input');
    V:=THairInput(View.Instance);S:=THairState(V.State.Instance);
    if not V.Cached then
    for J:=0 to High(S.Pending)do if(Integer(S.Pending[J].Serial-S.Submitted)>0)and
      (Integer(V.Serial-S.Pending[J].Serial)>=0)then begin
      N:=Length(Commands[I]);SetLength(Commands[I],N+1);
      if S.Pending[J].InputObject<>nil then Commands[I][N]:=THairInput(S.Pending[J].InputObject)as IHairGpuInput
      else begin
        Cmd:=THairInput.Create;Cmd.State:=V.State;Cmd.Serial:=S.Pending[J].Serial;Cmd.Rows:=S.Pending[J].Rows;Commands[I][N]:=Cmd;
      end;
    end;
    if Length(Commands[I])=0 then begin SetLength(Commands[I],1);Commands[I][0]:=Inputs[I]end;
    MaxRounds:=Max(MaxRounds,Length(Commands[I]));
  end;
  SetLength(Wave,Length(Inputs));
  for Round:=0 to MaxRounds-1 do begin
    for I:=0 to High(Wave)do begin Wave[I]:=nil;if Round<Length(Commands[I])then Wave[I]:=Commands[I][Round]end;
    Dispatch(Wave,Bases,OutputBuffer);
  end;
  except
    on E:Exception do begin
      if Failed='' then begin Failed:=E.ClassName+': '+E.Message;WritelnLog('GPU state recovery',Failed)end;
      raise;
    end;
  end;
end;
procedure THairManager.Dispatch(const Inputs:array of IInterface;const Bases:array of Integer;OutputBuffer:Cardinal);
var I,J,K,N:Integer;Rows:TAvatarComputeRows;V,OtherView:IHairGpuInput;Input,Other:THairInput;S:THairState;
  Duplicate:array of Integer;
 {$ifndef HAIR_NO_COMPUTE}
 OldProgram,OldBuffer,MaxGroups:Integer;OldBindings:array[0..4]of Integer;
 Starts,Sizes:array[0..4]of Int64;NeedBytes,SourceBytes,DestinationBytes:Int64;NewBuffer,GlError:Cardinal;
 ReadBuffer,WriteBuffer:Integer;
 {$endif}
begin
  if Length(Inputs)<>Length(Bases)then raise EArgumentException.Create('Hair output count mismatch');
  N:=0;for I:=0 to High(Inputs)do if Inputs[I]<>nil then Inc(N);if N=0 then Exit;
  if OutputBuffer=0 then raise EArgumentException.Create('Hair output buffer missing');
  Ensure;SetLength(Rows,N*HairGpuInputRows);SetLength(Duplicate,Length(Inputs));
  for I:=0 to High(Duplicate)do Duplicate[I]:=-1;N:=0;
  for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
    if not Supports(Inputs[I],IHairGpuInput,V)then raise EArgumentException.Create('Invalid hair compute input');
    Input:=THairInput(V.Instance);S:=THairState(Input.State.Instance);
    if Input.RecoveredOnly then raise EInvalidOperation.Create('GPU packet output was not generated before CPU recovery');
    if S.Manager<>Self then raise EArgumentException.Create('Hair state belongs to another context owner');
    if Bases[I]<0 then raise EArgumentException.Create('Hair output base invalid');
    for K:=0 to I-1 do if Inputs[K]<>nil then begin
      Supports(Inputs[K],IHairGpuInput,OtherView);Other:=THairInput(OtherView.Instance);
      if not Other.Cached and(Other.State=Input.State)and(Other.Serial=Input.Serial)then begin Duplicate[I]:=K;Break end;
    end;
    if Input.CacheSlot<0 then begin
      Input.CacheSlot:=RetainedInputs.IndexOf(nil);
      if Input.CacheSlot<0 then Input.CacheSlot:=RetainedInputs.Add(Input)else RetainedInputs[Input.CacheSlot]:=Input;
    end;
    if Duplicate[I]>=0 then Continue;
    for J:=0 to HairGpuInputRows-1 do Rows[N*HairGpuInputRows+J]:=Input.Rows[J];
    Move(S.Slot,Rows[N*HairGpuInputRows][0],4);J:=S.Slot*HairGpuStateRows;Move(J,Rows[N*HairGpuInputRows][0],4);
    J:=S.Slot*HairGpuProfileRows;Move(J,Rows[N*HairGpuInputRows][1],4);
    J:=Bases[I];Move(J,Rows[N*HairGpuInputRows][2],4);Move(Input.Serial,Rows[N*HairGpuInputRows][3],4);
    J:=Input.CacheSlot*HairPointCount;Move(J,Rows[N*HairGpuInputRows+12][0],4);
    Rows[N*HairGpuInputRows+12][1]:=Ord(Input.Cached);Inc(N);
  end;
 {$ifndef HAIR_NO_COMPUTE}
  glGetIntegeri_v(GL_MAX_COMPUTE_WORK_GROUP_COUNT,0,@MaxGroups);if N>MaxGroups then raise EArgumentException.Create('Hair batch too large');
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  glGetIntegerv(GL_COPY_READ_BUFFER_BINDING,@ReadBuffer);glGetIntegerv(GL_COPY_WRITE_BUFFER_BINDING,@WriteBuffer);
  for I:=0 to 4 do begin glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,I,@OldBindings[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,I,@Starts[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,I,@Sizes[I])end;
  try
    if ProfilesDirty then begin glBindBuffer(GL_SHADER_STORAGE_BUFFER,ProfileBuffer);glBufferData(GL_SHADER_STORAGE_BUFFER,Int64(Length(Profiles))*16,@Profiles[0],GL_STATIC_DRAW);ProfilesDirty:=False end;
    NeedBytes:=Int64(States.Count)*HairGpuStateRows*16;
    if NeedBytes>StateBytes then begin
      GlError:=glGetError();if GlError<>GL_NO_ERROR then raise EInvalidOperation.CreateFmt('Hair prior GL error $%s before state growth',[IntToHex(GlError,4)]);
      NeedBytes:=Max(NeedBytes,Max(StateBytes*2,Int64(65536)));
      glGenBuffers(1,@NewBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,NewBuffer);glBufferData(GL_COPY_WRITE_BUFFER,NeedBytes,nil,GL_DYNAMIC_DRAW);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Hair state allocation $%s bytes=%d',[IntToHex(GlError,4),NeedBytes])end;
      if StateBytes>0 then begin glBindBuffer(GL_COPY_READ_BUFFER,StateBuffer);glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,0,0,StateBytes)end;
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Hair state copy $%s source=%d bytes=%d new=%d',[IntToHex(GlError,4),StateBuffer,StateBytes,NeedBytes])end;
      glDeleteBuffers(1,@StateBuffer);StateBuffer:=NewBuffer;StateBytes:=NeedBytes;
    end;
    NeedBytes:=Int64(RetainedInputs.Count)*HairPointCount*16;
    NeedBytes:=Max(NeedBytes,Int64(Length(CacheSeed))*16);
    if NeedBytes>CacheBytes then begin
      GlError:=glGetError();if GlError<>GL_NO_ERROR then raise EInvalidOperation.CreateFmt('Hair prior GL error $%s before cache growth',[IntToHex(GlError,4)]);
      NeedBytes:=Max(NeedBytes,Max(CacheBytes*2,Int64(65536)));
      glGenBuffers(1,@NewBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,NewBuffer);glBufferData(GL_COPY_WRITE_BUFFER,NeedBytes,nil,GL_DYNAMIC_DRAW);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Hair cache allocation $%s bytes=%d',[IntToHex(GlError,4),NeedBytes])end;
      if CacheBytes>0 then begin glBindBuffer(GL_COPY_READ_BUFFER,CacheBuffer);glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,0,0,CacheBytes)end
      else if Length(CacheSeed)>0 then glBufferSubData(GL_COPY_WRITE_BUFFER,0,Int64(Length(CacheSeed))*16,@CacheSeed[0]);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin
        SourceBytes:=-1;DestinationBytes:=-1;
        glGetBufferParameteri64v(GL_COPY_READ_BUFFER,GL_BUFFER_SIZE,@SourceBytes);
        glGetBufferParameteri64v(GL_COPY_WRITE_BUFFER,GL_BUFFER_SIZE,@DestinationBytes);
        glDeleteBuffers(1,@NewBuffer);
        raise EInvalidOperation.CreateFmt('Hair cache copy $%s source=%d bytes=%d actual=%d new=%d actual=%d state=%d input=%d saved=%d/%d/%d',
          [IntToHex(GlError,4),CacheBuffer,CacheBytes,SourceBytes,NeedBytes,DestinationBytes,StateBuffer,InputBuffer,OldBuffer,ReadBuffer,WriteBuffer]);
      end;
      glDeleteBuffers(1,@CacheBuffer);CacheBuffer:=NewBuffer;CacheBytes:=NeedBytes;CacheSeed:=nil;
    end;
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
    for I:=0 to States.Count-1 do if States[I]<>nil then begin S:=THairState(States[I]);if S.Dirty then begin glBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(I)*HairGpuStateRows*16,HairGpuStateRows*16,@S.Seed[0]);if glGetError()<>GL_NO_ERROR then raise EInvalidOperation.Create('GPU state seed upload failed');S.Dirty:=False end end;
    if N>0 then begin glBindBuffer(GL_SHADER_STORAGE_BUFFER,InputBuffer);glBufferData(GL_SHADER_STORAGE_BUFFER,Int64(Length(Rows))*16,@Rows[0],GL_STREAM_DRAW)end;
    glUseProgram(ProgramId);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,ProfileBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,1,StateBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,2,InputBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,3,OutputBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,4,CacheBuffer);
    glUniform1ui(ActorLocation,N);glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT);if N>0 then glDispatchCompute(N,1,1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT);
    if glGetError()<>GL_NO_ERROR then raise EInvalidOperation.Create('GPU state dispatch/resource failure');
    for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
      Supports(Inputs[I],IHairGpuInput,V);Input:=THairInput(V.Instance);S:=THairState(Input.State.Instance);
      if Duplicate[I]>=0 then begin
        if Bases[I]<>Bases[Duplicate[I]]then begin
          glBindBuffer(GL_COPY_READ_BUFFER,OutputBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,OutputBuffer);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(Bases[Duplicate[I]])*16,Int64(Bases[I])*16,HairPointCount*16);
        end;
        if not Input.Cached then begin
          glBindBuffer(GL_COPY_READ_BUFFER,OutputBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,CacheBuffer);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(Bases[I])*16,Int64(Input.CacheSlot)*HairPointCount*16,HairPointCount*16);
        end;
      end;
      if Input.Cached then Continue;
      Input.Cached:=True;
      if Integer(Input.Serial-S.Submitted)>0 then S.Submitted:=Input.Serial;
      J:=0;while(J<Length(S.Pending))and(Integer(S.Pending[J].Serial-S.Submitted)<=0)do Inc(J);
      if J>0 then begin for N:=J to High(S.Pending)do S.Pending[N-J]:=S.Pending[N];SetLength(S.Pending,Length(S.Pending)-J)end;
    end;
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT);
  finally
    for I:=0 to 4 do if(OldBindings[I]<>0)and(Sizes[I]>0)then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,I,OldBindings[I],Starts[I],Sizes[I])else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,OldBindings[I]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);glBindBuffer(GL_COPY_READ_BUFFER,ReadBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,WriteBuffer);glUseProgram(OldProgram);
  end;
 {$endif}
end;
procedure ResetHairGpuState(const State:IHairGpuState;const Motion:THairMotionState;TickAccum,Detail:Single);
var S:THairState;I,C,R:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing hair GPU state');S:=THairState(State.Instance);
  if Length(S.Pending)>0 then S.Manager.ReadState(S);
  SetLength(S.Seed,HairGpuStateRows);for I:=0 to High(S.Seed)do S.Seed[I]:=Default(TAvatarComputeVec4);
  S.Seed[0][0]:=Ord(Motion.Valid);S.Seed[0][1]:=Motion.Time;S.Seed[0][2]:=Motion.Remainder;S.Seed[0][3]:=Motion.LastSpeed;
  S.Seed[1][0]:=Motion.StepSeconds;S.Seed[1][1]:=Motion.DetailLevel;S.Seed[1][2]:=TickAccum;S.Seed[1][3]:=Detail;
  for C:=0 to 3 do for R:=0 to 3 do S.Seed[2+C][R]:=Motion.Frame.Data[C,R];
  for I:=0 to HairPointCount-1 do for C:=0 to 2 do begin
    S.Seed[HairGpuHeaderRows+I*3][C]:=Motion.Position[I].Data[C];
    S.Seed[HairGpuHeaderRows+I*3+1][C]:=Motion.Previous[I].Data[C];
    S.Seed[HairGpuHeaderRows+I*3+2][C]:=Motion.Velocity[I].Data[C];
  end;
  Move(S.Serial,S.Seed[8][0],4);S.Submitted:=S.Serial;S.Pending:=nil;S.Dirty:=True;
end;
function CreateHairGpuState(const Profile:THairPhysicsProfile;const State:THairMotionState;TickAccum,Detail:Single):IHairGpuState;
var S:THairState;I,J,B,G:Integer;
begin
  if Manager=nil then Manager:=THairManager.Create;
  S:=THairState.Create;S.Profile:=Profile;S.Manager:=Manager;S.Slot:=Manager.States.IndexOf(nil);
  if S.Slot<0 then S.Slot:=Manager.States.Add(S)else Manager.States[S.Slot]:=S;
  B:=S.Slot*HairGpuProfileRows;if Length(Manager.Profiles)<B+HairGpuProfileRows then SetLength(Manager.Profiles,B+HairGpuProfileRows);
  for I:=0 to HairPointCount-1 do begin
    G:=I div HairGuidePoints;for J:=0 to 2 do Manager.Profiles[B+I*3][J]:=Profile.Rest[I].Data[J];
    Manager.Profiles[B+I*3][3]:=Profile.Lengths[I];Manager.Profiles[B+I*3+1][0]:=Profile.Compliance[I];Manager.Profiles[B+I*3+1][1]:=Ord(Profile.Pinned[I]);
    Manager.Profiles[B+I*3+1][2]:=Profile.Proxy[0,G];Manager.Profiles[B+I*3+1][3]:=Profile.Proxy[1,G];
    Manager.Profiles[B+I*3+2][0]:=Profile.Proxy[2,G];Manager.Profiles[B+I*3+2][1]:=Profile.GuidePinned[G];
  end;
  Manager.ProfilesDirty:=True;Result:=S;ResetHairGpuState(Result,State,TickAccum,Detail);
  for I:=0 to 2 do begin S.Seed[6][I]:=Profile.TorsoA.Data[I];S.Seed[7][I]:=Profile.TorsoB.Data[I]end;S.Seed[6][3]:=Profile.TorsoRadius;
end;
function CreateHairGpuInput(const State:IHairGpuState;const Rows:TAvatarComputeRows):IInterface;
var Input:THairInput;S:THairState;N:Integer;
begin
  if(State=nil)or(Length(Rows)<>HairGpuInputRows)then raise EArgumentException.Create('Invalid hair input rows');
  S:=THairState(State.Instance);
  if S.Manager.Failed<>'' then raise EInvalidOperation.Create('GPU state manager disabled: '+S.Manager.Failed);
  if Length(S.Pending)>=256 then raise EInvalidOperation.Create('Hair GPU pending history requires a transition flush');
  Inc(S.Serial);if S.Serial=0 then Inc(S.Serial);
  Input:=THairInput.Create;Input.State:=State;Input.Serial:=S.Serial;Input.Rows:=Copy(Rows);Result:=Input;
  N:=Length(S.Pending);SetLength(S.Pending,N+1);S.Pending[N].Serial:=S.Serial;S.Pending[N].Rows:=Input.Rows;S.Pending[N].InputObject:=Input;
  Input.CacheSlot:=S.Manager.RetainedInputs.IndexOf(nil);
  if Input.CacheSlot<0 then Input.CacheSlot:=S.Manager.RetainedInputs.Add(Input)else S.Manager.RetainedInputs[Input.CacheSlot]:=Input;
end;
procedure DispatchHairGpu(const Inputs:array of IInterface;const OutputBases:array of Integer;OutputBuffer:Cardinal);
begin if Manager<>nil then Manager.DispatchAll(Inputs,OutputBases,OutputBuffer)end;
procedure ReadHairGpuState(const State:IHairGpuState;out Motion:THairMotionState;out TickAccum,Detail:Single);
var S:THairState;I,C,R:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing hair GPU state');S:=THairState(State.Instance);S.Manager.ReadState(S);
  Motion:=Default(THairMotionState);Motion.Valid:=S.Seed[0][0]<>0;Motion.Time:=S.Seed[0][1];Motion.Remainder:=S.Seed[0][2];Motion.LastSpeed:=S.Seed[0][3];
  Motion.StepSeconds:=S.Seed[1][0];Motion.DetailLevel:=Round(S.Seed[1][1]);TickAccum:=S.Seed[1][2];Detail:=S.Seed[1][3];
  for C:=0 to 3 do for R:=0 to 3 do Motion.Frame.Data[C,R]:=S.Seed[2+C][R];
  for I:=0 to HairPointCount-1 do for C:=0 to 2 do begin Motion.Position[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3][C];Motion.Previous[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3+1][C];Motion.Velocity[I].Data[C]:=S.Seed[HairGpuHeaderRows+I*3+2][C]end;
end;
procedure ResetHairGpuTorso(const State:IHairGpuState;const A,B:TVector3;Radius:Single);
var S:THairState;I:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing hair GPU state');S:=THairState(State.Instance);
  if not S.Dirty then raise EInvalidOperation.Create('Hair torso reset requires a CPU state transition');
  for I:=0 to 2 do begin S.Seed[6][I]:=A.Data[I];S.Seed[7][I]:=B.Data[I]end;S.Seed[6][3]:=Radius;
end;
procedure ReadHairGpuTorso(const State:IHairGpuState;out A,B:TVector3;out Radius:Single);
var S:THairState;I:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing hair GPU state');S:=THairState(State.Instance);
  for I:=0 to 2 do begin A.Data[I]:=S.Seed[6][I];B.Data[I]:=S.Seed[7][I]end;Radius:=S.Seed[6][3];
end;
function HairGpuCanSubmit(const State:IHairGpuState):Boolean;
begin
  Result:=(State=nil)or((THairState(State.Instance).Manager.Failed='')and(Length(THairState(State.Instance).Pending)<256));
end;
function HairShader:AnsiString;
begin
  Result:=
    '#version 430 core'#10 +
    '// Exact sequential guide/constraint ordering from RiderHairPhysics. Float GPU'#10 +
    '// state is diagnostic-parity gated; no CPU readback in ordinary dispatch.'#10 +
    'layout(local_size_x=1) in;'#10 +
    'layout(std430,binding=0) readonly buffer Profiles { vec4 profile[]; };'#10 +
    'layout(std430,binding=1) buffer States { vec4 state[]; };'#10 +
    'layout(std430,binding=2) readonly buffer Inputs { vec4 inputs[]; };'#10 +
    'layout(std430,binding=3) buffer Output { vec4 outputRows[]; };'#10 +
    'layout(std430,binding=4) buffer Retained { vec4 retainedRows[]; };'#10 +
    'uniform uint actorCount;'#10 +
    'const int NP=192, NG=24, NS=8, HEADER=9, INPUTROWS=13;'#10 +
    'vec3 pos[NP],prev[NP],vel[NP],old[NP],shapeLambda[NP];float lambda[NP];'#10 +
    'int pb,sb,ib,ob,level;vec3 torsoA,torsoB;float torsoRadius,timeNow;'#10 +
    'vec3 rest(int k){return profile[pb+k*3].xyz;}'#10 +
    'float lengthRest(int k){return profile[pb+k*3].w;}'#10 +
    'bool pinned(int k){return profile[pb+k*3+1].y!=0.0;}'#10 +
    'int guidePinned(int g){return int(profile[pb+g*NS*3+2].y);}'#10 +
    'int proxyGuide(int g){vec4 a=profile[pb+g*NS*3+1],b=profile[pb+g*NS*3+2];return int(level==0?a.z:(level==1?a.w:b.x));}'#10 +
    'vec3 limited(vec3 v,float bound){float n=dot(v,v);return n>bound*bound?v*(bound/sqrt(n)):v;}'#10 +
    'void torso(inout vec3 p){if(torsoRadius<=0.0)return;vec3 axis=torsoB-torsoA;float t=clamp(dot(p-torsoA,axis)/max(dot(axis,axis),1e-8),0.0,1.0);vec3 c=torsoA+axi' +
    's*t,d=p-c;float l=length(d);if(l<torsoRadius&&l>1e-6)p=c+d*(torsoRadius/l);}'#10 +
    'void ellipsoid(inout vec3 p,vec3 c,vec3 r){vec3 e=(p-c)/r;float s=dot(e,e);if(s>1e-8&&s<1.0){e=e/sqrt(s);p=c+e*r;}}'#10 +
    'void collision(inout vec3 p,int k){ellipsoid(p,vec3(0,.068,.040),vec3(.067,.094,.093));ellipsoid(p,vec3(0,-.055,-.010),vec3(.035,.060,.033));if(rest(k).y<-.12)e' +
    'llipsoid(p,vec3(0,-.285,.035),vec3(.20,.065,.080));torso(p);}'#10 +
    'void stepHair(float dt,vec3 gravity,vec3 wind,vec3 acceleration){'#10 +
    ' for(int k=0;k<NP;k++){old[k]=pos[k];prev[k]=old[k];lambda[k]=0.0;shapeLambda[k]=vec3(0);}'#10 +
    ' float wl=length(wind);'#10 +
    ' for(int i=0;i<NG;i++){if(proxyGuide(i)!=i)continue;vec3 gust=vec3(sin(timeNow*3.1+float(i)*.72),sin(timeNow*2.3+float(i)*.39)*.25,sin(timeNow*1.7+float(i)*.44)' +
    ')*(.18+.035*wl);'#10 +
    '  for(int j=0;j<NS;j++){int k=i*NS+j;if(j<guidePinned(i)){pos[k]=rest(k);continue;}vec3 v=wind+gust-vel[k];v=gravity-acceleration+limited(v*length(v)*.12,45.0);' +
    'pos[k]=pos[k]+vel[k]*dt+v*(dt*dt);}}'#10 +
    ' int iterations=dt>.025?9:5;'#10 +
    ' for(int iteration=0;iteration<iterations;iteration++)for(int i=0;i<NG;i++){'#10 +
    '  if(proxyGuide(i)!=i)continue;int a=i*NS;'#10 +
    '  for(int j=guidePinned(i);j<NS;j++){int k=a+j;float alpha=max(profile[pb+k*3+1].x,1e-7)/(dt*dt);vec3 correction=(-(pos[k]-rest(k))-shapeLambda[k]*alpha)/(1.0+a' +
    'lpha);shapeLambda[k]+=correction;pos[k]+=correction;}'#10 +
    '  for(int j=1;j<NS;j++){int k=a+j,b=k-1;vec3 d=pos[k]-pos[b];float l=length(d);if(l<1e-8)continue;float w0=j>=guidePinned(i)?1.0:0.0,w1=j-1>=guidePinned(i)?1.0:' +
    '0.0;if(w0+w1==0.0)continue;float alpha=1e-9/(dt*dt),dl=(-(l-lengthRest(k))-alpha*lambda[k])/(w0+w1+alpha);lambda[k]+=dl;d=d*(dl/l);pos[k]+=d*w0;pos[b]-=d*w1;}'#10 +
    '  for(int j=guidePinned(i);j<NS;j++){int k=a+j;vec3 q=pos[k];collision(q,k);pos[k]=q;}}'#10 +
    ' for(int i=0;i<NG;i++){int proxy=proxyGuide(i);if(proxy==i)continue;for(int j=0;j<NS;j++){int k=i*NS+j,a=proxy*NS+j;if(pinned(k))pos[k]=rest(k);else{vec3 q=rest' +
    '(k)+pos[a]-rest(a);collision(q,k);vec3 d=q-pos[k-1];float l=length(d);if(l>1e-8)q=pos[k-1]+d*(lengthRest(k)/l);pos[k]=q;}}}'#10 +
    ' float damping=exp(-7.0*dt)/dt;for(int k=0;k<NP;k++)vel[k]=limited((pos[k]-old[k])*damping,4.0);timeNow+=dt;'#10 +
    '}'#10 +
    'void main(){uint actor=gl_GlobalInvocationID.x;if(actor>=actorCount)return;ib=int(actor)*INPUTROWS;uvec4 address=floatBitsToUint(inputs[ib]);sb=int(address.x);p' +
    'b=int(address.y);ob=int(address.z);uint serial=address.w;'#10 +
    ' int cacheBase=int(floatBitsToUint(inputs[ib+12].x));'#10 +
    ' if(inputs[ib+12].y!=0.0){for(int k=0;k<NP;k++)outputRows[ob+k]=retainedRows[cacheBase+k];return;}'#10 +
    ' vec4 clock=state[sb],info=state[sb+1];level=clamp(int(inputs[ib+1].w),0,2);timeNow=clock.y;'#10 +
    ' for(int k=0;k<NP;k++){pos[k]=state[sb+HEADER+k*3].xyz;prev[k]=state[sb+HEADER+k*3+1].xyz;vel[k]=state[sb+HEADER+k*3+2].xyz;}'#10 +
    ' torsoA=state[sb+6].xyz;torsoB=state[sb+7].xyz;torsoRadius=state[sb+6].w;'#10 +
    ' uint last=floatBitsToUint(state[sb+8].x);'#10 +
    ' if(int(serial-last)>0){'#10 +
    '  float dt=inputs[ib+1].x,speed=inputs[ib+1].y,pixels=inputs[ib+1].z;'#10 +
    '  if(inputs[ib+2].w!=0.0){torsoA=inputs[ib+3].xyz;torsoB=inputs[ib+4].xyz;torsoRadius=inputs[ib+3].w;}'#10 +
    '  if(pixels>0.0){int quality=clamp(int(inputs[ib+2].x),0,3);float scales[4]=float[4](.40,.65,1.0,1.5);float detail=clamp((pixels*scales[quality]-30.0)/100.0,0.0' +
    ',1.0);if(quality==0)detail=0.0;if(abs(detail-info.w)>.025)info.w=detail;}'#10 +
    '  if(dt>0.0&&inputs[ib+2].y!=0.0&&inputs[ib+2].z!=0.0){'#10 +
    '   float fixedStep=level==0?1.0/120.0:(level==1?1.0/60.0:1.0/30.0);'#10 +
    '   if(abs(fixedStep-info.x)>=1e-8){info.x=fixedStep;clock.z=0.0;for(int k=0;k<NP;k++)prev[k]=pos[k];}info.y=float(level);info.z+=dt;'#10 +
    '   if(int(inputs[ib+1].w)<2||info.z>=1.0/30.0){'#10 +
    '    dt=info.z;mat4 frame=mat4(inputs[ib+8],inputs[ib+9],inputs[ib+10],inputs[ib+11]);'#10 +
    '    if(dt>.25){for(int k=0;k<NP;k++){pos[k]=rest(k);prev[k]=rest(k);vel[k]=vec3(0);}clock=vec4(0);timeNow=0.0;dt=fixedStep;}'#10 +
    '    mat4 previousFrame=mat4(state[sb+2],state[sb+3],state[sb+4],state[sb+5]);'#10 +
    '    if(clock.x==0.0){clock.x=1.0;previousFrame=frame;clock.w=speed;}'#10 +
    '    if(abs(determinant(frame))>1e-20){mat4 inv=inverse(frame),change=inv*previousFrame;vec3 delta=change[3].xyz;'#10 +
    '     if(dot(delta,delta)>.25){for(int k=0;k<NP;k++){pos[k]=rest(k);prev[k]=rest(k);vel[k]=vec3(0);}}'#10 +
    '     else {float motion=dot(delta,delta)+.0169*max(0.,3.-change[0][0]-change[1][1]-change[2][2]);'#10 +
    '     if(motion>.000196)change+=smoothstep(.000196,.0009,motion)*(mat4(1.)-change);'#10 +
    '     for(int k=0;k<NP;k++){if(pinned(k)){pos[k]=rest(k);prev[k]=rest(k);vel[k]=vec3(0);}else{pos[k]=(change*vec4(pos[k],1)).xyz;prev[k]=(change*vec4(prev[k' +
    '],1)).xyz;vel[k]=(change*vec4(vel[k],0)).xyz;}}}'#10 +
    '     vec3 gravity=(inv*vec4(inputs[ib+5].xyz,0)).xyz,wind=(inv*vec4(inputs[ib+6].xyz,0)).xyz;'#10 +
    '     vec3 acceleration=(inv*vec4(inputs[ib+7].xyz*clamp((speed-clock.w)/max(dt,.001),-8.0,8.0),0)).xyz;'#10 +
    '     clock.w=speed;clock.z+=dt;int steps=0;while(clock.z>=fixedStep&&steps<30){stepHair(fixedStep,gravity,wind,acceleration);clock.z-=fixedStep;steps++;}'#10 +
    '     for(int c=0;c<4;c++)state[sb+2+c]=frame[c];'#10 +
    '    }info.z=0.0;'#10 +
    '   }'#10 +
    '  }'#10 +
    '  clock.y=timeNow;state[sb]=clock;state[sb+1]=info;state[sb+6]=vec4(torsoA,torsoRadius);state[sb+7]=vec4(torsoB,0);state[sb+8].x=uintBitsToFloat(serial);'#10 +
    '  for(int k=0;k<NP;k++){state[sb+HEADER+k*3]=vec4(pos[k],0);state[sb+HEADER+k*3+1]=vec4(prev[k],0);state[sb+HEADER+k*3+2]=vec4(vel[k],0);}'#10 +
    ' }'#10 +
    ' float t=clamp(clock.z/max(info.x,1.0/120.0),0.0,1.0);for(int k=0;k<NP;k++){vec3 p=prev[k]*(1.0-t)+pos[k]*t;if(!pinned(k)&&rest(k).y<-.10)torso(p);outputRows[ob' +
    '+k]=vec4(p,0);retainedRows[cacheBase+k]=vec4(p,0);}'#10 +
    '}'#10;
end;
finalization
  FreeAndNil(Manager);
end.

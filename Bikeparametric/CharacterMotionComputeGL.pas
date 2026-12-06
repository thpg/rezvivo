unit CharacterMotionComputeGL;
{$mode objfpc}{$H+}
{$if defined(ANDROID) or defined(OpenGLES) or defined(WASI) or defined(CASTLE_WEBASSEMBLY)}
 {$define MOTION_NO_COMPUTE}
{$endif}
interface
uses Classes,SysUtils,Math,CastleVectors,AvatarGaitCompute,AvatarGait;
const MotionGpuInputRows=16;MotionGpuStateRows=12;MotionGpuProfileRows=1;
  CharacterMotionOutputRows=32;MotionBreathRow=19;MotionGarmentRow=20;
  MotionDrapeRow=21;MotionLimbRow=22;MotionClothRow=23;
type
  TCharacterMotionProfile=record
    Composition:Single;UseDynamics,GarmentAdjusted,ClothEnabled:Boolean;
    DynamicCount:Integer;GarmentEase,GarmentLengthEase:Single;
  end;
  TCharacterMotionState=record
    Dynamics:TGaitDynamicsState;
    BreathPhase:Double;BreathLoad:Single;
    FabricBlend,HemPull,StartHemPull,AdjustTime:Single;AdjustActive:Boolean;
    SkinTime:Double;LimbEffort,LimbLast:Single;
    Cloth:TVector4; { time,drive,velocity,lastSpeed; no hem solver }
  end;
type
  ICharacterMotionState=interface
    ['{2059426B-8C6F-4DA9-B8E7-652D9F623E01}']
    function Instance:TObject;
  end;
  ICharacterMotionInput=interface
    ['{0F68D10D-EEC8-49E0-A946-BAA769130856}']
    function Instance:TObject;
  end;
function CreateMotionState(const Profile:TCharacterMotionProfile;
  const Initial:TCharacterMotionState):ICharacterMotionState;
function CreateMotionInput(const State:ICharacterMotionState;
  const Gait:TGaitFrame;Dt,Speed,Effort:Single):IInterface;
procedure DispatchMotionGpu(const Inputs:array of IInterface;
  const OutputBases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
{ Explicit transition/query only. Flushes queued commands in order. }
procedure SyncMotionState(const State:ICharacterMotionState;out NumericState:TCharacterMotionState);
procedure ResetMotionState(const State:ICharacterMotionState;const NumericState:TCharacterMotionState);
function MotionDynamicCount(const Input:IInterface):Integer;
function MotionGpuCanSubmit(const State:ICharacterMotionState):Boolean;
function PrepareMotionGpuProgram(Wait:Boolean=True):Boolean;
implementation
uses CastleComputeProgramCache,CastleLog,RiderMotion,RiderGarmentState,CastleApplicationProperties,CastleRenderContext
 {$ifndef MOTION_NO_COMPUTE},CastleGL,CastleGLVersion{$endif};
type
  TMotionManager=class;
  TMotionPending=record
    Serial:Cardinal;Rows:TAvatarComputeRows;InputObject:TObject;Gait:TGaitFrame;
  end;
  TMotionState=class(TInterfacedObject,ICharacterMotionState)
    Manager:TMotionManager;Slot:Integer;Serial:Cardinal;Dirty:Boolean;
    Seed:TAvatarComputeRows;Profile:TCharacterMotionProfile;Initial:TCharacterMotionState;
    Pending:array of TMotionPending;
    Submitted:Cardinal;
    function Instance:TObject;
    destructor Destroy;override;
  end;
  TMotionInput=class(TInterfacedObject,ICharacterMotionInput)
    State:ICharacterMotionState;Rows:TAvatarComputeRows;Serial:Cardinal;
    CacheSlot:Integer;Cached,RecoveredOnly:Boolean;
    constructor Create;
    destructor Destroy;override;
    function Instance:TObject;
  end;
  TMotionManager=class
    States,RetainedInputs:TList;Closing:Boolean;Failed:string;Profiles:TAvatarComputeRows;ProfilesDirty:Boolean;
    ProgramId,ProfileBuffer,StateBuffer,InputBuffer,CacheBuffer:Cardinal;
    CacheBytes:Int64;CacheSeed:TAvatarComputeRows;
    StateBytes:Int64;Context:TObject;ActorLocation:Integer;
    constructor Create;
    destructor Destroy;override;
    procedure ContextClose(Sender:TObject);
    function Ensure(Wait:Boolean=True):Boolean;
    procedure RecoverState(S:TMotionState);
    procedure ReadState(S:TMotionState;Capture:Boolean=True);
    procedure DispatchAll(const Inputs:array of IInterface;const Bases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
    procedure Dispatch(const Inputs:array of IInterface;const Bases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
  end;
var Manager:TMotionManager=nil;
 {$ifndef MOTION_NO_COMPUTE}PriorGlEvents:QWord=0;PriorGlCode:Cardinal=0;{$endif}
function MotionShader:AnsiString;forward;
function TMotionState.Instance:TObject;begin Result:=Self end;
function TMotionInput.Instance:TObject;begin Result:=Self end;
constructor TMotionInput.Create;
begin inherited Create;CacheSlot:=-1 end;
destructor TMotionInput.Destroy;
var S:TMotionState;I:Integer;
begin
  if State<>nil then begin
    S:=TMotionState(State.Instance);
    for I:=0 to High(S.Pending)do if S.Pending[I].InputObject=Self then S.Pending[I].InputObject:=nil;
    if S.Manager<>nil then if(CacheSlot>=0)and(CacheSlot<S.Manager.RetainedInputs.Count)and
      (S.Manager.RetainedInputs[CacheSlot]=Pointer(Self))then S.Manager.RetainedInputs[CacheSlot]:=nil;
  end;
  inherited;
end;
destructor TMotionState.Destroy;
begin if Manager<>nil then Manager.States[Slot]:=nil;inherited end;
constructor TMotionManager.Create;
begin inherited Create;States:=TList.Create;RetainedInputs:=TList.Create;ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose) end;
destructor TMotionManager.Destroy;
var I:Integer;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);ContextClose(nil);
  for I:=0 to States.Count-1 do if States[I]<>nil then TMotionState(States[I]).Manager:=nil;
  RetainedInputs.Free;States.Free;inherited;
end;
function DecodeMotionSeed(S:TMotionState):TCharacterMotionState;
var I:Integer;
begin
  Result:=S.Initial;Result.Dynamics.Initialized:=S.Seed[0][0]<>0;Result.Dynamics.Phase:=S.Seed[0][1];Result.BreathPhase:=S.Seed[0][2];Result.BreathLoad:=S.Seed[0][3];
  for I:=0 to 3 do begin Result.Dynamics.Velocity[I]:=S.Seed[1][I];Result.Dynamics.Frame.Muscle[I]:=S.Seed[2][I];Result.Dynamics.Frame.Muscle[I+4]:=S.Seed[3][I];Result.Dynamics.Frame.Tissue[I]:=S.Seed[4][I]end;
  Result.Dynamics.Frame.SeatCompression[0]:=S.Seed[5][0];Result.Dynamics.Frame.SeatCompression[1]:=S.Seed[5][1];
  Result.FabricBlend:=S.Seed[6][0];Result.HemPull:=S.Seed[6][1];Result.StartHemPull:=S.Seed[6][2];Result.AdjustTime:=S.Seed[6][3];Result.AdjustActive:=S.Seed[7][0]<>0;
  Result.SkinTime:=Double(S.Seed[8][0])+Double(S.Seed[8][3]);
  Result.LimbEffort:=S.Seed[8][1];Result.LimbLast:=S.Seed[8][2];
  for I:=0 to 3 do Result.Cloth.Data[I]:=S.Seed[9][I];
end;
{$ifndef MOTION_NO_COMPUTE}
procedure MotionPriorErrors(const Operation:string);
var Code,First:Cardinal;Count:Integer;
begin
  { GL error flags belong to the context, not to this manager. In particular,
    earlier close callbacks may leave an error. Report it separately instead
    of treating a successful animation readback as lost GPU history. }
  Count:=0;First:=GL_NO_ERROR;
  repeat
    Code:=glGetError();
    if Code=GL_NO_ERROR then Break;
    if Count=0 then First:=Code;
    Inc(Count);
  until Count=16;
  if Count>0 then begin
    Inc(PriorGlEvents);
    if(PriorGlEvents<=4)or(First<>PriorGlCode)or(PriorGlEvents mod 256=0)then
      WritelnLog('GPU motion prior GL error',Format(
        '%s: $%s (%d flags from preceding GL work; occurrence %d)',
        [Operation,IntToHex(First,4),Count,PriorGlEvents]));
    PriorGlCode:=First;
  end;
end;
procedure MotionCheckError(const Operation:string);
var Code:Cardinal;
begin
  Code:=glGetError();
  if Code<>GL_NO_ERROR then begin
    MotionPriorErrors(Operation+' remaining errors');
    raise EInvalidOperation.CreateFmt('%s: GL $%s',[Operation,IntToHex(Code,4)]);
  end;
end;
{$endif}
procedure TMotionManager.RecoverState(S:TMotionState);
var Numeric:TCharacterMotionState;Gait:TGaitFrame;Rows:TAvatarComputeRows;
  J,I,N:Integer;Committed:Cardinal;Dt,Speed,Effort,Target,Acceleration,Step:Single;
  {$ifndef MOTION_NO_COMPUTE}OldBuffer,BufferSize:Integer;
  Snapshot:array[0..MotionGpuStateRows-1]of TAvatarComputeVec4;{$endif}
begin
  {$ifndef MOTION_NO_COMPUTE}
  if not S.Dirty then begin
    if(StateBuffer=0)or(Context=nil)or(Context<>RenderContext)then
      raise EInvalidOperation.Create('Cannot recover committed GPU history after unsaved context loss');
    MotionPriorErrors('recover committed state');
    glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
    try
      glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
      glGetBufferParameteriv(GL_SHADER_STORAGE_BUFFER,GL_BUFFER_SIZE,@BufferSize);
      if Int64(BufferSize)<Int64(S.Slot+1)*MotionGpuStateRows*16 then
        raise EInvalidOperation.Create('Committed GPU history buffer is incomplete');
      glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
      glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(S.Slot)*MotionGpuStateRows*16,MotionGpuStateRows*16,@Snapshot[0]);
      MotionCheckError('Read committed GPU history');
      Move(Snapshot[0],S.Seed[0],SizeOf(Snapshot));
    finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
  end;
  {$else}
  if not S.Dirty then raise EInvalidOperation.Create('Committed GPU history unavailable');
  {$endif}

  Move(S.Seed[10][0],Committed,4);Numeric:=DecodeMotionSeed(S);
  for J:=0 to High(S.Pending)do if Integer(S.Pending[J].Serial-Committed)>0 then begin
    Rows:=S.Pending[J].Rows;Dt:=EnsureRange(Rows[1][0],0,0.1);Speed:=Rows[1][1];Effort:=EnsureRange(Rows[1][2],0,2);
    Gait:=S.Pending[J].Gait;
    AdvanceGaitDynamics(Numeric.Dynamics,Gait,Effort,S.Profile.Composition,Dt);
    AdvanceRiderBreathing(Numeric.BreathLoad,Numeric.BreathPhase,Dt,Effort);
    if Numeric.AdjustActive then begin
      Numeric.AdjustTime:=Numeric.AdjustTime+Dt;
      Numeric.FabricBlend:=GarmentSmooth((Numeric.AdjustTime-0.75)/0.9);
      if Numeric.AdjustTime>=2.8 then Numeric.AdjustActive:=False;
    end else Numeric.FabricBlend:=Min(1,Numeric.FabricBlend+Dt/1.25);
    Numeric.HemPull:=Numeric.StartHemPull+(Ord(S.Profile.GarmentAdjusted)-Numeric.StartHemPull)*GarmentSmooth(Numeric.FabricBlend);
    Target:=EnsureRange(Effort/1.25,0,1);
    if Dt<=0 then Numeric.LimbEffort:=Target
    else Numeric.LimbEffort:=Numeric.LimbEffort+(Target-Numeric.LimbEffort)*(1-Exp(-Dt*5));
    if Abs(Numeric.LimbEffort-Numeric.LimbLast)>0.0005 then Numeric.LimbLast:=Numeric.LimbEffort;
    Numeric.SkinTime:=Numeric.SkinTime+Dt;
    if S.Profile.ClothEnabled and(Dt>0)then begin
      Numeric.Cloth.X:=Numeric.Cloth.X+Dt;
      Acceleration:=EnsureRange((Speed-Numeric.Cloth.W)/Dt,-8,8);Numeric.Cloth.W:=Speed;
      N:=Max(1,Ceil(Dt/0.01));Step:=Dt/N;
      for I:=1 to N do begin
        Numeric.Cloth.Z:=Numeric.Cloth.Z+(Speed*1.8+Acceleration*0.3-18*Numeric.Cloth.Y-7*Numeric.Cloth.Z)*Step;
        Numeric.Cloth.Y:=EnsureRange(Numeric.Cloth.Y+Numeric.Cloth.Z*Step,-2,2);
      end;
    end;
    Committed:=S.Pending[J].Serial;
  end;
  for J:=0 to High(S.Pending)do if S.Pending[J].InputObject<>nil then
    if not TMotionInput(S.Pending[J].InputObject).Cached then TMotionInput(S.Pending[J].InputObject).RecoveredOnly:=True;
  S.Pending:=nil;ResetMotionState(S as ICharacterMotionState,Numeric);
end;
procedure TMotionManager.ReadState(S:TMotionState;Capture:Boolean);
{$ifndef MOTION_NO_COMPUTE}var OldBuffer:Integer;SavedBinding:Boolean;Scratch:Cardinal;V:TMotionInput;Inputs:array of IInterface;Bases:array of Integer;
  Snapshot:array[0..MotionGpuStateRows-1]of TAvatarComputeVec4;{$endif}
begin
  if Failed<>'' then begin RecoverState(S);Exit end;
 {$ifndef MOTION_NO_COMPUTE}
  if Length(S.Pending)>0 then begin
    Scratch:=0;SavedBinding:=False;
    try
      try
        Ensure;
        MotionPriorErrors('flush pending state');
        glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);SavedBinding:=True;
        glGenBuffers(1,@Scratch);glBindBuffer(GL_SHADER_STORAGE_BUFFER,Scratch);
        glBufferData(GL_SHADER_STORAGE_BUFFER,CharacterMotionOutputRows*16,nil,GL_STREAM_DRAW);
        MotionCheckError('GPU recovery scratch allocation');
        SetLength(Inputs,1);SetLength(Bases,1);V:=TMotionInput.Create;V.State:=S as ICharacterMotionState;
        V.Serial:=S.Pending[High(S.Pending)].Serial;V.Rows:=S.Pending[High(S.Pending)].Rows;Inputs[0]:=V;Bases[0]:=0;
        DispatchAll(Inputs,Bases,Bases,Scratch,Scratch);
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
  MotionPriorErrors('capture motion state');
  glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  try glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
    glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
    glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(S.Slot)*MotionGpuStateRows*16,MotionGpuStateRows*16,@Snapshot[0]);
    MotionCheckError('Capture motion state');
    Move(Snapshot[0],S.Seed[0],SizeOf(Snapshot));
  finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
 {$endif}
end;
procedure TMotionManager.ContextClose(Sender:TObject);
var I:Integer;S:TMotionState;Input:TMotionInput;
 {$ifndef MOTION_NO_COMPUTE}OldBuffer:Integer;AllStates:TAvatarComputeRows;{$endif}
begin
 {$ifndef MOTION_NO_COMPUTE}
  if(Sender<>nil)and(Context<>nil)and(Context<>RenderContext)then Exit;
 {$endif}
  Closing:=True;
  try
   {$ifndef MOTION_NO_COMPUTE}
    if(Context<>nil)and(Context=RenderContext)then begin
      MotionPriorErrors('close motion context');
      for I:=0 to States.Count-1 do if States[I]<>nil then begin
        S:=TMotionState(States[I]);
        try ReadState(S,False)
        except on E:Exception do begin
          { An actual lost buffer cannot supply its committed history. Keep
            the last valid CPU checkpoint, replay the commands we still own,
            and diagnose the loss. Never abort other GL close callbacks. }
          WritelnLog('GPU motion close recovery',Format(
            'actor %d: %s; restoring last CPU checkpoint',[I,E.Message]));
          if Failed='' then Failed:=E.ClassName+': '+E.Message;
          S.Dirty:=True;RecoverState(S);
        end end;
      end;
      try
        glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
        try
          if(Failed='')and(StateBuffer<>0)and(StateBytes>0)and(States.Count>0)then begin
            SetLength(AllStates,Min(Int64(States.Count)*MotionGpuStateRows,StateBytes div 16));
            glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
            glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
            glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,Int64(Length(AllStates))*16,@AllStates[0]);
            MotionCheckError('Close committed state capture');
            for I:=0 to States.Count-1 do if States[I]<>nil then begin
              S:=TMotionState(States[I]);
              if not S.Dirty then begin
                if Int64(I+1)*MotionGpuStateRows>Length(AllStates)then raise EInvalidOperation.Create('Committed GPU state exceeds allocated slab');
                Move(AllStates[I*MotionGpuStateRows],S.Seed[0],MotionGpuStateRows*16);
                S.Dirty:=True;
              end;
            end;
          end;
        finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
      except on E:Exception do begin
        WritelnLog('GPU motion close recovery','Committed state capture: '+E.Message+
          '; uncaptured actors retain their last CPU checkpoint');
      end end;
      try
        glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
        try
          if(CacheBuffer<>0)and(CacheBytes>0)then begin
            SetLength(CacheSeed,CacheBytes div 16);glBindBuffer(GL_SHADER_STORAGE_BUFFER,CacheBuffer);
            glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT or GL_SHADER_STORAGE_BARRIER_BIT);
            glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,CacheBytes,@CacheSeed[0]);
            MotionCheckError('Close retained output capture');
          end;
        finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer)end;
      except on E:Exception do begin
        WritelnLog('GPU motion close recovery','Retained output capture: '+E.Message);
        CacheSeed:=nil;
        for I:=0 to RetainedInputs.Count-1 do if RetainedInputs[I]<>nil then begin
          Input:=TMotionInput(RetainedInputs[I]);Input.Cached:=False;Input.RecoveredOnly:=True;
        end;
      end end;
    end;
   {$endif}
  finally
   {$ifndef MOTION_NO_COMPUTE}
    if(Context<>nil)and(Context=RenderContext)then begin

      if ProfileBuffer<>0 then glDeleteBuffers(1,@ProfileBuffer);
      if StateBuffer<>0 then glDeleteBuffers(1,@StateBuffer);
      if InputBuffer<>0 then glDeleteBuffers(1,@InputBuffer);
      if CacheBuffer<>0 then glDeleteBuffers(1,@CacheBuffer);
    end;
   {$endif}
    ProgramId:=0;ProfileBuffer:=0;StateBuffer:=0;InputBuffer:=0;CacheBuffer:=0;CacheBytes:=0;StateBytes:=0;Context:=nil;ProfilesDirty:=True;Failed:='';
    for I:=0 to States.Count-1 do if States[I]<>nil then begin S:=TMotionState(States[I]);S.Dirty:=True end;
    Closing:=False;
  end;
end;
function PrepareMotionGpuProgram(Wait:Boolean):Boolean;
begin
  if Manager=nil then Manager:=TMotionManager.Create;
  Result:=Manager.Ensure(Wait);
end;

function TMotionManager.Ensure(Wait:Boolean):Boolean;
{$ifndef MOTION_NO_COMPUTE}var Source:AnsiString;{$endif}
begin
 {$ifdef MOTION_NO_COMPUTE}
  raise EInvalidOperation.Create('Motion compute requires desktop GL4.3');
 {$else}
  if(Context<>nil)and(Context<>RenderContext)then raise EInvalidOperation.Create('Motion compute context mismatch');
  if ProgramId<>0 then Exit(True);
  if(RenderContext=nil)or(GLVersion=nil)or not GLVersion.AtLeast(4,3)then raise EInvalidOperation.Create('Motion compute requires desktop GL4.3');
  Source:=MotionShader;
  if not Wait and not PrepareComputeProgram(Source,'CharacterMotionComputeGL') then Exit(False);
  ProgramId:=AcquireComputeProgram(Source,'CharacterMotionComputeGL');
  Context:=RenderContext;
  ActorLocation:=glGetUniformLocation(ProgramId,'actorCount');
  glGenBuffers(1,@ProfileBuffer);glGenBuffers(1,@StateBuffer);
  glGenBuffers(1,@InputBuffer);glGenBuffers(1,@CacheBuffer);
  Result:=True;
 {$endif}
end;
procedure TMotionManager.DispatchAll(const Inputs:array of IInterface;const Bases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
var Commands:array of array of IInterface;Wave:array of IInterface;
  I,J,N,Round,MaxRounds:Integer;View:ICharacterMotionInput;V,Cmd:TMotionInput;S:TMotionState;
begin
  if Failed<>'' then raise EInvalidOperation.Create('GPU state disabled after failure: '+Failed);
  try
  if(Length(Inputs)<>Length(Bases))or(Length(Inputs)<>Length(FrameBases))then raise EArgumentException.Create('Motion output/frame count mismatch');
  SetLength(Commands,Length(Inputs));MaxRounds:=1;
  for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
    if not Supports(Inputs[I],ICharacterMotionInput,View)then raise EArgumentException.Create('Invalid hair input');
    V:=TMotionInput(View.Instance);S:=TMotionState(V.State.Instance);
    if not V.Cached then
    for J:=0 to High(S.Pending)do if(Integer(S.Pending[J].Serial-S.Submitted)>0)and
      (Integer(V.Serial-S.Pending[J].Serial)>=0)then begin
      N:=Length(Commands[I]);SetLength(Commands[I],N+1);
      if S.Pending[J].InputObject<>nil then Commands[I][N]:=TMotionInput(S.Pending[J].InputObject)as ICharacterMotionInput
      else begin
        Cmd:=TMotionInput.Create;Cmd.State:=V.State;Cmd.Serial:=S.Pending[J].Serial;Cmd.Rows:=S.Pending[J].Rows;Commands[I][N]:=Cmd;
      end;
    end;
    if Length(Commands[I])=0 then begin SetLength(Commands[I],1);Commands[I][0]:=Inputs[I]end;
    MaxRounds:=Max(MaxRounds,Length(Commands[I]));
  end;
  SetLength(Wave,Length(Inputs));
  for Round:=0 to MaxRounds-1 do begin
    for I:=0 to High(Wave)do begin Wave[I]:=nil;if Round<Length(Commands[I])then Wave[I]:=Commands[I][Round]end;
    Dispatch(Wave,Bases,FrameBases,OutputBuffer,FrameBuffer);
  end;
  except
    on E:Exception do begin
      if Failed='' then begin Failed:=E.ClassName+': '+E.Message;WritelnLog('GPU state recovery',Failed)end;
      raise;
    end;
  end;
end;
procedure TMotionManager.Dispatch(const Inputs:array of IInterface;const Bases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
var I,J,K,N:Integer;Rows:TAvatarComputeRows;V,OtherView:ICharacterMotionInput;Input,Other:TMotionInput;S:TMotionState;
  Duplicate:array of Integer;
 {$ifndef MOTION_NO_COMPUTE}
 OldProgram,OldBuffer,MaxGroups:Integer;OldBindings:array[0..5]of Integer;
 Starts,Sizes:array[0..5]of Int64;NeedBytes,SourceBytes,DestinationBytes:Int64;NewBuffer,GlError:Cardinal;
 ReadBuffer,WriteBuffer:Integer;
 procedure ReplaceSavedBuffer(Previous,Replacement:Cardinal);
 var B:Integer;
 begin
   if OldBuffer=Integer(Previous)then OldBuffer:=Replacement;
   if ReadBuffer=Integer(Previous)then ReadBuffer:=Replacement;
   if WriteBuffer=Integer(Previous)then WriteBuffer:=Replacement;
   for B:=0 to High(OldBindings)do if OldBindings[B]=Integer(Previous)then OldBindings[B]:=Replacement;
 end;
 {$endif}
begin
  if(Length(Inputs)<>Length(Bases))or(Length(Inputs)<>Length(FrameBases))then raise EArgumentException.Create('Motion output/frame count mismatch');
  N:=0;for I:=0 to High(Inputs)do if Inputs[I]<>nil then Inc(N);if N=0 then Exit;
  if OutputBuffer=0 then raise EArgumentException.Create('Motion output buffer missing');
  Ensure;SetLength(Rows,N*MotionGpuInputRows);SetLength(Duplicate,Length(Inputs));
  for I:=0 to High(Duplicate)do Duplicate[I]:=-1;N:=0;
  for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
    if not Supports(Inputs[I],ICharacterMotionInput,V)then raise EArgumentException.Create('Invalid motion compute input');
    Input:=TMotionInput(V.Instance);S:=TMotionState(Input.State.Instance);
    if Input.RecoveredOnly then raise EInvalidOperation.Create('GPU packet output was not generated before CPU recovery');
    if S.Manager<>Self then raise EArgumentException.Create('Hair state belongs to another context owner');
    if Bases[I]<0 then raise EArgumentException.Create('Motion output base invalid');
    for K:=0 to I-1 do if Inputs[K]<>nil then begin
      Supports(Inputs[K],ICharacterMotionInput,OtherView);Other:=TMotionInput(OtherView.Instance);
      if not Other.Cached and(Other.State=Input.State)and(Other.Serial=Input.Serial)then begin Duplicate[I]:=K;Break end;
    end;
    if Input.CacheSlot<0 then begin
      Input.CacheSlot:=RetainedInputs.IndexOf(nil);
      if Input.CacheSlot<0 then Input.CacheSlot:=RetainedInputs.Add(Input)else RetainedInputs[Input.CacheSlot]:=Input;
    end;
    if Duplicate[I]>=0 then Continue;
    for J:=0 to MotionGpuInputRows-1 do Rows[N*MotionGpuInputRows+J]:=Input.Rows[J];
    Move(S.Slot,Rows[N*MotionGpuInputRows][0],4);J:=S.Slot*MotionGpuStateRows;Move(J,Rows[N*MotionGpuInputRows][0],4);
    J:=S.Slot*MotionGpuProfileRows;Move(J,Rows[N*MotionGpuInputRows][1],4);
    J:=Bases[I];Move(J,Rows[N*MotionGpuInputRows][2],4);Move(Input.Serial,Rows[N*MotionGpuInputRows][3],4);
    J:=Input.CacheSlot*CharacterMotionOutputRows;Move(J,Rows[N*MotionGpuInputRows+12][0],4);
    Rows[N*MotionGpuInputRows+12][1]:=Ord(Input.Cached);
    J:=FrameBases[I];Move(J,Rows[N*MotionGpuInputRows+14][0],4);Inc(N);
  end;
 {$ifndef MOTION_NO_COMPUTE}
  MotionPriorErrors('dispatch motion');
  glGetIntegeri_v(GL_MAX_COMPUTE_WORK_GROUP_COUNT,0,@MaxGroups);if N>MaxGroups then raise EArgumentException.Create('Hair batch too large');
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  glGetIntegerv(GL_COPY_READ_BUFFER_BINDING,@ReadBuffer);glGetIntegerv(GL_COPY_WRITE_BUFFER_BINDING,@WriteBuffer);
  for I:=0 to 5 do begin glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,I,@OldBindings[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,I,@Starts[I]);glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,I,@Sizes[I])end;
  try
    if ProfilesDirty then begin glBindBuffer(GL_SHADER_STORAGE_BUFFER,ProfileBuffer);glBufferData(GL_SHADER_STORAGE_BUFFER,Int64(Length(Profiles))*16,@Profiles[0],GL_STATIC_DRAW);ProfilesDirty:=False end;
    NeedBytes:=Int64(States.Count)*MotionGpuStateRows*16;
    if NeedBytes>StateBytes then begin
      GlError:=glGetError();if GlError<>GL_NO_ERROR then raise EInvalidOperation.CreateFmt('Motion prior GL error $%s before state growth',[IntToHex(GlError,4)]);
      NeedBytes:=Max(NeedBytes,Max(StateBytes*2,Int64(65536)));
      glGenBuffers(1,@NewBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,NewBuffer);glBufferData(GL_COPY_WRITE_BUFFER,NeedBytes,nil,GL_DYNAMIC_DRAW);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Motion state allocation $%s bytes=%d',[IntToHex(GlError,4),NeedBytes])end;
      if StateBytes>0 then begin glBindBuffer(GL_COPY_READ_BUFFER,StateBuffer);glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,0,0,StateBytes)end;
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Motion state copy $%s source=%d bytes=%d new=%d',[IntToHex(GlError,4),StateBuffer,StateBytes,NeedBytes])end;
      ReplaceSavedBuffer(StateBuffer,NewBuffer);
      glDeleteBuffers(1,@StateBuffer);StateBuffer:=NewBuffer;StateBytes:=NeedBytes;
    end;
    NeedBytes:=Int64(RetainedInputs.Count)*CharacterMotionOutputRows*16;
    NeedBytes:=Max(NeedBytes,Int64(Length(CacheSeed))*16);
    if NeedBytes>CacheBytes then begin
      GlError:=glGetError();if GlError<>GL_NO_ERROR then raise EInvalidOperation.CreateFmt('Motion prior GL error $%s before cache growth',[IntToHex(GlError,4)]);
      NeedBytes:=Max(NeedBytes,Max(CacheBytes*2,Int64(65536)));
      glGenBuffers(1,@NewBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,NewBuffer);glBufferData(GL_COPY_WRITE_BUFFER,NeedBytes,nil,GL_DYNAMIC_DRAW);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin glDeleteBuffers(1,@NewBuffer);raise EInvalidOperation.CreateFmt('Motion cache allocation $%s bytes=%d',[IntToHex(GlError,4),NeedBytes])end;
      if CacheBytes>0 then begin glBindBuffer(GL_COPY_READ_BUFFER,CacheBuffer);glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,0,0,CacheBytes)end
      else if Length(CacheSeed)>0 then glBufferSubData(GL_COPY_WRITE_BUFFER,0,Int64(Length(CacheSeed))*16,@CacheSeed[0]);
      GlError:=glGetError();if GlError<>GL_NO_ERROR then begin
        SourceBytes:=-1;DestinationBytes:=-1;
        glGetBufferParameteri64v(GL_COPY_READ_BUFFER,GL_BUFFER_SIZE,@SourceBytes);
        glGetBufferParameteri64v(GL_COPY_WRITE_BUFFER,GL_BUFFER_SIZE,@DestinationBytes);
        glDeleteBuffers(1,@NewBuffer);
        raise EInvalidOperation.CreateFmt('Motion cache copy $%s source=%d bytes=%d actual=%d new=%d actual=%d state=%d input=%d saved=%d/%d/%d',
          [IntToHex(GlError,4),CacheBuffer,CacheBytes,SourceBytes,NeedBytes,DestinationBytes,StateBuffer,InputBuffer,OldBuffer,ReadBuffer,WriteBuffer]);
      end;
      ReplaceSavedBuffer(CacheBuffer,NewBuffer);
      glDeleteBuffers(1,@CacheBuffer);CacheBuffer:=NewBuffer;CacheBytes:=NeedBytes;CacheSeed:=nil;
    end;
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,StateBuffer);
    for I:=0 to States.Count-1 do if States[I]<>nil then begin S:=TMotionState(States[I]);if S.Dirty then begin glBufferSubData(GL_SHADER_STORAGE_BUFFER,Int64(I)*MotionGpuStateRows*16,MotionGpuStateRows*16,@S.Seed[0]);if glGetError()<>GL_NO_ERROR then raise EInvalidOperation.Create('GPU state seed upload failed');S.Dirty:=False end end;
    if N>0 then begin glBindBuffer(GL_SHADER_STORAGE_BUFFER,InputBuffer);glBufferData(GL_SHADER_STORAGE_BUFFER,Int64(Length(Rows))*16,@Rows[0],GL_STREAM_DRAW)end;
    glUseProgram(ProgramId);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,ProfileBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,1,StateBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,2,InputBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,3,OutputBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,4,CacheBuffer);glBindBufferBase(GL_SHADER_STORAGE_BUFFER,5,FrameBuffer);
    glUniform1ui(ActorLocation,N);MotionCheckError('Motion dispatch resources');
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT);if N>0 then glDispatchCompute(N,1,1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT or GL_BUFFER_UPDATE_BARRIER_BIT or GL_TEXTURE_FETCH_BARRIER_BIT);
    MotionCheckError('Motion compute dispatch');
    for I:=0 to High(Inputs)do if Inputs[I]<>nil then begin
      Supports(Inputs[I],ICharacterMotionInput,V);Input:=TMotionInput(V.Instance);S:=TMotionState(Input.State.Instance);
      if Duplicate[I]>=0 then begin
        if Bases[I]<>Bases[Duplicate[I]]then begin
          glBindBuffer(GL_COPY_READ_BUFFER,OutputBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,OutputBuffer);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(Bases[Duplicate[I]])*16,Int64(Bases[I])*16,CharacterMotionOutputRows*16);
        end;
        if FrameBases[I]<>FrameBases[Duplicate[I]]then begin
          glBindBuffer(GL_COPY_READ_BUFFER,FrameBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,FrameBuffer);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(FrameBases[Duplicate[I]])*16,Int64(FrameBases[I])*16,16);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(FrameBases[Duplicate[I]]+2)*16,Int64(FrameBases[I]+2)*16,S.Profile.DynamicCount*16);
        end;
        if not Input.Cached then begin
          glBindBuffer(GL_COPY_READ_BUFFER,OutputBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,CacheBuffer);
          glCopyBufferSubData(GL_COPY_READ_BUFFER,GL_COPY_WRITE_BUFFER,Int64(Bases[I])*16,Int64(Input.CacheSlot)*CharacterMotionOutputRows*16,CharacterMotionOutputRows*16);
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
    for I:=0 to 5 do if(OldBindings[I]<>0)and(Sizes[I]>0)then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,I,OldBindings[I],Starts[I],Sizes[I])else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,I,OldBindings[I]);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);glBindBuffer(GL_COPY_READ_BUFFER,ReadBuffer);glBindBuffer(GL_COPY_WRITE_BUFFER,WriteBuffer);
    { A preceding close callback can delete the current program. GL keeps it
      alive until our glUseProgram, then destroys it. Do not rebind that name. }
    if Closing and(OldProgram<>0)and(glIsProgram(OldProgram)=GL_FALSE)then OldProgram:=0;
    glUseProgram(OldProgram);
  end;
 {$endif}
end;
procedure ResetMotionState(const State:ICharacterMotionState;const NumericState:TCharacterMotionState);
var S:TMotionState;I:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing GPU motion state');S:=TMotionState(State.Instance);
  if Length(S.Pending)>0 then S.Manager.ReadState(S);
  S.Initial:=NumericState;SetLength(S.Seed,MotionGpuStateRows);
  for I:=0 to High(S.Seed)do S.Seed[I]:=Default(TAvatarComputeVec4);
  S.Seed[0][0]:=Ord(NumericState.Dynamics.Initialized);S.Seed[0][1]:=NumericState.Dynamics.Phase;
  S.Seed[0][2]:=NumericState.BreathPhase;S.Seed[0][3]:=NumericState.BreathLoad;
  for I:=0 to 3 do begin
    S.Seed[1][I]:=NumericState.Dynamics.Velocity[I];
    S.Seed[2][I]:=NumericState.Dynamics.Frame.Muscle[I];S.Seed[3][I]:=NumericState.Dynamics.Frame.Muscle[I+4];
    S.Seed[4][I]:=NumericState.Dynamics.Frame.Tissue[I];
  end;
  S.Seed[5][0]:=NumericState.Dynamics.Frame.SeatCompression[0];S.Seed[5][1]:=NumericState.Dynamics.Frame.SeatCompression[1];
  S.Seed[6][0]:=NumericState.FabricBlend;S.Seed[6][1]:=NumericState.HemPull;S.Seed[6][2]:=NumericState.StartHemPull;S.Seed[6][3]:=NumericState.AdjustTime;
  S.Seed[7][0]:=Ord(NumericState.AdjustActive);
  S.Seed[8][0]:=NumericState.SkinTime;S.Seed[8][1]:=NumericState.LimbEffort;S.Seed[8][2]:=NumericState.LimbLast;
  { Preserve the CPU Double clock over long rides. The otherwise unused W
    stores the rounding residual, rather than accumulating into one float. }
  S.Seed[8][3]:=NumericState.SkinTime-Double(S.Seed[8][0]);
  for I:=0 to 3 do S.Seed[9][I]:=NumericState.Cloth.Data[I];
  Move(S.Serial,S.Seed[10][0],4);S.Submitted:=S.Serial;S.Pending:=nil;S.Dirty:=True;
end;
function CreateMotionState(const Profile:TCharacterMotionProfile;const Initial:TCharacterMotionState):ICharacterMotionState;
var S:TMotionState;
begin
  if(Profile.DynamicCount<4)or(Profile.DynamicCount>17)then raise EArgumentException.Create('Motion dynamic span unsupported');
  if Manager=nil then Manager:=TMotionManager.Create;
  S:=TMotionState.Create;S.Manager:=Manager;S.Profile:=Profile;S.Slot:=Manager.States.IndexOf(nil);
  if S.Slot<0 then S.Slot:=Manager.States.Add(S)else Manager.States[S.Slot]:=S;
  if Length(Manager.Profiles)<S.Slot+1 then SetLength(Manager.Profiles,S.Slot+1);
  Manager.ProfilesDirty:=True;Result:=S;ResetMotionState(Result,Initial);
end;
function CreateMotionInput(const State:ICharacterMotionState;const Gait:TGaitFrame;Dt,Speed,Effort:Single):IInterface;
var Input:TMotionInput;S:TMotionState;N,I:Integer;
begin
  if(State=nil)or IsNan(Dt)or IsInfinite(Dt)or IsNan(Speed)or IsInfinite(Speed)or
    IsNan(Effort)or IsInfinite(Effort)then raise EArgumentException.Create('Invalid GPU motion input');
  S:=TMotionState(State.Instance);
  if S.Manager.Failed<>'' then raise EInvalidOperation.Create('GPU state manager disabled: '+S.Manager.Failed);
  if Length(S.Pending)>=256 then raise EInvalidOperation.Create('GPU motion history requires transition flush');
  Inc(S.Serial);if S.Serial=0 then Inc(S.Serial);
  Input:=TMotionInput.Create;Input.State:=State;Input.Serial:=S.Serial;SetLength(Input.Rows,MotionGpuInputRows);
  Input.Rows[1][0]:=Dt;Input.Rows[1][1]:=Speed;Input.Rows[1][2]:=Effort;Input.Rows[1][3]:=S.Profile.Composition;
  Input.Rows[2][0]:=Gait.Phase;Input.Rows[2][1]:=Gait.Duty;Input.Rows[2][2]:=Gait.Cadence/120;Input.Rows[2][3]:=Gait.Scale;
  Input.Rows[3][0]:=Gait.Amount;Input.Rows[3][1]:=Gait.Run;Input.Rows[3][2]:=Ord(S.Profile.ClothEnabled);Input.Rows[3][3]:=Ord(S.Profile.UseDynamics);
  for I:=0 to 31 do Input.Rows[4+I div 4][I mod 4]:=Gait.WalkHeight[I];
  Input.Rows[13][0]:=Ord(S.Profile.GarmentAdjusted);Input.Rows[13][1]:=S.Profile.GarmentEase;Input.Rows[13][2]:=S.Profile.GarmentLengthEase;Input.Rows[13][3]:=S.Profile.DynamicCount;
  Result:=Input;N:=Length(S.Pending);SetLength(S.Pending,N+1);S.Pending[N].Serial:=S.Serial;S.Pending[N].Rows:=Input.Rows;S.Pending[N].InputObject:=Input;S.Pending[N].Gait:=Gait;
  Input.CacheSlot:=S.Manager.RetainedInputs.IndexOf(nil);if Input.CacheSlot<0 then Input.CacheSlot:=S.Manager.RetainedInputs.Add(Input)else S.Manager.RetainedInputs[Input.CacheSlot]:=Input;
end;
procedure DispatchMotionGpu(const Inputs:array of IInterface;const OutputBases,FrameBases:array of Integer;OutputBuffer,FrameBuffer:Cardinal);
begin if Manager<>nil then Manager.DispatchAll(Inputs,OutputBases,FrameBases,OutputBuffer,FrameBuffer)end;
function MotionDynamicCount(const Input:IInterface):Integer;
var V:ICharacterMotionInput;S:TMotionState;
begin
  if not Supports(Input,ICharacterMotionInput,V)then raise EArgumentException.Create('Invalid GPU motion packet');
  S:=TMotionState(TMotionInput(V.Instance).State.Instance);Result:=S.Profile.DynamicCount;
end;
procedure SyncMotionState(const State:ICharacterMotionState;out NumericState:TCharacterMotionState);
var S:TMotionState;I:Integer;
begin
  if State=nil then raise EArgumentException.Create('Missing GPU motion state');S:=TMotionState(State.Instance);S.Manager.ReadState(S);
  NumericState:=DecodeMotionSeed(S);
end;
function MotionGpuCanSubmit(const State:ICharacterMotionState):Boolean;
begin
  Result:=(State=nil)or((TMotionState(State.Instance).Manager.Failed='')and(Length(TMotionState(State.Instance).Pending)<256));
end;
function MotionShader:AnsiString;
begin
  Result:=
    '#version 430 core'#10 +
    'layout(local_size_x=1) in;'#10 +
    'layout(std430,binding=0) readonly buffer Profiles { vec4 profile[]; };'#10 +
    'layout(std430,binding=1) buffer States { vec4 state[]; };'#10 +
    'layout(std430,binding=2) readonly buffer Inputs { vec4 inputs[]; };'#10 +
    'layout(std430,binding=3) buffer Output { vec4 outputRows[]; };'#10 +
    'layout(std430,binding=4) buffer Retained { vec4 retainedRows[]; };'#10 +
    'layout(std430,binding=5) buffer BodyFrames { vec4 bodyFrames[]; };'#10 +
    'uniform uint actorCount;'#10 +
    'const int OUTROWS=32,INPUTROWS=16;'#10 +
    'const float PI=3.14159265358979323846;'#10 +
    'float duty,rate,scale,amount,run,heights[32];'#10 +
    'float blend(float a,float b,float t){return a+(b-a)*clamp(t,0.0,1.0);}'#10 +
    'float ease(float t){t=clamp(t,0.0,1.0);return t*t*(3.0-2.0*t);}'#10 +
    '// RiderMotion.SmoothUnit uses a quintic transition for breathing rate.'#10 +
    'float breathEase(float t){t=clamp(t,0.0,1.0);return t*t*t*(t*(t*6.0-15.0)+10.0);}'#10 +
    'float support(float p,float d){p=fract(p+2);d=clamp(d,.12,.75);return p<d?sin(PI*p/d)*PI/(4*d):0;}'#10 +
    'float integral1(float x,float d){return x<d?(1-cos(PI*x/d))*.25:.5;}'#10 +
    'float integral2(float x,float d){return x<d?x*.25-d*sin(PI*x/d)/(4*PI):x*.5-d*.25;}'#10 +
    'void vertical(float p,out float h,out float v,out float a){'#10 +
    ' p=fract(p*2+4)*.5;float d=clamp(duty,.12,.75),f=max(rate,.1),a0=integral1(.5,d),v0=-(.75-.5*d-a0);'#10 +
    ' h=9.81/(f*f)*(v0*p+integral2(p,d)+integral2(p+.5,d)-integral2(.5,d)-a0*p-.5*p*p);'#10 +
    ' v=9.81/f*(v0+integral1(p,d)+integral1(p+.5,d)-a0-p);a=9.81*(support(p,d)+support(p+.5,d)-1);'#10 +
    '}'#10 +
    'void bodyMotion(float p,out float h,out float v,out float a){'#10 +
    ' if(amount<=0){h=heights[0];v=0;a=0;return;}'#10 +
    ' if(run>=1){vertical(p,h,v,a);h*=amount;v*=amount;a*=amount;return;}'#10 +
    ' float t=fract(p+2)*32;int i=int(floor(t));t-=float(i);'#10 +
    ' float p0=heights[(i+31)%32],p1=heights[i%32],p2=heights[(i+1)%32],p3=heights[(i+2)%32];'#10 +
    ' float c0=(p0+4*p1+p2)/6,c1=(p2-p0)*.5,c2=(p0-2*p1+p2)*.5,c3=(-p0+3*p1-3*p2+p3)/6,w=32*rate;'#10 +
    ' h=c0+t*(c1+t*(c2+t*c3));v=(c1+t*(2*c2+t*3*c3))*w;a=(2*c2+t*6*c3)*w*w;'#10 +
    ' if(run<=0)return;float rh,rv,ra;vertical(p,rh,rv,ra);h=blend(h,rh*amount,run);v=blend(v,rv*amount,run);a=blend(a,ra*amount,run);'#10 +
    '}'#10 +
    'void main(){uint actor=gl_GlobalInvocationID.x;if(actor>=actorCount)return;int ib=int(actor)*INPUTROWS;uvec4 addr=floatBitsToUint(inputs[ib]);int sb=int(addr.x)' +
    ',ob=int(addr.z);uint serial=addr.w;'#10 +
    ' int cacheBase=int(floatBitsToUint(inputs[ib+12].x)),frameBase=int(floatBitsToUint(inputs[ib+14].x));vec4 result[OUTROWS];'#10 +
    ' if(inputs[ib+12].y!=0.0){for(int i=0;i<OUTROWS;i++)result[i]=retainedRows[cacheBase+i];}'#10 +
    ' else {'#10 +
    '  vec4 clock=state[sb],velocity=state[sb+1],muscle0=state[sb+2],muscle1=state[sb+3],tissue=state[sb+4],seat=state[sb+5];'#10 +
    '  vec4 fabric=state[sb+6],flags=state[sb+7],skin=state[sb+8],cloth=state[sb+9];'#10 +
    '  float dt=clamp(inputs[ib+1].x,0.0,.1),speed=inputs[ib+1].y,effort=inputs[ib+1].z,composition=inputs[ib+1].w;'#10 +
    '  float phase=inputs[ib+2].x;duty=inputs[ib+2].y;rate=inputs[ib+2].z;scale=inputs[ib+2].w;'#10 +
    '  amount=inputs[ib+3].x;run=inputs[ib+3].y;bool clothEnabled=inputs[ib+3].z!=0.0,useDynamics=inputs[ib+3].w!=0.0;'#10 +
    '  for(int i=0;i<32;i++)heights[i]=inputs[ib+4+i/4][i%4];'#10 +
    '  uint last=floatBitsToUint(state[sb+10].x);'#10 +
    '  if(int(serial-last)>0){'#10 +
    '   if(clock.x==0.0){clock.x=1.0;clock.y=phase;velocity=vec4(0);muscle0=vec4(.04);muscle1=vec4(.04);tissue=vec4(0);seat=vec4(0);}'#10 +
    '   if(dt>0.0){float delta=phase-clock.y;if(delta>.5)delta-=1.0;else if(delta<-.5)delta+=1.0;'#10 +
    '    // CPU Ceil(Dt*240) multiplies Single before rounding. Promoting Dt to'#10 +
    '    // double changes 1/60 from four to five integration steps.'#10 +
    '    int steps=max(1,int(ceil(dt*240.0)));float h=dt/float(steps),softness=1.0-clamp(composition,0.0,1.0),size=max(.6,scale);'#10 +
    '    for(int step=1;step<=steps;step++){float pphase=clock.y+delta*float(step)/float(steps);float loads[2];float totalSupport=0.0;'#10 +
    '     for(int side=0;side<2;side++){float p=fract(pphase+float(1-side)*.5+2.0);loads[side]=support(p,duty);totalSupport+=loads[side];}'#10 +
    '     float bh,bv,ba;bodyMotion(pphase,bh,bv,ba);float loadScale=totalSupport>.00001?max(0.0,1.0+ba/9.81)/totalSupport:0.0;'#10 +
    '     for(int side=0;side<2;side++){float p=fract(pphase+float(1-side)*.5+2.0),u=p/max(.2,duty);loads[side]*=loadScale;'#10 +
    '      for(int j=0;j<4;j++){float activation;if(j==0)activation=loads[side]*.38*max(0.0,1.0-u*.8);else if(j==1)activation=loads[side]*.48*max(0.0,1.0-u*.7);else ' +
    'if(j==2)activation=.22*max(0.0,cos(2.0*PI*(p-.90)));else activation=loads[side]*.55*ease((u-.3)/.45);'#10 +
    '       float target=clamp(.04+amount*activation*(.6+.4*effort),0.0,1.0);float m=side==0?muscle0[j]:muscle1[j];float response=target>m?.035:.08;m+=(target-m)*(1.' +
    '0-exp(-h/response));if(side==0)muscle0[j]=m;else muscle1[j]=m;}}'#10 +
    '     for(int j=0;j<4;j++){int side=j%2,c=j>=2?1:0;float m=side==0?muscle0[c]:muscle1[c];float omega=2.0*PI*(5.0-1.5*softness+1.8*m)/sqrt(size),damping=.25+.13*(' +
    '1.0-softness)+.16*m;'#10 +
    '      float target=.0015*size*amount*(loads[side]-.5)*(.35+.65*softness),response=blend(.12,.24,run)*(.45+.55*softness);'#10 +
    '      velocity[j]=(velocity[j]+h*(omega*omega*(target-tissue[j])-ba*response))/(1.0+2.0*damping*omega*h);tissue[j]=clamp(tissue[j]+h*velocity[j],-.012*size,.012' +
    '*size);}'#10 +
    '    }clock.y=phase;'#10 +
    '   }'#10 +
    '   float response=effort>clock.w?4.0:10.0;clock.w+=(clamp(effort,0.0,2.0)-clock.w)*(1.0-exp(-dt/response));clock.z=fract(clock.z+dt*(12.0+42.0*breathEase(clock.' +
    'w/1.6))/60.0);'#10 +
    '   if(flags.x!=0.0){fabric.w+=dt;fabric.x=ease((fabric.w-.75)/.9);if(fabric.w>=2.8)flags.x=0.0;}else fabric.x=min(1.0,fabric.x+dt/1.25);'#10 +
    '   fabric.y=fabric.z+(inputs[ib+13].x-fabric.z)*ease(fabric.x);'#10 +
    '   float target=clamp(effort/1.25,0.0,1.0);if(dt<=0.0)skin.y=target;else skin.y+=(target-skin.y)*(1.0-exp(-dt*5.0));if(abs(skin.y-skin.z)>.0005)skin.z=skin.y;'#10 +
    '   double skinTime=double(skin.x)+double(skin.w)+double(dt);'#10 +
    '   skin.x=float(skinTime);skin.w=float(skinTime-double(skin.x));'#10 +
    '   if(clothEnabled&&dt>0.0){cloth.x+=dt;float acceleration=clamp((speed-cloth.w)/dt,-8.0,8.0);cloth.w=speed;int n=max(1,int(ceil(double(dt)/.01)));float step=dt' +
    '/float(n);for(int i=0;i<n;i++){cloth.z+=(speed*1.8+acceleration*.3-18.0*cloth.y-7.0*cloth.z)*step;cloth.y=clamp(cloth.y+cloth.z*step,-2.0,2.0);}}'#10 +
    '   state[sb]=clock;state[sb+1]=velocity;state[sb+2]=muscle0;state[sb+3]=muscle1;state[sb+4]=tissue;state[sb+5]=seat;state[sb+6]=fabric;state[sb+7]=flags;state[s' +
    'b+8]=skin;state[sb+9]=cloth;state[sb+10].x=uintBitsToFloat(serial);'#10 +
    '  }'#10 +
    '  for(int i=0;i<OUTROWS;i++)result[i]=vec4(0);'#10 +
    '  int dynamicCount=int(inputs[ib+13].w);result[0]=vec4(clamp(effort,0.0,2.0),useDynamics?0.0:fract(phase),float(dynamicCount),0);'#10 +
    '  result[2]=muscle0;result[3]=muscle1;result[4]=tissue/vec4(.12,.12,.10,.10);result[5]=vec4(seat.xy,0,useDynamics?1.0:0.0);'#10 +
    '  result[6]=vec4(1,0,0,0);result[7]=vec4(0,1,0,0);result[8]=vec4(0,0,1,0);result[9]=vec4(0,1,0,0);'#10 +
    '  result[19]=vec4((.5+.5*sin(clock.z*2.0*PI))*(.25+.75*clamp(clock.w/1.5,0.0,1.0)),clock.z,clock.w,0);'#10 +
    '  result[20]=vec4(ease(fabric.x),fabric.y,inputs[ib+13].y,inputs[ib+13].z);result[21]=vec4(inputs[ib+13].y,inputs[ib+13].z,fabric.y,0);'#10 +
    '  result[22]=vec4(0,skin.z,0,0);result[23]=clothEnabled?vec4(cloth.xy,0,0):vec4(0);'#10 +
    '  for(int i=0;i<OUTROWS;i++)retainedRows[cacheBase+i]=result[i];'#10 +
    ' }'#10 +
    ' for(int i=0;i<OUTROWS;i++)outputRows[ob+i]=result[i];'#10 +
    ' bodyFrames[frameBase]=result[0];int count=int(result[0].z);for(int i=0;i<count;i++)bodyFrames[frameBase+2+i]=result[2+i];'#10 +
    '}'#10;
end;
finalization
  FreeAndNil(Manager);
end.

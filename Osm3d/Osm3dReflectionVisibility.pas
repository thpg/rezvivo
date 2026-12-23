unit Osm3dReflectionVisibility;
{$ifdef ANDROID}{$define OpenGLES}{$endif}
{$mode objfpc}{$H+}
interface
uses CastleVectors, CastleRectangles, FPJson,
  {$ifdef OpenGLES}CastleGLES, RenderGLES{$else}CastleGL{$endif};
const
  ReflectionGroupsX=10;
  ReflectionGroupsY=6;
  ReflectionBlockCount=ReflectionGroupsX*ReflectionGroupsY;
type
  TReceiverBlock=packed record Liquid,Solid:LongWord end;
  TReceiverBlocks=array[0..ReflectionBlockCount-1] of TReceiverBlock;
  TReflectionCoverage=record
    Water,Film,NearCount,Middle,Peak,FilmBlocks,GlossBlocks:Integer;
  end;
  TReflectionTicket=record
    {$ifndef OpenGLES}
    Fence:GLsync;
    Mapped:Pointer;
    {$endif}
    Buffer:GLuint;
    Sequence,Epoch:QWord;
    Camera,Direction:TVector3;
  end;

  { Reflections use the last *completed* measurement of the opaque colour
    pass. A ticket is 60 pairs of words, never a texture or a depth readback.
    Invalidating a view does not block or reuse an in-flight buffer. }
  TOsmReflectionVisibility=class
  private
    FSlots:array[0..3] of TReflectionTicket;
    FPrograms:array[Boolean] of GLuint;
    FRectLocation:array[Boolean] of GLint;
    FView:TRectangle;
    FTexture:GLuint;
    FEye,FDirection:TVector3;
    FEnabled,FMultisample,FDisabled,FVisible:Boolean;
    FCoverage:TReflectionCoverage;
    FEpoch,FSequence,FUsedSequence,FSubmitted,FConsumed,FRejected,
      FBusy,FTraced,FSkipped,FFallbacks:QWord;
    FError:string;
    FPersistent:Boolean;
    FAge:Integer;
    function SourceReady:Boolean;
    procedure Consume;
    procedure Fail(const Msg:string);
  public
    destructor Destroy;override;
    procedure ContextClose;
    procedure Reset;
    procedure PreparePrograms;
    procedure BeginView(const Enabled:Boolean;const Eye,Direction:TVector3);
    procedure Sample;
    function ShouldTrace:Boolean;
    procedure Report(Dest:TJSONObject);
    property Enabled:Boolean read FEnabled;
    property Eye:TVector3 read FEye;
  end;

function CountReflectionCoverage(const Samples:TReceiverBlocks):TReflectionCoverage;
function SignificantReflection(const C:TReflectionCoverage;WasVisible:Boolean):Boolean;
function SameReflectionView(const A,B,DA,DB:TVector3):Boolean;

implementation
uses Math, SysUtils, CastleRenderContext, CastleShaderPreparation, CastleLog,
  Osm3dRtxMaterials;

function CountReflectionCoverage(const Samples:TReceiverBlocks):TReflectionCoverage;
var S:TReceiverBlock;N:Integer;
begin
  Result:=Default(TReflectionCoverage);
  for S in Samples do begin
    Inc(Result.Water,S.Liquid and $FFFF);
    Inc(Result.Film,S.Liquid shr 16);
    Inc(Result.FilmBlocks,Ord((S.Liquid shr 16)>0));
    Inc(Result.NearCount,S.Solid and $FFFF);
    Inc(Result.GlossBlocks,Ord((S.Solid and $FFFF)>0));
    N:=S.Solid shr 16;
    Inc(Result.Middle,N);
    Result.Peak:=Max(Result.Peak,N);
  end;
end;

function SignificantReflection(const C:TReflectionCoverage;WasVisible:Boolean):Boolean;
begin
  { 160 x 96 samples independent of window size. Water and reflective
    wet asphalt need appreciable coverage. A close pane or polished part
    can be smaller. Distant windows must also form a local patch, so
    hundreds of unrelated glints do not qualify as one mirror.
    Separate exit thresholds prevent chatter. Zero always switches off. }
  if WasVisible then
    Result:=(C.Water+C.Film>=29) or (C.NearCount>=4) or ((C.Middle>=52) and (C.Peak>=14))
  else
    Result:=(C.Water+C.Film>=54) or (C.NearCount>=8) or ((C.Middle>=83) and (C.Peak>=23));
end;

function SameReflectionView(const A,B,DA,DB:TVector3):Boolean;
begin
  Result:=((A-B).LengthSqr<=Sqr(5.0)) and (TVector3.DotProduct(DA,DB)>0.96);
end;

{$ifndef OpenGLES}
const
  VisibilitySource:AnsiString=
    'layout(local_size_x=16,local_size_y=16) in;'#10+
    'layout(std430,binding=0) writeonly buffer Stats {uvec2 results[];};'#10+
    'uniform ivec4 rect;'#10+
    '#ifdef PROBE_MS'#10+
    'layout(binding=0) uniform sampler2DMS sourceFrame;'#10+
    '#else'#10+
    'layout(binding=0) uniform sampler2D sourceFrame;'#10+
    '#endif'#10+
    'shared uint liquid,solid;'#10+
    'void main(){'#10+
    '  if(gl_LocalInvocationIndex==0u){liquid=0u;solid=0u;}'#10+
    '  barrier();'#10+
    '  ivec2 grid=ivec2(gl_NumWorkGroups.xy*gl_WorkGroupSize.xy);'#10+
    '  ivec2 p=rect.xy+((ivec2(gl_GlobalInvocationID.xy)*2+1)*rect.zw)/(2*grid);'#10+
    '  int code=int(texelFetch(sourceFrame,p,0).a*255.+.5);'#10+
    // Keep every receiver below the lowest pavement code. Ordinary alpha
    // blending can only increase the destination code on this target.
    // Reject isolated values produced by blended light / foliage boundaries.
    '  if(code>=235 && code<=238){'#10+
    '    ivec2 stepToCentre=ivec2(lessThan(p,rect.xy+rect.zw/2))*2-1;'#10+
    '    ivec2 q=clamp(p+stepToCentre,rect.xy,rect.xy+rect.zw-1);'#10+
    '    if(int(texelFetch(sourceFrame,q,0).a*255.+.5)!=code)code=0;'#10+
    '  }'#10+
    // Four non-overlapping 16-bit counters. Every material contributes
    // at most one atomic per tap. A 16x16 group cannot overflow a lane.
    '  if(code==235 || code==236)atomicAdd(liquid,code==235 ? 1u : 65536u);'#10+
    '  if(code==238 || code==237)atomicAdd(solid,code==238 ? 1u : 65536u);'#10+
    '  barrier();'#10+
    '  if(gl_LocalInvocationIndex==0u)'#10+
    '    results[gl_WorkGroupID.y*gl_NumWorkGroups.x+gl_WorkGroupID.x]=uvec2(liquid,solid);'#10+
    '}'#10;
function VisibilityProgram(MS:Boolean):GLuint;
var Source:AnsiString;P:PAnsiChar;Shader:GLuint;Ok:GLint;Log:array[0..1023]of AnsiChar;
begin
  Source:='#version 430 core'#10;
  if MS then Source+= '#define PROBE_MS'#10;
  Source+=VisibilitySource;
  Shader:=glCreateShader(GL_COMPUTE_SHADER);
  try
    P:=PAnsiChar(Source);glShaderSource(Shader,1,@P,nil);
    ShaderCompilationRequested('Osm3dReflectionVisibility');glCompileShader(Shader);
    glGetShaderiv(Shader,GL_COMPILE_STATUS,@Ok);
    if Ok=0 then begin
      glGetShaderInfoLog(Shader,SizeOf(Log),nil,@Log[0]);
      raise Exception.Create('Reflection visibility compile: '+string(PAnsiChar(@Log[0])));
    end;
    Result:=glCreateProgram();
    try
      glAttachShader(Result,Shader);
      ShaderLinkRequested('Osm3dReflectionVisibility');glLinkProgram(Result);
      glGetProgramiv(Result,GL_LINK_STATUS,@Ok);
      if Ok=0 then begin
        glGetProgramInfoLog(Result,SizeOf(Log),nil,@Log[0]);
        raise Exception.Create('Reflection visibility link: '+string(PAnsiChar(@Log[0])));
      end;
    except glDeleteProgram(Result);raise end;
  finally glDeleteShader(Shader) end;
end;
{$endif}

procedure TOsmReflectionVisibility.Reset;
begin
  Inc(FEpoch);FCoverage:=Default(TReflectionCoverage);
  FUsedSequence:=0;FVisible:=False;FAge:=0;
end;

procedure TOsmReflectionVisibility.Fail(const Msg:string);
begin
  FError:=Msg;FDisabled:=True;FEnabled:=False;
  SetRtxVisibilityProbe(False);Reset;
  WritelnWarning('RTX receiver visibility',Msg);
end;

procedure TOsmReflectionVisibility.PreparePrograms;
{$ifndef OpenGLES}
var MS:Boolean;
{$endif}
begin
  {$ifndef OpenGLES}
  if FDisabled or not Assigned(glDispatchCompute) or not Assigned(glFenceSync) then Exit;
  if FPrograms[True]<>0 then Exit;
  FPersistent:=(GL_VERSION_4_4 or GL_ARB_buffer_storage) and Assigned(glBufferStorage)
    and Assigned(glMapBufferRange);
  try
    for MS:=False to True do
      if FPrograms[MS]=0 then begin
        FPrograms[MS]:=VisibilityProgram(MS);
        FRectLocation[MS]:=glGetUniformLocation(FPrograms[MS],'rect');
      end;
  except
    on E:EShaderPreparationRequired do raise;
    on E:Exception do Fail(E.Message);
  end;
  {$endif}
end;

function TOsmReflectionVisibility.SourceReady:Boolean;
{$ifndef OpenGLES}
var Fbo,Kind,Name,Bits,SampleBuffers:GLint;
{$endif}
begin
  Result:=False;
  {$ifndef OpenGLES}
  if FDisabled or not RenderContext.ScreenEmissionTarget then Exit;
  PreparePrograms;
  if FPrograms[False]=0 then Exit;
  FView:=RenderContext.Viewport;
  if FView.IsEmpty then Exit;
  glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING,@Fbo);
  if Fbo=0 then Exit;
  glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,
    GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE,@Kind);
  if Kind<>GL_TEXTURE then Exit;
  glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,
    GL_FRAMEBUFFER_ATTACHMENT_ALPHA_SIZE,@Bits);
  if Bits<8 then Exit;
  glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,
    GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME,@Name);
  glGetIntegerv(GL_SAMPLE_BUFFERS,@SampleBuffers);
  FTexture:=Name;FMultisample:=SampleBuffers<>0;
  Result:=(Name<>0) and (FPrograms[FMultisample]<>0);
  {$endif}
end;

procedure TOsmReflectionVisibility.Consume;
{$ifndef OpenGLES}
var I,Best,OldBuffer:Integer;Status:GLenum;Samples:TReceiverBlocks;
{$endif}
begin
  {$ifndef OpenGLES}
  Best:=-1;
  for I:=0 to High(FSlots) do with FSlots[I] do if Fence<>nil then begin
    Status:=glClientWaitSync(Fence,0,0);
    if Status=GL_TIMEOUT_EXPIRED then Continue;
    if (Status<>GL_ALREADY_SIGNALED) and (Status<>GL_CONDITION_SATISFIED) then begin
      Fail('Visibility fence failed');Exit;
    end;
    glDeleteSync(Fence);Fence:=nil;
    if (Epoch=FEpoch) and (Sequence>FUsedSequence) and
       SameReflectionView(FEye,Camera,FDirection,Direction) then begin
      if (Best<0) or (Sequence>FSlots[Best].Sequence) then Best:=I;
    end else Inc(FRejected);
  end;
  if Best>=0 then begin
    { The fence is already signalled. A coherent, persistently mapped
      buffer avoids a per-frame driver readback and unrelated GPU stalls.
      On GL 4.3 read only the completed, dedicated buffer. }
    if FSlots[Best].Mapped<>nil then
      Move(FSlots[Best].Mapped^,Samples,SizeOf(Samples))
    else begin
      glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
      try
        glBindBuffer(GL_SHADER_STORAGE_BUFFER,FSlots[Best].Buffer);
        glGetBufferSubData(GL_SHADER_STORAGE_BUFFER,0,SizeOf(Samples),@Samples[0]);
      finally glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer) end;
    end;
    FAge:=0;
    FUsedSequence:=FSlots[Best].Sequence;Inc(FConsumed);
    FCoverage:=CountReflectionCoverage(Samples);
    FVisible:=SignificantReflection(FCoverage,FVisible);
  end;
  {$endif}
end;

procedure TOsmReflectionVisibility.BeginView(const Enabled:Boolean;const Eye,Direction:TVector3);
var Active:Boolean;Previous:TRectangle;
begin
  Previous:=FView;
  Active:=Enabled and SourceReady;
  if Enabled and not Active then Inc(FFallbacks);
  if (Active<>FEnabled) or (Active and
      ((Previous.Width<>FView.Width) or (Previous.Height<>FView.Height) or
       not SameReflectionView(Eye,FEye,Direction,FDirection))) then Reset;
  FEye:=Eye;FDirection:=Direction;
  FEnabled:=Active;
  SetRtxVisibilityProbe(Active);
  if Active then begin
    Inc(FAge);Consume;
    { When the GPU falls behind, never keep tracing a stale positive
      decision indefinitely. A completed ticket can still wake us. }
    if FAge>Length(FSlots) then begin
      FVisible:=False;FCoverage:=Default(TReflectionCoverage);
    end;
  end;
end;

function TOsmReflectionVisibility.ShouldTrace:Boolean;
begin
  Result:=FVisible;
  if FVisible then Inc(FTraced) else Inc(FSkipped);
end;

procedure TOsmReflectionVisibility.Sample;
{$ifndef OpenGLES}
const ReadFlags=GL_MAP_READ_BIT or GL_MAP_PERSISTENT_BIT or GL_MAP_COHERENT_BIT;
var I,Slot:Integer;OldBuffer,OldProgram,OldActive,OldTexture,Indexed:GLint;
    Offset,Bytes:GLint64;Target:GLenum;
{$endif}
begin
  {$ifndef OpenGLES}
  if not FEnabled then Exit;
  Slot:=-1;
  for I:=0 to High(FSlots) do if FSlots[I].Fence=nil then begin Slot:=I;Break end;
  if Slot<0 then begin Inc(FBusy);Exit end;
  glGetIntegerv(GL_CURRENT_PROGRAM,@OldProgram);
  glGetIntegerv(GL_ACTIVE_TEXTURE,@OldActive);glActiveTexture(GL_TEXTURE0);
  if FMultisample then begin
    Target:=GL_TEXTURE_2D_MULTISAMPLE;
    glGetIntegerv(GL_TEXTURE_BINDING_2D_MULTISAMPLE,@OldTexture);
  end else begin
    Target:=GL_TEXTURE_2D;
    glGetIntegerv(GL_TEXTURE_BINDING_2D,@OldTexture);
  end;
  glGetIntegerv(GL_SHADER_STORAGE_BUFFER_BINDING,@OldBuffer);
  glGetIntegeri_v(GL_SHADER_STORAGE_BUFFER_BINDING,0,@Indexed);
  Offset:=0;Bytes:=0;
  if Indexed<>0 then begin
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_START,0,@Offset);
    glGetInteger64i_v(GL_SHADER_STORAGE_BUFFER_SIZE,0,@Bytes);
  end;
  try
    with FSlots[Slot] do begin
      if Buffer=0 then begin
        glGenBuffers(1,@Buffer);glBindBuffer(GL_SHADER_STORAGE_BUFFER,Buffer);
        if FPersistent then begin
          glBufferStorage(GL_SHADER_STORAGE_BUFFER,SizeOf(TReceiverBlocks),nil,ReadFlags or GL_CLIENT_STORAGE_BIT);
          Mapped:=glMapBufferRange(GL_SHADER_STORAGE_BUFFER,0,SizeOf(TReceiverBlocks),ReadFlags);
          if Mapped=nil then begin Fail('Missing visibility mapping');Exit end;
        end else glBufferData(GL_SHADER_STORAGE_BUFFER,SizeOf(TReceiverBlocks),nil,GL_STREAM_READ);
      end;
      glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,Buffer);
      glBindTexture(Target,FTexture);
      glUseProgram(FPrograms[FMultisample]);
      glUniform4i(FRectLocation[FMultisample],FView.Left,FView.Bottom,FView.Width,FView.Height);
      glDispatchCompute(ReflectionGroupsX,ReflectionGroupsY,1);
      if not FPersistent then glMemoryBarrier(GL_BUFFER_UPDATE_BARRIER_BIT);
      { A coherent mapping only needs completion of the preceding write. }
      Fence:=glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);
      if Fence=nil then begin Fail('Missing visibility fence');Exit end;
      Inc(FSequence);Sequence:=FSequence;Epoch:=FEpoch;Camera:=FEye;Direction:=FDirection;
      Inc(FSubmitted);
    end;
  finally
    if (Indexed<>0) and (Bytes>0) then glBindBufferRange(GL_SHADER_STORAGE_BUFFER,0,Indexed,Offset,Bytes)
    else glBindBufferBase(GL_SHADER_STORAGE_BUFFER,0,Indexed);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER,OldBuffer);
    glUseProgram(OldProgram);glBindTexture(Target,OldTexture);glActiveTexture(OldActive);
  end;
  {$endif}
end;

procedure TOsmReflectionVisibility.ContextClose;
{$ifndef OpenGLES}
var I:Integer;MS:Boolean;
{$endif}
begin
  {$ifndef OpenGLES}
  for I:=0 to High(FSlots) do with FSlots[I] do begin
    if Fence<>nil then glDeleteSync(Fence);
    if Buffer<>0 then glDeleteBuffers(1,@Buffer);
    { Buffer deletion automatically unmaps the storage. }
    Fence:=nil;Buffer:=0;Mapped:=nil;
  end;
  for MS:=False to True do if FPrograms[MS]<>0 then begin
    glDeleteProgram(FPrograms[MS]);FPrograms[MS]:=0;
  end;
  {$endif}
  if FEnabled then SetRtxVisibilityProbe(False);
  FDisabled:=False;FEnabled:=False;FError:='';Reset;
end;

destructor TOsmReflectionVisibility.Destroy;
begin ContextClose;inherited end;

procedure TOsmReflectionVisibility.Report(Dest:TJSONObject);
begin
  Dest.Add('reflection_probe',FEnabled);
  Dest.Add('reflection_probe_persistent',FPersistent);
  Dest.Add('reflection_probe_age',FAge);
  Dest.Add('reflection_probe_msaa',FMultisample);
  Dest.Add('reflection_probe_error',FError);
  Dest.Add('reflection_probe_water',FCoverage.Water);
  Dest.Add('reflection_probe_film',FCoverage.Film);
  Dest.Add('reflection_probe_near',FCoverage.NearCount);
  Dest.Add('reflection_probe_mid',FCoverage.Middle);
  Dest.Add('reflection_probe_peak',FCoverage.Peak);
  Dest.Add('reflection_probe_film_blocks',FCoverage.FilmBlocks);
  Dest.Add('reflection_probe_gloss_blocks',FCoverage.GlossBlocks);
  Dest.Add('reflection_probe_visible',FVisible);
  Dest.Add('reflection_probe_sent',Int64(FSubmitted));
  Dest.Add('reflection_probe_ready',Int64(FConsumed));
  Dest.Add('reflection_probe_stale',Int64(FRejected));
  Dest.Add('reflection_probe_busy',Int64(FBusy));
  Dest.Add('reflection_probe_fallbacks',Int64(FFallbacks));
  Dest.Add('reflection_probe_traced',Int64(FTraced));
  Dest.Add('reflection_probe_skipped',Int64(FSkipped));
end;
end.

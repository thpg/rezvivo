{ The Trip garden shares the grass renderer's view, lifetime and GL state
  guard. All plants of one species and detail level are drawn in one call. }
unit Osm3dTripGarden;

{$mode objfpc}{$H+}
{$ifdef ANDROID}{$define OpenGLES}{$endif}
interface
uses CastleVectors, CastleFrustum, Osm3dTripFlora;
type
  TTripGardenFrame = record
    Camera: PtrUInt;
    Strength: Single;
    Motion, Rider: TVector4;
  end;
  TTripGardenStats = record
    Draws, Visible, Triangles, Sites: Integer;
  end;
  TTripGarden = class
  private type
    TBatch = record
      First, Elements, Count: Integer;
      Plants: array of TTripPlant;
    end;
  private
    FBatches: array[TTripSpecies, Boolean] of TBatch;
    FProgram, FVAO, FVertex, FElement, FInstances: Cardinal;
    FMatrix, FEye, FSun, FMotion, FRider, FSnow: Integer;
    FMeshBytes, FCapacity: Integer;
    FCamera: TVector3;
    FFrustum: TFrustum;
    FViewEnd: Single;
    FStats: TTripGardenStats;
    procedure Initialize;
  public
    constructor Create;
    destructor Destroy; override;
    procedure BeginView(const Camera:TVector3; const Frustum:TFrustum; ViewEnd:Single);
    procedure Collect(const Sites:TTripSites);
    procedure Draw(const Matrix,InverseWorld:TMatrix4; const Sun:TVector3; Snow:Single);
    function MemoryBytes: Integer;
  end;

var
  TripGardenFrame: TTripGardenFrame;
  TripGardenStats: TTripGardenStats;
function TripGardenActive(Camera: PtrUInt): Boolean; inline;
procedure CloseTripGarden(Camera: PtrUInt);

implementation
uses Math, SysUtils, CastleBoxes, Osm3dTripPlantMesh, Osm3dGpuAccount, TreeShaderSource,
  VegetationRenderOptions, {$ifdef OpenGLES}CastleGLES{$else}GL,GLExt{$endif};

function TripGardenActive(Camera: PtrUInt): Boolean;
begin
  Result:=(Camera<>0) and (TripGardenFrame.Camera=Camera) and (TripGardenFrame.Strength>0);
end;

procedure CloseTripGarden(Camera: PtrUInt);
begin
  if TripGardenFrame.Camera<>Camera then Exit;
  TripGardenFrame:=Default(TTripGardenFrame);
  TripGardenStats:=Default(TTripGardenStats);
end;

function Shader(Kind:GLenum; const Source:string):GLuint;
var S:string; P:PChar; OK:GLint; Log:array[0..4095] of Char;
begin
  S:=RenderShaderSource(Source,{$ifdef OpenGLES}True{$else}False{$endif});
  P:=PChar(S);
  Result:=glCreateShader(Kind);
  try
    glShaderSource(Result,1,@P,nil);
    BeforeVegetationShaderCompile('TripGarden');
    glCompileShader(Result);
    glGetShaderiv(Result,GL_COMPILE_STATUS,@OK);
    if OK=0 then
    begin
      glGetShaderInfoLog(Result,SizeOf(Log),nil,@Log[0]);
      raise Exception.Create('Trip garden shader: '+string(PChar(@Log[0])));
    end;
  except
    glDeleteShader(Result);
    raise;
  end;
end;

constructor TTripGarden.Create;
var OldVAO,OldBuffer:GLint;
begin
  inherited Create;
  glGetIntegerv(GL_VERTEX_ARRAY_BINDING,@OldVAO);
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);
  try
    Initialize;
  finally
    glBindVertexArray(OldVAO);
    glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);
  end;
end;

procedure TTripGarden.Initialize;
const
  VSCode:string = {$I Osm3dTripFlora.vert.inc};
  FSCode:string = {$I Osm3dTripFlora.frag.inc};
var
  VS,FS:GLuint;
  OK:GLint;
  Log:array[0..4095] of Char;
  Kind:TTripSpecies;
  Fine:Boolean;
  Mesh,Part:TTripMesh;
  NV,NI,J:Integer;
begin
  VS:=Shader(GL_VERTEX_SHADER,VSCode);
  try
    FS:=Shader(GL_FRAGMENT_SHADER,FSCode);
    try
      FProgram:=glCreateProgram();
      glAttachShader(FProgram,VS);
      glAttachShader(FProgram,FS);
      BeforeVegetationShaderLink('TripGarden');
      glLinkProgram(FProgram);
      glGetProgramiv(FProgram,GL_LINK_STATUS,@OK);
      if OK=0 then
      begin
        glGetProgramInfoLog(FProgram,SizeOf(Log),nil,@Log[0]);
        raise Exception.Create('Trip garden link: '+string(PChar(@Log[0])));
      end;
    finally glDeleteShader(FS) end;
  finally glDeleteShader(VS) end;
  FMatrix:=glGetUniformLocation(FProgram,'uMatrix');
  FEye:=glGetUniformLocation(FProgram,'uCamera');
  FSun:=glGetUniformLocation(FProgram,'uSun');
  FMotion:=glGetUniformLocation(FProgram,'uMotion');
  FRider:=glGetUniformLocation(FProgram,'uRider');
  FSnow:=glGetUniformLocation(FProgram,'uSnow');
  NV:=0;
  NI:=0;
  for Kind:=Low(Kind) to High(Kind) do for Fine:=False to True do
  begin
    Part:=BuildTripMesh(Kind,Fine);
    FBatches[Kind,Fine].First:=NI;
    FBatches[Kind,Fine].Elements:=Length(Part.Indices);
    SetLength(Mesh.Vertices,NV+Length(Part.Vertices));
    SetLength(Mesh.Indices,NI+Length(Part.Indices));
    Move(Part.Vertices[0],Mesh.Vertices[NV],Length(Part.Vertices)*SizeOf(TTripVertex));
    for J:=0 to High(Part.Indices) do Mesh.Indices[NI+J]:=NV+Part.Indices[J];
    NV:=Length(Mesh.Vertices);
    NI:=Length(Mesh.Indices);
  end;
  FMeshBytes:=NV*SizeOf(TTripVertex)+NI*SizeOf(LongWord);
  AccGenVertexArrays(1,@FVAO);
  AccGenBuffers(1,@FVertex);
  AccGenBuffers(1,@FElement);
  AccGenBuffers(1,@FInstances);
  glBindVertexArray(FVAO);
  glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,FElement);
  glBufferData(GL_ELEMENT_ARRAY_BUFFER,NI*SizeOf(LongWord),@Mesh.Indices[0],GL_STATIC_DRAW);
  glBindBuffer(GL_ARRAY_BUFFER,FVertex);
  glBufferData(GL_ARRAY_BUFFER,NV*SizeOf(TTripVertex),@Mesh.Vertices[0],GL_STATIC_DRAW);
  for J:=0 to 5 do glEnableVertexAttribArray(J);
  glVertexAttribPointer(0,3,GL_FLOAT,GL_FALSE,SizeOf(TTripVertex),nil);
  glVertexAttribPointer(1,3,GL_FLOAT,GL_FALSE,SizeOf(TTripVertex),Pointer(SizeOf(TVector3)));
  glVertexAttribPointer(5,3,GL_FLOAT,GL_FALSE,SizeOf(TTripVertex),Pointer(2*SizeOf(TVector3)));
  glVertexAttribPointer(2,4,GL_FLOAT,GL_FALSE,SizeOf(TTripVertex),Pointer(3*SizeOf(TVector3)));
  glVertexAttribDivisor(3,1);
  glVertexAttribDivisor(4,1);
end;

destructor TTripGarden.Destroy;
begin
  if FProgram<>0 then glDeleteProgram(FProgram);
  if FVAO<>0 then AccDeleteVertexArrays(1,@FVAO);
  if FVertex<>0 then AccDeleteBuffers(1,@FVertex);
  if FElement<>0 then AccDeleteBuffers(1,@FElement);
  if FInstances<>0 then AccDeleteBuffers(1,@FInstances);
  inherited Destroy;
end;

function TTripGarden.MemoryBytes: Integer;
begin
  Result:=FMeshBytes+FCapacity;
end;

procedure TTripGarden.BeginView(const Camera:TVector3; const Frustum:TFrustum; ViewEnd:Single);
var Kind:TTripSpecies; Fine:Boolean;
begin
  FStats:=Default(TTripGardenStats);
  FCamera:=Camera;
  FFrustum:=Frustum;
  FViewEnd:=Min(ViewEnd,{$ifdef OpenGLES}66.0{$else}105.0{$endif});
  for Kind:=Low(Kind) to High(Kind) do for Fine:=False to True do
    FBatches[Kind,Fine].Count:=0;
end;

function Smooth(X:Single):Single; inline;
begin
  X:=EnsureRange(X,0.0,1.0);
  Result:=X*X*(3-2*X);
end;

procedure TTripGarden.Collect(const Sites:TTripSites);
var
  I:Integer;
  Kind:TTripSpecies;
  Fine:Boolean;
  D2,D,R,H,Size,FarEnd:Single;
  Box:TBox3D;
  O:TVector3;
  P:TTripPlant;
begin
  Inc(FStats.Sites,Length(Sites));
  for I:=0 to High(Sites) do
  begin
    O:=Sites[I].Plant.Root.XYZ;
    D2:=(O-FCamera).LengthSqr;
    if D2>Sqr(FViewEnd) then Continue;
    Kind:=Sites[I].Species;
    P:=Sites[I].Plant;
    Size:=P.Root.W;
    R:=TripPlantRadius[Kind]*Size;
    H:=TripPlantHeight[Kind]*Size*P.Style.W;
    Box:=Box3D(O-Vector3(R+0.33,1.28*Size*P.Style.W,R+0.33),O+Vector3(R+0.33,H,R+0.33));
    if not FFrustum.Box3DCollisionPossibleSimple(Box) then Continue;
    D:=Sqrt(D2);
    FarEnd:=FViewEnd*Min(1.0,0.46+0.15*H);
    if D>=FarEnd then Continue;
    { Bloom into view and retreat before a close tracking camera enters
      a crown. Use horizontal clearance while the eye is below the tip. }
    P.Root.W:=Size*Smooth((FarEnd-D)/(FarEnd*0.23))*TripGardenFrame.Strength;
    if FCamera.Y<O.Y+H+1 then
      P.Root.W:=P.Root.W*Smooth((Sqrt(Sqr(O.X-FCamera.X)+Sqr(O.Z-FCamera.Z))-0.54*R)/(0.8*R+0.7));
    if P.Root.W<0.015 then Continue;
    Fine:=D<Min(42.0,H*8.6+7.0);
    {$ifdef OpenGLES}Fine:=Fine and (D<17.0);{$endif}
    with FBatches[Kind,Fine] do
    begin
      if Count=Length(Plants) then SetLength(Plants,Max(16,Count*2));
      Plants[Count]:=P;
      Inc(Count);
    end;
    Inc(FStats.Visible);
  end;
end;

procedure TTripGarden.Draw(const Matrix,InverseWorld:TMatrix4; const Sun:TVector3; Snow:Single);
var
  Kind:TTripSpecies;
  Fine:Boolean;
  Offset,Bytes:Integer;
  LightDir,LocalRider:TVector3;
begin
  if FStats.Visible=0 then begin TripGardenStats:=FStats;Exit end;
  if Sun.LengthSqr>0.0001 then LightDir:=-Sun.Normalize else LightDir:=Vector3(0,1,0);
  glEnable(GL_DEPTH_TEST);
  glDepthMask(GL_TRUE);
  glDisable(GL_CULL_FACE);
  glDisable(GL_BLEND);
  glUseProgram(FProgram);
  glUniformMatrix4fv(FMatrix,1,GL_FALSE,@Matrix);
  glUniform3fv(FEye,1,@FCamera);
  glUniform3fv(FSun,1,@LightDir);
  glUniform4fv(FMotion,1,@TripGardenFrame.Motion);
  LocalRider:=InverseWorld.MultPoint(TripGardenFrame.Rider.XYZ);
  glUniform4f(FRider,LocalRider.X,LocalRider.Y,LocalRider.Z,TripGardenFrame.Rider.W);
  glUniform1f(FSnow,Snow);
  glBindVertexArray(FVAO);
  glBindBuffer(GL_ARRAY_BUFFER,FInstances);
  FCapacity:=Max(FCapacity,(FStats.Visible*SizeOf(TTripPlant)+2047) and not 2047);
  glBufferData(GL_ARRAY_BUFFER,FCapacity,nil,GL_STREAM_DRAW);
  Offset:=0;
  for Kind:=Low(Kind) to High(Kind) do for Fine:=False to True do
    with FBatches[Kind,Fine] do if Count>0 then
    begin
      Bytes:=Count*SizeOf(TTripPlant);
      glBufferSubData(GL_ARRAY_BUFFER,Offset,Bytes,@Plants[0]);
      Inc(Offset,Bytes);
    end;
  Offset:=0;
  for Kind:=Low(Kind) to High(Kind) do for Fine:=False to True do
    with FBatches[Kind,Fine] do if Count>0 then
    begin
      glVertexAttribPointer(3,4,GL_FLOAT,GL_FALSE,SizeOf(TTripPlant),Pointer(PtrUInt(Offset)));
      glVertexAttribPointer(4,4,GL_FLOAT,GL_FALSE,SizeOf(TTripPlant),Pointer(PtrUInt(Offset+SizeOf(TVector4))));
      glDrawElementsInstanced(GL_TRIANGLES,Elements,GL_UNSIGNED_INT,Pointer(PtrUInt(First*SizeOf(LongWord))),Count);
      Inc(Offset,Count*SizeOf(TTripPlant));
      Inc(FStats.Draws);
      Inc(FStats.Triangles,(Elements div 3)*Count);
    end;
  TripGardenStats:=FStats;
end;
end.

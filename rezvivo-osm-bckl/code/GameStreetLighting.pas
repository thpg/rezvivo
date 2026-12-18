unit GameStreetLighting;
{$I castleconf.inc}

{ The render thread only snapshots CGE placement and consumes completed
  light selections. Grid uploads are tied to the texture resource, so
  restoring a GL context also restores the last published grid. }
interface

uses CastleVectors, CastleTransform, X3DNodes, X3DFields,
  Osm3dFixedLights, GameStreetLightGrid;

type
  TStreetGridNode=class(TShaderTextureNode)
  public
    Pixels:TFixedLampPoints;
    Serial:QWord;
  end;

  TStreetLighting=class
  private
    FNode:TStreetGridNode;
    FTransform:TSFMatrix4f;
    FWorker:TStreetLightWorker;
    FRequest:TStreetRequest;
    FReady:TStreetResult;
    FNextQuery:QWord;
    FSnapshotCenter:TVector3;
    FValid:Boolean;
    procedure Request(Root:TCastleTransform;const Eye,Forward:TVector3;NowTick:QWord;
      const Q:TBeamQuery);
  public
    constructor Create(Shader:TComposedShaderNode);
    destructor Destroy;override;
    function Update(Root:TCastleTransform;const Eye,Forward:TVector3;const View:TMatrix4;
      NowTick:QWord;GridEnabled:Boolean;const Q:TBeamQuery;out Lights,Bases:TFixedLampSelection):Boolean;
    function Count:Integer;
    function Serial:QWord;
    function Pending:Boolean;
    function Occluders:TBeamWalls;
  end;
implementation
uses Math, SysUtils, CastleRenderOptions, CastleInternalRenderer,
  CastleRendererInternalShader, CastleRendererInternalTextureEnv,
  {$ifdef OpenGLES}CastleGLES,RenderGLES{$else}CastleGL{$endif};

type
  TStreetGridResource=class(TSingleTextureResource)
  private
    FHandle:GLuint;
    FUploaded:QWord;
  protected
    class function IsClassForTextureNode(ANode:TAbstractTextureNode):Boolean;override;
    procedure PrepareCore(const RenderOptions:TCastleRenderOptions);override;
    procedure UnprepareCore;override;
  public
    function Bind(const TextureUnit:Cardinal):Boolean;override;
    function Enable(const TextureUnit:Cardinal;Shader:TShader;const Env:TTextureEnv):Boolean;override;
  end;

class function TStreetGridResource.IsClassForTextureNode(ANode:TAbstractTextureNode):Boolean;
begin Result:=ANode is TStreetGridNode end;

procedure TStreetGridResource.PrepareCore(const RenderOptions:TCastleRenderOptions);
begin end;

procedure TStreetGridResource.UnprepareCore;
begin
  if FHandle<>0 then glDeleteTextures(1,@FHandle);
  FHandle:=0; FUploaded:=0;
end;

function TStreetGridResource.Bind(const TextureUnit:Cardinal):Boolean;
var Data:TStreetGridNode;
begin
  Data:=TStreetGridNode(TextureNode);
  glActiveTexture(GL_TEXTURE0+TextureUnit);
  if FHandle=0 then begin
    glGenTextures(1,@FHandle);
    glBindTexture(GL_TEXTURE_2D,FHandle);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,0);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA16F,StreetGridSize,StreetGridSize,0,GL_RGBA,GL_FLOAT,nil);
  end else glBindTexture(GL_TEXTURE_2D,FHandle);
  if (FUploaded<>Data.Serial) and (Length(Data.Pixels)=StreetGridSize*StreetGridSize) then begin
    glTexSubImage2D(GL_TEXTURE_2D,0,0,0,StreetGridSize,StreetGridSize,GL_RGBA,GL_FLOAT,@Data.Pixels[0]);
    FUploaded:=Data.Serial;
  end;
  Result:=True;
end;

function TStreetGridResource.Enable(const TextureUnit:Cardinal;Shader:TShader;
  const Env:TTextureEnv):Boolean;
begin Result:=Bind(TextureUnit) end;

constructor TStreetLighting.Create(Shader:TComposedShaderNode);
begin
  inherited Create;
  FTransform:=TSFMatrix4f.Create(Shader,True,'fx_grid_view',TMatrix4.Zero);
  Shader.AddCustomField(FTransform);
  FNode:=TStreetGridNode.Create;
  Shader.AddCustomField(TSFNode.Create(Shader,True,'fx_lamp_grid',[TShaderTextureNode],FNode));
end;

destructor TStreetLighting.Destroy;
begin
  FWorker.Free;
  inherited;
end;

procedure TStreetLighting.Request(Root:TCastleTransform;const Eye,Forward:TVector3;NowTick:QWord;
      const Q:TBeamQuery);
var Inputs:TFixedLampBatches;Changed,Moved,HaveBeams:Boolean;I:Integer;
begin
  Moved:=(FRequest.Eye-Eye).LengthSqr>0.25;
  if (NowTick<FNextQuery) and ((FRequest.Eye-Eye).LengthSqr<64) and
     (TVector3.DotProduct(FRequest.Forward,Forward)>0.88) then Exit;
  FNextQuery:=NowTick+160;
  if (Length(FRequest.Batches)=0) or
     ((FSnapshotCenter-Eye).LengthSqr>Sqr(StreetGridMargin)) then FSnapshotCenter:=Eye;
  HaveBeams:=Q.BotCount>0;
  for I:=0 to High(Q.Beams) do if Q.Beams[I].Power>0.003 then HaveBeams:=True;
  SnapshotFixedLamps(Root,FSnapshotCenter,StreetGridExtent+StreetGridMargin+40,Inputs,HaveBeams);
  Changed:=not SameFixedLamps(Inputs,FRequest.Batches);
  if Changed then begin
    Inc(FRequest.Revision);
    { An adjacent tile may enter or leave while the job runs. Keep the
      previous solution for shared batches but never carry it to a new scene. }
    if FValid and ((Length(Inputs)=0) or (Length(FRequest.Batches)=0) or
       (Pointer(Inputs[0].Points)<>Pointer(FRequest.Batches[0].Points)) or
       (Pointer(Inputs[0].Walls)<>Pointer(FRequest.Batches[0].Walls)) or
       ((Eye-FReady.Grid.Origin).LengthSqr>Sqr(StreetGridMargin+24))) then
      FValid:=False;
    FRequest.Batches:=Inputs;
  end;
  { A parked free camera can still see moving headlights. }
  if not Changed and not Moved and (TVector3.DotProduct(FRequest.Forward,Forward)>0.9998)
     and ((Length(FReady.Grid.Walls)=0) or CompareMem(@Q,@FRequest.Headlights,SizeOf(Q))) then Exit;
  FRequest.Headlights:=Q;
  FRequest.Eye:=Eye;
  FRequest.Forward:=Forward;
  if Length(Inputs)=0 then begin
    FReady:=Default(TStreetResult);
    FNode.Pixels:=nil;
    Exit;
  end;
  if FWorker=nil then FWorker:=TStreetLightWorker.Create;
  FWorker.Submit(FRequest);
end;

function TStreetLighting.Update(Root:TCastleTransform;const Eye,Forward:TVector3;
  const View:TMatrix4;NowTick:QWord;GridEnabled:Boolean;const Q:TBeamQuery;
  out Lights,Bases:TFixedLampSelection):Boolean;
var Data:TStreetResult;M:TMatrix4;Delta:TVector3;
begin
  Request(Root,Eye,Forward,NowTick,Q);
  Result:=False;
  if (FWorker<>nil) and FWorker.TryTake(Data) and (Data.Revision=FRequest.Revision) then begin
    FReady:=Data;
    FValid:=True;
    if FNode.Serial<>Data.Grid.Serial then begin
      FNode.Pixels:=Data.Grid.Pixels;
      FNode.Serial:=Data.Grid.Serial;
    end;
    Result:=True;
  end;
  if FValid then begin
    Lights:=FReady.Selection;
    Bases:=FReady.Bases;
  end else begin
    Lights:=Default(TFixedLampSelection);
    Bases:=Default(TFixedLampSelection);
  end;
  M:=TMatrix4.Zero;
  if FValid and GridEnabled and (FReady.Grid.Count>0) then begin
    Delta:=Eye-FReady.Grid.Origin;
    M:=View;
    M.Columns[3]:=Vector4(Delta.X,Delta.Y,Delta.Z,1.0/StreetGridStep);
  end;
  if not TMatrix4.PerfectlyEquals(M,FTransform.Value) then FTransform.Send(M);
end;

function TStreetLighting.Occluders:TBeamWalls;
begin if FValid then Result:=FReady.Occluders else Result:=nil end;

function TStreetLighting.Count:Integer;
begin if FValid then Result:=FReady.Grid.Count else Result:=0 end;
function TStreetLighting.Serial:QWord;
begin Result:=FNode.Serial end;
function TStreetLighting.Pending:Boolean;
begin Result:=(Length(FRequest.Batches)>0) and (not FValid or (FReady.Revision<>FRequest.Revision)) end;

initialization
  TTextureResource.RegisterClass(TStreetGridResource);
finalization
  TTextureResource.UnregisterClass(TStreetGridResource);
end.

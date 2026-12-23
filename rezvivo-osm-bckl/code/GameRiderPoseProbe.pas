unit GameRiderPoseProbe;
{$I castleconf.inc}
interface
uses CastleScene, CastleViewport, CastleVectors, CastleRenderInstance, fpjson;
{ Explicit MCP diagnostic only. No readback or work in the normal frame. }
function DumpRiderPose(const Scene: TCastleScene; const Viewport:TCastleViewport;
  const ModelWorld:TMatrix4; const Source:ICastleRenderInstanceSource;
  const Path: string): TJSONObject;
implementation
uses SysUtils
  {$ifndef OpenGLES}, Classes, CastleShapes, CastleInternalRenderer, CastleTransform,
  CastleGL, CastleRendererInternalShader{$endif};

function DumpRiderPose(const Scene: TCastleScene; const Viewport:TCastleViewport;
  const ModelWorld:TMatrix4; const Source:ICastleRenderInstanceSource;
  const Path: string): TJSONObject;
{$ifndef OpenGLES}
var Shapes: TShapeList; Shape: TX3DRendererShape; I: Integer;
  Coordinates, Indices, Stride, Count, IndexCount: Cardinal;
  Posed: Boolean; OldBuffer: GLint; Data,PackedData: array of Single;
  ShapeCount,J:Integer;First,NormalOffset:Cardinal;
  Lease:IInterface;Packet:ICastleRenderInstance;
  Stream: TFileStream; Items: TJSONArray; Item: TJSONObject;
  Params: TRenderParams; Transform: TTransformation;
  Rigid: TJSONArray;
  SavedExportRanges: Boolean;
  function MatrixColumns(const M:TMatrix4):TJSONArray;
  var Col,Row:Integer;
  begin
    Result:=TJSONArray.Create;
    for Col:=0 to 3 do
      for Row:=0 to 3 do Result.Add(M.Data[Col,Row]);
  end;
  function ShapeTransform:TJSONArray;
  var M:TMatrix4;
  begin
    M:=Shape.State.Transformation.Transform;
    if Packet<>nil then M:=Packet.ShapeTransform(Shape,M);
    Result:=MatrixColumns(M);
  end;
{$endif}
begin
  {$ifdef OpenGLES}
  raise Exception.Create('Pose readback diagnostic requires desktop OpenGL');
  Result := nil;
  {$else}
  if (Scene=nil) or (Scene.Shapes=nil) then raise Exception.Create('No rider geometry');
  if (Viewport=nil)or(Viewport.Camera=nil)then raise Exception.Create('No rider viewport camera');
  if not Assigned(glGetBufferSubData) then raise Exception.Create('No buffer readback');
  Transform:=IdentityTransformation;
  Transform.Transform:=ModelWorld;
  if not ModelWorld.TryInverse(Transform.InverseTransform) then
    raise Exception.Create('Invalid rider transform');
  Items:=TJSONArray.Create;
  Result:=TJSONObject.Create;
  Result.Add('shapes',Items);
  Rigid:=TJSONArray.Create;
  Result.Add('rigid',Rigid);
  Result.Add('model_world',MatrixColumns(ModelWorld));
  Result.Add('layout','float32 position[3], normal[3], tangent[4]; local mesh space');
  Params:=TRenderParams.Create;
  Params.RenderingCamera:=TRenderingCamera.Create;
  { A shadow target deliberately bypasses facial visibility and can expose a
    stale TF buffer belonging to a hidden mouth. Use the real colour camera:
    the diagnostic compares only the source shapes selected by that draw. }
  Params.RenderingCamera.Target:=rtScreen;
  Params.RenderingCamera.FromCameraObject(Viewport.Camera);
  Params.Transformation:=@Transform;
  Packet:=nil;
  if Source<>nil then Packet:=Source.InstancePacket;
  Params.InstanceValues:=Packet;
  Stream:=nil;
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING,@OldBuffer);
  { The viewport restores its global policy after each draw. Permit a
    read of that draw's leased range here. DeformedQueryRange validates
    generation, revision and geometry before returning it. }
  SavedExportRanges:=ExportInstancePoseRanges;
  try
    ExportInstancePoseRanges:=True;
   try
    Stream:=TFileStream.Create(Path,fmCreate);
    { Follow the same submitted shape list and lease as the colour pass.
      Shared definitions have no per-cyclist pose on the source scene. }
    Shapes:=nil;
    if Source<>nil then ShapeCount:=Source.InstanceShapeCount
    else begin
      Shapes:=Scene.Shapes.TraverseList(True,True,False);
      ShapeCount:=Shapes.Count;
    end;
    for I:=0 to ShapeCount-1 do
    begin
      if Source<>nil then begin
        if not (Source.InstanceShape(I) is TX3DRendererShape) then Continue;
        Shape:=TX3DRendererShape(Source.InstanceShape(I))
      end else begin
        if not (Shapes[I] is TX3DRendererShape) then Continue;
        Shape:=TX3DRendererShape(Shapes[I]);
      end;
      if not Shape.State.SkinnedAnimatedShape then begin
        if Shape.Node<>nil then begin
          Item:=TJSONObject.Create;
          Rigid.Add(Item);
          Item.Add('name',Shape.Node.X3DName);
          Item.Add('local',ShapeTransform);
        end;
        Continue;
      end;
      if (Packet=nil) and (Shape.Node<>nil) and not Shape.Node.Visible then Continue;
      if Assigned(Scene.OnRenderShapeFilter) and
         not Scene.OnRenderShapeFilter(Shape.Node,Params) then Continue;
      if not Shape.DeformedQueryRange(Coordinates,Indices,Stride,Count,IndexCount,First,
        NormalOffset,Posed,Lease,Packet) or not Posed or (Count=0) then Continue;
      SetLength(Data,Count*10);
      glBindBuffer(GL_ARRAY_BUFFER,Coordinates);
      if (Stride=10*SizeOf(Single)) and (NormalOffset=3) then
        glGetBufferSubData(GL_ARRAY_BUFFER,Int64(First)*Stride,Count*Stride,@Data[0])
      else if (Stride=12*SizeOf(Single)) and (NormalOffset=4) then begin
        { Shared geometry is stored as three aligned vec4s. Preserve
          the diagnostic API's ten floats per vertex for both paths. }
        SetLength(PackedData,Count*12);
        glGetBufferSubData(GL_ARRAY_BUFFER,Int64(First)*Stride,Count*Stride,@PackedData[0]);
        for J:=0 to Integer(Count)-1 do begin
          Move(PackedData[J*12],Data[J*10],3*SizeOf(Single));
          Move(PackedData[J*12+4],Data[J*10+3],3*SizeOf(Single));
          Move(PackedData[J*12+8],Data[J*10+6],4*SizeOf(Single));
        end;
      end else raise Exception.Create('Unexpected posed vertex layout');
      Item:=TJSONObject.Create;
      Item.Add('name',Shape.Node.X3DName);
      Item.Add('local',ShapeTransform);
      Item.Add('offset',Stream.Position);
      Item.Add('vertices',Int64(Count));
      Item.Add('shared',Lease<>nil);
      Items.Add(Item);
      Stream.WriteBuffer(Data[0],Length(Data)*SizeOf(Single));
    end;
    Result.Add('bytes',Stream.Size);
    if Items.Count=0 then raise Exception.Create('No posed GPU buffers; enable pose cache and render first');
  except
    FreeAndNil(Result);
    raise;
   end;
  finally
    ExportInstancePoseRanges:=SavedExportRanges;
    glBindBuffer(GL_ARRAY_BUFFER,OldBuffer);
    Stream.Free;
    Params.RenderingCamera.Free;
    Params.Free;
  end;
  {$endif}
end;
end.

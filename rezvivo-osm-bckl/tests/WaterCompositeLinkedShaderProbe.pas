program WaterCompositeLinkedShaderProbe;
{$mode objfpc}{$H+}
{ GPU regression: use CGE's real Effect assembly and driver linking, not a
  source concatenation in test order. Execute under the shared GPU mutex. }
uses SysUtils, CastleWindow, CastleUIControls, CastleViewport, CastleScene,
  CastleCameras, CastleVectors, CastleImages, CastleGLShaders, CastleLog,
  CastleApplicationProperties, CastleInternalRenderer, CastleSceneInternalShape,
  CastleShapes, CastleTransform, CastleProjection, CastleRenderOptions,
  X3DNodes, X3DFields, Osm3dSceneLighting, Osm3dGroundComposite, Osm3dWaterShader, Osm3dWind, Osm3dTileX3D;

type
  TWarningCollector = class
    ShaderError: String;
    procedure Warning(const Category, Message: String);
  end;

procedure TWarningCollector.Warning(const Category, Message: String);
begin
  if (Pos('Cannot use GLSL shader', Message)<>0) or
     (Pos('shader not compiled', Message)<>0) or
     (Pos('program not linked', Message)<>0) then
    ShaderError:=ShaderError+Category+': '+Message+LineEnding;
end;

var Window: TCastleWindow; Viewport: TCastleViewport; Camera: TCastleCamera;
  OutputDir: String; Warnings: TWarningCollector; Water: TWaterCompositeShader;
  Frozen, Later: TRGBImage;
  Scene: TCastleScene; Ground, Wet: Boolean; Capture, ZeroSkip: Integer;

function BuildScene(const WithGround, WithWater: Boolean;
  const TileScale: Single = 0; const DX: Single = 0; const DZ: Single = 0): TCastleScene;
const
  AnchorX: Double = 8154412.358;
  AnchorZ: Double = -2335071.25;
var Root: TX3DRootNode; Shape: TShapeNode; App: TAppearanceNode;
  Material: TUnlitMaterialNode; Geometry: TIndexedFaceSetNode;
  Coordinates: TCoordinateNode; Effect: TEffectNode; V,F: TEffectPartNode;
  Attr: TFloatVertexAttributeNode;
  Tile: TTileMeshRec; I: Integer;
begin
  Root:=TX3DRootNode.Create;
  Shape:=TShapeNode.Create; Shape.X3DName:='LinkedGroundWater';
  Geometry:=TIndexedFaceSetNode.Create; Geometry.Solid:=False;
  Coordinates:=TCoordinateNode.Create;
  Coordinates.SetPoint([Vector3(-2-DX,0,-2-DZ),Vector3(2-DX,0,-2-DZ),
    Vector3(2-DX,0,2-DZ),Vector3(-2-DX,0,2-DZ)]);
  Geometry.Coord:=Coordinates; Geometry.SetCoordIndex([0,1,2,3,-1]);
  Attr:=TFloatVertexAttributeNode.Create; Attr.NameField:='materialId';
  Attr.NumComponents:=1; Attr.FdValue.Items.Add(20);Attr.FdValue.Items.Add(20);
  Attr.FdValue.Items.Add(20);Attr.FdValue.Items.Add(20); Geometry.FdAttrib.Add(Attr);
  if TileScale=0 then begin
    Attr:=TFloatVertexAttributeNode.Create; Attr.NameField:='waterScale';
    Attr.NumComponents:=1;
    for I:=0 to 3 do Attr.FdValue.Items.Add(1);
    Geometry.FdAttrib.Add(Attr);
  end;
  Shape.Geometry:=Geometry;
  App:=TAppearanceNode.Create; Material:=TUnlitMaterialNode.Create;
  Material.EmissiveColor:=Vector3(0.2,0.3,0.4); App.Material:=Material;
  Shape.Appearance:=App;
  if WithGround then begin
    Effect:=TEffectNode.Create; Effect.Language:=slGLSL;
    Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
    V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=GROUND_COMPOSITE_VS;
    F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
    F.Contents:=WIND_GLSL+LineEnding+GROUND_COMPOSITE_FS;
    Effect.SetParts([V,F]);
    Effect.AddCustomField(TSFInt32.Create(Effect,True,'u_ground_grid_cols',1));
    Effect.AddCustomField(TSFInt32.Create(Effect,True,'u_ground_grid_rows',1));
    Effect.AddCustomField(TSFFloat.Create(Effect,True,'rz_ground_capture',0));
    App.FdEffects.Add(Effect);
  end;
  if TileScale>0 then begin
    Tile:=Default(TTileMeshRec);
    SetLength(Tile.MatIds,4); SetLength(Tile.WaterScale,4);
    for I:=0 to 3 do begin
      Tile.MatIds[I]:=20; Tile.WaterScale[I]:=TileScale;
    end;
    AttachWaterScale(Shape,Tile,4,AnchorX+DX,AnchorZ+DZ,1);
  end;
  if WithWater then Water.ApplyToShape(Shape);
  Root.AddChildren(Shape);
  Result:=TCastleScene.Create(Window); Result.Load(Root,True);
  Result.Translation:=Vector3(DX,0,DZ);
  Viewport.Items.Add(Result);
end;

procedure SetEffectFloat(const Name: String; const Value: Single);
var Shape: TShapeNode; App: TAppearanceNode; I: Integer; Field: TX3DField;
begin
  Shape:=TShapeNode(Scene.RootNode.FindNode(TShapeNode,'LinkedGroundWater'));
  App:=TAppearanceNode(Shape.Appearance);
  for I:=0 to App.FdEffects.Count-1 do begin
    Field:=App.FdEffects[I].Field(Name,False);
    if Field is TSFFloat then TSFFloat(Field).Send(Value);
  end;
end;

procedure RenderAndCheck(const LabelText: String);
var Image: TRGBImage; Shape: TGLShape; Pass: TTotalRenderingPass;
  Found: Boolean;
begin
  Image:=Window.SaveScreen;
  try SaveImage(Image,OutputDir+LabelText+'.png'); finally Image.Free end;
  if Warnings.ShaderError<>'' then raise Exception.Create(Warnings.ShaderError);
  Shape:=TGLShape(Scene.Shapes.TraverseList(False,False)[0]); Found:=False;
  for Pass:=Low(Pass) to High(Pass) do
    if (Shape.ProgramCache[Pass]<>nil) and
       (Shape.ProgramCache[Pass].ShaderProgram<>nil) then Found:=True;
  if not Found then raise Exception.Create('No linked CGE program: '+LabelText);
  WriteLn('PASS linked CGE shader: '+LabelText);
end;

{ Draw one world-space patch from two tile origins. A moving normal map must
  agree after the coordinate change and still respond to the wave clock. }
procedure CheckWaterOrigin(const Scale: Single);
var A,B,C: TRGBImage; Error,Motion: Double;

  function CaptureAt(const DX,DZ,T: Single): TRGBImage;
  begin
    Scene:=BuildScene(False,True,Scale,DX,DZ);
    try
      SetEffectFloat('time',T);
      SetEffectFloat('rz_capture',1);
      Result:=Window.SaveScreen;
    finally FreeAndNil(Scene) end;
  end;

  function Difference(const Left,Right: TRGBImage): Double;
  var L,R: PByte; I,N: Integer;
  begin
    L:=Left.RawPixels; R:=Right.RawPixels;
    N:=Left.Width*Left.Height*3;
    Result:=0;
    for I:=0 to N-1 do Result:=Result+Sqr(Integer(L[I])-R[I]);
    Result:=Sqrt(Result/N)/255;
  end;

begin
  A:=nil; B:=nil; C:=nil;
  try
    A:=CaptureAt(0,0,42.32);
    B:=CaptureAt(576.125,-417.5,42.32);
    C:=CaptureAt(0,0,42.65);
    if Warnings.ShaderError<>'' then raise Exception.Create(Warnings.ShaderError);
    Error:=Difference(A,B); Motion:=Difference(A,C);
    if (Error>0.002) or (Motion<0.003) then
      raise Exception.CreateFmt('Water scale %.5f, tile drift %.6f, motion %.6f',
        [Scale,Error,Motion]);
    WriteLn('PASS water tile phase: ',Scale:0:5,' drift ',Error:0:7,' motion ',Motion:0:7);
  finally A.Free; B.Free; C.Free end;
end;

begin
  if ParamCount<>1 then raise Exception.Create('Usage: WaterCompositeLinkedShaderProbe OUTPUT_DIRECTORY');
  OutputDir:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  if not ForceDirectories(OutputDir) then raise Exception.Create('Cannot create output directory');
  ApplicationProperties.ApplicationName:='REZVIVOWaterCompositeLinkedProbe';
  LogFileName:=OutputDir+'linked-shaders.log'; InitializeLog;LogShaders:=True;
  Warnings:=TWarningCollector.Create;Water:=TWaterCompositeShader.Create;
  Window:=TCastleWindow.Create(nil);
  ApplicationProperties.OnWarning.Add(@Warnings.Warning);
  try
    Window.Visible:=False;Window.Width:=128;Window.Height:=128;
    Viewport:=TCastleViewport.Create(Window);Viewport.FullSize:=True;
    Viewport.BackgroundColor:=Vector4(0.2,0.2,0.2,1);Window.Controls.InsertFront(Viewport);
    Camera:=TCastleCamera.Create(Window);Viewport.Items.Add(Camera);Viewport.Camera:=Camera;
    Camera.ProjectionType:=ptOrthographic;Camera.Orthographic.Width:=5;
    Camera.Orthographic.Height:=5;Camera.SetView(Vector3(0,5,0),Vector3(0,-1,0),Vector3(0,0,-1));
    Window.Open;
    for Ground:=False to True do for Wet:=False to True do begin
      if not Ground and not Wet then Continue;
      Scene:=BuildScene(Ground,Wet);
      try
        for ZeroSkip:=0 to 1 do for Capture:=0 to 1 do begin
          SetEffectFloat('water_skip_zero',ZeroSkip);
          SetEffectFloat('rz_capture',Capture);
          SetEffectFloat('rz_ground_capture',Capture);
          RenderAndCheck(Format('ground-%d-water-%d-zero-%d-capture-%d',
            [Ord(Ground),Ord(Wet),ZeroSkip,Capture]));
        end;
        if Wet then begin
          SetEffectFloat('rz_capture',0);
          SetEffectFloat('rz_ground_capture',0);
          SetWorldSeason(0.75);
          SetEffectFloat('time',0);
          RenderAndCheck(Format('ice-%d-a',[Ord(Ground)]));
          Frozen:=Window.SaveScreen;
          try
          SetEffectFloat('time',9);
          RenderAndCheck(Format('ice-%d-b',[Ord(Ground)]));
          Later:=Window.SaveScreen;
          try
            if not CompareMem(Frozen.RawPixels,Later.RawPixels,Frozen.Width*Frozen.Height*3) then
              raise Exception.Create('Frozen water changes with the wave clock');
          finally Later.Free end;
          SetWorldSeason(0.25);
          RenderAndCheck(Format('thaw-%d',[Ord(Ground)]));
          Later:=Window.SaveScreen;
          try
            if CompareMem(Frozen.RawPixels,Later.RawPixels,Frozen.Width*Frozen.Height*3) then
              raise Exception.Create('Thaw did not restore open water');
          finally Later.Free end;
          finally Frozen.Free end;
        end;
      finally Scene.Free end;
    end;
    CheckWaterOrigin(0.005);
    CheckWaterOrigin(0.01);
    CheckWaterOrigin(0.0658);
    CheckWaterOrigin(0.1451);
    CheckWaterOrigin(1);
  finally
    ApplicationProperties.OnWarning.Remove(@Warnings.Warning);
    Window.Free;Water.Free;Warnings.Free;
  end;
end.

unit RiderPoseCorrectives;

{$mode objfpc}{$H+}

{ Static sparse morph atlas exported alongside an anatomical avatar.
  Both animation paths deform vertices on the GPU. The legacy CPU IK only
  uploads joint angles; the procedural path derives them from its own solve. }
interface

uses RiderShaderSharing, Classes, SysUtils, Math, fpjson, jsonparser, CastleUtils, CastleVectors, CastleImages,
  CastleScene, X3DNodes, X3DFields, TripoRig, RiderBodyParameters, RiderBodyDeformation,
  RiderPosePreparation;

type
  TCorrectiveComputeWeights=array of Single;
  TCorrectiveFitState=record
    Contact:TVector3;
    Body:TBodyFitState;
  end;
  TCorrectiveSimulationState = record
    FaceValue:TVector4;
    AngleValues:array of Single;
    Body:TBodySimulationState;
  end;

  TRiderPoseCorrectives = class
  private
    FRig: TTripoRig;
    FTexture: TImageTextureNode;
    FCpuEffect: TEffectNode;
    FAngles: TMFFloat;
    FAngleList: TSingleList;
    FAngleSource:array of TTripoMat4;
    FAngleSourceValid:Boolean;
    FWeightsSource: string;
    FWidth, FHeight: Integer;
    FComputeControlCount:Integer;
    FReady: Boolean;
    FGpuActive, FNativeSkinActive: Boolean;
    FSkin: TSkinNode;
    FBodyContact: Boolean;
    FContactCoefficients: array[0..2, 0..3] of Single;
    FContact: TVector3;
    FBody: TRiderBodyDeformation;
    FFaceValue: TVector4;
    FCpuFace, FGpuFace: TSFVec4f;
    FPreparedExpressions:TRiderPoseExpressions;
    FPreparedField:TMFFloat;
    FPreparedList:TSingleList;
    FPrepareScratch,FPrepareInputs,FPrepareWeights:array of Single;
    FPreparedValid:Boolean;
  public
    procedure CaptureFit(var State:TCorrectiveFitState);
    procedure RestoreFit(const State:TCorrectiveFitState);
    procedure CaptureSimulation(var State:TCorrectiveSimulationState);
    procedure RestoreSimulation(const State:TCorrectiveSimulationState);
  public
    NeededJoints: array of Boolean;
    constructor Create;
    destructor Destroy; override;
    function Load(const ModelPath: string; Scene: TCastleScene;
      Skin: TSkinNode; Rig: TTripoRig): Boolean;
    { Same authored GLSL expressions as the normal renderer, numeric inputs only. }
    procedure ExportComputeBodyProfile(out Data:TBodyComputeProfile);
    function ComputeWeightsSource(out ControlCount:Integer):string;
    function EvaluateComputeWeights(const Angles:array of TVector3;const Face:TVector4;
      out Weights:TCorrectiveComputeWeights):Boolean;
    property ComputeFaceShape:TVector4 read FFaceValue;
    function ShaderSource(const Prepared:Boolean=False): string;
    procedure AddPreparedUniforms(Effect:TEffectNode);
    procedure CalculatePose(const Angles:TVector3List);
    procedure PublishPose;
    procedure PreparePose(const Angles:TVector3List);
    procedure AddUniforms(Effect: TEffectNode);
    procedure SetGpuActive(Enabled: Boolean);
    procedure SetNativeSkinActive(Enabled: Boolean);
    procedure UpdateCpuPose(PreparedAngles:TSingleList=nil);
    function CopyCurrentAngles(const Dest:TVector3List):Boolean;
    procedure SetBodyParameters(const Value: TRiderBodyParameters);
    procedure SetFaceControls(const Controls: TVector3; Blink: Single);
    procedure DetachGpu;
    property Ready: Boolean read FReady;
    property Body: TRiderBodyDeformation read FBody;
  end;

implementation

uses GltfCore, RiderCorrectiveData, CharacterTextureIdentity;

procedure TRiderPoseCorrectives.CaptureFit(var State:TCorrectiveFitState);
begin State.Contact:=FContact;if FBody<>nil then FBody.CaptureFit(State.Body) end;
procedure TRiderPoseCorrectives.RestoreFit(const State:TCorrectiveFitState);
begin FContact:=State.Contact;FPreparedValid:=False;if FBody<>nil then FBody.RestoreFit(State.Body) end;

constructor TRiderPoseCorrectives.Create;
begin
  inherited;
  FNativeSkinActive := True;
  FAngleList := TSingleList.Create;
  FPreparedList:=TSingleList.Create;
end;

destructor TRiderPoseCorrectives.Destroy;
begin
  FBody.Free;
  FPreparedExpressions.Free;FPreparedList.Free;
  FAngleList.Free;
  if FCpuEffect <> nil then
  begin
    FCpuEffect.KeepExistingEnd;
    FCpuEffect.FreeIfUnused;
  end;
  if FTexture <> nil then
  begin
    FTexture.KeepExistingEnd;
    FTexture.FreeIfUnused;
  end;
  inherited;
end;

function TRiderPoseCorrectives.Load(const ModelPath: string; Scene: TCastleScene;
  Skin: TSkinNode; Rig: TTripoRig): Boolean;
var
  Metadata: TJSONObject;
  Root, ShapeInfo, Control, Variables, Contact: TJSONObject;
  Shapes, Controls: TJSONArray;
  Coefficients: TJSONArray;
  FileData: TMemoryStream;
  Lines: TStringList;
  Symbols:TStringList;
  Pixels: TRGBAlphaFloatImage;
  Props: TTexturePropertiesNode;
  Shape: TShapeNode;
  Geom: TAbstractComposedGeometryNode;
  Attr: TFloatVertexAttributeNode;
  Part: TEffectPartNode;
  Apps: TList;
  Span: TVector3;
  Texel: TVector4;
  ControlMasks: array of Integer;
  I, K, V, J, Count, Entry, First, Entries, ControlId, Mask, Axis: Integer;
  Expr, JointName: string;

const ContactKeys: array[0..2] of string = ('startDegrees', 'endDegrees', 'strength');
      StockSquint = '(1.0-uRiderFaceShape.w)*min(1.0,0.35*uRiderFaceShape.y+0.75*uRiderFaceShape.z)';
      CheekSquint = '(1.0-uRiderFaceShape.w)*min(1.0,0.49*uRiderFaceShape.y+'+
        '0.39*uRiderFaceShape.y*uRiderFaceShape.y+0.75*uRiderFaceShape.z)';

  function JointMask(Index: Integer): Integer;
  var Name: String;
  begin
    Result := 0;
    while Index >= 0 do
    begin
      Name := Rig.JointName[Index];
      if Name = 'R_Thigh' then Exit(1);
      if Name = 'L_Thigh' then Exit(2);
      if Name = 'R_Clavicle' then Exit(8);
      if Name = 'L_Clavicle' then Exit(16);
      if (Name = 'Waist') or (Name = 'Spine') or
         (Name = 'Spine01') or (Name = 'Spine02') then Exit(4);
      Index := Rig.JointParent[Index];
    end;
  end;
begin
  Result := False;
  if (Skin = nil) or (Rig = nil) then Exit;
  FileData := OpenRiderCorrectiveData(ModelPath, Metadata);
  if FileData = nil then Exit;
  try
    if not (Metadata is TJSONObject) then Exit;
    Root := TJSONObject(Metadata);
    if Root.Get('version', 0) <> 1 then Exit;
    { Mesh names, vertex counts and control joints are checked below. File
      length also changes for harmless JSON, contact and helmet edits. }
    FWidth := Root.Get('width', 0); FHeight := Root.Get('height', 0);
    if (FWidth < 1) or (FWidth > 8192) or (FHeight < 1) or (FHeight > 8192) then Exit;
    FAngleSourceValid:=False;
    FRig := Rig;
    FSkin := Skin;
    Contact := ObjOf(Root, 'bodyContact');
    FBodyContact := Contact <> nil;
    if FBodyContact then
    begin
      if Contact.Get('version', 0) <> 1 then
        raise EReadError.Create('Unsupported avatar contact shape version');
      for I := 0 to 2 do
      begin
        Coefficients := ArrOf(Contact, ContactKeys[I]);
        if (Coefficients = nil) or (Coefficients.Count <> 4) then
          raise EReadError.Create('Invalid avatar contact coefficients');
        for K := 0 to 3 do
        begin
          FContactCoefficients[I,K] := Coefficients.Floats[K];
          if IsNan(FContactCoefficients[I,K]) or IsInfinite(FContactCoefficients[I,K]) then
            raise EReadError.Create('Non-finite avatar contact coefficient');
        end;
      end;
      SetBodyParameters(DefaultRiderBody(1));
    end;
    SetLength(NeededJoints, Rig.JointCount);
    Shapes := ArrOf(Root, 'shapes'); Controls := ArrOf(Root, 'controls');
    FComputeControlCount:=Controls.Count;
    SetLength(ControlMasks, Controls.Count);
    FreeAndNil(FPreparedExpressions);FPreparedExpressions:=TRiderPoseExpressions.Create;
    Lines := TStringList.Create;
    Symbols:=TStringList.Create;
    try
      Lines.Add('float riderPsdWeight(int id) {');
      for I := 0 to Controls.Count - 1 do
      begin
        Control := Controls.Objects[I]; Variables := ObjOf(Control, 'variables');
        Symbols.Clear;
        for K:=0 to 3 do Symbols.AddObject('uRiderFaceShape.'+'xyzw'[K+1],TObject(PtrInt(Rig.JointCount*3+K)));
        for K:=0 to 2 do Symbols.AddObject('uRiderPsdContact.'+'xyz'[K+1],TObject(PtrInt(Rig.JointCount*3+4+K)));
        Lines.Add('  if (id == ' + IntToStr(I) + ') {');
        for K := 0 to Variables.Count - 1 do
        begin
          JointName := Variables.Items[K].AsString;
          Axis := 0;
          { Old atlases use the local X component. New controls can also use
            clavicular protraction and humeral abduction/twist. }
          if (Length(JointName)>2) and (JointName[Length(JointName)-1]=':') then
          begin
            case JointName[Length(JointName)] of
              'x': Axis:=0;
              'y': Axis:=1;
              'z': Axis:=2;
              else raise EReadError.Create('Invalid avatar corrective axis');
            end;
            Delete(JointName,Length(JointName)-1,2);
          end;
          J := Rig.JointIndexByName(JointName);
          if J < 0 then raise Exception.Create('Missing avatar corrective joint: ' + Variables.Items[K].AsString);
          NeededJoints[J] := True;
          ControlMasks[I] := ControlMasks[I] or JointMask(J);
          Lines.Add('    float ' + Variables.Names[K] + ' = riderPsdComponent(' + IntToStr(J) + ',' + IntToStr(Axis) + ');');
          Symbols.AddObject(Variables.Names[K],TObject(PtrInt(J*3+Axis)));
        end;
        Expr := Control.Get('glsl', '0.0');
        { Wardrobe caches and shipped portraits can still carry the old
          curve. Let the cheeks engage mainly on a broad smile. Adapt the
          stock expression once, before both CPU and GLSL preparation.
          Keep authored expressions on other portraits intact. }
        if (Expr = StockSquint) and (Control.Get('name','') = 'FaceShape_Squint') then
          Expr := CheekSquint;
        if FPreparedExpressions<>nil then
          try FPreparedExpressions.Add(Expr,Symbols);
          except on E:EReadError do FreeAndNil(FPreparedExpressions) end;
        Lines.Add('    return ' + Expr + ';');
        Lines.Add('  }');
      end;
      Lines.Add('  return 0.0;'); Lines.Add('}');
      FWeightsSource := Lines.Text;
    finally Symbols.Free;Lines.Free end;
    if FPreparedExpressions<>nil then begin
      FPreparedExpressions.Finish;
    SetLength(FPrepareScratch,FPreparedExpressions.NodeCount);
      SetLength(FPrepareWeights,FPreparedExpressions.Count);
      SetLength(FPrepareInputs,Rig.JointCount*3+7);
      FPreparedList.Count:=FPreparedExpressions.Count;
    end;
    Pixels := TRGBAlphaFloatImage.Create(FWidth, FHeight);
    try
      FileData.ReadBuffer(Pixels.RawPixels^, FWidth * FHeight * SizeOf(TVector4));
      FTexture := TImageTextureNode.Create;
      FTexture.KeepExistingBegin;
      Props := TTexturePropertiesNode.Create;
      { Data texels must never be resized by GLTextureScale or rounded to
        power-of-two dimensions (both are valid for ordinary surface images). }
      Props.GUITexture := True;
      Props.GenerateMipMaps := False;
      Props.FdMinificationFilter.Value := 'NEAREST_PIXEL';
      Props.FdMagnificationFilter.Value := 'NEAREST_PIXEL';
      FTexture.FdTextureProperties.Value := Props;
      FTexture.RepeatS := False; FTexture.RepeatT := False;
      FTexture.LoadFromImage(Pixels, True, CharacterTextureKey('pose-rgba32f-v1',
        FWidth, FHeight, Pixels.RawPixels, SizeUInt(FWidth)*FHeight*SizeOf(TVector4)));
      Pixels := nil;
      for I := 0 to Shapes.Count - 1 do
      begin
        ShapeInfo := Shapes.Objects[I]; Count := ShapeInfo.Get('vertices', 0);
        Shape := nil;
        for K := 0 to Skin.FdShapes.Count - 1 do
          if (Skin.FdShapes[K] is TShapeNode) and
             (Skin.FdShapes[K].X3DName = ShapeInfo.Get('name', '')) then
            Shape := TShapeNode(Skin.FdShapes[K]);
        if (Shape = nil) or not (Shape.Geometry is TAbstractComposedGeometryNode) then
          raise Exception.Create('Missing avatar corrective mesh: ' + ShapeInfo.Get('name', ''));
        Geom := TAbstractComposedGeometryNode(Shape.Geometry);
        if not (Geom.FdCoord.Value is TCoordinateNode) or
           (TCoordinateNode(Geom.FdCoord.Value).FdPoint.Count <> Count) then
          raise Exception.Create('Avatar corrective vertex count mismatch');
        Attr := TFloatVertexAttributeNode.Create;
        Attr.FdName.Value := 'riderPsdSpan'; Attr.NumComponents := 3;
        for V := 0 to Count - 1 do
        begin
          FileData.ReadBuffer(Span, SizeOf(Span));
          { A corrective can depend on joints that do not skin this vertex:
            e.g. a raised thigh compresses the abdomen, or a reaching arm
            changes the scapula. Derive dependencies from the actual controls
            at load time; authoring/roundtrip tools may leave span.z at zero. }
          First := Round(Span.X); Entries := Round(Span.Y); Mask := 0;
          if (First < 0) or (Entries < 0) or
             (Int64(First) + Int64(Entries) * 2 > Int64(FWidth) * FHeight) then
            raise Exception.Create('Invalid avatar corrective span');
          for Entry := 0 to Entries - 1 do
          begin
            Move((PByte(FileData.Memory) + (First + Entry * 2) * SizeOf(TVector4))^,
              Texel, SizeOf(Texel));
            ControlId := Round(Texel.W);
            if (ControlId < 0) or (ControlId >= Length(ControlMasks)) then
              raise Exception.Create('Invalid avatar corrective control');
            Mask := Mask or ControlMasks[ControlId];
          end;
          Attr.FdValue.Items.Add(Span.X);
          Attr.FdValue.Items.Add(Span.Y);
          Attr.FdValue.Items.Add(Mask);
        end;
        Geom.FdAttrib.Add(Attr);
      end;
      if FileData.Position <> FileData.Size then raise Exception.Create('Avatar corrective data size mismatch');
    finally Pixels.Free end;

    FBody:=TRiderBodyDeformation.Create;
    if not FBody.Load(ModelPath,Skin,Rig) then FreeAndNil(FBody);
    FCpuEffect := TEffectNode.Create('RiderCpuPoseCorrectives');
    FCpuEffect.KeepExistingBegin;
    FNativeSkinActive := Scene.RenderOptions.SkinnedAnimationShaders;
    FCpuEffect.Enabled := FNativeSkinActive and not FGpuActive;
    FCpuEffect.Language := slGLSL;
    FCpuEffect.InternalCacheVertexAnimation := True;
    FAngles := TMFFloat.Create(FCpuEffect, True, 'uRiderPsdAngles', []);
    for I := 0 to Rig.JointCount * 3 - 1 do FAngles.Items.Add(0);
    FCpuEffect.AddCustomField(FAngles);
    AddUniforms(FCpuEffect);
    Part := TEffectPartNode.Create;
    Part.FdType.Value := 'VERTEX';
    Part.Contents := '' + #10 + '#ifndef GL_ES' + #10 + 'mat4 skinMatrix;' + #10 + '#endif' + #10 + '' + LineEnding +
      'uniform float uRiderPsdAngles[' + IntToStr(Rig.JointCount * 3) + '];' + LineEnding +
      'float riderPsdComponent(int j,int axis) { return uRiderPsdAngles[j*3+axis]; }' + LineEnding + ShaderSource;
    if FBody<>nil then
      Part.Contents:=Part.Contents+
      '' + #10 + '#ifndef GL_ES' + #10 + 'attribute vec4 castle_Vertex;attribute vec3 castle_Normal;' + #10 + '#endif' + #10 + ''+LineEnding+
      '#ifndef GL_ES'+LineEnding+
      'attribute vec4 castle_SkinWeights0;attribute vec4 castle_SkinJoints0;'+LineEnding+
      '#endif'+LineEnding+
      'mat4 getJointMatrix(int j);'+LineEnding+
      '#ifdef RIDER_SURFACE_MOTION'+LineEnding+'vec3 riderSurfaceOffset();vec3 riderSurfaceNormalOffset();'+LineEnding+'#endif'+LineEnding+
      FBody.ShaderSource('getJointMatrix')+
      'void PLUG_vertex_object_space(inout vec4 vertex,inout vec3 normal){'+LineEnding+
      'vec3 dp,dn;riderPsdOffset(dp,dn);vec3 p=castle_Vertex.xyz+dp;'+LineEnding+
      '#ifdef RIDER_SURFACE_MOTION'+LineEnding+'p+=riderSurfaceOffset();'+LineEnding+'#endif'+LineEnding+
      'vec3 n=vec3(0.0,1.0,0.0);'+LineEnding+
      '#if !defined(CASTLE_SHADOW_DEPTH) || defined(CASTLE_CACHE_DEFORMATION)'+LineEnding+
      'n=castle_Normal+dn;'+LineEnding+
      '#ifdef RIDER_SURFACE_MOTION'+LineEnding+'n+=riderSurfaceNormalOffset();'+LineEnding+'#endif'+LineEnding+
      '#endif'+LineEnding+
      'vec3 outP,outN;bodyDeform(p,n,castle_SkinWeights0,ivec4(castle_SkinJoints0+vec4(.5)),outP,outN);'+LineEnding+
      'vertex=vec4(outP,1.0);normal=outN;}'+LineEnding
    else Part.Contents:=Part.Contents+
      'void PLUG_vertex_object_space(inout vec4 vertex, inout vec3 normal) {' + LineEnding +
      '  vec3 dp, dn; riderPsdOffset(dp, dn);' + LineEnding +
      '  vertex += skinMatrix * vec4(dp, 0.0);' + LineEnding +
      '  normal += mat3(skinMatrix) * dn;' + LineEnding + '}';
    FCpuEffect.FdParts.Add(Part);
    ShareRiderEffect(FCpuEffect);
    Apps := TList.Create;
    try
      for I := 0 to Skin.FdShapes.Count - 1 do
        if Skin.FdShapes[I] is TShapeNode then
        begin
          Shape := TShapeNode(Skin.FdShapes[I]);
          if (Shape.Appearance <> nil) and (Apps.IndexOf(Shape.Appearance) < 0) then
          begin
            Apps.Add(Shape.Appearance); Shape.Appearance.FdEffects.Add(FCpuEffect);
          end;
        end;
    finally Apps.Free end;
    FCpuEffect.Scene := Scene;
    FReady := True;
    Result := True;
  finally FileData.Free; Metadata.Free end;
end;

procedure TRiderPoseCorrectives.AddUniforms(Effect: TEffectNode);
var TextureField: TSFNode; FaceField: TSFVec4f;
begin
  FaceField:=TSFVec4f.Create(Effect,True,'uRiderFaceShape',FFaceValue);
  Effect.AddCustomField(FaceField);
  if Effect=FCpuEffect then FCpuFace:=FaceField else FGpuFace:=FaceField;
  if FBody<>nil then FBody.AddUniforms(Effect,Effect<>FCpuEffect);
  TextureField := TSFNode.Create(Effect, True, 'uRiderPsdAtlas', [TImageTextureNode]);
  TextureField.Value := FTexture;
  Effect.AddCustomField(TextureField);
  Effect.AddCustomField(TSFVec2f.Create(Effect, True, 'uRiderPsdSize', Vector2(FWidth, FHeight)));
  if FBodyContact then
    Effect.AddCustomField(TSFVec3f.Create(Effect, True, 'uRiderPsdContact', FContact));
end;

procedure TRiderPoseCorrectives.DetachGpu;
begin
  FGpuFace:=nil;
  FPreparedField:=nil;FPreparedValid:=False;
  if FBody<>nil then FBody.DetachGpu;
end;

procedure TRiderPoseCorrectives.SetFaceControls(const Controls:TVector3; Blink:Single);
var Value:TVector4;
begin
  Value:=Vector4(Controls.X,Controls.Y,Controls.Z,Blink);
  if (Value.X=FFaceValue.X)and(Value.Y=FFaceValue.Y)and
     (Value.Z=FFaceValue.Z)and(Value.W=FFaceValue.W)then Exit;
  FFaceValue:=Value;
  if FCpuFace<>nil then FCpuFace.Send(Value);
  if FGpuFace<>nil then FGpuFace.Send(Value);
end;

procedure TRiderPoseCorrectives.SetBodyParameters(const Value: TRiderBodyParameters);
var Fat, Muscle, Lean: Single; I, J: Integer;
  Shape: TShapeNode; Effect: TX3DNode; Field: TX3DField; Seen: TList;
begin
  if FBody<>nil then FBody.SetBodyParameters(Value);
  if not FBodyContact then Exit;
  RiderBodyShapeWeights(Value, Fat, Muscle, Lean);
  for I := 0 to 2 do
    FContact.Data[I] := FContactCoefficients[I,0] +
      FContactCoefficients[I,1]*Max(0,Fat) +
      FContactCoefficients[I,2]*Max(0,Muscle) +
      FContactCoefficients[I,3]*Max(0,Lean);
  FContact.X := DegToRad(EnsureRange(FContact.X,60,150));
  FContact.Y := Max(FContact.X+DegToRad(10),DegToRad(EnsureRange(FContact.Y,70,170)));
  FContact.Z := EnsureRange(FContact.Z,0,2);
  if not FReady then Exit; { AddUniforms initializes effects created later. }
  { Only a profile edit visits materials. Do not retain fields belonging to
    procedural effects: those effects can be rebuilt/toggled independently. }
  Seen := TList.Create;
  try
    for I := 0 to FSkin.FdShapes.Count-1 do
      if FSkin.FdShapes[I] is TShapeNode then
      begin
        Shape := TShapeNode(FSkin.FdShapes[I]);
        if Shape.Appearance = nil then Continue;
        for J := 0 to Shape.Appearance.FdEffects.Count-1 do
        begin
          Effect := Shape.Appearance.FdEffects[J];
          if (Effect = nil) or (Seen.IndexOf(Effect) >= 0) then Continue;
          Seen.Add(Effect);
          Field := Effect.Field('uRiderPsdContact', False);
          if Field is TSFVec3f then TSFVec3f(Field).Send(FContact);
        end;
      end;
    { The native skinning effect is disabled while procedural skinning is on,
      but must retain the same body profile for a later path switch. }
    if (FCpuEffect <> nil) and (Seen.IndexOf(FCpuEffect) < 0) then
    begin
      Field := FCpuEffect.Field('uRiderPsdContact', False);
      if Field is TSFVec3f then TSFVec3f(Field).Send(FContact);
    end;
  finally Seen.Free end;
end;

procedure TRiderPoseCorrectives.AddPreparedUniforms(Effect:TEffectNode);
begin
  if FPreparedExpressions=nil then Exit;
  FPreparedField:=TMFFloat.Create(Effect,True,'uRiderPreparedPsd',[]);
  FPreparedField.Items.Assign(FPreparedList);Effect.AddCustomField(FPreparedField);
  FPreparedValid:=False;
end;

procedure TRiderPoseCorrectives.PreparePose(const Angles:TVector3List);
begin
  CalculatePose(Angles);
  PublishPose;
end;

procedure TRiderPoseCorrectives.CalculatePose(const Angles:TVector3List);
var J,K:Integer;
begin
  if(FPreparedExpressions=nil)or(FPreparedField=nil)then Exit;
  for J:=0 to Angles.Count-1 do for K:=0 to 2 do FPrepareInputs[J*3+K]:=Angles[J].Data[K];
  for K:=0 to 3 do FPrepareInputs[Angles.Count*3+K]:=FFaceValue.Data[K];
  for K:=0 to 2 do FPrepareInputs[Angles.Count*3+4+K]:=FContact.Data[K];
  FPreparedExpressions.Evaluate(FPrepareInputs,FPrepareScratch,FPrepareWeights);
end;

procedure TRiderPoseCorrectives.PublishPose;
var J:Integer;Changed:Boolean;
begin
  if(FPreparedExpressions=nil)or(FPreparedField=nil)then Exit;
  Changed:=not FPreparedValid;
  for J:=0 to High(FPrepareWeights)do begin
    if FPreparedList[J]<>FPrepareWeights[J]then Changed:=True;
    FPreparedList[J]:=FPrepareWeights[J];
  end;
  if Changed then begin FPreparedField.Send(FPreparedList);FPreparedValid:=True end;
end;

function TRiderPoseCorrectives.EvaluateComputeWeights(const Angles:array of TVector3;
  const Face:TVector4;out Weights:TCorrectiveComputeWeights):Boolean;
var Inputs,Scratch:array of Single;I,K:Integer;
begin
  Weights:=nil;Result:=FPreparedExpressions<>nil;
  if not Result then Exit; { authored GLSL fallback has no scalar parser oracle }
  if Length(Angles)<>FRig.JointCount then raise EArgumentException.Create('PSD compute angle count');
  SetLength(Inputs,Length(Angles)*3+7);SetLength(Scratch,FPreparedExpressions.NodeCount);
  SetLength(Weights,FPreparedExpressions.Count);
  for I:=0 to High(Angles)do for K:=0 to 2 do Inputs[I*3+K]:=Angles[I].Data[K];
  for K:=0 to 3 do Inputs[Length(Angles)*3+K]:=Face.Data[K];
  for K:=0 to 2 do Inputs[Length(Angles)*3+4+K]:=FContact.Data[K];
  FPreparedExpressions.Evaluate(Inputs,Scratch,Weights);
end;

procedure TRiderPoseCorrectives.ExportComputeBodyProfile(out Data:TBodyComputeProfile);
begin
  if FBody=nil then raise EInvalidOperation.Create('Corrective body compute profile missing');
  FBody.ExportComputeProfile(Data);Data.PsdContact:=FContact;Data.PsdContactValid:=True;
end;

function TRiderPoseCorrectives.ComputeWeightsSource(out ControlCount:Integer):string;
begin
  ControlCount:=FComputeControlCount;Result:=FWeightsSource;
  if not FReady then begin ControlCount:=0;Result:='float riderPsdWeight(int id){return 0.0;}' end;
end;

function TRiderPoseCorrectives.ShaderSource(const Prepared:Boolean): string;
var Weights:string;
begin
  Result := '';
  if FBodyContact then Result := 'uniform vec3 uRiderPsdContact;' + LineEnding;
  Weights:=FWeightsSource;
  if Prepared and(FPreparedExpressions<>nil)then
    Weights:='uniform float uRiderPreparedPsd['+IntToStr(FPreparedExpressions.Count)+'];'+LineEnding+
      'float riderPsdWeight(int id){return uRiderPreparedPsd[id];}'+LineEnding;
  Result := Result + 'uniform vec4 uRiderFaceShape;' + LineEnding +
    'attribute vec3 riderPsdSpan;' + LineEnding +
    'uniform sampler2D uRiderPsdAtlas;' + LineEnding +
    'uniform vec2 uRiderPsdSize;' + LineEnding + Weights +
    'vec4 riderPsdTexel(float id) {' + LineEnding +
    '  return texture2D(uRiderPsdAtlas, (vec2(mod(id,uRiderPsdSize.x),floor(id/uRiderPsdSize.x))+0.5)/uRiderPsdSize);' + LineEnding +
    '}' + LineEnding +
    'void riderPsdOffset(out vec3 dp, out vec3 dn) {' + LineEnding +
    '  dp = vec3(0.0); dn = vec3(0.0);' + LineEnding +
    '  for (int i=0; i<int(riderPsdSpan.y+0.5); i++) {' + LineEnding +
    '    float id = riderPsdSpan.x + float(i)*2.0;' + LineEnding +
    '    vec4 d = riderPsdTexel(id);' + LineEnding +
    '    float w = riderPsdWeight(int(d.w+0.5));' + LineEnding +
    '    dp += d.xyz * w; dn += riderPsdTexel(id+1.0).xyz * w;' + LineEnding +
    '  }' + LineEnding + '}' + LineEnding;
end;

procedure TRiderPoseCorrectives.SetGpuActive(Enabled: Boolean);
begin
  FGpuActive := Enabled;
  if FCpuEffect <> nil then FCpuEffect.Enabled := FNativeSkinActive and not FGpuActive;
  if FBody<>nil then FBody.SendActiveFrame;
end;

procedure TRiderPoseCorrectives.SetNativeSkinActive(Enabled: Boolean);
begin
  { This effect uses CGE's joint palette even when the IK is on the CPU.
    A frozen CPU-baked mesh has no getJointMatrix shader function. }
  FNativeSkinActive := Enabled;
  if FCpuEffect <> nil then FCpuEffect.Enabled := FNativeSkinActive and not FGpuActive;
  if FBody<>nil then FBody.SendActiveFrame;
end;

procedure TRiderPoseCorrectives.UpdateCpuPose(PreparedAngles:TSingleList);
var J: Integer;
begin
  if not FReady then Exit;
  if PreparedAngles<>nil then FAngleList.Assign(PreparedAngles)
  else begin
  FAngleList.Clear;
  for J := 0 to FRig.JointCount - 1 do
  begin
    FAngleList.Add(ArcTan2(FRig.Delta[J][6], FRig.Delta[J][10]));
    FAngleList.Add(ArcTan2(-FRig.Delta[J][2], Sqrt(Sqr(FRig.Delta[J][0])+Sqr(FRig.Delta[J][1]))));
    FAngleList.Add(ArcTan2(FRig.Delta[J][1], FRig.Delta[J][0]));
  end;
  end;
  SetLength(FAngleSource,FRig.JointCount);
  if FRig.JointCount>0 then Move(FRig.Delta[0],FAngleSource[0],FRig.JointCount*SizeOf(TTripoMat4));
  FAngleSourceValid:=True;
  FAngles.Send(FAngleList);
  if FBody<>nil then FBody.PrepareNativeGarment;
end;


function TRiderPoseCorrectives.CopyCurrentAngles(const Dest:TVector3List):Boolean;
var N:Integer;
begin
  if not FReady or not FAngleSourceValid or (FRig=nil) then Exit(False);
  N:=FRig.JointCount;
  Result:=(N>0) and (Length(FAngleSource)=N) and
    (Dest.Count=N) and (FAngleList.Count=3*N) and (SizeOf(TVector3)=3*SizeOf(Single)) and
    CompareMem(@FRig.Delta[0],@FAngleSource[0],N*SizeOf(TTripoMat4));
  if Result then Move(FAngleList.L^,Dest.L^,N*SizeOf(TVector3));
end;

procedure TRiderPoseCorrectives.CaptureSimulation(var State:TCorrectiveSimulationState);
var I:Integer;
begin
  State.FaceValue:=FFaceValue;
  SetLength(State.AngleValues,FAngleList.Count);
  for I:=0 to FAngleList.Count-1 do State.AngleValues[I]:=FAngleList[I];
  if FBody<>nil then FBody.CaptureSimulation(State.Body);
end;

procedure TRiderPoseCorrectives.RestoreSimulation(const State:TCorrectiveSimulationState);
var I:Integer;
begin
  FFaceValue:=State.FaceValue;
  FAngleSourceValid:=False;
  FAngleList.Count:=Length(State.AngleValues);
  for I:=0 to FAngleList.Count-1 do FAngleList[I]:=State.AngleValues[I];
  FPreparedValid:=False;
  if FBody<>nil then FBody.RestoreSimulation(State.Body);
end;
end.

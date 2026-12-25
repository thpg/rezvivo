unit RiderHair;
{$mode objfpc}{$H+}
interface
uses Classes, RiderFrameWorkers, RiderShaderSharing, X3DNodes, X3DFields, CastleVectors, CastleScene, CastleTransform,
  RiderHairData, RiderHairPhysics, RiderHairComputeGL, AvatarGaitCompute, fpjson, CastleRenderInstance, CharacterRenderView;
type
  TRiderWindSampler=function(const WorldPosition:TVector3):TVector3;
  TRiderHairStyle = (rhsBald,rhsShort,rhsSwept,rhsCurly,rhsPonytail,
    rhsBuzz,rhsParted,rhsCoils,rhsMedium,rhsBraid,rhsLongBraid,rhsDoubleBraids,rhsDreadlocks);
  TRiderHairViewState=record
    Lod,ShadowLod:Integer;
    Style:TRiderHairStyle;
    ScreenPixels,ShadowPixels:Single;
  end;
  TRiderHairView=class(TCharacterRenderView)
    State:TRiderHairViewState;
    Matrix:TMatrix4;
    procedure CapturePose(Source:TObject);override;
    procedure InheritHistory(Previous:TCharacterRenderView);override;
    procedure ApplyFeedback(Source:TObject);override;
  end;
  { Bound to one actor, never to its shared scene evaluator. }
  TFutureHair=class
  private
    Task:TRiderFrameTask;
    Solver:TRiderHairPhysics;
    Points:THairPoints;
    Frame:TMatrix4;
    Gravity,Wind,Travel:TVector3;
    Dt,Speed:Single;
    FromTime:Double;
    Style:TRiderHairStyle;
    Helmet,Valid:Boolean;
    procedure Calculate;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Invalidate;
  end;

  THairSimulationState = record
    Motion:THairMotionState;
    Color:TVector3;
    View:TRiderHairViewState;
    Detail,TickAccum:Single;
    Helmet,Covered:Boolean;
  end;

  { One actor's detached numerical solver. Cold creation copies authored guides;
    no scene/node/field references are retained and Advance never sends events. }
  TRiderHairDetachedController=class
  private
    FPhysics:TRiderHairPhysics;
    FEnabled:Boolean;
    FStyle:TRiderHairStyle;
    FHead:TVector3;
    FScale:Single;
    FColor:TVector3;
    FHelmet,FCovered:Boolean;
    FDetail,FTickAccum:Single;
    FView:TRiderHairViewState;
    FInitialRoot,FRoot:TMatrix4;
    FGpuState:IHairGpuState;
    FGpuAuthoritative:Boolean;
    procedure PullGpuState;
    procedure PushCpuState;
    constructor Create;
  public
    destructor Destroy;override;
    function RootMatrix(const FollowDelta:TMatrix4):TMatrix4;
    function CanSubmitGpu:Boolean;
    procedure Advance(const ModelMatrix,HairRootMatrix,ParentWorld:TMatrix4;
      const WindWorld:TVector3;Dt,Speed,ScreenPixels:Single;Lod:Integer;
      const TorsoA,TorsoB:TVector3;TorsoRadius:Single);
    { Same numeric frame contract as Advance; schedules the actual persistent
      GPU solver in the pose producer. Does not advance the CPU solver. }
    function CreateGpuInput(const ModelMatrix,HairRootMatrix,ParentWorld:TMatrix4;
      const WindWorld:TVector3;Dt,Speed,ScreenPixels:Single;Lod:Integer;
      const TorsoA,TorsoB:TVector3;TorsoRadius:Single):IInterface;
    procedure RenderPoints(out Points:THairPoints);
    { Explicit transition/query only; flushes queued GPU updates then reads history. }
    procedure SyncState(var State:THairSimulationState);
    procedure Capture(out State:THairSimulationState);
    procedure Restore(const State:THairSimulationState);
    property Detail:Single read FDetail;
    property Root:TMatrix4 read FRoot;
  end;
  TRiderHair = class
  private
    FRoot:TMatrixTransformNode;
    FParent:TAbstractGroupingNode;
    FCap:TShapeNode;
    FScalps:array[0..HairLodCount-1]of TShapeNode;
    FScalpGroup:TTransformNode;
    FScene:TCastleScene;
    FPreviousFilter:TRenderShapeFilter;
    FBundlesAppearance:TAppearanceNode;
    FChoices:TSwitchNode;
    FLods:array[TRiderHairStyle]of TGroupNode;
    FEffect:TEffectNode;
    FStyle:TRiderHairStyle;
    FColor:TVector3;
    FColorField,FScalpToneField:TSFVec3f;
    FAnimeLookField:TSFVec4f;
    FPointsField:TMFVec3f;
    FPoints:TVector3List;
    FDetailField:TSFFloat;
    FStyleField:TSFFloat;
    FHelmetField:TSFFloat;
    FCoveredField:TSFFloat;
    FHead:TVector3;
    FScale:Single;
    FHelmet,FCovered,FScalpAttached,FKnitCap:Boolean;
    FMaskPath:String;
    FPhysicsTask:TRiderFrameTask;
    FStepFrame:TMatrix4;
    FStepGravity,FStepWind,FStepTravel:TVector3;
    FStepDt,FStepSpeed:Single;
    FStepUpload,FStepReady:Boolean;
    FStepPoints:THairPoints;

    FData:TRiderHairData;
    FPhysics:TRiderHairPhysics;
    FLod:Integer;
    FShadowLod:Integer;
    FScreenPixels,FShadowPixels:Single;
    FDetail,FTickAccum:Single;
    procedure CalculateStep;
    procedure AttachScalp(Node:TX3DNode);
    procedure EnsureStyle(Value:TRiderHairStyle);
    procedure SetStyle(Value:TRiderHairStyle);
    procedure SetColor(const Value:TVector3);
    procedure SetHelmet(Value:Boolean);
    procedure SetCovered(Value:Boolean);
    procedure SendPhysics;
    function FilterShape(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
    function FilterShapeCore(const Shape:TAbstractShapeNode;const Params:TRenderParams;
      const HairMatrix:TMatrix4):Boolean;
    function CaptureView:TRiderHairViewState;
    procedure RestoreView(const S:TRiderHairViewState);
    function LodTriangleCount(Lod:Integer):Integer;
  public
    Future:TFutureHair;
    function CreateDetachedController:TRiderHairDetachedController;
    procedure CaptureSimulation(var State:THairSimulationState);
    procedure RestoreSimulation(const State:THairSimulationState);
    constructor Create(Parent:TAbstractGroupingNode;const Head:TVector3;
      const Scale:Single;Helmet:Boolean);
    destructor Destroy; override;
    procedure Follow(const Matrix:TMatrix4);
    procedure SetAnimeLook(const Value:TVector4);
    procedure SetScalpTone(const LinearRGB:TVector3);
    procedure InstallScalp(Root:TX3DNode;const MaskPath:String);
    procedure BindScene(Scene:TCastleScene);
    procedure BeginUpdate(Scene:TCastleScene;Dt,Speed:Single;ParentWorld:PMatrix4=nil);
    procedure FinishUpdate;
    procedure Update(Scene:TCastleScene;Dt,Speed:Single;ParentWorld:PMatrix4=nil);
    procedure SetTorso(Scene:TCastleScene;const A,B:TVector3;Radius:Single);
    function CaptureReplay:THairMotionState;
    procedure RestoreReplay(const Value:THairMotionState);
    procedure DebugJson(Result:TJSONObject);
    function TriangleCount:Integer;
    property Root:TMatrixTransformNode read FRoot;
    property Style:TRiderHairStyle read FStyle write SetStyle;
    property Color:TVector3 read FColor write SetColor;
    property Helmet:Boolean read FHelmet write SetHelmet;
    procedure SetHeadCover(WithHelmet,WithCloth,KnitCap:Boolean);
    property Covered:Boolean write SetCovered;
  end;
const SelectableHairStyles:array[0..8]of TRiderHairStyle=(rhsBald,rhsShort,rhsCurly,
  rhsMedium,rhsPonytail,rhsBraid,rhsLongBraid,rhsDoubleBraids,rhsDreadlocks);
function CanonicalHairStyle(Style:TRiderHairStyle):TRiderHairStyle;
function RiderHairStyleId(Style:TRiderHairStyle):String;
function RiderHairStyleCaption(Style:TRiderHairStyle):String;
function ParseRiderHairStyle(const Id:String):TRiderHairStyle;
{ World-space ambient air velocity, metres/sec; motion-relative wind is added
  per rider. A scene may set this to its shared wind field. }
var RiderWindWorld:TVector3=(X:1.2;Y:0;Z:0.35);
    RiderWindSampler:TRiderWindSampler=nil;
    RiderHairQuality:Integer=2;
    { Explicit MCP isolation probes; normal rendering leaves all enabled. }
    RiderHairProbePhysics:Boolean=True;
    RiderHairProbeUpload:Boolean=True;
    RiderHairProbeFollow:Boolean=True;
    RiderHairProbeCoverage:Boolean=True;
implementation
uses SysUtils,Math,CastleTimeUtils,CastleRenderOptions,CastleRenderContext,RiderHairMaterial,SceneDaylight;
type
  TRiderHairShape=class(TShapeNode)
  public
    Hair:TRiderHair;
    Lod:Integer;
  end;
const
  HairIds:array[TRiderHairStyle]of String=('bald','short','swept','curly','ponytail',
    'buzz','parted','coils','medium','braid','long_braid','double_braids','dreadlocks');
  HairCaptions:array[TRiderHairStyle]of String=('No hair','Short crop','Swept back','Curly hair','Ponytail',
    'Buzz cut','Side part','Tight curls','Medium length','Braid','Long braid','Two braids','Dreadlocks');
function CanonicalHairStyle(Style:TRiderHairStyle):TRiderHairStyle;
begin
  case Style of rhsBuzz,rhsParted,rhsSwept:Result:=rhsShort;
    rhsCoils:Result:=rhsCurly;else Result:=Style end;
end;
function RiderHairStyleId(Style:TRiderHairStyle):String;
begin Result:=HairIds[Style] end;
function RiderHairStyleCaption(Style:TRiderHairStyle):String;
begin Result:=HairCaptions[Style] end;
function ParseRiderHairStyle(const Id:String):TRiderHairStyle;
var S:TRiderHairStyle;
begin
  if SameText(Trim(Id),'original')then Exit(rhsBald);
  for S:=Low(S)to High(S)do if SameText(Trim(Id),HairIds[S])then Exit(CanonicalHairStyle(S));
  Result:=rhsShort;
end;
constructor TRiderHair.Create(Parent:TAbstractGroupingNode;const Head:TVector3;
  const Scale:Single;Helmet:Boolean);
var V,F:TEffectPartNode;I:Integer;
begin
  inherited Create;FHead:=Head;FScale:=Scale;FHelmet:=Helmet;FParent:=Parent;
  FRoot:=TMatrixTransformNode.Create('RiderProceduralHair');
  FEffect:=TEffectNode.Create('RiderHairScattering');FEffect.Language:=slGLSL;FEffect.UniformMissing:=umIgnore;
  BindAnimePortrait(FEffect);
  FAnimeLookField:=TSFVec4f.Create(FEffect,True,'raLook',TVector4.Zero);
  FEffect.AddCustomField(FAnimeLookField);
  FColorField:=TSFVec3f.Create(FEffect,True,'rhColor',Vector3(0.055,0.024,0.011));
  FEffect.AddCustomField(FColorField);
  FScalpToneField:=TSFVec3f.Create(FEffect,True,'rhScalpTone',Vector3(0.58,0.24,0.15));
  FEffect.AddCustomField(FScalpToneField);
  FHelmetField:=TSFFloat.Create(FEffect,True,'rhHelmet',Ord(Helmet));
  FEffect.AddCustomField(FHelmetField);
  FCoveredField:=TSFFloat.Create(FEffect,True,'rhClothHat',0);FEffect.AddCustomField(FCoveredField);
  FStyleField:=TSFFloat.Create(FEffect,True,'rhStyle',Ord(rhsShort));FEffect.AddCustomField(FStyleField);
  FDetailField:=TSFFloat.Create(FEffect,True,'rhDetail',1);FEffect.AddCustomField(FDetailField);FDetail:=1;
  FPointsField:=TMFVec3f.Create(FEffect,True,'rhGuides',[]);
  FPoints:=TVector3List.Create;
  for I:=0 to HairPointCount-1 do FPoints.Add(TVector3.Zero);
  FPointsField.Items.Assign(FPoints);FEffect.AddCustomField(FPointsField);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;V.Contents:=RiderHairVertexShader;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;F.Contents:=RiderHairFragmentShader;FEffect.SetParts([V,F]);
  FCap:=TShapeNode.Create('RiderHairScalp');FRoot.AddChildren(FCap);
  FChoices:=TSwitchNode.Create('RiderHairStyles');FRoot.AddChildren(FChoices);
  FPhysics:=TRiderHairPhysics.Create;FStyle:=rhsShort;
  SetColor(Vector3(0.26,0.17,0.105));Follow(TMatrix4.Identity);
end;
destructor TRiderHair.Destroy;
begin
  if(FScene<>nil)and(TMethod(FScene.OnRenderShapeFilter).Data=Pointer(Self))then
    FScene.OnRenderShapeFilter:=FPreviousFilter;
  FPhysicsTask.Free;FPoints.Free;FPhysics.Free;
  { The scene owns its geometry, materials and effects. The process cache owns
    only packed, immutable vertices and guides, never scene-bound nodes. }
  inherited;
end;
procedure TRiderHair.InstallScalp(Root:TX3DNode;const MaskPath:String);
var Path,Stem:String;Tex:TImageTextureNode;
  S:TRiderHairStyle;I:Integer;TextureField:TSFNode;Sh:TRiderHairShape;
begin
  FMaskPath:=MaskPath;
  Stem:=ChangeFileExt(ExtractFileName(MaskPath),'');
  I:=Pos('-scalp',Stem);if I>0 then Stem:=Copy(Stem,1,I-1);
  Path:=ExtractFilePath(MaskPath)+Stem+'-groom.hair';
  FData:=LoadRiderHairData(Path);
  if FData<>nil then begin
    Tex:=TImageTextureNode.Create('RiderHairAtlas');Tex.SetUrl([ExtractFilePath(MaskPath)+'strands.png']);
    Tex.RepeatS:=False;Tex.RepeatT:=False;
    TextureField:=TSFNode.Create(FEffect,True,'rhAtlas',[TImageTextureNode]);
    TextureField.Value:=Tex;FEffect.AddCustomField(TextureField);
    for S:=Low(S)to High(S)do begin
      FLods[S]:=TGroupNode.Create('RiderHair_'+HairIds[S]);FChoices.AddChildren(FLods[S]);
      EnsureStyle(S);
    end;
    if Length(FData.Scalp[0].Indices)>0 then begin
      { Dynamic visibility requires a persistent shape-tree group. Ordinary
        Group.Visible may rebuild the scene and invalidate shared frame bindings. }
      FScalpGroup:=TTransformNode.Create('RiderHairScalps');FRoot.AddChildren(FScalpGroup);
      for I:=0 to HairLodCount-1 do begin
        Sh:=TRiderHairShape.Create('RiderHairScalp_'+IntToStr(I));
        Sh.Hair:=Self;Sh.Lod:=I;Sh.Appearance:=FBundlesAppearance;
        { A few mm above the opaque head, this cap uses a clipped hairline.
          The head supplies its occlusion where alpha tests are unavailable. }
        Sh.MetadataInteger['rezvivo.rayTriangles']:=-1;
        Sh.Geometry:=FData.ScalpGeometry(I);FScalps[I]:=Sh;FScalpGroup.AddChildren(Sh);
      end;
    end;
  end;
  { Compatibility with the earlier three-LOD groom format. }
  if(FScalpGroup=nil)and FileExists(FMaskPath)then
    Root.EnumerateNodes(TShapeNode,@AttachScalp,False);
  SetStyle(FStyle);
  { No partially built geometry may be published to a live scene. }
  FParent.AddChildren(FRoot);
  ShareRiderEffect(FEffect);
end;
procedure TRiderHair.EnsureStyle(Value:TRiderHairStyle);
var I,J:Integer;Sh:TRiderHairShape;App:TAppearanceNode;Mat:TPhysicalMaterialNode;
  Shapes:array[0..HairLodCount-1]of TShapeNode;
begin
  if(FData=nil)or(FLods[Value]=nil)or(FLods[Value].FdChildren.Count>0)then Exit;
  I:=FData.IndexOf(HairIds[Value]);if I<0 then Exit;
  { All styles use the same material and uniforms. Separate appearances would
    keep redundant shader listeners alive after switching hairstyles. }
  if FBundlesAppearance=nil then begin
    FBundlesAppearance:=TAppearanceNode.Create('RiderHairBundles');
    Mat:=TPhysicalMaterialNode.Create;Mat.BaseColor:=Vector3(1,1,1);Mat.Metallic:=0;Mat.Roughness:=0.67;
    FBundlesAppearance.Material:=Mat;FBundlesAppearance.AlphaMode:=amMask;
    FBundlesAppearance.AlphaCutoff:=0.12;FBundlesAppearance.AlphaToCoverage:=True;
    FBundlesAppearance.FdEffects.Add(FEffect);
  end;
  App:=FBundlesAppearance;
  for J:=0 to HairLodCount-1 do begin
    Sh:=TRiderHairShape.Create('RiderHair_'+HairIds[Value]+'_'+IntToStr(J));
    Sh.Hair:=Self;Sh.Lod:=J;
    if FData.Styles[I].Mesh[J].OpaqueTriangles>0 then
      Sh.MetadataInteger['rezvivo.rayTriangles']:=FData.Styles[I].Mesh[J].OpaqueTriangles
    else Sh.MetadataInteger['rezvivo.rayTriangles']:=-1;
    Sh.Appearance:=App;Sh.Geometry:=FData.Geometry(I,J);Shapes[J]:=Sh;
  end;
  { Build all choices before publishing the graph. Adding geometry later would
    invalidate the renderer's skin bindings while a paused pose is displayed. }
  for J:=0 to HairLodCount-1 do FLods[Value].AddChildren(Shapes[J]);
end;
procedure TRiderHair.AttachScalp(Node:TX3DNode);
var Sh:TShapeNode;App,HairApp:TAppearanceNode;Geo,CapGeo:TIndexedTriangleSetNode;
  Coord,CapCoord:TCoordinateNode;Normals,CapNormals:TNormalNode;UV,CapUV:TTextureCoordinateNode;
  UVNode:TX3DNode;B,R,G,T,H,U:TFloatVertexAttributeNode;
  P,N,Flow:TVector3;I,J:Integer;Nm:String;
  HairMat:TPhysicalMaterialNode;Used:array of Boolean;Map:array of Integer;
  function Attr(const Name:String;Size:Integer):TFloatVertexAttributeNode;
  begin
    Result:=TFloatVertexAttributeNode.Create;Result.NameField:=Name;Result.NumComponents:=Size;
    CapGeo.FdAttrib.Add(Result);
  end;
  procedure Vec(A:TFloatVertexAttributeNode;const P:TVector3);
  begin A.FdValue.Items.Add(P.X);A.FdValue.Items.Add(P.Y);A.FdValue.Items.Add(P.Z) end;
  function KeepTriangle(A,B,C:Integer):Boolean;
  begin
    { Hairline coverage is evaluated per fragment. A few samples of a coarse
      head triangle are not a conservative test of its UV footprint. }
    Result:=Max(Coord.FdPoint.Items[A].Y,Max(Coord.FdPoint.Items[B].Y,Coord.FdPoint.Items[C].Y))>FHead.Y-0.055*FScale;
  end;
begin
  Sh:=TShapeNode(Node);
  if FScalpAttached or not(Sh.Appearance is TAppearanceNode)or not(Sh.Geometry is TIndexedTriangleSetNode)then Exit;
  App:=TAppearanceNode(Sh.Appearance);if not(App.Material is TPhysicalMaterialNode)then Exit;
  Nm:=LowerCase(App.X3DName+' '+App.Material.X3DName);if Pos('portrait',Nm)=0 then Exit;
  Geo:=TIndexedTriangleSetNode(Sh.Geometry);UVNode:=Geo.TexCoord;
  if(UVNode is TMultiTextureCoordinateNode)and(TMultiTextureCoordinateNode(UVNode).FdTexCoord.Count>0)then
    UVNode:=TMultiTextureCoordinateNode(UVNode).FdTexCoord[0];
  if not(Geo.Coord is TCoordinateNode)or not(Geo.Normal is TNormalNode)or not(UVNode is TTextureCoordinateNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);Normals:=TNormalNode(Geo.Normal);UV:=TTextureCoordinateNode(UVNode);
  if(Normals.FdVector.Count<>Coord.FdPoint.Count)or(UV.FdPoint.Count<>Coord.FdPoint.Count)then Exit;
  CapGeo:=TIndexedTriangleSetNode.Create;CapGeo.Solid:=False;
  CapCoord:=TCoordinateNode.Create;CapNormals:=TNormalNode.Create;CapUV:=TTextureCoordinateNode.Create;
  CapGeo.Coord:=CapCoord;CapGeo.Normal:=CapNormals;CapGeo.TexCoord:=CapUV;
  B:=Attr('riderHairBind',4);R:=Attr('riderHairRest',3);G:=Attr('riderHairGuide',3);
  T:=Attr('riderHairStrand',3);H:=Attr('riderHairHelmet',3);
  U:=Attr('riderHairUV',2);
  SetLength(Used,Coord.FdPoint.Count);SetLength(Map,Coord.FdPoint.Count);
  for I:=0 to Geo.FdIndex.Count div 3-1 do
    if KeepTriangle(Geo.FdIndex.Items[I*3],Geo.FdIndex.Items[I*3+1],Geo.FdIndex.Items[I*3+2])then
      for J:=0 to 2 do Used[Geo.FdIndex.Items[I*3+J]]:=True;
  for I:=0 to Coord.FdPoint.Count-1 do if Used[I]then begin
    Map[I]:=CapCoord.FdPoint.Count;P:=(Coord.FdPoint.Items[I]-FHead)*(1/FScale);N:=Normals.FdVector.Items[I];
    CapCoord.FdPoint.Items.Add(P+N*(0.0016+0.0009*EnsureRange(-P.Z/0.065,0,1)));CapNormals.FdVector.Items.Add(N);CapUV.FdPoint.Items.Add(UV.FdPoint.Items[I]);
    Flow:=Vector3(0,-1,0)+N*N.Y;
    if Flow.LengthSqr<0.001 then Flow:=Vector3(0,0,-1);Flow:=Flow.Normalize;
    B.FdValue.Items.Add(-1);B.FdValue.Items.Add(0);B.FdValue.Items.Add(0);B.FdValue.Items.Add(0);
    Vec(R,P);Vec(G,Flow);Vec(T,Flow);Vec(H,TVector3.Zero);
    U.FdValue.Items.Add(UV.FdPoint.Items[I].X);U.FdValue.Items.Add(UV.FdPoint.Items[I].Y);
  end;
  for I:=0 to Geo.FdIndex.Count div 3-1 do
    if KeepTriangle(Geo.FdIndex.Items[I*3],Geo.FdIndex.Items[I*3+1],Geo.FdIndex.Items[I*3+2])then
      for J:=0 to 2 do CapGeo.FdIndex.Items.Add(Map[Geo.FdIndex.Items[I*3+J]]);
  HairApp:=TAppearanceNode.Create('RiderHairScalpMaterial');HairMat:=TPhysicalMaterialNode.Create;
  HairMat.BaseColor:=Vector3(1,1,1);HairMat.Metallic:=0;HairMat.Roughness:=0.67;
  HairApp.Material:=HairMat;HairApp.FdEffects.Add(FEffect);FCap.Appearance:=HairApp;FCap.Geometry:=CapGeo;
  FScalpAttached:=True;
end;
function TRiderHair.LodTriangleCount(Lod:Integer):Integer;
var I:Integer;
begin
  Result:=0;if FStyle=rhsBald then Exit;
  if FScalps[Lod]<>nil then
    Result:=TIndexedTriangleSetNode(FScalps[Lod].Geometry).FdIndex.Count div 3
  else if FCap.Geometry is TIndexedTriangleSetNode then
    Result:=TIndexedTriangleSetNode(FCap.Geometry).FdIndex.Count div 3;
  if FData<>nil then begin I:=FData.IndexOf(HairIds[FStyle]);if I>=0 then Inc(Result,Length(FData.Styles[I].Mesh[Lod].Indices)div 3) end;
end;
function TRiderHair.TriangleCount:Integer;
begin Result:=LodTriangleCount(FLod) end;

function ChooseLod(const Pixels:Single;Previous:Integer):Integer;
begin
  Result:=EnsureRange(Previous,0,HairLodCount-1);
  while(Result<3)do begin
    if((Result=0)and(Pixels>=125))or((Result=1)and(Pixels>=40))or
      ((Result=2)and(Pixels>=12))then Break;
    Inc(Result);
  end;
  while(Result>0)do begin
    if((Result=1)and(Pixels<=165))or((Result=2)and(Pixels<=55))or
      ((Result=3)and(Pixels<=18))then Break;
    Dec(Result);
  end;
end;

procedure TRiderHair.BindScene(Scene:TCastleScene);
begin
  if FScene=Scene then Exit;
  if(FScene<>nil)and(TMethod(FScene.OnRenderShapeFilter).Data=Pointer(Self))then
    FScene.OnRenderShapeFilter:=FPreviousFilter;
  FScene:=Scene;FPreviousFilter:=nil;
  if FScene<>nil then begin
    FPreviousFilter:=FScene.OnRenderShapeFilter;FScene.OnRenderShapeFilter:=@FilterShape;
  end;
end;

function TRiderHair.CaptureView:TRiderHairViewState;
begin
  Result.Lod:=FLod;Result.ShadowLod:=FShadowLod;Result.Style:=FStyle;
  Result.ScreenPixels:=FScreenPixels;Result.ShadowPixels:=FShadowPixels;
end;
procedure TRiderHair.RestoreView(const S:TRiderHairViewState);
begin
  FLod:=S.Lod;FShadowLod:=S.ShadowLod;FStyle:=S.Style;
  FScreenPixels:=S.ScreenPixels;FShadowPixels:=S.ShadowPixels;
end;
procedure TRiderHairView.CapturePose(Source:TObject);
begin
  Matrix:=TRiderHair(Source).FRoot.Matrix;
  { Appearance is this packet's input; inherit only camera feedback. }
  State.Style:=TRiderHair(Source).FStyle;
end;
procedure TRiderHairView.InheritHistory(Previous:TCharacterRenderView);
begin State:=TRiderHairView(Previous).State end;
procedure TRiderHairView.ApplyFeedback(Source:TObject);
begin TRiderHair(Source).RestoreView(State) end;
function TRiderHair.FilterShape(const Shape:TAbstractShapeNode;const Params:TRenderParams):Boolean;
var V:TObject;Saved:TRiderHairViewState;
begin
  if Assigned(FPreviousFilter) and not FPreviousFilter(Shape,Params) then Exit(False);
  if not (Shape is TRiderHairShape) or (TRiderHairShape(Shape).Hair<>Self) then Exit(True);
  V:=ResolveInstanceValue(Params.InstanceValues,Self);
  if V=Self then Exit(FilterShapeCore(Shape,Params,FRoot.Matrix));
  if not(V is TRiderHairView)then raise EInvalidOperation.Create('Invalid character hair view');
  Saved:=CaptureView;RestoreView(TRiderHairView(V).State);
  try Result:=FilterShapeCore(Shape,Params,TRiderHairView(V).Matrix);
  finally TRiderHairView(V).State:=CaptureView;RestoreView(Saved) end;
end;
function TRiderHair.FilterShapeCore(const Shape:TAbstractShapeNode;const Params:TRenderParams;
  const HairMatrix:TMatrix4):Boolean;
const QualityScale:array[0..3]of Single=(0.40,0.65,1.0,1.5);
var M:TMatrix4;P:TVector3;Clip:TVector4;Pixels,Scale:Single;Lod,Quality:Integer;
begin

  if FStyle=rhsBald then Exit(False);
  M:=Params.Transformation^.Transform*HairMatrix;
  Scale:=Max(M.MultDirection(Vector3(1,0,0)).Length,
    Max(M.MultDirection(Vector3(0,1,0)).Length,M.MultDirection(Vector3(0,0,1)).Length));
  P:=Params.RenderingCamera.Matrix.MultPoint(M.MultPoint(Vector3(0,0.04,-0.02)));
  Clip:=Params.RenderingCamera.Projection*Vector4(P.X,P.Y,P.Z,1);
  Pixels:=0.25*Scale*0.5*Max(
    Abs(Params.RenderingCamera.Projection.Data[0,0])*RenderContext.Viewport.Width,
    Abs(Params.RenderingCamera.Projection.Data[1,1])*RenderContext.Viewport.Height)/Max(Abs(Clip.W),0.1);
  if Params.RenderingCamera.Target in [rtShadowMap,rtVarianceShadowMap]then begin
    { No view-camera quality bias: only the footprint in the actual shadow
      tile matters. Stateless thresholds work across different atlas zones. }
    if Pixels>=160 then Lod:=0 else if Pixels>=50 then Lod:=1
    else if Pixels>=15 then Lod:=2 else Lod:=3;
    FShadowLod:=Lod;FShadowPixels:=Pixels;
  end else begin
    Quality:=EnsureRange(RiderHairQuality,0,3);
    FScreenPixels:=Pixels;Lod:=ChooseLod(Pixels*QualityScale[Quality],FLod);
    if Quality=0 then Lod:=Max(1,Lod);
    FLod:=Lod;
  end;
  Result:=TRiderHairShape(Shape).Lod=Lod;
end;
procedure TRiderHair.Follow(const Matrix:TMatrix4);
begin
  if not RiderHairProbeFollow then Exit;
  FRoot.Matrix:=Matrix*TranslationMatrix(FHead)*ScalingMatrix(Vector3(FScale,FScale,FScale));
end;
procedure TRiderHair.SendPhysics;
begin
  if not RiderHairProbeUpload then Exit;
  FPhysics.RenderPoints(PHairPoints(FPoints.L)^);
  FPointsField.Send(FPoints);
end;
procedure TRiderHair.SetStyle(Value:TRiderHairStyle);
var I:Integer;
begin
  FinishUpdate;
  Value:=CanonicalHairStyle(Value);
  if(FStyle=Value)and(FChoices.WhichChoice=Ord(Value))and FPhysics.State.Valid then Exit;
  if not(Value in [rhsLongBraid,rhsDoubleBraids,rhsDreadlocks])then
    FPhysics.SetTorso(TVector3.Zero,TVector3.Zero,0);
  FStyle:=Value;FCap.Visible:=Value<>rhsBald;FChoices.WhichChoice:=Ord(Value);
  if FScalpGroup<>nil then FScalpGroup.Visible:=Value<>rhsBald;
  FStyleField.Send(Ord(Value));
  FTickAccum:=0;
  if FData<>nil then begin
    I:=FData.IndexOf(HairIds[Value]);
    if I>=0 then begin FPhysics.SetGuides(FData.Styles[I].Guides,FHelmet);SendPhysics end;
  end;
end;
procedure TRiderHair.SetHelmet(Value:Boolean);
var I:Integer;
begin
  FinishUpdate;
  if FHelmet=Value then Exit;
  FHelmet:=Value;FHelmetField.Send(Ord(Value));FTickAccum:=0;
  if FData<>nil then begin
    I:=FData.IndexOf(HairIds[FStyle]);
    if I>=0 then begin FPhysics.SetGuides(FData.Styles[I].Guides,FHelmet);SendPhysics end;
  end;
end;
procedure TRiderHair.SetHeadCover(WithHelmet,WithCloth,KnitCap:Boolean);
begin
  { The knit hat is a fixed part of this wardrobe. Pose restores can
    switch the head slot, but the garment stays on the loaded mesh. }
  FKnitCap:=KnitCap;
  SetHelmet(WithHelmet or KnitCap);
  SetCovered(WithCloth or KnitCap);
end;
procedure TRiderHair.SetCovered(Value:Boolean);
begin
  FCovered:=Value or FKnitCap;
  FCoveredField.Send(Ord(FCovered)+Ord(FKnitCap));
end;
procedure TRiderHair.SetAnimeLook(const Value:TVector4);
begin
  FAnimeLookField.Send(Value);
end;
procedure TRiderHair.SetScalpTone(const LinearRGB:TVector3);
begin
  FScalpToneField.Send(LinearRGB);
end;
procedure TRiderHair.SetColor(const Value:TVector3);
var Linear:TVector3;I:Integer;C:Single;
begin
  FColor:=Value;
  for I:=0 to 2 do begin
    C:=EnsureRange(Value.Data[I],0,1);
    if C<=0.04045 then Linear.Data[I]:=C/12.92 else Linear.Data[I]:=Power((C+0.055)/1.055,2.4);
  end;
  FColorField.Send(Linear);
end;
constructor TRiderHairDetachedController.Create;
begin
  inherited Create;FPhysics:=TRiderHairPhysics.Create;
end;
destructor TRiderHairDetachedController.Destroy;
begin FPhysics.Free;inherited end;
function TRiderHair.CreateDetachedController:TRiderHairDetachedController;
var I:Integer;
begin
  FinishUpdate;
  Result:=TRiderHairDetachedController.Create;
  try
    Result.FStyle:=FStyle;Result.FHead:=FHead;Result.FScale:=FScale;
    Result.FColor:=FColor;Result.FHelmet:=FHelmet;Result.FCovered:=FCovered;
    Result.FDetail:=FDetail;Result.FTickAccum:=FTickAccum;Result.FView:=CaptureView;
    Result.FInitialRoot:=FRoot.Matrix;Result.FRoot:=FRoot.Matrix;
    Result.FEnabled:=(FData<>nil)and(FStyle<>rhsBald);
    if Result.FEnabled then begin
      I:=FData.IndexOf(HairIds[FStyle]);
      if I<0 then raise EInvalidOperation.Create('Detached hair has no authored guides');
      Result.FPhysics.SetGuides(FData.Styles[I].Guides,FHelmet);
      Result.FPhysics.Restore(FPhysics.State);
    end;
  except Result.Free;raise end;
end;
function TRiderHairDetachedController.CanSubmitGpu:Boolean;
begin Result:=HairGpuCanSubmit(FGpuState)end;
function TRiderHairDetachedController.RootMatrix(const FollowDelta:TMatrix4):TMatrix4;
begin
  if RiderHairProbeFollow then
    Result:=FollowDelta*TranslationMatrix(FHead)*ScalingMatrix(Vector3(FScale,FScale,FScale))
  else Result:=FInitialRoot;
end;
procedure TRiderHairDetachedController.Advance(const ModelMatrix,HairRootMatrix,ParentWorld:TMatrix4;
  const WindWorld:TVector3;Dt,Speed,ScreenPixels:Single;Lod:Integer;
  const TorsoA,TorsoB:TVector3;TorsoRadius:Single);
const QualityScale:array[0..3]of Single=(0.40,0.65,1.0,1.5);
var Frame,WorldFrame,WorldInverse,ToParent,Inv:TMatrix4;
  Wind,Gravity,Forward:TVector3;Pixels,NewDetail,Scale:Single;Quality:Integer;
begin
  PullGpuState;
  FRoot:=HairRootMatrix;FView.Lod:=Lod;FView.ScreenPixels:=ScreenPixels;
  if not FEnabled then Exit;
  Frame:=ModelMatrix*HairRootMatrix;WorldFrame:=ParentWorld*Frame;
  if ScreenPixels>0 then begin
    Quality:=EnsureRange(RiderHairQuality,0,3);Pixels:=ScreenPixels*QualityScale[Quality];
    NewDetail:=EnsureRange((Pixels-30)/100,0,1);if Quality=0 then NewDetail:=0;
    if Abs(NewDetail-FDetail)>0.025 then FDetail:=NewDetail;
  end;
  { Negative radius means the caller had no valid torso query this tick,
    exactly as the live controller keeps its previous torso constraint. }
  if TorsoRadius>=0 then
  if FStyle in[rhsLongBraid,rhsDoubleBraids,rhsDreadlocks]then begin
    if Frame.TryInverse(Inv)then begin
      Scale:=Max(0.1,Frame.MultDirection(Vector3(0,1,0)).Length);
      FPhysics.SetTorso(Inv.MultPoint(TorsoA),Inv.MultPoint(TorsoB),TorsoRadius/Scale);
    end;
  end else FPhysics.SetTorso(TVector3.Zero,TVector3.Zero,0);
  if(Dt<=0)or not RiderHairProbePhysics then Exit;
  FPhysics.SetDetail(Lod);FTickAccum:=FTickAccum+Dt;
  if(Lod>=2)and(FTickAccum<1/30)then Exit;
  ToParent:=TMatrix4.Identity;
  if WorldFrame.TryInverse(WorldInverse)then ToParent:=Frame*WorldInverse;
  Forward:=ParentWorld.MultDirection(ModelMatrix.MultDirection(Vector3(0,0,1)));
  if Forward.LengthSqr>1e-6 then Forward:=Forward.Normalize;
  Wind:=WindWorld-Forward*Max(Speed,0);Wind:=ToParent.MultDirection(Wind);
  Gravity:=ToParent.MultDirection(Vector3(0,-9.81,0));
  FPhysics.Advance(FTickAccum,Frame,Gravity,Wind,ToParent.MultDirection(Forward),Speed);
  FTickAccum:=0;
end;
procedure TRiderHairDetachedController.PushCpuState;
var P:THairPhysicsProfile;
begin
  if FGpuState=nil then Exit;
  ResetHairGpuState(FGpuState,FPhysics.State,FTickAccum,FDetail);P:=FPhysics.ExportProfile;
  ResetHairGpuTorso(FGpuState,P.TorsoA,P.TorsoB,P.TorsoRadius);
end;
procedure TRiderHairDetachedController.PullGpuState;
var Motion:THairMotionState;A,B:TVector3;Radius:Single;
begin
  if not FGpuAuthoritative then Exit;
  ReadHairGpuState(FGpuState,Motion,FTickAccum,FDetail);ReadHairGpuTorso(FGpuState,A,B,Radius);
  FPhysics.Restore(Motion);FPhysics.SetTorso(A,B,Radius);FGpuAuthoritative:=False;
end;
function TRiderHairDetachedController.CreateGpuInput(const ModelMatrix,HairRootMatrix,ParentWorld:TMatrix4;
  const WindWorld:TVector3;Dt,Speed,ScreenPixels:Single;Lod:Integer;
  const TorsoA,TorsoB:TVector3;TorsoRadius:Single):IInterface;
const QualityScale:array[0..3]of Single=(0.40,0.65,1.0,1.5);
var Rows:TAvatarComputeRows;Frame,WorldFrame,WorldInverse,ToParent,Inv:TMatrix4;
  Wind,Gravity,Forward,A,B:TVector3;Scale,Pixels,NewDetail:Single;I,J,Quality:Integer;
  procedure Vec(Row:Integer;const V:TVector3;W:Single);
  begin Rows[Row][0]:=V.X;Rows[Row][1]:=V.Y;Rows[Row][2]:=V.Z;Rows[Row][3]:=W end;
begin
  Result:=nil;FRoot:=HairRootMatrix;FView.Lod:=Lod;FView.ScreenPixels:=ScreenPixels;
  if not FEnabled then Exit;
  if(IsNan(Dt)or IsInfinite(Dt)or IsNan(Speed)or IsInfinite(Speed))then
    raise EArgumentException.Create('Non-finite detached hair input');
  if FGpuState=nil then FGpuState:=CreateHairGpuState(FPhysics.ExportProfile,FPhysics.State,FTickAccum,FDetail)
  else if not FGpuAuthoritative then PushCpuState;
  SetLength(Rows,HairGpuInputRows);Frame:=ModelMatrix*HairRootMatrix;WorldFrame:=ParentWorld*Frame;
  Quality:=EnsureRange(RiderHairQuality,0,3);
  if ScreenPixels>0 then begin
    Pixels:=ScreenPixels*QualityScale[Quality];NewDetail:=EnsureRange((Pixels-30)/100,0,1);
    if Quality=0 then NewDetail:=0;if Abs(NewDetail-FDetail)>0.025 then FDetail:=NewDetail;
  end;
  Rows[1][0]:=Dt;Rows[1][1]:=Speed;Rows[1][2]:=ScreenPixels;Rows[1][3]:=Lod;
  Rows[2][0]:=Quality;Rows[2][1]:=Ord(RiderHairProbePhysics);Rows[2][2]:=1;
  if TorsoRadius>=0 then begin
    if not(FStyle in[rhsLongBraid,rhsDoubleBraids,rhsDreadlocks])then begin
      Rows[2][3]:=1;Vec(3,TVector3.Zero,0);Vec(4,TVector3.Zero,0);
    end else if Frame.TryInverse(Inv)then begin
      Scale:=Max(0.1,Frame.MultDirection(Vector3(0,1,0)).Length);A:=Inv.MultPoint(TorsoA);B:=Inv.MultPoint(TorsoB);
      Rows[2][3]:=1;Vec(3,A,TorsoRadius/Scale);Vec(4,B,0);
    end;
  end;
  ToParent:=TMatrix4.Identity;if WorldFrame.TryInverse(WorldInverse)then ToParent:=Frame*WorldInverse;
  Forward:=ParentWorld.MultDirection(ModelMatrix.MultDirection(Vector3(0,0,1)));
  if Forward.LengthSqr>1e-6 then Forward:=Forward.Normalize;
  Wind:=ToParent.MultDirection(WindWorld-Forward*Max(Speed,0));Gravity:=ToParent.MultDirection(Vector3(0,-9.81,0));
  Vec(5,Gravity,0);Vec(6,Wind,0);Vec(7,ToParent.MultDirection(Forward),0);
  for I:=0 to 3 do for J:=0 to 3 do Rows[8+I][J]:=Frame.Data[I,J];
  Result:=CreateHairGpuInput(FGpuState,Rows);FGpuAuthoritative:=True;
end;
procedure TRiderHairDetachedController.RenderPoints(out Points:THairPoints);
begin
  PullGpuState;
  FPhysics.RenderPoints(Points);
end;
procedure TRiderHairDetachedController.SyncState(var State:THairSimulationState);
begin PullGpuState;Capture(State)end;
procedure TRiderHairDetachedController.Capture(out State:THairSimulationState);
begin
  PullGpuState;
  State:=Default(THairSimulationState);State.Color:=FColor;State.Helmet:=FHelmet;
  State.Covered:=FCovered;State.Detail:=FDetail;State.TickAccum:=FTickAccum;
  State.Motion:=FPhysics.State;State.View:=FView;
end;
procedure TRiderHairDetachedController.Restore(const State:THairSimulationState);
begin
  if(State.View.Style<>FStyle)or(State.Helmet<>FHelmet)then
    raise EArgumentException.Create('Detached hair profile changed; recapture authored guides');
  FColor:=State.Color;FCovered:=State.Covered;FDetail:=State.Detail;
  FTickAccum:=State.TickAccum;FView:=State.View;FPhysics.Restore(State.Motion);
  PushCpuState;
  FGpuAuthoritative:=False;
end;

constructor TFutureHair.Create;
begin
  inherited;
  Task:=TRiderFrameTask.Create;Solver:=TRiderHairPhysics.Create;
end;

destructor TFutureHair.Destroy;
begin Task.Free;Solver.Free;inherited end;

procedure TFutureHair.Invalidate;
begin Valid:=False end;

procedure TFutureHair.Calculate;
begin
  Solver.Advance(Dt,Frame,Gravity,Wind,Travel,Speed);
  Solver.RenderPoints(Points);
end;

procedure TRiderHair.CalculateStep;
begin
  FPhysics.Advance(FStepDt,FStepFrame,FStepGravity,FStepWind,FStepTravel,FStepSpeed);
  if FStepUpload then FPhysics.RenderPoints(FStepPoints);
end;

procedure TRiderHair.FinishUpdate;
begin
  if not FStepReady then Exit;
  FStepReady:=False;
  if FPhysicsTask<>nil then FPhysicsTask.Finish;
  if FStepUpload then begin
    Move(FStepPoints[0],FPoints.L^,SizeOf(FStepPoints));
    FPointsField.Send(FPoints);
  end;
end;

procedure TRiderHair.Update(Scene:TCastleScene;Dt,Speed:Single;ParentWorld:PMatrix4);
begin
  BeginUpdate(Scene,Dt,Speed,ParentWorld);
  FinishUpdate;
end;

procedure TRiderHair.BeginUpdate(Scene:TCastleScene;Dt,Speed:Single;ParentWorld:PMatrix4);
const QualityScale:array[0..3]of Single=(0.40,0.65,1.0,1.5);
var Frame,WorldFrame,WorldInverse,ToParent:TMatrix4;Wind,Gravity,Forward:TVector3;
  Pixels,NewDetail:Single;Quality:Integer;
begin
  FinishUpdate;
  if(FData=nil)or(FStyle=rhsBald)or(Scene=nil)then Exit;
  if FBundlesAppearance<>nil then FBundlesAppearance.AlphaToCoverage:=RiderHairProbeCoverage;
  Frame:=Scene.Transform*FRoot.Matrix;
  WorldFrame:=Frame;
  if ParentWorld<>nil then WorldFrame:=ParentWorld^*Frame
  else if Scene.HasWorldTransform then WorldFrame:=Scene.WorldTransform*FRoot.Matrix;
  { The actual visible pass selects LOD, including editor cameras. Physics
    consumes its last selection; shadow rendering never changes solver detail. }
  if FScreenPixels>0 then begin
    Quality:=EnsureRange(RiderHairQuality,0,3);Pixels:=FScreenPixels*QualityScale[Quality];
    NewDetail:=EnsureRange((Pixels-30)/100,0,1);if Quality=0 then NewDetail:=0;
    if Abs(NewDetail-FDetail)>0.025 then begin FDetail:=NewDetail;FDetailField.Send(FDetail) end;
  end;
  if Dt<=0 then begin
    if FStyle in [rhsLongBraid,rhsDoubleBraids,rhsDreadlocks]then SendPhysics;
    Exit;
  end;
  if not RiderHairProbePhysics then Exit;
  FPhysics.SetDetail(FLod);
  FTickAccum:=FTickAccum+Dt;
  if(FLod>=2)and(FTickAccum<1/30)then Exit;
  { Measure head movement in the bike frame. Convert environmental forces from
    world into that same frame, without subtracting kilometre-scale positions. }
  ToParent:=TMatrix4.Identity;
  if WorldFrame.TryInverse(WorldInverse)then ToParent:=Frame*WorldInverse;
  if ParentWorld<>nil then Forward:=ParentWorld^.MultDirection(Scene.Transform.MultDirection(Vector3(0,0,1)))
  else Forward:=Scene.LocalToWorldDirection(Vector3(0,0,1));
  if Forward.LengthSqr>1e-6 then Forward:=Forward.Normalize;
  if Assigned(RiderWindSampler)then
    Wind:=RiderWindSampler(WorldFrame.MultPoint(Vector3(0,0.04,-0.02)))
  else Wind:=RiderWindWorld;
  Wind:=Wind-Forward*Max(Speed,0);
  Wind:=ToParent.MultDirection(Wind);
  Gravity:=ToParent.MultDirection(Vector3(0,-9.81,0));
  FStepDt:=FTickAccum;FStepFrame:=Frame;FStepSpeed:=Speed;
  FStepGravity:=Gravity;FStepWind:=Wind;FStepTravel:=ToParent.MultDirection(Forward);
  FStepUpload:=RiderHairProbeUpload;
  if RideVisualUpdate and (Future<>nil) then begin
    { Keep rendering the last points in head-local space. The same evaluator
      can switch between different actors while this copy integrates. }
    if Future.Task.Pending then begin
      if not Future.Task.TryTake(TFramesPerSecond.RenderFrameId) then Exit;
      if Future.Valid and not Future.Task.Failed and (Future.Style=FStyle) and
         (Future.Helmet=FHelmet) and (Future.FromTime=FPhysics.State.Time) and
         (FTickAccum<=0.25) then begin
        FPhysics.Restore(Future.Solver.State);
        if FStepUpload then begin
          Move(Future.Points[0],FPoints.L^,SizeOf(Future.Points));
          FPointsField.Send(FPoints);
        end;
      end else RejectFrameResult;
    end;
    Future.Solver.ImportProfile(FPhysics.ExportProfile);
    Future.Solver.Restore(FPhysics.State);Future.Solver.SetDetail(FLod);
    Future.FromTime:=FPhysics.State.Time;Future.Frame:=Frame;
    Future.Style:=FStyle;Future.Helmet:=FHelmet;Future.Valid:=True;
    Future.Dt:=Min(0.1,FTickAccum);Future.Speed:=Speed;
    Future.Gravity:=Gravity;Future.Wind:=Wind;Future.Travel:=FStepTravel;
    if Future.Task.TrySubmit(fwHair,TFramesPerSecond.RenderFrameId,@Future.Calculate) then FTickAccum:=0;
    Exit;
  end;
  if Future<>nil then Future.Invalidate;
  if FutureFramesEnabled then CalculateStep else begin
    if FPhysicsTask=nil then FPhysicsTask:=TRiderFrameTask.Create;
    FPhysicsTask.Submit(fwHair,@CalculateStep);
  end;
  FStepReady:=True;FTickAccum:=0;
end;
procedure TRiderHair.SetTorso(Scene:TCastleScene;const A,B:TVector3;Radius:Single);
var Inv,Frame:TMatrix4;Scale:Single;
begin
  FinishUpdate;
  if Scene=nil then Exit;
  Frame:=Scene.Transform*FRoot.Matrix;
  if not Frame.TryInverse(Inv)then Exit;
  Scale:=Max(0.1,Frame.MultDirection(Vector3(0,1,0)).Length);
  FPhysics.SetTorso(Inv.MultPoint(A),Inv.MultPoint(B),Radius/Scale);
end;
function TRiderHair.CaptureReplay:THairMotionState;
begin
  FinishUpdate;
  Result:=FPhysics.State;Result.PendingTime:=FTickAccum;
  Result.DetailLevel:=FLod;Result.ShaderDetail:=FDetail;
end;
procedure TRiderHair.RestoreReplay(const Value:THairMotionState);
begin
  FinishUpdate;
  FPhysics.Restore(Value);FTickAccum:=Value.PendingTime;
  FLod:=EnsureRange(Value.DetailLevel,0,HairLodCount-1);
  FDetail:=EnsureRange(Value.ShaderDetail,0,1);FDetailField.Send(FDetail);SendPhysics;
end;
procedure TRiderHair.DebugJson(Result:TJSONObject);
begin
  FinishUpdate;
  Result.Add('style',HairIds[FStyle]);Result.Add('triangles',TriangleCount);Result.Add('lod',FLod);
  Result.Add('screen_pixels',FScreenPixels);Result.Add('shadow_pixels',FShadowPixels);
  Result.Add('shadow_lod',FShadowLod);Result.Add('shadow_triangles',LodTriangleCount(FShadowLod));
  Result.Add('groom_loaded',FData<>nil);Result.Add('guide_count',HairGuideCount);
  Result.Add('simulated_guide_count',FPhysics.ActiveGuideCount);
  Result.Add('displacement_m',FPhysics.MaxDisplacement);Result.Add('length_error_m',FPhysics.MaxLengthError);
  Result.Add('motion_time',FPhysics.State.Time);Result.Add('helmet',FHelmet);
  Result.Add('physics_hz',1/Max(FPhysics.State.StepSeconds,1/120));
end;

procedure TRiderHair.CaptureSimulation(var State:THairSimulationState);
begin
  FinishUpdate;
  State.Color:=FColor;State.Helmet:=FHelmet;State.Covered:=FCovered;
  State.Detail:=FDetail;
  State.TickAccum:=FTickAccum;
  State.Motion:=FPhysics.State;State.View:=CaptureView;
end;

procedure TRiderHair.RestoreSimulation(const State:THairSimulationState);
begin
  FinishUpdate;
  { Restore static guide selection before restoring the actor's independent
    integration state. SetStyle/Helmet may reset the solver. }
  SetStyle(State.View.Style);SetHelmet(State.Helmet);SetCovered(State.Covered);
  FColor:=State.Color;
  FDetail:=State.Detail;
  FTickAccum:=State.TickAccum;
  FPhysics.Restore(State.Motion);RestoreView(State.View);
end;
end.

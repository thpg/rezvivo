unit GameHandFlagRender;

{$mode objfpc}{$H+}

interface

uses CastleVectors, CastleBoxes, CastleScene, CastleRenderInstance, X3DFields,
  GameHandFlagGeometry, GameRideFlags;

type
  THandFlagModel = class(TCastleScene)
  private
    FControls: TMFVec3f;
    FBounds: TBox3D;
  public
    procedure LoadDesign(Design: Byte);
    function LocalBoundingBox: TBox3D; override;
    property Controls: TMFVec3f read FControls;
  end;

  { Render collectors retain packets until all colour and depth draws finish. }
  TFlagPosePacket = class(TInterfacedObject, ICastleRenderInstance)
  private
    FSource, FPoints: TMFVec3f;
    FCaches: ICastleRenderInstanceCaches;
    FRevision: QWord;
  public
    constructor Create(Source: TMFVec3f; const Caches: ICastleRenderInstanceCaches);
    destructor Destroy; override;
    procedure Publish(const Value: TFlagPoints);
    function ResolveValue(const Source: TObject): TObject;
    function ShapeTransform(const Source: TObject; const Default: TMatrix4): TMatrix4;
    function PoseRevision: QWord;
    function UniformRevision: QWord;
    function ResolveCache(const Source:TObject; const CacheClass:TCastleRenderInstanceCacheClass):TCastleRenderInstanceCache;
    property Source: TMFVec3f read FSource;
  end;

function FlagWidth(Design: Byte): Single;

implementation

uses Math, CastleRenderOptions, X3DNodes, CastleEffectSharing;

function FlagWidth(Design: Byte): Single;
begin
  Result := FlagHeight * (FlagAspectMilli[Design] / 1000.0);
end;

procedure THandFlagModel.LoadDesign(Design: Byte);
var Shape: TShapeNode; UV: TTextureCoordinateNode; Tex: array of TVector2;
    Shift: TVector2; Grid: TFlagPoints; I: Integer; Radius: Single;
    Effect: TEffectNode; Part: TEffectPartNode;
begin
  Load('castle-data:/props/HandFlag.x3d');
  if Design<>UciFlag then begin
    UV:=RootNode.FindNode(TTextureCoordinateNode,'FlagUV') as TTextureCoordinateNode;
    Shift:=Vector2((Design mod 16)/16,-(Design div 16)/16);
    SetLength(Tex,UV.FdPoint.Count);
    for I:=0 to High(Tex) do Tex[I]:=UV.FdPoint.Items[I]+Shift;
    UV.SetPoint(Tex);
  end;
  for I:=0 to High(Grid) do Grid[I]:=FlagRestPoint(I mod FlagColumns,I div FlagColumns,FlagWidth(Design));
  Effect:=TEffectNode.Create('HandFlagCloth');
  Effect.Language:=slGLSL;
  Effect.UniformMissing:=umIgnore;
  FControls:=TMFVec3f.Create(Effect,True,'flagCloth',Grid);
  Effect.AddCustomField(FControls);
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'flagGrid',
    Vector4(FlagSeamX,FlagTop,(FlagColumns-1)/FlagMeshWidth,(FlagRows-1)/FlagHeight)));
  Part:=TEffectPartNode.Create;
  Part.ShaderType:=stVertex;
  Part.SetUrl(['castle-data:/props/HandFlag.vs']);
  Effect.SetParts([Part]);
  ShareEffectProgram(Effect,True);
  Shape:=RootNode.FindNode(TShapeNode,'HandFlag') as TShapeNode;
  Shape.Appearance.FdEffects.Add(Effect);
  Radius:=FlagWidth(Design)+0.09;
  FBounds:=Box3D(Vector3(-Radius,Min(-0.093,FlagTop-FlagHeight-Radius),-Radius),
    Vector3(Radius,FlagTop+Radius,Radius));
  { Only the animated sheet's conservative bounds are valid for culling. }
  ShapeFrustumCulling:=False;
  SceneOcclusionCulling:=False;
end;

function THandFlagModel.LocalBoundingBox: TBox3D;
begin
  Result:=FBounds;
end;

constructor TFlagPosePacket.Create(Source: TMFVec3f; const Caches: ICastleRenderInstanceCaches);
begin
  inherited Create;
  FSource:=Source;
  FPoints:=TMFVec3f.Create(nil,False,'flagCloth',[]);
  FCaches:=Caches;
end;

destructor TFlagPosePacket.Destroy;
begin
  FPoints.Free;
  inherited;
end;

procedure TFlagPosePacket.Publish(const Value: TFlagPoints);
begin
  FPoints.Send(Value);
  FRevision:=NextRenderInstanceUniformRevision;
end;

function TFlagPosePacket.ResolveValue(const Source: TObject): TObject;
begin
  if Source=FSource then Result:=FPoints else Result:=Source;
end;

function TFlagPosePacket.ShapeTransform(const Source:TObject;const Default:TMatrix4):TMatrix4;
begin Result:=Default end;

function TFlagPosePacket.PoseRevision:QWord;
begin Result:=FRevision end;

function TFlagPosePacket.UniformRevision:QWord;
begin Result:=FRevision end;

function TFlagPosePacket.ResolveCache(const Source:TObject;const CacheClass:TCastleRenderInstanceCacheClass):TCastleRenderInstanceCache;
begin Result:=FCaches.Resolve(Source,CacheClass) end;

end.

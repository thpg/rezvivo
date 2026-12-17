unit GameBotShadow;
{$mode objfpc}{$H+}
interface
uses GameShadowPose, Classes, CastleScene, CastleTransform, CastleVectors, X3DNodes, BikeParametric, RiderTripo;
const
  { Eleven body segments, six frame tubes and sixteen segments per wheel. }
  BotShadowMaxSegments = ShadowBodyAndFrame + 2*16;
type
  { One small depth-only mesh in the existing atlas. No extra receiver,
    shadow texture, skin shader or material/face/hair passes for distant NPCs. }
  TBotShadow = class(TCastleScene)
  private
    FCoords:TCoordinateNode;
    FGeometry:TIndexedTriangleSetNode;
    FPoints:array[0..BotShadowMaxSegments*12-1]of TVector3;
    FIndices:array[0..BotShadowMaxSegments*60-1]of Integer;
    FWheelCircle:array[0..16]of TVector3;
    procedure UpdateModel(Bike:TBikeInstance; Character:TCharacterInstance);
  protected
    procedure LocalRender(const Params:TRenderParams);override;
  public
    Active:Boolean;
    constructor Create(AOwner:TComponent);override;
    procedure UpdatePose(Bike:TBikeInstance);
    procedure UpdateCharacter(Character:TCharacterInstance);
  end;
implementation
uses Math, CastleRenderOptions, CastleRenderContext, RiderRuntimeAudit;

constructor TBotShadow.Create(AOwner:TComponent);
var Root:TX3DRootNode;Shape:TShapeNode;I,K,O,L:Integer;
begin
  inherited;
  Root:=TX3DRootNode.Create;Shape:=TShapeNode.Create;
  FCoords:=TCoordinateNode.Create;FGeometry:=TIndexedTriangleSetNode.Create;
  FGeometry.Coord:=FCoords;FGeometry.Solid:=False;Shape.Geometry:=FGeometry;
  Root.AddChildren(Shape);Load(Root,True);
  Collides:=False;Pickable:=False;
  { Every segment has the same topology. Keep indices and circle samples
    for the lifetime of the proxy, without per-pose allocations or trig. }
  for I:=0 to BotShadowMaxSegments-1 do begin
    O:=I*12;L:=I*60;
    for K:=0 to 5 do begin
      FIndices[L+K*6]:=O+K;FIndices[L+K*6+1]:=O+(K+1)mod 6;FIndices[L+K*6+2]:=O+6+K;
      FIndices[L+K*6+3]:=O+6+K;FIndices[L+K*6+4]:=O+(K+1)mod 6;FIndices[L+K*6+5]:=O+6+(K+1)mod 6;
    end;
    for K:=0 to 3 do begin
      FIndices[L+36+K*6]:=O;FIndices[L+37+K*6]:=O+K+2;FIndices[L+38+K*6]:=O+K+1;
      FIndices[L+39+K*6]:=O+6;FIndices[L+40+K*6]:=O+7+K;FIndices[L+41+K*6]:=O+8+K;
    end;
  end;
  for I:=0 to High(FWheelCircle) do
    FWheelCircle[I]:=Vector3(Cos(I*Pi/8),Sin(I*Pi/8),0)*ShadowWheelRadius;
end;

procedure TBotShadow.LocalRender(const Params:TRenderParams);
begin
  if Active and(Params.RenderingCamera.Target in[rtShadowMap,rtVarianceShadowMap])then
    inherited;
end;

procedure TBotShadow.UpdatePose(Bike:TBikeInstance);
begin
  if Bike<>nil then UpdateModel(Bike,Bike.ReadRider);
end;

procedure TBotShadow.UpdateCharacter(Character:TCharacterInstance);
begin
  if Character<>nil then UpdateModel(nil,Character);
end;

procedure TBotShadow.UpdateModel(Bike:TBikeInstance; Character:TCharacterInstance);
const HexCircle:array[0..5]of TVector2=(
  (X:1;Y:0),(X:0.5;Y:0.866025404),(X:-0.5;Y:0.866025404),
  (X:-1;Y:0),(X:-0.5;Y:-0.866025404),(X:0.5;Y:-0.866025404));
var I,J,PointCount,IndexCount:Integer;C:TVector3;Pose:TShadowPose;
  procedure Segment(const P,Q:TVector3;R:Single);
  var K,O:Integer;Along,Side,Up,W:TVector3;
  begin
    Along:=Q-P;if Along.Length<0.001 then Exit;Along:=Along.Normalize;
    Up:=Vector3(0,1,0);if Abs(Along.Y)>0.9 then Up:=Vector3(1,0,0);
    Side:=TVector3.CrossProduct(Along,Up).Normalize;Up:=TVector3.CrossProduct(Along,Side);
    O:=PointCount;Assert(O+12<=Length(FPoints));
    Inc(PointCount,12);
    for K:=0 to 5 do begin
      W:=(Side*HexCircle[K].X+Up*HexCircle[K].Y)*R;
      FPoints[O+K]:=P+W;FPoints[O+6+K]:=Q+W;
    end;
  end;
begin
  CountRiderWork(rwBotShadowPose);
  ReadShadowPose(Bike,Character,Pose);
  PointCount:=0;
  for I:=0 to Pose.Count-1 do
    with Pose.Segments[I] do Segment(A,B,Radius);
  for J:=0 to Pose.WheelCount-1 do begin
    C:=Pose.Wheels[J];
    for I:=0 to 15 do
      Segment(C+FWheelCircle[I],C+FWheelCircle[I+1],0.02);
  end;
  FCoords.SetPoint(Slice(FPoints,PointCount));
  IndexCount:=(PointCount div 12)*60;
  if FGeometry.FdIndex.Count<>IndexCount then
    FGeometry.SetIndex(Slice(FIndices,IndexCount));
end;
end.

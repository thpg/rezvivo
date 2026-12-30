unit GameWorkoutGates;
{$mode objfpc}{$H+}{$codepage UTF8}
interface
uses Classes,SysUtils,fpjson,CastleVectors,CastleScene,CastleTransform,X3DNodes,
  GameWorkoutGateGuide,GameWorkoutGateMesh,GameWorkoutPlayer,GamePhysicalAgent,GamePhysicsCommon,GameWorkoutGateRoad;
type
  { Both the hidden shader catalogue and a live gate use the same nodes.
    Geometry belongs to the X3D root. These fields only track mutable values. }
  TWorkoutGateGeometry=class
  private
    FFrame,FDetail:TUnlitMaterialNode;
    FMesh:TGateMesh;
    FCoords:TCoordinateNode;
    FFrameColors:TColorNode;
    FTitle,FValue,FClock:TTextNode;
    FTitleTr,FValueTr,FClockTr:TTransformNode;
    procedure AppendGeometry(Root:TX3DRootNode);
  end;
  TWorkoutGateVisual=class(TWorkoutGateGeometry)
  private
    FOwner:TComponent;
    FParent:TCastleTransform;
    FScene:TCastleScene;
    FLastTitle,FLastValue,FLastClock:String;
    FGroundTime,FGroundY,FTargetY,FWidth:Single;
    FIndex:Integer;
    FHaveGround:Boolean;
    FLastColor:TVector3;
    FLastOpacity:Single;
    procedure Build;
  public
    constructor Create(AOwner:TComponent;AParent:TCastleTransform;const AName:String);
    destructor Destroy;override;
    procedure Hide;
    procedure Apply(const Pose:TWorkoutGatePose;const Title,Value,Clock:String;
      GroundQuery:TGroundQueryFunc;Seconds:Single);
    property Scene:TCastleScene read FScene;
  end;
  TWorkoutGates=class(TComponent)
  private
    FGuide:TWorkoutGateGuide;
    FUpcoming:TWorkoutGateVisual;
  public
    constructor Create(AOwner:TComponent;AParent:TCastleTransform);reintroduce;
    destructor Destroy;override;
    procedure Reset;
    procedure Step(Player:TWorkoutPlayer;Agent:TPhysicalAgent;Seconds:Single;WorldReady:Boolean;
      Source:TGateRoadSource);
    function Diagnostics:TJSONObject;
  end;
procedure AddWorkoutGateSample(Root:TX3DRootNode);
implementation
uses Math,CastleColors,CastleFonts,GameMenuTheme,UiTranslations,WorkoutFile;

constructor TWorkoutGateVisual.Create(AOwner:TComponent;AParent:TCastleTransform;const AName:String);
begin
  inherited Create;FOwner:=AOwner;FParent:=AParent;
  FScene:=TCastleScene.Create(FOwner);FScene.Name:=AName;
  { A visual marker must never become a wheel/ground/camera hit or a caster. }
  FScene.Exists:=False;FScene.Pickable:=False;FScene.Collides:=False;
  FScene.CastShadows:=False;FScene.ReceiveShadowVolumes:=False;
  FScene.ProcessEvents:=False;FParent.Add(FScene);
  FLastOpacity:=-1;
end;
destructor TWorkoutGateVisual.Destroy;
begin FScene.Free;inherited;end;
procedure TWorkoutGateVisual.Hide;
begin FScene.Exists:=False;FHaveGround:=False;end;

procedure TWorkoutGateGeometry.AppendGeometry(Root:TX3DRootNode);
var Mesh:TIndexedTriangleSetNode;App:TAppearanceNode;Sh:TShapeNode;
  function Material:TUnlitMaterialNode;
  begin
    Result:=TUnlitMaterialNode.Create;Result.EmissiveColor:=Vector3(1,1,1);
    Result.Transparency:=0;
  end;
  function LabelAt(const X,Y,Size,MaxWidth:Single;out Tr:TTransformNode):TTextNode;
  var Style:TFontStyleNode;
  begin
    Style:=TFontStyleNode.Create;Style.Family:=ffSans;Style.Justify:=fjMiddle;Style.Size:=Size;
    Style.CustomFont:=TCastleFont(MenuFont(True));
    Result:=TTextNode.Create;Result.FontStyle:=Style;Result.MaxExtent:=MaxWidth;
    App:=TAppearanceNode.Create;App.Material:=FDetail;
    Sh:=TShapeNode.Create;Sh.Geometry:=Result;Sh.Appearance:=App;
    Tr:=TTransformNode.Create;Tr.Translation:=Vector3(X,Y,0.382);
    Tr.AddChildren(Sh);Root.AddChildren(Tr);
  end;
begin
  FFrame:=Material;FDetail:=Material;FMesh.Build;
  FCoords:=TCoordinateNode.Create;FCoords.SetPoint(FMesh.Points(6));
  FFrameColors:=TColorNode.Create;FFrameColors.SetColor(FMesh.Colors(Vector3(0.25,0.8,0.85)));
  Mesh:=TIndexedTriangleSetNode.Create;Mesh.Coord:=FCoords;Mesh.Color:=FFrameColors;
  Mesh.ColorPerVertex:=True;Mesh.Solid:=False;Mesh.SetIndex(FMesh.Indices);
  App:=TAppearanceNode.Create;App.Material:=FFrame;
  Sh:=TShapeNode.Create;Sh.Geometry:=Mesh;Sh.Appearance:=App;Root.AddChildren(Sh);
  FTitle:=LabelAt(-0.86,4.00,0.25,1.78,FTitleTr);
  FValue:=LabelAt(-0.90,3.37,0.51,1.79,FValueTr);
  FClock:=LabelAt(1.09,3.63,0.64,1.47,FClockTr);
end;

procedure AddWorkoutGateSample(Root:TX3DRootNode);
var Sample:TWorkoutGateGeometry;
begin
  { The workout may begin after the shader library has been sealed. }
  Sample:=TWorkoutGateGeometry.Create;
  try
    Sample.AppendGeometry(Root);
    Sample.FTitle.FdString.Send(['Interval 2']);
    Sample.FValue.FdString.Send(['235 W']);
    Sample.FClock.FdString.Send(['20s']);
  finally Sample.Free end;
end;

procedure TWorkoutGateVisual.Build;
var Root:TX3DRootNode;
begin
  Root:=TX3DRootNode.Create;
  AppendGeometry(Root);
  FScene.Load(Root,True);
end;

procedure TWorkoutGateVisual.Apply(const Pose:TWorkoutGatePose;const Title,Value,Clock:String;
  GroundQuery:TGroundQueryFunc;Seconds:Single);
var P,C:TVector3;Y,Blend:Single;First:Boolean;
  procedure SetLabel(const Text:String;var Last:String;Node:TTextNode;Tr:TTransformNode);
  var Style:TFontStyleNode;Font:TCastleFont;W,K,H:Single;
  begin
    if Text=Last then Exit;
    Last:=Text;
    { CGE ignores Text.maxExtent. Match its glyph units using this same
      font without changing the shared UI font size. Keep each translated
      line inside its own half, even with 3-digit intervals or 4-digit FTP. }
    Style:=TFontStyleNode(Node.FontStyle);
    Font:=Style.CustomFont;
    W:=Style.Size*Font.TextWidth(Text)/Max(1,Font.Height);
    K:=Min(1.0,Node.MaxExtent/Max(0.001,W));
    H:=Min(1.0,1.12*K);
    Tr.Scale:=Vector3(K,H,1);
    Node.FdString.Send([Text])
  end;
begin
  if not Pose.Visible or (Pose.Opacity<0.001)then begin Hide;Exit;end;
  if FFrame=nil then Build;
  First:=not FScene.Exists or (FIndex<>Pose.NextIndex);
  FIndex:=Pose.NextIndex;
  P:=Pose.Position;Seconds:=Max(0.0,Seconds);
  if First then begin
    FGroundTime:=0;FGroundY:=P.Y;FHaveGround:=False;
  end;
  FGroundTime:=FGroundTime-Seconds;
  if Assigned(GroundQuery) and (FGroundTime<=0) and (Pose.DistanceAhead>3) then begin
    { Cache an absolute height. A rider moving up a hill must not pull a
      stationary arch up and down between two ground samples. }
    if GroundQuery(P.X,P.Z,P.Y,Y) and not IsNan(Y) and not IsInfinite(Y) then begin
      if not FHaveGround then FGroundY:=Y;
      FTargetY:=Y;FHaveGround:=True;
    end;
    FGroundTime:=0.20;
  end;
  if FHaveGround then begin
    FGroundY:=FGroundY+(FTargetY-FGroundY)*(1-Exp(-Seconds/0.18));
    Blend:=EnsureRange(Pose.DistanceAhead/5,0.0,1.0);
    P.Y:=P.Y+(FGroundY-P.Y)*Blend*Blend*(3-2*Blend);
  end;
  FScene.Translation:=P;
  FScene.Rotation:=Vector4(0,1,0,ArcTan2(-Pose.Forward.X,-Pose.Forward.Z));
  if First or (Abs(Pose.Width-FWidth)>0.025) then begin
    FWidth:=Pose.Width;FCoords.SetPoint(FMesh.Points(FWidth));
  end;
  C:=Vector3(Pose.Color.X,Pose.Color.Y,Pose.Color.Z);
  if not TVector3.Equals(C,FLastColor)then begin
    FFrameColors.SetColor(FMesh.Colors(C));FLastColor:=C;
  end;
  if Pose.Opacity<>FLastOpacity then begin
    FFrame.FdTransparency.Send(1-Pose.Opacity);
    FDetail.FdTransparency.Send(1-Pose.Opacity);FLastOpacity:=Pose.Opacity;
  end;
  SetLabel(Title,FLastTitle,FTitle,FTitleTr);
  SetLabel(Value,FLastValue,FValue,FValueTr);
  SetLabel(Clock,FLastClock,FClock,FClockTr);
  FScene.Exists:=True;
end;


constructor TWorkoutGates.Create(AOwner:TComponent;AParent:TCastleTransform);
begin
  inherited Create(AOwner);FGuide:=TWorkoutGateGuide.Create;
  FUpcoming:=TWorkoutGateVisual.Create(Self,AParent,'WorkoutGateUpcoming');
end;
destructor TWorkoutGates.Destroy;
begin FUpcoming.Free;FGuide.Free;inherited;end;
procedure TWorkoutGates.Reset;
begin FGuide.Reset;FUpcoming.Hide;end;

procedure TWorkoutGates.Step(Player:TWorkoutPlayer;Agent:TPhysicalAgent;Seconds:Single;WorldReady:Boolean;
  Source:TGateRoadSource);
var P:TVector3;Title,Value,Clock:String;Pose:TWorkoutGatePose;Target:Integer;Next:TWorkoutSegment;
begin
  if (Agent=nil)or(Agent.State=nil)then begin Reset;Exit;end;
  P:=Agent.State.WorldPosition;
  if Agent.Actor.Transform<>nil then P:=Agent.Actor.Transform.Translation;
  P.Y:=Agent.State.LastGroundY;
  if Agent.Physics<>nil then Source.Grade:=Agent.Physics.RoadGrade;
  if (Agent.Path<>nil) and Agent.Path.HasFitLoadProfile then Source.LoadHeight:=nil;
  FGuide.Update(Player,Agent.Path,P,Agent.State.ForwardDir,Agent.State.CurrentSpeed,
    Seconds,WorldReady,Agent.State,@Source);
  Pose:=FGuide.Upcoming;
  if not Pose.Visible then begin FUpcoming.Hide;Exit;end;
  Clock:=Format(UiText('%ds'),[Ceil(Pose.Remaining)]);
  Title:='REZVIVO';
  if Pose.Finish then Value:=UiText('Finish')
  else begin
    Value:=Format(UiText('Interval %d'),[Pose.NextIndex+1]);
    Next:=Player.Plan.Segments[Pose.NextIndex];
    if (Next<>nil) and (Next.Kind=wskFreeRide) then Title:=UiText('Free ride')
    else if (Next<>nil) and (Player.ReferenceWatts>0) then begin
      Target:=Round(Next.PowerLow*Player.ReferenceWatts*Player.Intensity);
      Title:=Value;Value:=IntToStr(Target)+UiText(' W');
    end;
  end;
  FUpcoming.Apply(Pose,Title,Value,Clock,Agent.State.GroundQuery,Seconds);
end;

function TWorkoutGates.Diagnostics:TJSONObject;
  function PoseJson(const P:TWorkoutGatePose):TJSONObject;
  begin
    Result:=TJSONObject.Create(['visible',P.Visible,'finish',P.Finish,
      'next_index',P.NextIndex,'remaining',P.Remaining,'ahead_m',P.DistanceAhead,
      'width',P.Width,'opacity',P.Opacity,'collides',False,'pickable',False]);
    Result.Add('position',TJSONArray.Create([P.Position.X,P.Position.Y,P.Position.Z]));
    Result.Add('forward',TJSONArray.Create([P.Forward.X,P.Forward.Y,P.Forward.Z]));
    Result.Add('color',TJSONArray.Create([P.Color.X,P.Color.Y,P.Color.Z]));
  end;
begin
  Result:=TJSONObject.Create(['lead_seconds',WorkoutGateLeadSeconds,'crossings',FGuide.Crossings,
    'crossing_elapsed',FGuide.CrossingElapsed,'crossing_plane_error_m',FGuide.CrossingPlaneError,
    'last_plane_gap_m',FGuide.LastPlaneGap,'initial_prediction_error_m',FGuide.FirstError,
    'total_correction_m',FGuide.TotalCorrections]);
  Result.Add('upcoming',PoseJson(FGuide.Upcoming));
  Result.Objects['upcoming'].Add('rendered',FUpcoming.Scene.Exists);
  if FGuide.Upcoming.Visible then begin
    Result.Objects['upcoming'].Add('initial_ahead_m',FGuide.InitialAhead);
    Result.Objects['upcoming'].Add('correction_m',FGuide.Corrections);
  end;
  if FUpcoming.Scene.Exists then
    Result.Objects['upcoming'].Add('render_y',FUpcoming.Scene.Translation.Y);
  Result.Add('passed',PoseJson(FGuide.Passed));
  Result.Objects['passed'].Add('rendered',False);
  Result.Add('crossing_point',TJSONArray.Create([FGuide.CrossingPoint.X,FGuide.CrossingPoint.Y,FGuide.CrossingPoint.Z]));
end;
end.

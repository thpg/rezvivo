unit GameLocalLightShadows;

{$mode objfpc}{$H+}

interface

uses CastleVectors, X3DNodes, X3DFields, BikeParametric, GameShadowPose,
  SceneDaylight, Osm3dFixedLights, GamePedestrianShadow, Osm3dGroundContacts, GameBodyShadow;

const
  LocalShadowBikeLimit = 12;
  LocalShadowDetailedBikes = 8;
  LocalShadowSmallDetailed = 3;
  LocalShadowSmallBikes = 8;
  LocalShadowCompactStride = 7;  { same wheels + torso and two legs }
  { Eye-space bounds, wheel axis + both hubs, then one vector per segment. }
  LocalShadowStride = 4 + ShadowBodyAndFrame;
  LocalShadowBaseRows = 114;
  PersonShadowSegments = BodyShadowSegments;
  PersonShadowStride = 2 + PersonShadowSegments;
  PersonShadowLimit = 8;

type
  TLocalLightShadows = class
  private
    FControl:TSFVec4f;
    FContactSpan:TSFVec2f;
    FProjection:TSFMatrix4f;
    FPose:TMFVec4f;
    FEnabled,FWorld:Boolean;
    FView:TMatrix4;
    FCount,FPoints,FSpots,FDetailLimit,FBikeLimit:Integer;
    FPoint:TFixedLampSelection;
    FSpot:array[0..High(TRideBeams)+Length(TBotHeadlights)] of TRideBeam;
    FSpread:array[0..High(TRideBeams)+Length(TBotHeadlights)] of Single;
    FBikes:array[0..LocalShadowBikeLimit-1] of TBikeInstance;
    FDistance:array[0..LocalShadowBikeLimit-1] of Single;
    FPeople:array[0..PersonShadowLimit-1] of record
      Distance:Single;
      case Custom:Boolean of
        False:(Model:TMatrix4;Pose:TPersonShadowPose);
        True:(Body:TBodyShadow);
    end;
    FPersonCount:Integer;
    FData:array of TVector4;
    FWalls:TBeamWalls;
    function ReserveBody(const Center:TVector3;HalfWidth:Single):Integer;
    procedure PackPerson(Index,Base:Integer);
    function LightWeight(const P:TVector3;PersonWidth:Single):Single;
    function PackBike(Bike:TBikeInstance;Index:Integer):Boolean;
  public
    Ground:TGroundContacts;
    constructor Create(Shader:TComposedShaderNode;Rows:Integer);
    destructor Destroy;override;
    function GroundCount:Integer;
    procedure BeginFrame(Enabled,World:Boolean;const View,Projection:TMatrix4;
      const Fixed:TFixedLampSelection;FixedCount:Integer;
      const Beams:TRideBeams;const Bots:TBotHeadlights;BotCount:Integer;const Walls:TBeamWalls=nil);
    procedure Consider(Bike:TBikeInstance);
    procedure ConsiderPerson(const Model:TMatrix4;const Pose:TPersonShadowPose);
    procedure ConsiderBody(const Pose:TBodyShadow);
    function PersonCount:Integer;
    function WallCount:Integer;
    procedure Publish;
    function RiderCount:Integer;
    property Enabled:Boolean read FEnabled;
    property World:Boolean read FWorld;
  end;

function LocalShadowRows:Integer;
function LocalShadowBikeRows(Count,Rows:Integer):Integer;
function LocalShadowDefines(Rows:Integer):String;

implementation

uses Math, SysUtils, CastleGLUtils;

function FullBikes(Rows:Integer):Integer;inline;
begin
  if Rows<=LocalShadowBaseRows then Result:=LocalShadowSmallDetailed
  else Result:=LocalShadowDetailedBikes;
end;

function MaxBikes(Rows:Integer):Integer;inline;
begin
  if Rows<=LocalShadowBaseRows then Result:=LocalShadowSmallBikes
  else Result:=LocalShadowBikeLimit;
end;

function LocalShadowBikeRows(Count,Rows:Integer):Integer;
var Full:Integer;
begin
  Full:=Min(Count,FullBikes(Rows));
  Result:=Full*LocalShadowStride+(Count-Full)*LocalShadowCompactStride;
end;

function LocalShadowRows:Integer;
begin
  { The original 114 vectors fit the mobile pass. When the driver can
    hold the whole group plus all other lighting uniforms, reserve room
    for both sets before the shader is prewarmed. }
  Result:=LocalShadowBaseRows;
  if (GLFeatures<>nil) and (GLFeatures.MaxFragmentUniformComponents>=2048) then
    Result:=LocalShadowDetailedBikes*LocalShadowStride+
      (LocalShadowBikeLimit-LocalShadowDetailedBikes)*LocalShadowCompactStride+
      PersonShadowLimit*PersonShadowStride+MaxBeamWalls*2;
end;

function LocalShadowDefines(Rows:Integer):String;
begin
  Result:='#define FX_CONTACT_LIMIT '+IntToStr(GroundContactLimit)+#10+
    '#define FX_SHADOW_ROWS '+IntToStr(Rows)+#10+
    '#define FX_MAX_BIKES '+IntToStr(MaxBikes(Rows))+#10+
    '#define FX_FULL_BIKES '+IntToStr(FullBikes(Rows))+#10+
    '#define FX_COMPACT_ROWS '+IntToStr(LocalShadowCompactStride)+#10+
    '#define FX_BIKE_ROWS '+IntToStr(LocalShadowStride)+#10+
    '#define FX_MAX_WALLS '+IntToStr(MaxBeamWalls)+#10+
    '#define FX_PERSON_ROWS '+IntToStr(PersonShadowStride)+#10+
    '#define FX_MAX_PEOPLE '+IntToStr(PersonShadowLimit)+#10;
end;

constructor TLocalLightShadows.Create(Shader:TComposedShaderNode;Rows:Integer);
begin
  inherited Create;
  FDetailLimit:=FullBikes(Rows);FBikeLimit:=MaxBikes(Rows);
  while (FBikeLimit>0) and (LocalShadowBikeRows(FBikeLimit,Rows)>Rows) do Dec(FBikeLimit);
  SetLength(FData,Rows);
  FControl:=TSFVec4f.Create(Shader,True,'fx_shadow',TVector4.Zero);
  FProjection:=TSFMatrix4f.Create(Shader,True,'fx_shadow_projection',TMatrix4.Identity);
  FPose:=TMFVec4f.Create(Shader,True,'fx_shadow_pose',FData);
  FContactSpan:=TSFVec2f.Create(Shader,True,'fx_contact_span',Vector2(0,0));
  Shader.AddCustomField(FContactSpan);
  Shader.AddCustomField(FControl);
  Shader.AddCustomField(FProjection);
  Shader.AddCustomField(FPose);
end;

destructor TLocalLightShadows.Destroy;
begin
  if Ground.Active then begin
    GrassContactFrame.Count:=0;GrassContactFrame.Camera:=0;
  end;
  inherited;
end;

function TLocalLightShadows.GroundCount:Integer;
begin Result:=Round(FContactSpan.Value.Y) end;

procedure TLocalLightShadows.BeginFrame(Enabled,World:Boolean;const View,Projection:TMatrix4;
  const Fixed:TFixedLampSelection;FixedCount:Integer;
  const Beams:TRideBeams;const Bots:TBotHeadlights;BotCount:Integer;const Walls:TBeamWalls);
var I:Integer;
  procedure Add(const B:TRideBeam;Spread:Single);
  begin
    if B.Power<=0.001 then Exit;
    FSpot[FSpots]:=B;FSpread[FSpots]:=Spread;
    Inc(FSpots);
  end;
begin
  Ground.Reset;
  FCount:=0;FPersonCount:=0;FSpots:=0;FPoints:=0;
  if Enabled then begin
    FPoints:=Min(FixedCount,Length(Fixed));
    if FPoints>0 then FPoint:=Fixed;
    Add(Beams[0],0.20);
    for I:=1 to High(Beams) do Add(Beams[I],0.27);
    for I:=0 to Min(BotCount,Length(Bots))-1 do Add(Bots[I],0.20);
  end;
  FEnabled:=(FSpots+FPoints)>0;
  FWorld:=FEnabled and World;
  if FWorld and (FSpots>0) then FWalls:=Walls else FWalls:=nil;
  if not FEnabled then Exit;
  FView:=View;
  if FWorld and not TMatrix4.PerfectlyEquals(FProjection.Value,Projection) then FProjection.Send(Projection);
end;

function TLocalLightShadows.LightWeight(const P:TVector3;PersonWidth:Single):Single;
var I:Integer;Q,D:TVector3;Along,Width,SideSq:Single;
begin
  Result:=0;
  for I:=0 to FPoints-1 do
    with FPoint[I] do
      if (Vector3(X,Y,Z)-P).LengthSqr<Sqr(System.Abs(W)+1.4) then begin
        if PersonWidth>0 then Exit(1);
        Result:=1;Break;
      end;
  for I:=0 to FSpots-1 do begin
    Q:=P-FSpot[I].Origin;
    D:=FSpot[I].Direction;
    Along:=TVector3.DotProduct(Q,D);
    if PersonWidth>0 then begin
      { fx_headlight uses a Gaussian with a 0.003 visibility threshold.
        Outside 1.75 widths even full power cannot reach this person. }
      if (Along+PersonWidth<0.35) or (Along>37+PersonWidth) then Continue;
      Width:=0.28+(Along+PersonWidth)*FSpread[I];
      if Abs(Q.X*D.Z-Q.Z*D.X)<=PersonWidth+1.75*Width then Exit(1);
      Continue;
    end;
    { The rider behind the handlebars cannot block their own lamp. }
    if (Along<=0) or (Along>=38.4) then Continue;
    SideSq:=Max(0,Q.LengthSqr-Sqr(Along));
    if SideSq>=Sqr(1.7+0.46*Along) then Continue;
    { Keep a fringe for the wheels, favour a lit silhouette in the core
      of a beam over a closer bike just grazing its outer cone. }
    Width:=1.15+FSpread[I]*Along;
    Result:=Max(Result,0.65+1.35*Min(1.0,FSpot[I].Power)*
      Max(0.0,1.0-SideSq/Sqr(Width)));
  end;
end;

procedure TLocalLightShadows.Consider(Bike:TBikeInstance);
var I:Integer;Center:TVector3;D,Weight:Single;
begin
  if not FEnabled or (Bike=nil) or (Bike.Group=nil) or not Bike.Group.ExistsInRoot or
     not Bike.Group.Visible or not Bike.Group.HasWorldTransform then Exit;
  Center:=Bike.Group.WorldTranslation+Vector3(0,0.82,0);
  D:=FView.MultPoint(Center).LengthSqr;
  if (D>Sqr(48.0)) or (FBikeLimit=0) then Exit;
  Weight:=LightWeight(Center,0);
  if Weight<=0 then Exit;
  D:=(D+1)/Weight;
  if (FCount=FBikeLimit) and (D>=FDistance[FBikeLimit-1]) then Exit;
  for I:=0 to FCount-1 do if FBikes[I]=Bike then Exit;
  I:=Min(FCount,FBikeLimit-1);
  while (I>0) and (D<FDistance[I-1]) do begin
    FBikes[I]:=FBikes[I-1];FDistance[I]:=FDistance[I-1];Dec(I);
  end;
  FBikes[I]:=Bike;FDistance[I]:=D;
  if FCount<FBikeLimit then Inc(FCount);
end;

{ Both ends of one short segment fit in one highp vec3. Relative to the
  body centre the useful range is +/- 2 m. Each pair of 12-bit coordinates
  is an exact Single integer, with at most 0.49 mm error per endpoint axis.
  See fx_packed_capsule. Wheels and bounding volumes keep full precision. }
function PackedSegment(const A,B,Center:TVector3;Radius:Single):TVector4;
  function Pair(X,Y,Origin:Single):Single;inline;
  var U,V:Integer;
  begin
    U:=EnsureRange(Round((X-Origin)*1024)+2048,0,4095);
    V:=EnsureRange(Round((Y-Origin)*1024)+2048,0,4095);
    Result:=U*4096+V;
  end;
begin
  Result:=Vector4(Pair(A.X,B.X,Center.X),Pair(A.Y,B.Y,Center.Y),Pair(A.Z,B.Z,Center.Z),Radius);
end;

function TLocalLightShadows.PackBike(Bike:TBikeInstance;Index:Integer):Boolean;
var Pose:TShadowPose;M:TMatrix4;I,Base:Integer;Axis,Center:TVector3;Scale:Single;
  function Point(const P:TVector3;W:Single):TVector4;
  var V:TVector3;
  begin V:=M.MultPoint(P);Result:=Vector4(V.X,V.Y,V.Z,W) end;
begin
  ReadShadowPose(Bike,Bike.ReadRider,Pose,Index>=FDetailLimit);
  Result:=(Pose.Count+Pose.WheelCount)>0;
  if not Result then Exit;
  Base:=LocalShadowBikeRows(Index,Length(FData));
  Assert((Index<FDetailLimit) or (Pose.Count<=LocalShadowCompactStride-4));
  M:=FView*Bike.Group.WorldTransform;
  Axis:=M.MultDirection(Vector3(0,0,1));
  Scale:=Max(Axis.Length,0.00001);
  Axis:=Axis*(1/Scale);
  Center:=M.MultPoint(Vector3(0,0.82,0));
  FData[Base]:=Vector4(Center.X,Center.Y,Center.Z,Pose.Count);
  FData[Base+1]:=Vector4(Axis.X,Axis.Y,Axis.Z,Pose.WheelCount);
  for I:=0 to Pose.WheelCount-1 do
    FData[Base+2+I]:=Point(Pose.Wheels[I],ShadowWheelRadius*Scale);
  for I:=0 to Pose.Count-1 do
    with Pose.Segments[I] do
      FData[Base+4+I]:=PackedSegment(M.MultPoint(A),M.MultPoint(B),Center,Radius*Scale);
end;

function TLocalLightShadows.ReserveBody(const Center:TVector3;HalfWidth:Single):Integer;
var I:Integer;D:Single;
begin
  Result:=-1;
  D:=FView.MultPoint(Center).LengthSqr;
  if (D>Sqr(48.0)) or ((FPersonCount=Length(FPeople)) and
    (D>=FPeople[High(FPeople)].Distance)) or
    (LightWeight(Center,HalfWidth)<=0) then Exit;
  I:=Min(FPersonCount,High(FPeople));
  while (I>0) and (D<FPeople[I-1].Distance) do begin
    FPeople[I]:=FPeople[I-1];Dec(I);
  end;
  FPeople[I].Distance:=D;
  if FPersonCount<Length(FPeople) then Inc(FPersonCount);
  Result:=I;
end;

procedure TLocalLightShadows.ConsiderPerson(const Model:TMatrix4;const Pose:TPersonShadowPose);
var I:Integer;
begin
  if not FWorld or (Pose.Scale<=0) then Exit;
  I:=ReserveBody(Model.MultPoint(Pose.Center),Pose.HalfWidth*Model.MultDirection(Vector3(0,1,0)).Length);
  if I<0 then Exit;
  FPeople[I].Custom:=False;
  FPeople[I].Model:=Model;
  FPeople[I].Pose:=Pose;
end;

procedure TLocalLightShadows.ConsiderBody(const Pose:TBodyShadow);
var I:Integer;
begin
  if not FWorld or (Pose.Radius<=0) then Exit;
  I:=ReserveBody(Pose.Center,Pose.HalfWidth);
  if I<0 then Exit;
  FPeople[I].Custom:=True;
  FPeople[I].Body:=Pose;
end;

procedure TLocalLightShadows.PackPerson(Index,Base:Integer);
const
  { Radius from joint to next joint. Zero terminates a chain. }
  JointRadius:array[1..PersonShadowJoints] of Single=(0.152,0.10,0,
    0.057,0.046,0,0.092,0.067,0.056,0,0.057,0.046,0,0.092,0.067,0.056,0);
var I,J:Integer;M:TMatrix4;C,P:TVector3;Size:Single;
  V:array[1..PersonShadowJoints] of TVector3;
begin
  if FPeople[Index].Custom then with FPeople[Index].Body do begin
    C:=FView.MultPoint(Center);
    FData[Base]:=Vector4(C.X,C.Y,C.Z,Sqr(Radius));
    FData[Base+1]:=Vector4(HalfWidth,HalfHeight,FootLevel,1.0);
    { In a leg pair the end of the upper limb is also the start
      of the lower limb. Reuse those four coordinates for the tail
      and ears without increasing uniform pressure on GLES. }
    if TailMidRadius>0 then FData[Base+1].W:=-TailMidRadius;
    for I:=0 to High(Part) do begin
      P:=Part[I].A;
      if TailMidRadius>0 then
        case I of
          5,7: P:=TailBend[(I-5) div 2];
          9,11: P:=EarTip[(I-9) div 2];
        end;
      FData[Base+2+I]:=PackedSegment(FView.MultPoint(P),FView.MultPoint(Part[I].B),C,Part[I].Radius);
    end;
    Exit;
  end;
  M:=FView*FPeople[Index].Model;
  with FPeople[Index].Pose do begin
    Size:=M.MultDirection(Vector3(0,1,0)).Length;
    C:=M.MultPoint(Center);
    FData[Base]:=Vector4(C.X,C.Y,C.Z,Sqr(Radius*Size));
    FData[Base+1]:=Vector4(HalfWidth*Size,HalfHeight*Size,FootLevel*Size,Scale*Size);
    for I:=1 to PersonShadowJoints do V[I]:=M.MultPoint(Point[I]);
    J:=Base+2;
    for I:=1 to PersonShadowJoints-1 do
      if JointRadius[I]>0 then begin
        FData[J]:=PackedSegment(V[I],V[I+1],C,JointRadius[I]*Size*Scale);
        Inc(J);
      end;
    Assert(J=Base+PersonShadowStride);
  end;
end;

procedure TLocalLightShadows.Publish;
var I,N,Used,People,WallN,ContactBase,Contacts:Integer;Control:TVector4;A,B:TVector3;
begin
  N:=0;
  for I:=0 to FCount-1 do begin
    if PackBike(FBikes[I],N) then Inc(N);
    FBikes[I]:=nil;
  end;
  FCount:=0;
  { Reuse the free part of the existing fragment uniform array on ES. }
  Used:=LocalShadowBikeRows(N,Length(FData));
  People:=Min(FPersonCount,(Length(FData)-Used) div PersonShadowStride);
  for I:=0 to People-1 do begin
    PackPerson(I,Used);Inc(Used,PersonShadowStride);
  end;
  FPersonCount:=0;
  { Allocate only spare rows on small devices. Preserve every actor first. }
  WallN:=Min(Min(Length(FWalls),MaxBeamWalls),(Length(FData)-Used) div 2);
  for I:=0 to WallN-1 do begin
    A:=FView.MultPoint(FWalls[I].A);B:=FView.MultPoint(FWalls[I].B);
    FData[Used]:=Vector4(A.X,A.Y,A.Z,FWalls[I].HeightA);
    FData[Used+1]:=Vector4(B.X,B.Y,B.Z,FWalls[I].HeightB);
    Inc(Used,2);
  end;
  FWalls:=nil;
  ContactBase:=Used;
  Ground.Publish(GrassContactFrame,FData,Used,Contacts);
  if Contacts=0 then ContactBase:=0;
  if (FContactSpan.Value.X<>ContactBase) or (FContactSpan.Value.Y<>Contacts) then
    FContactSpan.Send(Vector2(ContactBase,Contacts));
  if Used>0 then FPose.Send(Slice(FData,Used));
  Control:=Vector4(Ord(FEnabled),Ord(FWorld)+WallN,N,People);
  if (Control-FControl.Value).LengthSqr>0 then FControl.Send(Control);
end;

function TLocalLightShadows.WallCount:Integer;
begin
  Result:=Max(0,Round(FControl.Value.Y)-1);
end;

function TLocalLightShadows.PersonCount:Integer;
begin
  Result:=Round(FControl.Value.W);
end;

function TLocalLightShadows.RiderCount:Integer;
begin
  Result:=Round(FControl.Value.Z);
end;

end.

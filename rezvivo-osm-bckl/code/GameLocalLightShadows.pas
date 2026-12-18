unit GameLocalLightShadows;

{$mode objfpc}{$H+}

interface

uses CastleVectors, X3DNodes, X3DFields, BikeParametric, GameShadowPose,
  SceneDaylight, Osm3dFixedLights, GamePedestrianShadow;

const
  LocalShadowBikeLimit = 3;
  { Eye-space bounds, wheel axis + both hubs, then one vector per segment. }
  LocalShadowStride = 4 + ShadowBodyAndFrame;
  LocalShadowBaseRows = 114;
  PersonShadowSegments = 12;
  PersonShadowStride = 2 + PersonShadowSegments;
  PersonShadowLimit = 8;

type
  TLocalLightShadows = class
  private
    FControl:TSFVec4f;
    FProjection:TSFMatrix4f;
    FPose:TMFVec4f;
    FEnabled,FWorld:Boolean;
    FView:TMatrix4;
    FCount,FPoints,FSpots:Integer;
    FPoint:TFixedLampSelection;
    FSpot:array[0..High(TRideBeams)+Length(TBotHeadlights)] of TRideBeam;
    FSpread:array[0..High(TRideBeams)+Length(TBotHeadlights)] of Single;
    FBikes:array[0..LocalShadowBikeLimit-1] of TBikeInstance;
    FDistance:array[0..LocalShadowBikeLimit-1] of Single;
    FPeople:array[0..PersonShadowLimit-1] of record
      Distance:Single;
      Model:TMatrix4;
      Pose:TPersonShadowPose;
    end;
    FPersonCount:Integer;
    FData:array of TVector4;
    FWalls:TBeamWalls;
    procedure PackPerson(Index,Base:Integer);
    function Reached(const P:TVector3;PersonWidth:Single=0):Boolean;
    function PackBike(Bike:TBikeInstance;Index:Integer):Boolean;
  public
    constructor Create(Shader:TComposedShaderNode;Rows:Integer);
    procedure BeginFrame(Enabled,World:Boolean;const View,Projection:TMatrix4;
      const Fixed:TFixedLampSelection;FixedCount:Integer;
      const Beams:TRideBeams;const Bots:TBotHeadlights;BotCount:Integer;const Walls:TBeamWalls=nil);
    procedure Consider(Bike:TBikeInstance);
    procedure ConsiderPerson(const Model:TMatrix4;const Pose:TPersonShadowPose);
    function PersonCount:Integer;
    function WallCount:Integer;
    procedure Publish;
    function RiderCount:Integer;
    property Enabled:Boolean read FEnabled;
    property World:Boolean read FWorld;
  end;

function LocalShadowRows:Integer;
function LocalShadowDefines(Rows:Integer):String;

implementation

uses Math, SysUtils, CastleGLUtils;

function LocalShadowRows:Integer;
begin
  { The original 114 vectors fit the mobile pass. When the driver can
    hold the whole group plus all other lighting uniforms, reserve room
    for both sets before the shader is prewarmed. }
  Result:=LocalShadowBaseRows;
  if (GLFeatures<>nil) and (GLFeatures.MaxFragmentUniformComponents>=2048) then
    Result:=LocalShadowBikeLimit*LocalShadowStride+PersonShadowLimit*PersonShadowStride+MaxBeamWalls*2;
end;

function LocalShadowDefines(Rows:Integer):String;
begin
  Result:='#define FX_SHADOW_ROWS '+IntToStr(Rows)+#10+
    '#define FX_BIKE_ROWS '+IntToStr(LocalShadowStride)+#10+
    '#define FX_MAX_WALLS '+IntToStr(MaxBeamWalls)+#10+
    '#define FX_PERSON_ROWS '+IntToStr(PersonShadowStride)+#10+
    '#define FX_MAX_PEOPLE '+IntToStr(PersonShadowLimit)+#10;
end;

constructor TLocalLightShadows.Create(Shader:TComposedShaderNode;Rows:Integer);
begin
  inherited Create;
  SetLength(FData,Rows);
  FControl:=TSFVec4f.Create(Shader,True,'fx_shadow',TVector4.Zero);
  FProjection:=TSFMatrix4f.Create(Shader,True,'fx_shadow_projection',TMatrix4.Identity);
  FPose:=TMFVec4f.Create(Shader,True,'fx_shadow_pose',FData);
  Shader.AddCustomField(FControl);
  Shader.AddCustomField(FProjection);
  Shader.AddCustomField(FPose);
end;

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

function TLocalLightShadows.Reached(const P:TVector3;PersonWidth:Single):Boolean;
var I:Integer;Q,D:TVector3;Along,Width:Single;
begin
  for I:=0 to FPoints-1 do
    with FPoint[I] do
      if (Vector3(X,Y,Z)-P).LengthSqr<Sqr(System.Abs(W)+1.4) then Exit(True);
  for I:=0 to FSpots-1 do begin
    Q:=P-FSpot[I].Origin;
    D:=FSpot[I].Direction;
    Along:=TVector3.DotProduct(Q,D);
    if PersonWidth>0 then begin
      { fx_headlight uses a Gaussian with a 0.003 visibility threshold.
        Outside 1.75 widths even full power cannot reach this person. }
      if (Along+PersonWidth<0.35) or (Along>37+PersonWidth) then Continue;
      Width:=0.28+(Along+PersonWidth)*FSpread[I];
      if Abs(Q.X*D.Z-Q.Z*D.X)<=PersonWidth+1.75*Width then Exit(True);
      Continue;
    end;
    { The rider behind the handlebars cannot block their own lamp. }
    if (Along>0) and (Along<38.4) and
      (Q.LengthSqr-Sqr(Along)<Sqr(1.7+0.46*Along)) then Exit(True);
  end;
  Result:=False;
end;

procedure TLocalLightShadows.Consider(Bike:TBikeInstance);
var I:Integer;Center:TVector3;D:Single;
begin
  if not FEnabled or (Bike=nil) or (Bike.Group=nil) or not Bike.Group.ExistsInRoot or
     not Bike.Group.Visible or not Bike.Group.HasWorldTransform then Exit;
  Center:=Bike.Group.WorldTranslation+Vector3(0,0.82,0);
  D:=FView.MultPoint(Center).LengthSqr;
  if (D>Sqr(48.0)) or ((FCount=Length(FBikes)) and (D>=FDistance[High(FDistance)])) or
     not Reached(Center) then Exit;
  for I:=0 to FCount-1 do if FBikes[I]=Bike then Exit;
  I:=Min(FCount,High(FBikes));
  while (I>0) and (D<FDistance[I-1]) do begin
    FBikes[I]:=FBikes[I-1];FDistance[I]:=FDistance[I-1];Dec(I);
  end;
  FBikes[I]:=Bike;FDistance[I]:=D;
  if FCount<Length(FBikes) then Inc(FCount);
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
  ReadShadowPose(Bike,Bike.ReadRider,Pose);
  Result:=(Pose.Count+Pose.WheelCount)>0;
  if not Result then Exit;
  Base:=Index*LocalShadowStride;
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

procedure TLocalLightShadows.ConsiderPerson(const Model:TMatrix4;const Pose:TPersonShadowPose);
var I:Integer;Center:TVector3;D:Single;
begin
  if not FWorld or (Pose.Scale<=0) then Exit;
  Center:=Model.MultPoint(Pose.Center);
  D:=FView.MultPoint(Center).LengthSqr;
  if (D>Sqr(48.0)) or ((FPersonCount=Length(FPeople)) and
    (D>=FPeople[High(FPeople)].Distance)) or
    not Reached(Center,Pose.HalfWidth*Model.MultDirection(Vector3(0,1,0)).Length) then Exit;
  I:=Min(FPersonCount,High(FPeople));
  while (I>0) and (D<FPeople[I-1].Distance) do begin
    FPeople[I]:=FPeople[I-1];Dec(I);
  end;
  FPeople[I].Distance:=D;
  FPeople[I].Model:=Model;
  FPeople[I].Pose:=Pose;
  if FPersonCount<Length(FPeople) then Inc(FPersonCount);
end;

procedure TLocalLightShadows.PackPerson(Index,Base:Integer);
const
  { Radius from joint to next joint. Zero terminates a chain. }
  JointRadius:array[1..PersonShadowJoints] of Single=(0.152,0.10,0,
    0.057,0.046,0,0.092,0.067,0.056,0,0.057,0.046,0,0.092,0.067,0.056,0);
var I,J:Integer;M:TMatrix4;C:TVector3;Size:Single;
  V:array[1..PersonShadowJoints] of TVector3;
begin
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
var I,N,Used,People,WallN:Integer;Control:TVector4;A,B:TVector3;
begin
  N:=0;
  for I:=0 to FCount-1 do begin
    if PackBike(FBikes[I],N) then Inc(N);
    FBikes[I]:=nil;
  end;
  FCount:=0;
  { Reuse the free part of the existing fragment uniform array on ES. }
  Used:=N*LocalShadowStride;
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

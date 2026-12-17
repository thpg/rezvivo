unit GameDistantPeople;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,CastleVectors,CastleScene,CastleViewport,X3DNodes,
  RiderTripo,GameAmbientPeopleProfile,CharacterCheer,RiderHeadAppearance;

const
  FarPersonCapacity=32;
  FarPartCount=14;
  FarVertexCount=FarPartCount*8;

type
  TFarMotion=(fmStand,fmWalk,fmRun,fmWaveLeft,fmWaveRight,fmClap,fmDance,
    fmSquat,fmSeat,fmSeatedWaveLeft,fmSeatedWaveRight,fmSeatedClap);
  TFarPose=array[0..FarVertexCount-1] of TVector3;
  TFarGarments=set of (fgTrousers,fgLongSleeve,fgSleeveless,fgCap);
  TFarState=record
    Origin:TVector3;
    Yaw,Scale,Width:Single;
    Pose:Integer;
    Garments:TFarGarments;
    Colors:array[TClothSlot] of TVector3;
  end;

  { One opaque shape for the whole population. The local vertices of each
    key pose are shared by all profiles. The camera only chooses detail. }
  TDistantPeople=class(TCastleScene)
  private
    FCoord:TCoordinateNode;
    FColor:TColorNode;
    FMesh:TIndexedTriangleSetNode;
    FPrevious:array[0..FarPersonCapacity-1] of TFarState;
    FPoints,FColors:array[0..FarPersonCapacity*FarVertexCount-1] of TVector3;
    FIndex:array[0..FarPersonCapacity*FarPartCount*36-1] of LongInt;
    FCount,FUsed:Integer;
    FMove,FRecolor:Boolean;
    FEye,FForward:TVector3;
    FFocal:Single;
    procedure WriteBody(const Body:TFarState);
  public
    constructor Create(AOwner:TComponent);override;
    procedure BeginView(View:TCastleViewport);
    function SelectFar(const P:TVector3;BodyHeight:Single;Previous:Boolean):Boolean;
    procedure AddBody(const P:TVector3;Yaw,Phase,Speed:Single;const Cue:TCharacterCheer;const Profile:TAmbientProfile);
    procedure Publish;
    property CountVisible:Integer read FUsed;
  end;

implementation
uses Math;

const
  Keys=24;
  PartColor:array[0..FarPartCount-1]of TClothSlot=(
    csShorts,csJersey,csSkin,csHair,
    csShorts,csSkin,csBoots,csJersey,csSkin,
    csShorts,csSkin,csBoots,csJersey,csSkin);
  BoxFaces:array[0..35]of Integer=(0,1,5,0,5,4,1,2,6,1,6,5,
    2,3,7,2,7,6,3,0,4,3,4,7,0,2,1,0,3,2,4,5,6,4,6,7);
var
  Poses:array[0..Keys*(Ord(High(TFarMotion))+1)-1] of TFarPose;
  UseFar:Boolean;
  Initialized:Boolean;

procedure MakePose(out Pose:TFarPose;Motion:TFarMotion;Key:Integer);
var Side,Step,N:Integer;A,T,Bob,Stride,Bend,Lift,S:Single;
    Fold,Seat:Single;
    Hip,Knee,Foot,Arm,Elbow,Hand,Chest,Back:TVector3;
  procedure Segment(const P,Q:TVector3;Width,Depth:Single);
  var X,Z:TVector3;I:Integer;
  begin
    X:=Vector3(Width,0,0);
    Z:=Vector3(0,P.Z-Q.Z,Q.Y-P.Y).Normalize*Depth;
    I:=N*8;Inc(N);
    Pose[I]:=P-X-Z;Pose[I+1]:=P-X+Z;Pose[I+2]:=P+X+Z;Pose[I+3]:=P+X-Z;
    Pose[I+4]:=Q-X-Z;Pose[I+5]:=Q-X+Z;Pose[I+6]:=Q+X+Z;Pose[I+7]:=Q+X-Z;
  end;
begin
  N:=0;T:=Key*2*Pi/Keys;A:=Sin(T);Bob:=0;Stride:=0;Bend:=0;
  Fold:=0;Seat:=0;
  case Motion of
    fmWalk:begin Stride:=0.30;Bend:=0.11;Bob:=0.023*Sqr(A) end;
    fmRun:begin Stride:=0.43;Bend:=0.28;Bob:=0.065*Sqr(A) end;
    fmWaveLeft,fmWaveRight:Bob:=0.015*A;
    fmDance:Bob:=-0.04*Sqr(A);
    fmSquat:Fold:=Key/(Keys-1);
    fmSeat:begin Fold:=1;Seat:=Key/(Keys-1) end;
    fmSeatedWaveLeft,fmSeatedWaveRight,fmSeatedClap:begin Fold:=1;Seat:=1 end;
    else ;
  end;
  { Endpoint-inclusive keys for the two transfers of support. The same
    stored silhouette serves the whole crowd at 16-22 pixels/person. }
  Back:=Vector3(0,Bob-0.557*Fold-0.196*Seat,-0.224*Fold-0.154*Seat);
  Chest:=Back+Vector3(0,1.39-0.111*Fold+0.078*Seat,0.025+0.12*Stride+0.31*Fold-0.18*Seat);
  if Motion=fmDance then Chest.X:=0.105*A;
  Segment(Back+Vector3(0,0.81-0.047*Seat,0),Back+Vector3(0,1.02,0),0.157,0.113);
  Segment(Back+Vector3(0,1.00,0),Chest+Vector3(0,0.055,0),0.164,0.105);
  Segment(Chest+Vector3(0,0.035,0),Chest+Vector3(0,0.265,0.035),0.089,0.096);
  Segment(Chest+Vector3(0,0.215,0.005),Chest+Vector3(0,0.31,0.016),0.093,0.106);
  for Side:=0 to 1 do begin
    Step:=2*Side-1;S:=A*Step;Lift:=Max(0,Cos(T)*Step)*Bend;
    Hip:=Back+Vector3(0.09*Step,0.87,0);
    Knee:=Vector3((0.093+0.11*Fold-0.02*Seat)*Step,0.48+Lift*0.52+0.057*Fold-0.134*Seat,
      0.032+Stride*S*0.50+Lift*0.88+0.071*Fold-0.154*Seat);
    Foot:=Vector3((0.103+0.048*Fold)*Step,0.078+Lift,Stride*S+Seat*(0.14+0.065*Step));
    Segment(Hip,Knee,0.076,0.082);
    Segment(Knee,Foot,0.05,0.054);
    Segment(Foot+Vector3(0,-0.032,-0.064),Foot+Vector3(0,-0.032,0.147),0.054,0.046);
    Arm:=Chest+Vector3(0.175*Step,0,0);
    Elbow:=Arm+Vector3(0.047*Step,-0.285,-0.046-Stride*S*0.44);
    Hand:=Elbow+Vector3(-0.02*Step,-0.25+Bend*0.75,0.095+Bend-Stride*S*0.36);
    if Fold>0 then begin
      Elbow:=Elbow+(Knee+Vector3(0.02*Step,0.057,-0.094)-Elbow)*Fold;
      Hand:=Hand+(Knee+Vector3(-0.102*Step,-0.086,0.136)-Hand)*Fold;
    end;
    if ((Motion in [fmWaveLeft,fmSeatedWaveLeft]) and (Side=1)) or
       ((Motion in [fmWaveRight,fmSeatedWaveRight]) and (Side=0)) then begin
      Elbow:=Arm+Vector3(0.235*Step,-0.069+0.04*A,0.123);
      Hand:=Elbow+Vector3((0.139*A-0.058)*Step,0.26,0.085);
    end else if Motion in [fmClap,fmSeatedClap] then begin
      Elbow:=Arm+Vector3(0.07*Step,-0.207,0.135);
      Hand:=Chest+Vector3((0.10+0.065*A)*Step,-0.039,0.29);
    end else if Motion=fmDance then begin
      Elbow:=Arm+Vector3(0.122*Step,-0.21+0.073*S,0.096);
      Hand:=Elbow+Vector3(-0.089*Step,0.106+0.155*S,0.183);
    end;
    Segment(Arm,Elbow,0.05,0.054);
    Segment(Elbow,Hand,0.041,0.042);
  end;
end;

constructor TDistantPeople.Create(AOwner:TComponent);
var Root:TX3DRootNode;Shape:TShapeNode;Mat:TMaterialNode;I,K:Integer;M:TFarMotion;
begin
  inherited;
  if not Initialized then begin
    for M:=Low(M)to High(M)do for I:=0 to Keys-1 do
      MakePose(Poses[Ord(M)*Keys+I],M,I);
    Initialized:=True;
  end;
  Name:='DistantPeople';Collides:=False;Pickable:=False;
  Root:=TX3DRootNode.Create;Shape:=TShapeNode.Create;
  FCoord:=TCoordinateNode.Create;FColor:=TColorNode.Create;
  FMesh:=TIndexedTriangleSetNode.Create;
  for I:=0 to FarPersonCapacity*FarPartCount-1 do
    for K:=0 to High(BoxFaces) do FIndex[I*36+K]:=I*8+BoxFaces[K];
  FCoord.SetPoint(Poses[0]);
  for I:=0 to FarVertexCount-1 do FColors[I]:=Vector3(0.32,0.33,0.36);
  FColor.SetColor(Slice(FColors,FarVertexCount));
  FMesh.Coord:=FCoord;FMesh.Color:=FColor;FMesh.ColorPerVertex:=True;
  FMesh.Solid:=False;FMesh.SetIndex(Slice(FIndex,36*FarPartCount));
  Mat:=TMaterialNode.Create;Mat.DiffuseColor:=Vector3(1,1,1);
  Shape.Appearance:=TAppearanceNode.Create;Shape.Appearance.Material:=Mat;
  Shape.Geometry:=FMesh;Root.AddChildren(Shape);
  Load(Root,True);ProcessEvents:=True;Visible:=False;
end;

procedure TDistantPeople.BeginView(View:TCastleViewport);
var U:TVector3;
begin
  FCount:=0;FMove:=False;FRecolor:=False;FFocal:=0;
  if not UseFar or (View=nil) or (View.Camera=nil) then Exit;
  View.Camera.GetWorldView(FEye,FForward,U);
  FFocal:=0.5*View.RenderRect.Height*Abs(View.Camera.ProjectionMatrix.Data[1,1]);
end;

function TDistantPeople.SelectFar(const P:TVector3;BodyHeight:Single;Previous:Boolean):Boolean;
var D,Limit:Single;
begin
  if Previous then Limit:=22 else Limit:=16;
  D:=TVector3.DotProduct(P+Vector3(0,0.5*BodyHeight,0)-FEye,FForward);
  Result:=(FFocal>0) and (D>55) and (D*Limit>=BodyHeight*FFocal) and (FCount<FarPersonCapacity);
end;

procedure TDistantPeople.WriteBody(const Body:TFarState);
var J,K,I:Integer;V:TVector3;Sn,Cs:Single;C:TClothSlot;
begin
  I:=FCount;Inc(FCount);K:=I*FarVertexCount;
  if (I>=FUsed) or (Body.Garments<>FPrevious[I].Garments) or
     not CompareMem(@Body.Colors,@FPrevious[I].Colors,SizeOf(Body.Colors)) then begin
    FRecolor:=True;
    for J:=0 to FarVertexCount-1 do begin
      C:=PartColor[J div 8];
      case J div 8 of
        3:if fgCap in Body.Garments then C:=csJersey;
        4,9:if not (fgTrousers in Body.Garments) and (J mod 8>=4) then C:=csSkin;
        5,10:if fgTrousers in Body.Garments then C:=csShorts;
        7,12:if (fgSleeveless in Body.Garments) or
          (not (fgLongSleeve in Body.Garments) and (J mod 8>=4)) then C:=csSkin;
        8,13:if fgLongSleeve in Body.Garments then C:=csJersey;
      end;
      FColors[K+J]:=Body.Colors[C];
    end;
  end;
  if (I>=FUsed) or (FPrevious[I].Pose<>Body.Pose) or
    (FPrevious[I].Yaw<>Body.Yaw) or (FPrevious[I].Width<>Body.Width) or
    (FPrevious[I].Scale<>Body.Scale) or
    not TVector3.PerfectlyEquals(FPrevious[I].Origin,Body.Origin) then begin
    FMove:=True;SinCos(Body.Yaw,Sn,Cs);
    for J:=0 to FarVertexCount-1 do begin
      V:=Poses[Body.Pose,J];V.X:=V.X*Body.Width;
      FPoints[K+J]:=Body.Origin+Vector3(Cs*V.X+Sn*V.Z,V.Y,Cs*V.Z-Sn*V.X)*Body.Scale;
    end;
  end;
  FPrevious[I]:=Body;
end;

procedure TDistantPeople.AddBody(const P:TVector3;Yaw,Phase,Speed:Single;const Cue:TCharacterCheer;const Profile:TAmbientProfile);
var B:TFarState;Motion:TFarMotion;Key:Integer;Tempo:Single;Seated:Boolean;
begin
  if FCount>=FarPersonCapacity then Exit;
  Tempo:=Cue.Tempo;if Tempo<=0 then Tempo:=1;
  Seated:=Cue.Seat>0.95;
  if Abs(Speed)>2.3 then Motion:=fmRun
  else if Abs(Speed)>0.08 then Motion:=fmWalk
  else if Cue.Wave>0.25 then begin
    if Cue.Side>=0 then begin
      if Seated then Motion:=fmSeatedWaveLeft else Motion:=fmWaveLeft;
    end else if Seated then Motion:=fmSeatedWaveRight else Motion:=fmWaveRight;
    Phase:=Cue.ActionTime*1.36*Tempo;
  end else if Cue.Clap>0.25 then begin
    if Seated then Motion:=fmSeatedClap else Motion:=fmClap;
    Phase:=Cue.ActionTime*2.7*Tempo;
  end else if Cue.Dance>0.25 then begin
    Motion:=fmDance;Phase:=Cue.ActionTime*0.76*Tempo;
  end else if Cue.Seat>0.0 then Motion:=fmSeat
  else if Cue.Squat>0.0 then Motion:=fmSquat
  else begin Motion:=fmStand;Phase:=0 end;
  case Motion of
    fmSquat:Key:=Round(EnsureRange(Cue.Squat,0,1)*(Keys-1));
    fmSeat:Key:=Round(EnsureRange(Cue.Seat,0,1)*(Keys-1));
    else Key:=Round(Abs(Frac(Phase))*Keys) mod Keys;
  end;
  B.Origin:=P;B.Yaw:=Yaw;B.Pose:=Ord(Motion)*Keys+Key;
  B.Scale:=Profile.Body.HeightCm/170;
  B.Width:=EnsureRange(Sqrt(Max(0.1,Profile.Body.WeightKg/69))/B.Scale,0.8,1.32);
  B.Garments:=[];
  if (Profile.Outfit[1]='jeans') or (Profile.Outfit[1]='trousers') then Include(B.Garments,fgTrousers);
  if (Profile.Outfit[2]<>'') or (Profile.Outfit[0]='sweatshirt') then Include(B.Garments,fgLongSleeve)
  else if (Profile.Outfit[0]='tank_top') or (Profile.Outfit[0]='crop_top') then Include(B.Garments,fgSleeveless);
  if (Profile.Headwear<>rhwNone) or (Profile.Outfit[4]='beanie') then Include(B.Garments,fgCap);
  B.Colors:=Profile.Colors;
  WriteBody(B);
end;

procedure TDistantPeople.Publish;
begin
  Visible:=FCount>0;
  if Visible then begin
    if FMove or (FCount<>FUsed) then FCoord.SetPoint(Slice(FPoints,FCount*FarVertexCount));
    if FRecolor or (FCount<>FUsed) then FColor.SetColor(Slice(FColors,FCount*FarVertexCount));
    if FCount<>FUsed then FMesh.SetIndex(Slice(FIndex,FCount*FarPartCount*36));
  end;
  FUsed:=FCount;
end;

initialization
  UseFar:=GetEnvironmentVariable('REZVIVO_DISTANT_PEOPLE')<>'0';
end.

unit BikeParametric_Crankset;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, CastleUtils, CastleVectors, CastleURIUtils,
  X3DNodes,
  BikeParametric;

const
  { Half the distance between the outer pedal mounting faces, not BB shell width. }
  ROAD_QFACTOR_HALF = 74; { FC-R9200: 148 mm }
  MTB_QFACTOR_HALF = 86;  { FC-M8100: 172 mm }
  DEFAULT_PEDAL_CENTER_OFFSET = 52; { mm from crank mounting face to cleat centre }

type
  TCranksetComponent = class(TBikeComponent)
  private
    FCrankLength:       Single;
    FChainringRadius:   Single;
    FChainringTeeth:    Integer;
    FInnerChainringTeeth: Integer;
    FQFactorHalf:       Single;
    FPedalCenterOffset: Single;
    FCrankTexturePathR: string;
    FCrankTexturePathL: string;
    FUseModels: Boolean;
    FModelPathR, FModelPathL: string;
    FSingleChainring:Boolean;
    FChainline:Single;
  public
    constructor Create; override;
    class function ComponentName: string; override;
    procedure ApplyPreset(const APreset: string); override;
    procedure ComputeBones(Skel: TBikeSkeleton); override;
    procedure BuildGeometry(Ctx: TBikeBuildContext); override;
    function ChainringPitchRadius: Single; { mm, matches the displayed asset }
    function ChainringPlaneOffset: Single; { mm inward from the crank outer face }
    function PedalStanceHalf: Single; { mm from bicycle centre to cleat centre }
  published
    property SingleChainring:Boolean read FSingleChainring write FSingleChainring;
    property Chainline:Single read FChainline write FChainline; { mm from bicycle centre }
    property UseModels: Boolean read FUseModels write FUseModels;
    property ModelPathR: string read FModelPathR write FModelPathR;
    property ModelPathL: string read FModelPathL write FModelPathL;
    property CrankLength:       Single  read FCrankLength       write FCrankLength;
    property ChainringRadius:   Single  read FChainringRadius   write FChainringRadius;
    property ChainringTeeth:    Integer read FChainringTeeth    write FChainringTeeth;
    property InnerChainringTeeth: Integer read FInnerChainringTeeth write FInnerChainringTeeth;
    property QFactorHalf:       Single  read FQFactorHalf       write FQFactorHalf;
    property PedalCenterOffset: Single read FPedalCenterOffset write FPedalCenterOffset;
    property CrankTexturePathR: string  read FCrankTexturePathR write FCrankTexturePathR;
    property CrankTexturePathL: string  read FCrankTexturePathL write FCrankTexturePathL;
  end;

{ Shared thin sprocket with a solid rim and spider, emitted into Ctx's batch. }
procedure BuildBikeSprocket(Ctx:TBikeBuildContext;const Center:TVector3;
  PitchRadius:Single;Teeth,Spokes:Integer;DarkFinish:Boolean=False;HubRadius:Single=0.016);

implementation

uses
  DebugLog, BikeGfxUtil, BikeMeshDetail, BikeSurfaceMaterial,
  BikeFamilies, BikeParametric_Pedals;

const
  { Road defaults — единый источник для Create и fallback'ов ComputeBones. }
  DEF_CRANK_LENGTH     = 172.5;   { mm }
  DEF_CHAINRING_RADIUS = 100;     { mm }
  DEF_CHAINRING_TEETH  = 50;
  MODEL_REFERENCE_CRANK = 172.5;
  MODEL_CHAINRING_PITCH = 100.422792;
  MODEL_CHAINRING_OFFSET = -11.354839;
  { Photographed black finish: retain scene lighting without overexposing
    the highlights already present in the image. }
  CRANK_PHOTO_DIFFUSE: TVector3 = (X: 0.6; Y: 0.6; Z: 0.6);

constructor TCranksetComponent.Create;
begin
  inherited Create;
  FCrankLength       := DEF_CRANK_LENGTH;
  FChainringRadius   := DEF_CHAINRING_RADIUS;
  FChainringTeeth    := DEF_CHAINRING_TEETH;
  FInnerChainringTeeth := 34;
  FQFactorHalf       := ROAD_QFACTOR_HALF;
  FPedalCenterOffset := DEFAULT_PEDAL_CENTER_OFFSET;
  FCrankTexturePathR := 'Crank-Shimano-FC-R9200-R.png';
  FCrankTexturePathL := 'Crank-Shimano-FC-R9200-L.png';
  FUseModels := True;
  FModelPathR := 'bike/cranks/crank_r.glb';
  FModelPathL := 'bike/cranks/crank_l.glb';
  FChainline:=44;
end;

class function TCranksetComponent.ComponentName: string; begin Result := 'Crankset'; end;

procedure TCranksetComponent.ApplyPreset(const APreset: string);
begin
  FSingleChainring:=SameText(APreset,'mtb')or SameText(APreset,'fixed');
  FChainline:=44;
  FCrankLength:=DEF_CRANK_LENGTH;FChainringTeeth:=DEF_CHAINRING_TEETH;
  FInnerChainringTeeth:=34;
  FChainringRadius:=DEF_CHAINRING_RADIUS;FQFactorHalf:=ROAD_QFACTOR_HALF;
  if SameText(APreset, 'mtb') then begin
    FCrankLength      := 170;
    FChainringRadius  := 65;
    FChainringTeeth   := 32;
    FQFactorHalf      := MTB_QFACTOR_HALF;
    FChainline        := 52;
  end;
  if FSingleChainring then FChainringRadius:=12.7/(2*Sin(Pi/FChainringTeeth));
end;

{ ResolveTexURL now lives in the shared BikeGfxUtil unit (tag-parameterized). }

procedure TCranksetComponent.ComputeBones(Skel: TBikeSkeleton);
var M, BBX, BBY, CL, QZ: Single;
begin
  M := Skel.MM;

  if CrankLength < 100 then CrankLength := DEF_CRANK_LENGTH;
  if ChainringRadius < 20 then ChainringRadius := DEF_CHAINRING_RADIUS;
  if ChainringTeeth < 10 then ChainringTeeth := DEF_CHAINRING_TEETH;
  if IsNan(QFactorHalf) or IsInfinite(QFactorHalf) or (QFactorHalf < 20) then
    QFactorHalf := ROAD_QFACTOR_HALF;
  if IsNan(PedalCenterOffset) or IsInfinite(PedalCenterOffset) or (PedalCenterOffset < 20) then
    PedalCenterOffset := DEFAULT_PEDAL_CENTER_OFFSET;

  BBX := Skel['bb'].X; BBY := Skel['bb'].Y;
  CL := CrankLength*M; QZ := QFactorHalf*M;
  Skel.AddBone('crank_right', Vector3(BBX+Cos(-Pi/4)*CL, BBY+Sin(-Pi/4)*CL, QZ));
  Skel.AddBone('crank_left', Vector3(BBX+Cos(-Pi/4+Pi)*CL, BBY+Sin(-Pi/4+Pi)*CL, -QZ));
  Skel.AddBone('crank_spindle_r', Vector3(BBX, BBY, QZ));
  Skel.AddBone('crank_spindle_l', Vector3(BBX, BBY, -QZ));
end;

function TCranksetComponent.PedalStanceHalf: Single;
begin
  Result := QFactorHalf + PedalCenterOffset;
end;

function TCranksetComponent.ChainringPitchRadius: Single;
begin
  if SingleChainring then Exit(12.7/(2*Sin(Pi/Max(10,ChainringTeeth))));
  if UseModels and (ResolveModelURL(ModelPathR) <> '') then
    Result := CrankLength * MODEL_CHAINRING_PITCH / MODEL_REFERENCE_CRANK
  else if ResolveTexURL(CrankTexturePathR, '[Crankset] ') <> '' then
    Result := CrankLength * (103 / Sqrt(2*Sqr(126)))
  else Result := 12.7/(2*Sin(Pi/Max(10,ChainringTeeth)));
end;

function TCranksetComponent.ChainringPlaneOffset: Single;
begin
  if SingleChainring then Exit(EnsureRange(Chainline,35,60)-QFactorHalf);
  if UseModels and (ResolveModelURL(ModelPathR) <> '') then
    Result := CrankLength * MODEL_CHAINRING_OFFSET / MODEL_REFERENCE_CRANK
  else if ResolveTexURL(CrankTexturePathR, '[Crankset] ') <> '' then Result:=0
  else Result:=EnsureRange(Chainline,35,60)-QFactorHalf;
end;

procedure BuildBikeSprocket(Ctx:TBikeBuildContext;const Center:TVector3;
  PitchRadius:Single;Teeth,Spokes:Integer;DarkFinish:Boolean;HubRadius:Single);
var Coord:TCoordinateNode;IFS:TIndexedFaceSetNode;I,J,Side,N:Integer;
    A,R,InnerR,Z:Single;P,Q,Metal:TVector3;SavedFinish:TBikeSurfaceFinish;
  procedure Face(A,B,C,D:Integer);
  begin
    IFS.FdCoordIndex.Items.Add(A);IFS.FdCoordIndex.Items.Add(B);
    IFS.FdCoordIndex.Items.Add(C);IFS.FdCoordIndex.Items.Add(D);
    IFS.FdCoordIndex.Items.Add(-1);
  end;
begin
  SavedFinish:=Ctx.Finish;
  if DarkFinish then Ctx.Finish:=bsfPlain;
  Teeth:=EnsureRange(Teeth,8,64);
  N:=Teeth*4;if Ctx.DetailLevel<2 then N:=Max(24,Teeth);
  InnerR:=Max(0.012,PitchRadius-0.009);
  Coord:=TCoordinateNode.Create;IFS:=TIndexedFaceSetNode.Create;IFS.Coord:=Coord;
  IFS.Solid:=True;IFS.CreaseAngle:=0.5;
  for Side:=0 to 1 do begin
    Z:=Center.Z+(1-2*Side)*0.0015;
    for I:=0 to N-1 do begin
      A:=2*Pi*I/N;R:=PitchRadius;
      if Ctx.DetailLevel>=2 then
        if(I mod 4=1)or(I mod 4=2)then R:=R+0.002 else R:=R-0.002;
      Coord.FdPoint.Items.Add(Vector3(Center.X+Cos(A)*R,Center.Y+Sin(A)*R,Z));
      Coord.FdPoint.Items.Add(Vector3(Center.X+Cos(A)*InnerR,Center.Y+Sin(A)*InnerR,Z));
    end;
  end;
  for I:=0 to N-1 do begin
    J:=(I+1)mod N;
    Face(2*I,2*J,2*J+1,2*I+1);
    Face(2*N+2*I+1,2*N+2*J+1,2*N+2*J,2*N+2*I);
    Face(2*I,2*N+2*I,2*N+2*J,2*J);
    Face(2*I+1,2*J+1,2*N+2*J+1,2*N+2*I+1);
  end;
  if DarkFinish then Metal:=Vector3(0.055,0.060,0.065)
  else if Ctx.Finish=bsfChrome then Metal:=Ctx.Colors.Chrome
  else Metal:=Vector3(0.25,0.27,0.29);
  Ctx.EmitBatched(IFS,Coord,Metal,Ctx.Colors.ChromeSpec,
    0.65,0.5,TMatrix4.Identity);
  for I:=0 to Spokes-1 do begin
    A:=2*Pi*I/Spokes;
    P:=Center+Vector3(Cos(A)*HubRadius*0.7,Sin(A)*HubRadius*0.7,0);
    Q:=Center+Vector3(Cos(A)*(InnerR+0.004),Sin(A)*(InnerR+0.004),0);
    BikeDetailTube(Ctx,[P,Q],[Vector2(0.0015,Min(0.006,PitchRadius*0.10))],
      Vector3(0,0,1),Metal,Ctx.Colors.ChromeSpec,0.65,6);
  end;
  Ctx.Add(Ctx.MakeCylinder(Center-Vector3(0,0,0.003),Center+Vector3(0,0,0.003),
    HubRadius,Metal,Ctx.Colors.ChromeSpec,0.65));
  Ctx.Finish:=SavedFinish;
end;

type
  TCrankModelPlacer = class
    Scale, Z: Single;
    Visited: TList;
    NamePrefix: string;
    procedure Bake(Node: TX3DNode);
  end;

procedure TCrankModelPlacer.Bake(Node: TX3DNode);
var Coord: TCoordinateNode; I: Integer; P: TVector3;
begin
  if Visited.IndexOf(Node) >= 0 then Exit;
  Visited.Add(Node);
  if Node.X3DName <> '' then
    Node.X3DName := NamePrefix + IntToStr(Visited.Count);
  if not (Node is TCoordinateNode) then Exit;
  Coord := TCoordinateNode(Node);
  for I := 0 to Coord.FdPoint.Items.Count - 1 do
  begin
    P := Coord.FdPoint.Items[I] * Scale;
    P.Z := P.Z + Z;
    Coord.FdPoint.Items[I] := P;
  end;
end;

function BuildCrankModel(Parent: TTransformNode; const Path: string;
  Scale, Z: Single): Boolean;
var ModelRoot: TX3DRootNode; URL: string; Placer: TCrankModelPlacer;
begin
  Result := False;
  ModelRoot := LoadModelNode(Path, '[Crankset] ', 'crank model', URL);
  if ModelRoot = nil then Exit;
  Placer := TCrankModelPlacer.Create;
  Placer.Visited := TList.Create;
  try
    { Assets are pre-normalized to BB=(0,0,0), a 172.5 mm crank and the rest
      angle of each side, with an identity node hierarchy. Bake placement into
      the copied vertices so CPU transforms and GPU object-space spin agree.
      The cached source mesh stays unchanged; no vertex edits during a frame. }
    Placer.Scale := Scale; Placer.Z := Z;
    if Z >= 0 then Placer.NamePrefix := 'CrankR_' else Placer.NamePrefix := 'CrankL_';
    ModelRoot.EnumerateNodes(@Placer.Bake, False);
    Parent.AddChildren(ModelRoot);
    ModelRoot := nil;
    Result := True;
  finally
    Placer.Visited.Free;
    Placer.Free;
    ModelRoot.Free;
  end;
end;

procedure TCranksetComponent.BuildGeometry(Ctx: TBikeBuildContext);

  procedure BuildPedal(RotGroup: TTransformNode; const CrankEnd: TVector3;
    const RotName, BodyName: string; ZSign: Single);
  var PM, PCR, PB, PFoot: TTransformNode;
  begin
    PM := TTransformNode.Create; PM.Translation := CrankEnd;
    PCR := TTransformNode.Create; PCR.X3DName := RotName;
    PB := TTransformNode.Create; PB.X3DName := BodyName;
    { All pedal types share the existing animation nodes and cleat target.
      Shape/material batching is built once; preset already travels in JSON. }
    BuildBikePedal(Ctx,PB,BikePedalKindForPreset(TBikeBuilder(Builder).Preset),
      PedalCenterOffset,ZSign,ClassicStyle);
    { PFoot carries the rider's ankling pitch ON TOP of the route-driven level-
      keeping (PCR). With a Tripo rider, UpdateTripoRider sends FootPitch into this
      node each frame so the pedal platform follows the foot sole; with no rider it
      stays identity and the route keeps the pedal level. }
    PFoot := TTransformNode.Create;
    PFoot.X3DName := Copy(RotName, 1, Length(RotName) - 3) + 'Foot';   { 'PedalRightRot'->'PedalRightFoot' }
    PFoot.AddChildren(PB);
    PCR.AddChildren(PFoot); PM.AddChildren(PCR); RotGroup.AddChildren(PM);
  end;

  { Textured quad for crank arm (+ chainring on right side).
    TexW x TexH image, BB axis at pixel (AxisPX, AxisPY),
    pedal axle at pixel (PedalPX, PedalPY).
    Quad placed in XY plane at given Z inside RotGroup.
    XfM — запечённая матрица родительского трансформа (для батча;
    вне BeginAccum игнорируется). }
  function BuildCrankTexQuad(const TexPath: string;
    CrankLen, ZPos: Single;
    TexW, TexH, AxisPX, AxisPY, PedalPX, PedalPY: Integer;
    const XfM: TMatrix4): TTransformNode;
  var
    PixDist, Scl, MinX, MaxX, MinY, MaxY: Single;
    IFS: TIndexedFaceSetNode;
    Coord: TCoordinateNode;
    TC: TTextureCoordinateNode;
    ImgTex: TImageTextureNode;
    Mat: TMaterialNode;
    App: TAppearanceNode;
    Shape: TShapeNode;
  begin
    PixDist := Sqrt(Sqr(Single(PedalPX - AxisPX)) + Sqr(Single(PedalPY - AxisPY)));
    if PixDist < 1 then PixDist := 1;
    Scl := CrankLen / PixDist;

    { Image X -> 3D X,  Image Y (down) -> 3D -Y }
    MinX := -AxisPX * Scl;
    MaxX :=  (TexW - AxisPX) * Scl;
    MaxY :=  AxisPY * Scl;
    MinY := -(TexH - AxisPY) * Scl;

    Coord := TCoordinateNode.Create;
    Coord.FdPoint.Items.Add(Vector3(MinX, MinY, ZPos));  { 0 = BL }
    Coord.FdPoint.Items.Add(Vector3(MaxX, MinY, ZPos));  { 1 = BR }
    Coord.FdPoint.Items.Add(Vector3(MaxX, MaxY, ZPos));  { 2 = TR }
    Coord.FdPoint.Items.Add(Vector3(MinX, MaxY, ZPos));  { 3 = TL }

    TC := TTextureCoordinateNode.Create;
    TC.FdPoint.Items.Add(Vector2(0, 0));
    TC.FdPoint.Items.Add(Vector2(1, 0));
    TC.FdPoint.Items.Add(Vector2(1, 1));
    TC.FdPoint.Items.Add(Vector2(0, 1));

    IFS := TIndexedFaceSetNode.Create;
    IFS.Coord := Coord;
    IFS.TexCoord := TC;
    IFS.Solid := False;
    { одна сторона: Solid=False уже отключает backface culling, развёрнутая
      копия — мёртвый дубль геометрии }
    IFS.FdCoordIndex.Items.Add(0); IFS.FdCoordIndex.Items.Add(1);
    IFS.FdCoordIndex.Items.Add(2); IFS.FdCoordIndex.Items.Add(3);
    IFS.FdCoordIndex.Items.Add(-1);
    IFS.FdTexCoordIndex.Items.Add(0); IFS.FdTexCoordIndex.Items.Add(1);
    IFS.FdTexCoordIndex.Items.Add(2); IFS.FdTexCoordIndex.Items.Add(3);
    IFS.FdTexCoordIndex.Items.Add(-1);

    ImgTex := TImageTextureNode.Create;
    ImgTex.SetUrl([TexPath]);
    ImgTex.RepeatS := False;
    ImgTex.RepeatT := False;

    { Highlights are already in the photo. Additive white specular lighting
      washes the black crank faces grey, independently of the texture color. }
    if Ctx.AccumActive then
    begin
      { батч: текстурированный квад шатуна — в текстурный бакет (свой на
        каждую текстуру: R и L раздельно), XfM запечён в вершины }
      Ctx.EmitBatchedTex(IFS, Coord, TC, ImgTex,
        CRANK_PHOTO_DIFFUSE, Vector3(0, 0, 0), 0.0, 0.0, XfM);
      Exit(nil);
    end;

    Mat := TMaterialNode.Create;
    Mat.DiffuseColor := CRANK_PHOTO_DIFFUSE;
    Mat.SpecularColor := Vector3(0, 0, 0);
    Mat.Shininess := 0;

    App := TAppearanceNode.Create;
    App.Material := Mat;
    App.Texture := ImgTex;

    Shape := TShapeNode.Create;
    Shape.Geometry := IFS;
    Shape.Appearance := App;

    Result := TTransformNode.Create;
    Result.AddChildren(Shape);
  end;

  { Recessed heads share one batched metal finish. The backing hub
    or spider is visible through the hex socket. }
  procedure SocketHead(const Hub:TVector3;Side,Radius:Single);
  var Co:TCoordinateNode;F:TIndexedFaceSetNode;
      I,J,K,N:Integer;A,R,Z:Single;
  begin
    N:=6;if Ctx.DetailLevel>=3 then N:=12;
    Co:=TCoordinateNode.Create; F:=TIndexedFaceSetNode.Create;
    F.Coord:=Co;F.Solid:=True;F.CreaseAngle:=0.64;
    for K:=0 to 4 do
      for I:=0 to N-1 do begin
        A:=I*(2*Pi/N);
        if K=0 then begin Z:=-0.12;R:=1 end
        else if K=1 then begin Z:=0.12;R:=1 end
        else if K=2 then begin Z:=0.31;R:=0.83 end
        else begin
          R:=0.49;
          if (N=12)and Odd(I) then R:=R*0.8660254;
          if K=3 then Z:=0.31 else Z:=-0.09;
        end;
        Co.FdPoint.Items.Add(Hub+Vector3(R*Cos(A),R*Sin(A),Side*Z)*Radius);
      end;
    for K:=0 to 3 do
      for I:=0 to N-1 do begin
        J:=(I+1) mod N;
        if Side>0 then begin
          F.FdCoordIndex.Items.Add(K*N+I);F.FdCoordIndex.Items.Add(K*N+J);
          F.FdCoordIndex.Items.Add((K+1)*N+J);F.FdCoordIndex.Items.Add((K+1)*N+I);
        end else begin
          F.FdCoordIndex.Items.Add(K*N+J);F.FdCoordIndex.Items.Add(K*N+I);
          F.FdCoordIndex.Items.Add((K+1)*N+I);F.FdCoordIndex.Items.Add((K+1)*N+J);
        end;
        F.FdCoordIndex.Items.Add(-1);
      end;
    Ctx.EmitBatched(F,Co,Ctx.Colors.Chrome,Ctx.Colors.ChromeSpec,0.65,0.64,TMatrix4.Identity);
  end;

var S: TBikeSkeleton; BB, RC, LC, Hub,Arm,Metal,Spec,Web: TVector3;
    QZ, CL, RingZ, A: Single; CrankGroup, RotGroup, LeftFlip: TTransformNode;
    DL,Side,K,InnerTeeth: Integer;
    UseTexR, UseTexL, ModelR, ModelL: Boolean;
    TexURLR, TexURLL: string;
begin
  S := Ctx.Skeleton; DL := Ctx.DetailLevel;
  BB := Ctx.O(S['bb']); QZ := QFactorHalf*S.MM;
  CL := CrankLength * S.MM;
  CrankGroup := TTransformNode.Create; CrankGroup.Translation := BB;
  RotGroup := TTransformNode.Create; RotGroup.X3DName := 'CranksRot';

  { Join the crank hubs through the unchanged BB shell. The imported models
    contain arms and rings but no axle; wider spacing exposes that gap. }
  Ctx.BeginAccum(RotGroup);
  Ctx.AddTo(RotGroup, Ctx.MakeCylinder(Vector3(0,0,-QZ+0.004),
    Vector3(0,0,QZ-0.004), 0.012, Ctx.Colors.Dark, Ctx.Colors.ChromeSpec, 0.8));
  Ctx.EndAccum;

  ModelR := False; ModelL := False;
  if UseModels and not SingleChainring then
  begin
    ModelR := BuildCrankModel(RotGroup, ModelPathR, CrankLength/MODEL_REFERENCE_CRANK, QZ);
    ModelL := BuildCrankModel(RotGroup, ModelPathL, CrankLength/MODEL_REFERENCE_CRANK, -QZ);
  end;
  TexURLR := ResolveTexURL(CrankTexturePathR, '[Crankset] ');
  TexURLL := ResolveTexURL(CrankTexturePathL, '[Crankset] ');
  UseTexR := (not SingleChainring) and (not ModelR) and (TexURLR <> '');
  UseTexL := (not SingleChainring) and (not ModelL) and (TexURLL <> '');

  { Every side has a complete procedural fallback. A double chainset is not
    contingent on an optional imported model or photograph being present. }
  Metal:=Vector3(0.065,0.073,0.082);Spec:=Vector3(0.32,0.34,0.36);
  if ClassicStyle then begin
    Ctx.Finish:=bsfChrome;Metal:=Ctx.Colors.Chrome;Spec:=Ctx.Colors.ChromeSpec;
  end else Ctx.Finish:=bsfAnodized;
  Ctx.BeginAccum(RotGroup);
  if not ModelR and not UseTexR then begin
    RingZ:=(QFactorHalf+ChainringPlaneOffset)*S.MM;
    BuildBikeSprocket(Ctx,Vector3(0,0,RingZ),
      ChainringPitchRadius*S.MM,ChainringTeeth,5);
    if not SingleChainring then begin
      InnerTeeth:=EnsureRange(InnerChainringTeeth,24,Max(24,ChainringTeeth-4));
      BuildBikeSprocket(Ctx,Vector3(0,0,RingZ-0.007),
        12.7*S.MM/(2*Sin(Pi/InnerTeeth)),InnerTeeth,5);
    end;
    { Dished spider joins the ring plane to the outer crank, avoiding a
      floating chainring and leaving space for the chain on both sides. }
    for K:=0 to 4 do begin
      A:=2*Pi*K/5;
      Web:=Vector3(Cos(A)*ChainringPitchRadius*S.MM*0.56,
        Sin(A)*ChainringPitchRadius*S.MM*0.56,RingZ+0.002);
      BikeDetailTube(Ctx,[Vector3(0,0,QZ-0.006),Web],
        [Vector2(0.0035,0.011),Vector2(0.0025,0.006)],Vector3(0,0,1),Metal,Spec,0.6,6);
      if DL>=3 then SocketHead(Web+Vector3(0,0,0.0022),1,0.0048);
    end;
  end;
  for Side:=0 to 1 do begin
    if ((Side=0)and(ModelR or UseTexR))or((Side=1)and(ModelL or UseTexL))then Continue;
    Hub:=Vector3(0,0,QZ*(1-2*Side));
    if Side=0 then Arm:=S['crank_right']-S['bb']else Arm:=S['crank_left']-S['bb'];
    BikeDetailTube(Ctx,[Hub,Hub+(Arm-Hub)*0.20,Hub+(Arm-Hub)*0.72,Arm],
      [Vector2(0.007,0.016),Vector2(0.006,0.013),Vector2(0.005,0.010),Vector2(0.006,0.011)],
      Vector3(0,0,1),Metal,Spec,0.6,Min(10,Ctx.LOD_CylSlices));
    Ctx.Add(Ctx.MakeCylinder(Hub-Vector3(0,0,0.007),Hub+Vector3(0,0,0.007),
      0.018,Metal,Spec,0.6));
    Ctx.Add(Ctx.MakeCylinder(Arm-Vector3(0,0,0.006),Arm+Vector3(0,0,0.006),
      0.011,Metal,Spec,0.6));
    if DL>=2 then SocketHead(Hub+Vector3(0,0,0.007*(1-2*Side)),1-2*Side,0.0074);
  end;
  Ctx.EndAccum;

  Ctx.Finish:=bsfPlain;
  { ── Right side: chainring + crank arm ── }
  if UseTexR then
  begin
    Ctx.BeginAccum(RotGroup);
    Ctx.AddTo(RotGroup, BuildCrankTexQuad(TexURLR, CL, QZ,
      256, 256, 112, 112, 238, 238, TMatrix4.Identity));
    Ctx.EndAccum;
  end;
  RC := S['crank_right']-S['bb'];
  BuildPedal(RotGroup, RC, 'PedalRightRot', 'PedalRightBody', 1.0);

  { ── Left side: crank arm only, rotated 180° from right ── }
  if UseTexL then
  begin
    { батч: flip запечён в вершины через XfM — LeftFlip остаётся пустым
      обёрточным трансформом (не именован, кодом не используется) }
    Ctx.BeginAccum(RotGroup);
    LeftFlip := TTransformNode.Create;
    LeftFlip.Rotation := Vector4(0, 0, 1, Pi);
    Ctx.AddTo(LeftFlip, BuildCrankTexQuad(TexURLL, CL, -QZ,
      256, 256, 42, 40, 230, 228, RotationMatrixRad(Pi, 0, 0, 1)));
    RotGroup.AddChildren(LeftFlip);
    Ctx.EndAccum;
  end;
  LC := S['crank_left']-S['bb'];
  BuildPedal(RotGroup, LC, 'PedalLeftRot', 'PedalLeftBody', -1.0);

  CrankGroup.AddChildren(RotGroup); Ctx.Root.AddChildren(CrankGroup);
end;

end.

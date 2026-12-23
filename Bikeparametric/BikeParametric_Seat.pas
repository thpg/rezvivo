unit BikeParametric_Seat;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, CastleUtils, CastleVectors,
  X3DNodes, BikeParametric, BikeLog, BikeGfxUtil, BikeSeatSurface;

type
  TSeatComponent = class(TBikeComponent)
  private
    FSeatpostExtension: Single;
    FSaddleOffset:      Single;   { mm, + = вперёд вдоль +X рамы }
    FSaddleLength:      Single;
    FSaddleWidth:       Single;
    FSeatpostDia:       Single;
    { external saddle model (glb in data/), mounted on the seatpost }
    FUseModel:     Boolean;
    FModelURL:     string;
    FModelScale:   Single;
    FModelOffX, FModelOffY, FModelOffZ: Single;   { mm, fine offset from the rod anchor }
    FModelRotX, FModelRotY, FModelRotZ: Single;   { degrees, manual fine-tune }
    FModelHasPost: Boolean;                        { glb already contains the seatpost }
    FUseBoneAngle: Boolean;                        { align the rod to the seatpost via the bone's own angle }
    FRodBoneName:  string;                         { armature bone at the seatpost junction }
    FContactModelKey: string;
    FContactModelReady: Boolean;
    FModelRodPoint, FModelSeatPoint: TVector3;
    FModelRodAngle: Single;
    FModelSurface, FSurface: TSeatSurface;
    function TryLoadModel: TX3DRootNode;
    procedure BuildPost(Ctx:TBikeBuildContext);
    function ReadModelContact: Boolean;
    function ModelRotationZ(Skel: TBikeSkeleton; BoneAngZ: Single): Single;
  public
    property ContactSurface:TSeatSurface read FSurface;
    constructor Create; override;
    class function ComponentName: string; override;
    procedure ApplyPreset(const APreset: string); override;
    procedure ComputeBones(Skel: TBikeSkeleton); override;
    procedure BuildGeometry(Ctx: TBikeBuildContext); override;
  published
    property SeatpostExtension: Single read FSeatpostExtension write FSeatpostExtension;
    property SaddleOffset:      Single read FSaddleOffset      write FSaddleOffset;
    property SaddleLength:      Single read FSaddleLength      write FSaddleLength;
    property SaddleWidth:       Single read FSaddleWidth       write FSaddleWidth;
    property SeatpostDia:       Single read FSeatpostDia       write FSeatpostDia;
    { External saddle model (glb under data/). When UseModel is true and the model
      loads, its RodBone (default 'seat_rod') is anchored onto the bike's seatpost
      top. With UseBoneAngle, the rod's sagittal tilt is matched to the bike's
      seatpost using the bone's OWN angle as the reference, then ModelRot* fine-tune
      the rest. Falls back to the parametric saddle if the model is absent. }
    property UseModel:     Boolean read FUseModel     write FUseModel;
    property ModelURL:     string  read FModelURL     write FModelURL;
    property ModelScale:   Single  read FModelScale   write FModelScale;
    property ModelOffsetX: Single  read FModelOffX    write FModelOffX;
    property ModelOffsetY: Single  read FModelOffY    write FModelOffY;
    property ModelOffsetZ: Single  read FModelOffZ    write FModelOffZ;
    property ModelRotX:    Single  read FModelRotX    write FModelRotX;
    property ModelRotY:    Single  read FModelRotY    write FModelRotY;
    property ModelRotZ:    Single  read FModelRotZ    write FModelRotZ;
    property ModelHasPost: Boolean read FModelHasPost write FModelHasPost;
    property UseBoneAngle: Boolean read FUseBoneAngle write FUseBoneAngle;
    property RodBone:      string  read FRodBoneName  write FRodBoneName;
  end;

implementation

uses CastleScene, CastleTransform, CastleBoxes, BikeMeshDetail,
  BikeParametric_Frame, BikeSurfaceMaterial;

const
  { Road defaults — единый источник для Create и fallback'ов ComputeBones. }
  DEF_SEATPOST_EXTENSION = 150;   { mm }
  DEF_SADDLE_LENGTH      = 270;   { mm }
  DEF_SADDLE_WIDTH       = 140;   { mm }
  DEF_SEATPOST_DIA       = 24;    { mm }
  { parametric saddle body material (spec + shininess), repeated per part }
  SADDLE_BODY_SPEC: TVector3 = (X: 0.2; Y: 0.2; Z: 0.22);
  SADDLE_BODY_SHININESS = 0.45;

{ ResolveModelURL and RotateXYZ now live in the shared BikeGfxUtil unit. }

{ rotation about Z (radians) contained in an X3D axis-angle = twist about Z }
function ZTwist(const AxisAngle: TVector4): Single;
var s, c: Single;
begin
  s := Sin(AxisAngle.W / 2);
  c := Cos(AxisAngle.W / 2);
  Result := 2 * ArcTan2(AxisAngle.Z * s, c);
end;

constructor TSeatComponent.Create;
begin
  inherited Create;
  FSeatpostExtension := DEF_SEATPOST_EXTENSION;
  FSaddleOffset      := 0;
  FSaddleLength      := DEF_SADDLE_LENGTH;
  FSaddleWidth       := DEF_SADDLE_WIDTH;
  FSeatpostDia       := DEF_SEATPOST_DIA;
  { saddle model defaults }
  FUseModel     := True;
  FModelURL     := 'bike/seat.glb';
  FModelScale   := 1.0;
  FModelOffX := 0; FModelOffY := 0; FModelOffZ := 0;
  FModelRotX := 0; FModelRotY := 0; FModelRotZ := 0;
  FModelHasPost := False;        { glb is the saddle; the bike draws the seatpost }
  FUseBoneAngle := True;         { match the rod to the seatpost via its own angle }
  FRodBoneName  := 'seat_rod';
end;

class function TSeatComponent.ComponentName: string; begin Result := 'Seat'; end;

procedure TSeatComponent.ApplyPreset(const APreset: string);
begin
  if SameText(APreset, 'mtb') then begin
    FSeatpostExtension := 120;
    FSaddleLength      := 260;
    FSeatpostDia       := 31.6;
  end;
end;

procedure TSeatComponent.ComputeBones(Skel: TBikeSkeleton);
var SA, SPLen, T, W, X: Single; STTop, Clamp, Contact, P: TVector3; I,J:Integer; Source:TSeatSurface;
begin
  if SeatpostExtension < 10 then SeatpostExtension := DEF_SEATPOST_EXTENSION;
  if SeatpostDia < 10 then SeatpostDia := DEF_SEATPOST_DIA;
  if SaddleLength < 100 then SaddleLength := DEF_SADDLE_LENGTH;
  if SaddleWidth < 80 then SaddleWidth := DEF_SADDLE_WIDTH;

  SA := Skel.SeatAngleRad; SPLen := SeatpostExtension*Skel.MM;
  STTop := Skel['seat_tube_top'];
  Clamp := Vector3(STTop.X-Cos(SA)*SPLen, STTop.Y+Sin(SA)*SPLen, 0);
  Skel.AddBone('seatpost_clamp', Clamp);
  { Mounting point of the saddle rails, not the rider's sitting surface. }
  Skel.AddBone('seatpost_top', Vector3(Clamp.X + SaddleOffset*Skel.MM, Clamp.Y, Clamp.Z));
  Contact := Skel['seatpost_top'] + Vector3(0, 0.027, 0); { parametric top cushion }
  if FUseModel and ReadModelContact then
    Contact := Skel['seatpost_top']
      + Vector3(FModelOffX, FModelOffY, FModelOffZ) * Skel.MM
      + RotateXYZ(FModelSeatPoint - FModelRodPoint, FModelRotX, FModelRotY,
          ModelRotationZ(Skel, FModelRodAngle)) * FModelScale;
  Skel.AddBone('saddle_contact', Contact);
  for I:=0 to SeatSurfaceCount-1 do begin
    if FUseModel and FContactModelReady then begin
      P:=RotateXYZ(Vector3(FModelSurface[I].X,FModelSurface[I].Y,0)-FModelSeatPoint,
        FModelRotX,FModelRotY,ModelRotationZ(Skel,FModelRodAngle))*FModelScale;
      FSurface[I]:=Vector4(P.X,P.Y,FModelSurface[I].Z*FModelScale,FModelSurface[I].W*FModelScale);
    end else begin
      T:=I/(SeatSurfaceCount-1); W:=(0.5-0.36*T)*SaddleWidth*Skel.MM;
      FSurface[I]:=Vector4((T-0.5)*SaddleLength*Skel.MM,0,W,0.006);
    end;
  end;
  { Equidistant bike-space sections allow two uniform reads on the GPU,
    independent of the saddle's authored tilt and cushion curvature. }
  Source:=FSurface; J:=1;
  for I:=0 to SeatSurfaceCount-1 do begin
    X:=Source[0].X+(Source[SeatSurfaceCount-1].X-Source[0].X)*I/(SeatSurfaceCount-1);
    while (J<SeatSurfaceCount-1) and (Source[J].X<X) do Inc(J);
    T:=EnsureRange((X-Source[J-1].X)/Max(0.00001,Source[J].X-Source[J-1].X),0.0,1.0);
    FSurface[I]:=Source[J-1]*(1-T)+Source[J]*T;
    FSurface[I].X:=X;
  end;
end;

function TSeatComponent.ModelRotationZ(Skel: TBikeSkeleton; BoneAngZ: Single): Single;
var Dir: TVector3;
begin
  Result := FModelRotZ;
  if FUseBoneAngle then begin
    { Sliding the saddle on its rails must not change the post angle. }
    Dir := Skel['seatpost_clamp'] - Skel['seat_tube_top'];
    Result := Result + RadToDeg(ArcTan2(-Dir.X, Dir.Y) - BoneAngZ);
  end;
end;

function TSeatComponent.ReadModelContact: Boolean;
var Root: TX3DRootNode; Node: TTransformNode; Scene: TCastleScene;
    Hit: TRayCollision; Box: TBox3D; Key: string; I: Integer;
    Width, Top, X, Z, Y, EdgeY, HalfWidth: Single; Origin: TVector3; Found: Boolean; Section,J:Integer;
begin
  Key := ResolveModelURL(FModelURL) + '|' + FRodBoneName;
  if FContactModelReady and (Key = FContactModelKey) then Exit(True);
  FContactModelReady := False;
  Result := False;
  Root := TryLoadModel;
  if Root = nil then Exit;
  Scene:=TCastleScene.Create(nil);
  try
    Scene.PreciseCollisions:=True; Scene.Load(Root,False); Box:=Scene.BoundingBox;
    if Box.IsEmpty then Exit;
    FModelRodPoint := TVector3.Zero; FModelRodAngle := 0;
    Node := nil;
    if FRodBoneName <> '' then
      Node := Root.FindNode(TTransformNode, FRodBoneName, [fnNilOnMissing]) as TTransformNode;
    if Node <> nil then begin
      FModelRodPoint := Node.Translation;
      FModelRodAngle := ZTwist(Node.Rotation);
    end;
    Node := Root.FindNode(TTransformNode, 'saddle_contact', [fnNilOnMissing]) as TTransformNode;
    if Node <> nil then
      FModelSeatPoint := Node.Translation
    else begin
      { Older saddle assets only contain seat_rod. Measure the cushion once in
        model space. The centre may be a relief hole: probe both supporting
        sides too, then use their top surface at the centre of the saddle.
        This scene never renders and is freed before the bike build continues. }
        Width := (Box.Data[1].Z - Box.Data[0].Z) * 0.2;
        Found := False; Top := -Infinity;
        for I := -1 to 1 do begin
          Origin := Vector3(FModelRodPoint.X, Box.Data[1].Y + 0.01,
            FModelRodPoint.Z + I * Width);
          Hit := Scene.InternalRayCollision(Origin, Vector3(0, -1, 0));
          try
            if (Hit <> nil) and (Hit.Count > 0) and (Hit.First.Triangle <> nil) then begin
              Top := Max(Top, Hit.First.Point.Y); Found := True;
            end;
          finally Hit.Free; end;
        end;
        if not Found then Exit;
        FModelSeatPoint := Vector3(FModelRodPoint.X, Top, FModelRodPoint.Z);
    end;
    { Capture the actual curved cushion, including the raised rear lip.
      Contact sampling is build-time only, shared by all animation frames. }
      for Section:=0 to SeatSurfaceCount-1 do begin
        X:=Box.Data[0].X+(Box.Data[1].X-Box.Data[0].X)*(0.025+0.95*Section/(SeatSurfaceCount-1));
        Top:=-Infinity; EdgeY:=0; HalfWidth:=0;
        for J:=-12 to 12 do begin
          Z:=J/12*Max(Abs(Box.Data[0].Z),Abs(Box.Data[1].Z));
          Hit:=Scene.InternalRayCollision(Vector3(X,Box.Data[1].Y+0.01,Z),Vector3(0,-1,0));
          try
            if (Hit<>nil) and (Hit.Count>0) and (Hit.First.Triangle<>nil) then begin
              Y:=Hit.First.Point.Y;
              { Rails are well below the cushion. Ignore them. }
              if Y<FModelSeatPoint.Y-0.028 then Continue;
              Top:=Max(Top,Y);
              if Abs(Z)>=HalfWidth then begin HalfWidth:=Abs(Z); EdgeY:=Y end;
            end;
          finally Hit.Free end;
        end;
        if IsInfinite(Top) then begin Top:=FModelSeatPoint.Y; HalfWidth:=0.005; EdgeY:=Top end;
        FModelSurface[Section]:=Vector4(X,Top,Max(0.009,HalfWidth+0.002),Max(0,Top-EdgeY));
      end;
    FContactModelKey := Key; FContactModelReady := True; Result := True;
  finally Scene.Free; Root.Free; end;
end;

function TSeatComponent.TryLoadModel: TX3DRootNode;
var URL: string;
begin
  Result := LoadModelNode(FModelURL, '[Seat] ', 'saddle model', URL);
end;

{ The saddle moves along its rails. The collar and lamp remain on the
  actual post axis, even at the ends of the adjustment range. All the
  hardware shares the existing seatpost batch and crease angle. }
procedure TSeatComponent.BuildPost(Ctx:TBikeBuildContext);
var S:TBikeSkeleton;Frame:TFrameComponent;Base,Tip,Up,Side,Back,Pin,Color,Spec:TVector3;
    R,Outer,Shine,LengthM,Offset:Single;Slices,I:Integer;Previous:TBikeSurfaceFinish;
  function RoundSection(Size:Single):TVector2;
  begin Result:=Vector2(Size,Size) end;
  procedure ClampBolt(const Center:TVector3;HalfWidth:Single);
  var P:TVector3;
  begin
    BikeDetailTube(Ctx,[Center-Side*HalfWidth,Center+Side*HalfWidth],
      [RoundSection(0.00235)],Up,Color,Spec,Shine,8);
    P:=Center+Side*(HalfWidth-0.0004);
    BikeDetailTube(Ctx,[P,P+Side*0.00185],[RoundSection(0.00365)],Up,Color,Spec,Shine,6);
  end;
begin
  S:=Ctx.Skeleton;Base:=Ctx.O(S['seat_tube_top']);
  if S.HasBone('seatpost_clamp') then Tip:=Ctx.O(S['seatpost_clamp'])
  else Tip:=Ctx.O(S['seatpost_top']);
  Up:=Tip-Base;LengthM:=Up.Length;
  if LengthM<0.0001 then Exit;
  Up:=Up/LengthM;Side:=Vector3(0,0,1);Back:=TVector3.CrossProduct(Side,Up);
  R:=SeatpostDia*S.MM*0.5;
  Frame:=TFrameComponent(FindComponent(TFrameComponent));
  Outer:=R+0.0048;
  if Frame<>nil then Outer:=Max(R+0.0033,Frame.SeatTubeDia*S.MM*0.5+0.0021);
  Previous:=Ctx.Finish;
  if ClassicStyle then begin
    Ctx.Finish:=bsfChrome;Color:=Ctx.Colors.Chrome;Spec:=Ctx.Colors.ChromeSpec;Shine:=0.88;
  end else begin
    Ctx.Finish:=bsfAnodized;Color:=Vector3(0.043,0.045,0.051);
    Spec:=Vector3(0.18,0.19,0.20);Shine:=0.48;
  end;
  Ctx.BeginAccum(Ctx.Root);
  try
    Slices:=Min(20,Max(8,Ctx.LOD_CylSlices));
    BikeDetailTube(Ctx,[Base,Tip],[RoundSection(R)],Side,Color,Spec,Shine,Slices);
    if (Ctx.DetailLevel<1) or (LengthM<0.035) then Exit;
    BikeDetailTube(Ctx,[Base-Up*0.0105,Base-Up*0.0092,Base+Up*0.0016,Base+Up*0.0031],
      [RoundSection(Outer-0.001),RoundSection(Outer),RoundSection(Outer),
       RoundSection(Outer-0.0016)],Side,Color,Spec,Shine,Slices);
    if Ctx.DetailLevel<2 then Exit;
    Pin:=Base+Back*(Outer+0.0038)-Up*0.0039;
    for I:=0 to 1 do begin
      Offset:=(2*I-1)*0.0046;
      BikeDetailTube(Ctx,[Pin+Side*Offset-Back*0.0079,Pin+Side*Offset,
        Pin+Side*Offset+Back*0.0035,Pin+Side*Offset+Back*0.0048],
        [Vector2(0.004,0.0058),Vector2(0.0038,0.0055),Vector2(0.0034,0.0041),
         Vector2(0.0031,0.0018)],Side,Color,Spec,Shine,8);
    end;
    ClampBolt(Pin,0.0089);
    { The integrated saddle includes rail sections. Add the post head
      under those rails, independently of the saddle's fore/aft offset. }
    if FUseModel and SameText(ExtractFileName(FModelURL),'seat.glb') then begin
      BikeDetailTube(Ctx,[Tip-Up*0.018,Tip-Up*0.009,Tip+Up*0.0009],
        [RoundSection(R-0.00025),Vector2(0.0147,0.0192),Vector2(0.016,0.022)],
        Side,Color,Spec,Shine,12);
      ClampBolt(Tip-Up*0.006,0.0159);
    end;
  finally
    Ctx.EndAccum;Ctx.Finish:=Previous;
  end;
end;

procedure TSeatComponent.BuildGeometry(Ctx: TBikeBuildContext);
var S: TBikeSkeleton; M: Single; SP: TVector3;
    SL, SW, RailZ, RailFront, RailRear, RailClampF, RailClampR: Single;
    NoseW, RearW, MidOff: Single; DL: Integer;
    ModelRoot: TX3DRootNode;
    BoneNode: TTransformNode;
    BoneLocal: TVector3;
    BoneAngZ, TotRotZ: Single;
    RxNode, RyNode, RzNode, TPos: TTransformNode;
begin
  S := Ctx.Skeleton; M := S.MM; DL := Ctx.DetailLevel;

  if not (FUseModel and FModelHasPost) then BuildPost(Ctx);

  { -- external saddle model: anchor its seat_rod bone onto the seatpost top, and
       (UseBoneAngle) match the rod's sagittal tilt to the bike's seatpost using the
       bone's own angle as the reference -- }
  if FUseModel then begin
    ModelRoot := TryLoadModel;
    if ModelRoot <> nil then begin
      BoneLocal := TVector3.Zero; BoneAngZ := 0;
      if FRodBoneName <> '' then begin
        BoneNode := ModelRoot.FindNode(TTransformNode, FRodBoneName, [fnNilOnMissing]) as TTransformNode;
        if BoneNode <> nil then begin
          BoneLocal := BoneNode.Translation;
          if FUseBoneAngle then BoneAngZ := ZTwist(BoneNode.Rotation);  { bone's tilt about Z (rad) }
        end else
          StartupLog('[Seat] rod bone not found: ' + FRodBoneName);
      end;

      { auto Z so the rod's tilt = the bike's seatpost tilt; the bone's own angle is
        the reference, so a rod authored already-tilted is not double-counted. The
        seatpost direction makes angle atan2(-dx,dy) with vertical +Y. }
      TotRotZ := ModelRotationZ(S, BoneAngZ);

      { orient (X then Y then Z) via nested transforms }
      RxNode := TTransformNode.Create; RxNode.Rotation := Vector4(1, 0, 0, DegToRad(FModelRotX));
      RyNode := TTransformNode.Create; RyNode.Rotation := Vector4(0, 1, 0, DegToRad(FModelRotY));
      RzNode := TTransformNode.Create; RzNode.Rotation := Vector4(0, 0, 1, DegToRad(TotRotZ));
      RxNode.AddChildren(ModelRoot); RyNode.AddChildren(RxNode); RzNode.AddChildren(RyNode);

      { anchor: put the rod bone onto the bike's seatpost top; uniform scale; mm offset }
      TPos := TTransformNode.Create;
      TPos.Scale := Vector3(FModelScale, FModelScale, FModelScale);
      TPos.Translation := Ctx.O(S['seatpost_top'])
        + Vector3(FModelOffX * M, FModelOffY * M, FModelOffZ * M)
        - RotateXYZ(BoneLocal, FModelRotX, FModelRotY, TotRotZ) * FModelScale;
      TPos.AddChildren(RzNode);
      Ctx.Add(TPos);
      Exit;   { glb saddle used; skip the parametric saddle }
    end;
    { load failed -> fall through to the parametric saddle }
  end;

  { ---- parametric saddle (fallback / when UseModel is off) ----
    батч: вся параметрическая часть — 2-3 меша по материалам вместо
    ~15 Shape-нод (сюда попадаем только если внешней модели нет) }
  Ctx.BeginAccum(Ctx.Root);
  SP := Ctx.O(S['seatpost_top']); SL := SaddleLength*M; SW := SaddleWidth*M;
  RailZ := 0.022; RailFront := SL*0.42; RailRear := SL*0.38;
  RailClampF := 0.015; RailClampR := 0.015;
  NoseW := SW*0.20; RearW := SW*0.52; MidOff := SL*0.05;
  { Clamp — Med+ }
  if DL >= 1 then
    Ctx.Add(Ctx.MakeBox(SP+Vector3(0,0.005,0), 0.035, 0.014, 0.035, Ctx.Colors.Dark, Vector3(0.3,0.3,0.35), 0.7));
  { Rails — High+ }
  if DL >= 2 then begin
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(-RailClampR,0.003,RailZ), SP+Vector3(-RailRear,0.008,RailZ), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(-RailClampR,0.003,-RailZ), SP+Vector3(-RailRear,0.008,-RailZ), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(RailClampF,0.003,RailZ), SP+Vector3(RailFront,0.006,RailZ*0.4), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(RailClampF,0.003,-RailZ), SP+Vector3(RailFront,0.006,-RailZ*0.4), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(-RailClampR,0.003,RailZ), SP+Vector3(RailClampF,0.003,RailZ), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(-RailClampR,0.003,-RailZ), SP+Vector3(RailClampF,0.003,-RailZ), 0.003, Ctx.Colors.Chrome, Ctx.Colors.ChromeSpec, 1.0));
  end;
  { Base shell — Med+ }
  if DL >= 1 then
    Ctx.Add(Ctx.MakeBox(SP+Vector3(MidOff,0.010,0), SL*0.55, 0.004, SW*0.40, Ctx.Colors.Dark, Vector3(0.15,0.15,0.18), 0.4));
  { Main saddle body — always (simplified at Low to single box) }
  Ctx.Add(Ctx.MakeBox(SP+Vector3(-SL*0.12,0.016,0), SL*0.30, 0.014, RearW*2, Ctx.Colors.Seat, SADDLE_BODY_SPEC, SADDLE_BODY_SHININESS));
  if DL >= 1 then begin
    Ctx.Add(Ctx.MakeCylinder(SP+Vector3(-SL*0.27,0.016,-RearW), SP+Vector3(-SL*0.27,0.016,RearW), 0.007, Ctx.Colors.Seat, SADDLE_BODY_SPEC, SADDLE_BODY_SHININESS));
    Ctx.Add(Ctx.MakeBox(SP+Vector3(SL*0.10,0.015,0), SL*0.22, 0.013, SW*0.35, Ctx.Colors.Seat, SADDLE_BODY_SPEC, SADDLE_BODY_SHININESS));
    Ctx.Add(Ctx.MakeBox(SP+Vector3(SL*0.28,0.013,0), SL*0.18, 0.011, NoseW*2, Ctx.Colors.Seat, SADDLE_BODY_SPEC, SADDLE_BODY_SHININESS));
  end;
  if DL >= 2 then
    Ctx.Add(Ctx.MakeSphere(SP+Vector3(SL*0.38,0.012,0), 0.008, Ctx.Colors.Seat, SADDLE_BODY_SPEC, SADDLE_BODY_SHININESS));
  { Top cushion layers — High+ }
  if DL >= 2 then begin
    Ctx.Add(Ctx.MakeBox(SP+Vector3(-SL*0.10,0.024,0), SL*0.25, 0.006, RearW*1.85, Ctx.Colors.Seat, Vector3(0.25,0.25,0.27), 0.5));
    Ctx.Add(Ctx.MakeBox(SP+Vector3(SL*0.08,0.022,0), SL*0.18, 0.005, SW*0.30, Ctx.Colors.Seat, Vector3(0.25,0.25,0.27), 0.5));
  end;
  { Rear reflector mount — Ultra }
  if DL >= 3 then
    Ctx.Add(Ctx.MakeBox(SP+Vector3(-SL*0.30,0.012,0), 0.008, 0.012, 0.025, Ctx.Colors.Dark, Vector3(0.25,0.25,0.3), 0.6));
  Ctx.EndAccum;
end;

end.

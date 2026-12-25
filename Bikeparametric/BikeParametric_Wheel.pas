unit BikeParametric_Wheel;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, CastleUtils, CastleVectors, X3DNodes,
  BikeParametric;

type
  TRimBrakeLayout=record
    IsVBrake:Boolean;
    Axle,Radial,MountAxis,Mount:TVector3;
    Boss,Pivot,Pad,LeverTop:array[0..1]of TVector3;
  end;

  TWheelComponent = class(TBikeComponent)
  private
    FWheelRadius: Single;     { mm, outer radius (axle to ground contact) }
    FTireWidth: Single;       { mm, tire cross-section half-width (= torus MinorR) }
    FFrontRimHeight: Single;  { mm, rim depth (extends inward from tire bead) }
    FRearRimHeight: Single;   { mm, rim depth (extends inward from tire bead) }
    FSpokeCount: Integer;
    FHubWidth: Single;
    FDiscBrakes,FRimBrakes,FKnobbyTires,FVBrakes:Boolean;
    procedure BuildRimBrakes(Ctx:TBikeBuildContext);
  public
    constructor Create; override;
    class function ComponentName: string; override;
    procedure ApplyPreset(const APreset: string); override;
    procedure ComputeBones(Skel: TBikeSkeleton); override;
    procedure BuildGeometry(Ctx: TBikeBuildContext); override;
    function RimBrakeLayout(Skel:TBikeSkeleton;Front:Boolean;out G:TRimBrakeLayout):Boolean;
  published
    property DiscBrakes:Boolean read FDiscBrakes write FDiscBrakes;
    property RimBrakes:Boolean read FRimBrakes write FRimBrakes;
    property VBrakes:Boolean read FVBrakes write FVBrakes;
    property KnobbyTires:Boolean read FKnobbyTires write FKnobbyTires;
    property WheelRadius: Single read FWheelRadius write FWheelRadius;
    property TireWidth: Single read FTireWidth write FTireWidth;
    property FrontRimHeight: Single read FFrontRimHeight write FFrontRimHeight;
    property RearRimHeight: Single read FRearRimHeight write FRearRimHeight;
    property SpokeCount: Integer read FSpokeCount write FSpokeCount;
    property HubWidth: Single read FHubWidth write FHubWidth;
  end;

const
  { Road defaults — 700c with 28mm tire. Single source: Create seeds these,
    ComputeBones falls back to them on invalid input, and peer components
    (frame geometry, shadow/wheel-speed fallbacks) read them cross-unit. }
  DEF_WHEEL_RADIUS     = 339;   { mm, 700c }
  DEF_TIRE_WIDTH       = 14;    { mm }
  DEF_RIM_HEIGHT       = 50;    { mm }
  DEF_SPOKE_COUNT      = 16;
  DEF_HUB_WIDTH        = 60;    { mm }

implementation

uses BikeParametric_Frame, BikeParametric_Fork, BikeMeshDetail, BikeSurfaceMaterial, BikeFamilies, BikeSeatStay;

{ Geometry notes:
    WheelRadius = outer radius of the tire (axle to ground contact), in mm.
    TireWidth   = tire cross-section half-width (torus MinorR), in mm.
    Torus MajorR = WheelRadius - TireWidth, so the outer edge of the
    torus reaches exactly WheelRadius and the bottom touches the ground.

    Rim = aero profile: flat outer wall (tire bead) + half-torus inner.
    Axial half-width = 80% of TireWidth so rim never pokes out past tire. }

constructor TWheelComponent.Create;
begin
  inherited Create;
  FWheelRadius    := DEF_WHEEL_RADIUS;
  FTireWidth      := DEF_TIRE_WIDTH;
  FFrontRimHeight := DEF_RIM_HEIGHT;
  FRearRimHeight  := DEF_RIM_HEIGHT;
  FSpokeCount     := DEF_SPOKE_COUNT;
  FHubWidth       := DEF_HUB_WIDTH;
end;

class function TWheelComponent.ComponentName: string; begin Result := 'Wheels'; end;

procedure TWheelComponent.ApplyPreset(const APreset: string);
begin
  if SameText(APreset, 'gravel') then begin
    WheelRadius := 349;
    TireWidth   := 20;
  end else if SameText(APreset, 'mtb') then begin
    FDiscBrakes:=True;FKnobbyTires:=True;
    WheelRadius := 368;
    TireWidth   := 29;
    SpokeCount  := 32;
    HubWidth    := 60;
  end;
  { 'road' (or anything else) → use defaults from Create. }
end;

procedure TWheelComponent.ComputeBones(Skel: TBikeSkeleton);
var Frame:TFrameComponent;FrontHalf,RearHalf:Single;Axle,Disc,Dir:TVector3;
  I,J:Integer;Prefix,Suffix:string;R:Single;G:TRimBrakeLayout;
begin
  if WheelRadius    < 200 then WheelRadius    := DEF_WHEEL_RADIUS;
  if TireWidth      < 5   then TireWidth      := DEF_TIRE_WIDTH;
  if FrontRimHeight < 5   then FrontRimHeight := DEF_RIM_HEIGHT;
  if RearRimHeight  < 5   then RearRimHeight  := DEF_RIM_HEIGHT;
  if SpokeCount     < 4   then SpokeCount     := DEF_SPOKE_COUNT;
  if HubWidth       < 20  then HubWidth       := DEF_HUB_WIDTH;
  if RimBrakes then
    for I:=0 to 1 do begin
      if I=0 then Prefix:='front' else Prefix:='rear';
      if not RimBrakeLayout(Skel,I=0,G) then Continue;
      Skel.AddBone(Prefix+'_rim_mount',G.Mount);
      for J:=0 to 1 do begin
        if J=0 then Suffix:='_l' else Suffix:='_r';
        Skel.AddBone(Prefix+'_rim_boss'+Suffix,G.Boss[J]);
        Skel.AddBone(Prefix+'_rim_pivot'+Suffix,G.Pivot[J]);
        Skel.AddBone(Prefix+'_rim_pad'+Suffix,G.Pad[J]);
        Skel.AddBone(Prefix+'_rim_top'+Suffix,G.LeverTop[J]);
      end;
    end;
  if not DiscBrakes then Exit;
  FrontHalf:=0.055;RearHalf:=0.074;
  Frame:=TFrameComponent(FindComponent(TFrameComponent));
  if Frame<>nil then begin
    FrontHalf:=Frame.FrontDropoutSpacing*Skel.MM/2;
    RearHalf:=Frame.RearDropoutSpacing*Skel.MM/2;
  end;
  for I:=0 to 1 do begin
    if I=0 then begin Prefix:='front';R:=0.090;Dir:=Vector3(-0.707107,0.707107,0) end
    else begin Prefix:='rear';R:=0.080;Dir:=Vector3(0.8,0.6,0) end;
    Axle:=Skel[Prefix+'_axle'];Disc:=Axle;
    if I=0 then Disc.Z:=-FrontHalf+0.012 else Disc.Z:=-RearHalf+0.012;
    Skel.AddBone(Prefix+'_brake_disc',Disc);
    Skel.AddBone(Prefix+'_brake_caliper',Disc+Dir*(R-0.007));
    Skel.AddBone(Prefix+'_brake_hose_end',Disc+Dir*(R+0.005)+Vector3(0,0,-0.010));
  end;
end;

function TWheelComponent.RimBrakeLayout(Skel:TBikeSkeleton;Front:Boolean;
  out G:TRimBrakeLayout):Boolean;
var Frame:TFrameComponent;M,PadRadius,RimH,Lo,Hi,T,Dist,SurfaceOffset,
  TangentOffset,RadialDistance,Side,StayRadius:Single;
  I,J:Integer;Prefix,Suffix:string;Drop,Top,Up,P,Average:TVector3;
begin
  G:=Default(TRimBrakeLayout);Result:=RimBrakes;
  if not Result then Exit;
  M:=Skel.MM;G.IsVBrake:=VBrakes;
  Frame:=TFrameComponent(FindComponent(TFrameComponent));
  if Front then begin Prefix:='front';RimH:=FrontRimHeight*M end
  else begin Prefix:='rear';RimH:=RearRimHeight*M end;
  G.Axle:=Skel[Prefix+'_axle'];
  PadRadius:=(WheelRadius-TireWidth)*M-Min(0.008,RimH*0.5);
  Up:=Vector3(Skel.HTDirX,Skel.HTDirY,0).Normalize;
  if G.IsVBrake then begin
    SurfaceOffset:=0.020;
    for I:=0 to 1 do begin
      if I=0 then Suffix:='_l' else Suffix:='_r';
      Drop:=Skel[Prefix+'_dropout'+Suffix];
      if Front then begin
        Top:=Skel['fork_crown'+Suffix];Lo:=0;Hi:=1;
        { Solve against the SAME curved blade centreline used by the fork.
          A brake attached at axle.X/top-of-wheel.Y floats beside a raked fork. }
        for J:=0 to 23 do begin
          T:=(Lo+Hi)*0.5;P:=ForkBladePoint(Drop,Top,Up,T)-G.Axle;
          Dist:=Sqrt(Sqr(P.X)+Sqr(P.Y));
          if Dist<PadRadius-0.037 then Lo:=T else Hi:=T;
        end;
        T:=(Lo+Hi)*0.5;G.Boss[I]:=ForkBladePoint(Drop,Top,Up,T);
        SurfaceOffset:=0.015+0.010*T*(2-T)+0.007;
      end else begin
        Top:=Skel['seat_stay_jct'+Suffix];P:=Top-Drop;
        T:=EnsureRange((PadRadius-0.037)/Max(0.001,
          Sqrt(Sqr(P.X)+Sqr(P.Y))),0.05,0.96);
        StayRadius:=7*M;
        if Frame<>nil then StayRadius:=Frame.SeatstayDia*M*0.5;
        G.Boss[I]:=SeatStayPoint(SeatStayPath(Drop,Top,WheelRadius*M,TireWidth*M,StayRadius,M),T);
        SurfaceOffset:=StayRadius+7*M;
      end;
    end;
    G.Mount:=(G.Boss[0]+G.Boss[1])*0.5;
    G.Radial:=G.Mount-G.Axle;G.Radial.Z:=0;G.Radial:=G.Radial.Normalize;
    G.MountAxis:=Vector3(G.Radial.Y,-G.Radial.X,0);
    for I:=0 to 1 do begin
      Side:=1-2*I;
      G.Pivot[I]:=G.Boss[I]+G.MountAxis*SurfaceOffset;
      G.LeverTop[I]:=G.Pivot[I]+G.Radial*0.105+Vector3(0,0,Side*0.004);
    end;
  end else begin
    if Front then G.Mount:=Skel['head_tube_bottom']
    else G.Mount:=(Skel['ss_bridge_l']+Skel['ss_bridge_r'])*0.5;
    G.Radial:=G.Mount-G.Axle;G.Radial.Z:=0;G.Radial:=G.Radial.Normalize;
    G.MountAxis:=Vector3(G.Radial.Y,-G.Radial.X,0);
    if Front then SurfaceOffset:=0.024
    else if Frame<>nil then SurfaceOffset:=Frame.SeatstayDia*M*0.5+0.008
    else SurfaceOffset:=0.017;
    for I:=0 to 1 do begin
      G.Boss[I]:=G.Mount;
      G.Pivot[I]:=G.Mount+G.MountAxis*SurfaceOffset;
      if I=1 then G.Pivot[I]:=G.Pivot[I]+Vector3(0,0,-0.014);
      G.LeverTop[I]:=G.Pivot[I]+Vector3(0,0,(1-2*I)*0.032)+G.Radial*0.009;
    end;
  end;
  Average:=(G.Pivot[0]+G.Pivot[1])*0.5-G.Axle;
  TangentOffset:=TVector3.DotProduct(Average,G.MountAxis);
  RadialDistance:=Sqrt(Max(0.001,Sqr(PadRadius)-Sqr(TangentOffset)));
  P:=G.Axle+G.Radial*RadialDistance+G.MountAxis*TangentOffset;
  for I:=0 to 1 do begin
    G.Pad[I]:=P;G.Pad[I].Z:=(1-2*I)*(TireWidth*M*0.8+0.004);
  end;
end;

procedure TWheelComponent.BuildRimBrakes(Ctx:TBikeBuildContext);
var G:TRimBrakeLayout;I,J:Integer;Side,PadLength,TireSide,ArmSide,PadStation:Single;
  P,Q,R,ArmAtPad,AxisZ,Metal,Spec,Dark:TVector3;
begin
  AxisZ:=Vector3(0,0,1);Metal:=Vector3(0.32,0.34,0.36);
  Spec:=Vector3(0.45,0.45,0.45);Dark:=Vector3(0.045,0.048,0.052);
  for I:=0 to 1 do begin
    if not RimBrakeLayout(Ctx.Skeleton,I=0,G) then Continue;
    if I=0 then Ctx.BeginAccum(Ctx.SteerRoot) else Ctx.BeginAccum(Ctx.Root);
    G.Axle:=Ctx.O(G.Axle);G.Mount:=Ctx.O(G.Mount);
    for J:=0 to 1 do begin
      G.Boss[J]:=Ctx.O(G.Boss[J]);G.Pivot[J]:=Ctx.O(G.Pivot[J]);
      G.Pad[J]:=Ctx.O(G.Pad[J]);G.LeverTop[J]:=Ctx.O(G.LeverTop[J]);
    end;
    if G.IsVBrake then PadLength:=0.055 else PadLength:=0.042;
    TireSide:=TireWidth*Ctx.Skeleton.MM+0.010;
    for J:=0 to 1 do begin
      Side:=1-2*J;
      if G.IsVBrake then begin
        Ctx.Add(Ctx.MakeCylinder(G.Boss[J],G.Pivot[J]+G.MountAxis*0.004,
          0.0065,Metal,Spec,0.5));
        PadStation:=TVector3.DotProduct(G.Pad[J]-G.Pivot[J],G.Radial);
        ArmAtPad:=G.Pivot[J]+G.Radial*PadStation;
        BikeDetailTube(Ctx,[G.Pivot[J],ArmAtPad,G.LeverTop[J]],
          [Vector2(0.007,0.005),Vector2(0.008,0.0045),Vector2(0.005,0.004)],
          AxisZ,Metal,Spec,0.45,8);
        { A short stud joins each sliding pad holder to its lever. }
        Ctx.Add(Ctx.MakeCylinder(G.Pad[J],ArmAtPad,0.003,Metal,Spec,0.55));
      end else begin
        if J=0 then Ctx.Add(Ctx.MakeCylinder(G.Mount-G.MountAxis*0.005,
          G.Pivot[J]+G.MountAxis*0.008,0.006,Metal,Spec,0.55));
        ArmSide:=Side*Max(TireSide,0.030);
        ArmAtPad:=G.Pad[J];ArmAtPad.Z:=ArmSide;
        P:=G.Pivot[J];Q:=P+Vector3(0,0,ArmSide-P.Z)*0.75+G.Radial*0.004;
        R:=ArmAtPad+G.Radial*0.027;
        { Arched, flattened dual-pivot arms wrap around the tyre. }
        BikeDetailTube(Ctx,[P,Q,R,ArmAtPad],
          [Vector2(0.009,0.005),Vector2(0.009,0.0045),
           Vector2(0.007,0.0045),Vector2(0.006,0.004)],
          AxisZ,Metal,Spec,0.45,8);
        Ctx.Add(Ctx.MakeCylinder(G.Pad[J],ArmAtPad,0.003,Metal,Spec,0.5));
      end;
      BikeDetailBox(Ctx,G.Pad[J],G.MountAxis,G.Radial,AxisZ,
        Vector3(PadLength,0.011,0.008),Dark,Ctx.Colors.TireSpec,0.1);
      BikeDetailBox(Ctx,G.Pad[J]+AxisZ*(Side*0.005),G.MountAxis,G.Radial,AxisZ,
        Vector3(PadLength*0.9,0.013,0.002),Metal,Spec,0.4);
      if Ctx.DetailLevel>=1 then
        Ctx.Add(Ctx.MakeCylinder(G.Pivot[J]+G.MountAxis*0.005,
          G.Pivot[J]+G.MountAxis*0.008,0.0045,Dark,Spec,0.4));
    end;
    if G.IsVBrake then begin
      P:=G.LeverTop[0];Q:=G.LeverTop[1];
      Ctx.Add(Ctx.MakeCylinder(P,Q,0.001,Metal,Spec,0.3));
      { Curved cable noodle and rubber boot sit above the tyre, not in it. }
      BikeDetailTube(Ctx,[P-Vector3(0,0,0.012),P+Vector3(0,0,0.010),
        P+Vector3(0,0,0.017)+G.Radial*0.014,
        P+Vector3(0,0,0.017)+G.Radial*0.030],
        [Vector2(0.0025,0.0025)],G.MountAxis,Metal,Spec,0.4,6);
      Ctx.Add(Ctx.MakeCylinder(P-Vector3(0,0,0.013),P,
        0.004,Dark,Ctx.Colors.TireSpec,0.1));
    end else if not ClassicStyle then begin
      P:=G.LeverTop[1];Q:=P+G.Radial*0.020;
      Ctx.Add(Ctx.MakeCylinder(P,Q,0.004,Dark,Spec,0.3));
      Ctx.Add(Ctx.MakeCylinder(Q,Q+G.Radial*0.030,0.0015,Dark,Spec,0.2));
    end;
    Ctx.EndAccum;
  end;
end;

procedure WheelQuad(Mesh:TIndexedFaceSetNode;A,B,C,D:Integer);
begin
  Mesh.FdCoordIndex.Items.Add(A);Mesh.FdCoordIndex.Items.Add(B);
  Mesh.FdCoordIndex.Items.Add(C);Mesh.FdCoordIndex.Items.Add(D);Mesh.FdCoordIndex.Items.Add(-1);
end;

procedure MountainTread(Ctx:TBikeBuildContext;MajorR,HalfWidth:Single);
const CX:array[0..3]of Single=(-1,1,1,-1);
      CY:array[0..3]of Single=(-1,-1,1,1);
var Mesh:TIndexedFaceSetNode;Coord:TCoordinateNode;Rows,I,J,K,L,Base,Next:Integer;
  A,Phi,Height,LocalR,Step,Offset,HalfLength,HalfPhi,Taper,V,W:Single;
begin
  if Ctx.DetailLevel=0 then Exit;
  case Ctx.DetailLevel of 1:Rows:=36;2:Rows:=56;else Rows:=64 end;
  Height:=Min(0.0045,HalfWidth*0.16);Step:=2*Pi/Rows;
  Coord:=TCoordinateNode.Create;Mesh:=TIndexedFaceSetNode.Create;Mesh.Coord:=Coord;
  Mesh.Solid:=True;Mesh.CreaseAngle:=0.35;
  for L:=0 to 3 do begin
    case L of
      0:begin Phi:=-0.24;Offset:=0 end;
      1:begin Phi:=0.24;Offset:=0.5 end;
      2:begin Phi:=-0.91;Offset:=0.25 end;
      else begin Phi:=0.91;Offset:=0.75 end;
    end;
    HalfPhi:=0.22;HalfLength:=0.009/MajorR;
    if L>=2 then begin HalfPhi:=0.19;HalfLength:=0.011/MajorR end;
    for I:=0 to Rows-1 do begin
      if(Ctx.DetailLevel=1)and(L>=2)and(I mod 2=1)then Continue;
      A:=(I+Offset)*Step;Base:=Coord.FdPoint.Items.Count;
      for K:=0 to 1 do begin
        if K=0 then begin LocalR:=HalfWidth-Height-0.0004;Taper:=1 end
        else begin LocalR:=HalfWidth;Taper:=0.78 end;
        for J:=0 to 3 do begin
          V:=A+CX[J]*HalfLength*Taper;W:=Phi+CY[J]*HalfPhi*Taper;
          Coord.FdPoint.Items.Add(Vector3((MajorR+LocalR*Cos(W))*Cos(V),
            (MajorR+LocalR*Cos(W))*Sin(V),LocalR*Sin(W)));
        end;
      end;
      { Bottom is buried in the casing. No hidden bottom faces. }
      WheelQuad(Mesh,Base+4,Base+5,Base+6,Base+7);
      for J:=0 to 3 do begin Next:=(J+1)mod 4;WheelQuad(Mesh,Base+J,Base+Next,Base+Next+4,Base+J+4) end;
    end;
  end;
  Ctx.EmitBatched(Mesh,Coord,Ctx.Colors.Tire*1.12,Ctx.Colors.TireSpec,0.10,0.35,TMatrix4.Identity);
end;

procedure MountainDisc(Ctx:TBikeBuildContext;Radius,Z:Single);
var Mesh:TIndexedFaceSetNode;Coord:TCoordinateNode;Segments,I,J,K,B,N,Layer:Integer;
  A,R,InnerR,Edge:Single;Q,Radial,Silver:TVector3;
  SavedFinish:TBikeSurfaceFinish;
  function Vertex(Side,Band,Idx:Integer):Integer;
  begin Result:=Side*4*Segments+Band*Segments+(Idx mod Segments) end;
  function Filled(Band,Idx:Integer):Boolean;
  begin
    Result:=(Band<>1)or(Ctx.DetailLevel=0);
    if not Result then
      if Ctx.DetailLevel=1 then Result:=(Idx mod 4)<2
      else Result:=(Idx mod 8)in[0,1,7];
  end;
  procedure Annulus(R0,R1:Single);
  var K,C:Integer;P0,P1,Q0,Q1:TVector3;Base:Integer;AA,AB:Single;
  begin
    C:=Min(36,Segments);
    for K:=0 to C-1 do begin
      AA:=K*2*Pi/C;AB:=(K+1)*2*Pi/C;Base:=Coord.FdPoint.Items.Count;
      P0:=Vector3(Cos(AA)*R0,Sin(AA)*R0,Z-0.0009);P1:=Vector3(Cos(AA)*R1,Sin(AA)*R1,Z-0.0009);
      Q0:=Vector3(Cos(AB)*R0,Sin(AB)*R0,Z-0.0009);Q1:=Vector3(Cos(AB)*R1,Sin(AB)*R1,Z-0.0009);
      Coord.FdPoint.Items.Add(P0);Coord.FdPoint.Items.Add(P1);Coord.FdPoint.Items.Add(Q1);Coord.FdPoint.Items.Add(Q0);
      Coord.FdPoint.Items.Add(P0+Vector3(0,0,0.0018));Coord.FdPoint.Items.Add(P1+Vector3(0,0,0.0018));
      Coord.FdPoint.Items.Add(Q1+Vector3(0,0,0.0018));Coord.FdPoint.Items.Add(Q0+Vector3(0,0,0.0018));
      WheelQuad(Mesh,Base+3,Base+2,Base+1,Base);WheelQuad(Mesh,Base+4,Base+5,Base+6,Base+7);
      WheelQuad(Mesh,Base+1,Base+2,Base+6,Base+5);WheelQuad(Mesh,Base+3,Base,Base+4,Base+7);
    end;
  end;
  { A bowed, tapered web shares the rotor mesh and turns with the axle.
    Sink its ends into the hub and the inner annulus to avoid coplanar caps. }
  procedure Carrier(Angle:Single);
  var I,Side,Rows,J0:Integer;T,Rad,Dir,Width:Single;U,V:TVector3;
  begin
    Rows:=Min(5,1+Ctx.DetailLevel*2);
    for I:=0 to Rows do begin
      T:=I/Rows;
      Rad:=0.022+T*(InnerR-0.0208);
      Dir:=Angle+0.29*T*(1.9-0.9*T);
      Width:=0.00265+0.0029*Sqr(2*T-1)+0.0016*(1-T);
      U:=Vector3(Cos(Dir),Sin(Dir),0)*Rad;
      V:=Vector3(-Sin(Dir),Cos(Dir),0)*Width;
      J0:=Coord.FdPoint.Items.Count;
      for Side:=0 to 1 do begin
        U.Z:=Z+(2*Side-1)*0.00079;
        Coord.FdPoint.Items.Add(U-V);
        Coord.FdPoint.Items.Add(U+V);
      end;
      if I>0 then begin
        WheelQuad(Mesh,J0-4,J0-3,J0+1,J0);
        WheelQuad(Mesh,J0-2,J0+2,J0+3,J0-1);
        WheelQuad(Mesh,J0-4,J0,J0+2,J0-2);
        WheelQuad(Mesh,J0-3,J0-1,J0+3,J0+1);
      end;
    end;
  end;
begin
  SavedFinish:=Ctx.Finish;
  case Ctx.DetailLevel of 0:Segments:=24;1:Segments:=48;2:Segments:=96;else Segments:=144 end;
  Coord:=TCoordinateNode.Create;Mesh:=TIndexedFaceSetNode.Create;Mesh.Coord:=Coord;
  Mesh.Solid:=True;Mesh.CreaseAngle:=0.35;
  InnerR:=Radius-0.017;
  for Layer:=0 to 1 do for J:=0 to 3 do for I:=0 to Segments-1 do begin
    A:=2*Pi*I/Segments;
    { The short end walls round off the two shoulders of each vent. }
    Edge:=0.004;
    if Ctx.DetailLevel>=2 then
      case I mod 8 of 2,7:Edge:=0.00645;3,6:Edge:=0.00435 end;
    case J of 0:R:=InnerR;1:R:=InnerR+Edge;2:R:=Radius-Edge;else R:=Radius+0.0006*Sin(A*6) end;
    Coord.FdPoint.Items.Add(Vector3(Cos(A)*R,Sin(A)*R,Z+(2*Layer-1)*0.0009));
  end;
  for I:=0 to Segments-1 do for B:=0 to 2 do if Filled(B,I)then begin
    N:=(I+1)mod Segments;
    WheelQuad(Mesh,Vertex(0,B,I),Vertex(0,B,N),Vertex(0,B+1,N),Vertex(0,B+1,I));
    WheelQuad(Mesh,Vertex(1,B+1,I),Vertex(1,B+1,N),Vertex(1,B,N),Vertex(1,B,I));
    if(B=0)or not Filled(B-1,I)then
      WheelQuad(Mesh,Vertex(0,B,N),Vertex(0,B,I),Vertex(1,B,I),Vertex(1,B,N));
    if(B=2)or not Filled(B+1,I)then
      WheelQuad(Mesh,Vertex(0,B+1,I),Vertex(0,B+1,N),Vertex(1,B+1,N),Vertex(1,B+1,I));
    if not Filled(B,(I+Segments-1)mod Segments)then
      WheelQuad(Mesh,Vertex(0,B,I),Vertex(0,B+1,I),Vertex(1,B+1,I),Vertex(1,B,I));
    if not Filled(B,N)then
      WheelQuad(Mesh,Vertex(0,B+1,N),Vertex(0,B,N),Vertex(1,B,N),Vertex(1,B+1,N));
  end;
  Annulus(0.014,0.026);
  for K:=0 to 5 do Carrier(K*Pi/3);
  Silver:=Vector3(0.40,0.42,0.44);
  Ctx.Finish:=bsfBrushed;
  Ctx.EmitBatched(Mesh,Coord,Silver,Vector3(0.56,0.57,0.58),0.49,0.35,TMatrix4.Identity);
  Ctx.Finish:=SavedFinish;
  for K:=0 to 5 do begin
    A:=K*Pi/3;Radial:=Vector3(Cos(A),Sin(A),0);
    if Ctx.DetailLevel>=2 then begin
      Q:=Radial*0.022+Vector3(0,0,Z-0.002);
      Ctx.Add(Ctx.MakeCylinder(Q-Vector3(0,0,0.001),Q+Vector3(0,0,0.001),0.0028,
        Ctx.Colors.Dark,Ctx.Colors.ChromeSpec,0.5));
    end;
  end;
end;

procedure DiscCalipers(Ctx:TBikeBuildContext;SlidingFork,ExternalRearHose:Boolean);
var I,K,N,Sides:Integer;Prefix:string;Center,Disc,Radial,Tangent,Drop,Head,BB,EndHose,Up:TVector3;
    Parent:TTransformNode;H:array of TVector3;Dark,Spec,Tab,Axis,Cap:TVector3;

  function Mount(Index:Integer):TVector3;
  var A,B,D:TVector3;T,U,V,Height:Single;J:Integer;
  begin
    if I=1 then begin
      A:=Ctx.O(Ctx.Skeleton['cs_rear_r']);
      B:=Ctx.O(Ctx.Skeleton['cs_bb_r']);
      D:=B-A;
      Result:=A+D*((0.096-0.052*Index)/Max(0.12,D.Length));
      Exit;
    end;
    A:=Ctx.O(Ctx.Skeleton['front_dropout_r']);
    B:=Ctx.O(Ctx.Skeleton['fork_crown_r']);
    Height:=A.Y+0.096-0.052*Index;
    { Same axis as the slider above its axle lug, or the actual Bezier
      centre of a rigid blade. Do not mount to a fixed offset in space. }
    if SlidingFork then
      Result:=B+Up*((Height-B.Y)/Max(0.1,Up.Y))
    else begin
      U:=0;V:=1;
      for J:=1 to 17 do begin
        T:=(U+V)*0.5;
        Result:=ForkBladePoint(A,B,Up,T);
        if Result.Y<Height then U:=T else V:=T;
      end;
    end;
  end;

begin
  Axis:=Vector3(0,0,1);
  Up:=Vector3(Ctx.Skeleton.HTDirX,Ctx.Skeleton.HTDirY,0).Normalize;
  Dark:=Vector3(0.039,0.042,0.046);Spec:=Vector3(0.22,0.23,0.26);
  Sides:=Min(8,4+2*Ctx.DetailLevel);
  for I:=0 to 1 do begin
    if I=0 then begin Prefix:='front';Parent:=Ctx.SteerRoot end
    else begin Prefix:='rear';Parent:=Ctx.Root end;
    Center:=Ctx.O(Ctx.Skeleton[Prefix+'_brake_caliper']);
    Disc:=Ctx.O(Ctx.Skeleton[Prefix+'_brake_disc']);
    Radial:=(Center-Disc).Normalize;Tangent:=Vector3(-Radial.Y,Radial.X,0);
    Ctx.BeginAccum(Parent);
    Ctx.Finish:=bsfAnodized;
    if Ctx.DetailLevel=0 then
    begin
      { The channel between the pads projects to less than one pixel. }
      BikeDetailTube(Ctx,[Center-Tangent*0.021+Radial*0.003,
        Center+Tangent*0.021+Radial*0.003],[Vector2(0.014,0.015)],Axis,Dark,Spec,0.4,Sides);
    end else
    begin
      { The disc runs in the open channel between the pads. Round each end
        of the housing and arch the bridge over the outer edge of the disc. }
      for K:=0 to 1 do begin
        Tab:=Center+Axis*((2*K-1)*0.0076);
        BikeDetailTube(Ctx,[Tab-Tangent*0.022,Tab-Tangent*0.016,
          Tab+Tangent*0.015,Tab+Tangent*0.021],
          [Vector2(0.003,0.005),Vector2(0.0056,0.0113),
           Vector2(0.0056,0.0105),Vector2(0.0038,0.005)],Axis,Dark,Spec,0.4,Sides);
      end;
      Tab:=Center+Radial*0.0126;
      BikeDetailTube(Ctx,[Tab-Tangent*0.019,Tab-Tangent*0.013,Tab+Tangent*0.012,Tab+Tangent*0.019],
        [Vector2(0.009,0.003),Vector2(0.012,0.0048),Vector2(0.012,0.0048),
         Vector2(0.009,0.003)],Axis,Dark,Spec,0.4,Sides);
    end;
    for K:=0 to 1 do begin
      Drop:=Mount(K);
      Tab:=Center+Tangent*((2*K-1)*0.012)-Axis*0.009;
      Cap:=(Tab+Drop)*0.5;Cap.Z:=Min(Tab.Z,Drop.Z)-0.002;
      if Ctx.DetailLevel=0 then
        BikeDetailTube(Ctx,[Tab,Drop],[Vector2(0.005,0.007)],Axis,Dark,Spec,0.4,Sides)
      else
        BikeDetailTube(Ctx,[Tab,Cap,Drop],
          [Vector2(0.0044,0.0065),Vector2(0.004,0.0054),Vector2(0.005,0.008)],Axis,Dark,Spec,0.4,Sides);
      if Ctx.DetailLevel>=2 then
        BikeDetailTube(Ctx,[Tab-Axis*0.0062,Tab-Axis*0.003],
          [Vector2(0.0028,0.0028)],Tangent,Vector3(0.24,0.26,0.27),Spec,0.48,6);
    end;
    Ctx.Finish:=bsfPlain;
    { Only a mountain bike has the matching external line on the flat
      bar. Road, aero and gravel hydraulics are routed inside the frame. }
    if ExternalRearHose and (I=1) and (Ctx.DetailLevel>=1) then begin
      Head:=Ctx.O(Ctx.Skeleton['head_tube_bottom'])+Up*0.025;
      BB:=Ctx.O(Ctx.Skeleton['bb'])+Vector3(0,-0.008,-0.043);
      EndHose:=Ctx.O(Ctx.Skeleton['rear_brake_hose_end']);
      N:=4+2*Ctx.DetailLevel;SetLength(H,N*2+1);
      for K:=0 to N do H[K]:=BikeBezier(Head,Head+Vector3(-0.020,-0.030,-0.034),
        BB+Vector3(0.080,0.080,0),BB,K/N);
      for K:=1 to N do H[N+K]:=BikeBezier(BB,BB+Vector3(-0.060,0.003,-0.008),
        EndHose+Vector3(0.065,-0.020,0),EndHose,K/N);
      BikeDetailTube(Ctx,H,[Vector2(0.002,0.002)],Vector3(0,0,1),Dark,Spec,0.2,6);
    end;
    Ctx.EndAccum;
  end;
end;

{ Build an aero rim ring with a half-torus inner profile. }
function MakeRimRing(Ctx: TBikeBuildContext; const Center: TVector3;
  OuterR, InnerR, HalfW: Single; Seg: Integer;
  const Color, Spec: TVector3; Shininess: Single): TTransformNode;
var
  InnerSeg: Integer;
  PPR: Integer;
  IFS: TIndexedFaceSetNode;
  Coord: TCoordinateNode;
  Shape: TShapeNode;
  I, J, NI, AK, BK, AK1, BK1: Integer;
  Theta, CT, ST, Phi, R, Z, RimH: Single;
begin
  case Ctx.DetailLevel of
    0: InnerSeg := 3;
    1: InnerSeg := 5;
    2: InnerSeg := 6;
  else InnerSeg := 8;
  end;
  RimH := OuterR - InnerR;
  PPR := InnerSeg + 1;
  Coord := TCoordinateNode.Create;

  for I := 0 to Seg - 1 do
  begin
    Theta := 2 * Pi * I / Seg;
    CT := Cos(Theta); ST := Sin(Theta);
    R := OuterR; Z := HalfW;
    Coord.FdPoint.Items.Add(Vector3(R * CT, R * ST, Z));
    for J := 1 to InnerSeg do
    begin
      Phi := Pi * J / InnerSeg;
      R := OuterR - RimH * Sin(Phi);
      Z := HalfW * Cos(Phi);
      Coord.FdPoint.Items.Add(Vector3(R * CT, R * ST, Z));
    end;
  end;

  IFS := TIndexedFaceSetNode.Create;
  IFS.Coord := Coord; IFS.Solid := false; IFS.CreaseAngle := 1.2;
  for I := 0 to Seg - 1 do
  begin
    NI := (I + 1) mod Seg;
    { The rim is a closed D section. Traverse the circumference before
      descending into the inner channel. Reversing this order inverts
      every normal on the carbon sidewall, even with culling disabled. }
    for J := 0 to InnerSeg do
    begin
      AK  := I  * PPR + J; BK  := NI * PPR + J;
      AK1 := I  * PPR + (J + 1) mod PPR; BK1 := NI * PPR + (J + 1) mod PPR;
      IFS.FdCoordIndex.Items.Add(AK); IFS.FdCoordIndex.Items.Add(BK);
      IFS.FdCoordIndex.Items.Add(BK1); IFS.FdCoordIndex.Items.Add(AK1);
      IFS.FdCoordIndex.Items.Add(-1);
    end;
  end;

  if Ctx.AccumActive then
  begin
    { батч: обод уходит в аккумулятор (crease 1.2), Shape-нода не создаётся;
      EmitBatched забирает IFS+Coord на переработку }
    Ctx.EmitBatched(IFS, Coord, Color, Spec, Shininess, 1.2,
      TranslationMatrix(Center));
    Exit(nil);
  end;

  Shape := TShapeNode.Create;
  Shape.Geometry := IFS;
  Shape.Appearance := Ctx.MakeMaterial(Color, Spec, Shininess);

  Result := TTransformNode.Create;
  Result.Translation := Center;
  Result.AddChildren(Shape);
end;

procedure TWheelComponent.BuildGeometry(Ctx: TBikeBuildContext);
var
  S: TBikeSkeleton; M, WR, TW, RimR: Single;
  RimH, RimInnerR, RimHalfW, SpokeEndR: Single;
  AxleName, DefName: string; Pos, HP1, HP2, SP1, SP2: TVector3;
  WheelTrans, RotTrans: TTransformNode;
  A, I, J, LocalSpokeCount, TireSegments: Integer; OX, OY, ZO: Single;
  Mountain:Boolean;CasingR,RimOuterR,HubAngle,RotorRadius,RotorZ,AxleHalf,FlangeZ:Single;
  HubColor,HubSpec,Nipple,Valve:TVector3;HubShine:Single;Fork:TForkComponent;
begin
  S := Ctx.Skeleton; M := S.MM;
  WR := WheelRadius * M;
  TW := TireWidth * M;
  RimR := WR - TW;
  Mountain:=KnobbyTires;
  HubColor:=Ctx.Colors.Chrome;HubSpec:=Ctx.Colors.ChromeSpec;HubShine:=1.0;
  if DiscBrakes then begin
    HubColor:=Vector3(0.040,0.045,0.050);
    HubSpec:=Vector3(0.22,0.24,0.26);HubShine:=0.45;
  end;

  for I := 0 to 1 do
  begin
    if I = 0 then begin
      AxleName := 'rear_axle'; DefName := 'RearWheelRot';
      RimH := RearRimHeight * M;
    end else begin
      AxleName := 'front_axle'; DefName := 'FrontWheelRot';
      RimH := FrontRimHeight * M;
    end;

    RimOuterR:=RimR;
    if Mountain then RimOuterR:=WR-TW*1.6;
    RimH := Min(RimH, RimOuterR - 0.040);
    RimInnerR := RimOuterR - RimH;
    RimHalfW := TW * 0.80;
    if Mountain then RimHalfW:=Min(RimHalfW,0.0175);
    { The coarsest three-segment inner ellipse is 13.4% shallower at
      the centreline. Embed the spoke end in that section at every LOD. }
    SpokeEndR := RimInnerR + 0.22 * RimH;

    Pos := Ctx.O(S[AxleName]);
    WheelTrans := TTransformNode.Create;
    WheelTrans.Translation := Pos;
    RotTrans := TTransformNode.Create;
    RotTrans.X3DName := DefName;

    { батч: вся геометрия колеса (обод/покрышка/втулка/спицы) — в несколько
      мешей по материалам вместо десятков Shape-нод; RotTrans (цель роута
      WheelTimer) остаётся нетронутым }
    Ctx.BeginAccum(RotTrans);

    CasingR:=TW;TireSegments:=Ctx.LOD_TorusSeg;
    { Close wheels occupy hundreds of pixels. Bound chord error in the
      silhouette, keeping the inexpensive distant and intermediate rings. }
    if Ctx.DetailLevel=2 then TireSegments:=48;
    if Ctx.DetailLevel>=3 then TireSegments:=96;
    if Mountain then begin
      case Ctx.DetailLevel of 0:TireSegments:=24;1:TireSegments:=40;
        2:TireSegments:=64;else TireSegments:=96 end;
      if Ctx.DetailLevel>0 then CasingR:=TW-Min(0.0045,TW*0.16);
    end;
    Ctx.Finish:=bsfTire;
    Ctx.AddTo(RotTrans, Ctx.MakeTorus(TVector3.Zero, RimR, CasingR,
      Ctx.Colors.Tire, Ctx.Colors.TireSpec, 0.15,TireSegments));
    if Mountain then MountainTread(Ctx,RimR,TW);
    Ctx.Finish:=bsfPlain;
    if DiscBrakes then begin
      if I=0 then begin RotorRadius:=0.080;RotorZ:=S['rear_brake_disc'].Z end
      else begin RotorRadius:=0.090;RotorZ:=S['front_brake_disc'].Z end;
      MountainDisc(Ctx,RotorRadius,RotorZ);
    end;

    Ctx.Finish:=bsfPaint;
    Ctx.ColorRole:=bcrRim;
    Ctx.AddTo(RotTrans, MakeRimRing(Ctx, TVector3.Zero,
      RimOuterR, RimInnerR, RimHalfW, TireSegments,
      Ctx.Colors.Rim, Ctx.Colors.RimSpec, 0.6));
    Ctx.ColorRole:=bcrNone;Ctx.Finish:=bsfPlain;

    if DiscBrakes then Ctx.Finish:=bsfAnodized;
    HP1 := Vector3(0, 0, -HubWidth / 2 * M);
    HP2 := Vector3(0, 0,  HubWidth / 2 * M);
    Ctx.AddTo(RotTrans, Ctx.MakeCylinder(HP1, HP2, 0.02,
      HubColor,HubSpec,HubShine));
    if DiscBrakes then begin
      { Flanges support crossed spokes. The rotor carrier joins the left
        flange to the disc plane; the axle reaches both dropout faces. }
      AxleHalf:=Abs(RotorZ)+0.012;
      if Ctx.DetailLevel>=2 then
        for J:=0 to 1 do begin
          Valve:=Vector3(0,0,2*J-1);
          BikeDetailTube(Ctx,[Valve*(AxleHalf-0.007),Valve*(AxleHalf+0.002),Valve*(AxleHalf+0.003)],
            [Vector2(0.009,0.009),Vector2(0.009,0.009),Vector2(0.007,0.007)],
            Vector3(1,0,0),HubColor,HubSpec,HubShine,10);
          BikeDetailTube(Ctx,[Valve*(AxleHalf+0.002),Valve*(AxleHalf+0.0035)],
            [Vector2(0.004,0.004)],Vector3(1,0,0),Ctx.Colors.Chrome,Ctx.Colors.ChromeSpec,1.0,6);
        end;
      Ctx.Add(Ctx.MakeCylinder(Vector3(0,0,-AxleHalf),Vector3(0,0,AxleHalf),
        0.006,Ctx.Colors.Chrome,Ctx.Colors.ChromeSpec,1.0));
      for J:=0 to 1 do begin
        FlangeZ:=(2*J-1)*HubWidth*M*0.40;
        Ctx.Add(Ctx.MakeCylinder(Vector3(0,0,FlangeZ-0.002),Vector3(0,0,FlangeZ+0.002),
          0.028,HubColor,HubSpec,HubShine));
      end;
      Ctx.Add(Ctx.MakeCylinder(Vector3(0,0,RotorZ),HP1+Vector3(0,0,0.004),
        0.018,HubColor,HubSpec,HubShine));
      Ctx.Add(Ctx.MakeCylinder(Vector3(0,0,RotorZ-0.001),Vector3(0,0,RotorZ+0.003),
        0.026,HubColor,HubSpec,HubShine));
    end;

    Ctx.Finish:=bsfPlain;
    LocalSpokeCount := Max(4, SpokeCount div Ctx.LOD_SpokeDivisor);
    for A := 0 to LocalSpokeCount - 1 do
    begin
      OX := Cos(2 * Pi * A / LocalSpokeCount) * SpokeEndR;
      OY := Sin(2 * Pi * A / LocalSpokeCount) * SpokeEndR;
      { Wide at the hub, centred on the rim. Disc flanges carry
        alternating leading and trailing spokes. }
      ZO:=(1-2*(A mod 2))*HubWidth*M*0.40;
      SP1:=Vector3(0,0,ZO);
      SP2:=Vector3(OX,OY,0);
      if DiscBrakes then begin
        HubAngle:=2*Pi*(A+(1-2*((A div 2)mod 2))*Min(4,LocalSpokeCount/4))/LocalSpokeCount;
        SP1:=Vector3(Cos(HubAngle)*0.024,Sin(HubAngle)*0.024,ZO);
      end;
      Ctx.AddTo(RotTrans, Ctx.MakeQuad(SP1, SP2, 0.0008,
        Ctx.Colors.Spoke, Ctx.Colors.ChromeSpec, 0.9));
      if Ctx.DetailLevel>=3 then begin
        Nipple:=SP2-(SP2-SP1).Normalize*(SpokeEndR-RimInnerR+0.007);
        BikeDetailTube(Ctx,[Nipple,SP2],[Vector2(0.0016,0.0016),Vector2(0.0021,0.0021)],
          Vector3(0,0,1),Ctx.Colors.Spoke,Ctx.Colors.ChromeSpec,0.9,6);
      end;
    end;
    if Ctx.DetailLevel>=2 then begin
      { Valve remains midway between consecutive nipples at every LOD. }
      Valve:=Vector3(Cos(Pi/SpokeCount),Sin(Pi/SpokeCount),0);
      BikeDetailTube(Ctx,[Valve*(RimInnerR-0.016),Valve*(RimInnerR+0.22*RimH)],
        [Vector2(0.0022,0.0022),Vector2(0.003,0.003)],Vector3(0,0,1),
        Ctx.Colors.Spoke,Ctx.Colors.ChromeSpec,0.9,8);
      BikeDetailTube(Ctx,[Valve*(RimInnerR-0.022),Valve*(RimInnerR-0.021),
        Valve*(RimInnerR-0.014)],
        [Vector2(0.002,0.002),Vector2(0.003,0.003),Vector2(0.0032,0.0032)],
        Vector3(0,0,1),Vector3(0.026,0.031,0.038),Vector3(0.08,0.09,0.09),0.32,8);
    end;

    Ctx.EndAccum;

    WheelTrans.AddChildren(RotTrans);
    { Front wheel turns with steerer; rear stays on frame Root.
      AddSteered = Add when BikeDebugDisableSteer. }
    if I = 0 then
      Ctx.Add(WheelTrans)
    else
      Ctx.AddSteered(WheelTrans);
  end;
  if DiscBrakes then begin
    Fork:=TForkComponent(FindComponent(TForkComponent));
    DiscCalipers(Ctx,(Fork<>nil)and(Fork.ForkTravel>0),
      (Builder is TBikeBuilder)and IsMountainBikePreset(TBikeBuilder(Builder).Preset));
  end;
  if RimBrakes then BuildRimBrakes(Ctx);
end;

end.

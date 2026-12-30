unit Osm3dAvenueJoins;

{$mode objfpc}{$H+}

{ Pavement at an explicitly surveyed one-way merge or divergence.
  Two adjacent ways may share one point yet end in perpendicular kerbs
  across a whole lane. Extend the outline before the ground carve,
  leaving every traffic axis and the road graph unchanged. }

interface

uses Osm3dGeomTerrain, Osm3dGeomRoads, Osm3dOsmData;
type TAvenueJoin=record
  Seam:TRibbonEdgePointArray;
  Shoulders:array[0..1] of TRibbonEdgePointArray;
end;
  { A U-turn entirely inside a wide, undivided road describes traffic,
    not a separate bank of asphalt. Fit one profile along both continuous
    carriageways and evaluate it at the *vertex*, not at the U-turn axis. }
  TAvenueSample=function(Context:Pointer; X,Z:Single; Owner:Int64; out Height:Single):Boolean;
  TAvenueHeights=array[0..12] of Single;
  TAvenueGrade=record
    X,Z,UX,UZ,Run,HalfWidth,MinX,MinZ,MaxX,MaxZ:Single;
    H:TAvenueHeights;
  end;
  TAvenueGrades=array of TAvenueGrade;
function FitAvenueGrade(const Segs:TRoadCenterlineSegArray; A,B:Int64;
  Sample:TAvenueSample;Context:Pointer;out G:TAvenueGrade; EndNodeA:Int64=0):Boolean;
function FitExitGrade(const Segs:TRoadCenterlineSegArray; Main,Branch,Node:Int64;
  Sample:TAvenueSample;Context:Pointer;out G:TAvenueGrade):Boolean;
function AvenueGrades(const Segs:TRoadCenterlineSegArray; Sample:TAvenueSample;
  Context:Pointer):TAvenueGrades;
procedure ApplyAvenueGrade(const Grades:TAvenueGrades;X,Z:Single;var H:Single);
function BuildAvenueJoin(const Incoming,Outgoing,Branch:TRoadCenterlineSeg;
  Run:Single;out Plan:TAvenueJoin):Boolean;
procedure AddAvenueJoins(Dataset:TOSMDataset;var Roads:TRoadMeshes;const Segs:TRoadCenterlineSegArray);

implementation
uses Math, Osm3dVehicleData, Osm3dRoadSurface;

function RoadArm(const S:TRoadCenterlineSeg):Boolean;
const
  Required=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
  Forbidden=TRAFFIC_BACKWARD or TRAFFIC_BRIDGE or TRAFFIC_TUNNEL or TRAFFIC_ROUNDABOUT;
begin
  Result:=(S.WayId<>0) and not S.IsBridge and
    ((S.Traffic.Flags and Required)=Required) and ((S.Traffic.Flags and Forbidden)=0) and
    (S.Surface.Asphalt=ROAD_SURFACE_ASPHALT) and (S.Width>2) and
    (S.Surface.WidthStart=0) and (S.Surface.WidthEnd=0);
end;

const
  AvenueShoulder=5.0;

procedure FinishGrade(var G:TAvenueGrade; const Raw:TAvenueHeights);
var R,U,V:Single;I:Integer;
begin
  R:=G.HalfWidth+AvenueShoulder;
  G.MinX:=G.X+Min(0.0,G.UX*G.Run)-R;G.MaxX:=G.X+Max(0.0,G.UX*G.Run)+R;
  G.MinZ:=G.Z+Min(0.0,G.UZ*G.Run)-R;G.MaxZ:=G.Z+Max(0.0,G.UZ*G.Run)+R;
  { Symmetric low-pass, linear extension at both ends preserves the slope. }
  G.H[0]:=Raw[0];G.H[High(Raw)]:=Raw[High(Raw)];
  for I:=1 to High(Raw)-1 do begin
    if I>1 then U:=Raw[I-2] else U:=2*Raw[0]-Raw[1];
    if I<High(Raw)-1 then V:=Raw[I+2] else V:=2*Raw[High(Raw)]-Raw[High(Raw)-1];
    G.H[I]:=(U+4*Raw[I-1]+6*Raw[I]+4*Raw[I+1]+V)/16;
  end;
end;

function FitExitGrade(const Segs:TRoadCenterlineSegArray; Main,Branch,Node:Int64;
  Sample:TAvenueSample;Context:Pointer;out G:TAvenueGrade):Boolean;
var I,A,B:Integer;L,DX,DZ,Side,T:Single;Raw:TAvenueHeights;
begin
  Result:=False;G:=Default(TAvenueGrade);
  if not Assigned(Sample) or (Node=0) or (Main=Branch) then Exit;
  A:=-1;B:=-1;
  for I:=0 to High(Segs) do if Segs[I].Traffic.NodeA=Node then begin
    if Segs[I].WayId=Main then begin if A>=0 then Exit;A:=I end
    else if Segs[I].WayId=Branch then begin if B>=0 then Exit;B:=I end
  end;
  if (A<0) or (B<0) or not RoadArm(Segs[A]) or not RoadArm(Segs[B]) or
     (Segs[A].Traffic.Layer<>0) or (Segs[B].Traffic.Layer<>0) then Exit;
  with Segs[A] do begin
    L:=Hypot(X1-X0,Z1-Z0);
    if (L<24) or (Width<9) or (Segs[B].Width>0.65*Width) or
       (Hypot(X0-Segs[B].X0,Z0-Segs[B].Z0)>0.1) then Exit;
    G.UX:=(X1-X0)/L;G.UZ:=(Z1-Z0)/L;
    DX:=Segs[B].X1-X0;DZ:=Segs[B].Z1-Z0;
    Side:=DZ*G.UX-DX*G.UZ;
    if (Abs(Side)<0.12) or (DX*G.UX+DZ*G.UZ<0.7*Hypot(DX,DZ)) then Exit;
    { Only the turning half of the carriageway and its paved mouth
      share the through profile. Leave the opposite side independent. }
    G.Run:=Min(L,Min(36.0,Width*3.0));
    G.HalfWidth:=0.32*Width;
    G.X:=X0-Sign(Side)*G.HalfWidth*G.UZ;
    G.Z:=Z0+Sign(Side)*G.HalfWidth*G.UX;
    for I:=0 to High(Raw) do begin
      T:=G.Run*I/High(Raw);
      if not Sample(Context,X0+T*G.UX,Z0+T*G.UZ,Main,Raw[I]) then Exit;
      if (I>0) and (Abs(Raw[I]-Raw[I-1])*High(Raw)>G.Run*0.14) then Exit;
    end;
  end;
  FinishGrade(G,Raw);
  Result:=True
end;

function FitAvenueGrade(const Segs:TRoadCenterlineSegArray; A,B:Int64;
  Sample:TAvenueSample;Context:Pointer;out G:TAvenueGrade; EndNodeA:Int64=0):Boolean;
type
  TAxis=record
    X0,Z0,X1,Z1,Width,UX,UZ,L:Single;
    Count:Integer;
  end;
var Axis:array[0..1] of TAxis;
    I,J,LastA:Integer;
    Dx,Dz,D,S0,S1,Sep0,Sep1,T,Y0,Y1:Single;
    Raw:TAvenueHeights;
  function AxisSample(Index:Integer;S:Single;Way:Int64;out Y:Single):Boolean;
  var W:Single;
  begin
    with Axis[Index] do begin
      W:=(G.X+S*G.UX-X0)*UX+(G.Z+S*G.UZ-Z0)*UZ;
      Result:=Sample(Context,X0+W*UX,Z0+W*UZ,Way,Y);
    end;
  end;
begin
  Result:=False;G:=Default(TAvenueGrade);
  if (A=B) or (A=0) or (B=0) or not Assigned(Sample) then Exit;
  { A long route may continue around a bend past the opposite carriageway.
    The optional end node bounds the surveyed, straight portion. }
  LastA:=High(Segs);
  if EndNodeA<>0 then begin
    LastA:=-1;
    for I:=0 to High(Segs) do
      if (Segs[I].WayId=A) and (Segs[I].Traffic.NodeB=EndNodeA) then begin
        LastA:=I;Break;
      end;
    if LastA<0 then Exit;
  end;
  Axis[0]:=Default(TAxis);Axis[1]:=Default(TAxis);
  for I:=0 to High(Segs) do begin
    if (I<=LastA) and (Segs[I].WayId=A) then J:=0 else if Segs[I].WayId=B then J:=1 else Continue;
    if not RoadArm(Segs[I]) or (Segs[I].Traffic.Layer<>0) or (Segs[I].Width<9) then Exit;
    with Axis[J] do begin
      if Count=0 then begin
        X0:=Segs[I].X0;Z0:=Segs[I].Z0; Width:=Segs[I].Width;
      end else if (Abs(Width-Segs[I].Width)>0.05) or
        (Sqr(X1-Segs[I].X0)+Sqr(Z1-Segs[I].Z0)>0.01) then Exit;
      X1:=Segs[I].X1;Z1:=Segs[I].Z1;
      Inc(Count);
    end;
  end;
  for J:=0 to 1 do with Axis[J] do begin
    L:=Hypot(X1-X0,Z1-Z0);
    if (Count=0) or (L<24) or (L>100) then Exit;
    UX:=(X1-X0)/L;UZ:=(Z1-Z0)/L;
  end;
  if Axis[0].UX*Axis[1].UX+Axis[0].UZ*Axis[1].UZ> -0.999 then Exit;
  { Project the start and end of the returning side onto the first one.
    Refuse physical islands and diverging or curved carriageways. }
  G.UX:=Axis[0].UX;G.UZ:=Axis[0].UZ;
  Dx:=Axis[1].X1-Axis[0].X0;Dz:=Axis[1].Z1-Axis[0].Z0;
  S0:=Max(0.0,Dx*G.UX+Dz*G.UZ); Sep0:=Dx*G.UZ-Dz*G.UX;
  Dx:=Axis[1].X0-Axis[0].X0;Dz:=Axis[1].Z0-Axis[0].Z0;
  S1:=Min(Axis[0].L,Dx*G.UX+Dz*G.UZ); Sep1:=Dx*G.UZ-Dz*G.UX;
  G.Run:=S1-S0;
  D:=(Axis[0].Width+Axis[1].Width)*0.5;
  if (G.Run<24) or (Max(Sep0,Sep1)>D+0.12) or (Min(Sep0,Sep1)<D-2.5) or
     (Abs(Sep0-Sep1)>0.8) then Exit;
  for I:=0 to High(Segs) do begin
    if (I<=LastA) and (Segs[I].WayId=A) then J:=0 else if Segs[I].WayId=B then J:=1 else Continue;
    with Axis[J] do
      if Abs((Segs[I].X1-X0)*UZ-(Segs[I].Z1-Z0)*UX)>0.15 then Exit;
  end;
  D:=(Sep0+Sep1)*0.25;
  G.X:=Axis[0].X0+S0*G.UX+D*G.UZ;
  G.Z:=Axis[0].Z0+S0*G.UZ-D*G.UX;
  G.HalfWidth:=D+Max(Axis[0].Width,Axis[1].Width)*0.5;
  for I:=0 to High(Raw) do begin
    T:=I*G.Run/High(Raw);
    if not AxisSample(0,T,A,Y0) or not AxisSample(1,T,B,Y1) or (Abs(Y0-Y1)>0.65) then Exit;
    Raw[I]:=0.5*(Y0+Y1);
    if (I>0) and (Abs(Raw[I]-Raw[I-1])*High(Raw)>G.Run*0.14) then Exit;
  end;
  FinishGrade(G,Raw);
  Result:=True;
end;

function AvenueGrades(const Segs:TRoadCenterlineSegArray; Sample:TAvenueSample;
  Context:Pointer):TAvenueGrades;
  procedure ExitGrade(Main,Branch,Node:Int64);
  var G:TAvenueGrade;
  begin
    if FitExitGrade(Segs,Main,Branch,Node,Sample,Context,G) then begin
      SetLength(Result,Length(Result)+1); Result[High(Result)]:=G
    end
  end;
  procedure JoinGrade(A,B,EndNodeA:Int64);
  var G:TAvenueGrade;
  begin
    if FitAvenueGrade(Segs,A,B,Sample,Context,G,EndNodeA) then begin
      SetLength(Result,Length(Result)+1); Result[High(Result)]:=G;
    end;
  end;
begin
  Result:=nil;
  {$I landmarks/GardenRingGrades.inc}
end;

procedure ApplyAvenueGrade(const Grades:TAvenueGrades;X,Z:Single;var H:Single);
var I,J:Integer;S,L,T,F,Target:Single;G:^TAvenueGrade;
begin
  for I:=0 to High(Grades) do begin
    G:=@Grades[I];
    if (X<G^.MinX) or (X>G^.MaxX) or (Z<G^.MinZ) or (Z>G^.MaxZ) then Continue;
    S:=(X-G^.X)*G^.UX+(Z-G^.Z)*G^.UZ;
    L:=Abs((X-G^.X)*G^.UZ-(Z-G^.Z)*G^.UX)-G^.HalfWidth;
    if (S<=0) or (S>=G^.Run) or (L>=AvenueShoulder) then Continue;
    F:=Min(1.0,Min(S,G^.Run-S)/Min(10.0,0.28*G^.Run));
    F:=Min(F,1-L/AvenueShoulder);
    T:=S*High(G^.H)/G^.Run;J:=Min(Trunc(T),High(G^.H)-1);
    Target:=G^.H[J]+(T-J)*(G^.H[J+1]-G^.H[J]);
    H:=H+F*F*(3-2*F)*(Target-H);
  end;
end;

function BuildAvenueJoin(const Incoming,Outgoing,Branch:TRoadCenterlineSeg;
  Run:Single;out Plan:TAvenueJoin):Boolean;
const Rows=7;
var
  X,Z,DX,DZ,WideX,WideZ,WideLen,NarrowLen,Wide,Half,Along,Across,
  ForkX,ForkZ,ForkLen,ForkSide,ForkHalf,Overlap,Start,Outer,T,EndEdge,
  Side,Inner,Lo,Hi,Reach,Inset,AtM,Blend:Double;
  Reversed:Boolean;
  I,J:Integer;
  Node:Int64;
  function UnitDir(const S:TRoadCenterlineSeg;out U,V:Double):Double;
  begin
    U:=S.X1-S.X0;V:=S.Z1-S.Z0;Result:=Hypot(U,V);
    if Result<0.001 then Exit;
    if Reversed then begin U:=-U;V:=-V end;
    U:=U/Result;V:=V/Result;
  end;
  function Coincident(P,Q:Double):Boolean;
  begin
    Result:=Sqr(P-X)+Sqr(Q-Z)<Sqr(0.06)
  end;
  procedure Row(var E:TRibbonEdgePoint;A,L,R:Double);
  begin
    E.Left.X:=X+DX*A+DZ*L;E.Left.Z:=Z+DZ*A-DX*L;
    E.Right.X:=X+DX*A+DZ*R;E.Right.Z:=Z+DZ*A-DX*R;
    E.AccumLen:=A;
  end;
begin
  Result:=False;Plan:=Default(TAvenueJoin);
  Node:=Incoming.Traffic.NodeB;
  if (Node=0) or (Node<>Outgoing.Traffic.NodeA) or
     (Incoming.WayId=Outgoing.WayId) or not RoadArm(Incoming) or not RoadArm(Outgoing) or
     (Incoming.Traffic.Layer<>Outgoing.Traffic.Layer) or not ((Run>=4) and (Run<=50)) then Exit;
  X:=Incoming.X1;Z:=Incoming.Z1;
  if not Coincident(Outgoing.X0,Outgoing.Z0) then Exit;

  { Work towards the narrower arm. A widening is the exact mirror image. }
  Reversed:=Incoming.Width<Outgoing.Width;
  if Reversed then begin
    WideLen:=UnitDir(Outgoing,WideX,WideZ);
    NarrowLen:=UnitDir(Incoming,DX,DZ);
    Wide:=Outgoing.Width*0.5;Half:=Incoming.Width*0.5;
  end else begin
    WideLen:=UnitDir(Incoming,WideX,WideZ);
    NarrowLen:=UnitDir(Outgoing,DX,DZ);
    Wide:=Incoming.Width*0.5;Half:=Outgoing.Width*0.5;
  end;
  Along:=DX*WideX+DZ*WideZ;Across:=WideX*DZ-WideZ*DX;
  Reach:=Min(Run,NarrowLen-0.18);
  Inset:=Abs(Across)*Wide+0.14;
  if (Along<0.994) or (WideLen<Inset+0.1) or (Half<4) or (Wide>12) or
     (Wide-Half<0.5) or (Wide-Half>4.5) or (Reach<Max(4.0,3.8*(Wide-Half))) then Exit;

  { A diverging branch may already occupy part of the closing lane.
    End just inside its outer edge while both road footprints overlap.
    Never pave the median of two already separated carriageways. }
  ForkSide:=0;ForkHalf:=0;
  if Branch.WayId<>0 then begin
    if not RoadArm(Branch) or (Branch.Traffic.Layer<>Incoming.Traffic.Layer) or
       (Branch.Width>=Wide*2) or (Branch.WayId=Incoming.WayId) or
       (Branch.WayId=Outgoing.WayId) then Exit;
    if Reversed then begin
      if (Branch.Traffic.NodeB<>Node) or not Coincident(Branch.X1,Branch.Z1) then Exit;
    end else if (Branch.Traffic.NodeA<>Node) or not Coincident(Branch.X0,Branch.Z0) then Exit;
    ForkLen:=UnitDir(Branch,ForkX,ForkZ);
    T:=DX*ForkX+DZ*ForkZ;
    if (T<0.93) or (T>0.9998) then Exit;
    ForkSide:=(ForkX*DZ-ForkZ*DX)/T;
    ForkHalf:=Branch.Width*0.5/T;
    Overlap:=Min(ForkLen*T-Abs(ForkSide)*ForkHalf-0.25,
      (Half+ForkHalf-0.5)/Abs(ForkSide));
    if Overlap<Max(4.0,3.8*(Wide-Half)) then Exit;
    Reach:=Min(Reach,Overlap)
  end;

  { Close the wedge between nonparallel end rows. Restrict the
    unmarked junction chart to the seam and the added shoulders. }
  SetLength(Plan.Seam,2);
  Row(Plan.Seam[0],-Inset,-Half,Half);Row(Plan.Seam[1],0.13,-Half,Half);
  Inner:=Half-0.38;
  for I:=0 to 1 do begin
    Side:=I*2-1;
    SetLength(Plan.Shoulders[I],Rows+1);
    Start:=-Side*Across*Wide;
    EndEdge:=Half-0.16;
    if Side*ForkSide>0 then
      EndEdge:=EnsureRange(Reach*Abs(ForkSide)+ForkHalf-0.20,EndEdge,Wide);
    for J:=0 to Rows do begin
      if J=0 then begin
        AtM:=-Inset;Outer:=(Wide+Side*AtM*Across)/Along-0.03
      end else begin
        T:=(J-1)/(Rows-1);AtM:=Start+T*(Reach-Start);
        Blend:=T*T*(3-2*T);
        Outer:=Wide*Along+Blend*(EndEdge-Wide*Along);
      end;
      Lo:=Side*Inner;Hi:=Side*Outer;
      Row(Plan.Shoulders[I][J],AtM,Min(Lo,Hi),Max(Lo,Hi))
    end
  end;
  Result:=True
end;

procedure AddAvenueJoins(Dataset:TOSMDataset;var Roads:TRoadMeshes;const Segs:TRoadCenterlineSegArray);
  procedure Join(A,B,Node,Arm:Int64;Run:Single);
  var I,IA,IB,IC:Integer;Plan:TAvenueJoin;Branch:TRoadCenterlineSeg;
    procedure Emit(const Strip:TRibbonEdgePointArray);
    begin
      with Segs[IA].Surface do
        TRoadBuilder.AddJunctionStrip(Roads,rkMajor,Strip,Segs[IA].WayId,UVScale,UVMin,UVMax);
    end;
  begin
    if Dataset.FindNode(Node)=nil then Exit;
    IA:=-1;IB:=-1;IC:=-1;
    for I:=0 to High(Segs) do with Segs[I] do begin
      if (WayId=A) and (Traffic.NodeB=Node) then IA:=I;
      if (WayId=B) and (Traffic.NodeA=Node) then IB:=I;
      if (Arm<>0) and (WayId=Arm) and ((Traffic.NodeA=Node) or (Traffic.NodeB=Node)) then IC:=I;
    end;
    if (IA<0) or (IB<0) or ((Arm<>0) and (IC<0)) then Exit;
    Branch:=Default(TRoadCenterlineSeg);
    if IC>=0 then Branch:=Segs[IC];
    if not BuildAvenueJoin(Segs[IA],Segs[IB],Branch,Run,Plan) then Exit;
    Emit(Plan.Seam);Emit(Plan.Shoulders[0]);Emit(Plan.Shoulders[1])
  end;
begin
  if Dataset=nil then Exit;
  {$I landmarks/GardenRingJoins.inc}
end;

end.

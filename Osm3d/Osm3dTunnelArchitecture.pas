unit Osm3dTunnelArchitecture;

{$mode objfpc}{$H+}

{ Cut-and-cover motor tunnels. The lining uses the exact deck sections, the
  approach uses the connected grade graph. All dimensions in metres. }
interface

uses Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh, Osm3dGeomTerrain,
  Osm3dGeomRoads, Osm3dGeomBridges, Osm3dJunctionGrades, Osm3dGroundSurfaceQuery;

type
  { Temporary polylines, indexed by tube, portal and side. Only
    populated on the inner edges of paired open cuts. }
  TMedianEdge=record
    Other:Integer;
    Count:Integer;
    Points:array of TVector3;
  end;
  TMedianEdges=array of TMedianEdge;
  TTunnelStyle = record
    Portal,Lining,Base,Lamp:Cardinal;
    Spacing:Single;
  end;

function TunnelFinish(WayId:Int64):TTunnelStyle;
function MotorTunnel(const Tube:TBridgeSpec; out Style:TTunnelStyle):Boolean;
procedure EmitLining(Mesh:TMesh;const S:TBridgeSpec;const L,R:TXZArray;
  Height:Single;const Style:TTunnelStyle;GallerySide:Integer=-1);
procedure DressPortal(Mesh:TMesh;const Center,Outward:TVector3;
  HalfWidth,Wing,Height,Top:Single; const Style:TTunnelStyle);
function RetainingWallProfile(Run,PortalY,TerrainY,RoadY:Single;
  out CapY,Taper:Single):Boolean;
procedure RetainingWalls(Mesh:TMesh;const Tubes:TBridgeSpecArray;
  Index,Outlet:Integer;PortalY,Wing,Slab:Single;const Style:TTunnelStyle;
  const Roads:TRoadCenterlineSegArray;const Grades:TJunctionGrades;
  Sampler:TTerrainSampler;Projection:TLocalProjection;var Medians:TMedianEdges;
  Surface:TGroundSurfaceQuery);

implementation

uses Osm3dLandmarkMesh, Osm3dLandmarks, Osm3dRoadSurface, Osm3dTunnelVerges;

const Up:TVector3=(X:0;Y:1;Z:0);

function TunnelFinish(WayId:Int64):TTunnelStyle;
begin
  Result.Portal:=$c5c0b3;
  Result.Lining:=$cec2ae;
  Result.Base:=$595955;
  Result.Lamp:=$fff3d2;
  Result.Spacing:=7.8;
  LookupTunnelFinish(WayId,Result.Portal,Result.Lining,Result.Lamp,Result.Spacing);
end;

function MotorTunnel(const Tube:TBridgeSpec; out Style:TTunnelStyle):Boolean;
begin
  Style:=Default(TTunnelStyle);
  Result:=(Tube.TunnelHeadroom<=0) and (Tube.Width>=TUNNEL_LINING_MIN_WIDTH) and
    (Length(Tube.Center)>1) and (Length(Tube.AccumLen)=Length(Tube.Center)) and
    ((Tube.AccumLen[High(Tube.AccumLen)]>=27) or Tube.TunnelJoint[0] or Tube.TunnelJoint[1]);
  if Result then Style:=TunnelFinish(Tube.WayId);
end;

function SectionPoint(const X:TXZ;Y:Single):TVector3;inline;
begin
  Result:=Vector3(Single(X.X),Y,Single(X.Z));
end;

procedure EmitLining(Mesh:TMesh;const S:TBridgeSpec;const L,R:TXZArray;
  Height:Single;const Style:TTunnelStyle;GallerySide:Integer);
var M:TPlacedMesh;
    I,J,Side,Count:Integer;
    G0,G1,A,B,C,D,V0,V1,U0,U1,F,X,P,Q:TVector3;
    Run,Offset,T,Shift,H,Half:Single;
  procedure Strip(Y0,Y1,Project:Single;Color:Cardinal;Kind:Integer);
  begin
    M.Face(A+Up*Y0+U0*Project,B+Up*Y0+U1*Project,B+Up*Y1+U1*Project,
      A+Up*Y1+U0*Project,F,Color,Kind,Count,1);
  end;
begin
  if (Mesh=nil) or (Style.Spacing<=0) then Exit;
  M.Init(Mesh,Vector3(0,0,0),Vector3(0,0,1));
  H:=Height;
  for I:=0 to High(S.Center)-1 do begin
    Run:=S.AccumLen[I+1]-S.AccumLen[I];
    if Run<0.001 then Continue;
    G0:=SectionPoint(L[I],S.CenterY[I]);
    G1:=SectionPoint(L[I+1],S.CenterY[I+1]);
    V0:=SectionPoint(R[I],S.CenterY[I])-G0;
    V1:=SectionPoint(R[I+1],S.CenterY[I+1])-G1;
    if (V0.Length<2) or (V1.Length<2) then Continue;
    Count:=Max(1,Round(Run/2.5));
    M.Face(G0+Up*H,G1+Up*H,G1+V1+Up*H,G0+V0+Up*H,-Up,$877963,
      ARCH_SOFFIT,Count,1);
    for Side:=0 to 1 do begin
      A:=G0+V0*Side; B:=G1+V1*Side;
      U0:=V0.Normalize*(1-2*Side);
      U1:=V1.Normalize*(1-2*Side);
      F:=(U0+U1).Normalize;
      Strip(-0.3,0.64,0,Style.Base,0);
      if Side<>GallerySide then Strip(0.64,H-0.44,0,Style.Lining,ARCH_LINING);
      Strip(H-0.44,H,0,$847765,ARCH_LINING);
      { A raised walkway, a continuous light-coloured edge and a conduit
        connect successive sections, even through changes of curvature. }
      Strip(-0.28,0.22,0.44,$908776,0);
      M.Face(A+0.22*Up,B+0.22*Up,B+0.22*Up+0.44*U1,
        A+0.22*Up+0.44*U0,Up,$a59f92);
      Strip(0.59,0.69,0.035,$d4c397,0);
      C:=A+U0*0.12+Up*(H-0.48);
      D:=B+U1*0.12+Up*(H-0.48);
      M.Member(C,D,Up,0.14,0.21,$584f45);
      Shift:=Min(1.76,S.Width*0.21);
      C:=A+U0*Shift+Up*(H-0.082);
      D:=B+U1*Shift+Up*(H-0.082);
      M.Member(C,D,Up,0.15,0.42,$4d473e);
      { Derive stationing from arc length, never from the tessellation.
        A fixture has one owner even if the supporting section is short. }
      J:=Ceil((S.AccumLen[I]-1.7)/Style.Spacing);
      Offset:=1.7+J*Style.Spacing-S.AccumLen[I];
      while Offset<Run do begin
        T:=Max(0,Offset/Run);
        if GallerySide<0 then begin
          X:=A+(B-A)*T;
          F:=(U0+(U1-U0)*T).Normalize;
          P:=X+F*0.12+Up*0.22;
          Q:=X+F*0.12+Up*(H-0.47);
          M.Member(P,Q,Vector3(F.Z,0,-F.X),0.38,0.28,$b2a48a);
        end;
        X:=C+(D-C)*T;
        Half:=Min(1.13,Min(S.AccumLen[I]+Offset,
          S.AccumLen[High(S.AccumLen)]-S.AccumLen[I]-Offset));
        if Half>0.18 then begin
          F:=(D-C).Normalize*Half;
          M.Member(X-F-Up*0.094,X+F-Up*0.094,Up,0.092,0.344,Style.Lamp,ARCH_LUMINAIRE);
        end;
        Offset+=Style.Spacing;
      end;
    end;
  end;
end;

procedure DressPortal(Mesh:TMesh;const Center,Outward:TVector3;
  HalfWidth,Wing,Height,Top:Single; const Style:TTunnelStyle);
var M:TPlacedMesh;
    W,H,X,A,B:Single;I,N:Integer;
begin
  M.Init(Mesh,Center,Outward);
  H:=Top-Center.Y;
  W:=HalfWidth+Wing;
  if (W<=HalfWidth) or (H<Height+0.27) then Exit;
  { Project slightly beyond the headwall. The portal splayed sides remain
    load-bearing geometry even in the low-detail material fallback. }
  M.Panel(-W,0,-HalfWidth,H-0.26,0.046,Style.Portal,ARCH_CLADDING,1,6);
  M.Panel(HalfWidth,0,W,H-0.26,0.046,Style.Portal,ARCH_CLADDING,1,6);
  M.Panel(-HalfWidth,Height,HalfWidth,H-0.26,0.046,Style.Portal);
  M.Box(-W,Height,-0.01,W,Min(H-0.27,Height+0.38),0.18,Style.Portal);
  M.Box(-W,H-0.31,0.06,W,H+0.055,0.245,$777570);
  M.Box(-W,Height-0.026,-0.01,W,Height+0.067,0.21,$716c63);
  if H>Height+0.87 then
    M.Box(-W,H-0.49,0.029,W,H-0.32,0.15,$534f46);
  N:=Max(2,Round(2*W/2.25));
  for I:=1 to N-1 do begin
    X:=-W+I*(2*W/N);
    A:=Height+0.38;
    if Abs(X)>HalfWidth+0.05 then A:=0;
    M.Panel(X-0.019,A,X+0.019,Max(A,H-0.31),0.073,$766e60);
  end;
  for I:=0 to 1 do begin
    if I=0 then begin A:=-W; B:=-HalfWidth end
    else begin A:=HalfWidth; B:=W end;
    M.Box(A,0,0.02,B,0.69,0.12,Style.Base);
    X:=HalfWidth+Min(0.24,Wing*0.46);
    if I=0 then X:=-X;
    M.Box(X-0.105,0.7,0.04,X+0.105,Height,0.15,Style.Portal);
  end;
end;


function RetainingWallProfile(Run,PortalY,TerrainY,RoadY:Single;
  out CapY,Taper:Single):Boolean;
const
  { Terminate at the last full coping course, with clearance for the
    crossfall of the adjacent kerb. A wafer-thin continuation otherwise
    alternates above and below the finished verge and into the road. }
  MinCourse = 0.18;
begin
  CapY:=PortalY+(TerrainY+0.38-PortalY)*EnsureRange(Run/18,0.0,1.0);
  Taper:=Min(EnsureRange((TUNNEL_WALL_RUN-Run)/9,0.0,1.0),
    Max(EnsureRange((CapY-RoadY)/0.82,0.0,1.0),EnsureRange((15-Run)/8,0.0,1.0)));
  Result:=(CapY-RoadY)*Taper>=MinCourse
end;

procedure RetainingWalls(Mesh:TMesh;const Tubes:TBridgeSpecArray;
  Index,Outlet:Integer;PortalY,Wing,Slab:Single;const Style:TTunnelStyle;
  const Roads:TRoadCenterlineSegArray;const Grades:TJunctionGrades;
  Sampler:TTerrainSampler;Projection:TLocalProjection;var Medians:TMedianEdges;
  Surface:TGroundSurfaceQuery);
const
  Apron = 0.32;
type
  TEdge = record
    Foot,Top,Outer,OuterFoot,Shelf:TVector3;
    Verge:TUpperVerge;
  end;
var
  M:TPlacedMesh;
  S:^TBridgeSpec;
  I,J,K,B,First,Inner,Link,Side,Step,Best,Degree,Segments,MaxSteps:Integer;
  Node,Last:Int64;
  Origin,V,Dir,Right,NextDir,BestDir,P,Start,Sep:TVector3;
  R,Run,Lip,T,Width,BestScore,Score,H,Earth,CapY,LengthM,GradeT:Single;
  Median:array[0..1] of Integer;
  Gap:array[0..1] of Single;
  EdgeBase:Integer;
  Adj:TVector3;
  Prev,Curr:array[0..1] of TEdge;
  Upper:TUpperWays;

  procedure Edge(var E:TEdge;K:Integer;const C,Normal:TVector3;Half,Cap,Taper:Single);
  var N:TVector3;DY,Inset:Single;
  begin
    N:=Normal*(2*K-1);
    DY:=Max(0.0,Cap-C.Y);
    { Anchor the back to the shoulder. At a live cut, line the inside
      edge of the service kerb so the triangulated upper roadway cannot
      break through. The centre divider has no side road. }
    if Median[K]>=0 then begin
      DY:=Min(DY,0.78);Inset:=TUNNEL_WALL_TOE;
    end else Inset:=TUNNEL_WALL_TOE+TUNNEL_WALL_BATTER*Min(1.0,DY*Taper);
    E.Foot:=C+N*(Half-Inset)-Up*0.68;
    E.Top:=C+N*(Half-Inset)+Up*(DY*Taper);
    E.Outer:=E.Top+N*(Apron+Inset-TUNNEL_WALL_TOE);
    E.OuterFoot:=E.Foot+N*(Apron+Inset-TUNNEL_WALL_TOE);
    E.Shelf:=E.OuterFoot-N*0.045+Up*(0.68+0.38*DY*Taper);
    E.Verge:=Default(TUpperVerge);
    if (Median[K]<0) and (Length(Upper)>0) then begin
      E.Verge:=UpperVerge(Surface,Upper,E.Outer,N,C.Y);
      if E.Verge.Valid then begin
        E.Top.Y:=Max(E.Top.Y,E.Verge.Back.Y+0.36);
        E.Outer.Y:=E.Top.Y;
      end;
    end;
  end;

  { Intersect station ranges of the two ACTUAL kerb polylines. Endpoint
    offsets, grade and sample spacing can all differ. Emit a single stone
    bed in the overlap, never a slab wider than the opposing parapet. }
  procedure MedianBed(K:Integer;const A,D:TEdge;const N:TVector3);
  var
    F,B,C,U,V,S0,S1,T0,T1:TVector3;
    Run,L,H,Lo,Hi,X0,X1:Single;
    J,Q:Integer;
  begin
    if Median[K]<0 then Exit;
    Q:=EdgeBase+K;
    with Medians[Q] do begin
      if Count=0 then begin
        SetLength(Points,16);Points[0]:=A.Shelf;Count:=1;Other:=Median[K]
      end;
      if Count=Length(Points) then SetLength(Points,Count*2);
      Points[Count]:=D.Shelf;Inc(Count)
    end;
    F:=D.Shelf-A.Shelf;F.Y:=0;Run:=F.Length;
    if Run<0.08 then Exit;
    F:=F*(1/Run);
    with Medians[Median[K]] do begin
      if (Count<2) or (Other<>Q) then Exit;
      for J:=1 to Count-1 do begin
        B:=Points[J-1];C:=Points[J];
        L:=TVector3.DotProduct(B-A.Shelf,F);
        H:=TVector3.DotProduct(C-A.Shelf,F);
        Lo:=Max(0.0,L);Hi:=Min(Run,H);
        if (Hi-Lo<0.002) or (H-L<0.05) then Continue;
        U:=D.Shelf-A.Shelf;V:=C-B;
        S0:=A.Shelf+U*(Lo/Run);S1:=A.Shelf+U*(Hi/Run);
        T0:=B+V*((Lo-L)/(H-L));T1:=B+V*((Hi-L)/(H-L));
        X0:=TVector3.DotProduct(T0-S0,N);X1:=TVector3.DotProduct(T1-S1,N);
        if (Min(X0,X1)<0.02) or (Max(X0,X1)>5.0) or
           (Abs(T0.Y-S0.Y)>1.2) or (Abs(T1.Y-S1.Y)>1.2) then Continue;
        M.Face(S0,S1,T1,T0,Up,$78736b,ARCH_CLADDING,Max(1,Round((Hi-Lo)/1.8)),1)
      end
    end
  end;

  procedure Connect(const A,D:TEdge;const Toward:TVector3);
  var BaseA,BaseD,CapA,CapD:TVector3;H0,H1:Single;Count:Integer;
  begin
    if (D.Foot-A.Foot).Length<0.08 then Exit;
    H0:=A.Top.Y-A.Foot.Y;
    H1:=D.Top.Y-D.Foot.Y;
    BaseA:=A.Foot+Up*Min(1.34,H0*0.74);
    BaseD:=D.Foot+Up*Min(1.34,H1*0.74);
    CapA:=A.Top-Up*Min(0.15,H0*0.18);
    CapD:=D.Top-Up*Min(0.15,H1*0.18);
    Count:=Max(1,Round((D.Foot-A.Foot).Length/2.34));
    M.Face(A.Foot,D.Foot,BaseD,BaseA,Toward,Style.Base);
    M.Face(BaseA,BaseD,CapD,CapA,Toward,Style.Portal,ARCH_CLADDING,Count,
      Max(1,Round((H0+H1)*0.43)));
    M.Face(CapA,CapD,D.Top,A.Top,Toward,$898681);
    M.Face(A.Top,D.Top,D.Outer,A.Outer,Up,$a7a59f);
    M.Face(A.OuterFoot,D.OuterFoot,D.Outer,A.Outer,-Toward,$948f86);
    EmitVergeRun(M,Surface,Upper,A.Verge,D.Verge);
  end;

  { A narrow gap can extend behind the headwall, outside the wing
    of the overhead slab. Continue the same cross section along that
    wing, with no change to the roof, roadway or headroom. }
  procedure BesideSlab(K:Integer);
  var A,D:TUpperVerge;Base,N:TVector3;J,Count:Integer;
  begin
    if (Median[K]>=0) or (Length(Upper)=0) or (Surface=nil) or
       (Slab<0.1) or (Wing<0.1) then Exit;
    N:=Right*(2*K-1);
    Base:=Origin+N*(Width+Wing);Base.Y:=PortalY;
    A:=UpperVerge(Surface,Upper,Base,N,Origin.Y);
    Count:=Max(1,Ceil(Slab/3.5));
    for J:=1 to Count do begin
      D:=UpperVerge(Surface,Upper,Base-Dir*(Slab*J/Count),N,Origin.Y);
      EmitVergeRun(M,Surface,Upper,A,D);
      A:=D
    end;
    if A.Valid then
      M.Face(A.Back,A.Kerb,A.Kerb-Up*(A.Kerb.Y-Origin.Y+0.12),
        A.Back-Up*(A.Back.Y-Origin.Y+0.12),-Dir,$807b74)
  end;

  procedure WallEnds;
  var K:Integer;
  begin
    for K:=0 to 1 do with Prev[K] do
      if Top.Y>Foot.Y+0.69 then
        M.Face(Foot,OuterFoot,Outer,Top,Dir,$8c877f);
  end;

begin
  if (Length(Roads)=0) or (Length(Grades)=0) or (Sampler=nil) or
     (Projection=nil) then Exit;
  S:=@Tubes[Index];
  Upper:=LookupTunnelUpperWays(S^.WayId);
  Node:=S^.EndNodes[Outlet];
  if (Node<=0) or S^.TunnelJoint[Outlet] then Exit;
  First:=Outlet*High(S^.Center);
  Inner:=First+1-2*Outlet;
  Origin:=SectionPoint(S^.Center[First],S^.CenterY[First]);
  V:=SectionPoint(S^.Center[Inner],Origin.Y);
  Lip:=(Origin-V).Length;
  if Lip<0.01 then Exit;
  Dir:=(Origin-V).Normalize;
  M.Init(Mesh,Origin,Dir);
  Right:=Vector3(-Dir.Z,0,Dir.X);
  Width:=S^.Width*0.5;
  EdgeBase:=4*Index+2*Outlet;
  for K:=0 to 1 do begin Median[K]:=-1;Gap[K]:=1e6 end;
  { A low divider between the two opposing mouths. Never erect a tall
    retaining wall along the open median between paired approaches. }
  for I:=0 to High(Tubes) do if (I<>Index) and (Length(Tubes[I].Center)>1) then
    for J:=0 to 1 do begin
      K:=J*High(Tubes[I].Center);
      Sep:=SectionPoint(Tubes[I].Center[K],Origin.Y)-Origin;
      if Abs(TVector3.DotProduct(Sep,Dir))>14 then Continue;
      R:=TVector3.DotProduct(Sep,Right);
      if (Abs(R)>Width*0.9) and (Abs(R)<Width+0.5*Tubes[I].Width+4.5) and
         (Abs(Tubes[I].CenterY[K]-Origin.Y)<2.2) then begin
      Side:=Ord(R>0);
      Adj:=SectionPoint(Tubes[I].Center[K],0)-SectionPoint(Tubes[I].Center[K+1-2*J],0);
      if (Abs(R)>=Gap[Side]) or (Adj.Length<0.01) or
         (TVector3.DotProduct(Adj,Dir)<0.94*Adj.Length) then Continue;
      Gap[Side]:=Abs(R);
      Median[Side]:=4*I+2*J+1-Side
    end;
    end;
  for Side:=0 to 1 do begin
    Edge(Prev[Side],Side,Origin,Right,Width,PortalY,1);
    BesideSlab(Side)
  end;
  Last:=-1;
  Run:=-Lip;
  Start:=V;
  for Segments:=0 to 19 do begin
    Best:=-1;BestScore:=0.75;Degree:=0;
    for Link:=0 to Min(High(Roads),High(Grades)) do with Roads[Link] do begin
      if (Link=Last) or IsBridge or (Width<4.75) then Continue;
      if Traffic.NodeA=Node then begin
        NextDir:=Vector3(X1-X0,0,Z1-Z0);
        if Sqr(X0-Start.X)+Sqr(Z0-Start.Z)>1 then Continue
      end else if Traffic.NodeB=Node then begin
        NextDir:=Vector3(X0-X1,0,Z0-Z1);
        if Sqr(X1-Start.X)+Sqr(Z1-Start.Z)>1 then Continue
      end else Continue;
      Inc(Degree);
      if (NextDir.Length<0.01) or (Length(Grades[Link])<2) then Continue;
      NextDir:=NextDir.Normalize;
      Score:=TVector3.DotProduct(Dir,NextDir)-
        0.08*Abs(Width-S^.Width)/S^.Width;
      if Score>BestScore then begin
        Best:=Link;BestScore:=Score;BestDir:=NextDir
      end;
    end;
    if (Best<0) or ((Segments>0) and (Degree>1)) then Break;
    Dir:=BestDir;
    Right:=Vector3(-Dir.Z,0,Dir.X);
    I:=Best;
    Step:=1;
    if Roads[I].Traffic.NodeB=Node then Step:=-1;
    MaxSteps:=High(Grades[I]);
    LengthM:=Hypot(Roads[I].X1-Roads[I].X0,Roads[I].Z1-Roads[I].Z0);
    for J:=1 to MaxSteps do begin
      T:=J/MaxSteps;
      R:=Run+T*LengthM;
      if R<0.1 then Continue;
      if Step>0 then B:=J else B:=MaxSteps-J;
      GradeT:=B/MaxSteps;
      P:=Start+Dir*(T*LengthM);
      Earth:=Sampler.SampleAtXZ(Projection,P.X,P.Z);
      H:=JunctionHeight(Grades,I,GradeT,Earth);
      if IsNan(H) or IsNan(Earth) then Exit;
      P.Y:=H;
      Width:=RoadWidthAt(Roads[I].Surface,Roads[I].Width,GradeT)*0.5;
      if (Width<2.1) or (Width>S^.Width*0.87) then begin WallEnds;Exit end;
      if not RetainingWallProfile(R,PortalY,Earth,H,CapY,T) then begin
        WallEnds;Exit
      end;
      for Side:=0 to 1 do begin
        Edge(Curr[Side],Side,P,Right,Width,CapY,T);
        Connect(Prev[Side],Curr[Side],Right*(1-2*Side));
        MedianBed(Side,Prev[Side],Curr[Side],Right*(2*Side-1));
        Prev[Side]:=Curr[Side];
      end;
    end;
    Last:=I;
    Run+=LengthM;
    Start:=Start+Dir*LengthM;
    if Step>0 then Node:=Roads[I].Traffic.NodeB else Node:=Roads[I].Traffic.NodeA;
    if Node<=0 then Break;
  end;
  WallEnds
end;

end.

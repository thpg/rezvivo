program InterchangeGeometryTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeomTerrain,
  Osm3dBankMesh,Osm3dGeomBuildings,Osm3dGaragePortals, Osm3dGeomMesh, Osm3dGeomRoads, Osm3dCarveGround, Osm3dCarveLattice, Osm3dGroundComposite,
  Osm3dAvenueJoins, Osm3dRoadSurface, Osm3dGeomFences, Osm3dBridgeDetails, Osm3dBridgeForks,
  Osm3dTrafficHeights, Osm3dVehicleData, Osm3dGeoTileGrid, Osm3dHeightmap,
  Osm3dOsmData, Osm3dJunctionGrades, Osm3dRailGrades, Osm3dRailPower,
  Osm3dGroundSurfaceQuery, Osm3dGeomTunnels,Osm3dTunnelClearance,Osm3dOsmIndex,
  Osm3dGeomBridges, Osm3dBridgeLevels, Osm3dBridgeWalkways, Osm3dRoadMarkings, Osm3dRailCrossings;

var Checks:Integer;
procedure Check(B:Boolean;const Why:string);
begin
  Inc(Checks);if not B then raise Exception.Create(Why)
end;
function Span(X0,Z0,X1,Z1,Y:Single;Layer:Integer):TBridgeSpec;
begin
  Result:=Default(TBridgeSpec);
  Result.Overpass:=True;Result.Layer:=Layer;Result.Width:=8;
  SetLength(Result.Center,2);SetLength(Result.CenterY,2);
  Result.Center[0].X:=X0;Result.Center[0].Z:=Z0;
  Result.Center[1].X:=X1;Result.Center[1].Z:=Z1;
  Result.CenterY[0]:=Y;Result.CenterY[1]:=Y;
  Result.Mat:=GROUND_MAT_ROAD_MAJOR
end;
procedure ValidateRamp(const S:TBridgeSpec);
var I:Integer;Run:Double;
begin
  Check(Length(S.Center)=Length(S.CenterY),'deck profile alignment');
  Check(Length(S.Center)=Length(S.AccumLen),'deck texture stations');
  for I:=1 to High(S.Center) do begin
    Run:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    Check((Run>0) and (Run<=8.001),'span sampled along the alignment');
    Check(Abs(S.CenterY[I]-S.CenterY[I-1])<=Run*0.0451,'bounded approach grade');
    Check(S.AccumLen[I]>S.AccumLen[I-1],'texture station must advance')
  end
end;
function RoadAtOrigin(Ctx:Pointer; X,Z:Single):Boolean;
begin Result:=Abs(X)>7 end;

procedure TestRailGrade;
var Grid:TGeoTileGrid;HM:THeightmap;Proj:TLocalProjection;
    B:TLatLonBox;Terrain:TTerrainSampler;I,J:Integer;
    R:TRailRibbons;Field:TRailGradeField;L,H,Old,Reverse:Single;
  procedure SetEnd(N:Integer;X:Single);
  begin
    with R[0].Edges[N] do begin
      Left.X:=X;Right.X:=X;Left.Z:=-1.63;Right.Z:=1.63;AccumLen:=N*480
    end
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  B:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(B.Center);
  HM:=THeightmap.Create(256,256,B);Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do
      HM[I,J]:=19+1.3*Sin((I-127.5)*0.16)+0.05*(J-127.5);
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    SetLength(R,1);SetLength(R[0].Edges,2);SetEnd(0,-240);SetEnd(1,240);
    Field:=BuildRailGrades(R,Terrain,Proj,-256,-128,32,16,8);
    Old:=0;
    for I:=-169 to 169 do begin
      L:=16;H:=21;
      Check(AdjustTrackHeight(Field,I,-0.79,L) and AdjustTrackHeight(Field,I,0.79,H),'grade at both rails');
      Check(Abs(H-L)<0.00005,'no unintentional cant');
      if I> -169 then Check(Abs(H-Old)<=0.0191,'smooth main track');
      Old:=H
    end;
    Reverse:=19;
    Check(not AdjustTrackHeight(Field,0,14,Reverse) and (Reverse=19),'track earthworks end at bank');
    SetEnd(0,240);SetEnd(1,-240);
    Field:=BuildRailGrades(R,Terrain,Proj,-256,-128,32,16,8);
    Check(AdjustTrackHeight(Field,169,0,Reverse) and (Abs(Old-Reverse)<0.0001),'symmetric along track');
    Field:=BuildRailGrades(R,Terrain,Proj,-256,-128,32,16,8,@RoadAtOrigin);
    H:=17;
    Check(not AdjustTrackHeight(Field,0,0,H) and (H=17),'road controls grade at crossing');
    Check(AdjustTrackHeight(Field,90,0,H) and (H>17),'track resumes beyond crossing')
  finally Terrain.Free;HM.Free;Proj.Free;Grid.Free end
end;
procedure TestRailPower(Equipped,Obstructed:Boolean;Deck:Single;Expected:Integer);
var Q:TGroundSurfaceQuery;M:TMesh;C:TGroundCompositeMesh;R:TRailRibbons;
    I,J,N:Integer;AA,BB,CC:TVector3;Positive:Boolean;
  procedure Rect(X0,Z0,X1,Z1,Y:Single;Mat:Integer);
  var P:array[0..3] of Integer;
    function Corner(X,Z:Single):Integer;
    begin
      Result:=C.AddCompVert(C.Pool.Add(Vector3(X,Y,Z),Vector3(0,1,0)),Vector2(0,0),1,Mat)
    end;
  begin
    P[0]:=Corner(X0,Z0);P[1]:=Corner(X0,Z1);P[2]:=Corner(X1,Z1);P[3]:=Corner(X1,Z0);
    C.AppendTriangle(P[0],P[1],P[2],1);C.AppendTriangle(P[2],P[3],P[0],1)
  end;
begin
  M:=nil;Q:=nil;C:=TGroundCompositeMesh.Create;
  try
    SetLength(R,1);SetLength(R[0].Edges,2);R[0].WayId:=456;
    R[0].Overhead:=Equipped;
    for I:=0 to 1 do with R[0].Edges[I] do begin
      Left.X:=50*I-25;Right.X:=Left.X;Left.Z:=1.6;Right.Z:=-1.6;AccumLen:=50*I
    end;
    Rect(-27,-1.6,27,1.6,12,GROUND_MAT_ROAD_RAILWAY);
    J:=GROUND_MAT_GRASS;
    if Obstructed then J:=GROUND_MAT_ROAD_FOOTWAY;
    Rect(-27,-8,27,-1.6,12,J);Rect(-27,1.6,27,8,12,J);
    Rect(-7,-8,7,8,Deck,GROUND_MAT_ROAD_MAJOR);
    Q:=TGroundSurfaceQuery.Create(C);
    N:=AppendRailPower(R,Q,nil,M);
    Check(N=Expected,'overhead line mast count');
    if Expected=0 then begin Check(M=nil,'no dangling conductors');Exit end;
    Check((M<>nil) and (M.CurrentOsmId=0),'restore mesh owner');
    Positive:=False;
    for I:=0 to M.TriangleCount-1 do begin
      AA:=M.VertexAt[M.IndexAt[3*I]].Position;
      BB:=M.VertexAt[M.IndexAt[3*I+1]].Position;
      CC:=M.VertexAt[M.IndexAt[3*I+2]].Position;
      Check(TVector3.CrossProduct(BB-AA,CC-AA).Length>0.000001,'nondegenerate wire geometry');
      Check(M.VertexAt[M.IndexAt[3*I]].OsmId=456,'source railway owner');
      if Min(AA.X,Min(BB.X,CC.X))*Max(AA.X,Max(BB.X,CC.X))<0 then begin
        Check((AA.Y>17.75) and (AA.Y<Deck-1),'contact line between railway and road');
        Positive:=True
      end
    end;
    Check(Positive,'contact line continues through the span')
  finally M.Free;Q.Free;C.Free end
end;
procedure TestOpposingPavement;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;Roads:TRoadCenterlineSegArray;Grades:TJunctionGrades;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J,Pass:Integer;W:TOSMWay;
    Y:array[0..2] of Single;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19+(I-127.5)*0.15;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    SetLength(B,0);SetLength(Roads,3);
    for I:=0 to 2 do with Roads[I] do begin
      WayId:=100+I;Width:=17.1;
      W:=TOSMWay.Create(WayId);W.Tags.Add('highway','primary');W.Tags.Add('oneway','yes');
      Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
      Traffic.NodeA:=20+2*I;Traffic.NodeB:=21+2*I;
      SetLength(W.NodeRefs,2);W.NodeRefs[0]:=Traffic.NodeA;W.NodeRefs[1]:=Traffic.NodeB;
      DS.AddWay(W)
    end;
    { No ramps, forks or junctions. Reverse which way has the lower ID.
      Only the two ribbons sharing asphalt need to agree on their grade. }
    for Pass:=0 to 1 do begin
      for I:=0 to 2 do with Roads[I] do begin
        X0:=7.65*(2*((I+Pass) mod 2)-1);
        Z0:=120*Sign(X0);
        if I=2 then X0:=64;
        X1:=X0;Z1:=-Z0;
        Y[I]:=Terrain.SampleAtXZ(Proj,X0,0)
      end;
      Check(Abs(Y[0]-Y[1])>0.6,'reference hillside is steep enough');
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      for J:=1 to 9 do begin
        Check(Abs(JunctionHeight(Grades,0,J/10,Y[0])-
          JunctionHeight(Grades,1,1-J/10,Y[1]))<0.16,'shared central pavement changes level');
        Check(Abs(JunctionHeight(Grades,2,J/10,Y[2])-Y[2])<0.001,'detached carriageway pulled to median')
      end;
      Roads[1].Z0:=Roads[0].Z0;Roads[1].Z1:=Roads[0].Z1;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(Abs(JunctionHeight(Grades,0,0.5,Y[0])-Y[0])<0.001,'unrelated same-way grade altered')
    end
  finally Terrain.Free;HM.Free;Proj.Free;DS.Free;Grid.Free end
end;
function SlopingAvenue(Context:Pointer; X,Z:Single; Owner:Int64; out Height:Single):Boolean;
begin
  Height:=150+X*0.06;
  if Owner=2 then Height:=Height-0.1;
  Result:=(Context=nil);
end;
procedure TestAvenueJoins;
var A,B,C,D,X,Y,Z:TRoadCenterlineSeg;Plan,Reverse:TAvenueJoin;I:Integer;
    S:TRoadCenterlineSegArray;G:TAvenueGrades;H:Single;
  function Arm(Id,First,Last:Int64;X0,Z0,X1,Z1,W:Single):TRoadCenterlineSeg;
  begin
    Result:=Default(TRoadCenterlineSeg);Result.WayId:=Id;
    Result.X0:=X0;Result.Z0:=Z0;Result.X1:=X1;Result.Z1:=Z1;Result.Width:=W;
    Result.Traffic.NodeA:=First;Result.Traffic.NodeB:=Last;
    Result.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
    Result.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;
  end;
  procedure Ordered(const Strip:TRibbonEdgePointArray);
  var J:Integer;
  begin
    Check(Length(Strip)>=2,'missing junction strip');
    for J:=0 to High(Strip) do begin
      Check(Strip[J].Right.Z<Strip[J].Left.Z-0.1,'inverted junction strip');
      if J<>0 then Check((Strip[J].Right.X>Strip[J-1].Right.X+0.05) and
        (Strip[J].Left.X>Strip[J-1].Left.X+0.05),'folded join')
    end
  end;
begin
  A:=Arm(1,11,12,-30,1,0,0,17.1);
  B:=Arm(2,12,13,0,0,25,0,10.5);
  C:=Arm(3,12,14,0,0,30,4.8,7.5);
  D:=Default(TRoadCenterlineSeg);
  Check(BuildAvenueJoin(A,B,C,26,Plan),'missing diverging join');
  Ordered(Plan.Seam);Ordered(Plan.Shoulders[0]);Ordered(Plan.Shoulders[1]);
  Check(Plan.Shoulders[0][High(Plan.Shoulders[0])].Left.Z>7,'lane cut back through ramp');
  Check(Plan.Shoulders[1][High(Plan.Shoulders[1])].Right.Z> -5.25,'join extends outside through lane');
  X:=Arm(1,12,11,0,0,-30,1,17.1);Y:=Arm(2,13,12,25,0,0,0,10.5);
  Z:=Arm(3,14,12,30,4.8,0,0,7.5);
  Check(BuildAvenueJoin(Y,X,Z,26,Reverse),'missing merging join');
  for I:=0 to High(Plan.Shoulders[0]) do
    Check(Abs(Plan.Shoulders[0][I].Left.Z-Reverse.Shoulders[0][I].Left.Z)<0.001,'asymmetric merge');
  Check(BuildAvenueJoin(A,B,D,20,Plan),'ordinary lane change');
  Check(not BuildAvenueJoin(A,B,Z,20,Plan),'inbound ramp covered on split');
  C.Traffic.Layer:=1;
  Check(not BuildAvenueJoin(A,B,C,20,Plan),'joined two layers');
  C.Traffic.Layer:=0;C.Traffic.Flags:=C.Traffic.Flags or TRAFFIC_TUNNEL;
  Check(not BuildAvenueJoin(A,B,C,20,Plan),'paved a tunnel');
  B.Surface.WidthStart:=12;
  Check(not BuildAvenueJoin(A,B,D,20,Plan),'overrode measured width');
  B.Surface.WidthStart:=0;B.X1:=3;
  Check(not BuildAvenueJoin(A,B,D,20,Plan),'overran a short arm');
  B.X1:=25;B.Z1:=15;
  Check(not BuildAvenueJoin(A,B,D,20,Plan),'paved a sharp bend');
  B.Z1:=0;B.Traffic.NodeA:=42;
  Check(not BuildAvenueJoin(A,B,D,20,Plan),'unrelated endpoints joined');
  SetLength(S,3);SetLength(G,1);
  S[0]:=Arm(1,11,12,0,0,24,0,17.1);
  S[1]:=Arm(1,12,13,24,0,48,0,17.1);
  S[2]:=Arm(2,14,15,48,-16,0,-16,17.1);
  Check(FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0]),'shared cross-section');
  for I:=-24 to 8 do begin
    H:=151.9;ApplyAvenueGrade(G,19.5,I,H);
    Check(Abs(H-151.12)<0.001,'U-turn has its own grade');
  end;
  H:=150;ApplyAvenueGrade(G,19.5,26,H);
  Check(H=150,'outside bank moved');
  ApplyAvenueGrade(G,0,0,H);
  Check(H=150,'junction endpoint moved');
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,@H,G[0]),'measured road modified');
  SetLength(S,4);S[3]:=Arm(1,13,16,48,0,168,12,17.1);
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0]),'graded around a bend');
  Check(FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0],13),'bounded straight portion rejected');
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0],17),'missing node ignored');
  SetLength(S,3);
  S[2].Traffic.Layer:=1;
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0]),'grade shared across layers');
  S[2]:=Arm(2,14,15,48,-20,0,-20,17.1);
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0]),'grade shared across island');
  S[2]:=Arm(2,14,15,0,-16,48,-16,17.1);
  Check(not FitAvenueGrade(S,1,2,@SlopingAvenue,nil,G[0]),'same direction merge graded as U-turn');
  S[2]:=Arm(2,11,15,0,0,4,0.6,4);
  Check(FitExitGrade(S,1,2,11,@SlopingAvenue,nil,G[0]),'same-level turning lane');
  H:=150;ApplyAvenueGrade(G,12,8,H);
  Check(Abs(H-150.72)<0.001,'exit corner has an independent step');
  H:=150;ApplyAvenueGrade(G,12,-7,H);
  Check(H=150,'opposite road lifted at exit');
  Check(not FitExitGrade(S,1,2,12,@SlopingAvenue,nil,G[0]),'unconnected exit accepted');
  Check(not FitExitGrade(S,1,2,11,@SlopingAvenue,@H,G[0]),'recorded grade changed');
  S[2].Traffic.Layer:=-1;
  Check(not FitExitGrade(S,1,2,11,@SlopingAvenue,nil,G[0]),'exit at another level');
  S[2]:=Arm(2,11,16,0,0,0,6,4);
  Check(not FitExitGrade(S,1,2,11,@SlopingAvenue,nil,G[0]),'side street treated as exit')
end;


procedure TestJoinedApproaches;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;R:TRoadCenterlineSegArray;G:TJunctionGrades;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J,E,Pass,S:Integer;W:TOSMWay;
    Diff,FreeDiff:Single;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19+(I-127.5)*0.18;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    SetLength(B,2);SetLength(R,2);
    for I:=0 to 1 do with R[I] do begin
      WayId:=100+I;RibbonId:=500+I;Width:=10;
      W:=TOSMWay.Create(WayId);W.Tags.Add('highway','primary');W.Tags.Add('oneway','yes');
      Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
      Traffic.NodeA:=20+2*I;Traffic.NodeB:=21+2*I;
      SetLength(W.NodeRefs,2);W.NodeRefs[0]:=Traffic.NodeA;W.NodeRefs[1]:=Traffic.NodeB;
      DS.AddWay(W)
    end;
    for E:=0 to 1 do for Pass:=0 to 6 do begin
      for I:=0 to 1 do begin
        S:=2*I-1;
        B[I]:=Span(3*S,-E*40,3*S,(1-E)*40,19,1);
        B[I].ApproachWidth[E]:=10;B[I].WayId:=600+I;
        if E=0 then B[I].ApprStartWayId:=R[I].RibbonId
        else B[I].ApprEndWayId:=R[I].RibbonId;
        SetLength(B[I].Sections,2);
        B[I].Sections[0].OpenSide:=-S;
        with B[I].Sections[E] do begin Negative.X:=3*S-3;Positive.X:=3*S+3 end;
        with R[I] do begin
          X0:=3*S;X1:=X0;Z0:=0;Z1:=80*(2*E-1);Traffic.Layer:=0
        end
      end;
      B[0].JoinedTaper[E]:=Pass>=5;
      case Pass of
        0:B[1].Sections[0].OpenSide:=0;
        1:B[1].Sections[E].Negative.X:=0.8;
        2:R[1].Traffic.Layer:=1;
        3:B[1].CenterY[E]:=21;
        6:R[1].Traffic.Layer:=1
      end;
      G:=BuildJunctionGrades(R,B,DS,Terrain,Proj);
      Diff:=Abs(JunctionHeight(G,0,15/80,0)-JunctionHeight(G,1,15/80,0));
      case Pass of
        0:begin FreeDiff:=Diff;Check(FreeDiff>0.14,'separate approaches must retain the hillside') end;
        1,2:Check(Abs(Diff-FreeDiff)<0.001,'unrelated strips must not be joined');
        3:Check(Diff>0.14,'upper span pulled to lower one');
        4:Check(Diff<0.05,'step across a shared fork outside the deck');
        5:for I:=0 to 1 do for J:=1 to 5 do
          Check(Abs(JunctionHeight(G,I,5*J/80,0)-19)<=0.00028*Sqr(5*J)+0.001,
            'abrupt grade near a joined carriageway');
        6:Check(Abs(Diff-FreeDiff)<0.001,'slope changed across layers')
      end
    end
  finally Terrain.Free;HM.Free;Proj.Free;DS.Free;Grid.Free end
end;


procedure TestInsideJoint;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;Roads:TRoadCenterlineSegArray;Grades:TJunctionGrades;
    Ramps:TTunnelApproachSegArray;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J:Integer;AtJoin,FarY:Single;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    SetLength(B,2);
    B[0]:=Span(-40,0,0,0,22,1);B[1]:=Span(0,0,40,0,22,1);
    B[0].ApprStartWayId:=20;B[1].ApprEndWayId:=21;
    SetLength(Roads,1);
    with Roads[0] do begin
      Width:=8;WayId:=10;Traffic.Flags:=TRAFFIC_MOTOR;
      X0:=0;Z0:=-240;X1:=0;Z1:=240
    end;
    Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
    AtJoin:=JunctionHeight(Grades,0,0.5,19);
    FarY:=JunctionHeight(Grades,0,0,19);
    Check((AtJoin<=22-BRIDGE_ROAD_GAP_M+0.001) and (AtJoin>15),'clearance at the transverse joint of two decks');
    Check(Abs(FarY-19)<0.001,'no excavation on a distant road');
    { Sidewalk tangent to a road on its approach. Its cross-link leaves
      the cut gradually. Separate decks and parallel but detached walks
      have no such constraint. Motor levels stay independent of footways. }
    SetLength(Roads,3);
    for I:=0 to 1 do begin
      with Roads[1] do begin
        Width:=2.2;WayId:=103;X0:=5.0;X1:=5.0;
        Z0:=14+14*I;Z1:=28-14*I;
        Traffic.Layer:=0;Traffic.NodeA:=120+I;Traffic.NodeB:=121-I
      end;
      with Roads[2] do begin
        Width:=2.2;WayId:=104;X0:=5;X1:=9;Z0:=14;Z1:=14;
        Traffic.NodeA:=120;Traffic.NodeB:=125
      end;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(Abs(AtJoin-JunctionHeight(Grades,0,0.5,19))<0.0001,'pedestrian grade fed back to road');
      FarY:=JunctionHeight(Grades,0,254/480,19);
      Check((FarY<17.5) and (Abs(FarY-JunctionHeight(Grades,1,I,19))<0.01),
        'walk does not share the adjacent curb profile');
      Check(Abs(FarY-JunctionHeight(Grades,2,1,19))<0.45,'short cross-link too steep');
      Roads[1].Traffic.Layer:=1;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(Abs(19-JunctionHeight(Grades,1,I,19))<0.01,'independent sidewalk on another level');
      Roads[1].Traffic.Layer:=0;
      Roads[1].X0:=7;Roads[1].X1:=7;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(Abs(19-JunctionHeight(Grades,1,I,19))<0.01,'detached path beside embankment')
    end;
    SetLength(Roads,1);
    { A transverse street which stops just short of the slab. The safety
      margin alone does not make it an underpass. Reverse both directions. }
    for I:=0 to 1 do with Roads[0] do begin
      Z0:=7+I*26;Z1:=33-I*26;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(Abs(JunctionHeight(Grades,0,I,19)-19)<0.001,'T junction beside slab');
      if I=0 then Z0:=2 else Z1:=2;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
      Check(JunctionHeight(Grades,0,I,19)<16,'street actually enters the clearance envelope')
    end;
    Roads[0].Z0:=-240;Roads[0].Z1:=240;
    { A road almost at a true abutment should remain at the natural elevation. }
    Roads[0].X0:=-39.5;Roads[0].X1:=-39.5;
    Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
    Check(Abs(JunctionHeight(Grades,0,0.5,19)-19)<0.001,'no artificial cut beside real abutment');
    { A wide road continues straight off a subdivided bridge. Even the
      penultimate deck row can reach the approach through its clearance
      margin. Neither end is another road running UNDER the span. }
    SetLength(B,1);
    B[0]:=Span(-20,0,20,0,19,1);
    SetLength(B[0].Center,7);SetLength(B[0].CenterY,7);
    for I:=0 to 6 do begin
      B[0].Center[I].X:=(I-3)*20/3;B[0].Center[I].Z:=0;B[0].CenterY[I]:=19
    end;
    B[0].ApprStartWayId:=21;B[0].ApprEndWayId:=22;
    SetLength(Roads,2);
    for I:=0 to 1 do with Roads[I] do begin
      Width:=23;WayId:=21+I;Traffic.Flags:=TRAFFIC_MOTOR;
      X0:=(2*I-1)*20;Z0:=0;X1:=(2*I-1)*90;Z1:=0
    end;
    Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
    for I:=0 to 1 do for J:=0 to 14 do
      Check(Abs(JunctionHeight(Grades,I,J/14,19)-19)<0.001,
        'wide approach lowered by an interior deck row');
    { Two separated parallel roads do not require a two-level crossing. }
    SetLength(Roads,1);
    with Roads[0] do begin
      Width:=8;WayId:=73;X0:=-80;X1:=80;Z0:=10.7;Z1:=10.7
    end;
    Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj);
    Check(Abs(JunctionHeight(Grades,0,0.5,19)-19)<0.001,
      'avoid cutting parallel roads outside the bridge');
    SetLength(Roads,2);
    { A tunnel ending at a corner joins only its own surface way. }
    B:=nil;SetLength(Ramps,3);
    for I:=0 to 1 do with Roads[I] do begin
      Width:=8;WayId:=21+I;Traffic.Flags:=TRAFFIC_MOTOR;
      Traffic.NodeA:=500+2*I;Traffic.NodeB:=501+2*I;
      X0:=0;Z0:=0;X1:=(1-2*I)*130;Z1:=0
    end;
    Ramps[0].Seg.Traffic.NodeB:=500;Ramps[0].H1:=13;
    Ramps[0].Seg.X0:=-45;Ramps[0].Seg.Z0:=30;
    Ramps[1].Seg.Traffic.NodeA:=505;Ramps[1].H0:=12;
    Ramps[2].H0:=14;
    Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj,Ramps);
    Check((Length(Ramps)=2) and (Ramps[0].H0=12) and (Ramps[1].H0=14),
      'retain unknown and explicit trenches');
    Check(Abs(JunctionHeight(Grades,0,0,19)-13)<0.001,'linked tunnel outlet');
    Check(Abs(JunctionHeight(Grades,1,0,19)-19)<0.001,'unconnected road at portal');
    AtJoin:=13;
    for J:=1 to 25 do begin
      FarY:=JunctionHeight(Grades,0,J/26,19);
      Check(Abs(AtJoin-FarY)<0.415,'no step as real road bends away from trench');
      AtJoin:=FarY
    end;
    Check(Abs(AtJoin-19)<0.1,'portal grade reaches terrain');
    { On a short connecting way the difference between two fixed portals
      may exceed the usual grade. Distribute that unavoidable rise over the
      whole length, including the end intervals, in either direction. }
    SetLength(Roads,1);
    Roads[0].X1:=40;
    for I:=0 to 1 do begin
      Ramps:=nil;SetLength(Ramps,2);
      Ramps[0].Seg.Traffic.NodeB:=500;Ramps[0].H1:=13+5*I;
      Ramps[1].Seg.Traffic.NodeA:=501;Ramps[1].H0:=18-5*I;
      Ramps[1].Seg.X0:=40;
      Grades:=BuildJunctionGrades(Roads,B,DS,Terrain,Proj,Ramps);
      for J:=0 to 8 do
        Check(Abs(JunctionHeight(Grades,0,J/8,19)-(13+5*I+(1-2*I)*5*J/8))<0.015,
          'short grade between opposing fixed approaches')
    end
  finally Terrain.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end
end;
procedure TestGradedLanding;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;R:TRoadCenterlineSegArray;F:TJunctionGrades;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J,D,M,E,H:Integer;AtRoad,AtTip:Single;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=TOSMDataset.Create;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    for D:=0 to 1 do for M:=0 to 1 do for E:=0 to 2 do begin
      B:=nil;R:=nil;SetLength(B,3);SetLength(R,2);
      B[0]:=Span(-80,0,80,0,19,1);
      B[0].BridgeName:='City bridge';B[0].WayId:=77;B[0].ApprEndWayId:=42;
      FitElevatedRoads(B);
      B[0].ExplicitDetails:=True;
      B[1]:=Span(20+D*66,5,86-D*66,5,18,1);
      with B[1] do begin
        Width:=2;Overpass:=False;WayId:=78;BridgeName:='City bridge';
        ExplicitDetails:=True;Details.WalkwayOf:=77;
        Mat:=GROUND_MAT_ROAD_FOOTWAY;
        BankNode[0]:=Center[0];BankNode[1]:=Center[1];EndNodes[1-D]:=101;
        if D=0 then ApprEndWayId:=43 else ApprStartWayId:=43
      end;
      B[2]:=Span(92,0,112,0,19+0.84*(2*M-1),1);
      B[2].ApprStartWayId:=42;
      TBridgeBuilder.JoinWalkways(B);
      Check(B[1].WalkApproach[1-D]=42,'walk goes past its parent abutment');
      Check(B[1].WalkApproach[D]=0,'no landing in the middle of the bridge');
      with R[0] do begin
        Width:=8;WayId:=42;Traffic.Flags:=TRAFFIC_MOTOR;
        X0:=80;X1:=92;Traffic.NodeA:=22;Traffic.NodeB:=23
      end;
      with R[1] do begin
        Width:=2;WayId:=43;Traffic.NodeA:=101;Traffic.NodeB:=102;
        X0:=86;Z0:=5;X1:=136;Z1:=5
      end;
      if E=1 then B[1].WalkApproach[1-D]:=999;
      if E=2 then begin
        { Outside a bend the walk may continue a little way past a fork. }
        R[0].X1:=84.6;
        B[2].Center[0].X:=84.6;B[2].CenterY[0]:=19+0.322*(2*M-1)
      end;
      F:=BuildJunctionGrades(R,B,DS,Terrain,Proj);
      AtRoad:=JunctionHeight(F,0,0.5,19);
      H:=High(B[1].CenterY);
      AtTip:=B[1].CenterY[H*(1-D)];
      if E=2 then Check(Abs(AtTip-19.14-0.42*(2*M-1))<0.001,'continue approach grade at a fork')
      else begin
        Check(Abs(AtRoad-19-0.42*(2*M-1))<0.015,'approach grade unaffected by walk');
        if E=0 then Check(Abs(AtTip-AtRoad-0.14)<0.001,'walk follows rising or falling bank')
        else Check(Abs(AtTip-19.14)<0.001,'unrelated road cannot pull down a walkway')
      end;
      Check(Abs(JunctionHeight(F,1,0,19)-AtTip)<0.001,'shared bank elevation');
      Check((Length(F[1])>1) and F[1][0].Abutment,'sidewalk abutment');
      AtTip:=0;
      for I:=1 to H do with B[1] do
        AtTip+=Hypot(Hypot(Center[I].X-Center[I-1].X,Center[I].Z-Center[I-1].Z),
          CenterY[I]-CenterY[I-1]);
      Check(Abs(B[1].AccumLen[H]-AtTip)<0.001,'recompute walk texture distance')
    end
  finally Terrain.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end
end;
procedure TestElevatedWalk;
var S:TBridgeSpecArray;I,J,R,Dir:Integer;
begin
  for Dir:=0 to 1 do for R:=0 to 1 do begin
    S:=nil;SetLength(S,4);
    S[0]:=Span(-80,0,80,0,28,1);
    S[0].BridgeName:='City bridge';S[0].WayId:=77;S[0].CenterY[1]:=32;
    FitElevatedRoads(S);
    for I:=1 to 3 do begin
      S[I]:=Span(-80+(I-1+Dir)*80,5,-80+(I-Dir)*80,5,21,1);
      with S[I] do begin
        Overpass:=False;WayId:=200+I;Mat:=GROUND_MAT_ROAD_FOOTWAY;
        Width:=2;BridgeName:='City bridge';
        BankNode[0]:=Center[0];BankNode[1]:=Center[1];
        EndNodes[Dir]:=10+I;EndNodes[1-Dir]:=11+I;
        ApprStartWayId:=80;ApprEndWayId:=82;
        Center[Dir].X-=30;Center[1-Dir].X+=30
      end
    end;
    S[3]:=S[1];S[3].WayId:=210;S[3].BridgeName:='Separate walk';
    if R=1 then begin S[3]:=S[2];S[2]:=S[1];S[1]:=S[3];S[3].WayId:=210;S[3].Layer:=2 end;
    TBridgeBuilder.JoinWalkways(S);
    Check(S[3].CurbSign=0,'other name or layer not claimed');
    for I:=1 to 2 do with S[I] do begin
      Check((Length(Center)=11) and (CurbSign<>0),'walk follows road stations');
      if EndNodes[0]=12 then Check(ApprStartWayId=0,'no approach at walk joint');
      if EndNodes[1]=12 then Check(ApprEndWayId=0,'no reverse approach at walk joint');
      for J:=0 to High(Center) do begin
        Check(Abs(CurbEdge[J].Z-4)<0.001,'curb exactly meets edge');
        Check(Abs(Center[J].Z-5)<0.001,'walk outside road');
        Check(Abs(CenterY[J]-30.14-Center[J].X/40)<0.001,'curb inherits deck grade')
      end
    end;
    for J:=0 to High(S[0].Sections)-1 do
      Check(S[0].Sections[J].WalkNegative and not S[0].Sections[J].WalkPositive,
        'only the inner rail is removed')
  end
end;

procedure TestWalkOpening;
var S:TBridgeSpecArray;R:TRoadCenterlineSegArray;
    Mode,Dir,I,E,A,Row:Integer;P,Q:TXZ;
begin
  for Dir:=0 to 1 do for Mode:=0 to 6 do begin
    S:=nil;SetLength(S,4);
    S[0]:=Span(-80,0,80,0,35,1);
    S[0].BridgeName:='City bridge';S[0].WayId:=77;S[0].CenterY[1]:=39;
    FitElevatedRoads(S);
    for I:=1 to 3 do begin
      S[I]:=Span(-80+(I-1+Dir)*80,5,-80+(I-Dir)*80,5,21,1);
      with S[I] do begin
        Overpass:=False;WayId:=200+I;Mat:=GROUND_MAT_ROAD_FOOTWAY;
        Width:=2;BridgeName:='City bridge';
        BankNode[0]:=Center[0];BankNode[1]:=Center[1];
        EndNodes[Dir]:=10+I;EndNodes[1-Dir]:=11+I;
        ApprStartWayId:=80;ApprEndWayId:=82
      end
    end;
    S[1].Layer:=0;S[1].LayerMissing:=Mode<>1;
    S[3].Layer:=2;
    case Mode of
      2:S[3].EndNodes[0]:=11;
      3:S[2].BridgeName:='Other name';
      4:S[2].Mat:=GROUND_MAT_ROAD_CYCLEWAY;
      5:S[2].EndNodes[Dir]:=888;
      6:begin S[3].EndNodes[0]:=11;S[3].Layer:=1 end
    end;
    TBridgeBuilder.JoinWalkways(S);
    if not (Mode in [0,6]) then begin
      Check(S[1].Layer=0,'explicit, disconnected or ambiguous pedestrian layer');Continue
    end;
    Check((S[1].Layer=1) and (S[1].CurbSign<>0),'unambiguous pedestrian layer');
    Check(Length(S[1].Sections)=Length(S[1].Center),'prepared paired sidewalk sections');
    A:=(1-Dir)*High(S[1].Center);Row:=Dir*High(S[2].Center);
    if S[1].CurbSign>0 then begin P:=S[1].Sections[A].Negative;Q:=S[2].Sections[Row].Negative end
    else begin P:=S[1].Sections[A].Positive;Q:=S[2].Sections[Row].Positive end;
    Check((Abs(P.X-Q.X)<0.00001) and (Abs(P.Z-Q.Z)<0.00001) and
      (Abs(P.Z-6)<0.001),'shared outer deck edge');
    SetLength(R,1);
    for I:=0 to 7 do begin
      R[0]:=Default(TRoadCenterlineSeg);
      with R[0] do begin
        Traffic.NodeA:=12;Width:=2.2;Z0:=5;Z1:=9;
        case I of
          0:Traffic.Flags:=TRAFFIC_MOTOR;
          1:Traffic.Flags:=TRAFFIC_TUNNEL;
          2:Traffic.Flags:=TRAFFIC_BRIDGE;
          3:Traffic.NodeA:=55;
          4:Z1:=2;
          5:begin X1:=8;Z1:=5 end;
          6:IsBridge:=True;
          7:if Dir=1 then begin Traffic.NodeA:=15;Traffic.NodeB:=12;Z0:=9;Z1:=5 end
        end
      end;
      ConnectWalkEntrances(S,R);
      for E:=0 to 1 do with S[E+1] do begin
        A:=Abs(1-E-Dir);
        if I<7 then Check(WalkOpening[A]=0,'not a side entry')
        else begin
          Check(Abs(WalkHeight[A]-37.14)<0.001,'walk height at actual entrance');
          Check(Abs(WalkOpening[A]-1.28)<0.001,'opening follows side walk width');
          Check(WalkOpening[1-A]=0,'opposite bank remains intact')
        end
      end
    end
  end
end;

procedure TestLanding;
var S:TBridgeSpecArray;R,First,Last,I,M:Integer;
begin
  SetLength(S,2);
  for R:=0 to 1 do for M:=0 to 1 do begin
    S[1]:=Default(TBridgeSpec);
    S[0]:=Span(-80,0,80,0,19,1);
    S[0].BridgeName:='Central';S[0].WayId:=77;
    FitElevatedRoads(S);
    S[1]:=Span(-86+R*172,5,86-R*172,5,14,1);
    with S[1] do begin
      Width:=2; Overpass:=False;WayId:=78;BridgeName:='Central';
      Mat:=GROUND_MAT_ROAD_FOOTWAY;
      BankNode[0]:=Center[0];BankNode[1]:=Center[1];
      if M=1 then begin ApprStartWayId:=80;ApprEndWayId:=81 end;
    end;
    TBridgeBuilder.JoinWalkways(S);
    with S[1] do begin
      Check(CurbSign<>0,'landing beside a named deck');
      First:=R*High(Center);Last:=(1-R)*High(Center);
      Check((Abs(Center[First].X+80+6*M)<0.001) and (Abs(Center[Last].X-80-6*M)<0.001),
        'retain the original landing only at a connected approach');
      Check((Length(Center)=Length(AccumLen)) and (Length(Center)=Length(CenterY)) and
        (Length(Center)=Length(CurbEdge)),'synchronised walk cross-sections');
      for I:=0 to High(Center) do begin
        Check(Abs(CurbEdge[I].Z-4)<0.001,'consistent inner edge');
        Check(Abs(CenterY[I]-19.14)<0.001,'level terminal landing');
        if I>0 then Check(AccumLen[I]>AccumLen[I-1],'monotone path length')
      end
    end
  end
end;

procedure TestThroughDeck;
var D:TOSMDataset;P:TLocalProjection;S:TBridgeSpecArray;R:TOSMWay;
    I,J,Main,Arm,Dir,Merges:Integer;EndNode:Int64;Shared:Boolean;
begin
  D:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(55,37));
  try
    D.AddNode(TOSMNode.Create(10,P.Unproject(-45,0)));
    D.AddNode(TOSMNode.Create(11,P.Unproject(0,0)));
    D.AddNode(TOSMNode.Create(12,P.Unproject(48,0)));
    D.AddNode(TOSMNode.Create(13,P.Unproject(0,0)));
    R:=TOSMWay.Create(100);
    SetLength(R.NodeRefs,3);R.NodeRefs[0]:=10;R.NodeRefs[1]:=11;R.NodeRefs[2]:=12;
    D.AddWay(R);
    for Main:=0 to 1 do for Dir:=0 to 1 do for Shared:=False to True do begin
      Arm:=1-Main;SetLength(S,2);EndNode:=13;if Shared then EndNode:=11;
      S[Main]:=Span(-45,0,48,0,34,1);S[Main].WayId:=100;S[Main].Width:=16;
      S[Main].EndNodes[0]:=10;S[Main].EndNodes[1]:=12;
      SetLength(S[Main].Center,3);SetLength(S[Main].CenterY,3);
      S[Main].Center[2]:=S[Main].Center[1];S[Main].CenterY[2]:=34;
      S[Main].Center[1].X:=0;
      S[Arm]:=Span(-40*Dir,9*Dir,-40*(1-Dir),9*(1-Dir),27,1);
      S[Arm].WayId:=101;S[Arm].Width:=4;
      S[Arm].EndNodes[Dir]:=EndNode;S[Arm].EndNodes[1-Dir]:=31;
      FitElevatedRoads(S,nil,P,D);
      Check((Length(S)=2) and (S[Main].WayId=100) and (S[Arm].WayId=101),'through way identity');
      Check((S[Main].EndNodes[0]=10) and (S[Main].EndNodes[1]=12),'true abutments retained');
      Merges:=0;
      for I:=0 to 1 do begin
        ValidateRamp(S[I]);
        for J:=0 to High(S[I].Sections) do if S[I].Sections[J].OpenSide<>0 then Inc(Merges)
      end;
      J:=Dir*High(S[Arm].Center);
      if Shared then begin
        Check(Abs(S[Arm].CenterY[J]-34)<0.001,'ramp meets middle of continuous way');
        Check(Merges>5,'inside edges removed on both joined spans');
        I:=0;
        for J:=1 to High(S[Main].Sections)-1 do with S[Main].Sections[J] do
          if HasTip then begin
            Check(Abs(Hypot(Positive.X-Negative.X,Positive.Z-Negative.Z)-16)<0.001,
              'outgoing main road still covers both arms');
            Check((Hypot(Tip.X-Positive.X,Tip.Z-Positive.Z)>2) and
              (Hypot(Tip.X-Negative.X,Tip.Z-Negative.Z)>2),'distinct inside point');
            Inc(I)
          end;
        Check(I=1,'exactly one interior fork section')
      end else begin
        Check(Abs(S[Arm].CenterY[J]-27)<0.001,'coincident nodes on separate decks');
        Check(Merges=0,'parallel spans with separate OSM nodes are not merged')
      end
    end
  finally D.Free;P.Free end
end;

function CurvedGround(Context:Pointer; X,Z,L2:Single;var H:Single):Boolean;
var Y:Single;
begin
  Y:=0.02*(X*X+Z*Z);
  Result:=(Context<>nil) and (Abs(Y-H)>0.08);
  if Result then H:=Y
end;

procedure TestSlopeSamples;
const X:array[0..3] of Single=(0,8,8,0);Z:array[0..3] of Single=(0,0,8,8);
var M:TGroundCompositeMesh;I,J,K,N:Integer;V:TMeshVertex;A,B,C:TVector3;
    Area:Double;Seam:array[0..1,0..16] of Boolean;
begin
  M:=TGroundCompositeMesh.Create;
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    for K:=0 to 1 do begin
      V.OsmId:=401+K;
      for I:=0 to 3 do begin
        V.Position:=Vector3(X[I],0.02*(Sqr(X[I])+Sqr(Z[I])),Z[I]);
        V.UV:=Vector2(X[I]/8+K,Z[I]/8);
        M.AppendVertex(V,GROUND_MAT_GRASS)
      end
    end;
    M.AppendTriangle(0,2,1,0);M.AppendTriangle(4,7,6,1);
    Check(RefineBankMesh(M,@CurvedGround,nil)=0,'flat area stays inexpensive');
    Check(RefineBankMesh(M,@CurvedGround,@Area)>0,'sample the steep toe');
    Area:=0;FillChar(Seam,SizeOf(Seam),0);
    for I:=0 to M.TriangleCount-1 do begin
      K:=M.TriTileKeyOf(I);Check((K=0) or (K=1),'tile key stays on children');
      for J:=0 to 2 do begin
        N:=M.Indices[3*I+J];A:=M.PositionOf(N);
        Check(M.OsmIdOf(N)=401+K,'surface owner survives refinement');
        Check(Abs(M.UVOf(N).X-A.X/8-K)<1e-5,'atlas coordinates on both sides');
        Check(Abs(A.Y-0.02*(Sqr(A.X)+Sqr(A.Z)))<0.0001,'bank uses profile height');
        if Abs(A.X-A.Z)<0.0001 then Seam[K,Round(A.X*2)]:=True
      end;
      B:=M.PositionOf(M.Indices[3*I]);C:=M.PositionOf(M.Indices[3*I+1]);
      Check(TVector3.CrossProduct(B-A,C-A).Y>0,'no inverted or collapsed bank');
      Area+=TVector3.CrossProduct(B-A,C-A).Y*0.5
    end;
    for K:=0 to 16 do Check(Seam[0,K]=Seam[1,K],'identical shared-edge subdivision');
    Check(Seam[0,8] and (Abs(Area-64)<1e-5),'full coverage without overlap')
  finally M.Free end
end;

procedure TestPavedBank;
const X:array[0..3] of Single=(0,8,8,0);Z:array[0..3] of Single=(0,0,8,8);
var M:TGroundCompositeMesh;I,N:Integer;V:TMeshVertex;P:TVector3;
begin
  M:=TGroundCompositeMesh.Create;
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    for I:=0 to 2 do begin
      V.Position:=Vector3(X[I],12,Z[I]);V.OsmId:=42;M.AppendVertex(V,GROUND_MAT_ROAD_MINOR)
    end;
    { Deliberately duplicate the seam with another owner's UVs. }
    for I:=0 to 3 do begin
      V.Position:=Vector3(X[I],12,Z[I]);V.OsmId:=0;M.AppendVertex(V,GROUND_MAT_GRASS)
    end;
    M.AppendTriangle(0,2,1,0);M.AppendTriangle(3,6,5,1);
    N:=1;Check(RefineBankMesh(M,@CurvedGround,@N)>0,'refine the sloping bank');
    for I:=0 to M.VertexCount-1 do begin
      P:=M.PositionOf(I);
      if Abs(P.X-P.Z)<0.001 then
        Check((P.X=0) or (P.X=8),'no inserted point on the pavement seam');
      if M.OsmIdOf(I)=42 then Check(Abs(P.Y-12)<0.001,'dry approach height')
    end
  finally M.Free end
end;

procedure TestGarageWall;
var M,R:TMesh;B:TBuildingMeshes;F:TFenceMeshes;S:TBridgeSpecArray;
    I,J,K,First:Integer;V:TMeshVertex;Area:Double;A,P,Q:TVector3;
  procedure Corner(Mesh:TMesh;X,Y,Z:Single);
  begin
    V.Position:=Vector3(X,Y,Z);V.UV:=Vector2(Y,Z);Mesh.AddVertex(V)
  end;
begin
  B:=Default(TBuildingMeshes);F:=Default(TFenceMeshes);
  M:=TMesh.Create('garage');R:=TMesh.Create('railing');
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(-1,0,0);
    B.Walls[1]:=M;SetLength(B.TileAnchors,3);
    for I:=0 to 2 do with B.TileAnchors[I] do begin
      Palette:=1;Garage:=I=1;
      WallsVertStart:=M.VertexCount;WallsTriStart:=M.TriangleCount;
      First:=M.VertexCount;M.CurrentOsmId:=700+I;
      Corner(M,2,-1,-8);Corner(M,2,-1,8);Corner(M,2,2.6,8);Corner(M,2,2.6,-8);
      M.AddTriangle(First,First+1,First+2);M.AddTriangle(First,First+2,First+3);
      WallsVertEnd:=M.VertexCount;WallsTriEnd:=M.TriangleCount;
      RoofsVertStart:=30*I;RoofsVertEnd:=30*I+4
    end;
    F.Fences[Ord(fmMetal)]:=R;SetLength(F.TileAnchors,1);
    F.TileAnchors[0].Material:=Ord(fmMetal);F.TileAnchors[0].VertEnd:=4;
    Corner(R,2,1.3,-4);Corner(R,2,1.3,4);Corner(R,2,2.3,4);Corner(R,2,2.3,-4);
    SetLength(S,1);S[0]:=Span(0,0,20,0,0,-1);S[0].Width:=4;
    Check(OpenGaragePortals(S,B,F)=0,'unrelated road not a garage portal');
    S[0].TunnelHeadroom:=2.2;
    Check(OpenGaragePortals(S,B,F)=1,'cut only the garage wall');
    Check(Abs(R.VertexAt[0].Position.Y-2.6)<0.001,'rail reaches coping');
    Check(Abs(R.VertexAt[3].Position.Y-3.6)<0.001,'preserve fence height');
    for I:=0 to 2 do with B.TileAnchors[I] do begin
      Check(RoofsVertStart=30*I,'independent roof ranges');
      Area:=0;
      for J:=WallsTriStart to WallsTriEnd-1 do begin
        for K:=J*3 to J*3+2 do begin
          First:=M.IndexAt[K];
          Check((First>=WallsVertStart) and (First<WallsVertEnd),'wall vertex stays in tile');
          V:=M.VertexAt[First];
          Check((V.OsmId=700+I) and (Abs(V.UV.X-V.Position.Y)<0.001) and
             (Abs(V.UV.Y-V.Position.Z)<0.001),'owner and interpolated wall textures')
        end;
        A:=M.VertexAt[M.IndexAt[J*3]].Position;
        P:=M.VertexAt[M.IndexAt[J*3+1]].Position;
        Q:=M.VertexAt[M.IndexAt[J*3+2]].Position;
        Area+=TVector3.CrossProduct(P-A,Q-A).Length*0.5
      end;
      if I=1 then Check(Abs(Area-(16*3.6-(4+2*TunnelLiningM)*(2.2+0.26)))<0.01,
        'only the bore section removed')
      else Check(Abs(Area-16*3.6)<0.01,'adjacent walls unchanged')
    end
  finally M.Free;R.Free end
end;

procedure TestBoreClearance;
var M:TGroundCompositeMesh;B:TBridgeSpecArray;
    DS:TOSMDataset;P:TLocalProjection;Roads:TOsmRoadIndex;W:TOSMWay;
    V:TMeshVertex;I,J,K,N,Dir:Integer;
    A,C,D:TVector3;Area:array[0..2] of Double;Gap0,Gap1:Single;
  procedure Rect(Y:Single;Layer:Integer);
  const X:array[0..3] of Single=(-21,21,21,-21);
        Z:array[0..3] of Single=(-9,-9,9,9);
  var I0,F:Integer;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=301+Layer;
    F:=M.VertexCount;
    for I0:=0 to 3 do begin
      V.Position:=Vector3(X[I0],Y,Z[I0]);
      V.UV:=Vector2(X[I0]/20,Z[I0]/10);
      M.AppendVertex(V,GROUND_MAT_GRASS)
    end;
    M.AppendTriangle(F,F+2,F+1,Layer);M.AppendTriangle(F,F+3,F+2,Layer)
  end;
begin
  SetLength(B,1);
  for Dir:=0 to 1 do begin
    M:=TGroundCompositeMesh.Create;
    try
      Rect(1,0);Rect(12,1);Rect(18,2);
      B[0]:=Span(20*Dir-10,0,10-20*Dir,0,10,0);
      N:=ClearTunnelRoads(B,M,5);
      Check(N=2,'only triangles overlapping the opening are cut');
      FillChar(Area,SizeOf(Area),0);
      for I:=0 to M.TriangleCount-1 do begin
        J:=M.TriTileKeyOf(I);Check((J>=0) and (J<=2),'preserve tile key');
        for K:=0 to 2 do begin
          N:=M.Indices[3*I+K];A:=M.PositionOf(N);
          Check((M.MatIdOf(N)=GROUND_MAT_GRASS) and (M.OsmIdOf(N)=301+J),'preserve ground material');
          Check((Abs(A.X-20*M.UVOf(N).X)<0.001) and (Abs(A.Z-10*M.UVOf(N).Y)<0.001),'interpolate UV')
        end;
        C:=M.PositionOf(M.Indices[3*I]);D:=M.PositionOf(M.Indices[3*I+1]);
        Area[J]+=TVector3.CrossProduct(C-A,D-A).Y*0.5
      end;
      Check((Abs(Area[0]-756)<0.001) and (Abs(Area[2]-756)<0.001),'upper road and lower surface intact');
      Check(Abs(Area[1]-(596-40*TunnelLiningM))<0.01,'exact bore and lining, no arbitrary portal dilation');
      Check(ClearTunnelRoads(B,M,5)=0,'clipping is idempotent')
    finally M.Free end
  end;
  DS:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(55,37));Roads:=nil;
  try
    DS.AddNode(TOSMNode.Create(1,P.Unproject(0,0)));
    DS.AddNode(TOSMNode.Create(2,P.Unproject(45,0)));
    W:=TOSMWay.Create(3);W.Tags.Add('highway','primary');W.Tags.Add('tunnel','yes');
    W.Tags.Add('width','8');SetLength(W.NodeRefs,2);W.NodeRefs[0]:=1;W.NodeRefs[1]:=2;
    DS.AddWay(W);Roads:=TOsmRoadIndex.Build(DS,P);
    Check(Roads.PortalGap(-0.15,-7,0,1,0,14,Gap0,Gap1) and
      (Gap0>2.5) and (Gap1<11.5) and (Gap1-Gap0>8),'transverse retaining wall with separate nodes');
    Check(not Roads.PortalGap(-2,3.8,1,0,0,30,Gap0,Gap1),'side retaining wall stays');
    Check(not Roads.PortalGap(24,-7,0,1,0,14,Gap0,Gap1),'surface wall above bore stays')
  finally Roads.Free;P.Free;DS.Free end
end;
procedure TestSplitTunnels;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;Ramps:TTunnelApproachSegArray;Levels:TSingleArray;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J,U,V,Mode:Integer;A,C:TXZ;
  procedure Bore(Id,N0,N1:Integer);
  var W:TOSMWay;
  begin
    W:=TOSMWay.Create(Id);W.Tags.Add('highway','secondary');W.Tags.Add('tunnel','yes');
    SetLength(W.NodeRefs,2);W.NodeRefs[0]:=N0;W.NodeRefs[1]:=N1;DS.AddWay(W)
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=nil;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    for Mode:=0 to 4 do begin
      FreeAndNil(DS);DS:=TOSMDataset.Create;
      DS.AddNode(TOSMNode.Create(40,Proj.Unproject(-20,0)));
      DS.AddNode(TOSMNode.Create(41,Proj.Unproject(0,0)));
      DS.AddNode(TOSMNode.Create(42,Proj.Unproject(22,2)));
      DS.AddNode(TOSMNode.Create(43,Proj.Unproject(0,0)));
      if Odd(Mode) then Bore(80,41,40) else Bore(80,40,41);
      if Mode=4 then Bore(81,43,42)
      else if Mode>=2 then Bore(81,42,41) else Bore(81,41,42);
      B:=TTunnelBuilder.Collect(DS,Proj,Terrain,nil,nil,Ramps,Levels);
      Check((Length(B)=2) and (Length(Levels)=4),'two distinct tunnel traffic owners');
      if Mode=4 then begin
        Check(Length(Ramps)=4,'coincident positions do not join unrelated bores');
        Continue
      end;
      Check(Length(Ramps)=2,'no approach excavation at the middle of a tunnel');
      for J:=0 to 1 do begin
        Check((Ramps[J].Seg.Traffic.NodeA<>41) and (Ramps[J].Seg.Traffic.NodeB<>41),
          'internal node is not a portal');
        Check((Length(B[J].Center)=3) and (Length(B[J].AccumLen)=3) and
          (Length(B[J].Sections)=3),'only the real portal has an overlapping road end');
        Check(B[J].TunnelJoint[0] xor B[J].TunnelJoint[1],'one joint per section')
      end;
      U:=2*Ord(B[0].TunnelJoint[1]);V:=2*Ord(B[1].TunnelJoint[1]);
      A:=B[0].Sections[U].Positive;
      if U=V then C:=B[1].Sections[V].Negative else C:=B[1].Sections[V].Positive;
      Check((Hypot(A.X-C.X,A.Z-C.Z)<0.001) and (Abs(B[0].CenterY[U]-B[1].CenterY[V])<0.001),
        'common section at a change of heading')
    end
  finally Terrain.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end
end;
procedure TestDrivewayTunnel;
var Grid:TGeoTileGrid;HM:THeightmap;DS:TOSMDataset;Proj:TLocalProjection;
    B:TBridgeSpecArray;Ramps:TTunnelApproachSegArray;Levels:TSingleArray;
    Box:TLatLonBox;Terrain:TTerrainSampler;I,J,E,K,Mode:Integer;
    R:TRoadCenterlineSegArray;W:TOSMWay;Y,D:Single;F:TJunctionGrades;
  procedure Road(P,Id,A,C:Integer;Ax,Az,Bx,Bz,Wide:Single;Motor:Boolean);
  begin
    with R[P] do begin
      X0:=Ax;Z0:=Az;X1:=Bx;Z1:=Bz;Width:=Wide;
      WayId:=Id;Traffic.NodeA:=A;Traffic.NodeB:=C;
      Traffic.Flags:=TRAFFIC_KNOWN+TRAFFIC_FORWARD;
      if Motor then Traffic.Flags:=Traffic.Flags or TRAFFIC_MOTOR
    end
  end;
begin
  Grid:=TGeoTileGrid.Create(15,256,55.75);
  Box:=Grid.TileBox(Grid.TileAt(TLatLon.Make(55.75,37.6)));
  Proj:=TLocalProjection.Create(Box.Center);
  HM:=THeightmap.Create(256,256,Box);DS:=nil;Terrain:=nil;
  try
    for J:=0 to 255 do for I:=0 to 255 do HM[I,J]:=19;
    Terrain:=TTerrainSampler.Create(HM,Proj,2,15,1,nil,nil,nil);
    for Mode:=0 to 10 do begin
      FreeAndNil(DS);DS:=TOSMDataset.Create;
      DS.AddNode(TOSMNode.Create(40,Proj.Unproject(-70,0)));
      DS.AddNode(TOSMNode.Create(41,Proj.Unproject(-27,0)));
      DS.AddNode(TOSMNode.Create(42,Proj.Unproject(-27,16)));
      W:=TOSMWay.Create(80);W.Tags.Add('highway','service');W.Tags.Add('tunnel','yes');
      W.Tags.Add('oneway','yes');W.Tags.Add('service','driveway');
      if Mode<>3 then W.Tags.Add('access','customers');
      if Mode=2 then W.Tags.Add('maxheight','2.8 m');
      if Mode=4 then W.Tags.Add('hgv','yes');
      if Mode=5 then W.Tags.Add('maxheight','none');
      if Mode=6 then W.Tags.Add('hgv','destination');
      if Mode=7 then W.Tags.Add('bus','designated');
      if Mode=8 then W.Tags.Add('lanes','2');
      if Mode=9 then W.Tags.Add('maxheight:physical','4.5');
      if Mode=10 then W.Tags.Add('maxheight:physical','2.65');
      SetLength(W.NodeRefs,3);E:=Ord(not Odd(Mode));
      W.NodeRefs[2*E]:=42;W.NodeRefs[1]:=41;W.NodeRefs[2-2*E]:=40;
      DS.AddWay(W);
      W:=TOSMWay.Create(81);W.Tags.Add('highway','service');DS.AddWay(W);
      W:=TOSMWay.Create(82);W.Tags.Add('highway','secondary');DS.AddWay(W);
      SetLength(R,4);
      Road(0,81,42,43,-27,16,-27,18,4,False);
      Road(1,81,43,44,-27,18,-27,27.5,4,False);
      Road(2,82,45,44,-80,27.5,-27,27.5,18,True);
      Road(3,82,44,46,-27,27.5,24,27.5,18,True);
      B:=TTunnelBuilder.Collect(DS,Proj,Terrain,nil,nil,Ramps,Levels,R);
      Check(Length(B)=1,'expected single service tunnel');
      if Mode in [3..9] then begin
        Check(B[0].TunnelHeadroom=0,'preserve ordinary clearance');Continue
      end;
      Check((B[0].TunnelHeadroom>=2.19) and (B[0].TunnelHeadroom<3.5),
        'passenger opening uses its own clearance');
      if Mode=2 then Check(Abs(B[0].TunnelHeadroom-3.05)<0.001,'explicit vehicle height')
      else if Mode=10 then Check(Abs(B[0].TunnelHeadroom-2.65)<0.001,'physical clearance')
      else Check(Abs(B[0].TunnelHeadroom-2.2)<0.001,'default passenger clearance');
      K:=E*High(B[0].Center);
      Check(Abs(B[0].CenterY[K]-(19-0.12*2.5+TUNNEL_DECK_LIFT_M))<0.025,'driveway reaches street before junction');
      Check(Abs(B[0].Center[K].Z-16)<0.4,'short lip outside the street');
      with B[0] do for I:=1 to High(Center) do begin
        D:=Hypot(Center[I].X-Center[I-1].X,Center[I].Z-Center[I-1].Z);
        Check(Abs(CenterY[I]-CenterY[I-1])<=D*0.205,'internal slope stays feasible')
      end;
      B:=nil;
      F:=BuildJunctionGrades(R,B,DS,Terrain,Proj,Ramps);
      Check((R[0].Traffic.Flags and TRAFFIC_MOTOR)=0,'no new traffic permissions');
      Check(Length(Ramps)=1,'private driveway has a real connection');
      for J:=2 to 3 do for K:=0 to 10 do begin
        Y:=JunctionHeight(F,J,K*0.1,19);
        Check(Abs(Y-19)<0.1,'no shortcut trench through wider road')
      end
    end
  finally Terrain.Free;DS.Free;HM.Free;Proj.Free;Grid.Free end
end;
procedure TestTouchingApproaches;
var Mesh:TMesh;L:TIntCaptureLayer;I,J,Count:Integer;
  function Area2(Index:Integer):Int64;
  var K:Integer;
  begin
    Result:=0;
    for K:=1 to High(L.Rings[Index])-1 do
      Inc(Result,LatCross(L.Rings[Index][0],L.Rings[Index][K],L.Rings[Index][K+1]))
  end;
  procedure Arm(X0,X1,X2,X3:Single;Way:Int64);
  var N:Integer;
  begin
    Mesh.CurrentOsmId:=Way;
    N:=Mesh.VertexCount;
    Mesh.AddVertex(Vector3(X0,0,-12));Mesh.AddVertex(Vector3(X1,0,-12));
    Mesh.AddVertex(Vector3(X2,0,12));Mesh.AddVertex(Vector3(X3,0,12));
    Mesh.AddTriangle(N,N+2,N+1);Mesh.AddTriangle(N+1,N+2,N+3)
  end;
begin
  L:=Default(TIntCaptureLayer);
  Mesh:=TMesh.Create('touching_approaches');
  try
    L.Mesh:=Mesh;
    Arm(-7,1,-8,0,101);Arm(0,8,0,8,102);
    for I:=1 to 2 do begin
      Count:=CaptureMeshBoundaryInt(L,True);
      Check(Count=2,'each touching road retains a separate footprint');
      Check((Length(L.Rings[0])=4) and (Length(L.Rings[1])=4),
        'shared endpoint must not splice the edges of two approaches');
      for J:=0 to Count-1 do Check(Area2(J)>0,'clipped ribbons must add to positive landing masks')
    end
  finally Mesh.Free end;
  { A cutout in one continuous surface must remain a cutout. Patches
    may use a different draw winding from the adjoining road ribbon. }
  Mesh:=TMesh.Create('ring_with_refuge');
  try
    L.Mesh:=Mesh;Mesh.CurrentOsmId:=401;
    for I:=0 to 1 do begin
      J:=5-3*I;
      Mesh.AddVertex(Vector3(-J,0,-J));Mesh.AddVertex(Vector3(J,0,-J));
      Mesh.AddVertex(Vector3(J,0,J));Mesh.AddVertex(Vector3(-J,0,J))
    end;
    for I:=0 to 3 do begin
      J:=(I+1) mod 4;
      Mesh.AddTriangle(I,J,J+4);Mesh.AddTriangle(I,I+4,J+4)
    end;
    Check(CaptureMeshBoundaryInt(L,True)=2,'outer rim and true opening');
    Check((Area2(0)>0)<>(Area2(1)>0),'opening must subtract from its outer rim')
  finally Mesh.Free end
end;
procedure TestRingStations;
var Arcs:TRingArcs;Mask,I,J:Integer;A,B,Distance:Double;
    procedure Arc(K,N1,N2:Integer;L:Single);
    begin
      Arcs[K].Node[0]:=N1;Arcs[K].Node[1]:=N2;Arcs[K].LengthM:=L
    end;
    function S(K,EndId:Integer):Double;
    begin
      with Arcs[K] do Result:=Origin+Rate*LengthM*Ord(EndId=Arcs[K].Node[1])
    end;
begin
  SetLength(Arcs,4);
  for Mask:=0 to 7 do begin
    for I:=0 to 2 do begin
      J:=(I+1) mod 3;
      if (Mask and (1 shl I))<>0 then Arc(I,100+J,100+I,29+I*3)
      else Arc(I,100+I,100+J,29+I*3)
    end;
    Arc(3,110,110,92);
    FitRingStations(Arcs);
    for I:=0 to 2 do begin
      J:=(I+1) mod 3;
      A:=S(I,100+J);B:=S(J,100+J);Distance:=Abs(A-B);
      Check(Abs(Distance-9*Round(Distance/9))<0.0002,'dash phase at split, reversed or wrapped arc');
      Check(Abs(Abs(Arcs[I].Rate)-99/96)<0.0001,'one rate for entire ring')
    end;
    Check(Abs(Abs(Arcs[3].Rate)*92-90)<0.001,'independent adjacent ring')
  end;
  SetLength(Arcs,2);Arc(0,8,7,92);Arc(1,8,9,13);
  FitRingStations(Arcs);
  Check(Abs(S(0,8)-S(1,8))<0.0001,'shared node, arcs face away');
  Check(Abs(Abs(S(0,7)-S(1,9))-105)<0.0001,'partial ring keeps metric length');
  SetLength(Arcs,3);Arc(2,8,10,26);
  FitRingStations(Arcs);
  for I:=0 to 2 do Check(Abs(Abs(Arcs[I].Rate)-1)<0.0001,'no scaling across a branching node')
end;
procedure TestChannelPair;
var S:TBridgeSpecArray;I,Side,Mode:Integer;Expected:Single;
begin
  SetLength(S,2);
  for Side:=0 to 1 do for Mode:=0 to 5 do begin
    S[Side]:=Span(-48,0,48,0,23,1);
    S[1-Side]:=Span(48,9,-48,9,19,1);
    S[Side].BridgeName:='Channel'; S[1-Side].BridgeName:='Channel';
    S[Side].SpansChannel:=True;
    case Mode of
      1: S[1-Side].Layer:=2;
      2: S[1-Side].BridgeName:='Other';
      3: S[Side].SpansChannel:=False;
      4: S[1-Side].Width:=3;
      5: begin S[1-Side].Center[0].Z:=18;S[1-Side].Center[1].Z:=18 end;
    end;
    FitElevatedRoads(S);
    Expected:=19; if Mode=0 then Expected:=23;
    for I:=0 to High(S[1-Side].Center) do begin
      Check(Abs(S[1-Side].CenterY[I]-Expected)<0.001,'pair only comparable side-by-side channel decks');
      Check(Abs(S[Side].CenterY[I]-23)<0.001,'clearance of higher channel deck retained');
    end
  end
end;

procedure TestApproachCrossing;
var S:TBridgeSpecArray;I:Integer;Peak:Single;
  procedure Layout(StartSide:Boolean;Run:Single);
  var E:Integer;
  begin
    SetLength(S,2);E:=Ord(not StartSide);
    if StartSide then S[0]:=Span(0,0,-80,0,20,1)
    else S[0]:=Span(-80,0,0,0,20,1);
    S[1]:=Span(Run,-160,Run,160,20,2);
    S[0].OverRail:=True;
    if StartSide then S[0].ApprStartWayId:=21 else S[0].ApprEndWayId:=21;
    with S[0] do begin
      SetLength(GroundApproach[E],3);
      GroundApproach[E][0]:=Center[E*High(Center)];
      GroundApproach[E][1].X:=4;GroundApproach[E][1].Z:=0;
      GroundApproach[E][2].X:=115;GroundApproach[E][2].Z:=5
    end
  end;
  function Highest:Single;
  var K:Integer;
  begin
    FitElevatedRoads(S);
    ValidateRamp(S[0]);ValidateRamp(S[1]);
    for K:=0 to High(S[0].CenterY) do Check(S[0].CenterY[K]>=19.999,'the rail deck must stay clear');
    Result:=-MaxSingle;
    for K:=0 to High(S[1].Center) do Result:=Max(Result,S[1].CenterY[K])
  end;
begin
  for I:=0 to 1 do begin
    Layout(I=0,6);Peak:=Highest;
    Check(Peak>=20+BRIDGE_ROAD_GAP_M,'flyover just after rail bridge');
    Check(S[1].CenterY[0]<Peak-1,'local, graded adjustment');
    Layout(I=0,68);
    Check(Highest<Peak-1.6,'space for a real approach grade')
  end;
  Layout(False,6);S[0].GroundApproach[1][2].X:=3;
  Check(Highest<20.001,'approach bends away before the crossing');
  Layout(False,6);S[1]:=Span(3,4,91,4,20,2);
  S[0].GroundApproach[1][2].Z:=0;
  Check(Highest<20.001,'side by side, overlapping widths');
  Layout(False,6);S[1].ApprStartWayId:=21;
  Check(Highest<20.001,'connected by the same surface road');
  Layout(False,6);S[1].Layer:=1;
  Check(Highest<20.001,'equal layers do not imply vertical order');
  Layout(False,6);S[0].ApprEndWayId:=0;
  Check(Highest<20.001,'no approach at an internal bridge joint')
end;

procedure TestLevels;
var A,B:TBridgeSpecArray;I,J:Integer;Height:Single;
  procedure Crossings(var P:TBridgeSpecArray);
  begin
    SetLength(P,3);
    P[0]:=Span(-80,0,80,0,20,1);
    P[1]:=Span(0,-80,0,80,20,2);
    P[2]:=Span(-64,-64,64,64,20,3)
  end;
begin
  Crossings(A);FitElevatedRoads(A);
  for I:=0 to 2 do with A[I] do begin
    ValidateRamp(A[I]);
    Height:=CenterY[High(CenterY) div 2];
    Check(Height>=19.999+I*BRIDGE_ROAD_GAP_M,'reserve room for the floor below');
    if I>0 then Check(Height>CenterY[0]+1,'no full-length upward translation')
  end;
  Crossings(B);
  B[0]:=Span(-64,-64,64,64,20,3);B[2]:=Span(-80,0,80,0,20,1);
  FitElevatedRoads(B);
  for I:=0 to 2 do for J:=0 to High(A[I].CenterY) do
    Check(Abs(A[I].CenterY[J]-B[2-I].CenterY[J])<0.001,'invariant to source order');
  SetLength(A,2);
  A[0]:=Span(-50,0,50,0,20,1);A[1]:=Span(-50,9,50,9,20,3);
  FitElevatedRoads(A);
  for J:=0 to High(A[1].CenterY) do
    Check(Abs(A[1].CenterY[J]-20)<0.001,'parallel decks with different layers');
  A[0]:=Span(-50,0,0,0,20,1);A[1]:=Span(0,0,45,17,22,2);
  A[0].EndNodes[1]:=101;A[1].EndNodes[0]:=101;
  FitElevatedRoads(A);
  Check(Abs(A[0].CenterY[High(A[0].CenterY)]-A[1].CenterY[0])<0.001,
    'shared end vs crossing');ValidateRamp(A[0]);
  A[0]:=Span(-60,0,0,0,20,1);A[1]:=Span(15,0,65,0,24,1);
  A[0].ApprEndWayId:=21;A[1].ApprStartWayId:=21;
  FitElevatedRoads(A);
  Check(Abs(A[0].CenterY[High(A[0].CenterY)]-A[1].CenterY[0])<=0.048*15,
    'short common surface road remains traversable');
  A[0]:=Span(-60,0,60,0,20,1);A[1]:=Span(0,-60,0,60,0,2);
  A[1].ExplicitDetails:=True;FitElevatedRoads(A);
  Check((Length(A[1].Center)=2) and (A[1].CenterY[1]=0),'authored shape preserved');
  A[1].ExplicitDetails:=False;A[1].WeldJoints:=True;FitElevatedRoads(A);
  Check((Length(A[1].Center)=2) and (A[1].CenterY[0]=0),'measured profile preserved')
end;

procedure TestDeckForks;
var S:TBridgeSpecArray;Flags,I,K,L,R,Parent,Left,Right,Open,Total:Integer;
    C:TGroundCompositeMesh;F:TFenceMeshes;M:TMesh;A,B,X,Y:TXZ;
    function Row(Arm,Station:Integer):Integer;
    begin
      if S[Arm].EndNodes[0]=501 then Result:=Station
      else Result:=High(S[Arm].Center)-Station
    end;
    procedure Arm(Idx:Integer;DX,DZ,Width,Height:Single;Backwards:Boolean);
    begin
      if Backwards then S[Idx]:=Span(DX,DZ,0,0,Height,1)
      else S[Idx]:=Span(0,0,DX,DZ,Height,1);
      with S[Idx] do begin
        EndNodes[Ord(Backwards)]:=501;WayId:=Idx+11;
        Details.PositiveRail:=brConcrete;Details.NegativeRail:=brConcrete
      end;
      S[Idx].Width:=Width
    end;
    procedure NearSplit(Idx:Integer;DX:Double);
  begin
    with S[Idx] do begin
      SetLength(Center,3);SetLength(CenterY,3);SetLength(AccumLen,3);
      Center[2]:=Center[1];CenterY[2]:=CenterY[1];
      { 7 m combined half-width, 0.25 m/m spread. The fork ends at
        station 28. A mapped point 14 mm later must not reverse a rail. }
      Center[1].Z:=28.014;Center[1].X:=DX*28.014/80;
      AccumLen[0]:=0;AccumLen[2]:=Hypot(80,DX);
      AccumLen[1]:=Abs(Center[1].Z-Center[0].Z)*AccumLen[2]/80
    end
  end;
  procedure OuterInner(Arm,K:Integer;out O,I:TXZ);
    begin
      with S[Arm].Sections[Row(Arm,K)] do
        if (S[Arm].EndNodes[0]=501)=(Arm=Left) then begin
          O:=Negative;I:=Positive
        end else begin O:=Positive;I:=Negative end
    end;
begin
  SetLength(S,3);
  for Flags:=0 to 31 do begin
    Parent:=0;Left:=1;Right:=2;
    if (Flags and 8)<>0 then begin Parent:=2;Right:=1;Left:=0 end;
    Arm(Parent,0,-80,14,20,(Flags and 1)<>0);
    Arm(Left,-8,80,8,18,(Flags and 2)<>0);
    Arm(Right,12,80,6,20,(Flags and 4)<>0);
    if (Flags and 16)<>0 then begin
      S[Parent].ExplicitDetails:=True;
      S[Parent].Details.DeckGroup:='painted-deck'
    end;
    FitElevatedRoads(S);
    TBridgeBuilder.AlignDetailDeckGroups(S);
    Check(Length(S[Parent].Sections)=Length(S[Parent].Center),'joined deck survived refinement');
    Total:=0;Open:=0;
    for I:=0 to 2 do with S[I] do begin
      ValidateRamp(S[I]);
      if I=Parent then Continue;
      Check(Length(Sections)=Length(Center),'fork must have cross sections');
      for K:=0 to High(Sections)-1 do if Sections[K].OpenSide<>0 then Inc(Open)
    end;
    Check((Open>=12) and (Open mod 2=0),'fork has two open inside edges');
    for K:=0 to Open div 2 do begin
      L:=Row(Left,K);R:=Row(Right,K);
      OuterInner(Left,K,A,X);OuterInner(Right,K,B,Y);
      Check((X.X=Y.X) and (X.Z=Y.Z),'coincident seam in plan');
      Check(S[Left].CenterY[L]=S[Right].CenterY[R],'coincident seam in elevation');
      Check((A.X<X.X) and (B.X>X.X),'no folded rows');
      if K=0 then Check((A.X=-7) and (B.X=7),'full parent width')
    end;
    C:=TGroundCompositeMesh.Create;F:=Default(TFenceMeshes);
    try
      TBridgeBuilder.Emit(S,C,F,True,nil);
      for I:=0 to 2 do Inc(Total,High(S[I].Center));
      Check(C.TriangleCount=2*Total,'one layer of triangles per branch');
      M:=F.Fences[Ord(fmConcrete)];
      Check((M<>nil) and (M.VertexCount=4*(Total*2-Open)),'no parapets along the seam');
      for I:=0 to M.VertexCount-1 do with M.VertexAt[I].Position do
        if (Z>=0) and (Z<10) then Check(System.Abs(X)>5,'inside of fork blocked')
    finally
      for I:=0 to High(F.Fences) do F.Fences[I].Free;
      C.Free
    end
  end;
  for Flags:=0 to 3 do begin
    Arm(0,0,-80,14,20,False);Arm(1,-8,80,8,20,(Flags and 1)<>0);
    Arm(2,12,80,6,20,(Flags and 2)<>0);
    SetLength(S[0].AccumLen,2);S[0].AccumLen[1]:=80;
    NearSplit(1,-8);NearSplit(2,12);
    JoinElevatedRoads(S);
    Check(Length(S[1].Sections)>4,'short-edge fork joined');
    C:=TGroundCompositeMesh.Create;F:=Default(TFenceMeshes);
    try
      TBridgeBuilder.Emit(S,C,F,False,nil);
      for K:=0 to C.TriangleCount-1 do
        Check(TVector3.CrossProduct(C.PositionOf(C.Indices[3*K+1])-C.PositionOf(C.Indices[3*K]),
          C.PositionOf(C.Indices[3*K+2])-C.PositionOf(C.Indices[3*K])).Y>0,
          'no reversed triangles at a nearly coincident fork station')
    finally C.Free end
  end;
  Arm(0,0,-80,14,20,False);Arm(1,-8,80,8,20,False);Arm(2,12,80,6,20,False);
  for I:=0 to 2 do S[I].EndNodes[0]:=I+1;
  JoinElevatedRoads(S);
  for I:=0 to 2 do Check(Length(S[I].Sections)=0,'unconnected projected crossing')
end;

function Section(X,Z,NX,NZ,S:Single):TRibbonEdgePoint;
begin
  Result:=Default(TRibbonEdgePoint);
  Result.Left.X:=X-NX;Result.Left.Z:=Z-NZ;
  Result.Right.X:=X+NX;Result.Right.Z:=Z+NZ;Result.AccumLen:=S
end;
procedure TestLaneGain;
var R:TMarkingRuns;Curve:TRibbonEdgePointArray;I,Side:Integer;
    Z,Expected:Single;
begin
  { A two-lane circle grows one turning lane for a short arc. Preserve
    the continuing divider, the two outside edges and dash station. }
  SetLength(Curve,5);
  for I:=0 to 4 do Curve[I]:=Section(I*8,0,0,4.625,I*8);
  for Side:=-1 to 1 do begin
    R:=ThroughMarkings(Curve,nil);
    CarryThroughLanes(R,0,32,0.25,2,Side,Side);
    if Side=0 then begin Check(Length(R)=1,'unmodified circle chart');Continue end;
    Check((Length(R)=2) and (R[0].L=R[1].R),'continuous split UVs');
    for I:=0 to 4 do begin
      Expected:=-Side*(9.25-0.50)/6*(Abs(2-I)/2);
      Z:=R[0].Edges[I].Left.Z;
      Check(Abs(Z-Expected)<0.001,'same through divider on both sides of join');
      Check((R[0].Edges[I].Left.Z=R[1].Edges[I].Right.Z) and (R[0].Edges[I].Right.Z=4.625)
        and (R[1].Edges[I].Left.Z=-4.625),'taper moved kerb or opened gap');
      Check((R[0].Edges[I].AccumLen=I*8) and (R[1].Edges[I].AccumLen=I*8),
        'taper broke dash phase')
    end
  end
end;
procedure TestEntries;
var Arc,Spur,Part:TRibbonEdgePointArray;Entries:TEntryStrips;Windows:TRibbonWindows;
    Runs:TMarkingRuns;Corner:TEntryCorner;I:Integer;Area,LastS:Single;
begin
  SetLength(Arc,4);SetLength(Spur,2);
  Arc[0]:=Section(-18,0,0,3,0);Arc[1]:=Section(0,0,0,3,18);
  Arc[2]:=Section(10,0,0,3,28);Arc[3]:=Section(18,0,0,3,36);
  Spur[0]:=Section(0,18,2,0,0);Spur[1]:=Section(0,0,2,0,18);
  Part:=RoadMouth(Spur,Vector2(0,0),False,12);
  Check((Length(Part)=2) and (Abs(Part[0].Left.Z-12)<0.001),'trim a backwards approach');
  SetLength(Entries,1);Entries[0].Edges:=Part;Entries[0].HalfWidth:=2;
  Runs:=ThroughMarkings(Arc,Entries);
  Check(Length(Runs)=3,'a single opening in the outside stripe');
  LastS:=0;
  for I:=0 to High(Runs) do with Runs[I] do begin
    Check((R<0.25) and (L=1),'preserve centre and inner edge');
    Check((R>0)=(I=1),'cut only at the mouth');
    Check(Abs(Edges[0].AccumLen-LastS)<0.001,'keep texture phase across opening');
    LastS:=Edges[High(Edges)].AccumLen
  end;
  Check(Abs(LastS-36)<0.001,'no loss of paved length');
  Part:=RoadMouth(Arc,Vector2(0,0),True,14);
  Check(EntryCorner(Part,Spur,Vector2(0,0),Vector2(1,0),Vector2(0,1),4,Corner),
    'return follows the actual verge of a reversed road');
  Check(Length(Corner.Outline)>=6,'curved entry instead of a triangular flare');
  Check((Abs(Corner.Apex.X-2)<0.001) and (Abs(Corner.Apex.Y-3)<0.001),
    'use outer edge intersection, not centreline intersection');
  for I:=2 to High(Corner.Outline) do begin
    Area:=Corner.Outline[I-1].X*Corner.Outline[I].Z-Corner.Outline[I-1].Z*Corner.Outline[I].X;
    Check(Area>0,'non-inverted curb return')
  end;
  Entries[0].Corners[0]:=Corner;
  Runs:=ThroughMarkings(Arc,Entries);
  Check(Runs[1].Edges[High(Runs[1].Edges)].AccumLen>=23.9,'outside stripe clears flare');
  Spur[0]:=Section(0,3.4,2,0,0);
  Check(not EntryCorner(Part,Spur,Vector2(0,0),Vector2(1,0),Vector2(0,1),4,Corner),
    'do not extend a corner past the next junction');
  Check(not EntryCorner(Part,Spur,Vector2(0,0),Vector2(1,0),Vector2(1,0),4,Corner),
    'no imaginary corner at a tangential split');
  SetLength(Windows,5);
  Windows[0]:=RoadMouth(Arc,Vector2(10,0),True,8);
  Windows[1]:=RoadMouth(Arc,Vector2(10,0),False,15);
  Windows[2]:=RoadMouth(Arc,Vector2(0,0),True,15);
  Windows[3]:=RoadMouth(Arc,Vector2(-18,0),True,6);
  Windows:=MergeRoadWindows(Windows);
  Check(Length(Windows)=2,'merge opposing extents, preserve the unmarked interval');
  Check((Abs(Windows[0][1].AccumLen-6)<0.001) and (Abs(Windows[1][0].AccumLen-13)<0.001),
    'unrelated junction remains untouched');
  SetLength(Entries,2);Entries[0].Corners[0]:=Default(TEntryCorner);
  SetLength(Entries[1].Edges,2);Entries[1].HalfWidth:=2;
  Entries[1].Edges[0]:=Section(10,0,2,0,0);Entries[1].Edges[1]:=Section(10,-16,2,0,16);
  Runs:=ThroughMarkings(Windows[1],Entries);
  Check(Length(Runs)=5,'two successive slip roads have two openings');
  for I:=0 to High(Runs) do with Runs[I] do begin
    Check((R>0)=(I=1),'first exit opens on the right only');
    Check((L<1)=(I=3),'next exit opens on the left only')
  end;
  Check(Abs(Runs[4].Edges[High(Runs[4].Edges)].AccumLen-36)<0.001,'retain the far endpoint')
end;

procedure TestTrafficProfile;
const FirstTags=TRAFFIC_SIGNAL_A or TRAFFIC_STOP_A or TRAFFIC_YIELD_A;
      LastTags=TRAFFIC_SIGNAL_B or TRAFFIC_STOP_B or TRAFFIC_YIELD_B;
      Both=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_BACKWARD or
        TRAFFIC_PRIORITY or TRAFFIC_BRIDGE;
var Roads:TRoadCenterlineSegArray;S:TBridgeSpecArray;I,Pass:Integer;Id:Int64;
    T:Single;Height:Single;
begin
  Id:=0;
  for Pass:=1 to 3 do begin
    SetLength(S,1);
    S[0]:=Span(0,0,120,0,40,1);
    S[0].WayId:=77;S[0].Width:=9;
    SetLength(S[0].Center,3);SetLength(S[0].CenterY,3);
    S[0].Center[1].X:=60;S[0].Center[2].X:=120;
    S[0].CenterY[1]:=42;S[0].CenterY[2]:=40;
    if Pass=3 then S[0].CenterY[1]:=40.05;
    SetLength(Roads,3);
    Roads[0]:=Default(TRoadCenterlineSeg);Roads[2]:=Roads[0];
    Roads[0].WayId:=70;Roads[2].WayId:=99;
    Roads[1]:=Default(TRoadCenterlineSeg);
    with Roads[1] do begin
      Width:=9;Surface.WidthStart:=7;Surface.WidthEnd:=9;
      X1:=120;IsBridge:=True;WayId:=77;
      Traffic.Flags:=Both or FirstTags or LastTags;Traffic.NodeA:=10;Traffic.NodeB:=11;
      Traffic.ForwardLanes:=1;Traffic.BackwardLanes:=1
    end;
    if Pass=2 then begin
      for I:=0 to 2 do S[0].Center[I].X-=500;
      Roads[1].X0-=500;Roads[1].X1-=500
    end;
    ResolveTrafficHeights(Roads,S,nil,nil,nil,nil);
    Check((Roads[0].WayId=70) and (Roads[High(Roads)].WayId=99),'preserve adjacent segments');
    if Pass=3 then begin
      Check(Length(Roads)=3,'flat road kept intact');Continue
    end;
    Check(Length(Roads)=4,'one vertex at the crest');
    Check((Roads[1].Traffic.NodeA=10) and (Roads[2].Traffic.NodeB=11),'preserve public nodes');
    Check((Roads[1].Traffic.NodeB<0) and (Roads[1].Traffic.NodeB=Roads[2].Traffic.NodeA),
      'unique degree two internal node');
    if Pass=1 then Id:=Roads[1].Traffic.NodeB
    else Check(Id=Roads[1].Traffic.NodeB,'origin independent traffic graph');
    Check(Roads[1].Traffic.Flags=Both+FirstTags+TRAFFIC_HEIGHT_VALID,'start controls only');
    Check(Roads[2].Traffic.Flags=Both+LastTags+TRAFFIC_HEIGHT_VALID,'end controls only');
    Check((Roads[1].Surface.WidthEnd=8) and (Roads[2].Surface.WidthStart=8),
      'continuous variable road width');
    Check((Roads[1].X1=Roads[2].X0) and (Roads[1].Traffic.Y1=Roads[2].Traffic.Y0),
      'continuous profile');
    for I:=0 to 20 do with Roads[1+Ord(I>10)].Traffic do begin
      T:=I/10;if T>1 then T-=1;Height:=40+2*(1-Abs(1-I/10));
      Check(Abs(Y0+(Y1-Y0)*T-Height)<0.001,'traffic follows deck')
    end
  end
end;

procedure TestPortalPair;
var G:TJunctionGrades;A,B,AH,BH,Factor,Prev:Single;J:Integer;
begin
  SetLength(G,2,2);
  for J:=0 to 1 do begin
    G[0][J].Y:=143.70;G[0][J].Weight:=1;
    G[1][J].Y:=133.81;G[1][J].Weight:=1;G[1][J].PortalMix:=1
  end;
  AH:=JunctionProfile(G,0,0.01,140,A);
  BH:=JunctionProfile(G,1,0.77,140,B);
  Check((A=0) and (B=1) and (AH-BH>9.8),'separate upper and lower profiles');
  Check(PortalGradeWeight(AH-BH,6.8,1,A,B)=0,'upper pavement dipped at tunnel');
  Check(PortalGradeWeight(BH-AH,6.9,1,B,A)=0,'tunnel rose to upper pavement');
  Check(PortalGradeWeight(6.5,6.9,1,A,B)=0,'outside edge of a wide junction');
  Check(PortalGradeWeight(8,3,1,0,0)=1,'ordinary junction changed');
  Check(PortalGradeWeight(1.15,3,1,0,1)=1,'same-level merge lost smoothing');
  Check(PortalGradeWeight(8,3,0,1,1)=1,'outside the shoulder');
  Check(Abs(PortalGradeWeight(8,3,0.5,0.4,0.6)-0.7)<1e-6,'double influence');
  G[1][0].PortalMix:=0.5;G[1][1].Y:=134.01;
  BH:=JunctionProfile(G,1,0.25,140,B);
  Check((B=0.625) and (Abs(BH-133.86)<0.001),'contiguous profile');
  BH:=JunctionProfile(G,1,1.5,140,B);
  Check((B=1) and (BH>134.1),'hold endpoint while extrapolating');
  BH:=JunctionProfile(G,1,-1,140,B);
  Check((B=0.5) and (BH<133.8),'hold beginning while extrapolating');
  BH:=JunctionProfile(G,2,0,140,B);
  Check((B=0) and (BH=140),'clear missing influence');
  Prev:=1;
  for J:=0 to 120 do begin
    Factor:=PortalGradeWeight(0.05*J,5,0.97,0.2,0.9);
    Check((Factor>=0) and (Factor<=Prev+0.00001),'monotone level separation');
    Check(Abs(Factor-PortalGradeWeight(-0.05*J,5,0.97,0.9,0.2))<1e-6,
      'blend depends on road order');
    Prev:=Factor
  end
end;

procedure TestRail;
var M:TMesh;S:TRoadCenterlineSegArray;Bag:TLatRingBag;I,J:Integer;
    X,MinX,MaxX:Single;
  procedure Add(X,Z,U:Single);
  begin M.AddVertex(Vector3(X,0,Z),Vector3(0,1,0),Vector2(U,Z)) end;
begin
  M:=TMesh.Create('test_tram');
  try
    Add(-1.6,-10,0);Add(1.6,-10,1);Add(-1.6,10,0);Add(1.6,10,1);
    M.AddTriangle(0,2,1);M.AddTriangle(1,2,3);
    SetLength(S,1);S[0].Width:=8;S[0].X0:=-12;S[0].X1:=12;
    S[0].IsBridge:=True;
    CaptureRailHeads(M,S,Bag);Check(Bag.N=0,'bridge is not a level crossing');
    S[0].IsBridge:=False;
    CaptureRailHeads(M,S,Bag);Check(Bag.N=4,'two rail heads cut from two triangles');
    MinX:=100;MaxX:=-100;
    for I:=0 to Bag.N-1 do for J:=0 to High(Bag.Rings[I]) do begin
      X:=Bag.Rings[I][J].X/64;MinX:=Min(MinX,X);MaxX:=Max(MaxX,X);
      Check((Abs(X)>0.68) and (Abs(X)<0.88),'no ballast or ties above asphalt')
    end;
    Check((MinX<0) and (MaxX>0),'both rails are present')
  finally M.Free end
end;
begin
  TestPortalPair;
  TestRailPower(True,False,22,2);
  TestRailPower(False,False,22,0);
  TestRailPower(True,False,19,0);
  TestRailPower(True,True,22,0);
  TestThroughDeck;TestGradedLanding;TestElevatedWalk;TestLanding;TestWalkOpening;TestSlopeSamples;
  TestRailGrade;TestOpposingPavement;TestAvenueJoins;TestJoinedApproaches;TestInsideJoint;TestPavedBank;TestBoreClearance;TestGarageWall;TestSplitTunnels;TestDrivewayTunnel;TestTouchingApproaches;TestRingStations;
  TestApproachCrossing;TestLevels;TestChannelPair;TestDeckForks;TestLaneGain;TestEntries;TestTrafficProfile;TestRail;
  WriteLn('Interchange geometry: PASS ',Checks)
end.

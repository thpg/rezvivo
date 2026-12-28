program RoundaboutEntryTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeomMesh, Osm3dGeomRoads,
  Osm3dGroundComposite, Osm3dGroundSurfaceQuery, Osm3dVehicleData, Osm3dRoadSurface,
  Osm3dRoadFurniture, Osm3dRoundaboutEntries;

var
  R:TRoadCenterlineSegArray;
  C:TGroundCompositeMesh;
  M:TMesh;
  Q:TGroundSurfaceQuery;
  Checks,ChecksInLane:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(Why);
end;
procedure Patch(X0,Z0,X1,Z1,Y,Slope:Single;Material:Integer);
var I,J,K,L:Integer;
  function Pt(X,Z:Single):Integer;
  begin
    Result:=C.AddCompVert(C.Pool.Add(Vector3(X,Y+Slope*Z,Z),Vector3(0,1,0)),Vector2(0,0),3,Material)
  end;
begin
  I:=Pt(X0,Z0);J:=Pt(X0,Z1);K:=Pt(X1,Z1);L:=Pt(X1,Z0);
  C.AppendTriangle(I,J,K,3);C.AppendTriangle(K,L,I,3);
end;

function Road(Id,A,B:Int64;X0,Z0,X1,Z1:Single;Flags:LongWord):TRoadCenterlineSeg;
begin
  Result:=Default(TRoadCenterlineSeg);
  Result.Traffic.NodeA:=A;Result.Traffic.NodeB:=B;
  Result.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_HEIGHT_VALID or Flags;
  Result.Traffic.ForwardLanes:=Ord((Flags and TRAFFIC_FORWARD)<>0);
  Result.Traffic.BackwardLanes:=Ord((Flags and TRAFFIC_BACKWARD)<>0);
  Result.WayId:=Id;
  Result.X0:=X0;Result.X1:=X1;Result.Z0:=Z0;Result.Z1:=Z1;Result.Width:=7.0;
  Result.Traffic.Y0:=20+0.07*Z0;Result.Traffic.Y1:=20+0.07*Z1;
  Result.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;
end;

procedure Setup;
begin
  SetLength(R,3);
  R[0]:=Road(10,11,12,-12,1,0,0,TRAFFIC_FORWARD or TRAFFIC_ROUNDABOUT);
  R[1]:=Road(11,12,13,0,0,12,1,TRAFFIC_FORWARD or TRAFFIC_ROUNDABOUT);
  R[2]:=Road(12,10,12,0,-20,0,0,TRAFFIC_FORWARD or TRAFFIC_BACKWARD);
end;

procedure TryMark(const TestName:string;Expected:Integer;Side:Integer=0);
var V:TMeshVertex;I:Integer;A,B,D:TVector3;
begin
  FreeAndNil(M);
  Check(AppendRoundaboutEntries(R,nil,Q,nil,M)=Expected,TestName+' count');
  if Expected=0 then begin Check(M=nil,TestName+' partial paint');Exit end;
  Check((M<>nil) and (M.TriangleCount>=3) and (M.TriangleCount<=11),TestName+' batch');
  for I:=0 to M.VertexCount-1 do begin
    V:=M.VertexAt[I];
    Check((V.Position.Z < -3.8) and (V.Position.Z > -6.0),TestName+' ring footprint');
    Check(Abs(V.Position.Y-0.07*V.Position.Z-20.0025)<0.00005,TestName+' height');
    Check((Abs(V.Position.X)<3.15) and ((Side=0) or (V.Position.X*Side>0.22)),TestName+' opposing lane');
    Check((V.Normal.Y>0.99) and not RoadFurnitureOpaque(V.UV.X),TestName+' normal and shadow');
    Check(V.OsmId=12,TestName+' owner');
  end;
  for I:=0 to M.TriangleCount-1 do begin
    A:=M.VertexAt[M.IndexAt[3*I]].Position;
    B:=M.VertexAt[M.IndexAt[3*I+1]].Position;
    D:=M.VertexAt[M.IndexAt[3*I+2]].Position;
    Check(TVector3.CrossProduct(B-A,D-A).Y>0,TestName+' winding');
    Check(M.VertexAt[3*I+2].Position.Z<A.Z-0.59,TestName+' orientation');
  end;
end;

begin
  C:=TGroundCompositeMesh.Create;
  try
    Patch(-20,-24,20,20,20,0.07,25);
    Patch(-20,-24,20,20,27,0.07,25);  { upper deck must remain clear }
    Q:=TGroundSurfaceQuery.Create(C);
    Setup;TryMark('right traffic through way',1,-1);
    R[2].Traffic.Flags:=R[2].Traffic.Flags or TRAFFIC_LEFT_HAND;
    TryMark('left traffic through way',1,1);
    R[2]:=Road(12,12,10,0,0,0,-20,TRAFFIC_FORWARD);
    TryMark('exit only',0);
    R[2]:=Road(12,12,10,0,0,0,-20,TRAFFIC_BACKWARD);
    TryMark('one way reversed',1);
    R[2].Traffic.Flags:=R[2].Traffic.Flags or TRAFFIC_STOP_A;
    TryMark('explicit stop',0);
    Setup;R[2].Traffic.Flags:=R[2].Traffic.Flags or TRAFFIC_PRIORITY;
    TryMark('priority road',0);
    R[2].Traffic.Flags:=R[2].Traffic.Flags or TRAFFIC_YIELD_B;
    TryMark('explicit yield on major road',1,-1);
    Setup;R[0].Traffic.Flags:=R[0].Traffic.Flags or TRAFFIC_SIGNAL_B;
    TryMark('signal on ring',0);
    Setup;R[1].Traffic.Flags:=R[1].Traffic.Flags and not TRAFFIC_MOTOR;
    TryMark('restricted circle',0);
    Setup;R[0].Traffic.NodeB:=77;
    TryMark('incomplete ring',0);
    Setup;R[2].Traffic.NodeB:=78;
    TryMark('no shared node',0);
    Setup;R[2].Surface.Asphalt:=ROAD_SURFACE_DIRT;
    TryMark('unpaved',0);
    Setup;R[2].IsBridge:=True;
    TryMark('elevated ramp',0);
    Setup;R[2].Traffic.Y1:=27;
    TryMark('bad height',0);
    Setup;SetLength(R,4);
    R[2]:=Road(12,15,12,0,-2,0,0,TRAFFIC_FORWARD or TRAFFIC_BACKWARD);
    R[3]:=Road(12,41,15,0,-22,0,-2,TRAFFIC_FORWARD or TRAFFIC_BACKWARD);
    TryMark('two segments',1,-1);
    R[3].Traffic.Flags:=R[3].Traffic.Flags or TRAFFIC_SIGNAL_B;
    TryMark('signal on previous link',0);
    R[3].Traffic.Flags:=(R[3].Traffic.Flags and not TRAFFIC_SIGNAL_B) or TRAFFIC_SIGNAL_A;
    TryMark('signal only in opposing direction',1,-1);
    SetLength(R,5);
    R[4]:=Road(13,50,15,15,-3,0,-2,TRAFFIC_FORWARD);
    TryMark('separate crossing',0);
    Setup;
    R[0]:=Road(10,12,11,0,0,-12,1,TRAFFIC_FORWARD or TRAFFIC_ROUNDABOUT);
    TryMark('two outgoing arcs',0);
    Setup;
    R[2].Width:=11;
    with R[2].Surface.Layout do begin
      Count:=3;BothWays:=1;
      Widths[0]:=2.8;Widths[1]:=3.4;Widths[2]:=3.8;Edge:=0.5;
    end;
    FreeAndNil(M);
    Check(AppendRoundaboutEntries(R,nil,Q,nil,M)=1,'custom width');
    Check(M.TriangleCount=3,'surveyed lane width');
    for ChecksInLane:=0 to M.VertexCount-1 do
      Check(M.VertexAt[ChecksInLane].Position.X<-2.4,'no paint on shared lane');
    Setup;R[2].Width:=2;
    TryMark('no room',0);
    { Grade change between the base and centroid. This exposed mark used to
      lose a strip, despite passing the vertex and centroid tests. }
    Patch(-3.2,-4.00,0,-3.93,20.006,0.07,25);
    Q.IncludeAppended;
    Setup;TryMark('local crest',1,-1);
    Check(M.VertexAt[0].Position.Z<-4.05,'whole line moved off crest');
  finally M.Free;Q.Free;C.Free end;
  WriteLn('PASS roundabout entries ',Checks);
end.

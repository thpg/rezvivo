program RoadJunctionTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dVehicleData,Osm3dRoadJunctions,Osm3dGeomRoads,
  Osm3dGeoMath,Osm3dOsmData,Osm3dGeomMesh,Osm3dRoadSurface;

procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S) end;

function Inside(const R:TJunctionOutline; X,Y:Single):Boolean;
var I,J:Integer;
begin
  Result:=False;J:=High(R);
  for I:=0 to High(R) do begin
    if ((R[I].Z>Y)<>(R[J].Z>Y)) and
       (X<(R[J].X-R[I].X)*(Y-R[I].Z)/(R[J].Z-R[I].Z)+R[I].X) then Result:=not Result;
    J:=I;
  end;
end;

procedure ShapeTest;
var Arms:TJunctionArms;R:TJunctionOutline;I,J:Integer;A,Area:Single;
begin
  SetLength(Arms,3);
  for I:=0 to 2 do begin
    A:=I*Pi/2;Arms[I].Direction:=Vector2(Cos(A),Sin(A));
    Arms[I].HalfWidth:=2;Arms[I].Available:=30;
  end;
  R:=RoundedJunction(Vector2(0,0),Arms,True);
  Check(Length(R)>15,'rounded contour missing');
  Check(Inside(R,2.2,2.2),'rounding must fill the concave shoulder');
  Check(not Inside(R,5,5),'junction must not cover unrelated terrain');
  Check(Inside(R,0,0),'center must remain pavement');
  Area:=0;
  for I:=0 to High(R) do begin J:=(I+1) mod Length(R);
    A:=R[I].X*R[J].Z-R[I].Z*R[J].X;
    Check(A>=-0.001,'fan must not invert');Area+=A;
  end;
  Check(Area>0,'winding');
  Writeln('PASS rounded T: ',Length(R),' outline vertices');
end;

procedure TestDirectedContinuation;
var DS:TOSMDataset;Projection:TLocalProjection;Roads:TRoadMeshes;
  Segs:TRoadCenterlineSegArray;K:TRoadKind; I,J:Integer;N:TOSMNode; Seen:array[1..3] of Boolean;
  procedure AddWay(Id,A,B,Speed:Integer);
  var W:TOSMWay;
  begin
    W:=TOSMWay.Create(Id);SetLength(W.NodeRefs,2);
    W.NodeRefs[0]:=A;W.NodeRefs[1]:=B;
    W.Tags.Add('highway','secondary');W.Tags.Add('oneway','yes');
    W.Tags.Add('width','11');W.Tags.Add('lanes','3');
    W.Tags.Add('maxspeed',IntToStr(Speed));
    DS.AddWay(W);
  end;
begin
  DS:=TOSMDataset.Create;Projection:=TLocalProjection.Create(TLatLon.Make(59.77,60.2));
  try
    for I:=1 to 4 do begin
      N:=TOSMNode.Create(I,Projection.Unproject(I*23,0));
      if I=1 then N.Tags.Add('highway','traffic_signals');
      DS.AddNode(N);
    end;
    { Seed the renderer from the far end so it stitches the ribbon backwards. }
    AddWay(103,3,4,50);AddWay(102,2,3,40);AddWay(101,1,2,30);
    Roads:=TRoadBuilder.BuildAll(DS,nil,Projection,Segs,nil,nil,True,True);
    try
      Check(Length(Segs)=3,'directed continuation segment count');
      FillChar(Seen,SizeOf(Seen),0);
      for I:=0 to High(Segs) do with Segs[I] do begin
        Check((RibbonId<>0) and (RibbonId=Segs[0].RibbonId),
          'joined ribbon lost shared geometry ownership');
        J:=WayId-100;
        Check((J>=1) and (J<=3) and not Seen[J],'chained roads must keep distinct way IDs');
        Seen[J]:=True;
        Check((Traffic.NodeA=J) and (Traffic.NodeB=J+1),'ribbon reversal changed travel direction');
        Check((Traffic.Flags and (TRAFFIC_FORWARD or TRAFFIC_BACKWARD))=TRAFFIC_FORWARD,
          'one-way flags');
        Check(((Traffic.Flags and TRAFFIC_SIGNAL_A)<>0)=(J=1),'signal at original endpoint');
        Check((Traffic.Flags and TRAFFIC_SIGNAL_B)=0,'spurious incoming signal');
        Check(Abs(Traffic.SpeedLimit*3.6-(20+10*J))<0.01,'chained road speed copied from neighbour');
      end;
      Writeln('PASS directed roads in reversed continuation');
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind) to High(TRoadKind) do begin Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free end;
    end;
  finally DS.Free;Projection.Free end;
end;

procedure BuilderTest(const MainSurface,SideSurface:string;MainWidth,SideWidth:Single;
  SideX:Single=0;SideZ:Single=30);
var DS:TOSMDataset;Projection:TLocalProjection;W:TOSMWay;
  Roads:TRoadMeshes;Segs:TRoadCenterlineSegArray;K:TRoadKind;
  I,N:Integer;UV:TVector2;HasSuppressed:Boolean;MaxX:Single;
  procedure Node(Id:Integer;X,Z:Single);
  begin DS.AddNode(TOSMNode.Create(Id,Projection.Unproject(X,Z))) end;
  procedure Way(Id:Integer;const Refs:array of Int64;const Surface:string;Width:Single);
  var J:Integer;
  begin W:=TOSMWay.Create(Id);SetLength(W.NodeRefs,Length(Refs));
    for J:=0 to High(Refs) do W.NodeRefs[J]:=Refs[J];
    if Surface='dirt' then W.Tags.Add('highway','track') else W.Tags.Add('highway','footway');
    W.Tags.Add('surface',Surface);
    W.Tags.Add('width',FloatToStr(Width));W.Tags.Add('rezvivo:road_markings','edge');DS.AddWay(W);
  end;
begin
  DS:=TOSMDataset.Create;Projection:=TLocalProjection.Create(TLatLon.Make(59.77,60.2));
  try
    Node(1,-30,0);Node(2,0,0);Node(3,30,0);Node(4,SideX,SideZ);
    Way(100,[1,2,3],MainSurface,MainWidth);Way(101,[2,4],SideSurface,SideWidth);
    Roads:=TRoadBuilder.BuildAll(DS,nil,Projection,Segs,nil,nil,True,True);
    try
      N:=0;HasSuppressed:=False;MaxX:=-1e20;
      for K:=Low(TRoadKind) to High(TRoadKind) do if Roads.JunctionUV[K]<>nil then begin
        Inc(N,Roads.JunctionRings[K].N);
        for I:=0 to Roads.JunctionUV[K].VertexCount-1 do begin
          UV:=Roads.JunctionUV[K].Vertices[I].UV;
          MaxX:=Max(MaxX,Roads.JunctionUV[K].Vertices[I].Position.X);
          if UV.X<ROAD_JUNCTION_UV_SHIFT*0.5 then HasSuppressed:=True;
          Check(Roads.JunctionUV[K].Vertices[I].OsmId=100,'dominant source way must survive');
        end;
      end;
      Check(N=1,'one common junction');
      Check(HasSuppressed=((MainSurface=SideSurface) or (MainSurface='')),'only a same-surface common junction removes interior stripes');
      Check(Length(Segs)=3,'route centerlines must not change');
      if (SideX=30) and (MainSurface='dirt') then
        Check(MaxX>14,'acute narrow paved branch must end at the edge of the broad dirt road');
      Writeln('PASS ground-source junction ',MainSurface,' / ',SideSurface);
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind) to High(TRoadKind) do begin Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free end;
    end;
  finally DS.Free;Projection.Free end;
end;
procedure TestDrivewayCrossing;
var DS:TOSMDataset;Projection:TLocalProjection;Roads:TRoadMeshes;
  Segs:TRoadCenterlineSegArray;K:TRoadKind;Reach:Single;I:Integer;
  procedure Node(Id:Integer;X,Z:Single);
  begin DS.AddNode(TOSMNode.Create(Id,Projection.Unproject(X,Z))) end;
  procedure Way(Id:Integer;const Refs:array of Int64;const Kind,Width:string);
  var W:TOSMWay;I:Integer;
  begin
    W:=TOSMWay.Create(Id);SetLength(W.NodeRefs,Length(Refs));
    for I:=0 to High(Refs) do W.NodeRefs[I]:=Refs[I];
    W.Tags.Add('highway',Kind);W.Tags.Add('width',Width);
    if Kind='footway' then W.Tags.Add('footway','sidewalk')
    else W.Tags.Add('surface','asphalt');
    DS.AddWay(W);
  end;
begin
  DS:=TOSMDataset.Create;Projection:=TLocalProjection.Create(TLatLon.Make(50,9));
  try
    Node(1,-30,0);Node(2,0,0);Node(3,30,0);
    Node(4,0,3.10);Node(5,0,30);
    Node(6,-30,3.10);Node(7,30,3.10);
    Node(8,-10,3.10);Node(9,-10,30);
    Way(1,[1,2,3],'residential','6.5');Way(2,[2,4,5],'service','3.5');
    Way(3,[6,8,4,7],'footway','1.75');Way(4,[8,9],'footway','1.75');
    Roads:=TRoadBuilder.BuildAll(DS,nil,Projection,Segs,nil,nil,True,True);
    try
      Check(Roads.JunctionRings[rkService].N=0,'crossing carved driveway into through lane');
      Check(Roads.JunctionRings[rkFootway].N=1,'lost pedestrian T junction');
      Check(Roads.JunctionRings[rkMinor].N=1,'lost driveway mouth');
      Reach:=0;
      for I:=0 to Roads.JunctionUV[rkMinor].VertexCount-1 do
        Reach:=Max(Reach,Roads.JunctionUV[rkMinor].Vertices[I].Position.Z);
      Check((Reach>3.9) and (Reach<5.5),'corner clipped by sidewalk node');
      Writeln('PASS driveway crosses sidewalk, tangent reach ',Reach:0:2);
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind) to High(TRoadKind) do begin Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free end;
    end;
  finally DS.Free;Projection.Free end;
end;
procedure TestFootwayTransition;
var DS:TOSMDataset;Projection:TLocalProjection;Roads:TRoadMeshes;
    Segs:TRoadCenterlineSegArray;K:TRoadKind;Pass,I,N:Integer;P:TVector3;
    MinX,MaxX,MaxGap:Single;
  procedure Node(Id:Integer;X,Z:Single);
  begin DS.AddNode(TOSMNode.Create(Id,Projection.Unproject(X,Z))) end;
  procedure Way(Id,A,B:Integer;const Kind,Width:string;Reverse:Boolean);
  var W:TOSMWay;
  begin
    W:=TOSMWay.Create(Id);SetLength(W.NodeRefs,2);
    W.NodeRefs[Ord(Reverse)]:=A;W.NodeRefs[1-Ord(Reverse)]:=B;
    W.Tags.Add('highway',Kind);W.Tags.Add('width',Width);W.Tags.Add('surface','asphalt');
    if (Pass=5) and (Id=2) then W.Tags.Add('layer','1');
    DS.AddWay(W);
  end;
begin
  for Pass:=0 to 5 do begin
    DS:=TOSMDataset.Create;Projection:=TLocalProjection.Create(TLatLon.Make(50,9));
    try
      Node(1,0,-20);Node(2,0,0);Node(3,2,12);Node(4,4,24);
      Way(1,1,2,'service','4',Odd(Pass));
      Way(2,2,3,'footway','2.2',Pass in [2,3]);
      if Pass in [3,4] then Way(3,4,3,'footway','2.2',Odd(Pass));
      Roads:=TRoadBuilder.BuildAll(DS,nil,Projection,Segs,nil,nil,True,True);
      try
        MinX:=100;MaxX:=-100;MaxGap:=0;N:=0;
        for I:=0 to Roads.UVMesh[rkFootway].VertexCount-1 do begin
          P:=Roads.UVMesh[rkFootway].Vertices[I].Position;
          if Abs(P.Z)>0.42 then Continue;
          MinX:=Min(MinX,P.X);MaxX:=Max(MaxX,P.X);
          MaxGap:=Max(MaxGap,Abs(P.Z));Inc(N);
        end;
        Check((N>=2) and (MinX< -1.03) and (MaxX>1.03),'missing end width');
        if Pass=5 then Check(MaxGap>0.1,'different layers were joined')
        else Check(MaxGap<0.003,'triangular lawn between connected road and footway');
        Check(Roads.JunctionRings[rkService].N=0,'invented motor junction');
      finally
        Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
        Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
        for K:=Low(TRoadKind) to High(TRoadKind) do begin Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free end;
      end;
    finally DS.Free;Projection.Free end;
  end;
  WriteLn('PASS angled footway ends and layer rules');
end;
begin
  DefaultFormatSettings.DecimalSeparator:='.';
  TestFootwayTransition;
  TestDrivewayCrossing;
  TestDirectedContinuation;
  ShapeTest;BuilderTest('asphalt','asphalt',4,3);
  BuilderTest('dirt','asphalt',8,2);BuilderTest('asphalt','dirt',8,2);
  BuilderTest('','asphalt',4,3);
  BuilderTest('dirt','asphalt',8,2,30,10);
  BuilderTest('asphalt','asphalt',4,2,30,10);
end.

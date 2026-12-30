program SharedFacadeTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dOsmData,Osm3dHeightmap,
     Osm3dGeomMesh,Osm3dGeomBuildings,Osm3dBuildingParts,Osm3dSharedFacades;
var
  D:TOSMDataset;
  HM:THeightmap;
  P:TLocalProjection;
  Checks:Integer;

procedure Check(OK:Boolean;const Reason:string);
begin
  if not OK then raise Exception.Create(Reason);
  Inc(Checks);
end;

procedure Node(Id,X,Y:Integer);
begin D.AddNode(TOSMNode.Create(Id,TLatLon.Make(55.76+Y*0.00001,37.61+X*0.00001))) end;

procedure Side(Id:Integer;const Nodes:array of Int64);
var W:TOSMWay;I:Integer;
begin
  W:=TOSMWay.Create(Id);
  SetLength(W.NodeRefs,Length(Nodes));
  for I:=0 to High(Nodes) do W.NodeRefs[I]:=Nodes[I];
  D.AddWay(W);
end;

procedure Tower(Id,Height,Back:Integer;Raised:Boolean);
var R:TOSMRelation;I:Integer;
begin
  R:=TOSMRelation.Create(Id);
  R.Tags.Add('type','multipolygon');R.Tags.Add('building:part','yes');
  R.Tags.Add('height',IntToStr(Height));R.Tags.Add('roof:shape','flat');
  if Raised then R.Tags.Add('min_height','2');
  SetLength(R.Members,2);
  for I:=0 to 1 do begin
    R.Members[I].Kind:=omkWay;
    R.Members[I].Role:='outer';
  end;
  R.Members[0].Ref:=10; R.Members[1].Ref:=Back;
  D.AddRelation(R);
end;

procedure TestMesh(Shards:Integer;Reverse,Opposite,Equal,Raised:Boolean);
var
  M:TBuildingMeshes;Casters:TBuildingShadowCasters;
  A,B,C:TMeshVertex;
  I,J,Front0,Front1,Other0,Other1,H:Integer;
  AbsZ:Single;
begin
  D:=TOSMDataset.Create;
  try
    Node(1,0,0);Node(2,30,0);Node(3,30,20);Node(4,0,20);
    if Opposite then H:=-10 else H:=10;
    Node(5,30,H);Node(6,0,H);
    Side(10,[1,2]);Side(11,[2,3,4,1]);Side(12,[1,6,5,2]);
    if Equal then H:=4 else H:=26;
    if Reverse then Tower(102,H,11,Raised);
    Tower(101,4,12,False);
    if not Reverse then Tower(102,H,11,Raised);
    M:=TBuildingBuilderExt.BuildAllParallel(D,HM,P,Casters,nil,nil,Shards);
    try
      Check(Length(M.TileAnchors)=2,'both anchors must survive');
      Check(Length(Casters)=2,'both casters must survive');
      Front0:=0;Front1:=0;Other0:=0;Other1:=0;
      for I:=Low(M.Walls) to High(M.Walls) do with M.Walls[I] do
        for J:=0 to TriangleCount-1 do begin
          A:=VertexAt[Indices[J*3]];
          B:=VertexAt[Indices[J*3+1]];
          C:=VertexAt[Indices[J*3+2]];
          AbsZ:=Max(Abs(A.Position.Z),Max(Abs(B.Position.Z),Abs(C.Position.Z)));
          if AbsZ<0.01 then begin
            if A.OsmId=101 then Inc(Front0) else if A.OsmId=102 then Inc(Front1);
          end else if A.OsmId=101 then Inc(Other0) else if A.OsmId=102 then Inc(Other1);
        end;
      Check((Other0>0) and (Other1>0),'return walls retained');
      if Opposite or Raised then Check((Front0>0) and (Front1>0),'preserve reverse orientation / elevated part')
      else if Equal then Check((Front0>0) and (Front1=0),'stable equal-height winner')
      else Check((Front0=0) and (Front1>0),'one continuous exterior wall and foundation');
    finally
      for I:=Low(M.Walls) to High(M.Walls) do begin M.Walls[I].Free;M.Roofs[I].Free end;
    end;
  finally D.Free end;
end;

procedure TestLongWing(FarX:Integer;ExpectedM:Single;Spike:Boolean);
var M:TBuildingMeshes;I,J:Integer;MaxX:Single;
begin
  D:=TOSMDataset.Create;
  try
    { One heavily subdivided end and one distant end. A real wing has
      two distinct corners. A single runaway node must still be rejected. }
    Node(1,0,0);Node(2,2,0);Node(3,4,0);Node(4,6,0);
    Node(5,FarX,0);Node(6,FarX,10);
    Node(7,6,10);Node(8,4,10);Node(9,2,10);Node(10,0,10);
    if Spike then Side(100,[1,2,3,4,5,7,8,9,10,1])
    else Side(100,[1,2,3,4,5,6,7,8,9,10,1]);
    D.FindWay(100).Tags.Add('building','yes');
    D.FindWay(100).Tags.Add('roof:shape','flat');
    M:=TBuildingBuilderExt.BuildAll(D,HM,P);
    try
      MaxX:=0;
      for I:=Low(M.Walls) to High(M.Walls) do with M.Walls[I] do
        for J:=0 to VertexCount-1 do MaxX:=Max(MaxX,Abs(VertexAt[J].Position.X));
      Check((MaxX>2) and (Abs(MaxX-ExpectedM)<4),'long wing vs isolated outlier');
    finally
      for I:=Low(M.Walls) to High(M.Walls) do begin M.Walls[I].Free;M.Roofs[I].Free end;
    end;
  finally D.Free end;
end;

procedure TestCourt(Shards:Integer;Reverse,Opposite:Boolean);
var Main:TOSMRelation;M:TBuildingMeshes;Casters:TBuildingShadowCasters;
    I,J,Inner,Annex,Other:Integer;H:Integer;Z:Single;
    A,B,C:TMeshVertex;
begin
  D:=TOSMDataset.Create;
  try
    Node(1,0,0);Node(2,42,0);Node(3,42,40);Node(4,0,40);
    Node(5,10,10);Node(6,30,10);Node(7,30,30);Node(8,10,30);
    if Opposite then H:=17 else H:=4;
    Node(9,10,H);Node(10,30,H);
    Side(11,[1,2,3,4,1]);
    if Reverse then Side(12,[5,8,7,6,5]) else Side(12,[5,6,7,8,5]);
    Side(10,[5,6]);Side(13,[6,10,9,5]);
    Tower(101,14,12,False);Main:=D.FindRelation(101);
    Main.Members[0].Ref:=11;Main.Members[1].Role:='inner';
    Tower(102,4,13,False);
    M:=TBuildingBuilderExt.BuildAllParallel(D,HM,P,Casters,nil,nil,Shards);
    try
      Inner:=0;Annex:=0;Other:=0;
      Z:=P.Project(D.FindNode(5).Position).Z;
      for I:=Low(M.Walls) to High(M.Walls) do with M.Walls[I] do
        for J:=0 to TriangleCount-1 do begin
          A:=VertexAt[Indices[J*3]];B:=VertexAt[Indices[J*3+1]];C:=VertexAt[Indices[J*3+2]];
          if Max(Abs(A.Position.Z-Z),Max(Abs(B.Position.Z-Z),Abs(C.Position.Z-Z)))<0.01 then begin
            if A.OsmId=101 then Inc(Inner) else if A.OsmId=102 then Inc(Annex)
          end else if A.OsmId=102 then Inc(Other)
        end;
      Check(Inner>0,'courtyard wall retained');
      Check(Other>0,'other faces of annex retained');
      Check((Annex>0)=Opposite,'discard only the duplicate face, respecting courtyard winding');
    finally
      for I:=Low(M.Walls) to High(M.Walls) do begin M.Walls[I].Free;M.Roofs[I].Free end
    end
  finally D.Free end
end;

{ A straight edge formed of three OSM ways can acquire a tiny reflex
  angle when its nodes are rounded independently on the tile grid. }
procedure TestRoundedRoof;
var S:TBuildingPartSelection;F:TSharedFacades;
    Lower:array[0..5] of TVector3;
    Upper:array[0..3] of TVector3;
    H:Single;
  function GridPoint(X,Z:Integer):TVector3;
  begin Result:=Vector3(X/64.0,0,Z/64.0) end;
begin
  S:=TBuildingPartSelection.Create(D);
  F:=TSharedFacades.Create(D,S,0,1);
  try
    Lower[0]:=GridPoint(0,0);Lower[1]:=GridPoint(394,409);
    Lower[2]:=GridPoint(1282,-447);Lower[3]:=GridPoint(888,-856);
    Lower[4]:=GridPoint(535,-516);Lower[5]:=GridPoint(361,-348);
    Upper[0]:=GridPoint(694,-2);Upper[1]:=GridPoint(868,-170);
    Upper[2]:=Lower[4];Upper[3]:=Lower[5];
    F.RegisterWalls(101,Lower,158.66,172.05,3);
    Check(F.SupportedBase(102,Upper,3,171.63,H) and (Abs(H-172.05)<0.001),
      'accept sub-grid turn on a common wall');
    Check(not F.SupportedBase(102,Upper,3,170.1,H),'different roof height');
    Upper[0]:=GridPoint(820,120);
    Check(not F.SupportedBase(102,Upper,3,171.63,H),'do not bridge a real overhang');
    Upper[0]:=GridPoint(694,-2);
    Upper[2].X:=Upper[2].X+1/64;
    Check(not F.SupportedBase(102,Upper,3,171.63,H),'shared edge itself must still match exactly')
  finally F.Free;S.Free end
end;

procedure TestRoofStorey(Shards,Depth,Level:Integer;Explicit,Supported:Boolean);
var M:TBuildingMeshes;Casters:TBuildingShadowCasters;
    I,J:Integer;Base,Deck,Top:Single;V:TMeshVertex;R:TOSMRelation;
begin
  D:=TOSMDataset.Create;
  try
    Node(1,0,0);Node(2,30,0);Node(3,30,20);Node(4,0,20);
    Node(5,30,Depth);Node(6,0,Depth);
    Side(10,[1,2]);Side(11,[2,3,4,1]);Side(12,[2,5,6,1]);
    Tower(101,12,11,False);D.FindRelation(101).Tags.Add('building:levels','3');
    Tower(102,16,12,Explicit);R:=D.FindRelation(102);
    R.Tags.Add('building:levels','4');R.Tags.Add('building:min_level',IntToStr(Level));
    if Supported and (Shards=1) then TestRoundedRoof;
    M:=TBuildingBuilderExt.BuildAllParallel(D,HM,P,Casters,nil,nil,Shards);
    try
      Base:=1e6;Deck:=-1e6;Top:=-1e6;
      for I:=Low(M.Walls) to High(M.Walls) do with M.Walls[I] do
        for J:=0 to VertexCount-1 do begin
          V:=VertexAt[J];
          if V.OsmId=101 then Deck:=Max(Deck,V.Position.Y);
          if V.OsmId=102 then begin
            Base:=Min(Base,V.Position.Y);Top:=Max(Top,V.Position.Y)
          end
        end;
      Check((Base<Top) and (Deck<Top) and (Deck>-1e5),'roof and lower storeys survive');
      Check((Abs(Base-Deck)<0.001)=Supported,'only lift a storey on its matching roof');
      if Supported then Check(Abs(Top-Deck-4)<0.01,'one visible extra storey, no plinth')
    finally
      for I:=Low(M.Walls) to High(M.Walls) do begin M.Walls[I].Free;M.Roofs[I].Free end
    end
  finally D.Free end
end;

procedure TestSlopingGround;
var S:TBuildingPartSelection;F:TSharedFacades;
    A,B:array[0..2] of TVector3;V:TWallOwnerships;
begin
  D:=TOSMDataset.Create; S:=TBuildingPartSelection.Create(D);
  F:=TSharedFacades.Create(D,S,0,1);
  try
    A[0]:=Vector3(0,0,0);A[1]:=Vector3(1,0,0);A[2]:=Vector3(0,0,1);
    B:=A;B[2].Z:=0.6;
    F.RegisterWalls(40,A,151,192);F.RegisterWalls(50,B,149,155);
    V:=F.Resolve(40,A,151);
    Check((V[0].BottomY=149) and (V[1].BottomY=151) and not V[0].Covered,'close plinth only on common edge');
    V:=F.Resolve(50,B,149);Check(V[0].Covered and not V[1].Covered,'side wall cannot be removed');
    B[0].X:=0.001;V:=F.Resolve(50,B,149);
    Check(not V[0].Covered,'close parallel walls are different surfaces');
  finally F.Free;S.Free;D.Free end;
end;

begin
  Checks:=0;
  P:=TLocalProjection.Create(TLatLon.Make(55.76,37.61));
  HM:=THeightmap.Create(4,4,TLatLonBox.Make(55.75,37.60,55.77,37.62));
  try
    TestMesh(1,False,False,False,False);
    TestMesh(4,True,False,False,False);
    TestMesh(4,False,True,False,False);
    TestMesh(2,True,False,True,False);
    TestMesh(1,False,False,True,False);
    TestMesh(1,False,False,False,True);
    TestCourt(1,False,False);
    TestCourt(4,True,False);
    TestCourt(4,False,True);
    TestRoofStorey(1,8,3,False,True);
    TestRoofStorey(4,8,3,False,True);
    TestRoofStorey(4,8,3,True,False);
    TestRoofStorey(4,28,3,False,False);
    TestRoofStorey(4,-8,3,False,False);
    TestRoofStorey(4,8,2,False,False);
    TestSlopingGround;
    TestLongWing(270,169,False);
    TestLongWing(270,4,True);
    TestLongWing(2200,4,False);
    WriteLn('PASS ',Checks,' shared facade checks');
  finally HM.Free;P.Free end;
end.

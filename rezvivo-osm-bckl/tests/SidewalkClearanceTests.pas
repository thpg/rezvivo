program SidewalkClearanceTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dGeomTerrain,
  Osm3dSidewalkClearance,Osm3dGeomRoads,Osm3dOsmData,Osm3dRoadSurface,Osm3dGeomMesh;

var Checks:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Checks);if not Value then raise Exception.Create(Why);
end;
procedure Near(A,B,Tol:Double;const Why:string);
begin
  Check(Abs(A-B)<=Tol,Format('%s %.5f vs %.5f',[Why,A,B]));
end;

procedure Profile;
var C:TSidewalkClearance;E:TRibbonEdgePointArray;
    I,J:Integer;Test,Reach,T:Double;
  procedure Straight(Z:Double);
  begin
    SetLength(E,2);
    E[0].Left:=XZ(-70,Z+1.1);E[0].Right:=XZ(-70,Z-1.1);E[0].AccumLen:=0;
    E[1].Left:=XZ(70,Z+1.1);E[1].Right:=XZ(70,Z-1.1);E[1].AccumLen:=140;
    C.Fit(E,2.2,12);
  end;
begin
  C:=TSidewalkClearance.Create;
  try
    C.Add(Vector3(-80,0,0),Vector3(80,0,0),3.25,True,10);
    Straight(3.0);
    Check(Length(E)=2,'straight road should retain just the original stations');
    Near(E[0].Left.Z,5.45,0.001,'full 2.2 m clear width');
    Near(E[0].Right.Z,1.90,0.001,'inner edge moved');
    Straight(-3.0);
    Near(E[1].Right.Z,-5.45,0.001,'opposite side');
    Near(E[1].Left.Z,-1.90,0.001,'opposite inner edge');
    Straight(0.1);
    Near(E[0].Left.Z,1.20,0.001,'ambiguous centre line');
    Straight(4.6);
    Near(E[0].Left.Z,5.70,0.001,'detached path');
    C.Add(Vector3(-70,0,3),Vector3(70,0,3),1.1,False,12);
    Straight(3.0);
    Near(E[0].Left.Z,5.45,0.001,'self-masking');
    C.Add(Vector3(5,0,-12),Vector3(5,0,3),2.0,False,13,True);
    C.Add(Vector3(5,0,3),Vector3(5,0,12),2.0,False,13,True);
    Straight(3.0);
    Check(Length(E)=2,'funnel before crossing a driveway');
    Near(E[0].Left.Z,5.45,0.001,'full width across driveway');
    C.Add(Vector3(0,0,-12),Vector3(0,0,12),2.0,False,14);
    C.Add(Vector3(-42.11,0,5.19),Vector3(-42.11,0,5.19),0.38,False);
    C.Add(Vector3(20,0,5.86),Vector3(41,0,5.86),0.18,False);
    Straight(3.0);
    Check((Length(E)>8)and(Length(E)<65),'abnormal station count');
    J:=1;
    for I:=0 to 2800 do begin
      Test:=-70+I*0.05;
      while (J<High(E))and (Test>E[J].Left.X)do Inc(J);
      Near(E[J].Right.Z,1.90,0.001,'inner boundary should be constant');
      Near(E[J].AccumLen,E[J].Left.X+70,0.00005,'station drift');
      Check(Abs(E[J].Left.Z-E[J-1].Left.Z)<=(E[J].Left.X-E[J-1].Left.X)*0.45,'abrupt taper');
      T:=(Test-E[J-1].Left.X)/(E[J].Left.X-E[J-1].Left.X);
      Reach:=E[J-1].Left.Z+(E[J].Left.Z-E[J-1].Left.Z)*T;
      Check((Reach>=4.099)and(Reach<=5.451),'outside bounds');
      if Abs(Test)<2.0 then Near(Reach,4.1,0.02,'physical obstruction at a crossing');
      if Abs(Test+42.11)<0.38 then Check(Reach<4.81,'tree in the expansion');
      if (Test>=20)and(Test<=41)then Check(Reach<5.2,'wall too close');
      if Abs(Test)>55 then Near(Reach,5.45,0.001,'open setback');
    end;
    C.Add(Vector3(-80,0,6),Vector3(80,0,6),3.25,True,18);
    Straight(3.0);
    Check(Length(E)=2,'ambiguous median changed');
    Near(E[1].Left.Z,4.1,0.001,'median');
  finally C.Free end;
end;

procedure Builder(const Feature,Surface:string;ExpectedWidth:Double;Concrete:Boolean;
  const Extra:string='';Flip:Boolean=False);
var DS:TOSMDataset;P:TLocalProjection;Roads:TRoadMeshes;
    Segs:TRoadCenterlineSegArray;K:TRoadKind;I,N:Integer;W:TOSMWay;
    Hi,Lo:Double;Mesh:TMesh;
  procedure Node(Id:Integer;X,Z:Single);
  begin DS.AddNode(TOSMNode.Create(Id,P.Unproject(X,Z))) end;
  function Way(Id,A,B:Integer;const ClassName,Width:string):TOSMWay;
  begin
    Result:=TOSMWay.Create(Id);
    SetLength(Result.NodeRefs,2);Result.NodeRefs[0]:=A;Result.NodeRefs[1]:=B;
    Result.Tags.Add('highway',ClassName);Result.Tags.Add('width',Width);
    DS.AddWay(Result);
  end;
begin
  DS:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(50,5));
  try
    Node(1,-60,0);Node(2,60,0);Node(3,-50,3);Node(4,50,3);
    W:=Way(100,1,2,'residential','6.5');
    if Extra='other-level' then W.Tags.Add('layer','1');
    if Flip then W:=Way(101,4,3,'footway','2.2')else W:=Way(101,3,4,'footway','2.2');
    if Feature<>'' then W.Tags.Add('footway',Feature);
    if Extra='sport' then W.Tags.Add('rezvivo:road_markings','edge');
    if Extra='layer' then W.Tags.Add('layer','1');
    if Surface<>'' then W.Tags.Add('surface',Surface);
    if Extra='wall' then begin
      Node(5,-55,4.60);Node(6,55,4.60);
      W:=TOSMWay.Create(102);SetLength(W.NodeRefs,2);
      W.NodeRefs[0]:=5;W.NodeRefs[1]:=6;W.Tags.Add('barrier','wall');DS.AddWay(W);
    end;
    Roads:=TRoadBuilder.BuildAll(DS,nil,P,Segs,nil,nil,True,True);
    try
      Check(Length(Segs)=2,'altered network');
      N:=0;
      for I:=0 to High(Segs)do if Segs[I].WayId=101 then with Segs[I]do begin
        Inc(N);
        Near(Z0,3,0.04,'original path axis');Near(Z1,3,0.04,'original path end');
        Near(Width,2.2,0.001,'source width');
        Check((Surface.Asphalt=ROAD_SURFACE_CONCRETE)=Concrete,'material selection');
      end;
      Check(N=1,'footway absent');
      Mesh:=Roads.UVMesh[rkFootway];Hi:=-1e9;Lo:=1e9;
      Check((Mesh<>nil)and (Mesh.VertexCount>0),'absent ribbon');
      for I:=0 to Mesh.VertexCount-1 do with Mesh.Vertices[I]do begin
        Check(OsmId=101,'changed owner');
        Hi:=Max(Hi,Position.Z);Lo:=Min(Lo,Position.Z);
      end;
      Near(Hi,ExpectedWidth,0.06,'outer edge '+Feature+' '+Surface+' '+Extra);
      Near(Lo,1.90,0.06,'inner edge');
    finally
      Roads.Major.Free;Roads.Secondary.Free;Roads.Minor.Free;Roads.Service.Free;
      Roads.Footway.Free;Roads.Cycleway.Free;Roads.Railway.Free;Roads.DirtPath.Free;Roads.SandPath.Free;
      for K:=Low(TRoadKind)to High(TRoadKind)do begin
        Roads.UVMesh[K].Free;Roads.JunctionUV[K].Free;Roads.ThroughUV[K].Free;
      end;
    end;
  finally DS.Free;P.Free end;
end;

begin
  DefaultFormatSettings.DecimalSeparator:='.';
  Profile;
  Builder('sidewalk','',5.45,True);
  Builder('sidewalk','asphalt',5.45,False,'',True);
  Builder('sidewalk','concrete',5.45,True);
  Builder('sidewalk','dirt',4.1,False);
  Builder('sidewalk','asphalt',4.1,False,'sport');
  Builder('sidewalk','',4.1,False,'layer');
  Builder('sidewalk','',4.1,True,'other-level');
  Builder('sidewalk','',4.1,True,'wall');
  Builder('crossing','',4.1,False);
  Builder('','',4.1,False);
  WriteLn('PASS sidewalk clearance and route invariance checks=',Checks);
end.

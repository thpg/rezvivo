program PhotoCrossingTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dOsmData,Osm3dGeoMath,Osm3dGeomMesh,
  Osm3dGeomRoads,Osm3dGroundComposite,Osm3dGroundSurfaceQuery,Osm3dGeomCrossings,Osm3dRoadCurbs,Osm3dCarveGround,Osm3dRoadFurniture;
var Data:TOSMDataset;P:TLocalProjection;G:TGroundCompositeMesh;
  Q:TGroundSurfaceQuery;M:TMesh;W:TOSMWay;N:TOSMNode;
  Roads:TRoadCenterlineSegArray;Stats:TCrossingStats;I,Checks,SignVerts:Integer;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S);Inc(Checks) end;
procedure Rect(X0,Z0,X1,Z1:Single;Mat:Integer);
var V:TMeshVertex;B:Integer;
begin
  V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=10;
  B:=G.VertexCount;
  V.Position:=Vector3(X0,5,Z0);G.AppendVertex(V,Mat);
  V.Position:=Vector3(X0,5,Z1);G.AppendVertex(V,Mat);
  V.Position:=Vector3(X1,5,Z1);G.AppendVertex(V,Mat);
  V.Position:=Vector3(X1,5,Z0);G.AppendVertex(V,Mat);
  G.AppendTriangle(B,B+1,B+2);G.AppendTriangle(B,B+2,B+3);
end;
procedure CheckPaint(Skew,Expected:Single);
var V,A,B,D:TMeshVertex; Panel,I,J:Integer;Area,Part:Double;Hit:TSurfaceHit;
    Mid:TVector3;Covered:array[0..4]of Boolean;
begin
  FillChar(Covered,SizeOf(Covered),0);
  Area:=0;
  for I:=0 to M.TriangleCount-1 do begin
    A:=M.VertexAt[M.IndexAt[3*I]];
    if A.UV.X>=0 then Continue;
    B:=M.VertexAt[M.IndexAt[3*I+1]];
    D:=M.VertexAt[M.IndexAt[3*I+2]];
    Part:=TVector3.CrossProduct(B.Position-A.Position,D.Position-A.Position).Y*0.5;
    Check(Part>0,'nondegenerate upward paint');
    Area+=Part;
    Panel:=Floor(A.UV.Y*0.5);
    Check((Panel>=0) and (Panel<=4),'five paint panel seeds');
    Covered[Panel]:=True;
    for J:=0 to 2 do begin
      V:=M.VertexAt[M.IndexAt[3*I+J]];
      Check((V.UV.X>=-2.00001) and (V.UV.X<=-0.99999) and
        (Abs(V.Position.X-(Panel-2.25+(-1-V.UV.X)*0.5))<0.0001),
        'paint follows actual stripe width');
      Check(Abs(V.Position.Z-Skew*V.Position.X-4*(V.UV.Y-2*Panel-0.5))<0.0001,
        'wear coordinates continuous across arbitrary cuts')
    end;
    Mid:=(A.Position+B.Position+D.Position)*(1/3);
    Check(Q.Sample(Mid.X,Mid.Z,Hit) and (Abs(Mid.Y-Hit.Position.Y-0.0025)<0.00005),
      'paint follows the finished camber without sinking or floating')
  end;
  for I:=0 to 4 do Check(Covered[I],'missing strip');
  Check(Abs(Area-Expected)<0.0001,'exact paint coverage, no double copies on cell boundaries')
end;

procedure CheckBentDeck;
var Old:TGroundCompositeMesh;OldQ:TGroundSurfaceQuery;OldM:TMesh;
    Plan:TCrossingPlan;Faces:TGroundTriangleList;V:TVector3;I:Integer;
    DS:TOSMDataset;Seg:TOSMWay;Skew:Single;
begin
  Old:=G;OldQ:=Q;OldM:=M;G:=TGroundCompositeMesh.Create;Q:=nil;M:=nil;
  DS:=TOSMDataset.Create;Plan:=nil;
  try
    Seg:=TOSMWay.Create(10);Seg.Tags.Add('highway','residential');DS.AddWay(Seg);
    Seg:=TOSMWay.Create(200);Seg.Tags.Add('highway','footway');Seg.Tags.Add('footway','crossing');
    SetLength(Seg.NodeRefs,2);Seg.NodeRefs[0]:=200;Seg.NodeRefs[1]:=201;DS.AddWay(Seg);
    DS.AddNode(TOSMNode.Create(200,P.Unproject(0,0)));
    DS.AddNode(TOSMNode.Create(201,P.Unproject(4,1.68)));
    DS.FindNode(200).Tags.Add('rezvivo:photo_crossing','yes');
    V:=NodePlanePos(DS,DS.FindNode(201),P);
    Skew:=V.Z/V.X;
    Plan:=TCrossingPlan.Create(DS,P,Roads);
    Rect(-3,-6,0.90,6,24);
    Q:=TGroundSurfaceQuery.Create(G);
    Rect(0.90,-6,1.1,6,30);
    Rect(1.1,-6,3,6,24);
    Rect(-80,-80,80,80,24);
    for I:=12 to 15 do begin
      V:=G.PositionOf(I);V.Y:=-1;G.Pool.SetPosition(G.Verts[I].PoolIdx,V)
    end;
    V:=G.PositionOf(1);V.Y:=5.75;G.Pool.SetPosition(G.Verts[1].PoolIdx,V);
    V:=G.PositionOf(11);V.Y:=4.58;G.Pool.SetPosition(G.Verts[11].PoolIdx,V);
    Check(Q.CollectTriangles(-4,-6,4,6,[24],Faces)=2,'new faces await index append');
    Q.IncludeAppended;
    Check(Q.CollectTriangles(-4,-6,4,6,[24],Faces)=6,'all index levels and batches exactly once');
    Check(Q.CollectTriangles(-4,-6,4,6,[30],Faces)=2,'track material independently selectable');
    M:=BuildCrossings(DS,P,Roads,G,Stats,Q,Plan);
    CheckPaint(Skew,9.2)
  finally
    M.Free;Q.Free;G.Free;Plan.Free;DS.Free;G:=Old;Q:=OldQ;M:=OldM
  end
end;
procedure CheckLandings(Cliff:Boolean;Bank:Boolean=False);
const
  Dist: array[0..4]of Single=(0,0.54,0.97,1.14,1.65);
var
  Plan:TCrossingPlan;
  R:TLatRingBag;
  L:TMesh;
  Comp:TGroundCompositeMesh;
  V:TMeshVertex;
  Side,K,J,Idx,Other,Base,NearWalk,LowerWalk:Integer;
  H,Along,TrueY:Single;
begin
  Plan:=TCrossingPlan.Create(Data,P,Roads);
  L:=nil;Comp:=nil;
  try
    R:=Default(TLatRingBag);
    L:=Plan.BuildLandings(R);
    Check((R.N=2) and (L<>nil) and (L.VertexCount=8),'pair of landing outlines');
    for K:=0 to 7 do begin
      V:=L.Vertices[K];
      Check(V.OsmId=ROAD_LANDING_OWNER,'landing ownership');
      Check(Abs(Abs(V.Position.X)-(3+V.UV.Y*10))<0.0002,'landing follows pavement normal');
      Check(Abs(Abs(V.Position.Z)-1.65)<0.0002,'full unobstructed width');
    end;
    Comp:=TGroundCompositeMesh.Create;
    V:=Default(TMeshVertex);
    V.Normal:=Vector3(0,1,0);
    for Side:=-1 to 1 do if Side<>0 then begin
      Base:=Comp.VertexCount;
      for K:=0 to High(Dist) do for J:=-1 to 1 do begin
        Along:=J*1.64;
        H:=5+0.026*Along*Side;
        if K=High(Dist) then H+=0.14
        else if (K>0) and ((K<>3) or (J<1)) then H+=0.13;
        if Cliff and (K>0) then H-=2.7;
        V.Position:=Vector3((3+Dist[K])*Side,H,Along*Side);
        V.UV:=Vector2(Along*0.1,Dist[K]*0.1);
        V.OsmId:=ROAD_LANDING_OWNER;
        Idx:=Comp.AppendVertex(V,GROUND_MAT_PAVEMENT);
        if K=0 then begin
          V.OsmId:=10;
          Other:=Comp.AppendVertex(V,GROUND_MAT_ROAD_MINOR);
          Check(Comp.Verts[Other].PoolIdx=Comp.Verts[Idx].PoolIdx,'shared road edge');
        end;
      end;
      Check(Comp.VertexCount-Base=18,'number of samples per landing');
    end;
    V.Position:=Vector3(8,10,5);V.OsmId:=611;
    Other:=Comp.AppendVertex(V,GROUND_MAT_PAVEMENT);
    V.Position:=Vector3(6,5.51,0);V.OsmId:=612;
    NearWalk:=Comp.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
    V.Position:=Vector3(6,1.51,0);V.OsmId:=613;
    LowerWalk:=Comp.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
    if Bank then begin
      Plan.AddBankEnd(Vector3(8,5.6,0),Vector3(-1,0,0),2);
      Plan.AddBankEnd(Vector3(-7,5.4,0),Vector3(-1,0,0),2);
      Plan.AddBankEnd(Vector3(-6,5.3,5),Vector3(1,0,0),2)
    end;
    Plan.GradeLandings(Comp);
    if Bank then TrueY:=5.36 else TrueY:=5.51;
    Check(Abs(Comp.PositionOf(NearWalk).Y-TrueY)<0.0001,'bridge approach behind ramp');
    Check(Abs(Comp.PositionOf(LowerWalk).Y-1.51)<0.0001,'lower footway untouched');
    Check(Abs(Comp.PositionOf(Other).Y-10)<0.00001,'other pavement remains unchanged');
    for K:=0 to Other-1 do begin
      V.Position:=Comp.PositionOf(K);
      if Cliff then H:=0.10 else H:=0.14;
      TrueY:=5+0.026*V.Position.Z;
      if Bank and (V.Position.X>0) then
        TrueY+=(5.6-TrueY)*(V.Position.X-3)/5
      else TrueY+=H*(Abs(V.Position.X)-3)/1.65;
      Check(Abs(V.Position.Y-TrueY)<0.0001,'continuous crosswalk grade');
    end;
  finally Comp.Free;L.Free;Plan.Free end;
end;
begin
  Data:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(59,60));
  G:=TGroundCompositeMesh.Create;Q:=nil;M:=nil;
  try
    Rect(-3,-30,3,30,13);Rect(-20,-30,-3,30,0);Rect(3,-30,20,30,0);
    W:=TOSMWay.Create(10);W.Tags.Add('highway','residential');Data.AddWay(W);
    SetLength(Roads,1);Roads[0]:=Default(TRoadCenterlineSeg);
    Roads[0].Z0:=-30;Roads[0].Z1:=30;Roads[0].Width:=6;Roads[0].WayId:=10;
    N:=TOSMNode.Create(100,P.Unproject(3.65,2.35));
    N.Tags.Add('rezvivo:photo_sign','crossing_right');N.Tags.Add('direction','180');Data.AddNode(N);
    M:=BuildCrossings(Data,P,Roads,G,Stats,Q);
    Check((M<>nil) and (Stats.Signs=1),'observed roadside sign uses native atlas');
    Check(M.VertexCount=40,'one support plus two-sided board, no duplicate pole');
    for I:=0 to M.VertexCount-1 do Check(M.Vertices[I].Position.Y>=4.999,'sign is grounded, no buried mesh');
    M.Free;M:=nil;
    N:=TOSMNode.Create(200,P.Unproject(0,0));
    N.Tags.Add('highway','crossing');N.Tags.Add('rezvivo:photo_crossing','yes');Data.AddNode(N);
    M:=BuildCrossings(Data,P,Roads,G,Stats,Q);
    Check((Stats.Crossings=1) and (Stats.Bumps=0),'observed zebra does not invent speed bumps');
    Check(Stats.Signs=2,'observed sign replaces adjacent inferred support');
    SignVerts:=0;
    for I:=0 to M.VertexCount-1 do if M.Vertices[I].OsmId=100 then Inc(SignVerts);
    Check(SignVerts=40,'observed support not duplicated by crossing');
    Check(not RoadFurnitureOpaque(StreetPanelUV(SIGN_WHITE,0,0.5,0.0).X),
      'paint cannot cast a separate shadow');
    Check(RoadFurnitureOpaque(StreetPanelUV(SIGN_RUBBER,4,0.5,0.0).X),
      'physical rubber still casts a shadow');
    Check(RoadFurnitureOpaque(RoadFurnitureUV(SIGN_WHITE,0,0).X),
      'white posts keep their material');
    CheckPaint(0,10);
    CheckBentDeck;
    Check(G.TriangleCount=6,'no extra physical ground layer from photo crossing');
    M.Free;M:=nil;
    N:=Data.FindNode(100);N.Position:=P.Unproject(0,12);
    N.LatE7:=Round(N.Position.Lat*1e7);N.LonE7:=Round(N.Position.Lon*1e7);
    M:=BuildCrossings(Data,P,Roads,G,Stats,Q);SignVerts:=0;
    for I:=0 to M.VertexCount-1 do if M.Vertices[I].OsmId=100 then Inc(SignVerts);
    Check(SignVerts=0,'invalid sign in a travel lane is not emitted');
    CheckLandings(False);
    CheckLandings(True);
    CheckLandings(False,True);
  WriteLn('PASS ',Checks,' native photo crossing checks');
  finally M.Free;Q.Free;G.Free;P.Free;Data.Free end;
end.

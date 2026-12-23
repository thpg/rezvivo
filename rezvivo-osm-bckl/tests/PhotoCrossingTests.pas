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
procedure CheckLandings;
const
  Dist: array[0..4]of Single=(0,0.54,0.97,1.14,1.65);
var
  Plan:TCrossingPlan;
  R:TLatRingBag;
  L:TMesh;
  Comp:TGroundCompositeMesh;
  V:TMeshVertex;
  Side,K,J,Idx,Other,Base:Integer;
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
    Plan.GradeLandings(Comp);
    Check(Abs(Comp.PositionOf(Other).Y-10)<0.00001,'other pavement remains unchanged');
    for K:=0 to Other-1 do begin
      V.Position:=Comp.PositionOf(K);
      TrueY:=5+0.026*V.Position.Z+0.14*(Abs(V.Position.X)-3)/1.65;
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
    SignVerts:=0;
    for I:=0 to M.VertexCount-1 do if M.Vertices[I].UV.X<0 then begin
      Inc(SignVerts);
      Check((M.Vertices[I].Position.Y>5.0) and (M.Vertices[I].Position.Y<5.004),
        'paint follows the road within four millimetres');
      Check(Abs(Frac(M.Vertices[I].UV.Y)*8-Round(Frac(M.Vertices[I].UV.Y)*8))<0.0001,
        'paint stays continuous across deck subdivisions');
    end;
    Check(SignVerts=5*8*4,'five strips on a six metre carriageway');
    Check(G.TriangleCount=6,'no extra physical ground layer from photo crossing');
    M.Free;M:=nil;
    N:=Data.FindNode(100);N.Position:=P.Unproject(0,12);
    N.LatE7:=Round(N.Position.Lat*1e7);N.LonE7:=Round(N.Position.Lon*1e7);
    M:=BuildCrossings(Data,P,Roads,G,Stats,Q);SignVerts:=0;
    for I:=0 to M.VertexCount-1 do if M.Vertices[I].OsmId=100 then Inc(SignVerts);
    Check(SignVerts=0,'invalid sign in a travel lane is not emitted');
    CheckLandings;
  WriteLn('PASS ',Checks,' native photo crossing checks');
  finally M.Free;Q.Free;G.Free;P.Free;Data.Free end;
end.

program SubwayGeometryTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dOsmData,Osm3dGeomMesh,
  Osm3dGroundComposite,Osm3dGroundSurfaceQuery,Osm3dGeomFences,
  Osm3dPedestrianLevels,Osm3dPedestrianSubways,Osm3dSubwayGraph,Osm3dWalkFittings,
  Osm3dRenderGrass,Osm3dTileX3D;

var Checks:Integer;
procedure Check(B:Boolean;const Note:string);
begin
  Inc(Checks);if not B then raise Exception.Create(Note)
end;

procedure Tags;
var W:TOSMWay;I:Integer;Ok:Boolean;
const
  Values:array[0..6] of string=('-1;0','0; -1','-1','-2;-1','0;1','-1;1','B1');
  Kinds:array[0..6] of TWalkLevel=(wlEntrance,wlEntrance,wlBelow,wlBelow,wlOutdoor,wlOutdoor,wlOutdoor);
begin
  for I:=0 to High(Values) do begin
    W:=TOSMWay.Create(I+1);
    try
      W.Tags.Add('barrier','wall');W.Tags.Add('level',Values[I]);
      Check(IndoorWalkLevel(W.Tags)=wlOutdoor,'level cannot infer indoor');
      W.Tags.Add('indoor','wall');
      Check(IndoorWalkLevel(W.Tags)=Kinds[I],'indoor level '+Values[I]);
      TFenceBuilder.ParseFenceParams(W.Tags,W.Id,Ok);
      Check(Ok=(Kinds[I]=wlOutdoor),'indoor wall appeared on ground')
    finally W.Free end
  end
end;

{ Use the generator's mesh as a streamed surface. Blades must not
  originate inside the cap, while a separate grass level stays intact. }
procedure CheckMouth(M:TGroundCompositeMesh;Expected:Boolean);
var
  Model:TTileModel;Rec:TTileMeshRec;V:TMeshVertex;Source:TPreparedGrassSource;
  I,J:Integer;Area,Before:Single;
  function Measure:Single;
  var K:Integer;
  begin
    Result:=0;
    for K:=0 to High(Source.Triangles) do with Source.Triangles[K] do
      Result+=Abs(TVector3.CrossProduct(B-A,C-A).Y)*0.5
  end;
begin
  Model:=TTileModel.Create;Rec:=Default(TTileMeshRec);
  Rec.Mesh:=TMesh.Create('subway lawn');
  try
    V:=Default(TMeshVertex);SetLength(Rec.MatIds,M.VertexCount);
    for I:=0 to M.VertexCount-1 do begin
      V.Position:=M.PositionOf(I);V.Normal:=M.NormalOf(I);V.OsmId:=M.OsmIdOf(I);
      Rec.Mesh.AddVertex(V);Rec.MatIds[I]:=M.MatIdOf(I)
    end;
    for I:=0 to M.TriangleCount-1 do
      Rec.Mesh.AddTriangle(M.Indices[3*I],M.Indices[3*I+1],M.Indices[3*I+2]);
    for J:=0 to 1 do begin
      Source:=PrepareGrassTileSource(Rec.Mesh,Rec.MatIds,0,0,1,CaptureGrassSourceRules,GROUND_MAT_GRASS);
      if not Expected then begin Check(Length(Source.Parapets)=0,'phantom stair cap');Exit end;
      Check(Length(Source.Parapets)=2,'missing lintel halves');
      if J<>0 then for I:=0 to High(Source.Triangles) do with Source.Triangles[I] do begin
        A.Y+=3;B.Y+=3;C.Y+=3
      end;
      Before:=Measure;
      ClipGrassAtStructures(Source,Model,Rec,0,0,1);
      Area:=Before-Measure;
      if J=0 then Check((Area>0.15) and (Area<0.7),'wrong grass exclusion at portal')
      else Check(Abs(Area)<0.001,'changed grass on another level')
    end
  finally Rec.Mesh.Free;Model.Free end
end;

procedure Exercise(Reverse,Detached,Obstruction:Boolean);
var
  D:TOSMDataset;P:TLocalProjection;M:TGroundCompositeMesh;Q:TGroundSurfaceQuery;
  A,B,C,E,I,J,K,Entries:Integer;
  W:TOSMWay;V:TMeshVertex;Hit:TSurfaceHit;H,Prev,Delta:Single;
  X,Y,Z:TVector3;
  Plan:TWalkFittings;Rails:TMesh;
  procedure Node(Id:Integer;PX,PZ:Single);
  begin
    D.AddNode(TOSMNode.Create(Id,P.Unproject(Vector3(PX,0,PZ))))
  end;
  function Axis(Id,U,V:Integer;const What,Level,Steps:string):TOSMWay;
  begin
    Result:=TOSMWay.Create(Id);
    if Reverse then Result.NodeRefs:=[V,U] else Result.NodeRefs:=[U,V];
    Result.Tags.Add('highway',What);Result.Tags.Add('indoor','yes');
    Result.Tags.Add('level',Level);
    if Steps<>'' then Result.Tags.Add('step_count',Steps);
    D.AddWay(Result)
  end;
  procedure Slab(Low,High:Single;Material:Integer);
    function Vertex(PX,PZ:Single):Integer;
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(PX,104,PZ);
      V.Normal:=Vector3(0,1,0);V.OsmId:=91;
      Result:=M.AppendVertex(V,Material)
    end;
  begin
    A:=Vertex(-20,Low);B:=Vertex(-20,High);
    C:=Vertex(20,High);E:=Vertex(20,Low);
    M.AppendTriangle(A,B,C);M.AppendTriangle(A,C,E)
  end;
begin
  D:=TOSMDataset.Create;
  P:=TLocalProjection.Create(TLatLon.Make(53,30));
  M:=TGroundCompositeMesh.Create('subway-test');Q:=nil;Rails:=nil;Plan:=Default(TWalkFittings);
  try
    Node(1,0,-12);Node(2,0,0);Node(3,0,3.8);Node(4,0,5.6);Node(5,0,10);
    Node(6,0,0);
    W:=Axis(1,1,2,'footway','-1','');W.Tags.Add('tunnel','yes');
    Axis(2,IfThen(Detached,6,2),3,'steps','-1;0','10');
    Axis(3,3,4,'footway','0;-1','');
    Axis(4,4,5,'steps','-1;0','10');
    Slab(-20,-8,GROUND_MAT_GRASS);
    Slab(-8,-4,GROUND_MAT_ROAD_MAJOR);
    Slab(-4,1,GROUND_MAT_GRASS);
    Slab(1,3,IfThen(Obstruction,GROUND_MAT_ROAD_MINOR,GROUND_MAT_GRASS));
    Slab(3,20,GROUND_MAT_GRASS);
    Entries:=AppendPedestrianSubways(D,P,M,@Plan);
    CheckMouth(M,not (Detached or Obstruction));
    Q:=TGroundSurfaceQuery.Create(M);
    Check(Q.Sample(0,-6,Hit) and (Hit.MaterialId=GROUND_MAT_ROAD_MAJOR)
      and (Abs(Hit.Position.Y-104)<0.005),'motor road above corridor changed');
    if Detached or Obstruction then begin
      Check(Entries=0,'unconnected or obstructed entrance');
      Check(Plan.Count=0,'detached rail at a rejected entrance');
      Check(M.TriangleCount=10,'cut through unrelated ground');Exit
    end;
    Check(Entries=1,'connected entry not found');
    J:=0;
    for I:=0 to Plan.Count-1 do with Plan.Items[I] do begin
      if Radius=0 then Inc(J) else Check((B-A).Length<5,'oversize railing');
      Check((A.Y>100) and (A.Y<106) and (B.Y>100) and (B.Y<106),'floating rail')
    end;
    Check(J=20,'one tread edge per step');
    EmitWalkFittings(Plan,Rails);
    Check((Rails<>nil) and (Rails.VertexCount>300) and (Plan.Count=0),'missing handrails');
    for I:=0 to Rails.VertexCount-1 do begin
      X:=Rails.VertexAt[I].Position;
      Check((Abs(X.X)<1.2) and (X.Y>100) and (X.Y<106) and
        (X.Z>=-0.1) and (X.Z<=10.1),'rail outside stairwell')
    end;
    Check(Q.Sample(0,-6,Hit,False,101.1) and (Hit.Owner=1) and
      (Hit.MaterialId=GROUND_MAT_ROAD_FOOTWAY),'missing covered walkway');
    for I:=0 to M.TriangleCount-1 do begin
      X:=M.PositionOf(M.Indices[I*3]);Y:=M.PositionOf(M.Indices[I*3+1]);Z:=M.PositionOf(M.Indices[I*3+2]);
      Check(TVector3.CrossProduct(Y-X,Z-X).LengthSqr>1e-12,'degenerate face')
    end;
     { Sample selects the uppermost support within 0.75 m of its reference. }
    Check(Q.Sample(0,10.025,Hit,False,103.225) and (Hit.Owner=4) and
      (Hit.Position.Y>103.81) and (Hit.Position.Y<103.98),'open front of street landing');
    for K:=-1 to 1 do begin
      Prev:=-1;J:=0;
      for I:=1 to 498 do begin
        Check(Q.Sample(K*0.47,I*0.02,Hit),'hole in stairwell');
        Check(Hit.MaterialId=GROUND_MAT_ROAD_FOOTWAY,'ground obstructs staircase');
        H:=Hit.Position.Y;
        if Prev>0 then begin
          Delta:=H-Prev;
          Check((Delta>-0.01) and (Delta<0.18),'invalid rise');
          if Delta>0.08 then Inc(J)
        end;
        Prev:=H;
        if (I>205) and (I<263) then
          Check((Hit.Owner=3) and (Abs(H-102.4525)<0.013),'intermediate landing')
      end;
      Check(J=20,'wrong number of explicit risers');
      Check(Abs(Prev-104)<0.014,'upper landing separated')
    end
  finally Rails.Free;Q.Free;M.Free;P.Free;D.Free end;
end;

begin
  Tags;Exercise(False,False,False);Exercise(True,False,False);
  Exercise(False,True,False);Exercise(False,False,True);
  WriteLn('PASS underground approaches, ',Checks,' checks')
end.

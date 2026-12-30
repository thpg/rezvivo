program VegetationGroundContactTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeomMesh,Osm3dGroundComposite,
  Osm3dGroundSurfaceQuery,Osm3dRoadsideTrees,Osm3dGeomVegetation;
var C:TGroundCompositeMesh;Q:TGroundSurfaceQuery;H:TSurfaceHit;
  I,J,Checks:Integer;X,Z,Y:Single;
procedure Check(B:Boolean;const Msg:string);
begin Inc(Checks);if not B then raise Exception.Create(Msg) end;
procedure Plane(Y0,Slope:Single);
var V:TMeshVertex;K:Integer;
begin
  K:=C.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
  V.Position:=Vector3(0,Y0,0);C.AppendVertex(V,GROUND_MAT_TERRAIN);
  V.Position:=Vector3(20,Y0+20*Slope,0);C.AppendVertex(V,GROUND_MAT_TERRAIN);
  V.Position:=Vector3(20,Y0+20*Slope,20);C.AppendVertex(V,GROUND_MAT_TERRAIN);
  V.Position:=Vector3(0,Y0,20);C.AppendVertex(V,GROUND_MAT_TERRAIN);
  C.AppendTriangle(K,K+2,K+1);C.AppendTriangle(K,K+3,K+2);
  C.TrimArrays;
end;
procedure Street;
var V:TMeshVertex;Plants:TTreeInstanceArray;Stats:TPlantPlacementStats;
    P0,P1,T:Integer;
  procedure Rect(X0,X1,Height:Single;Mat:Integer);
  var B:Integer;
  begin
    B:=C.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    V.UV:=Vector2(0,0);V.Position:=Vector3(X0,Height,0);C.AppendVertex(V,Mat);
    V.UV:=Vector2(1,0);V.Position:=Vector3(X1,Height,0);C.AppendVertex(V,Mat);
    V.UV:=Vector2(1,1);V.Position:=Vector3(X1,Height,70);C.AppendVertex(V,Mat);
    V.UV:=Vector2(0,1);V.Position:=Vector3(X0,Height,70);C.AppendVertex(V,Mat);
    C.AppendTriangle(B,B+2,B+1);C.AppendTriangle(B,B+3,B+2);
  end;
begin
  C:=TGroundCompositeMesh.Create;Q:=nil;
  try
    Rect(-15,-10,100.13,GROUND_MAT_GRASS);
    Rect(-10,10,100,GROUND_MAT_ROAD_MAJOR);
    Rect(10,12,100,GROUND_MAT_ROAD_FOOTWAY);
    Rect(12,18,100.23,GROUND_MAT_GRASS);
    Rect(12,18,108,GROUND_MAT_ROAD_MAJOR);
    Rect(-20,-15,100,GROUND_MAT_WATER);
    C.TrimArrays; Q:=TGroundSurfaceQuery.Create(C);
    SetLength(Plants,6);
    for T:=0 to 5 do with Plants[T] do begin
      X:=-9; Z:=8+T*9;Y:=99.5;MappedTreeKey:=10+T;
      Scale:=1.01+T/10;Procedural.LatE7:=1000+T;
    end;
    Plants[1].X:=9.6;Plants[2].X:=15;Plants[3].X:=0;
    Plants[4].MappedTreeKey:=0;Plants[5].X:=-10.11;
    Stats:=GroundRoadsidePlants(nil,nil,Q,Plants);
    Check((Stats.Shifted=3) and (Stats.Omitted=2) and (Length(Plants)=4),'mapped trees remapped at asphalt edge');
    Check((Plants[0].X< -10.46) and (Plants[1].X>12.46),'road and adjoining path clear');
    Check((Plants[2].X=15) and (Abs(Plants[2].Y-100.23)<0.001),'tree below elevated deck unchanged');
    Check((Plants[3].MappedTreeKey=15) and (Plants[3].Procedural.LatE7=1005),'tree identity preserved after compaction');
    for T:=0 to High(Plants) do with Plants[T] do begin
      Check(Q.Sample(X,Z,H,False,Y) and (Abs(H.Position.Y-Y)<0.001),'ground contact');
      Check(not Q.NearMaterial(H.Position,0.44,GROUND_MAT_ROAD_MAJOR),'trunk clearance');
    end;
    P0:=Length(Plants);
    Stats:=GroundRoadsidePlants(nil,nil,Q,Plants);
    P1:=Length(Plants);
    Check((P1=P0) and (Stats.Shifted+Stats.Omitted=0),'idempotent correction');
  finally Q.Free;C.Free end;
end;
begin
  Street;
  C:=TGroundCompositeMesh.Create;Q:=nil;
  try
    Plane(100,0.35);Plane(120,0);Q:=TGroundSurfaceQuery.Create(C);
    for I:=0 to 39 do for J:=0 to 39 do begin
      X:=I*0.5+0.1;Z:=J*0.5+0.1;Y:=100+X*0.35;
      Check(Q.Sample(X,Z,H,False,Y+3),'lowered slope has support');
      Check(Abs(H.Position.Y-Y)<0.001,'root follows lowered final mesh, not bridge');
      Check(Q.Sample(X,Z,H,False,Y-3),'raised slope has support');
      Check(Abs(H.Position.Y-Y)<0.001,'root follows raised final mesh, not bridge');
      Check(Q.Sample(X,Z,H),'ordinary surface query still hits');
      Check(Abs(H.Position.Y-120)<0.001,'ordinary query remains topmost');
    end;
    Check(not Q.Sample(-2,4,H,False,100),'outside mesh keeps previous height');
    Plane(99,0.35);Q.IncludeAppended;
    Check(Q.Sample(5,5,H,False,100),'appended lower surface indexed');
    Check(Abs(H.Position.Y-100.75)<0.001,'fallback uses lowest surface above reference');
    Writeln('PASS ',Checks,' vegetation ground checks');
  finally Q.Free;C.Free end;
end.

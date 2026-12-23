program StreetFurnitureTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeomMesh, Osm3dGeomPlates,
  Osm3dGeomPOI, Osm3dGroundComposite, Osm3dGroundSurfaceQuery, Osm3dStreetFurniture,
  Osm3dGeomRoads, Osm3dVehicleData, Osm3dCarveGround, Osm3dCarveLattice;
var C:TGroundCompositeMesh;Ground:TGroundSurfaceQuery;Items:TPOIInstanceArray;
    Names:TPlateTileAnchorArray;Signs,Metal,Glass,Base:TMesh;I:Integer;
    Roads:TRoadCenterlineSegArray;Paving:TLatRingBag;
    V:TMeshVertex;P:TVector3;Lo,Hi:Single;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S) end;
procedure Strip(StartZ,EndZ:Single;Mat:Integer);
var N:Integer;
  procedure Point(X,Z:Single);
  begin
    V.Position:=Vector3(X,9+X*0.06+Z*0.09,Z);C.AppendVertex(V,Mat);
  end;
begin
  N:=C.VertexCount;Point(-15,StartZ);Point(15,StartZ);Point(-15,EndZ);Point(15,EndZ);
  C.AppendTriangle(N,N+2,N+1);C.AppendTriangle(N+1,N+2,N+3);
end;
begin
  C:=TGroundCompositeMesh.Create;
  Signs:=TMesh.Create;Metal:=TMesh.Create;Base:=TMesh.Create;Glass:=TMesh.Create;
  Ground:=nil;
  try
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    C.ReserveForSlice(8,4);
    Strip(-10,0,GROUND_MAT_TERRAIN);Strip(0,10,GROUND_MAT_ROAD_MINOR);C.TrimArrays;
    Ground:=TGroundSurfaceQuery.Create(C);
    SetLength(Items,3);
    P:=Vector3(0,10,0.2);Items[0].Kind:=pkxBusStop;Items[0].Position:=P;
    Items[1].Kind:=pkxBench;Items[1].Position:=Vector3(3,12,-2);
    Items[2].Kind:=pkxLampRoad;Items[2].Position:=P;
    SetLength(Names,2);Names[0].IsStop:=True;Names[0].StopY:=P.Y;
    Names[0].AnchorZ:=P.Z;Names[0].VertEnd:=1;Names[1].VertStart:=1;Names[1].VertEnd:=2;
    V.Position:=P+Vector3(0,2.29,0.75);Signs.AddVertex(V);
    V.Position:=P;Signs.AddVertex(V);
    SetLength(Roads,1);
    Roads[0].Width:=6;Roads[0].X0:=-30;Roads[0].X1:=30;
    Roads[0].Z0:=6.4;Roads[0].Z1:=6.4;
    Roads[0].Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD;
    Roads[0].IsBridge:=True;
    AppendStopAprons(Items,Roads,Paving);Check(Paving.N=0,'bridge projected an apron underneath');
    Roads[0].IsBridge:=False;
    Roads[0].Z0:=9.4; Roads[0].Z1:=9.4;
    AppendStopAprons(Items,Roads,Paving);
    Check(Paving.N=1,'no hardstanding across broad grass verge');
    Paving:=Default(TLatRingBag);Roads[0].Z0:=6.4;Roads[0].Z1:=6.4;
    AppendStopAprons(Items,Roads,Paving);
    Check((Paving.N=1) and (Length(Paving.Rings[0])=4),'no shelter paving');
    Hi:=-100;Lo:=100;
    for I:=0 to 3 do begin
      Hi:=Max(Hi,LatToWorld(Paving.Rings[0][I].Z));
      Lo:=Min(Lo,LatToWorld(Paving.Rings[0][I].X));
    end;
    Check((Hi>3.4)and(Hi<3.7)and(Lo< -2.46),'boarding or side access truncated');
    GroundStreetFurniture(Ground,Items,Signs,Names);
    Check(Items[0].Position.Z< -0.75,'shelter slab intrudes into lane');
    Check(Items[0].Position.Z> -1.151,'unnecessary shelter displacement');
    Check(Abs(Items[0].Position.Y-(9+Items[0].Position.Z*0.09+0.06*1.54+0.09*0.75-0.045))<0.001,'slope height');
    Check((Signs.VertexAt[0].Position-Items[0].Position-Vector3(0,2.29,0.75)).Length<0.001,'name detached from shelter');
    Check((Signs.VertexAt[1].Position-P).Length<0.001,'unrelated sign moved');
    Check(Abs(Items[1].Position.Y-9)<0.001,'bench floating');
    Check((Items[2].Position-P).Length<0.001,'lamp lost its own placement rules');
    TPOIBuilderExt.AppendBusStop(Base,Vector3(0,0,0),Metal,Glass);
    Check((Metal.TriangleCount>70)and(Glass.TriangleCount=8),'stop template');
    Lo:=100;Hi:=-100;
    for I:=0 to Base.VertexCount-1 do begin
      Lo:=Min(Lo,Base.VertexAt[I].Position.Y);
      Hi:=Max(Hi,Base.VertexAt[I].Position.Y)
    end;
    Check((Lo< -0.42)and(Hi>2.54),'foundation or roof missing');
    Check(Items[0].Height=0,'natural terrain must keep the slab');
    Ground.Free;Ground:=nil;C.Free;C:=TGroundCompositeMesh.Create;
    C.ReserveForSlice(4,2);Strip(-10,10,GROUND_MAT_PAVEMENT);C.TrimArrays;
    Ground:=TGroundSurfaceQuery.Create(C);
    Items[0].Position:=Vector3(0,10,0);
    GroundStreetFurniture(Ground,Items,nil,Names);
    Check(Abs(Items[0].Height-2.5)<0.001,'redundant slab on solid pavement');
    Check(Abs(Items[0].Position.Y+0.09-9)<0.001,'seat not aligned with grade');
    WriteLn('PASS final surface, level plinth, sign alignment, lane separation, batched panels');
  finally Ground.Free;Signs.Free;Metal.Free;Base.Free;Glass.Free;C.Free end;
end.

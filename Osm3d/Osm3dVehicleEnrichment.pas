unit Osm3dVehicleEnrichment;
{$mode objfpc}{$H+}
interface
uses Osm3dTileX3D,Osm3dOsmData;
function NeedsVehicleEnrichment(Model:TTileModel):Boolean;
{ Only optional vehicle/traffic arrays are changed. Meshes, authored model
  placements, buildings, vegetation and photo metadata remain untouched. }
procedure EnrichVehicleLayer(Model:TTileModel;Data:TOSMDataset);
procedure RefreshVehicleSurfaceHeights(Model:TTileModel);
implementation
uses Math,Generics.Collections,CastleVectors,Osm3dGeoMath,Osm3dGeomMesh,Osm3dGroundComposite,Osm3dSceneMaterials,
  Osm3dGroundSurfaceQuery,Osm3dGeomRoads,Osm3dRoadTraffic,Osm3dParking,
  Osm3dVehicleData,Osm3dOsmIndex,Osm3dBuildingObstacleIndex,Osm3dGenerationProgress;
{$I Osm3dVehicleRoadMatch.inc}
procedure RefreshVehicleSurfaceHeights(Model:TTileModel);
var Ground:TGroundCompositeMesh;Surface:TGroundSurfaceQuery;MR:TTileMeshRec;
  I,J,Base:Integer;R:TTileRoadSeg;Cars:TTileVehicles;H,A,B:TSurfaceHit;
  P,Dir,Right,Dim:TVector3;D:Single;
begin
  if(Model=nil)or((Length(Model.Vehicles)=0)and(Model.RoadSegCount=0))then Exit;
  Ground:=TGroundCompositeMesh.Create;Surface:=nil;
  try
    for I:=0 to Model.MeshCount-1 do begin
      MR:=Model.Meshes[I];if(MR.Mesh=nil)or(MR.Material<>smkSurface)or(Length(MR.MatIds)<>MR.Mesh.VertexCount)then Continue;
      Base:=Ground.VertexCount;
      for J:=0 to MR.Mesh.VertexCount-1 do Ground.AppendVertex(MR.Mesh.VertexAt[J],MR.MatIds[J]);
      for J:=0 to MR.Mesh.TriangleCount-1 do Ground.AppendTriangle(Base+MR.Mesh.IndexAt[J*3],
        Base+MR.Mesh.IndexAt[J*3+1],Base+MR.Mesh.IndexAt[J*3+2]);
    end;
    if Ground.TriangleCount=0 then Exit;
    Ground.TrimArrays;Surface:=TGroundSurfaceQuery.Create(Ground);
    for I:=0 to Model.RoadSegCount-1 do begin
      R:=Model.RoadSegs[I];if(R.Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0 then Continue;
      { This query contains ground, not bridge decks. Disable an unknown
        corrected deck instead of sending cars onto an obsolete height. }
      if R.IsBridge or((R.Traffic.Flags and(TRAFFIC_BRIDGE or TRAFFIC_TUNNEL))<>0)then
        R.Traffic.Flags:=R.Traffic.Flags and not TRAFFIC_HEIGHT_VALID
      else if Surface.Sample(R.X0,R.Z0,A,False,-1e20)and Surface.Sample(R.X1,R.Z1,B,False,-1e20)then begin
        R.Traffic.Y0:=A.Position.Y;R.Traffic.Y1:=B.Position.Y;
      end;
      Model.SetRoadSeg(I,R);
    end;
    Cars:=Copy(Model.Vehicles,0,Length(Model.Vehicles));
    for I:=0 to High(Cars)do begin
      P:=Cars[I].Position;
      if not Surface.Sample(P.X,P.Z,H,False,-1e20)then Continue;
      Cars[I].Position.Y:=H.Position.Y+0.015;
      Dim:=VehicleDimensions(Cars[I].ModelId);Dir:=Vector3(Sin(Cars[I].Yaw),0,Cos(Cars[I].Yaw));
      Right:=Vector3(Dir.Z,0,-Dir.X);D:=Dim.Z*0.3;
      if Surface.Sample(P.X+Dir.X*D,P.Z+Dir.Z*D,A,False,H.Position.Y)and
        Surface.Sample(P.X-Dir.X*D,P.Z-Dir.Z*D,B,False,H.Position.Y)then
        Cars[I].Pitch:=-ArcTan2(A.Position.Y-B.Position.Y,D*2);
      D:=Dim.X*0.4;
      if Surface.Sample(P.X+Right.X*D,P.Z+Right.Z*D,A,False,H.Position.Y)and
        Surface.Sample(P.X-Right.X*D,P.Z-Right.Z*D,B,False,H.Position.Y)then
        Cars[I].Roll:=ArcTan2(A.Position.Y-B.Position.Y,D*2);
    end;
    Model.Vehicles:=Cars;
  finally Surface.Free;Ground.Free end;
end;

function RoadNeedsVehicleEnrichment(const R:TTileRoadSeg):Boolean;
begin
  if R.IsBridge or((R.Traffic.Flags and(TRAFFIC_BRIDGE or TRAFFIC_TUNNEL))<>0)then Exit(False);
  Result:=((R.Traffic.Flags and TRAFFIC_KNOWN)=0)or
    (MotorRoad(R.Traffic)and
     (((R.Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0)or
      ((R.Traffic.Flags and TRAFFIC_RULES_VALID)=0)or
      (R.Traffic.NodeA=0)or(R.Traffic.NodeB=0)));
end;
function NeedsVehicleEnrichment(Model:TTileModel):Boolean;
var I:Integer;
begin
  Result:=False;if(Model=nil)or(Model.RoadSegCount=0)then Exit;
  if Model.VehicleEnrichmentChecked then Exit;
  for I:=0 to Model.RoadSegCount-1 do
    if RoadNeedsVehicleEnrichment(Model.RoadSegs[I])then Exit(True);
end;
procedure EnrichVehicleLayer(Model:TTileModel;Data:TOSMDataset);
var Ground:TGroundCompositeMesh;Surface:TGroundSurfaceQuery;Proj:TLocalProjection;
  Buildings:TBuildingObstacleIndex;RoadIndex:TOsmRoadIndex;
  I,J,K,Base:Integer;MR:TTileMeshRec;R:TTileRoadSeg;
  HA,HB,HM:TSurfaceHit;Cars:TTileVehicles;LL:TLatLon;LeftHand,Reverse:Boolean;
  Matches:TVehicleRoadMatches;Edge:TVehicleRoadMatch;
  Roads:array of TTileRoadSeg;
begin
  if not NeedsVehicleEnrichment(Model)or(Data=nil)then Exit;
  Proj:=TLocalProjection.Create(Model.Origin);Ground:=TGroundCompositeMesh.Create;
  Surface:=nil;Buildings:=nil;RoadIndex:=nil;Matches:=nil;
  try
    { Use the ready tile's final surface, including photo/height edits. No DEM
      request and no complete tile generation is triggered here. }
    for I:=0 to Model.MeshCount-1 do begin
      MR:=Model.Meshes[I];if(MR.Mesh=nil)or(MR.Material<>smkSurface)or(Length(MR.MatIds)<>MR.Mesh.VertexCount)then Continue;
      Base:=Ground.VertexCount;
      for J:=0 to MR.Mesh.VertexCount-1 do Ground.AppendVertex(MR.Mesh.VertexAt[J],MR.MatIds[J]);
      for J:=0 to MR.Mesh.TriangleCount-1 do Ground.AppendTriangle(Base+MR.Mesh.IndexAt[J*3],
        Base+MR.Mesh.IndexAt[J*3+1],Base+MR.Mesh.IndexAt[J*3+2]);
    end;
    if Ground.TriangleCount=0 then Exit;
    Ground.TrimArrays;Surface:=TGroundSurfaceQuery.Create(Ground);LeftHand:=DatasetLeftHandTraffic(Data);
    Matches:=TVehicleRoadMatches.Create(Data,Proj,LeftHand);
    SetLength(Roads,Model.RoadSegCount);
    for I:=0 to High(Roads)do Roads[I]:=Model.RoadSegs[I];
    Cars:=Model.Vehicles;
    for I:=0 to Model.RoadSegCount-1 do begin
      if(I and 127)=0 then CheckGenerationCancelled;
      R:=Model.RoadSegs[I];if not RoadNeedsVehicleEnrichment(R)then Continue;
      if not Matches.Match(R,Edge,Reverse)then Continue;
      R.Traffic:=Edge.Info;
      if MotorRoad(R.Traffic)and not R.IsBridge and
        ((R.Traffic.Flags and(TRAFFIC_BRIDGE or TRAFFIC_TUNNEL))=0)then begin
        if Surface.Sample(R.X0,R.Z0,HA,False,-1e20)and
          Surface.Sample(R.X1,R.Z1,HB,False,-1e20)and
          Surface.Sample((R.X0+R.X1)*0.5,(R.Z0+R.Z1)*0.5,HM,False,-1e20)and
          (HA.Normal.Y>0.65)and(HB.Normal.Y>0.65)and(HM.Normal.Y>0.65)and
          (HA.MaterialId<>20)and(HB.MaterialId<>20)and(HM.MaterialId<>20)then begin
          { Node direction tags are interpreted in OSM way order first. }
          if Reverse then begin
            SetTrafficEndpoints(R.Traffic,Edge.A,Edge.B,HB.Position.Y,HA.Position.Y);
            ReverseVehicleRoadInfo(R.Traffic);
            R.Traffic.NodeA:=Edge.B.Id;R.Traffic.NodeB:=Edge.A.Id;
            R.Traffic.Y0:=HA.Position.Y;R.Traffic.Y1:=HB.Position.Y;
          end else SetTrafficEndpoints(R.Traffic,Edge.A,Edge.B,HA.Position.Y,HB.Position.Y);
          R.Traffic.Flags:=R.Traffic.Flags or TRAFFIC_HEIGHT_VALID;
        end;
      end;
      Roads[I]:=R;
    end;
    if Length(Model.Vehicles)=0 then begin
      RoadIndex:=TOsmRoadIndex.Build(Data,Proj);Buildings:=TBuildingObstacleIndex.Create;
      Buildings.AddObstacles(Model.BuildingObstacles,0);
      Cars:=BuildParkedVehicles(Data,Proj,nil,Surface,RoadIndex,Buildings);K:=0;
      for I:=0 to High(Cars)do begin
        LL:=Proj.Unproject(Cars[I].Position.X,Cars[I].Position.Z);
        if(LL.Lat<Model.Box.MinLat)or(LL.Lat>=Model.Box.MaxLat)or
          (LL.Lon<Model.Box.MinLon)or(LL.Lon>=Model.Box.MaxLon)then Continue;
        Cars[K]:=Cars[I];Inc(K);
      end;
      SetLength(Cars,K);
    end;
    { Publish only after all cancellable work succeeds. A cancelled worker
      cannot leave a seemingly complete, partially enriched tile. }
    CheckGenerationCancelled;
    for I:=0 to High(Roads)do Model.SetRoadSeg(I,Roads[I]);
    Model.Vehicles:=Cars;
    Model.VehicleEnrichmentChecked:=True;
  finally Matches.Free;RoadIndex.Free;Buildings.Free;Surface.Free;Ground.Free;Proj.Free end;
end;
end.

program ParkedVehicleLodTests;
{$mode objfpc}{$H+}
{ Run from the game directory or supply its data directory as argument 1. }
uses Classes, SysUtils, Math, CastleVectors, CastleFilesUtils, CastleDownload,
  CastleScene, CastleShapes, Osm3dRtxParked,
  X3DNodes, Osm3dVehicleData, Osm3dVehicleRender, Osm3dVehicleRig,
  Osm3dParkedLod, Osm3dWorldVisibility, Osm3dParking;

var Checks: Integer;

procedure Check(Ok:Boolean;const Why:string);
begin
  Inc(Checks);
  if not Ok then raise Exception.Create(Why);
end;

procedure CheckArchive;
var
  Stream: TStream;
  Data: TMemoryStream;
  Models: TParkedMeshes;
  Saved: Byte;
  I, J, K: Integer;
  V: TParkedVertex;
  P, D, Lo, Hi: TVector3;
  Rig: TVehicleRigDefinition;
  Paint, Other: Integer;
  Touch: array[0..3] of Boolean;
  procedure Reject(Offset:Integer;Value:Byte);
  var I:Integer;
  begin
    Saved:=PByte(Data.Memory)[Offset];
    PByte(Data.Memory)[Offset]:=Value;
    Data.Position:=0;
    Check(not ReadParkedMeshes(Data,Models),'Invalid archive at '+IntToStr(Offset));
    for I:=0 to High(Models)do Check(Length(Models[I].Vertices)=0,'Partial model exposed');
    PByte(Data.Memory)[Offset]:=Saved;
  end;
begin
  Check(SizeOf(TParkedVertex)=16,'Unexpected vertex packing');
  Data:=TMemoryStream.Create;
  try
    Stream:=Download(ParkedMeshUrl);
    try Data.CopyFrom(Stream,0) finally Stream.Free end;
    Data.Position:=0;
    Check(ReadParkedMeshes(Data,Models),'Invalid production geometry');
    for I:=0 to High(Models)do begin
      D:=VehicleDimensions(I);
      Rig:=ReadVehicleRig(ChangeFileExt(VehicleAsset(I),'.wheels.json'));
      Check(Rig.Count=Length(Touch),'Wheel count');
      for K:=0 to Rig.Count-1 do begin
        P:=Rig.Wheels[K].Pivot;
        Check((Abs(P.Z-ParkedFootprints[I][K].Z)<0.001) and
              (Abs(P.X-ParkedFootprints[I][K].X)<0.001),'Wheel contact placement drift')
      end;
      FillChar(Touch,SizeOf(Touch),0);
      Lo:=Vector3(10,10,10);Hi:=-Lo;
      Paint:=0;Other:=0;
      Check(InRange(Length(Models[I].Indices),3*100,3*400),'Unexpected triangle budget');
      for J:=0 to High(Models[I].Vertices)do begin
        V:=Models[I].Vertices[J];
        if V.Paint=1 then Inc(Paint) else Inc(Other);
        P:=Vector3(V.X*0.001,V.Y*0.001,V.Z*0.001);
        Lo:=Vector3(Min(Lo.X,P.X),Min(Lo.Y,P.Y),Min(Lo.Z,P.Z));
        Hi:=Vector3(Max(Hi.X,P.X),Max(Hi.Y,P.Y),Max(Hi.Z,P.Z));
        { The source sport rear tyres sit 1.96 mm higher than the front
          set. Match each authored contact within half a millimetre. }
        for K:=0 to High(Touch)do
          if (Abs(P.Z-Rig.Wheels[K].Pivot.Z)<0.00051) and
             (Abs(P.Y-(Rig.Wheels[K].Pivot.Y-Rig.Wheels[K].Radius))<0.00051) and
             (Abs(P.X-Rig.Wheels[K].Pivot.X)<0.25) then Touch[K]:=True;
      end;
      for K:=0 to High(Touch)do Check(Touch[K],'Wheel detached from ground');
      Check((Paint>12)and(Other>40),'Lost the paint mask');
      Check(Abs(Lo.Y)<0.002,'Ground');
      Check((Hi.X-Lo.X>D.X*0.85)and(Hi.X-Lo.X<D.X+0.03),'Width');
      Check(Abs(Hi.Y-D.Y)<0.06,'Height');
      Check(Abs(Hi.Z-Lo.Z-D.Z)<0.11,'Length');
    end;
    Reject(0,0);Reject(4,2);Reject(6,0);Reject(8,1);Reject(11,255);
    Reject(14+14,2);Reject(14+15,1);Reject(Data.Size-1,255);
    Data.Size:=Data.Size-1;
    Data.Position:=0;
    Check(not ReadParkedMeshes(Data,Models),'Truncated geometry');
  finally Data.Free end;
end;

procedure CheckSnapshots(const Cars:TTileVehicles);
var
  Scene:TCastleScene;
  Root:TX3DRootNode;
  Rev:QWord;
  Shapes:TShapeList;
  Tile:TRtxParkedTile;
  Car:TRtxParkedCar;
  Original:TAbstractShapeNode;
  Q:Integer;
  Sh:TShape;
begin
  Scene:=TCastleScene.Create(nil);
  try
    Root:=TX3DRootNode.Create;
    Root.AddChildren(BuildVehicleBatch(Cars,0.82));
    Scene.Load(Root,True);
    Rev:=Scene.InternalRayGeometryRevision;
    Shapes:=Scene.Shapes.TraverseFixedLodList(True,False);
    for Q in [0,1,4] do begin
      SetWorldLayerQuality(wrlVehicles,Q);
      ApplyMountedVisibility(Scene);
      for Sh in Scene.Shapes.TraverseList(False,False)do if Sh.Node<>nil then begin
        Check(Sh.Node.Visible=(Q>0),'Inactive LOD kept a different visibility');
        Check(Abs(Sh.Node.InternalRenderDistance-WorldLayerRenderDistance(wrlVehicles))<0.001,
          'Inactive LOD kept a different distance');
      end;
      Check(Scene.InternalRayGeometryRevision=Rev,'Parking switch dirtied static geometry');
      Tile:=TRtxParkedTile.Create(Shapes,True);
      try
        Check(Tile.Cars.Count=13,'Model count must not depend on active raster LOD');
        for Car in Tile.Cars do begin
          Check(Car.Complete and (Car.Triangles>0),'Lost cached placement');
          Check(Car.Parts[0].Node.Visible=(Q>0),'Detailed car draw visibility');
        end;
        Original:=Tile.Cars[0].Parts[0].Node;
      finally Tile.Free end;
      Tile:=TRtxParkedTile.Create(Shapes);
      try
        for Car in Tile.Cars do Check(Car.Complete=(Q>0),'Legacy visibility');
      finally Tile.Free end;
    end;
    Original.Visible:=False;
    SetWorldLayerQuality(wrlVehicles,0);
    ApplyMountedVisibility(Scene);
    Shapes:=Scene.Shapes.TraverseFixedLodList(True,False);
    Tile:=TRtxParkedTile.Create(Shapes,True);
    try
      Check(not Tile.Cars[0].Complete,'Hidden part incorrectly restored by layer');
    finally Tile.Free end;
    SetWorldLayerQuality(wrlVehicles,4);
    ApplyMountedVisibility(Scene);
    Check(not Original.Visible,'Original visibility lost');
  finally Scene.Free end;
end;

procedure CheckScene(Sliced:Boolean);
var
  Builder:TVehicleBatchBuilder;
  Passes:Integer;
  Cars: TTileVehicles;
  G, Detail: TGroupNode;
  X, Proxy, Distant: TTransformNode;
  L: TLODNode;
  S: TShapeNode;
  Shells: array[0..VEHICLE_PASSENGER_COUNT-1] of TShapeNode;
  Seen: array[0..12] of Boolean;
  I, J, K, Q, M, Cells, Total: Integer;
  P: TVector3;

  procedure CheckOriginal(Index:Integer);
  begin
    Check(not Seen[Index],'Duplicate placement');
    Seen[Index]:=True;
    Inc(Total);
    Check(Abs(X.Translation.X-Cars[Index].Position.X*0.82)<0.001,'East scale');
    Check(Abs(X.Translation.Y-Cars[Index].Position.Y)<0.001,'Elevation');
    Check(Abs(X.Translation.Z-Cars[Index].Position.Z)<0.001,'North position');
    Check(TVector4.Equals(X.Rotation,VehicleRotation(Cars[Index])),'Slope or yaw');
    Check(X.MetadataInteger['rezvivo.parkedModel']=Cars[Index].ModelId+1,'Ray identity');
    Check(X.MetadataInteger['rezvivo.parkedColor']=Cars[Index].ColorId mod VEHICLE_COLOR_COUNT,'Tone');
    Check(X.FdChildren[1].FindNode(TAbstractChildNode,'RV_VehicleRig',[fnNilOnMissing])<>nil,'Missing detailed rig');
  end;

begin
  Cars:=nil;
  Check(BuildVehicleBatch(Cars,1)=nil,'Empty lot');
  SetLength(Cars,14);
  for I:=0 to High(Cars)do begin
    Cars[I].Position:=Vector3(-30.0+I*3,142+I*0.1,95.0);
    Cars[I].Pitch:=0.03;Cars[I].Roll:=-0.08;Cars[I].Yaw:=I*0.44;
    Cars[I].ModelId:=I mod VEHICLE_PASSENGER_COUNT;
    Cars[I].ColorId:=I;
  end;
  Cars[3].Position.Y:=210;
  Cars[4].Position.Z:=-95;
  Cars[12].ModelId:=VEHICLE_PASSENGER_COUNT;
  Cars[13].ModelId:=VEHICLE_MODEL_COUNT;
  FillChar(Seen,SizeOf(Seen),0);
  FillChar(Shells,SizeOf(Shells),0);
  Cells:=0;Total:=0;
  if Sliced then begin
    Builder:=NewVehicleBatch(Cars,0.82);
    try
      Builder.Advance(0.0005);
      Check(Builder.Take(Cars,1)=nil,'Wrong scale accepted');
      Check(Builder.Take(Copy(Cars),0.82)=nil,'Wrong tile accepted');
    finally Builder.Free end;
    Builder:=NewVehicleBatch(Cars,0.82);
    try
      Passes:=0;
      while not Builder.Advance(0.0005) do begin
        Inc(Passes);
        Check(Passes<512,'Parked preparation stalled');
      end;
      Check(Builder.Advance(0.0005),'Completed batch reopened');
      G:=Builder.Take(Cars,0.82) as TGroupNode;
      Check(Builder.Take(Cars,0.82)=nil,'Same graph adopted twice');
    finally Builder.Free end;
  end else G:=BuildVehicleBatch(Cars,0.82) as TGroupNode;
  try
    for J:=0 to G.FdChildren.Count-1 do begin
      if G.FdChildren[J] is TTransformNode then begin
        X:=TTransformNode(G.FdChildren[J]);
        CheckOriginal(12);
        Continue;
      end;
      L:=G.FdChildren[J] as TLODNode;
      Inc(Cells);
      Check(L.FdChildren.Count=2,'Level count');
      Check(L.FdRange.Count=1,'Ambiguous cutoff');
      Detail:=L.FdChildren[0] as TGroupNode;
      Distant:=L.FdChildren[1] as TTransformNode;
      Check(Distant.MetadataBoolean['castle.occlusionWholeObject'],'No cluster bounds');
      Check(Distant.MetadataInteger['rezvivo.parkedModel']=0,'Duplicate ray model on cell');
      Check(Distant.FdChildren.Count+1=Detail.FdChildren.Count,'Detail cell needs exactly one contact mesh');
      S:=Detail.FdChildren[Detail.FdChildren.Count-1] as TShapeNode;
      Check(S.Appearance.MetadataBoolean['rezvivo.contactOnly'] and
        (S.Appearance.AlphaMode=amBlend),'Contact mesh is not translucent');
      Check((S.Geometry is TIndexedTriangleSetNode) and
        (TIndexedTriangleSetNode(S.Geometry).Color is TColorRGBANode),'Missing soft contact gradients');
      for K:=0 to Distant.FdChildren.Count-1 do begin
        X:=Detail.FdChildren[K] as TTransformNode;
        I:=X.MetadataInteger['rezvivo.parkedColor'];
        Check(InRange(I,0,11),'Passenger identity');
        CheckOriginal(I);
        Proxy:=Distant.FdChildren[K] as TTransformNode;
        Check(Proxy.MetadataInteger['rezvivo.parkedModel']=0,'Duplicate ray model');
        Check(not Proxy.MetadataBoolean['castle.occlusionWholeObject'],'Individual proxy query');
        Check(TVector3.Equals(X.Translation,Proxy.Translation),'Distant position differs');
        Check(TVector4.Equals(X.Rotation,Proxy.Rotation),'Distant rotation differs');
        Check(X.FdChildren[0]=Proxy.FdChildren[0],'Tone is not shared');
        P:=X.Translation+Vector3(0,0.75,0);
        Check((P-L.FdCenter.Value).Length+ParkedDetailDistance<=L.FdRange.Items[0]+0.001,'Premature switch');
        S:=Proxy.FdChildren[1]as TShapeNode;
        M:=Cars[I].ModelId;
        if Shells[M]=nil then Shells[M]:=S else Check(Shells[M]=S,'Geometry copied');
        Check(S.Appearance.MetadataString['castle.occlusionCategory']='parked_vehicle','Layer');
        Check(S.Appearance.MetadataBoolean['castle.staticInstancing'],'Instance marker');
        Check(S.Appearance.MetadataBoolean['rezvivo.parkedShell'],'Material tag');
        Check(S.Geometry is TIndexedTriangleSetNode,'Missing distant mesh');
      end;
    end;
    Check(Total=13,'Wrong number of transforms');
    Check(Cells=4,'Negative coordinates / overpass separation');
    for Q:=0 to 4 do begin
      SetWorldLayerQuality(wrlVehicles,Q);
      ApplyWorldVisibility(G);
      for S in Shells do begin
        Check(S.Visible=(Q>0),'Parked visibility');
        Check(S.InternalRenderDistance=WorldLayerRenderDistance(wrlVehicles),'Parked distance');
      end;
    end;
  finally G.Free end;
  CheckSnapshots(Cars);
end;

begin
  if ParamCount>0 then ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)))
  else ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
  CheckArchive;
  CheckScene(False);
  CheckScene(True);
  Writeln('PASS parked catalogue, contact, transforms, visibility, checks=',Checks);
end.

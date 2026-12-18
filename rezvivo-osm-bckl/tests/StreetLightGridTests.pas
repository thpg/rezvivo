program StreetLightGridTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, Math, CastleVectors, Osm3dFixedLights, GameStreetLightGrid,
  Osm3dGeomMesh, Osm3dGroundComposite, Osm3dFenceComposite;
var A,B:TFixedLampBatches; Checks:Integer;
procedure Check(Value:Boolean;const Reason:string);
begin
  Inc(Checks); if not Value then raise Exception.Create(Reason)
end;
function Sample(const G:TStreetGrid;const X,Z:Single):TVector4;
var U,V:Integer;
begin
  U:=Floor((X-G.Origin.X)/StreetGridStep)+StreetGridSize div 2;
  V:=Floor((Z-G.Origin.Z)/StreetGridStep)+StreetGridSize div 2;
  Result:=G.Pixels[V*StreetGridSize+U];
  if Result.W>0 then Result:=Result+Vector4(G.Origin.X,G.Origin.Y,G.Origin.Z,0);
end;
procedure Grid;
var G,H:TStreetGrid; I:Integer; P,Q:TVector4; Lights,Feet:TFixedLampSelection;
begin
  SetLength(A,1);
  A[0].Transform:=TMatrix4.Identity;
  A[0].Transform.Data[3,0]:=18000;
  SetLength(A[0].Points,5);SetLength(A[0].Bases,5);
  A[0].Points[0]:=Vector4(0,8,7,14);
  A[0].Bases[0]:=Vector4(-1.85,0,7,0.095);
  A[0].Points[1]:=Vector4(27,8,7,14);
  A[0].Points[2]:=Vector4(360,8,7,14);
  A[0].Points[3]:=Vector4(270,3,7,-4.6);
  A[0].Points[4]:=Vector4(650,3,0,7);
  B:=Copy(A);
  Check(SameFixedLamps(A,B),'retained read-only arrays');
  B[0].Transform.Data[3,1]:=1;
  Check(not SameFixedLamps(A,B),'transformation invalidates grid');
  BuildStreetGrid(A,Vector3(18000,0,0),G);
  Check(G.Count=3,'street count');
  Check(Length(G.Nearby)=2,'exclude distant lights from near list');
  Check(Length(G.Pixels)=StreetGridSize*StreetGridSize,'bounded memory');
  Check(Sample(G,18270,7).W=0,'no porch through walls');
  Check(Sample(G,18360,7).X=18360,'distant lamp');
  NearestFixedLamps(G.Nearby,Vector3(18000,0,0),Vector3(0,0,1),Lights,Feet);
  Check((Lights[0].W=14) and (Lights[1].W=14) and (Lights[2].W=0),'local lights');
  Check((Abs(Feet[0].X-17998.15)<0.002) and (Feet[0].W>0.09),'transformed base paired');
  BuildStreetGrid(A,Vector3(18098,2,9),H);
  for I:=-230 to 360 do begin
    P:=Sample(G,18000+I,7);
    Q:=Sample(H,18000+I,7);
    Check((P-Q).Length<0.0001,'stationary world grid after rebase');
    if Abs(I)<12 then Check(P.X=18000,'no gaps around shaft');
  end;
  BuildStreetGrid(nil,Vector3(0,0,0),H);
  Check((H.Count=0) and (Length(H.Pixels)=0) and (Length(H.Nearby)=0),'no stale lamps');
end;
procedure BeamGeometry;
var M:TGroundCompositeMesh;Walls:TBeamWalls;Req:TStreetRequest;Worker:TStreetLightWorker;
    Data:TStreetResult;Deadline:QWord;
  procedure Slab(X0,X1,Z:Single;Material:Integer);
  var V:TMeshVertex;I,J,K,L:Integer;
  begin
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,0,1);
    V.Position:=Vector3(X0,X0*0.02,Z);I:=M.AppendVertex(V,Material);
    V.Position:=Vector3(X1,X1*0.02,Z);J:=M.AppendVertex(V,Material);
    V.Position.Y+=1;K:=M.AppendVertex(V,Material);
    V.Position:=Vector3(X0,X0*0.02+1,Z);L:=M.AppendVertex(V,Material);
    M.AppendTriangle(I,J,K);M.AppendTriangle(I,K,L);
  end;
  procedure Submit;
  begin
    Worker.Submit(Req);Deadline:=GetTickCount64+2500;
    while not Worker.TryTake(Data) do begin
      if GetTickCount64>=Deadline then raise Exception.Create('wall worker timeout');
      Sleep(1);
    end;
  end;
begin
  M:=TGroundCompositeMesh.Create;
  try
    M.ReserveForSlice(24,12);
    Slab(-8,-4,4,FENCE_MAT_STONE);Slab(-4,-1.5,4,FENCE_MAT_STONE);
    Slab(-1.5,1.5,4,FENCE_MAT_CHAINLINK);
    Slab(1.5,7,4,FENCE_MAT_CONCRETE);
    Slab(-5,5,-7,FENCE_MAT_STONE);Slab(-5,5,280,FENCE_MAT_STONE);
    M.TrimArrays;
    Walls:=SolidFenceWalls(M);
  finally M.Free end;
  Check(Length(Walls)=4,'merge straight slabs without closing a gate');
  Check((Walls[0].B.X=-1.5) and (Walls[1].A.X=1.5) and
    (Abs(Walls[0].B.Y+0.03)<0.001) and (Abs(Walls[1].HeightB-1)<0.001),'gate edges and slope');
  Req:=Default(TStreetRequest);Req.Revision:=3;
  Req.Eye:=Vector3(18000,0,0);Req.Forward:=Vector3(0,0,1);
  SetLength(Req.Batches,2);
  Req.Batches[0].Walls:=Walls;
  Req.Batches[0].Transform:=TMatrix4.Identity;
  Req.Batches[0].Transform.Data[3,0]:=18000;
  Req.Batches[1]:=Req.Batches[0];
  Worker:=TStreetLightWorker.Create;
  try
    Req.Headlights.Beams[1].Origin:=Vector3(18000,1,0);
    Req.Headlights.Beams[1].Direction:=Req.Forward;
    Req.Headlights.Beams[1].Power:=1;
    Submit;
    Check((Length(Data.Grid.Walls)=6) and (Data.Grid.Count=0),'wall-only neighbourhood');
    Check((Length(Data.Occluders)=2) and (Data.Occluders[0].A.X>17990) and
      (Data.Occluders[1].A.Z=4),'visible, transformed and deduplicated');
    Req.Headlights.BotCount:=1;Req.Headlights.Bots[0]:=Req.Headlights.Beams[1];
    Req.Headlights.Beams[1].Power:=0;Req.Headlights.Bots[0].Direction:=-Req.Forward;
    Submit;
    Check((Length(Data.Occluders)=1) and (Data.Occluders[0].A.Z=-7),'stationary camera, moving bot beam');
    Req.Headlights.BotCount:=0;
    Submit;Check(Length(Data.Occluders)=0,'cleared headlight walls');
    Req.Batches:=nil;Inc(Req.Revision);Submit;
    Check(Length(Data.Grid.Walls)=0,'wall retention on tile removal');
  finally Worker.Free end;
end;
procedure Worker;
var W:TStreetLightWorker;Req:TStreetRequest;Result:TStreetResult;Serial:QWord;I:Integer;
  procedure Await;
  var UntilTime:QWord;
  begin
    UntilTime:=GetTickCount64+2500;
    repeat
      if W.TryTake(Result) and (Result.Revision=Req.Revision) then Exit;
      Sleep(1);
    until GetTickCount64>UntilTime;
    raise Exception.Create('worker timeout');
  end;
begin
  W:=TStreetLightWorker.Create;
  try
    Check(not W.TryTake(Result),'no spontaneous results');
    Req:=Default(TStreetRequest);
    Req.Batches:=A;Req.Revision:=1;Req.Eye:=Vector3(18000,0,0);Req.Forward:=Vector3(0,0,1);
    W.Submit(Req);Await;
    Serial:=Result.Grid.Serial;
    Check(Result.Grid.Count=3,'async grid');
    Req.Eye.X:=18021;W.Submit(Req);Await;
    Check((Result.Grid.Serial=Serial) and (Result.Selection[0].X=18027),'reuse grid on motion');
    Req.Eye.X:=18121; W.Submit(Req);Await;
    Check(Result.Grid.Serial=Serial+1,'rebase on motion');
    Check((Result.Grid.Count=4) and (Sample(Result.Grid,18650,0).W=7),'fourth lamp enters grid');
    for I:=2 to 200 do begin
      Req.Revision:=I;
      if Odd(I) then Req.Batches:=B else Req.Batches:=A;
      W.Submit(Req);
    end;
    Req.Batches:=nil; A:=nil; B:=nil;
    Await;
    Check((Result.Revision=200) and (Result.Grid.Count=4),'last pending request survives tile unload');
    Req.Revision:=201; W.Submit(Req);Await;
    Check((Result.Grid.Count=0) and (Result.Selection[0].W=0),'clear after unmount');
  finally W.Free end;
end;
begin
  Grid;Worker;BeamGeometry;
  WriteLn('StreetLightGridTests PASS ',Checks,' checks');
end.

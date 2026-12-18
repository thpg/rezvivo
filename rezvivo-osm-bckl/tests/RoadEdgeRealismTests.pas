program RoadEdgeRealismTests;
{$mode objfpc}{$H+}
{ CPU fixtures. Uses the same tile, material binding and grass preparation
  as a real ride. No external map, display or GL context required. }
uses {$ifdef UNIX}cthreads,{$endif} SysUtils,Math,CastleVectors,X3DNodes,Osm3dGeomMesh,Osm3dTileX3D,
  Osm3dGroundComposite,Osm3dRoadSurfaceBinding,Osm3dRoadCurbs,Osm3dRoadSurface,
  Osm3dGeomPlates,Osm3dPlateAtlas,Osm3dGpuGround,Osm3dVehicleData,
  Osm3dRenderGrass,Osm3dRoadsideFixtures,Osm3dManholeRender,Osm3dManholeData;

var Checks:Integer;
procedure Check(OK:Boolean;const Text:string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Text);
end;

procedure Street(Land:Integer;Parallel,Urban,Bridge:Boolean;Span:Single=5);
const X:array[0..4] of Single=(0,1.5,1.565,2.6,5.0);
var C:TGroundCompositeMesh;Model:TTileModel;Seg:TTileRoadSeg;Curb:TCurbMesh;
  Prepared:TPreparedRoadSurface;Mesh:TMesh;Source:TPreparedGrassSource;
  D:TVergeDistances;I,N,F,Foot,LandStart,Spans:Integer;
  P:TVector3;Raised,Drop:Boolean;JoinCode,Top,Left,Right:Single;

  procedure Strip(M:Integer;Road:Boolean);
  var J,A:Integer;V:TMeshVertex;
  begin
    A:=C.VertexCount;
    for J:=0 to High(X) do begin
      V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.Position:=Vector3(X[J],0,0);
      if Span<5 then V.Position.X:=Span*J/High(X);
      V.OsmId:=1+Ord(not Road);
      V.UV:=Vector2(0,V.Position.X/10);
      if not Road and not Parallel then V.UV:=Vector2(X[J]/5,0);
      C.AppendVertex(V,M);
      if Road then V.Position.Z:=-6 else V.Position.Z:=3;
      V.UV.X:=1;C.AppendVertex(V,M);
      if J>0 then begin
        if Road then begin C.AppendTriangle(A,A+2,A+1);C.AppendTriangle(A+1,A+2,A+3) end
        else begin C.AppendTriangle(A,A+1,A+2);C.AppendTriangle(A+1,A+3,A+2) end;
        Inc(A,2);
      end;
    end;
  end;

begin
  C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;
  Curb:=Default(TCurbMesh);Prepared:=nil;Mesh:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.Width:=6;Seg.X1:=Span;Seg.Z0:=-3;Seg.Z1:=-3;
    Seg.WayId:=1;Seg.IsBridge:=Bridge;Seg.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;
    Seg.Surface.UVScale:=10;Seg.Surface.UVMax:=1;
    Seg.Surface.ForwardLanes:=1;Seg.Surface.BackwardLanes:=1;Model.AddRoadSeg(Seg);
    if Urban then begin
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=10+I*4;MaxX:=MinX+3;MinZ:=12;MaxZ:=18;
      end;
    end;
    C.ReserveForSlice(20,16);
    Strip(GROUND_MAT_ROAD_MINOR,True);LandStart:=C.VertexCount;
    Strip(Land,False);C.TrimArrays;Foot:=C.VertexCount;
    Spans:=AppendUrbanRoadCurbs(C,Model,TVector3.Zero,1,Curb);
    if Span<5 then begin
      if (Land=GROUND_MAT_ROAD_FOOTWAY) and (Span<ROAD_CURB_DROP_RUN) then begin
        Check((Spans=0) and (Length(Curb.Indices)=0) and (Length(Curb.Positions)=0) and
          (C.VertexCount=Foot),'isolated curb inside a short crossing');
        for I:=0 to High(C.CurbFoot) do Check(not C.CurbFoot[I],'raised verge without a curb');
      end else begin
        Check((Spans>0) and (Length(Curb.Indices)>0),'removed a real sidewalk or mapped island');
        Top:=0;Left:=Span;Right:=0;
        for I:=0 to High(Curb.Positions) do begin
          P:=Curb.Positions[I];Top:=Max(Top,P.Y);
          if (P.X<0.001) or (P.X>Span-0.001) then Check(P.Y<0.005,'raised at opening');
        end;
        for I:=0 to High(Curb.Positions) do begin
          P:=Curb.Positions[I];
          if Abs(P.Y-Top)<0.0001 then begin Left:=Min(Left,P.X);Right:=Max(Right,P.X) end;
        end;
        Check(Top>0.005,'lost stone');
        Check(Right-Left>=Min(0.5*Span,0.99)-0.002,'two slopes meet in a spike');
        if Span<1.20 then Check(Top<0.025,'high tip between two drops');
        if Span>2.50 then Check(Top>0.149,'lowered a normal curb');
      end;
      Exit;
    end;
    Raised:=Urban and not Bridge and ((Land<>GROUND_MAT_ROAD_FOOTWAY) or Parallel);
    Check((Spans>0)=Raised,'sidewalk direction, bridge or urban eligibility');
    if Raised then begin
      Check(Spans=1,'straight 65 mm fillet must be merged and remain connected');
      Check(Length(Curb.Positions)=C.VertexCount-Foot,'all render rings exported to contact grid');
      Drop:=False;
      for I:=0 to High(Curb.Positions) do begin
        P:=Curb.Positions[I];
        Check((P-C.PositionOf(Foot+I)).LengthSqr<1e-8,'ground/render mismatch');
        Check((P.Z>=-0.001) and (P.Z<=ROAD_CURB_WIDTH+0.001),'stone inside lane');
        if (P.X<0.001) or (P.X>4.999) then Check(P.Y<0.005,'vertical curb at opening');
        if (P.X>0.7) and (P.X<0.74) and (P.Y>0.15) then Drop:=True;
        if (P.X>1.4) and (P.X<2.7) then Check(P.Y<0.003,'unexpected internal cap');
      end;
      Check(Drop,'no grade at approach');
      Check((ROAD_CURB_OFFSETS[2]<0.04) and (ROAD_CURB_LIFTS[1]<ROAD_CURB_LIFTS[2]),
        'front bevel must face asphalt');
      for I:=0 to High(Curb.Indices) do Check(Curb.Indices[I]<Length(Curb.Positions),'bad curb index');
      Check(C.CurbFoot[C.Verts[4].PoolIdx],'simplification dropped a contact point');
    end;
    Prepared:=PrepareRoadSurface(C,Model,TVector3.Zero,TVector3.Zero,1);
    if (Land=GROUND_MAT_ROAD_FOOTWAY) and not Bridge then begin
      JoinCode:=0;
      if not Raised then JoinCode:=0.25;
      for I:=0 to High(X) do begin
        N:=I*2;
        Check(Abs(Frac(Prepared.Coord[N*4+3])-JoinCode)<0.001,'spurious snow bank on the road side');
        Check(Abs(Frac(Prepared.Coord[(N+LandStart)*4+3])-JoinCode)<0.001,'spurious sidewalk rim');
        Check(Frac(Prepared.Coord[(N+LandStart+1)*4+3])=0,'outside edge marked as a junction');
        Check(Round(Prepared.Coord[(N+LandStart)*4+3])=Round(Prepared.Coord[(N+LandStart+1)*4+3]),
          'shared verge changed the material page');
      end;
    end;
    if Land=GROUND_MAT_GRASS then begin
      F:=LandStart;
      if Raised then Check(Abs(Prepared.Verges[F]+ROAD_CURB_WIDTH)<0.001,'grass in stone')
      else Check(Abs(Prepared.Verges[F])<0.001,'wrong shoulder distance');
      Check(Abs(Prepared.Style[F*4]-Prepared.Verges[F])<0.0001,'shader/worker distance mismatch');
      Check(Abs(Prepared.Style[F*4+2]-Ord(Raised))<0.0001,'curb mask at foot');
      Check(Abs(Prepared.Style[(F+1)*4+2]-Ord(Raised))<0.0001,'curb mask propagated with distance');
      Check(Abs(Prepared.Verges[F+1]-Prepared.Verges[F]-3)<0.001,'distance is not metric');
      Mesh:=TMesh.Create('verge');
      SetLength(D,3);
      for I:=0 to 2 do begin
        N:=F+I;P:=C.PositionOf(N);
        Mesh.AddVertex(P,Vector3(0,1,0),TVector2.Zero);D[I]:=Prepared.Verges[N];
      end;
      Mesh.AddTriangle(0,1,2);
      Source:=PrepareGrassTileSource(Mesh,[],0,0,1,CaptureGrassSourceRules,
        GROUND_MAT_COUNT+6,D);
      Check(Length(Source.Triangles)=1,'grass triangle dropped');
      Check(Abs(Source.Triangles[0].UpA+2+D[0])<0.001,'distance lost in grass worker');
      Mesh.SetVertexNormal(0,Vector3(1,0,0));
      Source:=PrepareGrassTileSource(Mesh,[],0,0,1,CaptureGrassSourceRules,
        GROUND_MAT_COUNT+6,D);
      Check(Source.Triangles[0].UpA=0,'rock slope was overwritten');
    end;
  finally Mesh.Free;Prepared.Free;Model.Free;C.Free end;
end;

procedure CheckDroppedSlope;
const Span=1.18;
var M:TGroundCompositeMesh;Model:TTileModel;Curb:TCurbMesh;P:TVector3;
    I,J,Count,Ends:Integer;Shift,Grade,Under:Single;
  procedure Quad(Width,Rise:Single;Mat:Integer;Height:Single=0);
  var A,K:Integer;V:TMeshVertex;
  begin
    A:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;
    for K:=0 to 3 do begin
      V.Position:=Vector3(Shift+Span*(K and 1),Height+Rise*(K shr 1),Width*(K shr 1)-Shift);
      V.UV:=Vector2(K shr 1,(V.Position.X-Shift)/10);
      M.AppendVertex(V,Mat);
    end;
    M.AppendTriangle(A,A+2,A+1);M.AppendTriangle(A+1,A+2,A+3);
  end;
begin
  for J:=0 to 3 do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;Curb:=Default(TCurbMesh);
    try
      Grade:=-0.16;Shift:=-0.95;
      if Odd(J) then Grade:=0.12;
      if J>=2 then Shift:=-2056.1;
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=Shift+6;MaxX:=Shift+8;MinZ:=8-Shift;MaxZ:=11-Shift;
      end;
      Quad(-5,0,GROUND_MAT_ROAD_MINOR);
      Quad(1,Grade,GROUND_MAT_GRASS);
      Quad(1,0,GROUND_MAT_GRASS,3);
      if J>=2 then begin
        { A very different plane in the same wrapped grid cell. }
        Shift:=Shift+2048;Quad(1,-0.05,GROUND_MAT_GRASS);Shift:=Shift-2048;
      end;
      M.TrimArrays;
      Count:=AppendUrbanRoadCurbs(M,Model,TVector3.Zero,1,Curb);
      Check(Count>0,'missing sloped curb');
      Ends:=0;
      for I:=0 to High(Curb.Positions) do begin
        P:=Curb.Positions[I];Under:=(P.Z+Shift)*Grade;
        if (Abs(P.X-Shift)<0.001) or (Abs(P.X-Shift-Span)<0.001) then begin
          Inc(Ends);Check(Abs(P.Y-Under)<0.003,'opening detached from land');
        end;
        Check(P.Y-Under<0.025,'raised short ramp');
      end;
      Check(Ends=2*ROAD_CURB_ROWS,'wrong number of end sections');
    finally M.Free;Model.Free end;
  end;
end;

procedure CheckObliqueGrass;
var C:TGroundCompositeMesh;Model:TTileModel;D:TPreparedRoadSurface;
    Mode:Integer;Reverse:Boolean;Run,Gap,Paint:Single;
  procedure Point(X,Z:Single;Mat:Integer);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,0,Z);
    V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;C.AppendVertex(V,Mat);
  end;
begin
  for Mode:=0 to 5 do for Reverse:=False to True do begin
    C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;D:=nil;
    try
      Run:=1.55;Gap:=0.5;
      if Mode=1 then Run:=3.6;
      if Mode=2 then Run:=-0.4;
      if Mode=5 then Run:=1.75;
      Point(0,0,GROUND_MAT_ROAD_MINOR);Point(1.25,0,GROUND_MAT_ROAD_MINOR);
      Point(1,-3,GROUND_MAT_ROAD_MINOR);C.AppendTriangle(0,1,2);
      Point(0,0,GROUND_MAT_GRASS);Point(1.25,0,GROUND_MAT_GRASS);
      Point(1.25+Run,Gap,GROUND_MAT_GRASS);
      if Reverse then C.AppendTriangle(4,3,5) else C.AppendTriangle(3,4,5);
      C.TrimArrays;SetLength(C.CurbFoot,C.Pool.Count);
      C.CurbFoot[C.Verts[0].PoolIdx]:=Mode<>4;
      C.CurbFoot[C.Verts[1].PoolIdx]:=(Mode<3) or (Mode=5);
      D:=PrepareRoadSurface(C,Model,TVector3.Zero,TVector3.Zero,1);
      Paint:=D.Style[5*4];
      if Mode=0 then begin
        Check(Abs(Paint-(Hypot(Run,Gap)-ROAD_CURB_WIDTH))<0.001,'colour extends past curb');
        Check(Abs(D.Verges[5]-(Gap-ROAD_CURB_WIDTH))<0.001,'roots penetrate stone');
      end else if Mode=5 then begin
        Check(Abs(Paint-(Hypot(Run,Gap)-ROAD_CURB_WIDTH))<0.001,'soil at wide corner');
        Check(Abs(D.Verges[5]-Paint+1.25)<0.001,'unbounded root correction');
      end else Check(Abs(D.Verges[5]-Paint)<0.001,'unrelated lawn clearance changed');
    finally D.Free;C.Free;Model.Free end;
  end;
end;

procedure CheckClippedGrass;
var M:TGroundCompositeMesh;Model:TTileModel;Curb:TCurbMesh;Surface:TPreparedRoadSurface;
    I,J,Count,Land,Material:Integer;Gap,Span,X,MinX,MaxX:Single;Reverse,Mask:Boolean;
  procedure Quad(X0,X1,Z0,Z1:Single;Mat:Integer);
  var A,K:Integer;V:TMeshVertex;
  begin
    A:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;
    for K:=0 to 3 do begin
      V.Position:=Vector3(X0+(X1-X0)*(K and 1),0,Z0+(Z1-Z0)*(K shr 1));
      V.UV:=Vector2(K shr 1,V.Position.X/10);
      M.AppendVertex(V,Mat);
    end;
    M.AppendTriangle(A,A+2,A+1);M.AppendTriangle(A+1,A+2,A+3);
  end;
begin
  for J:=0 to 3 do for Reverse:=False to True do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;
    Surface:=nil;Curb:=Default(TCurbMesh);
    try
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=3;MaxX:=5;MinZ:=8;MaxZ:=11;
      end;
      Span:=1.75;Gap:=1/64;Material:=GROUND_MAT_GRASS;
      case J of
        1:Gap:=0.035;
        2:Gap:=0.17;
        3:begin Span:=0.55;Material:=GROUND_MAT_ROAD_FOOTWAY end;
      end;
      Quad(0,Span,-5,0,GROUND_MAT_ROAD_MINOR);
      Land:=M.VertexCount;Quad(0,Span,0,3,Material);
      if Reverse then Quad(Span-Gap,Span+2,0.1,2,GROUND_MAT_ASPHALT)
      else Quad(-2,Gap,0.1,2,GROUND_MAT_ASPHALT);
      M.TrimArrays;
      Count:=AppendUrbanRoadCurbs(M,Model,TVector3.Zero,1,Curb);
      Mask:=J<2;
      Check((Count>0)=(J<>3),'crossing clearance changed');
      Check(M.CurbFoot[M.Verts[Land+Ord(Reverse)].PoolIdx]=Mask,'missing or spurious cut foot');
      if Count=0 then Continue;
      MinX:=Span;MaxX:=0;
      for I:=0 to High(Curb.Positions) do begin
        X:=Curb.Positions[I].X;MinX:=Min(MinX,X);MaxX:=Max(MaxX,X);
      end;
      if Reverse then Check(Abs(MaxX-Span+Gap)<0.001,'stone extends over right cut')
      else Check(Abs(MinX-Gap)<0.001,'stone extends over left cut');
      Surface:=PrepareRoadSurface(M,Model,TVector3.Zero,TVector3.Zero,1);
      Check((Surface.Verges[Land+Ord(Reverse)]< -0.25)=Mask,'grass clearance at clipped tip');
      Check(Surface.Verges[Land+Ord(not Reverse)]< -0.25,'lost other end');
    finally Surface.Free;M.Free;Model.Free end;
  end;
end;

procedure Paving(Shifted,Reverse:Boolean; Land:Integer; Lift,EastScale:Single);
const WX:array[0..4] of Single=(0.7,0.7,6,6,0.7);
      WZ:array[0..4] of Single=(-4,5,5,-4,-4);
var C:TGroundCompositeMesh;Model:TTileModel;B:TPreparedRoadSurface;
  Origin,Offset:TVector3; I,J,K:Integer; Sign,Expect:Single; Share:Boolean;
  procedure Point(X,Y,Z:Single;Mat:Integer);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z)+Offset;
    V.Normal:=Vector3(0,1,0);C.AppendVertex(V,Mat);
  end;
begin
  Origin:=Vector3(20480,0,-22784);Offset:=TVector3.Zero;
  if Shifted then Offset:=Origin;
  C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;B:=nil;
  try
    SetLength(Model.BuildingObstacles,2);
    with Model.BuildingObstacles[0] do begin
      SetLength(Footprint,Length(WX));BaseY:=0.1;MaxY:=9;
      for I:=0 to High(WX) do begin
        J:=I;if Reverse then J:=High(WX)-I;
        Footprint[I]:=Vector3(WX[J]/EastScale,0,WZ[J]);
      end;
    end;
    C.ReserveForSlice(10,4);
    Point(0,0,0,GROUND_MAT_PAVEMENT);Point(0,0,1,GROUND_MAT_PAVEMENT);Point(2.7,0,1,GROUND_MAT_PAVEMENT);Point(2.7,0,0,GROUND_MAT_PAVEMENT);
    C.AppendTriangle(0,1,2);C.AppendTriangle(0,2,3);
    Point(0,Lift,0,Land);Point(0,Lift,1,Land);Point(-3,Lift,0,Land);
    C.AppendTriangle(4,6,5);
    Point(0,8,0,GROUND_MAT_PAVEMENT);Point(0,8,1,GROUND_MAT_PAVEMENT);Point(1,8,0,GROUND_MAT_PAVEMENT);C.AppendTriangle(7,8,9);
    C.TrimArrays;
    B:=PrepareRoadSurface(C,Model,Origin,Origin-Offset,EastScale);
    Share:=(Land<>GROUND_MAT_WATER) and (Abs(Lift)<0.16);
    for I:=0 to 3 do begin
      K:=I*4;
      if I<2 then Expect:=0.7 else Expect:=-2;
      Check(Abs(B.Coord[K]-Expect)<0.002,'wall distance across a spanning triangle');
      Check(B.Coord[K+1]=1,'missing wall contact marker');
      Check((B.Coord[K+2]=0) and (B.Coord[K+3]=0),'paving requested an asphalt page');
      if Share then begin
        J:=Ord(B.Style[K+3]>0);
        Check(Abs(B.Style[K+J+2]*64-(Land+1))<0.0001,'wrong border material');
        Check(Abs(B.Style[K+J]-C.PositionOf(I).X+Offset.X)<0.002,'wrong paving edge distance');
      end else Check((B.Style[K+2]=0) and (B.Style[K+3]=0),'spurious paving contact');
    end;
    Sign:=B.Coord[0]*2+B.Coord[12]*0.7;
    Check(Abs(Sign)<0.002,'contact line shifted away from the foundation');
    Check(Length(B.Requests)=0,'non-road pavement registered texture pages');
    for I:=7 to 9 do Check(B.Coord[I*4+1]=0,'raised deck took foundation shading');
    B.Free;B:=nil;
    SetLength(Model.BuildingObstacles,0);
    B:=PrepareRoadSurface(C,Model,Origin,Origin-Offset,EastScale);
    Check((B.Coord[0]=0) and (B.Coord[1]=0),'old tile without footprints');
  finally B.Free;Model.Free;C.Free end;
end;

procedure Railing;
var Model:TTileModel;Mesh:TMesh;V:TMeshVertex;Mask:TTriangleMask;I:Integer;
  procedure Road(A,B:Int64;X0,X1,Z1:Single;Bridge:Boolean);
  var S:TTileRoadSeg;
  begin
    S:=Default(TTileRoadSeg);S.Width:=4;S.IsBridge:=Bridge;S.WayId:=42;
    S.Traffic.NodeA:=A;S.Traffic.NodeB:=B;
    S.X0:=X0;S.X1:=X1;S.Z1:=Z1;Model.AddRoadSeg(S);
  end;
  procedure Panel(X0,X1:Single;Id:Int64);
  var J,K:Integer;
  begin
    K:=Mesh.VertexCount;
    for J:=0 to 3 do begin
      V:=Default(TMeshVertex);V.OsmId:=Id;V.Position:=Vector3(X0,0,1.85);
      if J in [1,2] then V.Position.X:=X1;
      if J>=2 then begin V.UV.Y:=1;V.Position.Y:=1.10 end;
      Mesh.AddVertex(V);
    end;
    Mesh.AddQuad(K,K+1,K+2,K+3);
  end;
begin
  Model:=TTileModel.Create;Mesh:=TMesh.Create('test-rail');
  try
    Road(1,2,0,10,0,True);Road(2,3,10,20,0,True);
    Road(3,4,20,25,0,False);Road(4,5,25,32,0,False);
    Panel(0,10,42);Panel(10,20,42);Panel(20,25,42);Panel(20,25,99);
    Mask:=BridgeApproachMask(Model,Mesh.Vertices,Mesh.Indices);
    Check(Length(Mask)=0,'ordinary approach shortened without intersection');
    Road(4,6,25,25,8,False);Road(2,7,10,10,4,False);Road(2,8,10,10,-4,False);
    Mask:=BridgeApproachMask(Model,Mesh.Vertices,Mesh.Indices);
    Check(Length(Mask)=8,'overrun mask missing');
    for I:=0 to 7 do Check(Mask[I]=(I in [4,5]),'clipped deck or unrelated fence');
  finally Mesh.Free;Model.Free end;
end;

procedure RoadsideSigns;
var Model:TTileModel;Seg:TTileRoadSeg;C:TGroundCompositeMesh;V:TMeshVertex;
  Ground:TGpuGroundTile;Geo:TIndexedFaceSetNode;Atlas:TPlateGlyphAtlas;
  Signs:TRiverSignArray;Anchors:TPlateTileAnchorArray;Mesh:TMesh;
  I,N,Made,AC,Changed,Base,Panel:Integer;P,Q:TVector3;
begin
  Model:=TTileModel.Create;C:=TGroundCompositeMesh.Create;
  Ground:=TGpuGroundTile.Create;Geo:=nil;Atlas:=TPlateGlyphAtlas.Create;
  try
    Seg:=Default(TTileRoadSeg);Seg.Width:=14.5;Seg.X1:=25;Seg.WayId:=42;
    Seg.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_SIGNAL_A;
    Model.AddRoadSeg(Seg);
    C.ReserveForSlice(4,2);
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    for I:=0 to 3 do begin
      V.Position:=Vector3(-25+50*(I mod 2),0.36,-25+50*(I div 2));
      C.AppendVertex(V,GROUND_MAT_GRASS);
    end;
    C.AppendTriangle(0,2,1);C.AppendTriangle(1,2,3);C.TrimArrays;
    Geo:=BuildCompositeIFS(C,'texCoord','normal',True);Ground.Add(Geo,2);
    P:=SignalPoleBase(Model,Ground,TVector3.Zero,1);
    Check((Abs(P.Z)>7.5) and (Abs(P.Y-0.348)<0.01),'signal on road or floating');
    P:=Vector3(0,0,1);
    Check((SignalPoleBase(Model,Ground,P,1)-P).LengthSqr<1e-8,'mapped signal unexpectedly moved');
    SetLength(Signs,1);Signs[0].WayId:=42;Signs[0].Name:='River';
    Signs[0].Adx:=1;
    Changed:=0;
    for I:=0 to 3 do begin
      { Exercise both a legacy narrow placement on a wide road and
        the correct road width now passed by the generator. }
      if I<2 then Signs[0].Prio:=5.5 else Signs[0].Prio:=Seg.Width;
      Mesh:=TMesh.Create('river');
      try
        if not Odd(I) then Signs[0].Num:=18 else Signs[0].Num:=-1;
        AC:=0;Made:=0;
        TPlateBuilder.AppendRiverSigns(Mesh,Signs,Atlas,Anchors,AC,Made);
        Check((Made=1) and (AC=1),'river sign count');
        N:=Mesh.TriangleCount;Base:=Mesh.VertexCount-4;Panel:=Base-4;
        if I<2 then Check(Mesh.VertexAt[Panel].Position.Z<7.25,'bad legacy fixture')
        else Check(Mesh.VertexAt[Panel].Position.Z>=7.5,'generated sign sticks into road');
        FitApproachSigns(Mesh,Atlas,Model,Ground,TVector3.Zero,1);
        if not Odd(I) then begin
          Check(Mesh.TriangleCount=N-6,'old diagnostic prefix still visible');
          Changed:=Mesh.TriangleCount;
        end else Check((Mesh.TriangleCount=N) and (N=Changed),'trimmed a regular name');
        P:=Mesh.VertexAt[Panel].Position;Q:=Mesh.VertexAt[Panel+1].Position;
        Check(P.Z>=7.5,'board protrudes into moving lane');
        Check(Abs(Mesh.VertexAt[Base].Position.Y-0.348)<0.01,'sign fails to meet ground');
        Check(Abs(Mesh.VertexAt[Base].Position.Z+Mesh.VertexAt[Base+1].Position.Z
          -P.Z-Q.Z)<0.005,'post not centered');
      finally Mesh.Free end;
    end;
    Signs[0].Name:='Voskresensky Canal'; Signs[0].Num:=-1;
    Mesh:=TMesh.Create('water');
    try
      AC:=0;Made:=0;
      TPlateBuilder.AppendRiverSigns(Mesh,Signs,Atlas,Anchors,AC,Made);
      Check((Made=1) and (AC=1),'missing canal name');
      Base:=Mesh.VertexCount-4; Panel:=Base-4;
      P:=Mesh.VertexAt[Panel].Position;Q:=Mesh.VertexAt[Panel+1].Position;
      Check((Abs(P.Z-Q.Z)<=3.61) and (Abs(P.Z-Q.Z)>2.0),'oversized water name');
      Check(Min(P.Z,Q.Z)>=7.49,'compact water sign extends into road');
      Check(Abs(Mesh.VertexAt[Base].Position.Z+Mesh.VertexAt[Base+1].Position.Z
        -P.Z-Q.Z)<0.005,'compact water sign and support are misaligned');
    finally Mesh.Free end;
  finally Atlas.Free;Ground.Free;Geo.Free;C.Free;Model.Free end;
end;

procedure UnderBridge;
var Model:TTileModel;Seg:TTileRoadSeg;Rec:TTileMeshRec;V:TMeshVertex;
  Source:TPreparedGrassSource;I,J:Integer;Area:Single;P:TVector3;
begin
  Model:=TTileModel.Create;Rec:=Default(TTileMeshRec);Rec.Mesh:=TMesh.Create('deck');
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=404;Seg.IsBridge:=True;Model.AddRoadSeg(Seg);
    V:=Default(TMeshVertex);V.OsmId:=404;SetLength(Rec.MatIds,4);
    for I:=0 to 3 do begin
      V.Position:=Vector3(2*(I mod 2),1,2*(I div 2));
      Rec.Mesh.AddVertex(V);Rec.MatIds[I]:=GROUND_MAT_ROAD_MAJOR;
    end;
    Rec.Mesh.AddTriangle(0,2,1);Rec.Mesh.AddTriangle(1,3,2); { opposite windings }
    Source:=Default(TPreparedGrassSource);
    for J:=0 to 2 do begin
      SetLength(Source.Triangles,1);
      with Source.Triangles[0] do begin
        A:=Vector3(63,-3*J,13);B:=Vector3(67,-3*J,13);C:=Vector3(63,-3*J,17);
        if J=2 then begin A.Y:=3;B.Y:=3;C.Y:=3 end;
        UpA:=-2;UpB:=-6;UpC:=-2;Material:=GROUND_MAT_GRASS;
      end;
      ClipBridgeGrass(Source,Model,Rec,63,13,1);
      Area:=0;
      for I:=0 to High(Source.Triangles) do with Source.Triangles[I] do begin
        Area:=Area+0.5*Abs(TVector3.CrossProduct(B-A,C-A).Y);
        P:=(A+B+C)*(1/3);
        if J=0 then Check((P.X>=65) or (P.Z>=15),'a clipped blade can pierce the deck');
        Check((Abs(UpA+A.X-61)<0.0001) and (Abs(UpB+B.X-61)<0.0001) and
          (Abs(UpC+C.X-61)<0.0001),'verge field changed on a cut');
      end;
      if J=0 then Check(Abs(Area-4)<0.001,'bridge clipping lost the adjacent lawn')
      else Check(Abs(Area-8)<0.001,'high bridge or upper bank lost its grass');
    end;
  finally Rec.Mesh.Free;Model.Free end;
end;

procedure Covers;
var Points:TManholeArray;Node:TAbstractChildNode;G:TIndexedFaceSetNode;
  V:TCoordinateNode;I:Integer;P:TVector3;
begin
  SetLength(Points,2);Points[0].Normal:=Vector3(0,1,0);Points[0].Kind:=2;
  Points[1].Normal:=Points[0].Normal;Points[1].Kind:=3;
  Node:=BuildManholeNode(Points,1);
  try
    G:=TIndexedFaceSetNode(TShapeNode(Node).Geometry);V:=TCoordinateNode(G.Coord);
    Check(V.FdPoint.Count=28,'round and rectangular covers');
    for I:=0 to 23 do begin
      P:=V.FdPoint.Items[I];Check(Abs(P.Length-0.4)<0.0001,'square corner in shadow footprint');
    end;
  finally Node.Free end;
end;
begin
  Street(GROUND_MAT_GRASS,True,True,False);
  Street(GROUND_MAT_GRASS,True,False,False);
  Street(GROUND_MAT_GRASS,True,True,True);
  Street(GROUND_MAT_ROAD_FOOTWAY,True,True,False);
  Street(GROUND_MAT_ROAD_FOOTWAY,True,True,False,0.41);
  Street(GROUND_MAT_ROAD_FOOTWAY,True,True,False,0.89);
  Street(GROUND_MAT_GRASS,True,True,False,0.41);
  Street(GROUND_MAT_GRASS,True,True,False,1.126);
  Street(GROUND_MAT_GRASS,True,True,False,1.174);
  Street(GROUND_MAT_GRASS,True,True,False,1.44);
  Street(GROUND_MAT_GRASS,True,True,False,1.88);
  Street(GROUND_MAT_GRASS,True,True,False,2.52);
  Street(GROUND_MAT_ROAD_FOOTWAY,False,True,False);
  Street(GROUND_MAT_ROAD_FOOTWAY,True,False,False);
  Paving(False,False,GROUND_MAT_TERRAIN,0,1);
  Paving(True,True,GROUND_MAT_GRASS,0.14,1.05);
  Paving(False,True,GROUND_MAT_GRAVEL,0,0.94);
  Paving(False,False,GROUND_MAT_WATER,0,1);
  Paving(True,False,GROUND_MAT_GRASS,0.18,1);
  CheckDroppedSlope;CheckObliqueGrass;CheckClippedGrass;
  Railing;Covers;RoadsideSigns;UnderBridge;
  WriteLn('PASS RoadEdgeRealismTests checks=',Checks);
end.

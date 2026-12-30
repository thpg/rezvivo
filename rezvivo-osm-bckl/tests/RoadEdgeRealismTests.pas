program RoadEdgeRealismTests;
{$mode objfpc}{$H+}
{ CPU fixtures. Uses the same tile, material binding and grass preparation
  as a real ride. No external map, display or GL context required. }
uses {$ifdef UNIX}cthreads,{$endif} SysUtils,Math,CastleVectors,X3DNodes,Osm3dGeomMesh,Osm3dTileX3D,
  Osm3dGroundComposite,Osm3dRoadSurfaceBinding,Osm3dRoadCurbs,Osm3dRoadSurface,
  Osm3dGroundSurfaceQuery,Osm3dGeomPlates,Osm3dPlateAtlas,Osm3dGpuGround,Osm3dVehicleData,
  Osm3dRenderGrass,Osm3dRoadsideFixtures,Osm3dSignalArm,Osm3dManholeRender,Osm3dManholeData;

var Checks:Integer;
procedure Check(OK:Boolean;const Text:string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Text);
end;

procedure CheckRoadStreamTransfer;
var P:TPreparedRoadSurface;G1,G2:TIndexedFaceSetNode;C,S:Pointer;I:Integer;
begin
  P:=TPreparedRoadSurface.Create;G1:=TIndexedFaceSetNode.Create;G2:=TIndexedFaceSetNode.Create;
  try
    SetLength(P.Coord,16);SetLength(P.Style,16);
    for I:=0 to 15 do begin P.Coord[I]:=0.25*I;P.Style[I]:=I-3.5 end;
    C:=Pointer(P.Coord);S:=Pointer(P.Style);
    P.Attach(G1);
    Check((Pointer(P.Coord)=C)and(Pointer(P.Style)=S),'reusable attachment consumed its input');
    P.Attach(G2,True);
    Check((P.Coord=nil)and(P.Style=nil),'attached streams still owned by worker');
    FreeAndNil(P);
    for I:=0 to 1 do
      with TFloatVertexAttributeNode(G2.FdAttrib[I]) do begin
        Check(FdValue.Count=16,'attribute length');
        Check(CompareMem(FdValue.Items.L,TFloatVertexAttributeNode(G1.FdAttrib[I]).FdValue.Items.L,
          16*SizeOf(Single)),'attachment changed road values');
        if I=0 then Check(Pointer(FdValue.Items.L)=C,'coord was copied')
        else Check(Pointer(FdValue.Items.L)=S,'style was copied');
      end;
  finally G1.Free;G2.Free;P.Free end;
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

procedure CheckMaterialJoin;
const S:array[0..3] of Single=(0,0.062,2.4,6);
var M:TGroundCompositeMesh;Model:TTileModel;Curb:TCurbMesh;P:TVector3;
    Pass,I,J,F,Id:Integer;Bottom,Top,Should:Single;
  procedure Quad(A,B,W:Single;Mat:Integer);
  var K,V0:Integer;V:TMeshVertex;
  begin
    V0:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;
    for K:=0 to 3 do begin
      V.Position:=Vector3(A+(B-A)*(K and 1),0,W*(K shr 1));
      if Pass=1 then V.Position.X:=6-V.Position.X;
      V.UV:=Vector2(K shr 1,V.Position.X/10);
      M.AppendVertex(V,Mat);
    end;
    M.AppendTriangle(V0,V0+2,V0+1);M.AppendTriangle(V0+1,V0+2,V0+3);
  end;
begin
  for Pass:=0 to 1 do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;Curb:=Default(TCurbMesh);
    try
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=6;MaxX:=8;MinZ:=8;MaxZ:=11;
      end;
      for J:=0 to 2 do begin
        Quad(S[J],S[J+1],-6,GROUND_MAT_ROAD_MINOR+(J mod 2));
        Quad(S[J],S[J+1],2,GROUND_MAT_GRASS);
      end;
      M.TrimArrays;F:=M.VertexCount;
      Check(AppendUrbanRoadCurbs(M,Model,TVector3.Zero,1,Curb)>=3,'lost road material boundary');
      for J:=1 to 2 do begin
        Id:=0;Bottom:=1;Top:=0;
        for I:=F to M.VertexCount-1 do begin
          P:=M.PositionOf(I);if Pass=1 then P.X:=6-P.X;
          if (Abs(P.X-S[J])>0.001) or (Abs(P.Z-ROAD_CURB_OFFSETS[3])>0.001) then Continue;
          Id:=Id or (1 shl (M.MatIdOf(I)-GROUND_MAT_ROAD_MINOR));
          Bottom:=Min(Bottom,P.Y);Top:=Max(Top,P.Y);
        end;
        Check(Id=3,'curb material transition was simplified away');
        Should:=0.002+ROAD_CURB_HEIGHT*Min(1.0,S[J]/ROAD_CURB_DROP_RUN);
        Check((Abs(Top-Should)<0.001) and (Abs(Bottom-Should)<0.001),
          'curb lift resets at a change of road class');
      end;
    finally Model.Free;M.Free end;
  end;
end;

procedure CheckUrbanContinuity;
var M:TGroundCompositeMesh;Model:TTileModel;Curb:TCurbMesh;P:TVector3;
    Pass,I,J,F,K:Integer;X,A,B,Nearest:Single;Crossed:Boolean;
  procedure Quad(A,B,W:Single;Mat:Integer);
  var K,V0:Integer;V:TMeshVertex;
  begin
    V0:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;
    for K:=0 to 3 do begin
      V.Position:=Vector3(A+(B-A)*(K and 1),0,W*(K shr 1));
      if Odd(Pass) then V.Position.X:=-V.Position.X;
      V.UV:=Vector2(K shr 1,V.Position.X/10);
      M.AppendVertex(V,Mat);
    end;
    M.AppendTriangle(V0,V0+2,V0+1);M.AppendTriangle(V0+1,V0+2,V0+3);
  end;
begin
  for Pass:=0 to 7 do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;Curb:=Default(TCurbMesh);
    try
      SetLength(Model.BuildingObstacles,6);
      Nearest:=53;
      if Pass in [2,3] then Nearest:=78; { long rural interval }
      for I:=0 to 5 do with Model.BuildingObstacles[I] do begin
        X:=Nearest+8*(I mod 3)+2;
        if (I<3) or (Pass>=6) then X:=-X;
        MinX:=X-2;MaxX:=X+2;MinZ:=60;MaxZ:=64;
      end;
      for J:=-22 to 22 do begin
        X:=4*J;
        Quad(X-2,X+2,-6,GROUND_MAT_ROAD_MINOR);
        { A side road still opens the chain on both approaches. }
        if (J=0) and (Pass in [4,5]) then Quad(X-2,X+2,12,GROUND_MAT_ROAD_MINOR)
        else Quad(X-2,X+2,2,GROUND_MAT_GRASS);
      end;
      M.TrimArrays;F:=M.TriangleCount;
      Check(AppendUrbanRoadCurbs(M,Model,TVector3.Zero,1,Curb)>0,'missing urban approach');
      Crossed:=False;
      for I:=F to M.TriangleCount-1 do begin
        A:=1000;B:=-1000;
        for K:=0 to 2 do begin
          P:=M.PositionOf(M.Indices[I*3+K]);
          if (P.Y<0.08) or (Abs(P.Z)>0.4) then Continue;
          A:=Min(A,P.X);B:=Max(B,P.X);
        end;
        if (A<=0)and(B>=0) then Crossed:=True;
      end;
      Check(Crossed=(Pass<2),'short urban gap or real break '+IntToStr(Pass));
    finally Model.Free;M.Free end;
  end;
end;

procedure CheckPathAtRoadEnd;
var M:TGroundCompositeMesh;Model:TTileModel;Curb:TCurbMesh;P:TVector3;
    I,Pass,Parts:Integer;Blocked,Kept:Boolean;
  procedure Quad(X0,X1,Z0,Z1,Y:Single;Surface:Integer;Crosses:Boolean);
  var Start,K:Integer;V:TMeshVertex;
  begin
    Start:=M.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Surface;
    for K:=0 to 3 do begin
      V.Position:=Vector3(X0+(X1-X0)*(K and 1),Y,Z0+(Z1-Z0)*(K shr 1));
      if Crosses then V.UV:=Vector2(K and 1,V.Position.Z/10)
      else V.UV:=Vector2(K shr 1,V.Position.X/10);
      M.AppendVertex(V,Surface);
    end;
    M.AppendTriangle(Start,Start+2,Start+1);M.AppendTriangle(Start+1,Start+2,Start+3);
  end;
begin
  for Pass:=0 to 2 do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;Curb:=Default(TCurbMesh);
    try
      SetLength(Model.BuildingObstacles,3);
      for I:=0 to 2 do with Model.BuildingObstacles[I] do begin
        MinX:=6;MaxX:=8;MinZ:=8;MaxZ:=11;
      end;
      Quad(-5,5,-4,0,0,GROUND_MAT_ROAD_SERVICE,False);
      Quad(-5,5,0,0.12,0,GROUND_MAT_GRASS,False);
      { A narrow cut remnant at the end of the asphalt, a pavement along
        the street and an elevated path must give different results. }
      Quad(-1.1,1.1,0.12,4,3*Ord(Pass=2),GROUND_MAT_ROAD_FOOTWAY,Pass<>1);
      Parts:=AppendUrbanRoadCurbs(M,Model,TVector3.Zero,1,Curb);
      Blocked:=False;Kept:=False;
      for I:=0 to High(Curb.Indices) do begin
        P:=Curb.Positions[Curb.Indices[I]];
        if (Abs(P.X)>1.5) and (P.Y>0.08) then Kept:=True;
        if (Abs(P.X)<1.07) and (P.Y>0.012) then Blocked:=True;
      end;
      Check((Parts>0) and Kept,'transverse path removed lateral curb');
      if Pass=0 then begin
        Check((Parts>=2) and not Blocked,'curb covers a transverse walkway after a narrow cut');
      end else Check(Parts=1,'parallel or elevated path breaks curb');
    finally Model.Free;M.Free end;
  end;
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

procedure CheckTrailPatch;
var
  Mesh:TGroundCompositeMesh;Model:TTileModel;Way:TTileRoadSeg;D:TPreparedRoadSurface;
  Surface,First,I,Pool:Integer;
  SharedWay,Reverse:Boolean;
  Offset:Single;
  procedure Arm(Patch:Boolean);
  var N:Integer;Owner:Int64;
    procedure Point(X,Z:Single);
    var V:TMeshVertex;
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X,0,Z);
      V.Normal:=Vector3(0,1,0);V.OsmId:=Owner;
      if Patch then V.UV:=Vector2(ROAD_JUNCTION_UV_SHIFT+0.2-Z*0.3,1.7+X*0.1)
      else V.UV:=Vector2(-Z*0.5,X*0.1);
      Mesh.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
    end;
  begin
    Owner:=72+Ord(Patch and not SharedWay);
    N:=Mesh.VertexCount;
    Point(2,0);Point(2,-2);
    if Patch then begin Point(3,-1);Mesh.AppendTriangle(N,N+2,N+1) end
    else begin Point(0,-1);Mesh.AppendTriangle(N,N+1,N+2) end;
  end;
begin
  { The patch has its own texture frame even when its geometry belongs to
    the same OSM way. Only the two welded vertices on the approach and the
    patch itself use the common aggregate. The far end keeps its own ruts. }
  for Surface:=ROAD_SURFACE_DIRT to ROAD_SURFACE_SAND do
    for SharedWay:=False to True do for Reverse:=False to True do begin
      Mesh:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;D:=nil;
      try
        Way:=Default(TTileRoadSeg);Way.Width:=2;Way.X1:=4;Way.Z0:=-1;Way.Z1:=-1;
        Way.Surface.Asphalt:=Surface;Way.Surface.UVScale:=10;Way.Surface.UVMax:=1;
        Way.WayId:=72;Model.AddRoadSeg(Way);
        if not SharedWay then begin Way.WayId:=73;Model.AddRoadSeg(Way) end;
        Arm(Reverse);Arm(not Reverse);Mesh.TrimArrays;
        D:=PrepareRoadSurface(Mesh,Model,TVector3.Zero,TVector3.Zero,1);
        Check(D<>nil,'trail patch not bound');
        First:=3*Ord(Reverse);
        for I:=0 to 5 do begin
          Pool:=Round(D.Coord[I*4+3]);
          Check(Pool>0,'trail patch lost material page');
          Offset:=D.Coord[I*4+3]-Pool;
          if I=First+2 then Check(Abs(Offset)<0.001,'blend reached plain trail')
          else Check(Abs(Offset-0.25)<0.001,'trail patch has a hard seam');
          Check(((Round(D.Style[I*4+2]) and ROAD_STYLE_JUNCTION)<>0)=
            ((I<First) or (I>=First+3)),'junction flag escaped the patch');
        end;
      finally D.Free;Model.Free;Mesh.Free end;
    end;
end;

procedure CheckDirtJunctionBorders;
var Mesh:TGroundCompositeMesh;Model:TTileModel;Way:TTileRoadSeg;
    D:TPreparedRoadSurface;I,Mode,Mat:Integer;
  procedure Point(X,Z:Single;Surface:Integer);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,0,Z);
    if (Surface=GROUND_MAT_GRASS) and (Mode=3) then V.Position.Y:=-4;
    V.Normal:=Vector3(0,1,0);V.OsmId:=Surface;
    V.UV:=Vector2(ROAD_JUNCTION_UV_SHIFT+0.5-Z*0.1,X*0.1);
    Mesh.AppendVertex(V,Surface);
  end;
  function Gap(A,B:Integer):Single;
  var Ch:Integer;
    function Distance(Index:Integer):Single;
    var WordValue:Integer;
    begin
      WordValue:=Max(0,Round(D.Style[Index*4+(Ch and 1)]));
      if Ch>=2 then WordValue:=WordValue shr 9;
      Result:=(511-(WordValue and 511))/32;
    end;
  begin
    Result:=16;
    for Ch:=0 to 3 do
      Result:=Min(Result,0.5*(Distance(A)+Distance(B)));
  end;
begin
  { Same UVs throughout. The only difference between test cases is the
    actual contact with land. A diagonal has two copies with separate UVs. }
  for Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_DIRT] do
    for Mode:=0 to 4 do begin
      Mesh:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;D:=nil;
      try
        Way:=Default(TTileRoadSeg);Way.Width:=3;Way.X1:=4;Way.Z0:=-1;Way.Z1:=-1;
        Way.WayId:=Mat;Way.Surface.Asphalt:=ROAD_SURFACE_DIRT;
        Way.IsBridge:=Mode=4;
        Way.Surface.UVScale:=10;Way.Surface.UVMax:=1;Model.AddRoadSeg(Way);
        Point(0,0,Mat);Point(4,0,Mat);Point(4,-3,Mat);Mesh.AppendTriangle(0,1,2);
        Point(0,0,Mat);Point(4,-3,Mat);Point(0,-3,Mat);Mesh.AppendTriangle(3,4,5);
        Point(0,0,GROUND_MAT_GRASS);Point(4,0,GROUND_MAT_GRASS);
        Point(4,-3,GROUND_MAT_GRASS);Point(0,-3,GROUND_MAT_GRASS);
        Point(2,1,GROUND_MAT_GRASS);Point(5,-1,GROUND_MAT_GRASS);
        Point(2,-4,GROUND_MAT_GRASS);Point(-1,-1,GROUND_MAT_GRASS);
        if Mode<>0 then begin Mesh.AppendTriangle(7,6,10);Mesh.AppendTriangle(9,8,12) end;
        if Mode=2 then begin Mesh.AppendTriangle(8,7,11);Mesh.AppendTriangle(6,9,13) end;
        Mesh.TrimArrays;
        D:=PrepareRoadSurface(Mesh,Model,TVector3.Zero,TVector3.Zero,1);
        Check(D<>nil,'missing junction data');
        for I:=0 to 5 do begin
          Check((Round(D.Style[I*4+2]) and ROAD_STYLE_JUNCTION)<>0,'junction flag lost');
          Check(Round(D.Coord[I*4+3])>0,'junction page lost');
        end;
        Check((Gap(0,1)<0.001)=(Mode in [1,2]),'wrong top dirt bank');
        Check((Gap(4,5)<0.001)=(Mode in [1,2]),'wrong bottom dirt bank');
        Check((Gap(1,2)<0.001)=(Mode=2),'dirt crossed the right approach');
        Check((Gap(5,3)<0.001)=(Mode=2),'dirt crossed the left approach');
        Check((Gap(0,2)>0.7) and (Gap(3,4)>0.7),'dirt crossed internal junction diagonal');
      finally D.Free;Model.Free;Mesh.Free end;
    end;
end;

procedure CheckPaverCorners;
var M:TGroundCompositeMesh;Model:TTileModel;Way:TTileRoadSeg;
    D:TPreparedRoadSurface;Mat:Integer;
  procedure Point(X,Z:Single;Surface:Integer);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,0,Z);
    V.UV:=Vector2(-Z*0.5,X*0.1);V.Normal:=Vector3(0,1,0);
    V.OsmId:=Surface;M.AppendVertex(V,Surface);
  end;
  function Midpoint(A,B:Integer):Single;
  var I:Integer;
  begin
    Result:=16;
    for I:=0 to 1 do begin
      Result:=Min(Result,0.5*(D.Style[A*4+I]+D.Style[B*4+I]));
      Result:=Min(Result,0.5*(D.Coord[A*4+I]+D.Coord[B*4+I]));
    end;
  end;
begin
  { All four corners genuinely touch soil. Both copies of the diagonal
    through this paved junction must stay clean, including a split UV seam. }
  for Mat in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY] do begin
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;D:=nil;
    try
      Way:=Default(TTileRoadSeg);Way.Width:=2;Way.X1:=4;Way.Z0:=-1;Way.Z1:=-1;
      Way.WayId:=Mat;Way.Surface.Asphalt:=ROAD_SURFACE_PAVERS;
      Way.Surface.UVScale:=10;Way.Surface.UVMax:=1;Model.AddRoadSeg(Way);
      Point(0,0,Mat);Point(4,0,Mat);Point(4,-2,Mat);M.AppendTriangle(0,1,2);
      Point(0,0,Mat);Point(4,-2,Mat);Point(0,-2,Mat);M.AppendTriangle(3,4,5);
      Point(0,0,GROUND_MAT_GRASS);Point(4,0,GROUND_MAT_GRASS);
      Point(4,-2,GROUND_MAT_GRASS);Point(0,-2,GROUND_MAT_GRASS);
      Point(2,1,GROUND_MAT_GRASS);Point(5,-1,GROUND_MAT_GRASS);
      Point(2,-3,GROUND_MAT_GRASS);Point(-1,-1,GROUND_MAT_GRASS);
      M.AppendTriangle(7,6,10);M.AppendTriangle(8,7,11);
      M.AppendTriangle(9,8,12);M.AppendTriangle(6,9,13);
      M.TrimArrays;
      D:=PrepareRoadSurface(M,Model,TVector3.Zero,TVector3.Zero,1);
      Check((D<>nil) and (D.Style[2]=ROAD_STYLE_PAVERS),'missing block paving');
      Check((Midpoint(0,1)<0.001) and (Midpoint(1,2)<0.001) and
        (Midpoint(4,5)<0.001) and (Midpoint(5,3)<0.001),'paving lost perimeter');
      Check((Midpoint(0,2)>0.21) and (Midpoint(3,4)>0.21),
        'soil crossed internal paving diagonal');
    finally D.Free;Model.Free;M.Free end;
  end;
end;

procedure CheckEarthenFootway;
var M:TGroundCompositeMesh;Model:TTileModel;Way:TTileRoadSeg;
    D:TPreparedRoadSurface;Surface:Integer;
  function Margin(V:Integer):Single;
  begin
    Result:=Min(Min(D.Style[V*4],D.Style[V*4+1]),Min(D.Coord[V*4],D.Coord[V*4+1]));
  end;
  procedure Point(X,Z:Single;Mat:Integer);
  var V:TMeshVertex;
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,0,Z);
    V.UV:=Vector2(-Z*0.5,X*0.1);
    V.Normal:=Vector3(0,1,0);V.OsmId:=Mat;M.AppendVertex(V,Mat);
  end;
begin
  { The same walking ribbon can be paved or a path through grass. Only
    the latter owns a worn shoulder in the adjacent vegetation. }
  for Surface:=ROAD_SURFACE_ASPHALT to ROAD_SURFACE_PAVERS do begin
    if not (Surface in [ROAD_SURFACE_ASPHALT,ROAD_SURFACE_PAVERS]) and
      (RoadUnpavedKind(Surface)=0) then Continue;
    M:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;D:=nil;
    try
      Way:=Default(TTileRoadSeg);Way.Width:=2;Way.X1:=4;Way.Z0:=-1;Way.Z1:=-1;
      Way.WayId:=GROUND_MAT_ROAD_FOOTWAY;Way.Surface.Asphalt:=Surface;
      Way.Surface.UVScale:=10;Way.Surface.UVMax:=1;Model.AddRoadSeg(Way);
      Point(0,0,GROUND_MAT_ROAD_FOOTWAY);Point(4,0,GROUND_MAT_ROAD_FOOTWAY);
      Point(0,-2,GROUND_MAT_ROAD_FOOTWAY);M.AppendTriangle(0,1,2);
      Point(0,0,GROUND_MAT_GRASS);Point(4,0,GROUND_MAT_GRASS);
      Point(1,0.64,GROUND_MAT_GRASS);M.AppendTriangle(3,5,4);
      { A second trail touches only the point opposite CA. All three
        lawn vertices now touch paths, but no other edge is shared. }
      Point(1,0.64,GROUND_MAT_ROAD_FOOTWAY);Point(1.8,1.63,GROUND_MAT_ROAD_FOOTWAY);
      Point(0.8,1.63,GROUND_MAT_ROAD_FOOTWAY);M.AppendTriangle(6,7,8);
      M.TrimArrays;
      D:=PrepareRoadSurface(M,Model,TVector3.Zero,TVector3.Zero,1);
      if Surface in [ROAD_SURFACE_ASPHALT,ROAD_SURFACE_PAVERS] then begin
        if Surface=ROAD_SURFACE_PAVERS then begin
          Check((D<>nil) and (D.Style[2]=ROAD_STYLE_PAVERS) and (D.Style[10]=ROAD_STYLE_PAVERS),
            'block paving style changed across triangle');
          Check((D.Coord[2]=0) and (D.Coord[3]=0),'block paving borrowed a road page');
          Check((Margin(0)<0.001) and (Margin(1)<0.001),
            'block paving lost shared grass edge');
          Check(Margin(2)>1.99,'a diagonal became a dirty border on block paving');
          Check(Margin(6)>0.63,'point contact became a dirty border on block paving');
        end;
        Check((D<>nil) and (D.Style[2]<ROAD_STYLE_UNPAVED) and (Length(D.Verges)=0) and (Length(D.GrassEdges)=0),
          'unworn sidewalk acquired a dirt verge');
        Continue;
      end;
      Check((D<>nil) and (D.Style[2]>=ROAD_STYLE_UNPAVED),'unpaved footway material');
      Check((Length(D.GrassEdges)=3) and (D.GrassEdges[1]=4),'footway must share only CA');
      Check(Length(D.Verges)=0,'a path must not paint an asphalt shoulder');
      { A road reaches the first corner. Only this end of the trail now
        inherits the worn bank, with the original surface flags intact. }
      FreeAndNil(D);
      Way.WayId:=GROUND_MAT_ROAD_DIRT;Way.Surface.Asphalt:=ROAD_SURFACE_DIRT;
      Model.AddRoadSeg(Way);
      Point(0,0,GROUND_MAT_ROAD_DIRT);Point(-3,0,GROUND_MAT_ROAD_DIRT);
      Point(-2,-3,GROUND_MAT_ROAD_DIRT);M.AppendTriangle(9,10,11);
      M.TrimArrays;
      D:=PrepareRoadSurface(M,Model,TVector3.Zero,TVector3.Zero,1);
      Check((D<>nil) and (Length(D.Verges)>0),'missing road next to path');
      Check((Round(D.Style[2])=Round(D.Style[6])) and (Frac(D.Style[6])=0),
        'approach changed footway style or reached distant turf');
      Check(Abs(4-16*Frac(D.Style[2])-D.Style[3*4])<0.001,
        'path did not inherit the grass side of a road verge');
    finally D.Free;Model.Free;M.Free end;
  end;
end;

procedure CheckTrailFork;
var Mesh:TMesh;Source:TPreparedGrassSource;Edges:TGrassEdgeMasks;Mask,I,Expected:Integer;
    Area,H,Shift:Single;Side:TGrassTriangle;
begin
  SetLength(Edges,1);
  for Mask:=0 to 7 do for I:=0 to 1 do begin
    Mesh:=TMesh.Create('trail fork');
    try
      Shift:=I*318000;
      Mesh.AddVertex(Vector3(0,0,0),Vector3(0,1,0),TVector2.Zero);
      Mesh.AddVertex(Vector3(0,0,4),Vector3(0,1,0),TVector2.Zero);
      Mesh.AddVertex(Vector3(3,0,0),Vector3(0,1,0),TVector2.Zero);
      Mesh.AddTriangle(0,1,2);
      Edges[0]:=Mask;
      Source:=PrepareGrassTileSource(Mesh,[],Shift,-Shift,1,CaptureGrassSourceRules,
        GROUND_MAT_COUNT+6,nil,Edges);
      Expected:=Max(1,Ord(Odd(Mask))+Ord(Odd(Mask shr 1))+Ord(Odd(Mask shr 2)));
      Check(Length(Source.Triangles)=Expected,'a fork must have one plane per common edge');
      Area:=0;
      for Side in Source.Triangles do begin
        H:=(Side.B.Z-Side.A.Z)*(Side.C.X-Side.A.X)-(Side.C.Z-Side.A.Z)*(Side.B.X-Side.A.X);
        Check(H>0,'flipped triangle in a trail fork');
        Area:=Area+H*0.5;
        if Mask=0 then Check(Side.UpA>0,'internal lawn diagonal acquired an edge')
        else begin
          Check((Side.UpA< -2) and (Side.UpA=Side.UpB),'wrong root datum');
          Check(Side.UpC< -3.25,'triangle centre has no grass');
          if Mask=7 then Check(Abs((Side.UpA-Side.UpC)/1.72-1)<0.001,'inradius of enclosed lawn');
        end;
      end;
      { For sides AB+CA the bisector intersects BC at (12/7,12/7).
        At 318 km the nearest representable Single is (55/32,55/32).
        Require precisely that rounding, with no error on the other cuts. }
      if (I=1) and (Mask=5) then
        Check(Abs(Area-3.5*(55/32))<0.001,'fork rounded outside its world grid cell')
      else Check(Abs(Area-6)<0.001,'fork changed grass coverage');
    finally Mesh.Free end;
  end;
end;

procedure CheckShoreJunction;
var Mesh:TMesh;Source:TPreparedGrassSource;Edges:TGrassEdgeMasks;
    Mask,Faces,Bit,Edge,NWet,NGrass:Integer;
    Side:TGrassTriangle;Area,Height,Plane:Single;
begin
  SetLength(Edges,1);
  Mesh:=TMesh.Create('contact edges');
  try
    Mesh.AddVertex(Vector3(0,0,0),Vector3(0,1,0),TVector2.Zero);
    Mesh.AddVertex(Vector3(0,0,4),Vector3(0,1,0),TVector2.Zero);
    Mesh.AddVertex(Vector3(3,0,0),Vector3(0,1,0),TVector2.Zero);
    Mesh.AddTriangle(0,1,2);
    for Mask:=8 to 63 do begin
      Edges[0]:=Mask;
      Faces:=0;NWet:=0;
      for Bit:=0 to 2 do begin
        if (Mask and (9 shl Bit))<>0 then Inc(Faces);
        if (Mask and (8 shl Bit))<>0 then Inc(NWet);
      end;
      Source:=PrepareGrassTileSource(Mesh,[],0,0,1,CaptureGrassSourceRules,
        GROUND_MAT_COUNT+6,nil,Edges);
      Check(Length(Source.Triangles)=Faces,'a shared wet edge must not become two plates');
      Area:=0;NGrass:=0;
      for Side in Source.Triangles do begin
        if (Side.A.X=0) and (Side.B.X=0) then Edge:=8
        else if (Side.A.Z=0) and (Side.B.Z=0) then Edge:=32 else Edge:=16;
        Height:=(Side.B.Z-Side.A.Z)*(Side.C.X-Side.A.X)-(Side.C.Z-Side.A.Z)*(Side.B.X-Side.A.X);
        Area:=Area+0.5*Height;
        Height:=Height/Hypot(Side.B.X-Side.A.X,Side.B.Z-Side.A.Z);
        Check((Height>0) and (Side.UpA=Side.UpB),'invalid slope at shoreline corner');
        if (Mask and Edge)<>0 then begin
          Check(Abs(Side.UpA+1.945)<0.0001,'wet edge lacks root clearance');
          Plane:=Side.UpA-Height;
        end else begin
          Inc(NGrass);
          Check(Abs(Side.UpA+2.335)<0.0001,'lost path profile alongside water');
          Plane:=Side.UpA-1.72*Height;
        end;
        Check(Abs(Plane-Side.UpC)<0.001,'wrong margin width at corner');
      end;
      Check(NGrass=Faces-NWet,'wrong edge type');
      Check(Abs(Area-6)<0.0001,'lost ground at a path beside water');
    end;
  finally Mesh.Free end;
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

procedure CheckLandingStrips(Reverse,Shifted:Boolean);
var C:TGroundCompositeMesh;Model:TTileModel;B:TPreparedRoadSurface;
  Offset:TVector3;Expected:array[0..11] of Integer;I,J:Integer;
  procedure Landing(A,D,NearY,FarY:Single;Code:Integer;X:Single;Stretch:Single=1);
  var N:Integer;
    procedure Point(U,V:Single);
    var Vertex:TMeshVertex;
    begin
      Vertex:=Default(TMeshVertex);
      Vertex.Position:=Offset+Vector3(X+(U-A)*Stretch,0,V);
      Vertex.Normal:=Vector3(0,1,0);Vertex.UV:=Vector2(U*0.1,V*0.1);
      Vertex.OsmId:=ROAD_LANDING_OWNER;C.AppendVertex(Vertex,GROUND_MAT_PAVEMENT);
    end;
  begin
    N:=C.VertexCount;Expected[N div 4]:=Code;
    Point(A,NearY);Point(A,FarY);Point(D,FarY);Point(D,NearY);
    if Reverse then begin
      C.AppendTriangle(N,N+1,N+3);C.AppendTriangle(N+1,N+2,N+3);
    end else begin
      C.AppendTriangle(N,N+1,N+2);C.AppendTriangle(N,N+2,N+3);
    end;
  end;
begin
  Offset:=TVector3.Zero;if Shifted then Offset:=Vector3(20480,0,-22784);
  C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;B:=nil;
  try
    C.ReserveForSlice(Length(Expected)*4,Length(Expected)*2);
    Landing(-1.65,1.65,0,1.65,0,0);
    Landing(-1.65,1.65,0.51,1.65,512,6);
    Landing(-0.72,1.65,0,1.65,3,12);
    Landing(-1.65,0.72,0,1.65,48,18);
    Landing(-0.14,0.18,0,1.65,15,24);
    Landing(-1.65,1.65,0.30,0.62,2048,30);
    Landing(-1.65,1.65,0,0.8,1792,36);
    Landing(-1.65,1.65,0,1.65,15,42,1.30);
    { Distinct UV charts with a common world edge. }
    Landing(-1.65,1.65,0,1.65,0,54);
    Landing(-0.72,1.65,0,1.65,3,57.30);
    Landing(-0.61,0.61,0.43,0.78,2048+256+3+48,63);
    Landing(-1.65,1.65,1.55,1.65,15,69);
    C.TrimArrays;
    B:=PrepareRoadSurface(C,Model,Offset,TVector3.Zero,1);
    Check(Length(B.Requests)=0,'landing requested a road page');
    for I:=0 to C.VertexCount-1 do begin
      J:=I div 4;
      Check(B.Coord[I*4+3]=-0.25,'landing lost marker');
      Check(B.Coord[I*4+2]=-Expected[J],'bad landing '+IntToStr(J)+
        ' code '+FloatToStr(-B.Coord[I*4+2])+' expected '+IntToStr(Expected[J]));
    end;
  finally B.Free;C.Free;Model.Free end;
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

procedure RiverApproachSigns;
var C:TGroundCompositeMesh;Q:TGroundSurfaceQuery;M:TMesh;V:TMeshVertex;
    A:TPlateGlyphAtlas;S:TRiverSignArray;Anchors:TPlateTileAnchorArray;
    N,AC,Test,Want:Integer;P:TVector3;
  procedure Rect(X0,X1,Z0,Z1,Y:Single;Mat:Integer);
  var I,Base:Integer;
  begin
    Base:=C.VertexCount;
    for I:=0 to 3 do begin
      V.Position:=Vector3(X0+(X1-X0)*(I mod 2),Y,Z0+(Z1-Z0)*(I div 2));
      C.AppendVertex(V,Mat)
    end;
    C.AppendTriangle(Base,Base+2,Base+1);C.AppendTriangle(Base+1,Base+2,Base+3)
  end;
begin
  V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
  A:=TPlateGlyphAtlas.Create;
  try
    for Test:=0 to 5 do begin
      C:=TGroundCompositeMesh.Create;M:=TMesh.Create('river');Q:=nil;
      try
        C.ReserveForSlice(20,10);
        Rect(-20,1,-4,4,10,GROUND_MAT_ROAD_MAJOR);
        case Test of
          0: Rect(-20,1,4,13,10.22,GROUND_MAT_GRASS);
          1: Rect(-20,1,4,13,10,GROUND_MAT_WATER);
          2: Rect(-20,1,4,13,3,GROUND_MAT_PAVEMENT);
          3: Rect(-20,1,4,13,10,GROUND_MAT_ROAD_SECOND);
          4: begin
            Rect(-4,1,4,13,10,GROUND_MAT_ROAD_RAILWAY);
            Rect(-20,-4,4,13,10.22,GROUND_MAT_PAVEMENT)
          end;
          5: Rect(-20,1,-13,-4,10.22,GROUND_MAT_GRASS)
        end;
        C.TrimArrays;Q:=TGroundSurfaceQuery.Create(C);
        SetLength(S,1);S[0].Name:='Some creek';S[0].Prio:=8;S[0].Adx:=1;
        S[0].Ay:=10;S[0].WayId:=609;S[0].Num:=-1;S[0].LeftHand:=Test=5;
        N:=0;AC:=0;TPlateBuilder.AppendRiverSigns(M,S,A,Anchors,AC,N,nil,Q);
        Want:=Ord(Test in [0,4,5]);
        Check((N=Want) and (AC=Want),'unexpected river sign on fixture '+IntToStr(Test));
        if Want>0 then begin
          P:=M.VertexAt[M.VertexCount-4].Position;
          Check((Abs(P.Y-10.20)<0.005) and (Abs(P.Z)>4.4),'base not on graded shoulder');
          Check((P.Z<0)=(Test=5),'river sign on wrong side');
          if Test=4 then Check(P.X< -4,'support on tram line')
        end
      finally Q.Free;C.Free;M.Free end
    end
  finally A.Free end
end;

procedure SignalHeads;
var Arm:TSignalArm;Front,Metal:TMesh;I,J,T:Integer;D:TVector3;
  Cells:TVector4;V:TMeshVertex;U0,U1,Side:Single;
  procedure Winding(M:TMesh);
  var K:Integer;U,W,X:TMeshVertex;L:TVector3;
  begin
    for K:=0 to M.TriangleCount-1 do begin
      U:=M.VertexAt[M.IndexAt[3*K]];W:=M.VertexAt[M.IndexAt[3*K+1]];
      X:=M.VertexAt[M.IndexAt[3*K+2]];
      L:=VecCross(W.Position-U.Position,X.Position-U.Position);
      Check(VecDot(L,U.Normal)>0,'inverted or collapsed mast triangle')
    end
  end;
begin
  Cells:=Vector4(0.01,0.22,0.41,0.62);
  for I:=0 to 11 do for J:=0 to 1 do begin
    Side:=8.4*(1-2*J);
    D:=Vector3(Cos(I*Pi/6),0,Sin(I*Pi/6));
    Arm:=PlanSignalArm(D.X,D.Z,Side,1,15,TRAFFIC_MOTOR);
    Check(Abs(Arm.Reach.Length-6.6)<0.001,'span past curb');
    Check(Abs(VecDot(D,Arm.Reach))<0.001,'mast arm does not cross the lane');
    Check(VecDot(Vector3(-D.Z,0,D.X)*Side,Arm.Reach)<0,'mast arm faces verge');
    Front:=TMesh.Create('heads');Metal:=TMesh.Create('support');
    try
      Front.CurrentOsmId:=43210987654;
      AppendSignalArm(Metal,Front,TVector3.Zero,Arm,Cells);
      Check((Front.VertexCount=8) and (Front.TriangleCount=4) and
        (Metal.VertexCount>24),'approach head size');
      if Abs(D.X)>Abs(D.Z) then begin U0:=Cells.X;U1:=Cells.Y end
      else begin U0:=Cells.Z;U1:=Cells.W end;
      for T:=0 to 7 do begin
        V:=Front.VertexAt[T];
        Check(V.OsmId=43210987654,'overhead phase has lost the controller');
        Check(Abs(VecDot(V.Normal,D))>0.999,'signal not facing traffic');
        Check(V.Position.Y>5.5,'head clips vehicle clearance');
        Check((V.UV.Y=1)=(V.Position.Y<6.15),'upside down signal');
        Check(((T mod 4 in [0,3]) and (V.UV.X=U0)) or
          ((T mod 4 in [1,2]) and (V.UV.X=U1)),'wrong phase for approach')
      end;
      Winding(Front);Winding(Metal)
    finally Metal.Free;Front.Free end
  end;
  Check(PlanSignalArm(1,0,4.7,1,8,0).Reach.LengthSqr=0,'narrow street');
  Check(PlanSignalArm(1,0,8.5,1,15,TRAFFIC_TUNNEL).Reach.LengthSqr=0,'tunnel');
  Check(PlanSignalArm(1,0,8.5,1,15,TRAFFIC_BRIDGE).Reach.LengthSqr=0,'bridge');
  Check(PlanSignalArm(1,0,8.5,1,15,TRAFFIC_ROUNDABOUT).Reach.LengthSqr=0,'roundabout');
end;

procedure RoadsideSigns;
var Model:TTileModel;Seg:TTileRoadSeg;C:TGroundCompositeMesh;V:TMeshVertex;
  Ground:TGpuGroundTile;Geo:TIndexedFaceSetNode;Atlas:TPlateGlyphAtlas;
  Signs:TRiverSignArray;Anchors:TPlateTileAnchorArray;Mesh:TMesh;
  I,N,Made,AC,Changed,Base,Panel:Integer;P,Q:TVector3;Node:Int64;Arm:TSignalArm;
begin
  Model:=TTileModel.Create;C:=TGroundCompositeMesh.Create;
  Ground:=TGpuGroundTile.Create;Geo:=nil;Atlas:=TPlateGlyphAtlas.Create;
  try
    Seg:=Default(TTileRoadSeg);Seg.Width:=14.5;Seg.X1:=25;Seg.WayId:=42;
    Seg.Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_SIGNAL_A;
    Seg.Traffic.NodeA:=235;Seg.Traffic.NodeB:=234;Model.AddRoadSeg(Seg);
    C.ReserveForSlice(4,2);
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
    for I:=0 to 3 do begin
      V.Position:=Vector3(-25+50*(I mod 2),0.36,-25+50*(I div 2));
      C.AppendVertex(V,GROUND_MAT_GRASS);
    end;
    C.AppendTriangle(0,2,1);C.AppendTriangle(1,2,3);C.TrimArrays;
    Geo:=BuildCompositeIFS(C,'texCoord','normal',True);Ground.Add(Geo,2);
    SignalHeads;
    P:=SignalPoleBase(Model,Ground,TVector3.Zero,1,nil,False,@Node,@Arm);
    Check((Node=235) and (Abs(P.Z+Arm.Reach.Z)<2.0) and
      (Abs(Arm.Reach.X)<0.001),'signal not over the controlled lane');
    Check((Abs(P.Z)>7.5) and (Abs(P.Y-0.348)<0.01),'signal on road or floating');
    P:=Vector3(0,0,1);
    Check((SignalPoleBase(Model,Ground,P,1,nil,False,@Node,@Arm)-P).LengthSqr<1e-8,'mapped signal unexpectedly moved');
    Check(Arm.Reach.LengthSqr=0,'previous head reused on another signal');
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
    Seg.Traffic.NodeA:=235;Seg.Traffic.NodeB:=236;
    Seg.X0:=0;Seg.X1:=0;Seg.Z1:=23;Seg.Width:=11;
    Model.AddRoadSeg(Seg);
    Seg.Z1:=-23;Seg.Traffic.NodeB:=237;Model.AddRoadSeg(Seg);
    Seg.Z1:=0;Seg.X1:=-25;Seg.Width:=14.5;Seg.Traffic.NodeB:=238;Model.AddRoadSeg(Seg);
    P:=SignalPoleBase(Model,Ground,TVector3.Zero,1,nil,False,@Node);
    Check((Abs(P.Z)>7.49) and (Abs(P.X)>5.74),'signal still inside transverse carriageway');
    Check((Node=235) and (Abs(P.Y-0.348)<0.01),'signal detached from controller or ground');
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
      ClipGrassAtStructures(Source,Model,Rec,63,13,1);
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

procedure GrassAtCovers;
var Model:TTileModel;Rec:TTileMeshRec;Source:TPreparedGrassSource;
    I,J:Integer;Area,Removed:Single;V:TMeshVertex;P:TVector3;Pads:TEntryPads;
begin
  Model:=TTileModel.Create;Rec:=Default(TTileMeshRec);Rec.Mesh:=TMesh.Create('lawn');
  try
    V:=Default(TMeshVertex);SetLength(Rec.MatIds,3);
    for I:=0 to 2 do begin
      V.Position:=Vector3(8*(I mod 2),0,8*(I div 2));
      Rec.Mesh.AddVertex(V);Rec.MatIds[I]:=GROUND_MAT_GRASS;
    end;
    Rec.Mesh.AddTriangle(0,2,1);
    SetLength(Model.Manholes,1);
    with Model.Manholes[0] do begin
      Normal:=Vector3(0,1,0);Kind:=8;Rotation:=0.37;
    end;
    Source:=Default(TPreparedGrassSource);
    Pads:=nil;
    for J:=0 to 4 do begin
      if J>=3 then begin
        SetLength(Pads,1);
        Pads[0].Origin:=Vector3(1,0.07+(J-3)*2.5,1);
        Pads[0].Across:=Vector3(1.40,0,0);Pads[0].Along:=Vector3(0,0.15,1.20);
      end;
      Model.Manholes[0].Position:=Vector3(2,0.008+J*3,2);
      if J=2 then Model.Manholes[0].Kind:=-1;
      SetLength(Source.Triangles,1);
      with Source.Triangles[0] do begin
        A:=Vector3(63,0,13);B:=Vector3(71.8,0,13);C:=Vector3(63,0,21);
        UpA:=-2;UpB:=-10.8;UpC:=-2;Material:=GROUND_MAT_GRASS;
      end;
      ClipGrassAtStructures(Source,Model,Rec,63,13,1.1,Pads);
      Area:=0;
      for I:=0 to High(Source.Triangles) do with Source.Triangles[I] do begin
        Area:=Area+0.5*Abs(TVector3.CrossProduct(B-A,C-A).Y);
        P:=(A+B+C)*(1/3);
        if J=0 then Check(Sqr(P.X-65.2)+Sqr(P.Z-15)>0.25,'cover retained a grass root');
        Check((Abs(UpA+A.X-61)<0.0001) and (Abs(UpB+B.X-61)<0.0001) and
              (Abs(UpC+C.X-61)<0.0001),'cover changed verge field');
      end;
      Removed:=35.2-Area;
      if J=0 then Check((Removed>1.8) and (Removed<2.8),'incorrect grass cutout at a tilted manhole surround')
      else if J=3 then Check(Abs(Removed-1.10*1.40*1.20)<0.001,'tilted steps misaligned with the grass')
      else Check(Abs(Removed)<0.001,'grass cut on a separate level');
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
  CheckLandingStrips(False,False);CheckLandingStrips(True,False);
  CheckLandingStrips(False,True);CheckLandingStrips(True,True);
  CheckRoadStreamTransfer;
  CheckMaterialJoin;
  CheckPathAtRoadEnd;CheckUrbanContinuity;GrassAtCovers;CheckDroppedSlope;CheckTrailPatch;CheckDirtJunctionBorders;CheckPaverCorners;CheckEarthenFootway;CheckTrailFork;CheckShoreJunction;CheckObliqueGrass;CheckClippedGrass;
  Railing;Covers;RoadsideSigns;RiverApproachSigns;UnderBridge;
  WriteLn('PASS RoadEdgeRealismTests checks=',Checks);
end.

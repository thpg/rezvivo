unit Osm3dRoadCurbs;

{$mode objfpc}{$H+}{$Q-}{$R-}

interface

uses CastleVectors, Osm3dGroundComposite, Osm3dTileX3D;

const
  ROAD_CURB_OWNER = Low(Int64)+73;
  ROAD_BUMP_OWNER = Low(Int64)+74;
  ROAD_LANDING_OWNER = Low(Int64)+75;
  ROAD_CURB_WIDTH = 0.26;
  ROAD_CURB_HEIGHT = 0.15;
  ROAD_CURB_ROWS = 6;
  { From roadway to verge. The front has a slight batter and two facets
    on its worn shoulder. The rear returns to the ground. The texture follows
    the developed length of this profile, including on sloping streets. }
  ROAD_CURB_OFFSETS: array[0..ROAD_CURB_ROWS-1] of Single = (0,0.012,0.029,0.041,0.242,0.26);
  ROAD_CURB_LIFTS: array[0..ROAD_CURB_ROWS-1] of Single = (0,0.8,0.96,1,0.975,0);
  ROAD_CURB_DROP_RUN = 0.72;
  ROAD_CURB_MIN_LINK = 0.012;

type
  TCurbMesh = record
    Positions: array of TVector3; { tile-relative XZ, one copy per vertex }
    Indices: array of Cardinal;  { three indices per baked triangle }
    EntryPads: TEntryPads; { with the grass job only, no additional wheel contacts }
    Verges: TTileVerges; { the grass worker consumes these before releasing the tile }
  end;

var
  CurbContactsEnabled: Boolean = True; { diagnostic A/B switch only }

{ Append raised curbs to the existing composite on the tile preparation worker.
  Export the same vertices for the common ground-height index.
  Only a shared road/non-road edge qualifies: neither intersections nor
  artificial tile cuts can generate a curb. Returns curb segment count. }
function AppendUrbanRoadCurbs(Comp:TGroundCompositeMesh; Model:TTileModel;
  const TileOrigin:TVector3; EastScale:Single; var CurbVertices:TCurbMesh; PhaseOriginX:Double=0; PhaseOriginZ:Double=0):Integer;

implementation

uses Math, Generics.Collections, Osm3dGeomMesh, Osm3dCurbSimplify,
  Osm3dRoadSurface, Osm3dGeomRoads;

const
  { Road triangles are finely tessellated by terrain carving. A 64 m cell
    feeds thousands of unrelated triangles to every short curb edge. This
    broad phase only filters candidates; exact clipping below is unchanged. }
  ROAD_QUERY_CELL = 8.0;
  BUILDING_QUERY_CELL = 128.0;

type
  TEdge = record A,B,C,Mat,Roads:Integer; Neighbour,MappedNeighbour,Sidewalk,Urban:Boolean end;
  TCurbEdge = record
    A,B,C,Mat,Side:Integer;
    StartInset,EndInset:TVector3;
    NewChain,Unmapped,Sidewalk:Boolean;
    FromStart,ToEnd,DropRun:Single; { distances from the two openings, capped at this chain's ramp length }
  end;
  TClippedFoot = record Cut,Original:Integer end;
  TEdges = specialize TDictionary<QWord,TEdge>;
  TLink = record Count,First,Second:Integer end;
  TLinks = specialize TDictionary<Integer,TLink>;
  TRoadIds = specialize TList<Integer>;
  TCurbBlocker = record
    X0,Z0,X1,Z1:Single;
    Tri,Seen:Integer;
  end;
  TRoadGrid = specialize TObjectDictionary<Int64,TRoadIds>;

function AppendUrbanRoadCurbs(Comp:TGroundCompositeMesh; Model:TTileModel;
  const TileOrigin:TVector3; EastScale:Single; var CurbVertices:TCurbMesh; PhaseOriginX,PhaseOriginZ:Double):Integer;
var Edges:TEdges; Key:QWord; Edge:TEdge; Curb:TCurbEdge; Pair:specialize TPair<QWord,TEdge>;
  Tri,I,A,B,C,PA,PB,Mat,J,NearCount,Ring,Row,Count,RingCount,FirstTri,FirstVertex,ExportBase,IndexBase:Integer;
  PreviousRing,SharedRings,SharedVertices,PoolIndex:Integer;
  P,Q,R,Inside,Normal,Local,StartInset,EndInset:TVector3;
  Len,Side,DX,DZ,Distance,Closest,S0,Fraction:Single;
  Phase,NextPhase:Double;
  V:TMeshVertex; Asphalt:specialize TDictionary<Int64,Boolean>;
  Eligible:Boolean; Seg:TTileRoadSeg;
  Boundary:array of TEdge;
  BoundaryCount,BoundaryIndex:Integer;
  Candidates: array of TCurbEdge;
  ClippedFeet: array of TClippedFoot;
  ClippedCount:Integer;
  Joins:specialize TDictionary<Integer,TVector3>;
  Degrees:specialize TDictionary<Integer,Integer>;
  StartOpen,EndOpen,CanShare,AllShared:Boolean;
  RingS:array[0..3] of Single;
  RingLift:array[0..3] of Single;
  Developed:array[0..ROAD_CURB_ROWS-1] of Single;
  DropStart,DropEnd:Single;
  RingIndex:array[0..3,0..ROAD_CURB_ROWS-1] of Integer;
  PreviousIndex:array[0..ROAD_CURB_ROWS-1] of Integer;
  RoadGrid,BuildingGrid:TRoadGrid;
  Blockers:array of TCurbBlocker;
  OnRoad:array of Boolean;
  RoadStamp:Integer;
  procedure AddJoin(Vertex:Integer; const Inset:TVector3); forward;
  function GridKey(X,Z:Integer):Int64; inline;
  begin Result:=Int64((QWord(LongWord(X)) shl 32) or LongWord(Z)) end;
  procedure IndexBuildings;
  var N,X,Z:Integer; Items:TRoadIds; Key:Int64;
  begin
    { UrbanAt needs only boxes within 120 m of the query, not every
      building in the tile for every short road-boundary edge. }
    for N:=0 to High(Model.BuildingObstacles) do
      with Model.BuildingObstacles[N] do
        for Z:=Floor((MinZ-120)/BUILDING_QUERY_CELL) to Floor((MaxZ+120)/BUILDING_QUERY_CELL) do
          for X:=Floor((MinX*EastScale-120)/BUILDING_QUERY_CELL) to Floor((MaxX*EastScale+120)/BUILDING_QUERY_CELL) do begin
            Key:=GridKey(X,Z);
            if not BuildingGrid.TryGetValue(Key,Items) then begin
              Items:=TRoadIds.Create;BuildingGrid.Add(Key,Items);
            end;
            Items.Add(N);
          end;
  end;
  procedure IndexRoads;
  var S,X,Z,K,Mat,N:Integer; A,B,C:TVector3; Items:TRoadIds; Key:Int64;
  begin
    { Use the rendered road polygons, including junction widening and asphalt
      areas. Centerline rectangles cannot describe the actual junction outline. }
    N:=0;
    for S:=0 to Comp.TriangleCount-1 do begin
      K:=Comp.Indices[S*3];Mat:=Comp.MatIdOf(K);
      if not ((Mat=GROUND_MAT_ASPHALT) or (Mat in [24..27,GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_RAILWAY]) or
        ((Mat=GROUND_MAT_PAVEMENT) and (Comp.OsmIdOf(K)=ROAD_LANDING_OWNER))) then Continue;
      A:=Comp.PositionOf(K);B:=Comp.PositionOf(Comp.Indices[S*3+1]);C:=Comp.PositionOf(Comp.Indices[S*3+2]);
      if N=Length(Blockers) then SetLength(Blockers,Max(4096,2*N));
      with Blockers[N] do begin
        X0:=Min(A.X,Min(B.X,C.X)); X1:=Max(A.X,Max(B.X,C.X));
        Z0:=Min(A.Z,Min(B.Z,C.Z)); Z1:=Max(A.Z,Max(B.Z,C.Z));
        Tri:=S;
      end;
      for Z:=Floor((Blockers[N].Z0-2*ROAD_CURB_WIDTH-0.02)/ROAD_QUERY_CELL) to
             Floor((Blockers[N].Z1+2*ROAD_CURB_WIDTH+0.02)/ROAD_QUERY_CELL) do
        for X:=Floor((Blockers[N].X0-2*ROAD_CURB_WIDTH-0.02)/ROAD_QUERY_CELL) to
               Floor((Blockers[N].X1+2*ROAD_CURB_WIDTH+0.02)/ROAD_QUERY_CELL) do begin
          Key:=GridKey(X,Z);
          if not RoadGrid.TryGetValue(Key,Items) then begin
            Items:=TRoadIds.Create;RoadGrid.Add(Key,Items);
          end;
          Items.Add(N);
        end;
      Inc(N);
    end;
  end;
  procedure AddOpenEdge;
  var Cuts:array of TVector2; CutN,X,Z,S,N,K,Bi:Integer;
      MinX,MinZ,MaxX,MaxZ:Single; Items:TRoadIds;
    A0,A1,A2,D,StartP,Probe,Nrm:TVector3; Area,SignArea,T0,T1,At,Left,Right,SurfaceY,Clearance:Single;
    Swap:TVector2;
    function CrossesFootway(Tri:Integer):Boolean;
    var U,U1,U2,GX,GZ,Denom:Single;
    begin
      { A small grass tip left by triangulation can hide half the footway
        from the shared-edge test. Form the transverse direction from the
        gradient of the lateral UV. Along a parallel pavement the stone
        belongs on the boundary and must not be clipped. }
      Result:=False;
      U:=Comp.UVOf(Comp.Indices[Tri*3]).X;
      U1:=Comp.UVOf(Comp.Indices[Tri*3+1]).X;
      U2:=Comp.UVOf(Comp.Indices[Tri*3+2]).X;
      if (U< -8) or (U1< -8) or (U2< -8) then Exit;
      GX:=(U1-U)*(A2.Z-A0.Z)-(U2-U)*(A1.Z-A0.Z);
      GZ:=(U2-U)*(A1.X-A0.X)-(U1-U)*(A2.X-A0.X);
      Denom:=(Sqr(GX)+Sqr(GZ))*Sqr(Len);
      Result:=(Denom>1e-14) and (Sqr(DX*GX+DZ*GZ)>0.42*Denom);
    end;
    function Clip(Value,Delta,Lo,Hi:Single):Boolean;
    var L,R,T:Single;
    begin
      if Abs(Delta)<1e-7 then Exit((Value>=Lo)and(Value<=Hi));
      L:=(Lo-Value)/Delta;R:=(Hi-Value)/Delta;
      if L>R then begin T:=L;L:=R;R:=T end;
      T0:=Max(T0,L);T1:=Min(T1,R);Result:=T1>T0;
    end;
    function VertexAt(T:Single):Integer;
    var V:TMeshVertex;
    begin
      if T<0.00001 then Exit(Edge.A);
      if T>0.99999 then Exit(Edge.B);
      V:=Default(TMeshVertex);V.Position:=P+(Q-P)*T;
      V.Normal:=(Comp.NormalOf(Edge.A)*(1-T)+Comp.NormalOf(Edge.B)*T).Normalize;
      V.UV:=Comp.UVOf(Edge.A)*(1-T)+Comp.UVOf(Edge.B)*T;
      V.OsmId:=Comp.OsmIdOf(Edge.A);Result:=Comp.AppendVertex(V,Edge.Mat);
    end;
    procedure RememberFoot(Original,Trimmed:Integer; Gap:Single);
    begin
      { Clipping at an entrance can move a tip a few centimetres off the
        lawn's original vertex. Keep its grass clearance if the gap fits
        under the front bevel. Never extend the mesh across the opening. }
      if (Original=Trimmed) or (Gap>ROAD_CURB_OFFSETS[3]) then Exit;
      if ClippedCount=Length(ClippedFeet) then
        SetLength(ClippedFeet,Max(16,ClippedCount*2));
      ClippedFeet[ClippedCount].Cut:=Comp.Verts[Trimmed].PoolIdx;
      ClippedFeet[ClippedCount].Original:=Comp.Verts[Original].PoolIdx;
      Inc(ClippedCount);
    end;
    procedure Keep(L,R:Single);
    begin
      { Short original links carry the curvature around an entrance.
        Tiny fragments created by clipping still have to clear the crossing. }
      if (R-L)*Len<ROAD_CURB_MIN_LINK then Exit;
      if ((L>0) or (R<1)) and ((R-L)*Len<0.10) then Exit;
      Curb:=Default(TCurbEdge);Curb.A:=VertexAt(L);Curb.B:=VertexAt(R);
      Curb.C:=Edge.C;Curb.Mat:=Edge.Mat;Curb.Unmapped:=not Edge.MappedNeighbour;
      Curb.Sidewalk:=Edge.Sidewalk;
      if L>0 then RememberFoot(Edge.A,Curb.A,L*Len);
      if R<1 then RememberFoot(Edge.B,Curb.B,(1-R)*Len);
      AddJoin(Curb.A,Inside);AddJoin(Curb.B,Inside);
      if Count=Length(Candidates) then SetLength(Candidates,Max(16,Count*2));
      Candidates[Count]:=Curb;Inc(Count);
    end;
  begin
    Inc(RoadStamp);CutN:=0;
    Clearance:=ROAD_CURB_WIDTH+0.02;
    { An unmapped terrain remnant between two road polygons needs room for
      both curbs. Otherwise their faces overlap across a triangulation sliver.
      Explicitly mapped islands keep the ordinary single-curb test. }
    if not Edge.MappedNeighbour then Clearance:=2*ROAD_CURB_WIDTH+0.02;
    { Reject cells' unrelated triangles before chasing composite, pool and
      UV indices. Both centre lines lie within this clearance envelope. }
    MinX:=Min(P.X,Q.X)-Clearance-0.002; MaxX:=Max(P.X,Q.X)+Clearance+0.002;
    MinZ:=Min(P.Z,Q.Z)-Clearance-0.002; MaxZ:=Max(P.Z,Q.Z)+Clearance+0.002;
    for Z:=Floor(Min(P.Z,Q.Z)/ROAD_QUERY_CELL) to Floor(Max(P.Z,Q.Z)/ROAD_QUERY_CELL) do
      for X:=Floor(Min(P.X,Q.X)/ROAD_QUERY_CELL) to Floor(Max(P.X,Q.X)/ROAD_QUERY_CELL) do
        if RoadGrid.TryGetValue(GridKey(X,Z),Items) then for Bi in Items do begin
          with Blockers[Bi] do begin
            if (X1<MinX) or (X0>MaxX) or (Z1<MinZ) or (Z0>MaxZ) or (Seen=RoadStamp) then Continue;
            Seen:=RoadStamp;
            S:=Tri;
          end;
          A0:=Comp.PositionOf(Comp.Indices[S*3]);
          A1:=Comp.PositionOf(Comp.Indices[S*3+1]);
          A2:=Comp.PositionOf(Comp.Indices[S*3+2]);
          Area:=(A1.X-A0.X)*(A2.Z-A0.Z)-(A1.Z-A0.Z)*(A2.X-A0.X);
          if Abs(Area)<0.00001 then Continue;
          SignArea:=1;if Area<0 then SignArea:=-1;
          { The whole curb must fit on the non-road side. Testing only its
            centre leaves raised blocks spanning thin grass slivers in joints. }
          if Comp.MatIdOf(Comp.Indices[S*3])=GROUND_MAT_ROAD_FOOTWAY then begin
            if not CrossesFootway(S) then Continue;
            StartP:=P+Inside*ROAD_CURB_WIDTH;
          end else StartP:=P+Inside*Clearance;
          D:=Q-P;T0:=0;T1:=1;
          if not Clip(SignArea*((A1.X-A0.X)*(StartP.Z-A0.Z)-(A1.Z-A0.Z)*(StartP.X-A0.X)),
            SignArea*((A1.X-A0.X)*D.Z-(A1.Z-A0.Z)*D.X),0,1e20) then Continue;
          if not Clip(SignArea*((A2.X-A1.X)*(StartP.Z-A1.Z)-(A2.Z-A1.Z)*(StartP.X-A1.X)),
            SignArea*((A2.X-A1.X)*D.Z-(A2.Z-A1.Z)*D.X),0,1e20) then Continue;
          if not Clip(SignArea*((A0.X-A2.X)*(StartP.Z-A2.Z)-(A0.Z-A2.Z)*(StartP.X-A2.X)),
            SignArea*((A0.X-A2.X)*D.Z-(A0.Z-A2.Z)*D.X),0,1e20) then Continue;
          Probe:=StartP+D*((T0+T1)*0.5);
          Nrm:=TVector3.CrossProduct(A1-A0,A2-A0);
          SurfaceY:=A0.Y-(Nrm.X*(Probe.X-A0.X)+Nrm.Z*(Probe.Z-A0.Z))/Nrm.Y;
          { Decks at another elevation cannot cut an opening in this curb. }
          if Abs(SurfaceY-Probe.Y)>0.35 then Continue;
          if CutN=Length(Cuts) then SetLength(Cuts,Max(8,CutN*2));
          Cuts[CutN]:=Vector2(T0,T1);Inc(CutN);
        end;
    for N:=1 to CutN-1 do begin
      Swap:=Cuts[N];K:=N;
      while (K>0)and(Cuts[K-1].X>Swap.X) do begin Cuts[K]:=Cuts[K-1];Dec(K) end;
      Cuts[K]:=Swap;
    end;
    At:=0;
    for N:=0 to CutN-1 do begin
      Left:=Cuts[N].X;Right:=Cuts[N].Y;
      if Left>At then Keep(At,Left);
      At:=Max(At,Right);
    end;
    if At<1 then Keep(At,1);
  end;
  procedure AddJoin(Vertex:Integer; const Inset:TVector3);
  var Id,D:Integer; N:TVector3;
  begin
    Id:=Comp.Verts[Vertex].PoolIdx;
    if Degrees.TryGetValue(Id,D) then
    begin N:=Joins[Id]+Inset; Inc(D) end
    else begin N:=Inset; D:=1 end;
    Joins.AddOrSetValue(Id,N); Degrees.AddOrSetValue(Id,D);
  end;
  function JoinInset(Vertex:Integer; const Inset:TVector3):TVector3;
  var Id:Integer; N:TVector3; DotN:Single;
  begin
    Result:=Inset; Id:=Comp.Verts[Vertex].PoolIdx;
    if Degrees[Id]<>2 then Exit;
    N:=Joins[Id]; N.Y:=0;
    if N.LengthSqr<0.1 then Exit;
    N:=N.Normalize; DotN:=N.X*Inset.X+N.Z*Inset.Z;
    if DotN>0.5 then Result:=N/DotN; // bounded miter, at most twice width
  end;
  function EdgeKey(VA,VB:Integer):QWord;
  begin
    PA:=Comp.Verts[VA].PoolIdx; PB:=Comp.Verts[VB].PoolIdx;
    Result:=(QWord(Min(PA,PB)) shl 32) or LongWord(Max(PA,PB));
  end;
  function UrbanAt(const Pos:TVector3):Boolean;
  var N:Integer; Items:TRoadIds;
  begin
    NearCount:=0; Closest:=1e20;
    if not BuildingGrid.TryGetValue(GridKey(
      Floor((Pos.X-TileOrigin.X)/BUILDING_QUERY_CELL),
      Floor((Pos.Z-TileOrigin.Z)/BUILDING_QUERY_CELL)),Items) then Exit(False);
    Local:=Pos-TileOrigin; Local.X:=Local.X/EastScale;
    for N in Items do
      with Model.BuildingObstacles[N] do
      begin
        DX:=Max(0.0,Max(MinX-Local.X,Local.X-MaxX))*EastScale;
        DZ:=Max(0.0,Max(MinZ-Local.Z,Local.Z-MaxZ));
        Distance:=DX*DX+DZ*DZ;
        Closest:=Min(Closest,Distance);
        if Distance<120*120 then Inc(NearCount);
        if (NearCount>=3) and (Closest<70*70) then Exit(True);
      end;
    Result:=False;
  end;

  procedure AddLink(Links:TLinks;Vertex,EdgeIndex:Integer);
  var Id:Integer; L:TLink;
  begin
    Id:=Comp.Verts[Vertex].PoolIdx;
    if not Links.TryGetValue(Id,L) then L:=Default(TLink);
    if L.Count=0 then L.First:=EdgeIndex else if L.Count=1 then L.Second:=EdgeIndex;
    Inc(L.Count);Links.AddOrSetValue(Id,L);
  end;

  procedure CollectUrbanBoundary;
  { A road can briefly leave the building search radius between two
    blocks. Bridge only a short, nearly straight run of existing asphalt
    edges between urban neighbours. Do this before clipping driveways
    and computing the drop ramps. Never create an edge across a gap. }
  const MaxSpan=44.0;
  var Links:TLinks;Visited:array of Boolean; Run:array of Integer;
      N,K,RunN,Missing:Integer; Axis,FirstPos,LastPos:TVector3; Total:Double;
      FirstUrban,LastUrban:Boolean;
    procedure IncludeEdge(Index:Integer);
    begin
      Visited[Index]:=True;
      Run[RunN]:=Index;Inc(RunN);
    end;
    function FindEnd(Index,Vertex:Integer;Heading:TVector3;out EndPos:TVector3):Boolean;
    var L:TLink; Other,Id:Integer; Dir:TVector3; LengthXZ:Single;
    begin
      Result:=False;
      repeat
        Id:=Comp.Verts[Vertex].PoolIdx;
        if not Links.TryGetValue(Id,L) or (L.Count<>2) then Exit;
        if L.First=Index then Index:=L.Second else Index:=L.First;
        if Visited[Index] then Exit;
        with Boundary[Index] do
          if Comp.Verts[A].PoolIdx=Id then Other:=B else Other:=A;
        Dir:=Comp.PositionOf(Other)-Comp.PositionOf(Vertex);
        LengthXZ:=Hypot(Dir.X,Dir.Z);
        if LengthXZ<ROAD_CURB_MIN_LINK then Exit;
        if Dir.X*Heading.X+Dir.Z*Heading.Z<0.866*LengthXZ then Exit;
        if Boundary[Index].Urban then begin
          EndPos:=Comp.PositionOf(Vertex);Exit(True)
        end;
        Heading:=Dir/LengthXZ;
        IncludeEdge(Index);
        Total:=Total+LengthXZ;
        Vertex:=Other;
      until False;
    end;
  begin
    BoundaryCount:=0;Missing:=0;
    SetLength(Boundary,Min(1024,Edges.Count));
    for Pair in Edges do begin
      Edge:=Pair.Value;
      if (Edge.Roads<>1) or not Edge.Neighbour then Continue;
      P:=Comp.PositionOf(Edge.A);Q:=Comp.PositionOf(Edge.B);
      Edge.Urban:=UrbanAt((P+Q)*0.5);
      if not Edge.Urban then begin
        { Keep the density requirement, even on a short run. }
        if (NearCount<3) or (Closest>Sqr(70+0.5*MaxSpan)) then Continue;
        Inc(Missing);
      end;
      if BoundaryCount=Length(Boundary) then SetLength(Boundary,2*BoundaryCount);
      Boundary[BoundaryCount]:=Edge;Inc(BoundaryCount);
    end;
    if (Missing=0) or (Missing=BoundaryCount) then Exit;
    Links:=TLinks.Create;
    try
      SetLength(Visited,BoundaryCount);SetLength(Run,Missing);
      for K:=0 to BoundaryCount-1 do begin
        AddLink(Links,Boundary[K].A,K);
        AddLink(Links,Boundary[K].B,K);
      end;
      for K:=0 to BoundaryCount-1 do if not (Boundary[K].Urban or Visited[K]) then begin
        Axis:=Comp.PositionOf(Boundary[K].B)-Comp.PositionOf(Boundary[K].A);
        Total:=Hypot(Axis.X,Axis.Z);
        if Total<ROAD_CURB_MIN_LINK then Continue;
        Axis:=Axis/Total;
        RunN:=0;IncludeEdge(K);
        FirstUrban:=FindEnd(K,Boundary[K].A,-Axis,FirstPos);
        LastUrban:=FindEnd(K,Boundary[K].B,Axis,LastPos);
        if FirstUrban and LastUrban and (Total<=MaxSpan) and
           (Sqr(FirstPos.X-LastPos.X)+Sqr(FirstPos.Z-LastPos.Z)>=Sqr(0.975*Total)) then
          for N:=0 to RunN-1 do Boundary[Run[N]].Urban:=True;
      end;
    finally Links.Free end;
  end;

  function AlongSidewalk(V0,V1:Integer):Boolean;
  var U0,U1:TVector2;Delta:TVector3;Station,LengthSq:Single;
  begin
    { The carved footway can be less than half its original width. Use its
      physical station, not U=0/1 or width. Transverse paths, shared areas
      and short end cuts stay open for people. }
    U0:=Comp.UVOf(V0);U1:=Comp.UVOf(V1);
    if (U0.X < -8) or (U1.X < -8) then Exit(False);
    Delta:=Comp.PositionOf(V1)-Comp.PositionOf(V0);
    LengthSq:=Sqr(Delta.X)+Sqr(Delta.Z);
    Station:=Sqr((U1.Y-U0.Y)*ROAD_UV_SCALE_Y_FOOTWAY);
    Result:=(LengthSq>0.0001) and (Station>0.81*LengthSq) and (Station<1.32*LengthSq);
  end;

  procedure FitDroppedEnds;
  const
    { Sample inside the stone, clear of the bevel and any mitred back edge. }
    Reach=ROAD_CURB_WIDTH*0.62;
    GridN=256;
    InvCell=1.0/ROAD_QUERY_CELL;
    MaxDrop:Single=0.05;
  type
    TProbe=record
      P:TVector3;
      Edge,Next:Integer;
      Last:Boolean;
      Delta:Single;
    end;
  var Probes:array of TProbe;Head:array of Integer;
      N,K,T,V0,X,Z,X0,X1,Z0,Z1,Id,AX,BX,CX,AZ,BZ,CZ:Integer;
      A0,A1,A2,AB,AC:TVector3;Den,DX,DZ,U,V,D:Single;
    { A centred grid uses the same rounding for probes and triangle bounds. }
    function Bin(X,Z:Integer):Integer;inline;
    begin
      Result:=(X and (GridN-1))+GridN*(Z and (GridN-1));
    end;
    procedure AddTip(Index,Vertex:Integer;const Offset:TVector3;Last:Boolean);
    var H:Integer;P:TVector3;
    begin
      if N=0 then SetLength(Head,GridN*GridN);
      if N=Length(Probes) then SetLength(Probes,Max(64,2*N));
      P:=Comp.PositionOf(Vertex);
      P.X:=P.X+Offset.X*Reach;P.Z:=P.Z+Offset.Z*Reach;
      H:=Bin(Round(P.X*InvCell),Round(P.Z*InvCell));
      Probes[N].P:=P;Probes[N].Edge:=Index;Probes[N].Next:=Head[H];
      Probes[N].Last:=Last;Probes[N].Delta:=MaxDrop;
      Inc(N);Head[H]:=N;
    end;
  begin
    { Test the outer side of a lowered stone against actual ground.
      The road normal misses a sloping verge, and even a narrow sliver
      can separate the endpoint from the triangle underneath. Index only
      these few probes. The barycentric test rejects hash collisions. }
    N:=0;
    for K:=0 to Count-1 do with Candidates[K] do begin
      if DropRun>=ROAD_CURB_DROP_RUN then Continue;
      if FromStart=0 then AddTip(K,A,StartInset,False);
      if ToEnd=0 then AddTip(K,B,EndInset,True);
    end;
    if N=0 then Exit;
    for T:=0 to FirstTri-1 do begin
      V0:=Comp.Indices[T*3];
      if not (Comp.MatIdOf(V0) in [0..14,21,22,GROUND_MAT_ROAD_FOOTWAY]) then Continue;
      A0:=Comp.PositionOf(V0);
      A1:=Comp.PositionOf(Comp.Indices[T*3+1]);A2:=Comp.PositionOf(Comp.Indices[T*3+2]);
      AX:=Round(A0.X*InvCell);BX:=Round(A1.X*InvCell);CX:=Round(A2.X*InvCell);
      AZ:=Round(A0.Z*InvCell);BZ:=Round(A1.Z*InvCell);CZ:=Round(A2.Z*InvCell);
      if (AX=BX) and (AX=CX) and (AZ=BZ) and (AZ=CZ) and (Head[Bin(AX,AZ)]=0) then Continue;
      X0:=Min(AX,Min(BX,CX));X1:=Max(AX,Max(BX,CX));
      Z0:=Min(AZ,Min(BZ,CZ));Z1:=Max(AZ,Max(BZ,CZ));
      for Z:=Z0 to Min(Z1,Z0+GridN-1) do
        for X:=X0 to Min(X1,X0+GridN-1) do begin
          Id:=Head[Bin(X,Z)];
          if Id=0 then Continue;
          AB:=A1-A0;AC:=A2-A0;
          Den:=AB.X*AC.Z-AB.Z*AC.X;if Abs(Den)<0.000001 then Continue;
          while Id>0 do with Probes[Id-1] do begin
            Id:=Next;
            DX:=P.X-A0.X;DZ:=P.Z-A0.Z;
            U:=(DX*AC.Z-DZ*AC.X)/Den;
            if (U< -0.0001) or (U>1.0001) then Continue;
            V:=(DZ*AB.X-DX*AB.Z)/Den;
            if (V< -0.0001) or (U+V>1.0001) then Continue;
            D:=A0.Y+U*AB.Y+V*AC.Y-P.Y;
            if Abs(D)<Abs(Delta) then Delta:=D;
          end;
        end;
    end;
    for K:=0 to N-1 do with Probes[K] do if Abs(Delta)<MaxDrop then begin
      if Last then Candidates[Edge].EndInset.Y:=Delta/Reach
      else Candidates[Edge].StartInset.Y:=Delta/Reach;
    end;
  end;

  procedure MergeCandidates;
  var Links:TLinks; Used:array of Boolean;
    Merged:array of TCurbEdge; Path:TCurbPath; PathEdges:array of Integer;
    Keep:TCurbPathIndices;
    K,Pass,Start,Current,AtVertex,Next,PathN,OutN,N,EA,EB:Integer;
    E,LastE:TCurbEdge; Point:TCurbPathPoint;
    OpenA,OpenB,SidewalkOnly:Boolean;
    ChainRun:Single;
    {$IFDEF CURB_MERGE_TRACE}
    PathCount,ShortCount,ShortPaths:Integer;
    SpanLength,OriginalLength:Double;
    {$ENDIF}

    function Following(EdgeIndex,Vertex:Integer):Integer;
    var L:TLink; Id,S1,S2:Integer;
    begin
      Result:=-1;Id:=Comp.Verts[Vertex].PoolIdx;L:=Links[Id];
      if L.Count<>2 then Exit;
      if L.First=EdgeIndex then Result:=L.Second else Result:=L.First;
      { Surface material does not terminate the physical stone or its ramp.
        MergeCandidates keeps a vertex here for the two material bindings. }
      S1:=Candidates[EdgeIndex].Side;
      if Comp.Verts[Candidates[EdgeIndex].A].PoolIdx=Id then S1:=-S1;
      S2:=Candidates[Result].Side;
      if Comp.Verts[Candidates[Result].B].PoolIdx=Id then S2:=-S2;
      if S1<>S2 then Result:=-1;
    end;

    function Oriented(EdgeIndex,Vertex:Integer):TCurbEdge;
    var T:Integer; Offset:TVector3;
    begin
      Result:=Candidates[EdgeIndex];
      if Comp.Verts[Result.A].PoolIdx=Comp.Verts[Vertex].PoolIdx then Exit;
      T:=Result.A;Result.A:=Result.B;Result.B:=T;Result.Side:=-Result.Side;
      Offset:=Result.StartInset;Result.StartInset:=Result.EndInset;Result.EndInset:=Offset;
    end;

    procedure AppendPoint(Vertex:Integer; const Offset:TVector3);
    var D:TVector3;
    begin
      if PathN=Length(Path) then
      begin SetLength(Path,Max(32,PathN*2));SetLength(PathEdges,Length(Path)) end;
      Point.MaterialBreak:=False;
      Point.Vertex:=Vertex;Point.Position:=Comp.PositionOf(Vertex);
      Point.Outer:=Point.Position+Offset*ROAD_CURB_WIDTH;
      Point.OuterNext:=Point.Outer;
      Point.Station:=0;
      if PathN>0 then
      begin
        D:=Point.Position-Path[PathN-1].Position;
        Point.Station:=Path[PathN-1].Station+Sqrt(Double(D.X)*D.X+Double(D.Z)*D.Z);
      end;
      Path[PathN]:=Point;Inc(PathN);
    end;

  begin
    Links:=TLinks.Create;
    try
      SetLength(Used,Count);SetLength(Merged,Count);OutN:=0;
      {$IFDEF CURB_MERGE_TRACE}PathCount:=0;ShortCount:=0;ShortPaths:=0;OriginalLength:=0;{$ENDIF}
      for K:=0 to Count-1 do
      begin AddLink(Links,Candidates[K].A,K);AddLink(Links,Candidates[K].B,K) end;
      { Open/branched paths first; the second pass handles closed loops. }
      for Pass:=0 to 1 do
      for K:=0 to Count-1 do if not Used[K] then
      begin
        Start:=Candidates[K].A;
        if Pass=0 then
        begin
          if Following(K,Start)>=0 then
          begin
            Start:=Candidates[K].B;
            if Following(K,Start)>=0 then Continue;
          end;
        end;
        Current:=K;AtVertex:=Start;PathN:=0;SidewalkOnly:=True;
        repeat
          E:=Oriented(Current,AtVertex);
          SidewalkOnly:=SidewalkOnly and E.Sidewalk;
          if PathN=0 then AppendPoint(E.A,E.StartInset);
          if PathN>1 then
            Path[PathN-1].MaterialBreak:=Candidates[PathEdges[PathN-2]].Mat<>E.Mat;
          Path[PathN-1].OuterNext:=Path[PathN-1].Position+E.StartInset*ROAD_CURB_WIDTH;
          PathEdges[PathN-1]:=Current;Used[Current]:=True;
          AppendPoint(E.B,E.EndInset);
          Next:=Following(Current,E.B);AtVertex:=E.B;
          if (Next<0) or Used[Next] then Break;
          Current:=Next;
        until False;
        SetLength(Path,PathN);
        {$IFDEF CURB_MERGE_TRACE}
        Inc(PathCount);if Path[PathN-1].Station<CURB_BLOCK_LENGTH then Inc(ShortPaths);
        OriginalLength:=OriginalLength+Path[PathN-1].Station;
        {$ENDIF}
        OpenA:=Degrees[Comp.Verts[Path[0].Vertex].PoolIdx]=1;
        OpenB:=Degrees[Comp.Verts[Path[PathN-1].Vertex].PoolIdx]=1;
        { Reject a whole isolated strip at a footway crossing if it cannot
          even fit one drop. Individual short links in a longer chain,
          mapped land islands and closed loops retain their curb profile. }
        if SidewalkOnly and OpenA and OpenB and (Path[PathN-1].Station<ROAD_CURB_DROP_RUN) then Continue;
        { Two full downhill ends meeting at a sharp summit make a small
          traffic island look like a ramp. Leave room for one flat stone.
          Shorten both ramps at the same grade, down to a low lip on a
          dropped crossing. Use the whole chain before simplifying its links. }
        ChainRun:=ROAD_CURB_DROP_RUN;
        if OpenA and OpenB then
          ChainRun:=EnsureRange(0.5*(Path[PathN-1].Station-CURB_BLOCK_LENGTH),
            Min(0.10*ROAD_CURB_DROP_RUN,0.25*Path[PathN-1].Station),ROAD_CURB_DROP_RUN);
        { The verge and grass use all source points of retained chains,
          including links removed by simplification. }
        for N:=0 to PathN-1 do Comp.CurbFoot[Comp.Verts[Path[N].Vertex].PoolIdx]:=True;
        Keep:=SimplifyCurbPath(Path);
        for N:=0 to High(Keep)-1 do
        begin
          EA:=Keep[N];EB:=Keep[N+1];
          E:=Oriented(PathEdges[EA],Path[EA].Vertex);
          LastE:=Oriented(PathEdges[EB-1],Path[EB-1].Vertex);
          E.B:=LastE.B;E.EndInset:=LastE.EndInset;
          E.NewChain:=N=0;
          E.DropRun:=ChainRun;E.FromStart:=ChainRun;E.ToEnd:=ChainRun;
          if OpenA then E.FromStart:=Min(ChainRun,Path[EA].Station);
          if OpenB then E.ToEnd:=Min(ChainRun,Path[PathN-1].Station-Path[EB].Station);
          {$IFDEF CURB_MERGE_TRACE}
          SpanLength:=Path[EB].Station-Path[EA].Station;
          if SpanLength<CURB_BLOCK_LENGTH then Inc(ShortCount);
          {$ENDIF}
          Merged[OutN]:=E;Inc(OutN);
        end;
      end;
      {$IFDEF CURB_MERGE_TRACE}
      WriteLn('curb_merge paths=',PathCount,' short_paths=',ShortPaths,' length=',OriginalLength:0:1,
        ' source=',Count,' merged=',OutN,' short_spans=',ShortCount);
      {$ENDIF}
      SetLength(Merged,OutN);Candidates:=Merged;Count:=OutN;
    finally Links.Free end;
  end;
begin
  Result:=0;
  if (Comp=nil) or (Model=nil) or (Length(Model.BuildingObstacles)<3) then Exit;
  FirstTri:=Comp.TriangleCount;ClippedCount:=0;
  FirstVertex:=Comp.VertexCount;
  Edges:=TEdges.Create;
  Asphalt:=specialize TDictionary<Int64,Boolean>.Create;
  Joins:=specialize TDictionary<Integer,TVector3>.Create;
  Degrees:=specialize TDictionary<Integer,Integer>.Create;
  RoadGrid:=TRoadGrid.Create([doOwnsValues]);RoadStamp:=0;
  BuildingGrid:=TRoadGrid.Create([doOwnsValues]);
  try
    IndexRoads;IndexBuildings;
    for I:=0 to Model.RoadSegCount-1 do
    begin
      Seg:=Model.RoadSegs[I];
      Eligible:=(Seg.Surface.Asphalt in [ROAD_SURFACE_UNKNOWN, ROAD_SURFACE_ASPHALT])
        and not Seg.IsBridge;
      Asphalt.AddOrSetValue(Seg.WayId,Eligible);
    end;
    SetLength(OnRoad,Comp.Pool.Count);
    // Index just road edges, then find their non-road neighbours. The pool
    // unifies coincident positions across materials, unlike UV vertex IDs.
    for Tri:=0 to Comp.TriangleCount-1 do
    begin
      A:=Comp.Indices[Tri*3]; Mat:=Comp.MatIdOf(A);
      if (Mat<24) or (Mat>27) then Continue;
      if (Comp.OsmIdOf(A)=ROAD_CURB_OWNER)or(Comp.OsmIdOf(A)=ROAD_BUMP_OWNER) then Continue;
      if Asphalt.TryGetValue(Comp.OsmIdOf(A),Eligible) and not Eligible then Continue;
      for I:=0 to 2 do
      begin
        A:=Comp.Indices[Tri*3+I]; B:=Comp.Indices[Tri*3+(I+1) mod 3];
        C:=Comp.Indices[Tri*3+(I+2) mod 3]; Key:=EdgeKey(A,B);
        OnRoad[Comp.Verts[A].PoolIdx]:=True;
        if Edges.TryGetValue(Key,Edge) then Inc(Edge.Roads)
        else begin Edge:=Default(TEdge); Edge.A:=A; Edge.B:=B; Edge.C:=C; Edge.Mat:=Mat; Edge.Roads:=1 end;
        Edges.AddOrSetValue(Key,Edge);
      end;
    end;
    for Tri:=0 to Comp.TriangleCount-1 do
    begin
      Mat:=Comp.MatIdOf(Comp.Indices[Tri*3]);
      // A parallel sidewalk is a road boundary. A crossing is an opening.
      if (Mat=GROUND_MAT_PAVEMENT) and
         (Comp.OsmIdOf(Comp.Indices[Tri*3])=ROAD_LANDING_OWNER) then Continue;
      if not (Mat in [0..12,14,21,22,GROUND_MAT_ROAD_FOOTWAY]) then Continue;
      for I:=0 to 2 do
      begin
        A:=Comp.Indices[Tri*3+I];
        if not OnRoad[Comp.Verts[A].PoolIdx] then Continue;
        B:=Comp.Indices[Tri*3+(I+1) mod 3];
        if not OnRoad[Comp.Verts[B].PoolIdx] then Continue;
        Key:=EdgeKey(A,B);
        if Edges.TryGetValue(Key,Edge) then
        begin
          if (Mat=GROUND_MAT_ROAD_FOOTWAY) and
             not AlongSidewalk(Comp.Indices[Tri*3+I],Comp.Indices[Tri*3+(I+1) mod 3]) then Continue;
          Edge.Sidewalk:=(Mat=GROUND_MAT_ROAD_FOOTWAY) and (not Edge.Neighbour or Edge.Sidewalk);
          Edge.Neighbour:=True;
          Edge.MappedNeighbour:=Edge.MappedNeighbour or
            (Mat<>GROUND_MAT_TERRAIN) or (Comp.OsmIdOf(Comp.Indices[Tri*3])<>0);
          Edges[Key]:=Edge;
        end;
      end;
    end;
    OnRoad:=nil;
    { Most indexed road edges are internal and never become curbs. Do not
      reserve an expanded curb record for every triangulation edge. }
    SetLength(Candidates,Min(1024,Edges.Count)); Count:=0;
    CollectUrbanBoundary;
    for BoundaryIndex:=0 to BoundaryCount-1 do
    begin
      Edge:=Boundary[BoundaryIndex];
      if not Edge.Urban then Continue;
      P:=Comp.PositionOf(Edge.A); Q:=Comp.PositionOf(Edge.B); R:=Comp.PositionOf(Edge.C);
      DX:=Q.X-P.X; DZ:=Q.Z-P.Z; Len:=Sqrt(DX*DX+DZ*DZ);
      if Len<ROAD_CURB_MIN_LINK then Continue;
      Inside:=Vector3(-DZ/Len,0,DX/Len);
      if (R.X-P.X)*Inside.X+(R.Z-P.Z)*Inside.Z<0 then Inside:=-Inside;
      Inside:=-Inside; // joins use the same outward direction as the curb faces
      AddOpenEdge;
    end;
    Blockers:=nil;
    { Clipping the sides of a narrow terrain remnant can leave its short end
      cap on its own. Discard only isolated unmapped caps narrower than two
      curbs; mapped islands and connected short blocks remain intact. }
    J:=0;
    for I:=0 to Count-1 do begin
      Curb:=Candidates[I];P:=Comp.PositionOf(Curb.A);Q:=Comp.PositionOf(Curb.B);
      if Curb.Unmapped and
         (Degrees[Comp.Verts[Curb.A].PoolIdx]=1) and
         (Degrees[Comp.Verts[Curb.B].PoolIdx]=1) and
         (Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z)<Sqr(2*ROAD_CURB_WIDTH)) then Continue;
      Candidates[J]:=Curb;Inc(J);
    end;
    Count:=J;SetLength(Candidates,Count);
    if Count>0 then SetLength(Comp.CurbFoot,Comp.Pool.Count);
    { Freeze the original endpoint cross-sections before simplifying. This
      keeps miter corners and terrain contact at retained endpoints unchanged. }
    for I:=0 to Count-1 do
    begin
      Curb:=Candidates[I];
      P:=Comp.PositionOf(Curb.A); Q:=Comp.PositionOf(Curb.B); R:=Comp.PositionOf(Curb.C);
      DX:=Q.X-P.X; DZ:=Q.Z-P.Z; Len:=Sqrt(DX*DX+DZ*DZ);
      Inside:=Vector3(-DZ/Len,0,DX/Len);
      Side:=(R.X-P.X)*Inside.X+(R.Z-P.Z)*Inside.Z;
      if Side<0 then Inside:=-Inside;
      Inside:=-Inside; Side:=-Side;
      Normal:=Comp.NormalOf(Curb.A)+Comp.NormalOf(Curb.B);
      if Normal.LengthSqr<0.1 then Normal:=Vector3(0,1,0) else Normal:=Normal.Normalize;
      StartInset:=JoinInset(Curb.A,Inside); EndInset:=JoinInset(Curb.B,Inside);
      StartInset.Y:=-(Normal.X*StartInset.X+Normal.Z*StartInset.Z)/Max(Normal.Y,0.2);
      EndInset.Y:=-(Normal.X*EndInset.X+Normal.Z*EndInset.Z)/Max(Normal.Y,0.2);
      Candidates[I].StartInset:=StartInset;Candidates[I].EndInset:=EndInset;
      if Side<0 then Candidates[I].Side:=-1 else Candidates[I].Side:=1;
    end;
    MergeCandidates;
    FitDroppedEnds;
    { Only a retained chain may mask the source corner. }
    if Count>0 then
      for I:=0 to ClippedCount-1 do
        if Comp.CurbFoot[ClippedFeet[I].Cut] then
          Comp.CurbFoot[ClippedFeet[I].Original]:=True;
    Developed[0]:=0;
    for Row:=1 to ROAD_CURB_ROWS-1 do
      Developed[Row]:=Developed[Row-1]+Hypot(ROAD_CURB_OFFSETS[Row]-ROAD_CURB_OFFSETS[Row-1],
        ROAD_CURB_HEIGHT*(ROAD_CURB_LIFTS[Row]-ROAD_CURB_LIFTS[Row-1]));
    PreviousRing:=-1;NextPhase:=0;SharedRings:=0;SharedVertices:=0;
    for I:=0 to Count-1 do
    begin
      Curb:=Candidates[I];P:=Comp.PositionOf(Curb.A);Q:=Comp.PositionOf(Curb.B);
      DX:=Q.X-P.X;DZ:=Q.Z-P.Z;Len:=Sqrt(DX*DX+DZ*DZ);Side:=Curb.Side;
      Normal:=Comp.NormalOf(Curb.A)+Comp.NormalOf(Curb.B);
      if Normal.LengthSqr<0.1 then Normal:=Vector3(0,1,0) else Normal:=Normal.Normalize;
      StartInset:=Curb.StartInset;EndInset:=Curb.EndInset;
      StartOpen:=Degrees[Comp.Verts[Curb.A].PoolIdx]<>2;
      EndOpen:=Degrees[Comp.Verts[Curb.B].PoolIdx]<>2;
      { Drop over the connected length, not the last tessellation edge.
        Short fillets and a long straight therefore have the same grade.
        A chord can still be shorter than its source arc. }
      DropStart:=Curb.DropRun-Curb.FromStart;
      DropEnd:=Curb.DropRun-Curb.ToEnd;
      RingCount:=1;RingS[0]:=0;
      if DropStart+DropEnd>Len then begin
        Fraction:=(Len+DropStart-DropEnd)*0.5;
        if (Fraction>0.003) and (Fraction<Len-0.003) then begin
          RingS[RingCount]:=Fraction;Inc(RingCount);
        end;
      end else begin
        if (DropStart>0.003) and (DropStart<Len-0.003) then begin
          RingS[RingCount]:=DropStart;Inc(RingCount);
        end;
        if (DropEnd>0.003) and (Len-DropEnd>RingS[RingCount-1]+0.003) then begin
          RingS[RingCount]:=Len-DropEnd;Inc(RingCount);
        end;
      end;
      RingS[RingCount]:=Len;Inc(RingCount);
      for Ring:=0 to RingCount-1 do
        RingLift[Ring]:=EnsureRange(Min(Curb.FromStart+RingS[Ring],
          Curb.ToEnd+Len-RingS[Ring]),0,Curb.DropRun)/ROAD_CURB_DROP_RUN;
      // Anchor each chain geographically, then keep metre UV continuous at
      // its joints. Reset only at 1024m boundaries, duplicating that UV seam.
      if Curb.NewChain then
        Phase:=((Double(P.X)+PhaseOriginX)*DX+(Double(P.Z)+PhaseOriginZ)*DZ)/Len
      else Phase:=NextPhase;
      S0:=Phase-Floor(Phase/1024.0)*1024.0;
      NextPhase:=Double(S0)+Len;
      for Ring:=0 to RingCount-1 do
      begin
        Fraction:=RingS[Ring]/Len;
        AllShared:=True;
        for Row:=0 to ROAD_CURB_ROWS-1 do
        begin
          V:=Default(TMeshVertex);V.OsmId:=ROAD_CURB_OWNER;V.Normal:=Normal;
          V.Position:=P+(Q-P)*Fraction+(StartInset+(EndInset-StartInset)*Fraction)*ROAD_CURB_OFFSETS[Row];
          V.Position.Y:=V.Position.Y+0.002;
          V.Position.Y:=V.Position.Y+ROAD_CURB_HEIGHT*ROAD_CURB_LIFTS[Row]*RingLift[Ring];
          V.UV.X:=S0+RingS[Ring];V.UV.Y:=Developed[Row];
          // Resolve through the SAME pool operation as AppendVertex. Raw
          // input normals/positions need not equal the welded values. Sharing
          // is exact on the final (pool position, pool normal, UV, material).
          PoolIndex:=Comp.Pool.Add(V.Position,V.Normal);
          CanShare:=(Ring=0) and not Curb.NewChain and not StartOpen and (PreviousRing>=0);
          if CanShare then
          begin
            J:=PreviousIndex[Row];
            CanShare:=(Comp.Verts[J].PoolIdx=PoolIndex) and (Comp.MatIdOf(J)=Curb.Mat) and
              (Comp.UVOf(J).X=V.UV.X) and (Comp.UVOf(J).Y=V.UV.Y);
          end;
          if CanShare then
          begin RingIndex[Ring,Row]:=J;Inc(SharedVertices) end
          else
          begin
            RingIndex[Ring,Row]:=Comp.AddCompVert(PoolIndex,V.UV,V.OsmId,Curb.Mat);
            AllShared:=False;
          end;
        end;
        if AllShared then Inc(SharedRings);
      end;
      for Ring:=0 to RingCount-2 do
      for Row:=0 to ROAD_CURB_ROWS-2 do
      begin
        A:=RingIndex[Ring,Row];B:=RingIndex[Ring+1,Row];
        PA:=RingIndex[Ring,Row+1];PB:=RingIndex[Ring+1,Row+1];
        if Side<0 then begin Comp.AppendTriangle(A,B,PB); Comp.AppendTriangle(A,PB,PA) end
        else begin Comp.AppendTriangle(A,PB,B); Comp.AppendTriangle(A,PA,PB) end;
      end;
      if EndOpen then PreviousRing:=-1
      else
      begin
        PreviousRing:=RingCount-1;
        for Row:=0 to ROAD_CURB_ROWS-1 do PreviousIndex[Row]:=RingIndex[PreviousRing,Row];
      end;
      Inc(Result);
    end;
    {$IFDEF CURB_MERGE_TRACE}
    WriteLn('curb_shared rings=',SharedRings,' saved_vertices=',SharedVertices);
    {$ENDIF}
    // Copy actual render vertices once; no second profile or displacement.
    ExportBase:=Length(CurbVertices.Positions);
    IndexBase:=Length(CurbVertices.Indices);
    SetLength(CurbVertices.Positions,ExportBase+Comp.VertexCount-FirstVertex);
    SetLength(CurbVertices.Indices,IndexBase+(Comp.TriangleCount-FirstTri)*3);
    for J:=FirstVertex to Comp.VertexCount-1 do
    begin
      Local:=Comp.PositionOf(J);
      Local.X:=Local.X-TileOrigin.X; Local.Z:=Local.Z-TileOrigin.Z;
      CurbVertices.Positions[ExportBase+J-FirstVertex]:=Local;
    end;
    for J:=FirstTri*3 to Comp.TriangleCount*3-1 do
      CurbVertices.Indices[IndexBase+J-FirstTri*3]:=
        ExportBase+Integer(Comp.Indices[J])-FirstVertex;
    Comp.TrimArrays;
  finally BuildingGrid.Free; RoadGrid.Free; Degrees.Free; Joins.Free; Asphalt.Free; Edges.Free end;
end;

end.

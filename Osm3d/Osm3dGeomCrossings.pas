unit Osm3dGeomCrossings;
{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dOsmData, Osm3dGeoMath, Osm3dGeomMesh,
  Osm3dGeomRoads, Osm3dGroundComposite, Osm3dGroundSurfaceQuery,
  Osm3dCarveGround, Generics.Collections;
type
  TCrossingStats = record Crossings, Signs, Bumps:Integer end;
  TCrossingIndices = specialize TList<Integer>;
  TCrossingGrid = specialize TObjectDictionary<Int64,TCrossingIndices>;
  TCrossingSite = record
    Center,Along,Across:TVector3;
    Width,Depth:Single;
    RoadId,SourceId:Int64;
    PairedBumps:Boolean;
  end;

  TWalkBankEnd = record
    Mid, Outward:TVector3;
    HalfWidth:Single;
  end;

  { Plan once from the same through-streets and crossing nodes. The
    terrain pass needs the approaches before carving and the signs and
    painted bars need the actual deck heights after carving. }
  TCrossingPlan = class
  private
    RoadGrid: TCrossingGrid;
    Candidates: array of TCrossingSite;
    PhotoSigns: array of TOSMNode;
    BankEnds:array of TWalkBankEnd;
  public
    constructor Create(Data:TOSMDataset; Proj:TLocalProjection;
      const Roads:TRoadCenterlineSegArray);
    destructor Destroy; override;
    function BuildLandings(var Rings:TLatRingBag):TMesh;
    procedure AddBankEnd(const P,Direction:TVector3;HalfWidth:Single);
    procedure GradeLandings(Ground:TGroundCompositeMesh);
    function IntersectsPaint(const A,B:TVector3; Margin:Single):Boolean;
  end;

{ Builds one atlas batch. Physical bump surfaces join the existing ground
  composite, so both CPU and GPU wheel contact use exactly the baked shape.
  Query is created lazily and owned by the caller, for reuse by manholes. }
function BuildCrossings(Data:TOSMDataset; Proj:TLocalProjection;
  const Roads:TRoadCenterlineSegArray; Ground:TGroundCompositeMesh;
  out Stats:TCrossingStats; var Query:TGroundSurfaceQuery; Plan:TCrossingPlan=nil):TMesh;
implementation
uses Osm3dGenerationProgress, SysUtils, Math,
  Osm3dRoadFurniture, Osm3dRoadCurbs, Osm3dRoadSurface,Osm3dOsmTagUtils;
type
  TQuad = array[0..3] of TVector3;
const GRID=64.0;BUMP_LENGTH_M=1.0;BUMP_ROAD_CLEARANCE=0.15;
function Key(X,Z:Integer):Int64;
begin Result:=Int64((QWord(LongWord(X)) shl 32) or LongWord(Z)) end;
function AtGrade(Tags:TOSMTags):Boolean;
begin Result:=(Tags.Get('bridge','no')='no') and (Tags.Get('tunnel','no')='no') end;
function CrossingTags(Tags:TOSMTags):Boolean;
begin
  Result:=AtGrade(Tags) and (Tags.Get('crossing')<>'no') and
    (Tags.Get('foot')<>'no') and ((Tags.Get('highway')='crossing') or
    (Tags.Get('footway')='crossing') or (Tags.Get('path')='crossing'));
end;
function Cross2(const A,B:TVector3):Single;
begin Result:=A.X*B.Z-A.Z*B.X end;
const CROSSING_SURFACES:TGroundMaterialSet=[12,13,14,16,17,18,19,24,25,26,27,28,29];
function RoadSurface(const H:TSurfaceHit):Boolean;
begin Result:=(H.MaterialId in CROSSING_SURFACES) and
  (H.Owner<>ROAD_CURB_OWNER) and (H.Normal.Y>0.8) end;

constructor TCrossingPlan.Create(Data:TOSMDataset; Proj:TLocalProjection;
  const Roads:TRoadCenterlineSegArray);
var
  PlacedGrid:TCrossingGrid;
  RoadOK,LocalStreet:array of Boolean;W:TOSMWay;Node,N0,N1:TOSMNode;RP:TRoadParams;
  I,J,K,X,Z,Best,CandidateCount:Integer;L:TCrossingIndices;P,A,B,D,Q:TVector3;
  F,T,U,Dist,BestDist:Single;

  procedure Insert(G:TCrossingGrid; X,Z,Value:Integer);
  var Items:TCrossingIndices; Id:Int64;
  begin
    Id:=Key(X,Z);
    if not G.TryGetValue(Id,Items) then begin Items:=TCrossingIndices.Create;G.Add(Id,Items) end;
    Items.Add(Value);
  end;
  procedure AddCandidate(Seg:Integer; const Position,FootDirection:TVector3; Source:Int64;
    SourceTags:TOSMTags);
  var NewC:TCrossingSite;GX,GZ,Id:Integer;Items:TCrossingIndices;DotAcross:Single;
  begin
    NewC:=Default(TCrossingSite);
    NewC.Center:=Position;
    NewC.Along:=Vector3(Roads[Seg].X1-Roads[Seg].X0,0,Roads[Seg].Z1-Roads[Seg].Z0).Normalize;
    NewC.Across:=Vector3(NewC.Along.Z,0,-NewC.Along.X);
    NewC.Width:=RoadWidthAtPoint(Roads[Seg].Surface,Roads[Seg].Width,
      Roads[Seg].X0,Roads[Seg].Z0,Roads[Seg].X1,Roads[Seg].Z1,Position.X,Position.Z);NewC.Depth:=4;
    NewC.RoadId:=Roads[Seg].WayId;NewC.SourceId:=Source;
    { A mapped crossing is evidence for paint. Restrict the optional pair
      of synthetic humps to narrow local streets. Width is the carriageway
      at this point, including a taper, not the combined way bounding box.
      Use the actual source tags: way and node ids have separate namespaces. }
    NewC.PairedBumps:=LocalStreet[Seg] and (NewC.Width<=8.4) and
      not SourceTags.HasKey('rezvivo:photo_crossing') and
      (SourceTags.Get('crossing')<>'traffic_signals') and
      (SourceTags.Get('crossing:signals')<>'yes') and
      (SourceTags.Get('traffic_calming')<>'no');
    { Keep skew crossings on their mapped footway, while stripes remain
      parallel to vehicle travel. Reject a nearly parallel footpath. }
    if FootDirection.Length>0.01 then begin
      DotAcross:=TVector3.DotProduct(FootDirection,NewC.Across);
      if Abs(DotAcross)<0.35 then Exit;
      NewC.Across:=NewC.Across+NewC.Along*
        (TVector3.DotProduct(FootDirection,NewC.Along)/DotAcross);
    end;
    for GZ:=Floor((Position.Z-3)/GRID) to Floor((Position.Z+3)/GRID) do
      for GX:=Floor((Position.X-3)/GRID) to Floor((Position.X+3)/GRID) do
        if PlacedGrid.TryGetValue(Key(GX,GZ),Items) then for Id in Items do
          if (Candidates[Id].Center-NewC.Center).Length<3 then
            if Abs(TVector3.DotProduct(Candidates[Id].Along,NewC.Along))>0.8 then Exit;
    Id:=CandidateCount;Inc(CandidateCount);
    if CandidateCount>Length(Candidates) then
      SetLength(Candidates,Max(32,Length(Candidates)*2));
    Candidates[Id]:=NewC;
    Insert(PlacedGrid,Floor(Position.X/GRID),Floor(Position.Z/GRID),Id);
  end;
begin
  inherited Create;
  if (Data=nil) or (Proj=nil) then Exit;
  CandidateCount:=0;
  RoadGrid:=TCrossingGrid.Create([doOwnsValues]);PlacedGrid:=TCrossingGrid.Create([doOwnsValues]);
  try
    SetLength(RoadOK,Length(Roads));
    SetLength(LocalStreet,Length(Roads));
    for I:=0 to High(Roads) do begin
      W:=Data.FindWay(Roads[I].WayId);if (W=nil)or Roads[I].IsBridge then Continue;
      RP:=TRoadBuilder.ParseRoadParams(W.Tags);
      if not(RP.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) or not AtGrade(W.Tags) then Continue;
      if Roads[I].Width<=0 then Continue;
      LocalStreet[I]:=(RP.Kind in [rkMinor,rkService]) and
        (W.Tags.Get('traffic_calming')<>'no');
      RoadOK[I]:=(Pos('motorway',W.Tags.Get('highway'))<>1) and
        (Roads[I].Width>=2) and (Roads[I].Width<=40);
      { Index full road widths, including roads that cannot host a crossing.
        Otherwise a wide adjacent carriageway can be missed across a grid edge. }
      F:=Roads[I].Width*0.5+BUMP_ROAD_CLEARANCE;
      for Z:=Floor((Min(Roads[I].Z0,Roads[I].Z1)-F)/GRID) to Floor((Max(Roads[I].Z0,Roads[I].Z1)+F)/GRID) do
        for X:=Floor((Min(Roads[I].X0,Roads[I].X1)-F)/GRID) to Floor((Max(Roads[I].X0,Roads[I].X1)+F)/GRID) do
          Insert(RoadGrid,X,Z,I);
    end;
    for Node in Data.Nodes.Values do if Node.Tags.HasKey('rezvivo:photo_sign') then begin
      I:=Length(PhotoSigns);SetLength(PhotoSigns,I+1);PhotoSigns[I]:=Node;
    end;
    if (RoadGrid.Count=0) and (Length(PhotoSigns)=0) then Exit;
    GenerationProgress('Crossings',0,0);
    { Ways first: retain the mapped crossing angle when a node also exists. }
    for W in Data.Ways.Values do if CrossingTags(W.Tags) then
      for I:=1 to High(W.NodeRefs) do begin
        N0:=Data.FindNode(W.NodeRefs[I-1]);N1:=Data.FindNode(W.NodeRefs[I]);
        if (N0=nil)or(N1=nil) then Continue;
        A:=NodePlanePos(Data,N0,Proj);B:=NodePlanePos(Data,N1,Proj);D:=B-A;
        if D.Length<0.01 then Continue;
        for Z:=Floor(Min(A.Z,B.Z)/GRID) to Floor(Max(A.Z,B.Z)/GRID) do
          for X:=Floor(Min(A.X,B.X)/GRID) to Floor(Max(A.X,B.X)/GRID) do
            if RoadGrid.TryGetValue(Key(X,Z),L) then for J in L do begin
              if not RoadOK[J] then Continue;
              P:=Vector3(Roads[J].X0,0,Roads[J].Z0);
              Q:=Vector3(Roads[J].X1-Roads[J].X0,0,Roads[J].Z1-Roads[J].Z0);
              F:=Cross2(D,Q);if Abs(F)<1e-6 then Continue;
              T:=Cross2(P-A,Q)/F;U:=Cross2(P-A,D)/F;
              if (T< -0.0001)or(T>1.0001)or(U< -0.0001)or(U>1.0001) then Continue;
              AddCandidate(J,A+D*T,D.Normalize,W.Id,W.Tags);
            end;
      end;
    for Node in Data.Nodes.Values do if CrossingTags(Node.Tags) then begin
      P:=NodePlanePos(Data,Node,Proj);Best:=-1;BestDist:=4;
      for Z:=Floor((P.Z-2)/GRID) to Floor((P.Z+2)/GRID) do
        for X:=Floor((P.X-2)/GRID) to Floor((P.X+2)/GRID) do
          if RoadGrid.TryGetValue(Key(X,Z),L) then for J in L do begin
            if not RoadOK[J] then Continue;
            A:=Vector3(Roads[J].X0,0,Roads[J].Z0);
            D:=Vector3(Roads[J].X1-Roads[J].X0,0,Roads[J].Z1-Roads[J].Z0);
            F:=TVector3.DotProduct(D,D);if F<1e-8 then Continue;
            T:=EnsureRange(TVector3.DotProduct(P-A,D)/F,0.0,1.0);
            Q:=A+D*T;Dist:=Sqr(Q.X-P.X)+Sqr(Q.Z-P.Z);
            if (Dist<BestDist)or((Dist=BestDist)and((Best<0)or(Roads[J].WayId<Roads[Best].WayId))) then begin
              Best:=J;BestDist:=Dist;B:=Q;
            end;
          end;
      if Best>=0 then AddCandidate(Best,B,Vector3(0,0,0),Node.Id,Node.Tags);
    end;
    SetLength(Candidates,CandidateCount);
  finally PlacedGrid.Free end;
end;

function TCrossingPlan.IntersectsPaint(const A,B:TVector3; Margin:Single):Boolean;
var I:Integer;P,Q,Side:TVector3;X,Y,U,V,Skew,Half,Slack:Single;
  function Overlap(FromS,ToS,Mid,Radius:Single):Boolean;inline;
  begin
    Result:=(Min(FromS,ToS)<=Mid+Radius) and (Max(FromS,ToS)>=Mid-Radius);
  end;
begin
  Result:=False;
  for I:=0 to High(Candidates) do with Candidates[I] do begin
    P:=A-Center;Q:=B-Center;
    if not Overlap(P.X,Q.X,0,Width*2+8) or not Overlap(P.Z,Q.Z,0,Width*2+8) then Continue;
    Side:=Vector3(Along.Z,0,-Along.X);
    X:=TVector3.DotProduct(P,Side);
    Y:=TVector3.DotProduct(Q,Side);
    if not Overlap(X,Y,0,Width*0.5+Margin) then Continue;
    Skew:=TVector3.DotProduct(Across,Along);
    U:=TVector3.DotProduct(P,Along)-X*Skew;
    V:=TVector3.DotProduct(Q,Along)-Y*Skew;
    Half:=Depth*0.5;
    Slack:=Margin*Across.Length;
    if Overlap(U,V,0,Half+Slack) then Exit(True);
    if PairedBumps and (Overlap(U,V,-Half-3,0.58+Slack) or
        Overlap(U,V,Half+3,0.58+Slack)) then Exit(True);
  end;
end;

destructor TCrossingPlan.Destroy;
begin
  RoadGrid.Free;
  inherited;
end;

function TCrossingPlan.BuildLandings(var Rings:TLatRingBag):TMesh;
const
  { Small inset gets trimmed away by the higher-priority carriageway.
    The orientation is local to each side, even on a skew crossing. }
  Inset = 0.30;
  Reach = 1.65;
var
  Site: TCrossingSite;
  Side, I, Base: Integer;
  AtEdge, Normal, Axis, V: TVector3;
  W,U,D: Single;
  Ring: array[0..3] of TScatterPoint;
begin
  Result:=nil;
  try
    for Site in Candidates do begin
      if Result=nil then begin
        Result:=TMesh.Create('crossing_walks');
        Result.CurrentOsmId:=ROAD_LANDING_OWNER;
      end;
      W:=Min(1.65,Site.Depth*0.43);
      for Side:=-1 to 1 do if Side<>0 then begin
        AtEdge:=Site.Center+Site.Across*(Site.Width*0.5*Side);
        Normal:=Vector3(Site.Along.Z,0,-Site.Along.X)*Side;
        Axis:=Site.Along*Side;
        Base:=Result.VertexCount;
        for I:=0 to 3 do begin
          if I in [0,1] then U:=-W else U:=W;
          if I in [0,3] then D:=-Inset else D:=Reach;
          V:=AtEdge+Axis*U+Normal*D;
          V.Y:=0;
          Ring[I].X:=V.X;Ring[I].Z:=V.Z;
          Result.AddVertex(V,Vector3(0,1,0),Vector2(U*0.1,D*0.1));
        end;
        Result.AddQuad(Base,Base+3,Base+2,Base+1);
        BagAddRingWorld(Rings,Ring,True);
      end;
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

procedure TCrossingPlan.AddBankEnd(const P,Direction:TVector3;HalfWidth:Single);
var N:Integer;
begin
  N:=Length(BankEnds);SetLength(BankEnds,N+1);
  BankEnds[N].Mid:=P;BankEnds[N].Outward:=Direction;BankEnds[N].HalfWidth:=HalfWidth
end;

{ Fit a single approach to a welded street edge and the pedestrian
  surface behind it. Points in between may have inherited the full
  sidewalk rise from an oblique path, producing a step inside the ramp.
  Work in the landing's local frame, so skew, grade and left/right turn
  conventions do not affect the fit. Never move a carriageway vertex. }
procedure TCrossingPlan.GradeLandings(Ground:TGroundCompositeMesh);
const BinSize=8;
type
  TApproach=record
    Origin,Across,Along:TVector3;
    MinU,MaxU,Y0,Y1,Grade,Rise,Weight:Single;
    Supported:Boolean;
    BankRun,Skew,DeckY:Single;
  end;
  TNode=record
    Pool,Side:Integer;
    U,D:Single;
    Walk:Boolean;
  end;
var
  SideGrid:TCrossingGrid;
  A:array of TApproach;
  Points:array of TNode;
  Fixed:array of Byte; { 1 street edge, 2 water or rail, 3 shared footway already graded }
  I,J,K,L,N,F,S,Idx,Best:Integer;
  Bucket:Int64;
  Items:TCrossingIndices;
  P,R,Normal:TVector3;
  UV:TVector2;
  Delta,Err,MinErr,D,U,Target,Radius,Run,WeightU,Height,Slope,SideSlope:Single;
  HasBank,Walk:Boolean;
  { On a short river bank, fitting a crossing ramp in isolation leaves
    the footway to drop the remaining distance in its last few centimetres.
    Find a facing, laterally aligned sidewalk end in the same approach.
    Run(U) is the distance from the road edge to the actual deck plane. }
  procedure MatchBank(var Side:TApproach);
  var B:Integer;Cosine,Distance,Shift:Single;V:TVector3;
  begin
    for B:=0 to High(BankEnds) do with BankEnds[B] do begin
      V:=Side.Origin-Mid;
      if (Abs(V.X)>14) or (Abs(V.Z)>14) then Continue;
      Cosine:=-TVector3.DotProduct(Outward,Side.Across);
      if Cosine<0.86 then Continue;
      Distance:=TVector3.DotProduct(V,Outward)/Cosine;
      Shift:=Abs(V.X*Outward.Z-V.Z*Outward.X);
      if (Distance<2.2) or (Distance>10) or (Shift>HalfWidth+0.8) or
         ((Side.BankRun>0) and (Side.BankRun<=Distance)) then Continue;
      Side.BankRun:=Distance;
      Side.Skew:=TVector3.DotProduct(Outward,Side.Along)/Cosine;
      Side.DeckY:=Mid.Y;HasBank:=True
    end
  end;
begin
  if (Length(Candidates)=0) or (Ground=nil) then Exit;
  SideGrid:=TCrossingGrid.Create([doOwnsValues]);
  try
    HasBank:=False;
    SetLength(A,Length(Candidates)*2);
    for I:=0 to High(A) do begin
      S:=(I mod 2)*2-1;
      with Candidates[I div 2] do begin
        A[I].Origin:=Center+Across*(Width*0.5*S);
        A[I].Along:=Along*S;
        A[I].Across:=Vector3(Along.Z,0,-Along.X)*S;
      end;
      A[I].MinU:=10; A[I].MaxU:=-10;
      P:=A[I].Origin;
      MatchBank(A[I]);
      Radius:=2.6;
      if A[I].BankRun>0 then Radius:=A[I].BankRun+4;
      for K:=Floor((P.X-Radius)/BinSize) to Floor((P.X+Radius)/BinSize) do
        for L:=Floor((P.Z-Radius)/BinSize) to Floor((P.Z+Radius)/BinSize) do begin
          Bucket:=Key(K,L);
          if not SideGrid.TryGetValue(Bucket,Items) then begin
            Items:=TCrossingIndices.Create;SideGrid.Add(Bucket,Items);
          end;
          Items.Add(I);
        end;
    end;
    Points:=nil;
    N:=0;
    SetLength(Fixed,Ground.Pool.Count);
    for I:=0 to Ground.VertexCount-1 do begin
      F:=Ground.Verts[I].PoolIdx;
      if Ground.MatIdOf(I) in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE] then begin
        Fixed[F]:=1;
        Continue;
      end;
      if (Fixed[F]=0) and (Ground.MatIdOf(I) in [GROUND_MAT_WATER,GROUND_MAT_ROAD_RAILWAY]) then
        Fixed[F]:=2;
      Walk:=HasBank and (Ground.MatIdOf(I) in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]);
      if not Walk and ((Ground.MatIdOf(I)<>GROUND_MAT_PAVEMENT) or
        (Ground.OsmIdOf(I)<>ROAD_LANDING_OWNER)) then Continue;
      P:=Ground.PositionOf(I);
      if not SideGrid.TryGetValue(Key(Floor(P.X/BinSize),Floor(P.Z/BinSize)),Items) then Continue;
      Best:=-1;
      if Walk then MinErr:=1e6
      else begin UV:=Ground.UVOf(I)*10;MinErr:=0.01 end;
      for J in Items do begin
        if Walk and (A[J].BankRun=0) then Continue;
        R:=P-A[J].Origin;
        U:=TVector3.DotProduct(R,A[J].Along);
        D:=TVector3.DotProduct(R,A[J].Across);
        if Walk then begin
          if (Abs(U)>4) or (D<0) or (D>A[J].BankRun+U*A[J].Skew) then Continue;
          Err:=Sqr(U)+Sqr(D)
        end else Err:=Sqr(U-UV.X)+Sqr(D-UV.Y);
        if Err<MinErr then begin MinErr:=Err; Best:=J end;
      end;
      if Best<0 then Continue;
      if Length(Points)=N then SetLength(Points,Max(64,N*2));
      Points[N].Pool:=F; Points[N].Side:=Best;Points[N].Walk:=Walk;
      R:=P-A[Best].Origin;
      Points[N].U:=TVector3.DotProduct(R,A[Best].Along);
      Points[N].D:=TVector3.DotProduct(R,A[Best].Across);
      Inc(N);
    end;
    for I:=0 to N-1 do with Points[I] do begin
      if Walk or (Fixed[Pool]<>1) or (Abs(D)>0.21) then Continue;
      P:=Ground.Pool.PositionOf(Pool);
      with A[Side] do begin
        if U<MinU then begin MinU:=U;Y0:=P.Y end;
        if U>MaxU then begin MaxU:=U;Y1:=P.Y end;
      end;
    end;
    for I:=0 to High(A) do with A[I] do
      if MaxU-MinU>=0.40 then begin
        { A perpendicular sidewalk can leave only the two narrow
          shoulders of the landing in the carve. Use the actual
          supported strip and limit extrapolation past either end. }
        Grade:=(Y1-Y0)/(MaxU-MinU);
        Supported:=Abs(Grade)<=0.22
      end;
    for I:=0 to N-1 do with Points[I] do begin
      if Walk or (D<1.38) or (Fixed[Pool]<>0) then Continue;
      P:=Ground.Pool.PositionOf(Pool);
      with A[Side] do begin
        Delta:=P.Y-(Y0+Grade*(U-MinU));
        if (MaxU-MinU<=1) or (Abs(Delta)>0.35) then Continue;
        Rise+=Delta*D; Weight+=D*D;
      end;
    end;
    for I:=0 to High(A) do with A[I] do
      if Weight>0 then Rise:=EnsureRange(Rise/Weight,-0.14,0.14)
      else if Supported then begin
        { A river or cutting can be several metres below the roadway.
          A welded street edge remains a reliable datum even if *none*
          of the terrain samples represent the back of the ramp. }
        Rise:=0.10/1.65
      end;
    for I:=0 to N-1 do begin
      Idx:=Points[I].Pool;
      D:=Points[I].D;
      if (Fixed[Idx]<>0) or (D<0.0) then Continue;
      with A[Points[I].Side] do begin
        if (Weight=0) and not Supported then Continue;
        if (MaxU-MinU<1.8) and
           ((Points[I].U<MinU-0.60) or (Points[I].U>MaxU+0.60)) then Continue;
        P:=Ground.Pool.PositionOf(Idx);
        U:=Points[I].U;
        Height:=Y0+Grade*(U-MinU);
        Run:=BankRun+U*Skew;
        Slope:=Rise;SideSlope:=Grade;WeightU:=1;
        if Supported and (BankRun>0) and (Run>1.8) and (D<=Run) and
           (Abs(DeckY-Height)<0.18*Run) and (Abs(P.Y-DeckY)<1.5) then begin
          Slope:=(DeckY-Height)/Run;
          SideSlope:=Grade-D*(Grade+Slope*Skew)/Run;
          Target:=Height+Slope*D;
          if Points[I].Walk then begin
            WeightU:=EnsureRange((4-Abs(U))/2,0.0,1.0);
            Target:=P.Y+(Target-P.Y)*WeightU;
            Fixed[Idx]:=3
          end
        end else begin
          if Points[I].Walk then Continue;
          Target:=Height+Rise*D;
          if not Supported and ((D<0.03) or (Abs(P.Y-Target)>0.18)) then Continue
        end;
        P.Y:=Target;
        Normal:=(Vector3(0,1,0)-Along*SideSlope-Across*Slope).Normalize;
        if Points[I].Walk and (WeightU<1) then
          Normal:=(Ground.Pool.NormalOf(Idx)*(1-WeightU)+Normal*WeightU).Normalize;
        Ground.Pool.SetPosition(Idx,P);
        Ground.Pool.SetNormal(Idx,Normal);
      end;
    end;
  finally SideGrid.Free end;
end;

{ Paint in road coordinates. U is across traffic, V along traffic
  measured from the mapped (possibly skew) footpath. The height is a
  linear attribute of each finished ground triangle, including inside
  the paint. Sampling just four corners would bridge a camber break. }
type TPaintPolygon=array[0..7] of TVector3;
function TrimPaint(const Src:TPaintPolygon; Count,Axis:Integer;
  Edge,Sign:Single; out Dest:TPaintPolygon):Integer;
var I:Integer;A,B,V:TVector3;DA,DB:Single;
begin
  Result:=0;
  if Count<3 then Exit;
  A:=Src[Count-1]; DA:=(A.Data[Axis]-Edge)*Sign;
  for I:=0 to Count-1 do begin
    B:=Src[I]; DB:=(B.Data[Axis]-Edge)*Sign;
    if ((DA<0) and (DB>0)) or ((DA>0) and (DB<0)) then begin
      V:=A+(B-A)*(DA/(DA-DB));V.Data[Axis]:=Edge;
      Dest[Result]:=V;Inc(Result)
    end;
    if DB>=0 then begin Dest[Result]:=B;Inc(Result) end;
    A:=B;DA:=DB
  end
end;

procedure PaintCrossing(Mesh:TMesh;Ground:TGroundCompositeMesh;
  Query:TGroundSurfaceQuery;const C:TCrossingSite;var Faces:TGroundTriangleList);
const Lift=0.0025;
var StripeCount,Count,Face,T,I,J,First,Last,ClipCount,N,Base:Integer;
    HalfWidth,HalfDepth,DX,DZ,Skew,UMin,UMax,LowU,StartU:Single;
    Right,Normal,V,Mid:TVector3;Hit:TSurfaceHit;
    Src,Temp,LongPoly,Bar:TPaintPolygon;
    function Position(const P:TVector3):TVector3;inline;
    begin
      Result:=C.Center+C.Across*P.X+C.Along*P.Z;
      Result.Y:=P.Y
    end;
begin
  StripeCount:=Max(1,Floor(C.Width-0.4));
  HalfWidth:=StripeCount*0.5-0.25;
  StartU:=-HalfWidth;HalfDepth:=C.Depth*0.5;
  Right:=Vector3(C.Along.Z,0,-C.Along.X);
  Skew:=TVector3.DotProduct(C.Along,C.Across);
  DX:=Abs(C.Across.X)*HalfWidth+Abs(C.Along.X)*HalfDepth;
  DZ:=Abs(C.Across.Z)*HalfWidth+Abs(C.Along.Z)*HalfDepth;
  Count:=Query.CollectTriangles(C.Center.X-DX,C.Center.Z-DZ,C.Center.X+DX,
    C.Center.Z+DZ,CROSSING_SURFACES,Faces);
  for Face:=0 to Count-1 do begin
    T:=Faces[Face]*3;
    if Ground.OsmIdOf(Ground.Indices[T])=ROAD_CURB_OWNER then Continue;
    for I:=0 to 2 do begin
      V:=Ground.PositionOf(Ground.Indices[T+I]);
      Src[I].Y:=V.Y;
      V:=V-C.Center;
      Src[I].X:=TVector3.DotProduct(V,Right);
      Src[I].Z:=TVector3.DotProduct(V,C.Along)-Src[I].X*Skew
    end;
    N:=TrimPaint(Src,3,2,-HalfDepth,1,Temp);
    ClipCount:=TrimPaint(Temp,N,2,HalfDepth,-1,LongPoly);
    if ClipCount<3 then Continue;
    UMin:=LongPoly[0].X;UMax:=UMin;
    for I:=1 to ClipCount-1 do begin
      UMin:=Min(UMin,LongPoly[I].X);UMax:=Max(UMax,LongPoly[I].X)
    end;
    First:=Max(0,Ceil(UMin-StartU-0.5));
    Last:=Min(StripeCount-1,Floor(UMax-StartU));
    if First>Last then Continue;
    V:=Ground.PositionOf(Ground.Indices[T]);
    Normal:=TVector3.CrossProduct(Ground.PositionOf(Ground.Indices[T+1])-V,
      Ground.PositionOf(Ground.Indices[T+2])-V).Normalize;
    if Normal.Y<0 then Normal:=-Normal;
    if Normal.Y<=0.8 then Continue;
    for J:=First to Last do begin
      LowU:=StartU+J;
      N:=TrimPaint(LongPoly,ClipCount,0,LowU,1,Temp);
      N:=TrimPaint(Temp,N,0,LowU+0.5,-1,Bar);
      if N<3 then Continue;
      Mid:=Bar[0];
      for I:=1 to N-1 do Mid:=Mid+Bar[I];
      Mid:=Position(Mid*(1.0/N));
      { At stacked roads, paint only the exposed surface on this level.
        Rails, curbs and holes remain unpainted. }
      if (Abs(Mid.Y-C.Center.Y)>=2.5) or not Query.Sample(Mid.X,Mid.Z,Hit)
         or not RoadSurface(Hit) or (Abs(Hit.Position.Y-Mid.Y)>0.0015) then Continue;
      Base:=Mesh.VertexCount;
      for I:=0 to N-1 do begin
        V:=Position(Bar[I]);V.Y:=V.Y+Lift;
        Mesh.AddVertex(V,Normal,StreetPanelUV(SIGN_WHITE,J,
          2*(Bar[I].X-LowU),0.5+Bar[I].Z/C.Depth))
      end;
      for I:=1 to N-2 do
        if Abs(Cross2(Bar[I]-Bar[0],Bar[I+1]-Bar[0]))>1e-7 then
          Mesh.AddTriangle(Base,Base+I,Base+I+1)
    end
  end
end;

function BuildCrossings(Data:TOSMDataset; Proj:TLocalProjection;
  const Roads:TRoadCenterlineSegArray; Ground:TGroundCompositeMesh;
  out Stats:TCrossingStats; var Query:TGroundSurfaceQuery; Plan:TCrossingPlan):TMesh;
var
  RoadGrid: TCrossingGrid;
  Owned: TCrossingPlan;
  C: TCrossingSite;
  I: Integer;
  Faces:TGroundTriangleList;
  Hit: TSurfaceHit;
  P: TVector3;
  HasBumpBefore,HasBumpAfter: Boolean;
  procedure AddQuad(const V:TQuad; Cell:Integer; Up:Boolean; SwapUV:Boolean=False;
    Row:Integer=0;Rows:Integer=0;Panel:Integer=0);
  var N:TVector3;Base,J:Integer;
  const US:array[0..3]of Single=(0,0,1,1);VS:array[0..3]of Single=(0,1,1,0);
  begin
    N:=TVector3.CrossProduct(V[1]-V[0],V[2]-V[0]).Normalize;
    if Up and (N.Y<0) then N:=-N;
    Base:=Result.VertexCount;
    for J:=0 to 3 do
      if Rows>0 then begin
        Result.AddVertex(V[J],N,StreetPanelUV(Cell,Panel,US[J],(Row+VS[J])/Rows));
      end else if SwapUV then Result.AddVertex(V[J],N,RoadFurnitureUV(Cell,VS[J],US[J]))
      else Result.AddVertex(V[J],N,RoadFurnitureUV(Cell,US[J],VS[J]));
    Result.AddQuad(Base,Base+1,Base+2,Base+3);
  end;
  function OnRoad(const Pos:TVector3; out H:TSurfaceHit):Boolean;
  begin
    Result:=Query.Sample(Pos.X,Pos.Z,H) and RoadSurface(H) and
      (Abs(H.Position.Y-C.Center.Y)<2.5);
  end;
  function TryBump(Offset:Single):Boolean;
  const ROWS=8;HEIGHT_M=0.075;
  var Hits:array of TSurfaceHit;Vertices:array of TVector3;BaseIdx:array of Integer;
    Col,Row,Cols,Idx,J,Cell,BI:Integer;AlongPos,AcrossPos,Rise,Slope:Single;
    V:TQuad;MV:TMeshVertex;N,Right:TVector3;
  begin
    Result:=False;
    Right:=Vector3(C.Along.Z,0,-C.Along.X);Cols:=Max(1,Ceil((C.Width-0.4)/0.5));
    SetLength(Hits,(Cols+1)*(ROWS+1));SetLength(Vertices,Length(Hits));
    SetLength(BaseIdx,Length(Hits));
    for Row:=0 to ROWS do for Col:=0 to Cols do begin
      Idx:=Row*(Cols+1)+Col;
      AlongPos:=Offset-BUMP_LENGTH_M*0.5+BUMP_LENGTH_M*Row/ROWS;
      AcrossPos:=(Col/Cols-0.5)*(C.Width-0.4);
      P:=C.Center+C.Along*AlongPos+Right*AcrossPos;
      if not OnRoad(P,Hits[Idx]) then Exit; { never leave a half-built hump }
      Rise:=HEIGHT_M*Sqr(Sin(Pi*Row/ROWS));
      { Taper the end panels to the same contact surface as the wheels. }
      if (Cols>=3) and ((Col=0) or (Col=Cols)) then Rise:=0;
      Vertices[Idx]:=Hits[Idx].Position;Vertices[Idx].Y:=Vertices[Idx].Y+Rise+0.001;
    end;
    for Row:=0 to ROWS do for Col:=0 to Cols do begin
      Idx:=Row*(Cols+1)+Col;
      Slope:=HEIGHT_M*Pi/BUMP_LENGTH_M*Sin(2*Pi*Row/ROWS);
      N:=Hits[Idx].Normal;
      if (Cols>=3) and ((Col=0) or (Col=Cols)) then
        N:=N-Right*(Sign(Cols-2*Col)*HEIGHT_M*Sqr(Sin(Pi*Row/ROWS))*Cols/(C.Width-0.4))
      else N:=N-C.Along*Slope;
      N:=N.Normalize;
      MV:=MakeVertex2(Vertices[Idx],N);MV.OsmId:=ROAD_BUMP_OWNER;
      { Rubber and yellow panels provide the markings. Keep the contact
        surface in one unpainted chart, even when the sampled road switches
        to a junction patch, another way or a curb underneath the hump. }
      MV.UV:=Vector2(ROAD_JUNCTION_UV_SHIFT+Col/Cols,Row*BUMP_LENGTH_M/ROWS);
      BaseIdx[Idx]:=Ground.AppendVertex(MV,Hits[Idx].MaterialId);
    end;
    for Row:=0 to ROWS-1 do for Col:=0 to Cols-1 do begin
      Idx:=Row*(Cols+1)+Col;
      { Along x Right winds upward for this coordinate convention. }
      Ground.AppendTriangle(BaseIdx[Idx],BaseIdx[Idx+Cols+1],BaseIdx[Idx+Cols+2]);
      Ground.AppendTriangle(BaseIdx[Idx],BaseIdx[Idx+Cols+2],BaseIdx[Idx+1]);
      V[0]:=Vertices[Idx];V[1]:=Vertices[Idx+Cols+1];
      V[2]:=Vertices[Idx+Cols+2];V[3]:=Vertices[Idx+1];
      for J:=0 to 3 do V[J].Y:=V[J].Y+0.0016;
      if Col mod 2=0 then Cell:=SIGN_RUBBER else Cell:=SIGN_YELLOW;
      AddQuad(V,Cell,True,False,Row,ROWS,Col+8*Ord(Offset>0));
    end;
    Inc(Stats.Bumps);
    Result:=True;
  end;
  function BumpOverlapsOtherRoad(Offset:Single):Boolean;
  const HALF_LENGTH=BUMP_LENGTH_M*0.5;
  var Center,Right,SegStart,SegAlong,SegRight,Delta:TVector3;
    HalfWidth,HalfSeg,HalfRoad,RX,RZ,Len:Single;
    GX,GZ,Id:Integer;Items:TCrossingIndices;
    function Separated(const Axis:TVector3):Boolean;
    begin
      Result:=Abs(TVector3.DotProduct(Delta,Axis))>
        HALF_LENGTH*Abs(TVector3.DotProduct(C.Along,Axis))+
        HalfWidth*Abs(TVector3.DotProduct(Right,Axis))+
        HalfSeg*Abs(TVector3.DotProduct(SegAlong,Axis))+
        HalfRoad*Abs(TVector3.DotProduct(SegRight,Axis));
    end;
  begin
    Result:=False;Center:=C.Center+C.Along*Offset;
    Right:=Vector3(C.Along.Z,0,-C.Along.X);HalfWidth:=(C.Width-0.4)*0.5;
    RX:=Abs(C.Along.X)*HALF_LENGTH+Abs(Right.X)*HalfWidth;
    RZ:=Abs(C.Along.Z)*HALF_LENGTH+Abs(Right.Z)*HalfWidth;
    for GZ:=Floor((Center.Z-RZ)/GRID) to Floor((Center.Z+RZ)/GRID) do
      for GX:=Floor((Center.X-RX)/GRID) to Floor((Center.X+RX)/GRID) do
        if RoadGrid.TryGetValue(Key(GX,GZ),Items) then for Id in Items do begin
          if Roads[Id].WayId=C.RoadId then Continue;
          SegStart:=Vector3(Roads[Id].X0,0,Roads[Id].Z0);
          SegAlong:=Vector3(Roads[Id].X1-Roads[Id].X0,0,Roads[Id].Z1-Roads[Id].Z0);
          Len:=SegAlong.Length;if Len<0.001 then Continue;
          SegAlong:=SegAlong/Len;SegRight:=Vector3(SegAlong.Z,0,-SegAlong.X);
          { A straight road may be split into OSM ways at a tag change. Such a
            continuation is not a junction, even though its way id differs. }
          if (Abs(Cross2(SegAlong,C.Along))<0.001) and
            (Abs(TVector3.DotProduct(SegStart-C.Center,Right))<0.05) then Continue;
          HalfSeg:=Len*0.5+BUMP_ROAD_CLEARANCE;
          HalfRoad:=Roads[Id].Width*0.5+BUMP_ROAD_CLEARANCE;
          Delta:=SegStart+SegAlong*(Len*0.5)-Center;
          { Four separating axes test the entire hump, including a corner
            entering a skew junction or a wide road whose axis is outside it. }
          if not Separated(C.Along) and not Separated(Right) and
            not Separated(SegAlong) and not Separated(SegRight) then Exit(True);
        end;
  end;
  function Bump(Offset:Single):Boolean;
  var Step:Integer;Position:Single;
  begin
    Result:=False;
    { A bump entering another road is omitted, not moved into the junction.
      Only missing ground support may shorten an otherwise clear approach. }
    for Step:=0 to 4 do begin
      Position:=Offset-Sign(Offset)*Step*0.5;
      if BumpOverlapsOtherRoad(Position) then Exit;
      if TryBump(Position) then Exit(True);
    end;
  end;
  procedure Board(const Center,Right,Facing:TVector3; Size:Single;Front,Back:Integer);
  var V:TQuad;Up,P0:TVector3;J:Integer;
  begin
    Up:=Vector3(0,Size*0.5,0);P0:=Center+Facing*0.045;
    V[0]:=P0-Right*(Size*0.5)-Up;V[1]:=P0+Right*(Size*0.5)-Up;
    V[2]:=P0+Right*(Size*0.5)+Up;V[3]:=P0-Right*(Size*0.5)+Up;
    AddQuad(V,Front,False,True);
    P0:=Center-Facing*0.045;
    V[0]:=P0+Right*(Size*0.5)-Up;V[1]:=P0-Right*(Size*0.5)-Up;
    V[2]:=P0-Right*(Size*0.5)+Up;V[3]:=P0+Right*(Size*0.5)+Up;
    AddQuad(V,Back,False,True);
  end;
  procedure Post(const Base:TVector3);
  var J:Integer;A0,A1:Single;V:TQuad;
  begin
    for J:=0 to 7 do begin
      A0:=J*Pi/4;A1:=(J+1)*Pi/4;
      V[0]:=Base+Vector3(Cos(A1)*0.035,0,Sin(A1)*0.035);
      V[1]:=Base+Vector3(Cos(A0)*0.035,0,Sin(A0)*0.035);
      V[2]:=V[1]+Vector3(0,2.9,0);V[3]:=V[0]+Vector3(0,2.9,0);
      AddQuad(V,SIGN_METAL,False);
    end;
  end;
  procedure PhotoSign(Node:TOSMNode);
  var Base,Right,Facing:TVector3;H:TSurfaceHit;Angle:Double;Cell:Integer;Kind:string;
  begin
    Base:=NodePlanePos(Data,Node,Proj);
    if not Query.Sample(Base.X,Base.Z,H) or RoadSurface(H) then Exit;
    Base:=H.Position;Angle:=DegToRad(ParseOSMMeters(Node.Tags.Get('direction')));
    Facing:=Vector3(-Sin(Angle),0,Cos(Angle));Right:=Vector3(Facing.Z,0,-Facing.X);
    Kind:=Node.Tags.Get('rezvivo:photo_sign');
    if Kind='crossing_right' then Cell:=SIGN_CROSSING_RIGHT
    else if Kind='crossing_left' then Cell:=SIGN_CROSSING_LEFT
    else if Kind='bump_warning' then Cell:=SIGN_BUMP_WARNING else Cell:=SIGN_BUMP;
    Result.CurrentOsmId:=Node.Id;Post(Base);
    Board(Base+Vector3(0,2.5,0),Right,Facing,0.8,Cell,SIGN_METAL);Inc(Stats.Signs);
  end;
  procedure Sign(Side:Integer;HasBump:Boolean);
  var Base,Right,Facing,BoardP:TVector3;H:TSurfaceHit;V:TQuad;
    J,ForwardStep,SideStep:Integer;A0,A1:Single;Found:Boolean;
  begin
    Right:=Vector3(C.Along.Z,0,-C.Along.X);Facing:=C.Along*Side;
    Found:=False;
    { At junctions the nominal verge may lie on the OTHER road. Search the
      nearby pavement/verge, never plant a post in a vehicle travel lane. }
    for ForwardStep:=0 to 8 do begin
      for SideStep:=0 to 5 do begin
        Base:=C.Center+C.Along*(Side*(C.Depth*0.5+0.35+ForwardStep*0.8))+
          C.Across*(Side*(C.Width*0.5+0.65+SideStep*0.5));
        if not Query.Sample(Base.X,Base.Z,H) then Continue;
        if H.MaterialId in [13,15,16,17,18,19,20,24,25,26,27,29,30] then Continue;
        if Abs(H.Position.Y-C.Center.Y)>1.5 then Continue;
        Found:=True;Break;
      end;
      if Found then Break;
    end;
    if not Found then Exit;
    Base:=H.Position;Result.CurrentOsmId:=C.SourceId;
    for J:=0 to High(Plan.PhotoSigns) do begin
      BoardP:=NodePlanePos(Data,Plan.PhotoSigns[J],Proj);
      if Sqr(BoardP.X-Base.X)+Sqr(BoardP.Z-Base.Z)<16 then Exit; { one observed support replaces the inferred one }
    end;
    { Eight-sided post, 7 cm diameter; all sign geometry shares the atlas. }
    Post(Base);
    BoardP:=Base+Vector3(0,2.5,0);
    Board(BoardP,Right*Side,Facing,0.8,SIGN_CROSSING_RIGHT,SIGN_CROSSING_LEFT);
    if HasBump then begin
      BoardP:=Base+Vector3(0,1.8,0);
      Board(BoardP,Right*Side,Facing,0.5,SIGN_BUMP,SIGN_BUMP);
    end;
    Inc(Stats.Signs);
  end;
begin
  Result:=nil;
  Stats:=Default(TCrossingStats);
  if (Data=nil)or(Proj=nil)or(Ground=nil)or(Ground.TriangleCount=0) then Exit;
  Owned:=nil;
  if Plan=nil then begin
    Owned:=TCrossingPlan.Create(Data,Proj,Roads);
    Plan:=Owned;
  end;
  try
    RoadGrid:=Plan.RoadGrid;
    if (Length(Plan.Candidates)=0) and (Length(Plan.PhotoSigns)=0) then Exit;
    if Query=nil then Query:=TGroundSurfaceQuery.Create(Ground)
    else Query.IncludeAppended;
    Result:=TMesh.Create('road_furniture');
    try
    for I:=0 to High(Plan.PhotoSigns) do PhotoSign(Plan.PhotoSigns[I]);
    for I:=0 to High(Plan.Candidates) do begin
      CheckGenerationCancelled;
      GenerationProgress('Crossings', I, Length(Plan.Candidates));
      C:=Plan.Candidates[I];
      if not Query.Sample(C.Center.X,C.Center.Z,Hit) or not RoadSurface(Hit) then Continue;
      C.Center:=Hit.Position;
      Result.CurrentOsmId:=C.SourceId;
      PaintCrossing(Result,Ground,Query,C,Faces);
      HasBumpBefore:=False;HasBumpAfter:=False;
      if C.PairedBumps then begin
        HasBumpBefore:=Bump(-C.Depth*0.5-3);HasBumpAfter:=Bump(C.Depth*0.5+3);
      end;
      Sign(-1,HasBumpBefore);Sign(1,HasBumpAfter);
      Inc(Stats.Crossings);
    end;
    GenerationProgress('Crossings', Length(Plan.Candidates), Length(Plan.Candidates));
    Result.MakeWindingMatchNormals;
    except FreeAndNil(Result); raise end;
  finally Owned.Free end;
end;
end.

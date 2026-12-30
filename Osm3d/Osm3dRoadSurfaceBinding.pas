unit Osm3dRoadSurfaceBinding;

{$mode objfpc}{$H+}{$Q-}{$R-}

interface

uses Osm3dStaticGeometry, Osm3dAttributeRuns, CastleVectors, X3DNodes, Osm3dGroundComposite, Osm3dTileX3D,
  Osm3dRoadMaterial, Osm3dRoadPuddles;

type
  TRoadSurfaceFloats = TStaticFloatArray;
  { Worker-owned numeric result. Registry handles are append-only and their
    registration is locked; attaching nodes and publishing requests stay on
    the main thread. No borrowed model/composite pointer survives preparation. }
  TPreparedRoadSurface = class
  private
    FCoordRuns, FStyleRuns: TAttributeRuns;
  public
    Coord,Style:TRoadSurfaceFloats;
    Verges:TVergeDistances;
    GrassEdges:TGrassEdgeMasks;
    Requests:TRoadPageRequests;
    Puddles:TRoadPuddleSites;
    { Optional final step on the tile worker, after all CPU consumers. }
    procedure CompactForUpload;
    { Consume transfers both finished streams directly into an unmounted
      scene. The copying default remains available to reusable sources. }
    procedure Attach(Geo:TIndexedFaceSetNode;Consume:Boolean=False);
  end;

function PrepareRoadSurface(Composite:TGroundCompositeMesh;Model:TTileModel;
  const TileOrigin,GeometryOffset:TVector3;EastScale:Single;
  AreaCondition:Integer=0):TPreparedRoadSurface;

procedure AttachRoadSurface(Geo: TIndexedFaceSetNode;
  Composite: TGroundCompositeMesh; Model: TTileModel;
  const TileOrigin: TVector3; EastScale: Single; AreaCondition: Integer = 0);

implementation

uses SysUtils, Math, Generics.Collections, Osm3dRoadSurface,
  Osm3dGeomRoads, Osm3dRoadCurbs, Osm3dGeomMesh, Osm3dParkingPaint, Osm3dVehicleData, Osm3dTunnelArchitecture, Osm3dRoadMedian;

type
  TWayInfo = record
    Width, MinUV, MaxUV: Single;
    Surface: TRoadSurfaceProfile;
    Handle: Integer;
    Seed: Single;
    Layer: Integer;
    CoveredPitch: Integer; { lamp spacing, units of 5 cm, 0 in the open }
    MatId: Integer;
    FirstSegment:Integer;
    FirstJoin:Integer; { 1-based head of the unpaved connections on this way }
    Bridge,Roundabout:Boolean;
  end;

// Old carve caches kept metric UVs but lost the road ID. Recover one owner
// per connected UV island, never interpolate unrelated profile handles inside
// a triangle. New caches retain the original owner and skip this step.
type TRoadOwnerArray = array of Int64;

function IsRibbonMaterial(M:Integer):Boolean; inline;
begin Result:=(M in [23..29]) or (M=GROUND_MAT_ROAD_DIRT) end;

const LAND_RAISED_CURB = -2; { CPU only. Ordinary pavement keeps the original integral lane count. }
type
  TLandSample = record Way:Int64; Side:Integer; Station:Single; Material,Vertex:Integer end;
  TLandSamples = array of TLandSample;

function LandCompare(const A,B:TLandSample):Integer;
begin
  if A.Way<B.Way then Exit(-1);if A.Way>B.Way then Exit(1);
  if A.Side<B.Side then Exit(-1);if A.Side>B.Side then Exit(1);
  if A.Station<B.Station then Exit(-1);if A.Station>B.Station then Exit(1);
  Result:=0;
end;

procedure SortLand(var Samples:TLandSamples; L,R:Integer);
var I,J:Integer; P,T:TLandSample;
begin
  I:=L;J:=R;P:=Samples[(L+R) div 2];
  repeat
    while LandCompare(Samples[I],P)<0 do Inc(I);
    while LandCompare(Samples[J],P)>0 do Dec(J);
    if I<=J then begin T:=Samples[I];Samples[I]:=Samples[J];Samples[J]:=T;Inc(I);Dec(J) end;
  until I>J;
  if L<J then SortLand(Samples,L,J);if I<R then SortLand(Samples,I,R);
end;

function LandAt(const Samples:TLandSamples; Way:Int64; Side:Integer; Station:Single;
  Missing:Integer=GROUND_MAT_TERRAIN; MaxGap:Single=1e30):Integer;
var L,H,M,I:Integer; Key:TLandSample; Best,D:Single;
begin
  Result:=Missing;L:=0;H:=Length(Samples);
  Key:=Default(TLandSample);Key.Way:=Way;Key.Side:=Side;Key.Station:=Station;
  while L<H do begin
    M:=(L+H) div 2;
    if LandCompare(Samples[M],Key)<0 then L:=M+1 else H:=M;
  end;
  Best:=MaxGap;
  for I:=Max(0,L-1) to Min(High(Samples),L) do
    if (Samples[I].Way=Way) and (Samples[I].Side=Side) then begin
      D:=Abs(Samples[I].Station-Station);
      if D<Best then begin Best:=D;Result:=Samples[I].Material end;
    end;
end;

function IsLooseLand(M:Integer):Boolean; inline;
begin
  Result:=(M>=0) and (M in [0..9,GROUND_MAT_GRAVEL,GROUND_MAT_CONSTRUCTION,GROUND_MAT_SANDY_SOIL]);
end;

{ Worker-local. Only coordinates used by the target surface can receive a
  contact. Reserving them first avoids indexing the whole terrain for each
  material. Slots never move, so an index also identifies an edge endpoint.
  Active is distinct from a zero key at the origin and material zero. }
type
  TBorderPoint=record
    Key:QWord;
    Y:Single;
    Material:SmallInt;
    Priority:ShortInt;
    Active:Boolean;
  end;
  TBorderPoints=array of TBorderPoint;

procedure AllocateBorderPoints(out Points:TBorderPoints; Count:Integer);
var Capacity:Integer;
begin
  if Count>High(Integer) div 4 then raise ERangeError.Create('Too many ground border vertices');
  Capacity:=64;
  while Capacity<2*Count do Capacity:=Capacity shl 1;
  SetLength(Points,Capacity);
end;

function BorderKey(const V:TVector3):QWord; inline;
begin
  Result:=(QWord(LongWord(Int64(Round(V.X*100)))) shl 32) or LongWord(Int64(Round(V.Z*100)));
end;

function BorderSlot(const Points:TBorderPoints; Key:QWord):Integer; inline;
var H:QWord; Mask:Integer;
begin
  H:=(Key xor (Key shr 30))*QWord($BF58476D1CE4E5B9);
  H:=(H xor (H shr 27))*QWord($94D049BB133111EB);
  Mask:=High(Points);
  Result:=Integer(H xor (H shr 31)) and Mask;
  while Points[Result].Active and (Points[Result].Key<>Key) do Result:=(Result+1) and Mask;
end;

function ReserveBorderPoint(var Points:TBorderPoints; const V:TVector3):Integer; inline;
var S:Integer; Key:QWord;
begin
  Key:=BorderKey(V);
  S:=BorderSlot(Points,Key);
  Points[S].Key:=Key;
  Points[S].Active:=True;
  Points[S].Priority:=-1;
  Result:=S;
end;

{$I osm3d_pavement_borders.inc}
{$I osm3d_foundation_contact.inc}
{$I osm3d_water_banks.inc}
{$I osm3d_verge_distances.inc}
{$I osm3d_landing_strips.inc}

{ Carved land/road edges share XZ. Ignore the tiny layer-height bias and
  normals. Collect adjacent materials once, not by searching terrain per frame.
  Samples along each side let a way cross meadow, forest and sand without a
  hard-coded green border or a new serialized field in photo-authored tiles. }
function EdgeLandSamples(Composite:TGroundCompositeMesh; const Owners:TRoadOwnerArray;
  const GeometryOffset:TVector3):TLandSamples;
var Points:TBorderPoints;I,M,N,S,Count,Priority:Integer;P:TVector3;UV:TVector2;
  function IsTarget(V:Integer):Boolean; inline;
  begin
    Result:=IsRibbonMaterial(Composite.MatIdOf(V)) and (Owners[V]<>0) and
      (Composite.OsmIdOf(V)<>ROAD_CURB_OWNER) and (Composite.UVOf(V).X>=ROAD_JUNCTION_UV_SHIFT*0.5);
  end;
begin
  Result:=nil;Count:=0;
  for I:=0 to Composite.VertexCount-1 do
    if IsTarget(I) then Inc(Count);
  if Count=0 then Exit;
  AllocateBorderPoints(Points,Count);
  for I:=0 to Composite.VertexCount-1 do
    if IsTarget(I) then ReserveBorderPoint(Points,Composite.PositionOf(I)+GeometryOffset);
  for I:=0 to Composite.VertexCount-1 do begin
    M:=Composite.MatIdOf(I);
    if Composite.OsmIdOf(I)=ROAD_CURB_OWNER then Continue;
    if (M=GROUND_MAT_PAVEMENT) and (Composite.OsmIdOf(I)=ROAD_LANDING_OWNER) then
      M:=LAND_RAISED_CURB; { a sealed edge without a raised contact }
    if (Composite.Verts[I].PoolIdx<Length(Composite.CurbFoot)) and
       Composite.CurbFoot[Composite.Verts[I].PoolIdx] then M:=LAND_RAISED_CURB;
    if (M>22) or (M=20) then Continue;
    P:=Composite.PositionOf(I)+GeometryOffset;
    S:=BorderSlot(Points,BorderKey(P));if not Points[S].Active then Continue;
    if M=LAND_RAISED_CURB then Priority:=3
    else if not IsLooseLand(M) then Priority:=2
    else if M=GROUND_MAT_GRAVEL then Priority:=1 else Priority:=0;
    { Unlike the area edges, road ribbons take the last match on a tie. }
    if Points[S].Priority>Priority then Continue;
    Points[S].Priority:=Priority;Points[S].Y:=P.Y;Points[S].Material:=M;
  end;
  SetLength(Result,Count);N:=0;
  for I:=0 to Composite.VertexCount-1 do begin
    if not IsTarget(I) then Continue;
    P:=Composite.PositionOf(I)+GeometryOffset;
    S:=BorderSlot(Points,BorderKey(P));
    if (Points[S].Priority<0) or (Abs(Points[S].Y-P.Y)>0.16) then Continue;
    UV:=Composite.UVOf(I);
    Result[N].Way:=Owners[I];Result[N].Side:=Ord(UV.X>0.5);
    Result[N].Station:=UV.Y;Result[N].Material:=Points[S].Material;Result[N].Vertex:=I;Inc(N);
  end;
  SetLength(Result,N);if N>1 then SortLand(Result,0,N-1);
end;

function SurfaceOwners(Composite:TGroundCompositeMesh; Model:TTileModel;
  const TileOrigin,GeometryOffset:TVector3; EastScale:Single):TRoadOwnerArray;
type TIntArray=array of Integer;
var Parent:TIntArray; Area:array of Single; Centers:array of TVector3;
  I,J,A,B,C,R,Mat:Integer; P,Q,T,V:TVector3; Seg:TTileRoadSeg;
  ar,dx,dz,k,dist,best:Single;Indices:TMeshIndexArray;NeedsRecovery:Boolean;
  function Root(N:Integer):Integer;
  begin
    while Parent[N]<>N do begin Parent[N]:=Parent[Parent[N]]; N:=Parent[N] end;
    Result:=N;
  end;
begin
  SetLength(Result,Composite.VertexCount);NeedsRecovery:=False;
  for I:=0 to High(Result)do begin
    Result[I]:=Composite.OsmIdOf(I);
    if(Result[I]=0)and IsRibbonMaterial(Composite.MatIdOf(I))then NeedsRecovery:=True;
  end;
  { New caches retain all road owners. Do not allocate/scan the complete
    terrain union-find just to reconstruct IDs that are already present. }
  if not NeedsRecovery then Exit;
  Indices:=Composite.Indices;
  SetLength(Parent,Length(Result));
  SetLength(Area,Length(Result)); SetLength(Centers,Length(Result));
  for I:=0 to High(Result) do Parent[I]:=I;
  for I:=0 to Composite.TriangleCount-1 do
  begin
    A:=Indices[I*3]; B:=Indices[I*3+1]; C:=Indices[I*3+2];
    Mat:=Composite.MatIdOf(A);
    if not IsRibbonMaterial(Mat) or (Result[A]<>0) or (Result[B]<>0) or (Result[C]<>0) then Continue;
    Parent[Root(B)]:=Root(A); Parent[Root(C)]:=Root(A);
  end;
  for I:=0 to Composite.TriangleCount-1 do
  begin
    A:=Indices[I*3]; B:=Indices[I*3+1]; C:=Indices[I*3+2];
    Mat:=Composite.MatIdOf(A);
    if not IsRibbonMaterial(Mat) or (Result[A]<>0) then Continue;
    R:=Root(A);P:=Composite.PositionOf(A)+GeometryOffset;
    Q:=Composite.PositionOf(B)+GeometryOffset;T:=Composite.PositionOf(C)+GeometryOffset;
    ar:=Abs((Q.X-P.X)*(T.Z-P.Z)-(Q.Z-P.Z)*(T.X-P.X));
    if ar>Area[R] then begin Area[R]:=ar; Centers[R]:=(P+Q+T)/3 end;
  end;
  if Model<>nil then
    for I:=0 to High(Result) do
      if (Parent[I]=I) and (Area[I]>0) then
      begin
        P:=Centers[I]-TileOrigin; P.X:=P.X/EastScale; best:=1e20;
        for J:=0 to Model.RoadSegCount-1 do
        begin
          Seg:=Model.RoadSegs[J];
          if Seg.IsBridge then Continue;
          dx:=Seg.X1-Seg.X0; dz:=Seg.Z1-Seg.Z0;
          k:=EnsureRange(((P.X-Seg.X0)*dx+(P.Z-Seg.Z0)*dz)/Max(dx*dx+dz*dz,0.0001),0.0,1.0);
          V:=Vector3(P.X-Seg.X0-dx*k,0,P.Z-Seg.Z0-dz*k);
          dist:=Sqrt(V.X*V.X+V.Z*V.Z);
          if (dist<best) and (dist<Seg.Width*0.5+1.5) then
          begin best:=dist; Result[I]:=Seg.WayId end;
        end;
      end;
  for I:=0 to High(Result) do
    if Result[I]=0 then Result[I]:=Result[Root(I)];
end;

// Separating-axis test: no cache requests for empty corners of a large
// asphalt triangle's bounding box. Coordinates are session-world XZ.
function OverlapsCell(const A,B,C:TVector3; X0,Z0,X1,Z1:Single):Boolean;
var P,Q:TVector3; E:Integer; NX,NZ,D,Lo,Hi:Single;
begin
  if (Max(A.X,Max(B.X,C.X))<X0) or (Min(A.X,Min(B.X,C.X))>X1) or
     (Max(A.Z,Max(B.Z,C.Z))<Z0) or (Min(A.Z,Min(B.Z,C.Z))>Z1) then Exit(False);
  for E:=0 to 2 do
  begin
    case E of 0:begin P:=A; Q:=B end; 1:begin P:=B; Q:=C end; else begin P:=C; Q:=A end end;
    NX:=Q.Z-P.Z; NZ:=P.X-Q.X;
    D:=NX*(C.X-P.X)+NZ*(C.Z-P.Z);
    if E=1 then D:=NX*(A.X-P.X)+NZ*(A.Z-P.Z);
    if E=2 then D:=NX*(B.X-P.X)+NZ*(B.Z-P.Z);
    Lo:=Min(NX*(X0-P.X),NX*(X1-P.X))+Min(NZ*(Z0-P.Z),NZ*(Z1-P.Z));
    Hi:=Max(NX*(X0-P.X),NX*(X1-P.X))+Max(NZ*(Z0-P.Z),NZ*(Z1-P.Z));
    if ((D>0) and (Hi<0)) or ((D<0) and (Lo>0)) then Exit(False);
  end;
  Result:=True;
end;

function PrepareRoadSurface(Composite:TGroundCompositeMesh;Model:TTileModel;
  const TileOrigin,GeometryOffset:TVector3;EastScale:Single;
  AreaCondition:Integer):TPreparedRoadSurface;
const
  SharedTrailPatch=-3;
var
  Owners: TRoadOwnerArray;
  { Index+1 of the first road on this welded vertex, -1 for a contact
    with land, -2 for a boundary internal to a paved crossing. }
  RoadAt:array of Integer;
  PavedApron:array of Boolean;
  PoolIndex,DirtCount,JoinCount:Integer;
  LandingFaces:TLandingFaces;
  LandingCount:Integer;
  Dirt:array of record Index:Integer;Bank,Patch:Boolean end;
  Joins:array of record Next,Here,Across:Integer;Paired:Boolean end;
  LandSamples:TLandSamples;
  HasRibbonBorders,HasArea,HasGravel,HasPaved,HasPavers,HasDirtCuts,HasDirtPatch:Boolean;
  Unpaved:Integer;
  Ways: specialize TDictionary<Int64,TWayInfo>;
  RequestsByKey: specialize TDictionary<QWord,Integer>;
  Pair: specialize TPair<Int64,TWayInfo>;
  Keys: array of Int64;
  NextSegment:array of Integer;
  W: TWayInfo; Seg: TTileRoadSeg;
  I,K,M,RI,Block,N,F,B,Tri,E,V0,V1,Profile,AreaRow,V2: Integer;
  Id,ProfileId: Int64; Key:QWord;
  UV:TVector2; P:TVector3;
  Junction:Boolean;
  T,S,Span,MinS,MaxS,S0,S1,DS,Lo,Hi:Single;
  ActualWidth,BestDistance,Distance,DX,DZ,Along:Single;
  LocalP:TVector3; SegmentIndex:Integer;
  EdgeStart,EdgeEnd,AreaA,AreaB,AreaC:TVector3;
  MinT,MaxT:Single;
  Coord,Style:TRoadSurfaceFloats;
  Indices:TMeshIndexArray;
  Requests:TRoadPageRequests;
  RequestCount,LastRequest:Integer;
  AreaRows:array[0..127]of record Row,Condition,Handle:Integer end;
  AreaSlot,Wear:Integer;
  R:TRoadPageRequest;
  Puddles:TRoadPuddleCollector;
  Parking:TParkingPaint;
  Median:TMedianRibbons;
  ToMedian:Single;
  Paint:array of record Index:Integer;UV:TVector2 end;
  PaintCount:Integer;
  LocalOffset:TVector3;
  { A cut between ways can be a single edge with grass at BOTH ends.
    Do not discard those contacts or open a road at an isolated touch. }
  procedure AddContact(A,B:Integer);
  var Way:TWayInfo;J,C:Integer;
  begin
    if not Ways.TryGetValue(Owners[A],Way) then Exit;
    if JoinCount=Length(Joins) then SetLength(Joins,Max(64,JoinCount*2));
    Joins[JoinCount].Next:=Way.FirstJoin;
    Joins[JoinCount].Here:=A;
    Joins[JoinCount].Across:=B;
    Joins[JoinCount].Paired:=False;
    J:=Way.FirstJoin;
    while J>0 do begin
      C:=Joins[J-1].Across;
      if (Owners[B]=Owners[C]) and (Composite.Verts[B].PoolIdx<>Composite.Verts[C].PoolIdx) then begin
        Joins[J-1].Paired:=True;Joins[JoinCount].Paired:=True;Break;
      end;
      J:=Joins[J-1].Next;
    end;
    Inc(JoinCount);Way.FirstJoin:=JoinCount;Ways[Owners[A]]:=Way;
  end;

  { The sorted land samples are already available for shoulder materials.
    Only inspect the nearby stations on this side of the same way. }
  function BankDistance(A:Integer; const Way:TWayInfo; Limit:Single; out Widened:Boolean):Single;
  var L,H,J:Integer; Key:TLandSample; Min2,EndS:Single; D,Q:TVector3;
  begin
    Widened:=False;
    Key:=Default(TLandSample); Key.Way:=Owners[A];Key.Side:=Ord(Coord[A*4+1]>0);
    EndS:=(Limit+0.5)/Way.Surface.UVScale;
    Key.Station:=Composite.UVOf(A).Y-EndS;EndS:=Composite.UVOf(A).Y+EndS;
    L:=0;H:=Length(LandSamples);
    while L<H do begin
      J:=(L+H) div 2;
      if LandCompare(LandSamples[J],Key)<0 then L:=J+1 else H:=J;
    end;
    Min2:=Sqr(Limit);Q:=Composite.PositionOf(A);
    while (L<Length(LandSamples)) and (LandSamples[L].Way=Key.Way) and
      (LandSamples[L].Side=Key.Side) and (LandSamples[L].Station<=EndS) do begin
      J:=LandSamples[L].Vertex;
      D:=Composite.PositionOf(J)-Q;
      if Abs(Coord[J*4+1])>Coord[J*4+2]*0.5+0.07 then Widened:=True;
      Min2:=Min(Min2,Sqr(D.X)+Sqr(D.Z));Inc(L);
    end;
    Result:=Sqrt(Min2);
  end;

  { Extend the nominal ribbon only over an actual apron. The shorter
    distance fades into the soil. The longer distance belongs to the far
    side of the opening. Interpolate them separately, so a coarse triangle
    whose corners all touch land still has a dirt centre. }
  procedure SetDirtReach(N:Integer);
  var A,B,J,Hit,Other:Integer; Way:TWayInfo; Pt,V:TVector3;
      Radius,Best,D,Remain,Far,Across,Half,ToEdge,Mix,L,R,Scale:Single;
      Widened:Boolean;
  begin
    A:=Dirt[N].Index;
    if not Ways.TryGetValue(Owners[A],Way) then Exit;
    Half:=0.5*Coord[A*4+2];ToEdge:=Half-Abs(Coord[A*4+1]);
    Pt:=Composite.PositionOf(A);J:=Way.FirstJoin;Hit:=0;Best:=1e20;
    while J<>0 do begin
      if not Joins[J-1].Paired then begin J:=Joins[J-1].Next; Continue end;
      B:=Joins[J-1].Here;Other:=Joins[J-1].Across;
      V:=Pt-Composite.PositionOf(B);
      D:=Sqr(V.X)+Sqr(V.Z)+Sqr(V.Y);
      Radius:=Min(14.0,Half*2+Coord[Other*4+2]);
      if (D<Sqr(Radius)) and (D<Best) and
         ((D<0.0001) or (Coord[B*4+1]*Coord[A*4+1]>=0)) then begin
        Hit:=J;Best:=D;
      end;
      J:=Joins[J-1].Next;
    end;
    Remain:=Max(0.0,ToEdge);
    Widened:=ToEdge<-0.035;
    if Hit=0 then begin
      { An acute bend or a join with a paved surface can also run
        outside the strip. Leave ordinary margins at the original width. }
      if not Dirt[N].Bank and (ToEdge<0.7) and
         (Widened or (Way.MinUV<Way.Surface.UVMin-0.01) or
                     (Way.MaxUV>Way.Surface.UVMax+0.01)) then begin
        D:=BankDistance(A,Way,Min(3.0,Half),Widened);
        if Widened or (ToEdge<-0.035) then Remain:=Max(Remain,D);
      end;
      Mix:=EnsureRange(-ToEdge*0.53,0.0,1.0);
      L:=Remain;R:=Remain;
      { A wide turn or a dead end may be cut short by an actual land
        edge inside the nominal strip. Mark that vertex so the shader
        also interpolates the inward displacement of the bank. }
      if Dirt[N].Bank and (ToEdge>0.065) and
         IsLooseLand(Round(Style[A*4+Ord(Coord[A*4+1]>0)])) then begin
        L:=-1;R:=0;HasDirtCuts:=True;
        Mix:=Max(Mix,Min(1.0,ToEdge*0.81));
      end;
    end else begin
      B:=Joins[Hit-1].Across;
      Across:=Coord[B*4+2];Mix:=Max(0.0,1.0-Sqrt(Best)*0.58);
      L:=Remain;R:=Remain;
      if Abs(Coord[B*4+1])<=Across*0.5+0.06 then begin
        if not Dirt[N].Bank and (Remain<0.85) then begin
          if Best<0.0001 then D:=Across*0.5-Abs(Coord[B*4+1])
          else D:=BankDistance(A,Way,Min(3.0,0.5*Across),Widened);
          Remain:=Max(Remain,D);
        end;
        Far:=Max(Remain,Across-Remain);
        { Use the joining path's narrower shoulder at the mouth, even
          when the apron belongs to a much wider road. }
        Scale:=Max(1.0,Min(0.70/0.27,Half*2)/Max(0.1,Across));
        if Coord[B*4+1]<0 then begin L:=Remain*Scale;R:=Far*Scale end
        else begin L:=Far*Scale;R:=Remain*Scale end;
        Mix:=Max(Mix,EnsureRange(-ToEdge*0.53,0.0,1.0));
      end;
      if (Round(Style[A*4+2]) div ROAD_STYLE_UNPAVED)<>(Round(Style[B*4+2]) div ROAD_STYLE_UNPAVED) then
        Mix:=-Mix;
    end;
    { Keep page handles, flag bits and land ids intact. The vertex shader
      decodes distances and blend strength BEFORE interpolation. Opposite
      signs select the common transition between different materials. }
    if Mix<>0 then Coord[A*4+3]:=Round(Coord[A*4+3])+Mix*0.25;
    Style[A*4]+=Min(24.0,L)*(1/64);
    Style[A*4+1]+=Min(24.0,R)*(1/64);
  end;

  { On a long diagonal cut the closest point of the real bank can be
    metres closer than either endpoint. Limit the extension at C by its
    distance to the opposite edge AB. Apply only at an inward cut with
    a second exposed corner. Regular strips and bridge decks are untouched. }
  procedure LimitDirtCut(A,B,C:Integer);
  var X,Y,D,Along:Single; AB,AC:TVector3;
  begin
    if (Style[A*4]>=Round(Style[A*4])) and (Style[B*4]>=Round(Style[B*4])) then Exit;
    if (Style[A*4]>Round(Style[A*4])) or (Style[B*4]>Round(Style[B*4])) or
       (Style[A*4+1]<>Round(Style[A*4+1])) or (Style[B*4+1]<>Round(Style[B*4+1])) then Exit;
    X:=Style[C*4]-Round(Style[C*4]);
    Y:=Style[C*4+1]-Round(Style[C*4+1]);
    if (X<=0) or (Abs(X-Y)>0.00001) then Exit;
    AB:=Composite.PositionOf(B)-Composite.PositionOf(A);
    AC:=Composite.PositionOf(C)-Composite.PositionOf(A);
    D:=Sqr(AB.X)+Sqr(AB.Z);
    if D<0.0001 then Exit;
    Along:=EnsureRange((AB.X*AC.X+AB.Z*AC.Z)/D,0,1);
    D:=Sqrt(Sqr(AC.X-AB.X*Along)+Sqr(AC.Z-AB.Z*Along))*(1/64);
    if D>=X then Exit;
    Style[C*4]:=Round(Style[C*4])+D;
    Style[C*4+1]:=Round(Style[C*4+1])+D;
  end;

  procedure RequestPoint(AProfile,ABlock:Integer; const AP:TVector3);
  begin
    Key:=(QWord(AProfile) shl 32) or LongWord(ABlock);
    { Consecutive points often belong to the same page. Its index remains
      valid across buffer growth and no request survives this preparation. }
    if (LastRequest>=0) and (Requests[LastRequest].Profile=AProfile) and
       (Requests[LastRequest].Block=ABlock) then RI:=LastRequest
    else if not RequestsByKey.TryGetValue(Key,RI) then RI:=-1;
    if RI>=0 then
    begin
      Requests[RI].MinX:=Min(Requests[RI].MinX,AP.X);
      Requests[RI].MaxX:=Max(Requests[RI].MaxX,AP.X);
      Requests[RI].MinZ:=Min(Requests[RI].MinZ,AP.Z);
      Requests[RI].MaxZ:=Max(Requests[RI].MaxZ,AP.Z);
    end else
    begin
      R.Profile:=AProfile; R.Block:=ABlock;
      R.MinX:=AP.X; R.MaxX:=AP.X; R.MinZ:=AP.Z; R.MaxZ:=AP.Z;
      RI:=RequestCount;Inc(RequestCount);
      if RequestCount>Length(Requests) then SetLength(Requests,Max(64,Length(Requests)*2));
      Requests[RI]:=R;
      RequestsByKey.Add(Key,RI);
    end;
    LastRequest:=RI;
  end;
begin
  Result:=nil;if Composite=nil then Exit;
  RequestCount:=0;LastRequest:=-1;
  Owners:=SurfaceOwners(Composite,Model,TileOrigin,GeometryOffset,EastScale);
  Indices:=Composite.Indices;
  LandingFaces:=nil;LandingCount:=0;
  HasRibbonBorders:=False;HasArea:=False;HasGravel:=False;HasPaved:=False;HasPavers:=False;
  Ways:=specialize TDictionary<Int64,TWayInfo>.Create;
  RequestsByKey:=specialize TDictionary<QWord,Integer>.Create;
  Puddles:=TRoadPuddleCollector.Create;
  Median:=Default(TMedianRibbons);
  Parking:=nil;Paint:=nil;PaintCount:=0;LocalOffset:=GeometryOffset-TileOrigin;
  try
    if (Model<>nil) and (Length(Model.Vehicles)>0) then
      Parking:=TParkingPaint.Create(Model.Vehicles,EastScale);
    if Model<>nil then SetLength(NextSegment,Model.RoadSegCount);
    if Model<>nil then
      for I:=0 to Model.RoadSegCount-1 do
      begin
        Seg:=Model.RoadSegs[I];
        Median.Add(Seg);
        if Ways.TryGetValue(Seg.WayId,W) then begin
          NextSegment[I]:=W.FirstSegment;W.FirstSegment:=I;W.Bridge:=W.Bridge or Seg.IsBridge;
          Ways[Seg.WayId]:=W;Continue;
        end;
        W:=Default(TWayInfo);
        W.Width:=Seg.Width;W.Layer:=Seg.Traffic.Layer;
        W.Roundabout:=(Seg.Traffic.Flags and TRAFFIC_ROUNDABOUT)<>0;
        if Seg.IsBridge and (Seg.Width>=6.3) and
           (Seg.Traffic.Flags and TRAFFIC_TUNNEL<>0) then
          W.CoveredPitch:=EnsureRange(Round(TunnelFinish(Seg.WayId).Spacing*20),0,255);
        W.MinUV:=1e20; W.MaxUV:=-1e20;
        W.Surface:=Seg.Surface;W.FirstSegment:=I;W.Bridge:=Seg.IsBridge;NextSegment[I]:=-1;
        if (Seg.Surface.WidthStart>0) and (Seg.Surface.Layout.Count>0) then begin
          W.Width:=2*Seg.Surface.Layout.Edge;
          for K:=0 to Seg.Surface.Layout.Count-1 do W.Width+=Seg.Surface.Layout.Widths[K];
        end;
        Ways.Add(Seg.WayId,W);
      end;
    SetLength(RoadAt,Composite.Pool.Count);
    SetLength(PavedApron,Composite.Pool.Count);
    for I:=0 to Composite.VertexCount-1 do
    begin
      M:=Composite.MatIdOf(I);
      if M=GROUND_MAT_ASPHALT then HasArea:=True;
      if M=GROUND_MAT_PAVEMENT then HasPaved:=True;
      if M=GROUND_MAT_GRAVEL then HasGravel:=True;
      PoolIndex:=Composite.Verts[I].PoolIdx;
      if not IsRibbonMaterial(M) or (Composite.OsmIdOf(I)=ROAD_CURB_OWNER) then begin
        RoadAt[PoolIndex]:=-1;Continue;
      end;
      Id:=Owners[I];
      if Id=0 then Continue;
      if RoadAt[PoolIndex]=0 then RoadAt[PoolIndex]:=I+1
      else if (RoadAt[PoolIndex]>0) and (Owners[RoadAt[PoolIndex]-1]<>Id) then RoadAt[PoolIndex]:=-2;
      if not Ways.TryGetValue(Id,W) then
      begin
        W:=Default(TWayInfo); W.Width:=6;W.FirstSegment:=-1;
        W.MinUV:=1e20; W.MaxUV:=-1e20;
      end;
      UV:=Composite.UVOf(I);
      Junction:=UV.X<ROAD_JUNCTION_UV_SHIFT*0.5;
      if Junction then begin
        UV.X-=ROAD_JUNCTION_UV_SHIFT;
        { A junction polygon is cut across the underlying tessellation.
          All triangles touching it, including small slivers whose end
          vertices almost coincide, must agree on the material frame. }
        if (M>=24) and (M<=27) then PavedApron[PoolIndex]:=True
      end;
      W.MinUV:=Min(W.MinUV,UV.X); W.MaxUV:=Max(W.MaxUV,UV.X);
      W.MatId:=M;
      Ways.AddOrSetValue(Id,W);
    end;
    // Separate loop: do not mutate a dictionary while enumerating it.
    SetLength(Keys,Ways.Count); K:=0;
    for Pair in Ways do begin Keys[K]:=Pair.Key; Inc(K) end;
    for K:=0 to High(Keys) do
    begin
      Id:=Keys[K]; W:=Ways[Id];
      if W.MatId=0 then Continue;
      W.Width:=EnsureRange(W.Width,0.1,200.0);
      if W.Surface.UVScale<=0 then
      begin
        // Backwards-compatible reconstruction of the legacy four-lane UV
        // slice. Counts beyond the old 2-per-side clamp use road width.
        F:=EnsureRange(Round((0.5-W.MinUV+0.0125)*4),0,2);
        B:=EnsureRange(Round((W.MaxUV-0.5+0.0125)*4),0,2);
        if F+B=0 then begin F:=1; B:=1 end;
        N:=F+B;
        if (N=4) and (W.Width>14) then
        begin N:=Max(4,Round(W.Width/3.25)); F:=(N+1) div 2; B:=N-F end;
        W.Surface.ForwardLanes:=F; W.Surface.BackwardLanes:=B;
        W.Surface.UVMin:=0.5-Min(F,2)*0.25+0.0125;
        W.Surface.UVMax:=0.5+Min(B,2)*0.25-0.0125;
        W.Surface.UVScale:=ROAD_UV_SCALE_Y_ASPHALT;
        W.Surface.Marked:=Ord(W.MatId<=25);
        if W.MatId in [GROUND_MAT_ROAD_DIRT,GROUND_MAT_ROAD_SAND] then begin
          W.Surface.UVMin:=0;W.Surface.UVMax:=1;W.Surface.UVScale:=ROAD_UV_SCALE_Y_DIRT;
        end;
      end;
      { Old caches retain the dirt/sand bucket even without detailed profiles.
        Do not reinterpret explicit pavement or overwrite the saved tile. }
      if W.Surface.Asphalt in [ROAD_SURFACE_UNKNOWN,ROAD_SURFACE_OTHER] then begin
        if W.MatId=GROUND_MAT_ROAD_DIRT then W.Surface.Asphalt:=ROAD_SURFACE_DIRT
        else if W.MatId=GROUND_MAT_ROAD_SAND then W.Surface.Asphalt:=ROAD_SURFACE_SAND;
      end;
      // Old carriageway profiles stored concrete as "other", but its 12 m
      // UV scale distinguishes it from stone/dirt/sand (6 m) and wood (4 m).
      // Footways/cycleways override UV scale: never infer their material here.
      if (W.MatId<=GROUND_MAT_ROAD_SERVICE) and
         (W.Surface.Asphalt=ROAD_SURFACE_OTHER) and
         (Abs(W.Surface.UVScale-ROAD_UV_SCALE_Y_CONCRETE)<0.001) then
        W.Surface.Asphalt:=ROAD_SURFACE_CONCRETE;
      { Timber and block paving have independent projections. They do
        not need an asphalt page or an inferred concrete curb. }
      if ((W.MatId=GROUND_MAT_ROAD_FOOTWAY) and (W.Surface.Asphalt=ROAD_SURFACE_WOOD)) or
         ((W.MatId in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_CYCLEWAY]) and
          (W.Surface.Asphalt=ROAD_SURFACE_PAVERS)) then begin
        Ways[Id]:=W;Continue;
      end;
      // Sidewalk ribbons retain procedural asphalt, including legacy
      // footway profiles classified as dirt or paving. Keep old atlas data
      // intact so the legacy material switch still works. Explicit concrete
      // now retains its own material on sidewalks too.
      if (W.MatId=GROUND_MAT_ROAD_FOOTWAY) and
         (W.Surface.Asphalt<>ROAD_SURFACE_CONCRETE) and
         (RoadUnpavedKind(W.Surface.Asphalt)=0) then W.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;
      if W.MatId in [28,29] then
      begin
        if W.Surface.Asphalt=ROAD_SURFACE_OTHER then begin Ways[Id]:=W; Continue end;
        // No car wheel wear or default lane lines on pedestrian ribbons.
        // Explicit edge paint also applies to paved sports tracks mapped
        // as footway/path, independently of their OSM highway class.
        W.Surface.ForwardLanes:=Ord(W.MatId<>GROUND_MAT_ROAD_FOOTWAY); W.Surface.BackwardLanes:=0;
        W.Surface.UVMin:=0; W.Surface.UVMax:=1;
        if (W.Surface.Marked and ROAD_STYLE_EDGE_ONLY)=0 then W.Surface.Marked:=0;
        if W.MatId=28 then W.Surface.UVScale:=ROAD_UV_SCALE_Y_FOOTWAY
        else W.Surface.UVScale:=ROAD_UV_SCALE_Y_CYCLEWAY;
      end;
      N:=0;
      if W.MatId<=27 then N:=W.Surface.ForwardLanes+W.Surface.BackwardLanes;
      Unpaved:=RoadUnpavedKind(W.Surface.Asphalt);
      if Unpaved>0 then begin N:=0;W.Surface.Marked:=0 end;
      if (Unpaved>0) or (W.Surface.Asphalt in [ROAD_SURFACE_UNKNOWN,ROAD_SURFACE_ASPHALT]) then
        HasRibbonBorders:=True;
      { A lane gain splits a roundabout into OSM ways. Use one asphalt
        seed for the entire station chart. Its origin varies per ring.
        Keep the real owner for traffic, land edges and water. }
      ProfileId:=Id;
      if W.Roundabout then ProfileId:=-1;
      if W.Surface.Asphalt<>ROAD_SURFACE_OTHER then
        W.Handle:=RoadMaterialRegister(ProfileId,W.Width,N,W.Surface.Layout,W.Seed,
          W.Surface.Condition,W.Surface.Asphalt=ROAD_SURFACE_CONCRETE,Unpaved);
      Ways[Id]:=W;
    end;

    SetLength(Coord,Composite.VertexCount*4);
    SetLength(Style,Composite.VertexCount*4);
    DirtCount:=0;JoinCount:=0;HasDirtCuts:=False;HasDirtPatch:=False;
    if HasRibbonBorders then LandSamples:=EdgeLandSamples(Composite,Owners,GeometryOffset);
    for I:=0 to Composite.VertexCount-1 do
    begin
      M:=Composite.MatIdOf(I);P:=Composite.PositionOf(I)+GeometryOffset;
      // Existing road buckets preserve highway class even in old tile caches.
      // Keep the marking bit separate: bit 0 = markings, higher bits = grain.
      // Unknown-owner junctions inherit their road class without gaining lines.
      if (M>=24) and (M<=29) then Style[I*4+2]:=2*(M-23);
      if Composite.OsmIdOf(I)=ROAD_CURB_OWNER then
      begin
        UV:=Composite.UVOf(I);
        Coord[I*4]:=UV.X; Coord[I*4+1]:=UV.Y;
        Coord[I*4+2]:=1; Coord[I*4+3]:=-2;
        Continue;
      end;
      if (M=GROUND_MAT_PAVEMENT) and (Composite.OsmIdOf(I)=ROAD_LANDING_OWNER) then
      begin
        { No road pages. A sub-integer marks the local metre frame for
          the warning strip. Apron contact still uses X and Y. }
        Coord[I*4+3]:=-0.25;
        Continue;
      end;
      if M=GROUND_MAT_ASPHALT then
      begin
        // Flat areas have no lane direction. Use world Z/X, matching their
        // existing V/U tangent frame; negative handle selects 2D page lookup.
        Coord[I*4]:=P.Z; Coord[I*4+1]:=P.X;
        Coord[I*4+2]:=16; Coord[I*4+3]:=-1;
        Style[I*4+2]:=16*AreaCondition;
        if (Parking<>nil)and Parking.Project(Composite.PositionOf(I)+LocalOffset,Owners[I],UV) then begin
          if PaintCount=Length(Paint) then SetLength(Paint,Max(128,PaintCount*2));
          Paint[PaintCount].Index:=I*4;
          Paint[PaintCount].UV:=UV;
          Inc(PaintCount);
        end;
        Continue;
      end;
      if not IsRibbonMaterial(M) or (Composite.OsmIdOf(I)=ROAD_CURB_OWNER) then Continue;
      Id:=Owners[I];
      if (Id=0) or not Ways.TryGetValue(Id,W) then
      begin
        if M in [GROUND_MAT_ROAD_DIRT,GROUND_MAT_ROAD_SAND] then Continue;
        // Untagged junction fill: plain asphalt, never spurious lane lines.
        Coord[I*4]:=P.Z; Coord[I*4+1]:=P.X; Coord[I*4+2]:=16; Coord[I*4+3]:=-1;
        Continue;
      end;
      if W.Surface.Asphalt=ROAD_SURFACE_OTHER then Continue;
      UV:=Composite.UVOf(I);
      Junction:=UV.X<ROAD_JUNCTION_UV_SHIFT*0.5;
      if Junction then UV.X-=ROAD_JUNCTION_UV_SHIFT;
      if (M in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) and
         (W.Surface.Asphalt=ROAD_SURFACE_PAVERS) then begin
        { Keep the world frame through ground intersections. On a bridge
          use one heading for the span, including the opposite carriageway.
          Integer multiples of 1/64 retain the 4096 m wrap of the shader. }
        Coord[I*4+1]:=1;
        if W.Bridge and (Model<>nil) and (W.FirstSegment>=0) then begin
          Seg:=Model.RoadSegs[W.FirstSegment];
          DX:=(Seg.X1-Seg.X0)*EastScale;DZ:=Seg.Z1-Seg.Z0;
          Along:=Hypot(DX,DZ);
          if Along>0.01 then begin
            DX:=Round(DX*64/Along)/64;DZ:=Round(DZ*64/Along)/64;
            if (DZ<0) or ((DZ=0) and (DX<0)) then begin DX:=-DX;DZ:=-DZ end;
            Coord[I*4]:=DX;Coord[I*4+1]:=DZ
          end
        end;
        Style[I*4+2]:=ROAD_STYLE_SETTS;
        Continue
      end;
      if (M in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]) and
         (W.Surface.Asphalt=ROAD_SURFACE_PAVERS) then begin
        { A UV rim would draw a dirty arc straight across a fork.
          Ignore the rim unless two endpoints share an actual land edge. }
        HasPavers:=True;
        Style[I*4]:=16;Style[I*4+1]:=16;
        Coord[I*4]:=16;Coord[I*4+1]:=16;
        Style[I*4+2]:=ROAD_STYLE_PAVERS;
        Continue;
      end;
      if (M=GROUND_MAT_ROAD_FOOTWAY) and (W.Surface.Asphalt=ROAD_SURFACE_WOOD) then begin
        Coord[I*4]:=UV.Y*ROAD_UV_SCALE_Y_FOOTWAY;
        Coord[I*4+1]:=(UV.X-0.5)*W.Width;
        Style[I*4+2]:=ROAD_STYLE_WOOD;
        Style[I*4+3]:=Id and 255;
        Continue;
      end;
      Span:=W.Surface.UVMax-W.Surface.UVMin;
      if Span<=0.001 then Continue;
      ActualWidth:=W.Width;
      if (W.Surface.WidthStart>0) and (Model<>nil) then begin
        LocalP:=P-TileOrigin;LocalP.X:=LocalP.X/EastScale;
        SegmentIndex:=W.FirstSegment;BestDistance:=1e30;
        while SegmentIndex>=0 do begin
          Seg:=Model.RoadSegs[SegmentIndex];DX:=Seg.X1-Seg.X0;DZ:=Seg.Z1-Seg.Z0;
          Along:=EnsureRange(((LocalP.X-Seg.X0)*DX+(LocalP.Z-Seg.Z0)*DZ)/Max(0.0001,DX*DX+DZ*DZ),0,1);
          Distance:=Sqr(LocalP.X-Seg.X0-DX*Along)+Sqr(LocalP.Z-Seg.Z0-DZ*Along);
          if Distance<BestDistance then begin
            BestDistance:=Distance;ActualWidth:=RoadWidthAt(Seg.Surface,Seg.Width,Along);
          end;
          SegmentIndex:=NextSegment[SegmentIndex];
        end;
      end;
      T:=((UV.X-W.Surface.UVMin)/Span-0.5)*ActualWidth;
      S:=UV.Y*W.Surface.UVScale;
      Coord[I*4]:=S; Coord[I*4+1]:=T;
      Coord[I*4+2]:=ActualWidth; Coord[I*4+3]:=W.Handle;
      { Profile ids are rounded on CPU and GPU. A fractional quarter
        interpolates the blend to an adjacent ribbon without a new stream. }
      PoolIndex:=Composite.Verts[I].PoolIdx;
      if (W.Handle>0) and
        (((RoadAt[PoolIndex]=-2) and
          ((PoolIndex>=Length(Composite.CurbFoot)) or not Composite.CurbFoot[PoolIndex])) or
         ((M>=24) and (M<=27) and PavedApron[PoolIndex] and
          (RoadUnpavedKind(W.Surface.Asphalt)=0) and
          (W.Surface.Asphalt<>ROAD_SURFACE_CONCRETE))) then
        Coord[I*4+3]+=0.25;
      Style[I*4]:=W.Surface.ForwardLanes;
      Style[I*4+1]:=W.Surface.BackwardLanes;
      Style[I*4+2]:=W.Surface.Marked+2*(M-23)+16*W.Surface.Condition;
      if Junction then Style[I*4+2]:=2*(M-23)+16*W.Surface.Condition;
      if W.Surface.Asphalt=ROAD_SURFACE_CONCRETE then
        Style[I*4+2]:=Style[I*4+2]+ROAD_STYLE_CONCRETE;
      Unpaved:=RoadUnpavedKind(W.Surface.Asphalt);
      if (Unpaved=0) and (W.Surface.Asphalt<>ROAD_SURFACE_CONCRETE) and not Junction and
         ((M<>GROUND_MAT_ROAD_FOOTWAY) or ((W.Surface.Marked and ROAD_STYLE_EDGE_ONLY)<>0)) and
         not W.Bridge then
        for K:=0 to 1 do begin
          { Fractions below 0.5 carry the actual verge on each side.
            The public lane counts and the GPU material page keys stay integral. }
          RI:=LandAt(LandSamples,Id,K,UV.Y,-1,24/Max(0.01,W.Surface.UVScale));
          { A hard contact has its own code outside the loose materials.
            Do not feed interpolated material numbers into the grass shader. }
          if RI=LAND_RAISED_CURB then Style[I*4+K]+=30/64
          else if IsLooseLand(RI) then Style[I*4+K]+=(RI+1)/64;
        end;
      { The baked union often reuses a short way's owner for an entire
        boulevard. Use the actual pair of inside borders, including over a
        side-road apron. Do not turn the other lane lines back on there.
        Negative fraction stores [-26,26] m around a +32 bias. }
      if Median.Active and (W.Handle>0) and (Unpaved=0) and (M in [24..27])
         and (W.Surface.ForwardLanes>=3) and (W.Surface.BackwardLanes=0)
         and (W.Surface.Marked=1) and (W.CoveredPitch=0) and not W.Roundabout
         and Median.Paint(W.Layer,(P.X-TileOrigin.X)/EastScale,P.Z-TileOrigin.Z,ToMedian) then
        Style[I*4]:=W.Surface.ForwardLanes-(32+ToMedian)/128;
      if Unpaved>0 then begin
        { A junction has a texture frame but no ribbon margins. Keep its
          banks empty until we find real land edges in PrepareAreaBorders. }
        Style[I*4+2]:=16*W.Surface.Condition+ROAD_STYLE_UNPAVED*Unpaved;
        if Junction then begin
          Style[I*4+2]+=ROAD_STYLE_JUNCTION;
          Style[I*4]:=0;Style[I*4+1]:=0;
          if W.Bridge then Style[I*4]:=-1 { exclude bridge decks }
          else HasDirtPatch:=True;
        end else begin
          Style[I*4]:=LandAt(LandSamples,Id,0,UV.Y);
          Style[I*4+1]:=LandAt(LandSamples,Id,1,UV.Y);
        end;
        if not W.Bridge then begin
          if DirtCount=Length(Dirt) then SetLength(Dirt,Max(128,DirtCount*2));
          Dirt[DirtCount].Index:=I;
          Dirt[DirtCount].Bank:=RoadAt[PoolIndex]=-1;
          Dirt[DirtCount].Patch:=Junction;
          Inc(DirtCount);
        end;
      end;
      { Negative seed marks a covered deck. 8 bits for pitch + the original
        16 bit pavement seed are exact in a Single. No extra vertex stream.
        Keep the axial coordinate used by both the fixtures and the paint. }
      if (W.CoveredPitch>0) and (M in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE])
         and not Junction and (Style[I*4+2]<ROAD_STYLE_UNPAVED) then
        Style[I*4+3]:=-(W.Seed+W.CoveredPitch*65536)
      else
        Style[I*4+3]:=W.Seed;
    end;
    { Reuse the welded-vertex lookup. A fork cut by the generator has
      its own UV frame even when the owner is the same on both sides.
      Remember every pool point incident on the patch, in either order. }
    for K:=0 to DirtCount-1 do begin
      PoolIndex:=Composite.Verts[Dirt[K].Index].PoolIdx;
      if Dirt[K].Patch then RoadAt[PoolIndex]:=SharedTrailPatch
      else if RoadAt[PoolIndex]<>SharedTrailPatch then RoadAt[PoolIndex]:=0;
    end;
    for K:=0 to DirtCount-1 do begin
      I:=Dirt[K].Index;PoolIndex:=Composite.Verts[I].PoolIdx;
      if RoadAt[PoolIndex]=SharedTrailPatch then Continue;
      RI:=RoadAt[PoolIndex]-1;
      if RI<0 then RoadAt[PoolIndex]:=I+1
      else if Owners[RI]<>Owners[I] then begin
        AddContact(I,RI); AddContact(RI,I);
      end;
    end;
    for K:=0 to DirtCount-1 do begin
      if not Dirt[K].Patch then SetDirtReach(K);
      I:=Dirt[K].Index;
      { Both copies of a seam use the same world-space aggregate. Only
        the interior carries the junction flag. An approaching ribbon
        keeps its own bank and fades the blend towards its next section. }
      if (RoadAt[Composite.Verts[I].PoolIdx]=SharedTrailPatch) and
         (Coord[I*4+3]>0.5) then
        Coord[I*4+3]:=Round(Coord[I*4+3])+0.25;
    end;
    Joins:=nil;Dirt:=nil;
    RoadAt:=nil;
    { An asphalt field spans many triangles but few 16 m rows. Avoid
      allocating a registration key and taking the global road lock per
      triangle. Only positive handles are cached for this preparation. }
    FillChar(AreaRows,SizeOf(AreaRows),0);
    if HasDirtPatch then PrepareAreaBorders(Composite,ROAD_STYLE_JUNCTION,Style,Coord);
    if HasArea then PrepareAreaBorders(Composite,GROUND_MAT_ASPHALT,Style,Coord);
    if HasGravel then PrepareAreaBorders(Composite,GROUND_MAT_GRAVEL,Style,Coord);
    if HasPaved then PrepareAreaBorders(Composite,GROUND_MAT_PAVEMENT,Style,Coord);
    if HasPavers then PrepareAreaBorders(Composite,ROAD_STYLE_PAVERS,Style,Coord);
    // Cover every page intersected by a triangle, including pages with no
    // original vertex inside. Clip its edges in s so priority bounds follow
    // the actual page footprint, even on long triangles.
    for Tri:=0 to Composite.TriangleCount-1 do
    begin
      V0:=Indices[Tri*3]; Profile:=Round(Coord[V0*4+3]);
      if (Profile=0) and (Coord[V0*4+3]=-0.25) then begin
        V1:=Indices[Tri*3+1];V2:=Indices[Tri*3+2];
        if (Coord[V1*4+3]=-0.25) and (Coord[V2*4+3]=-0.25) then begin
          if LandingCount=Length(LandingFaces) then
            SetLength(LandingFaces,LandingCount*2+16);
          LandingFaces[LandingCount]:=Tri;Inc(LandingCount);
        end;
        Continue;
      end;
      if HasDirtCuts and (Style[V0*4+2]>=ROAD_STYLE_UNPAVED) then begin
        V1:=Indices[Tri*3+1];V2:=Indices[Tri*3+2];
        LimitDirtCut(V0,V1,V2);LimitDirtCut(V1,V2,V0);LimitDirtCut(V2,V0,V1);
      end;
      if (Coord[V0*4+2]>=1) and (Style[V0*4+2]<ROAD_STYLE_UNPAVED) and
         (Style[V0*4+3]>-65536) then begin
        V1:=Indices[Tri*3+1];V2:=Indices[Tri*3+2];
        Puddles.Triangle(Composite.PositionOf(V0)+GeometryOffset,
          Composite.PositionOf(V1)+GeometryOffset,Composite.PositionOf(V2)+GeometryOffset,
          Composite.NormalOf(V0),Composite.NormalOf(V1),Composite.NormalOf(V2),
          Vector4(Coord[V0*4],Coord[V0*4+1],Coord[V0*4+2],Coord[V0*4+3]),
          Vector4(Coord[V1*4],Coord[V1*4+1],Coord[V1*4+2],Coord[V1*4+3]),
          Vector4(Coord[V2*4],Coord[V2*4+1],Coord[V2*4+2],Coord[V2*4+3]),
          Vector4(Style[V0*4],Style[V0*4+1],Style[V0*4+2],Style[V0*4+3]));
      end;
      if (Profile<>-1) and not RoadProfileHasPages(Profile) then Continue;
      if Profile<0 then
      begin
        V1:=Indices[Tri*3+1]; V2:=Indices[Tri*3+2];
        if (Coord[V1*4+3]>=0) or (Coord[V2*4+3]>=0) then Continue;
        AreaA:=Composite.PositionOf(V0)+GeometryOffset;AreaB:=Composite.PositionOf(V1)+GeometryOffset;
        AreaC:=Composite.PositionOf(V2)+GeometryOffset;
        MinS:=Min(AreaA.Z,Min(AreaB.Z,AreaC.Z)); MaxS:=Max(AreaA.Z,Max(AreaB.Z,AreaC.Z));
        MinT:=Min(AreaA.X,Min(AreaB.X,AreaC.X)); MaxT:=Max(AreaA.X,Max(AreaB.X,AreaC.X));
        if (MaxS-MinS>16384) or (MaxT-MinT>16384) then Continue;
        for AreaRow:=Floor(MinT/16) to Floor(MaxT/16) do
        begin
          AreaSlot:=AreaRow and High(AreaRows);
          Wear:=Round(Style[V0*4+2]) div 16;
          with AreaRows[AreaSlot] do begin
            if (Handle=0) or (Row<>AreaRow) or (Condition<>Wear) then begin
              Handle:=RoadMaterialRegisterArea(AreaRow,Wear);
              Row:=AreaRow;
              Condition:=Wear;
            end;
            Profile:=Handle;
          end;
          if Profile=0 then Continue;
          for Block:=Floor(MinS/16) to Floor(MaxS/16) do
            if OverlapsCell(AreaA,AreaB,AreaC,AreaRow*16,Block*16,(AreaRow+1)*16,(Block+1)*16) then
            begin
              RequestPoint(Profile,Block,Vector3(Max(MinT,AreaRow*16),0,Max(MinS,Block*16)));
              RequestPoint(Profile,Block,Vector3(Min(MaxT,(AreaRow+1)*16),0,Min(MaxS,(Block+1)*16)));
            end;
        end;
        Continue;
      end;
      MinS:=Coord[V0*4]; MaxS:=MinS;
      for E:=1 to 2 do
      begin
        V1:=Indices[Tri*3+E];
        if Round(Coord[V1*4+3])<>Profile then Profile:=0;
        MinS:=Min(MinS,Coord[V1*4]); MaxS:=Max(MaxS,Coord[V1*4]);
      end;
      if (Profile=0) or (MaxS-MinS>16384) then Continue;
      for Block:=Floor(MinS/16) to Floor(MaxS/16) do
        for E:=0 to 2 do
        begin
          V0:=Indices[Tri*3+E]; V1:=Indices[Tri*3+(E+1) mod 3];
          S0:=Coord[V0*4]; S1:=Coord[V1*4]; DS:=S1-S0;
          if Abs(DS)<1e-6 then
          begin
            if (S0<Block*16) or (S0>(Block+1)*16) then Continue;
            Lo:=0; Hi:=1;
          end else
          begin
            Lo:=(Block*16-S0)/DS; Hi:=((Block+1)*16-S0)/DS;
            if Lo>Hi then begin T:=Lo; Lo:=Hi; Hi:=T end;
            Lo:=Max(0.0,Lo); Hi:=Min(1.0,Hi);
            if Lo>Hi then Continue;
          end;
          EdgeStart:=Composite.PositionOf(V0)+GeometryOffset;EdgeEnd:=Composite.PositionOf(V1)+GeometryOffset;
          RequestPoint(Profile,Block,EdgeStart+(EdgeEnd-EdgeStart)*Lo);
          RequestPoint(Profile,Block,EdgeStart+(EdgeEnd-EdgeStart)*Hi);
        end;
    end;
    SetLength(Requests,RequestCount);
    if HasPaved then
      CalculateApron(Composite,Model,TileOrigin,GeometryOffset,EastScale,Coord);
    Result:=TPreparedRoadSurface.Create;
    Result.Verges:=BakeVergeDistances(Composite,Coord,Style,Result.GrassEdges);
    FitLandingStrips(Composite,LandingFaces,LandingCount,Coord);
    { Area vertices always have (width,handle)=(16,-1). Reuse those two
      constants only after paging, border and puddle calculations. The vertex
      shader restores the pair before any fragment shading. }
    for K:=0 to PaintCount-1 do begin
      I:=Paint[K].Index;
      Coord[I+2]:=Paint[K].UV.X-2048;
      Coord[I+3]:=Paint[K].UV.Y;
    end;
    Result.Coord:=Coord;Result.Style:=Style;Result.Requests:=Requests;Result.Puddles:=Puddles.Sites;
  finally Parking.Free;Puddles.Free;RequestsByKey.Free; Ways.Free end;
end;

procedure TPreparedRoadSurface.CompactForUpload;
begin
  if not UseAttributeRuns then Exit;
  FCoordRuns.Pack(Coord,4);
  FStyleRuns.Pack(Style,4);
end;

procedure TPreparedRoadSurface.Attach(Geo:TIndexedFaceSetNode;Consume:Boolean);
var A:TRoadCoordAttribute;SA:TStaticFloatAttribute;
begin
  if Geo=nil then Exit;
  A:=TRoadCoordAttribute.Create;
  A.NameField:='roadCoord';A.NumComponents:=4;
  A.Attach(FCoordRuns,Coord,Consume);
  SA:=TStaticFloatAttribute.Create;
  SA.NameField:='roadStyle';SA.NumComponents:=4;
  SA.Attach(FStyleRuns,Style,Consume);
  Geo.FdAttrib.Add(A);Geo.FdAttrib.Add(SA);
  A.Publish(Requests);RegisterRoadPuddles(Geo,Puddles);
end;

procedure AttachRoadSurface(Geo:TIndexedFaceSetNode;Composite:TGroundCompositeMesh;
  Model:TTileModel;const TileOrigin:TVector3;EastScale:Single;AreaCondition:Integer);
var Prepared:TPreparedRoadSurface;
begin
  if(Geo=nil)or(Composite=nil)then Exit;
  Prepared:=PrepareRoadSurface(Composite,Model,TileOrigin,TVector3.Zero,EastScale,AreaCondition);
  try Prepared.Attach(Geo,True) finally Prepared.Free end;
end;

end.

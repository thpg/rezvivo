unit Osm3dGeomSteps;
{$mode objfpc}{$H+}

{ Real treads and risers, baked once after road draping. The sloping road
  underneath remains the filled foundation, not a second visible surface.
  Geometry, shadows and GPU contact queries use the same triangles. }
interface
uses Osm3dOsmData, Osm3dGeoMath, Osm3dGeomTerrain, Osm3dGroundComposite,
  Osm3dGeomRoads,Osm3dWalkFittings;
function IsStairWay(W:TOSMWay):Boolean;
function AppendStairWays(D:TOSMDataset; P:TLocalProjection;
  S:TTerrainSampler; C:TGroundCompositeMesh):Integer; overload;
function AppendStairWays(D:TOSMDataset; P:TLocalProjection;
  S:TTerrainSampler; C:TGroundCompositeMesh; const Ribbons:TStairRibbons;
  Details:PWalkFittings=nil):Integer; overload;

implementation
uses SysUtils,Math,Generics.Collections,CastleVectors,Osm3dGeomRoadJoints,Osm3dGeomMesh;

function IsStairWay(W:TOSMWay):Boolean;
begin
  Result:=(W<>nil) and OsmWayHasSteps(W.Tags);
end;

{ Standalone mesh tools have no road pass. The game passes the actual
  footprint from BuildAll, including constrained junctions and shoulders. }
function AppendStairWays(D:TOSMDataset; P:TLocalProjection;
  S:TTerrainSampler; C:TGroundCompositeMesh):Integer;
var W:TOSMWay;N:TOSMNode;I,K:Integer;V:TVector3;Params:TRoadParams;
  Center:TRibbonVertexArray;Ribbons:TStairRibbons;Stats:TPolylineStats;
begin
  Result:=0;if (D=nil) or (P=nil) or (S=nil) or (C=nil) then Exit;
  Ribbons:=nil;
  for W in D.Ways.Values do begin
    if not IsStairWay(W) or OsmWayIsBridge(W.Tags) or OsmWayIsTunnel(W.Tags) then Continue;
    SetLength(Center,Length(W.NodeRefs));K:=0;
    for I:=0 to High(W.NodeRefs) do begin
      N:=D.FindNode(W.NodeRefs[I]);if N=nil then begin K:=0;Break end;
      V:=NodePlanePos(D,N,P);
      if (K>0) and (Hypot(V.X-Center[K-1].X,V.Z-Center[K-1].Z)<0.001) then Continue;
      Center[K].X:=V.X;Center[K].Z:=V.Z;Inc(K);
    end;
    if K<2 then Continue;
    SetLength(Center,K);ComputeRibbonAccumLen(Center);
    Params:=TRoadBuilder.ParseRoadParams(W.Tags);
    K:=Length(Ribbons);SetLength(Ribbons,K+1);Ribbons[K].Way:=W;
    BuildSmoothRibbonEdges(Center,EnsureRange(Params.Width,0.5,15)*0.5,Ribbons[K].Edges,Stats);
  end;
  Result:=AppendStairWays(D,P,S,C,Ribbons);
end;

type
  TFaceList=specialize TList<Integer>;
  TFlightIndex=specialize TDictionary<Int64,Integer>;
  TRampBand=record
    Found:Boolean;
    Bottom,Top:Single;
  end;
  TStepFace=(sfTread,sfRiser,sfLeft,sfRight);
  TSection=record
    Left,Right:TVector3;
    Station,Floor:Double;
  end;

function BuildFlight(W:TOSMWay;const Edges:TRibbonEdgePointArray;
  P:TLocalProjection;S:TTerrainSampler;Ground,Tmp:TGroundCompositeMesh;
  Faces:TFaceList;Details:PWalkFittings):Boolean;
const
  TreadSkin=0.009; { separation from the filled ramp in metres }
  EndOverlap=0.004;
var
  Guide,Cuts:array of TSection;
  Starts:array of Integer;
  Bands:array of TRampBand;
  Entry,Finish:Double;
  I,J,K,Count,Valid,Used:Integer;
  Total,Rise,Width,H,LowH,AlongA,AlongB,Previous:Double;
  Params:TRoadParams;
  UVScale:Single;
  Ascending:Boolean;
  procedure Quad(Face:TStepFace;const A,B,C,D:TVector3);
  var V:TMeshVertex;Normal,N2:TVector3;Base:array[0..3] of Integer;
    HaveA,HaveB:Boolean;
    function Vert(const P:TVector3;Corner:Integer):Integer;
    var U,Along:Single;
    begin
      V.Position:=P;V.Normal:=Normal;
      case Face of
        sfTread: begin
          U:=Ord(Corner>=2);
          if Corner in [1,2] then Along:=AlongB else Along:=AlongA;
        end;
        sfRiser: begin
          U:=Ord((Corner in [0,3])=Ascending);
          Along:=AlongA+(P.Y-LowH);
        end;
        sfLeft,sfRight: begin
          U:=(H-P.Y)/Max(Width*2,H-LowH+0.04);
          if (Corner in [1,2])=(Face=sfLeft) then Along:=AlongB else Along:=AlongA;
        end;
      end;
      V.UV:=Vector2(U,Along/UVScale);
      V.OsmId:=W.Id;Result:=Tmp.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);
    end;
  begin
    Normal:=TVector3.CrossProduct(B-A,C-A);
    N2:=TVector3.CrossProduct(C-A,D-A);
    HaveA:=Normal.Length>1e-8;HaveB:=N2.Length>1e-8;
    { At a bevel only the outside corner advances. Keep the one real
      triangle without an inverted or zero-area partner. }
    if Face=sfTread then begin HaveA:=Normal.Y>1e-8;HaveB:=N2.Y>1e-8 end;
    if not (HaveA or HaveB) then Exit;
    if not HaveA then Normal:=N2;
    Normal:=Normal.Normalize;
    Base[0]:=Vert(A,0);Base[2]:=Vert(C,2);
    if HaveA then begin Base[1]:=Vert(B,1);Tmp.AppendTriangle(Base[0],Base[1],Base[2]) end;
    if HaveB then begin Base[3]:=Vert(D,3);Tmp.AppendTriangle(Base[0],Base[2],Base[3]) end;
  end;
  function AtHeight(const V:TVector3;Y:Single):TVector3;
  begin Result:=V;Result.Y:=Y end;
  function ReadGuide:Boolean;
  var I:Integer;A,B,Mid,Prev:TVector3;Len:Double;
  begin
    Result:=False;Valid:=0;Total:=0;Rise:=0;Prev:=Vector3(0,0,0);
    SetLength(Guide,Length(Edges));
    for I:=0 to High(Edges) do begin
      A:=Vector3(Edges[I].Left.X,0,Edges[I].Left.Z);
      B:=Vector3(Edges[I].Right.X,0,Edges[I].Right.Z);
      Mid:=(A+B)*0.5;
      Mid.Y:=S.SampleAtXZ(P,Mid.X,Mid.Z);
      if Valid>0 then begin
        Len:=Hypot(Mid.X-Prev.X,Mid.Z-Prev.Z);
        if Len<0.001 then Continue;
        Total+=Len;Rise+=Abs(Mid.Y-Prev.Y);
      end;
      Guide[Valid].Left:=A;Guide[Valid].Right:=B;
      Guide[Valid].Station:=Total;Guide[Valid].Floor:=Mid.Y;
      Prev:=Mid;Inc(Valid);
    end;
    Result:=(Valid>=2) and (Total>=0.25);
  end;
  { A hillside sample can be almost flat under a stair joining two
    decks. Count the risers from the finished ramp, the same surface
    which supports the treads. Use both sides of each section; a crossfall
    is not extra longitudinal rise. A clipped flight may not own its ends. }
  procedure ReadDrapedProfile;
  var Heights:array of TRampBand;
      F,J,L,R,M,Idx,Previous:Integer;
      X,Y,Low,HighY,Delta:Double;
  begin
    if Faces.Count=0 then Exit;
    Heights:=nil;SetLength(Heights,Valid);
    for F in Faces do for J:=0 to 2 do begin
      Idx:=Ground.Indices[F+J];X:=Ground.UVOf(Idx).Y*UVScale;
      Y:=Ground.PositionOf(Idx).Y;
      L:=0;R:=Valid-1;
      while L<R do begin
        M:=(L+R) div 2;
        if Guide[M].Station<X-0.025 then L:=M+1 else R:=M
      end;
      if Abs(X-Guide[L].Station)>0.025 then Continue;
      with Heights[L] do if not Found then begin
        Found:=True;Bottom:=Y;Top:=Y
      end else begin
        Bottom:=Min(Bottom,Y);Top:=Max(Top,Y)
      end
    end;
    Previous:=-1;Delta:=0;Low:=MaxDouble;HighY:=-MaxDouble;
    for J:=0 to Valid-1 do if Heights[J].Found then begin
      Y:=0.5*(Heights[J].Bottom+Heights[J].Top);
      Low:=Min(Low,Y);HighY:=Max(HighY,Y);
      if Previous>=0 then Delta+=Abs(Y-Guide[Previous].Floor);
      Guide[J].Floor:=Y;Previous:=J
    end;
    if Heights[0].Found and Heights[Valid-1].Found then Rise:=Delta
    else if Previous>=0 then Rise:=Max(Rise,HighY-Low);
  end;
  procedure DivideGuide;
  var I,G:Integer;T,At:Double;A,B:TSection;
  begin
    { Merge riser positions and the original cross sections in a single
      walk. An interior cut bends the tread without adding a step. }
    SetLength(Cuts,Valid+Count+1);SetLength(Starts,Count+1);
    Cuts[0]:=Guide[0];Starts[0]:=0;Used:=1;G:=1;
    for I:=1 to Count do begin
      At:=Total*I/Count;
      while (G<Valid-1) and (Guide[G].Station<At-0.001) do begin
        Cuts[Used]:=Guide[G];Inc(Used);Inc(G);
      end;
      A:=Guide[G-1];B:=Guide[G];
      if Abs(B.Station-At)<=0.001 then begin
        Cuts[Used]:=B;if G<Valid-1 then Inc(G);
      end else begin
        T:=(At-A.Station)/(B.Station-A.Station);
        Cuts[Used].Left:=A.Left+(B.Left-A.Left)*T;
        Cuts[Used].Right:=A.Right+(B.Right-A.Right)*T;
        Cuts[Used].Station:=At;Cuts[Used].Floor:=A.Floor+(B.Floor-A.Floor)*T;
      end;
      Starts[I]:=Used;Inc(Used);
    end;
    for I:=0 to Used-1 do begin
      Cuts[I].Left.Y:=Cuts[I].Floor-0.04;Cuts[I].Right.Y:=Cuts[I].Floor-0.04;
      Cuts[I].Floor+=TreadSkin;
    end;
  end;
  procedure FitDrapedBase;
  var
    F,I,J,K,First,Last,V0,V1:Integer;
    Run,X0,X1,Y0,Y1,T,Y,Low,HighY:Double;
  begin
    { DrapeComposite has already levelled this surface. It has no separate
      road lift. Clip each foundation edge to the tread interval using the
      original ribbon station. Extrema of the clipped triangle occur at
      its corners or at a crossing of one of these edges. }
    SetLength(Bands,Count);Run:=Total/Count;
    Entry:=MaxDouble;Finish:=MaxDouble;
    for F in Faces do
      for J:=0 to 2 do begin
        V0:=Ground.Indices[F+J];V1:=Ground.Indices[F+(J+1) mod 3];
        X0:=Ground.UVOf(V0).Y*UVScale;X1:=Ground.UVOf(V1).Y*UVScale;
        Y0:=Ground.PositionOf(V0).Y;Y1:=Ground.PositionOf(V1).Y;
        if X1<X0 then begin T:=X0;X0:=X1;X1:=T;T:=Y0;Y0:=Y1;Y1:=T end;
        if (X0<0.025) and (X0>=-0.025) then Entry:=Min(Entry,Y0);
        if Abs(X1-Total)<0.025 then Finish:=Min(Finish,Y1);
        First:=Max(0,Floor((X0-EndOverlap)/Run));
        Last:=Min(Count-1,Floor((X1+EndOverlap)/Run));
        for K:=First to Last do begin
          Low:=Y0;HighY:=Y1;
          if X1-X0>0.00001 then begin
            Y:=(Y1-Y0)/(X1-X0);
            Low+=EnsureRange(K*Run-X0,0.0,X1-X0)*Y;
            HighY+=EnsureRange((K+1)*Run-X1,X0-X1,0.0)*Y;
          end;
          if HighY<Low then begin T:=Low;Low:=HighY;HighY:=T end;
          if not Bands[K].Found then begin
            Bands[K].Found:=True;Bands[K].Bottom:=Low;Bands[K].Top:=HighY;
          end else begin
            Bands[K].Bottom:=Min(Bands[K].Bottom,Low);
            Bands[K].Top:=Max(Bands[K].Top,HighY);
          end;
        end;
      end;
    { Standalone tools and clipped-away endpoints fall back to the
      terrain profile. Close the exposed ends just below the ground. }
    if Entry=MaxDouble then Entry:=Cuts[0].Floor else Entry-=EndOverlap;
    if Finish=MaxDouble then Finish:=Cuts[Used-1].Floor else Finish-=EndOverlap;
    for I:=0 to Count-1 do if Bands[I].Found then
      for J:=Starts[I] to Starts[I+1] do begin
        Cuts[J].Left.Y:=Min(Cuts[J].Left.Y,Bands[I].Bottom-0.025);
        Cuts[J].Right.Y:=Cuts[J].Left.Y;
      end;
  end;
  procedure Riser(const Edge:TSection;FromH,ToH:Double);
  begin
    if Abs(FromH-ToH)<0.0001 then Exit;
    LowH:=Min(FromH,ToH);H:=Max(FromH,ToH);AlongA:=Edge.Station;
    Ascending:=ToH>FromH;
    if Ascending then
      Quad(sfRiser,AtHeight(Edge.Right,LowH),AtHeight(Edge.Left,LowH),
        AtHeight(Edge.Left,H),AtHeight(Edge.Right,H))
    else
      Quad(sfRiser,AtHeight(Edge.Left,LowH),AtHeight(Edge.Right,LowH),
        AtHeight(Edge.Right,H),AtHeight(Edge.Left,H));
  end;
  procedure FitOneRail(RightSide:Boolean);
  var I,J,N:Integer;Base,Hand,Prev,L,R:TVector3;Station,T:Double;
  begin
    { Railing supports are spaced in metres. Four long low treads can
      have many more posts than steps, even with just two OSM nodes. }
    Prev:=Vector3(0,0,0);I:=1;
    N:=Max(1,Ceil(Total/1.36));
    for J:=0 to N do begin
      Station:=Total*J/N;
      while (I<Used-1) and (Cuts[I].Station<Station) do Inc(I);
      T:=EnsureRange((Station-Cuts[I-1].Station)/
        Max(0.00001,Cuts[I].Station-Cuts[I-1].Station),0,1);
      L:=Cuts[I-1].Left+(Cuts[I].Left-Cuts[I-1].Left)*T;
      R:=Cuts[I-1].Right+(Cuts[I].Right-Cuts[I-1].Right)*T;
      if RightSide then Base:=R*0.945+L*0.055
      else Base:=L*0.945+R*0.055;
      Base.Y:=Cuts[I-1].Floor+(Cuts[I].Floor-Cuts[I-1].Floor)*T-0.085;
      Hand:=Base;Hand.Y+=1.02;
      WalkBar(Details^,W.Id,Base,Hand,0.023);
      if J>0 then WalkBar(Details^,W.Id,Prev,Hand,0.026,(J=1) or (J=N));
      Prev:=Hand
    end
  end;
var Level:Double;A,B:TSection;Fit:Boolean;Rail:string;
begin
  Result:=False;
  if not ReadGuide then Exit;
  Params:=TRoadBuilder.ParseRoadParams(W.Tags);
  Width:=EnsureRange(Params.Width,0.5,15)*0.5;
  UVScale:=TRoadBuilder.ClassUVScaleY(Params);
  ReadDrapedProfile;
  if Rise<0.04 then Exit;
  Count:=StrToIntDef(W.Tags.GetLower('step_count'),0);
  if Count<=0 then Count:=Round(Rise/0.16);
  Count:=EnsureRange(Count,1,Min(2048,Max(1,Trunc(Total/0.12))));
  DivideGuide;FitDrapedBase;
  Rail:=W.Tags.GetLower('handrail');
  Fit:=(Details<>nil) and (Count>=4) and (Width>=0.58) and
    (Rail<>'no') and ((Rail='yes') or (Rail='both') or (Rail='left') or
                     (Rail='right') or (W.Tags.GetLower('indoor')='yes'));
  if Fit then begin
    if Rail<>'right' then FitOneRail(False);
    if Rail<>'left' then FitOneRail(True)
  end;
  Previous:=Entry;
  for I:=0 to Count-1 do begin
    K:=Starts[I];
    if Bands[I].Found then Level:=Bands[I].Top+TreadSkin
    else begin
      Level:=Cuts[K].Floor;
      for J:=K+1 to Starts[I+1] do Level:=Max(Level,Cuts[J].Floor);
    end;
    Riser(Cuts[K],Previous,Level);
    Previous:=Level;H:=Level;
    for J:=K to Starts[I+1]-1 do begin
      A:=Cuts[J];B:=Cuts[J+1];
      if Fit and (J=K) then begin
        if Finish>Entry then StairEdge(Details^,W.Id,
          AtHeight(A.Left,H),AtHeight(A.Right,H),AtHeight(B.Left,H),AtHeight(B.Right,H),
          (I=0) or (I=Count-1))
        else StairEdge(Details^,W.Id,
          AtHeight(B.Left,H),AtHeight(B.Right,H),AtHeight(A.Left,H),AtHeight(A.Right,H),
          (I=0) or (I=Count-1))
      end;
      AlongA:=A.Station;AlongB:=B.Station;
      LowH:=Min(A.Left.Y,B.Left.Y);
      Quad(sfTread,AtHeight(A.Left,H),AtHeight(B.Left,H),AtHeight(B.Right,H),AtHeight(A.Right,H));
      Quad(sfLeft,A.Left,B.Left,AtHeight(B.Left,H),AtHeight(A.Left,H));
      Quad(sfRight,B.Right,A.Right,AtHeight(A.Right,H),AtHeight(B.Right,H));
    end;
  end;
  Riser(Cuts[Used-1],Previous,Finish);
  Result:=True;
end;

function AppendStairWays(D:TOSMDataset; P:TLocalProjection;
  S:TTerrainSampler; C:TGroundCompositeMesh; const Ribbons:TStairRibbons;
  Details:PWalkFittings):Integer;
var
  Tmp:TGroundCompositeMesh;
  Base:array of TFaceList;
  Owners:TFlightIndex;
  I,F,V,Idx:Integer;
begin
  Result:=0;
  if (D=nil) or (P=nil) or (S=nil) or (C=nil) or (Length(Ribbons)=0) then Exit;
  { Collect the relevant face indices in one pass for all flights. }
  Base:=nil;Owners:=nil;Tmp:=TGroundCompositeMesh.Create('steps',0.99);
  try
    Owners:=TFlightIndex.Create;
    SetLength(Base,Length(Ribbons));
    for I:=0 to High(Ribbons) do
      if Ribbons[I].Way<>nil then begin
        Owners.Add(Ribbons[I].Way.Id,I);Base[I]:=TFaceList.Create;
      end;
    for I:=0 to C.TriangleCount-1 do begin
      F:=I*3;V:=C.Indices[F];
      if (C.MatIdOf(V)=GROUND_MAT_ROAD_FOOTWAY) and
         Owners.TryGetValue(C.OsmIdOf(V),Idx) then Base[Idx].Add(F);
    end;
    for I:=0 to High(Ribbons) do
      if (Base[I]<>nil) and BuildFlight(Ribbons[I].Way,Ribbons[I].Edges,
        P,S,C,Tmp,Base[I],Details) then Inc(Result);
    C.AppendRawComposite(Tmp);
  finally
    for I:=0 to High(Base) do Base[I].Free;
    Owners.Free;Tmp.Free;
  end;
end;
end.

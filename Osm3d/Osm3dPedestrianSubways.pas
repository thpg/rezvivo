unit Osm3dPedestrianSubways;
{$mode objfpc}{$H+}

{ Build indoor underpass entrances after levelling the street. The
  street landing is sampled on the actual mesh. Only open stair and ramp
  wells remove terrain. A covered passage leaves all surface layers intact. }
interface

uses Osm3dGeoMath,Osm3dOsmData,Osm3dGroundComposite,Osm3dWalkFittings;

function AppendPedestrianSubways(Data:TOSMDataset;Proj:TLocalProjection;
  Ground:TGroundCompositeMesh;Details:PWalkFittings=nil):Integer;

implementation

uses Math,SysUtils,CastleVectors,Osm3dGeomMesh,Osm3dPedestrianLevels,Osm3dSubwayGraph,
  Osm3dGroundSurfaceQuery,Osm3dGeomBridges,Osm3dTunnelClearance;

const
  Up:TVector3=(X:0;Y:1;Z:0);
  Skin=0.005;
type
  TCross=record
    L,C,R,OL,ORight:TVector3
  end;
  TFlightLeg=record
    A,B,Start,Stop:TCross;
    LengthM,Weight:Single;
    Rises:Integer;
  end;

function AtY(const P:TVector3;Y:Single):TVector3;inline;
begin
  Result:=P;Result.Y:=Y
end;

procedure SetLevel(var S:TCross;H:Single);inline;
begin
  S.L.Y:=H;S.R.Y:=H;S.C.Y:=H;S.OL.Y:=H;S.ORight.Y:=H
end;

function Section(G:TSubwayGraph;I,J,Sign:Integer):TCross;
begin
  Result.C:=G.Nodes[I].Point;
  Result.L:=G.Corner(I,J, Sign,False);
  Result.R:=G.Corner(I,J,-Sign,False);
  Result.OL:=G.Corner(I,J, Sign,True);
  Result.ORight:=G.Corner(I,J,-Sign,True)
end;

function Shoulder(const S:TCross;const D:TVector3;Len:Single):TCross;
var P,V:TVector3;
  function AtStation(const X:TVector3):TVector3;
  begin
    V:=X-S.C;
    Result:=P+V-D*TVector3.DotProduct(V,D)
  end;
begin
  P:=S.C+D*Len;Result.C:=P;
  Result.L:=AtStation(S.L);Result.R:=AtStation(S.R);
  Result.OL:=AtStation(S.OL);Result.ORight:=AtStation(S.ORight)
end;

function Between(const A,B:TCross;F:Single):TCross;
begin
  Result.L:=A.L+(B.L-A.L)*F;Result.C:=A.C+(B.C-A.C)*F;
  Result.R:=A.R+(B.R-A.R)*F;Result.OL:=A.OL+(B.OL-A.OL)*F;
  Result.ORight:=A.ORight+(B.ORight-A.ORight)*F
end;

function BuildNetwork(G:TSubwayGraph;Q:TGroundSurfaceQuery;
  M:TGroundCompositeMesh;out Cuts:TBridgeSpecArray;Details:PWalkFittings):Integer;
var
  Current:Int64;
  Handrails:Boolean;
  I,J,N,A,B:Integer;
  S,T:TCross;
  Way:TWalkRun;
  procedure Quad(const P0,P1,P2,P3,Want:TVector3;
    Mat:TGroundMaterialId=GROUND_MAT_PAVEMENT);
  var N1,N2,Nrm:TVector3;A,B,C,D:Integer;V:TMeshVertex;
    function Corner(const P:TVector3):Integer;
    begin
      V.Position:=P;
      if Abs(Nrm.Y)>0.1 then V.UV:=Vector2(P.X/10,P.Z/10)
      else V.UV:=Vector2((P.Z*Nrm.X-P.X*Nrm.Z)/10,P.Y/10);
      Result:=M.AppendVertex(V,Mat)
    end;
  begin
    N1:=TVector3.CrossProduct(P1-P0,P2-P0);
    N2:=TVector3.CrossProduct(P2-P0,P3-P0);
    if N1.LengthSqr>=N2.LengthSqr then Nrm:=N1 else Nrm:=N2;
    if Nrm.LengthSqr<1e-12 then Exit;
    Nrm:=Nrm.Normalize;
    if TVector3.DotProduct(Nrm,Want)<0 then Nrm:=-Nrm;
    V:=Default(TMeshVertex);V.OsmId:=Current;V.Normal:=Nrm;
    A:=Corner(P0);C:=Corner(P2);
    if N1.LengthSqr>1e-12 then begin
      B:=Corner(P1);
      if TVector3.DotProduct(N1,Nrm)>0 then M.AppendTriangle(A,B,C)
      else M.AppendTriangle(A,C,B)
    end;
    if N2.LengthSqr>1e-12 then begin
      D:=Corner(P3);
      if TVector3.DotProduct(N2,Nrm)>0 then M.AppendTriangle(A,C,D)
      else M.AppendTriangle(A,D,C)
    end
  end;
  procedure Floor(const A,B:TCross);
  begin
    Quad(A.L,B.L,B.C,A.C,Up,GROUND_MAT_ROAD_FOOTWAY);
    Quad(A.C,B.C,B.R,A.R,Up,GROUND_MAT_ROAD_FOOTWAY)
  end;
  procedure Gallery(const A,B:TCross;CloseStart,CloseEnd:Boolean);
  var H,V:TVector3;
  begin
    Floor(A,B);H:=Up*PassageCeiling;
    V:=A.C-A.L;
    Quad(A.L,A.L+H,B.L+H,B.L,V);
    Quad(A.R,A.R+H,B.R+H,B.R,-V);
    Quad(A.L+H,B.L+H,B.C+H,A.C+H,-Up);
    Quad(A.C+H,B.C+H,B.R+H,A.R+H,-Up);
    if CloseStart then Quad(A.L,A.R,A.R+H,A.L+H,B.C-A.C);
    if CloseEnd then Quad(B.L,B.R,B.R+H,B.L+H,A.C-B.C)
  end;
  function Surface(const P:TVector3):Single;
  var Hit:TSurfaceHit;
  begin
    if Q.Sample(P.X,P.Z,Hit) then Result:=Hit.Position.Y else Result:=P.Y
  end;
  procedure Rim(const IA,IB,OA,OB:TVector3;AtPortal,AtStreet:Boolean);
  var
    A,B,C,D,P,R,Inner,Outer:TVector3;
    Count,I:Integer;
    Y,Top:Single;
  begin
    if Handrails and (Details<>nil) then WallHandrail(Details^,Current,IA,IB,OA,OB);
    A:=IA;B:=OA;C:=IA;D:=OA;
    Count:=EnsureRange(Ceil(WalkDistance(OA,OB)/0.70),1,256);
    for I:=0 to Count do begin
      Inner:=IA+(IB-IA)*(I/Count);Outer:=OA+(OB-OA)*(I/Count);
      Y:=Surface(Outer);Top:=Max(Y,Inner.Y)+0.73;
      if AtPortal and (I=0) then Top:=Max(Top,Inner.Y+PassageCeiling+0.20);
      P:=AtY(Inner,Top);R:=AtY(Outer,Top);
      Inner.Y:=Min(Y-0.15,Inner.Y-0.35);
      Outer.Y:=Min(Y-0.26,Inner.Y);
      if I>0 then begin
        Quad(A,P,Inner,C,P-R);
        Quad(B,R,Outer,D,R-P);
        Quad(A,P,R,B,Up)
      end;
      if (I=Count) and AtStreet then Quad(P,R,Outer,Inner,IB-IA);
      A:=P;B:=R;C:=Inner;D:=Outer
    end
  end;
  procedure Portal(const S:TCross;const D:TVector3);
  var Y:Single;
    procedure Lintel(const X,Z:TVector3);
    var A,B,C,E:TVector3;
    begin
      A:=X+Up*PassageCeiling;B:=Z+Up*PassageCeiling;
      C:=AtY(A,Y);E:=AtY(B,Y);
      Quad(A,B,E,C,D);
      Quad(C,E,E-D*ParapetWidth,C-D*ParapetWidth,Up);
      Quad(A-D*ParapetWidth,B-D*ParapetWidth,E-D*ParapetWidth,C-D*ParapetWidth,-D)
    end;
  begin
    Y:=Max(Max(Surface(S.OL),Surface(S.ORight))+0.73,S.C.Y+PassageCeiling+0.2);
    Lintel(S.OL,S.C);Lintel(S.C,S.ORight)
  end;
  { The pavement is cut at the street end of the entry. Its original
    triangles can have a vertex between the centre and the door jamb,
    and their split edge is not necessarily a straight line in Y. Cast
    a short bevel under the street slab to close the front of the
    landing, also covering subpixel gaps left by the two clip planes. }
  procedure Threshold(const S:TCross;const D:TVector3);
  var IntoSlab:TVector3;
  begin
    IntoSlab:=D*0.038-Up*0.16;
    Quad(S.L,S.C,S.C+IntoSlab,S.L+IntoSlab,D);
    Quad(S.C,S.R,S.R+IntoSlab,S.C+IntoSlab,D)
  end;
  procedure AddCut(const A,B:TCross);
    procedure Put(var Cut:TBridgeSpec;K:Integer;const S:TCross);
    var L,R:TVector3;
    begin
      { Clip just inside the concrete parapet, never beyond its outside. }
      L:=S.OL+(S.L-S.OL)*0.20;R:=S.ORight+(S.R-S.ORight)*0.20;
      Cut.Center[K]:=XZ(S.C.X,S.C.Z);
      Cut.CenterY[K]:=Min(S.C.Y,Min(Surface(L),Surface(R)))-0.25;
      Cut.Sections[K].Positive:=XZ(L.X,L.Z);
      Cut.Sections[K].Negative:=XZ(R.X,R.Z)
    end;
  begin
    if N=Length(Cuts) then SetLength(Cuts,2*N+32);
    SetLength(Cuts[N].Center,2);SetLength(Cuts[N].CenterY,2);
    SetLength(Cuts[N].Sections,2);Put(Cuts[N],0,A);Put(Cuts[N],1,B);Inc(N)
  end;
  procedure EntryRun(const Run:TWalkRun);
  var
    Legs:array of TFlightLeg;
    L,Count,K,H,I,U,V,M:Integer;
    D:TVector3;
    Total,Used,Y0,Y1,Span,Low,HighY,Before,After,Along,PartLen:Single;
    Old,Next,NewLevel:TCross;
    function Offset(const S:TCross;const Dir:TVector3;First:Boolean):Single;
    begin
      Result:=Max(TVector3.DotProduct(S.OL-S.C,Dir),
                  TVector3.DotProduct(S.ORight-S.C,Dir));
      if First then Result:=Max(Result+0.05,0.28)
      else Result:=Max(Result+0.06,0.64)
    end;
    procedure MatchStreet(var P:TVector3);
    begin
      P.Y:=Surface(P)+Skin
    end;
  begin
    L:=High(Run.Axis);
    if L<1 then Exit;
    SetLength(Legs,L);Total:=0;
    for K:=0 to L-1 do with Legs[K] do begin
      U:=Run.Axis[K];V:=Run.Axis[K+1];
      A:=Section(G,U,V,1);B:=Section(G,V,U,-1);
      D:=WalkUnit(A.C,B.C);Span:=WalkDistance(A.C,B.C);
      Before:=Min(0.43*Span,Offset(A,D,K=0));
      After:=Min(0.43*Span,Offset(B,-D,K=L-1));
      { A landing is already present between two surveyed flights.
        Do not spend most of a short flight on two extra landings. }
      if Run.Steps then begin
        if (K>0) and (Run.Legs[K-1].Tags.GetLower('highway')='footway') then
          Before:=Min(Before,Max(0.055,Offset(A,D,True)-0.25));
        if (K<L-1) and (Run.Legs[K+1].Tags.GetLower('highway')='footway') then
          After:=Min(After,Max(0.055,Offset(B,-D,True)-0.25));
      end;
      Start:=Shoulder(A,D,Before);Stop:=Shoulder(B,-D,After);
      Legs[K].LengthM:=Span-Before-After;
      if Legs[K].LengthM<0.24 then Legs[K].LengthM:=0
    end;
    Y0:=Legs[0].A.C.Y;Y1:=Legs[L-1].B.C.Y+Skin;
    K:=0;
    while K<L do begin
      M:=K;PartLen:=0;
      while (M<L) and (Run.Legs[M]=Run.Legs[K]) do begin
        PartLen+=Legs[M].LengthM;Inc(M)
      end;
      if Run.Legs[K].Tags.GetLower('highway')='steps' then begin
        Count:=EnsureRange(StrToIntDef(Run.Legs[K].Tags.Get('step_count'),0),0,512);
        if Count=0 then Count:=Max(1,Round(PartLen/0.32));
        Used:=0;H:=0;
        for I:=K to M-1 do begin
          Used+=Legs[I].LengthM;
          Legs[I].Rises:=Round(Count*Used/Max(0.01,PartLen))-H;
          H+=Legs[I].Rises;
          Legs[I].Weight:=Legs[I].Rises;
          Total+=Legs[I].Weight
        end
      end else if not Run.Steps then
        for I:=K to M-1 do begin
          Legs[I].Weight:=Legs[I].LengthM;Total+=Legs[I].Weight
        end;
      K:=M
    end;
    if Total<0.5 then Exit;
    Used:=0;Low:=Y0;
    for K:=0 to L-1 do with Legs[K] do begin
      Current:=Run.Legs[K].Id;Used+=Weight;
      Handrails:=(Run.Legs[K].Tags.GetLower('handrail')<>'no') and
        (Run.Way.Tags.GetLower('handrail')<>'no');
      HighY:=Y0+(Y1-Y0)*(Used/Total);
      H:=Rises;
      SetLevel(A,Low);SetLevel(Start,Low);SetLevel(Stop,HighY);SetLevel(B,HighY);
      if K=L-1 then begin
        MatchStreet(B.L);MatchStreet(B.R);MatchStreet(B.C)
      end;
      AddCut(A,B);Floor(A,Start);Floor(Stop,B);
      D:=WalkUnit(A.C,B.C);
      if K=0 then Portal(A,D);
      if K=L-1 then Threshold(B,D);
      Rim(A.L,Start.L,A.OL,Start.OL,K=0,False);
      Rim(A.R,Start.R,A.ORight,Start.ORight,K=0,False);
      Rim(Start.L,Stop.L,Start.OL,Stop.OL,False,False);
      Rim(Start.R,Stop.R,Start.ORight,Stop.ORight,False,False);
      Rim(Stop.L,B.L,Stop.OL,B.OL,False,K=L-1);
      Rim(Stop.R,B.R,Stop.ORight,B.ORight,False,K=L-1);
      if (H>0) and (Run.Legs[K].Tags.Get('step_count')='') then
        H:=EnsureRange(Ceil((HighY-Low)/0.166),1,256);
      if H=0 then Floor(Start,Stop)
      else begin
        Old:=Start;
        for I:=1 to H do begin
          Along:=I/H;
          Next:=Between(Start,Stop,Along);
          NewLevel:=Old;
          SetLevel(NewLevel,Next.C.Y);
          Quad(Old.L,Old.R,NewLevel.R,NewLevel.L,-D);
          if Details<>nil then
            StairEdge(Details^,Current,NewLevel.L,NewLevel.R,Next.L,Next.R,(I=1) or (I=H));
          Floor(NewLevel,Next);Old:=Next
        end
      end;
      Low:=HighY
    end;
    Inc(Result)
  end;
begin
  Result:=0;N:=0;Cuts:=nil;
  for I:=0 to High(G.Runs) do begin
    Way:=G.Runs[I];Current:=Way.Way.Id;
    if not G.Nodes[Way.Axis[0]].Active then Continue;
    if Way.Entry then EntryRun(Way)
    else for J:=1 to High(Way.Axis) do begin
      A:=Way.Axis[J-1];B:=Way.Axis[J];
      S:=Section(G,A,B,1);T:=Section(G,B,A,-1);
      Gallery(S,T,Length(G.Nodes[A].Arm)=1,Length(G.Nodes[B].Arm)=1)
    end
  end;
  SetLength(Cuts,N)
end;

function AppendPedestrianSubways(Data:TOSMDataset;Proj:TLocalProjection;
  Ground:TGroundCompositeMesh;Details:PWalkFittings):Integer;
var
  Q:TGroundSurfaceQuery;Tmp:TGroundCompositeMesh;
  Graph:TSubwayGraph;Cuts:TBridgeSpecArray;W:TOSMWay;Present:Boolean;
begin
  Result:=0;
  if (Data=nil) or (Proj=nil) or (Ground=nil) or (Ground.TriangleCount=0) then Exit;
  Present:=False;
  for W in Data.Ways.Values do if UnderpassLink(W.Tags) then begin Present:=True;Break end;
  if not Present then Exit;
  Q:=nil;Graph:=nil;Tmp:=nil;
  try
    Q:=TGroundSurfaceQuery.Create(Ground);
    Graph:=TSubwayGraph.Create(Data,Proj,Q);
    if Graph.Entrances=0 then Exit;
    Tmp:=TGroundCompositeMesh.Create('underpasses',0.99);
    Result:=BuildNetwork(Graph,Q,Tmp,Cuts,Details);
    if Result=0 then Exit;
    Q.Free;Q:=nil;
    ClearTunnelRoads(Cuts,Ground,32,True);
    Ground.AppendRawComposite(Tmp)
  finally
    Graph.Free;Q.Free;Tmp.Free
  end
end;
end.

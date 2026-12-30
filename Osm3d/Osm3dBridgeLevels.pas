unit Osm3dBridgeLevels;

{$mode objfpc}{$H+}
{ A motorway ramp often consists of several bridge ways. The OSM layer
  changes at a node on the deck. It orders crossings, it does not prescribe
  a step at the node or an absolute elevation. Work only on automatically
  placed road spans, before generating curbs, collision surfaces and piers. }
interface

uses Osm3dGeomBridges, Osm3dGeoMath, Osm3dGeomTerrain,Osm3dOsmData;

procedure FitElevatedRoads(var Spans:TBridgeSpecArray;
  Sampler:TTerrainSampler=nil;Projection:TLocalProjection=nil;Dataset:TOSMDataset=nil);

implementation

uses Math, Osm3dGenerationProgress, Osm3dBridgeForks;

const
  StationM = 8.0;
  MaximumGrade = 0.045;

procedure Stations(var S:TBridgeSpec);
var C:TXZArray;Y:TSingleArray;I,J,K,N:Integer;D,T,StepM:Double;
begin
  { A grouped deck has to be densified before fitting the open edges
    of a fork. Resampling just its centre after joining loses those edges. }
  if S.Details.DeckGroup<>'' then StepM:=5 else StepM:=StationM;
  N:=1;
  for I:=1 to High(S.Center) do begin
    D:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    Inc(N,Max(1,Ceil(D/StepM)))
  end;
  if (N=Length(S.Center)) or (N>8192) then Exit;
  SetLength(C,N);SetLength(Y,N);K:=0;C[0]:=S.Center[0];Y[0]:=S.CenterY[0];
  for I:=1 to High(S.Center) do begin
    D:=Hypot(S.Center[I].X-S.Center[I-1].X,S.Center[I].Z-S.Center[I-1].Z);
    N:=Max(1,Ceil(D/StepM));
    for J:=1 to N do begin
      Inc(K);T:=J/N;
      C[K].X:=S.Center[I-1].X+T*(S.Center[I].X-S.Center[I-1].X);
      C[K].Z:=S.Center[I-1].Z+T*(S.Center[I].Z-S.Center[I-1].Z);
      Y[K]:=S.CenterY[I-1]+T*(S.CenterY[I]-S.CenterY[I-1])
    end
  end;
  S.Center:=C;S.CenterY:=Y
end;

procedure Measure(var S:TBridgeSpec;IncludeRise:Boolean=True);
var I:Integer;
begin
  SetLength(S.AccumLen,Length(S.Center));S.AccumLen[0]:=0;
  for I:=1 to High(S.Center) do
    S.AccumLen[I]:=S.AccumLen[I-1]+Sqrt(Sqr(S.Center[I].X-S.Center[I-1].X)+
      Sqr(S.Center[I].Z-S.Center[I-1].Z)+Ord(IncludeRise)*Sqr(S.CenterY[I]-S.CenterY[I-1]))
end;

procedure FitElevatedRoads(var Spans:TBridgeSpecArray;
  Sampler:TTerrainSampler=nil;Projection:TLocalProjection=nil;Dataset:TOSMDataset=nil);
type
  TWork=record
    Index,Component:Integer;
    Inconsistent:Boolean;
    MinX,MaxX,MinZ,MaxZ:Double;
    Initial:TSingleArray
  end;
  TContact=record A,B,IA,IB:Integer;Gap:Single end;
var W:array of TWork;
    Constraints:array of TContact;
    Map:TThroughDecks;
    Count,Edges,I,J,K,Pass:Integer;
    Changed:Boolean;

  function Root(I:Integer):Integer;
  begin
    while W[I].Component<>I do begin
      W[I].Component:=W[W[I].Component].Component;I:=W[I].Component
    end;
    Result:=I
  end;

  procedure Contact(A,B,IA,IB:Integer;Gap:Single);
  var RA,RB:Integer;
  begin
    RA:=Root(A);RB:=Root(B);if RA<>RB then W[RB].Component:=RA;
    if Edges=Length(Constraints) then SetLength(Constraints,2*Edges+16);
    Constraints[Edges].A:=A;Constraints[Edges].B:=B;
    Constraints[Edges].IA:=IA;Constraints[Edges].IB:=IB;
    Constraints[Edges].Gap:=Gap;Inc(Edges)
  end;

  { Do not lift side-by-side ramps just because OSM uses different
    layer tags. Test their actual axes before expanding a crossing
    to cover the full deck widths. }
  function AxisIntersection(const A0,A1,B0,B1:TXZ;out S,T:Double):Boolean;
  var AX,AZ,BX,BZ,X,Z,Det:Double;
  begin
    AX:=A1.X-A0.X;AZ:=A1.Z-A0.Z;BX:=B1.X-B0.X;BZ:=B1.Z-B0.Z;
    Det:=AX*BZ-AZ*BX;if Abs(Det)<1e-8 then Exit(False);
    X:=B0.X-A0.X;Z:=B0.Z-A0.Z;S:=(X*BZ-Z*BX)/Det;T:=(X*AZ-Z*AX)/Det;
    Result:=(S>=-1e-6) and (S<=1.000001) and (T>=-1e-6) and (T<=1.000001)
  end;

  function Crossing(const A,B:TBridgeSpec):Boolean;
  var I,J:Integer;S,T:Double;
  begin
    for I:=1 to High(A.Center) do for J:=1 to High(B.Center) do
      if AxisIntersection(A.Center[I-1],A.Center[I],B.Center[J-1],B.Center[J],S,T)
        then Exit(True);
    Result:=False
  end;

  { A mapped rail bridge can stop a few metres before the next flyover.
    The road continuing from it cannot drop to ground level in that gap.
    Follow the actual approach outwards, never a tangent extrapolation.
    A ground road ending at the upper abutment is an at-grade connection. }
  procedure ApproachCrossing(A,B,Side:Integer;const Upper,Lower:TBridgeSpec);
  const MaxRun=110.0;
  var P,Q,J,K,Last:Integer;Path:TXZArray;Id:Int64;
      X,Z,D,DX,DZ,L,AtM,OnDeck,T,S,Half,Extent,Cosine,Sine,Available:Double;
  begin
    if Side=0 then Id:=Lower.ApprStartWayId else Id:=Lower.ApprEndWayId;
    if (Id=0) or (Id=Upper.ApprStartWayId) or (Id=Upper.ApprEndWayId) then Exit;
    Path:=Lower.GroundApproach[Side];if Length(Path)<2 then Exit;
    X:=Path[0].X;Z:=Path[0].Z;
    if (X<W[A].MinX-MaxRun) or (X>W[A].MaxX+MaxRun) or
       (Z<W[A].MinZ-MaxRun) or (Z>W[A].MaxZ+MaxRun) then Exit;
    Q:=Side*High(Lower.Center);Last:=High(Upper.Center);
    Half:=Max(Lower.Width,Lower.ApproachWidth[Side])*0.5;
    D:=0;
    for J:=1 to High(Path) do begin
      DX:=Path[J].X-Path[J-1].X;DZ:=Path[J].Z-Path[J-1].Z;
      L:=Hypot(DX,DZ);if L<1e-4 then Continue;
      for P:=1 to Last do begin
        if not AxisIntersection(Upper.Center[P-1],Upper.Center[P],Path[J-1],Path[J],S,T)
          then Continue;
        AtM:=D+T*L;if (AtM<0.01) or (AtM>MaxRun) then Continue;
        OnDeck:=Upper.AccumLen[P-1]+S*(Upper.AccumLen[P]-Upper.AccumLen[P-1]);
        if ((Upper.ApprStartWayId<>0) and (OnDeck<2)) or
           ((Upper.ApprEndWayId<>0) and (OnDeck>Upper.AccumLen[Last]-2)) then Continue;
        { Project both half widths onto each axis to include the first
          overlap on an oblique crossing, plus the bracketing stations. }
        Cosine:=Abs((Upper.Center[P].X-Upper.Center[P-1].X)*DX+
                    (Upper.Center[P].Z-Upper.Center[P-1].Z)*DZ)/
                    (L*Max(1e-4,Upper.AccumLen[P]-Upper.AccumLen[P-1]));
        Sine:=Sqrt(Max(0.01,1-Sqr(Cosine)));
        Available:=Max(0.0,AtM-(Upper.Width*0.5+Half*Cosine)/Sine-5.0);
        Extent:=(Half+Upper.Width*0.5*Cosine)/Sine+StationM;
        for K:=0 to Last do
          if Abs(Upper.AccumLen[K]-OnDeck)<=Extent then
            Contact(A,B,K,Q,BRIDGE_ROAD_GAP_M+0.20-0.04*Available);
        Exit
      end;
      D:=D+L;if D>MaxRun then Exit
    end
  end;

  { Mirrored cross sections are a single surface for their entire
    shared length, even when either approach continues on a slope. }
  procedure JoinContact(A,B,E,F:Integer;const U,L:TBridgeSpec);
  var P,Q,DP,DQ:Integer;
  begin
    P:=E*High(U.Center);Q:=F*High(L.Center);
    Contact(A,B,P,Q,0);
    if (Length(U.Sections)<>Length(U.Center)) or (Length(L.Sections)<>Length(L.Center)) then Exit;
    DP:=1-2*E;DQ:=1-2*F;
    while (P+DP>=0) and (P+DP<Length(U.Center)) and
          (Q+DQ>=0) and (Q+DQ<Length(L.Center)) and
          (U.Sections[P-E].OpenSide<>0) and (L.Sections[Q-F].OpenSide<>0) do begin
      Inc(P,DP);Inc(Q,DQ);
      Contact(A,B,P,Q,0)
    end
  end;

  procedure Pair(A,B:Integer);
  var E,F,P,Q,Swap:Integer;U,L:^TBridgeSpec;
      X,Z,DX,DZ,Radius,T,D2:Double;Shared:Boolean;
      IdA,IdB:Int64;
  begin
    if Spans[W[A].Index].Layer<Spans[W[B].Index].Layer then begin
      Swap:=A;A:=B;B:=Swap
    end;
    U:=@Spans[W[A].Index];L:=@Spans[W[B].Index];Shared:=False;
    for E:=0 to 1 do for F:=0 to 1 do
      if (U^.EndNodes[E]<>0) and (U^.EndNodes[E]=L^.EndNodes[F]) then begin
        JoinContact(A,B,E,F,U^,L^);
        Shared:=True
      end;
    if Shared then Exit;
    { Very short pieces of ordinary roadway between two viaducts also
      need a feasible grade. Two independent flat decks can leave the
      10 m between them to absorb the entire elevation difference. }
    for E:=0 to 1 do for F:=0 to 1 do begin
      if E=0 then IdA:=U^.ApprStartWayId else IdA:=U^.ApprEndWayId;
      if F=0 then IdB:=L^.ApprStartWayId else IdB:=L^.ApprEndWayId;
      if (IdA=0) or (IdA<>IdB) then Continue;
      P:=E*High(U^.Center);Q:=F*High(L^.Center);
      T:=Hypot(U^.Center[P].X-L^.Center[Q].X,U^.Center[P].Z-L^.Center[Q].Z);
      if T<120 then Contact(A,B,P,Q,-0.047*T)
    end;
    if U^.Layer=L^.Layer then Exit;
    for F:=0 to 1 do ApproachCrossing(A,B,F,U^,L^);
    if (W[B].MinX>W[A].MaxX) or (W[A].MinX>W[B].MaxX) or
       (W[B].MinZ>W[A].MaxZ) or (W[A].MinZ>W[B].MaxZ) or not Crossing(U^,L^) then Exit;
    { Include edge-to-edge overlap, not just the intersection of the
      center lines. Constrain both ends of each lower chord. }
    Radius:=(U^.Width+L^.Width+StationM)*0.5;
    for P:=0 to High(U^.Center) do begin
      X:=U^.Center[P].X;Z:=U^.Center[P].Z;
      for Q:=1 to High(L^.Center) do begin
        DX:=L^.Center[Q].X-L^.Center[Q-1].X;
        DZ:=L^.Center[Q].Z-L^.Center[Q-1].Z;
        D2:=DX*DX+DZ*DZ;if D2<1e-6 then Continue;
        T:=EnsureRange(((X-L^.Center[Q-1].X)*DX+(Z-L^.Center[Q-1].Z)*DZ)/D2,0.0,1.0);
        if Sqr(X-L^.Center[Q-1].X-T*DX)+Sqr(Z-L^.Center[Q-1].Z-T*DZ)>Sqr(Radius) then Continue;
        Contact(A,B,P,Q-1,BRIDGE_ROAD_GAP_M+0.20);
        Contact(A,B,P,Q,BRIDGE_ROAD_GAP_M+0.20)
      end
    end
  end;

  procedure RaiseFloor(S,Point:Integer;Y:Single);inline;
  begin
    with Spans[W[S].Index] do
      if Y>CenterY[Point] then begin CenterY[Point]:=Y;Changed:=True end
  end;

  { A long crossing should retain the crown above the channel. The DEM
    under water and the independently sampled banks otherwise produce a
    sag in mid-river. Use the smallest concave profile above these samples
    without raising either abutment. Spread still enforces the grade. }
  procedure ChannelCrown(var S:TBridgeSpec);
  var Hull:array of Integer;I,J,A,B,K:Integer;T:Double;
  begin
    SetLength(Hull,Length(S.Center));K:=0;
    for I:=0 to High(S.Center) do begin
      while K>=2 do begin
        A:=Hull[K-2];B:=Hull[K-1];
        if (S.CenterY[B]-S.CenterY[A])*(S.AccumLen[I]-S.AccumLen[B])>
           (S.CenterY[I]-S.CenterY[B])*(S.AccumLen[B]-S.AccumLen[A]) then Break;
        Dec(K)
      end;
      Hull[K]:=I;Inc(K)
    end;
    for I:=1 to K-1 do begin
      A:=Hull[I-1];B:=Hull[I];
      for J:=A+1 to B-1 do begin
        T:=(S.AccumLen[J]-S.AccumLen[A])/Max(0.001,S.AccumLen[B]-S.AccumLen[A]);
        S.CenterY[J]:=Max(S.CenterY[J],S.CenterY[A]+(S.CenterY[B]-S.CenterY[A])*T)
      end
    end
  end;

  procedure DrapeLongSpan(var S:TBridgeSpec);
  var I,K:Integer;Y,H,DX,DZ,G,Total,R,L,WaterFloor:Double;Water,W:Single;
  begin
    if (Sampler=nil) or (Projection=nil) or S.OverRail then Exit;
    Total:=S.AccumLen[High(S.AccumLen)];
    WaterFloor:=-1e30;
    if S.SpansChannel then begin
      { The downstream end of a bridge can be hundreds of metres from
        the DEM maximum. Sample each section just as on dry land. Keep
        clearance above the channel and a dry margin for the lower road. }
      if (Total<=110) or (Sampler.WaterLevels=nil) then Exit;
      for I:=0 to High(S.Center) do
        if Sampler.WaterLevels.TargetAt(S.Center[I].X,S.Center[I].Z,Water,W) and
           (W>0.95) then WaterFloor:=Max(WaterFloor,Water+BRIDGE_ROAD_GAP_M+0.65);
      if WaterFloor< -1e5 then Exit;
      if Total<145 then begin
        for I:=0 to High(S.Center) do S.CenterY[I]:=Max(S.CenterY[I],WaterFloor);
        Exit
      end
    end;
    if Total<145 then Exit;
    { A long flyover can traverse an entire hillside. Preserve transverse
      clearance along the alignment, without imposing the summit height
      on both abutments hundreds of metres away. }
    for I:=0 to High(S.Center) do begin
      DX:=S.Center[Min(I+1,High(S.Center))].X-S.Center[Max(I-1,0)].X;
      DZ:=S.Center[Min(I+1,High(S.Center))].Z-S.Center[Max(I-1,0)].Z;
      L:=Max(0.01,Hypot(DX,DZ));
      Y:=-1e30;
      for K:=-1 to 1 do begin
        R:=K*S.Width*0.5/L;
        H:=Sampler.SampleAtXZ(Projection,S.Center[I].X+DZ*R,S.Center[I].Z-DX*R);
        Y:=Max(Y,H)
      end;
      G:=Min(S.AccumLen[I],Total-S.AccumLen[I]);
      S.CenterY[I]:=Max(WaterFloor,
        Min(S.CenterY[I],Y+BRIDGE_DECK_LIFT_M+Min(2.4,G*0.035)))
    end;
    if S.SpansChannel then ChannelCrown(S)
  end;

  { The two carriageways of a named river crossing can have a different
    number of ways and different dry-bank lengths. Transfer the elevation
    perpendicular to the actual roadway. Do not equate array indices,
    match disconnected ramps, or lower any independently required height. }
  procedure MatchChannelDecks;
  var Heights:array of TSingleArray;A,B:Integer;
    procedure Lift(A,B:Integer);
    var S,T:^TBridgeSpec;P,Q:Integer;X,Z,L,R,U,V,Len,DX,DZ,Across,Along,H:Double;
    begin
      S:=@Spans[A];T:=@Spans[B];R:=0.5*(S^.Width+T^.Width);
      if (R<3) or (Min(S^.Width,T^.Width)<0.6*Max(S^.Width,T^.Width)) then Exit;
      for P:=0 to High(S^.Center) do begin
        X:=S^.Center[P].X;Z:=S^.Center[P].Z;
        U:=S^.Center[Min(P+1,High(S^.Center))].X-S^.Center[Max(P-1,0)].X;
        V:=S^.Center[Min(P+1,High(S^.Center))].Z-S^.Center[Max(P-1,0)].Z;
        L:=Hypot(U,V);if L<0.01 then Continue;
        U/=L;V/=L;
        for Q:=1 to High(T^.Center) do begin
          DX:=T^.Center[Q].X-T^.Center[Q-1].X;
          DZ:=T^.Center[Q].Z-T^.Center[Q-1].Z;
          Len:=Hypot(DX,DZ);if Len<0.01 then Continue;
          DX/=Len;DZ/=Len;
          if Abs(DX*U+DZ*V)<0.985 then Continue;
          Along:=(X-T^.Center[Q-1].X)*DX+(Z-T^.Center[Q-1].Z)*DZ;
          if (Along< -0.02) or (Along>Len+0.02) then Continue;
          Across:=Abs((X-T^.Center[Q-1].X)*DZ-(Z-T^.Center[Q-1].Z)*DX);
          if (Across<0.65*R) or (Across>R+3) then Continue;
          H:=T^.CenterY[Q-1]+EnsureRange(Along/Len,0.0,1.0)*(T^.CenterY[Q]-T^.CenterY[Q-1]);
          if H>S^.CenterY[P] then begin
            if Length(Heights[A])=0 then Heights[A]:=Copy(S^.CenterY);
            Heights[A][P]:=Max(Heights[A][P],H)
          end
        end
      end
    end;
  begin
    SetLength(Heights,Length(Spans));
    for A:=0 to High(Spans) do with Spans[A] do begin
      if (BridgeName='') or not AutomaticRoadDeck(Spans[A]) then Continue;
      for B:=A+1 to High(Spans) do
        if (SpansChannel or Spans[B].SpansChannel) and (Layer=Spans[B].Layer) and
           (Spans[B].BridgeName=BridgeName) and AutomaticRoadDeck(Spans[B]) then begin
          Lift(A,B);Lift(B,A)
        end
    end;
    for A:=0 to High(Spans) do if Length(Heights[A])>0 then
      Spans[A].CenterY:=Heights[A]
  end;

  procedure Spread(S:Integer);
  var P:Integer;
  begin
    with Spans[W[S].Index] do begin
      for P:=1 to High(Center) do
        RaiseFloor(S,P,CenterY[P-1]-MaximumGrade*(AccumLen[P]-AccumLen[P-1]));
      for P:=High(Center)-1 downto 0 do
        RaiseFloor(S,P,CenterY[P+1]-MaximumGrade*(AccumLen[P+1]-AccumLen[P]))
    end
  end;

begin
  Count:=0;Edges:=0;Changed:=False;
  for I:=0 to High(Spans) do if AutomaticRoadDeck(Spans[I]) then Inc(Count);
  if Count=0 then Exit;
  for I:=0 to High(Spans) do if AutomaticRoadDeck(Spans[I]) then begin
    { Station spacing must cover a crossing even if both source ways
      have only two OSM nodes. }
    Stations(Spans[I]);Measure(Spans[I],False);DrapeLongSpan(Spans[I]);
  end;
  MatchChannelDecks;
  SplitThroughDecks(Spans,Dataset,Projection,Map);
  SetLength(W,Length(Spans));
  Count:=0;
  for I:=0 to High(Spans) do if AutomaticRoadDeck(Spans[I]) then begin
    W[Count].Index:=I;W[Count].Component:=Count;Inc(Count)
  end;
  JoinElevatedRoads(Spans);
  for J:=0 to Count-1 do begin
    I:=W[J].Index;
    { Use horizontal distances for the grade limit, not a 3D length
      inflated by the uncorrected step between adjacent surfaces. }
    Measure(Spans[I],False);
    with Spans[I],W[J] do begin
      MinX:=MaxDouble;MaxX:=-MaxDouble;MinZ:=MaxDouble;MaxZ:=-MaxDouble;
      for K:=0 to High(Center) do begin
        MinX:=Min(MinX,Center[K].X-Width*0.5);
        MaxX:=Max(MaxX,Center[K].X+Width*0.5);
        MinZ:=Min(MinZ,Center[K].Z-Width*0.5);
        MaxZ:=Max(MaxZ,Center[K].Z+Width*0.5)
      end
    end
  end;
  for I:=0 to Count-1 do begin
    CheckGenerationCancelled;
    for J:=I+1 to Count-1 do Pair(I,J)
  end;
  for I:=0 to Count-1 do begin
    Spread(I);
    W[I].Initial:=Copy(Spans[W[I].Index].CenterY)
  end;
  for K:=0 to 1 do begin
    Changed:=False;
    for Pass:=1 to Min(Count+4,64) do begin
      Changed:=False;
      for I:=0 to Edges-1 do with Constraints[I] do begin
        if (K=1) and (Gap>0) and W[Root(A)].Inconsistent then Continue;
        RaiseFloor(A,IA,Spans[W[B].Index].CenterY[IB]+Gap);
        if Gap<=0 then RaiseFloor(B,IB,Spans[W[A].Index].CenterY[IA]+Gap)
      end;
      if not Changed then Break;
      for I:=0 to Count-1 do Spread(I)
    end;
    if not Changed or (K=1) then Break;
    { Conflicting layer tags occasionally form a positive cycle.
      Discard only that component's clearance inequalities. Preserve
      all shared endpoints, slopes and independently solved crossings. }
    for I:=0 to Edges-1 do with Constraints[I] do
      if (Spans[W[A].Index].CenterY[IA]<Spans[W[B].Index].CenterY[IB]+Gap) or
        ((Gap<=0) and (Spans[W[B].Index].CenterY[IB]<Spans[W[A].Index].CenterY[IA]+Gap))
      then W[Root(A)].Inconsistent:=True;
    for I:=0 to Count-1 do if W[Root(I)].Inconsistent then
      Spans[W[I].Index].CenterY:=W[I].Initial
  end;
  RestoreThroughDecks(Spans,Map);
  for I:=0 to High(Spans) do if AutomaticRoadDeck(Spans[I]) then Measure(Spans[I])
end;
end.

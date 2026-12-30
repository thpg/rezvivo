unit Osm3dBridgeForks;

{$mode objfpc}{$H+}
{ Assemble elevated road ribbons before generating any triangles. A lane
  split on a bridge has one road surface, two outside parapets and an
  open seam. Never infer a connection from a projected intersection. }
interface

uses Osm3dGeomBridges,Osm3dOsmData,Osm3dGeoMath;

type
  TThroughDecks=record
    Original:TBridgeSpecArray;
    Start:array of Integer
  end;

procedure SplitThroughDecks(var Spans:TBridgeSpecArray;Dataset:TOSMDataset;
  Projection:TLocalProjection;out Map:TThroughDecks);
procedure RestoreThroughDecks(var Spans:TBridgeSpecArray;var Map:TThroughDecks);

function AutomaticRoadDeck(const S:TBridgeSpec):Boolean;inline;
procedure InitSections(var S:TBridgeSpec);
procedure JoinElevatedRoads(var Spans:TBridgeSpecArray);
procedure JoinTunnelRoads(var Spans:TBridgeSpecArray);

implementation

uses Math, Generics.Collections, CastleVectors;

type
  TArm=record
    Span,Step,First:Integer;
    DX,DZ:Double;  { away from the node, irrespective of traffic direction }
  end;
  TArmList=array[0..2] of TArm;

procedure InitSections(var S:TBridgeSpec);
var P,N:TXZArray;I:Integer;
begin
  if Length(S.Sections)=Length(S.Center) then Exit;
  OffsetPolyline(S.Center,0.5*S.Width,P);
  OffsetPolyline(S.Center,-0.5*S.Width,N);
  SetLength(S.Sections,Length(S.Center));
  for I:=0 to High(S.Center) do begin
    S.Sections[I].Positive:=P[I];S.Sections[I].Negative:=N[I];
    S.Sections[I].OpenSide:=0
  end
end;

function AutomaticRoadDeck(const S:TBridgeSpec):Boolean;
begin
  { A named deck group binds decorative members to the common road
    profile. Isolated authored shapes and measured heights remain fixed. }
  Result:=S.Overpass and not (S.WeldJoints or S.BankSpan)
    and (not S.ExplicitDetails or (S.Details.DeckGroup<>''))
    and (Length(S.Center)>1) and (Length(S.CenterY)=Length(S.Center))
end;

{ A ramp may end at an interior OSM node of a single continuous bridge.
  Give the solver the same three arms it sees when the mapper has already
  split that way. Never infer a connection from layer or proximity alone.
  Keep the original owner, metadata and measured endpoints for emission. }
procedure SplitThroughDecks(var Spans:TBridgeSpecArray;Dataset:TOSMDataset;
  Projection:TLocalProjection;out Map:TThroughDecks);
var Ends:specialize TDictionary<Int64,Integer>;Slices:TBridgeSpecArray;
    I,J,K,E,N,Last,Other:Integer;Way:TOSMWay;Node:TOSMNode;P:TVector3;
    FirstNode:Int64;
  procedure AddPiece(First,Final:Integer;Node0,Node1:Int64);
  begin
    if N>=Length(Slices) then SetLength(Slices,N+Max(16,N div 2));
    Slices[N]:=Spans[I];
    if (First>0) or (Final<High(Spans[I].Center)) then with Slices[N] do begin
      Center:=Copy(Center,First,Final-First+1);
      CenterY:=Copy(CenterY,First,Final-First+1);
      Sections:=nil;AccumLen:=nil;
      EndNodes[0]:=Node0;EndNodes[1]:=Node1;
      if First>0 then begin ApprStartWayId:=0;ApproachWidth[0]:=0;StartReach:=0 end;
      if Final<High(Spans[I].Center) then begin ApprEndWayId:=0;ApproachWidth[1]:=0;EndReach:=0 end
    end;
    Inc(N)
  end;
begin
  Map:=Default(TThroughDecks);
  if (Dataset=nil) or (Projection=nil) or (Length(Spans)<2) then Exit;
  Ends:=specialize TDictionary<Int64,Integer>.Create;
  try
    for I:=0 to High(Spans) do if AutomaticRoadDeck(Spans[I]) then
      for E:=0 to 1 do if Spans[I].EndNodes[E]<>0 then
        Ends.AddOrSetValue(Spans[I].EndNodes[E],I);
    if Ends.Count=0 then Exit;
    SetLength(Slices,Length(Spans));SetLength(Map.Start,Length(Spans)+1);N:=0;
    for I:=0 to High(Spans) do begin
      Map.Start[I]:=N;
      if not AutomaticRoadDeck(Spans[I]) then begin AddPiece(0,High(Spans[I].Center),0,0);Continue end;
      Way:=Dataset.FindWay(Spans[I].WayId);Last:=0;FirstNode:=Spans[I].EndNodes[0];
      if Way<>nil then for J:=1 to High(Way.NodeRefs)-1 do begin
        if not Ends.TryGetValue(Way.NodeRefs[J],Other) or (Other=I) then Continue;
        Node:=Dataset.FindNode(Way.NodeRefs[J]);if Node=nil then Continue;
        P:=NodePlanePos(Dataset,Node,Projection);
        for K:=Last+1 to High(Spans[I].Center)-1 do
          if Sqr(Spans[I].Center[K].X-P.X)+Sqr(Spans[I].Center[K].Z-P.Z)<Sqr(0.035) then begin
            AddPiece(Last,K,FirstNode,Way.NodeRefs[J]);
            FirstNode:=Way.NodeRefs[J];Last:=K;Break
          end
      end;
      AddPiece(Last,High(Spans[I].Center),FirstNode,Spans[I].EndNodes[1])
    end;
    if N=Length(Spans) then begin Map.Start:=nil;Exit end;
    Map.Start[Length(Spans)]:=N;SetLength(Slices,N);
    Map.Original:=Spans;Spans:=Slices
  finally Ends.Free end
end;

procedure RestoreThroughDecks(var Spans:TBridgeSpecArray;var Map:TThroughDecks);
var I,J,K,N,First,Last,Before,After:Integer;Next,Part:TBridgeDeckSection;
begin
  if Length(Map.Original)=0 then Exit;
  for I:=0 to High(Map.Original) do begin
    First:=Map.Start[I];Last:=Map.Start[I+1]-1;
    if First=Last then begin Map.Original[I]:=Spans[First];Continue end;
    N:=1;
    for J:=First to Last do begin
      InitSections(Spans[J]);Inc(N,High(Spans[J].Center))
    end;
    with Map.Original[I] do begin
      SetLength(Center,N);SetLength(CenterY,N);SetLength(Sections,N);
      N:=0;
      for J:=First to Last do begin
        if J>First then Dec(N);
        for K:=0 to High(Spans[J].Center) do begin
          Center[N]:=Spans[J].Center[K];CenterY[N]:=Spans[J].CenterY[K];
          Next:=Spans[J].Sections[K];
          if (K=0) and (J>First) then begin
            { The single side spans both arms. Never keep only the
              narrower arm or the next chord will start with a hole. }
            Before:=Sections[N-1].OpenSide;After:=Next.OpenSide;
            if (Before=0) xor (After=0) then begin
              if Before<>0 then Part:=Sections[N]
              else begin
                Part:=Next;Next:=Sections[N];
                Next.OpenSide:=After;Next.MergeStripe:=Part.MergeStripe
              end;
              Next.HasTip:=True;
              if Before+After>0 then Next.Tip:=Part.Positive else Next.Tip:=Part.Negative
            end
          end;
          Sections[N]:=Next;
          Inc(N)
        end
      end
    end
  end;
  Spans:=Map.Original;Map:=Default(TThroughDecks)
end;

procedure SetEdges(var Section:TBridgeDeckSection;const Plus,Minus:TXZ;Step:Integer);
begin
  if Step>0 then begin Section.Positive:=Plus;Section.Negative:=Minus end
  else begin Section.Positive:=Minus;Section.Negative:=Plus end
end;

procedure JoinTwo(var Spans:TBridgeSpecArray;const A,B:TArm;Tunnel:Boolean);
var DX,DZ,Half,Scale:Double;P,N:TXZ;
begin
  if A.DX*B.DX+A.DZ*B.DZ> -0.8 then Exit;
  if Tunnel then begin
    { Only a pair of contiguous bores may remove a portal. Never
      infer a tunnel from a nearby parallel or surface road. }
    P:=Spans[A.Span].Center[A.First];N:=Spans[B.Span].Center[B.First];
    if Sqr(P.X-N.X)+Sqr(P.Z-N.Z)>Sqr(0.02) then Exit;
    Spans[A.Span].TunnelJoint[Ord(A.Step<0)]:=True;
    Spans[B.Span].TunnelJoint[Ord(B.Step<0)]:=True;
    { Both sides need their full roof cover. }
    Scale:=Min(Spans[A.Span].CenterY[A.First],Spans[B.Span].CenterY[B.First]);
    Spans[A.Span].CenterY[A.First]:=Scale;
    Spans[B.Span].CenterY[B.First]:=Scale
  end;
  Half:=(Spans[A.Span].Width+Spans[B.Span].Width)*0.25;
  DX:=A.DX-B.DX;DZ:=A.DZ-B.DZ;Scale:=Half/Hypot(DX,DZ);
  P:=Spans[A.Span].Center[A.First];N:=P;
  P.X+=DZ*Scale;P.Z-=DX*Scale;N.X-=DZ*Scale;N.Z+=DX*Scale;
  InitSections(Spans[A.Span]);InitSections(Spans[B.Span]);
  SetEdges(Spans[A.Span].Sections[A.First],P,N,A.Step);
  SetEdges(Spans[B.Span].Sections[B.First],N,P,B.Step)
end;

procedure JoinFork(var Spans:TBridgeSpecArray;const Parent,First,Second:TArm);
const MaxMergeM=96.0;
type
  TProfile=record
    Arm:TArm;
    Along:array of Double;
    Half,Extent:Double;
    Last:Integer;
  end;
  TRow=record
    C:TXZ;Y:Single;
    S:TBridgeDeckSection
  end;
  TRows=array of TRow;
var
  A,B,Swap:TProfile;
  RowsA,RowsB:TRows;
  O,PA,PB,PN:TXZ;
  DX,DZ,SideA,SideB,Negative,Positive,Seam,Limit,Split,Dist,ParentHalf,
    Spread,Ratio,WeightL,Step,Lo,Hi:Double;
  Y,YA,YB:Single;I,N:Integer;OverlapAtEnd:Boolean;TailSlopeA,TailSlopeB:Double;

  function Side(const P:TXZ):Double;inline;
  begin Result:=(P.X-O.X)*DZ-(P.Z-O.Z)*DX end;
  function At(S,L:Double):TXZ;inline;
  begin Result.X:=O.X+S*DX+L*DZ;Result.Z:=O.Z+S*DZ-L*DX end;
  function Prepare(const Arm:TArm;out P:TProfile):Boolean;
  var I,K:Integer;S,L:Double;
  begin
    P.Arm:=Arm;P.Extent:=0;P.Last:=0;
    with Spans[Arm.Span] do begin
      P.Half:=Width*0.5;SetLength(P.Along,Length(Center));
      for I:=1 to High(Center) do begin
        K:=Arm.First+Arm.Step*I;
        S:=(Center[K].X-O.X)*DX+(Center[K].Z-O.Z)*DZ;
        L:=Hypot(Center[K].X-Center[K-Arm.Step].X,Center[K].Z-Center[K-Arm.Step].Z);
        if S-P.Extent<Max(0.01,L*0.55) then Break;
        P.Along[I]:=S;P.Extent:=S;P.Last:=I;
        if S>MaxMergeM then Break
      end
    end;
    Result:=P.Extent>1.5
  end;
  procedure Sample(const P:TProfile;S:Double;out C:TXZ;out Y:Single);
  var I,J,K:Integer;T:Double;
  begin
    K:=1;
    while (K<P.Last) and (P.Along[K]<S) do Inc(K);
    T:=EnsureRange((S-P.Along[K-1])/(P.Along[K]-P.Along[K-1]),0.0,1.0);
    I:=P.Arm.First+(K-1)*P.Arm.Step;J:=I+P.Arm.Step;
    with Spans[P.Arm.Span] do begin
      C.X:=Center[I].X+T*(Center[J].X-Center[I].X);
      C.Z:=Center[I].Z+T*(Center[J].Z-Center[I].Z);
      Y:=CenterY[I]+T*(CenterY[J]-CenterY[I])
    end
  end;
  function Separation(S:Double):Double;
  var U,V:TXZ;H:Single;
  begin
    Sample(A,S,U,H);Sample(B,S,V,H);Result:=Side(V)-Side(U)
  end;
  { Extend the dividing line to the longer bank without laying a full
    extra half-width across the shorter arm's approach. Use the actual
    tangent of that arm, before either profile has been resampled. }
  function TailSlope(const P:TProfile):Double;
  var C0,C1:TXZ;H:Single;L:Double;
  begin
    L:=Min(4.0,Split);
    Sample(P,Split-L,C0,H);Sample(P,Split,C1,H);
    Result:=EnsureRange((Side(C1)-Side(C0))/L,-0.65,0.65)
  end;

  procedure Stitch(const P:TProfile;const Joined:TRows;Interior:Integer;PeerSlope:Double);
  var Rows:TRows;J,K,R,Last,OutIdx,Old,FirstKept:Integer;
      TX,TZ,Len,Inside:Double;Edge,EndC:TXZ;
    function Ahead(const Point:TXZ):Boolean;inline;
    begin
      Result:=(Point.X-O.X)*DX+(Point.Z-O.Z)*DZ>Split+0.001
    end;
  begin
    with Spans[P.Arm.Span] do begin
      InitSections(Spans[P.Arm.Span]);
      FirstKept:=1;
      while (FirstKept<=P.Last) and (P.Along[FirstKept]<=Split+0.001) do Inc(FirstKept);
    { The common split row is perpendicular to the parent. The next
      mapped row can be oblique: even if its centre has advanced, one
      edge may still lie behind the split plane. Retire that interior
      row for the deck AND its rails. Keep the end connection below. }
    while FirstKept<P.Last do begin
      Old:=P.Arm.First+P.Arm.Step*FirstKept;
      if Ahead(Sections[Old].Positive) and Ahead(Sections[Old].Negative) then Break;
      Inc(FirstKept)
    end;
      { Two adjacent abutments seldom have the same station. Avoid a
        second, sub-metre wedge which could fold over the outside edge.
        Both roads use the exact same end plane in FitBankEnds. }
      if (FirstKept=High(Center)) and (P.Last=FirstKept) and
         (P.Extent-Split<=1.2) then Inc(FirstKept);
      Last:=High(Joined)+Length(Center)-FirstKept;
      SetLength(Rows,Last+1);
      for K:=0 to High(Joined) do Rows[K]:=Joined[K];
      { Preserve the exact reference to the next abutment. }
      if FirstKept=Length(Center) then
        Rows[Last].C:=Center[P.Arm.First+P.Arm.Step*High(Center)];
      for K:=FirstKept to High(Center) do begin
        R:=High(Joined)+1+K-FirstKept;
        Old:=P.Arm.First+P.Arm.Step*K;
        Rows[R].C:=Center[Old];Rows[R].Y:=CenterY[Old];Rows[R].S:=Sections[Old]
      end;
      SetLength(Center,Last+1);SetLength(CenterY,Last+1);
      SetLength(Sections,Last+1);SetLength(AccumLen,Last+1);
      for K:=0 to Last do begin
        if P.Arm.Step>0 then OutIdx:=K else OutIdx:=Last-K;
        Center[OutIdx]:=Rows[K].C;CenterY[OutIdx]:=Rows[K].Y;
        Sections[OutIdx]:=Rows[K].S
      end;
      for K:=0 to High(Joined)-1 do begin
        if P.Arm.Step>0 then J:=K else J:=Last-K-1;
        Sections[J].OpenSide:=Interior*P.Arm.Step;
        { A single, broken merge stripe. Near the diverging noses it
          becomes solid. Never paint the two inside shoulders. }
        Sections[J].MergeStripe:=(Interior=1) and
          ((K mod 3=0) or (K>=High(Joined)-2))
      end;
      { Staggered abutments can leave a single chord of median barrier
        across a paved entry. If the deck still overlaps at the shorter
        bank, continue the open inside edge to the adjacent ground joint.
        Keep separate rails where the arms actually diverge. }
      if (Last=High(Joined)+1) and (P.Last=FirstKept) and
         (P.Extent-Split<=6) and OverlapAtEnd and
         (((P.Arm.Step<0) and (ApprStartWayId<>0)) or
          ((P.Arm.Step>0) and (ApprEndWayId<>0))) then begin
        if P.Arm.Step>0 then begin J:=Last-1;K:=Last end
        else begin J:=0;K:=0 end;
        Sections[J].OpenSide:=Interior*P.Arm.Step;
        EndC:=Center[K];Edge:=At(P.Extent,Seam+PeerSlope*(P.Extent-Split));
        TX:=EndC.X-Center[K-P.Arm.Step].X;TZ:=EndC.Z-Center[K-P.Arm.Step].Z;
        Len:=Max(0.01,Hypot(TX,TZ));TX/=Len;TZ/=Len;
        Inside:=Interior*((Edge.X-EndC.X)*TZ-(Edge.Z-EndC.Z)*TX);
        if Inside<P.Half then begin
          Inside:=Interior*Max(0.53*P.Half,Inside);
          Edge.X:=EndC.X+TZ*Inside;Edge.Z:=EndC.Z-TX*Inside;
          if Sections[J].OpenSide>0 then Sections[K].Positive:=Edge
          else Sections[K].Negative:=Edge
        end
      end;
      AccumLen[0]:=0;
      for K:=1 to Last do AccumLen[K]:=AccumLen[K-1]+
        Sqrt(Sqr(Center[K].X-Center[K-1].X)+Sqr(Center[K].Z-Center[K-1].Z)+
          Sqr(CenterY[K]-CenterY[K-1]))
    end
  end;
begin
  DX:=-Parent.DX;DZ:=-Parent.DZ;
  O:=Spans[Parent.Span].Center[Parent.First];
  ParentHalf:=Spans[Parent.Span].Width*0.5;
  if not Prepare(First,A) or not Prepare(Second,B) then Exit;
  Limit:=Min(MaxMergeM,Min(A.Extent,B.Extent));Spread:=A.Half+B.Half;
  if (ParentHalf<0.52*Spread) or (ParentHalf>Spread*1.6) then Exit;
  Dist:=Separation(Min(Limit,12.0));
  if Abs(Dist)<0.05 then Dist:=Separation(Limit);
  if Abs(Dist)<0.05 then Exit;
  if Dist<0 then begin Swap:=A;A:=B;B:=Swap end;
  { End the common road when the actual ribbons first separate. }
  Split:=Limit;Lo:=0;Hi:=0;
  while Hi<Limit do begin
    Hi:=Min(Limit,Hi+1.0);
    if Separation(Hi)< -0.05 then Exit;
    if Separation(Hi)>=Spread then begin
      for I:=1 to 16 do begin
        Dist:=(Lo+Hi)*0.5;
        if Separation(Dist)>Spread then Hi:=Dist else Lo:=Dist
      end;
      Split:=(Lo+Hi)*0.5;Break
    end;
    Lo:=Hi
  end;
  if Split<1.5 then Exit;
  Ratio:=A.Half/Spread;
  N:=Max(2,Ceil(Split/3.5));Step:=Split/N;
  SetLength(RowsA,N+1);SetLength(RowsB,N+1);
  for I:=0 to N do begin
    Dist:=I*Step;
    Sample(A,Dist,PA,YA);Sample(B,Dist,PB,YB);
    SideA:=Side(PA);SideB:=Side(PB);Y:=Max(YA,YB);
    WeightL:=Min(1.0,Dist/Min(Split,Max(15.0,Spread*4.0)));
    WeightL:=WeightL*WeightL*(3-2*WeightL);
    Negative:=-ParentHalf+(SideA-A.Half+ParentHalf)*WeightL;
    Positive:=ParentHalf+(SideB+B.Half-ParentHalf)*WeightL;
    if Positive-Negative<Spread*1.12 then Exit;
    Seam:=Negative+Ratio*(Positive-Negative);
    PN:=At(Dist,Seam);
    RowsA[I].C:=PA;RowsB[I].C:=PB;
    RowsA[I].Y:=Y;RowsB[I].Y:=Y;
    SetEdges(RowsA[I].S,PN,At(Dist,Negative),A.Arm.Step);
    SetEdges(RowsB[I].S,At(Dist,Positive),PN,B.Arm.Step)
  end;
  InitSections(Spans[Parent.Span]);
  SetEdges(Spans[Parent.Span].Sections[Parent.First],
    At(0,-ParentHalf),At(0,ParentHalf),Parent.Step);
  OverlapAtEnd:=Separation(Split)<Spread-0.1;
  TailSlopeA:=TailSlope(A);TailSlopeB:=TailSlope(B);
  Stitch(A,RowsA,1,TailSlopeB);Stitch(B,RowsB,-1,TailSlopeA)
end;

procedure JoinDeckSections(var Spans:TBridgeSpecArray;Tunnel:Boolean);
type TNode=record Count:Integer;Ends:array[0..2] of Integer end;
var Nodes:specialize TDictionary<Int64,Integer>;
    Groups:array of TNode;
    I,J,N,K,S,E,P,A,B,Arity:Integer;Arms:TArmList;Id:Int64;D:Double;
    Valid:Boolean;
  function Dot(I,J:Integer):Double;
  begin Result:=Arms[I].DX*Arms[J].DX+Arms[I].DZ*Arms[J].DZ end;
begin
  Groups:=nil;Arms:=Default(TArmList);
  N:=0;Nodes:=specialize TDictionary<Int64,Integer>.Create;
  try
    for I:=0 to High(Spans) do with Spans[I] do begin
      { A material/rail override on one member of a continuous road deck
        must not turn its on-ramp into two fenced overlapping slabs. }
      if not Tunnel and (not AutomaticRoadDeck(Spans[I]) or
        (ExplicitDetails and (Details.Suspension or (Abs(Details.DeckOffset)>0.01)))) then Continue;
      if (Length(Center)<2) or (Length(CenterY)<>Length(Center)) then Continue;
      for E:=0 to 1 do begin
        Id:=EndNodes[E];if Id=0 then Continue;
        if not Nodes.TryGetValue(Id,J) then begin
          J:=N;Inc(N);if N>Length(Groups) then SetLength(Groups,2*N+8);
          Nodes.Add(Id,J)
        end;
        with Groups[J] do begin
          if Count<3 then Ends[Count]:=2*I+E;
          Inc(Count)
        end
      end
    end
  finally Nodes.Free end;
  { Fit forks first. Set the mitres on remaining, two-way nodes using
    the final tangents after any resampling. }
  for Arity:=3 downto 2 do for I:=0 to N-1 do with Groups[I] do begin
    if (Count<>Arity) or (Tunnel and (Count<>2)) then Continue;
    Valid:=True;
    for J:=0 to Count-1 do begin
      S:=Ends[J] div 2;E:=Ends[J] mod 2;
      for K:=0 to J-1 do if Arms[K].Span=S then Valid:=False;
      with Arms[J],Spans[S] do begin
        Span:=S;First:=E*High(Center);Step:=1-2*E;
        DX:=Center[First+Step].X-Center[First].X;
        DZ:=Center[First+Step].Z-Center[First].Z;D:=Hypot(DX,DZ);
        if D<0.01 then begin Valid:=False;Break end;
        DX/=D;DZ/=D
      end
    end;
    if not Valid then Continue;
    if Count=2 then JoinTwo(Spans,Arms[0],Arms[1],Tunnel)
    else for P:=0 to 2 do begin
      A:=(P+1) mod 3;B:=(P+2) mod 3;
      if (Dot(A,B)>0.68) and (Dot(P,A)< -0.65) and (Dot(P,B)< -0.65) then begin
        JoinFork(Spans,Arms[P],Arms[A],Arms[B]);Break
      end
    end
  end
end;

procedure JoinElevatedRoads(var Spans:TBridgeSpecArray);
begin
  JoinDeckSections(Spans,False)
end;

procedure JoinTunnelRoads(var Spans:TBridgeSpecArray);
begin
  JoinDeckSections(Spans,True)
end;
end.

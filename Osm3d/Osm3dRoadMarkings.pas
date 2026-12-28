unit Osm3dRoadMarkings;
{$mode objfpc}{$H+}
{ Construction-time charts at a junction with a continuous through road.
  The two verges have independent discontinuities. Never cut the centre
  stripes, or a curb on the opposite side, to open one connecting road. }
interface

uses CastleVectors, Osm3dGeoMath, Osm3dGeomTerrain, Osm3dRoadJunctions;
type
  TEntryCorner=record
    Outline:TJunctionOutline;
    Apex,Tip:TVector2;
    Cut:Single
  end;
  TEntryStrip=record
    Edges:TRibbonEdgePointArray;
    Corners:array[0..1] of TEntryCorner;
    ArcJob:Integer;
    HalfWidth:Single
  end;
  TEntryStrips=array of TEntryStrip;
  TMarkingRun=record
    Edges:TRibbonEdgePointArray;
    R,L:Single   { retained fractions of the original UV cross-section }
  end;
  TMarkingRuns=array of TMarkingRun;
  TRibbonWindows=array of TRibbonEdgePointArray;

  { Layout may change from one way to the next without restarting the
    longitudinal texture or the 3 m / 6 m lane dash pattern. }
  TRingArc=record
    Node:array[0..1] of Int64;
    LengthM:Single;
    Origin,Rate:Single
  end;
  TRingArcs=array of TRingArc;
procedure FitRingStations(var Arcs:TRingArcs);

function MergeRoadWindows(const Windows:TRibbonWindows):TRibbonWindows;
function LaneGainBlend(Distance:Single):Single;
procedure CarryThroughLanes(var Runs:TMarkingRuns;First,Last,EdgeM:Single;
  Count,GainA,GainB:Integer);

function RoadMouth(const Edges:TRibbonEdgePointArray;Center:TVector2;
  Forward:Boolean;Reach:Single):TRibbonEdgePointArray;
function EntryCorner(const Arc,Branch:TRibbonEdgePointArray;
  Center,ArcDir,BranchDir:TVector2;Radius:Single;out Corner:TEntryCorner):Boolean;
function ThroughMarkings(const Edges:TRibbonEdgePointArray;
  const Entries:TEntryStrips):TMarkingRuns;

implementation
uses Math, Generics.Collections;

procedure FitRingStations(var Arcs:TRingArcs);
const Period=9.0;
var Ends:specialize TDictionary<Int64,Integer>;
    Mate,Order:array of Integer;
    E,F,I:Integer;
    Id:Int64;
  procedure Trace(First:Integer);
  var P,N,J,K:Integer;S,Total,Scale:Double;
  begin
    N:=0;P:=First;Total:=0;
    while (P>=0) and (Arcs[P div 2].Rate=0) and (N<Length(Arcs)) do begin
      K:=P div 2;
      Order[N]:=P;Inc(N);Total+=Arcs[K].LengthM;
      Arcs[K].Rate:=1;
      P:=Mate[P xor 1]
    end;
    { Only a whole, unambiguous cycle may adjust its period. A partial
      selection must retain metric lengths. Keep tiny circles metric. }
    Scale:=1;
    if (P=First) and (Total>=5*Period) then Scale:=Round(Total/Period)*Period/Total;
    { Vary the stretch of asphalt sampled by different circles. The whole
      ring uses the same procedural road profile across tile boundaries. }
    S:=(Arcs[First div 2].Node[First and 1] and 8191)*0.125;
    for J:=0 to N-1 do begin
      P:=Order[J];K:=P div 2;
      with Arcs[K] do begin
        Rate:=Scale;Origin:=S;
        S+=LengthM*Scale;
        if Odd(P) then begin Rate:=-Scale;Origin:=S end
      end
    end
  end;
begin
  if Length(Arcs)=0 then Exit;
  SetLength(Mate,2*Length(Arcs));SetLength(Order,Length(Arcs));
  for I:=0 to High(Arcs) do Arcs[I].Rate:=0;
  Ends:=specialize TDictionary<Int64,Integer>.Create;
  try
    for E:=0 to High(Mate) do begin
      Mate[E]:=-1;
      Id:=Arcs[E div 2].Node[E and 1];
      if (Id=0) or (Arcs[E div 2].LengthM<=0) then Continue;
      if not Ends.TryGetValue(Id,F) then Ends.Add(Id,E)
      else if F>=0 then begin
        if Mate[F]<0 then begin Mate[F]:=E;Mate[E]:=F end
        else begin
          { A shared node on two rings is not a license to join them. }
          Mate[Mate[F]]:=-1;Mate[F]:=-1;Ends[Id]:=-1
        end
      end
    end
  finally Ends.Free end;
  for E:=0 to High(Mate) do if (Mate[E]<0) and (Arcs[E div 2].Rate=0) then Trace(E);
  for I:=0 to High(Arcs) do if Arcs[I].Rate=0 then begin
    { Keep the wrap on the same node if input way order changes. }
    E:=I*2;F:=E;
    repeat
      if Arcs[E div 2].Node[E and 1]<Arcs[F div 2].Node[F and 1] then F:=E;
      E:=Mate[E xor 1]
    until (E<0) or (E=I*2);
    Trace(F)
  end
end;


{ The neighbouring arms may be two overlapping cuts of one ribbon.
  Draw each interval only once. Their stations refer to the uncut way,
  so this also preserves the dash phase on tapered and curved arms. }
function MergeRoadWindows(const Windows:TRibbonWindows):TRibbonWindows;
var I,J,F,N,Used,K:Integer;EndS:Single;Part:TRibbonEdgePointArray;
begin
  Result:=nil;N:=0;
  SetLength(Result,Length(Windows));
  for I:=0 to High(Windows) do begin
    Part:=Windows[I];
    if Length(Part)<2 then Continue;
    J:=N;
    while (J>0) and (Result[J-1][0].AccumLen>Part[0].AccumLen) do begin
      Result[J]:=Result[J-1];Dec(J)
    end;
    Result[J]:=Part;Inc(N)
  end;
  Used:=0;EndS:=0;
  for I:=0 to N-1 do begin
    Part:=Result[I];K:=High(Part);
    if (Used=0) or (Part[0].AccumLen>EndS+0.01) then begin
      Result[Used]:=Part;Inc(Used)
    end else begin
      if Part[K].AccumLen<=EndS+0.001 then Continue;
      F:=0;
      while (F<K) and (Part[F].AccumLen<=EndS+0.001) do Inc(F);
      J:=Length(Result[Used-1]);
      SetLength(Result[Used-1],J+K-F+1);
      Move(Part[F],Result[Used-1][J],(K-F+1)*SizeOf(TRibbonEdgePoint))
    end;
    EndS:=Part[K].AccumLen
  end;
  SetLength(Result,Used)
end;

function Mid(const E:TRibbonEdgePoint):TVector2;inline;
begin
  Result:=Vector2((E.Left.X+E.Right.X)*0.5,(E.Left.Z+E.Right.Z)*0.5)
end;

function Mix(const A,B:TXZ;T:Single):TXZ;inline;
begin
  Result.X:=A.X+(B.X-A.X)*T;
  Result.Z:=A.Z+(B.Z-A.Z)*T
end;

function LaneGainBlend(Distance:Single):Single;
var T:Single;
begin
  T:=EnsureRange(Distance/16.0,0.0,1.0);Result:=1-T*T*(3-2*T)
end;

{ A short extra turning lane at the outside of a circle divides the
  outside lane, not all lanes at once. Bend the two parts of the marking
  chart over the approach, keeping the pavement and both kerbs fixed.
  The sign points inward from the entry edge in the ribbon UV chart. }
procedure CarryThroughLanes(var Runs:TMarkingRuns;First,Last,EdgeM:Single;
  Count,GainA,GainB:Integer);
var I,J,N,K:Integer;Dir:Single;E:TRibbonEdgePoint;P:TXZ;
    A,B,Blend,Split,Width,F,Delta,T:Single;
begin
  if (Count<2) or (Length(Runs)=0) or ((GainA=0) and (GainB=0)) or
    (GainA*GainB<0) or (Last-First<0.25) then Exit;
  Dir:=Sign(GainA+GainB);
  Split:=1.0/Count;
  if Dir<0 then Split:=1-Split;
  N:=Length(Runs);K:=N;
  SetLength(Runs,2*N);
  for I:=0 to N-1 do begin
    if (Length(Runs[I].Edges)<2) or (Runs[I].R>=Split) or (Runs[I].L<=Split) then Continue;
    if ((GainA=0) or (LaneGainBlend(Runs[I].Edges[0].AccumLen-First)=0)) and
       ((GainB=0) or (LaneGainBlend(Last-Runs[I].Edges[High(Runs[I].Edges)].AccumLen)=0))
      then Continue;
    A:=Runs[I].R;B:=Runs[I].L;
    Runs[K].R:=Split;Runs[K].L:=B;Runs[I].L:=Split;
    SetLength(Runs[K].Edges,Length(Runs[I].Edges));
    for J:=0 to High(Runs[I].Edges) do begin
      E:=Runs[I].Edges[J];
      Width:=Hypot(E.Right.X-E.Left.X,E.Right.Z-E.Left.Z)/(B-A);
      F:=EnsureRange(1-2*EdgeM/Max(Width,0.1),0.0,1.0);
      Blend:=Max(Abs(GainA)*LaneGainBlend(E.AccumLen-First),
                 Abs(GainB)*LaneGainBlend(Last-E.AccumLen));
      Delta:=Dir*Blend*F*(Count-1)/(Count*(Count+1));
      T:=EnsureRange((Split+Delta-A)/(B-A),0.025,0.975);
      P:=Mix(E.Right,E.Left,T);
      Runs[I].Edges[J].Left:=P;
      Runs[K].Edges[J]:=E;Runs[K].Edges[J].Right:=P
    end;
    Inc(K)
  end;
  SetLength(Runs,K)
end;

function Section(const A,B:TRibbonEdgePoint;T:Single):TRibbonEdgePoint;inline;
begin
  Result.Left:=Mix(A.Left,B.Left,T);
  Result.Right:=Mix(A.Right,B.Right,T);
  Result.AccumLen:=A.AccumLen+(B.AccumLen-A.AccumLen)*T
end;

function RoadMouth(const Edges:TRibbonEdgePointArray;Center:TVector2;
  Forward:Boolean;Reach:Single):TRibbonEdgePointArray;
var I,Best,Step,First,Last:Integer;P:TVector2;D,Closest,S,Run:Single;
begin
  Result:=nil;Best:=-1;Closest:=Sqr(1.0);
  if Forward then Step:=1 else Step:=-1;
  for I:=0 to High(Edges) do begin
    if (I+Step<0) or (I+Step>High(Edges)) then Continue;
    P:=Mid(Edges[I]);D:=Sqr(P.X-Center.X)+Sqr(P.Y-Center.Y);
    if D<Closest then begin Best:=I;Closest:=D end
  end;
  if Best<0 then Exit;
  S:=Edges[Best].AccumLen+Step*Reach;I:=Best;
  repeat
    Inc(I,Step);
    if (I=0) or (I=High(Edges)) then Break
  until Step*(Edges[I].AccumLen-S)>=0;
  First:=Min(I,Best);Last:=Max(I,Best);
  Result:=Copy(Edges,First,Last-First+1);
  Run:=Edges[I].AccumLen-Edges[I-Step].AccumLen;
  if (Step*(Edges[I].AccumLen-S)>0.01) and (Abs(Run)>0.01) then
    Result[I-First]:=Section(Edges[I-Step],Edges[I],EnsureRange((S-Edges[I-Step].AccumLen)/Run,0,1))
end;

{ Follow real ribbon edges, including any curvature or taper. A corner is
  valid only when both outside edges meet, and both have room for a turn.
  The fan begins inside the already paved junction and ends on those
  same two edges. No sketch of a circle, guessed center or turn direction. }
function EntryCorner(const Arc,Branch:TRibbonEdgePointArray;
  Center,ArcDir,BranchDir:TVector2;Radius:Single;out Corner:TEntryCorner):Boolean;
type
  TLine=array of TVector2;
var
  A,B:TLine;
  I,J,F,G,K,N:Integer;
  S,T,D,L,R,LengthA,LengthB,Cosine,Run,Arm,Sign,Coef:Single;
  Q,U,V,W,First,Last,ControlA,ControlB,Prev,P:TVector2;
  function Cross(const X,Y:TVector2):Single;inline;
  begin Result:=X.X*Y.Y-X.Y*Y.X end;
  function Dot(const X,Y:TVector2):Single;inline;
  begin Result:=X.X*Y.X+X.Y*Y.Y end;
  function Len(const X:TVector2):Single;inline;
  begin Result:=Sqrt(Dot(X,X)) end;
  function Side(const Strip:TRibbonEdgePointArray;ToOther:TVector2):TLine;
  var I,H,Start,Step:Integer;Test:TVector2;TakeLeft:Boolean;
  begin
    Result:=nil;H:=High(Strip);if H<1 then Exit;
    Start:=0;Step:=1;
    if Len(Mid(Strip[H])-Center)<Len(Mid(Strip[0])-Center) then begin Start:=H;Step:=-1 end;
    with Strip[Start] do Test:=Vector2(Left.X-Right.X,Left.Z-Right.Z);
    TakeLeft:=Dot(Test,ToOther)>0;
    SetLength(Result,H+1);
    for I:=0 to H do with Strip[Start+I*Step] do
      if TakeLeft then Result[I]:=Vector2(Left.X,Left.Z)
      else Result[I]:=Vector2(Right.X,Right.Z)
  end;
  function Available(const Edge:TLine;Index:Integer;Origin:TVector2):Single;
  var I:Integer;
  begin
    Result:=Len(Edge[Index]-Origin);
    for I:=Index+1 to High(Edge) do Result+=Len(Edge[I]-Edge[I-1])
  end;
  function Advance(const Edge:TLine;Index:Integer;Origin:TVector2;Distance:Single):TVector2;
  var I:Integer;D:Single;
  begin
    Result:=Origin;
    for I:=Index to High(Edge) do begin
      D:=Len(Edge[I]-Result);
      if (D>1e-4) and (D>=Distance) then Exit(Result+(Edge[I]-Result)*(Distance/D));
      Result:=Edge[I];Distance-=D
    end
  end;
begin
  Result:=False;Corner:=Default(TEntryCorner);
  if (Length(Arc)<2) or (Length(Branch)<2) or (Radius<0.25) then Exit;
  Cosine:=Dot(ArcDir,BranchDir);
  if Abs(Cosine)>0.97 then Exit;
  A:=Side(Arc,BranchDir);B:=Side(Branch,ArcDir);
  F:=-1;G:=-1;
  for I:=1 to High(A) do begin
    U:=A[I]-A[I-1];
    for J:=1 to High(B) do begin
      V:=B[J]-B[J-1];D:=Cross(U,V);
      if Abs(D)<0.0001 then Continue;
      W:=B[J-1]-A[I-1];S:=Cross(W,V)/D;T:=Cross(W,U)/D;
      if (S< -1e-4) or (S>1.0001) or (T< -1e-4) or (T>1.0001) then Continue;
      Q:=A[I-1]+U*S;F:=I;G:=J;Break
    end;
    if F>=0 then Break
  end;
  if F<0 then Exit;
  LengthA:=Available(A,F,Q);LengthB:=Available(B,G,Q);
  R:=EnsureRange(Radius,1.4,6.0);
  Run:=Min(8.0,R*Sqrt((1+Cosine)/(1-Cosine)));
  Run:=Min(Run,Min(LengthA,LengthB)-0.07);
  if Run<0.65 then Exit;
  First:=Advance(A,F,Q,Run);Last:=Advance(B,G,Q,Run);
  U:=First-Q;V:=Last-Q;
  if (Dot(U,ArcDir)<0.76*Run) or (Dot(V,BranchDir)<0.76*Run) then Exit;
  L:=Cross(U,V);
  if Abs(L)<0.22*Run*Run then Exit;
  Sign:=Math.Sign(L);
  { A cubic approximates a circular curb return, tangent on each end.
    Withdraw the ends a few centimetres to share one integer carve. }
  First:=First-BranchDir*0.04;Last:=Last-ArcDir*0.04;
  Arm:=Min(0.65,4.0/3.0*Sqrt((1-Cosine)/(1+Cosine))*
    Tan(0.25*ArcCos(-Cosine)));
  ControlA:=First-U*Arm;ControlB:=Last-V*Arm;
  N:=EnsureRange(Ceil(Run*1.6),4,14);
  SetLength(Corner.Outline,N+2);
  Corner.Outline[0].X:=Center.X;Corner.Outline[0].Z:=Center.Y;
  Prev:=First;
  for K:=0 to N do begin
    T:=K/N;S:=1-T;Coef:=3*S*T;
    P:=First*(S*S*S)+ControlA*(Coef*S)+ControlB*(Coef*T)+Last*(T*T*T);
    if (K>0) and (Sign*Cross(Prev-Center,P-Center)<0.0001) then begin
      Corner.Outline:=nil;Exit
    end;
    if Sign>0 then I:=K+1 else I:=N+1-K;
    Corner.Outline[I].X:=P.X;Corner.Outline[I].Z:=P.Y;
    Prev:=P
  end;
  Corner.Apex:=Q;Corner.Tip:=First;
  Corner.Cut:=Max(0.0,Dot(Last-Center,BranchDir)+0.4);
  Result:=True
end;


function ThroughMarkings(const Edges:TRibbonEdgePointArray;
  const Entries:TEntryStrips):TMarkingRuns;
const Border=0.075;
var I,J,N,Parts,Prev,Mask,Used:Integer;
    Part,E:TRibbonEdgePoint;Run:TMarkingRun;
  function AtEntry(const P:TXZ):Boolean;
  var A,B,D:TVector2;T,L:Single;F,H:Integer;
    function OnReturn(const C:TEntryCorner):Boolean;
    var Delta:TVector2;U,Len2:Single;
    begin
      Result:=False;
      if Length(C.Outline)=0 then Exit;
      Delta:=C.Tip-C.Apex;Len2:=Sqr(Delta.X)+Sqr(Delta.Y);
      if Len2<0.01 then Exit;
      U:=EnsureRange(((P.X-C.Apex.X)*Delta.X+(P.Z-C.Apex.Y)*Delta.Y)/Len2,0.0,1.0);
      Result:=Sqr(P.X-C.Apex.X-U*Delta.X)+Sqr(P.Z-C.Apex.Y-U*Delta.Y)<=Sqr(0.55)
    end;
  begin
    for F:=0 to High(Entries) do with Entries[F] do begin
      if OnReturn(Corners[0]) or OnReturn(Corners[1]) then Exit(True);
      for H:=1 to High(Edges) do begin
        A:=Mid(Edges[H-1]);B:=Mid(Edges[H]);D:=B-A;L:=D.X*D.X+D.Y*D.Y;
        if L<1e-6 then Continue;
        T:=((P.X-A.X)*D.X+(P.Z-A.Y)*D.Y)/L;
        { A clamped endpoint distance would reach through the inner edge
          of a narrow island if a wide road ends on its centre line. }
        if (T< -0.02) or (T>1.02) then Continue;
        if Sqr(P.X-A.X-D.X*T)+Sqr(P.Z-A.Y-D.Y*T)<=Sqr(HalfWidth+0.65) then Exit(True)
      end
    end;
    Result:=False
  end;
  procedure Add(const Edge:TRibbonEdgePoint);
  begin
    if Used=Length(Run.Edges) then SetLength(Run.Edges,Used*2+4);
    Run.Edges[Used]:=Edge;
    Run.Edges[Used].Right:=Mix(Edge.Right,Edge.Left,Run.R);
    Run.Edges[Used].Left:=Mix(Edge.Right,Edge.Left,Run.L);
    Inc(Used)
  end;
  procedure Finish;
  begin
    if Used<2 then Exit;
    SetLength(Run.Edges,Used);
    if N=Length(Result) then SetLength(Result,2*N+4);
    Result[N]:=Run;Inc(N);Run.Edges:=nil;Used:=0
  end;
begin
  Result:=nil;Used:=0;Prev:=-1;N:=0;
  if Length(Edges)<2 then Exit;
  for I:=1 to High(Edges) do begin
    Parts:=Max(1,Min(1024,Ceil((Edges[I].AccumLen-Edges[I-1].AccumLen)/1.0)));
    for J:=0 to Parts-1 do begin
      Part:=Section(Edges[I-1],Edges[I],(J+0.5)/Parts);
      Mask:=Ord(AtEntry(Part.Right))+2*Ord(AtEntry(Part.Left));
      if Mask=Prev then Continue;
      E:=Section(Edges[I-1],Edges[I],J/Parts);
      if Prev>=0 then begin
        if J>0 then Add(E);
        Finish
      end;
      Prev:=Mask;Run.R:=Border*(Mask and 1);Run.L:=1-Border*(Mask shr 1);
      Add(E)
    end;
    Add(Edges[I])
  end;
  Finish;SetLength(Result,N)
end;
end.

unit Osm3dJoinedDecks;
{$mode objfpc}{$H+}

{ Two directions on one physical deck. Each side has a pair of converging
  ribbons at the near bank. The return carriageway may be split into two
  OSM ways before the river. Use a single grid of transverse rows, including
  every joint, even if the forks end at different chainages. }
interface

uses Osm3dGeomBridges;

function JoinDeckPair(var Spans:TBridgeSpecArray;
  InCore,InRamp,ForwardSpan,OutCore,OutRamp,ReturnLink,ReturnSpan:Int64):Boolean;
procedure JoinSurveyedDecks(var Spans:TBridgeSpecArray);

implementation
uses Math, Osm3dGeoMath, Osm3dBridgeDetails;

type
  TPiece=(pcIn,pcInRamp,pcForward,pcOut,pcOutRamp,pcLink,pcReturn);
  TRow=record
    S,Median,Height:Double;
    Outer,Stripe:array[0..1] of Double;
  end;
  TRows=array of TRow;
  TPoint=record Axis,Outer,Y:Double end;

function JoinDeckPair(var Spans:TBridgeSpecArray;
  InCore,InRamp,ForwardSpan,OutCore,OutRamp,ReturnLink,ReturnSpan:Int64):Boolean;
const
  ForwardPieces=[pcIn,pcInRamp,pcForward];
  ForkPieces=[pcIn,pcInRamp,pcOut,pcOutRamp];
  RampPieces=[pcInRamp,pcOutRamp];
var
  P:array[TPiece] of ^TBridgeSpec;
  Part:TPiece;
  Start,Dir:TXZ;
  Rows:TRows;
  TIn,TOut,Split,Far,Last,LockAt,GradeRun,Top,EndY,EndGrade:Double;
  X0,X1:array[0..1] of Double;
  ReturnEnd,EndIn,EndOut,AtSplit,FarEnd,LockRow:Integer;
  A,B:TPoint;
  I,J:Integer;
  function Bind(K:TPiece;Id:Int64):Boolean;
  var N,U:Integer;
  begin
    Result:=False; P[K]:=nil;
    if Id=0 then Exit;
    for N:=0 to High(Spans) do if Spans[N].WayId=Id then begin
      if P[K]<>nil then Exit;
      P[K]:=@Spans[N];
    end;
    if P[K]=nil then Exit;
    with P[K]^ do begin
      if (OneWayLanes<1) or (OneWayLanes>8) or
         (Length(Center)<2) or (Length(Sections)<>Length(Center)) or
         (Length(CenterY)<>Length(Center)) or (Width<4) or (Width>26) or
         WeldJoints or CommonDeck or SharedLanding or (Length(Tracks)<>0) or
         Details.Suspension or (MedianWith<>0) or (CurbSign<>0) then Exit;
      for U:=0 to High(Sections) do with Sections[U] do
        if WalkPositive or WalkNegative or
           ((K<>pcReturn) and (HasTip or ((OpenSide<>0) and not (K in ForkPieces)))) or
           ((K=pcReturn) and (OpenSide>0)) then Exit;
    end;
    Result:=True;
  end;
  function AtNode(K:TPiece;Farther:Boolean):Integer;inline;
  begin
    if Farther=(K in ForwardPieces) then Result:=High(P[K]^.Center) else Result:=0;
  end;
  function Connected(K,N:TPiece):Boolean;
  var U,V:Integer;
  begin
    U:=Ord(K in ForwardPieces);V:=Ord(not (N in ForwardPieces));
    Result:=(P[K]^.EndNodes[U]<>0) and (P[K]^.EndNodes[U]=P[N]^.EndNodes[V]);
  end;
  function Mid(const U,V:TXZ):TXZ;inline;
  begin Result.X:=0.5*(U.X+V.X);Result.Z:=0.5*(U.Z+V.Z) end;
  function Along(const V:TXZ):Double;inline;
  begin Result:=(V.X-Start.X)*Dir.X+(V.Z-Start.Z)*Dir.Z end;
  function Across(const V:TXZ):Double;inline;
  begin Result:=(V.Z-Start.Z)*Dir.X-(V.X-Start.X)*Dir.Z end;
  function At(S,L:Double):TXZ;inline;
  begin Result.X:=Start.X+S*Dir.X-L*Dir.Z;Result.Z:=Start.Z+S*Dir.Z+L*Dir.X end;
  function Interp(Y0,Y1,T:Double):Double;inline;
  begin Result:=Y0+(Y1-Y0)*T end;
  function Ease(T:Double):Double;inline;
  begin T:=EnsureRange(T,0.0,1.0);Result:=T*T*(3-2*T) end;
  function Sample(K:TPiece;S:Double):TPoint;
  var Lo,Hi,M:Integer;T:Double;
  begin
    with P[K]^ do begin
      Lo:=AtNode(K,False); Hi:=AtNode(K,True);
      while Abs(Hi-Lo)>1 do begin
        M:=(Lo+Hi) div 2;
        if Along(Center[M])<S then Lo:=M else Hi:=M;
      end;
      T:=EnsureRange((S-Along(Center[Lo]))/(Along(Center[Hi])-Along(Center[Lo])),0.0,1.0);
      Result.Axis:=Interp(Across(Center[Lo]),Across(Center[Hi]),T);
      Result.Outer:=Interp(Across(Sections[Lo].Negative),Across(Sections[Hi].Negative),T);
      Result.Y:=Interp(CenterY[Lo],CenterY[Hi],T);
    end;
  end;
  function Opposite(S:Double):TPoint;
  begin
    if S<Split then Result:=Sample(pcLink,S) else Result:=Sample(pcReturn,S);
  end;
  function Extend(ToS:Double):Integer;
  var U,N,First:Integer;FromS:Double;
  begin
    First:=High(Rows);FromS:=Rows[First].S;
    N:=Max(1,Ceil((ToS-FromS)/4));
    SetLength(Rows,First+N+1);
    for U:=1 to N do Rows[First+U].S:=Interp(FromS,ToS,U/N);
    Result:=High(Rows);
  end;
  function Section(var R:TRow):Boolean;
  var U:Integer;F,S,Gap,Height0:Double;L,M:TPoint;
  begin
    Result:=False;
    S:=R.S;
    L:=Sample(pcForward,S); M:=Opposite(S);
    { Keep the outer parapets of the surveyed long span. At the approach
      monotonically spread the *whole* paved width, then partition it into
      individual lanes. Two independent fork curves would pinch the kerb. }
    for U:=0 to 1 do
      if S<Split then R.Outer[U]:=Interp(X0[U],X1[U],Ease(S/Split))
      else if U=0 then R.Outer[U]:=L.Outer else R.Outer[U]:=M.Outer;
    Gap:=(L.Axis-M.Axis)-0.5*(P[pcForward]^.Width+P[pcReturn]^.Width);
    if (Gap>0.5) or (Gap< -3.2) then Exit;
    R.Median:=0.5*(L.Axis+M.Axis);
    if S<Split then R.Median:=Interp(0,0.5*(R.Outer[0]+R.Outer[1]),Ease(S/Split));
    { The return way reaches the far shore first. Use its last exact
      endpoint, then taper to the independent edge of the longer way. }
    if S>LockAt-24 then begin
      if S<=Far then R.Median:=Interp(R.Median,M.Axis+P[pcReturn]^.Width*0.5,Ease((S-LockAt+24)/24))
      else R.Median:=Interp(M.Axis+P[pcReturn]^.Width*0.5,L.Axis-P[pcForward]^.Width*0.5,Ease((S-Far)/(Last-Far)));
    end;
    { Approach road widths include their outer margins. At the single
      deck the merge stripe belongs on a lane boundary, not a margin. }
    R.Stripe[0]:=Interp(R.Median,R.Outer[0],P[pcIn]^.OneWayLanes/P[pcForward]^.OneWayLanes);
    R.Stripe[1]:=Interp(R.Median,R.Outer[1],P[pcOut]^.OneWayLanes/P[pcReturn]^.OneWayLanes);
    if (R.Outer[0]-R.Median<12) or (R.Median-R.Outer[1]<12) then Exit;

    { Start at the higher landing. A cubic runout joins the measured
      profile with its original tangent. Never interpolate different bank
      heights as a cross-slope between two lanes. }
    Height0:=L.Y;
    if S>=LockAt-18 then Height0:=Interp(L.Y,M.Y,Ease((S-LockAt+18)/18));
    if S>Far then Height0:=Interp(M.Y,L.Y,Ease((S-Far)/(Last-Far)));
    if S<GradeRun then begin
      F:=S/GradeRun;
      R.Height:=Interp(Top,EndY,Ease(F))+GradeRun*EndGrade*F*F*(F-1);
    end else R.Height:=Height0;
    Result:=True;
  end;
  procedure Install(K:TPiece;LowRow,HighRow:Integer);
  var T,N,Side,U,V,Offset:Integer;Ax,Inner,Outside:Double;Q:TPoint;
      Centres:TXZArray;Heights:TSingleArray;Sec:TBridgeDeckSections;
  begin
    Side:=Ord(not (K in ForwardPieces));
    N:=HighRow-LowRow;
    SetLength(Centres,N+1);SetLength(Heights,N+1);SetLength(Sec,N+1);
    for T:=0 to N do begin
      U:=LowRow+T;
      if Side=0 then V:=T else V:=N-T;
      with Rows[U] do begin
        Q:=Sample(K,S);Ax:=Q.Axis;
        Centres[V]:=At(S,Ax);Heights[V]:=Height;
        Inner:=Median;Outside:=Outer[Side];
        if K in ForkPieces then begin
          if K in RampPieces then Inner:=Stripe[Side] else Outside:=Stripe[Side];
          if T<N then begin
            Offset:=V-Side;
            if K in RampPieces then Sec[Offset].OpenSide:=1
            else begin
              Sec[Offset].OpenSide:=-1;
              { Give the short entry one edge stripe. Alternating the
                UV inset also shifted every lane across the whole road. }
              Sec[Offset].MergeStripe:=True;
            end;
          end;
        end;
        Sec[V].Positive:=At(S,Inner);
        Sec[V].Negative:=At(S,Outside);
        { Reuse all stations of the return span. Preserve the outside,
          including any additional lane fork, its tip and its markings.
          Its *inside* edge also becomes the forward deck's inside edge. }
        if K=pcReturn then begin
          Centres[V]:=P[K]^.Center[V];
          Sec[V]:=P[K]^.Sections[V];
          if V>LockRow then Sec[V].Positive:=At(S,Inner)
          else Heights[V]:=P[K]^.CenterY[V];
        end;
        if (K=pcForward) and (U<=ReturnEnd) and (U>=ReturnEnd-LockRow) then begin
          Sec[V].Positive:=P[pcReturn]^.Sections[ReturnEnd-U].Positive;
          Heights[V]:=P[pcReturn]^.CenterY[ReturnEnd-U];
        end;
      end;
    end;
    with P[K]^ do begin
      if K in [pcIn,pcOut] then begin
        BankNode[Side]:=Center[AtNode(K,False)];
        JoinedTaper[Side]:=True;
      end;
      Center:=Centres;CenterY:=Heights;Sections:=Sec;
      SetLength(AccumLen,N+1);AccumLen[0]:=0;
      for T:=1 to N do AccumLen[T]:=AccumLen[T-1]+
        Sqrt(Sqr(Center[T].X-Center[T-1].X)+Sqr(Center[T].Z-Center[T-1].Z)+Sqr(CenterY[T]-CenterY[T-1]));
      if not (K in RampPieces) then Details.PositiveRail:=brNone;
    end;
  end;
begin
  Result:=False;
  if not Bind(pcIn,InCore) or not Bind(pcInRamp,InRamp) or not Bind(pcForward,ForwardSpan)
     or not Bind(pcOut,OutCore) or not Bind(pcOutRamp,OutRamp) or not Bind(pcLink,ReturnLink)
     or not Bind(pcReturn,ReturnSpan) then Exit;
  if not Connected(pcIn,pcForward) or not Connected(pcInRamp,pcForward) or
     not Connected(pcOut,pcLink) or not Connected(pcOutRamp,pcLink) or
     not Connected(pcLink,pcReturn) then Exit;
  if (P[pcIn]^.OneWayLanes+P[pcInRamp]^.OneWayLanes<>P[pcForward]^.OneWayLanes) or
     (P[pcOut]^.OneWayLanes+P[pcOutRamp]^.OneWayLanes<>P[pcReturn]^.OneWayLanes) or
     (P[pcLink]^.OneWayLanes<>P[pcReturn]^.OneWayLanes) then Exit;
  Start:=Mid(P[pcIn]^.Center[0],P[pcOut]^.Center[AtNode(pcOut,False)]);
  Dir:=Mid(P[pcForward]^.Center[AtNode(pcForward,True)],P[pcReturn]^.Center[0]);
  Dir.X-=Start.X;Dir.Z-=Start.Z;
  Last:=Hypot(Dir.X,Dir.Z);
  if (Last<145) or (Last>2000) then Exit;
  Dir.X/=Last;Dir.Z/=Last;
  for Part:=Low(TPiece) to High(TPiece) do with P[Part]^ do begin
    if Layer<>P[pcIn]^.Layer then Exit;
    for I:=1 to High(Center) do begin
      J:=I-1;
      if Part in ForwardPieces then begin
        if Along(Center[I])<=Along(Center[J])+0.03 then Exit;
      end else if Along(Center[I])>=Along(Center[J])-0.03 then Exit;
    end;
    if (Part in ForkPieces) and (Abs(Along(Center[AtNode(Part,False)]))>0.7) then Exit;
  end;
  TIn:=Along(P[pcForward]^.Center[0]);
  TOut:=Along(P[pcLink]^.Center[AtNode(pcLink,False)]);
  Split:=Along(P[pcReturn]^.Center[AtNode(pcReturn,False)]);
  Far:=Along(P[pcReturn]^.Center[0]);
  Last:=Along(P[pcForward]^.Center[AtNode(pcForward,True)]);
  if (TOut<14) or (TIn<TOut+0.5) or (TIn>60) or (Split<TIn+12) or
    (Split>110) or (Far<Split+70) or (Last<Far+2) or (Last>Far+24) then Exit;
  X0[0]:=Across(P[pcInRamp]^.Sections[0].Negative);
  X0[1]:=Across(P[pcOutRamp]^.Sections[AtNode(pcOutRamp,False)].Negative);
  X1[0]:=Sample(pcForward,Split).Outer;X1[1]:=Sample(pcReturn,Split).Outer;
  Top:=-1e9;
  for Part:=Low(TPiece) to High(TPiece) do if Part in ForkPieces then
    Top:=Max(Top,P[Part]^.CenterY[AtNode(Part,False)]);
  for Part:=Low(TPiece) to High(TPiece) do if Part in ForkPieces then
    if Top-P[Part]^.CenterY[AtNode(Part,False)]>3.0 then Exit;
  LockRow:=0;
  with P[pcReturn]^ do begin
    for I:=0 to High(Sections) do if Sections[I].HasTip or
      (Sections[I].OpenSide<>0) then LockRow:=I;
    LockAt:=Along(Center[LockRow]);
  end;
  if LockAt<Split+70 then Exit;
  GradeRun:=Min(LockAt-35,Max(145.0,Split+30));
  A:=Sample(pcForward,GradeRun);B:=Sample(pcForward,GradeRun+8);
  EndY:=A.Y;EndGrade:=(B.Y-A.Y)/8;
  if (Abs(EndGrade)>0.06) or (Abs(Top-EndY)>GradeRun*0.05) then Exit;
  SetLength(Rows,1);Rows[0].S:=0;
  EndOut:=Extend(TOut);EndIn:=Extend(TIn);
  AtSplit:=Extend(Split);
  ReturnEnd:=AtSplit+High(P[pcReturn]^.Center);
  SetLength(Rows,ReturnEnd+1);
  for I:=AtSplit+1 to ReturnEnd do Rows[I].S:=Along(P[pcReturn]^.Center[ReturnEnd-I]);
  FarEnd:=Extend(Last);
  for I:=0 to High(Rows) do if not Section(Rows[I]) then Exit;
  { Validation above precedes all writes. An incomplete OSM snapshot keeps
    its ordinary, independent decks instead of losing one ramp. }
  Install(pcIn,0,EndIn);Install(pcInRamp,0,EndIn);Install(pcForward,EndIn,FarEnd);
  Install(pcOut,0,EndOut);Install(pcOutRamp,0,EndOut);Install(pcLink,EndOut,AtSplit);
  Install(pcReturn,AtSplit,ReturnEnd);
  P[pcForward]^.MedianWith:=ReturnSpan;
  P[pcLink]^.MedianWith:=ForwardSpan;
  P[pcReturn]^.MedianWith:=ForwardSpan;
  Result:=True;
end;

procedure JoinSurveyedDecks(var Spans:TBridgeSpecArray);
begin
  {$I landmarks/GardenRingDecks.inc}
end;
end.

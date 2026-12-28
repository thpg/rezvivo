unit Osm3dRoadFacets;
{$mode objfpc}{$H+}
{ Choose road diagonals from the sampled, welded heights during generation.
  Integer carving preserves all boundaries but a narrow ear on a bend can
  turn a centimetre of relief into a nearly vertical wall. Only change the
  diagonal inside ONE road panel. Never move a footprint, texture seam,
  deck edge or painted seam. At a fixed diagonal, fit the grade of the
  participating road vertices while preserving all hard anchors. }
interface

uses CastleVectors, Osm3dGroundComposite;
type TGradePinTest=function(Ctx:Pointer;PoolIndex:Integer):Boolean;
function TriangulateRoadGrades(G:TGroundCompositeMesh;out Adjusted:Integer;
  Pinned:TGradePinTest=nil;Ctx:Pointer=nil):Integer;

implementation

uses Math, Osm3dGenerationProgress;

type
  TFace=record
    Tri: Integer;
    Next:array[0..2] of Integer;
  end;

function Span2(const A,B:TVector3):Double;inline;
begin
  Result:=Sqr(Double(B.X)-A.X)+Sqr(Double(B.Z)-A.Z);
end;

function SignedArea(const A,B,C:TVector3):Double;inline;
begin
  Result:=(Double(B.Z)-A.Z)*(Double(C.X)-A.X)-(Double(B.X)-A.X)*(Double(C.Z)-A.Z);
end;

function MaxSide2(const A,B,C:TVector3):Double;inline;
begin
  Result:=Max(Span2(A,B),Max(Span2(A,C),Span2(B,C)));
end;

function Gradient2(const A,B,C:TVector3;Area:Double):Double;inline;
var H,K,DX,DZ:Double;
begin
  H:=B.Y-A.Y; K:=C.Y-A.Y;
  DX:=H*(Double(C.Z)-A.Z)-K*(Double(B.Z)-A.Z);
  DZ:=K*(Double(B.X)-A.X)-H*(Double(C.X)-A.X);
  Result:=(DX*DX+DZ*DZ)/Max(1.e-20,Area*Area);
end;

function TriangulateRoadGrades(G:TGroundCompositeMesh;out Adjusted:Integer;
  Pinned:TGradePinTest;Ctx:Pointer):Integer;
type TIndexList=array of Integer;
var
  Faces:array of TFace;
  Head,Work:TIndexList;
  Count,N,I,J,RoundNo,Before:Integer;

  function Vertex(F,K:Integer):Integer;inline;
  begin
    Result:=G.Indices[Faces[F].Tri*3+K];
  end;
  function Pool(V:Integer):Integer;inline;
  begin
    Result:=G.Verts[V].PoolIdx;
  end;
  procedure Link(F:Integer);
  var K,P:Integer;
  begin
    for K:=0 to 2 do begin
      P:=Pool(Vertex(F,K));
      Faces[F].Next[K]:=Head[P];
      Head[P]:=F*3+K+1;
    end;
  end;
  procedure Unlink(F:Integer);
  var K,E:Integer;Ptr:PInteger;
  begin
    for K:=0 to 2 do begin
      Ptr:=@Head[Pool(Vertex(F,K))];
      E:=F*3+K+1;
      while Ptr^<>E do begin
        if Ptr^=0 then Exit;
        Ptr:=@Faces[(Ptr^-1) div 3].Next[(Ptr^-1) mod 3];
      end;
      Ptr^:=Faces[F].Next[K];
    end;
  end;
  function PairAt(F,A,B:Integer;out D:Integer):Integer;
  var E,K,Other,U,V:Integer;
  begin
    Result:=-1;
    E:=Head[Pool(B)];
    while E>0 do begin
      Other:=(E-1) div 3;K:=(E-1) mod 3;
      E:=Faces[Other].Next[K];
      if Other=F then Continue;
      U:=Vertex(Other,K);
      V:=Vertex(Other,(K+1) mod 3);
      if Pool(V)<>Pool(A) then Continue;
      if (Result>=0) or (G.OsmIdOf(U)<>G.OsmIdOf(A)) or
        (G.MatIdOf(U)<>G.MatIdOf(A)) or
        (G.TriTileKeyOf(Faces[F].Tri)<>G.TriTileKeyOf(Faces[Other].Tri)) or
        ((G.UVOf(B)-G.UVOf(U)).LengthSqr>1.e-9) or
        ((G.UVOf(A)-G.UVOf(V)).LengthSqr>1.e-9) then Exit(-1);
      D:=Vertex(Other,(K+2) mod 3);
      Result:=Other;
    end;
  end;
  function Thin(F:Integer):Boolean;
  var A,B,C:TVector3;Area,L:Double;
  begin
    A:=G.PositionOf(Vertex(F,0));B:=G.PositionOf(Vertex(F,1));C:=G.PositionOf(Vertex(F,2));
    Area:=SignedArea(A,B,C);L:=MaxSide2(A,B,C);
    Result:=(Area>0) and (Area*Area<0.36*L) and (Area<L*0.22) and
      (Gradient2(A,B,C,Area)>Sqr(0.165));
  end;
  function Improve(F:Integer):Boolean;
  var IA,IB,IC,ID,Other,K:Integer;A,B,C,D:TVector3;
      L0,L1,L2,Old1,Old2,New1,New2,Peak,After,Quality,NewQuality:Double;
  begin
    Result:=False;
    A:=G.PositionOf(Vertex(F,0));B:=G.PositionOf(Vertex(F,1));C:=G.PositionOf(Vertex(F,2));
    L0:=Span2(A,B);L1:=Span2(B,C);L2:=Span2(C,A);
    K:=0;
    if (L1>L0) and (L1>=L2) then K:=1 else if (L2>L0) and (L2>L1) then K:=2;
    IA:=Vertex(F,K);IB:=Vertex(F,(K+1) mod 3);IC:=Vertex(F,(K+2) mod 3);
    Other:=PairAt(F,IA,IB,ID);
    if Other<0 then Exit;
    A:=G.PositionOf(IA);B:=G.PositionOf(IB);C:=G.PositionOf(IC);D:=G.PositionOf(ID);
    Old1:=SignedArea(A,B,C);Old2:=SignedArea(B,A,D);
    New1:=SignedArea(A,D,C);New2:=SignedArea(D,B,C);
    if (Old1<=0) or (Old2<=0) or (New1<=0) or (New2<=0) then Exit;
    Quality:=Min(Old1/MaxSide2(A,B,C),Old2/MaxSide2(B,A,D));
    NewQuality:=Min(New1/MaxSide2(A,D,C),New2/MaxSide2(D,B,C));
    if NewQuality<Quality*1.04 then Exit;
    Peak:=Max(Gradient2(A,B,C,Old1),Gradient2(B,A,D,Old2));
    After:=Max(Gradient2(A,D,C,New1),Gradient2(D,B,C,New2));
    if After>=Peak*0.81 then Exit;
    Unlink(F);Unlink(Other);
    G.SetTriangle(Faces[F].Tri,IA,ID,IC);
    G.SetTriangle(Faces[Other].Tri,ID,IB,IC);
    Link(F);Link(Other);
    Result:=True;
  end;
  { Along a road boundary or a non-convex cut the old diagonal is fixed.
    Solve for the small residual across the thin tip. The height constraint
    is in metres normal to the longest edge, not its length. Also include
    incident faces, so a change cannot simply push a ridge into the next
    short triangle. Degrees of freedom are restricted to the original
    needles and never include a fixed elevation. }
  procedure FitBoundaryGrades;
  const MaxAdjustment=0.045;
  type
    TSample=record
      P:Integer;
      Change:Double;
    end;
    TBound=record
      A,B,C:Integer;
      W,T,Residual,Limit,Divisor:Double;
    end;
  var
    Touched:array of Boolean;
    Nearby,Changed:TIndexList;
    Samples:array of TSample;
    Limits:array of TBound;
    Active,WatchN,NumSamples,NumLimits,F,V,K,LoopNo:Integer;
    Maximum,Delta,Error:Double;
    Pos:TVector3;

    procedure Watch(P:Integer);
    var E,S:Integer;
    begin
      E:=Head[P];
      if E<1 then Exit;
      if Active=Length(Changed) then SetLength(Changed,Max(32,2*Active));
      Changed[Active]:=P;Inc(Active);
      { A negative list head records a visited vertex. The original
        incident faces can be collected once and the link released. }
      Head[P]:=-1;
      while E>0 do begin
        S:=(E-1) div 3;
        if not Touched[S] then begin
          Touched[S]:=True;
          if WatchN=Length(Nearby) then SetLength(Nearby,Max(128,2*WatchN));
          Nearby[WatchN]:=S;Inc(WatchN);
        end;
        E:=Faces[S].Next[(E-1) mod 3];
      end;
    end;
    procedure Bound(Index:Integer);
    var
      IA,IB,IC,E:Integer;
      A,B,C:TVector3;
      L0,L1,L2,Area,H,T,Grade,Limit,Diff,D:Double;
    begin
      A:=G.PositionOf(Vertex(Index,0));B:=G.PositionOf(Vertex(Index,1));
      C:=G.PositionOf(Vertex(Index,2));
      L0:=Span2(A,B);L1:=Span2(B,C);L2:=Span2(C,A);
      E:=0;
      if (L1>L0) and (L1>=L2) then E:=1 else if (L2>L0) and (L2>L1) then E:=2;
      IA:=Vertex(Index,E);IB:=Vertex(Index,(E+1) mod 3);IC:=Vertex(Index,(E+2) mod 3);
      A:=G.PositionOf(IA);B:=G.PositionOf(IB);C:=G.PositionOf(IC);
      L0:=Span2(A,B);
      Area:=SignedArea(A,B,C);
      if (Area<=0) or (L0<1.e-9) then Exit;
      T:=((C.X-A.X)*Double(B.X-A.X)+(C.Z-A.Z)*Double(B.Z-A.Z))/L0;
      H:=Area/Sqrt(L0);
      Grade:=Sqr(Double(B.Y)-A.Y)/L0;
      Diff:=Double(C.Y)-A.Y-T*(B.Y-A.Y);
      Limit:=H*Sqrt(Max(Sqr(0.055),Sqr(0.151)-Grade));
      if (H>0.60) or (Area>L0*0.22) then
        Limit:=Max(Abs(Diff),Limit); { a true incline, not an ear }
      if Abs(Diff)+2*MaxAdjustment<Limit then Exit;
      IA:=Max(0,-Head[Pool(IA)]);IB:=Max(0,-Head[Pool(IB)]);IC:=Max(0,-Head[Pool(IC)]);
      D:=Sqr(1-T)*Ord(IA>0)+T*T*Ord(IB>0)+Ord(IC>0);
      if D<1.e-5 then Exit;
      Limits[NumLimits].A:=IA;
      Limits[NumLimits].B:=IB;
      Limits[NumLimits].C:=IC;
      Limits[NumLimits].W:=1-T;
      Limits[NumLimits].T:=T;
      Limits[NumLimits].Residual:=Diff;
      Limits[NumLimits].Divisor:=1/D;
      Limits[NumLimits].Limit:=Limit;
      Inc(NumLimits);
    end;
    procedure Apply(Index:Integer;Step:Double);inline;
    var D:Double;
    begin
      if Index=0 then Exit;
      D:=EnsureRange(Samples[Index].Change+Step,-MaxAdjustment,MaxAdjustment);
      Maximum:=Max(Maximum,Abs(Samples[Index].Change-D));
      Samples[Index].Change:=D;
    end;
  begin
    Active:=0;WatchN:=0;Nearby:=nil;Changed:=nil;
    SetLength(Touched,Count);
    for F:=0 to Count-1 do
      if Thin(F) then for K:=0 to 2 do Watch(Pool(Vertex(F,K)));
    if Active=0 then Exit;
    SetLength(Samples,Active+1);
    NumSamples:=0;
    for K:=0 to Active-1 do begin
      V:=Changed[K];
      if Assigned(Pinned) and Pinned(Ctx,V) then begin Head[V]:=0;Continue end;
      Inc(NumSamples);
      Samples[NumSamples].P:=V;
      Head[V]:=-NumSamples;
    end;
    NumLimits:=0;SetLength(Limits,WatchN);
    for K:=0 to WatchN-1 do Bound(Nearby[K]);
    for LoopNo:=1 to 24 do begin
      Maximum:=0;
      for K:=0 to NumLimits-1 do with Limits[K] do begin
        Error:=Residual+Samples[C].Change-W*Samples[A].Change-T*Samples[B].Change;
        if Abs(Error)<=Limit then Continue;
        Delta:=(Error-EnsureRange(Error,-Limit,Limit))*Divisor;
        Apply(A,W*Delta);Apply(B,T*Delta);Apply(C,-Delta);
      end;
      if Maximum<0.000002 then Break;
      if LoopNo and 3=0 then CheckGenerationCancelled;
    end;
    for K:=1 to NumSamples do with Samples[K] do if Abs(Change)>0.0000001 then begin
      Pos:=G.Pool.PositionOf(P);
      Pos.Y+=Change;
      G.Pool.SetPosition(P,Pos);
      Inc(Adjusted);
    end;
  end;
begin
  Result:=0;Adjusted:=0;
  Faces:=nil;Work:=nil;
  if (G=nil) or (G.TriangleCount=0) then Exit;
  Count:=0;N:=0;
  for I:=0 to G.TriangleCount-1 do begin
    if I and 65535=0 then CheckGenerationCancelled;
    J:=G.Indices[3*I];
    if not (G.MatIdOf(J) in [24..27]) or (G.OsmIdOf(J)<=0) then Continue;
    if Count=Length(Faces) then SetLength(Faces,Max(256,Count*2));
    Faces[Count].Tri:=I;
    if Thin(Count) then begin
      if N=Length(Work) then SetLength(Work,Max(64,N*2));
      Work[N]:=Count;Inc(N);
    end;
    Inc(Count);
  end;
  if N=0 then Exit;
  SetLength(Head,G.Pool.Count);
  for I:=0 to Count-1 do Link(I);
  for RoundNo:=1 to 5 do begin
    Before:=Result;
    for I:=0 to N-1 do
      if Thin(Work[I]) and Improve(Work[I]) then Inc(Result);
    if Result=Before then Break;
  end;
  FitBoundaryGrades;
end;

end.

unit Osm3dSidewalkClearance;

{ Recover usable width where a mapped sidewalk is partly covered by a
  parallel street. Change only the outer boundary of the pavement polygon.
  Source nodes, stations, route widths and junctions stay authoritative. }
{$mode objfpc}{$H+}
interface

uses Math, Generics.Collections, CastleVectors, Osm3dGeoMath, Osm3dGeomTerrain;

const
  MaxSidewalkExtension = 1.55;

type
  TSidewalkClearance = class
  private type
    TCellMap = specialize TDictionary<Int64,Integer>;
    TSegment = record
      X,Z,DX,DZ,InvLength2,Radius:Double;
      Owner:Int64;
      Next:Integer;
      Street,Carves:Boolean;
    end;
  private
    FHeads:TCellMap;
    FSegments:array of TSegment;
    FCount:Integer;
    procedure Measure(const Edge:TRibbonEdgePoint;Width:Double;Owner:Int64;
      out Left,Right:Double);
  public
    constructor Create;
    destructor Destroy;override;
    { Single producer before starting the road workers. Width is the
      exclusion radius for an obstacle or half the carriageway width. }
    procedure Add(const A,B:TVector3;Radius:Double;Street:Boolean;Owner:Int64=0;
      Carves:Boolean=False);
    { Thread safe after the last Add. Only this worker's edges are edited. }
    procedure Fit(var Edges:TRibbonEdgePointArray;Width:Double;Owner:Int64);
  end;

implementation

const
  CellSize = 24;
  ProbeSpacing = 0.85;
  ExpansionRate = 0.44;

constructor TSidewalkClearance.Create;
begin
  inherited Create;
  FHeads:=TCellMap.Create;
end;

destructor TSidewalkClearance.Destroy;
begin
  FHeads.Free;
  inherited;
end;

function CellKey(X,Z:Integer):Int64;inline;
begin
  Result:=(Int64(X) shl 32) or (Int64(Z) and $FFFFFFFF);
end;

procedure TSidewalkClearance.Add(const A,B:TVector3;Radius:Double;Street:Boolean;Owner:Int64;Carves:Boolean);
var
  I,X,Z,N,Head,First:Integer;
  DX,DZ,Len2,Margin,AX,AZ,BX,BZ:Double;
  Key:Int64;
  S:TSegment;
begin
  DX:=Double(B.X)-A.X;DZ:=Double(B.Z)-A.Z;
  Len2:=DX*DX+DZ*DZ;
  if (Len2>Sqr(32768.0)) or (Radius<0) or (Radius>40) then Exit;
  S.X:=A.X;S.Z:=A.Z;S.DX:=DX;S.DZ:=DZ;
  S.InvLength2:=1/Max(Len2,1e-12);
  S.Radius:=Radius;S.Street:=Street and (Len2>0.01);S.Owner:=Owner;
  S.Carves:=(Street or Carves)and(Len2>0.01);
  { Index a narrow strip along long diagonals, not their entire bounds.
    Each bin still refers to the original, unbroken segment. }
  N:=Max(1,Ceil(Max(Abs(DX),Abs(DZ))/CellSize));
  First:=FCount;
  Margin:=Radius+4.5;
  AX:=A.X;AZ:=A.Z;
  for I:=1 to N do begin
    BX:=A.X+DX*(I/N);BZ:=A.Z+DZ*(I/N);
    for Z:=Floor((Min(AZ,BZ)-Margin)/CellSize) to Floor((Max(AZ,BZ)+Margin)/CellSize) do
      for X:=Floor((Min(AX,BX)-Margin)/CellSize) to Floor((Max(AX,BX)+Margin)/CellSize) do begin
        Key:=CellKey(X,Z);
        if not FHeads.TryGetValue(Key,Head)then Head:=-1;
        if Head>=First then Continue;
        S.Next:=Head;
        if FCount=Length(FSegments)then SetLength(FSegments,FCount*2+128);
        FSegments[FCount]:=S;
        FHeads.AddOrSetValue(Key,FCount);
        Inc(FCount);
      end;
    AX:=BX;AZ:=BZ;
  end;
end;

procedure TSidewalkClearance.Measure(const Edge:TRibbonEdgePoint;Width:Double;
  Owner:Int64;out Left,Right:Double);
var
  I:Integer;
  X,Z,NX,NZ,W,U,H,QX,QZ,Distance,Shift,LL,RL:Double;
  S:TSegment;

  function Clearance(const Point:TXZ):Double;inline;
  var TX,TZ,T:Double;
  begin
    TX:=Point.X-S.X;TZ:=Point.Z-S.Z;
    T:=EnsureRange((TX*S.DX+TZ*S.DZ)*S.InvLength2,0.0,1.0);
    { Reserve half the probe interval and an extra margin between probes. }
    Result:=Sqrt(Sqr(TX-T*S.DX)+Sqr(TZ-T*S.DZ))-S.Radius-0.64;
  end;

begin
  Left:=0;Right:=0;
  X:=(Edge.Left.X+Edge.Right.X)*0.5;
  Z:=(Edge.Left.Z+Edge.Right.Z)*0.5;
  if not FHeads.TryGetValue(CellKey(Floor(X/CellSize),Floor(Z/CellSize)),I)then Exit;
  NX:=Edge.Left.X-Edge.Right.X;NZ:=Edge.Left.Z-Edge.Right.Z;
  W:=Sqrt(Sqr(NX)+Sqr(NZ));
  if (W<Width*0.94)or(W>Width*1.04) then Exit; { mitre or bevel }
  NX:=NX/W;NZ:=NZ/W;
  LL:=Min(MaxSidewalkExtension,0.76*W);RL:=LL;
  while I>=0 do begin
    S:=FSegments[I];I:=S.Next;
    if (Owner<>0)and (S.Owner=Owner) then Continue;
    U:=((X-S.X)*S.DX+(Z-S.Z)*S.DZ)*S.InvLength2;
    H:=EnsureRange(U,0.0,1.0);
    QX:=X-S.X-H*S.DX;QZ:=Z-S.Z-H*S.DZ;
    if Sqr(QX)+Sqr(QZ)>Sqr(S.Radius+4.5)then Continue;
    if S.Street and (U>=-0.0001)and(U<=1.0001)and
       (Sqr(NX*S.DX+NZ*S.DZ)*S.InvLength2<0.043)then begin
      Distance:=QX*NX+QZ*NZ;
      { No guessing the side of a street down the middle of a lane.
        A detached sidewalk already has a verge and needs no extension. }
      if Abs(Distance)>=Max(1.3,S.Radius-0.58)then begin
        Shift:=S.Radius+0.5*W-Abs(Distance);
        if Shift>0.035 then begin
          if Distance>0 then Left:=Max(Left,Shift)else Right:=Max(Right,Shift);
          Continue;
        end;
      end;
    end;
    { An at-grade transverse driveway cutting the existing ribbon wins in
      the surface compositor. Keep paving all the way up to that cut. A
      road that stops short of the ribbon still limits the usable space. }
    if S.Carves and (Sqr(NX*S.DX+NZ*S.DZ)*S.InvLength2>0.70)and
       (Abs(QX*NX+QZ*NZ)<=0.5*W) then Continue;
    LL:=Min(LL,Clearance(Edge.Left));RL:=Min(RL,Clearance(Edge.Right));
    if (LL<=0)and(RL<=0)then Break;
  end;
  { A median between two carriageways has no unambiguous outside edge. }
  if (Left>0)and(Right>0)then begin Left:=0;Right:=0;Exit end;
  Left:=Max(0.0,Min(LL,Left));Right:=Max(0.0,Min(RL,Right));
end;

procedure TSidewalkClearance.Fit(var Edges:TRibbonEdgePointArray;Width:Double;Owner:Int64);
type
  TSample=record
    Edge:TRibbonEdgePoint;
    L,R:Double;
    Original,Keep:Boolean;
  end;
var
  Samples:array of TSample;
  I,J,K,N,Count,Last:Integer;
  NX,NZ,Gain:Double;
  A,B:TRibbonEdgePoint;

  function Steps(const A,B:TRibbonEdgePoint):Integer;
  var L:Double;
  begin
    L:=Sqrt(Max(Sqr(A.Left.X-B.Left.X)+Sqr(A.Left.Z-B.Left.Z),
                Sqr(A.Right.X-B.Right.X)+Sqr(A.Right.Z-B.Right.Z)));
    Result:=Max(1,Ceil(L/ProbeSpacing));
  end;

  procedure Limit(At,Other:Integer);
  var Delta:Double;
  begin
    Delta:=ExpansionRate*Abs(Samples[At].Edge.AccumLen-Samples[Other].Edge.AccumLen);
    Samples[At].L:=Min(Samples[At].L,Samples[Other].L+Delta);
    Samples[At].R:=Min(Samples[At].R,Samples[Other].R+Delta);
  end;

  { Drop intermediate probes when both offsets vary linearly. Keep all
    original stations so UV interpolation and curved joins remain intact. }
  procedure Simplify(First,Final:Integer);
  var M,Split:Integer;T,Error,Peak:Double;
  begin
    Peak:=0.008;Split:=-1;
    for M:=First+1 to Final-1 do begin
      T:=(M-First)/(Final-First);
      Error:=Max(Abs(Samples[M].L-(Samples[First].L*(1-T)+Samples[Final].L*T)),
                 Abs(Samples[M].R-(Samples[First].R*(1-T)+Samples[Final].R*T)));
      if Error>Peak then begin Peak:=Error;Split:=M end;
    end;
    if Split>=0 then begin
      Samples[Split].Keep:=True;
      Simplify(First,Split);Simplify(Split,Final);
    end;
  end;

begin
  if (Width<1.0)or(Width>4.0)or(Length(Edges)<2)or(FCount=0)then Exit;
  Count:=1;
  for I:=1 to High(Edges)do begin
    N:=Steps(Edges[I-1],Edges[I]);
    if (N>4096)or(Count>100000-N)then Exit;
    Inc(Count,N);
  end;
  SetLength(Samples,Count);
  Samples[0].Edge:=Edges[0];Samples[0].Original:=True;
  K:=1;
  for I:=1 to High(Edges)do begin
    A:=Edges[I-1];B:=Edges[I];N:=Steps(A,B);
    for J:=1 to N do begin
      with Samples[K]do begin
        Original:=J=N;
        if Original then Edge:=B
        else begin
          Edge.Left:=XZ(A.Left.X+(B.Left.X-A.Left.X)*(J/N),A.Left.Z+(B.Left.Z-A.Left.Z)*(J/N));
          Edge.Right:=XZ(A.Right.X+(B.Right.X-A.Right.X)*(J/N),A.Right.Z+(B.Right.Z-A.Right.Z)*(J/N));
          Edge.AccumLen:=A.AccumLen+(B.AccumLen-A.AccumLen)*(J/N);
        end;
      end;
      Inc(K);
    end;
  end;
  for I:=0 to Count-1 do with Samples[I] do begin
    Measure(Edge,Width,Owner,L,R);
    if I>0 then Limit(I,I-1);
  end;
  Gain:=0;
  for I:=Count-1 downto 0 do begin
    if I<Count-1 then Limit(I,I+1);
    Gain:=Max(Gain,Max(Samples[I].L,Samples[I].R));
  end;
  if Gain<0.035 then Exit;
  Last:=0;
  for I:=1 to Count-1 do if Samples[I].Original then begin
    Simplify(Last,I);
    Last:=I;
  end;
  SetLength(Edges,Count);K:=0;
  for I:=0 to Count-1 do with Samples[I]do if Original or Keep then begin
    NX:=Edge.Left.X-Edge.Right.X;NZ:=Edge.Left.Z-Edge.Right.Z;
    Gain:=1/Sqrt(Max(1e-12,Sqr(NX)+Sqr(NZ)));
    Edges[K]:=Edge;
    if L>0 then Edges[K].Left:=XZ(Edge.Left.X+NX*Gain*L,Edge.Left.Z+NZ*Gain*L);
    if R>0 then Edges[K].Right:=XZ(Edge.Right.X-NX*Gain*R,Edge.Right.Z-NZ*Gain*R);
    Inc(K);
  end;
  SetLength(Edges,K);
end;

end.

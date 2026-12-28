unit Osm3dRailGrades;
{$mode objfpc}{$H+}
{ Construction only. A ribbon has one longitudinal datum, even if its raw
  terrain triangles, ties and the two rails have different densities.
  Use the actual smoothed road ribbon, never add rails to motor traffic. }
interface

uses Osm3dGeoMath, Osm3dGeomTerrain;
type
  TRailRibbon=record
    WayId:Int64;
    Edges:TRibbonEdgePointArray;
    Overhead:Boolean
  end;
  TRailRibbons=array of TRailRibbon;
  TRailClearance=function(Ctx:Pointer; X,Z:Single):Boolean;
  TRailInterval=record
    PX,PZ,DX,DZ,InvLen2,Half,Bank,StartY,DeltaY,StartW,DeltaW:Single
  end;
  TRailCellItem=record Seg,Next:Integer end;
  TRailGradeField=record
    X0,Z0,Cell:Single;
    NX,NZ:Integer;
    First:array of Integer;
    Links:array of TRailCellItem;
    Segs:array of TRailInterval
  end;

function BuildRailGrades(const Ribbons:TRailRibbons;Sampler:TTerrainSampler;
  Proj:TLocalProjection;X0,Z0,Cell:Single;NX,NZ:Integer;Clear:TRailClearance=nil;
  Ctx:Pointer=nil):TRailGradeField;
function AdjustTrackHeight(const Field:TRailGradeField;X,Z:Single;var Y:Single):Boolean;

implementation

uses Math, Osm3dGenerationProgress;
const
  StationM=6.0;
  RadiusM=116.0;
  MaxCut=3.0;
  Grade=0.019;
  EdgeBlend=60.0;
  BankM=10.0;

function Smooth(W:Single):Single;inline;
begin
  W:=EnsureRange(W,0,1);Result:=W*W*(3-2*W)
end;

function BuildRailGrades(const Ribbons:TRailRibbons;Sampler:TTerrainSampler;
  Proj:TLocalProjection;X0,Z0,Cell:Single;NX,NZ:Integer;Clear:TRailClearance;
  Ctx:Pointer):TRailGradeField;
type
  TSample=record X,Z,Raw,Y,LeftY,RightY,W:Single end;
var A:array of TSample;
    I,SegN,LinkN:Integer;
    X1,Z1:Single;
  procedure RegisterRun(const P,Q:TSample;Half:Single);
  var LoX,HiX,LoZ,HiZ,X,Z,K:Integer;L2,R:Single;
  begin
    if Max(P.W,Q.W)<0.0001 then Exit;
    L2:=Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z);
    if L2<0.0001 then Exit;
    R:=Half+BankM;
    LoX:=Max(0,Floor((Min(P.X,Q.X)-R-X0)/Cell));
    HiX:=Min(NX-1,Floor((Max(P.X,Q.X)+R-X0)/Cell));
    LoZ:=Max(0,Floor((Min(P.Z,Q.Z)-R-Z0)/Cell));
    HiZ:=Min(NZ-1,Floor((Max(P.Z,Q.Z)+R-Z0)/Cell));
    if (LoX>HiX) or (LoZ>HiZ) then Exit;
    if SegN=Length(Result.Segs) then SetLength(Result.Segs,SegN*2+128);
    with Result.Segs[SegN] do begin
      PX:=P.X;PZ:=P.Z;DX:=Q.X-P.X;DZ:=Q.Z-P.Z;InvLen2:=1/L2;
      StartY:=P.Y;DeltaY:=Q.Y-P.Y;
      StartW:=P.W;DeltaW:=Q.W-P.W;
      Bank:=BankM
    end;
    Result.Segs[SegN].Half:=Half;
    if Length(Result.First)=0 then SetLength(Result.First,NX*NZ);
    for Z:=LoZ to HiZ do for X:=LoX to HiX do begin
      K:=Z*NX+X;Inc(LinkN);
      if LinkN>=Length(Result.Links) then SetLength(Result.Links,LinkN*2+256);
      Result.Links[LinkN].Next:=Result.First[K];
      Result.Links[LinkN].Seg:=SegN;Result.First[K]:=LinkN
    end;
    Inc(SegN)
  end;
  procedure BuildRange(const E:TRibbonEdgePointArray;B,L:Integer);
  var Total,Step,Pos,DX,DZ,Half,T,Slope,MaxW:Single;
      N,R,J,K,F,Last:Integer;Sum,W,Weight:Double;
  begin
    Total:=E[L].AccumLen-E[B].AccumLen;
    if (Total<24) or (Total>500000) then Exit;
    N:=Ceil(Total/StationM);Step:=Total/N;
    Half:=0.5*Hypot(E[B].Left.X-E[B].Right.X,E[B].Left.Z-E[B].Right.Z);
    if (Half<0.5) or (Half>4) then Exit;
    if Length(A)<N+1 then SetLength(A,N+1);
    Last:=B+1;
    for J:=0 to N do begin
      Pos:=E[B].AccumLen+Step*J;
      while (Last<L) and (E[Last].AccumLen<Pos) do Inc(Last);
      F:=Last-1;
      T:=EnsureRange((Pos-E[F].AccumLen)/Max(0.0001,E[Last].AccumLen-E[F].AccumLen),0,1);
      with A[J] do begin
        X:=(E[F].Left.X+E[F].Right.X)*0.5;
        Z:=(E[F].Left.Z+E[F].Right.Z)*0.5;
        DX:=(E[Last].Left.X+E[Last].Right.X)*0.5-X;
        DZ:=(E[Last].Left.Z+E[Last].Right.Z)*0.5-Z;
        X+=DX*T;Z+=DZ*T;
        Raw:=Sampler.SampleAtXZ(Proj,X,Z);
        W:=0;
        if (J>0) and (J<N) and ((not Assigned(Clear)) or Clear(Ctx,X,Z)) then W:=1
      end
    end;
    { Compact smoothing does not drag distant terrain or a clipped end
      through the tile. The same longitudinal window is used on both sides. }
    R:=Ceil(RadiusM/Step);
    for J:=0 to N do begin
      Sum:=0;Weight:=0;
      for K:=Max(0,J-R+1) to Min(N,J+R-1) do begin
        W:=Sqr(1-Sqr((J-K)*Step/RadiusM));
        Sum+=W*A[K].Raw;Weight+=W
      end;
      A[J].Y:=Sum/Weight
    end;
    { Opposing sweeps preserve both ascent and descent on the main line.
      Bound all earthworks and fade into approach roads and open ends. }
    Slope:=Step*Grade;MaxW:=Step/EdgeBlend;
    A[0].LeftY:=A[0].Y;A[N].RightY:=A[N].Y;
    for J:=1 to N do begin
      K:=N-J;
      A[J].LeftY:=EnsureRange(A[J].Y,A[J-1].LeftY-Slope,A[J-1].LeftY+Slope);
      A[K].RightY:=EnsureRange(A[K].Y,A[K+1].RightY-Slope,A[K+1].RightY+Slope);
      A[J].W:=Min(A[J].W,A[J-1].W+MaxW);
      A[K].W:=Min(A[K].W,A[K+1].W+MaxW)
    end;
    for J:=0 to N do with A[J] do begin
      Y:=EnsureRange((LeftY+RightY)*0.5,Raw-MaxCut,Raw+MaxCut);
      W:=Smooth(W);
      if J>0 then RegisterRun(A[J-1],A[J],Half)
    end
  end;
  procedure Process(const E:TRibbonEdgePointArray);
  const Guard=2*RadiusM;
  var J,B:Integer;X,Z:Single;PrevX,PrevZ:Single;
  begin
    B:=-1;PrevX:=0;PrevZ:=0;
    for J:=0 to High(E) do begin
      X:=(E[J].Left.X+E[J].Right.X)*0.5;Z:=(E[J].Left.Z+E[J].Right.Z)*0.5;
      if J>0 then begin
        if (Min(PrevX,X)<=X1+Guard) and (Max(PrevX,X)>=X0-Guard) and
           (Min(PrevZ,Z)<=Z1+Guard) and (Max(PrevZ,Z)>=Z0-Guard) then begin
          if B<0 then B:=J-1
        end else if B>=0 then begin BuildRange(E,B,J-1);B:=-1 end
      end;
      PrevX:=X;PrevZ:=Z
    end;
    if B>=0 then BuildRange(E,B,High(E))
  end;
begin
  Result:=Default(TRailGradeField);
  if (Length(Ribbons)=0) or (Sampler=nil) or (Proj=nil) or
    (Cell<1) or (NX<=0) or (NZ<=0) or (Int64(NX)*NZ>262144) then Exit;
  Result.X0:=X0;Result.Z0:=Z0;Result.Cell:=Cell;
  Result.NX:=NX;Result.NZ:=NZ;
  X1:=X0+Cell*NX;Z1:=Z0+Cell*NZ;
  A:=nil;SegN:=0;LinkN:=0;
  for I:=0 to High(Ribbons) do begin
    if (I and 63)=0 then CheckGenerationCancelled;
    Process(Ribbons[I].Edges)
  end
end;

function AdjustTrackHeight(const Field:TRailGradeField;X,Z:Single;var Y:Single):Boolean;
var I,J,K:Integer;D2,AX,AZ,T,PtX,PtZ,Dist,Strength,Nearest,Offset,Fade:Single;
begin
  Result:=False;
  if Length(Field.First)=0 then Exit;
  I:=Floor((X-Field.X0)/Field.Cell);J:=Floor((Z-Field.Z0)/Field.Cell);
  if (I<0) or (J<0) or (I>=Field.NX) or (J>=Field.NZ) then Exit;
  K:=Field.First[J*Field.NX+I];if K=0 then Exit;
  Nearest:=1e10;Offset:=0;Strength:=0;
  while K<>0 do begin
    with Field.Segs[Field.Links[K].Seg] do begin
      AX:=X-PX;
      AZ:=Z-PZ;
      T:=EnsureRange((AX*DX+AZ*DZ)*InvLen2,0,1);
      PtX:=AX-DX*T;PtZ:=AZ-DZ*T;D2:=PtX*PtX+PtZ*PtZ;
      if (D2<Nearest) and (D2<Sqr(Half+Bank)) then begin
        Nearest:=D2;
        Dist:=Max(0.0,Sqrt(D2)-Half);
        Fade:=1-Smooth(Dist/Bank);
        Strength:=Fade*(StartW+T*DeltaW);
        Offset:=StartY+T*DeltaY-Y
      end
    end;
    K:=Field.Links[K].Next
  end;
  if Strength<=0 then Exit;
  Y+=Offset*Strength;Result:=True
end;
end.

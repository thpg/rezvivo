unit CharacterSurfaceSearch;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
type
  TCharacterSurfacePoints = array of TVector3;
  TCharacterNearest3 = record
    Index: array[0..2] of Integer;
    Distance: array[0..2] of Single;
  end;
  { Static balanced spatial index. Exact three-nearest query, including
    stable source-order ties, matches the former exhaustive binding pass. }
  TCharacterSurfaceSearch = class
  private
    FPoints: TCharacterSurfacePoints;
    FOrder: array of Integer;
    function Less(A,B,Axis:Integer):Boolean;
    procedure SelectMedian(L,R,M,Axis:Integer);
    procedure Build(L,R,Depth:Integer);
    procedure Visit(L,R,Depth:Integer;const P:TVector3;var Near:TCharacterNearest3);
  public
    constructor Create(const Points:TCharacterSurfacePoints);
    function Nearest3(const P:TVector3):TCharacterNearest3;
  end;
implementation

function TCharacterSurfaceSearch.Less(A,B,Axis:Integer):Boolean;
begin
  Result:=(FPoints[A].Data[Axis]<FPoints[B].Data[Axis])or
    ((FPoints[A].Data[Axis]=FPoints[B].Data[Axis])and(A<B));
end;
procedure TCharacterSurfaceSearch.SelectMedian(L,R,M,Axis:Integer);
var I,J,P,T:Integer;
begin
  while L<R do begin
    I:=L;J:=R;P:=FOrder[(L+R)div 2];
    repeat
      while Less(FOrder[I],P,Axis)do Inc(I);
      while Less(P,FOrder[J],Axis)do Dec(J);
      if I<=J then begin
        T:=FOrder[I];FOrder[I]:=FOrder[J];FOrder[J]:=T;Inc(I);Dec(J);
      end;
    until I>J;
    if M<=J then R:=J else if M>=I then L:=I else Exit;
  end;
end;
procedure TCharacterSurfaceSearch.Build(L,R,Depth:Integer);
var M:Integer;
begin
  if L>=R then Exit;
  M:=(L+R)div 2;SelectMedian(L,R,M,Depth mod 3);
  Build(L,M-1,Depth+1);Build(M+1,R,Depth+1);
end;
constructor TCharacterSurfaceSearch.Create(const Points:TCharacterSurfacePoints);
var I:Integer;
begin
  inherited Create;
  FPoints:=Copy(Points);SetLength(FOrder,Length(FPoints));
  for I:=0 to High(FOrder)do FOrder[I]:=I;
  Build(0,High(FOrder),0);
end;
procedure TCharacterSurfaceSearch.Visit(L,R,Depth:Integer;const P:TVector3;
  var Near:TCharacterNearest3);
var M,Index,K,J,Axis:Integer;D:TVector3;Distance,Split:Single;
begin
  if L>R then Exit;
  M:=(L+R)div 2;Index:=FOrder[M];Axis:=Depth mod 3;
  D:=FPoints[Index]-P;Distance:=D.X*D.X+D.Y*D.Y+D.Z*D.Z;
  for K:=0 to 2 do
    if(Distance<Near.Distance[K])or((Distance=Near.Distance[K])and
      ((Near.Index[K]<0)or(Index<Near.Index[K])))then begin
      for J:=2 downto K+1 do begin
        Near.Distance[J]:=Near.Distance[J-1];Near.Index[J]:=Near.Index[J-1];
      end;
      Near.Distance[K]:=Distance;Near.Index[K]:=Index;Break;
    end;
  Split:=D.Data[Axis];
  if Split>0 then begin
    Visit(L,M-1,Depth+1,P,Near);
    if Split*Split<=Near.Distance[2]then Visit(M+1,R,Depth+1,P,Near);
  end else begin
    Visit(M+1,R,Depth+1,P,Near);
    if Split*Split<=Near.Distance[2]then Visit(L,M-1,Depth+1,P,Near);
  end;
end;
function TCharacterSurfaceSearch.Nearest3(const P:TVector3):TCharacterNearest3;
var K:Integer;
begin
  for K:=0 to 2 do begin Result.Index[K]:=-1;Result.Distance[K]:=1e20 end;
  Visit(0,High(FOrder),0,P,Result);
end;
end.

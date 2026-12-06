unit GameTrafficCollision;
{$mode objfpc}{$H+}

interface

const
  { Shared by passage reservations and passing plans; compare to Single road
    widths at the same precision so an exact 1.9 m road has one definition. }
  TrafficPassingWidth:Single=1.9;

{ The union of the two existing directional bicycle ellipses is a symmetric
  pair shape. Translation and rotation MUST use the same union: checking only
  the other bicycle's frame lets movement enter a state a yaw guard rejects. }
function TrafficSweepLimit(DX,DZ,MX,MZ,AX,AZ,BX,BZ,Travel:Double;
  AHalfLength:Double=1.1; AHalfWidth:Double=0.45;
  BHalfLength:Double=1.1; BHalfWidth:Double=0.45):Double;

{ Pure, bounded query. Angles are radians in the XZ plane. The returned angle
  is an unwrapped prefix of the shortest requested turn. Nodes is diagnostic
  work for isolated CPU tests, not a frame log or persistent cache. }
function TrafficYawLimit(DX,DZ,PreviousYaw,ProposedYaw,PeerYaw:Double;
  out Nodes:Integer; AHalfLength:Double=1.1; AHalfWidth:Double=0.45;
  BHalfLength:Double=1.1; BHalfWidth:Double=0.45):Double;

{ Exposed for the CPU geometric invariants and actual-class integration tests. }
procedure TrafficPairClearance(DX,DZ,Yaw,PeerYaw:Double;out Direct,Reverse:Double;
  AHalfLength:Double=1.1; AHalfWidth:Double=0.45;
  BHalfLength:Double=1.1; BHalfWidth:Double=0.45);

{ Motor vehicles use rectangular footprints. The swept SAT and the bounded
  yaw query share the same four separating axes, including body corners. }
function TrafficBoxSweepLimit(DX,DZ,MX,MZ,AX,AZ,BX,BZ,Travel,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;
function TrafficBoxYawLimit(DX,DZ,PreviousYaw,ProposedYaw,PeerYaw,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double;out Nodes:Integer):Double;
function TrafficBoxClearance(DX,DZ,Yaw,PeerYaw,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;

implementation

uses Math;

const
  ContactSkin:Double=0.002;
  ClearanceEpsilon:Double=1e-9;
  MaximumArcNodes=96;

procedure PairRadii(C,S,MovingLength,MovingWidth,FixedLength,FixedWidth:Double;
  out LongRadius,SideRadius:Double);inline;
begin
  LongRadius:=FixedLength+MovingLength*Abs(C)+MovingWidth*Abs(S);
  SideRadius:=FixedWidth+MovingWidth*Abs(C)+MovingLength*Abs(S);
end;

procedure NormalizeDirection(var X,Z:Double);inline;
var L:Double;
begin
  L:=Sqrt(X*X+Z*Z);
  if L>1e-12 then begin X:=X/L;Z:=Z/L end
  else begin X:=0;Z:=1 end;
end;

function TrafficSweepLimit(DX,DZ,MX,MZ,AX,AZ,BX,BZ,Travel:Double;
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;
var LongRadius,SideRadius,FX,FZ,PX,PZ,VX,VZ,A,B,C,D,T:Double;Frame:Integer;
begin
  Result:=1;
  if Travel<=1e-6 then Exit;
  NormalizeDirection(AX,AZ);NormalizeDirection(BX,BZ);
  for Frame:=0 to 1 do begin
    if Frame=0 then begin
      FX:=BX;FZ:=BZ;
      PairRadii(AX*BX+AZ*BZ,AX*BZ-AZ*BX,AHalfLength,AHalfWidth,
        BHalfLength,BHalfWidth,LongRadius,SideRadius);
    end else begin
      FX:=AX;FZ:=AZ;
      PairRadii(AX*BX+AZ*BZ,AX*BZ-AZ*BX,BHalfLength,BHalfWidth,
        AHalfLength,AHalfWidth,LongRadius,SideRadius);
    end;
    PX:=(-DX*FZ+DZ*FX)/SideRadius;PZ:=(DX*FX+DZ*FZ)/LongRadius;
    VX:=(-MX*FZ+MZ*FX)/SideRadius;VZ:=(MX*FX+MZ*FZ)/LongRadius;
    A:=VX*VX+VZ*VZ;B:=PX*VX+PZ*VZ;C:=PX*PX+PZ*PZ-1;
    if(A<1e-12)or(B>=0)then Continue; { separating motion remains allowed }
    if C<=0 then Exit(0);
    D:=B*B-A*C;
    if D<0 then Continue;
    T:=(-B-Sqrt(D))/A;
    if(T>=0)and(T<Result)then begin
      Result:=T-ContactSkin/Travel;
      if Result<0 then Result:=0;
    end;
  end;
end;

procedure TrafficPairClearance(DX,DZ,Yaw,PeerYaw:Double;out Direct,Reverse:Double;
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double);
var S,C,LongRadius,SideRadius,FS,FC:Double;
begin
  SinCos(Yaw-PeerYaw,S,C);
  PairRadii(C,S,AHalfLength,AHalfWidth,BHalfLength,BHalfWidth,LongRadius,SideRadius);
  SinCos(PeerYaw,FS,FC);
  Direct:=Sqr((-DX*FS+DZ*FC)/SideRadius)+Sqr((DX*FC+DZ*FS)/LongRadius)-1;
  PairRadii(C,S,BHalfLength,BHalfWidth,AHalfLength,AHalfWidth,LongRadius,SideRadius);
  SinCos(Yaw,FS,FC);
  Reverse:=Sqr((-DX*FS+DZ*FC)/SideRadius)+Sqr((DX*FC+DZ*FS)/LongRadius)-1;
end;

function MaxAbsSupport(C,S,Lo,Hi:Double):Double;
var Phase,V:Double;K:Integer;
begin
  Result:=Max(C*Abs(Cos(Lo))+S*Abs(Sin(Lo)),C*Abs(Cos(Hi))+S*Abs(Sin(Hi)));
  Phase:=ArcTan2(S,C);
  { Maxima of C*abs(cos)+S*abs(sin), including arcs across quadrant borders. }
  for K:=0 to 1 do begin
    if K=0 then V:=Phase else V:=-Phase;
    if Ceil((Lo-V)/Pi)<=Floor((Hi-V)/Pi)then Exit(Sqrt(C*C+S*S));
  end;
end;

function MinAbsProjection(C,S,Lo,Hi:Double):Double;
var LowValue,HighValue,V,Phase,Amplitude:Double;First,Last,K:Int64;
begin
  LowValue:=C*Cos(Lo)+S*Sin(Lo);HighValue:=C*Cos(Hi)+S*Sin(Hi);
  if LowValue>HighValue then begin V:=LowValue;LowValue:=HighValue;HighValue:=V end;
  Phase:=ArcTan2(S,C);First:=Ceil((Lo-Phase)/Pi);Last:=Floor((Hi-Phase)/Pi);
  if First<=Last then begin
    Amplitude:=Sqrt(C*C+S*S);
    for K:=First to Last do begin
      if Odd(K)then V:=-Amplitude else V:=Amplitude;
      LowValue:=Min(LowValue,V);HighValue:=Max(HighValue,V);
    end;
  end;
  if(LowValue<=0)and(HighValue>=0)then Result:=0
  else Result:=Min(Abs(LowValue),Abs(HighValue));
end;

function TrafficYawLimit(DX,DZ,PreviousYaw,ProposedYaw,PeerYaw:Double;
  out Nodes:Integer; AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;
var Change,FloorDirect,FloorReverse,PeerS,PeerC,SideProjection,LongProjection,
    Fraction,AcceptedChange:Double;

  function SafePrefix(A,B:Double;Depth:Integer):Double;
  var Lo,Hi,V,LongRadius,SideRadius,X,Z,Direct,Reverse,Middle,Reached:Double;
  begin
    if Nodes>=MaximumArcNodes then Exit(A);
    Inc(Nodes);
    Lo:=PreviousYaw+Change*A;Hi:=PreviousYaw+Change*B;
    if Lo>Hi then begin V:=Lo;Lo:=Hi;Hi:=V end;
    LongRadius:=BHalfLength+MaxAbsSupport(AHalfLength,AHalfWidth,Lo-PeerYaw,Hi-PeerYaw);
    SideRadius:=BHalfWidth+MaxAbsSupport(AHalfWidth,AHalfLength,Lo-PeerYaw,Hi-PeerYaw);
    Direct:=Sqr(SideProjection/SideRadius)+Sqr(LongProjection/LongRadius)-1;
    X:=MinAbsProjection(DZ,-DX,Lo,Hi);Z:=MinAbsProjection(DX,DZ,Lo,Hi);
    LongRadius:=AHalfLength+MaxAbsSupport(BHalfLength,BHalfWidth,Lo-PeerYaw,Hi-PeerYaw);
    SideRadius:=AHalfWidth+MaxAbsSupport(BHalfWidth,BHalfLength,Lo-PeerYaw,Hi-PeerYaw);
    Reverse:=Sqr(X/SideRadius)+Sqr(Z/LongRadius)-1;
    if(Direct>=FloorDirect-ClearanceEpsilon)and
      (Reverse>=FloorReverse-ClearanceEpsilon)then Exit(B);
    if(Depth>=22)or(Hi-Lo<1e-8)then Exit(A);
    Middle:=(A+B)*0.5;Reached:=SafePrefix(A,Middle,Depth+1);
    if Reached<>Middle then Exit(Reached);
    Result:=SafePrefix(Middle,B,Depth+1);
  end;

begin
  Nodes:=0;
  Change:=ProposedYaw-PreviousYaw;
  while Change>Pi do Change:=Change-2*Pi;
  while Change< -Pi do Change:=Change+2*Pi;
  Result:=PreviousYaw+Change;
  if(Abs(Change)<1e-10)or(DX*DX+DZ*DZ>Sqr(Max(3,Sqrt(Sqr(AHalfLength)+Sqr(AHalfWidth))+
    Sqrt(Sqr(BHalfLength)+Sqr(BHalfWidth)))))then Exit;
  TrafficPairClearance(DX,DZ,PreviousYaw,PeerYaw,FloorDirect,FloorReverse,
    AHalfLength,AHalfWidth,BHalfLength,BHalfWidth);
  { A restored old overlap can rotate only without making either existing
    directional overlap deeper. This is not an arbitrary depenetration solver. }
  if FloorDirect>0 then FloorDirect:=0;
  if FloorReverse>0 then FloorReverse:=0;
  SinCos(PeerYaw,PeerS,PeerC);
  SideProjection:=-DX*PeerS+DZ*PeerC;LongProjection:=DX*PeerC+DZ*PeerS;
  Fraction:=SafePrefix(0,1,0);
  AcceptedChange:=Change*Fraction;
  if Fraction<1 then begin
    { The same 2mm contact skin as translation also absorbs Single yaw/vector
      roundoff at the boundary. Backoff stays inside the certified prefix. }
    Fraction:=Abs(AcceptedChange)-ContactSkin/Sqrt(Sqr(AHalfLength)+Sqr(AHalfWidth));
    if Fraction<0 then Fraction:=0;
    AcceptedChange:=Sign(AcceptedChange)*Fraction;
  end;
  Result:=PreviousYaw+AcceptedChange;
end;


function TrafficBoxClearance(DX,DZ,Yaw,PeerYaw,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;
var AX,AZ,BX,BZ,NX,NZ,R,P:Double;I:Integer;
begin
  SinCos(Yaw,AZ,AX);SinCos(PeerYaw,BZ,BX);Result:=-1e30;
  for I:=0 to 3 do begin
    case I of
      0:begin NX:=AX;NZ:=AZ end;
      1:begin NX:=-AZ;NZ:=AX end;
      2:begin NX:=BX;NZ:=BZ end;
      else begin NX:=-BZ;NZ:=BX end;
    end;
    R:=AHalfLength*Abs(NX*AX+NZ*AZ)+AHalfWidth*Abs(-NX*AZ+NZ*AX)+
       BHalfLength*Abs(NX*BX+NZ*BZ)+BHalfWidth*Abs(-NX*BZ+NZ*BX);
    P:=Abs(DX*NX+DZ*NZ)-R;Result:=Max(Result,P);
  end;
end;

function TrafficBoxSweepLimit(DX,DZ,MX,MZ,AX,AZ,BX,BZ,Travel,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double):Double;
var I:Integer;NX,NZ,R,P,V,T0,T1,Tmp,Entry,Leave,Gap,BestGap,Escape,Outward:Double;
    Inside:Boolean;
begin
  Result:=1;if Travel<1e-8 then Exit;
  NormalizeDirection(AX,AZ);NormalizeDirection(BX,BZ);
  Entry:=-1e30;Leave:=1e30;Inside:=True;BestGap:=-1e30;Escape:=0;
  for I:=0 to 3 do begin
    case I of
      0:begin NX:=AX;NZ:=AZ end;
      1:begin NX:=-AZ;NZ:=AX end;
      2:begin NX:=BX;NZ:=BZ end;
      else begin NX:=-BZ;NZ:=BX end;
    end;
    R:=AHalfLength*Abs(NX*AX+NZ*AZ)+AHalfWidth*Abs(-NX*AZ+NZ*AX)+
       BHalfLength*Abs(NX*BX+NZ*BZ)+BHalfWidth*Abs(-NX*BZ+NZ*BX);
    P:=DX*NX+DZ*NZ;V:=MX*NX+MZ*NZ;Gap:=Abs(P)-R;
    if Gap>0 then Inside:=False;
    { Signed change of the supporting gap, in metres over the WHOLE proposed
      step. A tangent keeps this gap constant. Multiplying P*V and requiring
      strict positivity used to lock a bicycle against a car after sub-mm
      Single-coordinate roundoff, even though it could slide out safely. }
    if P>0 then Outward:=V else if P<0 then Outward:=-V else Outward:=Abs(V);
    if Gap>BestGap+ClearanceEpsilon then begin BestGap:=Gap;Escape:=Outward end
    else if Abs(Gap-BestGap)<=ClearanceEpsilon then Escape:=Max(Escape,Outward);
    if Abs(V)<1e-12 then begin if Gap>0 then Exit else Continue end;
    T0:=(-R-P)/V;T1:=(R-P)/V;
    if T0>T1 then begin Tmp:=T0;T0:=T1;T1:=Tmp end;
    Entry:=Max(Entry,T0);Leave:=Min(Leave,T1);
    if Entry>Leave then Exit;
  end;
  if Inside then begin
    { The supporting gap abs(P+t*V)-R cannot decrease anywhere in [0,1]
      when Outward >= 0. This permits tangential sliding as well as escape,
      but rejects an inward step even if its endpoint is past the other side.
      Epsilon bounds TOTAL penetration error, not a velocity per fixed step. }
    if Escape>=-ClearanceEpsilon then Exit else Exit(0);
  end;
  if(Leave<0)or(Entry<0)or(Entry>1)then Exit;
  Result:=Max(0,Entry-ContactSkin/Travel);
end;

function TrafficBoxYawLimit(DX,DZ,PreviousYaw,ProposedYaw,PeerYaw,
  AHalfLength,AHalfWidth,BHalfLength,BHalfWidth:Double;out Nodes:Integer):Double;
var Change,FloorClearance,BC,BS,Fraction,Accepted:Double;
  function SafePrefix(A,B:Double;Depth:Integer):Double;
  var Lo,Hi,T,R,P,Lower,Mid,Reached:Double;
  begin
    if Nodes>=MaximumArcNodes then Exit(A);Inc(Nodes);
    Lo:=PreviousYaw+Change*A;Hi:=PreviousYaw+Change*B;
    if Lo>Hi then begin T:=Lo;Lo:=Hi;Hi:=T end;
    R:=BHalfLength+MaxAbsSupport(AHalfLength,AHalfWidth,Lo-PeerYaw,Hi-PeerYaw);
    Lower:=Abs(DX*BC+DZ*BS)-R;
    R:=BHalfWidth+MaxAbsSupport(AHalfWidth,AHalfLength,Lo-PeerYaw,Hi-PeerYaw);
    Lower:=Max(Lower,Abs(-DX*BS+DZ*BC)-R);
    R:=AHalfLength+MaxAbsSupport(BHalfLength,BHalfWidth,Lo-PeerYaw,Hi-PeerYaw);
    P:=MinAbsProjection(DX,DZ,Lo,Hi);Lower:=Max(Lower,P-R);
    R:=AHalfWidth+MaxAbsSupport(BHalfWidth,BHalfLength,Lo-PeerYaw,Hi-PeerYaw);
    P:=MinAbsProjection(DZ,-DX,Lo,Hi);Lower:=Max(Lower,P-R);
    if Lower>=FloorClearance-ClearanceEpsilon then Exit(B);
    if(Depth>=22)or(Hi-Lo<1e-8)then Exit(A);
    Mid:=(A+B)*0.5;Reached:=SafePrefix(A,Mid,Depth+1);
    if Reached<>Mid then Exit(Reached);
    Result:=SafePrefix(Mid,B,Depth+1);
  end;
begin
  Nodes:=0;Change:=ProposedYaw-PreviousYaw;
  while Change>Pi do Change:=Change-2*Pi;
  while Change< -Pi do Change:=Change+2*Pi;
  Result:=PreviousYaw+Change;if Abs(Change)<1e-10 then Exit;
  if DX*DX+DZ*DZ>Sqr(Sqrt(Sqr(AHalfLength)+Sqr(AHalfWidth))+
    Sqrt(Sqr(BHalfLength)+Sqr(BHalfWidth))+0.01)then Exit;
  FloorClearance:=Min(0,TrafficBoxClearance(DX,DZ,PreviousYaw,PeerYaw,
    AHalfLength,AHalfWidth,BHalfLength,BHalfWidth));
  SinCos(PeerYaw,BS,BC);Fraction:=SafePrefix(0,1,0);Accepted:=Change*Fraction;
  if Fraction<1 then Accepted:=Sign(Accepted)*Max(0,Abs(Accepted)-
    ContactSkin/Sqrt(Sqr(AHalfLength)+Sqr(AHalfWidth)));
  Result:=PreviousYaw+Accepted;
end;

end.

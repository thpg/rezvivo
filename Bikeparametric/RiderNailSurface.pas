unit RiderNailSurface;
{$mode objfpc}{$H+}
{ Skin and nail panels share boundary vertices but use separate index
  buffers. Fit the soft nail bed once to each connected panel in bind
  space. Both panels then sample the same field, independent of the
  triangle cut, the current grip and the selected skin colour. }
interface

uses CastleVectors, X3DNodes;

type
  TNailBed=record
    Origin,U,V,N:TVector3;
    Distal,Phalanx:TVector3;
    InverseLength2:Single;
  end;
  TNailBeds=array of TNailBed;

procedure AppendNailBeds(var Beds:TNailBeds;Geo:TIndexedTriangleSetNode);
function NailCoordinates(const Beds:TNailBeds;const Point:TVector3):TVector3;
procedure LocateFingerJoints(var Beds:TNailBeds;Skin:TSkinNode);
function FingerJointCoordinate(const Beds:TNailBeds;const Point:TVector3):Single;

implementation
uses Math;

procedure AppendNailBeds(var Beds:TNailBeds;Geo:TIndexedTriangleSetNode);
var
  Coord:TCoordinateNode;
  Norm:TNormalNode;
  Parent:array of Integer;
  Count,I,K,J,L,R:Integer;
  Bed:TNailBed;
  P,N,U,V:TVector3;
  Along,Across,Tilt,X,Y,X0,Y0,X1,Y1:Single;
  function Root(A:Integer):Integer;
  begin
    while Parent[A]<>A do A:=Parent[A];
    Result:=A;
  end;
begin
  if (Geo=nil)or not(Geo.Coord is TCoordinateNode)or
    not(Geo.Normal is TNormalNode)then Exit;
  Coord:=TCoordinateNode(Geo.Coord);
  Norm:=TNormalNode(Geo.Normal);
  Count:=Coord.FdPoint.Count;
  if (Count<3)or(Norm.FdVector.Count<>Count)then Exit;
  SetLength(Parent,Count);
  for I:=0 to Count-1 do Parent[I]:=I;
  for I:=0 to Geo.FdIndex.Count-1 do begin
    K:=Geo.FdIndex.Items[I];
    if (K<0)or(K>=Count)then Exit;
    if I mod 3=0 then Continue;
    L:=Root(K);R:=Root(Geo.FdIndex.Items[I-1]);
    if L<>R then Parent[L]:=R;
  end;
  for I:=0 to Count-1 do Parent[I]:=Root(I);
  for I:=0 to Count-1 do if Parent[I]=I then begin
    P:=TVector3.Zero;N:=TVector3.Zero;K:=0;
    for J:=0 to Count-1 do if Parent[J]=I then begin
      P:=P+Coord.FdPoint.Items[J]; N:=N+Norm.FdVector.Items[J]; Inc(K);
    end;
    if (K<3)or(N.LengthSqr<1e-8)then Continue;
    P:=P*(1.0/K); N:=N.Normalize;
    U:=TVector3.CrossProduct(N,Vector3(0,1,0));
    if U.LengthSqr<1e-6 then U:=TVector3.CrossProduct(N,Vector3(0,0,1));
    U:=U.Normalize; V:=TVector3.CrossProduct(U,N);
    { The thumb is oblique to the other four distal phalanges. }
    Along:=0; Across:=0;
    for J:=0 to Count-1 do if Parent[J]=I then begin
      X:=TVector3.DotProduct(Coord.FdPoint.Items[J]-P,U);
      Y:=TVector3.DotProduct(Coord.FdPoint.Items[J]-P,V);
      Along:=Along+X*X; Across:=Across+X*Y;
    end;
    if Along<1e-10 then Continue;
    Tilt:=EnsureRange(Across/Along,-0.65,0.65);
    U:=(U+V*Tilt).Normalize; V:=TVector3.CrossProduct(U,N);
    X0:=0;X1:=0;Y0:=0;Y1:=0;
    for J:=0 to Count-1 do if Parent[J]=I then begin
      X:=TVector3.DotProduct(Coord.FdPoint.Items[J]-P,U);
      Y:=TVector3.DotProduct(Coord.FdPoint.Items[J]-P,V);
      X0:=Min(X0,X);X1:=Max(X1,X);Y0:=Min(Y0,Y);Y1:=Max(Y1,Y);
    end;
    if (X1-X0<1e-5)or(Y1-Y0<1e-5)then Continue;
    Bed:=Default(TNailBed);
    Bed.Origin:=P+U*((X1+X0)*0.5)+V*((Y1+Y0)*0.5);
    Bed.U:=U*(1/(0.55*(X1-X0)));
    Bed.V:=V*(1/(0.44*(Y1-Y0)));
    Bed.N:=N*(1/(0.47*(Y1-Y0)));
    SetLength(Beds,Length(Beds)+1);
    Beds[High(Beds)]:=Bed;
  end;
end;

{ The nail panel identifies the digit. Recover its two last pivot
  positions directly from the inverse bind matrices. The resulting rest
  coordinate is unchanged by the skinning method or the current grip. }
procedure LocateFingerJoints(var Beds:TNailBeds;Skin:TSkinNode);
var I,J,K,Best,Count:Integer;
    A,B,M:TMatrix4;P,Q,Span:TVector3;
    S:string;
    L2,D2,Best2:Single;
begin
  if (Length(Beds)=0) or (Skin=nil) or (Skin.FdInverseBindMatrices.Items=nil) then Exit;
  Count:=Min(Skin.FdJoints.Count,Skin.FdInverseBindMatrices.Items.Count);
  for I:=0 to Count-1 do begin
    if Skin.FdJoints[I]=nil then Continue;
    S:=Skin.FdJoints[I].X3DName;
    if (Length(S)<2) or (S[Length(S)]<>'3') then Continue;
    S[Length(S)]:='2';
    J:=0;
    while (J<Count) and ((Skin.FdJoints[J]=nil) or (Skin.FdJoints[J].X3DName<>S)) do Inc(J);
    if J=Count then Continue;
    M:=Skin.FdInverseBindMatrices.Items[I];if not M.TryInverse(A) then Continue;
    M:=Skin.FdInverseBindMatrices.Items[J];if not M.TryInverse(B) then Continue;
    P:=A.MultPoint(TVector3.Zero);Q:=B.MultPoint(TVector3.Zero);
    Span:=P-Q;L2:=Span.LengthSqr;
    if L2<1E-10 then Continue;
    Best:=-1;Best2:=L2;
    for K:=0 to High(Beds) do begin
      D2:=(P-Beds[K].Origin).LengthSqr;
      if (D2<Best2) and (TVector3.DotProduct(Span,Beds[K].Origin-P)>0) then begin
        Best2:=D2;Best:=K;
      end;
    end;
    if Best<0 then Continue;
    with Beds[Best] do begin
      Distal:=P;Phalanx:=Span;InverseLength2:=1/L2;
    end;
  end;
end;

function FingerJointCoordinate(const Beds:TNailBeds;const Point:TVector3):Single;
var I:Integer;Q:TVector3;T,Best,D2:Single;
begin
  { 0 at the distal joint and -1 at the next joint. Leave the palm
    outside both bands and above the lash-ribbon range of riderSkinRest.w. }
  Result:=-1.42;Best:=MaxSingle;
  for I:=0 to High(Beds) do with Beds[I] do begin
    if InverseLength2<=0 then Continue;
    Q:=Point-Distal;
    T:=EnsureRange(TVector3.DotProduct(Q,Phalanx)*InverseLength2,-1.42,1.35);
    D2:=(Q-Phalanx*T).LengthSqr;
    if (D2>=Best) or (D2*InverseLength2>0.72) then Continue;
    Best:=D2;Result:=T;
  end;
end;

function NailCoordinates(const Beds:TNailBeds;const Point:TVector3):TVector3;
var I:Integer;Q,Local:TVector3;Size,Best:Single;
begin
  { Far vertices all lie outside in the same direction. Do not interpolate
    a fictitious patch across two different fingers near the palm. }
  Result:=Vector3(-3,0,-2);Best:=16;
  for I:=0 to High(Beds) do with Beds[I] do begin
    Q:=Point-Origin;
    Local.X:=TVector3.DotProduct(Q,U);
    if Sqr(Local.X)>Best then Continue;
    Local.Y:=TVector3.DotProduct(Q,V);
    Local.Z:=TVector3.DotProduct(Q,N);
    Size:=Local.LengthSqr;
    if Size>=Best then Continue;
    Best:=Size;Result:=Local;
    if Origin.X<0 then Result.X:=-Result.X;
  end;
end;
end.

unit Osm3dBridgeMedian;
{$mode objfpc}{$H+}

{ A raised median between two carriageways on skew abutments. Neither
  carriageway is moved, stretched across the gap, or used to resample the
  other one's gradient. The two bank lines can run obliquely to traffic. }
interface

uses Osm3dGeomBridges, Osm3dGroundComposite;

type
  TBridgeInnerSides=array of ShortInt;

procedure EmitBridgeMedians(const Specs:TBridgeSpecArray;
  Target:TGroundCompositeMesh;out Inner:TBridgeInnerSides);

implementation
uses Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh;

type
  TBoundary=record
    Point:array of TVector3;
    Station:array of Double;
    At:Integer;
  end;
  TRow=record
    A,B,TA,TB:TVector3;
  end;

function FacingEdge(const S:TBridgeSpec;Side:Integer;Reverse:Boolean;
  out Edge:TBoundary):Boolean;
var I,J,M:Integer;Border:TXZArray;L,D:Double;
begin
  Result:=False;
  M:=High(S.Center);
  if (M<1) or (High(S.CenterY)<>M) or (S.Width<4) or (S.CurbSign<>0) or
    S.CommonDeck or (S.MedianWith<>0) or
    (Length(S.Tracks)<>0) or S.Details.Suspension or (S.Details.DeckGroup<>'') then Exit;
  { The walkway pass also stores the carriageway sections when it
    attaches an outer footway. Use those actual deck edges. A fork or
    an intervening footway must still keep the two decks separate. }
  if Length(S.Sections)=0 then
    OffsetPolyline(S.Center,Side*S.Width*0.5,Border)
  else begin
    if High(S.Sections)<>M then Exit;
    SetLength(Border,M+1);
    for I:=0 to M do with S.Sections[I] do begin
      if HasTip or MergeStripe or (OpenSide<>0) or
        ((Side>0) and WalkPositive) or ((Side<0) and WalkNegative) then Exit;
      if Side>0 then Border[I]:=Positive else Border[I]:=Negative;
    end
  end;
  SetLength(Edge.Point,M+1);SetLength(Edge.Station,M+1);
  Edge.At:=0;
  L:=0;
  for I:=0 to M do begin
    J:=I;if Reverse then J:=M-I;
    Edge.Point[I]:=Vector3(Border[J].X,S.CenterY[J],Border[J].Z);
    if I>0 then begin
      D:=Hypot(Edge.Point[I].X-Edge.Point[I-1].X,Edge.Point[I].Z-Edge.Point[I-1].Z);
      if D<0.005 then Exit;
      L+=D
    end;
    Edge.Station[I]:=L;
  end;
  if L<8 then Exit;
  for I:=1 to M do Edge.Station[I]/=L;
  Result:=True;
end;

function Sample(var Edge:TBoundary;T:Double):TVector3;
var F:Double;
begin
  with Edge do begin
    while (At<High(Point)-1) and (Station[At+1]<=T) do Inc(At);
    if T>=1 then Exit(Point[High(Point)]);
    F:=(T-Station[At])/(Station[At+1]-Station[At]);
    Result:=Point[At]+(Point[At+1]-Point[At])*F;
  end;
end;

function Strip(const A,B:TBridgeSpec;Target:TGroundCompositeMesh):Integer;
var
  Side,I,N:Integer;
  L,R:TBoundary;
  T,Next,Run,Gap,Skew,DX,DZ,H:Double;
  Right,Forward,Across,D,U:TVector3;
  Rows:array of TRow;
  P,Q:TRow;
  procedure Quad(const A0,A1,A2,A3,Outside:TVector3);
  var V:TMeshVertex;Normal:TVector3;Idx:array[0..3]of Integer;K:Integer;
  begin
    Normal:=TVector3.CrossProduct(A1-A0,A3-A0);
    if Normal.Length<0.000001 then Exit;
    Normal:=Normal.Normalize;
    if TVector3.DotProduct(Normal,Outside)<0 then Normal:=-Normal;
    V.Normal:=Normal;V.OsmId:=A.WayId;
    for K:=0 to 3 do begin
      case K of 0:V.Position:=A0;1:V.Position:=A1;2:V.Position:=A2;3:V.Position:=A3 end;
      V.UV:=MakeUV(TVector3.DotProduct(V.Position,Forward),
        TVector3.DotProduct(V.Position,Right)+V.Position.Y);
      Idx[K]:=Target.AppendVertex(V,GROUND_MAT_PAVEMENT);
    end;
    if TVector3.DotProduct(TVector3.CrossProduct(A1-A0,A3-A0),Normal)>0 then begin
      Target.AppendTriangle(Idx[0],Idx[1],Idx[2]);Target.AppendTriangle(Idx[0],Idx[2],Idx[3])
    end else begin
      Target.AppendTriangle(Idx[0],Idx[2],Idx[1]);Target.AppendTriangle(Idx[0],Idx[3],Idx[2])
    end;
  end;
begin
  Result:=0;
  if (Length(A.Center)<2) or (Length(B.Center)<2) or (A.Layer<>B.Layer) or
    (A.Mat<>B.Mat) or (A.WayId=B.WayId) then Exit;
  DX:=A.Center[High(A.Center)].X-A.Center[0].X;DZ:=A.Center[High(A.Center)].Z-A.Center[0].Z;
  Run:=Hypot(DX,DZ);if Run<8 then Exit;
  Forward:=Vector3(DX/Run,0,DZ/Run);Right:=Vector3(DZ/Run,0,-DX/Run);
  Side:=Sign((B.Center[High(B.Center)].X-A.Center[0].X)*DZ-
             (B.Center[High(B.Center)].Z-A.Center[0].Z)*DX);
  if (Side=0) or not FacingEdge(A,Side,False,L) or not FacingEdge(B,Side,True,R) then Exit;
  { Walk both original grids. Each bend is an endpoint, even if the two
    directions were subdivided with different segment counts. }
  Across:=Right*Side;U:=Vector3(0,1,0);
  SetLength(Rows,Length(L.Point)+Length(R.Point));
  T:=0;N:=0;
  repeat
    P.A:=Sample(L,T);P.B:=Sample(R,T);
    D:=P.B-P.A;
    Gap:=TVector3.DotProduct(D,Across);
    Skew:=Abs(TVector3.DotProduct(D,Forward));
    if (Gap<0.25) or (Gap>6) or (Skew>Min(12,Run*0.24)) or (Abs(D.Y)>1.05) then Exit;
    H:=Max(P.A.Y,P.B.Y)+0.13;
    P.TA:=P.A;P.TB:=P.B;P.TA.Y:=H;P.TB.Y:=H;
    if N>0 then begin
      Q:=Rows[N-1];
      { Degenerate strips and diverging slip roads must keep both rails. }
      if (TVector3.DotProduct(P.A-Q.A,Forward)<=0) or (TVector3.DotProduct(P.B-Q.B,Forward)<=0) or
        (Side*TVector3.CrossProduct(P.A-Q.A,Q.B-Q.A).Y<0.000001) or
        (Side*TVector3.CrossProduct(P.B-Q.B,P.B-P.A).Y<0.000001) then Exit;
    end;
    Rows[N]:=P;Inc(N);
    if T>=1 then Break;
    Next:=Min(L.Station[L.At+1],R.Station[R.At+1]);
    if Abs(L.Station[L.At+1]-R.Station[R.At+1])*Run<0.001 then
      Next:=Max(L.Station[L.At+1],R.Station[R.At+1]);
    if (Next<=T) or (N>=Length(Rows)) then Exit;
    T:=Next;
  until False;
  for I:=1 to N-1 do begin
    P:=Rows[I-1];Q:=Rows[I];
    Quad(P.TA,P.TB,Q.TB,Q.TA,U);
    Quad(P.A,Q.A,Q.TA,P.TA,-Across);
    Quad(P.B,Q.B,Q.TB,P.TB,Across);
  end;
  with Rows[0] do Quad(A,B,TB,TA,-Forward);
  with Rows[N-1] do Quad(A,B,TB,TA,Forward);
  Result:=Side;
end;

procedure EmitBridgeMedians(const Specs:TBridgeSpecArray;
  Target:TGroundCompositeMesh;out Inner:TBridgeInnerSides);
var I,J,Side:Integer;
begin
  SetLength(Inner,Length(Specs));
  if Target=nil then Exit;
  Target.BeginSurfaceDetails;
  for I:=0 to High(Specs) do if (Specs[I].Details.MedianPeer>0) and (Inner[I]=0) then
    for J:=I+1 to High(Specs) do
      if (Specs[I].Details.MedianPeer=Specs[J].WayId) and
         (Specs[J].Details.MedianPeer=Specs[I].WayId) and (Inner[J]=0) then begin
        Side:=Strip(Specs[I],Specs[J],Target);
        if Side=0 then Continue;
        Inner[I]:=Side;Inner[J]:=Side;Break
      end;
end;

end.

unit Osm3dBridgeTramways;

{$mode objfpc}{$H+}
{ A pair of traffic lanes can straddle two tram axes on ONE mapped slab.
  Only the closed bridge outline can establish this relationship. Nearby
  lines, a shared name and similar elevations alone are insufficient. }
interface

uses Osm3dGeomBridges,Osm3dOsmData,Osm3dGeoMath,Osm3dGeomMesh;

type
  TMedianPair=record
    Track:array[0..1] of Integer;
    First,Last:array[0..1] of Double;
  end;

procedure IdentifyTramDecks(var Spans:TBridgeSpecArray;Dataset:TOSMDataset);
function MedianTracks(const Spans:TBridgeSpecArray;const P,Q:TBridgeSpec;
  Separation:Double;out Pair:TMedianPair):Boolean;
procedure RemoveEmbeddedTrams(var Spans:TBridgeSpecArray);

function AlignTramEnds(const Spans:TBridgeSpecArray;Mesh:TMesh):Boolean;

implementation

uses Math,SysUtils,Osm3dGroundComposite,Osm3dGeomRoads;

procedure IdentifyTramDecks(var Spans:TBridgeSpecArray;Dataset:TOSMDataset);
var I,J,T,OutlineLayer:Integer;W:TOSMWay;A,B:Boolean;
begin
  if Dataset=nil then Exit;
  T:=0;
  for I:=0 to High(Spans) do if Spans[I].TramGauge>0 then Inc(T);
  if T<2 then Exit;
  for W in Dataset.Ways.Values do begin
    if (Length(W.NodeRefs)<9) or (W.NodeRefs[High(W.NodeRefs)]<>W.NodeRefs[0]) or
       not W.Tags.HasKeyValue('man_made','bridge') then Continue;
    OutlineLayer:=StrToIntDef(W.Tags.Get('layer'),0);
    for I:=0 to High(Spans) do with Spans[I] do begin
      if (OutlineLayer<>Layer) or not BankSpan or
         (EndNodes[0]<=0) or (EndNodes[1]<=0) or (EndNodes[0]=EndNodes[1]) then Continue;
      A:=False;B:=False;
      for J:=0 to High(W.NodeRefs)-1 do begin
        if W.NodeRefs[J]=EndNodes[0] then A:=True;
        if W.NodeRefs[J]=EndNodes[1] then B:=True
      end;
      if A and B then begin
        if OutlineId=0 then OutlineId:=W.Id else OutlineId:=-1
      end
    end
  end
end;

function MedianTracks(const Spans:TBridgeSpecArray;const P,Q:TBridgeSpec;
  Separation:Double;out Pair:TMedianPair):Boolean;
var I,J,N,A,B,Side,Count:Integer;
    DX,DZ,Run,Half,Offset,Along,Prev,SignP,EndHeight,Dir:Double;
    Start,Finish:TXZ;
begin
  Result:=False;
  if (P.OutlineId<=0) or (P.OutlineId<>Q.OutlineId) or
    (Abs(Separation)<7) or (Abs(Separation)>20) then Exit;
  A:=High(P.Center);B:=High(Q.Center);
  Start.X:=0.5*(P.Center[0].X+Q.Center[B].X);Start.Z:=0.5*(P.Center[0].Z+Q.Center[B].Z);
  Finish.X:=0.5*(P.Center[A].X+Q.Center[0].X);Finish.Z:=0.5*(P.Center[A].Z+Q.Center[0].Z);
  DX:=Finish.X-Start.X;DZ:=Finish.Z-Start.Z;Run:=Hypot(DX,DZ);
  if Run<10 then Exit;
  DX:=DX/Run;DZ:=DZ/Run;Half:=Abs(Separation)*0.5;
  SignP:=-Sign(Separation);
  Pair.Track[0]:=-1;Pair.Track[1]:=-1;Count:=0;
  for I:=0 to High(Spans) do with Spans[I] do begin
    if (OutlineId<>P.OutlineId) or (Layer<>P.Layer) then Continue;
    if Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE] then begin
      if (WayId<>P.WayId) and (WayId<>Q.WayId) then Exit;
      Continue
    end;
    if Mat<>GROUND_MAT_ROAD_RAILWAY then Continue;
    N:=High(Center);
    if (N<1) or (Length(CenterY)<=N) or (TramGauge<=0) or WeldJoints or ExplicitDetails or
      (Details.DeckGroup<>'') or not BankSpan then Exit;
    Dir:=(Center[N].X-Center[0].X)*DX+(Center[N].Z-Center[0].Z)*DZ;
    if Abs(Dir)<Run*0.85 then Exit;
    Side:=Ord(((Center[0].X-Start.X)*DZ-(Center[0].Z-Start.Z)*DX)*SignP<0);
    if Pair.Track[Side]>=0 then Exit;
    Pair.Track[Side]:=I;Inc(Count);Prev:=-1e30;
    for J:=0 to N do begin
      if Dir>0 then A:=J else A:=N-J;
      Along:=(Center[A].X-Start.X)*DX+(Center[A].Z-Start.Z)*DZ;
      if (Along<=Prev) or ((J=0) and (Abs(Along)>2)) or
          ((J=N) and (Abs(Along-Run)>2)) then Exit;
      Prev:=Along;
      Offset:=((Center[A].X-Start.X)*DZ-(Center[A].Z-Start.Z)*DX)*SignP*(1-2*Side);
      if (Offset<TramGauge*0.5+0.25) or (Offset+TramGauge*0.5+0.20>Half) then Exit;
      EndHeight:=P.CenterY[0]+(P.CenterY[High(P.Center)]-P.CenterY[0])*Along/Run;
      if Abs(CenterY[A]-EndHeight)>0.65 then Exit;
      if J=0 then Pair.First[Side]:=Offset;
      if Abs(Offset-Pair.First[Side])>0.85 then Exit;
      if J=N then Pair.Last[Side]:=Offset
    end;
    { Keep curved tramways as independent structures. }
    for J:=1 to N-1 do begin
      Along:=((Center[J].X-Start.X)*DX+(Center[J].Z-Start.Z)*DZ)/Run;
      Offset:=((Center[J].X-Start.X)*DZ-(Center[J].Z-Start.Z)*DX)*SignP*(1-2*Side);
      if Abs(Offset-Pair.First[Side]-(Pair.Last[Side]-Pair.First[Side])*Along)>0.12 then Exit
    end
  end;
  Result:=Count=2
end;

{ A skew bank meets each track at a different station. Align the actual
  terminal cross-section of the ground rail ribbon before carving the
  embedded steel. Match both edges and the gauge at the original OSM
  node. A continuation beyond the same node is ambiguous and is skipped. }
function AlignTramEnds(const Spans:TBridgeSpecArray;Mesh:TMesh):Boolean;
var I,E:Integer;V:TMeshVertexArray;Idx:TMeshIndexArray;
  function FitEnd(const S:TBridgeSpec;Side:Integer):Boolean;
  var
    T:TDeckTrack; Mid,Axis,EndPoint,Node:TXZ;
    Run,Offset,Half,D0,D1,DX,DZ,SignU,TX,TZ,SideDot:Double;
    Row,Tr,J,A,B,C,U,W:Integer;
    function D2(const P:TXZ):Double;
    begin Result:=Sqr(P.X-EndPoint.X)+Sqr(P.Z-EndPoint.Z) end;
  begin
    Result:=False;
    Row:=Side*High(S.Center);
    if not BridgeEndFrame(S,Row,Mid,Axis,Run) then Exit;
    T:=S.Tracks[0];Offset:=(2*Side-1)*(T.Offset+Side*T.Drift);
    EndPoint.X:=Mid.X+Offset*Axis.Z;EndPoint.Z:=Mid.Z-Offset*Axis.X;
    Node:=T.Nodes[Ord(D2(T.Nodes[1])<D2(T.Nodes[0]))];
    if D2(Node)>Sqr(2.05) then Exit;
    Half:=0.5*(T.Gauge+RAIL_HEAD_M)/RAIL_U_PITCH;
    U:=-1;W:=-1;SignU:=0;
    for Tr:=0 to Mesh.TriangleCount-1 do begin
      A:=Idx[3*Tr];
      if (Abs(V[A].Position.X-Node.X)>Half+0.06) or
         (Abs(V[A].Position.Z-Node.Z)>Half+0.06) then begin
        A:=Idx[3*Tr+1];
        if (Abs(V[A].Position.X-Node.X)>Half+0.06) or
           (Abs(V[A].Position.Z-Node.Z)>Half+0.06) then Continue
      end;
      for J:=0 to 2 do begin
        A:=Idx[3*Tr+J];B:=Idx[3*Tr+(J+1) mod 3];
        if (Abs(V[A].UV.Y-V[B].UV.Y)>0.001) or
           (Abs(V[A].UV.X-V[B].UV.X)<0.99) then Continue;
        TX:=0.5*(V[A].Position.X+V[B].Position.X);
        TZ:=0.5*(V[A].Position.Z+V[B].Position.Z);
        if Sqr(TX-Node.X)+Sqr(TZ-Node.Z)>Sqr(0.035) then Continue;
        DX:=V[A].Position.X-TX;DZ:=V[A].Position.Z-TZ;
        if Abs(Hypot(DX,DZ)-Half)>0.04 then Continue;
        SideDot:=DX*Axis.Z-DZ*Axis.X;
        if Abs(SideDot)<0.96*Half then Continue;
        C:=Idx[3*Tr+(J+2) mod 3];
        D0:=(V[C].Position.X-EndPoint.X)*Axis.X+(V[C].Position.Z-EndPoint.Z)*Axis.Z;
        D1:=(V[C].Position.X-TX)*Axis.X+(V[C].Position.Z-TZ)*Axis.Z;
        if (U>=0) or (D0<=0.05) or (D1<=0.05) then Exit;
        U:=A;W:=B;SignU:=Sign(SideDot)
      end
    end;
    if U<0 then Exit;
    { Keep a margin smaller than two carve cells for the final cut. }
    TX:=EndPoint.X-Axis.X/64;TZ:=EndPoint.Z-Axis.Z/64;
    DX:=SignU*Half*Axis.Z;DZ:=-SignU*Half*Axis.X;
    V[U].Position.X:=TX+DX;V[U].Position.Z:=TZ+DZ;
    V[W].Position.X:=TX-DX;V[W].Position.Z:=TZ-DZ;
    Result:=True
  end;
begin
  Result:=False;
  if (Mesh=nil) or (Mesh.TriangleCount=0) then Exit;
  V:=nil;Idx:=nil;
  for I:=0 to High(Spans) do with Spans[I] do begin
    if not SharedLanding or (Length(Tracks)<>1) or (Length(Center)<2) then Continue;
    if V=nil then begin V:=Mesh.Vertices;Idx:=Mesh.Indices end;
    for E:=0 to 1 do if FitEnd(Spans[I],E) then Result:=True
  end
end;

procedure RemoveEmbeddedTrams(var Spans:TBridgeSpecArray);
var I,N:Integer;
begin
  N:=0;
  for I:=0 to High(Spans) do
    if Spans[I].TramGauge>=0 then begin
      if I<>N then Spans[N]:=Spans[I];
      Spans[N].Num:=N;Inc(N)
    end;
  SetLength(Spans,N)
end;

end.

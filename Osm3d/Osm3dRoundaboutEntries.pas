unit Osm3dRoundaboutEntries;
{$mode objfpc}{$H+}
{ Plan once per directed road that feeds a priority ring. Use the traffic graph
  after the final height pass. Paint belongs to the existing road furniture
  batch and does not participate in depth queries for wheels. }
interface

uses CastleVectors, Osm3dGeomMesh, Osm3dGeomRoads, Osm3dGroundSurfaceQuery,
  Osm3dGeomCrossings, Osm3dOsmData;

function AppendRoundaboutEntries(const Roads:TRoadCenterlineSegArray;
  Data:TOSMDataset; Query:TGroundSurfaceQuery; Plan:TCrossingPlan; var Mesh:TMesh):Integer;

implementation

uses Math, Generics.Collections, Osm3dVehicleData, Osm3dRoadSurface,
  Osm3dRoadFurniture;

type
  TArcEnd=record
    Arms,Inbound:Integer;
    Valid:Boolean;
    HalfWidth:Single;
    Tangent,Center:TVector3;
  end;
  TEnds=specialize TDictionary<Int64,TArcEnd>;
  TInbound=specialize TDictionary<Int64,Integer>;
  TMark=record
    Points:array[0..2] of TVector3;
  end;
  TMarkRow=array[0..39] of TMark;

function PointOf(const R:TRoadCenterlineSeg;AtB:Boolean):TVector3;inline;
begin
  if AtB then Result:=Vector3(R.X1,R.Traffic.Y1,R.Z1)
  else Result:=Vector3(R.X0,R.Traffic.Y0,R.Z0);
end;

function EndNode(const R:TRoadCenterlineSeg;AtB:Boolean):Int64;inline;
begin
  if AtB then Result:=R.Traffic.NodeB else Result:=R.Traffic.NodeA;
end;

function UnitXZ(const P:TVector3):TVector3;inline;
var D:Single;
begin
  D:=Hypot(P.X,P.Z);
  if D<0.001 then Exit(TVector3.Zero);
  Result:=Vector3(P.X/D,0,P.Z/D);
end;

function Blocked(const R:TRoadCenterlineSeg;AtB:Boolean):Boolean;
const Masks:array[Boolean] of LongWord=(
    TRAFFIC_SIGNAL_A or TRAFFIC_STOP_A,TRAFFIC_SIGNAL_B or TRAFFIC_STOP_B);
begin
  Result:=R.IsBridge or
    ((R.Traffic.Flags and (Masks[AtB] or TRAFFIC_TUNNEL or TRAFFIC_BRIDGE))<>0) or
    ((R.Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0) or
    not (R.Surface.Asphalt in [ROAD_SURFACE_UNKNOWN,ROAD_SURFACE_ASPHALT,ROAD_SURFACE_CONCRETE]);
end;

procedure RegisterArc(Ends:TEnds;const R:TRoadCenterlineSeg;AtB:Boolean);
var N:Int64;E:TArcEnd;P,D:TVector3;Forward:Boolean;
begin
  N:=EndNode(R,AtB);
  if N<=0 then Exit;
  P:=PointOf(R,AtB);
  Forward:=(R.Traffic.Flags and TRAFFIC_FORWARD)<>0;
  D:=UnitXZ(PointOf(R,Forward)-PointOf(R,not Forward));
  if not Ends.TryGetValue(N,E) then begin
    E:=Default(TArcEnd);
    E.Center:=P;
    E.Valid:=True;
  end;
  Inc(E.Arms);
  if AtB=Forward then Inc(E.Inbound);
  if Blocked(R,AtB) or not MotorRoad(R.Traffic) or (D.LengthSqr<0.9) or
     (Forward=((R.Traffic.Flags and TRAFFIC_BACKWARD)<>0)) or
     (TrafficApproachPriority(R.Traffic,not AtB)<0) or
     ((E.Center-P).Length>0.4) or ((E.Arms>1) and
      (TVector3.DotProduct(E.Tangent,D)<0.48)) then E.Valid:=False;
  E.Tangent:=E.Tangent+D;
  E.HalfWidth:=Max(E.HalfWidth,0.5*RoadWidthAt(R.Surface,R.Width,Ord(AtB)));
  Ends.AddOrSetValue(N,E);
end;

function AppendRoundaboutEntries(const Roads:TRoadCenterlineSegArray;
  Data:TOSMDataset; Query:TGroundSurfaceQuery; Plan:TCrossingPlan; var Mesh:TMesh):Integer;
var
  Ends:TEnds;
  Incoming:TInbound;
  Next:array of Integer;
  ArcIndices:array of Integer;
  I,ArcCount:Integer;
  procedure RegisterRoad(Entry:Integer);
  var N:Int64;H:Integer;
  begin
    N:=EndNode(Roads[Entry div 2],Odd(Entry));
    if N=0 then Exit;
    if not Incoming.TryGetValue(N,H) then H:=-1;
    Next[Entry]:=H;
    Incoming.AddOrSetValue(N,Entry);
  end;
  function Previous(Entry:Integer):Integer;
  var N,Exclude:Int64;K:Integer;
  begin
    Result:=-1;
    N:=EndNode(Roads[Entry div 2],not Odd(Entry));
    Exclude:=EndNode(Roads[Entry div 2],Odd(Entry));
    if Ends.ContainsKey(N) or not Incoming.TryGetValue(N,K) then Exit;
    while K>=0 do begin
      if EndNode(Roads[K div 2],not Odd(K))<>Exclude then begin
        if Result>=0 then Exit(-1);  { stop at another junction }
        Result:=K;
      end;
      K:=Next[K];
    end;
  end;
  function Controlled(Entry:Integer;RangeM:Single):Boolean;
  const
    Stop:array[Boolean] of LongWord=(TRAFFIC_STOP_A or TRAFFIC_SIGNAL_A,
      TRAFFIC_STOP_B or TRAFFIC_SIGNAL_B);
    Yield:array[Boolean] of LongWord=(TRAFFIC_YIELD_A,TRAFFIC_YIELD_B);
  var I:Integer;R:^TRoadCenterlineSeg;
  begin
    Result:=False;
    { A signal can occupy a separate OSM node on the approach. Only inspect
      the incoming direction, stopping at an explicit yield or a fork. }
    for I:=0 to 14 do begin
      if Entry<0 then Exit;
      R:=@Roads[Entry div 2];
      if (R^.Traffic.Flags and Stop[Odd(Entry)])<>0 then Exit(True);
      if (R^.Traffic.Flags and Yield[Odd(Entry)])<>0 then Exit;
      RangeM-=Hypot(R^.X1-R^.X0,R^.Z1-R^.Z0);
      if RangeM<0 then Exit;
      Entry:=Previous(Entry);
    end;
  end;
  procedure LaneEdges(const Layout:TRoadLaneLayout;Width:Single;AtB:Boolean;
    InLanes,OutLanes:Integer;out Lo,Hi:Single);
  var CrossWidth,InboundWidth,Edge:Single;I:Integer;
  begin
    CrossWidth:=2*Layout.Edge;
    InboundWidth:=0;
    if (Layout.Count=InLanes+OutLanes+Layout.BothWays) and
       (Layout.Count<=Length(Layout.Widths)) then
      for I:=0 to Layout.Count-1 do begin
        CrossWidth+=Layout.Widths[I];
        if (AtB and (I<InLanes)) or (not AtB and (I>=Layout.Count-InLanes)) then
          InboundWidth+=Layout.Widths[I];
      end;
    if (CrossWidth>0.1) and (InboundWidth>0.1) then begin
      Edge:=Layout.Edge*Width/CrossWidth;
      InboundWidth:=InboundWidth*Width/CrossWidth;
    end else begin
      Edge:=0;
      InboundWidth:=Width*InLanes/(InLanes+OutLanes);
    end;
    Hi:=0.5*Width-Edge-0.38;
    Lo:=0.5*Width-Edge-InboundWidth+0.25;
  end;
  function CheckPoint(var P:TVector3):Boolean;
  var H:TSurfaceHit;
  begin
    if not Query.Sample(P.X,P.Z,H,False,P.Y) or
       (Abs(H.Position.Y-P.Y)>0.46) or not (H.MaterialId in [24..27]) or
       (H.Normal.Y<0.86) then Exit(False);
    P:=H.Position;
    Result:=True;
  end;
  function ClearRing(const Center,Right,Travel:TVector3;Lo,Hi:Single):Boolean;
  { Test the swept cross-section against the actual arcs. A tangent at the
    OSM junction is a poor approximation on a long, tangential approach. }
  var I:Integer;R:^TRoadCenterlineSeg;X0,Y0,X1,Y1,W,T,U,Fit:Single;
      A,B:TVector3;
    function CornerHit(X,Y:Single):Boolean;inline;
    var DX,DY,S,F:Single;
    begin
      DX:=X1-X0;DY:=Y1-Y0;
      S:=EnsureRange(((X-X0)*DX+(Y-Y0)*DY)*Fit,0,1);
      F:=0.24+0.5*RoadWidthAt(R^.Surface,R^.Width,S);
      Result:=Sqr(X-X0-S*DX)+Sqr(Y-Y0-S*DY)<Sqr(F);
    end;
    function EndHit(X,Y,At:Single):Boolean;inline;
    begin
      Result:=Sqr(X-EnsureRange(X,Lo,Hi))+Sqr(Y-EnsureRange(Y,-0.61,0))<
        Sqr(0.24+0.5*RoadWidthAt(R^.Surface,R^.Width,At));
    end;
  begin
    Result:=False;
    for I:=0 to ArcCount-1 do begin
      R:=@Roads[ArcIndices[I]];
      W:=0.5*R^.Width+0.26;
      T:=W+Max(Abs(Lo),Abs(Hi))+0.62;
      if (Min(R^.X0,R^.X1)>Center.X+T) or (Max(R^.X0,R^.X1)<Center.X-T) or
         (Min(R^.Z0,R^.Z1)>Center.Z+T) or (Max(R^.Z0,R^.Z1)<Center.Z-T) or
         (Min(R^.Traffic.Y0,R^.Traffic.Y1)>Center.Y+1.6) or
         (Max(R^.Traffic.Y0,R^.Traffic.Y1)<Center.Y-1.6) then Continue;
      A:=PointOf(R^,False)-Center;B:=PointOf(R^,True)-Center;
      X0:=TVector3.DotProduct(A,Right); Y0:=TVector3.DotProduct(A,Travel);
      X1:=TVector3.DotProduct(B,Right); Y1:=TVector3.DotProduct(B,Travel);
      if (Min(X0,X1)>Hi+W) or (Max(X0,X1)<Lo-W) or
         (Min(Y0,Y1)>W) or (Max(Y0,Y1)<-0.61-W) then Continue;
      Fit:=1/Max(0.00001,Sqr(X1-X0)+Sqr(Y1-Y0));
      if EndHit(X0,Y0,0) or EndHit(X1,Y1,1) or
         CornerHit(Lo,0) or CornerHit(Hi,0) or
         CornerHit(Lo,-0.61) or CornerHit(Hi,-0.61) then Exit;
      { Long segments can pass through the middle without touching a corner. }
      if (Y0+0.305)*(Y1+0.305)<=0 then begin
        if Abs(Y1-Y0)<0.0001 then Exit;
        U:=X0-(Y0+0.305)*(X1-X0)/(Y1-Y0);
        if (U>=Lo) and (U<=Hi) then Exit;
      end;
    end;
    Result:=True;
  end;
  function FitMark(var Mark:TMark):Boolean;
  { A triangle bridging a grade break can clip halfway along one edge even
    when all three vertices and the barycentre rest on the pavement. Keep
    the batch at one triangle per mark, fitting its height to the range of
    errors over the footprint. A sharper break moves the entire row back. }
  const Grid=12;
  var I,J:Integer;A,U,V,P:TVector3;Delta,Lo,Hi,Lift:Single;
  begin
    Result:=False;
    for I:=0 to 2 do if not CheckPoint(Mark.Points[I]) then Exit;
    A:=Mark.Points[0];
    U:=(Mark.Points[1]-A)/Grid;
    V:=(Mark.Points[2]-A)/Grid;
    Lo:=0;Hi:=0;
    for J:=0 to Grid-1 do
      for I:=0 to Grid-J do begin
        if (J=0) and ((I=0) or (I=Grid)) then Continue;
        P:=A+U*I+V*J;
        Delta:=P.Y;
        if not CheckPoint(P) then Exit;
        Delta:=P.Y-Delta;
        Lo:=Min(Lo,Delta);Hi:=Max(Hi,Delta);
        if Hi-Lo>0.0026 then Exit;
      end;
    Lift:=0.0025+0.5*(Lo+Hi);
    for I:=0 to 2 do Mark.Points[I].Y+=Lift;
    Result:=True;
  end;
  function Row(const Center,Right,Travel:TVector3;Lo,Hi:Single;
    Id:Int64):Boolean;
  var
    Marks:TMarkRow;N,K,B:Integer;
    Gap,Half,Offset:Single;
    U,V,Normal:TVector3;
  begin
    Result:=False;
    N:=Min(Length(Marks),Floor((Hi-Lo)/0.66));
    if N<3 then Exit;
    Gap:=(Hi-Lo)/N;
    Half:=Min(0.245,Gap*0.36);
    if not ClearRing(Center,Right,Travel,Lo,Hi) then Exit;
    if (Plan<>nil) and Plan.IntersectsPaint(Center+Right*Lo,Center+Right*Hi,0.68) then Exit;
    for K:=0 to N-1 do begin
      Offset:=Lo+Gap*(K+0.5);
      with Marks[K] do begin
        Points[0]:=Center+Right*(Offset-Half);
        Points[1]:=Center+Right*(Offset+Half);
        Points[2]:=Center+Right*Offset-Travel*0.61;
        if not FitMark(Marks[K]) then Exit;
      end;
    end;
    if Mesh=nil then Mesh:=TMesh.Create('road_furniture');
    Mesh.CurrentOsmId:=Id;
    for K:=0 to N-1 do with Marks[K] do begin
      B:=Mesh.VertexCount;
      U:=Points[1]-Points[0];V:=Points[2]-Points[0];
      Normal:=TVector3.CrossProduct(U,V).Normalize;
      if Normal.Y<0 then Normal:=-Normal;
      Mesh.AddVertex(Points[0],Normal,StreetPanelUV(SIGN_WHITE,K,0.01,0.1));
      Mesh.AddVertex(Points[1],Normal,StreetPanelUV(SIGN_WHITE,K,0.99,0.1));
      Mesh.AddVertex(Points[2],Normal,StreetPanelUV(SIGN_WHITE,K,0.5,0.2525));
      if TVector3.CrossProduct(U,V).Y>0 then Mesh.AddTriangle(B,B+1,B+2)
      else Mesh.AddTriangle(B,B+2,B+1);
    end;
    Result:=True;
  end;
  function Approach(Entry:Integer):Boolean;
  var
    N:Int64;Arc:TArcEnd;R:^TRoadCenterlineSeg;Way:TOSMWay;
    AtB:Boolean;K,InLanes,OutLanes:Integer;
    A,B,Right,Travel,Center:TVector3;
    Start,Run,D,T,Width,Lo,Hi,Limit:Single;
  begin
    Result:=False;
    N:=EndNode(Roads[Entry div 2],Odd(Entry));
    if (N<=0) or not Ends.TryGetValue(N,Arc) or not Arc.Valid or
       (Arc.Arms<>2) or (Arc.Inbound<>1) or (Arc.HalfWidth<1.4) then Exit;
    Start:=0;
    Limit:=Min(26,Arc.HalfWidth+Max(8.0,2.4*Roads[Entry div 2].Width));
    if Controlled(Entry,Limit) then Exit;
    D:=Arc.HalfWidth+0.37;
    for K:=0 to 14 do begin
      if Entry<0 then Exit;
      R:=@Roads[Entry div 2];
      AtB:=Odd(Entry);
      if Blocked(R^,AtB) or (TrafficApproachPriority(R^.Traffic,not AtB)>0) then Exit;
      if Data<>nil then begin
        Way:=Data.FindWay(R^.WayId);
        if (Way<>nil) and ((Way.Tags.GetLower('lane_markings')='no') or
          (Way.Tags.GetLower('highway')='service') or Way.HasPhotoProfile) then Exit;
      end;
      A:=PointOf(R^,AtB);B:=PointOf(R^,not AtB);
      Run:=Hypot(B.X-A.X,B.Z-A.Z);
      if (Run<0.005) or ((Start=0) and ((A-Arc.Center).Length>0.45)) then Exit;
      Travel:=UnitXZ(A-B);
      Right:=TrafficRight(Travel);
      if (R^.Traffic.Flags and TRAFFIC_LEFT_HAND)<>0 then Right:=-Right;
      if AtB then begin
        InLanes:=R^.Traffic.ForwardLanes;OutLanes:=R^.Traffic.BackwardLanes;
      end else begin
        InLanes:=R^.Traffic.BackwardLanes;OutLanes:=R^.Traffic.ForwardLanes;
      end;
      if InLanes<=0 then Exit;
      D:=Max(D,Start+0.05);
      while (D+0.62<=Start+Run) and (D<=Limit) do begin
        T:=(D-Start)/Run;
        Center:=A+(B-A)*T;
        if AtB then T:=1-T;
        Width:=RoadWidthAt(R^.Surface,R^.Width,T);
        LaneEdges(R^.Surface.Layout,Width,AtB,InLanes,OutLanes,Lo,Hi);
        if Row(Center,Right,Travel,Lo,Hi,R^.WayId) then Exit(True);
        D+=0.24;
      end;
      Start+=Run;
      if Start>Limit then Exit;
      Entry:=Previous(Entry);
    end;
  end;
begin
  Result:=0;
  if (Query=nil) or (Length(Roads)<3) then Exit;
  Ends:=TEnds.Create;ArcCount:=0;ArcIndices:=nil;
  try
    for I:=0 to High(Roads) do if (Roads[I].Traffic.Flags and TRAFFIC_ROUNDABOUT)<>0 then begin
      if ArcCount=Length(ArcIndices) then SetLength(ArcIndices,Max(32,ArcCount*2));
      ArcIndices[ArcCount]:=I;Inc(ArcCount);
      RegisterArc(Ends,Roads[I],False);
      RegisterArc(Ends,Roads[I],True);
    end;
    if Ends.Count=0 then Exit;
    Incoming:=TInbound.Create;
    try
      SetLength(Next,2*Length(Roads));
      for I:=0 to High(Roads) do if MotorRoad(Roads[I].Traffic) and
          ((Roads[I].Traffic.Flags and TRAFFIC_ROUNDABOUT)=0) then begin
        if (Roads[I].Traffic.Flags and TRAFFIC_BACKWARD)<>0 then RegisterRoad(I*2);
        if (Roads[I].Traffic.Flags and TRAFFIC_FORWARD)<>0 then RegisterRoad(I*2+1);
      end;
      for I:=0 to High(Roads) do if MotorRoad(Roads[I].Traffic) and
          ((Roads[I].Traffic.Flags and TRAFFIC_ROUNDABOUT)=0) then begin
        if ((Roads[I].Traffic.Flags and TRAFFIC_BACKWARD)<>0) and Approach(I*2) then Inc(Result);
        if ((Roads[I].Traffic.Flags and TRAFFIC_FORWARD)<>0) and Approach(I*2+1) then Inc(Result);
      end;
    finally Incoming.Free end;
  finally Ends.Free end;
end;

end.

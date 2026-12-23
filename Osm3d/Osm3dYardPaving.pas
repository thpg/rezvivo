unit Osm3dYardPaving;
{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dOsmData, Osm3dGeoMath, Osm3dCarveGround,
  Osm3dGeomTerrain, Osm3dGeomRoads, Osm3dGeomBuildings;

{ Inferred hardstanding between opposing garage rows and short paved
  mouths of parking aisles. This produces a surface only. It never adds
  edges to the route graph or creates driveable traffic lanes. }
procedure AppendYardPaving(Data:TOSMDataset;Projection:TLocalProjection;
  Sampler:TTerrainSampler;const Roads:TRoadCenterlineSegArray;
  const Buildings:TBuildingShadowCasters;var Paving,Entries:TLatRingBag);

implementation
uses Math, Osm3dGeomUtils, Osm3dBuildingObstacleIndex, Osm3dGroundComposite,
  Osm3dParking, Osm3dVehicleData, Osm3dGenerationProgress;
type
  TFront=record
    Id:Int64;
    A,B,Across,Outward:TVector3;
    Span:Single;
  end;
  TBlocker=record A,B:TVector3 end;
  TYard=array[0..3] of TVector3;

function Along(const A,B:TVector3):Single;inline;
begin Result:=A.X*B.X+A.Z*B.Z end;

function Side(const A,B:TVector3):Single;inline;
begin Result:=A.X*B.Z-A.Z*B.X end;

function Crosses(const A,B:TVector3;const R:TYard):Boolean;
var I:Integer;S,T,U,V:Single;F:TVector3;
begin
  S:=0;T:=1;
  for I:=0 to 3 do begin
    F:=R[(I+1) and 3]-R[I];
    U:=Side(F,A-R[I]);V:=Side(F,B-R[I]);
    if (U<0) and (V<0) then Exit(False);
    if U<0 then S:=Max(S,U/(U-V))
    else if V<0 then T:=Min(T,U/(U-V));
    if S>T then Exit(False);
  end;
  Result:=True;
end;

function Distance2(const A,B,P:TVector3):Single;inline;
var D,Q:TVector3;
begin
  D:=B-A;Q:=P-A;
  Q:=Q-D*EnsureRange(Along(Q,D)/Max(0.00001,Along(D,D)),0.0,1.0);
  Result:=Along(Q,Q);
end;

function NearRing(const A,B:TVector3;const Ring:TPolygonRing;Margin:Single):Boolean;
var I:Integer;P,Q:TVector3;
begin
  P:=Vector3(Ring[High(Ring)].X,0,Ring[High(Ring)].Z);
  for I:=0 to High(Ring) do begin
    Q:=Vector3(Ring[I].X,0,Ring[I].Z);
    if (Distance2(A,B,P)<Sqr(Margin)) or (Distance2(P,Q,A)<Sqr(Margin)) or
       (Distance2(P,Q,B)<Sqr(Margin)) or
       ((Side(B-A,P-A)*Side(B-A,Q-A)<0) and (Side(Q-P,A-P)*Side(Q-P,B-P)<0)) then Exit(True);
    P:=Q;
  end;
  Result:=False;
end;

procedure AppendYardPaving(Data:TOSMDataset;Projection:TLocalProjection;
  Sampler:TTerrainSampler;const Roads:TRoadCenterlineSegArray;
  const Buildings:TBuildingShadowCasters;var Paving,Entries:TLatRingBag);
var Fronts:array of TFront;Stops:array of TBlocker;
    NF,NS,I,J:Integer;W:TOSMWay;N:TOSMNode;Rel:TOSMRelation;
    Obstacles:TBuildingObstacleIndex;
    Polys:TMultipolygonArray;
    HasAisle:Boolean;
  procedure Limit(const A,B:TVector3);
  begin
    if NS>=Length(Stops) then SetLength(Stops,Max(64,2*NS));
    Stops[NS].A:=A;Stops[NS].B:=B;Inc(NS);
  end;
  procedure NoPaving(Way:TOSMWay);
  var I:Integer;NA,NB:TOSMNode;A,B:TVector3;
  begin
    if Length(Way.NodeRefs)<2 then Exit;
    NA:=Data.FindNode(Way.NodeRefs[0]);
    if NA<>nil then A:=NodePlanePos(Data,NA,Projection);
    for I:=1 to High(Way.NodeRefs) do begin
      NB:=Data.FindNode(Way.NodeRefs[I]);
      if NB<>nil then begin
        B:=NodePlanePos(Data,NB,Projection);
        if NA<>nil then Limit(A,B);
        A:=B;
      end;
      NA:=NB;
    end;
  end;
  function Suitable(var R:TYard):Boolean;
  var I,J,K,Steps:Integer;A,B,Temp,Q:TVector3;H,Last,Side0,H0,H1:Single;
  begin
    Result:=False;
    if Side(R[1]-R[0],R[2]-R[0])<0 then begin Temp:=R[0];R[0]:=R[1];R[1]:=Temp;
      Temp:=R[2];R[2]:=R[3];R[3]:=Temp end;
    for I:=0 to 3 do
      if Side(R[(I+1) and 3]-R[I],R[(I+2) and 3]-R[I])<0.25 then Exit;
    for I:=0 to NS-1 do if Crosses(Stops[I].A,Stops[I].B,R) then Exit;
    { Ground paving must not ramp across a ravine or pass through a
      building. Thresholds touch the footprint, so sample just inside. }
    Side0:=0; Last:=0;
    Steps:=Max(2,Ceil((R[0]-R[1]).Length*0.58));
    for J:=0 to Steps do begin
      A:=R[0]+(R[1]-R[0])*((J+0.12)/(Steps+0.24));
      B:=R[3]+(R[2]-R[3])*((J+0.12)/(Steps+0.24));
      for K:=0 to 4 do begin
        Q:=A+(B-A)*((K+0.07)/4.14);
        if (Obstacles<>nil) and Obstacles.TryQuery(Q.X,Q.Z,H0,H1) then Exit;
        if Sampler=nil then Continue;
        H:=Sampler.SampleAtXZ(Projection,Q.X,Q.Z);
        if IsNan(H) or IsInfinite(H) then Exit;
        if (K>0) and (Abs(H-Last)>(A-B).Length*0.062+0.08) then Exit;
        if K=0 then begin
          if (J>0) and (Abs(H-Side0)>0.42) then Exit;
          Side0:=H;
        end;
        Last:=H;
      end;
    end;
    Result:=True;
  end;
  procedure Append(var Bag:TLatRingBag;const R:TYard);
  var V:array[0..3]of TScatterPoint;I:Integer;
  begin
    for I:=0 to 3 do begin V[I].X:=R[I].X;V[I].Z:=R[I].Z end;
    BagAddRingWorld(Bag,V,True);
  end;
  procedure CollectFronts(Way:TOSMWay);
  var Ring:TPolygonRing;A,B,D,Outward,Mid:TVector3;I,J:Integer;Span,Width:Single;
  begin
    if (Way.Tags.GetLower('building')<>'garages') or
       (Way.Tags.GetLower('location')='underground') or (Way.Tags.Get('min_height')<>'')
       or (Way.Tags.Get('building:part')<>'') then Exit;
    Ring:=RingFromWay(Way,Data,Projection);
    if (Length(Ring)<4) or (Length(Ring)>64) then Exit;
    Mid:=TVector3.Zero;
    for I:=0 to High(Ring) do Mid:=Mid+Vector3(Ring[I].X,0,Ring[I].Z);
    Mid:=Mid/Length(Ring);
    for I:=0 to High(Ring) do begin
      J:=(I+1) mod Length(Ring);
      A:=Vector3(Ring[I].X,0,Ring[I].Z);B:=Vector3(Ring[J].X,0,Ring[J].Z);
      D:=B-A;Span:=D.Length;
      if (Span<14) or (Span>128) then Continue;
      D:=D/Span;Outward:=Vector3(D.Z,0,-D.X);
      Width:=Along(Mid-A,Outward);
      if (Abs(Width)<1.55) or (Abs(Width)>6.7) then Continue;
      if Width>0 then Outward:=-Outward;
      if NF>=Length(Fronts) then SetLength(Fronts,Max(64,2*NF));
      Fronts[NF].Id:=Way.Id;Fronts[NF].A:=A;Fronts[NF].B:=B;
      Fronts[NF].Span:=Span;Fronts[NF].Across:=D;Fronts[NF].Outward:=Outward;
      Inc(NF);
    end;
  end;
  procedure Pair(const A,B:TFront);
  var U,V,L,R,G0,G1,Dot:Single;Q:TYard;
  begin
    if (A.Id>=B.Id) or (Along(A.Outward,B.Outward)>-0.995) then Exit;
    U:=Along(B.A-A.A,A.Across);V:=Along(B.B-A.A,A.Across);
    L:=Max(0.0,Min(U,V));R:=Min(A.Span,Max(U,V));
    if (R-L<0.79*Min(A.Span,B.Span)) or (R-L<12) then Exit;
    Dot:=Along(B.Outward,A.Outward);
    Q[0]:=A.A+A.Across*L;Q[1]:=A.A+A.Across*R;
    G0:=Along(B.A-Q[0],B.Outward)/Dot;G1:=Along(B.A-Q[1],B.Outward)/Dot;
    if (Min(G0,G1)<4.0) or (Max(G0,G1)>10.0) then Exit;
    Q[2]:=Q[1]+A.Outward*G1;Q[3]:=Q[0]+A.Outward*G0;
    if Suitable(Q) then Append(Paving,Q);
  end;
  function PavedPublicParking(Tags:TOSMTags):Boolean;
  var G:string;
  begin
    G:=Tags.GetLower('surface');
    Result:=SurfaceParking(Tags) and (Tags.GetLower('parking')='surface') and
      ((G='') or (G='asphalt') or (G='paved') or (G='concrete')) and
      (Tags.GetLower('access')<>'private') and (Tags.GetLower('barrier')='') and
      ((Tags.GetLower('orientation')='') or (Tags.GetLower('orientation')='perpendicular'));
  end;

  function LaneBlocked(Tags:TOSMTags):Boolean;
    function Closed(const Name:string):Boolean;
    var V:string;
    begin
      V:=Tags.GetLower(Name);
      Result:=(V='no') or (V='private') or (V='agricultural') or
        (V='forestry') or (Tags.Get(Name+':conditional')<>'');
    end;
  begin
    Result:=Closed('motor_vehicle') or Closed('motorcar') or Closed('access') or
      Closed('vehicle') or (Tags.Get('barrier')<>'') or (Tags.Get('tunnel')<>'');
  end;

  procedure Mouth(const Poly:TPolygonMultipolygon);
  var Grid:TParkingLayout;U,V:TVector3;
      K,R,RowCount:Integer;
      P,E,Run,LeftEdge,RightEdge:TVector3;
      Best,Distance,SideStep,MinAlong,MaxAlong,Mid,Score,UA,UB,VA,VB,X:Single;
      Way:TOSMWay;Q,Choice:TYard;
    procedure AtEnd(const Tip,Other:TVector3);
    var Row,I,J:Integer;DU,DV,Len,Ends,FarU:Single;
    begin
      Run:=Tip-Other;Len:=Run.Length;
      if Len<0.45 then Exit;
      Run:=Run/Len;
      DU:=Along(Run,U);DV:=Along(Run,V);
      if Abs(DU)<0.89 then Exit;
      UA:=Along(Tip,U);VA:=Along(Tip,V);
      if (UA<Grid.U0-14) or (UA>Grid.U1+14) or
         (VA<Grid.V0-5) or (VA>Grid.V1+5) then Exit;
      { Opposite an existing aisle only. Crossing a row of bays to reach
        this point would put the mouth behind parked vehicles. }
      for Row:=0 to RowCount-2 do begin
        Mid:=Grid.V0+PARKING_FIRST_ROW+PARKING_ROW_STEP*(Row+0.5);
        MinAlong:=1e20;MaxAlong:=-1e20;
        J:=High(Poly.Outer);
        for I:=0 to High(Poly.Outer) do begin
          UB:=Poly.Outer[I].X*Grid.UX+Poly.Outer[I].Z*Grid.UZ;
          VB:=Poly.Outer[I].X*Grid.VX+Poly.Outer[I].Z*Grid.VZ;
          FarU:=Poly.Outer[J].X*Grid.UX+Poly.Outer[J].Z*Grid.UZ;
          Ends:=Poly.Outer[J].X*Grid.VX+Poly.Outer[J].Z*Grid.VZ;
          if (VB>Mid)<>(Ends>Mid) then begin
            X:=UB+(Mid-VB)*(FarU-UB)/(Ends-VB);
            MinAlong:=Min(MinAlong,X);MaxAlong:=Max(MaxAlong,X);
          end;
          J:=I;
        end;
        if MaxAlong-MinAlong<6.0 then Continue;
        if DU>0 then X:=MinAlong else X:=MaxAlong;
        Distance:=(X-UA)/DU;
        if (Distance<1.8) or (Distance>13.0) then Continue;
        SideStep:=Mid-VA-Distance*DV;
        if Abs(SideStep)>Min(Distance*0.55,5.75) then Continue;
        LeftEdge:=U*(X+Sign(DU)*1.25)+V*(Mid-2.27);
        RightEdge:=LeftEdge+V*4.54;
        if not PointInRingXZ(LeftEdge.X,LeftEdge.Z,Poly.Outer) or
           not PointInRingXZ(RightEdge.X,RightEdge.Z,Poly.Outer) then Continue;
        Score:=Distance+1.35*Abs(SideStep);
        if Score>=Best then Continue;
        Q[0]:=Tip-V*2.69;Q[1]:=LeftEdge;
        Q[2]:=RightEdge;Q[3]:=Tip+V*2.69;
        if Suitable(Q) then begin Best:=Score;Choice:=Q end;
      end;
    end;
  begin
    if (Length(Poly.Inners)>0) or (Length(Poly.Outer)>48) or not ParkingLayout(Poly,Grid) then Exit;
    if (Grid.U1-Grid.U0>155) or (Grid.V1-Grid.V0>135) then Exit;
    RowCount:=Ceil((Grid.V1-Grid.V0-PARKING_FIRST_ROW-2.5)/PARKING_ROW_STEP);
    if RowCount<2 then Exit;
    U:=Vector3(Grid.UX,0,Grid.UZ);V:=Vector3(Grid.VX,0,Grid.VZ);
    Best:=1e20;
    for K:=0 to High(Roads) do with Roads[K] do begin
      if IsBridge or (Width<1.8) then Continue;
      P:=Vector3(X0,0,Z0);E:=Vector3(X1,0,Z1);
      if (Min(Along(P,U),Along(E,U))>Grid.U1+14) or
         (Max(Along(P,U),Along(E,U))<Grid.U0-14) or
         (Min(Along(P,V),Along(E,V))>Grid.V1+14) or
         (Max(Along(P,V),Along(E,V))<Grid.V0-14) then Continue;
      Way:=Data.FindWay(WayId);
      { A destination-only service drive is still a physical connection.
        Through-traffic eligibility has no bearing on the pavement. }
      if not MotorRoad(Traffic) and ((Way=nil) or
        (Way.Tags.GetLower('highway')<>'service') or LaneBlocked(Way.Tags)) then Continue;
      if PointInRingXZ(P.X,P.Z,Poly.Outer) or PointInRingXZ(E.X,E.Z,Poly.Outer) then Exit;
      { A lane that already reaches the edge needs no extra entrance. }
      if NearRing(P,E,Poly.Outer,Width*0.5+0.4) then Exit;
      if (Way=nil) or (Way.Tags.GetLower('service')<>'parking_aisle') or
         LaneBlocked(Way.Tags) then Continue;
      for R:=0 to 1 do begin
        if R=0 then AtEnd(P,E) else AtEnd(E,P);
      end;
    end;
    if Best<1e19 then Append(Entries,Choice);
  end;
begin
  if (Data=nil) or (Projection=nil) then Exit;
  NF:=0;NS:=0;Fronts:=nil;Stops:=nil;Obstacles:=nil;
  HasAisle:=False;
  for W in Data.Ways.Values do begin
    if W.Tags.GetLower('service')='parking_aisle' then HasAisle:=True;
    CollectFronts(W);
  end;
  if (NF<2) and not HasAisle then Exit;
  CheckGenerationCancelled;
  try
    if Length(Buildings)>0 then begin
      Obstacles:=TBuildingObstacleIndex.Create;
      Obstacles.AddFromCasters(Buildings,0);
    end;
    for W in Data.Ways.Values do
      if (W.Tags.Get('barrier')<>'') or (W.Tags.Get('railway')<>'') or
         (W.Tags.Get('waterway')<>'') or (W.Tags.Get('leisure')<>'') or
         (W.Tags.GetLower('natural')='water') or (W.Tags.GetLower('natural')='tree_row') or
         (W.Tags.Get('highway')='footway') or (W.Tags.Get('highway')='cycleway') then NoPaving(W);
    for N in Data.Nodes.Values do
      if (N.Tags.Count>0) and ((N.Tags.Get('barrier')<>'') or
        (N.Tags.Get('natural')='tree') or (N.Tags.Get('highway')='street_lamp')) then
        Limit(NodePlanePos(Data,N,Projection),NodePlanePos(Data,N,Projection));
    for I:=0 to NF-1 do begin
      if I and 63=0 then CheckGenerationCancelled;
      for J:=0 to NF-1 do Pair(Fronts[I],Fronts[J]);
    end;
    if not HasAisle then Exit;
    for W in Data.Ways.Values do
      if W.IsClosed and PavedPublicParking(W.Tags) then Mouth(BuildMultipolygonFromWay(W,Data,Projection));
    for Rel in Data.Relations.Values do
      if PavedPublicParking(Rel.Tags) then begin
        Polys:=BuildMultipolygonsFromRelation(Rel,Data,Projection);
        for J:=0 to High(Polys) do Mouth(Polys[J]);
      end;
  finally Obstacles.Free end;
end;
end.

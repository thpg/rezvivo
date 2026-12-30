unit Osm3dStreetFurniture;
{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dGeomMesh, Osm3dGeomPOI, Osm3dGeomPlates, Osm3dGroundSurfaceQuery,
  Osm3dGeomRoads, Osm3dCarveGround, Osm3dOsmData;

{ Insert as pavement in the same integer carve as the rest of the ground,
  so it follows the graded verge and displaces grass without a decal. }
procedure AppendStopAprons(const Items:TPOIInstanceArray;
  const Roads:TRoadCenterlineSegArray;var Paving:TLatRingBag;Data:TOSMDataset=nil);

{ Apply road grading after the independent POI and sign jobs have finished.
  Geometry stays in the tile's local metric frame throughout. }
procedure GroundStreetFurniture(Surface:TGroundSurfaceQuery;
  var Items:TPOIInstanceArray;Signs:TMesh;var Anchors:TPlateTileAnchorArray;
  const Roads:TRoadCenterlineSegArray=nil);
implementation
uses Math, Osm3dGroundComposite, Osm3dGeoMath, Osm3dVehicleData, Osm3dVergePlacement;

procedure AppendStopAprons(const Items:TPOIInstanceArray;
  const Roads:TRoadCenterlineSegArray;var Paving:TLatRingBag;Data:TOSMDataset);
var I,J:Integer;Origin:TVector3;S,C,DX,DZ,L2,T,X,Z,D,Gap,Back,Front,Best,PathGap:Single;
    Way:TOSMWay;Kind:string;
  Rect:array[0..3]of TScatterPoint;
  procedure Corner(N:Integer;Across,Along:Single);
  begin
    Rect[N].X:=Origin.X+C*Across+S*Along;
    Rect[N].Z:=Origin.Z-S*Across+C*Along;
  end;
begin
  for I:=0 to High(Items) do if Items[I].Kind=pkxBusStop then begin
    Origin:=Items[I].Position;SinCos(Items[I].Rotation,S,C);
    Best:=1E20;Gap:=0;PathGap:=1E20;
    for J:=0 to High(Roads) do with Roads[J] do begin
      if IsBridge or (Width<0.7) then Continue;
      DX:=X1-X0;DZ:=Z1-Z0;L2:=DX*DX+DZ*DZ;
      if L2<0.01 then Continue;
      T:=EnsureRange(((Origin.X-X0)*DX+(Origin.Z-Z0)*DZ)/L2,0,1);
      X:=X0+T*DX-Origin.X;Z:=Z0+T*DZ-Origin.Z;
      D:=X*X+Z*Z;
      if (D>Sqr(7.7+0.5*Width)) or (Sqr(X*C-Z*S)>0.20*D) then Continue;
      if (X*S+Z*C<=0) then begin
        if (Data=nil) or (D>Sqr(4.5+0.5*Width)) or (Width>4) then Continue;
        Way:=Data.FindWay(WayId);
        if Way=nil then Continue;
        Kind:=Way.Tags.GetLower('highway');
        if (Kind='footway') or (Kind='pedestrian') or (Kind='path') then
          PathGap:=Min(PathGap,Sqrt(D)-0.5*Width);
        Continue;
      end;
      if (D>=Best) or (Width<1.6) or not MotorRoad(Traffic) then Continue;
      Best:=D;Gap:=Sqrt(D)-0.5*Width;
    end;
    { The open end faces the road. Leave a passable strip beside the
      windscreen for access from a sidewalk behind the shelter. For a
      stop node originally on a lane, allow for StopBase stepping back. }
    if (Best>1E19) or (Gap< -3) then Continue;
    Back:=-1.24-Max(0.0,1.10-Gap);
    if PathGap<4.5 then Back:=Min(Back,-PathGap-0.18);
    Front:=Max(1.64,Gap+0.24);
    Corner(0,-2.61,Back);Corner(1,2.61,Back);
    Corner(2,2.61,Front);Corner(3,-2.61,Front);
    BagAddRingWorld(Paving,Rect,True);
  end;
end;

{ The mapped point can lie just outside a bridge. The ray from there
  downwards hits the ground several metres below the actual platform.
  Follow the facing direction used to place the stop, and only climb to
  the footway of a matching motor span with a known longitudinal profile. }
function StopLanding(Surface:TGroundSurfaceQuery;const Roads:TRoadCenterlineSegArray;
  const Origin:TVector3;S,C:Single;Post:Boolean):TVector3;
var I,Best:Integer;DX,DZ,L2,X,Z,T,D2,Nearest,Center,Gap,Deck,Setback:Single;
  Hit:TSurfaceHit;P:TVector3;
begin
  Result:=Origin;Best:=-1;Nearest:=Sqr(28);
  for I:=0 to High(Roads) do with Roads[I] do begin
    if (Abs(Origin.X-X0)>28+Abs(X1-X0)) or (Abs(Origin.Z-Z0)>28+Abs(Z1-Z0)) or
       not MotorRoad(Traffic) or (Traffic.Flags and TRAFFIC_TUNNEL<>0) then Continue;
    DX:=X1-X0;DZ:=Z1-Z0;L2:=DX*DX+DZ*DZ;
    if L2<0.01 then Continue;
    T:=EnsureRange(((Origin.X-X0)*DX+(Origin.Z-Z0)*DZ)/L2,0,1);
    X:=X0+T*DX-Origin.X;Z:=Z0+T*DZ-Origin.Z;
    D2:=X*X+Z*Z;
    if (D2>=Nearest) or (X*S+Z*C<=0) or (Sqr(X*C-Z*S)>0.10*D2) or
       (Sqr(DX*S+DZ*C)>0.12*L2) then Continue;
    Nearest:=D2;Best:=I;Center:=X*S+Z*C;
    Deck:=Traffic.Y0+T*(Traffic.Y1-Traffic.Y0)
  end;
  if (Best<0) or not Roads[Best].IsBridge or
     (Roads[Best].Traffic.Flags and TRAFFIC_HEIGHT_VALID=0) then Exit;
  Gap:=Center-0.5*Roads[Best].Width;
  if (Gap>6) or (Gap< -7) then Exit;
  if Post then Setback:=0.59 else Setback:=1.12;
  P:=Origin+Vector3(S,0,C)*(Gap-Setback);
  if Surface.Sample(P.X,P.Z,Hit,False,Deck) and (Abs(Hit.Position.Y-Deck)<0.44) and
     (Hit.MaterialId in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_PAVEMENT,GROUND_MAT_COBBLESTONE]) then
    Result:=Hit.Position
end;

function StopBase(Surface:TGroundSurfaceQuery;const Origin:TVector3;Yaw:Single;out Height:Single;
  const Roads:TRoadCenterlineSegArray;Post:Boolean):TVector3;
var I,J,K,Count,Blocked,Best,SolidCount:Integer;S,C,X,Z,LowY,HighY:Single;
  Candidate,Landing:TVector3;Hit:TSurfaceHit;
begin
  Height:=0;Best:=MaxInt;SinCos(Yaw,S,C);
  Landing:=StopLanding(Surface,Roads,Origin,S,C,Post);
  Result:=Landing;
  if Post then begin
    { A pole has no apron, foundation slab or implicit bench. }
    for I:=0 to 20 do begin
      Candidate:=Landing-Vector3(S,0,C)*(I*0.25);
      if not Surface.Sample(Candidate.X,Candidate.Z,Hit,False,Landing.Y) then Break;
      if Hit.MaterialId=GROUND_MAT_WATER then Break;
      if Hit.MaterialId in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
        GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_RAILWAY] then Continue;
      Exit(Hit.Position)
    end;
    Exit
  end;
  { A mapped point on the road is initially offset using its centreline.
    Check the actual graded lane at the front and back of the slab. Only
    step away when there is an overlap, and never seek across the road. }
  for I:=0 to 10 do begin
    Candidate:=Landing-Vector3(S,0,C)*(I*0.4);
    Count:=0;Blocked:=0;SolidCount:=0;LowY:=1E20;HighY:=-1E20;
    for K:=-1 to 1 do for J:=-1 to 1 do begin
      X:=Candidate.X+C*K*1.54+S*J*0.75;
      Z:=Candidate.Z-S*K*1.54+C*J*0.75;
      if not Surface.Sample(X,Z,Hit,False,Landing.Y) then Continue;
      if Hit.MaterialId in [GROUND_MAT_WATER,GROUND_MAT_ROAD_RAILWAY] then begin
        Blocked:=100;
        Continue;
      end;
      if Hit.MaterialId in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
        GROUND_MAT_ROAD_CYCLEWAY] then Inc(Blocked);
      if Hit.MaterialId in [GROUND_MAT_PAVEMENT,GROUND_MAT_ASPHALT,GROUND_MAT_COBBLESTONE,
        GROUND_MAT_ROAD_FOOTWAY] then Inc(SolidCount);
      Inc(Count);LowY:=Min(LowY,Hit.Position.Y);HighY:=Max(HighY,Hit.Position.Y);
    end;
    if (I=0) and (Count=0) then Exit;
    if (Count<9) and (I>0) then Break;
    if (Blocked<Best) and (Blocked<100) then begin
      Result:=Candidate;
      { Keep the 9 cm step small on the uphill approach. At least 4 cm
        of the 53 cm foundation is buried on the downhill side. }
      Height:=0;
      if (Blocked=0) and (SolidCount=9) and (HighY-LowY<=0.345) then
      begin
        { On a hard apron the supports go straight into the paving.
          The foot of the model is 9 cm below its sitting datum. }
        Result.Y:=(HighY+LowY)*0.5-0.09;
        Height:=2.5;
      end else Result.Y:=Min(HighY-0.045,LowY+0.40);
      Best:=Blocked;
      if Blocked=0 then Exit;
    end;
  end;
end;

procedure GroundStreetFurniture(Surface:TGroundSurfaceQuery;
  var Items:TPOIInstanceArray;Signs:TMesh;var Anchors:TPlateTileAnchorArray;
  const Roads:TRoadCenterlineSegArray=nil);
var I,J:Integer;Hit:TSurfaceHit;P,D:TVector3;StopHeight,Radius:Single;
begin
  if Surface=nil then Exit;
  for I:=0 to High(Items) do with Items[I] do
    case Kind of
      pkxBusStop,pkxStopPost: Position:=StopBase(Surface,Position,Rotation,Height,Roads,Kind=pkxStopPost);
      pkxBench,pkxBin,pkxHydrant,pkxInfoBoard,pkxPole,pkxFountain,pkxMonument,
      pkxLampPark,pkxLampBollard,pkxLampDouble:
        if Surface.Sample(Position.X,Position.Z,Hit,False,Position.Y) then begin
          if Hit.MaterialId<>GROUND_MAT_WATER then begin
            Position.Y:=Hit.Position.Y;
            { Preserve survey points unless the root falls on the carriageway.
              Signals and road lamps have their own link to the traffic graph. }
            if Hit.MaterialId in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE] then begin
              case Kind of
                pkxPole,pkxHydrant:Radius:=0.26;
                pkxInfoBoard,pkxBin:Radius:=0.53;
                pkxBench:Radius:=1.09;
                else Radius:=0;
              end;
              if (Radius>0) and FindVerge(Hit,Surface,vpFixture,Radius,P) then Position:=P;
            end;
          end else begin
            { A mapped object over water can stand on the pedestrian
              deck above it. Keep ordinary land sites under flyovers. }
            if Surface.Sample(Position.X,Position.Z,Hit) and
              (Hit.MaterialId in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY,
                 GROUND_MAT_PAVEMENT,GROUND_MAT_COBBLESTONE]) then
              Position.Y:=Hit.Position.Y
          end
        end;
    end;
  if Signs=nil then Exit;
  for I:=0 to High(Anchors) do with Anchors[I] do if IsStop then begin
    P:=Vector3(AnchorX,StopY,AnchorZ);
    D:=StopBase(Surface,P,StopYaw,StopHeight,Roads,StopPost)-P;
    for J:=VertStart to VertEnd-1 do
      Signs.SetVertexPosition(J,Signs.VertexAt[J].Position+D);
    AnchorX+=D.X;AnchorZ+=D.Z;StopY+=D.Y;
  end;
end;
end.

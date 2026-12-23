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
  var Items:TPOIInstanceArray;Signs:TMesh;var Anchors:TPlateTileAnchorArray);
implementation
uses Math, Osm3dGroundComposite, Osm3dGeoMath, Osm3dVehicleData;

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

function StopBase(Surface:TGroundSurfaceQuery;const Origin:TVector3;Yaw:Single;out Height:Single):TVector3;
var I,J,K,Count,Blocked,Best,SolidCount:Integer;S,C,X,Z,LowY,HighY:Single;
  Candidate:TVector3;Hit:TSurfaceHit;
begin
  Result:=Origin;Height:=0;Best:=MaxInt;SinCos(Yaw,S,C);
  { A mapped point on the road is initially offset using its centreline.
    Check the actual graded lane at the front and back of the slab. Only
    step away when there is an overlap, and never seek across the road. }
  for I:=0 to 10 do begin
    Candidate:=Origin-Vector3(S,0,C)*(I*0.4);
    Count:=0;Blocked:=0;SolidCount:=0;LowY:=1E20;HighY:=-1E20;
    for K:=-1 to 1 do for J:=-1 to 1 do begin
      X:=Candidate.X+C*K*1.54+S*J*0.75;
      Z:=Candidate.Z-S*K*1.54+C*J*0.75;
      if not Surface.Sample(X,Z,Hit,False,Origin.Y) then Continue;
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
  var Items:TPOIInstanceArray;Signs:TMesh;var Anchors:TPlateTileAnchorArray);
var I,J:Integer;Hit:TSurfaceHit;P,D:TVector3;StopHeight:Single;
begin
  if Surface=nil then Exit;
  for I:=0 to High(Items) do with Items[I] do
    case Kind of
      pkxBusStop: Position:=StopBase(Surface,Position,Rotation,Height);
      pkxBench,pkxBin,pkxHydrant,pkxInfoBoard,pkxPole,pkxFountain,pkxMonument,
      pkxLampPark,pkxLampBollard,pkxLampDouble:
        if Surface.Sample(Position.X,Position.Z,Hit,False,Position.Y) and
           (Hit.MaterialId<>GROUND_MAT_WATER) then Position.Y:=Hit.Position.Y;
    end;
  if Signs=nil then Exit;
  for I:=0 to High(Anchors) do with Anchors[I] do if IsStop then begin
    P:=Vector3(AnchorX,StopY,AnchorZ);
    D:=StopBase(Surface,P,StopYaw,StopHeight)-P;
    for J:=VertStart to VertEnd-1 do
      Signs.SetVertexPosition(J,Signs.VertexAt[J].Position+D);
    AnchorX+=D.X;AnchorZ+=D.Z;StopY+=D.Y;
  end;
end;
end.

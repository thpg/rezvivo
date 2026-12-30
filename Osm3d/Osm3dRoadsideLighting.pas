unit Osm3dRoadsideLighting;
{$mode objfpc}{$H+}

{ OSM lit=yes describes an illuminated way even when its individual poles
  have not been mapped. Resolve missing fixtures during generation only.
  They share the mapped lamps' compact placement and batched renderer. }
interface

uses Osm3dOsmData, Osm3dGeoMath, Osm3dGeomVegetation, Osm3dGeomRoads,
  Osm3dVehicleData, Osm3dGroundSurfaceQuery, Osm3dGeomPOI;

procedure AppendLitWayLamps(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery; const Roads:TRoadCenterlineSegArray;
  const Parked:TTileVehicles; const Vegetation:TForestBuildResult;
  var Fixtures:TPOIInstanceArray);

implementation
uses Math, SysUtils, Generics.Collections, CastleVectors, Osm3dGeomUtils,
  Osm3dGroundComposite, Osm3dPlacementMask, Osm3dSidewalkClearance, Osm3dGenerationProgress;

{ An authored row uses the same lamp and light grid as the bridge
  fixture, but its base is sampled on the finished street level. }
function AvenueRow(W:TOSMWay;out Pitch,Height:Double):Boolean;
var Found:Boolean; Interval,Top:Double;
  procedure Row(First,Last:Int64; Step,H:Double);
  begin
    if (W.NodeRefs[0]<>First) or (W.NodeRefs[High(W.NodeRefs)]<>Last) then Exit;
    Found:=True; Interval:=Step; Top:=H
  end;
begin
  Result:=False;
  if (Length(W.NodeRefs)<2) or not W.Tags.HasKeyValue('highway','primary') or
    not W.Tags.HasKeyValue('oneway','yes') then Exit;
  Found:=False; Interval:=0; Top:=0;
  case W.Id of
    {$I landmarks/GardenRingLighting.inc}
  end;
  if not Found then Exit;
  Pitch:=Interval; Height:=Top; Result:=True
end;

function LitWay(Way:TOSMWay; out Footway:Boolean):Boolean;
var Kind,Lit,Layer:string;
begin
  Result:=False;
  if (Way=nil) or (Length(Way.NodeRefs)<2) or Way.IsClosed then Exit;
  Lit:=Way.Tags.GetLower('lit');
  if (Lit<>'yes') and (Lit<>'24/7') then Exit;
  Kind:=Way.Tags.GetLower('highway');
  Footway:=(Kind='footway') or (Kind='cycleway') or (Kind='pedestrian') or (Kind='path');
  if not Footway and (Kind<>'living_street') and (Kind<>'residential') and
     (Kind<>'service') and (Kind<>'primary') and (Kind<>'secondary') and
     (Kind<>'tertiary') and (Kind<>'unclassified') then Exit;
  Layer:=Way.Tags.Get('layer');
  if ((Layer<>'') and (Layer<>'0')) or Way.Tags.HasKey('bridge') or
     Way.Tags.HasKey('tunnel') or Way.Tags.HasKey('ford') or
     Way.Tags.HasKey('covered') or Way.Tags.HasKey('indoor') or
     Way.Tags.HasKey('construction') or Way.Tags.HasKey('junction') or
     Way.Tags.HasKey('cutting') or Way.Tags.HasKey('embankment') or
     Way.Tags.HasKey('service') or Way.Tags.HasKeyValue('area','yes') or
     Way.Tags.HasKeyValue('access','private') or Way.Tags.HasKeyValue('access','no') or
     Way.Tags.HasKeyValue('location','underground') then Exit;
  Result:=True;
end;

procedure AppendLitWayLamps(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery; const Roads:TRoadCenterlineSegArray;
  const Parked:TTileVehicles; const Vegetation:TForestBuildResult;
  var Fixtures:TPOIInstanceArray);
var
  Batch:array[Boolean] of record
    Mask:TPlacementMask;
    Proposed:TPOIInstanceArray;
  end;
  Ids:specialize TList<Int64>;
  Way:TOSMWay;
  Footway:Boolean;
  I,Existing:Integer;

  procedure Propose(X,Z,NX,NZ,H:Double; Seed:Cardinal; Small,AllowShift:Boolean;
    Avenue:Boolean=False; Grade:Single=0; Setback:Double=0);
  var Hit:TSurfaceHit; K:Integer; Strip:Boolean;
  begin
    if not Ground.Sample(X,Z,Hit) or (Hit.Normal.Y<0.86) then Exit;
    { The true edge may be up to MaxSidewalkExtension further out, or the
      walk may keep its original width. Work from finished pavement and
      retain at most one candidate per side, still subject to all masks. }
    Strip:=Avenue and (Setback<=1.1);
    if not Strip and ((Hit.MaterialId=GROUND_MAT_ROAD_FOOTWAY)or
       Ground.NearMaterial(Hit.Position,0.62,GROUND_MAT_ROAD_FOOTWAY))then begin
      if not AllowShift then Exit;
      X:=X+NX*MaxSidewalkExtension;Z:=Z+NZ*MaxSidewalkExtension;
      if not Ground.Sample(X,Z,Hit)or(Hit.Normal.Y<0.86)or
         Ground.NearMaterial(Hit.Position,0.62,GROUND_MAT_ROAD_FOOTWAY)then Exit;
    end;
    if not (Strip and (Hit.MaterialId=GROUND_MAT_ROAD_FOOTWAY)) and
       not (Hit.MaterialId in [GROUND_MAT_TERRAIN, GROUND_MAT_GRASS,
      GROUND_MAT_FOREST_FLOOR, GROUND_MAT_SOIL, GROUND_MAT_MANIC_GRASS,
      GROUND_MAT_GARDEN, GROUND_MAT_GRAVEL, GROUND_MAT_SANDY_SOIL]) then Exit;
    if Avenue then begin
      if Abs(Hit.Position.Y-Grade)>0.60 then Exit;
      { At a flare or a bevel, nominal width and the actual asphalt
        diverge. Test the whole pedestal and a margin on this level. }
      if Ground.NearMaterials(Hit.Position,0.36,[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
        GROUND_MAT_ROAD_CYCLEWAY..GROUND_MAT_ROAD_DIRT]) then Exit;
    end;
    with Batch[Avenue] do begin
      K:=Mask.ProposalCount;
      Mask.AddSite(X,Z,Seed,Small);
      if K=Length(Proposed) then SetLength(Proposed,Max(64,2*K));
      with Proposed[K] do begin
        if Avenue then Kind:=pkxLampBridge
        else if Small then Kind:=pkxLampPark else Kind:=pkxLampRoad;
        Position:=Hit.Position;
        Rotation:=ArcTan2(-NX,-NZ);
        Height:=H;
      end;
    end;
  end;

  procedure AlongWay(W:TOSMWay; Small:Boolean);
  var
    Points:array of TVector3;
    Node:TOSMNode;
    A,B:TVector3;
    Step,First,Last,K,J,Count,Station,Side:Integer;
    Total,Spacing,Start,Len,Distance,Width,Offset,HalfW,Height,
    NX,NZ,X,Z,F:Double;
    Row,Key:Cardinal;
    AllowShift,Arterial,Avenue:Boolean;
    Kind:string;
    { Use the interpolated kerb on a taper. Search only along the outer
      side of this one-way street. A trial in a neighbouring cutting,
      at a junction or beyond the highest part of a ramp is invalid. }
    procedure OuterAt(Along:Double);
    var SX,SZ,U,Radius:Double; Surface:TSurfaceHit;
      procedure TryOffset(D:Double);
      begin
        Propose(SX+NX*(Radius+D),SZ+NZ*(Radius+D),NX,NZ,Height,Key,False,False,
          True,Surface.Position.Y,D)
      end;
    begin
      if (Distance+Along<7.0) or (Distance+Along>Total-7.0) or
        (Distance+Along<Start) or (Distance+Along>Start+Len) then Exit;
      U:=(Distance+Along-Start)/Len;
      SX:=A.X+(B.X-A.X)*U; SZ:=A.Z+(B.Z-A.Z)*U;
      if not Ground.Sample(SX,SZ,Surface) then Exit;
      Radius:=0.5*((1-U)*WayNodeWidth(W,J,Width)+U*WayNodeWidth(W,K,Width));
      if (Radius<3.0) or (Radius>16.5) then Exit;
      TryOffset(1.05);TryOffset(0.76);TryOffset(1.78);TryOffset(2.45)
    end;
    procedure PairAt(Along,Off:Double);
    var SX,SZ:Double;
    begin
      if (Distance+Along<6.0) or (Distance+Along>Total-6.0) or
        (Distance+Along<Start) or (Distance+Along>Start+Len) then Exit;
      SX:=X+(B.X-A.X)*Along/Len; SZ:=Z+(B.Z-A.Z)*Along/Len;
      Propose(SX+NX*Off,SZ+NZ*Off,NX,NZ,Height,Key,Small,AllowShift);
      Propose(SX-NX*Off,SZ-NZ*Off,-NX,-NZ,Height,Key,Small,AllowShift)
    end;
  begin
    Kind:=W.Tags.GetLower('highway');
    Arterial:=not W.HasPhotoProfile and ((Kind='primary') or
      (Kind='secondary') or (Kind='tertiary') or (Kind='unclassified'));
    Last:=High(W.NodeRefs);
    SetLength(Points,Last+1);
    for K:=0 to Last do begin
      Node:=Dataset.FindNode(W.NodeRefs[K]);
      if Node=nil then Exit;
      Points[K]:=NodePlanePos(Dataset,Node,Proj);
    end;
    { Keep station order and side independent of the direction of the way.
      Work in arc length across short segments and leave both ends clear. }
    Step:=1; First:=0;
    if W.NodeRefs[0]>W.NodeRefs[Last] then begin
      Step:=-1; First:=Last; Last:=0;
    end;
    Total:=0;
    K:=First;
    while K<>Last do begin
      A:=Points[K]; Inc(K,Step); B:=Points[K];
      Total:=Total+Hypot(B.X-A.X,B.Z-A.Z);
    end;
    if (Total<17) or (Total>50000) then Exit;
    Width:=TRoadBuilder.ClassWidth(W.Tags);
    Row:=PlacementKey(W.Id);
    Avenue:=not Small and AvenueRow(W,Spacing,Height);
    if Small then begin
      Spacing:=21+6*PlacementJitter(Row,1);
      Height:=3.85+0.65*PlacementJitter(Row,2);
    end else if not Avenue then begin
      Spacing:=29+7*PlacementJitter(Row,1);
      Height:=7.2+1.25*PlacementJitter(Row,2);
    end;
    { +X points west. Canonical node ordering may reverse the axis. }
    if Avenue then Side:=Step
    else if (Row and 1)<>0 then Side:=-1 else Side:=1;
    Count:=Max(1,Round(Total/Spacing));
    Spacing:=Total/Count;
    Start:=0;
    Station:=0;
    K:=First;
    while K<>Last do begin
      J:=K; Inc(K,Step);
      A:=Points[J]; B:=Points[K];
      Len:=Hypot(B.X-A.X,B.Z-A.Z);
      if Len<0.001 then Continue;
      HalfW:=0.5*Max(WayNodeWidth(W,J,Width),WayNodeWidth(W,K,Width));
      Offset:=HalfW+1.15+0.37*PlacementJitter(Row,3);
      NX:=(A.Z-B.Z)*Side/Len;
      NZ:=(B.X-A.X)*Side/Len;
      while Station<Count do begin
        Distance:=(Station+0.5)*Spacing;
        if Distance>Start+Len then Break;
        Inc(Station);
        if Avenue then begin
          Key:=PlacementMix(Row xor PlacementMix(Station));
          OuterAt(0); OuterAt(-3.2); OuterAt(3.2); OuterAt(-6); OuterAt(6);
          Continue
        end;
        if (HalfW<0.4) or (Offset>10) or (Small and (Offset>6.25)) then Continue;
        F:=(Distance-Start)/Len;
        X:=A.X+(B.X-A.X)*F; Z:=A.Z+(B.Z-A.Z)*F;
        Key:=PlacementMix(Row xor PlacementMix(Station));
        { Equal priority. Opposite sites are closer than the minimum spacing.
          The first one wins unless blocked by terrain or mapped objects. }
        AllowShift:=(Offset+MaxSidewalkExtension<=10)and
          (not Small or (GroundSidewalk(W.Tags)and not W.HasPhotoProfile and
          (Offset+MaxSidewalkExtension<=6.25)));
        PairAt(0,Offset);
        if Arterial then
        begin
          { Look for a free verge between mapped tree trunks and accesses,
            along this segment only. Keep the same clearance exclusions. }
          PairAt(0,HalfW+0.78);
          PairAt(4.6,HalfW+0.90);
          PairAt(-4.6,HalfW+0.90);
          PairAt(7.5,Offset);
          PairAt(-7.5,Offset)
        end;
      end;
      Start:=Start+Len;
    end;
  end;

  { Keep the existing spacing of ordinary lights. Only roads with an
    authored row get the additional sidewalk mask. An existing low park
    lantern cannot illuminate the carriageway across a planting strip. }
  procedure AppendSites(Avenue:Boolean);
  var I,N:Integer; R:Double;
  begin
    with Batch[Avenue] do begin
      if Mask.ProposalCount=0 then Exit;
      Mask.MaskMap(Dataset,Proj);
      for I:=0 to High(Roads) do with Roads[I] do begin
        R:=0.5*Width+0.62;
        if Avenue then R:=TPlacementMask.AvenueClearance(Dataset.FindWay(WayId),Width);
        Mask.ExcludeSegment(X0,Z0,X1,Z1,R,R);
      end;
      for I:=0 to High(Fixtures) do with Fixtures[I] do
        if Avenue and (Kind in [pkxLampPark,pkxLampBollard]) then Mask.ExcludePoint(Position.X,Position.Z,10,10)
        else if (not Avenue) and (I>=Existing) then Mask.ExcludePoint(Position.X,Position.Z,21,10)
        else if TPOIBuilderExt.IsLamp(Kind) then Mask.ExcludePoint(Position.X,Position.Z,32,25)
        else Mask.ExcludePoint(Position.X,Position.Z,4,3.5);
      for I:=0 to High(Parked) do with Parked[I].Position do Mask.ExcludePoint(X,Z,3.1,3.1);
      for I:=0 to High(Vegetation.Trees) do with Vegetation.Trees[I] do Mask.ExcludePoint(X,Z,2.8,2.5);
      for I:=0 to High(Vegetation.Shrubs) do with Vegetation.Shrubs[I] do Mask.ExcludePoint(X,Z,1.25,1.1);
      Mask.ChooseLightSites;
      N:=Length(Fixtures);
      for I:=0 to Mask.ProposalCount-1 do
        if Mask.AcceptedSite(I) then begin
          if N=Length(Fixtures) then SetLength(Fixtures,Max(64,N*2));
          Fixtures[N]:=Proposed[I];
          Inc(N);
        end;
      SetLength(Fixtures,N);
    end;
  end;

begin
  if (Dataset=nil) or (Proj=nil) or (Ground=nil) then Exit;
  Batch[False].Mask:=TPlacementMask.Create(ppLighting);
  Batch[True].Mask:=TPlacementMask.Create(ppAvenue);
  Ids:=specialize TList<Int64>.Create;
  try
    for Way in Dataset.Ways.Values do
      if LitWay(Way,Footway) then Ids.Add(Way.Id);
    Ids.Sort;
    for I:=0 to Ids.Count-1 do begin
      if (I and 127)=0 then CheckGenerationCancelled;
      Way:=Dataset.FindWay(Ids[I]);
      if LitWay(Way,Footway) then AlongWay(Way,Footway);
    end;
    { Preserve mapped positions, then reserve the lit carriageway before
      placing inferred lamps on adjacent walks. }
    Existing:=Length(Fixtures);
    AppendSites(True);
    AppendSites(False);
  finally
    Ids.Free;
    Batch[True].Mask.Free;
    Batch[False].Mask.Free;
  end;
end;
end.

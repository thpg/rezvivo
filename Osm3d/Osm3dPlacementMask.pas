unit Osm3dPlacementMask;
{$mode objfpc}{$H+}

{ Shared sparse index for optional scenery during offline or streamed tile
  generation. Only proposed sites occupy cells. Area holes, exclusions and
  local priority are evaluated before any object is appended to the tile. }
interface

uses Math, SysUtils, Generics.Collections, Osm3dOsmData, Osm3dGeoMath;

type
  TPlacementPurpose = (ppGarden, ppLighting, ppUnderstory, ppRoadsideTree, ppAvenue);
  TPlacementMask = class
  private type
    TSite = record
      X,Z:Single;
      Seed:Cardinal;
      Small:Boolean;
    end;
    TProposal = record
      Site: TSite;
      Next: Integer;
      Allowed,Blocked: Boolean;
      OutX,OutZ: Single;
      NearHome,GardenHole:Boolean;
      AlternateOf:Integer;
    end;
    TCells = specialize TDictionary<Int64,Integer>;
    TArea = (arIgnore, arGarden, arSolid, arBuilding, arHome);
  private
    FItems: array of TProposal;
    FCount,FMinX,FMinZ,FMaxX,FMaxZ: Integer;
    FCells: TCells;
    FPurpose:TPlacementPurpose;
    function FirstInCell(X,Z:Integer): Integer; inline;
    function HasPriority(I:Integer): Boolean;
    procedure MaskSegment(AX,AZ,BX,BZ,LargeDistance,SmallDistance:Double;Home:Boolean);
    procedure MaskPolygon(const MP:TPolygonMultipolygon; Kind:TArea);
    class function AreaKind(Tags:TOSMTags;Purpose:TPlacementPurpose): TArea;static;
  protected
    function IsInferred(I:Integer):Boolean;inline;
    class function HomeBuilding(Tags:TOSMTags):Boolean;static;
    procedure ConfirmNeighbourhood(I:Integer);
  public
    { Permit a pole on a broad sidewalk only in the furniture strip.
      Preserve its centreline, the full width of crossings and cycleways. }
    class function AvenueClearance(Way:TOSMWay;Width:Double):Double;static;
    constructor Create(Purpose:TPlacementPurpose);
    destructor Destroy; override;
    procedure AddSite(X,Z:Double; Seed:Cardinal; Small:Boolean;
      OutX:Single=0;OutZ:Single=0;AlternateOf:Integer=-1);
    procedure MaskMap(Dataset:TOSMDataset; Projection:TLocalProjection);
    procedure ExcludeSegment(AX,AZ,BX,BZ,LargeDistance,SmallDistance:Double);
    procedure ExcludePoint(X,Z,LargeDistance,SmallDistance:Double); inline;
    procedure ChooseLightSites;
    function AcceptedSite(I:Integer):Boolean;
    property ProposalCount:Integer read FCount;
  end;

function PlacementMix(X:Cardinal):Cardinal; inline;
function PlacementKey(Id:Int64):Cardinal; inline;
function PlacementJitter(Seed,Channel:Cardinal):Double; inline;

implementation
uses CastleVectors, Osm3dGeomUtils, Osm3dGeomRoads;

const CellM=24.0;
      FrontageRadius=15.0;

constructor TPlacementMask.Create(Purpose:TPlacementPurpose);
begin
  inherited Create;
  FPurpose:=Purpose;
  FMinX:=High(Integer); FMinZ:=High(Integer);
  FMaxX:=Low(Integer); FMaxZ:=Low(Integer);
  FCells:=TCells.Create;
end;

destructor TPlacementMask.Destroy;
begin
  FCells.Free;
  inherited;
end;

function CellKey(X,Z:Integer):Int64; inline;
begin
  Result:=Int64(X)*4294967296+Z
end;

function PlacementMix(X:Cardinal):Cardinal; inline;
begin
  X:=Cardinal(QWord(X xor (X shr 16))*$7FEB352D);
  X:=Cardinal(QWord(X xor (X shr 15))*$846CA68B);
  Result:=X xor (X shr 16)
end;

function PlacementKey(Id:Int64):Cardinal; inline;
begin
  Result:=PlacementMix(Cardinal(Id) xor Cardinal(Id shr 32))
end;

function PlacementJitter(Seed,Channel:Cardinal):Double; inline;
begin
  Result:=PlacementMix(Seed xor Channel)/4294967296.0
end;

function TPlacementMask.FirstInCell(X,Z:Integer):Integer;
begin
  if not FCells.TryGetValue(CellKey(X,Z),Result) then Result:=-1
end;

procedure TPlacementMask.AddSite(X,Z:Double; Seed:Cardinal; Small:Boolean;
  OutX,OutZ:Single;AlternateOf:Integer);
var U,V:Integer;
begin
  U:=Floor(X/CellM);
  V:=Floor(Z/CellM);
  FMinX:=Min(FMinX,U);
  FMaxX:=Max(FMaxX,U);
  FMinZ:=Min(FMinZ,V);
  FMaxZ:=Max(FMaxZ,V);
  if FCount=Length(FItems) then SetLength(FItems,Max(64,FCount*2));
  FItems[FCount].AlternateOf:=AlternateOf;
  FItems[FCount].OutX:=OutX;FItems[FCount].OutZ:=OutZ;
  with FItems[FCount] do begin
    Site.X:=X;
    Site.Z:=Z;
    Site.Seed:=Seed;
    Site.Small:=Small;
    Next:=FirstInCell(U,V);
    Allowed:=FPurpose<>ppGarden;
    Blocked:=False;
  end;
  FCells.AddOrSetValue(CellKey(U,V),FCount);
  Inc(FCount);
end;

procedure TPlacementMask.ExcludePoint(X,Z,LargeDistance,SmallDistance:Double);
begin
  ExcludeSegment(X,Z,X,Z,LargeDistance,SmallDistance)
end;

procedure TPlacementMask.ExcludeSegment(AX,AZ,BX,BZ,LargeDistance,SmallDistance:Double);
begin
  MaskSegment(AX,AZ,BX,BZ,LargeDistance,SmallDistance,False);
end;

procedure TPlacementMask.MaskSegment(AX,AZ,BX,BZ,LargeDistance,SmallDistance:Double;Home:Boolean);
var Dist2,Outward:Double; I,X,Z,X0,X1,Z0,Z1:Integer; R,DX,DZ,Inv,Along,EX,EZ:Double; Linear:Boolean;
begin
  if FCount=0 then Exit;
  R:=Max(LargeDistance,SmallDistance);
  if Home then R:=Max(R,FrontageRadius);
  X0:=Max(FMinX,Floor((Min(AX,BX)-R)/CellM));
  X1:=Min(FMaxX,Floor((Max(AX,BX)+R)/CellM));
  if X0>X1 then Exit;
  Z0:=Max(FMinZ,Floor((Min(AZ,BZ)-R)/CellM));
  Z1:=Min(FMaxZ,Floor((Max(AZ,BZ)+R)/CellM));
  if Z0>Z1 then Exit;
  Linear:=(Int64(X1-X0+1)*(Z1-Z0+1)>FCount);
  if Linear then begin X1:=X0; Z1:=Z0 end;
  DX:=BX-AX; DZ:=BZ-AZ;
  Inv:=1.0/Max(1.e-12,Sqr(DX)+Sqr(DZ));
  for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
    if Linear then I:=FCount-1 else I:=FirstInCell(X,Z);
    while I>=0 do with FItems[I] do begin
      if not Blocked then begin
        EX:=Site.X-AX;
        EZ:=Site.Z-AZ;
        Along:=EnsureRange((EX*DX+EZ*DZ)*Inv,0.0,1.0);
        if Site.Small then R:=SmallDistance else R:=LargeDistance;
        EX:=DX*Along-EX;EZ:=DZ*Along-EZ;
        Dist2:=Sqr(EX)+Sqr(EZ);
        Blocked:=Dist2<=Sqr(R);
        if Home and not Blocked and not Allowed and (Dist2<=Sqr(FrontageRadius)) then begin
          { An eligible street supplies a unit normal pointing away from
            its centre. Only the facade beyond the verge can qualify it. }
          Outward:=EX*OutX+EZ*OutZ;
          if (Outward>0)and(Sqr(Outward)>=0.49*Dist2) then NearHome:=True;
        end;
      end;
      if Linear then Dec(I) else I:=Next;
    end;
  end;
end;


class function TPlacementMask.AreaKind(Tags:TOSMTags;Purpose:TPlacementPurpose):TArea;
var Landuse,Surface,Building:string;
begin
  if (Tags.HasKey('building') and not Tags.HasKeyValue('building','no')) or
     Tags.HasKey('building:part') then begin
    if Tags.HasKey('amenity')or Tags.HasKey('shop')or Tags.HasKey('office')or
       Tags.HasKey('tourism')or Tags.HasKey('industrial')or Tags.HasKey('craft')or
       Tags.HasKey('construction')or Tags.HasKey('building:part')or
       Tags.HasKey('abandoned')or Tags.HasKey('ruins') then Exit(arBuilding);
    Building:=Tags.GetLower('building');
    if (Building='house')or (Building='apartments')or (Building='residential')or
       (Building='dormitory')or (Building='terrace')or (Building='detached')or
       (Building='semidetached_house')or
       ((Building='yes')and(Tags.Get('addr:housenumber')<>'')) then Exit(arHome);
    Exit(arBuilding);
  end;
  { These sites are mapped trees already tested on the final road mesh.
    Keep the exclusions for buildings and obstacles. A cadastral polygon
    around the whole block must not remove an existing street alley. }
  if Purpose=ppRoadsideTree then begin
    if Tags.HasKey('water') or Tags.HasKey('waterway') or Tags.HasKey('playground') or
       Tags.HasKey('parking') or Tags.HasKey('sport') then Exit(arSolid);
    Exit(arIgnore)
  end;
  { A residential polygon never overrides a more specific use. }
  if Tags.HasKey('amenity') or Tags.HasKey('sport') or
     Tags.HasKey('waterway') or Tags.HasKey('water') or
     Tags.HasKey('aeroway') or Tags.HasKey('railway') or Tags.HasKey('area:highway') or
     Tags.HasKey('parking') or Tags.HasKey('power') or Tags.HasKey('man_made') or
     Tags.HasKey('construction') or Tags.HasKey('indoor') or Tags.HasKey('playground') or
     Tags.HasKey('rezvivo:vegetation_layout') or Tags.HasKey('rezvivo:photo_replace_scatter') then
    Exit(arSolid);
  { A land-use boundary may run along the kerb or enclose the entire
    public pavement. Individual structures, car parks and planted beds
    still have their own masks and the surface is checked separately. }
  if (Purpose=ppAvenue) and not Tags.HasKey('natural') and
     (Tags.HasKeyValue('leisure','park') or
      (not Tags.HasKey('leisure') and (Tags.HasKeyValue('landuse','commercial') or
       Tags.HasKeyValue('landuse','retail')))) then Exit(arIgnore);
  Surface:=Tags.GetLower('surface');
  if (Surface<>'') and (Surface<>'grass') and (Surface<>'earth') and (Surface<>'ground') then
    Exit(arSolid);
  Landuse:=Tags.GetLower('landuse');
  if Purpose=ppUnderstory then begin
    { Only a cluster on verified turf or a forest edge can start a proposal.
      Protect fields with a dedicated use, including enclosed roundabouts. }
    if Tags.HasKey('highway') or
       (Tags.HasKey('leisure') and not (Tags.HasKeyValue('leisure','park') or
          Tags.HasKeyValue('leisure','nature_reserve'))) or
       (Tags.HasKey('natural') and not (Tags.HasKeyValue('natural','wood') or
          Tags.HasKeyValue('natural','grassland'))) or
       ((Landuse<>'') and (Landuse<>'forest') and (Landuse<>'meadow') and (Landuse<>'grass'))
      then Exit(arSolid);
    Exit(arIgnore)
  end;
  if Tags.HasKey('natural') or Tags.HasKey('leisure') then Exit(arSolid);
  if (Landuse='residential') or (Landuse='grass') or (Landuse='village_green') then
    Exit(arGarden);
  if (Landuse<>'') or Tags.HasKey('highway') then Exit(arSolid);
  Result:=arIgnore;
end;

procedure TPlacementMask.MaskPolygon(const MP:TPolygonMultipolygon; Kind:TArea);
var MinX,MaxX,MinZ,MaxZ,Margin:Single;
    I,J,X,Z,X0,X1,Z0,Z1:Integer;
    Inside,Linear:Boolean;
  procedure Edges(const Ring:TPolygonRing; RT,RS:Double);
  var A,B:Integer;
  begin
    B:=High(Ring);
    for A:=0 to High(Ring) do begin
      MaskSegment(Ring[A].X,Ring[A].Z,Ring[B].X,Ring[B].Z,RT,RS,
        (Kind=arHome)and(FPurpose=ppGarden));
      B:=A;
    end;
  end;
begin
  if (Kind=arIgnore) or (Length(MP.Outer)<3) then Exit;
  MultipolygonBBox(MP,MinX,MaxX,MinZ,MaxZ);
  if (Kind=arHome)and(FPurpose=ppGarden)then Margin:=FrontageRadius else Margin:=5;
  X0:=Max(FMinX,Floor((MinX-Margin)/CellM)); X1:=Min(FMaxX,Floor((MaxX+Margin)/CellM));
  Z0:=Max(FMinZ,Floor((MinZ-Margin)/CellM)); Z1:=Min(FMaxZ,Floor((MaxZ+Margin)/CellM));
  if (X0>X1) or (Z0>Z1) then Exit;
  { Large outlines can surround a handful of proposals. Iterating all
    empty cells would make cost depend on the size of the source extract. }
  Linear:=(Int64(X1-X0+1)*(Z1-Z0+1)>FCount);
  if Linear then begin X1:=X0; Z1:=Z0 end;
  for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
    if Linear then I:=FCount-1 else I:=FirstInCell(X,Z);
    while I>=0 do with FItems[I] do begin
      if not Blocked and ((Kind<>arGarden) or not Allowed) and
         (Site.X>=MinX) and (Site.X<=MaxX) and (Site.Z>=MinZ) and (Site.Z<=MaxZ) then begin
        Inside:=PointInRingXZ(Site.X,Site.Z,MP.Outer);
        if Inside then for J:=0 to High(MP.Inners) do
          if PointInRingXZ(Site.X,Site.Z,MP.Inners[J]) then begin
            if Kind=arGarden then GardenHole:=True;
            Inside:=False; Break
          end;
        if Inside then
          if Kind=arGarden then Allowed:=True else Blocked:=True;
      end;
      if Linear then Dec(I) else I:=Next;
    end;
  end;
  case Kind of
    arBuilding,arHome: begin
      if FPurpose in [ppLighting,ppRoadsideTree,ppAvenue] then begin
        Edges(MP.Outer,2.1,1.5);
        for J:=0 to High(MP.Inners) do Edges(MP.Inners[J],2.1,1.5);
        Exit;
      end;
      Edges(MP.Outer,5.0,2.7);
      for J:=0 to High(MP.Inners) do Edges(MP.Inners[J],5.0,2.7);
    end;
    arSolid: begin
      Edges(MP.Outer,2.7,1.3);
      for J:=0 to High(MP.Inners) do Edges(MP.Inners[J],2.7,1.3);
    end;
  end;
end;

class function TPlacementMask.AvenueClearance(Way:TOSMWay;Width:Double):Double;
begin
  Result:=0.5*Width+0.62;
  if (Way<>nil) and (Width>=2.0) and GroundSidewalk(Way.Tags) then
    Result:=Max(1.20,0.5*Width-0.60)
end;

procedure TPlacementMask.MaskMap(Dataset:TOSMDataset; Projection:TLocalProjection);
var Way:TOSMWay; Rel:TOSMRelation; Node,A,B:TOSMNode; Kind:TArea;
    MP:TPolygonMultipolygon; Parts:TMultipolygonArray; U,V:TVector3;
    K:Integer; RT,RS,Width,Clearance:Double;
begin
  if (FCount=0) or (Dataset=nil) or (Projection=nil) then Exit;
  for Rel in Dataset.Relations.Values do begin
    if (Rel=nil) or not Rel.Tags.HasKeyValue('type','multipolygon') then Continue;
    Kind:=AreaKind(Rel.Tags,FPurpose);
    if Kind=arIgnore then Continue;
    Parts:=BuildMultipolygonsFromRelation(Rel,Dataset,Projection);
    for K:=0 to High(Parts) do MaskPolygon(Parts[K],Kind);
  end;
  for Way in Dataset.Ways.Values do begin
    if (Way=nil) or (Way.Tags.Count=0) then Continue;
    if Way.IsClosed then begin
      Kind:=AreaKind(Way.Tags,FPurpose);
      if Kind<>arIgnore then begin
        MP:=BuildMultipolygonFromWay(Way,Dataset,Projection);
        MaskPolygon(MP,Kind);
      end;
    end;
    { Road widths, including shoulders and tapers, arrive separately from
      the road generator. Also protect paths omitted by its classification. }
    if FPurpose=ppRoadsideTree then begin
      if Way.Tags.HasKey('highway') or Way.Tags.HasKeyValue('natural','tree_row') then Continue;
    end;
    Width:=0; Clearance:=0.62;
    if Way.Tags.HasKey('railway') or Way.Tags.HasKey('waterway') or
       Way.Tags.HasKey('power') then begin RT:=6.0; RS:=4.0 end
    { A mapped kerb is a narrow raised edge, not a retaining wall. }
    else if (FPurpose=ppAvenue) and Way.Tags.HasKeyValue('barrier','kerb') and
            not Way.Tags.HasKey('highway') then begin RT:=0.50; RS:=0.50 end
    else if Way.Tags.HasKey('barrier') or Way.Tags.HasKeyValue('natural','tree_row') then
      begin RT:=2.8; RS:=1.5 end
    else if Way.Tags.HasKey('highway') then begin
      RT:=3.4; RS:=2.4;
      if FPurpose in [ppLighting,ppUnderstory,ppAvenue] then Width:=Max(1.0,TRoadBuilder.ClassWidth(Way.Tags));
      if FPurpose=ppUnderstory then begin
        Clearance:=2.8;
        if Way.Tags.HasKey('junction') or (Pos('_link',Way.Tags.Get('highway'))>0)
          or Way.Tags.HasKey('bridge') or Way.Tags.HasKey('tunnel') then Clearance:=8.0;
      end;
    end
    else Continue;
    for K:=1 to High(Way.NodeRefs) do begin
      A:=Dataset.FindNode(Way.NodeRefs[K-1]); B:=Dataset.FindNode(Way.NodeRefs[K]);
      if (A=nil) or (B=nil) then Continue;
      if Width>0 then begin
        RT:=Max(WayNodeWidth(Way,K-1,Width),WayNodeWidth(Way,K,Width));
        if FPurpose=ppAvenue then RT:=AvenueClearance(Way,RT)
        else RT:=0.5*RT+Clearance;
        RS:=RT;
      end;
      U:=NodePlanePos(Dataset,A,Projection); V:=NodePlanePos(Dataset,B,Projection);
      ExcludeSegment(U.X,U.Z,V.X,V.Z,RT,RS);
    end;
  end;
  for Node in Dataset.Nodes.Values do begin
    if (Node=nil) or (Node.Tags.Count=0) then Continue;
    if (FPurpose=ppRoadsideTree) and Node.Tags.HasKeyValue('natural','tree') then Continue;
    if Node.Tags.HasKey('entrance') or Node.Tags.HasKey('door') or
       Node.Tags.HasKeyValue('highway','crossing') or Node.Tags.HasKey('public_transport') then
      begin RT:=7.5; RS:=5.8 end
    else if Node.Tags.HasKey('natural') or Node.Tags.HasKey('highway') or
            Node.Tags.HasKey('amenity') or Node.Tags.HasKey('barrier') or
            Node.Tags.HasKey('man_made') or Node.Tags.HasKey('power') or
            Node.Tags.HasKey('playground') or Node.Tags.HasKey('emergency') then
      begin RT:=4.5; RS:=2.2 end
    else Continue;
    U:=NodePlanePos(Dataset,Node,Projection);
    ExcludePoint(U.X,U.Z,RT,RS);
  end;
  if FPurpose=ppGarden then
    for K:=0 to FCount-1 do with FItems[K]do begin
      if AlternateOf>=0 then begin
        { A narrower verge is a second choice for a rejected planting,
          never another tree in a mapped garden or an extra row. }
        Allowed:=not Allowed and NearHome and not GardenHole and
          (AlternateOf<K) and FItems[AlternateOf].Blocked;
      end else if Allowed then NearHome:=False
      else if NearHome and not GardenHole then Allowed:=True;
    end;
end;

function TPlacementMask.HasPriority(I:Integer):Boolean;
var J,X,Z,U,V:Integer; P,Q:TSite; R:Single;
begin
  { Local winners only. A greedy walk could propagate a changed choice
    across an arbitrary number of adjacent tiles. }
  P:=FItems[I].Site;
  U:=Floor(P.X/CellM);
  V:=Floor(P.Z/CellM);
  for Z:=V-1 to V+1 do for X:=U-1 to U+1 do begin
    J:=FirstInCell(X,Z);
    while J>=0 do with FItems[J] do begin
      if (I<>J) and Allowed and not Blocked then begin
        Q:=Site;
        { The largest radius fits inside one cell. }
        if FPurpose in [ppLighting,ppAvenue] then begin
          if P.Small and Q.Small then R:=13.0 else R:=21.0;
        end else if FPurpose=ppUnderstory then R:=1.04
        else if P.Small<>Q.Small then R:=3.2
        else if P.Small then R:=1.65 else R:=7.2;
        if Sqr(P.X-Q.X)+Sqr(P.Z-Q.Z)<Sqr(R) then begin
          { Mapped gardens have priority over inferred roadside plants. }
          if FItems[I].NearHome<>NearHome then begin
            if FItems[I].NearHome then Exit(False);
          end else if P.Small<>Q.Small then begin
            if P.Small then Exit(False);
          end else if (Q.Seed<P.Seed) or ((Q.Seed=P.Seed) and (J<I)) then Exit(False);
        end;
      end;
      J:=Next;
    end;
  end;
  Result:=True;
end;

class function TPlacementMask.HomeBuilding(Tags:TOSMTags):Boolean;
begin Result:=AreaKind(Tags,ppGarden)=arHome end;

procedure TPlacementMask.ConfirmNeighbourhood(I:Integer);
begin
  { Still subject to positive exclusions, holes and priority arbitration. }
  FItems[I].NearHome:=True;
end;

function TPlacementMask.IsInferred(I:Integer):Boolean;
begin
  Result:=FItems[I].NearHome;
end;

{ Consecutive candidates of a lighting station use one seed. Resolve the
  first physically clear position before spatial competition. A rejected
  alternate must not suppress a pole belonging to its neighbour. }
procedure TPlacementMask.ChooseLightSites;
var I:Integer; Found:Boolean;
begin
  if not (FPurpose in [ppLighting,ppAvenue]) then Exit;
  Found:=False;
  for I:=0 to FCount-1 do
  begin
    if (I=0) or (FItems[I-1].Site.Seed<>FItems[I].Site.Seed) then Found:=False;
    if Found then FItems[I].Allowed:=False
    else Found:=FItems[I].Allowed and not FItems[I].Blocked
  end
end;

function TPlacementMask.AcceptedSite(I:Integer):Boolean;
begin
  Result:=(I>=0) and (I<FCount) and FItems[I].Allowed and
    not FItems[I].Blocked and HasPriority(I);
end;

end.

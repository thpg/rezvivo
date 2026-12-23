unit Osm3dResidentialPlanting;
{$mode objfpc}{$H+}

{ Optional visual infill for uncharted gardens beside apartment blocks and streets.
  This is a generation step. It emits ordinary vegetation instances only.
  No OSM objects, navigation edges, colliders or runtime scene nodes.
  Index the small set of possible planting positions, not the entire map.
  One sparse pass over the real features can then veto proposals. }
interface

uses Math, SysUtils, Generics.Collections, Osm3dOsmData, Osm3dGeoMath, Osm3dPlacementMask;

type
  TResidentialPlant = record
    X,Z,Height: Single;
    Seed: Cardinal;
    Shrub,StreetTree:Boolean;
  end;
  TResidentialPlants = array of TResidentialPlant;

  TResidentialPlanting = class(TPlacementMask)
  private type
    TVerge=record
      CenterX,CenterZ,AlongX,AlongZ,HalfRoad:Double;
      Foot:array[0..1]of Double;
      Key:Cardinal;
      Next:Integer;
      FirstHouse:Int64;
      HasHome,InTown:Boolean;
    end;
  private
    FVergeCount:Integer;
    FVerges:array of TVerge;
    FPlants:TResidentialPlants;
    FIncludeTrees,FIncludeShrubs: Boolean;
    procedure Propose(X,Z,H:Double; Seed:Cardinal; Shrub:Boolean;
      OutX:Single=0;OutZ:Single=0;AlternateOf:Integer=-1);
    procedure AlongWalls(Way:TOSMWay; const Ring:TPolygonRing);
    procedure PlanVerge(X,Z,UX,UZ,HalfWidth:Double;Seed:Cardinal);
    procedure MatchVerges(Dataset:TOSMDataset;Projection:TLocalProjection);
    procedure AlongStreet(Way:TOSMWay; Dataset:TOSMDataset; Projection:TLocalProjection);
  public
    constructor Create(Dataset:TOSMDataset; Projection:TLocalProjection;
      IncludeTrees,IncludeShrubs:Boolean);
    function Accepted:TResidentialPlants;
  end;

implementation
uses CastleVectors, Osm3dGeomUtils, Osm3dGeomRoads;

procedure TResidentialPlanting.Propose(X,Z,H:Double; Seed:Cardinal; Shrub:Boolean;
  OutX,OutZ:Single;AlternateOf:Integer);
var I:Integer;
begin
  I:=ProposalCount;
  AddSite(X,Z,Seed,Shrub,OutX,OutZ,AlternateOf);
  if I=Length(FPlants) then SetLength(FPlants,Max(64,I*2));
  FPlants[I].X:=X;
  FPlants[I].Z:=Z;
  FPlants[I].Height:=H;
  FPlants[I].Seed:=Seed;
  FPlants[I].Shrub:=Shrub;
end;

procedure TResidentialPlanting.AlongWalls(Way:TOSMWay; const Ring:TPolygonRing);
var I,J,K,N:Integer; Area,L,U,V,NX,NZ,Offset,S,H:Double;
    A,B:TScatterPoint; Row,Seed:Cardinal; IdA,IdB:Int64;
begin
  if (Length(Ring)<3) or (Length(Ring)>512) or
     (Length(Way.NodeRefs)<>Length(Ring)+1) then Exit;
  Area:=0;
  J:=High(Ring);
  for I:=0 to High(Ring) do begin
    Area:=Area+Ring[J].X*Ring[I].Z-Ring[J].Z*Ring[I].X;
    J:=I;
  end;
  { Reject tiny outbuildings and sprawling complexes without a reliable
    facade. Seed each bay from real node IDs, independent of tile origin,
    the first vertex, winding and dictionary enumeration order. }
  if (Abs(Area)<260) or (Abs(Area)>32000) then Exit;
  for I:=0 to High(Ring) do begin
    J:=(I+1) mod Length(Ring);
    A:=Ring[I]; B:=Ring[J];
    L:=Hypot(B.X-A.X,B.Z-A.Z);
    if (L<10) or (L>210) then Continue;
    U:=(B.X-A.X)/L;
    V:=(B.Z-A.Z)/L;
    NX:=V; NZ:=-U;
    if Area<0 then begin NX:=-NX; NZ:=-NZ end;
    IdA:=Way.NodeRefs[I]; IdB:=Way.NodeRefs[J];
    if IdB<IdA then begin A:=B; U:=-U; V:=-V end;
    Row:=PlacementMix(PlacementKey(Way.Id) xor PlacementKey(IdA) xor PlacementKey(IdB));
    { Leave some elevations open. Vary sizes and gaps within a row.
      Quantise the length before bay count. }
    if PlacementJitter(Row,7)<0.12 then Continue;
    N:=Max(1,Round(Round(L*4)/(4*(10.5+3.8*PlacementJitter(Row,9)))));
    for K:=0 to N-1 do begin
      Seed:=PlacementMix(Row xor PlacementMix(K+1));
      if FIncludeTrees and (PlacementJitter(Seed,1)<0.83) then begin
        S:=(K+0.29+0.42*PlacementJitter(Seed,2))*L/N;
        Offset:=6.6+5.9*PlacementJitter(Seed,3);
        H:=5.4+3.4*PlacementJitter(Row,10)+3.6*PlacementJitter(Seed,4);
        Propose(A.X+U*S+NX*Offset,A.Z+V*S+NZ*Offset,H,Seed,False);
      end;
      if FIncludeShrubs and (PlacementJitter(Seed,5)<0.43) then begin
        S:=(K+0.21+0.55*PlacementJitter(Seed,6))*L/N;
        Offset:=3.3+1.9*PlacementJitter(Seed,7);
        H:=0.75+0.93*PlacementJitter(Seed,8);
        Propose(A.X+U*S+NX*Offset,A.Z+V*S+NZ*Offset,H,PlacementMix(Seed xor 91),True);
        if PlacementJitter(Seed,9)<0.72 then begin
          S:=S+1.9+0.74*PlacementJitter(Seed,10);
          Offset:=Offset+PlacementJitter(Seed,11)-0.5;
          Propose(A.X+U*S+NX*Offset,A.Z+V*S+NZ*Offset,
            H*(0.78+0.25*PlacementJitter(Seed,12)),PlacementMix(Seed xor 92),True);
        end;
      end;
    end;
  end;
end;

procedure TResidentialPlanting.PlanVerge(X,Z,UX,UZ,HalfWidth:Double;Seed:Cardinal);
begin
  if FVergeCount=Length(FVerges) then SetLength(FVerges,Max(16,FVergeCount*2));
  with FVerges[FVergeCount] do begin
    CenterX:=X;CenterZ:=Z;AlongX:=UX;AlongZ:=UZ;
    HalfRoad:=HalfWidth;Key:=Seed;
    Foot[0]:=1e6;Foot[1]:=1e6;
  end;
  Inc(FVergeCount);
end;

procedure TResidentialPlanting.MatchVerges(Dataset:TOSMDataset;Projection:TLocalProjection);
{ A speed-limited secondary street can have a wide grass strip even
  where no garden polygon is mapped. Require two actual houses AND
  a parallel public sidewalk on the side being planted. Index just the
  proposed groups. Queries collect evidence, never bypass exclusions. }
const Cell=48.0;HomeRadius=100.0;
type TGrid=specialize TDictionary<Int64,Integer>;
var Grid:TGrid;I,J,K,N,Side:Integer;Id:Int64;Way:TOSMWay;P,Q:TOSMNode;A,B:TVector3;
    Home:Boolean;S:Cardinal;X,Z,R,NX,NZ,U,V,T,H:Double;
    GridLeft,GridRight,GridTop,GridBottom,CX,CZ:Integer;
  function CellKey(X,Z:Integer):Int64; inline;
  begin Result:=(Int64(X) shl 32) or Cardinal(Z) end;
  procedure MatchSegment;
  var MinX,MaxX,MinZ,MaxZ,GX,GZ,Idx,Which:Integer;
      AX,AZ,DX,DZ,L2,Radius,EX,EZ,Pos,Across,FromEdge,Dot:Double;
    procedure Observe(Index:Integer);inline;
    begin
      with FVerges[Index] do begin
        EX:=CenterX-AX;EZ:=CenterZ-AZ;
        if Home then begin
          Pos:=EnsureRange((EX*DX+EZ*DZ)/L2,0.0,1.0);
          if Sqr(EX-Pos*DX)+Sqr(EZ-Pos*DZ)<=Sqr(HomeRadius) then begin
            if not HasHome then begin HasHome:=True;FirstHouse:=Way.Id end
            else if FirstHouse<>Way.Id then InTown:=True;
          end;
        end else begin
          Dot:=AlongX*DX+AlongZ*DZ;
          if Sqr(Dot)>0.88*L2 then begin
            Pos:=(EX*AlongX+EZ*AlongZ)/Dot;
            if (Pos>=0) and (Pos<=1) then begin
              Across:=(Pos*DX-EX)*AlongZ-(Pos*DZ-EZ)*AlongX;
              Which:=Ord(Across>0);
              FromEdge:=Abs(Across)-HalfRoad;
              if (FromEdge>=2.6) and (FromEdge<=18) then
                Foot[Which]:=Min(Foot[Which],FromEdge);
            end;
          end;
        end;
      end;
    end;
  begin
    AX:=A.X;AZ:=A.Z;DX:=B.X-AX;DZ:=B.Z-AZ;L2:=DX*DX+DZ*DZ;
    if L2<0.0001 then Exit;
    if Home then Radius:=HomeRadius else begin
      if L2<36 then Exit;
      Radius:=30;
    end;
    MinX:=Max(GridLeft,Floor((Min(A.X,B.X)-Radius)/Cell));
    MaxX:=Min(GridRight,Floor((Max(A.X,B.X)+Radius)/Cell));
    MinZ:=Max(GridTop,Floor((Min(A.Z,B.Z)-Radius)/Cell));
    MaxZ:=Min(GridBottom,Floor((Max(A.Z,B.Z)+Radius)/Cell));
    if (MinX>MaxX) or (MinZ>MaxZ) then Exit;
    { Imported ways can extend well outside the tile. Bound a diagonal
      query by the number of proposals even on a very sparse grid. }
    if Int64(MaxX-MinX+1)*(MaxZ-MinZ+1)>Max(FVergeCount,128) then begin
      for Idx:=0 to FVergeCount-1 do Observe(Idx);
      Exit;
    end;
    for GZ:=MinZ to MaxZ do for GX:=MinX to MaxX do
      if Grid.TryGetValue(CellKey(GX,GZ),Idx) then
      while Idx>=0 do begin
        Observe(Idx);
        Idx:=FVerges[Idx].Next;
      end;
  end;
  procedure Plant(Across,Station,Height:Double;Seed:Cardinal;Small:Boolean);
  begin
    Propose(X+NX*Across+U*Station,Z+NZ*Across+V*Station,Height,Seed,Small);
    ConfirmNeighbourhood(ProposalCount-1);
  end;
begin
  if FVergeCount=0 then Exit;
  Grid:=TGrid.Create;
  try
    GridLeft:=High(Integer);GridTop:=High(Integer);
    GridRight:=Low(Integer);GridBottom:=Low(Integer);
    for I:=0 to FVergeCount-1 do with FVerges[I] do begin
      CX:=Floor(CenterX/Cell);CZ:=Floor(CenterZ/Cell);
      GridLeft:=Min(GridLeft,CX);GridRight:=Max(GridRight,CX);
      GridTop:=Min(GridTop,CZ);GridBottom:=Max(GridBottom,CZ);
      Id:=CellKey(CX,CZ);
      if not Grid.TryGetValue(Id,Next) then Next:=-1;
      Grid.AddOrSetValue(Id,I);
    end;
    for Way in Dataset.Ways.Values do begin
      if (Way=nil) or (Length(Way.NodeRefs)<2) then Continue;
      Home:=Way.IsClosed;
      if Home then begin
        if not Way.Tags.HasKey('building') or not HomeBuilding(Way.Tags) then Continue;
      end else if not Way.Tags.HasKeyValue('highway','footway') or
        Way.Tags.HasKeyValue('footway','crossing') or Way.Tags.HasKey('bridge') or
        Way.Tags.HasKey('tunnel') or Way.Tags.HasKeyValue('access','private') or
        Way.Tags.HasKeyValue('access','no') or
        (Way.Tags.HasKey('layer') and not Way.Tags.HasKeyValue('layer','0')) then Continue;
      for K:=1 to High(Way.NodeRefs) do begin
        P:=Dataset.FindNode(Way.NodeRefs[K-1]);Q:=Dataset.FindNode(Way.NodeRefs[K]);
        if (P=nil) or (Q=nil) then Continue;
        A:=NodePlanePos(Dataset,P,Projection);B:=NodePlanePos(Dataset,Q,Projection);
        MatchSegment;
      end;
    end;
  finally Grid.Free end;
  for I:=0 to FVergeCount-1 do with FVerges[I] do if InTown then
    for J:=0 to 1 do if Foot[J]<100 then begin
      Side:=2*J-1;U:=AlongX;V:=AlongZ;
      NX:=Side*V;NZ:=-Side*U;
      X:=CenterX+NX*HalfRoad;Z:=CenterZ+NZ*HalfRoad;
      S:=PlacementMix(Key xor PlacementMix(74+J));
      { Broad verges can support a crown between the lanes and the
        sidewalk. On narrow strips keep the planting beyond the walk. }
      if Foot[J]>=9.8 then R:=Foot[J]*(0.47+0.07*PlacementJitter(S,6))
      else R:=Foot[J]+4.2+1.6*PlacementJitter(S,7);
      if FIncludeTrees and (PlacementJitter(S,0)<0.48) then
        Plant(R,-3.9,5.1+3.1*PlacementJitter(S,1),PlacementMix(S xor 21),False);
      if not FIncludeShrubs or (PlacementJitter(S,2)<0.17) then Continue;
      N:=2+Floor(2.4*PlacementJitter(S,3));
      for K:=0 to N-1 do begin
        T:=K*2.15+0.39*PlacementJitter(S,11+K);
        H:=0.53+0.56*PlacementJitter(S,22+K);
        Plant(R+0.8*PlacementJitter(S,31+K)-0.4,T,H,PlacementMix(S xor (91+K)),True);
      end;
    end;
end;


procedure TResidentialPlanting.AlongStreet(Way:TOSMWay; Dataset:TOSMDataset;
  Projection:TLocalProjection);
var
  Kind,Surface:string;
  I,J,K,Side,N:Integer;
  Width,HalfW,L,U,V,R,T,X,Z,H,NX,NZ,MoveIn:Double;
  A,B,Swap:TOSMNode;
  P,Q:TVector3;
  Row,Key,Group:Cardinal;
  Secondary:Boolean;Speed:Integer;
begin
  if Way.IsClosed or (Length(Way.NodeRefs)<2) then Exit;
  Kind:=Way.Tags.GetLower('highway');
  Secondary:=Kind='secondary';
  if Secondary then begin
    Speed:=StrToIntDef(Way.Tags.Get('maxspeed'),0);
    if (Speed<=0) or (Speed>60) or (Way.Tags.Get('name')='') or
       (Way.Tags.HasKey('layer') and not Way.Tags.HasKeyValue('layer','0')) then Exit;
  end else if (Kind<>'residential') and (Kind<>'living_street') and
     (Kind<>'tertiary') and (Kind<>'service') then Exit;
  if Way.Tags.HasKey('bridge') or Way.Tags.HasKey('tunnel') or
     Way.Tags.HasKey('ford') or Way.Tags.HasKey('service') or
     Way.Tags.HasKey('cutting') or Way.Tags.HasKey('embankment') or
     Way.Tags.HasKey('junction') or Way.Tags.HasKey('construction') or
     Way.Tags.HasKeyValue('access','private') or Way.Tags.HasKeyValue('access','no') or
     Way.Tags.HasKeyValue('tree_lined','no') then Exit;
  Surface:=Way.Tags.GetLower('surface');
  if (Surface<>'') and (Surface<>'asphalt') and (Surface<>'paved') and
     (Surface<>'concrete') and (Surface<>'paving_stones') then Exit;
  Width:=TRoadBuilder.ClassWidth(Way.Tags);
  Group:=PlacementKey(Way.Id);
  for I:=1 to High(Way.NodeRefs) do begin
    A:=Dataset.FindNode(Way.NodeRefs[I-1]);
    B:=Dataset.FindNode(Way.NodeRefs[I]);
    if (A=nil) or (B=nil) then Continue;
    if A.Id>B.Id then begin Swap:=A; A:=B; B:=Swap end;
    P:=NodePlanePos(Dataset,A,Projection);
    Q:=NodePlanePos(Dataset,B,Projection);
    L:=Hypot(P.X-Q.X,P.Z-Q.Z);
    if (L<15) or (L>280) then Continue;
    HalfW:=0.5*Max(WayNodeWidth(Way,I-1,Width),WayNodeWidth(Way,I,Width));
    if (HalfW<1.0) or (HalfW>10.0) then Continue;
    U:=(Q.X-P.X)/L; V:=(Q.Z-P.Z)/L;
    if Secondary then begin
      if (L<32) or (HalfW<2.8) then Continue;
      Row:=PlacementMix(Group xor PlacementKey(A.Id) xor PlacementKey(B.Id));
      N:=Max(1,Round((L-15)/36));
      for K:=0 to N-1 do begin
        Key:=PlacementMix(Row xor PlacementMix(K+891));
        T:=11+(K+0.29+0.42*PlacementJitter(Key,10))*(L-22)/N;
        PlanVerge(P.X+U*T,P.Z+V*T,U,V,HalfW,Key);
      end;
      Continue;
    end;
    { Only a subset of streets has groups of shade trees. Broken lines
      leave sightlines open at crossings and avoid rigid double avenues.
      Candidate points still require positive land-use evidence below. }
    for J:=0 to 1 do begin
      Side:=2*J-1;
      NX:=0;NZ:=0;
      if ((Kind='residential')or (Kind='living_street'))and
         (not Way.Tags.HasKey('layer')or Way.Tags.HasKeyValue('layer','0')) then begin
        NX:=Side*V;NZ:=-Side*U;
      end;
      Row:=PlacementMix(Group xor PlacementKey(A.Id) xor PlacementKey(B.Id) xor (Cardinal(J) shl 31));
      if PlacementJitter(Row,19)<0.20 then Continue;
      N:=Max(1,Round((Round(L*4)*0.25-9)/(9.0+4.0*PlacementJitter(Group,24))));
      for K:=0 to N-1 do begin
        Key:=PlacementMix(Row xor PlacementMix(K+38));
        if PlacementJitter(Key,10)<0.23 then Continue;
        T:=5+(K+0.32+0.36*PlacementJitter(Key,11))*(L-10)/N;
        R:=HalfW+3.7+3.9*PlacementJitter(Row,13)+1.2*PlacementJitter(Key,14);
        X:=P.X+U*T+Side*V*R;
        Z:=P.Z+V*T-Side*U*R;
        if FIncludeTrees then begin
          H:=7.4+4.0*PlacementJitter(Group,15)+3.6*PlacementJitter(Key,16);
          Propose(X,Z,H,Key,False,NX,NZ);
          if ((NX<>0)or(NZ<>0))and (R>HalfW+5.0)then begin
            MoveIn:=R-HalfW-3.42-0.60*PlacementJitter(Key,29);
            Propose(X-NX*MoveIn,Z-NZ*MoveIn,Min(H,10.7),Key,False,NX,NZ,ProposalCount-1);
          end;
        end;
        if FIncludeShrubs and (PlacementJitter(Key,17)<0.36) then begin
          T:=3.6+PlacementJitter(Key,18);
          Propose(X+U*T,Z+V*T,0.83+0.75*PlacementJitter(Key,23),PlacementMix(Key xor 81),True,NX,NZ);
          if PlacementJitter(Key,20)<0.58 then
            Propose(X+U*(T+1.9)-Side*V*0.65,Z+V*(T+1.9)+Side*U*0.65,
              0.68+0.91*PlacementJitter(Key,21),PlacementMix(Key xor 82),True,NX,NZ);
        end;
      end;
    end;
  end;
end;

constructor TResidentialPlanting.Create(Dataset:TOSMDataset; Projection:TLocalProjection;
  IncludeTrees,IncludeShrubs:Boolean);
var Ids:specialize TList<Int64>; Way:TOSMWay; Building:string; I:Integer;
begin
  inherited Create(ppGarden);
  FIncludeTrees:=IncludeTrees;
  FIncludeShrubs:=IncludeShrubs;
  if (Dataset=nil) or (Projection=nil) or not (IncludeTrees or IncludeShrubs) then Exit;
  Ids:=specialize TList<Int64>.Create;
  try
    for Way in Dataset.Ways.Values do begin
      if Way=nil then Continue;
      if not Way.IsClosed then begin
        if Way.Tags.HasKey('highway') then Ids.Add(Way.Id);
        Continue;
      end;
      Building:=Way.Tags.GetLower('building');
      if (Building<>'apartments') and (Building<>'dormitory') and (Building<>'residential') then Continue;
      if (StrToIntDef(Way.Tags.Get('building:levels'),0)<3) or
         Way.Tags.HasKey('building:part') or Way.Tags.HasKey('construction') then Continue;
      Ids.Add(Way.Id);
    end;
    Ids.Sort;
    for I:=0 to Ids.Count-1 do begin
      Way:=Dataset.FindWay(Ids[I]);
      if Way.IsClosed then AlongWalls(Way,RingFromWay(Way,Dataset,Projection))
      else AlongStreet(Way,Dataset,Projection);
    end;
  finally Ids.Free end;
  MatchVerges(Dataset,Projection);
  if ProposalCount>0 then MaskMap(Dataset,Projection);
end;

function TResidentialPlanting.Accepted:TResidentialPlants;
var I,N:Integer;
begin
  Result:=nil;
  SetLength(Result,ProposalCount); N:=0;
  for I:=0 to ProposalCount-1 do
    if AcceptedSite(I) then begin
      Result[N]:=FPlants[I];
      Result[N].StreetTree:=not Result[N].Shrub and IsInferred(I);
      Inc(N);
    end;
  SetLength(Result,N);
end;

end.

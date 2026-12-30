unit Osm3dTravelRoads;
{$mode objfpc}{$H+}
interface
uses Math, CastleVectors, Osm3dTileX3D, Osm3dVehicleData, Osm3dRoadSurface;
const
  { Retaining walls may start a full TUNNEL_WALL_RUN before the roof.
    Reserve an additional open stretch to fade in from a wide shot. }
  TunnelApproachBlend = 40.0;
  TunnelApproachReach = TUNNEL_WALL_RUN + TunnelApproachBlend;
type
  TTravelRoad = record
    A,B:TVector3;
    Width:Single;
    WayId:Int64;
    Bridge:Boolean;
    Traffic:TTrafficRoadInfo;
  end;
  TTravelRoads=array of TTravelRoad;
  { Open approaches retain the real height and width of their own road.
    AtA and AtB are metres to the adjoining portal, both zero in a bore. }
  TTunnelPassage=record
    Road:TTravelRoad;
    AtA,AtB:Single;
    Reach:Single; { known contiguous length of this approach }
  end;
  TTunnelPassages=array of TTunnelPassage;
  { Small, immutable road layer retained when the render source model is freed.
    Spatial bins are built once per tile; steering never reads files or OSM. }
  TTravelRoadIndex=class
  private type
    TIsland=record
      MinX,MaxX,MinZ,MaxZ,MinY,MaxY:Single;
      Edges:array of Integer
    end;
  private
    FIslands:array of TIsland;
    FRoads:TTravelRoads;
    FBins:array of array of Integer;
    FSeen:array of Cardinal;
    FStamp:Cardinal;
    FPassages:TTunnelPassages;
    FBores:array of Integer;
    FX,FZ,FCell:Single;
    FNX,FNZ:Integer;
    procedure IndexIslands;
  public
    procedure LinkPassages(const Neighbors:array of TTravelRoadIndex);
    constructor Create(Model:TTileModel;CenterX,CenterZ,ScaleX:Single);
    procedure Nearby(X,Z,Radius:Single;var Roads:TTravelRoads;var Count:Integer);
    procedure NearbyTunnelRoads(X,Z,Radius:Single;var Passages:TTunnelPassages;var Count:Integer);
    function OnTrafficIsland(X,Y,Z:Single):Boolean;
  end;
function RoadProjection(const P:TVector3;const R:TTravelRoad;out T:Single):TVector3;
function RoadDistanceSq(const A,B:TVector3):Single;
function RoadLevelAlong(const Roads:TTravelRoads;const Position,Direction:TVector3;
  out Height:Single):Boolean;
implementation
uses Generics.Collections;

{ A discontinuous move has no contact height to continue from. At a
  crossing choose the road running in the direction of the route, even
  when travelling in reverse. Preserve the normal mesh fallback for
  missing heights, perpendicular roads and ambiguous stacked lanes. }
function RoadLevelAlong(const Roads:TTravelRoads;const Position,Direction:TVector3;
  out Height:Single):Boolean;
var I:Integer;P,D:TVector3;T,L,Len,Dot,Offset,Score,Best,Other:Single;
begin
  Height:=0;Result:=False;
  Len:=Hypot(Direction.X,Direction.Z);
  if Len<0.001 then Exit;
  Best:=1e10;Other:=1e10;
  for I:=0 to High(Roads) do with Roads[I] do begin
    if (Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0 then Continue;
    D:=B-A;L:=Hypot(D.X,D.Z);if L<0.05 then Continue;
    Dot:=Abs(Direction.X*D.X+Direction.Z*D.Z)/(Len*L);
    if Dot<0.76 then Continue;
    P:=RoadProjection(Position,Roads[I],T);
    Offset:=Sqrt(RoadDistanceSq(P,Position));
    if (Offset>Width*0.5+0.40) or IsNan(P.Y) or IsInfinite(P.Y) then Continue;
    Score:=Offset+12*(1-Min(1.0,Dot));
    if Score<Best then begin
      if Abs(P.Y-Height)>2 then Other:=Best;
      Height:=P.Y;Best:=Score
    end else if Abs(P.Y-Height)>2 then Other:=Min(Other,Score)
  end;
  Result:=(Best<1e9) and (Other-Best>0.20)
end;

function RoadDistanceSq(const A,B:TVector3):Single;
begin Result:=Sqr(A.X-B.X)+Sqr(A.Z-B.Z) end;
function RoadProjection(const P:TVector3;const R:TTravelRoad;out T:Single):TVector3;
var D:TVector3;L:Single;
begin
  D:=R.B-R.A;L:=Sqr(D.X)+Sqr(D.Z);
  if L<1e-8 then T:=0 else T:=EnsureRange(((P.X-R.A.X)*D.X+(P.Z-R.A.Z)*D.Z)/L,0,1);
  Result:=R.A+D*T;
end;
{ Only complete mapped rings form an island. Connect by OSM nodes,
  irrespective of way direction. Do not invent a closing edge for a
  half-loaded ring, a pair of cloverleaf ramps or two separate storeys. }
procedure TTravelRoadIndex.IndexIslands;
type
  TConnection=record First,Second:Integer end;
var
  Ends:specialize TDictionary<Int64,TConnection>;
  Marked,Path:array of Integer;
  Seen:array of Boolean;
  I,J,K,Start,N,P,Count:Integer;
  Valid:Boolean;
  Island:TIsland;
  function Node(Endpoint:Integer):Int64;inline;
  begin
    with FRoads[Marked[Endpoint div 2]].Traffic do
      if Odd(Endpoint) then Result:=NodeB else Result:=NodeA
  end;
  procedure Join(Endpoint:Integer);
  var Pair:TConnection;Id:Int64;
  begin
    Id:=Node(Endpoint);if Id=0 then Exit;
    if not Ends.TryGetValue(Id,Pair) then begin
      Pair.First:=Endpoint;Pair.Second:=-1
    end else if Pair.Second=-1 then Pair.Second:=Endpoint
    else Pair.Second:=-2;
    Ends.AddOrSetValue(Id,Pair)
  end;
  function Next(Endpoint:Integer):Integer;
  var Pair:TConnection;
  begin
    if not Ends.TryGetValue(Node(Endpoint),Pair) or (Pair.Second<0) then Exit(-1);
    if Pair.First=Endpoint then Result:=Pair.Second else Result:=Pair.First
  end;
begin
  N:=0;
  for I:=0 to High(FRoads) do with FRoads[I] do
    if (Traffic.Flags and TRAFFIC_ROUNDABOUT)<>0 then begin
      if N=Length(Marked) then SetLength(Marked,2*N+32);
      Marked[N]:=I;Inc(N)
    end;
  if N<3 then Exit;
  Ends:=specialize TDictionary<Int64,TConnection>.Create;
  try
    for I:=0 to 2*N-1 do Join(I);
    SetLength(Seen,N);SetLength(Path,N);Count:=0;
    for I:=0 to N-1 do begin
      if Seen[I] then Continue;
      P:=0;Start:=I*2;K:=Start;
      repeat
        J:=K div 2;
        if Seen[J] then Break;
        Seen[J]:=True;Path[P]:=Marked[J];Inc(P);
        K:=Next(K xor 1)
      until (K<0) or (K=Start);
      if (K<>Start) or (P<3) then Continue;
      Island:=Default(TIsland);Valid:=True;
      Island.MinX:=1e30;Island.MinZ:=1e30;Island.MinY:=1e30;
      Island.MaxX:=-1e30;Island.MaxZ:=-1e30;Island.MaxY:=-1e30;
      for J:=0 to P-1 do with FRoads[Path[J]] do begin
        Island.MinX:=Min(Island.MinX,Min(A.X,B.X));Island.MaxX:=Max(Island.MaxX,Max(A.X,B.X));
        Island.MinZ:=Min(Island.MinZ,Min(A.Z,B.Z));Island.MaxZ:=Max(Island.MaxZ,Max(A.Z,B.Z));
        Island.MinY:=Min(Island.MinY,Min(A.Y,B.Y));Island.MaxY:=Max(Island.MaxY,Max(A.Y,B.Y));
        if (Traffic.Flags and TRAFFIC_HEIGHT_VALID)=0 then Valid:=False
      end;
      if not Valid then begin Island.MinY:=-1e30;Island.MaxY:=1e30 end;
      Island.Edges:=Copy(Path,0,P);
      if Count=Length(FIslands) then SetLength(FIslands,2*Count+4);
      FIslands[Count]:=Island;Inc(Count)
    end;
    SetLength(FIslands,Count)
  finally Ends.Free end
end;

function TTravelRoadIndex.OnTrafficIsland(X,Y,Z:Single):Boolean;
var I,J:Integer;Inside:Boolean;
begin
  for I:=0 to High(FIslands) do with FIslands[I] do begin
    if (X<MinX) or (X>MaxX) or (Z<MinZ) or (Z>MaxZ) or
       (Y<MinY-1.0) or (Y>MaxY+1.0) then Continue;
    Inside:=False;
    for J:=0 to High(Edges) do with FRoads[Edges[J]] do
      if ((Z>A.Z)<>(Z>B.Z)) and (X<A.X+(B.X-A.X)*(Z-A.Z)/(B.Z-A.Z)) then
        Inside:=not Inside;
    if Inside then Exit(True)
  end;
  Result:=False
end;

constructor TTravelRoadIndex.Create(Model:TTileModel;CenterX,CenterZ,ScaleX:Single);
var I,J,X,Z,X0,X1,Z0,Z1,N,Pass:Integer;R:TTileRoadSeg;MaxX,MaxZ:Single;
  Counts:array of Integer;
begin
  inherited Create;
  if (Model=nil)or(Model.RoadSegCount=0)then Exit;
  SetLength(FRoads,Model.RoadSegCount);N:=0;FX:=1e30;FZ:=1e30;MaxX:=-1e30;MaxZ:=-1e30;
  for I:=0 to Model.RoadSegCount-1 do begin
    R:=Model.RoadSegs[I];if (R.Width<=0)or(Sqr(R.X1-R.X0)+Sqr(R.Z1-R.Z0)<0.01)then Continue;
    FRoads[N].A:=Vector3(CenterX+R.X0*ScaleX,R.Traffic.Y0,CenterZ+R.Z0);
    FRoads[N].B:=Vector3(CenterX+R.X1*ScaleX,R.Traffic.Y1,CenterZ+R.Z1);
    FRoads[N].Traffic:=R.Traffic;
    FRoads[N].Width:=R.Width;FRoads[N].WayId:=R.WayId;FRoads[N].Bridge:=R.IsBridge;
    FX:=Min(FX,Min(FRoads[N].A.X,FRoads[N].B.X));FZ:=Min(FZ,Min(FRoads[N].A.Z,FRoads[N].B.Z));
    MaxX:=Max(MaxX,Max(FRoads[N].A.X,FRoads[N].B.X));MaxZ:=Max(MaxZ,Max(FRoads[N].A.Z,FRoads[N].B.Z));Inc(N);
  end;
  SetLength(FRoads,N);SetLength(FSeen,N);if N=0 then Exit;
  IndexIslands;
  FCell:=Max(32,Max(MaxX-FX,MaxZ-FZ)/96);
  FNX:=Floor((MaxX-FX)/FCell)+1;FNZ:=Floor((MaxZ-FZ)/FCell)+1;
  SetLength(FBins,FNX*FNZ);SetLength(Counts,Length(FBins));
  for Pass:=0 to 1 do begin
    for I:=0 to N-1 do begin
      X0:=Floor((Min(FRoads[I].A.X,FRoads[I].B.X)-FX)/FCell);
      X1:=Floor((Max(FRoads[I].A.X,FRoads[I].B.X)-FX)/FCell);
      Z0:=Floor((Min(FRoads[I].A.Z,FRoads[I].B.Z)-FZ)/FCell);
      Z1:=Floor((Max(FRoads[I].A.Z,FRoads[I].B.Z)-FZ)/FCell);
      for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
        J:=Z*FNX+X;if Pass=1 then FBins[J][Counts[J]]:=I;Inc(Counts[J]);
      end;
    end;
    if Pass=0 then for J:=0 to High(FBins)do begin SetLength(FBins[J],Counts[J]);Counts[J]:=0 end;
  end;
  J:=0;
  for I:=0 to High(FRoads) do
    if (FRoads[I].Traffic.Flags and (TRAFFIC_TUNNEL or TRAFFIC_HEIGHT_VALID))=
       (TRAFFIC_TUNNEL or TRAFFIC_HEIGHT_VALID) then begin
      if J=Length(FBores) then SetLength(FBores,2*J+8);
      FBores[J]:=I;Inc(J)
    end;
  SetLength(FBores,J);
  LinkPassages([])
end;
procedure TTravelRoadIndex.Nearby(X,Z,Radius:Single;var Roads:TTravelRoads;var Count:Integer);
var IX,IZ,X0,X1,Z0,Z1,I,K:Integer;P,Q:TVector3;T:Single;
begin
  if (FNX=0)or(FNZ=0)or(Radius<=0)then Exit;
  X0:=Floor((X-Radius-FX)/FCell);X1:=Floor((X+Radius-FX)/FCell);
  Z0:=Floor((Z-Radius-FZ)/FCell);Z1:=Floor((Z+Radius-FZ)/FCell);
  if(X1<0)or(Z1<0)or(X0>=FNX)or(Z0>=FNZ)then Exit;
  X0:=Max(0,X0);Z0:=Max(0,Z0);X1:=Min(FNX-1,X1);Z1:=Min(FNZ-1,Z1);
  if FStamp=High(Cardinal)then begin FillChar(FSeen[0],Length(FSeen)*SizeOf(Cardinal),0);FStamp:=0 end;
  Inc(FStamp);P:=Vector3(X,0,Z);
  for IZ:=Z0 to Z1 do for IX:=X0 to X1 do
    for K:=0 to High(FBins[IZ*FNX+IX])do begin
      I:=FBins[IZ*FNX+IX][K];if FSeen[I]=FStamp then Continue;FSeen[I]:=FStamp;
      Q:=RoadProjection(P,FRoads[I],T);if RoadDistanceSq(P,Q)>Sqr(Radius)then Continue;
      if Count=Length(Roads)then SetLength(Roads,Max(64,Count*2));
      Roads[Count]:=FRoads[I];Inc(Count);
    end;
end;

{ Index covered roads and their unambiguous approach ramps once, while
  the tile's immutable road grid is already warm. No full traffic search
  is needed per frame. A link needs both a shared OSM node and a matching
  end point. This excludes the upper road at a stacked intersection. }


{ A portal and the next node of its ramp may belong to different tiles.
  Trace through their shared nodes while the set of mounted tiles is stable.
  A halo can contain the same edge twice. Keep one copy by value and never
  retain a pointer into a neighbour that may unload. }
procedure TTravelRoadIndex.LinkPassages(const Neighbors:array of TTravelRoadIndex);
var I,N:Integer;

  procedure Add(const R:TTravelRoad;AtA,AtB:Single);
  begin
    if N=Length(FPassages) then SetLength(FPassages,N*2+8);
    FPassages[N].Road:=R;FPassages[N].Reach:=0;
    FPassages[N].AtA:=AtA;FPassages[N].AtB:=AtB;Inc(N)
  end;

  procedure Approach(K,EndIndex:Integer);
  var Step,IX,IZ,Cell,J,Q,First:Integer;
    Node,FarNode,ToNode:Int64;
    Dir,P,D,Other:TVector3;
    Run,L,Len:Single;
    FromA,SelectedA,Found:Boolean;
    Idx:TTravelRoadIndex;
    Selected:TTravelRoad;
  begin
    with FRoads[K] do begin
      if Width<5.2 then Exit;
      if EndIndex=0 then begin P:=A;Dir:=A-B;Node:=Traffic.NodeA end
      else begin P:=B;Dir:=B-A;Node:=Traffic.NodeB end
    end;
    Selected:=Default(TTravelRoad);
    Run:=0;Dir.Y:=0;Dir:=Dir.Normalize;First:=N;
    try
      for Step:=1 to 64 do begin
        if (Node=0) or (Run>TunnelApproachReach) then Exit;
        Found:=False;SelectedA:=False;FarNode:=0;
        for Q:=-1 to High(Neighbors) do begin
          if Q<0 then Idx:=Self else begin
            Idx:=Neighbors[Q];
            if (Idx=nil) or (Idx=Self) or (Idx.FNX=0) then Continue
          end;
          IX:=Floor((P.X-Idx.FX)/Idx.FCell);IZ:=Floor((P.Z-Idx.FZ)/Idx.FCell);
          if (IX<0) or (IZ<0) or (IX>=Idx.FNX) or (IZ>=Idx.FNZ) then Continue;
          Cell:=IZ*Idx.FNX+IX;
          for J:=0 to High(Idx.FBins[Cell]) do
            with Idx.FRoads[Idx.FBins[Cell][J]] do begin
              FromA:=(Traffic.NodeA=Node) and (RoadDistanceSq(A,P)<0.04);
              if FromA then begin Other:=B;ToNode:=Traffic.NodeB end
              else if (Traffic.NodeB=Node) and (RoadDistanceSq(B,P)<0.04) then
                begin Other:=A;ToNode:=Traffic.NodeA end
              else Continue;
              D:=Other-P;D.Y:=0;L:=D.Length;
              if (L<0.05) or (TVector3.DotProduct(Dir,D)<0.75*L) then Continue;
              if (Traffic.Flags and TRAFFIC_TUNNEL)<>0 then Exit;
              if Bridge or (Width<4.75) or (Traffic.Flags and TRAFFIC_HEIGHT_VALID=0) then Continue;
              if Found then begin
                if (Selected.WayId=WayId) and (FarNode=ToNode) then Continue;
                Exit { fork }
              end;
              Found:=True;Selected:=Idx.FRoads[Idx.FBins[Cell][J]];
              FarNode:=ToNode;SelectedA:=FromA
            end
        end;
        if not Found then Exit;
        Node:=FarNode;
        if SelectedA then begin Dir:=Selected.B-Selected.A;P:=Selected.B end
        else begin Dir:=Selected.A-Selected.B;P:=Selected.A end;
        Dir.Y:=0;Len:=Dir.Length;Dir:=Dir/Len;
        if SelectedA then Add(Selected,Run,Run+Len)
        else Add(Selected,Run+Len,Run);
        Run+=Len
      end
    finally
      for J:=First to N-1 do FPassages[J].Reach:=Run
    end
  end;

begin
  if Length(FBores)=0 then Exit;
  N:=0;
  for I:=0 to High(FBores) do begin
    Add(FRoads[FBores[I]],0,0);
    Approach(FBores[I],0);Approach(FBores[I],1)
  end;
  SetLength(FPassages,N)
end;

procedure TTravelRoadIndex.NearbyTunnelRoads(X,Z,Radius:Single;
  var Passages:TTunnelPassages;var Count:Integer);
var I:Integer;
begin
  if (Length(FPassages)=0) or (Radius<=0) or
    (X+Radius+TunnelApproachReach<FX) or (Z+Radius+TunnelApproachReach<FZ) or
    (X-Radius-TunnelApproachReach>FX+FNX*FCell) or (Z-Radius-TunnelApproachReach>FZ+FNZ*FCell) then Exit;
  for I:=0 to High(FPassages) do with FPassages[I].Road do begin
    if (X+Radius<Min(A.X,B.X)) or (X-Radius>Max(A.X,B.X)) or
       (Z+Radius<Min(A.Z,B.Z)) or (Z-Radius>Max(A.Z,B.Z)) then Continue;
    if Count=Length(Passages) then SetLength(Passages,Max(8,Count*2));
    Passages[Count]:=FPassages[I];Inc(Count)
  end
end;
end.

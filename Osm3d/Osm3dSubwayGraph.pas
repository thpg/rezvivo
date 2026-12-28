unit Osm3dSubwayGraph;
{$mode objfpc}{$H+}

{ Nodes live at one indoor level. Retain the OSM identity at every real
  junction. A way on a different floor cannot join merely by proximity.
  Geometry is generated once per block, before mesh clipping. }
interface

uses CastleVectors, Generics.Collections, Osm3dGeoMath, Osm3dOsmData,
  Osm3dGroundSurfaceQuery;

const
  PassageCeiling=2.58;
  PassageCover=0.46;
  ParapetWidth=0.155;
type
  TWalkNode=record
    Point:TVector3;
    Arm:array of Integer;
    Radius,Street:Single;
    IsPortal,IsOutlet,Active:Boolean;
  end;
  TWalkAxis=array of Integer;
  TWalkRun=record
    Way:TOSMWay;
    Axis:TWalkAxis;
    Legs:array of TOSMWay;
    Entry,Steps:Boolean;
  end;
  TSubwayGraph=class
  private
    type
      TNodeIndex=specialize TDictionary<Int64,Integer>;
      TPair=record A,B:TOSMWay;Fork:Boolean end;
      TConnections=specialize TDictionary<Int64,TPair>;
  private
    FData:TOSMDataset;
    FProj:TLocalProjection;
    FQuery:TGroundSurfaceQuery;
    FIndex:TNodeIndex;
    FConnections:TConnections;
    procedure Connect(ID:Int64;Way:TOSMWay);
    function FitEdge(var A,B:TVector3;Radius:Single):Boolean;
    function Location(ID:Int64;out P:TVector3):Boolean;
    function ClearWalk(const A,B:TVector3;Radius:Single):Boolean;
    procedure CollectWay(W:TOSMWay;Entry:Boolean);
    procedure JoinTightBends;
    procedure SolveLevels;
  public
    Nodes:array of TWalkNode;
    Runs:array of TWalkRun;
    Entrances:Integer;
    constructor Create(Data:TOSMDataset;Proj:TLocalProjection;Query:TGroundSurfaceQuery);
    destructor Destroy;override;
    function Corner(Index,Other,Side:Integer;Outer:Boolean):TVector3;
  end;

function WalkDistance(const A,B:TVector3):Single;inline;
function WalkUnit(const A,B:TVector3):TVector3;inline;

implementation

uses Math,SysUtils,Osm3dOsmTagUtils,Osm3dPedestrianLevels,Osm3dGroundComposite;

function WalkDistance(const A,B:TVector3):Single;inline;
begin
  Result:=Hypot(B.X-A.X,B.Z-A.Z)
end;

function WalkUnit(const A,B:TVector3):TVector3;inline;
begin
  Result:=Vector3(B.X-A.X,0,B.Z-A.Z)/Max(0.001,WalkDistance(A,B))
end;

function TSubwayGraph.Location(ID:Int64;out P:TVector3):Boolean;
var Node:TOSMNode;H:TSurfaceHit;
begin
  Result:=False;
  Node:=FData.FindNode(ID);if Node=nil then Exit;
  P:=NodePlanePos(FData,Node,FProj);
  if not FQuery.Sample(P.X,P.Z,H) then Exit;
  P.Y:=H.Position.Y;
  Result:=True
end;

function TSubwayGraph.ClearWalk(const A,B:TVector3;Radius:Single):Boolean;
var
  P,D:TVector3;I,J,N:Integer;H:TSurfaceHit;
begin
  { Never open a stairwell in the carriageway, railway or a river. }
  Result:=False;D:=WalkUnit(A,B);
  D:=Vector3(-D.Z,0,D.X)*Radius;
  N:=Max(1,Ceil(WalkDistance(A,B)/0.42));
  for I:=0 to N do for J:=-1 to 1 do begin
    P:=A+(B-A)*(I/N)+D*J;
    if not FQuery.Sample(P.X,P.Z,H) or (H.MaterialId in
      [GROUND_MAT_WATER,GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
       GROUND_MAT_ROAD_RAILWAY]) then Exit
  end;
  Result:=True
end;

procedure TSubwayGraph.Connect(ID:Int64;Way:TOSMWay);
var Pair:TPair;
begin
  if not FConnections.TryGetValue(ID,Pair) then Pair:=Default(TPair);
  if Pair.A=nil then Pair.A:=Way
  else if Pair.B=nil then Pair.B:=Way else Pair.Fork:=True;
  FConnections.AddOrSetValue(ID,Pair)
end;

function TSubwayGraph.FitEdge(var A,B:TVector3;Radius:Single):Boolean;
var D,P,Q:TVector3;I,J:Integer;Hit:TSurfaceHit;
begin
  { A mapped ramp may run along the generalised edge of the road.
    Fit the complete width in the available verge, keeping its axis
    parallel to the mapped walk. Do not shift the road itself. }
  Result:=False;
  D:=WalkUnit(A,B);D:=Vector3(-D.Z,0,D.X)*0.125;
  for I:=1 to 9 do for J:=0 to 1 do begin
    P:=A+D*(I*(1-2*J));Q:=B+D*(I*(1-2*J));
    if not ClearWalk(P,Q,Radius+0.07) then Continue;
    if not FQuery.Sample(P.X,P.Z,Hit) then Continue;P.Y:=Hit.Position.Y;
    if not FQuery.Sample(Q.X,Q.Z,Hit) then Continue;Q.Y:=Hit.Position.Y;
    A:=P;B:=Q;Exit(True)
  end
end;

procedure TSubwayGraph.CollectWay(W:TOSMWay;Entry:Boolean);
var
  P:array of TVector3;
  Ids:array of Int64;
  I,J,K,Last,L,N,M,U,V,Portal:Integer;
  H:TVector3;
  Len,Width,MinY,T,Excess:Single;
  Hit:TSurfaceHit;
  R:TWalkRun;
  Reverse,Steps,Shifted:Boolean;
  Part,Following:TOSMWay;
  Pair:TPair;
  Owner:array of TOSMWay;
  HW:string;
  procedure Join(A,B:Integer);
  var Other:Integer;
  begin
    for Other in Nodes[A].Arm do if Other=B then Exit;
    SetLength(Nodes[A].Arm,Length(Nodes[A].Arm)+1);
    Nodes[A].Arm[High(Nodes[A].Arm)]:=B
  end;
begin
  Last:=High(W.NodeRefs);
  if (Last<1) or W.IsClosed then Exit;
  Reverse:=False;Portal:=-1;
  HW:=W.Tags.GetLower('highway');
  Steps:=HW='steps';
  if Entry then begin
    if not (Steps or (HW='footway') or (HW='path')) then Exit;
    { Only a direct connection leads to level -1. Ignore stairs with no
      known corridor or with both ends on that floor. }
    if FIndex.TryGetValue(W.NodeRefs[0],Portal) then begin
      if FIndex.ContainsKey(W.NodeRefs[Last]) then Exit
    end else begin
      if not FIndex.TryGetValue(W.NodeRefs[Last],Portal) then Exit;
      Reverse:=True
    end;
    if Nodes[Portal].IsPortal or Nodes[Portal].IsOutlet then Exit
  end;
  Width:=EnsureRange(ParseOSMMeters(W.Tags.Get('width'),1)*0.5,0.65,2.4);
  if W.Tags.Get('width')='' then begin
    if Steps then Width:=1.00 else Width:=0.82
  end;
  { A flight is commonly split over several ways. Follow only unique,
    connected continuations on the same pair of levels. The short
    intervening landings stay level and retain their own way identity. }
  N:=0;Len:=0;Part:=W;
  repeat
    Last:=High(Part.NodeRefs);
    if (Last<1) or (N+Last>4096) then Exit;
    SetLength(P,N+Last+1);SetLength(Ids,N+Last+1);SetLength(Owner,N+Last+1);
    for I:=Ord(N<>0) to Last do begin
      if Reverse then J:=Last-I else J:=I;
      if not Location(Part.NodeRefs[J],H) then Exit;
      if N>0 then begin
        if WalkDistance(P[N-1],H)<0.025 then Continue;
        Len+=WalkDistance(P[N-1],H);
        if Entry and (Len>160) then Exit
      end;
      P[N]:=H;Ids[N]:=Part.NodeRefs[J];Owner[N]:=Part;Inc(N)
    end;
    if not Entry or (N<2) then Break;
    if not FConnections.TryGetValue(Ids[N-1],Pair) or Pair.Fork then Break;
    if Pair.A=Part then Following:=Pair.B else Following:=Pair.A;
    if (Following=nil) or (Following=Part) then Break;
    for J:=0 to N-1 do if Following=Owner[J] then Exit;
    Reverse:=Ids[N-1]=Following.NodeRefs[High(Following.NodeRefs)];
    if Following.Tags.GetLower('highway')='steps' then Steps:=True;
    Part:=Following
  until False;
  if (N<2) or (Entry and (Len<2.8)) then Exit;
  Shifted:=False;
  if Entry then begin
    if FIndex.ContainsKey(Ids[N-1]) then Exit;
    for I:=1 to N-1 do
      if not ClearWalk(P[I-1],P[I],Width+ParapetWidth) then begin
        if (N<>2) or (Length(Nodes[Portal].Arm)<>1) or
           not FitEdge(P[0],P[1],Width+ParapetWidth) then Exit;
        Shifted:=True
      end;
    if Shifted then with Nodes[Portal] do begin
      Point.X:=P[0].X;Point.Z:=P[0].Z;Street:=P[0].Y;
      Point.Y:=Min(Point.Y,Street-PassageCeiling-PassageCover)
    end
  end;
  R:=Default(TWalkRun);
  R.Way:=W;R.Entry:=Entry;R.Steps:=Steps;
  if Entry then begin
    SetLength(R.Legs,N-1);
    for I:=0 to N-2 do R.Legs[I]:=Owner[I+1]
  end;
  SetLength(R.Axis,N);
  for I:=0 to N-1 do begin
    { Only the lower landing is a junction of the underground network.
      A separate entrance arriving at the same pavement must stay at grade. }
    if (Entry and (I>0)) or not FIndex.TryGetValue(Ids[I],K) then begin
      K:=Length(Nodes);SetLength(Nodes,K+1);
      if not Entry then FIndex.Add(Ids[I],K);
      Nodes[K].Point:=P[I];Nodes[K].Street:=P[I].Y;
      if not Entry then Nodes[K].Point.Y-=PassageCeiling+PassageCover
    end;
    R.Axis[I]:=K;
    Nodes[K].Radius:=Max(Nodes[K].Radius,Width);
    if I>0 then begin
      U:=R.Axis[I-1];V:=K;
      Join(U,V);Join(V,U);
      if not Entry then begin
        { Check the interior of a long link as well as the two landings.
          Take the minimum on both sides at the local passage width. }
        H:=WalkUnit(P[I-1],P[I]);H:=Vector3(-H.Z,0,H.X)*Width;
        M:=EnsureRange(Ceil(WalkDistance(P[I-1],P[I])/2),1,512);
        for J:=0 to M do for L:=-1 to 1 do begin
          if FQuery.Sample(P[I-1].X+(P[I].X-P[I-1].X)*J/M+H.X*L,
             P[I-1].Z+(P[I].Z-P[I-1].Z)*J/M+H.Z*L,Hit) then begin
            MinY:=Hit.Position.Y-PassageCeiling-PassageCover;
            { Limit the interpolated ceiling where the conflict really
              occurs. A low bank at one portal need not drop the entire
              link to the same level. }
            T:=J/M;
            Excess:=(1-T)*Nodes[U].Point.Y+T*Nodes[V].Point.Y-MinY;
            if Excess>0 then begin
              Excess/=Sqr(1-T)+Sqr(T);
              Nodes[U].Point.Y-=Excess*(1-T);
              Nodes[V].Point.Y-=Excess*T
            end
          end
        end
      end
    end
  end;
  if Entry then begin
    Nodes[Portal].IsPortal:=True;
    Nodes[Portal].Point.Y:=Min(Nodes[Portal].Point.Y,P[N-1].Y-Min(3.1,Len*0.39));
    Nodes[R.Axis[N-1]].IsOutlet:=True;
    Inc(Entrances)
  end;
  SetLength(Runs,Length(Runs)+1);Runs[High(Runs)]:=R
end;

{ A staggered pair of side corridors can meet a main hall less than
  half a corridor width apart. Their mitres then reverse one of the
  walls, folding the floor over itself. Combine only an existing short
  edge from a three-way junction to a two-way bend with this defect.
  Keep both portal locations and every street approach untouched. }
procedure TSubwayGraph.JoinTightBends;
var
  I,J,K,U,V,A,B,S:Integer;
  Redirect:array of Integer;
  Moved:array of Boolean;
  D,P,Q:TVector3;
  Any:Boolean;
  function CanJoin(Hub,Bend:Integer;out Other:Integer):Boolean;
  var L:Integer;
  begin
    Result:=False;
    if Moved[Hub] or Moved[Bend] or (Length(Nodes[Hub].Arm)<>3)
       or (Length(Nodes[Bend].Arm)<>2) or Nodes[Hub].IsPortal or
       Nodes[Bend].IsPortal then Exit;
    if WalkDistance(Nodes[Hub].Point,Nodes[Bend].Point)>
       Min(Nodes[Hub].Radius,Nodes[Bend].Radius) then Exit;
    Other:=Nodes[Bend].Arm[0];if Other=Hub then Other:=Nodes[Bend].Arm[1];
    if WalkDistance(Nodes[Other].Point,Nodes[Bend].Point)<
       1.5*Nodes[Bend].Radius then Exit;
    D:=WalkUnit(Nodes[Hub].Point,Nodes[Bend].Point);
    if Abs(TVector3.DotProduct(D,WalkUnit(Nodes[Bend].Point,Nodes[Other].Point)))>0.52 then Exit;
    for L in Nodes[Hub].Arm do if L<>Bend then begin
      if (L=Other) or (WalkDistance(Nodes[Hub].Point,Nodes[L].Point)<1.5*Nodes[Hub].Radius)
        or (TVector3.DotProduct(WalkUnit(Nodes[Hub].Point,Nodes[L].Point),
           WalkUnit(Nodes[Bend].Point,Nodes[Other].Point))>0.66) then Exit
    end;
    for L:=-1 to 1 do if L<>0 then begin
      P:=Corner(Hub,Bend,L,False);Q:=Corner(Bend,Hub,-L,False);
      if TVector3.DotProduct(Q-P,D)<0.04 then Exit(True)
    end
  end;
begin
  if Entrances=0 then Exit;
  SetLength(Redirect,Length(Nodes));SetLength(Moved,Length(Nodes));
  for I:=0 to High(Redirect) do Redirect[I]:=I;
  Any:=False;
  for I:=0 to High(Runs) do with Runs[I] do if not Entry then
    for J:=1 to High(Axis) do begin
      U:=Axis[J-1];V:=Axis[J];
      if Length(Nodes[U].Arm)=2 then begin S:=U;U:=V;V:=S end;
      if not CanJoin(U,V,A) then Continue;
      S:=-1;
      for K:=0 to High(Nodes[A].Arm) do if Nodes[A].Arm[K]=V then S:=K;
      if S<0 then Continue;
      Nodes[A].Arm[S]:=U;
      for K:=0 to High(Nodes[U].Arm) do if Nodes[U].Arm[K]=V then Nodes[U].Arm[K]:=A;
      Nodes[V].Arm:=nil;
      with Nodes[U] do begin
        Point.X:=(Point.X+Nodes[V].Point.X)*0.5;
        Point.Z:=(Point.Z+Nodes[V].Point.Z)*0.5;
        Point.Y:=Min(Point.Y,Nodes[V].Point.Y);
        Radius:=Max(Radius,Nodes[V].Radius)
      end;
      Moved[U]:=True;Moved[V]:=True;
      Redirect[V]:=U;Any:=True
    end;
  if Any then for I:=0 to High(Runs) do with Runs[I] do if not Entry then begin
    B:=0;
    for J:=0 to High(Axis) do begin
      U:=Redirect[Axis[J]];
      if (B>0) and (Axis[B-1]=U) then Continue;
      Axis[B]:=U;Inc(B)
    end;
    SetLength(Axis,B)
  end
end;

procedure TSubwayGraph.SolveLevels;
var
  I,J,K,U,V,N:Integer;Changed:Boolean;MaxRise:Single;
  Q:array of Integer;
begin
  if Entrances=0 then Exit;
  { Unconnected pieces of station corridors outside the area do not
    belong to street underpasses. Never render isolated buried meshes. }
  N:=0;SetLength(Q,Length(Nodes));
  for I:=0 to High(Nodes) do if Nodes[I].IsPortal then begin
    Q[N]:=I;Inc(N);Nodes[I].Active:=True
  end;
  K:=0;
  while K<N do begin
    U:=Q[K];Inc(K);
    for V in Nodes[U].Arm do if not Nodes[V].Active then begin
      Nodes[V].Active:=True;Q[N]:=V;Inc(N)
    end
  end;
  { Relax the grade on the underground links only. It is the stairs,
    not an above-ground sidewalk, that must absorb the difference. }
  for K:=1 to N do begin
    Changed:=False;
    for I:=0 to High(Runs) do with Runs[I] do begin
      if Entry or not Nodes[Axis[0]].Active then Continue;
      for J:=1 to High(Axis) do begin
        U:=Axis[J-1];V:=Axis[J];
        MaxRise:=WalkDistance(Nodes[U].Point,Nodes[V].Point)*0.070;
        if Nodes[U].Point.Y>Nodes[V].Point.Y+MaxRise+0.0001 then begin
          Nodes[U].Point.Y:=Nodes[V].Point.Y+MaxRise;Changed:=True
        end else if Nodes[V].Point.Y>Nodes[U].Point.Y+MaxRise+0.0001 then begin
          Nodes[V].Point.Y:=Nodes[U].Point.Y+MaxRise;Changed:=True
        end
      end
    end;
    if not Changed then Break
  end
end;

constructor TSubwayGraph.Create(Data:TOSMDataset;Proj:TLocalProjection;Query:TGroundSurfaceQuery);
var W:TOSMWay;
begin
  inherited Create;
  FData:=Data;FProj:=Proj;FQuery:=Query;
  FIndex:=TNodeIndex.Create;FConnections:=TConnections.Create;
  if (Data=nil) or (Proj=nil) or (Query=nil) then Exit;
  for W in Data.Ways.Values do if UnderpassLink(W.Tags) then CollectWay(W,False);
  if FIndex.Count=0 then Exit;
  for W in Data.Ways.Values do if (Length(W.NodeRefs)>=2) and
    (IndoorWalkLevel(W.Tags)=wlEntrance) and
    ((W.Tags.GetLower('highway')='steps') or (W.Tags.GetLower('highway')='footway') or
     (W.Tags.GetLower('highway')='path')) then begin
    Connect(W.NodeRefs[0],W);Connect(W.NodeRefs[High(W.NodeRefs)],W)
  end;
  for W in Data.Ways.Values do
    if W.Tags.HasKey('highway') and (IndoorWalkLevel(W.Tags)=wlEntrance) then
      CollectWay(W,True);
  JoinTightBends;
  SolveLevels
end;

destructor TSubwayGraph.Destroy;
begin
  FConnections.Free;FIndex.Free;
  inherited
end;

function TSubwayGraph.Corner(Index,Other,Side:Integer;Outer:Boolean):TVector3;
var
  Adj:Integer;
  D,N,A:TVector3;
  Best,Angle,Along,Reach:Single;
begin
  D:=WalkUnit(Nodes[Index].Point,Nodes[Other].Point);
  N:=Vector3(-D.Z,0,D.X)*Side;
  Best:=2*Pi;Along:=0;
  for Adj in Nodes[Index].Arm do if Adj<>Other then begin
    A:=WalkUnit(Nodes[Index].Point,Nodes[Adj].Point);
    Angle:=ArcTan2(TVector3.DotProduct(A,N),TVector3.DotProduct(A,D));
    if Angle<=0 then Angle+=2*Pi;
    if Angle>=Best then Continue;
    Best:=Angle;
    Along:=EnsureRange(Cos(Angle*0.5)/Max(0.0001,Sin(Angle*0.5)),-1.8,1.8)
  end;
  Reach:=Nodes[Index].Radius;
  if Outer then Reach+=ParapetWidth;
  Result:=Nodes[Index].Point+(N+D*Along)*Reach
end;
end.

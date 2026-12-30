unit Osm3dJunctionGrades;

{$mode objfpc}{$H+}
{ Construction-time longitudinal profiles. All approaches share a single
  height at their common OSM node. The two levels of a crossing have no
  graph connection. Nothing is serialized or evaluated by the renderer. }
interface

uses Osm3dGeoMath, Osm3dOsmData, Osm3dGeomTerrain, Osm3dGeomRoads,
  Osm3dGeomBridges;

type
  TGradeSample = record Y,Weight,EarthReach,PortalMix:Single;Abutment:Boolean end;
  TGradeLine = array of TGradeSample;
  TJunctionGrades = array of TGradeLine;

function BuildJunctionGrades(const Roads:TRoadCenterlineSegArray;
  var Bridges:TBridgeSpecArray;Dataset:TOSMDataset;
  Terrain:TTerrainSampler;Projection:TLocalProjection):TJunctionGrades;overload;
function BuildJunctionGrades(const Roads:TRoadCenterlineSegArray;
  var Bridges:TBridgeSpecArray;Dataset:TOSMDataset;
  Terrain:TTerrainSampler;Projection:TLocalProjection;
  var PortalRamps:TTunnelApproachSegArray):TJunctionGrades;overload;
function JunctionHeight(const Grades:TJunctionGrades;Segment:Integer;
  T,NaturalY:Single):Single;inline;

{ Sample both values at one station. Along the extension at a joined
  end, continue the tangent but hold the portal influence at the end. }
function JunctionProfile(const Grades:TJunctionGrades;Segment:Integer;
  T,NaturalY:Single;out Portal:Single):Single;inline;
function PortalGradeWeight(LevelGap,Distance,Core,PortalA,PortalB:Single):Single;inline;

implementation

uses Math, Generics.Collections, Osm3dGroundComposite, Osm3dVehicleData, Osm3dGenerationProgress,
  Osm3dRoadSurface, Osm3dBridgeWalkways;

function JunctionHeight(const Grades:TJunctionGrades;Segment:Integer;
  T,NaturalY:Single):Single;
var Portal:Single;
begin
  Result:=JunctionProfile(Grades,Segment,T,NaturalY,Portal)
end;

function PortalGradeWeight(LevelGap,Distance,Core,PortalA,PortalB:Single):Single;
var Gap:Single;
begin
  { A cut must neither pull the upper roadway down nor let it fill the
    ramp. The influence belongs to the pair and is applied only once.
    Preserve the normal blend at level junctions and beyond the shoulder. }
  Gap:=EnsureRange((Abs(LevelGap)-1.0-0.11*Distance)*0.65,0.0,1.0);
  Result:=1-Max(PortalA,PortalB)*Core*Gap*Gap*(3-2*Gap)
end;

function JunctionProfile(const Grades:TJunctionGrades;Segment:Integer;
  T,NaturalY:Single;out Portal:Single):Single;
var A,B:Integer;P,Q:TGradeSample;
begin
  Portal:=0;
  Result:=NaturalY;
  if (Segment<0) or (Segment>High(Grades)) or (Length(Grades[Segment])<2) then Exit;
  B:=High(Grades[Segment]);T:=T*B;
  A:=EnsureRange(Trunc(T),0,B-1);T-=A;
  P:=Grades[Segment][A];Q:=Grades[Segment][A+1];
  if T<0 then Portal:=P.PortalMix else if T>1 then Portal:=Q.PortalMix
  else Portal:=P.PortalMix*(1-T)+Q.PortalMix*T;
  if (T<0) or (T>1) then begin
    if (P.Weight<1) or (Q.Weight<1) or (P.Abutment and (T<0)) or
       (Q.Abutment and (T>1)) then T:=EnsureRange(T,0.0,1.0)
    else if T<0 then Exit(P.Y+EnsureRange(T*(Q.Y-P.Y),-0.60,0.60))
    else Exit(Q.Y+EnsureRange((T-1)*(Q.Y-P.Y),-0.60,0.60))
  end;
  Result+=P.Weight*(P.Y-NaturalY)*(1-T)+Q.Weight*(Q.Y-NaturalY)*T
end;

function BuildJunctionGrades(const Roads:TRoadCenterlineSegArray;
  var Bridges:TBridgeSpecArray;Dataset:TOSMDataset;
  Terrain:TTerrainSampler;Projection:TLocalProjection):TJunctionGrades;
var Empty:TTunnelApproachSegArray;
begin
  Empty:=nil;
  Result:=BuildJunctionGrades(Roads,Bridges,Dataset,Terrain,Projection,Empty)
end;

function BuildJunctionGrades(const Roads:TRoadCenterlineSegArray;
  var Bridges:TBridgeSpecArray;Dataset:TOSMDataset;
  Terrain:TTerrainSampler;Projection:TLocalProjection;
  var PortalRamps:TTunnelApproachSegArray):TJunctionGrades;
const
  StepM=5.0;
  FadeM=68.0;
  LowerRoadMarginM=4.0;
  DeckEdgeMarginM=0.15;
  { Stay inside the common tile halo. Allow the last stretch of a long
    embankment a little more grade than a slip road carrying a bend. }
  ApproachM=210.0;
  InfiniteH=1e6;
type
  TStation=record
    X,Z,Reach,Raw,Target,NextY,HighCone,LowCone,FloorY,CeilingY:Single;
    FloorRise,CeilingRise,LocalTop,BankRun:Single;
    Head,Curb:Integer;
    FanStarts,FanEnds:Byte;
    Pinned,Queued,Motor,Service,FromPortal,WalkLanding:Boolean
  end;
  TWalkTip=record
    Deck,EndIdx,Walk,A,B:Integer;
    Along,Run:Single
  end;
  TCurb=record
    Walk,A,B:Integer;
    Along,Distance:Single;
    Owner:Int64
  end;
  TArc=record Dest,Next:Integer;Run,Rise,HardRise:Single;Side,Walking:Boolean end;
  TApproachPoint=record Node,Layer:Integer;Half:Single end;
  TApproachEdge=record
    Edge,Dir:TXZ;Y:Single;Owner:Int64;
    JoinedTaper:Boolean;
    Points:array of TApproachPoint
  end;
  TLine=record
    First,Steps:Integer;Radius,Grade,Allowed:Single;
    ForkA,ForkB:Int64;
    Slip,Service,Sidewalk,ShoreCrossing,WideOneWay:Boolean
  end;
var
  Lines:array of TLine;
  Stations:array of TStation;
  Arcs:array of TArc;
  Curbs:array of TCurb;
  Tips:array of TWalkTip;
  Approaches:array of TApproachEdge;
  CurbCount:Integer;
  Queue,Index:array of Integer;
  Nodes:specialize TDictionary<Int64,Integer>;
  I,K,N,M,A,B,Count,ArcCount,NodeCount,QHead,QTail,Pending,Iteration:Integer;
  WideCount:Integer;
  PreviousWay,NodeId:Int64;Way:TOSMWay;Kind,Join:string;
  Need,Link,Ring,Stairs,Changed,IsSidewalk,IsCrossing:Boolean;
  D,T,Run,Weight,Sum,Blend,Limit:Single;

  function AddStation(X,Z:Single;Endpoint:Boolean;NodeId:Int64):Integer;
  var Key:Int64;
  begin
    if Endpoint then begin
      { Equal positions alone do not connect two levels. Preserve real
        OSM node ids, reserving negative keys for synthetic endpoints. }
      if NodeId>0 then Key:=NodeId
      else Key:=Low(Int64) or (Int64(Cardinal(Round(X*8)) and $7FFFFFFF) shl 32)
        or Cardinal(Round(Z*8));
      if Nodes.TryGetValue(Key,Result) then Exit;
      Nodes.Add(Key,NodeCount)
    end;
    Result:=NodeCount;Inc(NodeCount);
    with Stations[Result] do begin
      Head:=-1;FloorY:=-InfiniteH;CeilingY:=InfiniteH
    end;
    Stations[Result].X:=X;Stations[Result].Z:=Z
  end;

  procedure Connect(U,V:Integer;LengthM,Slope,HardGrade:Single;Across:Boolean=False;
    Footway:Boolean=False);
  begin
    if ArcCount>=Length(Arcs) then SetLength(Arcs,ArcCount+Max(128,ArcCount div 3));
    with Arcs[ArcCount] do begin
      Dest:=V;Next:=Stations[U].Head;Run:=LengthM;Rise:=LengthM*Slope;
      HardRise:=LengthM*HardGrade;Side:=Across;Walking:=Footway
    end;
    Stations[U].Head:=ArcCount;Inc(ArcCount)
  end;

  procedure Enqueue(Node:Integer);inline;
  begin
    if Stations[Node].Queued then Exit;
    Stations[Node].Queued:=True;Queue[QTail]:=Node;
    Inc(QTail);if QTail=NodeCount then QTail:=0;Inc(Pending)
  end;
  function Take:Integer;inline;
  begin
    Result:=Queue[QHead];Stations[Result].Queued:=False;
    Inc(QHead);if QHead=NodeCount then QHead:=0;Dec(Pending)
  end;

  { An exit and the main carriageway can share pavement for many tens
    of metres. Match grade across their overlapping strips, including the
    longitudinal offset to the nearest sample. These links constrain the
    geometric profile only. They never enter routing or expand reach. }
  procedure MatchPavements(LocateMedians:Boolean);
  const Cell=24;
  type
    TMark=record Line,Node,Next:Integer;DX,DZ,Half:Single end;
  var
    Mark:array of TMark;
    Median,Merge:Boolean;
    Cells:specialize TDictionary<Int64,Integer>;
    G,H,Point,S,J,U,V,Other,CX,CZ,X,Z,Best:Integer;
    R,Dist,Dot,Side,Along,Allow,BestD,BestRun,BestSlope:Single;
    Id:Int64;
    function Key(A,B:Integer):Int64;inline;
    begin
      Result:=(Int64(A) shl 32) or Cardinal(B)
    end;
    { At a shallow fork, paving rounds off the tip of the gore. Its
      outside edge can be well beyond either nominal half width. Extend
      the transverse support only where BOTH branches leave the same
      mapped node. Parallel carriageways can have independent levels. }
    function SharedFlare: Boolean;
    var N:Int64;
    begin
      Result:=False;
      with Roads[J].Traffic do begin
        if (NodeA>0) and ((NodeA=Roads[Other].Traffic.NodeA) or
                          (NodeA=Roads[Other].Traffic.NodeB)) then N:=NodeA
        else if (NodeB>0) and ((NodeB=Roads[Other].Traffic.NodeA) or
                               (NodeB=Roads[Other].Traffic.NodeB)) then N:=NodeB
        else Exit
      end;
      with Roads[J] do if N=Traffic.NodeA then
        Result:=Sqr(Stations[U].X-X0)+Sqr(Stations[U].Z-Z0)<=Sqr(36)
      else
        Result:=Sqr(Stations[U].X-X1)+Sqr(Stations[U].Z-Z1)<=Sqr(36)
    end;
    { Walks sharing the margin of a parallel graded road must not
      follow the steep cut across their width. Project onto the real
      segment between stations. Never couple levels or stair flights.
      The relationship is one-way and is kept out of the street graph. }
    procedure LinkWalk(L:Integer);
    var
      W,MP,Node,Src,Dest,Ix,NearX,NearZ,CellX,CellZ,P0,MC:Integer;
      UX,UZ,Dx,Dz,Len,Cosine,DotP,Sq,Gap,AlongF,HalfW:Single;
    begin
      with Roads[L] do begin
        UX:=X1-X0;UZ:=Z1-Z0;Len:=Hypot(UX,UZ);
        UX/=Len;UZ/=Len
      end;
      for W:=0 to Lines[L].Steps do begin
        Node:=Index[Lines[L].First+W];
        if Stations[Node].Motor or Stations[Node].Pinned then Continue;
        HalfW:=RoadWidthAt(Roads[L].Surface,Roads[L].Width,W/Lines[L].Steps)*0.5;
        NearX:=Floor(Stations[Node].X/Cell);
        NearZ:=Floor(Stations[Node].Z/Cell);
        for CellX:=NearX-1 to NearX+1 do for CellZ:=NearZ-1 to NearZ+1 do begin
          if not Cells.TryGetValue(Key(CellX,CellZ),MP) then Continue;
          while MP>=0 do begin
            Ix:=MP;MP:=Mark[Ix].Next;
            MC:=Mark[Ix].Line;
            if Roads[L].Traffic.Layer<>Roads[MC].Traffic.Layer then Continue;
            Cosine:=Abs(UX*Mark[Ix].DX+UZ*Mark[Ix].DZ);
            if Cosine<0.955 then Continue;
            Src:=Mark[Ix].Node;
            Dx:=Stations[Node].X-Stations[Src].X;
            Dz:=Stations[Node].Z-Stations[Src].Z;
            if Abs(Dx*Mark[Ix].DX+Dz*Mark[Ix].DZ)>StepM*0.53 then Continue;
            Gap:=Abs(Dx*Mark[Ix].DZ-Dz*Mark[Ix].DX)-Mark[Ix].Half;
            if Gap< -0.2 then Continue;
            { An explicit sidewalk beside a waterside crossing can be
              separated from the curb by a narrow strip of grass. }
            if (Gap>HalfW+0.12) and not (Lines[L].Sidewalk and
               (Stations[Node].BankRun>0) and (Gap<=HalfW+1.35)) then Continue;
            with Roads[MC] do begin
              DotP:=(Stations[Node].X-X0)*(X1-X0)+(Stations[Node].Z-Z0)*(Z1-Z0);
              Sq:=Sqr(X1-X0)+Sqr(Z1-Z0)
            end;
            if (DotP<0) or (DotP>Sq) then Continue;
            AlongF:=Lines[MC].Steps*DotP/Sq;
            P0:=Min(Trunc(AlongF),Lines[MC].Steps-1);AlongF-=P0;
            Src:=Index[Lines[MC].First+P0];Dest:=Index[Lines[MC].First+P0+1];
            if (Stations[Src].Reach<StepM) or (Stations[Dest].Reach<StepM) or
               Stations[Src].FromPortal or Stations[Dest].FromPortal then Continue;
            P0:=Stations[Node].Curb-1;
            if P0<0 then begin
              if CurbCount=Length(Curbs) then SetLength(Curbs,2*CurbCount+64);
              P0:=CurbCount;Inc(CurbCount);Stations[Node].Curb:=CurbCount
            end else if (Gap>Curbs[P0].Distance) or
               ((Gap=Curbs[P0].Distance) and (Roads[MC].WayId>=Curbs[P0].Owner)) then Continue;
            with Curbs[P0] do begin
              Walk:=Node;A:=Src;B:=Dest;Along:=AlongF;Distance:=Gap;Owner:=Roads[MC].WayId
            end
          end
        end
      end
    end;
  begin
    CurbCount:=0;
    if LocateMedians then SetLength(Mark,WideCount) else SetLength(Mark,Count);
    H:=0;
    Cells:=specialize TDictionary<Int64,Integer>.Create;
    try
      for G:=0 to High(Lines) do with Roads[G] do begin
        if (Lines[G].Steps=0) or ((Traffic.Flags and TRAFFIC_MOTOR)=0) or
           (LocateMedians and not Lines[G].WideOneWay) then Continue;
        R:=Hypot(X1-X0,Z1-Z0);
        for Point:=0 to Lines[G].Steps do begin
          S:=Index[Lines[G].First+Point];
          if (not LocateMedians and (Stations[S].Reach<=0)) or Stations[S].Pinned then Continue;
          Id:=Key(Floor(Stations[S].X/Cell),Floor(Stations[S].Z/Cell));
          if not Cells.TryGetValue(Id,J) then J:=-1;
          Mark[H].Line:=G;Mark[H].Node:=S;Mark[H].Next:=J;
          Mark[H].DX:=(X1-X0)/R;Mark[H].DZ:=(Z1-Z0)/R;
          Mark[H].Half:=RoadWidthAt(Surface,Width,Point/Lines[G].Steps)*0.5;
          Cells.AddOrSetValue(Id,H);Inc(H)
        end
      end;
      if H=0 then Exit;
      if not LocateMedians then for G:=0 to High(Lines) do if (Lines[G].Steps>0) and
        ((Roads[G].Traffic.Flags and TRAFFIC_MOTOR)=0) and
        (Lines[G].Grade<0.2) and (Roads[G].Width<=5) then LinkWalk(G);
      for G:=0 to H-1 do begin
        J:=Mark[G].Line;
        { Wide one-way carriageways can share a carved edge. Keep these
          transverse constraints out of routing and never join road levels. }
        Median:=not Lines[J].Slip;
        if Median and ((Mark[G].Half<3.6) or Lines[J].Service or
          Stations[Mark[G].Node].FromPortal) then Continue;
        U:=Mark[G].Node;
        CX:=Floor(Stations[U].X/Cell);CZ:=Floor(Stations[U].Z/Cell);
        Best:=-1;BestD:=1e6;BestRun:=1;BestSlope:=0;
        for Z:=CZ-1 to CZ+1 do for X:=CX-1 to CX+1 do
          if Cells.TryGetValue(Key(X,Z),Point) then
          while Point>=0 do begin
            S:=Point;Point:=Mark[S].Next;
            Other:=Mark[S].Line;V:=Mark[S].Node;
            if (U=V) or (Roads[J].WayId=Roads[Other].WayId) or
               (Roads[J].Traffic.Layer<>Roads[Other].Traffic.Layer) or
               (Lines[Other].Slip and (Roads[J].WayId>Roads[Other].WayId)) then Continue;
            Dot:=Mark[G].DX*Mark[S].DX+Mark[G].DZ*Mark[S].DZ;
            if LocateMedians and (Dot> -0.965) then Continue;
          { A shallow same-direction merge can run across several OSM
            segments. Its two profiles must meet at the beginning of the
            shared pavement, not at the last node of the taper. Require
            a real common fork of the two ways: parallel service lanes
            and separated grades remain independent. }
          Merge:=Median and (Dot>0.985) and
            (((Lines[J].ForkA>0) and (Lines[J].ForkA=Lines[Other].ForkA)) or
             ((Lines[J].ForkB>0) and (Lines[J].ForkB=Lines[Other].ForkB)));
          if Median and (((Dot> -0.965) and not Merge) or Lines[Other].Slip or Lines[Other].Service or
             (Mark[S].Half<3.6) or Stations[V].FromPortal or
             (Roads[J].WayId>Roads[Other].WayId)) then Continue;
          Dot:=Abs(Dot);
            if Dot<0.82 then Continue;
            R:=Stations[V].X-Stations[U].X;Dist:=Stations[V].Z-Stations[U].Z;
            Along:=Abs(R*Mark[S].DX+Dist*Mark[S].DZ);
            Side:=Abs(Dist*Mark[S].DX-R*Mark[S].DZ);
            if Along>StepM*0.53 then Continue;
            if Median then begin
            if (Side>Mark[S].Half+Mark[G].Half+0.20) or
               (not Merge and (Side<0.44*(Mark[S].Half+Mark[G].Half))) then Continue
          end else if Side>Mark[S].Half+Mark[G].Half then begin
              if (Side>Mark[S].Half+Mark[G].Half+3.6) or not SharedFlare then Continue
            end;
            Dist:=Sqr(R)+Sqr(Dist);
            if Dist>=BestD then Continue;
            if Median then Allow:=0.004*Side+0.07*Along
          else Allow:=0.025*Side+0.07*Along;
            BestD:=Dist;BestRun:=Max(0.5,Sqrt(Dist));Best:=V;
            BestSlope:=Max(0.005,Allow/BestRun)
          end;
        if Best>=0 then begin
          if LocateMedians then begin
            { Only the touching, opposing ribbons need a common grade.
              Seed both before propagation. Roads that merely run nearby,
              including parallel service lanes, keep their original bed. }
            Stations[U].Reach:=Max(Stations[U].Reach,FadeM+2*StepM);
            Stations[Best].Reach:=Max(Stations[Best].Reach,FadeM+2*StepM);
            Need:=True;
            Continue;
          end;
          Connect(U,Best,BestRun,BestSlope,BestSlope,True);
          Connect(Best,U,BestRun,BestSlope,BestSlope,True)
        end
      end
    finally Cells.Free end
  end;

  { A mapped walk can extend a few metres beyond its motor deck.
    Get the road profile at the curb, only on the owner's continuation.
    Ignore unrelated roads beneath or beside the bridge. }
  function LinkWalkTip(Id,E,V:Integer;const Span:TBridgeSpec):Boolean;
  var Tip:TWalkTip;R,C,J,K:Integer;Owner:Int64;
      X,Z,Dx,Dz,U,W,L,Run,T,Gap,Cost,Best:Double;
  begin
    Result:=False;
    Owner:=Span.WalkApproach[E];
    if (Owner<=0) or (Length(Span.Center)<3) or
       (Length(Span.CurbEdge)<>Length(Span.Center)) then Exit;
    C:=E*High(Span.Center);
    X:=Span.CurbEdge[C].X;Z:=Span.CurbEdge[C].Z;
    Dx:=X-Span.CurbEdge[C+1-2*E].X;Dz:=Z-Span.CurbEdge[C+1-2*E].Z;
    Run:=Hypot(Dx,Dz);
    if Run<0.7 then Exit;
    Best:=InfiniteH;
    for R:=0 to High(Roads) do with Roads[R] do begin
      if (Lines[R].Steps<1) or ((WayId<>Owner) and (RibbonId<>Owner)) or
         ((Traffic.Flags and TRAFFIC_MOTOR)=0) then Continue;
      U:=X1-X0;W:=Z1-Z0;L:=Hypot(U,W);
      if (L<0.05) or (Abs(Dx*U+Dz*W)<0.80*Run*L) then Continue;
      T:=((X-X0)*U+(Z-Z0)*W)/L;
      { In a bend, projecting a point on the outside curb can overshoot
        the last centreline station of a short approach. Continue its
        grade for at most half a sample. Never jump onto the next fork. }
      if (T< -0.5*StepM) or (T>L+0.5*StepM) then Continue;
      Gap:=Abs((X-X0)*W-(Z-Z0)*U)/L;
      Cost:=Abs(Gap-0.5*RoadWidthAt(Surface,Width,EnsureRange(T/L,0.0,1.0)));
      if Cost>2.5 then Continue;
      Cost+=Max(0.0,Max(-T,T-L));
      if Cost>=Best then Continue;
      Best:=Cost;T:=T/L*Lines[R].Steps;
      J:=EnsureRange(Trunc(T),0,Lines[R].Steps-1);K:=Lines[R].First+J;
      Tip.A:=Index[K];Tip.B:=Index[K+1];Tip.Along:=T-J
    end;
    if Best>=InfiniteH then Exit;
    Tip.Deck:=Id;Tip.EndIdx:=C;Tip.Walk:=V;Tip.Run:=Run;
    SetLength(Tips,Length(Tips)+1);Tips[High(Tips)]:=Tip;
    Stations[V].Reach:=Max(Stations[V].Reach,ApproachM);
    Result:=True
  end;

  { Resolve the dependency in one direction, after the motor profile is
    final. The deck joint and the continuing walk must share one height. }
  procedure GradeWalkTip(const Tip:TWalkTip);
  var H,Base,Limit:Single;
  begin
    with Tip,Bridges[Deck] do begin
      if EndIdx=0 then Base:=CenterY[1] else Base:=CenterY[EndIdx-1];
      H:=CenterY[EndIdx];
      if (Stations[A].Reach>=StepM) and (Stations[B].Reach>=StepM) then begin
        Limit:=0.12*Run;
        H:=EnsureRange(Stations[A].Target*(1-Along)+Stations[B].Target*Along+
          WalkLift,Base-Limit,Base+Limit)
      end;
      with Stations[Walk] do begin
        if Pinned then H:=Target;
        Target:=H;HighCone:=H;LowCone:=H;FloorY:=H;CeilingY:=H;Pinned:=True
      end;
      Enqueue(Walk);
      CenterY[EndIdx]:=H;
      MeasureWalkway(Bridges[Deck])
    end
  end;

  { Carriageway grades have now been solved. Use those heights as
    boundary conditions for the adjacent walks. A transverse link to a
    parallel walk must absorb its rise along the path, not across the
    landing. The two envelopes cannot propagate through a road or deck. }
  procedure GradeWalkMargins;
  var C,U,V,J:Integer;Lo,Hi,Y:Single;Dirty:Boolean;
  begin
    if (CurbCount=0) and (Length(Tips)=0) then Exit;
    for U:=0 to NodeCount-1 do with Stations[U] do begin
      HighCone:=-InfiniteH;LowCone:=InfiniteH;
    end;
    for C:=0 to CurbCount-1 do with Curbs[C] do begin
      Y:=Stations[A].Target*(1-Along)+Stations[B].Target*Along;
      with Stations[Walk] do begin
        if (FloorY>Y+0.08) or (CeilingY<Y-0.08) then Continue;
        HighCone:=Y;LowCone:=Y
      end;
      Enqueue(Walk)
    end;
    for C:=0 to High(Tips) do GradeWalkTip(Tips[C]);
    while Pending>0 do begin
      U:=Take;J:=Stations[U].Head;
      while J>=0 do begin
        V:=Arcs[J].Dest;
        if Arcs[J].Walking and (Arcs[J].Rise<0.2*Arcs[J].Run) then
          with Stations[V] do if not (Pinned or Motor) and (Curb=0) then begin
            Dirty:=False;
            Lo:=Stations[U].HighCone-Arcs[J].Rise;
            Hi:=Stations[U].LowCone+Arcs[J].Rise;
            if (Lo>HighCone) or (Hi<LowCone) then begin
              if (Reach<=0) and (LowCone=InfiniteH) then begin
                Raw:=Terrain.SampleAtXZ(Projection,X,Z);Target:=Raw
              end;
              if Lo>HighCone then begin HighCone:=Lo;Dirty:=True end;
              if Hi<LowCone then begin LowCone:=Hi;Dirty:=True end;
              if Dirty and ((HighCone>Target-0.8) or (LowCone<Target+0.8)) then Enqueue(V)
            end
          end;
        J:=Arcs[J].Next
      end
    end;
    for U:=0 to NodeCount-1 do with Stations[U] do if (LowCone<InfiniteH) and
      (FloorY<=CeilingY) then begin
      if HighCone<=LowCone then Y:=EnsureRange(Target,HighCone,LowCone)
      else Y:=0.5*(HighCone+LowCone);
      Y:=EnsureRange(Y,FloorY,CeilingY);
      if (Curb>0) or (Abs(Target-Y)>0.001) then begin
        Reach:=Max(Reach,StepM);
        Target:=Y
      end
    end
  end;

  { A straight trench aimed along the last tunnel segment misses a
    bending approach. Attach its height to the shared motor node instead.
    No spatial guesses at overpasses. Unknown or measured ramps keep the
    explicit trench. Only remove the straight fallback if the node bound. }
  procedure AttachPortals;
  var R,Used,V:Integer;Id:Int64;X,Z,H:Single;Attached:Boolean;
  begin
    Used:=0;
    for R:=0 to High(PortalRamps) do begin
      Attached:=False;
      with PortalRamps[R] do begin
        if Seg.Traffic.NodeA>0 then begin Id:=Seg.Traffic.NodeA;X:=Seg.X0;Z:=Seg.Z0;H:=H0 end
        else begin Id:=Seg.Traffic.NodeB;X:=Seg.X1;Z:=Seg.Z1;H:=H1 end
      end;
      if (Id>0) and Nodes.TryGetValue(Id,V) and
         (Stations[V].Motor or Stations[V].Service) and
         (Sqr(Stations[V].X-X)+Sqr(Stations[V].Z-Z)<Sqr(0.75)) then
        with Stations[V] do begin
          Reach:=Max(Reach,ApproachM);
          FloorY:=H;CeilingY:=H;Pinned:=True;Attached:=True;FromPortal:=True
        end;
      if not Attached then begin
        if Used<>R then PortalRamps[Used]:=PortalRamps[R];
        Inc(Used)
      end
    end;
    SetLength(PortalRamps,Used)
  end;

  { Bind the ends of the attached walk, not every OSM split along it.
    Use the original walk node even if the offset edge has moved a metre
    or two. The approach is shared with the actual pedestrian crossing. }
  procedure AttachSidewalk(Id:Integer;const Span:TBridgeSpec);
  var E,V:Integer;H:Single;
  begin
    if (Span.CurbSign=0) or ((Span.BankWidth<=0) and not Span.SharedLanding) or
       ((Span.BridgeName='') and not Span.SharedLanding) or
       (Length(Span.CenterY)<2) then Exit;
    for E:=0 to 1 do begin
      if Span.EndNodes[E]<=0 then Continue;
      if (Span.WalkOpening[E]<=0) and (((E=0) and (Span.ApprStartWayId=0)) or
         ((E=1) and (Span.ApprEndWayId=0))) then Continue;
      if Nodes.TryGetValue(Span.EndNodes[E],V) then with Stations[V] do
        if not Motor and not Pinned then begin
          if Span.WalkOpening[E]>0 then begin
            H:=Span.WalkHeight[E];WalkLanding:=True
          end
          else if LinkWalkTip(Id,E,V,Span) then Continue
          else H:=Span.CenterY[E*High(Span.CenterY)];
          if Span.SharedLanding then begin
            BankRun:=110;
            WalkLanding:=True
          end;
          Reach:=Max(Reach,ApproachM);FloorY:=H;CeilingY:=H;Pinned:=True
        end
    end
  end;

  function RoadBank(const Span:TBridgeSpec):Boolean;inline;
  begin
    Result:=Span.BankSpan and (Span.BankWidth>0) and not (Span.ExplicitDetails or
      Span.WeldJoints or Span.DryBanks) and (Span.CurbSign=0) and
      (Length(Span.CenterY)>=2) and (Span.Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE])
  end;

  { A road running along a quay often meets the bridge through a short
    surface link. Carry the dry landing grade through the actual shared
    nodes. There is no underpass or clearance ceiling on the bank road. }
  procedure AttachBank(const Span:TBridgeSpec);
  var E,V:Integer;H:Single;
  begin
    if not RoadBank(Span) then Exit;
    for E:=0 to 1 do begin
      if (Span.EndNodes[E]<=0) or not Nodes.TryGetValue(Span.EndNodes[E],V) then Continue;
      with Stations[V] do begin
        if Pinned or not Motor then Continue;
        if Sqr(X-Span.BankNode[E].X)+Sqr(Z-Span.BankNode[E].Z)>1 then Continue;
        H:=Span.CenterY[E*High(Span.CenterY)];
        BankRun:=110;Reach:=Max(Reach,BankRun);FloorY:=H;CeilingY:=H;Pinned:=True
      end
    end
  end;

  { The bank falloff belongs to the terrain. A paved road turning along
    the river must keep its dry elevation through the junction. Follow
    motor arcs from the span and ordinary pedestrian arcs from attached
    walks. Stop at steps, preserve mapped water and fade on both the
    network and the last part of the shore transition. }
  function RoadBed(const P:TStation):Single;
  var WaterY,W,Land,F:Single;LL:TLatLon;
  begin
    Result:=Terrain.SampleAtXZ(Projection,P.X,P.Z);
    if (P.BankRun<=0) or (Terrain.WaterLevels=nil) then Exit;
    if not Terrain.WaterLevels.TargetAt(P.X,P.Z,WaterY,W) or (W<=0) or (W>=1) then Exit;
    LL:=Projection.Unproject(P.X,P.Z);
    Land:=Terrain.SampleOnLand(LL);
    if Terrain.RoadHeights<>nil then Land:=Terrain.RoadHeights.ApplyGeo(LL,Land);
    if (Land<=Result) or (Land<WaterY+0.4) then Exit;
    F:=Min(1.0,Min(P.BankRun/FadeM,(1.0-W)*4.0));
    Result+=F*F*(3-2*F)*(Land-Result)
  end;

  { A mapped zebra is also an at-grade link from a quay street to
    its footpath. Require contact with the shoreline blend and a real
    shared motor node. A footbridge above the street, a ferry and two
    unrelated ribbons cannot seed a dry bank through proximity. }
  function InShoreline(X,Z:Single):Boolean;
  var WaterY,W:Single;
  begin
    Result:=(Terrain.WaterLevels<>nil) and
      Terrain.WaterLevels.TargetAt(X,Z,WaterY,W) and (W>0.01) and (W<1)
  end;

  procedure AttachCrossings;
  var L,S,U,V:Integer;
  begin
    for L:=0 to High(Lines) do with Lines[L] do if ShoreCrossing and (Steps>0) then begin
      U:=Index[First];V:=Index[First+Steps];
      if not (Stations[U].Motor or Stations[V].Motor) then Continue;
      for S:=First to First+Steps do with Stations[Index[S]] do begin
        Reach:=Max(Reach,110);
        if not (Pinned or FromPortal) then BankRun:=Max(BankRun,95)
      end
    end
  end;

  { Two road ribbons can reach the same open fork on a bridge through
    different OSM nodes. Match the elevations of the overlapping approach
    strips across the join, never joining their routing nodes. }
  procedure LimitJoinedGrade(const A:TApproachEdge;V:Integer);
  var Along,Delta:Single;
  begin
    { Match the horizontal tangent of one deck at its common landing.
      Keep the two grade envelopes independent of the opposite direction
      and never constrain an unmatched ramp or a different road layer. }
    with Stations[V] do begin
      if Pinned or FromPortal or not Motor then Exit;
      Along:=(X-A.Edge.X)*A.Dir.X+(Z-A.Edge.Z)*A.Dir.Z;
      Delta:=0.00028*Sqr(Along);
      if (FloorY>A.Y+Delta) or (CeilingY<A.Y-Delta) then Exit;
      FloorY:=Max(FloorY,A.Y-Delta);CeilingY:=Min(CeilingY,A.Y+Delta)
    end
  end;

  procedure JoinApproach(const A:TApproachEdge);
  var I,J,K,U,V:Integer;DX,DZ,Across,Along,Run,Slope:Single;
  begin
    if Length(A.Points)=0 then Exit;
    for K:=0 to High(Approaches) do with Approaches[K] do begin
      if (A.Owner=Owner) or (Abs(A.Y-Y)>0.05) or
        (Sqr(A.Edge.X-Edge.X)+Sqr(A.Edge.Z-Edge.Z)>Sqr(0.08)) or
        (A.Dir.X*Dir.X+A.Dir.Z*Dir.Z<0.98) then Continue;
      for I:=0 to High(A.Points) do for J:=0 to High(Points) do begin
        U:=A.Points[I].Node;V:=Points[J].Node;
        if (U=V) or (A.Points[I].Layer<>Points[J].Layer) or
          Stations[U].Pinned or Stations[V].Pinned then Continue;
        DX:=Stations[U].X-Stations[V].X;DZ:=Stations[U].Z-Stations[V].Z;
        Across:=Abs(DX*Dir.Z-DZ*Dir.X);Along:=Abs(DX*Dir.X+DZ*Dir.Z);
        if (Along>StepM*0.55) or (Across>A.Points[I].Half+Points[J].Half+StepM*0.5) then Continue;
        if A.JoinedTaper or JoinedTaper then begin
          LimitJoinedGrade(A,U);LimitJoinedGrade(Approaches[K],V)
        end;
        Run:=Max(0.5,Hypot(DX,DZ));
        Slope:=Max(0.002,(0.003*Across+0.02*Along)/Run);
        Connect(U,V,Run,Slope,Slope,True);
        Connect(V,U,Run,Slope,Slope,True)
      end
    end;
    K:=Length(Approaches);SetLength(Approaches,K+1);Approaches[K]:=A
  end;

  procedure ApproachSamples(var A:TApproachEdge;Line:Integer);
  const MergeRun=30.0;
  var I,K,V:Integer;X,Z,Along,Side,Len:Double;
  begin
    if A.Owner=0 then Exit;
    with Roads[Line] do begin
      if (Traffic.Flags and TRAFFIC_MOTOR)=0 then Exit;
      Len:=Hypot(X1-X0,Z1-Z0);
      if Abs((X1-X0)*A.Dir.X+(Z1-Z0)*A.Dir.Z)<0.74*Len then Exit;
      for I:=0 to Lines[Line].Steps do begin
        V:=Index[Lines[Line].First+I];
        X:=Stations[V].X-A.Edge.X;Z:=Stations[V].Z-A.Edge.Z;
        Along:=X*A.Dir.X+Z*A.Dir.Z;Side:=Abs(X*A.Dir.Z-Z*A.Dir.X);
        if (Along<0.15) or (Along>MergeRun) or (Side>Width+StepM) then Continue;
        K:=Length(A.Points);
        if (K>0) and (A.Points[K-1].Node=V) then Continue;
        SetLength(A.Points,K+1);
        A.Points[K].Node:=V;A.Points[K].Layer:=Traffic.Layer;
        A.Points[K].Half:=RoadWidthAt(Surface,Width,I/Lines[Line].Steps)*0.5
      end
    end
  end;


  procedure BindSpan(const Span:TBridgeSpec);
  var E,J,L,V,U,C,EndNode:Integer;Owner:Int64;X,Z,H,Best,DS:Single;
      X0,Z0,X1,Z1,DX,DZ,Len,AX,AZ,Along,Across,Radius,Ceiling:Single;
      LoX,HiX,LoZ,HiZ,RX0,RX1,RZ0,RZ1,Margin,LowAt:Single;
      Distance:array of Double;
      RoadDX,RoadDZ,RunM,SideRadius,CrossAngle,SideCoverage,Side0,Side1,LimitD:Double;
    Approach:TApproachEdge;Mid:TXZ;DeckWidth:Double;Open:Integer;
  begin
    L:=High(Span.Center);
    if not Span.Overpass or (L<1) then Exit;
    { Pin only the two actual abutments. Approach ways may already have
      been combined into ribbons by the horizontal road builder. }
    for E:=0 to 1 do begin
      C:=E*L;X:=Span.Center[C].X;Z:=Span.Center[C].Z;H:=Span.CenterY[C];
      if E=0 then Owner:=Span.ApprStartWayId else Owner:=Span.ApprEndWayId;
      if Owner=0 then Continue;
      Approach:=Default(TApproachEdge);
      if (Length(Span.Sections)=L+1) and (Span.ApproachWidth[E]>0) and
         BridgeEndFrame(Span,C,Mid,Approach.Dir,DeckWidth) and
         (DeckWidth<Span.ApproachWidth[E]-0.20) then begin
        Open:=Span.Sections[C-E].OpenSide;
        if Open<>0 then begin
          Approach.Owner:=Owner;Approach.Y:=H;
          Approach.JoinedTaper:=Span.JoinedTaper[E];
          if Open>0 then Approach.Edge:=Span.Sections[C].Positive
          else Approach.Edge:=Span.Sections[C].Negative
          end
        end;
      Best:=Sqr(1.0);EndNode:=-1;
      for J:=0 to High(Roads) do
        if (Lines[J].Steps>0) and ((Roads[J].WayId=Owner) or
          (Roads[J].RibbonId=Owner)) then begin
          ApproachSamples(Approach,J);
          for U:=0 to 1 do begin
            V:=Index[Lines[J].First+U*Lines[J].Steps];
            DS:=Sqr(X-Stations[V].X)+Sqr(Z-Stations[V].Z);
            if DS<Best then begin Best:=DS;EndNode:=V end
            end
        end;
      if EndNode>=0 then with Stations[EndNode] do begin
        JoinApproach(Approach);
        Reach:=Max(Reach,ApproachM);FloorY:=H;CeilingY:=H;Pinned:=True
      end
    end;
    { Reserve space for the whole lower carriageway and its corners, not
      merely for a single intersection of infinitely thin centerlines. }
    { Reject far roads once per span, not once per 8 m station. }
    LoX:=Span.Center[0].X;HiX:=LoX;LoZ:=Span.Center[0].Z;HiZ:=LoZ;
    SetLength(Distance,L+1);Distance[0]:=0;
    for C:=1 to L do begin
      Distance[C]:=Distance[C-1]+Hypot(Span.Center[C].X-Span.Center[C-1].X,
        Span.Center[C].Z-Span.Center[C-1].Z);
      LoX:=Min(LoX,Span.Center[C].X);HiX:=Max(HiX,Span.Center[C].X);
      LoZ:=Min(LoZ,Span.Center[C].Z);HiZ:=Max(HiZ,Span.Center[C].Z)
    end;
    for J:=0 to High(Roads) do if Lines[J].Steps>0 then begin
      Radius:=Span.Width*0.5+Roads[J].Width*0.5+LowerRoadMarginM;
      Margin:=(Roads[J].Width+StepM)*0.5;
      RX0:=Min(Roads[J].X0,Roads[J].X1)-Radius;
      RX1:=Max(Roads[J].X0,Roads[J].X1)+Radius;
      RZ0:=Min(Roads[J].Z0,Roads[J].Z1)-Radius;
      RZ1:=Max(Roads[J].Z0,Roads[J].Z1)+Radius;
      if (RX0>HiX) or (RX1<LoX) or (RZ0>HiZ) or (RZ1<LoZ) then Continue;
      RoadDX:=Roads[J].X1-Roads[J].X0;RoadDZ:=Roads[J].Z1-Roads[J].Z0;
      RunM:=Hypot(RoadDX,RoadDZ);
      if RunM<0.01 then Continue;
      RoadDX:=RoadDX/RunM;RoadDZ:=RoadDZ/RunM;
      for C:=1 to L do begin
        X0:=Span.Center[C-1].X;Z0:=Span.Center[C-1].Z;
        X1:=Span.Center[C].X;Z1:=Span.Center[C].Z;
        if (RX0>Max(X0,X1)) or (RX1<Min(X0,X1)) or
           (RZ0>Max(Z0,Z1)) or (RZ1<Min(Z0,Z1)) then Continue;
        DX:=X1-X0;DZ:=Z1-Z0;Len:=Hypot(DX,DZ);if Len<0.05 then Continue;
        DX:=DX/Len;DZ:=DZ/Len;
        { A longitudinal safety margin protects the crossing between
          samples. It projects onto the deck normal with the sine of the
          crossing angle. A parallel slip road outside the deck must not
          inherit a full vehicle-height excavation from its neighbour. }
        CrossAngle:=Min(1.0,Abs(RoadDX*DZ-RoadDZ*DX));
        { Lane-width estimates can overlap on parallel carriageways.
          Preserve clearance where axes cross. A mere overlap of painted
          shoulders beside a span is not an underpass. }
        SideCoverage:=Min(1.0,CrossAngle*2.5);
        SideCoverage:=SideCoverage*SideCoverage*(3-2*SideCoverage);
        SideRadius:=Span.Width*0.5+DeckEdgeMarginM+
          (LowerRoadMarginM-DeckEdgeMarginM)*CrossAngle+
          Roads[J].Width*0.5*SideCoverage;
        { The sampling margin belongs only to a real overlap. An access
          road can STOP at a T next to a viaduct. Never project its end
          forward by half the width or dig a trench through the through
          street. Project both ends of the finite strip onto the chord
          normal, including the transverse component of its width. }
        Side0:=(Roads[J].X0-X0)*DZ-(Roads[J].Z0-Z0)*DX;
        Side1:=(Roads[J].X1-X0)*DZ-(Roads[J].Z1-Z0)*DX;
        LimitD:=Span.Width*0.5+DeckEdgeMarginM+Roads[J].Width*0.5*
          Min(SideCoverage,Abs(RoadDX*DX+RoadDZ*DZ));
        if (Min(Side0,Side1)>LimitD) or (Max(Side0,Side1)< -LimitD) then Continue;
        for U:=0 to Lines[J].Steps do begin
          V:=Index[Lines[J].First+U];if Stations[V].Pinned then Continue;
          AX:=Stations[V].X-X0;AZ:=Stations[V].Z-Z0;
          Along:=AX*DX+AZ*DZ;Across:=Abs(AX*DZ-AZ*DX);
          if (Across>SideRadius) or (Along< -Margin) or (Along>Len+Margin) then Continue;
          { A true abutment meets the approach at grade. At an interior
            join the road below can also pass under the next or previous
            section. Include the whole crossing even when its centre lies
            just beyond the joint. Never extrapolate past the actual slab. }
          { Margin can exceed one or several short deck segments. Test the
            actual station on the entire span. A flared approach may overlap
            the penultimate segment's search box but is still at grade. }
          if ((Span.ApprStartWayId<>0) and (Distance[C-1]+Along<2.0)) or
             ((Span.ApprEndWayId<>0) and (Distance[C-1]+Along>Distance[L]-2.0)) then Continue;
          if Span.CenterY[C]>Span.CenterY[C-1] then LowAt:=Along-Margin
          else LowAt:=Along+Margin;
          LowAt:=EnsureRange(LowAt,0,Len);
          Ceiling:=Span.CenterY[C-1]+(Span.CenterY[C]-Span.CenterY[C-1])*LowAt/Len
            -BRIDGE_ROAD_GAP_M;
          with Stations[V] do begin
            { The cut below a bridge needs just as much room to regain
              the hillside as the elevated approaches need to descend. }
            CeilingY:=Min(CeilingY,Ceiling);Reach:=Max(Reach,ApproachM)
          end
        end
      end
    end
  end;
begin
  Result:=nil;Tips:=nil;
  if (Dataset=nil) or (Terrain=nil) or (Projection=nil) or (Length(Roads)=0) then Exit;
  Need:=Length(PortalRamps)>0;Count:=0;WideCount:=0;PreviousWay:=0;Link:=False;Ring:=False;Stairs:=False;
  for I:=0 to High(Bridges) do
    if Bridges[I].Overpass or RoadBank(Bridges[I]) then begin Need:=True;Break end;
  IsSidewalk:=False;IsCrossing:=False;
  SetLength(Lines,Length(Roads));
  for I:=0 to High(Roads) do with Roads[I] do begin
    { A path meeting a raised approach shares its height at the joint. }
    if IsBridge or (Width<0.25) then Continue;
    D:=Hypot(X1-X0,Z1-Z0);
    if (D<0.05) or (D>20000) then Continue;
    if Roads[I].WayId<>PreviousWay then begin
      PreviousWay:=Roads[I].WayId;Way:=Dataset.FindWay(PreviousWay);
      Link:=False;Ring:=False;Stairs:=False;Kind:='';IsSidewalk:=False;IsCrossing:=False;
      if Way<>nil then begin
        Kind:=Way.Tags.GetLower('highway');Join:=Way.Tags.GetLower('junction');
        Stairs:=Kind='steps';
        if Kind='footway' then begin
          IsSidewalk:=Way.Tags.HasKeyValue('footway','sidewalk');
          IsCrossing:=Way.Tags.HasKeyValue('footway','crossing')
        end;
        Link:=(Length(Kind)>5) and (Copy(Kind,Length(Kind)-4,5)='_link');
        Ring:=(Join='roundabout') or (Join='circular')
      end
    end;
    { A stair flight carries the change of level. Applying a walking
      ramp budget here spills its rise into both flat landings. }
    if Stairs then Lines[I].Grade:=0.58
    else if (Traffic.Flags and TRAFFIC_MOTOR)=0 then Lines[I].Grade:=0.110
    else Lines[I].Grade:=0.070;
    if Ring or ((Traffic.Flags and TRAFFIC_ROUNDABOUT)<>0) then begin
      Lines[I].Radius:=82;Lines[I].Grade:=0.028;Need:=True
    end else if Link then begin
      Lines[I].Radius:=110;Lines[I].Grade:=0.064;Need:=True
    end;
    if (Way<>nil) and (Length(Way.NodeRefs)>=2) and (Width>=7.2) and
       ((Traffic.Flags and TRAFFIC_MOTOR)<>0) and not (Ring or Link) and
       (Kind<>'service') and (Traffic.Layer=0) then begin
      Lines[I].WideOneWay:=(Width>=12.5) and Way.Tags.HasKeyValue('oneway','yes');
      Lines[I].ForkA:=Way.NodeRefs[0];
      Lines[I].ForkB:=Way.NodeRefs[High(Way.NodeRefs)]
    end;
    Lines[I].Service:=Kind='service';Lines[I].Sidewalk:=IsSidewalk;
    if IsCrossing and (D<45) and (InShoreline(X0,Z0) or InShoreline(X1,Z1)) then begin
      Lines[I].ShoreCrossing:=True;Need:=True
    end;
    Lines[I].Slip:=Link and ((Traffic.Flags and TRAFFIC_MOTOR)<>0);
    Lines[I].Allowed:=Lines[I].Grade;
    if not (Link or Ring) and ((Traffic.Flags and TRAFFIC_MOTOR)<>0) and
      ((Traffic.Flags and TRAFFIC_ROUNDABOUT)=0) then Lines[I].Allowed:=0.081;
    Lines[I].First:=Count;Lines[I].Steps:=Max(1,Ceil(D/StepM));
    if Count>2000000-Lines[I].Steps-1 then Exit;
    if Lines[I].WideOneWay then Inc(WideCount,Lines[I].Steps+1);
    Inc(Count,Lines[I].Steps+1)
  end;
  if (not Need and (WideCount=0)) or (Count=0) then Exit;
  SetLength(Stations,Count);SetLength(Index,Count);SetLength(Arcs,Count*2);
  NodeCount:=0;ArcCount:=0;
  Nodes:=specialize TDictionary<Int64,Integer>.Create;
  try
    for I:=0 to High(Roads) do if Lines[I].Steps>0 then with Roads[I] do begin
      N:=Lines[I].Steps;Run:=Hypot(X1-X0,Z1-Z0)/N;A:=-1;
      for K:=0 to N do begin
        T:=K/N;
        if K=0 then NodeId:=Traffic.NodeA else NodeId:=Traffic.NodeB;
        B:=AddStation(X0+T*(X1-X0),Z0+T*(Z1-Z0),(K=0) or (K=N),NodeId);
        Index[Lines[I].First+K]:=B;
      if (NodeId>0) and (K=0) and (NodeId=Lines[I].ForkA) and
         (Stations[B].FanStarts<2) then Inc(Stations[B].FanStarts);
      if (NodeId>0) and (K=N) and (NodeId=Lines[I].ForkB) and
         (Stations[B].FanEnds<2) then Inc(Stations[B].FanEnds);
        if (Traffic.Flags and TRAFFIC_MOTOR)<>0 then Stations[B].Motor:=True;
        if Lines[I].Service then Stations[B].Service:=True;
        Stations[B].Reach:=Max(Stations[B].Reach,Lines[I].Radius);
        if (A>=0) and (A<>B) then begin
          Connect(A,B,Run,Lines[I].Grade,Lines[I].Allowed,False,(Traffic.Flags and TRAFFIC_MOTOR)=0);
          Connect(B,A,Run,Lines[I].Grade,Lines[I].Allowed,False,(Traffic.Flags and TRAFFIC_MOTOR)=0)
        end;
        A:=B
      end
    end;
    if WideCount>0 then MatchPavements(True);
    if not Need then Exit;
    AttachPortals;
    AttachCrossings;
    for I:=0 to High(Bridges) do begin
      AttachSidewalk(I,Bridges[I]);AttachBank(Bridges[I])
    end
  finally Nodes.Free end;
  { A transverse access starts on the deck itself. Keep its first
    ordinary walking segment almost level (one station, at most 5 m).
    A real stair starts immediately if explicitly mapped. Bound the
    slope on the two directed edges before propagating the envelopes. }
  for I:=0 to NodeCount-1 do if Stations[I].WalkLanding then begin
    K:=Stations[I].Head;
    while K>=0 do begin
      B:=Arcs[K].Dest;
      if Arcs[K].Walking and (Arcs[K].Rise<0.2*Arcs[K].Run) and
         not (Stations[B].Motor or Stations[B].Pinned) then begin
        Limit:=0.012*Arcs[K].Run;
        Arcs[K].Rise:=Limit;Arcs[K].HardRise:=Limit;
        { Connect emits each pair together, before lateral ties exist. }
        Arcs[K xor 1].Rise:=Limit;Arcs[K xor 1].HardRise:=Limit
      end;
      K:=Arcs[K].Next
    end
  end;
  for I:=0 to High(Bridges) do BindSpan(Bridges[I]);
  SetLength(Queue,NodeCount);QHead:=0;QTail:=0;Pending:=0;
  for I:=0 to NodeCount-1 do if Stations[I].Reach>0 then Enqueue(I);
  { Walk the network. A nearby unrelated road must not inherit the grade
    through spatial proximity alone. }
  for Iteration:=0 to 1 do begin
    if Iteration=1 then begin
      { Give the other arm of a long Y junction its own run-out. Only
        seed real wide forks reached by the original grade graph, once.
        A chain of junctions cannot recursively enlarge the work area. }
      for I:=0 to NodeCount-1 do with Stations[I] do
        if ((FanStarts>1) or (FanEnds>1)) and (Reach>35) and
           (Reach<185) and not (Pinned or FromPortal) then begin
          Reach:=185; Enqueue(I)
        end
    end;
    while Pending>0 do begin
      A:=Take;K:=Stations[A].Head;
      while K>=0 do begin
        B:=Arcs[K].Dest;D:=Stations[A].Reach-Arcs[K].Run;
        if D>Stations[B].Reach then begin Stations[B].Reach:=D;Enqueue(B) end;
        { Keep the walking profile independent of the street. Never feed
          a dry footpath over a stair or back into a lower carriageway. }
        if (Stations[A].BankRun>0) and
           ((not Arcs[K].Walking and Stations[A].Motor and Stations[B].Motor) or
            (Arcs[K].Walking and not Stations[B].Motor and not Stations[A].Motor and
             (Arcs[K].Rise<0.20*Arcs[K].Run))) then begin
          D:=Stations[A].BankRun-Arcs[K].Run;
          if D>Stations[B].BankRun then begin Stations[B].BankRun:=D;Enqueue(B) end
        end;
        K:=Arcs[K].Next
      end
    end;
  end;
  for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
    if I and 511=0 then CheckGenerationCancelled;
    Raw:=RoadBed(Stations[I]);Target:=EnsureRange(Raw,FloorY,CeilingY)
  end;
  MatchPavements(False);
  { Fair short-wavelength DEM noise. Alternating buffers keep the result
    independent of OSM order and traversal direction. }
  for Iteration:=1 to 24 do begin
    for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
      Sum:=Raw;Weight:=1;K:=Head;
      while K>=0 do begin
        B:=Arcs[K].Dest;
        if (Stations[B].Reach>0) and not (Motor and Arcs[K].Walking) then begin
          Blend:=20/Max(0.5,Arcs[K].Run);
          Sum+=Stations[B].Target*Blend;Weight+=Blend
        end;
        K:=Arcs[K].Next
      end;
      NextY:=EnsureRange(Sum/Weight,FloorY,CeilingY)
    end;
    for I:=0 to NodeCount-1 do if Stations[I].Reach>0 then Stations[I].Target:=Stations[I].NextY
  end;
  { The upper and lower slope envelopes are continuous over every merge.
    Hard abutments and clearance ceilings propagate on the same graph. }
  for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
    HighCone:=Target;LowCone:=Target;
    LocalTop:=CeilingY;
    Enqueue(I)
  end;
  while Pending>0 do begin
    A:=Take;K:=Stations[A].Head;
    while K>=0 do begin
      B:=Arcs[K].Dest;Limit:=Arcs[K].Rise;
      { A footpath can share a crossing node with the carriageway.
        Follow the carriageway there. Do not let a shorter walk between
        levels act as an extra grade constraint on the motor network. }
      with Stations[B] do if (Reach>0) and not (Motor and Arcs[K].Walking) then begin
        Changed:=False;
        D:=Stations[A].HighCone-Limit;
        if D>HighCone then begin HighCone:=D;Changed:=True end;
        D:=Stations[A].LowCone+Limit;
        if D<LowCone then begin LowCone:=D;Changed:=True end;
        if not Pinned then begin
          { Clearance has priority at a crossing. Farther away, let a
            high cut or fill meet the actual hillside before its weight
            fades out. A fixed 7% floor fading to DEM could make a 15%
            hump even on a straight road. Apply this allowance only to
            hard constraints on ordinary approaches. }
          Limit:=Arcs[K].HardRise;
          D:=Stations[A].FloorY-Limit;
          if D>FloorY then begin
            FloorY:=D;FloorRise:=Stations[A].FloorRise+Limit;Changed:=True
          end;
          D:=Stations[A].CeilingY+Limit;
          if D<CeilingY then begin
            CeilingY:=D;CeilingRise:=Stations[A].CeilingRise+Limit;
            FromPortal:=Stations[A].FromPortal;Changed:=True
          end
        end;
        if Changed then Enqueue(B)
      end;
      K:=Arcs[K].Next
    end
  end;
  { Fair the corners where two slope envelopes touch, including a
    sag between two bridges. Pinning, clearance and grade bounds survive. }
  for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
    if FloorY>CeilingY then begin
      { Two fixed levels can be too close for the normal grade budget.
        Weight by the accumulated rise from each constraint. A midpoint
        here creates half the deficit as a step at EACH fixed end. }
      D:=FloorRise+CeilingRise;
      if D>0 then Target:=Min(LocalTop,FloorY-(FloorY-CeilingY)*(FloorRise/D))
      else Target:=CeilingY
    end
    else Target:=EnsureRange((HighCone+LowCone)*0.5,FloorY,CeilingY)
  end;
  { Dissolve towards the measured terrain before the final curvature
    pass, so a change of weight cannot add a second break in grade. }
  for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
    Blend:=EnsureRange(Reach/FadeM,0.0,1.0);Blend:=Blend*Blend*(3-2*Blend);
    Target:=Raw+Blend*(Target-Raw);
    if not Pinned then begin
      if FloorY>Raw then FloorY:=Raw+Blend*(FloorY-Raw);
      if CeilingY<Raw then CeilingY:=Raw+Blend*(CeilingY-Raw)
    end
  end;
  for Iteration:=1 to 16 do begin
    for I:=0 to NodeCount-1 do with Stations[I] do if Reach>0 then begin
      NextY:=Target;
      if Pinned or (FloorY>CeilingY) then Continue;
      K:=Head;Sum:=0;Weight:=0;N:=0;
      while K>=0 do begin
        B:=Arcs[K].Dest;
        if (Stations[B].Reach>0) and not (Motor and Arcs[K].Walking) then begin
          Blend:=1/Max(0.25,Arcs[K].Run);
          Sum+=Stations[B].Target*Blend;Weight+=Blend;
          if not Arcs[K].Side then Inc(N)
        end;
        K:=Arcs[K].Next
      end;
      if N=2 then NextY:=EnsureRange((Target+Sum/Weight)*0.5,FloorY,CeilingY)
    end;
    for I:=0 to NodeCount-1 do if Stations[I].Reach>0 then Stations[I].Target:=Stations[I].NextY
  end;
  GradeWalkMargins;
  SetLength(Result,Length(Roads));
  for I:=0 to High(Roads) do if Lines[I].Steps>0 then begin
    N:=Lines[I].Steps;M:=Lines[I].First;
    K:=0;
    while (K<=N) and (Stations[Index[M+K]].Reach<=0) do Inc(K);
    if K>N then Continue;
    SetLength(Result[I],N+1);
    for K:=0 to N do with Stations[Index[M+K]] do begin
      Result[I][K].Y:=Target;Result[I][K].Abutment:=Pinned;
      { Preserve sub-station terrain detail as the correction disappears. }
      Blend:=EnsureRange(Reach/StepM,0.0,1.0);
      Result[I][K].Weight:=Blend;
      { Retain the origin of a deep trench only while its clearance
        bound controls this road. Ordinary merges, including side by
        side approaches to an elevated road, still need their blend. }
      if FromPortal then Result[I][K].PortalMix:=Blend*
        EnsureRange((6.0-CeilingRise)*0.5,0.0,1.0);
      if ((Roads[I].Traffic.Flags and TRAFFIC_MOTOR)<>0) then
        Result[I][K].EarthReach:=Min(36.0,6.0+2.55*Abs(Target-Raw)*Blend)
    end
  end
end;
end.

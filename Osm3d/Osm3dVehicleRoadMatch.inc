{ Metadata recovery for old baked tiles. Match an entire adjacent OSM node
  pair, never two independently nearest nodes: that could skip a new junction
  or join parallel roads. Geometry/way IDs remain owned by photo/guidance data. }
type
  TVehicleRoadMatch = record
    A,B:TOSMNode;
    PA,PB:TVector3;
    WayId:Int64;
    Info:TTrafficRoadInfo;
  end;
  TVehicleRoadMatches = class
  private
    FEdges:array of TVehicleRoadMatch;
    FNext:array of Integer;
    FHeads:specialize TDictionary<Int64,Integer>;
    FCount:Integer;
    procedure IndexEnd(const P:TVector3;Link:Integer);
  public
    constructor Create(Data:TOSMDataset;Proj:TLocalProjection;LeftHand:Boolean);
    destructor Destroy;override;
    function Match(const Road:TTileRoadSeg;out Edge:TVehicleRoadMatch;
      out Reverse:Boolean):Boolean;
  end;
function VehicleRoadCell(X,Z:Integer):Int64;inline;
begin Result:=Int64((QWord(LongWord(X))shl 32)or LongWord(Z)) end;
procedure TVehicleRoadMatches.IndexEnd(const P:TVector3;Link:Integer);
var Key:Int64;Head:Integer;
begin
  Key:=VehicleRoadCell(Floor(P.X/4),Floor(P.Z/4));
  if not FHeads.TryGetValue(Key,Head)then Head:=-1;
  FNext[Link]:=Head;FHeads.AddOrSetValue(Key,Link);
end;
constructor TVehicleRoadMatches.Create(Data:TOSMDataset;Proj:TLocalProjection;LeftHand:Boolean);
var Way:TOSMWay;RP:TRoadParams;Info:TTrafficRoadInfo;J:Integer;E:TVehicleRoadMatch;
begin
  inherited Create;FHeads:=specialize TDictionary<Int64,Integer>.Create;
  for Way in Data.Ways.Values do begin
    CheckGenerationCancelled;
    RP:=TRoadBuilder.ParseRoadParams(Way.Tags);if RP.Kind=rkNone then Continue;
    Info:=ParseRoadTraffic(Way.Tags,RP.LanesForward,RP.LanesBackward,LeftHand);
    for J:=0 to High(Way.NodeRefs)-1 do begin
      E.A:=Data.FindNode(Way.NodeRefs[J]);E.B:=Data.FindNode(Way.NodeRefs[J+1]);
      if(E.A=nil)or(E.B=nil)then Continue;
      E.PA:=Proj.Project(E.A.Position);E.PB:=Proj.Project(E.B.Position);
      if Sqr(E.PA.X-E.PB.X)+Sqr(E.PA.Z-E.PB.Z)<0.01 then Continue;
      E.WayId:=Way.Id;E.Info:=Info;
      if FCount=Length(FEdges)then begin
        SetLength(FEdges,Max(128,FCount*2));SetLength(FNext,Length(FEdges)*2);
      end;
      FEdges[FCount]:=E;IndexEnd(E.PA,FCount*2);IndexEnd(E.PB,FCount*2+1);Inc(FCount);
    end;
  end;
end;
destructor TVehicleRoadMatches.Destroy;
begin FHeads.Free;inherited end;
function TVehicleRoadMatches.Match(const Road:TTileRoadSeg;out Edge:TVehicleRoadMatch;
  out Reverse:Boolean):Boolean;
var X,Z,CX,CZ,Link:Integer;E:TVehicleRoadMatch;P,Q:TVector3;D0,D1,Score,Best:Single;
  Rev:Boolean;DeckMask:LongWord;
begin
  Result:=False;Reverse:=False;Best:=1e30;Edge:=Default(TVehicleRoadMatch);
  CX:=Floor(Road.X0/4);CZ:=Floor(Road.Z0/4);DeckMask:=TRAFFIC_BRIDGE or TRAFFIC_TUNNEL;
  for Z:=CZ-1 to CZ+1 do for X:=CX-1 to CX+1 do begin
    if not FHeads.TryGetValue(VehicleRoadCell(X,Z),Link)then Continue;
    while Link>=0 do begin
      E:=FEdges[Link div 2];Rev:=(Link and 1)<>0;Link:=FNext[Link];
      if Road.IsBridge<>((E.Info.Flags and DeckMask)<>0)then Continue;
      if(Road.Traffic.Flags and TRAFFIC_KNOWN)<>0 then
        if(Road.Traffic.Layer<>E.Info.Layer)or
          ((Road.Traffic.Flags and DeckMask)<>(E.Info.Flags and DeckMask))then Continue;
      P:=E.PA;Q:=E.PB;if Rev then begin P:=E.PB;Q:=E.PA end;
      D0:=Sqr(P.X-Road.X0)+Sqr(P.Z-Road.Z0);D1:=Sqr(Q.X-Road.X1)+Sqr(Q.Z-Road.Z1);
      if(D0>Sqr(1.5))or(D1>Sqr(1.5))then Continue;
      Score:=D0+D1;if E.WayId=Road.WayId then Score:=Score-5;
      if Score<Best then begin Best:=Score;Edge:=E;Reverse:=Rev;Result:=True end;
    end;
  end;
end;
procedure ReverseVehicleRoadInfo(var Info:TTrafficRoadInfo);
var F:LongWord;L:Word;
begin
  F:=Info.Flags;Info.Flags:=F and not(TRAFFIC_FORWARD or TRAFFIC_BACKWARD or
    TRAFFIC_SIGNAL_A or TRAFFIC_SIGNAL_B or TRAFFIC_STOP_A or TRAFFIC_STOP_B or TRAFFIC_YIELD_A or TRAFFIC_YIELD_B);
  if(F and TRAFFIC_FORWARD)<>0 then Info.Flags:=Info.Flags or TRAFFIC_BACKWARD;
  if(F and TRAFFIC_BACKWARD)<>0 then Info.Flags:=Info.Flags or TRAFFIC_FORWARD;
  if(F and TRAFFIC_SIGNAL_A)<>0 then Info.Flags:=Info.Flags or TRAFFIC_SIGNAL_B;
  if(F and TRAFFIC_SIGNAL_B)<>0 then Info.Flags:=Info.Flags or TRAFFIC_SIGNAL_A;
  if(F and TRAFFIC_STOP_A)<>0 then Info.Flags:=Info.Flags or TRAFFIC_STOP_B;
  if(F and TRAFFIC_STOP_B)<>0 then Info.Flags:=Info.Flags or TRAFFIC_STOP_A;
  if(F and TRAFFIC_YIELD_A)<>0 then Info.Flags:=Info.Flags or TRAFFIC_YIELD_B;
  if(F and TRAFFIC_YIELD_B)<>0 then Info.Flags:=Info.Flags or TRAFFIC_YIELD_A;
  L:=Info.ForwardLanes;Info.ForwardLanes:=Info.BackwardLanes;Info.BackwardLanes:=L;
end;

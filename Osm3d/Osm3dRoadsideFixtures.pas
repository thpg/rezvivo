unit Osm3dRoadsideFixtures;
{$mode objfpc}{$H+}
interface
uses CastleRectangles,CastleVectors,Osm3dTileX3D,Osm3dGeomMesh,Osm3dGpuGround,Osm3dPlateAtlas,Osm3dSignalArm;

type
  TTriangleMask=array of Boolean;
  IBridgeApproaches=interface
    function Mask(const V:TMeshVertexArray;const Indices:TMeshIndexArray):TTriangleMask;
  end;
  { Metrics only. A worker must never access the atlas, its font or its glyph cache. }
  TSignGlyphMetrics=record
    ImageWidth,ImageHeight:Integer;
    Valid:array['#'..'9'] of Boolean;
    Rects:array['#'..'9'] of TRectangle;
  end;
  { Tile-local and shared by the render batches during assembly only. }
  IRoadsideLanes=interface
    function First(X,Z:Single):Integer;
    function Read(var Cursor:Integer):TTileRoadSeg;
    function Clear(X,Z:Single):Boolean;
  end;

function BridgeApproaches(Model:TTileModel):IBridgeApproaches;
function CaptureSignGlyphMetrics(Atlas:TPlateGlyphAtlas):TSignGlyphMetrics;
procedure FitApproachSignsToGround(Plates:TMesh;const Metrics:TSignGlyphMetrics;
  Model:TTileModel;Ground:TGpuGroundTile;const Delta:TVector3;EastScale:Single);
function RoadsideLanes(Model:TTileModel):IRoadsideLanes;

{ These operate once on tile-local data. Keep the cached way/POI and the
  traffic controller on their original OSM nodes. }
function BridgeApproachMask(Model:TTileModel;const V:TMeshVertexArray;
  const Indices:TMeshIndexArray):TTriangleMask;
function SignalPoleBase(Model:TTileModel;Ground:TGpuGroundTile;
  const P:TVector3;EastScale:Single;Lanes:IRoadsideLanes=nil;Lamp:Boolean=False;
  SignalNode:PInt64=nil;Arm:PSignalArm=nil):TVector3;

procedure FitApproachSigns(Plates:TMesh;Atlas:TPlateGlyphAtlas;
  Model:TTileModel;Ground:TGpuGroundTile;const Delta:TVector3;EastScale:Single);

implementation
uses Math,Generics.Collections,CastleTextureFontData,
  Osm3dGeomPlates,Osm3dGeomBridges,Osm3dVehicleData,Osm3dGroundComposite;

type
  TArm=record
    Count,BridgeCount:Integer;
    Next:Int64;
    Length:Single;
  end;
  TArms=specialize TDictionary<Int64,TArm>;
  TPortal=record
    X,Z,DX,DZ,HalfWidth:Single;
    Next:Integer;
  end;
  TPortalHeads=specialize TDictionary<Int64,Integer>;

  TBridgeApproaches=class(TInterfacedObject,IBridgeApproaches)
  private
    Heads:TPortalHeads;
    Portals:array of TPortal;
  public
    constructor Create(Model:TTileModel);
    destructor Destroy;override;
    function Mask(const V:TMeshVertexArray;const Indices:TMeshIndexArray):TTriangleMask;
  end;

const MaxRun=36.0;

constructor TBridgeApproaches.Create(Model:TTileModel);
var Arms:TArms;I,N:Integer;S:TTileRoadSeg;Len:Single;
  procedure Link(Id,Other:Int64;L:Single;Deck:Boolean);
  var R:TArm;
  begin
    if (Id=0) or (Other=0) then Exit;
    if not Arms.TryGetValue(Id,R) then R:=Default(TArm);
    if Deck then Inc(R.BridgeCount)
    else begin Inc(R.Count);R.Next:=Other;R.Length:=L end;
    Arms.AddOrSetValue(Id,R);
  end;
  procedure EndAt(Id:Int64;X,Z,DX,DZ:Single);
  var R,Next:TArm;Head:Integer;
  begin
    { Only a real continuation into a junction qualifies. A street under
      the span, or a tile clipped in mid-span, cannot create an opening.
      Degree >= 3 includes a footway passing through the signal node. }
    if (Id=0) or not Arms.TryGetValue(Id,R) or
       (R.BridgeCount<>1) or (R.Count=0) then Exit;
    if (R.Count<2) and ((R.Length>MaxRun) or
       not Arms.TryGetValue(R.Next,Next) or (Next.Count<3)) then Exit;
    if not Heads.TryGetValue(S.WayId,Head) then Head:=-1;
    if N=Length(Portals) then SetLength(Portals,Max(8,2*N));
    Portals[N].X:=X;Portals[N].Z:=Z;
    Portals[N].DX:=DX/Len;Portals[N].DZ:=DZ/Len;
    Portals[N].HalfWidth:=S.Width*0.5;
    Portals[N].Next:=Head;Heads.AddOrSetValue(S.WayId,N);Inc(N);
  end;
begin
  inherited Create;
  if Model=nil then Exit;
  I:=0;
  while (I<Model.RoadSegCount) and not Model.RoadSegs[I].IsBridge do Inc(I);
  if I>=Model.RoadSegCount then Exit;
  Heads:=TPortalHeads.Create;
  Arms:=TArms.Create;
  try
    for I:=0 to Model.RoadSegCount-1 do begin
      S:=Model.RoadSegs[I];
      Len:=Hypot(S.X1-S.X0,S.Z1-S.Z0);
      Link(S.Traffic.NodeA,S.Traffic.NodeB,Len,S.IsBridge);
      Link(S.Traffic.NodeB,S.Traffic.NodeA,Len,S.IsBridge);
    end;
    N:=0;
    for I:=0 to Model.RoadSegCount-1 do begin
      S:=Model.RoadSegs[I];
      if not S.IsBridge or (S.WayId=0) or ((S.Traffic.Flags and TRAFFIC_TUNNEL)<>0) then Continue;
      Len:=Hypot(S.X1-S.X0,S.Z1-S.Z0);if Len<0.05 then Continue;
      EndAt(S.Traffic.NodeA,S.X0,S.Z0,S.X0-S.X1,S.Z0-S.Z1);
      EndAt(S.Traffic.NodeB,S.X1,S.Z1,S.X1-S.X0,S.Z1-S.Z0);
    end;
  finally Arms.Free end;
end;

destructor TBridgeApproaches.Destroy;
begin
  Heads.Free;
  inherited;
end;

function TBridgeApproaches.Mask(const V:TMeshVertexArray;
  const Indices:TMeshIndexArray):TTriangleMask;
var I,K,A,B,C,D,EndIdx:Integer;
  function Outside(const E:TPortal;const P,Q:TVector3):Boolean;
  var U,W,H:Single;
  begin
    U:=(P.X-E.X)*E.DX+(P.Z-E.Z)*E.DZ;
    W:=(Q.X-E.X)*E.DX+(Q.Z-E.Z)*E.DZ;
    { Keep every panel that extends back onto the bridge. The shared
      end may be displaced a few cm by the offset polyline miter. }
    H:=Max(U,W);
    if (Min(U,W)<-0.12) or (H<0.15) or (H>MaxRun) then Exit(False);
    Result:=(Abs((P.X-E.X)*E.DZ-(P.Z-E.Z)*E.DX)<E.HalfWidth+0.45+H*0.36)
        and (Abs((Q.X-E.X)*E.DZ-(Q.Z-E.Z)*E.DX)<E.HalfWidth+0.45+H*0.36);
  end;
begin
  Result:=nil;
  if (Length(Portals)=0) or (Length(Indices)<6) then Exit;
  { Only upright quads emitted by EmitRailRun. Keep suspension details,
    abutments, independent fences and the entire drivable mesh intact. }
  for I:=0 to Length(Indices) div 3-2 do begin
    K:=3*I;A:=Indices[K];B:=Indices[K+1];C:=Indices[K+2];D:=Indices[K+5];
    if (Indices[K+3]<>A) or (Indices[K+4]<>C) or
       not Heads.TryGetValue(V[A].OsmId,EndIdx) then Continue;
    if (V[B].OsmId<>V[A].OsmId) or (V[C].OsmId<>V[A].OsmId) or
       (V[D].OsmId<>V[A].OsmId) or (V[A].UV.Y<>0) or (V[B].UV.Y<>0) or
       (V[C].UV.Y<>1) or (V[D].UV.Y<>1) or
       (Abs(V[C].Position.Y-V[B].Position.Y-BRIDGE_RAIL_HEIGHT_M)>0.003) or
       (Abs(V[D].Position.Y-V[A].Position.Y-BRIDGE_RAIL_HEIGHT_M)>0.003) then Continue;
    while EndIdx>=0 do begin
      if Outside(Portals[EndIdx],V[A].Position,V[B].Position) then begin
        if Length(Result)=0 then SetLength(Result,Length(Indices) div 3);
        Result[I]:=True;Result[I+1]:=True;Break;
      end;
      EndIdx:=Portals[EndIdx].Next;
    end;
  end;
end;

function BridgeApproaches(Model:TTileModel):IBridgeApproaches;
begin
  Result:=TBridgeApproaches.Create(Model);
end;

function BridgeApproachMask(Model:TTileModel;const V:TMeshVertexArray;
  const Indices:TMeshIndexArray):TTriangleMask;
begin
  Result:=nil;
  if (Model<>nil) and (Length(Indices)>=6) then
    Result:=BridgeApproaches(Model).Mask(V,Indices);
end;

{ Coordinates of the traffic graph are unscaled, the ground index uses
  tile X after the latitude correction. Query only while assembling a tile. }
type
  TLaneCells=specialize TDictionary<Int64,Integer>;
  TLaneItem=record Index,Next:Integer end;
  TLaneIndex=class(TInterfacedObject,IRoadsideLanes)
  private
    FModel:TTileModel;
    FCells:TLaneCells;
    FItems:array of TLaneItem;
  public
    constructor Create(Model:TTileModel);
    destructor Destroy;override;
    function First(X,Z:Single):Integer;
    function Read(var Cursor:Integer):TTileRoadSeg;
    function Clear(X,Z:Single):Boolean;
  end;

const LaneCell=24;
function Bucket(X,Z:Integer):Int64;inline;
begin Result:=(Int64(X) shl 32) or Cardinal(Z) end;

constructor TLaneIndex.Create(Model:TTileModel);
var I,N,X,Z,Head:Integer;R:TTileRoadSeg;H:Single;Key:Int64;
begin
  inherited Create;
  FModel:=Model;FCells:=TLaneCells.Create;N:=0;
  for I:=Model.RoadSegCount-1 downto 0 do begin
    R:=Model.RoadSegs[I];if not MotorRoad(R.Traffic) then Continue;
    H:=R.Width*0.5+0.25;
    for X:=Floor((Min(R.X0,R.X1)-H)/LaneCell) to Floor((Max(R.X0,R.X1)+H)/LaneCell) do
    for Z:=Floor((Min(R.Z0,R.Z1)-H)/LaneCell) to Floor((Max(R.Z0,R.Z1)+H)/LaneCell) do begin
      Key:=Bucket(X,Z);if not FCells.TryGetValue(Key,Head) then Head:=-1;
      if N=Length(FItems) then SetLength(FItems,Max(64,N*2));
      FItems[N].Index:=I;FItems[N].Next:=Head;FCells.AddOrSetValue(Key,N);Inc(N)
    end;
  end
end;

destructor TLaneIndex.Destroy;
begin FCells.Free;inherited end;

function TLaneIndex.First(X,Z:Single):Integer;
begin
  if not FCells.TryGetValue(Bucket(Floor(X/LaneCell),Floor(Z/LaneCell)),Result) then Result:=-1
end;

function TLaneIndex.Read(var Cursor:Integer):TTileRoadSeg;
begin
  Result:=FModel.RoadSegs[FItems[Cursor].Index];Cursor:=FItems[Cursor].Next
end;

function TLaneIndex.Clear(X,Z:Single):Boolean;
var K:Integer;R:TTileRoadSeg;U,W,T:Single;
begin
  K:=First(X,Z);
  while K>=0 do begin
    R:=Read(K);
    U:=R.X1-R.X0;W:=R.Z1-R.Z0;
    T:=EnsureRange(((X-R.X0)*U+(Z-R.Z0)*W)/Max(0.0001,U*U+W*W),0,1);
    if Sqr(X-R.X0-U*T)+Sqr(Z-R.Z0-W*T)<Sqr(R.Width*0.5+0.25) then Exit(False);
  end;
  Result:=True
end;

function RoadsideLanes(Model:TTileModel):IRoadsideLanes;
begin
  if Model=nil then Exit(nil);
  Result:=TLaneIndex.Create(Model)
end;

function FixtureSupport(const Lanes:IRoadsideLanes;Ground:TGpuGroundTile;X,Z,RefY,
  EastScale:Single;out Y:Single;out OnPath:Boolean):Boolean;
var M:Integer;
begin
  Result:=(Ground<>nil) and Ground.SampleGeometry(X*EastScale,Z,RefY+1,True,Y,@M)
    and (Abs(Y-RefY)<1.8) and (M>=0) and
    not (M in [GROUND_MAT_WATER,GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_SERVICE,
      GROUND_MAT_ROAD_RAILWAY,GROUND_MAT_ROAD_DIRT]) and Lanes.Clear(X,Z);
  OnPath:=Result and (M in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_ROAD_CYCLEWAY]);
end;

function SignalPoleBase(Model:TTileModel;Ground:TGpuGroundTile;
  const P:TVector3;EastScale:Single;Lanes:IRoadsideLanes;Lamp:Boolean;
  SignalNode:PInt64;Arm:PSignalArm):TVector3;
{ Axis signals at a junction must clear BOTH carriageways. Preserve
  their logical OSM node for the controller. Search outward from it
  along the widest arm, then across to the nearest supported corner. }
const Setback:array[0..14] of Single=(0,1.6,-1.6,3.5,-3.5,4.6,-4.6,6,-6,
        7.5,-7.5,9.5,-9.5,12,-12);
var I,J,K,Side:Integer;S:TTileRoadSeg;Width,DX,DZ,L,X,Z,Y,Offset:Single;
  OnPath,Fallback:Boolean;Along,SideDist,AnchorX,AnchorZ:Single;
  MainFlags:LongWord;
  procedure SetArm;
  var A:TSignalArm;
  begin
    if Arm=nil then Exit;
    Arm^:=Default(TSignalArm);
    if Lamp or (SignalNode=nil) or (SignalNode^<=0) or
       (Abs(Y-P.Y)>0.8) then Exit;
    A:=PlanSignalArm(DX,DZ,Offset,EastScale,Width,MainFlags);
    if (A.Reach.LengthSqr>1) and not Lanes.Clear(X+A.Reach.X/EastScale,Z+A.Reach.Z)
      then Arm^:=A
  end;
begin
  Result:=P;Width:=0;MainFlags:=0;
  if Arm<>nil then Arm^:=Default(TSignalArm);
  if SignalNode<>nil then SignalNode^:=0;
  if (Model=nil) or ((Ground=nil) and (Lamp or (SignalNode=nil))) then Exit;
  if Lanes=nil then Lanes:=RoadsideLanes(Model);
  if Lamp and Lanes.Clear(P.X,P.Z) then Exit;
  AnchorX:=P.X;AnchorZ:=P.Z;I:=Lanes.First(P.X,P.Z);
  while I>=0 do begin
    S:=Lanes.Read(I);
    if not MotorRoad(S.Traffic) then Continue;
    if not Lamp and (SignalNode<>nil) then begin
      if ((S.Traffic.Flags and TRAFFIC_SIGNAL_A)<>0) and
         (Sqr(P.X-S.X0)+Sqr(P.Z-S.Z0)<0.04) then SignalNode^:=S.Traffic.NodeA
      else if ((S.Traffic.Flags and TRAFFIC_SIGNAL_B)<>0) and
         (Sqr(P.X-S.X1)+Sqr(P.Z-S.Z1)<0.04) then SignalNode^:=S.Traffic.NodeB;
    end;
    if (S.Width<=Width) or S.IsBridge or (Ground=nil) then Continue;
    if Lamp then begin
      L:=Hypot(S.X1-S.X0,S.Z1-S.Z0);if L<0.1 then Continue;
      Along:=((P.X-S.X0)*(S.X1-S.X0)+(P.Z-S.Z0)*(S.Z1-S.Z0))/L;
      if (Along<0) or (Along>L) then Continue;
      SideDist:=((P.Z-S.Z0)*(S.X1-S.X0)-(P.X-S.X0)*(S.Z1-S.Z0))/L;
      if Abs(SideDist)>S.Width*0.5+0.25 then Continue;
      Width:=S.Width;DX:=(S.X1-S.X0)/L;DZ:=(S.Z1-S.Z0)/L;
      AnchorX:=S.X0+DX*Along;AnchorZ:=S.Z0+DZ*Along;
      if SideDist<0 then begin DX:=-DX;DZ:=-DZ end;
      Continue
    end;
    { A mapped roadside signal has an independent position. Only relocate
      the visible pole when OSM uses the traffic control node on the axis. }
    if (((S.Traffic.Flags and TRAFFIC_SIGNAL_A)<>0) and
        (Sqr(P.X-S.X0)+Sqr(P.Z-S.Z0)<0.04)) or
       (((S.Traffic.Flags and TRAFFIC_SIGNAL_B)<>0) and
        (Sqr(P.X-S.X1)+Sqr(P.Z-S.Z1)<0.04)) then begin
      L:=Hypot(S.X1-S.X0,S.Z1-S.Z0);if L<0.1 then Continue;
      Width:=S.Width;DX:=(S.X1-S.X0)/L;DZ:=(S.Z1-S.Z0)/L;
      MainFlags:=S.Traffic.Flags;
    end;
  end;
  if Width<=0 then Exit;
  Fallback:=False;
  for J:=0 to High(Setback) do begin
    if Lamp and (J>4) then Break;
    for K:=0 to 2 do for Side:=0 to 1 do begin
      Offset:=(Width*0.5+0.65+K*0.85)*(1-2*Side);
      X:=AnchorX+DX*Setback[J]-DZ*Offset;Z:=AnchorZ+DZ*Setback[J]+DX*Offset;
      if not FixtureSupport(Lanes,Ground,X,Z,P.Y,EastScale,Y,OnPath) then Continue;
      if not OnPath then begin SetArm;Exit(Vector3(X,Y-0.012,Z)) end;
      if not Fallback then begin
        Result:=Vector3(X,Y-0.012,Z);SetArm;Fallback:=True
      end;
    end;
    { Prefer a nearby footway to a remote verge beyond the intersection. }
    if Fallback and (J>=8) then Exit
  end;
end;

{ Legacy tiles can include a diagnostic #NN before the river name.
  Match the embedded typeface by glyph rectangles, never by atlas offsets.
  Require both a number and a following word separated by a space. }
function CaptureSignGlyphMetrics(Atlas:TPlateGlyphAtlas):TSignGlyphMetrics;
var C:Char;G:TTextureFontData.TGlyph;
begin
  Result:=Default(TSignGlyphMetrics);
  if (Atlas=nil) or (Atlas.Font=nil) then Exit;
  Result.ImageWidth:=Atlas.ImageWidth;
  Result.ImageHeight:=Atlas.ImageHeight;
  for C:='#' to '9' do if C in ['#','0'..'9'] then begin
    G:=Atlas.Font.Glyph(Ord(C),False);
    if G=nil then Continue;
    Result.Valid[C]:=True;
    Result.Rects[C]:=Atlas.Font.GlyphDrawImageRect(G);
  end;
end;

function NameStart(const V:TMeshVertexArray;First,Panel:Integer;
  const Metrics:TSignGlyphMetrics):Integer;
var I,N:Integer;
  function Matches(K:Integer;C:Char):Boolean;
  var R:TRectangle;
  begin
    if not Metrics.Valid[C] then Exit(False);
    R:=Metrics.Rects[C];
    Result:=(Abs(V[K].UV.X*Metrics.ImageWidth-R.Left)<0.25)
      and (Abs(V[K].UV.Y*Metrics.ImageHeight-R.Bottom)<0.25)
      and (Abs(V[K+2].UV.X*Metrics.ImageWidth-R.Left-R.Width)<0.25)
      and (Abs(V[K+2].UV.Y*Metrics.ImageHeight-R.Bottom-R.Height)<0.25);
  end;
begin
  Result:=First;
  if (First+12>Panel) or not Matches(First,'#') then Exit;
  I:=First+4;
  while I<Panel do begin
    N:=0;
    while (N<10) and not Matches(I,Chr(Ord('0')+N)) do Inc(N);
    if N=10 then Break;
    Inc(I,4);
  end;
  if (I>First+4) and (I<Panel) and
    { The diagnostic prefix may appear at either the old full size or
       the new fitted size. Measure its separator in digit heights. }
      (Hypot(V[I].Position.X-V[I-3].Position.X,V[I].Position.Z-V[I-3].Position.Z)>
       Abs(V[I-2].Position.Y-V[I-3].Position.Y)*0.27)
    then Result:=I;
end;

{ AppendOneSign emits contiguous glyphs, a backplate, then a narrow post.
  Operate on the single, private render copy. Keep the immutable tile data
  and the atlas intact, including building numbers and standalone POI. }
procedure FitApproachSigns(Plates:TMesh;Atlas:TPlateGlyphAtlas;
  Model:TTileModel;Ground:TGpuGroundTile;const Delta:TVector3;EastScale:Single);
begin
  FitApproachSignsToGround(Plates,CaptureSignGlyphMetrics(Atlas),Model,Ground,Delta,EastScale);
end;

procedure FitApproachSignsToGround(Plates:TMesh;const Metrics:TSignGlyphMetrics;
  Model:TTileModel;Ground:TGpuGroundTile;const Delta:TVector3;EastScale:Single);
const Setbacks:array[0..5] of Single=(0,1.5,3,5,8,11);
var V:TMeshVertexArray;Indices:TMeshIndexArray;Drop:array of Boolean;
  I,J,K,First,Start,Panel,Post,Last,N:Integer;Owner:Int64;Sent:Single;
  P,Q,Origin,MoveBy,Shorten,Center:TVector3;
  RX,RZ,Wide,Trim,DX,DZ,H,BaseX,BaseZ:Single;OnPath:Boolean;
  Lanes:IRoadsideLanes;
  function FindSite:Boolean;
  var A,B,Q,Steps:Integer;X,Z,Y,Shift,NearX,NearZ,At:Single;ClearPanel:Boolean;
  begin
    Result:=False;
    if (Ground=nil) or (Model=nil) then Exit;
    if Lanes=nil then Lanes:=RoadsideLanes(Model);
    { Test both ends and the span of the shortened panel. The opposite
      side may project over a different road at a fork. }
    Steps:=Max(1,Ceil(Wide/0.35));
    for A:=0 to High(Setbacks) do for B:=0 to 20 do begin
      Shift:=B*0.45;
      NearX:=BaseX+Shift*RX-Setbacks[A]*RZ;
      NearZ:=BaseZ+Shift*RZ+Setbacks[A]*RX;
      X:=NearX+RX*Wide*0.5;Z:=NearZ+RZ*Wide*0.5;
      if not FixtureSupport(Lanes,Ground,X,Z,Origin.Y,EastScale,Y,OnPath)
        or OnPath then Continue;
      ClearPanel:=True;
      for Q:=0 to Steps do begin
        At:=Wide*Q/Steps;
        if not Lanes.Clear(NearX+At*RX,NearZ+At*RZ) then begin ClearPanel:=False;Break end
      end;
      if not ClearPanel then Continue;
      DX:=Shift*RX-Setbacks[A]*RZ;DZ:=Shift*RZ+Setbacks[A]*RX;
      H:=Y-Origin.Y-0.012;
      Exit(True);
    end;
  end;
begin
  if (Plates=nil) or (EastScale<=0) then Exit;
  V:=Plates.Vertices;Drop:=nil;
  I:=4;
  while I+7<Length(V) do begin
    Panel:=I;Post:=I+4;Inc(I,4);
    Sent:=V[Panel].UV.X;
    if ((Sent<>PLATE_SENT_BLUE) and (Sent<>PLATE_SENT_WHITE)) or
       (V[Post].UV.X<>Sent) or (V[Panel-4].UV.X<0) then Continue;
    Owner:=V[Panel].OsmId;
    if (Owner=0) or (V[Post+3].OsmId<>Owner) or (V[Panel-4].OsmId<>Owner) then Continue;
    Origin:=V[Post].Position;
    if (Abs((V[Post+1].Position-Origin).Length-PLACE_POST_W)>0.015) or
       (Abs(V[Post+2].Position.Y-V[Panel].Position.Y)>0.01) or
       (V[Panel].Position.Y-Origin.Y<1.5) then Continue;
    P:=V[Panel].Position;Q:=V[Panel+1].Position;
    RX:=(Q.X-P.X)/EastScale;RZ:=Q.Z-P.Z;
    Wide:=Hypot(RX,RZ);if Wide<0.25 then Continue;
    RX:=RX/Wide;RZ:=RZ/Wide;
    First:=Panel-4;
    while (First>=4) and (V[First-4].OsmId=Owner) and (V[First-4].UV.X>=0) do Dec(First,4);
    Start:=First;
    if Sent=PLATE_SENT_BLUE then Start:=NameStart(V,First,Panel,Metrics);
    Trim:=0;
    if Start>First then begin
      Trim:=(V[Start].Position.X-P.X)/EastScale*RX+(V[Start].Position.Z-P.Z)*RZ-PLATE_PAD_X;
      if (Trim<=0) or (Wide-Trim<0.2) then Continue;
      if Length(Drop)=0 then SetLength(Drop,Length(V));
      for J:=First to Start-1 do Drop[J]:=True;
      Wide:=Wide-Trim;
    end;
    BaseX:=(P.X-Delta.X)/EastScale;BaseZ:=P.Z-Delta.Z;
    if not FindSite then begin DX:=Trim*0.5*RX;DZ:=Trim*0.5*RZ;H:=0 end;
    MoveBy:=Vector3(DX*EastScale,H,DZ);Shorten:=Vector3(RX*EastScale*Trim,0,RZ*Trim);
    Last:=Post+3;
    if (Sent=PLATE_SENT_WHITE) and (Last+4<Length(V)) and
      (V[Last+1].UV.X=PLATE_SENT_RED) and (V[Last+1].OsmId=Owner) then Inc(Last,4);
    for J:=Start to Last do begin
      Q:=V[J].Position+MoveBy;
      if (J<Panel) or (J=Panel+1) or (J=Panel+2) then Q:=Q-Shorten;
      V[J].Position:=Q;
    end;
    Center:=(V[Panel].Position+V[Panel+1].Position)*0.5-
      (V[Post].Position+V[Post+1].Position)*0.5;
    Center.Y:=0;
    for J:=Post to Post+3 do V[J].Position:=V[J].Position+Center;
    I:=Last+1;
  end;
  if Length(Drop)=0 then Exit;
  Indices:=Plates.Indices;N:=0;
  for J:=0 to Plates.TriangleCount-1 do begin
    K:=3*J;
    if Drop[Indices[K]] or Drop[Indices[K+1]] or Drop[Indices[K+2]] then Continue;
    if N<>K then begin
      Indices[N]:=Indices[K];Indices[N+1]:=Indices[K+1];Indices[N+2]:=Indices[K+2];
    end;
    Inc(N,3);
  end;
  Plates.TruncateGeometry(Length(V),N div 3);
end;
end.

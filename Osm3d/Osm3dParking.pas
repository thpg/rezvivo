unit Osm3dParking;
{$mode objfpc}{$H+}{$Q-}{$R-}
interface
uses Osm3dVehicleData,Osm3dOsmData,Osm3dGeoMath,Osm3dGeomTerrain,
  Osm3dGroundSurfaceQuery,Osm3dGroundComposite,Osm3dGeomUtils,Osm3dOsmIndex,Osm3dBuildingObstacleIndex;
type
  TCarFootprint = array[0..3] of record
    X,Z:Single;
  end;
  TContactHeights=array[0..3] of Single;
const
  { From the same local hub pivots as the vehicle rigs. The generator is
    also used by Studio where no game asset catalogue need be present. }
  ParkedFootprints:array[0..VEHICLE_PASSENGER_COUNT-1] of TCarFootprint=(
    ((X:-0.5464;Z:0.9715), (X:0.5464;Z:0.9715), (X:-0.5464;Z:-1.1113), (X:0.5464;Z:-1.1113)),
    ((X:-0.6628;Z:1.1903), (X:0.6628;Z:1.1903), (X:-0.6628;Z:-1.2224), (X:0.6628;Z:-1.2224)),
    ((X:-0.6904;Z:1.1630), (X:0.6929;Z:1.1630), (X:-0.6904;Z:-1.2406), (X:0.6929;Z:-1.2406)),
    ((X:-0.6981;Z:1.4864), (X:0.6981;Z:1.4864), (X:-0.6981;Z:-1.3538), (X:0.6981;Z:-1.3538)),
    ((X:-0.7350;Z:1.2219), (X:0.7350;Z:1.2219), (X:-0.7350;Z:-1.0988), (X:0.7350;Z:-1.0988)),
    ((X:-0.7294;Z:1.7160), (X:0.7294;Z:1.7160), (X:-0.7294;Z:-1.4783), (X:0.7294;Z:-1.4783)),
    ((X:-0.6970;Z:1.3275), (X:0.7005;Z:1.3134), (X:-0.6970;Z:-1.2946), (X:0.6970;Z:-1.2946)),
    ((X:-0.6941;Z:1.1031), (X:0.6941;Z:1.1031), (X:-0.6769;Z:-1.3488), (X:0.6769;Z:-1.3488)),
    ((X:-0.7239;Z:1.4321), (X:0.7239;Z:1.4321), (X:-0.7239;Z:-1.2984), (X:0.7239;Z:-1.2984)),
    ((X:-0.7005;Z:1.3356), (X:0.7005;Z:1.3356), (X:-0.7005;Z:-1.2980), (X:0.7005;Z:-1.2980)));
function FitParkedAxles(const Base:TCarFootprint; const Y:TContactHeights;
  out Center,Pitch,Roll:Single):Boolean;
const PARKING_FIRST_ROW = 2.8;
type TParkingLayout=record
  UX,UZ,VX,VZ,U0,U1,V0,V1,CX,CZ:Single;
end;
function ParkingLayout(const Poly:TPolygonMultipolygon;out Grid:TParkingLayout):Boolean;
function SurfaceParking(Tags:TOSMTags):Boolean;
function BuildParkedVehicles(Data:TOSMDataset;Projection:TLocalProjection;
  Sampler:TTerrainSampler;Surface:TGroundSurfaceQuery;RoadIndex:TOsmRoadIndex;
  Buildings:TBuildingObstacleIndex;Ground:TGroundCompositeMesh=nil):TTileVehicles;
implementation
uses SysUtils,Math,Generics.Collections,CastleVectors,
  Osm3dRoadWidth,Osm3dGeomRoads,Osm3dRoadTraffic,Osm3dGenerationProgress;
type
  TIndices=array of Integer;
  TAsphaltLink=record Vertex,Next:Integer end;
  TAsphaltCells=specialize TDictionary<Int64,Integer>;
  TIdSet=specialize TDictionary<Int64,Boolean>;
  TBins=specialize TDictionary<Int64,TIndices>;
function FitParkedAxles(const Base:TCarFootprint; const Y:TContactHeights;
  out Center,Pitch,Roll:Single):Boolean;
var I:Integer;
    X,Z,H,MeanX,MeanZ,MeanH,XX,ZZ,XZ,XH,ZH,Det,Along,Across,BaseY:Double;
begin
  { Fit the road plane at all four actual tyre positions. Some vehicle
    meshes have slightly different left and right hub coordinates. }
  Result:=False;
  MeanX:=0; MeanZ:=0; MeanH:=0;
  for I:=0 to 3 do begin
    MeanX+=Base[I].X*0.25; MeanZ+=Base[I].Z*0.25; MeanH+=Y[I]*0.25
  end;
  XX:=0; ZZ:=0; XZ:=0; XH:=0; ZH:=0;
  for I:=0 to 3 do begin
    X:=Base[I].X-MeanX; Z:=Base[I].Z-MeanZ; H:=Y[I]-MeanH;
    XX+=X*X; ZZ+=Z*Z; XZ+=X*Z; XH+=X*H; ZH+=Z*H
  end;
  Det:=XX*ZZ-XZ*XZ;
  if Det<0.001 then Exit;
  Across:=(XH*ZZ-ZH*XZ)/Det; Along:=(ZH*XX-XH*XZ)/Det;
  if Sqr(Along)+Sqr(Across)>Sqr(0.22) then Exit;
  BaseY:=MeanH-Along*MeanZ-Across*MeanX;
  for I:=0 to 3 do
    if Abs(Y[I]-BaseY-Across*Base[I].X-Along*Base[I].Z)>0.035 then Exit;
  { Yaw * pitch * roll. Keep the tread in contact on a cross slope. }
  Center:=BaseY-0.003;
  Pitch:=-ArcTan(Along); Roll:=ArcTan(Across*Cos(Pitch));
  Result:=True
end;
  function SurfaceParking(Tags:TOSMTags):Boolean;
  var V:string;
  begin
    V:=Tags.GetLower('parking');
    Result:=(Tags.GetLower('amenity')='parking')and((V='')or(V='surface')or(V='street_side'))and
      (Tags.GetLower('access')<>'no')and(Tags.GetLower('motorcar')<>'no')and
      (Tags.Get('access:conditional')='')and(Tags.Get('motorcar:conditional')='')and
      (Tags.GetLower('location')<>'underground')and(Tags.GetLower('building')='');
  end;

function ParkingLayout(const Poly:TPolygonMultipolygon;out Grid:TParkingLayout):Boolean;
var A,B:Integer;U,V,Len,Best:Single;
begin
  Grid:=Default(TParkingLayout);
  with Grid do begin
    if Length(Poly.Outer)<3 then Exit(False);
    Best:=0;UX:=1;UZ:=0;CX:=0;CZ:=0;
    for A:=0 to High(Poly.Outer)do begin
      B:=(A+1)mod Length(Poly.Outer);U:=Poly.Outer[B].X-Poly.Outer[A].X;V:=Poly.Outer[B].Z-Poly.Outer[A].Z;
      Len:=Sqrt(U*U+V*V);if Len>Best then begin Best:=Len;UX:=U/Len;UZ:=V/Len end;
      CX:=CX+Poly.Outer[A].X;CZ:=CZ+Poly.Outer[A].Z;
    end;
    VX:=-UZ;VZ:=UX;U0:=1e30;V0:=1e30;U1:=-1e30;V1:=-1e30;
    for A:=0 to High(Poly.Outer)do begin
      U:=Poly.Outer[A].X*UX+Poly.Outer[A].Z*UZ;V:=Poly.Outer[A].X*VX+Poly.Outer[A].Z*VZ;
      U0:=Min(U0,U);U1:=Max(U1,U);V0:=Min(V0,V);V1:=Max(V1,V);
    end;
    Result:=Best>0.01;
  end;
end;

function BuildParkedVehicles(Data:TOSMDataset;Projection:TLocalProjection;
  Sampler:TTerrainSampler;Surface:TGroundSurfaceQuery;RoadIndex:TOsmRoadIndex;
  Buildings:TBuildingObstacleIndex;Ground:TGroundCompositeMesh):TTileVehicles;
var Cars:TTileVehicles;Count:Integer;Bins:TBins;Members:TIdSet;
  Ways:array of TOSMWay;Relations:array of TOSMRelation;W:TOSMWay;Rel:TOSMRelation;
  I,J,N,Pass:Integer;MP:TPolygonMultipolygon;Polys:TMultipolygonArray;
  Asphalt:TAsphaltCells;
  Links:array of TAsphaltLink;
  function BinKey(X,Z:Integer):Int64;inline;
  begin Result:=Int64((QWord(LongWord(X))shl 32)or LongWord(Z)) end;
  function Inside(const Poly:TPolygonMultipolygon;X,Z:Single):Boolean;
  var H:Integer;
  begin
    Result:=PointInRingXZ(X,Z,Poly.Outer);if not Result then Exit;
    for H:=0 to High(Poly.Inners)do if PointInRingXZ(X,Z,Poly.Inners[H])then Exit(False);
  end;
  { Areas are carved against a quantized terrain mesh. Retain the actual
    polygon id in the composite vertices while both still exist. Projecting
    paint by proximity to cars loses empty bays and can paint the next lot. }
  procedure MarkPaving(const Poly:TPolygonMultipolygon;Source:Int64);
  const CELL=24; EPS=0.075;
  var LoX,LoZ,HiX,HiZ:Single;
      X0,X1,Z0,Z1,K,L,Head,CountLinks,Index,Item:Integer;
      Key:Int64;Q:TVector3;
    function OnBoundary(X,Z:Single):Boolean;
    var A,B:Integer;DX,DZ,U,T,LenSq:Single;
    begin
      Result:=False;
      B:=High(Poly.Outer);
      for A:=0 to High(Poly.Outer) do begin
        DX:=Poly.Outer[B].X-Poly.Outer[A].X;DZ:=Poly.Outer[B].Z-Poly.Outer[A].Z;
        U:=X-Poly.Outer[A].X;T:=Z-Poly.Outer[A].Z;
        LenSq:=DX*DX+DZ*DZ;
        if LenSq>0.000001 then begin
          LenSq:=EnsureRange((U*DX+T*DZ)/LenSq,0.0,1.0);
          if Sqr(U-DX*LenSq)+Sqr(T-DZ*LenSq)<=EPS*EPS then Exit(True);
        end;
        B:=A;
      end;
    end;
    procedure Mark(Id:Integer);
    var V:TVector3;
    begin
      if Ground.OsmIdOf(Id)<>0 then Exit;
      V:=Ground.PositionOf(Id);
      if (V.X<LoX-EPS) or (V.X>HiX+EPS) or (V.Z<LoZ-EPS) or (V.Z>HiZ+EPS) then Exit;
      if Inside(Poly,V.X,V.Z) or OnBoundary(V.X,V.Z) then Ground.Verts[Id].OsmId:=Source;
    end;
  begin
    if Ground=nil then Exit;
    if Asphalt=nil then begin
      Asphalt:=TAsphaltCells.Create;CountLinks:=0;
      for K:=0 to Ground.VertexCount-1 do begin
        if Ground.MatIdOf(K)<>GROUND_MAT_ASPHALT then Continue;
        Q:=Ground.PositionOf(K);Key:=BinKey(Floor(Q.X/CELL),Floor(Q.Z/CELL));
        if not Asphalt.TryGetValue(Key,Head) then Head:=-1;
        if CountLinks=Length(Links) then SetLength(Links,Max(512,CountLinks*2));
        Links[CountLinks].Vertex:=K;Links[CountLinks].Next:=Head;
        Asphalt.AddOrSetValue(Key,CountLinks);Inc(CountLinks);
      end;
      SetLength(Links,CountLinks);
    end;
    if Length(Links)=0 then Exit;
    LoX:=1e30;LoZ:=1e30;HiX:=-1e30;HiZ:=-1e30;
    for K:=0 to High(Poly.Outer) do begin
      LoX:=Min(LoX,Poly.Outer[K].X);HiX:=Max(HiX,Poly.Outer[K].X);
      LoZ:=Min(LoZ,Poly.Outer[K].Z);HiZ:=Max(HiZ,Poly.Outer[K].Z);
    end;
    X0:=Floor((LoX-EPS)/CELL);X1:=Floor((HiX+EPS)/CELL);
    Z0:=Floor((LoZ-EPS)/CELL);Z1:=Floor((HiZ+EPS)/CELL);
    if Int64(X1-X0+1)*(Z1-Z0+1)>Length(Links) then begin
      for Index:=0 to High(Links) do Mark(Links[Index].Vertex);
      Exit;
    end;
    for L:=Z0 to Z1 do for K:=X0 to X1 do
      if Asphalt.TryGetValue(BinKey(K,L),Item) then
        while Item>=0 do begin Mark(Links[Item].Vertex);Item:=Links[Item].Next end;
  end;
  function TryCar(P:TVector3;Yaw:Single;Seed:LongWord;Source:Int64;
    Flags:LongWord;const Poly:TPolygonMultipolygon;CheckRoad:Boolean):Boolean;
  var R:TTileVehicle;Dim,F,Right,Q,Other,OFwd,ORight:TVector3;
    BX,BZ,X,Z,K,A:Integer;List:TIndices;Key:Int64;
    Hit:TSurfaceHit;BY,MY,WX,WZ,Ref,QX,QZ,LowY,HighY:Single;
    Base:TCarFootprint;Heights:TContactHeights;DX,DZ,Sep:Single;
    NearbyColors:LongWord;
  begin
    Result:=False;if Count>=1200 then Exit;
    if Seed mod 100>=68 then Exit; { reproducible occupancy, with empty bays }
    R:=Default(TTileVehicle);R.Seed:=Seed;R.SourceId:=Source;R.Flags:=Flags;
    R.ModelId:=SelectPassengerVehicle(Seed);R.ColorId:=(Seed shr 16)mod VEHICLE_COLOR_COUNT;
    { Give adjacent, identical body types one new draw. Dimensions and
      contact positions below must be those of the final model. }
    if (Count>0) and (Cars[Count-1].ModelId=R.ModelId) and
      (Sqr(Cars[Count-1].Position.X-P.X)+Sqr(Cars[Count-1].Position.Z-P.Z)<12.25) then
      R.ModelId:=SelectPassengerVehicle(Seed xor $B12DF063);
    NearbyColors:=0;
    Dim:=VehicleDimensions(R.ModelId);F:=Vector3(Sin(Yaw),0,Cos(Yaw));Right:=Vector3(F.Z,0,-F.X);
    BX:=Floor(P.X/8);BZ:=Floor(P.Z/8);
    for Z:=BZ-1 to BZ+1 do for X:=BX-1 to BX+1 do
      if Bins.TryGetValue(BinKey(X,Z),List)then for K:=0 to High(List)do begin
        Other:=VehicleDimensions(Cars[List[K]].ModelId);
        Q:=Cars[List[K]].Position-P;OFwd:=Vector3(Sin(Cars[List[K]].Yaw),0,Cos(Cars[List[K]].Yaw));
        ORight:=Vector3(OFwd.Z,0,-OFwd.X);Sep:=-1e30;
        for A:=0 to 3 do begin
          case A of 0:QX:=F.X;1:QX:=Right.X;2:QX:=OFwd.X;else QX:=ORight.X end;
          case A of 0:QZ:=F.Z;1:QZ:=Right.Z;2:QZ:=OFwd.Z;else QZ:=ORight.Z end;
          Sep:=Max(Sep,Abs(Q.X*QX+Q.Z*QZ)-Dim.Z*0.5*Abs(F.X*QX+F.Z*QZ)-
            Dim.X*0.5*Abs(Right.X*QX+Right.Z*QZ)-Other.Z*0.5*Abs(OFwd.X*QX+OFwd.Z*QZ)-
            Other.X*0.5*Abs(ORight.X*QX+ORight.Z*QZ));
        end;
        if Sep<0.35 then Exit;
        if (R.ModelId=Cars[List[K]].ModelId) and (Sqr(Q.X)+Sqr(Q.Z)<36) then
          NearbyColors:=NearbyColors or (1 shl Cars[List[K]].ColorId);
      end;
    if (RoadIndex<>nil) and RoadIndex.BlocksParking(P.X,P.Z,F.X,F.Z,
      Dim.Z*0.5+0.15,Dim.X*0.5+0.15,CheckRoad) then Exit;
    if Sampler<>nil then Ref:=Sampler.SampleAtXZ(Projection,P.X,P.Z)
    else begin
      if not Surface.Sample(P.X,P.Z,Hit,False,-1e20)then Exit;
      Ref:=Hit.Position.Y;
    end;
    LowY:=1e30;HighY:=-1e30;
    for A:=0 to 8 do begin
      DX:=(A mod 3-1)*(Dim.X*0.5+0.15);DZ:=(A div 3-1)*(Dim.Z*0.5+0.15);
      Q:=P+Right*DX+F*DZ;
      if(Length(Poly.Outer)>0)and not Inside(Poly,Q.X,Q.Z)then Exit;
      if Buildings<>nil then begin
        WX:=Q.X;WZ:=Q.Z;
        if Buildings.TryPushOutXZ(WX,WZ,BY,MY,0.2)and(Ref<MY)and(Ref+Dim.Y>BY-0.3)then Exit;
      end;
      if not Surface.Sample(Q.X,Q.Z,Hit,False,Ref)or(Hit.Normal.Y<0.90)or(Hit.MaterialId=GROUND_MAT_WATER)or
        (Abs(Hit.Position.Y-Ref)>3)then Exit;
      LowY:=Min(LowY,Hit.Position.Y);HighY:=Max(HighY,Hit.Position.Y);
    end;
    if HighY-LowY>0.75 then Exit;
    if R.ModelId>=VEHICLE_PASSENGER_COUNT then Exit;
    Base:=ParkedFootprints[R.ModelId];
    for A:=0 to 3 do
    begin
      DX:=Base[A].X; DZ:=Base[A].Z;
      Q:=P+Right*DX+F*DZ;
      if not Surface.Sample(Q.X,Q.Z,Hit,False,Ref) or (Hit.Normal.Y<0.9) or
        (Hit.MaterialId=GROUND_MAT_WATER) or (Abs(Hit.Position.Y-Ref)>3) then Exit;
      Heights[A]:=Hit.Position.Y
    end;
    if not FitParkedAxles(Base,Heights,P.Y,R.Pitch,R.Roll) then Exit;
    for K:=1 to VEHICLE_COLOR_COUNT-1 do begin
      if (NearbyColors and (1 shl R.ColorId))=0 then Break;
      R.ColorId:=(R.ColorId+5) mod VEHICLE_COLOR_COUNT;
    end;
    R.Position:=P;R.Yaw:=Yaw;
    if Count=Length(Cars)then SetLength(Cars,Max(64,Count*2));Cars[Count]:=R;
    Key:=BinKey(BX,BZ);if not Bins.TryGetValue(Key,List)then List:=nil;
    SetLength(List,Length(List)+1);List[High(List)]:=Count;Bins.AddOrSetValue(Key,List);
    Inc(Count);Result:=True;
  end;
  procedure Area(const Poly:TPolygonMultipolygon;Source:Int64;SingleBay:Boolean;Tags:TOSMTags);
  var Grid:TParkingLayout;Row,Col,Attempt:Integer;U,V,Yaw:Single;
    P,Delta:TVector3;Seed,Flags:LongWord;Paint,Reverse:Boolean;
    Across,Along,Heading:Single;
    First:Integer;
  begin
    if not ParkingLayout(Poly,Grid) then Exit;
    with Grid do begin
    if SingleBay then begin
      P:=Vector3(CX/Length(Poly.Outer),0,CZ/Length(Poly.Outer));
      TryCar(P,ArcTan2(UX,UZ),VehicleHash(QWord(Source)),Source,0,Poly,False);Exit;
    end;
    { 5 m deep perpendicular rows separated by a 6 m manoeuvring aisle.
      Coordinates depend only on the complete OSM polygon, never tile clipping. }
    Paint:=(Tags.GetLower('markings')<>'no') and
      (Tags.GetLower('parking:markings')<>'no') and (Tags.GetLower('parking')<>'street_side')
      and ((Tags.GetLower('orientation')='')or(Tags.GetLower('orientation')='perpendicular'));
    First:=Count;
    Row:=0;Attempt:=0;V:=V0+PARKING_FIRST_ROW;Yaw:=ArcTan2(VX,VZ);
    while V<V1-2.5 do begin
      Col:=0;U:=U0+1.5;
      while U<U1-1.2 do begin
        if(Attempt and 255)=0 then CheckGenerationCancelled;Inc(Attempt);if Attempt>20000 then Exit;
        Seed:=VehicleHash(QWord(Source)xor(QWord(Row+1)*$9E3779B9)xor QWord(Col+1));
        { This is a generated bay inside a parking area. Neither individually
          mapped spaces nor vehicles following a kerb receive this offset. }
        Delta:=ParkingOffset(Seed,Reverse);
        Across:=U+Delta.X;Along:=V+Delta.Y;Heading:=Yaw+Delta.Z;
        Flags:=0;
        if Paint then Flags:=VEHICLE_PARKED_GRID;
        if Odd(Row) xor Reverse then begin
          Heading:=Heading+Pi;
          if Paint then Flags:=Flags or VEHICLE_GRID_REVERSED;
        end;
        P:=Vector3(UX*Across+VX*Along,0,UZ*Across+VZ*Along);
        TryCar(P,Heading,Seed,Source,Flags,Poly,True);
        Inc(Col);U:=U+PARKING_BAY_WIDTH;
      end;
      Inc(Row);V:=V+PARKING_ROW_STEP;
    end;
    if Paint and (Count-First>=2) then MarkPaving(Poly,Source);
    end;
  end;
  function SideTag(Tags:TOSMTags;const Side,Attr:string):string;
  begin
    Result:=Tags.GetLower('parking:'+Side+Attr);
    if Result='' then Result:=Tags.GetLower('parking:both'+Attr);
  end;
  procedure Street(Way:TOSMWay);
  var Side,K:Integer;PosTag,Orientation,Restriction,Legacy:string;Allow,Outside:Boolean;
    A,B:TOSMNode;P,Q,F,Right,At:TVector3;T,Len,Total,Station,Offset,Yaw,Width:Single;
    RP:TRoadParams;Info:TTrafficRoadInfo;Empty:TPolygonMultipolygon;Seed:LongWord;
  begin
    RP:=TRoadBuilder.ParseRoadParams(Way.Tags);Info:=ParseRoadTraffic(Way.Tags,RP.LanesForward,RP.LanesBackward);
    if not MotorRoad(Info)or((Info.Flags and(TRAFFIC_BRIDGE or TRAFFIC_TUNNEL))<>0)then Exit;
    Empty:=Default(TPolygonMultipolygon);Width:=RP.Width;
    for Side:=0 to 1 do begin
      if Side=0 then Legacy:='left' else Legacy:='right';
      PosTag:=SideTag(Way.Tags,Legacy,'');Orientation:=SideTag(Way.Tags,Legacy,':orientation');
      Restriction:=SideTag(Way.Tags,Legacy,':restriction');
      if(PosTag='')then begin
        Orientation:=Way.Tags.GetLower('parking:lane:'+Legacy);
        if Orientation='' then Orientation:=Way.Tags.GetLower('parking:lane:both');
        if(Orientation='parallel')or(Orientation='diagonal')or(Orientation='perpendicular')then PosTag:='lane';
      end;
      if(SideTag(Way.Tags,Legacy,':access')='no')or
        (SideTag(Way.Tags,Legacy,':motorcar')='no')or
        (SideTag(Way.Tags,Legacy,':access:conditional')<>'')or
        (SideTag(Way.Tags,Legacy,':motorcar:conditional')<>'')then Continue;
      Allow:=(PosTag='lane')or(PosTag='street_side')or(PosTag='shoulder');
      if not Allow or(Restriction<>'')or(SideTag(Way.Tags,Legacy,':restriction:conditional')<>'')or
        (SideTag(Way.Tags,Legacy,':conditional')<>'')then Continue;
      { Kerb parking needs explicit pavement width. Do not put cars over a footway. }
      if(Orientation<>'')and(Orientation<>'parallel')then Continue;
      Outside:=PosTag<>'lane';if(Width<7)and not Outside then Continue;
      Total:=0;
      for K:=0 to High(Way.NodeRefs)-1 do begin
        A:=Data.FindNode(Way.NodeRefs[K]);B:=Data.FindNode(Way.NodeRefs[K+1]);if(A=nil)or(B=nil)then Continue;
        P:=NodePlanePos(Data,A,Projection);Q:=NodePlanePos(Data,B,Projection);F:=Q-P;Len:=Sqrt(Sqr(F.X)+Sqr(F.Z));
        if Len<0.01 then Continue;F:=F/Len;Right:=TrafficRight(F);
        { Geographic right uses the same west-positive frame as motor lanes. }
        Offset:=Width*0.5-1.2;if Outside then Offset:=Width*0.5+1.3;
        if Side=0 then Offset:=-Offset;
        Station:=Ceil((Total+5.5)/6.5)*6.5;
        while Station<Total+Len-5.5 do begin
          T:=Station-Total;At:=P+F*T+Right*Offset;Yaw:=ArcTan2(F.X,F.Z);
          if Side=0 then Yaw:=Yaw+Pi;
          if Orientation='perpendicular' then Yaw:=Yaw+Pi*0.5
          else if Orientation='diagonal' then Yaw:=Yaw+Pi*0.25;
          { Angled on-road bays require an explicit separate parking polygon. }
          if Outside or((Orientation='')or(Orientation='parallel'))then begin
            Seed:=VehicleHash(QWord(Way.Id)xor QWord(Round(Station*10))xor(QWord(Side+1)shl 40));
            TryCar(At,Yaw,Seed,Way.Id,VEHICLE_PARKED_ROADSIDE,Empty,False);
          end;
          Station:=Station+6.5;
        end;
        Total:=Total+Len;
      end;
    end;
  end;
  procedure SortWays(L,R:Integer);
  var A,B:Integer;Pivot:Int64;Tmp:TOSMWay;
  begin
    A:=L;B:=R;Pivot:=Ways[(L+R)div 2].Id;
    repeat while Ways[A].Id<Pivot do Inc(A);while Ways[B].Id>Pivot do Dec(B);
      if A<=B then begin Tmp:=Ways[A];Ways[A]:=Ways[B];Ways[B]:=Tmp;Inc(A);Dec(B)end;
    until A>B;
    if L<B then SortWays(L,B);if A<R then SortWays(A,R);
  end;
  procedure SortRelations(L,R:Integer);
  var A,B:Integer;Pivot:Int64;Tmp:TOSMRelation;
  begin
    A:=L;B:=R;Pivot:=Relations[(L+R)div 2].Id;
    repeat while Relations[A].Id<Pivot do Inc(A);while Relations[B].Id>Pivot do Dec(B);
      if A<=B then begin Tmp:=Relations[A];Relations[A]:=Relations[B];Relations[B]:=Tmp;Inc(A);Dec(B)end;
    until A>B;
    if L<B then SortRelations(L,B);if A<R then SortRelations(A,R);
  end;

begin
  Result:=nil;Cars:=nil;Count:=0;
  if(Data=nil)or(Projection=nil)or(Surface=nil)then Exit;
  Asphalt:=nil;Links:=nil;
  Bins:=TBins.Create;Members:=TIdSet.Create;
  try
    SetLength(Ways,Data.Ways.Count);N:=0;for W in Data.Ways.Values do begin Ways[N]:=W;Inc(N)end;
    if N>1 then SortWays(0,N-1);
    SetLength(Relations,Data.Relations.Count);N:=0;for Rel in Data.Relations.Values do begin Relations[N]:=Rel;Inc(N)end;
    if N>1 then SortRelations(0,N-1);
    { Explicit spaces first, so a coarse parking area never overlaps them. }
    for Pass:=0 to 1 do begin
      for I:=0 to High(Ways)do begin
        if(I and 127)=0 then CheckGenerationCancelled;W:=Ways[I];
        if not W.IsClosed then Continue;
        if(W.Tags.GetLower('access')='no')or(W.Tags.Get('access:conditional')<>'')or
          (W.Tags.Get('parking_space')<>'')then Continue;
        if((Pass=0)and(W.Tags.GetLower('amenity')='parking_space'))or
          ((Pass=1)and SurfaceParking(W.Tags)and not Members.ContainsKey(W.Id))then begin
          MP:=BuildMultipolygonFromWay(W,Data,Projection);Area(MP,W.Id,Pass=0,W.Tags);
        end;
      end;
      if Pass=0 then for I:=0 to High(Relations)do begin
        Rel:=Relations[I];if not SurfaceParking(Rel.Tags)then Continue;
        Polys:=BuildMultipolygonsFromRelation(Rel,Data,Projection);
        for J:=0 to High(Polys)do Area(Polys[J],-Rel.Id,False,Rel.Tags);
        for J:=0 to High(Rel.Members)do if Rel.Members[J].Kind=omkWay then
          Members.AddOrSetValue(Rel.Members[J].Ref,True);
      end;
    end;
    for I:=0 to High(Ways)do begin if(I and 127)=0 then CheckGenerationCancelled;Street(Ways[I])end;
    SetLength(Cars,Count);Result:=Cars;
  finally Asphalt.Free;Members.Free;Bins.Free end;
end;
end.

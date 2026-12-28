unit Osm3dOsmIndex;

{ ЕДИНЫЙ пер-блочный индекс дорог поверх TOSMDataset.

  Мотивация. Несколько потребителей независимо сканировали ВЕСЬ датасет
  на каждый свой объект — класс O(объектов × датасета):
    - остановки (модели POI и таблички): ComputeStopPlacement обходил все
      ways × узлы на каждую остановку (~24 с из ~26 с фазы табличек);
    - мосты: FindApproach на КАЖДЫЙ конец КАЖДОГО моста обходил все ways
      с ParseRoadParams (строковый разбор тегов!) и все их узлы — на
      мостатых блоках ~14 с однопоточной работы.
  Вместо трёх ad-hoc индексов — один общий: строится ОДИН раз на блок
  (TGeometryBuilder.Build, сразу после решётки узлов), после Build
  read-only и потому безопасен для параллельных категорий пула.

  Содержимое:
    - кэш классификации: WayId -> Ord(TRoadKind), один ParseRoadParams
      на way за блок вместо тысяч;
    - adjacency: NodeId -> список (дорожный way, позиция узла) — запрос
      «какие дороги проходят через узел» становится O(степени узла);
    - CSR-сетка (ячейка 64 м) всех путей. Остановки и фонари используют
      проезжие сегменты, парковки учитывают также грунтовки и дорожки;
    - координаты POI-остановок (platform/bus_stop) для дедупа
      stop_position.

  Координаты — через NodePlanePos (int-first решётка при её наличии). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math,
  Generics.Collections,
  CastleVectors,
  Osm3dGeoMath,       { TLocalProjection }
  Osm3dOsmData,       { TOSMDataset/Way/Node, NodePlanePos }
  Osm3dGeomRoads;     { TRoadBuilder.ParseRoadParams, TRoadKind }

type
  TRoadAdjEntry = record
    Way: TOSMWay;
    Pos: Integer;      { позиция узла в Way.NodeRefs }
  end;
  TRoadAdjArray = array of TRoadAdjEntry;

  TIdxSeg = record
    Ax, Az, Bx, Bz, ParkingMargin: Single;
    Vehicular: Boolean;
  end;

  TOsmRoadIndex = class
  private
    type
      TPortal = record
        X,Z,UX,UZ,Half:Single;
        Node:Int64
      end;
      TAdjMap  = specialize TDictionary<Int64, TRoadAdjArray>;
      TKindMap = specialize TDictionary<Int64, Integer>;
    const
      GRID_CELL_M = 64.0;   { ячейка сетки; запрос ±40 м покрывает <= 3x3 }
  private
    FAdj:  TAdjMap;
    FKind: TKindMap;
    FSegs: array of TIdxSeg;
    FSegN, FVehicleN: Integer;
    FMaxParkingMargin: Single;
    FGridMinX, FGridMinZ: Single;
    FCellsX, FCellsZ: Integer;
    FCellStart: array of Integer;   { CSR-префиксы, FCellsX*FCellsZ + 1 }
    FCellSegs:  array of Integer;
    FPoiX, FPoiZ: array of Single;
    FPoiN: Integer;
    FPortals:array of TPortal;
  public
    constructor Build(ADataset: TOSMDataset; AProjection: TLocalProjection);
    destructor Destroy; override;

    { Ord(TRoadKind) дорожного way; -1 — way не дорога или неизвестен. }
    function RoadKindOrd(AWayId: Int64): Integer;

    { Дорожные ways (Kind<>rkNone), проходящие через узел. False — узел
      не принадлежит ни одной дороге. Список read-only. }
    function AdjOf(ANodeId: Int64; out AList: TRoadAdjArray): Boolean;

    { Ближайший к (APx,APz) сегмент ПРОЕЗЖЕЙ дороги в радиусе AMaxSearch.
      AQx/AQz — ближайшая точка на сегменте, AEx/AEz — вектор сегмента. }
    function NearestVehicularSeg(APx, APz, AMaxSearch: Single;
      out AQx, AQz, AEx, AEz: Single): Boolean;

    { Есть ли POI-остановка (platform/bus_stop) в радиусе ARadius. }
    { Project the entire proposed car footprint against mapped corridors.
      Explicit roadside bays may overlap their motor lane, never a path. }
    { First part of a transverse retaining wall inside a motor tunnel
      opening, expressed in metres along the wall. }
    function PortalGap(X,Z,UX,UZ,StartM,EndM:Single;out A,B:Single):Boolean;
    function BlocksParking(X,Z,FX,FZ,HalfLen,HalfWidth:Single; CheckMotor:Boolean):Boolean;
    function HasPoiStopWithin(APx, APz, ARadius: Single): Boolean;

    property VehicularSegCount: Integer read FVehicleN;
    property PoiStopCount: Integer read FPoiN;
  end;

implementation

{ фильтр «проезжей» дороги для остановок — 1:1 со старым строковым
  фильтром ComputeStopPlacement (автобус смотрит на проезжую часть) }
function VehicularHighway(const AHwy: string): Boolean;
begin
  Result := (AHwy <> '') and (AHwy <> 'footway') and (AHwy <> 'path')
    and (AHwy <> 'cycleway') and (AHwy <> 'steps') and (AHwy <> 'pedestrian')
    and (AHwy <> 'bridleway') and (AHwy <> 'corridor')
    and (AHwy <> 'platform') and (AHwy <> 'track');
end;

{ POI-остановка — точная копия BusStopIsPoiNode из Osm3dGeomPOI (та функция
  в implementation-секции; дублируем четыре сравнения, а не тянем юнит) }
function PoiStopNode(const ATags: TOSMTags): Boolean;
var
  V: string;
begin
  if ATags.GetLower('highway') = 'bus_stop' then Exit(True);
  if ATags.GetLower('highway') = 'platform' then Exit(True);
  V := ATags.GetLower('public_transport');
  Result := (V = 'platform') or (V = 'station');
end;

constructor TOsmRoadIndex.Build(ADataset: TOSMDataset;
  AProjection: TLocalProjection);
var
  Way:  TOSMWay;
  Node: TOSMNode;
  RP:   TRoadParams;
  KindOrd, I, SegCap, K, AdjN: Integer;
  Lst:  TRoadAdjArray;
  AdjCnt: TKindMap;   { фактические степени узлов (Length в FAdj — ёмкость) }
  CntPair: specialize TPair<Int64, Integer>;
  P:    TVector3;
  PrevOK, HaveBox, Vehic, Bore: Boolean;
  PortalCount: Integer;
  Ax, Az, Bx, Bz, Margin: Single;
  MinX, MinZ, MaxX, MaxZ: Single;
  CX0, CX1, CZ0, CZ1, CX, CZ, CI: Integer;

  procedure AddPortal(X,Z,DX,DZ:Single;Id:Int64);
  var Run:Single;
  begin
    Run:=Hypot(DX,DZ);if Run<0.01 then Exit;
    if PortalCount=Length(FPortals) then SetLength(FPortals,PortalCount*2+8);
    with FPortals[PortalCount] do begin
      UX:=DX/Run;UZ:=DZ/Run;Half:=RP.Width*0.5+0.28;Node:=Id
    end;
    FPortals[PortalCount].X:=X;FPortals[PortalCount].Z:=Z;
    Inc(PortalCount)
  end;

  procedure KeepOuterPortals;
  var N,J,Other,Used:Integer;A:TRoadAdjArray;W:TOSMWay;
  begin
    Used:=0;
    for N:=0 to PortalCount-1 do begin
      Other:=0;
      if FAdj.TryGetValue(FPortals[N].Node,A) then
        for J:=0 to High(A) do begin
          W:=A[J].Way;
          if ((A[J].Pos=0) or (A[J].Pos=High(W.NodeRefs))) and
             OsmWayIsTunnel(W.Tags) and (W.Tags.GetLower('tunnel')<>'building_passage') and
             (TRoadBuilder.ParseRoadParams(W.Tags).Kind in [rkMajor,rkSecondary,rkMinor,rkService]) then
            Inc(Other)
        end;
      if Other>1 then Continue;
      FPortals[Used]:=FPortals[N];Inc(Used)
    end;
    SetLength(FPortals,Used)
  end;

  procedure CellRangeOf(const S: TIdxSeg; out AX0, AZ0, AX1, AZ1: Integer);
  var
    LoX, HiX, LoZ, HiZ: Single;
  begin
    if S.Ax < S.Bx then begin LoX := S.Ax; HiX := S.Bx; end
    else begin LoX := S.Bx; HiX := S.Ax; end;
    if S.Az < S.Bz then begin LoZ := S.Az; HiZ := S.Bz; end
    else begin LoZ := S.Bz; HiZ := S.Az; end;
    AX0 := Trunc((LoX - FGridMinX) / GRID_CELL_M);
    AX1 := Trunc((HiX - FGridMinX) / GRID_CELL_M);
    AZ0 := Trunc((LoZ - FGridMinZ) / GRID_CELL_M);
    AZ1 := Trunc((HiZ - FGridMinZ) / GRID_CELL_M);
    if AX0 < 0 then AX0 := 0;
    if AZ0 < 0 then AZ0 := 0;
    if AX1 >= FCellsX then AX1 := FCellsX - 1;
    if AZ1 >= FCellsZ then AZ1 := FCellsZ - 1;
  end;

begin
  inherited Create;
  FAdj  := TAdjMap.Create;
  FKind := TKindMap.Create;
  FSegs := nil; FSegN := 0; FVehicleN := 0; FMaxParkingMargin := 0;
  FCellStart := nil; FCellSegs := nil;
  FPoiX := nil; FPoiZ := nil; FPoiN := 0;
  FGridMinX := 0; FGridMinZ := 0;
  FCellsX := 1; FCellsZ := 1;

  if (ADataset = nil) or (AProjection = nil) then
  begin
    SetLength(FCellStart, 2);
    FCellStart[0] := 0; FCellStart[1] := 0;
    Exit;
  end;

  { adjacency-списки: Length — ёмкость, фактическая степень в AdjCnt;
    блочный рост удвоением, trim до степени после основного цикла }
  AdjCnt := TKindMap.Create;
  try
  { один проход по ways: классификация + adjacency + сегменты проезжих }
  SegCap := 0;PortalCount:=0;
  HaveBox := False;
  MinX := 0; MinZ := 0; MaxX := 0; MaxZ := 0;
  for Way in ADataset.Ways.Values do
  begin
    if (Way = nil) or (Length(Way.NodeRefs) = 0) then Continue;
    RP := TRoadBuilder.ParseRoadParams(Way.Tags);
    if RP.Kind = rkNone then Continue;
    KindOrd := Ord(RP.Kind);
    FKind.AddOrSetValue(Way.Id, KindOrd);

    { adjacency: каждое вхождение узла (само-петли дают два входа —
      семантика 1:1 со старым полным сканом FindApproach) }
    for I := 0 to High(Way.NodeRefs) do
    begin
      if not FAdj.TryGetValue(Way.NodeRefs[I], Lst) then Lst := nil;
      if not AdjCnt.TryGetValue(Way.NodeRefs[I], AdjN) then AdjN := 0;
      if AdjN >= Length(Lst) then
      begin
        if Length(Lst) = 0 then SetLength(Lst, 4)
        else SetLength(Lst, Length(Lst) * 2);
        FAdj.AddOrSetValue(Way.NodeRefs[I], Lst);
      end;
      Lst[AdjN].Way := Way;
      Lst[AdjN].Pos := I;
      AdjCnt.AddOrSetValue(Way.NodeRefs[I], AdjN + 1);
    end;

    if (Length(Way.NodeRefs)<2) or not Way.Tags.HasKey('highway') then Continue;
    Vehic := VehicularHighway(Way.Tags.GetLower('highway'));
    Margin := 0;
    if not OsmWayIsBridge(Way.Tags) and not Way.Tags.HasKeyValue('area','yes') and
       (not Way.Tags.HasKey('tunnel') or Way.Tags.HasKeyValue('tunnel','no')) then
    begin
      Margin := Max(1.35, RP.Width*0.5 + 0.55);
      if Vehic then Margin := Max(2.5,Margin);
      FMaxParkingMargin := Max(FMaxParkingMargin,Margin)
    end;
    if (not Vehic) and (Margin=0) then Continue;
    Bore:=Vehic and (RP.Kind in [rkMajor,rkSecondary,rkMinor,rkService]) and
      OsmWayIsTunnel(Way.Tags) and (Way.Tags.GetLower('tunnel')<>'building_passage');
    PrevOK := False;
    Ax := 0; Az := 0;
    for I := 0 to High(Way.NodeRefs) do
    begin
      Node := ADataset.FindNode(Way.NodeRefs[I]);
      if Node = nil then begin PrevOK := False; Continue; end;
      P := NodePlanePos(ADataset, Node, AProjection);
      Bx := P.X; Bz := P.Z;
      if PrevOK then
      begin
        if Bore then begin
          if I=1 then AddPortal(Ax,Az,Bx-Ax,Bz-Az,Way.NodeRefs[0]);
          if I=High(Way.NodeRefs) then AddPortal(Bx,Bz,Ax-Bx,Az-Bz,Way.NodeRefs[I])
        end;
        if FSegN >= SegCap then
        begin
          if SegCap = 0 then SegCap := 4096 else SegCap := SegCap * 2;
          SetLength(FSegs, SegCap);
        end;
        FSegs[FSegN].Ax := Ax; FSegs[FSegN].Az := Az;
        FSegs[FSegN].Bx := Bx; FSegs[FSegN].Bz := Bz;
        FSegs[FSegN].Vehicular := Vehic;
        FSegs[FSegN].ParkingMargin := Margin;
        if Vehic then Inc(FVehicleN);
        Inc(FSegN);
        if not HaveBox then
        begin
          MinX := Ax; MaxX := Ax; MinZ := Az; MaxZ := Az; HaveBox := True;
        end;
        if Ax < MinX then MinX := Ax else if Ax > MaxX then MaxX := Ax;
        if Bx < MinX then MinX := Bx else if Bx > MaxX then MaxX := Bx;
        if Az < MinZ then MinZ := Az else if Az > MaxZ then MaxZ := Az;
        if Bz < MinZ then MinZ := Bz else if Bz > MaxZ then MaxZ := Bz;
      end;
      Ax := Bx; Az := Bz; PrevOK := True;
    end;
  end;

  { trim adjacency-ёмкостей до фактических степеней }
  for CntPair in AdjCnt do
  begin
    Lst := FAdj[CntPair.Key];
    SetLength(Lst, CntPair.Value);
    FAdj[CntPair.Key] := Lst;
  end;
  KeepOuterPortals;
  finally
    AdjCnt.Free;
  end;

  { CSR-сетка: счёт -> префиксы -> раскладка (со сдвигом и откатом) }
  if HaveBox then
  begin
    FGridMinX := MinX;
    FGridMinZ := MinZ;
    FCellsX := Trunc((MaxX - MinX) / GRID_CELL_M) + 1;
    FCellsZ := Trunc((MaxZ - MinZ) / GRID_CELL_M) + 1;
    if FCellsX < 1 then FCellsX := 1;
    if FCellsZ < 1 then FCellsZ := 1;
  end;
  SetLength(FCellStart, FCellsX * FCellsZ + 1);
  for I := 0 to High(FCellStart) do FCellStart[I] := 0;
  for I := 0 to FSegN - 1 do
  begin
    CellRangeOf(FSegs[I], CX0, CZ0, CX1, CZ1);
    for CZ := CZ0 to CZ1 do
      for CX := CX0 to CX1 do
        Inc(FCellStart[CZ * FCellsX + CX + 1]);
  end;
  for I := 1 to High(FCellStart) do
    FCellStart[I] := FCellStart[I] + FCellStart[I - 1];
  SetLength(FCellSegs, FCellStart[High(FCellStart)]);
  for I := 0 to FSegN - 1 do
  begin
    CellRangeOf(FSegs[I], CX0, CZ0, CX1, CZ1);
    for CZ := CZ0 to CZ1 do
      for CX := CX0 to CX1 do
      begin
        CI := CZ * FCellsX + CX;
        FCellSegs[FCellStart[CI]] := I;
        Inc(FCellStart[CI]);
      end;
  end;
  for I := High(FCellStart) downto 1 do
    FCellStart[I] := FCellStart[I - 1];
  FCellStart[0] := 0;

  { POI-остановки для дедупа stop_position }
  K := 0;
  for Node in ADataset.Nodes.Values do
  begin
    if Node.Tags.Count = 0 then Continue;
    if not PoiStopNode(Node.Tags) then Continue;
    if K >= Length(FPoiX) then
    begin
      if Length(FPoiX) = 0 then
      begin
        SetLength(FPoiX, 64); SetLength(FPoiZ, 64);
      end
      else
      begin
        SetLength(FPoiX, Length(FPoiX) * 2);
        SetLength(FPoiZ, Length(FPoiZ) * 2);
      end;
    end;
    P := NodePlanePos(ADataset, Node, AProjection);
    FPoiX[K] := P.X;
    FPoiZ[K] := P.Z;
    Inc(K);
  end;
  FPoiN := K;
end;

function TOsmRoadIndex.PortalGap(X,Z,UX,UZ,StartM,EndM:Single;out A,B:Single):Boolean;
var I:Integer;DX,DZ,Across,Centre,Along,Extent,L,H:Single;
begin
  Result:=False;A:=EndM;B:=EndM;
  for I:=0 to High(FPortals) do begin
    DX:=FPortals[I].X-X;DZ:=FPortals[I].Z-Z;
    Along:=DX*UX+DZ*UZ;
    if (Along<StartM-FPortals[I].Half-3) or (Along>EndM+FPortals[I].Half+3) then Continue;
    Across:=UX*FPortals[I].UZ-UZ*FPortals[I].UX;
    if Abs(Across)<0.80 then Continue;  { keep longitudinal wings }
    Centre:=(DX*FPortals[I].UZ-DZ*FPortals[I].UX)/Across;
    if Abs((Centre*UX-DX)*FPortals[I].UX+(Centre*UZ-DZ)*FPortals[I].UZ)>2.5 then Continue;
    Extent:=FPortals[I].Half/Abs(Across);
    L:=Max(StartM,Centre-Extent);H:=Min(EndM,Centre+Extent);
    if (H-L<0.001) or (L>A) then Continue;
    if Result and (L=A) then B:=Max(B,H) else begin A:=L;B:=H end;
    Result:=True
  end
end;

destructor TOsmRoadIndex.Destroy;
begin
  FAdj.Free;
  FKind.Free;
  inherited;
end;

function TOsmRoadIndex.RoadKindOrd(AWayId: Int64): Integer;
begin
  if not FKind.TryGetValue(AWayId, Result) then Result := -1;
end;

function TOsmRoadIndex.AdjOf(ANodeId: Int64;
  out AList: TRoadAdjArray): Boolean;
begin
  Result := FAdj.TryGetValue(ANodeId, AList);
  if not Result then AList := nil;
end;

function TOsmRoadIndex.NearestVehicularSeg(APx, APz, AMaxSearch: Single;
  out AQx, AQz, AEx, AEz: Single): Boolean;
var
  CX0, CX1, CZ0, CZ1, CX, CZ, CI, K, SI: Integer;
  Ax, Az, Bx, Bz, ex, ez, len2, t, qx, qz, dx, dz, d2, bestD2: Single;
begin
  Result := False;
  AQx := 0; AQz := 0; AEx := 0; AEz := 0;
  if FSegN = 0 then Exit;

  CX0 := Trunc((APx - AMaxSearch - FGridMinX) / GRID_CELL_M);
  CX1 := Trunc((APx + AMaxSearch - FGridMinX) / GRID_CELL_M);
  CZ0 := Trunc((APz - AMaxSearch - FGridMinZ) / GRID_CELL_M);
  CZ1 := Trunc((APz + AMaxSearch - FGridMinZ) / GRID_CELL_M);
  if CX0 < 0 then CX0 := 0;
  if CZ0 < 0 then CZ0 := 0;
  if CX1 >= FCellsX then CX1 := FCellsX - 1;
  if CZ1 >= FCellsZ then CZ1 := FCellsZ - 1;
  if (CX0 > CX1) or (CZ0 > CZ1) then Exit;

  bestD2 := AMaxSearch * AMaxSearch;
  for CZ := CZ0 to CZ1 do
    for CX := CX0 to CX1 do
    begin
      CI := CZ * FCellsX + CX;
      for K := FCellStart[CI] to FCellStart[CI + 1] - 1 do
      begin
        SI := FCellSegs[K];
        if not FSegs[SI].Vehicular then Continue;
        Ax := FSegs[SI].Ax; Az := FSegs[SI].Az;
        Bx := FSegs[SI].Bx; Bz := FSegs[SI].Bz;
        ex := Bx - Ax; ez := Bz - Az;
        len2 := ex * ex + ez * ez;
        if len2 <= 1.0e-9 then Continue;
        t := ((APx - Ax) * ex + (APz - Az) * ez) / len2;
        if t < 0 then t := 0 else if t > 1 then t := 1;
        qx := Ax + ex * t; qz := Az + ez * t;
        dx := APx - qx; dz := APz - qz;
        d2 := dx * dx + dz * dz;
        { сегмент может лежать в нескольких посещённых ячейках — повтор
          даёт тот же минимум, дедуп не нужен }
        if d2 < bestD2 then
        begin
          bestD2 := d2;
          Result := True;
          AQx := qx; AQz := qz; AEx := ex; AEz := ez;
        end;
      end;
    end;
end;

function TOsmRoadIndex.BlocksParking(X,Z,FX,FZ,HalfLen,HalfWidth:Single;
  CheckMotor:Boolean):Boolean;
var
  Radius,AX,AZ,BX,BZ,DX,DZ,U0,U1,V0,V1,HL,HW:Single;
  X0,X1,Z0,Z1,CX,CZ,CI,K:Integer;
begin
  Result:=False;
  if (FSegN=0) or (FMaxParkingMargin<=0) then Exit;
  Radius:=Hypot(HalfLen+FMaxParkingMargin,HalfWidth+FMaxParkingMargin);
  X0:=Max(0,Floor((X-Radius-FGridMinX)/GRID_CELL_M));
  X1:=Min(FCellsX-1,Floor((X+Radius-FGridMinX)/GRID_CELL_M));
  Z0:=Max(0,Floor((Z-Radius-FGridMinZ)/GRID_CELL_M));
  Z1:=Min(FCellsZ-1,Floor((Z+Radius-FGridMinZ)/GRID_CELL_M));
  for CZ:=Z0 to Z1 do for CX:=X0 to X1 do
  begin
    CI:=CZ*FCellsX+CX;
    for K:=FCellStart[CI] to FCellStart[CI+1]-1 do
    begin
      with FSegs[FCellSegs[K]] do
      begin
        if (ParkingMargin<=0) or (Vehicular and not CheckMotor) then Continue;
        HL:=HalfLen+ParkingMargin; HW:=HalfWidth+ParkingMargin
      end;
      AX:=FSegs[FCellSegs[K]].Ax-X; AZ:=FSegs[FCellSegs[K]].Az-Z;
      BX:=FSegs[FCellSegs[K]].Bx-X; BZ:=FSegs[FCellSegs[K]].Bz-Z;
      { Separating axes of the expanded rectangle and the route segment.
        This catches a diagonal path even when every footprint corner misses. }
      U0:=AX*FX+AZ*FZ; U1:=BX*FX+BZ*FZ;
      if (Min(U0,U1)>HL) or (Max(U0,U1)< -HL) then Continue;
      V0:=AX*FZ-AZ*FX; V1:=BX*FZ-BZ*FX;
      if (Min(V0,V1)>HW) or (Max(V0,V1)< -HW) then Continue;
      DX:=U1-U0; DZ:=V1-V0;
      if Abs(U0*DZ-V0*DX)<=HL*Abs(DZ)+HW*Abs(DX) then Exit(True)
    end
  end
end;

function TOsmRoadIndex.HasPoiStopWithin(APx, APz, ARadius: Single): Boolean;
var
  I: Integer;
  dx, dz: Single;
begin
  Result := False;
  for I := 0 to FPoiN - 1 do
  begin
    dx := FPoiX[I] - APx;
    dz := FPoiZ[I] - APz;
    if dx * dx + dz * dz <= ARadius * ARadius then Exit(True);
  end;
end;

end.

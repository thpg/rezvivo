program BridgeFootprintTests;
{$mode objfpc}{$H+}{$codepage UTF8}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh,
  Osm3dGeomRoads, Osm3dGeomFences, Osm3dGeomBridges, Osm3dBridgeDetails,
  Osm3dGroundComposite, Osm3dVehicleData;
var Checks:Integer;

procedure Check(OK:Boolean;const Msg:string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(Msg)
end;

function Span(Id:Int64;Material:Integer;W,Z,Y:Single;Reverse:Boolean=False):TBridgeSpec;
var I:Integer;
begin
  Result:=Default(TBridgeSpec);
  with Result do begin
    WayId:=Id;Width:=W;Result.Mat:=Material;UVScaleY:=1;UVMaxX:=1;
    Details:=ReadBridgeDetails('');
    SetLength(Center,2);SetLength(CenterY,2);SetLength(AccumLen,2);
    for I:=0 to 1 do begin
      if Reverse then Center[I].X:=20-I*20 else Center[I].X:=I*20;
      Center[I].Z:=Z;CenterY[I]:=Y;AccumLen[I]:=I*20
    end
  end
end;

procedure Bank;
var C:TGroundCompositeMesh;F:TFenceMeshes;S:TBridgeSpecArray;
    Ways:TRoadCenterlineSegArray;I,J,T,Id:Integer;A,B,D:TVector3;
    Area:array[0..8]of Double;N:Double;
  procedure Sheet(Way,M:Integer;Height:Single);
  var V:TMeshVertex;Idx:array[0..3]of Integer;K:Integer;
  begin
    V.OsmId:=Way;V.Normal:=Vector3(0,1,0);
    for K:=0 to 3 do begin
      V.Position:=Vector3(-5+30*Ord(K>=2),Height,-5+10*Ord(K in [1,2]));
      V.UV:=Vector2(V.Position.X,V.Position.Z);
      Idx[K]:=C.AppendVertex(V,M)
    end;
    C.AppendTriangle(Idx[0],Idx[1],Idx[2],1000+Way);
    C.AppendTriangle(Idx[0],Idx[2],Idx[3],1000+Way)
  end;
begin
  SetLength(S,1);S[0]:=Span(8,GROUND_MAT_ROAD_MAJOR,8,0,10);
  SetLength(Ways,2);Ways[0].WayId:=4;Ways[0].Traffic.Layer:=-1;
  Ways[1].WayId:=5;Ways[1].Traffic.Flags:=TRAFFIC_TUNNEL;
  C:=TGroundCompositeMesh.Create;F:=Default(TFenceMeshes);
  try
    Sheet(0,GROUND_MAT_TERRAIN,10.35);
    Sheet(1,GROUND_MAT_ROAD_MINOR,9.8);
    Sheet(2,GROUND_MAT_ROAD_FOOTWAY,7.9);
    Sheet(3,GROUND_MAT_WATER,9.99);
    Sheet(4,GROUND_MAT_ROAD_MINOR,9.9);
    Sheet(5,GROUND_MAT_ROAD_MINOR,9.75);
    Sheet(6,GROUND_MAT_ROAD_RAILWAY,9.7);
    Sheet(7,GROUND_MAT_ROAD_FOOTWAY,10.25);
    TBridgeBuilder.Emit(S,C,F,False,nil,Ways);
    FillChar(Area,SizeOf(Area),0);
    for T:=0 to C.TriangleCount-1 do begin
      I:=C.Indices[3*T];Id:=C.OsmIdOf(I);
      A:=C.PositionOf(I);B:=C.PositionOf(C.Indices[3*T+1]);D:=C.PositionOf(C.Indices[3*T+2]);
      N:=TVector3.CrossProduct(B-A,D-A).Y;
      Check(N>0,'inverted or degenerate fragment');
      Area[Id]+=N*0.5;
      if Id=8 then Continue;
      Check(C.TriTileKeyOf(T)=1000+Id,'tile attribution');
      for J:=0 to 2 do begin
        I:=C.Indices[3*T+J];A:=C.PositionOf(I);
        Check(C.OsmIdOf(I)=Id,'OSM id');
        Check((Abs(C.UVOf(I).X-A.X)<0.0001) and (Abs(C.UVOf(I).Y-A.Z)<0.0001),'UVs');
        if (Id in [1,7]) and (Abs(A.Z)<4.001) and
           ((Abs(A.X)<0.001) or (Abs(A.X-20)<0.001)) then
          Check(Abs(A.Y-10)<0.001,'cut height at approach')
      end
    end;
    for I:=0 to 8 do begin
      if I=8 then N:=160 else if I in [0,1,7] then N:=140 else N:=300;
      Check(Abs(Area[I]-N)<0.001,'coverage of surface '+IntToStr(I))
    end
  finally C.Free end
end;

procedure Walkways;
var S:TBridgeSpecArray;Pass,I:Integer;F:TFenceMeshes;C:TGroundCompositeMesh;
begin
  SetLength(S,2);
  for Pass:=0 to 6 do begin
    S[0]:=Span(10,GROUND_MAT_ROAD_MAJOR,8,0,10);
    S[1]:=Span(11,GROUND_MAT_ROAD_FOOTWAY,2.4,-4,10.38,Pass<>0);
    case Pass of
      2:S[1].Layer:=1;
      3:S[1].CenterY[1]:=12;
      4:S[0].ExplicitDetails:=True;
      5:S[1].WeldJoints:=True;
      6:S[1].Center[1].Z:=-7
    end;
    TBridgeBuilder.JoinWalkways(S);
    if Pass>1 then begin
      Check((S[1].CurbSign=0) and (S[0].Details.PositiveRail=brConcrete),'independent bridge changed');
      Continue
    end;
    Check(Abs(S[1].Width-1.2)<0.001,'sidewalk width');
    Check((S[0].Details.PositiveRail=brNone) and (S[0].Details.NegativeRail=brConcrete),'road railing');
    Check((S[1].Details.PositiveRail=brNone)=(Pass=1),'path direction');
    Check((S[1].Details.NegativeRail=brNone)=(Pass=0),'path outer guard');
    Check(Abs(S[1].CenterY[0]-10.14)<0.001,'curb height');
    Check(Abs(S[1].CurbEdge[0].Z+4)<0.001,'common edge');
    F:=Default(TFenceMeshes);C:=TGroundCompositeMesh.Create;
    try
      TBridgeBuilder.Emit(S,C,F,True,nil);
      Check(C.TriangleCount=6,'two surfaces and one curb');
      Check(C.MatIdOf(C.Indices[12])=GROUND_MAT_PAVEMENT,'curb material');
      Check(TVector3.CrossProduct(C.PositionOf(C.Indices[13])-C.PositionOf(C.Indices[12]),
        C.PositionOf(C.Indices[14])-C.PositionOf(C.Indices[12])).Z>0,'curb faces the street');
      Check(Length(F.TileAnchors)=2,'two external parapets')
    finally
      for I:=0 to High(F.Fences) do F.Fences[I].Free;
      C.Free
    end
  end
end;

procedure SeparateRoads;
var R:TRoadMeshes;S:TBridgeSpecArray;M:TMesh;I,A:Integer;
  procedure Ribbon(Id:Int64;X,Z:Single);
  begin
    M.CurrentOsmId:=Id;
    A:=M.AddVertex(Vector3(X-2,0,Z-1));M.AddVertex(Vector3(X-2,0,Z+1));
    M.AddVertex(Vector3(X+2,0,Z+1));M.AddVertex(Vector3(X+2,0,Z-1));M.AddQuad(A,A+1,A+2,A+3)
  end;
var Near,Far:Integer;
begin
  SetLength(S,1);S[0]:=Span(1,GROUND_MAT_ROAD_MAJOR,8,0,10);
  S[0].ApprStartWayId:=91;
  R:=Default(TRoadMeshes);M:=TMesh.Create;R.UVMesh[rkMajor]:=M;
  try
    Ribbon(91,0,0);Ribbon(92,0,10);Ribbon(91,16,0);
    M.CurrentOsmId:=0;
    TBridgeBuilder.ClipRoadsUnderDecks(S,R,nil);
    Near:=0;Far:=0;
    for I:=0 to M.VertexCount-1 do with M.VertexAt[I] do
      if OsmId=92 then Inc(Near) else if Position.X>=14 then Inc(Far)
      else Check(Position.X<=1/64+0.001,'approach exceeds the carve allowance');
    Check((Near=4) and (Far=4),'unconnected street or return leg was cut');
    Check(R.IntRings[rkMajor].N>0,'carve rings rebuilt')
  finally M.Free end
end;

procedure ShortBend;
var C:TXZArray;Y:Osm3dGeomBridges.TSingleArray;I:Integer;
begin
  SetLength(C,5);SetLength(Y,5);
  C[0].X:=0;C[1].X:=6;C[2].X:=6.14;C[3].X:=8.64;C[4].X:=12;
  for I:=0 to 4 do Y[I]:=120;
  TBridgeBuilder.RemoveFoldedCorners(C,Y,2.2);
  Check(Length(C)=5,'straight short segment changed');
  C[0].X:=6;C[0].Z:=-6;
  TBridgeBuilder.RemoveFoldedCorners(C,Y,2.2);
  Check((Length(C)=4) and (Length(Y)=4),'folded corner remains');
  Check((C[0].Z= -6) and (C[3].X=12),'endpoints changed')
end;

procedure TwinDecks;
var S:TBridgeSpecArray;Pass,I:Integer;
begin
  SetLength(S,4);
  for Pass:=0 to 4 do
  begin
    S[0]:=Span(31,GROUND_MAT_ROAD_SECOND,7.5,0,10);
    S[1]:=Span(32,GROUND_MAT_ROAD_SECOND,7.5,-8.7,10.16,True);
    S[2]:=Span(33,GROUND_MAT_ROAD_FOOTWAY,2.2,6.35,10.12);
    S[3]:=Span(34,GROUND_MAT_ROAD_FOOTWAY,2.2,-14.5,10.12);
    for I:=0 to 3 do S[I].RiverName:='River';
    for I:=0 to 1 do S[I].SplitBridgeName:='Bridge';
    case Pass of
      1: S[1].Layer:=2;
      2: S[1].SplitBridgeName:='Separate';
      3: S[1].CenterY[1]:=15;
      4: S[0].ExplicitDetails:=True
    end;
    TBridgeBuilder.PairCarriageways(S);
    TBridgeBuilder.JoinWalkways(S);
    if Pass<>0 then begin
      Check(not S[0].CommonDeck and not S[1].CommonDeck,'independent decks merged');
      Continue
    end;
    Check(S[0].CommonDeck and S[1].CommonDeck,'missed paired carriageways');
    Check(Abs(S[0].Width-8.7)<0.001,'median open');
    Check((S[0].CenterY[0]=S[1].CenterY[1]) and (S[0].CenterY[1]=S[1].CenterY[0]),'paired levels');
    for I:=0 to 1 do
      Check((S[I].Details.PositiveRail=brNone) and (S[I].Details.NegativeRail=brNone),'interior barrier');
    Check((S[2].CurbSign<>0) and (S[3].CurbSign<>0),'unconnected outer walks')
  end
end;

procedure StreamBanks;
var A,B:Single;
begin
  Check(TBridgeBuilder.LevelDryBanks(17.93,14.72,14.71,16,16.01,16.02,16.03),
    'canal pulled level bank joints down to its waterline');
  Check(not TBridgeBuilder.LevelDryBanks(17.93,14.72,14.71,16,16.01,16.02,14.8),
    'one low approach was ignored');
  Check(not TBridgeBuilder.LevelDryBanks(42.4,15.92,15.93,16.4,15.4,16.6,15.3),
    'opposing real gradients were replaced');
  Check(not TBridgeBuilder.LevelDryBanks(18,14.72,14.71,19,19.01,19.02,19.03),
    'deep water relief incorrectly forced to shore height');
  Check(not TBridgeBuilder.LevelDryBanks(5.4,1819.82,1818.31,1820.11,1818.69,1820.2,1818.7),
    'steep rural bridge was flattened');
  Check(TBridgeBuilder.BankLevels(5.4,1.75,1819.82,1818.31,1819.98,A,B),
    'short descending stream crossing needs bank joints');
  Check((A>B) and (A-B<0.73) and (Abs(A-1819.82)<0.52) and (Abs(B-1818.31)<0.52),
    'deck did not spread drop over its approaches');
  Check(TBridgeBuilder.BankLevels(4.1,1.1,1813.12,1814.14,1814.20,A,B) and (A<B),
    'ascending stream crossing reversed');
  Check(not TBridgeBuilder.BankLevels(8.0,1.2,14,9,14,A,B),'steep drop flattened');
  Check(not TBridgeBuilder.BankLevels(8.0,1.2,11,11,15,A,B),'raised grade flattened');
  Check(not TBridgeBuilder.BankLevels(8.0,4.0,11,12.5,12.5,A,B),'major road treated as trail');
  Check(TBridgeBuilder.BankLevels(86.0,6.0,11,11.9,12.0,A,B) and (A=11) and (Abs(B-11.9)<0.001),
    'gentle bank elevations changed')
end;

procedure FlaredApproach;
var S:TBridgeSpecArray;R:TRoadMeshes;I,W:Integer;M:TMesh;V:TMeshVertex;
    P:TMeshVertexArray; Ind:TMeshIndexArray;
  procedure Corner(X,Z:Single);
  begin
    V.Position:=Vector3(X,10,Z);M.AddVertex(V)
  end;
begin
  R:=Default(TRoadMeshes);
  SetLength(S,2); S[0]:=Span(31,GROUND_MAT_ROAD_SECOND,7.5,0,10);
  S[1]:=Span(32,GROUND_MAT_ROAD_SECOND,7.5,-8.7,10.16,True);
  for I:=0 to 1 do begin S[I].RiverName:='River';S[I].SplitBridgeName:='Bridge' end;
  S[0].ApprStartWayId:=151;
  TBridgeBuilder.PairCarriageways(S);
  Check((Abs(S[0].Median[0].Z+4.35)<0.001) and (S[0].Median[0].Z=S[1].Median[1].Z),
    'sign axis must be the shared median');
  V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);
  M:=TMesh.Create('approach'); R.Secondary:=M;
  try
    for W:=0 to 1 do
    begin
      V.OsmId:=151+W;
      Corner(-11,1.3);Corner(-9,-5.9);Corner(1.05,-3.6);Corner(-1.05,3.6);
      M.AddTriangle(W*4,W*4+1,W*4+2);M.AddTriangle(W*4,W*4+2,W*4+3)
    end;
    TBridgeBuilder.ClipRoadsUnderDecks(S,R,nil);
    P:=M.Vertices;Ind:=M.Indices;
    Check((Length(P)=8) and (M.TriangleCount=4),'approach trimmed away');
    Check((Abs(P[Ind[2]].Position.Z+4.35+2/64)<0.001) and (Abs(P[Ind[5]].Position.Z-4.35)<0.001)
      and (Abs(P[Ind[2]].Position.X-P[Ind[5]].Position.X)<0.001),'skewed bank must meet full deck width');
    Check((Abs(P[Ind[8]].Position.X-1.05)<0.001) and (Abs(P[Ind[11]].Position.Z-3.6)<0.001),
      'parallel unconnected road changed')
  finally M.Free end;

  M:=TMesh.Create('short approach');R.Secondary:=M;
  try
    V.OsmId:=151;
    Corner(-9,3.75);Corner(-9,-3.75);
    Corner(-1.5,-3.75);Corner(-1.5,3.75);Corner(0,-3.75);Corner(0,3.75);
    M.AddTriangle(0,1,2);M.AddTriangle(0,2,3);
    M.AddTriangle(3,2,4);M.AddTriangle(3,4,5);
    TBridgeBuilder.ClipRoadsUnderDecks(S,R,nil);P:=M.Vertices;Ind:=M.Indices;
    Check((P[Ind[2]].Position.Z< -4.35) and (P[Ind[2]].Position.Z> -4.40),
      'asphalt gap in short approach to shared deck');
    Check((Abs(P[Ind[1]].Position.Z+3.75)<0.001) and (Abs(P[Ind[5]].Position.Z-3.75)<0.001),
      'widening moved the shoulder or the upstream road')
  finally M.Free end
end;

procedure SkewBank;
var S:TBridgeSpecArray;R:TRoadMeshes;M:TMesh;V:TMeshVertex;
    P:TMeshVertexArray; Ind:TMeshIndexArray;
  procedure Corner(X,Z:Single);
  begin
    V.Position:=Vector3(X,16,Z);M.AddVertex(V)
  end;
begin
  R:=Default(TRoadMeshes);
  SetLength(S,1); S[0]:=Span(48,GROUND_MAT_ROAD_SECOND,6.5,0,16);
  S[0].ApprStartWayId:=151; S[0].BankWidth:=6.5;
  S[0].BankNode[0]:=S[0].Center[0];
  S[0].BankNode[1]:=S[0].Center[1];
  M:=TMesh.Create('skew approach to short single deck');R.Secondary:=M;
  try
    V:=Default(TMeshVertex); V.OsmId:=151;
    Corner(-6,3.25);Corner(-6,-3.25);Corner(-0.15,-3.25);Corner(0.15,3.25);
    M.AddTriangle(0,1,2);M.AddTriangle(0,2,3);
    TBridgeBuilder.ClipRoadsUnderDecks(S,R,nil);P:=M.Vertices;Ind:=M.Indices;
    Check((Length(Ind)=6) and (P[Ind[2]].Position.X>=0) and
      (Abs(P[Ind[2]].Position.X-P[Ind[5]].Position.X)<0.001),
      'asphalt gap in skew approach to ordinary canal bridge');
    Check((Abs(P[Ind[0]].Position.X+6)<0.001) and (Abs(P[Ind[1]].Position.X+6)<0.001),
      'ordinary bridge moved the upstream road');
  finally M.Free end
end;

procedure Trams;
var S:TBridgeSpecArray;Pass,I:Integer;C:TGroundCompositeMesh;F:TFenceMeshes;
begin
  for Pass:=0 to 6 do
  begin
    SetLength(S,3);
    S[0]:=Span(10,GROUND_MAT_ROAD_RAILWAY,4.2,-1.55,10,True);
    S[1]:=Span(11,GROUND_MAT_ROAD_SECOND,7.5,0,10);
    S[2]:=Span(12,GROUND_MAT_ROAD_RAILWAY,4.2,1.55,10,False);
    S[0].TramGauge:=1.524; S[2].TramGauge:=1.524;
    case Pass of
      1: S[0].Layer:=2;
      2: S[0].CenterY[1]:=12;
      3: S[0].ExplicitDetails:=True;
      4: S[0].Center[1].Z:=0.8;
      5: S[0].Center[0].X:=25;
      6: S[0].TramGauge:=0
    end;
    TBridgeBuilder.EmbedTramTracks(S);
    if Pass<>0 then
    begin
      Check((Length(S)=2) and (S[0].WayId=10),'independent tram or railway removed');
      Continue
    end;
    Check((Length(S)=1) and (S[0].WayId=11),'extra tram slabs');
    Check(Length(S[0].Tracks)=2,'track count');
    Check(Abs(S[0].Tracks[0].Offset-1.55)<0.001,'reverse track offset');
    F:=Default(TFenceMeshes); C:=TGroundCompositeMesh.Create;
    try
      TBridgeBuilder.Emit(S,C,F,True,nil);
      Check(C.TriangleCount=10,'road and rail head strips');
      Check(Length(F.TileAnchors)=1,'internal tram parapets')
    finally
      for I:=0 to High(F.Fences) do F.Fences[I].Free;
      C.Free
    end
  end
end;

procedure Verge;
var I:Integer;
begin
  Check(IsVergeGround(GROUND_MAT_GRASS,False),'seat on the grass');
  Check(not IsVergeGround(GROUND_MAT_ROAD_FOOTWAY,False),'no low poses on footways');
  Check(IsVergeGround(GROUND_MAT_PAVEMENT,True),'standing on a sidewalk');
  for I in [GROUND_MAT_ROAD_SAND,GROUND_MAT_ROAD_MAJOR,GROUND_MAT_ROAD_SECOND,GROUND_MAT_ROAD_MINOR,
    GROUND_MAT_ROAD_SERVICE,GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_RAILWAY,
    GROUND_MAT_ROAD_DIRT,GROUND_MAT_WATER,GROUND_MAT_ASPHALT] do
    Check(not IsVergeGround(I,True),'spectators inside traffic, tracks or water');
end;

begin
  Verge;Bank;Walkways;SeparateRoads;ShortBend;Trams;TwinDecks;FlaredApproach;SkewBank;StreamBanks;
  Writeln('PASS BridgeFootprintTests checks=',Checks)
end.

program BridgeDetailsTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,fpjson,jsonparser,CastleVectors,Osm3dGeoMath,Osm3dGeomMesh,
  Osm3dBridgeDetails,Osm3dGeomBridges,Osm3dGeomFences,Osm3dOsmData,Osm3dOsmIndex,Osm3dKnowledgeOsm,Osm3dGroundComposite;
var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
procedure Bridge;
var D:TBridgeDetails;J,K:TJSONData;S:string;C:TXZArray;H:array[0..2]of Single;
  M:TMesh;I:Integer;P:TVector3;Rejected:Boolean;
begin
  J:=GetJSON('{"version":1,"structure":"suspension","side":1,"tower_height_m":23,"main_span_m":168,"side_offset_m":3,"negative_rail":"none","positive_rail":"metal"}');
  try
    S:=CanonicalBridgeDetails(J);K:=GetJSON(S);try Check(S=CanonicalBridgeDetails(K),'canonical roundtrip') finally K.Free end;
    D:=ReadBridgeDetails(S);Check(D.NegativeRail=brNone,'no duplicate middle barrier');
    TJSONObject(J).Floats['side']:=0.5;Rejected:=False;try CanonicalBridgeDetails(J) except Rejected:=True end;Check(Rejected,'fractional side rejected');
  finally J.Free end;
  SetLength(C,3);C[0].X:=0;C[0].Z:=0;C[1].X:=0;C[1].Z:=126;C[2].X:=0;C[2].Z:=252;
  H[0]:=135;H[1]:=136;H[2]:=135;M:=TMesh.Create;
  try
    M.CurrentOsmId:=538432984;EmitBridgeDetails(D,C,H,14,M);
    Check((M.TriangleCount>100) and (M.TriangleCount<4000),'bounded baked geometry');
    for I:=0 to M.VertexCount-1 do begin
      P:=M.VertexAt[I].Position;
      Check(not IsNan(P.X) and not IsNan(P.Y) and not IsNan(P.Z),'finite vertices');
      Check(P.X>6,'structure never enters carriageway or opposite side');
      Check((P.Y>133) and (P.Y<162),'deck-relative placement');
      Check(Abs(M.VertexAt[I].Normal.Length-1)<0.0001,'unit normals');
      Check(M.VertexAt[I].OsmId=538432984,'OSM identity');
    end;
  finally M.Free end;
end;
procedure Headwall;
var DS:TOSMDataset;P:TLocalProjection;Idx:TOsmRoadIndex;W,F:TOSMWay;Reader:TKnowledgeOsmReader;Info:TJSONObject;
  procedure Node(Id:Integer;X,Y:Double);
  begin DS.AddNode(TOSMNode.Create(Id,TLatLon.Make(Y,X))) end;
begin
  DS:=TOSMDataset.Create;P:=TLocalProjection.Create(TLatLon.Make(55,37));Idx:=nil;
  try
    Node(1,37,55);Node(2,37,55.001);Node(3,36.99992,55);Node(4,37.00008,55);
    W:=TOSMWay.Create(10);W.Tags.Add('highway','primary');W.Tags.Add('tunnel','yes');SetLength(W.NodeRefs,2);W.NodeRefs[0]:=1;W.NodeRefs[1]:=2;DS.AddWay(W);
    F:=TOSMWay.Create(20);F.Tags.Add('barrier','retaining_wall');SetLength(F.NodeRefs,3);F.NodeRefs[0]:=3;F.NodeRefs[1]:=1;F.NodeRefs[2]:=4;DS.AddWay(F);
    Idx:=TOsmRoadIndex.Build(DS,P);
    Check(TFenceBuilder.IsTunnelHeadwall(F,DS,Idx),'transverse shared portal wall is redundant');
    F.NodeRefs[0]:=1;F.NodeRefs[1]:=2;SetLength(F.NodeRefs,2);
    Check(not TFenceBuilder.IsTunnelHeadwall(F,DS,Idx),'longitudinal retaining wall survives');
    Check(not TFenceBuilder.IsTunnelHeadwall(F,DS,nil),'optional index safe');
    W.Tags.Add('building','no');Reader:=TKnowledgeOsmReader.Create(DS);
    try Info:=Reader.ObjectInfo('way',10,True);try Check(Info.Get('category','')='road','building=no does not turn a road into a building') finally Info.Free end finally Reader.Free end;
  finally Idx.Free;P.Free;DS.Free end;
end;
procedure DeckGroups;
var S:TBridgeSpecArray;I,J:Integer;
begin
  SetLength(S,3);
  for I:=0 to 2 do begin
    S[I].WayId:=100+I;S[I].Width:=14-I*4;
    SetLength(S[I].Center,5);SetLength(S[I].CenterY,5);
    for J:=0 to 4 do begin S[I].Center[J].X:=I*10;S[I].Center[J].Z:=J*25;S[I].CenterY[J]:=10+I*3+J*0.5 end;
  end;
  S[0].Details.DeckGroup:='test';S[1].Details.DeckGroup:='test';S[1].Details.DeckOffset:=0.16;
  TBridgeBuilder.AlignDetailDeckGroups(S);
  Check(Abs(S[1].CenterY[Length(S[1].CenterY) div 2]-11.16)<0.001,'shared deck, raised sidewalk');
  Check((S[1].CenterY[0]=13) and (S[1].CenterY[High(S[1].CenterY)]=15),'ground approach joints preserved');
  Check(S[2].CenterY[2]=17,'unrelated nearby deck unchanged');
  Check(Length(S[1].AccumLen)=Length(S[1].Center),'UV distances rebuilt');
end;
procedure SharedSurface;
var S:TBridgeSpecArray;I,J,Pass,Vertical:Integer;C:TGroundCompositeMesh;F:TFenceMeshes;N:TVector3;
begin
  for Pass:=0 to 1 do begin
    S:=nil;SetLength(S,2);
    for I:=0 to 1 do begin
      S[I].WayId:=200+I;S[I].Width:=10;S[I].Mat:=GROUND_MAT_ASPHALT;S[I].UVMaxX:=1;S[I].UVScaleY:=1;
      S[I].Details.DeckGroup:='shared';S[I].Details.DeckOffset:=I*0.16;
      SetLength(S[I].Center,2);SetLength(S[I].CenterY,2);
      for J:=0 to 1 do begin
        S[I].Center[J].X:=I*(12-Pass*4);S[I].Center[J].Z:=J*100;S[I].CenterY[J]:=10+I*0.16;
      end;
    end;
    TBridgeBuilder.AlignDetailDeckGroups(S);Check(Length(S[1].Center)>2,'two-endpoint deck refined');
    C:=TGroundCompositeMesh.Create;F:=Default(TFenceMeshes);
    try
      TBridgeBuilder.Emit(S,C,F,False,nil);
      Check(C.TriangleCount>2*(Length(S[0].Center)+Length(S[1].Center)-2),'shared seam emitted');
      Vertical:=0;
      for I:=0 to C.VertexCount-1 do begin
        N:=C.NormalOf(I);Check(Abs(N.Length-1)<0.001,'shared surface unit normals');
        if Abs(N.Y)<0.01 then begin Inc(Vertical);Check(N.X< -0.99,'curb faces lower roadway') end;
      end;
      if Pass=1 then Check(Vertical>0,'raised overlapping walk has a closed curb');
    finally C.Free end;
  end;
end;
procedure UnequalApproaches;
var S:TBridgeSpecArray;I,J:Integer;L:Double;
begin
  SetLength(S,2);
  for I:=0 to 1 do begin
    S[I].WayId:=300+I;S[I].Width:=18-I;S[I].Details.DeckGroup:='unequal';
    SetLength(S[I].Center,2);SetLength(S[I].CenterY,2);
    for J:=0 to 1 do begin
      S[I].Center[J].X:=I*18;
      if I=0 then begin S[I].Center[J].Z:=50+J*550;S[I].CenterY[J]:=130 end
      else begin S[I].Center[J].Z:=600-J*600;S[I].CenterY[J]:=129+J*6 end;
    end;
  end;
  TBridgeBuilder.AlignDetailDeckGroups(S);
  Check((S[1].CenterY[0]=129) and (S[1].CenterY[High(S[1].CenterY)]=135),'unequal ground joints preserved');
  Check(Abs(S[1].CenterY[Length(S[1].CenterY) div 2]-130)<0.001,'unequal decks still share centre');
  for J:=1 to High(S[1].Center) do begin
    L:=Hypot(S[1].Center[J].X-S[1].Center[J-1].X,S[1].Center[J].Z-S[1].Center[J-1].Z);
    Check(Abs(S[1].CenterY[J]-S[1].CenterY[J-1])<=L*Tan(BRIDGE_RAMP_SLOPE_DEG*Pi/180)+0.00003,'no abrupt grade at projection gate or preserved joint');
  end;
end;
begin Bridge;Headwall;DeckGroups;SharedSurface;UnequalApproaches;WriteLn('PASS ',Checks,' checks') end.

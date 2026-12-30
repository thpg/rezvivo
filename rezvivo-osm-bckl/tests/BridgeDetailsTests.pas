program BridgeDetailsTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,fpjson,jsonparser,CastleVectors,Osm3dGeoMath,Osm3dGeomMesh,
  Osm3dBridgeMedian,Osm3dDeckLighting,Osm3dGeomPOI,Osm3dBridgeDetails,Osm3dGeomBridges,Osm3dGeomFences,Osm3dOsmData,Osm3dOsmIndex,Osm3dKnowledgeOsm,Osm3dGroundComposite;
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
    Node(5,37,54.999);
    W:=TOSMWay.Create(11);W.Tags.Add('highway','primary');W.Tags.Add('bridge','yes');
    SetLength(W.NodeRefs,2);W.NodeRefs[0]:=5;W.NodeRefs[1]:=1;DS.AddWay(W);
    W:=DS.FindWay(10);
    Idx:=TOsmRoadIndex.Build(DS,P);
    Check(TFenceBuilder.IsBridgeAbutment(F,DS,Idx),'transverse bridge footing');
    Check(not TFenceBuilder.IsBridgeAbutment(F,DS,nil),'bridge footing needs adjacency');
    Check(TFenceBuilder.IsTunnelHeadwall(F,DS,Idx),'transverse shared portal wall is redundant');
    F.NodeRefs[0]:=1;F.NodeRefs[1]:=2;SetLength(F.NodeRefs,2);
    Check(not TFenceBuilder.IsTunnelHeadwall(F,DS,Idx),'longitudinal retaining wall survives');
    Check(not TFenceBuilder.IsTunnelHeadwall(F,DS,nil),'optional index safe');
    Check(not TFenceBuilder.IsBridgeAbutment(F,DS,Idx),'longitudinal retaining wall stays above deck');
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
procedure PairedSuspension;
var S:TBridgeSpecArray;I,K,J,N:Integer; C:TGroundCompositeMesh;F:TFenceMeshes;
  P:TVector3;FoundFoot,FoundTop:Boolean;
begin
  SetLength(S,6);
  for I:=0 to High(S) do with S[I] do begin
    WayId:=1001+I;Layer:=1;Details.DeckGroup:='suspended';ExplicitDetails:=True;
    SetLength(Center,2);SetLength(CenterY,2);UVScaleY:=8;UVMaxX:=1;
    if I<=1 then begin
      Width:=10;Mat:=GROUND_MAT_ROAD_MAJOR;Details.Side:=-1;Details.Suspension:=True;
      for K:=0 to 1 do begin
        if I=0 then Center[K].Z:=K*110
        else begin Center[K].X:=10.3-0.8*K;Center[K].Z:=(1-K)*110 end;
        CenterY[K]:=45;
      end;
    end else begin
      Width:=5;Mat:=GROUND_MAT_ROAD_FOOTWAY;Details.DeckOffset:=0.16;
      for K:=0 to 1 do begin
        Center[K].Z:=K*110;
        if I=3 then Center[K].X:=19+K else Center[K].X:=-7.5-K*2;
        CenterY[K]:=41;
      end;
    end;
  end;
  S[4].Layer:=2; S[5].Center[1].Z:=72;
  S[2].BankNode[1]:=S[2].Center[1]; S[2].EndReach:=18; S[2].Center[1].Z+=18;
  S[1].CenterY[0]+=0.018;
  TBridgeBuilder.AlignDetailDeckGroups(S);
  TBridgeBuilder.JoinWalkways(S);
  Check((S[0].MedianWith=S[1].WayId) and (S[1].MedianWith=S[0].WayId),'paired median');
  Check((S[2].EndReach<4) and (Abs(S[2].Center[High(S[2].Center)].Z-110)<0.001),'footway ramp removed');
  Check((S[2].CurbSign=1) and (S[3].CurbSign=-1),'curb follows way orientation');
  Check((S[4].CurbSign=0) and (S[5].CurbSign=0),'detached paths preserved');
  N:=Length(S[0].Center);
  for I:=0 to 1 do for K:=0 to N-1 do begin
    if I=0 then J:=K else J:=N-1-K;
    Check(Abs(S[I+2].CenterY[K]-S[I].CenterY[J]-0.16)<0.00005,'curb includes landings');
    Check(Abs(S[I+2].CurbEdge[K].X-S[I].Sections[J].Negative.X)<0.00005,'walk begins at the road edge');
    Check(Abs(S[I+2].CurbEdge[K].Z-S[I].Sections[J].Negative.Z)<0.00005,'identical road station');
    Check(Abs(S[0].Sections[K].Positive.X-S[1].Sections[N-1-K].Positive.X)<0.00005,'median road edge');
  end;
  SetLength(S,4);
  C:=TGroundCompositeMesh.Create; F:=Default(TFenceMeshes);
  try
    TBridgeBuilder.Emit(S,C,F,False,nil);
    FoundFoot:=False;FoundTop:=False;
    for K:=0 to C.VertexCount-1 do begin
      P:=C.PositionOf(K);
      { The composite welds positions, including the two normals at a
        sharp edge. Identify the curb by its material and winding. }
      if (Abs(P.X+5)>0.001) or (C.MatIdOf(K)<>GROUND_MAT_PAVEMENT) then Continue;
      if Abs(P.Y-45)<0.0001 then FoundFoot:=True;
      if Abs(P.Y-45.16)<0.0001 then FoundTop:=True;
    end;
    Check(FoundFoot and FoundTop,'vertical curb uses the declared 16 cm step');
  finally C.Free end;
end;
procedure LampLayout;
var S:TBridgeSpecArray;A:TPOIInstanceArray;J:TJSONData;
    Encoded:String;I:Integer;Rejected:Boolean;D:TBridgeDetails;
begin
  D:=ReadBridgeDetails('');
  ApplyBridgeCatalogue(101,D);
  Check(D.LampSpacing=0,'all other bridges keep their lighting');
  ApplyBridgeCatalogue(136514654,D);
  Check((D.LampSpacing>0) and (D.LampSide=1) and (D.PositiveRail=brMetal),'riverside lamps');
  J:=GetJSON('{"version":1,"lamp_spacing_m":30,"lamp_side":-1,"lamp_height_m":10,"lamp_inset_m":0.25}');
  try
    Encoded:=CanonicalBridgeDetails(J);
    TJSONObject(J).Floats['lamp_side']:=0.5;
    Rejected:=False;try CanonicalBridgeDetails(J) except Rejected:=True end;
    Check(Rejected,'refuse fractional lamp side');
    TJSONObject(J).Delete('lamp_spacing_m');
    Rejected:=False;try CanonicalBridgeDetails(J) except Rejected:=True end;
    Check(Rejected,'refuse incomplete layout');
  finally J.Free end;
  J:=GetJSON(Encoded);
  try Check(CanonicalBridgeDetails(J)=Encoded,'lamp roundtrip') finally J.Free end;
  SetLength(S,1);A:=nil;
  with S[0] do begin
    Details:=ReadBridgeDetails(Encoded);Width:=8;
    SetLength(Center,4);SetLength(CenterY,4);
    for I:=0 to 3 do begin
      Center[I].X:=0;Center[I].Z:=Max(0,I-1)*45;
      CenterY[I]:=100+Center[I].Z*0.04;
    end;
  end;
  AppendDeckLamps(S,A);
  Check(Length(A)=3,'even pacing with a repeated joint');
  for I:=0 to 2 do with A[I] do begin
    Check((Kind=pkxLampCurved) and (Height=10),'batched light and lens');
    Check((Abs(Position.X+3.75)<0.001) and (Abs(Position.Z-15-30*I)<0.001),'right edge');
    Check(Abs(Position.Y-100-Position.Z*0.04)<0.001,'pole rests on the raised deck');
    Check(Sin(Rotation)>0.99,'lens points towards traffic');
  end;
  AppendDeckLamps(S,A);
  Check(Length(A)=3,'coincident bridge or mapped fixture');
  for I:=0 to 3 do S[0].CenterY[I]:=S[0].CenterY[I]+7;
  AppendDeckLamps(S,A);
  Check(Length(A)=6,'independent vertical levels');
  A:=nil;S[0].Details.LampSide:=0;
  SetLength(S[0].Sections,4);
  for I:=0 to 3 do with S[0].Sections[I] do begin
    Negative.X:=-6;Negative.Z:=S[0].Center[I].Z;
    Positive.X:=8;Positive.Z:=S[0].Center[I].Z;
    WalkNegative:=True;OpenSide:=1;
  end;
  AppendDeckLamps(S,A);
  Check(Length(A)=0,'no poles on branch opening or shared curb');
  S[0].Sections[2].OpenSide:=0;
  AppendDeckLamps(S,A);
  Check((Length(A)>0) and (Abs(A[0].Position.X-7.75)<0.001),'follows fitted edge');
end;
procedure TwinArmLayout;
var S:TBridgeSpecArray;A:TPOIInstanceArray;I:Integer;
begin
  SetLength(S,1);A:=nil;
  with S[0] do begin
    Details:=ReadBridgeDetails('{"version":1,"structure":"suspension","side":1,"main_span_m":90}');
    Width:=12;
    SetLength(Center,2);SetLength(CenterY,2);
    Center[0].X:=0;Center[0].Z:=0;CenterY[0]:=110;
    Center[1].X:=0;Center[1].Z:=120;CenterY[1]:=110;
  end;
  AppendDeckLamps(S,A);
  Check(Length(A)=2,'same side, two pylons excluded');
  for I:=0 to High(A) do with A[I] do begin
    Check((Kind=pkxLampBridge) and (Height>13),'bridge head');
    Check((Abs(Position.X-6.37)<0.001) and (Abs(Position.Z-45-30*I)<0.001),'position along deck');
    Check((Abs(Position.Y-110.14)<0.001) and (Sin(Rotation)<-0.99),'twin arms face road');
  end;
  AppendDeckLamps(S,A);
  Check(Length(A)=2,'no duplicate bridge lights');
end;

procedure SkewMedian;
var S:TBridgeSpecArray; H:TBridgeInnerSides;C:TGroundCompositeMesh;
  M,K,I,J:Integer;V:TJSONData;D:TBridgeDetails;Rejected:Boolean;
  Decks:TGroundCompositeMesh;F:TFenceMeshes;
begin
  V:=GetJSON('{"version":1,"median_with":7800000001}');
  try
    D:=ReadBridgeDetails(CanonicalBridgeDetails(V));
    Check(D.MedianPeer=7800000001,'reciprocal reference preserves 64-bit ids')
  finally V.Free end;
  Rejected:=False;
  try D:=ReadBridgeDetails('{"version":1,"median_with":317.2}') except Rejected:=True end;
  Check(Rejected,'bad reference not rounded');
  SetLength(S,2);C:=TGroundCompositeMesh.Create;
  try
    for I:=0 to 1 do with S[I] do begin
      WayId:=71+I;Mat:=GROUND_MAT_ROAD_MAJOR;Width:=14;Layer:=1;K:=10+I;
      SetLength(Center,K+1);SetLength(CenterY,K+1);
      for J:=0 to K do begin
        Center[J].X:=I*17;Center[J].Z:=76*J/K;
        if I<>0 then Center[J].Z:=83-Center[J].Z;
        CenterY[J]:=127.2-I*0.8*J/K;
      end;
    end;
    S[0].Details.MedianPeer:=72;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=0) and (H[0]=0) and (H[1]=0),'missing peer keeps barriers');
    S[1].Details.MedianPeer:=71;S[1].Layer:=2;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=0) and (H[0]=0) and (H[1]=0),'separate storeys');
    S[1].Layer:=1;
    EmitBridgeMedians(S,C,H);
    M:=C.TriangleCount;
    Check((M=20*6+4) and (H[0]=1) and (H[1]=1),'skew with unequal grid, turn both inner rails off');
    S[1].Center[7].X:=23;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=M) and (H[0]=0) and (H[1]=0),'invalid row rejected before emission');
    S[1].Center[7].X:=17;
    S[0].CenterY[7]:=130;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=M) and (H[0]=0) and (H[1]=0),'do not bridge a height jump');
    S[0].CenterY[7]:=127.2;
    for I:=0 to 1 do with S[I] do begin
      SetLength(Sections,Length(Center));
      for J:=0 to High(Sections) do with Sections[J] do begin
        Positive:=Center[J];Negative:=Center[J];
        Positive.X+=6.9*(1-2*I);Negative.X-=6.9*(1-2*I);
        WalkNegative:=True
      end
    end;
    S[0].Sections[4].WalkPositive:=True;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=M) and (H[0]=0) and (H[1]=0),'keep intervening walkway');
    S[0].Sections[4].WalkPositive:=False;S[1].Sections[2].OpenSide:=1;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=M) and (H[0]=0) and (H[1]=0),'keep fork');
    S[1].Sections[2].OpenSide:=0;
    EmitBridgeMedians(S,C,H);
    Check((C.TriangleCount=2*M) and (H[0]=1) and (H[1]=1),'outer footways and stored deck edges');
    for I:=0 to 1 do with S[I] do begin
      SetLength(AccumLen,Length(Center));
      for J:=0 to High(Center) do AccumLen[J]:=J*76/High(Center);
    end;
    F:=Default(TFenceMeshes);
    Decks:=TGroundCompositeMesh.Create;
    try
      TBridgeBuilder.Emit(S,Decks,F,False,nil);
      Check(Decks.TriangleCount=M+42,'two decks and one strip');
      for J:=0 to 83 do
        Check(Decks.NormalOf(J).Y>0.995,'road must not inherit the side wall normal');
      for J:=84 to Decks.VertexCount-1 do
        if ((J-84) mod 12<4) and (J<84+20*12) then
          Check(Decks.NormalOf(J).Y>0.995,'curb crown points up')
        else Check(Abs(Decks.NormalOf(J).Y)<0.001,'curb side remains vertical')
    finally Decks.Free end;
  finally C.Free end;
end;

procedure PartialWalkway;
var D:TBridgeDetails;Data:TJSONData;S:TBridgeSpecArray;
  Pass,I,Side,ForwardDir:Integer;Rejected:Boolean;Base:Single;
begin
  Data:=GetJSON('{"version":1,"walkway_of":7200000001,"negative_rail":"metal"}');
  try D:=ReadBridgeDetails(CanonicalBridgeDetails(Data)) finally Data.Free end;
  Check((D.WalkwayOf=7200000001) and (D.NegativeRail=brMetal),'owner id canonicalization');
  Rejected:=False;
  try D:=ReadBridgeDetails('{"version":1,"walkway_of":11.9}') except Rejected:=True end;
  Check(Rejected,'fractional walkway owner');
  Rejected:=False;
  try D:=ReadBridgeDetails('{"version":1,"walkway_of":21,"deck_group":"other"}') except Rejected:=True end;
  Check(Rejected,'shared and partial sidewalks conflict');
  for Pass:=0 to 7 do for Side:=-1 to 1 do if Side<>0 then
    for ForwardDir:=-1 to 1 do if ForwardDir<>0 then begin
      S:=nil;SetLength(S,2);
      with S[0] do begin
        BridgeName:='riverside';Layer:=1;WayId:=7200000001;
        Width:=17.1;Mat:=GROUND_MAT_ASPHALT;Overpass:=True;
        ExplicitDetails:=True;Details.DeckGroup:='avenue';
        SetLength(Center,51);SetLength(CenterY,51);
        for I:=0 to 50 do begin
          Center[I].X:=0;Center[I].Z:=5*I;CenterY[I]:=136-0.18*I
        end;
        BankNode[0]:=Center[0];BankNode[1]:=Center[50]
      end;
      with S[1] do begin
        BridgeName:='riverside';Layer:=1;WayId:=48;Width:=2.2;
        Mat:=GROUND_MAT_ROAD_FOOTWAY;ExplicitDetails:=True;
        Details:=ReadBridgeDetails('{"version":1,"walkway_of":7200000001}');
        SetLength(Center,2);SetLength(CenterY,2);
        for I:=0 to 1 do begin
          Center[I].X:=Side*9.95; Center[I].Z:=120+(2*I-1)*95*ForwardDir;
          CenterY[I]:=130;BankNode[I]:=Center[I]
        end;
        case Pass of
          1:Details.WalkwayOf:=543;
          2:Layer:=0;
          3:BridgeName:='other';
          4:begin Details.WalkwayOf:=0;ExplicitDetails:=False end;
          5:begin BankNode[0].X:=30;BankNode[1].X:=30 end;
          6:S[0].Details.Suspension:=True;
          7:S[0].WeldJoints:=True;
        end
      end;
      TBridgeBuilder.JoinWalkways(S);
      with S[1] do
        if Pass>0 then Check((CurbSign=0) and (Length(Center)=2),'adopted wrong walkway')
        else begin
          Check((Abs(CurbSign)=1) and (Length(Center)=39),'partial, reversed or opposite walkway');
          Check(Length(CurbEdge)=Length(Center),'missing joined edge');
          for I:=0 to High(Center) do begin
            Base:=136-Center[I].Z*0.036+0.14;
            Check(Abs(CenterY[I]-Base)<0.0001,'deck clearance ignores descent');
            Check(Abs(CurbEdge[I].X-Side*8.55)<0.0001,'curb not fitted to deck')
          end
        end
    end
end;

begin Bridge;LampLayout;TwinArmLayout;SkewMedian;Headwall;DeckGroups;SharedSurface;UnequalApproaches;PairedSuspension;PartialWalkway;WriteLn('PASS ',Checks,' checks') end.

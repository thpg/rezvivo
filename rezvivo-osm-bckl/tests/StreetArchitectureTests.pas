program StreetArchitectureTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh,
  Osm3dArchitecture, Osm3dLandmarkMesh, Osm3dStreetArchitecture, Osm3dArchitectureVoids,
  Osm3dLandmarks, Osm3dClassicalFacades, Osm3dOsmData, Osm3dStreetSections, Osm3dTileX3D, Osm3dRoadMedian, Osm3dStreetPlanting;

var Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks); if not B then raise Exception.Create(S) end;

procedure Validate(M:TMesh;Id:Int64);
var I:Integer;A,B,C,N:TVector3; V:TMeshVertex;
begin
  Check(M.VertexCount>0,'empty mesh');
  for I:=0 to M.VertexCount-1 do begin
    V:=M.VertexAt[I];
    Check((V.OsmId=Id) and IsArchitectureUV(V.UV),'owner or material lost');
    Check(Abs(V.Normal.Length-1)<0.00055,'unit normal');
    Check((Abs(V.Position.X)<8000) and (Abs(V.Position.Z)<8000) and
      (Abs(V.Position.Y)<1600),'finite local coordinates');
  end;
  for I:=0 to M.TriangleCount-1 do begin
    A:=M.VertexAt[M.IndexAt[3*I]].Position;
    B:=M.VertexAt[M.IndexAt[3*I+1]].Position;
    C:=M.VertexAt[M.IndexAt[3*I+2]].Position;
    N:=M.VertexAt[M.IndexAt[3*I]].Normal;
    Check(TVector3.DotProduct(TVector3.CrossProduct(B-A,C-A),N)>1e-8,
      Format('degenerate or reversed face %d in %d',[I,Id]));
  end;
end;

procedure Surfaces;
var K,J,Word:Integer;U:TVector2;
begin
  for K:=ARCH_LINING to ARCH_PANEL_LAST do begin
    if K=ARCH_LUMINAIRE then Continue;
    for J:=0 to 3 do begin
      U:=PanelUV($f8caba,K,15,37,J);
      Word:=Round(ARCHITECTURE_UV_MARKER-U.Y);
      Check(IsArchitectureUV(U) and (Round(U.X)=$f8caba),'RGB24');
      Check((Word shr 16=K) and ((Word shr 14) and 3=J),'style and corners');
      Check(((Word shr 7) and 127=37) and ((Word and 127)=15),'bay and row count');
    end;
  end;
  U:=PanelUV($FFFFFF,ARCH_VERTICAL,193,0,3);
  Word:=Round(ARCHITECTURE_UV_MARKER-U.Y);
  Check(((Word shr 7) and 127=1) and ((Word and 127)=127),'grid saturation');
end;

procedure ThroughElevations;
var S:TStreetProfile; D:TArchitecturePassages; M:TMesh;
    I,J,K,L,Code,Count,Side,Upper,Lower:Integer; A,B,N,Q:TVector3;
    V:TMeshVertex;
begin
  S:=Default(TStreetProfile);
  S.SetFacade(ARCH_STONE,$bf8d7a,$d6b895,3.3,ARCH_SHOP);
  S.TwoStoreyBase:=True;S.PassageRise:=0.64;
  SetLength(D,2);
  for I:=0 to 1 do with D[I] do begin
    A:=Vector3(10+I*18,0,0);B:=Vector3(A.X,0,-12);
    Width:=4;Height:=3.6+S.PassageRise;Rise:=S.PassageRise;
    SourceWay:=I+1;Through:=True;WallColor:=$665550;Roughness:=0.9
  end;
  N:=Vector3(0,0,1);
  for Side:=0 to 3 do begin
    M:=TMesh.Create;
    try
      M.CurrentOsmId:=317;
      A:=Vector3(0,0,0);B:=Vector3(40,0,0);
      if Odd(Side) then begin Q:=A;A:=B;B:=Q end;
      if Side<2 then
        Check(EmitStreetElevation(S,A,B,N,29,8,M,D),'continuous street wall')
      else begin
        Check(EmitStreetElevation(S,A,D[0].A,N,29,8,M,D),'before split portal');
        Check(EmitStreetElevation(S,D[0].A,B,N,29,8,M,D),'after split portal')
      end;
      Validate(M,317);
      Check(CarveArchitecturePassages(D,0,29,-1,M,0,0),'carved two street portals');
      Upper:=0;Lower:=0;
      for I:=0 to M.TriangleCount-1 do begin
        Count:=0;L:=-1;
        for J:=0 to 2 do begin
          V:=M.VertexAt[M.IndexAt[3*I+J]];
          Code:=Round(ARCHITECTURE_UV_MARKER-V.UV.Y);
          K:=Code shr 16;
          if K in [ARCH_STONE..ARCH_PANEL_LAST] then begin
            Inc(Count);
            if J=0 then L:=Code and (not $c000);
            Check((Code and (not $c000))=L,'clipping must never interpolate panel codes');
            if K=ARCH_STONE then Inc(Upper);
            if K=ARCH_SHOP then Inc(Lower)
          end;
          if (Abs(V.Position.Z)<0.001) and (V.Position.Y<3.59) then
            Check((Abs(V.Position.X-10)>=1.999) and (Abs(V.Position.X-28)>=1.999),
              'opening clear below spring line')
        end;
        Check(Count in [0,3],'panel clipped at opening')
      end;
      Check((Upper>0) and (Lower>0),'retain upstairs windows and adjacent shops')
    finally M.Free end
  end
end;

procedure Hall;
var Ring:array[0..4]of TVector3; M:TMesh;H:TStreetProfile;I,Count:Integer;
begin
  Check(LookupElevation(6011325,TLatLon.Make(55.7366,37.5918),H),'hall catalogue');
  Check(H.HallWalls and (H.HallRise>0) and (H.MaxPlinth>0),'hall profile');
  Ring[0]:=Vector3(-43,11,0);Ring[1]:=Vector3(-35,11,0);
  Ring[2]:=Vector3(44,11,0);Ring[3]:=Vector3(39,11,-34);Ring[4]:=Vector3(-43,11,-34);
  M:=TMesh.Create;M.CurrentOsmId:=6011325;
  try
    Check(not LunetteWalls(Ring,13,H.Bay,H.Color,H.Trim,H.Plinth,M),'too low');
    Check(M.VertexCount=0,'fallback left partial mesh');
    Check(LunetteWalls(Ring,11+H.HallEaves,H.Bay,H.Color,H.Trim,H.Plinth,M),'skew hall');
    Validate(M,6011325);
    Count:=0;
    for I:=0 to M.VertexCount-1 do if Round(M.VertexAt[I].UV.X)=$49545c then Inc(Count);
    Check(Count=8*14*3,'extra collinear point must not split 3+1+3+1 fanlights');
  finally M.Free end;
end;

procedure CurvedPanels;
var M:TMesh;B:TPlacedMesh;C,A:TVector3;N:Integer;
begin
  M:=TMesh.Create;M.CurrentOsmId:=42;
  try
    B.Init(M,Vector3(2824.73,110,-1156.02),Vector3(-0.48,0,0.86));
    C:=B.P(-2,8,7);
    A:=B.BowPoint(-2,5,8,16,2,0);
    Check((A-C).Length<0.001,'circular segment sagitta');
    Check((B.BowPoint(-2,5,8,16,2,-1)-B.P(-10,8,5)).Length<0.001,'chord edge');
    Check((B.BowPoint(-2,5,8,16,2,1)-B.P(6,8,5)).Length<0.001,'chord end');
    B.Bow(-2,5,3,14,16,2,0,8,$8899aa,ARCH_CURTAIN,2,4);
    Check(M.TriangleCount=32,'unoffset curved pane and two caps');
    N:=M.TriangleCount;
    B.Stencil(1,1,1,1,1,0.03,0,$fedcba,[0,0,0,1,-1,0,0,1,1,1]);
    Check(M.TriangleCount=N+4,'pen up skipped');
    B.Bow(-2,5,14,14.4,16,2,0.4,8,$ba9889);
    N:=M.TriangleCount;
    B.CurvedWing(1,2,20,20,53,18,3.8,12,$b1c9db);
    B.CurvedWing(1,2,20,83,53,0,3.8,12,$b1c9db);
    Check(M.TriangleCount=N,'invalid wing changed mesh');
    B.CurvedWing(1,2,20,83,53,18,3.8,12,$b1c9db,ARCH_CURTAIN,2,16,6);
    Check(M.TriangleCount=N+4+8*12,'both curved elevations, roof, soffit and both ends');
    Validate(M,42);
  finally M.Free end;
end;

procedure Sections;
var D:TOSMDataset;W:TOSMWay;
begin
  D:=TOSMDataset.Create;
  try
    W:=TOSMWay.Create(154534768);D.AddWay(W);
    W.Tags.Add('highway','primary');W.Tags.Add('oneway','yes');
    W.Tags.Add('lanes','7');W.Tags.Add('width','23.7');
    SetLength(W.NodeRefs,2);W.NodeRefs[0]:=1459959778;W.NodeRefs[1]:=1;
    ApplyStreetSections(D);
    Check(W.Tags.Get('width')='23.7','different outline ignored');
    W.NodeRefs[1]:=1670650794;W.HasPhotoProfile:=True;
    ApplyStreetSections(D);
    Check(W.Tags.Get('width')='23.7','photo profile wins');
    W.HasPhotoProfile:=False;W.Tags.Add('width','21.2');
    ApplyStreetSections(D);
    Check(W.Tags.Get('width')='21.2','measured width wins');
    W.Tags.Add('width','23.7');
    ApplyStreetSections(D);ApplyStreetSections(D);
    Check(W.Tags.Get('width')='18.76','width in metres with stable dot');
    Check((W.Tags.Get('lanes')='7') and (Length(W.NodeRefs)=2),'traffic identity');
  finally D.Free end;
end;

procedure Dividers;
var A,B:TTileRoadSeg;M:TMedianRibbons;G:Integer;X,Y:Single;
begin
  M:=Default(TMedianRibbons);
  A:=Default(TTileRoadSeg);A.X1:=64;A.Width:=16;
  A.WayId:=154534765;A.Surface.ForwardLanes:=6;A.Surface.Marked:=1;
  B:=A;B.X0:=64;B.X1:=0;B.Z0:=-16.1;B.Z1:=-16.1;B.Width:=18;
  B.WayId:=154534768;B.Surface.ForwardLanes:=7;
  G:=M.Add(A);
  Check((G>0) and not M.Paint(0,25,0,X),'single way does not make a median');
  Check(M.Add(B)=G,'opposite way not in median group');
  Check(M.Paint(0,25,-7.3,X) and M.Paint(0,25,-7.8,Y),'missing centre lines');
  Check((Abs(X-0.25)<0.001) and (Abs(Y+0.25)<0.001),'common midpoint in local coordinates');
  Check(M.Paint(0,25,-7.55,X) and (Abs(X)<0.001),'median discontinuity');
  Check(not M.Paint(1,25,-7.55,Y),'surface transferred to another level');
  Check(not M.Paint(0,99,-7.55,Y),'lines past end of alignment');
  M:=Default(TMedianRibbons);M.Add(B);M.Add(A);
  Check(M.Paint(0,25,-7.3,X) and (Abs(Abs(X)-0.25)<0.001),'reverse tile order');
  M:=Default(TMedianRibbons);G:=M.Add(A);B.Traffic.Layer:=1;M.Add(B);
  Check(not M.Paint(0,25,0,X),'divider to elevated roadway');
  M:=Default(TMedianRibbons);G:=M.Add(A);B.Traffic.Layer:=0;B.Z0:=-18;B.Z1:=-18;M.Add(B);
  Check(not M.Paint(0,25,0,X),'divider across green strip');
  B.Surface.BackwardLanes:=1;
  Check(M.Add(B)=0,'two-way road changed')
end;

procedure LaneGains;
var D:TOSMDataset;A,B:TOSMWay;I:Integer;W:Single;
  function Section(Id,N0,N1:Int64;Lanes,Width:string):TOSMWay;
  begin
    Result:=TOSMWay.Create(Id);
    Result.Tags.Add('highway','primary');Result.Tags.Add('oneway','yes');
    Result.Tags.Add('width',Width);Result.Tags.Add('lanes',Lanes);
    SetLength(Result.NodeRefs,2);Result.NodeRefs[0]:=N0;Result.NodeRefs[1]:=N1;
    D.AddWay(Result)
  end;
begin
  D:=TOSMDataset.Create;
  try
    A:=Section(362897109,3671360931,1459951980,'3','10.5');
    B:=Section(154534765,1459951980,1456837788,'6','20.4');
    D.AddNode(TOSMNode.Create(3671360931,TLatLon.Make(55.7401,37.60)));
    D.AddNode(TOSMNode.Create(1459951980,TLatLon.Make(55.7405,37.60)));
    D.AddNode(TOSMNode.Create(1456837788,TLatLon.Make(55.7415,37.60)));
    { Original intersection only ~20 cm away from a generated station. }
    D.AddNode(TOSMNode.Create(93,TLatLon.Make(55.7405625,37.60)));
    SetLength(B.NodeRefs,3);B.NodeRefs[1]:=93;B.NodeRefs[2]:=1456837788;
    ApplyStreetSections(D);
    Check(A.HasPhotoProfile and B.HasPhotoProfile,'shared taper absent');
    Check((Length(B.NodeRefs)>2) and (B.NodeRefs[1]=93),'lost existing taper anchor');
    for I:=1 to High(B.NodeRefs) do
      Check(D.FindNode(B.NodeRefs[I-1]).Position.DistanceTo(
        D.FindNode(B.NodeRefs[I]).Position)>1.1,'sub-metre artificial lane section');
    Check((A.NodeRefs[High(A.NodeRefs)]=1459951980) and
      (B.NodeRefs[0]=1459951980),'lane gain disconnected');
    Check((Abs(A.PhotoWidths[0]-10.5)<0.001) and
      (Abs(B.PhotoWidths[High(B.PhotoWidths)]-17.36)<0.001),'nominal carriageways');
    Check(Abs(A.PhotoWidths[High(A.PhotoWidths)]-B.PhotoWidths[0])<0.001,'kerb step at width change');
    W:=0;
    for I:=0 to High(A.PhotoWidths) do begin
      Check(W<=A.PhotoWidths[I],'incoming taper reversed');W:=A.PhotoWidths[I]
    end;
    for I:=0 to High(B.PhotoWidths) do begin
      Check(W<=B.PhotoWidths[I],'outgoing taper reversed');W:=B.PhotoWidths[I]
    end;
    I:=D.Nodes.Count;ApplyStreetSections(D);
    Check(D.Nodes.Count=I,'second pass changed authored vertices')
  finally D.Free end
end;

procedure Crowns;
const Ids:array[0..20]of Int64=(1395638875,27566774,1205157833,
        29047098,7076478,670829526,
  32545680,3881262,210470817,292180531,3556055,2139294,2142863,
  37447149,35983848,35983847,950755102,16374693,16682983,45463594,1777729);
var P:TStreetProfile;Id:Int64; M:TMesh;A:TArchCasters;
    C,U,V:TVector3; Foot:array[0..3] of TVector3;
begin
  Check(not LookupElevation(32545680,TLatLon.Make(55,30),P),'area gate');
  for Id in Ids do begin
    Check(LookupElevation(Id,TLatLon.Make(55.75,37.6),P),IntToStr(Id)+' missing');
    Check(P.PodiumHeight>0,'podium '+IntToStr(Id));
    V:=Vector3(P.FrontX,0,P.FrontZ).Normalize;
    U:=Vector3(V.Z,0,-V.X)*(P.FootWidth*0.5); V:=V*(P.FootDepth*0.5);
    Foot[0]:=U+V;Foot[1]:=U-V;Foot[2]:=-U-V;Foot[3]:=-U+V;
    Check(FitPodium(P,Foot,123.5,C) and (Abs(C.Y-123.5)<0.0001),'aligned footprint');
    Foot[0]:=Foot[0]+U;
    Check(not FitPodium(P,Foot,123.5,C),'changed footprint rejected');
    M:=TMesh.Create;M.CurrentOsmId:=Id;
    try
      EmitStreetCrown(Id,P,Vector3(1844.7,129.1,-1423.52),M,A);
      Validate(M,Id);
      { Applied stonework and stacked loggias stay within the podium
      height, so they must not introduce another building obstacle. }
    if (Id=29047098) or (Id=7076478) then
      Check(Length(A)=0,'cladding emitted a tower shadow '+IntToStr(Id))
    else
      Check(Length(A)>0,'missing upper shadow '+IntToStr(Id));
    finally M.Free end;
  end;
end;

procedure StreetFronts;
const Ids:array[0..11] of Int64=(19920879,139069942,16380434,16374777,
  16374844,16374842,16374883,16374885,13101144,16374695,16374692,16374694);
var P:TStreetProfile;Id:Int64; M:TMesh;A,B,V:TVector3;
begin
  for Id in Ids do begin
    Check(LookupElevation(Id,TLatLon.Make(55.7735,37.6280),P),'street elevation '+IntToStr(Id));
    Check((P.Bay>2.0) and (P.Bay<4.0) and (P.MaxPlinth>0),'bay and plinth');
    if (Id=16374842) or (Id=16374844) then
      Check(P.TwoStoreyBase and (P.PassageRise>0) and (P.FrontZ< -0.9),'street side of raised portal');
    V:=Vector3(P.FrontX,0,P.FrontZ);
    if V.Length<0.1 then V:=Vector3(0,0,1);
    A:=Vector3(429.2,115,2.4); B:=A+Vector3(V.Z,0,-V.X)*48.0;
    M:=TMesh.Create; M.CurrentOsmId:=Id;
    try
      Check(EmitStreetElevation(P,A,B,V,149.5,9,M),'frontage '+IntToStr(Id));
      Validate(M,Id)
    finally M.Free end
  end
end;

procedure StreetRows;
var P:TLatLon;H,H2:Single;
begin
  P:=TLatLon.Make(55.7401304,37.5848829);
  H:=StreetPlantingHeight(P,12010);
  H2:=StreetPlantingHeight(P,12011);
  Check((H>4) and (H<8),'Missing tree row on Smolensky Boulevard');
  Check(H=StreetPlantingHeight(P,12010),'Tree height must survive a different build order');
  Check((H<>H2) and (H2>4) and (H2<8),'Distinct tree ages in one planting row');
  P.Lon+=0.0015;
  Check(StreetPlantingHeight(P,12010)=0,'Street planting leaked into a courtyard');
  Check(StreetPlantingHeight(TLatLon.Make(60,60),12010)=0,'Street planting leaked into another city');
end;

begin
  Surfaces; ThroughElevations; Hall; CurvedPanels; Sections; LaneGains; Dividers; Crowns; StreetFronts; StreetRows;
  Writeln('PASS StreetArchitectureTests ',Checks);
end.

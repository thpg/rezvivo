program RoadSurfaceMaterialTests;
{$mode objfpc}{$H+}

uses Classes, SysUtils, CastleVectors, X3DNodes,
  Osm3dOsmData, Osm3dGeomRoads, Osm3dGeomMesh, Osm3dGroundComposite,
  Osm3dGeoMath, Osm3dGeomTerrain, Osm3dCarveLattice, Osm3dCarveCell, Osm3dCarveGround,
  Osm3dRoadSurface, Osm3dRoadSurfaceBinding, Osm3dRoadMaterial, Osm3dTileX3D;

procedure Check(OK: Boolean; const Msg: string);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure CheckTag(const Surface: string; Material: TPathMaterial);
var Tags: TOSMTags;
begin
  Tags:=TOSMTags.Create;
  try
    Tags.Add('highway','unclassified'); Tags.Add('surface',Surface);
    Check(TRoadBuilder.ParseRoadParams(Tags).Material=Material,
      'OSM surface: '+Surface);
    if Material=pmCobblestone then
      Check(TRoadBuilder.ParseRoadParams(Tags).SurfaceKind=ROAD_SURFACE_PAVERS,
        'explicit motor paving: '+Surface);
  finally Tags.Free end;
end;

function Attribute(Geo: TIndexedFaceSetNode; const Name: string): TFloatVertexAttributeNode;
var I: Integer;
begin
  for I:=0 to Geo.FdAttrib.Count-1 do
    if (Geo.FdAttrib[I] is TFloatVertexAttributeNode) and
       (TFloatVertexAttributeNode(Geo.FdAttrib[I]).NameField=Name) then
      Exit(TFloatVertexAttributeNode(Geo.FdAttrib[I]));
  raise Exception.Create('Missing road attribute: '+Name);
end;

procedure CheckCachedSurface(const Name: string; Surface: Integer; UVScale: Single;
  Mat: TGroundMaterialId; Procedural, Concrete: Boolean; EdgeOnly:Boolean=False; Junction:Boolean=False);
var Model, Loaded: TTileModel; Stream: TMemoryStream; Seg: TTileRoadSeg;
  Comp: TGroundCompositeMesh; Geo: TIndexedFaceSetNode; V: TMeshVertex;
  Coord, Style: TFloatVertexAttributeNode; I, Bits: Integer;
begin
  Model:=TTileModel.Create; Loaded:=nil; Stream:=TMemoryStream.Create;
  Comp:=TGroundCompositeMesh.Create; Geo:=TIndexedFaceSetNode.Create;
  try
    Seg:=Default(TTileRoadSeg);
    Seg.WayId:=990147197; Seg.Z1:=12; Seg.Width:=6;
    if Surface=ROAD_SURFACE_PAVERS then begin
      Seg.IsBridge:=True;
      Seg.X1:=9;
      if Junction then begin Seg.X1:=-9;Seg.Z1:=-12 end
    end;
    Seg.Surface.UVScale:=UVScale; Seg.Surface.UVMax:=1;
    Seg.Surface.Asphalt:=Surface; Seg.Surface.Condition:=3;
    Seg.Surface.ForwardLanes:=1; Seg.Surface.BackwardLanes:=1;
    Seg.Surface.Marked:=1;
    if EdgeOnly then Seg.Surface.Marked:=1+ROAD_STYLE_EDGE_ONLY;
    Model.AddRoadSeg(Seg);
    TTileX3D.SaveStream(Stream,Model); Stream.Position:=0;
    Loaded:=TTileX3D.LoadStream(Stream);
    Check(Loaded.RoadSegCount=1,Name+': centerline survives cache');
    Check(Loaded.RoadSegs[0].Surface.Asphalt=Surface,Name+': material survives cache');

    Comp.ReserveForSlice(3,1);
    V:=Default(TMeshVertex); V.Normal:=Vector3(0,1,0); V.OsmId:=Seg.WayId;
    V.Position:=Vector3(-3,0,0); V.UV:=Vector2(Ord(Junction)*ROAD_JUNCTION_UV_SHIFT,0); Comp.AppendVertex(V,Mat);
    V.Position:=Vector3(3,0,0); V.UV:=Vector2(1+Ord(Junction)*ROAD_JUNCTION_UV_SHIFT,0); Comp.AppendVertex(V,Mat);
    V.Position:=Vector3(-3,0,12); V.UV:=Vector2(Ord(Junction)*ROAD_JUNCTION_UV_SHIFT,12/UVScale); Comp.AppendVertex(V,Mat);
    Comp.AppendTriangle(0,2,1); Comp.TrimArrays;
    AttachRoadSurface(Geo,Comp,Loaded,Vector3(0,0,0),1);
    Coord:=Attribute(Geo,'roadCoord'); Style:=Attribute(Geo,'roadStyle');
    for I:=0 to 2 do
    begin
      Check((Coord.FdValue.Items[I*4+2]>0)=Procedural,Name+': procedural surface');
      Bits:=Round(Style.FdValue.Items[I*4+2]);
      if Surface=ROAD_SURFACE_PAVERS then begin
        Check(Bits=ROAD_STYLE_SETTS,Name+': setts use a distinct stone pattern');
        Check((Coord.FdValue.Items[I*4]=38/64) and (Coord.FdValue.Items[I*4+1]=51/64),
          Name+': courses agree in opposite directions');
        Check(Coord.FdValue.Items[I*4+3]=0,Name+': no asphalt requests');
        Continue
      end;
      Check(((Bits and ROAD_STYLE_CONCRETE)<>0)=Concrete,Name+': concrete material');
      if Procedural then
      begin
        Check(((Bits and ROAD_STYLE_EDGE_ONLY)<>0)=(EdgeOnly and not Junction),Name+': edge paint is suppressed only in common junction');
        if Junction then begin
          Check((Bits and 1)=0,Name+': no interior stripe');
          Check(Abs(Abs(Coord.FdValue.Items[I*4+1])-3)<0.001,Name+': junction retains metric surface coordinates');
        end;
        Check(((Bits mod ROAD_STYLE_CONCRETE) div 16)=3,Name+': wear is preserved');
        Check(Coord.FdValue.Items[I*4+3]>0,Name+': cached profile');
      end;
      if (Mat=GROUND_MAT_ROAD_FOOTWAY) and not EdgeOnly then
        Check((Bits and 1)=0,Name+': no car markings on footway');
    end;
    Check(Loaded.RoadSegs[0].Surface.Asphalt=Surface,Name+': legacy data unchanged');
    Check((Comp.VertexCount=3) and (Comp.TriangleCount=1),Name+': no extra geometry');
    Writeln('PASS ',Name);
  finally Geo.Free; Comp.Free; Loaded.Free; Model.Free; Stream.Free end;
end;

procedure CheckMaterialCache;
var L: TRoadLaneLayout; S: Single; Asphalt, Concrete, Dirt, Gravel: Integer;
begin
  L:=Default(TRoadLaneLayout);
  Asphalt:=RoadMaterialRegister(739571415,6,2,L,S,3,False);
  Concrete:=RoadMaterialRegister(739571415,6,2,L,S,3,True);
  Check(Asphalt<>Concrete,'Different surfaces must not share cached pages');
  Check(Concrete=RoadMaterialRegister(739571415,6,2,L,S,3,True),
    'Same concrete road must reuse cached pages');
  Dirt:=RoadMaterialRegister(739571415,6,0,L,S,3,False,1);
  Gravel:=RoadMaterialRegister(739571415,6,0,L,S,3,False,2);
  Check((Dirt<>Gravel) and (Dirt<>Asphalt) and (Gravel<>Concrete),
    'Soil, aggregate and pavement must not alias in the cache');
  Check(Gravel=RoadMaterialRegister(739571415,6,0,L,S,3,False,2),'Gravel cache reuse');
  Writeln('PASS separate material profiles, reuse within material');
end;

procedure CheckPageCandidateSelection;
var L: TRoadLaneLayout; Seed: Single; Profile, Other: Integer;

  function Winner(const FirstBlock, SecondBlock: Integer;
    const FirstDistance, SecondDistance: Single): Integer;
  begin
    Result:=FirstBlock;
    if RoadPageCandidateWins(SecondDistance,Profile,SecondBlock,
      FirstDistance,Profile,FirstBlock) then
      Result:=SecondBlock;
  end;

  procedure CheckAliasedBlocks(const BlockA, BlockB: Integer);
  var Scan, Owner, Selected, Bakes: Integer;
  begin
    { These blocks share an address in the road directory's 64-block
      ring. Alternate enumeration order as mounted tiles can reorder. }
    Check(Abs(BlockA-BlockB)=64,'Fixture blocks alias the directory ring');
    Owner:=High(Integer);
    Bakes:=0;
    for Scan:=0 to 250 do
    begin
      if Odd(Scan) then Selected:=Winner(BlockA,BlockB,9,9)
      else Selected:=Winner(BlockB,BlockA,9,9);
      Check(Selected=BlockA,'Stable full-key tie break at one directory address');
      if Selected<>Owner then
      begin
        Owner:=Selected;
        Inc(Bakes);
      end;
    end;
    Check(Bakes=1,'Fixed focus does not alternate the directory owner');
    Check(Winner(BlockA,BlockB,9,4)=BlockB,'Closer alias may replace the owner');
    Check(Winner(BlockB,BlockA,4,9)=BlockB,'Closer alias wins independently of order');
  end;

begin
  L:=Default(TRoadLaneLayout);
  Profile:=RoadMaterialRegister(739571415,6,2,L,Seed,3,False);
  Other:=RoadMaterialRegisterArea(-17,3);
  Check((Profile>0) and (Other>Profile),'Separate ordered profile identities');
  Check(not RoadPageCandidateWins(9,Profile,0,9,Profile,0),'Identical key is not a new owner');
  Check(RoadPageCandidateWins(9,Profile,64,9,Other,-64),
    'Equal distance orders profiles before blocks');
  Check(not RoadPageCandidateWins(9,Other,-64,9,Profile,64),
    'Reverse comparison loses equal-distance profile tie');
  Check(RoadPageCandidateWins(4,Other,-64,9,Profile,64),
    'Nearest request wins across profiles before tie-breaking');
  CheckAliasedBlocks(0,64);
  CheckAliasedBlocks(-65,-1);
  Writeln('PASS deterministic directory winner, negative blocks, and distance change');
end;

procedure CheckUnpavedTags;
const Values:array[0..5] of string=('dirt','earth','gravel','compacted','fine_gravel','sand');
  Kinds:array[0..5] of Integer=(4,4,5,6,7,8);
var Tags:TOSMTags;P:TRoadParams;I:Integer;
begin
  for I:=0 to High(Values) do begin
    Tags:=TOSMTags.Create;
    try
      Tags.Add('highway','path');Tags.Add('surface',Values[I]);
      P:=TRoadBuilder.ParseRoadParams(Tags);
      Check(P.SurfaceKind=Kinds[I],Values[I]+': distinct material');
      Check(not P.IsMarked,Values[I]+': no lane paint');
    finally Tags.Free end;
  end;
  Tags:=TOSMTags.Create;
  try
    Tags.Add('highway','track');Tags.Add('tracktype','grade2');
    Check(TRoadBuilder.ParseRoadParams(Tags).SurfaceKind=ROAD_SURFACE_COMPACTED,'grade2 fallback');
    Tags.Add('surface','dirt');
    Check(TRoadBuilder.ParseRoadParams(Tags).SurfaceKind=ROAD_SURFACE_DIRT,'explicit surface beats grade');
  finally Tags.Free end;
  Writeln('PASS unpaved OSM tags and grade fallback');
end;

procedure CheckPathDiagonal;
var C:TGroundCompositeMesh; Contact:TMesh; V:TMeshVertex;
    Mode,I,N:Integer; A,B,D:TVector2;
  procedure Point(X,Y,Z,U,W:Single);
  begin
    V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z);
    if (Mode=2) and (C.VertexCount=2) then V.Position.Y:=Y+0.125;
    if (Mode=5) and (C.VertexCount=2) then V.Position.Z:=Z-0.60;
    if Mode=1 then U:=1-U;
    V.Normal:=Vector3(0,1,0);V.OsmId:=137;V.UV:=Vector2(U,W);
    if (Mode=3) and (C.VertexCount=3) then V.OsmId:=42;
    if (Mode=4) and (C.VertexCount=2) then V.UV.X:=0.16;
    C.AppendVertex(V,GROUND_MAT_ROAD_FOOTWAY);Contact.AddVertex(V);
  end;
begin
  for Mode:=0 to 5 do begin
    C:=TGroundCompositeMesh.Create;Contact:=TMesh.Create('path');
    try
      Point(-0.6916,180.50105,0.0179,0.00079,30.40457);
      Point(-2.8009,180.48386,0.6273,-0.00068,30.61587);
      Point(-1.9728,180.49315,0.5804,-0.00013,30.53285);
      Point(-4.3947,180.45688,-0.6383,0.35385,30.77509);
      C.AppendTriangle(0,1,2);Contact.AddTriangle(0,1,2);
      C.AppendTriangle(3,1,0);Contact.AddTriangle(3,1,0);
      C.TrimArrays;N:=C.RepairPathUV(Contact);
      Check(N=Ord(Mode<=1),'collapsed path UV or unsafe diagonal flip');
      Check(C.RepairPathUV(Contact)=0,'path UV repair is not stable');
      for I:=0 to 5 do Check(C.Indices[I]=Contact.Indices[I],'visual and wheel surface diverged');
      if N<>0 then for I:=0 to 1 do begin
        A:=C.UVOf(C.Indices[3*I]);B:=C.UVOf(C.Indices[3*I+1]);D:=C.UVOf(C.Indices[3*I+2]);
        Check(Abs((B.X-A.X)*(D.Y-A.Y)-(B.Y-A.Y)*(D.X-A.X))>0.02,'collapsed cross-street texture');
      end;
    finally Contact.Free;C.Free end;
  end;
end;

procedure CheckPathCorners;
var Mode:Integer; Reverse,Cache:Boolean;

  procedure Run;
  const Base=143.25;
  var
    C:TGroundCompositeMesh; Contact:TMesh; V:TMeshVertex;
    Original:array[0..39] of TVector3;
    Gap,NearY,FarY,SideY,RunY,H:Single;
    I,N,Count,Path,Street,Other,Land,Expected:Integer;
    DoubleAnchor:Boolean;

    procedure Add(X,Y,Z:Single; Mat,Way:Integer);
    begin
      V:=Default(TMeshVertex); V.Position:=Vector3(X,Y+Base,Z);
      V.Normal:=Vector3(0,1,0); V.OsmId:=Way;
      Original[C.VertexCount]:=V.Position;
      C.AppendVertex(V,Mat);
      if Cache then Contact.AddVertex(V);
    end;

    procedure CopyVertex(Source,Mat,Way:Integer);
    begin
      with Original[Source] do Add(X,Y-Base,Z,Mat,Way);
    end;

    procedure Tri(A,B,D:Integer);
    begin
      if Reverse then C.AppendTriangle(D,B,A,791) else C.AppendTriangle(A,B,D,791);
    end;

    procedure SecondFace;
    begin
      if Mode=15 then Exit;
      if DoubleAnchor then Tri(3,2,1) else Tri(3,0,1);
    end;

  begin
    C:=TGroundCompositeMesh.Create; Contact:=nil;
    if Cache then Contact:=TMesh.Create('contact');
    try
      Gap:=1/64; NearY:=0.137; FarY:=0.18; SideY:=0.151; RunY:=-0.058;
      Path:=GROUND_MAT_ROAD_FOOTWAY; Street:=GROUND_MAT_ROAD_MINOR;
      Land:=GROUND_MAT_TERRAIN; Other:=110; DoubleAnchor:=Mode in [2,3,18,19];
      case Mode of
        1:begin NearY:=-0.137; SideY:=-0.123; Path:=GROUND_MAT_ROAD_CYCLEWAY;
            Land:=GROUND_MAT_GRASS end;
        4:Street:=GROUND_MAT_ROAD_DIRT;
        5:Path:=GROUND_MAT_PAVEMENT;
        6:Land:=GROUND_MAT_WATER;
        7:Gap:=0.055;
        8:begin NearY:=0.19; SideY:=0.204 end;
        9:begin NearY:=0.010; SideY:=0.025 end;
        10:SideY:=-0.13;
        11:RunY:=0.058;
        12:Other:=111;
        13:FarY:=1.3;
        14:RunY:=-0.16;
      end;
      if DoubleAnchor then begin
        Gap:=1/64; FarY:=0;
        if Mode=2 then NearY:=-0.14;
      end;
      Add(0,0,0,Land,0); Add(3,FarY,0,Land,0);
      Add(0,NearY,Gap,Land,0);
      if DoubleAnchor then Add(0,0,0.0625,Land,0) else Add(0.25,SideY,RunY,Land,0);
      if Reverse then begin
        SecondFace;
        Tri(0,1,2);
      end else begin
        Tri(0,1,2);
        SecondFace;
      end;
      CopyVertex(0,Street,210); Add(-1,0,1,Street,210); Add(-1,0,-1,Street,210);
      if Mode<>16 then Tri(4,5,6);
      CopyVertex(0,Path,110); Add(0,0,-1,Path,110); Add(1,0,-1,Path,110);
      Tri(7,8,9);
      if DoubleAnchor then begin
        CopyVertex(2,Path,110); CopyVertex(3,Path,110); Add(-1,0,2,Path,110);
        Tri(10,11,12); Tri(7,10,11);
        if Mode=18 then Street:=GROUND_MAT_WATER;
        if Mode=19 then Other:=111;
        CopyVertex(3,Street,100+Other); Add(-2,0,0,Street,100+Other);
        Add(-2,0,1,Street,100+Other); Tri(13,14,15);
      end else begin
        CopyVertex(3,Path,Other); Add(2,0,-1,Path,Other); Add(2,0,-2,Path,Other);
        Tri(10,11,12);
        if Mode<>21 then Tri(7,8,10);
        if Mode=17 then begin
          CopyVertex(2,GROUND_MAT_WATER,315); Add(0,0,2,GROUND_MAT_WATER,315);
          Add(1,0,2,GROUND_MAT_WATER,315); Tri(13,14,15);
        end;
        if Mode=22 then begin
          Add(-3,0.012,0,Land,0); Tri(0,2,13);  { competing long edge }
        end;
        if Mode=20 then begin
          Add(0.12,0.14,0.03,Land,0); Tri(13,0,1);
        end;
      end;
      C.TrimArrays; N:=C.TriangleCount;
      Count:=C.LevelPathCorners(Contact);
      Expected:=0;
      if Mode in [0,1] then Expected:=2 else if Mode in [2,3] then Expected:=1;
      Check(Count=Expected,'path corner count '+IntToStr(Mode)+' got '+IntToStr(Count));
      Check(C.LevelPathCorners(Contact)=0,'corner must be stable on a second load');
      Check((N=C.TriangleCount) and (C.TriTileKeyOf(0)=791),'corner changed topology');
      for I:=0 to C.VertexCount-1 do begin
        H:=Original[I].Y;
        if (Expected>0) and (I=2) then H:=Base;
        if (Expected=2) and (I in [3,10]) then H:=Base+0.015;
        if (Expected=1) and (I=10) then H:=Base;
        Check(Abs(C.PositionOf(I).Y-H)<0.00002,'path corner height '+IntToStr(I));
        Check((C.PositionOf(I).X=Original[I].X) and (C.PositionOf(I).Z=Original[I].Z),
          'corner moved horizontal position');
        if Cache then Check(Abs(Contact.VertexAt[I].Position.Y-H)<0.00002,
          'corner contact height mismatch');
      end;
    finally Contact.Free; C.Free end;
  end;

begin
  for Mode:=0 to 22 do for Reverse:=False to True do for Cache:=False to True do Run;
  Writeln('PASS 92 path corner cases including contact mesh and reversed winding');
end;

procedure CheckInsideVerge;
var Mode:Integer;Reverse,Cache:Boolean;
  procedure Run;
  var C:TGroundCompositeMesh; Contact:TMesh;V:TMeshVertex;Count,I,Mat,Way:Integer;
      Height,Offset:Single;
    procedure Add(X,Y,Z:Single;Material,Id:Integer);
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z);
      V.Normal:=Vector3(0,1,0);V.UV:=Vector2(Offset,Z/6);V.OsmId:=Id;
      if Mode=9 then V.Normal:=Vector3(0.6,0.8,0);
      C.AppendVertex(V,Material);
      if Cache then Contact.AddVertex(V);
    end;
    procedure Tri(A,B,D:Integer);
    begin
      if Reverse then C.AppendTriangle(D,B,A,41) else C.AppendTriangle(A,B,D,41);
    end;
  begin
    C:=TGroundCompositeMesh.Create;Contact:=nil;
    if Cache then Contact:=TMesh.Create('contact');
    try
      Mat:=GROUND_MAT_ROAD_DIRT;Height:=0.038;Offset:=0;
      case Mode of
        1:begin Mat:=GROUND_MAT_ROAD_SAND;Height:=-Height end;
        2:Height:=0.122;
        3:Mat:=GROUND_MAT_ROAD_MINOR;
        4:Offset:=0.50;
      end;
      Add(0,Height,0,Mat,81);Add(1/32,0,-1/64,Mat,81);
      Add(1/32,0,1/32,Mat,81);Add(1.3,0,0,Mat,81);
      Tri(0,1,3);
      if Mode<>5 then Tri(2,0,3) else Tri(3,1,0);
      Mat:=GROUND_MAT_GRASS;Way:=0;
      case Mode of
        6:Mat:=GROUND_MAT_PAVEMENT;
        7:Mat:=GROUND_MAT_WATER;
        8:begin Mat:=GROUND_MAT_ROAD_DIRT;Way:=82 end;
      end;
      Add(0,Height,0,Mat,Way);Add(-1,0,-1,Mat,Way);Add(-1,0,1,Mat,Way);
      if Mode<>10 then Tri(4,5,6);
      C.TrimArrays;Count:=C.LevelDirtJoins(Contact);
      Check(C.LevelDirtJoins(Contact)=0,'bend correction accumulated');
      if Mode in [0,1] then begin
        Check(Count>=2,'unresolved paired folds');
        for I:=1 to 2 do Check(Abs(C.PositionOf(0).Y-C.PositionOf(I).Y)<0.015,'steep sliver remains on the road');
      end else Check((Count=0) and (C.PositionOf(0).Y=Height),'disturbed protected grade '+IntToStr(Mode));
      Check(C.PositionOf(0).Y=C.PositionOf(4).Y,'road and land have different heights');
      Check((C.PositionOf(3).Y=0) and (C.PositionOf(6).Y=0),'fixed supports moved');
      if Cache then for I:=0 to 6 do
        Check(Abs(C.PositionOf(I).Y-Contact.VertexAt[I].Position.Y)<0.00001,'contact out of sync');
    finally Contact.Free;C.Free end;
  end;
begin
  for Mode:=0 to 10 do for Reverse:=False to True do for Cache:=False to True do Run;
end;

procedure CheckDirtPathMeeting;
var Mode:Integer;Reverse,Cache:Boolean;
  procedure Run;
  var C:TGroundCompositeMesh; Contact:TMesh;V:TMeshVertex;
      Count,I,Dirt,Path,Land:Integer;
      Height,Outside,FootWidth,Tip:Single;
      Orig:array[0..17] of Single;
    procedure Add(X,Y,Z,U:Single;Surface:TGroundMaterialId;Owner:Integer);
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z);
      V.Normal:=Vector3(0.040,0.997,0.065);V.UV:=Vector2(U,Z/5);V.OsmId:=Owner;
      if Mode=9 then V.Normal:=Vector3(0,0.8,0.6);
      Orig[C.VertexCount]:=Y;
      C.AppendVertex(V,Surface);
      if Cache then Contact.AddVertex(V);
    end;
    procedure Tri(A,B,D:Integer);
    begin
      if Reverse then C.AppendTriangle(D,B,A,71) else C.AppendTriangle(A,B,D,71);
    end;
  begin
    C:=TGroundCompositeMesh.Create;Contact:=nil;
    if Cache then Contact:=TMesh.Create('contact');
    try
      Dirt:=GROUND_MAT_ROAD_DIRT;Path:=GROUND_MAT_ROAD_FOOTWAY;Land:=GROUND_MAT_TERRAIN;
      Height:=0.135;Outside:=1.3;FootWidth:=-0.125;
      case Mode of
        1:begin Dirt:=GROUND_MAT_ROAD_SAND;Path:=GROUND_MAT_ROAD_CYCLEWAY;Outside:=-0.2 end;
        2:Outside:=1;
        3:Height:=0.275;
        4:FootWidth:=-0.85;
        5:Land:=GROUND_MAT_WATER;
        6:Path:=GROUND_MAT_PAVEMENT;
        7:Height:=0.035;
        8:Dirt:=GROUND_MAT_ROAD_MINOR;
      end;
      { A taper of soil between two ribbons. The vertex at the origin
        belongs to both. The first path segment doubles back on itself
        in height while the next two bank segments form a second crease. }
      Add(0,0,0,Outside,Dirt,70);Add(1.16,-0.144,2.25,1,Dirt,70);
      Add(1.27,-0.144,2.47,1,Dirt,70);Add(1.86,-0.211,3.64,1,Dirt,70);
      Add(0.02,-0.083,1.45,0.72,Dirt,70);
      Tri(4,1,0);Tri(4,2,1);Tri(2,4,3);
      Add(0,0,0,0,Path,74);Add(0,Height,-0.4,0,Path,74);
      Add(FootWidth,0.195,-1.2,0,Path,74);Add(-0.035,0.195,-1.2,1,Path,74);
      Tri(5,6,7);Tri(6,7,8);
      Add(0,0,0,0,Land,0);Add(0,Height,-0.4,0,Land,0);
      Add(1.16,-0.144,2.25,0,Land,0);Add(1.27,-0.144,2.47,0,Land,0);
      Add(1.86,-0.211,3.64,0,Land,0);
      Tri(9,11,10);
      if Mode<>10 then begin Tri(11,12,10);Tri(12,13,10) end;
      if Mode=11 then begin
        Add(0,Height,-0.4,0,Path,81);Add(0.4,0.2,-1.1,1,Path,81);
        Add(0.3,0.2,-1,1,Path,81);Tri(14,15,16);
      end;
      C.TrimArrays;Count:=C.LevelPathCorners(Contact);
      Check(C.LevelPathCorners(Contact)=0,'path bend correction accumulated');
      Tip:=C.PositionOf(6).Y;
      if Mode in [0,1] then begin
        Check((Count>=2) and (Tip<0.08) and (Tip>0.035),'dirt corner tip '+FloatToStr(Tip));
        Check((C.PositionOf(1).Y> -0.14) and (C.PositionOf(1).Y< -0.104),'adjacent fold remains');
        Check((C.PositionOf(0).Y=0) and (C.PositionOf(5).Y=0),'fixed junction moved');
        Check((C.PositionOf(1).Y=C.PositionOf(11).Y) and (Tip=C.PositionOf(10).Y),'land detached');
        Check((C.PositionOf(3).Y=Orig[3]) and (C.PositionOf(7).Y=Orig[7]),'fixed ribbon moved');
      end else begin
        Check(Count=0,'changed protected path '+IntToStr(Mode));
        for I:=0 to C.VertexCount-1 do Check(C.PositionOf(I).Y=Orig[I],'protected path height');
      end;
      if Cache then for I:=0 to C.VertexCount-1 do
        Check(Abs(C.PositionOf(I).Y-Contact.VertexAt[I].Position.Y)<0.00001,'contact out of sync');
    finally Contact.Free;C.Free end;
  end;
begin
  for Mode:=0 to 11 do for Reverse:=False to True do for Cache:=False to True do Run;
end;

procedure CheckDirtGrade;
var Mode:Integer;Reverse,Cache:Boolean;

  procedure Run;
  var C:TGroundCompositeMesh; Contact:TMesh; V:TMeshVertex; Gap,Rise,H:Single;
      N,I,Mat,Other,Way,Count:Integer;
    procedure Add(X,Y,Z,U:Single;Material,Id:Integer);
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X,Y,Z);
      V.Normal:=Vector3(0,1,-0.08).Normalize;
      if Mode=9 then V.Normal:=Vector3(0,0.6,0.8);
      V.OsmId:=Id; V.UV:=Vector2(U,Z/6);
      C.AppendVertex(V,Material);
      if Cache then Contact.AddVertex(V);
    end;
    procedure Tri(A,B,D:Integer);
    begin
      if Reverse then C.AppendTriangle(D,B,A,456)
      else C.AppendTriangle(A,B,D,456);
    end;
  begin
    C:=TGroundCompositeMesh.Create;Contact:=nil;
    if Cache then Contact:=TMesh.Create('contact');
    try
      Gap:=1/64;Rise:=0.022;Mat:=GROUND_MAT_ROAD_DIRT;Other:=Mat;Way:=101;
      case Mode of
        1:begin Mat:=GROUND_MAT_ROAD_SAND;Rise:=-Rise end;
        2:Way:=100;                  { one continuous way }
        3:Other:=GROUND_MAT_ROAD_MINOR;
        4:Rise:=0.12;                { genuine step }
        5:Gap:=0.32;
        6:Rise:=0.004;
        7:Other:=GROUND_MAT_WATER;
        10:Mat:=GROUND_MAT_ROAD_FOOTWAY;
        12:Other:=GROUND_MAT_PAVEMENT;
      end;
      Add(-2,Rise,-Gap,0,Mat,100); Add(2,Rise,-Gap,1,Mat,100);
      Add(-2,0,0,0,Mat,100); Add(2,0,0,1,Mat,100);
      Add(-2,0,0,0,Other,Way);
      if Mode=8 then Add(2,0,1,1,Other,Way) else Add(2,0,0,1,Other,Way);
      Add(0,0,3,0.5,Other,Way);
      Add(-2,Rise,-Gap,0.5,GROUND_MAT_GRASS,0);
      if Reverse then begin Tri(2,1,3);Tri(0,1,2) end
      else begin Tri(0,1,2);Tri(2,1,3) end;
      if Mode<>11 then Tri(4,5,6);   { unused vertices are not a junction }
      if Mode in [13,14] then begin         { branch with a second competing short edge }
        if Mode=13 then Add(-2,-0.01,-Gap*2,0,Mat,100) else Add(-2,-Rise,-Gap*2,0,Mat,100);
        Add(-3,0,-0.2,0,Mat,100);
        Tri(0,8,9);
      end;
      C.TrimArrays;N:=C.TriangleCount;
      Count:=C.LevelDirtJoins(Contact);
      Check(C.LevelDirtJoins(Contact)=0,'repeat road grade correction');
      if Mode in [0,1] then begin
        Check(Count=2,'missing pair of strips');H:=-0.08*Gap;
      end else begin
        Check(Count=0,'changed non-joint '+IntToStr(Mode));H:=Rise;
      end;
      Check((C.TriangleCount=N) and (C.TriTileKeyOf(0)=456),'grade changed topology');
      for I in [0,1,7] do begin
        Check(Abs(C.PositionOf(I).Y-H)<0.00001,'grade and welded terrain');
        Check(Abs(C.PositionOf(I).Z+Gap)<0.00001,'grade moved XZ');
        if Cache then Check(Abs(Contact.VertexAt[I].Position.Y-H)<0.00001,'CPU contact height');
      end;
      for I in [2,3,4,5] do Check(C.PositionOf(I).Y=0,'grade moved shared edge');
    finally Contact.Free;C.Free end;
  end;
begin
  for Mode:=0 to 14 do for Reverse:=False to True do for Cache:=False to True do Run;
  Writeln('PASS 60 dirt grade cases including contact mesh and reversed winding');
end;

procedure CheckJunctionUVIsolation;
var L:TIntCaptureLayerArray;Grid:TTerrainGrid;Projection:TLocalProjection;
    Meshes:TCarvedMatMeshArray;Stats:TCarveGroundStats;I,J,K,N,Inside,Outside:Integer;
    Mat:Integer;M:TMesh;V:TMeshVertex;X,U:Single;
  procedure Ribbon(Index:Integer;Left,Right,Shift:Single);
  var R:^TIntCaptureLayer;
    procedure Corner(I:Integer;PX,PZ:Single);
    begin
      R^.Rings[0][I].X:=LatQuant(PX);R^.Rings[0][I].Z:=LatQuant(PZ);
      R^.Mesh.AddVertex(Vector3(PX,0,PZ),Vector3(0,1,0),Vector2(Shift+(PZ+1)*0.5,PX*0.1));
    end;
  begin
    R:=@L[Index];R^.ZIndex:=30-Index;R^.UVMode:=iumBary;R^.MatId:=Mat;
    SetLength(R^.Rings,1);SetLength(R^.Rings[0],4);
    R^.Mesh:=TMesh.Create;R^.Mesh.CurrentOsmId:=349;
    Corner(0,Left,-1);Corner(1,Right,-1);Corner(2,Right,1);Corner(3,Left,1);
    R^.Mesh.AddTriangle(0,2,1);R^.Mesh.AddTriangle(0,3,2);
  end;
begin
  { A crossing and the source ribbon have the same material, owner and
    boundary positions. Their UV domains must never share a render vertex. }
  Projection:=TLocalProjection.Create(TLatLon.Make(0,0));
  try
    Grid:=Default(TTerrainGrid);Grid.Valid:=True;Grid.WorldPx:=8388608;
    Grid.GPX0:=4194302;Grid.GPY0:=4194302;
    Grid.HMW:=5;Grid.HMH:=5;Grid.Step:=1;Grid.Subdiv:=1;Grid.PitchPx:=1;Grid.NX:=5;Grid.NZ:=5;
    for N:=0 to 1 do begin
      if N=0 then Mat:=GROUND_MAT_ROAD_FOOTWAY else Mat:=GROUND_MAT_ROAD_SERVICE;
      SetLength(L,2);Ribbon(0,-2,2,ROAD_JUNCTION_UV_SHIFT);Ribbon(1,-7,7,0);
      Inside:=0;Outside:=0;Meshes:=nil;
      try
        CarveGroundInt(Grid,Projection,L,GROUND_MAT_TERRAIN,1/8,256,Meshes,Stats,1);
        Check(Stats.Fail='','junction carve failed '+Stats.Fail);
        for I:=0 to High(Meshes) do if Meshes[I].MatId=Mat then begin
          M:=Meshes[I].Mesh;
          for J:=0 to M.TriangleCount-1 do begin
            X:=0;
            for K:=0 to 2 do X+=M.Vertices[M.Indices[J*3+K]].Position.X;
            if Abs(X)<6 then begin Inc(Inside);U:=ROAD_JUNCTION_UV_SHIFT end
            else begin Inc(Outside);U:=0 end;
            for K:=0 to 2 do begin
              V:=M.Vertices[M.Indices[J*3+K]];
              Check(V.OsmId=349,'junction lost source way');
              Check(Abs(V.UV.X-U-(V.Position.Z+1)*0.5)<0.02,'junction UV crosses layers');
            end;
          end;
        end;
        Check((Inside>1) and (Outside>1),'junction test needs interior and exterior triangles');
      finally
        for I:=0 to High(Meshes) do Meshes[I].Mesh.Free;
        L[0].Mesh.Free;L[1].Mesh.Free;L:=nil;
      end;
    end;
  finally Projection.Free end;
  Writeln('PASS separate junction and ribbon UVs for a footway and a driveway');
end;

procedure CheckBoundaryCoverage;
var Grid:TTerrainGrid;Projection:TLocalProjection;Flip,Mirror:Boolean;Shift,Span:Integer;
  procedure Exercise;
  var L:TIntCaptureLayerArray; Meshes:TCarvedMatMeshArray; Stats:TCarveGroundStats;
    I,J:Integer; M:TMesh; A,B,C:TVector3; Total,Outside,Foot,Size,Expect:Double; Ring:TLatRing;
    function Corner(U:Integer):TVector3;
    begin
      Result:=M.Vertices[M.Indices[J*3+U]].Position;
    end;
    procedure Point(Index,X,Z:Integer);
    begin
      if Mirror xor Flip then Index:=High(Ring)-Index;
      X+=Shift;
      if Mirror then X:=-X;
      if Flip then begin Ring[Index].X:=Z; Ring[Index].Z:=X end
      else begin Ring[Index].X:=X;Ring[Index].Z:=Z end;
    end;
  begin
    { A narrow path touches the cell to the east for 1 to 100 lattice
      units, or misses / crosses it by one or two units. }
    SetLength(Ring,5);
    Point(0,-120,-130);Point(1,0,0);Point(2,0,Span);Point(3,-76,200);Point(4,-140,200);
    Expect:=0;
    for I:=0 to High(Ring) do
      Expect+=Int64(Ring[I].X)*Ring[(I+1) mod Length(Ring)].Z-Int64(Ring[I].Z)*Ring[(I+1) mod Length(Ring)].X;
    Expect:=Expect/(2*LATTICE_UNITS_PER_M*LATTICE_UNITS_PER_M);
    SetLength(L,1);L[0].MatId:=GROUND_MAT_ROAD_FOOTWAY;L[0].UVMode:=iumPlanar;L[0].InvUV:=1/6;
    SetLength(L[0].Rings,1);L[0].Rings[0]:=Ring;
    CarveGroundInt(Grid,Projection,L,GROUND_MAT_TERRAIN,1/8,256,Meshes,Stats,1);
    Total:=0;Outside:=0;Foot:=0;
    try
      Check(Stats.Fail='','carve failed '+Stats.Fail);
      for I:=0 to High(Meshes) do begin
        M:=Meshes[I].Mesh;
        for J:=0 to M.TriangleCount-1 do begin
          A:=Corner(0);B:=Corner(1);C:=Corner(2);
          Size:=Abs(Double(B.X-A.X)*(C.Z-A.Z)-Double(B.Z-A.Z)*(C.X-A.X))*0.5;
          Total+=Size;
          if Meshes[I].MatId<>GROUND_MAT_ROAD_FOOTWAY then Continue;
          Foot+=Size;
          if Flip then begin
            if ((A.Z+B.Z+C.Z)>0) xor Mirror then Outside+=Size;
          end else if ((A.X+B.X+C.X)>0) xor Mirror then Outside+=Size;
        end;
      end;
      Check(Abs(Foot-Expect)<0.04,'coincident edge flooded a grid cell or removed part of a path');
      if Shift<=0 then Check(Outside=0,'outside face on coincident grid line');
      A:=Projection.Project(TerrainGridNodeLatLon(Grid,0,0));
      B:=Projection.Project(TerrainGridNodeLatLon(Grid,Grid.NX-1,Grid.NZ-1));
      Check(Abs(Total-Abs((LatQuant(A.X)-LatQuant(B.X))*(LatQuant(A.Z)-LatQuant(B.Z)))/
        (LATTICE_UNITS_PER_M*LATTICE_UNITS_PER_M))<0.005,'terrain coverage changed');
    finally
      for I:=0 to High(Meshes) do Meshes[I].Mesh.Free;
    end;
  end;
begin
  Projection:=TLocalProjection.Create(TLatLon.Make(0,0));
  try
    Grid:=Default(TTerrainGrid);Grid.Valid:=True;Grid.WorldPx:=8388608;
    Grid.GPX0:=4194302;Grid.GPY0:=4194302;
    Grid.HMW:=5;Grid.HMH:=5;Grid.Step:=1;Grid.Subdiv:=1;Grid.PitchPx:=1;Grid.NX:=5;Grid.NZ:=5;
    for Flip:=False to True do for Mirror:=False to True do
      for Shift:=-2 to 2 do for Span in [1,2,25,100] do Exercise;
  finally Projection.Free end;
  Writeln('PASS 80 grid-boundary coverage cases');
end;

procedure CheckCachedGridCell(Full,Clamped,Matching:Boolean);
var C:TGroundCompositeMesh;I,M,N:Integer;U:Single;
  procedure Add(X,Z,V:Single);
  var P:TMeshVertex;
  begin
    P:=Default(TMeshVertex);P.Position:=Vector3(X,0,Z);P.Normal:=Vector3(0,1,0);
    P.UV:=Vector2(V,Z/6);P.OsmId:=303;C.AppendVertex(P,GROUND_MAT_ROAD_FOOTWAY);
  end;
begin
  C:=TGroundCompositeMesh.Create;
  try
    if Clamped then U:=0 else U:=1;
    Add(0,0,0.005);Add(4,4,U);Add(4,0,U);Add(0,4,0);Add(0,1/64,0.003);Add(-1,1,1);
    C.AppendTriangle(0,1,2,15);
    if Full then begin C.AppendTriangle(3,1,4,16); C.AppendTriangle(4,1,0,17) end;
    C.AppendTriangle(0,4,5,18);
    for I:=0 to 4 do begin
      M:=GROUND_MAT_GRASS;
      if (I=3) and not Matching then M:=GROUND_MAT_FOREST_FLOOR;
      C.AddCompVert(C.Verts[I].PoolIdx,Vector2(1,1),0,M);
    end;
    C.TrimArrays;N:=C.RecoverClampedRoadCells;
    Check(C.TriTileKeyOf(0)=15,'keep tile key');
    Check(C.MatIdOf(0)=GROUND_MAT_ROAD_FOOTWAY,'preserve shared path vertex');
    Check(C.RecoverClampedRoadCells=0,'recovery must be idempotent');
    if Full and Clamped and Matching then begin
      Check((N=1) and (C.TriangleCount=4) and (C.VertexCount=11),'rebind one flooded cell in place');
      for I:=0 to 8 do Check(C.MatIdOf(C.Indices[I])=GROUND_MAT_GRASS,'road stain left on land');
      Check(C.MatIdOf(1)=GROUND_MAT_GRASS,'unused path point would mark the verge');
    end else Check((N=0) and (C.Indices[0]=0),'legitimate geometry was changed');
  finally C.Free end;
end;

procedure CheckDiagonalCut(Reverse:Boolean);
var C:TGroundCompositeMesh;Model:TTileModel;R:TPreparedRoadSurface;
    Seg:TTileRoadSeg;V:TMeshVertex;I:Integer;A:Single;
  procedure Point(X,Z:Single);
  begin
    V.Position:=Vector3(X,0,Z);
    V.UV:=Vector2(0.5+X/Seg.Width,Z/6);
    C.AppendVertex(V,GROUND_MAT_ROAD_DIRT);
  end;
begin
  C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;R:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=826;Seg.Width:=3.5;Seg.Z1:=20;
    Seg.Surface.Asphalt:=ROAD_SURFACE_DIRT;Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=6;
    Model.AddRoadSeg(Seg);
    V:=Default(TMeshVertex);V.OsmId:=826;V.Normal:=Vector3(0,1,0);
    { The third corner is much closer to the edge than either end.
      UV projection follows the old centreline beyond the bend. }
    Point(0.5,0);Point(5.3,0);Point(1.75,0.62);
    if Reverse then C.AppendTriangle(2,1,0) else C.AppendTriangle(0,1,2);
    V.OsmId:=0;
    for I:=0 to 1 do begin
      V.Position:=C.PositionOf(I);C.AppendVertex(V,GROUND_MAT_GRAVEL);
    end;
    C.TrimArrays;
    R:=PrepareRoadSurface(C,Model,TVector3.Zero,TVector3.Zero,1);
    for I:=0 to 1 do begin
      A:=R.Style[2*4+I];
      Check(Abs((A-Round(A))*64-0.62)<0.001,'use perpendicular distance to diagonal cut');
    end;
  finally R.Free;C.Free;Model.Free end;
end;

procedure CheckCutBank;
var C:TGroundCompositeMesh;Model:TTileModel;R:TPreparedRoadSurface;
    Seg:TTileRoadSeg;V:TMeshVertex;I:Integer;
begin
  C:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;R:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=812;Seg.Width:=4;Seg.Z1:=20;
    Seg.Surface.Asphalt:=ROAD_SURFACE_DIRT;Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=6;
    Model.AddRoadSeg(Seg);
    V:=Default(TMeshVertex);V.OsmId:=812;V.Normal:=Vector3(0,1,0);
    for I:=0 to 3 do begin
      V.Position:=Vector3(0.7+(I div 2),0,3*(I mod 2));V.UV:=Vector2(0.5+V.Position.X/4,V.Position.Z/6);
      C.AppendVertex(V,GROUND_MAT_ROAD_DIRT);
    end;
    C.AppendTriangle(0,1,2);C.AppendTriangle(1,3,2);
    V.OsmId:=0;
    for I:=2 to 3 do begin
      V.Position:=C.PositionOf(I);C.AppendVertex(V,GROUND_MAT_GRAVEL);
    end;
    C.TrimArrays;
    R:=PrepareRoadSurface(C,Model,TVector3.Zero,TVector3.Zero,1);
    for I:=0 to 3 do begin
      Check((R.Style[I*4]<Round(R.Style[I*4]))=(I>=2),'mark only the two actual gravel contacts');
      Check(Round(R.Style[I*4+1])=GROUND_MAT_GRAVEL,'preserve gravel at inward cut');
      Check(R.Style[I*4+2]=ROAD_STYLE_UNPAVED,'keep unpaved flag');
    end;
  finally R.Free;C.Free;Model.Free end;
end;

procedure CheckDirtBranch(Lift:Single; Deck,Mixed,Reverse:Boolean;
  OneCorner:Boolean=False; Width:Single=4);
var Comp:TGroundCompositeMesh; Model:TTileModel; S:TPreparedRoadSurface;
  Seg:TTileRoadSeg; I,Land:Integer; Shared:Boolean;
  Upper,Mid:Single;
  procedure Vertex(Way:Int64; M:Integer; X,Y,Z,U,V:Single);
  var P:TMeshVertex;
  begin
    P:=Default(TMeshVertex);P.Normal:=Vector3(0,1,0);P.OsmId:=Way;
    P.Position:=Vector3(X,Y,Z);P.UV:=Vector2(U,V/6);Comp.AppendVertex(P,M);
  end;
  function Reach(V,Side:Integer):Single;
  var A:Single;
  begin
    A:=S.Style[V*4+Side];Result:=(A-Round(A))*64;
  end;
  function MixAt(V:Integer):Single;
  var A:Single;
  begin
    A:=S.Coord[V*4+3];Result:=A-Round(A);
  end;
  procedure CheckIsolated;
  var C:TGroundCompositeMesh; Ref:TPreparedRoadSurface; P:TMeshVertex;V,K:Integer;
  begin
    { There is a legitimate fade of wheel ruts outside the nominal strip
      even with the branch removed. Compare against that exact bend. }
    C:=TGroundCompositeMesh.Create; Ref:=nil;
    try
      P:=Default(TMeshVertex);P.Normal:=Vector3(0,1,0);P.OsmId:=201;
      for V:=0 to 5 do begin
        P.Position:=Comp.PositionOf(V);P.UV:=Comp.UVOf(V);
        C.AppendVertex(P,GROUND_MAT_ROAD_DIRT);
      end;
      for V:=0 to 3 do C.AppendTriangle(Comp.Indices[V*3],Comp.Indices[V*3+1],Comp.Indices[V*3+2]);
      P.OsmId:=0;P.UV:=Vector2(0,0);
      for V:=0 to 5 do if V<>3 then begin
        P.Position:=Comp.PositionOf(V);C.AppendVertex(P,Land);
      end;
      C.TrimArrays;
      Ref:=PrepareRoadSurface(C,Model,TVector3.Zero,TVector3.Zero,1);
      for V:=0 to 5 do begin
        for K:=0 to 3 do
          Check(Ref.Style[V*4+K]=S.Style[V*4+K],'unrelated road changed coverage or material');
        Check(MixAt(V)=Ref.Coord[V*4+3]-Round(Ref.Coord[V*4+3]),'unrelated road changed wheel tracks');
      end;
      Check((MixAt(6)=0) and (MixAt(7)=0),'no opening on the unrelated road');
    finally Ref.Free;C.Free end;
  end;
  procedure Mouth(V0,V1:Integer);
  var Required:Single;
  begin
    Required:=Width-0.08;
    if Width<1 then Required:=2.5;
    Check((Reach(V0,0)+Reach(V1,0)>Required) and
      (Reach(V0,1)+Reach(V1,1)>Required),'two exposed corners must open in the middle');
    Check((Abs(MixAt(V0))>0.22) and (Abs(MixAt(V1))>0.22),'blend over sliver');
  end;
begin
  Comp:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;S:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=201;Seg.Width:=6;Seg.Z1:=20;
    Seg.Surface.Asphalt:=ROAD_SURFACE_DIRT; Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=6;
    Model.AddRoadSeg(Seg);
    Upper:=8+Width;Mid:=8+Width*0.5;
    Seg.WayId:=202;Seg.Width:=Width;Seg.Z0:=Mid;Seg.Z1:=Mid;Seg.X1:=18;
    Seg.IsBridge:=Deck;
    if Mixed then Seg.Surface.Asphalt:=ROAD_SURFACE_COMPACTED;
    Model.AddRoadSeg(Seg);
    { Both end points of the side road touch land. The rounded apron
      extends 3 m outside the UV strip and contains a 4 cm sliver. }
    Vertex(201,GROUND_MAT_ROAD_DIRT,6,0,8,1.5,8);
    Vertex(201,GROUND_MAT_ROAD_DIRT,6,0,Upper,1.5,Upper);
    Vertex(201,GROUND_MAT_ROAD_DIRT,5.96,0,Upper,1.493333,Upper);
    Vertex(201,GROUND_MAT_ROAD_DIRT,3,0,Mid,1,Mid);
    Vertex(201,GROUND_MAT_ROAD_DIRT,3,0,8,1,8);
    Vertex(201,GROUND_MAT_ROAD_DIRT,3,0,Upper,1,Upper);
    if OneCorner then Upper+=0.3;
    Vertex(202,GROUND_MAT_ROAD_DIRT,6,Lift,8,Ord(Reverse),6);
    Vertex(202,GROUND_MAT_ROAD_DIRT,6,Lift,Upper,Ord(not Reverse),6);
    Vertex(202,GROUND_MAT_ROAD_DIRT,12,Lift,8,Ord(Reverse),12);
    Vertex(202,GROUND_MAT_ROAD_DIRT,12,Lift,Upper,Ord(not Reverse),12);
    Comp.AppendTriangle(0,2,1); Comp.AppendTriangle(0,3,2);
    Comp.AppendTriangle(0,4,3); Comp.AppendTriangle(2,3,5);
    Comp.AppendTriangle(6,7,8); Comp.AppendTriangle(8,7,9);
    Land:=GROUND_MAT_GRASS;
    for I:=0 to 9 do if I<>3 then
      Vertex(0,Land,Comp.PositionOf(I).X,Comp.PositionOf(I).Y,Comp.PositionOf(I).Z,0,0);
    Comp.TrimArrays;
    S:=PrepareRoadSurface(Comp,Model,TVector3.Zero,TVector3.Zero,1);
    Shared:=(Lift=0) and not Deck and not OneCorner;
    for I:=0 to 2 do begin
      Check((Abs(Reach(I,0))<0.001) or (Abs(Reach(I,1))<0.001),'bank must stay exposed');
      Check(S.Style[I*4+2]=ROAD_STYLE_UNPAVED,'keep exact style bits');
      Check(Round(S.Style[I*4+1])=Land,'right bank id');
    end;
    if Shared then begin
      Mouth(0,1);Mouth(0,2);
      Check((Reach(3,0)>0.7) and (Reach(3,1)>0.7),'no bank inside the road');
      Check((MixAt(0)<0)=Mixed,'incompatible materials use a common transition');
      Check(Abs(MixAt(0)-MixAt(6))<0.0001,'both road profiles blend at the joint');
    end else begin
      CheckIsolated;
      Check((Reach(0,0)=0) and (Reach(0,1)=0),'no reach between different decks');
    end;
    Check(Comp.TriangleCount=6,'no triangles added for dirt blend');
  finally S.Free;Model.Free;Comp.Free end;
end;

procedure CheckAdjacentLand;
var Comp:TGroundCompositeMesh;Model:TTileModel;Geo:TIndexedFaceSetNode;
  V:TMeshVertex;Seg:TTileRoadSeg;Style:TFloatVertexAttributeNode;I:Integer;
begin
  Comp:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;Geo:=TIndexedFaceSetNode.Create;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=91;Seg.Width:=4;Seg.Z1:=20;
    Seg.Surface.Asphalt:=ROAD_SURFACE_DIRT;Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=6;
    Model.AddRoadSeg(Seg);
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=91;
    for I:=0 to 3 do begin
      V.Position:=Vector3(-2+4*(I mod 2),0.005,20*(I div 2));V.UV:=Vector2(I mod 2,V.Position.Z/6);
      Comp.AppendVertex(V,GROUND_MAT_ROAD_DIRT);
    end;
    Comp.AppendTriangle(0,2,1);Comp.AppendTriangle(1,2,3);
    V.OsmId:=0;
    for I:=0 to 3 do begin
      V.Position:=Vector3(-2+4*(I mod 2),0,20*(I div 2));
      Comp.AppendVertex(V,2+I mod 2); { forest left, sand right; different layer bias }
    end;
    Comp.TrimArrays;AttachRoadSurface(Geo,Comp,Model,Vector3(0,0,0),1);
    Style:=Attribute(Geo,'roadStyle');
    for I:=0 to 3 do begin
      Check(Round(Style.FdValue.Items[I*4])=2,'left shoulder follows forest');
      Check(Round(Style.FdValue.Items[I*4+1])=3,'right shoulder follows sand');
      Check(Round(Style.FdValue.Items[I*4+2]) div ROAD_STYLE_UNPAVED=1,'unpaved kind in shader');
      Check((Round(Style.FdValue.Items[I*4+2]) and 1)=0,'no paint on dirt');
    end;
    Check(Comp.VertexCount=8,'shoulder does not add geometry');
    Writeln('PASS adjacent land, independent sides, layer offset, no extra geometry');
  finally Geo.Free;Model.Free;Comp.Free end;
end;

procedure CheckPavedBorders(M:Integer; Bridge:Boolean);
var Comp:TGroundCompositeMesh;Model:TTileModel;S:TPreparedRoadSurface;
  Seg:TTileRoadSeg;I,Side:Integer;Left,Right:Single;
  procedure Strip(X0,X1:Single;Mat:Integer;Owner:Int64);
  var N,J:Integer;V:TMeshVertex;
  begin
    N:=Comp.VertexCount;V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Owner;
    for J:=0 to 3 do begin
      if J mod 2=0 then V.Position.X:=X0 else V.Position.X:=X1;
      V.Position.Z:=6*(J div 2);V.UV:=Vector2(J mod 2,V.Position.Z/4);
      Comp.AppendVertex(V,Mat);
    end;
    Comp.AppendTriangle(N,N+2,N+1);Comp.AppendTriangle(N+1,N+2,N+3);
  end;
begin
  Comp:=TGroundCompositeMesh.Create;Model:=TTileModel.Create;S:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=93;Seg.Width:=4;Seg.Z1:=6;Seg.IsBridge:=Bridge;
    Seg.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=4;
    Seg.Surface.ForwardLanes:=1;Seg.Surface.BackwardLanes:=1;Seg.Surface.Condition:=2;
    Model.AddRoadSeg(Seg);
    Strip(-2,2,M,93);Strip(-3,-2,GROUND_MAT_SAND,0);Strip(2,3,GROUND_MAT_PAVEMENT,0);
    Comp.TrimArrays;
    S:=PrepareRoadSurface(Comp,Model,TVector3.Zero,TVector3.Zero,1,2);
    for I:=0 to 3 do begin
      Left:=S.Style[I*4];Right:=S.Style[I*4+1];
      if M=GROUND_MAT_ROAD_MINOR then begin
        Check((Round(Left)=1) and (Right=1),'Lane counts and hard kerb survive encoding');
        if Bridge then Check(Left=1,'No sand on bridge decks')
        else Check(Round(Frac(Left)*64)=GROUND_MAT_SAND+1,'Sand encoded on exposed side');
      end else begin
        Side:=Ord(Frac(S.Style[I*4+3])>0);
        Check(Round(Frac(S.Style[I*4+2+Side])*64)=GROUND_MAT_SAND+1,'Real adjacent land on polygon');
        Check(Frac(S.Style[I*4+3-Side])=0,'No deposit along an internal diagonal or hard edge');
        Check(Abs(S.Style[I*4+Side]-4*(I mod 2))<0.001,'Metric distance across full triangle');
      end;
    end;
    Check((Comp.VertexCount=12) and (Comp.TriangleCount=6),'Verge uses original mesh');
  finally S.Free;Model.Free;Comp.Free end;
end;

{ A central Moscow ride can exhaust the page table before a second tile
  arrives. A later tile must keep exact lanes, markings and verge data. }
procedure CheckLongRide;
var L:TRoadLaneLayout;I,First,Direct,Twin:Integer;A,B:Single;
    Model:TTileModel;Comp:TGroundCompositeMesh;S:TPreparedRoadSurface;
    V:TMeshVertex;Seg:TTileRoadSeg;
begin
  L:=Default(TRoadLaneLayout);L.Count:=3;L.Custom:=1;L.Edge:=0.3;
  L.Widths[0]:=3;L.Widths[1]:=3.1;L.Widths[2]:=3.3;
  First:=RoadMaterialRegister(900000001,10,3,L,A);
  Check(RoadProfileHasPages(First),'No space at start of cache stress test');
  for I:=2 to 20000 do
    Direct:=RoadMaterialRegister(900000000+I,10,3,L,A);
  Twin:=RoadMaterialRegister(901000301,10,3,L,B,2);
  Check((Direct>0) and not RoadProfileHasPages(Direct),'Layout dropped on page overflow');
  Check((Direct=Twin) and (A<>B),'Share the layout only, preserve the material seed');
  Check(First=RoadMaterialRegister(900000001,10,3,L,B),'Existing page handle was reassigned');
  L.Widths[0]:=3.3;L.Widths[2]:=3;
  Check(Direct<>RoadMaterialRegister(901000302,10,3,L,B),'Custom boundaries collapsed');
  Model:=TTileModel.Create;Comp:=TGroundCompositeMesh.Create;S:=nil;
  try
    Seg:=Default(TTileRoadSeg);Seg.WayId:=154534765;Seg.Width:=16;Seg.X1:=64;
    Seg.Surface.Asphalt:=ROAD_SURFACE_ASPHALT;Seg.Surface.UVMax:=1;Seg.Surface.UVScale:=4;
    Seg.Surface.ForwardLanes:=5;Seg.Surface.Marked:=1;
    Model.AddRoadSeg(Seg);
    Seg.WayId:=154534768;Seg.X0:=64;Seg.X1:=0;Seg.Z0:=-15;Seg.Z1:=-15;
    Model.AddRoadSeg(Seg);
    { The surface has been joined to a previous way with its own id.
      UV marks a junction where ordinary lane dashes must be suppressed. }
    Seg.WayId:=903000000;Seg.Z0:=0;Seg.Z1:=0;Seg.X0:=-64;
    Model.AddRoadSeg(Seg);
    V:=Default(TMeshVertex);V.Normal:=Vector3(0,1,0);V.OsmId:=Seg.WayId;
    for I:=0 to 2 do begin
      V.Position:=Vector3(5+10*(I mod 2),0,-8+(I div 2));
      V.UV:=Vector2(ROAD_JUNCTION_UV_SHIFT+(I div 2)/16,V.Position.X/4);
      Comp.AppendVertex(V,GROUND_MAT_ROAD_MAJOR)
    end;
    Comp.AppendTriangle(0,2,1);Comp.TrimArrays;
    S:=PrepareRoadSurface(Comp,Model,TVector3.Zero,TVector3.Zero,1,2);
    Check((S<>nil) and (Length(S.Requests)=0),'Direct surface submitted an atlas request');
    Check((S.Coord[3]>0) and not RoadProfileHasPages(Round(S.Coord[3])),'Missing direct layout');
    A:=(5-S.Style[0])*128-32;B:=(5-S.Style[8])*128-32;
    Check((Abs(Abs(A)-0.5)<0.001) and (Abs(A+B)<0.001),'Shared median lost across clipped triangle');
    Check((Round(S.Style[2]) and 1)=0,'Extra dashed lines at junction');
  finally S.Free;Comp.Free;Model.Free end;
  CheckPavedBorders(GROUND_MAT_ROAD_MINOR,False);
end;

begin
  CheckTag('concrete',pmConcrete);
  CheckTag('concrete:plates',pmConcrete);
  CheckTag('concrete:lanes',pmConcrete);
  CheckTag('asphalt',pmAsphalt);
  CheckTag('paving_stones',pmCobblestone);
  CheckTag('cobblestone',pmCobblestone);
  CheckTag('sett',pmCobblestone);
  CheckCachedSurface('sett bridge',ROAD_SURFACE_PAVERS,6,GROUND_MAT_ROAD_SECOND,False,False);
  CheckCachedSurface('opposite span',ROAD_SURFACE_PAVERS,6,GROUND_MAT_ROAD_SECOND,False,False,False,True);
  CheckCachedSurface('Ahun legacy concrete',ROAD_SURFACE_OTHER,12,GROUND_MAT_ROAD_MINOR,True,True);
  CheckCachedSurface('new concrete',ROAD_SURFACE_CONCRETE,12,GROUND_MAT_ROAD_MINOR,True,True);
  CheckCachedSurface('asphalt',ROAD_SURFACE_ASPHALT,12,GROUND_MAT_ROAD_MINOR,True,False);
  CheckCachedSurface('legacy paving',ROAD_SURFACE_OTHER,6,GROUND_MAT_ROAD_MINOR,False,False);
  CheckCachedSurface('legacy wood',ROAD_SURFACE_OTHER,4,GROUND_MAT_ROAD_SERVICE,False,False);
  CheckCachedSurface('concrete footway',ROAD_SURFACE_CONCRETE,10,GROUND_MAT_ROAD_FOOTWAY,True,True);
  CheckCachedSurface('legacy footway',ROAD_SURFACE_OTHER,10,GROUND_MAT_ROAD_FOOTWAY,True,False);
  CheckCachedSurface('legacy cycleway',ROAD_SURFACE_OTHER,8,GROUND_MAT_ROAD_CYCLEWAY,False,False);
  CheckCachedSurface('concrete cycleway',ROAD_SURFACE_CONCRETE,8,GROUND_MAT_ROAD_CYCLEWAY,True,True);
  CheckCachedSurface('edge-only cycling track',ROAD_SURFACE_ASPHALT,8,GROUND_MAT_ROAD_CYCLEWAY,True,False,True);
  CheckCachedSurface('edge-only footway sports track',ROAD_SURFACE_ASPHALT,10,GROUND_MAT_ROAD_FOOTWAY,True,False,True);
  CheckCachedSurface('asphalt junction',ROAD_SURFACE_ASPHALT,10,GROUND_MAT_ROAD_FOOTWAY,True,False,True,True);
  CheckCachedSurface('concrete junction',ROAD_SURFACE_CONCRETE,12,GROUND_MAT_ROAD_MINOR,True,True,True,True);
  CheckMaterialCache;
  CheckPageCandidateSelection;
  CheckUnpavedTags;
  CheckAdjacentLand;
  CheckDirtGrade;
  CheckInsideVerge;
  CheckDirtPathMeeting;
  CheckPathDiagonal;CheckPathCorners;
  CheckJunctionUVIsolation;
  CheckBoundaryCoverage;
  CheckCachedGridCell(True,True,True);
  CheckCachedGridCell(False,True,True);
  CheckCachedGridCell(True,False,True);
  CheckCachedGridCell(True,True,False);
  Writeln('PASS old cell recovery and negative controls');
  CheckCutBank;
  CheckDiagonalCut(False);
  CheckDiagonalCut(True);
  CheckDirtBranch(0,False,False,False);
  CheckDirtBranch(0,False,False,True);
  CheckDirtBranch(0,False,True,False);
  CheckDirtBranch(0,True,False,False);
  CheckDirtBranch(0,False,True,False,True);
  CheckDirtBranch(0,False,False,False,False,0.5);
  CheckDirtBranch(0,False,False,True,False,0.5);
  CheckDirtBranch(4,False,True,False);
  Writeln('PASS dirt apron, reversed branch, sliver, mixed, 0.5 m, single contact and separated decks');
  CheckPavedBorders(GROUND_MAT_ROAD_MINOR,False);
  CheckPavedBorders(GROUND_MAT_ROAD_MINOR,True);
  CheckPavedBorders(GROUND_MAT_ASPHALT,False);
  CheckPavedBorders(GROUND_MAT_GRAVEL,False);
  Writeln('PASS exposed asphalt, hard kerb, bridge, paved area and outer gravel verge');
  CheckCachedSurface('soil',ROAD_SURFACE_DIRT,6,GROUND_MAT_ROAD_DIRT,True,False);
  CheckCachedSurface('gravel',ROAD_SURFACE_GRAVEL,6,GROUND_MAT_ROAD_DIRT,True,False);
  CheckCachedSurface('compacted',ROAD_SURFACE_COMPACTED,6,GROUND_MAT_ROAD_DIRT,True,False);
  CheckCachedSurface('fine gravel',ROAD_SURFACE_FINE_GRAVEL,6,GROUND_MAT_ROAD_DIRT,True,False);
  CheckCachedSurface('sand',ROAD_SURFACE_SAND,6,GROUND_MAT_ROAD_SAND,True,False);
  CheckCachedSurface('legacy dirt',ROAD_SURFACE_OTHER,6,GROUND_MAT_ROAD_DIRT,True,False);
  CheckCachedSurface('explicit dirt footpath',ROAD_SURFACE_DIRT,10,GROUND_MAT_ROAD_FOOTWAY,True,False);
  CheckLongRide;
  Writeln('All road surface tests passed');
end.

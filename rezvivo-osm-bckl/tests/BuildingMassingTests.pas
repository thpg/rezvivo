program BuildingMassingTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, fpjson, jsonparser, CastleVectors, Osm3dGeoMath,
  Osm3dGeomMesh, Osm3dOsmData, Osm3dGeomBuildings, Osm3dBuildingMassing, Osm3dBuildingObstacleIndex;
var Checks:Integer;
procedure Check(B:Boolean; const S:string);
begin Inc(Checks);if not B then raise Exception.Create(S) end;
function Hit(M:TMesh; X,Y:Single):Boolean;
var I:Integer; A,B,C,E1,E2,H,Q,S,O,D:TVector3; Det,U,V,T:Single;
begin
  Result:=False;O:=Vector3(X,Y,-5);D:=Vector3(0,0,1);
  for I:=0 to M.TriangleCount-1 do begin
    A:=M.Vertices[M.Indices[I*3]].Position;B:=M.Vertices[M.Indices[I*3+1]].Position;C:=M.Vertices[M.Indices[I*3+2]].Position;
    E1:=B-A;E2:=C-A;H:=TVector3.CrossProduct(D,E2);Det:=TVector3.DotProduct(E1,H);
    if Abs(Det)<1e-8 then Continue;
    S:=O-A;U:=TVector3.DotProduct(S,H)/Det;if (U<0) or (U>1) then Continue;
    Q:=TVector3.CrossProduct(S,E1);V:=TVector3.DotProduct(D,Q)/Det;if (V<0) or (U+V>1) then Continue;
    T:=TVector3.DotProduct(E2,Q)/Det;if (T>=0) and (T<25) then Exit(True);
  end;
end;
procedure Run;
var J,K:TJSONData;P:TColonnade;Proj:TLocalProjection;Ring:array of TVector3;
    M:TMesh;C:TBuildingShadowCasters;O:TBuildingObstacleArray;
    I,N:Integer;A,B,D:TVector3;Text:string;Step:Single;Rejected:Boolean;
begin
  J:=GetJSON('{"version":1,"type":"colonnade","front_start":[37,55],"front_end":[36.999,55],'+
    '"columns":6,"rows":2,"pier_width_m":7.7,"column_radius_m":0.85,"opening_height_m":15.4,"tower_height_m":1.8}');
  try
    Text:=CanonicalBuildingMassing(J);K:=GetJSON(Text);
    try Check(CanonicalBuildingMassing(K)=Text,'canonical round trip') finally K.Free end;
    TJSONObject(J).Floats['columns']:=6.5;Rejected:=False;
    try P:=ParseBuildingMassing(J) except on E:EConvertError do Rejected:=True end;
    Check(Rejected,'fractional columns rejected');TJSONObject(J).Integers['columns']:=6;
    P:=ParseBuildingMassing(J);
  finally J.Free end;
  Proj:=TLocalProjection.Create(P.FrontA,55);M:=TMesh.Create('colonnade');
  try
    P.FrontB:=Proj.Unproject(64,0);
    SetLength(Ring,4);
    Ring[0]:=Vector3(0,0,0);Ring[1]:=Vector3(64,0,0);Ring[2]:=Vector3(64,0,15);Ring[3]:=Vector3(0,0,15);
    M.CurrentOsmId:=123;
    Check(EmitColonnade(P,Ring,Proj,0,-0.1,21.6,M,C),'module fits rectangular envelope');
    Check(M.TriangleCount<1500,'bounded landmark triangle budget');Check(Length(C)=15,'two piers, twelve columns, one beam');
    O:=CastersToObstacles(C);Check(Length(O)=14,'upper beam preserves ground and open passage');
    Step:=(64-2*P.PierWidth)/7;
    for I:=0 to 6 do Check(not Hit(M,P.PierWidth+Step*(I+0.5),5),'all seven spans are truly open');
    for I:=1 to 6 do Check(Hit(M,P.PierWidth+Step*I,5),'all six columns are solid');
    Check(Hit(M,3,5) and Hit(M,61,5),'end piers are solid');Check(Hit(M,32,18),'beam has an underside');
    for I:=0 to M.VertexCount-1 do begin
      Check(M.Vertices[I].OsmId=123,'OSM picking identity preserved');
      Check(Abs(M.Vertices[I].Normal.Length-1)<0.0001,'unit normals');
      Check(M.Vertices[I].UV.Y=0,'no spurious windows on columns');
    end;
    for I:=0 to M.TriangleCount-1 do begin
      N:=M.Indices[I*3];A:=M.Vertices[N].Position;B:=M.Vertices[M.Indices[I*3+1]].Position;D:=M.Vertices[M.Indices[I*3+2]].Position;
      Check(TVector3.DotProduct(TVector3.CrossProduct(B-A,D-A),M.Vertices[N].Normal)>1e-6,'nondegenerate outward winding');
    end;
    N:=M.TriangleCount;Check(not EmitColonnade(P,Ring,Proj,0,0,10,M,C),'insufficient headroom keeps original envelope');
    Check(M.TriangleCount=N,'rejection never appends partial geometry');
    Ring[2]:=Vector3(40,0,7);
    Check(not EmitColonnade(P,Ring,Proj,0,0,21.6,M,C),'irregular footprint keeps original geometry');
    Check(M.TriangleCount=N,'invalid footprint never partially replaces building');
    SetLength(Ring,8);
    Ring[2]:=Vector3(64,0,15);Ring[3]:=Vector3(53,0,15);Ring[4]:=Vector3(53,0,13.94);
    Ring[5]:=Vector3(11,0,13.94);Ring[6]:=Vector3(11,0,15);Ring[7]:=Vector3(0,0,15);
    Check(EmitColonnade(P,Ring,Proj,0,-0.1,21.6,M,C),'shallow OSM recess between piers is supported');
    SetLength(Ring,12);
    Ring[0]:=Vector3(0,0,0);Ring[1]:=Vector3(11,0,0);Ring[2]:=Vector3(11,0,0.96);
    Ring[3]:=Vector3(53,0,0.96);Ring[4]:=Vector3(53,0,0);Ring[5]:=Vector3(64,0,0);
    Ring[6]:=Vector3(64,0,15);Ring[7]:=Vector3(53,0,15);Ring[8]:=Vector3(53,0,13.94);
    Ring[9]:=Vector3(11,0,13.94);Ring[10]:=Vector3(11,0,15);Ring[11]:=Vector3(0,0,15);
    Check(EmitColonnade(P,Ring,Proj,0,-0.1,21.6,M,C),'two shallow recesses do not turn a colonnade into a solid box');
  finally M.Free;Proj.Free end;
end;
procedure Storeys;
var T:TOSMTags; Height,Roof:Single;
begin
  T:=TOSMTags.Create;
  try
    T.Add('building:levels','1');T.Add('roof:shape','hipped');
    Roof:=TBuildingBuilder.ParseRoofHeight(T);
    Height:=TBuildingBuilder.TaggedHeight(T);
    Check(Height=0,'storeys interpreted as full height including roof');
    Height:=ParseLevels(T)*WALL_LEVEL_HEIGHT_M+Roof;
    Check(Height-Roof>=3,'missing window height on one-storey facade');
    T.Add('est_height','8.5');
    Check(Abs(TBuildingBuilder.TaggedHeight(T)-8.5)<0.001,'explicit estimate lost');
    T.Add('height','9.5 m');
    Check(Abs(TBuildingBuilder.TaggedHeight(T)-9.5)<0.001,'metric total must take priority')
  finally T.Free end
end;
begin Storeys;Run;Writeln('PASS ',Checks) end.

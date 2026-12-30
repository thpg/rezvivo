program TileNormalStreamTests;
{$mode objfpc}{$H+}
{ CPU only. Compare the exact interleaved object-space normals that would be
  bound at draw time, including the fallback used with unpatched CGE. }
uses SysUtils,CastleVectors,CastleSceneCore,CastleShapes,CastleInternalArraysGenerator,
  CastleInternalGeometryArrays,X3DNodes,Osm3dGeomMesh,Osm3dSceneAssembler,
  Osm3dGroundComposite,Osm3dStaticGeometry;

var Checks:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin
  Inc(Checks);if not Value then raise Exception.Create(Msg);
end;

function Mesh:TGroundCompositeMesh;
var V:TMeshVertex;I:Integer;
begin
  Result:=TGroundCompositeMesh.Create('normals',0.999);
  Result.ReserveForSlice(4,2);
  for I:=0 to 3 do begin
    V:=Default(TMeshVertex);
    V.Position:=Vector3((I mod 2)*10,I*0.2,(I div 2)*10);
    V.Normal:=Vector3(0.13*I,1,0.12-0.09*I).Normalize;
    V.UV:=Vector2(I,0.5);V.OsmId:=17;
    Result.AppendVertex(V,I+1);
  end;
  Result.AppendTriangle(0,2,1);Result.AppendTriangle(1,2,3);
end;

function ArraysFor(G:TIndexedFaceSetNode):TGeometryArrays;
var Root:TX3DRootNode;Sh:TShapeNode;Sc:TCastleSceneCore;Gen:TArraysGenerator;
begin
  Sc:=TCastleSceneCore.Create(nil);
  try
    Root:=TX3DRootNode.Create;Sh:=TShapeNode.Create;Sh.Geometry:=G;Root.AddChildren(Sh);
    Sc.Load(Root,True);
    Gen:=GetArraysGenerator(G).Create(Sc.Shapes.TraverseList(False,False)[0]);
    try
      Gen.TexCoordsNeeded:=Ord(G.TexCoord<>nil);
      Result:=Gen.GenerateArrays;
    finally Gen.Free end;
  finally Sc.Free end;
end;

procedure CheckMesh(const Name:string;Tiled,UV:Boolean);
var C:TGroundCompositeMesh;A,B:TGeometryArrays;I:Integer;
  function Build(Compact:Boolean):TGeometryArrays;
  var Prepared:TPreparedGroundGeometry;G:TIndexedFaceSetNode;
  begin
    if Tiled then begin
      Prepared:=TPreparedGroundGeometry.Create(C,True,UV,nil,Compact);
      try
        Check((Prepared.NormalValues=nil)=(Compact and StaticNormalAliasAvailable),'CPU stream allocation');
        G:=Prepared.ConsumeGeometry(UV);
      finally Prepared.Free end;
    end else G:=BuildCompositeIFS(C,'bldUV',Name,True,UV,Compact);
    Check(G.Normal<>nil,'retained topology and per-vertex normals');
    Result:=ArraysFor(G);
  end;
begin
  A:=nil;B:=nil;C:=Mesh;
  try
    A:=Build(False);B:=Build(True);
    Check((A.Count=4) and (A.Count=B.Count),'vertex count');
    Check((A.IndexesCount=6) and (A.IndexesCount=B.IndexesCount),'index count');
    Check(A.CoordinateSize=B.CoordinateSize,'coordinate stride changed');
    Check(CompareMem(A.CoordinateArray,B.CoordinateArray,A.Count*A.CoordinateSize),'positions/normals changed');
    if StaticNormalAliasAvailable then begin
      {$if declared(CastleNormalAttributeKey)}
      Check((A.NormalAttributeAlias='') and (B.NormalAttributeAlias=Name),'shader alias missing');
      {$endif}
      Check(A.AttributeSize=B.AttributeSize+SizeOf(TVector3),'normal stream still duplicated');
    end else Check(A.AttributeSize=B.AttributeSize,'fallback requires full attributes');
    for I:=0 to A.Count-1 do begin
      Check(CompareMem(A.GLSLAttributeVector3(Name,I),B.Normal(I),SizeOf(TVector3)),'normal input changed');
      Check(CompareMem(Pointer(PtrUInt(A.AttributeArray)+PtrUInt(I)*A.AttributeSize),
        Pointer(PtrUInt(B.AttributeArray)+PtrUInt(I)*B.AttributeSize),B.AttributeSize),'material or UV changed');
    end;
  finally A.Free;B.Free;C.Free end;
end;

begin
  CheckMesh('groundNormal',True,False);CheckMesh('groundNormal',True,True);
  CheckMesh('bldNormal',False,True);CheckMesh('bldNormal',False,False);
  CheckMesh('fncNormal',False,False);CheckMesh('pltNormal',False,False);
  WriteLn('PASS TileNormalStreamTests checks=',Checks,' alias=',Ord(StaticNormalAliasAvailable));
end.

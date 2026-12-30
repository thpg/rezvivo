program TileAttributeRunTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, CastleSceneCore, CastleShapes, CastleInternalArraysGenerator,
  CastleInternalGeometryArrays, X3DNodes, Osm3dStaticGeometry, Osm3dAttributeRuns;
const Vertices=32766;
var Checks: Integer;
procedure Check(OK:Boolean; const S:String);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(S);
end;

function Data(Width:Integer): TStaticFloatArray;
var I,J: Integer;
begin
  Result:=nil;
  SetLength(Result,Width*Vertices);
  for I:=0 to Vertices-1 do
    for J:=0 to Width-1 do begin
      if (I mod 237 <= 6) or (I=Vertices-1) then Result[I*Width+J]:=J-I*0.1234
      else if I mod 237 < 100 then Result[I*Width+J]:=123.25+J;
      if I mod 237=78 then PLongWord(@Result[I*Width+J])^:=$80000000;
    end;
end;

procedure RoundTrip(Width: Integer);
var Runs,Unused: TAttributeRuns;
  Raw,Source,Interleaved: TStaticFloatArray;
  I,Stride:Integer;
begin
  Raw:=Data(Width);Source:=Copy(Raw);
  Check(not Unused.Pack(Interleaved,Width),'empty source');
  Check(Runs.Pack(Source,Width),'pack');
  Check(Source=nil,'ownership');
  Check(Runs.Count=Vertices,'count');
  Check(Runs.Bytes<Length(Raw),'ratio');
  Stride:=Width+5;
  SetLength(Interleaved,Vertices*Stride);
  FillChar(Interleaved[0],Length(Interleaved)*4,$2a);
  Runs.WriteTo(@Interleaved[1],Stride*4);
  for I:=0 to Vertices-1 do begin
    Check(CompareMem(@Raw[I*Width],@Interleaved[I*Stride+1],Width*4),'raw bytes');
    Check(PLongWord(@Interleaved[I*Stride])^=$2a2a2a2a,'preceding attribute');
    Check(PLongWord(@Interleaved[I*Stride+1+Width])^=$2a2a2a2a,'following attribute');
  end;
  Source:=Copy(Raw);
  for I:=0 to High(Source) do Source[I]:=I/7;
  Check(not Unused.Pack(Source,Width),'incompressible source');
  Check(Length(Source)=Length(Raw),'retained source');
  Source:=nil;
  SetLength(Source,Width*Vertices);
  Check(Unused.Pack(Source,Width),'uniform source');
  Check(Unused.Bytes=(1+Width)*4,'single run');
end;

function Build(PackedSource,Indexed,Clone:Boolean):TGeometryArrays;
var Root:TX3DRootNode;Sh:TShapeNode;Sc:TCastleSceneCore;Gen:TArraysGenerator;
  G:TIndexedFaceSetNode;C:TCoordinateNode;N:TNormalNode;
  CopyRoot:TX3DRootNode;
  Pos,Norm:TStaticVec3Array;Indices:TStaticIndexArray;I: Integer;
  procedure Attr(const Name:String; W:Integer);
  var F:TStaticFloatAttribute;Raw:TStaticFloatArray;Runs:TAttributeRuns;
  begin
    Raw:=Data(W);
    F:=TStaticFloatAttribute.Create;
    F.NameField:=Name;F.NumComponents:=W;
    if PackedSource and UseAttributeRuns then Check(Runs.Pack(Raw,W),'prepare');
    F.Attach(Runs,Raw,True);
    G.FdAttrib.Add(F);
  end;
begin
  Sc:=TCastleSceneCore.Create(nil);
  try
    Root:=TX3DRootNode.Create;Sh:=TShapeNode.Create;
    G:=TIndexedFaceSetNode.Create;Sh.Geometry:=G;Root.AddChildren(Sh);
    C:=TCoordinateNode.Create;G.Coord:=C;
    SetLength(Pos,Vertices);SetLength(Norm,Vertices);
    SetLength(Indices,Vertices div 3*4);
    for I:=0 to Vertices-1 do begin
      Pos[I]:=Vector3(I div 3*1.25+Ord(I mod 3=1),0,Ord(I mod 3=2));
      Norm[I]:=Vector3(0,1,0);
      Indices[I div 3*4+I mod 3]:=I div 3*3+(I+2)mod 3;
      Indices[I div 3*4+3]:=-1;
    end;
    ConsumeStaticField(C.FdPoint,Pos);ConsumeStaticField(G.FdCoordIndex,Indices);
    if Indexed then begin
      N:=TNormalNode.Create;G.Normal:=N;
      ConsumeStaticField(N.FdVector,Norm);G.NormalPerVertex:=True;
    end else G.CreaseAngle:=0;
    Attr('waterScale',1); Attr('roadCoord',4); Attr('roadStyle',4);
    if Clone then begin
      CopyRoot:=Root.DeepCopy as TX3DRootNode;
      Root.Free; Root:=CopyRoot;
      G:=TShapeNode(Root.FdChildren[0]).Geometry as TIndexedFaceSetNode;
    end;
    Sc.Load(Root,True);
    Gen:=GetArraysGenerator(G).Create(Sc.Shapes.TraverseList(False,False)[0]);
    try Result:=Gen.GenerateArrays finally Gen.Free end;
  finally Sc.Free end;
end;

procedure StreamTest(Indexed,Clone:Boolean);
var A,B:TGeometryArrays;
begin
  A:=Build(False,Indexed,False); B:=nil;
  try
    B:=Build(True,Indexed,Clone);
    Check(A.CoordinatePreserveGeometryOrder=Indexed,'expected vertex layout');
    Check((A.Count=Vertices) and (A.Count=B.Count),'vertex count');
    Check(A.IndexesCount=B.IndexesCount,'index count');
    Check((A.CoordinateSize=B.CoordinateSize) and (A.AttributeSize=B.AttributeSize),'layout');
    Check(A.AttributeSize=36,'three inputs');
    Check(CompareMem(A.CoordinateArray,B.CoordinateArray,A.CoordinateSize*A.Count),'position and normal');
    Check(CompareMem(A.AttributeArray,B.AttributeArray,A.AttributeSize*A.Count),'shader attributes');
  finally B.Free; A.Free end;
end;
begin
  RoundTrip(1); RoundTrip(4);
  StreamTest(True,False); StreamTest(False,False);
  StreamTest(True,True); StreamTest(False,True);
  WriteLn('PASS TileAttributeRunTests checks=',Checks,' packed=',Ord(UseAttributeRuns));
end.

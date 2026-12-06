unit CharacterProfileGeometry;
{$mode objfpc}{$H+}
{ Immutable fitted vertex parameters. Topology, UVs, weights, materials and
  programs stay on the shared asset. A profile is captured once after fitting;
  animation packets retain it without copying or updating vertex arrays. }
interface
uses Classes,SysUtils,X3DNodes,CastleVectors,CastleRenderInstanceGeometry;
type
  ICharacterProfileVertex=interface
    ['{5E470982-A001-49C1-A44D-5F8CB81D5D68}']
    function Data:TCastleRenderVertexData;
  end;
  ICharacterProfileGeometry=interface
    ['{2281C5F0-3CE5-49B2-A167-7116468BFCC4}']
    function Resolve(Source:TObject):TObject;
    function Retain(Source:TObject):ICharacterProfileVertex;
    function ByteSize:QWord;
  end;
function CaptureCharacterProfile(Root:TX3DNode;const Base:ICharacterProfileGeometry=nil):ICharacterProfileGeometry;
implementation
type
  TCharacterProfileVertex=class(TInterfacedObject,ICharacterProfileVertex)
    Value:TCastleRenderVertexData;
    function Data:TCastleRenderVertexData;
    destructor Destroy;override;
  end;
  TCharacterProfileGeometry=class(TInterfacedObject,ICharacterProfileGeometry)
  private
    type TEntry=record Source:TObject;Keep:ICharacterProfileVertex end;
    var FEntries:array of TEntry;FBytes:QWord;FBase:ICharacterProfileGeometry;
    procedure Capture(Node:TX3DNode);
  public
    destructor Destroy;override;
    function Resolve(Source:TObject):TObject;
    function Retain(Source:TObject):ICharacterProfileVertex;
    function ByteSize:QWord;
  end;
function TCharacterProfileVertex.Data:TCastleRenderVertexData;
begin Result:=Value end;
destructor TCharacterProfileVertex.Destroy;
begin Value.Free;inherited end;
function SameData(A,B:TCastleRenderVertexData):Boolean;
  function SameBytes(P,Q:Pointer;N:SizeUInt):Boolean;
  begin Result:=(N=0)or CompareMem(P,Q,N) end;
var I:Integer;
begin
  Result:=False;
  if(Length(A.Positions)<>Length(B.Positions))or(Length(A.Normals)<>Length(B.Normals))or
    (Length(A.Tangents)<>Length(B.Tangents))or(Length(A.Attributes)<>Length(B.Attributes))then Exit;
  if not SameBytes(Pointer(A.Positions),Pointer(B.Positions),Length(A.Positions)*SizeOf(TVector3))or
     not SameBytes(Pointer(A.Normals),Pointer(B.Normals),Length(A.Normals)*SizeOf(TVector3))or
     not SameBytes(Pointer(A.Tangents),Pointer(B.Tangents),Length(A.Tangents)*SizeOf(TVector4))then Exit;
  for I:=0 to High(A.Attributes)do begin
    if(A.Attributes[I].Name<>B.Attributes[I].Name)or(A.Attributes[I].Components<>B.Attributes[I].Components)or
      (Length(A.Attributes[I].Values)<>Length(B.Attributes[I].Values))then Exit;
    if not SameBytes(Pointer(A.Attributes[I].Values),Pointer(B.Attributes[I].Values),
      Length(A.Attributes[I].Values)*SizeOf(Single))then Exit;
  end;
  Result:=True;
end;
procedure TCharacterProfileGeometry.Capture(Node:TX3DNode);
var G:TAbstractComposedGeometryNode;D:TCastleRenderVertexData;
  C:TCoordinateNode;N:TNormalNode;A:TFloatVertexAttributeNode;
  I,J,K,Count,Index:Integer;Keep:ICharacterProfileVertex;Value:TCharacterProfileVertex;
begin
  if not(Node is TAbstractComposedGeometryNode)then Exit;
  G:=TAbstractComposedGeometryNode(Node);
  if not(G.Coord is TCoordinateNode)or not(G.Normal is TNormalNode)then Exit;
  C:=TCoordinateNode(G.Coord);N:=TNormalNode(G.Normal);Count:=C.FdPoint.Count;
  if Count=0 then Exit;
  if not G.NormalPerVertex or(N.FdVector.Count<>Count)then
    raise EArgumentException.Create('Shared character profiles require per-vertex normals');
  Index:=0;
  while(Index<Length(FEntries))and(PtrUInt(FEntries[Index].Source)<PtrUInt(G))do Inc(Index);
  if(Index<Length(FEntries))and(FEntries[Index].Source=G)then Exit;
  D:=TCastleRenderVertexData.Create;
  try
    SetLength(D.Positions,Count);SetLength(D.Normals,Count);
    if G.Tangent<>nil then begin
      if G.Tangent.FdVector.Count<>Count then raise EArgumentException.Create('Incomplete profile tangents');
      SetLength(D.Tangents,Count);
    end;
    for I:=0 to Count-1 do begin
      if G.InternalOriginalCoords<>nil then D.Positions[I]:=G.InternalOriginalCoords[I]
      else D.Positions[I]:=C.FdPoint.Items[I];
      if G.InternalOriginalNormals<>nil then D.Normals[I]:=G.InternalOriginalNormals[I]
      else D.Normals[I]:=N.FdVector.Items[I];
      if G.Tangent<>nil then begin
        if G.InternalOriginalTangents<>nil then D.Tangents[I]:=G.InternalOriginalTangents[I]
        else D.Tangents[I]:=G.Tangent.FdVector.Items[I];
      end;
    end;
    for I:=0 to G.FdAttrib.Count-1 do begin
      if not(G.FdAttrib[I]is TFloatVertexAttributeNode)then
        raise EArgumentException.Create('Unsupported fitted vertex attribute');
      A:=TFloatVertexAttributeNode(G.FdAttrib[I]);J:=Length(D.Attributes);
      SetLength(D.Attributes,J+1);D.Attributes[J].Name:=A.NameField;
      D.Attributes[J].Components:=A.NumComponents;
      SetLength(D.Attributes[J].Values,A.FdValue.Count);
      for K:=0 to A.FdValue.Count-1 do D.Attributes[J].Values[K]:=A.FdValue.Items[K];
    end;
    D.Seal;
    Keep:=nil;if FBase<>nil then Keep:=FBase.Retain(G);
    if(Keep<>nil)and SameData(D,Keep.Data)then FreeAndNil(D)
    else begin
      Inc(FBytes,QWord(Count)*(2*SizeOf(TVector3)+D.AttributeStride)+QWord(Length(D.Tangents))*SizeOf(TVector4));
      Value:=TCharacterProfileVertex.Create;Value.Value:=D;D:=nil;Keep:=Value;
    end;
    SetLength(FEntries,Length(FEntries)+1);
    for I:=High(FEntries)downto Index+1 do FEntries[I]:=FEntries[I-1];
    FEntries[Index].Source:=G;FEntries[Index].Keep:=Keep;
  finally D.Free end;
end;
destructor TCharacterProfileGeometry.Destroy;
begin FEntries:=nil;FBase:=nil;inherited end;
function TCharacterProfileGeometry.Retain(Source:TObject):ICharacterProfileVertex;
var L,H,M:Integer;
begin
  L:=0;H:=High(FEntries);
  while L<=H do begin
    M:=L+(H-L)div 2;
    if FEntries[M].Source=Source then Exit(FEntries[M].Keep);
    if PtrUInt(FEntries[M].Source)<PtrUInt(Source)then L:=M+1 else H:=M-1;
  end;
  Result:=nil;
end;
function TCharacterProfileGeometry.Resolve(Source:TObject):TObject;
var Keep:ICharacterProfileVertex;
begin
  Keep:=Retain(Source);if Keep=nil then Result:=Source else Result:=Keep.Data;
end;
function TCharacterProfileGeometry.ByteSize:QWord;
begin Result:=FBytes end;
function CaptureCharacterProfile(Root:TX3DNode;const Base:ICharacterProfileGeometry):ICharacterProfileGeometry;
var P:TCharacterProfileGeometry;
begin
  P:=TCharacterProfileGeometry.Create;Result:=P;P.FBase:=Base;
  if Root<>nil then Root.EnumerateNodes(TAbstractComposedGeometryNode,@P.Capture,False);
  P.FBase:=nil;
end;
end.

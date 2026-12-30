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
 { Profiles are immutable once published. A change to the fit often affects
   only positions and normals. Share equal streams by reference, including
   attributes that stay constant across many otherwise different fits. }
function ShareStreams(D,Base:TCastleRenderVertexData;out OwnBytes:QWord):Boolean;
  function Equal(A,B:Pointer;N,M:SizeInt;Stride:SizeUInt):Boolean;inline;
  begin
    Result:=(N=M) and ((N=0) or CompareMem(A,B,SizeUInt(N)*Stride));
  end;
var I:Integer;
begin
  Result:=Base<>nil;OwnBytes:=0;
  if (Base<>nil) and Equal(Pointer(D.Positions),Pointer(Base.Positions),
    Length(D.Positions),Length(Base.Positions),SizeOf(TVector3)) then
    D.Positions:=Base.Positions
  else begin Inc(OwnBytes,QWord(Length(D.Positions))*SizeOf(TVector3));Result:=False end;
  if (Base<>nil) and Equal(Pointer(D.Normals),Pointer(Base.Normals),
    Length(D.Normals),Length(Base.Normals),SizeOf(TVector3)) then
    D.Normals:=Base.Normals
  else begin Inc(OwnBytes,QWord(Length(D.Normals))*SizeOf(TVector3));Result:=False end;
  if (Base<>nil) and Equal(Pointer(D.Tangents),Pointer(Base.Tangents),
    Length(D.Tangents),Length(Base.Tangents),SizeOf(TVector4)) then
    D.Tangents:=Base.Tangents
  else begin Inc(OwnBytes,QWord(Length(D.Tangents))*SizeOf(TVector4));Result:=False end;
  if (Base<>nil) and (Length(D.Attributes)<>Length(Base.Attributes)) then Result:=False;
  for I:=0 to High(D.Attributes) do
    if (Base<>nil) and (I<Length(Base.Attributes)) and
       (D.Attributes[I].Name=Base.Attributes[I].Name) and
       (D.Attributes[I].Components=Base.Attributes[I].Components) and
       Equal(Pointer(D.Attributes[I].Values),Pointer(Base.Attributes[I].Values),
         Length(D.Attributes[I].Values),Length(Base.Attributes[I].Values),SizeOf(Single)) then
      D.Attributes[I].Values:=Base.Attributes[I].Values
    else begin
      Inc(OwnBytes,QWord(Length(D.Attributes[I].Values))*SizeOf(Single));
      Result:=False
    end;
end;
procedure TCharacterProfileGeometry.Capture(Node:TX3DNode);
var G:TAbstractComposedGeometryNode;D,Base:TCastleRenderVertexData;OwnBytes:QWord;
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
    Keep:=nil;if FBase<>nil then Keep:=FBase.Retain(G);
    Base:=nil;if Keep<>nil then Base:=Keep.Data;
    if ShareStreams(D,Base,OwnBytes) then FreeAndNil(D)
    else begin
      D.Seal;Inc(FBytes,OwnBytes);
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

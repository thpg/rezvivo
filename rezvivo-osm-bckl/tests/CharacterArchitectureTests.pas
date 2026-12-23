program CharacterArchitectureTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Math, fpjson, ZStream, CastleVectors, TripoRig,
  CharacterSurfaceSearch, CharacterAssetLibrary, RiderCorrectiveData;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S) end;
procedure TestClone;
var A,B,C:TTripoRig;
begin
 A:=TTripoRig.Create;
 try
 A.VertexCount:=1; A.JointCount:=1; A.HasTexCoords:=True;
 A.ClothingRadiusX:=2; A.ClothingRadiusZ:=3; A.FOrderValid:=True;
 SetLength(A.Positions,1); A.Positions[0].X:=7;
 SetLength(A.Normals,1); A.Normals[0].Y:=7;
 SetLength(A.TexCoords,1); A.TexCoords[0].X:=7;
 SetLength(A.Joints,1); A.Joints[0][0]:=7;
 SetLength(A.Weights,1); A.Weights[0][0]:=7;
 SetLength(A.Indices,1); A.Indices[0]:=7;
 SetLength(A.JointName,1); A.JointName[0]:='original';
 SetLength(A.JointNode,1); A.JointNode[0]:=7;
 SetLength(A.JointParent,1); A.JointParent[0]:=7;
 SetLength(A.InvBind,1); A.InvBind[0][0]:=7;
 SetLength(A.NativeInvBind,1); A.NativeInvBind[0][1]:=7;
 SetLength(A.BindWorld,1); A.BindWorld[0][2]:=7;
 SetLength(A.BindLocal,1); A.BindLocal[0][3]:=7;
 SetLength(A.Delta,1); A.Delta[0][4]:=7;
 SetLength(A.WorldPose,1); A.WorldPose[0][5]:=7;
 SetLength(A.SkinMatrix,1); A.SkinMatrix[0][6]:=7;
 SetLength(A.BendCache,1); A.BendCache[0].Z:=7;
 SetLength(A.FOrder,1); A.FOrder[0]:=7;
 SetLength(A.FOrderPos,1); A.FOrderPos[0]:=7;
 SetLength(A.FNameKeys,1); A.FNameKeys[0]:='original';
 SetLength(A.FNameVals,1); A.FNameVals[0]:=7;
 B:=A.Clone; C:=A.Clone;
 try
 Check(B.VertexCount=1,'counts'); Check(B.HasTexCoords and B.FOrderValid,'flags');
 Check((B.ClothingRadiusX=2)and(B.ClothingRadiusZ=3),'envelope');
 Check(B.Positions[0].X=A.Positions[0].X,'Positions copied'); B.Positions[0].X:=19;
 Check((A.Positions[0].X=7)and(C.Positions[0].X=7),'Positions independent');
 Check(B.Normals[0].Y=A.Normals[0].Y,'Normals copied'); B.Normals[0].Y:=19;
 Check((A.Normals[0].Y=7)and(C.Normals[0].Y=7),'Normals independent');
 Check(B.TexCoords[0].X=A.TexCoords[0].X,'TexCoords copied'); B.TexCoords[0].X:=19;
 Check((A.TexCoords[0].X=7)and(C.TexCoords[0].X=7),'TexCoords independent');
 Check(B.Joints[0][0]=A.Joints[0][0],'Joints copied'); B.Joints[0][0]:=19;
 Check((A.Joints[0][0]=7)and(C.Joints[0][0]=7),'Joints independent');
 Check(B.Weights[0][0]=A.Weights[0][0],'Weights copied'); B.Weights[0][0]:=19;
 Check((A.Weights[0][0]=7)and(C.Weights[0][0]=7),'Weights independent');
 Check(B.Indices[0]=A.Indices[0],'Indices copied'); B.Indices[0]:=19;
 Check((A.Indices[0]=7)and(C.Indices[0]=7),'Indices independent');
 Check(B.JointName[0]=A.JointName[0],'JointName copied'); B.JointName[0]:='changed';
 Check((A.JointName[0]='original')and(C.JointName[0]='original'),'JointName independent');
 Check(B.JointNode[0]=A.JointNode[0],'JointNode copied'); B.JointNode[0]:=19;
 Check((A.JointNode[0]=7)and(C.JointNode[0]=7),'JointNode independent');
 Check(B.JointParent[0]=A.JointParent[0],'JointParent copied'); B.JointParent[0]:=19;
 Check((A.JointParent[0]=7)and(C.JointParent[0]=7),'JointParent independent');
 Check(B.InvBind[0][0]=A.InvBind[0][0],'InvBind copied'); B.InvBind[0][0]:=19;
 Check((A.InvBind[0][0]=7)and(C.InvBind[0][0]=7),'InvBind independent');
 Check(B.NativeInvBind[0][1]=A.NativeInvBind[0][1],'NativeInvBind copied'); B.NativeInvBind[0][1]:=19;
 Check((A.NativeInvBind[0][1]=7)and(C.NativeInvBind[0][1]=7),'NativeInvBind independent');
 Check(B.BindWorld[0][2]=A.BindWorld[0][2],'BindWorld copied'); B.BindWorld[0][2]:=19;
 Check((A.BindWorld[0][2]=7)and(C.BindWorld[0][2]=7),'BindWorld independent');
 Check(B.BindLocal[0][3]=A.BindLocal[0][3],'BindLocal copied'); B.BindLocal[0][3]:=19;
 Check((A.BindLocal[0][3]=7)and(C.BindLocal[0][3]=7),'BindLocal independent');
 Check(B.Delta[0][4]=A.Delta[0][4],'Delta copied'); B.Delta[0][4]:=19;
 Check((A.Delta[0][4]=7)and(C.Delta[0][4]=7),'Delta independent');
 Check(B.WorldPose[0][5]=A.WorldPose[0][5],'WorldPose copied'); B.WorldPose[0][5]:=19;
 Check((A.WorldPose[0][5]=7)and(C.WorldPose[0][5]=7),'WorldPose independent');
 Check(B.SkinMatrix[0][6]=A.SkinMatrix[0][6],'SkinMatrix copied'); B.SkinMatrix[0][6]:=19;
 Check((A.SkinMatrix[0][6]=7)and(C.SkinMatrix[0][6]=7),'SkinMatrix independent');
 Check(B.BendCache[0].Z=A.BendCache[0].Z,'BendCache copied'); B.BendCache[0].Z:=19;
 Check((A.BendCache[0].Z=7)and(C.BendCache[0].Z=7),'BendCache independent');
 Check(B.FOrder[0]=A.FOrder[0],'FOrder copied'); B.FOrder[0]:=19;
 Check((A.FOrder[0]=7)and(C.FOrder[0]=7),'FOrder independent');
 Check(B.FOrderPos[0]=A.FOrderPos[0],'FOrderPos copied'); B.FOrderPos[0]:=19;
 Check((A.FOrderPos[0]=7)and(C.FOrderPos[0]=7),'FOrderPos independent');
 Check(B.FNameKeys[0]=A.FNameKeys[0],'FNameKeys copied'); B.FNameKeys[0]:='changed';
 Check((A.FNameKeys[0]='original')and(C.FNameKeys[0]='original'),'FNameKeys independent');
 Check(B.FNameVals[0]=A.FNameVals[0],'FNameVals copied'); B.FNameVals[0]:=19;
 Check((A.FNameVals[0]=7)and(C.FNameVals[0]=7),'FNameVals independent');
 finally B.Free; C.Free end;
 finally A.Free end;
end;
function Exhaustive(const Points:TCharacterSurfacePoints;const P:TVector3):TCharacterNearest3;
var I,J,K:Integer;D:TVector3;Q:Single;
begin
 for K:=0 to 2 do begin Result.Index[K]:=-1;Result.Distance[K]:=1e20 end;
 for I:=0 to High(Points)do begin
 D:=Points[I]-P;Q:=D.X*D.X+D.Y*D.Y+D.Z*D.Z;
 for K:=0 to 2 do if Q<Result.Distance[K]then begin
 for J:=2 downto K+1 do begin Result.Distance[J]:=Result.Distance[J-1];Result.Index[J]:=Result.Index[J-1] end;
 Result.Distance[K]:=Q;Result.Index[K]:=I;Break end end;
end;
procedure TestSearch;
var P:TCharacterSurfacePoints;S:TCharacterSurfaceSearch;A,B:TCharacterNearest3;
 N,I,J,K:Integer;Q:TVector3;
begin
 RandSeed:=7919;
 for N:=0 to 130 do begin
 SetLength(P,N);
 for I:=0 to N-1 do if I mod 7=0 then P[I]:=Vector3(0,0,0)
 else P[I]:=Vector3(Random(11)-5,Random(11)-5,Random(11)-5);
 S:=TCharacterSurfaceSearch.Create(P);
 try
 for J:=0 to 100 do begin
 if(J<N)then Q:=P[J] else Q:=Vector3(Random(101)-50,Random(101)-50,Random(101)-50);
 A:=S.Nearest3(Q);B:=Exhaustive(P,Q);
 for K:=0 to 2 do begin Check(A.Index[K]=B.Index[K],Format('nearest index n=%d q=%d k=%d',[N,J,K]));
 Check(A.Distance[K]=B.Distance[K],'nearest squared distance') end;
 end;
 if N>0 then begin Q:=P[0];B:=S.Nearest3(Q);P[0]:=Vector3(999,999,999);A:=S.Nearest3(Q);
 Check(A.Index[0]=B.Index[0],'search owns immutable point snapshot') end;
 finally S.Free end end;
end;
procedure WriteGlb(const Path:string;Revision,Count:Integer;Broken:Boolean=False);
var F:TFileStream;H:array[0..2]of LongWord;C:array[0..1]of LongWord;
 J:RawByteString;I,N:Integer;B:array[0..65535]of Byte;
begin
 J:=Format('{"asset":{"version":"2.0"},"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":%d}],"extras":{"sample":{"bufferView":0,"revision":%d}}}',[Count,Revision]);
 while Length(J)mod 4<>0 do J:=J+' ';
 H[0]:=$46546C67;H[1]:=2;H[2]:=12+8+Length(J)+8+Count;
 if Broken then H[0]:=0;
 F:=TFileStream.Create(Path,fmCreate);
 try F.WriteBuffer(H,SizeOf(H));C[0]:=Length(J);C[1]:=$4E4F534A;F.WriteBuffer(C,SizeOf(C));F.WriteBuffer(J[1],Length(J));
 C[0]:=Count;C[1]:=$004E4942;F.WriteBuffer(C,SizeOf(C));
 for I:=0 to High(B)do B[I]:=Byte((Revision+I)mod 256);
 I:=0;while I<Count do begin N:=Min(Count-I,SizeOf(B));F.WriteBuffer(B,N);Inc(I,N) end;
 finally F.Free end;
end;
procedure TestAssets;
var Path:string;A,B:TMemoryStream;M,N,E:TJSONObject;V:Byte;Failed:Boolean;Before,After:TCharacterAssetStats;
begin
 Path:=GetTempFileName(GetTempDir,'char');A:=nil;B:=nil;M:=nil;N:=nil;E:=nil;
 try
 ClearCharacterAssetLibrary;WriteGlb(Path,1,8);Before:=CharacterAssetStatistics;
 A:=CharacterDataBlock(Path,'sample',M);B:=CharacterDataBlock(Path,'sample',N);
 Check((A<>B)and(M<>N),'private stream and metadata');
 A.ReadBuffer(V,1);Check((V=1)and(B.Position=0),'independent cursors');
 M.Integers['revision']:=99;E:=CharacterExtra(Path,'sample');Check(E.Integers['revision']=1,'private metadata');FreeAndNil(E);
 E:=CharacterExtraFields(Path,['sample','missing','sample']);
 Check((E.Count=1)and(E.Objects['sample'].Integers['revision']=1),'selected header fields');
 E.Objects['sample'].Integers['revision']:=42;FreeAndNil(E);
 E:=CharacterExtraFields(Path,['sample']);
 Check(E.Objects['sample'].Integers['revision']=1,'selected fields are private');FreeAndNil(E);
 After:=CharacterAssetStatistics;Check(After.HeaderReads=Before.HeaderReads+1,'header cached');
 Check((After.BlockReads=Before.BlockReads+1)and(After.BlockHits=Before.BlockHits+1),'block cached');
 ClearCharacterAssetLibrary;Check((A.Size=8)and(N.Integers['revision']=1),'leases survive cache clear');
 FreeAndNil(A);FreeAndNil(B);FreeAndNil(M);FreeAndNil(N);
 WriteGlb(Path,2,8);E:=CharacterExtra(Path,'sample');Check(E.Integers['revision']=2,'revision initial');FreeAndNil(E);
 WriteGlb(Path,6,8);Check(FileSetDate(Path,DateTimeToFileDate(Now+1))=0,'set fixture revision time');
 E:=CharacterExtra(Path,'sample');Check(E.Integers['revision']=6,'same-size timestamp invalidation');FreeAndNil(E);
 WriteGlb(Path,3,12);A:=CharacterDataBlock(Path,'sample',M);
 Check((A.Size=12)and(M.Integers['revision']=3),'file revision invalidates bytes and metadata');FreeAndNil(A);FreeAndNil(M);
 WriteGlb(Path,4,16,True);Failed:=False;
 try E:=CharacterExtra(Path,'sample') except on EReadError do Failed:=True end;
 Check(Failed,'malformed GLB rejected');
 WriteGlb(Path,5,16);E:=CharacterExtra(Path,'sample');Check(E.Integers['revision']=5,'malformed retry not poisoned');
 finally E.Free;N.Free;M.Free;B.Free;A.Free;ClearCharacterAssetLibrary;DeleteFile(Path) end;
end;
type
 TReader=class(TThread)
 public Path,Failure:string;
 procedure Execute;override;
 end;
procedure TReader.Execute;
var I:Integer;S:TMemoryStream;M:TJSONObject;B:Byte;
begin
 try
 for I:=0 to 79 do begin
 S:=CharacterDataReader(Path,'sample',M);
 try
 Check((S.Position=0)and(S.Size=4096),'concurrent stream extent');
 S.Position:=I;S.ReadBuffer(B,1);Check(B=Byte(11+I),'concurrent bytes');
 Check(M.Integers['revision']=11,'concurrent metadata original');M.Integers['revision']:=123;
 if I mod 11=0 then ClearCharacterAssetLibrary;
 finally S.Free;M.Free end;
 end;
 except on E:Exception do Failure:=E.ClassName+': '+E.Message end;
end;
procedure TestBudgetAndReaders;
var Paths:array[0..11]of string;I:Integer;S,Lease:TMemoryStream;M:TJSONObject;
 Before,After:TCharacterAssetStats;Readers:array[0..7]of TReader;B:Byte;
begin
 FillChar(Readers,SizeOf(Readers),0);Lease:=nil;
 for I:=0 to High(Paths)do Paths[I]:=GetTempFileName(GetTempDir,'char')+'-'+IntToStr(I);
 try
 ClearCharacterAssetLibrary;Before:=CharacterAssetStatistics;
 for I:=0 to 4 do begin
 WriteGlb(Paths[I],I+1,8*1024*1024);S:=CharacterDataBlock(Paths[I],'sample',M);M.Free;
 if I=0 then Lease:=S else S.Free;
 After:=CharacterAssetStatistics;Check(After.RetainedBytes<=32*1024*1024,'byte budget');
 end;
 Check(After.Evictions>Before.Evictions,'byte-budget eviction occurred');
 Lease.ReadBuffer(B,1);Check(B=1,'evicted lease survives');FreeAndNil(Lease);
 Before:=CharacterAssetStatistics;S:=CharacterDataBlock(Paths[0],'sample',M);S.Free;M.Free;
 After:=CharacterAssetStatistics;Check(After.BlockReads>Before.BlockReads,Format('evicted resource reloads before=%d after=%d evictions=%d retained=%d',[Before.BlockReads,After.BlockReads,After.Evictions,After.RetainedBytes]));
 WriteGlb(Paths[5],9,36*1024*1024);S:=CharacterDataBlock(Paths[5],'sample',M);
 try Check(S.Size=36*1024*1024,'oversized resource returned');After:=CharacterAssetStatistics;
 Check(After.RetainedBytes<=32*1024*1024,'oversized resource not retained above budget');
 finally S.Free;M.Free end;
 ClearCharacterAssetLibrary;Before:=CharacterAssetStatistics;
 for I:=0 to High(Paths)do begin WriteGlb(Paths[I],I+1,4);S:=CharacterDataBlock(Paths[I],'sample',M);S.Free;M.Free end;
 After:=CharacterAssetStatistics;Check(After.Evictions>Before.Evictions,'count eviction');
 ClearCharacterAssetLibrary;WriteGlb(Paths[0],11,4096);
 for I:=0 to High(Readers)do begin Readers[I]:=TReader.Create(True);Readers[I].FreeOnTerminate:=False;Readers[I].Path:=Paths[0] end;
 for I:=0 to High(Readers)do Readers[I].Start;
 for I:=0 to High(Readers)do Readers[I].WaitFor;
 for I:=0 to High(Readers)do Check(Readers[I].Failure='','reader '+IntToStr(I)+': '+Readers[I].Failure);
 finally
 for I:=0 to High(Readers)do Readers[I].Free;
 Lease.Free;ClearCharacterAssetLibrary;for I:=0 to High(Paths)do DeleteFile(Paths[I]);
 end;
end;
procedure TestViews;
var Path,Other:string;A,B,C:TMemoryStream;M,N:TJSONObject;I:Integer;V:Byte;Failed:Boolean;Before,After:TCharacterAssetStats;
begin
 Path:=GetTempFileName(GetTempDir,'views')+'-main';Other:=Path+'-other';A:=nil;B:=nil;C:=nil;M:=nil;N:=nil;
 try
 ClearCharacterAssetLibrary;WriteGlb(Path,17,4096);Before:=CharacterAssetStatistics;
 A:=CharacterDataReader(Path,'sample',M);B:=CharacterDataReader(Path,'sample',N);
 Check((A.Memory=B.Memory)and(A<>B),'readers share bytes only');A.ReadBuffer(V,1);Check((V=17)and(B.Position=0),'view cursor isolation');
 M.Integers['revision']:=999;Check(N.Integers['revision']=17,'view metadata isolation');
 Failed:=False;try A.WriteBuffer(V,1)except on EStreamError do Failed:=True end;Check(Failed,'view write rejected');
 Failed:=False;try A.Size:=8192 except on EStreamError do Failed:=True end;Check(Failed,'view resize rejected');
 ClearCharacterAssetLibrary;FreeAndNil(A);B.ReadBuffer(V,1);Check(V=17,'view survives clear and peer destroy');
 for I:=0 to 9 do begin WriteGlb(Other,I+20,16+I*4);C:=CharacterDataReader(Other,'sample',M);C.Free;C:=nil;M.Free;M:=nil end;
 B.Position:=4000;B.ReadBuffer(V,1);Check(V=Byte((17+4000)mod 256),'view survives revision eviction');
 C:=CharacterDataBlock(Path,'sample',M);C.Position:=0;V:=88;C.WriteBuffer(V,1);B.Position:=0;B.ReadBuffer(V,1);Check(V=17,'mutable copy isolated');C.Free;C:=nil;M.Free;M:=nil;
 Before:=CharacterAssetStatistics;C:=OpenRiderEmbeddedData(Path,'sample',M);After:=CharacterAssetStatistics;
 Check(After.BytesCopied=Before.BytesCopied,'production helper does not copy block');Check(After.ReaderViews>Before.ReaderViews,'production helper reader counter');
 WriteLn('PASS read-only shared views');
 finally A.Free;B.Free;C.Free;M.Free;N.Free;ClearCharacterAssetLibrary;DeleteFile(Path);DeleteFile(Other) end;
end;
procedure TestHeadFitReaders;
var Path:string;A,B,C:TMemoryStream;V:Byte;Before,After:TCharacterAssetStats;Failed:Boolean;
 procedure WriteFit(Version:LongWord;Value:Byte);
 const Magic:array[0..3]of AnsiChar='RZHF';
 var F:TFileStream; Z:TCompressionStream;
 begin
  F:=TFileStream.Create(Path,fmCreate);
  try
   F.WriteBuffer(Magic,4);F.WriteBuffer(Version,4);
   Z:=TCompressionStream.Create(clFastest,F);
   try Z.WriteBuffer(Value,1) finally Z.Free end;
  finally F.Free end;
 end;
begin
 Path:=GetTempFileName(GetTempDir,'hft');A:=nil;B:=nil;C:=nil;
 try
  ClearCharacterAssetLibrary;
  WriteFit(1,0);Failed:=False;
  try A:=CharacterHeadFitReader(Path) except on E:EReadError do Failed:=True end;
  Check(Failed and (A=nil),'head binding version rejected');
  WriteFit(2,7);Before:=CharacterAssetStatistics;
  A:=CharacterHeadFitReader(Path);B:=CharacterHeadFitReader(Path);
  After:=CharacterAssetStatistics;
  Check((After.BlockReads=Before.BlockReads+1) and (After.BlockHits=Before.BlockHits+1),
    'one decompression per head binding revision');
  Check((A.Memory=B.Memory)and(A<>B),'head views share immutable bytes');
  A.ReadBuffer(V,1);Check((V=7) and (B.Position=0),'head cursors independent');
  WriteFit(2,8);
  Check(FileSetDate(Path,DateTimeToFileDate(Now+1))=0,'head revision timestamp');
  C:=CharacterHeadFitReader(Path);
  ClearCharacterAssetLibrary;
  B.ReadBuffer(V,1);Check(V=7,'old head lease survives eviction');
  C.ReadBuffer(V,1);Check(V=8,'revised head binding used');
 finally
  A.Free;B.Free;C.Free;ClearCharacterAssetLibrary;DeleteFile(Path);
 end;
end;
begin TestClone;TestSearch;TestAssets;TestBudgetAndReaders;TestViews;TestHeadFitReaders;WriteLn('PASS CharacterArchitectureTests') end.

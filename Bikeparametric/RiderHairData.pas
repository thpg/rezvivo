unit RiderHairData;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, CastleVectors, X3DNodes;
const
  HairGuideCount = 24;
  HairGuidePoints = 8;
  HairPointCount = HairGuideCount * HairGuidePoints;
  HairLodCount = 4;
type
  THairGuide = record
    Stiffness: Single;
    Pinned: LongWord;
    Rest, Helmet: array[0..HairGuidePoints-1] of TVector3;
  end;
  THairGuides = array[0..HairGuideCount-1] of THairGuide;
  THairVertex = packed record
    Position, Normal: TVector3;
    UV: TVector2;
    Bind: TVector4;
    Rest, GuideTangent, StrandTangent, HelmetDelta: TVector3;
  end;
  THairMesh = record
    Vertices: array of THairVertex;
    Indices: array of LongWord;
    { The opaque triangles are a prefix of the visual mesh. A ray query
      without the groom opacity shader must not use whole transparent cards. }
    OpaqueTriangles: Integer;
  end;
  THairStyleData = record
    Id: String;
    Guides: THairGuides;
    Mesh: array[0..HairLodCount-1] of THairMesh;
  end;
  TRiderHairData = class
  private
    FPortrait:THairMesh;
  public
    Styles: array of THairStyleData;
    Scalp: array[0..HairLodCount-1] of THairMesh;
    Path: String;
    constructor Create(const APath: String);
    function IndexOf(const Id: String): Integer;
    function Geometry(Style, Lod: Integer): TIndexedTriangleSetNode;
    function ScalpGeometry(Lod: Integer): TIndexedTriangleSetNode;
  end;
{ Packed vertices and guides are immutable and shared across riders. CGE nodes
  belong to one scene: their Scene/shape-association callbacks must never be
  shared between the menu preview, the player and bots. Node construction is
  only done when loading an avatar, outside the frame loop. }
function LoadRiderHairData(const Path: String): TRiderHairData;
implementation
uses Math, RiderCrown;
var Cache: TStringList;

{ The narrow cards in build_rider_grooms follow a second curve under
  the helmet. Its smooth scalp arc makes a better centre line than the
  12 mm lift authoring envelope sampled at only 2..5 segments. Blend
  towards that curve once on load. Preserve the helmet fit exactly by
  removing the same shift from the delta in guide space. }
procedure FitLooseFibres(var Mesh:THairMesh;const Guides:THairGuides);
var I,J,K:Integer;A,Blend:Single;Shift:TVector3;
begin
  for I:=0 to High(Mesh.Vertices) do with Mesh.Vertices[I] do begin
    { Bind.Z=.58 marks the loose fibres. Skip solid braids and clumps. }
    if Abs(Bind.Z-0.58)>0.001 then Continue;
    J:=Round(Bind.X) div HairGuidePoints;
    K:=Min(HairGuidePoints-2,Trunc(Bind.Y));A:=Bind.Y-K;
    Shift:=HelmetDelta+Guides[J].Helmet[K]*(1-A)+Guides[J].Helmet[K+1]*A-Rest;
    Blend:=0.88+0.07*Bind.W;
    Shift:=Shift*Blend;
    Position:=Position+Shift;
    HelmetDelta:=HelmetDelta-Shift;
  end;
end;

{ A shared scalp must also enclose the broader temple shapes. Give
  the undercoat local clearance along its normals, without moving the
  comb coordinates used by the hairline, the ear or the helmet brim. }
procedure FitTemples(var Mesh:THairMesh);
var I:Integer;Weight:Single;
begin
  for I:=0 to High(Mesh.Vertices) do with Mesh.Vertices[I] do begin
    Weight:=1.0-Sqr((Abs(Rest.X)-0.062)/0.039)-Sqr((Rest.Y-0.104)/0.048)-
      Sqr((Rest.Z-0.060)/0.061);
    if Weight>0 then
      Position:=Position+Normal*(0.0038*Weight*Weight*(3.0-2.0*Weight));
  end;
end;

procedure GroupOpaqueHair(var Mesh:THairMesh;const Style:string);
var
  I,J,Front:Integer;
  Indices:array of LongWord;
  Kept:array of Boolean;
  Tail,LongHair:Boolean;
  function Dense(const V:THairVertex):Boolean;inline;
  begin
    Result:=(V.Bind.Z<0.5) or
      (Tail and (V.Bind.X>=12*HairGuidePoints)) or
      (LongHair and (V.Position.Z< -0.035) and (V.Position.Y<0.060)) or
      ((V.Position.Y>0.145) and (V.Position.Z<0.055));
  end;
begin
  { Short wisps lie against the scalp and share the head silhouette.
    Keep the projecting mass, including solid braid cores and the moving
    tail, in the same index and skin buffers. The ordinary colour and
    masked shadow passes still see every triangle and every strand. }
  Tail:=Style='ponytail';LongHair:=Style='medium';
  SetLength(Kept,Length(Mesh.Indices) div 3);
  Mesh.OpaqueTriangles:=0;
  for I:=0 to High(Kept) do begin
    Kept[I]:=Dense(Mesh.Vertices[Mesh.Indices[3*I]]) and
             Dense(Mesh.Vertices[Mesh.Indices[3*I+1]]) and
             Dense(Mesh.Vertices[Mesh.Indices[3*I+2]]);
    if Kept[I] then Inc(Mesh.OpaqueTriangles);
  end;
  if (Mesh.OpaqueTriangles=0) or (Mesh.OpaqueTriangles=Length(Kept)) then Exit;
  { A stable partition keeps the original winding and vertex references. }
  SetLength(Indices,Length(Mesh.Indices));
  Front:=0;
  for J:=1 downto 0 do
    for I:=0 to High(Kept) do
      if Ord(Kept[I])=J then begin
        Move(Mesh.Indices[3*I],Indices[Front],3*SizeOf(LongWord));
        Inc(Front,3);
      end;
  Mesh.Indices:=Indices;
end;

{ Keep the original cap/helmet fit by storing the offset in the unused
  guide coordinate. The shader applies it only on an uncovered crown. }
procedure RefineCrown(const Source:THairMesh;out Dest:THairMesh);
var
  Points:array of TCrownPoint;
  Edges:TCrownEdges;
  Indices:TCrownIndices;
  NV,I:Integer;
  P,Q:^THairVertex;
  M:THairVertex;
begin
  NV:=Length(Source.Vertices);
  if (NV>4096) or (Length(Source.Indices)>24576) then begin Dest:=Source;Exit end;
  SetLength(Points,NV);
  for I:=0 to NV-1 do begin
    P:=@Source.Vertices[I];
    Points[I].Position:=P^.Position;Points[I].Normal:=P^.Normal;
    if P^.Bind.X=-1 then Points[I].Height:=P^.Rest.Y else Points[I].Height:=-1;
  end;
  CrownTopology(Points,Source.Indices,0.00052,Edges,Indices);
  if Length(Edges)=0 then begin Dest:=Source;Exit end;
  Dest.Indices:=Indices;
  Dest.Vertices:=Copy(Source.Vertices);
  SetLength(Dest.Vertices,NV+Length(Edges));
  for I:=0 to High(Edges) do begin
    P:=@Source.Vertices[Edges[I].A];Q:=@Source.Vertices[Edges[I].B];
    M:=P^;
    M.Position:=(P^.Position+Q^.Position)*0.5;
    M.Normal:=(P^.Normal+Q^.Normal).Normalize;
    M.Rest:=(P^.Rest+Q^.Rest)*0.5;
    M.UV:=(P^.UV+Q^.UV)*0.5;
    M.GuideTangent:=(P^.GuideTangent+Q^.GuideTangent)*0.5;
    M.StrandTangent:=(P^.StrandTangent+Q^.StrandTangent)*0.5;
    M.HelmetDelta:=(P^.HelmetDelta+Q^.HelmetDelta)*0.5;
    M.Bind.Y:=Edges[I].Rise;
    Dest.Vertices[NV+I]:=M;
  end;
end;

{$I RiderAnimeLocks.inc}

constructor TRiderHairData.Create(const APath: String);
var S:TFileStream; Magic:array[0..3]of Char; V,N,G,P,LC:LongWord;
  I,J,K,L:Integer; Name:array[0..15]of Char;Values:array[0..23]of Single;
  procedure Finite(const Value:Single);
  begin
    if IsNan(Value)or IsInfinite(Value)then raise Exception.Create('Non-finite rider groom data');
  end;
  procedure ReadMesh(var Mesh:THairMesh;const IsScalp:Boolean);
  var VC,IC:LongWord;A,B:Integer;
  begin
    with Mesh do begin
      S.ReadBuffer(VC,4);S.ReadBuffer(IC,4);
      if(VC>100000)or(IC>600000)or(IC mod 3<>0)or
        (Int64(VC)*SizeOf(THairVertex)+Int64(IC)*4>S.Size-S.Position)then
        raise Exception.Create('Invalid rider groom mesh');
      SetLength(Vertices,VC);SetLength(Indices,IC);
      if VC>0 then S.ReadBuffer(Vertices[0],VC*SizeOf(THairVertex));
      if IC>0 then S.ReadBuffer(Indices[0],IC*4);
      for A:=0 to Integer(IC)-1 do if Indices[A]>=VC then
        raise Exception.Create('Invalid rider groom index');
      for A:=0 to Integer(VC)-1 do begin
        Move(Vertices[A],Values,SizeOf(Values));
        for B:=0 to High(Values)do Finite(Values[B]);
        if IsScalp then begin
          if Vertices[A].Bind.X<>-1 then raise Exception.Create('Invalid groom scalp binding');
        end else
        if(Vertices[A].Bind.X<0)or(Vertices[A].Bind.X>HairPointCount-HairGuidePoints)or
          (Frac(Vertices[A].Bind.X/HairGuidePoints)<>0)or
          (Vertices[A].Bind.Y<0)or(Vertices[A].Bind.Y>HairGuidePoints-1)then
          raise Exception.Create('Invalid rider groom vertex');
      end;
    end;
  end;
begin
  inherited Create; Path:=APath;
  S:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    S.ReadBuffer(Magic,4);S.ReadBuffer(V,4);S.ReadBuffer(N,4);
    S.ReadBuffer(G,4);S.ReadBuffer(P,4);
    if(Magic<>'RZHR')or not(V in [1,2])or(N<1)or(N>32)or
      (G<>HairGuideCount)or(P<>HairGuidePoints)then
      raise Exception.Create('Unsupported rider groom: '+Path);
    LC:=3;
    if V=2 then begin
      S.ReadBuffer(LC,4);
      if LC<>HairLodCount then raise Exception.Create('Unsupported groom LOD count');
      for J:=0 to HairLodCount-1 do begin
        ReadMesh(Scalp[J],True);
        FitTemples(Scalp[J]);
        { Bind.W is a strand seed only on the separate lock geometry.
          Mark the scalp that shares the head's triangles before adding
          locks. Its clearance includes FitTemples, so thickness alone
          cannot distinguish this mesh from a lower resolution cap. }
        for I:=0 to High(Scalp[J].Vertices) do
        begin
          Scalp[J].Vertices[I].Bind.Y:=0;
          Scalp[J].Vertices[I].Bind.W:=Ord(J=0);
        end;
        AppendAnimeLocks(Scalp[J],J);
        if J=0 then RefineCrown(Scalp[J],FPortrait);
      end;
    end;
    SetLength(Styles,N);
    for I:=0 to N-1 do begin
      S.ReadBuffer(Name,SizeOf(Name));Name[15]:=#0;Styles[I].Id:=StrPas(@Name[0]);
      for J:=0 to HairGuideCount-1 do begin
        S.ReadBuffer(Styles[I].Guides[J],SizeOf(THairGuide));
        Finite(Styles[I].Guides[J].Stiffness);
        if(Styles[I].Guides[J].Pinned<1)or(Styles[I].Guides[J].Pinned>=HairGuidePoints)then
          raise Exception.Create('Invalid groom root binding');
        for K:=0 to HairGuidePoints-1 do for L:=0 to 2 do begin
          Finite(Styles[I].Guides[J].Rest[K].Data[L]);
          Finite(Styles[I].Guides[J].Helmet[K].Data[L]);
        end;
      end;
      for J:=0 to Integer(LC)-1 do begin
        ReadMesh(Styles[I].Mesh[J],False);
        if V=2 then FitLooseFibres(Styles[I].Mesh[J],Styles[I].Guides);
        GroupOpaqueHair(Styles[I].Mesh[J],Styles[I].Id);
      end;
      if V=1 then Styles[I].Mesh[3]:=Styles[I].Mesh[2];
    end;
    if S.Position<>S.Size then raise Exception.Create('Trailing rider groom data');
  finally S.Free end;
end;

function TRiderHairData.IndexOf(const Id:String):Integer;
var I:Integer;
begin
  for I:=0 to High(Styles)do if Styles[I].Id=Id then Exit(I);
  Result:=-1;
end;

function MeshGeometry(const Mesh:THairMesh;ScalpEase:Single=0):TIndexedTriangleSetNode;
var Co:TCoordinateNode;No:TNormalNode;UV:TTextureCoordinateNode;
  B,R,G,T,H,U:TFloatVertexAttributeNode;I:Integer;V:THairVertex;
  function Attr(const Name:String;Size:Integer):TFloatVertexAttributeNode;
  begin
    Result:=TFloatVertexAttributeNode.Create;Result.NameField:=Name;
    Result.NumComponents:=Size;
  end;
  procedure Vec(A:TFloatVertexAttributeNode;const P:TVector3);
  begin A.FdValue.Items.Add(P.X);A.FdValue.Items.Add(P.Y);A.FdValue.Items.Add(P.Z) end;
begin
  Result:=TIndexedTriangleSetNode.Create;Result.Solid:=False;
  Co:=TCoordinateNode.Create;No:=TNormalNode.Create;UV:=TTextureCoordinateNode.Create;
  Result.Coord:=Co;Result.Normal:=No;Result.TexCoord:=UV;
  B:=Attr('riderHairBind',4);R:=Attr('riderHairRest',3);G:=Attr('riderHairGuide',3);
  T:=Attr('riderHairStrand',3);H:=Attr('riderHairHelmet',3);
  U:=Attr('riderHairUV',2);
  Result.FdAttrib.Add(B);Result.FdAttrib.Add(R);Result.FdAttrib.Add(G);
  Result.FdAttrib.Add(T);Result.FdAttrib.Add(H);
  Result.FdAttrib.Add(U);
  for I:=0 to High(Mesh.Vertices)do begin
    V:=Mesh.Vertices[I];
    if (ScalpEase>0)and(V.Bind.X= -1)then V.Position:=V.Position+V.Normal*ScalpEase;
    Co.FdPoint.Items.Add(V.Position);No.FdVector.Items.Add(V.Normal);UV.FdPoint.Items.Add(V.UV);
    B.FdValue.Items.Add(V.Bind.X);B.FdValue.Items.Add(V.Bind.Y);
    B.FdValue.Items.Add(V.Bind.Z);B.FdValue.Items.Add(V.Bind.W);
    U.FdValue.Items.Add(V.UV.X);U.FdValue.Items.Add(V.UV.Y);
    Vec(R,V.Rest);Vec(G,V.GuideTangent);Vec(T,V.StrandTangent);Vec(H,V.HelmetDelta);
  end;
  for I:=0 to High(Mesh.Indices)do
    Result.FdIndex.Items.Add(Mesh.Indices[I]);
end;

function TRiderHairData.Geometry(Style,Lod:Integer):TIndexedTriangleSetNode;
begin Result:=MeshGeometry(Styles[Style].Mesh[Lod]) end;

function TRiderHairData.ScalpGeometry(Lod:Integer):TIndexedTriangleSetNode;
{ Low detail triangles chord across the curved skull. Lift only those
  meshes along the original normals, once, before sharing them. }
const Ease:array[0..HairLodCount-1] of Single=(0,0.0025,0.0040,0.0055);
begin
  if Lod=0 then Result:=MeshGeometry(FPortrait)
  else Result:=MeshGeometry(Scalp[Lod],Ease[Lod]);
end;

function LoadRiderHairData(const Path:String):TRiderHairData;
var I:Integer;
begin
  Result:=nil;if not FileExists(Path)then Exit;
  if Cache=nil then Cache:=TStringList.Create;
  I:=Cache.IndexOf(ExpandFileName(Path));
  if I>=0 then Exit(TRiderHairData(Cache.Objects[I]));
  Result:=TRiderHairData.Create(Path);Cache.AddObject(ExpandFileName(Path),Result);
end;

procedure ClearCache;
var I:Integer;
begin
  if Cache=nil then Exit;
  for I:=0 to Cache.Count-1 do Cache.Objects[I].Free;
  FreeAndNil(Cache);
end;
finalization
  ClearCache;
end.

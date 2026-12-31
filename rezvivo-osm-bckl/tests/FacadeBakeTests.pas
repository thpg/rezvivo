program FacadeBakeTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, Math, CastleVectors, X3DNodes,
  Osm3dGeomMesh, Osm3dGroundComposite, Osm3dFacadeBake, Osm3dArchitecture, Osm3dLandmarkMesh;

var
  Mesh:TGroundCompositeMesh;
  Bake:TFacadeBake;
  Info:array of Single;
  Cells:TFacadeCells;
  Tex,Again:TPixelTextureNode;
  Sheet:PByte;
  Geo:TIndexedFaceSetNode;
  I,J,K,V,Base,N,Chart,U,Y,Mapped,Near:Integer;
  Tag:Single;
  G:TVector4;
  Vert:TMeshVertex;

procedure Check(OK:Boolean;const Msg:string);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure Rect(Id:Int64;X,Y,W,H,Z:Single;Surface,Finish:Integer;Paint:Cardinal);
var I,A:Integer;V:TMeshVertex;
begin
  A:=Mesh.VertexCount;
  V:=Default(TMeshVertex);
  V.Normal:=Vector3(0,0,1);V.OsmId:=Id;
  V.UV:=Vector2(Paint,ARCHITECTURE_UV_MARKER-65536*Surface-Finish);
  for I:=0 to 3 do begin
    V.Position:=Vector3(X+Ord(I in [1,2])*W,Y+Ord(I>=2)*H,Z);
    Mesh.AppendVertex(V,2);
  end;
  Mesh.AppendTriangle(A,A+1,A+2);Mesh.AppendTriangle(A,A+2,A+3);
end;

procedure Panel(Id:Int64; X,Y,W,H,Z0,Z1:Single; Kind,Cols,Rows:Integer);
const Corners:array[0..3] of Integer=(0,1,3,2);
var J,A:Integer; P:TMeshVertex; Right:Boolean;
begin
  A:=Mesh.VertexCount;
  P:=Default(TMeshVertex);P.OsmId:=Id;
  P.Normal:=Vector3(Z0-Z1,0,W).Normalize;
  for J:=0 to 3 do begin
    Right:=J in [1,2];
    P.Position:=Vector3(X+Ord(Right)*W,Y+Ord(J>=2)*H,IfThen(Right,Z1,Z0));
    P.UV:=PanelUV($485F82,Kind,Cols,Rows,Corners[J]);
    Mesh.AppendVertex(P,2);
  end;
  Mesh.AppendTriangle(A,A+1,A+2);Mesh.AppendTriangle(A,A+2,A+3);
end;

procedure HalfBacking;
var A,K:Integer; P:TMeshVertex;
begin
  A:=Mesh.VertexCount;
  P:=Default(TMeshVertex);P.OsmId:=12;
  P.Normal:=Vector3(0,0,1);
  P.UV:=Vector2($AA7C66,ARCHITECTURE_UV_MARKER-173);
  for K:=0 to 2 do begin
    P.Position:=Vector3(54+8*Ord(K>0),3+16*Ord(K=2),-0.09);
    Mesh.AppendVertex(P,2);
  end;
  { A duplicate triangle has the full bounding box but leaves a hole. }
  for K:=1 to 2 do Mesh.AppendTriangle(A,A+1,A+2);
end;

procedure PostReturn(X:Single;Paint:Cardinal);
var A,K:Integer; P:TMeshVertex;
begin
  A:=Mesh.VertexCount;
  P:=Default(TMeshVertex);P.OsmId:=7;
  P.Normal:=Vector3(1,0,0);
  P.UV:=Vector2(Paint,ARCHITECTURE_UV_MARKER-173);
  for K:=0 to 3 do begin
    P.Position:=Vector3(X,2.9+16.2*Ord(K>=2),0.07-0.95*Ord(K in [1,2]));
    Mesh.AppendVertex(P,2);
  end;
  Mesh.AppendTriangle(A,A+1,A+2);Mesh.AppendTriangle(A,A+2,A+3);
end;

procedure TestLayers;
var G,R:TVector4; C,PX,PY:Integer;
    function Alpha(X,Y:Single):Byte;
    begin
      PX:=Floor(X*G.X+G.Z);PY:=Floor(Y*G.Y+G.W);
      Result:=Sheet[(PY*Bake.Size+PX)*4+3];
    end;
begin
  Mesh:=TGroundCompositeMesh.Create('panels',0.999);
  try
    { Two bays meet on a bow. Only the white rib moves to the near list. }
    Panel(5,0,3,4,16,0,0.3,ARCH_CURTAIN,2,4);
    Panel(5,4,3,4,16,0.3,0,ARCH_CURTAIN,2,4);
    Rect(5,3.55,3,0.90,16,0.52,0,173,$FFFFFF);
    { One opaque backing, one thin painted glazing sheet. }
    Rect(7,9.85,2.9,8.30,16.2,-0.09,0,173,$AA7C66);
    Panel(7,10,3,8,16,0,0,ARCH_RIBBON,4,4);
    { Same shape with no backing, a different owner's perfectly aligned
      wall, a gap too deep, and an isolated glass front with no ribs. }
    Panel(8,21,3,8,16,0,0,ARCH_RIBBON,4,4);
    Rect(9,21,3,8,16,-0.09,0,173,$AA7C66);
    Panel(10,32,3,8,16,0,0,ARCH_RIBBON,4,4);
    Rect(10,32,3,8,16,-0.9,0,173,$AA7C66);
    Panel(11,43,3,8,16,0,0,ARCH_CURTAIN,4,4);
    Panel(12,54,3,8,16,0,0,ARCH_RIBBON,4,4);
    HalfBacking;
    { Only returns sharing both edge and paint with a front can follow it. }
    PostReturn(10,$D4CBC0);
    PostReturn(18,$D4CBC0);
    PostReturn(10,$342D29);
    Rect(7,9.81,2.9,0.19,16.2,0.07,0,173,$D4CBC0);
    PostReturn(9.81,$D4CBC0);
    Mesh.TrimArrays;
    SetLength(Info,Mesh.VertexCount*4);
    Bake:=TFacadeBake.Create(Mesh,Info,False);
    try
      Check(Bake.Charts=2,'map only layered panels');
      Check(IsFacadeOverlay(-1,PanelUV($485F82,ARCH_RIBBON,4,4,0)),
        'covered pane would shadow its own projection');
      Check(not IsFacadeOverlay(2,PanelUV($485F82,ARCH_RIBBON,4,4,0)),
        'standalone pane omitted from ray geometry');
      Check(not IsFacadeOverlay(-1,PanelUV($485F82,ARCH_CURTAIN,2,4,2)),
        'curved glass is part of the shell');
      Check(FacadeShadowTag(-4,PanelUV($485F82,ARCH_CURTAIN,2,4,0),False)=-4,
        'ray receiver must identify its own facade');
      Check(FacadeShadowTag(-4,Vector2($AA7C66,ARCHITECTURE_UV_MARKER-173),False)=-4,
        'opaque loggia backing must match the projecting returns');
      Check(FacadeShadowTag(2,Vector2($AA7C66,ARCHITECTURE_UV_MARKER-173),False)=0,
        'plain unprojected box is not a loggia receiver');
      Check(FacadeShadowTag(-4,Vector2($FFFFFF,ARCHITECTURE_UV_MARKER-166),False)=0,
        'window frame is not a loggia receiver');
      Check(FacadeShadowTag(-4,Vector2($FFFFFF,ARCHITECTURE_UV_MARKER-173),True)=-36,
        'trim tag lost during ray upload');
      Check(FacadeShadowTag(-4,Vector2($FFFFFF,ARCHITECTURE_UV_MARKER-77),True)=0,
        'unrelated window trim should not request a second ray');
      Check(FacadeShadowTag(2,PanelUV($485F82,ARCH_CURTAIN,2,4,0),False)=0,
        'ordinary curtain panel changed ray classification');
      Check(FacadeShadowTag(-4,PanelUV($485F82,ARCH_RIBBON,2,4,0),False)=0,
        'incorrect projected receiver');
      Check(Bake.TrimTriangles=10,'rib, loggia glass and matching post with two returns');
      Check(Length(Bake.Draws[0].Indices)=24*4,'complete wall receivers');
      Check(Length(Bake.Draws)=2,'one trim batch for adjacent walls');
      for J:=0 to 3 do
        Check(Bake.Draws[0].Material[Bake.Draws[0].Indices[4*J]]<0,'bow did not receive chart');
      for J:=4 to 5 do
        Check(Bake.Draws[0].Material[Bake.Draws[0].Indices[4*J]]<0,'support did not receive chart');
      for J:=6 to 23 do
        Check(Bake.Draws[0].Material[Bake.Draws[0].Indices[4*J]]=2,'changed unrelated surface');
      for J:=20 to 23 do begin
        V:=Bake.Draws[0].Indices[4*J];
        Check((Abs(Bake.Draws[0].Points[V].X-18)<0.01) or (Bake.Draws[0].UV[V*2]=$342D29),
          'post tagged an unmatched side instead of its own');
      end;
      Tex:=Bake.Texture;
      try
        Sheet:=PByte(Tex.FdImage.Value.RawPixels);
        for C:=0 to Bake.Charts-1 do begin
          G:=Bake.Mapping[C];R:=Bake.Rooms[C];
          Check((Abs(R.X-0.5)<0.001) and (Abs(R.Y-0.25)<0.001) and
            (Abs(R.W-3)<0.001),'room layout depends on atlas placement');
          if Bake.Planes[C].W<0 then begin
            Check(Alpha(4,5)=0,'trim remained transparent');
            Check(Sheet[(PY*Bake.Size+PX)*4]>220,'lost white fin');
            Check((Alpha(1.4,5.6)>120) and (Alpha(7.4,5.6)>120),'glass on both sides of bow');
          end else begin
            Check(Abs(R.Z-10)<0.001,'room origin moved to the edge of backing');
            Check(Alpha(11.4,5.6)>100,'opaque backing won depth test');
            Check(Alpha(11.4,3.1)<20,'lost solid spandrel');
          end;
        end;
      finally Tex.Free end;
    finally Bake.Free end;
    Bake:=TFacadeBake.Create(Mesh,Info,False,nil,False);
    try
      Check((Bake.Charts=0) and (Bake.TrimTriangles=0),'panel-free fast path');
    finally Bake.Free end;
  finally Mesh.Free end;
end;

procedure TestOverflow;
const Count=FacadePlaneCount+3;
var A,Original,All:Integer;
begin
  Mesh:=TGroundCompositeMesh.Create('panel-budget',0.999);
  try
    for A:=0 to Count-1 do begin
      Rect(33+A,10*A-0.15,2.9,8.30,16.2,-0.09,0,173,$AA7C66);
      Panel(33+A,10*A,3,8,16,0,0,ARCH_RIBBON,4,4);
    end;
    Mesh.TrimArrays;
    SetLength(Info,Mesh.VertexCount*4);
    Bake:=TFacadeBake.Create(Mesh,Info,False);
    try
      Check(Bake.Charts=FacadePlaneCount,'failed to fill the chart budget');
      Check(Bake.Size<=FacadeMaxPixels,'projection size overflow');
      Check(Bake.TrimTriangles=Bake.Charts*2,'suppressed unplaced glass');
      All:=0;Original:=0;
      for A:=0 to High(Bake.Draws) do with Bake.Draws[A] do begin
        Inc(All,Length(Indices) div 4);
        for J:=0 to Length(Indices) div 4-1 do
          if Material[Indices[4*J]]>=0 then begin
            Check(A=0,'fallback wall visible at close range only');
            Inc(Original);
          end;
      end;
      Check(All=Count*4,'lost or duplicated overflow geometry');
      Check(Original=4*(Count-Bake.Charts),'overflow did not keep both layers');
    finally Bake.Free end;
  finally Mesh.Free end;
end;

begin
  Mesh:=TGroundCompositeMesh.Create('test-house',0.999);
  try
    { Three windows share one plane. The adjacent wall has a different ID.
      A side triangle really shares an edge with a projected face. }
    Rect(123,0,0,9,5,-0.01,0,173,$BD9470);
    for I:=0 to 2 do begin
      Rect(123,1+3*I,1,1.3,2,0,1,42,$6080A0);
      Rect(123,1+3*I,0.93,1.3,0.10,0.10,0,166,$FFFFFF);
    end;
    Rect(999,0,0,9,5,0.12,0,166,$332211);
    Vert:=Default(TMeshVertex);
    Vert.Normal:=Vector3(1,0,0);Vert.OsmId:=123;
    Vert.Position:=Vector3(0,0,3);
    Vert.UV:=Vector2($BD9470,ARCHITECTURE_UV_MARKER-173);
    Base:=Mesh.VertexCount;
    Mesh.AppendVertex(Vert,2);Mesh.AppendTriangle(0,3,Base);
    Mesh.TrimArrays;
    SetLength(Info,Mesh.VertexCount*4);
    SetLength(Cells,Mesh.VertexCount);
    for I:=0 to High(Cells) do begin
      Cells[I]:=Ord(Mesh.OsmIdOf(I)=123)*31;
      Info[4*I]:=I;
    end;
    Bake:=TFacadeBake.Create(Mesh,Info,True,Cells);
    try
      Check(Bake.Charts=1,'must map the house once');
      Check((Bake.Size>=256) and (Bake.Size<=FacadeMaxPixels),'atlas dimensions');
      Check(Bake.TrimTriangles=6,'only the three projecting sills belong to near LOD');
      N:=0;Mapped:=0;Near:=0;
      for I:=0 to High(Bake.Draws) do with Bake.Draws[I] do begin
        Check(Length(Indices) mod 4=0,'index stride');
        Inc(N,Length(Indices) div 4);
        for J:=0 to Length(Indices) div 4-1 do begin
          K:=J*4;Check(Indices[K+3]=-1,'triangle delimiter');
          Tag:=Material[Indices[K]];
          for V:=0 to 2 do begin
            Check((Indices[K+V]>=0) and (Indices[K+V]<Length(Points)),'index');
            Check(Material[Indices[K+V]]=Tag,'shared edge mixes two projections');
          end;
          if Tag<0 then begin Inc(Mapped);if I>0 then Inc(Near) end;
        end;
      end;
      Check((N=Mesh.TriangleCount) and (Mapped=14) and (Near=6),'lost or duplicate faces');
      Check(Bake.Draws[0].Material[Bake.Draws[0].Indices[0]]=2,'spatial sort');
      Chart:=0;
      G:=Bake.Mapping[Chart];
      Tex:=Bake.Texture;
      Again:=Bake.Texture;
      try
        Sheet:=PByte(Tex.FdImage.Value.RawPixels);
        Check(CompareMem(Sheet,Again.FdImage.Value.RawPixels,Bake.Size*Bake.Size*4),'unstable sheet');
        U:=Floor(1.7*G.X+G.Z);Y:=Floor(2.0*G.Y+G.W);
        Check(Sheet[(Y*Bake.Size+U)*4+3]=255,'window mask');
        U:=Floor(2.8*G.X+G.Z);
        Check(Sheet[(Y*Bake.Size+U)*4+3]=0,'wall mask');
        Check(Sheet[(Y*Bake.Size+U)*4]>Sheet[(Y*Bake.Size+U)*4+2],'wall colour');
      finally Again.Free;Tex.Free end;
      Geo:=Bake.Geometry(0,False);
      try
        Check(Geo.MetadataBoolean['castle.staticIndexRangeCulling'],'range metadata');
        Check(Geo.FdCoordIndex.Count=(N-Near)*4,'published buffers');
      finally Geo.Free end;
    finally Bake.Free end;
    Bake:=TFacadeBake.Create(Mesh,Info,False);
    try
      Check((Bake.Charts=0) and (Length(Bake.Draws)=1),'unmapped fallback');
      Check(Length(Bake.Draws[0].Indices)=Mesh.TriangleCount*4,'fallback geometry');
    finally Bake.Free end;
  finally Mesh.Free end;
  TestLayers;
  TestOverflow;
  WriteLn('Facade bake tests passed');
end.

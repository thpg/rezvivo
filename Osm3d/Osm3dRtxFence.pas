unit Osm3dRtxFence;

{$mode objfpc}{$H+}
{ Convert openwork fence panels into stationary textured ray-query planes.
  A panel remains two triangles no matter how many wires it contains. The
  shared 64-byte layout also describes tree cards, but only trees face the
  light and only trees are affected by wind and seasonal coverage. }
interface

uses CastleVectors, X3DNodes, Osm3dFencePatterns;

const
  RtxFenceLayers=LastOpenFence-FirstOpenFence+1;
type
  TRtxMaskPlane=packed record Origin,U,V,Spare:TVector4 end;
  TRtxMaskPlanes=array of TRtxMaskPlane;

procedure AppendFencePanels(Geometry:TIndexedFaceSetNode;const Local:TMatrix4;
  FirstLayer:Integer;var Cards:TRtxMaskPlanes;var Count,Skipped:Integer);
function ReadFenceMask(Material,Side:Integer;var Dest:array of Byte):Boolean;

implementation

uses Math, SysUtils, CastleImages, CastleUriUtils, Osm3dCompositeAtlas;

function ReadFenceMask(Material,Side:Integer;var Dest:array of Byte):Boolean;
var Img:TCastleImage;Path:string;I:Integer;Pixels:PByte;
begin
  Result:=False;
  if (Material<0) or (Material>=RtxFenceLayers) or (Side<1) or
     (Side>4096) or (Length(Dest)<Side*Side) then Exit;
  Path:=FENCE_TEX_DIR+FENCE_TEX_BASE[FirstOpenFence+Material]+'_diffuse.png';
  if Copy(Path,1,5)='data/' then
    Path:=UriToFilenameSafe('castle-data:/'+Copy(Path,6,MaxInt));
  Img:=AtlasLoadPngForTile(Path,Side);
  try
    if not (Img is TRGBAlphaImage) then Exit;
    Pixels:=PByte(Img.RawPixels);
    for I:=0 to Side*Side-1 do Dest[I]:=Pixels[4*I+3];
    Result:=True
  finally Img.Free end
end;

procedure AppendFencePanels(Geometry:TIndexedFaceSetNode;const Local:TMatrix4;
  FirstLayer:Integer;var Cards:TRtxMaskPlanes;var Count,Skipped:Integer);
var Coord:TCoordinateNode;Field:TFloatVertexAttributeNode;
    I,N,Points,A,B,C,D,Layer:Integer;UV,Mat:PSingle;IA:PInteger;
    O,U,V:TVector3;
begin
  if (Geometry=nil) or not (Geometry.Coord is TCoordinateNode) then Exit;
  Coord:=TCoordinateNode(Geometry.Coord); Points:=Coord.FdPoint.Count;
  N:=Geometry.FdCoordIndex.Count;IA:=PInteger(Geometry.FdCoordIndex.Items.L);
  UV:=nil;Mat:=nil;
  for I:=0 to Geometry.FdAttrib.Count-1 do
    if Geometry.FdAttrib[I] is TFloatVertexAttributeNode then begin
      Field:=TFloatVertexAttributeNode(Geometry.FdAttrib[I]);
      if (Field.NameField='fncUV') and (Field.FdValue.Count>=2*Points) then
        UV:=PSingle(Field.FdValue.Items.L);
      if (Field.NameField='materialId') and (Field.FdValue.Count>=Points) then
        Mat:=PSingle(Field.FdValue.Items.L)
    end;
  if (UV=nil) or (Mat=nil) or (N mod 8<>0) then begin Inc(Skipped,(N+7) div 8);Exit end;
  if Length(Cards)<Count+N div 8 then
    SetLength(Cards,Max(Count+N div 8,Max(256,Length(Cards)*2)));
  { TMesh.AddQuad -> BuildCompositeIFS retains the original two faces,
    a b c -1 / a c d -1. Never guess a plane from unrelated triangles. }
  for I:=0 to N div 8-1 do begin
    A:=IA[8*I];B:=IA[8*I+1];C:=IA[8*I+2];D:=IA[8*I+6];
    if (Cardinal(A)>=Cardinal(Points)) or (Cardinal(B)>=Cardinal(Points)) or
       (Cardinal(C)>=Cardinal(Points)) or (Cardinal(D)>=Cardinal(Points)) or
       (IA[8*I+4]<>A) or (IA[8*I+5]<>C) or
       (IA[8*I+3]<>-1) or (IA[8*I+7]<>-1) then begin Inc(Skipped);Continue end;
    Layer:=Round(Mat[A])-FirstOpenFence;
    if (Layer<0) or (Layer>=RtxFenceLayers) then begin Inc(Skipped);Continue end;
    O:=Coord.FdPoint.Items[A];
    U:=Local.MultDirection(Coord.FdPoint.Items[B]-O);
    V:=Local.MultDirection(Coord.FdPoint.Items[D]-O);
    O:=Local.MultPoint(O);
    with Cards[Count] do begin
      Origin:=Vector4(O.X,O.Y,O.Z,FirstLayer+Layer);
      Spare:=Vector4(UV[2*A],UV[2*A+1],-1,Layer)
    end;
    Cards[Count].U:=Vector4(U.X,U.Y,U.Z,UV[2*B]-UV[2*A]);
    Cards[Count].V:=Vector4(V.X,V.Y,V.Z,UV[2*D+1]-UV[2*A+1]);
    Inc(Count)
  end
end;

end.

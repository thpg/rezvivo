unit Osm3dRtxFoliage;
{$mode objfpc}{$H+}
{ Fixed leaf sprays in imported scenery. Reuse the static alpha plane
  layout, but keep the orientation and the texture owned by the model.
  The opaque volume at the centre of each branch is collected separately. }
interface

uses SysUtils,CastleVectors,X3DNodes,Osm3dRtxFence;
const
  RtxSprayLayers=2;
type
  TSprayMasks=array[0..RtxSprayLayers-1] of TBytes;
procedure TagSpray(Node:TShapeNode;const Surface:string);
function SprayLayer(Node:TX3DNode):Integer;inline;
procedure AppendSprays(Node:TShapeNode;const Local:TMatrix4;FirstLayer,Side:Integer;
  var Masks:TSprayMasks;var Cards:TRtxMaskPlanes;var Count,Skipped:Integer);

implementation
uses Math,CastleImages;

const Prefix='WorldCaster_Spray_';
procedure TagSpray(Node:TShapeNode;const Surface:string);
var Layer:Integer;
begin
  if Pos('cape_pine_spray',Surface)>0 then Layer:=0
  else if Pos('cape_thicket_spray',Surface)>0 then Layer:=1
  else Exit;
  if SprayLayer(Node)<0 then Node.X3DName:=Prefix+Chr(Ord('0')+Layer)+'_'+Node.X3DName
end;

function SprayLayer(Node:TX3DNode):Integer;
var Name:string;
begin
  Result:=-1;
  if Node=nil then Exit;
  Name:=Node.X3DName;
  if (Length(Name)<=Length(Prefix)) or (Pos(Prefix,Name)<>1) then Exit;
  Result:=Ord(Name[Length(Prefix)+1])-Ord('0');
  if Cardinal(Result)>=RtxSprayLayers then Result:=-1
end;

function MaskFor(Shape:TShapeNode;Side:Integer;var Alpha:TBytes):Boolean;
var Appearance:TAppearanceNode;Tex:TAbstractTexture2DNode;Img:TRGBAlphaImage;
    X,Y,U,V,W,H,A,B,F,Sum:Integer;Pixels:PByte;
begin
  Result:=False;
  if (Side<1) or (Side>4096) or not (Shape.Appearance is TAppearanceNode) then Exit;
  Appearance:=TAppearanceNode(Shape.Appearance);
  if not (Appearance.Material is TPhysicalMaterialNode) or
     not (TPhysicalMaterialNode(Appearance.Material).BaseTexture is TAbstractTexture2DNode) then Exit;
  Tex:=TAbstractTexture2DNode(TPhysicalMaterialNode(Appearance.Material).BaseTexture);
  { Never initiate asset I/O from the renderer. The GLB images are
    decoded together with the scenery on its loading worker. }
  if Tex is TPixelTextureNode then begin
    if not (TPixelTextureNode(Tex).FdImage.Value is TRGBAlphaImage) then Exit;
    Img:=TRGBAlphaImage(TPixelTextureNode(Tex).FdImage.Value)
  end else begin
    if not Tex.IsTextureLoaded or not (Tex.TextureImage is TRGBAlphaImage) then Exit;
    Img:=TRGBAlphaImage(Tex.TextureImage)
  end;
  W:=Img.Width;H:=Img.Height;
  if (W=0) or (H=0) or (W>4096) or (H>4096) then Exit;
  Pixels:=PByte(Img.RawPixels);
  SetLength(Alpha,Side*Side);
  { Include all four source texels when downsampling a 512px spray. }
  F:=1;
  if (W=2*Side) and (H=2*Side) then F:=2;
  for Y:=0 to Side-1 do for X:=0 to Side-1 do begin
    U:=X*W div Side;V:=Y*H div Side;
    Sum:=0;
    for B:=V to V+F-1 do for A:=U to U+F-1 do Sum+=Pixels[4*(B*W+A)+3];
    Alpha[Y*Side+X]:=Sum div (F*F)
  end;
  Result:=True
end;

procedure AppendSprays(Node:TShapeNode;const Local:TMatrix4;FirstLayer,Side:Integer;
  var Masks:TSprayMasks;var Cards:TRtxMaskPlanes;var Count,Skipped:Integer);
var G:TIndexedTriangleSetNode;C:TCoordinateNode;Tex:TTextureCoordinateNode;UV:TX3DNode;
    Index:PInteger;N,I,A,B,Q,D,Layer,Points:Integer;O,U,V:TVector3;
    Start,Delta:TVector2;
begin
  Layer:=SprayLayer(Node);
  if Layer<0 then Exit;
  if not (Node.Geometry is TIndexedTriangleSetNode) then begin Inc(Skipped);Exit end;
  G:=TIndexedTriangleSetNode(Node.Geometry);
  N:=G.FdIndex.Count;
  { The glTF loader wraps even a single UV set in MultiTextureCoordinate. }
  UV:=G.FindTextureMapping('',False);
  if (N=0) or (N mod 6<>0) or not (G.Coord is TCoordinateNode) or
     not (UV is TTextureCoordinateNode) then begin Inc(Skipped,Max(1,N div 6));Exit end;
  C:=TCoordinateNode(G.Coord);Tex:=TTextureCoordinateNode(UV);
  Points:=Min(C.FdPoint.Count,Tex.FdPoint.Count);
  Index:=PInteger(G.FdIndex.Items.L);
  if (Length(Masks[Layer])=0) and not MaskFor(Node,Side,Masks[Layer]) then begin
    Inc(Skipped,N div 6);Exit
  end;
  if Length(Cards)<Count+N div 6 then SetLength(Cards,Max(Count+N div 6,Length(Cards)*2));
  for I:=0 to N div 6-1 do begin
    A:=Index[I*6];B:=Index[I*6+1];Q:=Index[I*6+2];D:=Index[I*6+5];
    if (Cardinal(A)>=Cardinal(Points)) or (Cardinal(B)>=Cardinal(Points)) or
       (Cardinal(Q)>=Cardinal(Points)) or (Cardinal(D)>=Cardinal(Points)) or
       (Index[I*6+3]<>A) or (Index[I*6+4]<>Q) then begin Inc(Skipped);Continue end;
    O:=C.FdPoint.Items[A];U:=C.FdPoint.Items[B]-O;V:=C.FdPoint.Items[D]-O;
    Start:=Tex.FdPoint.Items[A];Delta:=Tex.FdPoint.Items[Q]-Start;
    if ((C.FdPoint.Items[Q]-O-U-V).LengthSqr>0.000004) or
       (Abs(Tex.FdPoint.Items[B].Y-Start.Y)>0.001) or
       (Abs(Tex.FdPoint.Items[D].X-Start.X)>0.001) or
       (Abs(Delta.X*Delta.Y)<0.95) then begin Inc(Skipped);Continue end;
    U:=Local.MultDirection(U);V:=Local.MultDirection(V);O:=Local.MultPoint(O);
    Cards[Count].Origin:=Vector4(O.X,O.Y,O.Z,FirstLayer+Layer);
    Cards[Count].U:=Vector4(U.X,U.Y,U.Z,Delta.X);
    Cards[Count].V:=Vector4(V.X,V.Y,V.Z,Delta.Y);
    Cards[Count].Spare:=Vector4(Start.X,Start.Y,-2,Layer);
    Inc(Count)
  end
end;
end.

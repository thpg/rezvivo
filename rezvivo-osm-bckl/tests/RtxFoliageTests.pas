program RtxFoliageTests;
{$mode objfpc}{$H+}
{ The same loader runs in the game and here. Check the embedded, CPU-side
  images before a GL context exists and the UV orientation after import. }
uses SysUtils,CastleVectors,X3DNodes,X3DFields,X3DLoad,CastleURIUtils,CastleImages,
  Osm3dRtxFoliage,Osm3dRtxFence;

const Side=256;First=1000;
type
  TProbe=class
    Masks:TSprayMasks;
    Cards:TRtxMaskPlanes;
    Count,Skipped,Shapes:Integer;
    procedure Inspect(Node:TX3DNode);
  end;

procedure Check(OK:Boolean;const Why:string);
begin if not OK then raise Exception.Create(Why) end;

procedure TProbe.Inspect(Node:TX3DNode);
var G:TIndexedTriangleSetNode;C:TCoordinateNode;Tex:TTextureCoordinateNode;
    App:TAppearanceNode;M:TPhysicalMaterialNode;S:TShapeNode;
    I,J,N,P,Start,Layer,Index,Opaque:Integer;Name:string;Before:Boolean;
    World:TMatrix4;UV:TVector2;Point:TVector3;Image:TPixelTextureNode;
    Card:TRtxMaskPlane;
begin
  S:=TShapeNode(Node);App:=TAppearanceNode(S.Appearance);
  M:=TPhysicalMaterialNode(App.Material);
  Name:=LowerCase(App.X3DName+M.X3DName);
  TagSpray(S,Name);
  Layer:=SprayLayer(S);
  if Pos('_spray',Name)=0 then begin Check(Layer<0,'solid wrongly marked');Exit end;
  Check((Layer=0) or (Layer=1),'missing layer');
  if Pos('thicket',Name)>0 then Check(Layer=1,'shrub layer')
  else Check(Layer=0,'needle layer');
  Inc(Shapes);
  G:=TIndexedTriangleSetNode(S.Geometry);C:=TCoordinateNode(G.Coord);
  Tex:=TTextureCoordinateNode(G.FindTextureMapping('',False));
  Image:=TPixelTextureNode(M.BaseTexture);
  Before:=Image.IsTextureLoaded;
  N:=G.FdIndex.Count div 6;
  Check(N>0,'empty batch');
  World:=TMatrix4.Identity;
  World.Data[0,0]:=0;World.Data[2,2]:=0;
  World.Data[2,0]:=-1;World.Data[0,2]:=1;World.Data[3,0]:=14;
  Start:=Count;
  AppendSprays(S,World,First,Side,Masks,Cards,Count,Skipped);
  Check(Before=Image.IsTextureLoaded,'texture load in render pass');
  Check((Count=Start+N) and (Skipped=0),'missing planes');
  Check(Length(Masks[Layer])=Side*Side,'missing coverage');
  Opaque:=0;
  for I:=0 to Side*Side-1 do if Masks[Layer][I]>=115 then Inc(Opaque);
  Check((Opaque>Side*Side div 4) and (Opaque<Side*Side*3 div 4),'lost silhouette');
  Check((Masks[Layer][0]<115) and (Masks[Layer][Side*Side-1]<115)
        and (Masks[Layer][(Side div 2)*(Side+1)]>=115),'incorrect centre or corner');
  for I:=0 to N-1 do begin
    Card:=Cards[Start+I];
    Check((Card.Spare.Z=-2) and (Card.Origin.W=First+Layer),'mask attributes');
    for J:=0 to 3 do begin
      case J of
        0,1,2:Index:=J;
        else Index:=5
      end;
      P:=G.FdIndex.Items[I*6+Index];
      Point:=Card.Origin.XYZ;UV:=Vector2(Card.Spare.X,Card.Spare.Y);
      if J in [1,2] then begin Point+=Card.U.XYZ;UV.X+=Card.U.W end;
      if J in [2,3] then begin Point+=Card.V.XYZ;UV.Y+=Card.V.W end;
      Check((Point-World.MultPoint(C.FdPoint.Items[P])).LengthSqr<0.000004,'corner transform');
      Check((UV-Tex.FdPoint.Items[P]).LengthSqr<0.000001,'mirrored leaf');
    end
  end
end;

var Root:TX3DRootNode;Probe:TProbe;FileName:string;
begin
  FileName:=ParamStr(1);
  if FileName='' then FileName:='data/dream-worlds/lighthouse-island/models/cape.glb';
  Root:=LoadNode(FilenameToURISafe(ExpandFileName(FileName)));
  Probe:=TProbe.Create;
  try
    Root.EnumerateNodes(TShapeNode,@Probe.Inspect,False);
    Check(Probe.Shapes=2,'expected pine and shrub batches');
    Writeln('PASS foliage planes=',Probe.Count,' skipped=',Probe.Skipped)
  finally Probe.Free;Root.Free end
end.

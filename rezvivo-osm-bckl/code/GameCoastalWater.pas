unit GameCoastalWater;

{$mode objfpc}{$H+}

interface

uses Classes, CastleVectors, CastleImages, X3DNodes, Osm3dDreamWorld, Osm3dWaterShader;

type
  { One instance per detached world, like its water clock. Only oceans
    with a sandy foreshore add a sampler to their material. }
  TDreamWaterShader = class(TWaterCompositeShader)
  private
    FDepth: TGrayscaleImage;
    FMapping: TVector4;
  protected
    function ShoreSource(const Effect: TEffectNode): AnsiString; override;
  public
    procedure ApplyOcean(const Shape: TShapeNode; const World: TDreamWorld;
      Tile: Integer; Level: Single; Cancel: TThread);
  end;

{ Rasterise loaded triangles once on the world worker. The result is a
  signed bed height in [-0.75, +0.75] metres. Zero texels are open water.
  XZ positions are local to the water mesh, including on tiled islands. }
function BeachHeightMap(const World: TDreamWorld; Tile: Integer; Level: Single;
  out Mapping: TVector4; Cancel: TThread): TGrayscaleImage;

implementation

uses Math, SysUtils, CastleRenderOptions, X3DFields, Osm3dGroundComposite, Osm3dGeomMesh;

type
  TThreadAccess = class(TThread);

function BeachHeightMap(const World: TDreamWorld; Tile: Integer; Level: Single;
  out Mapping: TVector4; Cancel: TThread): TGrayscaleImage;
const
  Size = 1024;
  RangeM = 0.75;
var
  I, J, K: Integer;
  Mesh: TMesh;
  P, Offset: TVector3;
  MinX, MinZ, MaxX, MaxZ, BaseX, BaseZ, ScaleX, ScaleZ: Single;
  Pixels: PByte;
  procedure Check;
  begin
    if (Cancel<>nil) and TThreadAccess(Cancel).Terminated then
      raise EAbort.Create('World loading cancelled');
  end;
  function Local(const V: TVector3): TVector3; inline;
  begin
    Result:=Vector3((V.X+Offset.X-BaseX)*ScaleX-0.5,
      V.Y+Offset.Y-Level,(V.Z+Offset.Z-BaseZ)*ScaleZ-0.5);
  end;
  procedure Triangle(const A,B,C: TVector3);
  var
    X,Z,X0,X1,Z0,Z1,Index,Sample: Integer;
    AB,AC: TVector3;
    D,Inv,U,V,H: Single;
  begin
    if (Min(A.Y,Min(B.Y,C.Y))>RangeM) or (Max(A.Y,Max(B.Y,C.Y))< -RangeM) then Exit;
    AB:=B-A; AC:=C-A;
    D:=AB.X*AC.Z-AB.Z*AC.X;
    if Abs(D)<1e-6 then Exit;
    Inv:=1/D;
    X0:=Max(0,Ceil(Min(A.X,Min(B.X,C.X))));
    X1:=Min(Size-1,Floor(Max(A.X,Max(B.X,C.X))));
    Z0:=Max(0,Ceil(Min(A.Z,Min(B.Z,C.Z))));
    Z1:=Min(Size-1,Floor(Max(A.Z,Max(B.Z,C.Z))));
    for Z:=Z0 to Z1 do
      for X:=X0 to X1 do begin
        U:=((X-A.X)*AC.Z-(Z-A.Z)*AC.X)*Inv;
        V:=((Z-A.Z)*AB.X-(X-A.X)*AB.Z)*Inv;
        if (U< -1e-5) or (V< -1e-5) or (U+V>1.00001) then Continue;
        H:=A.Y+AB.Y*U+AC.Y*V;
        Sample:=EnsureRange(Round((H+RangeM)*(255/(2*RangeM))),0,255);
        Index:=Z*Size+X;
        if Pixels[Index]<Sample then Pixels[Index]:=Sample;
      end;
  end;
begin
  Result:=nil;
  Mapping:=Vector4(0,0,0,0);
  MinX:=MaxSingle; MinZ:=MaxSingle; MaxX:=-MaxSingle; MaxZ:=-MaxSingle;
  for I:=0 to High(World.Tiles) do
    for J:=0 to World.Tiles[I].Model.MeshCount-1 do begin
      if World.Tiles[I].SurfaceMaterials[J].GroundMaterial<>GROUND_MAT_SAND then Continue;
      Check;
      Mesh:=World.Tiles[I].Model.Meshes[J].Mesh;
      for K:=0 to Mesh.VertexCount-1 do begin
        P:=Mesh.VertexAt[K].Position+World.Tiles[I].Offset;
        MinX:=Min(MinX,P.X); MaxX:=Max(MaxX,P.X);
        MinZ:=Min(MinZ,P.Z); MaxZ:=Max(MaxZ,P.Z);
      end;
    end;
  if (MaxX<=MinX) or (MaxZ<=MinZ) then Exit;
  { Open-water padding around the sand prevents edge clamping from
    extending a narrow bay all the way to the horizon. }
  ScaleX:=(Size-4)/(MaxX-MinX); ScaleZ:=(Size-4)/(MaxZ-MinZ);
  BaseX:=MinX-2/ScaleX; BaseZ:=MinZ-2/ScaleZ;
  Mapping:=Vector4(BaseX-World.Tiles[Tile].Offset.X,BaseZ-World.Tiles[Tile].Offset.Z,
    ScaleX/Size,ScaleZ/Size);
  Result:=TGrayscaleImage.Create(Size,Size);
  try
    Pixels:=Result.Pixels;
    FillChar(Pixels^,Size*Size,0);
    for I:=0 to High(World.Tiles) do begin
      Offset:=World.Tiles[I].Offset;
      for J:=0 to World.Tiles[I].Model.MeshCount-1 do begin
        if World.Tiles[I].SurfaceMaterials[J].GroundMaterial<>GROUND_MAT_SAND then Continue;
        Mesh:=World.Tiles[I].Model.Meshes[J].Mesh;
        for K:=0 to Mesh.TriangleCount-1 do begin
          if (K and 2047)=0 then Check;
          Triangle(Local(Mesh.VertexAt[Mesh.IndexAt[K*3]].Position),
            Local(Mesh.VertexAt[Mesh.IndexAt[K*3+1]].Position),
            Local(Mesh.VertexAt[Mesh.IndexAt[K*3+2]].Position));
        end;
      end;
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TDreamWaterShader.ShoreSource(const Effect: TEffectNode): AnsiString;
var Tex: TPixelTextureNode; Props: TTexturePropertiesNode;
begin
  if FDepth=nil then Exit('');
  Tex:=TPixelTextureNode.Create;
  Effect.AddCustomField(TSFNode.Create(Effect,True,'rz_shore_height',[TAbstractTexture2DNode],Tex));
  Tex.FdImage.Value:=FDepth;
  FDepth:=nil;
  Props:=TTexturePropertiesNode.Create;
  Props.GenerateMipMaps:=False;
  Props.MinificationFilter:=minLinear; Props.MagnificationFilter:=magLinear;
  Props.BoundaryModeS:=bmClampToEdge; Props.BoundaryModeT:=bmClampToEdge;
  Tex.TextureProperties:=Props;
  Effect.AddCustomField(TSFVec4f.Create(Effect,True,'rz_shore_map',FMapping));
  Result:={$I GameShallows.glsl.inc};
end;

procedure TDreamWaterShader.ApplyOcean(const Shape: TShapeNode; const World: TDreamWorld;
  Tile: Integer; Level: Single; Cancel: TThread);
begin
  FDepth:=BeachHeightMap(World,Tile,Level,FMapping,Cancel);
  try
    ApplyToShape(Shape);
  finally
    FreeAndNil(FDepth);
  end;
end;

end.

unit Osm3dVergePlacement;

{$mode objfpc}{$H+}

{ Short-range edge search on the actual compiled surface. No new
  spatial index and no runtime probing by the scene assembler. }
interface

uses CastleVectors, Osm3dGroundSurfaceQuery;

type TVergePurpose=(vpPlant,vpFixture);

function FindVerge(const Root:TSurfaceHit;Ground:TGroundSurfaceQuery;
  Purpose:TVergePurpose;Clearance:Single;out P:TVector3):Boolean;

implementation

uses Math, Osm3dGroundComposite;

const
  BlockRoot:TGroundMaterialSet=[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_RAILWAY,
    GROUND_MAT_ROAD_DIRT,GROUND_MAT_ROAD_SAND,GROUND_MAT_WATER];
  Plantable:TGroundMaterialSet=[GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR,
    GROUND_MAT_MANIC_GRASS,GROUND_MAT_SOIL,GROUND_MAT_GARDEN,GROUND_MAT_PAVEMENT,
    GROUND_MAT_GRAVEL,GROUND_MAT_SANDY_SOIL,GROUND_MAT_COBBLESTONE];
  BlockFixture:TGroundMaterialSet=[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
    GROUND_MAT_ROAD_CYCLEWAY,GROUND_MAT_ROAD_RAILWAY,GROUND_MAT_ROAD_DIRT,
    GROUND_MAT_ROAD_SAND,GROUND_MAT_WATER];

function FindVerge(const Root:TSurfaceHit;Ground:TGroundSurfaceQuery;
  Purpose:TVergePurpose;Clearance:Single;out P:TVector3):Boolean;
const
  { First search across the road. Oblique probes can recover a row at
    a taper or near a traffic island. Do not shift it along a whole block. }
  Off:array[0..7,0..1]of Single=((1,0),(-1,0),(0.866,0.5),(0.866,-0.5),
    (-0.866,0.5),(-0.866,-0.5),(0,1),(0,-1));
var S,K:Integer; Dist,DX,DZ,L,X,Z,Best,Cost:Single;
    H:TSurfaceHit; Step:Single;Allowed,Blocked:TGroundMaterialSet;
begin
  Result:=False;
  if (Ground=nil) or (Clearance<=0) then Exit;
  Allowed:=Plantable;
  if Purpose=vpPlant then begin
    Blocked:=BlockRoot; Step:=0.42;
  end else begin
    Blocked:=BlockFixture;Step:=0.21;
    Include(Allowed,GROUND_MAT_ROAD_FOOTWAY);
    Include(Allowed,GROUND_MAT_ASPHALT);
  end;
  if not Ground.Sample(Root.Position.X,Root.Position.Z,H,True,Root.Position.Y) then Exit;
  DX:=H.TangentU.X;DZ:=H.TangentU.Z; L:=Hypot(DX,DZ);
  if L>0.001 then begin DX:=DX/L;DZ:=DZ/L end
  else begin DX:=1;DZ:=0 end;
  Best:=1e10;
  for S:=1 to 12 do begin
    Dist:=0.12+S*Step;
    if Dist>Best then Break;
    for K:=0 to High(Off) do begin
      Cost:=Dist+0.38*Abs(Off[K,1]);
      if Cost>=Best then Continue;
      X:=Root.Position.X+Dist*(DX*Off[K,0]-DZ*Off[K,1]);
      Z:=Root.Position.Z+Dist*(DZ*Off[K,0]+DX*Off[K,1]);
      if not Ground.Sample(X,Z,H,False,Root.Position.Y) or
         not (H.MaterialId in Allowed) or (H.Normal.Y<0.82) or
         (Abs(H.Position.Y-Root.Position.Y)>0.42+Dist*0.25) then Continue;
      if Purpose=vpPlant then begin
        if H.MaterialId in [GROUND_MAT_PAVEMENT,GROUND_MAT_COBBLESTONE] then Cost+=0.54;
      end else if not (H.MaterialId in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_PAVEMENT,
        GROUND_MAT_COBBLESTONE,GROUND_MAT_ASPHALT]) then Cost+=0.21;
      if (Cost>=Best) or Ground.NearMaterials(H.Position,Clearance,Blocked) then Continue;
      Best:=Cost;P:=H.Position;Result:=True;
    end;
  end;
end;

end.

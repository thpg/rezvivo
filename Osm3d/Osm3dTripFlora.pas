{ Sparse, reproducible planting for the optional Trip ride. This is CPU-only:
  the existing grass worker provides its clipped triangles. No terrain queries,
  extra tile files or physics objects. }
unit Osm3dTripFlora;

{$mode objfpc}{$H+}{$Q-}{$R-}
{$modeswitch advancedrecords}
interface
uses CastleVectors, GrassModel;

type
  TTripSpecies = (tsLotus, tsBells, tsFern, tsParasol, tsChandelier);
  TTripPlant = packed record
    Root: TVector4;       { local ground position and scale }
    Style: TVector4;      { cosine, sine, variety and relative height }
  end;
  TTripSite = record
    Plant: TTripPlant;
    Species: TTripSpecies;
  end;
  TTripSites = array of TTripSite;
  TTripBuild = (tbNone, tbTogether, tbFlowersOnly, tbSnow);
  TTripMeadow = record
  private type
    TGround = packed record
      Height, Up: Single;
    end;
  private
    FGround: array of TGround;
    FX, FZ, FWidth: Integer;
    function FreeAround(X, Z, Radius: Integer; Y: Single): Boolean;
  public
    procedure Start(X, Z, Width: Integer);
    procedure Cover(const P: TGrassPatch; X,Z: Integer); inline;
    function Finish: TTripSites;
  end;

const
  { Conservative bounds including the wind animation and tilted petals. }
  TripPlantHeight: array[TTripSpecies] of Single = (4.4,4.6,4.5,3.8,9.0);
  TripPlantRadius: array[TTripSpecies] of Single = (2.1,2.1,2.1,2.2,3.4);

implementation
uses Math;

procedure TTripMeadow.Start(X, Z, Width: Integer);
begin
  FX := X;
  FZ := Z;
  FWidth := Width;
  FGround := nil;
  SetLength(FGround, Width * Width);
end;

procedure TTripMeadow.Cover(const P: TGrassPatch; X,Z: Integer);
var
  I: Integer;
  Up: Single;
begin
  if (Sqr(P.SlopeX)+Sqr(P.SlopeZ)>0.42) or not GrassPointInside(P,0,0) then Exit;
  Up := P.Reserved;
  { Negative normals in these patches encode the worn road margin. }
  if Up<0 then
  begin
    if -2-Up < 0.62 then Exit;
    Up := 1;
  end;
  if Up<0.73 then Exit;
  I := (Z-FZ)*FWidth+X-FX;
  if (FGround[I].Up=0) or (P.Base.Y>FGround[I].Height) then
  begin
    FGround[I].Height := P.Base.Y;
    FGround[I].Up := Up;
  end;
end;

function TTripMeadow.FreeAround(X, Z, Radius: Integer; Y: Single): Boolean;
var
  I,J: Integer;
begin
  Result := False;
  { Every circle is tested against the actual union of the grass triangles.
    Requiring a continuous footprint leaves paths, rocks and banks clear. }
  if (X<Radius) or (Z<Radius) or (X+Radius>=FWidth) or (Z+Radius>=FWidth) then Exit;
  for J := -Radius to Radius do
    for I := -Radius to Radius do
      if I*I+J*J<=Radius*Radius+1 then
        with FGround[(Z+J)*FWidth+X+I] do
          if (Up=0) or (Abs(Height-Y)>0.24+0.38*Sqrt(I*I+J*J)) then Exit;
  Result := True;
end;

function TTripMeadow.Finish: TTripSites;
const Step = 5;
var
  I,J,X,Z,N,K,R: Integer;
  Key,Region,Style: LongWord;
  Size,Y,A: Single;
  Item: TTripSite;
begin
  Result := nil;
  N := 0;
  { World grid and integer seeds are independent of tile order, camera,
    quality and the moving worker window. Grow related species in colonies. }
  for J := Floor(FZ/Step) to Floor((FZ+FWidth-1)/Step) do
    for I := Floor(FX/Step) to Floor((FX+FWidth-1)/Step) do
    begin
      Key := GrassCellSeed(I,J);
      Region := GrassCellSeed(Floor(I/4),Floor(J/4));
      if (Key and 255) > 64+Integer(Region and 127) then Continue;
      X := I*Step+1+Integer((Key shr 8) mod 3)-FX;
      Z := J*Step+1+Integer((Key shr 12) mod 3)-FZ;
      if (X<1) or (Z<1) or (X>=FWidth-1) or (Z>=FWidth-1) then Continue;
      if FGround[Z*FWidth+X].Up=0 then Continue;
      Y := FGround[Z*FWidth+X].Height;
      if not FreeAround(X,Z,1,Y) then Continue;
      R := 1;
      if FreeAround(X,Z,2,Y) then R := 2;
      Style := GrassHash(Key xor $7d59eb63);
      if (Key and $30000)<$20000 then K := (Region shr 8) mod 100
      else K := (Style shr 16) mod 100;
      case K of
        0..34: Item.Species := tsLotus;
        35..52: Item.Species := tsBells;
        53..68: Item.Species := tsFern;
        69..87: Item.Species := tsParasol;
      else Item.Species := tsChandelier;
      end;
      Size := 0.47 + ((Style shr 8) and 255) * (0.82/255);
      if (R=2) and ((Item.Species=tsChandelier) or (Size>1.0)) and
         FreeAround(X,Z,3,Y) then R := 3;
      if (Item.Species=tsChandelier) and (R<3) then Item.Species := tsBells;
      if (R=3) and (Item.Species=tsLotus) then Size := Size*1.16;
      Size := Min(Size,(R+0.09)/TripPlantRadius[Item.Species]);
      A := (Style and 255)*(2*Pi/256);
      Item.Plant.Root := Vector4(FX+X+0.5,Y-0.045,FZ+Z+0.5,Size);
      Item.Plant.Style := Vector4(Cos(A),Sin(A),((Style shr 24) and 255)/255,
        0.89+((Key shr 18) and 63)*(0.33/63));
      if N=Length(Result) then SetLength(Result,Max(32,N*2));
      Result[N] := Item;
      Inc(N);
    end;
  SetLength(Result,N);
  FGround := nil;
end;
end.

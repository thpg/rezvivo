unit Osm3dParkedContact;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses CastleVectors, X3DNodes, Osm3dVehicleData, Osm3dVehicleRig;
type
  { Local ambient occlusion under parked cars. One mesh for a near LOD
    cell, computed with the tile. No per-frame work or light uniforms. }
  TParkingShade = record
  private
    Points: array of TVector3;
    Colors: array of TVector4;
    Indices: array of Integer;
    N,M: Integer;
  public
    procedure Add(const Car:TTileVehicle; const Rig:TVehicleRigDefinition);
    function MakeShape:TShapeNode;
  end;

implementation
uses Math;

procedure TParkingShade.Add(const Car:TTileVehicle; const Rig:TVehicleRigDefinition);
var
  F,R,D:TVector3;
  SX,CX,SY,CY,SZ,CZ:Single;
  I:Integer;
  procedure Vertex(X,Z,A:Single);
  begin
    if N>=Length(Points) then begin
      SetLength(Points,Max(128,N*2)); SetLength(Colors,Length(Points))
    end;
    Points[N]:=Car.Position+R*X+F*Z+Vector3(0,0.023,0);
    Colors[N]:=Vector4(0.018,0.021,0.029,A); Inc(N)
  end;
  procedure Face(A,B,C:Integer);
  begin
    if M+3>Length(Indices) then SetLength(Indices,Max(384,2*M));
    Indices[M]:=A; Indices[M+1]:=B; Indices[M+2]:=C; Inc(M,3)
  end;
  procedure Patch(X,Z,W,L,Alpha:Single;Body:Boolean);
  const
    U:array[0..7] of Single=(1,1,0,-1,-1,-1,0,1);
    V:array[0..7] of Single=(0,-1,-1,-1,0,1,1,1);
  var C,J,K:Integer;Corner:Single;
  begin
    C:=N;Vertex(X,Z,Alpha);
    if Body then Corner:=0.79 else Corner:=0.71;
    for J:=0 to 7 do
      if Odd(J) then Vertex(X+W*U[J]*Corner,Z+L*V[J]*Corner,0)
      else Vertex(X+W*U[J],Z+L*V[J],0);
    if Body then
      for J:=0 to 7 do Vertex(X+W*U[J]*0.55,Z+L*V[J]*0.60,Alpha*0.83);
    for J:=0 to 7 do
    begin
      K:=(J+1) mod 8;
      if Body then
      begin
        Face(C,C+9+J,C+9+K);
        Face(C+9+J,C+1+J,C+1+K);
        Face(C+9+J,C+1+K,C+9+K)
      end else Face(C,C+1+J,C+1+K)
    end
  end;
begin
  SinCos(Car.Pitch,SX,CX);SinCos(Car.Yaw,SY,CY);SinCos(Car.Roll,SZ,CZ);
  F:=Vector3(SY*CX,-SX,CY*CX);
  R:=Vector3(CY*CZ+SY*SX*SZ,CX*SZ,-SY*CZ+CY*SX*SZ);
  D:=VehicleDimensions(Car.ModelId);
  Patch(0,0,0.73*D.X,0.59*D.Z,0.59,True);
  for I:=0 to Rig.Count-1 do with Rig.Wheels[I] do
    Patch(Pivot.X,Pivot.Z,0.96*Radius,1.52*Radius,0.79,False)
end;

function TParkingShade.MakeShape:TShapeNode;
var Geo:TIndexedTriangleSetNode; Coord:TCoordinateNode; Color:TColorRGBANode;
    App:TAppearanceNode; Mat:TUnlitMaterialNode;
begin
  if N=0 then Exit(nil);
  SetLength(Points,N);SetLength(Colors,N);SetLength(Indices,M);
  Result:=TShapeNode.Create;
  try
    Result.X3DName:='ParkedContacts';
    Geo:=TIndexedTriangleSetNode.Create; Result.Geometry:=Geo;
    Geo.NormalPerVertex:=True; Geo.ColorPerVertex:=True; Geo.Solid:=True;
    Coord:=TCoordinateNode.Create;Geo.Coord:=Coord;Coord.SetPoint(Points);
    Color:=TColorRGBANode.Create;Geo.Color:=Color;Color.SetColor(Colors);
    Geo.SetIndex(Indices);
    App:=TAppearanceNode.Create;Result.Appearance:=App;
    App.MetadataString['castle.occlusionCategory']:='parked_vehicle';
    App.MetadataBoolean['rezvivo.contactOnly']:=True;
    Mat:=TUnlitMaterialNode.Create;App.Material:=Mat;
    Mat.EmissiveColor:=Vector3(1,1,1); App.AlphaMode:=amBlend
  except
    Result.FreeIfUnused;
    raise
  end;
  Points:=nil;Colors:=nil;Indices:=nil;N:=0;M:=0
end;
end.

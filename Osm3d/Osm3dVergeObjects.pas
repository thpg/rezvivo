unit Osm3dVergeObjects;

{$mode objfpc}{$H+}

interface

uses CastleVectors, Osm3dTileX3D;

type
  { XYZ are world coordinates at the foot of the object. W is the
    horizontal radius at paw and shoulder height. }
  TVergeDiscs = array of TVector4;
  TVergeQuery = function(const Center: TVector3; Radius: Single): TVergeDiscs of object;

  { Immutable numeric data, built with the surface samples and released
    with the tile. The grid indexes centres, so a disc is returned once. }
  TVergeObjectIndex = record
    X,Z,Cell,MaxRadius: Single;
    NX,NZ: Integer;
    Start: array of Integer;
    Discs: TVergeDiscs;
  end;

function BuildVergeObjects(Model: TTileModel; CenterX,CenterZ: Single;
  ScaleX: Double): TVergeObjectIndex;
procedure CollectVergeObjects(const Source: TVergeObjectIndex; const Center: TVector3;
  Radius: Single; var Output: TVergeDiscs; var Count: Integer);

implementation

uses Math, Osm3dGeoMath, Osm3dVehicleData, Osm3dGeomPOI,
  Osm3dProceduralTreeData, TreeModel;

function BuildVergeObjects(Model: TTileModel; CenterX,CenterZ: Single;
  ScaleX: Double): TVergeObjectIndex;
var
  Projection: TLocalProjection;
  Profiles: array[TTreeSpecies] of TTreeParams;
  Species: TTreeSpecies;
  Instance: TreeModel.TTreeInstance;
  Params: TTreeParams;
  Tree: TTileTreeRec;
  Item: TTilePOIRec;
  Vehicle: TTileVehicle;
  Index: TVergeObjectIndex;
  Raw: TVergeDiscs;
  D: TVector3;
  MaxX,MaxZ,Radius,S,C: Single;
  I,K,N: Integer;
  function ToWorld(const P: TVector3): TVector3; inline;
  begin
    Result:=Vector3(CenterX+P.X*ScaleX,P.Y,CenterZ+P.Z);
  end;
  procedure Add(const P: TVector3; R: Single);
  begin
    if N>=Length(Raw) then SetLength(Raw,Max(16,N*2));
    Raw[N]:=Vector4(P.X,P.Y,P.Z,R);
    Index.X:=Min(Index.X,P.X); MaxX:=Max(MaxX,P.X);
    Index.Z:=Min(Index.Z,P.Z); MaxZ:=Max(MaxZ,P.Z);
    Index.MaxRadius:=Max(Index.MaxRadius,R);
    Inc(N);
  end;
  procedure Row(const P,Axis: TVector3; HalfLength,HalfWidth: Single);
  var I,Steps: Integer; Span,R: Single;
  begin
    Span:=Max(0,HalfLength-HalfWidth*0.50);
    Steps:=Max(1,Ceil(Span/Max(0.15,HalfWidth*0.57)));
    R:=Sqrt(Sqr(HalfWidth)+Sqr(Span/Steps));
    for I:=0 to Steps do Add(P+Axis*((I*(2.0/Steps)-1)*Span),R);
  end;
  function Bin(const P: TVector4): Integer; inline;
  begin
    Result:=Floor((P.Z-Index.Z)/Index.Cell)*Index.NX+Floor((P.X-Index.X)/Index.Cell);
  end;
begin
  Result:=Default(TVergeObjectIndex);
  if Model=nil then Exit;
  N:=0;
  SetLength(Raw,Model.TreeCount+Model.POICount+Length(Model.Vehicles)*5);
  Index:=Default(TVergeObjectIndex);
  Index.X:=1e30; Index.Z:=1e30; MaxX:=-1e30; MaxZ:=-1e30;
  if Model.TreeCount>0 then begin
    Projection:=TLocalProjection.Create(Model.Origin);
    try
      for Species:=Low(Species) to High(Species) do Profiles[Species]:=DefaultTreeParams(Species);
      for I:=0 to Model.TreeCount-1 do begin
        Tree:=Model.Trees[I];
        { The seed and species are identical to the rendering instance.
          The crown radius and the grass exclusion radius would both
          close narrow but walkable gaps between neighbouring trees. }
        Instance:=ProceduralTreeInstance(Tree,Projection);
        Params:=ResolveTreeParams(Instance,Profiles[Instance.Species]);
        Radius:=EnsureRange(Params.TrunkRadius*1.36+0.048,0.12,1.25);
        if Tree.IsShrub then Radius:=EnsureRange(Params.Height*0.22,0.21,0.70);
        Add(ToWorld(Vector3(Tree.X,Tree.Y,Tree.Z)),Radius);
      end;
    finally Projection.Free end;
  end;
  for I:=0 to Model.POICount-1 do begin
    Item:=Model.POIs[I];
    case Item.Kind of
      pkxTrafficSignal,pkxPole,pkxLampRoad..pkxLampBollard: Radius:=0.18;
      pkxBin,pkxHydrant,pkxInfoBoard: Radius:=0.38;
      pkxMonument,pkxTower,pkxFountain: Radius:=1.12;
      pkxBench,pkxBusStop:
        begin
          SinCos(Item.Rotation,S,C);
          D:=Vector3(C,0,-S);
          if Item.Kind=pkxBench then Row(ToWorld(Item.Position),D,0.96,0.36)
          else Row(ToWorld(Item.Position),D,1.87,0.86);
          Continue;
        end;
    else Continue end;
    Add(ToWorld(Item.Position),Radius);
  end;
  for I:=0 to High(Model.Vehicles) do begin
    Vehicle:=Model.Vehicles[I];
    D:=VehicleDimensions(Vehicle.ModelId);
    SinCos(Vehicle.Yaw,S,C);
    Row(ToWorld(Vehicle.Position),Vector3(S,0,C),0.50*D.Z,0.50*D.X);
  end;
  if N=0 then Exit;
  Index.Cell:=Max(14.0,Max(MaxX-Index.X,MaxZ-Index.Z)/96);
  Index.NX:=1+Floor((MaxX-Index.X)/Index.Cell);
  Index.NZ:=1+Floor((MaxZ-Index.Z)/Index.Cell);
  SetLength(Index.Start,Index.NX*Index.NZ+1);
  SetLength(Index.Discs,N);
  for I:=0 to N-1 do Inc(Index.Start[Bin(Raw[I])]);
  for I:=1 to High(Index.Start) do Inc(Index.Start[I],Index.Start[I-1]);
  for I:=N-1 downto 0 do begin
    K:=Bin(Raw[I]);
    Dec(Index.Start[K]);
    Index.Discs[Index.Start[K]]:=Raw[I];
  end;
  Result:=Index;
end;

procedure CollectVergeObjects(const Source: TVergeObjectIndex; const Center: TVector3;
  Radius: Single; var Output: TVergeDiscs; var Count: Integer);
var X0,X1,Z0,Z1,X,Z,K,I: Integer; R: Single; P: TVector4;
begin
  if (Source.NX=0) or (Radius<=0) then Exit;
  R:=Radius+Source.MaxRadius;
  X0:=Max(0,Floor((Center.X-Source.X-R)/Source.Cell));
  X1:=Min(Source.NX-1,Floor((Center.X-Source.X+R)/Source.Cell));
  Z0:=Max(0,Floor((Center.Z-Source.Z-R)/Source.Cell));
  Z1:=Min(Source.NZ-1,Floor((Center.Z-Source.Z+R)/Source.Cell));
  if (X0>X1) or (Z0>Z1) then Exit;
  for Z:=Z0 to Z1 do for X:=X0 to X1 do begin
    K:=Z*Source.NX+X;
    for I:=Source.Start[K] to Source.Start[K+1]-1 do begin
      P:=Source.Discs[I];
      if Sqr(P.X-Center.X)+Sqr(P.Z-Center.Z)>Sqr(Radius+P.W) then Continue;
      if Count>=Length(Output) then SetLength(Output,Max(12,Count*2));
      Output[Count]:=P;
      Inc(Count);
    end;
  end;
end;

end.

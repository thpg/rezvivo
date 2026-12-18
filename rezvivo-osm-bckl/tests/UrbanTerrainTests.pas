program UrbanTerrainTests;

{$mode objfpc}{$H+}

uses SysUtils, Math, Osm3dGeoMath, Osm3dOsmData, Osm3dHeightmap, Osm3dUrbanTerrain;

const
  Deg = 10.0 / 111320.0;
  W = 144;
  H = 96;

procedure Check(OK: Boolean; const Msg: string);
begin
  if not OK then raise Exception.Create(Msg)
end;

function Data(Step: Integer): TOSMDataset;
var
  X, Y, I: Integer;
  A: TOSMWay;
  procedure Point(DX,DY:Integer);
  begin
    Inc(I);
    Result.AddNode(TOSMNode.Create(I, TLatLon.Make(
      (Y + DY + 0.5) * Deg, (X + DX + 0.5) * Deg)))
  end;
begin
  Result := TOSMDataset.Create;
  I := 0; Y := 5;
  while Y <= H - 5 do
  begin
    X := 5;
    while X <= W - 5 do
    begin
      Point(0,0); Point(2,0); Point(2,2); Point(0,2);
      A := TOSMWay.Create(I);
      A.NodeRefs := [Int64(I-3),I-2,I-1,I,I-3];
      A.Tags.Add('building','yes'); Result.AddWay(A);
      Inc(X,Step)
    end;
    Inc(Y,Step)
  end
end;

function Source(Shift, Width: Integer; Slope: Single; Roofs: Boolean): THeightmap;
var X,Y: Integer;
begin
  Result := THeightmap.Create(Width,H,TLatLonBox.Make(0,Shift*Deg,H*Deg,(Shift+Width)*Deg));
  for Y := 0 to H-1 do
    for X := 0 to Width-1 do
    begin
      Result[X,Y] := 12.0 + Slope * (X + Shift);
      if Roofs and ((X + Shift) mod 8 < 5) and (Y mod 9 < 5) then
        Result[X,Y] := Result[X,Y] + 18.0
    end
end;

procedure RelationRoof;
var A: THeightmap; D: TOSMDataset; B: TOSMWay; Rel:TOSMRelation;
    X,Y:Integer;
  procedure Corner(I,U,V:Integer);
  begin
    D.AddNode(TOSMNode.Create(I,TLatLon.Make((H-V-0.5)*Deg,(U+0.5)*Deg)))
  end;
begin
  D:=TOSMDataset.Create;
  A:=Source(0,W,0,False);
  try
    Corner(1,65,41);Corner(2,79,41);Corner(3,79,55);Corner(4,65,55);
    B:=TOSMWay.Create(22);B.NodeRefs:=[Int64(1),2,3,4,1];D.AddWay(B);
    Rel:=TOSMRelation.Create(33);Rel.Tags.Add('type','multipolygon');
    Rel.Tags.Add('building','yes');SetLength(Rel.Members,1);
    Rel.Members[0].Kind:=omkWay;Rel.Members[0].Role:='outer';Rel.Members[0].Ref:=22;
    D.AddRelation(Rel);
    for X:=65 to 79 do for Y:=41 to 55 do A[X,Y]:=42;
    Check(ConditionUrbanHeights(A,D,111320)>0,'missing exterior of relation');
    Check(A[72,48]<16,'roof of multipolygon became a hill')
  finally D.Free;A.Free end
end;

{ One dense quarter on a planar slope in two overlapping source DEMs.
  Outside the OSM halo only the already-available source heights are used. }
procedure WholeBlocks;
var
  Full,Neighbour:THeightmap;
  D:TOSMDataset;
  X,Y:Integer;
  function Elevation(X,Y:Integer):Single;
  begin
    Result:=15+0.38*X;
    if (X>=56) and (X<=92) and (Y>=28) and (Y<=72) then
      Result:=Result+18+4*((X div 4+Y div 5) mod 2)
  end;
  function Patch(X0:Integer):THeightmap;
  var U,V:Integer;
  begin
    Result:=THeightmap.Create(320,288,TLatLonBox.Make(-96*Deg,X0*Deg,192*Deg,(X0+320)*Deg));
    for V:=0 to 287 do for U:=0 to 319 do
      Result[U,V]:=Elevation(U+X0,V-96);
    Check(ConditionUrbanHeights(Result,D,111320,96)>0,'dense quarter ignored')
  end;
begin
  D:=Data(4);Full:=nil;Neighbour:=nil;
  try
    Full:=Patch(-96);Neighbour:=Patch(-48);
    for X:=58 to 90 do for Y:=34 to 62 do begin
      Check(Abs(Full[96+X,96+Y]-Neighbour[48+X,96+Y])<0.0001,'full DEM seam');
      Check(Abs(Full[96+X,96+Y]-(15+0.38*X))<5.0,'whole block became a hill or slope lost')
    end;
    Check(Full[96+90,96+48]-Full[96+58,96+48]>7.5,'legitimate grade flattened')
  finally Neighbour.Free;Full.Free;D.Free end;
end;

procedure Test;
var A, B: THeightmap;
    City, Village: TOSMDataset;
    X,Y, Count: Integer;
begin
  City := Data(4); Village := Data(30);
  try
    A := Source(0,W,0.6,False);
    try
      Check(ConditionUrbanHeights(A,City,111320) = 0,'clean slope changed')
    finally A.Free end;
    A := Source(0,W,0,True);
    B := Source(0,W,0,True);
    try
      ConditionUrbanHeights(A,Village,111320);
      for X := 24 to W-25 do for Y := 24 to H-25 do
        Check(A[X,Y] = B[X,Y],'sparse settlement changed')
    finally A.Free; B.Free end;
    A := Source(0,W,2.4,True);
    B := Source(0,W,2.4,True);
    try
      ConditionUrbanHeights(A,City,111320);
      for X := 24 to W-25 do for Y := 24 to H-25 do
        Check(A[X,Y] = B[X,Y],'steep hillside changed')
    finally A.Free; B.Free end;
    A := Source(0,W,0,True);
    B := Source(32,W-64,0,True);
    try
      Count := ConditionUrbanHeights(A,City,111320);
      Check(Count > 3000,'roof signal not found');
      ConditionUrbanHeights(B,City,111320);
      for X := 22 to B.Width-23 do for Y := 22 to H-23 do
      begin
        Check(Abs(A[X+32,Y] - B[X,Y]) < 0.0001,'overlapping blocks do not match');
        Check(Abs(B[X,Y] - 12) < 1.0,'roofs still dominate street')
      end
    finally A.Free; B.Free end
  finally City.Free; Village.Free end
end;

begin
  Test;RelationRoof;WholeBlocks;
  WriteLn('PASS urban DEM, ramp, isolated buildings, steep hillside, overlap')
end.

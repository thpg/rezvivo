unit GameDogRoute;

{$mode objfpc}{$H+}

interface

uses CastleVectors, Osm3dVergeObjects;

type
  { Local copies only. Never keep a pointer into a streamed tile. }
  TDogVicinity = record
    Valid: Boolean;
    At: TVector3;
    Objects: TVergeDiscs;
  end;

procedure RefreshVicinity(var Region: TDogVicinity; Query: TVergeQuery;
  const Point: TVector3);
function DogRunIn(Distance: Single): Single;
function DogRunMargin(const Region: TDogVicinity; const Edge,Forward,Outward: TVector3;
  Distance: Single): Single;
function DogRouteClear(const Region: TDogVicinity; const A,B: TVector3;
  out Distance: Single): Boolean;
function HandlerClearance(const Region: TDogVicinity; const Handler,Forward,Right: TVector3;
  Width: Single): Single;

implementation

uses Math;

procedure RefreshVicinity(var Region: TDogVicinity; Query: TVergeQuery;
  const Point: TVector3);
begin
  if not Assigned(Query) then begin
    Region:=Default(TDogVicinity);
    Exit;
  end;
  if Region.Valid and (Sqr(Region.At.X-Point.X)+Sqr(Region.At.Z-Point.Z)<Sqr(4.0)) then Exit;
  Region.Objects:=Query(Point,15.0);
  Region.At:=Point;
  Region.Valid:=True;
end;

function DogRunIn(Distance: Single): Single;
begin
  Result:=0.72+2.25*Sqr(1-EnsureRange(Distance/9.3,0,1));
end;

function Step(X: Single): Single; inline;
begin
  X:=EnsureRange(X,0,1);
  Result:=Sqr(X)*(3-2*X);
end;

function DogRunMargin(const Region: TDogVicinity; const Edge,Forward,Outward: TVector3;
  Distance: Single): Single;
var
  I: Integer;
  P: TVector4;
  D: TVector3;
  Ahead,Gap,Radius,Extra,Lead: Single;
begin
  { Estimate where each trunk meets the nominal diagonal, so the
    excursion starts before a sprinting dog reaches the obstacle.
    Take the envelope of neighbouring detours instead of adding them. }
  Extra:=0;
  for I:=0 to High(Region.Objects) do begin
    P:=Region.Objects[I];
    if Abs(P.Y-Edge.Y)>2.24 then Continue;
    D:=Vector3(P.X-Edge.X,0,P.Z-Edge.Z);
    Ahead:=TVector3.DotProduct(D,Forward);
    Radius:=P.W+0.44;
    Lead:=4.6+1.6*Radius;
    if Abs(Ahead)>=Lead then Continue;
    Gap:=TVector3.DotProduct(D,Outward)-DogRunIn(Distance+Ahead);
    if (Gap<=-Radius) or (Gap>=Radius+0.52) then Continue;
    Extra:=Max(Extra,(Gap+Radius)*Step(1-Max(0.0,Abs(Ahead)-Radius)/(Lead-Radius)));
  end;
  Result:=DogRunIn(Distance)+Extra;
end;

function DogRouteClear(const Region: TDogVicinity; const A,B: TVector3;
  out Distance: Single): Boolean;
var
  I: Integer;
  P: TVector4;
  DX,DZ,Length2,X,Z,F,D: Single;
begin
  { Validate the swept segment as well as both stations. A narrow
    pole can lie halfway between two otherwise safe samples. }
  Distance:=1000;
  DX:=B.X-A.X;
  DZ:=B.Z-A.Z;
  Length2:=Max(1e-8,Sqr(DX)+Sqr(DZ));
  for I:=0 to High(Region.Objects) do begin
    P:=Region.Objects[I];
    X:=P.X-A.X;
    Z:=P.Z-A.Z;
    if (Abs(X)>Abs(DX)+P.W+3) or (Abs(Z)>Abs(DZ)+P.W+3) then Continue;
    F:=EnsureRange((X*DX+Z*DZ)/Length2,0,1);
    if Abs(P.Y-(A.Y+F*(B.Y-A.Y)))>1.55 then Continue;
    D:=Sqr(X-F*DX)+Sqr(Z-F*DZ);
    if D<Sqr(P.W+Distance) then Distance:=Sqrt(D)-P.W;
    if Distance<0.24 then Exit(False);
  end;
  Result:=True;
end;

function HandlerClearance(const Region: TDogVicinity; const Handler,Forward,Right: TVector3;
  Width: Single): Single;
var I: Integer; P: TVector4; D: TVector3; Across,Ahead,Room,Factor: Single;
begin
  Result:=Width;
  for I:=0 to High(Region.Objects) do begin
    P:=Region.Objects[I];
    if Abs(P.Y-Handler.Y)>1.55 then Continue;
    D:=Vector3(P.X-Handler.X,0,P.Z-Handler.Z);
    Ahead:=TVector3.DotProduct(D,Forward);
    if (Ahead< -1.5-P.W) or (Ahead>4.6+P.W) then Continue;
    Across:=TVector3.DotProduct(D,Right);
    if (Across<0.04) or (Across>Width+P.W+0.39) then Continue;
    { File in front of the handler when a post narrows the walk.
      Pass slightly inside the walking line for a trunk right at the
      shoulder. Remaining on the outer side would clip the head. }
    Room:=Max(-0.26,Across-P.W-0.39);
    Factor:=Step((4.6+P.W-Ahead)/1.85)*Step((Ahead+P.W+1.50)/1.15);
    Result:=Min(Result,Width+(Room-Width)*Factor);
  end;
end;

end.

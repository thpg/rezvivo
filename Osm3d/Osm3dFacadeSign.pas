unit Osm3dFacadeSign;

{$mode objfpc}{$H+}

{ Place a rectangular address panel on the visible surface of a facade.
  This runs only during tile generation, and only on authored elevations. }
interface

uses Math, Osm3dArchitecture;

type
  TFacadeSign = record
    X,Y,W,H:Single; { wall-space centre and full outside dimensions }
  end;

function FitFacadeSign(const Face:TArchFacade; WallHeight:Single;
  var Sign:TFacadeSign):Boolean;

implementation

type
  TExclusion = record
    Left,Bottom,Right,Top:Single;
  end;

function FitFacadeSign(const Face:TArchFacade; WallHeight:Single;
  var Sign:TFacadeSign):Boolean;
const
  Clearance=0.055;
  EdgeMargin=0.125;
var
  Obstacles:array of TExclusion;
  Count,I,J,Level:Integer;
  O:TArchOpening;
  C:TArchComponent;
  X,Y,W,H,Cost,BestCost,Scale,MinX,MinY,MaxX,MaxY,WallWidth:Single;
  Best:TFacadeSign;
  procedure Exclude(const CX,Y0,Width,Height:Single);
  var K:Integer;
  begin
    if (Y0>WallHeight) or (Y0+Height<0) or (Width<=0) or (Height<=0) then Exit;
    if Count=Length(Obstacles) then SetLength(Obstacles,Count*2+16);
    K:=Count;
    while (K>0) and (Obstacles[K-1].Bottom>Y0-Clearance) do begin
      Obstacles[K]:=Obstacles[K-1];Dec(K)
    end;
    with Obstacles[K] do begin
      Left:=CX-Width*0.5-Clearance;Right:=CX+Width*0.5+Clearance;
      Bottom:=Y0-Clearance;Top:=Y0+Height+Clearance;
    end;
    Inc(Count);
  end;
  procedure Consider(const CX,Lo,Hi:Single);
  var CY,Score:Single;
  begin
    if Hi<Lo then Exit;
    CY:=EnsureRange(Sign.Y,Lo,Hi);
    Score:=Cost+0.80*Abs(CX-Sign.X)+Abs(CY-Sign.Y);
    if Score>=BestCost then Exit;
    BestCost:=Score;Best.X:=CX;Best.Y:=CY;Best.W:=2*W;Best.H:=2*H;
  end;
  procedure AtX(const CX:Single);
  var K:Integer;Bottom:Single;
  begin
    if (CX<MinX) or (CX>MaxX) or
       (Cost+0.80*Abs(CX-Sign.X)>=BestCost) then Exit;
    { For a fixed X, subtract a sorted union of vertical intervals.
      Test the closest feasible centre in each remaining interval. }
    Bottom:=MinY;
    for K:=0 to Count-1 do begin
      if Obstacles[K].Bottom-H>=MaxY then Break;
      if (CX+W<=Obstacles[K].Left+0.0001) or
         (CX-W>=Obstacles[K].Right-0.0001) then Continue;
      Consider(CX,Bottom,Obstacles[K].Bottom-H);
      Bottom:=Max(Bottom,Obstacles[K].Top+H);
      if Bottom>MaxY then Exit;
    end;
    Consider(CX,Bottom,MaxY);
  end;
begin
  Result:=False;
  WallWidth:=Face.LengthM;
  if (Sign.W<=0) or (Sign.H<=0) or (WallWidth<=0.3) then Exit;
  Count:=0;Obstacles:=nil;
  for I:=0 to High(Face.Openings) do begin
    O:=Face.Openings[I];
    { Include the frame and projecting sill, and the light beside a door. }
    Exclude(O.X,O.Y-Max(0.055,O.FrameWidth),O.W+2*O.FrameWidth+0.08,
      O.H+Max(0.055,O.FrameWidth)+O.FrameWidth);
    if O.Door then Exclude(O.X+O.W*0.5+O.FrameWidth+0.19,O.Y+Min(O.H-0.18,2.4)-0.25,0.29,0.51);
  end;
  for I:=0 to High(Face.Components) do begin
    C:=Face.Components[I];
    if C.Z+C.D+Face.Inset<0 then Continue;
    Y:=C.Y;
    if C.Anchor<>0 then Y:=Y+WallHeight;
    for J:=0 to C.Count-1 do begin
      X:=C.X+J*C.Step;
      Exclude(X,Y,C.W,C.H);
    end;
  end;
  BestCost:=1e20;
  for Level:=0 to 5 do begin
    Scale:=1.0-0.10*Level;
    Cost:=(1-Scale)*3.1;
    if Cost>=BestCost then Break;
    W:=Sign.W*0.5*Scale;H:=Sign.H*0.5*Scale;
    MinX:=EdgeMargin+W;MaxX:=WallWidth-EdgeMargin-W;
    MinY:=1.40+H;MaxY:=Min(WallHeight-EdgeMargin,6.0)-H;
    if (MinX>MaxX) or (MinY>MaxY) then Continue;
    { Feasibility only changes at the sides of an expanded obstacle. }
    AtX(EnsureRange(Sign.X,MinX,MaxX));
    for I:=0 to Count-1 do begin
      if BestCost<=Cost then Break;
      AtX(Obstacles[I].Left-W);
      AtX(Obstacles[I].Right+W);
    end;
  end;
  Result:=BestCost<1e19;
  if Result then Sign:=Best;
end;

end.

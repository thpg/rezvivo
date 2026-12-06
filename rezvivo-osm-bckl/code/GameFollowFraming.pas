{ Screen-space composition for the road-facing rear camera. The UI stays
  fixed; the lens leaves a visible band for the road and distant traffic.
  Pure geometry: no scene queries, allocations or temporal state. }
unit GameFollowFraming;
{$mode objfpc}{$H+}
interface
uses CastleVectors;
type
  TFollowFrame = record
    Direction, Right, Up, RetreatAxis: TVector3;
    TanSide, TanTop, TanBottom, CenterY, DepthStep, HeightStep: Single;
  end;
function FollowFrame(const Direction:TVector3;const Fov:TVector2;
  HudBottom, RoadPitchDeg:Single):TFollowFrame;
function FollowPointsRetreat(const Frame:TFollowFrame;const Position:TVector3;
  const Points:array of TVector3):Single;
function FollowSphereRetreat(const Frame:TFollowFrame;const Position,Center:TVector3;
  Radius:Single):Single;

implementation
uses Math;

function FollowFrame(const Direction:TVector3;const Fov:TVector2;
  HudBottom, RoadPitchDeg:Single):TFollowFrame;
var Heading:TVector3;Pitch,MinPitch,TanVertical,Top,Horizon,LevelY:Single;
begin
  TanVertical:=Tan(EnsureRange(Fov.Y,0.01,Pi*0.95)*0.5);
  HudBottom:=EnsureRange(HudBottom,0.0,0.80);
  Top:=Max(0.075,HudBottom+0.035);
  Horizon:=Max(0.32,HudBottom+0.10);
  { Preserve both the level horizon and the uphill road's vanishing point.
    Ten percent below the panel leaves room above the road for distant cars.
    A downhill road must not make the camera look down past the horizon. }
  MinPitch:=Max(0.0,DegToRad(EnsureRange(RoadPitchDeg,-60.0,60.0)))-
    ArcTan((1-2*Horizon)*TanVertical);
  Heading:=Vector3(Direction.X,0,Direction.Z);
  Pitch:=ArcTan2(Direction.Y,Heading.Length);
  if Heading.LengthSqr<0.000001 then Heading:=Vector3(0,0,1)
  else Heading:=Heading.Normalize;
  Pitch:=Min(Pi*0.48,Max(Pitch,MinPitch));
  Result.Direction:=Heading*Cos(Pitch)+Vector3(0,Sin(Pitch),0);
  Result.Right:=TVector3.CrossProduct(Result.Direction,Vector3(0,1,0)).Normalize;
  Result.Up:=TVector3.CrossProduct(Result.Right,Result.Direction).Normalize;
  Result.TanSide:=Tan(EnsureRange(Fov.X,0.01,Pi*0.95)*0.5)*0.85;
  Result.TanTop:=(1-2*Top)*TanVertical;
  Result.TanBottom:=0.85*TanVertical;
  Result.CenterY:=(Result.TanTop-Result.TanBottom)*0.5;
  { Keep the lens at the selected terrain/safety height when pulling back.
    Retreating along a downward optical axis also RAISES the lens, demanding
    yet another pullback to fit the wheels and needlessly shrinking a rider.
    A level retreat converges at the horizon we have already made visible. }
  LevelY:=-Tan(Pitch);
  if(LevelY<Result.TanTop-0.02)and(LevelY>-Result.TanBottom+0.02)then
    Result.RetreatAxis:=-Heading
  else
    { An extreme upward view can put the level horizon below the usable
      frame. In that case converge at its centre, including tall HUD grids. }
    Result.RetreatAxis:=-Result.Direction-Result.Up*Result.CenterY;
  Result.DepthStep:=-TVector3.DotProduct(Result.RetreatAxis,Result.Direction);
  Result.HeightStep:=-TVector3.DotProduct(Result.RetreatAxis,Result.Up);
end;

function FollowPointsRetreat(const Frame:TFollowFrame;const Position:TVector3;
  const Points:array of TVector3):Single;
var I:Integer;V:TVector3;Z,X,Y:Single;
begin
  Result:=0;
  for I:=0 to High(Points) do begin
    V:=Points[I]-Position;
    Z:=TVector3.DotProduct(V,Frame.Direction);
    X:=TVector3.DotProduct(V,Frame.Right);
    Y:=TVector3.DotProduct(V,Frame.Up);
    Result:=Max(Result,(0.15-Z)/Frame.DepthStep);
    Result:=Max(Result,(Abs(X)/Frame.TanSide-Z)/Frame.DepthStep);
    Result:=Max(Result,(Y-Z*Frame.TanTop)/
      (Frame.DepthStep*Frame.TanTop-Frame.HeightStep));
    Result:=Max(Result,(-Y-Z*Frame.TanBottom)/
      (Frame.DepthStep*Frame.TanBottom+Frame.HeightStep));
  end;
end;

function FollowSphereRetreat(const Frame:TFollowFrame;const Position,Center:TVector3;
  Radius:Single):Single;
var V:TVector3;Z,X,Y:Single;
begin
  V:=Center-Position;Radius:=Max(0.0,Radius);
  Z:=TVector3.DotProduct(V,Frame.Direction);
  X:=TVector3.DotProduct(V,Frame.Right);
  Y:=TVector3.DotProduct(V,Frame.Up);
  Result:=Max(0.0,(0.15+Radius-Z)/Frame.DepthStep);
  Result:=Max(Result,((Abs(X)+Radius*Sqrt(1+Sqr(Frame.TanSide)))/Frame.TanSide-Z)/Frame.DepthStep);
  Result:=Max(Result,(Y+Radius*Sqrt(1+Sqr(Frame.TanTop))-Z*Frame.TanTop)/
    (Frame.DepthStep*Frame.TanTop-Frame.HeightStep));
  Result:=Max(Result,(-Y+Radius*Sqrt(1+Sqr(Frame.TanBottom))-Z*Frame.TanBottom)/
    (Frame.DepthStep*Frame.TanBottom+Frame.HeightStep));
end;
end.

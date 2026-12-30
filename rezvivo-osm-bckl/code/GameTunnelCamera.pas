unit GameTunnelCamera;
{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dTravelRoads;
const
  TunnelCameraRadius = 46.0;

{ Subject is the contact point on the lower road. Only the first Count
  entries of Roads are live. Leave an unconstrained pose bit-for-bit alone. }
function FitTunnelCamera(const Roads:TTunnelPassages; Count:Integer;
  const Subject,Forward:TVector3; var Eye,Direction,Up:TVector3):Boolean;

implementation
uses Math, Osm3dVehicleData, Osm3dGeomTunnels;

const
  FullAt = 12.0;    { room for a trailing lens and the lip of the portal }
  FadeAt = 40.0;
  Reach = 7.5;
  TunnelFlags = TRAFFIC_TUNNEL or TRAFFIC_HEIGHT_VALID;
type
  TSection = record
    Axis,Side,Foot:TVector3;
    Across,Gap,HalfWidth,Run:Single;
  end;

function SectionAt(const Passage:TTunnelPassage;const P:TVector3;out S:TSection):Boolean;
var D:TVector3;L,T,F:Single;
begin
  Result:=False;
  if (Passage.Road.Width<1.6) or
     (Passage.Road.Traffic.Flags and TRAFFIC_HEIGHT_VALID=0) or
     ((Passage.AtA=Passage.AtB) and ((Passage.Road.Traffic.Flags and TunnelFlags)<>TunnelFlags)) then Exit;
  D:=Passage.Road.B-Passage.Road.A;L:=Hypot(D.X,D.Z);
  if (L<0.05) or IsNan(D.Y) or IsInfinite(D.Y) then Exit;
  S.Axis:=Vector3(D.X/L,0,D.Z/L);
  S.Side:=Vector3(-S.Axis.Z,0,S.Axis.X);
  T:=TVector3.DotProduct(P-Passage.Road.A,S.Axis);
  F:=EnsureRange(T,0,L);
  S.Gap:=Abs(T-F);
  S.Foot:=Passage.Road.A+S.Axis*T;
  S.Foot.Y:=Passage.Road.A.Y+D.Y*(F/L);
  S.Across:=TVector3.DotProduct(P-Passage.Road.A,S.Side);
  S.HalfWidth:=0.5*Passage.Road.Width;
  if Passage.AtA=Passage.AtB then S.Run:=S.Gap
  else S.Run:=Passage.AtA+(Passage.AtB-Passage.AtA)*(F/L)+S.Gap;
  Result:=True
end;

function Joined(const A,B:TTravelRoad):Boolean;
begin
  Result:=((A.WayId<>0) and (A.WayId=B.WayId)) or
    ((A.Traffic.NodeA<>0) and ((A.Traffic.NodeA=B.Traffic.NodeA) or (A.Traffic.NodeA=B.Traffic.NodeB))) or
    ((A.Traffic.NodeB<>0) and ((A.Traffic.NodeB=B.Traffic.NodeA) or (A.Traffic.NodeB=B.Traffic.NodeB)))
end;

function Fade(X:Single):Single;inline;
begin
  X:=EnsureRange(X,0,1);
  Result:=X*X*(3-2*X)
end;

function SafeHalf(W:Single):Single;inline;
begin
  { Keep the near plane inside the kerb, service ledge and side piers. }
  Result:=Max(0.25,W-Min(0.92,0.44*W))
end;

function FitTunnelCamera(const Roads:TTunnelPassages; Count:Integer;
  const Subject,Forward:TVector3; var Eye,Direction,Up:TVector3):Boolean;
var
  I,Chosen:Integer;
  S,T,Base:TSection;
  Score,Best,DeltaY,Align,Mix,SideMix,MaxY,MinY,Limit,RangeXZ,Depth,RunOut:Single;
  Goal,Offset,Focus,D,U:TVector3;
  TrackFocus:Boolean;

  { At a bend follow the same bore into the neighbouring segment. A
    separate carriageway past a partition must never capture the eye. }
  procedure Locate(const P:TVector3;out Sec:TSection);
  var K:Integer;A:TSection;Rank,Nearest:Single;
  begin
    SectionAt(Roads[Chosen],P,Sec);
    if Sec.Gap<0.001 then Exit;
    Nearest:=Sqr(Sec.Gap)+Sqr(Sec.Across);
    for K:=0 to Count-1 do begin
      if (K=Chosen) or not Joined(Roads[Chosen].Road,Roads[K].Road) or
         not SectionAt(Roads[K],P,A) or (Abs(A.Foot.Y-Base.Foot.Y)>2.0) then Continue;
      Rank:=Sqr(A.Gap)+Sqr(A.Across);
      if Rank<Nearest then begin Nearest:=Rank;Sec:=A end
    end
  end;

begin
  Result:=False;Count:=Min(Count,Length(Roads));
  Chosen:=-1;Best:=1e20;
  for I:=0 to Count-1 do begin
    if not SectionAt(Roads[I],Subject,S) or (S.Gap>=FadeAt) then Continue;
    if (Roads[I].AtA<>Roads[I].AtB) and ((S.Gap>3) or (S.Run>=TunnelApproachReach)) then Continue;
    if Abs(S.Across)>S.HalfWidth+0.35+0.075*S.Gap then Continue;
    DeltaY:=Abs(Subject.Y-S.Foot.Y);
    if DeltaY>Min(4.40,1.55+0.105*S.Gap) then Continue;
    Align:=Abs(TVector3.DotProduct(S.Axis,Forward));
    if (S.Run>3) and (Align<0.54) then Continue;
    Score:=Sqr(S.Gap)+Sqr(S.Across)+4*Sqr(DeltaY);
    if Score<Best then begin Best:=Score;Chosen:=I;Base:=S end
  end;
  if Chosen<0 then Exit;
  { Spatial blending works in reverse, after a seek, on a paused frame and
    when a second local rider is selected. There is no delayed release. }
  Mix:=Fade((FadeAt-Base.Run)/(FadeAt-FullAt));
  SideMix:=Mix;
  { Open ramp walls can extend far beyond the roof. An overhead camera
    may rise first, while a lateral shot stays on the rider's side. }
  if Roads[Chosen].AtA<>Roads[Chosen].AtB then begin
    { A fork or a temporarily missing tile can truncate the cut. In
      that case start the lateral move at its actual outer end. }
    RunOut:=Min(TunnelApproachReach,Roads[Chosen].Reach);
    SideMix:=Max(Mix,Fade((RunOut-Base.Run)/TunnelApproachBlend));
  end;
  Offset:=Eye-Subject;RangeXZ:=Hypot(Offset.X,Offset.Z);
  Goal:=Eye;
  if RangeXZ>Reach then begin
    Goal.X:=Subject.X+Offset.X*(Reach/RangeXZ);
    Goal.Z:=Subject.Z+Offset.Z*(Reach/RangeXZ)
  end;
  Locate(Goal,S);
  Limit:=SafeHalf(S.HalfWidth);
  Goal:=Goal+S.Side*(EnsureRange(S.Across,-Limit,Limit)-S.Across);
  { A chord can clip the inner corner of a short curved bore even with
    both endpoints inside it. Shorten it before reaching the wall. }
  if (Base.Gap<0.01) and (S.Gap<0.01) and (Abs(Base.Across)<SafeHalf(Base.HalfWidth)) then
    for I:=1 to 3 do begin
      Locate(Subject+(Goal-Subject)*(I*0.25),T);
      if Abs(T.Across)>SafeHalf(T.HalfWidth)+0.10 then begin
        Goal.X:=Subject.X+(Goal.X-Subject.X)*((I-0.25)*0.25);
        Goal.Z:=Subject.Z+(Goal.Z-Subject.Z)*((I-0.25)*0.25);
        Locate(Goal,S);Break
      end
    end;
  { On an open ramp the grade rises on either side of the last measured
    section. Use conservative clearance in a narrow private driveway,
    whose custom ceiling is absent from old TRAF data. }
  MinY:=Max(S.Foot.Y,Subject.Y-0.55)+0.46;
  if S.HalfWidth<=2.60 then MaxY:=S.Foot.Y+1.66
  else MaxY:=S.Foot.Y+TUNNEL_CLEAR_HEIGHT_M-1.10;
  if S.Gap>TUNNEL_DECK_OVERLAP_M then begin
    DeltaY:=Max(0.0,Subject.Y-Base.Foot.Y);
    MinY:=Max(MinY,Subject.Y+0.46);
    MaxY+=Min(DeltaY,0.10*(S.Gap-TUNNEL_DECK_OVERLAP_M))
  end;
  Goal.Y:=EnsureRange(Eye.Y,MinY,Max(MinY,MaxY));
  if (Goal-Eye).LengthSqr<1e-8 then Exit;

  { Preserve a close follow shot's focus point and the up axis of a
    plan view. Reframe the rider when the subject of a distant view
    passes behind a wall. Never feed two parallel axes to the viewport. }
  Focus:=Subject+Vector3(0,1.08,0);
  Depth:=TVector3.DotProduct(Focus-Eye,Direction);
  TrackFocus:=(Depth>0.15) and ((Eye+Direction*Depth-Focus).LengthSqr<1.1);
  if TrackFocus then Focus:=Eye+Direction*Depth;
  Goal.X:=Eye.X+(Goal.X-Eye.X)*SideMix;
  Goal.Z:=Eye.Z+(Goal.Z-Eye.Z)*SideMix;
  Goal.Y:=Eye.Y+(Goal.Y-Eye.Y)*Mix;
  if (Goal-Eye).LengthSqr<1e-8 then Exit;
  D:=Focus-Goal;
  if D.LengthSqr<0.03 then D:=Direction else D:=D.Normalize;
  if not TrackFocus then begin
    D:=Direction*(1-SideMix)+D*SideMix;
    if D.LengthSqr<0.0001 then D:=Direction else D:=D.Normalize
  end;
  U:=Up-D*TVector3.DotProduct(Up,D);
  if U.LengthSqr<0.0001 then begin
    if Abs(D.Y)<0.95 then U:=Vector3(0,1,0) else U:=Base.Axis;
    U:=U-D*TVector3.DotProduct(U,D)
  end;
  Eye:=Goal;Direction:=D;Up:=U.Normalize;
  Result:=True
end;

end.

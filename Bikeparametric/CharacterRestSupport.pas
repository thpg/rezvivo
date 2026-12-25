unit CharacterRestSupport;
{$mode objfpc}{$H+}
{ Pose contacts for seated people. The fitting pass reads the real garment
  once. A worker only needs these local samples and its current skeleton. }
interface
uses TripoRig;

type TForearmCover=(fcSkin,fcSweatshirt,fcOuterwear);

procedure BindRestSupport(R:TTripoRig;SeatFirst,SeatCount,LegFirst,LegCount:Integer;Cover:TForearmCover);
function SeatedCorrection(R:TTripoRig;Scale,HipY,GroundX,GroundZ:Single):Single;
procedure RestForearm(R:TTripoRig;const Shoulder,Knee,Side,Forward:TTripoVec3;
  Sign,Scale,Upper,Lower,Load:Single;var Wrist,Elbow:TTripoVec3);
procedure CradleKnee(const Knee,Ankle,Side,Forward:TTripoVec3;
  Sign,Load:Single;var Wrist,Elbow,Direction,Palm:TTripoVec3);
implementation
uses Math;

const KneeCells=8;

procedure BindRestSupport(R:TTripoRig;SeatFirst,SeatCount,LegFirst,LegCount:Integer;Cover:TForearmCover);
var I,J,H,N,Leg,Cell,X,Y:Integer;Hip:TTripoMat4;P,K:TTripoVec3;S:Single;
    Grid:array[0..1,0..KneeCells*KneeCells-1] of Integer;
    Center:array[0..1] of TTripoVec3;

  procedure AddPoint(var Patch:TSupportPatch;Index:Integer;Flex:Single);
  begin
    if N=Length(Patch) then SetLength(Patch,N+64);
    Patch[N].P:=R.Positions[Index];Patch[N].Joints:=R.Joints[Index];
    Patch[N].Weights:=R.Weights[Index];Patch[N].Flex:=Flex;
    Inc(N);
  end;

begin
  R.RestSupport:=Default(TRestSupport);
  if (SeatCount<=0) or (SeatFirst<0) or (SeatFirst>R.VertexCount-SeatCount) then Exit;
  H:=R.JointIndexByName('Pelvis');
  if H<0 then Exit;
  { Points and inverse binds are both in the original skin space.
    Keep the curved seat below the hip, including the side that
    takes the weight on a bank. Omit the swinging leg panels. }
  Hip:=Mat4Inverse(R.NativeInvBind[H]);S:=Abs(Hip[13]);
  N:=0;
  for I:=SeatFirst to SeatFirst+SeatCount-1 do begin
    P:=R.Positions[I];
    if (P.Y<Hip[13]-0.15*S) or (P.Y>Hip[13]-0.036*S) or
       (P.Z>Hip[14]-0.025*S) or (Abs(P.X-Hip[12])>0.17*S) then Continue;
    for J:=0 to 3 do
      if (R.Joints[I][J]=H) and (R.Weights[I][J]>=0.24) then begin
        AddPoint(R.RestSupport.Seat,I,1-R.Weights[I][J]);
        Break;
      end;
  end;
  SetLength(R.RestSupport.Seat,N);
  if (N=0) or (S<0.01) then Exit;
  { Radial ease measured at mid-forearm on the fitted garments.
    The shell of a jacket extends farther out than a knit cuff. }
  case Cover of
    fcSweatshirt:R.RestSupport.Sleeve:=0.0095;
    fcOuterwear:R.RestSupport.Sleeve:=0.0155;
  end;
  if LegCount=0 then begin
    LegFirst:=SeatFirst;LegCount:=SeatCount;
    R.RestSupport.LegCloth:=0.003;
  end;
  if (LegCount<0) or (LegFirst<0) or (LegFirst>R.VertexCount-LegCount) then Exit;
  { The front contour of a trouser knee differs from a bare knee.
    Sample the actual panel and keep its outer envelope in bind space. }
  FillChar(Grid,SizeOf(Grid),255);
  for Leg:=0 to 1 do begin
    if Leg=0 then J:=R.JointIndexByName('L_Calf') else J:=R.JointIndexByName('R_Calf');
    if J<0 then Exit;
    Hip:=Mat4Inverse(R.NativeInvBind[J]);
    Center[Leg]:=V3(Hip[12],Hip[13],Hip[14]);
  end;
  for I:=LegFirst to LegFirst+LegCount-1 do begin
    P:=R.Positions[I];Leg:=Ord(P.X<0);K:=V3Sub(P,Center[Leg]);
    if (Abs(K.X)>=0.080*S) or (K.Y< -0.084*S) or (K.Y>=0.076*S) or (K.Z<0.020*S) then Continue;
    X:=Trunc((K.X/S+0.080)*(KneeCells/0.16));
    Y:=Trunc((K.Y/S+0.084)*(KneeCells/0.16));
    Cell:=Min(KneeCells-1,X)+KneeCells*Min(KneeCells-1,Y);
    J:=Grid[Leg,Cell];
    if (J<0) or (R.Positions[J].Z<P.Z) then Grid[Leg,Cell]:=I;
  end;
  for Leg:=0 to 1 do begin
    N:=0;
    for I in Grid[Leg] do
      if I>=0 then AddPoint(R.RestSupport.Knees[Leg],I,0);
    SetLength(R.RestSupport.Knees[Leg],N);
  end;
end;

function PosedPoint(R:TTripoRig;const Sample:TSupportPoint):TTripoVec3;
var J:Integer;W:Single;P:TTripoVec3;
begin
  Result:=V3(0,0,0);
  for J:=0 to 3 do begin
    W:=Sample.Weights[J];
    if W<=0 then Continue;
    P:=Mat4MulPoint(R.SkinMatrix[Sample.Joints[J]],Sample.P);
    Result:=V3Add(Result,V3Scale(P,W));
  end;
end;

function SeatedCorrection(R:TTripoRig;Scale,HipY,GroundX,GroundZ:Single):Single;
var N:Integer;Ground:TTripoVec3;D,Depth,Flex:Single;
begin
  { Project the posed cloth onto the support plane. Use the same
    blended skin as the renderer, including both thigh rotations.
    Compare against seated thickness, leaving the rise arc intact. }
  if (Length(R.RestSupport.Seat)=0) or (Scale<=0) then Exit(0);
  Ground:=V3(-GroundX,1,-GroundZ);Depth:=0;Flex:=0;
  for N:=0 to High(R.RestSupport.Seat) do begin
    D:=HipY-V3Dot(PosedPoint(R,R.RestSupport.Seat[N]),Ground);
    if D>Depth then begin Depth:=D;Flex:=R.RestSupport.Seat[N].Flex end;
  end;
  { Settling the pelvis rotates the thighs towards the fixed heels.
    Allow for the fraction of that rotation carried by the panel. }
  { A skort is fitted against the inner shorts. Its shell rests
    outside that lining. Leave one fabric layer between the two
    surfaces when the back of the skirt is supported by the ground. }
  if R.HasSkirt then Depth:=Depth+0.0016*Scale;
  Result:=EnsureRange((Depth-0.113*Scale)/(1-0.18*Flex),-0.052*Scale,0.052*Scale);
end;

procedure RestForearm(R:TTripoRig;const Shoulder,Knee,Side,Forward:TTripoVec3;
  Sign,Scale,Upper,Lower,Load:Single;var Wrist,Elbow:TTripoVec3);
var Leg,I,Step,N:Integer;Top,Radius,D,Along,Reach,Height,T,Gap,Closest,Contact:Single;
    E,W,Axis,Across,Up,Center,Fore,Delta:TTripoVec3;
    Points:array[0..KneeCells*KneeCells-1] of TTripoVec3;
begin
  Leg:=Ord(Sign<0);N:=Min(Length(Points),Length(R.RestSupport.Knees[Leg]));
  if (N=0) or (Lower<0.001) or (Upper<0.001) then Exit;
  Top:=Knee.Y-0.040;
  for I:=0 to N-1 do begin
    Points[I]:=PosedPoint(R,R.RestSupport.Knees[Leg][I]);
    Top:=Max(Top,Points[I].Y);
  end;
  { The flexor belly tapers by six millimetres along the forearm.
    Keep the fabric allowance separate from that taper. }
  Radius:=0.0365+R.RestSupport.Sleeve+R.RestSupport.LegCloth;
  W:=V3Add(Knee,V3Scale(Forward,0.121*Scale));
  D:=Min(0.119*Scale,Sign*V3Dot(W,Side)-0.098);
  W:=V3Sub(W,V3Scale(Side,Sign*D));W.Y:=Top+Radius-0.034*Scale;
  { For a fixed shoulder and wrist, all possible elbow positions
    lie on a circle. Roll the elbow on it to settle the proximal
    forearm on the rounded knee without stretching either bone. }
  Axis:=V3Sub(W,Shoulder);D:=V3Len(Axis);
  if (D<0.001) or (D>=Upper+Lower) then Exit;
  Axis:=V3Scale(Axis,1/D);
  Along:=(Sqr(Upper)-Sqr(Lower)+Sqr(D))/(2*D);
  Center:=V3Add(Shoulder,V3Scale(Axis,Along));
  Reach:=Sqrt(Max(0.0,Sqr(Upper)-Sqr(Along)));
  Across:=V3Norm(V3Cross(V3(0,1,0),Axis));Up:=V3Cross(Axis,Across);
  if Up.Y<0.1 then Exit;
  Height:=Top+Radius+0.017*Scale;
  for Step:=0 to 2 do begin
    D:=EnsureRange((Height-Center.Y)/Up.Y,-0.995*Reach,0.995*Reach);
    E:=V3Add(Center,V3Add(V3Scale(Up,D),V3Scale(Across,Sign*Sqrt(Max(0.0,Sqr(Reach)-Sqr(D))))));
    if Step=2 then Break;
    Fore:=V3Sub(W,E);Gap:=1;Contact:=0;
    for I:=0 to N-1 do begin
      Delta:=V3Sub(Points[I],E);
      T:=EnsureRange(V3Dot(Delta,Fore)/Sqr(Lower),0,1);
      Closest:=V3Len(V3Sub(Delta,V3Scale(Fore,T)))-Radius+0.006*T;
      if Closest<Gap then begin Gap:=Closest;Contact:=T end;
    end;
    Height:=Height-EnsureRange(Gap/Max(0.29,1-Contact),-0.050,0.050);
  end;
  Wrist:=V3Add(Wrist,V3Scale(V3Sub(W,Wrist),Load));
  Elbow:=V3Add(Elbow,V3Scale(V3Sub(E,Elbow),Load));
end;

procedure CradleKnee(const Knee,Ankle,Side,Forward:TTripoVec3;
  Sign,Load:Single;var Wrist,Elbow,Direction,Palm:TTripoVec3);
var Shin,Outward,Front,W,E:TTripoVec3;
begin
  { With the legs together wrap each hand around the outside of its
    own knee. Both the heel reach and the bank change the shin axis. }
  Shin:=V3Norm(V3Sub(Ankle,Knee));
  Front:=V3Norm(V3Cross(Shin,Side));Outward:=V3Scale(V3Cross(Front,Shin),Sign);
  { The curled fingertip lands about .135 m down the shin. The
    hand keeps its length when the inseam changes. }
  W:=V3Add(Knee,V3Add(V3Scale(Outward,0.095),V3Scale(Shin,0.038)));
  W:=V3Add(W,V3Scale(Front,0.051));
  E:=V3Add(Knee,V3Add(V3Scale(Side,0.178*Sign),V3Scale(Forward,-0.152)));
  E.Y:=Knee.Y-0.116;
  Direction:=V3Add(V3Scale(Outward,-0.755),V3Add(V3Scale(Shin,0.63),V3Scale(Front,0.18)));
  Palm:=V3Add(V3Scale(Outward,-0.39),V3Scale(Front,-0.92));
  { Uncurl around the shin before lifting the palm. Both support
    targets are unchanged when fully planted or fully released. }
  W:=V3Add(W,V3Scale(Front,0.013*(1-Load)));
  Wrist:=V3Add(Wrist,V3Scale(V3Sub(W,Wrist),Load));
  Elbow:=V3Add(Elbow,V3Scale(V3Sub(E,Elbow),Load));
end;
end.

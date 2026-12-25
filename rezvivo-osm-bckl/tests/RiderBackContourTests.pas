program RiderBackContourTests;
{$mode objfpc}{$H+}
{ Check the actual fitted jersey and print before animation. A joint-only
  pose test cannot detect a raised ridge already present on a straight back. }
uses SysUtils, Math, RiderTripo, TripoRig, RiderBodyParameters;

procedure Check(OK: Boolean; const Detail: string);
begin
  if not OK then raise Exception.Create(Detail);
end;

function BackDepth(Rig: TTripoRig; LowY, HighY: Single): Single;
var I: Integer; P,N: TTripoVec3;
begin
  Result:=0;
  for I:=0 to Rig.VertexCount-1 do begin
    P:=Rig.Positions[I];
    if (Abs(P.X)>0.11) or (P.Y<LowY) or (P.Y>HighY) or (P.Z>=0) then Continue;
    N:=Rig.Normals[I];
    Check(Abs(Sqr(N.X)+Sqr(N.Y)+Sqr(N.Z)-1)<0.001,'Invalid back normal');
    Result:=Max(Result,-P.Z);
  end;
  Check(Result>0,'Missing back section');
end;

procedure CheckShoulderSeam(Rig:TTripoRig);
{ The upper edge of the stock road jersey is a thin strip shared by the
  chest and sleeve. A sharp turn here used to paint a flat wedge on the
  deltoid even when the silhouette and the UV seam were intact. }
const
  ChestA=5412; ChestB=5413; SleeveA=5837; SleeveB=5838;
var Gap,Cosine:Single;
begin
  Check(Rig.VertexCount>SleeveB,'Missing jersey seam');
  Gap:=V3Len(V3Sub(Rig.Positions[ChestA],Rig.Positions[ChestB]));
  Cosine:=V3Dot(Rig.Normals[ChestA],Rig.Normals[ChestB]);
  WriteLn('jersey edge mm=',Gap*1000:0:3,' turn deg=',
    RadToDeg(ArcCos(EnsureRange(Cosine,-1.0,1.0))):0:2);
  Check((Gap>0.00005) and (Gap<0.003),'Jersey bevel width');
  Check(Cosine>0.965,'Jersey bevel normal discontinuity');
  Check((V3Dot(Rig.Normals[ChestA],Rig.Normals[SleeveA])>0.999) and
        (V3Dot(Rig.Normals[ChestB],Rig.Normals[SleeveB])>0.999),
        'Normal split at sewn sleeve seam');
end;

procedure CheckScapulae(Rig:TTripoRig);
{ Landmarks on the stock jersey, in template metres. Measure each crown
  and average the two blade-to-spine offsets because the triangulation
  places the left and right samples at slightly different distances. }
const
  InnerNeg=4475; OuterNeg=4564; InnerPos=4470; OuterPos=4726;
  SpineNeg=4444; BladeNeg=4721; SpinePos=4443; BladePos=4532;
var DropNeg,DropPos,DepthNeg,DepthPos:Single;
begin
  Check(Rig.VertexCount>OuterPos,'Missing upper jersey landmarks');
  DropNeg:=Rig.Positions[InnerNeg].Y-Rig.Positions[OuterNeg].Y;
  DropPos:=Rig.Positions[InnerPos].Y-Rig.Positions[OuterPos].Y;
  DepthNeg:=Rig.Positions[SpineNeg].Z-Rig.Positions[BladeNeg].Z;
  DepthPos:=Rig.Positions[SpinePos].Z-Rig.Positions[BladePos].Z;
  WriteLn('crown drop (mm) ',DropNeg*1000:0:2,' ',DropPos*1000:0:2,
    ' blade relief (mm) ',DepthNeg*1000:0:2,' ',DepthPos*1000:0:2);
  Check((Min(DropNeg,DropPos)>0.005) and (Max(DropNeg,DropPos)<0.016) and
    (Abs(DropNeg-DropPos)<0.002),'Flat or uneven shoulder line');
  Check((Min(DepthNeg,DepthPos)>0) and (Max(DepthNeg,DepthPos)<0.020) and
    ((DepthNeg+DepthPos)*0.5>0.004),'Scapulae missing or too prominent');
end;

function CheckProfile(Rider: TTripoRiderScene; Sex: Single): Single;
var Waist, Blades, Upper, L, R, Neck: Single; Rig: TTripoRig;
  function JointDepth(const Name: string): Single;
  var Index: Integer;
  begin
    Index:=Rig.JointIndexByName(Name);
    Check(Index>=0,Name);
    Result:=Rig.JointBindPos(Index).Z;
  end;
begin
  Rider.ApplyBodyParameters(DefaultRiderBody(Sex));
  Rig:=Rider.Rig;
  CheckShoulderSeam(Rig);
  CheckScapulae(Rig);
  { Bind-space metres on the shared template, before height scaling.
    Include the printed layer in the silhouette and allow normal changes
    of section depth between body shapes. }
  Waist:=BackDepth(Rig,1.04,1.08);
  Blades:=BackDepth(Rig,1.20,1.31);
  Upper:=BackDepth(Rig,1.335,1.365);
  L:=JointDepth('L_Upperarm');
  R:=JointDepth('R_Upperarm');
  Neck:=JointDepth('NeckTwist01');
  WriteLn('sex=',Sex:0:1,' back (mm) ',Waist*1000:0:2,' ',Blades*1000:0:2,' ',Upper*1000:0:2,
    ' shoulder/neck (mm) ',L*1000:0:2,' ',R*1000:0:2,' ',Neck*1000:0:2);
  Result:=Blades-Waist;
  Check((Result>0.010) and (Result<0.035),'Scapular projection out of range');
  Check((Upper<Blades) and (Upper>Blades-0.032),'Abrupt transition to neck');
  Check((Abs(L-R)<0.002) and (Abs((L+R)/2-Neck)<0.025),'Shoulder alignment');
end;

var Rider: TTripoRiderScene; First, Refit: Single;
begin
  Rider:=TTripoRiderScene.Create;
  try
    Check(ParamCount=1,'Expected RIDER.glb path');
    Check(Rider.LoadGlb(ParamStr(1)) and Rider.HasParametricBody,'Load RIDER.glb');
    First:=CheckProfile(Rider,0);
    CheckProfile(Rider,1);
    CheckProfile(Rider,0.5);
    Refit:=CheckProfile(Rider,0);
    Check(Abs(First-Refit)<1e-6,'Repeated fits accumulate displacement');
    WriteLn('RIDER_BACK_CONTOUR_OK');
  finally
    Rider.Free;
  end;
end.

unit GameShadowPose;
{$mode objfpc}{$H+}
interface
uses CastleVectors, BikeParametric, RiderTripo;
const
  ShadowBodyAndFrame = 17;
  ShadowWheelRadius = 0.34;
type
  TShadowSegment=record
    A,B:TVector3;
    Radius:Single;
  end;
  TShadowPose=record
    Count,WheelCount:Integer;
    Segments:array[0..ShadowBodyAndFrame-1] of TShadowSegment;
    Wheels:array[0..1] of TVector3;
  end;

{ Coordinates are local to the same parent as the model. The raster proxy
  and local lights use the same animated skeleton and frame dimensions. }
procedure ReadShadowPose(Bike:TBikeInstance; Character:TCharacterInstance; out Pose:TShadowPose;
  Compact:Boolean=False);

implementation
uses BikePedalCatamaran;
procedure ReadShadowPose(Bike:TBikeInstance; Character:TCharacterInstance; out Pose:TShadowPose;
  Compact:Boolean);
var A,B,D:TVector3;Afloat:Boolean;
  function Joint(const Name:string;out P:TVector3):Boolean;
  begin
    if Bike<>nil then Result:=Bike.RiderJointPos(Name,P)
    else Result:=Character.PosedJointParent(Name,P);
  end;
  procedure Segment(const P,Q:TVector3;R:Single);
  begin
    if (Q-P).LengthSqr<1e-6 then Exit;
    Assert(Pose.Count<Length(Pose.Segments));
    Pose.Segments[Pose.Count].A:=P;
    Pose.Segments[Pose.Count].B:=Q;
    Pose.Segments[Pose.Count].Radius:=R;
    Inc(Pose.Count);
  end;
  procedure Limb(const First,Last:string;R:Single);
  var P,Q:TVector3;
  begin
    if Joint(First,P)and Joint(Last,Q)then
      Segment(P,Q,R*Character.BodyParameters.HeightCm/180);
  end;
  procedure Frame(const First,Last:string;R:Single);
  var P,Q:TVector3;
  begin if Bike.BikeAnchor(First,P)and Bike.BikeAnchor(Last,Q)then Segment(P,Q,R) end;
  procedure Craft;
  var Fit:TCatamaranLayout;
    procedure Pontoon(const Offset:Single);
    begin
      Segment(Vector3(-1.26,0.091,Offset),Vector3(1.34,0.144,Offset),0.19);
    end;
  begin
    Pontoon(-CatamaranFloatOffset);
    Pontoon(CatamaranFloatOffset);
    if Compact then Exit;
    Fit:=Bike.CatamaranLayout;
    Segment(Vector3(-0.55,0.105,0),Fit.BarBase,0.263);
    Segment(Fit.SeatBase,Fit.Seat,0.108);
    Segment(Fit.Seat-Vector3(0.20,-0.05,0),Fit.Seat+Vector3(0.08,-0.04,0),0.142);
    Segment(Fit.BarBase,Fit.Bar,0.065);
  end;
begin
  { A bike can already have its frame and wheels while the rider asset
    is absent. Clear a previous body pose and still update the bike. }
  Pose:=Default(TShadowPose);
  Afloat:=(Bike<>nil) and Bike.OnCatamaran;
  if (Character<>nil) and Compact then begin
    { The compact light format has room for three capsules. The two
      visible floats take the place of the legs inside the cockpit. }
    Limb('Pelvis','Head',0.17);
    if not Afloat then begin
      Limb('R_Thigh','R_Foot',0.09);
      Limb('L_Thigh','L_Foot',0.09);
    end;
  end else if Character<>nil then begin
    Limb('Pelvis','Spine02',0.17);Limb('Spine02','NeckTwist01',0.18);
    Limb('R_Upperarm','R_Forearm',0.052);Limb('R_Forearm','R_Hand',0.040);
    Limb('L_Upperarm','L_Forearm',0.052);Limb('L_Forearm','L_Hand',0.040);
    Limb('R_Thigh','R_Calf',0.095);Limb('R_Calf','R_Foot',0.06);
    Limb('L_Thigh','L_Calf',0.095);Limb('L_Calf','L_Foot',0.06);
    if Joint('NeckTwist01',A)and Joint('Head',B)then begin
      D:=B-A;if D.Length>0.001 then begin D:=D.Normalize;Segment(B-D*0.03,B+D*0.18,0.10) end;
    end;
  end;
  if Afloat then Craft
  else if (Bike<>nil)and not Bike.OnFoot then begin
    if not Compact then begin
      Frame('bb','seat_tube_top',0.025);Frame('bb','head_tube_bottom',0.025);
      Frame('seat_tube_top','head_tube_top',0.022);Frame('bb','rear_axle',0.018);
      Frame('seat_tube_top','rear_axle',0.014);Frame('head_tube_bottom','front_axle',0.022);
    end;
    if Bike.BikeAnchor('rear_axle',Pose.Wheels[Pose.WheelCount]) then Inc(Pose.WheelCount);
    if Bike.BikeAnchor('front_axle',Pose.Wheels[Pose.WheelCount]) then Inc(Pose.WheelCount);
  end;
end;
end.

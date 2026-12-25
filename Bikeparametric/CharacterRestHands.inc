{
  Relaxed hands use a support surface on the body or on the opposite
  arm. Local coordinates are lateral (outwards on the matching side),
  up and forward, in the same height-normalised metres as BodyPoint.
  The fingers were fitted to the actual skinned hand in these frames.
}
type
  TRestHand=record
    Wrist,Elbow,Forward,Palm:TTripoVec3;
    Bend:TFingerAngles;
  end;
  PRestHand=^TRestHand;
const
  HandAtWaist:TRestHand=(
    Wrist:(X:0.210;Y:-0.284;Z:0.045);Elbow:(X:0.370;Y:-0.190;Z:-0.108);
    Forward:(X:-0.454;Y:-0.054;Z:0.984);Palm:(X:-0.996;Y:-0.102;Z:-0.400);
    Bend:((11.8,15.4,9.2,6.9),(16.3,19.9,10.6,2.1),(10.8,37.2,14.7,3.1),
      (17.9,13.2,12.1,-5.9),(3.3,4.1,4.5,26.9)));
  JoinedUpper:TRestHand=(
    Wrist:(X:0.100;Y:-0.322;Z:0.259);Elbow:(X:0.217;Y:-0.240;Z:0.086);
    Forward:(X:-1.006;Y:-0.206;Z:-0.033);Palm:(X:-0.007;Y:-0.152;Z:-1.011);
    Bend:((10.4,13.4,11.7,3.3),(10.8,15.8,10.6,-0.2),(10.1,15.0,12.5,3.6),
      (14.0,16.8,12.9,-3.8),(8.2,11.6,6.0,19.7)));
  JoinedLower:TRestHand=(
    Wrist:(X:0.098;Y:-0.373;Z:0.231);Elbow:(X:0.234;Y:-0.239;Z:0.080);
    Forward:(X:-1.006;Y:-0.106;Z:0.044);Palm:(X:-0.024;Y:-0.084;Z:-1.070);
    Bend:((9.2,18.1,9.8,3.5),(7.9,15.4,9.0,-0.7),(10.1,11.9,10.6,2.6),
      (9.9,14.8,12.7,-4.5),(6.1,10.6,5.2,10.8)));
  FoldedUpper:TRestHand=(
    Wrist:(X:-0.087;Y:-0.157;Z:0.271);Elbow:(X:0.209;Y:-0.164;Z:0.195);
    Forward:(X:-1.013;Y:0.314;Z:-0.374);Palm:(X:-0.156;Y:-0.271;Z:-0.829);
    Bend:((24.0,21.7,16.3,3.4),(22.6,26.0,14.8,0.6),(18.6,36.1,14.1,3.5),
      (22.7,23.3,14.0,-4.4),(2.8,21.3,12.2,27.0)));
  FoldedLower:TRestHand=(
    Wrist:(X:-0.041;Y:-0.266;Z:0.286);Elbow:(X:0.240;Y:-0.258;Z:0.205);
    Forward:(X:-1.002;Y:-0.040;Z:-0.156);Palm:(X:-0.012;Y:0.712;Z:-0.808);
    Bend:((15.5,12.4,14.2,5.1),(18.7,22.2,15.2,1.0),(21.9,30.7,13.3,2.4),
      (23.6,18.1,14.5,-5.7),(2.2,15.0,12.3,23.7)));

function RestHand(Pose:TWaitingPose;Lead:Boolean):PRestHand;inline;
begin
  Result:=nil;
  case Pose of
    wpHip:if Lead then Result:=@HandAtWaist;
    wpClasp:if Lead then Result:=@JoinedUpper else Result:=@JoinedLower;
    wpFold:if Lead then Result:=@FoldedUpper else Result:=@FoldedLower;
    else ;
  end;
end;

procedure PoseFreeFingers(R:TTripoRig;const Prefix:string;Hand:PRestHand;
  Grip,Amount,Pointing,Curl,Walking,ScreenReach:Single;const Frame:TGaitFrame);
const
  ScreenGrip:TFingerAngles=((6,9,3,1.8),(49,75,31,1.4),(55,79,38,-0.2),
    (57,76,40,-2),(22,24,12,37));
var I,J:Integer;Angles,Goal:TFingerAngles;Fold:array[0..4]of Single;Touch:Single;
begin
  if (Hand<>nil) and (Amount>=1) then begin R.PoseHandAngles(Prefix,Hand^.Bend);Exit end;
  if Walking>=1 then Exit; { The gait pass already set this hand. }
  Fold[0]:=Grip*0.78*(1-Pointing);Fold[1]:=Grip+Pointing*0.35;
  Fold[2]:=Grip*1.04+Pointing*0.45;Fold[3]:=Grip*1.12+Pointing*0.47;
  Fold[4]:=Grip*0.76+Pointing*0.21;
  if Hand<>nil then Goal:=Hand^.Bend
  else for I:=0 to 4 do for J:=0 to 3 do Goal[I,J]:=GaitLooseHand[I,J]*Curl;
  for I:=0 to 4 do for J:=0 to 3 do
    Angles[I,J]:=GaitClosedHand[I,J]*Fold[I]*(1-Amount)+Goal[I,J]*Amount;
  if Walking>0 then begin
    GaitHandAngles(Frame,2*Ord(Prefix='L_')-1,Goal);
    for I:=0 to 4 do for J:=0 to 3 do
      Angles[I,J]:=Angles[I,J]+(Goal[I,J]-Angles[I,J])*Walking;
  end;
  { Uncurl the index on approach. At the side seam this is the same
    relaxed hand as that of someone walking without a phone. }
  if ScreenReach>0 then begin
    Touch:=ScreenReach*ScreenReach*(3-2*ScreenReach);
    for I:=0 to 4 do for J:=0 to 3 do
      Angles[I,J]:=Angles[I,J]+(ScreenGrip[I,J]-Angles[I,J])*Touch;
  end;
  R.PoseHandAngles(Prefix,Angles);
end;

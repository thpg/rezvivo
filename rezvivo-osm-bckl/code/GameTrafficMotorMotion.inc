{ Sweep translation and rear-axle rotation together. An interval is accepted
  only when an expanded midpoint box contains its entire moving footprint.
  Subdivision finds a safe prefix, including obstacles between endpoints. }
function TLaneManager.ConstrainMotorMotion(Tag:Pointer;
  const Position,PreviousDir,Movement:TVector3;RearArm:Single;out Direction:TVector3):TVector3;
var I,J:Integer;Travel,Limit,Radius,PeerRadius,InitialClear,PeerYaw:Single;
    Delta,Axis,Peer:TVector3;
  function Clearance(S,Margin:Single):Single;
  var D,H:TVector3;
  begin
    H:=MotorBodyHeading(PreviousDir,Axis*S,RearArm);D:=Position+Axis*S-Peer;
    Result:=TrafficBoxClearance(D.X,D.Z,ArcTan2(H.Z,H.X),PeerYaw,
      FRiders[I].HalfLength+Margin,FRiders[I].HalfWidth+Margin,
      FRiders[J].HalfLength,FRiders[J].HalfWidth);
  end;
  function SafePrefix(A,B:Single;Depth:Integer):Single;
  var Mid,Bound,Rate,First:Single;H:TVector3;
  begin
    Mid:=(A+B)*0.5;H:=MotorBodyHeading(PreviousDir,Axis*A,RearArm);
    Rate:=Abs(H.X*Axis.Z-H.Z*Axis.X)/RearArm;
    if H.X*Axis.X+H.Z*Axis.Z<0 then Rate:=1/RearArm;
    Bound:=(1+Radius*Rate)*(B-A)*0.5;
    if Clearance(Mid,Bound)>=0.00005 then Exit(B);
    if(Depth>=14)or(B-A<0.0002)then Exit(A);
    First:=SafePrefix(A,Mid,Depth+1);
    if First<Mid-0.00001 then Exit(First);
    Result:=SafePrefix(Mid,B,Depth+1);
  end;
begin
  Result:=Movement;Direction:=PreviousDir;I:=FindRider(Tag);
  Travel:=Sqrt(Sqr(Movement.X)+Sqr(Movement.Z));if Travel<1e-7 then Exit;
  if RearArm<0.01 then begin Result:=Vector3(0,0,0);Exit end;
  Direction:=MotorBodyHeading(PreviousDir,Movement,RearArm);
  if(I<0)or not FRiders[I].Active or not FRiders[I].PoseValid then Exit;
  Axis:=Vector3(Movement.X/Travel,0,Movement.Z/Travel);Limit:=Travel;
  Radius:=Sqrt(Sqr(FRiders[I].HalfLength)+Sqr(FRiders[I].HalfWidth));
  for J:=0 to FCount-1 do begin
    if(J=I)or not FRiders[J].Active or not FRiders[J].PoseValid then Continue;
    if RecoveryPair(I,J)then Continue;
    Peer:=FRiders[J].WorldPosition;Delta:=Position-Peer;
    PeerRadius:=Sqrt(Sqr(FRiders[J].HalfLength)+Sqr(FRiders[J].HalfWidth));
    if HeightSeparated(I,J,-Delta.Y)or
      (Sqr(Delta.X)+Sqr(Delta.Z)>Sqr(Limit+Radius+PeerRadius))then Continue;
    PeerYaw:=ArcTan2(FRiders[J].CollisionDir.Z,FRiders[J].CollisionDir.X);
    InitialClear:=Clearance(0,0);
    { Recovery from an existing numerical contact may separate. It never
      authorises deeper overlap or disables checks against other bodies. }
    if InitialClear<0.0001 then begin
      if(Clearance(Limit,0)>InitialClear+0.00001)and
        (Clearance(Limit*0.5,0)>=InitialClear)then Continue;
      Limit:=0;Break;
    end;
    Limit:=SafePrefix(0,Limit,0);if Limit<0.00001 then begin Limit:=0;Break end;
  end;
  Result:=Movement*(Limit/Travel);
  Direction:=MotorBodyHeading(PreviousDir,Result,RearArm);
end;

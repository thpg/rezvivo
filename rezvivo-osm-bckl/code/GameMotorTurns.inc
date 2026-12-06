function MotorTurnPoint(const D,E,Dir,ND:TVector3;Handle,T:Single):TVector3;inline;
begin
  Result:=D*Sqr(1-T)*(1-T)+(D+Dir*Handle)*3*Sqr(1-T)*T+
    (E-ND*Handle)*3*(1-T)*Sqr(T)+E*Sqr(T)*T;
end;

{ Turn admission runs at path construction, never in the frame loop. Test the
  actual ten chords and their body rotations, not an ideal circular radius.
  Clipping the whole footprint also catches the concave gap between two roads. }
function MotorTurnFits(const R1,R2:TTravelRoad;const B,C,Dir,ND,Dim:TVector3;
  Len,NextLen:Single;out Radius,Handle:Single):Boolean;
type TPolygon=record Count:Integer;P:array[0..63]of TVector2 end;
var Dot,Angle,Factor,MaxRadius,Initial,DeltaA,DeltaB,T,Dist,Yaw0,Yaw1,DeltaYaw:Single;
  D,E,V,P,Q,Heading,LastHeading,Right:TVector3;
  Points:array[0..10]of TVector3;Trial:Integer;
  ClipNormals:array[0..1,0..17]of TVector2;
  ClipLimits:array[0..1,0..17]of Single;
  function Clip(const Source:TPolygon;NX,NZ,Limit:Single):TPolygon;
  var A,B:TVector2;DA,DB,U:Single;L:Integer;
  begin
    Result.Count:=0;if Source.Count=0 then Exit;A:=Source.P[Source.Count-1];
    DA:=A.X*NX+A.Y*NZ-Limit;
    for L:=0 to Source.Count-1 do begin
      B:=Source.P[L];DB:=B.X*NX+B.Y*NZ-Limit;
      if(DA<=0)<>(DB<=0)then begin
        U:=DA/(DA-DB);Result.P[Result.Count]:=A+(B-A)*U;Inc(Result.Count);
      end;
      if DB<=0 then begin Result.P[Result.Count]:=B;Inc(Result.Count) end;
      A:=B;DA:=DB;
    end;
  end;
  procedure PrepareRoadClip(const R:TTravelRoad;RoadIndex:Integer);
  var V,Along:TVector3;L,Center,A,SideSupport:Single;K:Integer;N:TVector2;
  begin
    Along:=R.B-R.A;Along.Y:=0;L:=Along.Length;Along:=Along/L;
    V:=Vector3(-Along.Z,0,Along.X);
    Center:=V.X*R.A.X+V.Z*R.A.Z;
    A:=ArcTan2(V.Z,V.X);
    SideSupport:=(R.Width*0.5-0.015)*Cos(A-Round(A/(2*Pi/16))*(2*Pi/16));
    ClipNormals[RoadIndex,0]:=Vector2(V.X,V.Z);ClipLimits[RoadIndex,0]:=Center+SideSupport;
    ClipNormals[RoadIndex,1]:=Vector2(-V.X,-V.Z);ClipLimits[RoadIndex,1]:=-Center+SideSupport;
    { Road queries and rounded junctions use segment capsules, not two ribbons
      cut off at their shared node. Inscribed cap polygons give a conservative
      full-footprint proof without falsely removing their paved join. }
    for K:=0 to 15 do begin
      A:=(K+0.5)*2*Pi/16;N:=Vector2(Cos(A),Sin(A));
      ClipNormals[RoadIndex,K+2]:=N;
      ClipLimits[RoadIndex,K+2]:=Max(N.X*R.A.X+N.Y*R.A.Z,N.X*R.B.X+N.Y*R.B.Z)+
        (R.Width*0.5-0.015)*Cos(Pi/16);
    end;
  end;
  function RoadClip(const Source:TPolygon;RoadIndex:Integer):TPolygon;
  var K:Integer;
  begin
    Result:=Source;
    for K:=0 to 17 do begin
      Result:=Clip(Result,ClipNormals[RoadIndex,K].X,ClipNormals[RoadIndex,K].Y,ClipLimits[RoadIndex,K]);
      if Result.Count=0 then Exit;
    end;
  end;
  function Area(const Poly:TPolygon):Single;
  var L,M:Integer;V:Single;
  begin
    V:=0;if Poly.Count<3 then Exit(0);
    { Relative coordinates avoid cancellation in kilometre-sized tiles. }
    for L:=1 to Poly.Count-2 do begin M:=L+1;
      V:=V+(Poly.P[L].X-Poly.P[0].X)*(Poly.P[M].Y-Poly.P[0].Y)-
        (Poly.P[L].Y-Poly.P[0].Y)*(Poly.P[M].X-Poly.P[0].X);
    end;Result:=Abs(V)*0.5;
  end;
  function OnRoad(const P:TVector3):Boolean;
  var Q:TVector3;T:Single;
  begin
    Q:=RoadProjection(P,R1,T);
    if RoadDistanceSq(P,Q)<=Sqr(R1.Width*0.5-0.015)then Exit(True);
    Q:=RoadProjection(P,R2,T);Result:=RoadDistanceSq(P,Q)<=Sqr(R2.Width*0.5-0.015);
  end;
  function BodyFits(const P,Heading:TVector3):Boolean;
  var Poly,A,B,AB:TPolygon;Side,Corner:TVector3;S:Single;L,M:Integer;
  begin
    Side:=TrafficRight(Heading);Poly.Count:=4;
    for L:=0 to 3 do begin
      S:=1;if L>=2 then S:=-1;
      Corner:=P+Heading*(S*Dim.Z*0.5);
      S:=1;if(L=0)or(L=3)then S:=-1;
      Corner:=Corner+Side*(S*Dim.X*0.5);
      Poly.P[L]:=Vector2(Corner.X,Corner.Z);
      if not OnRoad(Corner)then Exit(False);
    end;
    A:=RoadClip(Poly,0);B:=RoadClip(Poly,1);AB:=RoadClip(A,1);
    Result:=Area(A)+Area(B)-Area(AB)>=Dim.X*Dim.Z-0.002;
  end;
  function CheckCurve:Boolean;
  var I,J,N:Integer;RearArm,Tail:Single;StartHeading:TVector3;
  begin
    Result:=False;D:=B-Dir*Radius;E:=C+ND*Radius;V:=E-D;
    DeltaA:=TVector3.DotProduct(V,Dir);DeltaB:=TVector3.DotProduct(V,ND);
    Handle:=Radius*Factor;
    if Dot>=0 then begin
      if Min(DeltaA,DeltaB)<=0.01 then Exit;
      Handle:=Min(Handle,0.95*Min(DeltaA,DeltaB)/(1+Dot));
    end else Handle:=Min(Handle,V.Length*0.45);
    if Handle<=0.005 then Exit;
    for I:=0 to 10 do Points[I]:=MotorTurnPoint(D,E,Dir,ND,Handle,I/10);
    LastHeading:=Dir;RearArm:=Dim.Z*0.31;
    for I:=1 to 11 do begin
      if I<=10 then begin
        V:=Points[I]-Points[I-1];V.Y:=0;Dist:=V.Length;
        if Dist<0.001 then Continue;
      end else begin
        { The rear axle still follows the turn after the centre has entered
          the outgoing straight. Check that tail instead of snapping yaw. }
        Tail:=Min(Max(0,NextLen-Radius),RearArm*6);V:=ND*Tail;Dist:=Tail;
      end;
      P:=Points[Min(I-1,10)];
      if not MotorSteeringFeasible(LastHeading,V)then Exit;
      StartHeading:=LastHeading;N:=Max(1,Ceil(Dist/0.2));
      for J:=0 to N do begin
        Q:=MotorBodyHeading(StartHeading,V*(J/N),RearArm);
        if not BodyFits(P+V*(J/N),Q)then Exit;
      end;
      LastHeading:=Q;
    end;
    Result:=True;
  end;
begin
  Result:=False;Dot:=EnsureRange(TVector3.DotProduct(Dir,ND),-1,1);
  MaxRadius:=Min(Len*0.45,NextLen*0.45);
  Initial:=Min(Max(7,Dim.Z*1.25),Min(Len*0.38,NextLen*0.38));
  { Collinear seams need neither a curvature test nor new allocations. }
  if(Dot>0.99999)and((B-C).LengthSqr<0.0025)and(Abs(R1.Width-R2.Width)<0.05)then begin
    Radius:=Initial;Handle:=Radius*2/3;Exit(True);
  end;
  Angle:=ArcCos(Dot);Factor:=2/3;
  if Angle>0.001 then Factor:=4/3*Tan(Angle/4)/Tan(Angle/2);
  PrepareRoadClip(R1,0);PrepareRoadClip(R2,1);
  for Trial:=0 to 3 do begin
    case Trial of 0:Radius:=Initial;1:Radius:=MaxRadius;
      2:Radius:=Initial*0.75;3:Radius:=Initial*0.5 end;
    if(Radius>0.02)and CheckCurve then Exit(True);
  end;
end;

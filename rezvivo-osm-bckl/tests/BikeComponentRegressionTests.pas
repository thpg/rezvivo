program BikeComponentRegressionTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} Classes,SysUtils,Math,CastleVectors,CastleFilesUtils,X3DNodes,X3DFields,fpjson,
 BikeFamilies,BikeSeatStay,BikeSurfaceMaterial,BikeGeometryLib,BikeParametric,BikeParametric_Frame,BikeParametric_Fork,
 BikeParametric_Wheel,BikeParametric_Crankset,BikeParametric_Drivetrain,BikeParametric_DropBar,RiderHandGrip;
var Checks:Integer=0;Context:string;
procedure Check(B:Boolean;const M:string);begin Inc(Checks);if not B then raise Exception.Create(Context+': '+M) end;
function Points(N:TX3DNode):TCoordinateNode;
begin Result:=nil;if N is TShapeNode then if TShapeNode(N).Geometry is TIndexedFaceSetNode then Result:=TIndexedFaceSetNode(TShapeNode(N).Geometry).Coord as TCoordinateNode end;
procedure ChainGeometry(Root:TX3DRootNode;const Path:TChainPath;
  DL:Integer;Dr:TDrivetrainComponent;Cr:TCranksetComponent);
var Sh:TShapeNode;Geo:TIndexedFaceSetNode;C:TCoordinateNode;A:TFloatVertexAttributeNode;
  K,N,J,B,T:Integer;L,U,Travel:Single;E:TEffectNode;Field:TSFFloat;
  Edge,Normal,Side:TVector3;
begin
  Sh:=Root.FindNode(TShapeNode,'DriveChain',[fnNilOnMissing]) as TShapeNode;
  Check((DL=0)=(Sh=nil),'No chain beyond the last visible LOD');
  if Sh=nil then Exit;
  N:=Length(Path);C:=Points(Sh);
  Geo:=TIndexedFaceSetNode(Sh.Geometry);
  Check(C<>nil,'Indexed chain geometry');
  if DL=1 then begin
    Check((C.FdPoint.Count=N*2) and not Geo.Solid,'Far two-sided chain strip');
    Exit;
  end;
  Check(Geo.Solid and (C.FdPoint.Count=8*N),'Four chain faces, shared endpoints');
  Check(Geo.FdCoordIndex.Count=20*(N-1),'One closed chain shell');
  A:=Geo.FdAttrib[0] as TFloatVertexAttributeNode;
  Check((A.NameField='driveChainUV') and (A.FdValue.Count=16*N),'Metric chain coordinates');
  L:=0;
  for J:=1 to N-1 do L:=L+(Path[J]-Path[J-1]).Length;
  T:=2*Round(L/0.0254);
  for K:=0 to 3 do begin
    B:=2*K*N;
    Check((C.FdPoint.Items[B]-C.FdPoint.Items[B+2*N-2]).Length<1e-6,'No gap at chain seam');
    Check(Abs(A.FdValue.Items[2*(B+2*N-2)]-T)<0.0001,'Whole links around sprockets');
    for J:=0 to N-2 do begin
      U:=A.FdValue.Items[2*B+4]-A.FdValue.Items[2*B];
      Check(Abs(U*L/T-(Path[J+1]-Path[J]).Length)<1e-6,'Consistent pitch');
      Edge:=C.FdPoint.Items[B+2]-C.FdPoint.Items[B];
      Side:=C.FdPoint.Items[B+1]-C.FdPoint.Items[B];
      Normal:=TVector3.CrossProduct(Side,Edge);
      Check(Normal.Length>1e-9,'Nonzero chain face');
      if K<2 then Check((Normal.Z>0)=(K=0),'Outward plate normals');
      Inc(B,2);
    end;
  end;
  E:=Sh.Appearance.FdEffects[0] as TEffectNode;
  Field:=E.Field('chainTravel') as TSFFloat;
  Dr.DriveChain(0.137,-1);
  Travel:=Frac(0.137*Cr.ChainringTeeth);
  Check(Abs(Field.Value-Travel)<1e-5,'Travel follows chainring teeth');
  Dr.DriveChain(1.137,-1);
  Check(Abs(Field.Value-Travel)<1e-5,'No jump at crank wrap');
  Dr.DriveChain(0,-1);
  Check(Abs(Field.Value)<1e-6,'Zero crank phase');
end;

procedure CrankGeometry(N:TX3DNode;Cr:TCranksetComponent;S:TBikeSkeleton);
var I,J,K,Idx,Num,ArmR,ArmL,OuterRing,InnerRing:Integer;C:TCoordinateNode;Mesh:TIndexedFaceSetNode;P,Sum,TargetR,TargetL:TVector3;R,Outer,Inner,Z:Single;
begin
 ArmR:=0;ArmL:=0;OuterRing:=0;InnerRing:=0;
 TargetR:=(S['crank_right']-S['bb'])*0.5;TargetL:=(S['crank_left']-S['bb'])*0.5;
 TargetR.Z:=Cr.QFactorHalf*S.MM;TargetL.Z:=-Cr.QFactorHalf*S.MM;
 Outer:=0.0127/(2*Sin(Pi/Cr.ChainringTeeth));Inner:=0.0127/(2*Sin(Pi/Cr.InnerChainringTeeth));
 Z:=(Cr.QFactorHalf+Cr.ChainringPlaneOffset)*S.MM;
 Check(N is TAbstractGroupingNode,'CranksRot graph');
 for I:=0 to TAbstractGroupingNode(N).FdChildren.Count-1 do begin
  C:=Points(TAbstractGroupingNode(N).FdChildren[I]);if C=nil then Continue;
  Mesh:=TShapeNode(TAbstractGroupingNode(N).FdChildren[I]).Geometry as TIndexedFaceSetNode;Sum:=TVector3.Zero;Num:=0;
  for K:=0 to Mesh.FdCoordIndex.Count-1 do begin Idx:=Mesh.FdCoordIndex.Items[K];if Idx>=0 then begin Sum:=Sum+C.FdPoint.Items[Idx];Inc(Num)end else begin if Num>0 then begin P:=Sum/Num;if(P-TargetR).Length<0.035 then Inc(ArmR);if(P-TargetL).Length<0.035 then Inc(ArmL)end;Sum:=TVector3.Zero;Num:=0 end end;
  for J:=0 to C.FdPoint.Count-1 do begin
   P:=C.FdPoint.Items[J];R:=Sqrt(Sqr(P.X)+Sqr(P.Y));

   if (Abs(P.Z-Z)<0.003)and(Abs(R-Outer)<0.005)then Inc(OuterRing);
   if (Abs(P.Z-(Z-0.006))<0.003)and(Abs(R-Inner)<0.005)then Inc(InnerRing);
  end;
 end;
 Check((ArmR>=4)and(ArmL>=4),'Actual mid-arm surfaces missing');
 Check(OuterRing>=12,'Actual outer chainring surface missing');
 if not Cr.SingleChainring then Check(InnerRing>=12,'Actual inner chainring surface missing');
end;
procedure WheelMaterials(N:TX3DNode;Disc:Boolean);
var I,J,DarkHub,MetalRotor,MetalAxle,Brushed:Integer;App:TAppearanceNode;C:TCoordinateNode;P,Color:TVector3;Mat:TMaterialNode;R:Single;
begin
 DarkHub:=0;MetalRotor:=0;MetalAxle:=0;Brushed:=0;
 for I:=0 to TAbstractGroupingNode(N).FdChildren.Count-1 do begin
  C:=Points(TAbstractGroupingNode(N).FdChildren[I]);if C=nil then Continue;
  Mat:=TShapeNode(TAbstractGroupingNode(N).FdChildren[I]).Appearance.Material as TMaterialNode;Color:=Mat.DiffuseColor;
  Check(Mat.Transparency=0,'Opaque wheel material');
  App:=TShapeNode(TAbstractGroupingNode(N).FdChildren[I]).Appearance;
  for J:=0 to App.FdEffects.Count-1 do
    if App.FdEffects[J].X3DName='BikeFinish'+IntToStr(Ord(bsfBrushed)) then Inc(Brushed);
  for J:=0 to C.FdPoint.Count-1 do begin P:=C.FdPoint.Items[J];R:=Sqrt(Sqr(P.X)+Sqr(P.Y));
   if(R>0.017)and(R<0.031)and(Color.X<0.08)and(Color.Y<0.08)and(Color.Z<0.08)then Inc(DarkHub);
   if(R<0.01)and(Color.X>0.3)then Inc(MetalAxle);
   if(R>0.055)and(R<0.095)and(Color.X>0.3)and(Color.X<0.6)then Inc(MetalRotor);
  end;
 end;
 Check(Brushed=Ord(Disc),'One brushed rotor batch per disc');
 if Disc then begin Check(DarkHub>12,'Satin black disc hub actual surface');Check(MetalRotor>12,'Metal rotor actual surface');Check(MetalAxle>4,'Metal axle retained')end
 else Check(DarkHub=0,'Non-disc hub finish preserved');
end;
function SegmentDistance(const P,A,B:TVector3):Single;
var D:TVector3;T:Single;begin D:=B-A;T:=EnsureRange(TVector3.DotProduct(P-A,D)/Max(1e-12,D.LengthSqr),0,1);Result:=(P-A-D*T).Length end;
{ Inspect the indexed faces after batching. Checking just the skeleton
  misses inverted winding and spoke ends that float beside the rim. }
procedure WheelContacts(N:TX3DNode; W:TWheelComponent; MM:Single;
  Front:Boolean; Detail:Integer);
var I,J,Idx,Count,Spokes,Rims,Treads:Integer; C:TCoordinateNode;
  Mesh:TIndexedFaceSetNode; A:array[0..3]of TVector3;
  P,Q,Normal:TVector3;R,Inner,Outer,RimH,Tyre,Width:Single;
  function Rad(const V:TVector3):Single;
  begin Result:=Sqrt(Sqr(V.X)+Sqr(V.Y)) end;
begin
  Width:=W.TireWidth*MM;
  Outer:=W.WheelRadius*MM-Width;
  Tyre:=Outer+Width;
  if W.KnobbyTires then begin
    Outer:=Outer-0.60*Width;
    if Detail>0 then Tyre:=Tyre-Min(0.0045,Width*0.16);
  end;
  if Front then RimH:=W.FrontRimHeight*MM else RimH:=W.RearRimHeight*MM;
  Inner:=Max(0.04,Outer-RimH);
  Spokes:=0;Rims:=0;Treads:=0;
  for I:=0 to TAbstractGroupingNode(N).FdChildren.Count-1 do begin
    C:=Points(TAbstractGroupingNode(N).FdChildren[I]);if C=nil then Continue;
    Mesh:=TShapeNode(TAbstractGroupingNode(N).FdChildren[I]).Geometry as TIndexedFaceSetNode;
    Count:=0;
    for J:=0 to Mesh.FdCoordIndex.Count-1 do begin
      Idx:=Mesh.FdCoordIndex.Items[J];
      if Idx>=0 then begin
        if Count<4 then A[Count]:=C.FdPoint.Items[Idx];
        Inc(Count);Continue;
      end;
      if Count<>4 then begin Count:=0;Continue end;
      Count:=0;
      P:=(A[0]+A[1])*0.5;
      Q:=(A[2]+A[3])*0.5;
      if (Rad(P)<0.04)and(Rad(Q)>0.15) then begin
        Inc(Spokes);
        Check(Abs(P.Z)>0.012,'Spoke starts at hub flange');
        if W.DiscBrakes then Check(Abs(Rad(P)-0.024)<0.001,'Disc spoke contacts flange');
        Check(Abs(Q.Z)<0.0001,'Spoke centred on wheel');
        R:=Rad(Q);
        Check((R>Inner+(Outer-Inner)*0.134)and(R<Outer),'Spoke end within rim');
        Continue;
      end;
      R:=Rad(A[0]);
      if (Abs(R-Rad(A[1]))>0.00001)or((A[0]-A[1]).Length<0.009) then Continue;
      Normal:=TVector3.CrossProduct(A[1]-A[0],A[2]-A[0]);
      P.Z:=0;
      if (Abs(R-Outer)<0.00001)and(Abs(R-Rad(A[2]))<0.00001)
         and(A[0].Z*A[2].Z<0) then begin
        Inc(Rims);Check(TVector3.DotProduct(Normal,P)>0,'Rim outside faces point away from hub');
      end;
      if (Abs(R-Tyre)<0.00001)and(Abs(A[0].Z)<0.00001) then begin
        Inc(Treads);Check(TVector3.DotProduct(Normal,P)>0,'Tyre tread faces out');
      end;
    end;
  end;
  Check((Spokes>=4)and(Rims>=12)and(Treads>=12),Format(
    'Wheel surfaces missing: %d spokes, %d rim, %d tyre',[Spokes,Rims,Treads]));
end;

{ Check actual cap centres in the material batch. A floating connector can
  look attached in a side view when its end is beside the fork in Z. }
procedure CaliperContacts(Root:TX3DRootNode;S:TBikeSkeleton;Sliding:Boolean);
var I,J,T,F,K:Integer;A,B,U,P,Q,D,Offset:TVector3;
  Group:TTransformNode;Y,Nearest,Len:Single;Fitted:Boolean;
  Mesh:TCoordinateNode;App:TAppearanceNode;
begin
  Offset:=Vector3(0.5*(S['rear_axle'].X+S['front_axle'].X),0,0);
  U:=Vector3(S.HTDirX,S.HTDirY,0).Normalize;
  for I:=0 to 1 do begin
    if I=0 then begin
      A:=S['front_dropout_r'];B:=S['fork_crown_r'];
      Group:=Root.FindNode(TTransformNode,'SteerRot') as TTransformNode;
    end else begin
      A:=S['cs_rear_r'];B:=S['cs_bb_r'];
      Group:=Root.FindNode(TTransformNode,'BikeRoot') as TTransformNode;
    end;
    D:=B-A;
    for K:=0 to 1 do begin
      Y:=0.096-0.052*K;Nearest:=1e10;
      if I<>0 then P:=A+D.Normalize*Y
      else if Sliding then P:=B+U*((A.Y+Y-B.Y)/U.Y)
      else begin
        Len:=1e10;
        for T:=0 to 1500 do begin
          Q:=ForkBladePoint(A,B,U,T/1500);
          if Abs(Q.Y-A.Y-Y)<Len then begin P:=Q;Len:=Abs(P.Y-A.Y-Y) end;
        end;
      end;
      for J:=0 to Group.FdChildren.Count-1 do begin
        Mesh:=Points(Group.FdChildren[J]);if Mesh=nil then Continue;
        App:=TShapeNode(Group.FdChildren[J]).Appearance;
        Fitted:=False;
        for F:=0 to App.FdEffects.Count-1 do
          if App.FdEffects[F].X3DName='BikeFinish'+IntToStr(Ord(bsfAnodized)) then Fitted:=True;
        if not Fitted then Continue;
        for F:=0 to Mesh.FdPoint.Count-1 do
          Nearest:=Min(Nearest,(Mesh.FdPoint.Items[F]+Offset-P).Length);
      end;
      Check(Nearest<0.00055,Format('Caliper post %d/%d misses its tube by %.3f mm',[I,K,Nearest*1000]));
    end;
  end;
end;

{ Probe the actual batched geometry rather than a family flag. Front
  and rear calipers may remain while the external housing is absent. }
procedure CableRouting(Root:TX3DRootNode;S:TBikeSkeleton;F:TBikeFamily;DL:Integer);
var Offset,Head,BB,Mid,Stem,P,Q,Color:TVector3;
    Group,Lamp:TTransformNode;Mesh:TCoordinateNode;I,J,Count:Integer;
    Arch:array[0..1]of Integer;
begin
  Offset:=Vector3(0.5*(S['rear_axle'].X+S['front_axle'].X),0,0);
  Head:=S['head_tube_bottom']-Offset+Vector3(S.HTDirX,S.HTDirY,0).Normalize*0.025;
  BB:=S['bb']-Offset+Vector3(0,-0.008,-0.043);
  Mid:=(Head+(Head+Vector3(-0.020,-0.030,-0.034))*3+
    (BB+Vector3(0.080,0.080,0))*3+BB)*0.125;
  Group:=Root.FindNode(TTransformNode,'BikeRoot') as TTransformNode;
  Count:=0;
  for I:=0 to Group.FdChildren.Count-1 do begin
    Mesh:=Points(Group.FdChildren[I]);if Mesh=nil then Continue;
    for J:=0 to Mesh.FdPoint.Count-1 do
      if (Mesh.FdPoint.Items[J]-Mid).Length<0.003 then Inc(Count);
  end;
  if (F in [bfHardtail,bfFullSuspension]) and (DL>0) then
    Check(Count>=6,'MTB retains the external rear hose')
  else Check(Count=0,'No exposed line along the down tube');

  if F<>bfRoadAntique then Exit;
  Group:=Root.FindNode(TTransformNode,'SteerRot') as TTransformNode;
  Lamp:=Group.FindNode(TTransformNode,'HeadlampLens') as TTransformNode;
  Stem:=S['stem_end']-Offset;
  Arch[0]:=0;Arch[1]:=0;
  for I:=0 to Group.FdChildren.Count-1 do begin
    Mesh:=Points(Group.FdChildren[I]);if Mesh=nil then Continue;
    Color:=(TShapeNode(Group.FdChildren[I]).Appearance.Material as TMaterialNode).DiffuseColor;
    if (Color-Vector3(0.028,0.030,0.034)).Length>0.001 then Continue;
    for J:=0 to Mesh.FdPoint.Count-1 do begin
      P:=Mesh.FdPoint.Items[J];
      if P.Y>Stem.Y+0.07 then Inc(Arch[Ord(P.Z>0)]);
      Check(P.Y>Stem.Y-0.045,'Classic cables stay at the bars');
      Q:=P-Lamp.Translation;
      if (Q.X>=-0.063) and (Q.X<=0.007) then
        Check(Sqr(Q.Y/0.017)+Sqr(Q.Z/0.021)>1,'Cable clears the lamp body');
    end;
  end;
  for I:=0 to 1 do Check((Arch[I]>0)=(DL>0),'Classic housing follows steering on both sides');
end;

procedure StayContacts(Root:TX3DRootNode; S:TBikeSkeleton; W:TWheelComponent;
  Frame:TFrameComponent; DL:Integer; Mountain:Boolean);
const Segments:array[0..3] of Integer=(6,10,16,24);
var
  Mesh:TCoordinateNode;Group:TTransformNode;
  Base,N,Last,L,R,I,J,K,H:Integer;Off,Axle,A,B,C,U,Seat,Dir,Radial:TVector3;
  Path:TSeatStayPath;P1,P2,P3,P4:TVector3;Gap,Tire,Major,M,Station:Single;
  HasBridge:Boolean;
  procedure Clear(const P:TVector3);
  var Q:TVector3;
  begin
    Q:=P-Axle;
    Gap:=Hypot(Hypot(Q.X,Q.Y)-Major,Q.Z)-Tire;
    Check(Gap>3*M,Format('Seat stay touches tyre at %.3f mm',[Gap/M]));
  end;
begin
  M:=S.MM;Tire:=W.TireWidth*M;Major:=W.WheelRadius*M-Tire;
  Off:=Vector3(0.5*(S['rear_axle'].X+S['front_axle'].X),0,0);
  Axle:=S['rear_axle']-Off;Seat:=S['seat_tube_top']-Off;
  Dir:=(S['seat_tube_top']-(S['bb_shell_l']+S['bb_shell_r'])*0.5).Normalize;
  Group:=Root.FindNode(TTransformNode,'FrameMeshXf') as TTransformNode;
  Mesh:=Points(Group.FdChildren[0]);N:=Segments[DL];
  Base:=7*(2*N+2);
  if Mountain then Inc(Base,6*N);
  HasBridge:=W.RimBrakes and not W.VBrakes and (Frame.RearTravel<=0);
  for H:=0 to 1 do begin
    if H=0 then begin A:=S['rear_dropout_l'];B:=S['seat_stay_jct_l'] end
    else begin A:=S['rear_dropout_r'];B:=S['seat_stay_jct_r'] end;
    Path:=SeatStayPath(A-Off,B-Off,W.WheelRadius*M,Tire,Frame.SeatstayDia*M*0.5,M);
    Last:=3+2*DL;if Path.Bow=0 then Last:=3;
    Check((Mesh.FdPoint.Items[Base+(Last+1)*N+1]-(B-Off)).Length<0.00001,'Seat stay ends on its joint');
    for I:=0 to Last do begin
      C:=TVector3.Zero;
      for J:=0 to N-1 do begin
        L:=Base+I*N+J;R:=Base+I*N+(J+1) mod N;
        P1:=Mesh.FdPoint.Items[L];P2:=Mesh.FdPoint.Items[R];C:=C+P1;
        Clear(P1);
        if I<>Last then begin
          P3:=Mesh.FdPoint.Items[L+N];P4:=Mesh.FdPoint.Items[R+N];
          for K:=1 to 15 do begin
            Clear(P1+(P3-P1)*(K/16));
            Clear(P1+(P4-P1)*(K/16));
          end;
        end else if Frame.RearTravel<=0 then begin
          U:=P1-Seat;Station:=TVector3.DotProduct(U,Dir);Radial:=U-Dir*Station;
          Check((Station<=0)and(Radial.Length<Frame.SeatTubeDia*M*0.5*Cos(Pi/N)),
            'Seat stay end cap must be hidden in the seat tube');
        end;
      end;
      Check((C/N-SeatStayPoint(Path,SeatStayStation(Path,I,Last))).Length<0.00001,
        'Mesh ring centred on the physical stay');
    end;
    if HasBridge then begin
      if H=0 then C:=S['ss_bridge_l']-Off else C:=S['ss_bridge_r']-Off;
      Station:=Hypot(C.X-Axle.X,C.Y-Axle.Y);
      Check(Station-W.WheelRadius*M>8*M,'Brake bridge clears tread');
      Check((SeatStayPoint(Path,Station/Path.Run)-C).Length<0.00001,
        'Brake bridge reaches both stays');
    end;
    Inc(Base,(Last+1)*N+2);
  end;
  Check(Mesh.FdPoint.Count-Base=(1+Ord(HasBridge))*(2*N+2),
    'No bridge between the upper ends of the stays');
end;

procedure LampContacts(Root:TX3DRootNode; S:TBikeSkeleton; DL:Integer);
const LampSegments:array[0..3] of Integer=(6,8,14,16);
var I,J,Seg:Integer;Lamp,Steer:TTransformNode;C:TCoordinateNode;
  Clamp,Axis,Target,A,B,Offset:TVector3;
begin
  Steer:=Root.FindNode(TTransformNode,'SteerRot') as TTransformNode;
  Offset:=Vector3(0.5*(S['rear_axle'].X+S['front_axle'].X),0,0);
  for I:=0 to 1 do begin
    if I=0 then begin
      Lamp:=Steer.FindNode(TTransformNode,'HeadlampLens') as TTransformNode;
      A:=S['stem_end']-Offset;Axis:=Vector3(0,0,1);
      Target:=A+Axis*0.042;
    end else begin
      Lamp:=Root.FindNode(TTransformNode,'TailLampLens') as TTransformNode;
      Check(Steer.FindNode(TTransformNode,'TailLampLens',[fnNilOnMissing])=nil,'Tail lamp stays on frame');
      A:=S['seatpost_clamp']-Offset;B:=S['seat_tube_top']-Offset;
      Axis:=(A-B).Normalize;
      Target:=A-Axis*Min(0.063,(A-B).Length*0.6);
    end;
    Check(Lamp<>nil,'Light mounted on correct part');
    Check(Lamp.FdChildren.Count=1,'Light has one render shape');
    C:=Points(Lamp.FdChildren[0]);Check(C<>nil,'Light mesh exists');
    Seg:=C.FdPoint.Count div 12;
    Check(C.FdPoint.Count=12*LampSegments[DL],'Lamp section resolution');
    Clamp:=TVector3.Zero;
    for J:=0 to 2*Seg-1 do Clamp:=Clamp+C.FdPoint.Items[J];
    Clamp:=Lamp.Translation+Clamp/(2*Seg);
    Check((Clamp-Target).Length<0.0001,'Clamp follows physical tube');
    if I=0 then Check(Lamp.Translation.X>Clamp.X,'Front lens points forward')
    else Check(Lamp.Translation.X<Clamp.X,'Rear lens points back');
  end;
end;
procedure PedalFinish(Root:TX3DRootNode; Classic:Boolean);
var I,J:Integer;Body:TTransformNode;App:TAppearanceNode;Chrome:Boolean;
begin
  Body:=Root.FindNode(TTransformNode,'PedalRightBody') as TTransformNode;
  Chrome:=False;
  for I:=0 to Body.FdChildren.Count-1 do
    if Body.FdChildren[I] is TShapeNode then begin
      App:=TShapeNode(Body.FdChildren[I]).Appearance;
      for J:=0 to App.FdEffects.Count-1 do
        if App.FdEffects[J].X3DName='BikeFinish'+IntToStr(Ord(bsfChrome)) then Chrome:=True;
    end;
  Check(Chrome=Classic,'Only the classic cage uses chrome on the pedal body');
end;

procedure AeroChecks(Bar:TDropBarComponent;S:TBikeSkeleton;Root:TX3DRootNode);
var G:TAeroCockpitLayout;F:TRiderGripFrame;Side,J,K,I:Integer;D,Best,MeshNear:Single;P,Q:TVector3;N:TX3DNode;C:TCoordinateNode;
begin
 Bar.AeroLayout(S,G);
 Check(Abs(G.Side[0].Pad.Z-G.Side[1].Pad.Z)>0.12,'Independent pad cups have elbow clearance');
 for Side:=0 to 1 do begin
  Best:=1e6;for J:=0 to High(G.Side[Side].Extension)-1 do begin D:=SegmentDistance(G.Side[Side].Hand,G.Side[Side].Extension[J],G.Side[Side].Extension[J+1]);Best:=Min(Best,D)end;
  Check(Abs(Best-0.013)<0.0001,'Hand anchor lies 13mm from actual extension curve');
  F:=RiderAeroGripFrame(Bar.AeroGripAngle,Side);Q:=G.Side[Side].Extension[12]-G.Side[Side].Extension[10];
  Check(TVector3.DotProduct(F.Forward,Q.Normalize)>0.9999,'Hand frame aligned with physical grip');
  Check(Abs(TVector3.DotProduct(F.Forward,F.Palm))<0.0001,'Orthogonal hand palm frame');
  Check((G.Side[Side].RiserTop.Y-G.Side[Side].RiserFoot.Y)>0.015,'Riser has physical height');
  Best:=1e6;for J:=0 to High(G.Side[Side].Base)-1 do Best:=Min(Best,SegmentDistance(G.Side[Side].RiserFoot,G.Side[Side].Base[J],G.Side[Side].Base[J+1]));
  Check(Best<0.0001,'Riser foot belongs to wing centreline');
  P:=G.Side[Side].Hand;P.X:=P.X-((S['rear_axle'].X+S['front_axle'].X)*0.5);MeshNear:=1e6;
  N:=Root.FindNode(TTransformNode,'SteerRot');
  for I:=0 to TAbstractGroupingNode(N).FdChildren.Count-1 do begin C:=Points(TAbstractGroupingNode(N).FdChildren[I]);if C=nil then Continue;
   for K:=0 to C.FdPoint.Count-1 do MeshNear:=Min(MeshNear,(C.FdPoint.Items[K]-P).Length);
  end;
  Check(MeshNear<0.025,'Actual extension mesh exists beside hand contact');
 end;
 for J:=0 to 12 do begin P:=G.Side[0].Extension[J];Q:=G.Side[1].Extension[J];Q.Z:=-Q.Z;Check((P-Q).Length<0.00001,'Mirrored extension geometry')end;
end;
var Owner:TComponent;Bike:TBikeInstance;Geos:TBikeGeometryList;Info:TBikeModelInfo;F:TBikeFamily;
 I,J,DL,K,H:Integer;B:TBikeBuilder;Parts:array of TBikeComponent;Root:TX3DRootNode;
 Cr:TCranksetComponent;W:TWheelComponent;Dr:TDrivetrainComponent;G:TRimBrakeLayout;S:TBikeSkeleton;
 N:TX3DNode;P,Q,A,V:TVector3;R,Expected,T,Best,D:Single;Path:TChainPath;Obj:TJSONObject;
begin
 ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';Owner:=TComponent.Create(nil);Bike:=TBikeInstance.Create(Owner);
 try
 for F:=Low(F)to High(F)do begin LoadBikeModel(BikeFamilyId(F),Info,Geos);
 try for I:=0 to Geos.Count-1 do begin
  ConfigureBikeGeometry(Bike,Geos[I],Info);SetLength(Parts,Bike.ComponentCount);
  for J:=0 to High(Parts)do Parts[J]:=Bike.Component(J);
  B:=TBikeBuilder.CreateBorrowing(Parts);B.Preset:=Bike.Preset;B.IncludeEnvironment:=False;
  Cr:=Bike.Component(TCranksetComponent)as TCranksetComponent;W:=Bike.Component(TWheelComponent)as TWheelComponent;Dr:=Bike.Component(TDrivetrainComponent)as TDrivetrainComponent;
  try for DL:=0 to 3 do begin
   Context:=BikeFamilySlugs[F]+' size'+IntToStr(I)+' LOD'+IntToStr(DL);B.DetailLevel:=DL;
   Dr.OnBuildBegin(BSG_CRANK);Root:=B.Build;Dr.OnBuildComplete(BSG_CRANK);
   try S:=B.Skeleton;N:=Root.FindNode(TTransformNode,'CranksRot');CrankGeometry(N,Cr,S);
    if Bike.Component(TDropBarComponent)<>nil then if TDropBarComponent(Bike.Component(TDropBarComponent)).AeroBars then AeroChecks(TDropBarComponent(Bike.Component(TDropBarComponent)),S,Root);
    WheelMaterials(Root.FindNode(TTransformNode,'FrontWheelRot'),W.DiscBrakes);WheelMaterials(Root.FindNode(TTransformNode,'RearWheelRot'),W.DiscBrakes);
    WheelContacts(Root.FindNode(TTransformNode,'FrontWheelRot'),W,S.MM,True,DL);
    WheelContacts(Root.FindNode(TTransformNode,'RearWheelRot'),W,S.MM,False,DL);
    if W.DiscBrakes then CaliperContacts(Root,S,
      (Bike.Component(TForkComponent)<>nil) and (TForkComponent(Bike.Component(TForkComponent)).ForkTravel>0));
    StayContacts(Root,S,W,TFrameComponent(Bike.Component(TFrameComponent)),DL,IsMountainBikePreset(B.Preset));
    LampContacts(Root,S,DL);
    CableRouting(Root,S,F,DL);
    PedalFinish(Root,F=bfRoadAntique);
    for K:=0 to 1 do if W.RimBrakeLayout(S,K=0,G)then begin
     if K=0 then Expected:=(W.WheelRadius-W.TireWidth-Min(8,W.FrontRimHeight*0.5))*S.MM
     else Expected:=(W.WheelRadius-W.TireWidth-Min(8,W.RearRimHeight*0.5))*S.MM;
     for H:=0 to 1 do begin P:=G.Pad[H]-G.Axle;Check(Abs(Sqrt(Sqr(P.X)+Sqr(P.Y))-Expected)<0.0002,'Pad on braking track');
      if G.IsVBrake then begin
       if H=0 then if K=0 then begin A:=S['front_dropout_l'];Q:=S['fork_crown_l']end else begin A:=S['rear_dropout_l'];Q:=S['seat_stay_jct_l']end
       else if K=0 then begin A:=S['front_dropout_r'];Q:=S['fork_crown_r']end else begin A:=S['rear_dropout_r'];Q:=S['seat_stay_jct_r']end;
       Best:=1e6;for J:=0 to 1000 do begin T:=J/1000;if K=0 then P:=ForkBladePoint(A,Q,Vector3(S.HTDirX,S.HTDirY,0).Normalize,T)else P:=SeatStayPoint(SeatStayPath(A,Q,W.WheelRadius*S.MM,W.TireWidth*S.MM,
        TFrameComponent(Bike.Component(TFrameComponent)).SeatstayDia*S.MM*0.5,S.MM),T);
       D:=(P-G.Boss[H]).Length;if D<Best then Best:=D end;
       Check(Best<0.001,'Boss on actual fork/stay centreline');
      end;
     end;
    end;
    Path:=Dr.ChainPath(S);Check(Length(Path)>8,'Chain route present');
    ChainGeometry(Root,Path,DL,Dr,Cr);
    Check((Path[0]-Path[High(Path)]).Length<0.000001,'Closed chain');
    for J:=1 to High(Path)-1 do begin P:=Path[J]-Path[J-1];Q:=Path[J+1]-Path[J];Check(TVector3.DotProduct(P.Normalize,Q.Normalize)>0.94,'Chain tangent continuity')end;
    if not Bike.IsFixedGear then begin if F=bfRoadAntique then begin Check(Dr.PulleyTeeth=10,'Classic 10T pulley');Check(Abs(Dr.DerailleurCageLength-0.046)<0.00001,'Classic short 46mm cage')end else Check(Dr.PulleyTeeth in [11,13],'Mechanical pulley tooth count');
     for K:=0 to 1 do begin if K=0 then A:=S['jockey_upper']else A:=S['jockey_lower'];Best:=1e6;
      for J:=0 to High(Path)do begin P:=Path[J]-A;D:=Sqrt(Sqr(P.X)+Sqr(P.Y));if D<Best then Best:=D end;
      Check(Abs(Best-Dr.PulleyPitchRadius)<0.003,'Chain reaches pulley pitch circle');
     end;
    end;
   finally Root.Free end;
  end finally B.Free end;
  Obj:=TJSONObject.Create;try Cr.ParamsToJSON(Obj);Check(Obj.Find('InnerChainringTeeth')<>nil,'Inner teeth persisted');finally Obj.Free end;
 end finally Geos.Free end;WriteLn(BikeFamilySlugs[F],' OK');end;
 WriteLn('BIKE_COMPONENTS_OK checks=',Checks);
 finally Owner.Free end;
end.

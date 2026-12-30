program TunnelCameraTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dTileX3D,Osm3dTravelRoads,Osm3dVehicleData,GameTunnelCamera;

var Roads:TTunnelPassages;Eye,D,U,Fwd,Rider:TVector3;Checks:Integer;

procedure Check(OK:Boolean;const MessageText:string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create(MessageText)
end;

procedure Road(Index:Integer;const P,Q:TVector3;W:Single;Id:Int64);
begin
  with Roads[Index].Road do begin
    A:=P;B:=Q;Width:=W;WayId:=Id;
    Traffic.Flags:=TRAFFIC_HEIGHT_VALID or TRAFFIC_TUNNEL;
    Traffic.NodeA:=2*Index+1;Traffic.NodeB:=2*Index+2
  end
end;

function Apply(X,Y,Z:Single;N:Integer=1):Boolean;
var P:TVector3;
begin
  Eye:=Rider+Vector3(X,Y,Z);P:=Eye;
  D:=(Rider+Vector3(0,1.08,0)-Eye).Normalize;
  if Abs(D.Y)>0.99 then U:=Fwd else U:=Vector3(0,1,0);
  Result:=FitTunnelCamera(Roads,N,Rider,Fwd,Eye,D,U);
  if Result then begin
    Check(Abs(D.Length-1)<0.0001,'unit direction');
    Check(Abs(U.Length-1)<0.0001,'unit up vector');
    Check(Abs(TVector3.DotProduct(D,U))<0.0001,'independent axes')
  end else Check((Eye-P).LengthSqr=0,'changed unhandled pose')
end;

procedure Straight;
begin
  Fwd:=Vector3(0,0,1);
  Rider:=Vector3(0,120,40);
  Check(not Apply(0,2.1,-4.5),'ordinary view changed');
  Check(Apply(10,9,-12) and (Eye.X<4.4) and (Eye.Y<124) and (Eye.Z>=32.49),'fly-through');
  Check(Apply(-15,1,0) and (Eye.X> -4.4) and (Eye.X< -4),'left profile');
  Check(Apply(0,29,0) and (D.Y< -0.99) and (Eye.Y<124),'plan view');
  Check(Apply(0,-2,-4) and (Eye.Y>120.4),'below the floor');
  Check(not Apply(0,11,0,0),'stale scratch data reused');
  Rider.Y:=126;Check(not Apply(0,11,0),'upper road over tunnel');
  Rider.Y:=120;Rider.X:=8;Check(not Apply(0,11,0),'parallel road');
  Rider.X:=0;Roads[0].Road.Traffic.Flags:=TRAFFIC_HEIGHT_VALID;
  Check(not Apply(0,11,0),'open cut');
  Roads[0].Road.Traffic.Flags:=TRAFFIC_TUNNEL;Check(not Apply(0,11,0),'missing height');
  Roads[0].Road.Traffic.Flags:=TRAFFIC_TUNNEL or TRAFFIC_HEIGHT_VALID;
  Roads[0].Road.Width:=4.6;
  Check(Apply(8,19,-7) and (Eye.Y<121.7) and (Eye.X<1.6),'low service tunnel');
  Roads[0].Road.Width:=10.5
end;

procedure Portals;
var I:Integer;Prev,Height:Single;
begin
  Prev:=11;
  for I:=-180 to 580 do begin
    Rider:=Vector3(0,120+Max(0.0,Abs(0.25*I-50)-50)*0.08,0.25*I);
    Apply(0,11,-7);
    Height:=Eye.Y-Rider.Y;
    Check(Abs(Height-Prev)<0.14,'abrupt transition at '+IntToStr(I));
    if (I>=0) and (I<=400) then Check(Height<4,'portal leak');
    Prev:=Height
  end;
  Check(Abs(Prev-11)<0.001,'camera stuck after exit');
  Fwd:=Vector3(0,0,-1);Rider:=Vector3(0,120.4,105);
  Check(Apply(0,15,4) and (Eye.Y<125),'enter in reverse');
  Fwd:=Vector3(1,0,0);
  Check(not Apply(0,12,4),'cross street before portal')
end;

procedure Curve;
begin
  Road(1,Vector3(0,120,100),Vector3(15,122,120),9.2,12);
  Roads[1].Road.Traffic.NodeA:=Roads[0].Road.Traffic.NodeB;
  Road(2,Vector3(-10,120,0),Vector3(-10,120,130),10,23);
  Rider:=Vector3(0,120,99.5);Fwd:=Vector3(0,0,1);
  Check(Apply(-3,12,6,3) and (Eye.Y<124.7) and (Eye.X> -1.6),'inner bend');
  Check(Apply(-12,10,0,3) and (Eye.X> -4.4),'companion bore');
  Rider:=Vector3(6,120.8,108);Fwd:=Vector3(0.6,0,0.8);
  Check(Apply(3,10,4,3) and (Eye.Y>124.9) and (Eye.Y<125.4),'graded ceiling')
end;

procedure Approach;
var Model:TTileModel;Idx:TTravelRoadIndex;S:TTileRoadSeg;N:Integer;
  procedure Segment(Z0,Z1,Y0,Y1:Single;NA,NB:Integer;Covered:Boolean);
  begin
    S:=Default(TTileRoadSeg);
    S.WayId:=50+NA;S.Width:=10.5;S.Z0:=Z0;S.Z1:=Z1;
    S.Traffic.Flags:=TRAFFIC_HEIGHT_VALID;
    if Covered then S.Traffic.Flags:=S.Traffic.Flags or TRAFFIC_TUNNEL;
    S.Traffic.NodeA:=NA;S.Traffic.NodeB:=NB;
    S.Traffic.Y0:=Y0;S.Traffic.Y1:=Y1;
    Model.AddRoadSeg(S)
  end;
begin
  Model:=TTileModel.Create;Idx:=nil;
  try
    Segment(0,100,120,120,1,2,True);
    Segment(0,-38,120,123,1,3,False);
    Segment(-120,-38,129,123,4,3,False);
    Segment(100,185,120,126,2,5,False);
    Segment(-6,82,126,126,10,11,False);
    Idx:=TTravelRoadIndex.Create(Model,0,0,1);
    Fwd:=Vector3(0,0,1);N:=0;
    Idx.NearbyTunnelRoads(0,-35,46,Roads,N);
    Check(N=3,'missing or disconnected cut');
    Rider:=Vector3(0,122.75,-35);
    Check(Apply(10,10,-10,N) and (Eye.X<4.4) and (Eye.Y>130),'lateral entry before roof');
    Rider:=Vector3(0,124,-53);
    Check(Apply(-10,6,-5,N) and (Eye.X> -4.4),'reverse oriented ramp');
    Rider:=Vector3(0,121,115);N:=0;Idx.NearbyTunnelRoads(0,115,46,Roads,N);
    Check(Apply(-12,10,-14,N) and (Eye.X> -4.4) and (Eye.Y<126),'trailing eye at exit');
    Rider:=Vector3(0,126,32);N:=0;Idx.NearbyTunnelRoads(0,32,46,Roads,N);
    Check(not Apply(15,9,-12,N),'upper deck captured');
  finally Idx.Free;Model.Free end
end;

procedure TileSeam;
var M,Q:TTileModel;Idx,A:TTravelRoadIndex;S:TTileRoadSeg;Pass,I,N:Integer;
    Pos,Last:TVector3;Z:Single;
  procedure Segment(Model:TTileModel;Z0,Z1,Y0,Y1:Single;NA,NB:Integer;Covered:Boolean);
  begin
    S:=Default(TTileRoadSeg);
    S.WayId:=50+Abs(NA);S.Width:=10.5;S.Z0:=Z0;S.Z1:=Z1;
    S.Traffic.Flags:=TRAFFIC_HEIGHT_VALID;
    if Covered then S.Traffic.Flags:=S.Traffic.Flags or TRAFFIC_TUNNEL;
    S.Traffic.NodeA:=NA;S.Traffic.NodeB:=NB;
    S.Traffic.Y0:=Y0;S.Traffic.Y1:=Y1;
    Model.AddRoadSeg(S)
  end;
begin
  M:=TTileModel.Create;Q:=TTileModel.Create;Idx:=nil;A:=nil;
  try
    Segment(M,0,100,120,120,1,2,True);
    Segment(M,-36,0,122.7,120,-3,1,False);
    Segment(Q,-36,0,122.7,120,-3,1,False);  { duplicate in halo }
    Segment(Q,-36,-54,122.7,124.05,-3,-4,False);
    Segment(Q,-124,-54,129.3,124.05,5,-4,False);
    Idx:=TTravelRoadIndex.Create(M,0,0,1);A:=TTravelRoadIndex.Create(Q,0,0,1);
    Fwd:=Vector3(0,0,1);
    Last:=Rider;
    for Pass:=0 to 2 do begin
      if Pass=1 then Idx.LinkPassages([A,Idx]) else Idx.LinkPassages([]);
      for I:=-230 to 20 do begin
        Z:=I*0.5;
        Rider:=Vector3(2.62,120+Max(0.0,-Z)*0.075,Z);
        N:=0;Idx.NearbyTunnelRoads(0,Z,TunnelCameraRadius,Roads,N);
        Apply(-9,10,-13,N);
        Pos:=Eye-Rider;
        if I> -230 then Check((Pos-Last).Length<0.44,'abrupt camera near a tile edge, '+FloatToStr(Z));
        if Z=-57 then begin
          if Pass=1 then Check(Pos.Z> -7.5,'no continuation in adjacent tile')
          else Check(Pos.Z< -12.9,'stale continuation after removal');
        end;
        if Z>=0 then Check((Eye.Y<124+Max(0.0,-Eye.Z)*0.075) and (Abs(Eye.X)<4.4),
          'escaped tube at tile edge '+FloatToStr(Z));
        Last:=Pos
      end
    end
  finally Idx.Free;A.Free;Q.Free;M.Free end
end;
procedure LongApproach;
var M:TTileModel;Idx:TTravelRoadIndex;S:TTileRoadSeg;I,N,J:Integer;
    R:Single;Last:TVector3;
begin
  M:=TTileModel.Create;Idx:=nil;
  try
    S:=Default(TTileRoadSeg);
    S.WayId:=7;S.Width:=10.5;S.Z0:=0;S.Z1:=95;
    S.Traffic.Flags:=TRAFFIC_HEIGHT_VALID or TRAFFIC_TUNNEL;
    S.Traffic.NodeA:=10;S.Traffic.NodeB:=9;
    S.Traffic.Y0:=120;S.Traffic.Y1:=120;
    M.AddRoadSeg(S);
    S.Traffic.Flags:=TRAFFIC_HEIGHT_VALID;
    for I:=1 to 44 do begin
      S.Z0:=-I*5;S.Z1:=S.Z0+5;
      S.Traffic.NodeA:=10+I;S.Traffic.NodeB:=9+I;
      S.Traffic.Y0:=120-S.Z0*0.04;S.Traffic.Y1:=120-S.Z1*0.04;
      M.AddRoadSeg(S)
    end;
    Idx:=TTravelRoadIndex.Create(M,0,0,1);
    for J:=-1 to 1 do if J<>0 then begin
      Fwd:=Vector3(0,0,J);
      Last:=Vector3(0,0,0);
      for I:=0 to 806 do begin
        R:=201.5-I*0.25;
        Rider:=Vector3(2.175,120+0.04*R,-R);N:=0;
        Idx.NearbyTunnelRoads(Rider.X,Rider.Z,TunnelCameraRadius,Roads,N);
        Apply(6.5,2.1,-8*J,N);
        if I>0 then Check(((Eye-Rider)-Last).Length<0.18,'abrupt change near retaining wall');
        if R<=160 then Check(Eye.X<4.4,'unprotected long wall at '+FloatToStr(R));
        if R>200 then Check(Eye.X>8.6,'restriction far beyond ramp');
        Last:=Eye-Rider
      end
    end
  finally Idx.Free;M.Free end
end;
begin
  SetLength(Roads,3);
  Road(0,Vector3(0,120,0),Vector3(0,120,100),10.5,11);
  Straight;Portals;Curve;Approach;TileSeam;LongApproach;
  WriteLn('TunnelCameraTests passed ',Checks)
end.

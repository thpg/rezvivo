program RiderKneeFitTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,TripoRig,RiderKneeFit;

var Checks:Integer;
procedure Check(Value:Boolean;const Reason:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(Reason);
end;

procedure Profile(Sign,Delta:Single);
const Thigh=14;Shin=15;
var I:Integer;Hip,Knee,P:TTripoVec3;Fit:TFemurFit;
  J:TJointInf;W:TWeightInf;
  D,Weight,Fraction,Travel,Previous,L:Single;
begin
  Hip:=V3(0.116*Sign,0.855,-0.007);
  Knee:=V3(0.108*Sign,0.495,-0.021);
  L:=V3Len(V3Sub(Knee,Hip));
  Fit:=FemurFit(Hip,Knee,L+Delta,Shin);
  J:=Default(TJointInf);J[0]:=Thigh;J[1]:=Shin;J[2]:=Shin;
  Previous:=0;
  for I:=0 to 120 do begin
    D:=0.01*I;
    P:=V3Add(Hip,V3Scale(V3Sub(Knee,Hip),D));
    Weight:=EnsureRange((D-0.8)*5,0.0,1.0);
    W:=Default(TWeightInf);W[0]:=1-Weight;W[1]:=0.25*Weight;W[2]:=0.75*Weight;
    Fraction:=FemurFraction(Fit,P,J,W);
    Travel:=Fraction*(L+Delta)+Weight*Delta;
    Check(Abs(Travel)<=Abs(Delta)+1e-6,'No overextension');
    Check((Travel-Previous)*Delta>=-1e-7,'Monotonic change');
    Check(Abs(Travel-Previous)<0.003,'No sudden jump in the knee crease');
    if I<=20 then Check(Abs(Travel)<1e-6,'Hip fixed');
    if I>=80 then Check(Abs(Travel-Delta)<1e-6,'Both sides follow the knee');
    Previous:=Travel;
  end;
  W[0]:=1;W[1]:=0;W[2]:=0;
  Check(FemurFraction(Fit,V3(0,0.57,0),J,W)=0,'Exclude midline');
  Check(FemurFraction(Fit,V3(Sign*0.11,0.17,0),J,W)=0,'Exclude foot');
  Check(FemurFraction(FemurFit(Hip,Hip,0.31,Shin),Knee,J,W)=0,'Short bind');
  Check(FemurFraction(FemurFit(Hip,Knee,0,Shin),Knee,J,W)=0,'Short profile');
end;

procedure ShinProfile(Sign,Delta:Single);
const Calf=15;Foot=16;
var I:Integer;Fit:TShinFit;Knee,Ankle,Axis,Rest,P,N,BaseN,Move:TTripoVec3;
    J:TJointInf;W:TWeightInf;D,L,FootWeight,Previous,Travel:Single;
begin
  Knee:=V3(0.108*Sign,0.495,-0.021);
  Ankle:=V3(0.127*Sign,0.125,-0.045);
  Axis:=V3Norm(V3Sub(Ankle,Knee));
  L:=V3Len(V3Sub(Ankle,Knee));
  Fit:=ShinFit(Knee,Ankle,L+Delta,Calf,Foot);
  BaseN:=V3Norm(V3(0.09*Sign,0.36,0.92));
  J[0]:=Calf;J[1]:=Foot;J[2]:=Calf;J[3]:=Foot;
  Previous:=0;
  for I:=-10 to 120 do begin
    D:=0.01*I;
    Rest:=V3Add(Knee,V3Scale(Axis,L*D));
    P:=Rest;N:=BaseN;
    FootWeight:=EnsureRange((D-0.8)*5,0.0,1.0);
    W[0]:=0.25*(1-FootWeight);W[2]:=0.75*(1-FootWeight);
    W[1]:=0.7*FootWeight;W[3]:=0.3*FootWeight;
    FitShinPoint(Fit,J,W,P,N);
    Move:=V3Sub(P,Rest);
    Travel:=V3Dot(Move,Axis)+FootWeight*Delta;
    Check(Abs(Travel)<=Abs(Delta)+1e-6,'No double shift at mixed ankle weights');
    Check((Travel-Previous)*Delta>=-1e-7,'Monotonic shin displacement');
    Check(Abs(Travel-Previous)<0.003,'No jump at sock or shoe');
    Check(V3Len(V3Sub(Move,V3Scale(Axis,V3Dot(Move,Axis))))<1e-6,'No lateral drift');
    Check(Abs(V3Len(N)-1)<1e-5,'Unit shin normal');
    if I<=18 then Check(Abs(Travel)<1e-6,'Do not move knee');
    if I>=84 then Check(Abs(Travel-Delta)<1e-6,'Complete length before ankle');
    if (I<=18) or (I>=84) or (Delta=0) then
      Check(V3Len(V3Sub(N,BaseN))<1e-5,'No normal shift at either joint');
    if (I=51) and (Delta<>0) then
      Check((Abs(V3Dot(BaseN,Axis))-Abs(V3Dot(N,Axis)))*Delta>0,
        'Inverse transpose normal follows axial stretch');
    Previous:=Travel;
  end;
  W:=Default(TWeightInf);W[1]:=1;P:=Ankle;
  Check(not FitShinPoint(Fit,J,W,P,N),'Never move a rigid shoe');
  W[0]:=1;W[1]:=0;
  Check(not FitShinPoint(ShinFit(Knee,Knee,L,Calf,Foot),J,W,P,N),'Degenerate bind');
  Check(not FitShinPoint(ShinFit(Knee,Ankle,0,Calf,Foot),J,W,P,N),'Missing fitted bone');
  Check(not FitShinPoint(ShinFit(Knee,Ankle,L+Delta,Calf,Calf),J,W,P,N),'Invalid joint pair');
end;

var Side:Integer;
begin
  for Side:=-1 to 1 do if Side<>0 then begin
    Profile(Side,0);
    Profile(Side,0.0376);
    Profile(Side,0.086);
    Profile(Side,-0.042);
    ShinProfile(Side,0);
    ShinProfile(Side,0.03891);
    ShinProfile(Side,0.0863);
    ShinProfile(Side,-0.042);
  end;
  WriteLn('RIDER_KNEE_FIT_OK checks=',Checks);
end.

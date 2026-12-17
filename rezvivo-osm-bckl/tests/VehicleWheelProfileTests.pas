program VehicleWheelProfileTests;
{$mode objfpc}{$H+}
{ CPU-only ride over a narrow kerb. Independently sample the actual
  suspension transforms, including the body's pitch and roll. }
uses SysUtils,Math,fpjson,CastleVectors,CastleFilesUtils,X3DNodes,
  Osm3dVehicleData,Osm3dVehicleRender,Osm3dVehicleRig,Osm3dWheelProfile,GameVehicleVisual,
  GameVehicleShadows;

type TTerrain=class
  Sweeps,Queries,Mode:Integer;
  Revision:QWord;
  Missing:Boolean;
  function Epoch:QWord;
  function Query(X,Z,Hint:Single;out Height:Single):Boolean;
  function Collect(var Patch:TWheelPatch):Boolean;
  function Surface:TWheelSurface;
end;

const Rise=0.135;Span=0.16;
var Land:TTerrain;Catalogue:TVehicleCatalogue;Checks:Integer;
    WorstSink,WorstLift:Single;Reused:Integer;

procedure Check(OK:Boolean;const Reason:string);
begin Inc(Checks);if not OK then raise Exception.Create(Reason)end;

function TTerrain.Epoch:QWord;
begin Result:=Revision end;
function TTerrain.Surface:TWheelSurface;
begin
  Result:=Default(TWheelSurface);Result.Collect:=@Collect;Result.Epoch:=@Epoch;
end;
function TTerrain.Query(X,Z,Hint:Single;out Height:Single):Boolean;
begin
  Inc(Queries);
  if Mode=2 then Height:=0.15*X+0.23*Z
  else if (Z>=0)and(Z<=Span)and((Mode=0)or(X>0))then Height:=Rise
  else Height:=0;
  Result:=True;
end;
function TTerrain.Collect(var Patch:TWheelPatch):Boolean;
  procedure Rect(X0,Z0,X1,Z1,Y:Single);
  var A,B,C,D:TVector3;
    function Corner(X,Z:Single):TVector3;
    begin
      if Mode=2 then Result:=Vector3(X,0.15*X+0.23*Z,Z)
      else Result:=Vector3(X,Y,Z);
    end;
  begin
    A:=Corner(X0,Z0);B:=Corner(X1,Z0);C:=Corner(X1,Z1);D:=Corner(X0,Z1);
    Patch.AddFace(A,B,C,Patch.Origin);Patch.AddFace(A,D,C,Patch.Origin);
  end;
begin
  Inc(Sweeps);
  if Missing then Exit(False);
  Rect(-12,-20,12,20,0);
  if Mode=0 then Rect(-12,0,12,Span,Rise)
  else if Mode=1 then Rect(0,0,12,Span,Rise);
  Result:=True;
end;

function GroundNode(V:TVehicleVisual):TTransformNode;
var Choice:TSwitchNode;Model:TTransformNode;
begin
  Choice:=V.Root.FdChildren[0]as TSwitchNode;
  Model:=Choice.FdChildren[Choice.WhichChoice]as TTransformNode;
  Result:=Model.FdChildren[0]as TTransformNode;
end;

function MinimumGap(const GP,Anchor:TTransformNode;const Pos:TVector3;R:Single):Single;
var Hub,Up,Fwd,F:TVector3;Steer:TTransformNode;D,Y,Dis,V:Single;K:Integer;
  function Plane(const P:TVector3):Single;
  begin Result:=P.Y-0.15*P.X-0.23*P.Z end;
  procedure KerbEdge(Z:Single);
  var Den,Delta,H,MinY:Double;
  begin
    { Exact intersections of the transformed circle with a vertical
      edge. The nearest point in the angular sweep can miss its peak. }
    Den:=Sqr(Up.Z)+Sqr(Fwd.Z);
    Delta:=Z-Hub.Z;H:=Sqr(R)*Den-Sqr(Delta);
    if(H<0)or(Den<1e-8)then Exit;
    MinY:=Hub.Y+(Delta*(Up.Y*Up.Z+Fwd.Y*Fwd.Z)-
      Sqrt(H)*Abs(Up.Y*Fwd.Z-Fwd.Y*Up.Z))/Den;
    Result:=Min(Result,MinY-Rise);
  end;
begin
  Steer:=Anchor.FdChildren[0]as TTransformNode;
  Hub:=Pos+GP.Translation+RotatePointAroundAxis(GP.Rotation,Anchor.Translation);
  Up:=RotatePointAroundAxis(GP.Rotation,Vector3(0,1,0));
  Fwd:=RotatePointAroundAxis(GP.Rotation,RotatePointAroundAxis(Steer.Rotation,Vector3(0,0,1)));
  if Land.Mode=2 then
    Exit(Plane(Hub)-R*Sqrt(Sqr(Plane(Up))+Sqr(Plane(Fwd))));
  V:=Sqrt(Sqr(Up.Y)+Sqr(Fwd.Y));
  Result:=Hub.Y-R*V;
  if (Land.Mode=0)or(Hub.X>0)then begin
    D:=Hub.Z-R*(Up.Y*Up.Z+Fwd.Y*Fwd.Z)/V;
    if(D>=0)and(D<=Span)then Result:=Result-Rise;
    KerbEdge(0);KerbEdge(Span);
  end;
  for K:=-300 to 300 do begin
    Dis:=K*R/300;D:=Sqrt(Max(0.0,Sqr(R)-Sqr(Dis)));
    F:=Hub+Fwd*Dis-Up*D;
    if (F.Z>=0)and(F.Z<=Span)and((Land.Mode=0)or(F.X>0))then Y:=Rise
    else Y:=0;
    Result:=Min(Result,F.Y-Y);
  end;
end;

procedure CheckShape(M:Integer;const Rig:TVehicleRigDefinition);
var Cars:TVehicleShadows;Data:TVehicleShadowData;D,P,S,F,R:TVector3;
    I:Integer;X,Z:Single;
  function At(A,B:Single):Boolean;
  begin Result:=(Abs(B-X)<0.008)and(Abs(A-Z)<0.008)end;
  procedure Add(Y:Single);
  begin Cars.Add(TVector3.Zero,Vector3(0,0,Y),D,S,0,0,0,Rig)end;
begin
  S:=VehicleDimensions(M);
  D:=Vector3(0,0,1);
  Cars.Clear;
  Cars.Add(TVector3.Zero,TVector3.Zero,TVector3.Zero,S,0,0,0,Rig);
  Add(VehicleShadowRange);
  Check(Cars.Count=0,'disabled or distant shadow selected');
  Add(8);Add(1);Add(4);Add(4);Add(28);Add(3);Add(61);
  Check(Cars.Count=4,'near selection');
  Cars.Pack(TMatrix4.Identity,Data);
  Check((Data[0].Z=1)and(Data[5].Z=3)and(Data[10].Z=4)and(Data[15].Z=8),
    'near order or duplicate shadow');
  for I:=0 to Rig.Count-1 do begin
    X:=Abs(Rig.Wheels[I].Pivot.X);
    Z:=Rig.Wheels[I].Pivot.Z;
    Check(At(Data[3].X,Data[3].Z)or At(Data[3].Y,Data[4].X)or
      At(Data[4].Y,Data[4].Z),'wrong track or axle for model '+IntToStr(M));
    Check(Abs(Data[4].W-Rig.MaxRadius)<0.001,'contact size');
  end;
  Check((Data[0].W=1)and(Data[3].W=S.Y),'missing height');
  Cars.Clear;
  Add((VehicleShadowFade+VehicleShadowRange)*0.5);
  Cars.Pack(TMatrix4.Identity,Data);
  Check((Abs(Data[0].W-0.5)<0.001)and(Data[5].W=0),'fade or stale data');
  Cars.Clear;
  P:=Vector3(5,2,-3);
  Cars.Add(TVector3.Zero,P,Vector3(3,0,4),S,0.12,0.23,-0.12,Rig);
  Cars.Pack(TMatrix4.Identity,Data);
  F:=Vector3(Data[1].X,Data[1].Y,Data[1].Z);
  R:=Vector3(Data[2].X,Data[2].Y,Data[2].Z);
  Check((Abs(F.LengthSqr-1)<0.0001)and(Abs(R.LengthSqr-1)<0.0001)and
    (Abs(TVector3.DotProduct(F,R))<0.0001),'slope basis');
  Check((Abs(Data[0].Y-2.12)<0.001)and(Abs(F.Y)>0.1)and(Abs(R.Y)>0.05),'flat shadow on slope');
  Cars.Clear;
  Cars.Pack(TMatrix4.Identity,Data);
  for I:=0 to High(Data)do Check(Data[I].LengthSqr=0,'stale vehicle data');
end;

procedure RunCar(M:Integer);
var GP,Root,Anchor:TTransformNode;Scene:TX3DRootNode;V:TVehicleVisual;
    Def:TVehicleRigDefinition;Body:TGroupNode;I,K,J,N,S,Q:Integer;Step,Gap:Single;
    Pos,D:TVector3;Data:TJSONObject;W:TJSONArray;
begin
  Def:=Catalogue.Rig(M);D:=Vector3(0,0,1);
  CheckShape(M,Def);
  Scene:=TX3DRootNode.Create;Root:=TTransformNode.Create;Scene.AddChildren(Root);
  Body:=Catalogue.Template(M,0,True);Scene.AddChildren(Body);
  V:=TVehicleVisual.Create(Root,Body,Def,VehicleDimensions(M));
  try
    V.WheelSurface:=Land.Surface;
    GP:=GroundNode(V);
    for J:=0 to 2 do begin
      V.Reset(3);Land.Mode:=J;Inc(Land.Revision);
      Step:=0.031;
      if J=2 then N:=20 else N:=Ceil((3+Def.FrontZ-Def.RearZ)/Step);
      S:=Land.Sweeps;Q:=Land.Queries;
      for K:=0 to N do begin
        Pos:=Vector3(0,0,-1.30-Def.FrontZ+Step*K);
        if J=2 then Pos.Y:=0.23*Pos.Z;
        V.Update(1/80,Step,0,2.48,0,Pos,D,@Land.Query,75,True);
        for I:=0 to Def.Count-1 do begin
          Anchor:=GP.FdChildren[I+1]as TTransformNode;
          Gap:=MinimumGap(GP,Anchor,Pos,Def.Wheels[I].Radius);
          WorstSink:=Min(WorstSink,Gap);WorstLift:=Max(WorstLift,Gap);
          if Abs(Gap)>0.00015 then
            raise Exception.CreateFmt('model %d mode %d wheel %d z %.4f gap %.6f',[M,J,I,Pos.Z,Gap]);
          Inc(Checks);
        end;
      end;
      Check(Land.Queries=Q,'cache silently fell back to axle samples');
      Check(Land.Sweeps-S<(N*Def.Count)div 3,'excessive terrain walks');
      Data:=V.Diagnostics;
      try
        W:=Data.Arrays['wheels'];
        for I:=0 to Def.Count-1 do begin
          Check(W.Objects[I].Get('profile',False),'missing tyre support');
          Inc(Reused,W.Objects[I].Get('from_front',0));
        end;
      finally Data.Free end;
    end;
    S:=Land.Sweeps;Q:=Land.Queries;
    for K:=1 to 12 do V.UpdatePose(Pos,D,@Land.Query,65,True);
    for K:=1 to 75 do V.Update(1/60,0.1,0.01,6,0.1,Pos,D,@Land.Query,65,False);
    Check((Land.Queries=Q)and(Land.Sweeps=S),'hidden car or repeated frame queried terrain');
    V.UpdatePose(Pos,D,@Land.Query,55,True);
    Check(Land.Sweeps-S=Def.Count,'wake used a suspended contact');
    S:=Land.Sweeps;
    V.Update(1/60,0,0,0,0,Pos,D,@Land.Query,4,True);
    Check((Land.Sweeps=S)and(Land.Queries-Q=2),'distant car entered detailed path');
    Land.Missing:=True;Inc(Land.Revision);Q:=Land.Queries;
    V.Update(1/60,0,0,0,0,Pos,D,@Land.Query,55,True);
    Check((Land.Queries-Q=Def.Count)and(Land.Sweeps-S=Def.Count),'missing surface fallback');
    Land.Missing:=False;
  finally V.Free;Scene.Free end;
end;

var M:Integer;
begin
  if ParamCount<1 then begin WriteLn('VehicleWheelProfileTests <working-app-data>');Halt(2)end;
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));
  Land:=TTerrain.Create;Catalogue:=nil;
  try
    Catalogue:=AcquireVehicleCatalogue;
    for M:=0 to VEHICLE_MODEL_COUNT-1 do RunCar(M);
    Check(Reused>500,'rear axle never reused the front contacts');
    WriteLn('PASS models=',VEHICLE_MODEL_COUNT,' checks=',Checks,' rear hits=',Reused,
      ' worst clearance mm=',WorstSink*1000:0:3,'..',WorstLift*1000:0:3);
  finally ReleaseVehicleCatalogue(Catalogue);Land.Free end;
end.

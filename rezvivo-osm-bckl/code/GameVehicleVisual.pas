unit GameVehicleVisual;
{$mode objfpc}{$H+}
interface
uses CastleVectors,X3DNodes,GamePhysicsCommon,Osm3dVehicleRig,fpjson,
  Osm3dWheelProfile,GameVehicleWheelContacts,GameVehicleShadows;
type
  { Every prepared model has a private, small rigid pose BELOW its choice.
    Moving a car therefore never updates the other nineteen model variants.
    Body/wheel geometry, appearances and textures remain USE-shared. }
  TVehicleVisual=class
  private
    type TPreparedModel=record
      Source:TGroupNode;
      Definition,RequestedDefinition:TVehicleRigDefinition;
      BodyCenter,Dimensions:TVector3;
      Placement,GroundPose,Body:TTransformNode;
      Detail:TSwitchNode;
      Anchor,Steer,Spin:array[0..MaxVehicleWheels-1]of TTransformNode;
    end;
    var FModels:array of TPreparedModel;
    FModelsSealed:Boolean;
    FDefinition:TVehicleRigDefinition;
    FPlacement,FGroundPose,FBody:TTransformNode;
    FAnchor,FSteer,FSpin:array[0..MaxVehicleWheels-1]of TTransformNode;
    FModelChoice,FCabin:TSwitchNode;
    FPublishedSteerRotation,FPublishedSpinRotation:array[0..MaxVehicleWheels-1]of TVector4;
    FPhase:array[0..MaxVehicleWheels-1]of Double;
    FSteerAngle,FGroundResidual,FTravel:array[0..MaxVehicleWheels-1]of Single;
    FSampleValid:array[0..MaxVehicleWheels-1]of Boolean;
    FHeight,FHeightVelocity,FPitch,FPitchVelocity,FRoll,FRollVelocity:Single;
    FTargetHeight,FTargetPitch,FTargetRoll:Single;
    FBodyPitch,FBodyPitchVelocity,FBodyRoll,FBodyRollVelocity:Single;
    FDetail,FCurvature,FPreviousSpeed,FQueryTime,FPixels:Single;
    FPendingDt,FAcceleration,FYawRate:Single;
    FReady,FSpinActive,FContactsActive,FSuspended:Boolean;
    FQueries:Integer;
    FSurface:TWheelSurface;
    FTyres:TVehicleWheelContacts;
    FUseProfile:Boolean;
    function ModelIndex(Source:TGroupNode;const Definition:TVehicleRigDefinition;
      const Dimensions:TVector3):Integer;
    procedure SampleGround(const Position,Direction:TVector3;Query:TGroundQueryFunc);
  public
    Root:TGroupNode; { owned by parent/scene, not by this state object }
    constructor Create(Parent:TTransformNode;Source:TGroupNode;
      const Definition:TVehicleRigDefinition;const Dimensions:TVector3);
    { Prepare every permitted model before loading the enclosing scene.
      Choices USE-share catalogue meshes. Each choice's mutable transforms
      contain only that model. Sealing forbids live topology changes at spawn. }
    procedure PrepareModel(Source:TGroupNode;const Definition:TVehicleRigDefinition;
      const Dimensions:TVector3);
    procedure SealModels;
    { Select a prepared body/wheel branch and update numerical rig settings.
      This keeps the enclosing scene's TShapes and GL resources alive. }
    procedure Configure(Source:TGroupNode;const Definition:TVehicleRigDefinition;
      const Dimensions:TVector3);
    { The outer parent holds shared effects and stays fixed. Put position
      and yaw on the SELECTED model, above its ground/suspension pose. }
    procedure PublishPlacement(const Position:TVector3;Yaw:Single);
    procedure Reset(Speed:Single);
    { Simulation never touches the scene graph. Phases and steering remain
      current while the car is outside the main camera's view. }
    procedure AdvanceMotion(Dt,Travel,YawTravel,Speed,PlannedCurvature:Single);
    { Call with the final render camera, before reflection/shadow collection.
      Hidden cars do not sample suspension or publish any transforms. }
    procedure UpdatePose(const Position,Direction:TVector3;Query:TGroundQueryFunc;
      WheelPixels:Single;Visible:Boolean);
    procedure Update(Dt,Travel,YawTravel,Speed,PlannedCurvature:Single;const Position,Direction:TVector3;
      Query:TGroundQueryFunc;WheelPixels:Single;Visible:Boolean);
    procedure AppendShadow(var Dest:TVehicleShadows;const Camera,Position,Direction,Size:TVector3);
    function Diagnostics:TJSONObject;
    property WheelSurface:TWheelSurface read FSurface write FSurface;
    property Pitch:Single read FPitch;
    property Roll:Single read FRoll;
    property MaxRadius:Single read FDefinition.MaxRadius;
    property Wheelbase:Single read FDefinition.Wheelbase;
  end;
implementation
uses SysUtils,Math,Osm3dVehicleData,Osm3dVehicleRender;

procedure Spring(var Value,Velocity:Single;Target,Omega,Dt:Single);inline;
var Error,Aux,Decay:Single;
begin
  { Exact critically damped solution, no unstable explicit Euler integration. }
  Error:=Value-Target;Aux:=Velocity+Omega*Error;Decay:=Exp(-Omega*Dt);
  Value:=Target+(Error+Aux*Dt)*Decay;
  Velocity:=(Velocity-Omega*Aux*Dt)*Decay;
end;

function Ease(A,B,V:Single):Single;inline;
begin Result:=EnsureRange((V-A)/(B-A),0,1);Result:=Result*Result*(3-2*Result) end;

procedure Translate(Node:TTransformNode;const Value:TVector3);inline;
begin if(Node.Translation-Value).LengthSqr>1e-12 then Node.Translation:=Value end;
procedure Rotate(Node:TTransformNode;const Value:TVector4);inline;
begin if(Node.Rotation-Value).LengthSqr>1e-12 then Node.Rotation:=Value end;

constructor TVehicleVisual.Create(Parent:TTransformNode;Source:TGroupNode;
  const Definition:TVehicleRigDefinition;const Dimensions:TVector3);
var I:Integer;
begin
  inherited Create;
  for I:=0 to MaxVehicleWheels-1 do begin
    FPublishedSteerRotation[I]:=Vector4(0,1,0,0);
    FPublishedSpinRotation[I]:=Vector4(1,0,0,0);
  end;
  { Build offline and attach once. Attaching every empty transform separately
    used to rebuild the live scene repeatedly during a single car spawn. }
  Root:=TGroupNode.Create;
  try
    FModelChoice:=TSwitchNode.Create;FModelChoice.WhichChoice:=-1;
    Root.AddChildren(FModelChoice);
    Configure(Source,Definition,Dimensions);Parent.AddChildren(Root);
  except
    Root.FreeIfUnused;Root:=nil;raise;
  end;
end;

function TVehicleVisual.ModelIndex(Source:TGroupNode;const Definition:TVehicleRigDefinition;
  const Dimensions:TVector3):Integer;
  function SameRig(const A,B:TVehicleRigDefinition):Boolean;
  var J:Integer;
  begin
    Result:=(A.Count=B.Count)and(A.BodyName=B.BodyName)and
      (A.FrontZ=B.FrontZ)and(A.RearZ=B.RearZ)and
      (A.Wheelbase=B.Wheelbase)and(A.MaxRadius=B.MaxRadius);
    if not Result then Exit;
    for J:=0 to MaxVehicleWheels-1 do
      if(A.Wheels[J].Pivot.X<>B.Wheels[J].Pivot.X)or
        (A.Wheels[J].Pivot.Y<>B.Wheels[J].Pivot.Y)or
        (A.Wheels[J].Pivot.Z<>B.Wheels[J].Pivot.Z)or
        (A.Wheels[J].Radius<>B.Wheels[J].Radius)or
        (A.Wheels[J].Steerable<>B.Wheels[J].Steerable)or
        (A.Wheels[J].GeometryName<>B.Wheels[J].GeometryName)then Exit(False);
  end;
var I:Integer;
begin
  for I:=0 to High(FModels)do
    if(FModels[I].Source=Source)and(FModels[I].Dimensions.X=Dimensions.X)and
      (FModels[I].Dimensions.Y=Dimensions.Y)and(FModels[I].Dimensions.Z=Dimensions.Z)and
      SameRig(FModels[I].RequestedDefinition,Definition)then Exit(I);
  Result:=-1;
end;

procedure TVehicleVisual.PrepareModel(Source:TGroupNode;const Definition:TVehicleRigDefinition;
  const Dimensions:TVector3);
var I,Index:Integer;Body,Detail:TAbstractChildNode;Model:TPreparedModel;
  Wheels:array[0..MaxVehicleWheels-1]of TAbstractChildNode;
begin
  if ModelIndex(Source,Definition,Dimensions)>=0 then Exit;
  if FModelsSealed then
    raise Exception.Create('Traffic models must be prepared before scene load');
  Model:=Default(TPreparedModel);
  Model.Source:=Source;Model.Definition:=Definition;Model.RequestedDefinition:=Definition;
  Model.Dimensions:=Dimensions;Model.BodyCenter:=Vector3(0,0,0);
  Body:=nil;FillChar(Wheels,SizeOf(Wheels),0);
  if(Model.Definition.Count>0)and(Model.Definition.Count<=MaxVehicleWheels)then begin
    Body:=Source.FindNode(TAbstractChildNode,Model.Definition.BodyName,[fnNilOnMissing]) as TAbstractChildNode;
    for I:=0 to Model.Definition.Count-1 do begin
      Wheels[I]:=Source.FindNode(TAbstractChildNode,Model.Definition.Wheels[I].GeometryName,
        [fnNilOnMissing]) as TAbstractChildNode;
      if Wheels[I]=nil then Body:=nil;
    end;
  end;
  if Body=nil then begin
    { An older external asset remains renderable, without touching its nodes. }
    Model.Definition:=Default(TVehicleRigDefinition);
    Model.Definition.FrontZ:=Dimensions.Z*0.31;Model.Definition.RearZ:=-Model.Definition.FrontZ;
    Model.Definition.Wheelbase:=Max(0.5,Dimensions.Z*0.62);Model.Definition.MaxRadius:=0.35;
    Body:=Source;FillChar(Wheels,SizeOf(Wheels),0);
  end else
    Model.BodyCenter:=Vector3(0,0.65,(Model.Definition.FrontZ+Model.Definition.RearZ)*0.5);
  { The previous layout put one mutable placement/rig above switches with
    ALL models. CGE propagates a transform through inactive choices too,
    so one moving car dirtied twenty bodies and wheel sets every frame.
    Here each prepared branch owns its pose and shares only immutable meshes.
    Only actual wheels need transforms; a no-rig fallback is just a body. }
  { Reserve the record before attaching the matching choice. Allocation
    failure must not leave a choice with no catalogue entry. }
  Index:=Length(FModels);SetLength(FModels,Index+1);
  try
    Model.Placement:=TTransformNode.Create;
    Model.GroundPose:=TTransformNode.Create;Model.Placement.AddChildren(Model.GroundPose);
    Model.Body:=TTransformNode.Create;Model.Body.Center:=Model.BodyCenter;
    Model.GroundPose.AddChildren(Model.Body);Model.Body.AddChildren(Body);
    if Body<>Source then begin
      Detail:=Source.FindNode(TShapeNode,'RV_CabinDetail',[fnNilOnMissing]) as TShapeNode;
      if Detail<>nil then begin
        Model.Detail:=TSwitchNode.Create;Model.Detail.WhichChoice:=0;
        Model.Body.AddChildren(Model.Detail);Model.Detail.AddChildren(Detail);
      end;
    end;
    for I:=0 to Model.Definition.Count-1 do begin
      Model.Anchor[I]:=TTransformNode.Create;Model.GroundPose.AddChildren(Model.Anchor[I]);
      Model.Steer[I]:=TTransformNode.Create;Model.Anchor[I].AddChildren(Model.Steer[I]);
      Model.Spin[I]:=TTransformNode.Create;Model.Steer[I].AddChildren(Model.Spin[I]);
      Model.Anchor[I].Translation:=Model.Definition.Wheels[I].Pivot;
      Model.Spin[I].AddChildren(Wheels[I]);
    end;
    FModels[Index]:=Model;
    FModelChoice.AddChildren(Model.Placement);
  except
    SetLength(FModels,Index);
    if Model.Placement<>nil then begin
      if FModelChoice.FdChildren.IndexOf(Model.Placement)>=0 then begin
        { AddChildren may notify a scene after attachment. RemoveChildren
          normally frees its last child: pin it until explicit cleanup. }
        Model.Placement.KeepExistingBegin;
        try FModelChoice.RemoveChildren(Model.Placement);
        finally Model.Placement.KeepExistingEnd end;
      end;
      Model.Placement.FreeIfUnused;
    end;
    raise;
  end;
end;

procedure TVehicleVisual.SealModels;
begin FModelsSealed:=True end;

procedure TVehicleVisual.Configure(Source:TGroupNode;const Definition:TVehicleRigDefinition;
  const Dimensions:TVector3);
var I,Index:Integer;
  PreviousPlacement,PreviousGround,PreviousBody:TTransformNode;
begin
  Index:=ModelIndex(Source,Definition,Dimensions);
  if Index<0 then begin
    PrepareModel(Source,Definition,Dimensions);Index:=ModelIndex(Source,Definition,Dimensions);
  end;
  PreviousPlacement:=FPlacement;PreviousGround:=FGroundPose;PreviousBody:=FBody;
  { Keep the last published rotation for every axle, including axles absent
    from an intervening model (six wheels -> four wheels -> six wheels). }
  for I:=0 to MaxVehicleWheels-1 do begin
    if FSteer[I]<>nil then FPublishedSteerRotation[I]:=FSteer[I].Rotation;
    if FSpin[I]<>nil then FPublishedSpinRotation[I]:=FSpin[I].Rotation;
  end;
  FTyres.Clear;FUseProfile:=False;
  FDefinition:=FModels[Index].Definition;
  FPlacement:=FModels[Index].Placement;FGroundPose:=FModels[Index].GroundPose;FBody:=FModels[Index].Body;
  FAnchor:=FModels[Index].Anchor;FSteer:=FModels[Index].Steer;FSpin:=FModels[Index].Spin;
  { Preserve Configure's old contract: selecting another geometry does not
    reset world placement or the current pose. Reset remains explicit.
    Copy from the actual previous branch, not a global last-position cache:
    A -> B -> A at the same world position must never reveal stale A. }
  if PreviousPlacement<>nil then begin
    Translate(FPlacement,PreviousPlacement.Translation);Rotate(FPlacement,PreviousPlacement.Rotation);
    Translate(FGroundPose,PreviousGround.Translation);Rotate(FGroundPose,PreviousGround.Rotation);
    Rotate(FBody,PreviousBody.Rotation);
  end;
  for I:=0 to MaxVehicleWheels-1 do begin
    if FAnchor[I]=nil then Continue;
    Translate(FAnchor[I],FDefinition.Wheels[I].Pivot);
    Rotate(FSteer[I],FPublishedSteerRotation[I]);
    Rotate(FSpin[I],FPublishedSpinRotation[I]);
  end;
  FCabin:=FModels[Index].Detail;
  FModelChoice.WhichChoice:=Index;
end;

procedure TVehicleVisual.PublishPlacement(const Position:TVector3;Yaw:Single);
begin
  Translate(FPlacement,Position);Rotate(FPlacement,Vector4(0,1,0,Yaw));
end;

procedure TVehicleVisual.Reset(Speed:Single);
var I:Integer;
begin
  FTyres.Clear;FUseProfile:=False;
  FillChar(FPhase,SizeOf(FPhase),0);FillChar(FSteerAngle,SizeOf(FSteerAngle),0);
  FillChar(FGroundResidual,SizeOf(FGroundResidual),0);FillChar(FTravel,SizeOf(FTravel),0);
  FillChar(FSampleValid,SizeOf(FSampleValid),0);
  FHeight:=0;FHeightVelocity:=0;FPitch:=0;FPitchVelocity:=0;FRoll:=0;FRollVelocity:=0;
  FTargetHeight:=0;FTargetPitch:=0;FTargetRoll:=0;
  FBodyPitch:=0;FBodyPitchVelocity:=0;FBodyRoll:=0;FBodyRollVelocity:=0;
  FDetail:=0;FCurvature:=0;FPreviousSpeed:=Speed;FQueryTime:=0;
  FReady:=False;FSpinActive:=False;FContactsActive:=False;FSuspended:=True;
  FPendingDt:=0;FAcceleration:=0;FYawRate:=0;FQueries:=0;FPixels:=0;
  Translate(FGroundPose,Vector3(0,0,0));Rotate(FGroundPose,Vector4(0,1,0,0));
  Rotate(FBody,Vector4(0,1,0,0));
  for I:=0 to MaxVehicleWheels-1 do begin
    FPublishedSteerRotation[I]:=Vector4(0,1,0,0);
    FPublishedSpinRotation[I]:=Vector4(1,0,0,0);
  end;
  for I:=0 to FDefinition.Count-1 do begin
    Translate(FAnchor[I],FDefinition.Wheels[I].Pivot);
    Rotate(FSteer[I],Vector4(0,1,0,0));Rotate(FSpin[I],Vector4(1,0,0,0));
  end;
end;

procedure TVehicleVisual.SampleGround(const Position,Direction:TVector3;Query:TGroundQueryFunc);
var I,N:Integer;Right,P,Local:TVector3;Y,MeanX,MeanZ,MeanH,XX,ZZ,XZ,XH,ZH,
  X,Z,H,Det,SlopeX,SlopeZ,FrontH,RearH,Intercept:Single;
  Probe:array[0..MaxVehicleWheels-1]of TVector3;
  Frame:TVehicleRoadFrame;Straight:Boolean;
begin
  if not Assigned(Query)then Exit;
  { Local +X of the GLB, not TrafficRight (OSM's handed lane convention). }
  Right:=Vector3(Direction.Z,0,-Direction.X);
  if not FContactsActive then begin
    FrontH:=Position.Y;RearH:=Position.Y;
    P:=Position+Direction*FDefinition.FrontZ;Inc(FQueries);
    if Query(P.X,P.Z,Position.Y,Y)and(Abs(Y-Position.Y)<3)then FrontH:=Y;
    P:=Position+Direction*FDefinition.RearZ;Inc(FQueries);
    if Query(P.X,P.Z,Position.Y,Y)and(Abs(Y-Position.Y)<3)then RearH:=Y;
    FTargetPitch:=-ArcTan2(FrontH-RearH,FDefinition.Wheelbase);
    FTargetRoll:=0;
    FTargetHeight:=EnsureRange(RearH-Position.Y+
      (FrontH-RearH)*(-FDefinition.RearZ/FDefinition.Wheelbase),-0.25,0.25);
    Exit;
  end;
  Frame.SetAngles(FPitch,FRoll);
  Straight:=(Abs(FCurvature)<0.016)and(Abs(FYawRate)<0.075);
  if FUseProfile then FTyres.Prepare(FDefinition);
  MeanX:=0;MeanZ:=0;MeanH:=0;N:=0;
  for I:=0 to FDefinition.Count-1 do begin
    Local:=FDefinition.Wheels[I].Pivot;Local.Y:=0;
    Local:=Frame.Rotate(Local);
    FSampleValid[I]:=FUseProfile and FTyres.Sample(I,FSurface,FDefinition,
      Frame,Position,Direction,Right,Local,FSteerAngle[I],Straight,Y,FQueries);
    if not FSampleValid[I]then begin
      P:=Position+Right*Local.X+Direction*Local.Z;Inc(FQueries);
      FSampleValid[I]:=Query(P.X,P.Z,Position.Y,Y)and(Abs(Y-Position.Y)<3);
    end;
    if not FSampleValid[I]then Continue;
    Probe[I]:=Vector3(Local.X,Y-Position.Y,Local.Z);
    MeanX:=MeanX+Local.X;MeanZ:=MeanZ+Local.Z;MeanH:=MeanH+Probe[I].Y;Inc(N);
  end;
  if N<3 then begin FillChar(FSampleValid,SizeOf(FSampleValid),0);Exit end;
  MeanX:=MeanX/N;MeanZ:=MeanZ/N;MeanH:=MeanH/N;
  XX:=0;ZZ:=0;XZ:=0;XH:=0;ZH:=0;
  for I:=0 to FDefinition.Count-1 do if FSampleValid[I]then begin
    X:=Probe[I].X-MeanX;Z:=Probe[I].Z-MeanZ;
    H:=Probe[I].Y-MeanH;
    XX:=XX+X*X;ZZ:=ZZ+Z*Z;XZ:=XZ+X*Z;XH:=XH+X*H;ZH:=ZH+Z*H;
  end;
  Det:=XX*ZZ-XZ*XZ;
  if Det<0.0001 then begin FillChar(FSampleValid,SizeOf(FSampleValid),0);Exit end;
  SlopeX:=(XH*ZZ-ZH*XZ)/Det;SlopeZ:=(ZH*XX-XH*XZ)/Det;
  FTargetPitch:=EnsureRange(-ArcTan(SlopeZ),-0.5,0.5);
  FTargetRoll:=EnsureRange(ArcTan(SlopeX*Cos(FTargetPitch)),-0.3,0.3);
  Intercept:=MeanH-SlopeX*MeanX-SlopeZ*MeanZ;
  FTargetHeight:=EnsureRange(Intercept,-0.25,0.25);
  { Separate the road plane from its local bumps. Comparing an unrotated
    ground sample with a rotated axle creates false suspension on every slope. }
  for I:=0 to FDefinition.Count-1 do if FSampleValid[I]then
    FGroundResidual[I]:=Probe[I].Y-(Intercept+SlopeX*Probe[I].X+SlopeZ*Probe[I].Z);
end;

procedure TVehicleVisual.AdvanceMotion(Dt,Travel,YawTravel,Speed,PlannedCurvature:Single);
var I:Integer;WheelDistance,TargetAngle,SteerAlpha:Single;P:TVector3;
begin
  if Dt<=0 then Exit;
  FPendingDt:=FPendingDt+Dt;
  FCurvature:=EnsureRange(PlannedCurvature,-0.5,0.5);
  if Travel>1e-7 then FCurvature:=FCurvature+
    (EnsureRange(YawTravel/Travel,-0.5,0.5)-FCurvature)*Ease(0.1,0.5,Speed);
  FAcceleration:=EnsureRange((Speed-FPreviousSpeed)/Max(Dt,0.001),-6,4);
  FPreviousSpeed:=Speed;FYawRate:=YawTravel/Max(Dt,0.001);
  SteerAlpha:=1-Exp(-16*Dt);
  for I:=0 to FDefinition.Count-1 do begin
    P:=FDefinition.Wheels[I].Pivot;
    WheelDistance:=Travel;
    if Abs(YawTravel)>1e-8 then
      WheelDistance:=Sqrt(Sqr(Travel-YawTravel*P.X)+Sqr(YawTravel*(P.Z-FDefinition.RearZ)));
    if Travel<=0 then WheelDistance:=0;
    FPhase[I]:=FPhase[I]+WheelDistance/FDefinition.Wheels[I].Radius;
    FPhase[I]:=FPhase[I]-Floor(FPhase[I]/(2*Pi))*(2*Pi);
    TargetAngle:=0;
    if FDefinition.Wheels[I].Steerable then
      TargetAngle:=EnsureRange(ArcTan2(FDefinition.Wheelbase*FCurvature,
        Max(0.25,1-P.X*FCurvature)),-0.70,0.70);
    FSteerAngle[I]:=FSteerAngle[I]+(TargetAngle-FSteerAngle[I])*SteerAlpha;
  end;
end;

procedure TVehicleVisual.UpdatePose(const Position,Direction:TVector3;
  Query:TGroundQueryFunc;WheelPixels:Single;Visible:Boolean);
var I:Integer;Dt,TargetDetail,Alpha,Offset,UpY,QueryInterval,TravelAlpha:Single;
  P:TVector3;Pose:TTileVehicle;WasContacts,WasSpin,Waking,WasProfile,Fitted:Boolean;
  Frame:TVehicleRoadFrame;Right:TVector3;
begin
  FQueries:=0;FPixels:=WheelPixels;Dt:=FPendingDt;FPendingDt:=0;
  if not Visible then begin
    { No stale road plane or spring history may leak into a different road
      when the camera returns. Numeric wheel phases/steering are untouched. }
    if FUseProfile then begin FTyres.Clear;FUseProfile:=False end;
    FSuspended:=True;FReady:=False;FQueryTime:=0;
    FSpinActive:=False;FContactsActive:=False;
    Exit;
  end;
  Waking:=FSuspended;FSuspended:=False;WasContacts:=FContactsActive;WasSpin:=FSpinActive;
  { Reuse the projected wheel size already computed for the tyres. A
    13 px wheel corresponds to a plate only two to three pixels high. }
  if FCabin<>nil then begin
    if (WheelPixels>=15)and(FCabin.WhichChoice<>0) then FCabin.WhichChoice:=0
    else if (WheelPixels<11)and(FCabin.WhichChoice=0) then FCabin.WhichChoice:=-1;
  end;
  { Hysteresis is measured in physical output pixels, not arbitrary metres. }
  FSpinActive:=(WheelPixels>=5)or(FSpinActive and(WheelPixels>=3));
  FContactsActive:=(FDefinition.Count>0)and
    ((WheelPixels>=12)or(FContactsActive and(WheelPixels>=8)));
  WasProfile:=FUseProfile;
  FUseProfile:=FContactsActive and Assigned(Query)and FSurface.Active;
  if WasProfile and not FUseProfile then FTyres.Clear;
  if Waking then begin
    FHeightVelocity:=0;FPitchVelocity:=0;FRollVelocity:=0;
    FBodyPitchVelocity:=0;FBodyRollVelocity:=0;
    FTargetHeight:=0;FTargetPitch:=0;FTargetRoll:=0;FPitch:=0;FRoll:=0;
    FillChar(FSampleValid,SizeOf(FSampleValid),0);
    FillChar(FGroundResidual,SizeOf(FGroundResidual),0);
    FillChar(FTravel,SizeOf(FTravel),0);
  end;
  if(FContactsActive<>WasContacts)or(WasProfile<>FUseProfile)or not FReady then FQueryTime:=0;
  if(Dt<=0)and FReady and(FContactsActive=WasContacts)and(FSpinActive=WasSpin)
    and(FUseProfile=WasProfile)then Exit;
  FQueryTime:=FQueryTime-Dt;
  if FUseProfile then begin
    { Resolve each displayed position. A timed height sample can hold a
      wheel behind the kerb by half a metre at normal driving speed. }
    SampleGround(Position,Direction,Query);
  end else if FQueryTime<=0 then begin
    SampleGround(Position,Direction,Query);
    if FContactsActive then QueryInterval:=0.05 else QueryInterval:=0.2;
    { Preserve the fractional remainder at any frame rate. A long pause does
      not cause catch-up queries: at most one set of contacts per frame. }
    FQueryTime:=FQueryTime+QueryInterval;
    if FQueryTime<=0 then FQueryTime:=QueryInterval;
  end;
  if not FReady then begin
    FHeight:=FTargetHeight;FPitch:=FTargetPitch;FRoll:=FTargetRoll;FReady:=True;
  end;
  Spring(FHeight,FHeightVelocity,FTargetHeight,12,Dt);
  Spring(FPitch,FPitchVelocity,FTargetPitch,16,Dt);
  Spring(FRoll,FRollVelocity,FTargetRoll,16,Dt);
  TargetDetail:=0;if FContactsActive then TargetDetail:=Ease(8,18,WheelPixels);
  if Waking then begin
    FDetail:=TargetDetail;
    FBodyPitch:=EnsureRange(-FAcceleration*0.007,-0.035,0.045);
    FBodyRoll:=EnsureRange(FPreviousSpeed*FYawRate*0.006,-0.045,0.045);
  end;
  Alpha:=1-Exp(-10*Dt);FDetail:=FDetail+(TargetDetail-FDetail)*Alpha;
  { Load transfer: braking dips the nose, a turn rolls the body outwards.
    No clock-driven wobble is applied to a stopped car on flat ground. }
  Spring(FBodyPitch,FBodyPitchVelocity,EnsureRange(-FAcceleration*0.007,-0.035,0.045),10,Dt);
  Spring(FBodyRoll,FBodyRollVelocity,EnsureRange(FPreviousSpeed*FYawRate*0.006,-0.045,0.045),9,Dt);
  Pose:=Default(TTileVehicle);Pose.Pitch:=FPitch;Pose.Roll:=FRoll;
  Translate(FGroundPose,Vector3(0,FHeight,0));Rotate(FGroundPose,VehicleRotation(Pose));
  Pose.Pitch:=FBodyPitch*FDetail;Pose.Roll:=FBodyRoll*FDetail;
  Rotate(FBody,VehicleRotation(Pose));
  UpY:=Max(0.7,Cos(FPitch)*Cos(FRoll));
  TravelAlpha:=1-Exp(-35*Dt);
  if FUseProfile then begin
    Frame.SetAngles(FPitch,FRoll);
    Right:=Vector3(Direction.Z,0,-Direction.X);
  end;
  for I:=0 to FDefinition.Count-1 do begin
    P:=FDefinition.Wheels[I].Pivot;Offset:=0;
    Fitted:=FUseProfile and FSampleValid[I] and FTyres.Wheels[I].Fit(
      FDefinition.Wheels[I],Frame,Position,Direction,Right,FHeight,Offset);
    if not Fitted and FSampleValid[I]then begin
      { Vertical residual projected onto the road normal. Local suspension
        moves along that normal, including its horizontal component. }
      Offset:=EnsureRange(FGroundResidual[I]*UpY,-0.16,0.16)*FDetail;
    end;
    if Waking or Fitted then FTravel[I]:=Offset
    else FTravel[I]:=FTravel[I]+(Offset-FTravel[I])*TravelAlpha;
    Translate(FAnchor[I],P+Vector3(0,FTravel[I],0));
    { Steering can change while waiting; it does not share the spin LOD switch. }
    Rotate(FSteer[I],Vector4(0,1,0,FSteerAngle[I]));
    if FSpinActive then Rotate(FSpin[I],Vector4(1,0,0,FPhase[I]));
  end;
end;

procedure TVehicleVisual.Update(Dt,Travel,YawTravel,Speed,PlannedCurvature:Single;
  const Position,Direction:TVector3;Query:TGroundQueryFunc;WheelPixels:Single;Visible:Boolean);
begin
  AdvanceMotion(Dt,Travel,YawTravel,Speed,PlannedCurvature);
  UpdatePose(Position,Direction,Query,WheelPixels,Visible);
end;

procedure TVehicleVisual.AppendShadow(var Dest:TVehicleShadows;
  const Camera,Position,Direction,Size:TVector3);
begin
  if FReady and not FSuspended then
    Dest.Add(Camera,Position,Direction,Size,FHeight,FPitch,FRoll,FDefinition);
end;

function TVehicleVisual.Diagnostics:TJSONObject;
var I:Integer;Rows:TJSONArray;W:TJSONObject;Hub:TVector3;
begin
  Result:=TJSONObject.Create;Result.Add('wheel_count',FDefinition.Count);
  Result.Add('cabin_detail',(FCabin<>nil) and (FCabin.WhichChoice=0));
  Result.Add('wheel_pixels',FPixels);Result.Add('wheel_animation',FSpinActive);
  Result.Add('suspension_contacts',FContactsActive);Result.Add('suspension_weight',FDetail);
  Result.Add('visual_suspended',FSuspended);
  Result.Add('wheel_profile',FUseProfile);
  Result.Add('ground_queries',FQueries);Result.Add('curvature',FCurvature);
  Result.Add('road_pitch',FPitch);Result.Add('road_roll',FRoll);
  Result.Add('body_pitch',FBodyPitch*FDetail);Result.Add('body_roll',FBodyRoll*FDetail);
  Result.Add('body_heave',FHeight);Rows:=TJSONArray.Create;
  for I:=0 to FDefinition.Count-1 do begin
    W:=TJSONObject.Create;W.Add('radius',FDefinition.Wheels[I].Radius);
    W.Add('phase',FPhase[I]);W.Add('steer',FSteerAngle[I]);W.Add('travel',FTravel[I]);
    if FUseProfile and(I<Length(FTyres.Wheels))then with FTyres.Wheels[I]do begin
      W.Add('profile',Run.Profile<>nil);
      W.Add('sweeps',Int64(Track.Stats.Sweeps));
      W.Add('from_front',Int64(Track.Stats.FrontHits));
      W.Add('own_hits',Int64(Track.Stats.OwnHits));
    end;
    { Report the centre from the actual published transforms only when
      diagnostics are requested. No terrain sampling or per-frame tracking. }
    if FContactsActive and (FPlacement<>nil) and (FGroundPose<>nil) and (FAnchor[I]<>nil) then begin
      Hub:=FPlacement.Translation+RotatePointAroundAxis(FPlacement.Rotation,
        FGroundPose.Translation+RotatePointAroundAxis(FGroundPose.Rotation,FAnchor[I].Translation));
      W.Add('hub',TJSONArray.Create([Hub.X,Hub.Y,Hub.Z]));
    end;
    W.Add('ground_valid',FSampleValid[I]);Rows.Add(W);
  end;
  Result.Add('wheels',Rows);
end;
end.

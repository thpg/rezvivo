program PedalCatamaranTests;

{$mode objfpc}{$H+}

uses Classes, SysUtils, Math, CastleVectors, CastleFilesUtils, CastleBoxes,
  X3DNodes, BikeParametric, BikePedalCatamaran, GameBotShadow, GameShadowPose,
  BikeFamilies, BikeGeometryLib;

var Checks:Integer;

procedure Check(Ok:Boolean;const Msg:String);
begin
  Inc(Checks);
  if not Ok then raise Exception.Create(Msg);
end;

function Transform(Root:TX3DNode; const Name:string):TTransformNode;
begin
  Result:=Root.FindNode(TTransformNode,Name,[fnNilOnMissing]) as TTransformNode;
end;

procedure CheckDrive;
var Boat:TPedalCatamaran; Root,Wheel,Crank,Right,Left:TTransformNode;
    Seat,PedalR,PedalL,D,A,B:TVector3; Angle:Single; I:Integer;
begin
  Boat:=Default(TPedalCatamaran);
  Root:=TTransformNode.Create;
  try
    Seat:=Vector3(-0.174,0.676,0);
    Boat.Build(Root,Seat,Vector3(0.17,0,0),Vector3(-0.17,0,0),0.097);
    Check(Abs((Boat.Layout.Seat-Boat.Layout.Drive).Length-Seat.Length)<1e-5,
      'leg reach changed');
    Wheel:=Transform(Root,'PaddleWheel');
    Crank:=Transform(Root,'PedalCrank');
    Right:=Transform(Root,'FootplateR');
    Left:=Transform(Root,'FootplateL');
    Check((Wheel<>nil) and (Crank<>nil) and (Right<>nil) and (Left<>nil),'missing joint');
    for I:=0 to 72 do begin
      Angle:=I*(Pi/36);
      D:=Vector3(Cos(Angle)*0.17,Sin(Angle)*0.17,0.097);
      PedalR:=Boat.Layout.Drive+D;
      PedalL:=Boat.Layout.Drive-D;
      Boat.Pedal(Angle,0.18,-0.05,PedalR,PedalL);
      Check((Right.Translation-PedalR).Length<0.0001,'right shoe lost contact');
      Check((Left.Translation-PedalL).Length<0.0001,'left shoe lost contact');
      Check(Abs(Wheel.Rotation.W-Crank.Rotation.W)<0.0001,'paddle and crank phases differ');
      Check((Abs(Right.Rotation.W-0.18)<1e-5) and
        (Abs(Left.Rotation.W+0.05)<1e-5),'ankle pitch not transmitted');
      Boat.Steer(0.25*Sin(Angle),A,B);
      Check(Abs((A-B).Length-0.472)<1e-5,'bar width changed');
      Check((A.Z>0) and (B.Z<0),'hands crossed');
    end;
  finally Root.Free end;
end;

procedure CheckVehicle(Bike:TBikeInstance; Shadow:TBotShadow);
var Root,Node:TTransformNode; Fit:TCatamaranLayout; Pose:TShadowPose;
    Box:TBox3D; I:Integer; Saved:TBikePlaybackState;
begin
  Check(not Bike.OnCatamaran,'new bicycle has a boat');
  Check(Transform(Bike.Scene.RootNode,'PedalCatamaran')=nil,'boat built on land');
  Bike.OnCatamaran:=True;
  Check(Bike.OnCatamaran,'no water mode');
  Root:=Transform(Bike.Scene.RootNode,'PedalCatamaran');
  Check(Root<>nil,'missing boat');
  Fit:=Bike.CatamaranLayout;
  Check((Fit.Seat.Y>0.67) and (Fit.Seat.X<Fit.Drive.X-0.15),'unsafe seat position');
  Check(not Bike.NeedsFooting,'foot support requested in water');
  ReadShadowPose(Bike,nil,Pose,False);
  Check((Pose.WheelCount=0) and (Pose.Count=6),'wheel shadow or missing deck');
  Shadow.UpdatePose(Bike);
  Box:=Shadow.BoundingBox;
  Check((Box.Size.X>2.55) and (Box.Size.Z>1.3),'float shadow span');
  ReadShadowPose(Bike,nil,Pose,True);
  Check((Pose.WheelCount=0) and (Pose.Count=2),'distant shadow budget');
  Saved:=Bike.CaptureReplay;
  for I:=1 to 5 do begin
    Bike.OnCatamaran:=False;
    ReadShadowPose(Bike,nil,Pose);
    Check(Pose.WheelCount=2,'missing wheels after landing');
    Bike.OnCatamaran:=True;
    Node:=Transform(Bike.Scene.RootNode,'PedalCatamaran');
    Check(Root=Node,'hull rebuilt at the next crossing');
  end;
  Bike.OnCatamaran:=False;
  Bike.RestoreReplay(Saved);
  Check(Bike.OnCatamaran,'replay lost the vessel');
  Bike.Clear;
  Check(not Bike.OnCatamaran,'water mode after Clear');
  Check(Transform(Bike.Scene.RootNode,'PedalCatamaran')=nil,'stale hull after Clear');
end;

var Owner:TComponent;Bike:TBikeInstance;Shadow:TBotShadow;
    Geos:TBikeGeometryList;Info:TBikeModelInfo;Family:TBikeFamily;I:Integer;
    Catalogue:TX3DRootNode;
begin
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
  CheckDrive;
  Catalogue:=TX3DRootNode.Create;
  try
    AddCatamaranShaderSample(Catalogue);
    Check(Catalogue.FindNode(TIndexedFaceSetNode,'',[fnNilOnMissing])<>nil,'catalogue geometry');
  finally Catalogue.Free end;
  Owner:=TComponent.Create(nil);
  Bike:=TBikeInstance.Create(Owner);
  Shadow:=TBotShadow.Create(nil);
  try
    for Family:=Low(Family) to High(Family) do begin
      Check(LoadBikeModel(BikeFamilyId(Family),Info,Geos),'cannot load model');
      try
        for I:=0 to Geos.Count-1 do begin
          if (I<>0) and (I<>Geos.Count-1) then Continue;
          ConfigureBikeGeometry(Bike,Geos[I],Info);
          Bike.DetailLevel:=I mod 4;
          Bike.Build(TBikeInstance.PrepareBuildComps(Bike.Preset),DefaultBikeColors,nil);
          CheckVehicle(Bike,Shadow);
        end;
      finally Geos.Free end;
    end;
    Bike.BuildWithLOD(RoadBikeComponents,DefaultBikeColors,nil,15,40,80);
    CheckVehicle(Bike,Shadow);
  finally Shadow.Free;Bike.Free;Owner.Free end;
  WriteLn('PASS pedal catamaran, ',Checks,' checks');
end.

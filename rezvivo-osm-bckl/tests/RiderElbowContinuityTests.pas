program RiderElbowContinuityTests;

{$mode objfpc}{$H+}

{ Regression for rejected wrist IK refinements. Build with the Windows release unit paths.
  Run from rezvivo-osm-bckl with its packaged data. No renderer or trainer. }

uses Classes, SysUtils, Math, fpjson, jsonparser, CastleFilesUtils, CastleViewport,
  TripoRig, BikeParametric, BikeGeometryLib, BikeFamilies, RiderBodyParameters,
  RiderAttention, RiderDynamics, RiderPoseCatalog, GameBikeAutoFit;

procedure Require(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure Measure(Bike: TBikeInstance);
var
  State: TBikePlaybackState;
  J, Angle, Peak, LargeSteps: Integer;
  P, Previous: TTripoVec3;
  D, Largest: Double;
begin
  Bike.GpuAnim := False;
  Bike.ApplyCatalogRiderPose(BuiltinRiderPose(10), 0);
  State := Bike.CaptureReplay;
  State.BodyDynamicsEnabled := True;
  State.BodyDynamics := Default(TRiderDynamicsState);
  State.BodyDynamicsInput := DefaultRiderDynamicsInput;
  State.BodyDynamicsSituation := True;
  State.BodyDynamicsInput.PowerW := 0;
  State.WheelPhase := 0;
  State.PhaseStarted := True;
  State.PhaseSynced := True;
  State.Phase := 0.28;
  State.Rider.FaceTime := 0.78;
  State.BreathPhase := 0.29;
  State.BreathLoad := 0.1;
  State.ForwardSpeedMps := 0;
  State.MotionCadence := 0;
  State.PedalRate := 0;
  State.CrankIntervalCur := 0;
  State.RiderEffort := 0;
  State.RiderEffortTarget := 0;
  State.AccumTime := 8.5;
  State.AnimElapsed := 8.5;
  State.TripoPrevElapsed := 8.5;
  State.PhasePrevElapsed := 8.5;

  J := Bike.TripoRider.Rig.JointIndexByName('R_Forearm');
  Require(J >= 0, 'Missing R_Forearm');
  Largest := 0;
  LargeSteps := 0;
  Peak := 0;
  Previous := V3(0,0,0);
  for Angle := -880 to 880 do
  begin
    State.Attention := Default(TRiderAttentionFrame);
    State.Attention.Yaw := Angle / 10;
    State.Attention.TorsoYaw := RiderAttentionTorsoYaw(State.Attention.Yaw, True);
    Bike.RestoreReplay(State);
    Bike.SampleRiderDynamics;
    P := Bike.TripoRider.Rig.JointWorldPos(J);
    if Angle > -880 then
    begin
      D := 1000 * Sqrt(Sqr(Double(P.X) - Previous.X) +
        Sqr(Double(P.Y) - Previous.Y) + Sqr(Double(P.Z) - Previous.Z));
      Require(not IsNan(D) and not IsInfinite(D), 'Invalid joint position');
      if D > 1 then Inc(LargeSteps);
      if D > Largest then
      begin
        Largest := D;
        Peak := Angle;
      end;
    end;
    Previous := P;
  end;
  Require(Largest > 0, 'Elbow remained stationary throughout the sweep');
  WriteLn('samples=1761 transitions=1760 above_1mm=', LargeSteps,
    ' max_mm=', Largest:0:6, ' from_deg=', (Peak - 1) / 10:0:1,
    ' to_deg=', Peak / 10:0:1);
  Require(LargeSteps = 0, 'Elbow jumped during a continuous change of gaze');
end;

procedure Run;
var
  Owner: TComponent;
  Viewport: TCastleViewport;
  Bike: TBikeInstance;
  Info: TBikeModelInfo;
  Geometries: TBikeGeometryList;
  Text, Sizes: TStringList;
  Root, Rider: TJSONObject;
  Profile: TRiderBodyParameters;
  Fit: TAutomaticBikeFit;
begin
  ApplicationDataOverride := IncludeTrailingPathDelimiter(GetCurrentDir) + 'data/';
  Owner := TComponent.Create(nil);
  Text := TStringList.Create;
  Sizes := TStringList.Create;
  Geometries := nil;
  Root := nil;
  try
    Text.LoadFromFile('data/bike_road.json');
    Root := TJSONObject(GetJSON(Text.Text));
    Rider := Root.Objects['tripoRider'];
    Rider.Strings['path'] := 'castle-data:/avatars/RIDER.glb';
    Rider.Floats['scale'] := 1;
    Rider.Floats['stanceHalf'] := 0;
    Rider.Floats['footYawDeg'] := 0;

    Profile := DefaultRiderBody(0);
    Profile.HeightCm := 195;
    Profile.WeightKg := 89;
    Profile.ShoulderWidth := 0.058;
    Profile.Composition := 0.65;
    Rider.Delete('body');
    Rider.Add('body', WriteRiderBody(Profile));

    Require(LoadBikeModel('rezvivo-bike:/road', Info, Geometries), 'Missing road bike');
    Bike := TBikeInstance.Create(Owner);
    Viewport := TCastleViewport.Create(Owner);
    Viewport.Items.Add(Bike.Group);
    CollectBikeSizes(Geometries, Sizes);
    Bike.EnsureComponents(RoadBikeComponents);
    Bike.AssignComponentStateFromJSON(Root.Objects['components']);
    Bike.Build(RoadBikeComponents, DefaultBikeColors, nil);
    Require(Bike.LoadTripoRiderFromSection(Rider), 'Cannot load RIDER');
    Require(FitCatalogBike(Bike, Geometries, Sizes, Info, Profile, Fit), 'Fit failed');
    Measure(Bike);
  finally
    Owner.Free;
    Geometries.Free;
    Root.Free;
    Sizes.Free;
    Text.Free;
  end;
end;

begin
  Run;
end.

program RiderDrinkingTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,Math,fpjson,jsonparser,CastleFilesUtils,CastleScene,CastleVectors,
 RiderTripo,BikeParametric,RiderPoseCatalog,RiderBodyParameters,RiderHandGrip,RiderDrinking,RiderMotion,BikeHydration,
 GameLocalBotProfile,GameBikeAutoFit,GameRiderPoseControl,GamePath,SceneDaylight;
procedure Check(B:Boolean;const Msg:string);
begin if not B then raise Exception.Create(Msg) end;
procedure CheckCoasting;
const
  RPM: array[0..5] of Integer=(0,35,60,85,110,175);
  FPS: array[0..2] of Integer=(12,30,120);
  InterruptAt: array[0..5] of Single=(99,0.44,1.08,2.13,3.54,5.63);
var
  S,Saved: TDrinkState;
  I,J,K,L,Dir,Run,Holds: Integer;
  Rate,Phase,OldPhase,Step,Dt,T,Speed,PosePhase,PoseRate: Single;
  Down,WasLow,Owned: Boolean;
  Crank: TVector3;
begin
  Run:=0;
  Crank:=Vector3(0.120,-0.120,0.120);
  for I:=Low(RPM) to High(RPM) do
    for J:=Low(FPS) to High(FPS) do
      for K:=0 to 11 do
        for L:=Low(InterruptAt) to High(InterruptAt) do
          for Dir:=-1 to 1 do if Dir<>0 then begin
            S:=Default(TDrinkState); S.Elapsed:=0.00001;
            Dt:=1/FPS[J]; Phase:=K/12; Speed:=RPM[I]/60;
            Rate:=Speed; WasLow:=False; Holds:=0;
            while S.Elapsed>0 do begin
              StepDrink(S,Dt,S.Elapsed>=InterruptAt[L]);
              OldPhase:=Phase;
              Owned:=CoastForDrink(S,Crank,Dir,Dt,Phase,Rate);
              if not Owned then begin
                Rate:=AdvancePedalRate(Rate,Speed,Dt,True);
                Phase:=Frac(Phase+Rate*Dt);
              end;
              Step:=Phase-OldPhase;
              if Step< -0.5 then Step:=Step+1;
              Check((Step>=-0.00001) and (Step<=Speed*Dt+0.00001),'pedal jumped');
              Check((Rate>=-0.00001) and (Rate<=Speed+0.00001),'pedal rate overshoot');
              T:=DrinkFrame(S.Elapsed).Time;
              Down:=(T>=DrinkHandLow) and (T<=DrinkHandClear);
              if Down then begin
                Check(Owned and (Rate=0),'turning with hand down');
                if WasLow then Check(Abs(Step)<0.00001,'coasting crank drift')
                else Inc(Holds);
              end;
              if Owned then begin
                Saved:=S; PosePhase:=Phase; PoseRate:=Rate;
                Check(CoastForDrink(Saved,Crank,Dir,0,PosePhase,PoseRate),'lost coast on pause');
                Check((Abs(PosePhase-Phase)<0.00001) and
                      (Abs(PoseRate-Rate)<0.00001),'pause moved crank');
              end;
              WasLow:=Down;
            end;
            if L=0 then begin
              Check(Holds=2,'missing crank hold');
              Check(Abs(Rate-Speed)<0.00001,'did not resume after return');
            end;
            Inc(Run);
          end;
  WriteLn('Crank stops: ',Run,' combinations OK');
end;

var Owner:TComponent;B:TBikeInstance;World:TCastleRootTransform;
  Text:TStringList;Root,Rider,Sample:TJSONObject;Comps:TBikeComponentClassArray;
  I,J:Integer;Profile:TLocalBotProfile;State:TBikePlaybackState;Body:TRiderBodyParameters;
  PM:TRiderPoseManager;Sit,Calm:TRiderSituation;
  Route:TGamePath; Cursor:TPathPosition;
  Saved,Initial:TBikePlaybackState; SavedPM,InitialPM:TPoseManagerReplay;
  Snap,Last,Valve,Mouth,Base:TVector3;
  D:TDrinkFrame;
  K,N,Count,Profiles:Integer;
  Roster:Boolean;
  Longest,MaxContact,T,LastPhase,LastWheel,TargetCadence:Single;
  Holding,HandLow:Boolean;
  Holds:Integer;
  Frame:TCharacterSimulationState;
  function ReadPoint(A:TJSONArray):TVector3;
  begin Result:=Vector3(A.Floats[0],A.Floats[1],A.Floats[2]) end;
  procedure Step(Dt:Single);
  begin
    PM.Update(Dt,Sit,Route);B.AnimateFrame(Dt);
  end;
  { Compare the two shading weights with the actual solved joints.
    The cranks pause twice during a drink. Time or cadence alone would
    put the crease on the wrong leg after a pause or a replay seek. }
  procedure CheckKnee(const Prefix:string;const Load:Single);
  var Joints:TJSONObject; Hip,Knee,Ankle:TVector3; Product,T:Single;
  begin
    Joints:=Sample.Objects['joints'];
    Hip:=ReadPoint(Joints.Arrays[Prefix+'Thigh']);
    Knee:=ReadPoint(Joints.Arrays[Prefix+'Calf']);
    Ankle:=ReadPoint(Joints.Arrays[Prefix+'Foot']);
    Product:=TVector3.DotProduct((Knee-Hip).Normalize,(Ankle-Knee).Normalize);
    T:=EnsureRange((0.87-Product)/1.44,0.0,1.0);
    Check(Abs(Load-T*T*(3.0-2.0*T))<0.002,Prefix+'knee shading out of phase');
  end;
  procedure ReadPose;
  var L:Integer;
  begin
    Sample:=B.RiderMotionDebugJson;
    try
      Check(Sample.Get('last_error','')='','pose evaluation failed');
      B.ReadRider.CaptureMotionState(Frame);
      CheckKnee('L_',Frame.Skin.KneeLoad.X);
      CheckKnee('R_',Frame.Skin.KneeLoad.Y);
      Base:=ReadPoint(Sample.Arrays['bottle_base']);
      Mouth:=ReadPoint(Sample.Arrays['mouth']);
      Valve:=Base+ReadPoint(Sample.Arrays['bottle_axis'])*BottleHeight;
      D:=DrinkFrame(B.Drink.Elapsed);
      if D.Offer>=1 then Check((Mouth-Valve).Length<0.0001,'valve moved off lips');
      if D.Lift<=0 then begin
        Check(Sample.Booleans['bottle_attached'],'lost bottle on return');
        Check((Base-B.BottleFixture.Home.Base).Length<1e-5,'not in cage');
      end else Check(not Sample.Booleans['bottle_attached'],'bottle stuck on frame');
      for L:=2 to 3 do
        MaxContact:=Max(MaxContact,Single(Sample.Arrays['contact_error_m'].Floats[L]));
      Inc(Count);
    finally Sample.Free end;
  end;
begin
 CheckCoasting;
 ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
 Text:=TStringList.Create;
 try Text.LoadFromFile('data/bike_road2.json');Root:=TJSONObject(GetJSON(Text.Text)) finally Text.Free end;
 Rider:=Root.Objects['tripoRider'];Rider.Strings['path']:='castle-data:/avatars/RIDER.glb';
 Rider.Floats['scale']:=1;Rider.Floats['stanceHalf']:=0;Rider.Floats['footYawDeg']:=0;
 Comps:=TBikeInstance.PrepareBuildComps('road');
 try
 Roster:=(ParamCount>0) and SameText(ParamStr(1),'--roster');
 Profiles:=5;
 if Roster then Profiles:=LocalBotCatalogCount;
 for I:=0 to Profiles-1 do begin
  Owner:=TComponent.Create(nil);
  World:=TCastleRootTransform.Create(Owner);
  Frame:=TCharacterSimulationState.Create;
  try
    Profile:=LocalBotCatalogProfile(I);Body:=Profile.Body;
    if Roster then Write('profile ',I,' ')
    else case I of
      0:begin Body:=DefaultRiderBody(0);Body.HeightCm:=180;Body.WeightKg:=74;end;
      1:begin Body:=DefaultRiderBody(1);Body.HeightCm:=158;Body.WeightKg:=54;end;
      2:begin Body:=DefaultRiderBody(0);Body.HeightCm:=195;Body.WeightKg:=89;end;
    end;
    B:=TBikeInstance.Create(Owner);
    B.EnsureComponents(Comps);B.AssignComponentStateFromJSON(Root.Objects['components']);
    AutoFitRoadBike(B,Body);B.Build(Comps,DefaultBikeColors,nil);World.Add(B.Group);
    Rider.Delete('body');Rider.Add('body',WriteRiderBody(Body));
    Check(B.LoadTripoRiderFromSection(Rider),B.TripoRiderError);
    Check(B.FitSaddleToRider,'fit');B.ApplyRiderPose(BuiltinRiderPose(0),0);
    if Roster then B.SetAnimationSpeed(60/(68+I mod 45),(I mod 13)/13)
    else B.SetAnimationSpeed(60/85,0.2);
    B.SetWheelSpeedMps(7);
    B.SetRiderDynamicsSituation(160,0,0,0);
    for J:=1 to 30 do B.AnimateFrame(Single(1/30));
    Route:=TGamePath.Create;
    PM:=TRiderPoseManager.Create(B,I*7919);
    try
      Calm:=Default(TRiderSituation);
      Calm.SpeedKmh:=25;Calm.CadenceRpm:=84;Calm.PowerW:=157;Calm.FtpW:=236;
      Sit:=Calm;
      for J:=1 to 120 do Step(1/30);
      Initial:=B.CaptureReplay; InitialPM:=PM.CaptureReplay;
      Check(InitialPM.DrinkTimer>55,'drink triggered too soon');
      Check(InitialPM.DrinkTimer<122,'unexpected first drink delay');
      { Let the normal timer expire on a bend. It can start later on a straight. }
      Sit.LateralAccel:=1.05;
      for J:=1 to 1300 do begin
        Step(0.10);Check(B.Drink.Elapsed=0,'unsafe start');
      end;
      Sit:=Calm;N:=0;
      Route.LoadFromMemory([Vector3(0,0,0),Vector3(15,0,0),Vector3(15,0,200)],[]);
      Route.BakeWorldPoints;
      Cursor:=Route.Position;
      for J:=1 to 60 do begin
        Step(1/30);
        Check(B.Drink.Elapsed=0,'reached before corner');
      end;
      Check((Route.Position.Segment=Cursor.Segment) and
        (Route.Position.T=Cursor.T),'pose moved route cursor');
      Route.LoadFromMemory([Vector3(0,0,0),Vector3(100,0,0),Vector3(200,0,0)],[]);
      Route.BakeWorldPoints;
      repeat
        Step(1/30);Inc(N);
      until (N>=1200) or (B.Drink.Elapsed>0);
      Check(B.Drink.Elapsed>0,'no automatic drink');
      Check(not PM.TriggerSpecial('drink'),'double trigger');
      Longest:=0; MaxContact:=0; Last:=B.BottleFixture.Home.Base;
      TargetCadence:=B.RiderCadenceRpm;
      LastPhase:=B.AnimPhase; LastWheel:=B.AnimWheelPhase;
      Holding:=False; Holds:=0;
      Saved:=Default(TBikePlaybackState); SavedPM:=Default(TPoseManagerReplay);
      for J:=1 to 230 do begin
        Step(1/30); ReadPose;
        HandLow:=(D.Time>=DrinkHandLow) and (D.Time<=DrinkHandClear);
        if HandLow then begin
          if Holding then Check(Abs(B.AnimPhase-LastPhase)<1e-6,'pedal drift at cage')
          else Inc(Holds);
          Check(Abs(B.AnimWheelPhase-LastWheel)>0.001,'coasting stopped wheels');
          Check(Abs(B.RiderCadenceRpm-TargetCadence)<0.001,'changed cadence input');
        end;
        if D.Sip>0.5 then Check(Abs(B.AnimPhase-LastPhase)>0.001,'did not pedal at mouth');
        Holding:=HandLow; LastPhase:=B.AnimPhase; LastWheel:=B.AnimWheelPhase;
        Longest:=Max(Longest,(Base-Last).Length); Last:=Base;
        if J=99 then begin
          Saved:=B.CaptureReplay;SavedPM:=PM.CaptureReplay;
          Snap:=Base;Check(D.Offer>=1,'did not drink');
        end;
      end;
      Check(Holds=2,'missing one of the two stops');
      Check(B.Drink.Elapsed=0,'never ended');
      Check(PM.CaptureReplay.DrinkTimer>185,'missing cooldown');
      WriteLn('height ',Body.HeightCm:0:1,' cm, wait ',N/30:0:2,' s, hand error ',
        1000*MaxContact:0:2,' mm, max bottle travel ',1000*Longest:0:1,' mm/frame');
      Check(Longest<0.064,'bottle jump');
      Check(MaxContact<0.004,'hand contact');
      for K:=0 to 2 do begin
        B.RestoreReplay(Saved); PM.RestoreReplay(SavedPM);
        Step(0);ReadPose;
        Check((Base-Snap).Length<0.003,'seek changed bottle pose');
        Check(Abs(B.Drink.Elapsed-Saved.Drink.Elapsed)<1e-5,'pause advanced');
        Sit:=Calm;
        case K of
          0:Sit.LateralAccel:=-2;
          1:begin Sit.SpeedKmh:=0; Sit.PowerW:=0; Sit.CadenceRpm:=0;end;
          2:Sit.PowerW:=430;
        end;
        T:=D.Time;
        Step(1/60);ReadPose;
        Check(B.Drink.Returning and (D.Time<T),'no return on interrupt');
        for J:=1 to 90 do begin Step(1/60);ReadPose end;
        Check(B.Drink.Elapsed=0,'return interrupted');
        Sit:=Calm;
      end;
      B.RestoreReplay(Initial);PM.RestoreReplay(InitialPM);
      Step(0);ReadPose;
      Check(PM.TriggerSpecial('drink'),'explicit drink');
      for J:=1 to 102 do Step(1/30);
      ReadPose;Check(D.Offer>=1,'explicit sip');
      Snap:=Mouth;
      SetAnimePortraits(True);
      try
        Step(0);ReadPose;
        Check((Mouth-Snap).Length>0.005,'valve ignored portrait lips');
        Check((Mouth-Snap).Length<0.020,'portrait contact out of range');
      finally SetAnimePortraits(False) end;
      Step(0);ReadPose;
      Check((Mouth-Snap).Length<0.00015,'portrait offset persisted');
      if (I=0) and not Roster then begin
        { Change the face alone, independent of stature or sex. }
        Snap:=B.ReadRider.MouthAtPose(BuiltinRiderPose(0));
        Body.HeadShape:=1;
        B.SetBodyParameters(Body);
        Mouth:=B.ReadRider.MouthAtPose(BuiltinRiderPose(0));
        Check((Mouth-Snap).Length>0.007,'valve ignored head morph');
        Check((Mouth-Snap).Length<0.016,'head morph contact out of range');
        Body.HeadShape:=0;
        B.SetBodyParameters(Body);
        Mouth:=B.ReadRider.MouthAtPose(BuiltinRiderPose(0));
        Check((Mouth-Snap).Length<0.0002,'lip offset accumulated');
      end;
    finally PM.Free;Route.Free end;
  finally Frame.Free;Owner.Free end;
 end;
 finally Root.Free end;
 WriteLn('RIDER_DRINKING_OK samples=',Count);
end.

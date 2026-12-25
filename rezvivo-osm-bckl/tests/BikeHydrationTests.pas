program BikeHydrationTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Math, CastleFilesUtils, CastleVectors, X3DNodes,
  BikeFamilies, BikeGeometryLib, BikeParametric, BikeParametric_Frame,
  BikeHydration, RiderDrinking, RiderTripo, RiderPoseCatalog;

var Sizes,Checks:Integer;
    Context:string;
    LowGap,HighGap,ShockGap:Single;

procedure Check(Ok:Boolean;const Message:string);
begin
  Inc(Checks);
  if not Ok then raise Exception.Create(Context+' '+Message);
end;

procedure CheckDetached;
var Empty:TTransformNode;
    Bottle,Cage,Copy:TTransformNode;
    T:TBottleTransform;
begin
  Context:='Standalone';
  Empty:=TTransformNode.Create;
  try
    T:=BottleTransform(Vector3(0,1.1,0),0,0);
    Bottle:=LoadBottlePart(bpWaterBottle,T);
    Check(Bottle<>nil,'missing bottle');
    Empty.AddChildren(Bottle);
    Check(Empty.FindNode(TTransformNode,'bottle-cage',[fnNilOnMissing])=nil,'cage welded to bottle');
    Check(Bottle.FindNode(TEffectNode,'BikeBottleFinish',[fnNilOnMissing])<>nil,'bottle finish');
    T:=BottleTransform(Vector3(0.35,1.1,0.12),0.4,0.1);
    Copy:=LoadBottlePart(bpWaterBottle,T);
    Check(Copy<>nil,'second bottle missing');
    Empty.AddChildren(Copy);
    Copy.Translation:=T.Base+Vector3(0.01,0,0);
    Check((Bottle.Translation-Vector3(0,1.1,0)).Length<1e-5,'coupled transforms');
    Cage:=LoadBottlePart(bpBottleCage,T);
    Check(Cage<>nil,'missing cage');
    Empty.AddChildren(Cage);
    Check(Cage.FindNode(TTransformNode,'water-bottle',[fnNilOnMissing])=nil,'bottle welded to cage');
    Check(Cage.FindNode(TEffectNode,'BikeBottleFinish',[fnNilOnMissing])<>nil,'cage finish');
  finally Empty.Free end;
end;

function Distance(const P,A,B:TVector3):Single;
var U:TVector3;
begin
  U:=B-A;
  Result:=(P-A-U*EnsureRange(TVector3.DotProduct(P-A,U)/Max(1e-8,U.LengthSqr),0.0,1.0)).Length;
end;

procedure CheckFit(Bike:TBikeInstance;S:TBikeSkeleton;Mountain:Boolean);
const
  Height:array[0..6]of Single=(0,0.008,0.085,0.136,0.160,0.168,0.185);
  Radius:array[0..6]of Single=(0.030,0.037,0.037,0.036,0.0345,0.012,0.009);
var
  I,J,K:Integer;
  Fixture:TBottleFixture;
  F:TFrameComponent;
  BB,EndLow,Seat,Head,O,X,Z,Q,Grip,Lips,Last,SA,SB:TVector3;
  D:TDrinkFrame;
  Bottle:TBottleTransform;
  Pose:TRiderPose;
  RR,TR,Angle,Gap,Upper,Lower,Shock,Bolt,T,Depth:Single;
  IsShock:Boolean;
begin
  Fixture:=Bike.BottleFixture;
  Check(Fixture.Valid,'missing fixture');
  Check(Bike.Scene.RootNode.FindNode(TTransformNode,'water-bottle')<>nil,'missing bottle');
  Check(Bike.Scene.RootNode.FindNode(TTransformNode,'bottle-cage')<>nil,'missing cage');
  F:=TFrameComponent(Bike.Component(TFrameComponent));
  O:=Vector3(0.5*(S['rear_axle'].X+S['front_axle'].X),0,0);
  BB:=S['bb']-O; EndLow:=S['down_tube_ht_jct']-O;
  Seat:=S['top_tube_seat_jct']-O; Head:=S['top_tube_ht_jct']-O;
  { Independent mesh dimensions from build-bike-hydration.py. }
  Bolt:=TVector3.DotProduct(Fixture.Home.Base-BB,Fixture.Home.Axis)-0.012;
  Check(Abs(BottleFloorToBolt+0.012)<1e-6,'rail offset');
  Check(Abs(BottleBoltPitch-0.064)<1e-6,'bolt pitch');
  if not S.HasBone('rear_shock_upper') then Check(Abs(Bolt-0.168)<1e-4,'lower bolt station')
  else Check((Bolt>=0.1679) and (Bolt<0.253),'rear damper mount height');
  RR:=0;
  for I:=0 to 1 do begin
    T:=(Bolt+I*0.064)/(EndLow-BB).Length;
    Depth:=BottleDownTubeDepth(F,Mountain,S.MM,T);
    Gap:=Distance(Fixture.Home.Base,BB,EndLow)-Depth-0.037;
    Check(Abs(Gap-0.0145)<0.0005,'bottle side clearance');
    RR:=RR+Depth*0.5;
  end;
  TR:=F.TopTubeDia*0.5*S.MM*EnsureRange(F.AeroTubeRatio,1,2.5);
  if Mountain then TR:=TR+0.002;
  Check((Fixture.Home.Axis-(EndLow-BB).Normalize).Length<0.00001,'axis');
  Check(Abs(Distance(Fixture.Home.Base,BB,EndLow)-RR-BottleMountPlane+0.0015)<0.0001,'mount');
  IsShock:=S.HasBone('rear_shock_upper');
  if IsShock then begin
    SA:=S['rear_shock_upper']-O;
    SB:=S['rear_shock_lower']-O;
  end;
  Lips:=Vector3(0.31,1.42,0.01);
  Last:=Fixture.Home.Base;
  Upper:=1;Lower:=1;Shock:=1;
  for I:=0 to 696 do begin
    D:=DrinkFrame(I/100);
    Pose:=BuiltinRiderPose(0);
    Grip:=Vector3(0.43,0.90,0.21);
    Bottle:=DrinkContact(D,Fixture,Lips,Pose,Grip);
    Check(Abs(Bottle.Axis.Length-1)<0.0001,'non-unit axis');
    Check((Last-Bottle.Base).Length<0.016,'bottle jump');
    Last:=Bottle.Base;
    if D.Lift=0 then
      Check((Bottle.Base-Fixture.Home.Base).Length<1e-6,'early lift or late return');
    if D.Offer=1 then
      Check((Bottle.Base+Bottle.Axis*BottleHeight-Lips).Length<1e-5,'valve');
    if (I=0) or (I=696) then
      Check((Grip-Vector3(0.43,0.90,0.21)).Length<1e-6,'hand left bar');
    if (I>330) or (I<110) then Continue;
    X:=TVector3.CrossProduct(Bottle.Axis,Vector3(0,0,1)).Normalize;
    Z:=TVector3.CrossProduct(X,Bottle.Axis);
    for J:=0 to 23 do begin
      Angle:=2*Pi*J/24;
      for K:=0 to High(Height) do begin
        Q:=Bottle.Base+Bottle.Axis*Height[K]+(X*Cos(Angle)+Z*Sin(Angle))*Radius[K];
        Upper:=Min(Upper,Distance(Q,Seat,Head)-TR);
        Lower:=Min(Lower,Distance(Q,BB,EndLow)-RR);
        if IsShock then Shock:=Min(Shock,Distance(Q,SA,SB)-0.025);
      end;
    end;
  end;
  Gap:=Min(Shock,Min(Upper,Lower));
  LowGap:=Min(LowGap,Lower);
  HighGap:=Min(HighGap,Upper); ShockGap:=Min(ShockGap,Shock);
  Check(Gap>0.001,Format('tube collision (mm) %.2f / %.2f / %.2f',[Upper*1000,Lower*1000,Shock*1000]));
end;

procedure CheckReturn;
var S:TDrinkState; D:TDrinkFrame; I,J:Integer;
begin
  for I:=1 to 69 do begin
    S:=Default(TDrinkState);
    S.Elapsed:=I/10;
    D:=DrinkFrame(S.Elapsed);
    StepDrink(S,0,True);
    Check(Abs(DrinkFrame(S.Elapsed).Time-D.Time)<1e-5,'interrupt skipped a phase');
    for J:=1 to 100 do StepDrink(S,1/60,False);
    Check((S.Elapsed=0) and not S.Returning,'did not return');
  end;
end;
var
  Owner:TComponent;Bike:TBikeInstance;Geos:TBikeGeometryList;Info:TBikeModelInfo;
  F:TBikeFamily;I,J:Integer;Builder:TBikeBuilder;Parts:array of TBikeComponent;
  Root:TX3DRootNode;Disabled:TStringList;
begin
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
  CheckDetached;
  Owner:=TComponent.Create(nil);
  Bike:=TBikeInstance.Create(Owner);
  Disabled:=TStringList.Create;
  HighGap:=1;LowGap:=1;ShockGap:=1;
  try
    for F:=Low(F) to High(F) do begin
      Check(LoadBikeModel(BikeFamilyId(F),Info,Geos),'cannot load model');
      try
        for I:=0 to Geos.Count-1 do begin
          Context:=BikeFamilySlugs[F]+' size '+IntToStr(I);
          ConfigureBikeGeometry(Bike,Geos[I],Info);
          Bike.DetailLevel:=I mod 4;
          Bike.Build(TBikeInstance.PrepareBuildComps(Bike.Preset),DefaultBikeColors,nil);
          SetLength(Parts,Bike.ComponentCount);
          for J:=0 to High(Parts) do Parts[J]:=Bike.Component(J);
          Builder:=TBikeBuilder.CreateBorrowing(Parts);
          try
            Builder.Preset:=Bike.Preset;
            Builder.IncludeEnvironment:=False;
            Builder.DetailLevel:=0;
            Root:=Builder.Build;
            try
              CheckFit(Bike,Builder.Skeleton,IsMountainBikePreset(Bike.Preset));
              Inc(Sizes);
            finally Root.Free end;
          finally Builder.Free end;
        end;
        WriteLn(BikeFamilySlugs[F],' ',Geos.Count,' sizes OK');
      finally Geos.Free end;
    end;
    Context:='LOD';
    Bike.BuildWithLOD(TBikeInstance.PrepareBuildComps(Bike.Preset),DefaultBikeColors,nil,4,10,20);
    Check(Bike.BottleFixture.Valid,'fixture');
    CheckReturn;
    Disabled.Add('Frame');
    Bike.Build(TBikeInstance.PrepareBuildComps(Bike.Preset),DefaultBikeColors,Disabled);
    Check(not Bike.BottleFixture.Valid,'mount without frame');
    Check(Bike.Scene.RootNode.FindNode(TTransformNode,'water-bottle',[fnNilOnMissing])=nil,'floating bottle');
    Bike.Clear;
    Check(not Bike.BottleFixture.Valid,'stale fixture');
    WriteLn(Format('Min clearance (mm) down %.2f top %.2f shock %.2f',[LowGap*1000,HighGap*1000,ShockGap*1000]));
    WriteLn('PASS ',Checks,' checks, ',Sizes,' sizes');
  finally
    Owner.Free;
    Disabled.Free;
  end;
end.

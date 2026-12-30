program AmbientPeopleTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, Classes, Math, fpjson, CastleVectors, CastleTransform,
  GameAmbientPeople, GameAmbientPeopleProfile, GameSpectatorBehavior, RiderHeadAppearance,
  RiderBodyParameters,
  GameLocalBots, GamePath, GamePhysicsCommon, GameAgentControllers,
  Osm3dTravelRoads, Osm3dVehicleData;
var Checks:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin Inc(Checks);if not Value then raise Exception.Create(Msg) end;

procedure FoldedVerge;
var R:TAmbientRoute;I:Integer;Stop:Single;
  procedure Load(const Points:array of TVector3);
  var J:Integer;
  begin
    R:=Default(TAmbientRoute);
    R.Count:=Length(Points);
    for J:=0 to R.Count-1 do begin
      R.Widths[J]:=5.5;
      R.Points[J]:=Points[J];
      if J>0 then R.Length:=R.Length+(Points[J]-Points[J-1]).Length;
    end;
  end;
begin
  { A narrow hairpin, with a second lane occupying the apparent verge
    for over ten metres on the approach. Mirror it to walk on the outside. }
  Load([Vector3(-30,0,0),Vector3(-15,0,0),Vector3(-5,0,0),Vector3(0,0,0),
    Vector3(-4,0,2),Vector3(-15,0,5),Vector3(-30,0,9)]);
  Stop:=PedestrianRouteEnd(R,5)-8;
  Check((Stop>3) and (Stop<=8),'walker must stop clear of the return lane');
  R.Footway:=True;
  Check(PedestrianRouteEnd(R,5)=R.Length,'independent sidewalk uses its own path');
  R.Footway:=False;
  Check(PedestrianRouteEnd(R,31)=R.Length,'ignore bends behind the spawn');
  for I:=0 to R.Count-1 do R.Points[I].Z:=-R.Points[I].Z;
  Check(PedestrianRouteEnd(R,5)=R.Length,'no fold along the outside');
  Load([Vector3(-22,0,0),Vector3(-5,0,0),Vector3(0,0,0),
    Vector3(3.2,0,3.8),Vector3(3.2,0,9),Vector3(-12,0,18)]);
  Check(PedestrianRouteEnd(R,6)=R.Length,'regular turns keep the whole walk');
  Load([Vector3(-20,0,0),Vector3(0,0,0),Vector3(2,0,2),Vector3(2,0,16)]);
  Check(PedestrianRouteEnd(R,5)=R.Length,'short usable straight');
  R.Widths[1]:=9;R.Widths[2]:=9;
  Check(PedestrianRouteEnd(R,5)<R.Length,'two corner offsets consume the same straight');
  Writeln('PASS folded inner verge, return lane, outer edge and ordinary bends');
end;

procedure FaceParameters;
var Neutral,Custom,Loaded:TRiderBodyParameters;Doc:TJSONObject;
begin
  Neutral:=DefaultRiderBody;Custom:=Neutral;
  Custom.CheekBreadth:=0.35;Custom.JawBreadth:=-0.65;Custom.NoseProjection:=0.24;
  Custom.LipFullness:=0.72;Custom.EyeTilt:=-0.58;
  Doc:=WriteRiderBody(Custom);
  try
    Loaded:=ReadRiderBody(Doc,Neutral);
    Check(SameRiderBody(Custom,Loaded),'five facial shape controls survive reload');
    Doc.Delete('cheekBreadth');Doc.Delete('jawBreadth');Doc.Delete('noseProjection');
    Doc.Delete('lipFullness');Doc.Delete('eyeTilt');
    Loaded:=ReadRiderBody(Doc,Neutral);
    Check(SameRiderBody(Loaded,Neutral),'existing riders retain the neutral facial shape');
  finally Doc.Free end;
  Custom:=Neutral;Custom.LipFullness:=2;Custom.EyeTilt:=-2;
  Loaded:=NormalizeRiderBody(Custom);
  Check((Loaded.LipFullness=1) and (Loaded.EyeTilt=-1),'facial shape sliders have bounded displacement');
end;

procedure ShoulderParameters;
const Slopes:array[0..4]of Single=(-4,-0.5,0,3.75,16);
var P,Q,R:TRiderBodyParameters;O:TJSONObject;Sex,I,Version:Integer;
begin
  for Sex:=0 to 1 do begin
    P:=DefaultRiderBody(Sex);
    Check(P.ShoulderSlope=0,'neutral default preserves existing rider shoulders');
    for I:=0 to High(Slopes)do begin
      P.ShoulderSlope:=Slopes[I];O:=WriteRiderBody(P);
      try
        Check(O.Get('version',0)=3,'shoulder parameter has version 3 serialization');
        Check(O.Find('shoulderSlope')<>nil,'shoulder parameter serialized explicitly');
        Q:=ReadRiderBody(O,DefaultRiderBody(1-Sex));
        Check(SameRiderBody(P,Q),'complete body profile survives JSON round trip');
        R:=NormalizeRiderBody(Q);
        Check(SameRiderBody(Q,R),'normalized shoulder profile is idempotent');
      finally O.Free end;
    end;
    for Version:=1 to 2 do begin
      O:=TJSONObject.Create;O.Add('version',Version);O.Add('heightCm',173.0);
      try
        Q:=ReadRiderBody(O,DefaultRiderBody(Sex));
        Check(Q.ShoulderSlope=0,'legacy profile without slope keeps neutral shoulders');
        Check(Abs(Q.HeightCm-173)<0.001,'legacy profile still reads existing measurements');
      finally O.Free end;
    end;
  end;
  P:=DefaultRiderBody;Q:=P;Q.ShoulderSlope:=7;
  Check(not SameRiderBody(P,Q),'slope alone distinguishes fitted body profiles');
  R:=Q;R.ShoulderSlope:=P.ShoulderSlope;
  Check(SameRiderBody(P,R),'slope does not alter independent body measurements');
  P.ShoulderSlope:=-100;Q:=NormalizeRiderBody(P);
  Check(Q.ShoulderSlope=-4,'shoulder slope lower bound');
  P.ShoulderSlope:=100;Q:=NormalizeRiderBody(P);
  Check(Q.ShoulderSlope=16,'shoulder slope upper bound');
  P.ShoulderSlope:=NaN;Q:=NormalizeRiderBody(P);
  Check(Q.ShoulderSlope=0,'nonfinite shoulder slope returns to neutral');
  Writeln('PASS shoulder JSON, legacy defaults, profile identity and normalization');
end;

procedure ShoulderCatalog;
var I,J,S,Distinct:Integer;P,Q:TAmbientProfile;B:TRiderBodyParameters;
  Sloped,Square:array[0..1]of Integer;Unique:Boolean;O:TJSONObject;
  MinWidth,MaxWidth,MinSlope,MaxSlope:Single;
begin
  FillChar(Sloped,SizeOf(Sloped),0);FillChar(Square,SizeOf(Square),0);
  Distinct:=0;MinWidth:=1;MaxWidth:=-1;MinSlope:=100;MaxSlope:=-100;
  for I:=0 to AmbientCatalogCount-1 do begin
    P:=AmbientProfile(I);S:=Ord(P.Body.Sex>=0.5);
    if P.Body.ShoulderSlope>4 then Inc(Sloped[S])else Inc(Square[S]);
    MinWidth:=Min(MinWidth,P.Body.ShoulderWidth);MaxWidth:=Max(MaxWidth,P.Body.ShoulderWidth);
    MinSlope:=Min(MinSlope,P.Body.ShoulderSlope);MaxSlope:=Max(MaxSlope,P.Body.ShoulderSlope);
    B:=NormalizeRiderBody(P.Body);
    Check(SameRiderBody(P.Body,B),'authored shoulder profile already valid');
    Unique:=True;
    for J:=0 to I-1 do begin
      Q:=AmbientProfile(J);
      if(Abs(P.Body.ShoulderWidth-Q.Body.ShoulderWidth)<1e-5)and
        (Abs(P.Body.ShoulderSlope-Q.Body.ShoulderSlope)<1e-5)then Unique:=False;
    end;
    if Unique then Inc(Distinct);
    O:=WriteRiderBody(P.Body);
    try
      B:=ReadRiderBody(O,DefaultRiderBody);
      Check(SameRiderBody(P.Body,B),'authored catalog shoulders survive persistence');
    finally O.Free end;
  end;
  Check(Sloped[0]+Sloped[1]>AmbientCatalogCount div 2,'most catalog shoulders slope naturally');
  for S:=0 to 1 do
    Check((Sloped[S]>0)and(Square[S]>0),'both sexes retain sloped and square shoulder silhouettes');
  Check((Distinct>=AmbientCatalogCount div 3)and(MaxWidth-MinWidth>0.06)and
    (MaxSlope-MinSlope>6),'catalog varies shoulder breadth and slope independently');
  Writeln('PASS diverse authored shoulder catalog without cloned silhouettes');
end;

procedure Profiles;
var I,J:Integer;P,Q:TAmbientProfile;K:TAmbientKind;Seen:array[0..31]of Boolean;
begin
  Check(AmbientCatalogCount=32,'stable 32-person catalog');
  Check((AmbientProfile(1).Beard=rbStubble) and
    (AmbientProfile(2).Beard=rbFull) and (AmbientProfile(2).Mustache=rmClassic) and
    (AmbientProfile(14).Beard=rbShort),'catalog lost distinct facial hair');
  Check(AmbientModelCount=8,'eight independent balanced roaming slots required');
  for I:=0 to AmbientCatalogCount-1 do begin
    P:=AmbientProfile(I);Check((P.CatalogIndex=I)and(Length(P.Name)>4),'stable identity');
    Check((P.Body.HeightCm>150)and(P.Body.WeightKg>45),'body profile');
    for J:=0 to I-1 do begin
      Q:=AmbientProfile(J);
      Check(Abs(Q.Body.HeadShape-P.Body.HeadShape)>0.001,'catalog repeats a facial profile');
    end;
    Check(P.Headwear<>rhwHelmet,'no cycling helmet');
    Check(P.Outfit[4]<>'beanie','cold weather outfit in the warm pool');
    if P.Body.Sex>=0.5 then Check((P.Beard=rbNone)and(P.Mustache=rmNone),'female facial hair');
    Check((P.Outfit[0]<>'')and(P.Outfit[1]<>'')and
      ((P.Outfit[3]='sneakers')or(P.Outfit[3]='loafers')),'casual/sports outfit');
    if P.Kind=akWalker then Check((P.Speed>=1)and(P.Speed<2),'walk speed')
    else Check((P.Speed>2.5)and(P.Speed<4),'run speed');
    for J:=0 to I-1 do begin Q:=AmbientProfile(J);Check(Q.Name<>P.Name,'unique identity') end;
  end;
  FillChar(Seen,SizeOf(Seen),0);
  for K:=Low(K)to High(K)do for I:=0 to 15 do begin
    P:=SelectAmbientProfile(K,I);Check(P.Kind=K,'role selection');
    Check(not Seen[P.CatalogIndex],'all role identities reachable');Seen[P.CatalogIndex]:=True;
    Q:=SelectAmbientProfile(K,I+16);Check(Q.Name=P.Name,'deterministic bounded catalog');
  end;
  for I:=0 to 100 do Check((AmbientNextDelay(High(Cardinal),I)>=8)and
    (AmbientNextDelay(High(Cardinal),I)<=17),'bounded six-slot refill interval, including seed overflow');
  Check(not AmbientCanAppear(20,120,False),'no spawn beside rider');
  Check(not AmbientCanAppear(110,15,False),'no spawn beside free camera');
  Check(not AmbientCanAppear(80,80,True),'no visible near pop-in');
  Check(AmbientCanAppear(110,110,True),'distant visible entrance');
  Check(AmbientCanAppear(80,80,False),'off-camera entrance');
  Writeln('PASS catalog, clothes, speed ranges, encounter timing and visibility');
end;

procedure CheckSharedFits;
var Seed:Cardinal;Winter:Boolean;I,J:Integer;P,F,Q:TAmbientProfile;
    Clothes:TStringList;Key:string;Seen:array[0..AmbientCatalogCount-1] of Boolean;
begin
  Clothes:=TStringList.Create;
  try
    Clothes.Sorted:=True;
    Clothes.Duplicates:=dupIgnore;
    for Seed:=0 to 63 do for Winter:=False to True do begin
      Clothes.Clear;
      FillChar(Seen,SizeOf(Seen),0);
      for I:=0 to AmbientModelCount-1 do begin
        P:=AmbientPoolProfile(I,Seed,Winter,True);
        Q:=AmbientPoolProfile(I,Seed,Winter,False);
        Check((P.CatalogIndex=Q.CatalogIndex) and SameRiderBody(P.Body,Q.Body) and
          (P.Kind=Q.Kind) and (P.Winter=Winter),'mobile walker lost its shape or role');
        Check(not Seen[P.CatalogIndex],'mobile walker repeated');
        Seen[P.CatalogIndex]:=True;
        Key:='';
        for J:=0 to High(P.Outfit)do Key:=Key+'/'+P.Outfit[J];
        Clothes.Add(Key);
        if Winter then Check((P.Outfit[0]='sweatshirt') or (P.Outfit[2]='jacket'),'mobile winter outfit');
      end;
      Check((Clothes.Count>0) and (Clothes.Count<=3-Ord(Winter)),'mobile outfit budget');
      for I:=0 to 23 do begin
        P:=AmbientPoolProfile(I mod AmbientModelCount,Seed,Winter,True);
        F:=SpectatorProfileFor(P,Seed,I,True);
        Q:=SpectatorProfileFor(P,Seed,I,False);
        Check(SameRiderBody(P.Body,F.Body) and (P.Kind=F.Kind) and
          (F.Winter=Winter),'mobile spectator has no prepared fit');
        Check(not Seen[F.CatalogIndex],'mobile spectator repeated');
        Seen[F.CatalogIndex]:=True;
        Check((F.CatalogIndex=Q.CatalogIndex) and (F.Hair=Q.Hair) and
          CompareMem(@F.Colors,@Q.Colors,SizeOf(F.Colors)),'mobile spectator lost its colours or hair');
        for J:=0 to High(P.Outfit)do
          Check(P.Outfit[J]=F.Outfit[J],'mobile spectator switched its clothing mesh');
      end;
    end;
  finally Clothes.Free end;
  Writeln('PASS mobile shared fits, both seasons, 64 seeds and 32 identities');
end;

procedure BalancedVisualPool;
var Seed:Cardinal;I,J,Women,Walkers,FanWomen,Skirts,Crops,Shorts:Integer;
  P,Q,F,Authored:TAmbientProfile;Seen:array[0..AmbientCatalogCount-1]of Boolean;
  SavedRng:LongInt;
begin
  Skirts:=0;Crops:=0;Shorts:=0;
  for I:=0 to AmbientCatalogCount-1 do begin
    P:=AmbientProfile(I);Q:=AmbientProfile(I+AmbientCatalogCount);
    Check((P.CatalogIndex=Q.CatalogIndex)and(P.Name=Q.Name),'wrapped stable identity');
    Check(CompareMem(@P.Body,@Q.Body,SizeOf(P.Body))and
      CompareMem(@P.Colors,@Q.Colors,SizeOf(P.Colors)),'wrapped authored body and palette');
    for J:=0 to High(P.Outfit)do Check(P.Outfit[J]=Q.Outfit[J],'wrapped authored outfit');
    if P.Outfit[1]='short_skirt'then Inc(Skirts);
    if P.Outfit[0]='crop_top'then Inc(Crops);
    if P.Outfit[1]='shorts'then Inc(Shorts);
  end;
  Check((Skirts>=2)and(Crops>=2)and(Shorts>=2),'new summer clothes represented by multiple identities');
  SavedRng:=RandSeed;
  for Seed:=0 to 63 do begin
    FillChar(Seen,SizeOf(Seen),0);Women:=0;Walkers:=0;FanWomen:=0;
    for I:=0 to AmbientModelCount-1 do begin
      P:=AmbientPoolProfile(I,Seed);Q:=AmbientPoolProfile(I,Seed);
      Check(not Seen[P.CatalogIndex],'balanced prepared pool contains distinct identities');
      Seen[P.CatalogIndex]:=True;
      Check((P.Name=Q.Name)and(P.Hair=Q.Hair)and(P.Headwear=Q.Headwear)and
        CompareMem(@P.Body,@Q.Body,SizeOf(P.Body))and
        CompareMem(@P.Colors,@Q.Colors,SizeOf(P.Colors)),'pool selection deterministic');
      if P.Body.Sex>=0.5 then Inc(Women);
      if P.Kind=akWalker then Inc(Walkers);
      Check(Ord(P.Kind)=I mod 2,'pool matches actual walking/running definition activity');
    end;
    Check((Women=4)and(Walkers=4),'every seed has four women/men and four walkers/runners');
    { Same numeric selection as the production 24 actors borrowing eight
      definitions; no GL or model publication is claimed by this CPU test. }
    for I:=0 to 23 do begin
      P:=AmbientPoolProfile(I mod AmbientModelCount,Seed);
      F:=SpectatorProfileFor(P,Seed,I);
      Q:=SpectatorProfileFor(P,Seed,I);
      Check(not Seen[F.CatalogIndex],'spectator duplicates a nearby face or a walker');
      Seen[F.CatalogIndex]:=True;
      Check(F.Kind=P.Kind,'spectator activity changed');
      { Shared fits retain the base model. The individually fitted version
        must retain the authored catalog shoulders on both platforms. }
      if ShareCrowdFits then
        Check(CompareMem(@F.Body,@P.Body,SizeOf(P.Body)),'mobile fan did not reuse the prepared body');
      Authored:=AmbientProfile(F.CatalogIndex);
      F:=SpectatorProfileFor(P,Seed,I,False);
      Check((Abs(F.Body.ShoulderWidth-Authored.Body.ShoulderWidth)<1e-5)and
        (Abs(F.Body.ShoulderSlope-Authored.Body.ShoulderSlope)<1e-5),
        'male and female spectators retain selected authored shoulders');
      F:=SpectatorProfileFor(P,Seed,I);
      Check((F.Body.Sex>=0.5)=(P.Body.Sex>=0.5),'spectator retains definition sex');
      for J:=0 to High(P.Outfit)do begin
        Check(F.Outfit[J]=P.Outfit[J],'spectator clothing matches borrowed definition');
        Check(F.Outfit[J]=Q.Outfit[J],'spectator clothing deterministic');
      end;
      Check((F.Name=Q.Name)and(F.Hair=Q.Hair)and
        CompareMem(@F.Body,@Q.Body,SizeOf(F.Body))and
        CompareMem(@F.Colors,@Q.Colors,SizeOf(F.Colors)),'spectator visual identity deterministic');
      if F.Body.Sex>=0.5 then Inc(FanWomen);
      if F.Body.Sex>=0.5 then Check((F.Beard=rbNone)and(F.Mustache=rmNone),'female spectator facial hair');
      Check((F.Beard=AmbientProfile(F.CatalogIndex).Beard)and
        (F.Mustache=AmbientProfile(F.CatalogIndex).Mustache),'spectator changed facial hair');
    end;
    Check(FanWomen=12,'24 spectator selections contain exactly twelve women');
  end;
  for Seed:=0 to 63 do for I:=0 to 23 do begin
    P:=AmbientPoolProfile(I mod AmbientModelCount,Seed,True);
    Q:=AmbientPoolProfile(I mod AmbientModelCount,Seed);
    F:=SpectatorProfileFor(P,Seed,I);
    Check((P.CatalogIndex=Q.CatalogIndex) and (P.Kind=Q.Kind) and (P.Hair=Q.Hair),
      'cold weather replaced the person');
    Check(P.Winter and F.Winter and not Q.Winter,'weather ignored');
    Q:=SpectatorProfileFor(Q,Seed,I);
    Check((F.CatalogIndex=Q.CatalogIndex) and (F.Hair=Q.Hair) and
      (F.Body.HeightCm=Q.Body.HeightCm) and (F.Body.WeightKg=Q.Body.WeightKg),
      'spectator changed identity on seasonal switch');
    Check((F.Outfit[0]='sweatshirt') or (F.Outfit[2]='jacket'),'short sleeves in snow');
    Check((F.Outfit[1]='jeans') or (F.Outfit[1]='trousers'),'bare knees in snow');
    Check((F.Body.Sex>=0.5)=(P.Body.Sex>=0.5),'winter actor changed definition sex');
    for J:=0 to High(P.Outfit)do Check(F.Outfit[J]=P.Outfit[J],'winter outfit changed topology');
  end;
  Check(RandSeed=SavedRng,'catalog and spectator selection leave global RNG untouched');
  P:=AmbientPoolProfile(7,High(Cardinal));F:=SpectatorProfileFor(P,High(Cardinal),23);
  Check((F.Body.Sex>=0.5)=(P.Body.Sex>=0.5),'high cardinal spectator seed');
  Writeln('PASS 64 balanced eight-person pools and 1536 compatible spectator selections');
end;

procedure Roads;
var A:TTravelRoads;R:TAmbientRoute;I:Integer;Reverse:Boolean;
begin
  SetLength(A,20);
  for I:=0 to High(A)do begin
    A[I].A:=Vector3(0,0,I*10);A[I].B:=Vector3(0,0,(I+1)*10);
    A[I].Width:=4;A[I].WayId:=1;
  end;
  for Reverse:=False to True do begin
    Check(BuildAmbientRoadRoute(A,TVector3.Zero,Reverse,R),'connected local road');
    Check((R.Count>=4)and(R.Count<=AmbientRoutePoints)and(R.Length>=35),'bounded finite route');
    for I:=1 to R.Count-1 do Check(Abs((R.Points[I]-R.Points[I-1]).Length-10)<0.001,'no road gaps');
  end;
  for I:=0 to High(A)do A[I].Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_TUNNEL;
  Check(not BuildAmbientRoadRoute(A,TVector3.Zero,False,R),'pedestrians placed in a road tunnel');
  for I:=0 to High(A)do begin A[I].Traffic.Flags:=0;A[I].Width:=20 end;
  Check(not BuildAmbientRoadRoute(A,TVector3.Zero,False,R),'avoid broad arterial road');
  A:=nil;Check(not BuildAmbientRoadRoute(A,TVector3.Zero,False,R),'no invented route without roads');
  Writeln('PASS local routes both directions, continuity, arterial/missing-road rejection');
end;

procedure Motion;
var Owner:TComponent;A:TLocalBotAgent;C:TPowerController;I:Integer;D:Double;
begin
  Owner:=TComponent.Create(nil);A:=TLocalBotAgent.Create(Owner);
  try
    A.SetupActor(TCastleTransform.Create(Owner),nil,nil,nil,nil,nil);
    A.Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,2000),Vector3(2000,0,2000),Vector3(2000,0,0)],[6,6,6,6]);
    A.RecreatePhysics(pmKinematicCurrent);A.SetPhysicsLOD(plMinimal);
    A.Initialize;A.InitializeAtStart;A.Spawned:=True;A.Visible:=True;
    A.State.Walking:=True;A.State.TravelTargetSpeed:=3.3;
    C:=TPowerController.Create;A.PowerControl:=C;A.SetController(C);C.SetEnabled(True);C.SetDesiredPower(0);
    for I:=1 to 600 do A.UpdateOffline(1/60,1/60,4);
    Check(Abs(A.State.CurrentSpeed-3.3)<0.01,'runner target speed without watts');
    Check((A.State.CumulativeDistance>29)and(A.State.CumulativeDistance<34),'runner distance');
    Check((A.State.AppliedPowerWatts=0)and(A.RequestedCadence=0),'no cycling power/cadence');
    A.State.TravelTargetSpeed:=1.3;
    for I:=1 to 300 do A.UpdateOffline(1/60,1/60,4);
    Check(Abs(A.State.CurrentSpeed-1.3)<0.01,'walker speed');
    A.State.TravelTargetSpeed:=0;
    for I:=1 to 300 do A.UpdateOffline(1/60,1/60,4);
    Check(A.State.CurrentSpeed<0.001,'stop at local route end');
    A.State.Walking:=False;A.State.TravelTargetSpeed:=3.3;D:=A.State.CumulativeDistance;
    for I:=1 to 300 do A.UpdateOffline(1/60,1/60,4);
    Check(A.State.CumulativeDistance-D<0.01,'cycling does not use pedestrian speed');
    C.SetDesiredPower(220);
    for I:=1 to 600 do A.UpdateOffline(1/60,1/60,4);
    Check((A.State.CurrentSpeed>3)and(A.RequestedCadence>0),'cycling power remains functional');
    Writeln('PASS actual agent physics: run, walk, stop, zero power/cadence, cycling isolation');
  finally A.Free;Owner.Free end;
end;
procedure IndependentSlots;
var Owner:TComponent;People:TAmbientPeople;
 Replay,Restored:TAmbientReplay;I:Integer;
begin
 Owner:=TComponent.Create(nil);People:=nil;
 try
  { Construction and numeric replay require no model load or GL context. }
  People:=TAmbientPeople.Create(Owner,nil,nil,nil,nil,73);
  Check(AmbientPreparedCount=AmbientModelCount+SpectatorCapacity,'shared prepared roster does not include bounded spectators');
  Check(People.AgentAt(-1)=nil,'invalid negative slot aliases a live agent');
  Check(People.AgentAt(AmbientModelCount)=nil,'slot above capacity aliases a live agent');
  for I:=0 to AmbientModelCount-1 do
   Check(People.AgentAt(I)=nil,'unpublished slot exposed as live agent');
  Replay:=People.CaptureReplay;Replay.Clock:=137.5;Replay.NextAt:=142.25;
  Replay.Serial:=77;Replay.Started:=True;
  for I:=0 to AmbientModelCount-1 do Replay.Slots[I].Serial:=300+I*17;
  People.RestoreReplay(Replay);Restored:=People.CaptureReplay;
  Check((Restored.Clock=Replay.Clock)and(Restored.NextAt=Replay.NextAt),'shared replay clock lost');
  Check((Restored.Serial=Replay.Serial)and Restored.Started,'population replay state lost');
  for I:=0 to AmbientModelCount-1 do begin
   Check(Restored.Slots[I].Serial=Replay.Slots[I].Serial,'independent slot replay serial lost');
   Check(not Restored.Slots[I].Active,'unprepared replay invented rendered actor');
  end;
  Writeln('PASS eight inactive slots and independent replay serials; no GL/model load');
 finally People.Free;Owner.Free end;
end;
type TWalkSurface=class
  function At(X,Z,ReferenceY:Single;out Y:Single):Boolean;
end;
function TWalkSurface.At(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Y:=ReferenceY;
  Result:=(Abs(X-6)<0.9)and(Abs(Y-19)<0.3);
end;
procedure Sidewalk;
var Roads:TTravelRoads;R:TAmbientRoute;At:Single;F:TWalkSurface;I:Integer;
  procedure Segment(K:Integer;X,A,B,Level:Single;Motor:Boolean);
  begin
    Roads[K].A:=Vector3(X,Level,A);Roads[K].B:=Vector3(X,Level,B);
    Roads[K].Traffic.Flags:=TRAFFIC_KNOWN or TRAFFIC_FORWARD or TRAFFIC_HEIGHT_VALID;
    if Motor then Roads[K].Traffic.Flags:=Roads[K].Traffic.Flags or TRAFFIC_MOTOR;
    Roads[K].Width:=2.2;
  end;
  function Walk(Sign:Single):Boolean;
  begin
    Result:=BuildAmbientFootway(Roads,Vector3(0,19,0),Vector3(0,0,Sign),@F.At,R,At);
  end;
begin
  F:=TWalkSurface.Create;
  try
    SetLength(Roads,6);
    Segment(0,0,-80,80,19,True);
    Segment(1,2,-80,80,19,False);
    Segment(2,6,-80,80,24,False);
    Segment(3,6,9,-7,19,False);
    Segment(4,6,9,65,19,False);
    Segment(5,6,-7,-75,19,False);
    Check(Walk(1) and R.Footway,'connected sidewalk overlooked');
    Check((R.Length-At>58)and(At>=17.9),'insufficient approach or continuation');
    for I:=0 to R.Count-1 do begin
      Check(Abs(R.Points[I].X-6)<0.1,'wrong material or road');
      Check(Abs(R.Points[I].Y-19)<0.1,'jumped to overpass');
      if I>0 then Check(R.Points[I].Z>R.Points[I-1].Z,'backtracking on reversed links');
    end;
    Check(Walk(-1)and(R.Points[0].Z>R.Points[R.Count-1].Z),'reverse walk lost');
    Segment(4,6,9,65,24,False);
    Check(not Walk(1),'connection to a different level');
    Segment(4,6,9,65,19,True);
    Check(not Walk(1),'continued onto a motor road');
    Segment(4,6,9,65,19,False);
    Roads[3].Traffic.Flags:=0;
    Check(not Walk(1),'unknown segment became a sidewalk');

    { A 5 m shared path can have pedestrian material across the whole
      ride line. It needs the normal edge-and-shoulder behaviour. }
    SetLength(Roads,1);
    Segment(0,6,-75,75,19,False);Roads[0].Width:=5;
    Check(not BuildAmbientFootway(Roads,Vector3(6,19,0),Vector3(0,0,1),@F.At,R,At),
      'shared path accepted a spectator stop on the ride centreline');
    Check(not BuildAmbientFootway(Roads,Vector3(4,19,0),Vector3(0,0,-1),@F.At,R,At),
      'off-centre ride line inside a shared path treated as a separate sidewalk');
    Check(BuildAmbientFootway(Roads,Vector3(0,19,0),Vector3(0,0,-1),@F.At,R,At) and R.Footway,
      'a separate wide promenade should still be used');
  finally F.Free end
end;
type TSlopingVerge=class
  function Height(X,Z,ReferenceY:Single;out Y:Single):Boolean;
end;

function TSlopingVerge.Height(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin
  Y:=3+0.065*Z;
  Result:=True;
end;

procedure PedestrianRotation;
var Owner:TComponent;A:TLocalBotAgent;Ground:TSlopingVerge;
    Parent,Pivot:TCastleTransform;I:Integer;Yaw:Single;R:TVector4;
begin
  Owner:=TComponent.Create(nil);Ground:=TSlopingVerge.Create;
  A:=TLocalBotAgent.Create(Owner);
  try
    Parent:=TCastleTransform.Create(Owner);Pivot:=TCastleTransform.Create(Owner);
    Parent.Add(Pivot);
    A.SetupActor(Parent,Pivot,nil,nil,nil,nil);
    A.Path.LoadFromMemory([Vector3(0,3,0),Vector3(0,9.5,100),Vector3(100,9.5,100),Vector3(100,3,0)],[6,6,6,6]);
    A.Path.BakeWorldPoints;
    A.RecreatePhysics(pmKinematicCurrent);A.SetPhysicsLOD(plReduced);
    A.State.Walking:=True;A.State.WheelContactAtOrigin:=True;
    A.State.GroundQuery:=@Ground.Height;A.State.SlopeQuery:=@Ground.Height;
    A.Initialize;A.InitializeAtStart;
    { A walker watching the rider on a sloping verge. Physics places
      the root every frame, but a new pose may arrive much less often. }
    A.Actor.AnimationOwnsRotation:=True;
    Yaw:=ModelBaseYRotation+0.31;
    for I:=0 to 59 do begin
      A.Physics.UpdateVisualGroundPlacement(1/60);
      if (I mod 7)=0 then begin
        Yaw:=Yaw+0.027;
        Pivot.Rotation:=Vector4(0,1,0,Yaw);
      end;
      R:=Pivot.Rotation;
      Check(Abs(R.X)+Abs(R.Y-1)+Abs(R.Z)+Abs(R.W-Yaw)<1e-5,
        'physics overwrote the last accepted pose between updates');
    end;
    Check(Abs(A.State.CurrentGroundPitch)>1,'verge test needs a real incline');
    Check(Abs(Parent.Translation.Y-3)<0.02,'walking root lost height contact');
    A.Actor.AnimationOwnsRotation:=False;
    A.Physics.UpdateVisualGroundPlacement(1/60);
    R:=Pivot.Rotation;
    Check(Abs(R.X)+Abs(R.Z)>0.001,'physics-controlled model lost ground pitch');
    Writeln('PASS planted walker keeps pose on a sloping verge between worker results');
  finally A.Free;Ground.Free;Owner.Free end;
end;
begin FoldedVerge;PedestrianRotation;Sidewalk;FaceParameters;ShoulderParameters;ShoulderCatalog;Profiles;CheckSharedFits;BalancedVisualPool;Roads;Motion;IndependentSlots;Writeln('AMBIENT_PEOPLE_OK checks=',Checks) end.

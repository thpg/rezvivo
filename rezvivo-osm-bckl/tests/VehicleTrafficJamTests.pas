program VehicleTrafficJamTests;
{$mode objfpc}{$H+}
uses SysUtils,Classes,Math,fpjson,CastleVectors,CastleViewport,CastleFilesUtils,
 CastleTransform,GamePath,GameAgentControllers,GamePhysicalAgent,GameRiderTraffic,
 GameVehicleTraffic,GameVehiclePlanner,GameMotorRoads,GamePhysicsCommon,GameTrafficCollision,
 Osm3dTravelRoads,Osm3dVehicleData;
type TFixture=class
 M:TLaneManager;V:TCastleViewport;T:TVehicleTraffic;C:TMovingVehicle;
 RoadsEnabled:Boolean;Foci,Hints:TVehicleFoci;Peer:TObject;PeerH:Integer;
 constructor Create;destructor Destroy;override;
 function Roads(const P:TVector3;Radius:Single):TTravelRoads;
 procedure Path(StartX:Single;Stop:Boolean;Bounds:Single);
 procedure Tick(Dt:Single);
 procedure AddPeer(const P,D:TVector3;Kind:TTrafficParticipantKind;HL,HW:Single;Crossing:Boolean);
end;
var Checks:Integer;Report:TJSONObject;Rows:TJSONArray;
procedure Check(B:Boolean;const S:string);begin Inc(Checks);if not B then raise Exception.Create(S)end;
function TFixture.Roads(const P:TVector3;Radius:Single):TTravelRoads;
begin Result:=nil;if not RoadsEnabled then Exit;SetLength(Result,1);Result[0]:=Default(TTravelRoad);
 Result[0].A:=Vector3(-1000,0,0);Result[0].B:=Vector3(1000,0,0);Result[0].Width:=12;Result[0].WayId:=1;
 with Result[0].Traffic do begin Flags:=TRAFFIC_KNOWN or TRAFFIC_MOTOR or TRAFFIC_FORWARD or TRAFFIC_BACKWARD or TRAFFIC_HEIGHT_VALID;NodeA:=1;NodeB:=2;ForwardLanes:=2;BackwardLanes:=2;SpeedLimit:=8 end;
end;
constructor TFixture.Create;
var R:TLaneReplayState;I:Integer;
begin inherited;M:=TLaneManager.Create;M.SetRoad(12,3000);V:=TCastleViewport.Create(nil);V.Camera:=nil;
 T:=TVehicleTraffic.Create(nil,V,M);T.RoadQuery:=@Roads;RoadsEnabled:=True;
 SetLength(Foci,1);SetLength(Hints,1);Foci[0]:=Vector3(0,0,0);Hints[0]:=Vector3(1,0,0);
 T.BeforePhysics(0,Foci,True,Hints);R:=M.CaptureReplay;C:=nil;
 for I:=0 to High(R)do if R[I].Active and(R[I].Kind=tpkVehicle)then begin C:=TMovingVehicle(R[I].Tag);Break end;
 if C=nil then begin Check(T.ProbeSpawn,'bootstrap ProbeSpawn failed');R:=M.CaptureReplay;for I:=0 to High(R)do if R[I].Active and(R[I].Kind=tpkVehicle)then begin C:=TMovingVehicle(R[I].Tag);Break end end;
 Check(C<>nil,'no actual spawned car');RoadsEnabled:=False;Foci[0]:=C.Placement.Position;
 T.BeforePhysics(2.1,Foci,True,Hints);PeerH:=-1;
end;
destructor TFixture.Destroy;
begin T.Free;Peer.Free;V.Free;M.Free;inherited end;
procedure TFixture.Path(StartX:Single;Stop:Boolean;Bounds:Single);
var I:Integer;Dim:TVector3;
begin C.Placement.ModelId:=0;Dim:=VehicleDimensions(0);M.SetParticipantShape(C.Handle,tpkVehicle,Dim.Z/2,Dim.X/2,Dim.Y);
 SetLength(C.Path,3);for I:=0 to 2 do begin C.Path[I]:=Default(TMotorPathPoint);C.Path[I].Position:=Vector3(StartX+I*20,0,0);C.Path[I].RoadCenter:=C.Path[I].Position;
 C.Path[I].Distance:=I*20;C.Path[I].Width:=12;C.Path[I].Speed:=4;C.Path[I].MinOffset:=-Bounds;C.Path[I].MaxOffset:=Bounds end;
 C.Path[2].Position.X:=StartX+120;C.Path[2].RoadCenter:=C.Path[2].Position;C.Path[2].Distance:=120;
 if Stop then begin C.Path[1].Junction:=99;C.Path[1].Stop:=True;C.Path[1].Approach:=Vector3(1,0,0)end;
 C.Distance:=0;C.Placement.Position:=Vector3(StartX,0,0);C.Direction:=Vector3(1,0,0);C.Width:=12;C.Offset:=0;C.TargetOffset:=0;C.Speed:=4;
 C.Gate:=0;C.PassedStop:=-1;C.StopWait:=0;C.NextPlan:=0;C.NextExtend:=1e20;Foci[0]:=C.Placement.Position;
 M.SetRiderPose(C.Handle,C.Placement.Position,C.Direction,12,0,C.Speed);
end;
procedure TFixture.AddPeer(const P,D:TVector3;Kind:TTrafficParticipantKind;HL,HW:Single;Crossing:Boolean);
var Intent:TTrafficIntent;I:Integer;
begin Peer:=TObject.Create;PeerH:=M.RegisterRider(Peer);M.SetParticipantShape(PeerH,Kind,HL,HW,1.8);M.SetRiderPose(PeerH,P,D,10,0,0);
 if Crossing then begin Intent:=Default(TTrafficIntent);Intent.Count:=2;Intent.Ready:=False;
 for I:=0 to 1 do begin Intent.Points[I].Distance:=-15+I*90;Intent.Points[I].Position:=P+D*Intent.Points[I].Distance;Intent.Points[I].RoadCenter:=Intent.Points[I].Position;Intent.Points[I].RoadHalfWidth:=5 end;M.SetTrafficIntent(PeerH,Intent)end;
end;
procedure TFixture.Tick(Dt:Single);
begin T.BeforePhysics(Dt,Foci,True,Hints);M.Update(Dt);T.UpdatePhysics(Dt)end;
procedure StopCase(Dt:Single);
var F:TFixture;I:Integer;WaitX,WaitSeconds:Single;SawWait,SawServed:Boolean;Row:TJSONObject;
begin F:=TFixture.Create;try F.Path(-20,True,0);F.AddPeer(Vector3(0,0,-20),Vector3(0,0,1),tpkRider,0.9,0.3,True);
 SawWait:=False;SawServed:=False;WaitSeconds:=0;WaitX:=0;
 for I:=1 to Ceil(25/Dt)do begin F.Tick(Dt);
 if(F.C.Speed<0.25)and(F.C.PassedStop<0)then begin SawWait:=True;WaitX:=F.C.Placement.Position.X;WaitSeconds:=WaitSeconds+Dt end;
 if F.C.PassedStop>=0 then SawServed:=True;
 if F.C.Placement.Position.X>12 then Break;
 end;
 Row:=TJSONObject.Create(['case','stop','dt',Dt,'wait_x',WaitX,'wait_seconds',WaitSeconds,'passed_stop',F.C.PassedStop,'final_x',F.C.Placement.Position.X]);Rows.Add(Row);
 Check(SawWait,'STOP never waited');Check(WaitSeconds>=1.15,'STOP service was shorter than its required hold');Check(WaitX< -5,'STOP did not serve upstream whole-road line');Check(SawServed,'STOP wait never completed at scheduler line');Check(F.C.Placement.Position.X>12,'STOP remained deadlocked after service');
 Writeln('PASS actual STOP dt=',Dt:0:6,' wait_x=',WaitX:0:4,' final_x=',F.C.Placement.Position.X:0:4);
 finally F.Free end;
end;
procedure CorridorCase;
var F:TFixture;I,J:Integer;R:TLaneReplayState;Intent:TTrafficIntent;SawTarget,SawRamp:Boolean;MinClear,Clear,MaxError,Error,T0:Single;P,Q,Dir,Prev,Delta:TVector3;Dim:TVector3;Row:TJSONObject;
begin F:=TFixture.Create;try F.Path(0,False,3);F.C.Speed:=2;F.AddPeer(Vector3(18,0,0),Vector3(1,0,0),tpkParkedVehicle,2.2,0.85,False);
 SawTarget:=False;SawRamp:=False;MinClear:=1e20;MaxError:=0;Dim:=VehicleDimensions(0);
 for I:=1 to 1800 do begin
 F.T.BeforePhysics(1/60,F.Foci,True,F.Hints);R:=F.M.CaptureReplay;Intent:=R[F.C.Handle].Intent;
 if Abs(F.C.TargetOffset)>0.2 then begin SawTarget:=True;for J:=1 to Intent.Count-1 do if(Intent.Points[J].Distance>3)and(Abs(Intent.Points[J].Position.Z-F.C.Offset)>0.2)then SawRamp:=True end;
 Prev:=F.C.Placement.Position;F.M.Update(1/60);F.T.UpdatePhysics(1/60);
 if(F.C.Placement.Position-Prev).Length>0.00001 then begin
 Error:=1e20;for J:=1 to Intent.Count-1 do begin P:=Intent.Points[J-1].Position;Q:=Intent.Points[J].Position;Dir:=Q-P;if Dir.LengthSqr<1e-8 then Continue;T0:=EnsureRange(TVector3.DotProduct(F.C.Placement.Position-P,Dir)/Dir.LengthSqr,0,1);Error:=Min(Error,(F.C.Placement.Position-(P+Dir*T0)).Length)end;MaxError:=Max(MaxError,Error)end;
 Delta:=F.C.Placement.Position-Vector3(18,0,0);Clear:=TrafficBoxClearance(Delta.X,Delta.Z,ArcTan2(F.C.Direction.Z,F.C.Direction.X),0,Dim.Z/2,Dim.X/2,2.2,0.85);MinClear:=Min(MinClear,Clear);Check(Clear>=-0.0001,'car bypass penetrated parked body');
 if F.C.Placement.Position.X>27 then Break;
 end;
 Row:=TJSONObject.Create(['case','corridor','target_seen',SawTarget,'ramp_seen',SawRamp,'max_intent_error',MaxError,'min_clearance',MinClear,'final_x',F.C.Placement.Position.X,'final_z',F.C.Placement.Position.Z]);Rows.Add(Row);
 Check(SawTarget,'no lateral target selected');Check(SawRamp,'published intent stayed on blocked straight corridor');Check(MaxError<0.03,'actual movement diverged from published corridor');Check(F.C.Placement.Position.X>27,'car failed to pass parked obstacle');
 Writeln('PASS actual corridor error=',MaxError:0:6,' clearance=',MinClear:0:6);
 finally F.Free end;
end;
procedure StartupSpacingCase;
type TPass=record Id:QWord;Station:Single end;
var F:TFixture;R:TLaneReplayState;Car:TMovingVehicle;Last:array of TPass;
  Counts:array[0..1]of Integer;Previous,Longest:array[0..1]of Single;
  StartCount,I,J,K,Flow:Integer;Station,Time,First,Shortest:Single;
  Row:TJSONObject;Crossings:TJSONArray;
begin
  F:=TFixture.Create;
  try
    F.T.Reset;F.C:=nil;F.RoadsEnabled:=True;
    F.Foci[0]:=TVector3.Zero;F.Hints[0]:=Vector3(1,0,0);
    while not F.T.PrepareRideStart(F.Foci[0],F.Hints[0])do Sleep(1);
    R:=F.M.CaptureReplay;StartCount:=0;
    for J:=0 to High(R)do if R[J].Active and(R[J].Kind=tpkVehicle)then Inc(StartCount);
    Check(StartCount=TrafficInitialCars,'missing initial traffic on an unobstructed road');
    FillChar(Counts,SizeOf(Counts),0);FillChar(Previous,SizeOf(Previous),0);FillChar(Longest,SizeOf(Longest),0);
    Shortest:=1e9;First:=-1;Last:=nil;Crossings:=TJSONArray.Create;
    Row:=TJSONObject.Create;Rows.Add(Row);Row.Add('case','initial and replenished flow');Row.Add('start_cars',StartCount);
    Row.Add('crossings',Crossings);
    for I:=0 to 2400 do begin
      F.Tick(0.1);if I mod 4=0 then Sleep(1);
      R:=F.M.CaptureReplay;
      for J:=0 to High(R)do if R[J].Active and(R[J].Kind=tpkVehicle)then begin
        Car:=TMovingVehicle(R[J].Tag);Flow:=Car.Flow;if Flow>1 then Continue;
        Station:=Car.Placement.Position.X;if Flow=1 then Station:=-Station;
        K:=0;while(K<Length(Last))and(Last[K].Id<>Car.AudioId)do Inc(K);
        if K=Length(Last)then begin SetLength(Last,K+1);Last[K].Id:=Car.AudioId end
        else if(Last[K].Station<0)and(Station>=0)then begin
          Time:=I*0.1;if First<0 then First:=Time;
          if Counts[Flow]>0 then begin
            Shortest:=Min(Shortest,Time-Previous[Flow]);Longest[Flow]:=Max(Longest[Flow],Time-Previous[Flow]);
          end;
          Previous[Flow]:=Time;Inc(Counts[Flow]);Crossings.Add(TJSONArray.Create([Time,Flow]));
        end;
        Last[K].Station:=Station;
      end;
    end;
    Row.Add('first_seconds',First);Row.Add('minimum_same_lane_gap',Shortest);
    Row.Add('maximum_same_lane_gaps',TJSONArray.Create([Longest[0],Longest[1]]));
    Check((First>0)and(First<12),'first vehicle too late on a clear road');
    Check((Counts[0]>=5)and(Counts[1]>=5),'a stream failed to replenish');
    Check(Shortest>=5,'successive vehicles arrived in a tight group on an empty road');
    for Flow:=0 to 1 do
      Check((Longest[Flow]<45)and(240-Previous[Flow]<45),'prolonged gap on an unobstructed road');
    Writeln('PASS start cars=',StartCount,' first=',First:0:1,' arrivals=',Counts[0],'+',Counts[1],
      ' shortest same-lane gap=',Shortest:0:1,' longest=',Longest[0]:0:1,'/',Longest[1]:0:1);
  finally F.Free end;
end;

procedure ProcessionCase;
type TEvent=record Id:QWord;Model,Color,Flow:Integer;end;
var F:TFixture;R:TLaneReplayState;Events:array of TEvent;E:TEvent;C:TMovingVehicle;
 I,J,K,N,Run,MaxRun,Models,Colors,Ticks:Integer;Known:Boolean;Started:QWord;
 Hist:array[0..19]of Integer;Paint:array[0..11]of Integer;Flows:array[0..2]of Integer;
 Row:TJSONObject;Sequence,H,P,FlowHist:TJSONArray;
begin
 F:=TFixture.Create;FillChar(Hist,SizeOf(Hist),0);FillChar(Paint,SizeOf(Paint),0);FillChar(Flows,SizeOf(Flows),0);
 try
  F.RoadsEnabled:=True;F.Foci[0]:=Vector3(0,0,0);F.Hints[0]:=Vector3(1,0,0);Started:=GetTickCount64;
  for I:=0 to 18000 do begin
   F.Tick(0.1);Ticks:=I+1;R:=F.M.CaptureReplay;
   for J:=0 to High(R)do if R[J].Active and(R[J].Kind=tpkVehicle)then begin
    C:=TMovingVehicle(R[J].Tag);if(C=nil)or(C.AudioId=0)then Continue;
    Known:=False;for K:=0 to High(Events)do if Events[K].Id=C.AudioId then begin Known:=True;Break end;
    if Known then Continue;N:=Length(Events);SetLength(Events,N+1);Events[N].Id:=C.AudioId;
    Events[N].Model:=C.Placement.ModelId;Events[N].Color:=C.Placement.ColorId;Events[N].Flow:=C.Flow;
   end;
   if(Length(Events)>=100)or(GetTickCount64-Started>15000)then Break;
  end;
  for I:=1 to High(Events)do begin E:=Events[I];J:=I-1;while(J>=0)and(Events[J].Id>E.Id)do begin Events[J+1]:=Events[J];Dec(J)end;Events[J+1]:=E end;
  Sequence:=TJSONArray.Create;H:=TJSONArray.Create;P:=TJSONArray.Create;FlowHist:=TJSONArray.Create;Run:=0;MaxRun:=0;
  for I:=0 to High(Events)do begin E:=Events[I];Inc(Hist[E.Model]);Inc(Paint[E.Color]);Inc(Flows[E.Flow]);
   if(I>0)and(E.Model=Events[I-1].Model)then Inc(Run)else Run:=1;MaxRun:=Max(MaxRun,Run);
   Sequence.Add(TJSONObject.Create(['audio_id',Int64(E.Id),'model',E.Model,'color',E.Color,'flow',E.Flow]));
  end;
  Models:=0;Colors:=0;for I:=0 to 19 do begin H.Add(Hist[I]);if Hist[I]>0 then Inc(Models)end;
  for I:=0 to 11 do begin P.Add(Paint[I]);if Paint[I]>0 then Inc(Colors)end;for I:=0 to 2 do FlowHist.Add(Flows[I]);
  Row:=TJSONObject.Create(['case','actual_broadroad_successful_spawn_procession','count',Length(Events),
   'max_same_model_run',MaxRun,'distinct_models',Models,'distinct_colors',Colors,'sim_seconds',Ticks*0.1]);
  Row.Add('model_histogram',H);Row.Add('color_histogram',P);Row.Add('flow_histogram',FlowHist);Row.Add('successful_introductions',Sequence);Rows.Add(Row);
  Check(Length(Events)>=20,'too few actual successful broadroad spawns');Check((Models>1)and(Colors>1),'actual procession lacks variety');
  WriteLn('PASS actual procession count=',Length(Events),' maxrun=',MaxRun,' models=',Models,' colors=',Colors);
 finally F.Free end;
end;
procedure RestartAtMapCoordinates;
var F:TFixture;I:Integer;
begin
  F:=TFixture.Create;
  try
    F.Path(-6752,False,0);F.C.Speed:=0;
    for I:=1 to 144*2 do F.Tick(1/144);
    Check(F.C.Distance>1,'free car at map coordinates failed to restart at 144 Hz');
  finally F.Free end;
end;
procedure TerminalArrival;
var F:TFixture;I,OldHandle:Integer;OldId:QWord;Place,Dir:TVector3;V,Width:Single;R:TLaneReplayState;
begin
  F:=TFixture.Create;
  try
    F.Path(0,False,0);F.C.Path[2].Speed:=0;F.C.Distance:=117.5;
    SampleMotorPath(F.C.Path,F.C.Distance,Place,Dir,V,Width);
    Check(V>1,'tail anticipates a zero speed 2.5 m before the actual end');
    F.C.Placement.Position:=Place;F.C.Speed:=0;F.Foci[0]:=Place;
    OldHandle:=F.C.Handle;OldId:=F.C.AudioId;
    for I:=1 to 60*20 do begin
      F.Tick(1/60);
      if (F.C.AudioId<>OldId) or not F.C.Active then Break;
      if F.C.Distance>119.99 then begin
        R:=F.M.CaptureReplay;
        if F.C.Speed<0.05 then Check(not R[OldHandle].Intent.Ready,'terminal car still requesting a crossing');
      end;
    end;
    Check((not F.C.Active) or (F.C.AudioId<>OldId),'terminal car still blocking the rider at the end of trip');
    Writeln('PASS terminal arrival inside rider focus, retired after ',I/60:0:2,' s');
  finally F.Free end;
end;
{$I VehicleCyclePassingCases.inc}
var S:TStringList;
begin ApplicationDataOverride:=IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1)));Report:=TJSONObject.Create;Rows:=TJSONArray.Create;Report.Add('cases',Rows);
 try if ParamStr(3)='procession-only'then ProcessionCase
 else if ParamStr(3)='cycle-only'then CyclePassingCases
 else begin CyclePassingCases;RestartAtMapCoordinates;TerminalArrival;StartupSpacingCase;StopCase(1/30);StopCase(1/144);CorridorCase end;
 Report.Add('checks',Checks);Report.Add('passed',True)
 finally S:=TStringList.Create;try S.Text:=Report.FormatJSON;S.SaveToFile(ParamStr(2))finally S.Free end;Report.Free end;
end.


program SpectatorBehaviorTests;
{$mode objfpc}{$H+}
{ CPU-only synthetic routes and actual spectator decision state machine.
  Build with canonical app/engine source paths and private FU/FE; no GL/network. }
uses SysUtils,Math,CastleVectors,GamePath,GameSpectatorBehavior,CharacterCheer;
var Checks:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin Inc(Checks);if not Value then raise Exception.Create(Msg)end;
procedure Near(A,B,Tolerance:Single;const Msg:string);
begin Check(Abs(A-B)<=Tolerance,Format('%s: %.6f vs %.6f',[Msg,A,B]))end;
function TerminalCount(const Sites:TSpectatorSites):Integer;
var I:Integer;
begin Result:=0;for I:=0 to High(Sites)do if Sites[I].Terminal then Inc(Result)end;
procedure CheckLayout;
var P:TGamePath;Sites,Again:TSpectatorSites;I,J,Groups,Singles:Integer;
 Position:TPathPosition;Home,Center,Right,Offset:TVector3;Side,W,LastGroup:Single;Seed:Cardinal;
 procedure SameSites;
 var K:Integer;
 begin
  Check(Length(Sites)=Length(Again),'deterministic layout count');
  for K:=0 to High(Sites)do begin
   Check((Sites[K].Key=Again[K].Key)and(Sites[K].Count=Again[K].Count)and
    (Sites[K].Terminal=Again[K].Terminal),'deterministic site identity');
   Check((Sites[K].Center-Again[K].Center).Length=0,'deterministic site position');
   Near(Sites[K].Distance,Again[K].Distance,0,'deterministic route distance');
  end;
 end;
begin
 Check(SpectatorCapacity=24,'spectator pool must remain bounded to requested24');
 Check(Length(BuildSpectatorSites(nil,1))=0,'nil route invented spectators');
 P:=TGamePath.Create;
 try
  Check(Length(BuildSpectatorSites(P,1))=0,'empty route invented spectators');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,10),Vector3(0,0,30)],[6,6,6]);
  Check(Length(BuildSpectatorSites(P,1))=0,'short route invented full endpoint crowds');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[6,6,6]);
  Seed:=RandSeed;Sites:=BuildSpectatorSites(P,42);Again:=BuildSpectatorSites(P,42);SameSites;
  Check(RandSeed=Seed,'layout consumed global camera/game RNG');
  Check(TerminalCount(Sites)=2,'open route requires both endpoint crowds');
  Check((Sites[0].Count=8)and(Sites[High(Sites)].Count=8),'start/finish require eight spectators each');
  Check(Sites[0].Distance<15,'start crowd misplaced');
  Check(Sites[High(Sites)].Distance>1980,'finish crowd misplaced');
  Groups:=0;Singles:=0;LastGroup:=-1;
  for I:=0 to High(Sites)do begin
   Check(Sites[I].Key=I,'site identity not unique/stable');
   if I>0 then Check(Sites[I].Distance>Sites[I-1].Distance,'site distances not ordered');
   if not Sites[I].Terminal then begin
    Check((Sites[I].Count>=1)and(Sites[I].Count<=5),'unbounded roadside group');
    if Sites[I].Count>=3 then begin
     Inc(Groups);
     if LastGroup>=0 then Check((Sites[I].Distance-LastGroup>=360)and
      (Sites[I].Distance-LastGroup<=620),'roadside groups do not follow roughly450m spacing');
     LastGroup:=Sites[I].Distance;
    end else Inc(Singles);
   end;
   for J:=0 to Sites[I].Count-1 do begin
    Home:=SpectatorHome(P,Sites[I],J,Position,Side);
    Center:=P.RoadCenterAt(Position);W:=P.RoadWidthAt(Position);
    Right:=P.FollowDirectionXZ(Position);Right:=Vector3(-Right.Z,0,Right.X);
    Offset:=Home-Center;
    Check((Side=1)or(Side=-1),'home side is not signed road side');
    Check(TVector3.DotProduct(Offset,Right)*Side>=W*0.5+0.9,'home lies on traffic surface instead of shoulder');
    Check(Offset.Length<=W*0.5+2.08,'home unnecessarily far from roadside');
    Check(not(IsNan(Home.X)or IsNan(Home.Y)or IsNan(Home.Z)),'nonfinite home');
   end;
  end;
  Check((Groups>=3)and(Singles>=3),'route lost repeated groups or intermediate singles');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(1000,0,1000),
   Vector3(0,0,1000),Vector3(0,0,0)],[6,6,6,6,6]);
  Sites:=BuildSpectatorSites(P,42);Check(TerminalCount(Sites)=1,'closed loop duplicated start/finish crowd');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(0,0,34)],[6,6,6]);
  Sites:=BuildSpectatorSites(P,42);Check(TerminalCount(Sites)=1,'nearby endpoints were not deduplicated');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(0,0,36)],[6,6,6]);
  Sites:=BuildSpectatorSites(P,42);Check(TerminalCount(Sites)=2,'separate endpoints lost finish group');
  P.LoadFromMemory([Vector3(1000000,40,-2000000),Vector3(1000000,40,-1999000),
   Vector3(1000000,40,-1998000)],[6,6,6]);
  Sites:=BuildSpectatorSites(P,High(Cardinal));Again:=BuildSpectatorSites(P,High(Cardinal));SameSites;
  for I:=0 to High(Sites)do begin
   Home:=SpectatorHome(P,Sites[I],0,Position,Side);Near(Home.Y,40,0.001,'world-origin layout changed elevation');
  end;
  P.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[1,1,1]);
  Check(Length(BuildSpectatorSites(P,42))=0,'too-narrow road accepted crowd');
  P.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[25,25,25]);
  Check(Length(BuildSpectatorSites(P,42))=0,'arterial road accepted crowd');
 finally P.Free end;
end;
procedure CheckShoulderSpacing;
var Path:TGamePath;Sites:TSpectatorSites;Seat:array[0..7] of TVector3;
  Side:array[0..7] of Single;Pos:TPathPosition;Seed,I,J:Integer;D,MinD,MaxD,NearD,MinDepth,MaxDepth:Single;
begin
 Path:=TGamePath.Create;
 try
  Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,600),Vector3(0,0,1600)],[6,6,6]);
  for Seed:=0 to 15 do begin
   Sites:=BuildSpectatorSites(Path,Seed);MinD:=100;MaxD:=0;MinDepth:=100;MaxDepth:=0;
   for I:=0 to 7 do begin
    Seat[I]:=SpectatorHome(Path,Sites[0],I,Pos,Side[I]);D:=SpectatorShoulderOffset(Sites[0],I);
    MinDepth:=Min(MinDepth,D);MaxDepth:=Max(MaxDepth,D);
   end;
   for I:=0 to 7 do begin
    NearD:=100;
    for J:=0 to 7 do if (I<>J) and (Side[I]=Side[J]) then NearD:=Min(NearD,(Seat[I]-Seat[J]).Length);
    Check(NearD>0.68,'crowd intersects a neighbor');MinD:=Min(MinD,NearD);MaxD:=Max(MaxD,NearD);
   end;
   Check(MaxDepth-MinDepth>0.65,'crowd returned to a line along the kerb');
   Check(MaxD-MinD>0.25,'crowd returned to regular intervals');
  end;
 finally Path.Free end;
end;
procedure CheckRoadsideMixture;
var P:TGamePath;Sites,Again:TSpectatorSites;Seed:Cardinal;
 SeedIndex,I,SingleCount,PairCount,GroupCount:Integer;BeforeRng:LongInt;
begin
 P:=TGamePath.Create;
 try
  P.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,1000),Vector3(0,0,2000)],[6,6,6]);
  for SeedIndex:=0 to 32 do begin
   if SeedIndex=32 then Seed:=High(Cardinal)else Seed:=Cardinal(SeedIndex);
   BeforeRng:=RandSeed;Sites:=BuildSpectatorSites(P,Seed);
   Check(RandSeed=BeforeRng,'mixed layout consumed global RNG for seed '+UIntToStr(Seed));
   Again:=BuildSpectatorSites(P,Seed);
   Check(RandSeed=BeforeRng,'repeated mixed layout consumed global RNG');
   Check(Length(Sites)=Length(Again),'repeated mixed layout changed site count');
   SingleCount:=0;PairCount:=0;GroupCount:=0;
   for I:=0 to High(Sites)do begin
    Check((Sites[I].Key=Again[I].Key)and(Sites[I].Count=Again[I].Count)and
     (Sites[I].Terminal=Again[I].Terminal),'mixed layout identity not deterministic');
    Check((Sites[I].Center-Again[I].Center).Length=0,'mixed layout position not deterministic');
    Check(Sites[I].Distance=Again[I].Distance,'mixed layout distance not deterministic');
    if Sites[I].Terminal then Continue;
    case Sites[I].Count of
     1:Inc(SingleCount);
     2:Inc(PairCount);
     3..5:Inc(GroupCount);
     else Check(False,'mixed layout contains unbounded roadside count');
    end;
   end;
   Check(SingleCount>0,'2km route has no actual Count=1 site for seed '+UIntToStr(Seed));
   Check(PairCount>0,'2km route has no actual Count=2 site for seed '+UIntToStr(Seed));
   Check(GroupCount>0,'2km route has no Count>=3 group for seed '+UIntToStr(Seed));
   Writeln('MIXTURE seed=',Seed,' singles=',SingleCount,' pairs=',PairCount,' groups=',GroupCount);
  end;
 finally P.Free end;
end;
procedure CheckRunLifecycle(FPS:Integer);
var S,Before,Replay:TSpectatorState;I,RunFrames,ReturnFrames:Integer;Dt,MaximumTravel:Single;
begin
 Dt:=1/FPS;S:=Default(TSpectatorState);StepSpectator(S,0,Dt,5,7,True);
 Check(S.Action=saRun,'eligible nearby spectator did not start run');RunFrames:=0;MaximumTravel:=0;
 repeat
  Inc(RunFrames);Before:=S;StepSpectator(S,0,Dt,8,7,True);
  Check((S.Travel>=0)and(S.Travel<=14.001),'run exceeded bounded distance');
  Check(S.Speed<=3.401,'run exceeded bounded speed');MaximumTravel:=Max(MaximumTravel,S.Travel);
  Check(RunFrames<=FPS*5,'run episode never ends');
 until S.Action<>saRun;
 Check(S.Action=saReturn,'run must end in controlled return');
 Check(RunFrames*Dt<=4.2+Dt,'run exceeded bounded episode time');
 ReturnFrames:=0;
 repeat
  Inc(ReturnFrames);Before:=S;StepSpectator(S,0,Dt,40,7,True);
  Check(S.Travel<=Before.Travel+0.00001,'return moved farther from home');
  Check(S.Travel>=0,'return passed its home');Check(ReturnFrames<=FPS*12,'return did not finish');
 until S.Action<>saReturn;
 Check(S.Action=saCooldown,'returned runner skipped cooldown');Near(S.Travel,0,0.00001,'return did not reach home');
 for I:=1 to FPS*24 do StepSpectator(S,0,Dt,5,7,True);
 Check(S.Action=saCooldown,'spectator repeatedly reacts while rider remains nearby');
 StepSpectator(S,0,Dt,40,7,True);Check(S.Action=saIdle,'cooled spectator did not rearm after departure');
 S:=Default(TSpectatorState);StepSpectator(S,0,Dt,5,7,True);
 for I:=1 to FPS do StepSpectator(S,0,Dt,5,7,True);
 Before:=S;Check(Before.Travel>0,'blocked-corridor fixture never moved');
 StepSpectator(S,0,Dt,5,7,False);
 Check(S.Action=saReturn,'unsafe run corridor did not trigger return');
 Check(S.Travel<=Before.Travel+0.00001,'lost safe corridor still advanced one forward step');
 Replay:=Before;
 for I:=1 to FPS*3 do StepSpectator(Replay,0,Dt,40,7,True);
 S:=Before;for I:=1 to FPS*3 do StepSpectator(S,0,Dt,40,7,True);
 Check(CompareMem(@S,@Replay,SizeOf(S)),'copied spectator state did not replay deterministically');
 Writeln('PASS bounded spectator run/return/replay fps=',FPS,' max_distance=',MaximumTravel:0:3);
end;
procedure CheckGestures;
var S:TSpectatorState;Seen:array[TSpectatorAction]of Boolean;Seed,I:Integer;SawCrouch,SawAir:Boolean;
begin
 FillChar(Seen,SizeOf(Seen),0);SawCrouch:=False;SawAir:=False;
 for Seed:=0 to 127 do begin
  S:=Default(TSpectatorState);StepSpectator(S,Seed,1/60,10,7,False,False,False,SpectatorDances(Seed,0,False));
  Check(S.Action in[saWave,saJump,saLean,saDance,saClap],'unsafe run admission ignored shoulder gate');Seen[S.Action]:=True;
  for I:=1 to 60*7 do begin
   StepSpectator(S,Seed,1/60,10,7,False);
   if not((S.Gesture.Wave>=0)and(S.Gesture.Wave<=1))then WriteLn('WAVE_DIAG seed=',Seed,' i=',I,' wave=',S.Gesture.Wave:0:12,' elapsed=',S.Elapsed:0:8);
   { Quintic envelope evaluated in Single can cancel to six ULP above one. }
   Check((S.Gesture.Wave>=-0.000002)and(S.Gesture.Wave<=1.000002),'wave amplitude unbounded');
   Check((S.Gesture.Lean>=-0.000002)and(S.Gesture.Lean<=1.000002),'lean amplitude unbounded');
   Check((S.JumpHeight>=0)and(S.JumpHeight<=Sqr(9.81*0.38/2)/(2*9.81)+0.00001),'jump height exceeds ballistic apex');
   Check((S.Gesture.Crouch>=0)and(S.Gesture.Crouch<=0.10/0.065+0.00001),'grounded crouch amplitude unbounded');
   Check(not((S.JumpHeight>0.0001)and(S.Gesture.Crouch>0.0001)),'airborne jump and ground compression overlap');
   SawCrouch:=SawCrouch or(S.Gesture.Crouch>0.2);SawAir:=SawAir or(S.JumpHeight>0.05);
   Check(S.Travel=0,'stationary cheer moved onto road');
  end;
  Check(S.Action=saCooldown,'gesture did not end in cooldown');
 end;
 Check(Seen[saWave]and Seen[saJump]and Seen[saLean]and Seen[saDance]and Seen[saClap],'seeded catalog lost gesture variety');
 Check(SawCrouch and SawAir,'jump cycle lost grounded compression or airborne phase');
 S:=Default(TSpectatorState);for I:=1 to 600 do StepSpectator(S,7,0.1,5,0,True);
 Check((S.Action=saIdle)and(S.Reaction=0),'stationary rider triggers repeated reactions');
 for I:=1 to 600 do StepSpectator(S,7,0.1,100,7,True);
 Check((S.Action=saIdle)and(S.Reaction=0),'distant rider triggers reactions');
 StepSpectator(S,4,0.1,5,30,True);Check(S.Action<>saRun,'spectator chased a fast vehicle');
end;
procedure CheckStartAndConversation(FPS:Integer);
var Seed:Cardinal;I,LastReaction,WaveStarts,PulseStarts:Integer;
 S,Replay,Paused,WithoutCompany:TSpectatorState;Dt,FirstWave,MaxPulse,LastPulse:Single;
begin
 Dt:=1/FPS;
 for Seed:=0 to 127 do begin
  S:=Default(TSpectatorState);FirstWave:=-1;LastReaction:=0;WaveStarts:=0;
  for I:=1 to FPS*30 do begin
   StepSpectator(S,Seed,Dt,5,0,True,True,True,SpectatorDances(Seed,0,True));
   if(Max(Max(S.Gesture.Wave,S.Gesture.Dance),S.Gesture.Clap)>0.05)and(FirstWave<0)then FirstWave:=I/FPS;
   if S.Reaction<>LastReaction then begin Inc(WaveStarts);LastReaction:=S.Reaction end;
   Check(not(S.Action in[saRun,saReturn]),'start crowd ran before the bicycle moved');
   Near(S.Speed,0,0,'stationary start has locomotion speed');Near(S.Travel,0,0,'stationary start travels');
  end;
  if (Seed and 7) in [3,4] then begin
   Check((FirstWave>0.5) and (FirstWave<5),'individual greeting latency');
   Check(WaveStarts>=1,'enthusiastic spectator remained passive');
  end else Check((FirstWave<0) and (WaveStarts=0),'quiet spectator copied the start group');
  S:=Default(TSpectatorState);
  for I:=1 to FPS*30 do StepSpectator(S,Seed,Dt,5,0,True,False,False);
  Check((S.Action=saIdle)and(S.Reaction=0),'nonterminal stationary behavior changed');
 end;
 { The runner's old moving-rider trigger is retained, but a potential runner
   at the grid must greet rather than moving along the road. }
 S:=Default(TSpectatorState);StepSpectator(S,0,Dt,5,7,True,True,False);
 Check(S.Action=saRun,'moving rider no longer triggers eligible accompanying runner');
 for Seed:=0 to 31 do begin
  S:=Default(TSpectatorState);Replay:=S;WithoutCompany:=S;
  LastPulse:=0;MaxPulse:=0;PulseStarts:=0;
  for I:=1 to FPS*30 do begin
   StepSpectator(S,Seed,Dt,5,0,False,False,True);
   StepSpectator(Replay,Seed,Dt,5,0,False,False,True);
   StepSpectator(WithoutCompany,Seed,Dt,5,0,False,False,False);
   Check(CompareMem(@S,@Replay,SizeOf(S)),'conversation replay is not deterministic');
   Check((S.Gesture.Conversation>=0)and(S.Gesture.Conversation<=1),'conversation pulse out of range');
   Near(WithoutCompany.Gesture.Conversation,0,0,'solo spectator talks to absent neighbor');
   if(S.Gesture.Conversation>0.05)and(LastPulse<=0.05)then Inc(PulseStarts);
   LastPulse:=S.Gesture.Conversation;MaxPulse:=Max(MaxPulse,LastPulse);
   { Test an already published stable idle pulse. TGameSpectators.Update also
     exits before StepSpectator whenever the simulation is paused (Dt=0). }
   Paused:=S;StepSpectator(Paused,Seed,0,5,0,False,False,True);
   Check(CompareMem(@S,@Paused,SizeOf(S)),'Dt=0 advances conversation/state');
  end;
  Check(MaxPulse>0.99,'neighbor conversation has no full pulse');
  Check(PulseStarts>=2,'neighbor conversation does not recur');
  Check((S.Action=saIdle)and(S.Travel=0),'conversation starts locomotion');
 end;
 Writeln('PASS start waves/nonterminal compatibility/conversation replay and pause at ',FPS,' FPS');
end;
procedure CheckTurning;
var S,CopyState:TSpectatorState;I,J,Swing,Planted,Steps:Integer;
  Body,OtherBody,PrevBody,PrevFoot,Target:Single;
begin
 S:=Default(TSpectatorState);S.Action:=saWave;Body:=2.9;Steps:=0;
 FacePasser(S,5,0,Body,Body,False,Body);
 for I:=1 to 360 do begin
  PrevBody:=Body;CopyState:=S;OtherBody:=Body;
  Target:=2.9+Min(2.1,I/70.0);
  FacePasser(S,5,1/60,Target,2.9,False,Body);
  FacePasser(CopyState,5,1/60,Target,2.9,False,OtherBody);
  Check(CompareMem(@S,@CopyState,SizeOf(S)) and (Body=OtherBody),'turn replay diverged');
  Check(Abs(Body-PrevBody)<0.06,'body angle discontinuity');
  Check((S.Gesture.StepLift[0]*S.Gesture.StepLift[1])=0,'both feet lifted');
  if (S.Gesture.StepLift[0]+S.Gesture.StepLift[1])>0.1 then begin
   Swing:=Ord(S.Gesture.StepLift[1]>0);Planted:=1-Swing;
   PrevFoot:=Body+S.Gesture.FootYaw[Planted];OtherBody:=Body;CopyState:=S;
   FacePasser(CopyState,5,1/120,Target,2.9,False,OtherBody);
   Near(PrevFoot,OtherBody+CopyState.Gesture.FootYaw[Planted],0.00001,'support rotated during other foot swing');
   Inc(Steps);
  end;
  for J:=0 to 1 do Check(Abs(S.Gesture.FootYaw[J])<0.32,'feet twisted beyond step length');
  if I=12 then Check((Body=PrevBody) and (S.Gesture.LookYaw>0.1),'head failed to lead');
 end;
 Check((Steps>35) and (Body>4.15),'turn did not move actual body in steps');
end;
procedure CheckJumpMotion;
const Knots:array[0..4]of Single=(0.20,0.32,0.70,0.82,1.10);
      ExpectedH:array[0..4]of Single=(-0.065,0,0,-0.10,0);
      ExpectedV:array[0..4]of Single=(0,9.81*0.38/2,-9.81*0.38/2,0,0);
      ExpectedA:array[0..4]of Single=(0,-9.81,-9.81,0,0);
var I,J:Integer;H,V,A,LH,LV,LA,RH,RV,RA,T,MinH,MinT,MaxH:Single;
begin
 for I:=0 to High(Knots)do begin
  SpectatorJumpMotion(Knots[I],H,V,A);
  Near(H,ExpectedH[I],0.000002,'jump boundary height');
  Near(V,ExpectedV[I],0.00005,'jump boundary velocity');
  Near(A,ExpectedA[I],0.002,'jump boundary acceleration');
  SpectatorJumpMotion(Knots[I]-0.000001,LH,LV,LA);
  SpectatorJumpMotion(Knots[I]+0.000001,RH,RV,RA);
  Near(LH,RH,0.00001,'jump C0 continuity');
  Near(LV,RV,0.0001,'jump C1 continuity');
  Near(LA,RA,0.04,'jump C2 continuity');
 end;
 MinH:=1;MaxH:=-1;MinT:=0;for I:=0 to 11000 do begin T:=I/10000;SpectatorJumpMotion(T,H,V,A);if H<MinH then begin MinH:=H;MinT:=T end;MaxH:=Max(MaxH,H)end;WriteLn('JUMP_RANGE min=',MinH:0:9,' at=',MinT:0:8,' max=',MaxH:0:9);
 for I:=0 to 1100 do begin
  T:=I/1000;SpectatorJumpMotion(T,H,V,A);
  Check(not IsNan(H)and not IsInfinite(H)and not IsNan(V)and not IsInfinite(V)
    and not IsNan(A)and not IsInfinite(A),'jump finite H/V/A');
  if not((H>=-0.10001)and(H<=Sqr(9.81*0.38/2)/(2*9.81)+0.00001))then WriteLn('JUMP_ENVELOPE_DIAG t=',T:0:8,' h=',H:0:9,' v=',V:0:9,' a=',A:0:9);
  Check((H>=-0.10001)and(H<=Sqr(9.81*0.38/2)/(2*9.81)+0.00001),'jump physical height envelope');
  if(T>0.3201)and(T<0.6999)then begin
   Check(H>0,'flight must clear ground');Near(A,-9.81,0.00001,'ballistic flight gravity');
  end;
  if(T>0.0001)and(T<0.1999)then Check(H<0,'anticipation compresses support');
  if(T>0.7001)and(T<1.0999)then Check(H<0,'landing absorbs before returning to rest');
  if(I>0)and(I<1100)then begin
   SpectatorJumpMotion(T-0.0002,LH,LV,LA);SpectatorJumpMotion(T+0.0002,RH,RV,RA);
   Near((RH-LH)/0.0004,V,0.001,'jump analytic velocity matches height derivative');
   Near((RV-LV)/0.0004,A,0.2,'jump analytic acceleration matches velocity derivative');
  end;
 end;
 SpectatorJumpMotion(0.51,H,V,A);Near(V,0,0.00001,'flight apex velocity');
 Check(H>0.17,'jump has a real airborne apex');
 Writeln('PASS jump C2 boundaries/ballistic support/analytic derivatives');
end;
procedure CheckChangingRoles;
var S,CopyState:TSpectatorState;I:Integer;SawGreeting,SawWalk:Boolean;
    Seen:array[TWaitingPose] of Boolean;P:TWaitingPose;
begin
  FillChar(Seen,SizeOf(Seen),0);
  for I:=0 to 7 do Seen[WaitingGesture(I,0).WaitingPose]:=True;
  for P:=Low(P) to High(P) do Check(Seen[P],'a start group missed a waiting pose');
  S:=Default(TSpectatorState);S.Action:=saWalk;SawGreeting:=False;
  for I:=1 to 250 do StepPassingPerson(S,1,0.05,12,5,1.3,False);
  Check(PersonIsWalking(S.Action),'walker stopped without a verified shoulder');
  for I:=1 to 360 do begin
    CopyState:=S;
    StepPassingPerson(S,1,0.05,12,5,0,True);StepPassingPerson(CopyState,1,0.05,12,5,0,True);
    Check(CompareMem(@S,@CopyState,SizeOf(S)),'role change diverged on replay');
    Check((S.Gesture.WaitingPose=wpPhone) and (S.Gesture.Side<0),'identity or phone hand changed with role');
    SawGreeting:=SawGreeting or (S.Gesture.Wave+S.Gesture.Dance>0.2);
    if SawGreeting and PersonIsWalking(S.Action) then Break;
  end;
  Check(SawGreeting and PersonIsWalking(S.Action),'passing walker failed to greet and resume');
  StepPassingPerson(S,1,0.05,12,5,1,True);
  Check(PersonIsWalking(S.Action),'walker greeted again before rearming');
  S:=Default(TSpectatorState);S.Action:=saCooldown;S.Duration:=20;SawWalk:=False;
  for I:=1 to 600 do begin
    StepSpectator(S,4,0.05,45,5,False,False,False,False,True);
    SawWalk:=SawWalk or (S.Action=saWalk);
    if SawWalk and (S.Action=saIdle) then Break;
  end;
  Check(SawWalk and (S.Action=saIdle) and (S.Travel>13.9),'spectator did not walk to the next safe standing point');
  StepSpectator(S,4,0.05,8,6,False,False,False,False,True);
  Check(S.Action in [saWave,saLean,saJump,saDance],'former pedestrian cannot cheer at the new position');
  Near(S.Travel,14,0.025,'greeting returned pedestrian to old home');
  Writeln('PASS pedestrian/spectator transitions, persistent item and replay');
end;
procedure CheckPasserSelection;
var Riders:TSpectatorPassers;P:TVector3;S:TSpectatorState;I:Integer;Yaw:Single;
begin
  P:=Vector3(0,0,0);SetLength(Riders,3);
  for I:=0 to 2 do begin Riders[I].Id:=I+1;Riders[I].Forward:=Vector3(0,0,1);Riders[I].Speed:=7 end;
  Riders[0].Position:=Vector3(3,0,9);Riders[1].Position:=Vector3(3,0,-8);Riders[2].Position:=Vector3(2,7,-2);
  Check(SelectPassingRider(Riders,P,3,0)=1,'watch the next approaching cyclist on this road');
  Riders[0].Position:=Vector3(3,0,-7.5);
  Check(SelectPassingRider(Riders,P,3,2)=1,'keep attention in a compact bunch');
  Riders[1].Position.Z:=26;
  Check(SelectPassingRider(Riders,P,3,2)=0,'release departing rider');
  Riders[0].Speed:=0;Riders[1].Speed:=0;
  Check(SelectPassingRider(Riders,P,3,0)<0,'parked and vertically separated riders');
  S:=Default(TSpectatorState);Yaw:=0;S.Action:=saWave;
  for I:=0 to 59 do FacePasser(S,3,1/60,1.7,0,False,Yaw);
  Check(S.Turn.Center.Length>0.04,'turn must move the supporting base');
  Check(S.Turn.Center.Length<=0.271,'pivot drifted away from the shoulder');
end;
begin
 CheckPasserSelection;CheckShoulderSpacing;CheckTurning;CheckChangingRoles;CheckRoadsideMixture;CheckLayout;CheckJumpMotion;CheckGestures;CheckRunLifecycle(10);CheckRunLifecycle(30);CheckRunLifecycle(144);
 CheckStartAndConversation(10);CheckStartAndConversation(30);CheckStartAndConversation(144);
 Writeln('PASS SpectatorBehaviorTests ',Checks,' synthetic layout/state checks');
end.

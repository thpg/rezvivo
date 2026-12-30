program SpectatorBehaviorTests;
{$mode objfpc}{$H+}
{ CPU-only synthetic routes and actual spectator decision state machine.
  Build with canonical app/engine source paths and private FU/FE; no GL/network. }
uses {$ifdef UNIX}cthreads,{$endif} SysUtils,Math,CastleVectors,GamePath,GameSpectatorBehavior,CharacterCheer;
var Checks:Integer;
procedure Check(Value:Boolean;const Msg:string);
begin Inc(Checks);if not Value then raise Exception.Create(Msg)end;
procedure Near(A,B,Tolerance:Single;const Msg:string);
begin Check(Abs(A-B)<=Tolerance,Format('%s: %.6f vs %.6f',[Msg,A,B]))end;
function TerminalCount(const Sites:TSpectatorSites):Integer;
var I:Integer;
begin Result:=0;for I:=0 to High(Sites)do if Sites[I].Terminal then Inc(Result)end;
procedure CheckDensity;
var Site,Member,Q,People,Women:Integer;
begin
  {$ifdef ANDROID}
  Check(SpectatorCapacity=8,'mobile fits two groups at the highest mobile setting');
  {$else}
  Check(SpectatorCapacity=24,'desktop spectator budget changed');
  {$endif}
  for Site:=0 to 15 do
    for Q:=0 to 4 do begin
      People:=0;Women:=0;
      for Member:=0 to 7 do begin
        if not SpectatorSelected(Site,Member,Q) then Continue;
        Inc(People);
        if ((Site+Member) and 3) in [0,3] then Inc(Women);
        if Q<4 then Check(SpectatorSelected(Site,Member,Q+1),'lost an existing fan on raising density');
      end;
      Check(People=Q*2,'density no longer selects pairs');
      if Q in [1,2,4] then Check(Women=Q,'unbalanced selection for the available models');
    end;
end;
procedure CheckWalledVerge;
var P,R:TGamePath; S:TSpectatorSites; I:Integer; Pos:TPathPosition;
  V:array[0..9] of TVector3; Width:array[0..9] of Single;
  Wall:array[0..9] of Boolean;
begin
  P:=TGamePath.Create; R:=TGamePath.Create;
  try
    for I:=0 to 9 do begin
      V[I]:=Vector3(0,0,I*75);Width[I]:=8.7; Wall[I]:=True
    end;
    P.LoadFromMemory(V,Width);
    Check(Length(BuildSpectatorSites(P,7))>=3,'open road missing spectators');
    P.SetWalledVerge(Wall);
    Check(Length(BuildSpectatorSites(P,7))=0,'sites inside motorway tunnel');
    for I:=0 to 9 do Wall[I]:=(I>=2) and (I<=4);
    P.SetWalledVerge(Wall);
    P.CopyTo(R,True);
    Pos.T:=0.5;
    for I:=0 to 9 do begin
      Pos.Segment:=I;
      Check(P.WalledVergeAt(Pos)=((I>=1) and (I<=4)),'wall bounds');
      Check(R.WalledVergeAt(Pos)=((I>=5) and (I<=8)),'reversed wall bounds')
    end;
    S:=BuildSpectatorSites(P,7);
    Check(Length(S)>=2,'open shoulders away from tunnel');
    for I:=0 to High(S) do Check(not P.WalledVergeAt(S[I].Position),'spectator at a wall');
    R.LoadFromMemory(V,Width);
    for I:=0 to 9 do begin Pos.Segment:=I;Check(not R.WalledVergeAt(Pos),'stale retaining wall') end
  finally R.Free; P.Free end
end;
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
 CheckDensity;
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
procedure CheckStanceDecisions;
var S,Paused:TSpectatorState;Rider:TSpectatorPasser;
    FPS,Seed,CaseId,K,First,Previous,Steps,Pivots:Integer;
    Dt,T,Body,PreviousYaw,Target,Side,Forecast,EndYaw,Travel:Single;
    Cancelled,Air,HasLoad,Saw,Switched:Boolean;Landing:TVector2;
begin
  Rider:=Default(TSpectatorPasser);
  Rider.Position:=Vector3(7,0,0.5);Rider.Forward:=Vector3(-1,0,0);
  Near(PassingYawChange(Rider,TVector3.Zero),0,1e-6,'stationary forecast');
  for FPS in [12,30,60,144] do for Seed:=0 to 23 do for CaseId:=0 to 8 do begin
    Dt:=1/FPS;Side:=1-2*(Seed and 1);Body:=0;
    S:=Default(TSpectatorState);S.Action:=saWave;S.Gesture:=WaitingGesture(Seed,0);
    if CaseId=6 then begin
      S.Action:=saIdle;StartSpectatorRest(S,rpSquatting)
    end;
    FacePasser(S,Seed,0,0,0,False,Body);
    First:=-1;Steps:=0;Pivots:=0;Travel:=0;EndYaw:=0;Landing:=TVector2.Zero;
    Saw:=False;Air:=False;HasLoad:=False;Switched:=False;Cancelled:=False;
    for K:=1 to 5*FPS do begin
      T:=K*Dt;Forecast:=0;Target:=1.7*Side;
      case CaseId of
        0:Target:=0.88*Sin(1.34*T);
        1:Target:=1.95*Sin(4.7*T)*Side;
        2:Target:=DegToRad(88)*Side;
        3:Target:=ArcTan2(Sin(Pi+0.138*Sin(T*6.28)),Cos(Pi+0.138*Sin(T*6.28)));
        4:if S.Turn.Swing>=0 then Cancelled:=True;
        5:if Air then Switched:=True;
        7:begin
          Rider.Position:=Vector3(Side*7,0,0.5);Rider.Forward:=Vector3(-Side,0,0);Rider.Speed:=11;
          Target:=ArcTan2(Rider.Position.X,Rider.Position.Z);
          Forecast:=PassingYawChange(Rider,TVector3.Zero);
          Check(Target*Forecast<0,'forecast tracked the wrong direction');
        end;
        8:if T>2.25 then S.ReturningToRest:=True;
      end;
      if Cancelled or Switched then Target:=0;
      Previous:=S.Turn.Swing;PreviousYaw:=Body;
      FacePasser(S,Seed,Dt,Target,0,False,Body,Forecast);
      Travel:=Travel+Abs(Body-PreviousYaw);
      if (K=FPS) or (K=FPS*2) then begin
        Paused:=S;PreviousYaw:=Body;
        FacePasser(Paused,Seed,0,-Target,0,False,PreviousYaw,-Forecast);
        Check((PreviousYaw=Body) and CompareMem(@S,@Paused,SizeOf(S)),'paused turn advanced');
      end;
      if (Previous<0) and (S.Turn.Swing>=0) then begin
        if First<0 then First:=S.Turn.Swing;
        if S.Turn.Pivot then Inc(Pivots) else Inc(Steps);
        EndYaw:=S.Turn.EndYaw;Landing:=S.Turn.StepTo;
      end;
      if Abs(S.Gesture.StepWeight)>0.09 then HasLoad:=True;
      if Max(S.Gesture.StepLift[0],S.Gesture.StepLift[1])>0.015 then begin
        Check(HasLoad,'shoe lifted before transferring weight');
        Air:=True;
      end;
      if (CaseId=5) and Switched and (Previous>=0) then begin
        Check((EndYaw=S.Turn.EndYaw) and ((Landing-S.Turn.StepTo).LengthSqr=0),'retargeted in flight');
        if S.Turn.Swing<0 then Saw:=True;
      end;
      Check(S.Turn.Center.LengthSqr<Sqr(0.271),'turn wandered out of the verified patch');
      Check(S.Gesture.StepLift[0]*S.Gesture.StepLift[1]=0,'turn lost both supports');
    end;
    case CaseId of
      0,1,7:Check((Steps=0) and (Pivots=0) and (Abs(Body)<0.26),'unnecessary turn for a glance');
      2:begin
        Check((Steps=1) and (Pivots<=1) and Air,'extra or missing footfall for a side turn');
        Check(First=Ord(Side<0),'turn crossed the trailing leg');
      end;
      3:Check((Travel<2.1) and (Abs(Body)>0.8),'repeated reversals at pi');
      4:Check(Cancelled and not Air and (S.Turn.Center.LengthSqr=0),'took an obsolete step');
      5:Check(Saw,'did not finish an interrupted swing');
      6:Check((First<0) and (Body=0),'turning under bent knees');
      8:Check((Abs(Body)<0.005) and (S.Turn.Center.LengthSqr<1e-7) and
        (Abs(S.Gesture.HeelYaw[0])+Abs(S.Gesture.HeelYaw[1])<0.0001),'lost the original seat');
    end;
  end;
  Writeln('PASS stance, attention, rear crossing, recovery, forecast and cancellation at four rates');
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
procedure CheckHandRelease(Fps:Integer);
var S,Replay:TSpectatorState;I:Integer;Dt,Speed,Prev,Goal:Single;Greeted:Boolean;
begin
  Dt:=1/Fps;Speed:=1.4;Greeted:=False;
  S:=Default(TSpectatorState);S.Action:=saWalk;S.Duration:=0.75;
  S.Gesture:=WaitingGesture(1,0);S.Gesture.Rest:=0;
  for I:=1 to 12*Fps do begin
    Prev:=S.Gesture.Rest;Replay:=S;
    StepPassingPerson(S,1,Dt,12,5.5,Speed,True);
    StepPassingPerson(Replay,1,Dt,12,5.5,Speed,True);
    Check(CompareMem(@S,@Replay,SizeOf(S)),'hand release diverged on replay');
    if S.Action=saWave then Greeted:=True;
    if PersonIsWalking(S.Action) then Goal:=1.4 else Goal:=0;
    Speed:=Speed+EnsureRange((Goal-Speed)*4,-4,2)*Dt;
    Check(Abs(S.Gesture.Rest-Prev)<2.65*Dt,'gesture skipped the final part of a stop');
    Check((S.Gesture.Rest>=0) and (S.Gesture.Rest<=1),'gesture overshot its goal');
    if Abs(S.RestRate)>0.3 then begin
      Replay:=S;StepPassingPerson(Replay,1,0,12,5.5,Speed,True);
      Check(CompareMem(@S,@Replay,SizeOf(S)),'pause advanced the gesture');
    end;
  end;
  Check(Greeted and PersonIsWalking(S.Action) and (S.Gesture.Rest=0) and (S.RestRate=0),
    'hands did not return to a cacheable walking pose');
  S.Gesture:=WaitingGesture(3,0);S.Gesture.CheckWrist:=1;S.Duration:=30;S.Elapsed:=0;
  StepPassingPerson(S,3,Dt,12,5,0.12,True);
  Check(S.Gesture.CheckWrist>0.70,'watch hand fell in a single frame');
  Writeln('PASS changing roles, stop and release fps=',Fps);
end;

procedure CheckLostVerge(Fps:Integer);
var S:TSpectatorState;I:Integer;Dt,Last:Single;Action:TSpectatorAction;
  function Amplitude:Single;
  begin Result:=S.Gesture.Wave+S.Gesture.Clap+S.Gesture.Dance end;
begin
  Dt:=1/Fps;
  for Action in [saWave,saLean,saClap,saDance,saJump]do begin
    S:=Default(TSpectatorState);S.Action:=Action;S.Duration:=4;
    S.Elapsed:=1.42-Dt;S.Gesture:=WaitingGesture(11,0);
    StepPassingPerson(S,11,Dt,10,5,0,True);
    Check(Amplitude>0.95,'missed the middle of the greeting');
    if Action=saJump then Check(S.Gesture.Airborne and (S.JumpHeight>0.1),'missed the jump');
    for I:=1 to 2*Fps do begin
      Last:=Amplitude;
      StepPassingPerson(S,11,Dt,10,5,Min(I*Dt*2,1.4),False);
      Check(Abs(Amplitude-Last)<1.65*Dt,'gesture dropped on losing the verge');
      if S.Action=saWalk then
        Check((S.JumpHeight=0) and not S.Gesture.Airborne,'walker suspended in mid-air');
      if (Action<>saJump) or (I*Dt>=0.5) then
        Check(S.Action=saWalk,'waiting for the gesture blocked the route');
    end;
    Check(Amplitude=0,'unfinished greeting after walking away');
  end;
end;

procedure CheckChangingRoles;
var S,CopyState:TSpectatorState;I:Integer;SawGreeting,SawWalk:Boolean;
    Seen,SupportL,SupportR:array[TWaitingPose] of Boolean;P:TWaitingPose;
    Cue:TCharacterCheer;
begin
  FillChar(Seen,SizeOf(Seen),0);
  for I:=0 to 7 do Seen[WaitingGesture(I,0).WaitingPose]:=True;
  for P:=Low(P) to High(P) do Check(Seen[P],'a start group missed a waiting pose');
  FillChar(SupportL,SizeOf(SupportL),0);FillChar(SupportR,SizeOf(SupportR),0);
  for I:=0 to 511 do begin
    Cue:=WaitingGesture(I,0);P:=Cue.WaitingPose;
    if Cue.SupportSide>0.35 then SupportL[P]:=True;
    if Cue.SupportSide< -0.35 then SupportR[P]:=True;
    Check(Cue.SupportSide=WaitingGesture(I,4.0).SupportSide,'stance changed between samples');
  end;
  for P:=Low(P) to High(P) do
    Check(SupportL[P] and SupportR[P],'support tied to the choice of waiting pose');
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
procedure CheckRestingCrowd;
var S,Replay:TSpectatorState;I,K,Tick,Fps,Seats,Squats,SmallSites:Integer;
  P:TRestPosture;Yaw,Prev,Dt:Single;Stayed,WasActive:Boolean;
begin
  Seats:=0;Squats:=0;SmallSites:=0;
  for I:=0 to 4095 do begin
    P:=SpectatorRestPosture(I,True);
    if P=rpSeated then Inc(Seats);
    if P=rpSquatting then Inc(Squats);
    if P<>rpStanding then
      Check(HandItemFor(WaitingGesture(I,0).WaitingPose)=hiNone,'low pose occupied hand');
    if SpectatorRestPosture(I,False)<>rpStanding then Inc(SmallSites);
  end;
  Check((Seats>150) and (Squats>150) and (Seats+Squats<1152),'resting crowd proportion');
  Check((SmallSites>0) and (SmallSites*2<Seats+Squats),'small roadside group distribution');
  for K:=0 to 2 do begin
    case K of 0:Fps:=12;1:Fps:=60;else Fps:=144 end;
    Dt:=1/Fps;
    for I in [2,5,13] do begin
      S:=Default(TSpectatorState);S.Gesture:=WaitingGesture(I,0);Yaw:=0;
      if I=2 then P:=rpSquatting else P:=rpSeated;
      StartSpectatorRest(S,P);Stayed:=I=5;WasActive:=False;
      for Tick:=1 to Round(1.0/Dt) do begin
        StepSpectator(S,I,Dt,7,0,True,True,False,True,True);
        FacePasser(S,I,Dt,1.8,0,False,Yaw);
        Near(S.Gesture.Squat,1,0.0001,'waiter rose before the ride');
        Near(S.Gesture.Seat,Ord(P=rpSeated),0.0001,'seat at rest');
        Near(Yaw,0,0.0001,'feet turned under folded knees');
      end;
      Replay:=S;
      for Tick:=1 to Round(6.6/Dt) do begin
        Prev:=S.PostureProgress;
        StepSpectator(S,I,Dt,6,6,True,True,False,True,True);
        StepSpectator(Replay,I,Dt,6,6,True,True,False,True,True);
        Check((S.Gesture.Squat=Replay.Gesture.Squat) and (S.Gesture.Seat=Replay.Gesture.Seat) and
              (S.Gesture.Wave=Replay.Gesture.Wave) and (S.Action=Replay.Action),'rest replay diverged');
        Check((S.PostureProgress<=Prev) and (S.PostureProgress>=Prev-Dt-0.0001),'abrupt rise');
        Check((S.Gesture.Seat<=S.Gesture.Squat) and (S.Gesture.Squat<=1),'invalid low blend');
        if Stayed then Near(S.Gesture.Seat,1,0.00001,'seated fan should stay seated')
        else if S.Gesture.Squat>0 then Check(S.Action=saIdle,'greeting started before standing');
        Check((S.Speed=0) and (S.Travel=0),'low pose became a runner');
        WasActive:=WasActive or (Max(Max(S.Gesture.Wave,S.Gesture.Clap),S.Gesture.Dance)>0.42);
      end;
      Check(WasActive,'no response to passing rider');
      if not Stayed then begin
        Near(S.PostureProgress,0,0.0001,'rise never completed');
        for Tick:=1 to Round(32.0/Dt) do begin
          StepSpectator(S,I,Dt,54,1,False,False,False,False,False);
          FacePasser(S,I,Dt,-2.14,0,False,Yaw);
          if S.PostureProgress>0 then begin
            Check(S.Turn.Swing<0,'sat with a foot in the air');
            Near(Yaw,0,0.04,'turned away from verified ground');
            Check(S.Turn.Center.LengthSqr<0.000025,'sat outside verified ground');
          end;
        end;
        Near(S.Gesture.Squat,1,0.0001,'rest did not resume');
      end;
    end;
  end;
  S:=Default(TSpectatorState);S.Gesture:=WaitingGesture(5,0);
  StartSpectatorRest(S,rpSeated);
  for Tick:=1 to 720 do begin
    StepSpectator(S,5,1/60,52,0,False,True,False,False,False,nil,True);
    if Tick>150 then Near(S.PostureProgress,0,0.0001,'seated on snow');
  end;
  S.Rising:=False;S.Elapsed:=8;
  for Tick:=1 to 25 do StepSpectator(S,5,1/60,48,0,False,True,False,False,False);
  Check((S.PostureProgress>0.01) and (S.PostureProgress<0.5),'rest did not start');
  for Tick:=1 to 180 do StepSpectator(S,5,1/60,33,0,False,True,False,False,False);
  Near(S.PostureProgress,1,0.0001,'stalled halfway through sitting');
  Writeln('PASS rest distribution, crouch, rise, seated greeting, snow and replay');
end;

procedure CheckConversationPair;
var A,B:TSpectatorState;P:TSpectatorPeer;I:Integer;SawPoint,SawNod,SawBoth:Boolean;
begin
  A:=Default(TSpectatorState);B:=Default(TSpectatorState);
  P:=Default(TSpectatorPeer);P.ShowRider:=True;
  SawPoint:=False;SawNod:=False;SawBoth:=False;
  for I:=0 to 390 do begin
    P.Time:=I/60;P.First:=True;P.Yaw:=1.05;
    StepSpectator(A,3,1/60,28,0,False,True,True,False,False,@P);
    P.First:=False;P.Yaw:=-1.05;
    StepSpectator(B,0,1/60,28,0,False,True,True,False,False,@P);
    Check(Abs(A.Gesture.Conversation-B.Gesture.Conversation)<0.0001,'unpaired attention');
    if A.Gesture.Conversation>0.5 then begin
      Check((A.Gesture.ConversationSide=1) and (B.Gesture.ConversationSide=-1),'gaze followed dominant hand');
      Check((A.Gesture.PeerYaw>0) and (B.Gesture.PeerYaw<0),'lost conversation side');
    end;
    Check(B.Gesture.Point=0,'listener points too');
    SawBoth:=SawBoth or ((A.Gesture.Speaker>0.85) and (B.Gesture.Speaker=0));
    SawPoint:=SawPoint or ((A.Gesture.Point>0.8) and (B.Gesture.FollowPoint>0.8));
    SawNod:=SawNod or (B.Gesture.Nod>0.8);
  end;
  Check(SawPoint and SawNod and SawBoth,'dialogue timing collapsed');
  Check((A.Gesture.Conversation=0) and (B.Gesture.FollowPoint=0),'retained dialogue');
  Writeln('PASS pointing, attention and listener nod');
end;


procedure CheckPoseBudget;
const Rates:array[0..4] of Integer=(24,30,60,90,144);
var Picks:TSpectatorPosePicks;I,J,K,Fps,Tick,Cursor:Integer;
  Hits:array[0..SpectatorCapacity-1] of Integer;
  Debt,Interval,Remainder:array[0..SpectatorCapacity-1] of Single;
begin
  Picks.Count:=0;
  OfferSpectatorPose(Picks,2,4,1/60,0.010,0);
  Check(Picks.Count=0,'spent a request early');
  for K:=0 to 4 do OfferSpectatorPose(Picks,K,4,0,0,0);
  Check((Picks.Count=3) and (Picks.Items[2].Slot=2),'paused tie order');
  for Fps in Rates do begin
    FillChar(Hits,SizeOf(Hits),0);FillChar(Debt,SizeOf(Debt),0);
    FillChar(Remainder,SizeOf(Remainder),0);Cursor:=0;
    for I:=0 to High(Interval) do begin
      if I<2 then Interval[I]:=1/60 else if I<7 then Interval[I]:=1/20 else Interval[I]:=1/8;
    end;
    for Tick:=1 to 5*Fps do begin
      Picks.Count:=0;
      for J:=0 to High(Debt) do begin
        I:=(Cursor+J) mod SpectatorCapacity;Debt[I]:=Min(MaxSpectatorPoseDebt,Debt[I]+1/Fps);
        OfferSpectatorPose(Picks,I,2+I,Interval[I],Debt[I],Remainder[I]);
      end;
      Check(Picks.Count<=3,'spectator pose budget exceeded');
      for J:=0 to Picks.Count-1 do begin
        K:=Picks.Items[J].Slot;
        Check(Debt[K]>0,'duplicate pose');
        Remainder[K]:=EnsureRange(Debt[K]+Remainder[K]-Interval[K],0,Interval[K]*0.75);
        Inc(Hits[K]);Debt[K]:=0;Cursor:=(K+1) mod SpectatorCapacity;
      end;
    end;
    for I:=0 to High(Hits) do Check(Hits[I]>0,'starved spectator');
    Check(Hits[0]>Hits[High(Hits)]*2,'near motion lost priority');
    Writeln('PASS pose budget fps=',Fps,' active=',Hits[0],' quiet=',Hits[High(Hits)]);
  end;
end;

procedure CheckPoseIntervals;
var C:TCharacterCheer;Quiet,Phone,Moving:Single;
begin
  C:=WaitingGesture(5,1.5);C.Squat:=1;C.Seat:=1;
  Quiet:=SpectatorPoseInterval(C,6,0);
  C.WaitingPose:=wpPhone;Phone:=SpectatorPoseInterval(C,6,0);
  C.WaitingPose:=wpFold;C.Seat:=0.8;Moving:=SpectatorPoseInterval(C,6,0);
  Check((Quiet>Phone)and(Phone>Moving)and(Moving<=1/30),'rise lost priority');
  Check(SpectatorPoseInterval(C,22,0)<SpectatorPoseInterval(C,39,0),'distance cadence');
  C.Seat:=1;C.Clap:=1;
  Check(SpectatorPoseInterval(C,6,0)=Moving,'seated applause is moving');
  C.Clap:=0;C.GroundHand:=0.2;
  Check(SpectatorPoseInterval(C,6,0)=Moving,'planting a hand is moving');
  C.GroundHand:=0;C.StepLift[1]:=0.012;
  Check(SpectatorPoseInterval(C,6,0)=Moving,'turn step is moving');
  C.StepLift[1]:=0;C.Rest:=0.75;
  Check(SpectatorPoseInterval(C,6,0)=Moving,'hand release lost priority after stopping');
  Check((Moving<0.017) and (Phone<0.034) and (Quiet<0.051),'near motion cadence');
  CheckPoseBudget;
  Writeln('PASS spectator idle, prop, turn, clap and rise cadence');
end;

type TCrossingProbe=class
  function Probe(X,Z,ReferenceY:Single;AllowFootway:Boolean;out Y:Single;out Available:Boolean):Boolean;
end;
function TCrossingProbe.Probe(X,Z,ReferenceY:Single;AllowFootway:Boolean;out Y:Single;out Available:Boolean):Boolean;
begin
  Available:=True;Y:=ReferenceY;
  Result:=AllowFootway and not ((Z>0) and (Abs(X-2)<0.39) and (ReferenceY<1));
end;
procedure CheckVerge;
var P:TCrossingProbe;
begin
  P:=TCrossingProbe.Create;
  try
    Check(not SpectatorCorridorClear(Vector3(0,0,-1),Vector3(0.7,0,-1),@P.Probe),'collapsed inner verge allowed');
    Check(not SpectatorCorridorClear(Vector3(0,0,0),Vector3(0,0,0),nil),'zero-length run without a surface probe');
    Check(not SpectatorCorridorClear(Vector3(0,0,1),Vector3(4,0,1),@P.Probe),'run across a side road between safe endpoints');
    Check(SpectatorCorridorClear(Vector3(0,0,-1),Vector3(4,0,-1),@P.Probe),'clear footway blocked');
    Check(SpectatorCorridorClear(Vector3(0,6,1),Vector3(4,6,1),@P.Probe),'road below bridge blocked its sidewalk');
  finally P.Free end;
end;
begin
 CheckWalledVerge;CheckVerge;CheckRestingCrowd;CheckConversationPair;CheckPoseIntervals;
 CheckLostVerge(10);CheckLostVerge(30);CheckLostVerge(60);CheckLostVerge(144);
 CheckHandRelease(10);CheckHandRelease(30);CheckHandRelease(60);CheckHandRelease(144);
 CheckPasserSelection;CheckShoulderSpacing;CheckTurning;CheckStanceDecisions;CheckChangingRoles;CheckRoadsideMixture;CheckLayout;CheckJumpMotion;CheckGestures;CheckRunLifecycle(10);CheckRunLifecycle(30);CheckRunLifecycle(144);
 CheckStartAndConversation(10);CheckStartAndConversation(30);CheckStartAndConversation(144);
 Writeln('PASS SpectatorBehaviorTests ',Checks,' synthetic layout/state checks');
end.

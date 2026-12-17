program WheelProfileTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dWheelProfile;
type
  TFixture=class
    Step,Width,Slope,Left:Single;
    Serial:QWord;
    Calls,Rays:Integer;
    Absent,Overpass,MissingCentre,TwoLevels,Dense:Boolean;
    function Revision:QWord;
    function Sweep(var Patch:TWheelPatch):Boolean;
    function Ray(X,Z,Hint:Single;out Y:Single):Boolean;
    function Source:TWheelSurface;
  end;
var Checks:Integer;
const R=0.335;Half=0.515;

procedure Check(OK:Boolean;const Reason:string);
begin Inc(Checks);if not OK then raise Exception.Create(Reason)end;
procedure Near(A,B,Tolerance:Single;const Reason:string);
begin
  if Abs(A-B)>Tolerance then
    raise Exception.CreateFmt('%s, got %.7f expected %.7f',[Reason,A,B]);
  Inc(Checks);
end;

function TFixture.Revision:QWord;
begin Result:=Serial end;

function TFixture.Source:TWheelSurface;
begin
  Result:=Default(TWheelSurface);
  Result.Collect:=@Sweep;Result.Epoch:=@Revision;
end;

function TFixture.Sweep(var Patch:TWheelPatch):Boolean;
var I:Integer;
  procedure Rect(X0,X1,Z0,Z1,Base:Single);
  var A,B,C,D:TVector3;
  begin
    A:=Vector3(X0,Base+Slope*Z0,Z0);B:=Vector3(X1,A.Y,Z0);
    C:=Vector3(X1,Base+Slope*Z1,Z1);D:=Vector3(X0,C.Y,Z1);
    Patch.AddFace(A,B,C,Patch.Origin);Patch.AddFace(C,A,D,Patch.Origin);
  end;
begin
  Inc(Calls);
  if Absent then Exit(False);
  Rect(-30,30,-100,100,0);
  if Step>0 then Rect(Left,2,0,Width,Step);
  if Overpass then Rect(-3,3,-90,90,4);
  if Dense then begin
    { Every direction intersects the small central square. The raised
      surface comes last, so blindly dropping faces loses the contact. }
    for I:=1 to 325 do Rect(-0.15,0.15,-0.15,0.15,-I*0.001);
    Rect(-0.08,0.08,-0.08,0.08,0.075);
  end;
  Result:=True;
end;
function TFixture.Ray(X,Z,Hint:Single;out Y:Single):Boolean;
begin
  Inc(Rays);Y:=Slope*Z;
  if TwoLevels and (Hint>0.55)then Y:=0.90;
  if (Z>=0)and(Z<=Width)and(X>=Left)then Y:=Y+Step;
  Result:=not Absent and not (MissingCentre and (Abs(Z)<0.00005));
end;

function Hub(Z,Radius,W,H:Single):Single;
var D:Single;
begin
  D:=Max(0.0,Max(-Z,Z-W));
  Result:=Max(Radius,H+Sqrt(Max(0.0,Sqr(Radius)-D*D)));
end;

procedure RollingWheel(G:TFixture;RayMode:Boolean);
var F,B:TWheelTrack;Run:TWheelRun;T:TWheelTouch;S:TWheelSurface;
    D,P:TVector3;I:Integer;Z,Tol:Single;
begin
  F:=Default(TWheelTrack);B:=Default(TWheelTrack);S:=G.Source;
  G.Slope:=0;G.Left:=-1;G.Step:=0.135;G.Width:=0.16;G.Overpass:=True;
  D:=Vector3(0,0,1);Tol:=0.00006;
  if RayMode then begin S.Collect:=nil;S.Ray:=@G.Ray;Tol:=0.004 end;
  for I:=-110 to 300 do begin
    Z:=I*0.01;P:=Vector3(0,0,Z);
    Check(F.Scan(S,P,D,R,nil,Run),'front scan');
    Check(Run.Support(0,T),'front support');
    Near(T.AxleY,Hub(Z,R,G.Width,G.Step),Tol,'wheel arc on thin step');
    if I=-14 then begin
      Near(T.Point.Z,0,Tol,'front approaches corner');
      Check(T.AxleY>R+0.07,'rise before centre');
    end;
    if I=31 then begin
      Near(T.Point.Z,G.Width,Tol,'trailing arc holds corner');
      Check(T.AxleY>R+0.07,'step after centre');
    end;
    P.Z:=Z-1.08;
    Check(B.Scan(S,P,D,0.28,@F,Run),'rear scan');
    Check(Run.Support(0,T),'rear support');
    Near(T.AxleY,Hub(P.Z,0.28,G.Width,G.Step),Tol,'rear uses local radius');
  end;
  Check(B.Stats.FrontHits>294,'insufficient straight track reuse');
  Check(B.Stats.Sweeps<=3,'rear recast the front track');
  if RayMode then Check((G.Rays>0)and(G.Rays<650),'ray budget')else
    Check(F.Stats.Sweeps<=4,'too many track walks');
  WriteLn('arc ray=',RayMode,' front=',F.Stats.Sweeps,' rear=',B.Stats.Sweeps,
    ' rear_from_front=',B.Stats.FrontHits,' rays=',G.Rays);
end;

procedure RollingBike(G:TFixture);
var F,B:TWheelTrack;Front,Rear:TWheelRun;FT,RT:TWheelTouch;S:TWheelSurface;
    D,P:TVector3;I,J:Integer;Base,Pitch,C,A,H,Z,RealF,RealB,Worst:Single;
begin
  F:=Default(TWheelTrack);B:=Default(TWheelTrack);S:=G.Source;
  G.Left:=-1;G.Overpass:=True;G.Absent:=False;D:=Vector3(0,0,1);Worst:=0;
  for J:=0 to 4 do begin
    Inc(G.Serial);G.Slope:=0;G.Width:=0.16;G.Step:=0.13;
    case J of
      0:begin G.Step:=0;G.Slope:=0.235 end;
      1:begin G.Step:=0;G.Slope:=-0.31 end;
      2:G.Width:=0.017;
      3:G.Width:=3.7;
      4:G.Step:=0.19;
    end;
    for I:=-280 to 980 do begin
      Z:=I*0.005;P:=Vector3(0,Z*G.Slope,Z+Half);
      Check(F.Scan(S,P,D,R,nil,Front),'bike front');
      P.Z:=Z-Half;
      Check(B.Scan(S,P,D,R,@F,Rear),'bike rear');
      Check(BicycleSupport(Front,Rear,Half,Base,Pitch,FT,RT),'bike contact');
      if G.Step=0 then begin
        Near(Base,Z*G.Slope,0.00004,'incline origin');
        Near(Pitch,ArcTan(G.Slope),0.00004,'incline pitch');
      end else begin
        SinCos(Pitch,A,C);H:=Base+R*C;
        RealF:=H+Half*A-Hub(Z+Half*C-R*A,R,G.Width,G.Step);
        RealB:=H-Half*A-Hub(Z-Half*C-R*A,R,G.Width,G.Step);
        Worst:=Max(Worst,Max(Abs(RealF),Abs(RealB)));
        Near(RealF,0,0.00028,'front tangent');
        Near(RealB,0,0.00028,'rear tangent');
        Near(Sqrt(Sqr(FT.Point.Z-(Z+Half*C-R*A))+Sqr(FT.Point.Y-FT.AxleY)),
          R,0.00005,'front radius');
        Near(Sqrt(Sqr(RT.Point.Z-(Z-Half*C-R*A))+Sqr(RT.Point.Y-RT.AxleY)),
          R,0.00005,'rear radius');
      end;
    end;
  end;
  WriteLn('bike max tangent error mm=',1000*Worst:0:4);
end;

procedure Boundaries(G:TFixture);
var F,B:TWheelTrack;U:TWheelRun;S:TWheelSurface;T:TWheelTouch;
    P,D:TVector3;N:QWord;
begin
  F:=Default(TWheelTrack);B:=Default(TWheelTrack);S:=G.Source;
  G.Slope:=0;G.Left:=0;G.Width:=0.13;G.Step:=0.12;G.Overpass:=True;
  D:=Vector3(0,0,1);P:=Vector3(-0.02,0,0);
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'beside curb');
  Near(T.AxleY,R,0.00002,'lateral miss');
  P.X:=0.012;
  Check(B.Scan(S,P,D,R,@F,U)and U.Support(0,T),'offset rear');
  Check((B.Stats.FrontHits=1)and(B.Stats.Sweeps=0)and(B.Stats.Sections=1),
    '3.2 cm offset should cut the cached mesh again without querying the map');
  Near(T.AxleY,R+G.Step,0.00002,'other side of curb');
  P.X:=-0.02;
  Check(B.Scan(S,P,Vector3(0.52,0,0.854),R,@F,U)and U.Support(0,T),'turn');
  Check(B.Stats.FrontHits=1,'turn reused straight data');
  Check(T.AxleY>R+0.08,'front arc misses lateral approach');
  P.Y:=4;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'upper deck');
  Near(T.AxleY,4+R,0.00002,'upper deck height');
  P.Y:=0;P.X:=0.01;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'lower deck');
  Near(T.AxleY,R+G.Step,0.00002,'lower deck height');
  N:=F.Stats.Sweeps;
  Inc(G.Serial);G.Step:=0;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'new map generation');
  Check(F.Stats.Sweeps=N+1,'old terrain not discarded');
  Near(T.AxleY,R,0.00002,'stale step after map change');
  Inc(G.Serial);G.Absent:=True;
  Check(not F.Scan(S,P,D,R,nil,U),'absent tile invented contact');
  Check(not B.Scan(S,P,D,R,@F,U),'absent tile stale rear');
  G.Absent:=False;
  Check(F.Scan(S,P,D,R,nil,U),'failed to retry');
  P.Z:=52;N:=F.Stats.Sweeps;
  Check(F.Scan(S,P,D,R,nil,U)and(F.Stats.Sweeps=N+1),'teleport');
  N:=F.Stats.Sweeps;
  Check(F.Scan(S,P,Vector3(0,0,-1),R,nil,U)and(F.Stats.Sweeps=N+1),'reverse');
  F.Clear;
  Check(F.Scan(S,P,D,R,nil,U)and(F.Stats.Sweeps=N+2),'explicit invalidation');
end;

procedure DenseTurns(G:TFixture);
var F:TWheelTrack;Run:TWheelRun;T:TWheelTouch;S:TWheelSurface;
    D,P:TVector3;I:Integer;Before:QWord;
begin
  F:=Default(TWheelTrack);S:=G.Source;
  G.Slope:=0;G.Left:=-1;G.Step:=0;G.Width:=0.16;G.Overpass:=False;G.Dense:=True;
  P:=TVector3.Zero;
  for I:=0 to 47 do begin
    D:=Vector3(Sin(I*0.57),0,Cos(I*0.57));
    Check(F.Scan(S,P,D,R,nil,Run) and Run.Support(0,T),'dense turn loses its support');
    Near(T.AxleY,R+0.075,0.0001,'live dense patch was truncated');
    Check(F.CachedStrips=1,'large patches pile up when turning in place');
    Before:=F.Stats.Sweeps;
    Check(F.Scan(S,P,D,R,nil,Run) and (F.Stats.Sweeps=Before),'unmoved dense patch was queried again');
  end;
  G.Dense:=False;
  P.Z:=0.70;D:=Vector3(0,0,1);
  Check(F.Scan(S,P,D,R,nil,Run) and Run.Support(0,T),'dense to ordinary contact');
  Near(T.AxleY,R,0.0001,'old lip persisted on ordinary ground');
  Check((Length(Run.Mesh^.Faces)<=WheelHistoryCapacity) and (Length(Run.Profile^.Spans)<=WheelHistoryCapacity),
    'oversized buffers retained on ordinary ground');
  Check(F.CachedStrips=1,'oversized history retained after leaving the patch');
  P.Z:=2.5;
  Check(F.Scan(S,P,D,R,nil,Run) and (F.CachedStrips=2),'ordinary history stopped working');
  S:=Default(TWheelSurface);
  Check(not F.Scan(S,P,D,R,nil,Run),'inactive surface returned a run');
  Check((F.CachedStrips=0) and (F.CachedPoints=0),'inactive provider retained wheel history');
  F.Clear;
end;

procedure PointRadiusAndLimits(G:TFixture);
var F,B:TWheelTrack;U:TWheelRun;S:TWheelSurface;T:TWheelTouch;
    P,D:TVector3;N:QWord;Cache:TWheelRayCache;H,L:Single;I:Integer;
begin
  F:=Default(TWheelTrack);B:=Default(TWheelTrack);
  D:=Vector3(0,0,1);P:=Vector3(0,0,0);
  Cache:=Default(TWheelRayCache);
  Cache.RecordHit(Vector3(0.03,0.10,-0.04),0);
  Cache.RecordHit(Vector3(0.03,0.12,0.04),0);
  Check(Cache.Lookup(P,D,H,L),'5 cm radial boundary');
  Near(H,0.11,0.00001,'interpolate on diagonal slope');
  Near(L,0.03,0.00001,'lateral distance of a cached track');
  Check(not Cache.Lookup(Vector3(-0.001,0,0),D,H,L),'disc, not box');
  Check(not Cache.Lookup(Vector3(0,4,0),D,H,L),'overpass in same XZ disc');
  Cache.Clear;
  Cache.RecordHit(Vector3(0,0,-0.02),0);
  Cache.RecordHit(Vector3(0,0.15,0.02),0);
  Check(not Cache.Lookup(P,D,H,L),'blend across curb');
  for I:=1 to WheelMaxRayPoints*10 do Cache.RecordHit(Vector3(I,I,0),I);
  Check(Cache.Count=WheelMaxRayPoints,'point cache overflow');
  Check(not Cache.Lookup(Vector3(1,1,0),D,H,L),'old point retained');
  Cache.Trim(Vector3(WheelMaxRayPoints*10-4,0,0));
  Check(Cache.Count=13,'trim ring over wrap');
  for I:=0 to 12 do begin
    P:=Vector3(WheelMaxRayPoints*10-I,WheelMaxRayPoints*10-I,0);
    Check(Cache.Lookup(P,D,H,L)and(H=P.Y),'trim kept wrong point');
  end;
  for I:=1 to 5 do Cache.RecordHit(Vector3(I,I,0),I);
  Cache.Trim(Vector3(0,0,0));
  P:=Vector3(1,1,0);Check((Cache.Count=5)and Cache.Lookup(P,D,H,L),'append after trim');
  Cache.Clear;Check(Cache.Count=0,'ring clear');
  P:=Vector3(0,0,0);
  S:=G.Source;G.Step:=0;G.Left:=-1;G.Slope:=0;G.Absent:=False;G.Overpass:=False;
  Check(F.Scan(S,P,D,R,nil,U),'mesh seed');
  P.X:=0.05;
  Check(B.Scan(S,P,D,R,@F,U)and(B.Stats.FrontHits=1),'5 cm mesh offset');
  P.X:=0.0501;
  Check(B.Scan(S,P,D,R,@F,U)and(B.Stats.FrontHits=1),'5.01 cm mesh offset');
  for I:=1 to 180 do begin
    P.Z:=I*0.52-0.1;
    Check(F.Scan(S,P,D,R,nil,U),'long ride');
    Check(F.CachedStrips<=WheelHistorySize,'mesh strip overflow');
  end;
  Check((F.CachedStrips<WheelHistorySize)and(F.CachedStrips>0),'distant strips not dropped');
  F.Clear;
  Check(F.CachedStrips=0,'strip clear');
  S.Collect:=nil;S.Ray:=@G.Ray;G.Step:=0.15;G.Left:=0;G.Width:=0.8;
  P:=Vector3(-0.018,0,0.15);
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'beside ray curb');
  Near(T.AxleY,R,0.0001,'low side of ray curb');
  P.X:=0.015;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'across ray curb');
  Near(T.AxleY,R+G.Step,0.0001,'upper side of ray curb');
  P.X:=-0.011;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'ray return across curb');
  Near(T.AxleY,R,0.0001,'high samples leaked back to low side');
  Inc(G.Serial);G.Left:=-1;
  N:=F.Stats.PointHits;
  for I:=0 to 180 do begin
    P:=Vector3(0,0,I*0.51-2);
    Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'long ray ride');
    Near(T.AxleY,Hub(P.Z,R,G.Width,G.Step),0.004,'radial lookup step');
    Check(F.CachedPoints<=WheelMaxRayPoints,'long ride ray cache grew');
  end;
  Check(F.Stats.PointHits>N+100,'no partial ray overlap reuse');
  Check(F.CachedPoints=WheelMaxRayPoints,'unexpected high-water mark');
  P.Z:=0;G.Absent:=True;Inc(G.Serial);
  Check(not F.Scan(S,P,D,R,nil,U)and(F.CachedPoints=0),'stale ray after reset');
  G.Absent:=False;
  Inc(G.Serial);G.Left:=0;G.Width:=0.12;
  P:=Vector3(0.012,0,-0.10);
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'beside a short lip');
  Near(T.AxleY,Hub(P.Z,R,G.Width,G.Step),0.002,'front arc of a short lip');
  P.X:=-0.012;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'pass beside lip');
  Near(T.AxleY,R,0.0002,'adjacent cached lip raised a passing tyre');
  Inc(G.Serial);
  G.Left:=-1;G.MissingCentre:=True;
  P:=Vector3(0,0,0);
  Check(not F.Scan(S,P,D,R,nil,U),'partial ray route without centre');
  Check(F.CachedPoints=0,'partial result still reusable');
  Inc(G.Serial);G.Step:=0;G.MissingCentre:=False;
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'retry partial ray route');
  Near(T.AxleY,R,0.0001,'unconfirmed points persisted after provider changed');
  { A complete ray section carries the same height hint as the rays
    within it. No hit from the other floor may be returned by a shortcut. }
  Inc(G.Serial);G.TwoLevels:=True;G.Step:=0;G.Slope:=0;
  F.Clear;B.Clear;
  P:=Vector3(0,0,0);
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'lower floor by ray');
  Near(T.AxleY,R,0.0001,'wrong first ray floor');
  P.Y:=0.90;
  Check(B.Scan(S,P,D,R,@F,U)and U.Support(0,T),'other floor trailing tyre');
  Near(T.AxleY,R+0.90,0.0001,'leader ray profile was on another floor');
  Check(F.Scan(S,P,D,R,nil,U)and U.Support(0,T),'other floor same tyre');
  Near(T.AxleY,R+0.90,0.0001,'own ray profile was on another floor');
  P.Y:=0;
  Check(B.Scan(S,P,D,R,@F,U)and U.Support(0,T),'back down to first floor');
  Near(T.AxleY,R,0.0001,'upper ray section survived on lower floor');
  G.TwoLevels:=False;
  WriteLn('point radius cm=',WheelPointRadius*100:0:1,' hits=',F.Stats.PointHits,
    ' max rays=',WheelMaxRayPoints,' strips=',WheelHistorySize);
end;

{ Optional long run over an 18 cm wide, 15 cm high step. Both directions
  use the same track object and height source throughout. Sample on complete
  return trips so that geometry, direction and distance are comparable.
  The heap count covers the standalone FPC test, not the whole game. }
procedure DistanceTest(Fix:TFixture;RayMode:Boolean);
const HalfPath=1024;Laps=512;StepSize=0.125;
var S:TWheelSurface;A,B:TWheelTrack;Run:TWheelRun;Touch:TWheelTouch;
    W,Q,D:TVector3;I,J,K,N,HighP,HighS:Integer;
    SampleHeap,FirstHeap,LowHeap,HighHeap,LastHeap:QWord;
    T0:QWord;Lateral,Limit,Err,Biggest:Single;
  procedure TestWheel(var Track:TWheelTrack;const P:TVector3;Lead:PWheelTrack);
  begin
    Check(Track.Scan(S,P,D,R,Lead,Run) and Run.Support(0,Touch),'loss of ground on return');
    Err:=Abs(Touch.AxleY-Hub(P.Z,R,Fix.Width,Fix.Step));
    Biggest:=Max(Biggest,Err);
    Check(Err<Limit,'contact error during repeated passes');
    HighP:=Max(HighP,Track.CachedPoints);
    HighS:=Max(HighS,Track.CachedStrips);
    Inc(N);
  end;
begin
  S:=Fix.Source;A:=Default(TWheelTrack);B:=Default(TWheelTrack);
  Fix.Width:=0.18;Fix.Step:=0.15;Fix.Left:=-1;
  if RayMode then begin S.Collect:=nil;S.Ray:=@Fix.Ray;Limit:=0.004 end
  else Limit:=0.00015;
  FirstHeap:=0;LastHeap:=0;LowHeap:=High(QWord);HighHeap:=0;
  HighP:=0;HighS:=0;Biggest:=0;N:=0;T0:=GetTickCount64;
  for I:=1 to Laps do begin
    for J:=0 to 1 do begin
      D:=Vector3(0,0,1-J*2);
      Lateral:=0.023*(2*J-1);
      for K:=0 to HalfPath-1 do begin
        W:=Vector3(Lateral,0,D.Z*(K*StepSize-64));
        Q:=W+D*Half;
        TestWheel(A,Q,nil);
        Q:=W-D*Half;
        TestWheel(B,Q,@A);
      end;
    end;
    if I>=16 then begin
       SampleHeap:=GetFPCHeapStatus.CurrHeapUsed;
       if I=16 then FirstHeap:=SampleHeap;
       if SampleHeap<LowHeap then LowHeap:=SampleHeap;
       if SampleHeap>HighHeap then HighHeap:=SampleHeap;
       LastHeap:=SampleHeap;
    end;
  end;
  WriteLn('SOAK ray=',RayMode,' length_m=',Laps*256,' contacts=',N,
     ' max_error_mm=',Biggest*1000:0:5,' points=',HighP,' strips=',HighS,
     ' heap bytes first/last/min/max=',FirstHeap,'/',LastHeap,'/',LowHeap,'/',HighHeap,
     ' borrowed=',B.Stats.FrontHits,' pointHits=',A.Stats.PointHits+B.Stats.PointHits,
     ' rays=',A.Stats.Raycasts+B.Stats.Raycasts,' ms=',GetTickCount64-T0);
  Check(HighS<=WheelHistorySize,'strip cap');
  Check(HighP<=WheelMaxRayPoints,'point cap');
  Check(HighHeap-LowHeap<4096,'steady state heap growth');
  Check(B.Stats.FrontHits>Laps*HalfPath div 2,'low leader reuse');
  A.Clear;B.Clear;
  Check((A.CachedPoints=0)and(A.CachedStrips=0)and(B.CachedPoints=0)and(B.CachedStrips=0),'not empty');
end;

var G:TFixture;
begin
  if ParamStr(1)='--endurance' then begin
    G:=TFixture.Create;
    try
      DistanceTest(G,False);
      DistanceTest(G,True);
      WriteLn('PASS endurance checks=',Checks);
    finally G.Free end;
    Exit;
  end;
  G:=TFixture.Create;
  try
    RollingWheel(G,False);RollingWheel(G,True);
    RollingBike(G);Boundaries(G);PointRadiusAndLimits(G);DenseTurns(G);
    WriteLn('PASS tyre envelope and cache checks=',Checks);
  finally G.Free end;
end.

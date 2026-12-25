program RiderCyclingExpressionTests;
{$mode objfpc}{$H+}
{ No CGE required. Check the same continuous controls that are sampled by
  a close cyclist during a ride, re-binding an actor, and seeking a replay. }
uses SysUtils, Math, RiderCyclingExpression;

procedure Check(Condition:Boolean; const Issue:String);
begin
  if not Condition then raise Exception.Create(Issue);
end;

function Difference(const A,B: TCyclingExpression): Single;
begin
  Result:=Max(Max(Abs(A.Jaw-B.Jaw),Abs(A.Smile-B.Smile)),
              Max(Abs(A.Strain-B.Strain),Abs(A.RelaxLips-B.RelaxLips)));
end;

procedure CheckRide(Seed: Cardinal; Hz: Integer);
var I,N,Wide,Closed:Integer;
    A,B,C:TCyclingExpression;
    T:Double;
    Peak,Valley:Single;
begin
  N:=180*Hz;
  Wide:=0; Closed:=0; Peak:=0; Valley:=1;
  A:=SampleCyclingExpression(Seed,0,0.22,0.04);
  for I:=1 to N do begin
    T:=I/Hz;
    B:=SampleCyclingExpression(Seed,T,0.22,0.04);
    Check((B.Jaw>=0) and (B.Jaw<0.20) and (B.Smile>0.13) and (B.Smile<0.89) and
      (B.Strain>=0) and (B.Strain<0.25) and (B.RelaxLips>=0) and
      (B.RelaxLips<=1),'Cruise range');
    Check(Difference(A,B)*Hz<1.7,'Discontinuous expression or clip boundary');
    if B.Jaw<0.012 then Inc(Closed);
    if B.Smile>0.6 then Inc(Wide);
    Peak:=Max(Peak,B.Smile); Valley:=Min(Valley,B.Smile);
    if I mod 53=0 then begin
      C:=SampleCyclingExpression(Seed xor $AA5F3CD1,T+0.3,0.44,1);
      Check((C.Jaw>=0.39) and (C.Strain>0.40) and (C.Smile<0.3) and
            (C.RelaxLips=1),'Sprint must follow breathing, no broad grin');
      { Evaluator swaps and seeks must not advance any random state. }
      C:=SampleCyclingExpression(Seed,T,0.22,0.04);
      Check((Difference(B,C)=0) and (B.EyeTime=C.EyeTime),'Replay disagrees');
    end;
    A:=B;
  end;
  Check((Wide/N>=0.008) and (Wide/N<0.087),'Broad smile frequency');
  Check(Closed/N>0.63,'Too much open-mouth riding');
  Check((Peak>0.61) and (Valley<0.275),'Lack of variety');
end;

var I,J:Integer;
    First,Peer:TCyclingExpression;
begin
  First:=SampleCyclingExpression(0,0,0,0);
  Check((First.Jaw=0) and (First.Smile>0.31) and (First.Smile<0.46)
    and (First.Strain=0) and (First.RelaxLips=1),'Relaxed start');
  for I:=0 to 31 do begin
    Peer:=SampleCyclingExpression(I+1,0,0,0);
    Check(Peer.EyeTime<>First.EyeTime,'Synchronized eyes');
    for J:=0 to I do
      Check(Peer.EyeTime<>SampleCyclingExpression(J,0,0,0).EyeTime,
        'Repeated blink clock');
    CheckRide(I,15);
    CheckRide(I,60);
    CheckRide(I,144);
  end;
  { No intermediate power should undo the resting mouth profile. }
  for I:=0 to 200 do begin
    Peer:=SampleCyclingExpression(0,0.4,0.45,I/200);
    Check(Peer.RelaxLips=1,'Lip projection returned as power increased');
  end;
  CheckRide(High(Cardinal),30);
  Writeln('PASS 33 riders, 180 s, 15/30/60/144 Hz, transitions, effort, replay and distinct eye motion');
end.

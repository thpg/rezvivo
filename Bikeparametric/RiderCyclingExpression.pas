unit RiderCyclingExpression;
{$mode objfpc}{$H+}
{ Absolute face time, rider identity and the bike's existing smoothed
  breathing / power are the only inputs. Sampling again, skipping a frame
  or rewinding must not advance a random generator or an envelope. }
interface

type
  TCyclingExpression = record
    Jaw, Smile, Strain, RelaxLips: Single;
    EyeTime: Double;
  end;

function SampleCyclingExpression(Seed: Cardinal; Time: Double;
  BreathingJaw, Exertion: Single): TCyclingExpression;

implementation

uses Math;

function Ease(A, B, X: Single): Single; inline;
begin
  Result:=EnsureRange((X-A)/(B-A),0.0,1.0);
  Result:=Result*Result*(3-2*Result);
end;

function Spread(Value: Cardinal): Cardinal; inline;
begin
  Value:=Cardinal((QWord(Value xor (Value shr 16))*$7FEB352D) and $FFFFFFFF);
  Result:=Value xor (Value shr 15);
end;

type
  TLook = record
    Smile, Focus, Exhale: Single;
  end;

function LookAt(Key, Seed: Cardinal): TLook;
const
  Looks: array[0..4] of TLook = (
    (Smile:0.385; Focus:0.00; Exhale:0.0),  { at ease }
    (Smile:0.188; Focus:0.205; Exhale:0.0),  { watching the road }
    (Smile:0.535; Focus:0.00; Exhale:0.0),  { a brighter, closed smile }
    (Smile:0.315; Focus:0.04; Exhale:1.0),  { a breath through parted lips }
    (Smile:0.440; Focus:0.00; Exhale:0.0));
begin
  { Rotate each group of five, so even long rides vary without losing
    the alternation of attention, a smile, and relaxed breathing. }
  Result:=Looks[((Key mod 5)+Spread((Key div 5) xor Seed) mod 5) mod 5];
end;

function SampleCyclingExpression(Seed: Cardinal; Time: Double;
  BreathingJaw, Exertion: Single): TCyclingExpression;
var
  A,B:TLook;
  Phase:Double;
  H,Key:Cardinal;
  Blend,Smile,Focus,Exhale,Sprint,Wide,Event,Variation:Single;
begin
  H:=Spread(Seed);
  Result.EyeTime:=Time*(1.0+0.067*(H and $ff)/255.0)+((H shr 8) and $ffff)*(48.0/65536);
  Phase:=Max(0.0,Result.EyeTime)/5.25;
  Key:=Trunc(Phase);
  A:=LookAt(Key,H); B:=LookAt(Key+1,H);
  Blend:=Ease(0.49,1.0,Frac(Phase));
  Smile:=A.Smile+Blend*(B.Smile-A.Smile);
  Focus:=A.Focus+Blend*(B.Focus-A.Focus);
  Exhale:=A.Exhale+Blend*(B.Exhale-A.Exhale);
  Sprint:=Ease(0.49,0.98,Exertion);
  { A brief return to the original broad smile. Its position wanders
    inside each 52.5 s interval, well away from both interval seams. }
  Event:=3.7+(Spread((Key div 10) xor H xor $A1433B79) and $ffff)*(2.6/65536);
  Wide:=(1-Ease(0.087,0.40,Abs(10*Frac(Phase*0.1)-Event)))*(1-Ease(0.38,0.75,Exertion));
  Variation:=0.083*Sin(0.82*Result.EyeTime+0.6)+0.041*Sin(1.43*Result.EyeTime-0.8);
  Smile:=Smile+0.27*Variation;
  Result.Smile:=Smile*(1-0.19*Exertion-0.33*Sprint);
  Result.Smile:=Result.Smile+Wide*(0.727+Variation-Result.Smile);
  Result.Strain:=Exertion*(0.20+0.23*Exertion)+Focus*(1-Sprint)*(1-Wide);
  { Most cruise breaths are nasal. A stronger exhale briefly parts the
    lips. Above threshold the existing breathing waveform takes over. }
  Result.Jaw:=BreathingJaw*(0.017*Exertion+0.893*Sprint+0.34*Exhale*(1-Sprint));
  Result.Jaw:=Result.Jaw+Wide*(0.009+BreathingJaw*(0.58+0.33*Exertion)-Result.Jaw);
  { Increased effort opens the jaw, it does not push the lips forward.
    Keep the old projection only for the occasional broad smile. }
  Result.RelaxLips:=1-Wide;
end;

end.

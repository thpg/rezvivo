{ Sampled in the pose worker. Time runs from the beginning of a greeting,
  independently of the continuous breathing / lookout phase. The holds
  separate short bursts of activity and keep late arrivals out of sync. }
type
  TCheerMotion=record
    Arc,Wrist,Lift,Reach,Beat,Counter,ClapContact,ClapSpread,ClapHeight,
    Breath,Shift,Nod,Energy,Accent:Single;
    Support,Follow:Single;
  end;

function CheerEase(T:Single):Single;inline;
begin T:=EnsureRange(T,0,1);Result:=T*T*(3-2*T)end;

function CheerMotion(const Cue:TCharacterCheer):TCheerMotion;
const Strikes:array[0..8]of Single=(0.16,0.53,0.93,1.63,1.96,2.34,3.04,3.41,3.77);
var T,Tempo,P,ArmPhase,HandPhase,Strength,Hold,Track,Contact,Finish,First,Second:Single;
  Roll,Bias:Single;
  I:Integer;
  function Strike(AtTime:Single):Single;inline;
  var Age:Single;
  begin
    { Faster closure, a short palm contact, then a softer rebound. }
    Age:=T-AtTime;
    if Age<0 then Result:=CheerEase(1+Age/0.145)
    else Result:=1-CheerEase((Age-0.032)/0.198);
  end;
begin
  P:=Cue.Phase;
  Tempo:=Cue.Tempo;if Tempo<=0 then Tempo:=1;
  Result.Energy:=Cue.Vigor;if Result.Energy<=0 then Result.Energy:=1;
  Result.Breath:=Sin(P*1.63+0.18*Sin(P*0.7));
  Result.Shift:=0.66*Sin(P*0.92+0.37*Sin(P*0.48))+0.34*Sin(P*0.39+1.3);
  { Standing involves a transfer between two sustained loads. Use the
    person's continuous clock so off-screen poses, replay and worker jobs
    agree. The preferred side alters the relative length of the holds. }
  Roll:=P*0.633+1.94*Cue.SupportSide+0.38*Sin(P*0.307+0.61*Cue.Side);
  Bias:=0.185*Cue.SupportSide+0.079*Sin(P*0.272);
  Result.Support:=2*CheerEase(0.5+0.99*(Sin(Roll)+Bias))-1;
  Result.Follow:=2*CheerEase(0.5+0.99*(Sin(Roll-0.155)+Bias))-1;
  Result.Nod:=0;
  if Cue.Conversation>0 then begin
    T:=Frac(P*0.24);
    Result.Nod:=Cue.Conversation*(CheerEase((T-0.22)/0.056)-CheerEase((T-0.276)/0.082));
  end;
  T:=P;
  Finish:=1;
  if Cue.ActionLength>0 then begin
    T:=Cue.ActionTime*Tempo-0.66;
    Finish:=CheerEase(((Cue.ActionLength-Cue.ActionTime)*Tempo-0.28)/0.62);
  end;
  Result.Arc:=0;Result.Wrist:=0;Result.Lift:=0;Result.Reach:=0;
  Result.Beat:=0;Result.Counter:=0;Result.Accent:=0;
  Result.ClapContact:=0;Result.ClapSpread:=0;Result.ClapHeight:=0;
  if Cue.Clap>0 then begin
    { Free sampling loops after the last rebound. Keep the slow height
      and width variation on the unwrapped clock at the loop boundary. }
    Track:=T;
    if Cue.ActionLength<=0 then T:=Frac(T/4.24)*4.24;
    { The rebound and the next closure may overlap. Combine the two
      continuous envelopes without abruptly reversing the hand between
      impacts. A fully closed pair of palms still has contact 1. }
    Contact:=0;
    for I:=0 to High(Strikes)do
      if Abs(T-Strikes[I])<0.24 then
        Contact:=Contact+(1-Contact)*Strike(Strikes[I]);
    Hold:=Max(CheerEase((T-0.93)/0.23)-CheerEase((T-1.36)/0.23),
              CheerEase((T-2.34)/0.26)-CheerEase((T-2.78)/0.22));
    Result.ClapContact:=Contact*Finish;
    Result.ClapSpread:=(1-Result.ClapContact)*(1-0.67*Hold)*
      (0.77+0.20*Result.Energy+0.075*Sin(4.5*Track));
    Result.ClapHeight:=-0.14+0.088*Result.Energy+0.034*Sin(2.94*Track)-0.055*Hold;
    Result.Accent:=Result.ClapContact*(0.6+0.35*Sin(4.4*T));
    Exit;
  end;
  if Cue.Dance>0 then begin
    ArmPhase:=2*Pi*0.76*T;
    if Cue.ActionLength>0 then ArmPhase:=ArmPhase+0.22*Sin(ArmPhase*0.48);
    Result.Beat:=Sin(ArmPhase);
    Result.Counter:=Sin(ArmPhase-0.62);
    Result.Accent:=0.5+0.5*Sin(ArmPhase*2-0.92);
    Exit;
  end;
  if Cue.Wave+Cue.Lean<=0 then Exit;
  First:=CheerEase((T+0.47)/0.58)-CheerEase((T-0.74)/0.46);
  Second:=CheerEase((T-1.18)/0.51)-CheerEase((T-2.42)/0.53);
  Hold:=First+Second;
  Strength:=(0.22+0.78*Hold)*Finish;
  Track:=T*2*Pi;
  if Cue.WaitingPose=wpFlag then Track:=Track*0.85
  else if Cue.WaveStyle=wsClose then Track:=Track*1.64
  else if Cue.WaveStyle=wsSweep then Track:=Track*1.10
  else Track:=Track*1.36;
  ArmPhase:=Track+0.44*Sin(T*3.47)+Cue.Side*0.39;
  HandPhase:=ArmPhase-0.54;
  if Cue.ActionLength<=0 then Strength:=0.95;
  Result.Arc:=Sin(ArmPhase)*Strength;
  Result.Wrist:=Sin(HandPhase)*Strength;
  Result.Lift:=0.20+0.46*Hold+0.17*Sin(T*3.1+0.75)+0.13*Strength*Sin(HandPhase-0.62);
  Result.Reach:=0.5+0.5*Sin(T*2.7+0.4*Sin(T*3.4));
  Result.Accent:=(0.5+0.5*Sin(ArmPhase-0.23))*Strength;
  Result.Counter:=Sin(ArmPhase*0.47-1.14)*Strength;
end;

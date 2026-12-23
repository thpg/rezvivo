unit GameDogFooting;

{$mode objfpc}{$H+}

interface

uses CastleVectors, GameSpectatorBehavior, GameDogModels, GameDogMotion;

type
  TFootContact = record
    Pin, Aim: TVector3;
    Crest, Uneven, PlannedSpeed, PlannedTurn, LiftTime, TimeLeft: Single;
    Approach: Boolean;
    Loaded, Ready, Updated: Boolean;
  end;
  TDogFooting = record
    Feet: array[0..3] of TFootContact;
    Previous, ReachPoint: TVector3;
    NoseY, GoalY, CheckIn: Single;
    Smelling: Boolean;
    Base, Pitch, Bank: Single;
    Ready: Boolean;
  end;

procedure FitDogFooting(var Cache: TDogFooting; const Model: TDogModel;
  var Motion: TDogMotion; const Stride: TDogStride; const P,Forward: TVector3;
  Surface: TSpectatorSurfaceQuery; Dt: Single);

implementation

uses Math;

function Ease(T:Single):Single;inline;
begin
  T:=EnsureRange(T,0.0,1.0);
  Result:=T*T*(3-2*T);
end;

{ A foot is stationary between touchdown and push-off. Read the contact
  once, not once per tick. Interpolate through the swing and put the
  body on a smooth plane through the four estimated supports. No scene
  access on the worker that poses the mesh. }
procedure FitDogFooting(var Cache: TDogFooting; const Model: TDogModel;
  var Motion: TDogMotion; const Stride: TDogStride; const P,Forward: TVector3;
  Surface: TSpectatorSurfaceQuery; Dt: Single);
var
  Supports: array[0..3] of TVector3;
  I,J: Integer;
  Paw,Toe,Side,Foot,Sum,Diff,Next,At,Middle: TVector3;
  T,H,D,Gain,A,B,C,U,V,Det,Pitch,Bank,Height,Fraction,HighY: Single;
  Segment,Count: Integer;
  Span,Offset,Delay,Measured:Single;
  function AtPaw(const Offset:TVector3; Lead:Single):TVector3;
  var Distance,Angle,Sn,Cs,X,Z:Single;
  begin
    Distance:=Lead*Motion.Speed*(1-Motion.PivotFraction);
    Angle:=Lead*Motion.TurnRate;
    SinCos(Angle+Offset.Y,Sn,Cs);
    X:=Toe.X*Cs+Toe.Z*Sn;
    Z:=Toe.Z*Cs-Toe.X*Sn;
    SinCos(Angle,Sn,Cs);
    X:=X+(Paw.X+Offset.X)*Cs+(Paw.Z+Offset.Z+0.5*Distance)*Sn;
    Z:=Z+(Paw.Z+Offset.Z+0.5*Distance)*Cs-(Paw.X+Offset.X)*Sn+0.5*Distance;
    Result:=P+Side*X+Forward*Z;
    Result.Y:=P.Y+Motion.Pitch*Z+Motion.Bank*X;
  end;
  function Forecast(out Time:Single):TVector3;
  var Step:TDogMotion; N:Integer; Sn,Cs,Travel:Single; F,Dir,Ahead: TVector3;
  begin
    { Simulate one transfer at take-off. The other support legs matter:
      an early push-off changes the time to land. No map queries here. }
    Step:=Motion;
    Time:=0;
    Dir:=Forward;
    Travel:=Motion.Speed*(1-Motion.PivotFraction);
    for N:=1 to 48 do begin
      Step.Phase:=Frac(Step.Phase+Dt*Stride.Rate);
      Time:=Time+Dt;
      SinCos(Time*Motion.TurnRate,Sn,Cs);
      F:=Forward*Cs+Side*Sn;
      Ahead:=F*(Travel*Dt);
      AdvanceSteps(Model,Step,Stride,TVector3.Zero,Ahead,Dir,F,Dt);
      if Step.Step[I].Planted then Exit(AtPaw(Step.Step[I].Offset,Time));
      Dir:=F;
    end;
    { Bound work at unusually small time steps. }
    Time:=(1-T)*(1-Stride.Duty)/Max(1.26,Stride.Rate);
    Result:=AtPaw(LandingOffset(Model,Motion,Stride,I,0),Time);
  end;
  function ReadHeight(var Point:TVector3):Boolean;
  var Y:Single; Available:Boolean;
  begin
    { A toe can be on the asphalt while the centre is on the footway.
      The query's Boolean return is for route suitability only. }
    Available:=False;
    Surface(Point.X,Point.Z,P.Y,True,Y,Available);
    Result:=Available and (Abs(Y-P.Y)<0.39);
    if Result then Point.Y:=Y;
  end;
  procedure MuzzleHeight;
  var Reach,Width,Length,Peak,Y: Single; Tip,V:TVector3; K:Integer;
  begin
    Motion.Pads.Nose:=Motion.Pads.Base+Model.Nose.Z*Motion.Pitch;
    if Motion.Sniff<0.24 then begin Cache.Smelling:=False; Exit end;
    { The muzzle reaches beyond both forefeet. Check its sweep when
      lowering the head, or after the dog has shifted towards the edge. }
    Reach:=Model.Nose.Z-0.045*Model.Withers;
    Width:=Model.Withers*0.13+0.025;
    Length:=Model.Withers*0.160+0.031;
    Tip:=P+Forward*Reach;
    Cache.CheckIn:=Cache.CheckIn-Dt;
    if not Cache.Smelling or (Cache.CheckIn<=0) or
      ((Tip-Cache.ReachPoint).LengthSqr>Sqr(0.038)) then
    begin
      Cache.ReachPoint:=Tip;
      Cache.CheckIn:=0.43;
      Peak:=-1e30;
      for K:=0 to 4 do
      begin
        V:=Tip;
        if K<4 then
          V:=V+Forward*(Length*(2*(K div 2)-1))+Side*(Width*(2*(K mod 2)-1));
        if ReadHeight(V) then Peak:=Max(Peak,V.Y);
      end;
      if Peak> -1e20 then begin
        if not Cache.Smelling then Cache.NoseY:=Peak;
        Cache.Smelling:=True;
        Cache.GoalY:=Peak;
      end;
    end;
    if Cache.Smelling then begin
      Cache.NoseY:=Cache.NoseY+EnsureRange(Cache.GoalY-Cache.NoseY,-0.61*Dt,1.10*Dt);
      Y:=Cache.NoseY-P.Y;
      Motion.Pads.Nose:=Max(Y-0.009,Motion.Pads.Nose);
    end;
  end;
begin
  if not Assigned(Surface) or not Motion.HasSteps or (Dt<=0) then
  begin
    Cache.Ready:=False;
    Exit;
  end;
  if not Cache.Ready or ((Cache.Previous-P).LengthSqr>1) or (Dt>0.1) then
    Cache:=Default(TDogFooting);
  Side:=Vector3(Forward.Z,0,-Forward.X);
  Sum:=TVector3.Zero;
  for I:=0 to 3 do
  with Cache.Feet[I] do
  begin
    J:=DogFirstLeg+DogLegBones*I+3;
    Paw:=Model.Rest[J];
    Toe:=(Model.Rest[J+1]-Paw)*0.5;
    if Motion.Step[I].Planted then
    begin
      if not Ready or not Loaded then
      begin
        Pin:=AtPaw(Motion.Step[I].Offset,0);
        ReadHeight(Pin);
        Ready:=True;
        Loaded:=True;
        Updated:=False;
      end;
      At:=Pin;
      H:=Pin.Y;
    end else begin
      T:=Motion.Step[I].Progress;
      if not Ready then LiftTime:=Max(Dt,T*(1-Stride.Duty)/Max(1.26,Stride.Rate))
      else if Loaded then LiftTime:=Dt else LiftTime:=LiftTime+Dt;
      TimeLeft:=Max(Dt,TimeLeft-Dt);
      if not Ready then begin
        Pin:=AtPaw(Motion.Step[I].Offset,0);
        ReadHeight(Pin);
      end;
      if not Ready or Loaded or ((T>0.58) and not Updated and
        ((Abs(Motion.Speed-PlannedSpeed)>0.105) or (Abs(Motion.TurnRate-PlannedTurn)>0.14))) then
      begin
        PlannedSpeed:=Motion.Speed;
        PlannedTurn:=Motion.TurnRate;
        Next:=Forecast(TimeLeft);
        if ReadHeight(Next) or not Ready or Loaded then Aim:=Next;
        if not Ready or Loaded then
        begin
          Crest:=Pin.Y;
          Uneven:=0;
          { A raised strip can lie entirely between two footprints. }
          Count:=EnsureRange(Ceil((Aim-Pin).Length/0.187),2,16);
          for Segment:=1 to Count-1 do
          begin
            Middle:=Pin+(Aim-Pin)*(Segment/Count);
            Measured:=Middle.Y;
            if ReadHeight(Middle) then begin
              Crest:=Max(Crest,Middle.Y);
              Uneven:=Max(Uneven,Abs(Measured-Middle.Y));
            end;
          end;
        end else begin
          Middle:=Pin+(Aim-Pin)*0.5;
          Measured:=Middle.Y;
          if ReadHeight(Middle) then begin
            Crest:=Max(Crest,Middle.Y);
            Uneven:=Max(Uneven,Abs(Measured-Middle.Y));
          end;
        end;
        Ready:=True;
        Approach:=False;
        if (I>=2) and (Uneven>0.005) and (Max(Pin.Y,Crest)-Aim.Y>0.018) then begin
          { Check clearance for the same-side foreleg only where
            lowering the hind paw late would clip the near edge. }
          Diff:=Pin-Aim;
          Diff.Y:=0;
          Span:=Min(0.341*Model.Withers,Diff.Length);
          if Span>0.002 then begin
            Middle:=Aim+Diff*(Span/Max(Diff.Length,0.002));
            if ReadHeight(Middle) and (Middle.Y>Aim.Y+0.014) then Approach:=True;
          end;
        end;
        Updated:=T>0.58;
        Loaded:=False;
      end;
      At:=Pin+(Aim-Pin)*Ease(T);
      { Raise the paw before a step up and keep it high until clear
        of a step down. On even ground this term vanishes. }
      HighY:=Max(Crest,Aim.Y);
      D:=HighY-Min(Pin.Y,Aim.Y);
      Fraction:=Ease((Uneven-0.004)/0.01);
      if (Fraction>0) and (D>0.01) then begin
        { The paw must clear the same kerb at both paces. Plan in
          seconds relative to lift-off and the predicted landing.
          Progress is rescheduled on the fly to maintain support. }
        Span:=0.061-Stride.Run*0.017;
        A:=Min(1.0,LiftTime/Span);
        B:=Min(1.0,TimeLeft/EnsureRange((HighY-Aim.Y)*0.14/Model.Withers,0.044-0.002*Stride.Run,0.055));
        H:=HighY+(Pin.Y-HighY)*(1-A)*(1-A*(0.38-0.28*Stride.Run))
                +(Aim.Y-HighY)*(1-B);
        H:=At.Y+(H-At.Y)*Fraction;
        { A high rail can fit between successive footprints. Let the
          shoulders follow the rise as the airborne paw crosses it. }
        At.Y:=At.Y+0.71*Max(0.,H-At.Y);
        { Raise before advancing over the lip and set down only after
          reaching the lower side. Bound the reach in the leg solver. }
        if T<0.5 then begin
          Offset:=HighY-Pin.Y;
          Delay:=LiftTime;
          Diff:=Pin-P;
        end else begin
          Offset:=HighY-Aim.Y;
          Delay:=TimeLeft;
          Diff:=Aim-P;
        end;
        if Offset>0.005 then begin
          if (T>=0.5) and Approach then Motion.Pads.Down[I]:=True;
          Motion.Pads.Hold[I]:=Vector3(TVector3.DotProduct(Diff,Side),
            Fraction*Ease(Offset/0.04)*(1-Ease((Delay-0.05)/0.05)),TVector3.DotProduct(Diff,Forward));
        end;
      end else begin
        H:=At.Y;
        { A paw cannot cross past its target then slide back over a lip
          just before landing. Retire the animated reach on approach. }
        if Min(LiftTime,TimeLeft)<0.059 then begin
          if T<0.5 then Diff:=Pin-P else Diff:=Aim-P;
          Motion.Pads.Hold[I]:=Vector3(TVector3.DotProduct(Diff,Side),
            1-Ease((Min(LiftTime,TimeLeft)-0.0335)/0.025),TVector3.DotProduct(Diff,Forward));
        end;
      end;
    end;
    Motion.Pads.Level[I]:=H-P.Y;
    Diff:=At-P;
    Foot:=Vector3(TVector3.DotProduct(Diff,Side),Diff.Y,TVector3.DotProduct(Diff,Forward));
    Supports[I]:=Foot;
    Sum:=Sum+Foot;
  end;
  Sum:=Sum*0.25;
  A:=0;
  B:=0;
  C:=0;
  U:=0;
  V:=0;
  for I:=0 to 3 do begin
    Diff:=Supports[I]-Sum;
    A:=A+Sqr(Diff.X);
    B:=B+Diff.X*Diff.Z;
    C:=C+Sqr(Diff.Z);
    U:=U+Diff.X*Diff.Y;
    V:=V+Diff.Z*Diff.Y;
  end;
  Det:=A*C-Sqr(B);
  if Det>0.00006 then begin
    Pitch:=EnsureRange((A*V-B*U)/Det,-0.36,0.36);
    Bank:=EnsureRange((C*U-B*V)/Det,-0.28,0.28);
  end else begin
    Pitch:=Motion.Pitch;
    Bank:=Motion.Bank;
  end;
  Height:=P.Y+EnsureRange(Sum.Y-Sum.X*Bank-Sum.Z*Pitch,-0.24,0.24);
  if Cache.Ready then begin
    Gain:=1-Exp(-Dt*21);
    Cache.Base:=Cache.Base+Gain*(Height-Cache.Base);
    Cache.Pitch:=Cache.Pitch+Gain*(Pitch-Cache.Pitch);
    Cache.Bank:=Cache.Bank+Gain*(Bank-Cache.Bank);
  end else begin
    Cache.Base:=Height;
    Cache.Pitch:=Pitch;
    Cache.Bank:=Bank;
  end;
  Cache.Ready:=True;
  Cache.Previous:=P;
  Motion.Pads.Valid:=True;
  Motion.Pads.Base:=Cache.Base-P.Y;
  Motion.Pitch:=Cache.Pitch;
  Motion.Bank:=Cache.Bank;
  MuzzleHeight;
  Motion.Pads.Slope:=1-Ease((Max(Abs(Cache.Pitch),Abs(Cache.Bank))-0.12)/0.15);
  for I:=0 to 3 do begin
    Paw:=Model.Rest[DogFirstLeg+DogLegBones*I+3];
    Motion.Ground[I]:=Motion.Pads.Base+Paw.Z*Motion.Pitch+Paw.X*Motion.Bank;
  end;
end;

end.

unit GameCameraDetails;

{$mode objfpc}{$H+}

{ Shot math and bounded selection from the live roadside populations.
  Only numeric snapshots cross into the camera or the replay. }
interface

uses CastleVectors, GameCameraTracking;

type
  TDetailKind = (dkNone,dkFan,dkDog);
  TDetailSubject = record
    Kind:TDetailKind;
    Id:QWord;
    Position,Facing,Velocity,Body:TVector3;
    Height:Single; { spectator eye level or dog's withers, metres }
    CheerLeft,Window:Single; { remaining reaction and usable shot in seconds }
    Excited,OnLead,WatchingGroup:Boolean;
  end;
  { Only populated when selecting a view. No references to scene objects
    or to temporary crowd data are kept by a shot or replay. }
  TForegroundPerson = record
    Feet,Velocity:TVector3;
    Height:Single;
    SpectatorId:QWord;
  end;
  TDetailForeground = record
    Count:Integer;
    People:array[0..31] of TForegroundPerson; { 24 spectators + 8 walkers }
  end;
  PDetailForeground = ^TDetailForeground;
  TDetailSearch = record
    Origin,Forward:TVector3;
    Wanted:TDetailKind;
    LockId,SkipFan,SkipDog:QWord;
    Speed,Score:Single;
    Manual,Continuing:Boolean;
    Best:TDetailSubject;
    Foreground:PDetailForeground;
  end;
  TDetailProvider = procedure(var Search:TDetailSearch) of object;
  TDetailShot = record
    Subject:TDetailSubject;
    Anchor:TCameraTrackingState;
    Side,Height,PanOffset,LookAhead,PanTime:Single;
    Wide:Boolean;
  end;
  TDetailSequence = record
    LastDog,LastFan:QWord;
    Scan,Cooldown:Single;
    Waiting:TDetailKind;
    WideFan,LeftSide:Boolean;
  end;

const
  CraneTime=9.0;
  TrackingTime=6.5;
  PortraitTime=4.2;
  WheelTime=3.8;

procedure OfferForeground(var Search:TDetailSearch;Id:QWord;const Feet,Velocity:TVector3;Height:Single);
procedure OfferDetail(var Search:TDetailSearch; const Candidate:TDetailSubject);
procedure PlanSpectatorPan(var Shot:TDetailShot;const Rider,Forward:TVector3;Speed:Single);
function FitSpectatorView(var Shot:TDetailShot;const Crowd:TDetailForeground;Scale:Single):Boolean;
function UpdateDetail(var Shot:TDetailShot;const Subject:TDetailSubject;Dt:Single):Boolean;
procedure FrameDetail(const Shot:TDetailShot;Age,Scale:Single;out Lens,Aim:TVector3);
procedure FrameCrane(const T,F,S:TVector3;Age,Side,Pitch:Single;out Lens,Aim:TVector3);
procedure FrameTracking(const T,F,S:TVector3;Age,Side,Pitch,Scale:Single;out Lens,Aim:TVector3);
procedure FramePortrait(const T,F,S,Head:TVector3;Age,Side,Pitch,Scale:Single;out Lens,Aim:TVector3);
procedure FrameWheel(const T,F,S:TVector3;Age,Pitch,Scale:Single;out Lens,Aim:TVector3);

implementation
uses Math;

function Ease(T:Single):Single;inline;
begin
  T:=EnsureRange(T,0,1);
  Result:=Sqr(T)*(3-2*T);
end;

procedure OfferForeground(var Search:TDetailSearch;Id:QWord;const Feet,Velocity:TVector3;Height:Single);
var List:PDetailForeground;
begin
  List:=Search.Foreground;
  if (List=nil) or (List^.Count>=Length(List^.People)) then Exit;
  if (Feet-Search.Origin).LengthSqr>Sqr(45) then Exit;
  List^.People[List^.Count].SpectatorId:=Id;
  List^.People[List^.Count].Feet:=Feet;
  List^.People[List^.Count].Velocity:=Velocity;
  List^.People[List^.Count].Height:=Height;
  Inc(List^.Count);
end;

{ Admit a reaction, not just a populated slot. Both the button and the
  automatic director must see a real greeting aimed at the passing group.
  Recheck on warm-up completion, then allow room for the rider to pass
  the spectator before returning to follow. }
function FanWindow(const Search:TDetailSearch; const Candidate:TDetailSubject;
  const Delta:TVector3;Along,Across:Single;out TimeLeft,Alignment:Single):Boolean;
var Range,Closing,Behind,BodyDot:Single;
begin
  Result:=False;
  if not Candidate.Excited or not Candidate.WatchingGroup or
     (Candidate.CheerLeft<=0.12) or (Abs(Delta.Y)>2.35) or
     (Delta.LengthSqr>Sqr(13)) or (Across>8.5) then Exit;
  Range:=Sqrt(Sqr(Delta.X)+Sqr(Delta.Z));
  if Range<0.7 then Exit;
  BodyDot:=-TVector3.DotProduct(Candidate.Body,Delta)/Range;
  Alignment:=-TVector3.DotProduct(Candidate.Facing,Delta)/Range;
  { A passing rider may briefly be alongside the spectator. Never stay
    on a turned back, or follow someone through the next road bend. }
  Behind:=EnsureRange(Across*0.83,2.1,4.5);
  if (BodyDot<0.08) or (Alignment<0.52) or (Along< -Behind) then Exit;
  Closing:=Search.Speed-TVector3.DotProduct(Candidate.Velocity,Search.Forward);
  TimeLeft:=Min(3.4,Candidate.CheerLeft-0.12);
  if Closing>0.1 then TimeLeft:=Min(TimeLeft,(Along+Behind)/Closing);
  if Search.Continuing then Exit(TimeLeft>0);
  { A late cut that will only last a few frames is worse than waiting
    for the next group. At low speed do not reach far ahead. }
  Result:=(Along>=0) and (Along<=Max(7.5,Search.Speed*1.9)) and
    (BodyDot>=0.21) and (Alignment>=0.68) and (TimeLeft>=1.15);
end;

procedure OfferDetail(var Search:TDetailSearch; const Candidate:TDetailSubject);
var D:TVector3;Along,Across,Value,Lead,Window,Alignment:Single;
begin
  if (Candidate.Id=0) or (Candidate.Kind=dkNone) or
    ((Search.Wanted<>dkNone) and (Candidate.Kind<>Search.Wanted)) or
    ((Search.LockId<>0) and (Search.LockId<>Candidate.Id)) then Exit;
  D:=Candidate.Position-Search.Origin;
  { A quiet bystander can still obstruct a cheering neighbour. }
  if (Candidate.Kind=dkFan) and (Search.Foreground<>nil) then
    OfferForeground(Search,Candidate.Id,Candidate.Position,Candidate.Velocity,Candidate.Height+0.18);
  if (Search.LockId<>0) and (Candidate.Kind=dkDog) then begin
    if D.LengthSqr<Sqr(54.0) then Search.Best:=Candidate;
    Exit;
  end;
  if (Abs(D.Y)>4) or (D.LengthSqr>Sqr(34.0)) then Exit;
  Along:=TVector3.DotProduct(Search.Forward,D);
  Across:=Abs(D.X*Search.Forward.Z-D.Z*Search.Forward.X);
  Window:=0;
  if Candidate.Kind=dkDog then begin
    if not Search.Manual and ((Search.SkipDog=Candidate.Id) or
       (Across>11) or (Along>Max(12,2.4*Search.Speed)) or
       (Along< -9) or ((Along< -4) and not Candidate.Excited)) then Exit;
    Lead:=EnsureRange(1.25*Search.Speed,2,14);
    Value:=100-Abs(Along-Lead)-1.5*Across-Abs(D.Y);
    if Candidate.Excited then Value:=Value+36 else Value:=Value+8;
    if Search.Manual and (Candidate.Id=Search.SkipDog) then Value:=Value-7;
  end else begin
    if not Search.Manual and (Search.SkipFan=Candidate.Id) then Exit;
    if not FanWindow(Search,Candidate,D,Along,Across,Window,Alignment) then Exit;
    { Prefer a clear, sustained gesture to an imminent end of an action. }
    Lead:=EnsureRange(1.25*Search.Speed,2,10);
    Value:=100-Abs(Along-Lead)-0.85*Across-Abs(D.Y)+6*Alignment+2*Window;
    if Candidate.Height<1.17 then Value:=Value-9;
    if Search.Manual and (Candidate.Id=Search.SkipFan) then Value:=Value-9;
  end;
  if (Search.Best.Kind=dkNone) or (Value>Search.Score) then begin
    Search.Best:=Candidate;
    Search.Best.Window:=Window;
    Search.Score:=Value;
  end;
end;

function UpdateDetail(var Shot:TDetailShot;const Subject:TDetailSubject;Dt:Single):Boolean;
var Dir:TVector3;
begin
  Result:=False;
  if Subject.Kind=dkNone then Exit;
  if Shot.Anchor.Ready then begin
    if (Subject.Id<>Shot.Subject.Id) or (Subject.Kind<>Shot.Subject.Kind) or
       ((Subject.Position-Shot.Subject.Position).Length>Max(2.0,Dt*25)) then Exit;
    Shot.Height:=Shot.Height+(Subject.Height-Shot.Height)*(1-Exp(-Max(0,Dt)*9));
  end else Shot.Height:=Subject.Height;
  Shot.Subject:=Subject;
  Dir:=Subject.Facing;
  { A cheering spectator looks past the lens at the rider. Do not copy
    the head turn into the camera. A pursuing dog gets a tracking pan. }
  if Shot.Anchor.Ready and (Subject.Kind=dkFan) then Dir:=CameraTrackingDirection(Shot.Anchor);
  UpdateCameraTracking(Shot.Anchor,Subject.Position,Dir,Subject.Velocity.Length,Dt);
  Result:=True;
end;

procedure FrameDetail(const Shot:TDetailShot;Age,Scale:Single;out Lens,Aim:TVector3);
var F,S,P:TVector3;H,A,Time,Radius,Seat:Single;
begin
  P:=Shot.Anchor.Position;
  H:=Shot.Height;
  F:=CameraTrackingDirection(Shot.Anchor);
  S:=TVector3.CrossProduct(F,Vector3(0,1,0));
  Time:=Ease(Age/3.6);
  if Shot.Subject.Kind=dkFan then begin
    if Shot.PanTime>0 then Time:=Ease(Age/Shot.PanTime);
    if Shot.Wide then begin
      { A seated person occupies less of the vertical field. Use some
        of that room to show their legs from above knee level. }
      A:=Shot.Side*(0.39-0.31*Time);
      Seat:=Ease((1.38-H)/0.57);
      Radius:=(3.45-0.44*Time-Seat*(0.96-0.16*Time))*Scale;
      Aim:=P+Vector3(0,H*0.62+0.055*Seat,0);
      Lens:=Aim+Vector3(0,0.28+0.36*Seat,0);
    end else begin
      A:=Shot.Side*(0.32-0.26*Time);
      Radius:=(1.46-0.30*Time)*Scale;
      Aim:=P+Vector3(0,H-0.12,0);
      Lens:=Aim+Vector3(0,0.046,0);
    end;
    A:=A+Shot.PanOffset+Shot.LookAhead;
    Lens:=Lens+(F*Cos(A)+S*Sin(A))*Radius;
  end else begin
    { Low three-quarter tracking. Offset towards the running line so a
      nose, front paw or lead does not leave the frame during a stride. }
    Radius:=Max(1.62,3.8*H)*Scale;
    Aim:=P+F*(0.24*H)+Vector3(0,0.66*H+0.07,0);
    A:=0.82+0.36*Time;
    Lens:=P+(F*Cos(A)+S*(Shot.Side*Sin(A)))*Radius+
      Vector3(0,Max(0.58,H*1.14)+0.085*Time,0);
  end;
end;

procedure PlanSpectatorPan(var Shot:TDetailShot;const Rider,Forward:TVector3;Speed:Single);
var F,S,Delta:TVector3;Across,Along:Single;
begin
  F:=Shot.Subject.Facing;
  S:=TVector3.CrossProduct(F,Vector3(0,1,0));
  Shot.PanTime:=Shot.Subject.Window;
  Delta:=Rider-Shot.Subject.Position+
    (Forward*Speed-Shot.Subject.Velocity)*(Shot.PanTime*0.58);
  Across:=TVector3.DotProduct(Delta,S);
  Along:=TVector3.DotProduct(Delta,F);
  Shot.LookAhead:=EnsureRange(ArcTan2(Across,Max(0.5,Along)),-0.56,0.56);
  if Abs(Shot.LookAhead)>0.08 then Shot.Side:=-Sign(Shot.LookAhead);
end;

function FitSpectatorView(var Shot:TDetailShot;const Crowd:TDetailForeground;Scale:Single):Boolean;
const
  Sweep:array[0..3] of Single=(0,0.38,0.70,1.04);
var Original:Single;I,Pass:Integer;

  function ClearArc(Side,Offset:Single;Generous:Boolean):Boolean;
  var Lens,Aim,Axis,Delta:TVector3;N,J:Integer;
    Radius,Along,Across,T,Age,Margin,LowY,HighY:Single;
  begin
    Result:=False;
    Shot.Side:=Side;
    Shot.PanOffset:=Side*Offset;
    { Keep the lens in front of the current face as well as the expected
      turn. Do not solve an obstruction with a view from behind. }
    if (Shot.PanTime>0) and ((Abs(Shot.LookAhead+Side*(Offset+0.39))>1.06) or
      (Abs(Side*(Offset+0.08)-Shot.LookAhead)>1.12)) then Exit;
    { Test the complete pan before committing. Keep this choice through
      warm-up, playback and replay instead of orbiting around bystanders. }
    for N:=0 to 4 do begin
      if Shot.PanTime>0 then Age:=N*Shot.PanTime*0.25 else Age:=N*0.9;
      FrameDetail(Shot,Age,Scale,Lens,Aim);
      Axis:=Lens-Aim;Axis.Y:=0;
      Radius:=Axis.Length;
      if Radius<0.01 then Exit;
      Axis:=Axis/Radius;
      for J:=0 to Crowd.Count-1 do with Crowd.People[J] do begin
        if SpectatorId=Shot.Subject.Id then Continue;
        Delta:=Feet-Aim;
        if (Abs(Delta.X)>Radius+5) or (Abs(Delta.Z)>Radius+5) then Continue;
        { A short prediction catches walkers crossing at the cut. For a
          moving subject use relative motion in the subject's frame. }
        Delta:=Delta+(Velocity-Shot.Subject.Velocity)*Min(Age,1.25);
        Along:=Delta.X*Axis.X+Delta.Z*Axis.Z;
        if (Along<0.12) or (Along>Radius+0.32) then Continue;
        Across:=Abs(Delta.X*Axis.Z-Delta.Z*Axis.X);
        Margin:=0.39;
        if Generous then Margin:=Margin+0.54*EnsureRange(Radius-Along,0,1.55);
        if Across>Margin then Continue;
        T:=Min(1.0,Along/Radius);
        LowY:=(Lens.Y-Aim.Y)*T;
        HighY:=LowY+Max(0,Shot.Height+Shot.Anchor.Position.Y-Aim.Y)*(1-T);
        if (Delta.Y+Height>LowY-0.13) and (Delta.Y<HighY+0.13) then Exit;
      end;
    end;
    Result:=True;
  end;

begin
  Result:=True;
  if (Shot.Subject.Kind<>dkFan) or (Crowd.Count=0) then Exit;
  Original:=Shot.Side;
  { Prefer the unmodified shot. Keep room at the sides, but allow a
    tighter composition if only the central line of sight can be saved. }
  for Pass:=0 to 1 do
    for I:=Low(Sweep) to High(Sweep) do begin
      if ClearArc(Original,Sweep[I],Pass=0) then Exit;
      if ClearArc(-Original,Sweep[I],Pass=0) then Exit;
    end;
  Shot.Side:=Original;Shot.PanOffset:=0;
  Result:=False;
end;

function RoadPoint(const T,F,S:TVector3;Forward,Side,Height,Pitch:Single):TVector3;inline;
begin
  Result:=T+F*(Forward*Cos(Pitch)-Height*Sin(Pitch))+S*Side+
          Vector3(0,Forward*Sin(Pitch)+Height*Cos(Pitch),0);
end;

procedure FrameCrane(const T,F,S:TVector3;Age,Side,Pitch:Single;out Lens,Aim:TVector3);
var A,H,Back:Single;
begin
  { Keep the rider at the centre of a low trailing camera. Expose a
    little more road by tilting down as the lens rises, without the
    long pull-back of an aerial view. }
  A:=Ease((Age-0.35)/(CraneTime-0.7));
  H:=1.29+2.42*A;
  Back:=4.58+1.12*Ease(Age/CraneTime);
  Lens:=T-F*Back+S*(Side*(0.62-1.10*A))+Vector3(0,H-Back*Sin(Pitch),0);
  Aim:=RoadPoint(T,F,S,0.12+0.78*A,0,1.08-0.04*A,Pitch);
end;

procedure FrameTracking(const T,F,S:TVector3;Age,Side,Pitch,Scale:Single;out Lens,Aim:TVector3);
var A:Single;
begin
  A:=Ease(Age/TrackingTime);
  Lens:=RoadPoint(T,F,S,(-3.6+6.6*A)*Scale,Side*(2.45+0.83*Sin(Pi*A))*Scale,
    1.28+0.38*A,Pitch);
  Aim:=RoadPoint(T,F,S,0.12+0.23*A,0,1.02,Pitch);
end;

procedure FramePortrait(const T,F,S,Head:TVector3;Age,Side,Pitch,Scale:Single;out Lens,Aim:TVector3);
var A:Single;
begin
  A:=Ease(Age/PortraitTime);
  { A slow push in from the bars to the face, preserving headroom below
    the instrument strip. Head already contains the rider's lean and pitch. }
  Aim:=T+F*(Head.X+0.045)+S*Head.Z+Vector3(0,Head.Y+0.028,0);
  Lens:=RoadPoint(Aim,F,S,(0.89-0.29*A)*Scale,Side*(0.48-0.26*A)*Scale,
    0.036+0.042*A,Pitch);
end;

procedure FrameWheel(const T,F,S:TVector3;Age,Pitch,Scale:Single;out Lens,Aim:TVector3);
var A:Single;
begin
  A:=Ease(Age/WheelTime);
  Lens:=RoadPoint(T,F,S,-0.75+1.50*A,1.81*Scale,0.61,Pitch);
  Aim:=RoadPoint(T,F,S,-0.18+0.40*A,0,0.46,Pitch);
end;

end.

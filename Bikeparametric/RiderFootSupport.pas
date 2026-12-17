unit RiderFootSupport;
{$mode objfpc}{$H+}
{$modeswitch advancedrecords}
{ The local bike plane passes through the two wheel centres minus their
  radii. It is not necessarily the ground beside the cranks. Resolve a
  planted shoe before sending the same target to both animation paths. }
interface

uses Math, CastleVectors;

type
  TFootHeightQuery = function(X,Z,ReferenceY:Single;out Height:Single):Boolean of object;
  TShoePlacement = record
    Valid:Boolean;
    Shift:TVector3;
  end;
  TStopFooting = array[0..1] of TShoePlacement;
  TFootPatch = record
  private
    FValid,FRough:Boolean;
    FAnchor,FDirection:TVector3;
    FMethod:TMethod;
    FEpoch:QWord;
    FHeight,FSlide:Single;
  public
    procedure Clear;
    function Fit(const AtCleat,Along,Up,Across:TVector3;const Probe:TFootHeightQuery;
      Epoch:QWord;out Delta:TVector3):Boolean;
  end;

function LaunchCrankPhase(const CrankR,CrankL:TVector3;
  FreeR,FreeL,Direction:Single;out Phase:Single):Boolean;

implementation

function LaunchCrankPhase(const CrankR,CrankL:TVector3;
  FreeR,FreeL,Direction:Single;out Phase:Single):Boolean;
var Arm:TVector3;
begin
  Result:=False;Phase:=0;
  if (FreeR>0.999)and(FreeL<0.001)then Arm:=CrankL
  else if (FreeL>0.999)and(FreeR<0.001)then Arm:=CrankR
  else Exit;
  if (Abs(Abs(Direction)-1)>0.001)or(Sqr(Arm.X)+Sqr(Arm.Y)<0.0025)then Exit;
  { The shoe still on the pedal starts forward, near two o'clock.
    Derive the phase from the actual crank rig and its spin direction. }
  Phase:=(Pi/6-ArcTan2(Arm.Y,Arm.X))/(Direction*2*Pi);
  Phase:=Phase-Floor(Phase);
  if Phase>=1 then Phase:=0; { Single precision near the wrap }
  Result:=True;
end;


procedure TFootPatch.Clear;
begin
  FValid:=False;
  FMethod:=Default(TMethod);
end;

function TFootPatch.Fit(const AtCleat,Along,Up,Across:TVector3;const Probe:TFootHeightQuery;
  Epoch:QWord;out Delta:TVector3):Boolean;
const
  Step=0.025;
  { Index zero is at the cleat. Include the heel pad and forefoot.
    A shorter shift towards the high side usually clears a kerb. }
  Offsets:array[0..12] of Integer=(0,2,-2,4,-4,6,-6,1,-1,3,-3,5,-5);
var
  Sample:array[-13..9] of record Checked,Valid:Boolean;Lo,Hi,Mid:Single end;
  Direction,Side,V:TVector3;
  Size,Distance,Limit,Range,H,LowY,HighY,Cost,Best,Base,Slide:Single;
  I,J,K:Integer;Usable:Boolean;

  function ReadRow(Index:Integer):Boolean;
  var L:Integer;X,Z,Y:Single;
  begin
    with Sample[Index] do begin
      if Checked then Exit(Valid);
      Checked:=True;
      for L:=-1 to 1 do begin
        X:=AtCleat.X+Direction.X*(Index*Step)+Side.X*(L*0.036);
        Z:=AtCleat.Z+Direction.Z*(Index*Step)+Side.Z*(L*0.036);
        if not Probe(X,Z,AtCleat.Y,Y)or IsNan(Y)or IsInfinite(Y)or
           (Abs(Y-AtCleat.Y)>0.26)then Exit(False);
        if L=0 then Mid:=Y;
        if L=-1 then begin Lo:=Y;Hi:=Y end
        else begin Lo:=Min(Lo,Y);Hi:=Max(Hi,Y) end;
      end;
      Valid:=True;
      Result:=True;
    end;
  end;

begin
  Result:=False;Delta:=TVector3.Zero;
  Size:=Along.Length;
  if not Assigned(Probe) or (Size<0.25)or(Size>3.0)or(Up.Y<0.7*Size)then
  begin Clear;Exit end;
  Direction:=Vector3(Along.X,0,Along.Z).Normalize;
  Side:=Vector3(-Direction.Z,0,Direction.X);
  Distance:=Sqr(AtCleat.X-FAnchor.X)+Sqr(AtCleat.Z-FAnchor.Z);
  { A smooth patch may be reused inside the same 5 cm neighbourhood.
    At a sharp change in support even lateral movement matters. }
  Limit:=0.05;
  if FRough then Limit:=0.00045;
  if not FValid or (FEpoch<>Epoch)or (FMethod.Code<>TMethod(Probe).Code) or
     (FMethod.Data<>TMethod(Probe).Data)or (Distance>Sqr(Limit))or
     (Abs(AtCleat.Y-FAnchor.Y)>0.15)or
     (TVector3.DotProduct(Direction,FDirection)<0.99995) then
  begin
    Clear;
    FillChar(Sample,SizeOf(Sample),0);
    if not ReadRow(0) or not ReadRow(-7) or not ReadRow(-3) or not ReadRow(3) then Exit;
    LowY:=Min(Min(Sample[0].Lo,Sample[-3].Lo),Min(Sample[-7].Lo,Sample[3].Lo));
    HighY:=Max(Max(Sample[0].Hi,Sample[-3].Hi),Max(Sample[-7].Hi,Sample[3].Hi));
    FRough:=(HighY-LowY>0.032);
    Base:=Sample[0].Hi;Slide:=0;
    if FRough then begin
      Best:=1e10;
      for I:=Low(Offsets)to High(Offsets)do begin
        K:=Offsets[I];LowY:=1e10;HighY:=-1e10;Usable:=True;
        for J:=K-7 to K+3 do begin
          if not ReadRow(J)then begin Usable:=False;Break end;
          LowY:=Min(LowY,Sample[J].Lo);
          HighY:=Max(HighY,Sample[J].Hi);
        end;
        if not Usable then Continue;
        { A shoe can overhang a step, but the cleat must have support
          and the back of the sole must clear the stone. }
        H:=Sample[K].Hi;
        Range:=HighY-LowY;
        { The contact patch is wider than a mathematical point. Prefer a
          shelf with room for the whole cleat even at a rounded edge. }
        Cost:=Abs(K)*Step*0.42+0.07*Abs(H-AtCleat.Y)+
          1.8*(HighY-H)+0.75*(H-Sample[K].Mid)+0.22*Range+
          0.8*Max(0,H-Min(Sample[K-1].Lo,Sample[K+1].Lo)-0.012);
        if Cost<Best then begin
          Best:=Cost;Slide:=K*Step;
          Base:=Max(H,HighY-0.012);
        end;
      end;
      if Best>=1e9 then Exit;
    end;
    FValid:=True;FEpoch:=Epoch;FMethod:=TMethod(Probe);
    FAnchor:=AtCleat;FDirection:=Direction;
    FHeight:=Base;FSlide:=Slide;
  end;
  V:=Direction*FSlide;
  V.Y:=FHeight-AtCleat.Y;
  { Transform a world-space displacement back onto the pitched bike.
    A pure local Y offset also moves a shoe sideways on a steep step. }
  Delta:=Vector3(TVector3.DotProduct(Along,V)/Sqr(Size),
    TVector3.DotProduct(Up,V)/Up.LengthSqr,
    TVector3.DotProduct(Across,V)/Across.LengthSqr);
  Result:=True;
end;
end.

unit GameRideStart;
{$mode objfpc}{$H+}

interface

uses FitFile;

type
  TPreparedRideRoute = record
    FirstFix: Integer;
    RecoverDeparture: Boolean;
    StartUTC: TDateTime;
    Route: TFitLatLonArray;
    Points: TFitGeoAltArray;
  end;

function FindRideStart(const Points: TFitGeoAltArray): Integer;
function FindRideStart(const Points: TFitGeoAltArray;
  out RecoverDeparture: Boolean): Integer;
function PrepareRideRoute(Fit: TFitFile): TPreparedRideRoute;

implementation

uses Math, Osm3dGeoMath;

function LocalDeparture(const Points: TFitGeoAltArray; First: Integer = 0): Integer;
const
  StartAreaM = 65;
  StationaryRadiusM = 9;
var
  Origin, Prev, Pos, StillAnchor: TLatLon;
  I, SmallCut, ReturnCut, Reversals, Returns: Integer;
  Radius, Furthest, Step, Peak, Trough, ReturnRadius, Travel: Double;
  StillTime, StillTravel, Drift, Elapsed: Double;
  Outward, Paused, Away: Boolean;
begin
  Result := First;
  if Length(Points)-First < 3 then Exit;
  Origin := TLatLon.Make(Points[First].Lat, Points[First].Lon);
  Prev := Origin;
  StillAnchor := Origin;
  StillTime := Points[First].TimeSec;
  StillTravel := 0;
  Furthest := 0;
  Travel := 0;
  Peak := 0;
  Trough := 0;
  Reversals := 0;
  Returns := 0;
  Away := False;
  ReturnRadius := StartAreaM;
  SmallCut := First;
  ReturnCut := First;
  Outward := True;
  Paused := False;
  for I := First+1 to High(Points) do
  begin
    Pos := TLatLon.Make(Points[I].Lat, Points[I].Lon);
    Radius := Origin.DistanceTo(Pos);
    Step := Prev.DistanceTo(Pos);
    Prev := Pos;
    Furthest := Max(Furthest, Radius);
    if Radius >= StartAreaM then Break;
    Travel := Travel + Step;
    Elapsed := Points[I].TimeSec - Points[I-1].TimeSec;
    if (Elapsed >= 8) and (Step <= Min(6.0, 0.22*Elapsed)) then
    begin
      Paused := True;
      if (Furthest <= StationaryRadiusM) and
         ((Step < 0.5) or (Travel > 2*Radius + 2)) then SmallCut := I;
    end;
    if Furthest <= StationaryRadiusM then
    begin
      Drift := StillAnchor.DistanceTo(Pos);
      StillTravel := StillTravel + Step;
      if Drift > 2.5 then
      begin
        StillAnchor := Pos;
        StillTime := Points[I].TimeSec;
        StillTravel := 0;
      end else if (Points[I].TimeSec - StillTime >= 10) and
        ((Drift < 0.6) or (StillTravel > 3*Drift + 2)) then
      begin
        SmallCut := I;
        Paused := True;
      end;
    end;
    if (Furthest < 0.15) and (Step < 0.03) then SmallCut := I;

    { Count real excursions, ignoring sub-metre noise in a slow departure. }
    if Outward then
    begin
      Peak := Max(Peak, Radius);
      if Peak - Radius >= 3 then
      begin
        Inc(Reversals);
        Outward := False;
        Trough := Radius;
      end;
    end else if Radius - Trough >= 3 then
    begin
      Outward := True;
      Peak := Radius;
    end else Trough := Min(Trough, Radius);

    if not Outward and (Furthest <= StationaryRadiusM) and
       ((Reversals >= 2) or Paused) and (Travel > 2*Radius + 5) then
      if Radius <= Trough + 0.2 then SmallCut := I;

    { A single clean hairpin can also come back to the first fix.
      Require a recorded pause or repeated wandering before cutting it. }
    if Radius >= 12 then Away := True;
    if (Furthest >= 12) and (Radius <= Min(9.0, 0.25*Furthest)) then
    begin
      if Away then
      begin
        Inc(Returns);
        ReturnRadius := StartAreaM;
        Away := False;
      end;
      if (Paused or (Returns >= 2)) and (Radius <= ReturnRadius) then
      begin
        ReturnRadius := Radius;
        ReturnCut := I;
      end;
    end;
  end;
  if Furthest >= StartAreaM then Result := Max(SmallCut, ReturnCut)
  else if Furthest >= 25 then Result := SmallCut;
end;

{ One stale fix remaining after the pause filter can create a multi-km
  chord through town. Require evidence on both sides: a stationary GPS
  prefix, a jump unsupported by either clock or odometer, then a cluster
  of mutually consistent fixes. Ordinary sparse tracks stay untouched. }
function FrozenDeparture(const Points: TFitGeoAltArray; First: Integer): Boolean;
var
  I: Integer;
  A,B,Prev,P: TLatLon;
  Gap,Elapsed,Step: Double;

  function Fix(Index: Integer): TLatLon;
  begin
    Result:=TLatLon.Make(Points[Index].Lat,Points[Index].Lon);
  end;

begin
  Result:=False;
  if (First<2) or (First+4>High(Points)) or
     (Points[First].TimeSec-Points[0].TimeSec<10) then Exit;
  A:=Fix(First);
  B:=Fix(First+1);
  Gap:=A.DistanceTo(B);
  Elapsed:=Points[First+1].TimeSec-Points[First].TimeSec;
  if (Gap<200) or (Elapsed<0) or (Gap<=25*Elapsed) or
     (Points[First+1].DistanceM-Points[First].DistanceM>Gap*0.5) then Exit;
  for I:=0 to First-1 do
    if A.DistanceTo(Fix(I))>9 then Exit;
  Prev:=B;
  for I:=First+2 to Min(High(Points),First+12) do
  begin
    P:=Fix(I);
    Step:=Prev.DistanceTo(P);
    Elapsed:=Points[I].TimeSec-Points[I-1].TimeSec;
    if (Step>65) or (Elapsed<0) or (Step>Max(20.0,Elapsed*25)) then Exit;
    if (I>=First+4) and (B.DistanceTo(P)>=5) then Exit(True);
    Prev:=P;
  end;
end;

function FindRideStart(const Points: TFitGeoAltArray;
  out RecoverDeparture: Boolean): Integer;
var
  A,Finish: TLatLon;
begin
  Result:=LocalDeparture(Points);
  RecoverDeparture:=False;
  if not FrozenDeparture(Points,Result) then Exit;
  A:=TLatLon.Make(Points[Result].Lat,Points[Result].Lon);
  Finish:=TLatLon.Make(Points[High(Points)].Lat,Points[High(Points)].Lon);
  { A matching finish independently locates the start of a loop. The
    route worker can then reconnect it over roads, keeping the lap.
    Otherwise trust the reacquired track and trim its own lead-in. }
  if A.DistanceTo(Finish)<=65 then RecoverDeparture:=True
  else Result:=LocalDeparture(Points,Result+1);
end;

function FindRideStart(const Points: TFitGeoAltArray): Integer;
var Recover: Boolean;
begin
  Result:=FindRideStart(Points,Recover);
end;

function PrepareRideRoute(Fit: TFitFile): TPreparedRideRoute;
begin
  Result.Points := Fit.ToGeoAltPoints;
  Result.FirstFix := FindRideStart(Result.Points,Result.RecoverDeparture);
  Result.StartUTC := Fit.RouteStartUTC;
  if Result.FirstFix > 0 then
  begin
    if Result.StartUTC <> 0 then
      Result.StartUTC := Result.StartUTC + Result.Points[Result.FirstFix].TimeSec / 86400;
    Result.Points := Copy(Result.Points, Result.FirstFix, Length(Result.Points)-Result.FirstFix);
    Result.Route := Copy(Fit.RouteLatLon, Result.FirstFix, Length(Result.Points));
  end else Result.Route := Fit.RouteLatLon;
  { The datum correction is indexed by timestamps from the original file. }
end;

end.

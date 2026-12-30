unit GameWorkoutGateRoad;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses GamePhysicsCommon,GamePath,GameRoadGrade;

const
  { Match the two samples used by ApplySmoothedFitSlope. }
  GateRoadStep=RoadHalfSpanM;

type
  TRoadLoadHeight=function(WorldX,WorldZ,GroundY:Single):Single of object;
  PGateRoadSource=^TGateRoadSource;
  TGateRoadSource=record
    Surface:TGroundQueryFunc;
    LoadHeight:TRoadLoadHeight;
    Grade:TRoadGrade;
  end;

  { A rolling height profile of one approach. Only samples on the path
    are captured, in order, so crossing decks are never selected by
    casting down from above. No tile or callback is retained. }
  TWorkoutGateRoad=record
  private
    FLevel,FLoad:array[0..128] of Single;
    FCount:Integer;
    FUnavailable:Boolean;
    FRouteKey:QWord;
    FStart:Single;
    FEndPoint:TPathPosition;
    procedure Put(Index:Integer;X,Z,Y:Single;Input:PGateRoadSource);
    function ReadAt(Station:Single;out Height,Load:Single):Boolean;
  public
    procedure Reset;
    function BeginForecast(Route:TGamePath;const Here:TPathPosition;
      Input:PGateRoadSource;GroundY,Pitch:Single):Single;
    procedure Extend(Route:TGamePath;Input:PGateRoadSource;Station:Single);
    function Level(Station:Single;out Y:Single):Boolean;
    function GradeAt(Station:Single;out MeshGrade,LoadGrade:Single):Boolean;
  end;

implementation
uses Math,CastleVectors;

procedure TWorkoutGateRoad.Reset;
begin
  FCount:=0;FUnavailable:=True;
end;

procedure TWorkoutGateRoad.Put(Index:Integer;X,Z,Y:Single;Input:PGateRoadSource);
var Target:Single;
begin
  FLevel[Index]:=Y;Target:=Y;
  if Assigned(Input^.LoadHeight) then Target:=Input^.LoadHeight(X,Z,Y);
  if IsNan(Target) or IsInfinite(Target) then Target:=Y;
  FLoad[Index]:=Target;
end;

function TWorkoutGateRoad.Level(Station:Single;out Y:Single):Boolean;
var Load:Single;
begin Result:=ReadAt(Station,Y,Load);end;

function TWorkoutGateRoad.ReadAt(Station:Single;out Height,Load:Single):Boolean;
var I:Integer;K:Single;
begin
  if FCount<2 then Exit(False);
  K:=(Station-FStart)/GateRoadStep;
  if (K<0) or (K>FCount-1) then Exit(False);
  I:=Min(Trunc(K),FCount-2);
  Height:=FLevel[I]+(K-I)*(FLevel[I+1]-FLevel[I]);
  Load:=FLoad[I]+(K-I)*(FLoad[I+1]-FLoad[I]);
  Result:=True;
end;

function TWorkoutGateRoad.BeginForecast(Route:TGamePath;const Here:TPathPosition;
  Input:PGateRoadSource;GroundY,Pitch:Single):Single;
var Key:QWord;Back:TPathPosition;P:TVector3;Y,Expected:Single;
begin
  Result:=Route.TrafficStation(Here,Key);
  if (Input=nil) or not Assigned(Input^.Surface) or IsNan(GroundY) or IsInfinite(GroundY) then begin
    Reset;Exit;
  end;
  { A miss only stops this prediction. Retry the missing span when
    streaming has had another chance to finish loading that tile. }
  FUnavailable:=False;
  if (FRouteKey=Key) and (Result>=FStart+GateRoadStep) and
    Level(Result,Y) and (Abs(Y-GroundY)<0.85) then Exit;
  FRouteKey:=Key;FStart:=Result-GateRoadStep;
  FEndPoint:=Here;
  P:=Route.RoadCenterAt(Here);
  if not Input^.Surface(P.X,P.Z,GroundY,Y) or IsNan(Y) or IsInfinite(Y) or
     (Abs(Y-GroundY)>0.85) then begin Reset;Exit;end;
  Put(1,P.X,P.Z,Y,Input);
  Back:=Here;Route.AdvanceFollow(Back,-GateRoadStep);
  P:=Route.RoadCenterAt(Back);
  Expected:=Y-GateRoadStep*Tan(DegToRad(EnsureRange(Pitch,-18.0,18.0)));
  if not Input^.Surface(P.X,P.Z,Expected,Y) or IsNan(Y) or IsInfinite(Y) or
     (Abs(Y-Expected)>1.30) then Y:=Expected;
  Put(0,P.X,P.Z,Y,Input);FCount:=2;
end;

procedure TWorkoutGateRoad.Extend(Route:TGamePath;Input:PGateRoadSource;Station:Single);
var Cursor:TPathPosition;P:TVector3;Last,Expected,Y:Single;
begin
  if FUnavailable or (FCount<2) or (Input=nil) or not Assigned(Input^.Surface) then Exit;
  while (FCount<Length(FLevel)) and (FStart+(FCount-1)*GateRoadStep<Station) do begin
    Cursor:=FEndPoint;Route.AdvanceFollow(Cursor,GateRoadStep);
    P:=Route.RoadCenterAt(Cursor);
    Last:=FLevel[FCount-1];
    Expected:=Last+EnsureRange(Last-FLevel[FCount-2],-1.6,1.6);
    { A resident tunnel can be directly below another road. Reject a
      jump to a different layer, even if the lookup reports a hit. }
    if not Input^.Surface(P.X,P.Z,Expected,Y) or IsNan(Y) or IsInfinite(Y) or
      (Abs(Y-Last)>2.10) or (Abs(Y-Expected)>1.30) then begin
      FUnavailable:=True;Exit;
    end;
    Put(FCount,P.X,P.Z,Y,Input);Inc(FCount);FEndPoint:=Cursor;
  end;
end;

function TWorkoutGateRoad.GradeAt(Station:Single;out MeshGrade,LoadGrade:Single):Boolean;
var Y0,Y1,F0,F1:Single;
begin
  Result:=ReadAt(Station-GateRoadStep,Y0,F0) and ReadAt(Station+GateRoadStep,Y1,F1);
  if Result then begin
    MeshGrade:=(Y1-Y0)/(2*GateRoadStep)*100.0;
    LoadGrade:=(F1-F0)/(2*GateRoadStep)*100.0;
  end;
end;

end.

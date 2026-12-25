program WorkoutGateTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,WorkoutFile,GameWorkoutPlayer,GameWorkoutColors,
  GameWorkoutGateGuide,GamePath;
procedure Check(Ok:Boolean;const Message:String);
begin if not Ok then raise Exception.Create(Message);end;
procedure Near(A,B:Double;const Message:String);
begin Check(Abs(A-B)<0.0002,Message+': '+FloatToStr(A)+' <> '+FloatToStr(B));end;
var P:TWorkoutPlayer;Plan:TWorkoutFile;Route:TGamePath;G:TWorkoutGateGuide;
    S:TWorkoutSegment;Pose:TWorkoutGatePose;Cursor,Saved:TPathPosition;
    Position,Forward,Before,Expected:TVector3;Elapsed,Dt,Speed,Remaining:Single;
    I,Count:Integer;
procedure Sample(const Seconds:Single;const X:Single);
begin
  P.Step(Seconds,True,True,True);
  Route.Position:=Default(TPathPosition);Cursor:=Route.Position;Cursor.T:=X/1000;Route.Position:=Cursor;
  G.Update(P,Route,Vector3(X,0,1.4),Vector3(1,0,0),10,Seconds,True);
end;
begin
  P:=TWorkoutPlayer.Create;Plan:=TWorkoutFile.Create;Route:=TGamePath.Create;G:=TWorkoutGateGuide.Create;
  try
    S:=Plan.AddSegment(wskSteady);S.Duration:=60;S.PowerLow:=0.5;S.PowerHigh:=0.5;
    S:=Plan.AddSegment(wskInterval);S.Duration:=20;S.PowerLow:=1.0;S.PowerHigh:=1.0;
    S:=Plan.AddSegment(wskSteady);S.Duration:=20;S.PowerLow:=0.5;S.PowerHigh:=0.5;
    Route.LoadFromMemory([Vector3(0,0,0),Vector3(1000,0,0),Vector3(1000,0,100),Vector3(0,0,100)],[6,6,6,6]);
    P.Start(Plan,200,False,False);
    Sample(44,440);Check(not G.Upcoming.Visible,'Hidden outside the fifteen-second window');
    Sample(1,450);Check(G.Upcoming.Visible,'Appears at fifteen seconds');Near(G.Upcoming.Remaining,15,'Countdown');
    Sample(0.5,455);Near(G.Upcoming.Position.X,600,'Constant-speed gate stays fixed on road');
    Check(G.Upcoming.Opacity>0.99,'Fades in');
    P.ChangeReferenceWatts(20);Sample(0,455);
    Near(G.Upcoming.Color.X,WorkoutPowerColor(1.1).X,'Same rescaled color as workout chart');
    Sample(14,595);Near(G.Upcoming.Position.X,600,'No lag as rider approaches');
    Sample(1,605);Check(G.Crossings=1,'Natural transition crosses once');
    Near(G.CrossingElapsed,60,'Crossing uses the actual interval boundary');
    Near(G.CrossingPoint.X,600,'Interpolates boundary inside a long render frame');
    Near(G.CrossingPlaneError,0,'Gate plane intersects rider at boundary');
    Check(not G.Passed.Visible and not G.Upcoming.Visible,'Crossing retires the only gate before the camera arrives');
    Near(G.Passed.Position.X,600,'Passed arch no longer follows rider');
    Sample(5,655);Check(G.Upcoming.Visible,'Next approach');
    Count:=G.Crossings;P.Pause;Sample(0.5,660);Check(not G.Upcoming.Visible,'No false crossing while workout paused');
    P.Resume;Sample(0.1,661);Check(G.Upcoming.Visible,'Resume recalculates from current rider');
    P.Skip;Sample(0,661);Check(G.Crossings=Count,'Skip does not replay an old crossing');
    Check(not G.Upcoming.Visible,'Finish waits for its fifteen-second window');
    Sample(5,711);Check(G.Upcoming.Visible and G.Upcoming.Finish,'Last interval previews the finish');
    Check(G.Upcoming.NextIndex=Plan.Segments.Count,'Finish has no next workout segment');
    Sample(16,871);Check(P.State=wsFinished,'Workout completed');
    Check(G.Crossings=Count+1,'Finish crossed exactly once');
    Check(G.Passed.Finish and not G.Passed.Visible and not G.Upcoming.Visible,'Finish retires at rider crossing');
    Near(G.CrossingPlaneError,0,'Finish plane crosses the rider');
    Sample(1,881);Check(G.Crossings=Count+1,'Finished workout never respawns a gate');
    P.Restart;Sample(0,661);Check(not G.Upcoming.Visible and not G.Passed.Visible,'Restart clears gates');

    { Sloped road, corner, lane offset, and a wrapped lap. }
    Route.LoadFromMemory([Vector3(0,0,0),Vector3(20,5,0),Vector3(20,5,20),Vector3(0,0,20)],[8,8,8,8]);
    Cursor:=Default(TPathPosition);Cursor.T:=0.8;Route.Position:=Cursor;Saved:=Cursor;
    Position:=Vector3(16,4,2);Forward:=Vector3(1,0,0);
    Pose:=WorkoutGatePlacement(Route,Position,Forward,12);
    Near(Pose.Position.X,20,'Gate follows the corner');Check(Pose.Position.Z>7,'Distance continues around corner');
    Near(Pose.Position.Y,5,'Follows route elevation');
    Near(Route.Position.T,Saved.T,'Placement never changes riding cursor');
    Pose:=WorkoutGatePlacement(Route,Position+Vector3(0.3,0.2,0),Forward,0);
    Near(TVector3.DotProduct(Position+Vector3(0.3,0.2,0)-Pose.Position,Pose.Forward),0,'Exact plane with corrected rider position');
    Near(Pose.Position.Y,4.2,'Terminal height follows rider contact');
    Cursor.Segment:=3;Cursor.T:=0.9;Route.Position:=Cursor;
    Pose:=WorkoutGatePlacement(Route,Vector3(0,0,2),Vector3(0,0,-1),7);
    Check((Pose.Position.X>4)and(Pose.Position.Z<0.1),'Preview wraps through route start');

    { Imported tracks may be flat at Y=0 while the mesh is far above it.
      The visual caches a ground correction. Its input must stay in the
      same vertical reference throughout the last eight metres. }
    Route.LoadFromMemory([Vector3(0,0,0),Vector3(100,0,0)],[7,7]);
    Cursor:=Default(TPathPosition);Cursor.T:=0.5;Route.Position:=Cursor;
    for I:=80 downto 0 do begin
      Pose:=WorkoutGatePlacement(Route,Vector3(50,168,0),Forward,I/10);
      Near(Pose.Position.Y,168,'Flat track stays at mesh elevation');
    end;
    Route.LoadFromMemory([Vector3(0,5,0),Vector3(100,15,0)],[7,7]);
    Cursor:=Default(TPathPosition);Cursor.T:=0.5;Route.Position:=Cursor;
    Pose:=WorkoutGatePlacement(Route,Vector3(50,-20,0),Forward,5);
    Near(Pose.Position.Y,-20+5*10/Sqrt(100*100+10*10),'Preserve local slope below track datum');

    Route.LoadFromMemory([Vector3(0,0,0),Vector3(20,5,0),Vector3(20,5,20),Vector3(0,0,20)],[8,8,8,8]);
    { Different update rates and changing speeds, including a complete stop.
      The synthetic rider follows the same sloped polyline as the guide. }
    for I:=0 to 2 do begin
      P.Restart;G.Reset;Cursor:=Default(TPathPosition);Route.Position:=Cursor;
      Position:=Route.RoadCenterAt(Cursor);Elapsed:=0;
      while P.Index=0 do begin
        case I of 0:Dt:=1/60;1:Dt:=8/30;else Dt:=0.73;end;
        Speed:=Max(0,6+6*Sin(Elapsed*0.4));
        if (Elapsed>55)and(I=2)then Speed:=0;
        Before:=Position;Remaining:=P.StageRemaining;
        Route.AdvanceFollow(Cursor,Speed*Dt);Route.Position:=Cursor;
        Position:=Route.RoadCenterAt(Cursor);Forward:=Route.FollowDirectionXZ(Cursor);
        P.Step(Dt,True,True,True);
        G.Update(P,Route,Position,Forward,Speed,Dt,True);
        if P.Index=1 then begin
          Expected:=Before+(Position-Before)*EnsureRange(Remaining/Dt,0.0,1.0);
          Near((G.CrossingPoint-Expected).Length,0,'Variable-speed crossing location');
          Near(G.CrossingPlaneError,0,'Variable-speed plane error');
          Near(G.CrossingElapsed,60,'Variable-speed transition time');
          Check(G.Crossings=1,'Exactly one crossing at each update rate');
        end;
        Elapsed:=Elapsed+Dt;
      end;
    end;
    P.Stop;G.Update(P,Route,Position,Forward,Speed,0.1,True);
    Check(not G.Upcoming.Visible and not G.Passed.Visible,'End workout clears both gates');
    Writeln('PASS gate timing, prediction, route corners/heights/wrap, colors, pause/skip/restart and crossing interpolation');
  finally G.Free;Route.Free;Plan.Free;P.Free;end;
end.

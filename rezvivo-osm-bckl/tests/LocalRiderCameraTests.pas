program LocalRiderCameraTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,CastleTransform,CastleViewport,CastleCameras,
  GamePhysicalAgent,GameLocalRiderCamera,GameCinematicCamera;
type TGround=class
  function Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
end;
function TGround.Query(X,Z,ReferenceY:Single;out Y:Single):Boolean;
begin Y:=0;Result:=True;end;
var V:TCastleViewport;C:TCinematicCamera;Director:TLocalRiderCamera;G:TGround;
  A:array[0..2]of TPhysicalAgent;I,J,Index,ManualIndex,Checks:Integer;
  Seen:array[0..2]of Boolean;SawGroup:Boolean;
procedure Check(Value:Boolean;const Msg:String);
begin Inc(Checks);if not Value then raise Exception.Create(Msg);end;
procedure Step;
begin
  for J:=0 to 2 do begin
    A[J].Actor.Transform.Translation:=A[J].Actor.Transform.Translation+Vector3(0,0,4/60);
    A[J].State.WorldPosition:=A[J].Actor.Transform.Translation;
    A[J].State.CumulativeDistance:=A[J].State.CumulativeDistance+4/60;
  end;
  Index:=Director.Update(1/60,C,V,A);C.TargetSpeed:=4;C.Update(1/60);
end;
begin
  FillChar(A,SizeOf(A),0);FillChar(Seen,SizeOf(Seen),0);
  V:=TCastleViewport.Create(nil);C:=TCinematicCamera.Create;G:=TGround.Create;
  Director:=TLocalRiderCamera.Create;
  try
    V.Camera:=TCastleCamera.Create(V);V.Items.Add(V.Camera);
    for I:=0 to 2 do begin
      A[I]:=TPhysicalAgent.Create(nil);A[I].Actor.Transform:=TCastleTransform.Create(nil);
      A[I].Actor.Transform.Translation:=Vector3(I*1.2,0,I*3);
      A[I].Actor.Transform.Direction:=Vector3(0,0,1);
      A[I].State.WorldPosition:=A[I].Actor.Transform.Translation;
      A[I].State.ForwardDir:=Vector3(0,0,1);A[I].State.CurrentYawRad:=Pi/2;
      A[I].State.CurrentSpeed:=4;A[I].State.CumulativeDistance:=I*3;
      A[I].Path.LoadFromMemory([Vector3(0,0,0),Vector3(0,0,2000)],[8,8]);
    end;
    C.Setup(V,A[0].Actor.Transform,A[0].Path);C.GroundQuery:=@G.Query;
    C.Enabled:=True;C.TargetSpeed:=4;C.Update(0);C.AutoSwitch:=True;
    Step;Check(Director.GroupShot,'initial close group composition');
    C.AutoSwitch:=False;C.ForceMode(cmLowTrack);Step;
    ManualIndex:=Director.SelectedIndex;
    Check(not Director.GroupShot,'manual mode leaves group subject');
    Check(not C.ExternalSubjectDirector,'manual mode releases automatic subject director');
    Check(C.GroupRadius=0,'manual view clears group radius');
    for I:=1 to 60*40 do begin
      Step;
      Check(C.Mode=cmLowTrack,'manual camera angle was overwritten');
      Check(Director.SelectedIndex=ManualIndex,'manual subject changed');
      Check(not Director.GroupShot,'manual mode reentered group composition');
    end;
    C.AutoSwitch:=True;SawGroup:=False;
    for I:=1 to 60*90 do begin
      Step;Check(C.ExternalSubjectDirector,'return to auto restores subject director');
      if Director.GroupShot then SawGroup:=True
      else if(Index>=0)and(Index<=2)then Seen[Index]:=True;
    end;
    Check(SawGroup,'return to auto never selects group');
    for I:=0 to 2 do Check(Seen[I],'return to auto must cycle every rider');
    Director.Reset;Step;
    Check(Director.GroupShot,'missing group before manual shot');
    ManualIndex:=Director.SelectedIndex;
    Director.BeginManualShot(C,A);C.ChooseShot(cmCrane);
    for I:=1 to 60*9 do begin
      Step;
      Check(not Director.GroupShot and (C.GroupRadius=0),'manual shot is framing the empty centre of a group');
      Check(Index=ManualIndex,'changing subject during manual shot');
      Check(C.Mode=cmCrane,'manual crane interrupted');
    end;
    for I:=1 to 60 do Step;
    Check(C.Mode=cmMoto,'automatic return after a manual group cut');
    Director.BeginManualShot(C,A);C.ChooseShot(cmPortrait);
    for I:=1 to 3*60 do begin
      Step;
      Check((Index=ManualIndex) and (C.Mode=cmPortrait),'missing portrait in shared view');
    end;
    Writeln('PASS LocalRiderCameraTests: ',Checks,' manual angle/subject hold, group exit, return-to-auto rotation checks');
  finally
    Director.Free;C.Free;
    for I:=0 to 2 do if A[I]<>nil then begin A[I].Actor.Transform.Free;A[I].Free;end;
    G.Free;V.Free;
  end;
end.

program RouteSnapCornerTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeoMath,Osm3dMapUtils,Osm3dRouteSnapper;
var Projection:TLocalProjection; Segs:TSnapSegmentArray;
  Raw,Snapped,Centers:TRouteLatLonArray;Widths:TRouteWidthArray;Ways:TRouteWayIdArray;

procedure Check(OK:Boolean;const MessageText:string);
begin if not OK then raise Exception.Create(MessageText) end;

procedure Segment(X0,Z0,X1,Z1:Single;Way:Int64;Structure:Boolean=False;Width:Single=6.5);
var S:TSnapSegment;N:Integer;
begin
  Check(TRouteSnapper.MakeSnapSegment(X0,Z0,X1,Z1,Width,Way,S,Structure),'segment');
  N:=Length(Segs);SetLength(Segs,N+1);Segs[N]:=S;
end;

procedure Route(const Points:array of TVector3);
var I:Integer;
begin
  SetLength(Raw,Length(Points));
  for I:=0 to High(Points) do Raw[I]:=Projection.Unproject(Points[I].X,Points[I].Z);
end;

procedure Snap;
begin Snapped:=TRouteSnapper.Snap(Raw,Segs,Projection,Widths,Centers,nil,'',nil,@Ways) end;

procedure Corner(Structure:Boolean;ExitShift:Single;ExitWidth:Single=6.5);
begin
  Segs:=nil;
  Segment(0,0,10,20,101,Structure);Segment(10,20,20,30,101,Structure);
  Segment(20+ExitShift,30,0+ExitShift,50,202,False,ExitWidth);
  Route([Vector3(2,0,4),Vector3(5,0,10),Vector3(9,0,18),
    Vector3(15,0,25),Vector3(20,0,30.1),Vector3(15,0,35),
    Vector3(10,0,40),Vector3(5,0,45)]);
  Snap;
end;

procedure CheckSplitWays;
var K:Integer; P:TVector3;
begin
  { A long footway wins the coverage vote against any one of the
    fragments of a single-lane street. The track is on the street. }
  Segs:=nil;
  for K:=-4 to 7 do begin
    Segment(0,K*20,0,K*20+3,100+K,False,3.75);
    Segment(0,K*20+3,0,K*20+20,100+K,False,3.75);
  end;
  Segment(8.5,-100,8.5,160,601,False,2.2);
  SetLength(Raw,30);
  for K:=0 to High(Raw) do Raw[K]:=Projection.Unproject((K mod 3-1)*0.07,K*6-53);
  Snap;
  for K:=1 to High(Raw)-1 do begin
    P:=Projection.Project(Centers[K]);
    Check((Ways[K]<>601) and (Abs(P.X)<0.2) and (Abs(P.Z-(K*6-53))<0.3),
      'parallel footway beat the recorded chain of short one-lane ways at '+IntToStr(K));
  end;
  WriteLn('PASS recorded single-lane street across changing OSM way numbers')
end;

procedure CheckCorner;
var P:TVector3;
begin
  Corner(False,0);
  P:=Projection.Project(Centers[4]);
  Check((P-Vector3(20,0,30)).Length<0.11,'corner rejected known close incoming road');
  Check(Ways[5]=202,'connected outgoing road held back by ordinary sticky policy');
  P:=Projection.Project(Centers[5]);
  Check((P-Vector3(15,0,35)).Length<0.01,'exit was projected backwards');
  Writeln('PASS incoming corner and connected outgoing road');
end;

procedure CheckStructuresAndConnections;
begin
  Corner(True,0);
  Check(Ways[5]=101,'structure preference was weakened');
  Corner(False,0.2);
  Check(Ways[5]=101,'disconnected crossing stole ordinary sticky road');
  Corner(False,0,1.2);
  Check(Ways[5]=202,'recorded connected turn to cycleway/path was ignored');
  Writeln('PASS bridge/tunnel, disconnected endpoint and connected turn to narrow path');
end;

procedure CheckParallelSidewalk;
var I:Integer;
begin
  Segs:=nil;Segment(0,0,0,50,501);
  Segment(0,0,1,5,502,False,1.2);Segment(1,5,1,50,502,False,1.2);
  Route([Vector3(0,0,0),Vector3(1,0,10),Vector3(1,0,20),
    Vector3(1,0,30),Vector3(1,0,40)]);
  Snap;
  for I:=0 to High(Raw) do Check(Ways[I]=501,'parallel sidewalk stole roadway without a turn');
  Writeln('PASS closer parallel sidewalk retains roadway priority without raw turn');
end;

procedure CheckTrueTurnaround;
var I:Integer;P:TVector3;
begin
  Segs:=nil;Segment(-60,0,60,0,303);
  Route([Vector3(-40,0,0),Vector3(-20,0,0),Vector3(0,0,0),Vector3(20,0,0),
    Vector3(40,0,0),Vector3(39.5,0,0),Vector3(20,0,0),Vector3(0,0,0),
    Vector3(-20,0,0),Vector3(-40,0,0)]);
  Snap;
  for I:=0 to High(Raw) do begin
    P:=Projection.Project(Centers[I]);
    Check((P-Projection.Project(Raw[I])).Length<0.01,'real same-road return changed');
  end;
  Writeln('PASS genuine same-road turnaround, including first 0.5 metre return');
end;

procedure CheckCloseHairpin;
var I:Integer;P:TVector3;
begin
  Segs:=nil;
  Segment(0,0,0,30,404);Segment(0,30,2,32,404);Segment(2,32,4,30,404);
  Segment(4,30,4,0,404);
  Route([Vector3(0,0,0),Vector3(0,0,10),Vector3(0,0,20),Vector3(0,0,29),
    Vector3(0,0,30),Vector3(2,0,32),Vector3(4,0,30),Vector3(4,0,29),
    Vector3(4,0,20),Vector3(4,0,10),Vector3(4,0,0)]);
  Snap;
  for I:=0 to High(Raw) do begin
    P:=Projection.Project(Centers[I]);
    Check((P-Projection.Project(Raw[I])).Length<0.05,'same-way hairpin moved to adjacent arm');
  end;
  Writeln('PASS close same-way hairpin preserves both arms and apex');
end;

procedure CheckRecordedBranchAndFalseIsland;
var I:Integer;
begin
  Segs:=nil;
  Segment(0,0,0,20,601,False,1.2);Segment(0,20,0,50,601,False,1.2);
  Segment(0,50,0,70,601,False,1.2);
  Segment(0,20,12,30,602,False,1.2);Segment(12,30,12,40,602,False,1.2);
  Segment(12,40,0,50,602,False,1.2);
  Route([Vector3(0,0,0),Vector3(0,0,10),Vector3(0,0,20),
    Vector3(6,0,25),Vector3(12,0,30),Vector3(12,0,35),Vector3(12,0,40),
    Vector3(6,0,45),Vector3(0,0,50),Vector3(0,0,60),Vector3(0,0,70)]);
  Snap;
  for I:=3 to 7 do begin
    Check(Ways[I]=602,'real connected A-B-A branch erased by island rejoin');
    Check((Projection.Project(Centers[I])-Projection.Project(Raw[I])).Length<0.01,
      'real branch moved away from recorded path');
  end;
  Segs:=nil;Segment(0,0,0,60,701,False,1.2);Segment(12,15,12,35,702,False,1.2);
  Route([Vector3(0,0,0),Vector3(12,0,20),Vector3(12,0,30),
    Vector3(0,0,50),Vector3(0,0,60)]);
  Snap;
  Check((Ways[1]=701) and (Ways[2]=701),'disconnected accidental island no longer rejoins');
  Writeln('PASS exact connected branch retained, disconnected accidental island still rejoins');
end;

procedure CheckStationaryRecords;
var I:Integer; P:TVector3;
begin
  Segs:=nil; Segment(0,-50,0,200,801,False,18);
  { Start, mid-ride stop and finish each contain many coincident records. }
  SetLength(Raw,1503);
  for I:=0 to High(Raw) do
    Raw[I]:=Projection.Unproject(6,(I div 501)*50);
  Snap;
  Check(Length(Snapped)=Length(Raw),'FIT record indexing changed');
  for I:=0 to High(Raw) do begin
    Check((Ways[I]=801) and (Abs(Widths[I]-18)<0.01),
      'stationary FIT record lost road/width at '+IntToStr(I));
    P:=Projection.Project(Centers[I]);
    Check(Abs(P.X)<0.01,'stationary FIT record stayed outside road centre');
    Check(Abs(P.Z-(I div 501)*50)<0.01,'stationary record moved along road');
  end;
  for I:=0 to High(Raw) do Raw[I]:=Raw[0];
  Snap;
  for I:=0 to High(Raw) do
    Check(Ways[I]=0,'entirely stationary recording invented a heading');
  Writeln('PASS stationary FIT start/stop/end retain road, width and record indexing');
end;

procedure CheckCarriagewayChain;
var I:Integer;X:Single;P:TVector3;
begin
  Segs:=nil;
  Segment(0,0,0,300,1001,False,17.1);
  Segment(0,300,0,1000,1002,False,13.8);
  Segment(0,300,8,330,1003,False,10.5);
  Segment(8,330,8,480,1003,False,10.5);
  Segment(8,480,20,500,1003,False,10.5);
  Segment(20,0,20,500,1004,False,17.1);
  Segment(20,500,20,1000,1004,False,17.1);
  Segment(3,0,3,1000,1005,False,1.5);
  SetLength(Raw,101);
  for I:=0 to High(Raw)do begin
    X:=0;
    if(I>=30)and(I<=50)then X:=Min(5,Min((I-30)*0.8,(50-I)*0.8));
    Raw[I]:=Projection.Unproject(X,I*10);
  end;
  Snap;
  for I:=0 to High(Raw)do begin
    P:=Projection.Project(Centers[I]);
    Check(Abs(P.X)<0.05,'parallel carriageway/turn lane stole through route at '+IntToStr(I));
    Check(Abs(P.Z-I*10)<0.05,'connected chain moved route station');
    Check(Widths[I]>10,'chain repair entered sidewalk');
  end;
  { Taking the branch is legitimate when the recording continues there. }
  for I:=30 to High(Raw)do begin
    if I<33 then X:=(I-30)*8/3
    else if I<48 then X:=8
    else if I<50 then X:=8+(I-48)*6
    else X:=20;
    Raw[I]:=Projection.Unproject(X,I*10);
  end;
  Snap;
  P:=Projection.Project(Centers[80]);
  Check(Abs(P.X-20)<0.05,'connected recorded branch was forced onto through road');
  Writeln('PASS through chain avoids parallel roads/sidewalks and preserves actual branch');
end;

procedure CheckDeckMerge(Reverse:Boolean);
var I,J:Integer; P:TVector3;

  procedure Road(X0,Z0,X1,Z1:Single; Id,A,B:Int64; Width:Single; Deck:Boolean);
  begin
    Segment(X0,Z0,X1,Z1,Id,Deck,Width);
    Segs[High(Segs)].MotorA:=A;Segs[High(Segs)].MotorB:=B;
  end;

begin
  Segs:=nil;
  Road(0,-90,0,0,701,1,2,18,False);
  Road(0,0,0,40,702,2,3,18,True);
  Road(0,40,0,160,702,3,4,18,True);
  Road(-10,-52,-10,0,703,5,6,4,False);
  Road(-10,0,0,40,704,6,3,4,True);
  SetLength(Raw,49);
  for I:=0 to High(Raw) do begin
    J:=I;if Reverse then J:=High(Raw)-I;
    Raw[J]:=Projection.Unproject(EnsureRange((I-22)*1.0,-10.0,0.0)+0.08*(I mod 3-1),4*(I-12));
  end;
  Snap;
  for I:=0 to High(Raw) do begin
    J:=I;if Reverse then J:=High(Raw)-I;
    P:=Projection.Project(Centers[J]);
    Check((Projection.Project(Raw[J])-P).Length<0.25,
      Format('bridge merge moved fix %d to %d (reverse %s)',[I,Ways[J],BoolToStr(Reverse,True)]));
    if I<12 then Check(Ways[J]=703,'lost single lane approach');
    if (I>12) and (I<22) then Check(Ways[J]=704,'lost elevated slip lane');
    if I>22 then Check(Ways[J]=702,'missed main deck');
  end;
  { An isolated GPS error above a parallel motor road under the deck
    must not turn a through ride into a slip-road exit. }
  Road(2,0,2,160,705,7,8,4,False);
  for I:=0 to High(Raw) do Raw[I]:=Projection.Unproject(2*Ord(I=25),3*I);
  Snap;
  for I:=0 to High(Raw) do Check(Ways[I]=702,'disconnected lower road stole deck');
  Writeln('PASS single-lane interior deck merge and disconnected underpass, reverse=',Reverse);
end;

procedure CheckShallowFork;
var I: Integer; P:TVector3;
begin
  Segs:=nil;
  Segment(-21,-41,0,0,101,False,3.5);
  Segment(0,0,9,48,101,False,3.5);
  Segment(0,0,18,25,202,False,3.5);
  Segment(18,25,23,33,202,False,3.5);
  Segment(23,33,32,33,303,False,4.0);
  Route([Vector3(-21,0,-41),Vector3(-14,0,-27),Vector3(-7,0,-14),
    Vector3(-3.5,0,-7),Vector3(0,0,0),Vector3(4.5,0,6.25),
    Vector3(9,0,12.5),Vector3(13.5,0,18.75),Vector3(18,0,25),
    Vector3(20.5,0,29),Vector3(23,0,33),Vector3(32,0,33)]);
  Snap;
  for I:=5 to 8 do begin
    P:=Projection.Project(Centers[I]);
    Check((Ways[I]=202) and (Abs(P.X-(I-4)*4.5)<0.10),'shallow branch left through road too late at '+IntToStr(I))
  end;
  { A single bad fix must not divert the rider to the side branch. }
  Route([Vector3(-14,0,-27),Vector3(-7,0,-14),Vector3(0,0,0),
    Vector3(4.5,0,6.25),Vector3(2.25,0,12),Vector3(4.5,0,24),Vector3(9,0,48)]);
  Snap;
  Check((Ways[3]=101) and (Ways[4]=101),'one stray fix selected a branch');
  Writeln('PASS shallow track exit and single GPS outlier')
end;

begin
  Projection:=TLocalProjection.Create(TLatLon.Make(43.5,39.8));
  try CheckCorner;CheckStructuresAndConnections;CheckParallelSidewalk;
    CheckTrueTurnaround;CheckCloseHairpin;
    CheckRecordedBranchAndFalseIsland;
    CheckStationaryRecords;
    CheckCarriagewayChain;
    CheckShallowFork;
    CheckSplitWays;
    CheckDeckMerge(False);CheckDeckMerge(True);
  finally Projection.Free end;
end.

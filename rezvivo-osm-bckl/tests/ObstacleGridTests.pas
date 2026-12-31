program ObstacleGridTests;
{$mode objfpc}{$H+}
uses SysUtils, CastleVectors, Osm3dDetourTypes, Osm3dBuildingObstacleIndex;

var
  Index:TBuildingObstacleIndex;
  Input:TBuildingObstacleArray;
  Page:TPreparedObstacleGrid;
  I,J:Integer;
  Hits:TBuildingObstacleArray;
  Points:TDetourPoints;

function Box(X,Z,W,H,Y:Single):TBuildingObstacle;
begin
  Result:=Default(TBuildingObstacle);
  Result.BaseY:=Y;Result.MaxY:=Y+5;
  Result.MinX:=X;Result.MinZ:=Z;Result.MaxX:=X+W;Result.MaxZ:=Z+H;
  SetLength(Result.Footprint,4);
  Result.Footprint[0]:=Vector3(X,0,Z);
  Result.Footprint[1]:=Vector3(X+W,0,Z);
  Result.Footprint[2]:=Vector3(X+W,0,Z+H);
  Result.Footprint[3]:=Vector3(X,0,Z+H);
end;

procedure Check(Condition:Boolean;const Msg:String);
begin
  if not Condition then raise Exception.Create(Msg);
end;

procedure Query(X,Z,Expected:Single);
var Low,High:Single;Found:Boolean;
begin
  Found:=Index.TryQuery(X,Z,Low,High);
  Check(Found=(Expected>=0),'wrong cell or stale tile');
  if Found then Check((Low=Expected) and (High=Expected+5),'wrong order or level');
end;

begin
  Index:=TBuildingObstacleIndex.Create;
  try
    Index.Adopt(Index.Prepare(nil,1001));
    Query(5,5,-1);
    SetLength(Input,3);
    Input[0]:=Box(-21,-17,30,40,1);
    Input[1]:=Box(-23,-19,30,40,2);
    Input[2]:=Box(100,50,5,5,3);
    Page:=Index.Prepare(Input,1001);
    Check((Length(Page.Heads)>0) and (Length(Page.Links)>3),'empty worker grid');
    Index.Adopt(Page);
    Page:=Default(TPreparedObstacleGrid);Input:=nil;
    for J:=0 to 4 do begin
      SetLength(Input,19);
      { Repeated hash buckets, negative cells and disconnected pages. }
      for I:=0 to High(Input) do Input[I]:=Box((I-8)*1024,79+J*16,6,6,10+19*J+I);
      Index.AddObstacles(Input,2000+J);Input:=nil;
    end;
    Index.AddObstacles([Box(-18,-16,29,25,4)],1002);
    Index.AddObstacles([Box(17,21,5,4,5)],1001);
    Check(Index.Count=100,'mounted count');
    Query(-16,-15,1);Query(0,0,1);Query(-22,-18,2);Query(101,51,3);Query(18,23,5);
    for J:=0 to 4 do for I:=0 to 18 do begin
      Query((I-8)*1024+4,82+J*16,10+19*J+I);
      Query((I-8)*1024+7,82+J*16,-1);
    end;
    Index.RemoveTiles([1001,2001,2003,9999,1001]);
    Check(Index.Count=58,'removed count');
    Query(0,0,4); Query(-22,-18,-1); Query(101,51,-1);Query(18,23,-1);
    for J:=0 to 4 do for I:=0 to 18 do
      if Odd(J) then Query((I-8)*1024+3,84+J*16,-1)
      else Query((I-8)*1024+3,84+J*16,10+19*J+I);
    Index.RemoveTile(1002);Query(0,0,-1);
    Index.Clear;
    Page:=Index.Prepare([Box(100,200,6,6,1),Box(-2000000,-2000000,4000000,4000000,9)],3001);
    Check(Length(Page.Links)=0,'unbounded grid');
    Index.Adopt(Page);Index.AddObstacles([Box(0,0,8,8,8)],3002);
    Query(102,202,1);Query(1,1,9);Query(3000000,3000000,-1);
    Index.RemoveTile(3001);
    Query(1,1,8);Query(102,202,-1);
    Hits:=Index.SnapshotNear(1,1,7);
    Check((Length(Hits)=1) and (Hits[0].TileKey=3002),'snapshot');
    Index.Clear;Index.Adopt(Page);Query(1,1,9);Query(3000000,3000000,-1);
    { The first cells in the expanded search rectangle are empty.
      A wall in a later cell still blocks the route in both directions. }
    Index.Clear;
    Index.Adopt(Index.Prepare([Box(38,20,4,4,7)],4001));
    Check(Index.FindDetour(Vector3(0,0,22),Vector3(72,0,22),Points)=drFound,
      'later cell must block forward route');
    Check(Index.FindDetour(Vector3(72,0,22),Vector3(0,0,22),Points)=drFound,
      'later cell must block reverse route');
    Check(Index.FindDetour(Vector3(0,0,22),Vector3(40,0,22),Points)=drTargetBlocked,
      'destination inside later cell');
    Check(Index.FindDetour(Vector3(0,0,22),Vector3(72,0,22),Points,20)=drClear,
      'deck above wall');
    Index.RemoveTile(4001);
    Check(Index.FindDetour(Vector3(0,0,22),Vector3(72,0,22),Points)=drClear,
      'clear after removal');
  finally Index.Free end;
  WriteLn('Obstacle grid tests passed');
end.

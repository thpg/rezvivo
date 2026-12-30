unit Osm3dBuildingPassages;
{$mode objfpc}{$H+}
{ Many older through-drives are tagged tunnel=yes. A short drive whose
  portals are nodes of opposite walls and continue onto surface roads can
  be cut into the building itself. No tag changes or coordinate guesses. }
interface

uses CastleVectors, Osm3dGeomMesh, Osm3dArchitectureVoids, Osm3dGeoMath, Osm3dOsmData,
  Osm3dOsmIndex;

function MappedBuildingPassages(Building:TOSMWay;Roads:TOsmRoadIndex;
  Dataset:TOSMDataset;Projection:TLocalProjection;const Outer:array of TVector3;
  const Holes:TArchitectureVoidRings):TArchitecturePassages;

type TPassageMask=array of Boolean;
{ The wall may start or end in the middle of a mapped through-drive. }
function PassageBays(const Passages:TArchitecturePassages;const A,B:TVector3;
  TilesU:Single;out Clear:TPassageMask;out Top:Single):Boolean;

function EmitThroughWall(const Passages:TArchitecturePassages;Mesh:TMesh;
  const A,B,NA,NB:TVector3;Eave,TilesU,TilesV:Single;Style:Byte):Boolean;

implementation
uses Math, SysUtils, Osm3dGeomRoads, Osm3dBuildingFrontages;

function SurfaceEnd(Roads:TOsmRoadIndex;Node:Int64;Way:TOSMWay):Boolean;
var Links:TRoadAdjArray;A:TRoadAdjEntry;Found:Boolean;
begin
  Result:=False;
  if not Roads.AdjOf(Node,Links) then Exit;
  Found:=False;
  for A in Links do if A.Way<>Way then begin
    if (A.Way=nil) or (A.Way.Tags.GetLower('highway')<>'service') then Continue;
    if OsmWayIsTunnel(A.Way.Tags) or OsmWayIsBridge(A.Way.Tags) or
       (A.Way.Tags.Get('layer')<>'') and (A.Way.Tags.Get('layer')<>'0') then Exit;
    Found:=True
  end;
  Result:=Found
end;

function MappedBuildingPassages(Building:TOSMWay;Roads:TOsmRoadIndex;
  Dataset:TOSMDataset;Projection:TLocalProjection;const Outer:array of TVector3;
  const Holes:TArchitectureVoidRings):TArchitecturePassages;
var Links:TRoadAdjArray;A:TRoadAdjEntry;I,K,J,N:Integer;P:TArchitecturePassage;
    Kind:string;
  function AtWall(Index:Integer):TVector3;
  var Node:TOSMNode;
  begin
    Node:=Dataset.FindNode(Building.NodeRefs[(Index+N) mod N]);
    if Node=nil then Exit(Vector3(0,0,0));
    Result:=NodePlanePos(Dataset,Node,Projection);Result.Y:=0
  end;
  function WallNormal(Index:Integer;const Axis:TVector3):TVector3;
  var Edge:TVector3;
  begin
    Edge:=AtWall(Index+1)-AtWall(Index-1);
    Result:=Vector3(Edge.Z,0,-Edge.X).Normalize;
    if TVector3.DotProduct(Result,Axis)<0 then Result:=-Result
  end;
  function Candidate(W:TOSMWay;FromWall:Integer):Boolean;
  var ToWall:Integer;A,B,Dir,Mid,T0,T1:TVector3;L,Width:Single;Tunnel,S:string;
  begin
    Result:=False;
    if (W=nil) or (W.Id<=0) or (Length(W.NodeRefs)<>2) or
       not W.Tags.HasKeyValue('highway','service') then Exit;
    Tunnel:=W.Tags.GetLower('tunnel');
    if (Tunnel<>'building_passage') and (Tunnel<>'yes') then Exit;
    S:=W.Tags.GetLower('service');
    if (S='parking_aisle') or (S='drive-through') or W.Tags.HasKey('incline') or
       W.Tags.HasKey('level') or W.Tags.HasKey('depth') or
       W.Tags.HasKeyValue('location','underground') or W.Tags.HasKey('covered') or
       W.Tags.HasKey('maxheight') or W.Tags.HasKey('maxheight:physical') then Exit;
    S:=W.Tags.Get('layer');
    if (S<>'') and (S<>'0') and (S<>'-1') then Exit;
    ToWall:=0;
    while (ToWall<N) and (Building.NodeRefs[ToWall]<>W.NodeRefs[1]) do Inc(ToWall);
    if (ToWall=N) or (ToWall=FromWall) then Exit;
    if not SurfaceEnd(Roads,W.NodeRefs[0],W) or not SurfaceEnd(Roads,W.NodeRefs[1],W) then Exit;
    A:=AtWall(FromWall);B:=AtWall(ToWall);L:=(B-A).Length;
    if (L<3) or (L>30) then Exit;
    Width:=TRoadBuilder.ParseRoadParams(W.Tags).Width;
    if (Width<2.4) or (Width>5) then Exit;
    { Bisect the two facade normals for slightly skew node pairs. Both
      jambs must still hit their wall and the interior must remain solid.
      ProjectArchitecturePassages validates the full footprint and holes. }
    Dir:=(B-A)/L;T0:=WallNormal(FromWall,Dir);T1:=WallNormal(ToWall,Dir);
    if (TVector3.DotProduct(Dir,T0)<0.99) or (TVector3.DotProduct(Dir,T1)<0.99) then Exit;
    Mid:=(A+B)*0.5;
    Dir:=(T0+T1).Normalize;
    if (Mid-Dir*(L*0.5)-A).Length>0.24 then Exit;
    A:=Mid-Dir*(L*0.5);B:=Mid+Dir*(L*0.5);
    P:=Default(TArchitecturePassage);
    P.SourceWay:=W.Id;P.Through:=True;
    P.Start:=Projection.Unproject(A.X,A.Z);P.Finish:=Projection.Unproject(B.X,B.Z);
    P.Width:=Width;P.Height:=3.6;P.Roughness:=0.9;
    P.WallColor:=$bdb7a7;P.FloorColor:=$77766e;
    Result:=True
  end;
begin
  Result:=nil;
  if (Building=nil) or (Roads=nil) or (Dataset=nil) or (Projection=nil) then Exit;
  N:=High(Building.NodeRefs);
  if (N<4) or (Building.NodeRefs[0]<>Building.NodeRefs[N]) then Exit;
  Kind:=Building.Tags.GetLower('building');
  if (Kind<>'apartments') and (Kind<>'residential') and (Kind<>'office') and
     (Kind<>'commercial') and (Kind<>'retail') and (Kind<>'hotel') and
     not ((Kind='yes') and (StrToIntDef(Building.Tags.Get('building:levels'),0)>=2)
       and not Building.Tags.HasKey('parking')) then Exit;
  for I:=0 to N-1 do
    if Roads.AdjOf(Building.NodeRefs[I],Links) then for A in Links do
      if (A.Pos=0) and Candidate(A.Way,I) then begin
        K:=Length(Result);SetLength(Result,K+1);Result[K]:=P
      end;
  if Length(Result)=0 then Exit;
  ProjectArchitecturePassages(Result,Projection,Outer,Holes);
  { Reject overlapping candidates, independent of adjacency traversal. }
  for I:=0 to High(Result) do for J:=0 to I-1 do
    if PassageOverlap(Result[I],Result[J]) then Exit(nil)
end;

function PassageBays(const Passages:TArchitecturePassages;const A,B:TVector3;
  TilesU:Single;out Clear:TPassageMask;out Top:Single):Boolean;
var Dir,Normal:TVector3;Len:Single;I:Integer;Needed:Boolean;
  procedure Reserve(const Point:TVector3;Height:Single);
  var Delta:TVector3;X,Half:Single;L,R,K:Integer;
  begin
    Delta:=Point-A;
    if Abs(TVector3.DotProduct(Normal,Delta))>0.14 then Exit;
    X:=TVector3.DotProduct(Dir,Delta);
    Half:=Passages[I].Width*0.5+0.14;
    if (X+Half<=0) or (X-Half>=Len) then Exit;
    if not Needed then SetLength(Clear,Ceil(TilesU));
    L:=Max(0,Floor((X-Half)*TilesU/Len));
    R:=Min(High(Clear),Ceil((X+Half)*TilesU/Len)-1);
    for K:=L to R do Clear[K]:=True;
    Top:=Max(Top,Height);Needed:=True
  end;
begin
  Clear:=nil;Top:=0;Result:=False;
  if (Length(Passages)=0) or (TilesU<=0) or (TilesU>4096) then Exit;
  Dir:=B-A;Len:=Dir.Length;if Len<0.01 then Exit;
  Dir/=Len;Normal:=Vector3(Dir.Z,0,-Dir.X);
  Needed:=False;
  for I:=0 to High(Passages) do if Passages[I].SourceWay>0 then begin
    Reserve(Passages[I].A,Passages[I].Height);
    Reserve(Passages[I].B,Passages[I].Height)
  end;
  Result:=Needed
end;

function EmitThroughWall(const Passages:TArchitecturePassages;Mesh:TMesh;
  const A,B,NA,NB:TVector3;Eave,TilesU,TilesV:Single;Style:Byte):Boolean;
{ Lay out whole window bays before clipping the wall. Keep upper floors
  and neighbouring bays on their original facade grid. A wall split by
  a portal node may own just the left or right half of the opening. }
var StopV,U0,U1,Top:Single;
  I,J:Integer;Clear:TPassageMask;
  procedure Panel(Left,Right,LowV,HighV:Single;Blank:Boolean);
  var K:Integer;P,Q,N0,N1:TVector3;L,R,Shift:Single;
  begin
    if (Right<=Left) or (HighV<=LowV) then Exit;
    L:=Left/TilesU;R:=Right/TilesU;
    P:=A+(B-A)*L;Q:=A+(B-A)*R;
    N0:=(NA+(NB-NA)*L).Normalize;N1:=(NA+(NB-NA)*R).Normalize;
    P.Y:=A.Y+(Eave-A.Y)*LowV/TilesV;Q.Y:=P.Y;
    Shift:=Style*FRONT_U_STRIDE;
    K:=Mesh.AddVertex(P,N0,Vector2(Left-Shift,LowV));
    Mesh.AddVertex(Q,N1,Vector2(Right-Shift,LowV));
    P.Y:=A.Y+(Eave-A.Y)*HighV/TilesV;Q.Y:=P.Y;
    if Blank then HighV:=0;
    Mesh.AddVertex(Q,N1,Vector2(Right-Shift,HighV));
    Mesh.AddVertex(P,N0,Vector2(Left-Shift,HighV));
    Mesh.AddQuad(K,K+1,K+2,K+3)
  end;
begin
  Result:=False;
  if (Length(Passages)=0) or (TilesV<=0) or (TilesU<=0) or
     (TilesU>4096) or (Eave<=A.Y) then Exit;
  if not PassageBays(Passages,A,B,TilesU,Clear,Top) then Exit;
  StopV:=Min(TilesV,Max(1,Ceil(Top*TilesV/(Eave-A.Y)-0.12)));
  I:=0;
  while I<Length(Clear) do begin
    J:=I+1;while (J<Length(Clear)) and (Clear[J]=Clear[I]) do Inc(J);
    U0:=I;U1:=Min(J,TilesU);
    if Clear[I] then begin
      Panel(U0,U1,0,StopV,True);
      Panel(U0,U1,StopV,TilesV,False)
    end else Panel(U0,U1,0,TilesV,False);
    I:=J
  end;
  Result:=True
end;

end.

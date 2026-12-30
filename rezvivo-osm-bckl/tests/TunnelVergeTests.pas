program TunnelVergeTests;
{$mode objfpc}{$H+}
uses SysUtils, Math, CastleVectors, Osm3dGeomMesh, Osm3dGroundComposite,
  Osm3dGroundSurfaceQuery, Osm3dLandmarkMesh, Osm3dLandmarks, Osm3dTunnelVerges,
  Osm3dTunnelArchitecture, Osm3dRoadSurface;

var Checks:Integer;
procedure Check(Value:Boolean;const Why:string);
begin
  Inc(Checks);if not Value then raise Exception.Create(Why);
end;

procedure Cut(Side:Integer;Gap,StreetY:Single;Interrupt:Integer;Valid:Boolean);
var G:TGroundCompositeMesh;Q:TGroundSurfaceQuery;M:TMesh;Writer:TPlacedMesh;
    A,B:TUpperVerge;Ways:TUpperWays;Normal:TVector3;

  procedure Road(X0,X1,H:Single;Mat:Integer;Owner:Int64);
  var I:Integer;
    procedure Point(X,Z:Single);
    var V:TMeshVertex;
    begin
      V:=Default(TMeshVertex);V.Position:=Vector3(X*Side,H,Z);
      V.Normal:=Vector3(0,1,0);V.OsmId:=Owner;G.AppendVertex(V,Mat);
    end;
  begin
    I:=G.VertexCount;
    Point(X0,-4);Point(X0,4);Point(X1,-4);Point(X1,4);
    G.AppendTriangle(I,I+1,I+2);G.AppendTriangle(I+2,I+1,I+3);
  end;

begin
  G:=TGroundCompositeMesh.Create;Q:=nil;M:=TMesh.Create;
  try
    G.ReserveForSlice(12,6);
    Ways:=LookupTunnelUpperWays(23387882);
    Check(Length(Ways)>0,'upper street catalogue');
    Normal:=Vector3(Side,0,0);
    Road(-5,Gap,100,0,0);
    Road(Gap,Gap+7,StreetY,GROUND_MAT_ROAD_MAJOR,1316798653);
    if Interrupt>0 then Road(1.0,1.8,100.8,Interrupt,64);
    G.TrimArrays;Q:=TGroundSurfaceQuery.Create(G);
    A:=UpperVerge(Q,Ways,Vector3(0,106,0),Normal,100);
    B:=UpperVerge(Q,Ways,Vector3(0,106,2),Normal,100);
    Check((A.Valid=Valid) and (B.Valid=Valid),'upper level, distance or obstacle filter');
    Check(not UpperVerge(Q,[64],Vector3(0,106,0),Normal,100).Valid,'unlisted carriageway');
    Check(not UpperVerge(nil,Ways,Vector3(0,106,0),Normal,100).Valid,'no pavement index');
    Writer.Init(M,Vector3(0,100,0),Normal);
    EmitUpperVerge(Writer,A,B);
    if Valid then begin
      Check(Abs(A.Kerb.X*Side-Gap)<0.02,'kerb not at the asphalt edge');
      Check((Abs(A.Kerb.Y-StreetY-0.12)<0.01) and (A.Back.Y>A.Kerb.Y),'crossfall');
      Check(M.TriangleCount=4,'missing pavement or kerb face');
      B.Kerb.Y:=B.Kerb.Y+2;EmitUpperVerge(Writer,A,B);
      Check(M.TriangleCount=4,'spanned incompatible heights');
    end else Check(M.TriangleCount=0,'closed an excluded gap');
    Check(G.TriangleCount=4+2*Ord(Interrupt>0),'edited driving surface');
  finally M.Free;Q.Free;G.Free end;
end;

{ An upper roadway widens at a square corner, or a footway interrupts
  the verge. Integrate the visible horizontal area in the actual mesh.
  A diagonal shortcut into the road fails the corner clearance check. }
procedure Corner(Side,Kind:Integer;Reverse:Boolean);
var G:TGroundCompositeMesh;Q:TGroundSurfaceQuery;M:TMesh;Writer:TPlacedMesh;
    A,B:TUpperVerge;Ways:TUpperWays;Normal,L,R,P,U,V:TVector3;
    I:Integer;Goal,Area,D:Double;
  procedure Rect(X0,X1,Z0,Z1,H:Single;Mat:Integer;Owner:Int64);
  var J:Integer;
    procedure Point(X,Z:Single);
    var CV:TMeshVertex;
    begin
      CV:=Default(TMeshVertex);CV.Position:=Vector3(X*Side,H,Z);
      CV.Normal:=Vector3(0,1,0);CV.OsmId:=Owner;G.AppendVertex(CV,Mat)
    end;
  begin
    J:=G.VertexCount;
    Point(X0,Z0);Point(X0,Z1);Point(X1,Z0);Point(X1,Z1);
    G.AppendTriangle(J,J+1,J+2);G.AppendTriangle(J+2,J+1,J+3)
  end;
  procedure ReturnEdge;
  var J:Integer;
    procedure Point(X,Z:Single);
    var CV:TMeshVertex;
    begin
      CV:=Default(TMeshVertex);CV.Position:=Vector3(X*Side,105.9,Z);
      CV.Normal:=Vector3(0,1,0);CV.OsmId:=180066461;
      G.AppendVertex(CV,GROUND_MAT_ROAD_MAJOR)
    end;
  begin
    J:=G.VertexCount;
    Point(3.2,1.9);Point(1.5,2.0);Point(12,1.9);Point(12,2.0);
    G.AppendTriangle(J,J+1,J+2);G.AppendTriangle(J+2,J+1,J+3)
  end;
  function At(K:Integer):TVector3;
  begin
    Result:=M.VertexAt[M.IndexAt[I*3+K]].Position;
    Result.X:=Result.X*Side;
    Check(Result.X<=3.23,'slab extends over road');
    if (Kind in [0,1]) and (Result.Z>1.96) then begin
      if Kind=0 then Check(Result.X<1.53,'cut across return')
      else Check(Result.X<0.08,'crossed wall contact')
    end
  end;
begin
  G:=TGroundCompositeMesh.Create;Q:=nil;M:=TMesh.Create;
  try
    G.ReserveForSlice(16,8);
    Ways:=LookupTunnelUpperWays(23387882);
    Normal:=Vector3(Side,0,0);
    Rect(-1,10,-1,6,100,0,0);
    Rect(3.2,12,-1,1.9,105.9,GROUND_MAT_ROAD_MAJOR,1316798653);
    case Kind of
      0:begin
        Rect(1.5,12,1.9,6,105.9,GROUND_MAT_ROAD_MAJOR,180066461);
        Goal:=1.9*3.224+3.1*1.524
      end;
      1:begin
        Rect(0,12,1.9,6,105.9,GROUND_MAT_ROAD_MAJOR,180066461);
        Goal:=1.9*3.224
      end;
      3:begin
        ReturnEdge;
        Rect(1.5,12,2,6,105.9,GROUND_MAT_ROAD_MAJOR,180066461);
        Goal:=1.95*3.224+3.05*1.524
      end;
      else begin
        Rect(3.2,12,1.9,6,105.9,GROUND_MAT_ROAD_MAJOR,1316798653);
        Rect(0.5,1.5,2,3,101.1,GROUND_MAT_ROAD_FOOTWAY,23);
        Goal:=4*3.224
      end
    end;
    G.TrimArrays;Q:=TGroundSurfaceQuery.Create(G);
    L:=Vector3(0,106,0);R:=Vector3(0,106,5);
    A:=UpperVerge(Q,Ways,L,Normal,100);
    B:=UpperVerge(Q,Ways,R,Normal,100);
    Writer.Init(M,Vector3(0,100,0),Normal);
    if Reverse then EmitVergeRun(Writer,Q,Ways,B,A)
    else EmitVergeRun(Writer,Q,Ways,A,B);
    Area:=0;
    for I:=0 to M.TriangleCount-1 do begin
      P:=At(0);U:=At(1)-P;V:=At(2)-P;
      D:=Abs(U.X*V.Z-V.X*U.Z)*0.5;
      if (D>1e-5) and (Kind=2) then
        Check(Abs(P.Z+(U.Z+V.Z)/3-2.5)>=0.49,'paved over footway');
      Area+=D
    end;
    Check(Abs(Area-Goal)<0.065,'uncovered corner '+FloatToStr(Area)+' vs '+FloatToStr(Goal));
    Check(M.TriangleCount<150,'corner subdivision not bounded')
  finally M.Free;Q.Free;G.Free end
end;


procedure WallOutlet;
var Cap,T:Single;
begin
  Check(RetainingWallProfile(0,106,108,100,Cap,T) and
    (Abs(Cap-106)<1e-4) and (T=1),'start at portal headwall');
  Check(RetainingWallProfile(62,106,103,101,Cap,T) and
    (Abs(Cap-103.38)<1e-4) and (T=1),'support a deep cut');
  Check(RetainingWallProfile(89,106,101.12,101,Cap,T) and
    (T>0) and (T<1),'taper the end of the ramp');
  Check(not RetainingWallProfile(94,106,101,101,Cap,T),'road at grade');
  Check(not RetainingWallProfile(99,106,100.8,101,Cap,T),'no exposed cap in grass');
  Check(not RetainingWallProfile(104,106,99,101,Cap,T),'road on fill');
  Check(not RetainingWallProfile(TUNNEL_WALL_RUN,106,107,101,Cap,T),'run limit');
end;

var Side,Test:Integer;
begin
  WallOutlet;
  Check(Length(LookupTunnelUpperWays(0))=0,'unknown tunnel');
  for Side:=-1 to 1 do if Side<>0 then begin
    for Test:=0 to 3 do begin Corner(Side,Test,False);Corner(Side,Test,True) end;
    for Test:=1 to 16 do Cut(Side,Test*0.52,105.9,0,True);
    Cut(Side,9.5,105,0,False);
    Cut(Side,3,101.5,0,False);
    Cut(Side,3,108,0,False);
    Cut(Side,3,106,GROUND_MAT_ROAD_FOOTWAY,False);
    Cut(Side,3,106,GROUND_MAT_WATER,False);
    Cut(Side,3,106,GROUND_MAT_ROAD_RAILWAY,False);
  end;
  Writeln('PASS TunnelVergeTests checks=',Checks);
end.

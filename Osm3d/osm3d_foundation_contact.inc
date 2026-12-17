{ Small-scale ambient contact between a solid foundation and the paving.
  The ground tessellation often has one vertex on the lawn and the other
  underneath the house. A signed value interpolates through zero at a wall
  even on these triangles. The road profile and width (zw) stay zero.
  Work only on this tile's immutable geometry, never on a mounted scene. }
procedure CalculateApron(Comp:TGroundCompositeMesh;Model:TTileModel;
  const TileOrigin,GeometryOffset:TVector3;EastScale:Single;var Coord:TRoadSurfaceFloats);
const Reach=8.0; MaxCells=256;
type
  TLink=record
    P:TVector3;
    Start,Next:Integer;
  end;
var
  Vertices:array of TLink;
  Heads:array of Integer;
  I,J,K,N,Width,Height,G,X,Z,FirstX,FirstZ,LastX,LastZ:Integer;
  Offset,P:TVector3;
  MinX,MinZ,MaxX,MaxZ,InvCell,Left,Right,LowZ,HighZ,BaseY,D:Single;

  function WallDistance(const Point:TVector3;const Ring:array of TVector3):Single;
  var A,B:TVector3; DX,DZ,VX,VZ,T,L2,Best:Single; Inside:Boolean; Edge:Integer;
  begin
    Inside:=False;Best:=Reach*Reach;
    A:=Ring[High(Ring)];A.X*=EastScale;
    for Edge:=0 to High(Ring) do begin
      B:=Ring[Edge];B.X*=EastScale;
      DX:=B.X-A.X;DZ:=B.Z-A.Z;
      VX:=Point.X-A.X;VZ:=Point.Z-A.Z;
      if (A.Z>Point.Z)<>(B.Z>Point.Z) then
        if VX<DX*VZ/DZ then Inside:=not Inside;
      L2:=DX*DX+DZ*DZ;
      if L2>0.000001 then begin
        T:=EnsureRange((VX*DX+VZ*DZ)/L2,0,1);
        Best:=Min(Best,Sqr(VX-DX*T)+Sqr(VZ-DZ*T));
      end;
      A:=B;
    end;
    Result:=Sqrt(Best);
    if Inside then Result:=-Result;
  end;

  function CellX(V:Single):Integer; inline;
  begin Result:=Floor((V-MinX)*InvCell) end;
  function CellZ(V:Single):Integer; inline;
  begin Result:=Floor((V-MinZ)*InvCell) end;

begin
  if (Model=nil) or (Length(Model.BuildingObstacles)=0) or (EastScale<=0) then Exit;
  { Subtract origins first. Both are equal on the normal worker path,
    keeping the corner distances precise even far from the map origin. }
  Offset:=GeometryOffset-TileOrigin;
  MinX:=1e30;MaxX:=-1e30;MinZ:=1e30;MaxZ:=-1e30;N:=0;
  for I:=0 to Comp.VertexCount-1 do
    if Comp.MatIdOf(I)=GROUND_MAT_PAVEMENT then begin
      if N=Length(Vertices) then SetLength(Vertices,Max(128,N*2));
      P:=Comp.PositionOf(I)+Offset;
      MinX:=Min(MinX,P.X);MaxX:=Max(MaxX,P.X);MinZ:=Min(MinZ,P.Z);MaxZ:=Max(MaxZ,P.Z);
      Vertices[N].P:=P;Vertices[N].Start:=I*4;
      Coord[I*4]:=Reach;Inc(N);
    end;
  if N=0 then Exit;
  { Bound the worker grid even for widely spaced points, and clip the
    obstacle bounds to it before converting to integer cell coordinates. }
  InvCell:=1/Max(12.0,Max(MaxX-MinX,MaxZ-MinZ)/MaxCells);
  Width:=CellX(MaxX)+1;Height:=CellZ(MaxZ)+1;
  SetLength(Heads,Width*Height);
  for I:=0 to N-1 do begin
    P:=Vertices[I].P;
    G:=CellZ(P.Z)*Width+CellX(P.X);
    Vertices[I].Next:=Heads[G];Heads[G]:=I+1;
  end;
  for I:=0 to High(Model.BuildingObstacles) do begin
    if Length(Model.BuildingObstacles[I].Footprint)<3 then Continue;
    Left:=1e30;Right:=-1e30;LowZ:=1e30;HighZ:=-1e30;
    for J:=0 to High(Model.BuildingObstacles[I].Footprint) do begin
      P:=Model.BuildingObstacles[I].Footprint[J];P.X*=EastScale;
      Left:=Min(Left,P.X);Right:=Max(Right,P.X);LowZ:=Min(LowZ,P.Z);HighZ:=Max(HighZ,P.Z);
    end;
    Left:=Max(MinX,Left-Reach);Right:=Min(MaxX,Right+Reach);
    LowZ:=Max(MinZ,LowZ-Reach);HighZ:=Min(MaxZ,HighZ+Reach);
    if (Right<Left) or (HighZ<LowZ) then Continue;
    FirstX:=CellX(Left);LastX:=CellX(Right);FirstZ:=CellZ(LowZ);LastZ:=CellZ(HighZ);
    BaseY:=Model.BuildingObstacles[I].BaseY;
    for Z:=FirstZ to LastZ do for X:=FirstX to LastX do begin
      K:=Heads[Z*Width+X];
      while K<>0 do begin
        J:=K-1;K:=Vertices[J].Next;P:=Vertices[J].P;
        if (P.X<Left) or (P.X>Right) or (P.Z<LowZ) or (P.Z>HighZ) or
           (P.Y>BaseY+0.35) or (P.Y<BaseY-6.0) then Continue;
        D:=WallDistance(P,Model.BuildingObstacles[I].Footprint);
        G:=Vertices[J].Start;
        if D<Coord[G] then begin Coord[G]:=D;Coord[G+1]:=1 end;
      end;
    end;
  end;
end;

unit Osm3dGaragePortals;

{$mode objfpc}{$H+}
{ A garage outline can run straight across the end of the covered
  driveway. Cut the facade by the actual sloping tube, retaining its
  upper storey and the adjoining walls in the original building tile. }
interface

uses Osm3dGeomBridges,Osm3dGeomBuildings,Osm3dGeomFences;

function OpenGaragePortals(const Specs:TBridgeSpecArray;
  var Buildings:TBuildingMeshes;const Fences:TFenceMeshes):Integer;

implementation

uses Math,CastleVectors,Osm3dGeomMesh,Osm3dGroundComposite,Osm3dTunnelClearance;

{ Only a rail mapped along this exact top edge belongs above the entrance.
  Include adjoining sections of the same straight wall to avoid dipping
  through a corner between two sampled fence posts. }
procedure SeatRail(const Fences:TFenceMeshes;const A,B:TVector3);
var DX,DZ,D:Double;I,J:Integer;M:TMesh;
  function OnWall(const P:TVector3):Boolean;inline;
  var Along:Double;
  begin
    Along:=(P.X-A.X)*DX+(P.Z-A.Z)*DZ;
    Result:=(Along>=-0.04) and (Along<=D+0.04) and
      (Abs((P.X-A.X)*DZ-(P.Z-A.Z)*DX)<0.04)
  end;
  procedure RaisePost(U,V:Integer);
  var P,Q:TVector3;
  begin
    P:=M.VertexAt[U].Position;
    if (P.Y>=A.Y) or (P.Y<A.Y-4) then Exit;
    Q:=M.VertexAt[V].Position;
    if (Q.X<>P.X) or (Q.Z<>P.Z) or (Q.Y<=P.Y) then Exit;
    Q.Y+=A.Y-P.Y;P.Y:=A.Y;M.SetVertexPosition(U,P);M.SetVertexPosition(V,Q)
  end;
begin
  DX:=B.X-A.X;DZ:=B.Z-A.Z;D:=Hypot(DX,DZ);
  if D<1 then Exit;
  DX:=DX/D;DZ:=DZ/D;
  for I:=0 to High(Fences.TileAnchors) do with Fences.TileAnchors[I] do begin
    if (Material<0) or (Material>High(Fences.Fences)) or
       (Material in [Ord(fmConcrete),Ord(fmStone)]) then Continue;
    M:=Fences.Fences[Material];
    if (M=nil) or (VertStart<0) or (VertEnd>M.VertexCount) then Continue;
    J:=VertStart;
    while J+3<VertEnd do begin
      if OnWall(M.VertexAt[J].Position) and OnWall(M.VertexAt[J+1].Position) then begin
        RaisePost(J,J+3);RaisePost(J+1,J+2)
      end;
      Inc(J,4)
    end
  end
end;

{ Reuse the same volume clipper as the road. It keeps the original
  vertices first and appends the UV-interpolated intersection vertices.
  Replace just this range. The enclosing palette mesh may be shared by
  many other walls, whose independent roof ranges must not move. }
procedure InstallWall(M:TMesh;Patch:TGroundCompositeMesh;
  var Anchors:TBuildingTileAnchorArray;Index:Integer);
var A:TBuildingTileAnchor;V,NV:TMeshVertexArray;T,NT:TMeshIndexArray;
    I,S,Shift,Extra,Original:Integer;
begin
  A:=Anchors[Index];V:=M.Vertices;T:=M.Indices;
  Original:=A.WallsVertEnd-A.WallsVertStart;
  Extra:=Patch.VertexCount-Original;
  Shift:=Patch.TriangleCount-(A.WallsTriEnd-A.WallsTriStart);
  SetLength(NV,Length(V)+Extra);SetLength(NT,Length(T)+3*Shift);
  if A.WallsVertEnd>0 then Move(V[0],NV[0],SizeOf(TMeshVertex)*A.WallsVertEnd);
  if Length(V)>A.WallsVertEnd then Move(V[A.WallsVertEnd],NV[A.WallsVertEnd+Extra],
    SizeOf(TMeshVertex)*(Length(V)-A.WallsVertEnd));
  for I:=Original to Patch.VertexCount-1 do with NV[A.WallsVertStart+I] do begin
    Position:=Patch.PositionOf(I);Normal:=Patch.NormalOf(I);
    UV:=Patch.UVOf(I);OsmId:=Patch.OsmIdOf(I)
  end;
  S:=A.WallsTriStart*3;
  if S>0 then Move(T[0],NT[0],S*SizeOf(Cardinal));
  for I:=0 to 3*Patch.TriangleCount-1 do NT[S+I]:=A.WallsVertStart+Patch.Indices[I];
  for I:=3*A.WallsTriEnd to High(T) do NT[I+3*Shift]:=T[I]+Extra;
  M.AdoptGeometry(NV,NT);
  Inc(Anchors[Index].WallsVertEnd,Extra);Inc(Anchors[Index].WallsTriEnd,Shift);
  for I:=Index+1 to High(Anchors) do with Anchors[I] do if Palette=A.Palette then begin
    Inc(WallsTriStart,Shift);Inc(WallsTriEnd,Shift);
    Inc(WallsVertStart,Extra);Inc(WallsVertEnd,Extra)
  end
end;

function OpenGaragePortals(const Specs:TBridgeSpecArray;
  var Buildings:TBuildingMeshes;const Fences:TFenceMeshes):Integer;
var Drives:TBridgeSpecArray;Patch:TGroundCompositeMesh;M:TMesh;
    I,J,N,K:Integer;X0,X1,Z0,Z1:Single;P:TVector3;
  function NearPortal:Boolean;
  var S,E:Integer;
  begin
    for S:=0 to N-1 do with Drives[S] do for E:=0 to 1 do
      with Center[E*High(Center)] do if (X>=X0-Width) and (X<=X1+Width) and
        (Z>=Z0-Width) and (Z<=Z1+Width) then Exit(True);
    Result:=False
  end;
  procedure SupportTopRails(First,Limit:Integer);
  var T,U,S,E:Integer;A,B,C:TVector3;D,R:Double;
  begin
    for T:=First to Limit-1 do for U:=0 to 2 do begin
      A:=M.VertexAt[M.IndexAt[T*3+U]].Position;
      B:=M.VertexAt[M.IndexAt[T*3+(U+1) mod 3]].Position;
      C:=M.VertexAt[M.IndexAt[T*3+(U+2) mod 3]].Position;
      if (Abs(A.Y-B.Y)>0.02) or (A.Y-C.Y<1.6) then Continue;
      D:=Hypot(B.X-A.X,B.Z-A.Z);if D<1 then Continue;
      for S:=0 to N-1 do with Drives[S] do for E:=0 to 1 do
        with Center[E*High(Center)] do begin
          R:=A.Y-CenterY[E*High(Center)]-TunnelHeadroom;
          if (R<0) or (R>1.5) then Continue;
          if (Abs((X-A.X)*(B.Z-A.Z)-(Z-A.Z)*(B.X-A.X))>3*D) or
            ((X-A.X)*(B.X-A.X)+(Z-A.Z)*(B.Z-A.Z)<0) or
            ((X-B.X)*(A.X-B.X)+(Z-B.Z)*(A.Z-B.Z)<0) then Continue;
          SeatRail(Fences,A,B)
        end
    end
  end;
begin
  Result:=0;N:=0;
  for I:=0 to High(Specs) do if (Specs[I].TunnelHeadroom>0) and
      (Length(Specs[I].Center)>=2) and (Length(Specs[I].Center)=Length(Specs[I].CenterY)) then begin
    SetLength(Drives,N+1);Drives[N]:=Specs[I];Inc(N)
  end;
  if N=0 then Exit;
  for I:=0 to High(Buildings.TileAnchors) do with Buildings.TileAnchors[I] do begin
    if not Garage or (WallsTriEnd<=WallsTriStart) or (WallsVertEnd<=WallsVertStart) or
       (Palette<0) or (Palette>=BUILDING_PALETTE_SIZE) then Continue;
    M:=Buildings.Walls[Palette];
    if (M=nil) or (WallsVertStart<0) or (WallsTriStart<0) or
       (WallsVertEnd>M.VertexCount) or (WallsTriEnd>M.TriangleCount) then Continue;
    X0:=1e20;Z0:=X0;X1:=-X0;Z1:=X1;
    for J:=WallsVertStart to WallsVertEnd-1 do begin
      P:=M.VertexAt[J].Position;
      X0:=Min(X0,P.X);X1:=Max(X1,P.X);Z0:=Min(Z0,P.Z);Z1:=Max(Z1,P.Z)
    end;
    if not NearPortal then Continue;
    Patch:=TGroundCompositeMesh.Create;
    try
      Patch.ReserveForSlice(WallsVertEnd-WallsVertStart,WallsTriEnd-WallsTriStart);
      for J:=WallsVertStart to WallsVertEnd-1 do
        Patch.AppendVertex(M.VertexAt[J],GROUND_MAT_PAVEMENT);
      for J:=WallsTriStart to WallsTriEnd-1 do begin
        K:=3*J;
        Patch.AppendTriangle(M.IndexAt[K]-WallsVertStart,M.IndexAt[K+1]-WallsVertStart,
          M.IndexAt[K+2]-WallsVertStart)
      end;
      if ClearTunnelRoads(Drives,Patch,0)=0 then Continue;
      SupportTopRails(WallsTriStart,WallsTriEnd);
      InstallWall(M,Patch,Buildings.TileAnchors,I);Inc(Result)
    finally Patch.Free end
  end
end;

end.

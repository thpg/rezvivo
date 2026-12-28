unit Osm3dTunnelClearance;
{$mode objfpc}{$H+}

{ Clip the original terrain against the actual tube, before its road is
  emitted. Horizontally the cut follows the same mitred edges as the walls
  and the deck. Vertically it follows the grade. A triangle may cross the
  whole entrance with its centroid outside. Keep every exterior portion,
  including its UV, surface ownership and source tile. }
interface

uses Osm3dGeoMath,Osm3dGeomBridges,Osm3dGroundComposite;

const TunnelLiningM=0.16;

procedure TunnelEdges(const S:TBridgeSpec;out L,R:TXZArray);
function ClearTunnelRoads(const Specs:TBridgeSpecArray;
  Mesh:TGroundCompositeMesh;Headroom:Single;WalkCut:Boolean=False):Integer;

implementation

uses Math,CastleVectors,Osm3dGeomMesh,Osm3dGenerationProgress;

procedure TunnelEdges(const S:TBridgeSpec;out L,R:TXZArray);
var I:Integer;
begin
  if Length(S.Sections)=Length(S.Center) then begin
    SetLength(L,Length(S.Center));SetLength(R,Length(S.Center));
    for I:=0 to High(S.Sections) do begin
      R[I]:=S.Sections[I].Positive;L[I]:=S.Sections[I].Negative
    end
  end else begin
    OffsetPolyline(S.Center,-0.5*S.Width,L);
    OffsetPolyline(S.Center, 0.5*S.Width,R)
  end
end;

type
  TPlane=record X,Y,Z,D:Double end;
  TTube=record
    Side:array[0..5] of TPlane;
    MinX,MinZ,MaxX,MaxZ,Bottom,Top:Single;
    Lip:Boolean
  end;
  TPoint=record V:TMeshVertex;Id:Integer end;
  { A convex triangle clipped by six half spaces has at most nine edges. }
  TPoly=record P:array[0..11] of TPoint;N:Integer end;

function Value(const P:TVector3;const H:TPlane):Double;inline;
begin
  Result:=P.X*H.X+P.Y*H.Y+P.Z*H.Z+H.D
end;

procedure Split(const Source:TPoly;const H:TPlane;out Inner,Outer:TPoly);
var I,J:Integer;A,B:Double;U:Single;M:TPoint;
  procedure Push(var Dest:TPoly;const Point:TPoint);inline;
  begin
    Dest.P[Dest.N]:=Point;Inc(Dest.N)
  end;
begin
  Inner.N:=0;Outer.N:=0;
  J:=Source.N-1;A:=Value(Source.P[J].V.Position,H);
  if Abs(A)<0.0004 then A:=0;
  for I:=0 to Source.N-1 do begin
    B:=Value(Source.P[I].V.Position,H);
    if Abs(B)<0.0004 then B:=0;
    if A*B<0 then begin
      U:=A/(A-B);
      M:=Source.P[J];M.Id:=-1;
      with M.V do begin
        Position:=Position+(Source.P[I].V.Position-Position)*U;
        Normal:=(Normal+(Source.P[I].V.Normal-Normal)*U).Normalize;
        UV:=UV+(Source.P[I].V.UV-UV)*U
      end;
      Push(Inner,M);Push(Outer,M)
    end;
    if B>=0 then Push(Inner,Source.P[I]);
    if B<=0 then Push(Outer,Source.P[I]);
    J:=I;A:=B
  end
end;

function Subtract(M:TGroundCompositeMesh;Tri:Integer;const Tube:TTube):Boolean;
var I,J:Integer;Input,Inside:TPoly;Pieces:array[0..5] of TPoly;
    Plane:TPlane;Key:Int64;Mat:TGroundMaterialId;A,B,C:TVector3;
  procedure Emit(var Part:TPoly);
  var K:Integer;
  begin
    if Part.N<3 then Exit;
    for K:=0 to Part.N-1 do with Part.P[K] do
      if Id<0 then Id:=M.AppendVertex(V,Mat);
    A:=Part.P[0].V.Position;
    for K:=2 to Part.N-1 do begin
      B:=Part.P[K-1].V.Position;C:=Part.P[K].V.Position;
      if TVector3.CrossProduct(B-A,C-A).LengthSqr>1e-12 then
        M.AppendTriangle(Part.P[0].Id,Part.P[K-1].Id,Part.P[K].Id,Key)
    end
  end;
begin
  Result:=False;
  Input.N:=3;Mat:=M.MatIdOf(M.Indices[3*Tri]);
  for I:=0 to 2 do with Input.P[I] do begin
    Id:=M.Indices[Tri*3+I];V:=Default(TMeshVertex);
    V.Position:=M.PositionOf(Id);V.Normal:=M.NormalOf(Id);
    V.UV:=M.UVOf(Id);V.OsmId:=M.OsmIdOf(Id)
  end;
  for I:=0 to 5 do begin
    Plane:=Tube.Side[I];
    { At a portal the road and slab have a short overlap. Preserve the
      approach pavement up to their common section, including on a grade. }
    if (I=4) and Tube.Lip and (Mat in [GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE]) then
      Plane.D-=0.40;
    J:=0;
    while (J<Input.N) and (Value(Input.P[J].V.Position,Plane)<=0.0004) do Inc(J);
    if J=Input.N then Exit;
    Split(Input,Plane,Inside,Pieces[I]);
    if Inside.N<3 then Exit;
    Input:=Inside
  end;
  Key:=M.TriTileKeyOf(Tri);
  for I:=0 to 5 do Emit(Pieces[I]);
  Result:=True
end;

function ClearTunnelRoads(const Specs:TBridgeSpecArray;
  Mesh:TGroundCompositeMesh;Headroom:Single;WalkCut:Boolean):Integer;
type TRef=record Id,Next:Integer end;
var Tubes:array of TTube;First,NextTube:array of Integer;Refs:array of TRef;
    Keep:array of Boolean;
    L,R:TXZArray;A,B,C:TVector3;
    N,I,J,K,T,NT,Row,U,X,Z,W,H,Key,Before,Start,Best:Integer;
    MinX,MinZ,MaxX,MaxZ,X0,Z0,X1,Z1,Y0,Y1,CellSize:Single;
  function GX(V:Single):Integer;inline;
  begin Result:=EnsureRange(Floor((V-MinX)/CellSize),0,W-1) end;
  function GZ(V:Single):Integer;inline;
  begin Result:=EnsureRange(Floor((V-MinZ)/CellSize),0,H-1) end;

  procedure AddTube(const S:TBridgeSpec;Index:Integer);
  var P:array[0..3] of TXZ;D,DX,DZ,MX,MZ,Slope,Clear:Double;K0,K1:Integer;
  begin
    Clear:=Headroom;
    if not WalkCut and (S.TunnelHeadroom>0) then Clear:=S.TunnelHeadroom;
    P[0]:=R[Index];P[1]:=R[Index+1];P[2]:=L[Index+1];P[3]:=L[Index];
    DX:=S.Center[Index+1].X-S.Center[Index].X;
    DZ:=S.Center[Index+1].Z-S.Center[Index].Z;
    D:=Sqr(DX)+Sqr(DZ);if D<0.0001 then Exit;
    Slope:=(S.CenterY[Index+1]-S.CenterY[Index])/D;
    if N>=Length(Tubes) then SetLength(Tubes,2*N+16);
    with Tubes[N] do begin
      Lip:=((Index=0) and not S.TunnelJoint[0]) or
        ((Index=High(S.Center)-1) and not S.TunnelJoint[1]);
      MinX:=P[0].X;MaxX:=MinX;MinZ:=P[0].Z;MaxZ:=MinZ;
      Bottom:=Min(S.CenterY[Index],S.CenterY[Index+1])-0.18;
      Top:=Max(S.CenterY[Index],S.CenterY[Index+1])+Clear+0.12;
      MX:=(S.Center[Index].X+S.Center[Index+1].X)*0.5;
      MZ:=(S.Center[Index].Z+S.Center[Index+1].Z)*0.5;
      for K0:=0 to 3 do begin
        K1:=(K0+1) mod 4;
        MinX:=Min(MinX,P[K0].X);MaxX:=Max(MaxX,P[K0].X);
        MinZ:=Min(MinZ,P[K0].Z);MaxZ:=Max(MaxZ,P[K0].Z);
        with Side[K0] do begin
          X:=P[K0].Z-P[K1].Z;Z:=P[K1].X-P[K0].X;Y:=0;
          D:=Hypot(X,Z);if D<0.0001 then Exit;
          X:=X/D;Z:=Z/D;D:=-X*P[K0].X-Z*P[K0].Z;
          if MX*X+MZ*Z+D<0 then begin X:=-X;Z:=-Z;D:=-D end;
          { Clear the concrete lining as well as the road. Otherwise
            grass along the cut edge grows through the side wall. Do
            not extend the cut through the cap at either portal. }
          if not WalkCut and ((K0=0) or (K0=2)) then D+=TunnelLiningM
        end
      end;
      MinX-=TunnelLiningM;MinZ-=TunnelLiningM;
      MaxX+=TunnelLiningM;MaxZ+=TunnelLiningM;
      with Side[4] do begin
        X:=-Slope*DX;Z:=-Slope*DZ;Y:=1;
        D:=-X*S.Center[Index].X-Z*S.Center[Index].Z-S.CenterY[Index]+0.16
      end;
      with Side[5] do begin
        X:=-Side[4].X;Z:=-Side[4].Z;Y:=-1;D:=-Side[4].D+Clear+0.26
      end
    end;
    Inc(N)
  end;
begin
  Result:=0;
  if (Mesh=nil) or (Mesh.TriangleCount=0) or (Length(Specs)=0) then Exit;
  N:=0;
  for I:=0 to High(Specs) do begin
    if (Length(Specs[I].Center)<2) or
       (Length(Specs[I].Center)<>Length(Specs[I].CenterY)) then Continue;
    TunnelEdges(Specs[I],L,R);
    for J:=0 to High(L)-1 do AddTube(Specs[I],J)
  end;
  if N=0 then Exit;
  MinX:=Tubes[0].MinX;MinZ:=Tubes[0].MinZ;MaxX:=Tubes[0].MaxX;MaxZ:=Tubes[0].MaxZ;
  for I:=1 to N-1 do begin
    MinX:=Min(MinX,Tubes[I].MinX);MinZ:=Min(MinZ,Tubes[I].MinZ);
    MaxX:=Max(MaxX,Tubes[I].MaxX);MaxZ:=Max(MaxZ,Tubes[I].MaxZ)
  end;
  { Bucket the few tunnel spans, not the millions of terrain triangles. }
  CellSize:=Max(32.0,Max(MaxX-MinX,MaxZ-MinZ)/256);
  W:=Floor((MaxX-MinX)/CellSize)+1;H:=Floor((MaxZ-MinZ)/CellSize)+1;
  SetLength(First,W*H);K:=0;
  for I:=N-1 downto 0 do begin
    for Z:=GZ(Tubes[I].MinZ) to GZ(Tubes[I].MaxZ) do
      for X:=GX(Tubes[I].MinX) to GX(Tubes[I].MaxX) do begin
        if K=Length(Refs) then SetLength(Refs,2*K+64);
        Key:=Z*W+X;Refs[K].Next:=First[Key];Refs[K].Id:=I;
        Inc(K);First[Key]:=K
      end
  end;
  NT:=Mesh.TriangleCount;SetLength(Keep,NT);T:=0;
  while T<Mesh.TriangleCount do begin
    if (T and 65535)=0 then CheckGenerationCancelled;
    if T>=Length(Keep) then SetLength(Keep,T+4096);
    Keep[T]:=True;
    if WalkCut and (Mesh.MatIdOf(Mesh.Indices[3*T]) in
      [GROUND_MAT_WATER,GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
       GROUND_MAT_ROAD_RAILWAY]) then begin Inc(T);Continue end;
    if T<NT then Start:=0 else Start:=NextTube[T-NT];
    if Start<N then begin
      A:=Mesh.PositionOf(Mesh.Indices[3*T]);B:=Mesh.PositionOf(Mesh.Indices[3*T+1]);
      C:=Mesh.PositionOf(Mesh.Indices[3*T+2]);
      X0:=Min(A.X,Min(B.X,C.X));X1:=Max(A.X,Max(B.X,C.X));
      Z0:=Min(A.Z,Min(B.Z,C.Z));Z1:=Max(A.Z,Max(B.Z,C.Z));
      if (X0<=MaxX) and (X1>=MinX) and (Z0<=MaxZ) and (Z1>=MinZ) then begin
        Y0:=Min(A.Y,Min(B.Y,C.Y));Y1:=Max(A.Y,Max(B.Y,C.Y));
        while Start<N do begin
          Best:=N;
          for Z:=GZ(Z0) to GZ(Z1) do begin
            Row:=Z*W;
            for X:=GX(X0) to GX(X1) do begin
              U:=First[Row+X];
              while U>0 do begin
                I:=Refs[U-1].Id;if I>=Best then Break;
                U:=Refs[U-1].Next;
                if I<Start then Continue;
                with Tubes[I] do
                  if (Y0<Top) and (Y1>Bottom) and (X0<MaxX) and
                    (X1>MinX) and (Z0<MaxZ) and (Z1>MinZ) then Best:=I
              end
            end
          end;
          if Best=N then Break;
          Start:=Best+1;
          Before:=Mesh.TriangleCount;
          if not Subtract(Mesh,T,Tubes[Best]) then Continue;
          if Length(NextTube)<Mesh.TriangleCount-NT then
            SetLength(NextTube,2*(Mesh.TriangleCount-NT)+128);
          for I:=Before to Mesh.TriangleCount-1 do NextTube[I-NT]:=Start;
          Keep[T]:=False;Inc(Result);Break
        end
      end
    end;
    Inc(T)
  end;
  if Result>0 then Mesh.KeepTriangles(Keep)
end;
end.

unit Osm3dRtxGroundBatch;
{$mode objfpc}{$H+}{$pointermath on}
interface
uses CastleVectors;

type
  { Native scene upload ABI shared with ordinary casters and buildings. }
  TRtxMeshSurface=packed record Normal,Color,UV0,UV1,UV2:TVector4;end;
  TGroundPositions=^TVector3;
  TRtxGroundSource=record
    Positions:TGroundPositions;
    Indices:PInteger;
    Materials:PSingle;
    PointCount,IndexCount,MaterialCount:Integer;
  end;

{ Read from immutable, already triangulated ground indices. Pointers are
  borrowed only for this call. Resume at the next face and append into the
  same bounded upload buffer as preceding non-ground objects. }
procedure AppendRtxGround(const Source:TRtxGroundSource;const M:TMatrix4;
  const Colors:array of TVector4;var Cursor,VertexCount:Integer;
  var Vertices:array of TVector3;var Surfaces:array of TRtxMeshSurface;
  FaceLimit:Integer);

implementation
uses Math,Osm3dGroundComposite;

procedure AppendRtxGround(const Source:TRtxGroundSource;const M:TMatrix4;
  const Colors:array of TVector4;var Cursor,VertexCount:Integer;
  var Vertices:array of TVector3;var Surfaces:array of TRtxMeshSurface;
  FaceLimit:Integer);
var A,B,C,MatID,Slot,MaxFaces:Integer;P,Q,R,U,V,W,N:TVector3;
    Scale,Offset:TVector3;Aligned:Boolean;L:Single;

  function MapPoint(const Point:TVector3):TVector3;inline;
  begin
    if Aligned then begin
      Result.X:=Point.X*Scale.X+Offset.X;
      Result.Y:=Point.Y*Scale.Y+Offset.Y;
      Result.Z:=Point.Z*Scale.Z+Offset.Z
    end else Result:=M.MultPoint(Point)
  end;

  function Cross(const X,Y,Z:TVector3):TVector3;inline;
  var X1,Y1,Z1,X2,Y2,Z2:Single;
  begin
    X1:=X.X-Y.X;Y1:=X.Y-Y.Y;Z1:=X.Z-Y.Z;
    X2:=Z.X-Y.X;Y2:=Z.Y-Y.Y;Z2:=Z.Z-Y.Z;
    Result.X:=Y1*Z2-Z1*Y2;Result.Y:=Z1*X2-X1*Z2;Result.Z:=X1*Y2-Y1*X2
  end;

begin
  Slot:=VertexCount div 3;
  MaxFaces:=Min(Length(Vertices) div 3,Length(Surfaces));
  Aligned:=(M.Data[0,1]=0) and (M.Data[0,2]=0) and (M.Data[1,0]=0) and
    (M.Data[1,2]=0) and (M.Data[2,0]=0) and (M.Data[2,1]=0) and
    (M.Data[0,3]=0) and (M.Data[1,3]=0) and (M.Data[2,3]=0) and (M.Data[3,3]=1);
  Scale:=Vector3(M.Data[0,0],M.Data[1,1],M.Data[2,2]);
  Offset:=Vector3(M.Data[3,0],M.Data[3,1],M.Data[3,2]);
  while (Cursor<Source.IndexCount) and (FaceLimit>0) and (Slot<MaxFaces) do begin
    Dec(FaceLimit);
    if (Cursor+3>=Source.IndexCount) or (Source.Indices[Cursor+3]>=0) then begin
      { Unexpected polygon. As in the generic collector, resume only
        after a face separator, never in the middle of a polygon. }
      while (Cursor<Source.IndexCount) and (Source.Indices[Cursor]>=0) do Inc(Cursor);
      if Cursor<Source.IndexCount then Inc(Cursor);
      Continue
    end;
    A:=Source.Indices[Cursor];B:=Source.Indices[Cursor+1];C:=Source.Indices[Cursor+2];
    Inc(Cursor,4);
    if (A<0) or (B<0) or (C<0) or (A>=Source.PointCount) or
       (B>=Source.PointCount) or (C>=Source.PointCount) then Continue;
    MatID:=0;
    if A<Source.MaterialCount then MatID:=Round(Source.Materials[A]);
    if MatID=GROUND_MAT_WATER then Continue;
    P:=Source.Positions[A];Q:=Source.Positions[B];R:=Source.Positions[C];
    { Same local test as TTriangle3.IsValid. Keep the final normal in
      rebased world coordinates, including when a tile is rescaled. }
    N:=Cross(R,Q,P);
    if not (N.X*N.X+N.Y*N.Y+N.Z*N.Z>0) then Continue;
    U:=MapPoint(P);V:=MapPoint(Q);W:=MapPoint(R);
    N:=Cross(V,U,W);
    L:=Sqrt(N.X*N.X+N.Y*N.Y+N.Z*N.Z);
    if L<>0 then L:=1/L;
    Vertices[VertexCount]:=U;Vertices[VertexCount+1]:=V;Vertices[VertexCount+2]:=W;
    Surfaces[Slot]:=Default(TRtxMeshSurface);
    Surfaces[Slot].Normal:=Vector4(N.X*L,N.Y*L,N.Z*L,-1-MatID);
    if Length(Colors)>0 then Surfaces[Slot].Color:=Colors[EnsureRange(MatID,0,High(Colors))];
    Inc(Slot);Inc(VertexCount,3)
  end
end;
end.

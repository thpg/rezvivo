program RtxGroundBatchTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,CastleTriangles,Osm3dGroundComposite,Osm3dRtxGroundBatch;
var Count:Integer;
procedure Check(OK:Boolean;const Why:string);
begin Inc(Count);if not OK then raise Exception.Create(Why) end;

procedure Execute(const Transform:TMatrix4;WithMaterials:Boolean;Capacity:Integer);
const N=537;
var P,V:array of TVector3;M:array of Single;I:array of Integer;
    S:array of TRtxMeshSurface;C:array[0..GROUND_MAT_COUNT-1] of TVector4;
    Q:TRtxGroundSource;A,B,K,T,J,Face,Start,Cursor,Used,Material:Integer;
    R:TTriangle3;Normal:TVector3;

  function Expected:Boolean;
  var J:Integer;
  begin
    while Face<N do begin
      A:=Face*4;Inc(Face);
      if WithMaterials then Material:=Round(M[I[A]]) else Material:=0;
      if Material=GROUND_MAT_WATER then Continue;
      for J:=0 to 2 do R.Data[J]:=P[I[A+J]];
      if not R.IsValid then Continue;
      for J:=0 to 2 do R.Data[J]:=Transform.MultPoint(P[I[A+J]]);
      Normal:=TVector3.CrossProduct(R.Data[1]-R.Data[0],R.Data[2]-R.Data[0]).Normalize;
      Exit(True)
    end;
    Result:=False
  end;

begin
  SetLength(P,N*3);SetLength(I,N*4);SetLength(M,N*3);
  SetLength(V,Capacity*3);SetLength(S,Capacity);
  for K:=0 to High(C) do C[K]:=Vector4(0.01*K,0.65,0.8,0);
  for K:=0 to N-1 do begin
    A:=3*K;
    P[A]:=Vector3(0.7*K,-0.05*K,K*1.56);
    P[A+1]:=P[A]+Vector3(0.5,0.5,1.3);
    P[A+2]:=P[A]+Vector3(0.2,K mod 8,0.3);
    if K mod 13=0 then P[A+2]:=P[A];
    M[A]:=K mod 38;
    for T:=0 to 2 do I[4*K+T]:=A+T;
    I[4*K+3]:=-1
  end;
  Q:=Default(TRtxGroundSource);Q.PointCount:=Length(P);Q.Positions:=@P[0];
  Q.IndexCount:=Length(I);Q.Indices:=@I[0];
  if WithMaterials then begin Q.MaterialCount:=Length(M);Q.Materials:=@M[0] end;
  Face:=0;Cursor:=0;Used:=0;
  { A partially filled batch shares its buffer with another material. }
  if Capacity>1 then begin Used:=3;S[0].Normal:=Vector4(1,2,3,4) end;
  B:=Used div 3;
  while Cursor<Length(I) do begin
    Start:=Cursor;
    AppendRtxGround(Q,Transform,C,Cursor,Used,V,S,17);
    Check((Cursor>Start) and (Cursor-Start<=4*17) and (Cursor mod 4=0),'resume position');
    Check((Used<=Length(V)) and (Used mod 3=0),'chunk capacity');
    if B=1 then Check(S[0].Normal.W=4,'prefix overwritten');
    for K:=B to Used div 3-1 do begin
      Check(Expected,'unexpected surface');
      for J:=0 to 2 do Check((V[K*3+J]-R.Data[J]).Length<1e-5,'position changed');
      Check((S[K].Normal-Vector4(Normal.X,Normal.Y,Normal.Z,-1-Material)).Length<1e-5,'normal/material');
      Check((S[K].Color-C[Min(Material,High(C))]).Length<1e-6,'color');
      Check((S[K].UV0.LengthSqr+S[K].UV1.LengthSqr+S[K].UV2.LengthSqr)=0,'stale UV');
      S[K].UV0:=C[2]
    end;
    B:=0;Used:=0
  end;
  Check(not Expected,'missing triangles')
end;

var T:TMatrix4;K:Integer;WithIds:Boolean;
begin
  Check(SizeOf(TRtxMeshSurface)=80,'surface ABI');
  for K:=0 to 2 do for WithIds:=False to True do begin
    T:=TMatrix4.Identity;
    T.Data[3,0]:=-1234.125;T.Data[3,1]:=14;T.Data[3,2]:=1795;
    if K>0 then begin T.Data[0,0]:=0.76;T.Data[1,1]:=2 end;
    if K>1 then begin T.Data[1,0]:=0.125;T.Data[0,2]:=0.125 end;
    Execute(T,WithIds,1);Execute(T,WithIds,31);
  end;
  Writeln('PASS ground scene upload, ',Count,' checks')
end.

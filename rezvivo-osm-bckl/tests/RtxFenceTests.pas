program RtxFenceTests;
{$mode objfpc}{$H+}
uses SysUtils,CastleFilesUtils,CastleVectors,X3DNodes,Osm3dGeomMesh,Osm3dGroundComposite,
  Osm3dFenceComposite,Osm3dRtxFence;

procedure Check(OK:Boolean;const Why:string);
begin if not OK then raise Exception.Create(Why) end;

procedure Panels;
var Mesh:TGroundCompositeMesh;Geo:TIndexedFaceSetNode;C:TRtxMaskPlanes;
    World:TMatrix4;Count,Skip,I:Integer;O: TVector3;
  procedure Panel(X:Single;M:Integer;Bad:Boolean);
  var P:TMeshVertex;A:Integer;
  begin
    P:=Default(TMeshVertex);P.Normal:=Vector3(0,0,1);
    P.Position:=Vector3(X,2,4);P.UV:=Vector2(-1.5,0);
    A:=Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X+3,2.4,4);P.UV:=Vector2(1.75,0);Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X+3,3.8,4);P.UV:=Vector2(1.75,1);Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X,3.4,4);P.UV:=Vector2(-1.5,1);Mesh.AppendVertex(P,M);
    Mesh.AppendTriangle(A,A+1,A+2);
    Mesh.AppendTriangle(A+Ord(Bad),A+2,A+3)
  end;
begin
  Check(SizeOf(TRtxMaskPlane)=64,'native layout');
  Mesh:=TGroundCompositeMesh.Create('test');
  try
    Mesh.ReserveForSlice(16,8);
    Panel(3,FENCE_MAT_METAL,False);Panel(4,FENCE_MAT_CHAINLINK,False);
    Panel(6,FENCE_MAT_CONCRETE,False);Panel(12,FENCE_MAT_METAL,True);
    Mesh.TrimArrays;
    Geo:=BuildCompositeIFS(Mesh,'fncUV','fncNormal',False,False);
    try
      World:=TMatrix4.Identity;
      World.Data[0,0]:=0;World.Data[2,2]:=0;World.Data[2,0]:=-1;World.Data[0,2]:=1;
      World.Data[3,0]:=18;World.Data[3,1]:=32;
      Count:=0;Skip:=0;
      for I:=0 to 199 do begin
        AppendFencePanels(Geo,World,1022,C,Count,Skip);
        Check((Count=2*I+2) and (Skip=Count),'non-panel or solid quad');
        with C[2*I] do begin
          O:=World.MultPoint(Vector3(3,2,4));
          Check((Origin.XYZ-O).Length<0.00001,'world position');
          Check((U.XYZ-Vector3(0,0.4,3)).Length<0.00001,'sloped edge');
          Check((V.XYZ-Vector3(0,1.4,0)).Length<0.00001,'vertical edge');
          Check((Spare.Z<0) and (Spare.X=-1.5) and (Spare.Y=0) and
             (U.W=3.25) and (V.W=1),'continuous UV and fixed plane flag');
          Check((Origin.W=1023) and (C[2*I+1].Origin.W=1022),'mask layer');
        end
      end
    finally Geo.Free end
  finally Mesh.Free end
end;
procedure Masks;
var A:array[0..65535]of Byte;I,J,N:Integer;
begin
  Check(not ReadFenceMask(-1,256,A),'invalid mask');
  Check(not ReadFenceMask(1,257,A),'destination length');
  for J:=0 to 1 do begin
    Check(ReadFenceMask(J,256,A),'missing fence alpha');
    N:=0;for I:=0 to High(A) do if A[I]>=128 then Inc(N);
    Check((N>Length(A) div 20) and (N<Length(A)*4 div 5),'solid or empty fence');
    WriteLn('mask ',J,' coverage ',N/Length(A):0:4)
  end
end;
begin
  ApplicationDataOverride:=IncludeTrailingPathDelimiter(GetCurrentDir)+'data/';
  Panels;Masks;WriteLn('RtxFenceTests passed')
end.

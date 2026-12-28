program CoastalRoadTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dGeomMesh,Osm3dGroundComposite,GameCoastalRoad;

procedure Check(OK:Boolean;const Why:string);
begin if not OK then raise Exception.Create(Why) end;

procedure RoadEnd(const Side,Height:Single;Surface:Integer;Expected:Boolean;Reverse:Boolean);
var Mesh:TGroundCompositeMesh;Data:TBeachDistances;I,K,Contacts:Integer;
    P:TMeshVertex;V:TVector3;
  procedure Quad(X,Y,Z:Single;M:Integer);
  var A:Integer;
  begin
    P:=Default(TMeshVertex);P.Normal:=Vector3(0,1,0);
    P.Position:=Vector3(X,Y,Z);A:=Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X,Y,Z+2);Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X+1,Y+0.125,Z+2);Mesh.AppendVertex(P,M);
    P.Position:=Vector3(X+1,Y+0.125,Z);Mesh.AppendVertex(P,M);
    if Reverse then begin
      Mesh.AppendTriangle(A,A+1,A+3);Mesh.AppendTriangle(A+1,A+2,A+3)
    end else begin
      Mesh.AppendTriangle(A,A+1,A+2);Mesh.AppendTriangle(A,A+2,A+3)
    end
  end;
begin
  Mesh:=TGroundCompositeMesh.Create('transitions');
  try
    Mesh.ReserveForSlice(160,80);
    for I:=-9 to -1 do Quad(I,I*0.125,0,Surface);
    for I:=0 to 8 do Quad(I,Height+I*0.125,Side,23);
    { Same section in plan as the contact, on an independent bridge. }
    K:=Mesh.VertexCount;
    Quad(-1,5,0,26);Quad(0,5.125,0,26);
    Mesh.TrimArrays;
    Contacts:=BeachDistances(Mesh,Data);
    Check(Contacts=Ord(Expected),'wrong edge count');
    if not Expected then begin Check(Length(Data)=0,'unnecessary stream');Exit end;
    Check(Length(Data)=Mesh.VertexCount,'misaligned stream');
    for I:=0 to K-1 do begin
      V:=Mesh.PositionOf(I);
      Check(Abs(Data[I]-Min(8.0,Abs(V.X)*Sqrt(1+Sqr(0.125))))<0.00001,'wrong road distance')
    end;
    for I:=K to High(Data) do Check(Data[I]=8,'sand on bridge')
  finally Mesh.Free end
end;
var M:Integer;R:Boolean;
begin
  for R:=False to True do begin
    for M:=24 to 27 do RoadEnd(0,0,M,True,R);
    RoadEnd(2,0,26,False,R);    { one shared vertex }
    RoadEnd(0,3,26,False,R);    { plan crossing }
    RoadEnd(0.2,0,26,False,R);  { near but detached }
    RoadEnd(0,0,3,False,R);     { ordinary sand }
    RoadEnd(0,0,28,False,R);    { footway }
    RoadEnd(0,0,30,False,R)     { rail }
  end;
  WriteLn('PASS coastal road contacts')
end.

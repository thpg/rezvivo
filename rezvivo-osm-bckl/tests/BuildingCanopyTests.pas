program BuildingCanopyTests;
{$mode objfpc}{$H+}

uses SysUtils,Math,CastleVectors,Osm3dOsmData,Osm3dGeomMesh,Osm3dOsmIndex,
  Osm3dGeoMath,Osm3dArchitecture,Osm3dArchitectureVoids,Osm3dBuildingCanopies,Osm3dServiceWall;

var Checks:Integer;

procedure Check(Valid:Boolean;const Message:string);
begin
  Inc(Checks);
  if not Valid then raise Exception.Create(Message)
end;

function Rectangle(X0,Z0,X1,Z1:Single):TArchitectureVoidRing;
begin
  Result:=nil;SetLength(Result,4);
  Result[0]:=Vector3(X0,0,Z0);Result[1]:=Vector3(X1,0,Z0);
  Result[2]:=Vector3(X1,0,Z1);Result[3]:=Vector3(X0,0,Z1)
end;

procedure Canopy(Fuel,Void,Street,Reverse:Boolean);
var
  DS:TOSMDataset;Proj:TLocalProjection;Roads:TOsmRoadIndex;
  W,R:TOSMWay;Roof,Walls:TMesh;
  Outline:TArchitectureVoidRing;Holes:TArchitectureVoidRings;Posts:TArchCasters;
  I,K,First,Count:Integer;
  A,B,C:TMeshVertex;N,V:TVector3;H,Area:Single;
  procedure Panel(X0,Z0,X1,Z1:Single);
  var F,J,K:Integer;P:TVector3;Ring:TArchitectureVoidRing;
  begin
    F:=Roof.VertexCount;
    Ring:=Rectangle(X0,Z0,X1,Z1);
    for K:=0 to 3 do begin
      P:=Ring[K];
      P.Y:=H;J:=Roof.AddVertex(P,Vector3(0,1,0),Vector2(0,0));
      Check(J>=F,'panel vertex')
    end;
    if Reverse then Roof.AddQuad(F,F+1,F+2,F+3)
    else Roof.AddQuad(F+3,F+2,F+1,F)
  end;
begin
  DS:=TOSMDataset.Create;Proj:=TLocalProjection.Create(TLatLon.Make(55,37));
  Roof:=TMesh.Create;Walls:=TMesh.Create;Roads:=nil;
  W:=TOSMWay.Create(177);
  try
    W.Tags.Add('building','roof');
    if Fuel then W.Tags.Add('amenity','fuel');
    if Street then begin
      DS.AddNode(TOSMNode.Create(1,Proj.Unproject(-38,0)));
      DS.AddNode(TOSMNode.Create(2,Proj.Unproject(38,0)));
      R:=TOSMWay.Create(9);R.Tags.Add('highway','service');
      R.Tags.Add('width','4');SetLength(R.NodeRefs,2);R.NodeRefs[0]:=1;R.NodeRefs[1]:=2;
      DS.AddWay(R);Roads:=TOsmRoadIndex.Build(DS,Proj)
    end;
    H:=100+DefaultCanopyHeight(Fuel,960,0);
    if Reverse then Outline:=Rectangle(16,-15,-16,15)
    else Outline:=Rectangle(-16,-15,16,15);
    { A roof already in this shard must not acquire another soffit. }
    Panel(32,32,36,36);First:=Roof.TriangleCount;
    Holes:=nil;Area:=960;
    if Void then begin
      SetLength(Holes,1);Holes[0]:=Rectangle(-6,-6,6,6);
      Panel(-16,-15,-6,15);Panel(6,-15,16,15);
      Panel(-6,-15,6,-6);Panel(-6,6,6,15);Area-=144
    end else Panel(-16,-15,16,15);
    Walls.CurrentOsmId:=W.Id;
    EmitCanopy(W,99.6,100,H,Outline,Holes,Vector2(0,0),Vector2(1,0),
      32,30,Roof,First,Walls,Roads,Posts);
    Check((Length(Posts)>=4) and (Length(Posts)<=12),'post count');
    for I:=0 to High(Posts) do with Posts[I] do begin
      Check(BlocksGround and (Abs(BaseY-99.6)<0.001) and
        (Abs(MaxY-H+CanopyDepth(Fuel))<0.001),'post height and obstacle');
      N:=(Corners[0]+Corners[2])*0.5;
      for K:=0 to 3 do begin
        V:=Corners[K];
        Check((Abs(V.X)<16) and (Abs(V.Z)<15),'outside roof');
        if Void then Check((Abs(V.X)>6) or (Abs(V.Z)>6),'post inside hole');
        if Street then Check(Abs(V.Z)>1.99,'post across lane')
      end;
      if Fuel and not (Street or Void) then Check(Abs(N.X-Corners[0].X)>1.4,'pump island');
      if not Fuel then Check(Abs(N.X-Corners[0].X)<0.28,'pump outside fuel station')
    end;
    Count:=0;
    for I:=0 to Walls.TriangleCount-1 do begin
      A:=Walls.VertexAt[Walls.Indices[3*I]];
      B:=Walls.VertexAt[Walls.Indices[3*I+1]];
      C:=Walls.VertexAt[Walls.Indices[3*I+2]];
      N:=TVector3.CrossProduct(B.Position-A.Position,C.Position-A.Position);
      Check(TVector3.DotProduct(N,A.Normal)>1e-6,'winding or degenerate triangle');
      Check((Abs(A.Position.X)<=16.01) and (Abs(A.Position.Z)<=15.01),'extraneous fascia');
      if (A.Normal.Y< -0.99) and (Abs(A.Position.Y-H+CanopyDepth(Fuel))<0.001) then begin
        Area+=N.Y*0.5;Inc(Count)
      end
    end;
    Check((Count=Roof.TriangleCount-First) and (Abs(Area)<0.001),'soffit outside clipped roof')
  finally
    Roads.Free;Roof.Free;Walls.Free;W.Free;DS.Free;Proj.Free
  end
end;

procedure Enclosure;
const Explicit:array[0..12] of string=('name','shop','amenity','building:use',
  'building:levels','height','building:material','windows','window','addr:housenumber',
  'building:part','roof:shape','rezvivo:architecture');
var I,J:Integer;W:TOSMWay;R,S:TArchitectureVoidRing;A,B:TVector3;
begin
  W:=TOSMWay.Create(3);
  try
    W.Tags.Add('building','yes');W.Tags.Add('source:geometry','survey');
    R:=Rectangle(-1,-1.5,2.4,1.5);
    for I:=0 to 3 do begin
      SetLength(S,4);
      for J:=0 to 3 do begin
        A:=R[(I+J) mod 4];
        S[J]:=Vector3(1222+0.8*A.X-0.6*A.Z,0,-1031+0.6*A.X+0.8*A.Z)
      end;
      Check(CompactEnclosure(W.Tags,S),'rectangular enclosure');
      B:=S[0];S[0]:=S[2];S[2]:=B;
      Check(CompactEnclosure(W.Tags,S),'reversed ring')
    end;
    SetLength(S,5);Move(R[0],S[0],4*SizeOf(TVector3));S[4]:=(R[3]+R[0])*0.5;
    Check(CompactEnclosure(W.Tags,S),'redundant vertex');
    S[4]:=(R[3]+R[1])*0.5;
    Check(not CompactEnclosure(W.Tags,S),'concave footprint');
    Check(not CompactEnclosure(W.Tags,Rectangle(0,0,4.7,4.6)),'ordinary cabin');
    Check(not CompactEnclosure(W.Tags,Rectangle(0,0,1.2,5.1)),'narrow wall');
    Check(not CompactEnclosure(W.Tags,Rectangle(0,0,6.1,2.4)),'elongated shed');
    Check(not CompactEnclosure(W.Tags,Rectangle(0,0,0,0)),'degenerate footprint')
  finally W.Free end;
  for I:=0 to High(Explicit) do begin
    W:=TOSMWay.Create(3);
    try
      W.Tags.Add('building','yes');W.Tags.Add(Explicit[I],'1');
      Check(not CompactEnclosure(W.Tags,R),'ignore explicit '+Explicit[I])
    finally W.Free end
  end;
  W:=TOSMWay.Create(4);
  try
    W.Tags.Add('building','house');
    Check(not CompactEnclosure(W.Tags,R),'small tagged house')
  finally W.Free end
end;

var I:Integer;
begin
  Enclosure;
  Check(Abs(DefaultCanopyHeight(True,200,0)-5.85)<0.001,'fuel height');
  Check(DefaultCanopyHeight(False,30,0)<DefaultCanopyHeight(False,960,0),'small shelter');
  Check(Abs(DefaultCanopyHeight(True,30,7)-CanopyDepth(True)-7)<0.001,'explicit clearance');
  for I:=0 to 15 do Canopy(Odd(I),Odd(I shr 1),Odd(I shr 2),Odd(I shr 3));
  WriteLn('BuildingCanopyTests PASS ',Checks)
end.

program FenceContactTests;
{$mode objfpc}{$H+}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, CastleVectors,
  Osm3dGeomMesh, Osm3dGroundComposite, Osm3dSceneMaterials, Osm3dTileX3D,
  Osm3dRoadsideFixtures, Osm3dFenceContacts;

procedure Check(OK:Boolean;const Msg:string);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure Wall(M:TMesh;Id:Int64; X,Y,W,H,Z:Single;Back:Boolean=False);
var I,A:Integer; P:TMeshVertex;
begin
  P:=Default(TMeshVertex);P.OsmId:=Id;
  if Back then P.Normal:=Vector3(0,0,-1) else P.Normal:=Vector3(0,0,1);
  A:=M.VertexCount;
  for I:=0 to 3 do begin
    P.Position:=Vector3(X+Ord(I in [1,2])*W,Y+Ord(I>=2)*H,Z);
    M.AddVertex(P);
  end;
  if Back then M.AddQuad(A,A+3,A+2,A+1)
  else M.AddQuad(A,A+1,A+2,A+3);
end;

procedure Portal(M:TMesh;Id:Int64; X:Single; Full:Boolean);
  procedure Side(AtX:Single);
  var I,A:Integer; P:TMeshVertex;
  begin
    P:=Default(TMeshVertex);P.OsmId:=Id;P.Normal:=Vector3(1,0,0);
    A:=M.VertexCount;
    for I:=0 to 3 do begin
      P.Position:=Vector3(AtX,-3+Ord(I>=2)*4,1+Ord(I in [1,2])*0.28);
      M.AddVertex(P);
    end;
    M.AddQuad(A,A+1,A+2,A+3);
  end;
var J:Integer;
begin
  for J:=0 to 1 do begin
    Wall(M,Id,X+J-1,0,1,1,1);
    Wall(M,Id,X+J-1,0,1,1,0.845,True);
  end;
  Side(X-1);
  if Full then Side(X+1);
end;

var
  Model:TTileModel;
  House,Rim,Rail,Stone,Target:TMesh;
  Mat:TTileMatIdArray;
  Mask:TTriangleMask;
  V:TMeshVertexArray;
  Idx:TMeshIndexArray;
  Index:TFenceContacts;
  I,Temp:Integer;
begin
  Model:=TTileModel.Create;
  try
    House:=TMesh.Create('wall');
    Model.AddMesh('wall',smkBuildingWall1,House,True);
    Wall(House,100,-6,0,12,0.6,0);
    Wall(House,100,-6,0.6,12,5,0);
    Wall(House,101,12,0,3,0.4,0);
    Wall(House,101,12,1,3,2,0);
    { The bounding box covers the rail, the sloping top does not. }
    Wall(House,102,17,0,3,3,0);
    House.SetVertexPosition(House.VertexCount-1,Vector3(17,0.75,0));
    Rim:=TMesh.Create('stairs');
    Wall(Rim,200,-6,-2,2,3,1);
    Wall(Rim,200,-6,-2,2,3,0.845,True);
    Wall(Rim,201,3,-2,2,3,1);
    Wall(Rim,202,3,-2,2,3,0.845,True);
    { Centre on an index-cell boundary. The returns and both lintel
      halves must be from this entrance, also after tile clipping. }
    Portal(Rim,203,20,True);
    Portal(Rim,204,30,False);
    { The tile's triangle ordering splits both sides of the parapet. }
    Idx:=Rim.Indices;
    for I:=3 to 5 do begin
      Temp:=Idx[I];Idx[I]:=Idx[I+3];Idx[I+3]:=Temp;
    end;
    SetLength(Mat,Rim.VertexCount);
    for I:=0 to High(Mat) do Mat[I]:=GROUND_MAT_PAVEMENT;
    Model.AddCompositeMesh('pavement',smkTerrain,Rim,Mat,True);
    Rail:=TMesh.Create('railing');
    Model.AddMesh('railing',smkFence2,Rail,False);
    Wall(Rail,1,-6,0.1,3,1.5,0,True);
    Wall(Rail,1,-3,0.1,3,1.5,0.15);
    Wall(Rail,1,5,0.1,2,1.5,0);
    Wall(Rail,1,12,0.1,3,1.5,0);
    Wall(Rail,1,17,0.1,3,1.5,0);
    Stone:=TMesh.Create('stone');
    Model.AddMesh('stone',smkFence5,Stone,False);
    Wall(Stone,2,-6,-2,2,4,0.998);
    Stone.SetVertexPosition(1,Vector3(-4,-2,1.009));
    Stone.SetVertexPosition(2,Vector3(-4,2,1.009));
    Wall(Stone,3,3,-2,2,4,0.998);
    Wall(Stone,4,-6,-2,2,4,1.12);
    Wall(Stone,5,18,-2,2,4,0.999);
    Wall(Stone,5,20,-2,2,4,1.001);
    Wall(Stone,6,18,-1,4,3,0.92);
    Wall(Stone,7,28,-1,4,3,1);
    Wall(Stone,8,14,-1,12,3,1);
    Wall(Stone,9,18,-1,4,3,1.1);
    Target:=TMesh.Create('copy');
    try
      Index:=TFenceContacts.Create(Model,True);
      try
        V:=Rail.Vertices;Idx:=Rail.Indices;
        SetLength(Mask,Rail.TriangleCount);
        Mask[7]:=True;
        Index.Resolve(V,Idx,Target,1,True,Mask);
        Check(Mask[0] and Mask[1],'embedded railing over separate ground floor and foundation');
        for I:=2 to 6 do Check(not Mask[I],'parallel, partial, or uncovered panel hidden');
        Check(Mask[7],'bridge mask overwritten');
        Check(not (Mask[8] or Mask[9]),'hidden above sloping wall');
        V:=Stone.Vertices;Idx:=Stone.Indices;
        for I:=0 to High(V) do Target.AddVertex(V[I]);
        Mask:=nil;
        Index.Resolve(V,Idx,Target,1,False,Mask);
        Check(Length(Mask)=Length(Idx) div 3,'missing mask for portal');
        for I:=0 to 5 do Check(not Mask[I],'standalone wall lost');
        for I:=6 to 11 do Check(Mask[I],'second wall across stair opening');
        for I:=12 to High(Mask) do
          Check(not Mask[I],'incomplete portal, long retainer or separate wall lost');
        for I:=0 to 3 do begin
          Check(Abs(Target.VertexAt[I].Position.Z-0.9225)<0.0001,'not seated in rim');
          if I in [1,2] then
            Check(Abs(Stone.VertexAt[I].Position.Z-1.009)<0.0001,'mutated far end')
          else Check(Abs(Stone.VertexAt[I].Position.Z-0.998)<0.0001,'mutated near end');
          Check(Target.VertexAt[I].Position.Y=V[I].Position.Y,'changed barrier height');
        end;
        for I:=4 to High(V) do
          if not (I in [24..27]) then
            Check(Target.VertexAt[I].Position.Z=V[I].Position.Z,'unrelated parapets changed');
      finally Index.Free end;
      Index:=TFenceContacts.Create(Model,False);
      try
        Mask:=nil;
        Index.Resolve(Rail.Vertices,Rail.Indices,Target,1,True,Mask);
        Check(Length(Mask)=0,'removed a railing with buildings turned off');
      finally Index.Free end;
    finally Target.Free end;
  finally Model.Free end;
  WriteLn('Fence contact tests passed');
end.

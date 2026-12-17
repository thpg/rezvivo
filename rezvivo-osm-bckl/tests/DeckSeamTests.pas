program DeckSeamTests;
{$mode objfpc}{$H+}
{ Synthetic checks run offline. Pass a cached Turya tile as the first
  argument for the measured Karpinsk regression. }
uses Math,SysUtils,CastleVectors,Osm3dDeckSeams,Osm3dGeomMesh,Osm3dTileX3D,
  Osm3dGroundComposite,Osm3dSceneMaterials,Osm3dGeoMath,Osm3dTileBinary;

const Bridge=67142936;Road=67142864;
var Checks:Integer;
procedure Check(Passed:Boolean;const Text:string);
begin Inc(Checks);if not Passed then raise Exception.Create(Text) end;

procedure CheckSynthetic(Sign:Integer;Connected,Legacy:Boolean);
var Tile:TTileModel;M:TMesh;R:TTileMeshRec;S:TTileRoadSeg;
    Ids:TTileMatIdArray;Water:TTileWaterScaleArray;V:TMeshVertexArray;
    Idx:TMeshIndexArray;A,B,C:TVector3;I,N:Integer;Area:Double;
  procedure Quad(Owner:Int64;X0,X1,H0,H1,Width:Single);
  var J,K:Integer;U:TMeshVertex;
  begin
    J:=M.VertexCount;
    U:=Default(TMeshVertex);U.OsmId:=Owner;U.Normal:=Vector3(0,1,0);
    for K:=0 to 3 do begin
      if K<2 then U.Position:=Vector3(Sign*X0,H0,0)
             else U.Position:=Vector3(Sign*X1,H1,0);
      if K in [0,3] then U.Position.Z:=Width else U.Position.Z:=-Width;
      U.UV:=Vector2(U.Position.X,U.Position.Z);
      M.AddVertex(U)
    end;
    M.AddTriangle(J,J+1,J+2);M.AddTriangle(J,J+2,J+3)
  end;
begin
  Tile:=TTileModel.Create;
  try
    M:=TMesh.Create('approach');
    Quad(Bridge,0,2.5,10,10,4);
    if Legacy then Quad(Road,0,12,10.4,10.6,4) else Quad(Road,2.5,12,10,10.6,4);
    Quad(103,0,2.5,3,3,3);
    SetLength(Ids,M.VertexCount);SetLength(Water,M.VertexCount);
    for I:=0 to High(Ids) do begin Ids[I]:=GROUND_MAT_ROAD_MAJOR;Water[I]:=1 end;
    Tile.AddCompositeMesh('approach',smkSurface,M,Ids);Tile.SetWaterScale(0,Water);
    S:=Default(TTileRoadSeg);S.IsBridge:=True;S.Width:=8;S.WayId:=Bridge;
    S.X0:=-40*Sign;S.Traffic.NodeA:=21;S.Traffic.NodeB:=22;
    Tile.AddRoadSeg(S);
    S.IsBridge:=False;S.WayId:=Road;S.X0:=0;S.X1:=12*Sign;
    S.Traffic.NodeA:=22;if not Connected then S.Traffic.NodeA:=96;
    S.Traffic.NodeB:=23;Tile.AddRoadSeg(S);
    N:=MatchDeckApproaches(Tile);
    Check(N=Ord(Connected and Legacy),'wrong connection');
    Check(MatchDeckApproaches(Tile)=0,'applied twice');
    R:=Tile.Meshes[0];V:=M.Vertices;Idx:=M.Indices;
    Check((Length(R.MatIds)=Length(V)) and (Length(R.WaterScale)=Length(V)),'parallel attributes');
    Area:=0;
    for I:=0 to M.TriangleCount-1 do begin
      A:=V[Idx[3*I]].Position;B:=V[Idx[3*I+1]].Position;C:=V[Idx[3*I+2]].Position;
      if V[Idx[3*I]].OsmId=103 then begin
        Check((A.Y=3) and (B.Y=3) and (C.Y=3),'underpass height');Continue
      end;
      Area:=Area+Abs(TVector3.CrossProduct(B-A,C-A).Y)*0.5;
    end;
    if Connected or not Legacy then Check(Abs(Area-96)<0.001,'duplicate or missing asphalt')
    else Check(Abs(Area-116)<0.001,'unconnected road changed');
    for I:=12 to High(V) do begin
      Check(Abs(V[I].Position.Y-10)<0.0001,'contact height');
      Check(Abs(V[I].UV.X-V[I].Position.X)<0.0001,'marking UV')
    end;
  finally Tile.Free end
end;

procedure CheckTurya(const FileName:string);
const Lane:array[0..6] of Single=(463.1,465.9,469.65,473,474.65,475.08,476);
var M:TTileModel;O:TLatLon;Proj:TLocalProjection;Shift:TVector3;R:TTileMeshRec;
    V:TMeshVertexArray;Idx:TMeshIndexArray;
  function Profile(Fixed:Boolean):Integer;
  var A,B,C:TVector3;T,I,J,K:Integer;X,Z,D,U,W,H:Double;
      Top,Bottom,Bank:array[0..600] of Double;
  begin
    R:=M.Meshes[0];V:=R.Mesh.Vertices;Idx:=R.Mesh.Indices;Result:=0;
    for J:=0 to High(Lane) do begin
      Z:=Lane[J];
      for K:=0 to 600 do begin Top[K]:=-1E9;Bottom[K]:=1E9;Bank[K]:=-1E9 end;
      for I:=0 to R.Mesh.TriangleCount-1 do begin
        T:=Idx[3*I];
        if (R.MatIds[T]<>0) and ((R.MatIds[T]<24) or (R.MatIds[T]>27)) then Continue;
        A:=V[T].Position+Shift;
        if (Abs(A.X+7736)>60) or (Abs(A.Z-Z)>40) then Continue;
        B:=V[Idx[3*I+1]].Position+Shift;C:=V[Idx[3*I+2]].Position+Shift;
        if (Min(A.Z,Min(B.Z,C.Z))>Z) or (Max(A.Z,Max(B.Z,C.Z))<Z) then Continue;
        B:=B-A;C:=C-A;D:=B.X*C.Z-C.X*B.Z;if Abs(D)<1e-8 then Continue;
        for K:=0 to 600 do begin
          X:=-7739+K/100;
          U:=((X-A.X)*C.Z-(Z-A.Z)*C.X)/D;
          W:=((Z-A.Z)*B.X-(X-A.X)*B.Z)/D;
          if (U< -1e-6) or (W< -1e-6) or (U+W>1.000001) then Continue;
          H:=A.Y+U*B.Y+W*C.Y;
          if R.MatIds[T]=0 then Bank[K]:=Max(Bank[K],H)
          else begin Top[K]:=Max(Top[K],H);Bottom[K]:=Min(Bottom[K],H) end
        end;
      end;
      for K:=0 to 600 do begin
        if Top[K]-Bottom[K]>0.002 then Inc(Result);
        if Fixed then begin
          Check(Top[K]>0,'missing road');
          { The river bank can poke through the first deck strip behind
            the bearing. Check away from the wheel paths too. }
          if K>=140 then Check(Bank[K]<Top[K]-0.002,'terrain above deck at '+IntToStr(J)+'/'+IntToStr(K));
          if K>0 then Check(Abs(Top[K]-Top[K-1])<0.01,'vertical step')
        end
      end
    end
  end;
begin
  O.Lat:=59.755079;O.Lon:=60.039932;Proj:=TLocalProjection.Create(O,WorldScaleLatBand(O.Lat));
  M:=TTileBinary.LoadFile(FileName);
  try
    Shift:=Proj.Project(M.Origin);
    Check(Profile(False)>800,'this fixture must expose the old double surface');
    Check(MatchDeckApproaches(M)>0,'no upgrade');
    Check(MatchDeckApproaches(M)=0,'second upgrade');
    Check(Profile(True)=0,'remaining height conflict')
  finally M.Free;Proj.Free end
end;

var I:Integer;
begin
  for I:=-1 to 1 do if I<>0 then begin
    CheckSynthetic(I,True,True);CheckSynthetic(I,True,False);CheckSynthetic(I,False,True)
  end;
  if ParamCount>0 then CheckTurya(ParamStr(1));
  Writeln('PASS DeckSeamTests checks=',Checks)
end.

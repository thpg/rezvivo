program SoundscapeTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dSoundscape,Osm3dGeomMesh,
  Osm3dTileX3D,Osm3dTileBinary,Osm3dSceneMaterials,Osm3dDreamWorld;
procedure Check(Ok:Boolean;const Msg:string);
begin if not Ok then raise Exception.Create(Msg);end;
var Model:TTileModel;Field:TSoundscapeField;Mesh:TMesh;Mix:TEnvironmentMix;
    World:TDreamWorld;I,J,K,N:Integer;Best:TEnvironmentMix;Start:QWord;P:TVector3;
    Vertices:TMeshVertexArray;BuildMS,QueryMS:QWord;
    WorldNames:array[0..2]of string=('lighthouse-island','forest-mountain','neon-district');
procedure Quad(Name:string;Kind:TSceneMaterialKind;X0,Z0,X1,Z1,Y:Single);
begin
  Mesh:=TMesh.Create(Name);
  Mesh.AddVertex(Vector3(X0,Y,Z0));Mesh.AddVertex(Vector3(X1,Y,Z0));
  Mesh.AddVertex(Vector3(X1,Y,Z1));Mesh.AddVertex(Vector3(X0,Y,Z1));
  Mesh.AddQuad(0,1,2,3);Model.AddMesh(Name,Kind,Mesh);
end;
procedure CheckNatureCycle;
var Area:TEnvironmentMix;Dawn,Day,Evening,Night,Birds,Insects,A,B:Single;
begin
  Area:=Default(TEnvironmentMix);Area[esForest]:=1;
  NatureLevels(Area,6,Dawn,Insects);Check(Dawn>Insects,'Dawn chorus');
  NatureLevels(Area,12,Day,Insects);Check((Day<Dawn)and(Insects=0),'Daytime woodland');
  NatureLevels(Area,20,Birds,Evening);Check((Birds<Day)and(Evening>Birds),'Evening insects');
  NatureLevels(Area,23,Birds,Night);Check((Birds=0)and(Night>0)and(Night<Evening),'Night woodland');
  NatureLevels(Area,23.999,A,B);NatureLevels(Area,0.001,Birds,Insects);
  Check(Abs(A-Birds)+Abs(B-Insects)<0.0001,'Midnight continuity');
  Area[esForest]:=0;NatureLevels(Area,23,Birds,Insects);
  Check((Insects>0)and(Insects<Night),'Quieter insects in open country');
  Area[esSea]:=1;NatureLevels(Area,23,Birds,Insects);Check(Insects=0,'No insects at sea');
end;
begin
  CheckNatureCycle;
  Model:=TTileModel.Create;
  try
    Quad('sea',smkWater,-900,-900,900,900,0);
    Quad('land',smkGrass,-300,-300,300,300,3);
    Quad('road',smkRoadMajor,-250,-4,250,4,3.1);
    Quad('roof',smkBuildingRoof,-110,-110,-80,-80,9);
    Quad('forest',smkForest,100,100,200,200,3.1);
    Field:=TSoundscapeField.Create(Model,1,True,True);
    try
      Mix:=Field.Sample(0,3,0);Check(Mix[esSea]=0,'No ocean underneath the island centre');
      Check(Mix[esHighway]>0.5,'Main road has traffic');
      Mix:=Field.Sample(305,3,0);Check(Mix[esSea]>0.4,'Surf near coast');
      Mix:=Field.Sample(150,3,150);Check(Mix[esForest]>0.6,'Woodland is audible');
      Mix:=Field.Sample(-90,3,-90);Check(Mix[esCity]>0.6,'Built-up area is audible');
      Mix:=Field.Sample(5000,3,0);Check(Mix[esSea]=0,'Outside the grid is safe');
    finally Field.Free end;
    Field:=TSoundscapeField.Create(Model,1,False,True);
    try
      Mix:=Field.Sample(-90,3,-90);Check(Mix[esCity]=0,'No traffic city sound in medieval Dream World');
    finally Field.Free end;
  finally Model.Free end;
  for I:=0 to High(WorldNames)do begin
    Start:=GetTickCount64;World:=TDreamWorld.Create('data/dream-worlds/'+WorldNames[I]+'/world.json');
    try
      Best:=Default(TEnvironmentMix);
      for J:=0 to High(World.Points)do begin
        P:=World.Points[J];Mix:=World.EnvironmentSoundsAt(P);MergeEnvironment(Best,Mix);
      end;
      Write(WorldNames[I],':');for K:=0 to Ord(High(TEnvironmentSound))do Write(' ',Best[TEnvironmentSound(K)]:0:3);
      Writeln(' load+all route samples ',GetTickCount64-Start,'ms');
      case I of
        0:begin Check(Best[esSea]>0.5,'Lighthouse coast');Check(Best[esCity]=0,'Lighthouse is quiet');end;
        1:Check(Best[esForest]>0.5,'Forest mountain');
        2:Check(Best[esCity]>0.5,'Neon city');
      end;
    finally World.Free end;
  end;
  for I:=1 to ParamCount do begin
    Model:=TTileBinary.LoadFile(ParamStr(I));
    try
      Start:=GetTickCount64;Field:=TSoundscapeField.Create(Model,1,True,False);
      BuildMS:=GetTickCount64-Start;Best:=Default(TEnvironmentMix);N:=0;
      try
        Start:=GetTickCount64;
        for J:=0 to Model.MeshCount-1 do begin
          Vertices:=Model.Meshes[J].Mesh.Vertices;K:=0;
          while K<Length(Vertices)do begin
            P:=Vertices[K].Position;Mix:=Field.Sample(P.X,P.Y,P.Z);MergeEnvironment(Best,Mix);
            Inc(N);Inc(K,Max(1,Length(Vertices)div 1000));
          end;
        end;
        QueryMS:=GetTickCount64-Start;
        Write('OSM ',ExtractFileName(ParamStr(I)),':');
        for K:=0 to Ord(High(TEnvironmentSound))do Write(' ',Best[TEnvironmentSound(K)]:0:3);
        Writeln(' build=',BuildMS,'ms, ',N,' samples=',QueryMS,'ms');
      finally Field.Free end;
    finally Model.Free end;
  end;
  Writeln('PASS: baked environments, coastline masking and all three Dream settings');
end.

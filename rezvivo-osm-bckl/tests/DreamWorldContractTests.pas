program DreamWorldContractTests;
{$mode objfpc}{$H+}{$codepage UTF8}
uses SysUtils,Classes,Math,fpjson,jsonparser,CastleVectors,Osm3dDreamWorld,Osm3dSoundscape,
  Osm3dTileX3D,Osm3dSceneMaterials,Osm3dGeomMesh;

procedure Check(Condition:Boolean;const Message:string);
begin if not Condition then raise Exception.Create(Message);end;

{ Keep the old format failure reproducible even after the bundled island
  starts exporting proper terrain materials. Only the world manifest tells
  us this smkRoad surface is land above the sea quad. }
procedure CheckLegacyIsland;
var Model:TTileModel;Land:TMesh;Sound:TSoundscapeField;Mix:TEnvironmentMix;
  function Quad(Radius,Level:Single):TMesh;
  begin
    Result:=TMesh.Create;
    Result.AddVertex(Vector3(-Radius,Level,-Radius));
    Result.AddVertex(Vector3(-Radius,Level, Radius));
    Result.AddVertex(Vector3( Radius,Level, Radius));
    Result.AddVertex(Vector3( Radius,Level,-Radius));
    Result.AddQuad(0,1,2,3);
  end;
begin
  Model:=TTileModel.Create;
  try
    Land:=Quad(180,35);
    Model.AddMesh('island',smkRoad,Land);
    Model.AddMesh('ocean',smkWater,Quad(600,0));
    Sound:=TSoundscapeField.Create(Model,1,False,True);
    try
      Mix:=Sound.Sample(0,35,0);
      Check(Mix[esSea]>0.1,'Fixture must reproduce legacy under-island sea');
      Sound.MaskMarineLand(Land);
      Mix:=Sound.Sample(0,35,0);
      Check(Mix[esSea]=0,'Authored land failed to mask hidden sea');
      Mix:=Sound.Sample(238,0,0);
      Check(Mix[esSea]>0.5,'Mask extended beyond the island');
    finally Sound.Free end;
  finally Model.Free end;
end;

var Files:TStringList;J:TJSONData;F:TFileStream;W:TDreamWorld;S:TSoundscapeField;
    I,K,Silent,Total:Integer;En,Ru:string;P:TVector3;Y,Peak:Single;Mix:TEnvironmentMix;
    A:TJSONArray;
begin
  SetExceptionMask(GetExceptionMask+[exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  CheckLegacyIsland;
  Files:=DreamWorldFiles('data/dream-worlds');
  try
    for I:=0 to Files.Count-1 do begin
      F:=TFileStream.Create(Files[I],fmOpenRead);
      try J:=GetJSON(F);finally F.Free;end;
      try
        En:=DreamWorldText(TJSONObject(J),'title','en','');
        Ru:=DreamWorldText(TJSONObject(J),'title','ru','');
        Check(En<>'','Empty English name');
        for K:=1 to Length(En)do Check(Ord(En[K])<128,'Bundled world has a non-English fallback');
        Check(DreamWorldText(TJSONObject(J),'title','de','')=En,'German must use English world names');
        Check(DreamWorldText(TJSONObject(J),'title','ru-RU','')=Ru,'Russian region fallback');
        Check(DreamWorldText(TJSONObject(J),'description','fr','')=TJSONObject(J).Get('description_en',''),'Description fallback');
      finally J.Free;end;
    end;
    W:=TDreamWorld.Create('data/dream-worlds/krylatskoye-island/world.json');
    try
      Silent:=0;Total:=0;Peak:=0;
      for I:=0 to High(W.Points)do begin
        P:=W.Points[I];Check(W.GroundNearYAt(P.X,P.Z,P.Y,Y),'Route has no ground');
        Check(Abs(Y-P.Y)<0.08,'Road/route height mismatch');
        if I mod 10=0 then begin
          Mix:=W.EnvironmentSoundsAt(P);Peak:=Max(Peak,Mix[esSea]);
          Inc(Total);if Mix[esSea]<0.001 then Inc(Silent);
        end;
      end;
      Check((W.Points[0]-W.Points[High(W.Points)]).Length<0.001,'Open circuit');
      Check(Silent/Total>0.35,'Surf must be absent from the inland course');
      Check((Peak>0.005)and(Peak<0.2),'Roadside surf should be occasional and quiet');
      F:=TFileStream.Create(W.ManifestPath,fmOpenRead);
      try J:=GetJSON(F);finally F.Free;end;
      try
        A:=TJSONObject(TJSONObject(J).Find('coastal_audio')).Get('shoreline',TJSONArray(nil));
        P:=Vector3(A.Items[0].Items[0].AsFloat,0,A.Items[0].Items[2].AsFloat);
        Mix:=W.EnvironmentSoundsAt(P);Check(Mix[esSea]>0.99,'Surf missing at shoreline');
        P:=Vector3(-70,35,-20);Mix:=W.EnvironmentSoundsAt(P);
        Check(Mix[esSea]=0,'Ocean audible in the island interior');
      finally J.Free;end;
      S:=TSoundscapeField.Create(W.Tiles[0].Model,1,False,True);
      try
        for I:=0 to W.Tiles[0].Model.MeshCount-1 do
          if W.Material(W.Tiles[0].Model.Meshes[I].Name).Walkable then
            S.MaskMarineLand(W.Tiles[0].Model.Meshes[I].Mesh);
        Mix:=S.Sample(P.X,P.Y,P.Z);Check(Mix[esSea]=0,'Authored land failed to mask hidden sea');
      finally S.Free;end;
      WriteLn('PASS ',Files.Count,' world translations; ',Length(W.Points),' road samples; silent sea ',Silent,'/',Total,'; peak ',Peak:0:4);
    finally W.Free;end;
  finally Files.Free;end;
end.

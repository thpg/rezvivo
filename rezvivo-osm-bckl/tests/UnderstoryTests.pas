program UnderstoryTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,TreeModel,Osm3dGeoMath,Osm3dOsmData,Osm3dHeightmap,
     Osm3dGeomVegetation,Osm3dUnderstory,Osm3dGroundComposite,Osm3dGroundSurfaceQuery;
var P:TLocalProjection; Data:TOSMDataset; HM:THeightmap; Checks:Integer;
procedure Check(B:Boolean;const S:string);
begin Inc(Checks); if not B then raise Exception.Create(S) end;
function Node(Id:Int64;X,Z:Single):TOSMNode;
begin Result:=TOSMNode.Create(Id,P.Unproject(X,Z)); Data.AddNode(Result) end;
procedure Reset;
begin Data.Free; Data:=TOSMDataset.Create end;
procedure Mapped;
var F:TForestBuildResult; Opt:TForestBuildOptions; I,J:Integer; Found:Boolean;
begin
  Reset;
  Node(17,0,0).Tags.Add('natural','tree');
  with Node(18,-21,-32).Tags do begin Add('natural','shrub');Add('height','1.4') end;
  Node(19,8,7).Tags.Add('natural','shrub');
  for I:=0 to 3 do begin
    Opt:=TForestBuildOptions.Defaults;Opt.SkipTrees:=Odd(I);Opt.SkipShrubs:=I>=2;
    F:=TForestInstanceBuilder.BuildAll(Data,HM,P,Opt);
    Check(Length(F.Trees)=Ord(not Opt.SkipTrees),'tree switch');
    Check(Length(F.Shrubs)=2*Ord(not Opt.SkipShrubs),'shrub switch');
    if Opt.SkipShrubs then Continue;
    Found:=False;
    for J:=0 to High(F.Shrubs)do with F.Shrubs[J] do begin
      Check(SeedAsTexId=0,'legacy shrub atlas');
      Check(TreeTypeSpecies(Procedural.TypePlusOne-1)=tsShrub,'procedural shrub');
      Check(TreeTypeAge(Procedural.TypePlusOne-1)>0,'shrub growth fitted');
      if X<0 then begin Found:=True;Check(Abs(Scale-1.4)<0.001,'explicit height') end
      else Check((Scale>0.89) and (Scale<=1.151),'default shrub height')
    end;
    Check(Found,'explicit shrub retained')
  end;
end;

procedure Rect(M:TGroundCompositeMesh;X0,Z0,X1,Z1:Single;Mat:Integer);
var V:array[0..3]of Integer;
  function At(X,Z:Single):Integer;
  begin
    Result:=M.AddCompVert(M.Pool.Add(Vector3(X,17+0.006*X,Z),Vector3(0,1,0)),Vector2(0,0),1,Mat)
  end;
begin
  V[0]:=At(X0,Z0);V[1]:=At(X0,Z1);V[2]:=At(X1,Z1);V[3]:=At(X1,Z0);
  M.AppendTriangle(V[0],V[1],V[2],1);M.AppendTriangle(V[0],V[2],V[3],1)
end;

function Grove(Reverse:Boolean;Mode:Integer):TTreeInstanceArray;
var I,J,T,AddN:Integer; Way:TOSMWay; F:TForestBuildResult; M:TGroundCompositeMesh;
    Q:TGroundSurfaceQuery; G:TSurfaceHit;
begin
  Reset;
  for I:=0 to 20 do begin
    if Reverse then T:=20-I else T:=I;
    Node(555+T,12*(T-10),0).Tags.Add('natural','tree');
    if Mode=1 then Break
  end;
  if Mode=2 then begin
    Way:=TOSMWay.Create(26);Data.AddWay(Way);Way.Tags.Add('leisure','pitch');
    Node(1,-140,-14);Node(2,-140,14);Node(3,140,14);Node(4,140,-14);
    Way.NodeRefs:=[1,2,3,4,1];
  end;
  if Mode in [3..6] then begin
    Way:=TOSMWay.Create(28);Data.AddWay(Way);
    Node(1,-140,1);Node(2,140,1);Way.NodeRefs:=[1,2];
    case Mode of
      3:begin Way.Tags.Add('highway','secondary');Way.Tags.Add('junction','roundabout') end;
      4:Way.Tags.Add('railway','rail');
      5:Way.Tags.Add('barrier','fence');
      6:Way.Tags.Add('highway','footway')
    end;
  end;
  F:=TForestInstanceBuilder.BuildAll(Data,HM,P,TForestBuildOptions.Defaults);
  M:=TGroundCompositeMesh.Create;Q:=nil;
  try
    if Mode=7 then begin
      Rect(M,-145,-15,145,-2,GROUND_MAT_GRASS);
      Rect(M,-145,-2,145,2,GROUND_MAT_ROAD_SERVICE);
      Rect(M,-145,2,145,15,GROUND_MAT_GRASS)
    end else if Mode=8 then Rect(M,-145,-15,145,15,GROUND_MAT_WATER)
    else Rect(M,-145,-15,145,15,GROUND_MAT_GRASS);
    Q:=TGroundSurfaceQuery.Create(M);
    AddN:=AppendUnderstory(Data,P,Q,F);
    Check(AddN=Length(F.Shrubs),'append count');
    if Mode in [1,2,3,8] then Check(AddN=0,'protected '+IntToStr(Mode));
    if Mode=0 then Check(AddN>=6,'grove visual diversity');
    for I:=0 to High(F.Shrubs)do with F.Shrubs[I]do begin
      Check((Scale>=0.519) and (Scale<=1.621),'size');
      Check(Q.Sample(X,Z,G) and (G.MaterialId=GROUND_MAT_GRASS),'on turf only');
      Check(Abs(Y-17-0.006*X)<0.0001,'follow final grade');
      for J:=0 to I-1 do
        Check(Hypot(X-F.Shrubs[J].X,Z-F.Shrubs[J].Z)>1.039,'spacing');
      case Mode of
        4:Check(Abs(Z-1)>3.96,'railway');
        5:Check(Abs(Z-1)>1.46,'barrier');
        6:Check(Abs(Z-1)>3.26,'path');
        7:Check(Abs(Z)>3.34+0.38*Scale,'actual road surface')
      end;
    end;
    Result:=F.Shrubs
  finally Q.Free;M.Free end
end;
procedure ExplicitHeight;
var F:TForestBuildResult;H:Single;T:TOSMNode;I:Integer;
begin
  for I:=0 to 2 do begin
    Reset;T:=Node(71,4,0);
    T.Tags.Add('natural','tree');T.Tags.Add('leaf_type','broadleaved');
    case I of
      0:T.Tags.Add('height','7.5');
      1:T.Tags.Add('est_height','7.5');
      2:T.Tags.Add('diameter','180');
    end;
    F:=TForestInstanceBuilder.BuildAllDefaults(Data,HM,P);
    Check(Length(F.Trees)=1,'mapped tree disappeared');
    with F.Trees[0] do begin
      H:=Scale/GetTreeTextureScaling(Round(SeedAsTexId));
      if I<2 then begin
        Check(Abs(H-7.5)<0.001,'billboard height ignored');
        Check(TreeTypeAge(Procedural.TypePlusOne-1)>0,'mapped height ignored by procedural tree');
      end else Check(TreeTypeAge(Procedural.TypePlusOne-1)=0,'trunk diameter used as height');
    end;
  end;
end;
procedure Compare;
var A,B:TTreeInstanceArray;I,J:Integer;Found:Boolean;
begin
  A:=Grove(False,0);B:=Grove(True,0);
  Check(Length(A)=Length(B),'stable count');
  for I:=0 to High(A) do begin
    Found:=False;
    for J:=0 to High(B) do if CompareMem(@A[I],@B[J],SizeOf(A[I])) then Found:=True;
    Check(Found,'order changed distribution')
  end;
  for I:=1 to 8 do Grove(False,I);
end;
var I,J:Integer;
begin
  P:=TLocalProjection.Create(TLatLon.Make(55.76,37.42));
  HM:=THeightmap.Create(16,16,TLatLonBox.Make(55.74,37.40,55.78,37.44));
  try
    for I:=0 to 15 do for J:=0 to 15 do HM[I,J]:=17;
    Mapped;ExplicitHeight;Compare;
    Writeln('PASS ',Checks,' ground, shrub class, stable cluster and visibility checks')
  finally HM.Free;Data.Free;P.Free end;
end.

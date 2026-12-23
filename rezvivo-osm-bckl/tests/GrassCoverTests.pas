program GrassCoverTests;
{$mode objfpc}{$H+}
uses SysUtils,Math,CastleVectors,Osm3dTileX3D,Osm3dGrassCover,GrassModel,GrassRoots;

procedure Check(Value:Boolean;const MessageText:string);
begin if not Value then raise Exception.Create(MessageText) end;

function Decode(const P:TGrassPatch):Word;
var Q:Single;
begin
  Q:=(P.Kind-Trunc(P.Kind+0.5)-0.40625)*2097152;
  Result:=Trunc(Q) and $fff;
end;

var Model:TTileModel;T:TTileTreeRec;Trees:TGrassTrees;Field,Reverse:TGrassCover;
    I,J,K:Integer;A,B:TGrassPatch;L,R:Word;F:Single;First:TVector4;
begin
  Check(SizeOf(TGrassPatch)=64,'descriptor changed');
  for K:=0 to 7 do for I:=0 to 31 do begin
    A:=WholeGrassPatch(-317440,419840,K);F:=I/31;A.Kind:=K+0.4*F;
    for J:=1 to 4095 do begin
      B:=A;SetGrassCover(B,J);
      Check((Decode(B)=J) and (Round(B.Kind)=K),'cover packing overlaps kind');
      Check(Abs(GrassPatchHabitat(B.Kind)-F)<0.00001,'CPU/GPU habitat mismatch');
      Check(B.Seed=A.Seed,'changed blade population seed');
    end;
  end;
  Model:=TTileModel.Create;
  try
    T:=Default(TTileTreeRec);T.X:=2;T.Y:=12;T.Z:=0;T.Scale:=12;Model.AddTree(T);
    T.IsShrub:=True;T.X:=10;T.Scale:=1;Model.AddTree(T);
    Trees:=GrassTrees(Model,-317441,419840,0.5);
  finally Model.Free end;
  Check((Length(Trees)=2) and (Trees[0].X=-317440) and (Trees[1].W<Trees[0].W),'tree projection');
  Field:=BuildGrassCover(Trees,-317448,419832,16);
  First:=Trees[0];Trees[0]:=Trees[1];Trees[1]:=First;
  Reverse:=BuildGrassCover(Trees,-317448,419832,16);
  Check(Length(Field)=17*17,'guard samples');
  for I:=0 to High(Field) do
    Check((Field[I].Weight=Reverse[I].Weight) and (Field[I].Height=Reverse[I].Height),'order dependent');
  A:=WholeGrassPatch(-317441,419840,1);A.Base.Y:=12;
  B:=WholeGrassPatch(-317440,419840,1);B.Base.Y:=12;
  L:=GrassCornerWeights(Field,17,8*17+7,A);R:=GrassCornerWeights(Field,17,8*17+8,B);
  Check(((L shr 3) and 7=7) and ((R and 7)=7) and ((L shr 9)=((R shr 6)and 7)),'crack between cells');
  B.Base.Y:=18;
  Check(GrassCornerWeights(Field,17,8*17+8,B)=0,'cover leaking through bridge');
  Check(Length(BuildGrassCover(Trees,64,64,16))=0,'distant field allocated');
  Writeln('PASS 1048320 canopy descriptors, edge continuity, altitude and origin');
end.

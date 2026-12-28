unit Osm3dGrassCover;
{$mode objfpc}{$H+}
interface

uses CastleVectors, Osm3dTileX3D, GrassModel;

type
  { XYZ is the trunk base in map space, W the influence radius. }
  TGrassTrees=array of TVector4;
  TGrassCover=array of record Weight:Byte;Height:Single end;

function GrassTrees(Model:TTileModel;CenterX,CenterZ:Single;ScaleX:Double):TGrassTrees;
function BuildGrassCover(const Trees:TGrassTrees;X,Z,Width:Integer):TGrassCover;
function GrassCornerWeights(const Field:TGrassCover;RowSize,Index:Integer;const P:TGrassPatch):Word;

implementation

uses Math;

function GrassTrees(Model:TTileModel;CenterX,CenterZ:Single;ScaleX:Double):TGrassTrees;
var I:Integer;T:TTileTreeRec;R:Single;
begin
  Result:=nil;
  if Model=nil then Exit;
  SetLength(Result,Model.TreeCount);
  for I:=0 to Model.TreeCount-1 do begin
    T:=Model.Trees[I];
    { This is wear at the foot of the plant, not the crown shadow. A
      metre-wide trunk should not clear an eight-metre disk of grass. }
    if T.IsShrub then R:=EnsureRange(0.55+T.Scale*0.29,0.72,1.36)
    else R:=EnsureRange(1.05+T.Scale*0.085,1.35,3.05);
    Result[I]:=Vector4(CenterX+T.X*ScaleX,T.Y,CenterZ+T.Z,R);
  end;
end;

function BuildGrassCover(const Trees:TGrassTrees;X,Z,Width:Integer):TGrassCover;
var I,L,H,U,B,A,K,J,Weight:Integer;T:TVector4;DX,DZ,Factor:Single;
begin
  { One temporary raster per active grass job. Its samples lie on whole
    metres, so neighbouring patches and overlapping triangle clips agree.
    Results depend only on tree placement, never stream order or season. }
  Result:=nil;
  if (Length(Trees)=0) or (Width<1) then Exit;
  for I:=0 to High(Trees) do begin
    T:=Trees[I];T.X:=T.X-X;T.Z:=T.Z-Z;
    if (T.W<=0) or (T.X< -T.W) or (T.Z< -T.W) or
       (T.X>Width+T.W) or (T.Z>Width+T.W) then Continue;
    if Length(Result)=0 then SetLength(Result,Sqr(Width+1));
    L:=Max(0,Ceil(T.X-T.W));H:=Min(Width,Floor(T.X+T.W));
    U:=Max(0,Ceil(T.Z-T.W));B:=Min(Width,Floor(T.Z+T.W));
    Factor:=7/Sqr(T.W);
    for K:=U to B do begin
      DZ:=7-Sqr(K-T.Z)*Factor;A:=(Width+1)*K;
      for J:=L to H do begin
        DX:=J-T.X;Weight:=Round(DZ-DX*DX*Factor);
        if (Weight>Result[A+J].Weight) or ((Weight=Result[A+J].Weight) and
           (Weight>0) and (T.Y<Result[A+J].Height)) then begin
          Result[A+J].Weight:=Weight;Result[A+J].Height:=T.Y;
        end;
      end;
    end;
  end;
end;

function GrassCornerWeights(const Field:TGrassCover;RowSize,Index:Integer;const P:TGrassPatch):Word;
  function At(I:Integer;Y:Single):Word;inline;
  begin
    Result:=Field[I].Weight;
    if (Result>0) and (Abs(Field[I].Height-Y)>2.0) then Result:=0;
  end;
var A,B:Single;
begin
  { Reject trees on another terrace or below a bridge. }
  A:=P.Base.Y-0.5*(P.SlopeX+P.SlopeZ);B:=A+P.SlopeZ;
  Result:=At(Index,A) or (At(Index+1,A+P.SlopeX) shl 3) or
    (At(Index+RowSize,B) shl 6) or (At(Index+RowSize+1,B+P.SlopeX) shl 9);
end;

end.

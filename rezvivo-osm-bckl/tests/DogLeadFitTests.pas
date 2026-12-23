program DogLeadFitTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors,
  GameDogModels, GameDogMotion, GameDogBehavior, GameDogLead;

var
  Points: array of TVector3;
  Poses: Integer;

function Pierces(const Origin,D,A,B,C: TVector3;First: Boolean): Boolean;
var E,G,H,U: TVector3; Inv,Y,Z,T: Single;
begin
  Result:=False;
  E:=B-A; G:=C-A;
  H:=TVector3.CrossProduct(D,G);
  Inv:=TVector3.DotProduct(E,H);
  if Abs(Inv)<1e-12 then Exit;
  Inv:=1/Inv;
  U:=Origin-A;
  Y:=TVector3.DotProduct(U,H)*Inv;
  if (Y<0) or (Y>1) then Exit;
  H:=TVector3.CrossProduct(U,E);
  Z:=TVector3.DotProduct(D,H)*Inv;
  if (Z<0) or (Y+Z>1) then Exit;
  T:=TVector3.DotProduct(G,H)*Inv;
  { Ignore the attachment itself. }
  Result:=(T>=0) and (T<=1) and (not First or (Sqr(T)*D.LengthSqr>Sqr(0.014)));
end;

procedure CheckLead(const M: TDogModel; const Dog: TDogState; const Hand: TVector3; T: Single);
var
  Pose: TDogPose;
  Line: TLeadLine;
  I,J: Integer;
  A,B,C: TVector3;
  MinY: Single;
begin
  Inc(Poses);
  PoseDog(M,Dog.Motion,Pose);
  PlaceDog(Pose.Bones,Dog.Position,Dog.Forward);
  ShapeLead(Dog.Guide,ReadLeadFit(M,Pose.Bones),Hand,Dog.Forward,LeadSteps,Line);
  MinY:=Hand.Y;
  for I:=0 to LeadSteps-1 do MinY:=Min(MinY,Line[I].Y);
  with M.Mesh[ddNear] do begin
    if Length(Points)<Length(Vertices) then SetLength(Points,Length(Vertices));
    for I:=0 to High(Vertices) do
      Points[I]:=DogWeightedPoint(Pose.Bones,Palette[Vertices[I].Blend],Vertices[I].Position);
    { Include collar, tail, both ears and head. Individual hairs may
      brush against the lead. }
    for I:=0 to BodyIndices div 3-1 do begin
      A:=Points[Indices[3*I]];
      B:=Points[Indices[3*I+1]];
      C:=Points[Indices[3*I+2]];
      if (A.Y<MinY) and (B.Y<MinY) and (C.Y<MinY) then Continue;
      for J:=0 to LeadSteps-1 do
        if Pierces(Line[J],Line[J+1]-Line[J],A,B,C,J=0) then
          raise Exception.CreateFmt('%s lead reached triangle %d at %.3f s',
            [DogBreedName[Dog.Breed],I,T]);
    end;
  end;
end;

procedure WalkTurn(const Model: TDogModel; Breed: TDogBreed; Serial, Side: Integer;
  Slope: Boolean);
const Dt=1/60;
var
  Dog: TDogState;
  P,F,Plane,Hand: TVector3;
  I: Integer;
  Speed,Angle,Width,T,A: Single;
begin
  P:=TVector3.Zero;
  Plane:=TVector3.Zero;
  if Slope then Plane:=Vector3(0.074*Side,0,0.12*Sin(Serial*1.41));
  StartCompanion(Dog,Serial,3,Breed,P,Vector3(0,0,1),0.84);
  T:=0;
  for I:=1 to 408 do begin
    T:=T+Dt;
    A:=EnsureRange((T-5.0)/0.425,0,1);
    Angle:=Pi*0.5*Side*Sqr(A)*(3-2*A);
    if Slope then begin
      Width:=0.897;
      Speed:=1.79*EnsureRange(Max((4.92-T)/0.38,(T-5.475)/0.48),0,1);
      Angle:=Angle*1.85;
    end else begin
      Width:=0.043;
      Speed:=1.79*EnsureRange(Max((4.9-T)/0.38,(T-5.725)/0.48),0,1);
      Angle:=Angle*1.95;
    end;
    F:=Vector3(Sin(Angle),0,Cos(Angle));
    P:=P+F*(Dt*Speed);
    P.Y:=TVector3.DotProduct(P,Plane);
    Dog.CrossGrade:=-TVector3.DotProduct(Plane,DogRight(Dog.Forward));
    WalkCompanion(Dog,Model,P,F,Speed,Width,TVector3.DotProduct(Plane,Dog.Position),
      TVector3.DotProduct(Plane,Dog.Forward),Dt);
    if (I<298) or (I mod 4<>2) then Continue;
    if Slope then
      Hand:=P+F*(0.17+0.122*Sin(T*5.6+Serial))+DogRight(F)*(0.29+0.033*Cos(T*3.4+Serial))+
        Vector3(0,0.756+0.03*Serial+0.031*Cos(T*5.6),0)
    else Hand:=P+F*(0.175+0.07*Sin(T*5.6))+DogRight(F)*0.29+Vector3(0,0.92+0.02*Cos(T*5.6),0);
    CheckLead(Model,Dog,Hand,T);
  end;
end;

var
  Dogs: TDogCatalogue;
  Source: TStream;
  Breed: TDogBreed;
  Serial, Side: Integer;
  Path: String;
begin
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try Dogs:=TDogCatalogue.Create(Source) finally Source.Free end;
  try
    for Breed:=Low(Breed) to High(Breed) do
      for Side:=-1 to 1 do if Side<>0 then
        for Serial in [1,7,9] do begin
          WalkTurn(Dogs.Models[Breed],Breed,Serial,Side,False);
          WalkTurn(Dogs.Models[Breed],Breed,Serial,Side,True);
        end;
    Writeln('PASS lead and coat ',Poses,' poses');
  finally Dogs.Free end;
end.

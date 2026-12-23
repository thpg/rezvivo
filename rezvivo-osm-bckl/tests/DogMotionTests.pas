program DogMotionTests;

{$mode objfpc}{$H+}

uses SysUtils, Classes, Math, CastleVectors, GameDogModels, GameDogMotion;

const
  Samples = 96;
  Strides: array[0..5] of Single = (0,1.20,2.80,4.80,8.50,10.40);

var
  Assertions,Poses: Int64;
  WorstGap,GroundMin,MaxReach,MaxSlip,MaxStep: Single;

procedure Check(OK: Boolean; const Message: String);
begin
  Inc(Assertions);
  if not OK then raise Exception.Create(Message);
end;

function Joint(const Model: TDogModel; const Pose: TDogPose; I: Integer): TVector3;
begin
  Result:=DogPoint(Pose.Bones[I],Model.Rest[I]);
end;

procedure Sample(const Model: TDogModel; Speed: Single; Mirror: Boolean);
var
  M: TDogMotion;
  K,I,J,Leg: Integer;
  P,Prev: TDogPose;
  G: TDogStride;
  A,B,U: TVector3;
  Gap,Slip,T,Reach,Step: Single;
begin
  Prev:=Default(TDogPose);
  M:=Default(TDogMotion);
  M.Speed:=Speed;
  M.Excitement:=Min(1.0,Speed*0.22);
  M.OtherLead:=Mirror;
  G:=DogStride(Model,Speed);
  Check((G.Rate>=0) and (G.Duty>0) and (G.Duty<1),'invalid stride');
  for K:=0 to Samples do
  begin
    M.Phase:=K/Samples;
    M.Clock:=0.31+M.Phase/Max(G.Rate,1.0);
    PoseDog(Model,M,P);
    Inc(Poses);
    for I:=0 to DogBoneCount-1 do with P.Bones[I] do begin
      Check((Abs(X.LengthSqr-1)<0.001) and (Abs(Y.LengthSqr-1)<0.001)
        and (Abs(Z.LengthSqr-1)<0.001),'invalid basis');
      Check(TVector3.DotProduct(TVector3.CrossProduct(X,Y),Z)>0.999,'reversed bone');
      Check(Offset.LengthSqr<9,'invalid joint position');
      if K>0 then begin
        Step:=(Z-Prev.Bones[I].Z).Length;
        MaxStep:=Max(Step,MaxStep);
        Check(Step<0.44,'bone flips during stride');
      end;
    end;
    for I:=0 to 3 do begin
      Leg:=DogFirstLeg+I*DogLegBones;
      Check((P.Paw[I]-Joint(Model,P,Leg+3)).Length<0.0001,'ankle separated');
      Check(P.Paw[I].Y>=Model.Rest[Leg+3].Y-0.00001,'pad below ground');
      if (K>0) and P.Stance[I] and Prev.Stance[I] then begin
        Slip:=Abs(P.Paw[I].Z-Prev.Paw[I].Z+G.Length/Samples);
        MaxSlip:=Max(MaxSlip,Slip);
        Check(Slip<0.00001,'stance slip');
      end;
      A:=Joint(Model,P,Leg);
      B:=Joint(Model,P,Leg+1);
      Check(A.Y>B.Y,'elbow above shoulder');
      Reach:=(DogPoint(P.Bones[Ord(I<2)],Model.Rest[Leg])-A).Length;
      MaxReach:=Max(MaxReach,Reach);
      Check(Reach<0.20*Model.Withers,'shoulder detached');
      if I<2 then begin
        Gap:=(P.Paw[I]-P.Paw[I+2]).Length;
        WorstGap:=Min(WorstGap,Gap);
        Check(Gap>0.078,'fore and hind paws overlap');
      end;
    end;
    if not Mirror and (K mod 4=0) then with Model.Mesh[ddNear] do
      for J:=0 to High(Vertices) do begin
        U:=DogWeightedPoint(P.Bones,Palette[Vertices[J].Blend],Vertices[J].Position);
        T:=U.Y;
        GroundMin:=Min(T,GroundMin);
        Check((T> -0.0008) and (T<1.6) and (U.LengthSqr<4),'deformed mesh out of bounds');
      end;
    Prev:=P;
  end;
end;

procedure Test(C: TDogCatalogue);
var D: TDogBreed; Detail: TDogDetail; J: Integer; S: Single;
begin
  for D:=Low(D) to High(D) do begin
    for Detail:=ddNear to ddMedium do
      Check(Length(C.Models[D].Mesh[Detail].Indices)>
        Length(C.Models[D].Mesh[Succ(Detail)].Indices),'LOD not simplified');
    for J:=0 to High(Strides) do begin
      S:=Strides[J];
      if D=dbCorgi then S:=Min(5.6,S*0.68);
      if (D=dbCollie) and (J=High(Strides)) then S:=10.8;
      if (D=dbLabrador) and (J=High(Strides)) then S:=9.3;
      Sample(C.Models[D],S,False);
      Sample(C.Models[D],S,True);
    end;
  end;
end;

var C: TDogCatalogue; Source: TStream; Path: String;
begin
  WorstGap:=1;
  Path:=ParamStr(1);
  if Path='' then Path:='data/props/dogs.bin';
  Source:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try C:=TDogCatalogue.Create(Source) finally Source.Free end;
  try Test(C) finally C.Free end;
  Writeln('PASS dog motion ',Poses,' poses, ',Assertions,' checks. gap ',WorstGap:0:4,
    ' slip ',MaxSlip:0:7,' reach ',MaxReach:0:4,' minY ',GroundMin:0:6,' step ',MaxStep:0:3);
end.

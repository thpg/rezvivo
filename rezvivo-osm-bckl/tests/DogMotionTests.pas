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

{ Measure the animated vertices in the head's frame. On a slope or
  during a glance, world-space measurements include the neck motion. }
procedure TestHead(const Model: TDogModel);
var
  M: TDogMotion;
  P: TDogPose;
  K,I,J: Integer;
  Tip: array[5..6] of Integer;
  Trail,Travel: array[5..6] of Single;
  First: array[5..6] of TVector3;
  D,V,Root: TVector3;
  Distance,Best,Jaw,Close,Bend,LowBend,HighBend: Single;
begin
  M:=Default(TDogMotion);
  M.Speed:=0.88;
  M.Excitement:=0.17;
  M.Clock:=1.81;
  PoseDog(Model,M,P);
  Close:=TVector3.DotProduct(P.Bones[DogLowerLid].Offset-
    P.Bones[DogUpperLid].Offset,P.Bones[3].Y);
  Check(Close>Model.EyeRadius,'blink does not cover the cornea');
  M.Clock:=2.17;
  PoseDog(Model,M,P);
  Check((P.Bones[DogUpperLid].Offset-P.Bones[DogLowerLid].Offset).Length<0.00001,
    'lids remain closed');
  Check(Abs(TVector3.DotProduct(P.Bones[4].Z,P.Bones[3].Y))<0.035,
    'jaw hangs open on a quiet walk');
  Check(Abs(TVector3.DotProduct(P.Bones[DogTongueBone].Z,P.Bones[4].Y))<0.001,
    'tongue bends on a quiet walk');

  { Use the distal end of the actual ear, also for the hanging ears
    where the highest point belongs to the fold near the root. }
  for I:=5 to 6 do with Model.Mesh[ddNear] do begin
    Tip[I]:=-1;
    Best:=0;
    for J:=0 to High(Vertices) do
      if (Palette[Vertices[J].Blend].Bone[0]=I) and
         (Palette[Vertices[J].Blend].Weight[0]=255) then begin
        Distance:=(Vertices[J].Position-Model.Rest[I]).LengthSqr;
        if Distance>Best then begin
          Tip[I]:=J;
          Best:=Distance;
        end;
      end;
    Check(Tip[I]>=0,'ear without a moving tip');
    Trail[I]:=0;
    Travel[I]:=0;
  end;
  M.Excitement:=1;
  M.Speed:=5.5;
  LowBend:=1;
  HighBend:=0;
  for K:=0 to Samples-1 do begin
    M.Phase:=K/Samples;
    M.Clock:=0.25+M.Phase;
    M.Look:=0.72*Sin(M.Phase*2*Pi);
    M.Nod:=0.25*Cos(M.Phase*2*Pi);
    PoseDog(Model,M,P);
    Jaw:=-TVector3.DotProduct(P.Bones[4].Z,P.Bones[3].Y);
    Check((Jaw>0.14) and (Jaw<0.35),'jaw at a run');
    Bend:=-TVector3.DotProduct(P.Bones[DogTongueBone].Z,P.Bones[4].Y);
    Check((Bend>0.25) and (Bend<0.79),'tongue outside panting range');
    LowBend:=Min(LowBend,Bend);
    HighBend:=Max(HighBend,Bend);
    for I:=5 to 6 do with Model.Mesh[ddNear] do begin
      Root:=DogPoint(P.Bones[3],Model.Rest[I]);
      Check((Root-Joint(Model,P,I)).Length<0.00001,'detached ear root');
      V:=Vertices[Tip[I]].Position;
      D:=DogWeightedPoint(P.Bones,Palette[Vertices[Tip[I]].Blend],V)
        -DogPoint(P.Bones[3],V);
      D:=Vector3(TVector3.DotProduct(D,P.Bones[3].X),
                 TVector3.DotProduct(D,P.Bones[3].Y),
                 TVector3.DotProduct(D,P.Bones[3].Z));
      if K=0 then First[I]:=D;
      Travel[I]:=Max(Travel[I],(D-First[I]).Length);
      Trail[I]:=Trail[I]+D.Z;
    end;
  end;
  Check(HighBend-LowBend>0.055,'rigid tongue at a run');
  for I:=5 to 6 do begin
    Check(Travel[I]>0.003,'immobile ear during stride');
    if Model.Breed<>dbCollie then
      Check(Trail[I]/Samples< -0.003,'running ears pushed forward');
  end;
  M.Sniff:=1;
  PoseDog(Model,M,P);
  Check(Abs(TVector3.DotProduct(P.Bones[4].Z,P.Bones[3].Y))<0.035,
    'jaw remains open while sniffing');
  Check(Abs(TVector3.DotProduct(P.Bones[DogTongueBone].Z,P.Bones[4].Y))<0.001,
    'tongue remains extended while sniffing');
end;

{ Compare the geometry with its smooth normals at the pupil. A fold
  here can leave the light reflection round but warp the iris into
  a wedge. Use the same 1024 px panel as the eye shader in GameDogBatch. }
procedure TestCornea(const Mesh: TDogMesh);
var
  I: Integer;
  A,B,C: TDogVertex;
  N,Face: TVector3;
  Seen: array[Boolean] of Boolean;

  function InPupil(const V: TDogVertex): Boolean; inline;
  var U,W: Single;
  begin
    U:=Frac(V.UV.X*2)*1024-48;
    W:=Frac((1-V.UV.Y)*2)*1024-976;
    Result:=Sqr(U)+Sqr(W)<Sqr(11);
  end;

begin
  Seen[False]:=False;
  Seen[True]:=False;
  for I:=0 to Mesh.BodyIndices div 3-1 do begin
    A:=Mesh.Vertices[Mesh.Indices[3*I]];
    if not InPupil(A) then Continue;
    B:=Mesh.Vertices[Mesh.Indices[3*I+1]];
    C:=Mesh.Vertices[Mesh.Indices[3*I+2]];
    if not (InPupil(B) and InPupil(C)) then Continue;
    Seen[A.Position.X>0]:=True;
    Face:=TVector3.CrossProduct(B.Position-A.Position,C.Position-A.Position);
    N:=A.Normal+B.Normal+C.Normal;
    Check(TVector3.DotProduct(Face,N)>0.90*Face.Length*N.Length,
      'fold or degenerate face over pupil');
  end;
  Check(Seen[False] and Seen[True],'missing corneal surface');
end;

procedure Test(C: TDogCatalogue);
var D: TDogBreed; Detail: TDogDetail; J: Integer; S: Single;
begin
  for D:=Low(D) to High(D) do begin
    TestHead(C.Models[D]);
    for Detail:=ddNear to ddMedium do begin
      TestCornea(C.Models[D].Mesh[Detail]);
      Check(Length(C.Models[D].Mesh[Detail].Indices)>
        Length(C.Models[D].Mesh[Succ(Detail)].Indices),'LOD not simplified');
    end;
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

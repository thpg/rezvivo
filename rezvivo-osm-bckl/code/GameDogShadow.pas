unit GameDogShadow;

{$mode objfpc}{$H+}

interface

uses CastleVectors, GameBodyShadow, GameDogModels, GameDogMotion;

type
  TDogShadow = record
    Body: TBodyShadow;
    AmbientCenter, AmbientAxis: TVector3;
    AmbientRadius, AmbientStrength: Single;
    Pad: array[0..3] of record
      Center, Direction: TVector3;
      Radius, Pressure: Single;
    end;
  end;

procedure ReadDogShadow(const Model: TDogModel; const Pose: TDogPose;
  const Motion: TDogMotion; GroundY: Single; out Shadow: TDogShadow);

implementation

uses Math;

procedure ReadDogShadow(const Model: TDogModel; const Pose: TDogPose;
  const Motion: TDogMotion; GroundY: Single; out Shadow: TDogShadow);
const
  { Transverse tail profiles at the first bend and below the hock.
    The retriever narrows earlier than the feathered breeds. }
  BaseRadius: array[TDogBreed] of Single = (0.079,0.067,0.092,0.096);
  BendRadius: array[TDogBreed] of Single = (0.069,0.041,0.083,0.082);
var
  Hip, Chest, Head, Nose, Root, Bend, Ankle, Toe, Delta: TVector3;
  W, Surface, Lift: Single;
  I, K: Integer;
  function Joint(J: Integer): TVector3; inline;
  begin
    Result:=DogPoint(Pose.Bones[J],Model.Rest[J]);
  end;
  procedure Capsule(Index: Integer; const FromP, ToP: TVector3; R: Single);
  begin
    Shadow.Body.Part[Index].A:=FromP;
    Shadow.Body.Part[Index].B:=ToP;
    Shadow.Body.Part[Index].Radius:=R*W;
  end;
begin
  { Read the already placed palette. Use a transverse scale for the
    compact, short-legged breed rather than shrinking its chest to match
    its short legs. }
  W:=0.55*Model.Withers+0.45*Abs(Model.Rest[1].Z-Model.Rest[0].Z)*1.24;
  Hip:=Joint(0);
  Chest:=Joint(1);
  Head:=Joint(3);
  Nose:=DogPoint(Pose.Bones[3],Model.Nose);
  Capsule(0,Hip,Chest,0.225);
  Capsule(1,Chest,Head,0.179);
  Capsule(2,Head,Nose,0.123);
  Capsule(3,Joint(7),Joint(13),BaseRadius[Model.Breed]);
  Shadow.Body.TailMidRadius:=W*BendRadius[Model.Breed];
  Shadow.Body.TailBend[0]:=Joint(9);
  Shadow.Body.TailBend[1]:=Joint(11);
  for I:=0 to 3 do begin
    K:=DogFirstLeg+DogLegBones*I;
    Root:=Joint(K);
    if I<2 then Bend:=Joint(K+1) else Bend:=(Joint(K+1)+Joint(K+2)*2)*(1/3);
    Ankle:=Joint(K+3);
    Toe:=DogPoint(Pose.Bones[K+3],Model.Rest[K+4]);
    Capsule(4+2*I,Root,Bend,0.091);
    Capsule(5+2*I,Bend,(Ankle+Toe)*0.5,0.052);

    { Sample the same plane and stride offset as the paw solver. A flying
      paw must not depress the grass or draw a spot on the pavement. }
    Delta:=Pose.Paw[I]-Model.Rest[K+3];
    if Motion.Pads.Valid then Surface:=Motion.Pads.Level[I]
    else Surface:=Motion.Ground[I]+Motion.Pitch*Delta.Z+Motion.Bank*Delta.X;
    Lift:=Delta.Y-Surface;
    { The ankle-to-toe segment descends even in the rest pose. The
      planted pad's basis, also used to stamp snow, lies along the tread. }
    Shadow.Pad[I].Direction:=Pose.Bones[K+3].Z;
    Shadow.Pad[I].Center:=(Ankle+Toe)*0.5;
    Shadow.Pad[I].Center.Y:=GroundY+Surface;
    Shadow.Pad[I].Pressure:=EnsureRange(1.0-Lift/(0.076*Model.Withers),0.0,1.0);
    if Shadow.Pad[I].Pressure>0 then Shadow.Pad[I].Radius:=Model.PadRadius[I]
    else Shadow.Pad[I].Radius:=0;
  end;
  FinishBodyShadow(Shadow.Body,(Hip+Chest)*0.5,GroundY+Motion.Pads.Base+0.020);
  { The depth pass skips the same object that casts the analytic
    shadow. Its rejection volume must also cover ear tips, toe pads
    and fine tail hair outside the shadow capsules. }
  with Model.Mesh[ddNear] do
    for I:=0 to High(Model.Crown) do
      with Vertices[Model.Crown[I]] do
      begin
        Delta:=DogWeightedPoint(Pose.Bones,Palette[Blend],Position);
        EncloseShadowPoint(Shadow.Body,Delta,0.046*W);
        if I>0 then Shadow.Body.EarTip[I-1]:=Delta;
      end;
  for I:=0 to 1 do EncloseShadowPoint(Shadow.Body,Shadow.Body.TailBend[I],0.115*W);
  for I:=0 to 3 do
    EncloseShadowPoint(Shadow.Body,Shadow.Pad[I].Center,0.12*W);
  EncloseShadowPoint(Shadow.Body,Joint(13),0.10*W);
  Shadow.AmbientCenter:=Shadow.Body.Center;
  Shadow.AmbientCenter.Y:=GroundY;
  Delta:=Chest-Hip;
  Delta.Y:=Motion.Pitch*Sqrt(Sqr(Delta.X)+Sqr(Delta.Z));
  Shadow.AmbientAxis:=Delta.Normalize;
  Shadow.AmbientRadius:=Max(0.26,0.82*Delta.Length);
  Shadow.AmbientStrength:=EnsureRange(0.115*W/Max(0.075,Shadow.Body.Center.Y-GroundY),0.065,0.21);
end;

end.

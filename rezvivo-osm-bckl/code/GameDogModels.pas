unit GameDogModels;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, CastleVectors;

const
  DogBoneCount = 34;
  DogGeometryUrl = 'castle-data:/props/dogs.bin';
  DogCoatUrl = 'castle-data:/props/dogs.png';
  DogFirstLeg = 14;
  DogLegBones = 5;
  { Toe locations remain as measurements for the stride planner.
    No mesh uses their own transform, so the four terminal matrices
    can move small features without expanding each per-dog palette. }
  DogTongueBone = 18;
  DogUpperLid = 23;
  DogLowerLid = 28;
  DogTagBone = 33;

type
  TDogBreed = (dbShepherd, dbLabrador, dbCollie, dbCorgi);
  TDogDetail = (ddNear, ddMedium, ddFar);
  TDogInfluence = packed record
    Bone, Weight: array[0..3] of Byte;
  end;
  TDogVertex = record
    Position, Normal: TVector3;
    UV: TVector2;
    Blend: Integer;
  end;
  TDogMesh = record
    Vertices: array of TDogVertex;
    Palette: array of TDogInfluence;
    Indices: array of Word;
    BodyIndices: Integer;
  end;
  TDogModel = record
    Breed: TDogBreed;
    Withers,EyeRadius: Single;
    { Support radii measured from the detailed mesh, shared by all LODs. }
    PadRadius: array[0..3] of Single;
    Rest: array[0..DogBoneCount-1] of TVector3;
    Ring, TagPivot: TVector3;
    RingBind, TagBind: TDogInfluence;
    Nose: TVector3;
    { Highest vertices on the head and both ears on the original mesh. }
    Crown: array[0..2] of Integer;
    Mesh: array[TDogDetail] of TDogMesh;
  end;
  TDogCatalogue = class
  private
    procedure ReadGeometry(Source: TStream);
  public
    Models: array[TDogBreed] of TDogModel;
    constructor Create(const Url: String = DogGeometryUrl);
    constructor Create(Source: TStream);
  end;

const
  DogBreedName: array[TDogBreed] of String = ('shepherd', 'labrador', 'collie', 'corgi');

implementation

uses Math, CastleDownload;

type
  TStoredVertex = packed record
    Position: TVector3;
    Normal: array[0..2] of SmallInt;
    UV: array[0..1] of Word;
    Influence: TDogInfluence;
  end;

procedure Require(OK: Boolean);
begin
  if not OK then raise EReadError.Create('Invalid dog model catalogue');
end;

procedure CheckInfluence(const A: TDogInfluence);
var I, Sum: Integer;
begin
  Sum:=0;
  for I:=0 to 3 do
  begin
    Require(A.Bone[I]<DogBoneCount);
    if (I>0) and (A.Weight[I]>0) then Require(A.Weight[I-1]>0);
    Inc(Sum,A.Weight[I]);
  end;
  Require(Sum=255);
end;

function ValidPoint(const P: TVector3): Boolean; inline;
begin
  Result:=(Abs(P.X)<3) and (Abs(P.Y)<3) and (Abs(P.Z)<3);
end;

constructor TDogCatalogue.Create(const Url: String);
var Source: TStream;
begin
  inherited Create;
  Source:=Download(Url);
  try
    ReadGeometry(Source);
  finally
    Source.Free;
  end;
end;

constructor TDogCatalogue.Create(Source: TStream);
begin
  inherited Create;
  ReadGeometry(Source);
end;

{ Clumps of fur, toe rings and vertices on UV seams share the same skin
  weights. Intern each exact tuple once at load time. The table is scratch
  space for one mesh and never touched by a render job. }
type
  TSlots = array of Integer;

function Intern(var Slots: TSlots; var Mesh: TDogMesh; var Count: Integer;
  const Influence: TDogInfluence): Integer;
var H, Mask: Cardinal; Bits, Key: QWord;
begin
  System.Move(Influence, Bits, SizeOf(Bits));
  Key:=Bits xor (Bits shr 23);
  Key:=Key xor (Key shr 39);
  H:=Cardinal(Key xor (Key shr 16));
  H:=H xor (H shr 13);
  Mask:=High(Slots);
  H:=H and Mask;
  while Slots[H]>0 do begin
    Result:=Slots[H]-1;
    if CompareMem(@Mesh.Palette[Result],@Influence,SizeOf(TDogInfluence)) then Exit;
    H:=(H+1) and Mask;
  end;
  Result:=Count;
  Mesh.Palette[Count]:=Influence;
  Inc(Count);
  Slots[H]:=Count;
end;

procedure TDogCatalogue.ReadGeometry(Source: TStream);
var
  Magic: array[0..7] of AnsiChar;
  B: TDogBreed;
  L: TDogDetail;
  I, Joint, Count, IndexCount, Opaque, Unique, Capacity, Pad: Integer;
  Center, Offset: TVector3;
  Slots: TSlots;
  Data: array of TStoredVertex;
  P: ^TStoredVertex;
  V: ^TDogVertex;
  function Number: Integer;
  begin
    Source.ReadBuffer(Result, SizeOf(Result));
  end;
begin
  Source.ReadBuffer(Magic, SizeOf(Magic));
  Require(Magic='RZDOG003');
  Require(Number=Ord(High(TDogBreed))+1);
  Require(Number=Ord(High(TDogDetail))+1);
  Require(Number=DogBoneCount);
  for B:=Low(B) to High(B) do
  with Models[B] do
  begin
    Breed:=B;
    FillChar(PadRadius,SizeOf(PadRadius),0);
    Source.ReadBuffer(Withers,SizeOf(Withers));
    Source.ReadBuffer(EyeRadius,SizeOf(EyeRadius));
    Require((EyeRadius>0.005) and (EyeRadius<0.03));
    Require((Withers>=0.21) and (Withers<1.0));
    Source.ReadBuffer(Rest,SizeOf(Rest));
    for I:=0 to High(Rest) do Require(ValidPoint(Rest[I]));
    for I:=0 to 3 do Require(Abs(Rest[DogFirstLeg+I*DogLegBones+3].X)>0.009);
    Require(Rest[17].Z-Rest[27].Z>0.21*Withers+0.02);
    Source.ReadBuffer(Ring,SizeOf(Ring));
    Source.ReadBuffer(RingBind,SizeOf(RingBind));
    Source.ReadBuffer(Nose,SizeOf(Nose));
    Source.ReadBuffer(TagPivot,SizeOf(TagPivot));
    Source.ReadBuffer(TagBind,SizeOf(TagBind));
    Require(ValidPoint(Ring) and ValidPoint(Nose) and ValidPoint(TagPivot));
    CheckInfluence(RingBind);
    CheckInfluence(TagBind);
    for I:=0 to 3 do Require(TagBind.Bone[I]<>DogTagBone);
    for I:=Low(Crown) to High(Crown) do Crown[I]:=-1;
    for L:=Low(L) to High(L) do
    with Mesh[L] do
    begin
      Count:=Number;
      IndexCount:=Number;
      Opaque:=Number;
      Require((Count>=3) and (Count<=65535) and (IndexCount<=240000)
        and (Opaque>0) and (Opaque<=IndexCount) and (IndexCount mod 3=0) and (Opaque mod 3=0));
      SetLength(Data,Count);
      Source.ReadBuffer(Data[0],Count*SizeOf(TStoredVertex));
      SetLength(Vertices,Count);
      Capacity:=16;
      while Capacity<Count*2 do Capacity:=Capacity*2;
      SetLength(Slots,Capacity);
      FillChar(Slots[0],Capacity*SizeOf(Integer),0);
      SetLength(Palette,Count);
      Unique:=0;
      for I:=0 to Count-1 do
      begin
        P:=@Data[I];
        V:=@Vertices[I];
        Require(ValidPoint(P^.Position));
        CheckInfluence(P^.Influence);
        V^.Position:=P^.Position;
        V^.Normal:=Vector3(P^.Normal[0]*(1/32767),P^.Normal[1]*(1/32767),P^.Normal[2]*(1/32767));
        V^.UV:=Vector2(P^.UV[0]*(1/65535),P^.UV[1]*(1/65535));
        V^.Blend:=Intern(Slots,Mesh[L],Unique,P^.Influence);
        if L=ddNear then begin
          Joint:=P^.Influence.Bone[0];
          { The soles are below the wrist. The ground pass stretches the
            radial term by 3.6 in squared distance. Fit its transverse
            and fore-aft support to the measured pad, with a soft margin
            outside the visible fur. No per-frame vertex scan. }
          if (Joint>=DogFirstLeg) and ((Joint-DogFirstLeg) mod DogLegBones=3)
            and (V^.Position.Y<=Withers*0.066) then begin
            Pad:=(Joint-DogFirstLeg) div DogLegBones;
            Center:=(Rest[Joint]+Rest[Joint+1])*0.5;
            Offset:=V^.Position-Center;
            PadRadius[Pad]:=Max(PadRadius[Pad],
              Max(Abs(Offset.X)*2.92,Abs(Offset.Z)*1.62))
          end;
          case Joint of
            3: Joint:=0;
            5,6: Dec(Joint,4);
            else Continue;
          end;
          if (Crown[Joint]<0) or (V^.Position.Y>Vertices[Crown[Joint]].Position.Y) then Crown[Joint]:=I;
        end;
      end;
      if L=ddNear then begin
        for I:=Low(Crown) to High(Crown) do Require(Crown[I]>=0);
        for I:=Low(PadRadius) to High(PadRadius) do
          PadRadius[I]:=EnsureRange(PadRadius[I],Withers*0.135,Withers*0.265)
      end;
      SetLength(Palette,Unique);
      BodyIndices:=Opaque;
      SetLength(Indices,IndexCount);
      Source.ReadBuffer(Indices[0],IndexCount*SizeOf(Word));
      for I:=0 to IndexCount-1 do Require(Indices[I]<Count);
    end;
  end;
end;

end.

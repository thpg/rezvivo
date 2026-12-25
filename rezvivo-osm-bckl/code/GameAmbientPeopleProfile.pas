unit GameAmbientPeopleProfile;
{$mode objfpc}{$H+}
interface
uses CastleVectors, RiderBodyParameters, RiderHair, RiderHeadAppearance, RiderTripo;
const AmbientCatalogCount=32;
  ShareCrowdFits={$ifdef ANDROID}True{$else}False{$endif};
type
  TAmbientKind=(akWalker,akRunner);
  TAmbientProfile=record
    CatalogIndex:Integer;
    Name:string;
    Kind:TAmbientKind;
    Winter:Boolean;
    Body:TRiderBodyParameters;
    Hair:TRiderHairStyle;
    Headwear:TRiderHeadwear;
    Beard:TRiderBeard;
    Mustache:TRiderMustache;
    Colors:array[TClothSlot]of TVector3;
    Outfit:array[0..4]of string;
    Speed:Single;
  end;
procedure ApplyAmbientPortrait(C:TCharacterInstance;const Profile:TAmbientProfile);
function AmbientProfile(Index:Integer):TAmbientProfile;
function SelectAmbientProfile(Kind:TAmbientKind;Seed:Cardinal):TAmbientProfile;
function AmbientPoolProfile(Slot:Integer;Seed:Cardinal;Winter:Boolean=False;
  SharedFits:Boolean=ShareCrowdFits):TAmbientProfile;
function SpectatorProfileFor(const Base:TAmbientProfile;Seed:Cardinal;Slot:Integer;
  SharedFits:Boolean=ShareCrowdFits):TAmbientProfile;
function AmbientNextDelay(Seed:Cardinal;Encounter:Integer):Single;
function AmbientCanAppear(RiderDistance,CameraDistance:Single;InCamera:Boolean):Boolean;
implementation
uses Math,RiderAnimeWardrobe;
type TEntry=record
  Name:string[32];Sex,Height,Weight,Composition:Single;
  Hair:TRiderHairStyle;Skin,HairColor,Clothes,Outfit:Byte;
end;
type TSpectatorPhysique=record
  CatalogIndex:Integer;
  Weight,Composition,Waist:Single;
end;
type TBuild=record Inseam,Reach,Pelvis,Thigh,Calf:Single end;
const Builds:array[0..7] of TBuild=(
  (Inseam:0.446;Reach:0.326;Pelvis:0.036;Thigh:0.041;Calf:0.022),
  (Inseam:0.473;Reach:0.319;Pelvis:-0.023;Thigh:-0.032;Calf:0.008),
  (Inseam:0.457;Reach:0.314;Pelvis:0.058;Thigh:0.035;Calf:-0.019),
  (Inseam:0.469;Reach:0.335;Pelvis:0.012;Thigh:0.013;Calf:0.040),
  (Inseam:0.451;Reach:0.317;Pelvis:-0.034;Thigh:-0.024;Calf:-0.033),
  (Inseam:0.481;Reach:0.330;Pelvis:-0.011;Thigh:0.019;Calf:0.007),
  (Inseam:0.463;Reach:0.322;Pelvis:0.031;Thigh:-0.015;Calf:-0.024),
  (Inseam:0.453;Reach:0.334;Pelvis:0.009;Thigh:0.045;Calf:0.035));
type TShoulderShape=record Width,Slope:Single end;
const
  { Authored individual proportions, independent of sex, weight and outfit.
    Slope is a relative rest-girdle adjustment, not a clinical measurement.
    Most shoulders relax downwards; a few broad/square silhouettes remain. }
  Shoulders:array[0..AmbientCatalogCount-1]of TShoulderShape=(
    (Width:-0.035;Slope:11), (Width:-0.025;Slope:9),
    (Width: 0.025;Slope:4),  (Width:-0.010;Slope:8),
    (Width:-0.055;Slope:13), (Width:-0.040;Slope:10),
    (Width: 0.010;Slope:7),  (Width:-0.025;Slope:10),
    (Width:-0.045;Slope:12), (Width: 0.020;Slope:6),
    (Width: 0.050;Slope:2),  (Width:-0.005;Slope:8),
    (Width:-0.050;Slope:11), (Width:-0.015;Slope:9),
    (Width: 0.015;Slope:7),  (Width: 0.025;Slope:4),
    (Width: 0.030;Slope:6),  (Width:-0.045;Slope:12),
    (Width: 0.040;Slope:0),  (Width:-0.035;Slope:10),
    (Width:-0.020;Slope:9),  (Width:-0.025;Slope:11),
    (Width: 0.035;Slope:5),  (Width:-0.015;Slope:8),
    (Width:-0.050;Slope:12), (Width:-0.020;Slope:7),
    (Width: 0.055;Slope:3),  (Width: 0.010;Slope:6),
    (Width:-0.030;Slope:11), (Width: 0.015;Slope:8),
    (Width: 0.005;Slope:9),  (Width:-0.010;Slope:10)
  );
  { Separate stable pedestrian catalog: pairs are walking / running, each
    with its own body, hair, skin and everyday or sports clothing. }
  Catalog:array[0..AmbientCatalogCount-1]of TEntry=(
    (Name:'Maya Chen';Sex:1;Height:165;Weight:63;Composition:0.35;Hair:rhsPonytail;Skin:1;HairColor:0;Clothes:0;Outfit:2),
    (Name:'Daniel Costa';Sex:0;Height:178;Weight:70;Composition:0.75;Hair:rhsShort;Skin:2;HairColor:1;Clothes:1;Outfit:0),
    (Name:'Oliver Jensen';Sex:0;Height:186;Weight:92;Composition:0.35;Hair:rhsSwept;Skin:0;HairColor:2;Clothes:2;Outfit:0),
    (Name:'Amina Diallo';Sex:1;Height:172;Weight:61;Composition:0.70;Hair:rhsCoils;Skin:5;HairColor:0;Clothes:3;Outfit:2),
    (Name:'Sofia Rossi';Sex:1;Height:159;Weight:58;Composition:0.40;Hair:rhsBraid;Skin:2;HairColor:1;Clothes:4;Outfit:4),
    (Name:'Kenji Sato';Sex:0;Height:171;Weight:62;Composition:0.70;Hair:rhsSwept;Skin:1;HairColor:0;Clothes:5;Outfit:1),
    (Name:'Yusuf Demir';Sex:0;Height:175;Weight:81;Composition:0.45;Hair:rhsCurly;Skin:3;HairColor:0;Clothes:6;Outfit:3),
    (Name:'Emma Wilson';Sex:1;Height:168;Weight:60;Composition:0.65;Hair:rhsPonytail;Skin:0;HairColor:2;Clothes:7;Outfit:0),
    (Name:'Priya Sharma';Sex:1;Height:162;Weight:66;Composition:0.35;Hair:rhsLongBraid;Skin:3;HairColor:0;Clothes:1;Outfit:6),
    (Name:'Lucas Martin';Sex:0;Height:182;Weight:76;Composition:0.80;Hair:rhsShort;Skin:1;HairColor:1;Clothes:3;Outfit:2),
    (Name:'Noah Okafor';Sex:0;Height:183;Weight:87;Composition:0.55;Hair:rhsCoils;Skin:5;HairColor:0;Clothes:5;Outfit:5),
    (Name:'Elena Petrova';Sex:1;Height:170;Weight:63;Composition:0.60;Hair:rhsBraid;Skin:0;HairColor:1;Clothes:0;Outfit:1),
    (Name:'Hana Kim';Sex:1;Height:158;Weight:54;Composition:0.40;Hair:rhsMedium;Skin:1;HairColor:0;Clothes:7;Outfit:2),
    (Name:'Samuel Mensah';Sex:0;Height:179;Weight:72;Composition:0.75;Hair:rhsCoils;Skin:4;HairColor:0;Clothes:6;Outfit:0),
    (Name:'Mateo Garcia';Sex:0;Height:173;Weight:78;Composition:0.45;Hair:rhsParted;Skin:2;HairColor:1;Clothes:4;Outfit:7),
    (Name:'Zoe Campbell';Sex:1;Height:174;Weight:65;Composition:0.75;Hair:rhsPonytail;Skin:4;HairColor:0;Clothes:2;Outfit:2),
    (Name:'Nora Berg';Sex:1;Height:177;Weight:79;Composition:0.35;Hair:rhsSwept;Skin:0;HairColor:2;Clothes:6;Outfit:4),
    (Name:'Arjun Patel';Sex:0;Height:176;Weight:67;Composition:0.65;Hair:rhsShort;Skin:3;HairColor:0;Clothes:4;Outfit:1),
    (Name:'Thomas Weber';Sex:0;Height:180;Weight:86;Composition:0.40;Hair:rhsBald;Skin:1;HairColor:3;Clothes:0;Outfit:0),
    (Name:'Sara Hassan';Sex:1;Height:163;Weight:58;Composition:0.65;Hair:rhsBraid;Skin:3;HairColor:0;Clothes:5;Outfit:3),
    (Name:'Ana Silva';Sex:1;Height:166;Weight:68;Composition:0.40;Hair:rhsCurly;Skin:2;HairColor:1;Clothes:2;Outfit:2),
    (Name:'Joon Park';Sex:0;Height:181;Weight:73;Composition:0.70;Hair:rhsParted;Skin:1;HairColor:0;Clothes:7;Outfit:2),
    (Name:'Ibrahim Ali';Sex:0;Height:178;Weight:84;Composition:0.45;Hair:rhsShort;Skin:4;HairColor:0;Clothes:3;Outfit:5),
    (Name:'Lena Fischer';Sex:1;Height:167;Weight:59;Composition:0.70;Hair:rhsPonytail;Skin:0;HairColor:2;Clothes:1;Outfit:0),
    (Name:'Keiko Tanaka';Sex:1;Height:160;Weight:57;Composition:0.40;Hair:rhsSwept;Skin:1;HairColor:0;Clothes:5;Outfit:6),
    (Name:'Rafael Santos';Sex:0;Height:177;Weight:71;Composition:0.75;Hair:rhsCurly;Skin:3;HairColor:0;Clothes:0;Outfit:1),
    (Name:'Adam Kowalski';Sex:0;Height:184;Weight:91;Composition:0.35;Hair:rhsParted;Skin:0;HairColor:3;Clothes:1;Outfit:3),
    (Name:'Fatima Benali';Sex:1;Height:169;Weight:62;Composition:0.65;Hair:rhsBraid;Skin:3;HairColor:0;Clothes:2;Outfit:2),
    (Name:'Leila Haddad';Sex:1;Height:164;Weight:65;Composition:0.40;Hair:rhsMedium;Skin:2;HairColor:1;Clothes:7;Outfit:4),
    (Name:'David Brown';Sex:0;Height:185;Weight:80;Composition:0.70;Hair:rhsBald;Skin:4;HairColor:0;Clothes:4;Outfit:3),
    (Name:'Ben Taylor';Sex:0;Height:172;Weight:76;Composition:0.40;Hair:rhsShort;Skin:0;HairColor:1;Clothes:4;Outfit:7),
    (Name:'Isabel Moreno';Sex:1;Height:171;Weight:64;Composition:0.70;Hair:rhsPonytail;Skin:2;HairColor:1;Clothes:6;Outfit:0)
  );
  { Athletic spectator casting is separate from the everyday pedestrian
    catalog. Keep authored height, skeletal proportions and identity; fit the
    shared body AND garments through the normal static body morph, once when
    preparing the actor. Composition is an artistic soft/muscular blend, not
    a body-fat percentage. Individual values avoid identical silhouettes. }
  FemaleSpectatorPhysiques:array[0..15]of TSpectatorPhysique=(
    (CatalogIndex: 0;Weight:57;Composition:0.75;Waist:-0.060), { Maya }
    (CatalogIndex: 3;Weight:61;Composition:0.78;Waist:-0.035), { Amina }
    (CatalogIndex: 4;Weight:54;Composition:0.72;Waist:-0.055), { Sofia }
    (CatalogIndex: 7;Weight:58;Composition:0.76;Waist:-0.040), { Emma }
    (CatalogIndex: 8;Weight:56;Composition:0.73;Waist:-0.060), { Priya }
    (CatalogIndex:11;Weight:60;Composition:0.80;Waist:-0.035), { Elena }
    (CatalogIndex:12;Weight:51;Composition:0.72;Waist:-0.050), { Hana }
    (CatalogIndex:15;Weight:64;Composition:0.82;Waist:-0.030), { Zoe }
    (CatalogIndex:16;Weight:67;Composition:0.72;Waist:-0.055), { Nora }
    (CatalogIndex:19;Weight:55;Composition:0.76;Waist:-0.040), { Sara }
    (CatalogIndex:20;Weight:59;Composition:0.76;Waist:-0.065), { Ana }
    (CatalogIndex:23;Weight:58;Composition:0.78;Waist:-0.035), { Lena }
    (CatalogIndex:24;Weight:53;Composition:0.71;Waist:-0.045), { Keiko }
    (CatalogIndex:27;Weight:60;Composition:0.77;Waist:-0.040), { Fatima }
    (CatalogIndex:28;Weight:56;Composition:0.74;Waist:-0.060), { Leila }
    (CatalogIndex:31;Weight:62;Composition:0.80;Waist:-0.035)  { Isabel }
  );
  { The independent head morph moves the facial surface, lids and teeth
    together. Keep each person's proportions across changes of activity. }
  HeadShapes:array[0..AmbientCatalogCount-1]of Single=(
    0.81,0.24,0.04,0.58,0.96,0.36,0.17,0.73,
    0.67,0.09,0.28,0.88,0.76,0.46,0.12,0.57,
    0.94,0.34,0.05,0.80,0.65,0.41,0.20,0.98,
    0.71,0.14,0.38,0.84,0.61,0.02,0.31,0.91);
  Cloth:array[0..7]of TVector3=(
    (X:0.19;Y:0.43;Z:0.48),(X:0.70;Y:0.29;Z:0.17),(X:0.46;Y:0.37;Z:0.55),
    (X:0.69;Y:0.65;Z:0.43),(X:0.24;Y:0.35;Z:0.25),(X:0.72;Y:0.72;Z:0.67),
    (X:0.17;Y:0.28;Z:0.47),(X:0.66;Y:0.30;Z:0.39));
  Skin:array[0..5]of TVector3=(
    (X:0.88;Y:0.68;Z:0.54),(X:0.82;Y:0.61;Z:0.46),(X:0.74;Y:0.53;Z:0.37),
    (X:0.66;Y:0.44;Z:0.29),(X:0.54;Y:0.34;Z:0.22),(X:0.40;Y:0.25;Z:0.17));
  Hair:array[0..3]of TVector3=((X:0.08;Y:0.06;Z:0.04),(X:0.25;Y:0.14;Z:0.07),
    (X:0.62;Y:0.43;Z:0.22),(X:0.48;Y:0.47;Z:0.44));
function AmbientProfile(Index:Integer):TAmbientProfile;
var E:TEntry;
begin
  Index:=((Index mod AmbientCatalogCount)+AmbientCatalogCount)mod AmbientCatalogCount;
  E:=Catalog[Index];Result:=Default(TAmbientProfile);Result.CatalogIndex:=Index;
  Result.Name:=E.Name;Result.Kind:=TAmbientKind(Index mod 2);Result.Winter:=False;
  Result.Body:=DefaultRiderBody(E.Sex);Result.Body.HeightCm:=E.Height;
  Result.Body.WeightKg:=E.Weight;Result.Body.Composition:=E.Composition;Result.Body.HeadShape:=HeadShapes[Index];
  Result.Body.ShoulderWidth:=Shoulders[Index].Width;
  Result.Body.ShoulderSlope:=Shoulders[Index].Slope;
  Result.Body.CheekBreadth:=(((Index*7+2) mod 11)-5)/5;
  Result.Body.JawBreadth:=(((Index*3+Index div 4) mod 9)-4)/4;
  Result.Body.NoseProjection:=(((Index*5+1) mod 13)-6)/6;
  Result.Body.LipFullness:=(((Index*11+3) mod 17)-8)/8;
  Result.Body.EyeTilt:=(((Index*5+Index div 3) mod 11)-5)/5;
  with Builds[(Index*3+Index div 4) mod Length(Builds)] do begin
    Result.Body.InseamCm:=Result.Body.HeightCm*Inseam;
    Result.Body.ArmLengthCm:=Result.Body.HeightCm*Reach;
    Result.Body.PelvisWidth:=Pelvis;Result.Body.ThighSize:=Thigh;Result.Body.CalfSize:=Calf;
  end;
  Result.Hair:=E.Hair;Result.Headwear:=rhwNone;
  { Grooming belongs to the individual. Keep it when changing outfit,
    activity, season or the actor slot used to draw the person. }
  case Index of
    1,9:Result.Beard:=rbStubble;
    2,22:begin Result.Beard:=rbFull;Result.Mustache:=rmClassic end;
    14:Result.Beard:=rbShort;
    18:begin Result.Beard:=rbShort;Result.Mustache:=rmClassic end;
  end;
  Result.Colors[csSkin]:=Skin[E.Skin];Result.Colors[csHair]:=Hair[E.HairColor];
  Result.Colors[csJersey]:=Cloth[E.Clothes];
  Result.Colors[csShorts]:=Cloth[(E.Clothes+3)mod Length(Cloth)]*(0.30+0.15*(Index mod 3));
  Result.Colors[csSocks]:=Vector3(0.65,0.66,0.63);
  if Index mod 3=0 then Result.Colors[csBoots]:=Vector3(0.86,0.84,0.78)
  else if Index mod 3=1 then Result.Colors[csBoots]:=Vector3(0.12,0.14,0.17)
  else Result.Colors[csBoots]:=Cloth[(E.Clothes+5)mod Length(Cloth)]*0.70;
  Result.Colors[csGloves]:=Result.Colors[csSkin];
  Result.Outfit[0]:='tshirt';Result.Outfit[1]:='trousers';Result.Outfit[3]:='sneakers';
  if Result.Kind=akRunner then begin
    Result.Speed:=2.9+(Index div 2 mod 6)*0.17;
    case E.Outfit mod 4 of
      0:Result.Outfit[1]:='shorts';
      1:begin Result.Outfit[0]:='tank_top';Result.Headwear:=rhwCap end;
      2:begin
        Result.Outfit[0]:='tank_top';if E.Sex>=0.5 then Result.Outfit[0]:='crop_top';
        Result.Outfit[1]:='shorts';
      end;
      3:Result.Outfit[0]:='sweatshirt';
    end;
  end else begin
    Result.Speed:=1.10+(Index div 2 mod 6)*0.08;
    Result.Outfit[1]:='jeans';
    case E.Outfit of
      1:begin Result.Outfit[0]:='sweatshirt';Result.Outfit[1]:='trousers' end;
      2:begin Result.Outfit[0]:='crop_top';Result.Outfit[1]:='short_skirt' end;
      3:begin Result.Outfit[0]:='tank_top';Result.Outfit[1]:='shorts' end;
      4:Result.Outfit[1]:='short_skirt';
      5:Result.Outfit[2]:='jacket';
      6:begin Result.Outfit[0]:='tank_top';Result.Outfit[1]:='trousers' end;
      7:Result.Outfit[0]:='sweatshirt';
    end;
    if (Index mod 6=2) and (Result.Outfit[1]='jeans') then begin
      Result.Outfit[3]:='loafers';
      { The plain leather upper has no contrasting laces. Keep it
        distinguishable from the exposed ankle in a seated pose. }
      if Index mod 12=2 then Result.Colors[csBoots]:=Vector3(0.20,0.12,0.08)
      else Result.Colors[csBoots]:=Vector3(0.10,0.14,0.19);
    end;
  end;
end;
{ Eye pigment in linear RGB. Keep the same face when a person stops
  walking to cheer or the same outfit is shared by several profiles. }
procedure ApplyAmbientPortrait(C:TCharacterInstance;const Profile:TAmbientProfile);
const Iris:array[0..7,0..2] of Single=(
  (0.043,0.021,0.011),(0.112,0.051,0.023),(0.056,0.097,0.098),(0.126,0.090,0.037),
  (0.022,0.014,0.010),(0.050,0.069,0.042),(0.050,0.088,0.149),(0.071,0.030,0.016));
  Palette:array[0..AmbientCatalogCount-1] of Byte=(
    0,1,6,4,3,7,5,0, 2,7,4,1,0,3,6,1, 0,5,2,7,1,4,0,3, 5,0,6,7,2,0,3,1);
  { Linear accents for the iris and the sheen on the hair. Choose by
    identity so walking to the roadside or changing outfits keeps the
    same face. A zero weight leaves the default anime portrait intact. }
  Accent:array[0..7,0..2]of Single=(
    (0.28,0.15,0.84),(0.06,0.60,0.65),(0.15,0.38,0.91),(0.94,0.46,0.09),
    (0.78,0.16,0.46),(0.18,0.66,0.46),(0.50,0.20,0.89),(0.88,0.24,0.11));
var I,J:Integer;Brow,AnimeLook:TVector4;
begin
  I:=Profile.CatalogIndex;
  if (I<0) or (I>=AmbientCatalogCount) then Exit;
  J:=Palette[I];
  Brow:=Vector4(0.45+0.35*Profile.Body.EyeTilt,0.0195+0.0018*Profile.Body.HeadShape,
    1.03+0.23*Profile.Body.CheekBreadth+0.16*(1-Profile.Body.Sex),0.72-0.26*Profile.Colors[csHair].X);
  AnimeLook:=TVector4.Zero;
  if Profile.Body.Sex>=0.5 then
    AnimeLook:=Vector4(Accent[J,0],Accent[J,1],Accent[J,2],1);
  C.SetPortrait(Vector3(Iris[J,0],Iris[J,1],Iris[J,2]),Brow,AnimeLook);
  SetAnimeOutfit(C.Scene.RootNode,AnimeLook);
  C.HairStyle:=Profile.Hair;
  C.SetHeadAppearance(Profile.Headwear,Profile.Beard,Profile.Mustache);
end;

function SelectAmbientProfile(Kind:TAmbientKind;Seed:Cardinal):TAmbientProfile;
begin Result:=AmbientProfile(Integer(Seed mod (AmbientCatalogCount div 2))*2+Ord(Kind)) end;
procedure ColdWeatherOutfit(var Person:TAmbientProfile;Slot:Integer);
begin
  { Balance outer layers and hats within each group. Moving walkers can
    wear boots; runners retain their trainers. Keep the same body and hair. }
  Person.Winter:=True;
  Person.Headwear:=rhwNone;
  Person.Outfit[0]:='sweatshirt';Person.Outfit[1]:='trousers';
  Person.Outfit[2]:='';Person.Outfit[3]:='sneakers';Person.Outfit[4]:='';
  case Slot mod 8 of
    0,2,6,7:begin
      Person.Outfit[0]:='tshirt';Person.Outfit[1]:='jeans';Person.Outfit[2]:='jacket';
      if (Slot mod 8) in [0,6] then begin
        Person.Outfit[3]:='boots';Person.Outfit[4]:='beanie';
      end;
    end;
    1,3:begin
      Person.Outfit[1]:='jeans';Person.Outfit[4]:='beanie';
    end;
  end;
end;

function AmbientPoolProfile(Slot:Integer;Seed:Cardinal;Winter,SharedFits:Boolean):TAmbientProfile;
begin
  { Woman walker / man runner / man walker / woman runner. Every four
    slots are balanced without changing an authored identity afterwards. }
  { Pair authored groups with different silhouettes, including for seed zero.
    Sex and activity roles still repeat W-walk/M-run/M-walk/W-run. }
  Result:=AmbientProfile((Integer(Seed mod 8)xor(((Slot div 4)*2)mod 8))*4+Slot mod 4);
  { A garment combination needs a whole rig and a GPU driver. On phones
    keep the eight walkers' and runners' fitted bodies, with at most three
    summer and two winter meshes shared by the whole crowd. Assign clothes
    before looking up the mesh so a second copy is never loaded. }
  if Winter then begin
    if not SharedFits then ColdWeatherOutfit(Result,Slot)
    else if (Slot mod 8) in [0,2,6] then ColdWeatherOutfit(Result,0)
    else ColdWeatherOutfit(Result,4);
  end else if SharedFits then begin
    if Result.Kind=akRunner then begin
      if (Seed and 8)=0 then Result.Outfit[0]:='tshirt' else Result.Outfit[0]:='tank_top';
      Result.Outfit[1]:='shorts';
    end else if Slot>=4 then
      Result.Outfit:=AmbientProfile(Integer(Seed mod 8)*4+Slot mod 4).Outfit;
  end;
end;
function SpectatorProfileFor(const Base:TAmbientProfile;Seed:Cardinal;Slot:Integer;
  SharedFits:Boolean):TAmbientProfile;
const Tops:array[0..10,0..2] of Single=((0.54,0.25,0.18),(0.25,0.41,0.55),(0.64,0.57,0.43),
  (0.18,0.36,0.30),(0.48,0.24,0.36),(0.75,0.73,0.66),(0.28,0.32,0.41),(0.46,0.53,0.46),
  (0.73,0.48,0.25),(0.40,0.52,0.60),(0.25,0.24,0.26));
  Bottoms:array[0..7,0..2] of Single=((0.065,0.115,0.19),(0.28,0.22,0.16),(0.118,0.176,0.133),
   (0.20,0.29,0.40),(0.40,0.34,0.25),(0.095,0.083,0.11),(0.22,0.13,0.125),(0.064,0.075,0.095));
  Shoes:array[0..8,0..2] of Single=((0.095,0.11,0.14),(0.29,0.22,0.16),(0.54,0.53,0.48),
    (0.18,0.25,0.31),(0.28,0.16,0.16),(0.72,0.70,0.64),(0.17,0.18,0.17),
    (0.39,0.38,0.34),(0.22,0.25,0.22));
  { Families 0 and 2 (relative to the ride seed) are the eight walkers
    and runners. The other six provide one distinct face and build for
    each of the 24 spectators, retaining the sex and activity of the rig. }
  Families:array[0..5]of Integer=(5,1,6,3,7,4);
  ColdTops:array[0..12,0..2]of Single=((0.45,0.135,0.12),(0.14,0.25,0.32),
    (0.66,0.46,0.23),(0.23,0.30,0.20),(0.64,0.58,0.52),(0.255,0.14,0.23),
    (0.19,0.39,0.39),(0.49,0.23,0.16),(0.12,0.145,0.19),(0.40,0.49,0.56),
    (0.33,0.20,0.18),(0.52,0.54,0.41),(0.16,0.24,0.39));
var I,J,Family,Role:Integer;ColorKey:Cardinal;
begin
  Role:=Base.CatalogIndex mod 4;
  Family:=Families[(Slot div 4+Role*2+Integer((Seed shr 8) mod 6)) mod 6];
  Result:=AmbientProfile((Family xor Integer(Seed mod 8))*4+Role);
  Result.Outfit:=Base.Outfit;
  Result.Winter:=Base.Winter;
  ColorKey:=Cardinal(QWord(Seed)+QWord(Slot)*7);
  I:=ColorKey mod Length(Tops);
  J:=((ColorKey div 11) mod 31+ColorKey mod 73) mod Length(Bottoms);
  Result.Colors[csJersey]:=Vector3(Tops[I,0],Tops[I,1],Tops[I,2]);
  Result.Colors[csShorts]:=Vector3(Bottoms[J,0],Bottoms[J,1],Bottoms[J,2]);
  I:=(Integer(Seed mod Length(Shoes))+Slot*5) mod Length(Shoes);
  Result.Colors[csBoots]:=Vector3(Shoes[I,0],Shoes[I,1],Shoes[I,2]);
  if Base.Winter then begin
    Result.Headwear:=Base.Headwear;
    I:=(Integer(Seed mod Length(ColdTops))+Slot) mod Length(ColdTops);
    Result.Colors[csJersey]:=Vector3(ColdTops[I,0],ColdTops[I,1],ColdTops[I,2]);
    if Base.Outfit[1]='jeans' then
      Result.Colors[csShorts]:=Result.Colors[csShorts]*0.39+Vector3(0.026,0.053,0.098);
    Result.Colors[csBoots]:=Result.Colors[csBoots]*0.72;
  end;
  { Reuse the fitted stream already bound to this outfit and role.
    Appearance, animation, props and per-instance colours stay individual. }
  if SharedFits then begin Result.Body:=Base.Body;Exit end;
  if Result.Body.Sex<0.5 then Exit;
  for I:=0 to High(FemaleSpectatorPhysiques)do
    if FemaleSpectatorPhysiques[I].CatalogIndex=Result.CatalogIndex then begin
      Result.Body.WeightKg:=FemaleSpectatorPhysiques[I].Weight;
      Result.Body.Composition:=FemaleSpectatorPhysiques[I].Composition;
      Result.Body.WaistSize:=FemaleSpectatorPhysiques[I].Waist;
      Break;
    end;
end;
function AmbientNextDelay(Seed:Cardinal;Encounter:Integer):Single;
begin Result:=8+((QWord(Seed)+QWord(Max(0,Encounter))*7919)mod 10) end;
function AmbientCanAppear(RiderDistance,CameraDistance:Single;InCamera:Boolean):Boolean;
begin
  Result:=(RiderDistance>=45)and(RiderDistance<=180)and(CameraDistance>=45)and
    (not InCamera or(CameraDistance>=100));
end;
end.

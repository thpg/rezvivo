unit CharacterArchetypes;
{$mode objfpc}{$H+}

{ Ready assets shared by every human activity. A hit creates a spatial handle
  and parameters only. Import, fitting, wardrobe construction and shader
  preparation must finish before Publish; incomplete assets are never visible.
  Keys describe geometry/material compatibility, not rider identity or activity. }
interface

uses Classes, SysUtils, fpjson, CharacterRender;

type
  TCharacterActivity = (caCycling, caWalking, caRunning);

  TCharacterArchetypeStats = record
    Publications, Hits, Misses, Instances, Evictions: QWord;
    ResidentAssets: Integer;
  end;

  TCharacterPopulationInstance = class(TCharacterRenderInstance)
  public
    { Activity is simulation input, never an asset key. }
    Activity: TCharacterActivity;
  end;

  TCharacterArchetypes = class
  private
    type TEntry = record
      Key: String;
      Asset: ICharacterRenderAsset;
      Used: QWord;
    end;
    var
      FEntries: array of TEntry;
      FSerial: QWord;
      FCapacity: Integer;
      FStats: TCharacterArchetypeStats;
    function Find(const Key: String): Integer;
  public
    constructor Create(Capacity: Integer = 16);
    procedure Publish(const Key: String; const Asset: ICharacterRenderAsset);
    function Acquire(const Key: String): ICharacterRenderAsset;
    function Instantiate(const Key: String; Owner: TComponent;
      Activity: TCharacterActivity): TCharacterPopulationInstance;
    procedure Clear;
    function Statistics: TCharacterArchetypeStats;
  end;

{ PreparedProfile is the complete canonical geometry configuration, including
  CPU-fitted body/garment/equipment and baked textures. Do not put phase, world
  placement, name/account or shader dye here. Refit = a new asset generation. }
function CharacterArchetypeKey(const ResourceRevision, PreparedProfile: String): String;
{ Numeric anatomy and garment choices are profile/actor parameters. Legacy
  skeleton factors and material multipliers remain compatibility constraints. }
function CharacterTopologyKey(const ResourceRevision:string;Section:TJSONObject=nil):string;


implementation

uses MD5;

function CharacterArchetypeKey(const ResourceRevision, PreparedProfile: String): String;
begin
  Result:='character-draw-v1:'+MD5Print(MD5String(
    IntToStr(Length(ResourceRevision))+':'+ResourceRevision+
    IntToStr(Length(PreparedProfile))+':'+PreparedProfile));
end;

function CharacterTopologyKey(const ResourceRevision:string;Section:TJSONObject):string;
const Fields:array[0..9]of string=('bulk','belly','heightScale','legLen','armLen',
  'shoulderWidth','pelvisWidth','torsoLen','roughnessK','metallicK');
var O:TJSONObject;I:Integer;V:Double;
begin
  O:=TJSONObject.Create;
  try
    for I:=0 to High(Fields)do begin
      if I<3 then V:=0 else V:=1;
      if Section<>nil then V:=Section.Get(Fields[I],V);
      O.Add(Fields[I],V);
    end;
    Result:=CharacterArchetypeKey(ResourceRevision,'character-topology-v3:'+O.AsJSON);
  finally O.Free end;
end;

constructor TCharacterArchetypes.Create(Capacity: Integer);
begin
  inherited Create;
  if Capacity<1 then raise EArgumentException.Create('Character asset capacity must be positive');
  FCapacity:=Capacity;
end;

function TCharacterArchetypes.Find(const Key: String): Integer;
var I: Integer;
begin
  for I:=0 to High(FEntries) do if FEntries[I].Key=Key then Exit(I);
  Result:=-1;
end;

procedure TCharacterArchetypes.Publish(const Key: String; const Asset: ICharacterRenderAsset);
var I,J: Integer;
begin
  if (Key='') or (Asset=nil) then raise EArgumentException.Create('Invalid character asset');
  I:=Find(Key);
  if I<0 then begin
    if Length(FEntries)<FCapacity then begin
      I:=Length(FEntries);SetLength(FEntries,I+1);
    end else begin
      I:=0;
      for J:=1 to High(FEntries) do if FEntries[J].Used<FEntries[I].Used then I:=J;
      Inc(FStats.Evictions);
    end;
  end;
  { Old live instances and collected frames retain their generation. }
  FEntries[I].Asset:=Asset;FEntries[I].Key:=Key;
  Inc(FSerial);FEntries[I].Used:=FSerial;Inc(FStats.Publications);
end;

function TCharacterArchetypes.Acquire(const Key: String): ICharacterRenderAsset;
var I: Integer;
begin
  I:=Find(Key);
  if I<0 then begin Inc(FStats.Misses);Exit(nil) end;
  Inc(FStats.Hits);Inc(FSerial);FEntries[I].Used:=FSerial;
  Result:=FEntries[I].Asset;
end;

function TCharacterArchetypes.Instantiate(const Key: String; Owner: TComponent;
  Activity: TCharacterActivity): TCharacterPopulationInstance;
var A: ICharacterRenderAsset;
begin
  A:=Acquire(Key);
  if A=nil then raise EInvalidOperation.Create('Character archetype is not prepared: '+Key);
  Result:=TCharacterPopulationInstance.Create(Owner);
  try Result.Bind(A);Result.Activity:=Activity;
  except Result.Free;raise end;
  Inc(FStats.Instances);
end;

procedure TCharacterArchetypes.Clear;
begin FEntries:=nil end;

function TCharacterArchetypes.Statistics: TCharacterArchetypeStats;
begin Result:=FStats;Result.ResidentAssets:=Length(FEntries) end;

end.

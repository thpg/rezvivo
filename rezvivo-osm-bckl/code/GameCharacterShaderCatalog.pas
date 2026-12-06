unit GameCharacterShaderCatalog;
{$mode objfpc}{$H+}

interface

uses Classes, CastleViewport, BikeParametric, GameRiderShaderWarmup;

type
  { Loading-only representatives of the bundled material families. These
    are never published as people in the ride. Profiles, names, colours,
    poses and dimensions are data, not additional catalogue entries. }
  TCharacterShaderCatalog=class
  private
    FOwner:TComponent;
    FBike:TBikeInstance;
    FIndex,FCount:Integer;
    FRestart,FCapsulePrepared:Boolean;
    FWarmup:TRiderShaderWarmup;
    procedure ContextClose(Sender:TObject);
    procedure ReleasePrototype;
    function Build(Index:Integer):TBikeInstance;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Invalidate;
    function Step(Viewport:TCastleViewport;ShadowMode:TBikeShadowMode):Boolean;
  end;

implementation

uses SysUtils, Math, fpjson, CastleApplicationProperties, AppSettings, GameBikeAvatar,
  GameRiderWardrobe, BikeFamilies, RiderBodyParameters, RiderTripo, RiderHair,
  RiderHeadAppearance, CharacterGpuProgramPreparation;

constructor TCharacterShaderCatalog.Create;
begin
  inherited;
  FWarmup:=TRiderShaderWarmup.Create;
  FCount:=Max(WardrobeShaderVariantCount,Ord(High(TBikeFamily))+1);
  ApplicationProperties.OnGLContextCloseObject.Add(@ContextClose);
end;

destructor TCharacterShaderCatalog.Destroy;
begin
  ApplicationProperties.OnGLContextCloseObject.Remove(@ContextClose);
  FWarmup.Free;
  ReleasePrototype;
  inherited;
end;

procedure TCharacterShaderCatalog.ContextClose(Sender:TObject);
begin FIndex:=0;FRestart:=True end;

procedure TCharacterShaderCatalog.ReleasePrototype;
begin
  FreeAndNil(FBike);
  FreeAndNil(FOwner);
end;

procedure TCharacterShaderCatalog.Invalidate;
begin
  FIndex:=0;FRestart:=False;FCapsulePrepared:=False;
  FWarmup.Finish;
  ReleasePrototype;
end;

function TCharacterShaderCatalog.Build(Index:Integer):TBikeInstance;
var Config,Rider:TJSONObject;Path,Json:string;Presets:TWardrobePresets;
  Head:TRiderHeadwear;Beard:TRiderBeard;Mustache:TRiderMustache;
begin
  Presets:=WardrobeShaderVariant(Index mod WardrobeShaderVariantCount);
  Path:=WardrobeRiderPathFor(ResolveRiderGlbPath('castle-data:/avatars/RIDER.glb'),Presets);
  Config:=TJSONObject.Create;
  try
    Config.Add('params',TJSONObject.Create(['Preset',
      BikeFamilySlugs[TBikeFamily(Index mod(Ord(High(TBikeFamily))+1))]]));
    Rider:=TJSONObject.Create(['path',Path]);Config.Add('tripoRider',Rider);
    Rider.Add('body',WriteRiderBody(DefaultRiderBody));
    Json:=Config.AsJSON;
    FOwner:=TComponent.Create(nil);
    Result:=LoadBikeInstanceFromJSONString(Json,FOwner,15,40,80,False);
    try
      Result.UseCharacterActors:=True;
      Result.ClothDyePresetMode:=cdmShader;
      { A representative must not evict a live definition or pin another
        complete fitted body in the global character cache. Programs alone
        survive ReleasePrototype through the context's resident library. }
      Result.CharacterDefinitionCacheEnabled:=False;
      AttachTripoRiderFromJSON(Result,Json);
      if not Result.HasTripoRider then
        raise EReadError.Create('Cannot prepare bundled character materials: '+Result.TripoRiderError);
      Head:=TRiderHeadwear(Index mod(Ord(High(TRiderHeadwear))+1));
      if Presets[4]<>''then Head:=rhwNone;
      Beard:=TRiderBeard(Index mod(Ord(High(TRiderBeard))+1));
      Mustache:=TRiderMustache(Index mod(Ord(High(TRiderMustache))+1));
      Result.TripoRider.HairStyle:=TRiderHairStyle(1+Index mod Ord(High(TRiderHairStyle)));
      Result.TripoRider.SetHeadAppearance(Head,Beard,Mustache);
      Result.AnimateFrame(Single(0));
      Result.PublishCharacterDefinition;
      Result.CommitCharacter;
    except Result.Free;raise end;
  finally Config.Free end;
end;

function TCharacterShaderCatalog.Step(Viewport:TCastleViewport;
  ShadowMode:TBikeShadowMode):Boolean;
var B:TBikeInstance;
begin
  if FRestart then Invalidate;
  Result:=FIndex>=FCount;
  if Result then Exit;
  if FBike=nil then begin
    FBike:=Build(FIndex);
    Exit(False);
  end;
  B:=FBike;
  B.ShadowMode:=ShadowMode;
  if not FCapsulePrepared then
  begin
    { Resource look-ahead may visit the hidden capsule receiver. Prepare the
      real receiver under the ride's render state before sealing the library,
      without switching the visible bike into capsule mode. }
    FCapsulePrepared:=FWarmup.Step(Viewport,B.Group,B.CapsuleShadowSceneForPreparation,nil);
    if FCapsulePrepared then FWarmup.Finish;
    Exit(False);
  end;
  if not FWarmup.PrepareCompute(B.ReadRider) then Exit(False);
  { Whole bicycle plus its actor packet: native bike and instanced person,
    all LODs, both colour and depth, using the actual ride lights. }
  if FWarmup.Step(Viewport,B.Group,B.Group,B.RiderScene)then begin
    Inc(FIndex);
    FWarmup.Finish;
    ReleasePrototype;
  end;
  Result:=FIndex>=FCount;
end;

end.

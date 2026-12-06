unit BikeGeometryLib;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Generics.Collections,
  BikeParametric, BikeFamilies;

type
  { Original family geometry for one size; all dimensions are millimetres. }
  TBikeGeometryData = record
    Size: string;
    HeadTubeAngle: Single;
    SeatTubeAngle: Single;
    ChainstayLength: Single;
    Wheelbase: Single;
    BBDrop: Single;
    Stack: Single;
    Reach: Single;
    SeatTubeLength: Single;
    HeadTubeLength: Single;
    EffectiveTopTubeLength: Single;
    ForkRake: Single;
    ForkAxleToCrown: Single;
    TopTubeSlope: Single;
    SeatTubeLengthToTT: Single;
    TopTubeHTRatio: Single;
    DownTubeHTRatio: Single;
    HasJunctionRatios: Boolean;
    StemLength: Single;
    StemAngle: Single;
    StemAngleValid: Boolean;
    CrankLength: Single;
    HandlebarWidth: Single;
    WheelBSD: Single;
    TireWidth: Single;
    TireOuterDiameter: Single;
  end;

  TBikeModelInfo = record
    Family: TBikeFamily;
    BrandName: string;
    BikeName: string;
    VersionName: string;
    BuildName: string;
    BarType: string;
    SuspensionType: string;
    ForkTravel: Single;
    RearTravel: Single;
    CategoryName: string;
    FixedGear:Boolean;
    ChainringTeeth,RearSprocketTeeth:Integer;
  end;

  TBikeGeometryList = specialize TList<TBikeGeometryData>;

function BikeCatalogLocation: string;
function BikeModelDisplayName(const FileName: string): string;
function BikeModelCaption(const Info: TBikeModelInfo;
  const FallbackFile: string): string;
function IsCatalogBikeId(const APath: string): Boolean;
procedure ScanBikeCatalog(APaths, ANames: TStrings);
function LoadBikeModel(const FileName: string;
  out ModelInfo: TBikeModelInfo;
  out Geometries: TBikeGeometryList): Boolean;
function CollectBikeSizes(Geometries: TBikeGeometryList;
  ASizes: TStrings): Integer;
function FindBikeGeometry(Geometries: TBikeGeometryList;
  const ASize: string; out Geo: TBikeGeometryData): Boolean;
procedure ConfigureBikeGeometry(Inst: TBikeInstance;
  const Geo: TBikeGeometryData; const Info: TBikeModelInfo);
procedure ApplyGeometryToBikeInstance(Inst: TBikeInstance;
  const Geo: TBikeGeometryData; const Info: TBikeModelInfo);
function ApplyBikeModel(Inst: TBikeInstance;
  const FileName, ASize: string): Boolean;
procedure ReadFitAdjustments(Inst: TBikeInstance;
  out SeatExt, SaddleOffset, Spacers, StemLen: Single);
procedure ApplyFitAdjustments(Inst: TBikeInstance;
  SeatExt, SaddleOffset, Spacers, StemLen: Single);
procedure ReadFrameStackReach(Inst: TBikeInstance;
  out StackMm, ReachMm: Single);

{ Deprecated source compatibility; these do not import geometry. }
function InsightsCatalogDir: string;
function InsightsDisplayName(const FileName: string): string;
function InsightsModelCaption(const Info: TBikeModelInfo;
  const FallbackFile: string): string;
function IsBikeInsightsPath(const APath: string): Boolean;
procedure ScanInsightsCatalog(APaths, ANames: TStrings);
function ExtractBikeInsights(const FileName: string;
  out ModelInfo: TBikeModelInfo;
  out Geometries: TBikeGeometryList): Boolean;
function CollectInsightSizes(Geometries: TBikeGeometryList;
  ASizes: TStrings): Integer;
function FindInsightGeometry(Geometries: TBikeGeometryList;
  const ASize: string; out Geo: TBikeGeometryData): Boolean;
function ApplyInsightsFileToBikeInstance(Inst:TBikeInstance;const FileName,ASize:string):Boolean;

implementation

uses
  Math, fpjson, jsonparser, BikeCatalogNames,
  CastleURIUtils,
  BikeParametric_Frame,
  BikeParametric_Fork,
  BikeParametric_Wheel,
  BikeParametric_Seat,
  BikeParametric_DropBar,
  BikeParametric_FlatBar,
  BikeParametric_Crankset, BikeParametric_Drivetrain;

{ A small generated catalogue replaces copied model geometry. The old API
  names remain as source compatibility wrappers for standalone editors. }
function BikeCatalogLocation: string;
begin Result := 'built-in REZVIVO families' end;

function BikeModelDisplayName(const FileName: string): string;
var F: TBikeFamily;
begin
  BikeFamilyFromId(NormalizeBikeId(FileName), F);
  Result := 'REZVIVO ' + BikeFamilyCaptions[F];
end;

function BikeModelCaption(const Info: TBikeModelInfo;
  const FallbackFile: string): string;
begin Result := 'REZVIVO ' + BikeFamilyCaptions[Info.Family] end;

function IsCatalogBikeId(const APath: string): Boolean;
var F: TBikeFamily;
begin
  Result := BikeFamilyFromId(APath,F) or
    (Pos('bike_jsons',LowerCase(APath))>0);
end;

procedure ScanBikeCatalog(APaths, ANames: TStrings);
var F: TBikeFamily;
begin
  if APaths=nil then Exit;
  APaths.Clear;if ANames<>nil then ANames.Clear;
  for F:=Low(F) to High(F) do begin
    APaths.Add(BikeFamilyId(F));
    if ANames<>nil then ANames.Add('REZVIVO '+BikeFamilyCaptions[F]);
  end;
end;

function LoadBikeModel(const FileName: string;
  out ModelInfo: TBikeModelInfo; out Geometries: TBikeGeometryList): Boolean;
var F: TBikeFamily; I: Integer; D,HA,SA: Single; G: TBikeGeometryData;
begin
  ModelInfo:=Default(TBikeModelInfo);Geometries:=nil;
  if not BikeFamilyFromId(FileName,F) then begin
    { Only old catalogue selections are migrated here, never arbitrary files. }
    if Pos('bike_jsons',LowerCase(FileName))=0 then Exit(False);
    BikeFamilyFromId(NormalizeBikeId(FileName),F);
  end;
  ModelInfo.Family:=F;ModelInfo.BrandName:='REZVIVO';
  ModelInfo.BikeName:=BikeFamilyCaptions[F];
  ModelInfo.CategoryName:=BikeFamilySlugs[F];
  ModelInfo.BarType:='drop';ModelInfo.SuspensionType:='rigid';
  if F in [bfHardtail,bfFullSuspension,bfCity] then ModelInfo.BarType:='flat';
  ModelInfo.FixedGear:=F=bfFixed;
  ModelInfo.ChainringTeeth:=50;ModelInfo.RearSprocketTeeth:=18;
  case F of
    bfRoadAntique:ModelInfo.ChainringTeeth:=48;
    bfTT,bfTriathlon:ModelInfo.ChainringTeeth:=52;
    bfGravel:ModelInfo.ChainringTeeth:=42;
    bfCity:ModelInfo.ChainringTeeth:=38;
    bfHardtail,bfFullSuspension:begin
      ModelInfo.ChainringTeeth:=32;ModelInfo.SuspensionType:='front';
      ModelInfo.ForkTravel:=120;
      if F=bfFullSuspension then begin
        ModelInfo.ForkTravel:=140;ModelInfo.RearTravel:=140;
        ModelInfo.SuspensionType:='full';
      end;
    end;
  end;
  Geometries:=TBikeGeometryList.Create;
  for I:=0 to High(BikeSizeNames) do begin
    D:=I-2;G:=Default(TBikeGeometryData);G.Size:=BikeSizeNames[I];
    G.Stack:=555+26*D;G.Reach:=385+11*D;G.SeatTubeLength:=500+28*D;
    G.HeadTubeAngle:=EnsureRange(73+0.35*D,71.5,73.5);
    G.SeatTubeAngle:=74-0.25*D;G.ChainstayLength:=410+2*D;
    G.BBDrop:=72;G.ForkAxleToCrown:=375;G.ForkRake:=45;
    G.WheelBSD:=622;G.TireWidth:=28;G.StemLength:=95+5*D;
    G.StemAngle:=6;G.StemAngleValid:=True;
    G.HandlebarWidth:=EnsureRange(400+10*D,380,440);
    G.CrankLength:=EnsureRange(170+2.5*D,160,175);
    G.HasJunctionRatios:=True;G.TopTubeHTRatio:=0.14;G.DownTubeHTRatio:=0.18;
    case F of
      bfRoadAntique:begin
        G.Stack:=560+27*D;G.Reach:=382+11*D;G.HeadTubeAngle:=72.5+0.2*D;
        G.SeatTubeAngle:=73;G.ChainstayLength:=425+2*D;
        G.BBDrop:=70;G.ForkRake:=50;G.TireWidth:=28;
      end;
      bfTT,bfTriathlon:begin
        G.Stack:=520+25*D;G.Reach:=402+12*D;G.SeatTubeLength:=500+25*D;
        G.SeatTubeAngle:=76;G.HeadTubeAngle:=73;G.ChainstayLength:=412;
        G.StemLength:=80+5*D;G.StemAngle:=-6;G.ForkRake:=43;
        if F=bfTriathlon then begin
          G.Stack:=G.Stack+25;G.SeatTubeAngle:=78;G.StemAngle:=0;
          G.ChainstayLength:=418;G.TireWidth:=30;
        end;
      end;
      bfGravel:begin
        G.Stack:=585+26*D;G.Reach:=385+12*D;G.SeatTubeLength:=490+28*D;
        G.HeadTubeAngle:=71+0.25*D;G.SeatTubeAngle:=74;
        G.ChainstayLength:=435+2*D;G.BBDrop:=75;
        G.ForkAxleToCrown:=410;G.ForkRake:=50;G.TireWidth:=45;
        G.StemLength:=80+5*D;G.HandlebarWidth:=440+10*D;
      end;
      bfFixed:begin
        G.Stack:=535+26*D;G.Reach:=390+11*D;
        G.HeadTubeAngle:=74;G.SeatTubeAngle:=75;G.ChainstayLength:=400;
        G.BBDrop:=55;G.ForkRake:=35;G.TireWidth:=25;
      end;
      bfHardtail,bfFullSuspension:begin
        G.Stack:=620+16*D;G.Reach:=440+23*D;G.SeatTubeLength:=420+25*D;
        G.HeadTubeAngle:=68.5;G.SeatTubeAngle:=75;G.ChainstayLength:=435+2*D;
        G.BBDrop:=60;G.ForkAxleToCrown:=530;G.ForkRake:=44;
        G.TireWidth:=58;G.StemLength:=45;G.StemAngle:=0;
        G.HandlebarWidth:=760+10*D;
        if F=bfFullSuspension then begin
          G.Stack:=G.Stack+5;G.Reach:=G.Reach+5;
          G.HeadTubeAngle:=66.5;G.SeatTubeAngle:=76;
          G.ChainstayLength:=440+2*D;G.BBDrop:=40;
          G.ForkAxleToCrown:=550;G.TireWidth:=62;
        end;
      end;
      bfCity:begin
        G.Stack:=640+22*D;G.Reach:=355+10*D;G.SeatTubeLength:=460+28*D;
        G.HeadTubeAngle:=70;G.SeatTubeAngle:=72;G.ChainstayLength:=460+2*D;
        G.BBDrop:=65;G.ForkAxleToCrown:=430;G.ForkRake:=55;G.TireWidth:=45;
        G.StemLength:=70;G.StemAngle:=30;G.HandlebarWidth:=620+10*D;
        G.TopTubeHTRatio:=0.35;
      end;
    end;
    HA:=DegToRad(G.HeadTubeAngle);SA:=DegToRad(G.SeatTubeAngle);
    { The renderer uses horizontal chainstay projection. Derive head tube
      and wheelbase from the same equations as the skeleton, not a second
      independently interpolated geometry table. }
    G.HeadTubeLength:=(G.Stack-G.BBDrop+G.ForkRake*Cos(HA))/Sin(HA)-G.ForkAxleToCrown;
    G.Wheelbase:=G.ChainstayLength+G.Reach+
      (G.ForkAxleToCrown+G.HeadTubeLength)*Cos(HA)+G.ForkRake*Sin(HA);
    G.EffectiveTopTubeLength:=G.Reach+G.Stack/Tan(SA);
    if F=bfRoadAntique then
      G.SeatTubeLength:=(G.Stack-G.HeadTubeLength*Sin(HA)*G.TopTubeHTRatio)/Sin(SA);
    G.SeatTubeLengthToTT:=G.SeatTubeLength*0.96;
    if F=bfRoadAntique then G.SeatTubeLengthToTT:=G.SeatTubeLength;
    if F=bfCity then G.SeatTubeLengthToTT:=G.SeatTubeLength*0.62;
    G.TireOuterDiameter:=G.WheelBSD+2*G.TireWidth;
    Geometries.Add(G);
  end;
  Result:=True;
end;

function CollectBikeSizes(Geometries: TBikeGeometryList; ASizes: TStrings): Integer;
var G: TBikeGeometryData;
begin
  Result:=0;if ASizes=nil then Exit;ASizes.Clear;
  if Geometries<>nil then for G in Geometries do ASizes.Add(G.Size);
  Result:=ASizes.Count; { XS..XXL order, never alphabetic sorting }
end;

function FindBikeGeometry(Geometries: TBikeGeometryList;
  const ASize: string; out Geo: TBikeGeometryData): Boolean;
var
  Item: TBikeGeometryData;
begin
  Result := False;
  Geo := Default(TBikeGeometryData);
  if Geometries = nil then Exit;
  if ASize <> '' then
    for Item in Geometries do
      if SameText(Item.Size, ASize) then
      begin
        Geo := Item;
        Exit(True);
      end;
  if Geometries.Count > 0 then
  begin
    Geo := Geometries[0];
    Exit(True);
  end;
end;

procedure ConfigureBikeGeometry(Inst: TBikeInstance;
  const Geo: TBikeGeometryData; const Info: TBikeModelInfo);
var Fr: TFrameComponent; Fk: TForkComponent; W: TWheelComponent;
  Seat: TSeatComponent; Cr: TCranksetComponent; Dr: TDrivetrainComponent;
  Drop: TDropBarComponent; Flat: TFlatBarComponent;
  I: Integer; C,Defaults: TBikeComponent; Obj:TJSONObject; Preset:string;
begin
  if Inst=nil then Exit;
  Preset:=BikeFamilySlugs[Info.Family];
  Inst.EnsureComponents(TBikeInstance.PrepareBuildComps(Preset));
  { A type switch must not retain the previous bicycle's suspension, tubes,
    external model, brake or drivetrain flags. Never reset rider/animation. }
  for I:=0 to Inst.ComponentCount-1 do begin
    C:=Inst.Component(I);
    if not ((C is TFrameComponent) or (C is TForkComponent) or
      (C is TWheelComponent) or (C is TSeatComponent) or
      (C is TCranksetComponent) or (C is TDrivetrainComponent) or
      (C is TDropBarComponent) or (C is TFlatBarComponent)) then Continue;
    Defaults:=TBikeComponentClass(C.ClassType).Create;Obj:=TJSONObject.Create;
    try Defaults.ParamsToJSON(Obj);C.ParamsFromJSON(Obj);
    finally Obj.Free;Defaults.Free end;
  end;
  Fr:=TFrameComponent(Inst.Component(TFrameComponent));
  Fk:=TForkComponent(Inst.Component(TForkComponent));
  W:=TWheelComponent(Inst.Component(TWheelComponent));
  Seat:=TSeatComponent(Inst.Component(TSeatComponent));
  Cr:=TCranksetComponent(Inst.Component(TCranksetComponent));
  Dr:=TDrivetrainComponent(Inst.Component(TDrivetrainComponent));
  Drop:=TDropBarComponent(Inst.Component(TDropBarComponent));
  Flat:=TFlatBarComponent(Inst.Component(TFlatBarComponent));
  Fr.HeadTubeAngle:=Geo.HeadTubeAngle;Fr.SeatTubeAngle:=Geo.SeatTubeAngle;
  Fr.ChainstayLength:=Geo.ChainstayLength;Fr.Wheelbase:=Geo.Wheelbase;
  Fr.BBDrop:=Geo.BBDrop;Fr.Stack:=Geo.Stack;Fr.Reach:=Geo.Reach;
  Fr.EffectiveTopTubeLength:=Geo.EffectiveTopTubeLength;
  Fr.SeatTubeLength:=Geo.SeatTubeLength;Fr.HeadTubeLength:=Geo.HeadTubeLength;
  Fr.TopTubeHTRatio:=Geo.TopTubeHTRatio;Fr.DownTubeHTRatio:=Geo.DownTubeHTRatio;
  Fr.TopTubeSeatRatio:=Geo.SeatTubeLengthToTT/Geo.SeatTubeLength;
  Fr.RearTravel:=Info.RearTravel;
  Fk.ForkAxleToCrown:=Geo.ForkAxleToCrown;Fk.ForkRake:=Geo.ForkRake;
  Fk.StemLength:=Geo.StemLength;Fk.StemAngle:=Geo.StemAngle;
  Fk.ForkTravel:=Info.ForkTravel;Fk.HeadsetSpacer:=20;
  W.WheelRadius:=Geo.TireOuterDiameter/2;W.TireWidth:=Geo.TireWidth/2;
  W.FrontRimHeight:=50;W.RearRimHeight:=50;W.SpokeCount:=24;
  W.DiscBrakes:=not (Info.Family in [bfRoadAntique,bfFixed,bfCity]);
  W.RimBrakes:=Info.Family in [bfRoadAntique,bfCity];
  W.VBrakes:=Info.Family=bfCity;
  W.KnobbyTires:=Info.Family in [bfGravel,bfHardtail,bfFullSuspension];
  Seat.UseModel:=True;Seat.SeatpostExtension:=150;
  Cr.UseModels:=False;
  Cr.ApplyPreset('road');Dr.ApplyPreset('road');
  if Info.Family in [bfHardtail,bfFullSuspension] then begin
    Cr.ApplyPreset('mtb');Dr.ApplyPreset('mtb');
    Cr.QFactorHalf:=MTB_QFACTOR_HALF;
    Fr.DownTubeDia:=44;Fr.SeatTubeDia:=34;Fr.TopTubeDia:=32;Fr.HeadTubeDia:=56;
    Fr.ChainstayDia:=24;Fr.SeatstayDia:=16;Fr.BBShellWidth:=73;
    Fr.RearDropoutSpacing:=148;Fr.FrontDropoutSpacing:=110;
    Fk.ForkBladeDia:=36;Fk.ForkTipDia:=20;Fk.StemDia:=28;
    Seat.SeatpostDia:=31.6;W.FrontRimHeight:=25;W.RearRimHeight:=25;W.SpokeCount:=28;
  end;
  if Info.FixedGear then begin
    Cr.ApplyPreset('fixed');Dr.ApplyPreset('fixed');
    Dr.CassetteTeeth[0]:=Info.RearSprocketTeeth;Fr.RearDropoutSpacing:=120;
  end;
  Cr.CrankLength:=Geo.CrankLength;
  Cr.ChainringTeeth:=Info.ChainringTeeth;
  Cr.InnerChainringTeeth:=34;
  if Info.Family=bfRoadAntique then Cr.InnerChainringTeeth:=38;
  if Info.Family in [bfTT,bfTriathlon]then Cr.InnerChainringTeeth:=36;
  Cr.SingleChainring:=Info.Family in [bfFixed,bfGravel,bfHardtail,bfFullSuspension,bfCity];
  { Own frame/transmission geometry; the authored contact models for the
    saddle and ordinary drop bar remain available independently of the frame. }
  Cr.UseModels:=False;Cr.CrankTexturePathR:='';Cr.CrankTexturePathL:='';
  Dr.CassetteTexturePath:='';
  if Drop<>nil then begin
    Drop.ShowHoods:=not Info.FixedGear;
    Drop.AeroBars:=IsAeroBikePreset(Preset);
    Drop.UseModel:=Drop.ShowHoods and not Drop.AeroBars;
    Drop.BarWidth:=Geo.HandlebarWidth;
    Drop.AeroRise:=40;Drop.AeroReach:=240;Drop.AeroSpacing:=180;
    Drop.AeroGripAngle:=35;Drop.AeroPadLength:=100;Drop.AeroPadTilt:=7;
    if Info.Family=bfTriathlon then begin
      Drop.AeroRise:=75;Drop.AeroReach:=250;Drop.AeroSpacing:=200;
      Drop.AeroGripAngle:=50;Drop.AeroPadLength:=120;Drop.AeroPadTilt:=12;
    end;
    if Info.Family=bfGravel then begin Drop.BarDrop:=115;Drop.BarReach:=70;Drop.Flare:=14 end;
  end;
  if Flat<>nil then Flat.FlatBarWidth:=Geo.HandlebarWidth;
  case Info.Family of
    bfRoadAntique:begin
      Fr.DownTubeDia:=29;Fr.SeatTubeDia:=28.6;Fr.TopTubeDia:=25.4;Fr.HeadTubeDia:=32;
      Fr.ChainstayDia:=18;Fr.SeatstayDia:=12;Fk.ForkBladeDia:=18;Fk.ForkTipDia:=11;
      Seat.SeatpostDia:=25.4;Drop.BarDrop:=145;Drop.BarReach:=95;Drop.HoodLength:=78;
      Drop.ModelURL:='bike/dropbar-classic.glb';Drop.ModelHasStem:=False;
      W.FrontRimHeight:=22;W.RearRimHeight:=22;W.SpokeCount:=32;
    end;
    bfTT,bfTriathlon:begin
      Fr.AeroTubeRatio:=2.1;Fr.DownTubeDia:=34;Fr.SeatTubeDia:=30;
      Fr.SeatStayJctHeight:=Geo.SeatTubeLength*0.70;
      W.FrontRimHeight:=60;W.RearRimHeight:=80;W.SpokeCount:=20;
      Seat.SaddleLength:=240;Seat.SaddleOffset:=15;
    end;
    bfGravel:begin W.FrontRimHeight:=35;W.RearRimHeight:=35;W.SpokeCount:=28 end;
    bfCity:begin
      Flat.FlatBarRise:=90;Flat.FlatBarSweep:=35;
      Fr.DownTubeDia:=34;Fr.TopTubeDia:=28;Seat.SaddleWidth:=175;
      Fr.SeatStayJctHeight:=Geo.SeatTubeLength*0.96;
      W.FrontRimHeight:=25;W.RearRimHeight:=25;W.SpokeCount:=32;
    end;
  end;
  Inst.Preset:=Preset;
end;

procedure ApplyGeometryToBikeInstance(Inst: TBikeInstance;
  const Geo: TBikeGeometryData; const Info: TBikeModelInfo);
begin
  if Inst=nil then Exit;
  ConfigureBikeGeometry(Inst,Geo,Info);
  Inst.BuildWithLOD(TBikeInstance.PrepareBuildComps(Inst.Preset),
    Inst.LastBuildColors,nil,15,40,80);
end;

function ApplyBikeModel(Inst: TBikeInstance;
  const FileName, ASize: string): Boolean;
var
  Info: TBikeModelInfo;
  Geos: TBikeGeometryList;
  Geo: TBikeGeometryData;
begin
  Result := False;
  if Inst = nil then Exit;
  Geos := nil;
  try
    if not LoadBikeModel(FileName, Info, Geos) then Exit;
    if not FindBikeGeometry(Geos, NormalizeBikeSize(ASize,Info.Family), Geo) then Exit;
    ApplyGeometryToBikeInstance(Inst, Geo, Info);
    Result := True;
  finally
    Geos.Free;
  end;
end;

procedure ReadFitAdjustments(Inst: TBikeInstance;
  out SeatExt, SaddleOffset, Spacers, StemLen: Single);
var
  Seat: TSeatComponent;
  Fork: TForkComponent;
begin
  SeatExt := 150;
  SaddleOffset := 0;
  Spacers := 20;
  StemLen := 100;
  if Inst = nil then Exit;
  Seat := TSeatComponent(Inst.Component(TSeatComponent));
  Fork := TForkComponent(Inst.Component(TForkComponent));
  if Seat <> nil then
  begin
    SeatExt := Seat.SeatpostExtension;
    SaddleOffset := Seat.SaddleOffset;
  end;
  if Fork <> nil then
  begin
    Spacers := Fork.HeadsetSpacer;
    StemLen := Fork.StemLength;
  end;
end;

procedure ApplyFitAdjustments(Inst: TBikeInstance;
  SeatExt, SaddleOffset, Spacers, StemLen: Single);
var
  Seat: TSeatComponent;
  Fork: TForkComponent;
begin
  if Inst = nil then Exit;
  Seat := TSeatComponent(Inst.Component(TSeatComponent));
  Fork := TForkComponent(Inst.Component(TForkComponent));
  if Seat <> nil then
  begin
    Seat.SeatpostExtension := SeatExt;
    Seat.SaddleOffset := SaddleOffset;
  end;
  if Fork <> nil then
  begin
    Fork.HeadsetSpacer := Spacers;
    Fork.StemLength := StemLen;
  end;
  Inst.RebuildGroup(BSG_FRAME, True);
end;

procedure ReadFrameStackReach(Inst: TBikeInstance;
  out StackMm, ReachMm: Single);
var
  Frame: TFrameComponent;
begin
  StackMm := 0;
  ReachMm := 0;
  if Inst = nil then Exit;
  Frame := TFrameComponent(Inst.Component(TFrameComponent));
  if Frame = nil then Exit;
  StackMm := Frame.Stack;
  ReachMm := Frame.Reach;
end;


function InsightsCatalogDir:string; begin Result:=BikeCatalogLocation end;
function InsightsDisplayName(const FileName:string):string; begin Result:=BikeModelDisplayName(FileName) end;
function InsightsModelCaption(const Info:TBikeModelInfo;const FallbackFile:string):string; begin Result:=BikeModelCaption(Info,FallbackFile) end;
function IsBikeInsightsPath(const APath:string):Boolean; begin Result:=IsCatalogBikeId(APath) end;
procedure ScanInsightsCatalog(APaths,ANames:TStrings); begin ScanBikeCatalog(APaths,ANames) end;
function ExtractBikeInsights(const FileName:string;out ModelInfo:TBikeModelInfo;out Geometries:TBikeGeometryList):Boolean; begin Result:=LoadBikeModel(FileName,ModelInfo,Geometries) end;
function CollectInsightSizes(Geometries:TBikeGeometryList;ASizes:TStrings):Integer; begin Result:=CollectBikeSizes(Geometries,ASizes) end;
function FindInsightGeometry(Geometries:TBikeGeometryList;const ASize:string;out Geo:TBikeGeometryData):Boolean; begin Result:=FindBikeGeometry(Geometries,ASize,Geo) end;
function ApplyInsightsFileToBikeInstance(Inst:TBikeInstance;const FileName,ASize:string):Boolean; begin Result:=ApplyBikeModel(Inst,FileName,ASize) end;

end.

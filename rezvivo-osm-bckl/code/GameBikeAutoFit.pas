unit GameBikeAutoFit;
{$mode objfpc}{$H+}

interface

uses Classes, BikeParametric, RiderBodyParameters, BikeGeometryLib, BikeFamilies;

type
  TAutomaticBikeFit = record
    SizeIndex: Integer;
    SeatExt, SaddleOffset, Spacers, Stem, CockpitScore: Single;
    Limited: Boolean;
  end;

function ChooseRiderBikeSize(Geometries: TBikeGeometryList; Sizes: TStrings;
  const Body: TRiderBodyParameters; FlatBar: Boolean): Integer;
function ChooseFamilyBikeSize(Geometries:TBikeGeometryList;Sizes:TStrings;
  const Body:TRiderBodyParameters;Family:TBikeFamily):Integer;
function FitCatalogBike(Bike: TBikeInstance; Geometries: TBikeGeometryList;
  Sizes: TStrings; const Info: TBikeModelInfo; const Body: TRiderBodyParameters;
  out Fit: TAutomaticBikeFit): Boolean;

{ Configure the persistent components BEFORE building any geometry/LOD.
  This is a starting road fit for generated riders, not a change to the
  player's saved fit. All dimensions here are millimetres. }
procedure AutoFitRoadBike(Bike: TBikeInstance; const Body: TRiderBodyParameters);
procedure AutoFitFamilyBike(Bike:TBikeInstance;const Body:TRiderBodyParameters;
  Family:TBikeFamily);

implementation

uses SysUtils, Math, fpjson, BikeParametric_Frame, BikeParametric_Fork,
  BikeParametric_Seat, BikeParametric_Crankset, BikeParametric_DropBar;

procedure RoadFrameTargets(const Body:TRiderBodyParameters;
  out Stack,Reach,SeatTube,Arms:Single);
var P:TRiderBodyParameters;Inseam,Torso:Single;
begin
  P:=NormalizeRiderBody(Body);Inseam:=10*RiderBodyInseamCm(P);
  Arms:=10*RiderBodyArmCm(P);Torso:=10*P.HeightCm-Inseam;
  SeatTube:=5*Round(Inseam*0.63/5);
  Stack:=EnsureRange(505+(Inseam-740)*0.70,490,665);
  Reach:=EnsureRange(380+0.20*(Torso-950+Arms-565),340,430);
end;

function ChooseFamilyBikeSize(Geometries:TBikeGeometryList;Sizes:TStrings;
  const Body:TRiderBodyParameters;Family:TBikeFamily):Integer;
var I:Integer;G:TBikeGeometryData;Stack,Reach,SeatTube,Arms,Score,Best:Single;
begin
  Result:=-1;if(Geometries=nil)or(Sizes=nil)then Exit;
  RoadFrameTargets(Body,Stack,Reach,SeatTube,Arms);
  case Family of
    bfRoadAntique:Stack:=Stack+5;
    bfTT:begin Stack:=Stack-35;Reach:=Reach+17 end;
    bfTriathlon:begin Stack:=Stack-10;Reach:=Reach+17 end;
    bfGravel:Stack:=Stack+30;
    bfFixed:begin Stack:=Stack-20;Reach:=Reach+5 end;
    bfHardtail:begin Stack:=Stack+65;Reach:=Reach+55;SeatTube:=SeatTube-80 end;
    bfFullSuspension:begin Stack:=Stack+70;Reach:=Reach+60;SeatTube:=SeatTube-80 end;
    bfCity:begin Stack:=Stack+85;Reach:=Reach-30;SeatTube:=SeatTube-40 end;
  end;
  Best:=Infinity;
  for I:=0 to Sizes.Count-1 do begin
    if not FindBikeGeometry(Geometries,Sizes[I],G)then Continue;
    if(G.Stack<=0)or(G.Reach<=0)or(G.SeatTubeLength<=0)then Continue;
    Score:=Sqr((G.Stack-Stack)/35)+Sqr((G.Reach-Reach)/25)+
      0.35*Sqr((G.SeatTubeLength-SeatTube)/60);
    if Score<Best then begin Best:=Score;Result:=I end;
  end;
end;

function ChooseRiderBikeSize(Geometries:TBikeGeometryList;Sizes:TStrings;
  const Body:TRiderBodyParameters;FlatBar:Boolean):Integer;
begin
  if FlatBar then Result:=ChooseFamilyBikeSize(Geometries,Sizes,Body,bfHardtail)
  else Result:=ChooseFamilyBikeSize(Geometries,Sizes,Body,bfRoad);
end;

function FitCatalogBike(Bike:TBikeInstance;Geometries:TBikeGeometryList;
  Sizes:TStrings;const Info:TBikeModelInfo;const Body:TRiderBodyParameters;
  out Fit:TAutomaticBikeFit):Boolean;
var G:TBikeGeometryData;Snapshot,O:TJSONObject;I:Integer;Saved:TBikePlaybackState;
    OldPreset:string;OldFlat:Boolean;
begin
  Result:=False;Fit:=Default(TAutomaticBikeFit);Fit.SizeIndex:=-1;
  if(Bike=nil)or not Bike.HasTripoRider then Exit;
  Fit.SizeIndex:=ChooseFamilyBikeSize(Geometries,Sizes,Body,Info.Family);
  if(Fit.SizeIndex<0)or not FindBikeGeometry(Geometries,Sizes[Fit.SizeIndex],G)then Exit;
  Snapshot:=TJSONObject.Create;Saved:=Bike.CaptureReplay;OldPreset:=Bike.Preset;
  OldFlat:=Bike.BarType=btFlat;
  try
    for I:=0 to Bike.ComponentCount-1 do begin
      O:=TJSONObject.Create;Snapshot.Add(Bike.Component(I).ComponentName,O);
      Bike.Component(I).ParamsToJSON(O);
    end;
    try
      ApplyGeometryToBikeInstance(Bike,G,Info);
      if not Bike.FitSaddleToRider(35,True)then
        raise Exception.Create('Could not fit the saddle to the rider rig');
      if not Bike.FitCockpitToRider(Fit.CockpitScore)then
        raise Exception.Create('Could not fit the cockpit to the rider rig');
      ReadFitAdjustments(Bike,Fit.SeatExt,Fit.SaddleOffset,Fit.Spacers,Fit.Stem);
      Fit.Limited:=(Fit.SeatExt<10.5)or(Fit.SeatExt>399.5)or(Fit.CockpitScore>8);
      Result:=True;
    except
      if OldFlat then Bike.EnsureComponents(MTBComponents)
      else Bike.EnsureComponents(RoadBikeComponents);
      Bike.AssignComponentStateFromJSON(Snapshot);Bike.Preset:=OldPreset;
      if OldFlat then Bike.BuildWithLOD(MTBComponents,Bike.LastBuildColors,nil,15,40,80)
      else Bike.BuildWithLOD(RoadBikeComponents,Bike.LastBuildColors,nil,15,40,80);
      raise;
    end;
  finally
    Bike.RestoreReplay(Saved);Snapshot.Free;
  end;
end;

procedure AutoFitRoadBike(Bike:TBikeInstance;const Body:TRiderBodyParameters);
begin AutoFitFamilyBike(Bike,Body,bfRoad) end;

procedure AutoFitFamilyBike(Bike:TBikeInstance;const Body:TRiderBodyParameters;
  Family:TBikeFamily);
var Geos:TBikeGeometryList;Sizes:TStringList;Info:TBikeModelInfo;I:Integer;
begin
  Geos:=nil;Sizes:=TStringList.Create;
  try
    if not LoadBikeModel(BikeFamilyId(Family),Info,Geos)then Exit;
    CollectBikeSizes(Geos,Sizes);
    I:=ChooseFamilyBikeSize(Geos,Sizes,Body,Family);
    if I>=0 then ConfigureBikeGeometry(Bike,Geos[I],Info);
  finally Sizes.Free;Geos.Free end;
end;

end.

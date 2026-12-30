unit Osm3dRoadsideTrees;

{$mode objfpc}{$H+}

{ OSM tree rows and road centre lines have independent accuracy. Keep
  placements tied to the final, graded mesh. This runs once at tile bake.
  The source geographic identity, species and crown variant stay fixed. }
interface

uses Osm3dGeoMath, Osm3dOsmData, Osm3dGeomVegetation, Osm3dGroundSurfaceQuery;

type
  TPlantPlacementStats=record
    Grounded,Shifted,Omitted:Integer;
    MaximumDelta:Single;
  end;

function GroundRoadsidePlants(Dataset:TOSMDataset;Projection:TLocalProjection;
  Ground:TGroundSurfaceQuery;var Plants:TTreeInstanceArray):TPlantPlacementStats;

implementation

uses Math, CastleVectors, Osm3dGroundComposite, Osm3dPlacementMask,
  Osm3dGenerationProgress, Osm3dVergePlacement;

const
  TravelSurface:TGroundMaterialSet=[GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE];

function GroundRoadsidePlants(Dataset:TOSMDataset;Projection:TLocalProjection;
  Ground:TGroundSurfaceQuery;var Plants:TTreeInstanceArray):TPlantPlacementStats;
type
  TMove=record Index,Proposal:Integer; Point:TVector3 end;
var I,J,K,Count,Dest:Integer; Hit:TSurfaceHit; D:Single;
    Moves:array of TMove; Mask:TPlacementMask;
begin
  Result:=Default(TPlantPlacementStats);
  if (Length(Plants)=0) or (Ground=nil) then Exit;
  Moves:=nil;Count:=0;Mask:=nil;
  try
    for I:=0 to High(Plants) do begin
      if (I and 1023)=0 then CheckGenerationCancelled;
      if not Ground.Sample(Plants[I].X,Plants[I].Z,Hit,False,Plants[I].Y) then Continue;
      D:=Abs(Hit.Position.Y-Plants[I].Y);
      if D>0.03 then Inc(Result.Grounded);
      Result.MaximumDelta:=Max(Result.MaximumDelta,D);
      Plants[I].Y:=Hit.Position.Y;
      { NearMaterials tests the same stratum. A bridge above the roots
        or a covered road below the park is not a ground-level street. }
      if not (Hit.MaterialId in TravelSurface) and
         ((Plants[I].MappedTreeKey=0) or
          not Ground.NearMaterials(Hit.Position,0.22,TravelSurface)) then Continue;
      if Count>=Length(Moves) then SetLength(Moves,Max(8,Count*2));
      Moves[Count].Index:=I;Moves[Count].Proposal:=-1;
      if (Plants[I].MappedTreeKey<>0) and
         FindVerge(Hit,Ground,vpPlant,0.46,Moves[Count].Point) then begin
        if Mask=nil then Mask:=TPlacementMask.Create(ppRoadsideTree);
        Moves[Count].Proposal:=Mask.ProposalCount;
        with Moves[Count].Point do Mask.AddSite(X,Z,Plants[I].MappedTreeKey,True);
      end;
      Inc(Count);
    end;
    if Count=0 then Exit;
    if Mask<>nil then begin
      J:=0;
      for I:=0 to High(Plants) do
        if (J<Count) and (I=Moves[J].Index) then Inc(J)
        else Mask.ExcludePoint(Plants[I].X,Plants[I].Z,1.58,1.58);
      Mask.MaskMap(Dataset,Projection);
    end;
    J:=0;Dest:=0;
    for I:=0 to High(Plants) do begin
      if (J<Count) and (I=Moves[J].Index) then begin
        K:=J;Inc(J);
        if (Moves[K].Proposal<0) or not Mask.AcceptedSite(Moves[K].Proposal) then begin
          Inc(Result.Omitted);
          Continue;
        end;
        Plants[I].X:=Moves[K].Point.X;
        Plants[I].Y:=Moves[K].Point.Y;
        Plants[I].Z:=Moves[K].Point.Z;
        Inc(Result.Shifted);
      end;
      if Dest<>I then Plants[Dest]:=Plants[I];
      Inc(Dest);
    end;
    if Dest<Length(Plants) then SetLength(Plants,Dest);
  finally
    Mask.Free;
  end;
end;
end.

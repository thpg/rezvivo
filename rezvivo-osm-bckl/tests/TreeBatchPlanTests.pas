program TreeBatchPlanTests;
{$mode objfpc}{$H+}
uses SysUtils,CastleVectors,CastleBoxes,Osm3dTileX3D,Osm3dGeoMath,
  Osm3dGeoTileGrid,Osm3dSceneAssembler,Osm3dStreamingMap,Osm3dProceduralVegetation;

procedure Check(Ok:Boolean;const Why:string);
begin
  if not Ok then raise Exception.Create(Why);
end;

var
  Grid:TGeoTileGrid;
  Projection:TLocalProjection;
  Graph:TAssembledScenes;
  Plan:TTreeBatchPlan;
  Renderer:TOsmProceduralVegetation;
  Records,SingleTile:TTileTreeRecArray;
  Positions:array[0..2] of TVector3;
  IDs:array[0..2] of TGeoTileId;
  Box,Actual:TBox3D;
  I,K:Integer;
begin
  Grid:=TGeoTileGrid.Create(13,256,55.73);
  Projection:=TLocalProjection.Create(TLatLon.Make(55.73,37.61),52.0);
  Graph:=TAssembledScenes.Create;
  Renderer:=TOsmProceduralVegetation.Create(nil);
  Plan:=nil;
  try
    SetLength(Graph.Tiles,3);
    for I:=0 to 2 do begin
      IDs[I]:=Grid.TileAt(Projection.Unproject(13000*(I-1),0));
      Positions[I]:=Projection.Project(Grid.TileCenter(IDs[I]));
      Graph.Tiles[I].HasTileId:=I<2;
      Graph.Tiles[I].TileId:=IDs[I];
    end;
    Check(not IDs[0].Equals(IDs[1]) and not IDs[1].Equals(IDs[2]),'Fixture tile overlap');
    Plan:=TTreeBatchPlan.Create(Graph);
    FreeAndNil(Graph);
    SetLength(Records,600);SetLength(SingleTile,200);
    for I:=0 to High(Records) do begin
      K:=I mod 3;
      Records[I].X:=Positions[K].X+(I mod 77);
      Records[I].Y:=6;
      Records[I].Z:=Positions[K].Z-(I mod 164);
      Records[I].Scale:=1;
      Records[I].Seed:=I mod 5;
      Records[I].IsShrub:=Odd(I);
      if K=0 then SingleTile[I div 3]:=Records[I];
    end;
    Plan.Build(Records,Projection,Grid);
    Records:=nil;
    Check((Length(Plan.Parts)=3) and (Plan.Parts[2]=nil),'Accepted an inactive tile');
    for I:=0 to 1 do Check((Plan.Parts[I]<>nil) and (Plan.Parts[I].Count=200),
      'Dropped or duplicated entries');
    Renderer.AddTile(SingleTile,Positions[0].X,Positions[0].Z,Projection);
    Box:=Renderer.LocalBoundingBox;
    Check(not Box.IsEmpty,'No bounds after synchronous add');
    Renderer.AdoptTile(Plan.Parts[0],Positions[0].X,Positions[0].Z);
    Check(Plan.Parts[0].Count=0,'Cell ownership was not transferred');
    FreeAndNil(Plan); { Drop the unmounted second tile. }
    Actual:=Renderer.LocalBoundingBox;
    for K:=0 to 1 do Check((Actual.Data[K]-Box.Data[K]).Length<0.00001,
      'Prepared cells differ from immediate mounting');
    Renderer.RemoveTile(Positions[0].X,Positions[0].Z);
    Check(Renderer.LocalBoundingBox.IsEmpty,'Retained cells after removal');
  finally
    Plan.Free;
    Renderer.Free;
    Graph.Free;
    Projection.Free;
    Grid.Free;
  end;
  WriteLn('PASS tree ID snapshot, inactive tile, cell adoption, bounds and eviction');
end.

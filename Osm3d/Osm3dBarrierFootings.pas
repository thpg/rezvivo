unit Osm3dBarrierFootings;

{$mode objfpc}{$H+}

{ OSM retaining walls may run diagonally across a cut or the side of
  a staircase. Their tops follow the survey. Their footings must meet
  the final triangulated slope, also between consecutive OSM nodes. }
interface

uses Osm3dOsmData, Osm3dGeomFences, Osm3dGroundSurfaceQuery;

procedure GroundRetainingWalls(const Fences:TFenceMeshes;
  Data:TOSMDataset; Query:TGroundSurfaceQuery);

implementation

uses Math, CastleVectors, Osm3dGeomMesh, Osm3dGeomRoads, Osm3dOsmTagUtils;

procedure GroundRetainingWalls(const Fences:TFenceMeshes;
  Data:TOSMDataset; Query:TGroundSurfaceQuery);
const
  SampleM=0.16;
  EmbedM=0.04;
var
  Mesh:TMesh;
  V:TMeshVertexArray;
  Anchor:TFenceTileAnchor;
  Way:TOSMWay;
  Barrier,Levels:string;
  A,B,Sample:TVector3;
  Hit:TSurfaceHit;
  I,K,N:Integer;
  Delta,Height:Single;

  procedure Lower(Index:Integer);
  var P:TVector3;UV:TVector2;
  begin
    P:=V[Index].Position;P.Y-=Delta;
    UV:=V[Index].UV;UV.Y-=Delta/Height;
    Mesh.SetVertexPosition(Index,P);
    Mesh.SetVertexUV(Index,UV)
  end;

begin
  if (Data=nil) or (Query=nil) then Exit;
  Mesh:=Fences.Fences[Ord(fmStone)];if Mesh=nil then Exit;
  V:=Mesh.Vertices;
  for Anchor in Fences.TileAnchors do begin
    if (Anchor.Material<>Ord(fmStone)) or (Anchor.VertStart<0) or
       (Anchor.VertEnd>Mesh.VertexCount) or (Anchor.VertEnd<=Anchor.VertStart) or
       ((Anchor.VertEnd-Anchor.VertStart) mod 4<>0) then Continue;
    Way:=Data.FindWay(V[Anchor.VertStart].OsmId);
    if Way=nil then Continue;
    Barrier:=Way.Tags.GetLower('barrier');
    Levels:=Way.Tags.GetLower('level');
    if ((Barrier<>'retaining_wall') and (Barrier<>'wall')) or
       ((Levels<>'') and (Pos(';0;',';'+Levels+';')=0)) or
       OsmWayIsBridge(Way.Tags) or OsmWayIsTunnel(Way.Tags) or
       (ParseOSMMeters(Way.Tags.Get('min_height'),1)>0) then Continue;
    { EmitPiece gives every section four private vertices. Lower the two
      base corners together to preserve the scale and phase of the stone.
      Neither the crest, a portal opening, nor a neighbouring panel moves. }
    I:=Anchor.VertStart;
    while I<Anchor.VertEnd do begin
      A:=V[I].Position;B:=V[I+1].Position;
      Height:=V[I+3].Position.Y-A.Y;
      if (Height>0.05) and (V[I+2].Position.Y>B.Y) and
         (V[I].UV.Y=0) and (V[I+1].UV.Y=0) then begin
        N:=EnsureRange(Ceil(Hypot(A.X-B.X,A.Z-B.Z)/SampleM),1,64);
        Delta:=0;
        for K:=0 to N do begin
          Sample:=A+(B-A)*(K/N);
          if Query.Sample(Sample.X,Sample.Z,Hit,False,Sample.Y) then
            Delta:=Max(Delta,Sample.Y-Hit.Position.Y)
        end;
        if (Delta>0.008) and (Delta<12) then begin
          Delta+=EmbedM;
          Lower(I);Lower(I+1)
        end
      end;
      Inc(I,4)
    end
  end
end;
end.

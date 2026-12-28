unit Osm3dUnderstory;
{$mode objfpc}{$H+}{$Q-}{$R-}

{ Bake sparse clusters only beside mapped groups of trees and the edge of a
  wood. Test the final road cuts, not the heightmap from before grading.
  No extra per-frame placement, textures or scene nodes. }
interface

uses Osm3dGeoMath, Osm3dOsmData, Osm3dGeomVegetation, Osm3dGroundSurfaceQuery;

function AppendUnderstory(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery; var Plants:TForestBuildResult):Integer;

implementation

uses Math, Generics.Collections, Osm3dGroundComposite, Osm3dPlacementMask,
  Osm3dProceduralTreeData, Osm3dGenerationProgress;

const NeighbourRadius=23.0;

type
  THeads=specialize TDictionary<Int64,Integer>;
  TSite=record
    X,Y,Z,H:Single;
    Key:Cardinal;
  end;

function Cell(X,Z:Integer):Int64;inline;
begin
  Result:=(Int64(X) shl 32) or Cardinal(Z)
end;

function AppendUnderstory(Dataset:TOSMDataset; Proj:TLocalProjection;
  Ground:TGroundSurfaceQuery; var Plants:TForestBuildResult):Integer;
var Mask:TPlacementMask; Heads:THeads; Links:array of Integer;
    Sites:array of TSite; I,X,Z,N:Integer; P:TTreeInstance; LL:TLatLon;

  function InGrove(Index:Integer):Boolean;
  var U,V,A,B,J:Integer; R:Single;
  begin
    with Plants.Trees[Index] do begin
      U:=Floor(X/NeighbourRadius); V:=Floor(Z/NeighbourRadius);
      for A:=U-1 to U+1 do for B:=V-1 to V+1 do
        if Heads.TryGetValue(Cell(A,B),J) then while J>=0 do begin
          R:=Sqr(X-Plants.Trees[J].X)+Sqr(Z-Plants.Trees[J].Z);
          if (R>=9) and (R<Sqr(NeighbourRadius)) and (Abs(Y-Plants.Trees[J].Y)<5.0) then Exit(True);
          J:=Links[J]
        end;
    end;
    Result:=False
  end;

  procedure Offer(X,Z,H,Y:Single;Key:Cardinal);
  var G:TSurfaceHit; J:Integer;
  begin
    if not Ground.Sample(X,Z,G,False,Y) or (G.Normal.Y<0.92) or
       (Abs(G.Position.Y-Y)>2.05) or
       not (G.MaterialId in [GROUND_MAT_GRASS,GROUND_MAT_FOREST_FLOOR]) then Exit;
    if Ground.NearMaterials(G.Position,1.35+0.38*H,
         [GROUND_MAT_PAVEMENT..GROUND_MAT_WATER,GROUND_MAT_ROAD_SAND..GROUND_MAT_ROAD_DIRT]) then Exit;
    J:=Mask.ProposalCount;
    if J=Length(Sites) then SetLength(Sites,Max(32,J*2));
    Sites[J].X:=X; Sites[J].Z:=Z; Sites[J].Y:=G.Position.Y;
    Sites[J].H:=H; Sites[J].Key:=Key;
    Mask.AddSite(X,Z,Key,True);
  end;

  procedure Cluster(Index:Integer);
  var T:TTreeInstance; K,Member:Cardinal; A,R,S,C,F,H,BX,BZ,Arc,Reach:Double;
      G:TSurfaceHit; J:Integer;
  begin
    T:=Plants.Trees[Index]; K:=T.MappedTreeKey;
    if K<>0 then begin
      if (PlacementJitter(K,601)>0.54) or not InGrove(Index) then Exit;
    end else begin
      { Exclude the interior of a dense wood as well as isolated garden
        trees. The test only runs for a small subset of possible roots. }
      K:=PlacementMix(Cardinal(T.Procedural.LatE7)) xor Cardinal(T.Procedural.LonE7);
      if (PlacementJitter(K,602)>0.28) or
         not Ground.Sample(T.X,T.Z,G,False,T.Y) or (G.MaterialId<>GROUND_MAT_FOREST_FLOOR) or
         not Ground.NearMaterial(G.Position,10,GROUND_MAT_GRASS) then Exit;
    end;
    A:=2*Pi*PlacementJitter(K,603);SinCos(A,S,C);
    R:=3.15+1.85*PlacementJitter(K,604);
    BX:=T.X+C*R; BZ:=T.Z+S*R;
    H:=0.9+0.72*PlacementJitter(K,605);
    Offer(BX,BZ,H,T.Y,K);
    { Volunteers originate in different sectors of the parent canopy.
      A straight row reads as a hedge, especially without leaves in winter. }
    for J:=1 to 3 do begin
      Member:=PlacementMix(K xor Cardinal(620+J));
      if PlacementJitter(Member,606)>1.02-0.18*J then Continue;
      Arc:=A+(J-1)*(2*Pi/3)+1.08*(PlacementJitter(Member,607)-0.5);
      Reach:=1.08+0.93*Sqr(PlacementJitter(Member,608));
      F:=0.49+0.49*PlacementJitter(Member,609);
      SinCos(Arc,S,C);
      Offer(BX+C*Reach,BZ+S*Reach,Max(0.52,F*H),T.Y,Member);
    end;
  end;

begin
  Result:=0;
  if (Dataset=nil) or (Proj=nil) or (Ground=nil) or (Length(Plants.Trees)=0) then Exit;
  Mask:=TPlacementMask.Create(ppUnderstory);
  try
    Heads:=THeads.Create;
    try
      SetLength(Links,Length(Plants.Trees));
      for I:=0 to High(Plants.Trees) do begin
        P:=Plants.Trees[I];
        if P.MappedTreeKey=0 then Continue;
        X:=Floor(P.X/NeighbourRadius); Z:=Floor(P.Z/NeighbourRadius);
        if not Heads.TryGetValue(Cell(X,Z),Links[I]) then Links[I]:=-1;
        Heads.AddOrSetValue(Cell(X,Z),I)
      end;
      for I:=0 to High(Plants.Trees) do begin
        if (I and 1023)=0 then CheckGenerationCancelled;
        Cluster(I)
      end;
    finally Heads.Free end;
    if Mask.ProposalCount=0 then Exit;
    for I:=0 to High(Plants.Trees) do with Plants.Trees[I] do Mask.ExcludePoint(X,Z,2.2,2.2);
    for I:=0 to High(Plants.Shrubs) do with Plants.Shrubs[I] do Mask.ExcludePoint(X,Z,1.95,1.95);
    Mask.MaskMap(Dataset,Proj);
    N:=Length(Plants.Shrubs);
    SetLength(Plants.Shrubs,N+Mask.ProposalCount);
    for I:=0 to Mask.ProposalCount-1 do if Mask.AcceptedSite(I) then begin
      P:=Default(TTreeInstance);
      P.X:=Sites[I].X; P.Y:=Sites[I].Y; P.Z:=Sites[I].Z;
      P.Scale:=Sites[I].H; P.Rotation:=2*Pi*PlacementJitter(Sites[I].Key,610);
      LL:=Proj.Unproject(P.X,P.Z);
      P.Procedural:=ClassifyTreeTag('{"natural":"scrub"}',LL,True,True,P.Y,P.Scale);
      Plants.Shrubs[N+Result]:=P;
      Inc(Result)
    end;
    SetLength(Plants.Shrubs,N+Result);
  finally Mask.Free end
end;
end.

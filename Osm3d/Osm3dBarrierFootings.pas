unit Osm3dBarrierFootings;

{$mode objfpc}{$H+}

{ OSM retaining walls may run diagonally across a cut or the side of
  a staircase. Their tops follow the survey. Their footings must meet
  the final triangulated slope, also between consecutive OSM nodes. }
interface

uses Osm3dOsmData, Osm3dOsmIndex, Osm3dGeomFences, Osm3dGroundSurfaceQuery, Osm3dGeomBridges;

procedure GroundRetainingWalls(const Fences:TFenceMeshes;
  Data:TOSMDataset; Query:TGroundSurfaceQuery;Roads:TOsmRoadIndex=nil;
  const Bridges:TBridgeSpecArray=nil);
procedure GroundElevatedGuards(const Fences:TFenceMeshes;
  Data:TOSMDataset;const Bridges:TBridgeSpecArray);

implementation

uses Math, SysUtils, CastleVectors, Osm3dGeomMesh, Osm3dGeomRoads, Osm3dOsmTagUtils;

procedure GroundRetainingWalls(const Fences:TFenceMeshes;
  Data:TOSMDataset; Query:TGroundSurfaceQuery;Roads:TOsmRoadIndex;
  const Bridges:TBridgeSpecArray);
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
  Abutment:Boolean;

  { Some embankment walls extend well beyond a bridge and do not
    share nodes with it. Keep the two wings. Only lower transverse
    panels that cross an actual deck end, including adjacent walks. }
  function UnderEnd(const A,B:TVector3):Boolean;
  var U,W,Mid: TVector3;
      J,K,E,R:Integer;
      X,Z,D:Single;
  begin
    Result:=False;
    U:=B-A;U.Y:=0;D:=U.Length;
    if D<0.01 then Exit;
    U:=U/D;Mid:=(A+B)*0.5;
    for J:=0 to High(Bridges) do with Bridges[J] do begin
      if (Width<3.6) or (Length(Center)<2) or (Length(CenterY)<>Length(Center)) then Continue;
      for E:=0 to 1 do begin
        K:=E*High(Center);R:=K+1-2*E;
        X:=Mid.X-Center[K].X;Z:=Mid.Z-Center[K].Z;
        if (Sqr(X)+Sqr(Z)>Sqr(0.5*Width+7.0)) or (Abs(Mid.Y-CenterY[K])>3) then Continue;
        W:=Vector3(Center[R].X-Center[K].X,0,Center[R].Z-Center[K].Z);
        if W.LengthSqr<0.0001 then Continue;
        W:=W.Normalize;
        if (Abs(TVector3.DotProduct(W,U))<0.58) and
           (Abs(X*W.X+Z*W.Z)<5.5) and
           (Abs(X*W.Z-Z*W.X)<0.5*Width+2.25) then Exit(True)
      end
    end
  end;

  procedure SetBelowDeck(Foot,Top:Integer);
  var P,Q:TVector3;DeckY:Single;
  begin
    P:=V[Foot].Position;Q:=V[Top].Position;
    DeckY:=P.Y;
    if Query.Sample(P.X,P.Z,Hit,False,P.Y) and (Abs(Hit.Position.Y-P.Y)<3) then
      DeckY:=Min(DeckY,Hit.Position.Y);
    Q.Y:=DeckY-0.18;
    P.Y:=Q.Y-Height;
    Mesh.SetVertexPosition(Foot,P);
    Mesh.SetVertexPosition(Top,Q)
  end;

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
    Abutment:=(Barrier='retaining_wall') and TFenceBuilder.IsBridgeAbutment(Way,Data,Roads);
    { EmitPiece gives every section four private vertices. Lower the two
      base corners together to preserve the scale and phase of the stone.
      Neither the crest, a portal opening, nor a neighbouring panel moves. }
    I:=Anchor.VertStart;
    while I<Anchor.VertEnd do begin
      A:=V[I].Position;B:=V[I+1].Position;
      Height:=V[I+3].Position.Y-A.Y;
      if (Height>0.05) and (V[I+2].Position.Y>B.Y) and
         (V[I].UV.Y=0) and (V[I+1].UV.Y=0) then begin
        if Abutment or ((Barrier='retaining_wall') and UnderEnd(A,B)) then begin
          { An OSM deck node is the crest, not the foot, of this wall.
            Keep the stone face below the pavement and the walkways. }
          SetBelowDeck(I,I+3);SetBelowDeck(I+1,I+2);
          Inc(I,4);Continue
        end;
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

{ A mapped railing of an elevated roadway is often a second, independent
  way. Drape both ends of each panel on the matching deck. The sample
  under it may be a different road, water or a pedestrian crossing. }
procedure GroundElevatedGuards(const Fences:TFenceMeshes;
  Data:TOSMDataset;const Bridges:TBridgeSpecArray);
var
  Mesh:TMesh;Anchor:TFenceTileAnchor;Way:TOSMWay;
  I,Level:Integer;Kind:string;Tangent:TVector3;

  procedure Fit(Foot,Top:Integer);
  var J,K:Integer;X,Z,DX,DZ,L2,F,D2,Best,Y:Double;P,Q:TVector3;
  begin
    P:=Mesh.VertexAt[Foot].Position;Q:=Mesh.VertexAt[Top].Position;
    Best:=1e10;Y:=P.Y;
    for J:=0 to High(Bridges) do with Bridges[J] do begin
      if (Layer<>Level) or (Length(CenterY)<>Length(Center)) then Continue;
      for K:=1 to High(Center) do begin
        DX:=Center[K].X-Center[K-1].X;DZ:=Center[K].Z-Center[K-1].Z;
        X:=P.X-Center[K-1].X;Z:=P.Z-Center[K-1].Z;L2:=DX*DX+DZ*DZ;
        if (L2<0.001) or (Sqr(DX*Tangent.X+DZ*Tangent.Z)<0.67*L2) then Continue;
        F:=EnsureRange((X*DX+Z*DZ)/L2,0.0,1.0);
        D2:=Sqr(X-F*DX)+Sqr(Z-F*DZ);
        if (D2>=Best) or (D2>Sqr(0.5*Width+2.0)) then Continue;
        Best:=D2;
        Y:=CenterY[K-1]+(CenterY[K]-CenterY[K-1])*F
      end
    end;
    if (Best>=1e10) or (Abs(Y-P.Y)<0.01) then Exit;
    Q.Y+=Y-P.Y;P.Y:=Y;
    Mesh.SetVertexPosition(Foot,P);Mesh.SetVertexPosition(Top,Q)
  end;

begin
  if (Data=nil) or (Length(Bridges)=0) then Exit;
  Mesh:=Fences.Fences[Ord(fmMetal)];if Mesh=nil then Exit;
  for Anchor in Fences.TileAnchors do begin
    if (Anchor.Material<>Ord(fmMetal)) or (Anchor.VertStart<0) or
       (Anchor.VertEnd>Mesh.VertexCount) or (Anchor.VertEnd<=Anchor.VertStart) or
       ((Anchor.VertEnd-Anchor.VertStart) mod 4<>0) then Continue;
    Way:=Data.FindWay(Mesh.VertexAt[Anchor.VertStart].OsmId);
    if Way=nil then Continue;
    Level:=StrToIntDef(Way.Tags.Get('layer'),0);
    if (Level<=0) or Way.Tags.HasKey('min_height') then Continue;
    Kind:=Way.Tags.GetLower('barrier');
    if (Kind<>'guard_rail') and (Kind<>'guardrail') then Continue;
    I:=Anchor.VertStart;
    while I<Anchor.VertEnd do begin
      Tangent:=Mesh.VertexAt[I+1].Position-Mesh.VertexAt[I].Position;
      Tangent.Y:=0;
      if Tangent.LengthSqr>0.0001 then begin
        Tangent:=Tangent.Normalize;
        Fit(I,I+3);Fit(I+1,I+2)
      end;
      Inc(I,4)
    end
  end
end;
end.

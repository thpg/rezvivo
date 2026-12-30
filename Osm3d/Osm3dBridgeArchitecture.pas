unit Osm3dBridgeArchitecture;

{$mode objfpc}{$H+}

{ Painted structure for dressed road decks. The deck, routing, walking
  surfaces and the outer pedestrian fence remain the bridge builder's. }
interface

uses Math, CastleVectors, Osm3dGeoMath, Osm3dGeomMesh, Osm3dGeomBridges,
  Osm3dGeomBuildings;

procedure EmitPaintedSpans(const Specs:TBridgeSpecArray;var Buildings:TBuildingMeshes);

implementation

uses Osm3dLandmarkMesh;

const
  Steel=$cfd3d3;
  LightSteel=$dce0df;
  Edge=$a5aeb1;
  Graphite=$535960;
  Up:TVector3=(X:0;Y:1;Z:0);

procedure EmitSpan(const Deck:TBridgeSpec;Mesh:TMesh);
var
  M:TPlacedMesh;
  Along:array of Double;
  I,Side,N:Integer;
  Total,Span,First,Last,Half,Offset,Tower,Y0,Y1:Single;
  P,Q,C,Tangent:TVector3;

  function At(S,Lateral,Height:Single):TVector3;
  var Lo,Hi,K:Integer; Fraction,DX,DZ,Len:Double;
  begin
    Lo:=0; Hi:=High(Along);
    while Lo+1<Hi do begin
      K:=(Lo+Hi) div 2;
      if Along[K]<S then Lo:=K else Hi:=K;
    end;
    Len:=Along[Hi]-Along[Lo];Fraction:=0;
    if Len>0.0001 then Fraction:=EnsureRange((S-Along[Lo])/Len,0.0,1.0);
    DX:=Deck.Center[Hi].X-Deck.Center[Lo].X;
    DZ:=Deck.Center[Hi].Z-Deck.Center[Lo].Z;
    Result:=Vector3(Deck.Center[Lo].X+DX*Fraction,
      Deck.CenterY[Lo]+(Deck.CenterY[Hi]-Deck.CenterY[Lo])*Fraction+Height,
      Deck.Center[Lo].Z+DZ*Fraction);
    if Len>0.0001 then begin
      Result.X+=DZ*Lateral/Len; Result.Z-=DX*Lateral/Len;
    end;
  end;

  function CrossAxis(S:Single):TVector3;
  begin
    Result:=(At(S,Side,0)-At(S,0,0)).Normalize;
  end;

  procedure Pylon(S:Single);
  var B:TPlacedMesh; I,K:Integer; V:TVector3;W,D,H,F:Single;
  begin
    V:=CrossAxis(S);
    B.Init(Mesh,At(S,Offset,0),V);
    F:=EnsureRange(Tower/23,0.38,1.6);
    B.Tier(0,0,-0.52,1.53*F,2.88*F,2.58*F,2.65*F,2.38*F,Edge);
    B.Tier(0,0,1.50*F,Tower,2.46*F,2.16*F,1.48*F,1.24*F,Steel,ARCH_FLOOD_WARM,1,1);
    B.Tier(0,0,Tower,Tower+0.74*F,1.85*F,1.52*F,1.54*F,1.4*F,LightSteel,ARCH_FLOOD_WARM,1,1);
    for I:=1 to 5 do begin
      H:=(0.066+I*0.153)*Tower;
      W:=(2.54-I*0.15)*F;D:=(2.26-I*0.15)*F;
      B.Box(-W/2,H-0.085,-D/2,W/2,H+0.085,D/2,Edge);
    end;
    for K:=-1 to 1 do if K<>0 then begin
      B.Member(B.P(K*1.14*F,1.57*F,-1.07*F),
               B.P(K*0.69*F,Tower,-0.62*F),V,0.11*F,0.15*F,LightSteel,ARCH_FLOOD_WARM);
      B.Member(B.P(K*1.14*F,1.57*F,1.07*F),
               B.P(K*0.69*F,Tower,0.62*F),V,0.11*F,0.15*F,LightSteel,ARCH_FLOOD_WARM);
    end;
    B.Box(-0.49*F,Tower*0.59,-1.05*F,0.49*F,Tower*0.63,-0.85*F,Edge);
  end;

  function ChainY(S:Single):Single;
  var F:Single;
  begin
    if S<First then Exit(1.3+(Tower-1.3)*S/Max(1,First));
    if S>Last then Exit(1.3+(Tower-1.3)*(Total-S)/Max(1,Total-Last));
    F:=2*(S-First)/Span-1;
    Result:=Tower*(0.138+0.862*F*F);
  end;

  procedure Chain(A,B:Single;Hangers:Boolean);
  var K,Count:Integer;X,Y,Width:Single; L,R,U,F:TVector3;
  begin
    Width:=EnsureRange(Tower*0.028,0.25,0.83);
    Count:=Max(2,Round((B-A)/5.25));
    for K:=0 to Count-1 do begin
      X:=A+(B-A)*K/Count; Y:=A+(B-A)*(K+1)/Count;
      L:=At(X,Offset,ChainY(X));
      R:=At(Y,Offset,ChainY(Y));
      U:=CrossAxis(X); F:=(R-L).Normalize;
      M.Member(L-F*0.045,R+F*0.045,U,Width,Width*0.9,LightSteel,ARCH_FLOOD_COOL);
      M.Member(L-0.35*Width*Up,R-0.35*Width*Up,U,Width*1.025,Width*0.18,Edge,ARCH_FLOOD_WARM);
      if K=0 then Continue;
      M.Member(L-F*0.18,L+F*0.18,U,Width*1.13,Width*1.12,Edge,ARCH_FLOOD_COOL);
      if Hangers then
        M.Member(At(X,Offset,0.06),L,U,0.122,0.132,$a0a9ab,ARCH_FLOOD_COOL);
    end;
  end;

begin
  if (Mesh=nil) or (Length(Deck.Center)<2) or
     (Length(Deck.CenterY)<>Length(Deck.Center)) then Exit;
  if not Deck.Details.Suspension then Exit;
  SetLength(Along,Length(Deck.Center));
  for I:=1 to High(Along) do Along[I]:=Along[I-1]+Hypot(
    Deck.Center[I].X-Deck.Center[I-1].X,Deck.Center[I].Z-Deck.Center[I-1].Z);
  Total:=Along[High(Along)];
  if Total<2 then Exit;
  Tower:=Deck.Details.TowerHeight;
  Half:=Deck.Width*0.5;
  Span:=Min(Deck.Details.MainSpan,Total*0.85);
  First:=(Total-Span)*0.5;Last:=First+Span;
  M.Init(Mesh,Vector3(0,0,0),Vector3(0,0,1));
  for Side:=-1 to 1 do begin
    if Side=0 then Continue;
    if (Deck.Details.Side<>0) and (Deck.Details.Side<>Side) then Continue;
    Offset:=Side*(Half+Deck.Details.SideOffset);
    Pylon(First); Pylon(Last);
    Chain(0,First,False);Chain(First,Last,True);Chain(Last,Total,False);
    M.Member(At(First,Offset,-0.39),At(Last,Offset,-0.39),
      CrossAxis(First),0.64,0.74,Graphite);
    { White continuous curb rail separates pedestrians from the road.
      The metal picket fence on the river edge has its own deck. }
    N:=Max(2,Round(Total/4.2));
    for I:=0 to N-1 do begin
      Y0:=Total*I/N;Y1:=Total*(I+1)/N;
      P:=At(Y0,Side*(Half+0.23),0);Q:=At(Y1,Side*(Half+0.23),0);
      C:=CrossAxis(Y0);Tangent:=Vector3(-C.Z,0,C.X);
      M.Member(P+0.12*Up,Q+0.12*Up,C,0.41,0.25,$babeb9);
      M.Member(P+0.46*Up,Q+0.46*Up,C,0.23,0.62,$a3a8a9);
      M.Member(P+0.85*Up,Q+0.85*Up,C,0.26,0.16,LightSteel);
      M.Member(P+0.32*Up,Q+0.32*Up,C,0.26,0.09,Steel);
      M.Member(P+0.12*Up,P+0.94*Up,Tangent,0.22,0.31,LightSteel);
    end;
  end;
end;

procedure EmitPaintedSpans(const Specs:TBridgeSpecArray;var Buildings:TBuildingMeshes);
const Pal=2;
var I,K,V,T,Anchor:Integer; Saved:Int64; M:TMesh;CX,CZ:Double;
begin
  for I:=0 to High(Specs) do begin
    if not Specs[I].Details.Suspension then Continue;
    M:=Buildings.Walls[Pal];
    if M=nil then begin M:=TMesh.Create;Buildings.Walls[Pal]:=M end;
    V:=M.VertexCount;T:=M.TriangleCount;Saved:=M.CurrentOsmId;
    M.CurrentOsmId:=Specs[I].WayId;
    try
      EmitSpan(Specs[I],M);
    finally
      M.CurrentOsmId:=Saved;
    end;
    if M.VertexCount=V then Continue;
    CX:=0;CZ:=0;
    for K:=V to M.VertexCount-1 do begin
      CX+=M.VertexAt[K].Position.X;
      CZ+=M.VertexAt[K].Position.Z;
    end;
    Anchor:=Length(Buildings.TileAnchors);
    SetLength(Buildings.TileAnchors,Anchor+1);
    with Buildings.TileAnchors[Anchor] do begin
      Palette:=Pal;
      AnchorX:=CX/(M.VertexCount-V);
      AnchorZ:=CZ/(M.VertexCount-V);
      WallsVertStart:=V;
      WallsVertEnd:=M.VertexCount;
      WallsTriStart:=T;
      WallsTriEnd:=M.TriangleCount;
      NoShadowCast:=False;
    end;
  end;
end;
end.

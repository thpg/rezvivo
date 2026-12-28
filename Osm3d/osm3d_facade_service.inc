  { A long garage can be level at its eaves and still stand on a sloping
    yard. Fit each threshold and its frame to the same three ground points.
    Keep the already-solid wall and its foundation behind the doors. }
  procedure PlanGarageRow(Slot,Doors:Integer;const Face:TBuildingFacadeFrame);
  var I,N,Hard,Mat,Other,HIndex:Integer;
      Pitch,Half,X,L,R,Y,Y0,Y1,LandY,FloorY,Top,Score,Clearance:Single;
      Gates:TGarageGates;
      Panel:TFacadePanel;
      Blocked:Boolean;
      AtBay:TVector3;
  begin
    HIndex:=Face.House;
    Pitch:=Face.U.Length/Doors;
    Half:=Min(1.46,Pitch*0.5-0.155);
    if Half<1.24 then Exit;
    SetLength(Gates,Doors);N:=0;Hard:=0;
    for I:=0 to Doors-1 do begin
      X:=(I+0.5)*Pitch;L:=X-Half;R:=X+Half;
      if not EntryGround(Face,X,0.22,Y,Mat) or
         not EntryGround(Face,L,0.22,Y0,Other) or not EntryGround(Face,R,0.22,Y1,Other) then Continue;
      FloorY:=Min(Y,Min(Y0,Y1));
      if (FloorY<Houses[HIndex].MinP.Y-0.065) or (Max(Y,Max(Y0,Y1))-FloorY>0.26) then Continue;
      Top:=Min(Services[Slot].HighY-0.21,Y+2.42);
      if Top-Max(Y0,Y1)<2.13 then Continue;
      if not EntryGround(Face,X,1.30,LandY,Other) or (Abs(LandY-Y)>0.26) then Continue;
      Blocked:=False;
      AtBay:=Face.Origin+Face.U.Normalize*X;
      for Panel in Panels do begin
        if (Panel.Center.Y-Panel.HalfHeight>Top) or (Panel.Center.Y+Panel.HalfHeight<FloorY)
           or (TVector3.DotProduct(Panel.Normal,Face.Normal)<0.98) then Continue;
        if (Abs(TVector3.DotProduct(Panel.Center-AtBay,Face.Normal))<0.24) and
           (Abs(TVector3.DotProduct(Panel.Center-AtBay,Face.U.Normalize))<Half+Panel.HalfWidth+0.06)
        then begin Blocked:=True;Break end;
      end;
      if Blocked then Continue;
      if HardApproach(Other) then Inc(Hard);
      with Gates[N] do begin
        Center:=X;HalfWidth:=Half;
        Bottom:=FloorY-Face.Origin.Y-0.11;Head:=Top-Face.Origin.Y;
        Paint:=Trunc(BuildingStableSeed(Int64(Trunc(Houses[HIndex].Seed))*65537+
          (I+1)*1597)) mod 256;
        Clearance:=Y-Face.Origin.Y;
        Ramp.GroundY:=Y;Ramp.EdgeY:=LandY;
        Ramp.Left:=L;Ramp.Right:=R;
        Ramp.Run:=1.3;
        Ramp.Top:=Clearance+0.018;
        Ramp.Bottom:=Min(Clearance,LandY-Face.Origin.Y)-0.25;
        Ramp.Lift:=LandY-Y;
        Ramp.CutsGrass:=not HardApproach(Other);
        if Ramp.CutsGrass and (Abs(Y1-Y0)<0.10) and (Abs(LandY-Y)<0.14)
           and EntryGround(Face,L,1.30,Y0,Mat) and (Abs(Y0-LandY)<0.076)
           and EntryGround(Face,R,1.30,Y1,Mat) and (Abs(Y1-LandY)<0.076)
        then Ramp.Treads:=1;
      end;
      Inc(N);
    end;
    if N*2<Doors then Exit;
    Score:=10.0+N+Hard*1.6;
    if Score<=Services[Slot].Score then Exit;
    SetLength(Gates,N);
    Services[Slot].Gates:=Gates;
    Services[Slot].Front:=Face;
    Services[Slot].Score:=Score;
  end;

  procedure GarageDoors(var Service:TServiceFront);
  var Face:TBuildingFacadeFrame;
      J,House,Cost,PaintId:Integer;
      Gate:TGarageGate;
      Finish:TVector3;
  begin
    Face:=Service.Front;House:=Face.House;
    Cost:=Length(Service.Gates)*8;
    for J:=0 to High(Service.Gates) do Inc(Cost,8*Service.Gates[J].Ramp.Treads);
    if (Cost>BUILDING_DETAIL_PER_HOUSE) or (DI div 4+Cost>BUILDING_DETAIL_MAX_TRIANGLES) then Exit;
    for J:=0 to High(Service.Gates) do begin
      Gate:=Service.Gates[J];
      PaintId:=Gate.Paint*2048+Round(Gate.HalfWidth*100)*8;
      Finish:=Vector3(0,Gate.Ramp.GroundY-Face.Origin.Y,
        PaintId+Round((Gate.Head-Gate.Ramp.GroundY+Face.Origin.Y-2.1)*20));
      Houses[House].DetailBudget:=Houses[House].DetailTriangles+8;
      Box(Face,Gate.Center-Gate.HalfWidth,Gate.Bottom,Gate.Center+Gate.HalfWidth,
        Gate.Head,-0.01,0.057,Finish,BUILDING_DETAIL_GATE,True);
      if Gate.Ramp.Treads>0 then EntranceSteps(Face,Gate.Ramp);
    end;
  end;

  { Utility structures have no floor grid. Use the complete bottom edge
    of a vertical quad, never a clipped fragment or a foundation skirt.
    A garage may have a shallow apron but cannot be reached by stairs. }
  { Prefer a door opening towards an actual footway. A path behind
    the next small structure is irrelevant to access. Index compact
    neighbours only, once per prepared block. Large concave buildings
    often wrap the whole courtyard in their bounding box. }
  function ServiceApproach(const Face:TBuildingFacadeFrame;
    const Center:TVector3;const Plan:TEntryPlan):Single;
  const Cell=16.0;
  var I,X,Z,CX,CZ,Slot,Other,Mat:Integer;
      EndY,D,Clear,Along,Across,Radius:Single;Half,Delta,Side:TVector3;
    function Bin(A,B:Integer):Integer;inline;
    begin
      Result:=((A*3163) xor (B*7919)) and High(AccessHead)
    end;
  begin
    if Length(AccessHead)=0 then begin
      I:=64;while I<HouseCount do I:=I*2;
      SetLength(AccessHead,I);
      SetLength(AccessNext,HouseCount);
      for I:=0 to HouseCount-1 do with Houses[I] do begin
        if (Seed=0) or (MaxP.X-MinP.X>12) or (MaxP.Z-MinP.Z>12) then Continue;
        Slot:=Bin(Floor((MaxP.X+MinP.X)/(Cell*2)),Floor((MaxP.Z+MinP.Z)/(Cell*2)));
        AccessNext[I]:=AccessHead[Slot];AccessHead[Slot]:=I+1
      end
    end;
    Side:=Face.U.Normalize;Clear:=5.4;
    CX:=Floor(Center.X/Cell);CZ:=Floor(Center.Z/Cell);
    for X:=CX-1 to CX+1 do for Z:=CZ-1 to CZ+1 do begin
      Other:=AccessHead[Bin(X,Z)]-1;
      while Other>=0 do begin
        I:=Other;Other:=AccessNext[I]-1;
        if I=Face.House then Continue;
        with Houses[I] do begin
          if (MinP.Y>Center.Y+1.85) or (MaxP.Y<Center.Y+0.3) then Continue;
          Half:=(MaxP-MinP)*0.5;
          Delta:=MinP+Half-Center;
          Along:=TVector3.DotProduct(Delta,Face.Normal);
          if Along<=0 then Continue;
          Radius:=Half.X*Abs(Side.X)+Half.Z*Abs(Side.Z);
          Across:=Abs(TVector3.DotProduct(Delta,Side));
          if Across>Radius+0.53 then Continue;
          Clear:=Min(Clear,Along-Half.X*Abs(Face.Normal.X)-Half.Z*Abs(Face.Normal.Z))
        end
      end
    end;
    { A rotated corner can be clear of the actual steps. Penalize a
      narrow gap rather than deleting the only possible door. }
    Result:=-Max(0.0,2.4-Clear)*1.5;
    D:=0.55;
    while D<Clear do begin
      if not EntryGround(Face,Face.U.Length*0.5,D,EndY,Mat) or
        (Abs(EndY-Plan.EdgeY)>0.21+0.12*D) then Break;
      if Mat=GROUND_MAT_ROAD_FOOTWAY then Exit(Result+1.75-D*0.20);
      D+=0.68
    end
  end;

  procedure NoteServiceWall(House:Integer);
  var LowY,HighY,Span,Half,EndY,Score,Clearance,Pitch,Run,Actual:Single;
      K,Style,Slot,Doors,Mat:Integer;
      T,Start,Point,Across:TVector3;
      Face:TBuildingFacadeFrame;
      Plan:TEntryPlan;
      Panel:TFacadePanel;
  begin
    if (UV0.Y<>UV1.Y) or (UV0.Y<>UV2.Y) or (Abs(NN.Y)>0.001) then Exit;
    LowY:=P0.Y+Min(0.0,Min(E1.Y,E2.Y));HighY:=P0.Y+Max(0.0,Max(E1.Y,E2.Y));
    if HighY-LowY<2.1 then Exit;
    Slot:=Houses[House].ServiceSlot;
    if Slot=0 then begin
      Inc(ServiceCount);Slot:=ServiceCount;
      if Length(Services)<=Slot then SetLength(Services,Max(32,Slot*2));
      Houses[House].ServiceSlot:=Slot;
      Services[Slot].LowY:=LowY;Services[Slot].HighY:=HighY;
    end;
    if not BuildDetails or (Ground=nil) or (Ground.Parts.Count=0) or
       (Abs(LowY-Services[Slot].LowY)>0.01) then Exit;
    if (Abs(P0.Y-LowY)+Abs(P0.Y+E1.Y-LowY)+Abs(P0.Y+E2.Y-LowY))>
       (HighY-LowY)*1.1 then Exit;
    K:=-Round(UV0.Y);Span:=ServiceSpan(K);Style:=K and 3;
    if (K and 11)=SERVICE_SIDING then Style:=SERVICE_HOUSE;
    if (Style=0) or (Span<2.05) or ((Style in [SERVICE_GARAGE,SERVICE_ROW])
       and ((Span<2.88) or (HighY-LowY<2.33))) then Exit;
    if (Min(UV0.X,Min(UV1.X,UV2.X))>0.001) or
       (Abs(Max(UV0.X,Max(UV1.X,UV2.X))-Span)>0.025) then Exit;
    Across:=Vector3(NN.Z,0,-NN.X);
    Actual:=Max(Abs(TVector3.DotProduct(E1,Across)),Abs(TVector3.DotProduct(E2,Across)));
    if Abs(Actual-Span)>Max(0.05,0.015*Span) then Exit;
    Start:=P0-Across*(Actual*UV0.X/Span);Start.Y:=LowY;
    T:=Start+Across*(Actual*0.5);
    Doors:=1;
    if Style=SERVICE_ROW then Doors:=Max(1,Floor(Span/3.38+0.5));
    Pitch:=Span/Doors;
    if Style=SERVICE_HOUSE then Half:=0.75
    else Half:=Min(1.47,Pitch*0.5-0.18);
    Clearance:=(Doors-1)*Pitch*0.5+Half;
    Face:=Default(TBuildingFacadeFrame);
    Face.Origin:=Start;Face.U:=Across*Actual;Face.Normal:=NN;Face.House:=House;
    Face.V:=Vector3(0,HighY-LowY,0);Face.Entrance:=True;
    if (Style=SERVICE_ROW) and (Doors>4) then begin
      PlanGarageRow(Slot,Doors,Face);Exit;
    end;
    { Keep signs, shop panels and their borders clear of the opening. }
    for Panel in Panels do begin
      if (Panel.Center.Y-Panel.HalfHeight>Min(HighY,LowY+2.67)) or
         (Panel.Center.Y+Panel.HalfHeight<LowY) or
         (TVector3.DotProduct(Panel.Normal,NN)<0.98) then Continue;
      Point:=Panel.Center-T;
      if (Abs(TVector3.DotProduct(Point,NN))<0.24) and
         (Abs(TVector3.DotProduct(Point,Across))<Clearance+Panel.HalfWidth+0.06) then Exit;
    end;
    if not PlanDoorway(Face,Vector2(Actual*0.5-Clearance,0),
      Vector2(Actual*0.5+Clearance,0),Plan) then Exit;
    if (Plan.Treads>3) or ((Style<>SERVICE_HOUSE) and (Plan.StepH>0)) then Exit;
    if Doors>1 then
      for K:=0 to Doors-1 do begin
        Run:=(K+0.5)*Actual/Doors;
        if not EntryGround(Face,Run,Plan.Run,EndY,Mat) or
           (Abs(EndY-Plan.EdgeY)>0.067) then Exit;
      end;
    Score:=1+Min(0.38,Span*0.006)-Plan.StepH;
    if EntryGround(Face,Actual*0.5,Max(1.65,Plan.Run),EndY,Mat)
       and HardApproach(Mat) then Score:=Score+2;
    if Style=SERVICE_ROW then Score:=Score+0.20*Min(6,Doors);
    if (Style=SERVICE_HOUSE) and (Actual<=6.5) then
      Score:=Max(0.04,Score+ServiceApproach(Face,T,Plan));
    if not Plan.CutsGrass then Score:=Score+0.48;
    if Services[Slot].Score>=Score then Exit;
    Services[Slot].Score:=Score; Services[Slot].Front:=Face;
    Services[Slot].Plan:=Plan;
  end;

  procedure AddServiceSteps;
  var J,Was:Integer;
  begin
    for J:=1 to ServiceCount do with Services[J] do
      if Score>0 then begin
        if Length(Gates)>0 then begin GarageDoors(Services[J]);Continue end;
        Was:=DI;
        EntranceSteps(Front,Plan);
        if DI=Was then Score:=0;
      end;
  end;

  procedure SetServiceInfo(Index,Slot:Integer);
  var Code:Integer;Offset:TVector3;
  begin
    Code:=-Round(UV0.Y);
    with Services[Slot] do begin
      if (Score>0) and (Length(Gates)=0) then begin
        Offset:=P-Front.Origin;
        if (TVector3.DotProduct(Mesh.NormalOf(Index),Front.Normal)>0.998) and
           (Abs(TVector3.DotProduct(Offset,Front.Normal))<0.03) and
           (Abs(TVector3.DotProduct(Offset,Front.U.Normalize)-UV0.X)<Max(0.04,UV0.X*0.015))
        then Code:=Code or SERVICE_DOOR;
      end;
      SetInfo(Index,P.Y-LowY,HighY-P.Y,Houses[VertexHouse[Index]].Seed,Code);
    end;
  end;

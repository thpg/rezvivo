  { All samples use the same worker-side triangle index as wheel contact.
    Do this once per assembled tile, before allocating any detail triangles. }
  function EntryGround(const Face:TBuildingFacadeFrame;X,Outward:Single;
    out Y:Single;out Surface:Integer):Boolean;
  var Q:TVector3;
  begin
    Q:=Face.Origin+Face.U.Normalize*X+Face.Normal*Outward;
    Result:=(Ground<>nil) and
      Ground.SampleGeometry(Q.X-GroundX,Q.Z-GroundZ,Q.Y,False,Y,@Surface) and
      not (Surface in [GROUND_MAT_WATER,GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE,
        GROUND_MAT_ROAD_RAILWAY,GROUND_MAT_HELIPAD,GROUND_MAT_PITCH_FOOT..GROUND_MAT_PITCH_TENNIS]);
  end;

  function HardApproach(Surface:Integer):Boolean;inline;
  begin
    Result:=Surface in [GROUND_MAT_ROAD_FOOTWAY,GROUND_MAT_PAVEMENT,
      GROUND_MAT_COBBLESTONE,GROUND_MAT_ASPHALT,GROUND_MAT_GRAVEL];
  end;

  function PlanDoorway(const Facade:TBuildingFacadeFrame;const Lo,Hi:TVector2;
    out Plan:TEntryPlan):Boolean;
  var X,FrontY,Rise,Dist,Desired,DeltaY:Single;
      Mat,S,Pass,NewCount:Integer;
    function Walkable(D:Single;out Y:Single;out Surface:Integer):Boolean;
    var A,B:Single;M:Integer;
    begin
      Result:=EntryGround(Facade,X,D,Y,Surface) and
        EntryGround(Facade,Plan.Left,D,A,M) and (Abs(A-Y)<0.115) and
        EntryGround(Facade,Plan.Right,D,B,M) and (Abs(B-Y)<0.115);
    end;

  begin
    Result:=False;
    Plan:=Default(TEntryPlan);
    with Plan do begin
      Left:=Lo.X-0.19;Right:=Hi.X+0.19;X:=(Lo.X+Hi.X)*0.5;
      if not Walkable(0.42,GroundY,Mat) then begin
        Left:=Lo.X-0.045;Right:=Hi.X+0.045;
        if not Walkable(0.42,GroundY,Mat) then Exit;
      end;
      CutsGrass:=not HardApproach(Mat);
      Rise:=Facade.Origin.Y-GroundY;
      if (Rise< -0.09) or (Rise>2.4) then Exit;
      if (Rise<=0.065) or ((Rise<0.15) and Walkable(0.95,FrontY,Mat) and
         (FrontY>=Facade.Origin.Y-0.022)) then begin
        { A shallow doorstep is also needed on flat plots. Extend across a
          short level verge only if a real pedestrian surface is reached.
          Do not draw a speculative footpath into the middle of a lawn. }
        Run:=0.88;
        if not Walkable(Run,EdgeY,Mat) or (Abs(EdgeY-GroundY)>0.105) then Exit;
        CutsGrass:=CutsGrass or not HardApproach(Mat);
        if not HardApproach(Mat) then begin
          { Allow a compact landing in front of an isolated doorway. A longer
            strip must reach real paving at a gentle, consistent grade. }
          if Walkable(1.20,FrontY,Mat) and (Abs(FrontY-EdgeY)<0.065) and
             (Abs(FrontY-GroundY)<0.14) then begin
            Run:=1.20;EdgeY:=FrontY;
            if not HardApproach(Mat) then
            for S:=1 to 7 do begin
              Dist:=1.20+S*0.39;
              if not Walkable(Dist,FrontY,Mat) or (Abs(FrontY-GroundY)>0.125) or
                (Abs(FrontY-EdgeY)>0.065) then Break;
              if HardApproach(Mat) then begin Run:=Dist;EdgeY:=FrontY;Break end;
            end;
          end;
        end;
        Top:=Max(0.012,GroundY-Facade.Origin.Y+0.021);
        Desired:=EdgeY-Facade.Origin.Y+0.027;
        Lift:=EnsureRange(Desired-Top,-Run*0.14,Run*0.14);
        { The landing follows the front edge without lifting the sill. }
        DeltaY:=Top+Lift*0.42/Run-(GroundY-Facade.Origin.Y);
        if DeltaY<0.018 then Top:=Top+0.018-DeltaY;
        if (Top+Lift<Desired-0.021) or (Top>0.135) then Exit;
        Bottom:=Min(-Rise-0.16,Top-0.22);
        Treads:=1;
        Exit(True);
      end;
      { The outside edge moves when another riser is needed on a slope.
        Re-evaluate the ground at that edge before setting the step height. }
      Treads:=Max(1,Ceil(Rise/0.18));
      for Pass:=1 to 5 do begin
        Run:=0.65+Treads*0.30;
        if not Walkable(Run,EdgeY,Mat) then Exit;
        Rise:=Facade.Origin.Y-EdgeY;
        CutsGrass:=CutsGrass or not HardApproach(Mat);
        if (Rise<0.022) or (Rise>2.4) then Exit;
        NewCount:=Max(1,Ceil(Rise/0.18));
        if (NewCount=Treads) or ((NewCount<Treads) and (Pass>1)) then Break;
        if Pass=5 then Exit;
        Treads:=NewCount;
      end;
      StepH:=Rise/Treads;
      Bottom:=Min(GroundY,EdgeY)-Facade.Origin.Y-0.14;
      for S:=0 to Treads-2 do begin
        Dist:=0.65+(S+1)*0.30;
        if not Walkable(Dist,FrontY,Mat) or
          (FrontY>Facade.Origin.Y-StepH*(S+1)+0.01) or
          (FrontY<EdgeY-0.073) then Exit;
        CutsGrass:=CutsGrass or not HardApproach(Mat);
      end;
      CutsGrass:=CutsGrass or (Treads>1);
      Result:=True;
    end;
  end;

  function PlanEntrance(const Facade:TBuildingFacadeFrame;out Plan:TEntryPlan):Boolean;
  var Lo,Hi:TVector2;
  begin
    Result:=Facade.DoorBounds(Lo,Hi) and PlanDoorway(Facade,Lo,Hi,Plan);
  end;

  procedure ConsiderEntrance(Index:Integer);
  const
    MaxBay=31; { five remaining exact bits of the single-precision face key }
  var Face:TBuildingFacadeFrame; House,Last,Bay,Candidate,Previous:Integer;
      Old,Mat,FrontMat:Integer; X,Width,Score,SurfaceY,FrontY,Rise:Single;
      Plan:TEntryPlan;
  begin
    Plan:=Default(TEntryPlan);
    Face:=Frames[Index];House:=Face.House;
    if Houses[House].HasMappedEntry or ((Face.Frontage and FRONT_ENTRY)<>0) then Exit;
    Width:=Face.U.Length;
    if (Face.Authored>=0) or not Face.Rectangular or (Face.MinUV.Y>0.02) or
       (Abs(Face.MinUV.X)>0.02) or (Face.MaxUV.X<1.0) or (Width<1.35) or
       ((Face.MaxUV.X-Face.MinUV.X)*Width<=5.0) or
       ((Face.MaxUV.Y-Face.MinUV.Y)*Face.V.Y<=2.30) then Exit;
    Last:=Min(MaxBay,Floor(Face.MaxUV.X+0.0001)-1);
    Previous:=-1;
    { Compare a bounded number of whole bays even on a very long frontage.
      Use the old first bay if no terrain is supplied (atlas/editor). }
    for Candidate:=0 to 2+2*Ord(Houses[House].RetryEntrance and (Last>=3)) do begin
      if (Ground=nil) or (Ground.Parts.Count=0) then begin
        if Houses[House].Entrance then Exit;
        Bay:=0;Score:=1000;
      end else begin
        case Candidate of
          0:Bay:=Last div 2;
          1:Bay:=0;
          2:Bay:=Last;
          3:Bay:=1;
          else Bay:=Last-1;
        end;
        if (Bay=Previous) or ((Last=0) and (Candidate<>0)) then Continue;
        Previous:=Bay;
        X:=(Bay+0.5)*Width;
        if not EntryGround(Face,X,0.44,SurfaceY,Mat) then Continue;
        Rise:=Face.Origin.Y-SurfaceY;
        if (Rise< -0.09) or (Rise>2.4) then Continue;
        if not EntryGround(Face,X,1.05,FrontY,FrontMat) or
          (Abs(FrontY-SurfaceY)>0.24) then Continue;
        Score:=Abs(Rise)+1.4*Abs(FrontY-SurfaceY)+0.04*Ord(Candidate<>0);
        { Every generated building already has a narrow foundation apron.
          Prefer a pedestrian connection beyond that strip. }
        if HardApproach(Mat) then Score:=Score-0.08;
        if HardApproach(FrontMat) then Score:=Score-0.64
        else if EntryGround(Face,X,2.4,FrontY,FrontMat) and
          (Abs(FrontY-SurfaceY)<0.16) and HardApproach(FrontMat) then Score:=Score-0.42;
        if FrontMat=GROUND_MAT_ROAD_FOOTWAY then Score:=Score-0.14;
      end;
      if Score>=Houses[House].EntranceScore then Continue;
      if Houses[House].RetryEntrance then begin
        Face.Entrance:=True;Face.EntranceBay:=Bay;
        if not PlanEntrance(Face,Plan) then Continue;
      end;
      Houses[House].Approach:=Plan;
      Old:=Houses[House].EntranceFace;
      if Old>=0 then begin Frames[Old].Entrance:=False;Frames[Old].EntranceBay:=0 end;
      Frames[Index].Entrance:=True;Frames[Index].EntranceBay:=Bay;
      Houses[House].Entrance:=True;Houses[House].EntranceFace:=Index;
      Houses[House].EntranceScore:=Score;
    end;
  end;

  procedure EntranceSteps(var Facade:TBuildingFacadeFrame;const Plan:TEntryPlan);
  var S,Need,House:Integer;Back,Front:Single;UnitX:TVector3;
  begin
    if Plan.Treads<=0 then Exit;
    House:=Facade.House;
    Need:=Plan.Treads*8;
    if DI div 4+Need>BUILDING_DETAIL_MAX_TRIANGLES then begin
      if Plan.StepH>0 then begin
        Facade.Entrance:=False;Facade.EntranceBay:=0;
        Houses[House].Entrance:=False;Houses[House].EntranceFace:=-1;
      end;
      Exit;
    end;
    Houses[House].DetailBudget:=Houses[House].DetailTriangles+Need;
    Back:=0.006;
    for S:=0 to Plan.Treads-1 do begin
      if S=Plan.Treads-1 then Front:=Plan.Run else Front:=0.65+(S+1)*0.30;
      Box(Facade,Plan.Left,Plan.Bottom,Plan.Right,Plan.Top-Plan.StepH*S,
        Back,Front,TVector3.Zero,BUILDING_DETAIL_STEP,True,Plan.Lift);
      Back:=Front;
    end;
    if not Plan.CutsGrass then Exit;
    if EntryCount=Length(EntryPads) then SetLength(EntryPads,Max(32,2*EntryCount));
    UnitX:=Facade.U.Normalize;
    with EntryPads[EntryCount] do begin
      Origin:=(Facade.Origin-Vector3(GroundX,0,GroundZ))+UnitX*(Plan.Left-0.04);
      Origin.Y:=Plan.GroundY+0.07;
      Across:=UnitX*(Plan.Right-Plan.Left+0.08);
      Along:=Facade.Normal*(Plan.Run+0.04);
      Along.Y:=Plan.EdgeY-Plan.GroundY;
    end;
    Inc(EntryCount);
  end;

  procedure StairRails(const Facade:TBuildingFacadeFrame;const Plan:TEntryPlan;
    var Boxes:Integer);
  const
    Top=0.91; Bend=0.81; Bar=0.023; Foot=0.021;
  var House,Side,Spans,I,Required,Step:Integer;X,Y,Front,Drop,Z:Single;
      Paint:TVector3;
    procedure Post(D,Base,EndY:Single);
    begin
      Box(Facade,X-Foot,Base-0.012,X+Foot,EndY,D-Foot,D+Foot,Paint,0.42);
    end;
    procedure Rail(D,Thickness:Single);
    begin
      Box(Facade,X-Thickness,D-Thickness,X+Thickness,D+Thickness,
        0.08,Bend,Paint,0.44);
      Box(Facade,X-Thickness,D-Thickness,X+Thickness,D+Thickness,
        Bend,Front+Foot,Paint,0.44,False,-Drop);
    end;
  begin
    if (Plan.Treads<3) or (Plan.StepH*Plan.Treads<0.435) or
       (Plan.Right-Plan.Left<1.24) then Exit;
    House:=Facade.House;
    Drop:=(Plan.Treads-1)*Plan.StepH;
    Front:=Plan.Run-0.14;
    Spans:=Max(1,Ceil((Front-Bend)/1.45));
    Required:=2*(Spans+6);
    if (Boxes<Required) or
      (Houses[House].DetailTriangles+Required*12>BUILDING_DETAIL_PER_HOUSE) then Exit;
    { Keep a pair atomic. Treads and the doorway take priority on dense
      tiles. Thin bars share the existing distance fade of facade trim. }
    Dec(Boxes,Required);
    Inc(Houses[House].DetailBudget,Required*12);
    case Trunc(Houses[House].Seed) mod 4 of
      0:Paint:=Vector3(0.208,0.281,0.298);
      1:Paint:=Vector3(0.305,0.275,0.238);
      2:Paint:=Vector3(0.285,0.307,0.323);
      else Paint:=Vector3(0.188,0.195,0.207);
    end;
    for Side:=0 to 1 do begin
      if Side=0 then X:=Plan.Left+0.074 else X:=Plan.Right-0.074;
      Post(0.12,0,Top);
      for I:=0 to Spans do begin
        Step:=Round(I*(Plan.Treads-1)/Spans);
        Z:=Bend+Step*0.30;Y:=-Step*Plan.StepH;
        Post(Z,Y,Top+Y);
      end;
      Rail(Top,Bar);
      Rail(Top*0.51,0.014);
    end;
  end;

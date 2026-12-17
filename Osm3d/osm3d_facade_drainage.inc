{ Kept in the same near-detail stream as the fascia and jambs. The
    imported wall stays in place. Resolve the outlet on the worker, using
    the ground mesh that was used for the entrance landing. }
  { Follow the intersection of this vertical with connected coplanar
    triangles. A lower point on a different wing cannot hold the pipe. }
  function WallReachesOutlet(const Face:TBuildingFacadeFrame;
    X,Base,GroundY:Single):Boolean;
  const JoinEps=0.018;
  var
    Anchor,Axis,P:TVector3;
    Link,Tri,K:Integer;
    U,Y:array[0..2]of Single;
    LowY,HighY,Reach,Prev,Goal:Single;
    Coplanar:Boolean;
    procedure IntersectEdge(L,R:Integer);
    var Hit:Single;
    begin
      if Abs(U[L])<0.0001 then Hit:=Y[L]
      else if U[L]*U[R]<0 then
        Hit:=Y[L]+(Y[R]-Y[L])*U[L]/(U[L]-U[R])
      else Exit;
      LowY:=Min(LowY,Hit);HighY:=Max(HighY,Hit);
    end;
  begin
    Axis:=Face.U.Normalize;Anchor:=Face.Origin+Axis*X;
    Reach:=Anchor.Y+Base;
    if GroundY>Reach+0.50 then Exit(False);
    Goal:=GroundY+0.165+JoinEps;
    if Reach<=Goal then Exit(True);
    repeat
      Prev:=Reach;Link:=Houses[Face.House].WallHead;
      while Link<>0 do begin
        Tri:=(Link-1)*3;Link:=WallNext[Link-1];
        Coplanar:=True;
        for K:=0 to 2 do begin
          P:=Mesh.PositionOf(Mesh.Indices[Tri+K]);
          Y[K]:=P.Y;
          P:=P-Anchor;
          if Abs(TVector3.DotProduct(P,Face.Normal))>0.035 then begin
            Coplanar:=False;
            Break;
          end;
          U[K]:=TVector3.DotProduct(P,Axis);
        end;
        if not Coplanar then Continue;
        LowY:=1e30;HighY:=-1e30;
        IntersectEdge(0,1);IntersectEdge(1,2);IntersectEdge(2,0);
        if (HighY<Reach-JoinEps)or(LowY>=Reach)then Continue;
        Reach:=LowY;
        if Reach<=Goal then Exit(True);
      end;
    until Prev<=Reach+0.0001;
    Result:=False;
  end;

  function PlaceDrain(const Face:TBuildingFacadeFrame;out X,Bottom,Top:Single):Boolean;
  var Along,Span,GroundLevel:Single;AtOutlet,Lo3:TVector3;Lo,Hi:TVector2;
  begin
    Result:=False;
    if (Face.Authored>=0)or not Face.Rectangular or (Face.MinUV.Y>0.02) or
       (Abs(Face.MinUV.X)>0.001) or (Abs(Face.MaxUV.X-Round(Face.MaxUV.X))>0.001)
      then Exit;
    Along:=Face.U.Length;Span:=Along*Face.MaxUV.X;
    Top:=Face.MaxUV.Y*Face.V.Y;
    Bottom:=Face.MinUV.Y*Face.V.Y;
    if(Span<4.01)or(Along<1.35)or(Top-Bottom<2.30)then Exit;
    { Keep the first corner clear of the door reveal and the landing. }
    X:=Min(0.255,0.158*Along);
    if Face.DoorBounds(Lo,Hi) and (Lo.X<X+0.29) then begin
      X:=Span-X;
      if X<Hi.X+0.41 then Exit;
    end;
    if Ground<>nil then begin
      AtOutlet:=Face.Origin+Face.U.Normalize*X+Face.Normal*0.244;
      if not Ground.SampleGeometry(AtOutlet.X-GroundX,AtOutlet.Z-GroundZ,
        AtOutlet.Y+Bottom,False,GroundLevel)then Exit;
      { A raised wing, arcade or deck must not grow a freestanding pipe. }
      Lo3:=Houses[Face.House].MinP;
      if(GroundLevel<Lo3.Y-0.25)or
        not WallReachesOutlet(Face,X,Bottom,GroundLevel)then Exit;
      Bottom:=GroundLevel-AtOutlet.Y;
    end;
    Bottom:=Bottom+0.165;
    Result:=Top-Bottom>1.95;
  end;

  { Intersect the actual sloping rim at pipe depth. A flat roof or a
    neighbouring wing at a different height must leave this end alone. }
  function EaveSlope(const Face:TBuildingFacadeFrame;X,Top:Single):Single;
  const Depth=0.11;
  var
    Anchor,A3,U3,V3,R,N3:TVector3;
    Link,Tri:Integer;
    Det,T,S,Drop,Slope:Single;
  begin
    Result:=0;Link:=Houses[Face.House].EaveHead;
    if Link=0 then Exit;
    Anchor:=Face.Origin+Face.U.Normalize*X+Vector3(0,Top,0)+Face.Normal*Depth;
    while Link<>0 do begin
      Tri:=(Link-1)*3;Link:=WallNext[Link-1];
      A3:=Mesh.PositionOf(Mesh.Indices[Tri]);
      R:=Anchor-A3;
      if Abs(R.Y)>0.65 then Continue;
      U3:=Mesh.PositionOf(Mesh.Indices[Tri+1])-A3;
      V3:=Mesh.PositionOf(Mesh.Indices[Tri+2])-A3;
      Det:=U3.X*V3.Z-U3.Z*V3.X;
      if Abs(Det)<1e-6 then Continue;
      T:=(R.X*V3.Z-R.Z*V3.X)/Det;S:=(U3.X*R.Z-U3.Z*R.X)/Det;
      if (T< -0.0005)or(S< -0.0005)or(T+S>1.0005)then Continue;
      Drop:=R.Y-U3.Y*T-V3.Y*S;
      N3:=TVector3.CrossProduct(U3,V3);
      Slope:=TVector3.DotProduct(N3,Face.Normal)/N3.Y;
      if (Slope>0.02)and(Slope<1.6)and(Abs(Slope*Depth-Drop)<0.003)then
        Result:=Max(Result,Slope);
    end;
  end;

  { The smallest allocation replaces one box (12 triangles). With a
    second slot the sides return towards the wall and the outlet has a
    dark inset. Both versions use the same height and axial material. }
  procedure CompactDrain(FaceId:Integer;const Face:TBuildingFacadeFrame;
    X,Bottom,Top:Single;Full:Boolean);
  const
    Across:array[0..5]of Single=(-0.031,-0.061,-0.032,0.032,0.061,0.031);
    Depth:array[0..5]of Single=(0.004,0.059,0.113,0.113,0.059,0.004);
    Tangent:array[0..5]of Single=(-0.53,-1.0,-0.52,0.52,1.0,0.53);
    Front:array[0..5]of Single=(-0.85,0.04,0.854,0.854,0.04,-0.85);
  var AX,Up,Anchor,Col:TVector3;R,S,BegV,BegI,V0,V1,Start,Stride,Cost:Integer;
      Offset,Y,Roll,Shade,Pitch,NormalY,DistanceM,Z:Single;
  begin
    if Full then begin Start:=0;Stride:=6;Cost:=24 end
    else begin Start:=1;Stride:=4;Cost:=12 end;
    ReserveDetail(Cost,Cost);
    BegV:=DV;BegI:=DI;
    AX:=Face.U.Normalize;Up:=Vector3(0,1,0);
    Anchor:=Face.Origin+AX*X;
    Pitch:=EaveSlope(Face,X,Top);
    case Trunc(Houses[Face.House].Seed) mod 4 of
      0:Col:=Vector3(0.292,0.272,0.245);
      1:Col:=Vector3(0.318,0.337,0.344);
      2:Col:=Vector3(0.351,0.326,0.298);
      else Col:=Vector3(0.385,0.402,0.391);
    end;
    for R:=0 to 2 do begin
      DistanceM:=0;
      if R>0 then DistanceM:=Sqrt(Sqr(0.214)+Sqr(0.164));
      if R=2 then DistanceM:=DistanceM+Top-Bottom-0.214;
      case R of
        0:begin Y:=Bottom;Offset:=0.164;Roll:=0.664;Shade:=0.74 end;
        1:begin Y:=Bottom+0.214;Offset:=0;Roll:=0.242;Shade:=0.95 end;
        else begin
          Y:=Top-0.041;Offset:=0;Roll:=0;Shade:=1.00;
          if Pitch>0 then begin Y:=Top-0.002;Roll:=-Pitch end;
        end;
      end;
      NormalY:=Roll;
      if R=2 then NormalY:=0;
      for S:=Start to Start+Stride-1 do begin
        Z:=Depth[S];
        if not Full and ((S=1)or(S=4)) then Z:=0.004;
        { A mitred joint and a tilted cut keep the outlet connected to
          the wall piece. Its anchor remains on the pipe axis during LOD. }
        DetailVertices[DV].Anchor:=Anchor+Up*(Y+Roll*Z);
        DetailVertices[DV].Position:=DetailVertices[DV].Anchor+AX*Across[S]+
          Face.Normal*(Offset+Z);
        DetailVertices[DV].Normal:=(AX*Tangent[S]+(Face.Normal+Up*NormalY)*Front[S]).Normalize;
        DetailVertices[DV].Color:=Col*(Shade*(0.78+0.22*Front[S]));
        DetailVertices[DV].Roughness:=BUILDING_DETAIL_DRAIN+DistanceM;
        Inc(DV);
      end;
      if R=0 then Continue;
      for S:=0 to Stride-2 do begin
        V1:=DV-Stride+S;V0:=V1-Stride;
        DetailIndices[DI]:=V0;DetailIndices[DI+1]:=V0+1;
        DetailIndices[DI+2]:=V1+1;DetailIndices[DI+3]:=-1;
        DetailIndices[DI+4]:=V0;DetailIndices[DI+5]:=V1+1;
        DetailIndices[DI+6]:=V1;DetailIndices[DI+7]:=-1;
        Inc(DI,8);
      end;
    end;
    if Full then begin
      V0:=DV;
      for S:=0 to 5 do begin
        DetailVertices[DV]:=DetailVertices[BegV+S];
        DetailVertices[DV].Normal:=(Face.Normal*0.664-Up).Normalize;
        { A circular recess inside the folded rim. The six edge vertices
          form a unit hexagon in this plane, even on a translated tile. }
        DetailVertices[DV].Color:=Vector3(0.5+0.5*Tangent[S],
          0.5+0.5*Front[S],0.0);
        DetailVertices[DV].Roughness:=BUILDING_DETAIL_DRAIN_MOUTH;
        Inc(DV);
      end;
      for S:=1 to 4 do begin
        DetailIndices[DI]:=V0;DetailIndices[DI+1]:=V0+S+1;
        DetailIndices[DI+2]:=V0+S;DetailIndices[DI+3]:=-1;
        Inc(DI,4);
      end;
    end;
    AddDetailSpan(BegV,DV-BegV,BegI,DI-BegI,Anchor+Up*((Bottom+Top)*0.5),False);
    Inc(Houses[Face.House].DetailTriangles,Cost);
    Drained[FaceId]:=True;
    Inc(Houses[Face.House].DrainCount);
  end;

  procedure WallDrain(FaceId:Integer);
  var X,Bottom,Top:Single;Part:TArchComponent;HouseIdx:Integer;
  begin
    HouseIdx:=Frames[FaceId].House;
    if(Houses[HouseIdx].DetailTriangles+12>Houses[HouseIdx].DetailBudget)or
      (DI div 4+12>BUILDING_DETAIL_MAX_TRIANGLES)then Exit;
    if not PlaceDrain(Frames[FaceId],X,Bottom,Top)then Exit;
    if(Houses[HouseIdx].PrimaryFace=FaceId)and
      (Houses[HouseIdx].DetailBudget-Houses[HouseIdx].DetailTriangles>=300)then begin
      Part:=Default(TArchComponent);Part.Kind:=acDownpipe;
      Part.X:=X;Part.Y:=Bottom;Part.Z:=0.01;
      Part.W:=0.1;Part.D:=0.265;
      Part.H:=Top-Bottom-Max(0.065,0.002+(Part.Z+Part.D)*EaveSlope(Frames[FaceId],X,Top));
      Part.Count:=1;Part.Segments:=6;Part.Color:=$626962;Part.Roughness:=0.56;
      Part.Style:=Trunc(Houses[HouseIdx].Seed)mod 2;
      if AddAtlasPart(Frames[FaceId],Part)then begin
        Inc(Houses[HouseIdx].DrainCount);Drained[FaceId]:=True;Exit;
      end;
    end;
    CompactDrain(FaceId,Frames[FaceId],X,Bottom,Top,
      (Ground<>nil)and(Houses[HouseIdx].DetailTriangles+24<=Houses[HouseIdx].DetailBudget)
      and(DI div 4+24<=BUILDING_DETAIL_MAX_TRIANGLES));
  end;

  { Stairs and complete fixtures take priority. Redistribute unused slots
    only after every building has had its ordinary turn. One candidate per
    house per pass. The proportional selection covers the entire tile even
    when only a few of the candidates fit. }
  procedure FinishDrainage;
  var RoundNo,Idx,HouseIdx,Slots,Candidates,Pick,J,Spare:Integer;
      Span,X,Bottom,Top:Single;
  begin
    if Ground=nil then Exit;
    for RoundNo:=0 to 1 do begin
      Slots:=(BUILDING_DETAIL_MAX_TRIANGLES-DI div 4)div 12;
      if Slots<=0 then Exit;
      for HouseIdx:=0 to High(Houses)do begin
        Houses[HouseIdx].BestDrain:=-1;
        Houses[HouseIdx].DrainSpan:=0;
      end;
      Candidates:=0;
      for Idx:=0 to High(Frames)do begin
        if Drained[Idx]then Continue;
        HouseIdx:=Frames[Idx].House;
        with Houses[HouseIdx]do begin
          if Authored or (PrimaryFace<0) or (DrainCount<>RoundNo) or
             (DetailTriangles+12>BUILDING_DETAIL_PER_HOUSE) or
             (RoofBaseY>1e20)or(MaxP.Y-EaveY<0.24)or(EaveY-BaseY>23) then Continue;
          with Frames[Idx]do begin
            if (Authored>=0)or not Rectangular or (MinUV.Y>0.02)or
               (Abs(MinUV.X)>0.001)or(Abs(MaxUV.X-Round(MaxUV.X))>0.001)then Continue;
            Span:=MaxUV.X*U.Length;
          end;
          if (Span<5+RoundNo*4)or(Span<=DrainSpan)then Continue;
          if BestDrain<0 then Inc(Candidates);
          BestDrain:=Idx;DrainSpan:=Span;
        end;
      end;
      { Keep a first drain for every selected house. Give a rounded
        spout to as many of them as the remaining budget permits. }
      Spare:=Slots-Candidates;
      Pick:=Candidates div 2;
      for J:=0 to Ids.Count-1 do begin
        HouseIdx:=Ids.Data[J];Idx:=Houses[HouseIdx].BestDrain;
        if Idx<0 then Continue;
        Inc(Pick,Min(Candidates,Slots));
        if Pick<Candidates then Continue;
        Dec(Pick,Candidates);
        if not PlaceDrain(Frames[Idx],X,Bottom,Top)then begin Inc(Spare);Continue end;
        if (Spare>0) and (Houses[HouseIdx].DetailTriangles+24<=BUILDING_DETAIL_PER_HOUSE)then begin
          CompactDrain(Idx,Frames[Idx],X,Bottom,Top,True);
          Dec(Spare);
        end else CompactDrain(Idx,Frames[Idx],X,Bottom,Top,False);
      end;
    end;
  end;

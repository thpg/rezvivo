{ Winter footwear uses one continuous last from the toe box to the
  padded shaft. Dimensions are millimetres in the walking-shoe frame.
  Both feet use just two groups. U identifies leather, tread, braid and
  eyelet in the shared walking shoe shader even on the distance meshes. }
procedure BuildHikingBoots(B:TMeshBuilder;Leather,Trim:Integer);
const
  Cols=32;
  FirstEye=6;
  LastEye=12;
  Back:array[0..17] of Single=(-80,-80,-79,-78,-77,-76,-75,-73,-70,-69,-69,-70,-73,-75,-76,-74,-65,-46);
  Tip:array[0..17] of Single=(207,208,207,204,195,171,140,115,93,78,70,65,63,64,65,61,51,34);
  Width:array[0..17] of Single=(61,61,60,59,57,55,54,53,53,55,57,59,61,65,66,64,57,38);
  HeelY:array[0..17] of Single=(54,60,69,76,82,87,94,105,124,145,164,179,194,201,218,230,233,220);
  ToeY:array[0..17] of Single=(66,72,78,84,89,95,103,114,127,144,167,191,212,222,230,240,241,222);
  SoleWidth:array[0..6] of Single=(0.971,1.027,1.046,1.018,1.036,1.029,0.979);
  SoleLift:array[0..6] of Single=(0,1.5,9,12,23,27,28);
  SoleEdge:array[0..6] of Single=(0,2,3,2,2,1,-1);
var
  Side,Group:Integer;
  Frame:TGarmentFrame;
  Ankle:TVec3;
  S,SignX:Single;
  Shell:array[0..1,0..High(Width),0..Cols-1] of TVec3;

  function Spring(Z:Single):Single;
  begin
    Result:=29+4*(1-Smooth(-80,-53,Z))+15*Smooth(116,212,Z)
      +4*Smooth(-40,8,Z)*(1-Smooth(16,71,Z));
  end;

  function ShoePoint(X,Y,Z:Single):TVec3;
  begin
    Result:=V3(Ankle.X+S*X,S*Y,Ankle.Z+S*Z);
  end;

  procedure AddPoint(const P:TVec3;U,V:Single);
  begin
    { Keep the last rigid under the foot. The flared collar, its eyelets
      and the end of the trouser panel share a single calf transform. }
    B.Mix:=Smooth(110,184,P.Y/S);
    B.Vertex(P.X,P.Y,P.Z,U,V);
  end;

  procedure Body(Sole:Boolean);
  var
    F,I,J,K,L,Rows,Cap:Integer;
    A,W,T,X,Y,Z,H,R,Facing:Single;
    P,C:TVec3;
  begin
    F:=Length(B.Points) div 3;
    if Sole then Rows:=High(SoleWidth) else Rows:=High(Width);
    for I:=0 to Rows do for J:=0 to Cols-1 do begin
      A:=2*Pi*J/Cols;
      T:=Cos(A);W:=Sin(A);R:=0.5+0.5*T;
      { Rounded square toe, a narrower heel and a recessed waist. }
      if Sole then H:=1 else H:=1-Smooth(2,10,I);
      X:=W*(1+H*(0.78*Sqr(T)-0.115*(1-Smooth(-0.15,0.09,T))
        -0.07*Exp(-Sqr((T+0.17)/0.28))));
      if Sole then begin
        X:=X*61*SoleWidth[I];
        Z:=-80+287*R+SoleEdge[I]*T;
        Y:=Spring(Z)+SoleLift[I]+(1-R)*I*0.42;
      end else begin
        X:=X*Width[I];
        Z:=Back[I]+(Tip[I]-Back[I])*R;
        if I=0 then Y:=Spring(Z)+23 else Y:=HeelY[I]+(ToeY[I]-HeelY[I])*R;
        { A slightly raised facing on either side of the recessed tongue.
          The last three rings fold back under the rim. }
        Facing:=Smooth(4.0,6.0,I)*(1-Smooth(12.0,15.0,I))*Smooth(0.58,0.80,T);
        Z:=Z+2.7*Facing*Smooth(0.16,0.34,Abs(W));
        Y:=Y+1.6*Facing*(1-Smooth(9,12,I))*Smooth(0.18,0.41,Abs(W));
        X:=X-SignX*5.7*Smooth(111,241,Y);
        Y:=Y+1.4*Sin(3*A+Side)*Smooth(10,15,I);
      end;
      X:=X+SignX*(3.7*Smooth(-0.43,0.48,T)-6*Smooth(0.77,1,T))*H;
      P:=ShoePoint(X,Y,Z);
      if not Sole then Shell[Side,I,J]:=P;
      AddPoint(P,6+2*Ord(Sole)+J/Cols,I/Rows);
    end;
    for I:=0 to Rows-1 do for J:=0 to Cols-1 do begin
      K:=F+I*Cols+J;L:=F+I*Cols+(J+1) mod Cols;
      B.Quad(K,L,L+Cols,K+Cols);
    end;
    if Sole then for I:=0 to 1 do begin
      C:=ShoePoint(0,Spring(58)+I*28,58);
      Cap:=Length(B.Points) div 3;
      AddPoint(C,8.5,I);
      for J:=0 to Cols-1 do begin
        K:=F+I*Rows*Cols+J;L:=F+I*Rows*Cols+(J+1) mod Cols;
        if I=0 then B.Triangle(Cap,L,K) else B.Triangle(Cap,K,L);
      end;
    end;
  end;

  function OnTongue(U,V,Lift:Single):TVec3;
  var I,J,K:Integer;P,Q,R:TVec3;DX,DY,Pitch:Single;
  begin
    { Use the same triangle diagonal as Body. This is also the only
      source of positions for the rolled brass eyelets and the braid. }
    I:=Floor(V);J:=Floor(U);DX:=U-J;DY:=V-I;
    J:=(J+Cols) mod Cols;K:=(J+1) mod Cols;
    P:=Shell[Side,I,J];Q:=Shell[Side,I+1,K];
    Result:=V3Add(P,V3Scale(V3Sub(Q,P),Min(DX,DY)));
    if DX>DY then R:=Shell[Side,I,K] else R:=Shell[Side,I+1,J];
    Result:=V3Add(Result,V3Scale(V3Sub(R,P),Abs(DX-DY)));
    Pitch:=0.34+1.23*Smooth(5,12,V);
    Result.Y:=Result.Y+Lift*S*Cos(Pitch);
    Result.Z:=Result.Z+Lift*S*Sin(Pitch);
  end;

  function Eye(V:Single):Single;
  begin
    Result:=2.17+0.19*Smooth(6,12,V);
  end;

  procedure Eyelet(Row,Dir:Integer);
  const N=8;
  var I,J,K,L,F:Integer;A,T:Single;
  begin
    F:=Length(B.Points) div 3;
    for I:=0 to 1 do for J:=0 to N-1 do begin
      A:=J*2*Pi/N;T:=1-0.44*I;
      AddPoint(OnTongue(Dir*Eye(Row)+0.459*T*Cos(A),
        Row+0.218*T*Sin(A),0.72+1.03*I),12+J/N,I);
    end;
    for J:=0 to N-1 do begin
      K:=F+J;L:=F+(J+1) mod N;
      B.Quad(K,L,L+N,K+N);
    end;
  end;

  procedure Braid(Row,Dir:Integer;Bar:Boolean);
  const Steps=8;Edges=4;
  var F,I,J,K,L:Integer;A,DX,T,Z,R,Over,Lift:Single;
  begin
    F:=Length(B.Points) div 3;
    for I:=0 to Steps do begin
      T:=I/Steps;R:=Sin(Pi*T);
      if Bar then Z:=Row else Z:=Row+T;
      DX:=Dir*(2*T-1)*Eye(Z);
      Over:=0;
      if (not Bar) and (Dir>0) then Over:=2.45*Sqr(R);
      for J:=0 to Edges-1 do begin
        A:=J*2*Pi/Edges;
        Lift:=2.2+0.56*R+Over+1.2*Sin(A);
        if (I=0) or (I=Steps) then Lift:=Lift-3.1;
        AddPoint(OnTongue(DX,Z+0.104*Cos(A),Lift),10+T*0.9,J/Edges);
      end;
    end;
    for I:=0 to Steps-1 do for J:=0 to Edges-1 do begin
      K:=F+I*Edges+J;L:=F+I*Edges+(J+1) mod Edges;
      if Dir>0 then B.Quad(K,L,L+Edges,K+Edges)
      else B.Quad(K,K+Edges,L+Edges,L);
    end;
  end;

  procedure Laces;
  var I:Integer;
  begin
    Braid(FirstEye,1,True);
    for I:=FirstEye to LastEye do begin
      Eyelet(I,-1);Eyelet(I,1);
      if I<LastEye then begin
        Braid(I,-1,False);Braid(I,1,False);
      end;
    end;
  end;
begin
  InitGarmentFrame(B.Doc,Frame);
  for Group:=0 to 1 do begin
    for Side:=0 to 1 do begin
      B.Joint:=Frame.FootJoint[Side];B.SecondJoint:=Frame.CalfJoint[Side];
      Ankle:=Frame.Ankle[Side];SignX:=2*Side-1;S:=Ankle.Y/132;
      Body(Group=1);
      if Group=1 then Laces;
    end;
    if Group=0 then B.Finish(Leather) else B.Finish(Trim);
  end;
  B.Mix:=0;
end;

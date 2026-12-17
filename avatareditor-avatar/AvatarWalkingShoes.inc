{ Walking shoes are a pair of skinned shell meshes. The section tables are
  in millimetres, relative to the ankle in X/Z and to the ground datum in Y.
  The two material groups each contain BOTH feet. }
procedure BuildSneakers(B:TMeshBuilder;Upper,Accent:Integer);
const
  Prefix:array[0..1]of string=('R_','L_');
  Station:array[0..13]of Single=(-78,-74,-65,-46,-22,4,36,64,96,124,155,181,198,205);
  HalfWidth:array[0..13]of Single=(8,25,39,47,50,48,49,53,58,59,55,43,26,6);
  Crown:array[0..13]of Single=(87,108,124,134,137,141,148,131,112,96,84,76,71,68);
  AxisOffset:array[0..13]of Single=(0,0,0,0,0,0,1,2,4,4,3,1,-2,-4);
var Side,Layer:Integer;Ankle:TVec3;S,SignX:Single;

  function Spring(Z:Single):Single;
  begin
    Result:=0.029+0.003*(1-Smooth(-78,-41,Z))+0.014*Smooth(112,209,Z);
  end;

  function Rim(Z:Single):Single;
  begin
    Result:=Spring(Z)+0.019+0.006*(1-Smooth(-58,70,Z));
  end;

  function Top(X,Z:Single):Single;
  var I:Integer;T,H,W,C:Single;
  begin
    I:=0;
    while (I<High(Station)-1) and (Station[I+1]<Z) do Inc(I);
    T:=(Z-Station[I])/(Station[I+1]-Station[I]);
    H:=(Crown[I]+(Crown[I+1]-Crown[I])*T)*0.001;
    W:=HalfWidth[I]+(HalfWidth[I+1]-HalfWidth[I])*T;
    C:=SignX*(AxisOffset[I]+(AxisOffset[I+1]-AxisOffset[I])*T);
    Result:=Rim(Z)+(H-Rim(Z))*Power(Max(0,1-Sqr((X-C)/W)),0.43);
  end;

  function AtShoe(X,Y,Z:Single):TVec3;
  begin
    Result:=V3(Ankle.X+0.001*X*S,Y*S,Ankle.Z+0.001*Z*S);
  end;

  procedure Shell(Sole:Boolean);
  const
    Steps=16;
    { Clockwise looking towards the heel. The upper closes under the
      midsole lip without a second face in the same plane. }
    SX:array[0..11]of Single=(0,0.84,0.988,1.037,1.058,1.03,0.90,0,-0.90,-1.03,-1.058,-1.037);
    SY:array[0..11]of Single=(1,1,1,0.93,0.41,0.13,0,0,0,0.13,0.41,0.93);
  var I,J,F,N,Cols,A,D,C:Integer;Width,X,Y,Z,H,R,H0,Theta,Offset:Single;P:TVec3;
  begin
    F:=Length(B.Points) div 3;
    if Sole then Cols:=14 else Cols:=Steps+3;
    for I:=0 to High(Station) do begin
      Width:=HalfWidth[I];Z:=Station[I];Offset:=SignX*AxisOffset[I];
      H0:=Spring(Z);R:=Rim(Z);
      H:=Crown[I]*0.001;
      for J:=0 to Cols-1 do begin
        if Sole then begin
          if J<12 then begin X:=SX[J]*Width;Y:=H0+(R-H0)*SY[J] end
          else begin X:=-SX[14-J]*Width;Y:=H0+(R-H0)*SY[14-J] end;
        end else if J<=Steps then begin
          Theta:=Pi*(J/Steps-0.5);
          X:=Width*Sin(Theta);
          Y:=R+(H-R)*Power(Max(0,Cos(Theta)),0.86);
        end else begin
          if J=Steps+1 then X:=Width*0.98 else X:=-Width*0.98;
          Y:=R-0.0025;
        end;
        { Extend rubber past the last without sharing the end cap plane. }
        if Sole and (I=High(Station)) then P:=AtShoe(X+Offset,Y,Z+1.8)
        else if Sole and (I=0) then P:=AtShoe(X+Offset,Y,Z-1.6)
        else P:=AtShoe(X+Offset,Y,Z);
        B.Vertex(P.X,P.Y,P.Z,J/Cols,I/High(Station));
      end;
    end;
    for I:=0 to High(Station)-1 do for J:=0 to Cols-1 do begin
      N:=F+I*Cols;A:=N+J;D:=N+(J+1) mod Cols;
      B.Quad(A,A+Cols,D+Cols,D);
    end;
    for I:=0 to 1 do begin
      N:=F+I*High(Station)*Cols;Z:=Station[I*High(Station)];
      if Sole then Y:=(Spring(Z)+Rim(Z))*0.5
      else Y:=(Crown[I*High(Station)]*0.001+Rim(Z))*0.5;
      if Sole then Z:=Z-1.6+I*3.4;
      P:=AtShoe(SignX*AxisOffset[I*High(Station)],Y,Z);
      C:=B.Vertex(P.X,P.Y,P.Z,0.5,I);
      for J:=0 to Cols-1 do begin
        A:=N+J;D:=N+(J+1) mod Cols;
        if I=0 then B.Triangle(C,A,D) else B.Triangle(C,D,A);
      end;
    end;
  end;

  procedure Band(Sock:Boolean);
  const
    Cuts=24;
    AnkleY:array[0..4]of Single=(0.104,0.135,0.153,0.158,0.155);
    AnkleX:array[0..4]of Single=(38,36,32,31,20);
    AnkleZ:array[0..4]of Single=(51,52,45,43,31);
    CollarY:array[0..4]of Single=(0.091,0.121,0.131,0.130,0.116);
    CollarX:array[0..4]of Single=(43,46,43,37,33);
    CollarZ:array[0..4]of Single=(58,62,60,55,50);
  var I,J,F,N:Integer;A,Y,Width,Depth:Single;P:TVec3;
  begin
    F:=Length(B.Points) div 3;
    for I:=0 to 4 do for J:=0 to Cuts-1 do begin
      A:=2*Pi*J/Cuts;
      if Sock then begin
        B.Mix:=Smooth(0.113,0.173,AnkleY[I]);
        Width:=AnkleX[I];Depth:=AnkleZ[I];Y:=AnkleY[I];
        P:=AtShoe(5*SignX+Width*Cos(A),Y,2-I*0.62+Depth*Sin(A));
      end else begin
        Width:=CollarX[I];Depth:=CollarZ[I];
        Y:=CollarY[I]+0.010*Sqr(Sin(A))+0.006*Sin(A);
        P:=AtShoe(2*SignX+Width*Cos(A),Y,-5+Depth*Sin(A));
      end;
      { The integer U band identifies each part across every LOD. }
      B.Vertex(P.X,P.Y,P.Z,2+J/Cuts,I/4);
    end;
    for I:=0 to 3 do for J:=0 to Cuts-1 do begin
      N:=F+I*Cuts;
      B.Quad(N+J,N+Cuts+J,N+Cuts+(J+1) mod Cuts,N+(J+1) mod Cuts);
    end;
    B.Mix:=0;
  end;

  procedure Tongue;
  const
    Cuts=8;
    EdgeZ:array[0..4]of Single=(62,54,49,46,43);
    EdgeY:array[0..4]of Single=(0.129,0.142,0.155,0.158,0.153);
  var I,J,F,N:Integer;A,X,Z,Y:Single;P:TVec3;
  begin
    F:=Length(B.Points) div 3;
    for I:=0 to 4 do for J:=0 to Cuts do begin
      A:=2*J/Cuts-1;
      X:=2*SignX+A*(24-Max(0,I-2));
      Z:=EdgeZ[I]-Sqr(A)*7;
      Y:=EdgeY[I]-Sqr(A)*(0.012-I*0.0014);
      P:=AtShoe(X,Y,Z);
      B.Vertex(P.X,P.Y,P.Z,4+J/Cuts,I/4);
    end;
    for I:=0 to 3 do for J:=0 to Cuts-1 do begin
      N:=F+I*(Cuts+1)+J;
      B.Quad(N,N+1,N+Cuts+2,N+Cuts+1);
    end;
  end;

  procedure Lace(Row,Over:Integer);
  const Steps=8;Edges=4;
  var
    F,I,J,N:Integer;
    X,Y,Z,T,DX,W,A,R:Single;
    P:TVec3;
  begin
    F:=Length(B.Points) div 3;
    { A flat braid runs from eyelet to eyelet. Only one lace rises over
      the other at each crossing. The ends enter the eyelet facing. }
    DX:=1-2*Over;
    for I:=0 to Steps do begin
      T:=I/Steps;W:=31-1.6*(Row+T);
      X:=2*SignX+DX*(2*T-1)*W;
      Z:=53+17*(Row+T);
      R:=Sin(Pi*T);
      for J:=0 to Edges-1 do begin
        A:=2*Pi*J/Edges;
        Y:=Top(X,Z+2.55*Cos(A))+0.0015+0.0011*R+Over*0.003*Sqr(R);
        if (I=0) or (I=Steps) then Y:=Y-0.0025;
        P:=AtShoe(X,Y+0.00094*Sin(A),Z+2.55*Cos(A));
        B.Vertex(P.X,P.Y,P.Z,T,J/Edges);
      end;
    end;
    for I:=0 to Steps-1 do for J:=0 to Edges-1 do begin
      N:=F+I*Edges;
      if DX>0 then B.Quad(N+J,N+Edges+J,N+Edges+(J+1) mod Edges,N+(J+1) mod Edges)
      else B.Quad(N+J,N+(J+1) mod Edges,N+Edges+(J+1) mod Edges,N+Edges+J);
    end;
  end;

  procedure Tie;
  var I,J:Integer;X,Y,Z,T:Single;P,Q:TVec3;
  begin
    for J:=0 to 1 do for I:=0 to 11 do begin
      T:=2*Pi*I/11;
      X:=(2*J-1)*(3+17*(1-Cos(T)));
      Z:=53+8*Sin(T)+(J-0.5)*7*(1-Cos(T));
      Y:=0.148+0.004*Sin(T)-0.00029*Abs(X)-0.004*(1-Cos(T));
      P:=AtShoe(X,Y,Z);
      if I>0 then B.Cord(Q,P,0.0019*S,4);
      Q:=P;
    end;
    B.Cord(AtShoe(-6,0.147,53),AtShoe(6,0.148,53),0.004*S,6);
    B.Cord(AtShoe( 3,0.147,53),AtShoe(16,0.122,82),0.0019*S,4);
    B.Cord(AtShoe(-3,0.147,53),AtShoe(-23,0.111,92),0.0019*S,4);
  end;

  procedure Lacing;
  var I,First:Integer;
  begin
    First:=Length(B.UV) div 2;
    for I:=0 to 4 do begin Lace(I,0);Lace(I,1) end;
    Tie;
    for I:=First to Length(B.UV) div 2-1 do B.UV[2*I]:=4+B.UV[2*I];
  end;
begin
  for Layer:=0 to 1 do begin
    for Side:=0 to 1 do begin
      B.Joint:=Palette(B.Doc,Prefix[Side]+'Foot');
      B.SecondJoint:=Palette(B.Doc,Prefix[Side]+'Calf');
      B.Mix:=0;Ankle:=BindPoint(B.Doc,B.Joint);
      S:=Ankle.Y/0.132;SignX:=2*Side-1;
      Shell(Layer=1);Band(Layer=1);
      if Layer=1 then Lacing else Tongue;
    end;
    if Layer=0 then B.Finish(Upper) else B.Finish(Accent);
  end;
end;

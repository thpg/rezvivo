{ Parametric plants. Build two indexed meshes per species once, before a ride.
  The near and far versions share the same centre lines and silhouettes. }
unit Osm3dTripPlantMesh;

{$mode objfpc}{$H+}
interface
uses CastleVectors, Osm3dTripFlora;
type
  TTripVertex = packed record
    Position, Normal: TVector3;
    Bloom: TVector3;     { petal displacement or butterfly orbit parameters }
    Surface: TVector4;   { u, v, material, local colour phase }
  end;
  TTripMesh = record
    Vertices: array of TTripVertex;
    Indices: array of LongWord;
  end;

function BuildTripMesh(Species: TTripSpecies; Fine: Boolean): TTripMesh;

implementation
uses Math;

const
  Stem = 0;
  Leaf = 1;
  Petal = 2;
  Heart = 3;
  Light = 4;
  Bell = 5;
  Cap = 6;
  Gill = 7;
  Thread = 8;
  Forewing = 9;
  Hindwing = 10;
  Thorax = 11;
  Tau = 2*Pi;

type TVec = TVector3;

function V(X,Y,Z: Single): TVec; inline;
begin Result := Vector3(X,Y,Z) end;

function Cross(const A,B:TVec):TVec; inline;
begin Result:=TVec.CrossProduct(A,B) end;

function Rad(A:Single):TVec; inline;
begin Result:=V(Cos(A),0,Sin(A)) end;

function BuildTripMesh(Species: TTripSpecies; Fine: Boolean): TTripMesh;
var
  Mesh:TTripMesh;
  NV,NI:Integer;
  Up:TVec;

  function Detail(Near,Far:Integer):Integer; inline;
  begin if Fine then Result:=Near else Result:=Far end;

  procedure Push(const P:TVec; U,T:Single; Material:Integer; Phase:Single);
  begin
    if NV=Length(Mesh.Vertices) then SetLength(Mesh.Vertices,Max(512,NV*2));
    Mesh.Vertices[NV].Position:=P;
    Mesh.Vertices[NV].Bloom:=TVec.Zero;
    Mesh.Vertices[NV].Surface:=Vector4(U,T,Material,Phase);
    Inc(NV);
  end;

  { Close the last surface with consistently oriented triangles. Derivatives
    run across the UV seam on tubes, corollas and caps. Thin sheets are lit
    on both sides, with shading normals that follow the curl. }
  procedure Grid(Cols,Rows:Integer; Wrap:Boolean);
  var I,J,F,L,R,B,T,First,Stride:Integer; N:TVec;
  begin
    Stride:=Cols+1;
    First:=NV-(Rows+1)*Stride;
    if NI+6*Rows*Cols>Length(Mesh.Indices) then
      SetLength(Mesh.Indices,Max(Max(2048,NI*2),NI+6*Rows*Cols));
    for J:=0 to Rows do for I:=0 to Cols do
    begin
      F:=First+J*Stride+I;
      L:=F-1; R:=F+1; B:=F-Stride; T:=F+Stride;
      if I=0 then begin if Wrap then L:=F+Cols-1 else L:=F end;
      if I=Cols then begin if Wrap then R:=F-Cols+1 else R:=F end;
      if J=0 then B:=F;
      if J=Rows then T:=F;
      N:=Cross(Mesh.Vertices[R].Position-Mesh.Vertices[L].Position,
        Mesh.Vertices[T].Position-Mesh.Vertices[B].Position);
      if N.LengthSqr>1E-16 then N:=N.Normalize else N:=Up;
      Mesh.Vertices[F].Normal:=N;
      if (I=Cols) or (J=Rows) then Continue;
      Mesh.Indices[NI]:=F; Mesh.Indices[NI+1]:=R; Mesh.Indices[NI+2]:=T;
      Mesh.Indices[NI+3]:=R; Mesh.Indices[NI+4]:=T+1; Mesh.Indices[NI+5]:=T;
      Inc(NI,6);
    end;
  end;

  procedure Tube(const Path:array of TVec; R0,R1:Single; Material:Integer; Phase:Single);
  var I,J,Cols,Rows:Integer;D,X,Z,P:TVec;U,T,A,R:Single;
  begin
    Rows:=High(Path);
    if Material=Thread then Cols:=Detail(4,3) else Cols:=Detail(8,5);
    X:=V(1,0,0);
    for J:=0 to Rows do
    begin
      T:=J/Rows;
      D:=(Path[Min(Rows,J+1)]-Path[Max(0,J-1)]).Normalize;
      Z:=Cross(D,X);
      if Z.LengthSqr<1E-8 then Z:=Cross(D,V(0,0,1));
      Z:=Z.Normalize; X:=Cross(Z,D);
      R:=R0+(R1-R0)*T;
      for I:=0 to Cols do
      begin
        U:=I/Cols; A:=Tau*U;
        P:=Path[J]+X*(Cos(A)*R)+Z*(Sin(A)*R);
        { Offset stems on the downhill side of a clump still need to
          enter the soil. Extend only their buried end, without ray casts. }
        if (J=0) and (Material=Stem) and (Path[0].Y<0) then
          P.Y:=Min(P.Y,-0.08-0.74*Sqrt(Sqr(P.X)+Sqr(P.Z)));
        Push(P,U,T,Material,Phase);
      end;
    end;
    Grid(Cols,Rows,True);
  end;

  function OnBranch(const A,B,C,D:TVec; T:Single):TVec; inline;
  var S:Single;
  begin
    S:=1-T;
    Result:=A*(S*S*S)+B*(3*S*S*T)+C*(3*S*T*T)+D*(T*T*T);
  end;

  procedure Branch(const A,B,C,D:TVec; R0,R1:Single; Phase:Single; Material:Integer=Stem);
  var P:array[0..10] of TVec;J,Rows:Integer;
  begin
    Rows:=Detail(10,5);
    if Material=Thread then Rows:=Detail(4,2);
    for J:=0 to Rows do P[J]:=OnBranch(A,B,C,D,J/Rows);
    Tube(Slice(P,Rows+1),R0,R1,Material,Phase);
  end;

  procedure Orb(const Origin:TVec; Radius,Height:Single; Material:Integer; Phase:Single);
  var I,J,Cols,Rows:Integer;U,T,A:Single;
  begin
    Cols:=Detail(8,5); Rows:=Detail(5,3);
    if (Radius<0.09) then begin Cols:=Detail(5,4); Rows:=Detail(3,2) end;
    for J:=0 to Rows do for I:=0 to Cols do
    begin
      U:=I/Cols; T:=J/Rows; A:=(T-0.5)*Pi;
      Push(Origin+Rad(Tau*U)*(Radius*Cos(A))+Up*(Height*Sin(A)),U,T,Material,Phase);
    end;
    Grid(Cols,Rows,True);
  end;

  { A curved blade with cupped sides, a central crease and a rolling tip. }
  procedure Blade(const O,Direction,Normal:TVec; Span,Width,Lift,Bow,Roll:Single;
    Material:Integer; Phase:Single);
  var I,J,Cols,Rows:Integer;U,T,W,R,X,H,B:Single;Side,C:TVec;
  begin
    Cols:=Detail(4,2); Rows:=Detail(6,3);
    if Width<0.16 then begin Cols:=2; Rows:=Detail(4,2) end;
    Side:=Cross(Direction,Normal).Normalize;
    for J:=0 to Rows do
    begin
      T:=J/Rows;
      B:=Max(0,Sin(Pi*T));
      if Material=Leaf then W:=Width*(0.012+Power(B,0.93)*(1.23-0.49*T))
      else W:=Width*(0.022+Power(B,0.58)*(0.58+0.76*T));
      C:=O+Direction*(Span*T)+Normal*(Lift*T+Bow*B);
      R:=Roll*(T*T-0.28);
      for I:=0 to Cols do
      begin
        U:=I/Cols; X:=U*2-1;
        H:=W*(0.32*X*X+0.06*(1-Abs(X))+X*R);
        if Material=Petal then H:=H+W*0.12*X*X*Sin(T*11+Phase*7);
        Push(C+Side*(X*W)+Normal*H,U,T,Material,Phase);
        if Material=Petal then
          Mesh.Vertices[NV-1].Bloom:=(Direction*(0.21*Span)-Normal*(0.32*Span+0.36*Lift))*Sqr(T)
        else Mesh.Vertices[NV-1].Bloom:=(Direction*0.08-Normal*0.18)*(Span*T*T);
      end;
    end;
    Grid(Cols,Rows,False);
  end;

  procedure Rosette(const O:TVec; Size:Single);
  var I:Integer; A:Single;
  begin
    for I:=0 to Detail(7,4) do
    begin
      A:=I*2.39996;
      Blade(O,Rad(A),Up,Size*(0.86+0.22*Cos(I)),Size*0.225,
        Size*(0.22+0.10*Sin(I*3.7)),Size*(0.26+0.07*Cos(I*6.9)),Sin(A)*0.43,Leaf,I*0.14);
    end;
  end;

  { One small swallowtail in the near mesh. The vertex shader articulates
    its two wing pairs around the body, then moves the whole insect along
    an orbit. Nothing is spawned or updated on the CPU during the ride. }
  procedure Butterfly(Radius, Height:Single);
  const
    Across = 5;
    Along = 10;
  var
    Base,I,J,K,Side,Part:Integer;
    U,T,W,Z,Span,Scallop:Single;
  begin
    if not Fine then Exit;
    Base:=NV;
    for K:=0 to 1 do
    begin
      Side:=2*K-1;
      for Part:=Forewing to Hindwing do
      begin
        for J:=0 to Along do
        begin
          T:=J/Along;
          if Part=Forewing then
          begin
            W:=0.012+0.104*Power(Max(0.0,Sin(Pi*T)),0.72)*(0.55+0.97*T);
            Z:=0.018+0.172*T*T;
            Span:=0.012+0.337*T;
          end else begin
            W:=0.013+0.087*Power(Max(0.0,Sin(Pi*T)),0.58);
            Z:=-0.032-0.090*T;
            Span:=0.012+0.245*T;
          end;
          for I:=0 to Across do
          begin
            U:=I/Across;
            Scallop:=0.009*Sin(T*Pi*5)*T;
            if (Part=Hindwing) and (I=0) and (J=7) then Scallop:=Scallop-0.09;
            Push(V(Span*Side,0.038*Sin(Pi*T)+0.029*(U-0.5)*T,
              Z+(U*2-1)*W+Scallop),U,T,Part,K);
          end;
        end;
        Grid(Across,Along,False);
      end;
    end;
    Tube([V(0,0,-0.15),V(0,0,0.025),V(0,0,0.102)],0.009,0.027,Thorax,0);
    Orb(V(0,0,0.104),0.032,0.031,Thorax,0);
    for I:=0 to 1 do
      Tube([V(0,0.012,0.109),V((I*2-1)*0.064,0.043,0.19)],0.005,0.002,Thorax,0);
    for I:=Base to NV-1 do Mesh.Vertices[I].Bloom:=V(Radius,Height,0);
  end;

  procedure Lotus;
  var I,N:Integer; O,Axis,U,W,D,Q:TVec; A,H:Single;
  begin
    O:=V(0.23,2.38,-0.05);
    Rosette(V(0,0,0),1.08);
    Branch(V(0,-0.12,0),V(-0.49,0.93,0.29),V(0.02,2.10,0.08),O,0.108,0.065,0.15);
    Blade(OnBranch(V(0,-0.12,0),V(-0.49,0.93,0.29),V(0.02,2.10,0.08),O,0.33),Rad(2.97),Up,1.10,0.38,0.32,0.35,-0.32,Leaf,0.18);
    Blade(OnBranch(V(0,-0.12,0),V(-0.49,0.93,0.29),V(0.02,2.10,0.08),O,0.49),Rad(-1.48),Up,0.94,0.31,0.46,0.19,0.46,Leaf,0.65);
    Axis:=V(0.68,0.73,0.08).Normalize;
    U:=Cross(Axis,Up).Normalize; W:=Cross(Axis,U);
    for I:=0 to 9 do
    begin
      A:=Tau*I/10;
      D:=U*Cos(A)+W*Sin(A);
      H:=0.13+0.12*Sin(I*4.32);
      Blade(O,D,Axis,1.39+0.08*Cos(I*6.82),0.38,H,-0.18,0.49,Petal,I*0.054);
    end;
    for I:=0 to 6 do
    begin
      A:=Tau*(I+0.39)/7; D:=U*Cos(A)+W*Sin(A);
      Blade(O+Axis*0.04,D,Axis,1.01,0.37,0.59+0.08*Cos(I),-0.09,-0.37,Petal,0.56+I*0.07);
    end;
    Orb(O+Axis*0.15,0.32,0.29,Heart,0.9);
    N:=Detail(11,6);
    for I:=0 to N-1 do
    begin
      A:=Tau*I/N; D:=U*Cos(A)+W*Sin(A);
      Q:=O+Axis*(0.47+0.07*Sin(I*5.2))+D*0.31;
      Tube([O+D*0.13,Q],0.021,0.014,Thread,0.3);
      Orb(Q,0.052,0.061,Light,0.84);
    end;
    Orb(O+Axis*0.38,0.115,0.11,Light,0.35);
  end;

  procedure Trumpet(const O:TVec; Size,Phase:Single);
  var I,J,Cols,Rows:Integer; U,T,A,R,Height,Flute:Single; Q:TVec;
  begin
    Cols:=Detail(30,15);Rows:=Detail(8,4);
    for J:=0 to Rows do for I:=0 to Cols do
    begin
      T:=J/Rows; U:=I/Cols; A:=Tau*U;
      Flute:=Cos(5*A);
      R:=Size*(0.055+0.38*Sin(T*2.7)+0.43*Sqr(Sqr(T)));
      R:=R*(1+(0.055+0.15*T*T)*Flute);
      Height:=-Size*T*(1.09+0.11*T*T*Flute);
      Push(O+Rad(A)*R+Up*Height,U,T,Bell,Phase);
      Mesh.Vertices[NV-1].Bloom:=(Rad(A)*0.32+Up*(0.19+0.07*Flute))*(Size*T*T);
    end;
    Grid(Cols,Rows,True);
    for I:=0 to Detail(4,2) do
    begin
      Q:=O+Rad(Tau*I/5)*(0.15*Size)-Up*(Size*(1.17+0.21*Sin(I*4.6)));
      Tube([O,Q],0.016*Size,0.013*Size,Thread,Phase);
      Orb(Q,Size*0.068,Size*0.104,Light,Phase);
    end;
  end;

  procedure Bells;
  var O,Q,D:TVec; I:Integer; A:Single;
  begin
    Rosette(V(0,0,0),0.96);
    O:=V(-0.27,2.45,0.11);
    Branch(V(0,-0.12,0),V(0.41,0.8,-0.2),V(-0.22,1.26,0.24),O,0.10,0.074,0.32);
    for I:=0 to 2 do
    begin
      A:=2.17*I; D:=Rad(A);
      Q:=O+D*(1.12-0.16*I)+Up*(1.09-0.57*I);
      Branch(O,O+Up*(1.58-0.54*I),Q+Up*0.64,Q,0.071,0.029,I*0.34);
      Trumpet(Q,0.99-I*0.13,I*0.35);
      Blade(OnBranch(V(0,-0.12,0),V(0.41,0.8,-0.2),V(-0.22,1.26,0.24),O,0.29+0.16*I),Rad(A+0.63),Up,
        1.16-0.11*I,0.28,0.85,0.13,0.84,Leaf,I*0.24);
    end;
  end;

  procedure FernStem(const O,D:TVec; Size,Phase:Single);
  var I,J,N:Integer; A,T,R:Single; P:array[0..32] of TVec; Q,Side:TVec;
  begin
    Side:=Cross(D,Up);
    N:=Detail(27,16);
    P[0]:=O-Up*0.08;
    for I:=1 to 5 do
    begin
      T:=I/5;
      P[I]:=O+(Up*(2.45*T)-D*(0.18*Sin(T*Pi)))*Size;
    end;
    for I:=1 to N do
    begin
      T:=I/N; A:=Tau*1.36*T; R:=0.78*(1-0.86*T);
      P[5+I]:=O+(Up*(2.45+R*Sin(A))+D*(0.78-R*Cos(A)))*Size;
    end;
    Tube(Slice(P,N+6),Size*0.14,Size*0.027,Stem,Phase);
    Orb(P[5+N],0.10*Size,0.10*Size,Light,Phase);
    for I:=0 to 7 do
    begin
      T:=0.19+I*0.108; Q:=O+(Up*(2.45*T)-D*(0.18*Sin(T*Pi)))*Size;
      for J:=0 to 1 do
        Blade(Q,(Side*(J*2-1)+D*(0.44+0.23*Cos(I))).Normalize,Up,
          (1.14-0.55*T)*Size,0.15*Size,0.47*Size,0.13*Size,Sin(I)*0.45,Leaf,I*0.124);
    end;
    for I:=1 to Detail(7,4) do
    begin
      A:=I*0.52; R:=0.78*(1-0.86*A/(Tau*1.36));
      Q:=O+(Up*(2.45+R*Sin(A))+D*(0.78-R*Cos(A)))*Size;
      Orb(Q,0.076*Size,0.089*Size,Heart,Phase+I*0.13);
    end;
  end;

  procedure Fern;
  begin
    Rosette(V(0,0,0),1.24);
    FernStem(V(0,0,0),Rad(0.32),1.08,0.5);
    FernStem(V(-0.14,0,0.18),Rad(2.21),0.68,0.2);
    FernStem(V(0.12,0,-0.18),Rad(-1.81),0.52,0.8);
  end;

  procedure Mushroom(const O:TVec; Size,Phase:Single);
  var I,J,Cols,Rows:Integer; Q,P:TVec; U,T,A,R,H,Fold:Single;
  begin
    Q:=O+V(0.19,1.97,-0.05)*Size;
    Branch(O-Up*0.12,O+V(-0.49,1.19,0.2)*Size,Q+V(0.05,-0.38,0)*Size,Q,
      0.25*Size,0.12*Size,Phase);
    Cols:=Detail(32,16); Rows:=Detail(8,4);
    for J:=0 to Rows do for I:=0 to Cols do
    begin
      T:=J/Rows; U:=I/Cols; A:=Tau*U; R:=Sin(T*Pi*0.5);
      Fold:=0.065*Sin(A*5)+0.029*Cos(A*9);
      H:=0.24+0.89*Cos(T*Pi*0.5)+Sqr(R)*(Fold+0.18*Sin(A+Phase));
      P:=Q+(Rad(A)*(R*(1.55+Fold))+Up*H)*Size;
      Push(P,U,T,Cap,Phase);
      Mesh.Vertices[NV-1].Bloom:=(Rad(A)*0.14+Up*0.23)*(Size*R*R);
    end;
    Grid(Cols,Rows,True);
    for J:=0 to 2 do for I:=0 to Cols do
    begin
      U:=I/Cols; A:=Tau*U; T:=J/2; R:=0.06+0.94*T;
      Fold:=0.065*Sin(A*5)+0.029*Cos(A*9);
      H:=-0.16+0.40*T+Sqr(R)*(Fold+0.18*Sin(A+Phase))-0.09*Sin(T*Pi);
      P:=Q+(Rad(A)*(R*(1.55+Fold))+Up*H)*Size;
      Push(P,U,T,Gill,Phase);
      Mesh.Vertices[NV-1].Bloom:=(Rad(A)*0.14+Up*0.23)*(Size*R*R);
    end;
    Grid(Cols,2,True);
    if Size>0.8 then for I:=0 to Detail(8,4) do
    begin
      A:=I*2.39996; P:=Q+Rad(A)*(1.12*Size)+Up*(Size*0.18*Sin(A+Phase));
      Tube([P+Up*0.30,P-Up*(0.24+0.23*Sin(I*3.84))],0.014,0.011,Thread,Phase);
      Orb(P-Up*(0.24+0.23*Sin(I*3.84)),0.052,0.094,Light,Phase);
    end;
  end;

  procedure Parasols;
  begin
    Rosette(V(0,0,0),1.08);
    Mushroom(V(0,0,0),1.02,0.3);
    Mushroom(V(-1.04,0,0.02),0.50,0.8);
    Mushroom(V(-0.28,0,0.89),0.44,0.5);
  end;

  procedure Chandelier;
  var I,J,N:Integer; A,T,Size:Single; O,D,Q,L:TVec; Path:array[0..17] of TVec;
  begin
    Rosette(V(0,0,0),1.73);
    N:=Detail(17,9);
    for I:=0 to 2 do
    begin
      for J:=0 to N do
      begin
        T:=J/N;
        Path[J]:=Up*(T*5.7-0.09)+Rad(I*Tau/3+T*Tau)*(0.35+0.23*Cos(T*Tau))+
          V(0.26*Sin(T*Tau),0,0.15*T);
      end;
      Tube(Slice(Path,N+1),0.24,0.125,Stem,0.3*I);
    end;
    for I:=0 to 6 do
    begin
      A:=I*2.39996; D:=Rad(A);
      T:=0.5+0.48*(I/6);
      O:=Up*(T*5.7-0.09)+Rad((I mod 3)*Tau/3+T*Tau)*(0.35+0.23*Cos(T*Tau))+
        V(0.26*Sin(T*Tau),0,0.15*T);
      Q:=D*(2.14-0.12*I)+Up*(4.62+I*0.37);
      Branch(O,O+D*1.04+Up*0.16,Q-D*0.34-Up*0.69,Q,0.18,0.066,I*0.125);
      Size:=1.00-0.036*I;
      for J:=0 to 6 do
        Blade(Q,Rad(A+J*Tau/7),Up,Size*1.09,Size*0.42,Size*0.34,
          Size*0.31,0.43,Petal,0.15*J);
      L:=Q-Up*(0.92+0.45*Sin(I*1.9));
      Branch(Q,Q+D*0.21,L-D*0.06,L,0.04,0.016,I*0.18,Thread);
      Orb(L,0.17,0.39,Bell,I*0.14);
      Orb(L-Up*0.36,0.087,0.16,Light,I*0.14);
    end;
    for I:=0 to 11 do
      Blade(Up*5.38+V(0,0,0.15),Rad(Tau*I/12),Up,1.7,0.41,1.93+0.52*Sin(I*3.77),
        -0.32,0.75,Leaf,I*0.08);
  end;

begin
  NV:=0; NI:=0;
  Up:=V(0,1,0);
  case Species of
    tsLotus: begin Lotus; Butterfly(0.87,3.56) end;
    tsBells: begin Bells; Butterfly(1.34,1.08) end;
    tsFern: begin Fern; Butterfly(0.99,3.32) end;
    tsParasol: Parasols;
    tsChandelier: Chandelier;
  end;
  SetLength(Mesh.Vertices,NV);
  SetLength(Mesh.Indices,NI);
  Result:=Mesh;
end;
end.

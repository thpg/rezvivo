{ Extra curved sections for the three near scalp meshes. All dimensions in
  the control points are millimetres in head space, Y up, Z forward.
  Build once per cached groom. This reuses the scalp material and the same
  draw as the ordinary hairline. No scene nodes or per-frame CPU simulation. }
procedure AppendAnimeLocks(var Mesh:THairMesh;const Lod:Integer);
const
  { Spend the same 36 quads per close-up lock on smoother turns along
    the length. The two inner ribs straddle the crest. }
  Steps:array[0..2]of Integer=(12,6,4);
  Ribs:array[0..2]of Integer=(3,2,1);
var SegmentCount,Across,Side:Integer;
  procedure Lock(const A,B,C,D:TVector3;const HalfWidth,Volume,Seed:Single;
    const Zone:Integer;const Shift:TVector3);
  var I,J,K,First,Index:Integer;
      T,R,U,Bend,Width:Single;
      P,Along,Outward,AcrossHead:TVector3;
      V:THairVertex;
    procedure Triangle(const X,Y,Z:Integer);
    begin
      Mesh.Indices[Index]:=X;Mesh.Indices[Index+1]:=Y;Mesh.Indices[Index+2]:=Z;
      Inc(Index,3);
    end;
  begin
    First:=Length(Mesh.Vertices);
    Index:=Length(Mesh.Indices);
    SetLength(Mesh.Vertices,First+(SegmentCount+1)*(Across+1));
    SetLength(Mesh.Indices,Index+6*SegmentCount*Across);
    for I:=0 to SegmentCount do begin
      T:=I/SegmentCount;R:=1-T;
      P:=A*(R*R*R)+B*(3*R*R*T)+C*(3*R*T*T)+D*(T*T*T);
      Along:=((B-A)*(R*R)+(C-B)*(2*R*T)+(D-C)*(T*T)).Normalize;
      Outward:=Vector3(1.48*P.X,P.Y-62,P.Z-35).Normalize;
      AcrossHead:=TVector3.CrossProduct(Outward,Along).Normalize;
      Outward:=TVector3.CrossProduct(Along,AcrossHead).Normalize;
      { A rounded, inkable ribbon, broad at its bend and split at the tips.
        Keep a small finite tip for normal interpolation at glancing angles. }
      Width:=HalfWidth*(0.39+0.69*Sin(Pi*T*0.86))*(1-0.987*Power(T,4));
      if Zone=3 then Width:=HalfWidth*(0.39+0.69*Sin(Pi*T*0.73))*(1-0.978*Power(T,3.8));
      for J:=0 to Across do begin
        U:=2*J/Across-1;
        Bend:=Volume*(1-U*U)*(Width/HalfWidth);
        if Across=3 then Bend:=Bend*1.125;
        V.Position:=(P+AcrossHead*(Width*U)+Outward*Bend)*0.001;
        V.Normal:=(Outward+AcrossHead*(U*0.72)).Normalize;
        V.UV:=Vector2((U+1)*0.5,T);
        V.Bind:=Vector4(-2,T,Zone,Seed);
        V.Rest:=V.Position;
        V.GuideTangent:=Along;V.StrandTangent:=Along;
        { A second sweep shares the roots, topology and painted highlight. }
        V.HelmetDelta:=Shift*(T*T*0.001);
        K:=First+I*(Across+1)+J;
        Mesh.Vertices[K]:=V;
        if(I>0)and(J>0)then begin
          Triangle(K-Across-2,K-Across-1,K);
          Triangle(K-Across-2,K,K-1);
        end;
      end;
    end;
  end;
begin
  if (Lod<0)or(Lod>High(Steps))or(Length(Mesh.Vertices)=0)then Exit;
  SegmentCount:=Steps[Lod];Across:=Ribs[Lod];
  { The central part is offset. Adjacent tips alternate above the brow.
    The gap between the eyes is deliberately clear at the longest point. }
  Lock(Vector3(-16,161,50),Vector3(-25,185,120),Vector3(6,123,150),Vector3(-11,67,140),
    11.7,3.8,0.27,0,Vector3(21,15,0));
  Lock(Vector3(-10,163,49),Vector3(0,188,128),Vector3(24,128,146),Vector3(11,80,138),
    14.1,4.4,0.86,0,Vector3(21,8,-8));
  Lock(Vector3(-1,165,47),Vector3(26,186,109),Vector3(27,128,139),Vector3(38,76,129),
    13.3,4.5,0.47,0,Vector3(12,9,-7));
  Lock(Vector3(-21,162,47),Vector3(-37,176,115),Vector3(-9,113,145),Vector3(-30,77,137),
    14.6,4.4,0.74,0,Vector3(-7,8,-3));
  Lock(Vector3(-26,155,48),Vector3(-53,169,102),Vector3(-28,122,134),Vector3(-53,69,123),
    15,3.7,0.1,0,Vector3(-4,3,-4));
  { Secondary sweeps share the same root as the fringe. The smaller
    arcs let sky show through around the parting without alpha cards. }
  if Lod<2 then begin
    Lock(Vector3(-8,164,50),Vector3(35,181,114),Vector3(36,102,152),Vector3(-1,76,137),
      7.3,2.2,0.42,0,Vector3(18,9,-2));
    Lock(Vector3(-12,159,61),Vector3(-5,193,111),Vector3(-8,120,166),Vector3(19,95,142),
      5.2,1.9,0.44,0,Vector3(8,3,-2));
    Lock(Vector3(-9,164,45),Vector3(43,184,78),Vector3(17,92,155),Vector3(45,76,127),
      4.7,1.8,0.21,0,Vector3(4,8,-2));
    Lock(Vector3(-19,166,45),Vector3(-47,173,104),Vector3(-13,99,160),Vector3(-36,70,133),
      3.2,1.7,0.78,0,Vector3(3,3,2));
    Lock(Vector3(-15,164,48),Vector3(13,204,62),Vector3(63,166,80),Vector3(70,99,91),
      1.65,0.9,0.36,0,Vector3(4,3,0));
    Lock(Vector3(-18,163,40),Vector3(-32,190,67),Vector3(-63,163,99),Vector3(-84,97,62),
      1.34,0.72,0.14,0,Vector3(6,4,0));
  end;
  for Side:=-1 to 1 do if Side<>0 then begin
    Lock(Vector3(21*Side,165,47),Vector3(39*Side,173,98),Vector3(52*Side,129,130),
      Vector3(56*Side,55,99),15.9,5.1,0.53+Side*0.19,0,Vector3(4*Side,16,-3));
    { The longer outer locks turn in towards the jaw. They sit in front
      of the ear, leaving the iris and the lower lip unobstructed. }
    Lock(Vector3(26*Side,158,56),Vector3(70*Side,161,111),Vector3(90*Side,33,73),
      Vector3(44*Side,3,83),16,5.2,0.57+Side*0.28,1,Vector3(11*Side,-21,-9));
    Lock(Vector3(43*Side,144,42),Vector3(80*Side,135,87),Vector3(91*Side,5,76),
      Vector3(51*Side,-19+Side*5,78),17,6.6,0.39-Side*0.13,1,Vector3(13*Side,16,-8));
    Lock(Vector3(48*Side,143,41),Vector3(91*Side,125,85),Vector3(90*Side,37,61),
      Vector3(61*Side,-9,73),14.6,6.3,0.28-Side*0.24,2,Vector3(-9*Side,12,8));
    { Overlapping rear panels carry the bob from the temple to the nape.
      Tied styles leave this area open for the braid or ponytail. }
    Lock(Vector3(32*Side,161,22),Vector3(102*Side,144,37),Vector3(105*Side,10,-12),
      Vector3(63*Side,-36,3),23.1,7.3,0.54+Side*0.22,3,Vector3(14*Side,19,4));
    Lock(Vector3(31*Side,156,5),Vector3(105*Side,136,-8),Vector3(110*Side,2,-31),
      Vector3(69*Side,-48,-12),23.8,8.2,0.38-Side*0.14,3,Vector3(9*Side,21,-4));
    Lock(Vector3(18*Side,164,1),Vector3(67*Side,136,-70),Vector3(96*Side,-12,-75),
      Vector3(46*Side,-47,-33),26.2,8.2,0.55+Side*0.36,3,Vector3(14*Side,22,-9));
    Lock(Vector3(15*Side,162,9),Vector3(49*Side,140,-92),Vector3(51*Side,7,-90),
      Vector3(43*Side,-57,-54),26.6,8.3,0.67+Side*0.14,3,Vector3(19*Side,15,-9));
    Lock(Vector3(8*Side,160,1),Vector3(14*Side,148,-97),Vector3(24*Side,7,-97),
      Vector3(9*Side,-51,-61),25.3,7.7,0.47-Side*0.27,3,Vector3(6*Side,22,-8));
    if Lod<2 then begin
      { Small outward hooks vary the silhouette on both sides. The return
        curves end in the larger flowing panels, with a clear gap at the bow. }
      Lock(Vector3(36*Side,151,66),Vector3(81*Side,141,96),Vector3(114*Side,66,34),
        Vector3(72*Side,-3+12*Side,62),2.7,1.2,0.39+Side*0.15,2,Vector3(-9*Side,7,5));
      Lock(Vector3(51*Side,129,54),Vector3(103*Side,105,17),Vector3(116*Side,7,-17),
        Vector3(79*Side,-18-5*Side,-13),2.04,0.87,0.59+Side*0.21,2,Vector3(7*Side,-9,4));
      Lock(Vector3(54*Side,118,36),Vector3(106*Side,96,56),Vector3(116*Side,31,42),
        Vector3(61*Side,-7+6*Side,62),4.6,1.5,0.47-Side*0.21,2,Vector3(-3*Side,-7,11));
      Lock(Vector3(42*Side,143,41),Vector3(87*Side,146,69),Vector3(97*Side,17,71),
        Vector3(48*Side,-5-4*Side,82),5.24,2.2,0.32-Side*0.22,1,Vector3(3*Side,6,2));
      { Narrow, curved outlines sweep across the tips rather than
        ending at the same height as the broader rear panels. }
      Lock(Vector3(53*Side,122,15),Vector3(120*Side,119,-8),Vector3(119*Side,27,-55),
        Vector3(82*Side,-24+7*Side,-14),6.2,2.4,0.42+Side*0.22,3,Vector3(6*Side,2,7));
      { Keep a dark underlayer behind the ear when the loose tips separate. }
      Lock(Vector3(38*Side,149,12),Vector3(76*Side,102,-35),Vector3(89*Side,4,-74),
        Vector3(52*Side,-36,-29),26.6,7.8,0.47-Side*0.11,3,Vector3(5*Side,5,-5));
      Lock(Vector3(46*Side,142,8),Vector3(111*Side,129,-17),Vector3(122*Side,5,-58),
        Vector3(89*Side,-43+12*Side,-25),10.7,4.0,0.39-Side*0.17,3,Vector3(-6*Side,4,0));
      Lock(Vector3(28*Side,154,4),Vector3(49*Side,114,-117),Vector3(73*Side,-31,-71),
        Vector3(37*Side,-46,-43),11.2,3.8,0.52+Side*0.21,3,Vector3(13*Side,6,0));
      Lock(Vector3(15*Side,139,-42),Vector3(45*Side,94,-116),Vector3(9*Side,-31,-97),
        Vector3(30*Side,-59,-58),12.4,5.1,0.56-Side*0.11,3,Vector3(-4*Side,4,4));
      Lock(Vector3(39*Side,155,25),Vector3(115*Side,137,19),Vector3(101*Side,5,-5),
        Vector3(67*Side,-20,1),12.2,4.7,0.42+Side*0.31,3,Vector3(4*Side,2,7));
      Lock(Vector3(24*Side,156,12),Vector3(65*Side,131,-67),Vector3(79*Side,16,-87),
        Vector3(48*Side,-41,-81),15.2,6.0,0.67-Side*0.25,3,Vector3(6*Side,9,10));
      Lock(Vector3(53*Side,133,56),Vector3(78*Side,122,116),Vector3(64*Side,26,75),
        Vector3(74*Side,7,72),5.3,2.4,0.70-Side*0.15,1,Vector3(-7*Side,-17,-3));
      Lock(Vector3(46*Side,138,26),Vector3(102*Side,109,66),Vector3(97*Side,30,49),
        Vector3(61*Side,-13,70),13.3,5.4,0.17+Side*0.125,2,Vector3(12*Side,-7,4));
    end;
  end;
end;

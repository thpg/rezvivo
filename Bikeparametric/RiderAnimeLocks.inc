{ Extra curved sections for the three near scalp meshes. All dimensions in
  the control points are millimetres in head space, Y up, Z forward.
  Build once per cached groom. This reuses the scalp material and the same
  draw as the ordinary hairline. No scene nodes or per-frame CPU simulation. }
procedure AppendAnimeLocks(var Mesh:THairMesh;const Lod:Integer);
const
  Steps:array[0..2]of Integer=(9,6,4);
  Ribs:array[0..2]of Integer=(4,2,1);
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
      if Zone=3 then Width:=HalfWidth*(0.39+0.69*Sin(Pi*T*0.73))*(1-0.763*Power(T,7));
      for J:=0 to Across do begin
        U:=2*J/Across-1;
        Bend:=Volume*(1-U*U)*(Width/HalfWidth);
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
  Lock(Vector3(-16,161,50),Vector3(-25,185,120),Vector3(5,127,151),Vector3(-5,70,139),
    13.4,3.8,0.27,0,Vector3(21,15,0));
  Lock(Vector3(-10,163,49),Vector3(0,188,128),Vector3(30,124,145),Vector3(14,86,138),
    14.1,4.4,0.86,0,Vector3(21,8,-8));
  Lock(Vector3(-1,165,47),Vector3(26,186,109),Vector3(27,128,139),Vector3(38,76,129),
    13.3,4.5,0.47,0,Vector3(12,9,-7));
  Lock(Vector3(-21,162,47),Vector3(-37,176,115),Vector3(-8,116,146),Vector3(-25,82,136),
    14.6,4.4,0.74,0,Vector3(-7,8,-3));
  Lock(Vector3(-26,155,48),Vector3(-53,169,102),Vector3(-29,126,133),Vector3(-48,74,122),
    15,3.7,0.1,0,Vector3(-4,3,-4));
  for Side:=-1 to 1 do if Side<>0 then begin
    Lock(Vector3(21*Side,165,47),Vector3(39*Side,173,98),Vector3(52*Side,129,130),
      Vector3(56*Side,53,113),15.9,5.1,0.53+Side*0.19,0,Vector3(4*Side,16,-3));
    { The longer outer locks turn in towards the jaw. They sit in front
      of the ear, leaving the iris and the lower lip unobstructed. }
    Lock(Vector3(26*Side,158,56),Vector3(66*Side,155,113),Vector3(73*Side,62,107),
      Vector3(53*Side,2,108),16,5.2,0.57+Side*0.28,1,Vector3(11*Side,-21,-9));
    Lock(Vector3(43*Side,144,42),Vector3(80*Side,135,90),Vector3(76*Side,1,86),
      Vector3(63*Side,-24,96),17,6.6,0.39-Side*0.13,1,Vector3(13*Side,16,-8));
    Lock(Vector3(48*Side,143,41),Vector3(91*Side,125,85),Vector3(75*Side,50,53),
      Vector3(85*Side,-11,75),18.6,7.1,0.28-Side*0.24,2,Vector3(-9*Side,12,8));
    { Overlapping rear panels carry the bob from the temple to the nape.
      Tied styles leave this area open for the braid or ponytail. }
    Lock(Vector3(32*Side,161,22),Vector3(95*Side,141,52),Vector3(101*Side,16,14),
      Vector3(66*Side,-51,39),25.1,7.3,0.54+Side*0.22,3,Vector3(14*Side,19,4));
    Lock(Vector3(31*Side,156,5),Vector3(87*Side,145,-11),Vector3(93*Side,17,-29),
      Vector3(76*Side,-53,7),26,8.2,0.38-Side*0.14,3,Vector3(9*Side,21,-4));
    Lock(Vector3(18*Side,164,1),Vector3(67*Side,136,-70),Vector3(85*Side,-12,-45),
      Vector3(60*Side,-54,-21),27.4,8.2,0.55+Side*0.36,3,Vector3(14*Side,22,-9));
    Lock(Vector3(15*Side,162,9),Vector3(49*Side,140,-92),Vector3(51*Side,7,-90),
      Vector3(43*Side,-57,-54),26.6,8.3,0.67+Side*0.14,3,Vector3(19*Side,15,-9));
    Lock(Vector3(8*Side,160,1),Vector3(14*Side,148,-97),Vector3(24*Side,7,-97),
      Vector3(9*Side,-51,-61),25.3,7.7,0.47-Side*0.27,3,Vector3(6*Side,22,-8));
    if Lod<2 then begin
      Lock(Vector3(39*Side,155,25),Vector3(89*Side,137,19),Vector3(105*Side,21,6),
        Vector3(84*Side,-26,20),9.2,4.7,0.42+Side*0.31,3,Vector3(4*Side,2,7));
      Lock(Vector3(24*Side,156,12),Vector3(65*Side,131,-67),Vector3(79*Side,16,-87),
        Vector3(48*Side,-41,-81),15.2,6.0,0.67-Side*0.25,3,Vector3(6*Side,9,10));
      Lock(Vector3(53*Side,133,56),Vector3(78*Side,122,128),Vector3(52*Side,26,118),
        Vector3(74*Side,7,115),5.3,2.4,0.70-Side*0.15,1,Vector3(-7*Side,-17,-3));
      Lock(Vector3(46*Side,138,26),Vector3(94*Side,103,54),Vector3(90*Side,24,1),
        Vector3(72*Side,-28,37),20.1,6.2,0.17+Side*0.125,2,Vector3(12*Side,-7,4));
    end;
  end;
end;

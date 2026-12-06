{ Original procedural pedal meshes. Dimensions are in millimetres; X points
  forward, Y up, Z out along the spindle. No model assets or per-frame work.
  The authored shoe cleat still targets the spindle at Y=0. The support face
  keeps the old -2 mm visual clearance; this is not a new IK/stack-height offset. }
unit BikeParametric_Pedals;
{$mode objfpc}{$H+}
interface
uses CastleVectors, X3DNodes, BikeParametric, BikeFamilies;

const BIKE_PEDAL_SUPPORT_Y_MM = -2.0;

procedure BuildBikePedal(Ctx:TBikeBuildContext;Parent:TTransformNode;
  Kind:TBikePedalKind;CenterOffsetMM,Side:Single;Classic:Boolean);

implementation
uses Math, BikeSurfaceMaterial;

procedure BuildBikePedal(Ctx:TBikeBuildContext;Parent:TTransformNode;
  Kind:TBikePedalKind;CenterOffsetMM,Side:Single;Classic:Boolean);
var
  M:Single;DL:Integer;Body,Metal,BodySpec,SteelSpec:TVector3;
  OldFinish:TBikeSurfaceFinish;OldRole:TBikeColorRole;

  function P(X,Y,Z:Single):TVector3;
  begin Result:=Vector3(X*M,Y*M,(CenterOffsetMM+Z)*Side*M)end;

  procedure Box(X,Y,Z,W,H,D:Single;const C,Spec:TVector3;Shine:Single);
  const Faces:array[0..5,0..3]of Integer=(
    (3,2,1,0),(4,5,6,7),(0,1,5,4),
    (3,7,6,2),(0,4,7,3),(1,2,6,5));
  var Coord:TCoordinateNode;Mesh:TIndexedFaceSetNode;I,J:Integer;
      HX,HY,HZ:Single;
  begin
    HX:=W*0.5;HY:=H*0.5;HZ:=D*0.5;
    Coord:=TCoordinateNode.Create;Mesh:=TIndexedFaceSetNode.Create;
    Mesh.Coord:=Coord;Mesh.Solid:=True;Mesh.CreaseAngle:=0.6;
    Coord.FdPoint.Items.Add(P(X-HX,Y-HY,Z-HZ));
    Coord.FdPoint.Items.Add(P(X+HX,Y-HY,Z-HZ));
    Coord.FdPoint.Items.Add(P(X+HX,Y+HY,Z-HZ));
    Coord.FdPoint.Items.Add(P(X-HX,Y+HY,Z-HZ));
    Coord.FdPoint.Items.Add(P(X-HX,Y-HY,Z+HZ));
    Coord.FdPoint.Items.Add(P(X+HX,Y-HY,Z+HZ));
    Coord.FdPoint.Items.Add(P(X+HX,Y+HY,Z+HZ));
    Coord.FdPoint.Items.Add(P(X-HX,Y+HY,Z+HZ));
    for I:=0 to 5 do begin
      if Side>0 then for J:=0 to 3 do Mesh.FdCoordIndex.Items.Add(Faces[I,J])
      else for J:=3 downto 0 do Mesh.FdCoordIndex.Items.Add(Faces[I,J]);
      Mesh.FdCoordIndex.Items.Add(-1);
    end;
    { The same crease key batches all pedal parts of one material. Box
      edges remain flat because their 90-degree angle exceeds this value. }
    Ctx.EmitBatched(Mesh,Coord,C,Spec,Shine,0.6,TMatrix4.Identity);
  end;

  procedure Cylinder(X1,Y1,Z1,X2,Y2,Z2,R:Single;
    const C,Spec:TVector3;Shine:Single);
  var Coord:TCoordinateNode;Mesh:TIndexedFaceSetNode;A,B,Axis,U,V,H,Q:TVector3;
      I,J,N,K:Integer;Angle:Single;
    procedure Face(const Indices:array of Integer);
    var T:Integer;
    begin
      for T:=0 to High(Indices)do Mesh.FdCoordIndex.Items.Add(Indices[T]);
      Mesh.FdCoordIndex.Items.Add(-1);
    end;
  begin
    A:=P(X1,Y1,Z1);B:=P(X2,Y2,Z2);Axis:=(B-A).Normalize;
    H:=Vector3(0,1,0);if Abs(Axis.Y)>0.9 then H:=Vector3(1,0,0);
    U:=TVector3.CrossProduct(Axis,H).Normalize;
    V:=TVector3.CrossProduct(Axis,U);
    N:=6+2*DL;Coord:=TCoordinateNode.Create;Mesh:=TIndexedFaceSetNode.Create;
    Mesh.Coord:=Coord;Mesh.Solid:=True;Mesh.CreaseAngle:=0.6;
    for J:=0 to 1 do for I:=0 to N-1 do begin
      Angle:=2*Pi*I/N;Q:=U*(Cos(Angle)*R*M)+V*(Sin(Angle)*R*M);
      if J=0 then Q:=Q+A else Q:=Q+B;
      Coord.FdPoint.Items.Add(Q);
    end;
    for I:=0 to N-1 do begin K:=(I+1)mod N;Face([I,K,N+K,N+I])end;
    for I:=1 to N-2 do begin Face([0,I+1,I]);Face([N,N+I,N+I+1])end;
    Ctx.EmitBatched(Mesh,Coord,C,Spec,Shine,0.6,TMatrix4.Identity);
  end;

  { Convex X/Z outline with a bevel on both faces. Coordinate reflection for
    the left side is accompanied by reversed winding, never negative scale. }
  procedure Hull(const Outline:array of TVector2;Bottom,Top,Bevel:Single;
    const C,Spec:TVector3;Shine:Single);
  var Coord:TCoordinateNode;Mesh:TIndexedFaceSetNode;N,K,L:Integer;Y,S:Single;
    procedure Face(const A:array of Integer);
    var Q:Integer;
    begin
      if Side>0 then for Q:=0 to High(A)do Mesh.FdCoordIndex.Items.Add(A[Q])
      else for Q:=High(A)downto 0 do Mesh.FdCoordIndex.Items.Add(A[Q]);
      Mesh.FdCoordIndex.Items.Add(-1);
    end;
  begin
    N:=Length(Outline);Coord:=TCoordinateNode.Create;
    Mesh:=TIndexedFaceSetNode.Create;Mesh.Coord:=Coord;Mesh.Solid:=True;Mesh.CreaseAngle:=0.6;
    for L:=0 to 3 do begin
      case L of
        0:begin Y:=Bottom;S:=0.91 end;
        1:begin Y:=Bottom+Bevel;S:=1 end;
        2:begin Y:=Top-Bevel;S:=1 end;
        else begin Y:=Top;S:=0.91 end;
      end;
      for K:=0 to N-1 do Coord.FdPoint.Items.Add(P(Outline[K].X*S,Y,Outline[K].Y*S));
    end;
    for L:=0 to 2 do for K:=0 to N-1 do
      Face([L*N+K,(L+1)*N+K,(L+1)*N+(K+1)mod N,L*N+(K+1)mod N]);
    for K:=1 to N-2 do begin
      Face([0,K,K+1]);Face([3*N,3*N+K+1,3*N+K]);
    end;
    Ctx.EmitBatched(Mesh,Coord,C,Spec,Shine,0.6,TMatrix4.Identity);
  end;

  { Open platform cage. Holes remain holes even at the distant LOD, rather
    than turning the larger platform into a solid square under the shoe. }
  procedure Cage(HalfLength,HalfWidth:Single);
  var Coord:TCoordinateNode;Mesh:TIndexedFaceSetNode;Outline:array[0..7]of TVector2;
      K,L,Nx:Integer;Y,XS,ZS:Single;
    procedure Face(A,B,C,D:Integer);
    begin
      if Side>0 then begin
        Mesh.FdCoordIndex.Items.Add(A);Mesh.FdCoordIndex.Items.Add(B);
        Mesh.FdCoordIndex.Items.Add(C);Mesh.FdCoordIndex.Items.Add(D);
      end else begin
        Mesh.FdCoordIndex.Items.Add(D);Mesh.FdCoordIndex.Items.Add(C);
        Mesh.FdCoordIndex.Items.Add(B);Mesh.FdCoordIndex.Items.Add(A);
      end;
      Mesh.FdCoordIndex.Items.Add(-1);
    end;
  begin
    Outline[0]:=Vector2(-HalfLength,-HalfWidth*0.68);
    Outline[1]:=Vector2(-HalfLength*0.76,-HalfWidth);
    Outline[2]:=Vector2(HalfLength*0.76,-HalfWidth);
    Outline[3]:=Vector2(HalfLength,-HalfWidth*0.68);
    Outline[4]:=Vector2(HalfLength,HalfWidth*0.68);
    Outline[5]:=Vector2(HalfLength*0.76,HalfWidth);
    Outline[6]:=Vector2(-HalfLength*0.76,HalfWidth);
    Outline[7]:=Vector2(-HalfLength,HalfWidth*0.68);
    Coord:=TCoordinateNode.Create;Mesh:=TIndexedFaceSetNode.Create;
    Mesh.Coord:=Coord;Mesh.Solid:=True;Mesh.CreaseAngle:=0.6;
    for L:=0 to 3 do begin
      if L<2 then Y:=-15 else Y:=-4;
      if Odd(L)then begin XS:=0.72;ZS:=0.76 end else begin XS:=1;ZS:=1 end;
      for K:=0 to 7 do Coord.FdPoint.Items.Add(P(Outline[K].X*XS,Y,Outline[K].Y*ZS));
    end;
    for K:=0 to 7 do begin
      Nx:=(K+1)mod 8;
      Face(K,Nx,8+Nx,8+K);              { bottom }
      Face(16+K,24+K,24+Nx,16+Nx);     { top }
      Face(K,16+K,16+Nx,Nx);           { outer edge }
      Face(8+K,8+Nx,24+Nx,24+K);       { inner edge }
    end;
    Ctx.EmitBatched(Mesh,Coord,Body,BodySpec,0.40,0.6,TMatrix4.Identity);
  end;

  procedure Road;
  const Shape:array[0..7]of TVector2=(
    (X:-43;Y:-17),(X:-29;Y:-32),(X:17;Y:-30),(X:37;Y:-14),
    (X:37;Y:14),(X:17;Y:30),(X:-29;Y:32),(X:-43;Y:17));
  begin
    Hull(Shape,-17,-4,2,Body,BodySpec,0.35);
    { Broad support plate, narrow toe hook and separate rear latch. }
    Box(-5,BIKE_PEDAL_SUPPORT_Y_MM-1,0,38,2,52,Metal,SteelSpec,0.55);
    Box(31,-5,0,10,6,24,Metal,SteelSpec,0.55);
    Box(-36,-6,0,11,8,31,Metal,SteelSpec,0.55);
    if DL>=1 then begin
      { The dark centre stays recessed; the two retaining lips reach the
        old cleat clearance plane without entering the shoe. }
      Box(26,-3,0,6,2,25,Body,BodySpec,0.35);
      Box(-30,-3,0,5,2,27,Body,BodySpec,0.35);
      Cylinder(-37,-10,-16,-37,-10,16,2.6,Metal,SteelSpec,0.55);
    end;
    if DL>=2 then begin
      Box(-41,-10,0,3,4,9,Body,BodySpec,0.35);
      Cylinder(-40,-8,0,-40,-6,0,1.5,Metal,SteelSpec,0.55);
    end;
  end;

  procedure Mtb;
  const Shape:array[0..7]of TVector2=(
    (X:-23;Y:-12),(X:-16;Y:-22),(X:16;Y:-22),(X:23;Y:-12),
    (X:23;Y:12),(X:16;Y:22),(X:-16;Y:22),(X:-23;Y:12));
  var Sgn,I,J:Integer;Y:Single;
  begin
    Hull(Shape,-17,-7,1.5,Body,BodySpec,0.35);
    { Two open, opposed jaws on both faces. No full shoe-sized deck: the
      compact central mechanism and the gaps define an MTB contact pedal. }
    for Sgn:=-1 to 1 do if Sgn<>0 then begin
      if Sgn=1 then Y:=BIKE_PEDAL_SUPPORT_Y_MM-2 else Y:=-20;
      for I:=-1 to 1 do if I<>0 then begin
        Box(I*24,Y,0,8,4,34,Metal,SteelSpec,0.55);
        Box(I*17,Y-2*Sgn,-17,9,4,5,Metal,SteelSpec,0.55);
        Box(I*17,Y-2*Sgn,17,9,4,5,Metal,SteelSpec,0.55);
        if DL>=1 then begin
          Cylinder(I*25,Y-3*Sgn,-19,I*25,Y-3*Sgn,19,2.5,Metal,SteelSpec,0.55);
          { Recess under the jaw remains open; no overlaid coplanar faces. }
          Box(I*22,Y,0,3,4,16,Body,BodySpec,0.35);
        end;
        if DL>=2 then for J:=-1 to 1 do if J<>0 then
          Cylinder(I*20,Y-3*Sgn,J*12,I*20,Y-3*Sgn,J*16,3.1,Metal,SteelSpec,0.55);
      end;
    end;
  end;

  procedure Platform;
  var HL,HW:Single;I,J:Integer;
  begin
    if Classic then begin
      HL:=47;HW:=44;Ctx.Finish:=bsfChrome;Body:=Ctx.Colors.Chrome;
      BodySpec:=Ctx.Colors.ChromeSpec;
    end else begin HL:=50;HW:=48 end;
    Cage(HL,HW);
    Box(0,-9,0,15,12,HW*1.64,Body,BodySpec,0.40);
    for I:=-1 to 1 do if I<>0 then
      Box(I*24,-9,0,7,10,HW*1.62,Body,BodySpec,0.40);
    { Continuous raised edge pads preserve support/silhouette at every LOD;
      close LOD adds individually visible gripping pins or cage teeth. }
    for I:=-1 to 1 do if I<>0 then
      Box(I*(HL-3),BIKE_PEDAL_SUPPORT_Y_MM-1,0,4,2,HW*1.25,Body,BodySpec,0.40);
    if DL>=1 then for I:=-1 to 1 do if I<>0 then
      for J:=-1 to 1 do if J<>0 then begin
        Box(I*HL*0.76,-3,J*HW*0.82,3,2,3,Body,BodySpec,0.40);
        if DL>=2 then Box(I*HL*0.37,-3,J*HW*0.91,3,2,3,Body,BodySpec,0.40);
      end;
    if not Classic then begin
      Ctx.Finish:=bsfPlain;
      { Both pedal reflectors are amber, inset between the gripping edges. }
      for I:=-1 to 1 do if I<>0 then
        Box(I*(HL+0.5),-10,0,1.5,5,27,Vector3(0.69,0.34,0.045),BodySpec,0.35);
    end;
  end;

begin
  M:=Ctx.Skeleton.MM;DL:=Ctx.DetailLevel;
  Body:=Vector3(0.045,0.051,0.059);BodySpec:=Vector3(0.20,0.22,0.25);
  Metal:=Vector3(0.40,0.43,0.46);SteelSpec:=Vector3(0.60,0.63,0.67);
  OldFinish:=Ctx.Finish;OldRole:=Ctx.ColorRole;
  Ctx.Finish:=bsfPlain;Ctx.ColorRole:=bcrNone;Ctx.BeginAccum(Parent);
  try
    { Only the inner stub is exposed, rather than a metal rod through the
      support face. The pedal centre and the shoe's stance are unchanged. }
    Cylinder(0,0,-CenterOffsetMM-8,0,0,-20,3.5,Metal,SteelSpec,0.55);
    Cylinder(0,-4,-27,0,-4,-18,6,Metal,SteelSpec,0.55);
    case Kind of
      bpkRoadContact:Road;
      bpkMtbContact:Mtb;
      bpkPlatform:Platform;
    end;
  finally
    Ctx.EndAccum;Ctx.Finish:=OldFinish;Ctx.ColorRole:=OldRole;
  end;
end;
end.

{ A pedal catamaran in the same local metres as a bicycle.
  +X faces the bow, +Y is up, +Z is starboard. The waterline is Y=0.
  X3D owns every node. The record only retains the moving anchors. }
unit BikePedalCatamaran;

{$mode objfpc}{$H+}{$modeswitch advancedrecords}

interface

uses CastleVectors, X3DNodes;

const
  CatamaranFloatOffset=0.502;
  CatamaranPaddleX=-0.947;

type
  { Shared by the mesh, contacts and the two shadow passes. All points
    are expressed about the same waterline as the ride transform. }
  TCatamaranLayout = record
    Seat,Drive,Bar,SeatBase,BarBase:TVector3;
  end;

  TPedalCatamaran = record
  private
    FWheel,FCrank,FBar:TTransformNode;
    FFootplate:array[0..1] of TTransformNode;
    FLastDrive:TVector3;
    FHasDrive:Boolean;
  public
    Layout:TCatamaranLayout;
    procedure Build(Parent:TTransformNode;const SeatFromBB,CrankR,CrankL:TVector3;
      HalfStance:Single);
    procedure Pedal(Angle,PitchR,PitchL:Single;const Right,Left:TVector3);
    procedure Steer(Angle:Single;out Right,Left:TVector3);
  end;

{ A single representative part for the ride's colour and depth warmup. }
procedure AddCatamaranShaderSample(const Parent:TX3DRootNode);

implementation

uses Math;

type
  TFinish=(Gelcoat,Lagoon,Amber,Midnight,Alloy,Rubber);
  TPart=record
    Faces:TIndexedFaceSetNode;
    Coord:TCoordinateNode;
  end;

const
  { Linear albedos. The dark edge is a continuous resilient rubbing strip. }
  Tint:array[TFinish] of array[0..2] of Single=(
    (0.87,0.89,0.84),(0.008,0.43,0.49),(1.0,0.275,0.018),
    (0.013,0.060,0.120),(0.43,0.48,0.51),(0.020,0.029,0.038));
  GripSpan=0.236;
  PaddleY=0.115;

{ A batch for each finish in each moving part. No separate scene or
  time sensor for the floats, drive, footrests or individual blades. }
type
  TBoatBuilder=class
    Root:TTransformNode;
    Parts:array[TFinish] of TPart;
    procedure Start(Node:TTransformNode);
    function Part(Color:TFinish):TPart;
    procedure Loft(Color:TFinish;const Points:array of TVector3;
      const Radii:array of TVector2;const Up:TVector3;Roundness:Single;Steps:Integer);
    procedure Tube(Color:TFinish;const A,B:TVector3;Radius:Single;Steps:Integer=10);
    procedure Cushion(Color:TFinish;const Center,Axis,Up:TVector3;
      HalfLength,HalfHeight,HalfWidth,R:Single);
    procedure Float(Side:Integer);
    procedure Hull(const Fit:TCatamaranLayout);
    procedure Wheel;
    procedure Crank(const Right,Left:TVector3;Q:Single);
  end;

procedure TBoatBuilder.Start(Node:TTransformNode);
begin
  Root:=Node;
  FillChar(Parts,SizeOf(Parts),0);
end;

function TBoatBuilder.Part(Color:TFinish):TPart;
var S:TShapeNode;A:TAppearanceNode;M:TMaterialNode;Gloss:Single;
begin
  if Parts[Color].Faces=nil then begin
    S:=TShapeNode.Create;Root.AddChildren(S);
    A:=TAppearanceNode.Create;S.Appearance:=A;
    M:=TMaterialNode.Create;A.Material:=M;
    M.DiffuseColor:=Vector3(Tint[Color,0],Tint[Color,1],Tint[Color,2]);
    case Color of
      Alloy:Gloss:=0.55;
      Rubber,Midnight:Gloss:=0.045;
      else Gloss:=0.22;
    end;
    M.SpecularColor:=Vector3(Gloss,Gloss,Gloss);M.Shininess:=0.35;
    M.AmbientIntensity:=0.44;
    Parts[Color].Coord:=TCoordinateNode.Create;
    Parts[Color].Faces:=TIndexedFaceSetNode.Create;
    S.Geometry:=Parts[Color].Faces;
    Parts[Color].Faces.Coord:=Parts[Color].Coord;
    Parts[Color].Faces.Solid:=True;
    Parts[Color].Faces.CreaseAngle:=1.04;
  end;
  Result:=Parts[Color];
end;

procedure Quad(const P:TPart;A,B,C,D:Integer);inline;
begin
  with P.Faces.FdCoordIndex.Items do begin
    Add(A);Add(B);Add(C);Add(D);Add(-1);
  end;
end;

function Soft(A,Roundness:Single):Single;inline;
begin
  if Abs(A)<1e-6 then Exit(0);
  if Roundness=1 then Exit(A);
  Result:=Power(Abs(A),Roundness);
  if A<0 then Result:=-Result;
end;

procedure TBoatBuilder.Loft(Color:TFinish;const Points:array of TVector3;
  const Radii:array of TVector2;const Up:TVector3;Roundness:Single;Steps:Integer);
var P:TPart;I,J,B,K:Integer;T,U,V:TVector3;R:TVector2;A:Single;
begin
  P:=Part(Color);
  B:=P.Coord.FdPoint.Count;
  for I:=0 to High(Points) do begin
    T:=(Points[Min(High(Points),I+1)]-Points[Max(0,I-1)]).Normalize;
    U:=Up-T*TVector3.DotProduct(Up,T);
    if U.LengthSqr<0.0001 then U:=Vector3(1,0,0)-T*T.X;
    U:=U.Normalize;
    V:=TVector3.CrossProduct(T,U);
    R:=Radii[Min(High(Radii),I)];
    for J:=0 to Steps-1 do begin
      A:=J*(2*Pi/Steps);
      P.Coord.FdPoint.Items.Add(Points[I]+
        U*(R.X*Soft(Cos(A),Roundness))+V*(R.Y*Soft(Sin(A),Roundness)));
    end;
    if I>0 then begin
      for J:=0 to Steps-1 do begin
        K:=(J+1) mod Steps;
        Quad(P,B+J,B+K,B+Steps+K,B+Steps+J);
      end;
      Inc(B,Steps);
    end;
  end;
  with P.Faces.FdCoordIndex.Items do begin
    for J:=Steps-1 downto 0 do Add(B-High(Points)*Steps+J);
    Add(-1);
    for J:=0 to Steps-1 do Add(B+J);
    Add(-1);
  end;
end;

procedure TBoatBuilder.Tube(Color:TFinish;const A,B:TVector3;Radius:Single;Steps:Integer);
begin
  Loft(Color,[A,B],[Vector2(Radius,Radius)],Vector3(0,1,0),1,Steps);
end;

procedure TBoatBuilder.Cushion(Color:TFinish;const Center,Axis,Up:TVector3;
  HalfLength,HalfHeight,HalfWidth,R:Single);
var T,V:TVector3;
begin
  V:=Axis.Normalize;T:=V*HalfLength;V:=V*R;
  Loft(Color,[Center-T,Center-T+V*0.26,Center-T+V,Center+T-V,Center+T-V*0.26,Center+T],
    [Vector2(HalfHeight-R,HalfWidth-R),Vector2(HalfHeight-R*0.32,HalfWidth-R*0.32),
     Vector2(HalfHeight,HalfWidth),Vector2(HalfHeight,HalfWidth),
     Vector2(HalfHeight-R*0.32,HalfWidth-R*0.32),Vector2(HalfHeight-R,HalfWidth-R)],
    Up,0.46,12);
end;

{ Each station uses the same asymmetric transverse section, from
  rounded keel to spray lip and a nearly flat walking surface. }
procedure TBoatBuilder.Float(Side:Integer);
const
  X:array[0..17] of Single=(-1.40,-1.382,-1.334,-1.245,-1.08,-0.87,
    -0.65,-0.60,-0.55,-0.21,0.42,0.83,1.05,1.13,1.34,1.478,1.532,1.55);
  Sz:array[0..17] of Single=(0.16,0.46,0.71,0.90,0.98,1,1,1,1,1,1,
    0.96,0.87,0.81,0.57,0.265,0.13,0.039);
  RaiseY:array[0..17] of Single=(0.064,0.055,0.034,0.012,0.003,0,0,0,0,0,0,
    0.008,0.023,0.032,0.063,0.113,0.14,0.15);
  Y:array[0..13] of Single=(0.285,0.281,0.269,0.247,0.206,0.201,0.177,
    0.17,0.149,0.131,0.066,-0.054,-0.137,-0.161);
  Z:array[0..13] of Single=(0,0.106,0.156,0.184,0.203,0.210,0.211,0.204,
    0.204,0.203,0.199,0.165,0.092,0);
  Slices=26;
var K,J,N,L,S:Integer; P:TPart;C:TFinish;Z0:Single;R,B,T:TVector3;
    Rings:array[0..1,0..Slices-1] of TVector3;
    Indices:array[TFinish,0..1,0..Slices-1] of Integer;
  function At(Ring,Pos:Integer):Integer;
  begin
    Result:=Indices[C,Ring,Pos];
    if Result<0 then begin
      Result:=P.Coord.FdPoint.Count;
      P.Coord.FdPoint.Items.Add(Rings[Ring,Pos]);
      Indices[C,Ring,Pos]:=Result;
    end;
  end;
begin
  Z0:=Side*CatamaranFloatOffset;
  FillChar(Indices,SizeOf(Indices),255);
  for K:=0 to High(X) do begin
    L:=K and 1;S:=1-L;
    for C:=Low(TFinish) to High(TFinish) do
      FillChar(Indices[C,L],SizeOf(Indices[C,L]),255);
    for J:=0 to Slices-1 do begin
      N:=Min(J,Slices-J);
      T:=Vector3(X[K],RaiseY[K]+0.12+(Y[N]-0.12)*(0.31+0.69*Sz[K]),Z[N]*Sz[K]);
      if J>13 then T.Z:=-T.Z;
      T.Z:=T.Z+Z0;
      Rings[L,J]:=T;
    end;
    if K>0 then for J:=0 to Slices-1 do begin
      N:=Min(J,Slices-1-J);
      case N of
        0..4:if K>=14 then C:=Amber
             else if (K=13) or (K=7) then C:=Lagoon
             else C:=Gelcoat;
        5:C:=Midnight;
        6,7:C:=Gelcoat;
        8:if (K>=13) or (K<=7) then C:=Amber else C:=Gelcoat;
        9,10:C:=Lagoon;
        else C:=Midnight;
      end;
      P:=Part(C);
      N:=(J+1) mod Slices;
      Quad(P,At(S,J),At(S,N),At(L,N),At(L,J));
    end;
    if (K=0) or (K=High(X)) then begin
      if K=0 then C:=Gelcoat else C:=Amber;
      P:=Part(C);
      for J:=0 to Slices-1 do begin
        if K=0 then N:=Slices-1-J else N:=J;
        P.Faces.FdCoordIndex.Items.Add(At(L,N));
      end;
      P.Faces.FdCoordIndex.Items.Add(-1);
    end;
  end;
  { Stepping pad with channels, grab handle and bow mooring eye. }
  B:=Vector3(1,0,0);R:=Vector3(0,1,0);
  Cushion(Midnight,Vector3(0.06,0.287,Z0),B,R,0.454,0.008,0.135,0.006);
  for K:=0 to 8 do
    Tube(Rubber,Vector3(-0.31+K*0.093,0.295,Z0-0.108),
      Vector3(-0.31+K*0.093,0.295,Z0+0.108),0.0035,6);
  for K:=-1 to 1 do if K<>0 then begin
    T:=Vector3(-0.943,0.28,Z0);
    if K=1 then T:=Vector3(0.825,0.285,Z0);
    Loft(Alloy,[T-B*0.167-R*0.016,T-B*0.156+R*0.042,T-B*0.136+R*0.061,
      T-B*0.114+R*0.070,T+B*0.114+R*0.070,T+B*0.136+R*0.061,
      T+B*0.156+R*0.042,T+B*0.167-R*0.016],
      [Vector2(0.012,0.012)],Vector3(0,0,1),1,10);
    Tube(Midnight,T-B*0.115+R*0.070,T+B*0.115+R*0.070,0.016);
  end;
end;

procedure TBoatBuilder.Hull(const Fit:TCatamaranLayout);
var I,J:Integer;Z0:Single;B,R,T,U,Axis,D,Seat,Drive,Bar:TVector3;
begin
  Seat:=Fit.Seat;Drive:=Fit.Drive;Bar:=Fit.Bar;
  B:=Vector3(1,0,0);R:=Vector3(0,1,0);D:=Vector3(0,0,1);
  Float(-1);Float(1);
  { Recessed cockpit floor, forward cross-deck, splash coaming. }
  Cushion(Gelcoat,Vector3(0.096,0.101,0),B,R,0.755,0.050,0.391,0.026);
  Cushion(Midnight,Vector3(0.16,0.149,0),B,R,0.446,0.008,0.252,0.006);
  Cushion(Gelcoat,Vector3(0.851,0.212,0),B,R,0.20,0.078,0.402,0.042);
  Cushion(Lagoon,Vector3(0.865,0.283,0),B,R,0.154,0.033,0.336,0.025);
  for I:=-1 to 1 do if I<>0 then begin
    Z0:=I*0.302;
    Cushion(Lagoon,Vector3(0.068,0.168,Z0),B,R,0.768,0.075,0.077,0.031);
    { Stern forks house the paddle bearings. }
    Tube(Midnight,Vector3(CatamaranPaddleX,PaddleY,I*0.236),Vector3(-0.49,0.185,Z0),0.041);
    Tube(Alloy,Vector3(CatamaranPaddleX,PaddleY,I*0.221),Vector3(CatamaranPaddleX,PaddleY,I*0.407),0.037);
    Tube(Midnight,Vector3(CatamaranPaddleX,PaddleY,I*0.214),Vector3(CatamaranPaddleX,PaddleY,I*0.255),0.068,14);
  end;
  { Central moulding and a sealed chain case between the feet. }
  T:=Fit.SeatBase;
  Cushion(Gelcoat,T-R*0.052,B,R,0.153,0.096,0.331,0.055);
  Loft(Lagoon,[T,T+R*0.09,T+R*0.17,Seat-R*0.19,Seat-R*0.075],
    [Vector2(0.133,0.204),Vector2(0.116,0.140),Vector2(0.086,0.097),
     Vector2(0.065,0.065),Vector2(0.085,0.076)],B,0.6,16);
  Axis:=(Drive-T).Normalize;
  Cushion(Midnight,(T+Drive)*0.5,Axis,R,(T-Drive).Length*0.5+0.057,0.064,0.037,0.03);
  Tube(Lagoon,Drive-D*0.047,Drive+D*0.047,0.099,22);
  Tube(Alloy,Drive-D*0.054,Drive+D*0.054,0.046,16);
  { A low wraparound seat with piping, sloping bolster and back shell. }
  Cushion(Gelcoat,Seat-R*0.088-B*0.015,B,R,0.172,0.041,0.132,0.033);
  Cushion(Amber,Seat-R*0.059-B*0.017,B,R,0.163,0.018,0.135,0.013);
  Cushion(Midnight,Seat-R*0.033-B*0.017,B,R,0.162,0.034,0.136,0.024);
  Axis:=Vector3(-0.21,0.978,0);
  T:=Seat-B*0.194+R*0.075;
  Cushion(Gelcoat,T,Axis,B,0.181,0.041,0.156,0.029);
  Cushion(Midnight,T+B*0.032+R*0.019,Axis,B,0.158,0.028,0.151,0.020);
  U:=Vector3(-Axis.Y,Axis.X,0);
  Cushion(Lagoon,T+U*0.042+Axis*0.039,Axis,B,0.081,0.009,0.103,0.007);
  for J:=0 to 2 do
    Tube(Midnight,T+U*0.051+Axis*(0.012+J*0.026)-D*0.069,
      T+U*0.051+Axis*(0.012+J*0.026)+D*0.069,0.006,6);
  { Steering column slopes back from the forward beam. }
  T:=Fit.BarBase;
  U:=Bar-R*0.048;
  Axis:=(U-T).Normalize;
  Loft(Gelcoat,[T,T+Axis*0.125,T+Axis*0.21,U-Axis*0.162],
    [Vector2(0.131,0.147),Vector2(0.113,0.112),Vector2(0.092,0.087),
     Vector2(0.046,0.049)],B,0.60,14);
  Tube(Alloy,U-Axis*0.19,Bar-R*0.036,0.027,12);
  Tube(Rubber,Bar-R*0.086,Bar,0.038,12);
end;

procedure AddCatamaranShaderSample(const Parent:TX3DRootNode);
var Builder:TBoatBuilder; Sample:TTransformNode;
begin
  { All finishes share one type of geometry and material. Use the actual
    rendering path without allocating a vessel for every prepared rider. }
  Sample:=TTransformNode.Create;
  Parent.AddChildren(Sample);
  Builder:=TBoatBuilder.Create;
  try
    Builder.Start(Sample);
    Builder.Tube(Gelcoat,Vector3(0,0,0),Vector3(0,1,0),0.19,6);
  finally Builder.Free end;
end;

procedure TBoatBuilder.Wheel;
const Count=8;
var I,J:Integer;A:Single;D,E,T,U:TVector3;
begin
  D:=Vector3(0,0,1);
  Tube(Midnight,-D*0.23,D*0.23,0.052,16);
  Tube(Lagoon,-D*0.18,D*0.18,0.063,16);
  for I:=0 to Count-1 do begin
    A:=I*(Pi*2/Count);
    T:=Vector3(Cos(A),Sin(A),0);
    U:=Vector3(-Sin(A),Cos(A),0);
    E:=Vector3(Cos(A+2*Pi/Count),Sin(A+2*Pi/Count),0);
    for J:=-1 to 1 do if J<>0 then begin
      Tube(Midnight,D*(J*0.154),T*0.164+D*(J*0.154),0.012,7);
      Tube(Midnight,T*0.136+D*(J*0.154),E*0.136+D*(J*0.154),0.011,7);
    end;
    Cushion(Amber,T*0.186,D,U,0.195,0.009,0.050,0.006);
    Tube(Gelcoat,T*0.231-D*0.19,T*0.231+D*0.19,0.008,8);
  end;
end;

procedure TBoatBuilder.Crank(const Right,Left:TVector3;Q:Single);
var I:Integer;T,D,V:TVector3;
begin
  D:=Vector3(0,0,1);
  for I:=-1 to 1 do if I<>0 then begin
    if I>0 then V:=Right else V:=Left;
    V.Z:=0;
    T:=D*(I*0.060);
    Tube(Alloy,T,T+V,0.015,10);
    Tube(Alloy,T+V-D*(I*0.009),V+D*(I*Q),0.009,8);
    Tube(Midnight,D*(I*0.048),D*(I*0.068),0.022,10);
  end;
end;

function Joint(Parent:TTransformNode;const Name:string;const Position:TVector3):TTransformNode;
begin
  Result:=TTransformNode.Create;Result.X3DName:=Name;
  Result.Translation:=Position;Parent.AddChildren(Result);
end;

procedure TPedalCatamaran.Build(Parent:TTransformNode;const SeatFromBB,CrankR,CrankL:TVector3;
  HalfStance:Single);
const SeatRotation=0.53;
      FootName:array[0..1] of string=('FootplateR','FootplateL');
var B:TBoatBuilder;I:Integer;T,D,R:TVector3;
begin
  { Rotate the fitted saddle-to-spindle vector aft around the spindle.
    Preserve leg reach for both the selected rider and crank length. }
  Layout.Drive:=Vector3(0.095,0.410,0);
  Layout.Seat:=Layout.Drive+Vector3(SeatFromBB.X*Cos(SeatRotation)-SeatFromBB.Y*Sin(SeatRotation),
    SeatFromBB.X*Sin(SeatRotation)+SeatFromBB.Y*Cos(SeatRotation),0);
  Layout.Bar:=Layout.Seat+Vector3(0.59,0.112,0);
  { Keep the pedestal behind the swept heel even on a short frame.
    Only the narrow drive cover runs between the shoes. }
  Layout.SeatBase:=Vector3(EnsureRange(Layout.Seat.X-0.085,
    CatamaranPaddleX+0.425,Layout.Drive.X-0.515),0.289,0);
  Layout.BarBase:=Vector3(0.703,0.234,0);
  D:=Vector3(0,0,1);R:=Vector3(0,1,0);
  B:=TBoatBuilder.Create;
  try
    B.Start(Parent);B.Hull(Layout);
    FWheel:=Joint(Parent,'PaddleWheel',Vector3(CatamaranPaddleX,PaddleY,0));
    B.Start(FWheel);B.Wheel;
    FCrank:=Joint(Parent,'PedalCrank',Layout.Drive);
    B.Start(FCrank);B.Crank(CrankR,CrankL,HalfStance);
    FBar:=Joint(Parent,'Tiller',Layout.Bar);
    B.Start(FBar);
    B.Tube(Alloy,-D*0.281,D*0.281,0.014);
    B.Tube(Midnight,-D*0.05,D*0.05,0.033,12);
    for I:=-1 to 1 do if I<>0 then begin
      B.Tube(Rubber,D*(I*(GripSpan-0.071)),D*(I*(GripSpan+0.065)),0.019);
      B.Tube(Amber,D*(I*(GripSpan+0.062)),D*(I*(GripSpan+0.071)),0.021);
    end;
    for I:=0 to 1 do begin
      if I=0 then T:=CrankR else T:=CrankL;
      T.Z:=(1-2*I)*HalfStance;
      FFootplate[I]:=Joint(Parent,FootName[I],Layout.Drive+T);
      B.Start(FFootplate[I]);
      B.Cushion(Rubber,-R*0.012,Vector3(1,0,0),R,0.057,0.011,0.043,0.007);
    end;
  finally
    B.Free;
  end;
end;

procedure TPedalCatamaran.Pedal(Angle,PitchR,PitchL:Single;const Right,Left:TVector3);
begin
  if FHasDrive and TVector3.PerfectlyEquals(FLastDrive,Vector3(Angle,PitchR,PitchL)) and
    TVector3.PerfectlyEquals(FFootplate[0].Translation,Right) and
    TVector3.PerfectlyEquals(FFootplate[1].Translation,Left) then Exit;
  FLastDrive:=Vector3(Angle,PitchR,PitchL);FHasDrive:=True;
  FCrank.FdRotation.Send(Vector4(0,0,1,Angle));
  FWheel.FdRotation.Send(Vector4(0,0,1,Angle));
  FFootplate[0].FdTranslation.Send(Right);FFootplate[1].FdTranslation.Send(Left);
  FFootplate[0].FdRotation.Send(Vector4(0,0,1,PitchR));
  FFootplate[1].FdRotation.Send(Vector4(0,0,1,PitchL));
end;

procedure TPedalCatamaran.Steer(Angle:Single;out Right,Left:TVector3);
var Base,Arm:TVector3;
begin
  if FBar.Rotation.W<>Angle then FBar.FdRotation.Send(Vector4(0,1,0,Angle));
  Base:=Layout.Bar+Vector3(-0.007,0.018,0);
  Arm:=Vector3(Sin(Angle)*GripSpan,0,Cos(Angle)*GripSpan);
  Right:=Base+Arm;Left:=Base-Arm;
end;

end.

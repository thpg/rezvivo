unit Osm3dVehicleDetail;
{$mode objfpc}{$H+}
interface
uses X3DNodes;

{ One detail shape per catalogue template. Placed in the sprung body
  branch at load time, shared by every instance of the same model. }
procedure AttachVehicleDetail(Root:TGroupNode;Model:Integer;Moving:Boolean);

implementation

uses Math, CastleVectors, Osm3dVehicleData;

type
  TMount=record X,Y,Z,Pitch:Single end;
  TFit=record Eye:TVector3;Front,Rear:TMount end;

const
  { Metres in the rig's +Z forward coordinates, before placement or
    suspension. Plate centres follow the actual bumper / recess rather
    than the bounding box (spare tyres, tow hooks, wheel lifts). }
  Fit:array[0..VEHICLE_MODEL_COUNT-1]of TFit=(
    { compact }
    (Eye:(X:0.310;Y:1.087;Z:-0.200);
     Front:(X:0.000;Y:0.380;Z:1.632;Pitch:-0.120);Rear:(X:0.000;Y:0.580;Z:-1.567;Pitch:0.120)),
    { coupe }
    (Eye:(X:0.350;Y:1.069;Z:-0.138);
     Front:(X:0.000;Y:0.380;Z:2.126;Pitch:0.000);Rear:(X:0.000;Y:0.660;Z:-1.983;Pitch:0.000)),
    { hatchback }
    (Eye:(X:0.370;Y:1.119;Z:-0.145);
     Front:(X:0.000;Y:0.340;Z:1.952;Pitch:0.000);Rear:(X:0.000;Y:0.660;Z:-1.912;Pitch:0.120)),
    { minivan }
    (Eye:(X:0.383;Y:1.416;Z:0.410);
     Front:(X:0.000;Y:0.460;Z:2.310;Pitch:0.000);Rear:(X:0.000;Y:0.810;Z:-2.192;Pitch:0.120)),
    { offroad }
    (Eye:(X:0.390;Y:1.310;Z:-0.230);
     Front:(X:0.000;Y:0.440;Z:1.902;Pitch:0.000);Rear:(X:0.000;Y:0.443;Z:-1.792;Pitch:0.000)),
    { pickup }
    (Eye:(X:0.424;Y:1.448;Z:0.254);
     Front:(X:0.000;Y:0.620;Z:2.596;Pitch:0.000);Rear:(X:0.000;Y:0.580;Z:-2.520;Pitch:-0.120)),
    { sedan }
    (Eye:(X:0.389;Y:1.109;Z:-0.035);
     Front:(X:0.000;Y:0.400;Z:2.182;Pitch:-0.120);Rear:(X:0.000;Y:0.720;Z:-2.134;Pitch:0.000)),
    { sport }
    (Eye:(X:0.347;Y:0.778;Z:-0.055);
     Front:(X:0.000;Y:0.314;Z:1.937;Pitch:0.000);Rear:(X:0.000;Y:0.340;Z:-1.954;Pitch:-0.120)),
    { suv }
    (Eye:(X:0.412;Y:1.393;Z:0.045);
     Front:(X:0.000;Y:0.600;Z:2.312;Pitch:0.000);Rear:(X:0.000;Y:0.880;Z:-2.218;Pitch:-0.120)),
    { wagon }
    (Eye:(X:0.392;Y:1.118;Z:-0.058);
     Front:(X:0.000;Y:0.400;Z:2.194;Pitch:-0.120);Rear:(X:0.000;Y:0.800;Z:-2.154;Pitch:0.120)),
    { citybus }
    (Eye:(X:0.711;Y:1.900;Z:3.980);
     Front:(X:0.000;Y:0.580;Z:4.972;Pitch:0.120);Rear:(X:0.000;Y:0.703;Z:-4.857;Pitch:0.000)),
    { postvan }
    (Eye:(X:0.457;Y:1.613;Z:0.646);
     Front:(X:0.000;Y:0.480;Z:2.667;Pitch:0.120);Rear:(X:0.000;Y:0.620;Z:-2.577;Pitch:-0.120)),
    { taxi }
    (Eye:(X:0.420;Y:1.166;Z:0.109);
     Front:(X:0.000;Y:0.400;Z:2.539;Pitch:0.120);Rear:(X:0.000;Y:0.806;Z:-2.406;Pitch:0.025)),
    { garbage_truck }
    (Eye:(X:0.632;Y:1.882;Z:2.966);
     Front:(X:0.000;Y:0.440;Z:3.832;Pitch:0.000);Rear:(X:0.000;Y:0.560;Z:-3.701;Pitch:0.000)),
    { towtruck }
    (Eye:(X:0.618;Y:1.907;Z:2.340);
     Front:(X:0.000;Y:0.800;Z:3.431;Pitch:0.000);Rear:(X:0.000;Y:0.578;Z:-3.067;Pitch:0.000)),
    { road_service_truck }
    (Eye:(X:0.456;Y:1.604;Z:0.099);
     Front:(X:0.000;Y:0.600;Z:2.639;Pitch:0.120);Rear:(X:0.000;Y:0.680;Z:-2.376;Pitch:0.000)),
    { school_bus }
    (Eye:(X:0.610;Y:1.868;Z:1.890);
     Front:(X:0.000;Y:0.600;Z:3.959;Pitch:0.000);Rear:(X:0.000;Y:1.021;Z:-3.914;Pitch:0.000)),
    { ambulance }
    (Eye:(X:0.480;Y:1.617;Z:1.333);
     Front:(X:0.000;Y:0.440;Z:3.443;Pitch:0.120);Rear:(X:0.000;Y:0.485;Z:-3.158;Pitch:0.020)),
    { fire_truck }
    (Eye:(X:0.713;Y:1.973;Z:2.966);
     Front:(X:-0.560;Y:0.589;Z:4.173;Pitch:0.000);Rear:(X:0.000;Y:0.542;Z:-4.176;Pitch:0.000)),
    { police_sedan }
    (Eye:(X:0.418;Y:1.166;Z:0.054);
     Front:(X:0.000;Y:0.400;Z:2.551;Pitch:-0.120);Rear:(X:0.000;Y:0.806;Z:-2.444;Pitch:0.025))
  );

type
  TDetailMesh=object
    Points,Normals,Colors:array of TVector3;
    Indices:array of Integer;
    PlateCorner:array[0..1] of Integer;
    Count,Next:Integer;
    function Vertex(const P,N,C:TVector3):Integer;
    procedure Triangle(A,B,C:Integer);
    procedure Face(const P,U,V,C:TVector3);
    procedure Oval(const Centre,Size,Shade:TVector3;Head:Boolean=False);
    procedure Rod(const A,B:TVector3;RA,RB:Single;const Shade:TVector3);
    procedure Plate(const M:TMount;Dir:Integer);
    procedure Interior(Model:Integer;Moving:Boolean);
    function MakeShape:TShapeNode;
  end;

function TDetailMesh.Vertex(const P,N,C:TVector3):Integer;
begin
  if Count=Length(Points) then begin
    SetLength(Points,Count*2+128);SetLength(Normals,Length(Points));
    SetLength(Colors,Length(Points));
  end;
  Result:=Count;Points[Count]:=P;Normals[Count]:=N;Colors[Count]:=C;Inc(Count);
end;

procedure TDetailMesh.Triangle(A,B,C:Integer);
begin
  if Next+3>Length(Indices) then SetLength(Indices,Next*2+192);
  Indices[Next]:=A;Indices[Next+1]:=B;Indices[Next+2]:=C;Inc(Next,3);
end;

procedure TDetailMesh.Face(const P,U,V,C:TVector3);
var I:Integer;N:TVector3;
begin
  N:=TVector3.CrossProduct(U,V).Normalize;
  I:=Vertex(P-U-V,N,C);Vertex(P+U-V,N,C);Vertex(P+U+V,N,C);Vertex(P-U+V,N,C);
  Triangle(I,I+1,I+2);Triangle(I,I+2,I+3);
end;

procedure TDetailMesh.Oval(const Centre,Size,Shade:TVector3;Head:Boolean);
const Seg=8;
var I,K,L,B,T:Integer;X,Y,Z,R,A:Single;N,P,C:TVector3;
begin
  B:=Vertex(Centre-Vector3(0,Size.Y,0),Vector3(0,-1,0),Shade*0.67);
  for K:=-1 to 1 do begin
    Y:=K*0.66;R:=Sqrt(1-Y*Y);
    for I:=0 to Seg-1 do begin
      A:=I*(2*Pi/Seg);X:=Sin(A)*R;Z:=Cos(A)*R;
      N:=Vector3(X/Size.X,Y/Size.Y,Z/Size.Z).Normalize;
      P:=Vector3(X*Size.X,Y*Size.Y,Z*Size.Z);
      C:=Shade*(0.84+0.16*Y);
      if Head then begin
        if K<0 then begin P.X:=P.X*0.82;P.Z:=P.Z+0.023 end;
        if (K>0)or(Z< -0.02)then begin
          C:=Vector3(0.034,0.023,0.018);
          if K>0 then begin P.X:=P.X*1.14;P.Z:=P.Z*1.15 end;
        end
        else if (I=0)and(K=0)then P.Z:=P.Z+0.018;
      end;
      Vertex(Centre+P,N,C);
    end;
  end;
  if Head then C:=Vector3(0.024,0.016,0.013) else C:=Shade;
  T:=Vertex(Centre+Vector3(0,Size.Y,0),Vector3(0,1,0),C);
  for I:=0 to Seg-1 do begin
    L:=(I+1) mod Seg;
    Triangle(B,B+1+L,B+1+I);
    Triangle(T,T-Seg+I,T-Seg+L);
    for K:=0 to 1 do begin
      Triangle(B+1+I+K*Seg,B+1+L+K*Seg,B+1+L+(K+1)*Seg);
      Triangle(B+1+I+K*Seg,B+1+L+(K+1)*Seg,B+1+I+(K+1)*Seg);
    end;
  end;
end;

procedure TDetailMesh.Rod(const A,B:TVector3;RA,RB:Single;const Shade:TVector3);
const Seg=6;
var D,U,V,N:TVector3;I,J,F:Integer;Angle:Single;
begin
  D:=(B-A).Normalize;
  if Abs(D.X)<0.92 then U:=Vector3(1,0,0) else U:=Vector3(0,1,0);
  V:=TVector3.CrossProduct(U,D).Normalize;
  U:=TVector3.CrossProduct(D,V);
  F:=Count;
  for I:=0 to Seg-1 do begin
    Angle:=I*(2*Pi/Seg);N:=U*Sin(Angle)+V*Cos(Angle);
    Vertex(A+N*RA,N,Shade);Vertex(B+N*RB,N,Shade);
    J:=(I+1) mod Seg;
    Triangle(F+2*I,F+2*J,F+2*J+1);Triangle(F+2*I,F+2*J+1,F+2*I+1);
  end;
end;

procedure TDetailMesh.Plate(const M:TMount;Dir:Integer);
const
  Frame:TVector3=(X:0.028;Y:0.034;Z:0.043);
  Paper:TVector3=(X:0.74;Y:0.739;Z:0.674);
var F,U,V,N,T,X,Y:TVector3;
begin
  U:=Vector3(Dir,0,0);V:=Vector3(0,1,M.Pitch).Normalize;
  F:=Vector3(M.X,M.Y,M.Z);
  N:=TVector3.CrossProduct(U,V);
  X:=U*0.268;Y:=V*0.066;
  { Open back embeds the mounting bracket in curved panels. }
  T:=N*0.025;
  Face(F,X,Y,Frame);
  Face(F+X-T,-T,Y,Frame);Face(F-X-T,T,Y,Frame);
  Face(F+Y-T,X,-T,Frame);Face(F-Y-T,X,T,Frame);
  PlateCorner[Ord(Dir>0)]:=Count;
  Face(F+N*0.003,U*0.255,V*0.054,Paper);
end;

procedure TDetailMesh.Interior(Model:Integer;Moving:Boolean);
const
  Seat:TVector3=(X:0.034;Y:0.04;Z:0.046);
  Rubber:TVector3=(X:0.015;Y:0.017;Z:0.019);
var Head,Arm,Hand,Wheel,Shirt,Skin,SeatTop,Shoulder,A,B:TVector3;
  Side,K:Integer;Angle:Single;
  procedure FaceFeatures;
  var I:Integer;Eye,P,Q:TVector3;
  begin
    { Keep the face in shadow beneath the roof. Most shots show it only
      as a small silhouette, so model the brow, nose and jaw planes. }
    for I:=-1 to 1 do if I<>0 then begin
      Eye:=Head+Vector3(I*0.033,0.008,0.105);
      Face(Eye,Vector3(0.019,0,-I*0.012),Vector3(0,0.007,0),Skin*0.31);
      Face(Eye+Vector3(0,0.011,0.001),Vector3(0.022,0.001,-I*0.013),Vector3(0,0.0045,0),Rubber);
      Face(Head+Vector3(I*0.085,-0.01,-0.003),Vector3(0,0,-I*0.018),
        Vector3(0,0.025,0),Skin*0.6);
    end;
    P:=Head+Vector3(0,0.013,0.114);
    Q:=Head+Vector3(0,-0.029,0.127);
    Rod(P,Q,0.008,0.015,Skin*0.85);
    Face(Head+Vector3(0,-0.052,0.112),Vector3(0.023,0,0),Vector3(0,0.0048,0),Skin*0.28);
    { Shoulder belt on the chest, below the near forearm. }
    Face(Head+Vector3(0.024,-0.325,0.105),Vector3(0.018,-0.015,0),
      Vector3(0.127,0.15,-0.06),Rubber);
  end;
  procedure Headrest(const P:TVector3);
  var X,Y,Z:TVector3;
  begin
    X:=Vector3(0.122,0,0);Y:=Vector3(0,0.071,0);Z:=Vector3(0,0,0.043);
    Face(P+Z,X,Y,Seat);Face(P-Z,-X,Y,Seat);
    Face(P+X,-Z,Y,Seat);Face(P-X,Z,Y,Seat);
    Face(P+Y,X,-Z,Seat);Face(P-Y,X,Z,Seat);
    Rod(P-Vector3(0,0.06,0),P-Vector3(0,0.17,0),0.042,0.045,Seat);
  end;
begin
  Head:=Fit[Model].Eye;
  for Side:=-1 to 1 do if (Side<>0) and ((Side>0)or not(Model in [10,16])) then begin
    SeatTop:=Vector3(Head.X*Side,Head.Y-0.044,Head.Z-0.166);
    Headrest(SeatTop);
    Oval(SeatTop+Vector3(0,-0.34,0.016),Vector3(0.235,0.235,0.11),Seat*0.7);
  end;
  if not Moving then Exit;
  { Muted, window-scale figures. No rigs, poses or per-car updates. }
  case Model mod 4 of
    0:Shirt:=Vector3(0.075,0.12,0.165);
    1:Shirt:=Vector3(0.104,0.12,0.103);
    2:Shirt:=Vector3(0.049,0.064,0.089);
    else Shirt:=Vector3(0.065,0.068,0.081);
  end;
  Skin:=Vector3(0.335,0.183,0.101)*(0.65+0.12*(Model mod 4));
  Oval(Head-Vector3(0,0.364,0.02),Vector3(0.221,0.235,0.135),Shirt);
  Rod(Head-Vector3(0,0.22,0.023),Head,0.066,0.061,Skin*0.68);
  Oval(Head,Vector3(0.085,0.116,0.103),Skin,True);
  FaceFeatures;
  Wheel:=Head+Vector3(0,-0.279,0.397);
  for Side:=-1 to 1 do if Side<>0 then begin
    Shoulder:=Head+Vector3(Side*0.127,-0.218,-0.014);
    Arm:=Head+Vector3(Side*0.197,-0.328,0.159);
    Hand:=Wheel+Vector3(Side*0.145,0.045,-0.019);
    Rod(Shoulder,Arm,0.069,0.052,Shirt);
    Rod(Arm,Hand,0.048,0.034,Shirt);
    Oval(Hand,Vector3(0.038,0.046,0.035),Skin);
  end;
  A:=Wheel+Vector3(0,0.15,-0.055);
  for K:=1 to 9 do begin
    Angle:=K*(2*Pi/9);
    B:=Wheel+Vector3(0.154*Sin(Angle),0.15*Cos(Angle),-0.055*Cos(Angle));
    Rod(A,B,0.016,0.016,Rubber);A:=B;
  end;
  Rod(Wheel-Vector3(0.15,0,0),Wheel+Vector3(0.15,0,0),0.026,0.026,Rubber);
end;

function TDetailMesh.MakeShape:TShapeNode;
var Geo:TIndexedTriangleSetNode;Color:TColorNode;Coord:TCoordinateNode;Norm:TNormalNode;
  App:TAppearanceNode;Mat:TPhysicalMaterialNode;
  Attr:TFloatVertexAttributeNode;
  Data:array of Single;
  K,J,I:Integer;
begin
  SetLength(Points,Count);SetLength(Normals,Count);SetLength(Colors,Count);
  SetLength(Indices,Next);
  Result:=TShapeNode.Create;
  try
    Result.X3DName:='RV_CabinDetail';
    Geo:=TIndexedTriangleSetNode.Create;Result.Geometry:=Geo;
    Geo.NormalPerVertex:=True;Geo.ColorPerVertex:=True;Geo.Solid:=True;
    Coord:=TCoordinateNode.Create;Geo.Coord:=Coord;Coord.SetPoint(Points);
    Norm:=TNormalNode.Create;Geo.Normal:=Norm;Norm.SetVector(Normals);
    Color:=TColorNode.Create;Geo.Color:=Color;Color.SetColor(Colors);
    Geo.SetIndex(Indices);
    { Plate-local millimetres. Positive third component on the front,
      negative on the rear, zero throughout the window and cabin area. }
    SetLength(Data,Count*3);
    for K:=0 to 1 do for J:=0 to 3 do begin
      I:=(PlateCorner[K]+J)*3;
      if J in [1,2] then Data[I]:=255 else Data[I]:=-255;
      if J<2 then Data[I+1]:=-54 else Data[I+1]:=54;
      Data[I+2]:=2*K-1;
    end;
    Attr:=TFloatVertexAttributeNode.Create;Attr.NameField:='plateCoord';
    Attr.NumComponents:=3;Attr.SetValue(Data);Geo.FdAttrib.Add(Attr);
    App:=TAppearanceNode.Create;Result.Appearance:=App;
    App.X3DName:='RV_CabinTrim';
    Mat:=TPhysicalMaterialNode.Create;App.Material:=Mat;
    Mat.BaseColor:=Vector3(1,1,1);Mat.Metallic:=0;Mat.Roughness:=0.84;
  except Result.Free;raise end;
end;

procedure AttachVehicleDetail(Root:TGroupNode;Model:Integer;Moving:Boolean);
var Body:TAbstractGroupingNode;Detail:TDetailMesh;
begin
  if (Root=nil)or(Model<0)or(Model>High(Fit))then Exit;
  Body:=Root.FindNode(TAbstractGroupingNode,'RV_BodyGeometry',[fnNilOnMissing]) as TAbstractGroupingNode;
  if (Body=nil)or(Root.FindNode(TShapeNode,'RV_CabinDetail',[fnNilOnMissing])<>nil)then Exit;
  Detail:=Default(TDetailMesh);
  Detail.Interior(Model,Moving);
  Detail.Plate(Fit[Model].Front,1);
  Detail.Plate(Fit[Model].Rear,-1);
  { The moving rig selects the shared detail alongside its sprung body.
    Parked vehicles already have a catalogue-wide near/far switch. }
  if Moving then Root.AddChildren(Detail.MakeShape) else Body.AddChildren(Detail.MakeShape);
end;
end.

unit AvatarWardrobeGeometry;
{$mode objfpc}{$H+}
interface
uses SysUtils, Classes, Math, fpjson, AvatarGlbIO;
type TGarmentFrame=record
  Scale:Single;
  Shoulder,Elbow,Wrist:array[0..1]of TVec3;
  Hip,Knee,Ankle:array[0..1]of TVec3;
  ThighJoint,CalfJoint,FootJoint:array[0..1]of Integer;
  PelvisJoint,WaistJoint:Integer;
end;
function LegPanelAxis(const Frame:TGarmentFrame;Side:Integer;Y:Single;LongLeg:Boolean):TVec3;
procedure InitGarmentFrame(Doc:TGlbDoc;out Frame:TGarmentFrame);
procedure TailorOuterPoint(const Frame:TGarmentFrame;const Preset:string;var P:TVec3;const N:TVec3);
procedure BuildWardrobeAccessory(Doc: TGlbDoc; const Preset,Color: string;
  out Mesh: TJSONObject; out Materials: TJSONArray);
procedure AddOuterwearDetails(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject;Materials:TJSONArray);
function WardrobeBindScale(Doc:TGlbDoc):Single;
function GarmentClearanceDirection(const P,N:TVec3;Scale:Single):TVec3;
procedure BuildLegPanels(Doc:TGlbDoc;Mesh:TJSONObject;Material:Integer;Shorts,Liner:Boolean;const Footwear:string='');
procedure AddJeansDetails(Doc:TGlbDoc;Mesh:TJSONObject;Materials:TJSONArray;Denim:Boolean=True);
procedure AddOuterwearPanels(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject;Material:Integer);
procedure TailorOuterWeights(Doc:TGlbDoc;Mesh:TJSONObject);
procedure TrimOuterwearJoin(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject);
function OuterwearHemLength(const Preset:string):Single;
function SummerGarmentMask(const Preset:string;const P:TVec3;Scale:Single):Single;
function GarmentCutMask(const Preset:string;const P:TVec3;const Frame:TGarmentFrame):Single;
procedure CutSummerGarment(Doc:TGlbDoc;Mesh:TJSONObject;const Preset:string);
{$I ../Bikeparametric/CharacterTopHems.inc}
const
  ShortsHem=0.726;
  LinerHem=0.742;
  SkirtHipSectionCount=9;
procedure FitSkirtHipSections(const Points:array of TVec3;Scale:Single;var Sections:array of TVec3);
procedure MeasureSkirtHipSections(Doc:TGlbDoc;Item:TJSONObject;var Sections:array of TVec3);
procedure BuildShortSkirt(Doc:TGlbDoc;Mesh:TJSONObject;Material:Integer);
procedure ShapeBareHandPalms(Doc:TGlbDoc;Mesh:TJSONObject);
procedure FitBareSkinJoins(Doc:TGlbDoc;FitWrists:Boolean=True);
function BareDigitPrimitives(Doc:TGlbDoc;Prims:TJSONArray):TJSONArray;
procedure FitCharacterWaist(var X,Z:Single;Y:Single);

implementation
uses GltfCore, AvatarWardrobe, AvatarGarmentPattern;

{$I ../Bikeparametric/CharacterWaist.inc}

type
  TFloats=TWardrobeFloats;
  TSurfacePrimitive=record
    P,J,W,Indices:TFloats;
  end;
  TMeshBuilder=class
    Doc:TGlbDoc;
    Mesh:TJSONObject;
    Points,Normals,UV,Joints,Weights:TFloats;
    Indices:array of Word;
    Joint,SecondJoint:Integer;
    Mix:Single;
    Surface:array of TSurfacePrimitive;
    function Vertex(X,Y,Z,U,V:Single):Integer;
    procedure CaptureSurface;
    function SurfaceVertex(X,Y,Lift,U,V:Single;Back:Boolean=False):Integer;
    procedure Triangle(A,B,C:Integer);
    procedure Quad(A,B,C,D:Integer);
    procedure Lathe(CX,CZ:Single; const Ys,RX,RZ:array of Single; Segments:Integer=64);
    procedure Box(X,Y,Z,DX,DY,DZ:Single);
    procedure Cord(const A,Z:TVec3;Radius:Single;Sides:Integer=6);
    procedure Finish(Material:Integer);
  end;
function EnsureArray(O:TJSONObject;const Key:string):TJSONArray;
begin
  Result:=ArrOf(O,Key);
  if Result=nil then begin Result:=TJSONArray.Create;O.Add(Key,Result) end;
end;
function Acc(Doc:TGlbDoc;const Data:TFloats;C:Integer;const Kind:string;Ints:Boolean=False):Integer;
var Bytes:TBytes;I,K,Offset,View:Integer;W:Word;A:TJSONObject;Lo,Hi:TJSONArray;MinV,MaxV:Single;
begin
  if Ints then begin
    SetLength(Bytes,Length(Data)*2);
    for I:=0 to High(Data) do begin W:=Round(Data[I]);Move(W,Bytes[I*2],2) end;
  end else begin SetLength(Bytes,Length(Data)*4);Move(Data[0],Bytes[0],Length(Bytes)) end;
  Offset:=Doc.AppendBytes(Bytes[0],Length(Bytes));View:=EnsureArray(Doc.Root,'bufferViews').Count;
  EnsureArray(Doc.Root,'bufferViews').Add(TJSONObject.Create(['buffer',0,'byteOffset',Offset,'byteLength',Length(Bytes)]));
  A:=TJSONObject.Create(['bufferView',View,'count',Length(Data) div C,'type',Kind]);
  if Ints then A.Add('componentType',5123) else A.Add('componentType',5126);
  if Kind='VEC3' then begin
    Lo:=TJSONArray.Create;Hi:=TJSONArray.Create;
    for K:=0 to 2 do begin
      MinV:=Data[K];MaxV:=MinV;
      for I:=0 to Length(Data) div 3-1 do begin MinV:=Min(MinV,Data[I*3+K]);MaxV:=Max(MaxV,Data[I*3+K]) end;
      Lo.Add(MinV);Hi.Add(MaxV);
    end;
    A.Add('min',Lo);A.Add('max',Hi);
  end;
  Result:=EnsureArray(Doc.Root,'accessors').Count;EnsureArray(Doc.Root,'accessors').Add(A);
end;
function Material(Doc:TGlbDoc;const Hex:string;Roughness:Single):Integer;
var M:TJSONObject;V:LongInt;C:array[0..2] of Single;I:Integer;
begin
  V:=StrToInt('$'+Copy(Hex,2,6));
  for I:=0 to 2 do begin
    C[I]:=((V shr ((2-I)*8)) and 255)/255;
    if C[I]<=0.04045 then C[I]:=C[I]/12.92 else C[I]:=Power((C[I]+0.055)/1.055,2.4);
  end;
  M:=TJSONObject.Create(['name','AvatarAccessory','doubleSided',True]);
  M.Add('pbrMetallicRoughness',TJSONObject.Create(['baseColorFactor',TJSONArray.Create([C[0],C[1],C[2],1]),
    'metallicFactor',0,'roughnessFactor',Roughness]));
  Result:=EnsureArray(Doc.Root,'materials').Count;EnsureArray(Doc.Root,'materials').Add(M);
end;
function Palette(Doc:TGlbDoc;const Name:string):Integer;
var A:TJSONArray;I:Integer;
begin
  A:=ArrOf(ObjAt(ArrOf(Doc.Root,'skins'),Doc.MainSkinIndex),'joints');
  for I:=0 to CountOf(A)-1 do if SameText(Doc.NodeName(A.Integers[I]),Name) then Exit(I);
  raise EReadError.Create('Accessory requires joint '+Name);
end;
function BindPoint(Doc:TGlbDoc;Joint:Integer):TVec3;
var A,V:TJSONObject;Offset,I:Integer;F:Single;IBM,World:TMat4;
begin
  A:=ObjAt(ArrOf(Doc.Root,'accessors'),IntOf(ObjAt(ArrOf(Doc.Root,'skins'),Doc.MainSkinIndex),'inverseBindMatrices',-1));
  V:=ObjAt(ArrOf(Doc.Root,'bufferViews'),IntOf(A,'bufferView',-1));
  if (A=nil) or (V=nil) or (IntOf(A,'componentType',0)<>5126) then raise EReadError.Create('Accessory needs inverse bind matrices');
  Offset:=IntOf(V,'byteOffset',0)+IntOf(A,'byteOffset',0)+Joint*IntOf(V,'byteStride',64);
  if (Offset<0) or (Offset+64>Length(Doc.Bin)) then raise EReadError.Create('Invalid inverse bind matrix');
  for I:=0 to 15 do begin Move(Doc.Bin[Offset+I*4],F,4);IBM[I]:=F end;
  if not M4InvertAffine(IBM,World) then raise EReadError.Create('Singular inverse bind matrix');
  Result:=V3(World[12],World[13],World[14]);
end;
function TMeshBuilder.Vertex(X,Y,Z,U,V:Single):Integer;
begin
  Result:=Length(Points) div 3;
  SetLength(Points,(Result+1)*3);SetLength(Normals,Length(Points));
  SetLength(UV,(Result+1)*2);SetLength(Joints,(Result+1)*4);SetLength(Weights,Length(Joints));
  Points[Result*3]:=X;Points[Result*3+1]:=Y;Points[Result*3+2]:=Z;
  UV[Result*2]:=U;UV[Result*2+1]:=V;
  Joints[Result*4]:=Joint;Joints[Result*4+1]:=SecondJoint;
  Weights[Result*4]:=1-Mix;Weights[Result*4+1]:=Mix;
end;

procedure TMeshBuilder.CaptureSurface;
var A:TJSONArray;P,Attrs:TJSONObject;I,C:Integer;
begin
  A:=ArrOf(Mesh,'primitives');SetLength(Surface,CountOf(A));
  for I:=0 to High(Surface)do begin
    P:=ObjAt(A,I);Attrs:=ObjOf(P,'attributes');
    Surface[I].P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);
    Surface[I].J:=WardrobeReadAcc(Doc,IntOf(Attrs,'JOINTS_0',-1),C);
    Surface[I].W:=WardrobeReadAcc(Doc,IntOf(Attrs,'WEIGHTS_0',-1),C);
    Surface[I].Indices:=WardrobeReadAcc(Doc,IntOf(P,'indices',-1),C);
  end;
end;

function TMeshBuilder.SurfaceVertex(X,Y,Lift,U,V:Single;Back:Boolean):Integer;
var I,K,L,Q,BestPrim,BestTri,PaletteCount,J:Integer;
  A,B,C:TVec3;Det,T0,T1,T2,Z,BestZ,Sum,BestWeight,Dist,BestDist:Single;
  Bary:array[0..2]of Single;WeightsByJoint:array of Single;Idx:array[0..2]of Integer;
begin
  { Project sewing details onto the actual tailored surface. Interpolating
    its skin weights is essential: rigid waist/chest boxes would float off
    the garment when the wearer bends. }
  BestZ:=-1e10;if Back then BestZ:=1e10;
  BestPrim:=-1;BestTri:=-1;BestDist:=1e10;
  for I:=0 to High(Surface)do begin
    K:=0;while K+2<Length(Surface[I].Indices)do begin
      for L:=0 to 2 do Idx[L]:=Round(Surface[I].Indices[K+L])*3;
      A:=V3(Surface[I].P[Idx[0]],Surface[I].P[Idx[0]+1],Surface[I].P[Idx[0]+2]);
      B:=V3(Surface[I].P[Idx[1]],Surface[I].P[Idx[1]+1],Surface[I].P[Idx[1]+2]);
      C:=V3(Surface[I].P[Idx[2]],Surface[I].P[Idx[2]+1],Surface[I].P[Idx[2]+2]);
      Det:=(B.Y-C.Y)*(A.X-C.X)+(C.X-B.X)*(A.Y-C.Y);
      if Abs(Det)>1e-10 then begin
        T0:=((B.Y-C.Y)*(X-C.X)+(C.X-B.X)*(Y-C.Y))/Det;
        T1:=((C.Y-A.Y)*(X-C.X)+(A.X-C.X)*(Y-C.Y))/Det;T2:=1-T0-T1;
        if(Min(T0,Min(T1,T2))>=-0.25)then begin
          T0:=Max(0,T0);T1:=Max(0,T1);T2:=Max(0,T2);Sum:=T0+T1+T2;
          T0:=T0/Sum;T1:=T1/Sum;T2:=T2/Sum;
          Dist:=Sqr(A.X*T0+B.X*T1+C.X*T2-X)+Sqr(A.Y*T0+B.Y*T1+C.Y*T2-Y);
          Z:=A.Z*T0+B.Z*T1+C.Z*T2;
          if(Dist<0.000225)and((Dist<BestDist-1e-8)or((Abs(Dist-BestDist)<1e-8)and
            (((not Back)and(Z>BestZ))or(Back and(Z<BestZ)))))then begin
            BestDist:=Dist;BestZ:=Z;BestPrim:=I;BestTri:=K;Bary[0]:=T0;Bary[1]:=T1;Bary[2]:=T2;
          end;
        end;
      end;
      Inc(K,3);
    end;
  end;
  if BestPrim<0 then raise EReadError.CreateFmt('No garment surface at %0.4f %0.4f',[X,Y]);
  if Back then Lift:=-Lift;
  Result:=Vertex(X,Y,BestZ+Lift,U,V);
  PaletteCount:=CountOf(ArrOf(ObjAt(ArrOf(Doc.Root,'skins'),Doc.MainSkinIndex),'joints'));
  SetLength(WeightsByJoint,PaletteCount);
  for L:=0 to 2 do begin
    Q:=Round(Surface[BestPrim].Indices[BestTri+L])*4;
    for K:=0 to 3 do begin
      J:=Round(Surface[BestPrim].J[Q+K]);
      WeightsByJoint[J]:=WeightsByJoint[J]+Max(0,Bary[L])*Surface[BestPrim].W[Q+K];
    end;
  end;
  Sum:=0;
  for K:=0 to 3 do begin
    J:=0;BestWeight:=0;
    for I:=0 to High(WeightsByJoint)do if WeightsByJoint[I]>BestWeight then begin J:=I;BestWeight:=WeightsByJoint[I]end;
    Joints[Result*4+K]:=J;Weights[Result*4+K]:=BestWeight;WeightsByJoint[J]:=0;Sum:=Sum+BestWeight;
  end;
  for K:=0 to 3 do Weights[Result*4+K]:=Weights[Result*4+K]/Max(1e-8,Sum);
end;

function WardrobeBindScale(Doc:TGlbDoc):Single;
begin Result:=BindPoint(Doc,Palette(Doc,'Head')).Y/1.58 end;

function Smooth(A,B,X:Single):Single;
begin Result:=EnsureRange((X-A)/(B-A),0.0,1.0);Result:=Result*Result*(3-2*Result) end;

procedure ShapeBareHandPalms(Doc:TGlbDoc;Mesh:TJSONObject);
var Origin,ForwardAxis,WidthAxis,PalmAxis:array[0..1]of TVec3;
  I,J,K,C,Side,Digit:Integer;Prims:TJSONArray;Attr:TJSONObject;P,Js,Ws,Ns:TFloats;
  Twist,Hand:array[0..1] of Integer;
  D,Q,A,B,Radial:TVec3;S,T,W,H,Blend,R,NewT,RadiusW,RadiusH,HandWeight:Single;Prefix:string;
  function Dot(const A,B:TVec3):Single;
  begin Result:=A.X*B.X+A.Y*B.Y+A.Z*B.Z end;
  function UnitVector(const A:TVec3):TVec3;
  begin Result:=V3Scale(A,1/Max(1e-10,Sqrt(Dot(A,A))))end;
begin
  { The base cyclist supplies fingers and a wrist, but the palm itself is
    the glove surface. Reuse its finger openings and authored joint weights
    to make a skin palm, replacing its padded cuff with a smooth wrist.
    This runs once when the wardrobe asset is generated, never per frame. }
  S:=WardrobeBindScale(Doc);
  for Side:=0 to 1 do begin
    if Side=0 then Prefix:='R_'else Prefix:='L_';
    Hand[Side]:=Palette(Doc,Prefix+'Hand');Twist[Side]:=Palette(Doc,Prefix+'ForearmTwist02');
    Origin[Side]:=BindPoint(Doc,Hand[Side]);
    A:=BindPoint(Doc,Palette(Doc,Prefix+'Index1'));
    B:=BindPoint(Doc,Palette(Doc,Prefix+'Little1'));
    ForwardAxis[Side]:=UnitVector(V3Sub(V3Scale(V3Add(A,B),0.5),Origin[Side]));
    D:=V3Sub(A,B);
    WidthAxis[Side]:=UnitVector(V3Sub(D,V3Scale(ForwardAxis[Side],Dot(D,ForwardAxis[Side]))));
    A:=ForwardAxis[Side];B:=WidthAxis[Side];
    PalmAxis[Side]:=UnitVector(V3(A.Y*B.Z-A.Z*B.Y,A.Z*B.X-A.X*B.Z,A.X*B.Y-A.Y*B.X));
    if PalmAxis[Side].Z<0 then PalmAxis[Side]:=V3Scale(PalmAxis[Side],-1);
  end;
  Prims:=ArrOf(Mesh,'primitives');
  for I:=0 to CountOf(Prims)-1 do begin
    Attr:=ObjOf(ObjAt(Prims,I),'attributes');
    P:=WardrobeReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
    Js:=WardrobeReadAcc(Doc,IntOf(Attr,'JOINTS_0',-1),C);
    Ws:=WardrobeReadAcc(Doc,IntOf(Attr,'WEIGHTS_0',-1),C);
    for J:=0 to Length(P)div 3-1 do begin
      K:=J*3;Q:=V3(P[K],P[K+1],P[K+2]);Side:=Ord(Q.X>0);
      D:=V3Sub(Q,Origin[Side]);T:=Dot(D,ForwardAxis[Side]);
      W:=Dot(D,WidthAxis[Side]);H:=Dot(D,PalmAxis[Side]);
      NewT:=T;if T<0 then NewT:=T*0.62;
      { The proximal edge stays inside the forearm. A constant-radius cuff
        straddled its surface and opened a bright ring under wrist flexion. }
      RadiusW:=S*(0.018+0.009*Smooth(-0.012*S,0.022*S,NewT));
      RadiusH:=S*(0.013+0.007*Smooth(-0.012*S,0.022*S,NewT));
      Blend:=1-Smooth(0,0.030*S,T);
      { Match the existing wrist inside its skin ring, then blend into the
        metacarpals. Keep distal finger/thumb boundaries in place. }
      R:=Sqrt(Sqr((W-0.001*S)/RadiusW)+Sqr((H+0.001*S)/RadiusH));
      if R>1e-6 then begin
        W:=W+(0.001*S+(W-0.001*S)/R-W)*Blend;
        H:=H+(-0.001*S+(H+0.001*S)/R-H)*Blend;
      end;
      Blend:=Smooth(0.008*S,0.028*S,T)*(1-Smooth(0.055*S,0.088*S,T));
      { Preserve finger openings, flatten the glove dome and articulate the
        thenar and hypothenar pads around the shallow central hollow. }
      R:=W/S;
      H:=H*(1-0.23*Blend);
      H:=H+S*Blend*(0.0034*Exp(-Sqr((R-0.020)/0.011))
        +0.0023*Exp(-Sqr((R+0.023)/0.010))-0.0027*Exp(-Sqr(R/0.016)));
      W:=W*(1-0.054*Blend)+S*0.0018*Blend;
      Q:=V3Add(Origin[Side],V3Add(V3Scale(ForwardAxis[Side],NewT),
        V3Add(V3Scale(WidthAxis[Side],W),V3Scale(PalmAxis[Side],H))));
      P[K]:=Q.X;P[K+1]:=Q.Y;P[K+2]:=Q.Z;
      if (NewT<=0.012*S) and (Twist[Side]>=0) then begin
        HandWeight:=Smooth(-0.016*S,0.014*S,NewT);
        Js[J*4]:=Twist[Side];Js[J*4+1]:=Hand[Side];Ws[J*4]:=1-HandWeight;Ws[J*4+1]:=HandWeight;
        for Digit:=2 to 3 do begin Js[J*4+Digit]:=0;Ws[J*4+Digit]:=0 end;
      end;
    end;
    Attr.Delete('JOINTS_0');Attr.Add('JOINTS_0',Acc(Doc,Js,4,'VEC4',True));
    Attr.Delete('WEIGHTS_0');Attr.Add('WEIGHTS_0',Acc(Doc,Ws,4,'VEC4'));
    Attr.Delete('POSITION');Attr.Add('POSITION',Acc(Doc,P,3,'VEC3'));
    Attr.Delete('TANGENT');
  end;
  RebuildGarmentNormals(Doc,Mesh);
  { Blend the two donor primitives into the same rounded wrist. Their glove
    edge has a hard normal even after the vertices join in bind position. }
  for I:=0 to CountOf(Prims)-1 do begin
    Attr:=ObjOf(ObjAt(Prims,I),'attributes');
    P:=WardrobeReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);Ns:=WardrobeReadAcc(Doc,IntOf(Attr,'NORMAL',-1),C);
    for J:=0 to Length(P) div 3-1 do begin
      K:=J*3;Q:=V3(P[K],P[K+1],P[K+2]);Side:=Ord(Q.X>0);D:=V3Sub(Q,Origin[Side]);
      T:=Dot(D,ForwardAxis[Side]);Blend:=1-Smooth(0.009*S,0.030*S,T);
      if Blend<=0 then Continue;
      W:=(Dot(D,WidthAxis[Side])-0.001*S)/Sqr(0.027*S);
      H:=(Dot(D,PalmAxis[Side])+0.001*S)/Sqr(0.020*S);
      Radial:=UnitVector(V3Add(V3Scale(WidthAxis[Side],W),V3Scale(PalmAxis[Side],H)));
      A:=UnitVector(V3Add(V3Scale(V3(Ns[K],Ns[K+1],Ns[K+2]),1-Blend),V3Scale(Radial,Blend)));
      Ns[K]:=A.X;Ns[K+1]:=A.Y;Ns[K+2]:=A.Z;
    end;
    Attr.Delete('NORMAL');Attr.Add('NORMAL',Acc(Doc,Ns,3,'VEC3'));
  end;
end;

procedure InitGarmentFrame(Doc:TGlbDoc;out Frame:TGarmentFrame);
var I:Integer;Side:string;
begin
  Frame.Scale:=WardrobeBindScale(Doc);
  Frame.PelvisJoint:=Palette(Doc,'Pelvis');Frame.WaistJoint:=Palette(Doc,'Waist');
  for I:=0 to 1 do begin
    if I=0 then Side:='R_'else Side:='L_';
    Frame.Shoulder[I]:=BindPoint(Doc,Palette(Doc,Side+'Upperarm'));
    Frame.Elbow[I]:=BindPoint(Doc,Palette(Doc,Side+'Forearm'));
    Frame.Wrist[I]:=BindPoint(Doc,Palette(Doc,Side+'Hand'));
    Frame.ThighJoint[I]:=Palette(Doc,Side+'Thigh');Frame.CalfJoint[I]:=Palette(Doc,Side+'Calf');
    Frame.Hip[I]:=BindPoint(Doc,Frame.ThighJoint[I]);
    Frame.Knee[I]:=BindPoint(Doc,Frame.CalfJoint[I]);
    Frame.FootJoint[I]:=Palette(Doc,Side+'Foot');
    Frame.Ankle[I]:=BindPoint(Doc,Frame.FootJoint[I]);
  end;
end;

function BareDigitPrimitives(Doc:TGlbDoc;Prims:TJSONArray):TJSONArray;
var Frame:TGarmentFrame;I,J,K,H,C,Side,Used,VI:Integer;Pr,Attr:TJSONObject;
  P,Joints,Weights,Indices,Kept:TFloats;Collar:array of Boolean;Hand:array[0..1] of Integer;
  Axis:array[0..1] of TVec3;D,Inside:TVec3;Along:Single;
begin
  InitGarmentFrame(Doc,Frame);Hand[0]:=Palette(Doc,'R_Hand');Hand[1]:=Palette(Doc,'L_Hand');
  for Side:=0 to 1 do begin
    D:=V3Sub(Frame.Wrist[Side],Frame.Elbow[Side]);
    Axis[Side]:=V3Scale(D,1/Max(0.001,Sqrt(Sqr(D.X)+Sqr(D.Y)+Sqr(D.Z))));
  end;
  Result:=TJSONArray(Prims.Clone);
  for I:=0 to CountOf(Result)-1 do begin
    Pr:=ObjAt(Result,I);Attr:=ObjOf(Pr,'attributes');P:=WardrobeReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
    Indices:=WardrobeReadAcc(Doc,IntOf(Pr,'indices',-1),C);SetLength(Collar,Length(P) div 3);
    for J:=0 to High(Collar) do begin
      K:=J*3;Side:=Ord(P[K]>0);D:=V3Sub(V3(P[K],P[K+1],P[K+2]),Frame.Wrist[Side]);
      Along:=D.X*Axis[Side].X+D.Y*Axis[Side].Y+D.Z*Axis[Side].Z;
      { The digit donor has a disconnected wrist lining below the glove.
        The thumb and finger openings lie distal to this empty interval. }
      Collar[J]:=(Along<0.016*Frame.Scale) and (Sqr(D.X)+Sqr(D.Y)+Sqr(D.Z)<Sqr(0.05*Frame.Scale));
    end;
    SetLength(Kept,Length(Indices));Used:=0;
    for J:=0 to Length(Indices) div 3-1 do begin
      K:=J*3;
      if Collar[Round(Indices[K])] and Collar[Round(Indices[K+1])] and Collar[Round(Indices[K+2])] then Continue;
      for H:=0 to 2 do begin Kept[Used]:=Indices[K+H];Inc(Used) end;
    end;
    if (Used=Length(Indices)) or (Used=0) then Continue;
    SetLength(Kept,Used);Pr.Delete('indices');Pr.Add('indices',Acc(Doc,Kept,1,'SCALAR',True));
    Joints:=WardrobeReadAcc(Doc,IntOf(Attr,'JOINTS_0',-1),C);Weights:=WardrobeReadAcc(Doc,IntOf(Attr,'WEIGHTS_0',-1),C);
    { Historical LODs reference source vertex IDs. Preserve the array and
      collapse the retired island inside the palm for those index maps. }
    for VI:=0 to High(Collar) do if Collar[VI] then begin
      K:=VI*3;Side:=Ord(P[K]>0);Inside:=V3Add(Frame.Wrist[Side],V3Scale(Axis[Side],0.025*Frame.Scale));
      P[K]:=Inside.X;P[K+1]:=Inside.Y;P[K+2]:=Inside.Z;
      for H:=0 to 3 do begin Joints[VI*4+H]:=Hand[Side];Weights[VI*4+H]:=Ord(H=0) end;
    end;
    Attr.Delete('POSITION');Attr.Add('POSITION',Acc(Doc,P,3,'VEC3'));
    Attr.Delete('JOINTS_0');Attr.Add('JOINTS_0',Acc(Doc,Joints,4,'VEC4',True));
    Attr.Delete('WEIGHTS_0');Attr.Add('WEIGHTS_0',Acc(Doc,Weights,4,'VEC4'));
  end;
end;

procedure FitBareSkinJoins(Doc:TGlbDoc;FitWrists:Boolean);
var Meshes,Prims,Mats:TJSONArray;Me,Prim,Attrs,Meta,Pbr,BasePbr:TJSONObject;
  M,I,J,K,C,Side,Bone:Integer;P,N,Joints,Weights:TFloats;Frame:TGarmentFrame;
  Axis:array[0..1] of TVec3;BoneLength:array[0..1] of Single;
  Arm,Twist1,Twist2,Hand:array[0..1] of Integer;Prefix:string;
  V,D,Radial,Normal:TVec3;BaseY,NeckZ,MinZ,MaxZ,S,T,Along,Blend,Radius,Tip,W1,W2,WH:Single;
  Front,Throat,Cap:Single;
  Skin,Changed,JoinedHands:Boolean;
  Thoracic,Cervical:Integer;
  CollarBand:array of record Point,Normal:TVec3 end;
  procedure FitStandingNeck(MeshIndex:Integer);
  var Base:TJSONArray;Entry:TJSONObject;I,K,BandCount,Components:Integer;
      Offset,Z,Support:Single;HeadNormals:TFloats;
  begin
    { The donor head includes the neck of a crouched rider. Taper only
      its rear contour into the upright trapezius. Keep the cycling
      primitive and the facial rig, vertex order and indices intact. }
    Base:=ArrOf(WardrobeData(Doc),'baseMeshes');
    for I:=0 to CountOf(Base)-1 do begin
      Entry:=ObjAt(Base,I);
      if IntOf(Entry,'mesh',-1)<>MeshIndex then Continue;
      if IntOf(Entry,'standingNeckPosition',-1)>=0 then Exit;
      BandCount:=0;
      if IntOf(Attrs,'NORMAL',-1)>=0 then begin
        HeadNormals:=WardrobeReadAcc(Doc,IntOf(Attrs,'NORMAL',-1),Components);
        if (Components=3) and (Length(HeadNormals)=Length(P)) then
          SetLength(CollarBand,Length(P) div 3);
      end;
      for K:=0 to Length(P) div 3-1 do begin
        Offset:=(P[K*3+1]-BaseY)/S;Z:=(P[K*3+2]-NeckZ)/S;
        Support:=(1-Smooth(-0.035,0.011,Z))*Smooth(0.012,0.054,Offset)*
          (1-Smooth(0.052,0.099,Offset));
        P[K*3+2]:=P[K*3+2]+S*0.0105*Support;
        if (Offset>0.003) and (Offset<0.064) and (Length(CollarBand)>0) then begin
          CollarBand[BandCount].Point:=V3(P[K*3],P[K*3+1],P[K*3+2]);
          CollarBand[BandCount].Normal:=V3(HeadNormals[K*3],HeadNormals[K*3+1],HeadNormals[K*3+2]);
          Inc(BandCount);
        end;
      end;
      SetLength(CollarBand,BandCount);
      Entry.Add('standingNeckPosition',Acc(Doc,P,3,'VEC3'));
      Exit;
    end;
  end;
  function CollarNormal(const Point,Fallback:TVec3):TVec3;
  var I:Integer;Delta,Sum:TVec3;Distance,W,Len2:Single;
  begin
    { Match the normals of the scanned neck on the overlap. In particular,
      the nape is not a cylinder. Do this once while tailoring the shirt. }
    Result:=Fallback;
    if (Point.Y<BaseY-0.010*S) or (Point.Y>BaseY+0.052*S) then Exit;
    Sum:=V3(0,0,0);
    for I:=0 to High(CollarBand) do begin
      Delta:=V3Sub(Point,CollarBand[I].Point);
      Distance:=Sqr(Delta.X)+Sqr(Delta.Y)+Sqr(Delta.Z);
      if Distance>=Sqr(0.017*S) then Continue;
      W:=1-Distance/Sqr(0.017*S);
      Sum:=V3Add(Sum,V3Scale(CollarBand[I].Normal,W*W));
    end;
    Len2:=Sqr(Sum.X)+Sqr(Sum.Y)+Sqr(Sum.Z);
    if Len2>0.0001 then Result:=V3Scale(Sum,1/Sqrt(Len2));
  end;
  procedure JoinCollar(First:Integer);
  var I,ChestIndex,NeckIndex:Integer;W,T,Total:Single;
  begin
    { The donor follows the neck below the collarbone and switches back
      to the chest at the head seam. Redistribute just these two weights
      progressively from sternum to nape, keeping the clavicles free. }
    ChestIndex:=-1;NeckIndex:=-1;
    { A cut vertex can have fewer than four influences. Padding slots
      reuse a joint index with zero weight. Never split the collar
      between that spare slot and the actual thoracic influence. }
    for I:=First to First+3 do if Weights[I]>0 then
      if Round(Joints[I])=Thoracic then ChestIndex:=I
      else if Round(Joints[I])=Cervical then NeckIndex:=I;
    if (ChestIndex<0) or (NeckIndex<0) then Exit;
    T:=Smooth(BaseY-0.207*S,BaseY-0.111*S,V.Y)*
      (1-Smooth(0.055*S,0.146*S,Abs(V.X)));
    Total:=Weights[ChestIndex]+Weights[NeckIndex];
    { At the bottom of the head scan the first ring follows the chest.
      Its next three rings add the cervical joint over 50 mm. The cut
      and skin must use the finished height after the shoulder roll. }
    W:=0.86*Smooth(BaseY+0.002*S,BaseY+0.052*S,P[K+1]);
    Weights[NeckIndex]:=EnsureRange(Weights[NeckIndex]*(1-T)+W*Total*T,0.0,Total);
    Weights[ChestIndex]:=Total-Weights[NeckIndex];
    Changed:=True;
  end;
  function Dot(const A,B:TVec3):Single;inline;
  begin Result:=A.X*B.X+A.Y*B.Y+A.Z*B.Z end;
begin
  Meshes:=ArrOf(Doc.Root,'meshes');InitGarmentFrame(Doc,Frame);S:=Frame.Scale;
  JoinedHands:=ObjOf(ObjOf(ObjOf(Doc.Root,'extras'),'wardrobeBareBody'),'hands')<>nil;
  { Use the same authored skin factor at the junctions with the fingers,
    instead of independently chosen colours for each generated donor. }
  Mats:=ArrOf(Doc.Root,'materials');BasePbr:=nil;
  for I:=0 to CountOf(Mats)-1 do if Pos('skin - ',LowerCase(ObjAt(Mats,I).Get('name','')))=1 then begin
    BasePbr:=ObjOf(ObjAt(Mats,I),'pbrMetallicRoughness');Break;
  end;
  if (BasePbr<>nil) and (ArrOf(BasePbr,'baseColorFactor')<>nil) then
    for I:=0 to CountOf(Mats)-1 do if Pos('part_skin - wardrobe',LowerCase(ObjAt(Mats,I).Get('name','')))=1 then begin
      Pbr:=ObjOf(ObjAt(Mats,I),'pbrMetallicRoughness');
      Pbr.Delete('baseColorFactor');Pbr.Add('baseColorFactor',ArrOf(BasePbr,'baseColorFactor').Clone);
    end;
  Thoracic:=Palette(Doc,'Spine02');Cervical:=Palette(Doc,'NeckTwist01');
  BaseY:=1e6;NeckZ:=0;MinZ:=0;MaxZ:=0;
  for M:=0 to CountOf(Meshes)-1 do if Pos('head_neck',LowerCase(ObjAt(Meshes,M).Get('name','')))=1 then begin
    Prim:=ObjAt(ArrOf(ObjAt(Meshes,M),'primitives'),0);if Prim=nil then Continue;
    Attrs:=ObjOf(Prim,'attributes');P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);
    for J:=0 to Length(P) div 3-1 do BaseY:=Min(BaseY,P[J*3+1]);
    MinZ:=1e6;MaxZ:=-1e6;
    for J:=0 to Length(P) div 3-1 do if P[J*3+1]<BaseY+0.004*S then begin
      MinZ:=Min(MinZ,P[J*3+2]);MaxZ:=Max(MaxZ,P[J*3+2]);
    end;
    NeckZ:=(MinZ+MaxZ)*0.5;
    if (JoinedHands or not FitWrists) and (MaxZ>MinZ) then FitStandingNeck(M);
    Break;
  end;
  for Side:=0 to 1 do begin
    if Side=0 then Prefix:='R_' else Prefix:='L_';
    Axis[Side]:=V3Sub(Frame.Wrist[Side],Frame.Elbow[Side]);BoneLength[Side]:=Sqrt(Dot(Axis[Side],Axis[Side]));
    Axis[Side]:=V3Scale(Axis[Side],1/Max(0.001,BoneLength[Side]));
    Arm[Side]:=Palette(Doc,Prefix+'Forearm');Twist1[Side]:=Palette(Doc,Prefix+'ForearmTwist01');
    Twist2[Side]:=Palette(Doc,Prefix+'ForearmTwist02');Hand[Side]:=Palette(Doc,Prefix+'Hand');
  end;
  for M:=0 to CountOf(Meshes)-1 do begin
    Me:=ObjAt(Meshes,M);Prims:=ArrOf(Me,'primitives');
    for I:=0 to CountOf(Prims)-1 do begin
      Prim:=ObjAt(Prims,I);Meta:=ObjOf(Prim,'extras');if Meta=nil then Continue;
      Skin:=Meta.Get('wardrobeBareBody',False);
      if not Skin and not Meta.Get('wardrobeAnatomicalFit',False) then Continue;
      Attrs:=ObjOf(Prim,'attributes');P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);
      N:=WardrobeReadAcc(Doc,IntOf(Attrs,'NORMAL',-1),C);
      Joints:=WardrobeReadAcc(Doc,IntOf(Attrs,'JOINTS_0',-1),C);Weights:=WardrobeReadAcc(Doc,IntOf(Attrs,'WEIGHTS_0',-1),C);
      Changed:=False;
      for J:=0 to Length(P) div 3-1 do begin
        K:=J*3;V:=V3(P[K],P[K+1],P[K+2]);Side:=Ord(V.X>0);
        if (V.Y>BaseY-0.207*S) and (Abs(V.X)<0.146*S) then begin
          { Roll the high shoulder into the collar on both layers. }
          T:=Smooth(BaseY-0.067*S,BaseY+0.013*S,V.Y)*
            Smooth(0.022*S,0.052*S,Abs(V.X))*(1-Smooth(0.052*S,0.143*S,Abs(V.X)));
          P[K+1]:=V.Y+T*S*0.007;
          JoinCollar(J*4);
          if T>0 then Changed:=True;
          if not Skin then begin
            { Match the ribbing to the same cervical curve as the skin.
              The binding stays outside the nape even with a raised arm. }
            T:=(1-Smooth(0.026*S,0.073*S,Abs(V.X)))*Smooth(BaseY-0.085*S,BaseY-0.026*S,V.Y);
            if V.Z<NeckZ then begin
              Cap:=MinZ-S*(0.030-0.022*Smooth(BaseY-0.047*S,BaseY+0.063*S,V.Y));
              P[K+2]:=V.Z+T*Min(0.0,Cap-V.Z);
            end else begin
              Cap:=MaxZ+0.014*S-0.10*(V.Y-BaseY);
              P[K+2]:=V.Z+T*Max(0.0,Cap-V.Z);
            end;
            if T>0 then Changed:=True;
          end;
        end;
        if Skin and (V.Y>BaseY-0.067*S) and (Abs(V.X)<0.09*S) then begin
          { Fair the sternum into the lower neck. The final torso ring
            ends inside the scan on all sides, including the nape. }
          Front:=Smooth(0.004*S,0.026*S,V.Z-NeckZ)*(1-Smooth(0.018*S,0.054*S,Abs(V.X)));
          Front:=Front*Smooth(BaseY-0.067*S,BaseY-0.037*S,V.Y);
          Cap:=MaxZ+0.008*S-0.10*(V.Y-BaseY);
          P[K+2]:=V.Z+Front*(Cap-V.Z);
          T:=(1-Smooth(0.015*S,0.061*S,Abs(V.X)))*
            (1-Smooth(NeckZ-0.028*S,NeckZ-0.009*S,V.Z))*
            Smooth(BaseY-0.067*S,BaseY-0.029*S,V.Y);
          Cap:=MinZ-S*(0.022-0.022*Smooth(BaseY-0.047*S,BaseY+0.063*S,V.Y));
          P[K+2]:=P[K+2]+T*Min(0.0,Cap-P[K+2]);
          Throat:=Sqrt(Sqr(V.X)+Sqr(P[K+2]-NeckZ));
          Blend:=Smooth(BaseY-0.024*S,BaseY+0.014*S,P[K+1])*
            (1-Smooth(0.049*S,0.077*S,Abs(V.X)));
          Radius:=(MaxZ-MinZ)*0.5+S*(0.012-0.024*Smooth(BaseY-0.016*S,BaseY+0.048*S,P[K+1]));
          Radius:=Radius+0.0040*S*(1-Smooth(NeckZ-0.032*S,NeckZ+0.016*S,V.Z))*
            (1-Smooth(BaseY+0.018*S,BaseY+0.032*S,P[K+1]));
          Radius:=1+Blend*(Radius/Max(0.001*S,Throat)-1);
          P[K]:=V.X*Radius;P[K+2]:=NeckZ+(P[K+2]-NeckZ)*Radius;
          Radial:=V3(V.X,0,V.Z-NeckZ);
          Radial:=V3Scale(Radial,1/Max(0.0001,Sqrt(Dot(Radial,Radial))));
          Radial:=CollarNormal(V3(P[K],P[K+1],P[K+2]),Radial);
          Blend:=Smooth(BaseY-0.048*S,BaseY+0.006*S,V.Y);
          Normal:=V3Add(V3Scale(V3(N[K],N[K+1],N[K+2]),1-Blend),V3Scale(Radial,Blend));
          Normal:=V3Scale(Normal,1/Max(0.0001,Sqrt(Dot(Normal,Normal))));
          N[K]:=Normal.X;N[K+1]:=Normal.Y;N[K+2]:=Normal.Z;
          Changed:=True;Continue;
        end;
        if not FitWrists then Continue;
        if Abs(V.X)<Abs(Frame.Elbow[Side].X) then Continue;
        D:=V3Sub(V,Frame.Wrist[Side]);Along:=Dot(D,Axis[Side]);T:=1+Along/Max(0.001,BoneLength[Side]);
        if (T<0.18) or (T>1.22) then Continue;
        Radial:=V3Sub(D,V3Scale(Axis[Side],Along));if Dot(Radial,Radial)>Sqr(0.080*S) then Continue;
        if Skin and not JoinedHands then begin
          { Extend the open anatomical forearm inside the palm. Their two
            donor meshes have different rest cuts and different joint weights. }
          Tip:=Smooth(-0.052*S,-0.004*S,Along);
          Normal:=V3Scale(Radial,1/Max(0.00001,Sqrt(Dot(Radial,Radial))));
          Blend:=0.72*Tip;
          Normal:=V3Add(V3Scale(V3(N[K],N[K+1],N[K+2]),1-Blend),V3Scale(Normal,Blend));
          Normal:=V3Scale(Normal,1/Max(0.001,Sqrt(Dot(Normal,Normal))));
          N[K]:=Normal.X;N[K+1]:=Normal.Y;N[K+2]:=Normal.Z;
          Along:=Along+0.024*S*Tip;
          V:=V3Add(Frame.Wrist[Side],V3Add(V3Scale(Axis[Side],Along),V3Scale(Radial,1-0.31*Tip)));
          P[K]:=V.X;P[K+1]:=V.Y;P[K+2]:=V.Z;
        end;
        { Carry pronation down the forearm, including its sleeve. The skin
          donor bound even the wrist to the elbow and occasionally the torso. }
        W1:=Smooth(0.18,0.65,T);W2:=Smooth(0.56,0.91,T);WH:=Smooth(-0.016*S,0.014*S,Along);
        Bone:=J*4;Joints[Bone]:=Arm[Side];Joints[Bone+1]:=Twist1[Side];Joints[Bone+2]:=Twist2[Side];Joints[Bone+3]:=Hand[Side];
        Weights[Bone]:=(1-W1)*(1-WH);Weights[Bone+1]:=(W1-W2)*(1-WH);Weights[Bone+2]:=W2*(1-WH);Weights[Bone+3]:=WH;
        Changed:=True;
      end;
      if not Changed then Continue;
      Attrs.Delete('JOINTS_0');Attrs.Add('JOINTS_0',Acc(Doc,Joints,4,'VEC4',True));
      Attrs.Delete('WEIGHTS_0');Attrs.Add('WEIGHTS_0',Acc(Doc,Weights,4,'VEC4'));
      Attrs.Delete('POSITION');Attrs.Add('POSITION',Acc(Doc,P,3,'VEC3'));
      if Skin then begin
        Attrs.Delete('NORMAL');Attrs.Add('NORMAL',Acc(Doc,N,3,'VEC3'));
      end;
    end;
  end;
end;

procedure TailorOuterPoint(const Frame:TGarmentFrame;const Preset:string;var P:TVec3;const N:TVec3);
var S,X,Y,T,Q,RX,RZ,CZ,Slack,L,Blend,Radius,Best,Clearance:Single;I,Side:Integer;
  Original,Direction,Axis,D,C,Candidate,ArmPoint:TVec3;Pattern:TOuterwearPattern;
begin
  S:=Frame.Scale;Original:=P;X:=Abs(P.X)/S;Y:=P.Y/S;
  Pattern:=OuterwearPattern(Preset);Slack:=Pattern.Slack;
  Direction:=GarmentClearanceDirection(P,N,S);
  { The garment rests on the shoulder. Full torso ease here raised the
    shoulder cap and chest by 19--27 mm before the envelope expansion. }
  Clearance:=0.006+0.4*(Slack-0.019);
  if Pattern.Banded then
    Clearance:=Clearance-0.0035*Smooth(1.48,1.53,Y)*(1-Smooth(-0.02,0.02,P.Z/S));
  P:=V3Add(P,V3Scale(Direction,Clearance*S));
  { A cloth envelope spans muscles and small donor folds. It is not an
    extrusion of skin normals; those produced sharp bulges at the elbow. }
  Blend:=Smooth(0.205,0.29,X);
  if Blend>0 then begin
    Side:=0;if Original.X>0 then Side:=1;Best:=1e10;ArmPoint:=P;
    for I:=0 to 1 do begin
      if I=0 then begin C:=Frame.Shoulder[Side];Axis:=V3Sub(Frame.Elbow[Side],C) end
      else begin C:=Frame.Elbow[Side];Axis:=V3Sub(Frame.Wrist[Side],C) end;
      D:=V3Sub(Original,C);
      T:=EnsureRange((D.X*Axis.X+D.Y*Axis.Y+D.Z*Axis.Z)/Sqr(Max(V3Len(Axis),1e-5)),0.0,1.0);
      C:=V3Add(C,V3Scale(Axis,T));D:=V3Sub(Original,C);L:=V3Len(D);
      if L>=Best then Continue;Best:=L;
      { Keep a continuous sleeve profile through the elbow. A loose
        shell bridges small changes of muscle contour under the fabric. }
      if I=0 then Radius:=(0.066-0.012*T)*S
      else Radius:=(0.054-0.018*T+0.004*Sin(Pi*T))*S;
      Radius:=Radius+Min(0.004*S,0.28*Max(0,L+0.008*S-Radius));
      if L>1e-6 then ArmPoint:=V3Add(C,V3Scale(D,Radius/L));
    end;
    P:=V3Add(V3Scale(P,1-Blend),V3Scale(ArmPoint,Blend));
  end;
  { A regular-fit shell bridges the waist instead of tracing the jersey's
    muscles. Leave underarm ease, and meet the independent hem at 1.10. }
  if X<0.24 then P.Y:=P.Y+S*0.087*(1-Smooth(1.00,1.24,Y));
  Blend:=(1-Smooth(1.35,1.45,Y))*(1-Smooth(0.18,0.245,X));
  if Blend>0 then begin
    OuterwearSection(Slack,P.Y/S,RX,RZ,CZ);
    D:=V3(Original.X,0,Original.Z-CZ*S);
    Q:=Sqrt(Sqr(D.X/(RX*S))+Sqr(D.Z/(RZ*S)));
    if Q>1e-6 then begin
      Candidate:=V3(D.X/Q,P.Y,D.Z/Q+CZ*S);
      P.X:=P.X+(Candidate.X-P.X)*Blend;P.Z:=P.Z+(Candidate.Z-P.Z)*Blend;
    end;
  end;
end;

procedure TailorOuterWeights(Doc:TGlbDoc;Mesh:TJSONObject);
var Prims:TJSONArray;Attr:TJSONObject;P,J,W,BlendWeights:TFloats;
  I,V,K,C,Count,Hip,Waist,Best,N:Integer;S,T,WaistMix,Sum:Single;
  Frame:TGarmentFrame;
  Arm,Fore,Twist1,Twist2:array[0..1]of Integer;
  Axis:array[0..1]of TVec3;
  procedure ArmFrame(Index:Integer;const Prefix:string);
  var Upper,Lower:TVec3;
  begin
    Arm[Index]:=Palette(Doc,Prefix+'Upperarm');Fore[Index]:=Palette(Doc,Prefix+'Forearm');
    Twist1[Index]:=Palette(Doc,Prefix+'ForearmTwist01');Twist2[Index]:=Palette(Doc,Prefix+'ForearmTwist02');
    Upper:=V3Sub(Frame.Elbow[Index],Frame.Shoulder[Index]);
    Lower:=V3Sub(Frame.Wrist[Index],Frame.Elbow[Index]);
    Axis[Index]:=V3Add(V3Scale(Upper,1/Max(V3Len(Upper),1e-6)),V3Scale(Lower,1/Max(V3Len(Lower),1e-6)));
    Axis[Index]:=V3Scale(Axis[Index],1/Max(V3Len(Axis[Index])*S,1e-6));
  end;
  function SleeveWeights(Vertex:Integer):Boolean;
  var Side,K,N:Integer;D:TVec3;Along,Influence,Blend,Total:Single;
  begin
    Result:=False;
    if Abs(P[3*Vertex])<0.27*S then Exit;
    Side:=Ord(P[3*Vertex]>0);
    if (Arm[Side]<0)or(Fore[Side]<0)then Exit;
    D:=V3Sub(V3(P[3*Vertex],P[3*Vertex+1],P[3*Vertex+2]),Frame.Elbow[Side]);
    Along:=D.X*Axis[Side].X+D.Y*Axis[Side].Y+D.Z*Axis[Side].Z;
    if Abs(Along)>=0.155 then Exit;
    { Spread the bend over the sleeve, preserving the forearm's twist
      distribution. A skin-tight crease folds a padded elbow into itself. }
    Influence:=Smooth(-0.155,0.155,Along);
    Blend:=1-Smooth(0.10,0.155,Abs(Along));
    Total:=0;
    for K:=Vertex*4 to Vertex*4+3 do begin
      N:=Round(J[K]);
      if (N=Fore[Side])or(N=Twist1[Side])or(N=Twist2[Side]) then Total:=Total+W[K];
    end;
    FillChar(BlendWeights[0],Count*SizeOf(Single),0);
    BlendWeights[Arm[Side]]:=(1-Influence)*Blend;
    if Total<0.02 then BlendWeights[Fore[Side]]:=Influence*Blend;
    for K:=Vertex*4 to Vertex*4+3 do begin
      N:=Round(J[K]);
      BlendWeights[N]:=BlendWeights[N]+W[K]*(1-Blend);
      if (Total>=0.02)and((N=Fore[Side])or(N=Twist1[Side])or(N=Twist2[Side]))then
        BlendWeights[N]:=BlendWeights[N]+W[K]*Influence*Blend/Total;
    end;
    Result:=True;
  end;
begin
  S:=WardrobeBindScale(Doc);Hip:=Palette(Doc,'Pelvis');Waist:=Palette(Doc,'Waist');
  InitGarmentFrame(Doc,Frame);ArmFrame(0,'R_');ArmFrame(1,'L_');
  Count:=CountOf(ArrOf(ObjAt(ArrOf(Doc.Root,'skins'),Doc.MainSkinIndex),'joints'));
  SetLength(BlendWeights,Count);Prims:=ArrOf(Mesh,'primitives');
  for I:=0 to CountOf(Prims)-1 do begin
    Attr:=ObjOf(ObjAt(Prims,I),'attributes');
    P:=WardrobeReadAcc(Doc,IntOf(Attr,'POSITION',-1),C);
    J:=WardrobeReadAcc(Doc,IntOf(Attr,'JOINTS_0',-1),C);
    W:=WardrobeReadAcc(Doc,IntOf(Attr,'WEIGHTS_0',-1),C);
    for V:=0 to Length(P)div 3-1 do begin
      if not SleeveWeights(V) then begin
        T:=(1-Smooth(1.13,1.25,P[V*3+1]/S))*(1-Smooth(0.21,0.27,Abs(P[V*3])/S));
        if T<=0 then Continue;
        FillChar(BlendWeights[0],Count*SizeOf(Single),0);
        for K:=0 to 3 do begin N:=Round(J[V*4+K]);BlendWeights[N]:=BlendWeights[N]+W[V*4+K]*(1-T)end;
        WaistMix:=0.42*(1-Smooth(0,0.09,1.10-P[V*3+1]/S));
        BlendWeights[Hip]:=BlendWeights[Hip]+T*(1-WaistMix);
        BlendWeights[Waist]:=BlendWeights[Waist]+T*WaistMix;
      end;
      Sum:=0;
      for K:=0 to 3 do begin
        Best:=0;for N:=1 to Count-1 do if BlendWeights[N]>BlendWeights[Best]then Best:=N;
        J[V*4+K]:=Best;W[V*4+K]:=BlendWeights[Best];Sum:=Sum+W[V*4+K];BlendWeights[Best]:=0;
      end;
      for K:=0 to 3 do W[V*4+K]:=W[V*4+K]/Max(Sum,1e-6);
    end;
    Attr.Delete('JOINTS_0');Attr.Add('JOINTS_0',Acc(Doc,J,4,'VEC4',True));
    Attr.Delete('WEIGHTS_0');Attr.Add('WEIGHTS_0',Acc(Doc,W,4,'VEC4'));
  end;
end;

procedure RegularizeSleeves(M:TMeshBuilder;Scale:Single);
var First,Next:array of Integer;Changed:array of Boolean;
  I,J,K,Face,Other,A,B,C,D:Integer;P,Q,R,S,N:TVec3;Before,After,L:Single;
  function Point(V:Integer):TVec3;inline;
  begin Result:=V3(M.Points[V*3],M.Points[V*3+1],M.Points[V*3+2]) end;
  function Corner(E,Offset:Integer):Integer;inline;
  begin Result:=M.Indices[(E div 3)*3+(E+Offset)mod 3] end;
  function Dot(const U,V:TVec3):Single;inline;
  begin Result:=U.X*V.X+U.Y*V.Y+U.Z*V.Z end;
  function Cross(const U,V:TVec3):TVec3;inline;
  begin Result:=V3(U.Y*V.Z-U.Z*V.Y,U.Z*V.X-U.X*V.Z,U.X*V.Y-U.Y*V.X) end;
  function Quality(const X,Y,Z:TVec3):Single;
  var U,V,W:TVec3;
  begin
    U:=V3Sub(Y,X);V:=V3Sub(Z,X);W:=V3Sub(Y,Z);
    Result:=Dot(N,Cross(U,V))/Max(1e-12,Max(Dot(U,U),Max(Dot(V,V),Dot(W,W))));
  end;
begin
  { Expanding a fitted sleeve can fold a thin triangle back on itself.
    For two adjacent triangles, compare the smaller signed height/base
    ratio before and after a diagonal flip. Keep seams and skin weights. }
  SetLength(First,Length(M.Points) div 3);SetLength(Next,Length(M.Indices));
  SetLength(Changed,Length(M.Indices) div 3);
  for I:=0 to High(First)do First[I]:=-1;
  for I:=0 to High(M.Indices)do begin
    A:=M.Indices[I];Next[I]:=First[A];First[A]:=I;
  end;
  for I:=0 to High(M.Indices)do begin
    Face:=I div 3;if Changed[Face]then Continue;
    A:=M.Indices[I];if Abs(M.Points[A*3])<0.34*Scale then Continue;
    B:=Corner(I,1);C:=Corner(I,2);J:=First[B];
    while J>=0 do begin
      if (J div 3<Face)and not Changed[J div 3]and(Corner(J,1)=A)then Break;
      J:=Next[J];
    end;
    if J<0 then Continue;
    Other:=J div 3;D:=Corner(J,2);if C=D then Continue;
    K:=First[C];
    while (K>=0)and(Corner(K,1)<>D)and(Corner(K,2)<>D)do K:=Next[K];
    if K>=0 then Continue;
    P:=Point(A);Q:=Point(B);R:=Point(C);S:=Point(D);
    N:=Cross(V3Sub(Q,P),V3Sub(R,S));L:=V3Len(N);if L<1e-9 then Continue;
    N:=V3Scale(N,1/L);Before:=Min(Quality(P,Q,R),Quality(Q,P,S));
    if Before>=0.18 then Continue;
    After:=Min(Quality(R,P,S),Quality(S,Q,R));
    if After<Max(0.104,1.6*Before)then Continue;
    M.Indices[3*Face]:=C;M.Indices[3*Face+1]:=A;M.Indices[3*Face+2]:=D;
    M.Indices[3*Other]:=D;M.Indices[3*Other+1]:=B;M.Indices[3*Other+2]:=C;
    Changed[Face]:=True;Changed[Other]:=True;
  end;
end;

procedure TrimOuterwearJoin(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject);
var Prims:TJSONArray;Prim,Attrs,Trimmed:TJSONObject;B:TMeshBuilder;
  P,UV,Joints,Weights,Indices:TFloats;Map:array of Integer;Edges:TStringList;
  I,J,K,C,A,Z,Count,PolyCount,SewnCount:Integer;
  Poly:array[0..3]of Integer;Sewn:array[0..4]of Integer;
  S,Cut,RX,RZ,CZ:Single;Pattern:TOuterwearPattern;

  function SourceVertex(V:Integer):Integer;
  var K:Integer;
  begin
    if Map[V]>=0 then Exit(Map[V]);
    Result:=B.Vertex(P[V*3],P[V*3+1],P[V*3+2],UV[V*2],UV[V*2+1]);Map[V]:=Result;
    for K:=0 to 3 do begin
      B.Joints[Result*4+K]:=Joints[V*4+K];B.Weights[Result*4+K]:=Weights[V*4+K];
    end;
  end;

  function Intersection(A,Z:Integer):Integer;
  var Key:string;Index:Integer;T,X,Y,Angle:Single;
  begin
    if Abs(P[A*3+1]-Cut)<1e-7 then Exit(SourceVertex(A));
    if Abs(P[Z*3+1]-Cut)<1e-7 then Exit(SourceVertex(Z));
    Key:=IntToStr(Min(A,Z))+':'+IntToStr(Max(A,Z));Index:=Edges.IndexOf(Key);
    if Index>=0 then Exit(PtrInt(Edges.Objects[Index]));
    T:=(Cut-P[A*3+1])/(P[Z*3+1]-P[A*3+1]);
    X:=P[A*3]*(1-T)+P[Z*3]*T;Y:=P[A*3+2]*(1-T)+P[Z*3+2]*T;
    Angle:=ArcTan2(X/RX,(Y-CZ)/RZ);
    Result:=B.Vertex(RX*Sin(Angle),Cut,CZ+RZ*Cos(Angle),
      UV[A*2]*(1-T)+UV[Z*2]*T,UV[A*2+1]*(1-T)+UV[Z*2+1]*T);
    Edges.AddObject(Key,TObject(PtrInt(Result)));
  end;

  function CentreSeam(A,Z:Integer):Integer;
  var T,Depth:Single;
  begin
    T:=-B.Points[A*3]/(B.Points[Z*3]-B.Points[A*3]);
    Depth:=B.Points[A*3+2]*(1-T)+B.Points[Z*3+2]*T;
    if Depth>=CZ then Depth:=CZ+RZ else Depth:=CZ-RZ;
    Result:=B.Vertex(0,Cut,Depth,B.UV[A*2]*(1-T)+B.UV[Z*2]*T,
      B.UV[A*2+1]*(1-T)+B.UV[Z*2+1]*T);
  end;

begin
  { Remove the overlapping donor bottom and expose one actual sewing
    boundary. Its vertices are also used by the first ring of the skirt. }
  S:=WardrobeBindScale(Doc);Cut:=1.10*S;Pattern:=OuterwearPattern(Preset);
  OuterwearSection(Pattern.Slack,1.10,RX,RZ,CZ);RX:=RX*S;RZ:=RZ*S;CZ:=CZ*S;
  Trimmed:=TJSONObject.Create;B:=TMeshBuilder.Create;Edges:=TStringList.Create;
  try
    B.Doc:=Doc;B.Mesh:=Trimmed;B.Joint:=Palette(Doc,'Pelvis');B.SecondJoint:=Palette(Doc,'Waist');B.Mix:=0.42;
    Edges.Sorted:=True;Prims:=ArrOf(Mesh,'primitives');
    for I:=0 to CountOf(Prims)-1 do begin
      Prim:=ObjAt(Prims,I);Attrs:=ObjOf(Prim,'attributes');
      P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);
      UV:=WardrobeReadAcc(Doc,IntOf(Attrs,'TEXCOORD_0',-1),C);
      Joints:=WardrobeReadAcc(Doc,IntOf(Attrs,'JOINTS_0',-1),C);
      Weights:=WardrobeReadAcc(Doc,IntOf(Attrs,'WEIGHTS_0',-1),C);
      Indices:=WardrobeReadAcc(Doc,IntOf(Prim,'indices',-1),C);
      Count:=Length(P)div 3;SetLength(Map,Count);for J:=0 to Count-1 do Map[J]:=-1;
      if Length(UV)<>Count*2 then SetLength(UV,Count*2);
      Edges.Clear;
      for J:=0 to Length(Indices)div 3-1 do begin
        PolyCount:=0;
        for K:=0 to 2 do begin
          A:=Round(Indices[J*3+K]);Z:=Round(Indices[J*3+(K+1)mod 3]);
          if P[A*3+1]>=Cut then begin Poly[PolyCount]:=SourceVertex(A);Inc(PolyCount)end;
          if (P[A*3+1]<Cut)<>(P[Z*3+1]<Cut)then begin
            Poly[PolyCount]:=Intersection(A,Z);Inc(PolyCount);
          end;
        end;
        { The two lower panels meet on the front/back centreline. Split a
          crossing cut edge there too; otherwise it would be a T-junction. }
        SewnCount:=0;
        for K:=0 to PolyCount-1 do begin
          A:=Poly[K];Z:=Poly[(K+1)mod PolyCount];
          Sewn[SewnCount]:=A;Inc(SewnCount);
          if(Abs(B.Points[A*3+1]-Cut)<1e-7)and(Abs(B.Points[Z*3+1]-Cut)<1e-7)and
            (B.Points[A*3]*B.Points[Z*3]<0)then begin
            Sewn[SewnCount]:=CentreSeam(A,Z);Inc(SewnCount);
          end;
        end;
        A:=0;
        for K:=0 to SewnCount-1 do if B.Points[Sewn[K]*3+1]>Cut+1e-7 then begin A:=K;Break end;
        for K:=1 to SewnCount-2 do begin
          Z:=Sewn[(A+K)mod SewnCount];C:=Sewn[(A+K+1)mod SewnCount];
          if(Sewn[A]<>Z)and(Z<>C)and(Sewn[A]<>C)then B.Triangle(Sewn[A],Z,C);
        end;
      end;
      RegularizeSleeves(B,S);
      B.Finish(IntOf(Prim,'material',0));
      { A primitive completely below the cut may have no triangles. }
      B.Points:=nil;B.Normals:=nil;B.UV:=nil;B.Joints:=nil;B.Weights:=nil;B.Indices:=nil;
    end;
    Mesh.Delete('primitives');Mesh.Add('primitives',ArrOf(Trimmed,'primitives').Clone);
  finally Edges.Free;B.Free;Trimmed.Free end;
end;

function GarmentClearanceDirection(const P,N:TVec3;Scale:Single):TVec3;
var T,Side,L:Single;Radial:TVec3;
begin
  { The torso shell expands away from the body, not along tiny folds,
    zipper teeth or the donor's horizontal bottom cap. Inflating those
    normals turns millimetre details into centimetre spikes. Blend to the
    original surface around shoulders/arms, where a torso axis is unsuitable. }
  T:=EnsureRange((P.Y/Scale-1.28)/0.16,0.0,1.0);T:=1-T*T*(3-2*T);
  Side:=EnsureRange((Abs(P.X)/Scale-0.21)/0.11,0.0,1.0);
  T:=T*(1-Side*Side*(3-2*Side));
  Radial:=V3(P.X/Scale/Sqr(0.18),0,(P.Z/Scale+0.035)/Sqr(0.135));
  L:=Sqrt(Sqr(Radial.X)+Sqr(Radial.Z));
  if L<1e-6 then Exit(N);
  Radial:=V3Scale(Radial,1/L);
  Result:=V3Add(V3Scale(N,1-T),V3Scale(Radial,T));
  L:=Sqrt(Sqr(Result.X)+Sqr(Result.Y)+Sqr(Result.Z));
  if L>1e-6 then Result:=V3Scale(Result,1/L)else Result:=N;
end;

function Neckline(X,Z:Single;Crew:Boolean):Single;inline;
var Back,Front,Rise:Single;
begin
  { The front curves away from the throat. At the nape the same strip
    sits higher and much flatter against the trapezius. Blend the cuts
    around the shoulder rather than imposing the front U on the back. }
  Back:=1-Smooth(-0.087,-0.001,Z);
  if Crew then begin
    Front:=1.418+0.055*Back;
    Rise:=(0.117-0.085*Back)*Sqr(Min(1.0,X/0.106));
  end else begin
    Front:=1.402+0.058*Back;
    Rise:=(0.125-0.091*Back)*Sqr(Min(1.0,X/0.101));
  end;
  Result:=Front+Rise;
end;

function SummerGarmentMask(const Preset:string;const P:TVec3;Scale:Single):Single;
var X,Y,Z,Width,Neck,Hem:Single;
begin
  X:=Abs(P.X)/Scale;Y:=P.Y/Scale;Z:=P.Z/Scale;
  if Preset='shorts'then Exit(Y-ShortsHem);
  Hem:=TankHem;if Preset='crop_top'then Hem:=CropHem;
  { One continuous cut around the armhole and neckline. The source is a
    sleeved jersey; upper-arm skin must be restored separately. }
  { The binding curves inward in front of the deltoid; the back panel
    covers the scapula higher than the front of the armhole. }
  Width:=0.180+0.052*(1-Smooth(1.06,1.23,Y))-0.052*Smooth(1.26,1.42,Y)
    -0.014*Smooth(-0.035,0.060,Z)*Smooth(1.25,1.36,Y);
  Neck:=Neckline(X,Z,False);
  Result:=Min(Y-Hem,Min(Width-X,Neck-Y));
end;

function GarmentCutMask(const Preset:string;const P:TVec3;const Frame:TGarmentFrame):Single;
var Side:Integer;Axis,Stop,D:TVec3;S,X,Y,Z,Neck,Hem,L:Single;
begin
  if(Preset<>'tshirt')and(Preset<>'sweatshirt')then
    Exit(SummerGarmentMask(Preset,P,Frame.Scale));
  S:=Frame.Scale;X:=Abs(P.X)/S;Y:=P.Y/S;Z:=P.Z/S;
  Side:=0;if P.X>0 then Side:=1;
  if Preset='tshirt'then begin
    Axis:=V3Sub(Frame.Elbow[Side],Frame.Shoulder[Side]);
    Stop:=V3Add(Frame.Shoulder[Side],V3Scale(Axis,0.72));Hem:=ShirtHem;
  end else begin
    Axis:=V3Sub(Frame.Wrist[Side],Frame.Elbow[Side]);
    Stop:=V3Sub(Frame.Wrist[Side],V3Scale(Axis,0.04));Hem:=SweatshirtHem;
  end;
  L:=Max(1e-6,V3Len(Axis));Axis:=V3Scale(Axis,1/L);D:=V3Sub(Stop,P);
  { A crew neck and sleeve ends are cut from one continuous body surface.
    Sleeve planes follow the bind bones, not an axis-aligned jersey seam. }
  Neck:=Neckline(X,Z,True);
  { A shirt tail is longest at the back, with a shallow rise at the side seam. }
  Hem:=Hem+0.006*Smooth(0.08,0.16,X)-0.007*(1-Smooth(-0.105,-0.045,Z));
  Result:=Min(Y-Hem,Min(Neck-Y,(D.X*Axis.X+D.Y*Axis.Y+D.Z*Axis.Z)/S));
end;

procedure CutSummerGarment(Doc:TGlbDoc;Mesh:TJSONObject;const Preset:string);
var OutMesh,Prim,Attrs,Generated,Metadata:TJSONObject;Prims:TJSONArray;B:TMeshBuilder;
  P,UV,Joints,Weights,Indices,Mask,SourceMap:TFloats;Map:array of Integer;
  Edges:TStringList;I,J,K,C,A,Z,N,Count,BaseIndices:Integer;Poly:array[0..3]of Integer;S:Single;
  HasAnatomicalFit:Boolean;Frame:TGarmentFrame;
  procedure AnchorTail;
  var I,K,J:Integer;Y,T,Mix,Total:Single;
  begin
    { Drape the lower panel outside the belt. The donor skin also follows
      the thighs. During a step that twists the hem and opens the sides. }
    for I:=0 to Length(B.Points) div 3-1 do begin
      Y:=B.Points[3*I+1]/S;
      if (Y>=1.075) or (Abs(B.Points[3*I])>0.224*S) then Continue;
      T:=1-Smooth(1.002,1.075,Y);Mix:=0.82*Smooth(0.894,1.004,Y);
      if Y<=1.002 then begin
        B.Joints[I*4]:=Frame.PelvisJoint;B.Joints[I*4+1]:=Frame.WaistJoint;
        B.Weights[I*4]:=1-Mix;B.Weights[I*4+1]:=Mix;
        B.Weights[I*4+2]:=0;B.Weights[I*4+3]:=0;
        Continue;
      end;
      { Leave room for any spine influence above the belt. }
      Total:=0;
      for K:=I*4 to I*4+3 do begin
        J:=Round(B.Joints[K]);
        B.Weights[K]:=B.Weights[K]*(1-T);
        if J=Frame.WaistJoint then B.Weights[K]:=B.Weights[K]+Mix*T
        else if J=Frame.PelvisJoint then B.Weights[K]:=B.Weights[K]+(1-Mix)*T;
        Total:=Total+B.Weights[K];
      end;
      if Total>0 then for K:=I*4 to I*4+3 do B.Weights[K]:=B.Weights[K]/Total;
    end;
  end;
  procedure BindEdge(A,Z,Third:Integer);
  var I,K,L,V,Q,PrevA,PrevZ,NextA,NextZ:Integer;PA,PZ,PC,D,Nrm,Inward,Point:TVec3;Len,Angle:Single;
  begin
    PA:=V3(B.Points[A*3],B.Points[A*3+1],B.Points[A*3+2]);
    PZ:=V3(B.Points[Z*3],B.Points[Z*3+1],B.Points[Z*3+2]);
    if(Abs(GarmentCutMask(Preset,PA,Frame))>0.00001)or
      (Abs(GarmentCutMask(Preset,PZ,Frame))>0.00001)then Exit;
    PC:=V3(B.Points[Third*3],B.Points[Third*3+1],B.Points[Third*3+2]);
    D:=V3Sub(PZ,PA);Len:=Sqrt(Sqr(D.X)+Sqr(D.Y)+Sqr(D.Z));if Len<0.0001*S then Exit;
    D:=V3Scale(D,1/Len);Inward:=V3Sub(PC,PA);
    Inward:=V3Sub(Inward,V3Scale(D,Inward.X*D.X+Inward.Y*D.Y+Inward.Z*D.Z));
    Len:=Sqrt(Sqr(Inward.X)+Sqr(Inward.Y)+Sqr(Inward.Z));if Len<1e-8 then Exit;
    Inward:=V3Scale(Inward,1/Len);
    Nrm:=V3(D.Y*Inward.Z-D.Z*Inward.Y,D.Z*Inward.X-D.X*Inward.Z,D.X*Inward.Y-D.Y*Inward.X);
    PrevA:=A;PrevZ:=Z;
    for I:=1 to 2 do begin
      Angle:=I*Pi/3;
      NextA:=-1;NextZ:=-1;
      for K:=0 to 1 do begin
        Q:=A;Point:=PA;if K=1 then begin Q:=Z;Point:=PZ end;
        Point:=V3Add(Point,V3Add(V3Scale(Inward,0.003*S*I/2),V3Scale(Nrm,0.0015*S*Sin(Angle))));
        V:=B.Vertex(Point.X,Point.Y,Point.Z,B.UV[Q*2],B.UV[Q*2+1]);
        SetLength(SourceMap,(V+1)*3);
        for L:=0 to 2 do SourceMap[V*3+L]:=SourceMap[Q*3+L];
        for L:=0 to 3 do begin B.Joints[V*4+L]:=B.Joints[Q*4+L];B.Weights[V*4+L]:=B.Weights[Q*4+L]end;
        if K=0 then NextA:=V else NextZ:=V;
      end;
      B.Quad(PrevA,PrevZ,NextZ,NextA);PrevA:=NextA;PrevZ:=NextZ;
    end;
  end;
  function Vertex(V:Integer):Integer;
  var L:Integer;
  begin
    if Map[V]>=0 then Exit(Map[V]);
    Result:=B.Vertex(P[V*3],P[V*3+1],P[V*3+2],UV[V*2],UV[V*2+1]);Map[V]:=Result;
    SetLength(SourceMap,(Result+1)*3);
    SourceMap[Result*3]:=V;SourceMap[Result*3+1]:=V;SourceMap[Result*3+2]:=0;
    for L:=0 to 3 do begin B.Joints[Result*4+L]:=Joints[V*4+L];B.Weights[Result*4+L]:=Weights[V*4+L]end;
  end;
  function Edge(A,Z:Integer):Integer;
    var Key:string;L,H,Q,Index,Best,Iteration:Integer;T,Sum,Value,Lo,Hi,M:Single;
    JointIds:array[0..7]of Integer;W:array[0..7]of Single;
  begin
    Key:=IntToStr(Min(A,Z))+':'+IntToStr(Max(A,Z));Index:=Edges.IndexOf(Key);
    if Index>=0 then Exit(PtrInt(Edges.Objects[Index]));
      { Mask is the minimum of curved neck/arm/hem constraints, not a
        plane. Interpolating its endpoint values cut up to 39 mm away
        from the real contour. Solve the continuous zero on this edge. }
      Lo:=0;Hi:=1;
      for Iteration:=1 to 18 do begin
        T:=(Lo+Hi)*0.5;
        M:=GarmentCutMask(Preset,V3(P[A*3]*(1-T)+P[Z*3]*T,
          P[A*3+1]*(1-T)+P[Z*3+1]*T,P[A*3+2]*(1-T)+P[Z*3+2]*T),Frame);
        if(M>=0)=(Mask[A]>=0)then Lo:=T else Hi:=T;
      end;
      T:=(Lo+Hi)*0.5;
    Result:=B.Vertex(P[A*3]*(1-T)+P[Z*3]*T,P[A*3+1]*(1-T)+P[Z*3+1]*T,
      P[A*3+2]*(1-T)+P[Z*3+2]*T,UV[A*2]*(1-T)+UV[Z*2]*T,UV[A*2+1]*(1-T)+UV[Z*2+1]*T);
    SetLength(SourceMap,(Result+1)*3);
    SourceMap[Result*3]:=A;SourceMap[Result*3+1]:=Z;SourceMap[Result*3+2]:=T;
    for L:=0 to 7 do begin
      Q:=A;Value:=1-T;if L>=4 then begin Q:=Z;Value:=T end;
      JointIds[L]:=Round(Joints[Q*4+L mod 4]);W[L]:=Weights[Q*4+L mod 4]*Value;
      for H:=0 to L-1 do if JointIds[H]=JointIds[L]then begin W[H]:=W[H]+W[L];W[L]:=0;Break end;
    end;
    Sum:=0;
    for L:=0 to 3 do begin
      Best:=0;for H:=1 to 7 do if W[H]>W[Best]then Best:=H;
      B.Joints[Result*4+L]:=JointIds[Best];B.Weights[Result*4+L]:=W[Best];Sum:=Sum+W[Best];W[Best]:=0;
    end;
    if Sum>0 then for L:=0 to 3 do B.Weights[Result*4+L]:=B.Weights[Result*4+L]/Sum;
    Edges.AddObject(Key,TObject(PtrInt(Result)));
  end;
begin
  InitGarmentFrame(Doc,Frame);S:=Frame.Scale;
  OutMesh:=TJSONObject.Create;B:=TMeshBuilder.Create;Edges:=TStringList.Create;
  try
    B.Doc:=Doc;B.Mesh:=OutMesh;Edges.Sorted:=True;Prims:=ArrOf(Mesh,'primitives');
    for I:=0 to CountOf(Prims)-1 do begin
      Prim:=ObjAt(Prims,I);Attrs:=ObjOf(Prim,'attributes');SourceMap:=nil;
      P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);N:=Length(P)div 3;
      UV:=WardrobeReadAcc(Doc,IntOf(Attrs,'TEXCOORD_0',-1),C);if Length(UV)<>N*2 then SetLength(UV,N*2);
      Joints:=WardrobeReadAcc(Doc,IntOf(Attrs,'JOINTS_0',-1),C);Weights:=WardrobeReadAcc(Doc,IntOf(Attrs,'WEIGHTS_0',-1),C);
      Indices:=WardrobeReadAcc(Doc,IntOf(Prim,'indices',-1),C);SetLength(Map,N);SetLength(Mask,N);Edges.Clear;
      for J:=0 to N-1 do begin Map[J]:=-1;Mask[J]:=GarmentCutMask(Preset,V3(P[J*3],P[J*3+1],P[J*3+2]),Frame)end;
      for J:=0 to Length(Indices)div 3-1 do begin
        Count:=0;
        for K:=0 to 2 do begin
          A:=Round(Indices[J*3+K]);Z:=Round(Indices[J*3+(K+1)mod 3]);
          if Mask[A]>=0 then begin Poly[Count]:=Vertex(A);Inc(Count)end;
          if(Mask[A]<0)<>(Mask[Z]<0)then begin Poly[Count]:=Edge(A,Z);Inc(Count)end;
        end;
        for K:=1 to Count-2 do if(Poly[0]<>Poly[K])and(Poly[K]<>Poly[K+1])and(Poly[0]<>Poly[K+1])then
          B.Triangle(Poly[0],Poly[K],Poly[K+1]);
      end;
      if Preset='tank_top' then AnchorTail;
      { Turn the actual cut edge into a narrow sewn binding. The strip
        shares skin weights and donor correspondence, so it cannot lag
        behind its panel during arm or trunk motion. }
      if(Preset='crop_top')or(Preset='tank_top')or(Preset='tshirt')or(Preset='sweatshirt')then begin
        BaseIndices:=Length(B.Indices);
        for J:=0 to BaseIndices div 3-1 do for K:=0 to 2 do
          BindEdge(B.Indices[J*3+K],B.Indices[J*3+(K+1)mod 3],B.Indices[J*3+(K+2)mod 3]);
      end;
      if(Length(B.Indices)>0)and(StrOf(ObjOf(Prim,'extras'),'wardrobeSource','')<>'')then begin
        Metadata:=TJSONObject.Create(['wardrobeSource',ObjOf(Prim,'extras').Get('wardrobeSource',''),
          'wardrobeMap',Acc(Doc,SourceMap,3,'VEC3')]);
        B.Finish(IntOf(Prim,'material',0));
        Generated:=ObjAt(ArrOf(OutMesh,'primitives'),CountOf(ArrOf(OutMesh,'primitives'))-1);
        Generated.Add('extras',Metadata);
      end else begin
        HasAnatomicalFit:=(Length(B.Indices)>0)and(ObjOf(Prim,'extras')<>nil)and
          ObjOf(Prim,'extras').Get('wardrobeAnatomicalFit',False);
        B.Finish(IntOf(Prim,'material',0));
        if HasAnatomicalFit then begin
          Generated:=ObjAt(ArrOf(OutMesh,'primitives'),CountOf(ArrOf(OutMesh,'primitives'))-1);
          Generated.Add('extras',TJSONObject.Create(['wardrobeAnatomicalFit',True,
            'wardrobeAnatomicalMap',Acc(Doc,SourceMap,3,'VEC3')]));
        end;
      end;
      B.Points:=nil;B.Normals:=nil;B.UV:=nil;B.Joints:=nil;B.Weights:=nil;B.Indices:=nil;
    end;
    Mesh.Delete('primitives');
    if ArrOf(OutMesh,'primitives')<>nil then Mesh.Add('primitives',ArrOf(OutMesh,'primitives').Clone)
    else Mesh.Add('primitives',TJSONArray.Create);
  finally Edges.Free;B.Free;OutMesh.Free end;
end;

procedure FitSkirtHipSections(const Points:array of TVec3;Scale:Single;var Sections:array of TVec3);
type TSectionFit=record
  Front,Back,Expansion,Spread:Single;
end;
var Bounds:array of TSectionFit;I,Lo,J,Pass:Integer;T,D,Depth,Width:Single;
begin
  for J:=0 to High(Sections)do Sections[J]:=V3(0,0,-0.032*Scale);
  if(Length(Sections)<2)or(Scale<=0)then Exit;
  SetLength(Bounds,Length(Sections));
  for J:=0 to High(Bounds)do begin
    Bounds[J].Front:=-1e30;Bounds[J].Back:=1e30;Bounds[J].Expansion:=1;
  end;
  { Group by height in the pelvis frame. The liner ends in a narrow
    inseam: those few vertices only constrain depth. Fitting an entire
    ellipse to their width as well turns the seam into a rear spike. }
  for Pass:=0 to 1 do begin
    for I:=0 to High(Points)do begin
      if(Points[I].Y<0.725*Scale)or(Points[I].Y>1.025*Scale)then Continue;
      T:=EnsureRange((1.025-Points[I].Y/Scale)/0.30,0.0,1.0)*High(Sections);
      Lo:=Min(High(Sections)-1,Floor(T));
      for J:=Lo to Lo+1 do begin
        if Pass=0 then begin
          Sections[J].X:=Max(Sections[J].X,Abs(Points[I].X));
          Bounds[J].Front:=Max(Bounds[J].Front,Points[I].Z);
          Bounds[J].Back:=Min(Bounds[J].Back,Points[I].Z);
        end else begin
          { Below the pelvis the section spans two legs. The front and
            rear panels bridge the space between them. Expand a rounded
            capsule about that bridge, so the off-axis seat cannot inflate
            the entire side of the skirt. See acSkirtContact. }
          D:=Sqr(Max(0.0,Abs(Points[I].X)-Bounds[J].Spread)/
            (Sections[J].X-Bounds[J].Spread))+Sqr((Points[I].Z-Sections[J].Z)/Sections[J].Y);
          Bounds[J].Expansion:=Max(Bounds[J].Expansion,D);
        end;
      end;
    end;
    if Pass=0 then for J:=0 to High(Sections)do begin
      Width:=WaistBodyX*Scale;Depth:=WaistBodyZ*Scale;
      Bounds[J].Spread:=0.083*Scale*Smooth(0.12,0.68,J/High(Sections));
      if J>0 then begin
        Width:=Max(Width,Sections[J-1].X*0.94);
        Depth:=Max(Depth,Sections[J-1].Y*0.93);
      end;
      { Missing rings between the pelvic lining and the legs inherit a
        tapered support. A zero radius creates a ridge on the previous row. }
      if Bounds[J].Front<Bounds[J].Back then begin
        Sections[J]:=V3(Width,Depth,WaistAxisZ*Scale);
        if J>0 then Sections[J].Z:=Sections[J-1].Z;
        Continue;
      end;
      Sections[J].X:=Max(Width,Sections[J].X);
      Sections[J].Y:=Max(Depth,(Bounds[J].Front-Bounds[J].Back)*0.5);
      Sections[J].Z:=0.5*(Bounds[J].Front+Bounds[J].Back);
    end;
  end;
  for J:=0 to High(Sections)do begin
    D:=Sqrt(Bounds[J].Expansion);
    Sections[J].X:=Bounds[J].Spread+(Sections[J].X-Bounds[J].Spread)*D;
    Sections[J].Y:=Sections[J].Y*D;
    if J>0 then Sections[J].X:=Max(Sections[J].X,Sections[J-1].X-0.004*Scale);
  end;
end;

procedure MeasureSkirtHipSections(Doc:TGlbDoc;Item:TJSONObject;var Sections:array of TVec3);
var Prims:TJSONArray;Prim,Attrs:TJSONObject;P,W,Ids,Indices:TFloats;
  Points:array of TVec3;Seen:array of Boolean;
  I,J,K,V,C,N,Hip,Waist,Count:Integer;
  Scale,Weight:Single;
begin
  { The skirt spans both thighs, but the buttocks are mainly pelvis-bound.
    Fit their separate support from the referenced skin/liner vertices.
    This is asset preparation; no mesh scan or fitting runs per frame. }
  Scale:=WardrobeBindScale(Doc);Count:=0;Points:=nil;
  Hip:=Palette(Doc,'Pelvis');Waist:=Palette(Doc,'Waist');
  N:=IntOf(Doc.NodeObj(Item.Get('node',-1)),'mesh',-1);
  Prims:=ArrOf(ObjAt(ArrOf(Doc.Root,'meshes'),N),'primitives');
  for I:=0 to CountOf(Prims)-1 do begin
    if I=Item.Get('skirtPrimitive',-1)then Continue;
    Prim:=ObjAt(Prims,I);Attrs:=ObjOf(Prim,'attributes');
    P:=WardrobeReadAcc(Doc,IntOf(Attrs,'POSITION',-1),C);N:=Length(P)div 3;
    W:=WardrobeReadAcc(Doc,IntOf(Attrs,'WEIGHTS_0',-1),C);
    Ids:=WardrobeReadAcc(Doc,IntOf(Attrs,'JOINTS_0',-1),C);
    if(Length(W)<>N*4)or(Length(Ids)<>N*4)then Continue;
    Indices:=WardrobeReadAcc(Doc,IntOf(Prim,'indices',-1),C);
    SetLength(Seen,N);if N>0 then FillChar(Seen[0],N*SizeOf(Boolean),0);
    for J:=0 to High(Indices)do begin
      V:=Round(Indices[J]);if(V<0)or(V>=N)then Continue;
      if Seen[V]then Continue;Seen[V]:=True;
      if(P[V*3+1]<0.725*Scale)or(P[V*3+1]>1.025*Scale)then Continue;
      Weight:=0;
      for K:=0 to 3 do if(Round(Ids[V*4+K])=Hip)or(Round(Ids[V*4+K])=Waist)then
        Weight:=Weight+W[V*4+K];
      if Weight<0.45 then Continue;
      if Count=Length(Points)then SetLength(Points,Max(256,Count*2));
      Points[Count]:=V3(P[V*3],P[V*3+1],P[V*3+2]);Inc(Count);
    end;
  end;
  SetLength(Points,Count);FitSkirtHipSections(Points,Scale,Sections);
end;

procedure BuildShortSkirt(Doc:TGlbDoc;Mesh:TJSONObject;Material:Integer);
const Columns=48;Rows=20;
var B:TMeshBuilder;I,J,K:Integer;S,T,Y,A,RX,RZ,CZ,Fold,Waist,Turn:Single;
begin
  S:=WardrobeBindScale(Doc);B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    B.Joint:=Palette(Doc,'Pelvis');B.SecondJoint:=Palette(Doc,'Waist');
    for I:=0 to Rows do for J:=0 to Columns do begin
      { Concentrate rows at the sewn waistband and turned hem. Both are
        part of this surface with the same skin weights and cloth motion. }
      if I<=2 then T:=0 else if I=3 then T:=0.039
      else T:=0.075+0.925*Min(I-4,Rows-6)/(Rows-6);
      Turn:=0;if I=Rows-1 then Turn:=-0.0017 else if I=Rows then Turn:=0.0043;
      Y:=1.025-0.30*T+Turn;A:=2*Pi*(J mod Columns)/Columns;
      Waist:=1-Smooth(0.035,0.56,T);
      RX:=0.186+(WaistBodyX+WaistEase-0.186)*Waist+0.026*Sqr(T);
      RZ:=0.123+(WaistBodyZ+WaistEase-0.123)*Waist+0.027*Sqr(T);
      CZ:=WaistAxisZ-0.008*Sin(Pi*T)*Smooth(0.06,0.23,T);
      { The grain drops from the hip. Leave a few unequal broad folds
        along the bias and a little more length over the back panel. }
      Fold:=Smooth(0.23,1.0,T)*(0.0127*Sin(6*A+0.9*T+0.4*Sin(3*A))+
        0.0071*Sin(9*A-0.45*T)+0.0048*Sin(4*A-0.7*T));
      Fold:=Fold+0.0016*Sin(5*A+T*16)*Exp(-Sqr((T-0.32)/0.17));
      Y:=Y+Smooth(0.38,1.0,T)*(0.0020+0.0045*Cos(A)-0.003*Cos(4*A-0.28)+0.0021*Sin(7*A));
      if I=0 then begin Fold:=-0.0115;Y:=Y-0.0045 end;
      if I=1 then begin Fold:=-0.003;Y:=Y+0.0015 end;
      if I=3 then Fold:=Fold+0.0011;
      { Turn under the hem without bringing the inner edge back through
        the face of the cloth. Encode the return in the last two UV rows. }
      if I=Rows-1 then Fold:=Fold-0.0028 else if I=Rows then Fold:=Fold-0.005;
      B.Mix:=0.82*(1-Smooth(0,0.42,T));
      B.Vertex((RX+Fold)*S*Sin(A),Y*S,(CZ+(RZ+Fold)*Cos(A))*S,J/Columns,T+0.01*Max(0,I-Rows+2));
    end;
    for I:=0 to Rows-1 do for J:=0 to Columns-1 do begin
      K:=I*(Columns+1)+J;B.Quad(K,K+Columns+1,K+Columns+2,K+1);
    end;
    B.Finish(Material);
  finally B.Free end;
end;

{ The seam follows the cut from the fitted seat over the knee to the
  shoe. Both the generated panels and the material need this same line. }
function LegPanelAxis(const Frame:TGarmentFrame;Side:Integer;Y:Single;LongLeg:Boolean):TVec3;
var Scale,KneeY,T:Single;EndPoint:TVec3;
begin
  Scale:=Frame.Scale;KneeY:=Frame.Knee[Side].Y/Scale;
  if Y<KneeY then EndPoint:=Frame.Ankle[Side] else EndPoint:=Frame.Hip[Side];
  T:=EnsureRange(Abs(Y-KneeY)/Max(0.01,Abs(EndPoint.Y/Scale-KneeY)),0.0,1.0);
  Result:=V3Scale(V3Add(Frame.Knee[Side],V3Scale(V3Sub(EndPoint,Frame.Knee[Side]),T)),1/Scale);
  { Keep the centre line close to the femur. A forward bend in the
    pattern is amplified by skinning, especially on the advancing leg. }
  if LongLeg then begin
    Result.Z:=Result.Z-0.016*Smooth(0.125,0.287,Y)*(1-Smooth(KneeY-0.152,KneeY+0.038,Y));
    Result.Z:=Result.Z+0.0031*Exp(-Sqr((Y-KneeY-0.002)/0.051));
    Result.Z:=Result.Z+(-0.020+0.001*Smooth(0.847,0.999,Y)-Result.Z)*Smooth(KneeY,0.786,Y);
    Exit;
  end;
  Result.Z:=Result.Z-0.019*Smooth(0.125,0.287,Y)*(1-Smooth(KneeY-0.085,KneeY+0.030,Y))
    +0.018*Smooth(KneeY,KneeY+0.153,Y);
  Result.Z:=Result.Z+(0.002-0.023*Smooth(0.702,0.904,Y)+
    0.002*Smooth(0.847,0.999,Y)-Result.Z)*Smooth(0.655,0.798,Y);
end;

procedure BuildLegPanels(Doc:TGlbDoc;Mesh:TJSONObject;Material:Integer;Shorts,Liner:Boolean;const Footwear:string);
const Cols=32;SeatRow=36;BeltRow=SeatRow+9;Rows=BeltRow+2;
var B:TMeshBuilder;Frame:TGarmentFrame;Side,I,J,K,N,Hip,Waist,Thigh,Calf:Integer;
  S,A,Y,X,Z,CX,CZ,RX,RZ,Blend,SignX,Fold,KneeMix,HipMix,WaistMix:Single;
  Edge,Inner,Roundness,Alpha,Slant,Cuff,WaistFit,Slack:Single;FirstRow:Integer;
  SeatY,HemY,Curve,Front,Turn,KneeY,Span,Seat,Inside,Toe,HemLift,FootMix,Rise,CrossLeg:Single;
  C:TVec3;OuterShorts,Tucked:Boolean;
begin
  InitGarmentFrame(Doc,Frame);S:=Frame.Scale;
  OuterShorts:=Shorts and not Liner;
  Tucked:=(not Shorts) and (Footwear='boots');
  Hip:=Palette(Doc,'Pelvis');Waist:=Palette(Doc,'Waist');
  B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    { Allow room for the tongue of a lace-up shoe. A low loafer takes
      a gentler break. The return tucks inside both openings. }
    Rise:=0.033;
    if Footwear='loafers'then Rise:=0.008;
    FirstRow:=-2;
    if Shorts then FirstRow:=SeatRow-6;
    if Shorts then SeatY:=0.820 else SeatY:=0.798;
    HemY:=ShortsHem;
    if Liner then HemY:=LinerHem;
    { Two leg panels meet along a continuous curved crotch seam. Their
      shared seam positions AND weights are identical. No bib pad, sock
      rim, skin caps or corrective topology remains in the garment. }
    for Side:=0 to 1 do begin
      SignX:=1;if Side=0 then SignX:=-1;
      Thigh:=Frame.ThighJoint[Side];Calf:=Frame.CalfJoint[Side];
      KneeY:=Frame.Knee[Side].Y/S;
      N:=Length(B.Points)div 3;
      for I:=FirstRow to Rows do for J:=0 to Cols do begin
        { Horizontal rows run from the inseam round the outside of each leg.
          Up to SeatRow these are complete rings. Above it the front and back
          open into two arcs with a common seam at X=0. This keeps the fabric
          continuous over the hips, without a diagonal crease up the thigh. }
        Cuff:=0;Turn:=0;HemLift:=0;
        if I>=SeatRow then begin
          Y:=SeatY+(1.004-SeatY)*(Min(I,BeltRow)-SeatRow)/(BeltRow-SeatRow);
          if I=BeltRow+1 then begin Y:=1.0055;Turn:=0.0030 end;
          if I=BeltRow+2 then begin Y:=0.9995;Turn:=0.0115 end;
        end
        else if Shorts then begin
          case SeatRow-I of
            6:begin
              if Liner then begin Y:=HemY+0.007;Cuff:=-0.0038 end
              else begin Y:=HemY+0.009;Cuff:=-0.011 end;
            end;
            5:begin Y:=HemY;if Liner then Cuff:=-0.0012 else Cuff:=0.0006 end;
            4:begin Y:=HemY+0.002;Cuff:= 0.0011 end;
            else Y:=HemY+(SeatY-HemY)*(I-SeatRow+4)*0.25;
          end;
        end else begin
          { Spend rows on the cuff return and the knee arc. Keep the
            long, lightly curved calf and thigh panels inexpensive. }
          if Tucked and (I<=15) then begin
            { The collar starts above the ankle joint and moves with the
              calf. Leave the trouser hem inside the padded shaft and
              release the fabric into two shallow folds above it. }
            case I of
              -2:begin Y:=0.205;Cuff:=-0.011 end;
              -1:begin Y:=0.194;Cuff:=-0.006 end;
              0..5:Y:=0.195+I*0.010;
              else Y:=0.245+(KneeY-0.354)*(I-5)/10;
            end;
          end else case I of
            -2:begin Y:=0.071;Cuff:=-0.036 end;
            -1:begin Y:=0.149;Cuff:=-0.025 end;
            0:begin Y:=0.107;Cuff:=-0.0075 end;
            1:begin Y:=0.102;Cuff:=-0.0023 end;
            2:begin Y:=0.104;Cuff:= 0.0007 end;
            3..15:Y:=0.117+(KneeY-0.226)*(I-3)/12;
            16..27:Y:=KneeY+0.109*(I-21)/6;
            else Y:=KneeY+0.109+(SeatY-KneeY-0.109)*(I-27)/(SeatRow-27);
          end;
          { The hem rides higher over the instep and hangs down over the
            heel. Keep the two vertices at the inseam coincident. }
          if (not Tucked)and(I>=0)and(Y<0.260)then begin
            Toe:=Cos(-Pi/2+2*Pi*(J mod Cols)/Cols);
            HemLift:=(0.007*Toe+Rise*Smooth(-0.02,0.90,Toe))*(1-Smooth(0.120,0.260,Y));
            Y:=Y+HemLift;
          end;
        end;
        { Keep the front of the exposed shorts continuous from cuff
          to seat. As the thigh gets deeper, move its centre back.
          Extending the lining axis here would push the cuff forward. }
        WaistFit:=Smooth(0.847,0.999,Y);
        if OuterShorts then begin
          Seat:=Smooth(ShortsHem,0.864,Y);
          Edge:=0.190+0.002*Seat;
          Span:=0.090+0.015*Seat;
          CZ:=0.003-0.012*Seat-0.010*WaistFit;
          Inner:=0.020*(1-Smooth(0.748,SeatY,Y));
          Roundness:=Smooth(SeatY,0.961,Y);
        end else if Liner then begin
          RX:=0.050+0.009*(1-Smooth(0.126,0.191,Y-HemLift))+0.010*Smooth(0.185,0.368,Y)+0.022*Smooth(KneeY-0.025,0.772,Y);
          RZ:=0.052+0.022*(1-Smooth(0.112,0.218,Y-HemLift))+0.010*Smooth(0.185,0.355,Y)+0.031*Smooth(KneeY-0.042,0.754,Y);
          Blend:=Smooth(0.655,0.798,Y);
          Seat:=Smooth(0.759,0.897,Y);
          Edge:=0.185+0.002*Seat;
          Span:=0.085+0.019*Seat;
          Inner:=0.016*(1-Smooth(0.760,SeatY,Y));
          Roundness:=Smooth(SeatY,0.919,Y);
        end else begin
          RX:=0.052+0.009*(1-Smooth(0.126,0.191,Y-HemLift))+0.010*Smooth(0.185,0.368,Y)+0.011*Smooth(KneeY-0.015,0.81,Y);
          RZ:=0.054+0.020*(1-Smooth(0.112,0.218,Y-HemLift))+0.011*Smooth(0.185,0.355,Y)+0.031*Smooth(KneeY-0.055,0.823,Y);
          RZ:=RZ+0.0028*Exp(-Sqr((Y-KneeY-0.002)/0.045));
          Blend:=Smooth(0.553,SeatY,Y);
          Edge:=0.174+0.013*Smooth(0.504,0.865,Y);
          Span:=0.084+0.023*Smooth(0.666,0.964,Y);
          Inner:=0.020*(1-Smooth(0.583,SeatY,Y));
          Roundness:=Smooth(SeatY,0.960,Y);
        end;
        Edge:=Edge+(WaistBodyX+WaistEase-Edge)*WaistFit-Turn;
        if Liner then Edge:=Edge-0.009*WaistFit;
        if OuterShorts then begin
          CX:=0.5*(Edge+Inner)*(1-Roundness);
          RX:=Edge-CX;
          RZ:=Span+(WaistBodyZ+WaistEase-Span)*WaistFit-Turn;
        end else begin
          C:=LegPanelAxis(Frame,Side,Y,not Shorts);
          CX:=Abs(C.X);CZ:=C.Z;
          CX:=CX+(0.5*(Edge+Inner)*(1-Roundness)-CX)*Blend;
          if not Shorts then RX:=RX+(Edge-CX-RX)*Smooth(KneeY-0.123,KneeY+0.052,Y)
          else RX:=RX+(Edge-CX-RX)*Blend;
          RZ:=RZ+(Span+(WaistBodyZ+WaistEase-Span)*WaistFit-Turn-RZ)*Blend;
          if Tucked and (Y<0.280) then begin
            Toe:=1-Smooth(0.218,0.280,Y);
            RX:=RX+(0.0445-RX)*Toe;RZ:=RZ+(0.0460-RZ)*Toe;
          end;
        end;
        { The opaque lining is a fitted undershort. Its waistband sits
          below the skirt and its front follows the thigh without the
          extra room of the outer shorts. }
        if Liner then begin
          RZ:=RZ-0.009*WaistFit;
          CZ:=CZ-0.007*(1-WaistFit);
        end;
        { A section through the joined seat ends exactly on the centre
          plane. Keep both seam copies identical, including their weights.
          The first and last column on the leg differ only in UV. }
        if I<=SeatRow then Alpha:=Pi/2
        else Alpha:=ArcSin(EnsureRange(CX/RX,0.0,1.0));
        A:=(Pi+2*Alpha)*J/Cols-Alpha;
        if (I<=SeatRow)and(J=Cols) then A:=-Alpha;
        X:=CX+RX*Sin(A);
        { At the end of the inseam the two tangent rings meet. Leave
          space on both sides of their common vertex for thigh expansion
          on broad builds. Keep the centre vertex welded. }
        if OuterShorts and (I=SeatRow) then
          X:=X+0.0038*(1-Smooth(0.002,0.024,X));
        if (I>=SeatRow)and((J=0)or(J=Cols))then X:=0;
        Slant:=Sin(A)+Side*0.8;
        Fold:=0;
        if not Shorts and (I<SeatRow) then begin
          Fold:=0.0021*Sin((Y-0.115)*81+1.1*Slant)*Exp(-Sqr((Y-0.19)/0.095));
          Fold:=Fold+0.0020*Sin(4*A+4.0*Y+0.6*Side)*Exp(-Sqr((Y-0.36)/0.22));
        end;
        { Small extra length in the front panel drapes towards the inner
          seam. It is cut into the cloth, so animated folds stay attached. }
        Slack:=Smooth(0.012,0.066,X)*Smooth(0.69,0.78,Y)*(1-Smooth(0.864,0.964,Y));
        if not Shorts then Slack:=Slack*0.32
        else if OuterShorts then Slack:=Slack*0.44;
        if Tucked and (Y<0.330) then begin
          Fold:=Fold*Smooth(0.224,0.287,Y);
          Fold:=Fold+0.0031*Sin((Y-0.238)*139+1.6*Slant)*Exp(-Sqr((Y-0.269)/0.029));
        end;
        Fold:=Fold+Cuff+Slack*(0.0024*Sin(5*A+Slant+9*Y)+0.0017*Sin(8*A-15*Y));
        { The front panels span the fly rather than following two cylindrical
          thigh surfaces to the centre. The lining remains close to the body. }
        Curve:=0;
        if not Liner then Curve:=(0.16+0.20*Smooth(-0.15,0.60,Cos(A)))*
          Smooth(0.66,0.764,Y)*(1-Smooth(SeatY+0.015,0.917,Y))*(1-0.8*Smooth(0.093,0.179,X));
        if not Shorts then
          Curve:=Curve+(0.068+0.21*Smooth(-0.15,0.6,Cos(A)))*Smooth(SeatY,0.898,Y)*(1-Smooth(0.91,1.00,Y));
        if OuterShorts then
          Curve:=Curve+(0.028+0.115*Smooth(-0.15,0.6,Cos(A)))*Smooth(SeatY,0.890,Y)*(1-Smooth(0.91,1.00,Y));
        Front:=Cos(A)*(1+Curve*Sqr(Sin(A)));
        X:=SignX*(X+Sin(A)*Fold);Z:=CZ+(RZ+Fold)*Front;
        if (I<=SeatRow)and((J=0)or(J=Cols)) then Z:=CZ;
        if (I>=SeatRow)and((J=0)or(J=Cols)) then begin
          { Use the same signed meridian on both sides. Even a tiny
            residual fold here splits the normal weld in the exported GLB. }
          X:=0;
          Front:=Cos(Alpha)*(1+Curve*Sqr(Sin(Alpha)));
          if J=Cols then Front:=-Front;
          Z:=CZ+RZ*Front;
          if I=SeatRow then Z:=CZ;
        end;
        K:=B.Vertex(X*S,Y*S,Z*S,(Pi+2*Alpha)*J/Cols*0.074,Y-HemLift);
        { Spread compression over a longer panel behind the knee. A
          narrow joint transition there lets the cloth turn inside out
          in a seated pose. Keep both seam copies welded through the bend. }
        if Shorts then Span:=0.167-0.041*Smooth(-0.84,0.18,Cos(A))
        else Span:=0.202-0.134*Smooth(-0.88,0.10,Cos(A));
        KneeMix:=Smooth(KneeY-Span,KneeY+Span,Y);
        if (not Shorts)and(Span>0.087)and(Abs(Y-KneeY)<Span)then begin
          { Flatten the steep middle of the smoothstep on the back panel.
            Its linear middle joins quadratic ends with matching slopes. }
          Inner:=Abs(Y-KneeY)/Span;
          if Inner<0.66 then Blend:=Inner/1.66
          else Blend:=0.5-Sqr(1-Inner)/(2*0.34*1.66);
          if Y<KneeY then Blend:=-Blend;
          KneeMix:=KneeMix+(0.5+Blend-KneeMix)*Smooth(0.087,0.171,Span);
        end;
        CrossLeg:=0;
        { The inner seam borrows the calf weight slot. Only start sharing
          after the very last calf influence, even behind a bent knee. }
        if Shorts then Inside:=(1-Smooth(0.0,0.091,Abs(X)))*Smooth(0.755,SeatY,Y)
        else Inside:=(1-Smooth(0.0,0.082,Abs(X)))*Smooth(KneeY+Max(0.167,Span),SeatY,Y);
        if Liner then begin
          HipMix:=Smooth(0.708,0.917,Y);
          HipMix:=HipMix+(1-HipMix)*Inside;
        end else begin
          { Bring the inseam into the pelvis first. Keep the outer and
            front panels bound to the femur up to the hip crease so an
            advancing leg cannot acquire a second bend midway up. }
          if Shorts then HipMix:=Smooth(0.684+0.099*Smooth(0.004,0.109,Abs(X)),0.991,Y)
          else HipMix:=Smooth(0.649+0.127*Smooth(0.006,0.102,Abs(X)),0.996,Y);
          { Join the two moving front panels before they reach the belt.
            Pinning their common edge to the pelvis alone pulls a deep
            crease between the thighs when a person sits. }
          HipMix:=HipMix+0.25*(1-HipMix)*Inside;
          CrossLeg:=0.5*Inside;
        end;
        if I>=BeltRow then HipMix:=1;
        WaistMix:=0.82*Smooth(0.894,1.004,Y);
        if OuterShorts then
          WaistMix:=WaistMix+(0.82*Smooth(0.848,1.004,Y)-WaistMix)*Smooth(-0.062,0.052,Z);
        B.Joints[K*4]:=Calf;B.Joints[K*4+1]:=Thigh;B.Joints[K*4+2]:=Hip;B.Joints[K*4+3]:=Waist;
        B.Weights[K*4]:=(1-KneeMix)*(1-HipMix);
        B.Weights[K*4+1]:=KneeMix*(1-HipMix);
        B.Weights[K*4+2]:=HipMix*(1-WaistMix);B.Weights[K*4+3]:=HipMix*WaistMix;
        if CrossLeg>0 then begin
          B.Joints[K*4]:=Frame.ThighJoint[1-Side];
          B.Weights[K*4]:=CrossLeg*(1-HipMix);
          B.Weights[K*4+1]:=(1-CrossLeg)*(1-HipMix);
        end;
        if not Tucked and (Y-HemLift<0.200) then begin
          { Share the hem with the shoe as the heel lifts. In this part
            of the calf the thigh, pelvis and waist weights are zero. }
          FootMix:=0.90*(1-Smooth(0.120,0.200,Y-HemLift));
          B.Joints[K*4+1]:=Frame.FootJoint[Side];
          B.Weights[K*4]:=1-FootMix;B.Weights[K*4+1]:=FootMix;
        end;
      end;
      for I:=0 to Rows-FirstRow-1 do for J:=0 to Cols-1 do begin
        K:=N+I*(Cols+1)+J;
        if Side=1 then B.Quad(K,K+1,K+Cols+2,K+Cols+1)
        else B.Quad(K+Cols+1,K+Cols+2,K+1,K);
      end;
    end;
    B.Finish(Material);
  finally B.Free end;
end;

function OuterwearHemLength(const Preset:string):Single;
begin
  Result:=OuterwearPattern(Preset).HemLength;
end;

procedure AddOuterwearPanels(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject;Material:Integer);
const
  Columns=36;
  { Outer welt, rounded fold, underside and a hidden lining return.
    Reuse the last rows of the existing grid. }
  WeltT:array[15..20]of Single=(0.89,0.96,0.983,1.0,0.995,0.745);
  WeltInset:array[15..20]of Single=(0.000,0.001,0.001,0.003,0.008,0.080);
var B:TMeshBuilder;I,J,K,Side,N,Waist,Rows,TopStart,TopCount,Column,TopColumn,C,V:Integer;
  S,T,A,RX,RZ,CZ,Y,E,Fold,LengthY,Slack,FrontVent,BackVent,NextLower:Single;
  Inset:Single;
  LongHem:Boolean;Pattern:TOuterwearPattern;
  Angles,Points:TFloats;Prims:TJSONArray;
  procedure AddAngle(Value:Single);
  var I,J:Integer;
  begin
    I:=0;while(I<Length(Angles))and(Angles[I]<Value-1e-5)do Inc(I);
    if(I<Length(Angles))and(Abs(Angles[I]-Value)<1e-5)then Exit;
    SetLength(Angles,Length(Angles)+1);
    for J:=High(Angles)downto I+1 do Angles[J]:=Angles[J-1];Angles[I]:=Value;
  end;
  procedure SewTriangle(A,B0,C0:Integer);
  begin if Side=0 then B.Triangle(A,B0,C0)else B.Triangle(C0,B0,A)end;
begin
  S:=WardrobeBindScale(Doc);B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    Pattern:=OuterwearPattern(Preset);LengthY:=Pattern.HemLength;Slack:=Pattern.Slack;
    LongHem:=Pattern.LongHem;Rows:=20;if LongHem then Rows:=30;
    B.Joint:=Palette(Doc,'Pelvis');Waist:=Palette(Doc,'Waist');
    { The hem is attached at its waist, not to individual thighs. A persistent
      cloth cage supplies drape/inertia; the render shader handles leg contact. }
    for Side:=0 to 1 do begin
      { Match all vertices of the clipped upper boundary, then stitch to
        the regular skirt grid. Only this first band needs extra vertices. }
      Angles:=nil;AddAngle(0);AddAngle(Pi);
      OuterwearSection(Slack,1.10,RX,RZ,CZ);Prims:=ArrOf(Mesh,'primitives');
      for I:=0 to CountOf(Prims)-1 do begin
        Points:=WardrobeReadAcc(Doc,IntOf(ObjOf(ObjAt(Prims,I),'attributes'),'POSITION',-1),C);
        for V:=0 to Length(Points)div 3-1 do
          if(Abs(Points[V*3+1]/S-1.10)<1e-5)and
            (((Side=0)and(Points[V*3]>=-1e-7))or((Side=1)and(Points[V*3]<=1e-7)))then
              AddAngle(Abs(ArcTan2(Points[V*3]/(RX*S),(Points[V*3+2]/S-CZ)/RZ)));
      end;
      TopStart:=Length(B.Points)div 3;TopCount:=Length(Angles);
      B.SecondJoint:=Waist;
      B.Mix:=0.42;
      for J:=0 to High(Angles)do begin
        A:=Angles[J];if Side=1 then A:=-A;
        B.Vertex(RX*S*Sin(A),1.10*S,CZ*S+RZ*S*Cos(A),Angles[J]/Pi,0);
      end;
      N:=Length(B.Points)div 3;
      for I:=1 to Rows do for J:=0 to Columns do begin
        { Spend rows around the hip/thigh contact, not on the nearly flat
          free hem. This removes large facets at a raised knee. }
        Inset:=0;
        if Pattern.Banded then begin
          if I<Low(WeltT) then T:=0.84*I/(Low(WeltT)-1)
          else begin T:=WeltT[I];Inset:=WeltInset[I] end;
        end else if LongHem then begin
          if I<=12 then T:=0.55*I/12 else T:=0.55+0.45*(I-12)/(Rows-12);
        end else T:=I/Rows;
        OuterwearOpening(T,LongHem,FrontVent,BackVent);
        A:=FrontVent+(Pi-FrontVent-BackVent)*J/Columns;
        if Side=1 then A:=-A;
        { Hip ease narrows towards the hem, matching the physical cage.
          Walking opens the panels through contact, not a permanent flare. }
        Y:=1.10-LengthY*T;
        OuterwearSection(Slack,Y,RX,RZ,CZ,Pattern.Banded);
        RX:=(RX-Inset)*S;RZ:=(RZ-0.68*Inset)*S;
        E:=OuterwearSectionExponent(Y);
        Fold:=S*0.0025*T*Sin(A*8+T*1.8);
        B.Mix:=0.42*(1-Smooth(0.0,0.09,LengthY*T));
        K:=B.Vertex((RX+Fold)*Sign(Sin(A))*Power(Abs(Sin(A)),E),S*Y,
          CZ*S+(RZ+Fold)*Sign(Cos(A))*Power(Abs(Cos(A)),E),J/Columns,T);
      end;
      T:=1/Rows;if LongHem then T:=0.55/12;
      if Pattern.Banded then T:=0.84/(Low(WeltT)-1);
      OuterwearOpening(T,LongHem,FrontVent,BackVent);TopColumn:=0;Column:=0;
      while(TopColumn<TopCount-1)or(Column<Columns)do begin
        NextLower:=FrontVent+(Pi-FrontVent-BackVent)*(Column+1)/Columns;
        if(TopColumn<TopCount-1)and((Column=Columns)or(Angles[TopColumn+1]<=NextLower))then begin
          SewTriangle(TopStart+TopColumn,N+Column,TopStart+TopColumn+1);Inc(TopColumn);
        end else begin
          SewTriangle(TopStart+TopColumn,N+Column,N+Column+1);Inc(Column);
        end;
      end;
      for I:=1 to Rows-1 do for J:=0 to Columns-1 do begin
        K:=N+(I-1)*(Columns+1)+J;
        if Side=0 then B.Quad(K,K+Columns+1,K+Columns+2,K+1)
        else B.Quad(K+1,K+Columns+2,K+Columns+1,K);
      end;
    end;
    B.Finish(Material);
  finally B.Free end;
end;
procedure TMeshBuilder.Triangle(A,B,C:Integer);
var N,I,K:Integer;X,Y,Z,UX,UY,UZ,VX,VY,VZ:Single;
begin
  N:=Length(Indices);SetLength(Indices,N+3);Indices[N]:=A;Indices[N+1]:=B;Indices[N+2]:=C;
  UX:=Points[B*3]-Points[A*3];UY:=Points[B*3+1]-Points[A*3+1];UZ:=Points[B*3+2]-Points[A*3+2];
  VX:=Points[C*3]-Points[A*3];VY:=Points[C*3+1]-Points[A*3+1];VZ:=Points[C*3+2]-Points[A*3+2];
  X:=UY*VZ-UZ*VY;Y:=UZ*VX-UX*VZ;Z:=UX*VY-UY*VX;
  for I:=N to N+2 do begin K:=Indices[I]*3;Normals[K]:=Normals[K]+X;Normals[K+1]:=Normals[K+1]+Y;Normals[K+2]:=Normals[K+2]+Z end;
end;
procedure TMeshBuilder.Quad(A,B,C,D:Integer);
begin Triangle(A,B,C);Triangle(A,C,D) end;
procedure TMeshBuilder.Lathe(CX,CZ:Single;const Ys,RX,RZ:array of Single;Segments:Integer);
var I,J,N,A:Integer;Theta:Single;
begin
  N:=Length(Points) div 3;
  for I:=0 to High(Ys) do for J:=0 to Segments-1 do begin
    Theta:=2*Pi*J/Segments;
    Vertex(CX+RX[I]*Cos(Theta),Ys[I],CZ+RZ[I]*Sin(Theta),J/Segments,I/High(Ys));
  end;
  for I:=0 to High(Ys)-1 do for J:=0 to Segments-1 do begin
    A:=N+I*Segments;Quad(A+J,A+Segments+J,A+Segments+(J+1) mod Segments,A+(J+1) mod Segments);
  end;
end;
procedure TMeshBuilder.Box(X,Y,Z,DX,DY,DZ:Single);
const Faces:array[0..5,0..3] of Integer=((0,2,3,1),(4,5,7,6),(0,1,5,4),(2,6,7,3),(0,4,6,2),(1,3,7,5));
var I,J,N,K:Integer;
begin
  for I:=0 to 5 do begin
    N:=Length(Points) div 3;
    for J:=0 to 3 do begin K:=Faces[I,J];Vertex(X+((K and 1)-0.5)*DX,Y+(((K shr 1) and 1)-0.5)*DY,Z+(((K shr 2) and 1)-0.5)*DZ,J mod 2,J div 2) end;
    Quad(N,N+1,N+2,N+3);
  end;
end;
procedure TMeshBuilder.Cord(const A,Z:TVec3;Radius:Single;Sides:Integer);
var N,I,J:Integer;D,U,V,P:TVec3;L,Angle:Single;
begin
  D:=V3Sub(Z,A);L:=Sqrt(Sqr(D.X)+Sqr(D.Y)+Sqr(D.Z));if L<1e-6 then Exit;
  D:=V3Scale(D,1/L);U:=V3(-D.Z,0,D.X);
  L:=Sqrt(Sqr(U.X)+Sqr(U.Z));if L<1e-6 then U:=V3(1,0,0)else U:=V3Scale(U,1/L);
  V:=V3(D.Y*U.Z-D.Z*U.Y,D.Z*U.X-D.X*U.Z,D.X*U.Y-D.Y*U.X);
  N:=Length(Points)div 3;
  for J:=0 to 1 do for I:=0 to Sides-1 do begin
    Angle:=2*Pi*I/Sides;P:=V3Add(A,V3Scale(V3Sub(Z,A),J));
    P:=V3Add(P,V3Add(V3Scale(U,Radius*Cos(Angle)),V3Scale(V,Radius*0.65*Sin(Angle))));
    Vertex(P.X,P.Y,P.Z,I/Sides,J);
  end;
  for I:=0 to Sides-1 do Quad(N+I,N+(I+1)mod Sides,N+Sides+(I+1)mod Sides,N+Sides+I);
end;

procedure TMeshBuilder.Finish(Material:Integer);
var I,J:Integer;L:Single;A,P:TJSONObject;Idx:TFloats;
begin
  if Length(Indices)=0 then Exit;
  for I:=0 to Length(Points) div 3-1 do begin
    L:=Sqrt(Sqr(Normals[I*3])+Sqr(Normals[I*3+1])+Sqr(Normals[I*3+2]));
    for J:=0 to 2 do Normals[I*3+J]:=Normals[I*3+J]/Max(L,1e-10);
  end;
  A:=TJSONObject.Create;P:=TJSONObject.Create(['attributes',A,'material',Material]);
  A.Add('POSITION',Acc(Doc,Points,3,'VEC3'));A.Add('NORMAL',Acc(Doc,Normals,3,'VEC3'));
  A.Add('TEXCOORD_0',Acc(Doc,UV,2,'VEC2'));A.Add('JOINTS_0',Acc(Doc,Joints,4,'VEC4',True));
  A.Add('WEIGHTS_0',Acc(Doc,Weights,4,'VEC4'));SetLength(Idx,Length(Indices));
  for I:=0 to High(Indices) do Idx[I]:=Indices[I];
  P.Add('indices',Acc(Doc,Idx,1,'SCALAR',True));EnsureArray(Mesh,'primitives').Add(P);
  Points:=nil;Normals:=nil;UV:=nil;Joints:=nil;Weights:=nil;Indices:=nil;
end;
{$I AvatarWalkingShoes.inc}
{$I AvatarHikingBoots.inc}
{ Follow the head scan above the ears. One horizontal section is enough
  for a folded knit band. Measure it once when authoring the garment. }
procedure BuildKnitCap(B:TMeshBuilder;const Head:TVec3;Scale:Single;MaterialIndex:Integer);
const
  Segments=56;
  FoldRows=8;
  CrownRows=11;
  CentreZ=0.038;
  SectionY=0.085;
  BandY:array[0..FoldRows-1]of Single=(0.010,0.002,0,0.002,0.008,0.034,0.040,0.042);
  BandR:array[0..FoldRows-1]of Single=(-0.010,-0.002,0.004,0.010,0.012,0.012,0.010,0.007);
var
  Radius,Measured:array[0..Segments-1]of Single;
  DX,DZ:array[0..Segments-1]of Single;
  I,J,K,Last,Pole:Integer;
  Angle,C,S,A,H,R,Lower,Upper,F,Curve,Notch,Back,Fit,Shift,U,V:Single;

  procedure MeasureScalp;
  var Meshes,Prims:TJSONArray;Prim:TJSONObject;Positions,Tri:TFloats;
      M,N,Q,First,Second,L,Channels,Step:Integer;
      X0,X1,Z0,Z1,Y0,Y1,T,D,Across,VX,VZ:Single;
      Found:Boolean;
  begin
    Meshes:=ArrOf(B.Doc.Root,'meshes');
    for M:=0 to CountOf(Meshes)-1 do begin
      if Pos('head_neck',LowerCase(StrOf(ObjAt(Meshes,M),'name','')))<>1 then Continue;
      Prims:=ArrOf(ObjAt(Meshes,M),'primitives');
      for N:=0 to CountOf(Prims)-1 do begin
        Prim:=ObjAt(Prims,N);
        Positions:=WardrobeReadAcc(B.Doc,IntOf(ObjOf(Prim,'attributes'),'POSITION',-1),Channels);
        if Channels<>3 then Continue;
        Tri:=WardrobeReadAcc(B.Doc,IntOf(Prim,'indices',-1),Channels);
        if Channels<>1 then Continue;
        X0:=0;Z0:=0;
        for Q:=0 to Length(Tri)div 3-1 do begin
          Found:=False;
          for L:=0 to 2 do begin
            if not ((Tri[3*Q+L]>=0) and (Tri[3*Q+L]<Length(Positions) div 3) and
              (Tri[3*Q+(L+1)mod 3]>=0) and (Tri[3*Q+(L+1)mod 3]<Length(Positions) div 3)) then Break;
            First:=3*Round(Tri[3*Q+L]);
            Second:=3*Round(Tri[3*Q+(L+1)mod 3]);
            Y0:=(Positions[First+1]-Head.Y)/Scale-SectionY;
            Y1:=(Positions[Second+1]-Head.Y)/Scale-SectionY;
            if (Y0<0)=(Y1<0)then Continue;
            T:=Y0/(Y0-Y1);
            X1:=(Positions[First]+T*(Positions[Second]-Positions[First])-Head.X)/Scale;
            Z1:=(Positions[First+2]+T*(Positions[Second+2]-Positions[First+2])-Head.Z)/Scale-CentreZ;
            if not Found then begin X0:=X1;Z0:=Z1;Found:=True;Continue end;
            VX:=X1-X0;VZ:=Z1-Z0;
            for Step:=0 to Segments-1 do begin
              D:=DX[Step]*VZ-DZ[Step]*VX;
              if Abs(D)<1e-8 then Continue;
              Across:=(X0*DZ[Step]-Z0*DX[Step])/D;
              if(Across< -1e-5)or(Across>1.00001)then Continue;
              Measured[Step]:=Max(Measured[Step],(X0*VZ-Z0*VX)/D);
            end;
            Break;
          end;
        end;
      end;
    end;
  end;

begin
  for J:=0 to Segments-1 do begin
    Angle:=2*Pi*J/Segments-Pi;
    DX[J]:=Sin(Angle);DZ[J]:=Cos(Angle);Measured[J]:=0;
  end;
  MeasureScalp;
  { A smooth oval also supports imported heads lacking a closed scan. }
  for J:=0 to Segments-1 do
    if (Measured[J]<0.058) or (Measured[J]>0.120) then
      Measured[J]:=1/Sqrt(Sqr(DX[J]/0.073)+Sqr(DZ[J]/0.097));
  for J:=0 to Segments-1 do
    Radius[J]:=0.5*Measured[J]+0.25*(Measured[(J+1)mod Segments]+Measured[(J+Segments-1)mod Segments]);
  { The first rows roll under the hairline, the last rows close the crown.
    The band rises above the eyebrows, dips behind the ears and turns
    around the back of the head. All rows use the same head joint. }
  for I:=0 to FoldRows+CrownRows-1 do for J:=0 to Segments-1 do begin
    S:=DX[J];C:=DZ[J];Back:=Max(0,-C);
    Lower:=0.062+0.026*C+0.005*Exp(-Sqr((C+0.18)/0.32))+0.006*Sqr(Back);
    Upper:=Lower+0.042;
    Fit:=Radius[J];Shift:=0;
    U:=J/Segments*0.55;
    if I<FoldRows then begin
      H:=Lower+BandY[I];
      R:=Fit+BandR[I]+0.003*Back-0.007*Sqr(Back)*(1-Smooth(0.034,0.075,H));
      R:=R-0.005*Smooth(0.103,0.145,H);
      V:=BandY[I]-0.042;
    end else begin
      F:=(I-FoldRows)/CrownRows;
      A:=F*Pi*0.5;
      Curve:=Sin(A);
      H:=Upper+0.002+(0.198-Upper)*Curve;
      Notch:=Sqr(C*S)*4*Smooth(0.2,0.85,F);
      R:=(Fit+0.006+0.003*Back-0.005*Smooth(0.103,0.145,Upper))*Cos(A);
      R:=R*(1-0.038*Notch);
      Shift:=-0.012*Sqr(Curve);
      V:=0.002+F*0.14;
    end;
    B.Vertex(Head.X+S*R*Scale,Head.Y+H*Scale,Head.Z+(CentreZ+Shift+C*R)*Scale,U,V);
  end;
  Last:=(FoldRows+CrownRows-1)*Segments;
  for I:=0 to FoldRows+CrownRows-2 do for J:=0 to Segments-1 do begin
    K:=I*Segments+(J+1)mod Segments;
    B.Quad(I*Segments+J,K,K+Segments,(I+1)*Segments+J);
  end;
  Pole:=B.Vertex(Head.X,Head.Y+0.200*Scale,Head.Z+(CentreZ-0.012)*Scale,0.275,0.142);
  for J:=0 to Segments-1 do B.Triangle(Last+J,Last+(J+1)mod Segments,Pole);
  B.Finish(MaterialIndex);
end;
procedure BuildWardrobeAccessory(Doc:TGlbDoc;const Preset,Color:string;
  out Mesh:TJSONObject;out Materials:TJSONArray);
var B:TMeshBuilder;Primary,Accent,Detail,I,J,K,N,S:Integer;
  P:TVec3;CX,CZ,Top,Scale,RX,RZ,Theta,T:Single;
  Ys,Xs,Zs:array[0..12] of Single;
  IsHead:Boolean;
const SideNames:array[0..1] of string=('L','R');
  ShoeZ:array[0..8] of Single=(-0.078,-0.072,-0.047,0,0.055,0.12,0.17,0.198,0.205);
  ShoeW:array[0..8] of Single=(0.008,0.047,0.054,0.052,0.059,0.061,0.053,0.030,0.010);
  ShoeH:array[0..8] of Single=(0.076,0.117,0.138,0.145,0.124,0.103,0.088,0.079,0.071);
  function LeatherHeight(Row:Integer):Single;
  begin
    Result:=ShoeH[Row];
    if Preset='loafers' then Result:=0.052+(Result-0.052)*0.78;
  end;
  procedure ShoeShell(Outsole:Boolean);
  var I,J,K,Cap,Base:Integer;A,C,X,Y,Spring,Height:Single;
    function SectionZ(Row:Integer):Single;
    begin
      Result:=ShoeZ[Row];
      if Outsole then
        Result:=Result+0.0025*Smooth(0.120,0.205,Result)-0.002*(1-Smooth(-0.078,-0.047,Result));
      Result:=CZ+Result*Scale;
    end;
  begin
    { Keep the bottom of the leather inside the welt right across the
      toe box. Two elliptical tubes meet only on the centre line. }
    for I:=0 to High(ShoeZ) do begin
      Spring:=0.009*Smooth(0.10,0.205,ShoeZ[I]);
      Height:=LeatherHeight(I);
      for J:=0 to 31 do begin
        A:=2*Pi*J/32;C:=Cos(A);X:=ShoeW[I]*Sin(A);
        if Outsole then begin
          X:=X*1.038;Y:=0.041+0.012*EnsureRange(C*2.7,-1.0,1.0);
        end else if C<0 then begin
          X:=X*(1+0.25*C*C);Y:=0.051+0.010*C;
        end else Y:=0.051+(Height-0.051)*C;
        B.Vertex(CX+X*Scale,(Y+Spring)*Scale,SectionZ(I),J/32,I/8);
      end;
    end;
    for I:=0 to High(ShoeZ)-1 do for J:=0 to 31 do begin
      K:=I*32;B.Quad(K+J,K+32+J,K+32+(J+1) mod 32,K+(J+1) mod 32)
    end;
    for I:=0 to 1 do begin
      Base:=I*High(ShoeZ)*32;K:=Base*3+1;
      Cap:=B.Vertex(CX,0.5*(B.Points[K]+B.Points[K+16*3]),SectionZ(I*High(ShoeZ)),0.5,I);
      for J:=0 to 31 do
        if I=0 then B.Triangle(Cap,Base+J,Base+(J+1)mod 32)
        else B.Triangle(Cap,Base+(J+1)mod 32,Base+J);
    end;
  end;
  procedure LoaferStrap;
  var I,J,K,Base:Integer;A,F,Width,Height,Lift:Single;
  begin
    { Saddle follows the two adjacent vamp sections. Roll the edges
      into the leather, with no floating rectangular corners. }
    Base:=Length(B.Points) div 3;
    for I:=0 to 4 do begin
      F:=0.56+0.107*I;
      Width:=ShoeW[3]+F*(ShoeW[4]-ShoeW[3]);
      Height:=LeatherHeight(3)+F*(LeatherHeight(4)-LeatherHeight(3));
      Lift:=0.0030*Smooth(0,1,Min(I,4-I))-0.0007;
      for J:=0 to 14 do begin
        A:=(J-7)*Pi/16;
        B.Vertex(CX+(Width+Lift)*Sin(A)*Scale,
          (0.051+(Height+Lift-0.051)*Cos(A))*Scale,CZ+F*ShoeZ[4]*Scale,J/14,I/4);
      end;
    end;
    for I:=0 to 3 do for J:=0 to 13 do begin
      K:=Base+I*15+J;B.Quad(K,K+15,K+16,K+1);
    end;
  end;
begin
  IsHead:=(Preset='beanie') or (Preset='cap') or (Preset='bucket');
  Mesh:=TJSONObject.Create;Materials:=TJSONArray.Create;
  B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    Primary:=Material(Doc,Color,0.82);Materials.Add(Primary);
    Accent:=Material(Doc,'#e5dfd3',0.90);Materials.Add(Accent);
    Detail:=Material(Doc,'#303238',0.62);Materials.Add(Detail);
    if Preset='boots' then begin
      BuildHikingBoots(B,Primary,Accent);
      Exit;
    end;
    if Preset='sneakers' then begin
      BuildSneakers(B,Primary,Accent);
      Exit;
    end;
    if IsHead then begin
      B.Joint:=Palette(Doc,'Head');B.SecondJoint:=B.Joint;
      P:=BindPoint(Doc,B.Joint);Scale:=P.Y/1.58;
      CX:=P.X;CZ:=P.Z+0.028*Scale;Top:=P.Y+0.173*Scale;
      RX:=0.100*Scale;RZ:=0.108*Scale;
      if Preset='beanie' then begin
        BuildKnitCap(B,P,Scale,Primary);
      end else if Preset='cap' then begin
        for I:=0 to 12 do begin T:=I/12*Pi/2;Ys[I]:=Top-0.073*Scale+Sin(T)*0.112*Scale;Xs[I]:=Max(0.0001,RX*Cos(T));Zs[I]:=Max(0.0001,RZ*Cos(T)) end;
        B.Lathe(CX,CZ,Ys,Xs,Zs);B.Finish(Primary);
        N:=Length(B.Points) div 3;
        for I:=0 to 5 do for J:=0 to 32 do begin
          Theta:=-Pi*0.49+Pi*0.98*J/32;T:=I/5;
          B.Vertex(CX+Sin(Theta)*RX*(1+0.18*T),Top-0.074*Scale-0.018*Scale*T*T,
            CZ+Cos(Theta)*(RZ+0.082*Scale*T),J/32,T);
        end;
        for I:=0 to 4 do for J:=0 to 31 do begin K:=N+I*33+J;B.Quad(K+33,K+34,K+1,K) end;
        B.Finish(Primary);B.Box(CX,Top+0.039*Scale,CZ,0.016*Scale,0.007*Scale,0.016*Scale);B.Finish(Detail);
      end else begin
        B.Lathe(CX,CZ,[Top-0.08*Scale,Top+0.025*Scale,Top+0.04*Scale,Top+0.042*Scale],
          [RX,RX*0.91,RX*0.8,0.0001],[RZ,RZ*0.91,RZ*0.8,0.0001]);B.Finish(Primary);
        B.Lathe(CX,CZ,[Top-0.08*Scale,Top-0.085*Scale,Top-0.11*Scale],
          [RX*0.99,RX*1.2,RX*1.5],[RZ*0.99,RZ*1.2,RZ*1.45]);B.Finish(Primary);
        B.Lathe(CX,CZ,[Top-0.075*Scale,Top-0.055*Scale],[RX*1.006,RX*0.989],[RZ*1.006,RZ*0.989]);B.Finish(Detail);
      end;
    end else begin
      for S:=0 to 1 do begin
        B.Joint:=Palette(Doc,SideNames[S]+'_Foot');B.SecondJoint:=Palette(Doc,SideNames[S]+'_Calf');B.Mix:=0;
        P:=BindPoint(Doc,B.Joint);Scale:=P.Y/0.132;
        CX:=P.X;CZ:=P.Z;
        ShoeShell(False);
        if Preset='loafers'then LoaferStrap;
        B.Finish(Primary);
        ShoeShell(True);B.Finish(Detail);
      end;
    end;
  finally B.Free end;
end;
procedure AddJeansDetails(Doc:TGlbDoc;Mesh:TJSONObject;Materials:TJSONArray;Denim:Boolean);
const Cols=6;Rows=6;
var B:TMeshBuilder;Side,I,J,K,N,Metal:Integer;S,U,V,X,Y,Lift,A:Single;
  procedure Disc(X,Y,R:Single);
  var Q,L:Integer;Angle:Single;
  begin
    Q:=Length(B.Points)div 3;
    B.SurfaceVertex(X*S,Y*S,0.004*S,0.5,0.5);
    for L:=0 to 9 do begin
      Angle:=2*Pi*L/10;
      B.SurfaceVertex((X+R*Cos(Angle))*S,(Y+R*Sin(Angle))*S,0.003*S,
        0.5+0.5*Cos(Angle),0.5+0.5*Sin(Angle));
    end;
    for L:=0 to 9 do B.Triangle(Q,Q+1+L,Q+1+(L+1)mod 10);
  end;
begin
  B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    S:=WardrobeBindScale(Doc);B.CaptureSurface;
    B.Joint:=Palette(Doc,'Pelvis');B.SecondJoint:=B.Joint;
    { Rear patch pockets follow both the actual surface and its skin weights.
      The pointed bottom and open lip have millimetre, not centimetre relief. }
    for Side:=0 to 1 do begin
      N:=Length(B.Points)div 3;
      for I:=0 to Rows do for J:=0 to Cols do begin
        U:=J/Cols;V:=I/Rows;X:=0.041+0.102*U;
        Y:=0.956-0.010*U-V*(0.109+0.023*(1-Abs(2*U-1)));
        Lift:=0.0016+0.0015*Sin(Pi*U)*Sin(Pi*V)+0.001*(1-V);
        if not Denim then begin
          { Chinos have a narrow welt, not a jean's patch pocket. }
          Y:=0.937-0.008*U-0.009*V;
          Lift:=0.0015+0.0015*Sin(Pi*V)*Sin(Pi*U);
        end;
        B.SurfaceVertex((1-2*Side)*X*S,Y*S,Lift*S,U,V,True);
      end;
      for I:=0 to Rows-1 do for J:=0 to Cols-1 do begin
        K:=N+I*(Cols+1)+J;
        if Side=0 then B.Quad(K+1,K+Cols+2,K+Cols+1,K)
        else B.Quad(K,K+Cols+1,K+Cols+2,K+1);
      end;
    end;
    { Fly and narrow belt loops. Stitching and folded seams belong to the
      shared denim shader, so there is no separate draw call per thread. }
    N:=Length(B.Points)div 3;
    for I:=0 to 8 do for J:=0 to 1 do
      B.SurfaceVertex((J*0.016-0.006)*S,(0.993-I*0.012)*S,0.0018*S,J,I/8);
    for I:=0 to 7 do begin K:=N+I*2;B.Quad(K+1,K+3,K+2,K)end;
    for Side:=0 to 1 do for J:=0 to 1 do begin
      N:=Length(B.Points)div 3;
      for I:=0 to 4 do for K:=0 to 1 do begin
        V:=I/4;X:=(1-2*Side)*(0.10+(K-0.5)*0.011);
        B.SurfaceVertex(X*S,(0.995-V*0.037)*S,(0.002+0.002*Sin(Pi*V))*S,K,V,J=1);
      end;
      for I:=0 to 3 do begin
        K:=N+I*2;
        if(Side=0)xor(J=1)then B.Quad(K+1,K+3,K+2,K)else B.Quad(K,K+2,K+3,K+1);
      end;
    end;
    B.Finish(Materials.Integers[0]);
    if Denim then Metal:=Material(Doc,'#967450',0.40)
    else Metal:=Material(Doc,'#504a42',0.78);
    Materials.Add(Metal);
    if Denim then ObjOf(ObjAt(ArrOf(Doc.Root,'materials'),Metal),'pbrMetallicRoughness').Floats['metallicFactor']:=0.65;
    Disc(0.002,0.985,0.005);
    if Denim then for Side:=0 to 1 do begin A:=1-2*Side;Disc(A*0.076,0.981,0.0025);Disc(A*0.145,0.925,0.0025)end;
    B.Finish(Metal);
  finally B.Free end;
end;

procedure AddOuterwearDetails(Doc:TGlbDoc;const Preset:string;Mesh:TJSONObject;Materials:TJSONArray);
const LapelRows=6;LapelCols=4;PocketCols=10;
var B:TMeshBuilder;I,J,K,N,Accent,Side:Integer;S,X,Y,U,V,Lift,W,A:Single;
  Corners:array[0..3]of TVec3;
begin
  B:=TMeshBuilder.Create;B.Doc:=Doc;B.Mesh:=Mesh;
  try
    S:=WardrobeBindScale(Doc);B.CaptureSurface;
    B.Joint:=Palette(Doc,'Spine02');B.SecondJoint:=B.Joint;
    { A rolled collar/lapel is a curved cloth patch, not a four-corner plate. }
    for Side:=0 to 1 do begin
      W:=1;if(Preset='jacket')or(Preset='loose_jacket')then W:=0.78;
      Corners[0]:=V3(0.042,1.478,0);Corners[1]:=V3(0.106*W,1.426,0);
      Corners[2]:=V3(0.067*W,1.331,0);Corners[3]:=V3(0.017,1.393,0);
      N:=Length(B.Points)div 3;
      for I:=0 to LapelRows do for J:=0 to LapelCols do begin
        U:=J/LapelCols;V:=I/LapelRows;
        X:=(Corners[0].X*(1-U)+Corners[1].X*U)*(1-V)+(Corners[3].X*(1-U)+Corners[2].X*U)*V;
        Y:=(Corners[0].Y*(1-U)+Corners[1].Y*U)*(1-V)+(Corners[3].Y*(1-U)+Corners[2].Y*U)*V;
        Lift:=0.003+0.007*Sin(Pi*U)*(0.5+0.5*V);
        B.SurfaceVertex((1-2*Side)*X*S,Y*S,Lift*S,U,V);
      end;
      for I:=0 to LapelRows-1 do for J:=0 to LapelCols-1 do begin
        K:=N+I*(LapelCols+1)+J;
        if Side=0 then B.Quad(K+1,K+LapelCols+2,K+LapelCols+1,K)
        else B.Quad(K,K+LapelCols+1,K+LapelCols+2,K+1);
      end;
    end;
    B.Finish(Materials.Integers[0]);
    { Thin welt pockets with rounded ends lie on the shell; no floating boxes. }
    for Side:=0 to 1 do begin
      N:=Length(B.Points)div 3;
      for I:=0 to PocketCols do for J:=0 to 2 do begin
        U:=I/PocketCols;V:=J/2;
        X:=0.061+0.102*U;Y:=1.091-0.031*U-0.018*V;
        Lift:=0.0015+0.003*Sin(Pi*V)*Sin(Pi*U);
        B.SurfaceVertex((1-2*Side)*X*S,Y*S,Lift*S,U,V);
      end;
      for I:=0 to PocketCols-1 do for J:=0 to 1 do begin
        K:=N+I*3+J;
        if Side=0 then B.Quad(K,K+1,K+4,K+3)else B.Quad(K+3,K+4,K+1,K);
      end;
    end;
    B.Finish(Materials.Integers[0]);
    { A narrow closure tape covers the old jersey split without inheriting
      its stretched zipper teeth. Buttons are shallow round discs. }
    for I:=0 to 24 do for J:=0 to 1 do
      B.SurfaceVertex((J-0.5)*0.011*S,(1.38-I*0.013)*S,0.0025*S,J,I/24);
    for I:=0 to 23 do begin K:=I*2;B.Quad(K+1,K+3,K+2,K)end;
    B.Finish(Materials.Integers[0]);
    Accent:=Material(Doc,'#474947',0.46);Materials.Add(Accent);
    for I:=0 to 4 do begin
      Y:=1.355-I*0.068;N:=Length(B.Points)div 3;
      B.SurfaceVertex(0,Y*S,0.0045*S,0.5,0.5);
      for J:=0 to 11 do begin
        A:=2*Pi*J/12;B.SurfaceVertex(S*0.0048*Cos(A),S*(Y+0.0048*Sin(A)),0.0035*S,0.5+0.5*Cos(A),0.5+0.5*Sin(A));
      end;
      for J:=0 to 11 do B.Triangle(N,N+1+J,N+1+(J+1)mod 12);
    end;
    B.Finish(Accent);
  finally B.Free end;
end;
end.

program RiderTorsoFitTests;

{$mode objfpc}{$H+}

{ Native, CPU only. Pass the original data/avatars/RIDER.glb as argv[1].
  Optionally pass a standing crop_top GLB with its .wardrobe sidecar
  as argv[2] to verify a fitted outfit. No display or sensors needed. }
uses {$ifdef unix}cthreads,{$endif} SysUtils, Math, CastleVectors,
  CastleFilesUtils, RiderBodyParameters, RiderTorsoFit, RiderTripo,
  fpjson, GltfCore, AvatarGlbIO, AvatarWardrobe, GameRiderWardrobe, TripoRig;

var Checks:Integer;
procedure Check(Value:Boolean; const MessageText:string);
begin
  Inc(Checks);
  if not Value then raise Exception.Create(MessageText);
end;

function Section(const F:TTorsoFit; X,Y,Z:Single):TVector3;
var N:TVector3;
begin
  Result:=Vector3(X,Y,Z);
  N:=Vector3(1,0,0);
  FitTorso(F,Result,N);
end;

procedure CheckNormals(const F:TTorsoFit; Y:Single);
const E=0.00015;
var P,N,U,V:TVector3;
begin
  P:=Vector3(0.126,Y,0.038);
  { A tangent in a transverse section and a vertical tangent. }
  U:=Section(F,P.X-0.6*E,Y,P.Z+0.8*E)-Section(F,P.X+0.6*E,Y,P.Z-0.8*E);
  V:=Section(F,P.X,Y+E,P.Z)-Section(F,P.X,Y-E,P.Z);
  N:=Vector3(0.8,0,0.6);
  FitTorso(F,P,N);
  Check(Abs(TVector3.DotProduct(N.Normalize,U.Normalize))<0.0012,'Transverse normal');
  Check(Abs(TVector3.DotProduct(N.Normalize,V.Normalize))<0.0012,'Longitudinal normal');
end;

procedure CheckField;
var P:TRiderBodyParameters;
    F,Rider,Shirt,Coat:TTorsoFit;
    A,B,Q:TVector3;
    I,J:Integer;
    Y,Last,Waist,Width:Single;
begin
  P:=DefaultRiderBody(0);
  F:=TorsoFit(P,0,True,False,0);
  Check((Section(F,0.14,1.04,0.06)-Vector3(0.14,1.04,0.06)).LengthSqr<1e-14,'Male shape');
  P:=DefaultRiderBody(1);
  F:=TorsoFit(P,0,True,False,0);
  Rider:=TorsoFit(P,0,False,False,0);
  Shirt:=TorsoFit(P,0,True,False,3);
  Coat:=TorsoFit(P,0,True,True,0);
  Check((Coat.Side<Rider.Side) and (Rider.Side<Shirt.Side) and (Shirt.Side<F.Side),'Cut-specific taper');
  Waist:=Section(F,0.143,1.042,0).X;
  Check((Waist>0.109) and (Waist<0.126),'Waist section');
  Check((Section(F,0.143,1.119,0).X>Waist+0.009) and
        (Section(F,0.143,0.951,0).X>Waist+0.010),'Taper above and below waist');
  Last:=0;
  for I:=-20 to 20 do begin
    P.WaistSize:=I*0.01;
    F:=TorsoFit(P,0,True,False,0);
    Width:=Section(F,0.143*(1+P.WaistSize),1.042,0).X;
    Check(Width>Last,'Manual waist adjustment must stay monotone');
    Last:=Width;
  end;
  for J:=0 to 4 do begin
    P:=DefaultRiderBody(J*0.25);
    for I:=0 to 410 do begin
      Y:=0.785+I*0.001;
      F:=TorsoFit(P,0,True,False,0);
      A:=Section(F,0.143,Y,0.077);
      B:=Section(F,-0.143,Y,0.077);
      Q:=Section(F,0.1475,Y,0.081);
      Check((Abs(A.X+B.X)<1e-6) and (A.Y=Y) and (A.Z=B.Z),'Symmetry or vertical drift');
      Check((Q.X>A.X+0.003) and (Q.Z>A.Z+0.003),'Garment clearance');
      CheckNormals(F,Y);
      if J=4 then begin CheckNormals(Rider,Y); CheckNormals(Coat,Y) end;
    end;
  end;
  A:=Vector3(0,0.844,0.052);B:=A;
  FitClothingPanel(cpShorts,1,A,B);
  Check((B.X=0) and (B.Y=A.Y) and (B.Z>0.074) and (B.Z<0.094),'Front panel');
  A:=Vector3(0,0.778,0.044);B:=A;
  FitClothingPanel(cpShorts,1,A,B);
  Check((A-B).LengthSqr=0,'Opening clearance');
end;

{ Sample the actual skin and cloth intersections in millimetre steps in
  the fitted bind pose. The two primitive ranges come from the GLB and
  follow the same mesh order as TTripoRig. No fixed vertex numbers. }
type
  TNapeRow = array [0..31] of TTripoVec3;
  TSpan = record First,Limit:Integer end;
  TCoverage = array[-60..60,1293..1380] of Single;

procedure ReadCollar(const Path:string;out Head,Skin,Top:TSpan);
var D:TGlbDoc;Items,Meshes,Nodes,Attrs,Prims:TJSONArray;
    Item,Mesh,Prim,Attr,Extra:TJSONObject;
    I,M,J,C,TopMesh,Offset:Integer;Active:Boolean;Span:TSpan;
begin
  Head:=Default(TSpan); Skin:=Head; Top:=Head;
  D:=TGlbDoc.Create;
  try
    Check(D.LoadFromFile(Path),'Open-neck outfit GLB required');
    Nodes:=ArrOf(D.Root,'nodes'); Meshes:=ArrOf(D.Root,'meshes');
    Attrs:=ArrOf(D.Root,'accessors'); Items:=WardrobeItems(D); TopMesh:=-1;
    for I:=0 to CountOf(Items)-1 do begin
      Item:=ObjAt(Items,I);
      if Item.Get('preset','')='crop_top' then
        TopMesh:=IntOf(ObjAt(Nodes,Item.Get('node',-1)),'mesh',-1);
    end;
    Check(TopMesh>=0,'Pass a walking outfit with crop_top and its .wardrobe file');
    Offset:=0;
    for M:=0 to CountOf(Meshes)-1 do begin
      Active:=False;
      for I:=0 to CountOf(Nodes)-1 do
        if (IntOf(ObjAt(Nodes,I),'mesh',-1)=M) and
           (IntOf(ObjAt(Nodes,I),'skin',-1)=D.MainSkinIndex) then Active:=True;
      if not Active then Continue;
      Mesh:=ObjAt(Meshes,M);
      Prims:=ArrOf(Mesh,'primitives');
      for J:=0 to CountOf(Prims)-1 do begin
        Prim:=ObjAt(Prims,J);Attr:=ObjOf(Prim,'attributes');
        if (Attr=nil) or (Attr.Find('JOINTS_0')=nil) then Continue;
        C:=IntOf(ObjAt(Attrs,IntOf(Attr,'POSITION',-1)),'count',0);
        Span.First:=Offset; Inc(Offset,C); Span.Limit:=Offset;
        if Pos('head_neck',LowerCase(Mesh.Get('name','')))=1 then Head:=Span;
        if M<>TopMesh then Continue;
        Extra:=ObjOf(Prim,'extras');
        if Extra=nil then Continue;
        if Extra.Get('wardrobeBareBody',False) then Skin:=Span
        else if Extra.Get('wardrobeAnatomicalFit',False) then Top:=Span;
      end;
    end;
    Check((Head.Limit>Head.First) and (Top.Limit>Top.First) and
      (Skin.Limit>Skin.First),'Incomplete head and neckline ranges');
  finally D.Free end;
end;

procedure Raster(Rig:TTripoRig; const Part:TSpan; out Samples:TCoverage);
var I,J,X,Y,LoX,HiX,LoY,HiY:Integer;
    A,B,C,D,E:TTripoVec3; Det,U,V:Single;
begin
  for X:=-60 to 60 do for Y:=1293 to 1380 do Samples[X,Y]:=-1000;
  for I:=0 to Length(Rig.Indices) div 3-1 do begin
    J:=Rig.Indices[3*I];
    if (J<Part.First) or (J>=Part.Limit) then Continue;
    A:=V3Scale(Rig.Positions[J],1000);
    B:=V3Scale(Rig.Positions[Rig.Indices[3*I+1]],1000);
    C:=V3Scale(Rig.Positions[Rig.Indices[3*I+2]],1000);
    LoX:=Max(-60,Ceil(Min(A.X,Min(B.X,C.X))));
    HiX:=Min(60,Floor(Max(A.X,Max(B.X,C.X))));
    LoY:=Max(1293,Ceil(Min(A.Y,Min(B.Y,C.Y))));
    HiY:=Min(1380,Floor(Max(A.Y,Max(B.Y,C.Y))));
    if (LoX>HiX) or (LoY>HiY) then Continue;
    D:=V3Sub(B,A); E:=V3Sub(C,A);
    Det:=D.X*E.Y-D.Y*E.X;
    if Abs(Det)<1e-5 then Continue;
    for X:=LoX to HiX do for Y:=LoY to HiY do begin
      U:=((X-A.X)*E.Y-(Y-A.Y)*E.X)/Det;
      V:=((Y-A.Y)*D.X-(X-A.X)*D.Y)/Det;
      if (U< -1e-5) or (V< -1e-5) or (U+V>1.00001) then Continue;
      Samples[X,Y]:=Max(Samples[X,Y],A.Z+U*D.Z+V*E.Z);
    end;
  end;
end;

procedure CheckCollar(Rig:TTripoRig;const Skin,Top:TSpan;Profile:Integer);
var S,T:TCoverage;X,Y,Count:Integer;Clearance,Throat:Single;
begin
  Raster(Rig,Skin,S); Raster(Rig,Top,T);
  Count:=0; Clearance:=1000;
  for X:=-60 to 60 do for Y:=1293 to 1380 do
    if (S[X,Y]>-24) and (T[X,Y]>-24) then begin
      Inc(Count);
      Clearance:=Min(Clearance,T[X,Y]-S[X,Y]);
    end;
  { Check prominence above the line from the upper chest to the throat.
    The skin terminates inside the neck mesh above this interval. }
  Throat:=0;
  for Y:=1323 to 1380 do begin
    Check(S[0,Y]>-20,'Discontinuous chest at base of neck');
    Throat:=Max(Throat,S[0,Y]-(S[0,1323]+(S[0,1380]-S[0,1323])*(Y-1323)/57));
  end;
  Writeln('collar_profile=',Profile,' samples=',Count,' min_gap_mm=',Clearance:0:2,
    ' throat_mm=',Throat:0:2);
  Check(Count>2500,'Missing neckline overlap');
  Check(Clearance>0.75,'Exposed skin crossing binding');
  Check(Throat<1.6,'Bulge above neckline');
end;

{ Compare the front of the neck to the sternum after skinning. Raw
  clothing can look fine in the bind pose even if the chest is weighted
  to a moving neck bone. Use the thorax frame to cancel body height. }
procedure CheckThroatInPose(Rig:TTripoRig; const Head,Skin:TSpan;Profile:Integer);
const Bottom=1322; TopY=1412;
var InChest:TTripoMat4;
    Row:array[Bottom..TopY] of Single;
    I,J,Y,Lo,Hi:Integer;
    A,B,C,D,E:TTripoVec3;
    U,V,Det,Rear,Front,Step,Slope:Single;

  function Point(Index:Integer):TTripoVec3;
  var K:Integer; P:TTripoVec3;
  begin
    P:=Rig.Positions[Index]; Result:=V3(0,0,0);
    for K:=0 to 3 do if Rig.Weights[Index][K]>0 then
      Result:=V3Add(Result,V3Scale(Mat4MulPoint(
        Rig.SkinMatrix[Rig.Joints[Index][K]],P),Rig.Weights[Index][K]));
    Result:=V3Scale(Mat4MulPoint(InChest,Result),1000);
  end;
begin
  J:=Rig.JointIndexByName('Spine02');
  Check(J>=0,'Missing upper chest');
  InChest:=Mat4Inverse(Rig.SkinMatrix[J]);
  for Y:=Bottom to TopY do Row[Y]:=-1000;
  for I:=0 to Length(Rig.Indices) div 3-1 do begin
    J:=Rig.Indices[3*I];
    if not(((J>=Head.First) and (J<Head.Limit)) or
           ((J>=Skin.First) and (J<Skin.Limit))) then Continue;
    A:=Point(J); B:=Point(Rig.Indices[3*I+1]); C:=Point(Rig.Indices[3*I+2]);
    if (Min(A.X,Min(B.X,C.X))>0) or (Max(A.X,Max(B.X,C.X))<0) then Continue;
    Lo:=Max(Bottom,Ceil(Min(A.Y,Min(B.Y,C.Y))));
    Hi:=Min(TopY,Floor(Max(A.Y,Max(B.Y,C.Y))));
    if Lo>Hi then Continue;
    D:=V3Sub(B,A); E:=V3Sub(C,A);
    Det:=D.X*E.Y-D.Y*E.X;
    if Abs(Det)<1e-5 then Continue;
    for Y:=Lo to Hi do begin
      U:=(-A.X*E.Y-(Y-A.Y)*E.X)/Det;
      V:=((Y-A.Y)*D.X+A.X*D.Y)/Det;
      if (U< -1e-5) or (V< -1e-5) or (U+V>1.00001) then Continue;
      Row[Y]:=Max(Row[Y],A.Z+U*D.Z+V*E.Z);
    end;
  end;
  Slope:=(Row[TopY]-Row[Bottom])/(TopY-Bottom);
  Rear:=0;Front:=0;Step:=0;
  for Y:=Bottom to TopY do begin
    Check(Row[Y]>-24,'Discontinuous posed throat');
    U:=Row[Y]-(Row[Bottom]+Slope*(Y-Bottom));
    Front:=Max(Front,U);Rear:=Max(Rear,-U);
    if Y>Bottom then Step:=Max(Step,Abs(Row[Y]-Row[Y-1]));
  end;
  Writeln('posed_throat=',Profile,' forward_mm=',Front:0:2,' recess_mm=',Rear:0:2,
    ' step_mm=',Step:0:2);
  Check(Front<3,'Lower neck projects in front of sternum');
  Check(Rear<6,'Sunken throat under the jaw');
  Check(Step<1.6,'Abrupt step in front of neck');
end;

{ Sample the centreline of the nape in skinned space. The template looks
  almost straight before the neck offset and skin weights are applied. }
procedure CheckNape(Actor:TTripoRiderScene;const Outfit:string);
var B:TRiderBodyParameters; Rig:TTripoRig;
    Row:TNapeRow;
    M,V,I,J,Count:Integer;
    Bind,P,N:TTripoVec3;
    Back,Step:Single;Head,Skin,Top:TSpan;
begin
  Rig:=Actor.Rig;
  Head.First:=0; Head.Limit:=Rig.VertexCount;
  if Outfit<>'' then ReadCollar(Outfit,Head,Skin,Top);
  for M:=0 to 4 do begin
    B:=DefaultRiderBody(Ord(M<>1));
    case M of
      0:begin B.HeightCm:=160; B.WeightKg:=53; B.Composition:=0.71; B.WaistSize:=-0.045 end;
      3:begin B.HeightCm:=185; B.WeightKg:=65 end;
      4:begin B.HeightCm:=160; B.WeightKg:=83 end;
    end;
    Actor.ApplyBodyParameters(B);
    Rig.ResetPose;
    Rig.ComputePose;
    Count:=0; Row:=Default(TNapeRow);
    if Outfit<>'' then begin
      CheckCollar(Rig,Skin,Top,M);
      CheckThroatInPose(Rig,Head,Skin,M);
    end;
    for V:=Head.First to Head.Limit-1 do begin
      Bind:=Rig.Positions[V];
      if (Bind.Y<1.373) or (Bind.Y>=1.436) or (Bind.Z>=-0.035) or
         (Abs(Bind.X)>=0.0016) then Continue;
      P:=V3(0,0,0);
      for J:=0 to 3 do if Rig.Weights[V][J]>0 then
        P:=V3Add(P,V3Scale(Mat4MulPoint(Rig.SkinMatrix[Rig.Joints[V][J]],Bind),Rig.Weights[V][J]));
      N:=Rig.Normals[V];
      Check(Abs(V3Len(N)-1)<0.001,'Invalid nape normal');
      Check(Count<Length(Row),'Unexpected centreline');
      I:=Count;
      while (I>0) and (Row[I-1].Y>P.Y) do begin Row[I]:=Row[I-1];Dec(I) end;
      Row[I]:=P;
      Inc(Count);
    end;
    Check(Count>=7,'Missing nape samples');
    Check(Row[Count-1].Y-Row[0].Y>0.050,'Nape coverage');
    Back:=0;Step:=0;
    for I:=1 to Count-1 do begin
      Back:=Max(Back,Row[0].Z-Row[I].Z);
      Step:=Max(Step,Abs(Row[I].Z-Row[I-1].Z));
    end;
    Writeln('nape_profile=',M,' samples=',Count,' rear_mm=',1000*Back:0:2,' max_step_mm=',1000*Step:0:2);
    Check(Back<0.0015,'Nape protrudes beyond its base');
    Check(Step<0.003,'Discontinuous nape profile');
  end;
end;

procedure CheckRider;
var Actor:TTripoRiderScene;
    Body:TRiderBodyParameters;
    Rev:Cardinal;
    H,L,First,Last,Width:Single;
    Seat,Base:TVector3;
    P:TTripoVec3;
    I,V:Integer;
begin
  Actor:=TTripoRiderScene.Create;
  try
    if not Actor.LoadGlb(ParamStr(1)) then raise Exception.Create(Actor.LastError);
    Body:=DefaultRiderBody(1);
    Last:=0;First:=0;Base:=TVector3.Zero;
    for I:=-4 to 5 do begin
      if I=5 then Body.WaistSize:=0 else Body.WaistSize:=0.05*I;
      Actor.ApplyBodyParameters(Body);
      Actor.BodyMorph.Measure(Actor.Rig,H,L);
      Check(Abs(H-1.70)<0.0015,'Height changed');
      Check(Abs(L-1.70*0.465)<0.0015,'Inseam changed');
      Check(Actor.BodyMorph.SeatedSupport(Seat),'Missing saddle support');
      if I=-4 then Base:=Seat;
      Check((Seat-Base).LengthSqr<1e-8,'Saddle anchor moved with waist control');
      Rev:=Actor.BodyShapeRevision;
      Actor.ApplyBodyParameters(Body);
      Check(Rev=Actor.BodyShapeRevision,'Repeated shape fit');
      Width:=0;
      for V:=0 to Actor.Rig.VertexCount-1 do begin
        P:=Actor.Rig.Positions[V];
        if (P.Y>1.026)and(P.Y<1.084)then Width:=Max(Width,2*Abs(P.X));
      end;
      Writeln('waist_control=',Body.WaistSize:0:2,' jersey_section_mm=',Width*1000:0:2);
      if I=0 then First:=Width;
      if I=5 then Check(Abs(Width-First)<1e-6,'Fit accumulation')
      else Check(Width>Last,'Rider control ineffective');
      Last:=Width;
    end;
    CheckNape(Actor,'');
  finally Actor.Free end;
  if ParamCount=1 then Exit;
  Actor:=TTripoRiderScene.Create;
  try
    if not Actor.LoadGlb(ParamStr(2)) then raise Exception.Create(Actor.LastError);
    Check(Actor.AppearanceAddon<>nil,'Missing .wardrobe or clothing binding');
    CheckNape(Actor,ParamStr(2));
  finally Actor.Free end;
end;

begin
  if not (ParamCount in [1,2]) then raise Exception.Create('Expected RIDER.glb [crop_top.glb]');
  RiderAssetResolver:=nil;
  CheckField;
  CheckRider;
  Writeln('PASS rider_torso_fit ',Checks,' checks');
end.

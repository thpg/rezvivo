program RiderFacialHairTests;
{$mode objfpc}{$H+}
{ Run from the game directory. Exercise both real head bindings and
  every accessory LOD in memory, without a window or a GL context. }
uses {$ifdef unix}cthreads,{$endif} Classes,SysUtils,Math,CastleVectors,
  X3DNodes,X3DFields,TripoRig,RiderHeadAppearance,RiderSkinShader;

type
  TProbe=class
    Skin:TRiderSkin;
    Color:TVector4;
    Calls,Lookups,Meshes,Vertices,Triangles:Integer;
    Lift:Single;
    procedure SetRoots(const Value:TVector4);
    function Sample(const Point:TVector3):TVector4;
    procedure Visit(Node:TX3DNode);
  end;

procedure Check(OK:Boolean;const MessageText:string);
begin
  if not OK then raise Exception.Create(MessageText);
end;

procedure TProbe.SetRoots(const Value:TVector4);
begin
  Color:=Value;Inc(Calls);
end;

function TProbe.Sample(const Point:TVector3):TVector4;
begin
  Inc(Lookups);
  Result:=Skin.PortraitAttachment(Point);
end;

procedure TProbe.Visit(Node:TX3DNode);
var S:TShapeNode;Geo:TIndexedTriangleSetNode;C:TCoordinateNode;A:TFloatVertexAttributeNode;
  Pose:array[0..3]of TFloatVertexAttributeNode;
  N,I,J,K,Corner,Base:Integer;Used:array of Boolean;
  UV,Seed:TFloatVertexAttributeNode;Beard,Fine,Painted:Boolean;P:TVector3;Lightness:Single;
begin
  S:=TShapeNode(Node);
  Beard:=Pos('HeadBeardSurface_',S.X3DName)=1;
  Fine:=Pos('HeadBeardSurface_stubble_',S.X3DName)=1;
  if not Beard and (Pos('HeadMustacheSurface_',S.X3DName)<>1) then Exit;
  Painted:=Fine or (Pos('HeadBeardSurface_short_',S.X3DName)=1) or
    (not Beard and (Pos('HeadMustacheSurface_handlebar_',S.X3DName)<>1));
  Geo:=S.Geometry as TIndexedTriangleSetNode;
  C:=Geo.Coord as TCoordinateNode;N:=C.FdPoint.Count;
  Check((N>0)and((Geo.Normal as TNormalNode).FdVector.Count=N),'Invalid trimmed mesh');
  Check((Geo.FdIndex.Count>0)and(Geo.FdIndex.Count mod 3=0),'Invalid triangles');
  Inc(Meshes);Inc(Vertices,N);Inc(Triangles,Geo.FdIndex.Count div 3);
  UV:=nil;Seed:=nil;
  for I:=0 to 3 do Pose[I]:=nil;
  for I:=0 to Geo.FdAttrib.Count-1 do begin
    A:=Geo.FdAttrib[I] as TFloatVertexAttributeNode;
    Check(A.FdValue.Count=N*A.NumComponents,'Attribute size '+A.NameField);
    if A.NameField='haUV' then UV:=A;
    if A.NameField='haSeed' then Seed:=A;
    for K:=0 to 3 do if A.NameField='haPose'+IntToStr(K) then Pose[K]:=A;
  end;
  Check((UV<>nil)and(Seed<>nil),'Missing fibre attributes');
  for K:=0 to 3 do Check((Pose[K]<>nil)and(Pose[K].NumComponents=4),'Missing portrait shift');
  SetLength(Used,N);
  for I:=0 to Geo.FdIndex.Count div 3-1 do begin
    Base:=Geo.FdIndex.Items[I*3];
    for Corner:=0 to 2 do begin
      J:=Geo.FdIndex.Items[I*3+Corner];
      Check((J>=0)and(J<N),'Bad remap');Used[J]:=True;
      for K:=0 to 3 do
        Check(Pose[K].FdValue.Items[J*4+3]=Pose[K].FdValue.Items[Base*4+3],
          'A strand split as the jaw shape changed');
    end;
  end;
  for I:=0 to N-1 do begin
    Check(Used[I],'Unused hair vertex');
    P:=C.FdPoint.Items[I];Lightness:=Seed.FdValue.Items[I];
    Check((Lightness<0)=Painted,'Wrong portrait silhouette');
    Lightness:=Abs(Lightness);
    Check((not IsNan(P.X+P.Y+P.Z))and(Abs(P.X)+Abs(P.Y)+Abs(P.Z)<0.40),'Invalid head coordinate');
    if Beard then begin
      Check((Lightness>=2)and(Lightness<=5.001)and((Lightness>=3.5)=Fine),'Beard density');
      if UV.FdValue.Items[I*2+1]<0.001 then
        Check(P.Z>0.032,'A cheek strand starts behind the jaw');
    end else Check((Lightness>=0)and(Lightness<=1.001),'Moustache density');
    Lift:=Max(Lift,Pose[1].FdValue.Items[I*4+3]);
  end;
end;

procedure Exercise(const Name:string;Height:Single);
var Rig:TTripoRig;Parent:TTransformNode;Head:TRiderHeadAppearance;
  P:TProbe;Joint,Calls:Integer;Origin:TVector3;Hair:string;
begin
  Hair:=ExpandFileName('data/avatars/hair/'+Name);
  Rig:=TTripoRig.Create;P:=TProbe.Create;Parent:=TTransformNode.Create;
  Head:=nil;
  try
    Check(Rig.LoadFromFile(ExpandFileName('data/avatars/'+Name+'.glb')),'Load '+Name);
    Joint:=Rig.JointIndexByName('Head');Check(Joint>=0,'Missing head joint');
    Origin:=Vector3(Rig.BindWorld[Joint][12],Rig.BindWorld[Joint][13],Rig.BindWorld[Joint][14]);
    Head:=TRiderHeadAppearance.Create(Parent,Hair+'-head-parts.glb',Origin,Height/1.8);
    P.Skin:=TRiderSkin.Create(nil,Height,Hair+'-face.json',True,True);
    Head.BindFacialHair(@P.SetRoots);
    Check(P.Color.W=0,'Initial face has a shadow');
    Head.Select(rhwNone,rbFull,rmNone);
    Check((P.Color.W=Ord(rbFull))and(P.Color.X>0),'Missing root colour');
    Calls:=P.Calls;Head.Select(rhwCap,rbFull,rmNone);
    Check(P.Calls=Calls,'Cap change rewrote the face');
    Head.SetHairColor(Vector3(0.7,0.28,0.04));
    Check((P.Color.X>P.Color.Y)and(P.Color.Y>P.Color.Z)and(P.Calls=Calls+1),'Tint not propagated');
    Head.Select(rhwNone,rbShort,rmClassic);
    Check(P.Color.W=Ord(rbShort)+8*Ord(rmClassic),'Combined style');
    Head.Select(rhwNone,rbNone,rmPencil);
    Check(P.Color.W=8*Ord(rmPencil),'Moustache-only shadow');
    Head.Select(rhwNone,rbNone,rmNone);
    Check(P.Color.LengthSqr=0,'Colour leaked after removing facial hair');
    Head.FitToRig(Rig);
    Head.BindPortrait(Rig,@P.Sample);
    Head.Root.EnumerateNodes(TShapeNode,@P.Visit,False);
    Check(P.Meshes=21,'Not all facial hair styles and levels were checked');
    Check((P.Lookups>100)and(P.Lookups<2000),'Repeated skin samples');
    Check((P.Lift>0.008)and(P.Lift<0.020),'Chin did not follow animated portrait');
    WriteLn(Name,' meshes=',P.Meshes,' vertices=',P.Vertices,' triangles=',P.Triangles,
      ' sampled_skin_vertices=',P.Lookups,' max_lift_mm=',P.Lift*1000:0:2);
  finally
    Head.Free;Parent.FreeIfUnused;Rig.Free;P.Skin.Free;P.Free;
  end;
end;

begin
  Exercise('MEN',1.80);
  Exercise('FEM',1.70);
  WriteLn('RIDER_FACIAL_HAIR_OK');
end.

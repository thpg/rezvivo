unit RiderHeadAppearance;
{$mode objfpc}{$H+}
interface
uses RiderShaderSharing, Classes,X3DNodes,X3DFields,CastleVectors,fpjson,TripoRig,RiderFace;
type
  TRiderHeadwear=(rhwNone,rhwHelmet,rhwBandana,rhwCap);
  TRiderBeard=(rbNone,rbStubble,rbShort,rbFull,rbGoatee);
  TRiderMustache=(rmNone,rmPencil,rmClassic,rmHandlebar);
  THeadSimulationState=record
    HairColor,ClothColor,LastFace:TVector3;
    LastBlink:Single;
    Headwear:TRiderHeadwear;
    Beard:TRiderBeard;
    Mustache:TRiderMustache;
  end;
  TPortraitAttachment=function(const BindPosition:TVector3):TVector4 of object;
  TFacialHairSetter=procedure(const Value:TVector4) of object;
  TRiderHeadAppearance=class
  private
    type TFitRoot=record
      Id:array[0..2]of Integer;
      Weight:TVector3;
      Limit:Integer; { first vertex of the next strip }
    end;
    TFitShape=record
      Geometry:TIndexedTriangleSetNode;
      Pose:array[0..3]of TFloatVertexAttributeNode;
      Roots:array of TFitRoot;
      Offsets:array of TVector3;
    end;
    var
    FFits:array of TFitShape;
    FFitData:TMemoryStream;
    FRoot:TMatrixTransformNode;
    FParts:TX3DRootNode;
    FHead:TVector3;
    FScale:Single;
    FHeadwear:TRiderHeadwear;
    FBeard:TRiderBeard;
    FMustache:TRiderMustache;
    FHeadNodes:array[TRiderHeadwear]of TTransformNode;
    FBeardNodes:array[TRiderBeard]of TTransformNode;
    FMustacheNodes:array[TRiderMustache]of TTransformNode;
    FHairColors,FClothColors:array of TSFVec3f;
    FHairAppearance:TAppearanceNode;
    FClothAppearance:array[0..2] of TAppearanceNode;
    FFaceField,FAnimeLookField:TSFVec4f;
    FLastBlink:Single;
    FAtlasPath:String;
    FHairColor,FClothColor,FLastFace,FMouth,FJaw:TVector3;
    FBuildKind:Integer;
    FFacialHairSetter:TFacialHairSetter;
    procedure UpdateFacialHair;
    procedure AttachMaterial(Node:TX3DNode);
    procedure AttachFit(Node:TX3DNode);
    procedure ConfigureLod(Node:TTransformNode);
  public
    procedure CaptureSimulation(var State:THeadSimulationState);
    procedure RestoreSimulation(const State:THeadSimulationState);
    constructor Create(Parent:TAbstractGroupingNode;const Path:String;
      const Head:TVector3;Scale:Single);
    procedure BindPortrait(Rig:TTripoRig;Sample:TPortraitAttachment);
    procedure SetAnimeLook(const Value:TVector4);
    procedure BindFacialHair(Setter:TFacialHairSetter);
    procedure Follow(const Matrix:TMatrix4);
    procedure Select(Headwear:TRiderHeadwear;Beard:TRiderBeard;Mustache:TRiderMustache);
    procedure SetHairColor(const Color:TVector3);
    procedure SetClothColor(const Color:TVector3);
    procedure UpdateFace(Face:TRiderFace);
    procedure FitToRig(Rig:TTripoRig);
    procedure DebugJson(Result:TJSONObject);
    property Root:TMatrixTransformNode read FRoot;
  end;
function HeadwearId(V:TRiderHeadwear):String;
function HeadwearCaption(V:TRiderHeadwear):String;
function ParseHeadwear(const S:String):TRiderHeadwear;
function BeardId(V:TRiderBeard):String;
function BeardCaption(V:TRiderBeard):String;
function ParseBeard(const S:String):TRiderBeard;
function MustacheId(V:TRiderMustache):String;
function MustacheCaption(V:TRiderMustache):String;
function ParseMustache(const S:String):TRiderMustache;
implementation
uses SysUtils,Math,CharacterAssetLibrary,CharacterModelLibrary,CastleURIUtils,CastleRenderOptions,CastleRenderContext,RiderHairMaterial,SceneDaylight,ActorScreenMaterial;
const
  HeadIds:array[TRiderHeadwear]of String=('none','helmet','bandana','cap');
  HeadNames:array[TRiderHeadwear]of String=('No headwear','Helmet','Bandana','Cycling cap');
  BeardIds:array[TRiderBeard]of String=('none','stubble','short','full','goatee');
  BeardNames:array[TRiderBeard]of String=('Clean shaven','Stubble','Short beard','Full beard','Goatee');
  MustacheIds:array[TRiderMustache]of String=('none','pencil','classic','handlebar');
  MustacheNames:array[TRiderMustache]of String=('No mustache','Pencil mustache','Classic mustache','Handlebar mustache');
function HeadwearId(V:TRiderHeadwear):String;begin Result:=HeadIds[V] end;
function HeadwearCaption(V:TRiderHeadwear):String;begin Result:=HeadNames[V] end;
function ParseHeadwear(const S:String):TRiderHeadwear;
var V:TRiderHeadwear;
begin for V:=Low(V)to High(V)do if SameText(S,HeadIds[V])then Exit(V);Result:=rhwHelmet end;
function BeardId(V:TRiderBeard):String;begin Result:=BeardIds[V] end;
function BeardCaption(V:TRiderBeard):String;begin Result:=BeardNames[V] end;
function ParseBeard(const S:String):TRiderBeard;
var V:TRiderBeard;
begin for V:=Low(V)to High(V)do if SameText(S,BeardIds[V])then Exit(V);Result:=rbNone end;
function MustacheId(V:TRiderMustache):String;begin Result:=MustacheIds[V] end;
function MustacheCaption(V:TRiderMustache):String;begin Result:=MustacheNames[V] end;
function ParseMustache(const S:String):TRiderMustache;
var V:TRiderMustache;
begin for V:=Low(V)to High(V)do if SameText(S,MustacheIds[V])then Exit(V);Result:=rmNone end;

function LinearColor(const C:TVector3):TVector3;
var I:Integer;V:Single;
begin
  for I:=0 to 2 do begin V:=EnsureRange(C.Data[I],0,1);
    if V<=0.04045 then Result.Data[I]:=V/12.92 else Result.Data[I]:=Power((V+0.055)/1.055,2.4) end;
end;

constructor TRiderHeadAppearance.Create(Parent:TAbstractGroupingNode;
  const Path:String;const Head:TVector3;Scale:Single);
var H:TRiderHeadwear;B:TRiderBeard;M:TRiderMustache;N:TX3DNode;FitPath:String;
  function Find(const Name:String):TTransformNode;
  var Node:TX3DNode;
  begin
    Node:=FParts.TryFindNodeByName(TTransformNode,Name,False);
    if Node is TTransformNode then Result:=TTransformNode(Node) else Result:=nil;
  end;
begin
  inherited Create;FHead:=Head;FScale:=Scale;
  FAtlasPath:=ExtractFilePath(Path)+'strands.png';FLastFace:=Vector3(-1,-1,-1);
  FRoot:=TMatrixTransformNode.Create('RiderHeadAppearance');
  FHairColor:=Vector3(0.26,0.17,0.105);FClothColor:=Vector3(1,1,1);
  FMouth:=Vector3(0,-0.023,0.125);FJaw:=Vector3(0,0.008,-0.001);
  if FileExists(Path)then begin
    AcquireCharacterRoot(Path,FParts);FRoot.AddChildren(FParts);
    N:=Find('HeadMouth');if N<>nil then FMouth:=TTransformNode(N).Translation;
    N:=Find('HeadJawPivot');if N<>nil then FJaw:=TTransformNode(N).Translation;
    for H:=rhwBandana to High(H)do begin
      FHeadNodes[H]:=Find('Headwear_'+HeadIds[H]);FBuildKind:=0;
      if FHeadNodes[H]<>nil then FHeadNodes[H].EnumerateNodes(TShapeNode,@AttachMaterial,False);
    end;
    for B:=rbStubble to High(B)do begin
      FBeardNodes[B]:=Find('HeadBeard_'+BeardIds[B]);FBuildKind:=Ord(B);
      if FBeardNodes[B]<>nil then begin
        FBeardNodes[B].EnumerateNodes(TShapeNode,@AttachMaterial,False);
        ConfigureLod(FBeardNodes[B]);
      end;
    end;
    for M:=rmPencil to High(M)do begin
      FMustacheNodes[M]:=Find('HeadMustache_'+MustacheIds[M]);FBuildKind:=4+Ord(M);
      if FMustacheNodes[M]<>nil then begin
        FMustacheNodes[M].EnumerateNodes(TShapeNode,@AttachMaterial,False);
        ConfigureLod(FMustacheNodes[M]);
      end;
    end;
    FitPath:=ChangeFileExt(Path,'.fit.bin');
    if FileExists(FitPath)then begin
      FFitData:=CharacterHeadFitReader(FitPath);
      try
        FParts.EnumerateNodes(TShapeNode,@AttachFit,False);
      finally FreeAndNil(FFitData) end;
    end;
  end;
  Select(rhwHelmet,rbNone,rmNone);Follow(TMatrix4.Identity);Parent.AddChildren(FRoot);
end;

procedure TRiderHeadAppearance.ConfigureLod(Node:TTransformNode);
var L:TLODNode;Child:TAbstractChildNode;
begin
  if Node.FdChildren.Count<>3 then Exit;
  L:=TLODNode.Create(Node.X3DName+'_Detail');
  L.FdCenter.Value:=FMouth;L.FdRange.Send([1.25,4.5]);
  while Node.FdChildren.Count>0 do begin
    Child:=TAbstractChildNode(Node.FdChildren[0]);L.AddChildren(Child);Node.RemoveChildren(Child);
  end;
  Node.AddChildren(L);
end;

procedure TRiderHeadAppearance.AttachFit(Node:TX3DNode);
type TRow=packed record Id:array[0..2]of LongWord;Data:array[0..23]of Single end;
var S:TShapeNode;I,J,K,F:Integer;Count,Vertices:LongWord;NameSize:Word;Name:String;
  Geo:TIndexedTriangleSetNode;Row:TRow;
  UV,Flow,Seed:TFloatVertexAttributeNode;
  Remap:array of Integer;
  Coord:TCoordinateNode;Normals:TNormalNode;
  Dest,RootCount:Integer;
  Keep,NewRoot:Boolean;
  Anchor:TFitRoot;
  Offset,Origin:TVector3;
  IsBeard,IsStubble,Goatee,Short,Pencil,Handlebar:Boolean;
  Dye,LengthScale,PrevSeed,Under,Drop:Single;
  procedure ShapeWhisker(J:Integer);
  var X,Y,Z,Border,Top,Amount,Along,Bleed,Cheek:Single;
  begin
    { All vertices of a strand refer to the same point on the skin.
      Classify that root on the original mesh, before any face refit.
      Cropping individual corners instead would leave detached tips. }
    if NewRoot then begin
      Origin:=Coord.FdPoint.Items[J]-Offset;
      X:=Abs(Origin.X);Y:=Origin.Y;Z:=Origin.Z;
      Border:=0.038+0.013*EnsureRange((Y+0.016)/0.029,0,1);
      Keep:=(Z>Border+0.004*(PrevSeed-0.47));
      Cheek:=EnsureRange((0.85*(X+0.65*(FMouth.Z-Z))-0.015)/0.079,0,1);
      Top:=FMouth.Y-0.017+0.056*Cheek*Cheek*(3-2*Cheek);
      Amount:=EnsureRange((Top-Y+0.006)/0.023,0,1);
      Amount:=Amount*Amount*(3-2*Amount);
      Bleed:=EnsureRange((Z-Border)*75,0,1);
      LengthScale:=(0.33+0.67*Amount)*(0.65+0.35*Bleed);
      Under:=EnsureRange((FMouth.Y-0.017-Y)/0.017,0,1)*EnsureRange((Z-0.065)/0.017,0,1);
      if Goatee then begin
        Keep:=Keep and (Z>FMouth.Z-0.025+0.29*X) and (X<0.031);
        Under:=Max(Under,EnsureRange((FMouth.Z-0.006-Z)/0.015,0,1));
      end;
      Drop:=0.008+0.0038*PrevSeed;
      if Short then Drop:=0.003+0.0016*PrevSeed;
      Dye:=0.75*Amount*Bleed+0.25*PrevSeed;
      if Goatee then Dye:=Dye*EnsureRange((0.034-X)/0.016,0,1);
      { 0..1 for the moustache, 2..3 for beard, 4..5 for stubble. }
      if IsStubble then Dye:=Dye+4 else Dye:=Dye+2;
    end;
    if not Keep then Exit;
    Along:=Row.Data[7];
    Offset:=Offset*(1-(1-LengthScale)*(0.24+0.76*Along));
    if not IsStubble then begin
      Offset.Z:=Offset.Z-Offset.Y*(0.041+0.094*PrevSeed);
      if (Under>0) and (Along>0) then begin
        Bleed:=Under*Along;
        Offset.Z:=Offset.Z*(1-0.76*Bleed);
        Offset.X:=Offset.X*(1-0.76*Bleed);
        Offset.Y:=Offset.Y-Under*Max(0,Offset.Y+Drop*Along);
      end;
      Offset.X:=Offset.X+Offset.Y*EnsureRange(Origin.X*1.82,-0.12,0.12);
      Offset.X:=Offset.X+0.0019*(4*Along*(1-Along))*(PrevSeed-0.5);
    end;
  end;
  procedure ShapeMustache(J:Integer);
  var X,Y,W,Along,Curl,Edge:Single;
  begin
    if NewRoot then begin
      Origin:=Coord.FdPoint.Items[J]-Offset;
      X:=Abs(Origin.X);Y:=Origin.Y-FMouth.Y;
      Edge:=0.0305+0.003*(PrevSeed-0.5);
      if Pencil then Edge:=Edge-0.002;
      if Handlebar then Edge:=0.035;
      Keep:=(Origin.Z>FMouth.Z-0.025)and(X<Edge)and((Y<0.0158+0.0015*PrevSeed)or Handlebar);
      W:=EnsureRange((0.020-Y)/0.010,0,1)*EnsureRange((Edge-X)*125,0,1);
      Dye:=0.13+0.39*PrevSeed+0.48*W;
      if Handlebar and (X>0.021) then Dye:=Max(Dye,0.46+0.38*PrevSeed);
      LengthScale:=EnsureRange((X-0.003)/0.019,0,1);
    end;
    if not Keep then Exit;
    Along:=Row.Data[7];
    { Sweep outward at the corners. The central locks grow down
      from the philtrum. Leave the sculpted handlebar tips free. }
    Curl:=0;
    if Handlebar then Curl:=EnsureRange((Abs(Origin.X)-0.02)*125,0,1);
    W:=Along*(1-Curl);
    Offset.X:=Offset.X*(1-W*(0.91-0.33*LengthScale));
    Offset.X:=Offset.X-0.0007*Sign(Origin.X)*W*(1-LengthScale);
    Offset.X:=Offset.X+W*(PrevSeed-0.5)*(0.0017+0.0012*(1-Along));
    Offset.Z:=Offset.Z+0.0016*W*(1-LengthScale)*(1-0.55*Along);
    if Pencil then begin
      Offset.Y:=Offset.Y+W*(FMouth.Y+0.0105-0.0020*LengthScale-Origin.Y+0.0016*(PrevSeed-0.5));
      Offset.Z:=Offset.Z+0.0009*W;
    end
    else begin
      Offset.Y:=Offset.Y+W*(0.0018*(PrevSeed-0.48)-0.0019*(1-LengthScale));
      Offset.Y:=Max(Offset.Y,Min(0,FMouth.Y+0.0054-0.0047*LengthScale+0.0023*(PrevSeed-0.5)-Origin.Y));
    end;
  end;
  procedure TrimStrands;
  var A,B,C,T,D:Integer;
  begin
    { Discard unused strips from the vertex arrays as well. This keeps
      an unreferenced root out of all later refits and normal passes. }
    D:=0;
    for T:=0 to Geo.FdIndex.Count div 3-1 do begin
      A:=Remap[Geo.FdIndex.Items[T*3]];
      B:=Remap[Geo.FdIndex.Items[T*3+1]];
      C:=Remap[Geo.FdIndex.Items[T*3+2]];
      if (A<0)or(B<0)or(C<0) then Continue;
      Geo.FdIndex.Items[D]:=A;Geo.FdIndex.Items[D+1]:=B;Geo.FdIndex.Items[D+2]:=C;
      Inc(D,3);
    end;
    Geo.FdIndex.Count:=D;
    Coord.FdPoint.Count:=Dest;
    Normals.FdVector.Count:=Dest;
    SetLength(FFits[F].Offsets,Dest);
  end;
  function Attribute(const Name:String;Components:Integer):TFloatVertexAttributeNode;
  begin
    Result:=TFloatVertexAttributeNode.Create;Result.NameField:=Name;Result.NumComponents:=Components;
    Geo.FdAttrib.Add(Result);
  end;
begin
  S:=TShapeNode(Node);if not(S.Geometry is TIndexedTriangleSetNode)then Exit;
  FFitData.Position:=0;FFitData.ReadBuffer(Count,4);
  if (Count=0)or(Count>128) then raise Exception.Create('Invalid head binding shape count');
  for I:=0 to Count-1 do begin
    FFitData.ReadBuffer(NameSize,2);if (NameSize=0)or(NameSize>512) then raise Exception.Create('Invalid head binding name');
    SetLength(Name,NameSize);if NameSize>0 then FFitData.ReadBuffer(Name[1],NameSize);
    FFitData.ReadBuffer(Vertices,4);
    if Int64(Vertices)*SizeOf(TRow)>FFitData.Size-FFitData.Position then raise Exception.Create('Truncated head binding');
    if Pos(Name,S.X3DName)<>1 then begin FFitData.Seek(Int64(Vertices)*SizeOf(TRow),soCurrent);Continue end;
    Geo:=TIndexedTriangleSetNode(S.Geometry);
    Coord:=TCoordinateNode(Geo.Coord);Normals:=TNormalNode(Geo.Normal);
    if (Normals=nil)or(Vertices<>Normals.FdVector.Count)or(Vertices<>Coord.FdPoint.Count)then raise Exception.Create('Head binding vertex mismatch: '+Name);
    F:=Length(FFits);SetLength(FFits,F+1);FFits[F].Geometry:=Geo;
    SetLength(FFits[F].Offsets,Vertices);
    SetLength(FFits[F].Roots,Vertices div 6+1);Geo.Solid:=False;
    UV:=Attribute('haUV',2);Flow:=Attribute('haFlow',3);
    Seed:=Attribute('haSeed',1);
    for J:=0 to 3 do FFits[F].Pose[J]:=Attribute('haPose'+IntToStr(J),4);
    IsBeard:=Pos('HeadBeardSurface_',Name)=1;
    IsStubble:=Pos('HeadBeardSurface_stubble_',Name)=1;
    Short:=Pos('HeadBeardSurface_short_',Name)=1;
    Goatee:=Pos('HeadBeardSurface_goatee_',Name)=1;
    Dest:=0;RootCount:=0;Keep:=True;PrevSeed:=-1;
    Pencil:=Pos('HeadMustacheSurface_pencil_',Name)=1;
    Handlebar:=Pos('HeadMustacheSurface_handlebar_',Name)=1;
    Anchor:=Default(TFitRoot);
    SetLength(Remap,Vertices);
    for J:=0 to Integer(Vertices)-1 do begin
      FFitData.ReadBuffer(Row,SizeOf(Row));
      { A strip shares one attachment, including on the two coarse
        meshes. Respect different triangle weights even if two random
        seeds coincide. Never depend on a fixed number of corners. }
      NewRoot:=(J=0)or(PrevSeed<>Row.Data[11]);
      if not NewRoot then
        for K:=0 to 2 do
          if (Anchor.Id[K]<>Integer(Row.Id[K]))or(Anchor.Weight.Data[K]<>Row.Data[K]) then begin
            NewRoot:=True;Break;
          end;
      if NewRoot then begin
        PrevSeed:=Row.Data[11];
        for K:=0 to 2 do begin
          Anchor.Id[K]:=Row.Id[K];Anchor.Weight.Data[K]:=Row.Data[K];
        end;
      end;
      Offset:=Vector3(Row.Data[3],Row.Data[4],Row.Data[5]);
      if IsBeard then ShapeWhisker(J) else ShapeMustache(J);
      if not Keep then begin Remap[J]:=-1;Continue end;
      Remap[J]:=Dest;
      if J<>Dest then begin
        Coord.FdPoint.Items[Dest]:=Coord.FdPoint.Items[J];
        Normals.FdVector.Items[Dest]:=Normals.FdVector.Items[J];
      end;
      if NewRoot then begin
        if RootCount=Length(FFits[F].Roots) then SetLength(FFits[F].Roots,RootCount*2);
        FFits[F].Roots[RootCount]:=Anchor;
        Inc(RootCount);
      end;
      FFits[F].Roots[RootCount-1].Limit:=Dest+1;
      FFits[F].Offsets[Dest]:=Offset;
      for K:=0 to 2 do Flow.FdValue.Items.Add(Row.Data[K+8]);
      for K:=0 to 1 do UV.FdValue.Items.Add(Row.Data[K+6]);
      for K:=0 to 3 do with FFits[F].Pose[K].FdValue.Items do begin
        Add(Row.Data[12+3*K]);Add(Row.Data[13+3*K]);Add(Row.Data[14+3*K]);
        Add(0);
      end;
      { The sign marks hair that lies flat enough to paint directly
        on the face in the illustrated style. }
      if Short or IsStubble or (not IsBeard and not Handlebar) then
        Seed.FdValue.Items.Add(-Dye)
      else Seed.FdValue.Items.Add(Dye);
      Inc(Dest);
    end;
    SetLength(FFits[F].Roots,RootCount);
    if Dest<Integer(Vertices) then TrimStrands;
    Break;
  end;
end;

procedure TRiderHeadAppearance.FitToRig(Rig:TTripoRig);
var I,J,K,A,B,C:Integer;Geo:TIndexedTriangleSetNode;Coord:TCoordinateNode;Normals:TNormalNode;
  P,N:TVector3;V:^TFitRoot;R:Integer;
  HeadJoint:Integer;
  X,Y,Z,HalfWidth,Fit:Single;
begin
  if Rig=nil then Exit;
  FLastFace:=Vector3(-1,-1,-1);
  { The cap was authored around the base scalp. Measure the temples after
    the body morph, once per fit, in the cap's 1.8 m reference space.
    Keep the crown height, visor angle and the other headwear unchanged. }
  if (FHeadNodes[rhwCap]<>nil) and (FScale>0.0001) then begin
    HeadJoint:=Rig.JointIndexByName('Head');
    HalfWidth:=0;
    if HeadJoint>=0 then
    for I:=0 to Min(Rig.VertexCount,Length(Rig.Joints))-1 do begin
      if Rig.Joints[I][0]<>HeadJoint then Continue;
      Y:=(Rig.Positions[I].Y-FHead.Y)/FScale;
      if (Y<0.070)or(Y>0.121)then Continue;
      Z:=(Rig.Positions[I].Z-FHead.Z)/FScale;
      if (Z< -0.02)or(Z>0.102)then Continue;
      X:=Abs((Rig.Positions[I].X-FHead.X)/FScale);
      if (X>HalfWidth)and(X<0.093)then HalfWidth:=X;
    end;
    { 76 mm inside half-width, 4.5 mm for the lining and curved sides. }
    Fit:=EnsureRange((HalfWidth+0.0045)/0.076,1.0,1.14);
    FHeadNodes[rhwCap].Scale:=Vector3(Fit,1,1);
  end;
  for I:=0 to High(FFits)do begin
    Geo:=FFits[I].Geometry;Coord:=TCoordinateNode(Geo.Coord);Normals:=TNormalNode(Geo.Normal);
    J:=0;
    for R:=0 to High(FFits[I].Roots)do begin
      V:=@FFits[I].Roots[R];P:=TVector3.Zero;
      for K:=0 to 2 do begin
        A:=V^.Id[K];if(A<0)or(A>=Rig.VertexCount)then Exit;
        P:=P+Vector3(Rig.Positions[A].X,Rig.Positions[A].Y,Rig.Positions[A].Z)*V^.Weight.Data[K];
      end;
      P:=(P-FHead)/FScale;
      while J<V^.Limit do begin
        Coord.FdPoint.Items[J]:=P+FFits[I].Offsets[J];
        Normals.FdVector.Items[J]:=TVector3.Zero;
        Inc(J);
      end;
    end;
    for J:=0 to Geo.FdIndex.Count div 3-1 do begin
      A:=Geo.FdIndex.Items[J*3];B:=Geo.FdIndex.Items[J*3+1];C:=Geo.FdIndex.Items[J*3+2];
      N:=TVector3.CrossProduct(Coord.FdPoint.Items[B]-Coord.FdPoint.Items[A],Coord.FdPoint.Items[C]-Coord.FdPoint.Items[A]);
      Normals.FdVector.Items[A]:=Normals.FdVector.Items[A]+N;
      Normals.FdVector.Items[B]:=Normals.FdVector.Items[B]+N;
      Normals.FdVector.Items[C]:=Normals.FdVector.Items[C]+N;
    end;
    for J:=0 to Normals.FdVector.Count-1 do Normals.FdVector.Items[J]:=Normals.FdVector.Items[J].Normalize;
    Coord.FdPoint.Changed;Normals.FdVector.Changed;
  end;
end;

{ Curve the short cycling visor and its edging together on the private
  copy of the head asset. The inner edge goes under the crown, with the
  front of the dark binding tucked in so it cannot pierce the cloth. }
procedure ShapeCapPart(Sh:TShapeNode;Hem:Boolean);
var Geo:TIndexedTriangleSetNode;C:TCoordinateNode;Norm:TNormalNode;
  P,N:TVector3;I:Integer;X,T,Blend:Single;
  function Ramp(V:Single):Single;inline;
  begin
    V:=EnsureRange(V,0,1); Result:=V*V*(3-2*V);
  end;
begin
  if not (Sh.Geometry is TIndexedTriangleSetNode) then Exit;
  Geo:=TIndexedTriangleSetNode(Sh.Geometry);
  if not (Geo.Coord is TCoordinateNode) or not (Geo.Normal is TNormalNode) then Exit;
  C:=TCoordinateNode(Geo.Coord); Norm:=TNormalNode(Geo.Normal);
  if Norm.FdVector.Count<>C.FdPoint.Count then Exit;
  for I:=0 to C.FdPoint.Count-1 do begin
    P:=C.FdPoint.Items[I];
    if Hem then begin
      T:=Ramp((P.Z-0.041)/0.046);
      P.X:=P.X*(1-0.047*T);P.Z:=P.Z-0.003*T;
    end else begin
      X:=P.X/0.082;
      T:=Ramp((Sqrt(Sqr(P.X*2.08)+Sqr(P.Z-0.026))-0.128)/0.039);
      Blend:=Ramp((Abs(P.X)-0.043)/0.025);
      P.Y:=P.Y+0.0031-0.0082*X*X+0.0025*(1-T)*Blend;
      P.X:=P.X*(0.96+0.04*T);
      N:=Norm.FdVector.Items[I];
      N.X:=N.X+0.20*X*N.Y;
      Norm.FdVector.Items[I]:=N.Normalize;
    end;
    C.FdPoint.Items[I]:=P;
  end;
end;

procedure TRiderHeadAppearance.AttachMaterial(Node:TX3DNode);
var Sh:TShapeNode;App:TAppearanceNode;Mat:TPhysicalMaterialNode;
  E:TEffectNode;V,F:TEffectPartNode;Color:TSFVec3f;Tex:TImageTextureNode;
  TextureField:TSFNode; Kind:Integer;
begin
  Sh:=TShapeNode(Node);Kind:=0;
  if FBuildKind=0 then begin
    if (Sh.Appearance=nil)or(Sh.Appearance.Material=nil)then Exit;
    if Pos('CyclingCapHem_',Sh.X3DName)=1 then begin ShapeCapPart(Sh,True); Exit end;
    if Pos('VisorEdge_',Sh.X3DName)=1 then begin ShapeCapPart(Sh,False); Exit end;
    { One material per garment part per character. The six raised seams
      share the dye of the crown. glTF keeps the material name on
      Appearance, older files on PhysicalMaterial. }
    if (Pos('HeadStitch',Sh.Appearance.X3DName)=1)or
       (Pos('HeadStitch',Sh.Appearance.Material.X3DName)=1)then Kind:=1
    else if Pos('CyclingCapVisor_',Sh.X3DName)=1 then begin
      ShapeCapPart(Sh,False);Kind:=2;
    end
    else if (Pos('HeadCloth',Sh.Appearance.X3DName)=1)or
       (Pos('HeadCloth',Sh.Appearance.Material.X3DName)=1)then Kind:=0
    else Exit;
    if FClothAppearance[Kind]<>nil then begin
      Sh.Appearance:=FClothAppearance[Kind];
      Exit;
    end;
  end else if FHairAppearance<>nil then begin Sh.Appearance:=FHairAppearance;Exit end;
  App:=TAppearanceNode.Create;Mat:=TPhysicalMaterialNode.Create;
  Mat.BaseColor:=Vector3(1,1,1);Mat.Metallic:=0;Mat.Roughness:=0.75;App.Material:=Mat;
  E:=TEffectNode.Create;E.Language:=slGLSL;E.UniformMissing:=umIgnore;App.FdEffects.Add(E);
  V:=TEffectPartNode.Create;V.ShaderType:=stVertex;
  F:=TEffectPartNode.Create;F.ShaderType:=stFragment;
  if FBuildKind=0 then begin
    FClothAppearance[Kind]:=App;
    E.AddCustomField(TSFFloat.Create(E,True,'haPart',Kind));
    Color:=TSFVec3f.Create(E,True,'haColor',LinearColor(FClothColor));E.AddCustomField(Color);
    SetLength(FClothColors,Length(FClothColors)+1);FClothColors[High(FClothColors)]:=Color;
    V.Contents:='varying vec3 haRest;void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n){haRest=p.xyz;}';
    F.Contents:=
      'uniform vec3 haColor;uniform float haPart;varying vec3 haRest;'+#10+
      'float haSeam(float x,float width){float u=x/width;return exp2(-u*u);}'+#10+
      'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){'+#10+
      ' vec3 q=haRest-vec3(0.,.065,-.003);'+#10+
      ' float r=length(q.xz),h=q.y+.069*r-.16*q.z;'+#10+
      ' float pixel=max(length(dFdx(q)),length(dFdy(q)));'+#10+
      ' float closeHat=1.-smoothstep(.00056,.00174,pixel);'+#10+
      ' float seam=min(abs(q.x),abs(abs(q.x)*.495-abs(q.z)*.87+sign(q.x*q.z)*.043*r));'+#10+
      ' float warp=sin(55.*q.x-48.*q.z+17.*q.y)+.4*sin(134.*q.x+111.*q.z);'+#10+
      ' float edge=h+.002*warp;'+#10+
      ' float side=smoothstep(.08,.127,q.z);'+#10+
      ' float along=haRest.x+q.z*.38+.45*q.y;'+#10+
      ' vec3 dye=haColor;'+#10+
      ' float tone=1.;'+#10+
      ' if(haPart<.5){'+#10+
      '   float crown=1.-smoothstep(.082,.107,q.y);'+#10+
      '   float crinkle=.66*sin(690.*edge)+.34*sin(970.*edge+.75*warp);'+#10+
      '   tone=.90+.051*warp+.082*crinkle*haSeam(h-.012,.019);'+#10+
      '   tone*=1.-.35*haSeam(seam,.0028)*crown-.23*haSeam(h,.004);'+#10+
      '   tone*=1.-.22*side*haSeam(h,.012);'+#10+
      '   float thread=haSeam(seam-.0029,.00044)*crown+haSeam(h-.0052,.00052);'+#10+
      '   tone+=closeHat*thread*(.063+.19*sin(2160.*(h+.28*r+seam)));'+#10+
      '   tone+=.055*haSeam(seam-.005,.0028)*crown;'+#10+
      ' }else if(haPart<1.5){'+#10+
      '   tone=.78+.17*closeHat*cos(2130.*(h-.38*r));'+#10+
      '   dye+=vec3(.004);'+#10+
      ' }else{'+#10+
      '   float rim=.082-length(vec2(q.x,.532*(haRest.z-.042)));'+#10+
      '   float lines=haSeam(rim-.0031,.00038)+haSeam(rim-.0059,.00038);'+#10+
      '   tone=.84-.19*haSeam(rim,.002)+.035*warp;'+#10+
      '   tone+=closeHat*lines*(-.091+.21*sin(1850.*(q.x+.39*q.z)));'+#10+
      ' }'+#10+
      ' float detail=1.-smoothstep(.00023,.00055,pixel);'+#10+
      ' vec2 uv=vec2(along*.79,haRest.y-.51*q.z)*870.;'+#10+
      ' float weave=sin(uv.x*6.283)*sin(uv.y*6.283);'+#10+
      ' float twill=sin((uv.x*.73-uv.y)*2.09+.37*warp);'+#10+
      ' c.rgb=dye*max(.18,tone+detail*(.115*weave+.021*twill));'+#10+
      '}'+#10+
      'void PLUG_rider_environment_specular(inout vec3 spec){spec=vec3(0.0);}';
  end else begin
    FHairAppearance:=App;App.AlphaMode:=amMask;App.AlphaCutoff:=0.12;App.AlphaToCoverage:=True;
    BindAnimePortrait(E);
    Color:=TSFVec3f.Create(E,True,'rhColor',LinearColor(FHairColor));E.AddCustomField(Color);
    SetLength(FHairColors,1);FHairColors[0]:=Color;
    FFaceField:=TSFVec4f.Create(E,True,'haFace',Vector4(0,0,0,0));E.AddCustomField(FFaceField);
    FAnimeLookField:=TSFVec4f.Create(E,True,'raLook',TVector4.Zero);E.AddCustomField(FAnimeLookField);
    Tex:=TImageTextureNode.Create('FacialHairStrands');Tex.SetUrl([FilenameToUriSafe(FAtlasPath)]);
    Tex.RepeatS:=False;Tex.RepeatT:=False;
    TextureField:=TSFNode.Create(E,True,'rhAtlas',[TImageTextureNode]);TextureField.Value:=Tex;E.AddCustomField(TextureField);
    V.Contents:=
      'attribute vec2 haUV;attribute vec3 haFlow;attribute float haSeed;'+#10+
      'attribute vec4 haPose0,haPose1,haPose2,haPose3;uniform vec4 haFace,raLook;uniform float rsAnimeFace;' + #10 + '#ifndef GL_ES' + #10 + 'uniform mat3 castle_NormalMatrix;' + #10 + '#endif' + #10 + ''+#10+
      'varying vec2 rhUV;varying vec3 rhFlow;varying float rhSeed;'+#10+
      'void PLUG_vertex_object_space_change(inout vec4 p,inout vec3 n){'+#10+
      ' if(rsAnimeFace>.5 && haSeed<0.){p.xyz=vec3(0.);return;}'+#10+
      ' float squint=(1.0-haFace.w)*min(1.0,0.49*haFace.y+0.39*haFace.y*haFace.y+0.75*haFace.z);'+#10+
      ' p.xyz+=haPose0.xyz*haFace.x+haPose1.xyz*haFace.y+haPose2.xyz*haFace.z+haPose3.xyz*squint;'+#10+
      ' if(rsAnimeFace>.5){'+#10+
      '   vec3 lift=vec3(haPose0.w,haPose1.w+haPose3.w*haFace.x,haPose2.w);'+#10+
      '   p.xyz+=lift*(vec3(1.)+raLook.w*vec3(.11,.285,.145));'+#10+
      ' }}'+#10+
      'void PLUG_vertex_eye_space(const vec4 v,const vec3 n){rhFlow=castle_NormalMatrix*haFlow;rhUV=haUV;rhSeed=abs(haSeed);}';
    F.Contents:=
      'uniform sampler2D rhAtlas;uniform vec3 rhColor;uniform float rsAnimeFace;varying vec2 rhUV;varying vec3 rhFlow;varying float rhSeed;'+#10+
      'vec3 rhTangent,rhAlbedo;float rhDetail=1.0,rhDensity=1.0;'+#10+
      'void PLUG_fragment_eye_space(const vec4 v,inout vec3 n){vec3 dx=dFdx(v.xyz),dy=dFdy(v.xyz);'+#10+
      ' vec3 g=cross(dx,dy);if(dot(g,g)>1e-18)n=normalize(g)*sign(dot(g,n));'+#10+
      ' vec3 t=dy*dFdx(rhUV.x)-dx*dFdy(rhUV.x);'+#10+
      ' rhTangent=normalize(dot(t,t)>1e-18?t:rhFlow+vec3(1e-7));'+#10+
      ' rhDetail=1.0-smoothstep(1.0,5.0,length(v.xyz));}'+#10+
      'void PLUG_main_texture_apply(inout vec4 c,const vec3 n){vec4 a=texture2D(rhAtlas,rhUV);'+#10+
      ' float beard=step(1.5,rhSeed),fine=step(3.5,rhSeed);'+#10+
      ' float shade=rhSeed-2.*(beard+fine);'+#10+
      ' float tip=smoothstep(.57,1.,rhUV.y);'+#10+
      ' float lane=8.*rhUV.x, px=fwidth(lane);'+#10+
      ' float brush=lane*21.99+.46*sin(rhUV.y*9.+shade*5.)+.72*rhUV.y;'+#10+
      ' float grain=(1.-smoothstep(.056,.22,px))*(.36*sin(brush)+.24*sin(brush*1.71+shade));'+#10+
      ' float taper=abs(fract(lane)-.5);'+#10+
      ' float mask=1.-smoothstep(.065-.046*tip,.33-.13*tip,taper);'+#10+
      ' float cover=a.a*smoothstep(.0,.065+.31*(1.-shade),rhUV.y);'+#10+
      ' cover*=mask*(.41+.60*shade-.28*tip-.16*fine+.63*grain-.08*(1.-beard));'+#10+
      ' float edge=max(fwidth(cover),.09);'+#10+
      ' if(rsAnimeFace>.5){'+#10+
      '   // Only the long beard and turned-up tips need a silhouette.'+#10+
      '   cover=a.a*smoothstep(.12,.34,rhUV.y)*smoothstep(.34,.62,shade);'+#10+
      ' }'+#10+
      ' c.a=clamp((cover-.30)/edge+.5,0.,1.);if(c.a<.12)discard;'+#10+
      ' vec3 tint=rhColor*vec3(1.,.86,.74)*(1.02-.40*shade)+vec3(.033,.023,.019)*(1.36-shade);'+#10+
      ' vec3 dye=rhColor*vec3(1.,.79,.61)*(1.09-.53*shade+.10*tip)+vec3(.035,.024,.018)*(1.76-1.49*shade+.42*fine);'+#10+
      ' dye*=max(.12,.32+.77*a.r+.88*grain+.155*sin(47.*shade));'+#10+
      ' rhDensity=.57-.32*shade;'+#10+
      ' rhAlbedo=mix(tint*(.48+a.r+.76*grain),dye,beard);'+#10+
      ' if(rsAnimeFace>.5){rhAlbedo=rhColor*vec3(.82,.74,.71)+vec3(.019,.017,.017);rhDensity=.09;}'+#10+
      ' c.rgb=rhAlbedo;}'+#10+
      ' void PLUG_rider_environment_specular(inout vec3 s){'+#10+
      '   s=min(s*.09,rhAlbedo*.21+vec3(.001));}'+#10+
      'void PLUG_material_metallic_roughness(inout float m,inout float r){m=0.0;r=0.70;}'+#10+
      { Give the longer strands the same warm shadow and ink protection
        as the painted roots. Their thin cards otherwise collect blue
        sky highlights and a separate outline on each edge. }
      'void PLUG_lighting_apply(inout vec4 c,const vec4 v,const vec3 n){'+#10+
      ' if(rsAnimeFace>.5){'+#10+
      '   vec3 k=vec3(.29,.62,.09);'+#10+
      '   float exposure=dot(max(vec3(.0),c.rgb),k)/max(.029,dot(rhAlbedo,k));'+#10+
      '   vec3 tint=mix(vec3(.62,.54,.58),vec3(.98,.92,.89),smoothstep(.14,.79,exposure));'+#10+
      '   c.rgb=mix(rhAlbedo*tint,c.rgb,.073);'+#10+
      ' }}'+#10+
      RiderHairLightShader(False)+PortraitDetailSurfaceFS;
  end;
  E.SetParts([V,F]);ShareRiderEffect(E);Sh.Appearance:=App;
end;

procedure TRiderHeadAppearance.Follow(const Matrix:TMatrix4);
begin FRoot.Matrix:=Matrix*TranslationMatrix(FHead)*ScalingMatrix(Vector3(FScale,FScale,FScale)) end;
procedure TRiderHeadAppearance.SetAnimeLook(const Value:TVector4);
begin
  if FAnimeLookField<>nil then FAnimeLookField.Send(Value);
end;

procedure TRiderHeadAppearance.BindPortrait(Rig:TTripoRig;Sample:TPortraitAttachment);
var I,J,K,A:Integer;Shift:array of TVector4;Ready:array of Boolean;
  V:^TFitRoot;P:TVector3;D:TVector4;R:Integer;
begin
  if (Rig=nil)or not Assigned(Sample)or(Length(FFits)=0) then Exit;
  { Bake the same change of jaw shape as the skin, before any body
    refits. All vertices in a lock use the barycentric weights of its
    root. The spare w channels follow the existing expression palette. }
  SetLength(Shift,Rig.VertexCount);SetLength(Ready,Rig.VertexCount);
  for I:=0 to High(FFits) do begin
    J:=0;
    for R:=0 to High(FFits[I].Roots) do begin
      V:=@FFits[I].Roots[R];D:=TVector4.Zero;
      for K:=0 to 2 do begin
        A:=V^.Id[K];
        if (A<0)or(A>=Rig.VertexCount) then Exit;
        if not Ready[A] then begin
          P:=Vector3(Rig.Positions[A].X,Rig.Positions[A].Y,Rig.Positions[A].Z);
          Shift[A]:=Sample(P);Ready[A]:=True;
        end;
        D:=D+Shift[A]*V^.Weight.Data[K];
      end;
      while J<V^.Limit do begin
        for K:=0 to 3 do FFits[I].Pose[K].FdValue.Items[4*J+3]:=D.Data[K];
        Inc(J);
      end;
    end;
  end;
end;

procedure TRiderHeadAppearance.BindFacialHair(Setter:TFacialHairSetter);
begin
  FFacialHairSetter:=Setter;
  UpdateFacialHair;
end;
procedure TRiderHeadAppearance.UpdateFacialHair;
var Dye:TVector3;Style:Integer;
begin
  if not Assigned(FFacialHairSetter) then Exit;
  { Low three bits select the beard, the rest select the moustache. }
  Style:=0;
  if FBeardNodes[FBeard]<>nil then Style:=Ord(FBeard);
  if FMustacheNodes[FMustache]<>nil then Inc(Style,8*Ord(FMustache));
  if Style=0 then FFacialHairSetter(TVector4.Zero)
  else begin
    Dye:=LinearColor(FHairColor);
    FFacialHairSetter(Vector4(Dye.X,Dye.Y,Dye.Z,Style));
  end;
end;
procedure TRiderHeadAppearance.Select(Headwear:TRiderHeadwear;Beard:TRiderBeard;Mustache:TRiderMustache);
var H:TRiderHeadwear;B:TRiderBeard;M:TRiderMustache;
begin
  FHeadwear:=Headwear;
  if (FBeard<>Beard)or(FMustache<>Mustache) then begin
    FBeard:=Beard;FMustache:=Mustache;UpdateFacialHair;
  end;
  for H:=Low(H)to High(H)do if FHeadNodes[H]<>nil then FHeadNodes[H].Visible:=H=Headwear;
  for B:=Low(B)to High(B)do if FBeardNodes[B]<>nil then FBeardNodes[B].Visible:=B=Beard;
  for M:=Low(M)to High(M)do if FMustacheNodes[M]<>nil then FMustacheNodes[M].Visible:=M=Mustache;
end;
procedure TRiderHeadAppearance.SetHairColor(const Color:TVector3);
var I:Integer;
begin
  FHairColor:=Color;for I:=0 to High(FHairColors)do FHairColors[I].Send(LinearColor(Color));
  if (FBeard<>rbNone)or(FMustache<>rmNone) then UpdateFacialHair;
end;
procedure TRiderHeadAppearance.SetClothColor(const Color:TVector3);
var I:Integer;
begin
  FClothColor:=Color;for I:=0 to High(FClothColors)do FClothColors[I].Send(LinearColor(Color));
end;
procedure TRiderHeadAppearance.UpdateFace(Face:TRiderFace);
begin
  if (Face=nil)or(FFaceField=nil)or((FBeard=rbNone)and(FMustache=rmNone))then Exit;
  if ((Face.Controls-FLastFace).LengthSqr<1e-12)and(Abs(Face.EyeControls.X-FLastBlink)<1e-6)then Exit;
  FLastFace:=Face.Controls;FLastBlink:=Face.EyeControls.X;
  FFaceField.Send(Vector4(FLastFace.X,FLastFace.Y,FLastFace.Z,FLastBlink));
end;
procedure TRiderHeadAppearance.DebugJson(Result:TJSONObject);
begin
  Result.Add('headwear',HeadwearId(FHeadwear));Result.Add('beard',BeardId(FBeard));
  Result.Add('mustache',MustacheId(FMustache));Result.Add('head_parts_loaded',FParts<>nil);
  Result.Add('head_fit_shapes',Length(FFits));
  Result.Add('headwear_color',TJSONArray.Create([FClothColor.X,FClothColor.Y,FClothColor.Z]));
  Result.Add('headwear_color_materials',Length(FClothColors));
end;
procedure TRiderHeadAppearance.CaptureSimulation(var State:THeadSimulationState);
begin
  State.HairColor:=FHairColor;State.ClothColor:=FClothColor;
  State.LastFace:=FLastFace;State.LastBlink:=FLastBlink;
  State.Headwear:=FHeadwear;State.Beard:=FBeard;State.Mustache:=FMustache;
end;
procedure TRiderHeadAppearance.RestoreSimulation(const State:THeadSimulationState);
begin
  { The actor material block already contains the corresponding pigment. }
  FBeard:=State.Beard;FMustache:=State.Mustache;
  Select(State.Headwear,State.Beard,State.Mustache);
  FHairColor:=State.HairColor;FClothColor:=State.ClothColor;
  FLastFace:=State.LastFace;FLastBlink:=State.LastBlink;
end;
end.

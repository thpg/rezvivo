unit RiderBodyMorph;

{$mode objfpc}{$H+}

{ Authored static shape fields. Applied only on profile changes, before GPU
  skinning; pose animation and facial animation keep their existing paths. }
interface

uses Classes, SysUtils, Math, fpjson, CastleVectors, X3DNodes,
  TripoRig, RiderBodyParameters, RiderTorsoFit, CharacterSurfaceSearch, CharacterMorphLibrary;

const RiderNeckBack = 0.014;

type
  TRiderMorphVectors = TCharacterMorphVectors;
  TRiderMorphFields = TCharacterMorphFields;
  TRiderMorphFitState=record
    Last:TRiderBodyParameters;
    Applied:Boolean;
    Revision:Cardinal;
    InseamFitted,SeatFitted:TVector3;
  end;
  TRiderBodyMorph = class
  private
    type
      TVectors = TRiderMorphVectors;
      TShape = record
        Geometry: TAbstractComposedGeometryNode;
        Coord: TCoordinateNode;
        Normal: TNormalNode;
        First: Integer;
        Position, Normals: TVectors;
        FaceRegion, Tailored:Boolean;
        Panel:TClothingPanel;
        TopBodyOffset: TVectors;
        DeltaP, DeltaN: TRiderMorphFields;
        RestSurfaceNormals:TVectors;
        TopKind:Integer;
        TopScale:Single;
      end;
    var
      FShapes: array of TShape;
      FLast: TRiderBodyParameters;
      FEyeCenter:TTripoVec3;
      FFaceScale,FLipCenterY,FLipCenterZ:Single;
      FHasLips:Boolean;
      FLipVertex:Integer;
      FLipBind:TTripoVec3;
      FApplied, FShinFit, FStandingNeck, FFittedNeckline: Boolean;
      FRevision: Cardinal;
      FBodyVertexCount: Integer;
      FTargetCount:Integer;
      FResourceKey: string;
      FSurfaceSearch: TCharacterSurfaceSearch;
      FInseamVertex:Integer;
      FHasInseamPoint:Boolean;
      FInseamPoint,FInseamFitted:TVector3;
      FInseamDelta:array[0..RiderBodyTargetCount-1] of TVector3;
      FHasSeatPoint:Boolean;
      FSeatPoint,FSeatFitted:TVector3;
      FSeatDelta:array[0..RiderBodyTargetCount-1] of TVector3;
    procedure BindFace(Rig:TTripoRig);
  public
    procedure CaptureFit(var State:TRiderMorphFitState);
    procedure RestoreFit(const State:TRiderMorphFitState);
    destructor Destroy; override;
    function Load(const Path: string; Skin: TSkinNode; Rig: TTripoRig): Boolean;
    function Apply(const Value: TRiderBodyParameters; Rig: TTripoRig): Boolean;
    procedure BindStandingNeck;
    procedure FitShins(Rig:TTripoRig);
    procedure BindGarment(Source,Garment:TAbstractComposedGeometryNode;
      RigFirst:Integer;Rig:TTripoRig;const SourceMap:TRiderMorphVectors=nil);
    procedure BindGarmentSurface(Garment:TAbstractComposedGeometryNode;
      RigFirst:Integer;Rig:TTripoRig;BareBody:Boolean=False;
      const TemplatePositions:TRiderMorphVectors=nil;const TemplateMap:TRiderMorphVectors=nil;
      TopKind:Integer=0;TopScale:Single=1;Panel:TClothingPanel=cpDefault);
    procedure Measure(Rig:TTripoRig; out Height,Inseam:Single);
    function FittedLipShift(Rig:TTripoRig;out Shift:TTripoVec3):Boolean;
    function SeatedSupport(out Point:TVector3):Boolean;
    property Revision: Cardinal read FRevision;
  end;

var MeshFitCount,MeshFitApplyMs:QWord;

implementation

uses GltfCore, RiderCorrectiveData, CharacterResourceIdentity, CharacterGarmentFit, RiderKneeFit, MD5;

type
  TGarmentBinding = record
    Key: string;
    Fields: TRiderMorphFields;
    Used: QWord;
  end;
var
  BindingGuard: TRTLCriticalSection;
  Bindings: array of TGarmentBinding;
  BindingSequence: QWord;

{ A failed lookup leaves the caller's fields unchanged. Keep this contract
  explicit: an out parameter would finalize managed arrays before entry. }
function FindBinding(const Key: string; var Fields: TRiderMorphFields): Boolean;
var I: Integer;
begin
  Result := False;
  EnterCriticalSection(BindingGuard);
  try
    Inc(BindingSequence);
    for I := 0 to High(Bindings) do if Bindings[I].Key = Key then begin
      Fields := Bindings[I].Fields;
      Bindings[I].Used := BindingSequence; Exit(True);
    end;
  finally LeaveCriticalSection(BindingGuard) end;
end;

procedure StoreBinding(const Key: string; const Fields: TRiderMorphFields);
var I, Index: Integer;
begin
  EnterCriticalSection(BindingGuard);
  try
    for I := 0 to High(Bindings) do if Bindings[I].Key = Key then Exit;
    Inc(BindingSequence); Index := Length(Bindings);
    if Index < 24 then SetLength(Bindings, Index+1)
    else begin
      Index := 0;
      for I := 1 to High(Bindings) do
        if Bindings[I].Used < Bindings[Index].Used then Index := I;
    end;
    Bindings[Index].Key := Key; Bindings[Index].Fields := Fields;
    Bindings[Index].Used := BindingSequence;
  finally LeaveCriticalSection(BindingGuard) end;
end;

procedure TRiderBodyMorph.BindStandingNeck;
begin
  if FStandingNeck then Exit;
  FStandingNeck:=True;
  FApplied:=False;
end;

procedure TRiderBodyMorph.CaptureFit(var State:TRiderMorphFitState);
begin
  State.Last:=FLast;State.Applied:=FApplied;State.Revision:=FRevision;State.InseamFitted:=FInseamFitted;
  State.SeatFitted:=FSeatFitted;
end;
procedure TRiderBodyMorph.RestoreFit(const State:TRiderMorphFitState);
begin
  FLast:=State.Last;FApplied:=State.Applied;FRevision:=State.Revision;FInseamFitted:=State.InseamFitted;
  FSeatFitted:=State.SeatFitted;
end;

destructor TRiderBodyMorph.Destroy;
begin
  FSurfaceSearch.Free;
  inherited;
end;

procedure TRiderBodyMorph.BindFace(Rig:TTripoRig);
var LE,RE,UpperLip,LowerLip:Integer; L,R,Mouth:TTripoVec3;
begin
  { Capture landmarks with the authored vertex positions. ApplyLimbLengths
    later moves BindWorld to fit each actor, even on a shared evaluator.
    Mixing that fitted skeleton with the original vertices can move a jaw
    correction all the way up to the next actor's temples. }
  FFaceScale:=0; FHasLips:=False;
  LE:=Rig.JointIndexByName('Face_EyeL');
  RE:=Rig.JointIndexByName('Face_EyeR');
  if (LE<0) or (RE<0) then Exit;
  L:=Rig.JointBindPos(LE); R:=Rig.JointBindPos(RE);
  FEyeCenter:=V3Scale(V3Add(L,R),0.5);
  FFaceScale:=V3Len(V3Sub(L,R))/0.060;
  if FFaceScale<=1e-5 then Exit;
  UpperLip:=Rig.JointIndexByName('Face_LipUpper');
  LowerLip:=Rig.JointIndexByName('Face_LipLower');
  if (UpperLip<0) or (LowerLip<0) then Exit;
  Mouth:=V3Scale(V3Add(Rig.JointBindPos(UpperLip),Rig.JointBindPos(LowerLip)),0.5);
  FLipCenterY:=(Mouth.Y-FEyeCenter.Y)/FFaceScale;
  FLipCenterZ:=(Mouth.Z-FEyeCenter.Z)/FFaceScale;
  FHasLips:=True;
end;

function TRiderBodyMorph.Load(const Path: string; Skin: TSkinNode;
  Rig: TTripoRig): Boolean;
var Source: TCharacterMorphDefinition;
  I, J, V, Count: Integer; Shape: TShapeNode; P: ^TShape;
  Lip:TVector3;
  D,Nearest:Single;
begin
  Result := False;
  if (Skin=nil) or (Rig=nil) then Exit;
  if not AcquireCharacterMorph(Path,Source) then Exit;
  FResourceKey := CharacterResourceStamp(Path);
  if Source.VertexCount>Rig.VertexCount then
    raise EReadError.Create('Invalid rider body shape header');
  BindFace(Rig);
  FLipVertex:=-1;
  Lip:=Vector3(FEyeCenter.X,FEyeCenter.Y+FLipCenterY*FFaceScale,
    FEyeCenter.Z+FLipCenterZ*FFaceScale);
  Nearest:=Sqr(0.006*FFaceScale);
  FShinFit:=Source.ShinFit;
  FFittedNeckline:=Source.FittedNeckline;
  FBodyVertexCount := Source.VertexCount; FTargetCount := Source.TargetCount;
  FInseamVertex := Source.InseamVertex; FHasInseamPoint := Source.HasInseamPoint;
  FInseamPoint := Source.InseamPoint; FInseamFitted := FInseamPoint;
  FInseamDelta := Source.InseamDelta;
  FHasSeatPoint:=Source.HasSeatPoint;
  FSeatPoint:=Source.SeatPoint;FSeatFitted:=FSeatPoint;FSeatDelta:=Source.SeatDelta;
  SetLength(FShapes,Length(Source.Shapes));
  for I := 0 to High(Source.Shapes) do begin
    Count := Source.Shapes[I].Count; Shape := nil;
    for J := 0 to Skin.FdShapes.Count-1 do
      if (Skin.FdShapes[J] is TShapeNode) and
        (Skin.FdShapes[J].X3DName=Source.Shapes[I].Name) then
        Shape := TShapeNode(Skin.FdShapes[J]);
    if (Shape=nil) or not (Shape.Geometry is TAbstractComposedGeometryNode) then
      raise EReadError.Create('Missing rider body mesh: '+Source.Shapes[I].Name);
    P := @FShapes[I]; P^.Geometry := TAbstractComposedGeometryNode(Shape.Geometry);
    if not (P^.Geometry.FdCoord.Value is TCoordinateNode) or
      not (P^.Geometry.FdNormal.Value is TNormalNode) then
      raise EReadError.Create('Missing rider body positions/normals');
    P^.Coord := TCoordinateNode(P^.Geometry.FdCoord.Value);
    P^.Normal := TNormalNode(P^.Geometry.FdNormal.Value);
    if (P^.Coord.FdPoint.Count<>Count) or (P^.Normal.FdVector.Count<>Count) then
      raise EReadError.Create('Rider body vertex count mismatch');
    P^.First := Source.Shapes[I].First;
    P^.FaceRegion:=(Pos('head',LowerCase(Source.Shapes[I].Name))>0)
      or (Pos('face',LowerCase(Source.Shapes[I].Name))>0);
    { These results belong to the instance. Authored delta fields are shared
      immutable references; never modify them while fitting or animating. }
    SetLength(P^.Position,Count); SetLength(P^.Normals,Count);
    for V := 0 to Count-1 do begin
      P^.Position[V] := P^.Coord.FdPoint.Items[V];
      P^.Normals[V] := P^.Normal.FdVector.Items[V];
    end;
    P^.DeltaP := Source.Shapes[I].DeltaP; P^.DeltaN := Source.Shapes[I].DeltaN;
    { Bind a central seam point once, on the authored head. Its fitted
      rest position already includes the independent face, fullness and
      composition fields. The two lip bones do not carry these offsets. }
    if FHasLips and P^.FaceRegion and (Pos('head',LowerCase(Source.Shapes[I].Name))>0) then
      for V:=0 to Count-1 do begin
        D:=(P^.Position[V]-Lip).LengthSqr;
        if D>=Nearest then Continue;
        Nearest:=D;
        FLipVertex:=P^.First+V;
        FLipBind:=V3(P^.Position[V].X,P^.Position[V].Y,P^.Position[V].Z);
      end;
  end;
  Result := True;
end;

procedure TRiderBodyMorph.BindGarment(Source,Garment:TAbstractComposedGeometryNode;
  RigFirst:Integer;Rig:TTripoRig;const SourceMap:TRiderMorphVectors);
var I,J,K,N,Index,A,B:Integer;T:Single;
begin
  if(Source=nil)or(Garment=nil)or not(Garment.Coord is TCoordinateNode)or
    not(Garment.Normal is TNormalNode)then Exit;
  Index:=-1;
  for I:=0 to High(FShapes)do begin
    if FShapes[I].Geometry=Garment then Exit;
    if FShapes[I].Geometry=Source then Index:=I;
  end;
  if Index<0 then Exit;
  N:=Length(FShapes[Index].Position);
  if Length(SourceMap)>0 then begin
    for J:=0 to High(SourceMap)do
      if(SourceMap[J].X<0)or(SourceMap[J].X>=N)or(SourceMap[J].Y<0)or(SourceMap[J].Y>=N)or
        (SourceMap[J].Z<0)or(SourceMap[J].Z>1)then raise EReadError.Create('Invalid cut garment source map');
    N:=Length(SourceMap);
  end;
  if(TCoordinateNode(Garment.Coord).FdPoint.Count<>N)or
    (TNormalNode(Garment.Normal).FdVector.Count<>N)or
    (RigFirst<FBodyVertexCount)or(N>Rig.VertexCount-RigFirst)then
    raise EReadError.Create('Invalid garment body binding');
  I:=Length(FShapes);SetLength(FShapes,I+1);
  with FShapes[I]do begin
    Geometry:=Garment;Coord:=TCoordinateNode(Garment.Coord);
    Normal:=TNormalNode(Garment.Normal);First:=RigFirst;
    SetLength(Position,N);SetLength(Normals,N);
    for J:=0 to N-1 do begin Position[J]:=Coord.FdPoint.Items[J];Normals[J]:=Normal.FdVector.Items[J] end;
    { Donor topology is preserved by the wardrobe. Share immutable authored
      shape fields, retaining the garment's own rest offset and normals. }
    for K:=0 to FTargetCount-1 do
      if Length(SourceMap)=0 then begin DeltaP[K]:=FShapes[Index].DeltaP[K];DeltaN[K]:=FShapes[Index].DeltaN[K] end
      else begin
        SetLength(DeltaP[K],N);SetLength(DeltaN[K],N);
        for J:=0 to N-1 do begin
          A:=Round(SourceMap[J].X);B:=Round(SourceMap[J].Y);T:=SourceMap[J].Z;
          DeltaP[K][J]:=FShapes[Index].DeltaP[K][A]*(1-T)+FShapes[Index].DeltaP[K][B]*T;
          if Length(FShapes[Index].DeltaN[K])>0 then
            DeltaN[K][J]:=FShapes[Index].DeltaN[K][A]*(1-T)+FShapes[Index].DeltaN[K][B]*T;
        end;
      end;
  end;
end;

function SurfaceNormals(const Triangles:TIndexedTriangleSetNode;const Coord:TCoordinateNode):TRiderMorphVectors;
var I,A,B,C:Integer;N:TVector3;
begin
  Result:=nil;SetLength(Result,Coord.FdPoint.Count);
  for I:=0 to Triangles.FdIndex.Count div 3-1 do begin
    A:=Triangles.FdIndex.Items[I*3];B:=Triangles.FdIndex.Items[I*3+1];C:=Triangles.FdIndex.Items[I*3+2];
    N:=TVector3.CrossProduct(Coord.FdPoint.Items[B]-Coord.FdPoint.Items[A],Coord.FdPoint.Items[C]-Coord.FdPoint.Items[A]);
    Result[A]:=Result[A]+N;Result[B]:=Result[B]+N;Result[C]:=Result[C]+N;
  end;
  for I:=0 to High(Result)do if Result[I].LengthSqr>1e-16 then Result[I]:=Result[I].Normalize
    else Result[I]:=TVector3.Zero;
end;

procedure TRiderBodyMorph.BindGarmentSurface(Garment:TAbstractComposedGeometryNode;
  RigFirst:Integer;Rig:TTripoRig;BareBody:Boolean;
  const TemplatePositions:TRiderMorphVectors;const TemplateMap:TRiderMorphVectors;
  TopKind:Integer;TopScale:Single;Panel:TClothingPanel);
var I,J,K,V,N,R,Dest,Count,A,B:Integer;Point,Delta:TVector3;Total,T:Single;
  NearShape,NearVertex:array[0..2]of Integer;NearDistance,Weight:array[0..2]of Single;
  Key: string;
  Points: TCharacterSurfacePoints; Near: TCharacterNearest3;
  ReferencePositions:TRiderMorphVectors;ReferenceFields:TRiderMorphFields;
begin
  if(Garment=nil)or not(Garment.Coord is TCoordinateNode)or not(Garment.Normal is TNormalNode)then Exit;
  for I:=0 to High(FShapes)do if FShapes[I].Geometry=Garment then Exit;
  Count:=TCoordinateNode(Garment.Coord).FdPoint.Count;
  if(RigFirst<FBodyVertexCount)or(Count>Rig.VertexCount-RigFirst)then raise EReadError.Create('Invalid tailored garment binding');
  Dest:=Length(FShapes);SetLength(FShapes,Dest+1);
  FShapes[Dest].Tailored:=True;FShapes[Dest].Panel:=Panel;
  FShapes[Dest].TopKind:=TopKind;FShapes[Dest].TopScale:=TopScale;
  with FShapes[Dest]do begin
    Geometry:=Garment;Coord:=TCoordinateNode(Garment.Coord);Normal:=TNormalNode(Garment.Normal);First:=RigFirst;
    if (BareBody or (Panel=cpShorts)) and (Garment is TIndexedTriangleSetNode) then
      RestSurfaceNormals:=SurfaceNormals(TIndexedTriangleSetNode(Garment),Coord);
    SetLength(Position,Count);SetLength(Normals,Count);
    for V:=0 to Count-1 do begin
      Position[V]:=Coord.FdPoint.Items[V]; Normals[V]:=Normal.FdVector.Items[V];
    end;
  end;
  if Count = 0 then Exit;
  ReferencePositions:=FShapes[Dest].Position;
  if Length(TemplateMap)>0 then begin
    if(Length(TemplateMap)<>Count)or(Length(TemplatePositions)=0)then
      raise EReadError.Create('Invalid anatomical fit correspondence');
    ReferencePositions:=TemplatePositions;
    for V:=0 to Count-1 do
      if(TemplateMap[V].X<0)or(TemplateMap[V].X>=Length(TemplatePositions))or
        (TemplateMap[V].Y<0)or(TemplateMap[V].Y>=Length(TemplatePositions))or
        (TemplateMap[V].Z<0)or(TemplateMap[V].Z>1)then
        raise EReadError.Create('Anatomical fit correspondence out of range');
    if TopKind>0 then begin
      SetLength(FShapes[Dest].TopBodyOffset,Count);
      for V:=0 to Count-1 do begin
        A:=Round(TemplateMap[V].X);B:=Round(TemplateMap[V].Y);T:=TemplateMap[V].Z;
        FShapes[Dest].TopBodyOffset[V]:=TemplatePositions[A]*(1-T)+TemplatePositions[B]*T
          -FShapes[Dest].Position[V];
      end;
    end;
  end;
  N:=Length(ReferencePositions);
  Key := FResourceKey + '|surface-v2|' + IntToStr(N) + '|' +
    MD5Print(MD5Buffer(ReferencePositions[0], N*SizeOf(TVector3)));
  if not FindBinding(Key,ReferenceFields)then begin
  for K:=0 to FTargetCount-1 do SetLength(ReferenceFields[K],N);
  { A surface binding transfers position only. Nil DeltaN means zero; do not
    allocate a second bank of zero vectors for every tailored garment. }
  if FSurfaceSearch=nil then begin
    SetLength(Points,FBodyVertexCount);
    for I:=0 to Dest-1 do if FShapes[I].First<FBodyVertexCount then
      for J:=0 to High(FShapes[I].Position)do
        Points[FShapes[I].First+J]:=FShapes[I].Position[J];
    FSurfaceSearch:=TCharacterSurfaceSearch.Create(Points);
  end;
  { Generated panels and sewn details have their own topology. Transfer
    only static body proportions, once at load, rather than giving them
    the jersey's pose corrections or running another animation solver. }
  for V:=0 to N-1 do begin
    Point:=ReferencePositions[V];
    Near:=FSurfaceSearch.Nearest3(Point);
    for K:=0 to 2 do begin
      NearDistance[K]:=Near.Distance[K];NearShape[K]:=-1;
      for I:=0 to Dest-1 do if(FShapes[I].First<FBodyVertexCount)and
        (Near.Index[K]>=FShapes[I].First)and
        (Near.Index[K]<FShapes[I].First+Length(FShapes[I].Position))then begin
        NearShape[K]:=I;NearVertex[K]:=Near.Index[K]-FShapes[I].First;Break;
      end;
    end;
    Total:=0;for K:=0 to 2 do begin Weight[K]:=0;if NearShape[K]>=0 then Weight[K]:=1/Max(1e-5,NearDistance[K]);Total:=Total+Weight[K]end;
    if Total<=0 then Continue;
    for R:=0 to FTargetCount-1 do begin
      Delta:=TVector3.Zero;
      for K:=0 to 2 do if NearShape[K]>=0 then Delta:=Delta+FShapes[NearShape[K]].DeltaP[R][NearVertex[K]]*(Weight[K]/Total);
      ReferenceFields[R][V]:=Delta;
    end;
  end;
  StoreBinding(Key,ReferenceFields);
  end;
  if Length(TemplateMap)=0 then FShapes[Dest].DeltaP:=ReferenceFields
  else begin
    { Skin, offset fabric and clipped/turned edges inherit the SAME static
      field. Independent nearest searches could choose opposite sides of
      the armpit and collapse the garment's clearance on a profile change. }
    for R:=0 to FTargetCount-1 do begin
      SetLength(FShapes[Dest].DeltaP[R],Count);
      for V:=0 to Count-1 do begin
        A:=Round(TemplateMap[V].X);B:=Round(TemplateMap[V].Y);T:=TemplateMap[V].Z;
        FShapes[Dest].DeltaP[R][V]:=ReferenceFields[R][A]*(1-T)+ReferenceFields[R][B]*T;
      end;
    end;
  end;
end;

procedure TRiderBodyMorph.FitShins(Rig:TTripoRig);
const Prefix:array[0..1]of string=('L_','R_');
var Fits:array[0..1]of TShinFit;I,V,J,A,B:Integer;
    S:^TShape;P,N:TTripoVec3;Changed:Boolean;Pos,Normal:TVector3;KneeY:Single;

  function NativePivot(Index:Integer):TTripoVec3;
  var M:TTripoMat4;
  begin
    M:=Mat4Inverse(Rig.NativeInvBind[Index]);
    Result:=V3(M[12],M[13],M[14]);
  end;

begin
  if not FShinFit then Exit;
  for I:=0 to 1 do begin
    A:=Rig.JointIndexByName(Prefix[I]+'Calf');B:=Rig.JointIndexByName(Prefix[I]+'Foot');
    if (A<0)or(B<0)then Exit;
    Fits[I]:=ShinFit(NativePivot(A),NativePivot(B),
      V3Len(V3Sub(Rig.JointBindPos(B),Rig.JointBindPos(A))),A,B);
  end;
  if (Abs(Fits[0].Change)<1e-6) and (Abs(Fits[1].Change)<1e-6) then Exit;
  KneeY:=Max(Fits[0].Knee.Y,Fits[1].Knee.Y);
  { Apply has just restored these coordinates from immutable shape fields.
    Include bound garments and synchronize the CPU and render rest copies.
    A rigid shoe has no calf weight and keeps its pedal contact unchanged. }
  for I:=0 to High(FShapes)do begin
    S:=@FShapes[I];Changed:=False;
    for V:=0 to High(S^.Position)do begin
      J:=S^.First+V;P:=Rig.Positions[J];
      if P.Y>KneeY then Continue;
      N:=Rig.Normals[J];
      if not FitShinPoint(Fits[Ord(P.X<0)],Rig.Joints[J],Rig.Weights[J],P,N) then Continue;
      Pos:=Vector3(P.X,P.Y,P.Z);Normal:=Vector3(N.X,N.Y,N.Z);
      Rig.Positions[J]:=P;Rig.Normals[J]:=N;
      S^.Coord.FdPoint.Items[V]:=Pos;S^.Normal.FdVector.Items[V]:=Normal;
      if S^.Geometry.InternalOriginalCoords<>nil then S^.Geometry.InternalOriginalCoords[V]:=Pos;
      if S^.Geometry.InternalOriginalNormals<>nil then S^.Geometry.InternalOriginalNormals[V]:=Normal;
      Changed:=True;
    end;
    if Changed then begin S^.Coord.FdPoint.Changed;S^.Normal.FdVector.Changed end;
  end;
end;

procedure TRiderBodyMorph.Measure(Rig:TTripoRig;out Height,Inseam:Single);
var M:array of TTripoMat4;
  V,J:Integer; Bottom,Top,Crotch,Y:Single;

  function FittedHeight(Vertex:Integer;const P:TTripoVec3):Single;inline;
  var K:Integer;Joint:^TTripoMat4;Component,Weighted:Single;
  begin
    Result:=0;
    for K:=0 to 3 do begin
      Joint:=@M[Rig.Joints[Vertex][K]];
      Component:=Joint^[1]*P.X+Joint^[5]*P.Y+Joint^[9]*P.Z+Joint^[13];
      Weighted:=Component*Rig.Weights[Vertex][K];
      Result:=Result+Weighted;
    end;
  end;
begin
  SetLength(M,Rig.JointCount);
  for J:=0 to Rig.JointCount-1 do M[J]:=Mat4Mul(Rig.BindWorld[J],Rig.InvBind[J]);
  Bottom:=1E10;Top:=-1E10;Crotch:=0;
  { Height and inseam only use the vertical component of skinned body points. }
  for V:=0 to FBodyVertexCount-1 do begin
    Y:=FittedHeight(V,Rig.Positions[V]);
    Bottom:=Min(Bottom,Y);Top:=Max(Top,Y);
    if V=FInseamVertex then Crotch:=Y;
  end;
  if FHasInseamPoint and (FInseamVertex>=0) and (FInseamVertex<FBodyVertexCount) then
    Crotch:=FittedHeight(FInseamVertex,V3(FInseamFitted.X,FInseamFitted.Y,FInseamFitted.Z));
  Height:=Top-Bottom;Inseam:=Crotch-Bottom;
end;

{ The neutral RIDER mesh already has a pronounced ridge across the
  shoulder blades. Correct it once in the fitted rest mesh, before pose
  skinning. The jersey, print and any other layers use the same field.
  Coordinates are metres on the 1.70 m template, before bone scaling. }
procedure FitUpperBack(var Pos,N:TVector3);
const
  CenterY = 1.279;
  RadiusY = 0.195;
  Depth = 0.026;
  InnerX = 0.108;
  OuterX = 0.225;
  BackZ = -0.126;
  FrontZ = -0.065;
var
  T,Band,Side,Rear,DX,DY,DZ,ScaleZ:Single;
begin
  if (Pos.Y<=CenterY-RadiusY) or (Pos.Y>=CenterY+RadiusY) or
     (Pos.Z>=FrontZ) or (Abs(Pos.X)>=OuterX) then Exit;

  T:=(Pos.Y-CenterY)/RadiusY;
  Band:=1-T*T;
  DY:=(-4*Depth/RadiusY)*T*Band;
  Band:=Depth*Band*Band;
  { Cubic falloffs to the front of the torso and outer shoulders. }
  T:=Max(0.0,(Abs(Pos.X)-InnerX)/(OuterX-InnerX));
  Side:=1-T*T*(3-2*T);
  DX:=-6*T*(1-T)/(OuterX-InnerX);
  if Pos.X<0 then DX:=-DX;
  T:=Max(0.0,(Pos.Z-BackZ)/(FrontZ-BackZ));
  Rear:=1-T*T*(3-2*T);
  DZ:=-6*T*(1-T)/(FrontZ-BackZ);

  { Inverse transpose for Z' = Z + displacement, up to a common
    factor. Apply normalizes the result together with the other morphs. }
  ScaleZ:=1+Band*Side*DZ;
  N.X:=ScaleZ*N.X-Band*DX*Rear*N.Z;
  N.Y:=ScaleZ*N.Y-DY*Side*Rear*N.Z;
  Pos.Z:=Pos.Z+Band*Side*Rear;
end;

{ Profile fit only. The jersey follows the slope from the neck to the
  sleeve, then spans the blades. The existing clavicle weights and pose
  correctives carry this surface when either hand moves. }
procedure FitScapulae(var P,N:TVector3;InvWidth,Amount,CrownDrop:Single);
var
  X,Side,U,V,W,Q,G,Offset,DX,DY,T,Rear,ScaleZ:Single;

  { Smooth falloff along the rim, with a shorter rise towards the collar. }
  procedure Support(CX,CY,RX,Below,Above,Slope,Height:Single);inline;
  var A,B,R,F,H:Single;
  begin
    if P.Y<CY then R:=Below else R:=Above;
    A:=(X-CX-Slope*(P.Y-CY))/RX;
    B:=(P.Y-CY)/R;
    F:=1-A*A-B*B;
    if F<=0 then Exit;
    H:=-6*Height*F*F;
    Offset:=Offset+Height*F*F*F;
    DX:=DX+H*A/RX;
    DY:=DY+H*(B/R-Slope*A/RX);
  end;
begin
  if (P.Y<=1.139) or (P.Y>=1.545) or (P.Z>=0.021) then Exit;
  Side:=InvWidth;
  if P.X<0 then Side:=-Side;
  X:=P.X*Side;
  if X>=0.300 then Exit;

  { Round the shoulder crown without lifting the neckline. Transform
    the normal by the inverse transpose of the Y displacement. }
  U:=(X-0.154)/0.146;
  V:=(P.Y-1.411)/0.134;
  W:=(P.Z+0.088)/0.109;
  Q:=1-U*U-V*V-W*W;
  if Q>0 then begin
    G:=6*CrownDrop*Q*Q;
    N.X:=(1+G*V/0.134)*N.X-G*U*Side/0.146*N.Y;
    N.Z:=(1+G*V/0.134)*N.Z-G*W/0.109*N.Y;
    P.Y:=P.Y-CrownDrop*Q*Q*Q;
  end;

  if (P.Y>=1.396) or (P.Z>=-0.045) or (X>=0.231) then Exit;
  Offset:=0; DX:=0; DY:=0;
  { In template metres, negative Z points out of the back. The lower
    ribs tuck under the blade and the centre follows the spine. }
  Support(0.089,1.339,0.072,0.124,0.055,0.25,-0.0098);
  Support(0.071,1.239,0.054,0.100,0.100,0,0.0044);
  Support(0,1.340,0.070,0.056,0.056,0,0.0019);
  { Ease the junction of the rear panel and the sleeve as the rider
    looks over a shoulder. The entire seam uses the same displacement. }
  Support(0.173,1.334,0.057,0.036,0.041,0.07,0.0042);
  { Fade at the rib cage and keep the tangent continuous across panels. }
  T:=Max(0.0,(P.Z+0.117)/0.072);
  Rear:=Amount*(1-T*T*(3-2*T));
  ScaleZ:=1-Offset*Amount*6*T*(1-T)/0.072;
  N.X:=ScaleZ*N.X-DX*Side*Rear*N.Z;
  N.Y:=ScaleZ*N.Y-DY*Rear*N.Z;
  P.Z:=P.Z+Offset*Rear;
end;

{ The fitted skeleton places the neck behind the upper thorax. In the
  overlapping head shell that translation rises from zero to 14 mm
  over only four rings. Ease the back of the neck into the trapezius
  before skinning. The jaw and head anchor stay in place. }
procedure FitNape(var P,N:TVector3;Standing:Boolean);
const
  BaseY=1.377;
  TopY=1.423;
  EndY=1.458;
  RearZ=-0.064;
  FrontZ=-0.003;
var T,Weight,DWeight,Fade,DFade,Rear,DRear,DZ,DY,Side,SideY,ScaleZ:Single;
    Curve,DCurve,Front,DFront:Single;
  function Ease(const A,B,V:Single;out D:Single):Single;inline;
  var U:Single;
  begin
    U:=EnsureRange((V-A)/(B-A),0,1);
    D:=6*U*(1-U)/(B-A);
    Result:=U*U*(3-2*U);
  end;
begin
  if (P.Y>=EndY) or (P.Y<1.35) then Exit;
  Weight:=Ease(BaseY,TopY,P.Y,DWeight);
  Fade:=1-Ease(TopY,EndY,P.Y,DFade);
  Rear:=1-Ease(RearZ,FrontZ,P.Z,DRear);
  if Standing then begin
    { Wardrobe GLBs already carry the upper taper of the standing neck.
      Ease only the remaining change at the base, including on cached cuts. }
    Curve:=Ease(1.371,1.411,P.Y,DCurve);
    T:=0.0074*Curve-0.0061;
    DY:=0.0074*DCurve;
  end else begin
    Curve:=Ease(1.377,1.416,P.Y,DCurve);
    T:=RiderNeckBack*Weight-0.0072+0.0051*Curve;
    DY:=RiderNeckBack*DWeight+0.0051*DCurve;
  end;
  DY:=(DY*Fade-T*DFade)*Rear;
  DZ:=T*Fade;
  { The side of the scan narrows before meeting the shoulder. Flare
    into the upper trapezius, with a shallower taper under the ear. }
  Side:=1+0.228*(1-Ease(1.388,1.426,P.Y,SideY))-0.025*Fade;
  SideY:=-0.228*SideY+0.025*DFade;
  ScaleZ:=1-DZ*DRear;
  P.Z:=P.Z+DZ*Rear;
  if Standing and (P.Y<1.410) and (P.Z> -0.024) then begin
    { Continue the slope of the exposed sternum under the chin. Ease
      out below the hyoid. Compose the two slope corrections. }
    Front:=Ease(-0.024,0.008,P.Z,DFront);
    T:=-0.0048*(1-Ease(1.375,1.410,P.Y,DCurve));
    P.Z:=P.Z+T*Front;
    DY:=DY*(1+T*DFront)+0.0048*DCurve*Front;
    ScaleZ:=ScaleZ*(1+T*DFront);
  end;
  N.Y:=Side*ScaleZ*N.Y-SideY*P.X*ScaleZ*N.X-Side*DY*N.Z;
  N.X:=ScaleZ*N.X;
  N.Z:=Side*N.Z;
  P.X:=Side*P.X;
end;

{ The portrait and bare shoulder are separate skins. Give the small
  overlap a common tangent field on the root of the neck. Blend back
  into the captured normals before the collarbone and above the nape. }
procedure SmoothNeckJoin(const P:TVector3;var N:TVector3);
var Z,R,Amount,H:Single;Ring:TVector3;
  function Ease(const A,B,V:Single):Single;inline;
  var U:Single;
  begin
    U:=EnsureRange((V-A)/(B-A),0,1);
    Result:=U*U*(3-2*U);
  end;
begin
  if (P.Y<1.349) or (P.Y>1.433) or (Abs(P.X)>0.073) then Exit;
  H:=Ease(1.379,1.425,P.Y);
  Z:=P.Z+0.032-0.009*H;
  R:=Sqrt(Sqr(P.X)+Sqr(Z));
  if (R<0.022) or (R>0.072) then Exit;
  Amount:=Ease(1.349,1.374,P.Y)*(1-Ease(1.401,1.433,P.Y))*
    (1-Ease(0.048,0.072,R));
  Ring:=Vector3(P.X,R*(0.1+0.58*(1-H)*(1-Ease(-0.02,0.044,Z))),Z).Normalize;
  N:=N*(1-Amount)+Ring*Amount;
end;

function TRiderBodyMorph.Apply(const Value: TRiderBodyParameters; Rig:TTripoRig):Boolean;
var P:TRiderBodyParameters; C:TRiderBodyCoefficients;
  Started:QWord;
  Active:array[0..RiderBodyTargetCount-1]of Integer;
  ActiveCount,TargetIndex,I,V,K,R:Integer; Position,Normal,Axis,Rest,Fitted:TVector3; S:^TShape;
  SmoothNormals,FittedPoints:TVectors;Cosine:Single;
  Torso:TTorsoFit;
  InvShoulderWidth,ScapulaAmount,CrownDrop:Single;
  LipScale:Single; Identity:Boolean;
  { Warp the facial features in bind space. The rest-space Jacobian
    also transforms the normal, retaining the scan's pores and lip edges. }
  procedure FitFace(const Bind:TVector3;var Pos,N:TVector3);
  var X,Y,Z,Cheek,Jaw,Nose,Lip,LipY,LipZ,Width,WX,WY,WZ,ZX,ZY,ZZ:Single;
    Q,Angle,Ax,Ay,Az,DeltaX,DeltaY:Single;
    Side:Integer;
    ColumnX,ColumnY,ColumnZ:TVector3;
  begin
    X:=(Bind.X-FEyeCenter.X)/FFaceScale;
    Y:=(Bind.Y-FEyeCenter.Y)/FFaceScale;
    Z:=(Bind.Z-FEyeCenter.Z)/FFaceScale;
    if (Y< -0.133) or (Y>0.032) or (Z< -0.12) then Exit;
    Cheek:=0.105*P.CheekBreadth*Exp(-Sqr((Y+0.030)/0.022)-Sqr((Z+0.012)/0.056));
    Jaw:=0.135*P.JawBreadth*Exp(-Sqr((Y+0.076)/0.021)-Sqr((Z+0.017)/0.064));
    Nose:=0.0056*P.NoseProjection*Exp(-Sqr(X/0.014)-Sqr((Y+0.021)/0.016)-Sqr((Z-0.030)/0.026));
    Width:=Cheek+Jaw;WX:=1+Width;
    WY:=-2*X*(Cheek*(Y+0.030)/Sqr(0.022)+Jaw*(Y+0.076)/Sqr(0.021));
    WZ:=-2*X*(Cheek*(Z+0.012)/Sqr(0.056)+Jaw*(Z+0.017)/Sqr(0.064));
    ZX:=-2*Nose*X/Sqr(0.014);ZY:=-2*Nose*(Y+0.021)/Sqr(0.016);
    ZZ:=1-2*Nose*(Z-0.030)/Sqr(0.026);
    LipY:=Y-FLipCenterY;LipZ:=Z-FLipCenterZ;
    Lip:=LipScale*Exp(-Sqr(X/0.024)-Sqr(LipY/0.0075)-Sqr(LipZ/0.014));
    ColumnX:=Vector3(WX,0,ZX-2*Lip*X/Sqr(0.024));
    ColumnY:=Vector3(WY,1,ZY-2*Lip*LipY/Sqr(0.0075));
    ColumnZ:=Vector3(WZ,0,ZZ-2*Lip*LipZ/Sqr(0.014));
    DeltaX:=0;DeltaY:=0;
    { Tilt the lids and adjoining surface around each eye centre. The
      eyeball centre and the gap between the closed lids stay registered. }
    for Side:=-1 to 1 do if Side<>0 then begin
      Q:=X-Side*0.030;
      Angle:=Side*0.085*P.EyeTilt*Exp(-Sqr(Q/0.019)-Sqr(Y/0.014)-Sqr(Z/0.022));
      Ax:=-2*Angle*Q/Sqr(0.019);Ay:=-2*Angle*Y/Sqr(0.014);Az:=-2*Angle*Z/Sqr(0.022);
      DeltaX:=DeltaX-Y*Angle;DeltaY:=DeltaY+Q*Angle;
      ColumnX:=ColumnX+Vector3(-Y*Ax,Angle+Q*Ax,0);
      ColumnY:=ColumnY+Vector3(-Angle-Y*Ay,Q*Ay,0);
      ColumnZ:=ColumnZ+Vector3(-Y*Az,Q*Az,0);
    end;
    N:=TVector3.CrossProduct(ColumnY,ColumnZ)*N.X+TVector3.CrossProduct(ColumnZ,ColumnX)*N.Y
      +TVector3.CrossProduct(ColumnX,ColumnY)*N.Z;
    Pos:=Pos+Vector3(X*Width+DeltaX,DeltaY,Nose+Lip)*FFaceScale;
  end;
begin
  Result:=False; P:=NormalizeRiderBody(Value);
  if FApplied and SameRiderBody(P,FLast) then Exit;
  Started:=GetTickCount64;
  RiderBodyCoefficients(P,C);
  { Scale the span with the fitted body. At the ends of the width
    control the clavicles already pull strongly on the sleeve seam. }
  InvShoulderWidth:=1/(1+0.78*P.ShoulderWidth);
  ScapulaAmount:=1-0.4*Max(0.0,C[1]);
  CrownDrop:=0.0087*(1-0.84*Sqr(P.ShoulderWidth/0.14));
  Identity:=(FFaceScale>1e-5) and
    (Abs(P.CheekBreadth)+Abs(P.JawBreadth)+Abs(P.NoseProjection)
      +Abs(P.LipFullness)+Abs(P.EyeTilt)>0.0001);
  if FHasLips then LipScale:=0.0022*P.LipFullness else LipScale:=0;
  ActiveCount:=0;
  for K:=0 to FTargetCount-1 do if C[K]<>0 then begin
    Active[ActiveCount]:=K;Inc(ActiveCount);
  end;
  if FHasInseamPoint then begin
    FInseamFitted:=FInseamPoint;
    for K:=0 to FTargetCount-1 do FInseamFitted:=FInseamFitted+FInseamDelta[K]*C[K];
  end;
  if FHasSeatPoint then begin
    FSeatFitted:=FSeatPoint;
    for K:=0 to FTargetCount-1 do FSeatFitted:=FSeatFitted+FSeatDelta[K]*C[K];
  end;
  for I:=0 to High(FShapes) do
  begin
    S:=@FShapes[I];
    Torso:=TorsoFit(P,C[1],S^.Tailored,S^.Panel=cpOuterwear,S^.TopKind);
    for V:=0 to High(S^.Position) do
    begin
      Position:=S^.Position[V]; Normal:=S^.Normals[V];
      for TargetIndex:=0 to ActiveCount-1 do
      begin
        K:=Active[TargetIndex];
        Position:=Position+S^.DeltaP[K][V]*C[K];
        if Length(S^.DeltaN[K])<>0 then Normal:=Normal+S^.DeltaN[K][V]*C[K];
      end;
      if S^.FaceRegion then begin
        if Identity then FitFace(S^.Position[V],Position,Normal);
        { The cycling shell and the jersey now share their cervical field.
          A second translation of the head opens the back of the collar.
          Standing wardrobes and older meshes still use their original fit. }
        if FStandingNeck or not FFittedNeckline then
          FitNape(Position,Normal,FStandingNeck);
      end;
      FitUpperBack(Position,Normal);
      if not FStandingNeck then
        FitScapulae(Position,Normal,InvShoulderWidth,ScapulaAmount,CrownDrop);
      { A shirt's support planes are calculated in the original fitting
        frame. Its final contour is shaped after FitCharacterTop below. }
      if S^.Panel in [cpShorts,cpUpperSkin] then
        FitClothingPanel(S^.Panel,S^.TopScale,S^.Position[V],Position);
      if S^.FaceRegion or (S^.Panel=cpUpperSkin) then SmoothNeckJoin(Position,Normal);
      if S^.TopKind=0 then FitTorso(Torso,Position,Normal);
      Normal:=Normal.Normalize;
      S^.Coord.FdPoint.Items[V]:=Position;
      S^.Normal.FdVector.Items[V]:=Normal;
      { CPU fallback stores a separate rest copy; update it as well, never bake
        a previously animated vertex into the next static profile. }
      if S^.Geometry.InternalOriginalCoords<>nil then
        S^.Geometry.InternalOriginalCoords[V]:=Position;
      if S^.Geometry.InternalOriginalNormals<>nil then
        S^.Geometry.InternalOriginalNormals[V]:=Normal;
      R:=S^.First+V;
      Rig.Positions[R]:=V3(Position.X,Position.Y,Position.Z);
      Rig.Normals[R]:=V3(Normal.X,Normal.Y,Normal.Z);
    end;
    if S^.TopKind>0 then begin
      SetLength(FittedPoints,Length(S^.Position));
      for V:=0 to High(FittedPoints)do FittedPoints[V]:=S^.Coord.FdPoint.Items[V];
      FitCharacterTop(FittedPoints,S^.Position,S^.TopKind,S^.TopScale,S^.TopBodyOffset);
      for V:=0 to High(FittedPoints)do begin
        Position:=FittedPoints[V];
        if FStandingNeck and (S^.TopKind in [1,2]) then
          FitClothingPanel(cpFrontBinding,S^.TopScale,S^.Position[V],Position);
        if FStandingNeck then
          FitStandingNeckband(S^.TopKind,S^.TopScale,S^.Position[V],Position);
        Normal:=S^.Normal.FdVector.Items[V];
        FitTorso(Torso,Position,Normal);
        S^.Coord.FdPoint.Items[V]:=Position;
        if (Torso.Side>0) and (Length(S^.RestSurfaceNormals)=0) then begin
          Normal:=Normal.Normalize;
          S^.Normal.FdVector.Items[V]:=Normal;
          if S^.Geometry.InternalOriginalNormals<>nil then S^.Geometry.InternalOriginalNormals[V]:=Normal;
          Rig.Normals[S^.First+V]:=V3(Normal.X,Normal.Y,Normal.Z);
        end;
        if S^.Geometry.InternalOriginalCoords<>nil then S^.Geometry.InternalOriginalCoords[V]:=Position;
        Rig.Positions[S^.First+V]:=V3(Position.X,Position.Y,Position.Z);
      end;
    end;
    if Length(S^.RestSurfaceNormals)>0 then begin
      { A cut edge has only half its adjoining triangles. Preserve the
        authored skin tangent there and rotate it by the change in the
        surface normal from the neutral to the fitted body. }
      SmoothNormals:=SurfaceNormals(TIndexedTriangleSetNode(S^.Geometry),S^.Coord);
      for V:=0 to High(SmoothNormals)do begin
        Rest:=S^.RestSurfaceNormals[V];Fitted:=SmoothNormals[V];
        if (Rest.LengthSqr<0.5)or(Fitted.LengthSqr<0.5)then Continue;
        Cosine:=TVector3.DotProduct(Rest,Fitted);
        if Cosine< -0.999 then Continue;
        Axis:=TVector3.CrossProduct(Rest,Fitted);Normal:=S^.Normals[V];
        Normal:=(Normal*Cosine+TVector3.CrossProduct(Axis,Normal)+Axis*(TVector3.DotProduct(Axis,Normal)/(1+Cosine))).Normalize;
        if S^.Panel=cpUpperSkin then begin
          SmoothNeckJoin(S^.Coord.FdPoint.Items[V],Normal);
          Normal:=Normal.Normalize;
        end;
        S^.Normal.FdVector.Items[V]:=Normal;
        if S^.TopKind>0 then begin
          { The donor normal still contains skin landmarks. For a fabric
            panel keep the new surface normal away from the turned edges. }
          if (S^.Position[V].Y>S^.TopScale*1.18) and (S^.Position[V].Y<S^.TopScale*1.40)
            and (Abs(S^.Position[V].X)<S^.TopScale*0.195) then
            Normal:=(Normal*0.16+Fitted*0.84).Normalize;
          S^.Normal.FdVector.Items[V]:=Normal;
        end;
        if S^.Geometry.InternalOriginalNormals<>nil then S^.Geometry.InternalOriginalNormals[V]:=Normal;
        Rig.Normals[S^.First+V]:=V3(Normal.X,Normal.Y,Normal.Z);
      end;
    end;
    S^.Coord.FdPoint.Changed;
    S^.Normal.FdVector.Changed;
  end;
  Inc(MeshFitCount);Inc(MeshFitApplyMs,GetTickCount64-Started);
  FLast:=P; FApplied:=True; Inc(FRevision); Result:=True;
end;

function TRiderBodyMorph.FittedLipShift(Rig:TTripoRig;out Shift:TTripoVec3):Boolean;
begin
  Result:=(FLipVertex>=0) and (Rig<>nil) and (FLipVertex<Length(Rig.Positions));
  if Result then Shift:=V3Sub(Rig.Positions[FLipVertex],FLipBind);
end;

function TRiderBodyMorph.SeatedSupport(out Point:TVector3):Boolean;
begin
  Result:=FHasSeatPoint;
  Point:=FSeatFitted;
end;

initialization
  InitCriticalSection(BindingGuard);
finalization
  SetLength(Bindings, 0);
  DoneCriticalSection(BindingGuard);
end.

unit Osm3dFixedLights;
{$mode objfpc}{$H+}
interface
uses CastleVectors,CastleTransform,X3DNodes;
const
  MaxRideFixedLights=12;
  MaxBeamWalls=12;
type
  { XYZ is the emitter in shape space. Positive range is a street lamp,
    negative range is a porch light. All distances are in metres. }
  TFixedLampPoints=array of TVector4;
  TFixedLampSelection=array[0..MaxRideFixedLights-1] of TVector4;
  { A read-only batch. The arrays live independently of the shape, so a
    worker can keep them while a streamed tile leaves the scene. The base
    stores the foot and signed radius. W<0 denotes a curved stem, W>0 a
     straight one. W=0 for lights with no projecting arm. }
  { A batch contains either fixtures or solid slabs. Both share the same
    scene lifetime, bounds check and read-only transform snapshot. }
  TBeamWall=record
    A,B:TVector3;
    HeightA,HeightB:Single;
  end;
  TBeamWalls=array of TBeamWall;
  TFixedLampBatch=record
    Transform:TMatrix4;
    Points,Bases:TFixedLampPoints;
    Walls:TBeamWalls;
  end;
  TFixedLampBatches=array of TFixedLampBatch;
  TFixedFixture=record
    Light,Base:TVector4;
  end;
  TFixedFixtures=array of TFixedFixture;
procedure SnapshotFixedLamps(Root:TCastleTransform;const Eye:TVector3;
  Radius:Single;out Batches:TFixedLampBatches;IncludeWalls:Boolean=False);
function SameFixedLamps(const A,B:TFixedLampBatches):Boolean;
procedure ResolveFixedLamps(const Batches:TFixedLampBatches;const Eye:TVector3;
  Radius:Single;out Items:TFixedFixtures);
procedure NearestFixedLamps(const Items:TFixedFixtures;const Eye,Forward:TVector3;
  out Lights,Bases:TFixedLampSelection);
function FixedLampFault(const P:TVector4):Cardinal;
function FixedLampBrightness(Fault:Cardinal;Ticks:QWord):Single;
procedure RegisterBeamWalls(Shape:TShapeNode;const Walls:TBeamWalls);
procedure RegisterFixedLamps(Shape:TShapeNode;const Points,Bases:TFixedLampPoints); overload;
procedure RegisterFixedLamps(Shape:TShapeNode;const Points:TFixedLampPoints); overload;
procedure AppendFixedLamp(var Points:TFixedLampPoints;var Count:Integer;const P:TVector3;Range:Single);
procedure SelectFixedLamps(Root:TCastleTransform;const Eye,Forward:TVector3;out Lights:TFixedLampSelection);
implementation
uses Classes,Math,CastleBoxes,CastleShapes,CastleSceneCore,Osm3dWorldVisibility;
type
  TLampBatch=class
    Owner:TShapeNode;
    Points,Bases:TFixedLampPoints;
    Walls:TBeamWalls;
    Center:TVector3;
    Radius:Single;
    procedure Gone(const Node:TX3DNode);
  end;
var Batches:TList;Lock:TRTLCriticalSection;
{ Stable per fixture, including repeated visits to a streamed tile. }
function MixLampBits(Value:Cardinal):Cardinal;
begin
  Value:=Cardinal(QWord(Value xor (Value shr 16))*$7FEB352D and $FFFFFFFF);
  Value:=Cardinal(QWord(Value xor (Value shr 15))*$846CA68B and $FFFFFFFF);
  Result:=Value xor (Value shr 16);
end;
function FixedLampFault(const P:TVector4):Cardinal;
var H:Cardinal;
begin
  H:=MixLampBits(Cardinal(Round(P.X*2)));
  H:=MixLampBits(H xor Cardinal(Round(P.Z*2)));
  H:=MixLampBits(H xor Cardinal(Round(P.Y*2)));
  if (P.W=0) or (H mod 40<>0) then Exit(0);
  Result:=H or 1;
end;
function FixedLampBrightness(Fault:Cardinal;Ticks:QWord):Single;
var Clock:QWord;Period,Pattern:Cardinal;Phase:Integer;Rise,Fall:Single;
begin
  if Fault=0 then Exit(1);
  Period:=10000+(Fault shr 8) mod 6500;
  Clock:=Ticks+(Fault shr 1);
  Pattern:=MixLampBits(Cardinal(Clock div Period) xor Fault);
  Phase:=Integer(Clock mod Period)-Integer(Pattern mod 2400);
  { A short loss of contact. Some cycles have a second, shallower dip. }
  Result:=1;
  if (Phase>=390) and (Pattern and 3=0) then begin
    Dec(Phase,390);Fall:=0.52;
  end else Fall:=0.84;
  if (Phase<0) or (Phase>=230) then Exit;
  Rise:=EnsureRange((230-Phase)/108,0.0,1.0);
  Rise:=Min(Rise,EnsureRange(Phase/44,0.0,1.0));
  Result:=1-Fall*Rise*Rise*(3-2*Rise);
end;
procedure AppendFixedLamp(var Points:TFixedLampPoints;var Count:Integer;const P:TVector3;Range:Single);
begin
  if Count=Length(Points) then SetLength(Points,Max(8,Count*2));
  Points[Count]:=Vector4(P.X,P.Y,P.Z,Range);Inc(Count);
end;
procedure TLampBatch.Gone(const Node:TX3DNode);
begin
  EnterCriticalSection(Lock);
  try Batches.Remove(Self) finally LeaveCriticalSection(Lock) end;
  Free;
end;
procedure RegisterFixedLamps(Shape:TShapeNode;const Points:TFixedLampPoints);
begin RegisterFixedLamps(Shape,Points,nil) end;
procedure RegisterBatch(Shape:TShapeNode;const Points,Bases:TFixedLampPoints;const Walls:TBeamWalls);
var B:TLampBatch;Bounds:TBox3D;I:Integer;P:TVector4;
begin
  if (Shape=nil) or ((Length(Points)=0) and (Length(Walls)=0)) then Exit;
  B:=TLampBatch.Create;B.Owner:=Shape;B.Points:=Points;B.Bases:=Bases;B.Walls:=Walls;
  Bounds:=TBox3D.Empty;
  for I:=0 to High(Points) do begin P:=Points[I];Bounds.Include(Vector3(P.X,P.Y,P.Z)) end;
  for I:=0 to High(Walls) do begin
    Bounds.Include(Walls[I].A);Bounds.Include(Walls[I].B);
    Bounds.Include(Walls[I].A+Vector3(0,Walls[I].HeightA,0));
    Bounds.Include(Walls[I].B+Vector3(0,Walls[I].HeightB,0));
  end;
  B.Center:=Bounds.Center;B.Radius:=(Bounds.Data[1]-B.Center).Length;
  EnterCriticalSection(Lock);
  try Shape.AddDestructionNotification(@B.Gone);Batches.Add(B) finally LeaveCriticalSection(Lock) end;
end;
procedure RegisterFixedLamps(Shape:TShapeNode;const Points,Bases:TFixedLampPoints);
begin RegisterBatch(Shape,Points,Bases,nil) end;

procedure RegisterBeamWalls(Shape:TShapeNode;const Walls:TBeamWalls);
begin RegisterBatch(Shape,nil,nil,Walls) end;
function InWorld(Node,Root:TCastleTransform):Boolean;
begin
  while Node<>nil do begin
    if not Node.HasWorldTransform or not Node.Exists or not Node.Visible then Exit(False);
    if Node=Root then Exit(True);
    Node:=Node.Parent;
  end;
  Result:=False;
end;
{ Neighbouring streamed tiles may both contain the same OSM fixture. }
function AlreadySelected(const Lights:TFixedLampSelection;const P:TVector3;Range:Single):Boolean;
var I:Integer;L:TVector4;
begin
  for I:=0 to High(Lights) do begin
    L:=Lights[I];
    if L.W=0 then Break;
    if (L.W*Range>0) and (Sqr(P.X-L.X)+Sqr(P.Y-L.Y)+Sqr(P.Z-L.Z)<Sqr(0.05)) then Exit(True);
  end;
  Result:=False;
end;
procedure SnapshotFixedLamps(Root:TCastleTransform;const Eye:TVector3;
  Radius:Single;out Batches:TFixedLampBatches;IncludeWalls:Boolean);
var I,J,N:Integer;B:TLampBatch;Leaf:TShapeTree;Shape:TShape;
    Scene:TCastleSceneCore;M:TMatrix4;Scale:Single;
begin
  N:=0; Batches:=nil;
  EnterCriticalSection(Lock);
  try
    for I:=0 to Osm3dFixedLights.Batches.Count-1 do begin
      B:=TLampBatch(Osm3dFixedLights.Batches[I]);
      if Length(B.Walls)>0 then begin
        if not IncludeWalls or not WorldLayerVisible(wrlOther) then Continue;
      end else begin
        if (B.Points[0].W<0) and not WorldLayerVisible(wrlBuildings) then Continue;
        if (B.Points[0].W>0) and not WorldLayerVisible(wrlOther) then Continue;
      end;
      if not (B.Owner.Scene is TCastleSceneCore) then Continue;
      Scene:=TCastleSceneCore(B.Owner.Scene);
      if not InWorld(Scene,Root) then Continue;
      for J:=0 to TShapeTree.AssociatedShapesCount(B.Owner)-1 do begin
        Leaf:=TShapeTree.AssociatedShape(B.Owner,J);if not (Leaf is TShape) then Continue;
        Shape:=TShape(Leaf);if not Shape.Visible then Continue;
        M:=Scene.WorldTransform*Shape.State.Transformation.Transform;
        Scale:=M.MultDirection(Vector3(0,1,0)).Length;
        if (M.MultPoint(B.Center)-Eye).LengthSqr>Sqr(Radius+B.Radius*Max(1.0,Scale)) then Continue;
        if N=Length(Batches) then SetLength(Batches,Max(8,N*2));
        Batches[N].Transform:=M;
        Batches[N].Points:=B.Points;
        Batches[N].Bases:=B.Bases;
        Batches[N].Walls:=B.Walls;
        Inc(N);
      end;
    end;
  finally LeaveCriticalSection(Lock) end;
  SetLength(Batches,N);
end;

function SameFixedLamps(const A,B:TFixedLampBatches):Boolean;
var I:Integer;
begin
  if Length(A)<>Length(B) then Exit(False);
  for I:=0 to High(A) do
    if (Pointer(A[I].Points)<>Pointer(B[I].Points)) or
       (Pointer(A[I].Bases)<>Pointer(B[I].Bases)) or
       (Pointer(A[I].Walls)<>Pointer(B[I].Walls)) or
       not TMatrix4.PerfectlyEquals(A[I].Transform,B[I].Transform) then Exit(False);
  Result:=True;
end;

procedure ResolveFixedLamps(const Batches:TFixedLampBatches;const Eye:TVector3;
  Radius:Single;out Items:TFixedFixtures);
var I,K,N:Integer;P:TVector3;V:TVector4;Scale:Single;
begin
  N:=0; Items:=nil;
  for I:=0 to High(Batches) do with Batches[I] do begin
    if Length(Points)=0 then Continue;
    Scale:=Transform.MultDirection(Vector3(0,1,0)).Length;
    for K:=0 to High(Points) do begin
      V:=Points[K];P:=Transform.MultPoint(Vector3(V.X,V.Y,V.Z));
      if (P-Eye).LengthSqr>Sqr(Radius) then Continue;
      if N=Length(Items) then SetLength(Items,Max(32,N*2));
      Items[N].Light:=Vector4(P.X,P.Y,P.Z,V.W*Scale);
      Items[N].Base:=TVector4.Zero;
      if (K<Length(Bases)) and (Bases[K].W<>0) then begin
        V:=Bases[K];P:=Transform.MultPoint(Vector3(V.X,V.Y,V.Z));
        Items[N].Base:=Vector4(P.X,P.Y,P.Z,V.W*Scale);
      end;
      Inc(N);
    end;
  end;
  SetLength(Items,N);
end;

procedure NearestFixedLamps(const Items:TFixedFixtures;const Eye,Forward:TVector3;
  out Lights,Bases:TFixedLampSelection);
var Rank:array[0..MaxRideFixedLights-1] of Single;
    K,N:Integer;P,Delta:TVector3;V:TVector4;Score,Along,D2:Single;
begin
  Lights:=Default(TFixedLampSelection);
  Bases:=Default(TFixedLampSelection);
  for K:=0 to High(Rank) do Rank[K]:=Sqr(90.0);
  for K:=0 to High(Items) do begin
    V:=Items[K].Light;P:=Vector3(V.X,V.Y,V.Z);Delta:=P-Eye;
    D2:=Delta.LengthSqr;
    if D2>=Rank[High(Rank)] then Continue;
    Along:=TVector3.DotProduct(Delta,Forward);
    if Along < -Abs(V.W) then Continue;
    Score:=D2+0.55*Max(0.0,D2-Sqr(Along));
    if (Score>=Rank[High(Rank)]) or AlreadySelected(Lights,P,V.W) then Continue;
    N:=High(Rank);
    while (N>0) and (Rank[N-1]>Score) do begin
      Rank[N]:=Rank[N-1]; Lights[N]:=Lights[N-1]; Bases[N]:=Bases[N-1]; Dec(N);
    end;
    Rank[N]:=Score; Lights[N]:=V; Bases[N]:=Items[K].Base;
  end;
end;

procedure SelectFixedLamps(Root:TCastleTransform;const Eye,Forward:TVector3;out Lights:TFixedLampSelection);
var Inputs:TFixedLampBatches;Items:TFixedFixtures;Bases:TFixedLampSelection;
begin
  SnapshotFixedLamps(Root,Eye,90,Inputs);
  ResolveFixedLamps(Inputs,Eye,90,Items);
  NearestFixedLamps(Items,Eye,Forward,Lights,Bases);
end;

procedure ReleaseBatches;
var B:TLampBatch;
begin
  while Batches.Count>0 do begin
    B:=TLampBatch(Batches[Batches.Count-1]);Batches.Delete(Batches.Count-1);
    B.Owner.RemoveDestructionNotification(@B.Gone);B.Free;
  end;
  Batches.Free;DoneCriticalSection(Lock);
end;
initialization InitCriticalSection(Lock);Batches:=TList.Create;
finalization ReleaseBatches;
end.

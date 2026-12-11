unit Osm3dFixedLights;
{$mode objfpc}{$H+}
interface
uses CastleVectors,CastleTransform,X3DNodes;
const MaxRideFixedLights=12;
type
  { XYZ is the emitter in shape space. Positive range is a street lamp,
    negative range is a porch light. All distances are in metres. }
  TFixedLampPoints=array of TVector4;
  TFixedLampSelection=array[0..MaxRideFixedLights-1] of TVector4;
function FixedLampFault(const P:TVector4):Cardinal;
function FixedLampBrightness(Fault:Cardinal;Ticks:QWord):Single;
procedure RegisterFixedLamps(Shape:TShapeNode;const Points:TFixedLampPoints);
procedure AppendFixedLamp(var Points:TFixedLampPoints;var Count:Integer;const P:TVector3;Range:Single);
procedure SelectFixedLamps(Root:TCastleTransform;const Eye,Forward:TVector3;out Lights:TFixedLampSelection);
implementation
uses Classes,Math,CastleBoxes,CastleShapes,CastleSceneCore,Osm3dWorldVisibility;
type
  TLampBatch=class
    Owner:TShapeNode;
    Points:TFixedLampPoints;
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
var B:TLampBatch;Bounds:TBox3D;I:Integer;P:TVector4;
begin
  if (Shape=nil) or (Length(Points)=0) then Exit;
  B:=TLampBatch.Create;B.Owner:=Shape;B.Points:=Points;Bounds:=TBox3D.Empty;
  for I:=0 to High(Points) do begin P:=Points[I];Bounds.Include(Vector3(P.X,P.Y,P.Z)) end;
  B.Center:=Bounds.Center;B.Radius:=(Bounds.Data[1]-B.Center).Length;
  EnterCriticalSection(Lock);
  try Shape.AddDestructionNotification(@B.Gone);Batches.Add(B) finally LeaveCriticalSection(Lock) end;
end;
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
procedure SelectFixedLamps(Root:TCastleTransform;const Eye,Forward:TVector3;out Lights:TFixedLampSelection);
var Rank:array[0..MaxRideFixedLights-1] of Single;I,J,K,N:Integer;B:TLampBatch;
    Leaf:TShapeTree;Shape:TShape;Scene:TCastleSceneCore;M:TMatrix4;
    P,Delta:TVector3;V:TVector4;Score,Along,Scale:Single;
begin
  Lights:=Default(TFixedLampSelection);
  for I:=0 to High(Rank) do Rank[I]:=Sqr(90.0);
  EnterCriticalSection(Lock);
  try
    for I:=0 to Batches.Count-1 do begin
      B:=TLampBatch(Batches[I]);
      if (B.Points[0].W<0) and not WorldLayerVisible(wrlBuildings) then Continue;
      if (B.Points[0].W>0) and not WorldLayerVisible(wrlOther) then Continue;
      if not (B.Owner.Scene is TCastleSceneCore) then Continue;
      Scene:=TCastleSceneCore(B.Owner.Scene);
      if not InWorld(Scene,Root) then Continue;
      for J:=0 to TShapeTree.AssociatedShapesCount(B.Owner)-1 do begin
        Leaf:=TShapeTree.AssociatedShape(B.Owner,J);if not (Leaf is TShape) then Continue;
        Shape:=TShape(Leaf);if not Shape.Visible then Continue;
        M:=Scene.WorldTransform*Shape.State.Transformation.Transform;
        Scale:=M.MultDirection(Vector3(0,1,0)).Length;
        if (M.MultPoint(B.Center)-Eye).LengthSqr>Sqr(90+B.Radius*Max(1.0,Scale)) then Continue;
        for K:=0 to High(B.Points) do begin
          V:=B.Points[K];P:=M.MultPoint(Vector3(V.X,V.Y,V.Z));Delta:=P-Eye;
          Along:=TVector3.DotProduct(Delta,Forward);if Along < -Abs(V.W)*Scale then Continue;
          Score:=Delta.LengthSqr+0.55*Max(0.0,Delta.LengthSqr-Sqr(Along));
          if (Score>=Rank[High(Rank)]) or AlreadySelected(Lights,P,V.W) then Continue;
          N:=High(Rank);
          while (N>0) and (Rank[N-1]>Score) do begin Rank[N]:=Rank[N-1];Lights[N]:=Lights[N-1];Dec(N) end;
          Rank[N]:=Score;Lights[N]:=Vector4(P.X,P.Y,P.Z,V.W*Scale);
        end;
      end;
    end;
  finally LeaveCriticalSection(Lock) end;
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

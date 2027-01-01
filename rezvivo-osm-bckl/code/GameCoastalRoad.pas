unit GameCoastalRoad;
{$mode objfpc}{$H+}

interface
uses Generics.Collections,CastleVectors,Osm3dGeomMesh,Osm3dGroundComposite;

type
  TBeachDistances=array of Single;
  { Sand, meadow and shadow-casting slopes can be in separate draw batches.
    Index their common positions once, in metres including elevation.
    Only the loader owns this grid. The GPU gets the existing beach stream. }
  TDuneMargin=class
  private
    type
      TPoint=record P:TVector3;Next:Integer;end;
      TCells=specialize TDictionary<QWord,Integer>;
    var
      FCells:TCells;
      FPoints:array of TPoint;
      FCount:Integer;
      FLow,FHigh:Single;
    function Distance(const P:TVector3):Single;
  public
    constructor Create;
    destructor Destroy;override;
    procedure IncludeSand(const Sand:TMesh;const Offset:TVector3);
    function FillTerrain(const Mesh:TGroundCompositeMesh;const Offset:TVector3;
      var Data:TBeachDistances):Boolean;
  end;


{ Distance on the connected road surface to an actual edge shared by sand
  and asphalt. Calculated on the world loader, before any graphics calls. }
function BeachDistances(const Mesh:TGroundCompositeMesh;out Data:TBeachDistances):Integer;

implementation
uses Math;

const DuneRange=6.0;

function DuneKey(X,Z:Integer):QWord;inline;
begin
  Result:=(QWord(Cardinal(X)) shl 32) or Cardinal(Z)
end;

constructor TDuneMargin.Create;
begin
  inherited Create;
  FCells:=TCells.Create;
  FLow:=MaxSingle;FHigh:=-MaxSingle;
end;

destructor TDuneMargin.Destroy;
begin
  FCells.Free;
  inherited;
end;

procedure TDuneMargin.IncludeSand(const Sand:TMesh;const Offset:TVector3);
var I,N:Integer;Key:QWord;P:TVector3;
begin
  if (Sand=nil) or (Sand.VertexCount=0) then Exit;
  SetLength(FPoints,FCount+Sand.VertexCount);
  for I:=0 to Sand.VertexCount-1 do begin
    P:=Sand.VertexAt[I].Position+Offset;
    FLow:=Min(FLow,P.Y);FHigh:=Max(FHigh,P.Y);
    Key:=DuneKey(Floor(P.X/DuneRange),Floor(P.Z/DuneRange));
    if not FCells.TryGetValue(Key,N) then N:=-1;
    FPoints[FCount].P:=P;FPoints[FCount].Next:=N;
    FCells.AddOrSetValue(Key,FCount);Inc(FCount);
  end;
end;

function TDuneMargin.Distance(const P:TVector3):Single;
var X,Z,A,B,N:Integer;Best,D:Single;
begin
  Result:=DuneRange;
  if (P.Y>FHigh+DuneRange) or (P.Y<FLow-DuneRange) then Exit;
  X:=Floor(P.X/DuneRange);Z:=Floor(P.Z/DuneRange);
  Best:=Sqr(DuneRange);
  for B:=Z-1 to Z+1 do
    for A:=X-1 to X+1 do
      if FCells.TryGetValue(DuneKey(A,B),N) then
        while N>=0 do begin
          D:=(FPoints[N].P-P).LengthSqr;
          if D<1e-8 then Exit(0);
          Best:=Min(Best,D);
          N:=FPoints[N].Next;
        end;
  Result:=Sqrt(Best)
end;

function TDuneMargin.FillTerrain(const Mesh:TGroundCompositeMesh;const Offset:TVector3;
  var Data:TBeachDistances):Boolean;
var I,J:Integer;D:Single;
begin
  Result:=False;
  if (FCount=0) or (Mesh=nil) then Exit;
  for I:=0 to Mesh.VertexCount-1 do
    if Mesh.MatIdOf(I) in [GROUND_MAT_TERRAIN,GROUND_MAT_GRASS,
      GROUND_MAT_FOREST_FLOOR,GROUND_MAT_MANIC_GRASS,GROUND_MAT_GARDEN] then begin
      D:=Distance(Mesh.PositionOf(I)+Offset);
      if D>=DuneRange then Continue;
      if Length(Data)=0 then begin
        SetLength(Data,Mesh.VertexCount);
        for J:=0 to High(Data) do Data[J]:=8
      end;
      Data[I]:=D;Result:=True;
    end
end;


function BeachDistances(const Mesh:TGroundCompositeMesh;out Data:TBeachDistances):Integer;
const Sand=1;Paved=2;Both=Sand or Paved;Limit=8;
type
  TLink=record Target,Next:Integer;Span:Single;end;
  TNode=record
    First:Integer;
    Distance:Single;
    Flags:Byte;
    Queued:Boolean;
  end;
  TEdges=specialize TDictionary<QWord,Byte>;
var
  Nodes:array of TNode;
  Links:array of TLink;
  Queue:array of Integer;
  Indices:TMeshIndexArray;
  Joints:TEdges;
  Head,Tail,N,Total,I,J,T,A,B,Link,Found:Integer;
  Tag,Previous:Byte;
  Key:QWord;
  D:Single;
  function Material(V:Integer):Byte;inline;
  begin
    case Mesh.MatIdOf(V) of
      GROUND_MAT_ROAD_SAND:Result:=Sand;
      GROUND_MAT_ROAD_MAJOR..GROUND_MAT_ROAD_SERVICE:Result:=Paved;
      else Result:=0
    end
  end;
  procedure Relax(V:Integer;Distance:Single);inline;
  begin
    if Distance>=Nodes[V].Distance then Exit;
    Nodes[V].Distance:=Distance;
    if Nodes[V].Queued then Exit;
    Nodes[V].Queued:=True;
    Queue[Tail]:=V;Inc(Tail);
    if Tail=Length(Queue) then Tail:=0;
    Inc(N)
  end;
  procedure Connect(X,Y:Integer;Span:Single);inline;
  begin
    Inc(Total);
    Links[Total].Next:=Nodes[X].First;
    Links[Total].Target:=Y;Links[Total].Span:=Span;
    Nodes[X].First:=Total
  end;
begin
  Data:=nil;Result:=0;
  if (Mesh=nil) or (Mesh.VertexCount=0) then Exit;
  SetLength(Nodes,Mesh.Pool.Count);
  Found:=0;
  for I:=0 to Mesh.VertexCount-1 do begin
    Tag:=Material(I);if Tag=0 then Continue;
    A:=Mesh.Verts[I].PoolIdx;
    if (Nodes[A].Flags<>Both) and ((Nodes[A].Flags or Tag)=Both) then Inc(Found);
    Nodes[A].Flags:=Nodes[A].Flags or Tag;
    Nodes[A].Distance:=Limit
  end;
  if Found<2 then Exit;
  Indices:=Mesh.Indices;
  Total:=0;Head:=0;Tail:=0;N:=0;
  SetLength(Queue,Length(Nodes));
  Joints:=TEdges.Create;
  try
    for T:=0 to Mesh.TriangleCount-1 do begin
      Tag:=Material(Indices[3*T]);if Tag=0 then Continue;
      A:=Mesh.Verts[Indices[3*T+2]].PoolIdx;
      if Length(Links)<Total+7 then SetLength(Links,Max(256,2*Length(Links)));
      for J:=3*T to 3*T+2 do begin
        B:=Mesh.Verts[Indices[J]].PoolIdx;
        if A=B then Continue;
        D:=(Mesh.Pool.PositionOf(A)-Mesh.Pool.PositionOf(B)).Length;
        if D<Limit then begin Connect(A,B,D);Connect(B,A,D) end;
        if (Nodes[A].Flags=Both) and (Nodes[B].Flags=Both) then begin
          Key:=(QWord(Min(A,B)) shl 32) or Cardinal(Max(A,B));
          if not Joints.TryGetValue(Key,Previous) then Previous:=0;
          if (Previous<>Both) and ((Previous or Tag)=Both) then begin
            Relax(A,0);Relax(B,0);Inc(Result)
          end;
          Joints.AddOrSetValue(Key,Previous or Tag)
        end;
        A:=B
      end
    end
  finally Joints.Free end;
  if Result=0 then Exit;
  while N>0 do begin
    A:=Queue[Head];Inc(Head);Dec(N);
    if Head=Length(Queue) then Head:=0;
    Nodes[A].Queued:=False;
    Link:=Nodes[A].First;
    while Link<>0 do begin
      Relax(Links[Link].Target,Nodes[A].Distance+Links[Link].Span);
      Link:=Links[Link].Next
    end
  end;
  SetLength(Data,Mesh.VertexCount);
  for I:=0 to Mesh.VertexCount-1 do
    if Material(I)<>0 then Data[I]:=Nodes[Mesh.Verts[I].PoolIdx].Distance
    else Data[I]:=Limit
end;

end.

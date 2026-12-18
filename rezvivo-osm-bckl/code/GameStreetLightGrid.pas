unit GameStreetLightGrid;
{$mode objfpc}{$H+}

{ Lighting uses a small exact set for shadowed lights and a position grid
  for distant ground spill. The latter is camera-independent within a
  neighbourhood. It contains emitter positions, never screen-space colour
  or image history. No scene objects or GL resources cross the thread. }
interface

uses Classes, SysUtils, Math, CastleVectors, Osm3dFixedLights, SceneDaylight
  {$ifndef CASTLE_WEBGL}, SyncObjs{$endif};

const
  StreetGridSize=192;
  StreetGridStep=6;
  StreetGridMargin=80;
  StreetGridExtent=StreetGridSize*StreetGridStep div 2;

type
  TStreetGrid=record
    Origin:TVector3;
    Pixels:TFixedLampPoints;
    Nearby:TFixedFixtures;
    Walls:TBeamWalls;
    Count:Integer;
    Serial:QWord;
  end;

  TBeamQuery=record
    Beams:TRideBeams;
    Bots:TBotHeadlights;
    BotCount:Integer;
  end;
  TStreetRequest=record
    Headlights:TBeamQuery;
    Batches:TFixedLampBatches;
    Eye,Forward:TVector3;
    Revision:QWord;
  end;
  TStreetResult=record
    Selection,Bases:TFixedLampSelection;
    Occluders:TBeamWalls;
    Grid:TStreetGrid;
    Revision:QWord;
  end;

  TStreetLightWorker=class({$ifdef CASTLE_WEBGL}TObject{$else}TThread{$endif})
  private
    {$ifndef CASTLE_WEBGL}
    FWake:TEvent;
    FLock:TCriticalSection;
    FPending:TStreetRequest;
    FQueued:Boolean;
    {$endif}
    FReady:Boolean;
    FOutput:TStreetResult;
    FCurrent:TStreetGrid;
    FRevision:QWord;
    procedure Plan(const Request:TStreetRequest);
    {$ifndef CASTLE_WEBGL}
  protected
    procedure Execute; override;
    {$endif}
  public
    constructor Create;
    destructor Destroy; override;
    procedure Submit(const Request:TStreetRequest);
    function TryTake(out Data:TStreetResult):Boolean;
  end;

procedure BuildStreetGrid(const Inputs:TFixedLampBatches;const Eye:TVector3;
  out Grid:TStreetGrid);
implementation

{ Transform immutable tile geometry once per grid revision. Keep both ends
  of long spans even when they lie outside the neighbourhood. }
procedure GatherWalls(const Batches:TFixedLampBatches;const Eye:TVector3;out Walls:TBeamWalls);
var I,J,N:Integer;W:TBeamWall;Y,Edge:TVector3;U:Single;
begin
  N:=0;Walls:=nil;
  for I:=0 to High(Batches) do begin
    if Length(Batches[I].Walls)=0 then Continue;
    Y:=Batches[I].Transform.MultDirection(Vector3(0,1,0));
    if (Y.Y<=0) or (Sqr(Y.X)+Sqr(Y.Z)>0.0001*Sqr(Y.Y)) then Continue;
    for J:=0 to High(Batches[I].Walls) do begin
      W:=Batches[I].Walls[J];
      W.A:=Batches[I].Transform.MultPoint(W.A);
      W.B:=Batches[I].Transform.MultPoint(W.B);
      Edge:=W.B-W.A;
      if Edge.LengthSqr<0.0001 then Continue;
      U:=EnsureRange(TVector3.DotProduct(Eye-W.A,Edge)/Edge.LengthSqr,0.0,1.0);
      if (W.A+Edge*U-Eye).LengthSqr>Sqr(StreetGridMargin+104) then Continue;
      W.HeightA*=Y.Y;W.HeightB*=Y.Y;
      if N=Length(Walls) then SetLength(Walls,Max(16,N*2));
      Walls[N]:=W;Inc(N);
    end;
  end;
  SetLength(Walls,N);
end;

{ Intersect each slab with a conservative headlight cone in plan, allowing
  a little travel between snapshots. The actual 3D ray is tested on GPU. }
function BeamWallDistance(const W:TBeamWall;const B:TRideBeam):Single;
var A,C:TVector3;U,V,X0,X1,Z0,Z1:Single;
  function Clip(D0,D1:Single):Boolean;inline;
  begin
    if (D0<0) and (D1<0) then Exit(False);
    if D0<0 then U:=Max(U,D0/(D0-D1))
    else if D1<0 then V:=Min(V,D0/(D0-D1));
    Result:=U<=V;
  end;
begin
  Result:=1e10;
  if B.Power<0.003 then Exit;
  A:=W.A-B.Origin;C:=W.B-B.Origin;
  Z0:=A.X*B.Direction.X+A.Z*B.Direction.Z;
  Z1:=C.X*B.Direction.X+C.Z*B.Direction.Z;
  U:=0;V:=1;
  if not Clip(Z0+2,Z1+2) or not Clip(42-Z0,42-Z1) then Exit;
  X0:=A.X*B.Direction.Z-A.Z*B.Direction.X;
  X1:=C.X*B.Direction.Z-C.Z*B.Direction.X;
  if not Clip(1.7+0.49*Z0-X0,1.7+0.49*Z1-X1) or
     not Clip(1.7+0.49*Z0+X0,1.7+0.49*Z1+X1) then Exit;
  if not Clip(2+Z0*B.Direction.Y-A.Y,2+Z1*B.Direction.Y-C.Y) or
     not Clip(3+A.Y+W.HeightA-Z0*B.Direction.Y,3+C.Y+W.HeightB-Z1*B.Direction.Y) then Exit;
  if Z1<Z0 then U:=V;
  Result:=(A+(C-A)*U).LengthSqr/Max(B.Power,0.1);
end;

procedure SelectBeamWalls(const Walls:TBeamWalls;const Q:TBeamQuery;out Selected:TBeamWalls);
var I,J,N:Integer;D:Single;Score:array[0..MaxBeamWalls-1] of Single;
    W:TBeamWall;Duplicate:Boolean;
begin
  Selected:=nil;N:=0;FillChar(Score,SizeOf(Score),0);
  for I:=0 to High(Walls) do begin
    W:=Walls[I];D:=1e10;
    for J:=0 to High(Q.Beams) do D:=Min(D,BeamWallDistance(W,Q.Beams[J]));
    for J:=0 to Min(Q.BotCount,Length(Q.Bots))-1 do D:=Min(D,BeamWallDistance(W,Q.Bots[J]));
    if (D>=1e9) or ((N=MaxBeamWalls) and (D>=Score[N-1])) then Continue;
    Duplicate:=False;
    for J:=0 to N-1 do
      if (((W.A-Selected[J].A).LengthSqr<0.0004) and ((W.B-Selected[J].B).LengthSqr<0.0004)) or
         (((W.A-Selected[J].B).LengthSqr<0.0004) and ((W.B-Selected[J].A).LengthSqr<0.0004)) then begin
        Duplicate:=True;Break;
      end;
    if Duplicate then Continue;
    if N=0 then SetLength(Selected,MaxBeamWalls);
    J:=Min(N,MaxBeamWalls-1);
    while (J>0) and (Score[J-1]>D) do begin
      Score[J]:=Score[J-1];Selected[J]:=Selected[J-1];Dec(J);
    end;
    Selected[J]:=W;Score[J]:=D;
    if N<MaxBeamWalls then Inc(N);
  end;
  SetLength(Selected,N);
end;

procedure BuildStreetGrid(const Inputs:TFixedLampBatches;const Eye:TVector3;
  out Grid:TStreetGrid);
var
  Items:TFixedFixtures;
  Scores:array of Single;
  N,I,K,X,Z,X0,X1,Z0,Z1:Integer;
  P:TVector4;
  R,Scale,D,Score,DX,DZ:Single;
  function Cell(A:Single):Integer; inline;
  begin Result:=Floor(A/StreetGridStep)+StreetGridSize div 2 end;
begin
  Grid:=Default(TStreetGrid);
  { Keep cell boundaries fixed in the world as the camera moves. }
  Grid.Origin:=Vector3(Round(Eye.X/StreetGridStep)*StreetGridStep,
    Round(Eye.Y/StreetGridStep)*StreetGridStep,Round(Eye.Z/StreetGridStep)*StreetGridStep);
  GatherWalls(Inputs,Grid.Origin,Grid.Walls);
  ResolveFixedLamps(Inputs,Grid.Origin,StreetGridExtent+32,Items);
  if Length(Items)=0 then Exit;
  N:=0;
  SetLength(Grid.Nearby,Length(Items));
  for I:=0 to High(Items) do begin
    P:=Items[I].Light;
    P.X:=P.X-Grid.Origin.X; P.Y:=P.Y-Grid.Origin.Y; P.Z:=P.Z-Grid.Origin.Z;
    D:=Sqr(P.X)+Sqr(P.Y)+Sqr(P.Z);
    if D<Sqr(StreetGridMargin+104) then begin
      Grid.Nearby[N]:=Items[I]; Inc(N);
    end;
    { Only street luminaires. Small porch lights would project through
      facades without their near-field occlusion. }
    if (P.W<=0) or (D>Sqr(StreetGridExtent+24)) then Continue;
    if Length(Grid.Pixels)=0 then begin
      SetLength(Grid.Pixels,StreetGridSize*StreetGridSize);
      SetLength(Scores,Length(Grid.Pixels));
    end;
    Inc(Grid.Count);
    R:=Min(24.0,P.W)+0.71*StreetGridStep;
    X0:=Max(0,Cell(P.X-R)); X1:=Min(StreetGridSize-1,Cell(P.X+R));
    Z0:=Max(0,Cell(P.Z-R)); Z1:=Min(StreetGridSize-1,Cell(P.Z+R));
    Scale:=1.0/Sqr(R);
    for Z:=Z0 to Z1 do begin
      DZ:=(Z+0.5-StreetGridSize div 2)*StreetGridStep-P.Z;
      K:=Z*StreetGridSize+X0;
      for X:=X0 to X1 do begin
        DX:=(X+0.5-StreetGridSize div 2)*StreetGridStep-P.X;
        Score:=1.0-(Sqr(DX)+Sqr(DZ))*Scale;
        if Score>Scores[K] then begin
          Scores[K]:=Score;
          Grid.Pixels[K]:=P;
        end;
        Inc(K);
      end;
    end;
  end;
  SetLength(Grid.Nearby,N);
end;

constructor TStreetLightWorker.Create;
begin
  {$ifdef CASTLE_WEBGL}
  inherited Create;
  {$else}
  inherited Create(True);
  FLock:=TCriticalSection.Create;
  FWake:=TEvent.Create(nil,False,False,'');
  Start;
  {$endif}
end;

destructor TStreetLightWorker.Destroy;
begin
  {$ifndef CASTLE_WEBGL}
  Terminate;
  FWake.SetEvent;
  WaitFor;
  FWake.Free;
  FLock.Free;
  {$endif}
  inherited;
end;

procedure TStreetLightWorker.Plan(const Request:TStreetRequest);
var Data:TStreetResult;Serial:QWord;
begin
  if (FCurrent.Serial=0) or (FRevision<>Request.Revision) or
     ((FCurrent.Origin-Request.Eye).LengthSqr>Sqr(StreetGridMargin)) then begin
    Serial:=FCurrent.Serial+1;
    BuildStreetGrid(Request.Batches,Request.Eye,FCurrent);
    FCurrent.Serial:=Serial;
    FRevision:=Request.Revision;
  end;
  Data.Grid:=FCurrent;
  Data.Revision:=FRevision;
  SelectBeamWalls(FCurrent.Walls,Request.Headlights,Data.Occluders);
  NearestFixedLamps(FCurrent.Nearby,Request.Eye,Request.Forward,Data.Selection,Data.Bases);
  {$ifndef CASTLE_WEBGL}FLock.Enter; try{$endif}
    FOutput:=Data;
    FReady:=True;
  {$ifndef CASTLE_WEBGL}finally FLock.Leave end;{$endif}
end;

{$ifndef CASTLE_WEBGL}
procedure TStreetLightWorker.Execute;
var Request:TStreetRequest; Work:Boolean;
begin
  while not Terminated do begin
    FWake.WaitFor(INFINITE);
    if Terminated then Break;
    FLock.Enter;
    try
      Work:=FQueued;
      if Work then begin
        Request:=FPending;
        FPending.Batches:=nil;
        FQueued:=False;
      end;
    finally FLock.Leave end;
    if Work then begin
      Plan(Request);
      Request.Batches:=nil;
    end;
  end;
end;
{$endif}

procedure TStreetLightWorker.Submit(const Request:TStreetRequest);
begin
  {$ifdef CASTLE_WEBGL}
  Plan(Request);
  {$else}
  { One waiting slot. A rapid turn supersedes an unstarted request. }
  FLock.Enter;
  try
    FPending:=Request;
    FQueued:=True;
  finally FLock.Leave end;
  FWake.SetEvent;
  {$endif}
end;

function TStreetLightWorker.TryTake(out Data:TStreetResult):Boolean;
begin
  Result:=False;
  {$ifndef CASTLE_WEBGL}
  if not FLock.TryEnter then Exit;
  try
  {$endif}
    if not FReady then Exit;
    Data:=FOutput;
    FReady:=False;
    Result:=True;
  {$ifndef CASTLE_WEBGL}finally FLock.Leave end;{$endif}
end;
end.

unit GameStreetLightGrid;
{$mode objfpc}{$H+}

{ Lighting uses a small exact set for shadowed lights and a position grid
  for distant ground spill. The latter is camera-independent within a
  neighbourhood. It contains emitter positions, never screen-space colour
  or image history. No scene objects or GL resources cross the thread. }
interface

uses Classes, SysUtils, Math, CastleVectors, Osm3dFixedLights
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
    Count:Integer;
    Serial:QWord;
  end;

  TStreetRequest=record
    Batches:TFixedLampBatches;
    Eye,Forward:TVector3;
    Revision:QWord;
  end;
  TStreetResult=record
    Selection,Bases:TFixedLampSelection;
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
